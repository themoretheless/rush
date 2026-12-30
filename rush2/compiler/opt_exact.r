// A dot product over small whole numbers can be maintained exactly even
// in a strict floating loop. Check the operands once after the first scan
// (so each address has already been read), and check every new value.
// Up to 2^20 products of magnitude at most 2^32, including every partial
// sum and the total with one term removed, are exactly representable.
// With a +0 seed an exact zero is always +0, even for signed zero inputs.
//
// Failure leaves the original ordered FMA loop in charge for good. In
// particular, fractional data usually costs just one extra pair of loads.

fn dx_read(m: Ir, g: Cfg, t: Twin, v: int, iv: int) -> bool {
    if m.ins.op[v] != O_LOAD() || m.ins.blk[v] != t.body || m.ins.b[v] != iv || m.ins.x[v] != 0 { return false }
    if (m.ins.k[v] & (MF_ANY() + MF_RO())) != 0 || lp_mem_fmt(m, v) != M_F64() || lp_mem_scale(m, v) != 3 { return false }
    return !lp_varies(g, m, t.r, m.ins.a[v])
}

// The only value that can escape this loop is its final sum.
fn dx_scan(m: Ir, mut g: Cfg, t: Twin, mut d: Delta) -> bool {
    if !dt_range(m, g, t, d, false) { return false }
    let next = m.ins.a[t.go]
    if lp_is_phi(m, m.blk.first[t.last]) { return false }
    mut v = m.blk.first[t.body]
    while v != m.blk.last[t.body] && m.ins.op[v] != O_FMA() { v = m.ins.nx[v] }
    if m.ins.op[v] != O_FMA() || m.ins.ty[v] != T_F64() { return false }
    let acc = m.ins.c[v]
    if !lp_is_phi(m, acc) || m.ins.blk[acc] != t.body || lp_phi_of(m, acc, t.body) != v { return false }
    let init = lp_phi_of(m, acc, t.head)
    if init < 0 || m.ins.op[init] != O_CONST() || m.ins.x[init] != 0 { return false }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if !dx_read(m, g, t, a, d.iv) || !dx_read(m, g, t, b, d.iv) { return false }
    if d.base != m.ins.a[a] && d.base != m.ins.a[b] || m.ins.a[a] == m.ins.a[b] { return false }
    mut p = m.blk.first[t.body]
    while p != m.blk.last[t.body] {
        if p != d.iv && p != next && p != t.go && p != a && p != b && p != acc && p != v { return false }
        p = m.ins.nx[p]
    }
    lp_far_uses(m, g, t.inner)
    mut i = 0
    while i < g.w.z.n {
        if g.w.z.d[i] != v { return false }
        i += 3
    }
    d.term = v
    return i > 0
}

fn dx_whole(mut m: Ir, g: Cfg, x: int, limit: int) -> int {
    let a = lp_un(m, g, O_FABS(), T_F64(), x)
    let i = lp_un(m, g, O_FTRUNC(), T_F64(), x)
    let small = put_in(m, g.w.at, O_FCMP(), T_I32(), a, limit, 0, C_LE() + (T_F64() << 8))
    let whole = put_in(m, g.w.at, O_FCMP(), T_I32(), x, i, 0, C_EQ() + (T_F64() << 8))
    return lp_both(m, g, small, whole)
}

fn dx_load(mut m: Ir, g: Cfg, base: int, i: int) -> int {
    return put_in(m, g.w.at, O_LOAD(), T_F64(), base, i, 0, M_F64() + (3 << 4))
}

fn dx_dot(mut m: Ir, mut g: Cfg, t: Twin, mut d: Delta) {
    if m.ins.x[d.put] != 0 || d.shift != 3 || lp_mem_scale(m, d.put) != 3 || !dx_scan(m, g, t, d) { return }
    let a = m.ins.a[m.ins.a[d.term]]
    let b = m.ins.a[m.ins.b[d.term]]
    let other = if a == d.base { b } else { a }
    let pre = g.w.t.pre.d[t.r]
    let ty = T_I64()
    let ft = T_F64()
    lp_at_end(g, m, pre)
    let zero = lp_int(m, g, ty, 0)
    let no = lp_int(m, g, T_I32(), 0)
    let yes = lp_int(m, g, T_I32(), 1)
    let limit = lp_int(m, g, ft, (1023 + 16) << 52)
    let size = lp_bin(m, g, O_SHL(), ty, d.end, lp_int(m, g, ty, 3))
    let small = lp_cmp(m, g, C_ULT(), lp_addi(m, g, d.end, 0 - 1), lp_int(m, g, ty, 1 << 20))
    let ab = lp_cmp(m, g, C_UGE(), lp_bin(m, g, O_SUB(), ty, a, b), size)
    let ba = lp_cmp(m, g, C_UGE(), lp_bin(m, g, O_SUB(), ty, b, a), size)
    let first = hc_phi(m, t.head, T_I32(), pre, lp_both(m, g, small, lp_both(m, g, ab, ba)))
    let ready = hc_phi(m, t.head, T_I32(), pre, no)
    let saved = hc_phi(m, t.head, ft, pre, lp_int(m, g, ft, 0))
    let done = lp_block_before(m, t.last)
    let test = lp_block_before(m, t.last)
    let more = lp_block_before(m, t.last)
    let total = hc_phi(m, t.last, ft, t.head, saved)
    mut k = 0
    while k < g.w.z.n {
        set_use(m, g.w.z.d[k + 1], g.w.z.d[k + 2], total)
        k += 3
    }
    lp_branch(m, t.head, ready, t.last, t.body)
    m.ins.c[m.blk.last[t.body]] = done
    lp_branch(m, done, first, test, t.last)
    let i = hc_phi(m, test, ty, done, zero)
    lp_jmp(m, test, more)
    lp_at_end(g, m, test)
    let x = dx_whole(m, g, dx_load(m, g, a, i), limit)
    let y = dx_whole(m, g, dx_load(m, g, b, i), limit)
    lp_branch(m, test, lp_both(m, g, x, y), more, t.last)
    m.cur = more
    let next = ir_bin(m, O_ADD(), ty, i, ir_const(m, ty, 1))
    lp_phi_add(m, i, more, next)
    ir_br(m, ir_cmp(m, C_LT(), ty, next, d.end), test, t.last)

    let valid = hc_phi(m, t.last, T_I32(), t.head, yes)
    lp_phi_add(m, valid, done, no)
    lp_phi_add(m, valid, test, no)
    lp_phi_add(m, valid, more, yes)
    lp_phi_add(m, total, done, d.term)
    lp_phi_add(m, total, test, d.term)
    lp_phi_add(m, total, more, d.term)

    // On the slow path read only element zero, always visited by the loop.
    lp_at(g, d.put)
    let ok = lp_both(m, g, valid, lp_cmp(m, g, C_ULT(), d.index, d.end))
    let at = lp_select(m, g, ok, d.index, zero)
    let old = dx_load(m, g, d.base, at)
    let factor = dx_load(m, g, other, at)
    let value = m.ins.c[d.put]
    let rest = lp_bin(m, g, O_FSUB(), ft, total, lp_bin(m, g, O_FMUL(), ft, old, factor))
    let sum = lp_bin(m, g, O_FADD(), ft, rest, lp_bin(m, g, O_FMUL(), ft, value, factor))
    lp_phi_add(m, first, t.last, no)
    lp_phi_add(m, ready, t.last, lp_both(m, g, ok, dx_whole(m, g, value, limit)))
    lp_phi_add(m, saved, t.last, sum)
    lp_did(g, LD_DELTA())
}
