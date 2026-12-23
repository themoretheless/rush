// Jumps: blocks whose branch is known for some predecessor, chains of comparisons and
// switches, returns behind a jump, computations only one branch needs, the order of blocks.

// ---- jumps through a block whose branch is known on that way ---------------------------------
// Is the value of v known when p leads to b? The answer is o.fl.known
fn value_on_edge(m: Ir, mut o: Opt, v: int, b: int, p: int, depth: int) -> bool {
    let op = m.ins.op[v]
    if op == O_CONST() {
        o.fl.known = m.ins.x[v]
        return true
    }
    if op == O_PHI() && m.ins.blk[v] == b {
        let u = phi_on(m, v, p)
        if is_constant(m, u) {
            o.fl.known = m.ins.x[u]
            return true
        }
        return truth_on_edge(m, o, u, b, p)
    }
    if truth_on_edge(m, o, v, b, p) { return true }
    if m.ins.blk[v] != b || depth == 0 { return false }
    let two = (op >= O_ADD() && op <= O_UMAX()) || op == O_ICMP()
    if !two && !(op >= O_NEG() && op <= O_TRUNC()) { return false }
    if !value_on_edge(m, o, m.ins.a[v], b, p, depth - 1) { return false }
    let x = o.fl.known
    if !two {
        o.fl.known = fold_un(op, m.ins.ty[v], x)
        return true
    }
    if !value_on_edge(m, o, m.ins.b[v], b, p, depth - 1) { return false }
    o.fl.known = if op == O_ICMP() { b2i(cond_holds(m.ins.k[v] & 255, x, o.fl.known)) } else { fold_bin(op, m.ins.ty[v], x, o.fl.known) }
    return true
}

// A branch on v on the only way to p tells whether v is 0
fn truth_on_edge(m: Ir, mut o: Opt, v: int, b: int, p: int) -> bool {
    if m.ins.ty[v] != T_I32() { return false }
    mut to = b
    mut from = p
    mut n = 0
    while n < 4 {
        let t = m.blk.last[from]
        if t < 0 { return false }
        if m.ins.op[t] == O_BR() && m.ins.a[t] == v && m.ins.b[t] != m.ins.c[t] {
            if m.ins.b[t] == to && !is_bool(m, v) { return false }
            o.fl.known = b2i(m.ins.b[t] == to)
            return true
        }
        if o.fl.np.d[from] != 1 { return false }
        to = from
        from = o.fl.sp.d[from]
        // sp is only a hint once edges were led elsewhere: a block that does not lead here tells nothing
        if from < 0 { return false }
        if edge_count(m, from, to) == 0 { return false }
        n += 1
    }
    return false
}

// Instructions of b that have to be copied for every edge that is led past it; 100 = cannot be
fn copy_cost(m: Ir, b: int) -> int {
    mut n = 0
    mut v = m.blk.first[b]
    while v != m.blk.last[b] && n < 100 {
        let op = m.ins.op[v]
        if op == O_SLOT() || op == O_PARAM() || (op >= O_VSQADD() && op <= O_CHKQC()) || op == O_QCGET() { return 100 }
        if op != O_PHI() { n += if op_is_call(op) { 4 } else if op == O_CONST() || op == O_EXTENT() { 0 } else { 1 } }
        v = m.ins.nx[v]
    }
    return n
}

fn mapped(m: Ir, o: Opt, b: int, u: int) -> int {
    if u < 0 { return u }
    if m.ins.blk[u] != b { return u }
    return o.fl.map.d[u]
}

// Copies instruction v; its operands are translated afterwards
fn copy_ins(mut m: Ir, v: int) -> int {
    let c = ins_free(m, m.ins.op[v], m.ins.ty[v], m.ins.a[v], m.ins.b[v], m.ins.c[v], m.ins.x[v], m.ins.k[v])
    m.ins.pos[c] = m.ins.pos[v]
    let op = m.ins.op[v]
    if op_is_call(op) || op == O_RET() || op == O_STOREN() || op == O_PHI() {
        let n = if op == O_PHI() { 2 * m.ins.b[v] } else { m.ins.b[v] }
        m.ins.a[c] = pool_copy(m, m.ins.a[v], n)
    }
    if op == O_SWITCH() { m.ins.b[c] = pool_copy(m, m.ins.b[v], 2 * m.ins.x[v]) }
    return c
}

fn pool_copy(mut m: Ir, from: int, n: int) -> int {
    let at = m.pool.n
    mut i = 0
    while i < n {
        ints_push(m.pool, m.pool.d[from + i])
        i += 1
    }
    return at
}

// c is a copy of an instruction of b
fn th_operands(mut m: Ir, mut o: Opt, b: int, c: int) {
    let k = n_uses(m, c)
    mut i = 0
    while i < k {
        let u = use_at(m, c, i)
        let to = mapped(m, o, b, u)
        set_use(m, c, i, to)
        // What a phi gets on this way is known before the block begins
        if to != u && (i < 2 || !is_access(m.ins.op[c])) { if m.ins.op[u] == O_PHI() { is_sooner(m, o, c) } }
        i += 1
    }
    settle(m, o, c)
}

// Copies the body of b (without phis and its last instruction) to the end of block n as
// it runs when p leads there; o.fl.map tells what became of each value of b
fn copy_rows_of(mut m: Ir, mut o: Opt, b: int, p: int, n: int) {
    mut v = m.blk.first[b]
    while v >= 0 {
        ints_to(o.fl.map, m.ins.n, 0 - 1)
        if m.ins.op[v] == O_PHI() {
            o.fl.map.d[v] = phi_on(m, v, p)
        } else if v != m.blk.last[b] {
            let c = copy_ins(m, v)
            ints_to(o.fl.map, m.ins.n, 0 - 1)
            o.fl.map.d[v] = c
            th_operands(m, o, b, c)
            ins_link_last(m, c, n)
            ints_to(o.fl.uhead, m.ins.n, 0 - 1)
            users_of(o, m, c)
        }
        v = m.ins.nx[v]
    }
}

fn value_format(ty: int) -> int {
    if ty == T_I32() { return M_I32() }
    if ty == T_I64() { return M_I64() }
    if ty == T_F32() { return M_F32() }
    if ty == T_F64() { return M_F64() }
    return M_V()
}

// Is v, defined in b, read anywhere a copy of b could reach as well?
fn read_outside(m: Ir, o: Opt, v: int, b: int) -> bool {
    mut e = o.fl.uhead.d[v]
    while e >= 0 {
        let w = o.fl.uwho.d[e]
        if m.ins.blk[w] >= 0 {
            if m.ins.op[w] == O_PHI() {
                mut i = 0
                while i < m.ins.b[w] {
                    if use_at(m, w, i) == v && m.pool.d[m.ins.a[w] + 2 * i] != b { return true }
                    i += 1
                }
            } else if m.ins.blk[w] != b {
                return true
            }
        }
        e = o.fl.unext.d[e]
    }
    return false
}

// Values of b that are read elsewhere go through memory for a moment: every copy of b
// stores its own, promote() finds out where they meet
fn th_store(mut m: Ir, mut o: Opt, b: int, entry: int) {
    users_want(o, m)
    ints_to(o.fl.value, m.ins.n, 0 - 1)
    mut v = m.blk.first[b]
    while v >= 0 {
        let next = m.ins.nx[v]
        // the stores that this loop has put in are met as well; the table was made before them
        if v < o.fl.value.n { o.fl.value.d[v] = 0 - 1 }
        if m.ins.ty[v] != 0 {
            if read_outside(m, o, v, b) {
                let slot = put_in(m, m.blk.first[entry], O_SLOT(), T_I64(), 0 - 1, 0 - 1, 16, 16)
                o.fl.value.d[v] = slot
                // Behind the phis, or behind v itself and the further results that belong to it
                mut at = next
                while m.ins.op[at] == O_PHI() || m.ins.op[at] == O_PROJ() { at = m.ins.nx[at] }
                let w = put_in(m, at, O_STORE(), 0, slot, 0 - 1, 0, value_format(m.ins.ty[v]))
                m.ins.c[w] = v
            }
        }
        v = next
    }
}

fn th_load(mut m: Ir, at: int, slot: int, ty: int) -> int { return put_in(m, at, O_LOAD(), ty, slot, 0 - 1, 0, value_format(ty)) }

fn th_reload(mut m: Ir, mut o: Opt, b: int) {
    mut v = m.blk.first[b]
    while v >= 0 {
        let slot = if v < o.fl.value.n { o.fl.value.d[v] } else { 0 - 1 }
        if slot >= 0 {
            mut e = o.fl.uhead.d[v]
            while e >= 0 {
                let w = o.fl.uwho.d[e]
                if m.ins.blk[w] >= 0 {
                    if m.ins.op[w] == O_PHI() {
                        mut i = 0
                        while i < m.ins.b[w] {
                            let q = m.pool.d[m.ins.a[w] + 2 * i]
                            if use_at(m, w, i) == v && q != b { set_use(m, w, i, th_load(m, m.blk.last[q], slot, m.ins.ty[v])) }
                            i += 1
                        }
                    } else if m.ins.blk[w] != b {
                        let x = th_load(m, w, slot, m.ins.ty[v])
                        mut i = 0
                        while i < n_uses(m, w) {
                            if use_at(m, w, i) == v { set_use(m, w, i, x) }
                            i += 1
                        }
                    }
                }
                e = o.fl.unext.d[e]
            }
        }
        v = m.ins.nx[v]
    }
}

// The edge p to b goes to a copy of b that jumps to `to`; the copy stores what others read as b does
fn th_edge(mut m: Ir, mut o: Opt, p: int, b: int, to: int) {
    // The way through the copy may become a part of the loop at `to`: nothing is known about its rounds
    if m.blk.facts[to] != 0 { if p >= o.g.din.n || dominates(o.g, to, p) { m.blk.facts[to] = 0 } }
    let n = blk_new(m)
    blk_place_after(m, n, p)
    opt_room(o, m)
    ints_to(o.fl.np, m.blk.n, 0)
    ints_to(o.fl.sp, m.blk.n, 0 - 1)
    copy_rows_of(m, o, b, p, n)
    m.cur = n
    ir_jmp(m, to)
    let k = n_succ(m, p)
    mut j = 0
    while j < k {
        if succ_at(m, p, j) == b { set_succ(m, p, j, n) }
        j += 1
    }
    mut v = m.blk.first[to]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        let x = mapped(m, o, b, phi_on(m, v, b))
        phi_add(m, v, n, x)
        ints_to(o.fl.uhead, m.ins.n, 0 - 1)
        users_add(o, x, v)
        v = m.ins.nx[v]
    }
    fl_drop_edge(m, o, p, b)
    if o.fl.np.d[b] == 1 { o.fl.sp.d[b] = th_only(m, o, b) }
    o.fl.np.d[n] = 1
    o.fl.sp.d[n] = p
    o.fl.np.d[to] += 1
    ints_to(o.fl.uhead, m.ins.n, 0 - 1)
    ints_to(o.fl.more, m.blk.n, 0 - 1)
    ints_to(o.fl.mnext, m.blk.n, 0 - 1)
    o.fl.mnext.d[n] = o.fl.more.d[to]
    o.fl.more.d[to] = n
}

// Where the last instruction of b leads when its operand is x
fn target_for(m: Ir, b: int, x: int) -> int {
    let t = m.blk.last[b]
    if m.ins.op[t] == O_BR() { return if x != 0 { m.ins.b[t] } else { m.ins.c[t] } }
    mut i = 0
    while i < m.ins.x[t] {
        if m.pool.d[m.ins.b[t] + 2 * i] == x { return m.pool.d[m.ins.b[t] + 2 * i + 1] }
        i += 1
    }
    return m.ins.c[t]
}

// Does p lead to b, by one edge?
fn leads_once(m: Ir, p: int, b: int) -> bool {
    if m.blk.first[p] < 0 { return false }
    return edge_count(m, p, b) == 1
}

// The one block that still leads to b, or -1: among those of the graph as it was built, then among the copies made since
fn th_only(m: Ir, o: Opt, b: int) -> int {
    for i in irange(0, n_preds(o.g, b)) { if leads_once(m, pred_at(o.g, b, i), b) { return pred_at(o.g, b, i) } }
    mut q = o.fl.more.d[b]
    while q >= 0 {
        if leads_once(m, q, b) { return q }
        q = o.fl.mnext.d[q]
    }
    return 0 - 1
}

fn th_block(mut m: Ir, mut o: Opt, b: int, entry: int) {
    let t = m.blk.last[b]
    let op = m.ins.op[t]
    if (op != O_BR() && op != O_SWITCH()) || o.fl.np.d[b] < 2 { return }
    let cost = copy_cost(m, b)
    if cost > 6 { return }
    // Predecessors of the graph as it was built that still lead here, then copies that were made since
    mut stored = false
    mut left = 40
    mut i = 0
    mut q = o.fl.more.d[b]
    while (i < n_preds(o.g, b) || q >= 0) && left > 0 && o.fl.np.d[b] > 0 {
        mut p = q
        if i < n_preds(o.g, b) { p = pred_at(o.g, b, i) } else { q = o.fl.mnext.d[q] }
        if leads_once(m, p, b) { if value_on_edge(m, o, m.ins.a[t], b, p, 4) {
            let to = target_for(m, b, o.fl.known)
            let back = o.g.num.d[to] >= 0 && o.g.num.d[to] <= o.g.num.d[b]
            if to != b && !back {
                if !stored { th_store(m, o, b, entry) }
                stored = true
                th_edge(m, o, p, b, to)
                left -= 1 + cost
            }
        } }
        i += 1
    }
    if stored { th_reload(m, o, b) }
}

// Leads edges past branches that they decide; o.g is up to date. Values may be left in
// slots, so promote() has to follow when the answer is true.
fn thread(mut m: Ir, mut o: Opt, f: int) -> bool {
    let start = o.changed
    m.curfn = f
    o.fl.listed = false
    fl_count(o, m)
    ints_to(o.fl.more, m.blk.n, 0)
    let entry = m.fun.first[f]
    mut i = 0
    while i < o.g.order.n {
        o.fl.more.d[o.g.order.d[i]] = 0 - 1
        i += 1
    }
    i = 1
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        if o.g.header.d[b] != b { th_block(m, o, b, entry) }
        i += 1
    }
    if o.changed != start {
        // Blocks that nobody leads to any more still have pairs in phis
        cfg_order(o.g, m, f)
        fl_prune(m, o, f)
    }
    return o.changed != start
}

// ---- comparisons with constants, one after the other ---------------------------------------------
// The value a block compares with a constant at its end, or -1. Nothing else happens in it
// (`first` = true: the block may do other things before).
fn case_value(m: Ir, o: Opt, b: int, first: bool) -> int {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() { return 0 - 1 }
    let c = m.ins.a[t]
    if m.ins.op[c] != O_ICMP() || (m.ins.k[c] & 255) > C_NE() || !is_constant(m, m.ins.b[c]) || m.ins.b[t] == m.ins.c[t] { return 0 - 1 }
    if first { return m.ins.a[c] }
    if m.ins.blk[c] != b || !one_use(o, c) { return 0 - 1 }
    mut v = m.blk.first[b]
    while v != t {
        if v != c && m.ins.op[v] != O_CONST() { return 0 - 1 }
        v = m.ins.nx[v]
    }
    return m.ins.a[c]
}

fn case_target(m: Ir, b: int, hit: bool) -> int {
    let t = m.blk.last[b]
    let eq = (m.ins.k[m.ins.a[t]] & 255) == C_EQ()
    if eq == hit { return m.ins.b[t] }
    return m.ins.c[t]
}

// Do the phis of `to` get the same values over the edges from p and from q (when q leads there)?
fn same_on_edges(m: Ir, to: int, p: int, q: int) -> bool {
    mut v = m.blk.first[to]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        let y = phi_on(m, v, q)
        if y >= 0 && y != phi_on(m, v, p) { return false }
        v = m.ins.nx[v]
    }
    return true
}

// if x == 1 .. else if x == 5 .. else if ..: a switch from three comparisons on
fn sw_collect(mut m: Ir, mut o: Opt, b: int) {
    let x = case_value(m, o, b, true)
    if x < 0 { return }
    // A longer chain starts further up
    if o.fl.np.d[b] == 1 { if case_value(m, o, o.fl.sp.d[b], true) == x && case_value(m, o, b, false) == x && case_target(m, o.fl.sp.d[b], false) == b { return } }
    o.list.n = 0
    o.work.n = 0
    mut at = b
    mut more = true
    while more {
        ints_push(o.work, at)
        ints_push(o.list, m.ins.x[m.ins.b[m.ins.a[m.blk.last[at]]]])
        ints_push(o.list, case_target(m, at, true))
        let next = case_target(m, at, false)
        more = false
        if o.fl.np.d[next] == 1 && !has_phis(m, next) && o.work.n < 128 {
            if case_value(m, o, next, false) == x {
                more = true
                // One block will have all the edges, so equal targets need equal values
                mut i = 0
                while i < o.work.n && i < 64 && more {
                    more = same_on_edges(m, case_target(m, next, true), o.work.d[o.work.n - 1 - i], next)
                    i += 1
                }
                if o.work.n > 64 { more = more && !has_phis(m, case_target(m, next, true)) }
                at = next
            }
        }
        if !more { at = next }
    }
    if o.work.n < 3 { return }
    // The way out must not disagree with a case that has the same target either
    let last = o.work.d[o.work.n - 1]
    mut i = 0
    while i < o.work.n - 1 && i < 64 {
        if !same_on_edges(m, at, o.work.d[i], last) { return }
        i += 1
    }
    if o.work.n > 64 && has_phis(m, at) { return }
    sw_build(m, o, b, x, at)
}

fn sw_build(mut m: Ir, mut o: Opt, b: int, x: int, other: int) {
    let t = m.blk.last[b]
    let wide = if m.ins.ty[x] == T_I32() { put_in(m, t, O_SEXT(), T_I64(), x, 0 - 1, 0, 0) } else { x }
    let at = m.pool.n
    let s = next_stamp(o)
    mut i = 0
    while i < o.work.n {
        let from = o.work.d[i]
        let number = o.list.d[2 * i]
        let to = o.list.d[2 * i + 1]
        // A number that was compared before never gets here
        mut known = false
        mut p = at
        while p < m.pool.n && !known {
            known = m.pool.d[p] == number
            p += 2
        }
        if known {
            fl_drop_edge(m, o, from, to)
        } else {
            ints_push(m.pool, number)
            ints_push(m.pool, to)
            fl_rename_edge(m, to, from, b)
        }
        o.fl.sp.d[to] = b
        i += 1
    }
    fl_rename_edge(m, other, o.work.d[o.work.n - 1], b)
    o.fl.sp.d[other] = b
    m.ins.op[t] = O_SWITCH()
    m.ins.a[t] = wide
    m.ins.b[t] = at
    m.ins.x[t] = (m.pool.n - at) / 2
    m.ins.c[t] = other
    i = 1
    while i < o.work.n {
        let from = o.work.d[i]
        while m.blk.last[from] >= 0 { ins_remove(m, m.blk.last[from]) }
        blk_unlink(m, from)
        o.fl.np.d[from] = 0
        i += 1
    }
    o.changed += 1
}

// A switch with one target besides the default: an interval, or a set of up to 64 numbers
fn sw_ranges(mut m: Ir, mut o: Opt, b: int) {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_SWITCH() { return }
    let n = m.ins.x[t]
    if n == 0 { return }
    let at = m.ins.b[t]
    let to = m.pool.d[at + 1]
    mut lo = m.pool.d[at]
    mut hi = lo
    mut i = 0
    while i < n {
        if m.pool.d[at + 2 * i + 1] != to { return }
        lo = min2(lo, m.pool.d[at + 2 * i])
        hi = max2(hi, m.pool.d[at + 2 * i])
        i += 1
    }
    let span = hi - lo
    if to == m.ins.c[t] || span < 0 || span > 63 { return }
    mut set = 0
    i = 0
    while i < n {
        set = bor(set, 1 << (m.pool.d[at + 2 * i] - lo))
        i += 1
    }
    let ty = T_I64()
    mut c = 0
    if n == 1 {
        c = put_in(m, t, O_ICMP(), T_I32(), m.ins.a[t], put_number(m, t, ty, lo), 0, C_EQ() + (ty << 8))
    } else {
        let d = put_in(m, t, O_ADD(), ty, m.ins.a[t], put_number(m, t, ty, 0 - lo), 0, 0)
        c = put_in(m, t, O_ICMP(), T_I32(), d, put_number(m, t, ty, span + 1), 0, C_ULT() + (ty << 8))
        if set != low_mask(span + 1) {
            let bit = put_in(m, t, O_TRUNC(), T_I32(), put_in(m, t, O_SHR(), ty, put_number(m, t, ty, set), d, 0, 0), 0 - 1, 0, 0)
            c = put_in(m, t, O_AND(), T_I32(), c, put_in(m, t, O_AND(), T_I32(), bit, put_number(m, t, T_I32(), 1), 0, 0), 0, 0)
        }
    }
    let other = m.ins.c[t]
    i = 1
    while i < n {
        fl_drop_edge(m, o, b, to)
        i += 1
    }
    m.ins.op[t] = O_BR()
    m.ins.a[t] = c
    m.ins.b[t] = to
    m.ins.c[t] = other
    m.ins.x[t] = 0
    o.changed += 1
}

fn switches(mut m: Ir, mut o: Opt) -> bool {
    let start = o.changed
    count_uses(m, o)
    fl_count(o, m)
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        if m.blk.first[b] >= 0 {
            sw_collect(m, o, b)
            sw_ranges(m, o, b)
        }
        i += 1
    }
    return o.changed != start
}

// ---- returns -------------------------------------------------------------------------------------
// A short way to a return is repeated where a jump leads to it. Only in functions without
// calls: elsewhere the return takes the frame down, which is long.
fn returns(mut m: Ir, mut o: Opt, f: int) -> bool {
    let start = o.changed
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            if op_is_call(m.ins.op[v]) { return false }
            v = m.ins.nx[v]
        }
        i += 1
    }
    o.fl.listed = false
    fl_count(o, m)
    i = 1
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        let t = m.blk.last[b]
        if m.ins.op[t] == O_RET() && n_preds(o.g, b) > 1 && n_preds(o.g, b) <= 8 && copy_cost(m, b) <= 2 {
            mut j = 0
            while j < n_preds(o.g, b) {
                let p = pred_at(o.g, b, j)
                if m.ins.op[m.blk.last[p]] == O_JMP() && o.fl.np.d[b] > 1 {
                    ins_remove(m, m.blk.last[p])
                    copy_rows_of(m, o, b, p, p)
                    let r = copy_ins(m, t)
                    mut k = 0
                    while k < m.ins.b[r] {
                        set_use(m, r, k, mapped(m, o, b, use_at(m, r, k)))
                        k += 1
                    }
                    ins_link_last(m, r, p)
                    fl_drop_edge(m, o, p, b)
                }
                j += 1
            }
        }
        i += 1
    }
    return o.changed != start
}

// ---- computations that only one branch needs ----------------------------------------------------------
// The block that dominates all uses of v, or -1. The use of a phi is at the end of the way to it
fn sk_place(m: Ir, o: Opt, v: int) -> int {
    let b = m.ins.blk[v]
    mut at = 0 - 1
    mut n = 0
    mut e = o.fl.uhead.d[v]
    while e >= 0 {
        let w = o.fl.uwho.d[e]
        n += 1
        if n > 16 { return 0 - 1 }
        if m.ins.op[w] == O_PHI() {
            mut i = 0
            while i < m.ins.b[w] {
                if use_at(m, w, i) == v { at = sk_meet(o, at, m.pool.d[m.ins.a[w] + 2 * i]) }
                i += 1
            }
        } else {
            at = sk_meet(o, at, m.ins.blk[w])
        }
        if at == b { return 0 - 1 }
        e = o.fl.unext.d[e]
    }
    if at < 0 { return at }
    // Not into a loop, and only when some way from b does not get there
    while o.g.depth.d[at] > o.g.depth.d[b] { at = o.g.order.d[o.g.idom.d[o.g.num.d[at]]] }
    mut p = at
    while p != b {
        if n_preds(o.g, p) == 1 { if n_succ(m, pred_at(o.g, p, 0)) > 1 { return at } }
        p = o.g.order.d[o.g.idom.d[o.g.num.d[p]]]
    }
    return 0 - 1
}

fn sk_meet(o: Opt, a: int, b: int) -> int {
    if a < 0 { return b }
    return o.g.order.d[cfg_meet(o.g, o.g.num.d[a], o.g.num.d[b])]
}

// A load may go into a block that follows directly when nothing is written behind it
fn sk_load(m: Ir, o: Opt, v: int, to: int, written: bool) -> bool {
    if (m.ins.k[v] & MF_RO()) == 0 && written { return false }
    return n_preds(o.g, to) == 1 && pred_at(o.g, to, 0) == m.ins.blk[v]
}

fn sink(mut m: Ir, mut o: Opt) -> bool {
    let start = o.changed
    o.fl.listed = false
    users_want(o, m)
    mut i = o.g.order.n - 1
    while i >= 0 {
        mut v = m.blk.last[o.g.order.d[i]]
        mut written = false
        while v >= 0 {
            let prev = m.ins.pv[v]
            let op = m.ins.op[v]
            let flags = m.ops.flags[op]
            if (flags & 16) != 0 { written = true }
            if (flags & 22) == 0 && !is_rooted(op) && op != O_PHI() && op != O_PARAM() && op != O_PROJ() {
                let to = sk_place(m, o, v)
                if to >= 0 { if op != O_LOAD() || sk_load(m, o, v, to, written) {
                    mut at = m.blk.first[to]
                    while m.ins.op[at] == O_PHI() { at = m.ins.nx[at] }
                    ins_unlink(m, v)
                    ins_link_before(m, v, at)
                    o.changed += 1
                } }
            }
            v = prev
        }
        i -= 1
    }
    return o.changed != start
}

// ---- the order of blocks ---------------------------------------------------------------------------
// Blocks that end in a trap or that lead only there are cold: o.fl.value is 1 for them
fn mark_cold(mut m: Ir, mut o: Opt) {
    ints_to(o.fl.value, m.blk.n, 0)
    mut i = o.g.order.n - 1
    while i >= 0 {
        let b = o.g.order.d[i]
        let op = m.ins.op[m.blk.last[b]]
        mut cold = op == O_TRAP() || op == O_UNREACH()
        let n = n_succ(m, b)
        if n > 0 {
            cold = true
            mut j = 0
            while j < n {
                let s = succ_at(m, b, j)
                if o.g.num.d[s] <= i || o.fl.value.d[s] == 0 { cold = false }
                j += 1
            }
        }
        mut v = m.blk.first[b]
        while v >= 0 && !cold {
            if op_is_call(m.ins.op[v]) { cold = (call_attr(m, v) & (A_COLD() + A_NORET())) != 0 }
            v = m.ins.nx[v]
        }
        o.fl.value.d[b] = b2i(cold)
        i -= 1
    }
}

// The likely way is the first target of a branch and the next block in the list; cold blocks stand
// at the end. Both the list and the order that cfg_build finds are then a good layout.
fn layout(mut m: Ir, mut o: Opt, f: int) {
    cfg_build(o.g, m, f)
    count_uses(m, o)
    mark_cold(m, o)
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        let t = m.blk.last[b]
        if m.ins.op[t] == O_BR() {
            let yes = m.ins.b[t]
            let no = m.ins.c[t]
            let c = m.ins.a[t]
            let better = o.fl.value.d[yes] > o.fl.value.d[no] || (o.fl.value.d[yes] == o.fl.value.d[no] && o.g.depth.d[yes] < o.g.depth.d[no])
            if better && one_use(o, c) && (m.ins.op[c] == O_ICMP() || (m.ins.op[c] == O_FCMP() && (m.ins.k[c] & 255) <= C_NE())) {
                m.ins.k[c] = cond_not(m.ins.k[c] & 255) + (m.ins.k[c] & (0 - 256))
                m.ins.b[t] = no
                m.ins.c[t] = yes
            }
        }
        i += 1
    }
    cfg_order(o.g, m, f)
    mut last = 0 - 1
    mut cold = 0
    while cold < 2 {
        i = 0
        while i < o.g.order.n {
            let b = o.g.order.d[i]
            if o.fl.value.d[b] == cold || (i == 0 && cold == 0) {
                if !(i == 0 && cold == 1) {
                    m.blk.pv[b] = last
                    m.blk.nx[b] = 0 - 1
                    if last < 0 { m.fun.first[f] = b } else { m.blk.nx[last] = b }
                    last = b
                }
            }
            i += 1
        }
        cold += 1
    }
    m.fun.last[f] = last
}
