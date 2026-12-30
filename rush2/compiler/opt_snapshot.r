// A read-only function may begin with private copies of a slice (for
// example, passing a cursor through several iterator adapters). When only
// loads ever observe the final copy, read the input instead. Keep the
// original path for large allocation requests, as in idle_regions.
//
// Recognise the region allocator emitted by mem_alloc after GVN. No other
// memory writes or calls, no observations of the region except its cleanup,
// no addresses passed out, and no use of a value defined on the bypassed
// path except the address of the last copy.

struct ReadCopy {
    slot: int, first: int, source: int, bytes: int, size: int, last: int,
    skip: int, address: int, releases: int, count: int
}

fn rc_field(m: Ir, v: int, op: int, slot: int, off: int) -> bool {
    return v >= 0 && m.ins.op[v] == op && m.ins.a[v] == slot && m.ins.b[v] < 0 && m.ins.x[v] == off && lp_mem_fmt(m, v) == M_I64()
}

fn rc_more(m: Ir, v: int) -> bool {
    return v >= 0 && m.ins.op[v] == O_CALLX() && m.ins.b[v] == 3 && name_is(m.names, m.ins.x[v], "rt_region_more") && lp_const_is(m, use_at(m, v, 2), 16)
}

// The next allocation from the same region: take its current pointer
// and advance it if there is room, otherwise ask the runtime.
fn rc_allocation(m: Ir, o: Opt, slot: int, size: int, a: int) -> int {
    if !rc_field(m, a, O_LOAD(), slot, 0) { return 0 - 1 }
    let end = m.ins.nx[a]
    if !rc_field(m, end, O_LOAD(), slot, 8) { return 0 - 1 }
    let next = m.ins.nx[end]
    if m.ins.op[next] != O_ADD() || m.ins.a[next] != a || m.ins.b[next] != size { return 0 - 1 }
    let cmp = m.ins.nx[next]
    if m.ins.op[cmp] != O_ICMP() || m.ins.k[cmp] != C_ULT() + (T_I64() << 8) || m.ins.a[cmp] != next || m.ins.b[cmp] != end { return 0 - 1 }
    let br = m.ins.nx[cmp]
    if m.ins.op[br] != O_BR() || m.ins.a[br] != cmp { return 0 - 1 }
    let yes = m.ins.b[br]
    let no = m.ins.c[br]
    if n_preds(o.g, yes) != 1 || n_preds(o.g, no) != 1 { return 0 - 1 }
    let put = m.blk.first[yes]
    let more = m.blk.first[no]
    if !rc_field(m, put, O_STORE(), slot, 0) || m.ins.c[put] != next { return 0 - 1 }
    if !rc_more(m, more) || use_at(m, more, 0) != slot || use_at(m, more, 1) != size { return 0 - 1 }
    let j = m.ins.nx[put]
    let k = m.ins.nx[more]
    if m.ins.op[j] != O_JMP() || m.ins.op[k] != O_JMP() || m.ins.b[j] != m.ins.b[k] || n_preds(o.g, m.ins.b[j]) != 2 { return 0 - 1 }
    let p = m.blk.first[m.ins.b[j]]
    if !lp_is_phi(m, p) || lp_phi_of(m, p, yes) != a || lp_phi_of(m, p, no) != more { return 0 - 1 }
    return p
}

fn rc_next(m: Ir, o: Opt, c: ReadCopy) -> int {
    let p = rc_allocation(m, o, c.slot, c.size, m.ins.nx[c.last])
    if p < 0 { return 0 - 1 }
    let w = m.ins.nx[p]
    if m.ins.op[w] != O_MCOPY() || m.ins.a[w] != p || m.ins.b[w] != m.ins.a[c.last] || m.ins.c[w] != c.bytes { return 0 - 1 }
    return w
}

// Mark everything between first and last, including the side arms.
fn rc_prefix(m: Ir, mut o: Opt, mut c: ReadCopy) -> bool {
    let copy = m.ins.nx[c.first]
    if m.ins.op[copy] != O_MCOPY() || m.ins.a[copy] != c.first { return false }
    c.slot = use_at(m, c.first, 0)
    c.size = use_at(m, c.first, 1)
    c.bytes = m.ins.c[copy]
    c.source = m.ins.b[copy]
    if m.ins.op[c.slot] != O_SLOT() || m.ins.x[c.slot] != 48 || m.ins.op[c.source] != O_PARAM() || c.bytes == c.first { return false }
    c.last = copy
    c.count = 1
    while c.count < 8 {
        let w = rc_next(m, o, c)
        if w < 0 { break }
        c.count += 1
        c.last = w
    }
    mut v = c.first
    while v != c.last {
        o.seen.d[v] = c.skip
        if m.ins.op[v] == O_BR() {
            let yes = m.ins.b[v]
            let no = m.ins.c[v]
            o.seen.d[m.blk.first[yes]] = c.skip
            o.seen.d[m.blk.first[no]] = c.skip
            v = m.blk.first[succ_at(m, yes, 0)]
        } else { v = m.ins.nx[v] }
    }
    o.seen.d[c.last] = c.skip
    return true
}

// if region.more != 0 { rt_region_free(region) }. The two paths must
// rejoin without phis: no result may tell whether a block was allocated.
fn rc_cleanup(m: Ir, mut o: Opt, c: ReadCopy, v: int) -> bool {
    if !rc_field(m, v, O_LOAD(), c.slot, 16) || !one_use(o, v) { return false }
    let cmp = m.ins.nx[v]
    if m.ins.op[cmp] != O_ICMP() || m.ins.k[cmp] != C_NE() + (T_I64() << 8) || m.ins.a[cmp] != v || !lp_const_is(m, m.ins.b[cmp], 0) || !one_use(o, cmp) { return false }
    let br = m.ins.nx[cmp]
    if m.ins.op[br] != O_BR() || m.ins.a[br] != cmp || n_preds(o.g, m.ins.b[br]) != 1 { return false }
    let free = m.blk.first[m.ins.b[br]]
    if m.ins.op[free] != O_CALLX() || m.ins.b[free] != 1 || use_at(m, free, 0) != c.slot || !name_is(m.names, m.ins.x[free], "rt_region_free") { return false }
    let j = m.ins.nx[free]
    if m.ins.op[j] != O_JMP() || m.ins.b[j] != m.ins.c[br] || lp_is_phi(m, m.blk.first[m.ins.c[br]]) { return false }
    o.seen.d[free] = c.skip
    return true
}

fn rc_local(m: Ir, mut o: Opt, mut c: ReadCopy) -> bool {
    let dst = m.ins.a[c.last]
    o.list.n = 0
    o.work.n = 0
    mut init = 0
    mut before = true
    for i in irange(0, o.g.order.n) {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            let op = m.ins.op[v]
            if v == c.first { before = false }
            if o.seen.d[v] != c.skip {
                if op == O_STORE() && before && m.ins.a[v] == c.slot {
                    let k = m.ins.x[v]
                    if k < 0 || k > 40 || k % 8 != 0 || !rc_field(m, v, O_STORE(), c.slot, k) || !lp_const_is(m, m.ins.c[v], 0) { return false }
                    init = bor(init, 1 << (k / 8))
                } else if op == O_LOAD() && m.ins.a[v] == c.slot {
                    if before || !rc_cleanup(m, o, c, v) { return false }
                    c.releases += 1
                } else {
                    if lp_is_call(op) || (lp_effect(m, v) & (EF_STORE() + EF_WRITES() + EF_BARRIER())) != 0 { return false }
                    for j in irange(0, n_uses(m, v)) {
                        let u = use_at(m, v, j)
                        if u < 0 { continue }
                        if u == c.slot || u != dst && o.seen.d[u] == c.skip { return false }
                        if u == dst || o.seen.d[u] == c.address {
                            if op == O_ADD() && o.seen.d[v] != c.address { o.seen.d[v] = c.address }
                            else if op == O_LOAD() && j == 0 && (m.ins.k[v] & MF_ANY()) == 0 { ints_push(o.work, v) }
                            else { return false }
                            if u == dst { ints_push(o.list, v) ; ints_push(o.list, j) }
                        }
                    }
                }
            }
            v = m.ins.nx[v]
        }
    }
    // A phi may use an address defined later in graph order, on its back edge.
    for i in irange(0, o.g.order.n) {
        mut p = m.blk.first[o.g.order.d[i]]
        while lp_is_phi(m, p) {
            for j in irange(0, n_uses(m, p)) { if o.seen.d[use_at(m, p, j)] == c.address { return false } }
            p = m.ins.nx[p]
        }
    }
    return init == 63 && c.releases > 0 && o.work.n > 0
}

fn read_copies(mut m: Ir, mut o: Opt, f: int) -> bool {
    let head = m.fun.first[f]
    mut first = m.blk.first[head]
    while first >= 0 && !op_is_call(m.ins.op[first]) { first = m.ins.nx[first] }
    if !rc_more(m, first) { return false }
    count_uses(m, o)
    mut c = ReadCopy { slot: 0, first: first, source: 0, bytes: 0, size: 0, last: 0, skip: next_stamp(o), address: next_stamp(o), releases: 0, count: 0 }
    if !rc_prefix(m, o, c) || !rc_local(m, o, c) { return false }

    // Only whole, unpadded spans, at most 64 KiB in total. The original
    // path still makes all copies and reports any allocation failure.
    m.curfn = f
    m.pos = m.ins.pos[first]
    let alloc = split_after(m, m.ins.pv[first])
    let join = split_after(m, c.last)
    let last = m.ins.blk[c.last]
    m.cur = head
    let small = ir_cmp(m, C_ULE(), T_I64(), c.size, ir_const(m, T_I64(), 65536 / c.count))
    let full = ir_cmp(m, C_EQ(), T_I64(), c.bytes, c.size)
    ir_br(m, ir_bin(m, O_AND(), T_I32(), small, full), join, alloc)
    lp_jmp(m, last, join)
    let p = hc_phi(m, join, T_I64(), head, c.source)
    lp_phi_add(m, p, last, m.ins.a[c.last])
    for i in irange(0, o.list.n / 2) { set_use(m, o.list.d[i * 2], o.list.d[i * 2 + 1], p) }
    // A read from a parameter no longer has the private copy's promises.
    for j in irange(0, o.work.n) {
        let w = o.work.d[j]
        m.ins.k[w] = m.ins.k[w] & 255
    }
    return true
}
