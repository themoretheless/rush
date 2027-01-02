// Vector code for the plan of opt_vec.r.
//
// Everything is written into blocks that are not part of the function yet; vc_connect in opt_vec.r puts
// them in when all of it has worked. now.block is the block in work, new instructions go to its end.

fn VC_16B() -> int { return 0 }
fn VC_8H() -> int { return 1 }
fn VC_4S() -> int { return 2 }
fn VC_2D() -> int { return 3 }
fn vc_shape(bits: int) -> int { if bits == 8 { return 0 } ; if bits == 16 { return 1 } ; if bits == 32 { return 2 } ; return 3 }

fn vc_op(mut m: Ir, g: Cfg, op: int, shape: int, a: int, b: int, c: int, x: int) -> int {
    return lp_put(m, g, ins_free(m, op, T_V(), a, b, c, x, shape))
}
fn vc_op1(mut m: Ir, g: Cfg, op: int, shape: int, a: int) -> int { return vc_op(m, g, op, shape, a, 0 - 1, 0 - 1, 0) }
fn vc_op2(mut m: Ir, g: Cfg, op: int, shape: int, a: int, b: int) -> int { return vc_op(m, g, op, shape, a, b, 0 - 1, 0) }

fn vc_fail(mut g: Cfg) -> int {
    ve_no(g, NO_CODE())
    return 0
}

// ---- blocks ------------------------------------------------------------------------------------
fn vc_block(mut m: Ir, mut g: Cfg) -> int {
    let b = blk_new(m)
    lp_sync(g, m)
    g.w.t.of.d[b] = g.w.t.up.d[g.w.x.now.r]
    ints_push(g.w.x.blocks, b)
    ins_link_last(m, ins_free(m, O_UNREACH(), T_NONE(), 0 - 1, 0 - 1, 0 - 1, 0, 0), b)
    return b
}

fn vc_stand(mut m: Ir, mut g: Cfg, b: int) {
    g.w.x.now.block = b
    lp_at_end(g, m, b)
}

fn vc_go(mut m: Ir, from: int, to: int) {
    ins_remove(m, m.blk.last[from])
    lp_jmp(m, from, to)
}

// ---- what does not change in the loop --------------------------------------------------------------
// All lanes equal to the scalar v
fn vc_splat(mut m: Ir, mut g: Cfg, v: int, w: int) -> int {
    mut i = 0
    while i < g.w.x.fix.n {
        if g.w.x.fix.d[i] == v && g.w.x.fix.d[i + 1] == w { return g.w.x.fix.d[i + 2] }
        i += 3
    }
    let back = g.w.at
    lp_at_end(g, m, g.w.x.now.front)
    let wide = if w == 64 && m.ins.ty[v] == T_I32() { lp_un(m, g, O_SEXT(), T_I64(), v) } else { v }
    let s = vc_op1(m, g, O_VSPLAT(), vc_shape(w), wide)
    g.w.at = back
    vc_fix(g, v, w, s)
    return s
}

fn vc_fix(mut g: Cfg, v: int, w: int, reg: int) {
    ints_push(g.w.x.fix, v)
    ints_push(g.w.x.fix, w)
    ints_push(g.w.x.fix, reg)
}

// A constant in the block for what does not change
fn vc_int(mut m: Ir, mut g: Cfg, ty: int, x: int) -> int {
    let back = g.w.at
    lp_at_end(g, m, g.w.x.now.front)
    let c = lp_int(m, g, ty, x)
    g.w.at = back
    return c
}

fn vc_same(mut m: Ir, mut g: Cfg, x: int, w: int) -> int {
    let c = vc_int(m, g, if w == 64 { T_I64() } else { T_I32() }, x)
    return vc_splat(m, g, c, w)
}

// Lanes 0, step, 2 * step ...
fn vc_steps(mut m: Ir, mut g: Cfg, w: int, step: int) -> int {
    let mask = if w == 64 { 0 - 1 } else { (1 << w) - 1 }
    mut low = 0
    mut high = 0
    mut i = 0
    while i < 64 / w {
        low = low + (((step * i) & mask) << (w * i))
        high = high + (((step * (i + 64 / w)) & mask) << (w * i))
        i += 1
    }
    let back = g.w.at
    lp_at_end(g, m, g.w.x.now.front)
    let both = vc_op1(m, g, O_VSPLAT(), VC_2D(), lp_int(m, g, T_I64(), low))
    let v = vc_op(m, g, O_VINS(), VC_2D(), both, lp_int(m, g, T_I64(), high), 0 - 1, 1)
    g.w.at = back
    return v
}

// The mask of a truth value that does not change
fn vc_same_mask(mut m: Ir, mut g: Cfg, c: int, w: int) -> int {
    if lp_is_const(m, c) { return vc_same(m, g, if m.ins.x[c] != 0 { 0 - 1 } else { 0 }, w) }
    mut i = 0
    while i < g.w.x.fix.n {
        if g.w.x.fix.d[i] == c && g.w.x.fix.d[i + 1] == w + 1 { return g.w.x.fix.d[i + 2] }
        i += 3
    }
    let back = g.w.at
    lp_at_end(g, m, g.w.x.now.front)
    let ty = if w == 64 { T_I64() } else { T_I32() }
    let on = lp_cmp(m, g, C_NE(), c, lp_int(m, g, m.ins.ty[c], 0))
    let s = vc_op1(m, g, O_VSPLAT(), vc_shape(w), lp_select(m, g, on, lp_int(m, g, ty, 0 - 1), lp_int(m, g, ty, 0)))
    g.w.at = back
    vc_fix(g, c, w + 1, s)
    return s
}

// ---- registers of a value ------------------------------------------------------------------------------
// For every value and lane width the registers of the vector in work are found through alt: rows of
// (bits, place in parts, next row). Truth values of numbers are kept under bits + 1.
fn vc_count(g: Cfg, w: int) -> int { return g.w.x.now.rounds * w / 128 }

fn vc_find(g: Cfg, v: int, key: int) -> int {
    if g.w.x.hmark.d[v] != g.w.x.htick { return 0 - 1 }
    mut i = g.w.x.have.d[v]
    while i >= 0 {
        if g.w.x.alt.d[i] == key { return g.w.x.alt.d[i + 1] }
        i = g.w.x.alt.d[i + 2]
    }
    return 0 - 1
}

fn vc_new(mut g: Cfg, n: int) -> int {
    let at = g.w.x.parts.n
    mut i = 0
    while i < n {
        ints_push(g.w.x.parts, 0)
        i += 1
    }
    return at
}

fn vc_set(mut g: Cfg, v: int, key: int, place: int) {
    let old = if g.w.x.hmark.d[v] == g.w.x.htick { g.w.x.have.d[v] } else { 0 - 1 }
    g.w.x.have.d[v] = g.w.x.alt.n
    g.w.x.hmark.d[v] = g.w.x.htick
    ints_push(g.w.x.alt, key)
    ints_push(g.w.x.alt, place)
    ints_push(g.w.x.alt, old)
}

// Registers with lanes of w bits from registers with lanes of twice the width: O_VUZP1 takes the lower halves of the
// wide lanes, O_VUZP2 the upper ones
fn vc_halve(mut m: Ir, mut g: Cfg, from: int, w: int, op: int) -> int {
    let n = vc_count(g, w)
    let to = vc_new(g, n)
    if n == 0 { return vc_fail(g) }
    mut j = 0
    while j < n {
        g.w.x.parts.d[to + j] = vc_op2(m, g, op, vc_shape(w), g.w.x.parts.d[from + 2 * j], g.w.x.parts.d[from + 2 * j + 1])
        j += 1
    }
    return to
}

fn vc_double(mut m: Ir, mut g: Cfg, from: int, w: int, signed: bool) -> int {
    let n = vc_count(g, w)
    let to = vc_new(g, n)
    let op = if signed { O_VSXTL() } else { O_VUXTL() }
    mut j = 0
    while j < n {
        g.w.x.parts.d[to + j] = vc_op(m, g, op, vc_shape(w / 2), g.w.x.parts.d[from + j / 2], 0 - 1, 0 - 1, j & 1)
        j += 1
    }
    return to
}

// Place of the registers of v with lanes of w bits
fn vc_regs(mut m: Ir, mut g: Cfg, v: int, w: int) -> int {
    let at = vc_find(g, v, w)
    if at >= 0 { return at }
    let own = g.w.x.wide.d[v]
    mut to = 0
    if own == w {
        if g.w.x.kind.d[v] == VK_IV() { to = vc_counter(m, g, v, w) }
        else if g.w.x.row.d[v] < 0 - 1 { to = vc_condition(m, g, 0 - 2 - g.w.x.row.d[v], w) }
        else { return vc_fail(g) }
    } else if own < w && own > 0 {
        to = vc_double(m, g, vc_regs(m, g, v, w / 2), w, g.w.x.kind.d[v] == VK_BIT() || ve_signed(m, g, v, own))
    } else if own > w {
        to = vc_halve(m, g, vc_regs(m, g, v, w * 2), w, O_VUZP1())
    } else {
        return vc_fail(g)
    }
    vc_set(g, v, w, to)
    return to
}

// Register j of the number v
fn vc_reg(mut m: Ir, mut g: Cfg, v: int, w: int, j: int) -> int {
    if !ve_inside(g, v) { return vc_splat(m, g, v, w) }
    let at = vc_regs(m, g, v, w)
    if g.w.x.now.why != 0 { return 0 }
    let x = g.w.x.parts.d[at + j]
    if g.w.x.kind.d[v] == VK_BIT() { return vc_op2(m, g, O_VAND(), VC_16B(), x, vc_same(m, g, 1, w)) }
    return x
}

// Place of the masks of a number: lanes that are not zero
fn vc_truth(mut m: Ir, mut g: Cfg, v: int, w: int) -> int {
    let at = vc_find(g, v, w + 1)
    if at >= 0 { return at }
    let own = g.w.x.wide.d[v]
    mut to = 0
    if own == w {
        let n = vc_count(g, w)
        to = vc_new(g, n)
        mut j = 0
        while j < n {
            let x = vc_reg(m, g, v, w, j)
            g.w.x.parts.d[to + j] = vc_op2(m, g, O_VCMHI(), vc_shape(w), x, vc_same(m, g, 0, w))
            j += 1
        }
    } else if own < w {
        to = vc_double(m, g, vc_truth(m, g, v, w / 2), w, true)
    } else {
        to = vc_halve(m, g, vc_truth(m, g, v, w * 2), w, O_VUZP1())
    }
    vc_set(g, v, w + 1, to)
    return to
}

// Register j of the mask of the truth value v
fn vc_mask(mut m: Ir, mut g: Cfg, v: int, w: int, j: int) -> int {
    if !ve_inside(g, v) { return vc_same_mask(m, g, v, w) }
    let at = if g.w.x.kind.d[v] == VK_BIT() { vc_regs(m, g, v, w) } else { vc_truth(m, g, v, w) }
    if g.w.x.now.why != 0 { return 0 }
    return g.w.x.parts.d[at + j]
}

// Register j of the mask of condition e, a row of gd
fn vc_guard(mut m: Ir, mut g: Cfg, e: int, w: int, j: int) -> int {
    mut v = g.w.x.gd.d[e + 4]
    if v < 0 {
        // A value that stands for the condition, so that its registers are found like all others
        v = ins_free(m, O_UNDEF(), T_I32(), 0 - 1, 0 - 1, 0 - 1, 0, 0)
        ve_room(g, m)
        ve_enter(g, v, VK_BIT())
        g.w.x.wide.d[v] = ve_guard_width(m, g, e)
        g.w.x.row.d[v] = 0 - 2 - e
        g.w.x.gd.d[e + 4] = v
    }
    return vc_mask(m, g, v, w, j)
}

fn vc_condition(mut m: Ir, mut g: Cfg, e: int, w: int) -> int {
    let n = vc_count(g, w)
    let kind = g.w.x.gd.d[e]
    let a = g.w.x.gd.d[e + 1]
    let b = g.w.x.gd.d[e + 2]
    let to = vc_new(g, n)
    mut j = 0
    while j < n {
        mut x = 0
        if kind == 3 {
            x = vc_op2(m, g, O_VCMHS(), vc_shape(w), vc_steps(m, g, w, 1), vc_op1(m, g, O_VSPLAT(), vc_shape(w), b))
        } else if kind == 0 {
            x = vc_mask(m, g, b, w, j)
            if g.w.x.gd.d[e + 3] == 0 { x = vc_op1(m, g, O_VNOT(), VC_16B(), x) }
            if a >= 0 { x = vc_op2(m, g, O_VAND(), VC_16B(), vc_guard(m, g, a, w, j), x) }
        } else {
            let y = vc_guard(m, g, a, w, j)
            x = vc_op2(m, g, if kind == 1 { O_VOR() } else { O_VAND() }, VC_16B(), y, vc_guard(m, g, b, w, j))
        }
        g.w.x.parts.d[to + j] = x
        j += 1
    }
    return to
}

// ---- counters held in vectors --------------------------------------------------------------------------------
// ivs: rows (counter, bits, phi, step, vector that is a multiple of four vectors behind the phi, that multiple)
fn IV_ROW() -> int { return 6 }
fn vc_counter(mut m: Ir, mut g: Cfg, v: int, w: int) -> int {
    lp_iv(m, g, g.w.x.now.r, v)
    let step = g.w.v.step
    if w == 64 && ve_flagged(m) && !g.w.x.now.scalar {
        let n = vc_count(g, 64)
        let to = vc_new(g, n)
        for j in irange(0, n) { g.w.x.parts.d[to + j] = vc_pair_counter(m, g, v, j, false) }
        return to
    }
    mut i = 0
    while i < g.w.x.ivs.n && !(g.w.x.ivs.d[i] == v && g.w.x.ivs.d[i + 1] == w) { i += IV_ROW() }
    if i == g.w.x.ivs.n {
        ints_push(g.w.x.ivs, v)
        ints_push(g.w.x.ivs, w)
        ints_push(g.w.x.ivs, vc_counter_new(m, g, v, w, step))
        ints_push(g.w.x.ivs, step)
        ints_push(g.w.x.ivs, g.w.x.ivs.d[i + 2])
        ints_push(g.w.x.ivs, 0)
    }
    let base = g.w.x.ivs.d[i + 2]
    let n = vc_count(g, w)
    let to = vc_new(g, n)
    mut j = 0
    while j < n {
        let each = 128 / w * step
        let nth = g.w.x.now.copy * n + j
        let far = nth * each
        if g.w.x.now.copies * n >= 16 {
            // As many constants would take all registers: every fourth vector comes from the fourth in front of it, the others from that one
            while g.w.x.ivs.d[i + 5] < nth / 4 {
                g.w.x.ivs.d[i + 4] = vc_op2(m, g, O_VADD(), vc_shape(w), g.w.x.ivs.d[i + 4], vc_same(m, g, 4 * each, w))
                g.w.x.ivs.d[i + 5] += 1
            }
            let near = g.w.x.ivs.d[i + 4]
            g.w.x.parts.d[to + j] = if nth % 4 == 0 { near } else { vc_op2(m, g, O_VADD(), vc_shape(w), near, vc_same(m, g, nth % 4 * each, w)) }
            j += 1
            continue
        }
        g.w.x.parts.d[to + j] = if far == 0 { base } else { vc_op2(m, g, O_VADD(), vc_shape(w), base, vc_same(m, g, far, w)) }
        j += 1
    }
    return to
}

fn vc_counter_new(mut m: Ir, mut g: Cfg, v: int, w: int, step: int) -> int {
    let back = g.w.at
    let from = g.w.x.now.enter
    lp_at_end(g, m, from)
    let start = lp_phi_of(m, v, g.w.t.pre.d[g.w.x.now.r])
    let here = lp_add(m, g, start, lp_muli(m, g, g.w.x.now.place, step))
    let first = vc_op2(m, g, O_VADD(), vc_shape(w), vc_op1(m, g, O_VSPLAT(), vc_shape(w), here), vc_steps(m, g, w, step))
    g.w.at = back
    if g.w.x.now.head == from { return first }
    let p = lp_phi(m, g.w.x.now.head, T_V())
    lp_phi_add(m, p, from, first)
    return p
}

// f64(j) of a 64-bit counter: count in floats to avoid repeated conversions. Every number up to 2^53 is
// exact as a float; vec_loop asks in front of the loop whether the counter stays below 2^52 (vc_float_fits)
fn VC_FLOATS() -> int { return 1 << 52 }
fn vc_is_float_counter(m: Ir, g: Cfg, v: int) -> bool {
    if g.w.x.now.scalar || m.ins.op[v] != O_SITOF() || m.ins.ty[v] != T_F64() { return false }
    let a = m.ins.a[v]
    return ve_kind(g, a) == VK_IV() && m.ins.ty[a] == T_I64()
}

fn vc_float_of(mut m: Ir, g: Cfg, x: int) -> int { return lp_put(m, g, ins_free(m, O_SITOF(), T_F64(), x, 0 - 1, 0 - 1, 0, T_I64())) }
fn vc_same_float(mut m: Ir, mut g: Cfg, x: int) -> int {
    let c = vc_int(m, g, T_I64(), x)
    // Kept under the number itself, with a width that no vector has
    mut i = 0
    while i < g.w.x.fix.n {
        if g.w.x.fix.d[i] == c && g.w.x.fix.d[i + 1] == 63 { return g.w.x.fix.d[i + 2] }
        i += 3
    }
    let back = g.w.at
    lp_at_end(g, m, g.w.x.now.front)
    let s = vc_op1(m, g, O_VSPLAT(), VC_2D(), vc_float_of(m, g, c))
    g.w.at = back
    vc_fix(g, c, 63, s)
    return s
}

// Vector j of the counter v, as floats or as numbers of 64 bits. Even and odd vectors of a turn have a phi each, so that both become one register
// of 256 bits. Rows of ivs with a sign in place of the bits, 65 and 66 for floats, 67 and 68 for numbers: (counter, sign, phi, step, vector now, its number)
fn vc_pair_counter(mut m: Ir, mut g: Cfg, v: int, j: int, real: bool) -> int {
    lp_iv(m, g, g.w.x.now.r, v)
    let step = g.w.v.step
    let nth = g.w.x.now.copy * vc_count(g, 64) + j
    let odd = nth & 1
    let sign = if real { 65 } else { 67 } + odd
    let sum = if real { O_VFADD() } else { O_VADD() }
    mut i = 0
    while i < g.w.x.ivs.n && !(g.w.x.ivs.d[i] == v && g.w.x.ivs.d[i + 1] == sign) { i += IV_ROW() }
    if i == g.w.x.ivs.n {
        let back = g.w.at
        let from = g.w.x.now.enter
        lp_at_end(g, m, g.w.x.now.front)
        mut steps = 0
        if real {
            let near = vc_op1(m, g, O_VSPLAT(), VC_2D(), vc_float_of(m, g, lp_int(m, g, T_I64(), 0)))
            steps = vc_op(m, g, O_VINS(), VC_2D(), near, vc_float_of(m, g, lp_int(m, g, T_I64(), step)), 0 - 1, 1)
        } else {
            steps = vc_steps(m, g, 64, step)
        }
        lp_at_end(g, m, from)
        let start = lp_phi_of(m, v, g.w.t.pre.d[g.w.x.now.r])
        let here = lp_addi(m, g, lp_add(m, g, start, lp_muli(m, g, g.w.x.now.place, step)), 2 * odd * step)
        mut p = vc_op2(m, g, sum, VC_2D(), vc_op1(m, g, O_VSPLAT(), VC_2D(), if real { vc_float_of(m, g, here) } else { here }), steps)
        g.w.at = back
        if g.w.x.now.head != from {
            let first = p
            p = lp_phi(m, g.w.x.now.head, T_V())
            lp_phi_add(m, p, from, first)
        }
        ints_push(g.w.x.ivs, v)
        ints_push(g.w.x.ivs, sign)
        ints_push(g.w.x.ivs, p)
        ints_push(g.w.x.ivs, step)
        ints_push(g.w.x.ivs, p)
        ints_push(g.w.x.ivs, odd)
    }
    while g.w.x.ivs.d[i + 5] < nth {
        g.w.x.ivs.d[i + 4] = vc_op2(m, g, sum, VC_2D(), g.w.x.ivs.d[i + 4], vc_pair_same(m, g, 4 * step, real))
        g.w.x.ivs.d[i + 5] += 2
    }
    return g.w.x.ivs.d[i + 4]
}

fn vc_pair_same(mut m: Ir, mut g: Cfg, x: int, real: bool) -> int { return if real { vc_same_float(m, g, x) } else { vc_same(m, g, x, 64) } }

// The counter one turn of n rounds further
fn vc_pair_next(mut m: Ir, mut g: Cfg, i: int, n: int) -> int {
    let real = g.w.x.ivs.d[i + 1] < 67
    let odd = g.w.x.ivs.d[i + 1] - if real { 65 } else { 67 }
    let left = n - 2 * (g.w.x.ivs.d[i + 5] - odd)
    return vc_op2(m, g, if real { O_VFADD() } else { O_VADD() }, VC_2D(), g.w.x.ivs.d[i + 4], vc_pair_same(m, g, left * g.w.x.ivs.d[i + 3], real))
}

// Whether all counters that become floats stay between -2^52 and 2^52, joined with ok
fn vc_float_fits(mut m: Ir, mut g: Cfg, r: int, ok0: int) -> int {
    mut ok = ok0
    mut last = 0 - 1
    for i in irange(0, g.w.x.list.n) {
        let v = g.w.x.list.d[i]
        if !vc_is_float_counter(m, g, v) { continue }
        let a = m.ins.a[v]
        if a == last { continue }
        last = a
        if lp_iv(m, g, r, a) != 1 { return lp_int(m, g, T_I32(), 0) }
        let step = g.w.v.step
        // Endpoints alone miss counters whose step times the trip count
        // wraps. Bound the total distance before forming the endpoint.
        if step < 0 - VC_FLOATS() || step > VC_FLOATS() { return lp_int(m, g, T_I32(), 0) }
        if step != 0 {
            let span = 2 * VC_FLOATS() / max2(step, 0 - step)
            ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULE(), g.w.x.now.trip, lp_int(m, g, T_I64(), span)))
        }
        let start = lp_addi(m, g, lp_phi_of(m, a, g.w.t.pre.d[r]), VC_FLOATS())
        let end = lp_add(m, g, start, lp_muli(m, g, g.w.x.now.trip, step))
        let most = lp_int(m, g, T_I64(), 2 * VC_FLOATS())
        ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULE(), start, most))
        ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULE(), end, most))
    }
    return ok
}

// ---- memory -----------------------------------------------------------------------------------------------------
fn vc_base(mut m: Ir, mut g: Cfg, at: int) -> int {
    if g.w.x.grp.d[at + GR_BASE()] >= 0 { return g.w.x.grp.d[at + GR_BASE()] }
    let back = g.w.at
    lp_at_end(g, m, g.w.x.now.front)
    let v = lp_make(m, g, g.w.x.grp.d[at + GR_FIRST()])
    g.w.at = back
    g.w.x.grp.d[at + GR_BASE()] = v
    return v
}

// Three pointers and more that move alike take a register each and one more for what they start from. On x86-64 an address adds a counter for nothing
fn vc_one_counter(m: Ir, g: Cfg) -> bool {
    if m.ops.flags[O_NO_RECORDS()] == 0 || g.w.x.grp.n < 3 * GR_ROW() { return false }
    let step = g.w.x.grp.d[GR_STEP()]
    mut i = 0
    while i < g.w.x.grp.n {
        if g.w.x.grp.d[i + GR_STEP()] != step { return false }
        i += GR_ROW()
    }
    return step != 0
}

// The address of the group in the first round of this turn of the vector loop
fn vc_pointer(mut m: Ir, mut g: Cfg, at: int) -> int {
    if g.w.x.grp.d[at + GR_PTR()] >= 0 { return g.w.x.grp.d[at + GR_PTR()] }
    let back = g.w.at
    let from = g.w.x.now.enter
    let base = vc_base(m, g, at)
    lp_at_end(g, m, from)
    if g.w.x.now.head != from && vc_one_counter(m, g) {
        let h = g.w.x.now.head
        if g.w.x.now.along < 0 {
            let far = lp_muli(m, g, g.w.x.now.place, g.w.x.grp.d[at + GR_STEP()])
            g.w.x.now.along = lp_phi(m, h, T_I64())
            lp_phi_add(m, g.w.x.now.along, from, far)
        }
        g.w.at = m.blk.first[h]
        while lp_is_phi(m, g.w.at) { g.w.at = m.ins.nx[g.w.at] }
        let p = lp_add(m, g, base, g.w.x.now.along)
        g.w.at = back
        g.w.x.grp.d[at + GR_PTR()] = p
        return p
    }
    let first = lp_add(m, g, base, lp_muli(m, g, g.w.x.now.place, g.w.x.grp.d[at + GR_STEP()]))
    g.w.at = back
    mut p = first
    if g.w.x.now.head != from {
        p = lp_phi(m, g.w.x.now.head, T_I64())
        lp_phi_add(m, p, from, first)
    }
    g.w.x.grp.d[at + GR_PTR()] = p
    return p
}

// What `nt` says about one element is not true for its neighbours
fn vc_flags(m: Ir, v: int) -> int { return M_V() + (m.ins.k[v] & bor(MF_RO(), MF_ANY())) + (lp_mem_tag(m, v) << 16) }

// Under a condition, or in a turn that can be left in the middle, a vector reads places that the loop itself does not reach, and with a
// step of two elements it reads what lies between. They exist, but maybe nobody has written them; no lane of them is used
fn vc_ahead_of(m: Ir, g: Cfg, v: int) -> int {
    if g.w.x.guard.d[m.ins.blk[v]] != 0 - 1 || g.w.x.bad.n > 0 { return MF_ANY() }
    let step = g.w.x.grp.d[g.w.x.mem.d[g.w.x.row.d[v] + MM_GROUP()] + GR_STEP()]
    let size = lp_mem_size(lp_mem_fmt(m, v))
    return if step != size && step != 0 - size && step != 0 { MF_ANY() } else { 0 }
}

fn vc_get(mut m: Ir, mut g: Cfg, v: int, at: int, off: int) -> int {
    let p = vc_pointer(m, g, at)
    m.pos = m.ins.pos[v]
    return lp_put(m, g, ins_free(m, O_LOAD(), T_V(), p, 0 - 1, 0 - 1, off, bor(vc_flags(m, v), vc_ahead_of(m, g, v))))
}
fn vc_put(mut m: Ir, mut g: Cfg, v: int, at: int, off: int, x: int) {
    let p = vc_pointer(m, g, at)
    m.pos = m.ins.pos[v]
    lp_put(m, g, ins_free(m, O_STORE(), T_NONE(), p, 0 - 1, x, off, vc_flags(m, v)))
}

// Lanes in the opposite order
fn vc_turned(mut m: Ir, mut g: Cfg, x: int, w: int) -> int {
    let y = if w == 64 { x } else { vc_op(m, g, O_VREV(), vc_shape(w), x, 0 - 1, 0 - 1, 64) }
    return vc_op(m, g, O_VEXTQ(), VC_16B(), y, y, 0 - 1, 8)
}

// Offset of register j of access i from the address of its group
fn vc_place(g: Cfg, i: int, j: int) -> int {
    let step = g.w.x.grp.d[g.w.x.mem.d[i + MM_GROUP()] + GR_STEP()]
    let size = g.w.x.mem.d[i + MM_SIZE()]
    let first = g.w.x.mem.d[i + MM_OFF()] + step * (g.w.x.now.copy * g.w.x.now.rounds)
    if step < 0 { return first - 16 * (j + 1) + size }
    return first + 16 * j
}

fn vc_load(mut m: Ir, mut g: Cfg, v: int) -> int {
    let i = g.w.x.row.d[v]
    let at = g.w.x.mem.d[i + MM_GROUP()]
    let size = g.w.x.mem.d[i + MM_SIZE()]
    let step = g.w.x.grp.d[at + GR_STEP()]
    let w = size * 8
    let n = vc_count(g, w)
    let to = vc_new(g, n)
    mut raw = 0
    if step == 0 { raw = vc_fixed_load(m, g, v, i) }
    if step == 2 * size { raw = vc_load_pairs(m, g, v, i, n) }
    let records = ve_records(g, i)
    if records > 0 {
        raw = vc_load_records(m, g, v, i, n) + ve_field(g, i)
        for q in irange(0, n) { g.w.x.parts.d[to + q] = g.w.x.parts.d[raw + q * records] }
        if ve_is_part(m, g, i) {
            // Its bits go to the upper end of the lane and come back with zeros or with the sign
            let f = lp_mem_fmt(m, v)
            let over = w - lp_mem_size(f) * 8
            let up = over - g.w.x.mem.d[i + MM_PART()] * 8
            for q in irange(0, n) {
                mut y = g.w.x.parts.d[to + q]
                if up > 0 { y = vc_op(m, g, O_VSHL(), vc_shape(w), y, 0 - 1, 0 - 1, up) }
                g.w.x.parts.d[to + q] = vc_op(m, g, if f == M_I8() || f == M_I16() || f == M_I32() { O_VSAR() } else { O_VSHR() }, vc_shape(w), y, 0 - 1, 0 - 1, over)
            }
        }
        return to
    }
    mut j = 0
    while j < n {
        mut x = raw
        if step == size {
            x = vc_get(m, g, v, at, vc_place(g, i, j))
        } else if step == 0 - size {
            x = vc_turned(m, g, vc_get(m, g, v, at, vc_place(g, i, j)), w)
        } else if step != 0 {
            x = vc_op2(m, g, if ve_half(g, i) == 0 { O_VUZP1() } else { O_VUZP2() }, vc_shape(w), g.w.x.parts.d[raw + 2 * j], g.w.x.parts.d[raw + 2 * j + 1])
        }
        g.w.x.parts.d[to + j] = x
        j += 1
    }
    return to
}

// A cell that the loop does not change, now that the tests in front have passed
fn vc_fixed_load(mut m: Ir, mut g: Cfg, v: int, i: int) -> int {
    mut k = 0
    while k < g.w.x.fix.n {
        if g.w.x.fix.d[k] == v { return g.w.x.fix.d[k + 2] }
        k += 3
    }
    let base = vc_base(m, g, g.w.x.mem.d[i + MM_GROUP()])
    let back = g.w.at
    lp_at_end(g, m, g.w.x.now.front)
    let x = lp_put(m, g, ins_free(m, O_LOAD(), m.ins.ty[v], base, 0 - 1, 0 - 1, g.w.x.mem.d[i + MM_OFF()], bor(m.ins.k[v] & (0 - 241), vc_ahead_of(m, g, v))))
    let s = vc_op1(m, g, O_VSPLAT(), vc_shape(g.w.x.mem.d[i + MM_SIZE()] * 8), x)
    g.w.at = back
    vc_fix(g, v, 0, s)
    return s
}

// The 2 * n registers around a pair; the other half finds them again when nothing in the group is stored
fn vc_load_pairs(mut m: Ir, mut g: Cfg, v: int, i: int, n: int) -> int {
    let at = g.w.x.mem.d[i + MM_GROUP()]
    let other = ve_partner(m, g, i)
    if other >= 0 && g.w.x.grp.d[at + GR_STORES()] == 0 { if g.w.x.mem.d[other + MM_MARK()] == g.w.x.htick { return g.w.x.mem.d[other + MM_RAW()] } }
    let raw = vc_new(g, 2 * n)
    let low = 0 - ve_half(g, i) * g.w.x.mem.d[i + MM_SIZE()]
    mut j = 0
    while j < 2 * n {
        g.w.x.parts.d[raw + j] = vc_get(m, g, v, at, vc_place(g, i, j) + low)
        j += 1
    }
    g.w.x.mem.d[i + MM_RAW()] = raw
    g.w.x.mem.d[i + MM_MARK()] = g.w.x.htick
    return raw
}

// n times the vectors of a record, one for each number. The other loads of the record find them again as long as nothing in the group is stored
fn vc_load_records(mut m: Ir, mut g: Cfg, v: int, i: int, n: int) -> int {
    let k = ve_records(g, i)
    let at = g.w.x.mem.d[i + MM_GROUP()]
    for f in irange(0, k) {
        let other = ve_same_record(m, g, i, f)
        if other >= 0 { if g.w.x.mem.d[other + MM_MARK()] == g.w.x.htick { return g.w.x.mem.d[other + MM_RAW()] } }
    }
    let raw = vc_new(g, k * n)
    let p = vc_pointer(m, g, at)
    let low = vc_place(g, i, 0) - ve_field(g, i) * g.w.x.mem.d[i + MM_SIZE()]
    for j in irange(0, n) {
        let from = lp_addi(m, g, p, low + 16 * k * j)
        m.pos = m.ins.pos[v]
        let x = lp_put(m, g, ins_free(m, O_LOADN(), T_V(), from, 0 - 1, 0 - 1, k, vc_shape(g.w.x.mem.d[i + MM_SIZE()] * 8) + MF_ANY()))
        g.w.x.parts.d[raw + k * j] = x
        for f in irange(1, k) { g.w.x.parts.d[raw + k * j + f] = lp_put(m, g, ins_free(m, O_PROJ(), T_V(), x, 0 - 1, 0 - 1, f, 0)) }
    }
    g.w.x.mem.d[i + MM_RAW()] = raw
    g.w.x.mem.d[i + MM_MARK()] = g.w.x.htick
    return raw
}

// The stores of a record are done together where the last of them stands. In g.w.x.late such a row has the operands of the
// instruction in m.pool instead of a register, the address still open, and -2 - the number of vectors as mask
fn vc_store_records(mut m: Ir, mut g: Cfg, v: int, i: int, n: int) {
    let k = ve_records(g, i)
    let at = g.w.x.mem.d[i + MM_GROUP()]
    let size = g.w.x.mem.d[i + MM_SIZE()]
    for f in irange(0, k) { if ve_same_record(m, g, i, f) > i { return } }
    let low = vc_place(g, i, 0) - ve_field(g, i) * size
    for j in irange(0, n) {
        let of = vc_new(g, k)
        for f in irange(0, k) {
            let x = vc_reg(m, g, m.ins.c[g.w.x.mem.d[ve_same_record(m, g, i, f)]], size * 8, j)
            g.w.x.parts.d[of + f] = x
        }
        let args = m.pool.n
        ints_push(m.pool, 0)
        for f in irange(0, k) { ints_push(m.pool, g.w.x.parts.d[of + f]) }
        vc_store_later(m, g, v, at, low + 16 * k * j, args, 0 - 2 - k)
    }
    mut j = 0
    while j < g.w.x.mem.n {
        if g.w.x.mem.d[j + MM_GROUP()] == at { g.w.x.mem.d[j + MM_MARK()] = 0 }
        j += MM_ROW()
    }
}

fn vc_store(mut m: Ir, mut g: Cfg, v: int) {
    let i = g.w.x.row.d[v]
    let at = g.w.x.mem.d[i + MM_GROUP()]
    let size = g.w.x.mem.d[i + MM_SIZE()]
    let step = g.w.x.grp.d[at + GR_STEP()]
    let w = size * 8
    let n = vc_count(g, w)
    let e = g.w.x.guard.d[m.ins.blk[v]]
    if step == 2 * size {
        vc_store_pairs(m, g, v, i, n)
        return
    }
    if ve_records(g, i) > 0 {
        vc_store_records(m, g, v, i, n)
        return
    }
    mut j = 0
    while j < n {
        mut x = vc_reg(m, g, m.ins.c[v], w, j)
        if step < 0 { x = vc_turned(m, g, x, w) }
        mut mask = 0 - 1
        if e >= 0 {
            mask = vc_guard(m, g, e, w, j)
            if step < 0 { mask = vc_turned(m, g, mask, w) }
        }
        vc_store_later(m, g, v, at, vc_place(g, i, j), x, mask)
        j += 1
    }
}

// In a loop with checks the stores of a turn wait until all of them have passed, and those of a vector that is
// computed ahead wait for the end. g.w.x.late: rows (instruction, group, offset, register, mask)
fn vc_store_later(mut m: Ir, mut g: Cfg, v: int, at: int, off: int, x: int, mask: int) {
    if g.w.x.bad.n == 0 && !g.w.x.now.wait {
        vc_store_now(m, g, v, at, off, x, mask)
        return
    }
    ints_push(g.w.x.late, v)
    ints_push(g.w.x.late, at)
    ints_push(g.w.x.late, off)
    ints_push(g.w.x.late, x)
    ints_push(g.w.x.late, mask)
}

fn vc_store_now(mut m: Ir, mut g: Cfg, v: int, at: int, off: int, x: int, mask: int) {
    if mask < 0 - 1 {
        let to = lp_addi(m, g, vc_pointer(m, g, at), off)
        let k = 0 - 2 - mask
        m.pool.d[x] = to
        m.pos = m.ins.pos[v]
        lp_put(m, g, ins_free(m, O_STOREN(), T_NONE(), x, k + 1, 0 - 1, 0, vc_shape(lp_mem_size(lp_mem_fmt(m, v)) * 8)))
        return
    }
    if mask < 0 {
        vc_put(m, g, v, at, off, x)
        return
    }
    // Places that the round does not store to keep what they have
    let old = vc_get(m, g, v, at, off)
    vc_put(m, g, v, at, off, vc_op(m, g, O_VBSL(), VC_16B(), mask, x, old, 0))
}

fn vc_store_all(mut m: Ir, mut g: Cfg) {
    mut i = 0
    while i < g.w.x.late.n {
        vc_store_now(m, g, g.w.x.late.d[i], g.w.x.late.d[i + 1], g.w.x.late.d[i + 2], g.w.x.late.d[i + 3], g.w.x.late.d[i + 4])
        i += 5
    }
}

// Two stores next to each other are done together where the second one stands
fn vc_store_pairs(mut m: Ir, mut g: Cfg, v: int, i: int, n: int) {
    let other = ve_partner(m, g, i)
    if other > i { return }
    let w = g.w.x.mem.d[i + MM_SIZE()] * 8
    let at = g.w.x.mem.d[i + MM_GROUP()]
    let low = if ve_half(g, i) == 0 { i } else { other }
    let high = if low == i { other } else { i }
    mut j = 0
    while j < n {
        let x = vc_reg(m, g, m.ins.c[g.w.x.mem.d[low]], w, j)
        let y = vc_reg(m, g, m.ins.c[g.w.x.mem.d[high]], w, j)
        vc_store_later(m, g, v, at, vc_place(g, low, 2 * j), vc_op2(m, g, O_VZIP1(), vc_shape(w), x, y), 0 - 1)
        vc_store_later(m, g, v, at, vc_place(g, low, 2 * j + 1), vc_op2(m, g, O_VZIP2(), vc_shape(w), x, y), 0 - 1)
        j += 1
    }
}

// ---- operations ------------------------------------------------------------------------------------------------------
// The smaller or larger lane of two; without an instruction for 64 bits it takes a comparison
fn vc_extreme(mut m: Ir, mut g: Cfg, op: int, signed: bool, w: int, a: int, b: int) -> int {
    let least = op == O_SMIN() || op == O_UMIN()
    let by_sign = op <= O_SMAX() && signed
    if w == 64 {
        let more = vc_op2(m, g, if op <= O_SMAX() { O_VCMGT() } else { O_VCMHI() }, VC_2D(), a, b)
        if least { return vc_op(m, g, O_VBSL(), VC_16B(), more, b, a, 0) }
        return vc_op(m, g, O_VBSL(), VC_16B(), more, a, b, 0)
    }
    let code = if least { if by_sign { O_VSMIN() } else { O_VUMIN() } } else if by_sign { O_VSMAX() } else { O_VUMAX() }
    return vc_op2(m, g, code, vc_shape(w), a, b)
}

// x >> count is done in lanes that hold enough bits and cut to the lanes of the result. Taking the upper halves of
// the lanes shifts them by half their width and cuts them at once
fn vc_shift(mut m: Ir, mut g: Cfg, v: int) -> int {
    let w = g.w.x.wide.d[v]
    let x = m.ins.a[v]
    if w == 16 && ve_swap16(m, g, v) {
        let start = vc_new(g, vc_count(g, w))
        for i in irange(0, vc_count(g, w)) {
            let item = vc_reg(m, g, m.ins.a[x], w, i)
            g.w.x.parts.d[start + i] = vc_op(m, g, O_VREV(), VC_16B(), item, 0 - 1, 0 - 1, 16)
        }
        return start
    }
    mut lane = ve_shift_lane(m, g, v, w)
    let bits = ve_type_bits(m.ins.ty[v])
    mut count = m.ins.x[m.ins.b[v]] & (bits - 1)
    let by_sign = m.ins.op[v] == O_SAR() && ve_signed(m, g, x, lane)
    mut to = vc_new(g, vc_count(g, lane))
    mut j = 0
    while j < vc_count(g, lane) {
        let whole = vc_reg(m, g, x, lane, j)
        g.w.x.parts.d[to + j] = whole
        j += 1
    }
    while lane > w && count >= lane / 2 {
        lane = lane / 2
        count -= lane
        to = vc_halve(m, g, to, lane, O_VUZP2())
    }
    if g.w.x.now.why != 0 { return to }
    j = 0
    while j < vc_count(g, lane) && count > 0 {
        mut y = g.w.x.parts.d[to + j]
        if by_sign { y = vc_op(m, g, O_VSAR(), vc_shape(lane), y, 0 - 1, 0 - 1, min2(count, lane - 1)) }
        else if count >= lane { y = vc_same(m, g, 0, lane) }
        else { y = vc_op(m, g, O_VSHR(), vc_shape(lane), y, 0 - 1, 0 - 1, count) }
        g.w.x.parts.d[to + j] = y
        j += 1
    }
    while lane > w {
        lane = lane / 2
        to = vc_halve(m, g, to, lane, O_VUZP1())
    }
    return to
}

// One value in the lanes of v, a mask when v is a truth value
fn vc_like(mut m: Ir, mut g: Cfg, v: int, u: int, w: int, j: int) -> int {
    if g.w.x.kind.d[v] == VK_BIT() { return vc_mask(m, g, u, w, j) }
    return vc_reg(m, g, u, w, j)
}

// A phi behind branches: masks choose. A pair of edges of the same branch needs only its condition
fn vc_join(mut m: Ir, mut g: Cfg, v: int) -> int {
    let w = g.w.x.wide.d[v]
    let b = m.ins.blk[v]
    let n = vc_count(g, w)
    let many = m.ins.b[v]
    let to = vc_new(g, n)
    let last = ve_edge_to(m, g, lp_phi_from(m, v, many - 1), b)
    mut j = 0
    while j < n {
        mut x = vc_like(m, g, v, use_at(m, v, many - 1), w, j)
        mut i = many - 2
        while i >= 0 {
            let e = ve_edge_to(m, g, lp_phi_from(m, v, i), b)
            let y = vc_like(m, g, v, use_at(m, v, i), w, j)
            if e == 0 - 1 { x = y } else {
                let pair = many == 2 && last >= 0 && g.w.x.gd.d[e] == 0
                mut plain = false
                if pair { plain = g.w.x.gd.d[last] == 0 && g.w.x.gd.d[last + 1] == g.w.x.gd.d[e + 1] && g.w.x.gd.d[last + 2] == g.w.x.gd.d[e + 2] }
                if plain {
                    let c = vc_mask(m, g, g.w.x.gd.d[e + 2], w, j)
                    x = if g.w.x.gd.d[e + 3] == 1 { vc_op(m, g, O_VBSL(), VC_16B(), c, y, x, 0) } else { vc_op(m, g, O_VBSL(), VC_16B(), c, x, y, 0) }
                } else {
                    x = vc_op(m, g, O_VBSL(), VC_16B(), vc_guard(m, g, e, w, j), y, x, 0)
                }
            }
            i -= 1
        }
        g.w.x.parts.d[to + j] = x
        j += 1
    }
    return to
}

// Is v a truth value of the loop that stands as a number? Its lanes are 0 and -1 as a mask, so x + v is x - mask
fn vc_is_mask(g: Cfg, v: int) -> bool { return ve_inside(g, v) && g.w.x.kind.d[v] == VK_BIT() }

fn vc_clear(mut m: Ir, mut g: Cfg, x: int, y: int) -> int { return vc_op(m, g, O_VBSL(), VC_16B(), x, vc_same(m, g, 0, 64), y, 0) }

// 1 = never negative, -1 = never positive, 0 = not known
fn vc_sign(m: Ir, mut g: Cfg, v: int) -> int {
    lp_range(m, g, v, 0)
    return if lp_lo(g, v) >= 0 { 1 } else if lp_hi(g, v) <= 0 { 0 - 1 } else { 0 }
}

// The same for x86-64, which has no sum with saturation for these lanes: the plain sum r of x and y, and in the sign of every lane
// whether it is wrong. The signs of all rounds are joined in a row of the reductions (ve_flags) and tested behind the loop
fn vc_flagged(mut m: Ir, mut g: Cfg, v: int, j: int) -> int {
    let op = m.ins.op[v]
    let w = g.w.x.wide.d[v]
    let s = vc_shape(w)
    let e = g.w.x.guard.d[m.ins.blk[v]]
    let less = op == O_SSUBT() || op == O_USUBT()
    let a = vc_reg(m, g, m.ins.a[v], w, j)
    let mask = vc_is_mask(g, m.ins.b[v])
    mut b = if mask { vc_mask(m, g, m.ins.b[v], w, j) } else { vc_reg(m, g, m.ins.b[v], w, j) }
    if e >= 0 { b = vc_op2(m, g, O_VAND(), VC_16B(), b, vc_guard(m, g, e, w, j)) }
    let r = vc_op2(m, g, if less == mask { O_VADD() } else { O_VSUB() }, s, a, b)
    let sa = vc_sign(m, g, m.ins.a[v])
    let sb = if mask { 1 } else { vc_sign(m, g, m.ins.b[v]) }
    mut bad = 0
    mut extra = 2
    if op == O_UADDT() || op == O_USUBT() {
        if mask { b = vc_op2(m, g, O_VAND(), VC_16B(), b, vc_same(m, g, 1, w)) }
        extra = 5
        if less { bad = vc_op2(m, g, O_VOR(), VC_16B(), vc_clear(m, g, a, b), vc_clear(m, g, vc_op2(m, g, O_VXOR(), VC_16B(), a, b), r)) }
        else { bad = vc_op2(m, g, O_VOR(), VC_16B(), vc_op2(m, g, O_VAND(), VC_16B(), a, b), vc_clear(m, g, r, vc_op2(m, g, O_VOR(), VC_16B(), a, b))) }
    }
    else if sb != 0 { bad = if (sb > 0) != less { vc_clear(m, g, a, r) } else { vc_clear(m, g, r, a) } }
    else if sa > 0 { bad = if less { vc_op2(m, g, O_VAND(), VC_16B(), b, r) } else { vc_clear(m, g, b, r) } }
    else if sa < 0 && !less { bad = vc_clear(m, g, r, b) }
    else {
        extra = 4
        bad = vc_op2(m, g, O_VAND(), VC_16B(), vc_op2(m, g, O_VXOR(), VC_16B(), a, r), vc_op2(m, g, O_VXOR(), VC_16B(), if less { a } else { r }, b))
    }
    mut at = 0
    while !(ve_is_flag(g, at) && g.w.x.red.d[at + RD_LANE()] == w) { at += RD_ROW() }
    g.w.x.red.d[at + RD_MASKED()] += extra
    let to = vc_acc(g, at, j)
    g.w.x.acc.d[to] = vc_op2(m, g, O_VOR(), VC_16B(), g.w.x.acc.d[to], bad)
    return r
}

// Additions that must not leave their type; a round that does not do it adds zero
fn vc_checked(mut m: Ir, mut g: Cfg, v: int, j: int) -> int {
    if ve_flagged(m) { return vc_flagged(m, g, v, j) }
    let op = m.ins.op[v]
    let w = g.w.x.wide.d[v]
    let e = g.w.x.guard.d[m.ins.blk[v]]
    let a = vc_reg(m, g, m.ins.a[v], w, j)
    mut b = vc_reg(m, g, m.ins.b[v], w, j)
    if e >= 0 { b = vc_op2(m, g, O_VAND(), VC_16B(), b, vc_guard(m, g, e, w, j)) }
    let code = if op == O_SADDT() { O_VSQADD() } else if op == O_SSUBT() { O_VSQSUB() } else if op == O_UADDT() { O_VUQADD() } else { O_VUQSUB() }
    return vc_op2(m, g, code, vc_shape(w), a, b)
}

// Multiplication of 64 bit lanes by a constant with few ones
fn vc_times(mut m: Ir, mut g: Cfg, a: int, by: int) -> int {
    mut sum = 0 - 1
    mut i = 0
    while i < 64 {
        if ((by >> i) & 1) != 0 {
            let t = if i == 0 { a } else { vc_op(m, g, O_VSHL(), VC_2D(), a, 0 - 1, 0 - 1, i) }
            sum = if sum < 0 { t } else { vc_op2(m, g, O_VADD(), VC_2D(), sum, t) }
        }
        i += 1
    }
    return sum
}

// How many bits of every lane are set: counted for bytes, then added within the lane
fn vc_ones(mut m: Ir, mut g: Cfg, x: int, w: int) -> int {
    let c = vc_op1(m, g, O_VCNT(), VC_16B(), x)
    if w == 8 { return c }
    if w == 16 { return vc_op2(m, g, O_VUADALP(), VC_16B(), vc_same(m, g, 0, 16), c) }
    let four = vc_op(m, g, O_VUDOT(), VC_4S(), c, vc_same(m, g, 1, 8), vc_same(m, g, 0, 32), 0)
    return if w == 32 { four } else { vc_op2(m, g, O_VUADALP(), VC_4S(), vc_same(m, g, 0, 64), four) }
}

fn vc_number(mut m: Ir, mut g: Cfg, v: int, j: int) -> int {
    let op = m.ins.op[v]
    let w = g.w.x.wide.d[v]
    let s = vc_shape(w)
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op >= O_SEXT8() && op <= O_TRUNC() || op == O_BITS() { return vc_reg(m, g, a, w, j) }
    if ve_risky(m, g, v) { return vc_checked(m, g, v, j) }
    if op == O_SELECT() {
        let mask = vc_mask(m, g, a, w, j)
        let yes = vc_reg(m, g, b, w, j)
        return vc_op(m, g, O_VBSL(), VC_16B(), mask, yes, vc_reg(m, g, m.ins.c[v], w, j), 0)
    }
    let x = vc_reg(m, g, a, w, j)
    if op == O_NEG() { return vc_op1(m, g, O_VNEG(), s, x) }
    if op == O_NOT() { return vc_op1(m, g, O_VNOT(), VC_16B(), x) }
    if op == O_ABS() { return vc_op1(m, g, O_VABS(), s, x) }
    if op == O_POPCNT() { return vc_ones(m, g, x, w) }
    if op == O_BSWAP() { return vc_op(m, g, O_VREV(), VC_16B(), x, 0 - 1, 0 - 1, w) }
    if op == O_SHL() {
        let count = m.ins.x[b] & (ve_type_bits(m.ins.ty[v]) - 1)
        if count == 0 { return x }
        if count >= w { return vc_same(m, g, 0, w) }
        return vc_op(m, g, O_VSHL(), s, x, 0 - 1, 0 - 1, count)
    }
    if op == O_AND() && lp_is_const(m, b) {
        let all = if w == 64 { 0 - 1 } else { (1 << w) - 1 }
        if (m.ins.x[b] & all) == all { return x }
    }
    if op == O_SMULT() && ve_plain(m, g, a, 32) && ve_plain(m, g, b, 32) { return vc_op2(m, g, O_VMULW(), s, x, vc_reg(m, g, b, w, j)) }
    if op == O_MUL() && w == 64 && ve_few_ones(m, b) { return vc_times(m, g, x, m.ins.x[b]) }
    let y = vc_reg(m, g, b, w, j)
    if op >= O_SMIN() && op <= O_UMAX() { return vc_extreme(m, g, op, ve_signed(m, g, a, w) && ve_signed(m, g, b, w), w, x, y) }
    if op == O_ADD() || op == O_SADDT() {
        let f = vc_fused(m, g, v, w, j)
        if f >= 0 { return f }
        return vc_op2(m, g, O_VADD(), s, x, y)
    }
    if op == O_SUB() || op == O_SSUBT() { return vc_op2(m, g, O_VSUB(), s, x, y) }
    if op == O_MUL() || op == O_SMULT() { return vc_op2(m, g, O_VMUL(), s, x, y) }
    return vc_op2(m, g, if op == O_AND() { O_VAND() } else if op == O_OR() { O_VOR() } else { O_VXOR() }, VC_16B(), x, y)
}

// A product that only this sum uses
fn ve_lone_product(m: Ir, g: Cfg, x: int, w: int) -> bool {
    return ve_kind(g, x) == VK_INT() && m.ins.op[x] == O_MUL() && g.w.x.uses.d[x] == 1 && g.w.x.wide.d[x] == w && w < 64
}

fn vc_fused(mut m: Ir, mut g: Cfg, v: int, w: int, j: int) -> int {
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let first = ve_lone_product(m, g, a, w)
    if !first && !ve_lone_product(m, g, b, w) { return 0 - 1 }
    let p = if first { a } else { b }
    let x = vc_reg(m, g, m.ins.a[p], w, j)
    let y = vc_reg(m, g, m.ins.b[p], w, j)
    return vc_op(m, g, O_VMLA(), vc_shape(w), x, y, vc_reg(m, g, if first { b } else { a }, w, j), 0)
}

fn vc_flt_code(op: int) -> int {
    if op == O_FADD() { return O_VFADD() }
    if op == O_FSUB() { return O_VFSUB() }
    if op == O_FMUL() { return O_VFMUL() }
    if op == O_FDIV() { return O_VFDIV() }
    if op == O_FMIN() { return O_VFMIN() }
    if op == O_FMAX() { return O_VFMAX() }
    if op == O_FNEG() { return O_VFNEG() }
    if op == O_FABS() { return O_VFABS() }
    if op == O_FSQRT() { return O_VFSQRT() }
    if op == O_FFLOOR() { return O_VFFLOOR() }
    if op == O_FCEIL() { return O_VFCEIL() }
    if op == O_FTRUNC() { return O_VFTRUNC() }
    if op == O_FROUND() { return O_VFROUND() }
    return 0
}

fn vc_float(mut m: Ir, mut g: Cfg, v: int, j: int) -> int {
    let op = m.ins.op[v]
    let w = g.w.x.wide.d[v]
    let s = vc_shape(w)
    let a = m.ins.a[v]
    if op == O_SELECT() {
        let mask = vc_mask(m, g, a, w, j)
        let yes = vc_reg(m, g, m.ins.b[v], w, j)
        return vc_op(m, g, O_VBSL(), VC_16B(), mask, yes, vc_reg(m, g, m.ins.c[v], w, j), 0)
    }
    if op == O_FEXT() { return vc_op(m, g, O_VFEXT(), VC_4S(), vc_reg(m, g, a, 32, j / 2), 0 - 1, 0 - 1, j & 1) }
    if op == O_FCUT() {
        let low = vc_reg(m, g, a, 64, 2 * j)
        return vc_op2(m, g, O_VFCUT(), VC_4S(), low, vc_reg(m, g, a, 64, 2 * j + 1))
    }
    if vc_is_float_counter(m, g, v) { return vc_pair_counter(m, g, a, j, true) }
    if g.w.series.n > 0 && w == 64 {
        let q = vq_value(m, g, v, j)
        if q >= 0 { return q }
    }
    let x = vc_reg(m, g, a, w, j)
    if op == O_BITS() { return x }
    if op == O_SITOF() && w == 64 && ve_flagged(m) && ve_plain(m, g, a, 52) {
        // The bits of a number below 2^52 with those of 2^52 as a float are both together, and the difference is exact
        let high = vc_same(m, g, 0x4330000000000000, 64)
        return vc_op2(m, g, O_VFSUB(), VC_2D(), vc_op2(m, g, O_VOR(), VC_16B(), x, high), high)
    }
    if op == O_SITOF() { return vc_op1(m, g, if w == 32 && !ve_signed(m, g, a, 32) { O_VUITOF() } else { O_VSITOF() }, s, x) }
    if op == O_UITOF() { return vc_op1(m, g, O_VUITOF(), s, x) }
    let code = vc_flt_code(op)
    if n_uses(m, v) == 1 { return if code == 0 { vc_fail(g) } else { vc_op1(m, g, code, s, x) } }
    let y = vc_reg(m, g, m.ins.b[v], w, j)
    if n_uses(m, v) == 2 { return if code == 0 { vc_fail(g) } else { vc_op2(m, g, code, s, x, y) } }
    let z = vc_reg(m, g, m.ins.c[v], w, j)
    if op == O_FMA() { return vc_op(m, g, O_VFMA(), s, x, y, z, 0) }
    if op == O_FNMA() { return vc_op(m, g, O_VFNMA(), s, x, y, z, 0) }
    // a * b - c with one rounding is a * b + (-c), signs of zeros included
    if op == O_FMS() { return vc_op(m, g, O_VFMA(), s, x, y, vc_op1(m, g, O_VFNEG(), s, z), 0) }
    return vc_fail(g)
}

// Numbers from floats
fn vc_rounded(mut m: Ir, mut g: Cfg, v: int, j: int) -> int {
    let from = m.ins.k[v]
    let w = g.w.x.wide.d[v]
    mut x = 0
    if from == T_F32() && w == 64 { x = vc_op(m, g, O_VFEXT(), VC_4S(), vc_reg(m, g, m.ins.a[v], 32, j / 2), 0 - 1, 0 - 1, j & 1) }
    else { x = vc_reg(m, g, m.ins.a[v], w, j) }
    return vc_op1(m, g, if m.ins.op[v] == O_FTOSI() { O_VFTOSI() } else { O_VFTOUI() }, vc_shape(w), x)
}

fn vc_compare(mut m: Ir, mut g: Cfg, v: int, j: int) -> int {
    let w = g.w.x.wide.d[v]
    let s = vc_shape(w)
    let real = m.ins.op[v] == O_FCMP()
    let a = vc_reg(m, g, m.ins.a[v], w, j)
    let b = vc_reg(m, g, m.ins.b[v], w, j)
    mut cc = m.ins.k[v] & 255
    if cc <= C_NE() {
        let same = vc_op2(m, g, if real { O_VFCMEQ() } else { O_VCMEQ() }, s, a, b)
        return if cc == C_EQ() { same } else { vc_op1(m, g, O_VNOT(), VC_16B(), same) }
    }
    mut signed = false
    if !real { signed = cc < C_ULT() && (w == 64 || (ve_signed(m, g, m.ins.a[v], w) && ve_signed(m, g, m.ins.b[v], w))) }
    if cc >= C_ULT() { cc = cc - 4 }
    let more = if real { O_VFCMGT() } else if signed { O_VCMGT() } else { O_VCMHI() }
    let least = more + 1
    if cc == C_GT() { return vc_op2(m, g, more, s, a, b) }
    if cc == C_GE() { return vc_op2(m, g, least, s, a, b) }
    if cc == C_LT() { return vc_op2(m, g, more, s, b, a) }
    return vc_op2(m, g, least, s, b, a)
}

fn vc_bit(mut m: Ir, mut g: Cfg, v: int, j: int) -> int {
    let op = m.ins.op[v]
    let w = g.w.x.wide.d[v]
    if op == O_ICMP() || op == O_FCMP() { return vc_compare(m, g, v, j) }
    let x = vc_mask(m, g, m.ins.a[v], w, j)
    if op >= O_SEXT8() && op <= O_TRUNC() { return x }
    let y = vc_mask(m, g, m.ins.b[v], w, j)
    if op == O_SELECT() { return vc_op(m, g, O_VBSL(), VC_16B(), x, y, vc_mask(m, g, m.ins.c[v], w, j), 0) }
    return vc_op2(m, g, if op == O_AND() { O_VAND() } else if op == O_OR() { O_VOR() } else { O_VXOR() }, VC_16B(), x, y)
}

// Registers of the value v for the vector in work
fn vc_value(mut m: Ir, mut g: Cfg, v: int) {
    let op = m.ins.op[v]
    let kind = g.w.x.kind.d[v]
    m.pos = m.ins.pos[v]
    if op == O_STORE() {
        vc_store(m, g, v)
        return
    }
    if kind == VK_RED() || g.w.x.need.d[v] == 0 || op == O_CHK() || op == O_CHKIDX() { return }
    let w = g.w.x.wide.d[v]
    mut to = 0
    if op == O_LOAD() { to = vc_load(m, g, v) }
    else if op == O_PHI() { to = vc_join(m, g, v) }
    else if op == O_SHR() || op == O_SAR() { to = vc_shift(m, g, v) }
    else {
        let n = vc_count(g, w)
        to = vc_new(g, n)
        mut j = 0
        while j < n && g.w.x.now.why == 0 {
            let x = if kind == VK_BIT() { vc_bit(m, g, v, j) } else if kind == VK_FLT() { vc_float(m, g, v, j) } else if op == O_FTOSI() || op == O_FTOUI() { vc_rounded(m, g, v, j) } else { vc_number(m, g, v, j) }
            g.w.x.parts.d[to + j] = x
            j += 1
        }
    }
    vc_set(g, v, w, to)
}
