// Integer polynomials in a unit-step counter, converted to f64. On a
// bounded domain the same arithmetic on doubles is exact and vectorises
// even on targets without a packed 64-bit multiplication. Otherwise run
// the original instructions, including all their checks.

fn QF_INPUT() -> int { return 1 << 24 }
fn QF_MAX() -> int { return 1 << 52 }

fn qf_adjacent(m: Ir, a: int, b: int) -> bool {
    return (m.ins.op[b] == O_ADD() || m.ins.op[b] == O_SADDT()) && m.ins.a[b] == a && lp_const_is(m, m.ins.b[b], 1)
}

// The upper bound with all non-constant inputs in [0, QF_INPUT].
// All intermediate values are non-negative integers, including any
// product of consecutive integers divided by two.
fn qf_bound(m: Ir, g: Cfg, r: int, iv: int, v: int, level: int, mut args: Ints, mut terms: Ints) -> int {
    if level > 8 || m.ins.ty[v] != T_I64() || terms.n > 16 { return 0 - 1 }
    if lp_is_const(m, v) {
        let c = m.ins.x[v]
        return if c >= 0 && c <= QF_MAX() { c } else { 0 - 1 }
    }
    if v == iv { return QF_INPUT() }
    if !lp_varies(g, m, r, v) {
        if !lp_has(args, v) { ints_push(args, v) }
        return QF_INPUT()
    }
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let shift = op == O_SHR() || op == O_SAR()
    let div = op == O_SDIV() || op == O_UDIV()
    if op != O_ADD() && op != O_SADDT() && op != O_MUL() && op != O_SMULT() && !shift && !div { return 0 - 1 }
    ints_push(terms, v)
    let x = qf_bound(m, g, r, iv, a, level + 1, args, terms)
    if x < 0 { return 0 - 1 }
    if shift || div {
        if !lp_const_is(m, b, if shift { 1 } else { 2 }) || m.ins.op[a] != O_MUL() && m.ins.op[a] != O_SMULT() { return 0 - 1 }
        let p = m.ins.a[a]
        let q = m.ins.b[a]
        if !qf_adjacent(m, p, q) && !qf_adjacent(m, q, p) { return 0 - 1 }
        return x / 2
    }
    let y = qf_bound(m, g, r, iv, b, level + 1, args, terms)
    if y < 0 { return 0 - 1 }
    if op == O_ADD() || op == O_SADDT() { return if x + y <= QF_MAX() { x + y } else { 0 - 1 } }
    if x != 0 && y > QF_MAX() / x { return 0 - 1 }
    return x * y
}

fn qf_number(mut m: Ir, mut g: Cfg, r: int, iv: int, v: int) -> int {
    if v == iv || lp_is_const(m, v) || !lp_varies(g, m, r, v) { return vc_float_of(m, g, v) }
    let op = m.ins.op[v]
    let x = qf_number(m, g, r, iv, m.ins.a[v])
    if op == O_SHR() || op == O_SAR() || op == O_SDIV() || op == O_UDIV() {
        return lp_bin(m, g, O_FMUL(), T_F64(), x, lp_int(m, g, T_F64(), 1022 << 52))
    }
    let y = qf_number(m, g, r, iv, m.ins.b[v])
    return lp_bin(m, g, if op == O_ADD() || op == O_SADDT() { O_FADD() } else { O_FMUL() }, T_F64(), x, y)
}

fn qf_loop(mut m: Ir, mut g: Cfg, f: int, r: int) -> bool {
    let head = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    if pre < 0 || g.w.t.count.d[r] != 1 || g.w.t.latch.d[r] != head || (m.blk.facts[head] & LF_DONE()) != 0 { return false }
    let last = m.blk.last[head]
    if m.ins.op[last] != O_BR() || m.ins.b[last] != head { return false }
    let c = m.ins.a[last]
    if m.ins.op[c] != O_ICMP() || m.ins.k[c] != C_LT() + (T_I64() << 8) { return false }
    let step = m.ins.a[c]
    let end = m.ins.b[c]
    if m.ins.op[step] != O_ADD() || !lp_const_is(m, m.ins.b[step], 1) || lp_varies(g, m, r, end) { return false }
    let iv = m.ins.a[step]
    if !lp_is_phi(m, iv) || m.ins.blk[iv] != head || lp_phi_of(m, iv, head) != step { return false }
    let start = lp_phi_of(m, iv, pre)
    mut target = 0 - 1
    mut v = m.blk.first[head]
    while v != last {
        if m.ins.op[v] == O_SITOF() && m.ins.ty[v] == T_F64() && m.ins.k[v] == T_I64() && m.ins.a[v] != iv {
            if target >= 0 { return false }
            target = v
        }
        v = m.ins.nx[v]
    }
    if target < 0 || start < 0 || lp_size(g, m, r) > 40 { return false }
    mut args = ints_new(4)
    mut terms = ints_new(12)
    if qf_bound(m, g, r, iv, m.ins.a[target], 0, args, terms) < 0 { return false }
    mut useful = false
    for i in irange(0, terms.n) {
        let p = terms.d[i]
        if (m.ins.op[p] == O_SMULT() || m.ins.op[p] == O_MUL()) && lp_varies(g, m, r, m.ins.a[p]) && lp_varies(g, m, r, m.ins.b[p]) { useful = true }
    }
    if !useful { return false }
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[target]
    let limit = lp_int(m, g, T_I64(), QF_INPUT())
    let small = lp_cmp(m, g, C_ULE(), end, limit)
    mut ok = lp_both(m, g, small, lp_cmp(m, g, C_ULT(), start, end))
    for j in irange(0, args.n) { ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULE(), args.d[j], limit)) }
    if lp_const_is(m, ok, 0) { return false }
    if !lp_const_is(m, ok, 1) {
        lp_close(m, g, r)
        lp_clone(m, g, r)
        let slow = lp_got_block(g, head)
        m.blk.facts[slow] = LF_DONE()
        lp_branch(m, pre, ok, head, slow)
    }
    lp_at(g, target)
    let exact = qf_number(m, g, r, iv, m.ins.a[target])
    if m.ops.flags[O_NO_RECORDS()] == 0 && terms.n >= 3 {
        ints_push(g.w.series, exact)
        ints_push(g.w.series, iv)
    }
    replace_with(m, target, exact)
    for k in irange(0, terms.n) {
        let p = terms.d[k]
        if lp_is_checked(m.ins.op[p]) {
            m.ins.op[p] = lp_plain_op(m.ins.op[p])
            m.ins.x[p] = 0
        }
    }
    lp_settle(m, f)
    lp_sweep(m, g, f)
    lp_did(g, LD_QUADRATIC())
    return true
}
