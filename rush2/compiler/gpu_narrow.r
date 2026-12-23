// 64-bit arithmetic of a kernel becomes 32-bit where the values fit, checks that cannot fail leave. After gpu_range.
//
//   gpu_prepare(r, k, m, fun, addresses, level, rounds)      everything from the function of the module to a kernel that can
//                                                          be printed; r.rows, r.count: what the launch has to test
//
// The result is ordinary RIR. An i64 that fits is made as an i32, its twin; whoever needs 64 bits reads a sext of the twin
// (or a zext, for numbers between 2^31 and 2^32). The operands of loads, stores and chkidx stay i64 in RIR, so a back end
// that sees sext or zext there uses the i32 below it. k of a chkidx: 1 = the length is not negative, 2 = the index is not.

// r.way: does a value fit?
fn GW_SIGNED() -> int { return 1 }      // into an i32
fn GW_UNSIGNED() -> int { return 2 }    // into 32 bits without a sign
fn GW_WIDE() -> int { return 3 }

// r.how: which operation makes it
fn GH_NARROW() -> int { return 1 }      // one on i32
fn GH_WIDE() -> int { return 2 }        // the one that stands there

// ---- which values fit --------------------------------------------------------------------------------------------------------
fn gw_fit(mut r: GpuRange, v: int) -> int { return gr_between(r, r.d.lo.d[v], r.d.hi.d[v], r.d.on.d[v], 0 - GN_BIG(), GN_BIG() - 1) }

// The way v would go, without deciding: + 8 when only the launch can tell
fn gw_look(mut r: GpuRange, v: int) -> int {
    if r.way.d[v] != 0 { return r.way.d[v] }
    let c = gw_fit(r, v)
    if c == GN_TRUE() { return GW_SIGNED() }
    if gr_between(r, r.d.lo.d[v], r.d.hi.d[v], r.d.on.d[v], 0, 4294967295) == GN_TRUE() { return GW_UNSIGNED() }
    if gr_may(r, c) { return GW_SIGNED() + 8 }
    return GW_WIDE()
}

// Decides, and asks the launch to test it. The parts of a sum fit as well, as a rule: then the text can compute it with
// ordinary numbers that have a sign
fn gw_decide(mut r: GpuRange, m: Ir, v: int) {
    r.todo.n = 0
    ints_push(r.todo, v)
    while r.todo.n > 0 {
        let u = ints_pop(r.todo)
        if r.way.d[u] == 0 {
            let w = gw_look(r, u)
            if w >= 8 { gr_must(r, gw_fit(r, u)) }
            r.way.d[u] = w & 7
            let op = m.ins.op[u]
            if (w & 7) == GW_SIGNED() && (op == O_ADD() || op == O_SUB() || op == O_MUL() || op == O_SHL() || op == O_PHI()) {
                for i in irange(0, n_uses(m, u)) { ints_push(r.todo, use_at(m, u, i)) }
            }
        }
    }
}

fn gw_positive(r: GpuRange, v: int) -> bool { return r.sign.d[v] == 4 || gn_least(r.n, r.d.lo.d[v]) >= 0 }

// Both values or none: they can be compared or divided by their low halves
fn gw_pair(mut r: GpuRange, m: Ir, a: int, b: int) {
    let x = gw_look(r, a) & 7
    let y = gw_look(r, b) & 7
    if x == GW_WIDE() || y == GW_WIDE() { return }
    if x == GW_UNSIGNED() || y == GW_UNSIGNED() {
        let c = gr_above(r, r.d.lo.d[a], gr_above(r, r.d.lo.d[b], GN_TRUE(), 0), 0)
        if c == GN_NEVER() { return }
        gr_must(r, c)
        r.sign.d[a] = 4
        r.sign.d[b] = 4
    }
    gw_decide(r, m, a)
    gw_decide(r, m, b)
}

// The mode of a pair in 32 bits: 0 = it needs 64, 1 = signed, 2 = unsigned
fn gw_mode(r: GpuRange, a: int, b: int) -> int {
    let x = r.way.d[a]
    let y = r.way.d[b]
    if x == GW_WIDE() || y == GW_WIDE() { return 0 }
    if x == GW_SIGNED() && y == GW_SIGNED() { return 1 }
    return if gw_positive(r, a) && gw_positive(r, b) { 2 } else { 0 }
}

// Does the low half of the result depend only on the low halves of the operands?
fn gw_plain(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_ADD() || op == O_SUB() || op == O_MUL() || op == O_AND() || op == O_OR() || op == O_XOR() || op == O_NEG() || op == O_NOT() { return true }
    if op == O_PHI() || op == O_SELECT() || op == O_SEXT8() || op == O_SEXT16() || op == O_ZEXT8() || op == O_ZEXT16() { return true }
    if op != O_SHL() { return false }
    let b = m.ins.b[v]
    return m.ins.op[b] == O_CONST() && (m.ins.x[b] & 63) < 32
}

// Operations that need the whole value of their operands
fn gw_whole(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    return (op >= O_SDIV() && op <= O_UREM()) || (op >= O_SMIN() && op <= O_UMAX()) || op == O_SHR() || op == O_SAR()
}
fn gw_sum(m: Ir, v: int) -> bool { return m.ins.op[v] >= O_SADDT() && m.ins.op[v] <= O_UMULT() }

// What is worth asking the launch: indices, lengths, limits of loops, and what they are computed from. Uses come first
fn gw_wish(mut r: GpuRange, m: Ir, v: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if r.gone.d[v] == 1 && !gw_sum(m, v) { return }
    if (op == O_LOAD() || op == O_STORE()) && b >= 0 { gw_decide(r, m, b) }
    else if op == O_CHKIDX() { gw_pair(r, m, a, b) }
    else if op == O_ICMP() && (m.ins.k[v] >> 8) == T_I64() { gw_pair(r, m, a, b) }
    else if (op == O_SITOF() || op == O_UITOF()) && m.ins.k[v] == T_I64() { gw_decide(r, m, a) }
    else if op == O_SWITCH() { gw_decide(r, m, a) }
    else if m.ins.ty[v] == T_I64() && gw_whole(m, v) { if r.way.d[v] == GW_SIGNED() || r.way.d[v] == GW_UNSIGNED() { gw_pair(r, m, a, b) } }
}

// ---- who needs what ----------------------------------------------------------------------------------------------------------------
// r.want: 1 = the low half, 2 = all 64 bits
fn gw_want(mut r: GpuRange, v: int, bits: int) {
    if v < 0 { return }
    let all = bor(r.want.d[v], bits)
    if all == r.want.d[v] { return }
    r.want.d[v] = all
    ints_push(r.todo, v)
}

// Every i64 among the operands, as it is
fn gw_operands(mut r: GpuRange, m: Ir, v: int) {
    mut i = 0
    while i < n_uses(m, v) {
        let u = use_at(m, v, i)
        if u >= 0 { if m.ins.ty[u] == T_I64() { gw_want(r, u, 2) } }
        i += 1
    }
}

// What an i64 needs from its operands
fn gw_spread(mut r: GpuRange, m: Ir, v: int) {
    let op = m.ins.op[v]
    let full = (r.want.d[v] & 2) != 0
    r.how.d[v] = GH_NARROW()
    if op == O_CONST() || op == O_UNDEF() || op == O_SEXT() || op == O_ZEXT() || (op == O_PARAM() && m.ins.x[v] < 3) { return }
    if !(full && r.way.d[v] == GW_WIDE()) {
        if op == O_LOAD() {
            gw_operands(r, m, v)
            return
        }
        if gw_plain(m, v) || (gw_sum(m, v) && r.gone.d[v] == 1) {
            mut i = b2i(op == O_SELECT())
            while i < n_uses(m, v) {
                gw_want(r, use_at(m, v, i), 1)
                i += 1
            }
            return
        }
        if gw_whole(m, v) && gw_whole_fits(r, m, v) {
            gw_want(r, m.ins.a[v], 1)
            gw_want(r, m.ins.b[v], 1)
            return
        }
    }
    r.how.d[v] = GH_WIDE()
    gw_operands(r, m, v)
}

fn gw_whole_fits(r: GpuRange, m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let mode = gw_mode(r, a, b)
    if mode == 0 || r.way.d[v] == GW_WIDE() { return false }
    if op == O_SHR() || op == O_SAR() { if gn_least(r.n, r.d.lo.d[b]) < 0 || gn_most(r.n, r.d.hi.d[b]) > 31 { return false } }
    // These see the upper half of a negative number
    if op == O_UDIV() || op == O_UREM() || op == O_SHR() { return gw_positive(r, a) && gw_positive(r, b) }
    return true
}

// Instructions whose result is not an i64, and those that stay for what they do
fn gw_root(mut r: GpuRange, m: Ir, v: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    if r.gone.d[v] == 1 && (op == O_CHK() || op == O_CHKIDX()) { return }
    if m.ins.ty[v] == T_I64() {
        if gpu_keeps(m, v) && !(gw_sum(m, v) && r.gone.d[v] == 1) { gw_want(r, v, 2) }
        return
    }
    if op == O_TRUNC() || ((op == O_SITOF() || op == O_UITOF()) && gw_float(r, m, v) != 0) {
        gw_want(r, a, 1)
    } else if op == O_ICMP() && gw_compare(r, m, v) != 0 {
        gw_want(r, a, 1)
        gw_want(r, m.ins.b[v], 1)
    } else if op == O_STORE() && (m.ins.k[v] & 15) < M_I64() && m.ins.ty[m.ins.c[v]] == T_I64() {
        gw_want(r, a, 2)
        gw_want(r, m.ins.b[v], 2)
        gw_want(r, m.ins.c[v], 1)
    } else {
        gw_operands(r, m, v)
    }
}

fn gw_compare(r: GpuRange, m: Ir, v: int) -> int {
    if (m.ins.k[v] >> 8) != T_I64() { return 0 }
    return gw_mode(r, m.ins.a[v], m.ins.b[v])
}

// The conversion that takes the i32 instead, 0 = there is none
fn gw_float(r: GpuRange, m: Ir, v: int) -> int {
    let a = m.ins.a[v]
    if m.ins.k[v] != T_I64() || r.way.d[a] == GW_WIDE() { return 0 }
    if r.way.d[a] == GW_UNSIGNED() { return O_UITOF() }
    if m.ins.op[v] == O_UITOF() && !gw_positive(r, a) { return 0 }
    return O_SITOF()
}

// ---- the change ------------------------------------------------------------------------------------------------------------------------
fn gw_plain_op(op: int) -> int {
    if op == O_SADDT() || op == O_UADDT() { return O_ADD() }
    if op == O_SSUBT() || op == O_USUBT() { return O_SUB() }
    if op == O_SMULT() || op == O_UMULT() { return O_MUL() }
    return op
}
fn gw_unsigned_op(op: int) -> int {
    if op == O_SDIV() { return O_UDIV() }
    if op == O_SREM() { return O_UREM() }
    if op == O_SMIN() { return O_UMIN() }
    if op == O_SMAX() { return O_UMAX() }
    if op == O_SAR() { return O_SHR() }
    return op
}

// The first instruction of a block that is no phi
fn gw_front(m: Ir, b: int) -> int {
    mut v = m.blk.first[b]
    while m.ins.op[v] == O_PHI() { v = m.ins.nx[v] }
    return v
}

// Puts t next to v: behind it, or behind all phis of the block
fn gw_behind(mut m: Ir, t: int, v: int) {
    if m.ins.op[v] == O_PHI() { ins_link_before(m, t, gw_front(m, m.ins.blk[v])) } else { ins_link_after(m, t, v) }
}

fn gw_new(mut m: Ir, v: int, op: int, a: int, b: int, c: int, x: int, k: int) -> int {
    let t = ins_free(m, op, T_I32(), a, b, c, x, k)
    ins_link_before(m, t, v)
    return t
}

// The i32 with the low half of v, made by an operation on 32 bits in front of v
fn gw_make(mut r: GpuRange, mut m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let c = m.ins.c[v]
    if op == O_SEXT() || op == O_ZEXT() { return a }
    if op == O_CONST() { return gw_new(m, v, op, 0 - 1, 0 - 1, 0 - 1, ((m.ins.x[v] & 4294967295) ^ GN_BIG()) - GN_BIG(), 0) }
    if op == O_UNDEF() { return gw_new(m, v, op, 0 - 1, 0 - 1, 0 - 1, 0, 0) }
    if op == O_PARAM() {
        let p = ins_free(m, op, T_I64(), 0 - 1, 0 - 1, 0 - 1, m.ins.x[v], 0)
        ins_link_before(m, p, v)
        return gw_new(m, v, O_TRUNC(), p, 0 - 1, 0 - 1, 0, 0)
    }
    if op == O_LOAD() {
        let f = m.ins.k[v] & 15
        return gw_new(m, v, op, a, b, 0 - 1, m.ins.x[v], if f == M_I64() || f == M_U32() { m.ins.k[v] - f + M_I32() } else { m.ins.k[v] })
    }
    if op == O_PHI() {
        let at = m.pool.n
        mut i = 0
        while i < b {
            ints_push(m.pool, m.pool.d[a + 2 * i])
            ints_push(m.pool, m.pool.d[a + 2 * i + 1])
            i += 1
        }
        let t = gw_new(m, v, op, at, b, 0 - 1, 0, 0)
        ints_push(r.phis, t)
        return t
    }
    if op == O_SELECT() { return gw_new(m, v, op, a, r.twin.d[b], r.twin.d[c], 0, 0) }
    if b < 0 { return gw_new(m, v, op, r.twin.d[a], 0 - 1, 0 - 1, 0, 0) }
    let whole = gw_whole(m, v)
    let op32 = if whole && gw_mode(r, a, b) == 2 { gw_unsigned_op(op) } else { gw_plain_op(op) }
    let t2 = gw_new(m, v, op32, r.twin.d[a], r.twin.d[b], 0 - 1, 0, 0)
    // The exact result and both operands are ordinary i32, so nothing overflows
    if !whole && r.way.d[v] == GW_SIGNED() && r.way.d[a] == GW_SIGNED() && r.way.d[b] == GW_SIGNED() { gw_calm(r, t2) }
    return t2
}

fn gw_calm(mut r: GpuRange, v: int) {
    while r.calm.n <= v { ints_push(r.calm, 0) }
    r.calm.d[v] = 1
}

fn gw_change_wide(mut r: GpuRange, mut m: Ir, v: int) {
    m.pos = m.ins.pos[v]
    // Decided before the launch: what nobody wants of it may go
    let decided = gw_sum(m, v) && r.gone.d[v] == 1
    if decided && (r.want.d[v] == 0 || r.how.d[v] == GH_WIDE()) {
        m.ins.op[v] = gw_plain_op(m.ins.op[v])
        m.ins.x[v] = 0
    }
    if r.want.d[v] == 0 { return }
    if r.how.d[v] == GH_WIDE() {
        if (r.want.d[v] & 1) != 0 {
            let low = ins_free(m, O_TRUNC(), T_I32(), v, 0 - 1, 0 - 1, 0, 0)
            gw_behind(m, low, v)
            r.twin.d[v] = low
        }
        return
    }
    let t = gw_make(r, m, v)
    r.twin.d[v] = t
    let op = m.ins.op[v]
    if decided {
        m.ins.op[v] = gw_plain_op(m.ins.op[v])
        m.ins.x[v] = 0
    }
    if (r.want.d[v] & 2) == 0 || op == O_CONST() || op == O_UNDEF() || op == O_SEXT() || op == O_ZEXT() { return }
    let wide = ins_free(m, if r.way.d[v] == GW_UNSIGNED() { O_ZEXT() } else { O_SEXT() }, T_I64(), t, 0 - 1, 0 - 1, 0, 0)
    gw_behind(m, wide, v)
    ins_unlink(m, v)
    replace_with(m, v, wide)
}

fn gw_change(mut r: GpuRange, mut m: Ir, v: int) {
    let op = m.ins.op[v]
    if m.ins.ty[v] == T_I64() {
        gw_change_wide(r, m, v)
        return
    }
    if (op == O_CHK() || op == O_CHKIDX()) && r.gone.d[v] == 1 {
        ins_remove(m, v)
    } else if op == O_CHKIDX() {
        m.ins.k[v] = r.sign.d[v]
    } else if op == O_TRUNC() {
        ins_unlink(m, v)
        replace_with(m, v, r.twin.d[m.ins.a[v]])
    } else if op == O_ICMP() {
        let mode = gw_compare(r, m, v)
        if mode == 0 { return }
        let cond = m.ins.k[v] & 255
        m.ins.k[v] = cond + (if mode == 2 && cond >= C_LT() && cond <= C_GE() { 4 } else { 0 }) + (T_I32() << 8)
        m.ins.a[v] = r.twin.d[m.ins.a[v]]
        m.ins.b[v] = r.twin.d[m.ins.b[v]]
    } else if op == O_SITOF() || op == O_UITOF() {
        let to = gw_float(r, m, v)
        if to == 0 { return }
        m.ins.op[v] = to
        m.ins.k[v] = T_I32()
        m.ins.a[v] = r.twin.d[m.ins.a[v]]
    } else if op == O_STORE() {
        if (m.ins.k[v] & 15) < M_I64() && m.ins.ty[m.ins.c[v]] == T_I64() { m.ins.c[v] = r.twin.d[m.ins.c[v]] }
    } else if gw_sum(m, v) && r.gone.d[v] == 1 {
        m.ins.op[v] = gw_plain_op(op)
        m.ins.x[v] = 0
        r.calm.d[v] = 1
    }
}

fn gpu_narrow(mut r: GpuRange, mut k: Gpu, mut m: Ir) {
    if k.bad != 0 { return }
    let n = m.ins.n
    ints_fill(r.way, n, 0)
    ints_fill(r.want, n, 0)
    ints_fill(r.how, n, 0)
    ints_fill(r.twin, n, 0 - 1)
    r.phis.n = 0
    // Uses before what they use, so that wishes go all the way down
    mut i = k.g.order.n - 1
    while i >= 0 {
        mut v = m.blk.last[k.g.order.d[i]]
        while v >= 0 {
            gw_wish(r, m, v)
            v = m.ins.pv[v]
        }
        i -= 1
    }
    gw_settle(r, k, m)
    // Every block after those that dominate it, so the twins of operands exist
    i = 0
    while i < k.g.order.n {
        mut w = m.blk.first[k.g.order.d[i]]
        while w >= 0 {
            let next = m.ins.nx[w]
            if w < n { gw_change(r, m, w) }
            w = next
        }
        i += 1
    }
    i = 0
    while i < r.phis.n {
        let p = r.phis.d[i]
        mut j = 0
        while j < m.ins.b[p] {
            set_use(m, p, j, r.twin.d[use_at(m, p, j)])
            j += 1
        }
        i += 1
    }
    while r.calm.n < m.ins.n { ints_push(r.calm, 0) }
    gpu_resolve(k, m)
    gpu_dead(k, m)
}

// Nobody wishes any more: what is not certain now needs 64 bits. Then the demands go from the roots to the operands
fn gw_settle(mut r: GpuRange, k: Gpu, m: Ir) {
    r.todo.n = 0
    mut i = 0
    while i < k.g.order.n {
        mut v = m.blk.first[k.g.order.d[i]]
        while v >= 0 {
            if m.ins.ty[v] == T_I64() && r.way.d[v] == 0 {
                let w = gw_look(r, v)
                r.way.d[v] = if w >= 8 { GW_WIDE() } else { w }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    i = 0
    while i < k.g.order.n {
        mut w2 = m.blk.first[k.g.order.d[i]]
        while w2 >= 0 {
            gw_root(r, m, w2)
            w2 = m.ins.nx[w2]
        }
        i += 1
    }
    while r.todo.n > 0 { gw_spread(r, m, ints_pop(r.todo)) }
}

// ---- all steps ---------------------------------------------------------------------------------------------------------------------------
// k.bad: the kernel is wrong. k.f = -1 without it: there is nothing of this level, its program would be too long
fn gpu_prepare(mut r: GpuRange, mut k: Gpu, mut m: Ir, fun: int, addresses: Ints, level: int, rounds: int) {
    gpu_expand(k, m, fun)
    gpu_tidy(k, m)
    gpu_range(r, k, m, addresses, level, rounds)
    gpu_narrow(r, k, m)
    gpu_bound(k, m, r.need, rounds)
    gpu_tidy(k, m)
    gpu_spaces(k, m)
    if k.bad == 0 { if !gr_program(r) { k.f = 0 - 1 } }
}
