// Validation of a private UTF-8 buffer across checked byte edits.
// A valid sequence has no ASCII bytes inside multibyte characters.
// Replacing ASCII with ASCII therefore preserves success. The old byte
// matters just as much as the new one. Never reuse an error position.

struct TextCheck {
    base: int, len: int, call: int, valid: int, stop: int, edits: Ints
}

// A copy into a new region allocation. Accept both the direct call and
// the two arms emitted by mem_alloc when the region already exists.
fn vt_private(m: Ir, p: int) -> bool {
    mut more = p
    if lp_is_phi(m, p) {
        if m.ins.b[p] != 2 { return false }
        let i = b2i(!rc_more(m, use_at(m, p, 0)))
        more = use_at(m, p, i)
        if !rc_more(m, more) { return false }
        let slot = use_at(m, more, 0)
        let a = use_at(m, p, 1 - i)
        if !rc_field(m, a, O_LOAD(), slot, 0) { return false }
        let w = m.blk.first[lp_phi_from(m, p, 1 - i)]
        if !rc_field(m, w, O_STORE(), slot, 0) { return false }
        let end = m.ins.c[w]
        if m.ins.op[end] != O_ADD() || m.ins.a[end] != a || m.ins.b[end] != use_at(m, more, 1) { return false }
    } else if !rc_more(m, p) { return false }
    let slot = use_at(m, more, 0)
    return m.ins.op[slot] == O_SLOT() && m.ins.x[slot] == 48
}

// Fixed spill slots are checked for disjointness once at loop entry.
fn vt_slot(m: Ir, v: int) -> bool {
    if m.ins.op[v] != O_STORE() || m.ins.b[v] >= 0 || !lp_is_const(m, m.ins.c[v]) { return false }
    let p = m.ins.a[v]
    return m.ins.op[p] == O_SLOT() && m.ins.x[v] >= 0 && m.ins.x[v] <= m.ins.x[p] - lp_mem_size(lp_mem_fmt(m, v))
}

fn vt_other(m: Ir, v: int) -> bool {
    return lp_is_call(m.ins.op[v]) || (lp_effect(m, v) & (EF_STORE() + EF_WRITES() + EF_BARRIER())) != 0
}

fn vt_ready(m: Ir, g: Cfg, r: int, t: TextCheck) -> bool {
    let pre = g.w.t.pre.d[r]
    if lp_varies(g, m, r, t.len) || lp_varies(g, m, r, t.base) || !vt_private(m, t.base) { return false }
    let b = m.ins.blk[t.base]
    if b != pre && (n_preds(g, pre) != 1 || pred_at(g, pre, 0) != b) { return false }
    let cp = m.ins.nx[t.base]
    if cp < 0 || m.ins.op[cp] != O_MCOPY() || m.ins.a[cp] != t.base || m.ins.c[cp] != t.len { return false }
    mut v = m.ins.nx[cp]
    mut span = false
    while v >= 0 {
        if m.ins.op[v] == O_EXTENT() && m.ins.a[v] == t.base && m.ins.b[v] == t.len && m.ins.x[v] == 1 { span = true }
        if vt_other(m, v) && !vt_slot(m, v) { return false }
        if is_term(m, v) && m.ins.blk[v] != pre { v = m.blk.first[pre] } else { v = m.ins.nx[v] }
    }
    return span
}

fn vt_edit(m: Ir, t: TextCheck, v: int) -> bool {
    if m.ins.op[v] != O_STORE() || m.ins.a[v] != t.base || m.ins.x[v] != 0 || (m.ins.k[v] & 65535) != M_U8() { return false }
    let c = m.ins.pv[v]
    if c < 0 || m.ins.op[c] != O_CHKIDX() || m.ins.b[c] != t.len || m.ins.ty[m.ins.c[v]] != T_I64() { return false }
    let i = m.ins.b[v]
    return i == m.ins.a[c] || (i < 0 && lp_const_is(m, m.ins.a[c], 0))
}

// Read the old value only after both a successful full validation
// and the original index check. If a call or alias has invalidated
// the proof, do not introduce a read even at an address being written.
fn vt_keep(mut m: Ir, mut g: Cfg, t: TextCheck, i: int) {
    let v = t.edits.d[i]
    let state = t.edits.d[i + 1]
    let result = t.edits.d[i + 2]
    let b = m.ins.blk[v]
    let check = m.ins.pv[v]
    lp_at(g, check)
    let known = lp_cmp(m, g, C_EQ(), state, lp_int(m, g, T_I32(), 1))
    let store = split_after(m, check)
    let look = lp_block_before(m, store)
    lp_branch(m, b, known, look, store)
    lp_jmp(m, look, store)
    lp_at_end(g, m, look)
    let old = lp_put(m, g, ins_free(m, O_LOAD(), T_I64(), t.base, m.ins.b[v], 0 - 1, 0, M_U8()))
    let both = lp_bin(m, g, O_OR(), T_I64(), old, m.ins.c[v])
    let bit = lp_bin(m, g, O_AND(), T_I64(), both, lp_int(m, g, T_I64(), 128))
    let ascii = lp_cmp(m, g, C_EQ(), bit, lp_int(m, g, T_I64(), 0))
    ins_link_before(m, result, v)
    lp_phi_add(m, result, b, state)
    lp_phi_add(m, result, look, ascii)
}

fn vt_step(mut m: Ir, mut g: Cfg, mut t: TextCheck, v: int, state: int) -> int {
    if v == t.call {
        lp_at(g, m.ins.nx[v])
        let ok = lp_cmp(m, g, C_EQ(), v, t.valid)
        return lp_select(m, g, lp_cmp(m, g, C_EQ(), state, t.stop), t.stop, ok)
    }
    if vt_edit(m, t, v) {
        // Reserve the join value now. Split the block after the state
        // has been threaded through all original edges.
        let result = ins_free(m, O_PHI(), T_I32(), m.pool.n, 0, 0 - 1, 0, 0)
        ints_push(t.edits, v)
        ints_push(t.edits, state)
        ints_push(t.edits, result)
        return result
    }
    if vt_other(m, v) && !vt_slot(m, v) { return t.stop }
    return state
}

fn vt_loop(mut m: Ir, mut g: Cfg, r: int) {
    let h = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    let n = g.w.t.count.d[r]
    if n < 2 || n > 96 || pre < 0 || g.w.t.latch.d[r] < 0 || lp_block(g.w.t, r, 0) != h { return }
    let br = m.blk.last[h]
    if m.ins.op[br] != O_BR() || m.ins.b[br] == m.ins.c[br] { return }
    let check = m.ins.b[br]
    let call = m.blk.first[check]
    if m.ins.op[call] != O_CALLX() || m.ins.b[call] != 2 || m.ins.ty[call] != T_I64() || !name_is(m.names, m.ins.x[call], "rk_utf8_check") { return }
    if !lp_in(g.w.t, check, r) || n_preds(g, check) != 1 { return }
    mut t = TextCheck { base: use_at(m, call, 0), len: use_at(m, call, 1), call: call, valid: 0, stop: 0, edits: ints_new(12) }
    if m.ins.ty[t.base] != T_I64() || m.ins.ty[t.len] != T_I64() || !vt_ready(m, g, r, t) { return }
    mut edits = 0
    mut slots = ints_new(8)
    for i in irange(0, n) {
        let b = lp_block(g.w.t, r, i)
        for j in irange(0, n_preds(g, b)) {
            let from = pred_at(g, b, j)
            if !lp_in(g.w.t, from, r) && from != pre { return }
        }
        mut v = m.blk.first[b]
        while v >= 0 {
            if vt_edit(m, t, v) { edits += 1 }
            if vt_slot(m, v) {
                let p = m.ins.a[v]
                if lp_varies(g, m, r, p) { return }
                mut found = false
                for j in irange(0, slots.n) { if slots.d[j] == p { found = true } }
                if !found { ints_push(slots, p) }
            }
            v = m.ins.nx[v]
        }
    }
    if edits == 0 || edits > 8 || slots.n > 8 { return }
    lp_at_end(g, m, pre)
    t.valid = lp_int(m, g, T_I64(), 0 - 1)
    // 0 needs a scan, 1 means valid, 2 disables reuse permanently.
    mut entry = lp_int(m, g, T_I32(), 0)
    t.stop = lp_int(m, g, T_I32(), 2)
    for i in irange(0, slots.n) {
        let p = slots.d[i]
        let size = lp_int(m, g, T_I64(), m.ins.x[p])
        let left = lp_cmp(m, g, C_UGE(), lp_bin(m, g, O_SUB(), T_I64(), p, t.base), t.len)
        let right = lp_cmp(m, g, C_UGE(), lp_bin(m, g, O_SUB(), T_I64(), t.base, p), size)
        entry = lp_select(m, g, lp_both(m, g, left, right), entry, t.stop)
    }
    // Thread the state through every control-flow edge. Unknown calls,
    // aliases and barriers turn it off on that path for the rest of the loop.
    lp_copies(g, m)
    mut inputs = ints_new(n)
    for i in irange(0, n) {
        let b = lp_block(g.w.t, r, i)
        // The validator has the header as its only predecessor.
        let start = if b == check { g.w.c.blk.d[h] } else { lp_phi(m, b, T_I32()) }
        ints_push(inputs, start)
        mut state = start
        mut v = m.blk.first[b]
        while v >= 0 {
            state = vt_step(m, g, t, v, state)
            v = m.ins.nx[v]
        }
        g.w.c.blk.d[b] = state
    }
    for i in irange(0, n) {
        let b = lp_block(g.w.t, r, i)
        if b == check { continue }
        for j in irange(0, n_preds(g, b)) {
            let from = pred_at(g, b, j)
            lp_phi_add(m, inputs.d[i], from, if from == pre { entry } else { g.w.c.blk.d[from] })
        }
    }
    lp_at_end(g, m, h)
    let reuse = lp_cmp(m, g, C_EQ(), g.w.c.blk.d[h], lp_int(m, g, T_I32(), 1))
    let test = lp_block_before(m, check)
    let scan = lp_block_before(m, check)
    lp_turn(m, h, check, test)
    lp_branch(m, test, reuse, check, scan)
    let result = lp_twin(m, call)
    ins_link_last(m, result, scan)
    lp_jmp(m, scan, check)
    // Reuse the call result number for the join of the two answers.
    m.ins.op[call] = O_PHI()
    m.ins.a[call] = m.pool.n
    m.ins.b[call] = 0
    m.ins.c[call] = 0 - 1
    m.ins.x[call] = 0
    m.ins.k[call] = 0
    lp_phi_add(m, call, test, t.valid)
    lp_phi_add(m, call, scan, result)
    for i in irange(0, edits) { vt_keep(m, g, t, i * 3) }
    lp_did(g, LD_TEXT())
}
