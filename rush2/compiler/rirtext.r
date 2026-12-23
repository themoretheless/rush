// Text form of RIR: writer and reader

fn put_rtype(mut o: Bytes, ty: int) {
    if ty == T_I32() { put_str(o, "i32") }
    else if ty == T_I64() { put_str(o, "i64") }
    else if ty == T_F32() { put_str(o, "f32") }
    else if ty == T_F64() { put_str(o, "f64") }
    else if ty == T_V() { put_str(o, "v") }
    else { put_str(o, "none") }
}

fn mem_name(f: int) -> str {
    if f == 0 { return "u8" }
    if f == 1 { return "i8" }
    if f == 2 { return "u16" }
    if f == 3 { return "i16" }
    if f == 4 { return "u32" }
    if f == 5 { return "i32" }
    if f == 6 { return "i64" }
    if f == 7 { return "f16" }
    if f == 8 { return "bf16" }
    if f == 9 { return "f32" }
    if f == 10 { return "f64" }
    return "v"
}

fn cond_name(c: int) -> str {
    if c == 0 { return "eq" }
    if c == 1 { return "ne" }
    if c == 2 { return "lt" }
    if c == 3 { return "le" }
    if c == 4 { return "gt" }
    if c == 5 { return "ge" }
    if c == 6 { return "ult" }
    if c == 7 { return "ule" }
    if c == 8 { return "ugt" }
    return "uge"
}

fn shape_name(k: int) -> str {
    if k == 0 { return "16b" }
    if k == 1 { return "8h" }
    if k == 2 { return "4s" }
    return "2d"
}

fn put_val(mut o: Bytes, v: int) {
    if v < 0 {
        put_str(o, "none")
        return
    }
    put(o, 37)
    put_int(o, v)
}

fn put_at(mut o: Bytes, m: Ir, name: int) {
    put(o, 64)
    put_name(o, m.names, name)
}

fn put_attrs(mut o: Bytes, a: int) {
    if (a & 1) != 0 { put_str(o, " pure") }
    if (a & 2) != 0 { put_str(o, " reads") }
    if (a & 4) != 0 { put_str(o, " noret") }
    if (a & 8) != 0 { put_str(o, " cold") }
    if (a & 16) != 0 { put_str(o, " inline") }
    if (a & 32) != 0 { put_str(o, " noinline") }
    if (a & 64) != 0 { put_str(o, " export") }
    if (a & 128) != 0 { put_str(o, " total") }
    if (a & 256) != 0 { put_str(o, " keeps") }
}

fn put_access(mut o: Bytes, m: Ir, v: int) {
    put_val(o, m.ins.a[v])
    put(o, 91)
    if m.ins.b[v] >= 0 {
        put_val(o, m.ins.b[v])
        put(o, 42)
        put_int(o, 1 << ((m.ins.k[v] >> 4) & 15))
    }
    if m.ins.x[v] >= 0 { put(o, 43) }
    put_int(o, m.ins.x[v])
    put(o, 93)
    if (m.ins.k[v] & 256) != 0 { put_str(o, " ro") }
    if (m.ins.k[v] & 512) != 0 { put_str(o, " nt") }
    if (m.ins.k[v] & 1024) != 0 { put_str(o, " any") }
    if (m.ins.k[v] & 2048) != 0 { put_str(o, " free") }
    if (m.ins.k[v] >> 16) != 0 {
        put_str(o, " tag ")
        put_int(o, m.ins.k[v] >> 16)
    }
}

fn put_uses(mut o: Bytes, m: Ir, v: int) {
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        if i > 0 { put_str(o, ", ") }
        put_val(o, use_at(m, v, i))
        i += 1
    }
}

fn put_ins(mut o: Bytes, m: Ir, v: int) {
    let op = m.ins.op[v]
    let k = m.ins.k[v]
    put_str(o, "  ")
    if m.ins.ty[v] != 0 {
        put_val(o, v)
        put_str(o, " = ")
    }
    put_name(o, m.names, m.ops.name[op])
    if op == O_ICMP() || op == O_FCMP() {
        put(o, 46)
        put_str(o, cond_name(k & 255))
        put(o, 46)
        put_rtype(o, k >> 8)
    } else if op == O_LOAD() || op == O_STORE() {
        put(o, 46)
        put_str(o, mem_name(k & 15))
        if op == O_LOAD() && m.ins.ty[v] == T_I32() { put_str(o, ".i32") }
    } else if m.ins.ty[v] != 0 {
        put(o, 46)
        put_rtype(o, m.ins.ty[v])
        if op >= O_SITOF() && op <= O_FTOUI() || op == O_BITS() {
            put(o, 46)
            put_rtype(o, k)
        }
    }
    if (m.ops.flags[op] & 64) != 0 {
        put(o, 46)
        put_str(o, shape_name(k & 3))
    }
    put(o, 32)
    if op == O_CONST() || op == O_PARAM() {
        put_int(o, m.ins.x[v])
    } else if op == O_PHI() {
        mut i = 0
        while i < m.ins.b[v] {
            if i > 0 { put(o, 32) }
            put_str(o, "[b")
            put_int(o, m.pool.d[m.ins.a[v] + 2 * i])
            put(o, 32)
            put_val(o, m.pool.d[m.ins.a[v] + 2 * i + 1])
            put(o, 93)
            i += 1
        }
    } else if op == O_SLOT() {
        put_int(o, m.ins.x[v])
        put_str(o, " align ")
        put_int(o, k)
    } else if op == O_ADDR() {
        put_at(o, m, m.ins.x[v])
    } else if op == O_PROJ() {
        put_val(o, m.ins.a[v])
        put_str(o, ", ")
        put_int(o, m.ins.x[v])
    } else if op == O_LOAD() {
        put_access(o, m, v)
    } else if op == O_STORE() {
        put_val(o, m.ins.c[v])
        put_str(o, ", ")
        put_access(o, m, v)
    } else if op == O_CALL() || op == O_CALLP() || op == O_CALLX() {
        if op != O_CALLP() { put_at(o, m, m.ins.x[v]) }
        put(o, 40)
        put_uses(o, m, v)
        put(o, 41)
        put_attrs(o, k & 65535)
        if (k >> 16) != 0 {
            put_str(o, " vararg ")
            put_int(o, (k >> 16) - 1)
        }
    } else if op == O_BR() {
        put_val(o, m.ins.a[v])
        put_str(o, ", b")
        put_int(o, m.ins.b[v])
        put_str(o, ", b")
        put_int(o, m.ins.c[v])
    } else if op == O_JMP() {
        put(o, 98)
        put_int(o, m.ins.b[v])
    } else if op == O_SWITCH() {
        put_val(o, m.ins.a[v])
        put_str(o, ", b")
        put_int(o, m.ins.c[v])
        mut i = 0
        while i < m.ins.x[v] {
            put_str(o, " [")
            put_int(o, m.pool.d[m.ins.b[v] + 2 * i])
            put_str(o, " b")
            put_int(o, m.pool.d[m.ins.b[v] + 2 * i + 1])
            put(o, 93)
            i += 1
        }
    } else if op == O_TRAP() || op == O_CHKQC() {
        put_str(o, "site ")
        put_int(o, m.ins.x[v])
    } else {
        put_uses(o, m, v)
        if (m.ops.flags[op] & 160) == 160 {
            put_str(o, ", site ")
            put_int(o, m.ins.x[v])
        } else if (m.ops.flags[op] & 192) == 192 || op == O_EXTENT() {
            put_str(o, ", ")
            put_int(o, m.ins.x[v])
        }
        if op == O_LOADN() && (m.ins.k[v] & MF_ANY()) != 0 { put_str(o, " any") }
    }
    put(o, 10)
}

fn put_fun(mut o: Bytes, m: Ir, f: int) {
    put_str(o, "func ")
    put_at(o, m, m.fun.name[f])
    put(o, 40)
    mut i = 0
    while i < m.fun.nparams[f] {
        if i > 0 { put_str(o, ", ") }
        put_rtype(o, m.pool.d[m.fun.params[f] + i])
        i += 1
    }
    put_str(o, ") -> (")
    i = 0
    while i < m.fun.nrets[f] {
        if i > 0 { put_str(o, ", ") }
        put_rtype(o, m.pool.d[m.fun.rets[f] + i])
        i += 1
    }
    put(o, 41)
    put_attrs(o, m.fun.attr[f])
    put_str(o, " {")
    put(o, 10)
    mut b = m.fun.first[f]
    while b >= 0 {
        put(o, 98)
        put_int(o, b)
        put(o, 58)
        if (m.blk.facts[b] & 1) != 0 { put_str(o, " independent") }
        put(o, 10)
        mut v = m.blk.first[b]
        while v >= 0 {
            put_ins(o, m, v)
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    put(o, 125)
    put(o, 10)
}

fn put_dat(mut o: Bytes, m: Ir, i: int) {
    put_str(o, "data ")
    put_at(o, m, m.dat.name.d[i])
    put_str(o, " align ")
    put_int(o, m.dat.align.d[i])
    if m.dat.mode.d[i] != 0 { put_str(o, " rw") }
    if m.dat.mode.d[i] == 2 {
        put_str(o, " zero ")
        put_int(o, m.dat.size.d[i])
        put(o, 10)
        return
    }
    put_str(o, " x")
    put(o, 34)
    mut p = 0
    while p < m.dat.size.d[i] {
        put_hex(o, m.bytes.d[m.dat.start.d[i] + p], 2)
        p += 1
    }
    put(o, 34)
    p = 0
    while p < m.dat.nrel.d[i] {
        put_str(o, " ptr ")
        put_int(o, m.pool.d[m.dat.rel.d[i] + 2 * p])
        put(o, 32)
        put_at(o, m, m.pool.d[m.dat.rel.d[i] + 2 * p + 1])
        p += 1
    }
    put(o, 10)
}

fn put_ir(mut o: Bytes, m: Ir) {
    mut i = 0
    while i < m.dat.name.n {
        put_dat(o, m, i)
        i += 1
    }
    i = 0
    while i < m.fun.n {
        if m.fun.first[i] >= 0 { put_fun(o, m, i) }
        i += 1
    }
}

// ---- reader ------------------------------------------------------------------------
// While a function is read, operands hold the numbers of the file; numbers of
// values made on the way (literals) are stored as -2 - value.
struct Rd {
    s: Bytes, p: int, line: int,
    vals: Ints,                         // number in the file to value
    blks: Ints,                         // number in the file to block
    args: Ints
}

fn rd_fail(mut r: Rd, mut m: Ir, what: str) {
    if m.bad == 0 {
        m.bad = 1
        m.msg.n = 0
        put_str(m.msg, "line ")
        put_int(m.msg, r.line)
        put_str(m.msg, ": ")
        put_str(m.msg, what)
    }
    r.p = r.s.n
}

fn rd_ws(mut r: Rd) {
    while r.p < r.s.n {
        let c = r.s.d[r.p]
        if c == 10 {
            r.line += 1
            r.p += 1
        } else if c == 32 || c == 9 || c == 13 {
            r.p += 1
        } else if c == 59 {
            while r.p < r.s.n && r.s.d[r.p] != 10 { r.p += 1 }
        } else {
            return
        }
    }
}

fn rd_blank(mut r: Rd) {
    while r.p < r.s.n && (r.s.d[r.p] == 32 || r.s.d[r.p] == 9) { r.p += 1 }
}

fn rd_peek(mut r: Rd) -> int {
    rd_blank(r)
    if r.p >= r.s.n { return 0 }
    return r.s.d[r.p]
}

fn rd_ch(mut r: Rd, c: int) -> bool {
    if rd_peek(r) != c { return false }
    r.p += 1
    return true
}

fn rd_need(mut r: Rd, mut m: Ir, c: int) {
    if !rd_ch(r, c) {
        mut o = bytes_new(32)
        put_str(o, "expected ")
        put(o, c)
        rd_fail(r, m, "unexpected character")
        put_str(m.msg, ", ")
        put_slice(m.msg, o.d, 0, o.n)
    }
}

fn rd_is_word(c: int) -> bool {
    return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95 || c == 36
}

// A word without dots; 0 when there is none
fn rd_word(mut r: Rd, mut m: Ir) -> int {
    rd_blank(r)
    let at = r.p
    while r.p < r.s.n && rd_is_word(r.s.d[r.p]) { r.p += 1 }
    return name_of(m.names, r.s.d, at, r.p - at)
}

fn rd_name(mut r: Rd, mut m: Ir) -> int {
    rd_need(r, m, 64)
    let at = r.p
    while r.p < r.s.n && (rd_is_word(r.s.d[r.p]) || r.s.d[r.p] == 46) { r.p += 1 }
    return name_of(m.names, r.s.d, at, r.p - at)
}

fn rd_int(mut r: Rd, mut m: Ir) -> int {
    let neg = rd_ch(r, 45)
    if !neg { rd_ch(r, 43) }
    mut v = 0
    let at = r.p
    if r.p + 1 < r.s.n && r.s.d[r.p] == 48 && r.s.d[r.p + 1] == 120 {
        r.p += 2
        while r.p < r.s.n && rd_is_word(r.s.d[r.p]) {
            let c = r.s.d[r.p]
            let d = if c <= 57 { c - 48 } else { (c & 31) + 9 }
            v = (v << 4) + d
            r.p += 1
        }
    } else {
        while r.p < r.s.n && r.s.d[r.p] >= 48 && r.s.d[r.p] <= 57 {
            // The magnitude of the smallest integer does not fit, so digits are subtracted
            v = v * 10 - (r.s.d[r.p] - 48)
            r.p += 1
        }
        v = if neg { v } else { 0 - v }
        if r.p == at { rd_fail(r, m, "expected a number") }
        return v
    }
    if neg { return 0 - v }
    return v
}

fn type_of_name(m: Ir, w: int) -> int {
    if name_is(m.names, w, "i32") { return 1 }
    if name_is(m.names, w, "i64") { return 2 }
    if name_is(m.names, w, "f32") { return 3 }
    if name_is(m.names, w, "f64") { return 4 }
    if name_is(m.names, w, "v") { return 5 }
    return 0
}

fn mem_of_name(m: Ir, w: int) -> int {
    mut f = 0
    while f < 12 {
        if name_is(m.names, w, mem_name(f)) { return f }
        f += 1
    }
    return 0 - 1
}

fn cond_of_name(m: Ir, w: int) -> int {
    mut f = 0
    while f < 10 {
        if name_is(m.names, w, cond_name(f)) { return f }
        f += 1
    }
    return 0 - 1
}

fn RD_MOST() -> int { return 16777215 }

// A type that has to be there
fn rd_type(mut r: Rd, mut m: Ir) -> int {
    let t = type_of_name(m, rd_word(r, m))
    if t == 0 { rd_fail(r, m, "unknown type") }
    return t
}

// An alignment
fn rd_align(mut r: Rd, mut m: Ir) -> int {
    let n = rd_int(r, m)
    if n >= 1 && n <= 65536 && (n & (n - 1)) == 0 { return n }
    rd_fail(r, m, "an alignment has to be a power of two up to 65536")
    return 1
}

fn rd_blk(mut r: Rd, mut m: Ir) -> int {
    rd_need(r, m, 98)
    let n = rd_int(r, m)
    if n < 0 || n > RD_MOST() {
        rd_fail(r, m, "a number like this is too large for a block or a value")
        return 0
    }
    while r.blks.n <= n { ints_push(r.blks, 0 - 1) }
    if r.blks.d[n] < 0 { r.blks.d[n] = blk_new(m) }
    return r.blks.d[n]
}

// %N, or a literal of the given type
fn rd_val(mut r: Rd, mut m: Ir, ty: int) -> int {
    let c = rd_peek(r)
    if c == 37 {
        r.p += 1
        return rd_int(r, m)
    }
    if c == 110 {
        rd_word(r, m)
        return 0 - 1
    }
    return 0 - 2 - ir_const(m, ty, rd_int(r, m))
}

// Constants of a phi are made at the start of the function, where they reach every edge
fn rd_phi_val(mut r: Rd, mut m: Ir, ty: int) -> int {
    let c = rd_peek(r)
    if c == 37 || c == 110 { return rd_val(r, m, ty) }
    let v = ins_free(m, O_CONST(), ty, 0 - 1, 0 - 1, 0 - 1, rd_int(r, m), 0)
    let entry = m.fun.first[m.curfn]
    let first = m.blk.first[entry]
    if first < 0 { ins_link_last(m, v, entry) } else { ins_link_before(m, v, first) }
    return 0 - 2 - v
}

fn rd_flags(mut r: Rd, mut m: Ir) -> int {
    mut a = 0
    while true {
        let c = rd_peek(r)
        if !(c >= 97 && c <= 122) { return a }
        let w = rd_word(r, m)
        if name_is(m.names, w, "pure") { a += 1 }
        else if name_is(m.names, w, "reads") { a += 2 }
        else if name_is(m.names, w, "noret") { a += 4 }
        else if name_is(m.names, w, "cold") { a += 8 }
        else if name_is(m.names, w, "inline") { a += 16 }
        else if name_is(m.names, w, "noinline") { a += 32 }
        else if name_is(m.names, w, "export") { a += 64 }
        else if name_is(m.names, w, "total") { a += 128 }
        else if name_is(m.names, w, "keeps") { a += 256 }
        else if name_is(m.names, w, "vararg") { a += (rd_int(r, m) + 1) << 16 }
        else {
            rd_fail(r, m, "unknown attribute")
            return a
        }
    }
    return a
}

fn rd_place(mut r: Rd, mut m: Ir, v: int) {
    rd_set_a(m, v, rd_val(r, m, T_I64()))
    rd_need(r, m, 91)
    if rd_peek(r) == 37 {
        rd_set_b(m, v, rd_val(r, m, T_I64()))
        if rd_ch(r, 42) {
            let s = rd_int(r, m)
            mut l = 0
            while l < 4 && (1 << l) < s { l += 1 }
            if (1 << l) != s { rd_fail(r, m, "an index is multiplied by 1, 2, 4, 8 or 16") }
            m.ins.k[v] = m.ins.k[v] + (l << 4)
        }
    }
    if rd_peek(r) != 93 { m.ins.x[v] = rd_int(r, m) }
    rd_need(r, m, 93)
    while rd_peek(r) >= 97 && rd_peek(r) <= 122 {
        let w = rd_word(r, m)
        if name_is(m.names, w, "ro") { m.ins.k[v] = m.ins.k[v] + 256 }
        else if name_is(m.names, w, "nt") { m.ins.k[v] = m.ins.k[v] + 512 }
        else if name_is(m.names, w, "any") { m.ins.k[v] = bor(m.ins.k[v], 1024) }
        else if name_is(m.names, w, "free") { m.ins.k[v] = bor(m.ins.k[v], 2048) }
        else if name_is(m.names, w, "tag") { m.ins.k[v] = m.ins.k[v] + (rd_int(r, m) << 16) }
        else { rd_fail(r, m, "unknown flag of a memory access") }
    }
}

fn rd_site(mut r: Rd, mut m: Ir) -> int {
    let w = rd_word(r, m)
    if !name_is(m.names, w, "site") { rd_fail(r, m, "expected site") }
    return rd_int(r, m)
}

fn rd_args(mut r: Rd, mut m: Ir, close: int) {
    r.args.n = 0
    while rd_peek(r) != close && rd_peek(r) != 10 && rd_peek(r) != 0 && rd_peek(r) != 59 && rd_peek(r) != 125 {
        ints_push(r.args, rd_val(r, m, T_I64()))
        if !rd_ch(r, 44) { break }
    }
}

// Reading an operand may make a constant, which may move the tables: a store has to look them up afterwards
fn rd_set_a(mut m: Ir, v: int, x: int) { m.ins.a[v] = x }
fn rd_set_b(mut m: Ir, v: int, x: int) { m.ins.b[v] = x }
fn rd_set_c(mut m: Ir, v: int, x: int) { m.ins.c[v] = x }

fn args_to_pool(mut m: Ir, args: Ints) -> int {
    let at = m.pool.n
    mut i = 0
    while i < args.n {
        ints_push(m.pool, args.d[i])
        i += 1
    }
    return at
}

// The type of a literal operand: what the operation takes, which is not what it gives when it converts
fn rd_literal_type(op: int, ty: int, k: int) -> int {
    if op >= O_SITOF() && op <= O_FTOUI() || op == O_BITS() { return k }
    if op == O_SEXT() || op == O_ZEXT() || op == O_CHK() { return T_I32() }
    if op == O_TRUNC() { return T_I64() }
    if op == O_FEXT() { return T_F32() }
    if op == O_FCUT() { return T_F64() }
    if ty == T_I32() || ty == T_F32() || ty == T_F64() { return ty }
    return T_I64()
}

// The place in the text: the file of m.pos, line and column
fn rd_here(mut r: Rd, m: Ir) -> int {
    rd_blank(r)
    mut at = r.p
    while at > 0 && r.s.d[at - 1] != 10 { at -= 1 }
    return pos_make(pos_file(m.pos), r.line, r.p - at + 1)
}

fn rd_ins(mut r: Rd, mut m: Ir) {
    m.pos = rd_here(r, m)
    mut num = 0 - 1
    if rd_ch(r, 37) {
        num = rd_int(r, m)
        if num < 0 || num > RD_MOST() { rd_fail(r, m, "a number like this is too large for a block or a value") }
        rd_need(r, m, 61)
        if num < r.vals.n && m.bad == 0 { if r.vals.d[num] >= 0 { rd_fail(r, m, "a value is defined twice") } }
        if m.bad != 0 { return }
    }
    let w = rd_word(r, m)
    let op = if w < m.ops.of_name.n { m.ops.of_name.d[w] } else { 0 }
    if op == 0 {
        rd_fail(r, m, "unknown operation")
        put(m.msg, 32)
        put_name(m.msg, m.names, w)
        return
    }
    mut ty = 0
    mut k = 0
    mut from = 0
    if op == O_ICMP() || op == O_FCMP() {
        rd_need(r, m, 46)
        k = cond_of_name(m, rd_word(r, m))
        if k < 0 { rd_fail(r, m, "unknown condition") }
        rd_need(r, m, 46)
        from = rd_type(r, m)
        k += from << 8
        ty = T_I32()
    } else if op == O_LOAD() || op == O_STORE() {
        rd_need(r, m, 46)
        k = mem_of_name(m, rd_word(r, m))
        if k < 0 {
            rd_fail(r, m, "unknown format of memory")
            return
        }
        if op == O_LOAD() { ty = if k <= 6 { T_I64() } else if k <= 9 { T_F32() } else if k == 10 { T_F64() } else { T_V() } }
        if rd_ch(r, 46) { ty = rd_type(r, m) }
    } else {
        if num >= 0 {
            rd_need(r, m, 46)
            ty = rd_type(r, m)
        }
        if op >= O_SITOF() && op <= O_FTOUI() || op == O_BITS() {
            rd_need(r, m, 46)
            k = rd_type(r, m)
        }
        if (m.ops.flags[op] & 64) != 0 {
            rd_need(r, m, 46)
            let sw = rd_word(r, m)
            while k < 3 && !name_is(m.names, sw, shape_name(k)) { k += 1 }
            if !name_is(m.names, sw, shape_name(k)) { rd_fail(r, m, "unknown shape of a vector") }
        }
    }
    // Literals become constants in front, so operands are read before the instruction is linked
    let v = ins_free(m, op, ty, 0 - 1, 0 - 1, 0 - 1, 0, k)
    let want = if from != 0 { from } else { rd_literal_type(op, ty, k) }
    if op == O_CONST() || op == O_PARAM() {
        m.ins.x[v] = rd_int(r, m)
    } else if op == O_PHI() {
        r.args.n = 0
        while rd_ch(r, 91) {
            ints_push(r.args, rd_blk(r, m))
            ints_push(r.args, rd_phi_val(r, m, ty))
            rd_need(r, m, 93)
        }
        m.ins.b[v] = r.args.n / 2
        rd_set_a(m, v, args_to_pool(m, r.args))
    } else if op == O_SLOT() {
        m.ins.x[v] = rd_int(r, m)
        rd_word(r, m)
        m.ins.k[v] = rd_int(r, m)
    } else if op == O_ADDR() {
        m.ins.x[v] = rd_name(r, m)
    } else if op == O_PROJ() {
        rd_set_a(m, v, rd_val(r, m, T_I64()))
        rd_need(r, m, 44)
        m.ins.x[v] = rd_int(r, m)
    } else if op == O_LOAD() {
        rd_place(r, m, v)
    } else if op == O_STORE() {
        let f = k & 15
        rd_set_c(m, v, rd_val(r, m, if f <= 6 { T_I64() } else if f <= 9 { T_F32() } else { T_F64() }))
        rd_need(r, m, 44)
        rd_place(r, m, v)
    } else if op == O_CALL() || op == O_CALLP() || op == O_CALLX() {
        if op != O_CALLP() { m.ins.x[v] = rd_name(r, m) }
        rd_need(r, m, 40)
        rd_args(r, m, 41)
        rd_need(r, m, 41)
        m.ins.b[v] = r.args.n
        rd_set_a(m, v, args_to_pool(m, r.args))
        m.ins.k[v] = rd_flags(r, m)
    } else if op == O_BR() {
        rd_set_a(m, v, rd_val(r, m, T_I32()))
        rd_need(r, m, 44)
        m.ins.b[v] = rd_blk(r, m)
        rd_need(r, m, 44)
        m.ins.c[v] = rd_blk(r, m)
    } else if op == O_JMP() {
        m.ins.b[v] = rd_blk(r, m)
    } else if op == O_STOREN() {
        r.args.n = 0
        ints_push(r.args, rd_val(r, m, T_I64()))
        while rd_ch(r, 44) { ints_push(r.args, rd_val(r, m, T_V())) }
        m.ins.b[v] = r.args.n
        rd_set_a(m, v, args_to_pool(m, r.args))
    } else if op == O_RET() {
        rd_args(r, m, 10)
        m.ins.b[v] = r.args.n
        rd_set_a(m, v, args_to_pool(m, r.args))
    } else if op == O_SWITCH() {
        rd_set_a(m, v, rd_val(r, m, T_I64()))
        rd_need(r, m, 44)
        m.ins.c[v] = rd_blk(r, m)
        r.args.n = 0
        while rd_ch(r, 91) {
            ints_push(r.args, rd_int(r, m))
            ints_push(r.args, rd_blk(r, m))
            rd_need(r, m, 93)
        }
        m.ins.x[v] = r.args.n / 2
        rd_set_b(m, v, args_to_pool(m, r.args))
    } else if op == O_TRAP() || op == O_CHKQC() {
        m.ins.x[v] = rd_site(r, m)
    } else {
        let n = m.ops.shape[op]
        mut i = 0
        while i < n && n < 4 {
            if i > 0 { rd_need(r, m, 44) }
            // The condition of a select is an i32 whatever the result is
            let t = if op == O_SELECT() && i == 0 { T_I32() } else { want }
            let u = rd_val(r, m, t)
            if i == 0 { m.ins.a[v] = u } else if i == 1 { m.ins.b[v] = u } else { m.ins.c[v] = u }
            i += 1
        }
        if (m.ops.flags[op] & 160) == 160 {
            rd_need(r, m, 44)
            m.ins.x[v] = rd_site(r, m)
        } else if (m.ops.flags[op] & 192) == 192 || op == O_EXTENT() {
            rd_need(r, m, 44)
            m.ins.x[v] = rd_int(r, m)
        }
        if op == O_LOADN() && m.bad == 0 {
            let back = r.p
            if name_is(m.names, rd_word(r, m), "any") { m.ins.k[v] = m.ins.k[v] + MF_ANY() } else { r.p = back }
        }
    }
    if m.bad != 0 { return }
    ins_link_last(m, v, m.cur)
    if num >= 0 {
        while r.vals.n <= num { ints_push(r.vals, 0 - 1) }
        r.vals.d[num] = v
    }
}

fn rd_types(mut r: Rd, mut m: Ir) -> int {
    mut n = 0
    rd_need(r, m, 40)
    while rd_peek(r) != 41 && m.bad == 0 {
        let t = type_of_name(m, rd_word(r, m))
        if t == 0 { rd_fail(r, m, "unknown type") }
        ints_push(m.pool, t)
        n += 1
        if !rd_ch(r, 44) { break }
    }
    rd_need(r, m, 41)
    return n
}

fn rd_fun(mut r: Rd, mut m: Ir) {
    let name = rd_name(r, m)
    let params = m.pool.n
    let np = rd_types(r, m)
    rd_need(r, m, 45)
    rd_need(r, m, 62)
    let rets = m.pool.n
    let nr = rd_types(r, m)
    let attr = rd_flags(r, m)
    let f = fun_new(m, name, params, np, rets, nr, attr)
    rd_need(r, m, 123)
    r.vals.n = 0
    r.blks.n = 0
    let from = m.ins.n
    m.cur = 0 - 1
    while m.bad == 0 {
        rd_ws(r)
        let c = rd_peek(r)
        if c == 125 {
            r.p += 1
            break
        }
        if c == 0 {
            rd_fail(r, m, "the function is not closed")
            return
        }
        // A label is b, digits, colon
        if c == 98 && r.s.d[r.p + 1] >= 48 && r.s.d[r.p + 1] <= 57 {
            let b = rd_blk(r, m)
            rd_need(r, m, 58)
            if m.bad != 0 { return }
            if m.fun.first[m.curfn] == b || m.blk.pv[b] >= 0 {
                rd_fail(r, m, "this block stands here twice; give one of them another number")
                return
            }
            blk_place(m, b)
            m.cur = b
            let at = r.p
            if name_is(m.names, rd_word(r, m), "independent") { m.blk.facts[b] = 1 } else { r.p = at }
        } else {
            if m.cur < 0 {
                rd_fail(r, m, "an instruction in front of the first block")
                return
            }
            rd_ins(r, m)
        }
    }
    // Numbers of the file become values
    mut v = from
    while v < m.ins.n && m.bad == 0 {
        if m.ins.blk[v] >= 0 {
            let n = n_uses(m, v)
            mut i = 0
            while i < n {
                let u = use_at(m, v, i)
                if u <= 0 - 2 {
                    set_use(m, v, i, 0 - 2 - u)
                } else if u >= 0 {
                    let to = if u < r.vals.n { r.vals.d[u] } else { 0 - 1 }
                    if to < 0 {
                        rd_fail(r, m, "a value is used and never defined: ")
                        put_val(m.msg, u)
                    }
                    set_use(m, v, i, to)
                }
                i += 1
            }
        }
        v += 1
    }
    m.fun.attr[f] = attr
}

fn rd_dat(mut r: Rd, mut m: Ir) {
    let name = rd_name(r, m)
    rd_word(r, m)
    let align = rd_align(r, m)
    mut mode = 0
    if rd_peek(r) == 114 {
        rd_word(r, m)
        mode = 1
    }
    if rd_peek(r) == 122 {
        rd_word(r, m)
        dat_add(m, name, align, 0, rd_int(r, m), 2)
        return
    }
    let hex = rd_ch(r, 120)
    rd_need(r, m, 34)
    while (m.bytes.n & (align - 1)) != 0 { put(m.bytes, 0) }
    let start = m.bytes.n
    while r.p < r.s.n && r.s.d[r.p] != 34 {
        let c = r.s.d[r.p]
        if hex || c == 92 {
            if !hex { r.p += 1 }
            let hi = r.s.d[r.p]
            let lo = r.s.d[r.p + 1]
            let h = if hi <= 57 { hi - 48 } else { (hi & 31) + 9 }
            let l = if lo <= 57 { lo - 48 } else { (lo & 31) + 9 }
            put(m.bytes, h * 16 + l)
            r.p += 2
        } else {
            put(m.bytes, c)
            r.p += 1
        }
    }
    rd_need(r, m, 34)
    dat_add(m, name, align, start, m.bytes.n - start, mode)
    while rd_peek(r) == 112 {
        rd_word(r, m)
        let at = rd_int(r, m)
        dat_ptr(m, at, rd_name(r, m))
    }
}

// Reads a whole module; m.bad and m.msg tell about the first problem. Every instruction gets its place in the text as its position; the
// name of the file is the one that m.pos has before
fn read_ir(mut m: Ir, text: Bytes) {
    mut r = Rd { s: bytes_new(text.n + 2), p: 0, line: 1, vals: ints_new(256), blks: ints_new(64), args: ints_new(64) }
    put_slice(r.s, text.d, 0, text.n)
    while m.bad == 0 {
        rd_ws(r)
        if r.p >= r.s.n { break }
        let w = rd_word(r, m)
        if name_is(m.names, w, "func") { rd_fun(r, m) }
        else if name_is(m.names, w, "data") { rd_dat(r, m) }
        else { rd_fail(r, m, "expected func or data") }
    }
    m.pos = 0
}
