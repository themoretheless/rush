// A tensor product followed by a single strided read of the result.
// The allocation, the check of the original index and the scalar
// fallback stay in place. The kernel can write the required rows
// contiguously by using a larger leading dimension. Only its output
// needs the new index. Never change which columns make up a dot product.
struct RowView {
    record: int, rows: int, cols: int, result: int, pitch: int,
    scale: int, replay: int, test: int, accept: int, join: int,
    read: int, step: int
}

fn sr_step(m: Ir, iv: int, pre: int, body: int) -> bool {
    if !lp_is_phi(m, iv) || m.ins.ty[iv] != T_I64() || m.ins.b[iv] != 2 || !lp_const_is(m, lp_phi_of(m, iv, pre), 0) { return false }
    let next = lp_phi_of(m, iv, body)
    return next >= 0 && m.ins.op[next] == O_ADD() && m.ins.a[next] == iv && lp_const_is(m, m.ins.b[next], 1)
}

// This is the test emitted by row_replay. Only its branch into the
// scalar fallback may observe the integer representation of the rows.
fn sr_replay(m: Ir, o: Opt, call: int, mut s: RowView) -> bool {
    let enter = m.ins.nx[call]
    if enter < 0 || m.ins.op[enter] != O_JMP() { return false }
    let head = m.ins.b[enter]
    let end = m.blk.last[head]
    if m.ins.op[end] != O_BR() || n_preds(o.g, head) != 2 { return false }
    let body = m.ins.b[end]
    let back = m.blk.last[body]
    if m.ins.op[back] != O_JMP() || m.ins.b[back] != head || n_preds(o.g, body) != 1 { return false }
    s.test = m.ins.a[end]
    if m.ins.op[s.test] != O_ICMP() || m.ins.k[s.test] != C_LT() + (T_I64() << 8) || m.ins.b[s.test] != s.rows { return false }
    let iv = m.ins.a[s.test]
    let bad = m.blk.first[head]
    let pre = m.ins.blk[call]
    if !sr_step(m, iv, pre, body) || !lp_is_phi(m, bad) || m.ins.nx[bad] != iv || m.ins.nx[iv] != s.test { return false }
    if m.ins.nx[s.test] != end || o.uses.d[bad] != 2 || o.uses.d[iv] != 3 || !one_use(o, s.test) { return false }
    if !lp_const_is(m, lp_phi_of(m, bad, pre), 0) { return false }
    s.replay = m.blk.first[body]
    let v = s.replay
    if m.ins.op[v] != O_LOAD() || m.ins.a[v] != s.result || m.ins.b[v] != iv || m.ins.x[v] != 0 { return false }
    if m.ins.k[v] != (if s.scale == 2 { M_U32() } else { M_I64() }) + (s.scale << 4) || o.uses.d[v] != 2 { return false }
    let mag = m.ins.nx[v]
    if m.ins.op[mag] != O_AND() || m.ins.a[mag] != v || !one_use(o, mag) { return false }
    let ty = m.ins.ty[v]
    let sign = if s.scale == 2 { 0 - (1 << 31) } else { 1 << 63 }
    if !lp_const_is(m, m.ins.b[mag], if s.scale == 2 { (1 << 31) - 1 } else { MAX64() }) { return false }
    let nan = m.ins.nx[mag]
    if m.ins.op[nan] != O_ICMP() || m.ins.k[nan] != C_UGT() + (ty << 8) || m.ins.a[nan] != mag || !one_use(o, nan) { return false }
    if !lp_const_is(m, m.ins.b[nan], if s.scale == 2 { 255 << 23 } else { 2047 << 52 }) { return false }
    let zero = m.ins.nx[nan]
    if m.ins.op[zero] != O_ICMP() || m.ins.k[zero] != C_EQ() + (ty << 8) || m.ins.a[zero] != v || !one_use(o, zero) { return false }
    if !lp_const_is(m, m.ins.b[zero], sign) { return false }
    let pair = m.ins.nx[zero]
    if m.ins.op[pair] != O_OR() || other_operand(m, pair, zero) != nan || !one_use(o, pair) { return false }
    let flag = m.ins.nx[pair]
    if m.ins.op[flag] != O_OR() || other_operand(m, flag, pair) != bad || !one_use(o, flag) { return false }
    if lp_phi_of(m, bad, body) != flag || m.ins.nx[flag] != lp_phi_of(m, iv, body) || m.ins.nx[m.ins.nx[flag]] != back { return false }
    s.accept = m.ins.c[end]
    let br = m.blk.first[s.accept]
    if m.ins.op[br] != O_BR() || m.ins.a[br] != bad || n_preds(o.g, s.accept) != 1 { return false }
    s.join = m.ins.c[br]
    return n_preds(o.g, s.join) == 2
}

// An actual region allocation and six stores into a private argument
// record. Neither arm of the allocator can leak an alias of the result.
fn sr_storage(m: Ir, o: Opt, call: int, mut s: RowView) -> bool {
    if m.ins.b[call] != 1 { return false }
    let slot = use_at(m, call, 0)
    if slot < 0 || m.ins.op[slot] != O_SLOT() || m.ins.x[slot] != 48 || o.uses.d[slot] != 7 { return false }
    mut v = call
    for i in irange(0, 6) {
        v = m.ins.pv[v]
        if !rc_field(m, v, O_STORE(), slot, 40 - i * 8) { return false }
        if i == 0 { s.result = m.ins.c[v] }
        if i == 2 { s.pitch = v }
        if i == 4 { s.cols = m.ins.c[v] }
    }
    s.record = v
    s.rows = m.ins.c[v]
    if m.ins.c[s.pitch] != s.cols || !lp_is_phi(m, s.result) || m.ins.b[s.result] != 2 || o.uses.d[s.result] != 4 { return false }
    let p = use_at(m, s.result, 0)
    let q = use_at(m, s.result, 1)
    let head = if m.ins.op[p] == O_LOAD() { p } else { q }
    let more = if head == p { q } else { p }
    if !rc_more(m, more) || o.uses.d[more] != 1 || o.uses.d[head] != 2 { return false }
    let home = use_at(m, more, 0)
    return m.ins.op[home] == O_SLOT() && rc_allocation(m, o, home, use_at(m, more, 1), head) == s.result
}

// Prove the loop bound rather than assuming an arbitrary wrapping
// multiplication by the stride is an index in the packed result.
fn sr_bound(m: Ir, s: RowView, n: int) -> bool {
    if m.ins.op[n] != O_SELECT() || !lp_const_is(m, m.ins.c[n], 0) { return false }
    let test = m.ins.a[n]
    if m.ins.op[test] != O_ICMP() || m.ins.k[test] != C_GT() + (T_I64() << 8) { return false }
    if m.ins.a[test] != s.rows || !lp_const_is(m, m.ins.b[test], 0) { return false }
    let ceil = m.ins.b[n]
    if m.ins.op[ceil] != O_ADD() || !lp_const_is(m, m.ins.b[ceil], 1) { return false }
    let div = m.ins.a[ceil]
    if m.ins.op[div] == O_SHR() {
        let k = m.ins.b[div]
        if !lp_is_const(m, k) || m.ins.x[k] < 1 || m.ins.x[k] > 8 || 1 << m.ins.x[k] != s.step { return false }
    } else if m.ins.op[div] != O_UDIV() || !lp_const_is(m, m.ins.b[div], s.step) { return false }
    let last = m.ins.a[div]
    return m.ins.op[last] == O_ADD() && m.ins.a[last] == s.rows && lp_const_is(m, m.ins.b[last], 0 - 1)
}

// The two other uses of the allocation must be a scalar fallback
// store and one full-width load. A second reader needs the full result.
fn sr_consumer(m: Ir, o: Opt, mut s: RowView) -> bool {
    let fmt = if s.scale == 2 { M_F32() } else { M_F64() }
    mut store = 0 - 1
    for i in irange(0, o.g.order.n) {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            let op = m.ins.op[v]
            if (op == O_LOAD() || op == O_STORE()) && m.ins.a[v] == s.result && v != s.replay {
                if m.ins.x[v] != 0 || m.ins.b[v] < 0 || lp_mem_scale(m, v) != s.scale { return false }
                if m.ins.k[v] >= 256 || lp_mem_size(lp_mem_fmt(m, v)) != 1 << s.scale { return false }
                if op == O_LOAD() {
                    if s.read >= 0 { return false }
                    s.read = v
                } else {
                    if store >= 0 || lp_mem_fmt(m, v) != fmt { return false }
                    store = v
                }
            }
            v = m.ins.nx[v]
        }
    }
    if s.read < 0 || store < 0 { return false }
    let slow = m.ins.b[m.blk.first[s.accept]]
    if slow == s.join || !dominates(o.g, slow, m.ins.blk[store]) { return false }
    let scaled = m.ins.b[s.read]
    s.step = dm_scale(m, scaled)
    if s.step < 2 { return false }
    let iv = m.ins.a[scaled]
    let body = m.ins.blk[s.read]
    let pre = m.blk.last[s.join]
    if m.ins.op[pre] != O_JMP() || !sr_step(m, iv, s.join, body) { return false }
    let head = m.ins.b[pre]
    let br = m.blk.last[head]
    if m.ins.blk[iv] != head || n_preds(o.g, head) != 2 || n_preds(o.g, body) != 1 { return false }
    if m.ins.op[br] != O_BR() || m.ins.b[br] != body { return false }
    let test = m.ins.a[br]
    return m.ins.op[test] == O_ICMP() && m.ins.a[test] == iv && m.ins.k[test] == C_LT() + (T_I64() << 8) && sr_bound(m, s, m.ins.b[test])
}

fn sr_apply(mut m: Ir, o: Opt, s: RowView) {
    // The guarded GEMV path has 2..2^40 rows and 32..16384 columns.
    // The stride is at most 256. Neither arithmetic operation can wrap.
    let at = s.record
    let step = put_number(m, at, T_I64(), s.step)
    let one = put_number(m, at, T_I64(), 1)
    let last = put_in(m, at, O_SUB(), T_I64(), s.rows, one, 0, 0)
    let div = put_in(m, at, O_UDIV(), T_I64(), last, step, 0, 0)
    let count = put_in(m, at, O_ADD(), T_I64(), div, one, 0, 0)
    m.ins.c[at] = count
    let pitch = put_in(m, at, O_MUL(), T_I64(), s.cols, step, 0, 0)
    m.ins.c[s.pitch] = pitch
    m.ins.b[s.test] = count
    let packed = lp_phi(m, s.join, T_I32())
    for i in irange(0, 2) {
        let b = pred_at(o.g, s.join, i)
        lp_phi_add(m, packed, b, put_number(m, m.blk.last[b], T_I32(), b2i(b == s.accept)))
    }
    let old = m.ins.b[s.read]
    let idx = put_in(m, s.read, O_SELECT(), T_I64(), packed, m.ins.a[old], 0, 0)
    m.ins.c[idx] = old
    m.ins.b[s.read] = idx
}

fn sampled_products(mut m: Ir, mut o: Opt) -> bool {
    if m.dense != 0 { return false }
    mut checked = 0
    mut changed = false
    for i in irange(0, o.g.order.n) {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            if m.ins.op[v] == O_CALLX() && m.ins.b[v] == 1 {
                let name = m.ins.x[v]
                let narrow = name_is(m.names, name, "rt_product_gemv_f32")
                if (narrow || name_is(m.names, name, "rt_product_gemv_f64")) && lp_has(m.products, v) {
                    if checked == 8 { return changed }
                    checked += 1
                    count_uses(m, o)
                    mut s = RowView { record: 0, rows: 0, cols: 0, result: 0, pitch: 0,
                        scale: if narrow { 2 } else { 3 }, replay: 0, test: 0, accept: 0, join: 0, read: 0 - 1, step: 0 }
                    if sr_storage(m, o, v, s) && sr_replay(m, o, v, s) && sr_consumer(m, o, s) {
                        sr_apply(m, o, s)
                        changed = true
                    }
                }
            }
            v = m.ins.nx[v]
        }
    }
    return changed
}
