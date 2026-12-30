// Control flow: known branches, empty and single blocks, jumps through phis whose value
// is known, short arms that become selections, chains of comparisons, order of blocks.
//
// These passes make raw instructions with put_in (opt_mem.r); value numbering tidies them up.

struct FlowWork {
    np: Ints, sp: Ints,                 // block: number of edges to it, and a predecessor (the only one when np is 1)
    value: Ints,                        // block or value to something, scratch
    uhead: Ints, unext: Ints, uwho: Ints, // value to the list of its users
    listed: bool,                       // the lists are made, which happens when somebody asks for the first time
    map: Ints,                          // value to its copy
    more: Ints, mnext: Ints,            // block to the new blocks that lead to it since the graph was built
    known: int,                         // answer of value_on_edge
    fwd: int                            // 1 = values were replaced, their uses are not redirected yet
}

fn flow_new() -> FlowWork {
    return FlowWork { np: ints_new(256), sp: ints_new(256), value: ints_new(4096), uhead: ints_new(4096), unext: ints_new(4096), uwho: ints_new(4096), listed: false, map: ints_new(4096), more: ints_new(256), mnext: ints_new(256), known: 0, fwd: 0 }
}

// ---- edges ------------------------------------------------------------------------------
fn fl_count(mut o: Opt, m: Ir) {
    ints_to(o.fl.np, m.blk.n, 0)
    ints_to(o.fl.sp, m.blk.n, 0 - 1)
    mut i = 0
    while i < o.g.order.n {
        o.fl.np.d[o.g.order.d[i]] = 0
        i += 1
    }
    i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        let n = n_succ(m, b)
        mut j = 0
        while j < n {
            let s = succ_at(m, b, j)
            o.fl.np.d[s] += 1
            o.fl.sp.d[s] = b
            j += 1
        }
        i += 1
    }
}

// One pair less in every phi of block `to`, the one of an edge from `from`
fn fl_drop_edge(mut m: Ir, mut o: Opt, from: int, to: int) {
    mut v = m.blk.first[to]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        let at = m.ins.a[v]
        let last = at + 2 * (m.ins.b[v] - 1)
        mut p = at
        while p < last && m.pool.d[p] != from { p += 2 }
        m.pool.d[p] = m.pool.d[last]
        m.pool.d[p + 1] = m.pool.d[last + 1]
        m.ins.b[v] = m.ins.b[v] - 1
        v = m.ins.nx[v]
    }
    o.fl.np.d[to] -= 1
    o.changed += 1
}

// The pairs of block `to` that name `from` name `now` instead
fn fl_rename_edge(mut m: Ir, to: int, from: int, now: int) {
    mut v = m.blk.first[to]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        mut p = m.ins.a[v]
        let end = p + 2 * m.ins.b[v]
        while p < end {
            if m.pool.d[p] == from { m.pool.d[p] = now }
            p += 2
        }
        v = m.ins.nx[v]
    }
}

fn has_phis(m: Ir, b: int) -> bool {
    let v = m.blk.first[b]
    if v < 0 { return false }
    return m.ins.op[v] == O_PHI()
}

fn phi_on(m: Ir, v: int, from: int) -> int {
    mut p = m.ins.a[v]
    let end = p + 2 * m.ins.b[v]
    while p < end {
        if m.pool.d[p] == from { return m.pool.d[p + 1] }
        p += 2
    }
    return 0 - 1
}

// One more pair; the pairs move to a larger place
fn phi_add(mut m: Ir, v: int, from: int, x: int) {
    let n = m.ins.b[v]
    let at = m.pool.n
    mut i = 0
    while i < 2 * n {
        ints_push(m.pool, m.pool.d[m.ins.a[v] + i])
        i += 1
    }
    ints_push(m.pool, from)
    ints_push(m.pool, x)
    m.ins.a[v] = at
    m.ins.b[v] = n + 1
}

fn to_jump(mut m: Ir, b: int, to: int) {
    let t = m.blk.last[b]
    m.ins.op[t] = O_JMP()
    m.ins.a[t] = 0 - 1
    m.ins.b[t] = to
    m.ins.c[t] = 0 - 1
    m.ins.x[t] = 0
}

// ---- cleaning up --------------------------------------------------------------------------
// Blocks that cannot be reached go, with their pairs in phis of others
fn fl_prune(mut m: Ir, mut o: Opt, f: int) {
    let s = next_stamp(o)
    opt_room(o, m)
    mut lost = 0
    mut b = m.fun.first[f]
    while b >= 0 {
        if o.g.num.d[b] < 0 {
            let n = n_succ(m, b)
            mut j = 0
            while j < n {
                o.bseen.d[succ_at(m, b, j)] = s
                j += 1
            }
            lost += 1
        }
        b = m.blk.nx[b]
    }
    if lost == 0 { return }
    o.changed += 1
    b = m.fun.first[f]
    while b >= 0 {
        let next = m.blk.nx[b]
        if o.g.num.d[b] < 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                let after = m.ins.nx[v]
                ins_remove(m, v)
                v = after
            }
            blk_unlink(m, b)
        } else if o.bseen.d[b] == s {
            mut v = m.blk.first[b]
            while v >= 0 && m.ins.op[v] == O_PHI() {
                let at = m.ins.a[v]
                let n = m.ins.b[v]
                mut to = at
                mut i = 0
                while i < n {
                    if o.g.num.d[m.pool.d[at + 2 * i]] >= 0 {
                        m.pool.d[to] = m.pool.d[at + 2 * i]
                        m.pool.d[to + 1] = m.pool.d[at + 2 * i + 1]
                        to += 2
                    }
                    i += 1
                }
                m.ins.b[v] = (to - at) / 2
                v = m.ins.nx[v]
            }
        }
        b = next
    }
}

// What stands behind a failed check or a call that never returns is not reached
fn fl_cut(mut m: Ir, mut o: Opt, b: int) {
    mut v = m.blk.first[b]
    while v >= 0 {
        let op = m.ins.op[v]
        mut dead = false
        if op == O_CHK() { dead = equals(m, m.ins.a[v], 0) }
        if op == O_CHKIDX() {
            if is_constant(m, m.ins.a[v]) && is_constant(m, m.ins.b[v]) { dead = (m.ins.x[m.ins.a[v]] < 0 || m.ins.x[m.ins.a[v]] >= right_num(m, v)) && m.ins.op[m.ins.nx[v]] != O_UNREACH() }
        }
        mut gone = false
        if op_is_call(op) { gone = (call_attr(m, v) & A_NORET()) != 0 && m.ins.op[m.ins.nx[v]] != O_UNREACH() }
        if dead || gone {
            let n = n_succ(m, b)
            mut j = 0
            while j < n {
                fl_drop_edge(m, o, b, succ_at(m, b, j))
                j += 1
            }
            while m.blk.last[b] != v { ins_remove(m, m.blk.last[b]) }
            // The check of an index stays, so that its message has the numbers
            if dead && op == O_CHK() {
                m.ins.op[v] = O_TRAP()
                m.ins.ty[v] = 0
                m.ins.a[v] = 0 - 1
                m.ins.b[v] = 0 - 1
            } else {
                m.cur = b
                emit(m, O_UNREACH(), 0, 0 - 1, 0 - 1, 0 - 1, 0, 0)
            }
            o.changed += 1
            return
        }
        v = m.ins.nx[v]
    }
}

// Branches with a known or a single target
fn fl_term(mut m: Ir, mut o: Opt, b: int) {
    let t = m.blk.last[b]
    let op = m.ins.op[t]
    if op == O_BR() {
        let yes = m.ins.b[t]
        let no = m.ins.c[t]
        let c = m.ins.a[t]
        if yes == no {
            fl_drop_edge(m, o, b, no)
            to_jump(m, b, yes)
        } else if is_constant(m, c) {
            let taken = m.ins.x[c] != 0
            fl_drop_edge(m, o, b, if taken { no } else { yes })
            to_jump(m, b, if taken { yes } else { no })
        } else if m.ins.op[c] == O_UNDEF() {
            fl_drop_edge(m, o, b, no)
            to_jump(m, b, yes)
        }
        return
    }
    if op != O_SWITCH() { return }
    let x = m.ins.a[t]
    let other = m.ins.c[t]
    let at = m.ins.b[t]
    if is_constant(m, x) {
        mut to = other
        mut i = 0
        while i < m.ins.x[t] {
            if m.pool.d[at + 2 * i] == m.ins.x[x] && to == other { to = m.pool.d[at + 2 * i + 1] }
            i += 1
        }
        // Every edge goes except one to the target
        mut kept = false
        i = 0
        while i <= m.ins.x[t] {
            let s = succ_at(m, b, i)
            if s == to && !kept { kept = true } else { fl_drop_edge(m, o, b, s) }
            i += 1
        }
        to_jump(m, b, to)
        return
    }
    mut n = 0
    mut i = 0
    while i < m.ins.x[t] {
        if m.pool.d[at + 2 * i + 1] == other {
            fl_drop_edge(m, o, b, other)
        } else {
            m.pool.d[at + 2 * n] = m.pool.d[at + 2 * i]
            m.pool.d[at + 2 * n + 1] = m.pool.d[at + 2 * i + 1]
            n += 1
        }
        i += 1
    }
    m.ins.x[t] = n
    if n == 0 { to_jump(m, b, other) }
}

fn is_empty_block(m: Ir, b: int) -> bool { return m.blk.first[b] == m.blk.last[b] && m.ins.op[m.blk.first[b]] == O_JMP() }

// Edges that lead through empty blocks to a block without phis go there directly
fn fl_skip(mut m: Ir, mut o: Opt, b: int) {
    let n = n_succ(m, b)
    mut j = 0
    while j < n {
        let from = succ_at(m, b, j)
        mut to = from
        mut steps = 0
        mut met = false
        while steps < 8 && is_empty_block(m, to) && m.ins.b[m.blk.first[to]] != to && !has_phis(m, m.ins.b[m.blk.first[to]]) {
            if o.fl.np.d[to] > 1 { met = true }
            to = m.ins.b[m.blk.first[to]]
            steps += 1
        }
        if to != from {
            // An empty block where ways meet can be the start of a loop, which becomes one with the loop at `to`
            if met { m.blk.facts[to] = 0 }
            set_succ(m, b, j, to)
            o.fl.np.d[from] -= 1
            o.fl.np.d[to] += 1
            o.fl.sp.d[to] = b
            o.changed += 1
        }
        j += 1
    }
}

// Block s has one predecessor b that leads only there: they become one block
fn fl_fuse(mut m: Ir, mut o: Opt, b: int, s: int) {
    ins_remove(m, m.blk.last[b])
    mut v = m.blk.first[s]
    while v >= 0 {
        let next = m.ins.nx[v]
        if m.ins.op[v] == O_PHI() {
            let x = settled(m, o, use_at(m, v, 0))
            known_early(o, m, v)
            ins_remove(m, v)
            m.ins.fwd[v] = x
            o.fl.fwd = 1
        } else {
            m.ins.blk[v] = b
        }
        v = next
    }
    let first = m.blk.first[s]
    let last = m.blk.last[b]
    m.ins.pv[first] = last
    if last < 0 { m.blk.first[b] = first } else { m.ins.nx[last] = first }
    m.blk.last[b] = m.blk.last[s]
    m.blk.first[s] = 0 - 1
    m.blk.last[s] = 0 - 1
    blk_unlink(m, s)
    let n = n_succ(m, b)
    mut j = 0
    while j < n {
        let t = succ_at(m, b, j)
        fl_rename_edge(m, t, s, b)
        if o.fl.sp.d[t] == s { o.fl.sp.d[t] = b }
        j += 1
    }
    o.changed += 1
}

fn fl_resolve(mut m: Ir, mut o: Opt) {
    if o.fl.fwd == 0 { return }
    o.fl.fwd = 0
    settle_all(m, o)
}

// Simplifies the graph of function f until nothing changes
fn clean(mut m: Ir, mut o: Opt, f: int) -> bool {
    let start = o.changed
    mut again = true
    mut round = 0
    while again && round < 12 {
        let before = o.changed
        cfg_order(o.g, m, f)
        fl_prune(m, o, f)
        fl_count(o, m)
        mut i = 0
        while i < o.g.order.n {
            let b = o.g.order.d[i]
            if m.blk.first[b] >= 0 {
                if round == 0 { fl_cut(m, o, b) }
                fl_term(m, o, b)
                fl_skip(m, o, b)
                while m.ins.op[m.blk.last[b]] == O_JMP() && o.fl.np.d[m.ins.b[m.blk.last[b]]] == 1 && m.ins.b[m.blk.last[b]] != b { fl_fuse(m, o, b, m.ins.b[m.blk.last[b]]) }
            }
            i += 1
        }
        fl_resolve(m, o)
        again = o.changed != before
        round += 1
    }
    return o.changed != start
}

// ---- blocks that only join edges ----------------------------------------------------------------
// q has phis and a jump to s, nothing else, and the phis are only read by the phis of s: the
// predecessors of q lead to s themselves. o.g and the counts of uses are up to date.
fn fl_absorbs(m: Ir, o: Opt, s: int, q: int) -> bool {
    if m.ins.op[m.blk.last[q]] != O_JMP() || o.g.header.d[q] == q || n_preds(o.g, q) < 2 { return false }
    mut v = m.blk.first[q]
    while m.ins.op[v] == O_PHI() {
        mut n = 0
        mut w = m.blk.first[s]
        while w >= 0 && m.ins.op[w] == O_PHI() {
            n += b2i(phi_on(m, w, q) == v)
            w = m.ins.nx[w]
        }
        if n != o.uses.d[v] { return false }
        v = m.ins.nx[v]
    }
    if v != m.blk.last[q] { return false }
    mut i = 0
    while i < n_preds(o.g, q) {
        if m.ins.op[m.blk.last[pred_at(o.g, q, i)]] != O_JMP() || o.bseen.d[pred_at(o.g, q, i)] == o.stamp { return false }
        i += 1
    }
    return true
}

fn fl_flatten(mut m: Ir, mut o: Opt) -> bool {
    let start = o.changed
    let stamp = next_stamp(o)
    count_uses(m, o)
    mut i = 1
    while i < o.g.order.n {
        let s = o.g.order.d[i]
        let n = n_preds(o.g, s)
        mut found = false
        mut j = 0
        if n > 1 && has_phis(m, s) && o.g.header.d[s] != s && o.bseen.d[s] != stamp {
            while j < n && !found {
                found = fl_absorbs(m, o, s, pred_at(o.g, s, j))
                j += 1
            }
        }
        if found { fl_flatten_one(m, o, s) }
        i += 1
    }
    return o.changed != start
}

fn fl_flatten_one(mut m: Ir, mut o: Opt, s: int) {
    let n = n_preds(o.g, s)
    o.list.n = 0
    mut j = 0
    while j < n {
        ints_push(o.list, b2i(fl_absorbs(m, o, s, pred_at(o.g, s, j))))
        j += 1
    }
    mut v = m.blk.first[s]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        let at = m.pool.n
        j = 0
        while j < n {
            let q = pred_at(o.g, s, j)
            let x = phi_on(m, v, q)
            if o.list.d[j] == 0 {
                ints_push(m.pool, q)
                ints_push(m.pool, x)
            } else {
                mut k = 0
                while k < n_preds(o.g, q) {
                    let p = pred_at(o.g, q, k)
                    ints_push(m.pool, p)
                    ints_push(m.pool, if m.ins.op[x] == O_PHI() && m.ins.blk[x] == q { phi_on(m, x, p) } else { x })
                    k += 1
                }
            }
            j += 1
        }
        m.ins.a[v] = at
        m.ins.b[v] = (m.pool.n - at) / 2
        v = m.ins.nx[v]
    }
    j = 0
    while j < n {
        let q = pred_at(o.g, s, j)
        if o.list.d[j] == 1 {
            mut k = 0
            while k < n_preds(o.g, q) {
                let p = pred_at(o.g, q, k)
                m.ins.b[m.blk.last[p]] = s
                o.bseen.d[p] = o.stamp
                k += 1
            }
            o.bseen.d[q] = o.stamp
            o.changed += 1
        }
        j += 1
    }
    o.bseen.d[s] = o.stamp
}

// ---- short arms become selections ------------------------------------------------------------------
// What an operation costs when it is done although it may not be needed; 100 = must not
fn guess_cost(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if op == O_CONST() || op == O_ADDR() || op == O_UNDEF() || op == O_JMP() || op == O_EXTENT() { return 0 }
    if op == O_LOAD() { if (m.ins.k[v] & MF_NT()) != 0 { return 1 } ; return 100 }
    if (m.ops.flags[op] & 30) != 0 || op == O_PHI() || op == O_PROJ() || op == O_SLOT() { return 100 }
    if op >= O_SDIV() && op <= O_UREM() { if is_constant(m, m.ins.b[v]) { let k = m.ins.x[m.ins.b[v]] ; return if k > 0 && (k & (k - 1)) == 0 { 2 } else { 4 } } }
    if op >= O_SDIV() && op <= O_UREM() || op == O_FDIV() || op == O_FSQRT() || op == O_VFDIV() || op == O_VFSQRT() { return 5 }
    return 1
}

fn arm_cost(m: Ir, b: int) -> int {
    mut c = 0
    mut v = m.blk.first[b]
    while v >= 0 && c < 100 {
        c += guess_cost(m, v)
        v = m.ins.nx[v]
    }
    return c
}

fn users_add(mut o: Opt, u: int, who: int) {
    if !o.fl.listed { return }
    ints_push(o.fl.uwho, who)
    ints_push(o.fl.unext, o.fl.uhead.d[u])
    o.fl.uhead.d[u] = o.fl.uwho.n - 1
}

fn users_of(mut o: Opt, m: Ir, v: int) {
    if !o.fl.listed { return }
    let n = n_uses(m, v)
    mut j = 0
    while j < n {
        let u = use_at(m, v, j)
        if u >= 0 { users_add(o, u, v) }
        j += 1
    }
}

// Lists of users for all values of the function
fn users_want(mut o: Opt, m: Ir) {
    if o.fl.listed { return }
    o.fl.listed = true
    ints_to(o.fl.uhead, m.ins.n, 0 - 1)
    o.fl.uwho.n = 0
    o.fl.unext.n = 0
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            o.fl.uhead.d[v] = 0 - 1
            v = m.ins.nx[v]
        }
        i += 1
    }
    i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            users_of(o, m, v)
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// Is a branch on c a toss of a coin? Data that was read is ordered against a value that is no constant, as in a search by halves, and what is
// chosen, x or y, is only computed. A machine guesses such a branch wrong every second time, which costs more than waiting for the load.
// Not so with bytes that are compared with a limit (mostly the same class) and not for lists and trees, whose next address is read itself.
fn coin(m: Ir, c: int, x: int, y: int) -> bool {
    if m.ins.op[c] != O_ICMP() || is_read(m, x) || is_read(m, y) { return false }
    let k = m.ins.k[c] & 255
    if k == C_EQ() || k == C_NE() { return false }
    let p = m.ins.a[c]
    let q = m.ins.b[c]
    if is_constant(m, p) || is_constant(m, q) { return false }
    return was_read(m, p) || was_read(m, q)
}

// Read, or one of two that were read
fn was_read(m: Ir, v: int) -> bool {
    if m.ins.op[v] == O_SELECT() { return m.ins.op[m.ins.b[v]] == O_LOAD() && m.ins.op[m.ins.c[v]] == O_LOAD() }
    return m.ins.op[v] == O_LOAD()
}

// Read from memory that others see too: the next node of a list, for example. What a function keeps in a slot of its own is only a variable
fn is_read(m: Ir, v: int) -> bool { return m.ins.op[v] == O_LOAD() && m.ins.op[m.ins.a[max2(v, 0)]] != O_SLOT() }

// Does v decide, in the next round of a loop, which address is read? A selection would
// make every load wait for the one before, a branch lets the machine guess.
fn feeds_address(m: Ir, o: Opt, v: int, round: bool, depth: int) -> bool {
    mut e = o.fl.uhead.d[v]
    mut n = 0
    while e >= 0 && n < 12 {
        let w = o.fl.uwho.d[e]
        let op = m.ins.op[w]
        if op == O_LOAD() {
            if round && (m.ins.a[w] == v || m.ins.b[w] == v) { return true }
        } else if depth > 0 && m.ins.blk[w] >= 0 {
            if op == O_PHI() {
                let b = m.ins.blk[w]
                if feeds_address(m, o, w, round || o.g.header.d[b] == b, depth - 1) { return true }
            } else if op >= O_ADD() && op <= O_SAR() || op == O_SDIV() || op == O_UDIV() || (op >= O_SMIN() && op <= O_UMAX()) || op == O_SELECT() || op == O_SEXT() || op == O_ZEXT() {
                if feeds_address(m, o, w, round, depth - 1) { return true }
            }
        }
        e = o.fl.unext.d[e]
        n += 1
    }
    return false
}

// The block an arm leads to, or -1: one predecessor, no phis, only a jump at its end
fn arm_target(m: Ir, o: Opt, b: int) -> int {
    let t = m.blk.last[b]
    if o.fl.np.d[b] != 1 || m.ins.op[t] != O_JMP() || has_phis(m, b) { return 0 - 1 }
    return m.ins.b[t]
}

fn move_arm(mut m: Ir, mut o: Opt, from: int, at: int) {
    mut v = m.blk.first[from]
    while v != m.blk.last[from] {
        let next = m.ins.nx[v]
        // What a load gives is known sooner now
        if m.ins.op[v] == O_LOAD() {
            known_early(o, m, v)
            o.fl.fwd = 1
            // It runs on the other way as well, where nobody may have written the bytes
            m.ins.k[v] = bor(m.ins.k[v], MF_ANY())
        }
        if m.ins.op[v] == O_EXTENT() {
            // A statement about memory does not hold on the other way
            ins_remove(m, v)
        } else {
            ins_unlink(m, v)
            ins_link_before(m, v, at)
        }
        v = next
    }
}

// br c, yes, no where both arms are short and meet again in `join`
fn fl_select(mut m: Ir, mut o: Opt, b: int) {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() { return }
    let yes = m.ins.b[t]
    let no = m.ins.c[t]
    let ty = arm_target(m, o, yes)
    let tn = arm_target(m, o, no)
    mut join = 0 - 1
    if ty >= 0 && ty == tn { join = ty } else if ty == no { join = no } else if tn == yes { join = yes }
    if join < 0 || join == b || yes == no || !has_phis(m, join) { return }
    let from_yes = if join == yes { b } else { yes }
    let from_no = if join == no { b } else { no }
    mut cost = 0
    if from_yes == yes { cost += arm_cost(m, yes) }
    if from_no == no { cost += arm_cost(m, no) }
    if cost > 6 { return }
    mut v = m.blk.first[join]
    while m.ins.op[v] == O_PHI() {
        let x = phi_on(m, v, from_yes)
        let y = phi_on(m, v, from_no)
        if x != y {
            cost += 1
            if o.g.depth.d[b] > 0 && !(is_constant(m, x) && is_constant(m, y)) && !coin(m, m.ins.a[t], x, y) {
                users_want(o, m)
                if feeds_address(m, o, v, o.g.header.d[join] == join, 4) { return }
            }
        }
        v = m.ins.nx[v]
    }
    if cost > 8 { return }
    if from_yes == yes { move_arm(m, o, yes, t) }
    if from_no == no { move_arm(m, o, no, t) }
    let c = m.ins.a[t]
    v = m.blk.first[join]
    while m.ins.op[v] == O_PHI() {
        let x = phi_on(m, v, from_yes)
        let y = phi_on(m, v, from_no)
        mut s = x
        if x != y {
            s = put_in(m, t, O_SELECT(), m.ins.ty[v], c, x, 0, 0)
            m.ins.c[s] = y
            opt_room(o, m)
            ints_to(o.fl.uhead, m.ins.n, 0 - 1)
            users_of(o, m, s)
            users_add(o, s, v)
        }
        // The edge of the no side goes, the other one now comes from b and brings s
        mut p = m.ins.a[v]
        while m.pool.d[p] != from_yes { p += 2 }
        m.pool.d[p + 1] = s
        v = m.ins.nx[v]
    }
    fl_drop_edge(m, o, from_no, join)
    if from_yes == yes { fl_rename_edge(m, join, yes, b) }
    to_jump(m, b, join)
    if from_yes == yes { fl_retire(m, o, yes) }
    if from_no == no { fl_retire(m, o, no) }
    o.fl.sp.d[join] = b
    if o.fl.np.d[join] == 1 && join != m.fun.first[m.blk.fun[b]] { fl_fuse(m, o, b, join) }
}

// The block has lost its only predecessor and has nothing but its jump
fn fl_retire(mut m: Ir, mut o: Opt, b: int) {
    ins_remove(m, m.blk.last[b])
    blk_unlink(m, b)
    o.fl.np.d[b] = 0
}

// ---- two branches become one ------------------------------------------------------------------------
fn flipped(mut m: Ir, mut o: Opt, at: int, c: int) -> int {
    if m.ins.op[c] == O_ICMP() && one_use(o, c) {
        m.ins.k[c] = cond_not(m.ins.k[c] & 255) + (m.ins.k[c] & (0 - 256))
        return c
    }
    return put_in(m, at, O_XOR(), T_I32(), c, put_number(m, at, T_I32(), 1), 0, 0)
}

// Comparisons a condition is joined from, counted up to 4
fn parts(m: Ir, c: int, depth: int) -> int {
    let op = m.ins.op[c]
    if depth == 0 || (op != O_AND() && op != O_OR()) { return 1 }
    return parts(m, m.ins.a[c], depth - 1) + parts(m, m.ins.b[c], depth - 1)
}

// b: br c1, .. ; next: br c2, .. where one target of b is `next` and the other one is a target
// of `next` too. The second condition is cheap and harmless, so both are computed and one branch is left.
fn fl_shortcut(mut m: Ir, mut o: Opt, b: int) {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() { return }
    mut k = 0
    while k < 2 {
        let next = if k == 0 { m.ins.b[t] } else { m.ins.c[t] }
        let common = if k == 0 { m.ins.c[t] } else { m.ins.b[t] }
        k += 1
        if next != common && next != b && o.fl.np.d[next] == 1 {
            let u = m.blk.last[next]
            if m.ins.op[u] == O_BR() && !has_phis(m, next) && (m.ins.b[u] == common || m.ins.c[u] == common) && m.ins.b[u] != m.ins.c[u] {
                if fl_shortcut_one(m, o, b, next, common, k == 1) { return }
            }
        }
    }
}

fn fl_shortcut_one(mut m: Ir, mut o: Opt, b: int, next: int, common: int, next_on_yes: bool) -> bool {
    let t = m.blk.last[b]
    let u = m.blk.last[next]
    let c1 = m.ins.a[t]
    let c2 = m.ins.a[u]
    if common == b || !is_bool(m, c1) || !is_bool(m, c2) { return false }
    if parts(m, c1, 3) + parts(m, c2, 3) > 4 { return false }
    mut cost = 0
    mut v = m.blk.first[next]
    while v != u {
        cost += guess_cost(m, v)
        v = m.ins.nx[v]
    }
    if cost > 3 { return false }
    v = m.blk.first[common]
    while m.ins.op[v] == O_PHI() {
        if phi_on(m, v, b) != phi_on(m, v, next) { return false }
        v = m.ins.nx[v]
    }
    let common_on_yes = m.ins.b[u] == common
    let other = if common_on_yes { m.ins.c[u] } else { m.ins.b[u] }
    // On the private successor the second test was reached for sure.
    // Keep its range information there, without assuming it on the
    // short-circuit edge. move_arm hoists any operands defined in next.
    if other != b && other != next && o.fl.np.d[other] == 1 {
        mut at = m.blk.first[other]
        while m.ins.op[at] == O_PHI() { at = m.ins.nx[at] }
        v = m.blk.first[next]
        while v != u {
            let after = m.ins.nx[v]
            if m.ins.op[v] == O_EXTENT() {
                ins_unlink(m, v)
                ins_link_before(m, v, at)
            }
            v = after
        }
    }
    move_arm(m, o, next, t)
    mut p = c1
    mut q = c2
    if next_on_yes && !common_on_yes {
        // c1 && c2 leads to other
        let both = put_in(m, t, O_AND(), T_I32(), p, q, 0, 0)
        m.ins.a[t] = both
        m.ins.b[t] = other
        m.ins.c[t] = common
    } else if !next_on_yes && common_on_yes {
        // c1 || c2 leads to common
        let any = put_in(m, t, O_OR(), T_I32(), p, q, 0, 0)
        m.ins.a[t] = any
        m.ins.b[t] = common
        m.ins.c[t] = other
    } else {
        if next_on_yes { q = flipped(m, o, t, c2) } else { p = flipped(m, o, t, c1) }
        let all = put_in(m, t, O_AND(), T_I32(), p, q, 0, 0)
        m.ins.a[t] = all
        m.ins.b[t] = other
        m.ins.c[t] = common
    }
    opt_room(o, m)
    o.uses.d[m.ins.a[t]] = 1
    // common loses the edge from next, other gets its edge from b
    fl_drop_edge(m, o, next, common)
    fl_rename_edge(m, other, next, b)
    if o.fl.sp.d[other] == next { o.fl.sp.d[other] = b }
    o.fl.sp.d[common] = b
    fl_retire(m, o, next)
    return true
}

// Both ways into s end with a store to the same place: one store behind phis of what they store
fn fl_one_store(mut m: Ir, mut o: Opt, s: int) {
    if o.fl.np.d[s] != 2 || o.g.header.d[s] == s || m.blk.first[s] < 0 { return }
    let p = pred_at(o.g, s, 0)
    let q = pred_at(o.g, s, 1)
    if p == q || m.blk.last[p] < 0 || m.blk.last[q] < 0 { return }
    if m.ins.op[m.blk.last[p]] != O_JMP() || m.ins.op[m.blk.last[q]] != O_JMP() || m.ins.b[m.blk.last[p]] != s || m.ins.b[m.blk.last[q]] != s { return }
    mut more = true
    while more {
        let v = m.ins.pv[m.blk.last[p]]
        let w = m.ins.pv[m.blk.last[q]]
        more = v >= 0 && w >= 0 && same_place(m, v, w)
        if more {
            mut c = m.ins.c[v]
            if c != m.ins.c[w] {
                let at = m.pool.n
                ints_push(m.pool, p)
                ints_push(m.pool, c)
                ints_push(m.pool, q)
                ints_push(m.pool, m.ins.c[w])
                c = put_in(m, m.blk.first[s], O_PHI(), m.ins.ty[c], at, 2, 0, 0)
            }
            mut to = m.blk.first[s]
            while m.ins.op[to] == O_PHI() { to = m.ins.nx[to] }
            m.pos = m.ins.pos[v]
            let one = put_in(m, to, O_STORE(), 0, m.ins.a[v], m.ins.b[v], m.ins.x[v], m.ins.k[v])
            m.ins.c[one] = c
            ins_remove(m, v)
            ins_remove(m, w)
            o.changed += 1
        }
    }
}

// if c { t[k] = x }, where t is a slot of this function and t[k] was read in front of the branch: the store goes behind the join, of x or of what
// was read. Nobody else can see that the old value is written once more. Then the choice is one between values
fn fl_late_store(mut m: Ir, mut o: Opt, s: int) {
    if o.fl.np.d[s] != 2 || o.g.header.d[s] == s || m.blk.first[s] < 0 || o.g.depth.d[s] == 0 { return }
    for turn in irange(0, 2) {
        let b = pred_at(o.g, s, turn)
        let arm = pred_at(o.g, s, 1 - turn)
        if b == arm || m.blk.last[b] < 0 || m.blk.last[arm] < 0 { continue }
        let t = m.blk.last[b]
        let u = m.blk.last[arm]
        if m.ins.op[t] != O_BR() || m.ins.op[u] != O_JMP() || o.fl.np.d[arm] != 1 || pred_at(o.g, arm, 0) != b { continue }
        if (m.ins.b[t] != arm || m.ins.c[t] != s) && (m.ins.c[t] != arm || m.ins.b[t] != s) { continue }
        let v = m.ins.pv[u]
        if v < 0 { continue }
        if m.ins.op[v] != O_STORE() || m.ins.op[m.ins.a[v]] != O_SLOT() { continue }
        let old = fl_read_before(m, o, v, b)
        if old < 0 { continue }
        let at = m.pool.n
        ints_push(m.pool, b)
        ints_push(m.pool, old)
        ints_push(m.pool, arm)
        ints_push(m.pool, m.ins.c[v])
        let c = put_in(m, m.blk.first[s], O_PHI(), m.ins.ty[old], at, 2, 0, 0)
        mut to = m.blk.first[s]
        while m.ins.op[to] == O_PHI() { to = m.ins.nx[to] }
        m.pos = m.ins.pos[v]
        let one = put_in(m, to, O_STORE(), 0, m.ins.a[v], m.ins.b[v], m.ins.x[v], m.ins.k[v])
        m.ins.c[one] = c
        ins_remove(m, v)
        o.changed += 1
        return
    }
}

// The load in block b that has read the place of store v and whose value is still what stands there, -1 = none. A whole number of 64 bits or a
// float: a narrow store keeps other bits than its load gives
fn fl_read_before(m: Ir, o: Opt, v: int, b: int) -> int {
    let f = m.ins.k[v] & 15
    if f != M_I64() && f != M_F64() && f != M_F32() { return 0 - 1 }
    mut w = m.ins.pv[m.blk.last[b]]
    mut n = 0
    while w >= 0 && n < 60 {
        let op = m.ins.op[w]
        if op == O_LOAD() && m.ins.a[w] == m.ins.a[v] && m.ins.b[w] == m.ins.b[v] && m.ins.x[w] == m.ins.x[v] && ((m.ins.k[w] ^ m.ins.k[v]) & 255) == 0 && m.ins.ty[w] == m.ins.ty[m.ins.c[v]] { return w }
        if op == O_STORE() || op == O_MCOPY() || op == O_MFILL() || op_is_call(op) || (m.ops.flags[op] & OF_WRITE()) != 0 { return 0 - 1 }
        w = m.ins.pv[w]
        n += 1
    }
    return 0 - 1
}

fn same_place(m: Ir, v: int, w: int) -> bool {
    if v < 0 || w < 0 { return false }
    return m.ins.op[v] == O_STORE() && m.ins.op[w] == O_STORE() && m.ins.a[v] == m.ins.a[w] && m.ins.b[v] == m.ins.b[w] && m.ins.x[v] == m.ins.x[w] && m.ins.k[v] == m.ins.k[w] && m.ins.ty[m.ins.c[v]] == m.ins.ty[m.ins.c[w]]
}

// Selections and joined branches, inner ones first; o.g is up to date
fn if_convert(mut m: Ir, mut o: Opt) -> bool {
    let start = o.changed
    fl_count(o, m)
    mut i = 0
    while i < o.g.order.n {
        fl_one_store(m, o, o.g.order.d[i])
        fl_late_store(m, o, o.g.order.d[i])
        i += 1
    }
    count_uses(m, o)
    o.fl.listed = false
    i = o.g.order.n - 1
    while i >= 0 {
        let b = o.g.order.d[i]
        if m.blk.first[b] >= 0 {
            fl_select(m, o, b)
            if m.blk.first[b] >= 0 { fl_shortcut(m, o, b) }
        }
        i -= 1
    }
    fl_resolve(m, o)
    return o.changed != start
}
