// The order of the blocks in the finished function. A block that holds nothing but a
// jump disappears, every other one is put behind the block that goes there most often:
// so loops get their test at the bottom, and what never happens moves to the end.

// Does the frame come or go at the start of block b (before = its state on the way in)?
fn xframe_before(c: X64, b: int) -> int {
    if b == 0 { return 0 }
    if c.b.pn.d[b] == 1 {
        let p = c.b.pred.d[c.b.pat.d[b]]
        if c.b.sn.d[p] > 1 { return c.frame.has.d[p] }
    }
    return c.frame.has.d[b]
}

fn xframe_after(c: X64, b: int) -> int {
    if c.b.sn.d[b] == 1 { return c.frame.has.d[c.b.succ.d[c.b.sat.d[b]]] }
    return c.frame.has.d[b]
}

// The atom of web w in span s
fn xatom_in(c: X64, s: int, w: int) -> int {
    mut a = c.out.sfirst.d[s]
    while a != 0 {
        if c.ra.p.web.d[c.ra.t.piece.d[a - 1]] == w { return a - 1 }
        a = c.out.snext.d[a - 1]
    }
    return 0 - 1
}

// A constant whose value nobody finds in the register it was meant for
fn xkonst_unmade(mut c: X64, i: int, s: int) -> bool {
    let w = xweb_of(c, c.p.d[i])
    if c.ra.w.konst.d[w] == 0 { return false }
    return xat_place(c, xatom_in(c, s, w)) < 0
}

// Nothing but moves at the start and the end?
fn xlay_is_bare(mut c: X64, b: int) -> bool {
    if b == 0 || c.b.sn.d[b] != 1 || c.b.succ.d[c.b.sat.d[b]] == b { return false }
    if xframe_before(c, b) != c.frame.has.d[b] || xframe_after(c, b) != c.frame.has.d[b] { return false }
    let from = c.b.sp.d[b]
    let end = from + c.b.spn.d[b]
    mut s = from
    while s < end {
        if s > from && c.bo.start.d[s] != 0 { return false }
        mut i = c.sp.at.d[s]
        let last = i + c.sp.n.d[s]
        while i < last {
            let kind = xi_kind(c.p.f[i])
            if kind >= XK_INT() && kind <= XK_ARG() {
                if !xkonst_unmade(c, i, s) { return false }
            } else if kind != XK_JMP() { return false }
            i += 1
        }
        s += 1
    }
    return true
}

fn xlay_is_empty(mut c: X64, b: int) -> bool { return c.bo.ends.d[b] == 0 && c.bo.start.d[c.b.sp.d[b]] == 0 && xlay_is_bare(c, b) }

// ---- moves in front of a branch ------------------------------------------------------------
// A block with nothing but moves on a way that is taken often costs a jump. If nobody on the
// other way needs the registers that change, the moves stand in front of the branch instead
fn xlay_early(mut c: X64) {
    ints_fill(c.bo.early, c.b.n, 0)
    mut e = c.b.nrir
    while e < c.b.n {
        let at = c.b.sp.d[e]
        let ends = c.bo.ends.d[e]
        let start = c.bo.start.d[at]
        if (ends != 0) != (start != 0) {
            let p = c.b.pred.d[c.b.pat.d[e]]
            if xlay_can_early(c, e, p, bor(ends, start)) {
                c.bo.early.d[p] = bor(ends, start)
                c.bo.ends.d[e] = 0
                c.bo.start.d[at] = 0
            }
        }
        e += 1
    }
}

fn xlay_can_early(mut c: X64, e: int, p: int, first: int) -> bool {
    if c.b.sn.d[p] != 2 || c.chain.d[p] != 0 || c.bo.early.d[p] != 0 || c.b.freq.d[e] * 2 < c.b.freq.d[p] || !xlay_is_bare(c, e) { return false }
    let s = c.b.sp.d[p] + c.b.spn.d[p] - 1
    let i = c.sp.at.d[s] + c.sp.n.d[s] - 1
    if xi_kind(c.p.f[i]) != XK_BR() { return false }
    let a = c.b.succ.d[c.b.sat.d[p]]
    let other = c.b.sp.d[if a == e { c.b.succ.d[c.b.sat.d[p] + 1] } else { a }]
    mut r = first
    while r != 0 {
        let dst = c.bo.dst.d[r - 1]
        if dst < 0 || dst >= PLACE() || (c.ra.occ[dst * c.ra.ns + other] & 1) != 0 { return false }
        mut q = c.bo.start.d[other]
        while q != 0 {
            if c.bo.src.d[q - 1] == dst { return false }
            q = c.bo.next.d[q - 1]
        }
        r = c.bo.next.d[r - 1]
    }
    return true
}

fn xlay_threads(mut c: X64) {
    ints_fill(c.lay.to, c.b.n, 0)
    ints_fill(c.lay.gone, c.b.n, 0)
    mut b = 0
    while b < c.b.n {
        if xlay_is_empty(c, b) { c.lay.gone.d[b] = 1 }
        b += 1
    }
    b = 0
    while b < c.b.n {
        mut t = b
        mut n = 0
        while c.lay.gone.d[t] == 1 && n <= c.b.n {
            t = c.b.succ.d[c.b.sat.d[t]]
            n += 1
        }
        if n > c.b.n {
            // Empty blocks that lead to each other for ever: one of them has to stay
            c.lay.gone.d[b] = 0
            t = b
        }
        c.lay.to.d[b] = t
        b += 1
    }
}

// Pairs of blocks by what it is worth to have them next to each other, best first
fn xlay_edges(mut c: X64) {
    c.lay.u.n = 0
    c.lay.v.n = 0
    c.lay.key.n = 0
    ints_fill(c.work, 513, 0)
    mut b = 0
    while b < c.b.n {
        let n = c.b.sn.d[b]
        mut j = 0
        while j < n && c.lay.gone.d[b] == 0 {
            let s = c.b.succ.d[c.b.sat.d[b] + j]
            let v = c.lay.to.d[s]
            if v != b && v != 0 && c.b.cold.d[v] == c.b.cold.d[b] {
                // A jump that is not needed saves more than a branch that is not taken
                let f = edge_freq(c.b, b, s) * (if n == 1 { 16 } else { 8 })
                let z = clz64(f)
                let key = z * 8 + 7 - (lsr64(f, 60 - z) & 7)
                ints_push(c.lay.u, b)
                ints_push(c.lay.v, v)
                ints_push(c.lay.key, key)
                c.work.d[key + 1] += 1
            }
            j += 1
        }
        b += 1
    }
    mut i = 1
    while i < 513 {
        c.work.d[i] += c.work.d[i - 1]
        i += 1
    }
    ints_fill(c.lay.by, c.lay.key.n, 0)
    i = 0
    while i < c.lay.key.n {
        let k = c.lay.key.d[i]
        c.lay.by.d[c.work.d[k]] = i
        c.work.d[k] += 1
        i += 1
    }
}

fn xlay_chains(mut c: X64) {
    ints_fill(c.lay.next, c.b.n, 0 - 1)
    ints_fill(c.lay.prev, c.b.n, 0 - 1)
    ints_fill(c.lay.head, c.b.n, 0)
    mut i = 0
    while i < c.b.n {
        c.lay.head.d[i] = i
        i += 1
    }
    i = 0
    while i < c.lay.by.n {
        let e = c.lay.by.d[i]
        let u = c.lay.u.d[e]
        let v = c.lay.v.d[e]
        // u has to be the last block of its chain, v the first one of another
        if c.lay.next.d[u] < 0 && c.lay.prev.d[v] < 0 && c.lay.head.d[u] != v {
            let first = c.lay.head.d[u]
            let last = c.lay.head.d[v]
            c.lay.next.d[u] = v
            c.lay.prev.d[v] = u
            c.lay.head.d[first] = last
            c.lay.head.d[last] = first
        }
        i += 1
    }
}

fn xlay_place(mut c: X64, block: int) {
    mut b = block
    while c.lay.prev.d[b] >= 0 { b = c.lay.prev.d[b] }
    while b >= 0 {
        ints_push(c.lay.order, b)
        c.lay.gone.d[b] = 1
        b = c.lay.next.d[b]
    }
}

// A block of at most three instructions that ends the function: repeating it costs less than a jump
fn xlay_is_short(c: X64, b: int) -> bool {
    if c.b.spn.d[b] != 1 || c.frame.has.d[b] == 1 || xframe_before(c, b) == 1 || c.b.pn.d[b] < 2 { return false }
    let s = c.b.sp.d[b]
    let n = c.sp.n.d[s]
    if n > 3 { return false }
    let i = c.sp.at.d[s]
    return xi_kind(c.p.f[i + n - 1]) == XK_RET() && c.p.y[i + n - 1] <= 2 && xi_kind(c.p.f[i]) != XK_CALL()
}

fn xlay_blocks(mut c: X64) {
    xlay_early(c)
    xlay_threads(c)
    xlay_edges(c)
    xlay_chains(c)
    c.lay.order.n = 0
    xlay_place(c, 0)
    mut cold = 0
    while cold < 2 {
        mut b = 0
        while b < c.b.n {
            if c.lay.gone.d[b] == 0 && (c.b.cold.d[b] != 0) == (cold == 1) { xlay_place(c, b) }
            b += 1
        }
        cold += 1
    }
}
