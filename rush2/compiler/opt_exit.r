// Independent bounded loops stopped by a floating comparison.
//
//   for i in from..end { while n < limit && test(state) { update ; n += 1 } ; use(n) }
//
// Run a group of outer iterations together. Each lane keeps its own count
// and is permanently disabled on the first failed comparison. Only pure
// floating operations may run in a disabled lane. Replay the integer part
// of the outer loop in order, then leave at least one original iteration.

struct ExitCount {
    r: int, h: int, test: int, step: int, last: int,
    i: int, n: int, limit: int, cond: int, take: bool, result: int
}

// An incoming count may also supply the sign word of a widened sum.
// It is always zero in the vector prefix, including on the limit edge.
fn ec_sign(m: Ir, v: int, n: int) -> bool {
    if lp_const_is(m, v, 0) { return true }
    return v >= 0 && m.ins.op[v] == O_SAR() && m.ins.a[v] == n && lp_const_is(m, m.ins.b[v], 63)
}

fn ec_edge(m: Ir, last: int, b: int, n: int) -> bool {
    if b == last { return true }
    if m.ins.op[m.blk.last[b]] != O_JMP() || succ_at(m, b, 0) != last { return false }
    mut v = m.blk.first[b]
    while v != m.blk.last[b] {
        if !ec_sign(m, v, n) { return false }
        v = m.ins.nx[v]
    }
    return true
}

// Both counters advance by one. The inner loop can exit at the test
// (current n) or after the last update (n + 1, equal to limit).
fn ec_shape(m: Ir, g: Cfg, mut p: ExitCount) -> bool {
    let r = p.r
    if g.w.t.pre.d[r] < 0 || p.last < 0 || lp_latch_cond(m, g, r) != C_LT() { return false }
    if (m.blk.facts[p.h] & (LF_COUNTS() + LF_DONE())) != 0 || !lp_one_exit(g, m, r) { return false }
    let h = m.blk.last[p.h]
    if m.ins.op[h] != O_JMP() { return false }
    p.test = m.ins.b[h]
    let inner = g.w.t.of.d[p.test]
    if inner <= r || g.w.t.up.d[inner] != r || g.w.t.count.d[inner] != 2 || g.w.t.head.d[inner] != p.test { return false }
    p.step = g.w.t.latch.d[inner]
    if p.step < 0 || p.step == p.test || p.step == p.last || p.test == p.last { return false }
    if n_preds(g, p.test) != 2 || n_preds(g, p.step) != 1 { return false }
    let t = m.blk.last[p.test]
    let b = m.blk.last[p.step]
    if m.ins.op[t] != O_BR() || m.ins.op[b] != O_BR() || m.ins.b[b] != p.test { return false }
    p.cond = m.ins.a[t]
    p.take = m.ins.b[t] == p.step
    if (!p.take && m.ins.c[t] != p.step) || m.ins.op[p.cond] != O_FCMP() || (m.ins.k[p.cond] >> 8) != T_F64() { return false }
    if m.ins.blk[p.cond] != p.test || (m.ins.k[p.cond] & 255) > C_GE() { return false }
    let early = if p.take { m.ins.c[t] } else { m.ins.b[t] }
    let full = m.ins.c[b]
    if early == full && early != p.last { return false }
    let from = if early == p.last { p.test } else { early }
    let to = if full == p.last { p.step } else { full }
    let blocks = 4 + (if early == p.last { 0 } else { 1 }) + (if full == p.last { 0 } else { 1 })
    if blocks != g.w.t.count.d[r] || n_preds(g, p.last) != 2 { return false }
    let c = m.ins.a[b]
    if m.ins.op[c] != O_ICMP() || m.ins.k[c] != C_LT() + (T_I64() << 8) { return false }
    let inc = m.ins.a[c]
    p.limit = m.ins.b[c]
    if m.ins.blk[c] != p.step || m.ins.blk[inc] != p.step { return false }
    if lp_varies(g, m, r, p.limit) || m.ins.op[inc] != O_ADD() || !lp_const_is(m, m.ins.b[inc], 1) { return false }
    p.n = m.ins.a[inc]
    if !lp_is_phi(m, p.n) || m.ins.blk[p.n] != p.test || !lp_const_is(m, lp_phi_of(m, p.n, p.h), 0) || lp_phi_of(m, p.n, p.step) != inc { return false }
    let next = lp_latch_left(m, g, r)
    if m.ins.op[next] != O_ADD() || !lp_const_is(m, m.ins.b[next], 1) { return false }
    p.i = m.ins.a[next]
    if !lp_is_phi(m, p.i) || m.ins.blk[p.i] != p.h || lp_phi_of(m, p.i, p.last) != next { return false }
    if !ec_edge(m, p.last, early, p.n) || !ec_edge(m, p.last, full, inc) { return false }
    mut v = m.blk.first[p.last]
    while lp_is_phi(m, v) {
        let x = lp_phi_of(m, v, from)
        let y = lp_phi_of(m, v, to)
        if x == p.n && (y == inc || y == p.limit) {
            if p.result >= 0 { return false }
            p.result = v
        } else if !ec_sign(m, x, p.n) || (!ec_sign(m, y, inc) && !ec_sign(m, y, p.limit)) { return false }
        v = m.ins.nx[v]
    }
    return p.result >= 0
}

// The only integer that enters a lane is the outer index. Conversely,
// the only lane result read in the scalar part is the trip count.
fn ec_pure(m: Ir, g: Cfg, p: ExitCount, mut state: Ints) -> bool {
    mut ops = 0
    mut scalar = 0
    mut indices = 0
    let inc = lp_phi_of(m, p.n, p.step)
    for k in irange(0, 4) {
        let b = if k == 0 { p.h } else if k == 1 { p.test } else if k == 2 { p.step } else { p.last }
        mut v = m.blk.first[b]
        while v != m.blk.last[b] {
            let op = m.ins.op[v]
            if op == O_PHI() {
                if b == p.step { return false }
                if b == p.h {
                    if m.ins.ty[v] != T_I64() { return false }
                    let src = lp_phi_of(m, v, p.last)
                    if src < 0 || m.ins.blk[src] != p.last { return false }
                    ints_push(state, v)
                } else if b == p.test && v != p.n {
                    if m.ins.ty[v] != T_F64() { return false }
                } else if b == p.last && m.ins.ty[v] != T_I64() { return false }
            } else if v == inc || v == m.ins.a[m.blk.last[p.step]] || v == p.cond {
                // The two branches and the counter were checked by ec_shape.
            } else if op == O_SITOF() {
                if b != p.h || m.ins.a[v] != p.i || m.ins.ty[v] != T_F64() { return false }
                indices += 1
            } else if m.ins.ty[v] == T_F64() {
                if b == p.last || op < O_FADD() || op > O_FNMA() { return false }
                ops += 1
            } else {
                if b != p.h && b != p.last { return false }
                if !(op >= O_ADD() && op <= O_SAR() || op == O_ICMP() || op == O_ZEXT() || lp_is_checked(op)) { return false }
                for j in irange(0, n_uses(m, v)) {
                    let x = use_at(m, v, j)
                    if lp_varies(g, m, p.r, x) && m.ins.blk[x] != p.h && m.ins.blk[x] != p.last { return false }
                }
                scalar += 1
            }
            v = m.ins.nx[v]
        }
    }
    return indices == 1 && state.n <= 4 && ops <= 20 && scalar <= 14
}

// A value from outside the loop is shared by all lanes.
fn ec_arg(mut m: Ir, mut g: Cfg, init: int, v: int) -> int {
    if !lp_known(g, v) {
        let cur = m.cur
        m.cur = init
        lp_is(g, v, sy_op(m, O_VSPLAT(), VC_2D(), v, 0 - 1, 0))
        m.cur = cur
    }
    return lp_got(g, v)
}

fn ec_real(mut m: Ir, mut g: Cfg, init: int, v: int) -> int {
    let code = m.ins.op[v]
    let a = ec_arg(m, g, init, m.ins.a[v])
    let n = n_uses(m, v)
    let b = if n > 1 { ec_arg(m, g, init, m.ins.b[v]) } else { 0 - 1 }
    if n < 3 { return sy_op(m, vc_flt_code(code), VC_2D(), a, b, 0) }
    mut c = ec_arg(m, g, init, m.ins.c[v])
    if code == O_FMS() { c = sy_op(m, O_VFNEG(), VC_2D(), c, 0 - 1, 0) }
    return emit(m, if code == O_FNMA() { O_VFNMA() } else { O_VFMA() }, T_V(), a, b, c, 0, VC_2D())
}

// Invert the mask, not the floating predicate: !(a > b) differs from
// a <= b for unordered inputs.
fn ec_test(mut m: Ir, mut g: Cfg, init: int, cond: int, take: bool) -> int {
    let c = m.ins.k[cond] & 255
    let flip = c == C_LT() || c == C_LE()
    let x = ec_arg(m, g, init, m.ins.a[cond])
    let y = ec_arg(m, g, init, m.ins.b[cond])
    let code = if c <= C_NE() { O_VFCMEQ() } else if c == C_GT() || c == C_LT() { O_VFCMGT() } else { O_VFCMGE() }
    let mask = sy_op(m, code, VC_2D(), if flip { y } else { x }, if flip { x } else { y }, 0)
    if take == (c == C_NE()) { return sy_op(m, O_VNOT(), VC_16B(), mask, 0 - 1, 0) }
    return mask
}

fn ec_pair(mut m: Ir, mut g: Cfg, p: ExitCount, init: int, head: int, body: int, index: int, mut totals: Ints) -> int {
    lp_copies(g, m)
    m.cur = init
    let ones = sy_same(m, VC_2D(), 0 - 1)
    let zero = sy_same(m, VC_2D(), 0)
    m.cur = head
    for k in irange(0, 3) {
        let b = if k == 0 { p.h } else if k == 1 { p.test } else { p.step }
        if k == 1 { m.cur = body }
        mut v = m.blk.first[b]
        while v != m.blk.last[b] {
            if m.ins.ty[v] == T_F64() {
                m.pos = m.ins.pos[v]
                if lp_is_phi(m, v) {
                    let x = ec_arg(m, g, init, lp_phi_of(m, v, p.h))
                    lp_is(g, v, hc_phi(m, body, T_V(), head, x))
                } else if m.ins.op[v] == O_SITOF() {
                    lp_is(g, v, sy_op(m, O_VSITOF(), VC_2D(), index, 0 - 1, 0))
                } else { lp_is(g, v, ec_real(m, g, init, v)) }
            }
            v = m.ins.nx[v]
        }
    }
    mut v = m.blk.first[p.test]
    while lp_is_phi(m, v) {
        if v != p.n { lp_phi_add(m, lp_got(g, v), body, ec_arg(m, g, init, lp_phi_of(m, v, p.step))) }
        v = m.ins.nx[v]
    }
    let live = hc_phi(m, body, T_V(), head, ones)
    let old = hc_phi(m, body, T_V(), head, zero)
    let keep = sy_op(m, O_VAND(), VC_16B(), live, ec_test(m, g, init, p.cond, p.take), 0)
    let count = sy_op(m, O_VSUB(), VC_2D(), old, keep, 0)
    lp_phi_add(m, live, body, keep)
    lp_phi_add(m, old, body, count)
    ints_push(totals, count)
    return keep
}

// Original scalar steps in lane order, including all overflow checks.
// At most limit increments of a signed counter, so its sign is zero.
fn ec_finish(mut m: Ir, mut g: Cfg, p: ExitCount, state: Ints, mut values: Ints, count: int, zero: int) {
    lp_copies(g, m)
    for k in irange(0, state.n) { lp_is(g, state.d[k], values.d[k]) }
    for k in irange(0, 2) {
        let b = if k == 0 { p.h } else { p.last }
        mut v = m.blk.first[b]
        while v != m.blk.last[b] {
            if lp_is_phi(m, v) {
                if b == p.last { lp_is(g, v, if v == p.result { count } else { zero }) }
            } else if m.ins.ty[v] != T_F64() {
                let x = lp_twin(m, v)
                lp_map_uses(m, g, x)
                ins_link_last(m, x, m.cur)
                lp_is(g, v, x)
            }
            v = m.ins.nx[v]
        }
    }
    for k in irange(0, state.n) { values.d[k] = lp_got(g, lp_phi_of(m, state.d[k], p.last)) }
}

fn ec_loop(mut m: Ir, mut g: Cfg, r: int) {
    if g.w.t.count.d[r] < 4 || g.w.t.count.d[r] > 6 { return }
    mut p = ExitCount { r: r, h: g.w.t.head.d[r], test: 0, step: 0, last: g.w.t.latch.d[r], i: 0, n: 0, limit: 0, cond: 0, take: true, result: 0 - 1 }
    if !ec_shape(m, g, p) { return }
    mut state = ints_new(4)
    if !ec_pure(m, g, p, state) { return }
    mut norm = NormLoop { x: 0 - 1, y: 0 - 1, norm: 0 - 1, lanes: ints_new(24) }
    let bounded = nm_find(m, g, p, norm)
    let pre = g.w.t.pre.d[r]
    let first = lp_phi_of(m, p.i, pre)
    let end = lp_latch_right(m, g, r)
    let pairs = 4     // a power of two for the mask reduction
    let ty = T_I64()
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[p.cond]
    let zero = lp_int(m, g, ty, 0)
    let stride = lp_int(m, g, ty, 2 * pairs)
    // The signed comparison excludes an empty or descending range.
    // Its unsigned difference then works even across the sign bit.
    let up = lp_both(m, g, lp_cmp(m, g, C_GT(), end, first), lp_cmp(m, g, C_GT(), p.limit, zero))
    let ok = lp_both(m, g, up, lp_cmp(m, g, C_UGT(), lp_sub(m, g, end, first), stride))
    if lp_const_is(m, ok, 0) { return }
    let init = lp_block_before(m, p.h)
    let head = lp_block_before(m, p.h)
    let body = lp_block_before(m, p.h)
    let last = lp_block_before(m, p.h)
    let rest = lp_block_before(m, p.h)
    m.blk.facts[p.h] = bor(m.blk.facts[p.h], LF_DONE())
    m.blk.facts[head] = LF_DONE()
    m.blk.facts[body] = LF_DONE()
    mut phis = ints_new(state.n)
    mut values = ints_new(state.n)
    mut at = 0 - 1
    for k in irange(0, state.n) {
        let v = state.d[k]
        let x = hc_phi(m, head, ty, init, lp_phi_of(m, v, pre))
        if v == p.i { at = x }
        ints_push(phis, x)
        ints_push(values, x)
    }
    m.cur = init
    let tick = hc_phi(m, body, ty, head, zero)
    mut totals = ints_new(pairs)
    mut masks = ints_new(pairs)
    for j in irange(0, pairs) {
        m.cur = init
        let a = sy_op(m, O_VSPLAT(), VC_2D(), ir_const(m, ty, j * 2), 0 - 1, 0)
        let offsets = sy_op(m, O_VINS(), VC_2D(), a, ir_const(m, ty, j * 2 + 1), 1)
        m.cur = head
        let index = sy_op(m, O_VADD(), VC_2D(), sy_op(m, O_VSPLAT(), VC_2D(), at, 0 - 1, 0), offsets, 0)
        let live = ec_pair(m, g, p, init, head, body, index, totals)
        ints_push(masks, live)
        if bounded { nm_save(m, g, p, norm, live) }
    }
    m.cur = init
    ir_jmp(m, head)
    m.cur = head
    ir_jmp(m, body)
    m.cur = body
    mut width = pairs
    while width > 1 {
        width = width / 2
        for j in irange(0, width) { masks.d[j] = sy_op(m, O_VOR(), VC_16B(), masks.d[j], masks.d[j + width], 0) }
    }
    let any = emit(m, O_VUMAXV(), T_I32(), masks.d[0], 0 - 1, 0 - 1, 0, VC_4S())
    let next = ir_bin(m, O_ADD(), ty, tick, ir_const(m, ty, 1))
    lp_phi_add(m, tick, body, next)
    let active = ir_cmp(m, C_NE(), T_I32(), any, ir_const(m, T_I32(), 0))
    if bounded { nm_probe(m, g, norm, p, last, next, active, totals) }
    else {
        let more = ir_cmp(m, C_LT(), ty, next, p.limit)
        ir_br(m, ir_bin(m, O_AND(), T_I32(), more, active), body, last)
    }
    m.cur = last
    for j in irange(0, 2 * pairs) {
        let x = emit(m, O_VEXT(), ty, totals.d[j / 2], 0 - 1, 0 - 1, j & 1, VC_2D())
        ec_finish(m, g, p, state, values, x, zero)
    }
    for k in irange(0, state.n) {
        let v = state.d[k]
        let x = values.d[k]
        lp_phi_add(m, phis.d[k], last, x)
        if v == p.i { at = x }
        let y = hc_phi(m, rest, ty, pre, lp_phi_of(m, v, pre))
        lp_phi_add(m, y, last, x)
        lp_phi_set(m, v, pre, y)
    }
    ir_br(m, ir_cmp(m, C_UGT(), ty, ir_bin(m, O_SUB(), ty, end, at), stride), head, rest)
    lp_rename_pred(m, p.h, pre, rest)
    m.cur = rest
    ir_jmp(m, p.h)
    lp_branch(m, pre, ok, init, rest)
    lp_did(g, LD_VECTOR())
}
