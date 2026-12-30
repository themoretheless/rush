// Repeated floating reductions with one write between scans. A sum cannot
// be adjusted by subtraction: even its low bits must agree with the loop.
// Keep the private lanes from the previous scan and replay the affected
// lane from its original seed, in order. Other lanes and the final tree
// are unchanged. Use the full scan for the first round and for multiple
// blocks, where the lanes would have been flushed partway through.

struct LaneScan {
    slot: int, read: int, other: int, store: int, seed: int, clear: int,
    index: int, length: int, limit: int, exit: int
}

fn cy_test(m: Ir, v: int, cc: int, a: int) -> bool {
    return m.ins.op[v] == O_ICMP() && m.ins.k[v] == cc + (T_I64() << 8) && m.ins.a[v] == a
}

fn cy_step(m: Ir, b: int, v: int) -> bool {
    if !lp_is_phi(m, v) || m.ins.blk[v] != b || m.ins.ty[v] != T_I64() { return false }
    let next = lp_phi_of(m, v, b)
    return next >= 0 && m.ins.op[next] == O_ADD() && m.ins.a[next] == v && lp_const_is(m, m.ins.b[next], 1)
}

// The only effects in blocks that the replay skips are the input loads
// and the store of the lane recurrence.
fn cy_plain(m: Ir, b: int, read: int, other: int, old: int, store: int) -> bool {
    mut v = m.blk.first[b]
    while v != m.blk.last[b] {
        let op = m.ins.op[v]
        if v != read && v != other && v != old && v != store && op != O_PHI() && op != O_ADD() && op != O_SUB() &&
           op != O_AND() && op != O_ICMP() && op != O_SMIN() && op != O_FADD() && op != O_FMUL() && op != O_FMA() { return false }
        v = m.ins.nx[v]
    }
    return true
}

fn cy_arithmetic(m: Ir, b: int) -> bool {
    return cy_plain(m, b, 0 - 1, 0 - 1, 0 - 1, 0 - 1)
}

// Range checks before a block can be skipped only when they use the
// same inputs that passed on the first scan. With a single block the
// start is always zero. Reject other loop-carried values and all loads.
fn cy_checks(m: Ir, g: Cfg, outer: int, pre: int, start: int) -> bool {
    mut v = m.blk.first[pre]
    while v != m.blk.last[pre] {
        let op = m.ins.op[v]
        if op != O_ADD() && op != O_SUB() && op != O_SMIN() && op != O_ICMP() && op != O_SELECT() &&
           op != O_SADDT() && op != O_CHKIDX() { return false }
        for j in irange(0, n_uses(m, v)) {
            let u = use_at(m, v, j)
            if u != start && lp_varies(g, m, outer, u) && m.ins.blk[u] != pre { return false }
        }
        v = m.ins.nx[v]
    }
    return true
}

fn cy_factor(m: Ir, g: Cfg, outer: int, s: LaneScan, v: int) -> bool {
    if m.ins.op[v] != O_LOAD() || m.ins.blk[v] != m.ins.blk[s.store] || (m.ins.k[v] & MF_ANY()) != 0 { return false }
    if lp_mem_fmt(m, v) != lp_mem_fmt(m, s.store) || lp_mem_scale(m, v) != lp_mem_scale(m, s.store) || m.ins.x[v] != 0 { return false }
    return !lp_varies(g, m, outer, m.ins.a[v]) && m.ins.a[v] != s.slot
}

fn cy_body(m: Ir, g: Cfg, r: int, outer: int, mut s: LaneScan) -> bool {
    let b = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    let end = m.blk.last[b]
    if pre < 0 || m.ins.op[end] != O_BR() || m.ins.b[end] != b { return false }
    let fmt = lp_mem_fmt(m, s.store)
    if fmt != M_F32() && fmt != M_F64() { return false }
    let scale = if fmt == M_F32() { 2 } else { 3 }
    let k = m.ins.b[s.store]
    s.slot = m.ins.a[s.store]
    if m.ins.op[s.slot] != O_SLOT() || lp_varies(g, m, outer, s.slot) || m.ins.x[s.slot] < (32 << scale) || m.ins.x[s.store] != 0 || lp_mem_scale(m, s.store) != scale { return false }
    if (m.ins.k[s.store] & MF_FREE()) != 0 || k < 0 || m.ins.op[k] != O_AND() || !lp_const_is(m, m.ins.b[k], 31) { return false }
    let lane = m.ins.a[k]
    if !cy_step(m, b, lane) || !lp_const_is(m, lp_phi_of(m, lane, pre), 0) { return false }
    let add = m.ins.c[s.store]
    if m.ins.blk[add] != b { return false }
    mut old = m.ins.a[add]
    s.read = m.ins.b[add]
    if m.ins.op[add] == O_FMA() {
        s.other = s.read
        s.read = m.ins.a[add]
        old = m.ins.c[add]
        if !cy_factor(m, g, outer, s, s.other) || m.ins.b[s.other] != m.ins.b[s.read] { return false }
    } else if m.ins.op[add] != O_FADD() && m.ins.op[add] != O_FMUL() { return false }
    if m.ins.op[old] != O_LOAD() || !vl_same(m, old, s.store) || m.ins.blk[old] != b { return false }
    if (m.ins.k[old] & (MF_ANY() + MF_RO())) != 0 || !cy_factor(m, g, outer, s, s.read) { return false }
    let iv = m.ins.b[s.read]
    return cy_step(m, b, iv) && cy_test(m, m.ins.a[end], C_LT(), lp_phi_of(m, iv, b)) &&
        cy_plain(m, b, s.read, s.other, old, s.store) && vl_private(m, g, r, s.slot, old, s.store)
}

// Block loop: start = 0, skip the flush on entry, process through
// start + min(length - start, limit), repeat if still below length.
fn cy_block(m: Ir, mut g: Cfg, r: int, group: int, outer: int, mut s: LaneScan) -> bool {
    let h = g.w.t.head.d[group]
    let b = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    let a = g.w.t.latch.d[group]
    let head = g.w.t.head.d[outer]
    if a < 0 || n_preds(g, h) != 2 || n_preds(g, b) != 2 || g.w.t.pre.d[group] != head || m.ins.op[m.blk.last[head]] != O_JMP() || succ_at(m, head, 0) != h { return false }
    if m.ins.op[m.blk.last[h]] != O_BR() || succ_at(m, h, 1) != pre || m.ins.op[m.blk.last[pre]] != O_JMP() || succ_at(m, pre, 0) != b { return false }
    if succ_at(m, b, 1) != a || m.ins.op[m.blk.last[a]] != O_BR() || succ_at(m, a, 0) != h || !lp_one_exit(g, m, group) { return false }
    s.exit = succ_at(m, a, 1)
    if lp_is_phi(m, m.blk.first[s.exit]) || !cy_arithmetic(m, h) || !cy_arithmetic(m, a) { return false }
    let iv = m.ins.b[s.read]
    let start = lp_phi_of(m, iv, pre)
    let next = lp_phi_of(m, iv, b)
    if !lp_is_phi(m, start) || m.ins.blk[start] != h || !lp_const_is(m, lp_phi_of(m, start, head), 0) || lp_phi_of(m, start, a) != next { return false }
    if !cy_arithmetic(m, pre) && !cy_checks(m, g, outer, pre, start) { return false }
    let flush = m.ins.a[m.blk.last[h]]
    if m.ins.op[flush] != O_AND() { return false }
    let more = m.ins.b[flush]
    if !cy_test(m, more, C_NE(), start) || !lp_const_is(m, m.ins.b[more], 0) { return false }
    let test = m.ins.a[m.blk.last[a]]
    if !cy_test(m, test, C_LT(), next) { return false }
    s.length = m.ins.b[test]
    if lp_varies(g, m, outer, s.length) { return false }
    let until = m.ins.b[m.ins.a[m.blk.last[b]]]
    if m.ins.op[until] != O_ADD() || m.ins.a[until] != start { return false }
    let take = m.ins.b[until]
    if m.ins.op[take] != O_SMIN() || !lp_is_const(m, m.ins.b[take]) { return false }
    let rest = m.ins.a[take]
    if m.ins.op[rest] != O_SUB() || m.ins.a[rest] != s.length || m.ins.b[rest] != start { return false }
    s.limit = m.ins.x[m.ins.b[take]]
    if s.limit < 32 || s.limit > (1 << 31) { return false }
    lp_far_uses(m, g, group)
    return g.w.z.n == 0
}

// The clears must fill the lanes with the same seed on every round.
// Between scans only a single element of the input may change.
fn cy_edges(m: Ir, g: Cfg, outer: int, mut s: LaneScan) -> bool {
    let head = g.w.t.head.d[outer]
    let last = g.w.t.latch.d[outer]
    let end = m.blk.last[s.exit]
    if last < 0 || n_preds(g, head) != 2 { return false }
    // Unswitching the test for partial sums can leave a single latch.
    mut join = last
    if s.exit != last {
        if m.blk.first[s.exit] != end || m.ins.op[end] != O_BR() { return false }
        let many = m.ins.a[end]
        if !cy_test(m, many, C_GT(), s.length) || !lp_const_is(m, m.ins.b[many], s.limit) { return false }
        join = m.ins.c[end]
        if m.ins.op[m.blk.last[join]] != O_JMP() || succ_at(m, join, 0) != last { return false }
    }
    let count = 2 * lp_mem_size(lp_mem_fmt(m, s.store))
    let sh = lp_mem_scale(m, s.store)
    mut v = m.blk.last[head]
    for i in irange(0, count) {
        v = m.ins.pv[v]
        if v < 0 || m.ins.op[v] != O_STORE() || m.ins.a[v] != s.slot || m.ins.b[v] >= 0 || lp_mem_fmt(m, v) != M_V() || m.ins.x[v] != 16 * (count - 1 - i) { return false }
        if (m.ins.k[v] & MF_FREE()) != 0 { return false }
        let fill = m.ins.c[v]
        if m.ins.op[fill] != O_VSPLAT() || m.ins.k[fill] != sh || i > 0 && s.seed != m.ins.a[fill] { return false }
        s.seed = m.ins.a[fill]
    }
    if lp_varies(g, m, outer, s.seed) || m.ins.ty[s.seed] != m.ins.ty[s.read] { return false }
    s.clear = v
    for i in irange(0, 3) {
        if i == 1 && join == last { continue }
        let b = if i == 0 { head } else if i == 1 { join } else { last }
        v = m.blk.first[b]
        while v >= 0 && v != s.clear {
            let op = m.ins.op[v]
            if op == O_STORE() {
                if i != 2 || s.index >= 0 || (m.ins.k[v] & MF_FREE()) != 0 || m.ins.x[v] != 0 { return false }
                let base = m.ins.a[v]
                if base != m.ins.a[s.read] && (s.other < 0 || base != m.ins.a[s.other]) { return false }
                if base == m.ins.a[s.read] && (m.ins.k[s.read] & MF_RO()) != 0 { return false }
                if s.other >= 0 && base == m.ins.a[s.other] && (m.ins.k[s.other] & MF_RO()) != 0 { return false }
                if lp_mem_fmt(m, v) != lp_mem_fmt(m, s.read) || lp_mem_scale(m, v) != sh || m.ins.b[v] < 0 { return false }
                s.index = m.ins.b[v]
            } else if lp_is_call(op) || (lp_effect(m, v) & (EF_WRITES() + EF_BARRIER())) != 0 { return false }
            v = m.ins.nx[v]
        }
    }
    return s.index >= 0 && m.ins.ty[s.index] == T_I64()
}

fn cy_emit(mut m: Ir, mut g: Cfg, outer: int, first: int, s: LaneScan) {
    let pre = g.w.t.pre.d[outer]
    let head = g.w.t.head.d[outer]
    let last = g.w.t.latch.d[outer]
    let init = lp_block_before(m, first)
    let replay = lp_block_before(m, s.exit)
    let save = lp_block_before(m, s.exit)
    lp_at_end(g, m, pre)
    // The limit check also rules out address and next-index wraparound.
    let ready = hc_phi(m, head, T_I32(), pre, lp_int(m, g, T_I32(), 0))
    let index = hc_phi(m, head, T_I64(), pre, lp_int(m, g, T_I64(), 0))
    mut one = lp_cmp(m, g, C_ULE(), s.length, lp_int(m, g, T_I64(), s.limit))
    if s.other >= 0 && m.ins.a[s.read] != m.ins.a[s.other] {
        // With shifted inputs one store can affect two lanes. Identical
        // spans are fine: both factors still change at the same index.
        let x = m.ins.a[s.read]
        let y = m.ins.a[s.other]
        let bytes = lp_bin(m, g, O_SHL(), T_I64(), s.length, lp_int(m, g, T_I64(), lp_mem_scale(m, s.store)))
        let xy = lp_cmp(m, g, C_UGE(), lp_sub(m, g, x, y), bytes)
        let yx = lp_cmp(m, g, C_UGE(), lp_sub(m, g, y, x), bytes)
        let safe = lp_bin(m, g, O_OR(), T_I32(), lp_cmp(m, g, C_EQ(), x, y), lp_both(m, g, xy, yx))
        one = lp_both(m, g, one, safe)
    }
    lp_at_end(g, m, last)
    lp_phi_add(m, ready, last, lp_both(m, g, one, lp_cmp(m, g, C_ULT(), s.index, s.length)))
    lp_phi_add(m, index, last, s.index)

    mut v = s.clear
    while v != m.blk.last[head] {
        let next = m.ins.nx[v]
        ins_unlink(m, v)
        ins_link_last(m, v, init)
        v = next
    }
    lp_jmp(m, init, first)
    lp_rename_pred(m, first, head, init)
    lp_at_end(g, m, head)
    let lane = lp_bin(m, g, O_AND(), T_I64(), index, lp_int(m, g, T_I64(), 31))
    lp_branch(m, head, ready, replay, init)

    m.blk.facts[replay] = LF_DONE()
    let ty = m.ins.ty[s.read]
    let i = hc_phi(m, replay, T_I64(), head, lane)
    let acc = hc_phi(m, replay, ty, head, s.seed)
    m.cur = replay
    let x = ir_load(m, ty, m.ins.a[s.read], i, 0, m.ins.k[s.read])
    mut sum = 0 - 1
    if s.other < 0 {
        sum = ir_bin(m, m.ins.op[m.ins.c[s.store]], ty, acc, x)
    } else {
        let y = ir_load(m, ty, m.ins.a[s.other], i, 0, m.ins.k[s.other])
        sum = emit(m, O_FMA(), ty, x, y, acc, 0, 0)
    }
    let next = ir_bin(m, O_ADD(), T_I64(), i, ir_const(m, T_I64(), 32))
    lp_phi_add(m, i, replay, next)
    lp_phi_add(m, acc, replay, sum)
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), next, s.length), replay, save)
    m.cur = save
    if s.other >= 0 {
        // Streaming and scalar FMA can propagate different NaN payloads.
        // Leave the original path in charge whenever the lane is NaN.
        let ordered = lp_block_before(m, s.exit)
        ir_br(m, ir_cmp(m, C_EQ(), ty, sum, sum), ordered, init)
        m.cur = ordered
    }
    ir_store(m, s.slot, lane, sum, 0, m.ins.k[s.store])
    ir_jmp(m, s.exit)
    lp_did(g, LD_DELTA())
}

fn cy_loop(mut m: Ir, mut g: Cfg, r: int) {
    if g.w.t.count.d[r] != 1 { return }
    let group = g.w.t.up.d[r]
    if group < 0 { return }
    let outer = g.w.t.up.d[group]
    if outer < 0 || g.w.t.pre.d[outer] < 0 { return }
    let b = g.w.t.head.d[r]
    mut store = m.blk.first[b]
    while store >= 0 && m.ins.op[store] != O_STORE() { store = m.ins.nx[store] }
    if store < 0 { return }
    mut s = LaneScan { slot: 0, read: 0, other: 0 - 1, store: store, seed: 0, clear: 0, index: 0 - 1, length: 0, limit: 0, exit: 0 }
    if cy_body(m, g, r, outer, s) && cy_block(m, g, r, group, outer, s) && cy_edges(m, g, outer, s) {
        cy_emit(m, g, outer, g.w.t.head.d[group], s)
    }
}
