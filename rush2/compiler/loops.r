// Loops of one function: table, canonical form, copies, new code. Used by opt_loop.r and opt_vec.r.
//
// Canonical form: one block in front that leads nowhere but into the loop (preheader), one block
// that jumps back (latch), and blocks behind the loop that are reached from inside only (exits).
// Closed form: outside a loop its values are used only by phis of its exits, so a second copy of
// the loop needs nothing but one more pair in those phis.

fn LF_INDEPENDENT() -> int { return 1 } // rounds may run in any order
fn LF_WHOLE() -> int { return 8 }       // a loop that was inside of one that is written out: it is written out as well
fn LF_COUNTS() -> int { return 16 }     // another way stands in front of it: tables that count bytes (opt_counts.r), running sums by fours (opt_running.r), symbols out of a table (opt_symbols.r)
fn LF_FILTER() -> int { return 32 }    // a second version with a vector filter already exists
fn LF_DONE() -> int { return 2 }        // rest of a loop that was treated: leave it alone

// ---- what was done ------------------------------------------------------------------------
fn LD_ROTATE() -> int { return 0 }
fn LD_HOIST() -> int { return 1 }
fn LD_EASE() -> int { return 2 }
fn LD_CHECK() -> int { return 3 }
fn LD_CELL() -> int { return 4 }
fn LD_UNSWITCH() -> int { return 5 }
fn LD_PEEL() -> int { return 6 }
fn LD_WRITE_OUT() -> int { return 7 }
fn LD_DELETE() -> int { return 8 }
fn LD_VECTOR() -> int { return 9 }
fn LD_UNROLL() -> int { return 10 }
fn LD_POINTER() -> int { return 11 }
fn LD_TURN() -> int { return 12 }
fn LD_TWIN() -> int { return 13 }
fn LD_COUNTS() -> int { return 14 }
fn LD_RUNNING() -> int { return 15 }
fn LD_SYMBOLS() -> int { return 16 }
fn LD_DELTA() -> int { return 17 }
fn LD_BISECT() -> int { return 18 }
fn LD_SAMPLES() -> int { return 19 }
fn LD_QUADRATIC() -> int { return 20 }
fn LD_ROUNDS() -> int { return 21 }
fn LD_FILTER() -> int { return 22 }
fn LD_CHAIN() -> int { return 23 }
fn LD_TEXT() -> int { return 24 }
fn LD_SWEEPS() -> int { return 25 }
fn LD_CHANNEL() -> int { return 26 }
fn LD_LAST() -> int { return 27 }

fn lp_did(mut g: Cfg, what: int) {
    lp_room(g.w.did, LD_LAST())
    g.w.did.d[what] += 1
}

// ---- arrays by value and by block ----------------------------------------------------
fn lp_room(mut v: Ints, n: int) {
    if v.n < n {
        ints_room(v, n - v.n)
        v.n = n
    }
}

fn lp_sync(mut g: Cfg, m: Ir) {
    let n = m.ins.n
    if g.w.c.val.n < n {
        lp_room(g.w.c.val, n)
        lp_room(g.w.c.mark, n)
        lp_room(g.w.v.lo, n)
        lp_room(g.w.v.hi, n)
        lp_room(g.w.v.rmark, n)
        lp_room(g.w.v.lin, n)
        lp_room(g.w.v.lmark, n)
        lp_room(g.w.v.exa, n)
        lp_room(g.w.v.emark, n)
        lp_room(g.w.v.live, n)
        lp_room(g.w.v.use, n)
    }
    let k = m.blk.n
    if g.w.c.blk.n < k {
        lp_room(g.w.c.blk, k)
        lp_room(g.w.c.bmark, k)
        // Blocks that are new since the table was built stand in no loop
        while g.w.t.of.n < k { ints_push(g.w.t.of, 0 - 1) }
    }
}

// ---- table --------------------------------------------------------------------------------
fn lp_in(t: LoopTab, b: int, r: int) -> bool {
    mut x = t.of.d[b]
    while x > r { x = t.up.d[x] }
    return x == r
}

fn lp_block(t: LoopTab, r: int, i: int) -> int { return t.blocks.d[t.from.d[r] + i] }

// Is the value defined inside the loop?
fn lp_varies(g: Cfg, m: Ir, r: int, v: int) -> bool {
    if v < 0 { return false }
    return lp_in(g.w.t, m.ins.blk[v], r)
}

fn lp_find_blocks(mut g: Cfg, h: int, r: int) {
    g.stack.n = 0
    mut i = 0
    while i < n_preds(g, h) {
        let p = pred_at(g, h, i)
        if dominates(g, h, p) && g.w.t.of.d[p] != r {
            g.w.t.of.d[p] = r
            ints_push(g.stack, p)
        }
        i += 1
    }
    g.w.t.of.d[h] = r
    while g.stack.n > 0 {
        let b = ints_pop(g.stack)
        if b != h {
            i = 0
            while i < n_preds(g, b) {
                let p = pred_at(g, b, i)
                if g.w.t.of.d[p] != r {
                    g.w.t.of.d[p] = r
                    ints_push(g.stack, p)
                }
                i += 1
            }
        }
    }
}

// The block in front and the block that jumps back, -1 where the form is not canonical
fn lp_find_ends(mut g: Cfg, m: Ir, r: int) {
    let h = g.w.t.head.d[r]
    mut pre = 0 - 1
    mut latch = 0 - 1
    mut outside = 0
    mut inside = 0
    mut i = 0
    while i < n_preds(g, h) {
        let p = pred_at(g, h, i)
        if lp_in(g.w.t, p, r) {
            latch = p
            inside += 1
        } else {
            pre = p
            outside += 1
        }
        i += 1
    }
    if outside != 1 { pre = 0 - 1 } else if n_succ(m, pre) != 1 { pre = 0 - 1 }
    if inside != 1 { latch = 0 - 1 }
    g.w.t.pre.d[r] = pre
    g.w.t.latch.d[r] = latch
}

fn lp_table(mut g: Cfg, m: Ir) {
    lp_sync(g, m)
    g.w.t.n = 0
    g.w.t.head.n = 0
    g.w.t.up.n = 0
    mut i = 0
    while i < g.order.n {
        g.w.t.of.d[g.order.d[i]] = 0 - 1
        i += 1
    }
    i = 0
    while i < g.order.n {
        let h = g.order.d[i]
        if g.header.d[h] == h {
            let r = ints_push(g.w.t.head, h)
            ints_push(g.w.t.up, g.w.t.of.d[h])
            lp_find_blocks(g, h, r)
        }
        i += 1
    }
    let n = g.w.t.head.n
    g.w.t.n = n
    ints_fill(g.w.t.count, n, 0)
    ints_fill(g.w.t.from, n, 0)
    ints_fill(g.w.t.pre, n, 0 - 1)
    ints_fill(g.w.t.latch, n, 0 - 1)
    mut total = 0
    i = 0
    while i < g.order.n {
        mut x = g.w.t.of.d[g.order.d[i]]
        while x >= 0 {
            g.w.t.count.d[x] += 1
            total += 1
            x = g.w.t.up.d[x]
        }
        i += 1
    }
    mut at = 0
    mut r = 0
    while r < n {
        g.w.t.from.d[r] = at
        at += g.w.t.count.d[r]
        g.w.t.count.d[r] = 0
        r += 1
    }
    ints_fill(g.w.t.blocks, total, 0)
    i = 0
    while i < g.order.n {
        let b = g.order.d[i]
        mut x = g.w.t.of.d[b]
        while x >= 0 {
            g.w.t.blocks.d[g.w.t.from.d[x] + g.w.t.count.d[x]] = b
            g.w.t.count.d[x] += 1
            x = g.w.t.up.d[x]
        }
        i += 1
    }
    r = 0
    while r < n {
        lp_find_ends(g, m, r)
        r += 1
    }
}

// Checks and statements about memory: what they say holds wherever they lead to
fn lp_list(mut g: Cfg, m: Ir) {
    g.w.v.checks.n = 0
    g.w.v.extents.n = 0
    mut i = 0
    while i < g.order.n {
        mut v = m.blk.first[g.order.d[i]]
        while v >= 0 {
            let op = m.ins.op[v]
            if op == O_EXTENT() { ints_push(g.w.v.extents, v) }
            else if (op == O_CHK() || op == O_CHKIDX()) && g.w.v.checks.n < 64 { ints_push(g.w.v.checks, v) }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// An access with nt is valid as soon as its operands have their values. Copies of a round have the values of its
// counters earlier than the round had them, and a sum has its value before the check that it loses. So an address made
// from such values loses the statement.
fn lp_doubt(mut m: Ir, g: Cfg) {
    mut i = 0
    while i < g.order.n {
        mut v = m.blk.first[g.order.d[i]]
        while v >= 0 {
            if lp_is_access(m, v) {
                if (m.ins.k[v] & MF_NT()) != 0 && (lp_comes_early(m, m.ins.a[v], 0) || lp_comes_early(m, m.ins.b[v], 0)) { m.ins.k[v] = m.ins.k[v] & ~MF_NT() }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// Does v follow from a phi or a checked sum by operations without conditions? A mask with a constant ends the search:
// what is said of `x & 7` holds for every x
fn lp_comes_early(m: Ir, v: int, deep: int) -> bool {
    if v < 0 { return false }
    let op = m.ins.op[v]
    if op == O_PHI() || (op_flags(m, v) & OF_TRAP()) != 0 || deep > 8 { return true }
    if (op_flags(m, v) & (OF_KEEP() + OF_READ())) != 0 { return false }
    if op == O_AND() && (m.ins.op[m.ins.a[v]] == O_CONST() || m.ins.op[m.ins.b[v]] == O_CONST()) { return false }
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        if lp_comes_early(m, use_at(m, v, i), deep + 1) { return true }
        i += 1
    }
    return false
}

// Has the loop another loop inside?
fn lp_is_inner(t: LoopTab, r: int) -> bool {
    mut i = r + 1
    while i < t.n {
        if t.up.d[i] == r { return false }
        i += 1
    }
    return true
}

fn lp_size(g: Cfg, m: Ir, r: int) -> int {
    mut n = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if m.ins.op[v] != O_PHI() && m.ins.op[v] != O_CONST() { n += 1 }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return n
}

// Blocks outside that a block of the loop leads to, each of them once
fn lp_exits(g: Cfg, m: Ir, r: int, mut out: Ints) {
    out.n = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        mut j = 0
        while j < n_succ(m, b) {
            let s = succ_at(m, b, j)
            if !lp_in(g.w.t, s, r) && !lp_has(out, s) { ints_push(out, s) }
            j += 1
        }
        i += 1
    }
}

fn lp_has(list: Ints, x: int) -> bool {
    mut i = 0
    while i < list.n {
        if list.d[i] == x { return true }
        i += 1
    }
    return false
}

// Uses of every value in the whole function, in g.w.x.uses. Only what stands in the function is set to 0 first: the table has a place for
// every instruction of the module, and this runs for each loop
fn lp_count_uses(m: Ir, mut g: Cfg) {
    lp_room(g.w.x.uses, m.ins.n + 64)
    // Ordinary operands have reachable definitions. A phi may also name a value
    // on an unreachable edge, so clear its incoming values explicitly.
    for i in irange(0, g.order.n) {
        mut v = m.blk.first[g.order.d[i]]
        while v >= 0 {
            g.w.x.uses.d[v] = 0
            if m.ins.op[v] == O_PHI() {
                for j in irange(0, m.ins.b[v]) {
                    let u = m.pool.d[m.ins.a[v] + 2 * j + 1]
                    if u >= 0 { g.w.x.uses.d[u] = 0 }
                }
            }
            v = m.ins.nx[v]
        }
    }
    for i in irange(0, g.order.n) {
        mut v = m.blk.first[g.order.d[i]]
        while v >= 0 {
            uses_add(m, g.w.x.uses, v, 1)
            v = m.ins.nx[v]
        }
    }
}

// ---- phis ------------------------------------------------------------------------------------
// A phi without pairs at the start of a block
fn lp_phi(mut m: Ir, b: int, ty: int) -> int {
    let v = ins_free(m, O_PHI(), ty, m.pool.n, 0, 0 - 1, 0, 0)
    let first = m.blk.first[b]
    if first < 0 { ins_link_last(m, v, b) } else { ins_link_before(m, v, first) }
    return v
}

fn lp_phi_add(mut m: Ir, v: int, from: int, val: int) {
    let n = m.ins.b[v]
    let at = m.ins.a[v]
    if at + 2 * n != m.pool.n {
        let to = m.pool.n
        ints_room(m.pool, 2 * n + 2)
        mut i = 0
        while i < 2 * n {
            m.pool.d[to + i] = m.pool.d[at + i]
            i += 1
        }
        m.pool.n = to + 2 * n
        m.ins.a[v] = to
    }
    ints_push(m.pool, from)
    ints_push(m.pool, val)
    m.ins.b[v] = n + 1
}

fn lp_phi_from(m: Ir, v: int, i: int) -> int { return m.pool.d[m.ins.a[v] + 2 * i] }

fn lp_phi_cut(mut m: Ir, v: int, i: int) {
    let n = m.ins.b[v] - 1
    let at = m.ins.a[v]
    mut j = 2 * i
    while j < 2 * n {
        m.pool.d[at + j] = m.pool.d[at + j + 2]
        j += 1
    }
    m.ins.b[v] = n
}

fn lp_phi_of(m: Ir, v: int, from: int) -> int {
    mut i = 0
    while i < m.ins.b[v] {
        if lp_phi_from(m, v, i) == from { return use_at(m, v, i) }
        i += 1
    }
    return 0 - 1
}

fn lp_phi_set(mut m: Ir, v: int, from: int, val: int) {
    mut i = 0
    while i < m.ins.b[v] {
        if lp_phi_from(m, v, i) == from { set_use(m, v, i, val) }
        i += 1
    }
}

fn lp_is_phi(m: Ir, v: int) -> bool { return v >= 0 && m.ins.op[v] == O_PHI() }

// One edge from p to b is gone
fn lp_cut_edge(mut m: Ir, b: int, p: int) {
    mut v = m.blk.first[b]
    while lp_is_phi(m, v) {
        mut i = 0
        mut done = false
        while i < m.ins.b[v] && !done {
            if lp_phi_from(m, v, i) == p {
                lp_phi_cut(m, v, i)
                done = true
            }
            i += 1
        }
        v = m.ins.nx[v]
    }
}

// The edges from p now come from q
fn lp_rename_pred(mut m: Ir, b: int, p: int, q: int) {
    mut v = m.blk.first[b]
    while lp_is_phi(m, v) {
        mut i = 0
        while i < m.ins.b[v] {
            if lp_phi_from(m, v, i) == p { m.pool.d[m.ins.a[v] + 2 * i] = q }
            i += 1
        }
        v = m.ins.nx[v]
    }
}

fn lp_turn(mut m: Ir, p: int, old: int, to: int) {
    mut i = 0
    while i < n_succ(m, p) {
        if succ_at(m, p, i) == old { set_succ(m, p, i, to) }
        i += 1
    }
}

// ---- blocks ----------------------------------------------------------------------------------
fn lp_block_before(mut m: Ir, to: int) -> int {
    let b = blk_new(m)
    let at = m.blk.pv[to]
    if at < 0 { blk_place(m, b) } else { blk_place_after(m, b, at) }
    return b
}

fn lp_block_last(mut m: Ir) -> int {
    let b = blk_new(m)
    blk_place(m, b)
    return b
}

fn lp_jmp(mut m: Ir, b: int, to: int) {
    m.cur = b
    ir_jmp(m, to)
}

// The blocks in `list` lead to a new block in front of `to` instead. With `keep` the new block has a
// phi for every phi of `to`, also when a single value would do: exits of a loop stay in closed form.
fn lp_gather(mut m: Ir, to: int, list: Ints, keep: bool) -> int {
    let n = lp_block_before(m, to)
    mut v = m.blk.first[to]
    while lp_is_phi(m, v) {
        mut same = 0 - 1
        mut many = keep
        mut i = 0
        while i < m.ins.b[v] {
            if lp_has(list, lp_phi_from(m, v, i)) {
                let x = use_at(m, v, i)
                if same >= 0 && x != same { many = true }
                same = x
            }
            i += 1
        }
        mut to_val = same
        if many {
            to_val = lp_phi(m, n, m.ins.ty[v])
            m.ins.pos[to_val] = m.ins.pos[v]
        }
        i = 0
        while i < m.ins.b[v] {
            if lp_has(list, lp_phi_from(m, v, i)) {
                if many { lp_phi_add(m, to_val, lp_phi_from(m, v, i), use_at(m, v, i)) }
                lp_phi_cut(m, v, i)
            } else {
                i += 1
            }
        }
        lp_phi_add(m, v, n, to_val)
        v = m.ins.nx[v]
    }
    mut k = 0
    while k < list.n {
        lp_turn(m, list.d[k], to, n)
        k += 1
    }
    lp_jmp(m, n, to)
    return n
}

// ---- canonical form ------------------------------------------------------------------------------
fn lp_pick_preds(mut g: Cfg, b: int, r: int, inside: bool) {
    g.w.p.n = 0
    mut i = 0
    while i < n_preds(g, b) {
        let p = pred_at(g, b, i)
        if lp_in(g.w.t, p, r) == inside && !lp_has(g.w.p, p) { ints_push(g.w.p, p) }
        i += 1
    }
}

// One step towards the canonical form of a loop; true when the table is out of date
fn lp_canon_step(mut m: Ir, mut g: Cfg, r: int) -> bool {
    let h = g.w.t.head.d[r]
    if g.w.t.pre.d[r] < 0 {
        lp_pick_preds(g, h, r, false)
        lp_gather(m, h, g.w.p, false)
        return true
    }
    if g.w.t.latch.d[r] < 0 {
        lp_pick_preds(g, h, r, true)
        lp_gather(m, h, g.w.p, false)
        return true
    }
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        mut j = 0
        while j < n_succ(m, b) {
            let s = succ_at(m, b, j)
            if !lp_in(g.w.t, s, r) {
                mut k = 0
                while k < n_preds(g, s) {
                    if !lp_in(g.w.t, pred_at(g, s, k), r) {
                        lp_pick_preds(g, s, r, true)
                        lp_gather(m, s, g.w.p, true)
                        return true
                    }
                    k += 1
                }
            }
            j += 1
        }
        i += 1
    }
    return false
}

// The order and loop table from lp_tidy (or cfg_build and lp_table) are current.
// Refresh both after each change of edges. Only the final graph needs its check list.
fn lp_canon(mut m: Ir, mut g: Cfg, f: int) -> bool {
    m.curfn = f
    mut any = false
    mut r = 0
    while r < g.w.t.n {
        if lp_canon_step(m, g, r) {
            any = true
            cfg_build(g, m, f)
            lp_table(g, m)
            r = 0
        } else { r += 1 }
    }
    lp_list(g, m)
    return any
}

// ---- closed form -----------------------------------------------------------------------------------
fn lp_exit_phi(mut m: Ir, g: Cfg, b: int, v: int) -> int {
    mut p = m.blk.first[b]
    while lp_is_phi(m, p) {
        mut all = m.ins.b[p] > 0
        mut i = 0
        while i < m.ins.b[p] {
            if use_at(m, p, i) != v { all = false }
            i += 1
        }
        if all { return p }
        p = m.ins.nx[p]
    }
    m.pos = m.ins.pos[v]
    p = lp_phi(m, b, m.ins.ty[v])
    mut i = 0
    while i < n_preds(g, b) {
        lp_phi_add(m, p, pred_at(g, b, i), v)
        i += 1
    }
    return p
}

// The value v of loop r as the end of block b, which stands outside, sees it. Exits are in g.w.e
fn lp_seen_at(mut m: Ir, mut g: Cfg, r: int, v: int, b: int) -> int {
    if g.w.c.bmark.d[b] == g.w.c.tick { return g.w.c.blk.d[b] }
    mut to = 0 - 1
    mut i = 0
    while i < g.w.e.n && to < 0 {
        let e = g.w.e.d[i]
        if e == b { to = lp_exit_phi(m, g, b, v) } else if dominates(g, e, b) { to = lp_seen_at(m, g, r, v, e) }
        i += 1
    }
    if to < 0 {
        if n_preds(g, b) == 1 {
            to = lp_seen_at(m, g, r, v, pred_at(g, b, 0))
        } else {
            // Known before its operands are asked for: they may lead back here
            to = lp_phi(m, b, m.ins.ty[v])
            g.w.c.bmark.d[b] = g.w.c.tick
            g.w.c.blk.d[b] = to
            i = 0
            while i < n_preds(g, b) {
                let p = pred_at(g, b, i)
                let x = lp_seen_at(m, g, r, v, p)
                lp_phi_add(m, to, p, x)
                i += 1
            }
        }
    }
    g.w.c.bmark.d[b] = g.w.c.tick
    g.w.c.blk.d[b] = to
    return to
}

// Uses of values of the loop in the rest of the function: (value, user, operand) in g.w.z
fn lp_far_uses(m: Ir, mut g: Cfg, r: int) {
    g.w.z.n = 0
    mut i = 0
    while i < g.order.n {
        let b = g.order.d[i]
        if !lp_in(g.w.t, b, r) {
            // Every ordinary use of a loop value is dominated by the header.
            // A phi uses it on an edge and must be checked even at other joins.
            let below = dominates(g, g.w.t.head.d[r], b)
            mut v = m.blk.first[b]
            while v >= 0 && (below || m.ins.op[v] == O_PHI()) {
                let n = n_uses(m, v)
                mut k = 0
                while k < n {
                    let u = use_at(m, v, k)
                    if lp_varies(g, m, r, u) {
                        if !lp_is_phi(m, v) || !lp_in(g.w.t, lp_phi_from(m, v, k), r) {
                            ints_push(g.w.z, u)
                            ints_push(g.w.z, v)
                            ints_push(g.w.z, k)
                        }
                    }
                    k += 1
                }
                v = m.ins.nx[v]
            }
        }
        i += 1
    }
}

fn lp_close(mut m: Ir, mut g: Cfg, r: int) {
    lp_sync(g, m)
    lp_far_uses(m, g, r)
    if g.w.z.n == 0 { return }
    lp_exits(g, m, r, g.w.e)
    mut i = 0
    while i < g.w.z.n {
        let v = g.w.z.d[i]
        if v >= 0 {
            g.w.c.tick += 1
            mut j = i
            while j < g.w.z.n {
                if g.w.z.d[j] == v {
                    let user = g.w.z.d[j + 1]
                    let k = g.w.z.d[j + 2]
                    let b = if lp_is_phi(m, user) { lp_phi_from(m, user, k) } else { m.ins.blk[user] }
                    let x = lp_seen_at(m, g, r, v, b)
                    set_use(m, user, k, x)
                    g.w.z.d[j] = 0 - 1
                }
                j += 3
            }
        }
        i += 3
    }
}

// ---- copies --------------------------------------------------------------------------------------------
fn lp_copies(mut g: Cfg, m: Ir) {
    lp_sync(g, m)
    g.w.c.tick += 1
}

fn lp_is(mut g: Cfg, v: int, to: int) {
    if v >= g.w.c.val.n {
        lp_room(g.w.c.val, v + 64)
        lp_room(g.w.c.mark, v + 64)
    }
    g.w.c.val.d[v] = to
    g.w.c.mark.d[v] = g.w.c.tick
}

fn lp_known(g: Cfg, v: int) -> bool { return v >= 0 && v < g.w.c.mark.n && g.w.c.mark.d[v] == g.w.c.tick }

fn lp_got(g: Cfg, v: int) -> int {
    if lp_known(g, v) { return g.w.c.val.d[v] }
    return v
}

fn lp_got_block(g: Cfg, b: int) -> int {
    if b < g.w.c.bmark.n && g.w.c.bmark.d[b] == g.w.c.tick { return g.w.c.blk.d[b] }
    return b
}

// The same instruction with lists of its own, in no block
fn lp_twin(mut m: Ir, v: int) -> int {
    m.pos = m.ins.pos[v]
    let op = m.ins.op[v]
    let t = ins_free(m, op, m.ins.ty[v], m.ins.a[v], m.ins.b[v], m.ins.c[v], m.ins.x[v], m.ins.k[v])
    mut n = 0
    mut from = m.ins.a[v]
    if op == O_PHI() { n = 2 * m.ins.b[v] }
    if op == O_CALL() || op == O_CALLP() || op == O_CALLX() || op == O_RET() || op == O_STOREN() { n = m.ins.b[v] }
    if op == O_SWITCH() {
        n = 2 * m.ins.x[v]
        from = m.ins.b[v]
    }
    if n > 0 {
        let to = m.pool.n
        ints_room(m.pool, n)
        mut i = 0
        while i < n {
            m.pool.d[to + i] = m.pool.d[from + i]
            i += 1
        }
        m.pool.n = to + n
        if op == O_SWITCH() { m.ins.b[t] = to } else { m.ins.a[t] = to }
    }
    return t
}

fn lp_map_uses(mut m: Ir, g: Cfg, v: int) {
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        let u = use_at(m, v, i)
        if lp_known(g, u) { set_use(m, v, i, lp_got(g, u)) }
        i += 1
    }
}

// Operands, blocks of phis and targets of jumps of a copied block
fn lp_map_block(mut m: Ir, g: Cfg, b: int) {
    mut v = m.blk.first[b]
    while v >= 0 {
        lp_map_uses(m, g, v)
        if lp_is_phi(m, v) {
            mut i = 0
            while i < m.ins.b[v] {
                m.pool.d[m.ins.a[v] + 2 * i] = lp_got_block(g, lp_phi_from(m, v, i))
                i += 1
            }
        }
        v = m.ins.nx[v]
    }
    mut i = 0
    while i < n_succ(m, b) {
        set_succ(m, b, i, lp_got_block(g, succ_at(m, b, i)))
        i += 1
    }
}

// A second copy of loop r at the end of the function. Its exits are those of the loop and their phis
// have the new pairs; its header still names the preheader of the first copy. lp_got and lp_got_block
// tell the copy of a value and a block.
fn lp_clone(mut m: Ir, mut g: Cfg, r: int) {
    lp_copies(g, m)
    lp_exits(g, m, r, g.w.e)
    let n = g.w.t.count.d[r]
    let fresh = m.blk.n
    mut i = 0
    while i < n {
        let b = lp_block(g.w.t, r, i)
        let c = lp_block_last(m)
        m.blk.facts[c] = m.blk.facts[b]
        g.w.c.blk.d[b] = c
        g.w.c.bmark.d[b] = g.w.c.tick
        mut v = m.blk.first[b]
        while v >= 0 {
            let t = lp_twin(m, v)
            ins_link_last(m, t, c)
            lp_is(g, v, t)
            v = m.ins.nx[v]
        }
        i += 1
    }
    i = 0
    while i < n {
        lp_map_block(m, g, fresh + i)
        i += 1
    }
    i = 0
    while i < g.w.e.n {
        mut v = m.blk.first[g.w.e.d[i]]
        while lp_is_phi(m, v) {
            let pairs = m.ins.b[v]
            mut k = 0
            while k < pairs {
                let p = lp_phi_from(m, v, k)
                let x = use_at(m, v, k)
                if lp_got_block(g, p) != p { lp_phi_add(m, v, lp_got_block(g, p), lp_got(g, x)) }
                k += 1
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    lp_sync(g, m)
}

// ---- clean-up -------------------------------------------------------------------------------------------
// Uses of replaced values go to what replaced them, and the replaced instructions disappear
fn lp_settle(mut m: Ir, f: int) {
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let q = m.ins.nx[v]
            if m.ins.fwd[v] != v { ins_remove(m, v) } else { resolve_uses(m, v) }
            v = q
        }
        b = m.blk.nx[b]
    }
}

fn lp_needed(mut g: Cfg, v: int) {
    if v >= 0 && g.w.v.live.d[v] != g.w.v.tick {
        g.w.v.live.d[v] = g.w.v.tick
        ints_push(g.stack, v)
    }
}

// Removes everything nobody needs, values that only feed each other round a loop included
fn lp_sweep(mut m: Ir, mut g: Cfg, f: int) -> bool {
    lp_sync(g, m)
    g.w.v.tick += 1
    g.stack.n = 0
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            if (op_flags(m, v) & OF_KEEP()) != 0 { lp_needed(g, v) }
            // The results of a call through an address tell the types of those behind them
            if m.ins.op[v] == O_PROJ() && m.ins.op[m.ins.a[v]] == O_CALLP() { lp_needed(g, v) }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    while g.stack.n > 0 {
        let v = ints_pop(g.stack)
        let n = n_uses(m, v)
        mut i = 0
        while i < n {
            lp_needed(g, use_at(m, v, i))
            i += 1
        }
    }
    mut any = false
    b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let q = m.ins.nx[v]
            if g.w.v.live.d[v] != g.w.v.tick {
                ins_remove(m, v)
                any = true
            }
            v = q
        }
        b = m.blk.nx[b]
    }
    return any
}

fn lp_cut_dead(mut m: Ir, g: Cfg, f: int) -> bool {
    mut any = false
    mut b = m.fun.first[f]
    while b >= 0 {
        let q = m.blk.nx[b]
        if g.num.d[b] < 0 {
            mut i = 0
            while i < n_succ(m, b) {
                let s = succ_at(m, b, i)
                if g.num.d[s] >= 0 { lp_cut_edge(m, s, b) }
                i += 1
            }
            blk_unlink(m, b)
            mut v = m.blk.first[b]
            while v >= 0 {
                let w = m.ins.nx[v]
                ins_remove(m, v)
                v = w
            }
            any = true
        }
        b = q
    }
    return any
}

// A branch on a constant or with equal targets becomes a jump
fn lp_fold_branch(mut m: Ir, b: int) -> bool {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() { return false }
    let yes = m.ins.b[t]
    let no = m.ins.c[t]
    let c = resolve(m, m.ins.a[t])
    mut to = 0 - 1
    if yes == no { to = yes }
    if m.ins.op[c] == O_CONST() { to = if (m.ins.x[c] & 4294967295) != 0 { yes } else { no } }
    if to < 0 { return false }
    lp_cut_edge(m, if to == yes { no } else { yes }, b)
    ins_remove(m, t)
    lp_jmp(m, b, to)
    return true
}

fn lp_join(mut m: Ir, b: int, s: int) {
    ins_remove(m, m.blk.last[b])
    mut v = m.blk.first[s]
    while v >= 0 {
        let q = m.ins.nx[v]
        ins_unlink(m, v)
        ins_link_last(m, v, b)
        v = q
    }
    mut i = 0
    while i < n_succ(m, b) {
        lp_rename_pred(m, succ_at(m, b, i), s, b)
        i += 1
    }
    blk_unlink(m, s)
}

// Phis with a single pair, or whose pairs all name one value or the phi itself, are that value
fn lp_plain_phis(mut m: Ir, b: int) -> bool {
    mut any = false
    mut v = m.blk.first[b]
    while lp_is_phi(m, v) {
        let q = m.ins.nx[v]
        mut one = 0 - 1
        mut many = false
        mut i = 0
        while i < m.ins.b[v] {
            let x = resolve(m, use_at(m, v, i))
            if x != v {
                if one >= 0 && one != x { many = true }
                one = x
            }
            i += 1
        }
        if !many && one >= 0 {
            replace_with(m, v, one)
            ins_unlink(m, v)
            any = true
        }
        v = q
    }
    return any
}

// (x + 1) + 1 = x + 2: the counters of copied rounds hang on one another
fn lp_fold_sum(mut m: Ir, v: int, a: int, b: int) -> bool {
    if m.ins.op[a] != O_ADD() || !lp_is_const(m, m.ins.b[a]) { return false }
    m.pos = m.ins.pos[v]
    let ty = m.ins.ty[v]
    let sum = ins_free(m, O_CONST(), ty, 0 - 1, 0 - 1, 0 - 1, lp_wrap(ty, m.ins.x[b] + m.ins.x[m.ins.b[a]]), 0)
    ins_link_before(m, sum, v)
    m.ins.b[v] = sum
    m.ins.a[v] = m.ins.a[a]
    return true
}

// Works out operations on constants and drops those that change nothing: copies of loop bodies
// with known counters leave many of them
fn lp_fold(mut m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if (op < O_ADD() || op > O_TRUNC()) && op != O_ICMP() && op != O_SELECT() { return false }
    resolve_uses(m, v)
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    mut x = 0
    if op == O_SELECT() {
        if !lp_is_const(m, a) { return false }
        replace_with(m, v, if (m.ins.x[a] & 4294967295) != 0 { b } else { m.ins.c[v] })
        ins_unlink(m, v)
        return true
    }
    if lp_is_const(m, b) && !lp_is_const(m, a) {
        let none = m.ins.x[b] == 0 && (op == O_ADD() || op == O_SUB() || op == O_SHL() || op == O_SHR() || op == O_SAR() || op == O_OR() || op == O_XOR())
        if none || (m.ins.x[b] == 1 && op == O_MUL()) {
            replace_with(m, v, a)
            ins_unlink(m, v)
            return true
        }
        return op == O_ADD() && lp_fold_sum(m, v, a, b)
    }
    if !lp_is_const(m, a) { return false }
    x = m.ins.x[a]
    if op == O_ICMP() {
        if !lp_is_const(m, b) { return false }
        x = b2i(lp_holds(m.ins.k[v] & 255, x, m.ins.x[b]))
    } else if op == O_SEXT() || op == O_TRUNC() {
        x = lp_wrap(T_I32(), x)
    } else if op == O_ZEXT() {
        x = x & 4294967295
    } else if op == O_NEG() {
        x = 0 - x
    } else {
        if !lp_is_const(m, b) || !lp_can_fold(op) { return false }
        x = lp_folded(op, ty, x, m.ins.x[b])
    }
    m.ins.op[v] = O_CONST()
    m.ins.x[v] = lp_wrap(ty, x)
    m.ins.a[v] = 0 - 1
    m.ins.b[v] = 0 - 1
    m.ins.c[v] = 0 - 1
    m.ins.k[v] = 0
    return true
}

// Unreachable blocks, constant branches, phis with one value and blocks that only continue
// another one. Closed form is lost; order and table are valid afterwards.
fn lp_tidy(mut m: Ir, mut g: Cfg, f: int) -> bool {
    m.curfn = f
    mut any = false
    mut again = true
    while again {
        again = false
        cfg_build(g, m, f)
        if lp_cut_dead(m, g, f) { any = true }
        mut i = 0
        while i < g.order.n {
            let b = g.order.d[i]
            mut v = m.blk.first[b]
            while v >= 0 {
                let q = m.ins.nx[v]
                if lp_fold(m, v) { any = true }
                v = q
            }
            if lp_fold_branch(m, b) { again = true }
            i += 1
        }
        if !again {
            i = 0
            while i < g.order.n {
                if lp_plain_phis(m, g.order.d[i]) { any = true }
                i += 1
            }
            i = 0
            while i < g.order.n {
                let b = g.order.d[i]
                mut more = m.blk.first[b] >= 0
                while more {
                    more = false
                    if m.ins.op[m.blk.last[b]] == O_JMP() {
                        let s = m.ins.b[m.blk.last[b]]
                        if n_preds(g, s) == 1 && s != b {
                            lp_join(m, b, s)
                            more = true
                            again = true
                        }
                    }
                }
                i += 1
            }
        }
        if again { any = true }
    }
    lp_settle(m, f)
    lp_table(g, m)
    return any
}

// ---- new code ------------------------------------------------------------------------------------------------
// New instructions go in front of instruction v, usually the jump of a preheader
fn lp_at(mut g: Cfg, v: int) { g.w.at = v }
fn lp_at_end(mut g: Cfg, m: Ir, b: int) { g.w.at = m.blk.last[b] }

fn lp_is_const(m: Ir, v: int) -> bool { return v >= 0 && m.ins.op[v] == O_CONST() && m.ins.ty[v] <= T_I64() }
fn lp_const_is(m: Ir, v: int, x: int) -> bool { return lp_is_const(m, v) && m.ins.x[v] == x }
fn lp_wrap(ty: int, x: int) -> int { if ty == T_I32() { return (x << 32) >> 32 } ; return x }
fn lp_below(a: int, b: int) -> bool { return (a ^ (1 << 63)) < (b ^ (1 << 63)) }

// Links v in front of the cursor, or gives the equal instruction that stands a few steps before it
fn lp_put(mut m: Ir, g: Cfg, v: int) -> int {
    let at = g.w.at
    if (op_flags(m, v) & 62) == 0 && m.ins.op[v] != O_PHI() {
        mut p = m.ins.pv[at]
        mut left = 48
        while p >= 0 && left > 0 {
            if m.ins.op[p] == m.ins.op[v] && m.ins.x[p] == m.ins.x[v] && m.ins.a[p] == m.ins.a[v] && m.ins.b[p] == m.ins.b[v] {
                if m.ins.ty[p] == m.ins.ty[v] && m.ins.c[p] == m.ins.c[v] && m.ins.k[p] == m.ins.k[v] {
                    m.ins.op[v] = 0
                    return p
                }
            }
            p = m.ins.pv[p]
            left -= 1
        }
    }
    ins_link_before(m, v, at)
    return v
}

fn lp_int(mut m: Ir, g: Cfg, ty: int, x: int) -> int {
    return lp_put(m, g, ins_free(m, O_CONST(), ty, 0 - 1, 0 - 1, 0 - 1, lp_wrap(ty, x), 0))
}

fn lp_un(mut m: Ir, g: Cfg, op: int, ty: int, a: int) -> int {
    if lp_is_const(m, a) {
        let x = m.ins.x[a]
        if op == O_NEG() { return lp_int(m, g, ty, 0 - x) }
        if op == O_SEXT() { return lp_int(m, g, ty, lp_wrap(T_I32(), x)) }
        if op == O_ZEXT() { return lp_int(m, g, ty, x & 4294967295) }
        if op == O_TRUNC() { return lp_int(m, g, ty, x) }
    }
    return lp_put(m, g, ins_free(m, op, ty, a, 0 - 1, 0 - 1, 0, 0))
}

fn lp_can_fold(op: int) -> bool {
    return op == O_ADD() || op == O_SUB() || op == O_MUL() || op == O_AND() || op == O_SHL() || op == O_SHR() || op == O_SAR() || op == O_SMIN() || op == O_SMAX() || op == O_UMIN() || op == O_UMAX()
}

fn lp_folded(op: int, ty: int, x: int, y: int) -> int {
    let mask = if ty == T_I32() { 31 } else { 63 }
    if op == O_ADD() { return x + y }
    if op == O_SUB() { return x - y }
    if op == O_MUL() { return x * y }
    if op == O_AND() { return x & y }
    if op == O_SHL() { return x << (y & mask) }
    if op == O_SHR() {
        let s = y & mask
        if s == 0 { return x }
        let whole = if ty == T_I32() { x & 4294967295 } else { x }
        return ((whole >> 1) & ((0 - 1) ^ (1 << 63))) >> (s - 1)
    }
    if op == O_SAR() { return x >> (y & mask) }
    if op == O_SMIN() { return min2(x, y) }
    if op == O_SMAX() { return max2(x, y) }
    if op == O_UMIN() { if lp_below(x, y) { return x } ; return y }
    if lp_below(x, y) { return y }
    return x
}

// Two operands, with the simplest cases worked out at once
fn lp_bin(mut m: Ir, g: Cfg, op: int, ty: int, a: int, b: int) -> int {
    if lp_is_const(m, a) && lp_is_const(m, b) && lp_can_fold(op) {
        return lp_int(m, g, ty, lp_folded(op, ty, m.ins.x[a], m.ins.x[b]))
    }
    if lp_const_is(m, b, 0) && (op == O_ADD() || op == O_SUB() || op == O_SHL() || op == O_SHR() || op == O_SAR() || op == O_OR() || op == O_XOR()) { return a }
    if lp_const_is(m, a, 0) && (op == O_ADD() || op == O_OR() || op == O_XOR()) { return b }
    if lp_const_is(m, b, 1) && op == O_MUL() { return a }
    if lp_const_is(m, a, 1) && op == O_MUL() { return b }
    if op == O_MUL() && (lp_const_is(m, a, 0) || lp_const_is(m, b, 0)) { return lp_int(m, g, ty, 0) }
    if op == O_SUB() && a == b { return lp_int(m, g, ty, 0) }
    // Constants stand on the right, so that equal expressions look equal
    if lp_is_const(m, a) && (m.ops.flags[op] & OF_COMM()) != 0 { return lp_put(m, g, ins_free(m, op, ty, b, a, 0 - 1, 0, 0)) }
    // (x + 1) - 1 and the like
    if (op == O_ADD() || op == O_SUB()) && lp_is_const(m, b) {
        let y = if op == O_ADD() { m.ins.x[b] } else { 0 - m.ins.x[b] }
        if (m.ins.op[a] == O_ADD() || m.ins.op[a] == O_SUB()) && lp_is_const(m, m.ins.b[a]) {
            let z = if m.ins.op[a] == O_ADD() { m.ins.x[m.ins.b[a]] } else { 0 - m.ins.x[m.ins.b[a]] }
            let sum = lp_int(m, g, ty, y + z)
            let base = m.ins.a[a]
            if lp_const_is(m, sum, 0) { return base }
            return lp_put(m, g, ins_free(m, O_ADD(), ty, base, sum, 0 - 1, 0, 0))
        }
        if op == O_SUB() {
            let neg = lp_int(m, g, ty, y)
            return lp_put(m, g, ins_free(m, O_ADD(), ty, a, neg, 0 - 1, 0, 0))
        }
    }
    return lp_put(m, g, ins_free(m, op, ty, a, b, 0 - 1, 0, 0))
}

fn lp_add(mut m: Ir, g: Cfg, a: int, b: int) -> int { return lp_bin(m, g, O_ADD(), m.ins.ty[a], a, b) }
fn lp_sub(mut m: Ir, g: Cfg, a: int, b: int) -> int { return lp_bin(m, g, O_SUB(), m.ins.ty[a], a, b) }
fn lp_mul(mut m: Ir, g: Cfg, a: int, b: int) -> int { return lp_bin(m, g, O_MUL(), m.ins.ty[a], a, b) }
fn lp_addi(mut m: Ir, g: Cfg, a: int, x: int) -> int {
    let c = lp_int(m, g, m.ins.ty[a], x)
    return lp_add(m, g, a, c)
}
fn lp_muli(mut m: Ir, g: Cfg, a: int, x: int) -> int {
    let c = lp_int(m, g, m.ins.ty[a], x)
    return lp_mul(m, g, a, c)
}

fn lp_holds(cc: int, x: int, y: int) -> bool {
    if cc == C_EQ() { return x == y }
    if cc == C_NE() { return x != y }
    if cc == C_LT() { return x < y }
    if cc == C_LE() { return x <= y }
    if cc == C_GT() { return x > y }
    if cc == C_GE() { return x >= y }
    if cc == C_ULT() { return lp_below(x, y) }
    if cc == C_ULE() { return !lp_below(y, x) }
    if cc == C_UGT() { return lp_below(y, x) }
    return !lp_below(x, y)
}
// The condition with exchanged operands, and the opposite one
fn lp_swap(cc: int) -> int {
    if cc < C_LT() { return cc }
    if cc < C_ULT() { return if cc == C_LT() { C_GT() } else if cc == C_LE() { C_GE() } else if cc == C_GT() { C_LT() } else { C_LE() } }
    return if cc == C_ULT() { C_UGT() } else if cc == C_ULE() { C_UGE() } else if cc == C_UGT() { C_ULT() } else { C_ULE() }
}
fn lp_not(cc: int) -> int {
    if cc < C_LT() { return 1 - cc }
    if cc < C_ULT() { return 7 - cc }
    return 15 - cc
}

fn lp_cmp(mut m: Ir, g: Cfg, cc: int, a: int, b: int) -> int {
    let ty = m.ins.ty[a]
    if lp_is_const(m, a) && lp_is_const(m, b) { return lp_int(m, g, T_I32(), b2i(lp_holds(cc, m.ins.x[a], m.ins.x[b]))) }
    if a == b { return lp_int(m, g, T_I32(), b2i(lp_holds(cc, 0, 0))) }
    if lp_is_const(m, a) { return lp_put(m, g, ins_free(m, O_ICMP(), T_I32(), b, a, 0 - 1, 0, lp_swap(cc) + (ty << 8))) }
    return lp_put(m, g, ins_free(m, O_ICMP(), T_I32(), a, b, 0 - 1, 0, cc + (ty << 8)))
}

fn lp_select(mut m: Ir, g: Cfg, c: int, a: int, b: int) -> int {
    if a == b { return a }
    if lp_is_const(m, c) { if m.ins.x[c] != 0 { return a } ; return b }
    return lp_put(m, g, ins_free(m, O_SELECT(), m.ins.ty[a], c, a, b, 0, 0))
}

fn lp_both(mut m: Ir, g: Cfg, a: int, b: int) -> int {
    if a < 0 { return b }
    if b < 0 { return a }
    if lp_is_const(m, a) { if m.ins.x[a] != 0 { return b } ; return a }
    if lp_is_const(m, b) { if m.ins.x[b] != 0 { return a } ; return b }
    if a == b { return a }
    return lp_put(m, g, ins_free(m, O_AND(), T_I32(), a, b, 0 - 1, 0, 0))
}

// The end of block b becomes a branch; phis of the targets are the caller's business
fn lp_branch(mut m: Ir, b: int, c: int, yes: int, no: int) {
    if m.blk.last[b] >= 0 { if is_term(m, m.blk.last[b]) { ins_remove(m, m.blk.last[b]) } }
    m.cur = b
    ir_br(m, c, yes, no)
}
