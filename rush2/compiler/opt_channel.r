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
fn CQ_MIN() -> int { return 2 }          // a single slot uses its own protocol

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
        if cap < CQ_MIN() { return false }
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
    let wait = use_at(m, call, 2)
    return lp_const_is(m, wait, 3) || q.send && lp_const_is(m, wait, 0)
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
    // Blocking recv can reach the loop body directly on a zero
    // result. The other edge still owns every wake and slow receive.
    if cq_test(m, mask, C_NE(), q.call, 0) {
        let success = m.ins.c[m.ins.nx[mask]]
        let read = m.blk.first[success]
        if !rc_field(m, read, O_LOAD(), slot, 0) || !cq_jump(m, m.ins.nx[read]) || m.ins.b[m.ins.nx[read]] != q.last { return false }
        if !cq_private(m, g, slot, q.stop, q.call, read) { return false }
        let word = m.blk.first[q.last]
        if !lp_is_phi(m, word) || lp_phi_of(m, word, success) != read { return false }
        q.word = word
        let end = m.blk.last[q.last]
        return cq_jump(m, end) && m.ins.b[end] == q.head
    }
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

// A direct recv already bound the first phi to the word we read.
fn cq_after_read(m: Ir, q: Transfers) -> int {
    let first = m.blk.first[q.last]
    return if !q.send && q.word == first { m.ins.nx[first] } else { first }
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
    if !cq_pure(m, g, q.r, cq_after_read(m, q), m.blk.last[q.last]) { return false }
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

// Bit 62 on a published block, and on the count returned to a
// reader that accepts either width. It is never a position bit.
fn CQ_NARROW() -> int { return 1 << 62 }

fn cq_small(m: Ir, v: int) -> bool {
    return lp_is_const(m, v) && m.ins.x[v] >= 0 && m.ins.x[v] <= 4294967295
}

// Only the upper half of the transmitted word has to be zero.
// Calculations and loop-carried values keep their original width.
fn cq_narrow(m: Ir, w: int) -> bool {
    if m.ins.ty[w] != T_I64() { return false }
    if m.ins.op[w] == O_ZEXT() || cq_small(m, w) { return true }
    let b = m.ins.b[w]
    if m.ins.op[w] == O_AND() { return cq_small(m, m.ins.a[w]) || cq_small(m, b) }
    return m.ins.op[w] == O_SHR() && lp_is_const(m, b) && m.ins.x[b] >= 32 && m.ins.x[b] < 64
}

fn cq_claim(mut m: Ir, q: Transfers, buf: int, run: int, narrow: bool) -> int {
    m.pos = m.ins.pos[q.call]
    let floor = ir_const(m, T_I64(), if narrow { CQ_NARROW() } else { 1 })
    let at = ints_push(m.pool, q.place)
    ints_push(m.pool, buf)
    ints_push(m.pool, floor)
    ints_push(m.pool, run)
    let name = if q.send { name_of_str(m.names, "rt_ring_write_span") } else { name_of_str(m.names, "rt_ring_read_span") }
    return emit(m, O_CALLX(), T_I64(), at, 4, 0 - 1, name, 0)
}

// Only a single wrapping recurrence h = h * scale + word. The
// transfer check already ruled out other effects and early exits.
fn cq_scale(m: Ir, q: Transfers) -> int {
    let bad = 0 - 1
    if q.send || m.ins.ty[q.word] != T_I64() { return bad }
    let p = m.blk.first[q.head]
    if !lp_is_phi(m, p) || lp_is_phi(m, m.ins.nx[p]) || m.ins.ty[p] != T_I64() { return bad }
    let sum = lp_phi_of(m, p, q.last)
    if sum < 0 || m.ins.op[sum] != O_ADD() || m.ins.ty[sum] != T_I64() { return bad }
    mut mul = bad
    if m.ins.a[sum] == q.word { mul = m.ins.b[sum] }
    if m.ins.b[sum] == q.word { mul = m.ins.a[sum] }
    if mul < 0 || m.ins.op[mul] != O_MUL() || m.ins.ty[mul] != T_I64() { return bad }
    let c = if m.ins.a[mul] == p { m.ins.b[mul] } else if m.ins.b[mul] == p { m.ins.a[mul] } else { bad }
    if c < 0 || !lp_is_const(m, c) || m.ins.ty[c] != T_I64() { return bad }
    return c
}

struct ChannelPart { from: int, bulk: int, done: int, address: int, begin: int, run: int, width: int, narrow: bool }

fn cq_load(mut m: Ir, part: ChannelPart, i: int, j: int) -> int {
    if part.narrow {
        let v = ir_load(m, T_I32(), part.address, i, 4 * j, M_I32() + (2 << 4))
        return ir_un(m, O_ZEXT(), T_I64(), v)
    }
    return ir_load(m, T_I64(), part.address, i, 8 * j, M_I64() + (3 << 4))
}

// Each residue modulo the width forms its own polynomial, advanced
// by scale^width. The old accumulator goes into the last lane, so
// joining the lanes in order gives h * scale^run plus the exact
// contribution of this prefix, with every operation modulo 2^64.
fn cq_columns(mut m: Ir, mut g: Cfg, q: Transfers, part: ChannelPart, scale: int) {
    let from = part.from
    let bulk = part.bulk
    let done = part.done
    let run = part.run
    let width = part.width
    let old = m.blk.first[q.head]
    // The initial values on the incoming edge must already exist
    // before entering bulk, even if no later pass hoists constants.
    let zero = part.begin
    let i = hc_phi(m, bulk, T_I64(), from, zero)
    mut phis = ints_new(width)
    mut power = 1
    for j in irange(0, width) {
        let start = if j + 1 == width { old } else { zero }
        let p = hc_phi(m, bulk, T_I64(), from, start)
        ints_push(phis, p)
        power = power * m.ins.x[scale]
    }
    let step = ir_const(m, T_I64(), power)
    mut values = ints_new(width)
    for j in irange(0, width) {
        let x = cq_load(m, part, i, j)
        let prod = ir_bin(m, O_MUL(), T_I64(), phis.d[j], step)
        let sum = ir_bin(m, O_ADD(), T_I64(), prod, x)
        ints_push(values, sum)
        lp_phi_add(m, phis.d[j], bulk, sum)
    }
    let next = ir_bin(m, O_ADD(), T_I64(), i, ir_const(m, T_I64(), width))
    lp_phi_add(m, i, bulk, next)
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), next, run), bulk, done)
    m.cur = done
    mut h = values.d[0]
    for j in irange(1, width) {
        h = ir_bin(m, O_MUL(), T_I64(), h, scale)
        h = ir_bin(m, O_ADD(), T_I64(), h, values.d[j])
    }
    lp_is(g, old, h)
}

// General transfers keep the scalar dependencies of the original loop.
fn cq_values(mut m: Ir, mut g: Cfg, q: Transfers, part: ChannelPart) {
    let from = part.from
    let bulk = part.bulk
    let done = part.done
    let address = part.address
    let run = part.run
    let begin = part.begin
    let width = part.width
    let i = hc_phi(m, bulk, T_I64(), from, begin)
    mut phis = ints_new(8)
    mut vars = ints_new(8)
    mut v = m.blk.first[q.head]
    while lp_is_phi(m, v) {
        let p = hc_phi(m, bulk, m.ins.ty[v], from, lp_got(g, v))
        ints_push(phis, p)
        ints_push(vars, v)
        lp_is(g, v, p)
        v = m.ins.nx[v]
    }
    // Give the scalar simplifier short runs of adjacent values. Read
    // all backedges before changing any mapping, including for swaps.
    mut values = ints_new(8)
    for k in irange(0, width) {
        cq_copy(m, g, v, q.stop)
        if q.send {
            let word = lp_got(g, q.word)
            if part.narrow {
                ir_store(m, address, i, ir_un(m, O_TRUNC(), T_I32(), word), 4 * k, M_I32() + (2 << 4))
            } else { ir_store(m, address, i, word, 8 * k, M_I64() + (3 << 4)) }
        } else { lp_is(g, q.word, cq_load(m, part, i, k)) }
        cq_copy(m, g, cq_after_read(m, q), m.blk.last[q.last])
        values.n = 0
        for j in irange(0, vars.n) { ints_push(values, lp_got(g, lp_phi_of(m, vars.d[j], q.last))) }
        for j in irange(0, vars.n) { lp_is(g, vars.d[j], values.d[j]) }
    }
    let next = ir_bin(m, O_ADD(), T_I64(), i, ir_const(m, T_I64(), width))
    lp_phi_add(m, i, bulk, next)
    for j in irange(0, vars.n) {
        lp_phi_add(m, phis.d[j], bulk, values.d[j])
        lp_is(g, vars.d[j], values.d[j])
    }
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), next, run), bulk, done)
    m.cur = done
}

fn cq_group(mut m: Ir, mut g: Cfg, q: Transfers, buf: int) {
    lp_copies(g, m)
    let start = lp_block_before(m, q.ready)
    lp_turn(m, q.head, q.ready, start)
    m.cur = start
    let zero = ir_const(m, T_I64(), 0)
    let one = ir_const(m, T_I64(), 1)
    let large = ir_cmp(m, C_GE(), T_I64(), q.cap, ir_const(m, T_I64(), CQ_MIN()))
    // Only hints. An aligned load of RING_SIDES can be stale. Once
    // this side has tried, skip the preparation until a counterpart
    // tries as well. The runtime alone checks ownership of the cells.
    let sides = ir_load(m, T_I64(), q.place, 0 - 1, 288, M_I64())
    let active = ir_cmp(m, C_NE(), T_I64(), sides, if q.send { one } else { ir_const(m, T_I64(), 2) })
    let enough = ir_bin(m, O_AND(), T_I32(), large, active)
    let try_it = lp_block_before(m, q.ready)
    ir_br(m, enough, try_it, q.ready)
    m.cur = try_it
    // The true block length belongs to the ring. It may have been
    // created through a copy of the channel with another capacity.
    // Send at most limit - iv - 1, leaving the last iteration intact.
    mut maximum = ir_const(m, T_I64(), 2 * CQ_WORDS() - 1)
    if q.send {
        let room = ir_cmp(m, C_GT(), T_I64(), q.limit, one)
        let more = ir_cmp(m, C_ULT(), T_I64(), q.iv, q.limit)
        let from = lp_block_before(m, q.ready)
        ir_br(m, ir_bin(m, O_AND(), T_I32(), room, more), from, q.ready)
        m.cur = from
        let left = ir_bin(m, O_SUB(), T_I64(), q.limit, q.iv)
        maximum = ir_bin(m, O_SUB(), T_I64(), left, one)
    }
    // A successful claim must run all the way to the release. The
    // body check excluded calls, checks and all other memory accesses.
    let scale = cq_scale(m, q)
    let width = if scale >= 0 || lp_size(g, m, q.r) <= 96 { 4 } else { 1 }
    let narrow = !q.send || cq_narrow(m, q.word)
    let base = cq_claim(m, q, buf, maximum, narrow)
    let setup = lp_block_before(m, q.ready)
    ir_br(m, ir_cmp(m, C_NE(), T_I64(), base, zero), setup, q.ready)
    m.cur = setup
    let words = ir_load(m, T_I64(), buf, 0 - 1, 8, M_I64())
    let claim = ChannelClaim { buf: buf, base: base, scale: scale, width: width }
    if !q.send {
        let small = lp_block_before(m, q.ready)
        let wide = lp_block_before(m, q.ready)
        let mark = ir_const(m, T_I64(), CQ_NARROW())
        ir_br(m, ir_cmp(m, C_GE(), T_I64(), words, mark), small, wide)
        m.cur = small
        let run = ir_bin(m, O_SUB(), T_I64(), words, mark)
        cq_run(m, g, q, claim, run, true)
        lp_copies(g, m)
        m.cur = wide
    }
    cq_run(m, g, q, claim, words, q.send && narrow)
}

struct ChannelClaim { buf: int, base: int, scale: int, width: int }

fn cq_run(mut m: Ir, mut g: Cfg, q: Transfers, claim: ChannelClaim, run: int, narrow: bool) {
    let buf = claim.buf
    let base = claim.base
    let scale = claim.scale
    let width = claim.width
    let setup = m.cur
    let bulk = lp_block_before(m, q.ready)
    let done = lp_block_before(m, q.ready)
    let zero = ir_const(m, T_I64(), 0)
    mut address = base
    if narrow {
        let delta = ir_bin(m, O_SHL(), T_I64(), run, ir_const(m, T_I64(), 2))
        address = ir_bin(m, O_ADD(), T_I64(), base, delta)
    }
    let body = if width > 1 { ir_bin(m, O_AND(), T_I64(), run, ir_const(m, T_I64(), 0 - width)) } else { run }
    ir_br(m, ir_cmp(m, C_NE(), T_I64(), body, zero), bulk, done)
    m.cur = bulk
    let join = lp_block_before(m, done)
    let part = ChannelPart { from: setup, bulk: bulk, done: join, address: address, begin: zero, run: body, width: width, narrow: narrow }
    if scale >= 0 { cq_columns(m, g, q, part, scale) }
    else { cq_values(m, g, q, part) }

    ir_jmp(m, done)
    m.cur = done
    mut p = m.blk.first[q.head]
    while lp_is_phi(m, p) {
        let v = hc_phi(m, done, m.ins.ty[p], setup, p)
        lp_phi_add(m, v, join, lp_got(g, p))
        lp_is(g, p, v)
        p = m.ins.nx[p]
    }

    // Finish a partial group under the same claim, using the
    // original scalar operations for fewer than width words.
    if width > 1 {
        let tail = lp_block_before(m, q.ready)
        // The tail holds at most three words. Keep it scalar.
        m.blk.facts[tail] = LF_DONE()
        let end = lp_block_before(m, q.ready)
        mut saved = ints_new(8)
        mut v = m.blk.first[q.head]
        while lp_is_phi(m, v) {
            ints_push(saved, lp_got(g, v))
            v = m.ins.nx[v]
        }
        ir_br(m, ir_cmp(m, C_LT(), T_I64(), body, run), tail, end)
        m.cur = tail
        cq_values(m, g, q, ChannelPart { from: done, bulk: tail, done: end, address: address, begin: body, run: run, width: 1, narrow: narrow })
        v = m.blk.first[q.head]
        for j in irange(0, saved.n) {
            let p = hc_phi(m, end, m.ins.ty[v], done, saved.d[j])
            lp_phi_add(m, p, tail, lp_got(g, v))
            lp_is(g, v, p)
            v = m.ins.nx[v]
        }
    }
    mut phi = m.blk.first[q.head]
    while lp_is_phi(m, phi) {
        lp_phi_add(m, phi, m.cur, lp_got(g, phi))
        phi = m.ins.nx[phi]
    }
    // The release turn always precedes the full-width payload area.
    // Publish exactly once, after all values have been written or read.
    mut turn = ir_load(m, T_I64(), buf, 0 - 1, 0, M_I64())
    if q.send && narrow { turn = ir_bin(m, O_OR(), T_I64(), turn, ir_const(m, T_I64(), CQ_NARROW())) }
    let last = ir_bin(m, O_ADD(), T_I64(), base, ir_const(m, T_I64(), 0 - 8))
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
        buf = ins_free(m, O_SLOT(), T_I64(), 0 - 1, 0 - 1, 0 - 1, 16, 8)
        ins_link_before(m, buf, m.blk.first[m.fun.first[f]])
    }
    cq_group(m, g, q, buf)
    lp_did(g, LD_CHANNEL())
    return buf
}
