// Ordered floating extrema: if a[i] > best { best = a[i] }, or <.
// Unlike max/min, this ignores a NaN in the input, keeps a NaN in the
// seed and distinguishes the signs of two equal zeros. Start every lane
// with the seed and use the original ordered comparison. When zero wins
// the vector prefix, replay it in order to retain the first zero's sign.

fn pk_choose(mut m: Ir, shape: int, less: bool, a: int, b: int) -> int {
    let mask = if less { sy_op(m, O_VFCMGT(), shape, a, b, 0) } else { sy_op(m, O_VFCMGT(), shape, b, a, 0) }
    return emit(m, O_VBSL(), T_V(), mask, b, a, 0, VC_16B())
}

// The scalar loop always runs at least one round. This preserves all
// live values at its exit, including the last index and comparison.
fn pk_prefix(mut m: Ir, mut g: Cfg, r: int, i: int, best: int, read: int, less: bool) {
    let head = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    let first = lp_phi_of(m, i, pre)
    let seed = lp_phi_of(m, best, pre)
    let ty = m.ins.ty[best]
    let shape = if ty == T_F32() { VC_4S() } else { VC_2D() }
    let width = 16 >> shape
    let copies = 8
    let stride = copies * width
    lp_facts_of(m, g, r)
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[read]
    if !lp_trip(m, g, r) || !g.w.v.exact || g.w.v.most <= stride { return }
    let trip = g.w.v.trip
    let enough = lp_cmp(m, g, C_ULT(), lp_addi(m, g, trip, 0 - (stride + 1)), lp_int(m, g, T_I64(), (1 << 47) - stride))
    let ok = lp_both(m, g, enough, lp_cmp(m, g, C_ULT(), first, lp_int(m, g, T_I64(), 1 << 47)))
    if lp_const_is(m, ok, 0) { return }
    let n = lp_bin(m, g, O_AND(), T_I64(), lp_addi(m, g, trip, 0 - 1), lp_int(m, g, T_I64(), 0 - stride))
    let end = lp_add(m, g, first, n)
    let init = lp_block_before(m, head)
    let scan = lp_block_before(m, head)
    let join = lp_block_before(m, head)
    let rest = lp_block_before(m, head)
    m.blk.facts[head] = bor(m.blk.facts[head], LF_DONE())
    m.blk.facts[scan] = LF_DONE()
    m.cur = init
    let start = sy_op(m, O_VSPLAT(), shape, seed, 0 - 1, 0)
    ir_jmp(m, scan)
    let at = hc_phi(m, scan, T_I64(), init, first)
    mut peaks = ints_new(copies)
    for j in irange(0, copies) { ints_push(peaks, hc_phi(m, scan, T_V(), init, start)) }
    m.cur = scan
    for j in irange(0, copies) {
        let v = ir_load(m, T_V(), m.ins.a[read], at, m.ins.x[read] + 16 * j, M_V() + (shape << 4))
        let top = pk_choose(m, shape, less, peaks.d[j], v)
        lp_phi_add(m, peaks.d[j], scan, top)
        peaks.d[j] = top
    }
    let next = ir_bin(m, O_ADD(), T_I64(), at, ir_const(m, T_I64(), stride))
    lp_phi_add(m, at, scan, next)
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), next, end), scan, join)
    m.cur = join
    mut groups = copies
    while groups > 1 {
        groups = groups / 2
        for j in irange(0, groups) { peaks.d[j] = pk_choose(m, shape, less, peaks.d[j], peaks.d[j + groups]) }
    }
    mut out = emit(m, O_VEXT(), ty, peaks.d[0], 0 - 1, 0 - 1, 0, shape)
    for j in irange(1, width) {
        let v = emit(m, O_VEXT(), ty, peaks.d[0], 0 - 1, 0 - 1, j, shape)
        let better = ir_cmp(m, if less { C_LT() } else { C_GT() }, ty, v, out)
        out = emit(m, O_SELECT(), ty, better, v, out, 0, 0)
    }
    let keep = ir_cmp(m, C_NE(), ty, out, ir_const(m, ty, 0))
    let pos = emit(m, O_SELECT(), T_I64(), keep, end, first, 0, 0)
    let value = emit(m, O_SELECT(), ty, keep, out, seed, 0, 0)
    ir_jmp(m, rest)
    let idx = hc_phi(m, rest, T_I64(), pre, first)
    let val = hc_phi(m, rest, ty, pre, seed)
    lp_phi_add(m, idx, join, pos)
    lp_phi_add(m, val, join, value)
    lp_phi_set(m, i, pre, idx)
    lp_phi_set(m, best, pre, val)
    lp_rename_pred(m, head, pre, rest)
    m.cur = rest
    ir_jmp(m, head)
    lp_branch(m, pre, ok, init, rest)
    lp_did(g, LD_VECTOR())
}

fn pk_loop(mut m: Ir, mut g: Cfg, r: int) {
    if g.w.t.count.d[r] != 1 || g.w.t.pre.d[r] < 0 { return }
    let b = g.w.t.head.d[r]
    if (m.blk.facts[b] & (LF_DONE() + LF_COUNTS())) != 0 || g.w.t.latch.d[r] != b || lp_latch_cond(m, g, r) != C_LT() { return }
    let i = m.blk.first[b]
    if !lp_is_phi(m, i) { return }
    let j = m.ins.nx[i]
    if !lp_is_phi(m, j) { return }
    let index = if m.ins.ty[i] == T_I64() { i } else { j }
    let best = if index == i { j } else { i }
    let ty = m.ins.ty[best]
    if !is_flt(ty) || !cy_step(m, b, index) || lp_latch_left(m, g, r) != lp_phi_of(m, index, b) { return }
    let pick = lp_phi_of(m, best, b)
    if pick < 0 || m.ins.op[pick] != O_SELECT() || m.ins.c[pick] != best { return }
    let test = m.ins.a[pick]
    let read = m.ins.b[pick]
    if m.ins.op[test] != O_FCMP() || m.ins.a[test] != read || m.ins.b[test] != best { return }
    let cc = m.ins.k[test] & 255
    if cc != C_GT() && cc != C_LT() { return }
    if m.ins.op[read] != O_LOAD() || m.ins.blk[read] != b || m.ins.b[read] != index || lp_varies(g, m, r, m.ins.a[read]) { return }
    if (m.ins.k[read] & MF_ANY()) != 0 || m.ins.x[read] > (1 << 30) || m.ins.x[read] < 0 - (1 << 30) { return }
    if lp_mem_fmt(m, read) != (if ty == T_F32() { M_F32() } else { M_F64() }) || lp_mem_scale(m, read) != (if ty == T_F32() { 2 } else { 3 }) { return }
    let term = m.blk.last[b]
    mut v = m.ins.nx[j]
    while v != term {
        if v != read && v != test && v != pick && v != m.ins.a[term] && v != lp_latch_left(m, g, r) && m.ins.op[v] != O_CONST() { return }
        v = m.ins.nx[v]
    }
    pk_prefix(m, g, r, index, best, read, cc == C_LT())
}
