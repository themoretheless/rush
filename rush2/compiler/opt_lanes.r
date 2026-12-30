// Lanes: masks keep the width of what was compared. The language has one byte for each lane of a mask, so a comparison is cut to bytes and a
// choice between wide lanes extends it again; the operations between the two are done on the wide form.

fn mk_lanes(mut m: Ir, mut o: Opt, op: int, k: int, a: int, b: int) -> int { return gv_put(m, o, ins_free(m, op, T_V(), a, b, 0 - 1, 0, k)) }

// Is every lane of `size` bytes in v either all ones or 0?
fn is_mask(m: Ir, v: int, size: int, left: int) -> bool {
    let op = m.ins.op[v]
    if (op >= O_VCMEQ() && op <= O_VCMHS()) || (op >= O_VFCMEQ() && op <= O_VFCMGE()) { return 1 << m.ins.k[v] >= size }
    if left == 0 { return false }
    if op == O_VNOT() { return is_mask(m, m.ins.a[v], size, left - 1) }
    if op >= O_VAND() && op <= O_VXOR() { return is_mask(m, m.ins.a[v], size, left - 1) && is_mask(m, m.ins.b[v], size, left - 1) }
    if op == O_VSXTL() { return 2 << m.ins.k[v] >= size && is_mask(m, m.ins.a[v], 1 << m.ins.k[v], left - 1) }
    if op == O_VXTN() {
        if 1 << m.ins.k[v] < size || !is_mask(m, m.ins.a[v], 2 << m.ins.k[v], left - 1) { return false }
        return m.ins.b[v] < 0 || is_mask(m, m.ins.b[v], 2 << m.ins.k[v], left - 1)
    }
    return false
}

// A promoted pair of scalars often travels in a vector. Recover the
// inserted value when extraction neither truncates nor changes its type.
// Stop at a change of lane width, including a bitcast of the vector.
fn sm_extract(m: Ir, v: int) -> int {
    let k = m.ins.k[v]
    let ty = m.ins.ty[v]
    if !(k == 3 && (ty == T_I64() || ty == T_F64()) || k == 2 && (ty == T_I32() || ty == T_F32())) { return NO() }
    mut a = m.ins.a[v]
    for i in irange(0, 8) {
        if m.ins.k[a] != k { return NO() }
        if m.ins.op[a] == O_VSPLAT() {
            let x = m.ins.a[a]
            return if m.ins.ty[x] == ty { x } else { NO() }
        }
        if m.ins.op[a] != O_VINS() { return NO() }
        if m.ins.x[a] == m.ins.x[v] {
            let x = m.ins.b[a]
            return if m.ins.ty[x] == ty { x } else { NO() }
        }
        a = m.ins.a[a]
    }
    return NO()
}

fn sm_lanes(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let k = m.ins.k[v]
    if op >= O_VAND() && op <= O_VXOR() {
        // Cut lanes that meet are cut later
        let b = m.ins.b[v]
        if op == O_VAND() && (m.ins.op[a] == O_VNOT()) != (m.ins.op[b] == O_VNOT()) {
            // a & !b: where nothing was put into the upper half of a, the result has nothing there either
            let p = if m.ins.op[a] == O_VNOT() { b } else { a }
            let q = m.ins.a[a + b - p]
            if m.ins.op[p] != O_VXTN() || m.ins.op[q] != O_VXTN() || m.ins.k[p] != m.ins.k[q] || !one_use(o, p) || !one_use(o, q) || !one_use(o, a + b - p) { return NO() }
            let up = m.ins.b[p]
            let uq = m.ins.b[q]
            if up >= 0 && uq < 0 { return NO() }
            let cut = m.ins.k[p]
            let lp = m.ins.a[p]
            let not_low = mk_lanes(m, o, O_VNOT(), 0, m.ins.a[q], 0 - 1)
            let both_low = mk_lanes(m, o, O_VAND(), 0, lp, not_low)
            if up < 0 { return mk_lanes(m, o, O_VXTN(), cut, both_low, 0 - 1) }
            let not_high = mk_lanes(m, o, O_VNOT(), 0, uq, 0 - 1)
            let both_high = mk_lanes(m, o, O_VAND(), 0, up, not_high)
            return mk_lanes(m, o, O_VXTN(), cut, both_low, both_high)
        }
        if m.ins.op[a] != O_VXTN() || m.ins.op[b] != O_VXTN() || m.ins.k[a] != m.ins.k[b] || !one_use(o, a) || !one_use(o, b) { return NO() }
        let ua = m.ins.b[a]
        let ub = m.ins.b[b]
        if (ua < 0) != (ub < 0) { return NO() }
        let s = m.ins.k[a]
        let la = m.ins.a[a]
        let lb = m.ins.a[b]
        let low = mk_lanes(m, o, op, k, la, lb)
        let high = if ua < 0 { 0 - 1 } else { mk_lanes(m, o, op, k, ua, ub) }
        return mk_lanes(m, o, O_VXTN(), s, low, high)
    }
    if op == O_VSXTL() {
        // A mask that was cut has not lost anything
        let turned = m.ins.op[a] == O_VNOT()
        let x = if turned { m.ins.a[a] } else { a }
        if m.ins.op[x] != O_VXTN() || m.ins.k[x] != k { return NO() }
        let y = if m.ins.x[v] == 0 { m.ins.a[x] } else { m.ins.b[x] }
        if y < 0 { return NO() }
        if !is_mask(m, y, 2 << k, 6) { return NO() }
        return if turned { mk_lanes(m, o, O_VNOT(), 0, y, 0 - 1) } else { y }
    }
    return NO()
}
