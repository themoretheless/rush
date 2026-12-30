// What is known about values around loops: ranges, linear forms, order of two values, number of
// rounds, whether two accesses can meet. Nothing here changes code except lp_make and lp_trip,
// which put arithmetic in front of a loop.

fn lp_facts(mut g: Cfg, m: Ir) {
    lp_sync(g, m)
    g.w.v.tick += 1
    g.w.v.rows.n = 0
}

fn LP_MIN() -> int { return 1 << 63 }
fn LP_MAX() -> int { return (0 - 1) ^ (1 << 63) }

// Facts about loop r: the branches that lead to it and the checks in front of it narrow the ranges of what they
// compare. They hold for questions about the loop and the block in front of it only.
fn lp_facts_of(m: Ir, mut g: Cfg, r: int) {
    lp_facts(g, m)
    g.stack.n = 0
    mut at = g.w.t.pre.d[r]
    while at >= 0 && g.stack.n < 80 {
        if n_preds(g, at) == 1 {
            let t = m.blk.last[pred_at(g, at, 0)]
            if m.ins.op[t] == O_BR() && m.ins.b[t] != m.ins.c[t] {
                ints_push(g.stack, m.ins.a[t])
                ints_push(g.stack, b2i(m.ins.b[t] == at))
            }
        }
        at = if g.num.d[at] <= 0 { 0 - 1 } else { g.order.d[g.idom.d[g.num.d[at]]] }
    }
    // The branch passed first comes first
    while g.stack.n > 0 {
        let truth = ints_pop(g.stack) == 1
        lp_assume(m, g, ints_pop(g.stack), truth, 0)
    }
    mut i = 0
    while i < g.w.v.checks.n {
        let c = g.w.v.checks.d[i]
        if lp_passed(m, g, c, g.w.t.pre.d[r]) {
            if m.ins.op[c] == O_CHK() { lp_assume(m, g, m.ins.a[c], true, 0) } else { lp_assume_index(m, g, m.ins.a[c], m.ins.b[c]) }
        }
        i += 1
    }
}

// Has check c been passed at the end of block b? Who asks for the sake of a check in the middle of a block sets v.skip
fn lp_passed(m: Ir, g: Cfg, c: int, b: int) -> bool {
    let at = m.ins.blk[c]
    if at < 0 || b < 0 { return false }
    if m.blk.fun[at] != m.blk.fun[b] || (at == b && b == g.w.v.skip) { return false }
    return g.num.d[at] >= 0 && g.num.d[b] >= 0 && dominates(g, at, b)
}

fn lp_assume_index(m: Ir, mut g: Cfg, x: int, n: int) {
    lp_range(m, g, x, 0)
    lp_range(m, g, n, 0)
    lp_narrow(g, x, 0, LP_MAX())
    lp_below_by(g, x, n, 1)
}

fn lp_assume(m: Ir, mut g: Cfg, c: int, truth: bool, deep: int) {
    let op = m.ins.op[c]
    if (op == O_AND() && truth || op == O_OR() && !truth) && deep < 6 && m.ins.ty[c] == T_I32() {
        // A number that is not zero says nothing about each part of an `and`, truth values do
        if lp_is_truth(m, m.ins.a[c]) && lp_is_truth(m, m.ins.b[c]) {
            lp_assume(m, g, m.ins.a[c], truth, deep + 1)
            lp_assume(m, g, m.ins.b[c], truth, deep + 1)
        }
        return
    }
    if op != O_ICMP() { return }
    mut cc = if truth { m.ins.k[c] & 255 } else { lp_not(m.ins.k[c] & 255) }
    let x = m.ins.a[c]
    let y = m.ins.b[c]
    lp_range(m, g, x, 0)
    lp_range(m, g, y, 0)
    if cc >= C_ULT() {
        // Below something that is not negative means between it and zero
        if (cc == C_ULT() || cc == C_ULE()) && lp_lo(g, y) >= 0 { lp_narrow(g, x, 0, LP_MAX()) }
        if (cc == C_UGT() || cc == C_UGE()) && lp_lo(g, x) >= 0 { lp_narrow(g, y, 0, LP_MAX()) }
        if lp_lo(g, x) < 0 || lp_lo(g, y) < 0 { return }
        cc = cc - 4
    }
    if cc == C_GT() || cc == C_GE() {
        lp_below_by(g, y, x, b2i(cc == C_GT()))
    } else if cc == C_LT() || cc == C_LE() {
        lp_below_by(g, x, y, b2i(cc == C_LT()))
    } else if cc == C_EQ() {
        lp_below_by(g, x, y, 0)
        lp_below_by(g, y, x, 0)
    }
}

fn lp_is_truth(m: Ir, v: int) -> bool { return m.ins.op[v] == O_ICMP() || m.ins.op[v] == O_FCMP() }

fn lp_narrow(mut g: Cfg, v: int, lo: int, hi: int) {
    let a = max2(lp_lo(g, v), lo)
    let b = min2(lp_hi(g, v), hi)
    // An empty range means code that never runs
    if a <= b { lp_set_range(g, v, a, b) }
}

// x + by <= y
fn lp_below_by(mut g: Cfg, x: int, y: int, by: int) {
    let top = lp_sub_sat(lp_hi(g, y), by)
    let low = lp_add_sat(lp_lo(g, x), by)
    lp_narrow(g, x, LP_MIN(), top)
    lp_narrow(g, y, low, LP_MAX())
}

// ---- arithmetic that notices overflow -------------------------------------------------
fn lp_add_wraps(a: int, b: int) -> bool {
    let s = a + b
    return ((a ^ s) & (b ^ s)) < 0
}
fn lp_sub_wraps(a: int, b: int) -> bool {
    let s = a - b
    return ((a ^ b) & (a ^ s)) < 0
}
fn lp_mul_wraps(a: int, b: int) -> bool {
    let near = 1 << 31
    if a > 0 - near && a < near && b > 0 - near && b < near { return false }
    if a == 0 || b == 0 { return false }
    if a == LP_MIN() || b == LP_MIN() { return a != 1 && b != 1 }
    return (a * b) / b != a
}
// Sums that stop at the ends of the type
fn lp_add_sat(a: int, b: int) -> int {
    if !lp_add_wraps(a, b) { return a + b }
    if b > 0 { return LP_MAX() }
    return LP_MIN()
}
fn lp_sub_sat(a: int, b: int) -> int {
    if !lp_sub_wraps(a, b) { return a - b }
    if b < 0 { return LP_MAX() }
    return LP_MIN()
}

// ---- ranges ------------------------------------------------------------------------------
fn lp_lo(g: Cfg, v: int) -> int { return g.w.v.lo.d[v] }
fn lp_hi(g: Cfg, v: int) -> int { return g.w.v.hi.d[v] }

fn lp_set_range(mut g: Cfg, v: int, lo: int, hi: int) {
    g.w.v.lo.d[v] = lo
    g.w.v.hi.d[v] = hi
}

fn lp_within(g: Cfg, v: int, lo: int, hi: int) -> bool { return g.w.v.lo.d[v] >= lo && g.w.v.hi.d[v] <= hi }

// The smallest number of ones that covers x
fn lp_ones_over(x: int) -> int {
    mut n = 0
    while n < 63 && (1 << n) - 1 < x { n += 1 }
    if n == 63 { return LP_MAX() }
    return (1 << n) - 1
}

// Ranges are those of the signed number; full when nothing better is known
fn lp_range(m: Ir, mut g: Cfg, v: int, deep: int) {
    if v >= g.w.v.rmark.n { lp_sync(g, m) }
    if g.w.v.rmark.d[v] == g.w.v.tick { return }
    g.w.v.rmark.d[v] = g.w.v.tick
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    if ty == T_I32() { lp_set_range(g, v, 0 - (1 << 31), (1 << 31) - 1) } else { lp_set_range(g, v, LP_MIN(), LP_MAX()) }
    if ty > T_I64() || deep > 40 { return }
    if op == O_CONST() {
        lp_set_range(g, v, lp_wrap(ty, m.ins.x[v]), lp_wrap(ty, m.ins.x[v]))
    } else if op == O_ICMP() || op == O_FCMP() {
        lp_set_range(g, v, 0, 1)
    } else if op == O_LOAD() {
        lp_range_load(m, g, v)
    } else if op == O_PHI() {
        lp_range_phi(m, g, v, deep)
    } else if op == O_SELECT() {
        let a = m.ins.b[v]
        let b = m.ins.c[v]
        lp_range(m, g, a, deep + 1)
        lp_range(m, g, b, deep + 1)
        lp_join_arm(m, g, v, a, true)
        lp_join_arm(m, g, v, b, false)
    } else if op >= O_NEG() && op <= O_TRUNC() {
        lp_range(m, g, m.ins.a[v], deep + 1)
        lp_range_un(m, g, v)
    } else if (op >= O_ADD() && op <= O_UMAX()) || (op >= O_SADDT() && op <= O_SMULT()) {
        lp_range(m, g, m.ins.a[v], deep + 1)
        lp_range(m, g, m.ins.b[v], deep + 1)
        lp_range_bin(m, g, v)
    }
}

// Adds the range of one arm to the range of selection v (the first arm is its start). The arm counts only when the condition is as `truth`
// says: in `n > 0 ? (n - 1 >> 3) + 1 : 0`, the rounds of a loop with steps of 8, n - 1 is not negative. So the steps with a constant that
// lead from a compared value to the arm are worked out once more with what the comparison says, and their own ranges are put back
fn lp_join_arm(m: Ir, mut g: Cfg, v: int, arm: int, truth: bool) {
    mut lo = lp_lo(g, arm)
    mut hi = lp_hi(g, arm)
    let c = m.ins.a[v]
    if m.ins.op[c] == O_ICMP() {
        let k = m.ins.k[c] & 255
        let cc = if truth { k } else { lp_not(k) }
        if cc >= C_LT() && cc <= C_GE() {
            mut side = 0
            while side < 2 {
                let x = if side == 0 { m.ins.a[c] } else { m.ins.b[c] }
                let y = if side == 0 { m.ins.b[c] } else { m.ins.a[c] }
                let how = if side == 0 { cc } else { lp_swap(cc) }
                // Ranges of the constant and of the compared value are asked for only when the arm rests on the value
                if !lp_is_const(m, x) && lp_arm_rests(m, g, arm, x) {
                    lp_range(m, g, y, 20)
                    let low = lp_lo(g, x)
                    let high = lp_hi(g, x)
                    if how == C_GT() || how == C_GE() {
                        lp_narrow(g, x, lp_add_sat(lp_lo(g, y), b2i(how == C_GT())), LP_MAX())
                    } else {
                        lp_narrow(g, x, LP_MIN(), lp_sub_sat(lp_hi(g, y), b2i(how == C_LT())))
                    }
                    lp_arm_again(m, g, arm, x)
                    if max2(lo, lp_lo(g, arm)) <= min2(hi, lp_hi(g, arm)) {
                        lo = max2(lo, lp_lo(g, arm))
                        hi = min2(hi, lp_hi(g, arm))
                    }
                    lp_arm_put_back(m, g, arm, x)
                    lp_set_range(g, x, low, high)
                }
                side += 1
            }
        }
    }
    if truth { lp_set_range(g, v, lo, hi) } else { lp_set_range(g, v, min2(lp_lo(g, v), lo), max2(lp_hi(g, v), hi)) }
}

// Is v made from x in at most four steps with constants?
fn lp_arm_rests(m: Ir, g: Cfg, v: int, x: int) -> bool {
    mut at = v
    mut i = 0
    while i < 5 {
        if at == x { return g.w.v.rmark.d[x] == g.w.v.tick }
        let op = m.ins.op[at]
        if op < O_ADD() || op > O_UMAX() || !lp_is_const(m, m.ins.b[at]) { return false }
        at = m.ins.a[at]
        i += 1
    }
    return false
}

// The ranges of the steps from x to v, from what is known of x now. The old ones are kept in g.w.v.arm, the last step first
fn lp_arm_again(m: Ir, mut g: Cfg, v: int, x: int) {
    if v == x { return }
    ints_push(g.w.v.arm, lp_lo(g, v))
    ints_push(g.w.v.arm, lp_hi(g, v))
    lp_arm_again(m, g, m.ins.a[v], x)
    lp_range_bin(m, g, v)
}

fn lp_arm_put_back(m: Ir, mut g: Cfg, v: int, x: int) {
    if v == x { return }
    lp_arm_put_back(m, g, m.ins.a[v], x)
    g.w.v.arm.n -= 2
    lp_set_range(g, v, g.w.v.arm.d[g.w.v.arm.n], g.w.v.arm.d[g.w.v.arm.n + 1])
}

fn lp_range_load(m: Ir, mut g: Cfg, v: int) {
    let f = m.ins.k[v] & 15
    if f > M_I32() { return }
    if f == M_U32() && m.ins.ty[v] == T_I32() { return }
    let bits = if f <= M_I8() { 8 } else if f <= M_I16() { 16 } else { 32 }
    if (f & 1) == 0 { lp_set_range(g, v, 0, (1 << bits) - 1) } else { lp_set_range(g, v, 0 - (1 << (bits - 1)), (1 << (bits - 1)) - 1) }
}

fn lp_range_un(m: Ir, mut g: Cfg, v: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let lo = lp_lo(g, a)
    let hi = lp_hi(g, a)
    let low = lp_lo(g, v)
    if op == O_NEG() {
        if lo > low { lp_set_range(g, v, 0 - hi, 0 - lo) }
    } else if op == O_NOT() {
        lp_set_range(g, v, 0 - 1 - hi, 0 - 1 - lo)
    } else if op == O_ABS() {
        if lo >= 0 { lp_set_range(g, v, lo, hi) } else if lo > low { lp_set_range(g, v, 0, max2(0 - lo, hi)) }
    } else if op == O_CLZ() || op == O_CTZ() || op == O_POPCNT() {
        lp_set_range(g, v, 0, if m.ins.ty[v] == T_I32() { 32 } else { 64 })
    } else if op == O_SEXT8() || op == O_SEXT16() || op == O_SEXT() || op == O_TRUNC() {
        let bits = if op == O_SEXT8() { 8 } else if op == O_SEXT16() { 16 } else { 32 }
        let top = (1 << (bits - 1)) - 1
        if lo >= 0 - 1 - top && hi <= top { lp_set_range(g, v, lo, hi) } else { lp_set_range(g, v, 0 - 1 - top, top) }
    } else if op == O_ZEXT8() || op == O_ZEXT16() || op == O_ZEXT() {
        let bits = if op == O_ZEXT8() { 8 } else if op == O_ZEXT16() { 16 } else { 32 }
        if lo >= 0 && hi < (1 << bits) { lp_set_range(g, v, lo, hi) } else { lp_set_range(g, v, 0, (1 << bits) - 1) }
    }
}

// Results that leave an i32 wrap, so nothing is known about them
fn lp_set_sum(mut g: Cfg, v: int, ty: int, lo: int, hi: int) {
    if ty == T_I32() { if lo < 0 - (1 << 31) || hi >= (1 << 31) { return } }
    lp_set_range(g, v, lo, hi)
}

fn lp_range_bin(m: Ir, mut g: Cfg, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let al = lp_lo(g, m.ins.a[v])
    let ah = lp_hi(g, m.ins.a[v])
    let bl = lp_lo(g, m.ins.b[v])
    let bh = lp_hi(g, m.ins.b[v])
    if op == O_ADD() {
        if !lp_add_wraps(al, bl) && !lp_add_wraps(ah, bh) { lp_set_sum(g, v, ty, al + bl, ah + bh) }
    } else if op == O_SUB() {
        if !lp_sub_wraps(al, bh) && !lp_sub_wraps(ah, bl) { lp_set_sum(g, v, ty, al - bh, ah - bl) }
    } else if op == O_SADDT() || op == O_SSUBT() {
        // What does not fit has trapped
        let lo = if op == O_SADDT() { lp_add_sat(al, bl) } else { lp_sub_sat(al, bh) }
        let hi = if op == O_SADDT() { lp_add_sat(ah, bh) } else { lp_sub_sat(ah, bl) }
        lp_set_range(g, v, max2(lo, lp_lo(g, v)), min2(hi, lp_hi(g, v)))
    } else if op == O_MUL() || op == O_SMULT() {
        if !lp_mul_wraps(al, bl) && !lp_mul_wraps(al, bh) && !lp_mul_wraps(ah, bl) && !lp_mul_wraps(ah, bh) {
            lp_set_sum(g, v, ty, min2(min2(al * bl, al * bh), min2(ah * bl, ah * bh)), max2(max2(al * bl, al * bh), max2(ah * bl, ah * bh)))
        }
        // The loop bounds need the same endpoints as ft_product. This
        // keeps an exact base + offset linear after its check goes away.
        if op == O_SMULT() && ty == T_I64() {
            let c = if al == ah { al } else { if bl == bh { bl } else { 0 } }
            if c > 1 {
                let left = LP_MIN() - LP_MIN() % c
                let right = LP_MAX() - LP_MAX() % c
                lp_set_range(g, v, max2(lp_lo(g, v), left), min2(lp_hi(g, v), right))
            }
        }
    } else if op == O_SMIN() {
        lp_set_range(g, v, min2(al, bl), min2(ah, bh))
    } else if op == O_SMAX() {
        lp_set_range(g, v, max2(al, bl), max2(ah, bh))
    } else if op == O_UMIN() || op == O_AND() {
        if al >= 0 && bl >= 0 { lp_set_range(g, v, if op == O_AND() { 0 } else { min2(al, bl) }, min2(ah, bh)) }
        else if al >= 0 { lp_set_range(g, v, 0, ah) }
        else if bl >= 0 { lp_set_range(g, v, 0, bh) }
    } else if op == O_UMAX() {
        if al >= 0 && bl >= 0 { lp_set_range(g, v, max2(al, bl), max2(ah, bh)) }
    } else if op == O_OR() || op == O_XOR() {
        if al >= 0 && bl >= 0 { lp_set_range(g, v, 0, lp_ones_over(max2(ah, bh))) }
    } else {
        lp_range_by(m, g, v)
    }
}

// Shifts and divisions by a constant
fn lp_range_by(m: Ir, mut g: Cfg, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let bits = if ty == T_I32() { 32 } else { 64 }
    let lo = lp_lo(g, m.ins.a[v])
    let hi = lp_hi(g, m.ins.a[v])
    if op == O_UMULH() {
        if lo >= 0 && ty == T_I64() { lp_set_range(g, v, 0, hi) }
        return
    }
    if !lp_is_const(m, m.ins.b[v]) { return }
    let y = m.ins.x[m.ins.b[v]]
    if op == O_SHL() {
        let s = y & (bits - 1)
        if s < 62 { if !lp_mul_wraps(lo, 1 << s) && !lp_mul_wraps(hi, 1 << s) { lp_set_sum(g, v, ty, lo << s, hi << s) } }
    } else if op == O_SAR() {
        let s = y & (bits - 1)
        lp_set_range(g, v, lo >> s, hi >> s)
    } else if op == O_SHR() {
        let s = y & (bits - 1)
        if lo >= 0 { lp_set_range(g, v, lo >> s, hi >> s) } else if s > 0 { lp_set_range(g, v, 0, (1 << (bits - s)) - 1) }
    } else if op == O_SDIV() || op == O_UDIV() {
        if y > 0 && (lo >= 0 || op == O_SDIV()) { lp_set_range(g, v, lo / y, hi / y) }
    } else if op == O_SREM() || op == O_UREM() {
        if y > 0 && lo >= 0 { lp_set_range(g, v, 0, min2(hi, y - 1)) }
        else if y > 0 && op == O_SREM() { lp_set_range(g, v, max2(lo, 1 - y), max2(0, min2(hi, y - 1))) }
        else if y > 0 { lp_set_range(g, v, 0, y - 1) }
    } else if op == O_SMULH() {
        if lo >= 0 && y >= 0 && ty == T_I64() { lp_set_range(g, v, 0, hi) }
    }
}

fn lp_range_phi(m: Ir, mut g: Cfg, v: int, deep: int) {
    let r = g.w.t.of.d[m.ins.blk[v]]
    if r >= 0 {
        if g.w.t.head.d[r] == m.ins.blk[v] {
            if g.w.t.pre.d[r] >= 0 && g.w.t.latch.d[r] >= 0 && m.ins.ty[v] == T_I64() { lp_range_iv(m, g, r, v, deep) }
            return
        }
    }
    mut lo = LP_MAX()
    mut hi = LP_MIN()
    mut i = 0
    while i < m.ins.b[v] {
        let u = use_at(m, v, i)
        lp_range(m, g, u, deep + 1)
        lo = min2(lo, lp_lo(g, u))
        hi = max2(hi, lp_hi(g, u))
        i += 1
    }
    if lo <= hi { lp_set_range(g, v, lo, hi) }
}

// A counter with a constant step in a loop with the test at its end: next < bound (or >) keeps it going
fn lp_range_iv(m: Ir, mut g: Cfg, r: int, v: int, deep: int) {
    let start = lp_phi_of(m, v, g.w.t.pre.d[r])
    let next = lp_phi_of(m, v, g.w.t.latch.d[r])
    lp_range(m, g, start, deep + 1)
    if lp_iv(m, g, r, v) != 1 {
        // It grows by something else, for example by the rounds of a loop inside. The way back to the head is only taken when the test
        // of the new value holds, so that value has a limit too
        let how = lp_latch_cond(m, g, r)
        if how != C_LT() && how != C_LE() { return }
        if lp_latch_left(m, g, r) != next { return }
        let most = lp_latch_right(m, g, r)
        lp_range(m, g, most, deep + 1)
        lp_set_range(g, v, LP_MIN(), max2(lp_hi(g, start), if how == C_LT() { lp_sub_sat(lp_hi(g, most), 1) } else { lp_hi(g, most) }))
        return
    }
    let s = g.w.v.step
    if s == 0 { return }
    mut first = if s > 0 { lp_hi(g, start) } else { lp_lo(g, start) }
    mut edge = if s > 0 { LP_MAX() } else { LP_MIN() }
    let cc = lp_latch_cond(m, g, r)
    mut tested = next
    mut shift_of = 0
    if cc >= 0 {
        let x = lp_latch_left(m, g, r)
        let bound = lp_latch_right(m, g, r)
        let row = lp_row(m, g, x, false, 0)
        if (cc == C_LT() || cc == C_LE()) == (s > 0) && cc >= C_LT() && cc <= C_GE() && g.w.v.rows.d[row + 1] == 1 && g.w.v.rows.d[row + 2] == 1 && g.w.v.rows.d[row + 3] == v {
            lp_range(m, g, bound, deep + 1)
            let strict = if cc == C_LT() { 0 - 1 } else if cc == C_GT() { 1 } else { 0 }
            // x = v + c, so the next value is x + (step - c)
            tested = x
            shift_of = g.w.v.rows.d[row]
            let shift = s - shift_of + strict
            edge = if s > 0 { lp_add_sat(lp_hi(g, bound), shift) } else { lp_add_sat(lp_lo(g, bound), shift) }
            // The test in front of the loop limits the first value as well
            if lp_order(m, g, g.w.t.pre.d[r], if s > 0 { start } else { bound }, if s > 0 { bound } else { start }) > 0 {
                first = if s > 0 { min2(first, lp_sub_sat(lp_hi(g, bound), 1)) } else { max2(first, lp_add_sat(lp_lo(g, bound), 1)) }
            }
        }
    }
    let checked = m.ins.op[next] == O_SADDT() || m.ins.op[next] == O_SSUBT()
    let lo = if s > 0 { lp_lo(g, start) } else { min2(first, edge) }
    let hi = if s > 0 { max2(first, edge) } else { lp_hi(g, start) }
    // The next value, and the one that is tested, must not run over the end of the type
    if !checked && (lp_add_wraps(hi, s) || lp_add_wraps(lo, s)) { return }
    if tested != next && (lp_add_wraps(hi, shift_of) || lp_add_wraps(lo, shift_of)) { return }
    lp_set_range(g, v, lo, hi)
}

// Does the exact result of an addition, subtraction, multiplication or shift always fit its type?
fn lp_fits(m: Ir, mut g: Cfg, v: int) -> bool {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let narrow = m.ins.ty[v] == T_I32()
    lp_range(m, g, a, 0)
    lp_range(m, g, b, 0)
    let al = lp_lo(g, a)
    let ah = lp_hi(g, a)
    mut bl = lp_lo(g, b)
    mut bh = lp_hi(g, b)
    mut lo = 0
    mut hi = 0
    if op == O_ADD() || op == O_SADDT() {
        if lp_add_wraps(al, bl) || lp_add_wraps(ah, bh) { return false }
        lo = al + bl
        hi = ah + bh
    } else if op == O_SUB() || op == O_SSUBT() {
        if lp_sub_wraps(al, bh) || lp_sub_wraps(ah, bl) { return false }
        lo = al - bh
        hi = ah - bl
    } else {
        if op == O_SHL() {
            if bl != bh || bl < 0 || bl > 61 { return false }
            bl = 1 << bl
            bh = bl
        }
        if lp_mul_wraps(al, bl) || lp_mul_wraps(al, bh) || lp_mul_wraps(ah, bl) || lp_mul_wraps(ah, bh) { return false }
        lo = min2(min2(al * bl, al * bh), min2(ah * bl, ah * bh))
        hi = max2(max2(al * bl, al * bh), max2(ah * bl, ah * bh))
    }
    return !narrow || (lo >= 0 - (1 << 31) && hi < (1 << 31))
}

// ---- linear forms -----------------------------------------------------------------------------
// A row is c, n and four pairs (factor, value): c + sum of factor * value, values in rising order.
fn LP_ROW() -> int { return 10 }

fn lp_row_new(mut g: Cfg, c: int) -> int {
    let at = g.w.v.rows.n
    ints_room(g.w.v.rows, LP_ROW())
    mut i = 0
    while i < LP_ROW() {
        g.w.v.rows.d[at + i] = 0
        i += 1
    }
    g.w.v.rows.d[at] = c
    g.w.v.rows.n = at + LP_ROW()
    return at
}

// Adds k * value; false when the row is full
fn lp_row_add(mut g: Cfg, at: int, k: int, value: int) -> bool {
    let n = g.w.v.rows.d[at + 1]
    mut i = 0
    while i < n && g.w.v.rows.d[at + 3 + 2 * i] < value { i += 1 }
    if i < n {
        if g.w.v.rows.d[at + 3 + 2 * i] == value {
            // Coefficients of modular forms can wrap. Keep this a
            // wrapping binary sum in the checked compiler build too.
            let slot = at + 2 + 2 * i
            g.w.v.rows.d[slot] = g.w.v.rows.d[slot] + k
            if g.w.v.rows.d[at + 2 + 2 * i] == 0 {
                while i + 1 < n {
                    g.w.v.rows.d[at + 2 + 2 * i] = g.w.v.rows.d[at + 4 + 2 * i]
                    g.w.v.rows.d[at + 3 + 2 * i] = g.w.v.rows.d[at + 5 + 2 * i]
                    i += 1
                }
                g.w.v.rows.d[at + 1] = n - 1
            }
            return true
        }
    }
    if n == 4 { return false }
    mut j = n
    while j > i {
        g.w.v.rows.d[at + 2 + 2 * j] = g.w.v.rows.d[at + 2 * j]
        g.w.v.rows.d[at + 3 + 2 * j] = g.w.v.rows.d[at + 1 + 2 * j]
        j -= 1
    }
    g.w.v.rows.d[at + 2 + 2 * i] = k
    g.w.v.rows.d[at + 3 + 2 * i] = value
    g.w.v.rows.d[at + 1] = n + 1
    return true
}

// kx * x + ky * y, or -1 when it needs too many values
fn lp_row_mix(mut g: Cfg, x: int, kx: int, y: int, ky: int) -> int {
    let at = lp_row_new(g, g.w.v.rows.d[x] * kx + g.w.v.rows.d[y] * ky)
    mut i = 0
    while i < g.w.v.rows.d[x + 1] {
        if !lp_row_add(g, at, g.w.v.rows.d[x + 2 + 2 * i] * kx, g.w.v.rows.d[x + 3 + 2 * i]) { return 0 - 1 }
        i += 1
    }
    i = 0
    while i < g.w.v.rows.d[y + 1] {
        if !lp_row_add(g, at, g.w.v.rows.d[y + 2 + 2 * i] * ky, g.w.v.rows.d[y + 3 + 2 * i]) { return 0 - 1 }
        i += 1
    }
    return at
}

// Numbers small enough that sums and products of a few of them are exact
fn lp_row_small(g: Cfg, at: int) -> bool {
    let big = 1 << 40
    if g.w.v.rows.d[at] >= big || g.w.v.rows.d[at] <= 0 - big { return false }
    mut i = 0
    while i < g.w.v.rows.d[at + 1] {
        let k = g.w.v.rows.d[at + 2 + 2 * i]
        if k >= (1 << 20) || k <= 0 - (1 << 20) { return false }
        i += 1
    }
    return true
}

// The linear form of an i64. With `exact` it also holds for the numbers themselves, not only modulo 2^64
fn lp_row(m: Ir, mut g: Cfg, v: int, exact: bool, deep: int) -> int {
    if v >= g.w.v.lmark.n { lp_sync(g, m) }
    if exact { if g.w.v.emark.d[v] == g.w.v.tick { return g.w.v.exa.d[v] } }
    if !exact { if g.w.v.lmark.d[v] == g.w.v.tick { return g.w.v.lin.d[v] } }
    mut at = 0 - 1
    if deep < 24 && m.ins.ty[v] == T_I64() { at = lp_row_of(m, g, v, exact, deep) }
    if at >= 0 && exact { if !lp_row_small(g, at) { at = 0 - 1 } }
    if at < 0 {
        at = lp_row_new(g, 0)
        lp_row_add(g, at, 1, v)
    }
    if exact {
        g.w.v.emark.d[v] = g.w.v.tick
        g.w.v.exa.d[v] = at
    } else {
        g.w.v.lmark.d[v] = g.w.v.tick
        g.w.v.lin.d[v] = at
    }
    return at
}

fn lp_row_of(m: Ir, mut g: Cfg, v: int, exact: bool, deep: int) -> int {
    let op = m.ins.op[v]
    if op == O_CONST() { return lp_row_new(g, m.ins.x[v]) }
    let checked = op == O_SADDT() || op == O_SSUBT() || op == O_SMULT()
    if op == O_ADD() || op == O_SUB() || op == O_SADDT() || op == O_SSUBT() {
        if exact && !checked { if !lp_fits(m, g, v) { return 0 - 1 } }
        let x = lp_row(m, g, m.ins.a[v], exact, deep + 1)
        let y = lp_row(m, g, m.ins.b[v], exact, deep + 1)
        return lp_row_mix(g, x, 1, y, if op == O_ADD() || op == O_SADDT() { 1 } else { 0 - 1 })
    }
    if op == O_NEG() && !exact { return lp_row_mix(g, lp_row(m, g, m.ins.a[v], exact, deep + 1), 0 - 1, lp_row_new(g, 0), 0) }
    if op == O_MUL() || op == O_SMULT() || op == O_SHL() {
        let b = m.ins.b[v]
        if !lp_is_const(m, b) { return 0 - 1 }
        if exact && !checked { if !lp_fits(m, g, v) { return 0 - 1 } }
        let k = if op == O_SHL() { 1 << (m.ins.x[b] & 63) } else { m.ins.x[b] }
        if exact && (k > (1 << 20) || k < 0 - (1 << 20)) { return 0 - 1 }
        let x = lp_row(m, g, m.ins.a[v], exact, deep + 1)
        return lp_row_mix(g, x, k, lp_row_new(g, 0), 0)
    }
    return 0 - 1
}

// Do the rows differ by a constant only? The difference x - y is then in v.far
fn lp_row_apart(mut g: Cfg, x: int, y: int) -> bool {
    let n = g.w.v.rows.d[x + 1]
    if n != g.w.v.rows.d[y + 1] { return false }
    mut i = 0
    while i < 2 * n {
        if g.w.v.rows.d[x + 2 + i] != g.w.v.rows.d[y + 2 + i] { return false }
        i += 1
    }
    g.w.v.far = g.w.v.rows.d[x] - g.w.v.rows.d[y]
    return true
}

// Code for a row in front of the cursor
fn lp_make(mut m: Ir, mut g: Cfg, at: int) -> int {
    mut sum = 0 - 1
    mut i = 0
    let n = g.w.v.rows.d[at + 1]
    while i < n {
        let k = g.w.v.rows.d[at + 2 + 2 * i]
        if k > 0 {
            let t = lp_muli(m, g, g.w.v.rows.d[at + 3 + 2 * i], k)
            sum = if sum < 0 { t } else { lp_add(m, g, sum, t) }
        }
        i += 1
    }
    if sum < 0 { sum = lp_int(m, g, T_I64(), g.w.v.rows.d[at]) } else { sum = lp_addi(m, g, sum, g.w.v.rows.d[at]) }
    i = 0
    while i < n {
        let k = g.w.v.rows.d[at + 2 + 2 * i]
        if k < 0 { sum = lp_sub(m, g, sum, lp_muli(m, g, g.w.v.rows.d[at + 3 + 2 * i], 0 - k)) }
        i += 1
    }
    lp_sync(g, m)
    return sum
}

// The same for a row that is exact at the end of block b: the new value inherits what is known of it
fn lp_make_exact(mut m: Ir, mut g: Cfg, at: int, b: int) -> int {
    let v = lp_make(m, g, at)
    if lp_is_const(m, v) { return v }
    let low = lp_least(m, g, b, at)
    let back = lp_row_mix(g, at, 0 - 1, lp_row_new(g, 0), 0)
    let high = if back >= 0 { lp_least(m, g, b, back) } else { LP_MIN() }
    lp_range(m, g, v, 0)
    if low != LP_MIN() && low > lp_lo(g, v) { g.w.v.lo.d[v] = low }
    if high != LP_MIN() && 0 - high < lp_hi(g, v) { g.w.v.hi.d[v] = 0 - high }
    g.w.v.exa.d[v] = at
    g.w.v.emark.d[v] = g.w.v.tick
    return v
}

// ---- counters --------------------------------------------------------------------------------------
// 0 = no counter, 1 = the header phi v grows by the constant v.step each round, 2 = by the
// value v.stepv that does not change in the loop
fn lp_iv(m: Ir, mut g: Cfg, r: int, v: int) -> int {
    if !lp_is_phi(m, v) || m.ins.ty[v] != T_I64() { return 0 }
    if m.ins.blk[v] != g.w.t.head.d[r] || g.w.t.latch.d[r] < 0 { return 0 }
    let next = lp_phi_of(m, v, g.w.t.latch.d[r])
    let row = lp_row(m, g, next, false, 0)
    let n = g.w.v.rows.d[row + 1]
    if n == 0 || n > 2 { return 0 }
    mut own = 0 - 1
    mut other = 0 - 1
    mut i = 0
    while i < n {
        if g.w.v.rows.d[row + 3 + 2 * i] == v { own = i } else { other = i }
        i += 1
    }
    if own < 0 { return 0 }
    if g.w.v.rows.d[row + 2 + 2 * own] != 1 { return 0 }
    g.w.v.step = g.w.v.rows.d[row]
    if other < 0 { return 1 }
    if g.w.v.step != 0 || g.w.v.rows.d[row + 2 + 2 * other] != 1 { return 0 }
    g.w.v.stepv = g.w.v.rows.d[row + 3 + 2 * other]
    if lp_varies(g, m, r, g.w.v.stepv) { return 0 }
    return 2
}

// The test behind the loop as "goes on while left cc right": cc or -1 when it has another form.
// The left operand changes in the loop, the right one does not.
fn lp_latch_cond(m: Ir, g: Cfg, r: int) -> int {
    let t = m.blk.last[g.w.t.latch.d[r]]
    if m.ins.op[t] != O_BR() || m.ins.b[t] == m.ins.c[t] { return 0 - 1 }
    let c = m.ins.a[t]
    if m.ins.op[c] != O_ICMP() || (m.ins.k[c] >> 8) != T_I64() { return 0 - 1 }
    mut cc = m.ins.k[c] & 255
    if m.ins.b[t] != g.w.t.head.d[r] { cc = lp_not(cc) }
    let left = lp_varies(g, m, r, m.ins.a[c])
    if left == lp_varies(g, m, r, m.ins.b[c]) { return 0 - 1 }
    if !left { cc = lp_swap(cc) }
    return cc
}
fn lp_latch_left(m: Ir, g: Cfg, r: int) -> int {
    let c = m.ins.a[m.blk.last[g.w.t.latch.d[r]]]
    if lp_varies(g, m, r, m.ins.a[c]) { return m.ins.a[c] }
    return m.ins.b[c]
}
fn lp_latch_right(m: Ir, g: Cfg, r: int) -> int {
    let c = m.ins.a[m.blk.last[g.w.t.latch.d[r]]]
    if lp_varies(g, m, r, m.ins.a[c]) { return m.ins.b[c] }
    return m.ins.a[c]
}

// Is the loop left behind its latch only?
fn lp_one_exit(g: Cfg, m: Ir, r: int) -> bool {
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        if b != g.w.t.latch.d[r] {
            if n_succ(m, b) == 0 { return false }
            mut j = 0
            while j < n_succ(m, b) {
                if !lp_in(g.w.t, succ_at(m, b, j), r) { return false }
                j += 1
            }
        }
        i += 1
    }
    return n_succ(m, g.w.t.latch.d[r]) == 2
}

// ---- what the branches in front say --------------------------------------------------------------------
// The least that row `want` can be, given that condition c is true (or false), or MIN
fn lp_cond_says(m: Ir, mut g: Cfg, c: int, truth: bool, want: int, deep: int) -> int {
    let op = m.ins.op[c]
    if op == O_AND() || op == O_OR() { if !lp_is_truth(m, m.ins.a[c]) || !lp_is_truth(m, m.ins.b[c]) { return LP_MIN() } }
    if op == O_AND() && truth && deep < 6 {
        let x = lp_cond_says(m, g, m.ins.a[c], true, want, deep + 1)
        return max2(x, lp_cond_says(m, g, m.ins.b[c], true, want, deep + 1))
    }
    if op == O_OR() && !truth && deep < 6 && m.ins.ty[c] == T_I32() {
        let x = lp_cond_says(m, g, m.ins.a[c], false, want, deep + 1)
        return max2(x, lp_cond_says(m, g, m.ins.b[c], false, want, deep + 1))
    }
    if op != O_ICMP() || (m.ins.k[c] >> 8) != T_I64() { return LP_MIN() }
    let cc = if truth { m.ins.k[c] & 255 } else { lp_not(m.ins.k[c] & 255) }
    if cc == C_NE() || cc > C_GE() { return LP_MIN() }
    let x = lp_row(m, g, m.ins.a[c], true, 0)
    let y = lp_row(m, g, m.ins.b[c], true, 0)
    let least = if cc == C_LT() || cc == C_GT() { 1 } else { 0 }
    mut best = LP_MIN()
    if cc == C_LT() || cc == C_LE() || cc == C_EQ() {
        let k = lp_row_mix(g, y, 1, x, 0 - 1)
        if k >= 0 { if lp_row_apart(g, want, k) { best = least + g.w.v.far } }
    }
    if cc == C_GT() || cc == C_GE() || cc == C_EQ() {
        let k = lp_row_mix(g, x, 1, y, 0 - 1)
        if k >= 0 { if lp_row_apart(g, want, k) { best = max2(best, least + g.w.v.far) } }
    }
    return best
}

// The largest number that divides all factors of a row, 1 when there are none
fn lp_row_common(g: Cfg, at: int) -> int {
    mut d = 0
    mut i = 0
    while i < g.w.v.rows.d[at + 1] {
        mut x = g.w.v.rows.d[at + 2 + 2 * i]
        if x < 0 { x = 0 - x }
        while x > 0 {
            let y = d % x
            d = x
            x = if y < 0 { 0 } else { y }
        }
        i += 1
    }
    return max2(d, 1)
}

// The least a row can be at the end of block b, by ranges, by the branches that lead there and by the checks in front
fn lp_least(m: Ir, mut g: Cfg, b: int, want: int) -> int {
    let d = lp_row_common(g, want)
    if d > 1 && d < (1 << 20) {
        // What is known speaks of values, not of eight times their number
        let part = lp_row_new(g, 0)
        mut i = 0
        while i < 2 * g.w.v.rows.d[want + 1] {
            g.w.v.rows.d[part + 2 + i] = if (i & 1) == 0 { g.w.v.rows.d[want + 2 + i] / d } else { g.w.v.rows.d[want + 2 + i] }
            i += 1
        }
        g.w.v.rows.d[part + 1] = g.w.v.rows.d[want + 1]
        let least = lp_least_of(m, g, b, part)
        if least == LP_MIN() || lp_mul_wraps(least, d) { return LP_MIN() }
        return lp_add_sat(least * d, g.w.v.rows.d[want])
    }
    return lp_least_of(m, g, b, want)
}

fn lp_least_of(m: Ir, mut g: Cfg, b: int, want: int) -> int {
    mut best = g.w.v.rows.d[want]
    mut i = 0
    while i < g.w.v.rows.d[want + 1] {
        let k = g.w.v.rows.d[want + 2 + 2 * i]
        let v = g.w.v.rows.d[want + 3 + 2 * i]
        lp_range(m, g, v, 0)
        let end = if k > 0 { lp_lo(g, v) } else { lp_hi(g, v) }
        if lp_mul_wraps(end, k) { best = LP_MIN() } else if best != LP_MIN() { best = lp_add_sat(best, end * k) }
        i += 1
    }
    // A row without values is a number, and at the entry there is nothing in front
    if g.w.v.rows.d[want + 1] == 0 { return best }
    i = 0
    while i < g.w.v.checks.n {
        let c = g.w.v.checks.d[i]
        if lp_passed(m, g, c, b) { best = max2(best, lp_check_says(m, g, c, want)) }
        i += 1
    }
    mut at = b
    mut left = 40
    while left > 0 {
        if n_preds(g, at) == 1 {
            let p = pred_at(g, at, 0)
            let t = m.blk.last[p]
            if m.ins.op[t] == O_BR() && m.ins.b[t] != m.ins.c[t] {
                best = max2(best, lp_cond_says(m, g, m.ins.a[t], m.ins.b[t] == at, want, 0))
            }
        }
        if g.num.d[at] <= 0 { return best }
        at = g.order.d[g.idom.d[g.num.d[at]]]
        left -= 1
    }
    return best
}

// The least that row `want` can be because check c has passed, or MIN
fn lp_check_says(m: Ir, mut g: Cfg, c: int, want: int) -> int {
    if m.ins.op[c] == O_CHK() { return lp_cond_says(m, g, m.ins.a[c], true, want, 0) }
    let x = lp_row(m, g, m.ins.a[c], true, 0)
    mut best = LP_MIN()
    if lp_row_apart(g, want, x) { best = g.w.v.far }
    let k = lp_row_mix(g, lp_row(m, g, m.ins.b[c], true, 0), 1, x, 0 - 1)
    if k >= 0 { if lp_row_apart(g, want, k) { best = max2(best, 1 + g.w.v.far) } }
    return best
}

// The least that y - x can be at the end of block b
fn lp_order(m: Ir, mut g: Cfg, b: int, x: int, y: int) -> int {
    let k = lp_row_mix(g, lp_row(m, g, y, true, 0), 1, lp_row(m, g, x, true, 0), 0 - 1)
    if k < 0 { return LP_MIN() }
    return lp_least(m, g, b, k)
}

// ---- rounds ----------------------------------------------------------------------------------------------
// The value of v in the first round, for values that depend on counters by linear arithmetic:
// a row whose counters are replaced by their start values, or -1
fn lp_row_first(m: Ir, mut g: Cfg, r: int, v: int) -> int {
    let row = lp_row(m, g, v, true, 0)
    mut at = lp_row_new(g, g.w.v.rows.d[row])
    mut i = 0
    while i < g.w.v.rows.d[row + 1] && at >= 0 {
        let k = g.w.v.rows.d[row + 2 + 2 * i]
        let u = g.w.v.rows.d[row + 3 + 2 * i]
        if lp_varies(g, m, r, u) {
            if lp_iv(m, g, r, u) == 0 { return 0 - 1 }
            let start = lp_row(m, g, lp_phi_of(m, u, g.w.t.pre.d[r]), true, 0)
            at = lp_row_mix(g, at, 1, start, k)
        } else if !lp_row_add(g, at, k, u) {
            return 0 - 1
        }
        i += 1
    }
    return at
}

// A row, right modulo 2^64, with every counter at its first value; -1 when it has other changing values
fn lp_row_first_of(m: Ir, mut g: Cfg, r: int, row: int) -> int {
    mut at = lp_row_new(g, g.w.v.rows.d[row])
    mut i = 0
    while i < g.w.v.rows.d[row + 1] && at >= 0 {
        let k = g.w.v.rows.d[row + 2 + 2 * i]
        let u = g.w.v.rows.d[row + 3 + 2 * i]
        if lp_varies(g, m, r, u) {
            if lp_iv(m, g, r, u) == 0 { return 0 - 1 }
            at = lp_row_mix(g, at, 1, lp_row(m, g, lp_phi_of(m, u, g.w.t.pre.d[r]), false, 0), k)
        } else if !lp_row_add(g, at, k, u) {
            return 0 - 1
        }
        i += 1
    }
    return at
}

// Change of a row from one round to the next: 1 and v.step, or 0 when it is not constant
fn lp_row_step(m: Ir, mut g: Cfg, r: int, row: int) -> int {
    mut sum = 0
    mut i = 0
    while i < g.w.v.rows.d[row + 1] {
        let u = g.w.v.rows.d[row + 3 + 2 * i]
        if lp_varies(g, m, r, u) {
            if lp_iv(m, g, r, u) != 1 { return 0 }
            sum += g.w.v.rows.d[row + 2 + 2 * i] * g.w.v.step
        }
        i += 1
    }
    g.w.v.step = sum
    return 1
}

// The value of row `at` in the last round, a row again or -1; lp_trip must have answered
fn lp_row_last(m: Ir, mut g: Cfg, r: int, at: int) -> int {
    mut sum = lp_row_new(g, g.w.v.rows.d[at])
    mut i = 0
    while i < g.w.v.rows.d[at + 1] && sum >= 0 {
        let k = g.w.v.rows.d[at + 2 + 2 * i]
        let u = g.w.v.rows.d[at + 3 + 2 * i]
        if lp_varies(g, m, r, u) {
            if lp_iv(m, g, r, u) != 1 { return 0 - 1 }
            let grown = g.w.v.step * k
            sum = lp_row_mix(g, sum, 1, lp_row(m, g, lp_phi_of(m, u, g.w.t.pre.d[r]), true, 0), k)
            if sum >= 0 { sum = lp_row_mix(g, sum, 1, g.w.v.turns, grown) }
        } else if !lp_row_add(g, sum, k, u) {
            return 0 - 1
        }
        i += 1
    }
    return sum
}

// Rounds the test behind the loop allows, as an unsigned number in v.trip, put in front of the
// cursor, which must stand in the preheader. v.most is an upper limit (MAX = unknown). When v.exact
// is false the loop may do something else in its last round (overflow of the counter), and
// everything that counts on v.trip has to leave that round to the loop itself.
fn lp_trip(mut m: Ir, mut g: Cfg, r: int) -> bool {
    mut cc = lp_latch_cond(m, g, r)
    if cc < 0 { return false }
    if cc == C_NE() { return lp_trip_until(m, g, r) }
    let x = lp_latch_left(m, g, r)
    let bound = lp_latch_right(m, g, r)
    let row = lp_row(m, g, x, false, 0)
    if lp_row_step(m, g, r, row) == 0 { return false }
    let s = g.w.v.step
    if s == 0 || s == LP_MIN() { return false }
    let first = lp_row_first(m, g, r, x)
    if first < 0 { return false }
    let last = lp_row(m, g, bound, true, 0)
    let up = s > 0
    let size = if up { s } else { 0 - s }
    // How far the first test is from the bound, counted in the direction of the loop
    mut way = if up { lp_row_mix(g, last, 1, first, 0 - 1) } else { lp_row_mix(g, first, 1, last, 0 - 1) }
    if way < 0 { return false }
    let pre = g.w.t.pre.d[r]
    let least = lp_least(m, g, pre, way)
    if cc >= C_ULT() {
        lp_range(m, g, x, 0)
        lp_range(m, g, bound, 0)
        if lp_lo(g, x) < 0 || lp_lo(g, bound) < 0 { return false }
        cc = if cc == C_ULT() { C_LT() } else if cc == C_ULE() { C_LE() } else if cc == C_UGT() { C_GT() } else { C_GE() }
    }
    lp_range(m, g, bound, 0)
    let margin = if up { lp_sub_sat(LP_MAX(), lp_hi(g, bound)) } else { lp_sub_sat(lp_lo(g, bound), LP_MIN()) }
    if cc == C_EQ() || (cc == C_LT() || cc == C_LE()) != up { return false }
    // The value that ends the loop must exist in 64 bits
    g.w.v.exact = margin >= if cc == C_LE() || cc == C_GE() { size } else { size - 1 }
    let closed = cc == C_LE() || cc == C_GE()
    lp_most(m, g, way, size)
    let extra = if closed { size } else { size - 1 }
    // Without a test in front the loop runs once even when the first test fails
    if least < 0 - extra { return lp_trip_guarded(m, g, first, last, up, closed, size) }
    way = lp_row_mix(g, way, 1, lp_row_new(g, extra), 1)
    if size == 1 {
        g.w.v.turns = way
        g.w.v.trip = lp_make_exact(m, g, lp_row_mix(g, way, 1, lp_row_new(g, 1), 1), pre)
    } else {
        let whole = lp_make(m, g, way)
        let n = lp_divide(m, g, whole, lp_int(m, g, T_I64(), size))
        lp_sync(g, m)
        g.w.v.turns = lp_row(m, g, n, true, 0)
        g.w.v.trip = lp_addi(m, g, n, 1)
    }
    lp_sync(g, m)
    return true
}

// Steps of one until the counter meets the bound: right modulo 2^64, whatever the numbers are
fn lp_trip_until(mut m: Ir, mut g: Cfg, r: int) -> bool {
    let row = lp_row(m, g, lp_latch_left(m, g, r), false, 0)
    if lp_row_step(m, g, r, row) == 0 { return false }
    let s = g.w.v.step
    if s != 1 && s != 0 - 1 { return false }
    let first = lp_row_first_of(m, g, r, row)
    if first < 0 { return false }
    let way = lp_row_mix(g, lp_row(m, g, lp_latch_right(m, g, r), false, 0), s, first, 0 - s)
    if way < 0 { return false }
    g.w.v.exact = true
    g.w.v.most = if g.w.v.rows.d[way + 1] == 0 && g.w.v.rows.d[way] >= 0 { lp_add_sat(g.w.v.rows.d[way], 1) } else { LP_MAX() }
    g.w.v.turns = way
    g.w.v.trip = lp_make(m, g, lp_row_mix(g, way, 1, lp_row_new(g, 1), 1))
    return true
}

fn lp_most(m: Ir, mut g: Cfg, way: int, size: int) {
    // The largest value of the way is the smallest one of its negative, turned round
    let back = lp_row_mix(g, way, 0 - 1, lp_row_new(g, 0), 0)
    mut top = LP_MIN()
    if back >= 0 { top = lp_least(m, g, g.order.d[0], back) }
    g.w.v.most = if top == LP_MIN() || top > 0 { LP_MAX() } else { lp_add_sat((0 - top) / size, 2) }
}

fn lp_divide(mut m: Ir, g: Cfg, n: int, by: int) -> int {
    let d = m.ins.x[by]
    mut s = 0
    while s < 62 && (1 << s) < d { s += 1 }
    if (1 << s) == d { return lp_bin(m, g, O_SHR(), T_I64(), n, lp_int(m, g, T_I64(), s)) }
    if lp_is_const(m, n) { if m.ins.x[n] >= 0 { return lp_int(m, g, T_I64(), m.ins.x[n] / d) } }
    return lp_bin(m, g, O_UDIV(), T_I64(), n, by)
}

// The same when the first test may fail: one round then
fn lp_trip_guarded(mut m: Ir, mut g: Cfg, first: int, last: int, up: bool, closed: bool, size: int) -> bool {
    let a = lp_make(m, g, first)
    let b = lp_make(m, g, last)
    let near = if up { a } else { b }
    let far = if up { b } else { a }
    let on = lp_cmp(m, g, if closed { C_LE() } else { C_LT() }, near, far)
    let way = lp_addi(m, g, lp_sub(m, g, far, near), if closed { size } else { size - 1 })
    let n = lp_addi(m, g, lp_divide(m, g, way, lp_int(m, g, T_I64(), size)), 1)
    g.w.v.trip = lp_select(m, g, on, n, lp_int(m, g, T_I64(), 1))
    lp_sync(g, m)
    g.w.v.turns = lp_row_mix(g, lp_row(m, g, g.w.v.trip, true, 0), 1, lp_row_new(g, 1), 0 - 1)
    return true
}

// ---- memory --------------------------------------------------------------------------------------------------
fn lp_mem_size(f: int) -> int {
    if f <= M_I8() { return 1 }
    if f <= M_I16() || f == M_F16() || f == M_BF16() { return 2 }
    if f == M_I64() || f == M_F64() { return 8 }
    if f == M_V() { return 16 }
    return 4
}
fn lp_mem_fmt(m: Ir, v: int) -> int { return m.ins.k[v] & 15 }
fn lp_mem_scale(m: Ir, v: int) -> int { return (m.ins.k[v] >> 4) & 15 }
fn lp_mem_tag(m: Ir, v: int) -> int { return m.ins.k[v] >> 16 }
fn lp_is_access(m: Ir, v: int) -> bool { return m.ins.op[v] == O_LOAD() || m.ins.op[v] == O_STORE() }

// The address of a load or store as a row, -1 when it needs too many values
fn lp_address(m: Ir, mut g: Cfg, v: int) -> int {
    let base = lp_row(m, g, m.ins.a[v], false, 0)
    let off = lp_row_new(g, m.ins.x[v])
    if m.ins.b[v] < 0 { return lp_row_mix(g, base, 1, off, 1) }
    let index = lp_row(m, g, m.ins.b[v], false, 0)
    let sum = lp_row_mix(g, base, 1, index, 1 << lp_mem_scale(m, v))
    if sum < 0 { return 0 - 1 }
    return lp_row_mix(g, sum, 1, off, 1)
}

// The object an address points into: a slot or data by its instruction or name, or what is known of others
fn RT_ANY() -> int { return 0 }
fn RT_CALLER() -> int { return 1 }      // comes from a parameter: no slot of this function
fn RT_SLOT() -> int { return 2 }        // v.far = the slot
fn RT_DATA() -> int { return 3 }        // v.far = the name
fn RT_FRESH() -> int { return 4 }       // v.far = the phi that has the address of memory taken from a region (is_fresh in opt_gvn.r)

// An address computed from the address of one object never reaches another one, so the base decides
fn lp_root(m: Ir, mut g: Cfg, v: int) -> int {
    let row = lp_row(m, g, m.ins.a[v], false, 0)
    mut kind = RT_CALLER()
    mut i = 0
    while i < g.w.v.rows.d[row + 1] {
        let u = g.w.v.rows.d[row + 3 + 2 * i]
        let op = m.ins.op[u]
        if g.w.v.rows.d[row + 2 + 2 * i] == 1 {
            if op == O_SLOT() {
                g.w.v.far = u
                return RT_SLOT()
            }
            if op == O_ADDR() {
                g.w.v.far = m.ins.x[u]
                return RT_DATA()
            }
            if op == O_PHI() { if is_fresh(m, u) { g.w.v.far = u ; return RT_FRESH() } }
        }
        if op != O_PARAM() { kind = RT_ANY() }
        i += 1
    }
    return kind
}

// ---- what is valid ----------------------------------------------------------------------------------------------------
// How far an address with this step moves at most until the last round that the test of the counter lets in: a row,
// -1 when it cannot be told. Round k is reached when the test has passed in round k - 1. The value it looks at has
// then moved k - 1 times and is still on the right side of the bound, which limits k, whatever the bound is.
fn lp_way(m: Ir, mut g: Cfg, r: int, step: int) -> int {
    if step == 0 { return lp_row_new(g, 0) }
    let cc = lp_latch_cond(m, g, r)
    if cc < C_LT() || cc > C_GE() || !lp_ends(m, g, r) { return 0 - 1 }
    let x = lp_latch_left(m, g, r)
    if lp_row_step(m, g, r, lp_row(m, g, x, false, 0)) == 0 { return 0 - 1 }
    let s = g.w.v.step
    let first = lp_row_first(m, g, r, x)
    if first < 0 || step % s != 0 { return 0 - 1 }
    // |s| * k <= distance of the first tested value from the bound + |s| - (1 when the bound itself does not count)
    let size = if s > 0 { s } else { 0 - s }
    let edge = size - b2i(cc == C_LT() || cc == C_GT())
    let bound = lp_row(m, g, lp_latch_right(m, g, r), true, 0)
    let way = if s > 0 { lp_row_mix(g, bound, 1, first, 0 - 1) } else { lp_row_mix(g, first, 1, bound, 0 - 1) }
    if way < 0 { return 0 - 1 }
    return lp_row_mix(g, way, step / size, lp_row_new(g, edge * (step / size)), 1)
}

// Is load v an in-bounds load from immutable static data?
fn lp_is_ro_const(m: Ir, v: int) -> bool {
    if m.ins.op[v] != O_LOAD() || m.ins.b[v] >= 0 || m.ins.a[v] < 0 { return false }
    if m.ins.op[m.ins.a[v]] != O_ADDR() { return false }
    let off = m.ins.x[v]
    if off < 0 { return false }
    let name = m.ins.x[m.ins.a[v]]
    let sz = lp_mem_size(lp_mem_fmt(m, v))
    mut di = 0
    while di < m.dat.name.n {
        if m.dat.name.d[di] == name {
            return m.dat.mode.d[di] == 0 && off + sz <= m.dat.size.d[di]
        }
        di += 1
    }
    return false
}

// Does access v stay inside one extent in every round that the counter allows, reached or not?
fn lp_valid(m: Ir, mut g: Cfg, r: int, v: int) -> bool {
    if lp_is_ro_const(m, v) { return true }
    if g.w.v.extents.n == 0 { return false }
    let row = lp_address(m, g, v)
    if row < 0 { return false }
    if lp_row_step(m, g, r, row) == 0 { return false }
    let step = g.w.v.step
    let first = lp_row_first_of(m, g, r, row)
    if first < 0 { return false }
    let way = lp_way(m, g, r, step)
    if way < 0 { return false }
    mut i = 0
    while i < g.w.v.extents.n {
        if lp_valid_in(m, g, r, g.w.v.extents.d[i], first, way, step, lp_mem_size(lp_mem_fmt(m, v))) { return true }
        i += 1
    }
    return false
}

fn lp_valid_in(m: Ir, mut g: Cfg, r: int, e: int, first: int, way: int, step: int, size: int) -> bool {
    if m.ins.blk[e] < 0 || !dominates(g, m.ins.blk[e], g.w.t.pre.d[r]) { return false }
    if lp_varies(g, m, r, m.ins.a[e]) || lp_varies(g, m, r, m.ins.b[e]) { return false }
    let low = lp_row_mix(g, first, 1, lp_row(m, g, m.ins.a[e], false, 0), 0 - 1)
    if low < 0 { return false }
    // Bytes behind the access in the first round
    let all = lp_row_mix(g, lp_row(m, g, m.ins.b[e], true, 0), m.ins.x[e], lp_row_new(g, 0 - size), 1)
    if all < 0 { return false }
    let high = lp_row_mix(g, all, 1, low, 0 - 1)
    if high < 0 { return false }
    let pre = g.w.t.pre.d[r]
    if lp_least(m, g, pre, low) < 0 || lp_least(m, g, pre, high) < 0 { return false }
    if step == 0 { return true }
    let last = if step > 0 { lp_row_mix(g, high, 1, way, 0 - 1) } else { lp_row_mix(g, low, 1, way, 1) }
    if last < 0 { return false }
    return lp_least(m, g, pre, last) >= 0
}

// Can a store and another access meet, in any two rounds of any loop?
fn lp_may_meet(m: Ir, mut g: Cfg, s: int, v: int) -> bool {
    if lp_mem_tag(m, s) != 0 && lp_mem_tag(m, v) != 0 && lp_mem_tag(m, s) != lp_mem_tag(m, v) { return false }
    return lp_may_touch(m, g, s, v)
}

// The same without tags: they speak of accesses that are made, not of those that a condition skips
fn lp_may_touch(m: Ir, mut g: Cfg, s: int, v: int) -> bool {
    if ((m.ins.k[s] ^ m.ins.k[v]) & MF_RO()) != 0 { return false }
    let rx = lp_root(m, g, s)
    let ox = g.w.v.far
    let ry = lp_root(m, g, v)
    let oy = g.w.v.far
    if rx >= RT_SLOT() && ry >= RT_SLOT() { if rx != ry || ox != oy { return false } }
    if (rx == RT_SLOT() || rx == RT_FRESH()) && ry == RT_CALLER() || rx == RT_CALLER() && (ry == RT_SLOT() || ry == RT_FRESH()) { return false }
    return true
}

// The same for addresses that do not change while the loop runs
fn lp_cells_meet(m: Ir, mut g: Cfg, s: int, v: int) -> bool {
    if !lp_may_meet(m, g, s, v) { return false }
    let x = lp_address(m, g, s)
    let y = lp_address(m, g, v)
    if x < 0 || y < 0 { return true }
    if !lp_row_apart(g, x, y) { return true }
    let d = g.w.v.far
    return d < lp_mem_size(lp_mem_fmt(m, v)) && 0 - d < lp_mem_size(lp_mem_fmt(m, s))
}

// Access w moves with the rounds of loop r, access s stays at its place. Does w begin beside the place and move away from it? So it is with
// bodies[j] for j in i + 1..n and bodies[i]
fn lp_moves_away(m: Ir, mut g: Cfg, r: int, w: int, s: int) -> bool {
    let x = lp_address(m, g, w)
    let at = lp_address(m, g, s)
    if x < 0 || at < 0 { return false }
    if lp_row_step(m, g, r, x) == 0 { return false }
    let step = g.w.v.step
    let first = lp_row_first_of(m, g, r, x)
    if first < 0 || step == 0 { return false }
    if !lp_row_apart(g, first, at) { return false }
    let far = g.w.v.far
    if step > 0 { return far >= lp_mem_size(lp_mem_fmt(m, s)) }
    return 0 - far >= lp_mem_size(lp_mem_fmt(m, w))
}

fn lp_row_varies(m: Ir, g: Cfg, r: int, row: int) -> bool {
    if row < 0 { return true }
    mut i = 0
    while i < g.w.v.rows.d[row + 1] {
        if lp_varies(g, m, r, g.w.v.rows.d[row + 3 + 2 * i]) { return true }
        i += 1
    }
    return false
}
