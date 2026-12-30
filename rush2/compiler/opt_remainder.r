// Interleave more independent chains of (a, b) = (b, a % b).
// When b reaches zero, the IR defines a % 0 = a. From then on,
// (a, 0) and (0, a) alternate. The result a | b is unchanged.
// Test at entry, then once every two steps. The group ends when all
// unsigned minima are zero. No source-level check is dropped.
// Only the two values and the original loop test can be in a step.

fn twr_nonzero(m: Ir, test: int, yes: bool, v: int) -> bool {
    if m.ins.op[test] != O_ICMP() || m.ins.a[test] != v || !lp_const_is(m, m.ins.b[test], 0) { return false }
    let cc = m.ins.k[test] & 255
    return if yes { cc == C_NE() } else { cc == C_EQ() }
}

// Some arithmetic on the old accumulator is independent of every
// future input. Keep it with the original end of the round. Trace
// dependencies backwards through the pure prefix of the latch,
// including indirect uses through another carried value.
fn twr_mark(m: Ir, mut g: Cfg, v: int) {
    for k in irange(0, n_uses(m, v)) {
        let w = use_at(m, v, k)
        if w >= 0 { lp_is(g, w, w) }
    }
}

fn twr_inputs(m: Ir, mut g: Cfg, t: Twin) -> bool {
    lp_copies(g, m)
    mut v = m.blk.first[t.head]
    while v >= 0 {
        twr_mark(m, g, v)
        v = m.ins.nx[v]
    }
    mut i = g.w.e.n
    while i > 0 {
        i -= 1
        let w = g.w.e.d[i]
        if lp_known(g, w) { twr_mark(m, g, w) }
    }
    v = m.blk.first[t.head]
    while lp_is_phi(m, v) {
        if lp_known(g, v) && !tw_is_early(m, g, t, lp_phi_of(m, v, t.last)) { return false }
        v = m.ins.nx[v]
    }
    mut n = 0
    for j in irange(0, g.w.e.n) {
        let w = g.w.e.d[j]
        if lp_known(g, w) {
            g.w.e.d[n] = w
            n += 1
        }
    }
    g.w.e.n = n
    return true
}

fn twr_shape(m: Ir, mut g: Cfg, t: Twin) -> int {
    if m.ops.flags[O_NO_RECORDS()] != 0 || !t.guarded || g.w.v.most < 8 || lp_size(g, m, t.r) > 32 { return 0 - 1 }
    let first = m.blk.first[t.body]
    if !lp_is_phi(m, first) || !lp_is_phi(m, m.ins.nx[first]) { return 0 - 1 }
    let rem = m.ins.nx[m.ins.nx[first]]
    if m.ins.op[rem] != O_UREM() && m.ins.op[rem] != O_SREM() { return 0 - 1 }
    let a = m.ins.a[rem]
    let b = m.ins.b[rem]
    if a == b || !lp_is_phi(m, a) || m.ins.blk[a] != t.body || !lp_is_phi(m, b) || m.ins.blk[b] != t.body { return 0 - 1 }
    if lp_phi_of(m, a, t.body) != b || lp_phi_of(m, b, t.body) != rem { return 0 - 1 }
    if m.ins.nx[rem] != t.go || m.ins.nx[t.go] != m.blk.last[t.body] || !twr_nonzero(m, t.go, t.on, rem) { return 0 - 1 }
    if !twr_nonzero(m, t.cond, t.yes, lp_phi_of(m, b, t.front)) { return 0 - 1 }
    let result = m.blk.first[t.last]
    if !lp_is_phi(m, result) || lp_is_phi(m, m.ins.nx[result]) { return 0 - 1 }
    if lp_phi_of(m, result, t.head) != lp_phi_of(m, a, t.front) || tw_behind(m, t, result) != b { return 0 - 1 }
    return if twr_inputs(m, g, t) { rem } else { 0 - 1 }
}

fn TWR_WIDTH() -> int { return 8 }
fn TWR_DEPTH() -> int { return 2 }

// The ordinary two-round map holds the current round in its second
// column. Move all header values at once, including swaps.
fn twr_advance(m: Ir, mut g: Cfg, t: Twin, n: int) {
    for j in irange(0, n) { g.w.b.d[j] = tw_got(g, lp_phi_of(m, g.w.a.d[j], t.last), 2) }
    for j in irange(0, n) { g.w.s.d[j] = g.w.b.d[j] }
}

fn twr_write(mut m: Ir, mut g: Cfg, t: Twin, from: int, rest: int, rounds: int, rem: int) -> int {
    let head = lp_block_before(m, rest)
    let test = lp_block_before(m, rest)
    let step = lp_block_before(m, rest)
    let end = lp_block_before(m, rest)
    let out = lp_block_before(m, rest)
    let pre = g.w.t.pre.d[t.r]
    m.blk.facts[head] = LF_DONE()
    m.blk.facts[test] = LF_DONE()
    let left = hc_phi(m, head, T_I64(), from, rounds)
    mut p = m.blk.first[t.head]
    while lp_is_phi(m, p) {
        m.pos = m.ins.pos[p]
        tw_is(g, p, 2, hc_phi(m, head, m.ins.ty[p], from, lp_phi_of(m, p, pre)))
        p = m.ins.nx[p]
    }
    let n = g.w.a.n
    let x = lp_phi_of(m, m.ins.a[rem], t.front)
    let y = lp_phi_of(m, m.ins.b[rem], t.front)
    let ty = m.ins.ty[rem]
    mut a = ints_new(TWR_WIDTH())
    mut b = ints_new(TWR_WIDTH())
    // Save the inputs for each round. The two sets of initial values
    // are also the phis of the parallel remainder loop.
    for i in irange(0, TWR_WIDTH()) {
        tw_copy(m, g, t.head, head, 2, 0)
        tw_copy(m, g, t.last, head, 2, 1)
        for j in irange(0, g.w.a.n) { tw_row(g, g.w.s.d[j]) }
        m.pos = m.ins.pos[rem]
        ints_push(a, hc_phi(m, test, ty, head, tw_got(g, x, 2)))
        ints_push(b, hc_phi(m, test, ty, head, tw_got(g, y, 2)))
        twr_advance(m, g, t, n)
    }
    let row = g.w.a.n
    lp_jmp(m, head, test)
    m.cur = test
    mut live = ir_const(m, ty, 0)
    mut results = ints_new(TWR_WIDTH())
    for i in irange(0, TWR_WIDTH()) {
        mut u = a.d[i]
        mut v = b.d[i]
        m.cur = test
        live = ir_bin(m, O_OR(), ty, live, ir_bin(m, O_UMIN(), ty, u, v))
        m.cur = end
        ints_push(results, ir_bin(m, O_OR(), ty, u, v))
        m.cur = step
        for j in irange(0, TWR_DEPTH()) {
            let r = ir_bin(m, m.ins.op[rem], ty, u, v)
            u = v
            v = r
        }
        lp_phi_add(m, a.d[i], step, u)
        lp_phi_add(m, b.d[i], step, v)
    }
    ir_jmp(m, test)
    m.cur = test
    ir_br(m, ir_cmp(m, C_NE(), ty, live, ir_const(m, ty, 0)), step, end)
    // Commit the original ends of rounds in source order. Restore only
    // independent inputs: carried results now come from the previous end.
    for i in irange(0, TWR_WIDTH()) {
        for j in irange(if i == 0 { 0 } else { n }, row) { g.w.s.d[j] = tw_at(g, i * row, j) }
        tw_is(g, m.blk.first[t.last], 2, results.d[i])
        tw_copy(m, g, t.last, end, 2, 2)
        if i + 1 < TWR_WIDTH() { twr_advance(m, g, t, n) }
    }
    for j in irange(0, n) { lp_phi_add(m, tw_at(g, 0, j), end, tw_got(g, lp_phi_of(m, g.w.a.d[j], t.last), 2)) }
    m.cur = end
    let now = ir_bin(m, O_SUB(), T_I64(), left, ir_const(m, T_I64(), TWR_WIDTH()))
    lp_phi_add(m, left, end, now)
    ir_br(m, ir_cmp(m, C_NE(), T_I64(), now, ir_const(m, T_I64(), 0)), head, out)
    return out
}
