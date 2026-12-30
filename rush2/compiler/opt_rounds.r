// Repeated walks that add a fixed increment until a value leaves an
// interval. The records are independent. Work on one for several rounds
// at a time, keeping every rounding of the floating multiply-add.
//
//     x = fma(dx, scale, x)
//     if x < low || x > high { dx = -dx ; count += 1 }
//
// A record can have several pairs of fields, with separate bounds and
// scales. A single optional counter can be shared by all the pairs.

struct Ranges {
    outer: int, pre: int, top: int, ticks: int, rounds: int,
    inner: int, head: int, last: int, index: int, len: int,
    width: int, base: int, addr: int, offset: int, count: int,
    updates: Ints, tests: Ints
}

// A zero-based post-tested loop with just the induction at the
// entrance and just its increment and test in the latch.
fn rr_index(m: Ir, g: Cfg, r: int) -> int {
    let pre = g.w.t.pre.d[r]
    let h = g.w.t.head.d[r]
    let b = g.w.t.latch.d[r]
    if pre < 0 || b < 0 || h == b || (m.blk.facts[h] & LF_DONE()) != 0 { return 0 - 1 }
    let i = m.blk.first[h]
    let plus = m.blk.first[b]
    let cond = m.ins.nx[plus]
    let end = m.blk.last[b]
    if !lp_is_phi(m, i) || m.ins.ty[i] != T_I64() || m.ins.b[i] != 2 || !lp_const_is(m, lp_phi_of(m, i, pre), 0) { return 0 - 1 }
    if lp_phi_of(m, i, b) != plus || !hc_is_step(m, plus, i, O_ADD()) { return 0 - 1 }
    if cond < 0 || m.ins.op[cond] != O_ICMP() || m.ins.k[cond] != C_LT() + (T_I64() << 8) || m.ins.a[cond] != plus { return 0 - 1 }
    if m.ins.nx[cond] != end || m.ins.op[end] != O_BR() || m.ins.a[end] != cond || m.ins.b[end] != h { return 0 - 1 }
    if !lp_one_exit(g, m, r) || lp_in(g.w.t, m.ins.c[end], r) { return 0 - 1 }
    return i
}

fn rr_field(m: Ir, p: Ranges, v: int, fmt: int) -> bool {
    if m.ins.a[v] != p.addr || m.ins.b[v] != p.offset || (m.ins.k[v] & 255) != fmt { return false }
    if (m.ins.k[v] & (MF_ANY() + MF_FREE() + MF_RO())) != 0 { return false }
    let off = m.ins.x[v]
    return off >= 0 && off <= p.width - lp_mem_size(fmt)
}

// A write of the computed value back to the exact field it came from.
fn rr_store(m: Ir, p: Ranges, value: int, field: int) -> bool {
    let put = m.ins.nx[value]
    if put < 0 || m.ins.op[put] != O_STORE() || m.ins.c[put] != value { return false }
    return rr_field(m, p, put, lp_mem_fmt(m, field)) && m.ins.x[put] == m.ins.x[field]
}

fn rr_free(m: Ir, p: Ranges, off: int, size: int) -> bool {
    for k in irange(0, p.updates.n) {
        let v = p.updates.d[k]
        let n = lp_mem_size(lp_mem_fmt(m, m.ins.c[v]))
        for i in irange(0, 2) {
            let at = m.ins.x[if i == 0 { m.ins.c[v] } else { m.ins.a[v] }]
            if at + n > off && at < off + size { return false }
        }
    }
    return true
}

// Read two fields, compute their update and write the first field.
// No field may feed another pair, including through partial overlap.
fn rr_update(m: Ir, g: Cfg, mut p: Ranges, x: int) -> bool {
    let d = m.ins.nx[x]
    if d < 0 || m.ins.op[d] != O_LOAD() { return false }
    let v = m.ins.nx[d]
    if v < 0 || m.ins.op[v] != O_FMA() || m.ins.a[v] != d || m.ins.c[v] != x || lp_varies(g, m, p.outer, m.ins.b[v]) { return false }
    let fmt = if m.ins.ty[v] == T_F64() { M_F64() } else { M_F32() }
    if !rr_field(m, p, x, fmt) || !rr_field(m, p, d, fmt) || !rr_store(m, p, v, x) { return false }
    let a = m.ins.x[x]
    let b = m.ins.x[d]
    let n = lp_mem_size(fmt)
    if a + n > b && a < b + n || !rr_free(m, p, a, n) || !rr_free(m, p, b, n) { return false }
    ints_push(p.updates, v)
    return true
}

fn rr_flip(m: Ir, g: Cfg, mut p: Ranges, t: int, d: int) -> bool {
    let b = m.ins.b[t]
    let join = m.ins.c[t]
    if b == join || n_preds(g, b) != 1 || n_preds(g, join) != 2 || !lp_in(g.w.t, b, p.inner) || !lp_in(g.w.t, join, p.inner) { return false }
    let end = m.blk.last[b]
    if m.ins.op[end] != O_JMP() || m.ins.b[end] != join { return false }
    let neg = m.blk.first[b]
    if m.ins.op[neg] != O_FNEG() || m.ins.a[neg] != d || !rr_store(m, p, neg, d) { return false }
    let x = m.ins.nx[m.ins.nx[neg]]
    if x == end { return true }
    if m.ins.op[x] != O_LOAD() || !rr_field(m, p, x, M_I64()) { return false }
    let plus = m.ins.nx[x]
    if m.ins.op[plus] != O_SADDT() || !hc_is_step(m, plus, x, O_SADDT()) || !rr_store(m, p, plus, x) { return false }
    if m.ins.nx[m.ins.nx[plus]] != end { return false }
    if p.count >= 0 { return p.count == m.ins.x[x] }
    p.count = m.ins.x[x]
    return rr_free(m, p, p.count, 8)
}

// Two ordered comparisons of the same updated field, then a short
// conditional block. Bounds must not depend on either induction.
fn rr_test(m: Ir, g: Cfg, mut p: Ranges, a: int, v: int) -> bool {
    if a < 0 || m.ins.op[a] != O_FCMP() || m.ins.a[a] != v || (m.ins.k[a] & 255) != C_LT() { return false }
    let b = m.ins.nx[a]
    if m.ins.op[b] != O_FCMP() || m.ins.a[b] != v || (m.ins.k[b] & 255) != C_GT() { return false }
    if lp_varies(g, m, p.outer, m.ins.b[a]) || lp_varies(g, m, p.outer, m.ins.b[b]) { return false }
    let cond = m.ins.nx[b]
    if m.ins.op[cond] != O_OR() || m.ins.a[cond] != a || m.ins.b[cond] != b { return false }
    let t = m.ins.nx[cond]
    if m.ins.op[t] != O_BR() || m.ins.a[t] != cond || !rr_flip(m, g, p, t, m.ins.a[v]) { return false }
    ints_push(p.tests, t)
    return true
}

fn rr_match(m: Ir, mut g: Cfg, mut p: Ranges) -> bool {
    p.ticks = rr_index(m, g, p.outer)
    if p.ticks < 0 { return false }
    let go = m.ins.nx[p.ticks]
    if m.ins.op[go] != O_JMP() { return false }
    p.head = m.ins.b[go]
    p.inner = g.w.t.of.d[p.head]
    if p.inner <= p.outer || g.w.t.up.d[p.inner] != p.outer || g.w.t.head.d[p.inner] != p.head || g.w.t.pre.d[p.inner] != p.top { return false }
    p.index = rr_index(m, g, p.inner)
    if p.index < 0 { return false }
    p.last = g.w.t.latch.d[p.inner]
    if m.ins.c[m.blk.last[p.last]] != g.w.t.latch.d[p.outer] { return false }
    p.len = lp_latch_right(m, g, p.inner)
    p.rounds = lp_latch_right(m, g, p.outer)
    if lp_varies(g, m, p.outer, p.len) || lp_varies(g, m, p.outer, p.rounds) { return false }
    let offset = m.ins.nx[p.index]
    p.width = dm_scale(m, offset)
    if p.width == 0 || m.ins.a[offset] != p.index { return false }
    mut v = m.ins.nx[offset]
    if m.ins.op[v] == O_ADD() && m.ins.b[v] == offset {
        p.addr = v
        p.base = m.ins.a[v]
        v = m.ins.nx[v]
    } else if m.ins.op[v] == O_LOAD() {
        p.offset = offset
        p.base = m.ins.a[v]
        p.addr = p.base
    } else { return false }
    if lp_varies(g, m, p.outer, p.base) { return false }
    mut valid = false
    for i in irange(0, g.w.v.extents.n) {
        let e = g.w.v.extents.d[i]
        if m.ins.op[e] == O_EXTENT() && m.ins.a[e] == p.base && m.ins.b[e] == p.len && m.ins.x[e] == p.width && dominates(g, m.ins.blk[e], p.pre) { valid = true }
    }
    if !valid { return false }
    while m.ins.op[v] == O_LOAD() {
        if p.updates.n == 4 || !rr_update(m, g, p, v) { return false }
        v = m.ins.nx[m.ins.nx[p.updates.d[p.updates.n - 1]]]
    }
    if p.updates.n == 0 || g.w.t.count.d[p.outer] != 3 + 2 * p.updates.n { return false }
    for k in irange(0, p.updates.n) {
        if !rr_test(m, g, p, v, p.updates.d[k]) { return false }
        v = m.blk.first[m.ins.c[p.tests.d[k]]]
    }
    if v != m.blk.first[p.last] { return false }
    lp_far_uses(m, g, p.outer)
    return g.w.z.n == 0
}

// A checked counter may be shared by all the ranges. Before changing
// any record, prove enough headroom for every remaining increment.
// An extent proves the addresses. The counters may be conditional, so
// only use the comparison masks to choose between the two loops, just
// like the vectoriser's replay guard. Duplicate the last odd item.
fn rr_scan(mut m: Ir, p: Ranges, scan: int, go: int, rest: int, zero: int, room: int) -> int {
    let finish = lp_block_before(m, go)
    m.blk.facts[scan] = LF_DONE()
    let i = hc_phi(m, scan, T_I64(), p.pre, zero)
    m.cur = scan
    let j = ir_bin(m, O_ADD(), T_I64(), i, ir_const(m, T_I64(), 1))
    let last = ir_bin(m, O_SUB(), T_I64(), p.len, ir_const(m, T_I64(), 1))
    let stride = ir_const(m, T_I64(), p.width)
    let off1 = ir_bin(m, O_MUL(), T_I64(), i, stride)
    let off2 = ir_bin(m, O_MUL(), T_I64(), ir_bin(m, O_SMIN(), T_I64(), j, last), stride)
    let a = ir_load(m, T_I64(), p.base, off1, p.count, M_I64() + MF_ANY())
    let b = ir_load(m, T_I64(), p.base, off2, p.count, M_I64() + MF_ANY())
    let pair = sy_op(m, O_VINS(), VC_2D(), sy_op(m, O_VSPLAT(), VC_2D(), a, 0 - 1, 0), b, 1)
    let cap = sy_op(m, O_VSPLAT(), VC_2D(), room, 0 - 1, 0)
    let ok = sy_op(m, O_VCMGE(), VC_2D(), cap, pair, 0)
    let both = emit(m, O_VUMINV(), T_I32(), ok, 0 - 1, 0 - 1, 0, VC_4S())
    ir_br(m, ir_cmp(m, C_EQ(), T_I32(), both, ir_const(m, T_I32(), 0 - 1)), finish, rest)
    m.cur = finish
    let next = ir_bin(m, O_ADD(), T_I64(), j, ir_const(m, T_I64(), 1))
    lp_phi_add(m, i, finish, next)
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), next, p.len), scan, go)
    return finish
}

fn rr_copy(mut m: Ir, mut g: Cfg, v: int) -> int {
    let x = lp_twin(m, v)
    lp_map_uses(m, g, x)
    ins_link_last(m, x, m.cur)
    lp_is(g, v, x)
    return x
}

// Reproduce the original operations for a single record, with their
// checks and sites. The branch targets are local to this copy.
fn rr_replay(mut m: Ir, mut g: Cfg, p: Ranges, cold: int, from: int, next: int, index: int, stride: int) {
    lp_copies(g, m)
    lp_is(g, p.index, index)
    m.blk.facts[cold] = LF_DONE()
    let n = hc_phi(m, cold, T_I64(), from, stride)
    m.cur = cold
    mut v = m.ins.nx[p.index]
    for k in irange(0, p.tests.n) {
        let t = p.tests.d[k]
        let flip = lp_block_before(m, next)
        let join = lp_block_before(m, next)
        while v != t { rr_copy(m, g, v) ; v = m.ins.nx[v] }
        ir_br(m, lp_got(g, m.ins.a[t]), flip, join)
        m.cur = flip
        v = m.blk.first[m.ins.b[t]]
        while !is_term(m, v) { rr_copy(m, g, v) ; v = m.ins.nx[v] }
        ir_jmp(m, join)
        m.cur = join
        v = m.blk.first[m.ins.c[t]]
    }
    let left = ir_bin(m, O_SUB(), T_I64(), n, ir_const(m, T_I64(), 1))
    lp_phi_add(m, n, m.cur, left)
    ir_br(m, ir_cmp(m, C_NE(), T_I64(), left, ir_const(m, T_I64(), 0)), cold, next)
}

// For a fixed increment the rounded update is monotone in its input.
// From the first result on the iterates therefore go in one direction.
// A NaN on that first step stays unordered. A later step cannot first
// create a NaN: an infinite increment either failed on the first step
// or kept its own sign. Keep the original ordered comparisons at both
// ends, including when a bound is unordered.
fn rr_try(mut m: Ir, mut g: Cfg, p: Ranges, n: int, index: int, cold: int, commit: int) {
    lp_copies(g, m)
    lp_is(g, p.index, index)
    mut v = m.ins.nx[p.index]
    let end = m.ins.a[m.ins.a[p.tests.d[0]]]
    while v != end {
        if m.ins.op[v] != O_STORE() { rr_copy(m, g, v) }
        v = m.ins.nx[v]
    }
    mut outside = 0 - 1
    for step in irange(0, n) {
        for k in irange(0, p.updates.n) {
            let r = p.updates.d[k]
            if step > 0 {
                lp_is(g, m.ins.c[r], lp_got(g, r))
                rr_copy(m, g, r)
            }
            if step == 0 || step == n - 1 {
                let cond = m.ins.a[p.tests.d[k]]
                rr_copy(m, g, m.ins.a[cond])
                rr_copy(m, g, m.ins.b[cond])
                let x = rr_copy(m, g, cond)
                outside = if outside < 0 { x } else { ir_bin(m, O_OR(), T_I32(), outside, x) }
            }
        }
    }
    ir_br(m, outside, cold, commit)
    m.cur = commit
    for k in irange(0, p.updates.n) { rr_copy(m, g, m.ins.nx[p.updates.d[k]]) }
}

fn rr_loop(mut m: Ir, mut g: Cfg, r: int) {
    let size = g.w.t.count.d[r]
    if size < 5 || size > 11 || (size & 1) == 0 { return }
    mut p = Ranges { outer: r, pre: g.w.t.pre.d[r], top: g.w.t.head.d[r], ticks: 0, rounds: 0,
        inner: 0, head: 0, last: 0, index: 0, len: 0, width: 0, base: 0, addr: 0, offset: 0 - 1,
        count: 0 - 1, updates: ints_new(4), tests: ints_new(4) }
    if !rr_match(m, g, p) { return }
    let n = 8
    let ty = T_I64()
    lp_at_end(g, m, p.pre)
    m.pos = m.ins.pos[p.index]
    let zero = lp_int(m, g, ty, 0)
    let stride = lp_int(m, g, ty, n)
    let enough = lp_cmp(m, g, C_GT(), p.rounds, stride)
    let small = lp_cmp(m, g, C_LE(), p.rounds, lp_int(m, g, ty, 1 << 40))
    let ok = lp_both(m, g, lp_both(m, g, enough, small), lp_cmp(m, g, C_GT(), p.len, zero))
    if lp_const_is(m, ok, 0) { return }
    // Leave one through n original rounds. Thus even the original
    // loop's exit values are defined in the original blocks.
    let stop = lp_bin(m, g, O_AND(), ty, lp_addi(m, g, p.rounds, 0 - 1), lp_int(m, g, ty, 0 - n))
    let scan = if p.count >= 0 { lp_block_before(m, p.top) } else { 0 - 1 }
    let group = lp_block_before(m, p.top)
    let head = lp_block_before(m, p.top)
    let commit = lp_block_before(m, p.top)
    let cold = lp_block_before(m, p.top)
    let next = lp_block_before(m, p.top)
    let last = lp_block_before(m, p.top)
    let rest = lp_block_before(m, p.top)
    m.blk.facts[p.top] = bor(m.blk.facts[p.top], LF_DONE())
    m.blk.facts[group] = LF_DONE()
    m.blk.facts[head] = LF_DONE()
    let start = hc_phi(m, rest, ty, p.pre, zero)
    mut from = p.pre
    if scan >= 0 {
        let room = lp_sub(m, g, lp_int(m, g, ty, MAX64()), lp_muli(m, g, p.rounds, p.updates.n))
        from = rr_scan(m, p, scan, group, rest, zero, room)
        lp_phi_add(m, start, scan, zero)
    }
    let done = hc_phi(m, group, ty, from, zero)
    m.cur = group
    ir_jmp(m, head)
    let misses = hc_phi(m, head, ty, group, zero)
    let index = hc_phi(m, head, ty, group, zero)
    m.cur = head
    rr_try(m, g, p, n, index, cold, commit)
    ir_jmp(m, next)
    rr_replay(m, g, p, cold, head, next, index, stride)
    // If many records need replay, finish in the ordinary loop.
    // Count only on this edge so keeping a record in range costs no add.
    let replayed = m.cur
    lp_at_end(g, m, replayed)
    let failures = hc_phi(m, next, ty, commit, misses)
    lp_phi_add(m, failures, replayed, lp_addi(m, g, misses, 1))
    lp_phi_add(m, misses, next, failures)
    m.cur = next
    let j = ir_bin(m, O_ADD(), ty, index, ir_const(m, ty, 1))
    lp_phi_add(m, index, next, j)
    ir_br(m, ir_cmp(m, C_LT(), ty, j, p.len), head, last)
    m.cur = last
    let on = ir_bin(m, O_ADD(), ty, done, stride)
    lp_phi_add(m, done, last, on)
    lp_phi_add(m, start, last, on)
    let budget = ir_bin(m, O_SHR(), ty, p.len, ir_const(m, ty, 3))
    let rare = ir_cmp(m, C_LE(), ty, failures, budget)
    let more = ir_cmp(m, C_LT(), ty, on, stop)
    ir_br(m, ir_bin(m, O_AND(), T_I32(), more, rare), group, rest)
    lp_phi_set(m, p.ticks, p.pre, start)
    lp_rename_pred(m, p.top, p.pre, rest)
    m.cur = rest
    ir_jmp(m, p.top)
    lp_branch(m, p.pre, ok, if scan >= 0 { scan } else { group }, rest)
    lp_did(g, LD_ROUNDS())
}
