// Consecutive sends, or a fold that drains a channel. Try one group
// only after the channel has a ring. Keep the entire original path for
// lazy creation, short runs, contention, wait, close and cancellation.
// Each value still takes one cell and goes in the same order.
//
// Only the success path may be replayed and it must be total: there
// cannot be another access, exit, failure or observation between two
// transfers. For sends we leave at least one original iteration to
// handle every loop exit. A receive can end only on the scalar path.
fn CQ_WORDS() -> int { return 128 }      // GROUP_LEN in runtime/arm64/ring.S
fn CQ_MIN() -> int { return 256 }

struct Transfers {
    r: int, head: int, last: int, ready: int, place: int, cap: int, call: int,
    send: bool, word: int, stop: int, iv: int, limit: int,
}

fn cq_test(m: Ir, v: int, cond: int, x: int, k: int) -> bool {
    if v < 0 || m.ins.op[v] != O_ICMP() || m.ins.k[v] != cond + (T_I64() << 8) { return false }
    if m.ins.a[v] != x || !lp_const_is(m, m.ins.b[v], k) { return false }
    let go = m.ins.nx[v]
    return go >= 0 && m.ins.op[go] == O_BR() && m.ins.a[go] == v
}

fn cq_jump(m: Ir, v: int) -> bool { return v >= 0 && m.ins.op[v] == O_JMP() }

// The standard descriptor's fourth field is the address of the
// write-once ring pointer. Require a channel made by this lowering,
// never infer its layout from the name of a function in input IR.
fn cq_ring(m: Ir, g: Cfg, mut q: Transfers) -> bool {
    let end = m.blk.last[q.head]
    if m.ins.op[end] != O_BR() { return false }
    let cmp = m.ins.a[end]
    let p = m.ins.pv[cmp]
    if m.ins.nx[cmp] != end || p < 0 || (!cq_test(m, cmp, C_NE(), p, 0) && !cq_test(m, cmp, C_GT(), p, 0)) || !rc_field(m, p, O_LOAD(), m.ins.a[p], 0) { return false }
    if (m.ins.k[p] & MF_ANY()) != 0 || lp_varies(g, m, q.r, m.ins.a[p]) { return false }
    q.place = p
    q.ready = m.ins.b[end]
    let cold = m.ins.c[end]
    if n_preds(g, q.ready) != 1 || n_preds(g, cold) != 1 || q.ready == cold { return false }
    let go = m.blk.first[q.ready]
    if !cq_jump(m, go) { return false }
    let join = m.ins.b[go]
    if n_preds(g, join) != 2 || !cq_jump(m, m.blk.last[cold]) || m.ins.b[m.blk.last[cold]] != join { return false }
    mut v = m.blk.first[cold]
    let slot = m.ins.a[v]
    if slot < 0 || m.ins.op[v] != O_STORE() || m.ins.op[slot] != O_SLOT() || m.ins.x[slot] != 48 { return false }
    q.cap = m.ins.c[v]
    if lp_varies(g, m, q.r, q.cap) || m.ins.ty[q.cap] != T_I64() { return false }
    if lp_is_const(m, q.cap) {
        let cap = m.ins.x[q.cap]
        if cap < CQ_MIN() || (cap & (cap - 1)) != 0 { return false }
    }
    for i in irange(0, 6) {
        if !rc_field(m, v, O_STORE(), slot, i * 8) || i == 3 && m.ins.c[v] != m.ins.a[p] { return false }
        v = m.ins.nx[v]
    }
    if !lp_has(m.rings, called_fun(m, v)) || m.ins.b[v] != 1 || use_at(m, v, 0) != slot || !cq_jump(m, m.ins.nx[v]) { return false }
    let ring = m.blk.first[join]
    if !lp_is_phi(m, ring) || lp_phi_of(m, ring, q.ready) != p || lp_phi_of(m, ring, cold) != v { return false }
    let call = m.ins.nx[ring]
    if m.ins.op[call] != O_CALLX() || m.ins.b[call] != 3 || m.ins.ty[call] != T_I64() || use_at(m, call, 0) != ring { return false }
    q.call = call
    q.send = name_is(m.names, m.ins.x[call], "rt_ring_put")
    if !q.send && !name_is(m.names, m.ins.x[call], "rt_ring_take") { return false }
    return lp_const_is(m, use_at(m, call, 2), if q.send { 0 } else { 3 })
}

fn cq_put(m: Ir, g: Cfg, mut q: Transfers) -> bool {
    q.word = use_at(m, q.call, 1)
    q.stop = q.place
    let cmp = m.ins.nx[q.call]
    if !cq_test(m, cmp, C_EQ(), q.call, 0) || m.ins.b[m.ins.nx[cmp]] != q.last { return false }
    let end = m.blk.last[q.last]
    if m.ins.op[end] != O_BR() || m.ins.b[end] != q.head { return false }
    let lt = m.ins.a[end]
    if m.ins.op[lt] != O_ICMP() || m.ins.k[lt] != C_LT() + (T_I64() << 8) { return false }
    let next = m.ins.a[lt]
    q.limit = m.ins.b[lt]
    if lp_varies(g, m, q.r, q.limit) || m.ins.op[next] != O_ADD() || !lp_const_is(m, m.ins.b[next], 1) { return false }
    q.iv = m.ins.a[next]
    return lp_is_phi(m, q.iv) && m.ins.blk[q.iv] == q.head && lp_phi_of(m, q.iv, q.last) == next
}

// The receive writes a local word. It cannot be observed anywhere
// except by the load producing this iteration's payload.
fn cq_private(m: Ir, g: Cfg, slot: int, init: int, call: int, read: int) -> bool {
    for k in irange(0, g.order.n) {
        mut v = m.blk.first[g.order.d[k]]
        while v >= 0 {
            if v != init && v != call && v != read {
                for j in irange(0, n_uses(m, v)) {
                    if use_at(m, v, j) == slot { return false }
                }
            }
            v = m.ins.nx[v]
        }
    }
    return true
}

fn cq_take(m: Ir, g: Cfg, mut q: Transfers) -> bool {
    let slot = use_at(m, q.call, 1)
    q.stop = m.ins.pv[q.place]
    if m.ins.op[slot] != O_SLOT() || m.ins.x[slot] != 8 || !rc_field(m, q.stop, O_STORE(), slot, 0) || !lp_const_is(m, m.ins.c[q.stop], 0) { return false }
    let mask = m.ins.nx[q.call]
    if m.ins.op[mask] != O_AND() || m.ins.a[mask] != q.call || !lp_const_is(m, m.ins.b[mask], 2) { return false }
    let cmp = m.ins.nx[mask]
    if !cq_test(m, cmp, C_NE(), mask, 0) { return false }
    let wake = m.blk.first[m.ins.c[m.ins.nx[cmp]]]
    if !cq_test(m, wake, C_NE(), q.call, 0) { return false }
    let read = m.blk.first[m.ins.c[m.ins.nx[wake]]]
    if !rc_field(m, read, O_LOAD(), slot, 0) || !cq_jump(m, m.ins.nx[read]) { return false }
    if !cq_private(m, g, slot, q.stop, q.call, read) { return false }
    // Trace Some(word) through the joins of take_out and recv.
    mut tail = m.ins.nx[read]
    mut tag = 0 - 1
    q.word = read
    for i in irange(0, 2) {
        if !cq_jump(m, tail) { return false }
        let from = m.ins.blk[tail]
        let t = m.blk.first[m.ins.b[tail]]
        if !lp_is_phi(m, t) { return false }
        let w = m.ins.nx[t]
        if !lp_is_phi(m, w) || lp_phi_of(m, w, from) != q.word { return false }
        let prev = lp_phi_of(m, t, from)
        if i == 0 && !lp_const_is(m, prev, 1) || i == 1 && prev != tag { return false }
        tag = t
        q.word = w
        tail = m.ins.nx[w]
    }
    if !cq_test(m, tail, C_EQ(), tag, 1) || m.ins.b[m.ins.nx[tail]] != q.last { return false }
    let end = m.blk.last[q.last]
    return cq_jump(m, end) && m.ins.b[end] == q.head
}

fn cq_allowed(m: Ir, g: Cfg, r: int, v: int) -> bool {
    return v >= 0 && (lp_known(g, v) || !lp_varies(g, m, r, v))
}

fn cq_pure(m: Ir, mut g: Cfg, r: int, start: int, stop: int) -> bool {
    mut v = start
    while v != stop {
        if v < 0 { return false }
        let op = m.ins.op[v]
        if !(op >= O_ADD() && op <= O_ROR() || op >= O_SMULH() && op <= O_TRUNC() || op == O_ICMP() || op == O_SELECT()) { return false }
        if m.ins.ty[v] != T_I64() && m.ins.ty[v] != T_I32() { return false }
        for j in irange(0, n_uses(m, v)) {
            if !cq_allowed(m, g, r, use_at(m, v, j)) { return false }
        }
        lp_is(g, v, v)
        v = m.ins.nx[v]
    }
    return true
}

fn cq_body(m: Ir, mut g: Cfg, q: Transfers) -> bool {
    lp_copies(g, m)
    mut v = m.blk.first[q.head]
    mut n = 0
    while lp_is_phi(m, v) {
        if n >= 8 || m.ins.ty[v] != T_I64() && m.ins.ty[v] != T_I32() { return false }
        lp_is(g, v, v)
        n += 1
        v = m.ins.nx[v]
    }
    if !cq_pure(m, g, q.r, v, q.stop) { return false }
    if q.send {
        if !cq_allowed(m, g, q.r, q.word) { return false }
    } else { lp_is(g, q.word, q.word) }
    if !cq_pure(m, g, q.r, m.blk.first[q.last], m.blk.last[q.last]) { return false }
    v = m.blk.first[q.head]
    while lp_is_phi(m, v) {
        if !cq_allowed(m, g, q.r, lp_phi_of(m, v, q.last)) { return false }
        v = m.ins.nx[v]
    }
    return true
}

fn cq_copy(mut m: Ir, mut g: Cfg, start: int, stop: int) {
    mut v = start
    while v != stop {
        let w = lp_twin(m, v)
        lp_map_uses(m, g, w)
        ins_link_last(m, w, m.cur)
        lp_is(g, v, w)
        v = m.ins.nx[v]
    }
}

fn cq_claim(mut m: Ir, q: Transfers, buf: int) -> int {
    m.pos = m.ins.pos[q.call]
    let at = ints_push(m.pool, q.place)
    ints_push(m.pool, buf)
    let name = if q.send { name_of_str(m.names, "rt_ring_write128") } else { name_of_str(m.names, "rt_ring_read128") }
    return emit(m, O_CALLX(), T_I64(), at, 2, 0 - 1, name, 0)
}

fn cq_group(mut m: Ir, mut g: Cfg, q: Transfers, buf: int) {
    lp_copies(g, m)
    let start = lp_block_before(m, q.ready)
    let bulk = lp_block_before(m, q.ready)
    let done = lp_block_before(m, q.ready)
    lp_turn(m, q.head, q.ready, start)
    m.cur = start
    let zero = ir_const(m, T_I64(), 0)
    let one = ir_const(m, T_I64(), 1)
    let run = ir_const(m, T_I64(), CQ_WORDS())
    let large = ir_cmp(m, C_GE(), T_I64(), q.cap, ir_const(m, T_I64(), CQ_MIN()))
    let mask = ir_bin(m, O_SUB(), T_I64(), q.cap, one)
    let full = ir_cmp(m, C_EQ(), T_I64(), ir_bin(m, O_AND(), T_I64(), q.cap, mask), zero)
    let size_ok = ir_bin(m, O_AND(), T_I32(), large, full)
    // Only hints. An aligned load of RING_SIDES can be stale. Once
    // this side has tried, skip the preparation until a counterpart
    // tries as well. The runtime alone checks ownership of the cells.
    let sides = ir_load(m, T_I64(), q.place, 0 - 1, 288, M_I64())
    let active = ir_cmp(m, C_NE(), T_I64(), sides, if q.send { one } else { ir_const(m, T_I64(), 2) })
    let enough = ir_bin(m, O_AND(), T_I32(), size_ok, active)
    let try_it = lp_block_before(m, bulk)
    ir_br(m, enough, try_it, q.ready)
    m.cur = try_it
    let pos = ir_load(m, T_I64(), q.place, 0 - 1, if q.send { 0 } else { 128 }, M_I64())
    let off = ir_bin(m, O_AND(), T_I64(), pos, ir_const(m, T_I64(), CQ_WORDS() - 1))
    let aligned = ir_cmp(m, C_EQ(), T_I64(), off, zero)
    let from = lp_block_before(m, bulk)
    if q.send {
        let room = ir_cmp(m, C_GT(), T_I64(), q.limit, run)
        let left = ir_bin(m, O_SUB(), T_I64(), q.limit, run)
        let more = ir_cmp(m, C_ULT(), T_I64(), q.iv, left)
        let fits = ir_bin(m, O_AND(), T_I32(), room, more)
        ir_br(m, ir_bin(m, O_AND(), T_I32(), fits, aligned), from, q.ready)
    } else { ir_br(m, aligned, from, q.ready) }
    m.cur = from
    // A successful claim must run all the way to the release. The
    // body check excluded calls, checks and all other memory accesses.
    let address = cq_claim(m, q, buf)
    ir_br(m, ir_cmp(m, C_NE(), T_I64(), address, zero), bulk, q.ready)
    m.cur = bulk
    let i = hc_phi(m, bulk, T_I64(), from, zero)
    mut phis = ints_new(8)
    mut vars = ints_new(8)
    mut v = m.blk.first[q.head]
    while lp_is_phi(m, v) {
        let p = hc_phi(m, bulk, m.ins.ty[v], from, v)
        ints_push(phis, p)
        ints_push(vars, v)
        lp_is(g, v, p)
        v = m.ins.nx[v]
    }
    // Give the scalar simplifier short runs of adjacent values. Read
    // all backedges before changing any mapping, including for swaps.
    let width = if lp_size(g, m, q.r) <= 96 { 4 } else { 1 }
    mut values = ints_new(8)
    for k in irange(0, width) {
        cq_copy(m, g, v, q.stop)
        let fmt = M_I64() + (4 << 4)
        if q.send { ir_store(m, address, i, lp_got(g, q.word), 16 * k, fmt) }
        else { lp_is(g, q.word, ir_load(m, T_I64(), address, i, 16 * k, fmt)) }
        cq_copy(m, g, m.blk.first[q.last], m.blk.last[q.last])
        values.n = 0
        for j in irange(0, vars.n) { ints_push(values, lp_got(g, lp_phi_of(m, vars.d[j], q.last))) }
        for j in irange(0, vars.n) { lp_is(g, vars.d[j], values.d[j]) }
    }
    let next = ir_bin(m, O_ADD(), T_I64(), i, ir_const(m, T_I64(), width))
    lp_phi_add(m, i, bulk, next)
    for j in irange(0, vars.n) {
        lp_phi_add(m, phis.d[j], bulk, values.d[j])
        lp_phi_add(m, vars.d[j], done, values.d[j])
    }
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), next, run), bulk, done)
    m.cur = done
    // The claim returns the first value, 8 bytes after its turn.
    // Publish exactly once, after all values have been written or read.
    let turn = ir_load(m, T_I64(), buf, 0 - 1, 0, M_I64())
    let last = ir_bin(m, O_ADD(), T_I64(), address, ir_const(m, T_I64(), 16 * CQ_WORDS() - 24))
    emit(m, O_ASTORE(), T_NONE(), last, turn, 0 - 1, 0, 0)
    ir_jmp(m, q.head)
}

fn cq_loop(mut m: Ir, mut g: Cfg, f: int, r: int, words: int) -> int {
    if !lp_is_inner(g.w.t, r) || g.w.t.count.d[r] > 32 || g.w.t.pre.d[r] < 0 || g.w.t.latch.d[r] < 0 { return words }
    let h = g.w.t.head.d[r]
    if n_preds(g, h) != 2 || lp_size(g, m, r) > 148 { return words }
    mut q = Transfers { r: r, head: h, last: g.w.t.latch.d[r], ready: 0, place: 0, cap: 0, call: 0,
                        send: false, word: 0, stop: 0, iv: 0, limit: 0 }
    if !cq_ring(m, g, q) { return words }
    if q.send {
        if !cq_put(m, g, q) { return words }
    } else if !cq_take(m, g, q) { return words }
    if !cq_body(m, g, q) { return words }
    m.pos = m.ins.pos[q.call]
    mut buf = words
    if buf < 0 {
        buf = ins_free(m, O_SLOT(), T_I64(), 0 - 1, 0 - 1, 0 - 1, 8, 8)
        ins_link_before(m, buf, m.blk.first[m.fun.first[f]])
    }
    cq_group(m, g, q, buf)
    lp_did(g, LD_CHANNEL())
    return buf
}
