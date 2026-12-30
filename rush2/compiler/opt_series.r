// Finite differences for a quadratic in one unit-step integer counter.
// Only roots made by qf_loop qualify. Its guard proves that all terms
// and intermediate results are non-negative integers at most 2^52.
// This proof does not apply to a general polynomial in floating point.
fn qf_degree(m: Ir, g: Cfg, r: int, iv: int, v: int) -> int {
    if !lp_varies(g, m, r, v) { return 0 }
    let op = m.ins.op[v]
    if op == O_SITOF() {
        if m.ins.a[v] == iv { return 1 }
        return if lp_varies(g, m, r, m.ins.a[v]) { 3 } else { 0 }
    }
    if op != O_FADD() && op != O_FMUL() { return 3 }
    let x = qf_degree(m, g, r, iv, m.ins.a[v])
    let y = qf_degree(m, g, r, iv, m.ins.b[v])
    return if op == O_FADD() { max2(x, y) } else { x + y }
}

fn VQ_PAIR() -> int { return 128 }

// Evaluate two consecutive entries in front of the vector loop.
fn vq_eval(mut m: Ir, mut g: Cfg, v: int, iv: int, pair: int) -> int {
    if !lp_varies(g, m, g.w.x.now.r, v) { return vc_splat(m, g, v, 64) }
    let a = m.ins.a[v]
    if m.ins.op[v] == O_SITOF() {
        if a == iv { return pair }
        return vc_op1(m, g, O_VSPLAT(), VC_2D(), vc_float_of(m, g, a))
    }
    let x = vq_eval(m, g, a, iv, pair)
    let y = vq_eval(m, g, m.ins.b[v], iv, pair)
    return vc_op2(m, g, if m.ins.op[v] == O_FADD() { O_VFADD() } else { O_VFMUL() }, VC_2D(), x, y)
}

// Two IV rows per chain. Slot +4 holds the current value and then
// the input of the backedge. Slot +3 holds the second difference.
fn vq_row(mut m: Ir, mut g: Cfg, v: int, id: int, initial: int, second: int) {
    let p = lp_phi(m, g.w.x.now.head, T_V())
    lp_phi_add(m, p, g.w.x.now.enter, initial)
    ints_push(g.w.x.ivs, v)
    ints_push(g.w.x.ivs, id)
    ints_push(g.w.x.ivs, p)
    ints_push(g.w.x.ivs, second)
    ints_push(g.w.x.ivs, p)
    ints_push(g.w.x.ivs, 0)
}

fn vq_begin(mut m: Ir, mut g: Cfg, v: int, iv: int) {
    let back = g.w.at
    lp_at_end(g, m, g.w.x.now.enter)
    let start = lp_phi_of(m, iv, g.w.t.pre.d[g.w.x.now.r])
    let here = lp_add(m, g, start, g.w.x.now.place)
    let pair = vc_op(m, g, O_VINS(), VC_2D(), vc_op1(m, g, O_VSPLAT(), VC_2D(), vc_float_of(m, g, here)), vc_float_of(m, g, lp_addi(m, g, here, 1)), 0 - 1, 1)
    let two = vc_same_float(m, g, 2)
    let next = vc_op2(m, g, O_VFADD(), VC_2D(), pair, two)
    let x = vq_eval(m, g, v, iv, pair)
    let y = vq_eval(m, g, v, iv, next)
    let z = vq_eval(m, g, v, iv, vc_op2(m, g, O_VFADD(), VC_2D(), next, two))
    let d = vc_op2(m, g, O_VFSUB(), VC_2D(), y, x)
    let dd = vc_op2(m, g, O_VFSUB(), VC_2D(), vc_op2(m, g, O_VFSUB(), VC_2D(), z, y), d)
    // Two independent chains, each advancing by two pairs. The
    // initial increments are z - x and z - x + 2*dd. Both fit by
    // the bound on the first four pairs. The second difference at
    // double the stride is four times dd. No rounding is involved.
    let first = vc_op2(m, g, O_VFSUB(), VC_2D(), z, x)
    let twice = vc_op2(m, g, O_VFADD(), VC_2D(), dd, dd)
    let other = vc_op2(m, g, O_VFADD(), VC_2D(), first, twice)
    let second = vc_op2(m, g, O_VFADD(), VC_2D(), twice, twice)
    vq_row(m, g, v, VQ_PAIR(), x, second)
    vq_row(m, g, v, VQ_PAIR() + 1, first, second)
    vq_row(m, g, v, VQ_PAIR() + 2, y, second)
    vq_row(m, g, v, VQ_PAIR() + 3, other, second)
    g.w.at = back
}

fn vq_value(mut m: Ir, mut g: Cfg, v: int, j: int) -> int {
    let n = g.w.x.now.copies * vc_count(g, 64)
    if g.w.x.now.enter == g.w.x.now.head || n < 4 || n % 2 != 0 { return 0 - 1 }
    mut t = 0
    while t < g.w.series.n && g.w.series.d[t] != v { t += 2 }
    if t >= g.w.series.n { return 0 - 1 }
    let iv = g.w.series.d[t + 1]
    let r = g.w.x.now.r
    if g.w.t.count.d[r] != 1 || m.ins.blk[iv] != g.w.t.head.d[r] || ve_kind(g, iv) != VK_IV() { return 0 - 1 }
    let nth = g.w.x.now.copy * vc_count(g, 64) + j
    if nth == 0 {
        if lp_iv(m, g, r, iv) != 1 || g.w.v.step != 1 || qf_degree(m, g, r, iv, v) != 2 { return 0 - 1 }
        vq_begin(m, g, v, iv)
    }
    let id = VQ_PAIR() + 2 * (nth & 1)
    mut i = 0
    while i < g.w.x.ivs.n && (g.w.x.ivs.d[i] != v || g.w.x.ivs.d[i + 1] != id) { i += IV_ROW() }
    if i == g.w.x.ivs.n { return 0 - 1 }
    let x = g.w.x.ivs.d[i + 4]
    let d = g.w.x.ivs.d[i + IV_ROW() + 4]
    g.w.x.ivs.d[i + 4] = vc_op2(m, g, O_VFADD(), VC_2D(), x, d)
    g.w.x.ivs.d[i + IV_ROW() + 4] = vc_op2(m, g, O_VFADD(), VC_2D(), d, g.w.x.ivs.d[i + 3])
    return x
}
