// A private chain built by pushing to the front, then reversed and
// consumed by a single fold. The fold sees exactly the values produced,
// in creation order. Compute both together, batching reservations inside
// each existing chunk. Keep both allocation sites and checks: a region
// must still grow, or run out of memory, at the same point.

struct ChainBuild {
    pre: int, head: int, last: int, slot: int, room: int, limit: int,
    bump: int, more: int, node: int, data: int, link: int, prior: int,
    test: int, post: int, after: int, next: int
}

struct ChainFold {
    head: int, prior: int, value: int, init: int, start: int,
    step: int, test: int, join: int, result: int
}

fn ch_new(g: Cfg, r: int) -> ChainBuild {
    return ChainBuild { pre: g.w.t.pre.d[r], head: g.w.t.head.d[r], last: g.w.t.latch.d[r],
        slot: 0, room: 0, limit: 0, bump: 0, more: 0, node: 0, data: 0, link: 0, prior: 0,
        test: 0, post: 0, after: 0, next: 0 }
}

fn ch_jump(m: Ir, g: Cfg, b: int) -> int {
    let v = m.blk.first[b]
    if n_preds(g, b) != 1 || m.ins.op[v] != O_JMP() { return 0 - 1 }
    return m.ins.b[v]
}

fn ch_phi(m: Ir, v: int, b: int, from: int, x: int) -> bool {
    return lp_is_phi(m, v) && m.ins.blk[v] == b && m.ins.b[v] == 2 && lp_phi_of(m, v, from) == x
}

fn ch_null(m: Ir, v: int, x: int) -> bool {
    return v >= 0 && m.ins.op[v] == O_ICMP() && m.ins.k[v] == C_EQ() + (T_I64() << 8) && m.ins.a[v] == x && lp_const_is(m, m.ins.b[v], 0)
}

// Match both arms of mem_alloc, followed by two word stores and the
// back edge. The new head is tested for None before the next traversal.
fn ch_build(m: Ir, g: Cfg, mut p: ChainBuild, rev: bool) -> bool {
    if p.pre < 0 || p.last < 0 || p.head == p.last { return false }
    let br = m.blk.last[p.head]
    if m.ins.op[br] != O_BR() { return false }
    let fast = m.ins.b[br]
    let slow = m.ins.c[br]
    if n_preds(g, fast) != 1 || n_preds(g, slow) != 1 || n_preds(g, p.last) != 2 { return false }
    p.more = m.blk.first[slow]
    if !rc_more(m, p.more) || !lp_const_is(m, use_at(m, p.more, 1), 16) { return false }
    p.slot = use_at(m, p.more, 0)
    if m.ins.op[p.slot] != O_SLOT() || m.ins.x[p.slot] != 48 { return false }
    let cmp = m.ins.a[br]
    if m.ins.pv[br] != cmp || m.ins.op[cmp] != O_ICMP() || m.ins.k[cmp] != C_ULT() + (T_I64() << 8) { return false }
    let end = m.ins.a[cmp]
    if m.ins.pv[cmp] != end || m.ins.op[end] != O_ADD() || !lp_const_is(m, m.ins.b[end], 16) { return false }
    p.room = m.ins.a[end]
    p.limit = m.ins.b[cmp]
    if m.ins.pv[end] != p.limit || m.ins.pv[p.limit] != p.room { return false }
    if !rc_field(m, p.room, O_LOAD(), p.slot, 0) || !rc_field(m, p.limit, O_LOAD(), p.slot, 8) { return false }
    p.bump = m.blk.first[fast]
    if !rc_field(m, p.bump, O_STORE(), p.slot, 0) || m.ins.c[p.bump] != end { return false }
    let j = m.ins.nx[p.bump]
    let k = m.ins.nx[p.more]
    if m.ins.op[j] != O_JMP() || m.ins.op[k] != O_JMP() || m.ins.b[j] != p.last || m.ins.b[k] != p.last { return false }
    p.node = m.blk.first[p.last]
    if !ch_phi(m, p.node, p.last, fast, p.room) || lp_phi_of(m, p.node, slow) != p.more { return false }
    p.data = m.ins.nx[p.node]
    if !rc_field(m, p.data, O_STORE(), p.node, 0) { return false }
    p.link = m.ins.nx[p.data]
    if !rc_field(m, p.link, O_STORE(), p.node, 8) { return false }
    p.prior = m.ins.c[p.link]
    if !ch_phi(m, p.prior, p.head, p.last, p.node) || !lp_const_is(m, lp_phi_of(m, p.prior, p.pre), 0) { return false }
    let tail = m.blk.last[p.last]
    if m.ins.op[tail] != O_BR() { return false }
    p.test = m.ins.a[tail]
    if m.ins.pv[tail] != p.test || m.ins.op[p.test] != O_ICMP() { return false }
    if (if rev { m.ins.c[tail] } else { m.ins.b[tail] }) != p.head { return false }
    p.post = if rev { m.ins.b[tail] } else { m.ins.c[tail] }
    let empty = m.blk.first[p.post]
    if n_preds(g, p.post) != 1 || !ch_null(m, empty, p.node) { return false }
    let gate = m.ins.nx[empty]
    if m.ins.op[gate] != O_BR() || m.ins.a[gate] != empty { return false }
    p.after = m.ins.c[gate]
    p.next = ch_jump(m, g, p.after)
    return p.next >= 0
}

fn ch_binary(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    return op >= O_ADD() && op <= O_ROR() && m.ins.ty[v] == T_I64()
}

// Unit count from zero. The exit count is exactly the number of nodes,
// including when the loop was entered for only one iteration.
fn ch_count(m: Ir, p: ChainBuild) -> bool {
    if m.ins.k[p.test] != C_LT() + (T_I64() << 8) { return false }
    let step = m.ins.a[p.test]
    if m.ins.nx[p.link] != step || m.ins.nx[step] != p.test || m.ins.op[step] != O_ADD() || !lp_const_is(m, m.ins.b[step], 1) { return false }
    let i = m.ins.a[step]
    if !ch_phi(m, i, p.head, p.last, step) || !lp_const_is(m, lp_phi_of(m, i, p.pre), 0) { return false }
    mut v = m.blk.first[p.head]
    while v != p.room {
        if !lp_is_phi(m, v) && !ch_binary(m, v) { return false }
        v = m.ins.nx[v]
    }
    return true
}

fn ch_reverse(m: Ir, g: Cfg, p: ChainBuild, q: ChainBuild) -> bool {
    if p.after != q.pre || p.slot != q.slot || m.ins.nx[q.link] != q.test { return false }
    let value = m.ins.c[q.data]
    let next = m.ins.a[q.test]
    if !ch_null(m, q.test, next) || m.ins.nx[value] != next || m.ins.nx[next] != q.room { return false }
    let cursor = m.ins.a[value]
    if !rc_field(m, value, O_LOAD(), cursor, 0) || !rc_field(m, next, O_LOAD(), cursor, 8) { return false }
    if !ch_phi(m, cursor, q.head, q.pre, p.node) || lp_phi_of(m, cursor, q.last) != next { return false }
    if m.blk.first[q.head] != q.prior || m.ins.nx[q.prior] != cursor || m.ins.nx[cursor] != value { return false }
    return g.w.x.uses.d[cursor] == 2 && g.w.x.uses.d[next] == 2 && g.w.x.uses.d[value] == 1 && g.w.x.uses.d[q.test] == 1
}

// Only the fold result crosses the last loop's exit. All operands that
// are not local to the fold must be available before construction.
fn ch_walk(m: Ir, g: Cfg, p: ChainBuild, q: ChainBuild, mut a: ChainFold) -> bool {
    a.head = q.next
    let last = m.blk.last[a.head]
    if m.ins.op[last] != O_BR() || m.ins.c[last] != a.head || n_preds(g, a.head) != 2 { return false }
    let out = m.ins.b[last]
    a.join = ch_jump(m, g, out)
    if a.join < 0 || m.ins.b[m.blk.last[q.post]] != a.join { return false }
    let cursor = m.blk.first[a.head]
    if !ch_phi(m, cursor, a.head, q.after, q.node) { return false }
    a.prior = m.ins.nx[cursor]
    if !lp_is_phi(m, a.prior) || m.ins.ty[a.prior] != T_I64() { return false }
    a.init = lp_phi_of(m, a.prior, q.after)
    if a.init < 0 || !dominates(g, m.ins.blk[a.init], p.pre) { return false }
    a.value = m.ins.nx[a.prior]
    if !rc_field(m, a.value, O_LOAD(), cursor, 0) { return false }
    let next = m.ins.nx[a.value]
    if !rc_field(m, next, O_LOAD(), cursor, 8) || lp_phi_of(m, cursor, a.head) != next { return false }
    a.test = m.ins.a[last]
    if !ch_null(m, a.test, next) || m.ins.pv[last] != a.test || g.w.x.uses.d[next] != 2 || g.w.x.uses.d[cursor] != 2 { return false }
    a.start = m.ins.nx[next]
    a.step = lp_phi_of(m, a.prior, a.head)
    if a.step != m.ins.pv[a.test] { return false }
    a.result = 0 - 1
    mut pick = m.blk.first[a.join]
    while lp_is_phi(m, pick) {
        let x = lp_phi_of(m, pick, out)
        if x == a.step {
            if a.result >= 0 { return false }
            a.result = pick
        } else if x != lp_phi_of(m, pick, q.post) { return false }
        pick = m.ins.nx[pick]
    }
    if a.result < 0 { return false }
    mut v = a.start
    while v != a.test {
        if !ch_binary(m, v) { return false }
        for i in irange(0, 2) {
            let x = use_at(m, v, i)
            let b = m.ins.blk[x]
            if b != a.head && !dominates(g, b, p.pre) { return false }
        }
        v = m.ins.nx[v]
    }
    return a.start != a.test
}

fn ch_private(m: Ir, g: Cfg, p: ChainBuild) -> bool {
    // The address is stored as the next link, tested, and handed to
    // one cursor. No other user can see these fields.
    let end = m.ins.nx[p.limit]
    return g.w.x.uses.d[p.room] == 2 && g.w.x.uses.d[p.limit] == 1 && g.w.x.uses.d[end] == 2 &&
        g.w.x.uses.d[m.ins.nx[end]] == 1 && g.w.x.uses.d[p.more] == 1 && g.w.x.uses.d[p.node] == 5 && g.w.x.uses.d[p.prior] == 1
}

fn ch_slot(m: Ir, g: Cfg, p: ChainBuild, q: ChainBuild, v: int) -> bool {
    if v == p.room || v == p.limit || v == p.more || v == p.bump { return true }
    if v == q.room || v == q.limit || v == q.more || v == q.bump { return true }
    if m.ins.op[v] == O_CALLX() && m.ins.b[v] == 1 {
        return name_is(m.names, m.ins.x[v], "rt_region_reset") || name_is(m.names, m.ins.x[v], "rt_region_free")
    }
    if rc_field(m, v, O_LOAD(), p.slot, 16) && g.w.x.uses.d[v] == 1 {
        let c = m.ins.nx[v]
        return m.ins.op[c] == O_ICMP() && m.ins.a[c] == v && lp_const_is(m, m.ins.b[c], 0)
    }
    return false
}

fn ch_closed(m: Ir, g: Cfg, p: ChainBuild, q: ChainBuild, a: ChainFold) -> bool {
    mut init = 0
    for i in irange(0, g.order.n) {
        let b = g.order.d[i]
        mut v = m.blk.first[b]
        while v >= 0 {
            for j in irange(0, n_uses(m, v)) {
                let x = use_at(m, v, j)
                if x < 0 { continue }
                if b != a.head && m.ins.blk[x] == a.head && (x != a.step || v != a.result) { return false }
                if x == p.slot && !ch_slot(m, g, p, q, v) {
                    let k = m.ins.x[v]
                    if k < 0 || k > 40 || k % 8 != 0 || !rc_field(m, v, O_STORE(), p.slot, k) { return false }
                    if !lp_const_is(m, m.ins.c[v], 0) || !dominates(g, b, p.pre) { return false }
                    init = bor(init, 1 << (k / 8))
                }
            }
            v = m.ins.nx[v]
        }
    }
    return init == 63
}

// Memory limits can count resident pages. Keep the same pages live
// as the original node stores, including the last partial page.
fn ch_touch(mut m: Ir, g: Cfg, addr: int, offset: int) {
    let zero = lp_int(m, g, T_I64(), 0)
    lp_put(m, g, ins_free(m, O_STORE(), T_NONE(), addr, 0 - 1, zero, offset, M_I64()))
}

// Group only the consecutive bumps in the existing chunk. The fast
// condition is strict (free + 16 < limit), so the final byte cannot
// be handed out here. Every call to rt_region_more stays in place.
fn ch_bumps(mut m: Ir, mut g: Cfg, p: ChainBuild, left: int) -> int {
    lp_at(g, p.bump)
    let room = lp_addi(m, g, lp_sub(m, g, p.limit, p.room), 0 - 1)
    let shift = lp_int(m, g, T_I64(), 4)
    let slots = lp_bin(m, g, O_SHR(), T_I64(), room, shift)
    let room_left = lp_bin(m, g, O_UMIN(), T_I64(), slots, left)
    let take = lp_bin(m, g, O_UMIN(), T_I64(), room_left, lp_int(m, g, T_I64(), 4096 / 16))
    let size = lp_bin(m, g, O_SHL(), T_I64(), take, shift)
    let end = lp_add(m, g, p.room, size)
    m.ins.c[p.bump] = end
    ch_touch(m, g, p.room, 0)
    ch_touch(m, g, end, 0 - 8)
    let n = hc_phi(m, p.last, T_I64(), m.ins.blk[p.bump], take)
    lp_at_end(g, m, m.ins.blk[p.more])
    ch_touch(m, g, p.more, 0)
    lp_phi_add(m, n, m.ins.blk[p.more], lp_int(m, g, T_I64(), 1))
    return n
}

// The producer contains only non-trapping arithmetic. Reserve
// its slots first, at the same site and up to each chunk boundary, then
// run its computation together with the fold in a single tight loop.
fn ch_producer(mut m: Ir, mut g: Cfg, p: ChainBuild) {
    let body = lp_block_before(m, p.post)
    let step = m.ins.a[p.test]
    mut v = m.blk.first[p.head]
    while v != p.room {
        let next = m.ins.nx[v]
        ins_unlink(m, v)
        ins_link_last(m, v, body)
        v = next
    }
    lp_rename_pred(m, body, p.last, body)
    lp_rename_pred(m, body, p.pre, p.last)
    v = step
    while v >= 0 {
        let next = m.ins.nx[v]
        ins_unlink(m, v)
        ins_link_last(m, v, body)
        v = next
    }
    m.ins.b[m.blk.last[body]] = body
    lp_at_end(g, m, p.pre)
    let count = lp_bin(m, g, O_SMAX(), T_I64(), m.ins.b[p.test], m.ins.b[step])
    let left = hc_phi(m, p.head, T_I64(), p.pre, count)
    let taken = ch_bumps(m, g, p, left)
    lp_jmp(m, p.last, body)
    lp_at_end(g, m, p.last)
    let rest = lp_sub(m, g, left, taken)
    lp_phi_add(m, left, p.last, rest)
    lp_branch(m, p.last, lp_cmp(m, g, C_EQ(), left, taken), body, p.head)
}

fn ch_apply(mut m: Ir, mut g: Cfg, p: ChainBuild, q: ChainBuild, a: ChainFold) {
    lp_copies(g, m)
    let sum = hc_phi(m, p.head, T_I64(), p.pre, a.init)
    lp_is(g, a.prior, sum)
    lp_is(g, a.value, m.ins.c[p.data])
    lp_at_end(g, m, p.last)
    mut v = a.start
    while v != a.test {
        let n = lp_twin(m, v)
        lp_map_uses(m, g, n)
        lp_is(g, v, lp_put(m, g, n))
        v = m.ins.nx[v]
    }
    let total = lp_got(g, a.step)
    lp_phi_add(m, sum, p.last, total)
    // The reverse still reserves one slot per input node.
    let left = hc_phi(m, q.head, T_I64(), q.pre, m.ins.a[p.test])
    let taken = ch_bumps(m, g, q, left)
    lp_at_end(g, m, q.last)
    let rest = lp_sub(m, g, left, taken)
    lp_phi_add(m, left, q.last, rest)
    let finished = lp_cmp(m, g, C_EQ(), rest, m.ins.b[q.test])
    m.ins.a[m.blk.last[q.last]] = finished
    let value = m.ins.c[q.data]
    let next = m.ins.a[q.test]
    let cursor = m.ins.a[value]
    ins_remove(m, p.data)
    ins_remove(m, p.link)
    ins_remove(m, p.prior)
    ins_remove(m, q.data)
    ins_remove(m, q.link)
    ins_remove(m, q.prior)
    ins_remove(m, q.test)
    ins_remove(m, value)
    ins_remove(m, next)
    ins_remove(m, cursor)
    lp_phi_set(m, a.result, q.post, total)
    lp_cut_edge(m, q.after, q.post)
    ins_remove(m, m.blk.last[q.post])
    lp_jmp(m, q.post, a.join)
    ch_producer(m, g, p)
    lp_did(g, LD_CHAIN())
}

fn ch_loop(mut m: Ir, mut g: Cfg, r: int) -> bool {
    if g.w.t.count.d[r] != 4 || g.w.t.pre.d[r] < 0 || g.w.t.latch.d[r] < 0 { return false }
    mut p = ch_new(g, r)
    if !ch_build(m, g, p, false) || !ch_count(m, p) { return false }
    if !dominates(g, m.ins.blk[m.ins.b[p.test]], p.pre) { return false }
    let second = g.w.t.of.d[p.next]
    if second < 0 || g.w.t.count.d[second] != 4 || g.w.t.head.d[second] != p.next || second == r { return false }
    mut q = ch_new(g, second)
    if !ch_build(m, g, q, true) { return false }
    lp_count_uses(m, g)
    if !ch_private(m, g, p) || !ch_private(m, g, q) || !ch_reverse(m, g, p, q) { return false }
    mut a = ChainFold { head: 0, prior: 0, value: 0, init: 0, start: 0, step: 0, test: 0, join: 0, result: 0 }
    if !ch_walk(m, g, p, q, a) || !ch_closed(m, g, p, q, a) { return false }
    ch_apply(m, g, p, q, a)
    return true
}
