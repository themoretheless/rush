// A repeated inclusive prefix sum with one change between scans.
// Changing src[k] by delta leaves dst[0..k] alone and adds delta to
// every entry from k on. Only the stores may leave the scan. The suffix
// loop has no recurrence on the values and can be vectorised.

fn dp_cell(m: Ir, v: int, i: int) -> bool {
    return lp_mem_fmt(m, v) == M_I64() && lp_mem_scale(m, v) == 3 && m.ins.x[v] == 0 && m.ins.b[v] == i
}

fn dp_suffix(mut m: Ir, mut g: Cfg, t: Twin, d: Delta, dst: int, index: int, delta: int) -> int {
    let step = lp_block_before(m, t.last)
    let ty = T_I64()
    let fmt = M_I64() + (3 << 4)
    lp_at_end(g, m, t.head)
    let base = lp_add(m, g, dst, lp_muli(m, g, index, 8))
    let count = lp_sub(m, g, d.end, index)
    let one = lp_int(m, g, ty, 1)
    let i = hc_phi(m, step, ty, t.head, lp_int(m, g, ty, 0))
    m.cur = step
    let x = ir_load(m, ty, base, i, 0, fmt)
    ir_store(m, base, i, ir_bin(m, O_ADD(), ty, x, delta), 0, fmt)
    let next = ir_bin(m, O_ADD(), ty, i, one)
    lp_phi_add(m, i, step, next)
    let go = ir_br(m, ir_cmp(m, C_LT(), ty, next, count), step, t.last)
    m.ins.pos[go] = m.ins.pos[m.blk.last[t.body]]
    return step
}

// For checked addition, each term of magnitude <= floor(2^62 / n)
// keeps every prefix in range. Check the array only at the first
// reuse. A failed proof sends all later scans to the unchanged loop.
fn dp_checked(mut m: Ir, mut g: Cfg, t: Twin, d: Delta, step: int, reuse: int) -> int {
    let pre = g.w.t.pre.d[t.r]
    let ty = T_I64()
    lp_at_end(g, m, pre)
    let yes = lp_int(m, g, T_I32(), 1)
    let no = lp_int(m, g, T_I32(), 0)
    let one = lp_int(m, g, ty, 1)
    let n = lp_bin(m, g, O_UMAX(), ty, d.end, one)
    let bound = lp_bin(m, g, O_UDIV(), ty, lp_int(m, g, ty, 1 << 62), n)
    let width = lp_add(m, g, bound, bound)
    let first = hc_phi(m, t.head, T_I32(), pre, yes)
    let second = hc_phi(m, t.head, T_I32(), pre, no)
    lp_phi_add(m, first, t.last, no)
    lp_phi_add(m, second, t.last, first)
    let check = lp_block_before(m, t.body)
    let test = lp_block_before(m, t.body)
    let more = lp_block_before(m, t.body)
    let slow = lp_block_before(m, t.body)
    let fast = lp_block_before(m, step)
    lp_rename_pred(m, t.body, t.head, slow)
    lp_rename_pred(m, step, t.head, fast)
    lp_jmp(m, slow, t.body)
    lp_jmp(m, fast, step)
    lp_branch(m, t.head, reuse, check, slow)
    lp_branch(m, check, second, test, fast)
    let i = hc_phi(m, test, ty, check, lp_int(m, g, ty, 0))
    m.cur = test
    let x = ir_load(m, ty, d.base, i, 0, M_I64() + (3 << 4))
    ir_br(m, ir_cmp(m, C_ULT(), ty, ir_bin(m, O_ADD(), ty, x, bound), width), more, slow)
    m.cur = more
    let next = ir_bin(m, O_ADD(), ty, i, one)
    lp_phi_add(m, i, more, next)
    ir_br(m, ir_cmp(m, C_LT(), ty, next, d.end), test, fast)
    let allowed = hc_phi(m, t.last, T_I32(), t.body, first)
    lp_phi_add(m, allowed, step, yes)
    lp_at(g, d.put)
    let term = lp_add(m, g, m.ins.c[d.put], bound)
    return lp_both(m, g, allowed, lp_cmp(m, g, C_ULT(), term, width))
}

fn dp_prefix(mut m: Ir, mut g: Cfg, t: Twin, mut d: Delta) -> bool {
    if !dp_cell(m, d.put, d.index) || lp_is_phi(m, m.blk.first[t.last]) { return false }
    if !dt_range(m, g, t, d, false) { return false }
    let ty = T_I64()
    mut phi = 0 - 1
    mut read = 0 - 1
    mut sum = 0 - 1
    mut dst = 0 - 1
    mut v = m.blk.first[t.body]
    while v != m.blk.last[t.body] {
        let op = m.ins.op[v]
        if v != d.iv && v != t.go && v != m.ins.a[t.go] {
            if op == O_PHI() {
                if phi >= 0 || m.ins.ty[v] != ty || lp_varies(g, m, t.r, lp_phi_of(m, v, t.head)) { return false }
                phi = v
            } else if op == O_LOAD() {
                if read >= 0 || m.ins.a[v] != d.base || !dp_cell(m, v, d.iv) { return false }
                if (m.ins.k[v] & (MF_ANY() + MF_RO())) != 0 { return false }
                read = v
            } else if op == O_ADD() || op == O_SADDT() {
                if phi < 0 || read < 0 || lp_phi_of(m, phi, t.body) != v { return false }
                let a = m.ins.a[v]
                let b = m.ins.b[v]
                if !(a == phi && b == read || a == read && b == phi) { return false }
                if op == O_SADDT() && !lp_const_is(m, lp_phi_of(m, phi, t.head), 0) { return false }
                sum = v
            } else if op == O_STORE() {
                if dst >= 0 || sum < 0 || m.ins.c[v] != sum || !dp_cell(m, v, d.iv) { return false }
                dst = m.ins.a[v]
                if lp_varies(g, m, t.r, dst) || dst == d.base || (m.ins.k[v] & MF_FREE()) != 0 { return false }
            } else { return false }
        }
        v = m.ins.nx[v]
    }
    if dst < 0 { return false }
    lp_far_uses(m, g, t.inner)
    if g.w.z.n != 0 { return false }

    let pre = g.w.t.pre.d[t.r]
    lp_at_end(g, m, pre)
    let zero = lp_int(m, g, ty, 0)
    let reuse = hc_phi(m, t.head, T_I32(), pre, lp_int(m, g, T_I32(), 0))
    let index = hc_phi(m, t.head, ty, pre, zero)
    let delta = hc_phi(m, t.head, ty, pre, zero)
    let step = dp_suffix(m, g, t, d, dst, index, delta)
    mut allowed = 0 - 1
    if m.ins.op[sum] == O_SADDT() { allowed = dp_checked(m, g, t, d, step, reuse) }
    else { lp_branch(m, t.head, reuse, step, t.body) }

    lp_at(g, d.put)
    let short = lp_cmp(m, g, C_ULT(), lp_addi(m, g, d.end, 0 - 1), lp_int(m, g, ty, 1 << 31))
    let bytes = lp_muli(m, g, d.end, 8)
    let apart = lp_both(m, g, lp_cmp(m, g, C_ULE(), bytes, lp_sub(m, g, dst, d.base)), lp_cmp(m, g, C_ULE(), bytes, lp_sub(m, g, d.base, dst)))
    let inside = lp_both(m, g, short, lp_cmp(m, g, C_ULT(), d.index, d.end))
    let ok = lp_both(m, g, allowed, lp_both(m, g, inside, apart))
    let value = m.ins.c[d.put]
    // Element zero was read even when the update lies outside the scan.
    let old = lp_twin(m, read)
    let safe_index = lp_select(m, g, ok, d.index, zero)
    m.ins.b[old] = safe_index
    ins_link_before(m, old, d.put)
    lp_phi_add(m, reuse, t.last, ok)
    lp_phi_add(m, index, t.last, d.index)
    lp_phi_add(m, delta, t.last, lp_sub(m, g, value, old))
    lp_did(g, LD_DELTA())
    return true
}
