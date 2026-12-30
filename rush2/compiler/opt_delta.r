// A reduction in an outer loop that changes one record between scans.
//
//   head:  full scan the first time, or if the last write was outside the scan
//   scan:  the original loop
//   step:  add just the new term to the total without the old term
//   last:  consume the total (including the original overflow check), subtract
//          the old term before the write, and remember which record changed
//
// Only a changed record can fail a check that passed on the preceding scan.
// Evaluate its new term at the next scan, never speculatively at the write.
// For exact sums keep both halves of the total. For one-word modular
// arithmetic the inverse of addition is subtraction, and XOR is its own inverse.

struct Delta {
    base: int, index: int, shift: int, put: int,   // one store in the last block
    iv: int, end: int, term: int, op: int, lo: int, hi: int // the scan, and how its result leaves
}

fn dt_new() -> Delta {
    return Delta { base: 0, index: 0, shift: 0, put: 0 - 1, iv: 0, end: 0, term: 0, op: O_ADD(), lo: 0 - 1, hi: 0 - 1 }
}

// No calls or other writes between scans. The index of the store may come
// from the sum and need not advance in any particular order.
fn dt_store(m: Ir, g: Cfg, t: Twin, mut d: Delta) -> bool {
    for k in irange(0, 2) {
        mut v = m.blk.first[if k == 0 { t.head } else { t.last }]
        while v >= 0 {
            let op = m.ins.op[v]
            if op == O_STORE() {
                if k == 0 || d.put >= 0 || (m.ins.k[v] & MF_FREE()) != 0 { return false }
                d.put = v
            } else if lp_is_call(op) || (lp_effect(m, v) & (EF_WRITES() + EF_BARRIER())) != 0 { return false }
            v = m.ins.nx[v]
        }
    }
    if d.put < 0 { return false }
    d.base = m.ins.a[d.put]
    d.index = m.ins.b[d.put]
    d.shift = lp_mem_scale(m, d.put)
    if d.index < 0 || m.ins.ty[d.index] != T_I64() || lp_varies(g, m, t.r, d.base) { return false }
    if m.ins.op[d.index] == O_SHL() && lp_is_const(m, m.ins.b[d.index]) {
        let n = m.ins.x[m.ins.b[d.index]]
        if n < 0 || n > 12 { return false }
        d.shift += n
        d.index = m.ins.a[d.index]
    }
    return d.shift <= 12
}

fn dt_field(m: Ir, v: int, shift: int) -> bool {
    return lp_mem_fmt(m, v) <= M_I64() && m.ins.x[v] >= 0 && m.ins.x[v] <= (1 << shift) - lp_mem_size(lp_mem_fmt(m, v))
}

// Every load, and the single store, fits in one record of the same array.
// Recognize both base[i*scale+field] and (base + (i << shift))[field].
fn dt_read(m: Ir, d: Delta, v: int) -> bool {
    if !dt_field(m, v, d.shift) || (m.ins.k[v] & (MF_ANY() + MF_RO())) != 0 { return false }
    let a = m.ins.a[v]
    if a == d.base && m.ins.b[v] == d.iv && lp_mem_scale(m, v) == d.shift { return true }
    if m.ins.b[v] >= 0 || m.ins.op[a] != O_ADD() || m.ins.a[a] != d.base { return false }
    let b = m.ins.b[a]
    return m.ins.op[b] == O_SHL() && m.ins.a[b] == d.iv && lp_const_is(m, m.ins.b[b], d.shift)
}

// The term and all its operands, in reverse order in g.w.h. Nothing else
// in the scan may read memory, fail, or have an observable effect.
fn dt_terms(m: Ir, mut g: Cfg, t: Twin, d: Delta) -> bool {
    lp_copies(g, m)
    lp_is(g, d.term, d.term)
    g.w.h.n = 0
    mut reads = 0
    mut v = m.ins.pv[m.blk.last[t.body]]
    while v >= 0 {
        let op = m.ins.op[v]
        let needed = lp_known(g, v)
        if op == O_LOAD() {
            if !needed || !dt_read(m, d, v) { return false }
            reads += 1
        } else if lp_is_checked(op) {
            if !needed { return false }
        } else if op == O_PHI() {
            if needed { return false }
        } else if !(op >= O_ADD() && op <= O_ROR() || op >= O_SMIN() && op <= O_TRUNC() || op == O_ICMP() || op == O_SELECT()) { return false }
        if needed {
            ints_push(g.w.h, v)
            for i in irange(0, n_uses(m, v)) {
                let x = use_at(m, v, i)
                if x != d.iv && lp_varies(g, m, t.r, x) {
                    if m.ins.blk[x] != t.body { return false }
                    lp_is(g, x, x)
                }
            }
        }
        v = m.ins.pv[v]
    }
    return reads > 0
}

// A unit-step scan over a fixed range. A scan seeded by the first
// element may begin at 1.
fn dt_range(m: Ir, g: Cfg, t: Twin, mut d: Delta, first: bool) -> bool {
    let c = t.go
    if !t.on || m.ins.op[c] != O_ICMP() || m.ins.k[c] != C_LT() + (T_I64() << 8) { return false }
    let next = m.ins.a[c]
    d.end = m.ins.b[c]
    if m.ins.op[next] != O_ADD() || m.ins.blk[next] != t.body || !lp_const_is(m, m.ins.b[next], 1) || lp_varies(g, m, t.r, d.end) { return false }
    d.iv = m.ins.a[next]
    if !lp_is_phi(m, d.iv) || m.ins.blk[d.iv] != t.body || lp_phi_of(m, d.iv, t.body) != next { return false }
    let start = lp_phi_of(m, d.iv, t.head)
    return lp_const_is(m, start, 0) || first && lp_const_is(m, start, 1)
}

// Use the vectorizer's recognition of signed 128-bit sums.
fn dt_wide(m: Ir, mut g: Cfg, t: Twin) -> bool {
    let r = t.inner
    lp_facts_of(m, g, r)
    g.w.x.now.r = r
    g.w.x.tick += 1
    g.w.x.red.n = 0
    ve_room(g, m)
    g.w.x.now.scalar = true
    let ok = ve_list(m, g, r)
    g.w.x.now.scalar = false
    if !ok { return false }
    ve_guards(m, g, r)
    ve_kinds(m, g)
    vp_find(m, g, r)
    return g.w.x.red.n == 2 * RD_ROW()
}

// Only wrapping arithmetic is reversible after every step. A checked
// accumulator could have overflowed anywhere in the skipped prefix.
fn dt_word(m: Ir, t: Twin, mut d: Delta, phi: int) -> bool {
    let v = lp_phi_of(m, phi, t.body)
    if v < 0 || m.ins.blk[v] != t.body || m.ins.ty[v] != T_I64() { return false }
    d.op = m.ins.op[v]
    if d.op != O_ADD() && d.op != O_SUB() && d.op != O_XOR() { return false }
    if m.ins.a[v] == phi { d.term = m.ins.b[v] }
    else if d.op != O_SUB() && m.ins.b[v] == phi { d.term = m.ins.a[v] }
    else { return false }
    return m.ins.blk[d.term] == t.body
}

fn dt_scan(mut m: Ir, mut g: Cfg, t: Twin, mut d: Delta) -> bool {
    if !dt_range(m, g, t, d, false) { return false }
    let r = t.inner
    mut lo = 0 - 1
    mut hi = 0 - 1
    mut p = m.blk.first[t.body]
    while lp_is_phi(m, p) {
        if p != d.iv {
            if m.ins.ty[p] != T_I64() || lp_varies(g, m, t.r, lp_phi_of(m, p, t.head)) { return false }
            if lo < 0 { lo = p } else if hi < 0 { hi = p } else { return false }
        }
        p = m.ins.nx[p]
    }
    if lo < 0 { return false }
    if hi < 0 {
        if !dt_word(m, t, d, lo) { return false }
    } else {
        if !dt_wide(m, g, t) { return false }
        lo = g.w.x.red.d[RD_PHI()]
        hi = g.w.x.red.d[RD_ROW() + RD_PHI()]
        d.term = g.w.x.red.d[RD_MASKED()]
    }
    if !dt_terms(m, g, t, d) { return false }
    // Closing the loop adds phis. Reject any other live values first so
    // an unsuccessful match leaves the graph alone.
    let low = lp_phi_of(m, lo, t.body)
    let high = if hi < 0 { 0 - 1 } else { lp_phi_of(m, hi, t.body) }
    lp_far_uses(m, g, r)
    mut i = 0
    while i < g.w.z.n {
        let v = g.w.z.d[i]
        if v != low && v != high { return false }
        i += 3
    }
    p = m.blk.first[t.last]
    while lp_is_phi(m, p) {
        let v = lp_phi_of(m, p, t.body)
        if v != low && v != high { return false }
        p = m.ins.nx[p]
    }
    lp_close(m, g, r)
    p = m.blk.first[t.last]
    while lp_is_phi(m, p) {
        let x = lp_phi_of(m, p, t.body)
        if x == low && d.lo < 0 { d.lo = p }
        else if x == high && d.hi < 0 { d.hi = p }
        else { return false }
        p = m.ins.nx[p]
    }
    return d.lo >= 0 && (hi < 0 || d.hi >= 0)
}

fn dt_at(mut m: Ir, mut g: Cfg, d: Delta, index: int) -> int {
    lp_copies(g, m)
    lp_is(g, d.iv, index)
    mut i = g.w.h.n
    while i > 0 {
        i -= 1
        let v = g.w.h.d[i]
        let w = lp_twin(m, v)
        lp_map_uses(m, g, w)
        ins_link_before(m, w, g.w.at)
        lp_is(g, v, w)
    }
    return lp_got(g, d.term)
}

fn dt_loop(mut m: Ir, mut g: Cfg, r: int) {
    if g.w.t.count.d[r] != 3 { return }
    let t = tw_find(m, g, r)
    if t.r < 0 || t.guarded || n_preds(g, t.last) != 1 || lp_size(g, m, t.inner) > 48 { return }
    mut d = dt_new()
    if !dt_store(m, g, t, d) || lp_varies(g, m, t.inner, d.index) { return }
    if lp_mem_fmt(m, d.put) == M_F64() { dx_dot(m, g, t, d) ; return }
    if !dt_field(m, d.put, d.shift) { return }
    if dp_prefix(m, g, t, d) || de_extrema(m, g, t, d) || !dt_scan(m, g, t, d) { return }
    let pre = g.w.t.pre.d[r]
    let ty = T_I64()
    lp_at_end(g, m, pre)
    let zero = lp_int(m, g, ty, 0)
    let bits = if d.hi >= 0 { lp_int(m, g, ty, 63) } else { 0 - 1 }
    let reuse = hc_phi(m, t.head, T_I32(), pre, lp_int(m, g, T_I32(), 0))
    let index = hc_phi(m, t.head, ty, pre, zero)
    let lo = hc_phi(m, t.head, ty, pre, zero)
    let hi = if d.hi >= 0 { hc_phi(m, t.head, ty, pre, zero) } else { 0 - 1 }

    // Bound the span as well as the index, so distinct records cannot
    // alias through wraparound. Record zero always ran in the full scan.
    lp_at(g, d.put)
    let ok = lp_both(m, g, lp_cmp(m, g, C_ULT(), d.index, d.end), lp_cmp(m, g, C_ULE(), d.end, lp_int(m, g, ty, 1 << (62 - d.shift))))
    let old = dt_at(m, g, d, lp_select(m, g, ok, d.index, zero))
    let undo = if d.op == O_ADD() { O_SUB() } else if d.op == O_SUB() { O_ADD() } else { O_XOR() }
    lp_phi_add(m, reuse, t.last, ok)
    lp_phi_add(m, index, t.last, d.index)
    lp_phi_add(m, lo, t.last, lp_bin(m, g, undo, ty, d.lo, old))
    if hi >= 0 {
        let borrow = lp_un(m, g, O_ZEXT(), ty, lp_cmp(m, g, C_ULT(), d.lo, old))
        let sign = lp_bin(m, g, O_SAR(), ty, old, bits)
        lp_phi_add(m, hi, t.last, lp_bin(m, g, O_SUB(), ty, lp_bin(m, g, O_SUB(), ty, d.hi, sign), borrow))
    }

    let step = lp_block_before(m, t.last)
    lp_jmp(m, step, t.last)
    lp_at_end(g, m, step)
    let term = dt_at(m, g, d, index)
    let low = lp_bin(m, g, d.op, ty, lo, term)
    lp_phi_add(m, d.lo, step, low)
    if hi >= 0 {
        let carry = lp_un(m, g, O_ZEXT(), ty, lp_cmp(m, g, C_ULT(), low, term))
        let upper = lp_bin(m, g, O_ADD(), ty, hi, lp_bin(m, g, O_SAR(), ty, term, bits))
        lp_phi_add(m, d.hi, step, lp_bin(m, g, O_ADD(), ty, upper, carry))
    }
    lp_branch(m, t.head, reuse, step, t.body)
    lp_did(g, LD_DELTA())
}

// A histogram is 256 exact sums. Count the bytes once and, on each
// following scan, move just one occurrence between bins. The caller's
// table still receives every increment. Check all bins before committing
// any of them, so a possible overflow runs the original loop in byte order.
fn dt_bin(mut m: Ir, hist: int, b: int, step: int) {
    let fmt = M_I64() + (3 << 4)
    let n = ir_load(m, T_I64(), hist, b, 0, fmt)
    ir_store(m, hist, b, ir_bin(m, O_ADD(), T_I64(), n, ir_const(m, T_I64(), step)), 0, fmt)
}

fn dt_counts(mut m: Ir, mut g: Cfg, f: int, r: int, c: Counts) -> bool {
    let outer = g.w.t.up.d[r]
    if outer < 0 || g.w.t.count.d[outer] != 3 || lp_mem_fmt(m, c.old) != M_I64() || m.ins.x[c.data] != 0 { return false }
    let t = tw_find(m, g, outer)
    if t.r < 0 || t.guarded || !t.on || n_preds(g, t.last) != 1 || lp_is_phi(m, m.blk.first[t.last]) { return false }
    if !lp_const_is(m, lp_phi_of(m, c.phi, t.head), 0) || m.ins.k[t.go] != C_LT() + (T_I64() << 8) { return false }
    if m.ins.op[t.go] != O_ICMP() || m.ins.a[t.go] != lp_phi_of(m, c.phi, t.body) { return false }
    let end = m.ins.b[t.go]
    let base = m.ins.a[c.old]
    if lp_varies(g, m, outer, end) || lp_varies(g, m, outer, base) { return false }
    if (m.ins.k[c.put] & MF_FREE()) != 0 || (m.ins.k[c.old] & MF_ANY()) != 0 || (m.ins.k[c.data] & MF_ANY()) != 0 { return false }
    mut d = dt_new()
    if !dt_store(m, g, t, d) || d.base != m.ins.a[c.data] || d.shift != 0 || !dt_field(m, d.put, 0) { return false }
    lp_far_uses(m, g, r)
    if g.w.z.n != 0 { return false }
    let pre = g.w.t.pre.d[outer]
    let ty = T_I64()
    let fmt = M_I64() + (3 << 4)
    m.pos = m.ins.pos[c.new]
    lp_at_end(g, m, pre)
    let zero = lp_int(m, g, ty, 0)
    let large = lp_cmp(m, g, C_ULT(), lp_addi(m, g, end, 0 - HC_LEAST()), lp_int(m, g, ty, (1 << 31) - HC_LEAST()))
    if lp_const_is(m, large, 0) { return false }
    let enable = lp_both(m, g, large, hc_apart(m, g, c, zero, end))
    let safe = lp_bin(m, g, O_SUB(), ty, lp_int(m, g, ty, LP_MAX()), end)
    let hist = ins_free(m, O_SLOT(), ty, 0 - 1, 0 - 1, 0 - 1, 2048, 16)
    ins_link_before(m, hist, m.blk.first[m.fun.first[f]])
    let route = lp_block_before(m, t.body)
    let fill = lp_block_before(m, t.body)
    let count = lp_block_before(m, t.body)
    let move = lp_block_before(m, t.body)
    let look = lp_block_before(m, t.body)
    let write = lp_block_before(m, t.body)
    let active = hc_phi(m, t.head, T_I32(), pre, enable)
    let ready = hc_phi(m, t.head, T_I32(), pre, lp_int(m, g, T_I32(), 0))
    let index = hc_phi(m, t.head, ty, pre, zero)
    let old = hc_phi(m, t.head, ty, pre, zero)
    lp_at(g, d.put)
    let inside = lp_cmp(m, g, C_ULT(), d.index, end)
    // A nonempty scan has already read byte zero, even on the slow path.
    let at = lp_select(m, g, inside, d.index, zero)
    let before = put_in(m, d.put, O_LOAD(), ty, d.base, at, 0, M_U8())
    lp_phi_add(m, active, t.last, lp_both(m, g, active, inside))
    lp_phi_add(m, ready, t.last, lp_int(m, g, T_I32(), 1))
    lp_phi_add(m, index, t.last, at)
    lp_phi_add(m, old, t.last, before)
    lp_branch(m, t.head, active, route, t.body)
    m.cur = route
    ir_br(m, ready, move, fill)
    m.cur = fill
    emit(m, O_MFILL(), T_NONE(), hist, zero, ir_const(m, ty, 2048), 0, 0)
    ir_jmp(m, count)
    m.blk.facts[count] = LF_DONE()
    let i = hc_phi(m, count, ty, fill, zero)
    m.cur = count
    dt_bin(m, hist, ir_load(m, ty, d.base, i, 0, M_U8()), 1)
    let next = ir_bin(m, O_ADD(), ty, i, ir_const(m, ty, 1))
    lp_phi_add(m, i, count, next)
    ir_br(m, ir_cmp(m, C_LT(), ty, next, end), count, look)

    m.cur = move
    dt_bin(m, hist, old, 0 - 1)
    dt_bin(m, hist, ir_load(m, ty, d.base, index, 0, M_U8()), 1)
    ir_jmp(m, look)
    // The OR bounds every non-negative count from above. Negative
    // counts or too little headroom simply take the original scan.
    let j = hc_phi(m, look, ty, count, zero)
    let bits = hc_phi(m, look, ty, count, zero)
    lp_phi_add(m, j, move, zero)
    lp_phi_add(m, bits, move, zero)
    m.cur = look
    let mask = ir_bin(m, O_OR(), ty, bits, ir_load(m, ty, base, j, m.ins.x[c.old], fmt))
    lp_phi_add(m, bits, look, mask)
    let test = lp_block_before(m, write)
    hc_next(m, look, j, test)
    m.cur = test
    ir_br(m, ir_cmp(m, C_ULE(), ty, mask, safe), write, t.body)
    lp_phi_add(m, c.phi, test, zero)
    let k = hc_phi(m, write, ty, test, zero)
    m.cur = write
    let prior = ir_load(m, ty, base, k, m.ins.x[c.old], fmt)
    let amount = ir_load(m, ty, hist, k, 0, fmt)
    ir_store(m, base, k, ir_bin(m, O_ADD(), ty, prior, amount), m.ins.x[c.old], fmt)
    hc_next(m, write, k, t.last)
    lp_did(g, LD_DELTA())
    return true
}
