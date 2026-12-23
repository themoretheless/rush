// tool_a64 run FILE.rir      compiles the module, runs its function main in this process and prints what the
//                            interpreter prints: the output of the program, then "= value" for each result or
//                            "trap site N". With --operands also what the message of the trap would show
// tool_a64 asm FILE.rir      the machine code as assembly text for clang: numbers, and symbols where the linker works
// tool_a64 words FILE.rir    how many instructions every function has
// tool_a64 pre FILE.rir      the RIR after the changes made for this machine, checked again; it can be interpreted
// tool_a64 mir FILE.rir      the functions before register allocation, for looking at the selection

fn main() -> int {
    mut m = ir_new()
    if io_argc() < 2 { return tool_fail(m, "usage: tool_a64 run|asm|words|pre|mir FILE.rir [--operands]") }
    let text = read_file(io_arg(1))
    if text.n < 0 { return tool_fail(m, "cannot read the file") }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return tool_fail(m, "") }
    let what = io_arg(0)
    mut b = bytes_new(4096)
    if tool_same(what, "pre") {
        a64_prepare(m)
        if !verify_ir(m) { return tool_fail(m, "") }
        put_ir(b, m)
        write_out(1, b)
        return 0
    }
    if tool_same(what, "mir") {
        tool_mir(b, m)
        write_out(1, b)
        return 0
    }
    mut o = obj_new()
    a64_module(m, o)
    if tool_same(what, "run") { return tool_run(b, m, o) }
    if tool_same(what, "asm") { tool_asm(b, m, o) }
    else if tool_same(what, "words") { tool_words(b, m, o) }
    else { return tool_fail(m, "unknown command") }
    write_out(1, b)
    return 0
}

fn tool_same(s: str, t: str) -> bool {
    let n = len(s)
    if len(t) != n { return false }
    mut i = 0
    while i < n {
        if s[i] != t[i] { return false }
        i += 1
    }
    return true
}

fn tool_fail(mut m: Ir, what: str) -> int {
    put_str(m.msg, what)
    put(m.msg, 10)
    write_out(2, m.msg)
    return 2
}

// ---- run --------------------------------------------------------------------------------------
fn tool_run(mut b: Bytes, mut m: Ir, o: Obj) -> int {
    let f = fun_find(m, name_of_str(m.names, "main"))
    if f < 0 { return tool_fail(m, "there is no function main") }
    mut l = ld_new(o, m)
    if !ld_load(l, o, m) {
        if l.bad >= 0 { put_name(m.msg, m.names, l.bad) }
        return tool_fail(m, " cannot be loaded")
    }
    mut area = i64_buf(256)
    let how = host_c(l.h, "rt_test_run", ld_address(l, o, m.fun.name[f]), host_addr_i(area), 0, 0)
    host_c(l.h, "rt_test_flush", 0, 0, 0, 0)
    if how == 2 { return tool_fail(m, "a register was not kept") }
    if how == 1 { tool_trap(b, o, area, area[48] - l.base) } else { tool_results(b, m, f, area) }
    write_out(1, b)
    return 0
}

fn tool_trap(mut b: Bytes, o: Obj, area: i64_buf, at: int) {
    mut i = 0
    while o.traps.at.d[i] != at { i += 1 }
    put_str(b, "trap site ")
    put_int(b, o.traps.site.d[i])
    put(b, 10)
    if io_argc() < 3 { return }
    tool_operand(b, "left ", o.traps.left.d[i], area)
    tool_operand(b, "right ", o.traps.right.d[i], area)
}

fn tool_operand(mut b: Bytes, name: str, code: int, area: i64_buf) {
    let kind = code & 255
    let n = code >> 8
    put_str(b, name)
    if kind == L_X() { put_int(b, area[50 + n]) }
    else if kind == L_W() { put_int(b, sext32(area[50 + n])) }
    else if kind == L_CONST() { put_int(b, n) }
    else if kind == L_D() { put_hex(b, area[82 + 2 * n], 16) }
    else if kind == L_S() { put_hex(b, area[82 + 2 * n], 8) }
    else { put_str(b, "unknown") }
    put(b, 10)
}

// Integers in decimal, floating point numbers and vectors as their bits
fn tool_results(mut b: Bytes, m: Ir, f: int, area: i64_buf) {
    mut i = 0
    mut nx = 0
    mut nf = 0
    while i < m.fun.nrets[f] {
        let ty = m.pool.d[m.fun.rets[f] + i]
        put_str(b, "= ")
        if ty <= T_I64() {
            let x = area[24 + nx]
            put_int(b, if ty == T_I32() { sext32(x) } else { x })
            nx += 1
        } else {
            if ty == T_V() { put_hex(b, area[33 + 2 * nf], 16) }
            put_hex(b, area[32 + 2 * nf], if ty == T_F32() { 8 } else { 16 })
            nf += 1
        }
        put(b, 10)
        i += 1
    }
}

// ---- text ----------------------------------------------------------------------------------------
fn tool_words(mut b: Bytes, m: Ir, o: Obj) {
    mut i = 0
    while i < o.funs.name.n {
        put_name(b, m.names, o.funs.name.d[i])
        put(b, 32)
        put_int(b, o.funs.size.d[i] / 4)
        put(b, 10)
        i += 1
    }
}

fn tool_symbol(mut b: Bytes, m: Ir, name: int) {
    put(b, 95)
    put_name(b, m.names, name)
}

fn tool_line(mut b: Bytes, s: str) {
    put_str(b, s)
    put(b, 10)
}

// An instruction whose address the linker fills in
fn tool_asm_rel(mut b: Bytes, m: Ir, w: int, kind: int, name: int) {
    let r = w & 31
    if kind == R_CALL() {
        put_str(b, "    bl ")
        tool_symbol(b, m, name)
    } else if kind == R_PAGE() || kind == R_GOTPAGE() {
        put_str(b, "    adrp x")
        put_int(b, r)
        put_str(b, ", ")
        tool_symbol(b, m, name)
        put_str(b, if kind == R_PAGE() { "@PAGE" } else { "@GOTPAGE" })
    } else {
        put_str(b, if kind == R_LOW() { "    add x" } else { "    ldr x" })
        put_int(b, r)
        put_str(b, if kind == R_LOW() { ", x" } else { ", [x" })
        put_int(b, r)
        put_str(b, ", ")
        tool_symbol(b, m, name)
        put_str(b, if kind == R_LOW() { "@PAGEOFF" } else { "@GOTPAGEOFF]" })
    }
    put(b, 10)
}

fn tool_asm(mut b: Bytes, m: Ir, o: Obj) {
    tool_line(b, ".text")
    mut i = 0
    mut r = 0
    while i < o.funs.name.n {
        tool_line(b, ".p2align 4")
        put_str(b, ".globl ")
        tool_symbol(b, m, o.funs.name.d[i])
        put(b, 10)
        tool_symbol(b, m, o.funs.name.d[i])
        tool_line(b, ":")
        mut at = o.funs.start.d[i]
        let end = at + o.funs.size.d[i]
        while at < end {
            let w = get_u32(o.text, at)
            // Relocations of the code stand in the order of their addresses
            if r < o.rels.at.n && o.rels.sect.d[min2(r, o.rels.at.n - 1)] == S_TEXT() && o.rels.at.d[min2(r, o.rels.at.n - 1)] == at {
                tool_asm_rel(b, m, w, o.rels.kind.d[r], o.rels.name.d[r])
                r += 1
            } else {
                put_str(b, "    .long 0x")
                put_hex(b, w, 8)
                put(b, 10)
            }
            at += 4
        }
        i += 1
    }
    tool_asm_data(b, m, o, S_RO(), o.ro)
    tool_asm_data(b, m, o, S_DATA(), o.data)
    i = 0
    while i < o.syms.sect.n {
        if o.syms.sect.d[i] == S_ZERO() {
            put_str(b, ".zerofill __DATA,__bss,")
            tool_symbol(b, m, i)
            put(b, 44)
            put_int(b, max2(o.syms.size.d[i], 1))
            tool_line(b, ",7")
        }
        i += 1
    }
}

fn tool_asm_data(mut b: Bytes, m: Ir, o: Obj, sect: int, bytes: Bytes) {
    if bytes.n == 0 { return }
    tool_line(b, if sect == S_RO() { ".section __TEXT,__const" } else { ".data" })
    tool_line(b, ".p2align 7")
    mut label = ints_new(16)
    ints_fill(label, bytes.n + 1, 0)
    mut i = 0
    while i < o.syms.sect.n {
        if o.syms.sect.d[i] == sect { label.d[o.syms.off.d[i]] = i }
        i += 1
    }
    mut ptr = ints_new(16)
    ints_fill(ptr, bytes.n + 1, 0)
    i = 0
    while i < o.rels.at.n {
        if o.rels.sect.d[i] == sect { ptr.d[o.rels.at.d[i]] = o.rels.name.d[i] }
        i += 1
    }
    i = 0
    while i < bytes.n {
        if label.d[i] != 0 {
            tool_symbol(b, m, label.d[i])
            tool_line(b, ":")
        }
        if ptr.d[i] != 0 {
            put_str(b, "    .quad ")
            tool_symbol(b, m, ptr.d[i])
            put(b, 10)
            i += 8
        } else {
            put_str(b, "    .byte ")
            put_int(b, bytes.d[i])
            put(b, 10)
            i += 1
        }
    }
}

// ---- before allocation ------------------------------------------------------------------------------
fn put_reg(mut b: Bytes, r: int) {
    if r == NONE() { put(b, 45) }
    else if r < NONE() {
        put(b, 35)
        put_int(b, 0 - 2 - r)
    }
    else if r < 32 {
        put(b, 120)
        put_int(b, r)
    }
    else if r < VIRT() {
        put(b, 118)
        put_int(b, r - 32)
    }
    else {
        put(b, 37)
        put_int(b, r - VIRT())
    }
}

fn kind_name(k: int) -> str {
    if k == MK_OP() { return "op    " }
    if k == MK_COPY() { return "copy  " }
    if k == MK_INT() { return "int   " }
    if k == MK_FLT() { return "float " }
    if k == MK_ADDR() { return "addr  " }
    if k == MK_SLOT() { return "slot  " }
    if k == MK_ARG() { return "arg   " }
    if k == MK_OFFS() { return "offs  " }
    if k == MK_MEMS() { return "mems  " }
    if k == MK_CALL() { return "call  " }
    if k == MK_DEFS() { return "defs  " }
    if k == MK_RET() { return "ret   " }
    if k == MK_BR() { return "br    " }
    if k == MK_JMP() { return "jmp   " }
    if k == MK_SWITCH() { return "switch" }
    if k == MK_CHK() { return "chk   " }
    if k == MK_TRAP() { return "trap  " }
    if k == MK_DEAD() { return "dead  " }
    return "chkqc "
}

fn tool_mir_ins(mut b: Bytes, c: A64, i: int) {
    let kind = c.p.f[i] >> KIND_SHIFT()
    put_str(b, "    ")
    put_str(b, kind_name(kind))
    put(b, 32)
    put_hex(b, c.p.w[i], 8)
    put(b, 32)
    put_reg(b, c.p.d[i])
    put(b, 32)
    put_reg(b, c.p.n[i])
    put(b, 32)
    put_reg(b, c.p.m[i])
    put(b, 32)
    put_reg(b, c.p.a[i])
    put_str(b, "  x ")
    put_int(b, c.p.x[i])
    put_str(b, " y ")
    put_int(b, c.p.y[i])
    if kind == MK_CALL() || kind == MK_DEFS() || kind == MK_RET() {
        mut j = if kind == MK_CALL() { c.c.list.d[c.p.x[i]] } else { c.p.x[i] }
        let end = j + (if kind == MK_CALL() { c.c.count.d[c.p.x[i]] } else { c.p.y[i] })
        put_str(b, " :")
        while j < end {
            put(b, 32)
            put_reg(b, c.l.dst.d[j])
            put(b, 61)
            put_reg(b, c.l.src.d[j])
            j += 1
        }
    }
    put(b, 10)
}

fn tool_mir(mut b: Bytes, mut m: Ir) {
    a64_prepare(m)
    mut c = a64_new(m)
    let order = call_order(m)
    mut i = 0
    while i < order.n {
        sl_function(c, m, order.d[i])
        put_name(b, m.names, m.fun.name[order.d[i]])
        tool_line(b, ":")
        mut n = 0
        while n < c.b.n {
            put_str(b, "  block ")
            put_int(b, n)
            put_str(b, " freq ")
            put_int(b, c.b.freq.d[n])
            put_str(b, " to")
            mut j = 0
            while j < c.b.sn.d[n] {
                put(b, 32)
                put_int(b, c.b.succ.d[c.b.sat.d[n] + j])
                j += 1
            }
            put(b, 10)
            j = c.b.phat.d[n]
            while j < c.b.phat.d[n] + c.b.phn.d[n] {
                put_str(b, "    phi ")
                put_reg(b, c.h.reg.d[j])
                mut k = 0
                while k < c.b.pn.d[n] {
                    put(b, 32)
                    put_reg(b, c.h.arg.d[c.h.at.d[j] + k])
                    k += 1
                }
                put(b, 10)
                j += 1
            }
            mut s = c.b.sp.d[n]
            while s < c.b.sp.d[n] + c.b.spn.d[n] {
                mut k = 0
                while k < c.sp.n.d[s] {
                    tool_mir_ins(b, c, c.sp.at.d[s] + k)
                    k += 1
                }
                s += 1
            }
            n += 1
        }
        i += 1
    }
}
