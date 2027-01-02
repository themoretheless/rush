// Vectoriser: innermost loops with vectors of 128 bits. This file finds out what becomes of every
// value, vec_code.r writes the code.
//
// One vector does `rounds` rounds of the loop. A value has one lane per round, and the lanes are as
// wide as somebody looks at, not as the type says: int arithmetic on bytes that ends in a byte stays
// in bytes. All bits of a lane are the low bits of the number. Truth values are masks. Blocks that run
// only in some rounds are computed in all of them, and masks choose at the joins.
//
// The loop itself stays behind the vector loops for the rounds that are left, with all its checks.

fn VK_INT() -> int { return 1 }
fn VK_FLT() -> int { return 2 }
fn VK_BIT() -> int { return 3 }         // 0 or 1, held as a mask
fn VK_IV() -> int { return 4 }          // counter
fn VK_RED() -> int { return 5 }         // part of a reduction: need = its row, wide = the condition under which it counts

// Why a loop has no vector code
fn NO_EXITS() -> int { return 1 }
fn NO_COUNT() -> int { return 2 }
fn NO_SIZE() -> int { return 3 }
fn NO_CALL() -> int { return 4 }
fn NO_CHAIN() -> int { return 5 }
fn NO_ADDRESS() -> int { return 6 }
fn NO_PAIR() -> int { return 7 }
fn NO_GUARD() -> int { return 8 }
fn NO_ORDER() -> int { return 9 }
fn NO_TESTS() -> int { return 10 }
fn NO_WATCH() -> int { return 11 }
fn NO_LANES() -> int { return 12 }
fn NO_GAIN() -> int { return 13 }
fn NO_ROUNDS() -> int { return 14 }
fn NO_CODE() -> int { return 15 }

fn vec_reason(why: int) -> str {
    if why == NO_EXITS() { return "the loop can be left in several places" }
    if why == NO_COUNT() { return "the number of rounds is not known in front of the loop" }
    if why == NO_SIZE() { return "the loop is large" }
    if why == NO_CALL() { return "an operation has no vector form (a call, a division)" }
    if why == NO_CHAIN() { return "a round needs a result of the round before" }
    if why == NO_ADDRESS() { return "an address does not grow by one or two elements per round" }
    if why == NO_PAIR() { return "only one half of a pair is stored" }
    if why == NO_GUARD() { return "memory is only accessed under a condition" }
    if why == NO_ORDER() { return "rounds next to each other use the same memory" }
    if why == NO_TESTS() { return "too many pairs of arrays could overlap" }
    if why == NO_WATCH() { return "a checked sum of large numbers in a loop that stores" }
    if why == NO_LANES() { return "numbers of 64 bits are multiplied, or shifted by a variable count" }
    if why == NO_GAIN() { return "vectors would not be faster" }
    if why == NO_ROUNDS() { return "the loop has too few rounds" }
    return "no code for one of the operations"
}

fn ve_no(mut g: Cfg, why: int) -> bool {
    if g.w.x.now.why == 0 { g.w.x.now.why = why }
    return false
}

fn ve_inside(g: Cfg, v: int) -> bool { return v >= 0 && v < g.w.x.mark.n && g.w.x.mark.d[v] == g.w.x.tick }
fn ve_kind(g: Cfg, v: int) -> int { if ve_inside(g, v) { return g.w.x.kind.d[v] } ; return 0 }

fn ve_room(mut g: Cfg, m: Ir) {
    let n = m.ins.n
    if g.w.x.mark.n >= n { return }
    lp_room(g.w.x.mark, n)
    lp_room(g.w.x.kind, n)
    lp_room(g.w.x.need, n)
    lp_room(g.w.x.wide, n)
    lp_room(g.w.x.row, n)
    lp_room(g.w.x.uses, n)
    lp_room(g.w.x.have, n)
    lp_room(g.w.x.hmark, n)
}

fn ve_enter(mut g: Cfg, v: int, kind: int) {
    g.w.x.mark.d[v] = g.w.x.tick
    g.w.x.kind.d[v] = kind
    g.w.x.need.d[v] = 0
    g.w.x.wide.d[v] = 0
    g.w.x.row.d[v] = 0 - 1
    g.w.x.uses.d[v] = 0
}

// ---- how many bits tell a number -------------------------------------------------------------
fn ve_signed(m: Ir, mut g: Cfg, v: int, w: int) -> bool {
    if w >= 64 { return true }
    lp_range(m, g, v, 0)
    return lp_within(g, v, 0 - (1 << (w - 1)), (1 << (w - 1)) - 1)
}
fn ve_plain(m: Ir, mut g: Cfg, v: int, w: int) -> bool {
    lp_range(m, g, v, 0)
    return lp_lo(g, v) >= 0 && (w >= 64 || lp_hi(g, v) < (1 << w))
}
// The narrowest lane from which the number can be restored, by its sign or with zeros
fn ve_tells(m: Ir, mut g: Cfg, v: int) -> int {
    // A part of a larger number is read with lanes of that number: cutting it down again only for a test costs more than wide lanes
    if ve_inside(g, v) && m.ins.op[v] == O_LOAD() && g.w.x.mem.n > 0 {
        let i = g.w.x.row.d[v]
        if i >= 0 && i < g.w.x.mem.n { if g.w.x.mem.d[i] == v && ve_is_part(m, g, i) { return g.w.x.mem.d[i + MM_SIZE()] * 8 } }
    }
    mut w = 8
    while w < 64 && !ve_signed(m, g, v, w) && !ve_plain(m, g, v, w) { w = w * 2 }
    return w
}
// The same for two numbers that are compared: both by the sign or both with zeros
fn ve_pair(m: Ir, mut g: Cfg, a: int, b: int) -> int {
    mut w = 8
    while w < 64 && !(ve_signed(m, g, a, w) && ve_signed(m, g, b, w)) && !(ve_plain(m, g, a, w) && ve_plain(m, g, b, w)) { w = w * 2 }
    return w
}
fn ve_lane(bits: int) -> int { if bits <= 8 { return 8 } ; if bits <= 16 { return 16 } ; if bits <= 32 { return 32 } ; return 64 }
fn ve_bits(x: int) -> int {
    mut n = 0
    while n < 63 && (x >> n) != 0 { n += 1 }
    return n
}
fn ve_type_bits(ty: int) -> int { if ty == T_I32() || ty == T_F32() { return 32 } ; return 64 }

// ---- conditions under which blocks run -----------------------------------------------------------
// -1 = always, -2 = never, else a row of gd: kind, left, right, wanted, place of its mask.
// Kind 0: left holds and the truth value right is `wanted`. Kind 1: left or right. Kind 2: left and right.
// Kind 3: the round is not one of the first `right` rounds of the vector.
fn GD_ROW() -> int { return 5 }

fn ve_guard_row(mut g: Cfg, kind: int, a: int, b: int, wanted: int) -> int {
    mut i = 0
    while i < g.w.x.gd.n {
        if g.w.x.gd.d[i] == kind && g.w.x.gd.d[i + 1] == a && g.w.x.gd.d[i + 2] == b && g.w.x.gd.d[i + 3] == wanted { return i }
        i += GD_ROW()
    }
    ints_push(g.w.x.gd, kind)
    ints_push(g.w.x.gd, a)
    ints_push(g.w.x.gd, b)
    ints_push(g.w.x.gd, wanted)
    ints_push(g.w.x.gd, 0 - 1)
    return i
}

fn ve_or(mut g: Cfg, a: int, b: int) -> int {
    if a == 0 - 2 { return b }
    if b == 0 - 2 || a == b { return a }
    if a < 0 || b < 0 { return 0 - 1 }
    if g.w.x.gd.d[a] == 0 && g.w.x.gd.d[b] == 0 && g.w.x.gd.d[a + 1] == g.w.x.gd.d[b + 1] && g.w.x.gd.d[a + 2] == g.w.x.gd.d[b + 2] { return g.w.x.gd.d[a + 1] }
    return ve_guard_row(g, 1, a, b, 0)
}

// Does the condition a hold whenever b does, because b was made from it?
fn ve_implied(g: Cfg, a: int, b: int) -> bool {
    mut x = b
    while x >= 0 {
        if x == a { return true }
        if g.w.x.gd.d[x] == 1 { return false }
        x = g.w.x.gd.d[x + 1]
    }
    return false
}

fn ve_and(mut g: Cfg, a: int, b: int) -> int {
    if a == 0 - 2 || b == 0 - 2 { return 0 - 2 }
    if a == 0 - 1 || ve_implied(g, a, b) { return b }
    if b == 0 - 1 || ve_implied(g, b, a) { return a }
    return ve_guard_row(g, 2, a, b, 0)
}

// The condition under which the loop goes from block p to its successor number i. Turns in which a round
// leaves the loop are left to the loop itself, so a branch that may leave tells nothing
fn ve_edge(m: Ir, mut g: Cfg, p: int, i: int) -> int {
    let own = g.w.x.guard.d[p]
    let t = m.blk.last[p]
    if m.ins.op[t] != O_BR() || m.ins.b[t] == m.ins.c[t] || !lp_in(g.w.t, succ_at(m, p, 1 - i), g.w.x.now.r) { return own }
    return ve_guard_row(g, 0, own, m.ins.a[t], 1 - i)
}

fn ve_edge_to(m: Ir, mut g: Cfg, p: int, b: int) -> int {
    mut i = 0
    while i < n_succ(m, p) && succ_at(m, p, i) != b { i += 1 }
    return ve_edge(m, g, p, i)
}

fn ve_guards(m: Ir, mut g: Cfg, r: int) {
    lp_room(g.w.x.guard, m.blk.n)
    g.w.x.gd.n = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        mut own = 0 - 2
        if i == 0 { own = 0 - 1 } else {
            mut k = 0
            while k < n_preds(g, b) {
                own = ve_or(g, own, ve_edge_to(m, g, pred_at(g, b, k), b))
                k += 1
            }
        }
        g.w.x.guard.d[b] = own
        i += 1
    }
}

// ---- what stands in the loop -----------------------------------------------------------------------
fn ve_known(op: int) -> bool {
    if op >= O_ADD() && op <= O_SAR() { return true }
    if op >= O_SMIN() && op <= O_NOT() { return true }
    if op >= O_ABS() && op <= O_TRUNC() || op == O_POPCNT() || op == O_BSWAP() { return true }
    if op == O_SADDT() || op == O_SSUBT() || op == O_UADDT() || op == O_USUBT() { return true }
    if op >= O_FADD() && op <= O_SELECT() { return true }
    return op == O_LOAD() || op == O_STORE() || op == O_CHKIDX() || op == O_CHK() || op == O_PHI()
}

fn ve_count_uses(m: Ir, mut g: Cfg, v: int) {
    let n = n_uses(m, v)
    mut k = 0
    while k < n {
        let u = use_at(m, v, k)
        if ve_inside(g, u) { g.w.x.uses.d[u] += 1 }
        k += 1
    }
}

fn ve_list(m: Ir, mut g: Cfg, r: int) -> bool {
    let h = g.w.t.head.d[r]
    g.w.x.list.n = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.ty[v] == T_V() { return ve_no(g, NO_CALL()) }
            if m.ins.op[v] == O_EXTENT() {
                // It says something about memory and does nothing
            } else if !is_term(m, v) {
                if !ve_known(m.ins.op[v]) && !((g.w.x.now.scalar || g.w.x.ranges.thin.n > 0) && m.ins.op[v] == O_SMULT()) { return ve_no(g, NO_CALL()) }
                ve_enter(g, v, 0)
                if !lp_is_phi(m, v) || b != h { ints_push(g.w.x.list, v) }
            } else if m.ins.op[v] != O_BR() && m.ins.op[v] != O_JMP() {
                return ve_no(g, NO_CALL())
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    ve_exits(m, g, r)
    i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            ve_count_uses(m, g, v)
            v = m.ins.nx[v]
        }
        i += 1
    }
    return true
}

// Rows of bad: a check, or a condition that leaves the loop when it is true or false, and its block
fn BD_ROW() -> int { return 3 }
fn BD_VALUE() -> int { return 0 }
fn BD_KIND() -> int { return 1 }
fn BD_BLOCK() -> int { return 2 }
fn BK_CHECK() -> int { return 0 }
fn BK_TRUE() -> int { return 1 }
fn BK_FALSE() -> int { return 2 }

fn ve_bad(mut g: Cfg, v: int, kind: int, b: int) {
    ints_push(g.w.x.bad, v)
    ints_push(g.w.x.bad, kind)
    ints_push(g.w.x.bad, b)
}

// Exits in the middle of a round
fn ve_exits(m: Ir, mut g: Cfg, r: int) {
    g.w.x.bad.n = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        let t = m.blk.last[b]
        if b != g.w.t.latch.d[r] && m.ins.op[t] == O_BR() {
            if !lp_in(g.w.t, m.ins.b[t], r) { ve_bad(g, m.ins.a[t], BK_TRUE(), b) }
            else if !lp_in(g.w.t, m.ins.c[t], r) { ve_bad(g, m.ins.a[t], BK_FALSE(), b) }
        }
        i += 1
    }
}

// 0 or 1 whatever happens
fn ve_bit_like(m: Ir, mut g: Cfg, v: int) -> bool {
    if ve_inside(g, v) { return g.w.x.kind.d[v] == VK_BIT() }
    lp_range(m, g, v, 0)
    return lp_within(g, v, 0, 1)
}

fn ve_is_bit(m: Ir, mut g: Cfg, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_ICMP() || op == O_FCMP() { return true }
    if op >= O_SEXT8() && op <= O_TRUNC() { return ve_kind(g, m.ins.a[v]) == VK_BIT() }
    if op != O_AND() && op != O_OR() && op != O_XOR() && op != O_SELECT() && op != O_PHI() { return false }
    let n = n_uses(m, v)
    mut one = false
    mut i = if op == O_SELECT() { 1 } else { 0 }
    while i < n {
        let u = use_at(m, v, i)
        if !ve_bit_like(m, g, u) { return false }
        if ve_inside(g, u) { one = true }
        i += 1
    }
    return one
}

fn ve_kinds(m: Ir, mut g: Cfg) {
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        let ty = m.ins.ty[v]
        if ty == T_F32() || ty == T_F64() { g.w.x.kind.d[v] = VK_FLT() }
        else if ve_is_bit(m, g, v) { g.w.x.kind.d[v] = VK_BIT() }
        else { g.w.x.kind.d[v] = VK_INT() }
        i += 1
    }
}

// ---- lanes of truth values ---------------------------------------------------------------------------
// The narrowest lanes in which the truth value can be worked out without widening
fn ve_bit_width(m: Ir, mut g: Cfg, v: int) -> int {
    if !ve_inside(g, v) { return 64 }
    if g.w.x.kind.d[v] != VK_BIT() { return ve_tells(m, g, v) }
    if g.w.x.wide.d[v] > 0 { return g.w.x.wide.d[v] }
    let op = m.ins.op[v]
    mut w = 64
    if op == O_ICMP() { w = ve_pair(m, g, m.ins.a[v], m.ins.b[v]) }
    else if op == O_FCMP() { w = ve_type_bits(m.ins.k[v] >> 8) }
    else {
        let n = n_uses(m, v)
        mut i = 0
        while i < n {
            w = min2(w, ve_bit_width(m, g, use_at(m, v, i)))
            i += 1
        }
    }
    g.w.x.wide.d[v] = w
    return w
}

fn ve_guard_width(m: Ir, mut g: Cfg, e: int) -> int {
    if e < 0 { return 64 }
    if g.w.x.gd.d[e] == 3 { return 128 / g.w.x.now.rounds }
    let left = ve_guard_width(m, g, g.w.x.gd.d[e + 1])
    if g.w.x.gd.d[e] == 0 { return min2(left, ve_bit_width(m, g, g.w.x.gd.d[e + 2])) }
    return min2(left, ve_guard_width(m, g, g.w.x.gd.d[e + 2]))
}

// ---- reductions ------------------------------------------------------------------------------------------
fn RD_ROW() -> int { return 12 }
fn RD_PHI() -> int { return 0 }
fn RD_OP() -> int { return 1 }          // add, and, or, xor, a minimum or a maximum
fn RD_LANE() -> int { return 2 }        // bits of its lanes
fn RD_MODE() -> int { return 3 }        // RM_*
fn RD_CHECK() -> int { return 4 }       // an addition of it that is checked, or -1
fn RD_SIGN() -> int { return 5 }        // 1 = no addend is negative, -1 = none is positive, 0 = mixed
fn RD_EXT() -> int { return 6 }         // 1 = lanes are extended by their sign
fn RD_NOW() -> int { return 7 }         // the result so far: a vector, or a number in the limited modes
fn RD_ACC() -> int { return 8 }         // place of its registers in parts
fn RD_COUNT() -> int { return 9 }       // registers for one vector
fn RD_START() -> int { return 10 }      // value in front of the loop
fn RD_MASKED() -> int { return 11 }     // a lane may be asked for before any round has added to it

fn RM_LANES() -> int { return 0 }       // lanes as they are, wrapping is right
fn RM_LIMIT() -> int { return 1 }       // lanes hold the exact sum of now.limit rounds
fn RM_WATCH() -> int { return 2 }       // the same, but every step is watched: a large number stops the vector loop

fn ve_red_class(op: int) -> int {
    if op == O_ADD() || op == O_SUB() || op == O_SADDT() || op == O_SSUBT() { return O_ADD() }
    if op >= O_AND() && op <= O_XOR() { return op }
    if op >= O_SMIN() && op <= O_UMAX() { return op }
    if op == O_FMIN() || op == O_FMAX() { return op }
    return 0
}

fn ve_member(g: Cfg, v: int, at: int) -> bool { return ve_kind(g, v) == VK_RED() && g.w.x.need.d[v] == at }

fn ve_member_enter(mut g: Cfg, v: int, at: int) {
    g.w.x.kind.d[v] = VK_RED()
    g.w.x.need.d[v] = at
    g.w.x.wide.d[v] = 0 - 2
}

// The phi p, everything computed from it and the value it gets for the next round are one chain of the
// same operation that nobody else looks at
fn ve_reduction(m: Ir, mut g: Cfg, r: int, p: int) -> bool {
    let at = g.w.x.red.n
    let q = lp_phi_of(m, p, g.w.t.latch.d[r])
    mut class = 0
    mut checked = 0 - 1
    ve_member_enter(g, p, at)
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        let n = n_uses(m, v)
        mut hits = 0
        mut k = 0
        while k < n {
            if ve_member(g, use_at(m, v, k), at) { hits += 1 }
            k += 1
        }
        if hits > 0 {
            let op = m.ins.op[v]
            let c = ve_red_class(op)
            if op == O_PHI() {
                if hits != n { return false }
            } else if op == O_SELECT() {
                if hits != 2 || ve_member(g, m.ins.a[v], at) { return false }
            } else {
                if c == 0 || hits != 1 || (class != 0 && class != c) { return false }
                if (op == O_SUB() || op == O_SSUBT()) && !ve_member(g, m.ins.a[v], at) { return false }
                class = c
                if lp_is_checked(op) { checked = v }
            }
            ve_member_enter(g, v, at)
        }
        i += 1
    }
    if class == 0 || !ve_member(g, q, at) { return false }
    // No branch and no other value of the next round may depend on it
    i = 0
    while i < g.w.t.count.d[r] {
        let t = m.blk.last[lp_block(g.w.t, r, i)]
        if m.ins.op[t] == O_BR() { if ve_member(g, m.ins.a[t], at) { return false } }
        i += 1
    }
    mut o = m.blk.first[g.w.t.head.d[r]]
    while lp_is_phi(m, o) {
        if o != p { if ve_member(g, lp_phi_of(m, o, g.w.t.latch.d[r]), at) { return false } }
        o = m.ins.nx[o]
    }
    i = 0
    while i < RD_ROW() {
        ints_push(g.w.x.red, 0)
        i += 1
    }
    g.w.x.red.d[at + RD_PHI()] = p
    g.w.x.red.d[at + RD_OP()] = class
    g.w.x.red.d[at + RD_CHECK()] = checked
    g.w.x.red.d[at + RD_START()] = lp_phi_of(m, p, g.w.t.pre.d[r])
    ve_effective(m, g, at, q)
    return true
}

fn ve_counts(mut g: Cfg, v: int, at: int, e: int) {
    if ve_member(g, v, at) { g.w.x.wide.d[v] = ve_or(g, g.w.x.wide.d[v], e) }
}

// Under which condition is each part of the chain part of the result?
fn ve_effective(m: Ir, mut g: Cfg, at: int, q: int) {
    g.w.x.wide.d[q] = 0 - 1
    mut i = g.w.x.list.n - 1
    while i >= 0 {
        let v = g.w.x.list.d[i]
        if ve_member(g, v, at) {
            let e = g.w.x.wide.d[v]
            let op = m.ins.op[v]
            if op == O_PHI() {
                let b = m.ins.blk[v]
                mut k = 0
                while k < m.ins.b[v] {
                    ve_counts(g, use_at(m, v, k), at, ve_and(g, e, ve_edge_to(m, g, lp_phi_from(m, v, k), b)))
                    k += 1
                }
            } else if op == O_SELECT() {
                ve_counts(g, m.ins.b[v], at, ve_and(g, e, ve_guard_row(g, 0, 0 - 1, m.ins.a[v], 1)))
                ve_counts(g, m.ins.c[v], at, ve_and(g, e, ve_guard_row(g, 0, 0 - 1, m.ins.a[v], 0)))
            } else {
                ve_counts(g, m.ins.a[v], at, e)
                ve_counts(g, m.ins.b[v], at, e)
                if e != 0 - 1 { g.w.x.red.d[at + RD_MASKED()] = 1 }
            }
        }
        i -= 1
    }
}

// The operand of a step of the chain that is not the chain
fn ve_addend(m: Ir, g: Cfg, v: int, at: int) -> int {
    if ve_member(g, m.ins.a[v], at) { return m.ins.b[v] }
    return m.ins.a[v]
}

// How an addend goes into lanes of 32 bits: 0 = widened, 1 = bytes by a dot product with ones, 2 = a
// truth value (or 1 under a condition), 3 = a product of bytes by a dot product
fn ve_way(m: Ir, mut g: Cfg, x: int, e: int) -> int {
    if lp_const_is(m, x, 1) && e >= 0 { return 2 }
    if ve_kind(g, x) == VK_BIT() { return 2 }
    if ve_kind(g, x) == VK_INT() && m.ins.op[x] == O_MUL() {
        let a = m.ins.a[x]
        let b = m.ins.b[x]
        if ve_pair(m, g, a, b) == 8 { return 3 }
    }
    if ve_tells(m, g, x) == 8 { return 1 }
    return 0
}

// Lanes of a sum
fn ve_sum_lanes(m: Ir, mut g: Cfg, at: int) -> bool {
    let bits = ve_type_bits(m.ins.ty[g.w.x.red.d[at]])
    let checked = g.w.x.red.d[at + RD_CHECK()] >= 0
    if bits == 32 {
        g.w.x.red.d[at + RD_LANE()] = 32
        return !checked
    }
    mut narrow = true                   // fits into lanes of 32 bits for many rounds
    mut tests = true                    // nothing but tests of 64 bit numbers
    mut widest = 8
    mut most = 0
    mut up = true
    mut down = true
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        if ve_member(g, v, at) && ve_red_class(m.ins.op[v]) != 0 {
            let x = ve_addend(m, g, v, at)
            let e = g.w.x.wide.d[v]
            let way = ve_way(m, g, x, e)
            let back = m.ins.op[v] == O_SUB() || m.ins.op[v] == O_SSUBT()
            lp_range(m, g, x, 0)
            if lp_lo(g, x) < 0 { if back { down = false } else { up = false } }
            if lp_hi(g, x) > 0 { if back { up = false } else { down = false } }
            if way == 0 {
                widest = max2(widest, ve_tells(m, g, x))
                if ve_tells(m, g, x) > 16 { narrow = false }
            }
            if way != 2 || min2(ve_guard_width(m, g, e), ve_bit_width(m, g, x)) < 64 { tests = false }
            if ve_tells(m, g, x) < 64 { most += max2(lp_hi(g, x), 0 - lp_lo(g, x)) }
            if !lp_is_checked(m.ins.op[v]) { if checked { up = false; down = false } }
        }
        i += 1
    }
    g.w.x.red.d[at + RD_SIGN()] = if up { 1 } else if down { 0 - 1 } else { 0 }
    most = max2(most, 1)
    g.w.x.red.d[at + RD_LANE()] = 64
    if narrow && !tests && (1 << 31) / most >= 4096 {
        g.w.x.red.d[at + RD_LANE()] = 32
        g.w.x.red.d[at + RD_MODE()] = RM_LIMIT()
        g.w.x.now.limit = min2(g.w.x.now.limit, (1 << 31) / most)
    } else if checked && widest <= 32 {
        g.w.x.red.d[at + RD_MODE()] = RM_LIMIT()
        g.w.x.now.limit = min2(g.w.x.now.limit, (1 << 61) / most)
    } else if checked {
        g.w.x.red.d[at + RD_MODE()] = RM_WATCH()
        g.w.x.now.limit = min2(g.w.x.now.limit, 4096)
    }
    return true
}

// Lanes of the operations that never leave the range of their operands
fn ve_other_lanes(m: Ir, mut g: Cfg, at: int) -> bool {
    let p = g.w.x.red.d[at]
    let op = g.w.x.red.d[at + RD_OP()]
    let bits = ve_type_bits(m.ins.ty[p])
    if m.ins.ty[p] >= T_F32() {
        g.w.x.red.d[at + RD_LANE()] = bits
        return true
    }
    // Lanes in which no round has counted show the neutral number, which has to be harmless in the
    // full width: for the bitwise ones it is, extended by its sign; the others start from the first value.
    // The first turn may leave the loop before it has counted anything
    if g.w.x.bad.n > 0 { g.w.x.red.d[at + RD_MASKED()] = 1 }
    let masked = g.w.x.red.d[at + RD_MASKED()] != 0
    mut w = 8
    while w < 64 {
        mut signed = true
        mut plain = !(masked && op == O_AND())
        mut i = 0
        while i < g.w.x.list.n {
            let v = g.w.x.list.d[i]
            if ve_member(g, v, at) && ve_red_class(m.ins.op[v]) != 0 {
                let x = ve_addend(m, g, v, at)
                if !ve_signed(m, g, x, w) { signed = false }
                if !ve_plain(m, g, x, w) { plain = false }
            }
            i += 1
        }
        if masked && op >= O_SMIN() {
            let start = g.w.x.red.d[at + RD_START()]
            if !ve_signed(m, g, start, w) { signed = false }
            if !ve_plain(m, g, start, w) { plain = false }
        }
        if signed || plain {
            g.w.x.red.d[at + RD_LANE()] = w
            g.w.x.red.d[at + RD_EXT()] = b2i(signed)
            return true
        }
        w = w * 2
    }
    g.w.x.red.d[at + RD_LANE()] = 64
    g.w.x.red.d[at + RD_EXT()] = 1
    return true
}

// ---- memory ------------------------------------------------------------------------------------------------------
fn GR_ROW() -> int { return 8 }
fn GR_FIRST() -> int { return 0 }       // row: address in the first round
fn GR_STEP() -> int { return 1 }        // bytes from one round to the next
fn GR_LOW() -> int { return 2 }         // the bytes of a round are first + low .. first + high
fn GR_HIGH() -> int { return 3 }
fn GR_STORES() -> int { return 4 }      // number of stores
fn GR_BASE() -> int { return 5 }        // value: address in the first round
fn GR_PTR() -> int { return 6 }         // value: address in the round in work
fn GR_LOADS() -> int { return 7 }

fn MM_ROW() -> int { return 7 }
fn MM_INS() -> int { return 0 }
fn MM_GROUP() -> int { return 1 }
fn MM_OFF() -> int { return 2 }
fn MM_SIZE() -> int { return 3 }
fn MM_RAW() -> int { return 4 }         // registers of a pair that was loaded for the vector in work
fn MM_MARK() -> int { return 5 }
fn MM_PART() -> int { return 6 }        // where a smaller number begins in the one of MM_SIZE bytes

// Records of 3 or 4 numbers with 4 or 8 bytes are one size apart from each other: the bytes of a number, 0 = no such record
fn ve_unit(step: int) -> int { return if step == 12 || step == 16 { 4 } else if step == 24 || step == 32 { 8 } else { 0 } }

// Smaller integers beside numbers of the full size are read as a part of the whole number that stands around them
fn ve_narrow(m: Ir, mut g: Cfg) -> bool {
    mut i = 0
    while i < g.w.x.mem.n {
        let at = g.w.x.mem.d[i + MM_GROUP()]
        let unit = ve_unit(g.w.x.grp.d[at + GR_STEP()])
        let size = g.w.x.mem.d[i + MM_SIZE()]
        if size < unit && g.w.x.grp.d[at + GR_STEP()] != size && g.w.x.grp.d[at + GR_STEP()] != 2 * size {
            // The lowest offset must be the beginning of such a number: a place of the full size tells where they begin
            let low = g.w.x.grp.d[at + GR_LOW()]
            mut whole = false
            mut j = 0
            while j < g.w.x.mem.n {
                if g.w.x.mem.d[j + MM_GROUP()] == at && g.w.x.mem.d[j + MM_SIZE()] == unit {
                    if (g.w.x.mem.d[j + MM_OFF()] - low) % unit != 0 { return false }
                    whole = whole || !ve_is_part(m, g, j)
                }
                j += MM_ROW()
            }
            let part = (g.w.x.mem.d[i + MM_OFF()] - low) % unit
            if !whole || part + size > unit || m.ins.op[g.w.x.mem.d[i]] != O_LOAD() { return false }
            if size == 4 && m.ins.ty[g.w.x.mem.d[i]] != T_I64() { return false }
            g.w.x.mem.d[i + MM_OFF()] -= part
            g.w.x.mem.d[i + MM_SIZE()] = unit
            g.w.x.mem.d[i + MM_PART()] = part
            g.w.x.grp.d[at + GR_HIGH()] = max2(g.w.x.grp.d[at + GR_HIGH()], g.w.x.mem.d[i + MM_OFF()] + unit)
        }
        i += MM_ROW()
    }
    return true
}
fn ve_is_part(m: Ir, g: Cfg, i: int) -> bool { return lp_mem_size(lp_mem_fmt(m, g.w.x.mem.d[i])) != g.w.x.mem.d[i + MM_SIZE()] }

fn ve_access(m: Ir, mut g: Cfg, r: int, v: int) -> bool {
    let f = lp_mem_fmt(m, v)
    if f == M_F16() || f == M_BF16() || f == M_V() { return false }
    let row = lp_address(m, g, v)
    if row < 0 { return false }
    if lp_row_step(m, g, r, row) == 0 { return false }
    let step = g.w.v.step
    let size = lp_mem_size(f)
    let records = (step == 3 * size || step == 4 * size) && (size >= 4 || m.ops.flags[O_NO_RECORDS()] == 0)
    // A smaller number in a record of larger ones: ve_narrow looks at it when all accesses are known
    let part = size < ve_unit(step) && f <= M_I32() && m.ins.op[v] == O_LOAD() && m.ops.flags[O_NO_RECORDS()] == 0
    if step != size && step != 0 - size && step != 2 * size && step != 0 && !records && !part && !g.w.x.now.scalar { return false }
    if step == 0 && m.ins.op[v] == O_STORE() { return false }
    let first = lp_row_first_of(m, g, r, row)
    if first < 0 { return false }
    mut at = 0
    mut off = 0
    mut found = false
    while at < g.w.x.grp.n && !found {
        if g.w.x.grp.d[at + GR_STEP()] == step {
            if lp_row_apart(g, first, g.w.x.grp.d[at]) {
                off = g.w.v.far
                found = off < 65536 && off > 0 - 65536
            }
        }
        if !found { at += GR_ROW() }
    }
    if !found {
        off = 0
        mut i = 0
        while i < GR_ROW() {
            ints_push(g.w.x.grp, 0)
            i += 1
        }
        g.w.x.grp.d[at + GR_FIRST()] = first
        g.w.x.grp.d[at + GR_STEP()] = step
        g.w.x.grp.d[at + GR_HIGH()] = size
    }
    g.w.x.grp.d[at + GR_LOW()] = min2(g.w.x.grp.d[at + GR_LOW()], off)
    g.w.x.grp.d[at + GR_HIGH()] = max2(g.w.x.grp.d[at + GR_HIGH()], off + size)
    if m.ins.op[v] == O_STORE() { g.w.x.grp.d[at + GR_STORES()] += 1 } else { g.w.x.grp.d[at + GR_LOADS()] += 1 }
    g.w.x.row.d[v] = g.w.x.mem.n
    ints_push(g.w.x.mem, v)
    ints_push(g.w.x.mem, at)
    ints_push(g.w.x.mem, off)
    ints_push(g.w.x.mem, size)
    ints_push(g.w.x.mem, 0 - 1)
    ints_push(g.w.x.mem, 0)
    ints_push(g.w.x.mem, 0)
    return true
}

// Accesses i and j of one group, one of them a store. Doing `rounds` rounds of the first one before the
// second one is right when no pair of rounds changes places that touches the same bytes: now.most
fn ve_distance(m: Ir, mut g: Cfg, i: int, j: int) {
    // The earlier one in round 0 and the later one in round -t meet when step * t lies between these
    let step = g.w.x.grp.d[g.w.x.mem.d[i + MM_GROUP()] + GR_STEP()]
    let d = g.w.x.mem.d[j + MM_OFF()] - g.w.x.mem.d[i + MM_OFF()]
    let low = d - g.w.x.mem.d[i + MM_SIZE()]
    let high = d + g.w.x.mem.d[j + MM_SIZE()]
    mut t = 1
    while t < g.w.x.now.most {
        if step * t > low && step * t < high { g.w.x.now.most = t }
        t += 1
    }
}

// A store under a condition writes back what it has read where the condition does not hold. Tags say nothing about
// these bytes, which the loop itself may write through a store with another tag, and later passes trust tags
fn ve_writes_back(m: Ir, mut g: Cfg, v: int, u: int) -> bool {
    if m.ins.op[v] != O_STORE() || m.ins.op[u] != O_STORE() || lp_mem_tag(m, v) == lp_mem_tag(m, u) { return false }
    if g.w.x.guard.d[m.ins.blk[v]] == 0 - 1 && g.w.x.guard.d[m.ins.blk[u]] == 0 - 1 { return false }
    return lp_may_touch(m, g, v, u)
}

// Which accesses can touch each other, and what has to be tested in front of the loop
fn ve_conflicts(m: Ir, mut g: Cfg, free: bool) -> bool {
    g.w.x.near.n = 0
    mut i = 0
    while i < g.w.x.mem.n {
        mut j = i + MM_ROW()
        while j < g.w.x.mem.n {
            let v = g.w.x.mem.d[i]
            let u = g.w.x.mem.d[j]
            let a = g.w.x.mem.d[i + MM_GROUP()]
            let b = g.w.x.mem.d[j + MM_GROUP()]
            if (m.ins.op[v] == O_STORE() || m.ins.op[u] == O_STORE()) && (!free || (a != b && ve_writes_back(m, g, v, u))) {
                if a == b {
                    ve_distance(m, g, i, j)
                } else {
                    let store = if m.ins.op[v] == O_STORE() { v } else { u }
                    if lp_may_meet(m, g, store, v + u - store) || ve_writes_back(m, g, v, u) {
                        mut k = 0
                        while k < g.w.x.near.n && !(g.w.x.near.d[k] == a && g.w.x.near.d[k + 1] == b) { k += 2 }
                        if k == g.w.x.near.n {
                            ints_push(g.w.x.near, a)
                            ints_push(g.w.x.near, b)
                        }
                    }
                }
            }
            j += MM_ROW()
        }
        i += MM_ROW()
    }
    return g.w.x.near.n <= 12
}

// The other half of a pair of places next to each other, or -1: rows of mem
fn ve_partner(m: Ir, g: Cfg, i: int) -> int {
    let at = g.w.x.mem.d[i + MM_GROUP()]
    let size = g.w.x.mem.d[i + MM_SIZE()]
    let other = if ve_half(g, i) == 0 { size } else { 0 - size }
    mut j = 0
    while j < g.w.x.mem.n {
        if j != i && g.w.x.mem.d[j + MM_GROUP()] == at && g.w.x.mem.d[j + MM_SIZE()] == size && m.ins.op[g.w.x.mem.d[j]] == m.ins.op[g.w.x.mem.d[i]] {
            if g.w.x.mem.d[j + MM_OFF()] - g.w.x.mem.d[i + MM_OFF()] == other { return j }
        }
        j += MM_ROW()
    }
    return 0 - 1
}

// Is an access with a step of two sizes the first (0) or the second (1) of its pair?
fn ve_half(g: Cfg, i: int) -> int {
    let low = g.w.x.grp.d[g.w.x.mem.d[i + MM_GROUP()] + GR_LOW()]
    return ((g.w.x.mem.d[i + MM_OFF()] - low) / g.w.x.mem.d[i + MM_SIZE()]) & 1
}

// Pairs: loads may read one place too many at the end, stores need both halves
// Records of 3 or 4 numbers: access i is number `field` of a record that begins at the lowest offset of the group, or whole records behind it
fn ve_records(g: Cfg, i: int) -> int {
    let step = g.w.x.grp.d[g.w.x.mem.d[i + MM_GROUP()] + GR_STEP()] / g.w.x.mem.d[i + MM_SIZE()]
    return if step == 3 || step == 4 { step } else { 0 }
}
fn ve_from_low(g: Cfg, i: int) -> int { return g.w.x.mem.d[i + MM_OFF()] - g.w.x.grp.d[g.w.x.mem.d[i + MM_GROUP()] + GR_LOW()] }
fn ve_field(g: Cfg, i: int) -> int { return ve_from_low(g, i) / g.w.x.mem.d[i + MM_SIZE()] % ve_records(g, i) }

// The access to number `field` of the record that access i belongs to, of the same kind, or -1
fn ve_same_record(m: Ir, g: Cfg, i: int, field: int) -> int {
    let want = g.w.x.mem.d[i + MM_OFF()] + (field - ve_field(g, i)) * g.w.x.mem.d[i + MM_SIZE()]
    mut j = 0
    while j < g.w.x.mem.n {
        if g.w.x.mem.d[j + MM_GROUP()] == g.w.x.mem.d[i + MM_GROUP()] && g.w.x.mem.d[j + MM_OFF()] == want && m.ins.op[g.w.x.mem.d[j]] == m.ins.op[g.w.x.mem.d[i]] { return j }
        j += MM_ROW()
    }
    return 0 - 1
}

// A load may read behind the last record, then the last round is left to the loop. Stores need all numbers of a record; they are done where the last
// of them stands
fn ve_whole(m: Ir, mut g: Cfg, i: int) -> bool {
    let n = ve_records(g, i)
    let free = (m.blk.facts[g.w.t.head.d[g.w.x.now.r]] & LF_INDEPENDENT()) != 0
    let at = g.w.x.mem.d[i + MM_GROUP()]
    let size = g.w.x.mem.d[i + MM_SIZE()]
    mut j = 0
    while j < g.w.x.mem.n {
        if g.w.x.mem.d[j + MM_GROUP()] == at && g.w.x.mem.d[j + MM_SIZE()] != size { return false }
        j += MM_ROW()
    }
    if ve_from_low(g, i) % size != 0 { return false }
    if m.ins.op[g.w.x.mem.d[i]] == O_LOAD() {
        let end = ve_same_record(m, g, i, n - 1)
        if end < 0 { g.w.x.now.keep = true } else if ve_is_part(m, g, end) { g.w.x.now.keep = true }
        // All numbers of a record are read where the first of them is wanted: in rounds that are only said to be independent a store to
        // another name of this memory may stand in front of the others
        if !free { return true }
        j = 0
        while j < g.w.x.mem.n {
            if m.ins.op[g.w.x.mem.d[j]] == O_STORE() && g.w.x.mem.d[j + MM_GROUP()] != at { if lp_may_meet(m, g, g.w.x.mem.d[i], g.w.x.mem.d[j]) { return false } }
            j += MM_ROW()
        }
        return true
    }
    if g.w.x.guard.d[m.ins.blk[g.w.x.mem.d[i]]] != 0 - 1 || ve_same_record(m, g, i, ve_field(g, i)) != i { return false }
    mut first = i
    mut last = i
    for f in irange(0, n) {
        let other = ve_same_record(m, g, i, f)
        if other < 0 { return false }
        first = min2(first, other)
        last = max2(last, other)
    }
    // What stands between them must not touch what they write
    j = first + MM_ROW()
    while j < last {
        if g.w.x.mem.d[j + MM_GROUP()] == at {
            let inside = m.ins.op[g.w.x.mem.d[j]] == O_STORE() && ve_from_low(g, j) / (n * size) == ve_from_low(g, i) / (n * size)
            let own = ve_same_record(m, g, i, ve_field(g, j))
            if !inside && own < j { return false }
        } else if free { if lp_may_meet(m, g, g.w.x.mem.d[i], g.w.x.mem.d[j]) { return false } }
        j += MM_ROW()
    }
    return true
}

fn ve_pairs(m: Ir, mut g: Cfg) -> bool {
    mut i = 0
    while i < g.w.x.mem.n {
        let at = g.w.x.mem.d[i + MM_GROUP()]
        let size = g.w.x.mem.d[i + MM_SIZE()]
        if ve_records(g, i) > 0 { if !ve_whole(m, g, i) { return false } }
        if g.w.x.grp.d[at + GR_STEP()] == 2 * size {
            if (g.w.x.mem.d[i + MM_OFF()] - g.w.x.grp.d[at + GR_LOW()]) % size != 0 { return false }
            let other = ve_partner(m, g, i)
            if m.ins.op[g.w.x.mem.d[i]] == O_LOAD() {
                if other < 0 { g.w.x.now.keep = true }
            } else {
                if other < 0 { return false }
                if g.w.x.guard.d[m.ins.blk[g.w.x.mem.d[i]]] != 0 - 1 { return false }
                // Both stores are done where the second one stands: nothing may look in between
                mut k = min2(i, other) + MM_ROW()
                while k < max2(i, other) {
                    if g.w.x.mem.d[k + MM_GROUP()] == at { return false }
                    k += MM_ROW()
                }
            }
        }
        i += MM_ROW()
    }
    return true
}

// Is access v inside an extent in every round that the vector loops do, because these end in front of the first one in
// which a check of its index fails?
fn ve_checked(m: Ir, mut g: Cfg, v: int) -> bool {
    let row = lp_address(m, g, v)
    let size = lp_mem_size(lp_mem_fmt(m, v))
    let pre = g.w.t.pre.d[g.w.x.now.r]
    mut i = 0
    while i < g.w.x.lim.n * g.w.v.extents.n {
        let c = g.w.x.lim.d[i / g.w.v.extents.n]
        let e = g.w.v.extents.d[i % g.w.v.extents.n]
        let wide = m.ins.x[e]
        // Where the element with the checked index begins
        let start = lp_row_mix(g, lp_row(m, g, m.ins.a[c], false, 0), wide, lp_row(m, g, m.ins.a[e], false, 0), 1)
        if start >= 0 && dominates(g, m.ins.blk[e], pre) {
            if lp_row_apart(g, row, start) {
                if g.w.v.far >= 0 && g.w.v.far + size <= wide {
                    if m.ins.b[c] == m.ins.b[e] || lp_order(m, g, pre, m.ins.b[c], m.ins.b[e]) >= 0 { return true }
                }
            }
        }
        i += 1
    }
    return false
}

// May access i be made for rounds that do not make it: because of a condition, or because a round before them has left
// the loop or failed? Stores wait until all rounds of the turn are known to be done
fn ve_open(m: Ir, mut g: Cfg, i: int) -> bool {
    let v = g.w.x.mem.d[i]
    let ahead = m.ins.op[v] == O_LOAD() && g.w.x.bad.n > 0
    if !ahead && (g.w.x.guard.d[m.ins.blk[v]] == 0 - 1 || (m.ins.k[v] & MF_NT()) != 0) { return true }
    if lp_valid(m, g, g.w.x.now.r, v) || ve_checked(m, g, v) { return true }
    // Another access that every round makes touches the same bytes
    mut j = 0
    while j < g.w.x.mem.n && !ahead {
        if g.w.x.mem.d[j + MM_GROUP()] == g.w.x.mem.d[i + MM_GROUP()] && g.w.x.guard.d[m.ins.blk[g.w.x.mem.d[j]]] == 0 - 1 && !ve_is_part(m, g, j) {
            let d = g.w.x.mem.d[i + MM_OFF()] - g.w.x.mem.d[j + MM_OFF()]
            if d >= 0 && d + g.w.x.mem.d[i + MM_SIZE()] <= g.w.x.mem.d[j + MM_SIZE()] { return true }
        }
        j += MM_ROW()
    }
    return false
}

fn ve_leaves(g: Cfg) -> bool {
    mut i = 0
    while i < g.w.x.bad.n {
        if g.w.x.bad.d[i + BD_KIND()] != BK_CHECK() { return true }
        i += BD_ROW()
    }
    return false
}

// How many rounds lie at least between a store and a read of the same place in a later round, 128 = none near. Different groups never meet: that is
// known, or tested in front of the loop (vec_apart)
fn ve_turn_apart(m: Ir, mut g: Cfg) -> int {
    let kept = g.w.x.now.apart
    g.w.x.now.apart = 128
    mut i = 0
    while i < g.w.x.mem.n {
        mut j = 0
        while j < g.w.x.mem.n && m.ins.op[g.w.x.mem.d[i]] == O_STORE() {
            if m.ins.op[g.w.x.mem.d[j]] == O_LOAD() && g.w.x.mem.d[j + MM_GROUP()] == g.w.x.mem.d[i + MM_GROUP()] { ve_apart_pair(g, i, j, false) }
            j += MM_ROW()
        }
        i += MM_ROW()
    }
    let least = g.w.x.now.apart
    g.w.x.now.apart = kept
    return least
}

// Does no store write what one of the n - 1 rounds before it reads or writes? Only for x86-64, and only for arrays without fields
fn ve_stores_apart(m: Ir, mut g: Cfg, n: int) -> bool {
    if m.ops.flags[O_NO_RECORDS()] == 0 { return false }
    for a in irange(0, g.w.x.mem.n / MM_ROW()) {
        let i = a * MM_ROW()
        if m.ins.op[g.w.x.mem.d[i]] != O_STORE() { continue }
        let step = g.w.x.grp.d[g.w.x.mem.d[i + MM_GROUP()] + GR_STEP()]
        for b in irange(0, g.w.x.mem.n / MM_ROW()) {
            let j = b * MM_ROW()
            if g.w.x.mem.d[j + MM_GROUP()] != g.w.x.mem.d[i + MM_GROUP()] { continue }
            if step != g.w.x.mem.d[j + MM_SIZE()] && step != 0 - g.w.x.mem.d[j + MM_SIZE()] { return false }
            for t in irange(1, n) {
                let d = g.w.x.mem.d[i + MM_OFF()] - g.w.x.mem.d[j + MM_OFF()] + t * step
                if d < g.w.x.mem.d[j + MM_SIZE()] && 0 - d < g.w.x.mem.d[i + MM_SIZE()] { return false }
            }
        }
    }
    return true
}

// With checks in the loop all loads of a turn stand in front of all its stores: the number of rounds for
// which that changes nothing
fn ve_apart(m: Ir, mut g: Cfg, free: bool) {
    g.w.x.now.apart = 128
    if g.w.x.bad.n == 0 { return }
    mut i = 0
    while i < g.w.x.mem.n {
        mut j = 0
        while j < g.w.x.mem.n && m.ins.op[g.w.x.mem.d[i]] == O_STORE() {
            if m.ins.op[g.w.x.mem.d[j]] == O_LOAD() {
                if g.w.x.mem.d[j + MM_GROUP()] == g.w.x.mem.d[i + MM_GROUP()] { ve_apart_pair(g, i, j, free) }
                else if i < j && free { if lp_may_meet(m, g, g.w.x.mem.d[i], g.w.x.mem.d[j]) { g.w.x.now.apart = 0 } }
            }
            j += MM_ROW()
        }
        i += MM_ROW()
    }
}

// Store i and load j of one group: how many rounds later does the load read what the store wrote?
fn ve_apart_pair(mut g: Cfg, i: int, j: int, free: bool) {
    let step = g.w.x.grp.d[g.w.x.mem.d[i + MM_GROUP()] + GR_STEP()]
    mut d = g.w.x.mem.d[j + MM_OFF()] - g.w.x.mem.d[i + MM_OFF()]
    mut t = 0
    if i > j {
        t = 1
        d += step
    }
    while t < g.w.x.now.apart && (t == 0 || !free) {
        if d < g.w.x.mem.d[i + MM_SIZE()] && 0 - d < g.w.x.mem.d[j + MM_SIZE()] { g.w.x.now.apart = t }
        t += 1
        d += step
    }
}

// Can the sum leave its type in a round that the vector loops do? The next value of a counter cannot: it
// is on the right side of the bound in every round but the last, and that one is left to the loop
// when the bound is too close to the end of the type
fn ve_risky(m: Ir, mut g: Cfg, v: int) -> bool {
    let op = m.ins.op[v]
    if !lp_is_checked(op) || g.w.x.kind.d[v] == VK_RED() { return false }
    if op >= O_UADDT() { return true }
    if lp_fits(m, g, v) { return false }
    let r = g.w.x.now.r
    mut p = m.blk.first[g.w.t.head.d[r]]
    while lp_is_phi(m, p) {
        if g.w.x.kind.d[p] == VK_IV() && lp_phi_of(m, p, g.w.t.latch.d[r]) == v { return lp_latch_left(m, g, r) != v && lp_latch_left(m, g, r) != p }
        p = m.ins.nx[p]
    }
    return true
}

// x86-64 has no sticky flag. The signs of sums that left their type are gathered in rows of the reductions, one for lanes of 64 bits and
// one for 32: rows without a phi. RD_MASKED counts the instructions for it, which vec_try leaves out like the ones the flag costs elsewhere
fn ve_flagged(m: Ir) -> bool { return m.ops.flags[O_NO_RECORDS()] != 0 }
fn ve_is_flag(g: Cfg, at: int) -> bool { return g.w.x.red.d[at + RD_PHI()] < 0 }
fn ve_flags(mut m: Ir, mut g: Cfg) {
    mut w = 32
    while w <= 64 {
        mut some = false
        for i in irange(0, g.w.x.list.n) { if ve_risky(m, g, g.w.x.list.d[i]) { if g.w.x.wide.d[g.w.x.list.d[i]] == w { some = true } } }
        if some {
            let at = g.w.x.red.n
            for i in irange(0, RD_ROW()) { ints_push(g.w.x.red, 0) }
            g.w.x.red.d[at + RD_PHI()] = 0 - 1
            g.w.x.red.d[at + RD_OP()] = O_OR()
            g.w.x.red.d[at + RD_LANE()] = w
            g.w.x.red.d[at + RD_MODE()] = RM_LANES()
            g.w.x.red.d[at + RD_CHECK()] = 0 - 1
            g.w.x.red.d[at + RD_START()] = 0 - 1
        }
        w = w * 2
    }
}
// Bytes of the rows of real reductions, which stand in front of these
fn ve_real(g: Cfg) -> int {
    mut n = g.w.x.red.n
    while n > 0 && ve_is_flag(g, max2(n - RD_ROW(), 0)) { n -= RD_ROW() }
    return n
}

// Lanes of 64 bits have a product where the back end makes it out of products of 32 bits: x86-64, four lanes at a time
fn ve_wide_products(m: Ir) -> bool { return m.ops.flags[O_NO_RECORDS()] != 0 }
// Include negative factors in the guard. The largest magnitude whose
// square still fits in a signed 64-bit result is 3037000499. Guard both
// endpoints of each affine factor before entering the vector loop.
// For conversions try a smaller range so ve_plain can prove an exact
// conversion below 2^52. The original loop handles failed guards.
fn ve_thin_top(g: Cfg) -> int { return if g.w.x.ranges.low { 1 << 26 } else { 3037000500 } }
fn ve_thin_min(g: Cfg) -> int { return if g.w.x.ranges.low { 0 } else { 0 - 3037000499 } }
fn ve_thin(m: Ir, mut g: Cfg, r: int) {
    g.w.x.ranges.thin.n = 0
    g.w.x.ranges.low = false
    if !ve_wide_products(m) || g.w.t.pre.d[r] < 0 || g.w.t.latch.d[r] < 0 { return }
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if m.ins.op[v] == O_SMULT() {
                if m.ins.ty[v] != T_I64() || !ve_thin_factor(m, g, r, m.ins.a[v]) || !ve_thin_factor(m, g, r, m.ins.b[v]) || g.w.x.ranges.thin.n > 8 {
                    g.w.x.ranges.thin.n = 0
                    return
                }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    if g.w.x.ranges.thin.n > 0 { ve_thin_low(m, g, r) }
    if g.w.x.ranges.thin.n > 0 { ve_thin_facts(m, g, r) }
}
// Is there a conversion to f64 of a sum with such a product in it, and nothing else in the sum but terms that can be tested?
fn ve_thin_low(m: Ir, mut g: Cfg, r: int) {
    let kept = g.w.x.ranges.thin.n
    mut any = false
    g.w.x.ranges.low = true
    mut i = 0
    while i < g.w.t.count.d[r] && g.w.x.ranges.low {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if m.ins.op[v] == O_SITOF() && m.ins.ty[v] == T_F64() && m.ins.k[v] == T_I64() {
                if ve_thin_term(m, g, r, m.ins.a[v], 0) { any = true } else { g.w.x.ranges.low = false }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    if !any || !g.w.x.ranges.low || g.w.x.ranges.thin.n > 12 {
        g.w.x.ranges.low = false
        g.w.x.ranges.thin.n = kept
    }
}
fn ve_thin_term(m: Ir, mut g: Cfg, r: int, v: int, deep: int) -> bool {
    let op = m.ins.op[v]
    if op == O_SMULT() && lp_varies(g, m, r, v) { return true }
    if ve_thin_factor(m, g, r, v) { return true }
    if deep > 6 || !lp_varies(g, m, r, v) { return false }
    if op == O_ADD() || op == O_SADDT() { return ve_thin_term(m, g, r, m.ins.a[v], deep + 1) && ve_thin_term(m, g, r, m.ins.b[v], deep + 1) }
    return (op == O_SHR() || op == O_SAR()) && lp_is_const(m, m.ins.b[v]) && ve_thin_term(m, g, r, m.ins.a[v], deep + 1)
}
fn ve_thin_factor(m: Ir, mut g: Cfg, r: int, v: int) -> bool {
    lp_range(m, g, v, 0)
    if lp_hi(g, v) < ve_thin_min(g) || lp_lo(g, v) >= ve_thin_top(g) { return false }
    if lp_is_const(m, v) || lp_has(g.w.x.ranges.thin, v) { return true }
    let row = lp_row(m, g, v, false, 0)
    if lp_row_step(m, g, r, row) == 0 || g.w.v.step > (1 << 20) || g.w.v.step < 0 - (1 << 20) || lp_row_first_of(m, g, r, row) < 0 { return false }
    ints_push(g.w.x.ranges.thin, v)
    return true
}
// The facts anew, with the limits of the factors. The order of thin is that of the loop, so what is made of a factor comes behind it
fn ve_thin_facts(m: Ir, mut g: Cfg, r: int) {
    lp_facts_of(m, g, r)
    for i in irange(0, g.w.x.ranges.thin.n) {
        lp_range(m, g, g.w.x.ranges.thin.d[i], 0)
        lp_narrow(g, g.w.x.ranges.thin.d[i], ve_thin_min(g), ve_thin_top(g) - 1)
    }
}

// A constant by which shifts and sums multiply
fn ve_few_ones(m: Ir, b: int) -> bool { return lp_is_const(m, b) && m.ins.x[b] != 0 && ve_ones(m.ins.x[b]) <= 3 }
fn ve_ones(x: int) -> int {
    mut n = 0
    mut i = 0
    while i < 64 {
        n += (x >> i) & 1
        i += 1
    }
    return n
}

// ---- what every value is needed for ----------------------------------------------------------------------------------
fn ve_want(m: Ir, mut g: Cfg, v: int, bits: int) {
    if !ve_inside(g, v) { return }
    let k = g.w.x.kind.d[v]
    // The row of a chain stands there, and lanes do not know what it is after each round
    if k == VK_RED() { g.w.within = true ; return }
    if k == VK_BIT() { g.w.x.need.d[v] = 1 }
    else if k == VK_FLT() { g.w.x.need.d[v] = bits }
    else { g.w.x.need.d[v] = max2(g.w.x.need.d[v], min2(bits, ve_tells(m, g, v))) }
}

// A factor of a short product stands in lanes of 64 bits although 32 tell it
fn ve_want_wide(m: Ir, mut g: Cfg, v: int) { if ve_inside(g, v) { if g.w.x.kind.d[v] == VK_INT() { g.w.x.need.d[v] = 64 } } }

// A value used as a condition
fn ve_want_bit(m: Ir, mut g: Cfg, c: int) { ve_want(m, g, c, 64) }

fn ve_want_guard(m: Ir, mut g: Cfg, e: int) {
    if e < 0 { return }
    ve_want_guard(m, g, g.w.x.gd.d[e + 1])
    if g.w.x.gd.d[e] == 0 { ve_want_bit(m, g, g.w.x.gd.d[e + 2]) } else { ve_want_guard(m, g, g.w.x.gd.d[e + 2]) }
}

fn ve_want_reduction(m: Ir, mut g: Cfg, v: int) {
    let at = g.w.x.need.d[v]
    if ve_red_class(m.ins.op[v]) == 0 { return }
    let x = ve_addend(m, g, v, at)
    let e = g.w.x.wide.d[v]
    let lane = g.w.x.red.d[at + RD_LANE()]
    ve_want_guard(m, g, e)
    let way = if g.w.x.red.d[at + RD_OP()] == O_ADD() { ve_way(m, g, x, e) } else { 0 }
    if way == 0 || lane == 64 { ve_want(m, g, x, lane) }
    else if way == 1 { ve_want(m, g, x, 8) }
    else if way == 2 { ve_want_bit(m, g, x) }
    else {
        ve_want(m, g, m.ins.a[x], 8)
        ve_want(m, g, m.ins.b[x], 8)
    }
}

// What is needed whatever happens: stores, checks, reductions
fn ve_roots(m: Ir, mut g: Cfg) {
    vl_want(m, g)
    vp_want(m, g)
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        let op = m.ins.op[v]
        let e = g.w.x.guard.d[m.ins.blk[v]]
        if op == O_STORE() {
            ve_want(m, g, m.ins.c[v], lp_mem_size(lp_mem_fmt(m, v)) * 8)
            ve_want_guard(m, g, e)
        } else if op == O_CHK() {
            ve_want_bit(m, g, m.ins.a[v])
            ve_want_guard(m, g, e)
        } else if op == O_CHKIDX() && !lp_has(g.w.x.lim, v) {
            let w = ve_pair(m, g, m.ins.a[v], m.ins.b[v])
            ve_want(m, g, m.ins.a[v], w)
            ve_want(m, g, m.ins.b[v], w)
            ve_want_guard(m, g, e)
        } else if g.w.x.kind.d[v] == VK_RED() {
            ve_want_reduction(m, g, v)
        } else if ve_risky(m, g, v) {
            // It must trap although nobody needs the sum
            g.w.x.need.d[v] = ve_type_bits(m.ins.ty[v])
            ve_want_guard(m, g, e)
        }
        i += 1
    }
    i = 0
    while i < g.w.x.bad.n {
        if g.w.x.bad.d[i + BD_KIND()] != BK_CHECK() {
            ve_want_bit(m, g, g.w.x.bad.d[i])
            ve_want_guard(m, g, g.w.x.guard.d[g.w.x.bad.d[i + BD_BLOCK()]])
        }
        i += BD_ROW()
    }
}

// The lanes in which x >> count is done, given that `keep` bits of the result are needed
fn ve_shift_lane(m: Ir, mut g: Cfg, v: int, keep: int) -> int {
    let bits = ve_type_bits(m.ins.ty[v])
    let x = m.ins.a[v]
    let count = m.ins.x[m.ins.b[v]] & (bits - 1)
    let by_bits = if count + keep > bits { bits } else { ve_lane(count + keep) }
    if ve_shift_exact(m, g, v) { return min2(by_bits, ve_tells(m, g, x)) }
    return by_bits
}
// Is the shift of the restored number the shift the operation means?
fn ve_shift_exact(m: Ir, mut g: Cfg, v: int) -> bool { return m.ins.op[v] == O_SAR() || ve_plain(m, g, m.ins.a[v], 64) }

// Do all operations that read v work in lanes of 64 bits? A shifted number of 64 bits stays there then: made narrow it would be made wide again.
// Those that read stand behind v, so their lanes are known
fn ve_only_wide(m: Ir, mut g: Cfg, v: int) -> bool {
    mut i = 0
    while i < g.w.x.list.n {
        let u = g.w.x.list.d[i]
        i += 1
        mut reads = false
        for k in irange(0, n_uses(m, u)) { if use_at(m, u, k) == v { reads = true } }
        if !reads { continue }
        if m.ins.op[u] == O_STORE() { if lp_mem_size(lp_mem_fmt(m, u)) != 8 { return false } }
        else if g.w.x.kind.d[u] != VK_INT() || g.w.x.wide.d[u] != 64 || m.ins.op[u] == O_PHI() || m.ins.op[u] == O_POPCNT() { return false }
    }
    return true
}

// A halfword swapped inside a wider scalar. Its upper bytes cannot
// reach the result. Consume the original input directly as 8h lanes.
fn ve_swap16(m: Ir, g: Cfg, v: int) -> bool {
    let a = m.ins.a[v]
    return m.ins.op[v] == O_SHR() && ve_kind(g, a) == VK_INT() && m.ins.op[a] == O_BSWAP() && lp_const_is(m, m.ins.b[v], ve_type_bits(m.ins.ty[v]) - 16)
}

// Lanes of v and what it wants from its operands; false when there is no vector code for it
fn ve_width_int(m: Ir, mut g: Cfg, v: int) -> bool {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    mut w = ve_lane(g.w.x.need.d[v])
    if op == O_LOAD() {
        g.w.x.wide.d[v] = g.w.x.mem.d[g.w.x.row.d[v] + MM_SIZE()] * 8
        return true
    }
    if op == O_SHR() || op == O_SAR() {
        if !lp_is_const(m, b) { return false }
        if w <= 16 && ve_swap16(m, g, v) {
            g.w.x.wide.d[v] = 16
            ve_want(m, g, m.ins.a[a], 16)
            return true
        }
        if w < 64 && ve_wide_products(m) && ve_shift_lane(m, g, v, w) == 64 && ve_shift_lane(m, g, v, 64) == 64 && ve_only_wide(m, g, v) { w = 64 }
        ve_want(m, g, a, ve_shift_lane(m, g, v, w))
    } else if op == O_SHL() {
        if !lp_is_const(m, b) { return false }
        ve_want(m, g, a, w)
    } else if op == O_AND() && lp_is_const(m, b) && m.ins.x[b] >= 0 {
        ve_want(m, g, a, min2(w, max2(ve_bits(m.ins.x[b]), 1)))
    } else if op == O_ADD() || op == O_SUB() || op == O_AND() || op == O_OR() || op == O_XOR() || op == O_NEG() || op == O_NOT() || op == O_MUL() {
        if op == O_MUL() && w == 64 && !ve_wide_products(m) && !ve_few_ones(m, b) { return false }
        ve_want(m, g, a, w)
        ve_want(m, g, b, w)
    } else if op >= O_SMIN() && op <= O_UMAX() {
        w = max2(w, ve_pair(m, g, a, b))
        ve_want(m, g, a, w)
        ve_want(m, g, b, w)
    } else if op == O_ABS() {
        while !ve_signed(m, g, a, w) { w = w * 2 }
        if m.ins.ty[v] == T_I32() { w = min2(w, 32) }
        ve_want(m, g, a, w)
    } else if op == O_BSWAP() {
        // The high byte becomes the low byte even when the result
        // will be truncated. Reverse the entire original lane.
        w = ve_type_bits(m.ins.ty[v])
        ve_want(m, g, a, w)
    } else if op == O_POPCNT() {
        // All bits of the number count: lanes that hold it as it is, without a sign
        w = 8
        while w < ve_type_bits(m.ins.ty[v]) && !ve_plain(m, g, a, w) { w = w * 2 }
        ve_want(m, g, a, w)
    } else if op >= O_SEXT8() && op <= O_TRUNC() {
        ve_want(m, g, a, w)
    } else if op == O_SELECT() {
        ve_want_bit(m, g, a)
        ve_want(m, g, b, w)
        ve_want(m, g, m.ins.c[v], w)
    } else if op == O_PHI() {
        return ve_width_phi(m, g, v, w)
    } else if lp_is_checked(op) {
        if op == O_SMULT() {
            if !lp_fits(m, g, v) { return false }
            w = 64
        }
        if ve_risky(m, g, v) {
            w = ve_type_bits(m.ins.ty[v])
            g.w.x.now.sticky = true
        }
        ve_want(m, g, a, w)
        ve_want(m, g, b, w)
        if op == O_SMULT() { ve_want_wide(m, g, a) ; ve_want_wide(m, g, b) }
    } else if op == O_FTOSI() || op == O_FTOUI() {
        let from = m.ins.k[v]
        if from == T_F64() && m.ins.ty[v] == T_I32() { return false }
        w = ve_type_bits(m.ins.ty[v])
        ve_want(m, g, a, ve_type_bits(from))
    } else if op == O_BITS() {
        w = ve_type_bits(m.ins.ty[v])
        ve_want(m, g, a, w)
    } else {
        return false
    }
    g.w.x.wide.d[v] = w
    return true
}

fn ve_width_phi(m: Ir, mut g: Cfg, v: int, w: int) -> bool {
    let b = m.ins.blk[v]
    mut i = 0
    while i < m.ins.b[v] {
        ve_want(m, g, use_at(m, v, i), w)
        ve_want_guard(m, g, ve_edge_to(m, g, lp_phi_from(m, v, i), b))
        i += 1
    }
    g.w.x.wide.d[v] = w
    return true
}

fn ve_width_flt(m: Ir, mut g: Cfg, v: int) -> bool {
    let op = m.ins.op[v]
    let w = ve_type_bits(m.ins.ty[v])
    if op == O_PHI() { return ve_width_phi(m, g, v, w) }
    g.w.x.wide.d[v] = w
    if op == O_LOAD() { return true }
    if op == O_SELECT() {
        ve_want_bit(m, g, m.ins.a[v])
        ve_want(m, g, m.ins.b[v], w)
        ve_want(m, g, m.ins.c[v], w)
        return true
    }
    if op == O_SITOF() || op == O_UITOF() {
        let a = m.ins.a[v]
        if w == 32 && !ve_signed(m, g, a, 32) && !ve_plain(m, g, a, 32) { return false }
        if op == O_UITOF() && !ve_plain(m, g, a, 64) && (w == 32 || m.ins.k[v] == T_I32()) { return false }
        ve_want(m, g, a, w)
        return true
    }
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        let u = use_at(m, v, i)
        ve_want(m, g, u, ve_type_bits(m.ins.ty[u]))
        i += 1
    }
    return true
}

fn ve_width_bit(m: Ir, mut g: Cfg, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_ICMP() {
        let w = ve_bit_width(m, g, v)
        ve_want(m, g, m.ins.a[v], w)
        ve_want(m, g, m.ins.b[v], w)
        return true
    }
    if op == O_FCMP() {
        ve_want(m, g, m.ins.a[v], 64)
        ve_want(m, g, m.ins.b[v], 64)
        return true
    }
    if op == O_PHI() {
        let w = ve_bit_width(m, g, v)
        return ve_width_phi(m, g, v, w)
    }
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        ve_want_bit(m, g, use_at(m, v, i))
        i += 1
    }
    return true
}

fn ve_widths(m: Ir, mut g: Cfg) -> bool {
    ve_roots(m, g)
    mut i = g.w.x.list.n - 1
    while i >= 0 {
        let v = g.w.x.list.d[i]
        let k = g.w.x.kind.d[v]
        if k != VK_RED() && g.w.x.need.d[v] > 0 && m.ins.ty[v] != T_NONE() {
            let fine = if k == VK_INT() { ve_width_int(m, g, v) } else if k == VK_FLT() { ve_width_flt(m, g, v) } else { ve_width_bit(m, g, v) }
            if !fine { return false }
        }
        i -= 1
    }
    return !g.w.within
}

// ---- the plan ----------------------------------------------------------------------------------------------------------
fn ve_phis(m: Ir, mut g: Cfg, r: int) -> bool {
    mut p = m.blk.first[g.w.t.head.d[r]]
    while lp_is_phi(m, p) {
        if ve_kind(g, p) == VK_RED() { }
        else if lp_iv(m, g, r, p) != 0 { g.w.x.kind.d[p] = VK_IV() }
        else if !ve_reduction(m, g, r, p) { return ve_no(g, NO_CHAIN()) }
        p = m.ins.nx[p]
    }
    return true
}

// Values that the code behind the loop asks for: results of reductions and linear ones can be worked out,
// others come from a last round that the loop itself does
fn ve_outs(m: Ir, mut g: Cfg, r: int) {
    let latch = g.w.t.latch.d[r]
    mut p = m.blk.first[ve_exit(m, g, r)]
    while lp_is_phi(m, p) {
        let x = lp_phi_of(m, p, latch)
        if lp_varies(g, m, r, x) {
            mut fine = false
            if ve_kind(g, x) == VK_RED() { fine = lp_phi_of(m, g.w.x.red.d[g.w.x.need.d[x]], latch) == x }
            else if m.ins.ty[x] == T_I64() {
                let row = lp_row(m, g, x, false, 0)
                fine = lp_row_step(m, g, r, row) == 1 && lp_row_first_of(m, g, r, row) >= 0
            }
            if !fine { g.w.x.now.keep = true }
        }
        p = m.ins.nx[p]
    }
}

fn ve_exit(m: Ir, g: Cfg, r: int) -> int {
    let t = m.blk.last[g.w.t.latch.d[r]]
    if m.ins.b[t] == g.w.t.head.d[r] { return m.ins.c[t] }
    return m.ins.b[t]
}

// Accesses, and checks of indices that limit the rounds instead of being looked at in every round
// Is it known up to which round the check of an index holds?
fn ve_limited(m: Ir, mut g: Cfg, r: int, v: int) -> bool {
    if lp_varies(g, m, r, m.ins.b[v]) || lp_linear(m, g, r, m.ins.a[v], 0) != 2 { return false }
    return lp_row_first(m, g, r, m.ins.a[v]) >= 0
}

fn ve_memory(m: Ir, mut g: Cfg, r: int) -> bool {
    g.w.x.mem.n = 0
    g.w.x.grp.n = 0
    g.w.x.lim.n = 0
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        if lp_is_access(m, v) { if !ve_access(m, g, r, v) { return ve_no(g, NO_ADDRESS()) } }
        if m.ins.op[v] == O_CHKIDX() { if ve_limited(m, g, r, v) { ints_push(g.w.x.lim, v) } }
        i += 1
    }
    i = 0
    while i < g.w.x.grp.n {
        g.w.x.grp.d[i + GR_BASE()] = 0 - 1
        i += GR_ROW()
    }
    if !ve_narrow(m, g) { return ve_no(g, NO_ADDRESS()) }
    if !ve_tests(m, g) { return false }
    let free = (m.blk.facts[g.w.t.head.d[r]] & LF_INDEPENDENT()) != 0
    if !ve_conflicts(m, g, free) { return ve_no(g, NO_TESTS()) }
    ve_apart(m, g, free)
    if !ve_pairs(m, g) { return ve_no(g, NO_PAIR()) }
    i = 0
    while i < g.w.x.mem.n {
        if !ve_open(m, g, i) { return ve_no(g, NO_GUARD()) }
        i += MM_ROW()
    }
    return true
}

// The checks that have to be looked at in every round
fn ve_tests(m: Ir, mut g: Cfg) -> bool {
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        if m.ins.op[v] == O_CHK() || (m.ins.op[v] == O_CHKIDX() && !lp_has(g.w.x.lim, v)) {
            ve_bad(g, v, BK_CHECK(), m.ins.blk[v])
        }
        i += 1
    }
    return true
}

// Lanes of the counters that are used as numbers, and the narrowest lanes of all: they decide how many
// rounds one vector does
fn ve_rounds(m: Ir, mut g: Cfg, r: int) -> bool {
    mut w = vl_lane(g)
    mut p = m.blk.first[g.w.t.head.d[r]]
    while lp_is_phi(m, p) {
        if g.w.x.kind.d[p] == VK_IV() && g.w.x.need.d[p] > 0 {
            if lp_iv(m, g, r, p) != 1 { return ve_no(g, NO_CHAIN()) }
            g.w.x.wide.d[p] = ve_lane(g.w.x.need.d[p])
            w = min2(w, g.w.x.wide.d[p])
        }
        p = m.ins.nx[p]
    }
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        if m.ins.op[v] == O_STORE() { w = min2(w, lp_mem_size(lp_mem_fmt(m, v)) * 8) }
        else if g.w.x.kind.d[v] == VK_RED() { w = min2(w, ve_chain_lane(m, g, v)) }
        else if g.w.x.need.d[v] > 0 { w = min2(w, if g.w.x.kind.d[v] == VK_BIT() { ve_bit_width(m, g, v) } else { g.w.x.wide.d[v] }) }
        i += 1
    }
    if vp_bytes(g, min2(g.w.x.now.most, g.w.x.now.apart) >= 16) { w = 8 }
    g.w.x.now.rounds = 128 / w
    if g.w.x.now.rounds > min2(g.w.x.now.most, g.w.x.now.apart) { return ve_no(g, NO_ORDER()) }
    return true
}

fn ve_chain_lane(m: Ir, mut g: Cfg, v: int) -> int {
    let at = g.w.x.need.d[v]
    if ve_red_class(m.ins.op[v]) == 0 || g.w.x.wide.d[v] == 0 - 2 { return 64 }
    let lane = g.w.x.red.d[at + RD_LANE()]
    if g.w.x.red.d[at + RD_OP()] != O_ADD() { return lane }
    let x = ve_addend(m, g, v, at)
    let way = ve_way(m, g, x, g.w.x.wide.d[v])
    if way == 2 { return ve_test_lane(m, g, at, x, g.w.x.wide.d[v]) }
    if way != 0 && lane == 32 { return 8 }
    return lane
}

fn vec_plan(mut m: Ir, mut g: Cfg, r: int) -> bool {
    if g.w.t.pre.d[r] < 0 || g.w.t.latch.d[r] < 0 { return ve_no(g, NO_COUNT()) }
    if lp_latch_cond(m, g, r) < 0 || !lp_ends(m, g, r) { return ve_no(g, NO_COUNT()) }
    if lp_size(g, m, r) > 200 { return ve_no(g, NO_SIZE()) }
    g.w.x.now.r = r
    g.w.x.now.sticky = false
    g.w.within = false
    g.w.x.now.keep = false
    g.w.x.now.most = 16
    g.w.x.now.limit = LP_MAX()
    g.w.x.tick += 1
    g.w.x.red.n = 0
    lp_close(m, g, r)
    lp_sync(g, m)
    ve_room(g, m)
    if !ve_list(m, g, r) { return false }
    ve_guards(m, g, r)
    // A speculative search computes even guarded roots for all lanes,
    // then repeats the matching group in scalar code on x64.
    if m.ops.flags[O_NO_RECORDS()] != 0 && g.w.x.bad.n > 0 {
        for i in irange(0, g.w.x.list.n) {
            let v = g.w.x.list.d[i]
            if m.ins.op[v] == O_FSQRT() && g.w.x.guard.d[m.ins.blk[v]] >= 0 { return ve_no(g, NO_GAIN()) }
        }
    }
    ve_kinds(m, g)
    vl_find(m, g, r)
    vp_find(m, g, r)
    if !ve_phis(m, g, r) || !ve_memory(m, g, r) { return false }
    mut watched = false
    mut at = 0
    while at < g.w.x.red.n {
        let fine = if vp_is(g, at) { true } else if g.w.x.red.d[at + RD_OP()] == O_ADD() { ve_sum_lanes(m, g, at) } else { ve_other_lanes(m, g, at) }
        if !fine { return ve_no(g, NO_CHAIN()) }
        if g.w.x.red.d[at + RD_MODE()] == RM_WATCH() { watched = true }
        at += RD_ROW()
    }
    if !ve_widths(m, g) { return ve_no(g, NO_LANES()) }
    if watched { if (lp_effects(m, g, r) & EF_STORE()) != 0 || g.w.x.now.sticky || g.w.x.bad.n > 0 { return ve_no(g, NO_WATCH()) } }
    // The flag does not tell whether the sum left its type in front of the exit or behind it
    if g.w.x.now.sticky && ve_leaves(g) { return ve_no(g, NO_EXITS()) }
    // A turn that is left in the middle would have to look at the flag there, and nobody else may set it
    if vp_any(g) && (g.w.x.now.sticky || g.w.x.bad.n > 0) { return ve_no(g, NO_WATCH()) }
    if g.w.x.now.sticky && ve_flagged(m) { ve_flags(m, g) }
    ve_outs(m, g, r)
    return ve_rounds(m, g, r)
}

// ---- numbers from outside --------------------------------------------------------------------------------------------------
// A number that does not change in the loop and of which nothing is known makes the lanes wide wherever it is compared
// with narrow ones or added to them. If the lanes get smaller when it is narrow too, a test in front of the vector
// loops makes sure that it is; the loop itself does the work when it is not.
fn vec_choose(mut m: Ir, mut g: Cfg, r: int) -> bool {
    g.w.x.ranges.fits.n = 0
    ve_thin(m, g, r)
    let plain = vec_plan(m, g, r)
    let why = g.w.x.now.why
    let bits = if plain { ve_all_bits(m, g) } else { LP_MAX() }
    if !plain && why != NO_LANES() && why != NO_CHAIN() && why != NO_WATCH() { return false }
    ve_fits(m, g)
    if g.w.x.ranges.fits.n == 0 { return plain }
    // The plan points into the facts: from here on both are made anew. Every number found narrows what is made of it
    g.w.x.ranges.fits.n = 0
    ve_thin_facts(m, g, r)
    ve_fits(m, g)
    g.w.x.now.why = 0
    if vec_plan(m, g, r) { if ve_all_bits(m, g) < bits { return true } }
    g.w.x.ranges.fits.n = 0
    ve_thin_facts(m, g, r)
    g.w.x.now.why = 0
    return vec_plan(m, g, r)
}

// Bits of all lanes that one round needs
fn ve_all_bits(m: Ir, mut g: Cfg) -> int {
    mut sum = 0
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        if g.w.x.kind.d[v] == VK_RED() { sum += ve_chain_lane(m, g, v) }
        else if g.w.x.need.d[v] > 0 { sum += if g.w.x.kind.d[v] == VK_BIT() { ve_bit_width(m, g, v) } else { g.w.x.wide.d[v] } }
        i += 1
    }
    return sum
}

fn ve_fits(m: Ir, mut g: Cfg) {
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        let op = m.ins.op[v]
        if op == O_ICMP() || (op >= O_SMIN() && op <= O_UMAX()) || op == O_ADD() || op == O_SUB() || op == O_MUL() || op == O_SADDT() || op == O_SSUBT() || op == O_SMULT() {
            ve_fit(m, g, op, m.ins.a[v], m.ins.b[v])
            ve_fit(m, g, op, m.ins.b[v], m.ins.a[v])
        }
        i += 1
    }
}

// The number v from outside meets x in operation op
fn ve_fit(m: Ir, mut g: Cfg, op: int, x: int, v: int) {
    if ve_inside(g, v) || !ve_inside(g, x) || lp_is_const(m, v) || g.w.x.kind.d[x] == VK_IV() || g.w.x.ranges.fits.n >= 24 { return }
    let w = ve_tells(m, g, x)
    mut lo = 0
    mut hi = 0
    if op == O_ICMP() || (op >= O_SMIN() && op <= O_UMAX()) {
        if w == 64 { return }
        // The lanes of the other number
        lo = if ve_plain(m, g, x, w) { 0 } else { 0 - (1 << (w - 1)) }
        hi = if lo == 0 { (1 << w) - 1 } else { (1 << (w - 1)) - 1 }
    } else {
        // Lanes of twice the width hold the sum, and of four times the width the product with a byte
        if w > 16 { return }
        let product = op == O_MUL() || op == O_SMULT()
        lo = 0 - (1 << if product { 15 } else { 2 * w - 2 })
        hi = 0 - 1 - lo
    }
    lp_range(m, g, v, 0)
    if lp_within(g, v, lo, hi) || lp_lo(g, v) > hi || lp_hi(g, v) < lo { return }
    ints_push(g.w.x.ranges.fits, v)
    ints_push(g.w.x.ranges.fits, lo)
    ints_push(g.w.x.ranges.fits, hi)
    lp_narrow(g, v, lo, hi)
}

fn vec_fit(mut m: Ir, mut g: Cfg) -> int {
    mut ok = 0 - 1
    mut i = 0
    while i < g.w.x.ranges.fits.n {
        let v = g.w.x.ranges.fits.d[i]
        let lo = g.w.x.ranges.fits.d[i + 1]
        ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULE(), lp_addi(m, g, v, 0 - lo), lp_int(m, g, m.ins.ty[v], g.w.x.ranges.fits.d[i + 2] - lo)))
        i += 3
    }
    return ok
}

// With |step| <= 2^20 and fewer than 2^32 rounds, the displacement fits in 52 bits.
fn vec_thin(mut m: Ir, mut g: Cfg, r: int, ok0: int) -> int {
    mut ok = ok0
    if g.w.x.ranges.thin.n == 0 { return ok }
    let bias = 0 - ve_thin_min(g)
    let top = lp_int(m, g, T_I64(), ve_thin_top(g) + bias)
    let turns = lp_addi(m, g, g.w.x.now.trip, 0 - 1)
    ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULT(), turns, lp_int(m, g, T_I64(), ve_thin_top(g))))
    for i in irange(0, g.w.x.ranges.thin.n) {
        let row = lp_row(m, g, g.w.x.ranges.thin.d[i], false, 0)
        lp_row_step(m, g, r, row)
        let step = g.w.v.step
        let first = lp_addi(m, g, lp_make(m, g, lp_row_first_of(m, g, r, row)), bias)
        ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULT(), first, top))
        if step != 0 { ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULT(), lp_add(m, g, first, lp_muli(m, g, turns, step)), top)) }
    }
    return ok
}

// ---- in front of the loop -------------------------------------------------------------------------------------------------
// Two groups do not touch each other in any round: the end of one is not behind the start of the other
fn vec_apart(mut m: Ir, mut g: Cfg, a: int, b: int) -> int {
    let one = vec_ends(m, g, vec_bound(m, g, a, true), vec_bound(m, g, b, false))
    let two = vec_ends(m, g, vec_bound(m, g, b, true), vec_bound(m, g, a, false))
    if lp_is_const(m, one) { if m.ins.x[one] != 0 { return one } ; return two }
    if lp_is_const(m, two) { if m.ins.x[two] != 0 { return two } ; return one }
    // AArch64 asks for two conditions with one jump, x86-64 has to put them into registers
    if ve_wide_products(m) { return vec_gap(m, g, a, b) }
    return lp_put(m, g, ins_free(m, O_OR(), T_I32(), one, two, 0 - 1, 0, 0))
}

// The same with one comparison: a begins D bytes behind b, and they have A and B bytes. Then D is at least B or at most -A, so D - B, as a number
// without a sign, is at most -(A + B). In loops inside loops D is often the same for every row, and the outer loop asks only once
fn vec_gap(mut m: Ir, mut g: Cfg, a: int, b: int) -> int {
    let x = vec_bound(m, g, a, false)
    let y = vec_bound(m, g, b, false)
    let way = lp_row_mix(g, lp_row(m, g, x, false, 0), 1, lp_row(m, g, y, false, 0), 0 - 1)
    let gap = if way >= 0 { lp_make(m, g, way) } else { lp_sub(m, g, x, y) }
    let long = vec_bytes(m, g, b)
    let both = lp_add(m, g, vec_bytes(m, g, a), long)
    return lp_cmp(m, g, C_ULE(), lp_sub(m, g, gap, long), lp_sub(m, g, lp_int(m, g, T_I64(), 0), both))
}

// Bytes from the first one to the last one that a group touches in all rounds
fn vec_bytes(mut m: Ir, mut g: Cfg, at: int) -> int {
    let step = g.w.x.grp.d[at + GR_STEP()]
    let far = lp_muli(m, g, lp_addi(m, g, g.w.x.now.trip, 0 - 1), if step < 0 { 0 - step } else { step })
    return lp_addi(m, g, far, g.w.x.grp.d[at + GR_HIGH()] - g.w.x.grp.d[at + GR_LOW()])
}

// x <= y for two addresses. Addresses of one object do not wrap, so their difference tells it when it is known
fn vec_ends(mut m: Ir, mut g: Cfg, x: int, y: int) -> int {
    let way = lp_row_mix(g, lp_row(m, g, y, false, 0), 1, lp_row(m, g, x, false, 0), 0 - 1)
    if way >= 0 {
        let pre = g.w.t.pre.d[g.w.x.now.r]
        if lp_least(m, g, pre, way) >= 0 { return lp_int(m, g, T_I32(), 1) }
        if lp_least(m, g, pre, lp_row_mix(g, way, 0 - 1, lp_row_new(g, 0), 0)) > 0 { return lp_int(m, g, T_I32(), 0) }
    }
    return lp_cmp(m, g, C_ULE(), x, y)
}

// The first byte that a group touches in all rounds, or the byte behind the last one
fn vec_bound(mut m: Ir, mut g: Cfg, at: int, end: bool) -> int {
    let step = g.w.x.grp.d[at + GR_STEP()]
    let base = vc_base(m, g, at)
    let edge = g.w.x.grp.d[at + if end { GR_HIGH() } else { GR_LOW() }]
    if step == 0 || (step > 0) != end { return lp_addi(m, g, base, edge) }
    let way = lp_muli(m, g, lp_addi(m, g, g.w.x.now.trip, 0 - 1), step)
    return lp_addi(m, g, lp_add(m, g, base, way), edge)
}

// now.total: rounds in which no index leaves its bounds. Returns what has to hold besides, or -1
fn vec_limits(mut m: Ir, mut g: Cfg, r: int) -> int {
    let zero = lp_int(m, g, T_I64(), 0)
    mut ok = 0 - 1
    mut i = 0
    while i < g.w.x.lim.n {
        let c = g.w.x.lim.d[i]
        let n = m.ins.b[c]
        // An index that is right only modulo 2^64 is a number as well when the rounds are few (un_short)
        let short = lp_linear(m, g, r, m.ins.a[c], 0) != 2
        let first = lp_make(m, g, if short { lp_row_first_of(m, g, r, lp_row(m, g, m.ins.a[c], false, 0)) } else { lp_row_first(m, g, r, m.ins.a[c]) })
        lp_row_step(m, g, r, lp_row(m, g, m.ins.a[c], !short, 0))
        if short { ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULE(), g.w.x.now.trip, lp_int(m, g, T_I64(), UN_ROUNDS()))) }
        let step = g.w.v.step
        mut most = 0
        if step > 0 {
            let way = lp_bin(m, g, O_SMAX(), T_I64(), lp_sub(m, g, n, first), zero)
            most = if step == 1 { way } else { lp_divide(m, g, lp_addi(m, g, way, step - 1), lp_int(m, g, T_I64(), step)) }
            ok = lp_both(m, g, ok, lp_cmp(m, g, C_GE(), first, zero))
        } else {
            let by = lp_int(m, g, T_I64(), 0 - step)
            most = lp_addi(m, g, lp_divide(m, g, lp_bin(m, g, O_SMAX(), T_I64(), first, zero), by), 1)
            ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULT(), first, n))
        }
        g.w.x.now.total = lp_bin(m, g, O_UMIN(), T_I64(), g.w.x.now.total, most)
        i += 1
    }
    return ok
}

// ---- is it worth it -------------------------------------------------------------------------------------------------------
// Time in units of 1/420 cycle: 4 vector units, 3 loads, 2 stores, 10 instructions per cycle
fn vec_time(ops: int, loads: int, stores: int) -> int {
    return max2(max2(ops * 105, loads * 140), max2(stores * 210, (ops + loads + stores) * 42))
}

fn vec_weight(op: int) -> int {
    if op == O_FDIV() || op == O_FSQRT() || op == O_VFDIV() || op == O_VFSQRT() { return 4 }
    return 1
}

// x86-64 has one unit for divisions and roots, and the next one has to wait until it is free: about 4.5 cycles for a single number and little more
// for 256 bits, which are two of the vectors here
fn vec_wait(m: Ir, slow: int, single: bool) -> int { return if m.ops.flags[O_NO_RECORDS()] == 0 { 0 } else { slow * if single { 1890 } else { 1092 } } }

// The time one round of the loop itself takes at least
fn vec_scalar_time(m: Ir, mut g: Cfg, r: int) -> int {
    mut ints = 0
    mut floats = 0
    mut loads = 0
    mut stores = 0
    mut products = 0
    mut slow = 0
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        let op = m.ins.op[v]
        if vec_weight(op) > 1 && g.w.x.need.d[v] > 0 { slow += 1 }
        if op == O_LOAD() { loads += 1 }
        else if op == O_STORE() { stores += 1 }
        else if op == O_CHK() || op == O_CHKIDX() || lp_is_checked(op) { ints += 2 }
        else if op == O_PHI() || op == O_SELECT() || (op >= O_SMIN() && op <= O_UMAX()) { ints += 2 }
        // A comparison whose result is a number: compare, then make it one
        else if op == O_ICMP() && g.w.x.need.d[v] > 0 { ints += 2 }
        // Bits are counted in a vector register: over, count, add, back
        else if op == O_POPCNT() { floats += 4 }
        else if op >= O_FADD() && op <= O_BITS() || op == O_FCMP() { floats += vec_weight(op) }
        else if g.w.x.need.d[v] > 0 && !(op >= O_SEXT() && op <= O_TRUNC()) { ints += 1 }
        if ve_is_wide_product(m, g, v) { products += 1 }
        i += 1
    }
    // Exact totals are off the list too: sum, comparison, sign, carry and two more sums
    i = 0
    while i < g.w.x.red.n {
        if vp_is(g, i) { if vp_first(g, i) && vp_halves(m, g, i) { ints += 6 } }
        i += RD_ROW()
    }
    // Sums in 32 lanes are off the list: a load, the sum and a store
    let rings = g.w.x.ring.n / RG_ROW()
    loads += rings
    stores += rings
    floats += rings
    // The loop counts and jumps, and every other branch jumps too
    let all = ints + floats + loads + stores + g.w.t.count.d[r]
    // One jump is taken in a cycle; with a condition inside it is the one back and every second time that around the condition
    let jumps = if g.w.t.count.d[r] > 2 { 630 } else { 0 }
    return max2(max2(max2(max2(floats * 105, ints * 60), max2(loads * 140, stores * 210)), all * 42), max2(max2(jumps, products * 420), vec_wait(m, slow, true)))
}

// x86-64 begins one product of whole numbers in a cycle
fn ve_is_wide_product(m: Ir, g: Cfg, v: int) -> bool { return (m.ins.op[v] == O_MUL() || m.ins.op[v] == O_SMULT()) && g.w.x.need.d[v] > 0 && g.w.x.wide.d[v] == 64 && ve_wide_products(m) && !ve_few_ones(m, m.ins.b[v]) }

// What vec_measure counts, places in g.w.p
fn PM_TIME() -> int { return 0 }
fn PM_FIXED() -> int { return 1 }       // registers that hold something in the whole loop
fn PM_MOST() -> int { return 2 }        // registers for values that come and go
fn PM_OPS() -> int { return 3 }
fn PM_LOADS() -> int { return 4 }
fn PM_STORES() -> int { return 5 }
fn PM_ALIVE() -> int { return 6 }
fn PM_SLOW() -> int { return 7 }        // divisions and roots

// Instructions of the vector loop that are of use, their time and the registers they need
fn vec_measure(m: Ir, mut g: Cfg) {
    let head = g.w.x.now.head
    let latch = g.w.x.now.latch
    lp_copies(g, m)
    ints_fill(g.w.p, 8, 0)
    mut v = m.blk.first[head]
    while lp_is_phi(m, v) {
        if m.ins.ty[v] == T_V() {
            g.w.p.d[PM_FIXED()] += 1
            vec_measure_use(m, g, lp_phi_of(m, v, latch))
        }
        v = m.ins.nx[v]
    }
    if latch != head { vec_measure_block(m, g, latch) }
    vec_measure_block(m, g, head)
    g.w.x.now.ops = g.w.p.d[PM_OPS()] + g.w.p.d[PM_LOADS()] + g.w.p.d[PM_STORES()]
    g.w.p.d[PM_TIME()] = vec_time(g.w.p.d[PM_OPS()], g.w.p.d[PM_LOADS()], g.w.p.d[PM_STORES()])
}

fn vec_measure_use(m: Ir, mut g: Cfg, u: int) {
    if m.ins.ty[u] != T_V() || lp_known(g, u) { return }
    let b = m.ins.blk[u]
    if lp_is_phi(m, u) && b == g.w.x.now.head { return }
    lp_is(g, u, 1)
    if b == g.w.x.now.head || b == g.w.x.now.latch {
        g.w.p.d[PM_ALIVE()] += 1
        g.w.p.d[PM_MOST()] = max2(g.w.p.d[PM_MOST()], g.w.p.d[PM_ALIVE()])
    } else {
        g.w.p.d[PM_FIXED()] += 1
    }
}

// From the last instruction to the first one, so that a value is alive between its last use and its birth
fn vec_measure_block(m: Ir, mut g: Cfg, b: int) {
    mut v = m.blk.last[b]
    while v >= 0 && !lp_is_phi(m, v) {
        let op = m.ins.op[v]
        let used = m.ins.ty[v] == T_V() && lp_known(g, v)
        if used { g.w.p.d[PM_ALIVE()] -= 1 }
        if used || op == O_STORE() || (m.ins.ty[v] != T_V() && (op_flags(m, v) & OF_VEC()) != 0) {
            if vec_weight(op) > 1 { g.w.p.d[PM_SLOW()] += 1 }
            // Records cost a load or a store and a shuffle for each of their vectors
            if op == O_LOADN() {
                g.w.p.d[PM_LOADS()] += m.ins.x[v]
                g.w.p.d[PM_OPS()] += m.ins.x[v]
            } else if op == O_STOREN() {
                g.w.p.d[PM_STORES()] += m.ins.b[v] - 1
                g.w.p.d[PM_OPS()] += m.ins.b[v] - 1
            } else if op == O_PROJ() { }
            else if op == O_STORE() { g.w.p.d[PM_STORES()] += 1 } else if op == O_LOAD() { g.w.p.d[PM_LOADS()] += 1 } else { g.w.p.d[PM_OPS()] += if op == O_VMUL() && m.ins.k[v] == VC_2D() { 4 } else { vec_weight(op) } }
            let n = n_uses(m, v)
            mut i = 0
            while i < n {
                if use_at(m, v, i) >= 0 { vec_measure_use(m, g, use_at(m, v, i)) }
                i += 1
            }
        }
        v = m.ins.pv[v]
    }
}

// Writes the loop once with a single vector, looks at it and decides. The number of vectors in a turn, 0 = no gain
fn vec_try(mut m: Ir, mut g: Cfg, r: int) -> int {
    let kept = g.w.x.blocks.n
    vc_begin(m, g)
    vc_stand(m, g, vc_block(m, g))
    vc_body(m, g, 1, g.w.x.now.total, false)
    if g.w.x.now.why != 0 { return 0 }
    vec_measure(m, g)
    let own = (g.w.x.acc.n / 2) + g.w.x.ivs.n / IV_ROW()
    mut sums = g.w.x.acc.n / 2
    mut flag = ve_real(g)
    while flag < g.w.x.red.n {
        sums -= g.w.x.red.d[flag + RD_COUNT()]
        g.w.p.d[PM_OPS()] -= g.w.x.red.d[flag + RD_MASKED()]
        g.w.x.now.ops -= g.w.x.red.d[flag + RD_MASKED()]
        flag += RD_ROW()
    }
    g.w.p.d[PM_TIME()] = vec_time(g.w.p.d[PM_OPS()], g.w.p.d[PM_LOADS()], g.w.p.d[PM_STORES()])
    g.w.x.blocks.n = kept
    let ops = g.w.x.now.ops
    mut products = 0
    for i in irange(0, g.w.x.list.n) { if ve_is_wide_product(m, g, g.w.x.list.d[i]) { products += 1 } }
    // Wide products count as four operations; they are eight, but two copies become one
    let time = if products > 0 { vec_time((g.w.p.d[PM_OPS()] + 4 * products) / 2, g.w.p.d[PM_LOADS()], g.w.p.d[PM_STORES()]) } else { g.w.p.d[PM_TIME()] }
    if ops == 0 || max2(time, vec_wait(m, g.w.p.d[PM_SLOW()], false)) * 10 > vec_scalar_time(m, g, r) * g.w.x.now.rounds * 9 { return 0 }
    g.w.x.now.last = vec_last(m, g)
    let fixed = g.w.p.d[PM_FIXED()] - own + if g.w.x.now.last == LV_AHEAD() { g.w.p.d[PM_STORES()] } else { 0 }
    let come = g.w.p.d[PM_MOST()]
    if fixed + own + come > 40 { return 0 }
    mut slow = false
    for i in irange(0, g.w.x.list.n) { if vec_weight(m.ins.op[g.w.x.list.d[i]]) > 1 && g.w.x.need.d[g.w.x.list.d[i]] > 0 { slow = true } }
    g.w.x.now.weave = if products >= 2 { 2 } else { b2i(slow) }
    if vl_any(g) {
        let lanes = vl_copies(g, fixed, own, come)
        if m.ops.flags[O_NO_RECORDS()] != 0 { ve_pass(m, g, lanes) }
        return lanes
    }
    let total = g.w.x.red.n == 2 * RD_ROW() && vp_is(g, 0) && vp_halves(m, g, 0) && ops <= 8
    let ends = ops <= 8 && ve_only_ends(g)
    mut copies = 1
    while copies < 8 {
        let next = copies * 2
        // Enough work for a turn, and enough separate sums for their latency of about 3 cycles
        let busy = ops * copies >= 16 && (sums == 0 || time * copies >= 1260)
        // The back end for x86-64 joins two copies to vectors of 256 bits
        // A chain of wide products waits longer than it computes: two such vectors overlap
        // A total of integers alone waits for memory: four such vectors have the fewest instructions around it
        // The smallest and the largest number take two instructions that wait for each other
        let joined = m.ops.flags[O_NO_RECORDS()] != 0 && (next == 2 || (next == 4 && products >= 2) || (next == 8 && (total || ends)))
        if (busy && !joined) || fixed + own * next + come > 30 || ops * next > (if joined { if next == 4 { 320 } else { 160 } } else { 80 }) || (next == 8 && sums == 0) { break }
        if g.w.v.most / next < 2 * g.w.x.now.rounds || next * g.w.x.now.rounds > min2(g.w.x.now.apart, g.w.x.now.limit) { break }
        copies = next
    }
    // Two lanes are no faster than two products of plain registers
    if copies == 1 && products > 0 { return 0 }
    ve_pass(m, g, copies)
    return copies
}

// Is all that the loop does to look for the least or the largest number of 64 bits? AVX2 compares and selects for that
fn ve_only_ends(g: Cfg) -> bool {
    mut at = 0
    while at < g.w.x.red.n {
        let op = g.w.x.red.d[at + RD_OP()]
        if op < O_SMIN() || op > O_UMAX() || g.w.x.red.d[at + RD_LANE()] != 64 { return false }
        at += RD_ROW()
    }
    return g.w.x.red.n > 0
}

// Slow operations overlap when copies stand side by side, and neighbours in memory are read and written by one instruction
fn ve_pass(m: Ir, mut g: Cfg, copies: int) {
    if copies < 2 || g.w.x.bad.n > 0 { return }
    let n = copies * g.w.x.now.rounds
    g.w.x.now.pass = if ve_turn_apart(m, g) < n { 0 } else if ve_stores_apart(m, g, n) { 2 } else { 1 }
    if g.w.x.now.pass != 0 { g.w.x.now.weave = max2(g.w.x.now.weave, 1) }
}

// The state in front of the first vector loop
fn vc_begin(mut m: Ir, mut g: Cfg) {
    g.w.x.now.done = vc_int(m, g, T_I64(), 0)
    g.w.x.now.place = g.w.x.now.done
    mut at = 0
    while at < g.w.x.red.n {
        g.w.x.red.d[at + RD_NOW()] = if g.w.x.red.d[at + RD_MODE()] == RM_LANES() { vc_neutral(m, g, at) } else { g.w.x.red.d[at + RD_START()] }
        at += RD_ROW()
    }
}

// Block in front of the loop itself with a phi for each of the header, in the same order
fn vc_rest(mut m: Ir, mut g: Cfg) -> int {
    let b = vc_block(m, g)
    mut p = m.blk.first[g.w.t.head.d[g.w.x.now.r]]
    while lp_is_phi(m, p) {
        ins_link_before(m, ins_free(m, O_PHI(), m.ins.ty[p], m.pool.n, 0, 0 - 1, 0, 0), m.blk.last[b])
        p = m.ins.nx[p]
    }
    g.w.x.now.rest = b
    g.w.x.blocks.n -= 1
    return b
}

// ---- the rounds that do not fill a vector -----------------------------------------------------------------------
fn LV_LOOP() -> int { return 0 }        // the loop itself does them
fn LV_AGAIN() -> int { return 1 }       // one more vector that ends with the last round: some rounds are done again
fn LV_AHEAD() -> int { return 2 }       // the same, but it is computed in front of the vector loops and stored behind them
fn LV_MASKED() -> int { return 3 }      // the same behind the loops, with a mask that leaves out what was done before

// When store i of mem touches the bytes of load j: 0 = never, 1 = only in the same round and after the load, 2 = anything else
fn vec_meets(m: Ir, mut g: Cfg, i: int, j: int) -> int {
    let a = g.w.x.mem.d[i + MM_GROUP()]
    let b = g.w.x.mem.d[j + MM_GROUP()]
    mut k = 0
    while k < g.w.x.near.n {
        if (g.w.x.near.d[k] == a && g.w.x.near.d[k + 1] == b) || (g.w.x.near.d[k] == b && g.w.x.near.d[k + 1] == a) { return 0 }
        k += 2
    }
    if !lp_may_meet(m, g, g.w.x.mem.d[i], g.w.x.mem.d[j]) { return 0 }
    let free = (m.blk.facts[g.w.t.head.d[g.w.x.now.r]] & LF_INDEPENDENT()) != 0
    let same = if j < i { 1 } else { 2 }
    if a != b { return if free { same } else { 2 } }
    // The load in round t after that of the store: they touch the same bytes when step * t lies between these
    let step = max2(g.w.x.grp.d[a + GR_STEP()], 0 - g.w.x.grp.d[a + GR_STEP()])
    let d = g.w.x.mem.d[j + MM_OFF()] - g.w.x.mem.d[i + MM_OFF()]
    let low = 0 - d - g.w.x.mem.d[j + MM_SIZE()]
    let high = g.w.x.mem.d[i + MM_SIZE()] - d
    if !free && (low < 0 - step || high > step) { return 2 }
    return if low < 0 && high > 0 { same } else { 0 }
}

// Half a vector of rounds done one by one costs more than a mask, and the end of a loop with an unknown number of
// rounds is guessed wrong; but a mask needs lanes to leave out
fn vec_last(m: Ir, mut g: Cfg) -> int {
    if vl_any(g) || vp_any(g) { return LV_LOOP() }
    mut sums = false
    mut at = 0
    while at < g.w.x.red.n {
        let op = g.w.x.red.d[at + RD_OP()]
        if op == O_ADD() || op == O_XOR() { sums = true }
        at += RD_ROW()
    }
    mut meets = 0
    mut pairs = false
    mut i = 0
    while i < g.w.x.mem.n {
        if m.ins.op[g.w.x.mem.d[i]] == O_STORE() {
            if g.w.x.grp.d[g.w.x.mem.d[i + MM_GROUP()] + GR_STEP()] >= 2 * g.w.x.mem.d[i + MM_SIZE()] { pairs = true }
            mut j = 0
            while j < g.w.x.mem.n {
                if m.ins.op[g.w.x.mem.d[j]] == O_LOAD() { meets = max2(meets, vec_meets(m, g, i, j)) }
                j += MM_ROW()
            }
        }
        i += MM_ROW()
    }
    if meets == 0 && !sums { return LV_AGAIN() }
    if meets == 1 && ve_real(g) == 0 && g.w.x.bad.n == 0 { return LV_AHEAD() }
    return if g.w.x.now.rounds >= 4 && !pairs { LV_MASKED() } else { LV_LOOP() }
}

// ---- putting it in ------------------------------------------------------------------------------------------------------------
// Behind the vector loops: on to the rounds that are left, or out
fn vec_finish(mut m: Ir, mut g: Cfg, r: int) {
    let latch = g.w.t.latch.d[r]
    let out = ve_exit(m, g, r)
    let from = g.w.x.now.block
    if g.w.x.now.keep {
        vc_leave(m, g)
        return
    }
    vc_settle(m, g)
    let left = lp_cmp(m, g, C_NE(), g.w.x.now.done, g.w.x.now.trip)
    mut p = m.blk.first[g.w.t.head.d[r]]
    mut q = m.blk.first[g.w.x.now.rest]
    while lp_is_phi(m, p) {
        lp_phi_add(m, q, from, vc_after(m, g, p))
        p = m.ins.nx[p]
        q = m.ins.nx[q]
    }
    p = m.blk.first[out]
    while lp_is_phi(m, p) {
        mut x = lp_phi_of(m, p, latch)
        if ve_kind(g, x) == VK_RED() { x = vc_result(m, g, g.w.x.need.d[x]) }
        else if lp_varies(g, m, r, x) {
            // Linear in the number of the round: its value in the last one
            let row = lp_row(m, g, x, false, 0)
            lp_row_step(m, g, r, row)
            let way = lp_muli(m, g, lp_addi(m, g, g.w.x.now.trip, 0 - 1), g.w.v.step)
            x = lp_add(m, g, lp_make(m, g, lp_row_first_of(m, g, r, row)), way)
        }
        lp_phi_add(m, p, from, x)
        p = m.ins.nx[p]
    }
    lp_branch(m, from, left, g.w.x.now.rest, out)
}

fn vec_connect(mut m: Ir, mut g: Cfg, r: int, ok: int) {
    let h = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    let rest = g.w.x.now.rest
    mut after = pre
    ints_push(g.w.x.blocks, rest)
    mut i = 0
    while i < g.w.x.blocks.n {
        blk_place_after(m, g.w.x.blocks.d[i], after)
        after = g.w.x.blocks.d[i]
        i += 1
    }
    mut p = m.blk.first[h]
    mut q = m.blk.first[rest]
    while lp_is_phi(m, p) {
        lp_phi_add(m, q, pre, lp_phi_of(m, p, pre))
        lp_phi_set(m, p, pre, q)
        p = m.ins.nx[p]
        q = m.ins.nx[q]
    }
    lp_rename_pred(m, h, pre, rest)
    vc_go(m, rest, h)
    lp_branch(m, pre, ok, g.w.x.now.front, rest)
    m.blk.facts[h] = bor(m.blk.facts[h], LF_DONE())
}

// ---- whole-loop runtime kernels (axpy, scale, dot) ----------------------------
fn vk_bits(mut m: Ir, mut g: Cfg, v: int, is_f64: bool) -> int {
    if is_f64 { return lp_put(m, g, ins_free(m, O_BITS(), T_I64(), v, 0 - 1, 0 - 1, 0, T_F64())) }
    let b32 = lp_put(m, g, ins_free(m, O_BITS(), T_I32(), v, 0 - 1, 0 - 1, 0, T_F32()))
    return lp_un(m, g, O_ZEXT(), T_I64(), b32)
}

fn vk_call4(mut m: Ir, g: Cfg, name: str, a0: int, a1: int, a2: int, a3: int) {
    let at = ints_push(m.pool, a0)
    ints_push(m.pool, a1)
    ints_push(m.pool, a2)
    ints_push(m.pool, a3)
    lp_put(m, g, ins_free(m, O_CALLX(), T_NONE(), at, 4, 0 - 1, name_of_str(m.names, name), 0))
}

fn vk_unit(g: Cfg, mi: int, size: int) -> bool {
    let grp = g.w.x.mem.d[mi + MM_GROUP()]
    return g.w.x.mem.d[mi + MM_SIZE()] == size && g.w.x.mem.d[mi + MM_OFF()] == 0 && g.w.x.mem.d[mi + MM_PART()] == 0 && g.w.x.grp.d[grp + GR_STEP()] == size
}

fn vk_is_mul_pair(m: Ir, v: int, x: int, y: int) -> bool {
    if v < 0 || m.ins.op[v] != O_FMUL() { return false }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    return (a == x && b == y) || (a == y && b == x)
}

// Returns loop-invariant factor `a` if `v == a * x + z` (via O_FMA or O_FADD+O_FMUL), else -1
fn vk_axpy_factor(m: Ir, g: Cfg, v: int, x: int, z: int) -> int {
    if v < 0 { return 0 - 1 }
    let op = m.ins.op[v]
    if op == O_FMA() && m.ins.c[v] == z {
        if m.ins.b[v] == x && !ve_inside(g, m.ins.a[v]) { return m.ins.a[v] }
        if m.ins.a[v] == x && !ve_inside(g, m.ins.b[v]) { return m.ins.b[v] }
    }
    if op == O_FADD() {
        let p = if m.ins.a[v] == z { m.ins.b[v] } else if m.ins.b[v] == z { m.ins.a[v] } else { 0 - 1 }
        if p >= 0 && m.ins.op[p] == O_FMUL() {
            if m.ins.b[p] == x && !ve_inside(g, m.ins.a[p]) { return m.ins.a[p] }
            if m.ins.a[p] == x && !ve_inside(g, m.ins.b[p]) { return m.ins.b[p] }
        }
    }
    return 0 - 1
}

// Returns loop-invariant factor `a` if `v == a * x`, else -1
fn vk_scale_factor(m: Ir, g: Cfg, v: int, x: int) -> int {
    if v < 0 || m.ins.op[v] != O_FMUL() { return 0 - 1 }
    if m.ins.b[v] == x && !ve_inside(g, m.ins.a[v]) { return m.ins.a[v] }
    if m.ins.a[v] == x && !ve_inside(g, m.ins.b[v]) { return m.ins.b[v] }
    return 0 - 1
}

fn vk_is_fma_acc(m: Ir, v: int, x: int, y: int, acc: int) -> bool {
    if v < 0 { return false }
    let op = m.ins.op[v]
    if op == O_FMA() && m.ins.c[v] == acc {
        return (m.ins.a[v] == x && m.ins.b[v] == y) || (m.ins.a[v] == y && m.ins.b[v] == x)
    }
    if op == O_FADD() {
        if m.ins.a[v] == acc { return vk_is_mul_pair(m, m.ins.b[v], x, y) }
        if m.ins.b[v] == acc { return vk_is_mul_pair(m, m.ins.a[v], x, y) }
    }
    return false
}

fn vk_lanes_ptr(mut m: Ir, mut g: Cfg, at: int) -> int {
    let slot = m.ins.a[g.w.x.ring.d[at + RG_LOAD()]]
    let off = m.ins.x[g.w.x.ring.d[at + RG_STORE()]]
    return if off == 0 { slot } else { lp_addi(m, g, slot, off) }
}

fn vk_only_store(m: Ir, g: Cfg, sy: int) -> bool {
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        let op = m.ins.op[v]
        if op == O_STORE() && v != sy { return false }
        if op == O_CHK() || op == O_CHKIDX() || op == O_CALL() || op == O_CALLX() || op == O_CALLP() { return false }
        i += 1
    }
    return true
}

fn vk_try_axpy(mut m: Ir, mut g: Cfg) -> bool {
    if g.w.x.gd.n != 0 { return false }
    if g.w.x.ring.n != 0 || g.w.x.grp.n != 2 * GR_ROW() || g.w.x.mem.n != 3 * MM_ROW() { return false }
    mut sy = 0 - 1
    mut sy_g = 0 - 1
    mut ly = 0 - 1
    mut lx = 0 - 1
    mut gx = 0 - 1
    mut i = 0
    while i < g.w.x.mem.n {
        let v = g.w.x.mem.d[i]
        if m.ins.op[v] == O_STORE() {
            sy = v
            sy_g = g.w.x.mem.d[i + MM_GROUP()]
        }
        i += MM_ROW()
    }
    if sy < 0 { return false }
    i = 0
    while i < g.w.x.mem.n {
        let v = g.w.x.mem.d[i]
        let grp = g.w.x.mem.d[i + MM_GROUP()]
        if m.ins.op[v] == O_LOAD() {
            if grp == sy_g { ly = v } else { lx = v ; gx = grp }
        }
        i += MM_ROW()
    }
    if ly < 0 || lx < 0 || gx < 0 { return false }
    let ty = m.ins.ty[ly]
    if ty != T_F32() && ty != T_F64() { return false }
    let size = if ty == T_F32() { 4 } else { 8 }
    if m.ins.ty[lx] != ty || !vk_only_store(m, g, sy) { return false }
    i = 0
    while i < g.w.x.mem.n {
        if !vk_unit(g, i, size) { return false }
        i += MM_ROW()
    }
    let a = vk_axpy_factor(m, g, m.ins.c[sy], lx, ly)
    if a < 0 || m.ins.ty[a] != ty { return false }
    let is_f64 = ty == T_F64()
    vc_begin(m, g)
    vc_stand(m, g, g.w.x.now.front)
    let xp = vc_base(m, g, gx)
    let yp = vc_base(m, g, sy_g)
    let ab = vk_bits(m, g, a, is_f64)
    vk_call4(m, g, if is_f64 { "rt_axpy_f64" } else { "rt_axpy_f32" }, xp, yp, g.w.x.now.total, ab)
    g.w.x.now.done = g.w.x.now.total
    return true
}

fn vk_try_scale(mut m: Ir, mut g: Cfg) -> bool {
    if g.w.x.gd.n != 0 { return false }
    if g.w.x.ring.n != 0 || (g.w.x.grp.n != GR_ROW() && g.w.x.grp.n != 2 * GR_ROW()) || g.w.x.mem.n != 2 * MM_ROW() { return false }
    mut sy = 0 - 1
    mut sy_g = 0 - 1
    mut lx = 0 - 1
    mut gx = 0 - 1
    mut i = 0
    while i < g.w.x.mem.n {
        let v = g.w.x.mem.d[i]
        let grp = g.w.x.mem.d[i + MM_GROUP()]
        if m.ins.op[v] == O_STORE() { sy = v ; sy_g = grp }
        if m.ins.op[v] == O_LOAD() { lx = v ; gx = grp }
        i += MM_ROW()
    }
    if sy < 0 || lx < 0 { return false }
    let ty = m.ins.ty[lx]
    if ty != T_F32() && ty != T_F64() { return false }
    let size = if ty == T_F32() { 4 } else { 8 }
    if !vk_only_store(m, g, sy) || !vk_unit(g, 0, size) || !vk_unit(g, MM_ROW(), size) { return false }
    let a = vk_scale_factor(m, g, m.ins.c[sy], lx)
    if a < 0 || m.ins.ty[a] != ty { return false }
    let is_f64 = ty == T_F64()
    vc_begin(m, g)
    vc_stand(m, g, g.w.x.now.front)
    let xp = vc_base(m, g, gx)
    let op = vc_base(m, g, sy_g)
    let ab = vk_bits(m, g, a, is_f64)
    vk_call4(m, g, if is_f64 { "rt_scale_f64" } else { "rt_scale_f32" }, xp, op, g.w.x.now.total, ab)
    g.w.x.now.done = g.w.x.now.total
    return true
}

fn vk_try_dot(mut m: Ir, mut g: Cfg) -> bool {
    if g.w.x.gd.n != 0 { return false }
    if g.w.x.ring.n != RG_ROW() || g.w.x.grp.n != 2 * GR_ROW() || g.w.x.mem.n != 2 * MM_ROW() { return false }
    let la = g.w.x.mem.d[0]
    let lb = g.w.x.mem.d[MM_ROW()]
    if m.ins.op[la] != O_LOAD() || m.ins.op[lb] != O_LOAD() { return false }
    let ty = m.ins.ty[la]
    if ty != T_F32() && ty != T_F64() { return false }
    if m.ins.ty[lb] != ty { return false }
    let size = if ty == T_F32() { 4 } else { 8 }
    if g.w.x.ring.d[RG_LANE()] != size * 8 { return false }
    if !vk_unit(g, 0, size) || !vk_unit(g, MM_ROW(), size) { return false }
    if !vk_only_store(m, g, 0 - 1) { return false }
    let old = g.w.x.ring.d[RG_LOAD()]
    let rnew = g.w.x.ring.d[RG_NEW()]
    if !vk_is_fma_acc(m, rnew, la, lb, old) { return false }
    let is_f64 = ty == T_F64()
    vc_begin(m, g)
    vc_stand(m, g, g.w.x.now.front)
    let ap = vc_base(m, g, g.w.x.mem.d[MM_GROUP()])
    let bp = vc_base(m, g, g.w.x.mem.d[MM_ROW() + MM_GROUP()])
    let n_al = lp_bin(m, g, O_AND(), T_I64(), g.w.x.now.total, lp_int(m, g, T_I64(), 0 - 32))
    let lp = vk_lanes_ptr(m, g, 0)
    vk_call4(m, g, if is_f64 { "rt_dot_add_f64_lanes" } else { "rt_dot_add_f32_lanes" }, ap, bp, n_al, lp)
    g.w.x.now.done = n_al
    return true
}

// Keep elementary functions in the ordinary vector path. The exact
// polynomial, range reduction and any work after the function are part
// of the expression and must remain the same as in its scalar tail.
fn vec_kernel(mut m: Ir, mut g: Cfg) -> bool {
    if g.w.x.now.scalar || g.w.x.now.keep || g.w.x.bad.n != 0 || g.w.x.red.n != 0 { return false }
    // The x64 runtime implements these helpers with scalar SSE. Keep the
    // ordinary vector plan so it can use AVX2 and the existing scalar tail.
    if m.ops.flags[O_NO_RECORDS()] != 0 { return false }
    if vk_try_axpy(m, g) { return true }
    if vk_try_scale(m, g) { return true }
    if vk_try_dot(m, g) { return true }
    return false
}

fn vec_loop(mut m: Ir, mut g: Cfg, r: int) -> bool {
    g.w.x.now.scalar = false
    if !vec_choose(m, g, r) {
        g.w.x.ranges.thin.n = 0
        let why = g.w.x.now.why
        lp_facts_of(m, g, r)
        g.w.x.now.scalar = true
        if !ws_plan(m, g, r) {
            g.w.x.now.scalar = false
            g.w.x.now.why = why
            return false
        }
    }
    g.w.x.now.pass = 0
    let pre = g.w.t.pre.d[r]
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[m.blk.last[g.w.t.latch.d[r]]]
    if !lp_trip(m, g, r) { return ve_no(g, NO_COUNT()) }
    if !g.w.v.exact { g.w.x.now.keep = true }
    let rounds = g.w.x.now.rounds
    if g.w.v.most < rounds { return ve_no(g, NO_ROUNDS()) }
    if !g.w.x.now.scalar { vp_limit(m, g) }
    g.w.x.blocks.n = 0
    g.w.x.fix.n = 0
    g.w.x.now.front = pre
    g.w.x.now.trip = g.w.v.trip
    g.w.x.now.total = if g.w.x.now.keep { lp_addi(m, g, g.w.v.trip, 0 - 1) } else { g.w.v.trip }
    mut ok = vec_limits(m, g, r)
    ok = lp_both(m, g, ok, lp_cmp(m, g, C_UGE(), g.w.x.now.total, lp_int(m, g, T_I64(), rounds)))
    if g.w.x.ranges.fits.n > 0 { ok = lp_both(m, g, ok, vec_fit(m, g)) }
    ok = vc_float_fits(m, g, r, ok)
    ok = vec_thin(m, g, r, ok)
    mut i = 0
    while i < g.w.x.near.n {
        ok = lp_both(m, g, ok, vec_apart(m, g, g.w.x.near.d[i], g.w.x.near.d[i + 1]))
        i += 2
    }
    if lp_const_is(m, ok, 0) { return ve_no(g, NO_ORDER()) }
    g.w.x.now.front = vc_block(m, g)
    vc_rest(m, g)
    if vec_kernel(m, g) {
        vec_finish(m, g, r)
        vec_connect(m, g, r, ok)
        lp_did(g, LD_VECTOR())
        return true
    }
    let copies = if g.w.x.now.scalar { WS_TURN() } else { vec_try(m, g, r) }
    if copies == 0 { return ve_no(g, NO_GAIN()) }
    g.w.x.now.wide = copies
    vc_rest(m, g)
    vc_begin(m, g)
    vc_stand(m, g, g.w.x.now.front)
    if (g.w.x.now.sticky && !ve_flagged(m)) || (vp_any(g) && !g.w.x.now.scalar) { lp_put(m, g, ins_free(m, O_QCCLR(), T_NONE(), 0 - 1, 0 - 1, 0 - 1, 0, 0)) }
    if g.w.x.now.last == LV_AHEAD() { vc_ahead(m, g) }
    let parts = g.w.x.now.limit < g.w.v.most
    if vc_may_repeat(m, g, copies) {
        vc_turns(m, g, copies)
    } else if copies > 1 {
        vc_stage_if(m, g, lp_cmp(m, g, C_UGE(), g.w.x.now.total, lp_int(m, g, T_I64(), rounds * copies)), copies, parts)
        if g.w.x.now.why != 0 { return false }
        if !vl_any(g) && !g.w.x.now.scalar {
            let left = lp_sub(m, g, g.w.x.now.total, g.w.x.now.done)
            vc_stage_if(m, g, lp_cmp(m, g, C_UGE(), left, lp_int(m, g, T_I64(), rounds)), 1, false)
        }
    } else {
        vc_stage(m, g, 1, parts)
    }
    if g.w.x.now.why == 0 && g.w.x.now.last != LV_LOOP() && g.w.x.now.done != g.w.x.now.total { vc_tail(m, g) }
    if g.w.x.now.why != 0 { return false }
    vec_finish(m, g, r)
    vec_connect(m, g, r, ok)
    lp_did(g, LD_VECTOR())
    return true
}

// What became of the loop, for messages to the author of the program
fn vec_note(mut g: Cfg, f: int, at: int, done: bool) {
    ints_push(g.w.x.notes, f)
    ints_push(g.w.x.notes, at)
    ints_push(g.w.x.notes, g.w.x.now.why)
    ints_push(g.w.x.notes, if done { g.w.x.now.rounds } else { 0 })
    ints_push(g.w.x.notes, if done { g.w.x.now.wide } else { 0 })
    ints_push(g.w.x.notes, b2i(done && ve_leaves(g)))
}

// Nobody asks for the statements about memory any more, and the back ends do not know them
fn vec_forget(mut m: Ir, g: Cfg) -> bool {
    mut any = false
    mut i = 0
    while i < g.order.n {
        mut v = m.blk.first[g.order.d[i]]
        while v >= 0 {
            let next = m.ins.nx[v]
            if m.ins.op[v] == O_EXTENT() {
                ins_remove(m, v)
                any = true
            }
            v = next
        }
        i += 1
    }
    return any
}

// Where the loop stands in the text: the jump back knows it, otherwise the first instruction of the loop that knows a place
fn vec_spot(m: Ir, g: Cfg, r: int) -> int {
    let own = m.ins.pos[m.blk.last[g.w.t.latch.d[r]]]
    if own != 0 { return own }
    for i in irange(0, g.w.t.count.d[r]) {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 { if m.ins.pos[v] != 0 { return m.ins.pos[v] } ; v = m.ins.nx[v] }
    }
    return 0
}

fn vec_opt(mut m: Ir, mut g: Cfg, f: int) -> bool {
    cfg_build(g, m, f)
    if !lp_any(g) { return vec_forget(m, g) }
    lp_doubt(m, g)
    lp_table(g, m)
    lp_canon(m, g, f)
    g.w.grown = 0
    mut any = hc_loops(m, g, f)
    mut r = g.w.t.n - 1
    while r >= 0 {
        let head = g.w.t.head.d[r]
        g.w.x.now.why = 0
        mut done = false
        // This begins anew after every loop that was changed, so nothing may be done here for the others
        if lp_is_inner(g.w.t, r) && (m.blk.facts[head] & LF_DONE()) == 0 {
            lp_facts_of(m, g, r)
            lp_hoist(m, g, r)
            lp_facts_of(m, g, r)
            let at = vec_spot(m, g, r)
            done = vec_loop(m, g, r)
            vec_note(g, f, at, done)
            if !done {
                lp_facts_of(m, g, r)
                done = un_loop(m, g, r)
                if !done && m.ops.flags[O_NO_RECORDS()] == 0 { done = un_probes(m, g, r) }
            }
        }
        // A new table numbers the loops anew: start again, what is done is marked
        if done {
            any = true
            lp_tidy(m, g, f)
            lp_canon(m, g, f)
            r = g.w.t.n
        }
        r -= 1
    }
    // What the copies left behind does not count as a use of a counter
    lp_sweep(m, g, f)
    if fm_forms(m, g, f) { any = true }
    if vec_forget(m, g) { any = true }
    lp_sweep(m, g, f)
    lp_tidy(m, g, f)
    lp_canon(m, g, f)
    if tw_loops(m, g, f) {
        any = true
        lp_sweep(m, g, f)
        lp_tidy(m, g, f)
        lp_canon(m, g, f)
    }
    return any
}
