// Repeated searches over a short table of records. A filter may have two
// walks: find the first result, then fold the rest. The first test often
// rules out most rows. Pack the part that depends only on the row once,
// evaluate the test in pairs and reuse its bit set for the two walks.
// The actual candidates are still visited in order by the original code.

struct RecordScan {
    r: int, pre: int, head: int, last: int, index: int, step: int, len: int,
    cond: int, skip: bool, width: int, base: int, offset: int, addr: int, expr: Ints
}

struct RecordTable {
    r: int, pre: int, top: int, bound: int, limit: int, cold: int, padded: int, length: int,
    slots: Ints, fixed: Ints, columns: Ints, tests: Ints, negative: Ints
}

fn rf_new(g: Cfg, r: int) -> RecordScan {
    return RecordScan { r: r, pre: g.w.t.pre.d[r], head: g.w.t.head.d[r], last: g.w.t.latch.d[r],
        index: 0, step: 0, len: 0, cond: 0, skip: true, width: 0, base: 0, offset: 0, addr: 0, expr: ints_new(20) }
}

// A rejected row goes straight to the increment and the back-edge test.
// The values of the reduction must be unchanged on this edge.
fn rf_skip(m: Ir, g: Cfg, p: RecordScan, reject: int) -> bool {
    mut from = p.head
    if reject != p.last {
        let j = m.blk.last[reject]
        if m.blk.first[reject] != j || m.ins.op[j] != O_JMP() || m.ins.b[j] != p.last { return false }
        from = reject
    }
    let test = m.ins.a[m.blk.last[p.last]]
    mut v = m.blk.first[p.last]
    while lp_is_phi(m, v) { v = m.ins.nx[v] }
    if v == p.step { v = m.ins.nx[v] }
    if v != test || m.ins.nx[v] != m.blk.last[p.last] { return false }
    v = m.blk.first[p.head]
    while lp_is_phi(m, v) {
        if m.ins.b[v] != 2 { return false }
        let x = lp_phi_of(m, v, p.last)
        if v != p.index && x != v {
            if !lp_is_phi(m, x) || m.ins.blk[x] != p.last || lp_phi_of(m, x, from) != v { return false }
        }
        v = m.ins.nx[v]
    }
    return true
}

// Only the index may change the result of the test during one walk.
// In particular it cannot depend on the result chosen so far.
fn rf_scan(m: Ir, g: Cfg, mut p: RecordScan) -> bool {
    if p.pre < 0 || p.last < 0 || p.head == p.last || lp_latch_cond(m, g, p.r) != C_LT() { return false }
    p.step = lp_latch_left(m, g, p.r)
    p.len = lp_latch_right(m, g, p.r)
    if m.ins.op[p.step] != O_ADD() || !lp_const_is(m, m.ins.b[p.step], 1) { return false }
    p.index = m.ins.a[p.step]
    if !lp_is_phi(m, p.index) || m.ins.blk[p.index] != p.head || lp_phi_of(m, p.index, p.last) != p.step { return false }
    let t = m.blk.last[p.head]
    if m.ins.op[t] != O_BR() || m.ins.b[t] == m.ins.c[t] { return false }
    p.skip = rf_skip(m, g, p, m.ins.b[t])
    if !p.skip && !rf_skip(m, g, p, m.ins.c[t]) { return false }
    p.cond = m.ins.a[t]
    if m.ins.op[p.cond] != O_FCMP() || (m.ins.k[p.cond] >> 8) != T_F64() || (m.ins.k[p.cond] & 255) > C_GE() { return false }
    if m.ins.nx[p.cond] != t { return false }
    mut v = m.blk.first[p.head]
    while lp_is_phi(m, v) { v = m.ins.nx[v] }
    p.offset = v
    p.width = dm_scale(m, v)
    if p.width < 16 || p.width > 64 || m.ins.a[v] != p.index { return false }
    p.addr = m.ins.nx[v]
    if m.ins.op[p.addr] != O_ADD() || m.ins.b[p.addr] != p.offset { return false }
    p.base = m.ins.a[p.addr]
    v = m.ins.nx[p.addr]
    while v != t {
        let op = m.ins.op[v]
        if v == p.step { v = m.ins.nx[v] ; continue }
        if op == O_LOAD() {
            if m.ins.ty[v] != T_F64() || (m.ins.k[v] & 255) != M_F64() || (m.ins.k[v] & MF_ANY()) != 0 { return false }
            if m.ins.a[v] != p.addr || m.ins.b[v] >= 0 || m.ins.x[v] < 0 || m.ins.x[v] > p.width - 8 { return false }
            ints_push(p.expr, v)
        } else {
            if v != p.cond && (m.ins.ty[v] != T_F64() || op < O_FADD() || op > O_FNMA()) { return false }
            for j in irange(0, n_uses(m, v)) {
                let x = use_at(m, v, j)
                if lp_varies(g, m, p.r, x) && !lp_has(p.expr, x) { return false }
            }
            ints_push(p.expr, v)
        }
        if p.expr.n > 32 { return false }
        v = m.ins.nx[v]
    }
    return p.expr.n >= 5
}

// The second search starts at the successor of a real hit, only when
// this index is still below the length. Compare both expressions in SSA.
fn rf_same(m: Ir, mut g: Cfg, p: RecordScan, q: RecordScan) -> bool {
    if p.base != q.base || p.len != q.len || p.width != q.width || p.skip != q.skip || p.expr.n != q.expr.n { return false }
    if lp_phi_of(m, q.index, q.pre) != p.step || n_preds(g, q.pre) != 1 || !dominates(g, p.head, q.pre) { return false }
    let t = m.blk.last[pred_at(g, q.pre, 0)]
    if m.ins.op[t] != O_BR() || m.ins.b[t] != q.pre || m.ins.c[t] == q.pre { return false }
    let c = m.ins.a[t]
    if m.ins.op[c] != O_ICMP() || m.ins.k[c] != C_LT() + (T_I64() << 8) || m.ins.a[c] != p.step || m.ins.b[c] != p.len { return false }
    lp_copies(g, m)
    lp_is(g, p.addr, q.addr)
    for i in irange(0, p.expr.n) {
        let a = p.expr.d[i]
        let b = q.expr.d[i]
        if m.ins.op[a] != m.ins.op[b] || m.ins.k[a] != m.ins.k[b] || m.ins.x[a] != m.ins.x[b] { return false }
        for j in irange(0, n_uses(m, a)) {
            if lp_got(g, use_at(m, a, j)) != use_at(m, b, j) { return false }
        }
        lp_is(g, a, b)
    }
    return true
}

// A periodic branch (for example a flush of reduction lanes) is dead
// until the first nonzero multiple of the period. Limit the fast path
// accordingly. No call on any path we can take may change the table.
fn rf_cold(m: Ir, g: Cfg, mut d: RecordTable, i: int) -> int {
    let t = m.blk.last[d.top]
    if m.ins.op[t] != O_BR() || m.ins.b[t] == m.ins.c[t] || n_preds(g, m.ins.b[t]) != 1 { return 0 - 1 }
    let test = m.ins.a[t]
    if m.ins.op[test] != O_AND() { return 0 - 1 }
    let a = m.ins.a[test]
    let b = m.ins.b[test]
    if m.ins.op[b] != O_ICMP() || m.ins.k[b] != C_NE() + (T_I64() << 8) || m.ins.a[b] != i || !lp_const_is(m, m.ins.b[b], 0) { return 0 - 1 }
    if m.ins.op[a] != O_ICMP() || m.ins.k[a] != C_EQ() + (T_I64() << 8) || !lp_const_is(m, m.ins.b[a], 0) { return 0 - 1 }
    let mask = m.ins.a[a]
    if m.ins.op[mask] != O_AND() || m.ins.a[mask] != i || !lp_is_const(m, m.ins.b[mask]) { return 0 - 1 }
    let x = m.ins.x[m.ins.b[mask]]
    if x < 31 || x >= 1 << 30 || (x & (x + 1)) != 0 { return 0 - 1 }
    d.limit = x + 1
    return m.ins.b[t]
}

// Stores must be wholly within a stack slot. Test the separation of
// each such slot from the table at entry to the versioned loop.
fn rf_store(m: Ir, mut d: RecordTable, v: int) -> bool {
    let slot = m.ins.a[v]
    if m.ins.op[slot] != O_SLOT() || m.ins.x[v] < 0 || m.ins.x[v] >= m.ins.x[slot] { return false }
    let index = m.ins.b[v]
    mut end = lp_mem_size(lp_mem_fmt(m, v))
    if index >= 0 {
        if m.ins.op[index] != O_AND() { return false }
        let k = m.ins.b[index]
        mut mask = 0 - 1
        if lp_is_const(m, k) { mask = m.ins.x[k] }
        if m.ins.op[k] == O_SELECT() && lp_is_const(m, m.ins.b[k]) && lp_is_const(m, m.ins.c[k]) {
            mask = bor(m.ins.x[m.ins.b[k]], m.ins.x[m.ins.c[k]])
        }
        if mask < 0 || mask > 65535 { return false }
        end += mask << lp_mem_scale(m, v)
    }
    if end > m.ins.x[slot] - m.ins.x[v] { return false }
    if !lp_has(d.slots, slot) { ints_push(d.slots, slot) }
    return d.slots.n <= 4
}

// Unswitching a loop can leave a second test of the branch that
// supplied the length. Do not generate another version on a path
// where that same choice supplied a table too short to pack.
fn rf_short(m: Ir, g: Cfg, pre: int, len: int) -> bool {
    if !lp_is_phi(m, len) || m.ins.b[len] != 2 { return false }
    let join = m.ins.blk[len]
    for i in irange(0, 2) {
        let v = use_at(m, len, i)
        let edge = m.blk.last[lp_phi_from(m, len, i)]
        if !lp_is_const(m, v) || m.ins.x[v] >= 8 || m.ins.op[edge] != O_BR() { continue }
        let yes = m.ins.b[edge] == join
        mut b = pre
        while b != join && g.num.d[b] > 0 {
            if n_preds(g, b) == 1 {
                let t = m.blk.last[pred_at(g, b, 0)]
                if m.ins.op[t] == O_BR() && m.ins.a[t] == m.ins.a[edge] && (m.ins.b[t] == b) == yes { return true }
            }
            b = g.order.d[g.idom.d[g.num.d[b]]]
        }
    }
    return false
}

fn rf_table(m: Ir, g: Cfg, mut d: RecordTable, p: RecordScan) -> bool {
    if d.pre < 0 || g.w.t.latch.d[d.r] < 0 || lp_latch_cond(m, g, d.r) != C_LT() || !lp_one_exit(g, m, d.r) { return false }
    let next = lp_latch_left(m, g, d.r)
    if m.ins.op[next] != O_ADD() || !lp_const_is(m, m.ins.b[next], 1) { return false }
    let tick = m.ins.a[next]
    if !lp_is_phi(m, tick) || m.ins.blk[tick] != d.top || m.ins.b[tick] != 2 { return false }
    if !lp_const_is(m, lp_phi_of(m, tick, d.pre), 0) || lp_phi_of(m, tick, g.w.t.latch.d[d.r]) != next { return false }
    d.bound = lp_latch_right(m, g, d.r)
    if lp_varies(g, m, d.r, p.base) || lp_varies(g, m, d.r, p.len) { return false }
    for i in irange(0, g.w.v.extents.n) {
        let e = g.w.v.extents.d[i]
        if m.ins.op[e] == O_EXTENT() && m.ins.a[e] == p.base && m.ins.x[e] == p.width && dominates(g, m.ins.blk[e], d.pre) {
            d.length = m.ins.b[e]
            if d.length == p.len { break }
        }
    }
    if d.length < 0 || rf_short(m, g, d.pre, d.length) { return false }
    d.cold = rf_cold(m, g, d, tick)
    for i in irange(0, g.w.t.count.d[d.r]) {
        let b = lp_block(g.w.t, d.r, i)
        if b == d.cold { continue }
        mut v = m.blk.first[b]
        while v >= 0 {
            if (lp_effect(m, v) & EF_WRITES()) != 0 || m.ins.op[v] == O_STORE() && !rf_store(m, d, v) { return false }
            v = m.ins.nx[v]
        }
    }
    // A column holds a record-dependent expression used by the
    // varying part. No reassociation or change of precision.
    for i in irange(0, p.expr.n) {
        let v = p.expr.d[i]
        mut fixed = v != p.cond
        if m.ins.op[v] != O_LOAD() {
            for j in irange(0, n_uses(m, v)) {
                let a = use_at(m, v, j)
                if lp_varies(g, m, d.r, a) && !lp_has(d.fixed, a) { fixed = false }
            }
        }
        if fixed { ints_push(d.fixed, v) } else {
            if v != p.cond { ints_push(d.tests, v) }
            for j in irange(0, n_uses(m, v)) {
                let a = use_at(m, v, j)
                if lp_has(d.fixed, a) && !lp_has(d.columns, a) { ints_push(d.columns, a) }
            }
        }
    }
    // A subtrahend used only as c in a*b-c can be negated when
    // packing. The vector multiply-add still rounds exactly once.
    for i in irange(0, d.columns.n) {
        let c = d.columns.d[i]
        mut only = true
        for j in irange(0, d.tests.n + 1) {
            let v = if j < d.tests.n { d.tests.d[j] } else { p.cond }
            for k in irange(0, n_uses(m, v)) {
                if use_at(m, v, k) == c && (k != 2 || m.ins.op[v] != O_FMS()) { only = false }
            }
        }
        if only { ints_push(d.negative, c) }
    }
    return d.columns.n > 0 && d.columns.n <= 4 && d.tests.n <= 12
}

// Compute the columns once for the whole batch of searches.
fn rf_pack(mut m: Ir, mut g: Cfg, d: RecordTable, p: RecordScan, table: int, pack: int, zero: int, mut ranges: FilterBounds) {
    lp_copies(g, m)
    m.cur = pack
    m.blk.facts[pack] = LF_DONE()
    let i = hc_phi(m, pack, T_I64(), d.pre, zero)
    mut start = 0 - 1
    if ranges.on {
        ranges.pack = pack
        lp_at_end(g, m, d.pre)
        start = hc_phi(m, pack, T_I32(), d.pre, lp_int(m, g, T_I32(), 1))
        ranges.valid = start
    }
    // Repeat the last row in unused lanes. Their bits are cleared
    // before either search and no load goes past the table.
    let last = ir_bin(m, O_SUB(), T_I64(), p.len, ir_const(m, T_I64(), 1))
    lp_is(g, p.index, ir_bin(m, O_UMIN(), T_I64(), i, last))
    rr_copy(m, g, p.offset)
    rr_copy(m, g, p.addr)
    for k in irange(0, d.fixed.n) { rr_copy(m, g, d.fixed.d[k]) }
    for k in irange(0, d.columns.n) {
        mut val = lp_got(g, d.columns.d[k])
        if lp_has(d.negative, d.columns.d[k]) { val = ir_un(m, O_FNEG(), T_F64(), val) }
        if ranges.on { ranges.valid = rb_check(m, ranges.valid, val) }
        ir_store(m, table, i, val, k * 512, M_F64() + (3 << 4))
    }
    let next = ir_bin(m, O_ADD(), T_I64(), i, ir_const(m, T_I64(), 1))
    lp_phi_add(m, i, pack, next)
    if ranges.on { lp_phi_add(m, start, pack, ranges.valid) }
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), next, d.padded), pack, d.top)
    lp_rename_pred(m, d.top, d.pre, pack)
}

// Accumulate the comparison bits from high to low. The low and
// high lanes carry disjoint bits. Ignore the high padding bits.
fn rf_bits(mut m: Ir, mut g: Cfg, d: RecordTable, p: RecordScan, table: int, zero: int, valid: int, mut ranges: FilterBounds) -> int {
    ins_remove(m, m.blk.last[p.pre])
    let init = if ranges.on { rb_start(m, g, d, p, ranges, zero) } else { p.pre }
    let body = lp_block_before(m, p.head)
    let done = lp_block_before(m, p.head)
    m.blk.facts[body] = LF_DONE()
    m.cur = init
    let hi = hc_phi(m, body, T_I64(), init, d.padded)
    let bits = hc_phi(m, body, T_I64(), init, zero)
    m.cur = body
    let eight = ir_const(m, T_I64(), 8)
    let i = ir_bin(m, O_SUB(), T_I64(), hi, eight)
    let at = ir_bin(m, O_ADD(), T_I64(), table, ir_bin(m, O_SHL(), T_I64(), i, ir_const(m, T_I64(), 3)))
    lp_at_end(g, m, d.pre)
    // One bit per halfword, in increasing record order.
    let a = lp_int(m, g, T_I64(), 0x0008000400020001)
    let b = lp_int(m, g, T_I64(), 0x0080004000200010)
    let first = lp_put(m, g, ins_free(m, O_VSPLAT(), T_V(), a, 0 - 1, 0 - 1, 0, VC_2D()))
    let weights = lp_put(m, g, ins_free(m, O_VINS(), T_V(), first, b, 0 - 1, 1, VC_2D()))
    mut pairs = ints_new(4)
    lp_copies(g, m)
    for k in irange(0, 4) {
        m.cur = body
        for j in irange(0, d.columns.n) {
            lp_is(g, d.columns.d[j], ir_load(m, T_V(), at, 0 - 1, 512 * j + 16 * k, M_V()))
        }
        if ranges.on { rb_pair(m, g, d, ranges) } else {
            for j in irange(0, d.tests.n) {
                let v = d.tests.d[j]
                if m.ins.op[v] == O_FMS() && lp_has(d.negative, m.ins.c[v]) {
                    let a = ec_arg(m, g, init, m.ins.a[v])
                    let b = ec_arg(m, g, init, m.ins.b[v])
                    lp_is(g, v, emit(m, O_VFMA(), T_V(), a, b, lp_got(g, m.ins.c[v]), 0, VC_2D()))
                } else { lp_is(g, v, ec_real(m, g, init, v)) }
            }
        }
        ints_push(pairs, ec_test(m, g, init, p.cond, true))
    }
    let low = sy_op(m, O_VUZP1(), VC_4S(), pairs.d[0], pairs.d[1], 0)
    let high = sy_op(m, O_VUZP1(), VC_4S(), pairs.d[2], pairs.d[3], 0)
    let masks = sy_op(m, O_VUZP1(), VC_8H(), low, high, 0)
    let flags = sy_op(m, O_VAND(), VC_16B(), masks, weights, 0)
    let total = emit(m, O_VADDV(), T_I32(), flags, 0 - 1, 0 - 1, 0, VC_8H())
    let byte = ir_un(m, O_ZEXT(), T_I64(), total)
    let all = ir_bin(m, O_OR(), T_I64(), ir_bin(m, O_SHL(), T_I64(), bits, eight), byte)
    lp_phi_add(m, hi, body, i)
    lp_phi_add(m, bits, body, all)
    ir_br(m, ir_cmp(m, C_NE(), T_I64(), i, zero), body, done)
    lp_jmp(m, init, body)
    m.cur = done
    // Negate the actual mask, never an ordered floating comparison.
    let candidates = if p.skip { ir_bin(m, O_XOR(), T_I64(), all, ir_const(m, T_I64(), 0 - 1)) } else { all }
    mut good = ir_bin(m, O_AND(), T_I64(), candidates, valid)
    if ranges.on {
        let safe = emit(m, O_SELECT(), T_I64(), ranges.valid, good, valid, 0, 0)
        good = rb_ready(m, g, d, p, ranges, init, safe, zero)
    }
    ir_jmp(m, p.head)
    lp_rename_pred(m, p.head, p.pre, m.cur)
    return good
}

// On a miss nothing from the search escapes. From the fold only
// completed accumulators may escape, never the last row or its index.
fn rf_result(m: Ir, p: RecordScan, pre: int, x: int) -> int {
    if !lp_is_phi(m, x) || m.ins.blk[x] != p.last { return 0 - 1 }
    mut v = m.blk.first[p.head]
    while lp_is_phi(m, v) {
        if lp_phi_of(m, v, p.last) == x { return lp_phi_of(m, v, pre) }
        v = m.ins.nx[v]
    }
    return 0 - 1
}

fn rf_live(m: Ir, g: Cfg, p: RecordScan, q: RecordScan) -> bool {
    let post = ve_exit(m, g, q.r)
    if n_preds(g, post) != 1 || lp_is_phi(m, m.blk.first[post]) || !lp_one_exit(g, m, q.r) { return false }
    // With one walk, the fold itself starts at zero.
    let two = p.r != q.r
    mut hit = 0 - 1
    if two {
        let miss = ve_exit(m, g, p.r)
        hit = pred_at(g, q.pre, 0)
        if n_preds(g, miss) != 1 || hit == miss || lp_in(g.w.t, hit, p.r) || lp_is_phi(m, m.blk.first[miss]) { return false }
        for j in irange(0, n_preds(g, hit)) {
            let b = pred_at(g, hit, j)
            if b == p.last || !lp_in(g.w.t, b, p.r) { return false }
        }
    }
    for i in irange(0, g.order.n) {
        let b = g.order.d[i]
        let fold = lp_in(g.w.t, b, q.r)
        if two && lp_in(g.w.t, b, p.r) { continue }
        mut v = m.blk.first[b]
        while v >= 0 {
            for j in irange(0, n_uses(m, v)) {
                let x = use_at(m, v, j)
                if two && lp_varies(g, m, p.r, x) && b != hit {
                    let from = if lp_is_phi(m, v) { lp_phi_from(m, v, j) } else { b }
                    if !dominates(g, hit, from) { return false }
                }
                if !fold && lp_varies(g, m, q.r, x) && rf_result(m, q, q.pre, x) < 0 { return false }
            }
            v = m.ins.nx[v]
        }
    }
    return true
}

// Consume the lowest set bit once. An empty set goes straight to the
// miss edge or returns the initial values of the fold.
fn rf_advance(mut m: Ir, mut g: Cfg, p: RecordScan, pre: int, first: int, zero: int, exact: bool) -> int {
    let post = ve_exit(m, g, p.r)
    mut v = m.blk.first[post]
    while lp_is_phi(m, v) {
        lp_phi_add(m, v, pre, rf_result(m, p, pre, lp_phi_of(m, v, p.last)))
        v = m.ins.nx[v]
    }
    lp_at_end(g, m, pre)
    lp_branch(m, pre, lp_cmp(m, g, C_NE(), first, zero), p.head, post)
    let live = hc_phi(m, p.head, T_I64(), pre, first)
    ins_unlink(m, p.index)
    m.ins.op[p.index] = O_CTZ()
    m.ins.a[p.index] = live
    m.ins.b[p.index] = 0 - 1
    ins_link_before(m, p.index, p.offset)
    lp_at(g, p.offset)
    let next = lp_bin(m, g, O_AND(), T_I64(), live, lp_addi(m, g, live, 0 - 1))
    lp_phi_add(m, live, p.last, next)
    let t = m.blk.last[p.last]
    lp_at(g, t)
    let cc = if m.ins.b[t] == p.head { C_NE() } else { C_EQ() }
    let again = lp_cmp(m, g, cc, next, zero)
    m.ins.a[t] = again
    if !exact { return next }
    let branch = m.blk.last[p.head]
    if p.skip { lp_settle_branch(m, p.head, m.ins.c[branch], m.ins.b[branch]) }
    else { lp_settle_branch(m, p.head, m.ins.b[branch], m.ins.c[branch]) }
    return next
}

// The mask costs more than it saves if most rows go on to the fold.
// Use it as a hint only. Switch at a completed outer iteration and
// pass exactly its carried values to the original loop.
fn rf_dense(mut m: Ir, g: Cfg, d: RecordTable, p: RecordScan, good: int, slow: int, zero: int, first: int) {
    let last = g.w.t.latch.d[d.r]
    if last == d.top || last == p.pre || last == ve_exit(m, g, p.r) && !dominates(g, p.pre, last) { return }
    let mask = rb_carry(m, g, p, last, good, zero)
    let test = blk_new(m)
    blk_place_after(m, test, last)
    lp_turn(m, last, d.top, test)
    mut x = first
    mut y = m.blk.first[slow]
    while lp_is_phi(m, x) {
        lp_phi_add(m, y, test, lp_phi_of(m, x, last))
        x = m.ins.nx[x]
        y = m.ins.nx[y]
    }
    lp_rename_pred(m, d.top, last, test)
    m.cur = test
    let n = ir_un(m, O_POPCNT(), T_I64(), mask)
    let weight = ir_bin(m, O_MUL(), T_I64(), n, ir_const(m, T_I64(), 3))
    ir_br(m, ir_cmp(m, C_GT(), T_I64(), weight, p.len), slow, d.top)
}

fn rf_loop(mut m: Ir, mut g: Cfg, f: int, r: int) {
    let outer = g.w.t.up.d[r]
    if outer < 0 || !lp_is_inner(g.w.t, r) || g.w.t.count.d[r] < 2 { return }
    let t = m.blk.last[g.w.t.head.d[r]]
    if m.ins.op[t] != O_BR() || m.ins.op[m.ins.a[t]] != O_FCMP() { return }
    let top = g.w.t.head.d[outer]
    if (m.blk.facts[top] & (LF_DONE() + LF_FILTER())) != 0 || g.w.t.count.d[outer] > 28 { return }
    mut p = rf_new(g, r)
    if !rf_scan(m, g, p) || !lp_const_is(m, lp_phi_of(m, p.index, p.pre), 0) { return }
    mut s = 0 - 1
    for i in irange(outer + 1, g.w.t.n) {
        if i != r && g.w.t.up.d[i] == outer {
            if s >= 0 { return }
            s = i
        }
    }
    if s >= 0 && !lp_is_inner(g.w.t, s) { return }
    mut q = rf_new(g, if s >= 0 { s } else { r })
    if !rf_scan(m, g, q) || s >= 0 && !rf_same(m, g, p, q) { return }
    mut d = RecordTable { r: outer, pre: g.w.t.pre.d[outer], top: top, bound: 0, limit: 1 << 30, cold: 0 - 1, padded: 0, length: 0 - 1,
        slots: ints_new(4), fixed: ints_new(16), columns: ints_new(4), tests: ints_new(16), negative: ints_new(4) }
    if !rf_table(m, g, d, p) || lp_size(g, m, outer) > 256 || !rf_live(m, g, p, q) { return }
    for k in irange(0, d.slots.n) {
        if !dominates(g, m.ins.blk[d.slots.d[k]], d.pre) { return }
    }
    mut ranges = rb_new()
    ranges.on = rb_plan(m, g, d, p, ranges)
    lp_at_end(g, m, d.pre)
    m.pos = m.ins.pos[p.cond]
    let ty = T_I64()
    let fits = lp_cmp(m, g, C_ULE(), lp_addi(m, g, p.len, 0 - 8), lp_int(m, g, ty, 64 - 8))
    let many = lp_cmp(m, g, C_ULE(), lp_addi(m, g, d.bound, 0 - 32), lp_int(m, g, ty, d.limit - 32))
    mut ok = lp_both(m, g, fits, many)
    // An explicit upper bound can differ from the length of the view.
    // The original loop retains its checks when the bound is too large.
    if d.length != p.len { ok = lp_both(m, g, ok, lp_cmp(m, g, C_LE(), p.len, d.length)) }
    if lp_const_is(m, ok, 0) { return }
    let stop = lp_add(m, g, p.base, lp_muli(m, g, p.len, p.width))
    for k in irange(0, d.slots.n) {
        let x = d.slots.d[k]
        let before = lp_cmp(m, g, C_ULE(), stop, x)
        let after = lp_cmp(m, g, C_ULE(), lp_addi(m, g, x, m.ins.x[x]), p.base)
        ok = lp_both(m, g, ok, lp_bin(m, g, O_OR(), T_I32(), before, after))
    }
    d.padded = lp_bin(m, g, O_AND(), ty, lp_addi(m, g, p.len, 7), lp_int(m, g, ty, 0 - 8))
    let zero = lp_int(m, g, ty, 0)
    let shift = lp_sub(m, g, lp_int(m, g, ty, 64), p.len)
    let valid = lp_bin(m, g, O_SHR(), ty, lp_int(m, g, ty, 0 - 1), shift)
    let table = ins_free(m, O_SLOT(), ty, 0 - 1, 0 - 1, 0 - 1, d.columns.n * 512, 16)
    ins_link_before(m, table, m.blk.first[m.fun.first[f]])
    m.blk.facts[top] = bor(m.blk.facts[top], LF_FILTER())
    lp_close(m, g, q.r)
    lp_close(m, g, outer)
    // The fallback walks should stay scalar. Vectorizing just the
    // initial search does extra work on the first successful group.
    m.blk.facts[p.head] = bor(m.blk.facts[p.head], LF_DONE())
    m.blk.facts[q.head] = bor(m.blk.facts[q.head], LF_DONE())
    lp_clone(m, g, outer)
    let pack = lp_block_before(m, top)
    let slow = lp_got_block(g, top)
    lp_branch(m, d.pre, ok, pack, slow)
    if d.cold >= 0 { lp_settle_branch(m, top, m.ins.c[m.blk.last[top]], d.cold) }
    let first = m.blk.first[top]
    rf_pack(m, g, d, p, table, pack, zero, ranges)
    let good = rf_bits(m, g, d, p, table, zero, valid, ranges)
    let done = m.ins.blk[good]
    let rest = rf_advance(m, g, p, done, good, zero, !ranges.on)
    if s >= 0 { rf_advance(m, g, q, q.pre, rest, zero, !ranges.on) }
    if s < 0 || ranges.on { rf_dense(m, g, d, p, good, slow, zero, first) }
    lp_did(g, LD_FILTER())
}
