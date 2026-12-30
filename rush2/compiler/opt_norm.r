// An invariant ball for a pure recurrence in opt_exit.r.
// The two coordinates have the form F(z) = Q(z) + c. The offset c
// is constant for one lane. Q is homogeneous quadratic with
// |Q(z)| <= |z|^2, where the norm is Euclidean.
//
// If all lanes are still live, a single test for an invariant ball
// can prove they will all run to the limit. No near-equality of
// two consecutive values is treated as equality.

struct NormLoop { x: int, y: int, norm: int, lanes: Ints }
struct NormForm { degree: int, a: int, b: int, c: int }

fn nm_none() -> NormForm { return NormForm { degree: 0, a: 0, b: 0, c: 0 } }

// Coefficients of x,y (linear) or x*x,x*y,y*y (quadratic).
fn nm_product(a: NormForm, b: NormForm) -> NormForm {
    if a.degree != 1 || b.degree != 1 { return nm_none() }
    return NormForm { degree: 2, a: a.a * b.a, b: a.a * b.b + a.b * b.a, c: a.b * b.b }
}

fn nm_form(m: Ir, s: NormLoop, v: int, depth: int) -> NormForm {
    if v == s.x { return NormForm { degree: 1, a: 1, b: 0, c: 0 } }
    if v == s.y { return NormForm { degree: 1, a: 0, b: 1, c: 0 } }
    let op = m.ins.op[v]
    if depth == 4 || op != O_FADD() && op != O_FSUB() && op != O_FMUL() { return nm_none() }
    let u = nm_form(m, s, m.ins.a[v], depth + 1)
    if u.degree == 0 { return nm_none() }
    let w = nm_form(m, s, m.ins.b[v], depth + 1)
    if op == O_FMUL() { return nm_product(u, w) }
    if u.degree != w.degree { return nm_none() }
    let sign = if op == O_FADD() { 1 } else { 0 - 1 }
    return NormForm { degree: u.degree, a: u.a + sign * w.a, b: u.b + sign * w.b, c: u.c + sign * w.c }
}

fn nm_fixed(m: Ir, g: Cfg, p: ExitCount, v: int) -> bool {
    return !lp_varies(g, m, p.r, v) || m.ins.blk[v] == p.h
}

fn nm_part(m: Ir, g: Cfg, p: ExitCount, s: NormLoop, phi: int) -> NormForm {
    let v = lp_phi_of(m, phi, p.step)
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    // The sign of a whole coordinate does not affect its square.
    if op == O_FADD() || op == O_FSUB() {
        if nm_fixed(m, g, p, a) { return nm_form(m, s, b, 0) }
        if nm_fixed(m, g, p, b) { return nm_form(m, s, a, 0) }
    }
    if (op == O_FMA() || op == O_FMS() || op == O_FNMA()) && nm_fixed(m, g, p, m.ins.c[v]) {
        return nm_product(nm_form(m, s, a, 1), nm_form(m, s, b, 1))
    }
    return nm_form(m, s, v, 0)
}

fn nm_square(m: Ir, v: int) -> int {
    if m.ins.op[v] != O_FMUL() || m.ins.a[v] != m.ins.b[v] { return 0 - 1 }
    return m.ins.a[v]
}

fn nm_find(m: Ir, g: Cfg, p: ExitCount, mut s: NormLoop) -> bool {
    if lp_is_const(m, p.limit) && m.ins.x[p.limit] < 40 { return false }
    let cc = m.ins.k[p.cond] & 255
    let flip = m.ins.op[m.ins.a[p.cond]] == O_CONST()
    let test = if flip { lp_swap(cc) } else { cc }
    if p.take {
        if test != C_LT() && test != C_LE() { return false }
    } else if test != C_GT() && test != C_GE() { return false }
    let end = if flip { m.ins.a[p.cond] } else { m.ins.b[p.cond] }
    if m.ins.op[end] != O_CONST() || m.ins.x[end] < 0x3ff0000000000000 || m.ins.x[end] >= 0x7ff0000000000000 { return false }
    let norm = if flip { m.ins.b[p.cond] } else { m.ins.a[p.cond] }
    if m.ins.op[norm] == O_FADD() {
        s.x = nm_square(m, m.ins.a[norm])
        s.y = nm_square(m, m.ins.b[norm])
    } else if m.ins.op[norm] == O_FMA() && m.ins.a[norm] == m.ins.b[norm] {
        s.x = m.ins.a[norm]
        s.y = nm_square(m, m.ins.c[norm])
    } else { return false }
    if s.x < 0 || s.y < 0 || s.x == s.y || !lp_is_phi(m, s.x) || !lp_is_phi(m, s.y) { return false }
    if m.ins.blk[s.x] != p.test || m.ins.blk[s.y] != p.test { return false }
    let u = nm_part(m, g, p, s, s.x)
    let v = nm_part(m, g, p, s, s.y)
    if u.degree != 2 || v.degree != 2 { return false }
    // Compare Qx^2 + Qy^2 coefficient by coefficient with
    // x^4 + 2*x^2*y^2 + y^4. Both odd terms must vanish.
    if u.a * u.a + v.a * v.a > 1 || u.c * u.c + v.c * v.c > 1 { return false }
    if u.a * u.b + v.a * v.b != 0 || u.b * u.c + v.b * v.c != 0 { return false }
    if u.b * u.b + v.b * v.b + 2 * (u.a * u.c + v.a * v.c) > 2 { return false }
    s.norm = norm
    return true
}

fn nm_save(m: Ir, g: Cfg, p: ExitCount, mut s: NormLoop, live: int) {
    ints_push(s.lanes, live)
    ints_push(s.lanes, lp_got(g, s.norm))
    ints_push(s.lanes, lp_got(g, s.x))
    ints_push(s.lanes, lp_got(g, s.y))
    ints_push(s.lanes, lp_got(g, lp_phi_of(m, s.x, p.step)))
    ints_push(s.lanes, lp_got(g, lp_phi_of(m, s.y, p.step)))
}

// Recompute one pure update from the new values in the probe block.
// This avoids keeping two copies of the state live on every backedge.
fn nm_replay(mut m: Ir, mut g: Cfg, v: int, body: int) -> int {
    if m.ins.blk[v] != body { return v }
    if lp_known(g, v) { return lp_got(g, v) }
    let x = lp_twin(m, v)
    for k in irange(0, n_uses(m, x)) { set_use(m, x, k, nm_replay(m, g, use_at(m, x, k), body)) }
    ins_link_last(m, x, m.cur)
    lp_is(g, v, x)
    return x
}

// Let z be the current point, R = 27/64 and d = 5/64. Test
// |z| <= R and |F(z) - z| <= 3/512. Polarizing Q gives a symmetric
// bilinear form B with |B(u,v)| <= |u||v| (apply the polarization
// identity to unit vectors). For |w-z| <= d we therefore have
// |F(w)-z| <= (2*R + d)*d + 3/512 = d - 1/4096.
// All points in this ball have norm at most 1/2, far from the exit.
//
// The 1/4096 margin covers binary64 rounding. The tests reject
// nonfinite operands. Passing both implies the additive coordinate
// has magnitude below one: Q is bounded by the squared norm and the
// computed successor is within 3/512 of z. The expression tree has at
// most four levels with one product along each path. On inputs <= 1
// even the sum of absolute terms is <= 256, so 1e-10 covers all errors
// in a coordinate, in the two norm tests and in the bound above.
fn nm_inside(mut m: Ir, mut g: Cfg, s: NormLoop, body: int) -> int {
    let sq = sy_op(m, O_VSPLAT(), VC_2D(), ir_const(m, T_F64(), 0x3fc6c80000000000), 0 - 1, 0)
    let step = sy_op(m, O_VSPLAT(), VC_2D(), ir_const(m, T_F64(), 0x3f02000000000000), 0 - 1, 0)
    mut all = 0 - 1
    mut k = 0
    while k < s.lanes.n {
        lp_copies(g, m)
        let a = s.lanes.d[k + 4]
        let b = s.lanes.d[k + 5]
        lp_is(g, s.lanes.d[k + 2], a)
        lp_is(g, s.lanes.d[k + 3], b)
        let value = nm_replay(m, g, s.lanes.d[k + 1], body)
        let x = sy_op(m, O_VFSUB(), VC_2D(), nm_replay(m, g, a, body), a, 0)
        let y = sy_op(m, O_VFSUB(), VC_2D(), nm_replay(m, g, b, body), b, 0)
        let dx = sy_op(m, O_VFMUL(), VC_2D(), x, x, 0)
        let dy = sy_op(m, O_VFMUL(), VC_2D(), y, y, 0)
        let small = sy_op(m, O_VFCMGE(), VC_2D(), sq, value, 0)
        let close = sy_op(m, O_VFCMGE(), VC_2D(), step, sy_op(m, O_VFADD(), VC_2D(), dx, dy, 0), 0)
        let hit = sy_op(m, O_VAND(), VC_16B(), s.lanes.d[k], sy_op(m, O_VAND(), VC_16B(), small, close, 0), 0)
        all = if all < 0 { hit } else { sy_op(m, O_VAND(), VC_16B(), all, hit, 0) }
        k += 6
    }
    let bits = emit(m, O_VUMINV(), T_I32(), all, 0 - 1, 0 - 1, 0, VC_4S())
    return ir_cmp(m, C_NE(), T_I32(), bits, ir_const(m, T_I32(), 0))
}

// Short loops run through to their normal exit. For larger limits,
// try the proof once after 24 steps. A failed proof resumes from the
// identical state at the original limit, with no extra per-step test.
fn nm_probe(mut m: Ir, mut g: Cfg, s: NormLoop, p: ExitCount, last: int, next: int, active: int, mut totals: Ints) {
    let body = m.cur
    let check = lp_block_before(m, last)
    let leave = lp_block_before(m, check)
    let head = lp_phi_from(m, m.blk.first[body], 0)  // hc_phi adds the edge from head first
    lp_at_end(g, m, g.w.t.pre.d[p.r])
    let short = lp_cmp(m, g, C_LT(), p.limit, lp_int(m, g, T_I64(), 40))
    let stop = lp_select(m, g, short, p.limit, lp_int(m, g, T_I64(), 24))
    mut v = m.blk.first[body]
    while lp_is_phi(m, v) {
        lp_phi_add(m, v, check, lp_phi_of(m, v, body))
        v = m.ins.nx[v]
    }
    let bound = hc_phi(m, body, T_I64(), head, stop)
    lp_phi_add(m, bound, body, bound)
    lp_phi_add(m, bound, check, p.limit)
    let more = ir_cmp(m, C_LT(), T_I64(), next, bound)
    ir_br(m, ir_bin(m, O_AND(), T_I32(), more, active), body, leave)
    m.cur = leave
    let rest = ir_cmp(m, C_LT(), T_I64(), next, p.limit)
    ir_br(m, ir_bin(m, O_AND(), T_I32(), rest, active), check, last)
    m.cur = check
    let full = sy_op(m, O_VSPLAT(), VC_2D(), p.limit, 0 - 1, 0)
    ir_br(m, nm_inside(m, g, s, body), last, body)
    for k in irange(0, totals.n) {
        let result = hc_phi(m, last, T_V(), leave, totals.d[k])
        lp_phi_add(m, result, check, full)
        totals.d[k] = result
    }
}
