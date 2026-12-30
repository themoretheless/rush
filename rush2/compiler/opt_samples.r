// A private list repeatedly filled by a pointwise map. If only a sample
// is ever read before the next fill, the other stores are dead. Visit the
// sample read after this fill and the one read just before the next fill.
// Leave all checks of the samples in place, including checked arithmetic.
// No work that could fail or feed a different record may be skipped.

struct Samples {
    r: int, outer: int, pre: int, post: int, latch: int,
    iv: int, next: int, test: int, len: int,
    dst: int, src: int, bytes: int, width: int,
    before: int, after: int
}

// Multiplication by a small positive record size.
fn dm_scale(m: Ir, v: int) -> int {
    if v < 0 || m.ins.ty[v] != T_I64() { return 0 }
    let op = m.ins.op[v]
    if op != O_SHL() && op != O_MUL() || !lp_is_const(m, m.ins.b[v]) { return 0 }
    let k = m.ins.x[m.ins.b[v]]
    if op == O_SHL() { return if k >= 0 && k <= 8 { 1 << k } else { 0 } }
    return if k > 0 && k <= 256 { k } else { 0 }
}

// An access to a field wholly contained in record i of base.
fn dm_index(m: Ir, d: Samples, v: int, base: int) -> int {
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if m.ins.x[v] < 0 || m.ins.x[v] > d.width - lp_mem_size(lp_mem_fmt(m, v)) { return 0 - 1 }
    if a == base && b >= 0 {
        if 1 << lp_mem_scale(m, v) == d.width { return b }
        if lp_mem_scale(m, v) == 0 && dm_scale(m, b) == d.width { return m.ins.a[b] }
    } else if b < 0 && m.ins.op[a] == O_ADD() && m.ins.a[a] == base && dm_scale(m, m.ins.b[a]) == d.width {
        return m.ins.a[m.ins.b[a]]
    }
    return 0 - 1
}

// An unconditional unit-step map. Its sole memory effects are reads
// of src[i] and stores to dst[i] in the latch. A diamond computing the
// value is fine, an extra induction or a checked operation is not.
fn dm_map(m: Ir, mut g: Cfg, mut d: Samples) -> bool {
    let head = g.w.t.head.d[d.r]
    let end = m.blk.last[d.latch]
    if m.ins.op[end] != O_BR() || m.ins.b[end] != head || m.ins.c[end] != d.post { return false }
    d.test = m.ins.a[end]
    if m.ins.op[d.test] != O_ICMP() || m.ins.k[d.test] != C_LT() + (T_I64() << 8) { return false }
    d.next = m.ins.a[d.test]
    d.len = m.ins.b[d.test]
    if lp_varies(g, m, d.outer, d.len) || m.ins.op[d.next] != O_ADD() || !lp_const_is(m, m.ins.b[d.next], 1) { return false }
    d.iv = m.ins.a[d.next]
    if !lp_is_phi(m, d.iv) || m.blk.first[head] != d.iv || lp_is_phi(m, m.ins.nx[d.iv]) { return false }
    if lp_phi_of(m, d.iv, d.latch) != d.next || !lp_const_is(m, lp_phi_of(m, d.iv, d.pre), 0) { return false }
    mut put = m.blk.first[d.latch]
    while put != end && m.ins.op[put] != O_STORE() { put = m.ins.nx[put] }
    if put == end { return false }
    let a = m.ins.a[put]
    d.dst = if m.ins.op[a] == O_ADD() { m.ins.a[a] } else { a }
    if !is_fresh(m, d.dst) || lp_varies(g, m, d.outer, d.dst) { return false }
    let copy = m.ins.nx[d.dst]
    if m.ins.op[copy] != O_MCOPY() || m.ins.a[copy] != d.dst { return false }
    d.src = m.ins.b[copy]
    d.bytes = m.ins.c[copy]
    d.width = dm_scale(m, d.bytes)
    if d.width == 0 || m.ins.a[d.bytes] != d.len { return false }
    for i in irange(0, g.w.t.count.d[d.r]) {
        let b = lp_block(g.w.t, d.r, i)
        mut v = m.blk.first[b]
        while v >= 0 {
            let op = m.ins.op[v]
            if op == O_LOAD() {
                if dm_index(m, d, v, d.src) != d.iv || (m.ins.k[v] & MF_ANY()) != 0 { return false }
            } else if op == O_STORE() {
                if b != d.latch || dm_index(m, d, v, d.dst) != d.iv || (m.ins.k[v] & MF_FREE()) != 0 { return false }
            } else if !(op == O_PHI() || op == O_CONST() || op == O_BR() || op == O_JMP() ||
                       op >= O_ADD() && op <= O_ROR() || op >= O_SMULH() && op <= O_TRUNC() ||
                       op >= O_FADD() && op <= O_FNMA() || op >= O_SITOF() && op <= O_SELECT()) { return false }
            for j in irange(0, n_uses(m, v)) {
                let x = use_at(m, v, j)
                if x == d.next && v != d.iv && v != d.test || x == d.test && v != end { return false }
            }
            v = m.ins.nx[v]
        }
    }
    lp_far_uses(m, g, d.r)
    return g.w.z.n == 0
}

// In particular, a load on another arm of an unswitched loop is not
// a use of the final result. Mark all blocks reachable after the loop.
fn dm_later(m: Ir, mut g: Cfg, outer: int) {
    ints_fill(g.w.b, m.blk.n, 0)
    g.stack.n = 0
    ints_push(g.stack, ve_exit(m, g, outer))
    while g.stack.n > 0 {
        let b = ints_pop(g.stack)
        if g.w.b.d[b] != 0 { continue }
        g.w.b.d[b] = 1
        for i in irange(0, n_succ(m, b)) { ints_push(g.stack, succ_at(m, b, i)) }
    }
}

// The fresh pointer and every derived address must stay private.
// Only the initial copy and the map may write through them.
fn dm_uses(m: Ir, mut g: Cfg, mut d: Samples) -> bool {
    let a = use_at(m, d.dst, 0)
    let b0 = use_at(m, d.dst, 1)
    let raw = if m.ins.op[a] == O_LOAD() { a } else { b0 }
    let more = if raw == a { b0 } else { a }
    if m.ins.op[raw] != O_LOAD() || m.ins.op[more] != O_CALLX() || m.ins.b[more] != 3 { return false }
    if m.ins.a[raw] != use_at(m, more, 0) || m.ins.b[raw] >= 0 || m.ins.x[raw] != 0 { return false }
    let size = use_at(m, more, 1)
    dm_later(m, g, d.outer)
    if g.w.b.d[d.pre] != 0 { return false }
    for i in irange(0, g.order.n) {
        let b = g.order.d[i]
        mut v = m.blk.first[b]
        while v >= 0 {
            let op = m.ins.op[v]
            for j in irange(0, n_uses(m, v)) {
                let x = use_at(m, v, j)
                if x < 0 { continue }
                // Do not overlook a use of the raw allocation on either
                // arm of the region allocator, before the pointer phi.
                if x == more && v != d.dst { return false }
                if x == raw && v != d.dst && !(op == O_ADD() && j == 0 && m.ins.b[v] == size) { return false }
                if x == d.dst && j == 0 && (op == O_ADD() || v == m.ins.nx[d.dst]) { continue }
                if x != d.dst && !(m.ins.op[x] == O_ADD() && m.ins.a[x] == d.dst) { continue }
                if j != 0 || g.w.b.d[b] != 0 { return false }
                if op == O_STORE() && b == d.latch { continue }
                if op != O_LOAD() { return false }
                if !lp_in(g.w.t, b, d.outer) { continue }
                let index = dm_index(m, d, v, d.dst)
                if index < 0 { return false }
                if b == d.pre && (d.before < 0 || d.before == index) { d.before = index }
                else if b == d.post && (d.after < 0 || d.after == index) { d.after = index }
                else { return false }
            }
            v = m.ins.nx[v]
        }
    }
    return d.after >= 0 || d.before >= 0
}

// Predict an index formed from an outer induction and invariant operands.
// Integer RIR operations (including remainder) are total. Only speculate
// on the wrapping part of checked operations. On overflow the original
// check still fails at its original site before a sample could be read.
fn dm_can(m: Ir, g: Cfg, d: Samples, x: int, depth: int) -> bool {
    if x < 0 || m.ins.ty[x] != T_I64() { return false }
    if !lp_varies(g, m, d.outer, x) { return dominates(g, m.ins.blk[x], d.pre) }
    let op = m.ins.op[x]
    if op == O_PHI() && m.ins.blk[x] == g.w.t.head.d[d.outer] {
        let v = lp_phi_of(m, x, d.post)
        if v < 0 || m.ins.op[v] != O_ADD() && m.ins.op[v] != O_SUB() || m.ins.a[v] != x { return false }
        return !lp_varies(g, m, d.outer, m.ins.b[v]) && dominates(g, m.ins.blk[m.ins.b[v]], d.pre)
    }
    if depth <= 0 || !(op >= O_ADD() && op <= O_UREM() || lp_is_checked(op)) { return false }
    let b = m.ins.b[x]
    return !lp_varies(g, m, d.outer, b) && dominates(g, m.ins.blk[b], d.pre) && dm_can(m, g, d, m.ins.a[x], depth - 1)
}

fn dm_at(mut m: Ir, g: Cfg, d: Samples, x: int, future: bool) -> int {
    if !lp_varies(g, m, d.outer, x) { return x }
    if lp_is_phi(m, x) {
        if !future { return x }
        let v = lp_phi_of(m, x, d.post)
        return lp_bin(m, g, m.ins.op[v], T_I64(), x, m.ins.b[v])
    }
    let a = dm_at(m, g, d, m.ins.a[x], future)
    let op = m.ins.op[x]
    return lp_bin(m, g, if lp_is_checked(op) { lp_plain_op(op) } else { op }, T_I64(), a, m.ins.b[x])
}

fn dm_loop(mut m: Ir, mut g: Cfg, r: int) -> bool {
    let t = g.w.t.up.d[r]
    if t < 0 || g.w.t.up.d[t] >= 0 || !lp_is_inner(g.w.t, r) || g.w.t.count.d[r] > 8 { return false }
    let pre = g.w.t.pre.d[r]
    let post = g.w.t.latch.d[t]
    let latch = g.w.t.latch.d[r]
    if pre < 0 || post < 0 || latch < 0 || g.w.t.of.d[pre] != t || n_preds(g, post) != 1 || lp_is_phi(m, m.blk.first[post]) { return false }
    if !lp_one_exit(g, m, r) || !lp_one_exit(g, m, t) || m.ins.op[m.blk.last[post]] != O_BR() { return false }
    mut d = Samples { r: r, outer: t, pre: pre, post: post, latch: latch, iv: 0, next: 0, test: 0, len: 0, dst: 0, src: 0, bytes: 0, width: 0, before: 0 - 1, after: 0 - 1 }
    if (m.blk.facts[g.w.t.head.d[r]] & LF_DONE()) != 0 || !dm_map(m, g, d) || !dm_uses(m, g, d) { return false }
    if d.before >= 0 && !dm_can(m, g, d, d.before, 5) || d.after >= 0 && !dm_can(m, g, d, d.after, 5) { return false }
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[d.test]
    let ty = T_I64()
    let zero = lp_int(m, g, ty, 0)
    let one = lp_int(m, g, ty, 1)
    let now = if d.after >= 0 { dm_at(m, g, d, d.after, false) } else { dm_at(m, g, d, d.before, true) }
    let next = if d.before < 0 || d.after < 0 { now } else { dm_at(m, g, d, d.before, true) }
    // Guard both ranges and both sample indices. Use the complete
    // original loop if the spans could wrap or the buffers overlap.
    let small = lp_cmp(m, g, C_ULT(), d.len, lp_int(m, g, ty, 1 << 48))
    let ab = lp_cmp(m, g, C_UGE(), lp_sub(m, g, d.src, d.dst), d.bytes)
    let ba = lp_cmp(m, g, C_UGE(), lp_sub(m, g, d.dst, d.src), d.bytes)
    let in_range = lp_both(m, g, lp_cmp(m, g, C_ULT(), now, d.len), lp_cmp(m, g, C_ULT(), next, d.len))
    let use = lp_both(m, g, lp_both(m, g, ab, ba), lp_both(m, g, small, in_range))
    let count = lp_select(m, g, lp_cmp(m, g, C_EQ(), now, next), one, lp_int(m, g, ty, 2))
    let limit = lp_select(m, g, use, count, d.len)
    m.ins.b[d.test] = limit
    let original = m.ins.nx[d.iv]
    lp_at(g, original)
    let index = lp_select(m, g, use, lp_select(m, g, lp_cmp(m, g, C_EQ(), d.iv, zero), now, next), d.iv)
    for i in irange(0, g.w.t.count.d[r]) {
        let b = lp_block(g.w.t, r, i)
        mut v = if b == g.w.t.head.d[r] { original } else { m.blk.first[b] }
        while v >= 0 {
            if v != d.next {
                for j in irange(0, n_uses(m, v)) { if use_at(m, v, j) == d.iv { set_use(m, v, j, index) } }
            }
            v = m.ins.nx[v]
        }
    }
    m.blk.facts[g.w.t.head.d[r]] = LF_DONE()
    lp_did(g, LD_SAMPLES())
    lp_facts(g, m)
    return true
}
