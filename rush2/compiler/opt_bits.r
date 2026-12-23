// Which bits of a value does anybody want?
//
// A small array that lives in a register gets its elements one by one: x = x & ~(255 << 8) | b << 8. The first of them keeps what the register held
// before, so in a loop each round waits for the one before, although every byte is written before it is read. Forwards nobody sees that; backwards
// it is plain: from a value only those bits count that reach something that uses them. A value of which no bit counts is 0, and operations that
// only change bits nobody wants are left out.

// More bits of v are wanted than so far
fn wb_want(m: Ir, mut o: Opt, v: int, bits: int) {
    if v < 0 { return }
    let w = if m.ins.ty[v] == T_I32() { bits & 4294967295 } else { bits }
    let now = bor(o.fl.value.d[v], w)
    // 0 means that nobody has asked for v. A value that is not a whole number is wanted as it is
    if now == o.fl.value.d[v] && o.seen.d[v] == o.stamp { return }
    o.fl.value.d[v] = now
    o.seen.d[v] = o.stamp
    ints_push(o.work, v)
}

// All bits up to the highest one of w: a sum depends on those below, not on those above
fn wb_below(w: int) -> int {
    if w < 0 { return 0 - 1 }
    mut x = bor(w, w >> 1)
    x = bor(x, x >> 2)
    x = bor(x, x >> 4)
    x = bor(x, x >> 8)
    x = bor(x, x >> 16)
    return bor(x, x >> 32)
}

fn wb_swapped(w: int) -> int {
    mut r = 0
    for i in irange(0, 8) { r = bor(r, (lsr(w, 8 * i) & 255) << (56 - 8 * i)) }
    return r
}

// What v wants of its operands when the bits w of it are wanted
fn wb_operands(m: Ir, mut o: Opt, v: int, w: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let all = 0 - 1
    if w != 0 || !wb_pure(m, v) {
        if op == O_AND() { let z = if is_constant(m, b) { w & m.ins.x[b] } else { w } ; wb_want(m, o, a, z) ; wb_want(m, o, b, w) ; return }
        if op == O_OR() { let y = if is_constant(m, b) { w & ~m.ins.x[b] } else { w } ; wb_want(m, o, a, y) ; wb_want(m, o, b, w) ; return }
        if op == O_XOR() { wb_want(m, o, a, w) ; wb_want(m, o, b, w) ; return }
        if op == O_ADD() || op == O_SUB() || op == O_MUL() { let u = wb_below(w) ; wb_want(m, o, a, u) ; wb_want(m, o, b, u) ; return }
        if (op == O_SHL() || op == O_SHR() || op == O_SAR()) && is_constant(m, b) {
            let size = width(m.ins.ty[v])
            let n = m.ins.x[b] & (size - 1)
            wb_want(m, o, b, all)
            if op == O_SHL() { wb_want(m, o, a, lsr(w, n)) ; return }
            mut s = w << n
            // The bits that come in from above are copies of the sign
            if op == O_SAR() && n > 0 { if lsr(w, size - n) != 0 { s = bor(s, 1 << (size - 1)) } }
            wb_want(m, o, a, s)
            return
        }
        if op == O_TRUNC() { wb_want(m, o, a, w & 4294967295) ; return }
        if op == O_ZEXT() { wb_want(m, o, a, w & 4294967295) ; return }
        if op == O_SEXT() { wb_want(m, o, a, if lsr(w, 32) != 0 { bor(w, 2147483648) } else { w }) ; return }
        if op == O_ZEXT8() { wb_want(m, o, a, w & 255) ; return }
        if op == O_ZEXT16() { wb_want(m, o, a, w & 65535) ; return }
        if op == O_BSWAP() { wb_want(m, o, a, if m.ins.ty[v] == T_I32() { lsr(wb_swapped(w), 32) } else { wb_swapped(w) }) ; return }
        if op == O_SELECT() { wb_want(m, o, a, all) ; wb_want(m, o, b, w) ; wb_want(m, o, m.ins.c[v], w) ; return }
        if op == O_STORE() {
            let f = m.ins.k[v] & 15
            wb_want(m, o, a, all)
            wb_want(m, o, b, all)
            wb_want(m, o, m.ins.c[v], if f <= M_I8() { 255 } else if f <= M_I16() { 65535 } else if f <= M_I32() { 4294967295 } else { all })
            return
        }
    }
    let part = if op == O_PHI() { w } else if w == 0 && wb_pure(m, v) { 0 } else { all }
    for i in irange(0, n_uses(m, v)) { wb_want(m, o, use_at(m, v, i), part) }
}

// Computed only for its result
fn wb_pure(m: Ir, v: int) -> bool {
    if m.ins.op[v] == O_PHI() { return true }
    if m.ins.ty[v] != T_I64() && m.ins.ty[v] != T_I32() { return false }
    return removable(m, v) && !op_is_call(m.ins.op[v])
}

fn wanted_bits(mut m: Ir, mut o: Opt) -> bool {
    let start = o.changed
    opt_room(o, m)
    ints_to(o.fl.value, m.ins.n, 0)
    next_stamp(o)
    o.work.n = 0
    mut masks = 0
    for i in irange(0, o.g.order.n) {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            o.fl.value.d[v] = 0
            let op = m.ins.op[v]
            if op == O_AND() { masks += 1 }
            v = m.ins.nx[v]
        }
    }
    // Without a mask nothing can be left out
    if masks == 0 { return false }
    for j in irange(0, o.g.order.n) {
        mut x = m.blk.first[o.g.order.d[j]]
        while x >= 0 {
            if !wb_pure(m, x) { wb_want(m, o, x, 0 - 1) }
            x = m.ins.nx[x]
        }
    }
    while o.work.n > 0 {
        let y = ints_pop(o.work)
        wb_operands(m, o, y, o.fl.value.d[y])
    }
    for k in irange(0, o.g.order.n) {
        mut z = m.blk.first[o.g.order.d[k]]
        while z >= 0 {
            let next = m.ins.nx[z]
            wb_simpler(m, o, z)
            z = next
        }
    }
    if o.changed != start { settle_all(m, o) }
    return o.changed != start
}

fn wb_simpler(mut m: Ir, mut o: Opt, v: int) {
    let ty = m.ins.ty[v]
    if (ty != T_I64() && ty != T_I32()) || !wb_pure(m, v) || m.ins.op[v] == O_CONST() { return }
    let w = o.fl.value.d[v]
    let op = m.ins.op[v]
    mut by = 0 - 1
    if w == 0 {
        // Phis stand first in their block, so the zero goes behind them
        mut at = v
        while m.ins.op[at] == O_PHI() { at = m.ins.nx[at] }
        by = put_number(m, at, ty, 0)
    } else if op == O_AND() && is_constant(m, m.ins.b[v]) {
        let c = m.ins.x[m.ins.b[v]]
        if (w & ~c) == 0 { by = m.ins.a[v] } else if (w & c) == 0 { by = put_number(m, v, ty, 0) }
    } else if op == O_OR() || op == O_XOR() {
        if (w & ~zeros(m, m.ins.b[v], 3)) == 0 { by = m.ins.a[v] } else if (w & ~zeros(m, m.ins.a[v], 3)) == 0 { by = m.ins.b[v] }
    }
    if by < 0 { return }
    replace_with(m, v, by)
    ins_remove(m, v)
    o.changed += 1
}
