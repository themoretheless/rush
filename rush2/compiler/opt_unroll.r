// Loops that stay scalar: several rounds in one turn, so that counting, testing and jumping are shared, and
// a version without the checks of indices for the rounds in which they are known to hold. The loop itself
// stays behind it for the rounds that are left and for the one in which a check fails.
//
//     pre:   how many rounds can be done this way; none = straight to the loop itself
//     turn:  indices from tables for all rounds and one test for all of them; one fails = on to the loop itself
//            copies of a round one behind the other, one test of the counter for all of them
//     end:   finished, or on to the loop itself
//
// docs/ir.md, compiler/loops.r

// ---- the time of a round -------------------------------------------------------------------------
// Cycles until the result of an operation can be used, research/w-speed.md
fn un_latency(op: int) -> int {
    if op == O_LOAD() { return 4 }
    if op == O_MUL() || op == O_SMULT() || op == O_UMULT() || op == O_SMULH() || op == O_UMULH() { return 3 }
    if op >= O_SDIV() && op <= O_UREM() { return 8 }
    if op == O_FADD() || op == O_FSUB() { return 2 }
    if op == O_FDIV() { return 10 }
    if op == O_FSQRT() { return 13 }
    if op >= O_FMUL() && op <= O_BITS() { return 3 }
    if op >= O_VSPLAT() && op <= O_VSQXTUN() || op >= O_VSMULL() && op <= O_VUADALP() || op == O_VMULW() { return 2 }
    if op == O_CONST() || op == O_SEXT() || op == O_ZEXT() || op == O_TRUNC() { return 0 }
    return 1
}

// Cycles from header phi p to its value for the next round
fn un_chain(m: Ir, mut g: Cfg, r: int, p: int) -> int {
    lp_copies(g, m)
    lp_is(g, p, 0)
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            mut far = 0 - 1
            let n = n_uses(m, v)
            mut j = 0
            while j < n && v != p {
                let u = use_at(m, v, j)
                if lp_known(g, u) { far = max2(far, lp_got(g, u)) }
                j += 1
            }
            if far >= 0 { lp_is(g, v, far + un_latency(m.ins.op[v])) }
            v = m.ins.nx[v]
        }
        i += 1
    }
    let next = lp_phi_of(m, p, g.w.t.latch.d[r])
    if lp_known(g, next) { return lp_got(g, next) }
    return 0
}

// ---- sums that may be added in another order -----------------------------------------------------
// Rows in g.w.x.red: phi, operation, how it is done, addends of a round and the operations that add them.
//
// A checked sum may be added in another order only when no order leaves its type: a turn begins with a sum
// between -2^62 and 2^62, and its addends are small. When their type does not say that, they are watched and
// a turn with a large one is left to the loop itself, which adds in the order of the program.
fn UR_ROW() -> int { return 12 }
fn UR_PHI() -> int { return 0 }
fn UR_OP() -> int { return 1 }
fn UR_COUNT() -> int { return 2 }
fn UR_MODE() -> int { return 3 }
fn UR_LIST() -> int { return 4 }
fn UR_ADDS() -> int { return 8 }
fn UR_MOST() -> int { return 4 }

fn US_FREE() -> int { return 0 }        // wrapping is right
fn US_SMALL() -> int { return 1 }       // checked, every addend is small
fn US_WATCH() -> int { return 2 }       // checked, the addends have to be looked at
fn US_SEEN() -> int { return 3 }        // wrapping is right, and the values in between are used: a running sum
fn US_SCALE() -> int { return 5 }       // h = h*k + x, wrapping, k in UR_LIST + 1
fn US_AHEAD() -> int { return 4 }       // a running sum that is checked: the addends of a turn are looked at before anything is stored

// Addends are small between -UN_SMALL and UN_SMALL: 32 of them stay far below 2^62
fn UN_SMALL() -> int { return 1 << 55 }

fn un_is_free(op: int) -> bool {
    return op == O_ADD() || op == O_AND() || op == O_OR() || op == O_XOR() || (op >= O_SMIN() && op <= O_UMAX())
}

// Is the only use of phi p an operation without order whose result is the value of the next round? Nothing
// else may see the values in between. `alone` = the loop writes nothing and is left behind its last test only
fn un_is_carry(m: Ir, v: int) -> bool {
    if m.ins.op[v] != O_ZEXT() { return false }
    let c = m.ins.a[v]
    if m.ins.op[c] != O_ICMP() || (m.ins.k[c] & 255) != C_ULT() { return false }
    let sum = m.ins.a[c]
    return m.ins.op[sum] == O_ADD() && (m.ins.b[c] == m.ins.a[sum] || m.ins.b[c] == m.ins.b[sum])
}

// One term per round, no observer of the intermediate states. Only
// ordinary word arithmetic distributes through a wrapping product.
fn un_scaled(m: Ir, g: Cfg, p: int, v: int) -> int {
    if g.w.x.uses.d[p] != 1 { return 0 - 1 }
    for i in irange(0, 2) {
        let a = if i == 0 { m.ins.a[v] } else { m.ins.b[v] }
        if is_opc(m, a, O_MUL()) && m.ins.a[a] == p && g.w.x.uses.d[a] == 1 { return a }
    }
    return 0 - 1
}

fn un_sum(m: Ir, mut g: Cfg, r: int, p: int, alone: bool) -> bool {
    if m.ins.ty[p] > T_I64() { return false }
    let latch = g.w.t.latch.d[r]
    mut v = lp_phi_of(m, p, latch)
    let op = m.ins.op[v]
    if (!un_is_free(op) && op != O_SADDT()) || !lp_varies(g, m, r, v) { return false }
    // Whether a checked sum is far from the ends of its type is only asked in 64 bits
    if op == O_SADDT() && m.ins.ty[p] != T_I64() { return false }
    let row = g.w.x.red.n
    ints_push(g.w.x.red, p)
    ints_push(g.w.x.red, if op == O_SADDT() { O_ADD() } else { op })
    ints_push(g.w.x.red, 0)
    ints_push(g.w.x.red, US_FREE())
    mut n = 0
    while n < 2 * UR_MOST() {
        ints_push(g.w.x.red, 0 - 1)
        n += 1
    }
    n = 0
    // From the last operation to the phi; the phi of the next round and the exits use the last one
    while n < UR_MOST() {
        if m.ins.op[v] != op || !lp_varies(g, m, r, v) { break }
        if !dominates(g, m.ins.blk[v], latch) || (n > 0 && g.w.x.uses.d[v] != 1) || (n == 0 && g.w.x.uses.d[v] != 1 + un_far_uses(m, g, r, v)) { break }
        let a = m.ins.a[v]
        let b = m.ins.b[v]
        if n == 0 && op == O_ADD() {
            let prod = un_scaled(m, g, p, v)
            if prod >= 0 {
                g.w.x.red.d[row + UR_COUNT()] = 1
                g.w.x.red.d[row + UR_MODE()] = US_SCALE()
                g.w.x.red.d[row + UR_LIST()] = if prod == a { b } else { a }
                g.w.x.red.d[row + UR_LIST() + 1] = right_num(m, prod)
                g.w.x.red.d[row + UR_ADDS()] = v
                return true
            }
        }
        let on = if a == p || b == p { p } else if m.ins.op[a] == op && un_leads(m, g, r, a, p, op) { a } else { b }
        g.w.x.red.d[row + UR_LIST() + n] = if on == a { b } else { a }
        // The upper half of a total of 128 bits: the carry goes into it with one instruction as long as nothing stands between them
        if un_is_carry(m, if on == a { b } else { a }) { break }
        g.w.x.red.d[row + UR_ADDS() + n] = v
        n += 1
        if on == p {
            if a == b || g.w.x.uses.d[p] != 1 { break }
            g.w.x.red.d[row + UR_COUNT()] = n
            if op == O_SADDT() { g.w.x.red.d[row + UR_MODE()] = un_mode(m, g, row) }
            if g.w.x.red.d[row + UR_MODE()] == US_WATCH() && !alone { break }
            return true
        }
        v = on
    }
    g.w.x.red.n = row
    return false
}

// A running sum: phi p becomes p + x, and others look at it in every round. In a turn each round adds the sum of the
// addends so far to the phi of the turn, so the turns wait for each other once and not in every round.
// Not on x86-64 for operations of one cycle: a round has no less than one store, and the sums of a turn cost more than the wait
fn un_running(m: Ir, mut g: Cfg, r: int, p: int) -> bool {
    if m.ins.ty[p] > T_I64() { return false }
    let latch = g.w.t.latch.d[r]
    let v = lp_phi_of(m, p, latch)
    let op = m.ins.op[v]
    let checked = op == O_SADDT() && m.ins.ty[p] == T_I64()
    if m.ops.flags[O_NO_RECORDS()] != 0 && un_latency(op) == 1 { return false }
    if (!un_is_free(op) && !checked) || !lp_varies(g, m, r, v) || !dominates(g, m.ins.blk[v], latch) { return false }
    let x = if m.ins.a[v] == p { m.ins.b[v] } else { m.ins.a[v] }
    if x == p || (m.ins.a[v] != p && m.ins.b[v] != p) { return false }
    // What is added must not wait for the sum itself
    un_chain(m, g, r, p)
    if lp_known(g, x) { return false }
    ints_push(g.w.x.red, p)
    ints_push(g.w.x.red, op)
    ints_push(g.w.x.red, 1)
    ints_push(g.w.x.red, if checked { US_AHEAD() } else { US_SEEN() })
    mut n = 0
    while n < 2 * UR_MOST() {
        ints_push(g.w.x.red, if n == 0 { x } else if n == UR_MOST() { v } else { 0 - 1 })
        n += 1
    }
    return true
}

fn un_mode(m: Ir, mut g: Cfg, row: int) -> int {
    mut i = 0
    while i < g.w.x.red.d[row + UR_COUNT()] {
        let x = g.w.x.red.d[row + UR_LIST() + i]
        lp_range(m, g, x, 0)
        if !lp_within(g, x, 0 - UN_SMALL(), UN_SMALL()) { return US_WATCH() }
        i += 1
    }
    return US_SMALL()
}

fn un_leads(m: Ir, g: Cfg, r: int, v: int, p: int, op: int) -> bool {
    mut x = v
    mut n = 0
    while n < UR_MOST() && lp_varies(g, m, r, x) && m.ins.op[x] == op {
        if m.ins.a[x] == p || m.ins.b[x] == p { return true }
        x = if m.ins.op[m.ins.a[x]] == op { m.ins.a[x] } else { m.ins.b[x] }
        n += 1
    }
    return false
}

// Uses of v by the phis behind the last test of the loop
fn un_far_uses(m: Ir, g: Cfg, r: int, v: int) -> int {
    let latch = g.w.t.latch.d[r]
    mut n = 0
    mut p = m.blk.first[ve_exit(m, g, r)]
    while lp_is_phi(m, p) {
        if lp_phi_of(m, p, latch) == v { n += 1 }
        p = m.ins.nx[p]
    }
    return n
}

// ---- is it worth it ------------------------------------------------------------------------------
// What un_measure counts, places in g.w.p
fn UM_INTS() -> int { return 0 }
fn UM_FLOATS() -> int { return 1 }
fn UM_LOADS() -> int { return 2 }
fn UM_STORES() -> int { return 3 }
fn UM_CHAIN() -> int { return 4 }       // cycles that one round has to wait for the one before
fn UM_SHARED() -> int { return 5 }      // instructions that several rounds in a turn share
fn UM_SUMS() -> int { return 6 }        // cycles that sums make a round wait as long as they keep their order
fn UM_WATCH() -> int { return 7 }       // instructions that a round gets when sums lose their order
fn UM_TESTS() -> int { return 8 }       // instructions that a turn gets then
fn UM_CHECKS() -> int { return 9 }      // checks with a jump of their own
fn UM_PAIRS() -> int { return 10 }      // loads for checks of a whole turn that stand next to those of the next round
fn UM_AHEAD() -> int { return 11 }      // running sums that are checked for a whole turn
fn UM_SCALE() -> int { return 13 }      // cycles for one scaled sum per turn
fn UM_ASK() -> int { return 12 }        // a store that may meet a load of a turn is asked about in front of the loop (un_apart)

fn un_is_beside(m: Ir, v: int, w: int) -> bool {
    let k = m.ins.k[v] & 15
    if (k != M_I64() && k != M_F64()) || (m.ins.k[w] & 255) != (m.ins.k[v] & 255) || m.ins.a[v] != m.ins.a[w] || m.ins.b[v] != m.ins.b[w] { return false }
    let far = m.ins.x[w] - m.ins.x[v]
    return far == 8 || far == 0 - 8
}

// False when something in the loop takes so long that the rest does not matter
fn un_measure(m: Ir, mut g: Cfg, r: int) -> bool {
    ints_fill(g.w.p, 14, 0)
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        mut v = m.blk.first[b]
        // A load that waits for its neighbour: one instruction reads both
        mut lone = 0 - 1
        while v >= 0 {
            let op = m.ins.op[v]
            let flags = op_flags(m, v)
            if op == O_LOAD() {
                if lone >= 0 && un_is_beside(m, lone, v) { lone = 0 - 1 }
                else {
                    g.w.p.d[UM_LOADS()] += 1
                    lone = v
                }
            }
            else if op == O_STORE() { g.w.p.d[UM_STORES()] += 1 }
            else if lp_is_call(op) || (lp_effect(m, v) & (EF_WRITES() + EF_BARRIER())) != 0 || op == O_SWITCH() || op == O_TRAP() || op == O_UNREACH() { return false }
            else if op == O_CHKIDX() || op == O_CHK() { g.w.p.d[UM_CHECKS()] += 1 }
            else if op == O_FDIV() || op == O_FSQRT() || (op >= O_SDIV() && op <= O_UREM()) { return false }
            else if (op >= O_FADD() && op <= O_BITS()) || op == O_FCMP() || (flags & OF_VEC()) != 0 { g.w.p.d[UM_FLOATS()] += 1 }
            else if op == O_BR() || op == O_CONST() || op == O_EXTENT() || op == O_JMP() || (op >= O_SEXT() && op <= O_TRUNC()) {}
            else if op == O_PHI() { if b != g.w.t.head.d[r] { g.w.p.d[UM_INTS()] += 1 } }
            else if lp_is_checked(op) || (op >= O_SMIN() && op <= O_UMAX()) { g.w.p.d[UM_INTS()] += 2 }
            else { g.w.p.d[UM_INTS()] += 1 }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return true
}

// Phis of the header: counters and sums without order cost nothing in a longer turn, the others make a round wait
fn un_phis(m: Ir, mut g: Cfg, r: int) {
    let alone = (lp_effects(m, g, r) & (EF_STORE() + EF_WRITES() + EF_BARRIER())) == 0 && lp_one_exit(g, m, r)
    g.w.x.red.n = 0
    g.w.p.d[UM_SHARED()] = 1
    mut p = m.blk.first[g.w.t.head.d[r]]
    while lp_is_phi(m, p) {
        let row = g.w.x.red.n
        if lp_iv(m, g, r, p) != 0 {
            if lp_varies(g, m, r, lp_phi_of(m, p, g.w.t.latch.d[r])) { g.w.p.d[UM_SHARED()] += 1 }
        } else if un_sum(m, g, r, p, alone) {
            let n = g.w.x.red.d[row + UR_COUNT()]
            let mode = g.w.x.red.d[row + UR_MODE()]
            g.w.p.d[UM_SUMS()] = max2(g.w.p.d[UM_SUMS()], n)
            // The jump of a checked addition goes; watching takes an instruction for every addend
            if mode == US_SCALE() { g.w.p.d[UM_SCALE()] = un_latency(O_MUL()) + 1 }
            else if mode != US_FREE() { g.w.p.d[UM_TESTS()] += 2 }
            if mode == US_SMALL() { g.w.p.d[UM_WATCH()] -= n }
            if mode == US_WATCH() { g.w.p.d[UM_TESTS()] += 3 }
        } else if un_running(m, g, r, p) {
            // un_ahead decides about a checked one
            if g.w.x.red.d[row + UR_MODE()] == US_SEEN() {
                g.w.p.d[UM_SUMS()] = max2(g.w.p.d[UM_SUMS()], 1)
                g.w.p.d[UM_WATCH()] += 1
            }
        } else {
            g.w.p.d[UM_CHAIN()] = max2(g.w.p.d[UM_CHAIN()], un_chain(m, g, r, p))
        }
        p = m.ins.nx[p]
    }
    // Measured on x86-64: a byte took 1.43 cycles in a round of its own, 0.98 in a turn of two, 0.88 in one of four, 0.87 in one of eight
    if m.ops.flags[O_NO_RECORDS()] != 0 && un_counts(m, g, r) { g.w.p.d[UM_CHAIN()] = max2(g.w.p.d[UM_CHAIN()], 1) }
}

// Does the loop count in places that come from memory, as h[a[i]] += 1? The next round may meet the same place
fn un_counts(m: Ir, mut g: Cfg, r: int) -> bool {
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if m.ins.op[v] == O_STORE() {
                let x = m.ins.c[v]
                if n_uses(m, x) == 2 && lp_varies(g, m, r, x) {
                    let u = m.ins.a[x]
                    mut at = m.ins.b[v]
                    if at < 0 { at = m.ins.a[v] }
                    while m.ins.op[at] >= O_SEXT() && m.ins.op[at] <= O_TRUNC() { at = m.ins.a[at] }
                    if m.ins.op[u] == O_LOAD() && m.ins.op[at] == O_LOAD() && m.ins.a[u] == m.ins.a[v] && m.ins.b[u] == m.ins.b[v] && m.ins.x[u] == m.ins.x[v] && lp_varies(g, m, r, at) { return true }
                }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return false
}

// Time of one round in units of 1/420 cycle when a turn has n rounds; `saved` checks are gone
fn un_time(m: Ir, g: Cfg, r: int, n: int, saved: int) -> int {
    let joined = un_is_joined(g, n)
    let early = if joined { g.w.x.bad.n - g.w.p.d[UM_AHEAD()] } else { 0 }
    let checks = g.w.p.d[UM_CHECKS()] - saved
    let shared = g.w.p.d[UM_SHARED()] + b2i(joined) + if n > 1 { g.w.p.d[UM_TESTS()] } else { 0 }
    let ints = g.w.p.d[UM_INTS()] + checks - g.w.p.d[UM_SHARED()] + if n > 1 { g.w.p.d[UM_WATCH()] } else { 0 }
    let all = ints + g.w.p.d[UM_FLOATS()] + g.w.p.d[UM_LOADS()] + g.w.p.d[UM_STORES()] + g.w.t.count.d[r] - 1 + checks - early
    let loads = g.w.p.d[UM_LOADS()] * 140 - if joined { g.w.p.d[UM_PAIRS()] * 70 } else { 0 }
    let work = max2(g.w.p.d[UM_FLOATS()] * 105, max2(loads, g.w.p.d[UM_STORES()] * 210))
    let chain = max2(g.w.p.d[UM_CHAIN()], if n > 1 { 0 } else { g.w.p.d[UM_SUMS()] })
    let scaled = g.w.p.d[UM_SCALE()] * 420 / n
    // On x86-64 the jump back delays the chain a little: a round of one cycle took 1.15 to 1.25 alone, 1.03 to 1.05 in a turn of two, 1.0 in one of four
    let back = if m.ops.flags[O_NO_RECORDS()] != 0 { 100 / n } else { 0 }
    // One jump that is taken per turn, every other branch inside a round, and the jumps of checks that never happen
    let jumps = (420 + (210 * (g.w.t.count.d[r] - 1) + 168 * (checks - early)) * n) / n
    return max2(max2(max2(work, ints * 60), max2(max2(chain * 420, scaled) + back, jumps)), (all * 42 * n + shared * 42) / n)
}

// Variables that hand their values on, as in (c, b, a) = (b, a, x): each of them costs a move in every round. In a turn of as many rounds
// as there are variables every value stays in its register until it is not needed any more.
// Rounds of a turn that leaves out such moves, 0 = there are too few of them. On ARM limit this to straight-line integer loops.
fn un_ring(m: Ir, g: Cfg, r: int, size: int) -> int {
    let arm = m.ops.flags[O_NO_RECORDS()] == 0
    if arm && (g.w.t.count.d[r] != 1 || g.w.p.d[UM_CHECKS()] != 0 || g.w.p.d[UM_FLOATS()] != 0) { return 0 }
    mut n = 0
    mut p = m.blk.first[g.w.t.head.d[r]]
    while lp_is_phi(m, p) {
        let next = lp_phi_of(m, p, g.w.t.latch.d[r])
        if next != p && m.ins.op[next] == O_PHI() && m.ins.blk[next] == g.w.t.head.d[r] { n += 1 }
        p = m.ins.nx[p]
    }
    if n < 4 { return 0 }
    let rounds = if n > 4 { 8 } else { 4 }
    return if size * rounds <= UN_RING() { rounds } else { 0 }
}

fn UN_RING() -> int { return 480 }      // most instructions of such a turn

// A chain of wrapping affine updates with an observed state at every
// step. After unrolling, sm_add can express all states in a group from
// its first input. The copies still perform every store in order.
fn un_affine(m: Ir, g: Cfg, r: int) -> bool {
    if m.ops.flags[O_NO_RECORDS()] != 0 || g.w.t.count.d[r] != 1 || g.w.x.red.n != 0 { return false }
    if g.w.p.d[UM_STORES()] != 1 || g.w.p.d[UM_LOADS()] != 0 || g.w.p.d[UM_CHECKS()] != 0 || g.w.p.d[UM_FLOATS()] != 0 { return false }
    let h = g.w.t.head.d[r]
    mut p = m.blk.first[h]
    while lp_is_phi(m, p) {
        let v = lp_phi_of(m, p, h)
        if is_opc(m, v, O_ADD()) && un_scaled(m, g, p, v) >= 0 { return true }
        p = m.ins.nx[p]
    }
    return false
}

// Rounds in a turn, 0 = the loop stays as it is
fn un_copies(m: Ir, mut g: Cfg, r: int) -> int {
    let size = lp_size(g, m, r)
    if size <= 14 && un_affine(m, g, r) { return 8 }
    let ring = un_ring(m, g, r, size)
    if ring > 0 && g.w.p.d[UM_AHEAD()] == 0 { return ring }
    let now = un_time(m, g, r, 1, 0)
    mut best = 1
    mut least = un_time(m, g, r, 1, g.w.x.lim.n)
    mut n = 2
    while n <= 8 && size * n <= 64 && (g.w.p.d[UM_AHEAD()] == 0 || un_is_joined(g, n)) {
        let t = un_time(m, g, r, n, g.w.x.lim.n)
        if t * 20 <= least * 19 {
            best = n
            least = t
        }
        n = n * 2
    }
    if least * 12 > now * 11 { return 0 }
    return best
}

// Index counter * k + e that could leave the numbers in a loop of any length: with at most UN_ROUNDS rounds it cannot, because
// the counter starts and moves by small constants, and k and e are small. vec_limits asks for the number of rounds
fn UN_ROUNDS() -> int { return 1 << 40 }

fn un_short(m: Ir, mut g: Cfg, r: int, v: int) -> bool {
    if lp_varies(g, m, r, m.ins.b[v]) || m.ins.ty[m.ins.a[v]] != T_I64() { return false }
    let row = lp_row(m, g, m.ins.a[v], false, 0)
    if row < 0 { return false }
    if g.w.v.rows.d[row + 1] != 1 || !un_is_little(g.w.v.rows.d[row]) || !un_is_little(g.w.v.rows.d[row + 2]) { return false }
    let u = g.w.v.rows.d[row + 3]
    if !lp_varies(g, m, r, u) { return false }
    if lp_iv(m, g, r, u) != 1 || !un_is_little(g.w.v.step) || g.w.v.step == 0 || g.w.v.rows.d[row + 2] == 0 { return false }
    let start = lp_phi_of(m, u, g.w.t.pre.d[r])
    return is_constant(m, start) && un_is_little(m.ins.x[start])
}

fn un_is_little(x: int) -> bool { return x > 0 - 1024 && x < 1024 }

// ---- checks that hold up to some round -----------------------------------------------------------
fn un_checks(m: Ir, mut g: Cfg, r: int) {
    g.w.x.lim.n = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if m.ins.op[v] == O_CHKIDX() { if ve_limited(m, g, r, v) || un_short(m, g, r, v) { ints_push(g.w.x.lim, v) } }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// ---- checks for a whole turn ---------------------------------------------------------------------
// An index that comes from a table can be read for all rounds of a turn before anything else is done. Then one test
// decides for all of them, and the loop itself does the turn in which one fails: g.w.x.bad holds these checks,
// g.w.x.list what their operands need, operands first. A running sum that is checked stands there as well: its addends are
// looked at before the turn, so nothing has been stored when the loop itself has to do it.
fn un_ahead(m: Ir, mut g: Cfg, r: int) {
    g.w.x.bad.n = 0
    g.w.x.list.n = 0
    let latch = g.w.t.latch.d[r]
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        mut v = if dominates(g, b, latch) { m.blk.first[b] } else { 0 - 1 }
        while v >= 0 {
            if (m.ins.op[v] == O_CHKIDX() || m.ins.op[v] == O_CHK()) && !lp_has(g.w.x.lim, v) {
                let n = g.w.x.list.n
                mut known = un_knows(m, g, r, m.ins.a[v], 0)
                if known && m.ins.op[v] == O_CHKIDX() { known = un_knows(m, g, r, m.ins.b[v], 0) }
                if known { ints_push(g.w.x.bad, v) } else { g.w.x.list.n = n }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    g.w.x.near.n = 0
    g.w.p.d[UM_ASK()] = 1
    i = 0
    while i < g.w.x.red.n {
        if g.w.x.red.d[i + UR_MODE()] != US_AHEAD() {
            i += UR_ROW()
            continue
        }
        let n = g.w.x.list.n
        let asked = g.w.x.near.n
        if un_knows(m, g, r, g.w.x.red.d[i + UR_LIST()], 0) {
            ints_push(g.w.x.bad, g.w.x.red.d[i + UR_ADDS()])
            g.w.p.d[UM_AHEAD()] += 1
            g.w.p.d[UM_SUMS()] = max2(g.w.p.d[UM_SUMS()], 1)
            g.w.p.d[UM_WATCH()] += 1
            g.w.p.d[UM_TESTS()] += 5
            i += UR_ROW()
        } else {
            // It keeps its order
            g.w.x.near.n = asked
            g.w.x.list.n = n
            g.w.p.d[UM_CHAIN()] = max2(g.w.p.d[UM_CHAIN()], un_chain(m, g, r, g.w.x.red.d[i + UR_PHI()]))
            mut j = i + UR_ROW()
            while j < g.w.x.red.n {
                g.w.x.red.d[j - UR_ROW()] = g.w.x.red.d[j]
                j += 1
            }
            g.w.x.red.n -= UR_ROW()
        }
    }
    i = 0
    while i < g.w.x.list.n {
        if un_is_paired(m, g, r, g.w.x.list.d[i]) { g.w.p.d[UM_PAIRS()] += 1 }
        i += 1
    }
}

// One instruction loads two words or numbers of 64 bits that follow each other
fn un_is_paired(m: Ir, mut g: Cfg, r: int, v: int) -> bool {
    if m.ins.op[v] != O_LOAD() { return false }
    let size = lp_mem_size(lp_mem_fmt(m, v))
    let row = lp_address(m, g, v)
    if size < 4 || row < 0 { return false }
    if lp_row_step(m, g, r, row) == 0 { return false }
    return g.w.v.step == size || g.w.v.step == 0 - size
}

// Can v be computed for every round of a turn in front of the first one?
fn un_knows(m: Ir, mut g: Cfg, r: int, v: int, deep: int) -> bool {
    if !lp_varies(g, m, r, v) || lp_has(g.w.x.list, v) { return true }
    if deep > 10 || g.w.x.list.n >= 16 { return false }
    if m.ins.op[v] == O_PHI() {
        if m.ins.blk[v] != g.w.t.head.d[r] { return false }
        // Its value for the next round follows from itself
        ints_push(g.w.x.list, v)
        return un_knows(m, g, r, lp_phi_of(m, v, g.w.t.latch.d[r]), deep + 1)
    }
    if m.ins.op[v] == O_LOAD() {
        if !un_may_read(m, g, r, v) { return false }
    } else if (op_flags(m, v) & (OF_KEEP() + OF_READ() + OF_WRITE() + OF_TRAP())) != 0 {
        return false
    }
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        if !un_knows(m, g, r, use_at(m, v, i), deep + 1) { return false }
        i += 1
    }
    // The way through a phi may have come back to v and left it here, with its operands in front of it
    if !lp_has(g.w.x.list, v) { ints_push(g.w.x.list, v) }
    return true
}

// Is the place of load v valid in every round that the turns do, and does the loop leave it alone?
fn un_may_read(m: Ir, mut g: Cfg, r: int, v: int) -> bool {
    if (m.ins.k[v] & MF_NT()) == 0 && !lp_valid(m, g, r, v) && !ve_checked(m, g, v) {
        if g.w.p.d[UM_ASK()] == 0 || !un_every(m, g, r, v) { return false }
    }
    if (m.ins.k[v] & MF_RO()) != 0 { return true }
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut s = m.blk.first[lp_block(g.w.t, r, i)]
        while s >= 0 {
            if m.ins.op[s] == O_STORE() {
                if lp_may_meet(m, g, s, v) {
                    if g.w.p.d[UM_ASK()] == 0 || g.w.x.near.n >= 8 || un_far(m, g, r, s, v) < 0 { return false }
                    ints_push(g.w.x.near, s)
                    ints_push(g.w.x.near, v)
                }
            }
            s = m.ins.nx[s]
        }
        i += 1
    }
    return true
}

// Is v done in every round that the counter allows, unless a checked sum leaves its type before? A whole turn is tested for that
fn un_every(m: Ir, g: Cfg, r: int, v: int) -> bool {
    if !dominates(g, m.ins.blk[v], g.w.t.latch.d[r]) || !lp_one_exit(g, m, r) { return false }
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut s = m.blk.first[lp_block(g.w.t, r, i)]
        while s >= 0 {
            let op = m.ins.op[s]
            if (op == O_CHK() || op == O_CHKIDX()) && !lp_has(g.w.x.lim, s) || op == O_TRAP() || op == O_UNREACH() { return false }
            s = m.ins.nx[s]
        }
        i += 1
    }
    return true
}

// Store s and load v go through memory side by side, a word per round: how far the store is ahead, a row that does not change; -1 = they do not
fn un_far(m: Ir, mut g: Cfg, r: int, s: int, v: int) -> int {
    let size = lp_mem_size(lp_mem_fmt(m, v))
    if lp_mem_size(lp_mem_fmt(m, s)) != size { return 0 - 1 }
    let to = lp_address(m, g, s)
    let from = lp_address(m, g, v)
    if to < 0 || from < 0 { return 0 - 1 }
    if lp_row_step(m, g, r, from) == 0 { return 0 - 1 }
    if g.w.v.step != size { return 0 - 1 }
    let far = lp_row_mix(g, to, 1, from, 0 - 1)
    if far < 0 { return 0 - 1 }
    mut i = 0
    while i < g.w.v.rows.d[far + 1] {
        if lp_varies(g, m, r, g.w.v.rows.d[far + 3 + 2 * i]) { return 0 - 1 }
        i += 1
    }
    return far
}

// Condition: no store of a turn of `copies` rounds changes what a later round of it loads. So the store is not ahead of the load, or by a turn
fn un_apart(mut m: Ir, mut g: Cfg, r: int, copies: int) -> int {
    mut ok = 0 - 1
    mut i = 0
    while i < g.w.x.near.n {
        let far = lp_make(m, g, un_far(m, g, r, g.w.x.near.d[i], g.w.x.near.d[i + 1]))
        let turn = copies * lp_mem_size(lp_mem_fmt(m, g.w.x.near.d[i]))
        ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULE(), lp_int(m, g, T_I64(), turn - 1), lp_addi(m, g, far, 0 - 1)))
        i += 2
    }
    return ok
}

// Are the checks of g.w.x.bad made for a whole turn of n rounds? Their operands wait in registers until they are used
fn un_is_joined(g: Cfg, n: int) -> bool { return n > 1 && g.w.x.bad.n > 0 && n * g.w.x.bad.n <= 16 }

// Behind the phis of block `head` comes what the checks of all rounds need, then the test, then the rest of the block.
// Lists: g.w.x.late the values, g.w.x.near (check, operands) of each copy
fn un_test_all(mut m: Ir, mut g: Cfg, head: int, rest: int) {
    let body = blk_new(m)
    blk_place_after(m, body, head)
    mut seen = 0 - 1
    mut v = m.blk.first[head]
    while v >= 0 {
        let q = m.ins.nx[v]
        if !lp_is_phi(m, v) {
            ins_unlink(m, v)
            ins_link_last(m, v, body)
        }
        v = q
    }
    mut i = 0
    while i < n_succ(m, body) {
        lp_rename_pred(m, succ_at(m, body, i), head, body)
        i += 1
    }
    lp_jmp(m, head, body)
    i = 0
    while i < g.w.x.late.n {
        ins_unlink(m, g.w.x.late.d[i])
        ins_link_before(m, g.w.x.late.d[i], m.blk.last[head])
        i += 1
    }
    lp_at_end(g, m, head)
    mut ok = 0 - 1
    i = 0
    while i < g.w.x.near.n {
        let x = g.w.x.near.d[i + 1]
        m.pos = m.ins.pos[g.w.x.near.d[i]]
        if m.ins.op[g.w.x.near.d[i]] == O_SADDT() {
            seen = un_step(m, g, g.w.x.near.d[i], x, g.w.x.near.d[i + 2], seen)
            i += 3
            continue
        }
        let one = if m.ins.op[g.w.x.near.d[i]] == O_CHKIDX() { lp_cmp(m, g, C_ULT(), x, g.w.x.near.d[i + 2]) } else { lp_cmp(m, g, C_NE(), x, lp_int(m, g, T_I32(), 0)) }
        ok = lp_both(m, g, ok, one)
        i += 3
    }
    if seen >= 0 { ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULT(), seen, lp_int(m, g, T_I64(), 2 * UN_SMALL()))) }
    un_leave(m, g, head, ok, body, rest)
}

// Round of a running sum v that is checked for a whole turn: the addends so far are added to UN_SMALL, and as long as every
// step stays between 0 and 2 * UN_SMALL all of them are small (un_look). `now`, the sum of this round, is that step and the
// sum in front of the turn less UN_SMALL. The row keeps the last step and that difference behind the addend
fn un_step(mut m: Ir, mut g: Cfg, v: int, x: int, now: int, before: int) -> int {
    mut row = 0
    while g.w.x.red.d[row + UR_MODE()] != US_AHEAD() || g.w.x.red.d[row + UR_ADDS()] != v { row += UR_ROW() }
    let list = row + UR_LIST()
    if g.w.x.red.d[list + 1] < 0 {
        g.w.x.red.d[list + 1] = lp_int(m, g, T_I64(), UN_SMALL())
        g.w.x.red.d[list + 2] = lp_addi(m, g, g.w.b.d[un_place(g, row)], 0 - UN_SMALL())
    }
    let step = lp_add(m, g, g.w.x.red.d[list + 1], x)
    g.w.x.red.d[list + 1] = step
    m.ins.op[now] = O_ADD()
    m.ins.a[now] = g.w.x.red.d[list + 2]
    m.ins.b[now] = step
    m.ins.x[now] = 0
    if before < 0 { return step }
    return lp_bin(m, g, O_OR(), T_I64(), before, step)
}

// ---- the new loop --------------------------------------------------------------------------------
// The state between rounds, for every phi of the header in order: g.w.a the phi, g.w.s its value behind the last copy
// that was written, at first the one in front of the loop, g.w.b its phi in the first copy. g.w.h holds the addends of all
// copies: row of the sum, value
fn un_state(m: Ir, mut g: Cfg, r: int) {
    g.w.a.n = 0
    g.w.s.n = 0
    g.w.b.n = 0
    g.w.h.n = 0
    g.w.x.late.n = 0
    g.w.x.near.n = 0
    mut p = m.blk.first[g.w.t.head.d[r]]
    while lp_is_phi(m, p) {
        ints_push(g.w.a, p)
        ints_push(g.w.s, lp_phi_of(m, p, g.w.t.pre.d[r]))
        p = m.ins.nx[p]
    }
}

// Block `from` leads to block `to` and nowhere else
fn un_go(mut m: Ir, from: int, to: int) {
    if m.blk.last[from] >= 0 { ins_remove(m, m.blk.last[from]) }
    lp_jmp(m, from, to)
}

// A copy of one round without its last test, entered from block `from`. The first copy keeps the phis with
// the way back open, the others go on with the state of the copy before. Returns its last block
fn un_round(mut m: Ir, mut g: Cfg, r: int, from: int, first: bool, before: int) -> int {
    let h = g.w.t.head.d[r]
    let latch = g.w.t.latch.d[r]
    let pre = g.w.t.pre.d[r]
    let old = m.blk.n
    lp_clone(m, g, r)
    let head = lp_got_block(g, h)
    let end = lp_got_block(g, latch)
    mut b = old
    while b < m.blk.n {
        blk_unlink(m, b)
        blk_place_after(m, b, m.blk.pv[before])
        m.blk.facts[b] = 0
        b += 1
    }
    mut i = 0
    while i < g.w.x.lim.n {
        ins_remove(m, lp_got(g, g.w.x.lim.d[i]))
        i += 1
    }
    un_keep_ahead(m, g)
    lp_cut_edge(m, ve_exit(m, g, r), end)
    lp_cut_edge(m, head, end)
    lp_rename_pred(m, head, pre, from)
    i = 0
    while i < g.w.a.n {
        let p = lp_got(g, g.w.a.d[i])
        if first { ints_push(g.w.b, p) } else { lp_phi_set(m, p, from, g.w.s.d[i]) }
        i += 1
    }
    i = 0
    while i < g.w.a.n {
        g.w.s.d[i] = lp_got(g, lp_phi_of(m, g.w.a.d[i], latch))
        i += 1
    }
    // Addends of this round
    i = 0
    while i < g.w.x.red.n {
        mut j = 0
        if g.w.x.red.d[i + UR_MODE()] == US_SEEN() {
            un_run_on(m, g, i, first)
            j = 1
        } else if g.w.x.red.d[i + UR_MODE()] == US_AHEAD() { j = 1 }        // un_step
        while j < g.w.x.red.d[i + UR_COUNT()] {
            ints_push(g.w.h, i)
            ints_push(g.w.h, lp_got(g, g.w.x.red.d[i + UR_LIST() + j]))
            if g.w.x.now.copies > 1 {
                // The sum of the turn takes its place, and nobody waits for its check
                let old = lp_got(g, g.w.x.red.d[i + UR_ADDS() + j])
                m.ins.op[old] = g.w.x.red.d[i + UR_OP()]
                m.ins.x[old] = 0
            }
            j += 1
        }
        i += UR_ROW()
    }
    un_go(m, from, head)
    return end
}

// The running sum of the copy just made: the phi of the turn and the addends of all rounds so far, which stand in
// the row behind the addend
fn un_run_on(mut m: Ir, mut g: Cfg, row: int, first: bool) {
    let x = lp_got(g, g.w.x.red.d[row + UR_LIST()])
    if first {
        g.w.x.red.d[row + UR_LIST() + 1] = x
        return
    }
    let v = lp_got(g, g.w.x.red.d[row + UR_ADDS()])
    let so_far = ins_free(m, m.ins.op[v], m.ins.ty[v], g.w.x.red.d[row + UR_LIST() + 1], x, 0 - 1, 0, 0)
    ins_link_before(m, so_far, v)
    // un_keep_ahead recorded the dependencies of a whole-turn check
    // before this partial result existed. If v moves in front of the
    // body, so_far must follow its inputs there and still precede v.
    un_before_use(g.w.x.late, so_far, v)
    m.ins.a[v] = g.w.b.d[un_place(g, row)]
    m.ins.b[v] = so_far
    g.w.x.red.d[row + UR_LIST() + 1] = so_far
}

fn un_before_use(mut order: Ints, operand: int, consumer: int) {
    mut i = order.n
    while i > 0 {
        i -= 1
        if order.d[i] == consumer {
            mut j = ints_push(order, consumer)
            while j > i { order.d[j] = order.d[j - 1] ; j -= 1 }
            order.d[i] = operand
            return
        }
    }
}

// The checks of the copy just made that are done for the whole turn leave it, with what they need
fn un_keep_ahead(mut m: Ir, mut g: Cfg) {
    mut i = 0
    while i < g.w.x.bad.n {
        let c = g.w.x.bad.d[i]
        ints_push(g.w.x.near, c)
        if m.ins.op[c] == O_SADDT() {
            let a = m.ins.a[c]
            ints_push(g.w.x.near, lp_got(g, if lp_is_phi(m, a) && m.ins.blk[a] == g.w.t.head.d[g.w.x.now.r] && lp_phi_of(m, a, g.w.t.latch.d[g.w.x.now.r]) == c { m.ins.b[c] } else { a }))
            ints_push(g.w.x.near, lp_got(g, c))
            i += 1
            continue
        }
        ints_push(g.w.x.near, lp_got(g, m.ins.a[c]))
        ints_push(g.w.x.near, if m.ins.op[c] == O_CHKIDX() { lp_got(g, m.ins.b[c]) } else { 0 - 1 })
        ins_remove(m, lp_got(g, c))
        i += 1
    }
    i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        if g.w.x.bad.n > 0 && !lp_is_phi(m, v) { ints_push(g.w.x.late, lp_got(g, v)) }
        i += 1
    }
}

// The addends of a turn become one: joined in pairs, so that the sum itself waits for one operation. The result has
// a bit above those of UN_SMALL when an addend that is watched is not small, -1 = nothing is watched
fn un_gather(mut m: Ir, mut g: Cfg) -> int {
    mut seen = 0 - 1
    mut row = 0
    while row < g.w.x.red.n {
        if g.w.x.red.d[row + UR_MODE()] == US_SEEN() || g.w.x.red.d[row + UR_MODE()] == US_AHEAD() {
            row += UR_ROW()
            continue
        }
        g.w.q.n = 0
        mut i = 0
        while i < g.w.h.n {
            if g.w.h.d[i] == row { ints_push(g.w.q, g.w.h.d[i + 1]) }
            i += 2
        }
        if g.w.x.red.d[row + UR_MODE()] == US_WATCH() { seen = un_look(m, g, seen) }
        un_join(m, g, row)
        row += UR_ROW()
    }
    return seen
}

// Adds the numbers of g.w.q one by one to UN_SMALL. As long as every step stays between 0 and 2 * UN_SMALL all of them
// are small, and one look at the bits of all steps tells it. Leaves their sum alone in g.w.q
fn un_look(mut m: Ir, mut g: Cfg, before: int) -> int {
    mut seen = before
    mut sum = lp_int(m, g, T_I64(), UN_SMALL())
    mut i = 0
    while i < g.w.q.n {
        sum = lp_add(m, g, sum, g.w.q.d[i])
        seen = if seen < 0 { sum } else { lp_bin(m, g, O_OR(), T_I64(), seen, sum) }
        i += 1
    }
    g.w.q.n = 0
    ints_push(g.w.q, lp_addi(m, g, sum, 0 - UN_SMALL()))
    return seen
}

// The numbers of g.w.q and the sum in front of the turn become the sum behind it
fn un_join(mut m: Ir, mut g: Cfg, row: int) {
    let op = g.w.x.red.d[row + UR_OP()]
    let ty = m.ins.ty[g.w.x.red.d[row + UR_PHI()]]
    // A scaled turn has one term per round and a power of two rounds.
    // Joining adjacent partial sums doubles the exponent at every level.
    let scaled = g.w.x.red.d[row + UR_MODE()] == US_SCALE()
    mut k = if scaled { g.w.x.red.d[row + UR_LIST() + 1] } else { 1 }
    mut n = g.w.q.n
    while n > 1 {
        mut i = 0
        while i < n / 2 {
            let left = g.w.q.d[2 * i]
            let x = lp_bin(m, g, op, ty, if scaled { lp_muli(m, g, left, k) } else { left }, g.w.q.d[2 * i + 1])
            g.w.q.d[i] = x
            i += 1
        }
        if (n & 1) != 0 { g.w.q.d[i] = g.w.q.d[n - 1] }
        n = (n + 1) / 2
        k = lp_wrap(ty, k * k)
    }
    let at = un_place(g, row)
    let start = g.w.b.d[at]
    let sum = lp_bin(m, g, op, ty, if scaled { lp_muli(m, g, start, k) } else { start }, g.w.q.d[0])
    g.w.s.d[at] = sum
}

// The place of a sum in the lists of the state
fn un_place(g: Cfg, row: int) -> int {
    mut i = 0
    while g.w.a.d[i] != g.w.x.red.d[row + UR_PHI()] { i += 1 }
    return i
}

// Condition: every checked sum of the state in `list` is far enough from the ends of its type for a turn, -1 = always
fn un_calm(mut m: Ir, mut g: Cfg, list: Ints) -> int {
    mut ok = 0 - 1
    mut row = 0
    while row < g.w.x.red.n {
        let mode = g.w.x.red.d[row + UR_MODE()]
        if mode == US_SMALL() || mode == US_WATCH() || mode == US_AHEAD() {
            let far = lp_addi(m, g, list.d[un_place(g, row)], 1 << 62)
            ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULT(), far, lp_int(m, g, T_I64(), LP_MIN())))
        }
        row += UR_ROW()
    }
    return ok
}

// Value of the counter that the last test of `rounds` rounds sees
fn un_last(mut m: Ir, mut g: Cfg, r: int, rounds: int) -> int {
    let row = lp_row(m, g, lp_latch_left(m, g, r), false, 0)
    lp_row_step(m, g, r, row)
    let step = g.w.v.step
    let first = lp_make(m, g, lp_row_first_of(m, g, r, row))
    return lp_add(m, g, first, lp_muli(m, g, lp_addi(m, g, rounds, 0 - 1), step))
}

// Leaves behind block `end` when a watched addend was not small: the loop itself does this turn again, from the
// state in front of it. Returns the block for the rest of the turn
fn un_unless(mut m: Ir, mut g: Cfg, end: int, rest: int, seen: int) -> int {
    let fine = lp_cmp(m, g, C_ULT(), seen, lp_int(m, g, T_I64(), 2 * UN_SMALL()))
    let on = lp_block_before(m, rest)
    lp_jmp(m, on, rest)
    un_leave(m, g, end, fine, on, rest)
    return on
}

// Block `from` goes on to `on` when `fine` holds, otherwise the loop itself does the turn from its start
fn un_leave(mut m: Ir, g: Cfg, from: int, fine: int, on: int, rest: int) {
    let back = lp_block_before(m, rest)
    lp_branch(m, from, fine, on, back)
    un_rest(m, g, back, rest, g.w.b)
    lp_jmp(m, back, rest)
}

// Block `from` leads to the loop itself with the state in `list`
fn un_rest(mut m: Ir, g: Cfg, from: int, rest: int, list: Ints) {
    mut q = m.blk.first[rest]
    mut i = 0
    while i < g.w.a.n {
        lp_phi_add(m, q, from, list.d[i])
        q = m.ins.nx[q]
        i += 1
    }
}

// A chain of 64-bit products cannot be done on all lanes of a NEON
// register. Interleave several independent chains instead. A single
// unit-stride load and store of the very same word proves independence.
// Between them allow only total arithmetic. The following induction and
// branch must have no use of those results.
fn un_words(m: Ir, g: Cfg, r: int) -> int {
    if m.ops.flags[O_NO_RECORDS()] != 0 || g.w.t.count.d[r] != 1 || g.w.x.red.n != 0 { return 0 - 1 }
    let h = g.w.t.head.d[r]
    let i = m.blk.first[h]
    if !lp_is_phi(m, i) || m.ins.ty[i] != T_I64() || !lp_const_is(m, lp_phi_of(m, i, g.w.t.pre.d[r]), 0) { return 0 - 1 }
    let first = m.ins.nx[i]
    if m.ins.op[first] != O_LOAD() || m.ins.b[first] != i || (m.ins.k[first] & 255) != M_I64() + (3 << 4) { return 0 - 1 }
    if (m.ins.k[first] & (MF_ANY() + MF_RO())) != 0 || lp_varies(g, m, r, m.ins.a[first]) { return 0 - 1 }
    mut count = 0
    mut v = m.ins.nx[first]
    while m.ins.op[v] >= O_ADD() && m.ins.op[v] <= O_ROR() {
        if m.ins.op[v] == O_MUL() { count += 1 }
        v = m.ins.nx[v]
    }
    if count < 4 || m.ins.op[v] != O_STORE() || (m.ins.k[v] & 255) != (m.ins.k[first] & 255) || (m.ins.k[v] & MF_FREE()) != 0 { return 0 - 1 }
    if m.ins.a[v] != m.ins.a[first] || m.ins.b[v] != i || m.ins.x[v] != m.ins.x[first] { return 0 - 1 }
    let inc = m.ins.nx[v]
    if !hc_is_step(m, inc, i, O_ADD()) || lp_phi_of(m, i, h) != inc { return 0 - 1 }
    let test = m.ins.nx[inc]
    if test != m.ins.a[m.blk.last[h]] || m.ins.nx[test] != m.blk.last[h] || lp_latch_cond(m, g, r) != C_LT() || lp_latch_left(m, g, r) != inc { return 0 - 1 }
    return first
}

// The starts are the cloned loads. Keep instruction order within each
// chain. All stores come after every load and before the combined test.
fn un_interleave(mut m: Ir, mut starts: Ints, end: int) {
    let at = m.blk.last[end]
    mut more = true
    while more {
        more = m.ins.op[starts.d[0]] != O_STORE()
        for k in irange(0, starts.n) {
            let v = starts.d[k]
            starts.d[k] = m.ins.nx[v]
            ins_unlink(m, v)
            ins_link_before(m, v, at)
        }
    }
}

// Writes the loop of `rounds` rounds, `copies` in a turn, behind block `front`
fn un_write(mut m: Ir, mut g: Cfg, r: int, front: int, rest: int, rounds: int, words: int, probe: int) {
    let copies = g.w.x.now.copies
    lp_at_end(g, m, front)
    let last = un_last(m, g, r, rounds)
    let all = if rounds == g.w.x.now.trip { last } else { un_last(m, g, r, g.w.x.now.trip) }
    mut end = un_round(m, g, r, front, true, rest)
    let head = lp_got_block(g, g.w.t.head.d[r])
    mut tick = 0 - 1
    mut base = 0 - 1
    if probe >= 0 {
        tick = m.ins.a[lp_latch_left(m, g, r)]
        base = lp_got(g, tick)
    }
    if words >= 0 { g.w.q.n = 0 ; ints_push(g.w.q, lp_got(g, words)) }
    mut i = 1
    while i < copies {
        end = un_round(m, g, r, end, false, rest)
        if probe >= 0 { un_probe_move(m, g, head, lp_got(g, tick), base, i, lp_got(g, probe)) }
        if words >= 0 { ints_push(g.w.q, lp_got(g, words)) }
        i += 1
    }
    if words >= 0 { un_interleave(m, g.w.q, end) }
    m.blk.facts[head] = LF_DONE() + (m.blk.facts[g.w.t.head.d[r]] & LF_INDEPENDENT())
    // One test for the whole turn, and that the next one has nothing to fear
    let x = lp_got(g, lp_latch_left(m, g, r))
    m.pos = m.ins.pos[m.blk.last[end]]
    lp_at_end(g, m, end)
    mut calm = 0 - 1
    if copies > 1 {
        let seen = un_gather(m, g)
        if seen >= 0 { end = un_unless(m, g, end, rest, seen) }
        lp_at_end(g, m, end)
        calm = un_calm(m, g, g.w.s)
    }
    let on = lp_both(m, g, calm, lp_cmp(m, g, C_NE(), x, last))
    let out = lp_block_before(m, rest)
    lp_branch(m, end, on, head, out)
    i = 0
    while i < g.w.b.n {
        lp_phi_add(m, g.w.b.d[i], end, g.w.s.d[i])
        i += 1
    }
    un_finish(m, g, r, out, rest, x, all)
    if g.w.x.bad.n > 0 {
        un_test_all(m, g, head, rest)
        lp_did(g, LD_TURN())
    }
}

// Behind the new loop: finished when the counter x has come to `all`, or on to the loop itself
fn un_finish(mut m: Ir, mut g: Cfg, r: int, out: int, rest: int, x: int, all: int) {
    let exit = ve_exit(m, g, r)
    let latch = g.w.t.latch.d[r]
    un_rest(m, g, out, rest, g.w.s)
    m.cur = out
    let left = ir_cmp(m, C_NE(), T_I64(), x, all)
    mut p = m.blk.first[exit]
    while lp_is_phi(m, p) {
        let v = lp_phi_of(m, p, latch)
        mut now = lp_got(g, v)
        mut i = 0
        while i < g.w.a.n {
            if lp_phi_of(m, g.w.a.d[i], latch) == v { now = g.w.s.d[i] }
            i += 1
        }
        lp_phi_add(m, p, out, now)
        p = m.ins.nx[p]
    }
    lp_branch(m, out, left, rest, exit)
}

fn un_loop(mut m: Ir, mut g: Cfg, r: int) -> bool {
    let pre = g.w.t.pre.d[r]
    if pre < 0 || g.w.t.latch.d[r] < 0 { return false }
    if lp_latch_cond(m, g, r) < 0 || !lp_ends(m, g, r) || lp_size(g, m, r) > 60 { return false }
    // An early exit often comes after just a few bytes. Computing a trip
    // count and setting up a separate tail costs more than those steps.
    if !lp_one_exit(g, m, r) { return false }
    lp_close(m, g, r)
    lp_count_uses(m, g)
    if !un_measure(m, g, r) { return false }
    g.w.x.now.r = r
    un_phis(m, g, r)
    un_checks(m, g, r)
    un_ahead(m, g, r)
    let words = un_words(m, g, r)
    let copies = if words >= 0 { 8 } else { un_copies(m, g, r) }
    return un_turns(m, g, r, copies, words, 0 - 1, 0 - 1)
}

fn un_turns(mut m: Ir, mut g: Cfg, r: int, copies: int, words: int, probe: int, guard: int) -> bool {
    let pre = g.w.t.pre.d[r]
    let h = g.w.t.head.d[r]
    if copies == 0 || g.w.grown + copies * lp_size(g, m, r) > 2000 { return false }
    if !un_is_joined(g, copies) { g.w.x.bad.n = 0 }
    g.w.x.now.copies = copies
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[m.blk.last[g.w.t.latch.d[r]]]
    if !lp_trip(m, g, r) { return false }
    if g.w.v.most < 2 * copies { return false }
    // When the last step of the counter may leave its type it is checked, and the copies keep the check
    g.w.x.now.trip = g.w.v.trip
    g.w.x.now.total = g.w.v.trip
    mut ok = lp_both(m, g, guard, vec_limits(m, g, r))
    if copies > 1 { ok = lp_both(m, g, ok, un_apart(m, g, r, copies)) }
    let rounds = if copies == 1 { g.w.x.now.total } else { lp_bin(m, g, O_AND(), T_I64(), g.w.x.now.total, lp_int(m, g, T_I64(), 0 - copies)) }
    ok = lp_both(m, g, ok, lp_cmp(m, g, C_NE(), rounds, lp_int(m, g, T_I64(), 0)))
    un_state(m, g, r)
    if copies > 1 { ok = lp_both(m, g, ok, un_calm(m, g, g.w.s)) }
    if lp_const_is(m, ok, 0) { return false }
    g.w.grown += copies * lp_size(g, m, r)
    // The way into the loop itself: from the front, or from behind the new one
    let rest = lp_block_before(m, h)
    let front = lp_block_before(m, rest)
    lp_jmp(m, rest, h)
    lp_jmp(m, front, rest)
    mut p = m.blk.first[h]
    while lp_is_phi(m, p) {
        let q = ins_free(m, O_PHI(), m.ins.ty[p], m.pool.n, 0, 0 - 1, 0, 0)
        ins_link_before(m, q, m.blk.last[rest])
        lp_phi_add(m, q, pre, lp_phi_of(m, p, pre))
        p = m.ins.nx[p]
    }
    un_write(m, g, r, front, rest, rounds, words, probe)
    p = m.blk.first[h]
    mut q = m.blk.first[rest]
    while lp_is_phi(m, p) {
        lp_phi_set(m, p, pre, q)
        p = m.ins.nx[p]
        q = m.ins.nx[q]
    }
    lp_rename_pred(m, h, pre, rest)
    lp_branch(m, pre, ok, front, rest)
    m.blk.facts[h] = bor(m.blk.facts[h], LF_DONE())
    lp_did(g, LD_UNROLL())
    return true
}

// A loop of independent lookups: the first probe uses a masked
// index, and a short inner loop may have to keep looking. Issue the
// first loads together. Leave the searches and all reductions in order.
fn un_probe_guard(mut m: Ir, mut g: Cfg, r: int, v: int) -> int {
    let pre = g.w.t.pre.d[r]
    let width = lp_mem_size(lp_mem_fmt(m, v))
    let scale = lp_mem_scale(m, v)
    if m.ins.x[v] != 0 || 1 << scale != width || lp_varies(g, m, r, m.ins.a[v]) { return 0 - 1 }
    mut index = m.ins.b[v]
    if index < 0 || m.ins.ty[index] != T_I64() { return 0 - 1 }
    mut shift = 0
    if m.ins.op[index] == O_SHL() && lp_is_const(m, m.ins.b[index]) {
        shift = m.ins.x[m.ins.b[index]]
        if shift < 0 || shift > 8 { return 0 - 1 }
        index = m.ins.a[index]
    }
    if m.ins.op[index] != O_AND() { return 0 - 1 }
    let mask = m.ins.b[index]
    if lp_varies(g, m, r, mask) { return 0 - 1 }
    for i in irange(0, g.w.v.extents.n) {
        let e = g.w.v.extents.d[i]
        if m.ins.op[e] != O_EXTENT() || m.ins.a[e] != m.ins.a[v] || m.ins.x[e] != width || !dominates(g, m.ins.blk[e], pre) { continue }
        // Every possible index must fit, including a key beyond a
        // search that never terminates. The extent bounds the shift.
        lp_at_end(g, m, pre)
        let len = m.ins.b[e]
        let n = lp_bin(m, g, O_SHR(), T_I64(), len, lp_int(m, g, T_I64(), shift))
        return lp_cmp(m, g, C_ULT(), mask, n)
    }
    return 0 - 1
}

// All dependencies up to and including the load are either invariant
// or computed here, from the induction variable alone. Checks stay in
// their old positions. The entry guard proves the load safe by itself.
fn un_probe_load(m: Ir, g: Cfg, r: int, tick: int) -> int {
    let h = g.w.t.head.d[r]
    mut v = m.blk.first[h]
    while lp_is_phi(m, v) { v = m.ins.nx[v] }
    while v != m.blk.last[h] {
        let op = m.ins.op[v]
        if op == O_CHKIDX() { v = m.ins.nx[v] ; continue }
        if op != O_LOAD() {
            if m.ins.ty[v] != T_I64() || (op_flags(m, v) & (OF_KEEP() + OF_TRAP() + OF_READ() + OF_WRITE())) != 0 { return 0 - 1 }
        }
        for k in irange(0, n_uses(m, v)) {
            let a = use_at(m, v, k)
            if a != tick && lp_varies(g, m, r, a) && (lp_is_phi(m, a) || m.ins.blk[a] != h) { return 0 - 1 }
        }
        if op == O_LOAD() { return v }
        v = m.ins.nx[v]
    }
    return 0 - 1
}

fn un_probes(mut m: Ir, mut g: Cfg, inner: int) -> bool {
    let r = g.w.t.up.d[inner]
    if r < 0 || g.w.t.count.d[inner] != 1 || g.w.t.count.d[r] > 6 { return false }
    let pre = g.w.t.pre.d[r]
    let h = g.w.t.head.d[r]
    if pre < 0 || g.w.t.latch.d[r] < 0 || (m.blk.facts[h] & LF_DONE()) != 0 || lp_size(g, m, r) > 46 { return false }
    if lp_latch_cond(m, g, r) != C_LT() || !lp_one_exit(g, m, r) { return false }
    let step = lp_latch_left(m, g, r)
    if m.ins.op[step] != O_ADD() || m.ins.ty[step] != T_I64() || !lp_const_is(m, m.ins.b[step], 1) { return false }
    let tick = m.ins.a[step]
    if !lp_is_phi(m, tick) || m.ins.blk[tick] != h || lp_phi_of(m, tick, g.w.t.latch.d[r]) != step { return false }
    if !lp_const_is(m, lp_phi_of(m, tick, pre), 0) { return false }
    let load = un_probe_load(m, g, r, tick)
    if load < 0 || !un_measure(m, g, r) || g.w.p.d[UM_STORES()] != 0 { return false }
    // Only batch a search which can revisit this table. Unrolling a
    // whole unrelated loop for one initial load is rarely profitable.
    let body = g.w.t.head.d[inner]
    mut a = m.blk.first[body]
    while a != m.blk.last[body] && !(m.ins.op[a] == O_LOAD() && m.ins.a[a] == m.ins.a[load]) { a = m.ins.nx[a] }
    if a == m.blk.last[body] { return false }
    lp_facts_of(m, g, r)
    if !lp_ends(m, g, r) { return false }
    let guard = un_probe_guard(m, g, r, load)
    if guard < 0 || lp_const_is(m, guard, 0) { return false }
    lp_close(m, g, r)
    g.w.x.now.r = r
    g.w.x.red.n = 0
    g.w.x.lim.n = 0
    g.w.x.bad.n = 0
    g.w.x.list.n = 0
    g.w.x.near.n = 0
    return un_turns(m, g, r, 4, 0 - 1, load, guard)
}

fn un_probe_move(mut m: Ir, mut g: Cfg, head: int, tick: int, first: int, i: int, load: int) {
    lp_at_end(g, m, head)
    let x = lp_addi(m, g, first, i)
    mut v = m.blk.first[m.ins.blk[load]]
    while lp_is_phi(m, v) { v = m.ins.nx[v] }
    while true {
        let next = m.ins.nx[v]
        if m.ins.op[v] != O_CHKIDX() {
            for j in irange(0, n_uses(m, v)) { if use_at(m, v, j) == tick { set_use(m, v, j, x) } }
            if v == load { m.ins.k[v] = bor(m.ins.k[v], MF_ANY()) }
            ins_unlink(m, v)
            ins_link_before(m, v, m.blk.last[head])
        }
        if v == load { return }
        v = next
    }
}
