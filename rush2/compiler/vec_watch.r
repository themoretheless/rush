// Exact totals whose terms multiply numbers of 64 bits. No vector does that, and a test for every product takes more than the product. Eight
// rounds make a turn in plain registers; what is loaded is only gathered with `or`. When the gathered bits are all below bit k, every number was
// in the safe range for k bits, and then neither a step of a term nor the sum of the rounds since the last look can have left 64 bits (ws_far). Otherwise
// nothing of it counts and the loop itself does these rounds again: it finds the first step that fails, or a total beyond 64 bits.
//
// x86-64 uses unsigned low words of two lanes. With contiguous loads
// on ARM, narrow four signed values at a time with saturation. Both
// saturated endpoints have magnitude >= 2^30, including 0x80000000
// after abs, so an unsigned test on magnitudes catches every saturation.
// The low and high halves feed separate widening multiplies.
//
// It uses the frame of the vector loops with vectors of one round. g.w.x.alt: k, the number of registers for the gathered bits, then rows
// (what is added, 1 or -1, place in acc); rows with 0 are values that do not change in the loop and have to be small as well.

fn WS_TURN() -> int { return 8 }
fn WS_ROW() -> int { return 3 }
fn WS_PACK() -> int { return 3 }      // now.twin: four signed words
fn WS_TOP() -> int { return 1 << 61 }

// The greatest size of v when everything that is watched is below 2^k; -1 = v cannot be done this way
fn ws_far(m: Ir, mut g: Cfg, v: int, k: int, deep: int) -> int {
    if lp_is_const(m, v) { return if m.ins.x[v] == LP_MIN() { 0 - 1 } else if m.ins.x[v] < 0 { 0 - m.ins.x[v] } else { m.ins.x[v] } }
    if !ve_inside(g, v) { return if m.ins.ty[v] == T_I64() { 1 << k } else { 0 - 1 } }
    let op = m.ins.op[v]
    if deep > 8 { return 0 - 1 }
    if op == O_LOAD() {
        let fmt = lp_mem_fmt(m, v)
        if fmt == M_I64() { return 1 << k }
        if fmt > M_I64() { return 0 - 1 }
        if fmt == M_U8() || fmt == M_I8() { return 1 << 8 }
        if fmt == M_U16() || fmt == M_I16() { return 1 << 16 }
        return 1 << 32
    }
    if op >= O_SEXT8() && op <= O_ZEXT() { return if m.ins.op[m.ins.a[v]] == O_LOAD() { ws_far(m, g, m.ins.a[v], k, deep + 1) } else { 0 - 1 } }
    let sum = op == O_ADD() || op == O_SUB() || op == O_SADDT() || op == O_SSUBT()
    if m.ins.ty[v] != T_I64() || (!sum && op != O_MUL() && op != O_SMULT()) { return 0 - 1 }
    let a = ws_far(m, g, m.ins.a[v], k, deep + 1)
    let b = ws_far(m, g, m.ins.b[v], k, deep + 1)
    if a < 0 || b < 0 { return 0 - 1 }
    if sum { return if a + b > WS_TOP() { 0 - 1 } else { a + b } }
    if a > 0 { if b > WS_TOP() / a { return 0 - 1 } }
    return a * b
}

// A phi is where the round begins: its values are those of the round before, and following them would never end
fn ws_products(m: Ir, g: Cfg, v: int) -> int {
    if !ve_inside(g, v) || n_uses(m, v) != 2 || m.ins.op[v] == O_LOAD() || m.ins.op[v] == O_PHI() { return 0 }
    return b2i(m.ins.op[v] == O_SMULT() || m.ins.op[v] == O_MUL()) + ws_products(m, g, use_at(m, v, 0)) + ws_products(m, g, use_at(m, v, 1))
}

// Will v fit one source word when everything watched is below 2^k?
fn ws_low(m: Ir, mut g: Cfg, v: int, k: int) -> bool {
    let bits = if ve_wide_products(m) { 32 } else { 31 }
    if lp_is_const(m, v) {
        let low = if bits == 32 { 0 } else { 0 - (1 << 31) }
        return m.ins.x[v] >= low && m.ins.x[v] < (1 << bits)
    }
    if m.ins.ty[v] != T_I64() || k > bits { return false }
    if !ve_inside(g, v) { return true }
    let op = m.ins.op[v]
    if op == O_LOAD() { return lp_mem_fmt(m, v) == M_I64() }
    let diff = bits == 31 && (op == O_SUB() || op == O_SSUBT())
    if !diff && op != O_ADD() && op != O_SADDT() && op != O_MUL() && op != O_SMULT() { return false }
    let far = ws_far(m, g, v, k, 0)
    return far > 0 && far < (1 << bits) && ws_low(m, g, m.ins.a[v], k) && ws_low(m, g, m.ins.b[v], k)
}

// Can v be made in vectors of two rounds?
fn ws_twin(m: Ir, mut g: Cfg, v: int, k: int) -> bool {
    if !ve_inside(g, v) { return m.ins.ty[v] == T_I64() }
    let op = m.ins.op[v]
    if op == O_LOAD() { return lp_mem_fmt(m, v) == M_I64() }
    let times = op == O_MUL() || op == O_SMULT()
    if !times && op != O_ADD() && op != O_SADDT() && op != O_SUB() && op != O_SSUBT() { return false }
    if times { if !ws_low(m, g, m.ins.a[v], k) || !ws_low(m, g, m.ins.b[v], k) { return false } }
    return ws_twin(m, g, m.ins.a[v], k) && ws_twin(m, g, m.ins.b[v], k)
}

// The parts of a sum, each with a register of its own
fn ws_terms(m: Ir, mut g: Cfg, v: int, sign: int) {
    let op = m.ins.op[v]
    if ve_inside(g, v) {
        if op == O_ADD() || op == O_SADDT() || op == O_SUB() || op == O_SSUBT() {
            ws_terms(m, g, m.ins.a[v], sign)
            ws_terms(m, g, m.ins.b[v], if op == O_ADD() || op == O_SADDT() { sign } else { 0 - sign })
            return
        }
    }
    ints_push(g.w.x.alt, v)
    ints_push(g.w.x.alt, sign)
    ints_push(g.w.x.alt, 0)
}
// Values from outside of the loop in v
fn ws_steady(m: Ir, mut g: Cfg, v: int) {
    if lp_is_const(m, v) { return }
    if !ve_inside(g, v) {
        ints_push(g.w.x.alt, v)
        ints_push(g.w.x.alt, 0)
        ints_push(g.w.x.alt, 0)
        return
    }
    if m.ins.op[v] == O_LOAD() { return }
    for i in irange(0, n_uses(m, v)) { ws_steady(m, g, use_at(m, v, i)) }
}

fn ws_holds(m: Ir, g: Cfg, x: int, v: int) -> bool {
    if x == v { return true }
    if !ve_inside(g, x) || m.ins.op[x] == O_LOAD() || lp_is_phi(m, x) { return false }
    for i in irange(0, n_uses(m, x)) { if ws_holds(m, g, use_at(m, x, i), v) { return true } }
    return false
}

// Narrowing can set the saturation flag. Leave code which can
// observe the flag on the original path.
fn ws_qc_free(m: Ir, g: Cfg) -> bool {
    for q in irange(0, g.order.n) {
        mut v = m.blk.first[g.order.d[q]]
        while v >= 0 {
            if m.ins.op[v] == O_QCGET() || m.ins.op[v] == O_CHKQC() { return false }
            v = m.ins.nx[v]
        }
    }
    return true
}

// Is this loop one exact total of such terms and nothing else?
fn ws_plan(mut m: Ir, mut g: Cfg, r: int) -> bool {
    if g.w.t.pre.d[r] < 0 || g.w.t.latch.d[r] < 0 || g.w.t.count.d[r] != 1 { return false }
    if lp_latch_cond(m, g, r) < 0 || !lp_ends(m, g, r) || lp_size(g, m, r) > 60 { return false }
    g.w.x.now.r = r
    g.w.x.now.sticky = false
    g.w.x.now.keep = false
    g.w.x.now.most = 16
    g.w.x.now.why = 0
    g.w.x.now.weave = 0
    g.w.x.now.apart = 128
    g.w.x.now.rounds = 1
    g.w.x.now.last = LV_LOOP()
    g.w.x.tick += 1
    g.w.x.red.n = 0
    g.w.x.bad.n = 0
    g.w.x.ring.n = 0
    g.w.x.near.n = 0
    g.w.x.ranges.fits.n = 0
    lp_close(m, g, r)
    lp_sync(g, m)
    ve_room(g, m)
    if !ve_list(m, g, r) { return false }
    ve_guards(m, g, r)
    ve_kinds(m, g)
    vp_find(m, g, r)
    if g.w.x.red.n != 2 * RD_ROW() || !vp_any(g) || !ve_phis(m, g, r) || g.w.x.red.n != 2 * RD_ROW() { return false }
    let x = g.w.x.red.d[RD_MASKED()]
    if ws_products(m, g, x) == 0 { return false }
    // As many bits as leave room for a thousand rounds
    mut k = 40
    mut far = 0 - 1
    while k >= 20 {
        far = ws_far(m, g, x, k, 0)
        if far > 0 && far <= WS_TOP() >> 10 { break }
        k -= 1
    }
    if k < 20 { return false }
    g.w.x.now.limit = min2(WS_TOP() / far, 1 << 16)
    g.w.x.alt.n = 0
    ints_push(g.w.x.alt, k)
    ints_push(g.w.x.alt, 0)
    ws_terms(m, g, x, 1)
    if g.w.x.alt.n > 2 + 4 * WS_ROW() { return false }
    ws_steady(m, g, x)
    // The checks of all other steps would be lost
    for q in irange(0, g.w.x.list.n) {
        let v = g.w.x.list.d[q]
        if lp_is_checked(m.ins.op[v]) { if !ws_holds(m, g, x, v) { if ve_risky(m, g, v) { return false } } }
    }
    // Memory is only read, at places that go on by the same step in every round, and every index is known to be right up to some round
    g.w.x.mem.n = 0
    g.w.x.grp.n = 0
    g.w.x.lim.n = 0
    for i in irange(0, g.w.x.list.n) {
        let v = g.w.x.list.d[i]
        let op = m.ins.op[v]
        if op == O_LOAD() { if !ve_access(m, g, r, v) { return false } }
        else if op == O_CHKIDX() {
            if !ve_limited(m, g, r, v) { return false }
            ints_push(g.w.x.lim, v)
        } else if op == O_STORE() || op == O_CHK() || (lp_effect(m, v) & (EF_WRITES() + EF_BARRIER())) != 0 { return false }
    }
    mut i = 0
    while i < g.w.x.grp.n {
        g.w.x.grp.d[i + GR_BASE()] = 0 - 1
        i += GR_ROW()
    }
    ve_outs(m, g, r)
    g.w.x.now.twin = 0
    if ws_twin(m, g, x, k) {
        g.w.x.now.twin = 2
        for q in irange(0, g.w.x.list.n) {
            let v = g.w.x.list.d[q]
            if m.ins.op[v] == O_LOAD() { if ws_step(g, v) != 8 { g.w.x.now.twin = 1 } }
        }
        if !ve_wide_products(m) {
            g.w.x.now.twin = if g.w.x.now.twin == 2 && k <= 30 && ws_qc_free(m, g) { WS_PACK() } else { 0 }
        }
    }
    return true
}
fn ws_step(g: Cfg, v: int) -> int { return g.w.x.grp.d[g.w.x.mem.d[g.w.x.row.d[v] + MM_GROUP()] + GR_STEP()] }

// Up to four independent accumulators per term to avoid serial dependency chains
fn ws_sets(m: Ir, g: Cfg, i: int) -> int {
    return if g.w.x.now.twin == 0 { min2(g.w.x.now.copies, 4) } else { ws_vectors(g) }
}
// The same for vectors of two rounds. Neighbours in memory become vectors of 256 bits, then two of these overlap
fn ws_vectors(g: Cfg) -> int {
    let few = g.w.x.alt.n <= 2 + 2 * WS_ROW()
    return min2(max2(g.w.x.now.copies / 2, 1), if g.w.x.now.twin >= 2 && few { 4 } else { 2 })
}

fn ws_register(mut m: Ir, mut g: Cfg, first: int) {
    mut p = first
    if g.w.x.now.head != g.w.x.now.enter {
        p = lp_phi(m, g.w.x.now.head, m.ins.ty[first])
        lp_phi_add(m, p, g.w.x.now.enter, first)
    }
    ints_push(g.w.x.acc, p)
    ints_push(g.w.x.acc, p)
}

fn ws_open(mut m: Ir, mut g: Cfg) {
    // In front of the loop: where the registers begin
    lp_at_end(g, m, g.w.x.now.enter)
    mut zero = lp_int(m, g, T_I64(), 0)
    g.w.x.acc.n = 0
    // What does not change in the loop is looked at with the rest
    let pack = g.w.x.now.twin == WS_PACK()
    mut seen = zero
    mut i = 2
    while i < g.w.x.alt.n {
        if g.w.x.alt.d[i + 1] == 0 {
            let item = g.w.x.alt.d[i]
            let watch = if pack { lp_un(m, g, O_ABS(), T_I64(), item) } else { item }
            seen = if seen == zero { watch } else { lp_bin(m, g, O_OR(), T_I64(), seen, watch) }
        }
        i += WS_ROW()
    }
    if g.w.x.now.twin != 0 {
        let none = vc_same(m, g, 0, 64)
        if pack && seen != zero {
            let fits = lp_cmp(m, g, C_ULT(), seen, lp_int(m, g, T_I64(), 1 << g.w.x.alt.d[0]))
            seen = lp_select(m, g, fits, zero, lp_int(m, g, T_I64(), 0 - 1))
        }
        seen = if seen == zero { none } else { vc_op1(m, g, O_VSPLAT(), VC_2D(), seen) }
        zero = none
    }
    lp_at_end(g, m, g.w.x.now.block)
    g.w.x.alt.d[1] = if g.w.x.now.twin != 0 { ws_vectors(g) } else { min2(g.w.x.now.copies, 2) }
    if pack { g.w.x.alt.d[1] = g.w.x.alt.d[1] / 2 }
    for j in irange(0, g.w.x.alt.d[1]) { ws_register(m, g, if j == 0 { seen } else { zero }) }
    i = 2
    while i < g.w.x.alt.n {
        if g.w.x.alt.d[i + 1] != 0 {
            g.w.x.alt.d[i + 2] = g.w.x.acc.n
            for q in irange(0, ws_sets(m, g, i)) { ws_register(m, g, zero) }
        }
        i += WS_ROW()
    }
}

// v in the round of this copy; g.w.s: pairs (value, what stands for it), g.w.z: the loads that are watched
fn ws_make(mut m: Ir, mut g: Cfg, v: int) -> int {
    if !ve_inside(g, v) { return v }
    mut i = 0
    while i < g.w.s.n {
        if g.w.s.d[i] == v { return g.w.s.d[i + 1] }
        i += 2
    }
    let op = m.ins.op[v]
    m.pos = m.ins.pos[v]
    mut x = 0
    if op == O_LOAD() {
        let row = g.w.x.row.d[v]
        let p = vc_pointer(m, g, g.w.x.mem.d[row + MM_GROUP()])
        x = lp_put(m, g, ins_free(m, O_LOAD(), m.ins.ty[v], p, 0 - 1, 0 - 1, vc_place(g, row, 0), m.ins.k[v] & (0 - 241)))
        if lp_mem_fmt(m, v) == M_I64() { ints_push(g.w.z, x) }
    } else if op >= O_SEXT8() && op <= O_ZEXT() {
        x = lp_un(m, g, op, T_I64(), ws_make(m, g, m.ins.a[v]))
    } else {
        let a = ws_make(m, g, m.ins.a[v])
        let b = ws_make(m, g, m.ins.b[v])
        x = lp_bin(m, g, if lp_is_checked(op) { lp_plain_op(op) } else { op }, T_I64(), a, b)
    }
    ints_push(g.w.s, v)
    ints_push(g.w.s, x)
    return x
}

// The same for two rounds, or four packed signed words.
fn ws_both(mut m: Ir, mut g: Cfg, v: int) -> int {
    let pack = g.w.x.now.twin == WS_PACK()
    if lp_is_const(m, v) { return vc_same(m, g, m.ins.x[v], if pack { 32 } else { 64 }) }
    if !ve_inside(g, v) {
        let y = vc_splat(m, g, v, 64)
        return if pack { vc_op2(m, g, O_VUZP1(), VC_4S(), y, y) } else { y }
    }
    mut i = 0
    while i < g.w.s.n {
        if g.w.s.d[i] == v { return g.w.s.d[i + 1] }
        i += 2
    }
    let op = m.ins.op[v]
    m.pos = m.ins.pos[v]
    mut x = 0
    if op == O_LOAD() {
        let row = g.w.x.row.d[v]
        let at = g.w.x.mem.d[row + MM_GROUP()]
        let step = g.w.x.grp.d[at + GR_STEP()]
        if pack {
            let first = vc_get(m, g, v, at, vc_place(g, row, 0))
            let second = vc_get(m, g, v, at, vc_place(g, row, 1))
            x = vc_op2(m, g, O_VSQXTN(), VC_4S(), first, second)
        } else if step == 8 { x = vc_get(m, g, v, at, vc_place(g, row, 0)) }
        else {
            let first = ws_number(m, g, v, g.w.x.mem.d[row + MM_OFF()] + step * g.w.x.now.copy)
            let second = ws_number(m, g, v, g.w.x.mem.d[row + MM_OFF()] + step * (g.w.x.now.copy + 1))
            x = vc_op(m, g, O_VINS(), VC_2D(), vc_op1(m, g, O_VSPLAT(), VC_2D(), first), second, 0 - 1, 1)
        }
        ints_push(g.w.z, x)
    } else {
        let a = ws_both(m, g, m.ins.a[v])
        let b = ws_both(m, g, m.ins.b[v])
        let times = if pack { O_VMUL() } else { O_VMULW() }
        let how = if op == O_MUL() || op == O_SMULT() { times } else if op == O_ADD() || op == O_SADDT() { O_VADD() } else { O_VSUB() }
        x = vc_op2(m, g, how, if pack { VC_4S() } else { VC_2D() }, a, b)
    }
    ints_push(g.w.s, v)
    ints_push(g.w.s, x)
    return x
}
// One of them, loaded into a register for vectors
fn ws_number(mut m: Ir, mut g: Cfg, v: int, off: int) -> int {
    let p = vc_pointer(m, g, g.w.x.mem.d[g.w.x.row.d[v] + MM_GROUP()])
    return lp_put(m, g, ins_free(m, O_LOAD(), T_F64(), p, 0 - 1, 0 - 1, off, (m.ins.k[v] & (0 - 256)) + M_F64()))
}

fn ws_pair_terms(mut m: Ir, mut g: Cfg, i: int, turn: int, op: int) {
    let v = g.w.x.alt.d[i]
    let product = ve_inside(g, v) && (m.ins.op[v] == O_SMULT() || m.ins.op[v] == O_MUL())
    mut x = 0
    mut y = 0
    if product {
        x = ws_both(m, g, m.ins.a[v])
        y = ws_both(m, g, m.ins.b[v])
    } else if ve_inside(g, v) { x = ws_both(m, g, v) }
    else { x = vc_splat(m, g, v, 64) }
    for k in irange(0, 2) {
        mut term = x
        if product { term = vc_op(m, g, O_VSMULL(), VC_4S(), x, y, 0 - 1, k) }
        else if ve_inside(g, v) { term = vc_op(m, g, O_VSXTL(), VC_4S(), x, 0 - 1, 0 - 1, k) }
        let at = g.w.x.alt.d[i + 2] + 2 * (turn + k)
        g.w.x.acc.d[at] = vc_op2(m, g, op, VC_2D(), g.w.x.acc.d[at], term)
    }
}

fn ws_twins(mut m: Ir, mut g: Cfg) {
    if (g.w.x.now.copy & 1) != 0 { return }
    g.w.s.n = 0
    g.w.z.n = 0
    let turn = g.w.x.now.copy / 2 % ws_vectors(g)
    let pack = g.w.x.now.twin == WS_PACK()
    if pack && (turn & 1) != 0 { return }
    mut i = 2
    while i < g.w.x.alt.n {
        let sign = g.w.x.alt.d[i + 1]
        if sign != 0 {
            let v = g.w.x.alt.d[i]
            let op = if sign > 0 { O_VADD() } else { O_VSUB() }
            if pack {
                ws_pair_terms(m, g, i, turn, op)
            } else {
                let y = ws_both(m, g, v)
                let at = g.w.x.alt.d[i + 2] + 2 * turn
                g.w.x.acc.d[at] = vc_op2(m, g, op, VC_2D(), g.w.x.acc.d[at], y)
            }
        }
        i += WS_ROW()
    }
    let slot = if pack { turn } else { 2 * turn }
    for q in irange(0, g.w.z.n) {
        let v = g.w.z.d[q]
        let watch = if pack { vc_op1(m, g, O_VABS(), VC_4S(), v) } else { v }
        g.w.x.acc.d[slot] = vc_op2(m, g, O_VOR(), VC_16B(), g.w.x.acc.d[slot], watch)
    }
}

fn ws_copy(mut m: Ir, mut g: Cfg) {
    if g.w.x.now.twin != 0 { ws_twins(m, g) ; return }
    g.w.s.n = 0
    g.w.z.n = 0
    mut i = 2
    while i < g.w.x.alt.n {
        let sign = g.w.x.alt.d[i + 1]
        if sign != 0 {
            let y = ws_make(m, g, g.w.x.alt.d[i])
            let at = g.w.x.alt.d[i + 2] + 2 * (g.w.x.now.copy % ws_sets(m, g, i))
            g.w.x.acc.d[at] = lp_bin(m, g, if sign > 0 { O_ADD() } else { O_SUB() }, T_I64(), g.w.x.acc.d[at], y)
        }
        i += WS_ROW()
    }
    if g.w.z.n == 0 { return }
    mut all = g.w.z.d[0]
    for q in irange(1, g.w.z.n) { all = lp_bin(m, g, O_OR(), T_I64(), all, g.w.z.d[q]) }
    let to = 2 * (g.w.x.now.copy % g.w.x.alt.d[1])
    g.w.x.acc.d[to] = lp_bin(m, g, O_OR(), T_I64(), g.w.x.acc.d[to], all)
}

// The rounds since the last look go into both halves of the total; the answer says that they do not count
fn ws_sums(mut m: Ir, mut g: Cfg, side: int) -> int {
    let twin = g.w.x.now.twin != 0
    mut seen = g.w.x.acc.d[side]
    for i in irange(1, g.w.x.alt.d[1]) {
        let y = g.w.x.acc.d[2 * i + side]
        seen = if twin { vc_op2(m, g, O_VOR(), VC_16B(), seen, y) } else { lp_bin(m, g, O_OR(), T_I64(), seen, y) }
    }
    mut x = g.w.x.acc.d[2 * g.w.x.alt.d[1] + side]
    for i in irange(g.w.x.alt.d[1] + 1, g.w.x.acc.n / 2) {
        let y = g.w.x.acc.d[2 * i + side]
        x = if twin { vc_op2(m, g, O_VADD(), VC_2D(), x, y) } else { lp_add(m, g, x, y) }
    }
    if twin {
        if g.w.x.now.twin == WS_PACK() { seen = lp_un(m, g, O_ZEXT(), T_I64(), vc_scalar(m, g, O_VUMAXV(), T_I32(), 32, seen, 0)) }
        else { seen = lp_bin(m, g, O_OR(), T_I64(), vc_scalar(m, g, O_VEXT(), T_I64(), 64, seen, 0), vc_scalar(m, g, O_VEXT(), T_I64(), 64, seen, 1)) }
        x = vc_scalar(m, g, O_VADDV(), T_I64(), 64, x, 0)
    }
    let up = lp_bin(m, g, O_SAR(), T_I64(), x, lp_int(m, g, T_I64(), 63))
    let lo = lp_add(m, g, g.w.x.red.d[RD_NOW()], x)
    g.w.x.red.d[RD_NOW()] = lo
    let hi = RD_ROW() + RD_NOW()
    g.w.x.red.d[hi] = lp_add(m, g, lp_add(m, g, g.w.x.red.d[hi], up), vp_carry(m, g, lo, x))
    return lp_cmp(m, g, C_NE(), lp_bin(m, g, O_SHR(), T_I64(), seen, lp_int(m, g, T_I64(), g.w.x.alt.d[0])), lp_int(m, g, T_I64(), 0))
}
