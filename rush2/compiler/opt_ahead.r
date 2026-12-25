// A round of a loop that knows what the next one does takes it along.
//
//     while x != 1 { if x % 2 == 0 { x = x / 2 } else { x = 3 * x + 1 } ; n += 1 }
//
// Behind the second arm x is even: the loop goes on, and the next round takes the first arm. So the second arm does that
// round as well, and nobody asks twice:
//
//     while x != 1 { if x % 2 == 0 { x = x / 2 ; k = 1 } else { x = (3 * x + 1) / 2 ; k = 2 } ; n += k }
//
// The loop: a head, two arms, one block behind them that goes back or out. Only the lowest bits of the values are looked at.
// Everything the program does is still done, and its checks fail in the old order. The count alone is taken together, when nothing between its
// two steps can fail: n + 2 * c leaves the numbers exactly when one of two steps by c does.

struct Ahead {
    head: int, join: int, far: int, near: int,          // far: the arm that gets a second round; near: the arm this round takes
    x: int, bits: int, low: int,                        // in far the lowest `bits` bits of x are `low`
    count: int, step: int                               // the checked step of the block behind the arms, and its constant; or -1
}

fn AH_COST() -> int { return 12 }                       // most instructions that are copied

// ---- the lowest bits -------------------------------------------------------------------------------
// How many of the lowest bits of v are known at the end of `far`, their value in o.fl.known. next = v belongs to the round behind it
fn ah_low(m: Ir, mut o: Opt, a: Ahead, v: int, next: bool, depth: int) -> int {
    let op = m.ins.op[v]
    if op == O_CONST() {
        o.fl.known = m.ins.x[v]
        return 64
    }
    let b = m.ins.blk[v]
    let later = next && b == a.head
    if v == a.x && !later {
        o.fl.known = a.low
        return a.bits
    }
    if depth == 0 { return 0 }
    if op == O_PHI() {
        if b == a.join { return ah_low(m, o, a, phi_on(m, v, a.far), false, depth - 1) }
        return if later { ah_low(m, o, a, phi_on(m, v, a.join), false, depth - 1) } else { 0 }
    }
    if op == O_ZEXT() || op == O_TRUNC() || op == O_SEXT() { return min2(ah_low(m, o, a, m.ins.a[v], later, depth - 1), 32) }
    let plain = if is_checked_step(op) { op_plain(op) } else { op }
    if plain != O_ADD() && plain != O_SUB() && plain != O_MUL() && plain != O_AND() && plain != O_OR() && plain != O_XOR() && plain != O_SHL() { return 0 }
    let n = ah_low(m, o, a, m.ins.a[v], later, depth - 1)
    let p = o.fl.known & low_mask(n)
    let k = ah_low(m, o, a, m.ins.b[v], later, depth - 1)
    let q = o.fl.known & low_mask(k)
    if plain == O_SHL() {
        if k < 64 || q < 0 || q > 31 { return 0 }
        o.fl.known = p << q
        return min2(n + q, 31)
    }
    if plain == O_AND() && k == 64 && q >= 0 && (q & (low_mask(n) ^ (0 - 1))) == 0 {
        // The other bits are 0
        o.fl.known = p & q
        return 64
    }
    o.fl.known = fold_bin(plain, T_I64(), p, q)
    let both = min2(n, k)
    return if both == 64 { 0 } else { min2(both, 31) }
}

// 1 = c holds there, 0 = it does not, -1 = who knows
fn ah_truth(m: Ir, mut o: Opt, a: Ahead, c: int, next: bool) -> int {
    let later = next && m.ins.blk[c] == a.head
    if m.ins.op[c] != O_ICMP() {
        let n = ah_low(m, o, a, c, next, 6)
        return if n > 0 && is_bool(m, c) { o.fl.known & 1 } else { 0 - 1 }
    }
    let k = m.ins.k[c] & 255
    if k != C_EQ() && k != C_NE() { return 0 - 1 }
    let n = ah_low(m, o, a, m.ins.a[c], later, 6)
    let p = o.fl.known
    let j = ah_low(m, o, a, m.ins.b[c], later, 6)
    let q = o.fl.known
    if ((p ^ q) & low_mask(min2(n, j))) != 0 { return b2i(k == C_NE()) }
    if n == 64 && j == 64 { return b2i(k == C_EQ()) }
    return 0 - 1
}

// What the branch of the head tells of the lowest bits of a value in the arm where its condition is `holds`
fn ah_fact(m: Ir, mut a: Ahead, c: int, holds: bool) {
    mut v = c
    mut low = 1
    mut same = holds
    if m.ins.op[c] == O_ICMP() {
        let k = m.ins.k[c] & 255
        if (k != C_EQ() && k != C_NE()) || !is_constant(m, m.ins.b[c]) { return }
        v = m.ins.a[c]
        low = right_num(m, c)
        same = holds == (k == C_EQ())
    } else if !is_bool(m, c) { return }
    while m.ins.op[v] == O_TRUNC() || m.ins.op[v] == O_ZEXT() { v = m.ins.a[v] }
    if !is_opc(m, v, O_AND()) { return }
    let mask = right_num(m, v)
    if mask <= 0 || mask > 255 || (mask & (mask + 1)) != 0 || low < 0 || low > mask { return }
    if !same && mask != 1 { return }
    a.x = m.ins.a[v]
    a.bits = 64 - clz64(mask)
    a.low = if same { low } else { 1 - low }
}

// ---- is it such a loop ---------------------------------------------------------------------------------
fn ah_may(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if is_checked_step(op) || op == O_CHK() { return true }
    return op != O_LOAD() && guess_cost(m, v) <= 2
}

fn ah_checks(m: Ir, b: int) -> int {
    mut n = 0
    mut v = m.blk.first[b]
    while v >= 0 {
        if is_checked_step(m.ins.op[v]) || m.ins.op[v] == O_CHK() { n += 1 }
        v = m.ins.nx[v]
    }
    return n
}

// Instructions of b between its phis and its end; 100 = something that may not be copied
fn ah_body(m: Ir, b: int) -> int {
    mut n = 0
    mut v = m.blk.first[b]
    while v != m.blk.last[b] {
        if m.ins.op[v] != O_PHI() {
            if !ah_may(m, v) { return 100 }
            if m.ins.op[v] != O_CONST() { n += 1 }
        }
        v = m.ins.nx[v]
    }
    return n
}

// The checked step n + c of the block behind the arms becomes n + k * c when no other check stands between two of them,
// and nobody wants to know n in the middle
fn ah_count(m: Ir, o: Opt, mut a: Ahead) {
    if ah_checks(m, a.join) != 1 || ah_checks(m, a.head) + ah_checks(m, a.near) != 0 { return }
    mut v = m.blk.first[a.join]
    while !is_checked_step(m.ins.op[v]) {
        if m.ins.op[v] == O_CHK() { return }
        v = m.ins.nx[v]
    }
    if m.ins.op[v] != O_SADDT() || m.ins.ty[v] != T_I64() || !is_constant(m, m.ins.b[v]) { return }
    let c = right_num(m, v)
    if c > 1099511627776 || c < 0 - 1099511627776 { return }
    let p = m.ins.a[v]
    if m.ins.op[p] != O_PHI() || m.ins.blk[p] != a.head { return }
    if phi_on(m, p, a.join) != v { return }
    mut e = o.fl.uhead.d[p]
    while e >= 0 {
        if o.fl.uwho.d[e] != v { return }
        e = o.fl.unext.d[e]
    }
    // Phis take it on their edges; in the block itself its value in round one is not computed
    e = o.fl.uhead.d[v]
    while e >= 0 {
        let w = o.fl.uwho.d[e]
        if m.ins.blk[w] == a.join || (m.ins.blk[w] == a.head && w != p) { return }
        e = o.fl.unext.d[e]
    }
    a.count = v
    a.step = c
}

// ---- the second round ---------------------------------------------------------------------------------
fn ah_now(o: Opt, v: int) -> int {
    if v < 0 || v >= o.fl.map.n { return v }
    return if o.fl.map.d[v] >= 0 { o.fl.map.d[v] } else { v }
}

// Copies of what b computes, at the end of `far`
fn ah_copy(mut m: Ir, mut o: Opt, a: Ahead, b: int) {
    let at = m.blk.last[a.far]
    mut v = m.blk.first[b]
    while v != m.blk.last[b] {
        if m.ins.op[v] != O_PHI() && v != a.count {
            let c = copy_ins(m, v)
            for i in irange(0, n_uses(m, c)) { set_use(m, c, i, ah_now(o, use_at(m, c, i))) }
            ins_link_before(m, c, at)
            ah_half(m, o, a, c, at)
            o.fl.map.d[v] = c
        }
        v = m.ins.nx[v]
    }
}

// c = (3 * x + d) / 2 with an odd x is x + x / 2 + (d + 1) / 2, which waits for less. The product and the sum are checked, so they have the
// sign of x for d = 1 and d = -1, and a shift that fills with zeros gives the same bits as well
fn ah_half(mut m: Ir, mut o: Opt, a: Ahead, c: int, at: int) {
    if (m.ins.op[c] != O_SHR() && m.ins.op[c] != O_SAR()) || m.ins.ty[c] != T_I64() || !equals(m, m.ins.b[c], 1) || (a.low & 1) == 0 { return }
    let sum = m.ins.a[c]
    let op = m.ins.op[sum]
    if (op != O_SADDT() && op != O_SSUBT()) || !is_constant(m, m.ins.b[sum]) { return }
    let d = if op == O_SADDT() { right_num(m, sum) } else { 0 - right_num(m, sum) }
    let p = m.ins.a[sum]
    if (d != 1 && d != 0 - 1) || m.ins.op[p] != O_SMULT() || !ah_thrice(m, p, a.x) { return }
    let half = put_in(m, at, m.ins.op[c], T_I64(), a.x, m.ins.b[c], 0, 0)
    let one = put_in(m, at, O_ADD(), T_I64(), a.x, put_number(m, at, T_I64(), (d + 1) / 2), 0, 0)
    m.ins.op[c] = O_ADD()
    m.ins.a[c] = one
    m.ins.b[c] = half
    // c stands in front of its operands now
    ins_unlink(m, c)
    ins_link_before(m, c, at)
}

fn ah_thrice(m: Ir, p: int, x: int) -> bool { return (m.ins.a[p] == x && equals(m, m.ins.b[p], 3)) || (m.ins.b[p] == x && equals(m, m.ins.a[p], 3)) }

// What the head computes belongs to the round. Whoever reads it behind the arms gets it from the last round that was done
fn ah_heads(mut m: Ir, mut o: Opt, a: Ahead) {
    mut v = m.blk.first[a.head]
    while v >= 0 {
        mut phi = 0 - 1
        mut e = o.fl.uhead.d[v]
        while e >= 0 {
            let w = o.fl.uwho.d[e]
            let b = m.ins.blk[w]
            let same = b == a.near || b == a.far || (b == a.head && m.ins.op[w] != O_PHI()) || (b == a.join && m.ins.op[w] == O_PHI())
            if b >= 0 && !same && w != a.count {
                if phi < 0 {
                    let at = m.pool.n
                    ints_push(m.pool, a.near)
                    ints_push(m.pool, v)
                    ints_push(m.pool, a.far)
                    ints_push(m.pool, ah_now(o, v))
                    phi = put_in(m, m.blk.first[a.join], O_PHI(), m.ins.ty[v], at, 2, 0, 0)
                }
                for i in irange(0, n_uses(m, w)) { if use_at(m, w, i) == v { set_use(m, w, i, phi) } }
            }
            e = o.fl.unext.d[e]
        }
        v = m.ins.nx[v]
    }
}

fn ah_make(mut m: Ir, mut o: Opt, a: Ahead) {
    let first = m.blk.first[a.join]
    ints_fill(o.fl.map, m.ins.n, 0 - 1)
    // The block behind the arms, as it ends round one
    mut v = first
    while m.ins.op[v] == O_PHI() {
        o.fl.map.d[v] = phi_on(m, v, a.far)
        v = m.ins.nx[v]
    }
    ah_copy(m, o, a, a.join)
    // All phis of the head change at once
    o.list.n = 0
    v = m.blk.first[a.head]
    while m.ins.op[v] == O_PHI() {
        ints_push(o.list, ah_now(o, phi_on(m, v, a.join)))
        v = m.ins.nx[v]
    }
    mut i = 0
    v = m.blk.first[a.head]
    while m.ins.op[v] == O_PHI() {
        o.fl.map.d[v] = o.list.d[i]
        i += 1
        v = m.ins.nx[v]
    }
    ah_copy(m, o, a, a.head)
    ah_copy(m, o, a, a.near)
    v = first
    while m.ins.op[v] == O_PHI() {
        mut e = m.ins.a[v]
        while m.pool.d[e] != a.far { e += 2 }
        m.pool.d[e + 1] = ah_now(o, phi_on(m, v, a.near))
        v = m.ins.nx[v]
    }
    ah_heads(m, o, a)
    if a.count >= 0 {
        let t = m.blk.last[a.head]
        let at = m.pool.n
        ints_push(m.pool, a.near)
        ints_push(m.pool, put_number(m, t, T_I64(), a.step))
        ints_push(m.pool, a.far)
        ints_push(m.pool, put_number(m, t, T_I64(), 2 * a.step))
        m.ins.b[a.count] = put_in(m, first, O_PHI(), T_I64(), at, 2, 0, 0)
    }
    m.blk.facts[a.head] = 0
    o.fl.listed = false
    o.changed += 1
}

fn ah_loop(mut m: Ir, mut o: Opt, head: int) {
    let t = m.blk.last[head]
    if m.ins.op[t] != O_BR() || n_preds(o.g, head) != 2 || !has_phis(m, head) { return }
    let yes = m.ins.b[t]
    let no = m.ins.c[t]
    if yes == no { return }
    let join = arm_target(m, o, yes)
    if join < 0 || join == head || arm_target(m, o, no) != join || n_preds(o.g, join) != 2 || !has_phis(m, join) { return }
    let u = m.blk.last[join]
    if m.ins.op[u] != O_BR() || (m.ins.b[u] == head) == (m.ins.c[u] == head) { return }
    for turn in irange(0, 2) {
        mut a = Ahead { head: head, join: join, far: if turn == 0 { yes } else { no }, near: if turn == 0 { no } else { yes }, x: 0 - 1, bits: 0, low: 0, count: 0 - 1, step: 0 }
        ah_fact(m, a, m.ins.a[t], turn == 0)
        if a.x < 0 { continue }
        // Round one goes on, and round two takes the other arm
        if ah_truth(m, o, a, m.ins.a[u], false) != b2i(m.ins.b[u] == head) { continue }
        if ah_truth(m, o, a, m.ins.a[t], true) != b2i(turn != 0) { continue }
        if ah_body(m, join) + ah_body(m, head) + ah_body(m, a.near) > AH_COST() { continue }
        users_want(o, m)
        ah_count(m, o, a)
        ah_make(m, o, a)
        return
    }
}

fn ahead(mut m: Ir, mut o: Opt) -> bool {
    if m.ops.flags[O_NO_RECORDS()] == 0 { return false }
    let start = o.changed
    fl_count(o, m)
    o.fl.listed = false
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        if o.g.header.d[b] == b { ah_loop(m, o, b) }
    }
    return o.changed != start
}
