// Repeated integer min/max with one changed element. Keep each bound
// when the old element was not the winner, or the new element extends
// the bound. Otherwise rescan, including when a tie might have survived.

// The seed is fixed, or comes from element zero immediately before
// scanning the rest. The latter case includes zero in the tracked range.
fn de_seed(m: Ir, g: Cfg, t: Twin, d: Delta, v: int, read: int) -> bool {
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if a != read && b != read { return false }
    let p = if a == read { b } else { a }
    if !lp_is_phi(m, p) || m.ins.blk[p] != t.body || lp_phi_of(m, p, t.body) != v { return false }
    let seed = lp_phi_of(m, p, t.head)
    if lp_const_is(m, lp_phi_of(m, d.iv, t.head), 0) { return !lp_varies(g, m, t.r, seed) }
    if seed < 0 || m.ins.op[seed] != O_LOAD() || m.ins.blk[seed] != t.head { return false }
    if m.ins.a[seed] != d.base || m.ins.b[seed] >= 0 || m.ins.x[seed] != 0 { return false }
    return lp_mem_fmt(m, seed) == M_I64() && (m.ins.k[seed] & (MF_ANY() + MF_RO())) == 0
}

fn de_extrema(mut m: Ir, mut g: Cfg, t: Twin, mut d: Delta) -> bool {
    if lp_mem_fmt(m, d.put) != M_I64() || d.shift != 3 || lp_mem_scale(m, d.put) != 3 || m.ins.x[d.put] != 0 { return false }
    if lp_is_phi(m, m.blk.first[t.last]) { return false }
    if !dt_range(m, g, t, d, true) { return false }
    mut read = 0 - 1
    mut bounds = ints_new(2)
    mut v = m.blk.first[t.body]
    while v != m.blk.last[t.body] {
        let op = m.ins.op[v]
        if op == O_LOAD() {
            if read >= 0 || m.ins.a[v] != d.base || m.ins.b[v] != d.iv || m.ins.x[v] != 0 { return false }
            if lp_mem_fmt(m, v) != M_I64() || lp_mem_scale(m, v) != 3 || (m.ins.k[v] & (MF_ANY() + MF_RO())) != 0 { return false }
            read = v
        } else if op >= O_SMIN() && op <= O_UMAX() {
            if read < 0 || bounds.n == 2 || !de_seed(m, g, t, d, v, read) { return false }
            ints_push(bounds, v)
        } else if op != O_PHI() && v != t.go && v != m.ins.a[t.go] { return false }
        v = m.ins.nx[v]
    }
    if bounds.n == 0 { return false }
    lp_far_uses(m, g, t.inner)
    mut i = 0
    while i < g.w.z.n {
        let x = g.w.z.d[i]
        if x != bounds.d[0] && (bounds.n == 1 || x != bounds.d[1]) { return false }
        i += 3
    }
    let ty = T_I64()
    let pre = g.w.t.pre.d[t.r]
    lp_at_end(g, m, pre)
    let zero = lp_int(m, g, ty, 0)
    let reuse = hc_phi(m, t.head, T_I32(), pre, lp_int(m, g, T_I32(), 0))
    let step = lp_block_before(m, t.last)
    lp_jmp(m, step, t.last)
    lp_branch(m, t.head, reuse, step, t.body)
    // Only read an element already visited, and bound the whole span
    // so indices cannot alias through address wraparound.
    lp_at(g, d.put)
    let short = lp_cmp(m, g, C_ULE(), d.end, lp_int(m, g, ty, 1 << 59))
    let inside = lp_both(m, g, short, lp_cmp(m, g, C_ULT(), d.index, d.end))
    let old = lp_twin(m, read)
    let safe_index = lp_select(m, g, inside, d.index, zero)
    m.ins.b[old] = safe_index
    ins_link_before(m, old, d.put)
    mut ok = inside
    mut join = ints_new(2)
    for k in irange(0, bounds.n) {
        let x = bounds.d[k]
        let kept = hc_phi(m, t.head, ty, pre, zero)
        let y = hc_phi(m, t.last, ty, t.body, x)
        lp_phi_add(m, y, step, kept)
        ints_push(join, y)
        i = 0
        while i < g.w.z.n {
            if g.w.z.d[i] == x { set_use(m, g.w.z.d[i + 1], g.w.z.d[i + 2], y) }
            i += 3
        }
    }
    // The value written may itself depend on one of the extrema.
    let value = m.ins.c[d.put]
    for k in irange(0, bounds.n) {
        let y = join.d[k]
        let better = lp_bin(m, g, m.ins.op[bounds.d[k]], ty, y, value)
        lp_phi_add(m, lp_phi_of(m, y, step), t.last, better)
        let same = lp_cmp(m, g, C_NE(), y, old)
        let wins = lp_cmp(m, g, C_EQ(), better, value)
        ok = lp_both(m, g, ok, lp_bin(m, g, O_OR(), T_I32(), same, wins))
    }
    lp_phi_add(m, reuse, t.last, ok)
    lp_did(g, LD_DELTA())
    return true
}
