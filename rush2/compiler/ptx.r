// PTX text of one kernel: from RIR to what the driver of NVIDIA compiles. docs/gpu.md, docs/ir.md
//
//   mut p = ptx_new(80)                      target sm_80, the oldest one; the text runs on every later card
//   ptx_kernel(p, m, f, name, env, dims, o)  f = function (i64 x, i64 y, i64 z, i64 env) without calls (gpu_expand),
//                                            name = what the entry is called (ptx_name writes it in letters of PTX),
//                                            env = bytes of the environment, dims = 1, 2 or 3 indices are used
//   false: m.bad and m.msg say why. Afterwards p.t.site has the site of every check; the record of a launch names the check
//
// The kernel is an entry with eight parameters: address of the trap record, nx, ny, nz (the whole grid), x0, y0, z0
// (the round of thread 0, for launches that are cut into parts), environment. The launcher finds out about the rest
// from the first line of the text (ptx_head). One value of RIR is one register of PTX, the
// assembler of the driver gives out the real registers. PTX has free jumps, so blocks are written as they are.
//
// Every addition and multiplication carries .rn, because without a rounding mode the assembler may fuse them, and for
// f32 .ftz: a subnormal number counts as zero in a kernel on every machine. .approx is never written.

struct PtxAt {                          // an address, see ptx_place
    base: int, idx: int, ext: int, scale: int, off: int,
    reg: int, space: int,
    seen: Ints                          // sums that this block has already in a register: base, idx, ext + 4 * scale, register
}
// Checks of the text by number: which site of the module, operands; wide = 1: extend i32 with zeros
struct PtxFail { site: Ints, left: Ints, right: Ints, wide: Ints }
struct PtxEdge {                        // jumps that carry values for phis, ptx_flow.r
    to: Ints, label: Ints,              // jumps that are still to be written
    seen: Ints, seek: Ints,             // block to its label in this list + 1; block to the pair of its phis looked at last
    move_to: Ints, move_from: Ints, temp: Ints,
    reads: Ints, row: Ints, ready: Ints
}
struct Ptx {
    o: Bytes,                           // body of the entry
    g: Cfg,
    num: Ints,                          // value to its register, -1 = none yet
    bit: Ints,                          // -1 = no truth value, -2 = lives in a predicate that has no number yet
    wants: Ints,                        // 1 = somebody reads the predicate, 2 = the register, 4 = the name of a slot
    space: Ints,                        // where the address points to, SP_*
    regs: i64_buf, top: i64_buf,        // registers of each class; temporaries of the pattern that is written
    near: i64_buf,                      // registers with the position of the round inside of the part that runs, -1 = 0
    force: i64_buf,                     // operands that a pattern needs in a register
    kernel: int, env: int, dims: int, target: int,
    byref: bool,                        // the environment is an address in device memory
    f: int, labels: int,
    a: int, b: int, c: int,             // operands of the next pattern
    x: int, y: int, w: int, w2: int,    // numbers of the next pattern, width of the operation and of its source
    at: PtxAt, t: PtxFail, e: PtxEdge,
    tabs: Ints                          // data of the module that the kernel reads
}

// Classes of registers
fn RC_P() -> int { return 0 }
fn RC_H() -> int { return 1 }
fn RC_R() -> int { return 2 }
fn RC_Q() -> int { return 3 }
fn RC_F() -> int { return 4 }
fn RC_D() -> int { return 5 }

fn SP_NONE() -> int { return 0 }        // a number, or an address whose origin is not known
fn SP_GLOBAL() -> int { return 1 }
fn SP_LOCAL() -> int { return 2 }
fn SP_PARAM() -> int { return 3 }       // the environment while it is a parameter
fn SP_ENV() -> int { return 4 }         // read from the environment: if it is an address, then of device memory
fn SP_ANY() -> int { return 5 }         // slots and device memory mixed

// More than this does not fit into the parameters of a kernel on every card (4096 bytes together)
fn PTX_ENV_MAX() -> int { return 4000 }

fn ptx_new(target: int) -> Ptx {
    return Ptx {
        o: bytes_new(16384), g: cfg_new(),
        num: ints_new(1024), bit: ints_new(1024), wants: ints_new(1024), space: ints_new(1024),
        regs: i64_buf(8), top: i64_buf(8), near: i64_buf(4), force: i64_buf(8),
        kernel: 0, env: 0, dims: 3, target: target, byref: false, f: 0, labels: 0,
        a: 0 - 1, b: 0 - 1, c: 0 - 1, x: 0, y: 0, w: 32, w2: 32,
        at: PtxAt { base: 0, idx: 0, ext: 0, scale: 0, off: 0, reg: 0, space: 0, seen: ints_new(64) },
        t: PtxFail { site: ints_new(64), left: ints_new(64), right: ints_new(64), wide: ints_new(64) },
        e: PtxEdge {
            to: ints_new(16), label: ints_new(16), seen: ints_new(64), seek: ints_new(64),
            move_to: ints_new(16), move_from: ints_new(16), temp: ints_new(16),
            reads: ints_new(1024), row: ints_new(1024), ready: ints_new(16)
        },
        tabs: ints_new(8)
    }
}

// ---- messages ----------------------------------------------------------------------------------------------------
fn ptx_fail(mut m: Ir, v: int, what: str, repair: str) {
    if m.bad != 0 { return }
    m.bad = 1
    m.msg.n = 0
    if v >= 0 {
        if m.ins.pos[v] != 0 {
            put_str(m.msg, "line ")
            put_int(m.msg, pos_line(m.ins.pos[v]))
            put_str(m.msg, ": ")
        }
        put_str(m.msg, "GPU kernel, ")
        put_name(m.msg, m.names, m.ops.name[m.ins.op[v]])
        put_str(m.msg, ": ")
    } else {
        put_str(m.msg, "GPU kernel: ")
    }
    put_str(m.msg, what)
    put_str(m.msg, "; ")
    put_str(m.msg, repair)
}

// ---- names and registers ---------------------------------------------------------------------------------------------
// Letters, digits, _ and $ stay, every other byte becomes _ and two hexadecimal digits. A $ at the end keeps names
// without one apart from the words of PTX
fn ptx_name(mut o: Bytes, t: Names, id: int) {
    let s = t.start.d[id]
    let n = t.size.d[id]
    mut dollar = false
    mut i = 0
    while i < n {
        let c = t.text.d[s + i]
        let digit = c >= 48 && c <= 57
        if i == 0 && (digit || !rd_is_word(c) || c == 36 || c == 95) { put_str(o, "k_") }
        if rd_is_word(c) {
            put(o, c)
            if c == 36 { dollar = true }
        } else {
            put(o, 95)
            put_hex(o, c, 2)
        }
        i += 1
    }
    if n == 0 { put_str(o, "kernel") }
    if !dollar { put(o, 36) }
}

fn ptx_class(ty: int) -> int { return ty + 1 }

fn ptx_reg(mut o: Bytes, class: int, n: int) {
    put(o, 37)
    if class == RC_P() { put(o, 112) }
    else if class == RC_H() { put_str(o, "rs") }
    else if class == RC_R() { put(o, 114) }
    else if class == RC_Q() { put_str(o, "rd") }
    else if class == RC_F() { put(o, 102) }
    else { put_str(o, "fd") }
    put_int(o, n)
}

fn ptx_new_reg(mut p: Ptx, class: int) -> int {
    let n = p.regs[class]
    p.regs[class] = n + 1
    return n
}

// Operands -2, -3, -4 are x, y, z of the round in their 32 bits, the registers 0, 1, 2
fn ptx_round32(axis: int) -> int { return 0 - 2 - axis }
fn ptx_type(m: Ir, v: int) -> int { if v < 0 { return T_I32() } ; return m.ins.ty[v] }

// The register of a value
fn ptx_num(mut p: Ptx, m: Ir, v: int) -> int {
    if v < 0 { return 0 - 2 - v }
    if p.num.d[v] < 0 { p.num.d[v] = ptx_new_reg(p, ptx_class(m.ins.ty[v])) }
    return p.num.d[v]
}

fn ptx_is_const(m: Ir, v: int) -> bool { if v < 0 { return false } ; return m.ins.op[v] == O_CONST() || m.ins.op[v] == O_UNDEF() }

fn ptx_const_of(m: Ir, v: int) -> int {
    if m.ins.op[v] == O_UNDEF() { return 0 }
    if m.ins.ty[v] == T_I32() { return (m.ins.x[v] << 32) >> 32 }
    return m.ins.x[v]
}

fn ptx_put_const(mut o: Bytes, ty: int, x: int) {
    if ty == T_F32() {
        put_str(o, "0f")
        put_hex(o, x, 8)
    } else if ty == T_F64() {
        put_str(o, "0d")
        put_hex(o, x, 16)
    } else {
        put_int(o, x)
    }
}

// A value as an operand: its register, or the number itself
fn ptx_put(mut p: Ptx, m: Ir, v: int) {
    if ptx_is_const(m, v) {
        ptx_put_const(p.o, m.ins.ty[v], ptx_const_of(m, v))
    } else {
        ptx_reg(p.o, ptx_class(ptx_type(m, v)), ptx_num(p, m, v))
    }
}

fn ptx_mov(mut o: Bytes, class: int) {
    put_str(o, "	mov.")
    if class == RC_R() { put_str(o, "b32 ") }
    else if class == RC_Q() { put_str(o, "b64 ") }
    else if class == RC_F() { put_str(o, "f32 ") }
    else { put_str(o, "f64 ") }
}

fn ptx_end(mut o: Bytes) {
    put(o, 59)
    put(o, 10)
}

// The number of a register that holds the value; constants get a new one
fn ptx_in_reg(mut p: Ptx, m: Ir, v: int) -> int {
    if !ptx_is_const(m, v) { return ptx_num(p, m, v) }
    let class = ptx_class(m.ins.ty[v])
    let n = ptx_new_reg(p, class)
    ptx_mov(p.o, class)
    ptx_reg(p.o, class, n)
    put_str(p.o, ", ")
    ptx_put_const(p.o, m.ins.ty[v], ptx_const_of(m, v))
    ptx_end(p.o)
    return n
}

// ---- patterns ----------------------------------------------------------------------------------------------------------
fn ptx_put_width(mut o: Bytes, c: int, w: int) {
    put(o, c)
    put_int(o, w)
}

// Writes instructions from a pattern for the value v. The letter behind a $ stands for
//   d            the register of v
//   a b c        operands p.a p.b p.c, constants as numbers;  A B C  the same, always in a register
//   s u t f      type of the operation: s32, u32, b32, f32 with the width p.w;  S U T F  with the width p.w2
//   g            ftz.f32 or f64, by p.w: for everything that computes
//   x y          the numbers p.x and p.y
//   D            the predicate of v
//   M N          the address made last: [register + offset] and its space with a dot;  n  the space p.y
//   p0 h0 r0 q0 e0 k0   temporaries: predicate, b16, b32, b64, f32, f64;  i0 z0  integer, float of the width p.w
//   L0           a label of this pattern
// ; ends an instruction, < and > are the braces of a pair of registers (the seed reads a brace in a string itself)
fn px(mut p: Ptx, m: Ir, v: int, t: str) {
    let n = len(t)
    mut i = 0
    p.force[0] = 0 - 1
    p.force[1] = 0 - 1
    p.force[2] = 0 - 1
    // All registers that stay get their numbers first, the temporaries follow behind them
    while i < n {
        if t[i] == 36 {
            px_prepare(p, m, v, t[i + 1])
            i += 1
        }
        i += 1
    }
    i = 0
    while i < 8 {
        p.top[i] = 0
        i += 1
    }
    put(p.o, 9)
    i = 0
    while i < n {
        let c = t[i]
        if c == 36 {
            i += px_letter(p, m, v, t[i + 1], if i + 2 < n { t[i + 2] - 48 } else { 0 })
        } else if c == 59 {
            ptx_end(p.o)
            put(p.o, 9)
        } else if c == 60 || c == 62 {
            put(p.o, if c == 60 { 123 } else { 125 })
        } else {
            put(p.o, c)
        }
        i += 1
    }
    ptx_end(p.o)
    i = 0
    while i < 6 {
        p.regs[i] = p.regs[i] + p.top[i]
        i += 1
    }
    p.labels += p.top[6]
}

fn px_prepare(mut p: Ptx, m: Ir, v: int, c: int) {
    if c == 100 { ptx_num(p, m, v) }
    if c == 68 { if p.bit.d[v] < 0 { p.bit.d[v] = ptx_new_reg(p, RC_P()) } }
    let k = if c >= 97 { c - 97 } else { c - 65 }
    if k >= 0 && k < 3 {
        let u = if k == 0 { p.a } else if k == 1 { p.b } else { p.c }
        if c >= 97 {
            if !ptx_is_const(m, u) { ptx_num(p, m, u) }
        } else if p.force[k] < 0 {
            p.force[k] = ptx_in_reg(p, m, u)
        }
    }
}

// Writes what the letter c stands for; returns how many letters it took
fn px_letter(mut p: Ptx, m: Ir, v: int, c: int, digit: int) -> int {
    if c == 100 {
        ptx_reg(p.o, ptx_class(m.ins.ty[v]), ptx_num(p, m, v))
        return 1
    }
    if c >= 97 && c <= 99 {
        ptx_put(p, m, if c == 97 { p.a } else if c == 98 { p.b } else { p.c })
        return 1
    }
    if c >= 65 && c <= 67 {
        let u = if c == 65 { p.a } else if c == 66 { p.b } else { p.c }
        ptx_reg(p.o, ptx_class(ptx_type(m, u)), p.force[c - 65])
        return 1
    }
    if c == 115 || c == 117 || c == 102 {
        ptx_put_width(p.o, c, p.w)
        return 1
    }
    if c == 116 {
        ptx_put_width(p.o, 98, p.w)
        return 1
    }
    if c == 103 {
        put_str(p.o, if p.w == 32 { "ftz.f32" } else { "f64" })
        return 1
    }
    if c == 83 || c == 85 || c == 70 {
        ptx_put_width(p.o, c + 32, p.w2)
        return 1
    }
    if c == 84 {
        ptx_put_width(p.o, 98, p.w2)
        return 1
    }
    if c == 120 || c == 121 {
        put_int(p.o, if c == 120 { p.x } else { p.y })
        return 1
    }
    if c == 68 {
        ptx_reg(p.o, RC_P(), p.bit.d[v])
        return 1
    }
    if c == 77 {
        ptx_put_address(p, m)
        return 1
    }
    if c == 78 || c == 110 {
        ptx_put_space(p.o, if c == 78 { p.at.space } else { p.y })
        return 1
    }
    if c == 76 {
        put(p.o, 76)
        put_int(p.o, p.labels + digit)
        p.top[6] = max2(p.top[6], digit + 1)
        return 2
    }
    let class = px_temp(c, p.w)
    ptx_reg(p.o, class, p.regs[class] + digit)
    p.top[class] = max2(p.top[class], digit + 1)
    return 2
}

fn px_temp(c: int, w: int) -> int {
    if c == 112 { return RC_P() }
    if c == 104 { return RC_H() }
    if c == 114 { return RC_R() }
    if c == 113 { return RC_Q() }
    if c == 101 { return RC_F() }
    if c == 107 { return RC_D() }
    if c == 105 { return if w == 32 { RC_R() } else { RC_Q() } }
    return if w == 32 { RC_F() } else { RC_D() }
}

// The first predicate of the pattern written last
fn px_pred(p: Ptx) -> int { return p.regs[0] - p.top[0] }

fn px_abc(mut p: Ptx, m: Ir, v: int) {
    p.a = m.ins.a[v]
    p.b = m.ins.b[v]
    p.c = m.ins.c[v]
    p.w = ptx_width(m.ins.ty[v])
    p.w2 = if p.a >= 0 { ptx_width(m.ins.ty[p.a]) } else { p.w }
}

fn ptx_width(ty: int) -> int { if ty == T_I64() || ty == T_F64() { return 64 } ; return 32 }

// ---- what a kernel may contain -----------------------------------------------------------------------------------------
fn PTX_LOCAL_MAX() -> int { return 524288 }     // memory of its own that a thread can have

// The verifier of RIR compares the types of operands with each other. Whether the operation exists for them is asked here
fn ptx_form(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let k = m.ins.k[v]
    let whole = ty == T_I32() || ty == T_I64()
    let real = ty == T_F32() || ty == T_F64()
    // Numbers of sites go into the lower half of a word of the record
    if op >= O_SADDT() && op <= O_UMULT() || op == O_CHKIDX() || op == O_CHK() || op == O_TRAP() { if m.ins.x[v] < 0 || m.ins.x[v] > 2147483647 { return false } }
    if op >= O_ADD() && op <= O_ZEXT16() || op >= O_SADDT() && op <= O_UMULT() { return whole }
    if op >= O_FADD() && op <= O_FNMA() { return real }
    if op == O_SEXT() || op == O_ZEXT() || op == O_ADDR() { return ty == T_I64() }
    if op == O_SLOT() { return ty == T_I64() && k >= 1 && k <= 65536 && (k & (k - 1)) == 0 }
    if op == O_TRUNC() { return ty == T_I32() }
    if op == O_FEXT() { return ty == T_F64() }
    if op == O_FCUT() { return ty == T_F32() }
    if op == O_SITOF() || op == O_UITOF() { return real && (k == T_I32() || k == T_I64()) }
    if op == O_FTOSI() || op == O_FTOUI() { return whole && (k == T_F32() || k == T_F64()) }
    if op == O_BITS() { return k >= 1 && k <= 4 && ty >= 1 && ty <= 4 && (k - ty == 2 || ty - k == 2) }
    if op == O_ICMP() { return k >> 8 == T_I32() || k >> 8 == T_I64() }
    if op == O_FCMP() { return (k >> 8 == T_F32() || k >> 8 == T_F64()) && (k & 255) <= C_GE() }
    if op == O_PARAM() { return ty == T_I64() && m.ins.x[v] >= 0 && m.ins.x[v] < 4 }
    if op == O_LOAD() {
        let e = k & 15
        if e < M_I64() { return whole }
        if e == M_I64() { return ty == T_I64() }
        if e <= M_F32() { return ty == T_F32() }
        return e == M_F64() && ty == T_F64() || e == M_V()
    }
    if op == O_STORE() {
        let t = m.ins.ty[m.ins.c[v]]
        return (k & 15) >= M_I64() || t == T_I32() || t == T_I64()
    }
    if op == O_CONST() || op == O_PHI() || op == O_SELECT() || op == O_UNDEF() { return ty != T_NONE() }
    return true
}

fn ptx_forms(p: Ptx, mut m: Ir) {
    mut room = 0
    mut i = 0
    while i < p.g.order.n && m.bad == 0 {
        mut v = m.blk.first[p.g.order.d[i]]
        while v >= 0 {
            if !ptx_form(m, v) { ptx_fail(m, v, "the operation does not exist for these types or numbers", "this is a mistake of the front end") }
            if m.ins.op[v] == O_SLOT() {
                room = min2(room + 65536, room + max2(m.ins.x[v], 0))
                if m.ins.x[v] < 0 || m.ins.x[v] > PTX_LOCAL_MAX() || room > PTX_LOCAL_MAX() {
                    ptx_fail(m, v, "the arrays of one round need more than 512 KiB", "make them smaller, or give every round its part of an array from outside")
                }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// ---- what is read ------------------------------------------------------------------------------------------------------
// Is the value the outcome of a comparison, or made of such outcomes? Then it lives in a predicate
fn ptx_boolean(p: Ptx, m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_ICMP() || op == O_FCMP() { return true }
    if op == O_AND() || op == O_OR() || op == O_XOR() {
        if m.ins.ty[v] != T_I32() { return false }
        return p.bit.d[m.ins.a[v]] == 0 - 2 && p.bit.d[m.ins.b[v]] == 0 - 2
    }
    return false
}

fn ptx_want(mut p: Ptx, u: int, how: int) { if u >= 0 { p.wants.d[u] = bor(p.wants.d[u], how) } }

// Marks of predicates first (operands before results), then wishes from the end to the start
fn ptx_scan(mut p: Ptx, mut m: Ir) {
    ints_fill(p.num, m.ins.n, 0 - 1)
    ints_fill(p.bit, m.ins.n, 0 - 1)
    ints_fill(p.wants, m.ins.n, 0)
    mut i = 0
    while i < p.g.order.n {
        mut v = m.blk.first[p.g.order.d[i]]
        while v >= 0 {
            if ptx_boolean(p, m, v) { p.bit.d[v] = 0 - 2 }
            v = m.ins.nx[v]
        }
        i += 1
    }
    // Phis of loops read values that are marked later, so they come first
    i = 0
    while i < p.g.order.n {
        mut u = m.blk.first[p.g.order.d[i]]
        while u >= 0 {
            if m.ins.op[u] != O_PHI() { break }
            mut k = 0
            while k < m.ins.b[u] {
                ptx_want(p, use_at(m, u, k), 2)
                k += 1
            }
            u = m.ins.nx[u]
        }
        i += 1
    }
    i = p.g.order.n - 1
    while i >= 0 && m.bad == 0 {
        mut q = m.blk.last[p.g.order.d[i]]
        while q >= 0 {
            ptx_scan_one(p, m, q)
            q = m.ins.pv[q]
        }
        i -= 1
    }
}

fn ptx_scan_one(mut p: Ptx, mut m: Ir, v: int) {
    let op = m.ins.op[v]
    if op == O_PHI() { return }
    if op == O_CALL() || op == O_CALLP() || op == O_PROJ() {
        ptx_fail(m, v, "a call is left in the kernel", "expand the calls with gpu_expand first")
        return
    }
    if op == O_CALLX() {
        let wg = gpu_is_wg(m, v)
        if wg > 0 {
            if wg >= 5 { p.near[3] = 1 }
            for i in irange(0, n_uses(m, v)) { ptx_want(p, use_at(m, v, i), 2) }
            return
        }
        if ptx_known(m, m.ins.x[v]) == 0 {
            ptx_fail(m, v, "a C function cannot be called on a GPU", "use the functions of math, which are Rush code; only the exact ones of docs/gpu.md, section 5, may stay calls")
            return
        }
    }
    if op >= O_VSPLAT() && op != O_PREFETCH() || m.ins.ty[v] == T_V() {
        ptx_fail(m, v, "vector operations do not exist here", "lower the kernel without lanes")
        return
    }
    // A value nobody reads is not computed. Loads count as such values
    if p.wants.d[v] == 0 && (m.ops.flags[op] & 2) == 0 { return }
    if op == O_BR() || op == O_CHK() || op == O_SELECT() {
        let cond = m.ins.a[v]
        ptx_want(p, cond, if p.bit.d[cond] == 0 - 2 { 1 } else { 2 })
        if op == O_SELECT() {
            ptx_want(p, m.ins.b[v], 2)
            ptx_want(p, m.ins.c[v], 2)
        }
        return
    }
    if p.bit.d[v] == 0 - 2 && op != O_ICMP() && op != O_FCMP() {
        if (p.wants.d[v] & 1) != 0 {
            ptx_want(p, m.ins.a[v], 1)
            ptx_want(p, m.ins.b[v], 1)
            return
        }
    }
    if op == O_LOAD() || op == O_STORE() || op >= O_ALOAD() && op <= O_ACAS() {
        // The address is taken apart, some of its parts need no register
        ptx_place_of(p, m, v)
        ptx_want(p, p.at.base, if ptx_named(p, m) { 4 } else { 2 })
        ptx_want(p, p.at.idx, 2)
        if op != O_LOAD() {
            ptx_want(p, m.ins.c[v], 2)
            if op != O_STORE() { ptx_want(p, m.ins.b[v], 2) }
        }
        return
    }
    if op == O_CHKIDX() {
        if ptx_near_index(m, v) {
            ptx_want(p, ptx_inner(m, m.ins.a[v]), 2)
            ptx_want(p, ptx_inner(m, m.ins.b[v]), 2)
        }
    }
    if ptx_product(m, v) != 0 {
        ptx_want(p, ptx_inner(m, m.ins.a[v]), 2)
        ptx_want(p, ptx_inner(m, m.ins.b[v]), 2)
        return
    }
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        ptx_want(p, use_at(m, v, i), 2)
        i += 1
    }
}

// ---- address spaces -----------------------------------------------------------------------------------------------------
fn ptx_is_place(s: int) -> bool { return s == SP_GLOBAL() || s == SP_LOCAL() || s == SP_PARAM() || s == SP_ANY() }

// Two values that meet in a phi or select. -1 = not known yet
fn ptx_join(a: int, b: int) -> int {
    if a == b || b < 0 { return a }
    if a < 0 { return b }
    let low = min2(a, b)
    let high = max2(a, b)
    if high == SP_ENV() {
        if low == SP_NONE() || low == SP_GLOBAL() { return low }
    }
    return SP_ANY()
}

fn ptx_space_of(p: Ptx, m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if op == O_PARAM() {
        if m.ins.x[v] != 3 { return SP_NONE() }
        return if p.byref { SP_GLOBAL() } else { SP_PARAM() }
    }
    if op == O_SLOT() { return SP_LOCAL() }
    if op == O_ADDR() { return SP_GLOBAL() }
    if op == O_LOAD() { return if p.space.d[m.ins.a[v]] == SP_PARAM() || p.byref && ptx_from_env(m, m.ins.a[v]) { SP_ENV() } else { SP_NONE() } }
    if op == O_SELECT() { return ptx_join(p.space.d[m.ins.b[v]], p.space.d[m.ins.c[v]]) }
    if op == O_PHI() {
        mut s = 0 - 1
        mut i = 0
        while i < m.ins.b[v] {
            s = ptx_join(s, p.space.d[use_at(m, v, i)])
            i += 1
        }
        // Once mixed, always mixed: so the search comes to an end
        return if p.space.d[v] == SP_ANY() { SP_ANY() } else { s }
    }
    if op == O_ADD() || op == O_SADDT() || op == O_UADDT() || op == O_AND() || op == O_OR() {
        let x = p.space.d[m.ins.a[v]]
        let y = p.space.d[m.ins.b[v]]
        if x < 0 || y < 0 { return max2(x, y) }
        if ptx_is_place(x) { return x }
        if ptx_is_place(y) { return y }
        return max2(x, y)
    }
    if op == O_SUB() || op == O_SSUBT() || op == O_USUBT() {
        if ptx_is_place(p.space.d[m.ins.b[v]]) { return SP_NONE() }
        return p.space.d[m.ins.a[v]]
    }
    return SP_NONE()
}

// Is the address the environment itself plus a number?
fn ptx_from_env(m: Ir, v: int) -> bool {
    mut u = v
    while m.ins.op[u] == O_ADD() { u = m.ins.a[u] }
    return m.ins.op[u] == O_PARAM()
}

fn ptx_spaces(mut p: Ptx, mut m: Ir) {
    ints_fill(p.space, m.ins.n, 0 - 1)
    mut again = true
    mut turns = 0
    while again {
        if turns > 100 {
            ptx_fail(m, 0 - 1, "the origin of an address cannot be followed", "do not exchange addresses with numbers in a loop")
            return
        }
        again = false
        mut i = 0
        while i < p.g.order.n {
            mut v = m.blk.first[p.g.order.d[i]]
            while v >= 0 {
                let s = if m.ins.ty[v] == T_I64() { ptx_space_of(p, m, v) } else { SP_NONE() }
                if s != p.space.d[v] {
                    p.space.d[v] = s
                    again = true
                }
                v = m.ins.nx[v]
            }
            i += 1
        }
        turns += 1
    }
}

// May operand k of the instruction be an address of the parameter space?
fn ptx_env_fits(m: Ir, v: int, k: int) -> bool {
    let op = m.ins.op[v]
    if op == O_LOAD() { return k == 0 }
    if op == O_MCOPY() { return k == 1 }
    return op == O_ICMP() || op == O_SUB()
}

// The parameter space cannot be mixed with others or stored somewhere: then the environment has to be device
// memory. True when the kernel needs that
fn ptx_env_escapes(p: Ptx, mut m: Ir) -> bool {
    mut i = 0
    while i < p.g.order.n {
        mut v = m.blk.first[p.g.order.d[i]]
        while v >= 0 {
            let op = m.ins.op[v]
            let n = n_uses(m, v)
            mut k = 0
            while k < n {
                let u = use_at(m, v, k)
                if u >= 0 {
                    if p.space.d[u] == SP_PARAM() && p.space.d[v] != SP_PARAM() && !ptx_env_fits(m, v, k) {
                        if k == 0 && (m.ops.flags[op] & 16) != 0 {
                            ptx_fail(m, v, "the environment is read only", "copy the captured value into a variable of the round")
                            return false
                        }
                        return true
                    }
                }
                k += 1
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return false
}

// The register of an i64 value; the address of a slot in a form that works together with device addresses
fn ptx_any(mut p: Ptx, m: Ir, v: int) -> int {
    let n = ptx_in_reg(p, m, v)
    if p.space.d[v] != SP_LOCAL() { return n }
    let q = ptx_new_reg(p, RC_Q())
    put_str(p.o, "	cvta.local.u64 ")
    ptx_reg(p.o, RC_Q(), q)
    put_str(p.o, ", ")
    ptx_reg(p.o, RC_Q(), n)
    ptx_end(p.o)
    return q
}

// ---- the whole kernel ----------------------------------------------------------------------------------------------------
fn ptx_kernel(mut p: Ptx, mut m: Ir, f: int, name: int, env: int, dims: int, mut o: Bytes) -> bool {
    if m.bad != 0 { return false }
    p.f = f
    p.kernel = name
    p.env = (max2(env, 8) + 7) & (0 - 8)
    p.dims = dims
    p.byref = p.env > PTX_ENV_MAX()
    mut plain = m.fun.nparams[f] == 4 && m.fun.nrets[f] == 0
    for j in irange(0, if plain { 4 } else { 0 }) { if m.pool.d[m.fun.params[f] + j] != T_I64() { plain = false } }
    if !plain {
        ptx_fail(m, 0 - 1, "the function must be (i64 x, i64 y, i64 z, i64 env) without results", "give captured values through the environment")
        return false
    }
    cfg_build(p.g, m, f)
    ptx_forms(p, m)
    if m.bad != 0 { return false }
    ptx_spaces(p, m)
    let escapes = ptx_env_escapes(p, m)
    if escapes && !p.byref {
        p.byref = true
        ptx_spaces(p, m)
    }
    ptx_scan(p, m)
    if m.bad != 0 { return false }
    ptx_reset(p, m)
    ptx_enter(p, m)
    if p.near[3] != 0 {
        let r_i = ptx_new_reg(p, RC_R())
        let r_s = ptx_new_reg(p, RC_R())
        let r_o = ptx_new_reg(p, RC_R())
        let p_c = ptx_new_reg(p, RC_P())
        let rd_b = ptx_new_reg(p, RC_Q())
        let rd_o = ptx_new_reg(p, RC_Q())
        put_str(p.o, "	mov.u32 ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", %tid.x") ; ptx_end(p.o)
        put_str(p.o, "	mov.u32 ") ; ptx_reg(p.o, RC_R(), r_s) ; put_str(p.o, ", %ntid.x") ; ptx_end(p.o)
        put_str(p.o, "	mov.u64 ") ; ptx_reg(p.o, RC_Q(), rd_b) ; put_str(p.o, ", rt_wg") ; ptx_end(p.o)
        put_str(p.o, "WG_INIT_LOOP:") ; put(p.o, 10)
        put_str(p.o, "	setp.ge.u32 ") ; ptx_reg(p.o, RC_P(), p_c) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", 4096") ; ptx_end(p.o)
        put_str(p.o, "	@") ; ptx_reg(p.o, RC_P(), p_c) ; put_str(p.o, " bra WG_INIT_DONE") ; ptx_end(p.o)
        put_str(p.o, "	shl.b32 ") ; ptx_reg(p.o, RC_R(), r_o) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", 2") ; ptx_end(p.o)
        put_str(p.o, "	cvt.u64.u32 ") ; ptx_reg(p.o, RC_Q(), rd_o) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_R(), r_o) ; ptx_end(p.o)
        put_str(p.o, "	add.u64 ") ; ptx_reg(p.o, RC_Q(), rd_o) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_Q(), rd_b) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_Q(), rd_o) ; ptx_end(p.o)
        put_str(p.o, "	st.shared.u32 [") ; ptx_reg(p.o, RC_Q(), rd_o) ; put_str(p.o, "], 0") ; ptx_end(p.o)
        put_str(p.o, "	add.u32 ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_R(), r_s) ; ptx_end(p.o)
        put_str(p.o, "	bra WG_INIT_LOOP") ; ptx_end(p.o)
        put_str(p.o, "WG_INIT_DONE:") ; put(p.o, 10)
        put_str(p.o, "	bar.sync 0") ; ptx_end(p.o)
    }
    mut i = 0
    while i < p.g.order.n && m.bad == 0 {
        ptx_block(p, m, p.g.order.d[i], if i + 1 < p.g.order.n { p.g.order.d[i + 1] } else { 0 - 1 })
        i += 1
    }
    if m.bad != 0 { return false }
    put_str(p.o, "DONE:")
    put(p.o, 10)
    put_str(p.o, "	ret")
    ptx_end(p.o)
    ptx_failures(p, m)
    ptx_head(p, m, o)
    put_slice(o, p.o.d, 0, p.o.n)
    put(o, 125)
    put(o, 10)
    return m.bad == 0
}

fn ptx_reset(mut p: Ptx, m: Ir) {
    p.o.n = 0
    mut i = 0
    while i < 8 {
        p.regs[i] = 0
        p.top[i] = 0
        i += 1
    }
    p.labels = 0
    p.t.site.n = 0
    p.t.left.n = 0
    p.t.right.n = 0
    p.t.wide.n = 0
    ints_fill(p.e.seen, m.blk.n, 0)
    ints_fill(p.e.seek, m.blk.n, 0)
    ints_fill(p.e.reads, m.ins.n, 0)
    ints_fill(p.e.row, m.ins.n, 0)
    p.tabs.n = 0
    // The first registers are fixed: b32 0 1 2 = x y z
    p.regs[2] = 3
}

fn ptx_param(mut o: Bytes, p: Ptx, m: Ir, what: str) {
    ptx_name(o, m.names, p.kernel)
    put_str(o, what)
}

// Parameters nx and x0, ny and y0, nz and z0
fn ptx_load_index(mut p: Ptx, m: Ir, reg: int, axis: int, what: str) {
    let origin = what[1] == 120
    put_str(p.o, "	ld.param.u32 ")
    ptx_reg(p.o, RC_R(), reg)
    put_str(p.o, ", [")
    ptx_param(p.o, p, m, if origin { "_" } else { what })
    put(p.o, axis)
    if origin { put(p.o, 48) }
    put(p.o, 93)
    ptx_end(p.o)
}

fn ptx_index(mut p: Ptx, m: Ir, axis: int) {
    let c = 120 + axis
    let n = ptx_new_reg(p, RC_R())
    ptx_new_reg(p, RC_R())
    ptx_new_reg(p, RC_R())
    let first = ptx_new_reg(p, RC_R())
    let near = ptx_new_reg(p, RC_R())
    p.near[axis] = near
    let limit = ptx_new_reg(p, RC_R())
    let q = ptx_new_reg(p, RC_P())
    mut i = 0
    while i < 3 {
        put_str(p.o, "	mov.u32 ")
        ptx_reg(p.o, RC_R(), n + i)
        put_str(p.o, if i == 0 { ", %ctaid." } else if i == 1 { ", %ntid." } else { ", %tid." })
        put(p.o, c)
        ptx_end(p.o)
        i += 1
    }
    ptx_load_index(p, m, first, c, "_x")
    ptx_load_index(p, m, limit, c, "_n")
    put_str(p.o, "	mad.lo.s32 ")
    ptx_reg(p.o, RC_R(), near)
    i = 0
    while i < 3 {
        put_str(p.o, ", ")
        ptx_reg(p.o, RC_R(), n + i)
        i += 1
    }
    ptx_end(p.o)
    put_str(p.o, "	add.s32 ")
    ptx_reg(p.o, RC_R(), axis)
    put_str(p.o, ", ")
    ptx_reg(p.o, RC_R(), near)
    put_str(p.o, ", ")
    ptx_reg(p.o, RC_R(), first)
    ptx_end(p.o)
    put_str(p.o, "	setp.ge.u32 ")
    ptx_reg(p.o, RC_P(), q)
    put_str(p.o, ", ")
    ptx_reg(p.o, RC_R(), axis)
    put_str(p.o, ", ")
    ptx_reg(p.o, RC_R(), limit)
    ptx_end(p.o)
    put_str(p.o, "	@")
    ptx_reg(p.o, RC_P(), q)
    put_str(p.o, " bra DONE")
    ptx_end(p.o)
}

// The number of the round. Blocks have a fixed size, so the last ones reach over the end of the grid
fn ptx_enter(mut p: Ptx, m: Ir) {
    mut i = 0
    while i < 3 {
        p.near[i] = 0 - 1
        if i < p.dims {
            ptx_index(p, m, i)
        } else {
            put_str(p.o, "	mov.b32 ")
            ptx_reg(p.o, RC_R(), i)
            put_str(p.o, ", 0")
            ptx_end(p.o)
        }
        i += 1
    }
}

fn ptx_target(mut o: Bytes, target: int) {
    // The first version of PTX that knows the target: older drivers understand nothing newer
    put_str(o, ".version ")
    if target < 86 { put_str(o, "7.0") }
    else if target == 86 { put_str(o, "7.1") }
    else if target == 87 { put_str(o, "7.4") }
    else if target == 88 { put_str(o, "9.0") }
    else if target < 100 { put_str(o, "7.8") }
    else if target < 103 { put_str(o, "8.6") }
    else if target == 120 { put_str(o, "8.7") }
    else { put_str(o, "8.8") }
    put(o, 10)
    put_str(o, ".target sm_")
    put_int(o, target)
    put(o, 10)
    put_str(o, ".address_size 64")
    put(o, 10)
    put(o, 10)
}

fn ptx_word(mut o: Bytes, name: str, x: int) {
    put(o, 32)
    put_str(o, name)
    put(o, 32)
    put_int(o, x)
}

// Everything in front of the body. The first line is for the launcher (cuda.r)
fn ptx_head(mut p: Ptx, m: Ir, mut o: Bytes) {
    put_str(o, "// rush-ptx 1")
    ptx_word(o, "env", p.env)
    ptx_word(o, "byref", b2i(p.byref))
    ptx_word(o, "dims", p.dims)
    ptx_word(o, "checks", p.t.site.n)
    put_str(o, " entry ")
    ptx_param(o, p, m, "")
    put(o, 10)
    ptx_target(o, p.target)
    mut i = 0
    while i < p.tabs.n {
        ptx_table(o, m, p.tabs.d[i], i)
        i += 1
    }
    put_str(o, ".visible .entry ")
    ptx_param(o, p, m, "")
    put(o, 40)
    put(o, 10)
    ptx_head_param(o, p, m, ".u64 .ptr .global .align 8 ", "_trap,")
    ptx_head_param(o, p, m, ".u32 ", "_nx,")
    ptx_head_param(o, p, m, ".u32 ", "_ny,")
    ptx_head_param(o, p, m, ".u32 ", "_nz,")
    ptx_head_param(o, p, m, ".u32 ", "_x0,")
    ptx_head_param(o, p, m, ".u32 ", "_y0,")
    ptx_head_param(o, p, m, ".u32 ", "_z0,")
    if p.byref {
        ptx_head_param(o, p, m, ".u64 .ptr .global .align 16 ", "_env")
    } else {
        put_str(o, "	.param .align 16 .b8 ")
        ptx_param(o, p, m, "_env[")
        put_int(o, p.env)
        put(o, 93)
        put(o, 10)
    }
    put(o, 41)
    put(o, 10)
    put(o, 123)
    put(o, 10)
    ptx_head_slots(p, m, o)
    ptx_head_regs(o, ".pred %p", p.regs[0])
    ptx_head_regs(o, ".b16 %rs", p.regs[1])
    ptx_head_regs(o, ".b32 %r", p.regs[2])
    ptx_head_regs(o, ".b64 %rd", p.regs[3])
    ptx_head_regs(o, ".f32 %f", p.regs[4])
    ptx_head_regs(o, ".f64 %fd", p.regs[5])
    if p.t.site.n > 0 {
        put_str(o, "	.reg .b32 %r_site, %r_nx, %r_ny, %r_row, %r_round, %r_l0, %r_l1, %r_r0, %r_r1")
        ptx_end(o)
        put_str(o, "	.reg .b64 %rd_left, %rd_right, %rd_trap, %rd_old, %rd_0, %rd_1, %rd_2, %rd_3, %rd_4")
        ptx_end(o)
    }
}

fn ptx_head_param(mut o: Bytes, p: Ptx, m: Ir, ty: str, what: str) {
    put_str(o, "	.param ")
    put_str(o, ty)
    ptx_param(o, p, m, what)
    put(o, 10)
}

fn ptx_head_regs(mut o: Bytes, what: str, n: int) {
    if n == 0 { return }
    put_str(o, "	.reg ")
    put_str(o, what)
    put(o, 60)
    put_int(o, n)
    put(o, 62)
    ptx_end(o)
}

// A slot carries the number of its value
fn ptx_head_slots(p: Ptx, m: Ir, mut o: Bytes) {
    if p.near[3] != 0 {
        put_str(o, "	.shared .align 16 .b8 rt_wg[16384]")
        ptx_end(o)
    }
    mut i = 0
    while i < p.g.order.n {
        mut v = m.blk.first[p.g.order.d[i]]
        while v >= 0 {
            if m.ins.op[v] == O_SLOT() {
                put_str(o, "	.local .align ")
                put_int(o, max2(m.ins.k[v], 8))
                put_str(o, " .b8 slot")
                put_int(o, v)
                put(o, 91)
                put_int(o, max2(m.ins.x[v], 1))
                put(o, 93)
                ptx_end(o)
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// Read-only data of the module becomes a table in device memory
fn ptx_table(mut o: Bytes, m: Ir, d: int, number: int) {
    put_str(o, ".global .align ")
    put_int(o, max2(m.dat.align.d[d], 1))
    put_str(o, " .b8 tab")
    put_int(o, number)
    put(o, 91)
    put_int(o, max2(m.dat.size.d[d], 1))
    put_str(o, "] = {")
    mut i = 0
    while i < m.dat.size.d[d] {
        if i > 0 { put(o, 44) }
        if (i & 31) == 0 { put(o, 10) }
        put_int(o, m.bytes.d[m.dat.start.d[d] + i])
        i += 1
    }
    if m.dat.size.d[d] == 0 { put(o, 48) }
    put(o, 125)
    ptx_end(o)
    put(o, 10)
}

// ---- failed checks ----------------------------------------------------------------------------------------------------------
// The record of a launch is five words of 64 bits, all ones before it: number of the check, left (low
// half, high half), right (low, high).
// Each has the number of the round in its upper half and is changed only by an atomic minimum, so in the end all five
// belong to the lowest round that failed. Rounds are counted inside of the part of the grid that runs. Threads that have
// failed end with exit, which the assembler understands as the end of the path, so loops with checks in them keep their
// threads together.
fn ptx_operand64(mut p: Ptx, m: Ir, v: int, wide: int, name: str) {
    if v < 0 || ptx_is_const(m, v) {
        put_str(p.o, "	mov.b64 ")
        put_str(p.o, name)
        put_str(p.o, ", ")
        if v < 0 { put(p.o, 48) }
        else if m.ins.ty[v] == T_I32() && wide != 0 { put_int(p.o, ptx_const_of(m, v) & 4294967295) }
        else { put_int(p.o, ptx_const_of(m, v)) }
    } else {
        if m.ins.ty[v] == T_I64() { put_str(p.o, "	mov.b64 ") }
        else if wide != 0 { put_str(p.o, "	cvt.u64.u32 ") }
        else { put_str(p.o, "	cvt.s64.s32 ") }
        put_str(p.o, name)
        put_str(p.o, ", ")
        ptx_put(p, m, v)
    }
    ptx_end(p.o)
}

fn ptx_failures(mut p: Ptx, m: Ir) {
    if p.t.site.n == 0 { return }
    mut i = 0
    while i < p.t.site.n {
        put(p.o, 84)
        put_int(p.o, i)
        put(p.o, 58)
        put(p.o, 10)
        put_str(p.o, "	mov.b32 %r_site, ")
        put_int(p.o, i)
        ptx_end(p.o)
        ptx_operand64(p, m, p.t.left.d[i], p.t.wide.d[i], "%rd_left")
        ptx_operand64(p, m, p.t.right.d[i], p.t.wide.d[i], "%rd_right")
        if i + 1 < p.t.site.n {
            put_str(p.o, "	bra FAIL")
            ptx_end(p.o)
        }
        i += 1
    }
    put_str(p.o, "FAIL:")
    put(p.o, 10)
    p.a = 0 - 1
    ptx_line3(p, m, "	ld.param.u32 %r_nx, [", "_nx]")
    ptx_line3(p, m, "	ld.param.u32 %r_ny, [", "_ny]")
    ptx_line3(p, m, "	ld.param.u64 %rd_trap, [", "_trap]")
    // Round = (z * ny + y) * nx + x
    ptx_round(p, "%r_row", 2, "%r_ny", 1)
    ptx_round(p, "%r_round", 0 - 1, "%r_nx", 0)
    ptx_line(p, "	mov.b64 {%r_l0, %r_l1}, %rd_left")
    ptx_line(p, "	mov.b64 {%r_r0, %r_r1}, %rd_right")
    i = 0
    while i < 5 {
        put_str(p.o, "	mov.b64 %rd_")
        put_int(p.o, i)
        put_str(p.o, ", {")
        put_str(p.o, if i == 0 { "%r_site" } else if i == 1 { "%r_l0" } else if i == 2 { "%r_l1" } else if i == 3 { "%r_r0" } else { "%r_r1" })
        put_str(p.o, ", %r_round}")
        ptx_end(p.o)
        put_str(p.o, "	atom.global.min.u64 %rd_old, [%rd_trap+")
        put_int(p.o, 8 * i)
        put_str(p.o, "], %rd_")
        put_int(p.o, i)
        ptx_end(p.o)
        i += 1
    }
    ptx_line(p, "	exit")
}

// to = position on axis a (-1: the row before) times size plus position on axis b
fn ptx_round(mut p: Ptx, to: str, a: int, size: str, b: int) {
    put_str(p.o, "	mad.lo.s32 ")
    put_str(p.o, to)
    put_str(p.o, ", ")
    if a < 0 { put_str(p.o, "%r_row") } else { ptx_near(p, a) }
    put_str(p.o, ", ")
    put_str(p.o, size)
    put_str(p.o, ", ")
    ptx_near(p, b)
    ptx_end(p.o)
}

fn ptx_near(mut p: Ptx, axis: int) {
    if p.near[axis] < 0 { put(p.o, 48) } else { ptx_reg(p.o, RC_R(), p.near[axis]) }
}

fn ptx_line(mut p: Ptx, s: str) {
    put_str(p.o, s)
    ptx_end(p.o)
}

fn ptx_line3(mut p: Ptx, m: Ir, s: str, t: str) {
    put_str(p.o, s)
    ptx_param(p.o, p, m, t)
    ptx_end(p.o)
}
