// Repeated pointwise multiply-adds with an observation after each sweep.
//
//   for r in 0..rounds {
//       let a = ...                 // can depend on previous samples
//       for i in 0..n { y[i] += a * x[i] }
//       h = ... y[j] ...
//   }
//
// Once the original sweep has established that all elements are accessible,
// save trips through memory by doing several updates per load. First get the
// coefficients for the group: replay the preceding updates on each sampled
// element, starting from the still untouched arrays. Failed checks go back
// to one ordinary sweep. Nothing has been written, even when the last check
// fails. Then do the group on every element, in order, and leave the final
// sample to the original latch. No reassociation or inverse floating ops.

fn SWEEP_GROUP() -> int { return 6 }

struct Sweeps {
    iv: int, n: int, round: int, limit: int,
    x: int, y: int, alpha: int, first: bool, fmt: int, scale: int, sample: int
}

fn batch_body(m: Ir, g: Cfg, t: Twin, mut s: Sweeps) -> bool {
    mut d = dt_new()
    if !dt_range(m, g, t, d, false) { return false }
    s.iv = d.iv
    s.n = d.end
    mut put = m.blk.first[t.body]
    while put >= 0 && m.ins.op[put] != O_STORE() { put = m.ins.nx[put] }
    if put < 0 || (m.ins.k[put] & MF_FREE()) != 0 { return false }
    s.fmt = lp_mem_fmt(m, put)
    if s.fmt != M_F32() && s.fmt != M_F64() { return false }
    s.scale = if s.fmt == M_F32() { 2 } else { 3 }
    let z = m.ins.c[put]
    if m.ins.op[z] != O_FMA() || m.ins.blk[z] != t.body { return false }
    let old = m.ins.c[z]
    s.first = m.ins.blk[m.ins.a[z]] != t.body
    let x = if s.first { m.ins.b[z] } else { m.ins.a[z] }
    s.alpha = if s.first { m.ins.a[z] } else { m.ins.b[z] }
    if m.ins.blk[s.alpha] == t.body { return false }
    if m.ins.op[x] != O_LOAD() || m.ins.blk[x] != t.body || m.ins.op[old] != O_LOAD() || m.ins.blk[old] != t.body { return false }
    s.x = m.ins.a[x]
    s.y = m.ins.a[put]
    if m.ins.a[old] != s.y || s.x == s.y || lp_varies(g, m, t.r, s.x) || lp_varies(g, m, t.r, s.y) { return false }
    mut v = m.blk.first[t.body]
    while v != m.blk.last[t.body] {
        if v == x || v == old || v == put {
            if m.ins.b[v] != s.iv || m.ins.x[v] != 0 || lp_mem_scale(m, v) != s.scale || lp_mem_fmt(m, v) != s.fmt { return false }
            if (m.ins.k[v] & MF_ANY()) != 0 { return false }
        } else if v != s.iv && v != z && v != m.ins.a[t.go] && v != t.go { return false }
        v = m.ins.nx[v]
    }
    return true
}

// Read-only data, with a proven range even on the speculative path.
fn batch_table(m: Ir, v: int) -> bool {
    let n = sy_size(m, m.ins.a[v])
    let i = m.ins.b[v]
    if n <= 0 || m.ins.x[v] != 0 || i < 0 || m.ins.op[i] != O_AND() || !lp_is_const(m, m.ins.b[i]) { return false }
    let mask = m.ins.x[m.ins.b[i]]
    let size = lp_mem_size(lp_mem_fmt(m, v))
    return size > 0 && n >= size && mask >= 0 && mask <= ((n - size) >> lp_mem_scale(m, v))
}

fn batch_round(m: Ir, g: Cfg, t: Twin, mut s: Sweeps) -> bool {
    let end = m.blk.last[t.last]
    if m.ins.op[end] != O_BR() || m.ins.b[end] != t.head { return false }
    let c = m.ins.a[end]
    if m.ins.op[c] != O_ICMP() || m.ins.k[c] != C_LT() + (T_I64() << 8) { return false }
    let next = m.ins.a[c]
    s.limit = m.ins.b[c]
    if lp_varies(g, m, t.r, s.limit) || m.ins.op[next] != O_ADD() || m.ins.blk[next] != t.last || !lp_const_is(m, m.ins.b[next], 1) { return false }
    s.round = m.ins.a[next]
    if !lp_is_phi(m, s.round) || m.ins.blk[s.round] != t.head || lp_phi_of(m, s.round, t.last) != next { return false }
    if !lp_const_is(m, lp_phi_of(m, s.round, g.w.t.pre.d[t.r]), 0) { return false }
    for k in irange(0, 2) {
        let b = if k == 0 { t.head } else { t.last }
        mut v = m.blk.first[b]
        while v != m.blk.last[b] {
            let op = m.ins.op[v]
            if op == O_PHI() {
                if k != 0 || m.ins.blk[lp_phi_of(m, v, t.last)] != t.last { return false }
            } else if op == O_LOAD() {
                if (m.ins.k[v] & MF_ANY()) != 0 { return false }
                if k == 1 && m.ins.a[v] == s.y {
                    if s.sample >= 0 || m.ins.x[v] != 0 || lp_mem_scale(m, v) != s.scale || m.ins.b[v] < 0 || m.ins.ty[m.ins.b[v]] != T_I64() { return false }
                    let bits = if s.fmt == M_F32() { M_I32() } else { M_I64() }
                    let fmt = lp_mem_fmt(m, v)
                    if fmt != s.fmt && fmt != bits && !(bits == M_I32() && fmt == M_U32()) { return false }
                    s.sample = v
                } else if !batch_table(m, v) { return false }
            } else if !(op == O_CONST() || op == O_CHKIDX() || op == O_CHK() ||
                       op >= O_ADD() && op <= O_TRUNC() || op >= O_FADD() && op <= O_FNMA() ||
                       op >= O_SITOF() && op <= O_SELECT()) { return false }
            v = m.ins.nx[v]
        }
    }
    return s.sample >= 0
}

// Only the last block can export results, and it must not use a value
// of the inner loop. This includes exit phis just behind either loop.
fn batch_uses(m: Ir, g: Cfg, t: Twin) -> bool {
    for k in irange(0, g.order.n) {
        let b = g.order.d[k]
        if b == t.body { continue }
        mut v = m.blk.first[b]
        while v >= 0 {
            for j in irange(0, n_uses(m, v)) {
                let u = use_at(m, v, j)
                if u >= 0 && (m.ins.blk[u] == t.body || b != t.head && b != t.last && m.ins.blk[u] == t.head) { return false }
            }
            v = m.ins.nx[v]
        }
    }
    return true
}

fn batch_safe(mut m: Ir, mut g: Cfg, t: Twin, s: Sweeps) -> int {
    lp_at_end(g, m, g.w.t.pre.d[t.r])
    let span = lp_bin(m, g, O_SHL(), T_I64(), s.n, lp_int(m, g, T_I64(), s.scale))
    let xy = lp_cmp(m, g, C_UGE(), lp_sub(m, g, s.x, s.y), span)
    let yx = lp_cmp(m, g, C_UGE(), lp_sub(m, g, s.y, s.x), span)
    let size = lp_cmp(m, g, C_ULE(), lp_addi(m, g, s.n, 0 - 64), lp_int(m, g, T_I64(), (1 << 40) - 64))
    let room = lp_cmp(m, g, C_GT(), s.limit, lp_int(m, g, T_I64(), SWEEP_GROUP()))
    return lp_both(m, g, lp_both(m, g, xy, yx), lp_both(m, g, size, room))
}

// Replay on one cell, preserving even the operand order of the FMA.
fn batch_cell(mut m: Ir, s: Sweeps, index: int, alphas: Ints) -> int {
    let ty = m.ins.ty[s.alpha]
    let k = s.fmt + (s.scale << 4)
    let x = ir_load(m, ty, s.x, index, 0, k)
    mut y = ir_load(m, ty, s.y, index, 0, k)
    for i in irange(0, alphas.n) {
        let a = alphas.d[i]
        y = if s.first { emit(m, O_FMA(), ty, a, x, y, 0, 0) } else { emit(m, O_FMA(), ty, x, a, y, 0, 0) }
    }
    return y
}

fn batch_check(mut m: Ir, t: Twin, ok: int, slow: int) {
    let more = lp_block_before(m, t.body)
    ir_br(m, ok, more, slow)
    m.cur = more
}

// Simulate the latch and following header. Even a sample with no explicit
// bounds check must be in the range we have updated before replaying it.
fn batch_next(mut m: Ir, mut g: Cfg, t: Twin, s: Sweeps, slow: int) {
    for k in irange(0, 2) {
        let b = if k == 0 { t.last } else { t.head }
        mut v = m.blk.first[b]
        while v != m.blk.last[b] {
            let op = m.ins.op[v]
            if op == O_PHI() {
                lp_is(g, v, lp_got(g, lp_phi_of(m, v, t.last)))
            } else if op == O_CHK() {
                batch_check(m, t, lp_got(g, m.ins.a[v]), slow)
            } else if op == O_CHKIDX() {
                let a = lp_got(g, m.ins.a[v])
                batch_check(m, t, ir_cmp(m, C_ULT(), m.ins.ty[a], a, lp_got(g, m.ins.b[v])), slow)
            } else if v == s.sample {
                let i = lp_got(g, m.ins.b[v])
                let prev = m.ins.pv[v]
                if prev < 0 || m.ins.op[prev] != O_CHKIDX() || m.ins.a[prev] != m.ins.b[v] || m.ins.b[prev] != s.n {
                    batch_check(m, t, ir_cmp(m, C_ULT(), T_I64(), i, s.n), slow)
                }
                mut cell = batch_cell(m, s, i, g.w.h)
                if m.ins.ty[cell] != m.ins.ty[v] {
                    // A word load may sign- or zero-extend to i64.
                    let word = if s.fmt == M_F32() { T_I32() } else { T_I64() }
                    cell = emit(m, O_BITS(), word, cell, 0 - 1, 0 - 1, 0, m.ins.ty[cell])
                    if m.ins.ty[v] != word {
                        cell = ir_un(m, if lp_mem_fmt(m, v) == M_I32() { O_SEXT() } else { O_ZEXT() }, T_I64(), cell)
                    }
                }
                lp_is(g, v, cell)
            } else {
                let copy = lp_twin(m, v)
                lp_map_uses(m, g, copy)
                ins_link_last(m, copy, m.cur)
                lp_is(g, v, copy)
            }
            v = m.ins.nx[v]
        }
    }
}

// Merge the original header and the last simulated header at the latch.
fn batch_join(mut m: Ir, mut g: Cfg, t: Twin, bulk: int) {
    mut v = m.blk.first[t.head]
    while v != m.blk.last[t.head] {
        if m.ins.ty[v] != T_NONE() {
            let p = hc_phi(m, t.last, m.ins.ty[v], t.body, v)
            lp_phi_add(m, p, bulk, lp_got(g, v))
            lp_is(g, v, p)
        }
        v = m.ins.nx[v]
    }
    v = m.blk.first[t.last]
    while lp_is_phi(m, v) { v = m.ins.nx[v] }
    while v >= 0 {
        for j in irange(0, n_uses(m, v)) {
            let u = use_at(m, v, j)
            if u >= 0 && m.ins.blk[u] == t.head { set_use(m, v, j, lp_got(g, u)) }
        }
        v = m.ins.nx[v]
    }
}

// Streaming and scalar FMA need not choose the same NaN payload. With
// finite factors a fused multiply-add can overflow to infinity, but it
// cannot turn a finite or infinite addend into a NaN.
fn batch_finite(mut m: Ir, x: int) -> int {
    let small = m.ins.ty[x] == T_F32()
    let word = if small { T_I32() } else { T_I64() }
    let bits = emit(m, O_BITS(), word, x, 0 - 1, 0 - 1, 0, m.ins.ty[x])
    let mask = ir_const(m, word, if small { 2139095040 } else { 9218868437227405312 })
    return ir_cmp(m, C_NE(), word, ir_bin(m, O_AND(), word, bits, mask), mask)
}

// Validate the arrays just once after the first original sweep. A
// successful group preserves the invariant. Any fallback disables
// grouping for the rest of the loop, including a nonfinite coefficient.
fn batch_open(mut m: Ir, mut g: Cfg, t: Twin, s: Sweeps, bulk: int, slow: int, group: int, safe: int) {
    let pre = g.w.t.pre.d[t.r]
    let enter = lp_block_before(m, group)
    let scan = lp_block_before(m, group)
    let done = lp_block_before(m, group)
    lp_at_end(g, m, pre)
    let zero = lp_int(m, g, T_I32(), 0)
    let one = lp_int(m, g, T_I32(), 1)
    let used = hc_phi(m, t.last, T_I32(), t.body, zero)
    lp_phi_add(m, used, bulk, one)
    let ready = hc_phi(m, t.head, T_I32(), pre, zero)
    lp_phi_add(m, ready, t.last, used)
    lp_at_end(g, m, t.head)
    let first = lp_cmp(m, g, C_EQ(), s.round, lp_int(m, g, T_I64(), 1))
    let possible = lp_bin(m, g, O_OR(), T_I32(), ready, first)
    let more = lp_cmp(m, g, C_ULT(), lp_addi(m, g, s.round, 0 - 1), lp_addi(m, g, s.limit, 0 - SWEEP_GROUP()))
    lp_branch(m, t.head, lp_both(m, g, lp_both(m, g, safe, more), possible), enter, slow)
    lp_branch(m, enter, ready, group, scan)
    m.cur = scan
    let i = hc_phi(m, scan, T_I64(), enter, lp_phi_of(m, s.round, pre))
    let ok = hc_phi(m, scan, T_I32(), enter, one)
    let k = s.fmt + (s.scale << 4)
    let x = batch_finite(m, ir_load(m, m.ins.ty[s.alpha], s.x, i, 0, k))
    let y = batch_finite(m, ir_load(m, m.ins.ty[s.alpha], s.y, i, 0, k))
    let good = ir_bin(m, O_AND(), T_I32(), ok, ir_bin(m, O_AND(), T_I32(), x, y))
    let next = ir_bin(m, O_ADD(), T_I64(), i, m.ins.b[m.ins.a[t.go]])
    lp_phi_add(m, i, scan, next)
    lp_phi_add(m, ok, scan, good)
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), next, s.n), scan, done)
    lp_branch(m, done, good, group, slow)
}

fn batch_loop(mut m: Ir, mut g: Cfg, r: int) {
    if g.w.t.count.d[r] != 3 || lp_size(g, m, r) > 48 { return }
    let t = tw_find(m, g, r)
    if t.r < 0 || t.guarded || n_preds(g, t.last) != 1 { return }
    mut s = Sweeps { iv: 0, n: 0, round: 0, limit: 0, x: 0, y: 0, alpha: 0, first: false, fmt: 0, scale: 0, sample: 0 - 1 }
    if !batch_body(m, g, t, s) || !batch_round(m, g, t, s) || !batch_uses(m, g, t) { return }
    let safe = batch_safe(m, g, t, s)
    lp_copies(g, m)
    g.w.h.n = 0
    let slow = lp_block_before(m, t.body)
    let group = lp_block_before(m, t.body)
    lp_jmp(m, slow, t.body)
    lp_rename_pred(m, t.body, t.head, slow)
    m.cur = group
    for i in irange(0, SWEEP_GROUP()) {
        let a = lp_got(g, s.alpha)
        batch_check(m, t, batch_finite(m, a), slow)
        ints_push(g.w.h, a)
        if i + 1 < SWEEP_GROUP() { batch_next(m, g, t, s, slow) }
    }
    let from = m.cur
    let bulk = lp_block_before(m, t.body)
    let zero = lp_phi_of(m, s.round, g.w.t.pre.d[r])
    ir_jmp(m, bulk)
    m.cur = bulk
    let iv = hc_phi(m, bulk, T_I64(), from, zero)
    let cell = batch_cell(m, s, iv, g.w.h)
    ir_store(m, s.y, iv, cell, 0, s.fmt + (s.scale << 4))
    let next = ir_bin(m, O_ADD(), T_I64(), iv, m.ins.b[m.ins.a[t.go]])
    lp_phi_add(m, iv, bulk, next)
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), next, s.n), bulk, t.last)
    batch_join(m, g, t, bulk)
    batch_open(m, g, t, s, bulk, slow, group, safe)
    lp_did(g, LD_SWEEPS())
}
