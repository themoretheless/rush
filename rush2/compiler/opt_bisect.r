// Repeated binary searches in an unchanged run. A hand-written
// search makes no promise that its input is sorted. In particular, on
// duplicates it can return a different key from a lower_bound. Check for
// strict order once, and only for batches large enough to pay for a scan.
//
// For nearly even spacing try a rank interpolated from the two ends.
// Four comparisons on the original integers must prove the insertion
// point. On success begin the original search with just that element. It
// still executes its own equality test and takes its own hit or miss edge.
// A bad estimate simply starts with the original bounds.

struct Bisect {
    low: int, high: int, last: int, key: int, base: int, length: int, count: int, span: bool, cc: int
}

fn bs_cmp(m: Ir, v: int, cc: int) -> bool {
    return m.ins.op[v] == O_ICMP() && m.ins.k[v] == cc + (T_I64() << 8)
}

// The index on a hit (possibly already doubled), the insertion point
// on a miss. Neither endpoint during the search may otherwise escape.
fn bs_users(m: Ir, mut g: Cfg, r: int, hit: int, miss: int, mid: int, low: int) -> bool {
    if n_preds(g, hit) != 1 || n_preds(g, miss) != 1 || lp_is_phi(m, m.blk.first[hit]) || lp_is_phi(m, m.blk.first[miss]) { return false }
    lp_far_uses(m, g, r)
    mut i = 0
    while i < g.w.z.n {
        let v = g.w.z.d[i]
        let u = g.w.z.d[i + 1]
        let b = if lp_is_phi(m, u) { lp_phi_from(m, u, g.w.z.d[i + 2]) } else { m.ins.blk[u] }
        if v == low {
            if !dominates(g, miss, b) { return false }
        } else {
            if !dominates(g, hit, b) { return false }
            if v != mid && !(v == m.ins.a[mid] && m.ins.op[u] == O_AND() && lp_const_is(m, m.ins.b[u], 0 - 2)) { return false }
        }
        i += 3
    }
    return i > 0
}

fn bs_plus(m: Ir, v: int, a: int, delta: int) -> bool {
    return m.ins.op[v] == O_ADD() && m.ins.a[v] == a && lp_const_is(m, m.ins.b[v], delta)
}

// The back edge brings (mid+1, hi) when a[mid] < key and (lo, mid-1)
// otherwise. The other edge leaves with the new low bound.
fn bs_find(m: Ir, mut g: Cfg, r: int, mut s: Bisect) -> bool {
    let h = g.w.t.head.d[r]
    let p = g.w.t.pre.d[r]
    let b = g.w.t.latch.d[r]
    if b < 0 || p < 0 || b == h || n_preds(g, h) != 2 || n_preds(g, b) != 1 { return false }
    let test = m.blk.last[h]
    let back = m.blk.last[b]
    if m.ins.op[test] != O_BR() || m.ins.c[test] != b || m.ins.op[back] != O_BR() || m.ins.b[back] != h { return false }
    let eq = m.ins.a[test]
    let go = m.ins.a[back]
    if !bs_cmp(m, eq, C_EQ()) || !bs_cmp(m, go, C_LE()) { return false }
    let lo = m.ins.a[go]
    let hi = m.ins.b[go]
    if m.ins.op[lo] != O_SELECT() || m.ins.op[hi] != O_SELECT() || m.ins.a[lo] != m.ins.a[hi] { return false }
    let less = m.ins.a[lo]
    let load = m.ins.a[eq]
    s.key = m.ins.b[eq]
    if !bs_cmp(m, less, C_LT()) || m.ins.a[less] != load || m.ins.b[less] != s.key || lp_varies(g, m, r, s.key) { return false }
    if m.ins.op[load] != O_LOAD() || m.ins.x[load] != 0 || lp_mem_fmt(m, load) != M_I64() || lp_mem_scale(m, load) != 3 || (m.ins.k[load] & MF_ANY()) != 0 { return false }
    s.base = m.ins.a[load]
    let mid = m.ins.b[load]
    if mid < 0 || m.ins.op[mid] != O_SHR() || !lp_const_is(m, m.ins.b[mid], 1) { return false }
    if !bs_plus(m, m.ins.b[lo], mid, 1) || !bs_plus(m, m.ins.c[hi], mid, 0 - 1) { return false }
    s.low = m.ins.c[lo]
    s.high = m.ins.b[hi]
    if !lp_is_phi(m, s.low) || !lp_is_phi(m, s.high) || m.ins.blk[s.low] != h || m.ins.blk[s.high] != h { return false }
    if lp_phi_of(m, s.low, b) != lo || lp_phi_of(m, s.high, b) != hi || !lp_const_is(m, lp_phi_of(m, s.low, p), 0) { return false }
    s.last = lp_phi_of(m, s.high, p)
    if s.last < 0 { return false }
    let sum = m.ins.a[mid]
    if m.ins.op[sum] != O_ADD() && m.ins.op[sum] != O_SADDT() { return false }
    if !(m.ins.a[sum] == s.low && m.ins.b[sum] == s.high || m.ins.a[sum] == s.high && m.ins.b[sum] == s.low) { return false }
    for k in irange(0, 2) {
        let block = if k == 0 { h } else { b }
        mut v = m.blk.first[block]
        while v != m.blk.last[block] {
            if m.ins.op[v] == O_CHKIDX() && m.ins.a[v] == mid {
                if s.length >= 0 { return false }
                s.length = m.ins.b[v]
            } else if v != s.low && v != s.high && v != sum && v != mid && v != load && v != eq && v != less && v != lo && v != hi && v != m.ins.b[lo] && v != m.ins.c[hi] && v != go { return false }
            v = m.ins.nx[v]
        }
    }
    return bs_users(m, g, r, m.ins.b[test], m.ins.c[back], mid, lo)
}

// A second form keeps a base and a width. If a probe qualifies, it
// becomes the base; either way the new width is ceil(width/2). On a
// strictly increasing run this returns the last qualifying index, or
// zero if none qualifies. No intermediate index or width may escape.
fn bs_span(m: Ir, mut g: Cfg, r: int, mut s: Bisect) -> bool {
    let h = g.w.t.head.d[r]
    let p = g.w.t.pre.d[r]
    if g.w.t.latch.d[r] != h || n_preds(g, h) != 2 { return false }
    let br = m.blk.last[h]
    if m.ins.op[br] != O_BR() || m.ins.b[br] != h { return false }
    let out = m.ins.c[br]
    if out == h || n_preds(g, out) != 1 || lp_is_phi(m, m.blk.first[out]) { return false }
    let go = m.ins.a[br]
    if !bs_cmp(m, go, C_GT()) || !lp_const_is(m, m.ins.b[go], 1) { return false }
    let rest = m.ins.a[go]
    if m.ins.op[rest] != O_SUB() { return false }
    s.high = m.ins.a[rest]
    let half = m.ins.b[rest]
    if m.ins.op[half] != O_SHR() || m.ins.a[half] != s.high || !lp_const_is(m, m.ins.b[half], 1) { return false }
    if !lp_is_phi(m, s.high) || m.ins.blk[s.high] != h || lp_phi_of(m, s.high, h) != rest { return false }
    s.length = lp_phi_of(m, s.high, p)
    s.last = s.length
    if s.length < 0 { return false }
    let a = m.blk.first[h]
    s.low = if a == s.high { m.ins.nx[a] } else { a }
    if !lp_is_phi(m, s.low) || !lp_const_is(m, lp_phi_of(m, s.low, p), 0) { return false }
    let pick = lp_phi_of(m, s.low, h)
    if pick < 0 || m.ins.op[pick] != O_SELECT() || m.ins.c[pick] != s.low { return false }
    let mid = m.ins.b[pick]
    if m.ins.op[mid] != O_ADD() || m.ins.a[mid] != s.low || m.ins.b[mid] != half { return false }
    let cmp = m.ins.a[pick]
    if !bs_cmp(m, cmp, C_LE()) && !bs_cmp(m, cmp, C_LT()) { return false }
    s.cc = m.ins.k[cmp] & 255
    s.key = m.ins.b[cmp]
    if lp_varies(g, m, r, s.key) { return false }
    let load = m.ins.a[cmp]
    if m.ins.op[load] != O_LOAD() || m.ins.b[load] != mid || m.ins.x[load] != 0 || lp_mem_fmt(m, load) != M_I64() || lp_mem_scale(m, load) != 3 || (m.ins.k[load] & MF_ANY()) != 0 { return false }
    s.base = m.ins.a[load]
    mut v = a
    while v != br {
        if m.ins.op[v] == O_CHKIDX() {
            if m.ins.a[v] != mid || m.ins.b[v] != s.length { return false }
        } else if v != s.low && v != s.high && v != half && v != mid && v != load && v != cmp && v != pick && v != rest && v != go { return false }
        v = m.ins.nx[v]
    }
    lp_far_uses(m, g, r)
    mut i = 0
    while i < g.w.z.n {
        if g.w.z.d[i] != pick { return false }
        i += 3
    }
    return i > 0
}

// The extent must dominate the whole batch. No source-level assumption
// about the size of a buffer is inferred from a single successful load.
fn bs_batch(m: Ir, g: Cfg, outer: int, mut s: Bisect) -> bool {
    let pre = g.w.t.pre.d[outer]
    if pre < 0 || g.w.t.latch.d[outer] < 0 || !lp_one_exit(g, m, outer) { return false }
    if m.ins.op[m.blk.last[pre]] != O_JMP() || m.ins.op[m.blk.last[g.w.t.head.d[outer]]] != O_JMP() { return false }
    if lp_varies(g, m, outer, s.base) || lp_varies(g, m, outer, s.last) { return false }
    if (lp_effects(m, g, outer) & (EF_STORE() + EF_WRITES() + EF_BARRIER())) != 0 { return false }
    if lp_latch_cond(m, g, outer) != C_LT() { return false }
    let next = lp_latch_left(m, g, outer)
    s.count = lp_latch_right(m, g, outer)
    if m.ins.op[next] != O_ADD() || !lp_const_is(m, m.ins.b[next], 1) { return false }
    let iv = m.ins.a[next]
    if !lp_is_phi(m, iv) || m.ins.blk[iv] != g.w.t.head.d[outer] || !lp_const_is(m, lp_phi_of(m, iv, pre), 0) || lp_phi_of(m, iv, g.w.t.latch.d[outer]) != next { return false }
    for k in irange(0, g.w.v.extents.n) {
        let e = g.w.v.extents.d[k]
        if m.ins.x[e] != 8 || m.ins.a[e] != s.base || !dominates(g, m.ins.blk[e], pre) { continue }
        // A proved index may have lost its check. In either case the
        // extent, and the run-time test last == length-1, are required.
        if s.length >= 0 && m.ins.b[e] != s.length { continue }
        s.length = m.ins.b[e]
        return !lp_varies(g, m, outer, s.length)
    }
    return false
}

fn bs_load(mut m: Ir, base: int, index: int, offset: int) -> int {
    return ir_load(m, T_I64(), base, index, offset, M_I64() + (3 << 4))
}

fn bs_float(mut m: Ir, x: int) -> int {
    return emit(m, O_UITOF(), T_F64(), x, 0 - 1, 0 - 1, 0, T_I64())
}

fn bs_estimate(mut m: Ir, key: int, first: int, scale: int) -> int {
    // The difference is unsigned even for a run straddling zero.
    let gap = ir_bin(m, O_SUB(), T_I64(), key, first)
    return ir_bin(m, O_FMUL(), T_F64(), bs_float(m, gap), scale)
}

fn bs_emit(mut m: Ir, mut g: Cfg, r: int, outer: int, s: Bisect) {
    let pre = g.w.t.pre.d[outer]
    let q = g.w.t.head.d[outer]
    let h = g.w.t.head.d[r]
    let ends = lp_block_before(m, q)
    let start = lp_block_before(m, q)
    let scan = lp_block_before(m, q)
    let more = lp_block_before(m, q)
    let join = lp_block_before(m, q)
    let estimate = lp_block_before(m, h)
    let probe = lp_block_before(m, h)
    let choose = lp_block_before(m, h)
    let ty = T_I64()
    let ft = T_F64()
    lp_at_end(g, m, pre)
    let zero = lp_int(m, g, ty, 0)
    let one = lp_int(m, g, ty, 1)
    let no = lp_int(m, g, T_I32(), 0)
    let yes = lp_int(m, g, T_I32(), 1)
    let none = lp_int(m, g, ft, 0)
    let large = lp_cmp(m, g, C_GE(), s.length, lp_int(m, g, ty, 512))
    let many = lp_cmp(m, g, C_GE(), s.count, s.length)
    let last_index = if s.span { lp_addi(m, g, s.length, 0 - 1) } else { s.last }
    let full = if s.span { yes } else { lp_cmp(m, g, C_EQ(), s.last, lp_addi(m, g, s.length, 0 - 1)) }
    lp_branch(m, pre, lp_both(m, g, large, lp_both(m, g, many, full)), ends, join)

    m.cur = ends
    let first = bs_load(m, s.base, zero, 0)
    let last = bs_load(m, s.base, last_index, 0)
    ir_br(m, ir_cmp(m, C_GT(), ty, last, first), start, join)
    m.cur = start
    let range = ir_bin(m, O_SUB(), ty, last, first)
    let scale = ir_bin(m, O_FDIV(), ft, bs_float(m, last_index), bs_float(m, range))
    ir_jmp(m, scan)
    let i = hc_phi(m, scan, ty, start, one)
    let prev = hc_phi(m, scan, ty, start, first)
    m.cur = scan
    let value = bs_load(m, s.base, i, 0)
    let rank = bs_estimate(m, value, first, scale)
    let error = ir_un(m, O_FABS(), ft, ir_bin(m, O_FSUB(), ft, rank, bs_float(m, i)))
    let close = ir_cmp(m, C_LE(), ft, error, ir_const(m, ft, 1024 << 52))
    let ordered = ir_cmp(m, C_GT(), ty, value, prev)
    ir_br(m, ir_bin(m, O_AND(), T_I32(), close, ordered), more, join)
    m.cur = more
    let next = ir_bin(m, O_ADD(), ty, i, one)
    lp_phi_add(m, i, more, next)
    lp_phi_add(m, prev, more, value)
    ir_br(m, ir_cmp(m, C_LT(), ty, next, s.length), scan, join)

    // If validation exits early the original search runs as it was.
    let active = hc_phi(m, join, T_I32(), pre, no)
    let base = hc_phi(m, join, ty, pre, zero)
    let factor = hc_phi(m, join, ft, pre, none)
    for k in irange(0, 2) {
        let from = if k == 0 { ends } else { scan }
        lp_phi_add(m, active, from, no)
        lp_phi_add(m, base, from, zero)
        lp_phi_add(m, factor, from, none)
    }
    lp_phi_add(m, active, more, yes)
    lp_phi_add(m, base, more, first)
    lp_phi_add(m, factor, more, scale)
    m.cur = join
    // The extent limits the run to 2^45 words. Both bounds convert
    // exactly, so the four reads below stay within the run.
    let end = bs_float(m, ir_bin(m, O_SUB(), ty, last_index, one))
    ir_jmp(m, q)
    lp_rename_pred(m, q, pre, join)
    lp_branch(m, q, active, estimate, choose)
    m.cur = estimate
    let guess = bs_estimate(m, s.key, base, factor)
    let low = ir_cmp(m, C_GE(), ft, guess, ir_const(m, ft, 1023 << 52))
    let high = ir_cmp(m, C_LT(), ft, guess, end)
    ir_br(m, ir_bin(m, O_AND(), T_I32(), low, high), probe, choose)
    m.cur = probe
    let j = emit(m, O_FTOSI(), ty, guess, 0 - 1, 0 - 1, 0, ft)
    let left = ir_cmp(m, s.cc, ty, bs_load(m, s.base, j, 0 - 8), s.key)
    let right = ir_cmp(m, lp_not(s.cc), ty, bs_load(m, s.base, j, 16), s.key)
    let a = ir_cmp(m, s.cc, ty, bs_load(m, s.base, j, 0), s.key)
    let b = ir_cmp(m, s.cc, ty, bs_load(m, s.base, j, 8), s.key)
    let extra = ir_bin(m, O_ADD(), ty, ir_un(m, O_ZEXT(), ty, a), ir_un(m, O_ZEXT(), ty, b))
    // The inclusive search wants the first failure of "less". The
    // width search wants the preceding element and a final width of
    // one, so that its last probe leaves that proven base unchanged.
    let anchor = if s.span { ir_bin(m, O_SUB(), ty, j, one) } else { j }
    let pos = ir_bin(m, O_ADD(), ty, anchor, extra)
    let fits = ir_bin(m, O_AND(), T_I32(), left, right)
    let l = emit(m, O_SELECT(), ty, fits, pos, zero, 0, 0)
    let u = emit(m, O_SELECT(), ty, fits, if s.span { one } else { pos }, s.last, 0, 0)
    ir_jmp(m, choose)
    let from = hc_phi(m, choose, ty, q, zero)
    let to = hc_phi(m, choose, ty, q, s.last)
    lp_phi_add(m, from, estimate, zero)
    lp_phi_add(m, to, estimate, s.last)
    lp_phi_add(m, from, probe, l)
    lp_phi_add(m, to, probe, u)
    lp_jmp(m, choose, h)
    lp_rename_pred(m, h, q, choose)
    lp_phi_set(m, s.low, choose, from)
    lp_phi_set(m, s.high, choose, to)
    lp_did(g, LD_BISECT())
}

fn bs_loop(mut m: Ir, mut g: Cfg, r: int) {
    let span = g.w.t.count.d[r] == 1
    if (!span && g.w.t.count.d[r] != 2) || g.w.v.extents.n == 0 { return }
    let outer = g.w.t.up.d[r]
    if outer < 0 || g.w.t.pre.d[r] != g.w.t.head.d[outer] { return }
    mut s = Bisect { low: 0, high: 0, last: 0, key: 0, base: 0, length: 0 - 1, count: 0, span: span, cc: C_LT() }
    let found = if span { bs_span(m, g, r, s) } else { bs_find(m, g, r, s) }
    if found && bs_batch(m, g, outer, s) { bs_emit(m, g, r, outer, s) }
}
