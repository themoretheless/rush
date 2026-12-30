// Two rounds of a loop side by side when each of them waits in a loop of its own.
//
//     for each pair { while b != 0 { (a, b) = (b, a % b) } ; sum += a }
//
// The inner loop is a chain of divisions: every one waits for the one before, and the divider could begin another
// meanwhile. The rounds of the outer loop do not wait for each other, so two of them go on in one inner loop:
//
//     pre:    fewer than two rounds = straight to the loop itself
//     both:   what rounds 1 and 2 begin with
//     pair:   one step of each while both go on
//     one:    round 1 alone, if it still goes on
//     end 1:  what round 1 does behind its inner loop
//     two:    round 2 alone, if it still goes on
//     end 2:  the same for round 2, and back
//
// Everything with an effect stands behind the inner loops, so it happens in the old order, and round 1 comes to its end
// as soon as its own steps are done, whatever round 2 does. No step is done that the program does not do.
//
// The loop: a head that may jump over the inner loop, an inner loop of one block, one block behind it. Lists of the pass:
// g.w.a values of the loop, g.w.b and g.w.s what stands for them in rounds 1 and 2; g.w.e what the end of a round
// computes without the inner loop; g.w.h phis of the inner loop, g.w.q those of the end; g.w.x.late a table of values.

struct Twin {
    r: int, inner: int,
    head: int, front: int, body: int, behind: int, last: int,   // front, behind = -1 when they are no blocks of their own
    guarded: bool, cond: int, yes: bool,                        // the test in the head: `cond` is `yes` = the inner loop runs
    go: int, on: bool                                           // the test of the inner loop: `go` is `on` = another step
}

fn TW_STEP() -> int { return 24 }       // most instructions of a step, and of the rest of a round
fn TW_ROUND() -> int { return 40 }

// ---- is it such a loop ---------------------------------------------------------------------------
fn tw_find(mut m: Ir, mut g: Cfg, r: int) -> Twin {
    mut t = Twin { r: 0 - 1, inner: 0 - 1, head: g.w.t.head.d[r], front: 0 - 1, body: 0 - 1, behind: 0 - 1, last: g.w.t.latch.d[r], guarded: false, cond: 0 - 1, yes: true, go: 0 - 1, on: true }
    if g.w.t.pre.d[r] < 0 || t.last < 0 || t.last == t.head || g.w.t.count.d[r] > 5 { return t }
    for i in irange(r + 1, g.w.t.n) {
        if g.w.t.up.d[i] == r {
            if t.inner >= 0 { return t }
            t.inner = i
        }
    }
    if t.inner < 0 { return t }
    t.body = g.w.t.head.d[t.inner]
    let pre = g.w.t.pre.d[t.inner]
    if !lp_is_inner(g.w.t, t.inner) || g.w.t.count.d[t.inner] != 1 || pre < 0 || t.body == t.head || t.body == t.last { return t }
    if !lp_one_exit(g, m, r) || !lp_one_exit(g, m, t.inner) { return t }
    mut blocks = 3
    if pre != t.head {
        if n_preds(g, pre) != 1 || m.ins.op[m.blk.first[pre]] != O_JMP() { return t }
        t.front = pre
        blocks += 1
    }
    let out = ve_exit(m, g, t.inner)
    if out != t.last {
        mut v = m.blk.first[out]
        while lp_is_phi(m, v) { v = m.ins.nx[v] }
        if m.ins.op[v] != O_JMP() || succ_at(m, out, 0) != t.last { return t }
        t.behind = out
        blocks += 1
    }
    if blocks != g.w.t.count.d[r] { return t }
    let h = m.blk.last[t.head]
    if t.front >= 0 {
        if m.ins.op[h] != O_BR() || m.ins.b[h] == m.ins.c[h] || t.behind < 0 { return t }
        t.guarded = true
        t.cond = m.ins.a[h]
        t.yes = m.ins.b[h] == t.front
        if succ_at(m, t.head, 0) != t.last && succ_at(m, t.head, 1) != t.last { return t }
    } else if m.ins.op[h] != O_JMP() || t.behind >= 0 { return t }
    let b = m.blk.last[t.body]
    if m.ins.op[b] != O_BR() { return t }
    t.go = m.ins.a[b]
    t.on = m.ins.b[b] == t.body
    t.r = r
    return t
}

// Operations that keep the one that waits for them waiting while others could begin
fn tw_is_slow(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op >= O_SDIV() && op <= O_UREM() { return !lp_is_const(m, m.ins.b[v]) }
    return op == O_FDIV() || op == O_FSQRT()
}

// One slow operation in a step, and the next step waits for it
fn tw_waits(m: Ir, mut g: Cfg, t: Twin) -> bool {
    mut slow = 0 - 1
    mut n = 0
    mut v = m.blk.first[t.body]
    while v >= 0 {
        if tw_is_slow(m, v) {
            if slow >= 0 { return false }
            slow = v
        }
        if (op_flags(m, v) & OF_VEC()) != 0 { return false }
        if m.ins.op[v] != O_PHI() && m.ins.op[v] != O_CONST() { n += 1 }
        v = m.ins.nx[v]
    }
    if slow < 0 || n > TW_STEP() { return false }
    mut phis = 0
    mut waits = false
    v = m.blk.first[t.body]
    while lp_is_phi(m, v) {
        phis += 1
        un_chain(m, g, t.inner, v)
        if lp_known(g, slow) && tw_feeds(m, g, t, slow) { waits = true }
        v = m.ins.nx[v]
    }
    return waits && phis <= 4
}

// Does the next step need the result of v?
fn tw_feeds(m: Ir, mut g: Cfg, t: Twin, v: int) -> bool {
    lp_copies(g, m)
    lp_is(g, v, 1)
    mut w = m.ins.nx[v]
    while w >= 0 {
        for i in irange(0, n_uses(m, w)) { if lp_known(g, use_at(m, w, i)) { lp_is(g, w, 1) } }
        w = m.ins.nx[w]
    }
    mut p = m.blk.first[t.body]
    while lp_is_phi(m, p) {
        if lp_known(g, lp_phi_of(m, p, t.body)) { return true }
        p = m.ins.nx[p]
    }
    return false
}

// Nothing in front of the inner loops and in them may have an effect or fail: round 2 begins before the end of round 1.
// It may read memory if the end of a round does nothing but compute
fn tw_calm(m: Ir, t: Twin) -> bool {
    let loud = tw_flags(m, t.last)
    let quiet = bor(tw_flags(m, t.head), tw_flags(m, t.body))
    if (quiet & (OF_KEEP() + OF_WRITE() + OF_TRAP())) != 0 { return false }
    return (quiet & OF_READ()) == 0 || (loud & (OF_KEEP() + OF_WRITE() + OF_TRAP())) == 0
}

fn tw_flags(m: Ir, b: int) -> int {
    mut all = 0
    mut v = m.blk.first[b]
    while v != m.blk.last[b] {
        all = bor(all, op_flags(m, v))
        if lp_is_call(m.ins.op[v]) { all = bor(all, OF_KEEP()) }
        v = m.ins.nx[v]
    }
    return all
}

// What the end of a round computes from its beginning alone goes to g.w.e: round 2 may begin with it
fn tw_early(m: Ir, mut g: Cfg, t: Twin) {
    g.w.e.n = 0
    mut v = m.blk.first[t.last]
    while v != m.blk.last[t.last] {
        if !lp_is_phi(m, v) && !lp_is_call(m.ins.op[v]) && (op_flags(m, v) & (OF_KEEP() + OF_READ() + OF_WRITE() + OF_TRAP())) == 0 {
            mut all = true
            for i in irange(0, n_uses(m, v)) { if !tw_is_early(m, g, t, use_at(m, v, i)) { all = false } }
            if all { ints_push(g.w.e, v) }
        }
        v = m.ins.nx[v]
    }
}

fn tw_is_early(m: Ir, g: Cfg, t: Twin, v: int) -> bool {
    if v < 0 { return true }
    return !lp_varies(g, m, t.r, v) || m.ins.blk[v] == t.head || lp_has(g.w.e, v)
}

// Is the state that round 2 begins with known without the inner loop of round 1?
fn tw_apart(m: Ir, g: Cfg, t: Twin) -> bool {
    for i in irange(0, 5) {
        let b = if i == 0 { t.head } else if i == 1 { t.body } else if i == 2 { t.behind } else if i == 3 { t.front } else { t.last }
        mut v = if b < 0 { 0 - 1 } else { m.blk.first[b] }
        while v >= 0 {
            let phi = lp_is_phi(m, v)
            if !(phi && b == t.head) && (phi || b != t.last) {
                for k in irange(0, n_uses(m, v)) {
                    let u = use_at(m, v, k)
                    if lp_is_phi(m, u) { if m.ins.blk[u] == t.head { if !tw_is_early(m, g, t, lp_phi_of(m, u, t.last)) { return false } } }
                }
            }
            v = m.ins.nx[v]
        }
    }
    return true
}

// ---- the new loop --------------------------------------------------------------------------------
fn tw_place(g: Cfg, v: int) -> int {
    for i in irange(0, g.w.a.n) { if g.w.a.d[i] == v { return i } }
    return 0 - 1
}

// What stands for v in round 1 or 2
fn tw_got(g: Cfg, v: int, round: int) -> int {
    let i = tw_place(g, v)
    if i < 0 { return v }
    return if round == 1 { g.w.b.d[i] } else { g.w.s.d[i] }
}

fn tw_is(mut g: Cfg, v: int, round: int, to: int) {
    mut i = tw_place(g, v)
    if i < 0 {
        i = g.w.a.n
        ints_push(g.w.a, v)
        ints_push(g.w.b, v)
        ints_push(g.w.s, v)
    }
    if round == 1 { g.w.b.d[i] = to } else { g.w.s.d[i] = to }
}

fn tw_put(mut m: Ir, b: int, v: int) -> int {
    ins_link_last(m, v, b)
    return v
}

// Copies of the instructions of block `from` go to the end of block b. part: 0 = all, 1 = only those of g.w.e, 2 = the others
fn tw_copy(mut m: Ir, mut g: Cfg, from: int, b: int, round: int, part: int) {
    mut v = m.blk.first[from]
    while v != m.blk.last[from] {
        if !lp_is_phi(m, v) && (part == 0 || lp_has(g.w.e, v) == (part == 1)) {
            let c = lp_twin(m, v)
            for i in irange(0, n_uses(m, c)) {
                let u = use_at(m, c, i)
                if u >= 0 { set_use(m, c, i, tw_got(g, u, round)) }
            }
            tw_put(m, b, c)
            tw_is(g, v, round, c)
        }
        v = m.ins.nx[v]
    }
}

// Condition c, or its opposite, as a number that is not 0 when it holds
fn tw_when(mut m: Ir, b: int, c: int, yes: bool) -> int {
    if yes { return c }
    if m.ins.op[c] == O_ICMP() {
        let k = m.ins.k[c]
        return tw_put(m, b, ins_free(m, O_ICMP(), T_I32(), m.ins.a[c], m.ins.b[c], 0 - 1, 0, lp_not(k & 255) + ((k >> 8) << 8)))
    }
    let none = tw_put(m, b, ins_free(m, O_CONST(), T_I32(), 0 - 1, 0 - 1, 0 - 1, 0, 0))
    return tw_put(m, b, ins_free(m, O_ICMP(), T_I32(), c, none, 0 - 1, 0, C_EQ() + (T_I32() << 8)))
}

// The value of phi v of the last block when the inner loop has run, as the loop itself names it
fn tw_behind(m: Ir, t: Twin, v: int) -> int {
    if t.behind < 0 { return lp_phi_of(m, v, t.body) }
    let x = lp_phi_of(m, v, t.behind)
    return if lp_is_phi(m, x) && m.ins.blk[x] == t.behind { lp_phi_of(m, x, t.body) } else { x }
}

// Tables with a value for each phi of the inner loop (inner = true) or of the last block, in g.w.x.late. They give the place where the table begins
fn tw_table(mut g: Cfg) -> int { return g.w.x.late.n }
fn tw_row(mut g: Cfg, x: int) { ints_push(g.w.x.late, x) }
fn tw_at(g: Cfg, table: int, i: int) -> int { return g.w.x.late.d[table + i] }

// The values that a step hands on, and those that the end of a round gets when it was the last
fn tw_next(m: Ir, mut g: Cfg, t: Twin, round: int) -> int {
    let at = tw_table(g)
    for i in irange(0, g.w.h.n) { tw_row(g, tw_got(g, lp_phi_of(m, g.w.h.d[i], t.body), round)) }
    for i in irange(0, g.w.q.n) { tw_row(g, tw_got(g, tw_behind(m, t, g.w.q.d[i]), round)) }
    return at
}

// The same without a step
fn tw_first(m: Ir, mut g: Cfg, t: Twin, round: int) -> int {
    let at = tw_table(g)
    let pre = if t.front >= 0 { t.front } else { t.head }
    for i in irange(0, g.w.h.n) { tw_row(g, tw_got(g, lp_phi_of(m, g.w.h.d[i], pre), round)) }
    for i in irange(0, g.w.q.n) { tw_row(g, if t.guarded { tw_got(g, lp_phi_of(m, g.w.q.d[i], t.head), round) } else { 0 - 1 }) }
    return at
}

// Phis of block b for the entries first..first + n of tables; the pairs come later
fn tw_phis(mut m: Ir, mut g: Cfg, b: int, first: int, n: int) -> int {
    let at = tw_table(g)
    for i in irange(first, first + n) {
        let old = if i < g.w.h.n { g.w.h.d[i] } else { g.w.q.d[i - g.w.h.n] }
        m.pos = m.ins.pos[old]
        tw_row(g, tw_put(m, b, ins_free(m, O_PHI(), m.ins.ty[old], m.pool.n, 0, 0 - 1, 0, 0)))
    }
    return at
}

fn tw_pairs(mut m: Ir, g: Cfg, phis: int, n: int, from: int, table: int) {
    for i in irange(0, n) { lp_phi_add(m, tw_at(g, phis, i), from, tw_at(g, table, i)) }
}

// Block b does a step of a round whose state is in `phis`; the condition for the next one
fn tw_step(mut m: Ir, mut g: Cfg, t: Twin, b: int, round: int, phis: int) -> int {
    for i in irange(0, g.w.h.n) { tw_is(g, g.w.h.d[i], round, tw_at(g, phis, i)) }
    tw_copy(m, g, t.body, b, round, 0)
    return tw_when(m, b, tw_got(g, t.go, round), t.on)
}

// The loop of pairs behind block `from`: `rounds` is even and not 0. Returns its last block
fn tw_write(mut m: Ir, mut g: Cfg, t: Twin, from: int, rest: int, rounds: int) -> int {
    let both = lp_block_before(m, rest)
    let start = if t.guarded { lp_block_before(m, rest) } else { both }
    let pair = lp_block_before(m, rest)
    let more = lp_block_before(m, rest)
    let to_one = lp_block_before(m, rest)
    let one = lp_block_before(m, rest)
    let end1 = lp_block_before(m, rest)
    let two = lp_block_before(m, rest)
    let end2 = lp_block_before(m, rest)
    let pre = g.w.t.pre.d[t.r]
    let n = g.w.h.n
    let all = n + g.w.q.n
    m.blk.facts[both] = LF_DONE()
    m.blk.facts[pair] = LF_DONE()
    m.blk.facts[one] = LF_DONE()
    m.blk.facts[two] = LF_DONE()
    // both
    let left = lp_phi(m, both, T_I64())
    lp_phi_add(m, left, from, rounds)
    mut p = m.blk.first[t.head]
    while lp_is_phi(m, p) {
        let q = tw_put(m, both, ins_free(m, O_PHI(), m.ins.ty[p], m.pool.n, 0, 0 - 1, 0, 0))
        m.ins.pos[q] = m.ins.pos[p]
        lp_phi_add(m, q, from, lp_phi_of(m, p, pre))
        tw_is(g, p, 1, q)
        p = m.ins.nx[p]
    }
    tw_copy(m, g, t.head, both, 1, 0)
    tw_copy(m, g, t.last, both, 1, 1)
    p = m.blk.first[t.head]
    while lp_is_phi(m, p) {
        let next = lp_phi_of(m, p, t.last)
        tw_is(g, p, 2, if tw_is_early(m, g, t, next) { tw_got(g, next, 1) } else { 0 - 1 })
        p = m.ins.nx[p]
    }
    tw_copy(m, g, t.head, both, 2, 0)
    let first1 = tw_first(m, g, t, 1)
    let first2 = tw_first(m, g, t, 2)
    let begins2 = if t.guarded { tw_when(m, both, tw_got(g, t.cond, 2), t.yes) } else { 0 - 1 }
    if t.guarded {
        lp_branch(m, both, tw_when(m, both, tw_got(g, t.cond, 1), t.yes), start, end1)
        lp_branch(m, start, begins2, pair, to_one)
    } else { lp_jmp(m, both, pair) }
    // pair
    let pair1 = tw_phis(m, g, pair, 0, n)
    let pair2 = tw_phis(m, g, pair, 0, n)
    let go1 = tw_step(m, g, t, pair, 1, pair1)
    let go2 = tw_step(m, g, t, pair, 2, pair2)
    let next1 = tw_next(m, g, t, 1)
    let next2 = tw_next(m, g, t, 2)
    tw_pairs(m, g, pair1, n, start, first1)
    tw_pairs(m, g, pair1, n, more, next1)
    tw_pairs(m, g, pair2, n, start, first2)
    tw_pairs(m, g, pair2, n, more, next2)
    lp_branch(m, pair, go1, more, end1)
    lp_branch(m, more, go2, pair, to_one)
    // one: round 2 is done, and what it leaves waits
    let state1 = tw_phis(m, g, to_one, 0, n)
    let done2 = tw_phis(m, g, to_one, n, g.w.q.n)
    if t.guarded {
        tw_pairs(m, g, state1, n, start, first1)
        tw_pairs(m, g, done2, g.w.q.n, start, first2 + n)
    }
    tw_pairs(m, g, state1, n, more, next1)
    tw_pairs(m, g, done2, g.w.q.n, more, next2 + n)
    let none = tw_put(m, to_one, ins_free(m, O_CONST(), T_I32(), 0 - 1, 0 - 1, 0 - 1, 0, 0))
    lp_jmp(m, to_one, one)
    let alone1 = tw_phis(m, g, one, 0, n)
    let again1 = tw_step(m, g, t, one, 1, alone1)
    let last1 = tw_next(m, g, t, 1)
    tw_pairs(m, g, alone1, n, to_one, state1)
    tw_pairs(m, g, alone1, n, one, last1)
    lp_branch(m, one, again1, one, end1)
    // end 1
    let out1 = tw_phis(m, g, end1, n, g.w.q.n)
    let state2 = tw_phis(m, g, end1, 0, all)
    let goes2 = tw_put(m, end1, ins_free(m, O_PHI(), T_I32(), m.pool.n, 0, 0 - 1, 0, 0))
    if t.guarded {
        tw_pairs(m, g, out1, g.w.q.n, both, first1 + n)
        tw_pairs(m, g, state2, all, both, first2)
        lp_phi_add(m, goes2, both, begins2)
    }
    tw_pairs(m, g, out1, g.w.q.n, pair, next1 + n)
    tw_pairs(m, g, state2, all, pair, next2)
    lp_phi_add(m, goes2, pair, go2)
    tw_pairs(m, g, out1, g.w.q.n, one, last1 + n)
    // Nobody looks at the state of a round that is done
    tw_pairs(m, g, state2, n, one, first2)
    tw_pairs(m, g, state2 + n, g.w.q.n, one, done2)
    lp_phi_add(m, goes2, one, none)
    for i in irange(0, g.w.q.n) { tw_is(g, g.w.q.d[i], 1, tw_at(g, out1, i)) }
    tw_copy(m, g, t.last, end1, 1, 2)
    p = m.blk.first[t.head]
    while lp_is_phi(m, p) {
        tw_is(g, p, 2, tw_got(g, lp_phi_of(m, p, t.last), 1))
        p = m.ins.nx[p]
    }
    lp_branch(m, end1, goes2, two, end2)
    // two
    let alone2 = tw_phis(m, g, two, 0, n)
    let again2 = tw_step(m, g, t, two, 2, alone2)
    let last2 = tw_next(m, g, t, 2)
    tw_pairs(m, g, alone2, n, end1, state2)
    tw_pairs(m, g, alone2, n, two, last2)
    lp_branch(m, two, again2, two, end2)
    // end 2
    let out2 = tw_phis(m, g, end2, n, g.w.q.n)
    tw_pairs(m, g, out2, g.w.q.n, end1, state2 + n)
    tw_pairs(m, g, out2, g.w.q.n, two, last2 + n)
    for i in irange(0, g.w.q.n) { tw_is(g, g.w.q.d[i], 2, tw_at(g, out2, i)) }
    tw_copy(m, g, t.last, end2, 2, 0)
    let by = tw_put(m, end2, ins_free(m, O_CONST(), T_I64(), 0 - 1, 0 - 1, 0 - 1, 0 - 2, 0))
    let now = tw_put(m, end2, ins_free(m, O_ADD(), T_I64(), left, by, 0 - 1, 0, 0))
    let zero = tw_put(m, end2, ins_free(m, O_CONST(), T_I64(), 0 - 1, 0 - 1, 0 - 1, 0, 0))
    let on = tw_put(m, end2, ins_free(m, O_ICMP(), T_I32(), now, zero, 0 - 1, 0, C_NE() + (T_I64() << 8)))
    let out = lp_block_before(m, rest)
    lp_branch(m, end2, on, both, out)
    lp_phi_add(m, left, end2, now)
    p = m.blk.first[t.head]
    while lp_is_phi(m, p) {
        lp_phi_add(m, tw_got(g, p, 1), end2, tw_got(g, lp_phi_of(m, p, t.last), 2))
        p = m.ins.nx[p]
    }
    return out
}

fn tw_loop(mut m: Ir, mut g: Cfg, r: int) -> bool {
    if (m.blk.facts[g.w.t.head.d[r]] & LF_DONE()) != 0 { return false }
    let t = tw_find(m, g, r)
    if t.r < 0 || lp_latch_cond(m, g, r) < 0 { return false }
    let step = lp_size(g, m, t.inner)
    if lp_size(g, m, r) - step > TW_ROUND() || g.w.grown > 1000 || !tw_calm(m, t) || !tw_waits(m, g, t) { return false }
    lp_close(m, g, t.inner)
    lp_close(m, g, r)
    tw_early(m, g, t)
    if !tw_apart(m, g, t) { return false }
    let pre = g.w.t.pre.d[r]
    let latch = t.last
    lp_facts_of(m, g, r)
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[m.blk.last[latch]]
    if !lp_trip(m, g, r) { return false }
    if g.w.v.most < 4 { return false }
    // What lp_trip asks for may use the list
    tw_early(m, g, t)
    let trip = g.w.v.trip
    let rem = twr_shape(m, g, t)
    let width = if rem >= 0 { TWR_WIDTH() } else { 2 }
    let rounds = lp_bin(m, g, O_AND(), T_I64(), trip, lp_int(m, g, T_I64(), 0 - width))
    let ok = lp_cmp(m, g, C_NE(), rounds, lp_int(m, g, T_I64(), 0))
    if lp_const_is(m, ok, 0) { return false }
    g.w.grown += width * lp_size(g, m, r) + width * step
    g.w.a.n = 0
    g.w.b.n = 0
    g.w.s.n = 0
    g.w.h.n = 0
    g.w.q.n = 0
    g.w.x.late.n = 0
    mut p = m.blk.first[t.body]
    while lp_is_phi(m, p) {
        ints_push(g.w.h, p)
        p = m.ins.nx[p]
    }
    p = m.blk.first[t.last]
    while lp_is_phi(m, p) {
        ints_push(g.w.q, p)
        p = m.ins.nx[p]
    }
    // The way into the loop itself: from the front, or from behind the new one
    let rest = lp_block_before(m, t.head)
    let front = lp_block_before(m, rest)
    let out = if rem >= 0 { twr_write(m, g, t, front, rest, rounds, rem) } else { tw_write(m, g, t, front, rest, rounds) }
    lp_jmp(m, front, m.blk.nx[front])
    let exit = ve_exit(m, g, r)
    p = m.blk.first[t.head]
    while lp_is_phi(m, p) {
        let q = tw_put(m, rest, ins_free(m, O_PHI(), m.ins.ty[p], m.pool.n, 0, 0 - 1, 0, 0))
        m.ins.pos[q] = m.ins.pos[p]
        lp_phi_add(m, q, pre, lp_phi_of(m, p, pre))
        lp_phi_add(m, q, out, tw_got(g, lp_phi_of(m, p, latch), 2))
        lp_phi_set(m, p, pre, q)
        p = m.ins.nx[p]
    }
    lp_rename_pred(m, t.head, pre, rest)
    lp_jmp(m, rest, t.head)
    p = m.blk.first[exit]
    while lp_is_phi(m, p) {
        lp_phi_add(m, p, out, tw_got(g, lp_phi_of(m, p, latch), 2))
        p = m.ins.nx[p]
    }
    m.cur = out
    let odd = ir_cmp(m, C_NE(), T_I64(), trip, rounds)
    lp_branch(m, out, odd, rest, exit)
    lp_branch(m, pre, ok, front, rest)
    m.blk.facts[t.head] = bor(m.blk.facts[t.head], LF_DONE())
    lp_did(g, LD_TWIN())
    return true
}

// All loops of the function; the graph is up to date and the loops are in canonical form
fn tw_loops(mut m: Ir, mut g: Cfg, f: int) -> bool {
    mut any = false
    mut r = g.w.t.n - 1
    while r >= 0 {
        if tw_loop(m, g, r) {
            any = true
            lp_tidy(m, g, f)
            lp_canon(m, g, f)
            r = g.w.t.n
        }
        r -= 1
    }
    return any
}
