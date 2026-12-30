// A push on every iteration of 0..n, starting with length and capacity
// zero. Once calls have been inlined, a generator changing its private
// state can be just arithmetic. Only then is it safe to request a large
// buffer at the first push: nothing can observe partial progress, leave
// early, allocate other memory or fail in between.
//
// Keep the allocation, its region, deallocation policy and checks in
// core.mem.grow. Ask for the same final capacity as doubling would give.
// The allocator still supplies its minimum capacity for small types.

// Neither the address nor the capacity may contribute to a value or be
// saved for the following iteration, except for the list itself.
fn res_values(m: Ir, body: int, end: int, ptr: int, cap: int) -> bool {
    mut v = m.blk.first[body]
    while v != end {
        if v < 0 { return false }
        let op = m.ins.op[v]
        if !(op >= O_ADD() && op <= O_ROR() || op >= O_SMULH() && op <= O_TRUNC() || op == O_ICMP() || op == O_SELECT()) { return false }
        for i in irange(0, n_uses(m, v)) {
            let x = use_at(m, v, i)
            if x == ptr || x == cap { return false }
        }
        v = m.ins.nx[v]
    }
    return true
}

fn res_limit(m: Ir, g: Cfg, call: int, width: int) -> int {
    let bad = 0 - 1
    let grow = m.ins.blk[call]
    if m.blk.first[grow] != call || n_preds(g, grow) != 1 || !lp_const_is(m, use_at(m, call, 5), 1) { return bad }
    let size = m.ins.nx[call]
    if m.ins.op[size] != O_PROJ() || m.ins.a[size] != call || m.ins.x[size] != 1 { return bad }
    let jump = m.ins.nx[size]
    if m.ins.op[jump] != O_JMP() { return bad }
    let tail = m.ins.b[jump]
    let body = pred_at(g, grow, 0)
    if n_preds(g, tail) != 2 || n_preds(g, body) != 1 { return bad }
    let h = pred_at(g, body, 0)
    if n_preds(g, h) != 2 || !dominates(g, h, tail) { return bad }
    let back = m.blk.last[tail]
    if m.ins.op[back] != O_JMP() || m.ins.b[back] != h { return bad }
    let pre = if pred_at(g, h, 0) == tail { pred_at(g, h, 1) } else { pred_at(g, h, 0) }

    let ptr = use_at(m, call, 2)
    let len = use_at(m, call, 3)
    let cap = use_at(m, call, 4)
    if !lp_is_phi(m, ptr) || !lp_is_phi(m, len) || !lp_is_phi(m, cap) { return bad }
    if m.ins.blk[ptr] != h || m.ins.blk[len] != h || m.ins.blk[cap] != h { return bad }
    if !lp_const_is(m, lp_phi_of(m, len, pre), 0) || !lp_const_is(m, lp_phi_of(m, cap, pre), 0) { return bad }
    for i in irange(0, 2) { if !dominates(g, m.ins.blk[use_at(m, call, i)], pre) { return bad } }

    let more = m.blk.last[body]
    if m.ins.op[more] != O_BR() || m.ins.b[more] != grow || m.ins.c[more] != tail { return bad }
    let check = m.ins.a[more]
    if m.ins.op[check] != O_ICMP() || m.ins.k[check] != C_GE() + (T_I64() << 8) || m.ins.a[check] != len || m.ins.b[check] != cap { return bad }
    if m.ins.nx[check] != more || !res_values(m, body, check, ptr, cap) { return bad }

    let next = lp_phi_of(m, ptr, tail)
    let room = lp_phi_of(m, cap, tail)
    if !lp_is_phi(m, next) || !lp_is_phi(m, room) || m.ins.blk[next] != tail || m.ins.blk[room] != tail { return bad }
    if lp_phi_of(m, next, body) != ptr || lp_phi_of(m, next, grow) != call { return bad }
    if lp_phi_of(m, room, body) != cap || lp_phi_of(m, room, grow) != size { return bad }
    let put = m.ins.nx[m.ins.nx[m.blk.first[tail]]]
    if m.ins.op[put] != O_STORE() || m.ins.a[put] != next || m.ins.b[put] != len || m.ins.x[put] != 0 { return bad }
    if lp_mem_scale(m, put) > 3 || 1 << lp_mem_scale(m, put) != width || (m.ins.k[put] & MF_FREE()) == 0 { return bad }
    let stored = m.ins.c[put]
    if stored == ptr || stored == cap || stored == next || stored == room { return bad }
    let inc = m.ins.nx[put]
    if !is_opc(m, inc, O_ADD()) || m.ins.a[inc] != len || right_num(m, inc) != 1 || m.ins.nx[inc] != back || lp_phi_of(m, len, tail) != inc { return bad }

    mut v = m.blk.first[h]
    while lp_is_phi(m, v) {
        let x = lp_phi_of(m, v, tail)
        if v != ptr && v != cap && (x == ptr || x == cap || x == next || x == room) { return bad }
        v = m.ins.nx[v]
    }
    if m.ins.op[v] != O_ICMP() || m.ins.k[v] != C_LT() + (T_I64() << 8) || m.ins.a[v] != len { return bad }
    let br = m.ins.nx[v]
    if m.ins.op[br] != O_BR() || m.ins.a[br] != v || m.ins.b[br] != body { return bad }
    let n = m.ins.b[v]
    if !dominates(g, m.ins.blk[n], pre) { return bad }
    return n
}

// Once a push has found room, append up to the end of that very
// allocation in one counted loop. Keep the first store, the decision
// to grow and the next growth at their original positions. Only the
// total value expression, the store and the increment are repeated.
fn res_copy(mut m: Ir, mut g: Cfg, block: int, v: int) {
    let w = lp_twin(m, v)
    lp_map_uses(m, g, w)
    ins_link_last(m, w, block)
    lp_is(g, v, w)
}

fn res_strip(mut m: Ir, mut g: Cfg, call: int, n: int) {
    let ptr = use_at(m, call, 2)
    let len = use_at(m, call, 3)
    let cap = use_at(m, call, 4)
    let h = m.ins.blk[len]
    let body = pred_at(g, m.ins.blk[call], 0)
    let check = m.ins.a[m.blk.last[body]]
    let tail = m.ins.b[m.ins.nx[m.ins.nx[call]]]
    let inc = m.ins.pv[m.blk.last[tail]]
    let put = m.ins.pv[inc]
    let room = lp_phi_of(m, cap, tail)
    // Keep a small bound on the new body even for a long expression
    // or a loop carrying many independent values.
    mut cost = 0
    mut p = m.blk.first[h]
    while lp_is_phi(m, p) { cost += 2 ; p = m.ins.nx[p] }
    mut v = m.blk.first[body]
    while v != check { cost += 1 ; v = m.ins.nx[v] }
    if cost > 24 { return }
    // Only this fill has proved that the initial length and capacity
    // are both zero. Check all uses of its pointers after inlining.
    if lp_mem_fmt(m, put) == M_I64() && m.spawns.n > 0 {
        ints_push(m.pushes, ptr)
        ints_push(m.pushes, m.ins.a[put])
    }

    m.pos = m.ins.pos[put]
    m.curfn = m.blk.fun[h]
    lp_copies(g, m)
    lp_at_end(g, m, tail)
    let stop = lp_bin(m, g, O_SMIN(), T_I64(), room, n)
    let more = lp_cmp(m, g, C_LT(), inc, stop)
    let fill = lp_block_before(m, h)
    let join = lp_block_before(m, h)
    lp_is(g, check, lp_int(m, g, T_I32(), 0))
    p = m.blk.first[h]
    while lp_is_phi(m, p) {
        let start = lp_phi_of(m, p, tail)
        if p == ptr || p == cap { lp_is(g, p, start) }
        else { lp_is(g, p, hc_phi(m, fill, m.ins.ty[p], tail, start)) }
        p = m.ins.nx[p]
    }
    v = m.blk.first[body]
    while v != check {
        res_copy(m, g, fill, v)
        v = m.ins.nx[v]
    }
    res_copy(m, g, fill, put)
    res_copy(m, g, fill, inc)
    p = m.blk.first[h]
    while lp_is_phi(m, p) {
        if p != ptr && p != cap {
            let first = lp_phi_of(m, p, tail)
            let last = lp_got(g, first)
            lp_phi_add(m, lp_got(g, p), fill, last)
            let value = hc_phi(m, join, m.ins.ty[p], tail, first)
            lp_phi_add(m, value, fill, last)
            lp_phi_set(m, p, tail, value)
        }
        p = m.ins.nx[p]
    }
    lp_rename_pred(m, h, tail, join)
    lp_branch(m, tail, more, fill, join)
    m.cur = fill
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), lp_got(g, inc), stop), fill, join)
    lp_jmp(m, join, h)
}

fn reserve_pushes(mut m: Ir, mut o: Opt) -> bool {
    o.work.n = 0
    mut any = false
    for i in irange(0, o.g.order.n) {
        let call = m.blk.first[o.g.order.d[i]]
        if m.ins.op[call] != O_CALL() || m.ins.b[call] != 6 { continue }
        let f = called_fun(m, call)
        if f < 0 || f >= m.grows.n || m.grows.d[f] == 0 { continue }
        let n = res_limit(m, o.g, call, m.grows.d[f])
        if n < 0 { continue }
        // The call is reached only for positive n. Bound the speculative
        // request at 64 MiB. Longer fills keep their original growth.
        m.pos = m.ins.pos[call]
        let one = use_at(m, call, 5)
        let last = put_in(m, call, O_SUB(), T_I64(), n, one, 0, 0)
        let z = put_in(m, call, O_CLZ(), T_I64(), last, 0 - 1, 0, 0)
        let shift = put_in(m, call, O_SUB(), T_I64(), put_number(m, call, T_I64(), 64), z, 0, 0)
        let cap = put_in(m, call, O_SHL(), T_I64(), one, shift, 0, 0)
        let ok = put_in(m, call, O_ICMP(), T_I32(), n, put_number(m, call, T_I64(), 8388608), 0, C_ULE() + (T_I64() << 8))
        let extra = put_in(m, call, O_SELECT(), T_I64(), ok, cap, 0, 0)
        m.ins.c[extra] = one
        set_use(m, call, 5, extra)
        ints_push(o.work, call)
        ints_push(o.work, n)
        any = true
    }
    mut j = 0
    while j < o.work.n {
        res_strip(m, o.g, o.work.d[j], o.work.d[j + 1])
        j += 2
    }
    return any
}
