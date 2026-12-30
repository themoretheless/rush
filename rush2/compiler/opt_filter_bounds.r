// A block of adjacent queries can share one conservative rejection mask.
// Enclose each query operand by an interval, then evaluate the row test
// on those intervals. Only discard rows proved to fail throughout the
// block. Always run the original scalar test on the remaining rows.
//
// This is useful for short tables and sparse matches. It does not need
// a monotone sequence of query values, sorted rows or fast-math flags.
struct FilterBounds {
    on: bool, tick: int, pack: int, valid: int, held: int, expiry: int, until: int,
    inputs: Ints, values: Ints, low: Ints, high: Ints
}

fn rb_new() -> FilterBounds {
    return FilterBounds { on: false, tick: 0, pack: 0, valid: 0, held: 0, expiry: 0, until: 0,
        inputs: ints_new(20), values: ints_new(32), low: ints_new(32), high: ints_new(32) }
}

// Leaves must dominate the loop. Do not duplicate loads, checked
// operations or anything that can depend on previous search results.
fn rb_visit(m: Ir, g: Cfg, d: RecordTable, mut s: FilterBounds, v: int, depth: int) -> bool {
    if lp_has(s.values, v) { return true }
    if depth > 12 || m.ins.ty[v] != T_F64() { return false }
    if lp_varies(g, m, d.r, v) {
        let op = m.ins.op[v]
        if op == O_SITOF() {
            if m.ins.a[v] != s.tick || m.ins.k[v] != T_I64() { return false }
        } else {
            if !(op >= O_FADD() && op <= O_FDIV() || op == O_FSQRT() || op == O_FNEG() || op >= O_FMA() && op <= O_FNMA()) { return false }
            for i in irange(0, n_uses(m, v)) {
                if !rb_visit(m, g, d, s, use_at(m, v, i), depth + 1) { return false }
            }
        }
    }
    ints_push(s.values, v)
    return s.values.n <= 20
}

fn rb_plan(m: Ir, g: Cfg, d: RecordTable, p: RecordScan, mut s: FilterBounds) -> bool {
    let last = g.w.t.latch.d[d.r]
    if last == d.top || last == p.pre || last == ve_exit(m, g, p.r) && !dominates(g, p.pre, last) { return false }
    if d.tests.n < 2 || d.tests.n > 8 { return false }
    let cc = m.ins.k[p.cond] & 255
    if p.skip && cc != C_LT() && cc != C_LE() || !p.skip && cc != C_GE() && cc != C_GT() { return false }
    let test = d.tests.d[d.tests.n - 1]
    if m.ins.a[p.cond] != test || lp_varies(g, m, d.r, m.ins.b[p.cond]) { return false }
    if m.ins.a[test] != m.ins.b[test] || !lp_has(d.tests, m.ins.a[test]) { return false }
    if m.ins.op[test] == O_FMS() {
        if !lp_has(d.negative, m.ins.c[test]) { return false }
    } else if m.ins.op[test] != O_FMA() || !lp_has(d.columns, m.ins.c[test]) { return false }
    s.tick = m.ins.a[lp_latch_left(m, g, d.r)]
    for i in irange(0, d.tests.n - 1) {
        let v = d.tests.d[i]
        let op = m.ins.op[v]
        if op == O_FMUL() || op == O_FMA() {
            if !lp_has(d.columns, m.ins.a[v]) && !lp_has(d.columns, m.ins.b[v]) { return false }
        } else if op != O_FADD() && op != O_FSUB() { return false }
        for j in irange(0, n_uses(m, v)) {
            let a = use_at(m, v, j)
            if lp_has(d.columns, a) || lp_has(d.tests, a) || lp_has(s.inputs, a) { continue }
            if !rb_visit(m, g, d, s, a, 0) { return false }
            ints_push(s.inputs, a)
        }
    }
    return s.inputs.n > 0 && s.inputs.n <= 4
}

fn rb_at(s: FilterBounds, v: int) -> int {
    for i in irange(0, s.values.n) { if s.values.d[i] == v { return i } }
    return 0 - 1
}

// Each row operand and each query endpoint must be at most 2^48
// in magnitude. Seven steps, each adding or multiplying by a fixed
// column, grow this by at most 49 exponent bits each. Even the final
// fused square is finite. An invalid bound forces a full scalar scan.
fn rb_check(mut m: Ir, ok: int, x: int) -> int {
    let limit = ir_const(m, T_F64(), 0x42f0000000000000)
    let good = ir_cmp(m, C_LE(), T_F64(), ir_un(m, O_FABS(), T_F64(), x), limit)
    return ir_bin(m, O_AND(), T_I32(), ok, good)
}

fn rb_op(mut m: Ir, op: int, vec: bool, a: int, b: int, c: int) -> int {
    if !vec { return emit(m, op, T_F64(), a, b, c, 0, 0) }
    let code = if op == O_FMA() { O_VFMA() } else { vc_flt_code(op) }
    return emit(m, code, T_V(), a, b, c, 0, VC_2D())
}

// For products, test both endpoints of each nonconstant factor.
// For division the denominator must have a single strict sign.
// For a fused operation take the appropriate end of the addend,
// without splitting the multiplication from the addition.
fn rb_end(mut m: Ir, s: FilterBounds, v: int, vec: bool, upper: bool) -> int {
    let op = m.ins.op[v]
    let a = rb_at(s, m.ins.a[v])
    let b = rb_at(s, m.ins.b[v])
    let x = if upper { s.high.d[a] } else { s.low.d[a] }
    let no = 0 - 1
    if op == O_FSQRT() { return ir_un(m, op, T_F64(), x) }
    if op == O_FNEG() { return ir_un(m, op, T_F64(), if upper { s.low.d[a] } else { s.high.d[a] }) }
    if op == O_FADD() || op == O_FSUB() {
        let y = if upper == (op == O_FADD()) { s.high.d[b] } else { s.low.d[b] }
        return rb_op(m, op, vec, x, y, no)
    }
    mut z = no
    if op >= O_FMA() && op <= O_FNMA() {
        let c = rb_at(s, m.ins.c[v])
        z = if upper != (op == O_FMS()) { s.high.d[c] } else { s.low.d[c] }
    }
    let combine = if upper { O_FMAX() } else { O_FMIN() }
    mut value = no
    for i in irange(0, 4) {
        if (i & 1) != 0 && s.low.d[a] == s.high.d[a] || i >= 2 && s.low.d[b] == s.high.d[b] { continue }
        let left = if (i & 1) == 0 { s.low.d[a] } else { s.high.d[a] }
        let right = if i < 2 { s.low.d[b] } else { s.high.d[b] }
        let term = rb_op(m, op, vec, left, right, z)
        value = if value < 0 { term } else { rb_op(m, combine, vec, value, term, no) }
    }
    return value
}

fn rb_start(mut m: Ir, g: Cfg, d: RecordTable, p: RecordScan, mut s: FilterBounds, zero: int) -> int {
    let init = lp_block_before(m, p.head)
    s.held = hc_phi(m, d.top, T_I64(), s.pack, zero)
    s.expiry = hc_phi(m, d.top, T_I64(), s.pack, zero)
    m.cur = init
    s.until = ir_bin(m, O_ADD(), T_I64(), s.tick, ir_const(m, T_I64(), 32))
    let end = ir_bin(m, O_SUB(), T_I64(), s.until, ir_const(m, T_I64(), 1))
    for j in irange(0, s.values.n) {
        let v = s.values.d[j]
        mut lo = v
        mut hi = v
        if lp_varies(g, m, d.r, v) {
            if m.ins.op[v] == O_SITOF() {
                lo = emit(m, O_SITOF(), T_F64(), s.tick, 0 - 1, 0 - 1, 0, T_I64())
                hi = emit(m, O_SITOF(), T_F64(), end, 0 - 1, 0 - 1, 0, T_I64())
            } else {
                if m.ins.op[v] == O_FDIV() {
                    let b = rb_at(s, m.ins.b[v])
                    let z = ir_const(m, T_F64(), 0)
                    if s.low.d[b] == s.high.d[b] {
                        let nz = ir_cmp(m, C_NE(), T_F64(), s.low.d[b], z)
                        s.valid = ir_bin(m, O_AND(), T_I32(), s.valid, nz)
                    } else {
                        let pos = ir_cmp(m, C_GT(), T_F64(), s.low.d[b], z)
                        let neg = ir_cmp(m, C_LT(), T_F64(), s.high.d[b], z)
                        s.valid = ir_bin(m, O_AND(), T_I32(), s.valid, ir_bin(m, O_OR(), T_I32(), pos, neg))
                    }
                }
                lo = rb_end(m, s, v, false, false)
                hi = rb_end(m, s, v, false, true)
            }
        }
        // The induction range, including the last partial group,
        // stays below 2^31. Its conversion needs no magnitude test.
        if lo == v || m.ins.op[v] != O_SITOF() && m.ins.op[v] != O_FNEG() {
            s.valid = rb_check(m, s.valid, lo)
            if lo != hi { s.valid = rb_check(m, s.valid, hi) }
        }
        ints_push(s.low, lo)
        ints_push(s.high, hi)
    }
    for j in irange(0, s.inputs.n) {
        let i = rb_at(s, s.inputs.d[j])
        s.low.d[i] = sy_op(m, O_VSPLAT(), VC_2D(), s.low.d[i], 0 - 1, 0)
        s.high.d[i] = sy_op(m, O_VSPLAT(), VC_2D(), s.high.d[i], 0 - 1, 0)
    }
    return init
}

fn rb_pair(mut m: Ir, mut g: Cfg, d: RecordTable, mut s: FilterBounds) {
    let from = s.values.n
    for k in irange(0, d.columns.n + d.tests.n - 1) {
        mut v = 0
        mut lo = 0
        mut hi = 0
        if k < d.columns.n {
            v = d.columns.d[k]
            lo = lp_got(g, v)
            hi = lo
        } else {
            v = d.tests.d[k - d.columns.n]
            lo = rb_end(m, s, v, true, false)
            hi = rb_end(m, s, v, true, true)
        }
        ints_push(s.values, v)
        ints_push(s.low, lo)
        ints_push(s.high, hi)
    }
    let test = d.tests.d[d.tests.n - 1]
    let a = rb_at(s, m.ins.a[test])
    let lo = sy_op(m, O_VFABS(), VC_2D(), s.low.d[a], 0 - 1, 0)
    let hi = sy_op(m, O_VFABS(), VC_2D(), s.high.d[a], 0 - 1, 0)
    let mag = sy_op(m, O_VFMAX(), VC_2D(), lo, hi, 0)
    let c = lp_got(g, m.ins.c[test])
    lp_is(g, test, emit(m, O_VFMA(), T_V(), mag, mag, c, 0, VC_2D()))
    s.values.n = from
    s.low.n = from
    s.high.n = from
}

// A no-match result can share a block with the edge that skips the
// whole search (an empty table, for example). Preserve the bounds on
// the incoming edges that visited the search. Clear them on all others.
fn rb_merge(mut m: Ir, g: Cfg, p: RecordScan, last: int, b: int, x: int, zero: int) -> int {
    if dominates(g, p.pre, b) { return x }
    let j = m.blk.last[b]
    if m.ins.op[j] != O_JMP() || m.ins.b[j] != last || n_preds(g, b) != 2 { return zero }
    let a = pred_at(g, b, 0)
    let c = pred_at(g, b, 1)
    if dominates(g, p.pre, a) == dominates(g, p.pre, c) { return zero }
    let v = lp_phi(m, b, T_I64())
    lp_phi_add(m, v, a, if dominates(g, p.pre, a) { x } else { zero })
    lp_phi_add(m, v, c, if dominates(g, p.pre, c) { x } else { zero })
    return v
}

// An iteration can bypass the search. Discard its hint in that case.
// The next visit always recomputes a mask before using it.
fn rb_carry(mut m: Ir, g: Cfg, p: RecordScan, last: int, x: int, zero: int) -> int {
    if dominates(g, p.pre, last) { return x }
    let v = lp_phi(m, last, T_I64())
    for i in irange(0, n_preds(g, last)) {
        let from = pred_at(g, last, i)
        lp_phi_add(m, v, from, rb_merge(m, g, p, last, from, x, zero))
    }
    return v
}

fn rb_ready(mut m: Ir, g: Cfg, d: RecordTable, p: RecordScan, s: FilterBounds, init: int, bits: int, zero: int) -> int {
    let fresh = m.cur
    let ready = lp_block_before(m, p.head)
    ir_jmp(m, ready)
    m.cur = p.pre
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), s.tick, s.expiry), ready, init)
    let mask = hc_phi(m, ready, T_I64(), p.pre, s.held)
    let until = hc_phi(m, ready, T_I64(), p.pre, s.expiry)
    lp_phi_add(m, mask, fresh, bits)
    lp_phi_add(m, until, fresh, s.until)
    let last = g.w.t.latch.d[d.r]
    lp_phi_add(m, s.held, last, rb_carry(m, g, p, last, mask, zero))
    lp_phi_add(m, s.expiry, last, rb_carry(m, g, p, last, until, zero))
    m.cur = ready
    return mask
}
