// Ways that bring the same values. An edge from a branch to a block with phis needs a block of
// its own for the moves. Several edges with the same values, as early returns of the same
// number have them, share one: less code, and fewer blocks for everything that follows.

struct Ways {
    from: Ints, side: Ints,             // the edges in question: block and number of the successor
    group: Ints,                        // by edge: number of its group
    first: Ints, count: Ints,           // by group: its first edge, edges
    at: int                             // pair of the phi that was looked at last
}

fn a64_ways_new() -> Ways {
    return Ways { from: ints_new(16), side: ints_new(16), group: ints_new(16), first: ints_new(16), count: ints_new(16), at: 0 }
}

// What phi v gets from block b. All phis of a block name its predecessors in the same order as a rule
fn way_value(mut w: Ways, m: Ir, v: int, b: int) -> int {
    let row = m.ins.a[v]
    if w.at >= m.ins.b[v] { w.at = 0 }
    if m.pool.d[row + 2 * w.at] != b {
        w.at = 0
        while m.pool.d[row + 2 * w.at] != b { w.at += 1 }
    }
    return m.pool.d[row + 2 * w.at + 1]
}

fn same_value(m: Ir, x: int, y: int) -> bool {
    if x == y { return true }
    return m.ins.op[x] == O_CONST() && m.ins.op[y] == O_CONST() && m.ins.x[x] == m.ins.x[y] && m.ins.ty[x] == m.ins.ty[y]
}

// Do edges i and j bring the same to the phis from v on?
fn way_same(mut w: Ways, m: Ir, v: int, i: int, j: int) -> bool {
    mut p = v
    while m.ins.op[p] == O_PHI() {
        let x = way_value(w, m, p, w.from.d[i])
        let y = way_value(w, m, p, w.from.d[j])
        if !same_value(m, x, y) { return false }
        p = m.ins.nx[p]
    }
    return true
}

// Block t takes the edges of group k to block s
fn way_join(mut w: Ways, mut m: Ir, s: int, k: int) {
    let one = w.from.d[w.first.d[k]]
    let t = blk_new(m)
    let j = ins_free(m, O_JMP(), T_NONE(), 0 - 1, s, 0 - 1, 0, 0)
    m.ins.pos[j] = m.ins.pos[m.blk.last[one]]
    ins_link_last(m, j, t)
    mut v = m.blk.first[s]
    while m.ins.op[v] == O_PHI() {
        let row = m.ins.a[v]
        let value = way_value(w, m, v, one)
        mut n = 0
        mut i = 0
        while i < m.ins.b[v] {
            if !way_has(w, k, m.pool.d[row + 2 * i]) {
                m.pool.d[row + 2 * n] = m.pool.d[row + 2 * i]
                m.pool.d[row + 2 * n + 1] = m.pool.d[row + 2 * i + 1]
                n += 1
            }
            i += 1
        }
        m.pool.d[row + 2 * n] = t
        m.pool.d[row + 2 * n + 1] = value
        m.ins.b[v] = n + 1
        v = m.ins.nx[v]
    }
    mut last = one
    mut i = 0
    while i < w.from.n {
        if w.group.d[i] == k {
            last = w.from.d[i]
            set_succ(m, last, w.side.d[i], t)
        }
        i += 1
    }
    blk_place_after(m, t, last)
}

fn way_has(w: Ways, k: int, b: int) -> bool {
    mut i = 0
    while i < w.from.n {
        if w.group.d[i] == k && w.from.d[i] == b { return true }
        i += 1
    }
    return false
}

// Joins edges to block s; true when there were any
fn way_block(mut w: Ways, mut m: Ir, g: Cfg, s: int) -> bool {
    let n = n_preds(g, s)
    if n < 2 || m.ins.op[m.blk.first[s]] != O_PHI() { return false }
    w.from.n = 0
    w.side.n = 0
    w.group.n = 0
    w.first.n = 0
    w.count.n = 0
    mut j = 0
    while j < n && w.from.n < 64 {
        let b = pred_at(g, s, j)
        let t = m.blk.last[b]
        if m.ins.op[t] == O_BR() && m.ins.b[t] != m.ins.c[t] {
            let i = ints_push(w.from, b)
            ints_push(w.side, b2i(m.ins.c[t] == s))
            mut k = 0
            while k < w.first.n {
                if way_same(w, m, m.blk.first[s], w.first.d[k], i) { break }
                k += 1
            }
            if k == w.first.n {
                ints_push(w.first, i)
                ints_push(w.count, 0)
            }
            ints_push(w.group, k)
            w.count.d[k] += 1
        }
        j += 1
    }
    mut any = false
    mut k = 0
    while k < w.first.n {
        // When all ways bring the same, the phis are only names
        if w.count.d[k] > 1 && w.count.d[k] < n {
            way_join(w, m, s, k)
            any = true
        }
        k += 1
    }
    return any
}

// The function whose graph is in g; true when the graph has changed
fn ways_join(mut w: Ways, mut m: Ir, g: Cfg, f: int) -> bool {
    let n = g.order.n
    m.curfn = f
    mut any = false
    mut i = 0
    while i < n {
        if way_block(w, m, g, g.order.d[i]) { any = true }
        i += 1
    }
    return any
}
