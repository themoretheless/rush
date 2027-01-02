// Vector loops around the operations of vec_code.r: reductions, one turn, blocks of rounds, the end.
//
// The state between two loops is now.done (rounds done) and RD_NOW of every reduction: a vector, or a
// number for sums that are added up now and then. Whoever leaves early hands both to the loop itself.
//
// Checks and exits in the middle of a round: every turn loads and computes, then looks at the checks of
// all its rounds at once, then stores. When a check fails or a round leaves the loop, the loop itself
// does the rounds of this turn again, one by one, from the state in front of the turn.

// ---- lanes of a reduction --------------------------------------------------------------------------
fn vc_neutral(mut m: Ir, mut g: Cfg, at: int) -> int {
    let op = g.w.x.red.d[at + RD_OP()]
    let w = g.w.x.red.d[at + RD_LANE()]
    let signed = g.w.x.red.d[at + RD_EXT()] != 0
    let top = if w == 64 { LP_MAX() } else { (1 << (w - 1)) - 1 }
    if op == O_ADD() || op == O_OR() || op == O_XOR() { return vc_same(m, g, 0, w) }
    if op == O_AND() { return vc_same(m, g, 0 - 1, w) }
    if op >= O_FADD() || g.w.x.red.d[at + RD_MASKED()] != 0 { return vc_splat(m, g, g.w.x.red.d[at + RD_START()], w) }
    if op == O_UMIN() || (op == O_SMIN() && !signed) { return vc_same(m, g, 0 - 1, w) }
    if op == O_UMAX() || !signed { return vc_same(m, g, 0, w) }
    return vc_same(m, g, if op == O_SMIN() { top } else { 0 - 1 - top }, w)
}

fn vc_merge(mut m: Ir, mut g: Cfg, at: int, a: int, b: int) -> int {
    let op = g.w.x.red.d[at + RD_OP()]
    let w = g.w.x.red.d[at + RD_LANE()]
    if op == O_ADD() { return vc_op2(m, g, O_VADD(), vc_shape(w), a, b) }
    if op == O_AND() { return vc_op2(m, g, O_VAND(), VC_16B(), a, b) }
    if op == O_OR() { return vc_op2(m, g, O_VOR(), VC_16B(), a, b) }
    if op == O_XOR() { return vc_op2(m, g, O_VXOR(), VC_16B(), a, b) }
    if op >= O_FADD() { return vc_op2(m, g, if op == O_FMIN() { O_VFMIN() } else { O_VFMAX() }, vc_shape(w), a, b) }
    return vc_extreme(m, g, op, g.w.x.red.d[at + RD_EXT()] != 0, w, a, b)
}

fn vc_scalar(mut m: Ir, g: Cfg, op: int, ty: int, w: int, a: int, lane: int) -> int {
    return lp_put(m, g, ins_free(m, op, ty, a, 0 - 1, 0 - 1, lane, vc_shape(w)))
}

// The number a lane of w bits stands for
fn vc_restore(mut m: Ir, g: Cfg, x: int, w: int, signed: bool, ty: int) -> int {
    let own = m.ins.ty[x]
    mut y = x
    if w == 8 { y = lp_un(m, g, if signed { O_SEXT8() } else { O_ZEXT8() }, own, x) }
    if w == 16 { y = lp_un(m, g, if signed { O_SEXT16() } else { O_ZEXT16() }, own, x) }
    if own == T_I64() && w == 32 {
        let half = lp_un(m, g, O_TRUNC(), T_I32(), x)
        if ty == T_I32() { return half }
        return lp_un(m, g, if signed { O_SEXT() } else { O_ZEXT() }, T_I64(), half)
    }
    if own == ty { return y }
    if own == T_I64() { return lp_un(m, g, O_TRUNC(), T_I32(), y) }
    return lp_un(m, g, if signed { O_SEXT() } else { O_ZEXT() }, T_I64(), y)
}

// All lanes of a vector joined into one number of type ty
fn vc_across(mut m: Ir, mut g: Cfg, at: int, x: int, ty: int) -> int {
    let op = g.w.x.red.d[at + RD_OP()]
    let w = g.w.x.red.d[at + RD_LANE()]
    let signed = g.w.x.red.d[at + RD_EXT()] != 0
    if op >= O_FADD() { return vc_scalar(m, g, if op == O_FMIN() { O_VFMINV() } else { O_VFMAXV() }, ty, w, x, 0) }
    if op == O_ADD() {
        let sum = vc_scalar(m, g, O_VADDV(), if w == 64 { T_I64() } else { T_I32() }, w, x, 0)
        return if w == 64 { sum } else { vc_restore(m, g, sum, 32, true, ty) }
    }
    if op >= O_SMIN() && w < 64 {
        let least = op == O_SMIN() || op == O_UMIN()
        let by_sign = signed && op <= O_SMAX()
        let code = if least { if by_sign { O_VSMINV() } else { O_VUMINV() } } else if by_sign { O_VSMAXV() } else { O_VUMAXV() }
        return vc_restore(m, g, vc_scalar(m, g, code, T_I32(), w, x, 0), w, signed, ty)
    }
    let a = vc_scalar(m, g, O_VEXT(), T_I64(), 64, x, 0)
    mut y = lp_bin(m, g, op, T_I64(), a, vc_scalar(m, g, O_VEXT(), T_I64(), 64, x, 1))
    mut half = 32
    while half >= w {
        y = lp_bin(m, g, op, T_I64(), y, lp_bin(m, g, O_SHR(), T_I64(), y, lp_int(m, g, T_I64(), half)))
        half = half / 2
    }
    return if w == 64 { y } else { vc_restore(m, g, y, w, signed, ty) }
}

// The value of the reduction after now.done rounds
fn vc_result(mut m: Ir, mut g: Cfg, at: int) -> int {
    let now = g.w.x.red.d[at + RD_NOW()]
    if g.w.x.red.d[at + RD_MODE()] != RM_LANES() { return now }
    let start = g.w.x.red.d[at + RD_START()]
    let op = g.w.x.red.d[at + RD_OP()]
    let x = vc_across(m, g, at, now, m.ins.ty[start])
    if op >= O_FADD() { return x }
    return lp_bin(m, g, op, m.ins.ty[start], start, x)
}

// ---- one vector added to the reductions ----------------------------------------------------------------
// acc: rows (register now, register in front of the turn). VC_WATCH() is the number that every watched lane starts from: a lane between
// 0 and 2 * VC_WATCH() is a sum far from the ends of its type
fn VC_WATCH() -> int { return 1 << 55 }

// Copies of a turn that have accumulators of their own: with 32 lanes of floats in registers the others share two sets
fn vc_sets(g: Cfg, at: int, copies: int) -> int { return if vl_any(g) && g.w.x.red.d[at + RD_MODE()] == RM_LANES() { min2(copies, 2) } else { copies } }

fn vc_acc(g: Cfg, at: int, j: int) -> int {
    let n = g.w.x.red.d[at + RD_COUNT()]
    return g.w.x.red.d[at + RD_ACC()] + 2 * (g.w.x.now.copy % vc_sets(g, at, g.w.x.now.copies) * n + j % n)
}

fn vc_acc_put(mut m: Ir, mut g: Cfg, at: int, j: int, x: int) {
    g.w.x.acc.d[vc_acc(g, at, j)] = x
    if g.w.x.red.d[at + RD_MODE()] == RM_WATCH() {
        let seen = g.w.x.red.d[at + RD_ACC()] + 2 * (g.w.x.now.copies * g.w.x.red.d[at + RD_COUNT()] + g.w.x.now.copy)
        g.w.x.acc.d[seen] = vc_op2(m, g, O_VOR(), VC_16B(), g.w.x.acc.d[seen], x)
    }
}

// Lanes of the masks a truth value is counted with
fn ve_test_lane(m: Ir, mut g: Cfg, at: int, x: int, e: int) -> int {
    let lane = g.w.x.red.d[at + RD_LANE()]
    if lane == 64 { return 64 }
    return min2(min2(ve_guard_width(m, g, e), ve_bit_width(m, g, x)), 32)
}

// Counting: a mask is -1 in every lane that counts
fn vc_sum_tests(mut m: Ir, mut g: Cfg, at: int, x: int, e: int, back: bool) {
    let lane = g.w.x.red.d[at + RD_LANE()]
    let w = ve_test_lane(m, g, at, x, e)
    let n = vc_count(g, w)
    mut j = 0
    while j < n {
        mut t = 0
        if ve_inside(g, x) {
            t = vc_mask(m, g, x, w, j)
            if e >= 0 { t = vc_op2(m, g, O_VAND(), VC_16B(), t, vc_guard(m, g, e, w, j)) }
        } else {
            t = vc_guard(m, g, e, w, j)
        }
        let old = g.w.x.acc.d[vc_acc(g, at, j)]
        if w == lane {
            vc_acc_put(m, g, at, j, vc_op2(m, g, if back { O_VADD() } else { O_VSUB() }, vc_shape(w), old, t))
        } else {
            let one = if back { 1 } else if w == 8 { 0 - 1 } else { 255 }
            vc_acc_put(m, g, at, j, vc_op(m, g, O_VSDOT(), VC_4S(), t, vc_same(m, g, one, w), old, 0))
        }
        j += 1
    }
}

// The value whose bits a counts, or -1
fn vc_ones_of(m: Ir, mut g: Cfg, a: int) -> int {
    mut z = a
    while m.ins.op[z] >= O_SEXT8() && m.ins.op[z] <= O_TRUNC() && ve_inside(g, z) { z = m.ins.a[z] }
    if m.ins.op[z] != O_POPCNT() || !ve_inside(g, z) { return 0 - 1 }
    let w = g.w.x.wide.d[z]
    return if w == 16 || w == 32 || w == 64 { z } else { 0 - 1 }
}

// Set bits of wide numbers that are only added up: it does not matter which byte of the sum counts which number, so the counts of the bytes
// of up to eight registers are added as they are, at most 64 in a byte, in place of being joined within each number and made narrow.
// x86-64 joins neighbours to 256 bits (x64pair.r), so there neighbours go into sums that are neighbours, too, and meet as late as they can.
// Register j of the bytes that stand for the values of a, or -1
fn vc_sum_ones(mut m: Ir, mut g: Cfg, a: int, j: int) -> int {
    let z = vc_ones_of(m, g, a)
    if z < 0 { return 0 - 1 }
    let w = g.w.x.wide.d[z]
    mut n = w / 8
    let at = vc_new(g, n)
    let apart = m.ops.flags[O_NO_RECORDS()] != 0
    let two = apart && vc_count(g, 8) % 2 == 0
    for i in irange(0, n) {
        let k = if two { (j - j % 2) * n + 2 * i + j % 2 } else { j * n + i }
        let part_count = vc_op1(m, g, O_VCNT(), VC_16B(), vc_reg(m, g, m.ins.a[z], w, k))
        g.w.x.parts.d[at + i] = part_count
    }
    while n > 1 {
        n = n / 2
        for i in irange(0, n) {
            let x = if apart { at + i } else { at + 2 * i }
            let y = if apart { x + n } else { x + 1 }
            g.w.x.parts.d[at + i] = vc_op2(m, g, O_VADD(), VC_16B(), g.w.x.parts.d[x], g.w.x.parts.d[y])
        }
    }
    return g.w.x.parts.d[at]
}

// Registers for a later copy of the turn, under a number: n of them from parts
fn vc_keep(mut g: Cfg, key: int, from: int, n: int) {
    ints_push(g.w.x.ones, key)
    ints_push(g.w.x.ones, n)
    for i in irange(0, n) { ints_push(g.w.x.ones, g.w.x.parts.d[from + i]) }
}
// Where the latest ones with this number stand in ones
fn vc_kept(g: Cfg, key: int) -> int {
    mut at = 0 - 1
    mut k = 0
    while k < g.w.x.ones.n {
        if g.w.x.ones.d[k] == key { at = k + 2 }
        k += 2 + g.w.x.ones.d[k + 1]
    }
    return at
}

// With one register of bytes in a copy the neighbours are both its own, and its sum would end in halves of 128 bits. Two copies share
// their registers then: the first keeps its counts, the second adds all with an even number and all with an odd one.
// -1 = no, -2 = the next copy does it, otherwise the place of both sums, one for the copy before and one for this one
fn vc_share_ones(mut m: Ir, mut g: Cfg, a: int) -> int {
    if m.ops.flags[O_NO_RECORDS()] == 0 || vc_count(g, 8) != 1 || g.w.x.now.copies % 2 != 0 { return 0 - 1 }
    let z = vc_ones_of(m, g, a)
    if z < 0 { return 0 - 1 }
    let w = g.w.x.wide.d[z]
    let n = w / 8
    let at = vc_new(g, 2 * n)
    for i in irange(0, n) {
        let lane_count = vc_op1(m, g, O_VCNT(), VC_16B(), vc_reg(m, g, m.ins.a[z], w, i))
        g.w.x.parts.d[at + n + i] = lane_count
    }
    if g.w.x.now.copy % 2 == 0 {
        vc_keep(g, z, at + n, n)
        return 0 - 2
    }
    let k = vc_kept(g, z)
    for i in irange(0, n) { g.w.x.parts.d[at + i] = g.w.x.ones.d[k + i] }
    mut i = 2
    while i < 2 * n {
        g.w.x.parts.d[at + i % 2] = vc_op2(m, g, O_VADD(), VC_16B(), g.w.x.parts.d[at + i % 2], g.w.x.parts.d[at + i])
        i += 1
    }
    return at
}

// Bytes, or products of bytes, four of them into a lane of 32 bits
fn vc_sum_bytes(mut m: Ir, mut g: Cfg, at: int, x: int, e: int, back: bool, product: bool) {
    let a = if product { m.ins.a[x] } else { x }
    let b = m.ins.b[x]
    let signed = if product { ve_signed(m, g, a, 8) && ve_signed(m, g, b, 8) } else { ve_signed(m, g, a, 8) }
    let code = if signed { O_VSDOT() } else { O_VUDOT() }
    let n = vc_count(g, 8)
    let both = if product || e >= 0 || back { 0 - 1 } else { vc_share_ones(m, g, a) }
    if both != 0 - 1 {
        let c = g.w.x.now.copy
        for i in irange(0, if both < 0 { 0 } else { 2 }) {
            g.w.x.now.copy = c - 1 + i
            vc_acc_put(m, g, at, 0, vc_op(m, g, O_VUDOT(), VC_4S(), g.w.x.parts.d[both + i], vc_same(m, g, 1, 8), g.w.x.acc.d[vc_acc(g, at, 0)], 0))
        }
        g.w.x.now.copy = c
        return
    }
    mut j = 0
    while j < n {
        mut p = if product || e >= 0 { 0 - 1 } else { vc_sum_ones(m, g, a, j) }
        if p < 0 { p = vc_reg(m, g, a, 8, j) }
        let q = if product { vc_reg(m, g, b, 8, j) } else { vc_same(m, g, 1, 8) }
        if e >= 0 { p = vc_op2(m, g, O_VAND(), VC_16B(), p, vc_guard(m, g, e, 8, j)) }
        let old = g.w.x.acc.d[vc_acc(g, at, j)]
        if back { vc_acc_put(m, g, at, j, vc_op2(m, g, O_VSUB(), VC_4S(), old, vc_op(m, g, code, VC_4S(), p, q, vc_same(m, g, 0, 32), 0))) }
        else { vc_acc_put(m, g, at, j, vc_op(m, g, code, VC_4S(), p, q, old, 0)) }
        j += 1
    }
}

fn vc_sum(mut m: Ir, mut g: Cfg, v: int, at: int) {
    let lane = g.w.x.red.d[at + RD_LANE()]
    let x = ve_addend(m, g, v, at)
    let e = g.w.x.wide.d[v]
    let back = m.ins.op[v] == O_SUB() || m.ins.op[v] == O_SSUBT()
    let way = ve_way(m, g, x, e)
    if way == 2 {
        vc_sum_tests(m, g, at, x, e, back)
        return
    }
    if way != 0 && lane == 32 {
        vc_sum_bytes(m, g, at, x, e, back, way == 3)
        return
    }
    let n = vc_count(g, lane)
    mut j = 0
    while j < n {
        let old = g.w.x.acc.d[vc_acc(g, at, j)]
        mut y = 0
        if e < 0 && !back && ve_lone_product(m, g, x, lane) {
            let a = vc_reg(m, g, m.ins.a[x], lane, j)
            y = vc_op(m, g, O_VMLA(), vc_shape(lane), a, vc_reg(m, g, m.ins.b[x], lane, j), old, 0)
        } else {
            y = vc_reg(m, g, x, lane, j)
            if e >= 0 { y = vc_op2(m, g, O_VAND(), VC_16B(), y, vc_guard(m, g, e, lane, j)) }
            y = vc_op2(m, g, if back { O_VSUB() } else { O_VADD() }, vc_shape(lane), old, y)
        }
        vc_acc_put(m, g, at, j, y)
        j += 1
    }
}

fn vc_reduce(mut m: Ir, mut g: Cfg, v: int) {
    let at = g.w.x.need.d[v]
    let e = g.w.x.wide.d[v]
    if ve_red_class(m.ins.op[v]) == 0 || e == 0 - 2 { return }
    let op = g.w.x.red.d[at + RD_OP()]
    if op == O_ADD() {
        vc_sum(m, g, v, at)
        return
    }
    let x = ve_addend(m, g, v, at)
    let w = g.w.x.red.d[at + RD_LANE()]
    let n = vc_count(g, w)
    mut j = 0
    while j < n {
        let old = g.w.x.acc.d[vc_acc(g, at, j)]
        mut y = vc_reg(m, g, x, w, j)
        if e >= 0 {
            let mask = vc_guard(m, g, e, w, j)
            if op == O_OR() || op == O_XOR() { y = vc_op2(m, g, O_VAND(), VC_16B(), y, mask) }
            else if op == O_AND() { y = vc_op2(m, g, O_VOR(), VC_16B(), y, vc_op1(m, g, O_VNOT(), VC_16B(), mask)) }
            else { y = vc_op(m, g, O_VBSL(), VC_16B(), mask, y, old, 0) }
        }
        vc_acc_put(m, g, at, j, vc_merge(m, g, at, old, y))
        j += 1
    }
}

// ---- checks of one turn --------------------------------------------------------------------------------
// Adds row i of bad for the vector in work to now.ok: ones where the check holds and no round leaves
fn vc_test(mut m: Ir, mut g: Cfg, i: int) {
    let v = g.w.x.bad.d[i + BD_VALUE()]
    let kind = g.w.x.bad.d[i + BD_KIND()]
    let e = g.w.x.guard.d[g.w.x.bad.d[i + BD_BLOCK()]]
    let index = kind == BK_CHECK() && m.ins.op[v] == O_CHKIDX()
    let a = if kind == BK_CHECK() { m.ins.a[v] } else { v }
    let w = if index { ve_pair(m, g, a, m.ins.b[v]) } else { ve_bit_width(m, g, a) }
    let n = vc_count(g, w)
    mut j = 0
    while j < n {
        mut ok = 0
        if index {
            let i = vc_reg(m, g, a, w, j)
            ok = vc_op2(m, g, O_VCMHI(), vc_shape(w), vc_reg(m, g, m.ins.b[v], w, j), i)
        } else {
            ok = vc_mask(m, g, a, w, j)
            if kind == BK_TRUE() { ok = vc_op1(m, g, O_VNOT(), VC_16B(), ok) }
        }
        if e >= 0 { ok = vc_op2(m, g, O_VOR(), VC_16B(), ok, vc_op1(m, g, O_VNOT(), VC_16B(), vc_guard(m, g, e, w, j))) }
        g.w.x.now.ok = if g.w.x.now.ok < 0 { ok } else { vc_op2(m, g, O_VAND(), VC_16B(), g.w.x.now.ok, ok) }
        j += 1
    }
}

// The way out for a turn that the loop itself has to do; the rest of the turn stands behind it
fn vc_judge(mut m: Ir, mut g: Cfg, copies: int) {
    let least = vc_scalar(m, g, O_VUMINV(), T_I32(), 32, g.w.x.now.ok, 0)
    let bad = lp_cmp(m, g, C_NE(), least, lp_int(m, g, T_I32(), 0 - 1))
    let from = g.w.x.now.block
    let out = vc_block(m, g)
    let on = vc_block(m, g)
    let done = g.w.x.now.done
    lp_branch(m, from, bad, out, on)
    vc_stand(m, g, out)
    // The state in front of the turn; the one in front of the loop is needed again
    g.w.e.n = 0
    mut at = 0
    while at < g.w.x.red.n {
        ints_push(g.w.e, g.w.x.red.d[at + RD_NOW()])
        at += RD_ROW()
    }
    vc_sums(m, g, copies, 1)
    if g.w.x.now.round >= 0 { g.w.x.now.done = g.w.x.now.round }
    vc_leave(m, g)
    g.w.x.now.done = done
    at = 0
    while at < g.w.x.red.n {
        g.w.x.red.d[at + RD_NOW()] = g.w.e.d[at / RD_ROW()]
        at += RD_ROW()
    }
    vc_stand(m, g, on)
}

// Registers a reduction uses for one vector
fn vc_red_count(m: Ir, mut g: Cfg, at: int) -> int {
    if vp_is(g, at) { return vp_count(m, g, at) }
    let lane = g.w.x.red.d[at + RD_LANE()]
    if g.w.x.red.d[at + RD_OP()] != O_ADD() { return vc_count(g, lane) }
    mut n = 1
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        if ve_member(g, v, at) && ve_red_class(m.ins.op[v]) != 0 {
            let x = ve_addend(m, g, v, at)
            let way = ve_way(m, g, x, g.w.x.wide.d[v])
            if way == 2 { n = max2(n, vc_count(g, ve_test_lane(m, g, at, x, g.w.x.wide.d[v]))) }
            else if way != 0 && lane == 32 { n = max2(n, vc_count(g, 8)) }
            else { n = max2(n, vc_count(g, lane)) }
        }
        i += 1
    }
    return n
}

// ---- registers of the reductions around one loop -----------------------------------------------------------
fn vc_acc_new(mut m: Ir, mut g: Cfg, first: int) {
    if g.w.x.now.head == g.w.x.now.enter {
        ints_push(g.w.x.acc, first)
        ints_push(g.w.x.acc, first)
        return
    }
    let p = lp_phi(m, g.w.x.now.head, T_V())
    lp_phi_add(m, p, g.w.x.now.enter, first)
    ints_push(g.w.x.acc, p)
    ints_push(g.w.x.acc, p)
}

fn vc_open(mut m: Ir, mut g: Cfg, copies: int) {
    if g.w.x.now.scalar { ws_open(m, g) ; return }
    g.w.x.acc.n = 0
    mut at = 0
    while at < g.w.x.red.n {
        let n = vc_red_count(m, g, at)
        let mode = g.w.x.red.d[at + RD_MODE()]
        g.w.x.red.d[at + RD_COUNT()] = n
        g.w.x.red.d[at + RD_ACC()] = g.w.x.acc.n
        let none = if mode == RM_WATCH() { vc_same(m, g, VC_WATCH(), 64) } else { vc_neutral(m, g, at) }
        mut i = 0
        while i < n * vc_sets(g, at, copies) {
            vc_acc_new(m, g, if i == 0 && mode == RM_LANES() { g.w.x.red.d[at + RD_NOW()] } else { none })
            i += 1
        }
        i = 0
        while i < copies && mode == RM_WATCH() {
            vc_acc_new(m, g, vc_same(m, g, 0, 64))
            i += 1
        }
        at += RD_ROW()
    }
    vl_open(m, g, copies)
}

// The n registers of g.w.p joined into one. On x86-64 neighbours are halves of 256 bits and meet last
fn vc_all(mut m: Ir, mut g: Cfg, at: int) -> int {
    mut n = g.w.p.n
    while n > 1 {
        let apart = m.ops.flags[O_NO_RECORDS()] != 0 && n % 2 == 0
        mut i = 0
        while i < n / 2 {
            g.w.p.d[i] = if apart { vc_merge(m, g, at, g.w.p.d[i], g.w.p.d[i + n / 2]) } else { vc_merge(m, g, at, g.w.p.d[2 * i], g.w.p.d[2 * i + 1]) }
            i += 1
        }
        if (n & 1) != 0 { g.w.p.d[i] = g.w.p.d[n - 1] }
        n = (n + 1) / 2
    }
    return g.w.p.d[0]
}

// The reductions so far, in RD_NOW: behind the turn (side 0) or in front of it (side 1). The answer is
// a condition: a lane of a watched sum went too far; -1 = there is none
fn vc_sums(mut m: Ir, mut g: Cfg, copies: int, side: int) -> int {
    if g.w.x.now.scalar { return ws_sums(m, g, side) }
    vl_store(m, g, side)
    mut bad = 0 - 1
    mut at = 0
    while at < g.w.x.red.n {
        if vp_is(g, at) {
            if vp_first(g, at) {
                let full = vp_sums(m, g, at, copies, side)
                bad = if bad < 0 { full } else { lp_put(m, g, ins_free(m, O_OR(), T_I32(), bad, full, 0 - 1, 0, 0)) }
            }
            at += RD_ROW()
            continue
        }
        let n = g.w.x.red.d[at + RD_COUNT()] * vc_sets(g, at, copies)
        let from = g.w.x.red.d[at + RD_ACC()] + side
        let mode = g.w.x.red.d[at + RD_MODE()]
        g.w.p.n = 0
        mut i = 0
        while i < n {
            ints_push(g.w.p, g.w.x.acc.d[from + 2 * i])
            i += 1
        }
        mut now = vc_all(m, g, at)
        if mode != RM_LANES() {
            mut sum = vc_across(m, g, at, now, T_I64())
            if mode == RM_WATCH() {
                sum = lp_addi(m, g, sum, 0 - 2 * n * VC_WATCH())
                let seen = vc_all_seen(m, g, from + 2 * n, copies)
                let far = lp_cmp(m, g, C_NE(), lp_bin(m, g, O_SHR(), T_I64(), seen, lp_int(m, g, T_I64(), 56)), lp_int(m, g, T_I64(), 0))
                bad = if bad < 0 { far } else { lp_put(m, g, ins_free(m, O_OR(), T_I32(), bad, far, 0 - 1, 0, 0)) }
            }
            now = vc_added(m, g, at, sum)
        }
        g.w.x.red.d[at + RD_NOW()] = now
        at += RD_ROW()
    }
    return bad
}

// The sum of some rounds added to the number so far; with addends of one sign one check tells it all
fn vc_added(mut m: Ir, mut g: Cfg, at: int, sum: int) -> int {
    let old = g.w.x.red.d[at + RD_NOW()]
    let check = g.w.x.red.d[at + RD_CHECK()]
    if check >= 0 && g.w.x.red.d[at + RD_MODE()] == RM_LIMIT() && g.w.x.red.d[at + RD_SIGN()] != 0 && !lp_const_is(m, old, 0) {
        m.pos = m.ins.pos[check]
        return lp_put(m, g, ins_free(m, O_SADDT(), T_I64(), old, sum, 0 - 1, m.ins.x[check], 0))
    }
    return lp_add(m, g, old, sum)
}

// The reductions behind the loop. A sum with a lane that went too far does not count: the loop itself
// does these rounds again
fn vc_close(mut m: Ir, mut g: Cfg, copies: int) {
    g.w.s.n = 0
    mut at = 0
    while at < g.w.x.red.n {
        ints_push(g.w.s, g.w.x.red.d[at + RD_NOW()])
        at += RD_ROW()
    }
    let bad = vc_sums(m, g, copies, 0)
    if bad < 0 { return }
    // Both states: the old one for the way out, the new one for the way on
    at = 0
    while at < g.w.x.red.n {
        let now = g.w.x.red.d[at + RD_NOW()]
        g.w.x.red.d[at + RD_NOW()] = g.w.s.d[at / RD_ROW()]
        g.w.s.d[at / RD_ROW()] = now
        at += RD_ROW()
    }
    vc_unless(m, g, bad)
    at = 0
    while at < g.w.x.red.n {
        g.w.x.red.d[at + RD_NOW()] = g.w.s.d[at / RD_ROW()]
        at += RD_ROW()
    }
}

// The bits that any watched lane has had
fn vc_all_seen(mut m: Ir, mut g: Cfg, from: int, n: int) -> int {
    mut x = g.w.x.acc.d[from]
    mut i = 1
    while i < n {
        x = vc_op2(m, g, O_VOR(), VC_16B(), x, g.w.x.acc.d[from + 2 * i])
        i += 1
    }
    let a = vc_scalar(m, g, O_VEXT(), T_I64(), 64, x, 0)
    return lp_bin(m, g, O_OR(), T_I64(), a, vc_scalar(m, g, O_VEXT(), T_I64(), 64, x, 1))
}

// ---- leaving -------------------------------------------------------------------------------------------------------
// The sticky check of the rounds done so far
fn vc_settle(mut m: Ir, mut g: Cfg) {
    if !g.w.x.now.sticky { return }
    mut i = 0
    while i + 1 < g.w.x.list.n && !ve_risky(m, g, g.w.x.list.d[i]) { i += 1 }
    m.pos = m.ins.pos[g.w.x.list.d[i]]
    if ve_flagged(m) {
        mut at = ve_real(g)
        while at < g.w.x.red.n {
            let x = g.w.x.red.d[at + RD_NOW()]
            let any = lp_bin(m, g, O_OR(), T_I64(), vc_scalar(m, g, O_VEXT(), T_I64(), 64, x, 0), vc_scalar(m, g, O_VEXT(), T_I64(), 64, x, 1))
            let signs = if g.w.x.red.d[at + RD_LANE()] == 64 { any } else { lp_bin(m, g, O_AND(), T_I64(), any, lp_int(m, g, T_I64(), 0 - 0x7FFFFFFF80000000)) }
            let fine = if g.w.x.red.d[at + RD_LANE()] == 64 { lp_cmp(m, g, C_GE(), signs, lp_int(m, g, T_I64(), 0)) } else { lp_cmp(m, g, C_EQ(), signs, lp_int(m, g, T_I64(), 0)) }
            lp_put(m, g, ins_free(m, O_CHK(), T_NONE(), fine, 0 - 1, 0 - 1, m.ins.x[g.w.x.list.d[i]], 0))
            at += RD_ROW()
        }
        return
    }
    lp_put(m, g, ins_free(m, O_CHKQC(), T_NONE(), 0 - 1, 0 - 1, 0 - 1, m.ins.x[g.w.x.list.d[i]], 0))
}

// The row of the reduction that the header phi p belongs to
fn vc_red_of(g: Cfg, p: int) -> int { return if ve_kind(g, p) == VK_RED() { g.w.x.need.d[p] } else { 0 - 1 } }

// The value of header phi p after now.done rounds
fn vc_after(mut m: Ir, mut g: Cfg, p: int) -> int {
    let at = vc_red_of(g, p)
    if at >= 0 { return vc_result(m, g, at) }
    let r = g.w.x.now.r
    let start = lp_phi_of(m, p, g.w.t.pre.d[r])
    if lp_iv(m, g, r, p) == 1 { return lp_add(m, g, start, lp_muli(m, g, g.w.x.now.done, g.w.v.step)) }
    return lp_add(m, g, start, lp_mul(m, g, g.w.x.now.done, g.w.v.stepv))
}

// From here the loop itself goes on
fn vc_leave(mut m: Ir, mut g: Cfg) {
    let from = g.w.x.now.block
    let rest = g.w.x.now.rest
    vc_settle(m, g)
    mut p = m.blk.first[g.w.t.head.d[g.w.x.now.r]]
    mut q = m.blk.first[rest]
    while lp_is_phi(m, p) {
        lp_phi_add(m, q, from, vc_after(m, g, p))
        p = m.ins.nx[p]
        q = m.ins.nx[q]
    }
    vc_go(m, from, rest)
}

// Leaves when the condition holds, stands behind the branch otherwise
fn vc_unless(mut m: Ir, mut g: Cfg, bad: int) {
    let from = g.w.x.now.block
    let out = vc_block(m, g)
    let on = vc_block(m, g)
    lp_branch(m, from, bad, out, on)
    vc_stand(m, g, out)
    vc_leave(m, g)
    vc_stand(m, g, on)
}

// ---- one loop ----------------------------------------------------------------------------------------------------------
// Rounds now.place to `to`, `copies` vectors in a turn; `once` means one turn without a loop
fn vc_body(mut m: Ir, mut g: Cfg, copies: int, to: int, once: bool) {
    let from = g.w.x.now.block
    g.w.x.now.enter = from
    g.w.x.now.to = to
    g.w.x.now.copies = copies
    if !once {
        let b = vc_block(m, g)
        vc_go(m, from, b)
        vc_stand(m, g, b)
        m.blk.facts[b] = LF_DONE()
    }
    g.w.x.now.head = g.w.x.now.block
    g.w.x.now.round = if once || g.w.x.bad.n == 0 { 0 - 1 } else { vc_round(m, g) }
    g.w.x.now.ok = 0 - 1
    g.w.x.now.along = 0 - 1
    g.w.x.late.n = 0
    mut i = 0
    while i < g.w.x.grp.n {
        g.w.x.grp.d[i + GR_PTR()] = 0 - 1
        i += GR_ROW()
    }
    g.w.x.ivs.n = 0
    vc_open(m, g, copies)
    mut ends = ints_new(16)
    let body = g.w.x.now.block
    mut c = 0
    while c < copies && g.w.x.now.why == 0 {
        g.w.x.now.copy = c
        ints_push(ends, m.ins.pv[m.blk.last[body]])
        vc_copy(m, g)
        c += 1
    }
    if g.w.x.now.why != 0 { return }
    ints_push(ends, m.ins.pv[m.blk.last[body]])
    if g.w.x.now.weave > 0 && copies > 1 && g.w.x.bad.n == 0 && g.w.x.now.block == body {
        lp_copies(g, m)
        let third = if copies == 4 && g.w.x.now.weave == 2 { m.ins.nx[ends.d[2]] } else { 0 - 1 }
        for q in irange(0, copies / 2) { vc_weave(m, g, body, ends.d[2 * q], ends.d[2 * q + 1], ends.d[2 * q + 2]) }
        lp_copies(g, m)
        // Two copies become one vector on x86-64, so long chains overlap when pairs stand side by side, too
        if third >= 0 {
            vc_weave(m, g, body, ends.d[0], m.ins.pv[third], m.ins.pv[m.blk.last[body]])
            lp_copies(g, m)
        }
    }
    if g.w.x.now.ok >= 0 { vc_judge(m, g, copies) }
    if !g.w.x.now.wait { vc_store_all(m, g) }
    if !once { vc_turn(m, g, copies * g.w.x.now.rounds, to) }
    vc_close(m, g, copies)
}

// Everything one vector does
fn vc_copy(mut m: Ir, mut g: Cfg) {
    if g.w.x.now.scalar { ws_copy(m, g) ; return }
    g.w.x.htick += 1
    g.w.x.alt.n = 0
    g.w.x.parts.n = 0
    if g.w.x.now.copy == 0 { g.w.x.ones.n = 0 }
    mut i = 0
    while i < g.w.x.list.n && g.w.x.now.why == 0 {
        vc_value(m, g, g.w.x.list.d[i])
        i += 1
    }
    i = 0
    while i < g.w.x.list.n && g.w.x.now.why == 0 {
        if g.w.x.kind.d[g.w.x.list.d[i]] == VK_RED() { vc_reduce(m, g, g.w.x.list.d[i]) }
        i += 1
    }
    i = 0
    while i < g.w.x.bad.n && g.w.x.now.why == 0 {
        vc_test(m, g, i)
        i += BD_ROW()
    }
    vl_copy(m, g)
    vp_copy(m, g)
}

// Counts the rounds in front of a turn
fn vc_round(mut m: Ir, g: Cfg) -> int {
    let k = lp_phi(m, g.w.x.now.head, T_I64())
    lp_phi_add(m, k, g.w.x.now.enter, g.w.x.now.place)
    return k
}

// Two loads through the same pointer with offsets one turn apart.
// Keep one vector across the back edge of a short arm64 loop.
fn vc_slide_pair(mut m: Ir, g: Cfg, v: int) -> bool {
    if m.ins.op[v] != O_LOAD() || m.ins.ty[v] != T_V() || m.ins.b[v] >= 0 || (m.ins.k[v] & MF_ANY()) != 0 { return false }
    let h = g.w.x.now.head
    let from = g.w.x.now.enter
    let p = m.ins.a[v]
    if !lp_is_phi(m, p) || m.ins.blk[p] != h { return false }
    let step = lp_phi_of(m, p, h)
    let first = lp_phi_of(m, p, from)
    if first < 0 || step < 0 || m.ins.op[step] != O_ADD() || m.ins.a[step] != p || !lp_const_is(m, m.ins.b[step], 32) { return false }
    mut w = m.blk.first[h]
    while w >= 0 {
        if m.ins.op[w] == O_LOAD() && m.ins.ty[w] == T_V() && m.ins.a[w] == p && m.ins.b[w] < 0 && m.ins.k[w] == m.ins.k[v] && m.ins.x[w] == m.ins.x[v] + 32 {
            // The edge from enter to head always runs a full turn. Read
            // the first vector there, then use the previous turn's load.
            m.pos = m.ins.pos[v]
            let start = ins_free(m, O_LOAD(), T_V(), first, 0 - 1, 0 - 1, m.ins.x[v], m.ins.k[v])
            ins_link_before(m, start, m.blk.last[from])
            ins_unlink(m, v)
            m.ins.op[v] = O_PHI()
            m.ins.a[v] = m.pool.n
            m.ins.b[v] = 0
            m.ins.x[v] = 0
            m.ins.k[v] = 0
            lp_phi_add(m, v, from, start)
            lp_phi_add(m, v, h, w)
            ins_link_before(m, v, m.blk.first[h])
            return true
        }
        w = m.ins.nx[w]
    }
    return false
}

fn vc_slide(mut m: Ir, g: Cfg) {
    // LV_AGAIN excludes dependencies on stores, including through aliases.
    if m.ops.flags[O_NO_RECORDS()] != 0 || g.w.x.now.last != LV_AGAIN() || g.w.x.now.block != g.w.x.now.head { return }
    if g.w.x.now.scalar || g.w.x.now.wait || g.w.x.bad.n != 0 || g.w.x.red.n != 0 || g.w.x.now.ops > 16 { return }
    mut v = m.blk.first[g.w.x.now.head]
    while v >= 0 {
        if vc_slide_pair(m, g, v) { return }
        v = m.ins.nx[v]
    }
}

// The end of a turn: pointers and counters move by n rounds
fn vc_turn(mut m: Ir, mut g: Cfg, n: int, to: int) {
    let h = g.w.x.now.head
    let b = g.w.x.now.block
    let from = g.w.x.now.enter
    g.w.x.now.latch = b
    mut on = 0 - 1
    if g.w.x.now.along >= 0 {
        let step = g.w.x.grp.d[GR_STEP()]
        let next = lp_addi(m, g, g.w.x.now.along, n * step)
        lp_phi_add(m, g.w.x.now.along, b, next)
        if g.w.x.now.round < 0 {
            lp_at_end(g, m, from)
            let end = lp_muli(m, g, to, step)
            lp_at_end(g, m, b)
            on = lp_cmp(m, g, C_NE(), next, end)
        }
    }
    mut i = 0
    while i < g.w.x.grp.n && g.w.x.now.along < 0 {
        let p = g.w.x.grp.d[i + GR_PTR()]
        let step = g.w.x.grp.d[i + GR_STEP()]
        if p >= 0 && step != 0 {
            let next = lp_addi(m, g, p, n * step)
            lp_phi_add(m, p, b, next)
            if on < 0 && g.w.x.now.round < 0 {
                lp_at_end(g, m, from)
                let end = lp_add(m, g, g.w.x.grp.d[i + GR_BASE()], lp_muli(m, g, to, step))
                lp_at_end(g, m, b)
                on = lp_cmp(m, g, C_NE(), next, end)
            }
        }
        i += GR_ROW()
    }
    if on < 0 {
        let k = if g.w.x.now.round >= 0 { g.w.x.now.round } else { vc_round(m, g) }
        let next = lp_addi(m, g, k, n)
        lp_phi_add(m, k, b, next)
        on = lp_cmp(m, g, C_NE(), next, to)
    }
    i = 0
    while i < g.w.x.ivs.n {
        let p = g.w.x.ivs.d[i + 2]
        let w = g.w.x.ivs.d[i + 1]
        let next = if w >= VQ_PAIR() { g.w.x.ivs.d[i + 4] } else if w > 64 { vc_float_next(m, g, i, n) } else { vc_op2(m, g, O_VADD(), vc_shape(w), p, vc_same(m, g, n * g.w.x.ivs.d[i + 3], w)) }
        lp_phi_add(m, p, b, next)
        i += IV_ROW()
    }
    i = 0
    while i < g.w.x.acc.n {
        lp_phi_add(m, g.w.x.acc.d[i + 1], b, g.w.x.acc.d[i])
        i += 2
    }
    vc_slide(m, g)
    let e = vc_block(m, g)
    lp_branch(m, b, on, h, e)
    vc_stand(m, g, e)
}

// ---- state at joins --------------------------------------------------------------------------------------------------------
// Phis for now.done and all reductions in block j, their numbers in g.w.q; the state comes from `from`
fn vc_join_state(mut m: Ir, mut g: Cfg, j: int, from: int) {
    g.w.q.n = 0
    let d = lp_phi(m, j, T_I64())
    lp_phi_add(m, d, from, g.w.x.now.done)
    ints_push(g.w.q, d)
    mut at = 0
    while at < g.w.x.red.n {
        let x = g.w.x.red.d[at + RD_NOW()]
        let p = lp_phi(m, j, m.ins.ty[x])
        lp_phi_add(m, p, from, x)
        ints_push(g.w.q, p)
        at += RD_ROW()
    }
}

fn vc_take_state(mut g: Cfg, from: int) {
    g.w.x.now.done = g.w.q.d[from]
    mut at = 0
    while at < g.w.x.red.n {
        g.w.x.red.d[at + RD_NOW()] = g.w.q.d[from + 1 + at / RD_ROW()]
        at += RD_ROW()
    }
}

fn vc_give_state(mut m: Ir, g: Cfg, list: int, from: int) {
    lp_phi_add(m, g.w.q.d[list], from, g.w.x.now.done)
    mut at = 0
    while at < g.w.x.red.n {
        lp_phi_add(m, g.w.q.d[list + 1 + at / RD_ROW()], from, g.w.x.red.d[at + RD_NOW()])
        at += RD_ROW()
    }
}

// Sums whose addends have both signs, or are watched, start a loop only when they are far from the ends
// of their type: then nothing in between can have left it
fn vc_calm(mut m: Ir, mut g: Cfg) {
    mut ok = 0 - 1
    mut at = 0
    while at < g.w.x.red.n {
        let mode = g.w.x.red.d[at + RD_MODE()]
        if g.w.x.red.d[at + RD_CHECK()] >= 0 && (mode == RM_WATCH() || (mode == RM_LIMIT() && g.w.x.red.d[at + RD_SIGN()] == 0)) {
            let far = lp_addi(m, g, g.w.x.red.d[at + RD_NOW()], 1 << 62)
            ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULT(), far, lp_int(m, g, T_I64(), LP_MIN())))
        }
        at += RD_ROW()
    }
    if ok < 0 { return }
    if lp_is_const(m, ok) { if m.ins.x[ok] != 0 { return } }
    vc_unless(m, g, lp_cmp(m, g, C_EQ(), ok, lp_int(m, g, T_I32(), 0)))
}

// Vector loop for all whole turns of `copies` vectors; at least one turn is left. With `parts` it stops
// after now.limit rounds, adds up and goes on
fn vc_stage(mut m: Ir, mut g: Cfg, copies: int, parts: bool) {
    let n = copies * g.w.x.now.rounds
    let from = g.w.x.now.block
    mut head = from
    if parts {
        head = vc_block(m, g)
        vc_go(m, from, head)
        vc_join_state(m, g, head, from)
        g.w.b.n = 0
        mut i = 0
        while i < g.w.q.n {
            ints_push(g.w.b, g.w.q.d[i])
            i += 1
        }
        vc_take_state(g, 0)
        vc_stand(m, g, head)
    }
    vc_calm(m, g)
    let done = g.w.x.now.done
    let left = lp_bin(m, g, O_AND(), T_I64(), lp_sub(m, g, g.w.x.now.total, done), lp_int(m, g, T_I64(), 0 - n))
    let some = if parts { lp_bin(m, g, O_UMIN(), T_I64(), left, lp_int(m, g, T_I64(), g.w.x.now.limit / n * n)) } else { left }
    let to = lp_add(m, g, done, some)
    g.w.x.now.place = done
    vc_body(m, g, copies, to, lp_const_is(m, some, n))
    if g.w.x.now.why != 0 { return }
    g.w.x.now.done = to
    if parts {
        let end = g.w.x.now.block
        mut i = 0
        while i < g.w.b.n {
            g.w.q.d[i] = g.w.b.d[i]
            i += 1
        }
        vc_give_state(m, g, 0, end)
        let more = lp_cmp(m, g, C_UGE(), lp_sub(m, g, g.w.x.now.total, to), lp_int(m, g, T_I64(), n))
        let on = vc_block(m, g)
        lp_branch(m, end, more, head, on)
        vc_stand(m, g, on)
    }
}

// The same when the condition holds
fn vc_stage_if(mut m: Ir, mut g: Cfg, c: int, copies: int, parts: bool) {
    let from = g.w.x.now.block
    let a = vc_block(m, g)
    let j = vc_block(m, g)
    lp_branch(m, from, c, a, j)
    vc_join_state(m, g, j, from)
    g.w.a.n = 0
    mut i = 0
    while i < g.w.q.n {
        ints_push(g.w.a, g.w.q.d[i])
        i += 1
    }
    vc_stand(m, g, a)
    vc_stage(m, g, copies, parts)
    if g.w.x.now.why != 0 { return }
    vc_back_together(m, g, j)
}

fn vc_back_together(mut m: Ir, mut g: Cfg, j: int) {
    mut i = 0
    // The join stands behind everything that leads to it
    mut k = 0
    while i < g.w.x.blocks.n {
        if g.w.x.blocks.d[i] != j {
            g.w.x.blocks.d[k] = g.w.x.blocks.d[i]
            k += 1
        }
        i += 1
    }
    g.w.x.blocks.d[k] = j
    i = 0
    g.w.q.n = 0
    while i < g.w.a.n {
        ints_push(g.w.q, g.w.a.d[i])
        i += 1
    }
    vc_give_state(m, g, 0, g.w.x.now.block)
    vc_go(m, g.w.x.now.block, j)
    vc_take_state(g, 0)
    vc_stand(m, g, j)
}

// Every condition holds from now on only for rounds that were not done before
fn vc_only_new(mut m: Ir, mut g: Cfg) {
    let before = lp_sub(m, g, g.w.x.now.done, g.w.x.now.place)
    let e = ve_guard_row(g, 3, 0 - 1, before, 0)
    mut i = 0
    while i < e {
        if g.w.x.gd.d[i] == 0 && g.w.x.gd.d[i + 1] == 0 - 1 { g.w.x.gd.d[i + 1] = e }
        i += GD_ROW()
    }
    i = 0
    while i < g.w.t.count.d[g.w.x.now.r] {
        let b = lp_block(g.w.t, g.w.x.now.r, i)
        if g.w.x.guard.d[b] == 0 - 1 { g.w.x.guard.d[b] = e }
        i += 1
    }
    i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        if g.w.x.kind.d[v] == VK_RED() && g.w.x.wide.d[v] == 0 - 1 { g.w.x.wide.d[v] = e }
        i += 1
    }
}

// The last vector is computed before the loops store anything: behind them it would wait for what they stored last
fn vc_ahead(mut m: Ir, mut g: Cfg) {
    g.w.x.now.place = lp_addi(m, g, g.w.x.now.total, 0 - g.w.x.now.rounds)
    g.w.x.now.wait = true
    vc_body(m, g, 1, g.w.x.now.total, true)
    g.w.x.now.wait = false
    g.w.x.last.n = 0
    mut i = 0
    while i < g.w.x.late.n {
        ints_push(g.w.x.last, g.w.x.late.d[i])
        if i % 5 == 4 { ints_push(g.w.x.last, vc_pointer(m, g, g.w.x.late.d[i - 3])) }
        i += 1
    }
}

fn vc_store_last(mut m: Ir, mut g: Cfg) {
    g.w.x.late.n = 0
    mut i = 0
    while i < g.w.x.last.n {
        if i % 6 == 5 { g.w.x.grp.d[g.w.x.last.d[i - 4] + GR_PTR()] = g.w.x.last.d[i] } else { ints_push(g.w.x.late, g.w.x.last.d[i]) }
        i += 1
    }
    vc_store_all(m, g)
}

// One more vector for the last rounds, which do not fill one
fn vc_tail(mut m: Ir, mut g: Cfg) {
    let from = g.w.x.now.block
    let total = g.w.x.now.total
    if g.w.x.now.last == LV_AHEAD() {
        vc_store_last(m, g)
        g.w.x.now.done = total
        return
    }
    let left = lp_cmp(m, g, C_NE(), g.w.x.now.done, total)
    let a = vc_block(m, g)
    let j = vc_block(m, g)
    lp_branch(m, from, left, a, j)
    vc_join_state(m, g, j, from)
    g.w.a.n = 0
    mut i = 0
    while i < g.w.q.n {
        ints_push(g.w.a, g.w.q.d[i])
        i += 1
    }
    vc_stand(m, g, a)
    g.w.x.now.place = lp_addi(m, g, total, 0 - g.w.x.now.rounds)
    if g.w.x.now.last == LV_MASKED() { vc_only_new(m, g) }
    vc_body(m, g, 1, total, true)
    if g.w.x.now.why != 0 { return }
    g.w.x.now.done = total
    vc_back_together(m, g, j)
    g.w.x.now.done = total
}

// The state of the rows of ve_flags: kept, taken again, and joined at the beginning of block j
fn vc_now(g: Cfg) -> Ints {
    mut s = ints_new(4)
    mut at = 0
    while at < g.w.x.red.n { ints_push(s, g.w.x.red.d[at + RD_NOW()]) ; at += RD_ROW() }
    return s
}
fn vc_now_set(mut g: Cfg, s: Ints) { for i in irange(0, s.n) { g.w.x.red.d[i * RD_ROW() + RD_NOW()] = s.d[i] } }
fn vc_now_phis(mut m: Ir, mut g: Cfg, j: int, from: int, s: Ints) {
    for i in irange(0, s.n) {
        let p = lp_phi(m, j, T_V())
        lp_phi_add(m, p, from, s.d[i])
        g.w.x.red.d[i * RD_ROW() + RD_NOW()] = p
    }
}
fn vc_now_add(mut m: Ir, phis: Ints, from: int, s: Ints) { for i in irange(0, s.n) { lp_phi_add(m, phis.d[i], from, s.d[i]) } }

// ---- vectors of 256 bits on x86-64 ----------------------------------------------------------------------------------------
// May a turn of two vectors do rounds again? Then one turn does what is left of the main loop, and one in front of it lets the loop begin where
// its stores do not cross a border of 32 bytes
fn vc_may_repeat(m: Ir, mut g: Cfg, copies: int) -> bool {
    return copies == 2 && !g.w.x.now.scalar && !vl_any(g) && m.ops.flags[O_NO_RECORDS()] != 0 && g.w.x.now.last == LV_AGAIN() && ve_real(g) == 0 && g.w.x.bad.n == 0 && g.w.x.now.limit >= g.w.v.most
}

// The row in mem of a store that writes the 32 bytes of a turn without a gap, or -1 also when the turn has more to do than to wait for memory
fn vc_even_store(m: Ir, mut g: Cfg) -> int {
    if g.w.x.now.ops > 16 { return 0 - 1 }
    mut i = 0
    while i < g.w.x.mem.n {
        let step = g.w.x.grp.d[g.w.x.mem.d[i + MM_GROUP()] + GR_STEP()]
        if m.ins.op[g.w.x.mem.d[i]] == O_STORE() && step == g.w.x.mem.d[i + MM_SIZE()] && step * g.w.x.now.rounds == 16 { return i }
        i += MM_ROW()
    }
    return 0 - 1
}

// So many turns have to be there for one that is done in front of them: 128 rounds of 8 bytes
fn VC_LONG() -> int { return 32 }

fn vc_first_of(mut m: Ir, mut g: Cfg, i: int) -> int { return lp_addi(m, g, vc_base(m, g, g.w.x.mem.d[i + MM_GROUP()]), g.w.x.mem.d[i + MM_OFF()]) }

// Is it worth while to begin at a border? The loop has to be long, and what is read alone from its array has to lie at a border when the store does:
// otherwise loads cross borders in place of the store. An array that is read at several places crosses them anyway
fn vc_even_when(mut m: Ir, mut g: Cfg, i: int, n: int) -> int {
    let long = lp_cmp(m, g, C_UGE(), g.w.x.now.total, lp_int(m, g, T_I64(), VC_LONG() * n))
    if lp_const_is(m, long, 0) { return long }
    let to = vc_first_of(m, g, i)
    mut off = 0 - 1
    mut j = 0
    while j < g.w.x.mem.n {
        if m.ins.op[g.w.x.mem.d[j]] == O_LOAD() && g.w.x.grp.d[g.w.x.mem.d[j + MM_GROUP()] + GR_LOADS()] == 1 {
            let way = lp_bin(m, g, O_XOR(), T_I64(), vc_first_of(m, g, j), to)
            off = if off < 0 { way } else { lp_bin(m, g, O_OR(), T_I64(), off, way) }
        }
        j += MM_ROW()
    }
    if off < 0 { return long }
    let zero = lp_int(m, g, T_I64(), 0)
    return lp_both(m, g, long, lp_cmp(m, g, C_EQ(), lp_bin(m, g, O_AND(), T_I64(), off, lp_int(m, g, T_I64(), 31)), zero))
}

// A turn from the first round on, and the loop goes on at the first border of 32 bytes behind the first store: 1 round further at least, a turn at most
fn vc_even(mut m: Ir, mut g: Cfg, i: int, copies: int) {
    let from = g.w.x.now.block
    let start = g.w.x.now.done
    let n = copies * g.w.x.now.rounds
    let long = vc_even_when(m, g, i, n)
    if lp_const_is(m, long, 0) { return }
    let a = vc_block(m, g)
    vc_stand(m, g, a)
    let before = vc_now(g)
    g.w.x.now.place = start
    vc_body(m, g, copies, g.w.x.now.total, true)
    if g.w.x.now.why != 0 { return }
    let over = lp_divide(m, g, lp_bin(m, g, O_AND(), T_I64(), vc_first_of(m, g, i), lp_int(m, g, T_I64(), 31)), lp_int(m, g, T_I64(), g.w.x.mem.d[i + MM_SIZE()]))
    let done = lp_sub(m, g, lp_int(m, g, T_I64(), n), over)
    let end = g.w.x.now.block
    let j = vc_block(m, g)
    lp_branch(m, from, long, a, j)
    vc_go(m, end, j)
    let d = lp_phi(m, j, T_I64())
    lp_phi_add(m, d, from, start)
    lp_phi_add(m, d, end, done)
    let after = vc_now(g)
    vc_now_phis(m, g, j, from, before)
    vc_now_add(m, vc_now(g), end, after)
    g.w.x.now.done = d
    vc_stand(m, g, j)
}

// The last `copies` vectors once more, or for the first time, in a block of its own; then on to j
fn vc_repeat(mut m: Ir, mut g: Cfg, copies: int, j: int) -> int {
    let b = vc_block(m, g)
    vc_stand(m, g, b)
    g.w.x.now.place = lp_addi(m, g, g.w.x.now.total, 0 - copies * g.w.x.now.rounds)
    vc_body(m, g, copies, g.w.x.now.total, true)
    if g.w.x.now.why == 0 { vc_go(m, g.w.x.now.block, j) }
    return b
}

// All rounds: in turns of two vectors when there is at least one, otherwise in two vectors that may overlap
fn vc_turns(mut m: Ir, mut g: Cfg, copies: int) {
    let from = g.w.x.now.block
    let total = g.w.x.now.total
    let start = g.w.x.now.done
    let before = vc_now(g)
    let some = lp_cmp(m, g, C_UGE(), total, lp_int(m, g, T_I64(), copies * g.w.x.now.rounds))
    let j = vc_block(m, g)
    let a = vc_block(m, g)
    vc_stand(m, g, a)
    let i = vc_even_store(m, g)
    if i >= 0 { vc_even(m, g, i, copies) }
    if g.w.x.now.why == 0 { vc_stage(m, g, copies, false) }
    if g.w.x.now.why != 0 { return }
    let end = g.w.x.now.block
    let left = lp_cmp(m, g, C_NE(), g.w.x.now.done, total)
    let whole = vc_now(g)
    let one = vc_repeat(m, g, copies, j)
    if g.w.x.now.why != 0 { return }
    let one_end = g.w.x.now.block
    let again = vc_now(g)
    lp_branch(m, end, left, one, j)
    vc_now_set(g, before)
    let few = vc_block(m, g)
    vc_stand(m, g, few)
    g.w.x.now.place = start
    vc_body(m, g, 1, total, true)
    if g.w.x.now.why != 0 { return }
    let more = vc_repeat(m, g, 1, j)
    if g.w.x.now.why != 0 { return }
    vc_go(m, few, more)
    let short = vc_now(g)
    vc_now_phis(m, g, j, end, whole)
    vc_now_add(m, vc_now(g), one_end, again)
    vc_now_add(m, vc_now(g), g.w.x.now.block, short)
    lp_branch(m, from, some, a, few)
    // The join stands behind everything that leads to it
    mut k = 0
    for x in irange(0, g.w.x.blocks.n) { if g.w.x.blocks.d[x] != j { g.w.x.blocks.d[k] = g.w.x.blocks.d[x] ; k += 1 } }
    g.w.x.blocks.d[k] = j
    g.w.x.now.done = total
    vc_stand(m, g, j)
}

// Processors have fewer units for divisions and roots than for the rest, and give an instruction its unit early: when all of one vector stands in
// front of all of the next one, the instructions wait for each other. The instructions of the second copy (behind `half`, up to `end`) are put
// between those of the first (behind `front`), each as early as its operands and the order of memory allow
fn vc_weave(mut m: Ir, mut g: Cfg, b: int, front: int, half: int, end: int) {
    if half < 0 || half == front || end == half { return }
    // The numbers of the first copy: position + 1; its last access to memory and its last store
    mut n = 0
    mut stores = 0
    mut access = 0
    mut an = if front < 0 { m.blk.first[b] } else { m.ins.nx[front] }
    // The phis stand at the beginning of the block and stay there
    while lp_is_phi(m, an) { if an == half { return } ; an = m.ins.nx[an] }
    mut v = an
    mut more = true
    while more {
        n += 1
        lp_is(g, v, n)
        let flags = m.ops.flags[m.ins.op[v]]
        if (flags & OF_WRITE()) != 0 { stores = n }
        if (flags & (OF_READ() + OF_WRITE())) != 0 { access = n }
        if (lp_effect(m, v) & EF_BARRIER()) != 0 { return }
        more = v != half
        v = m.ins.nx[v]
    }
    mut at = 0                          // instructions of the first copy in front of `an`
    v = m.ins.nx[half]
    more = true
    while more && at < n {
        let next = m.ins.nx[v]
        more = v != end
        let op = m.ins.op[v]
        let flags = m.ops.flags[op]
        if (lp_effect(m, v) & EF_BARRIER()) != 0 || op == O_PHI() { return }
        // The further results of a load follow it directly
        mut to = if op == O_PROJ() { at } else { at + 1 }
        for i in irange(0, n_uses(m, v)) {
            let u = use_at(m, v, i)
            if u >= 0 { if lp_known(g, u) { to = max2(to, lp_got(g, u)) } }
        }
        // Only a plain read, and only when no earlier copy of this turn writes what it reads. A store passes the first
        // copy only when it does not write what that one touches either, otherwise it stays behind all of it. The load of a record may read a field that an earlier copy writes, but then nobody
        // uses it. Only for x86-64, where it has been tried
        let plain = op == O_LOAD() || (op == O_LOADN() && m.ops.flags[O_NO_RECORDS()] != 0)
        if (flags & OF_READ()) != 0 && (!plain || g.w.x.now.pass == 0) { to = max2(to, stores) }
        if (flags & OF_WRITE()) != 0 && (op != O_STORE() || g.w.x.now.pass < 2) { to = max2(to, access) }
        while at < n && (at < to || m.ins.op[an] == O_PROJ()) {
            at += 1
            an = m.ins.nx[an]
        }
        if at < n {
            ins_unlink(m, v)
            ins_link_before(m, v, an)
        }
        v = next
    }
}
