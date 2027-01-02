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

// c = (3 * x + d) / 2 with an odd x is x + x / 2 + (d + 1) / 2, which waits for less. For d = 1 and d = -1 the sum has the
// sign of x. Neither i64 endpoint is a multiple of 3, so once the product fits, adding d cannot overflow.
fn ah_half(mut m: Ir, mut o: Opt, a: Ahead, c: int, at: int) {
    if (m.ins.op[c] != O_SHR() && m.ins.op[c] != O_SAR()) || m.ins.ty[c] != T_I64() || !equals(m, m.ins.b[c], 1) || (a.low & 1) == 0 { return }
    let sum = m.ins.a[c]
    let op = m.ins.op[sum]
    if (op != O_SADDT() && op != O_SSUBT() && op != O_ADD() && op != O_SUB()) || !is_constant(m, m.ins.b[sum]) { return }
    let d = if op == O_SADDT() || op == O_ADD() { right_num(m, sum) } else { 0 - right_num(m, sum) }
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
        let next_count = put_in(m, first, O_PHI(), T_I64(), at, 2, 0, 0)
        m.ins.b[a.count] = next_count
    }
    m.blk.facts[a.head] = 0
    o.fl.listed = false
    o.changed += 1
}

// A small loop may already have become a select. Only the new
// state and count can be observed outside it. In particular neither
// intermediate value of the count can feed the selected expression.
fn ah_local(m: Ir, mut o: Opt, h: int, state: int, count: int, step: int) -> bool {
    users_want(o, m)
    mut v = m.blk.first[h]
    while v != m.blk.last[h] {
        let op = m.ins.op[v]
        if v != step && op != O_PHI() && op != O_CONST() && op != O_ICMP() && op != O_SELECT() {
            if op != O_ADD() && op != O_SUB() && op != O_MUL() && !(op >= O_AND() && op <= O_SAR()) { return false }
        }
        mut e = o.fl.uhead.d[v]
        while e >= 0 {
            let w = o.fl.uwho.d[e]
            if m.ins.blk[w] != h {
                if v != state && v != step { return false }
            } else if v == count && w != step || v == step && w != count { return false }
            e = o.fl.unext.d[e]
        }
        v = m.ins.nx[v]
    }
    return true
}

fn ah_select(mut m: Ir, mut o: Opt, h: int, t: int) {
    let c = m.ins.a[t]
    if !is_opc(m, c, O_ICMP()) { return }
    let cc = if m.ins.b[t] == h { C_NE() } else { C_EQ() }
    if m.ins.k[c] != cc + (T_I64() << 8) || (right_num(m, c) & 1) == 0 { return }
    let choose = m.ins.a[c]
    if m.ins.op[choose] != O_SELECT() || m.ins.blk[choose] != h { return }
    let p = m.blk.first[h]
    let q = m.ins.nx[p]
    if m.ins.op[q] != O_PHI() || m.ins.op[m.ins.nx[q]] == O_PHI() { return }
    let x = if phi_on(m, p, h) == choose { p } else { q }
    let count = if x == p { q } else { p }
    if phi_on(m, x, h) != choose || m.ins.ty[count] != T_I64() { return }
    let step = phi_on(m, count, h)
    if step < 0 || m.ins.blk[step] != h || !is_opc(m, step, O_ADD()) || m.ins.a[step] != count { return }
    let test = m.ins.a[choose]
    for turn in irange(0, 2) {
        let far = if turn == 0 { m.ins.b[choose] } else { m.ins.c[choose] }
        let near = if turn == 0 { m.ins.c[choose] } else { m.ins.b[choose] }
        let op = m.ins.op[near]
        if (op != O_SAR() && op != O_SHR()) || m.ins.a[near] != x || !equals(m, m.ins.b[near], 1) { continue }
        mut a = Ahead { head: h, join: h, far: h, near: h, x: 0 - 1, bits: 0, low: 0, count: step, step: right_num(m, step) }
        ah_fact(m, a, test, turn == 0)
        if a.x != x || a.bits != 1 || a.low != 1 || !ah_local(m, o, h, choose, count, step) { continue }
        // Every odd input must produce an even value. Even inputs
        // shift right until they are odd, and only an odd value can
        // stop the loop. The shift includes all consecutive rounds.
        if ah_low(m, o, a, far, false, 6) < 1 || (o.fl.known & 1) != 0 { continue }
        let pick = put_in(m, choose, O_SELECT(), T_I64(), test, if turn == 0 { far } else { x }, 0, 0)
        m.ins.c[pick] = if turn == 0 { x } else { far }
        let zeros = put_in(m, choose, O_CTZ(), T_I64(), pick, 0 - 1, 0, 0)
        // For zero the original loop never stops. The masked shift
        // keeps it at zero without introducing a failing operation.
        m.ins.op[choose] = op
        m.ins.a[choose] = pick
        let distance = put_in(m, choose, O_AND(), T_I64(), zeros, put_number(m, choose, T_I64(), 63), 0, 0)
        m.ins.b[choose] = distance
        m.ins.c[choose] = 0 - 1
        let odd = put_in(m, t, O_AND(), T_I64(), x, m.ins.b[near], 0, 0)
        let rounds = put_in(m, t, O_ADD(), T_I64(), zeros, odd, 0, 0)
        let delta = put_in(m, t, O_MUL(), T_I64(), m.ins.b[step], rounds, 0, 0)
        ins_unlink(m, step)
        ins_link_before(m, step, t)
        m.ins.b[step] = delta
        m.blk.facts[h] = 0
        o.fl.listed = false
        o.changed += 1
        return
    }
}

fn ah_loop(mut m: Ir, mut o: Opt, head: int) {
    let t = m.blk.last[head]
    if m.ins.op[t] != O_BR() || n_preds(o.g, head) != 2 || !has_phis(m, head) { return }
    let yes = m.ins.b[t]
    let no = m.ins.c[t]
    if yes == no { return }
    if yes == head || no == head { ah_select(m, o, head, t) ; return }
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
    let start = o.changed
    fl_count(o, m)
    o.fl.listed = false
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        if o.g.header.d[b] == b { ah_loop(m, o, b) }
    }
    return o.changed != start
}

// ---- lanes that a mask leaves out --------------------------------------------------------------------------------------------
//
//     for l in 0..8 { if mask[l] { .. } }
//
// Most lanes do nothing, but each of them is asked and the machine guesses the answer. The mask as one number, a byte for each lane, tells
// the next lane that has something to do: ctz(mask) / 8. Then its lowest bit is cleared, and the loop ends with the last one:
//
//     while mask != 0 { l = ctz(mask) >> 3 ; mask = mask & (mask - 1) ; .. }

// Blocks of the loop with this head and this last block, in o.list
fn sk_blocks(m: Ir, mut o: Opt, head: int, latch: int) {
    o.list.n = 0
    ints_push(o.list, head)
    if latch != head { ints_push(o.list, latch) }
    mut i = 1
    while i < o.list.n {
        for k in irange(0, n_preds(o.g, o.list.d[i])) { sk_add(o, pred_at(o.g, o.list.d[i], k)) }
        i += 1
    }
}
fn sk_add(mut o: Opt, b: int) { if !sk_in(o, b) { ints_push(o.list, b) } }
fn sk_in(o: Opt, b: int) -> bool {
    for i in irange(0, o.list.n) { if o.list.d[i] == b { return true } }
    return false
}

fn sk_loop(mut m: Ir, mut o: Opt, head: int) -> bool {
    let t = m.blk.last[head]
    if m.ins.op[t] != O_BR() || n_preds(o.g, head) != 2 || !has_phis(m, head) { return false }
    // The last block does nothing but count, and lanes that are left out go straight to it
    let latch = m.ins.c[t]
    if latch == head || m.ins.b[t] == latch { return false }
    if pred_at(o.g, head, 0) != latch && pred_at(o.g, head, 1) != latch { return false }
    let pre = pred_at(o.g, head, 0) + pred_at(o.g, head, 1) - latch
    let u = m.blk.last[latch]
    if m.ins.op[u] != O_BR() || m.ins.b[u] != head || m.ins.c[u] == head { return false }
    let c = m.ins.a[u]
    if m.ins.op[c] != O_ICMP() || m.ins.blk[c] != latch || !is_constant(m, m.ins.b[c]) { return false }
    let k = m.ins.k[c] & 255
    if k != C_LT() && k != C_NE() && k != C_ULT() { return false }
    let n = right_num(m, c)
    let next = m.ins.a[c]
    if n < 2 || n > 8 || m.ins.op[next] != O_ADD() || m.ins.blk[next] != latch || !is_constant(m, m.ins.b[next]) || right_num(m, next) != 1 { return false }
    let l = m.ins.a[next]
    if m.ins.op[l] != O_PHI() || m.ins.ty[l] != T_I64() || m.ins.blk[l] != head || phi_on(m, l, latch) != next { return false }
    let first = phi_on(m, l, pre)
    if m.ins.op[first] != O_CONST() || m.ins.x[first] != 0 { return false }
    // The head: phis, the mask into its place, the byte of this lane out of it
    let bit = m.ins.a[t]
    if m.ins.op[bit] != O_AND() || m.ins.blk[bit] != head || !is_constant(m, m.ins.b[bit]) || right_num(m, bit) != 1 { return false }
    let load = m.ins.a[bit]
    if m.ins.op[load] != O_LOAD() || m.ins.blk[load] != head || (m.ins.k[load] & 255) != M_U8() || m.ins.b[load] != l { return false }
    let slot = m.ins.a[load]
    if m.ins.op[slot] != O_SLOT() { return false }
    mut store = 0 - 1
    mut v = m.blk.first[head]
    while v != t {
        let op = m.ins.op[v]
        if op == O_STORE() {
            if store >= 0 || m.ins.a[v] != slot || m.ins.b[v] >= 0 || m.ins.x[v] != m.ins.x[load] || (m.ins.k[v] & 15) != M_V() { return false }
            store = v
        } else if v == load { if store < 0 { return false } }
        else if op != O_PHI() && op != O_CONST() && v != bit { return false }
        v = m.ins.nx[v]
    }
    if store < 0 { return false }
    let mask = m.ins.c[store]
    v = m.blk.first[latch]
    while v != u {
        let op = m.ins.op[v]
        if op != O_PHI() && op != O_CONST() && v != next && v != c { return false }
        v = m.ins.nx[v]
    }
    // What the loop hands on is the same behind a lane that is left out
    v = m.blk.first[head]
    while m.ins.op[v] == O_PHI() {
        let w = phi_on(m, v, latch)
        if v != l && w != v {
            if m.ins.op[w] != O_PHI() || m.ins.blk[w] != latch { return false }
            if phi_on(m, w, head) != v { return false }
        }
        v = m.ins.nx[v]
    }
    sk_blocks(m, o, head, latch)
    if sk_in(o, m.ins.blk[mask]) { return false }
    // The number of the lane is asked for in the loop only, and what is behind it only by the loop itself
    o.fl.listed = false
    users_want(o, m)
    mut e = o.fl.uhead.d[l]
    while e >= 0 {
        let w = o.fl.uwho.d[e]
        if !sk_in(o, m.ins.blk[w]) || (m.ins.blk[w] == latch && w != next) || (m.ins.blk[w] == head && w != load) { return false }
        e = o.fl.unext.d[e]
    }
    for q in irange(0, 2) {
        e = o.fl.uhead.d[if q == 0 { next } else { bit }]
        while e >= 0 {
            let w = o.fl.uwho.d[e]
            if w != l && w != c && w != t { return false }
            e = o.fl.unext.d[e]
        }
    }
    e = o.fl.uhead.d[load]
    while e >= 0 {
        if o.fl.uwho.d[e] != bit { return false }
        e = o.fl.unext.d[e]
    }
    mut others = 0
    e = o.fl.uhead.d[slot]
    while e >= 0 {
        if o.fl.uwho.d[e] != load && o.fl.uwho.d[e] != store { others += 1 }
        e = o.fl.unext.d[e]
    }
    let end = m.blk.last[pre]
    let ones = (0x0101010101010101 >> (64 - 8 * n))
    let low = put_in(m, end, O_VEXT(), T_I64(), mask, 0 - 1, 0, 3)
    let start = put_in(m, end, O_AND(), T_I64(), low, put_number(m, end, T_I64(), ones), 0, 0)
    let less = put_in(m, c, O_ADD(), T_I64(), 0 - 1, put_number(m, c, T_I64(), 0 - 1), 0, 0)
    let rest = put_in(m, c, O_AND(), T_I64(), 0 - 1, less, 0, 0)
    let at = m.pool.n
    ints_push(m.pool, pre)
    ints_push(m.pool, start)
    ints_push(m.pool, latch)
    ints_push(m.pool, rest)
    let left = put_in(m, m.blk.first[head], O_PHI(), T_I64(), at, 2, 0, 0)
    m.ins.a[less] = left
    m.ins.a[rest] = left
    let lane = put_in(m, load, O_SHR(), T_I64(), put_in(m, load, O_CTZ(), T_I64(), left, 0 - 1, 0, 0), put_number(m, load, T_I64(), 3), 0, 0)
    e = o.fl.uhead.d[l]
    while e >= 0 {
        let w = o.fl.uwho.d[e]
        for i in irange(0, n_uses(m, w)) { if w != next && w != load && use_at(m, w, i) == l { set_use(m, w, i, lane) } }
        e = o.fl.unext.d[e]
    }
    let left_test = put_in(m, t, O_ICMP(), T_I32(), left, put_number(m, t, T_I64(), 0), 0, C_NE() + (T_I64() << 8))
    m.ins.a[t] = left_test
    let rest_test = put_in(m, u, O_ICMP(), T_I32(), rest, put_number(m, u, T_I64(), 0), 0, C_NE() + (T_I64() << 8))
    m.ins.a[u] = rest_test
    if others == 0 { ins_remove(m, load) ; ins_remove(m, bit) ; ins_remove(m, store) }
    o.fl.listed = false
    return true
}

fn skip_lanes(mut m: Ir, mut o: Opt) -> bool {
    mut any = false
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        if o.g.header.d[b] == b { if sk_loop(m, o, b) { any = true } }
    }
    return any
}
