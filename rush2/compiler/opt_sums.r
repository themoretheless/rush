// Sums in loops. What does not change in a loop is added up in front of it: an address in the loop
// is then a base and a shifted index, which the access adds for nothing, and other sums take one
// addition. Runs behind the passes that like constants outside: they would undo it.

fn LS_PARTS() -> int { return 8 }
fn LS_DEEP() -> int { return 6 }        // sums in sums that are looked at
fn LS_KEPT() -> int { return 10 }       // new values that one loop keeps in registers

// What a value is used for
fn LS_ADDRESS() -> int { return 1 }     // nothing but addresses
fn LS_INNER() -> int { return 2 }       // one other sum in the same loop

struct SumWork {
    role: Ints,                         // value to LS_*, 0 = something else
    part: i64_buf, times: i64_buf,      // the sum at work: values and what they are multiplied by
    level: i64_buf,                     // in how many of the loops around, from the inside, the value stays the same
    parts: int, rest: int, full: bool,  // rest = a constant that is added; full = there were more parts
    loops: Ints,                        // the loops around the sum, the innermost first
    kept: Ints                          // loop to new values that live through it
}

fn loop_sums_new() -> SumWork {
    return SumWork {
        role: ints_new(4096), part: i64_buf(LS_PARTS()), times: i64_buf(LS_PARTS()), level: i64_buf(LS_PARTS()),
        parts: 0, rest: 0, full: false, loops: ints_new(16), kept: ints_new(16)
    }
}

fn is_sum(op: int) -> bool { return op == O_ADD() || op == O_SUB() }
fn is_multiple(m: Ir, v: int) -> bool { return (is_opc(m, v, O_MUL()) || is_opc(m, v, O_SHL())) && gv_mild(m, v) }

// ---- roles -----------------------------------------------------------------------------------
// Users are seen before what they use, except for phis, which stand for any other use
fn ls_roles(m: Ir, mut o: Opt) {
    ints_to(o.su.role, m.ins.n, 0)
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            o.su.role.d[v] = LS_ADDRESS()
            v = m.ins.nx[v]
        }
        i += 1
    }
    i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 && m.ins.op[v] == O_PHI() {
            ls_role_uses(m, o, v)
            v = m.ins.nx[v]
        }
        i += 1
    }
    i = o.g.order.n - 1
    while i >= 0 {
        mut v = m.blk.last[o.g.order.d[i]]
        while v >= 0 {
            ls_role_uses(m, o, v)
            v = m.ins.pv[v]
        }
        i -= 1
    }
}

fn ls_role_uses(m: Ir, mut o: Opt, v: int) {
    let op = m.ins.op[v]
    let n = n_uses(m, v)
    let address = o.su.role.d[v] == LS_ADDRESS() && (is_sum(op) || is_multiple(m, v))
    mut i = 0
    while i < n {
        let u = use_at(m, v, i)
        if u >= 0 && !address && !(is_access(op) && i < 2) {
            let inner = is_sum(op) && is_sum(m.ins.op[u]) && o.uses.d[u] == 1
            o.su.role.d[u] = if inner && o.g.w.t.of.d[m.ins.blk[u]] == o.g.w.t.of.d[m.ins.blk[v]] { LS_INNER() } else { 0 }
        }
        i += 1
    }
}

// ---- parts -------------------------------------------------------------------------------------
// The block whose end is in front of loop r, -1 = there is none
fn ls_front(o: Opt, r: int) -> int {
    if o.g.w.t.pre.d[r] >= 0 { return o.g.w.t.pre.d[r] }
    let b = o.g.order.d[o.g.idom.d[o.g.num.d[o.g.w.t.head.d[r]]]]
    return if o.g.w.t.of.d[b] == o.g.w.t.up.d[r] { b } else { 0 - 1 }
}

fn ls_start(m: Ir, mut o: Opt, v: int) {
    o.su.parts = 0
    o.su.rest = 0
    o.su.full = false
    o.su.loops.n = 0
    mut r = o.g.w.t.of.d[m.ins.blk[v]]
    while r >= 0 {
        ints_push(o.su.loops, r)
        r = o.g.w.t.up.d[r]
    }
}

fn ls_level(m: Ir, o: Opt, v: int) -> int {
    let b = m.ins.blk[v]
    mut n = 0
    while n < o.su.loops.n && !lp_in(o.g.w.t, b, o.su.loops.d[min2(n, o.su.loops.n - 1)]) { n += 1 }
    while n > 0 && ls_front(o, o.su.loops.d[max2(n - 1, 0)]) < 0 { n -= 1 }
    return n
}

fn ls_part(mut o: Opt, v: int, times: int, level: int) {
    mut i = 0
    while i < o.su.parts {
        if o.su.part[i] == v {
            o.su.times[i] = o.su.times[i] + times
            return
        }
        i += 1
    }
    if i == LS_PARTS() {
        o.su.full = true
        return
    }
    o.su.part[i] = v
    o.su.times[i] = times
    o.su.level[i] = level
    o.su.parts = i + 1
}

// Adds v * times, taken apart where that leaves nothing behind: v must have this role
fn ls_add(m: Ir, mut o: Opt, v: int, times: int, role: int, deep: int) {
    if is_constant(m, v) {
        o.su.rest = o.su.rest + m.ins.x[v] * times
        return
    }
    let level = ls_level(m, o, v)
    if level == 0 && deep > 0 && o.su.role.d[v] == role {
        if is_sum(m.ins.op[v]) {
            ls_add(m, o, m.ins.a[v], times, role, deep - 1)
            ls_add(m, o, m.ins.b[v], if m.ins.op[v] == O_ADD() { times } else { 0 - times }, role, deep - 1)
            return
        }
        if role == LS_ADDRESS() && is_multiple(m, v) {
            let c = right_num(m, v)
            ls_add(m, o, m.ins.a[v], if m.ins.op[v] == O_MUL() { times * c } else { times << c }, role, deep - 1)
            return
        }
    }
    ls_part(o, v, times, level)
}

// Number of parts that change in the innermost loop, or that do not
fn ls_count(o: Opt, moving: bool) -> int {
    mut n = 0
    mut i = 0
    while i < o.su.parts {
        if (o.su.level[i] == 0) == moving && o.su.times[i] != 0 { n += 1 }
        i += 1
    }
    return n
}

// ---- new sums -------------------------------------------------------------------------------------
fn ls_enter(m: Ir, mut o: Opt, v: int) {
    ints_to(o.su.role, m.ins.n, 0)
    gv_room(o, m)
    gv_enter(m, o, v)
}

// The value of a op b in front of `at`: one that is known there or a new one
fn ls_put(mut m: Ir, mut o: Opt, at: int, op: int, a: int, b: int) -> int {
    let v = ins_free(m, op, m.ins.ty[a], a, b, 0 - 1, 0, 0)
    let have = gv_find(m, o, v, m.ins.blk[at])
    if have >= 0 {
        m.ins.n = v
        return have
    }
    ins_link_before(m, v, at)
    ls_enter(m, o, v)
    o.changed += 1
    return v
}

fn ls_number(mut m: Ir, mut o: Opt, ty: int, x: int) -> int {
    let entry = o.g.order.d[0]
    let v = ins_free(m, O_CONST(), ty, 0 - 1, 0 - 1, 0 - 1, norm(ty, x), 0)
    let have = gv_find(m, o, v, entry)
    if have >= 0 {
        m.ins.n = v
        return have
    }
    ins_link_before(m, v, m.blk.first[entry])
    ls_enter(m, o, v)
    return v
}

fn ls_term(mut m: Ir, mut o: Opt, at: int, v: int, times: int) -> int {
    if times == 1 { return v }
    if times == 0 - 1 { return ls_put(m, o, at, O_NEG(), v, 0 - 1) }
    if times > 0 && is_pow2(times) { return ls_put(m, o, at, O_SHL(), v, ls_number(m, o, m.ins.ty[v], ctz64(times))) }
    return ls_put(m, o, at, O_MUL(), v, ls_number(m, o, m.ins.ty[v], times))
}

// sum + v * times, where sum = -1 is nothing
fn ls_join(mut m: Ir, mut o: Opt, at: int, sum: int, v: int, times: int) -> int {
    if sum < 0 { return ls_term(m, o, at, v, times) }
    if times < 0 { return ls_put(m, o, at, O_SUB(), sum, ls_term(m, o, at, v, 0 - times)) }
    return ls_put(m, o, at, O_ADD(), sum, ls_term(m, o, at, v, times))
}

// The parts of one level divided by `by`, added to sum: those with a positive factor first
fn ls_level_sum(mut m: Ir, mut o: Opt, at: int, level: int, sum: int, by: int) -> int {
    mut s = sum
    mut sign = 1
    while sign >= 0 - 1 {
        mut i = 0
        while i < o.su.parts {
            let t = o.su.times[i]
            if o.su.level[i] == level && t * sign > 0 { s = ls_join(m, o, at, s, o.su.part[i], t / by) }
            i += 1
        }
        sign -= 2
    }
    return s
}

// What does not change in the innermost loop, each part in front of the outermost loop it stays the
// same in; the constant goes with the first of them
fn ls_steady(mut m: Ir, mut o: Opt, constant: int) -> int {
    let before = m.ins.n
    mut s = 0 - 1
    mut level = o.su.loops.n
    while level > 0 {
        mut i = 0
        while i < o.su.parts && (o.su.level[min2(i, LS_PARTS() - 1)] != level || o.su.times[min2(i, LS_PARTS() - 1)] == 0) { i += 1 }
        if i < o.su.parts {
            let at = m.blk.last[ls_front(o, o.su.loops.d[level - 1])]
            let first = s < 0
            s = ls_level_sum(m, o, at, level, s, 1)
            if first && constant != 0 { s = ls_put(m, o, at, O_ADD(), s, ls_number(m, o, m.ins.ty[s], constant)) }
        }
        level -= 1
    }
    if m.ins.n != before { o.su.kept.d[o.su.loops.d[0]] += 1 }
    return s
}

// ---- the pass --------------------------------------------------------------------------------------
fn ls_access(mut m: Ir, mut o: Opt, v: int) {
    ls_start(m, o, v)
    let k = m.ins.k[v]
    ls_add(m, o, m.ins.a[v], 1, LS_ADDRESS(), LS_DEEP())
    if m.ins.b[v] >= 0 { ls_add(m, o, m.ins.b[v], 1 << ((k >> 4) & 15), LS_ADDRESS(), LS_DEEP()) }
    // The access adds up two parts itself
    let steady = ls_count(o, false)
    if o.su.full || steady < 2 || steady + ls_count(o, true) < 3 || o.su.kept.d[o.su.loops.d[0]] >= LS_KEPT() { return }
    // The index counts elements when all moving parts do
    mut by = 1 << gv_log(k & 15)
    mut i = 0
    while i < o.su.parts {
        if o.su.level[i] == 0 { while (o.su.times[i] & (by - 1)) != 0 { by = by >> 1 } }
        i += 1
    }
    let still = ls_steady(m, o, 0)
    m.ins.a[v] = still
    let index = ls_level_sum(m, o, v, 0, 0 - 1, by)
    m.ins.b[v] = index
    m.ins.x[v] = m.ins.x[v] + o.su.rest
    m.ins.k[v] = k - (k & 240) + (if index >= 0 { ctz64(by) << 4 } else { 0 })
    o.changed += 1
}

fn ls_sum(mut m: Ir, mut o: Opt, v: int) {
    ls_start(m, o, v)
    let ty = m.ins.ty[v]
    ls_add(m, o, m.ins.a[v], 1, LS_INNER(), LS_DEEP())
    ls_add(m, o, m.ins.b[v], if m.ins.op[v] == O_ADD() { 1 } else { 0 - 1 }, LS_INNER(), LS_DEEP())
    let constant = norm(ty, o.su.rest)
    let steady = ls_count(o, false)
    if o.su.full || steady == 0 || steady + b2i(constant != 0) < 2 || ls_count(o, true) == 0 { return }
    if o.su.kept.d[o.su.loops.d[0]] >= LS_KEPT() { return }
    let s = ls_steady(m, o, constant)
    mut plus = false
    mut i = 0
    while i < o.su.parts {
        if o.su.level[i] == 0 && o.su.times[i] > 0 { plus = true }
        i += 1
    }
    let moving = ls_level_sum(m, o, v, 0, 0 - 1, if plus { 1 } else { 0 - 1 })
    m.ins.op[v] = if plus { O_ADD() } else { O_SUB() }
    m.ins.a[v] = if plus { moving } else { s }
    m.ins.b[v] = if plus { s } else { moving }
    o.changed += 1
}

fn sums(mut m: Ir, mut o: Opt) -> bool {
    let before = o.changed
    lp_table(o.g, m)
    if o.g.w.t.n == 0 { return false }
    let total = count_uses(m, o)
    ls_roles(m, o)
    gv_table(o, total)
    gv_room(o, m)
    ints_fill(o.su.kept, o.g.w.t.n, 0)
    let old = m.ins.n
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        mut v = m.blk.first[b]
        while v >= 0 {
            let next = m.ins.nx[v]
            let op = m.ins.op[v]
            settle(m, o, v)
            if v < old && o.g.w.t.of.d[b] >= 0 {
                if is_access(op) { ls_access(m, o, v) }
                else if is_sum(op) { if o.su.role.d[v] == 0 { ls_sum(m, o, v) } }
            }
            if is_sum(op) || op == O_CONST() || op == O_NEG() || is_multiple(m, v) { ls_known(m, o, v) }
            v = next
        }
        i += 1
    }
    if o.changed == before { return false }
    settle_all(m, o)
    return true
}

// A new sum in front may have the value of an old one behind it
fn ls_known(mut m: Ir, mut o: Opt, v: int) {
    let have = gv_find(m, o, v, m.ins.blk[v])
    if have < 0 {
        gv_enter(m, o, v)
        return
    }
    ins_remove(m, v)
    m.ins.fwd[v] = have
    // Phis that stand in front of v are only settled at the end, when something has changed
    o.changed += 1
}
