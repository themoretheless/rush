// Sum a wrapping arithmetic progression. Divide the even factor before
// multiplying, so the high bit of the triangular number is not lost.
fn per_sum(mut m: Ir, g: Cfg, n: int, first: int, step: int) -> int {
    let one = lp_int(m, g, T_I64(), 1)
    let half = lp_bin(m, g, O_SHR(), T_I64(), n, one)
    let odd = lp_bin(m, g, O_AND(), T_I64(), n, one)
    let factor = lp_add(m, g, lp_addi(m, g, n, 0 - 1), odd)
    let tri = lp_mul(m, g, half, factor)
    return lp_add(m, g, lp_muli(m, g, n, first), lp_muli(m, g, tri, step))
}

// Prefix [0,n). A dynamic lower bound needs just one subtraction.
fn per_prefix(mut m: Ir, g: Cfg, n: int, first: int, a: int, offset: int, period: int, mode: int) -> int {
    let counting = (mode & 1) != 0
    let exclude = (mode & 2) != 0
    if lp_const_is(m, n, 0) { return n }
    mut sum = lp_int(m, g, T_I64(), 0)
    if offset >= 0 {
        let count = lp_bin(m, g, O_UDIV(), T_I64(), lp_addi(m, g, n, period - 1 - offset), lp_int(m, g, T_I64(), period))
        sum = if counting { count } else { per_sum(m, g, count, first + a * offset, a * period) }
    }
    if exclude { sum = lp_sub(m, g, if counting { n } else { per_sum(m, g, n, first, a) }, sum) }
    return sum
}

// Called only after lp_delete has excluded effects and traps and closed
// the loop. A single result selects sum + value or sum on value % d == 0.
// The original loop remains reachable if the mapped values could wrap.
fn per_reduce(mut m: Ir, mut g: Cfg, r: int, out: int) -> bool {
    let h = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    if g.w.t.count.d[r] != 1 || n_succ(m, pre) != 1 || lp_latch_cond(m, g, r) != C_LT() { return false }
    let p = m.blk.first[out]
    if !lp_is_phi(m, p) || lp_is_phi(m, m.ins.nx[p]) || m.ins.ty[p] != T_I64() { return false }
    let result = lp_phi_of(m, p, h)
    if result < 0 { return false }
    let counting = m.ins.op[result] == O_ADD()
    mut test = m.ins.a[result]
    mut acc = m.ins.c[result]
    mut add = m.ins.b[result]
    if counting {
        acc = m.ins.a[result]
        if m.ins.op[add] != O_ZEXT() { acc = m.ins.b[result] ; add = m.ins.a[result] }
        if m.ins.op[add] != O_ZEXT() { return false }
        test = m.ins.a[add]
    } else if m.ins.op[result] != O_SELECT() { return false }
    if m.ins.op[test] != O_ICMP() || !lp_const_is(m, m.ins.b[test], 0) { return false }
    let cc = m.ins.k[test] & 255
    if cc != C_EQ() && cc != C_NE() { return false }
    let rem = m.ins.a[test]
    if m.ins.op[rem] != O_SREM() && m.ins.op[rem] != O_UREM() && m.ins.op[rem] != O_AND() { return false }
    if !lp_is_const(m, m.ins.b[rem]) { return false }
    mut d = m.ins.x[m.ins.b[rem]]
    if m.ins.op[rem] == O_AND() {
        if d < 1 || d > 255 || (d & (d + 1)) != 0 { return false }
        d += 1
    }
    if d < 2 || d > 256 { return false }
    let value = m.ins.a[rem]
    if m.ins.ty[value] != T_I64() { return false }
    mut exclude = cc == C_NE()
    if !counting {
        if m.ins.op[add] != O_ADD() { add = m.ins.c[result] ; acc = m.ins.b[result] ; exclude = !exclude }
        if m.ins.op[add] != O_ADD() { return false }
        if !((m.ins.a[add] == acc && m.ins.b[add] == value) || (m.ins.b[add] == acc && m.ins.a[add] == value)) { return false }
    }
    if !lp_is_phi(m, acc) || m.ins.blk[acc] != h || lp_phi_of(m, acc, h) != result { return false }
    let next = lp_latch_left(m, g, r)
    let end = lp_latch_right(m, g, r)
    if m.ins.op[next] != O_ADD() || !lp_const_is(m, m.ins.b[next], 1) || lp_varies(g, m, r, end) { return false }
    let iv = m.ins.a[next]
    if !lp_is_phi(m, iv) || m.ins.blk[iv] != h || lp_phi_of(m, iv, h) != next || m.ins.ty[iv] != T_I64() { return false }
    let start = lp_phi_of(m, iv, pre)
    if start < 0 { return false }
    mut x = value
    mut b = 0
    mut a = 1
    if m.ins.op[x] == O_ADD() && lp_is_const(m, m.ins.b[x]) { b = m.ins.x[m.ins.b[x]] ; x = m.ins.a[x] }
    if m.ins.op[x] == O_MUL() || m.ins.op[x] == O_SHL() {
        if !lp_is_const(m, m.ins.b[x]) { return false }
        let k = m.ins.x[m.ins.b[x]]
        if k < 0 || k > 62 && m.ins.op[x] == O_SHL() { return false }
        a = if m.ins.op[x] == O_MUL() { k } else { 1 << k }
        x = m.ins.a[x]
    }
    if x != iv || a <= 0 || b < 0 { return false }
    let limit = (LP_MAX() - b) / a
    if lp_is_const(m, start) && (m.ins.x[start] < 0 || m.ins.x[start] == LP_MAX() || m.ins.x[start] > limit) { return false }
    let residue = b % d
    mut offset = 0 - 1
    mut period = 0
    mut u = residue
    while true {
        if u == 0 { offset = period }
        period += 1
        u = (u + a % d) % d
        if u == residue { break }
    }
    if a > LP_MAX() / period || offset > limit { return false }
    lp_at_end(g, m, pre)
    // A rotated loop runs at least once on entry.
    let last = lp_bin(m, g, O_SMAX(), T_I64(), end, lp_addi(m, g, start, 1))
    let mode = b2i(counting) + 2 * b2i(exclude)
    let high = per_prefix(m, g, last, b, a, offset, period, mode)
    let low = per_prefix(m, g, start, b, a, offset, period, mode)
    let sum = lp_sub(m, g, high, low)
    let total = lp_add(m, g, lp_phi_of(m, acc, pre), sum)
    lp_phi_add(m, p, pre, total)
    mut ok = 0 - 1
    if !lp_is_const(m, start) { ok = lp_cmp(m, g, C_ULT(), start, lp_int(m, g, T_I64(), LP_MAX())) }
    if limit < LP_MAX() - 1 { ok = lp_both(m, g, ok, lp_cmp(m, g, C_LE(), last, lp_int(m, g, T_I64(), limit + 1))) }
    if ok < 0 { lp_turn(m, pre, h, out) }
    else {
        lp_branch(m, pre, ok, out, h)
        ints_push(g.w.done, h)
    }
    lp_did(g, LD_DELETE())
    return true
}
