// Register allocation. Webs wait in a queue, the longest first, and take a register
// that is free wherever they live. If there is none, one that costs more throws out
// lighter ones. What still has no register is split: a minimal cut finds the part of
// its life where some register is worth more than the loads and stores around it.
// The rest lives in memory and comes into a register for single instructions only.
//
// Costs are counted in quarters of an instruction times the frequency of its block.

// Saving and restoring a register the caller wants back for piece p; they go in pairs.
// Where the frame has to be anyway it costs only as often as this part of the function runs
fn xra_price(c: X64, p: int, r: int) -> int {
    let inside = c.ra.p.inside.d[p] == 1
    let have = if inside { c.ra.used } else { c.ra.wide }
    if !xis_kept(r) || (have >> r & 1) == 1 { return 0 }
    return 8 * (if inside { c.ra.enter } else { ONE_RUN() })
}

fn xis_kept(r: int) -> bool { return r == RBX() || r == RBP() || (r >= 12 && r <= 15) }

// Registers by kind of value, best first; rbp is the last one, and only where no frame record needs it
fn xra_orders(mut c: X64) {
    c.ra.order.n = 0
    c.ra.count.n = 0
    ints_push(c.ra.order, RAX())
    ints_push(c.ra.order, RCX())
    // rdx rsi rdi r8..r11, then the kept ones rbx r14 r15 r12 r13 rbp
    mut left = 0x5DCFE3BA98762
    while left != 0 {
        ints_push(c.ra.order, left & 15)
        left = left >> 4
    }
    mut record = c.sel.calls > 0
    mut i = 0
    while i < c.z.align.n {
        if c.z.align.d[i] > 16 { record = true }
        i += 1
    }
    ints_push(c.ra.count, if record { 14 } else { 15 })
    mut kind = 1
    while kind < 3 {
        ints_fill_up(c.ra.order, kind * 64)
        i = 0
        while i < 16 {
            ints_push(c.ra.order, 32 + i)
            i += 1
        }
        ints_push(c.ra.count, 16)
        kind += 1
    }
    ints_fill_up(c.ra.order, 192)
}

fn xspan_freq(c: X64, s: int) -> int { return c.b.freq.d[c.sp.block.d[s]] }

// ---- queue ---------------------------------------------------------------------------------
fn xheap_push(mut c: X64, p: int, key: int) {
    ints_push(c.ra.heap, p)
    mut i = ints_push(c.ra.key, key)
    while i > 0 {
        let up = (i - 1) / 2
        if c.ra.key.d[up] >= key { break }
        c.ra.key.d[i] = c.ra.key.d[up]
        c.ra.heap.d[i] = c.ra.heap.d[up]
        i = up
    }
    c.ra.key.d[i] = key
    c.ra.heap.d[i] = p
}

fn xheap_pop(mut c: X64) -> int {
    let top = c.ra.heap.d[0]
    let p = ints_pop(c.ra.heap)
    let key = ints_pop(c.ra.key)
    let n = c.ra.heap.n
    if n == 0 { return top }
    mut i = 0
    while true {
        mut j = 2 * i + 1
        if j >= n { break }
        if j + 1 < n {
            if c.ra.key.d[j + 1] > c.ra.key.d[j] { j += 1 }
        }
        if c.ra.key.d[j] <= key { break }
        c.ra.key.d[i] = c.ra.key.d[j]
        c.ra.heap.d[i] = c.ra.heap.d[j]
        i = j
    }
    c.ra.key.d[i] = key
    c.ra.heap.d[i] = p
    return top
}

// ---- pieces -----------------------------------------------------------------------------------
fn xpiece_new(mut c: X64, w: int, stage: int) -> int {
    ints_push(c.ra.p.first, 0)
    ints_push(c.ra.p.n, 0)
    ints_push(c.ra.p.reg, 0 - 1)
    ints_push(c.ra.p.weight, 0)
    ints_push(c.ra.p.size, 0)
    ints_push(c.ra.p.stage, stage)
    ints_push(c.ra.p.inside, 0)
    c.ra.w.pieces.d[w] += 1
    return ints_push(c.ra.p.web, w)
}

fn xpiece_add(mut c: X64, p: int, a: int) {
    c.ra.t.piece.d[a] = p
    c.ra.t.pnext.d[a] = c.ra.p.first.d[p]
    c.ra.p.first.d[p] = a + 1
    c.ra.p.n.d[p] += 1
}

fn xpiece_weigh(mut c: X64, p: int) {
    mut a = c.ra.p.first.d[p]
    mut cost = 0
    mut size = 0
    c.ra.p.inside.d[p] = 1
    while a != 0 {
        let s = c.ra.t.span.d[a - 1]
        if c.ra.inside.d[c.sp.block.d[s]] == 0 { c.ra.p.inside.d[p] = 0 }
        cost += xspan_freq(c, s) * pop64(c.ra.t.refs.d[a - 1])
        let live = c.ra.t.live.d[a - 1]
        size += if live == 0 - 1 { c.sp.n.d[s] * 4 } else { pop64(live) }
        a = c.ra.t.pnext.d[a - 1]
    }
    c.ra.p.size.d[p] = size
    if c.ra.w.konst.d[c.ra.p.web.d[p]] != 0 { cost = cost / 2 }
    c.ra.p.weight.d[p] = if c.ra.p.stage.d[p] == ST_TINY() { CUT_NEVER() } else { cost / (size / 4 + 4) }
}

fn xpiece_queue(mut c: X64, p: int) {
    let stage = c.ra.p.stage.d[p]
    mut key = min2(c.ra.p.size.d[p], (1 << 39) - 1)
    if stage == ST_TINY() { key += 3 << 40 }
    else if stage == ST_STAY() || (stage == ST_WHOLE() && c.ra.p.n.d[p] == 1) {
        let a = c.ra.p.first.d[p] - 1
        key = (2 << 40) - c.ra.t.span.d[a] * 64 - ctz64(c.ra.t.live.d[a])
    }
    else if stage == ST_WHOLE() { key += 2 << 40 }
    xheap_push(c, p, key)
}

fn xra_fits(c: X64, p: int, r: int) -> bool {
    let row = r * c.ra.ns
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        let s = c.ra.t.span.d[a - 1]
        if (c.ra.occ[row + s] & c.ra.t.live.d[a - 1]) != 0 { return false }
        a = c.ra.t.pnext.d[a - 1]
    }
    return true
}

fn xra_take(mut c: X64, p: int, r: int) {
    let row = r * c.ra.ns
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        let at = row + c.ra.t.span.d[a - 1]
        c.ra.occ[at] = c.ra.occ[at] ^ c.ra.t.live.d[a - 1]
        c.ra.t.cnext.d[a - 1] = c.ra.cell[at]
        c.ra.cell[at] = a
        a = c.ra.t.pnext.d[a - 1]
    }
    c.ra.p.reg.d[p] = r
    c.ra.used = bor(c.ra.used, 1 << r)
    if c.ra.p.inside.d[p] == 0 { c.ra.wide = bor(c.ra.wide, 1 << r) }
    c.ra.w.main.d[c.ra.p.web.d[p]] = r
}

fn xra_drop(mut c: X64, p: int) {
    let row = c.ra.p.reg.d[p] * c.ra.ns
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        let at = row + c.ra.t.span.d[a - 1]
        c.ra.occ[at] = c.ra.occ[at] ^ c.ra.t.live.d[a - 1]
        if c.ra.cell[at] == a { c.ra.cell[at] = c.ra.t.cnext.d[a - 1] } else {
            mut b = c.ra.cell[at]
            while c.ra.t.cnext.d[b - 1] != a { b = c.ra.t.cnext.d[b - 1] }
            c.ra.t.cnext.d[b - 1] = c.ra.t.cnext.d[a - 1]
        }
        a = c.ra.t.pnext.d[a - 1]
    }
    c.ra.p.reg.d[p] = 0 - 1
}

// ---- a register that is free ------------------------------------------------------------------------
// The registers that would save a move, with what they are worth
fn xra_wishes(mut c: X64, w: int) {
    c.ra.wish.n = 0
    mut h = c.ra.w.hint.d[w]
    while h != 0 {
        mut r = c.ra.h.to.d[h - 1]
        if r >= VIRT() { r = c.ra.w.main.d[xweb_of(c, r)] }
        if r >= 0 {
            if c.ra.score.d[r] == 0 { ints_push(c.ra.wish, r) }
            c.ra.score.d[r] += c.ra.h.freq.d[h - 1]
        }
        h = c.ra.h.next.d[h - 1]
    }
}

// The best register whose use costs nothing more; -1 if there is none, -2 - r if only r is free, at a price
fn xra_look(mut c: X64, p: int) -> int {
    let w = c.ra.p.web.d[p]
    let kind = c.t.kind.d[w]
    xra_wishes(c, w)
    mut best = 0 - 1
    mut most = 0
    mut i = 0
    while i < c.ra.wish.n {
        let r = c.ra.wish.d[i]
        let v = c.ra.score.d[r] * 4 - xra_price(c, p, r)
        c.ra.score.d[r] = 0
        let right = if kind == 0 { r < 16 && r != RSP() && (r != RBP() || c.ra.count.d[0] == 15) } else { r >= 32 }
        if right && v > most {
            if xra_fits(c, p, r) {
                best = r
                most = v
            }
        }
        i += 1
    }
    if best >= 0 { return best }
    let tiny = c.ra.p.stage.d[p] == ST_TINY()
    i = kind * 64
    let end = i + c.ra.count.d[kind]
    while i < end {
        let r = c.ra.order.d[i]
        let price = xra_price(c, p, r)
        if best == 0 - 1 || price == 0 {
            if xra_fits(c, p, r) {
                if tiny || price == 0 { return r }
                best = 0 - 2 - r
            }
        }
        i += 1
    }
    return best
}

// ---- throwing out lighter ones ------------------------------------------------------------------------
// The heaviest piece that is in the way in register r; -1 if it cannot be cleared or is not lighter than `limit`
fn xra_in_way(c: X64, p: int, r: int, limit: int) -> int {
    let row = r * c.ra.ns
    mut most = 0
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        let s = c.ra.t.span.d[a - 1]
        let live = c.ra.t.live.d[a - 1]
        if (c.ra.occ[row + s] & live) != 0 {
            if (c.ra.fix[row + s] & live) != 0 { return 0 - 1 }
            mut b = c.ra.cell[row + s]
            while b != 0 {
                if (c.ra.t.live.d[b - 1] & live) != 0 {
                    let v = c.ra.p.weight.d[c.ra.t.piece.d[b - 1]]
                    if v >= limit { return 0 - 1 }
                    most = max2(most, v)
                }
                b = c.ra.t.cnext.d[b - 1]
            }
        }
        a = c.ra.t.pnext.d[a - 1]
    }
    return most
}

fn xra_clear(mut c: X64, p: int, r: int) {
    let row = r * c.ra.ns
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        let at = row + c.ra.t.span.d[a - 1]
        while (c.ra.occ[at] & c.ra.t.live.d[a - 1]) != 0 {
            mut b = c.ra.cell[at]
            while (c.ra.t.live.d[b - 1] & c.ra.t.live.d[a - 1]) == 0 { b = c.ra.t.cnext.d[b - 1] }
            let q = c.ra.t.piece.d[b - 1]
            xra_drop(c, q)
            xpiece_queue(c, q)
        }
        a = c.ra.t.pnext.d[a - 1]
    }
}

fn xra_evict(mut c: X64, p: int) -> bool {
    let kind = c.t.kind.d[c.ra.p.web.d[p]]
    if c.ra.steps == 0 && c.ra.p.stage.d[p] != ST_TINY() { return false }
    mut limit = c.ra.p.weight.d[p]
    mut best = 0 - 1
    mut i = kind * 64
    let end = i + c.ra.count.d[kind]
    while i < end {
        let r = c.ra.order.d[i]
        let v = xra_in_way(c, p, r, limit)
        if v >= 0 {
            best = r
            limit = v
        }
        i += 1
    }
    if best < 0 { return false }
    if c.ra.steps > 0 { c.ra.steps -= 1 }
    xra_clear(c, p, best)
    xra_take(c, p, best)
    return true
}

// ---- splitting ----------------------------------------------------------------------------------------------
// Making a constant again
fn xkonst_price(c: X64, w: int) -> int {
    let row = c.ra.w.konst.d[w] - 1
    let kind = c.k.kind.d[row]
    return if kind == KC_ARG() || (kind == KC_FLT() && c.k.val.d[row] != 0) { 4 } else { 3 }
}

// Adds what connects atom i (node n) with atom j of the same web: i comes first when `down`
fn xra_link(mut c: X64, n: int, j: int, freq: int, down: bool) {
    let w = c.ra.p.web.d[c.ra.t.piece.d[j]]
    let again = c.ra.w.konst.d[w] != 0
    let load = freq * (if again { xkonst_price(c, w) } else { 4 })
    let store = if again || (c.ra.w.defs.d[w] == 1) { 0 } else { freq * 4 }
    let m = c.ra.num.d[j] - 1
    if m >= 0 {
        // Edges inside are found from both ends; the first one counts
        if down { cut_edge(c.ra.g, n, m, store, load) }
        return
    }
    ints_push(c.ra.out, n)
    ints_push(c.ra.out, c.ra.p.reg.d[c.ra.t.piece.d[j]])
    ints_push(c.ra.out, if down { store } else { load })
    ints_push(c.ra.out, if down { load } else { store })
    ints_push(c.ra.out, freq)
}

fn xra_links(mut c: X64, w: int, n: int) {
    let i = c.ra.node.d[n]
    let s = c.ra.t.span.d[i]
    let b = c.sp.block.d[s]
    let live = c.ra.t.live.d[i]
    let from = c.b.sp.d[b]
    let end = from + c.b.spn.d[b]
    if (live & 1) != 0 {
        if s > from { xra_link(c, n, c.lv.mark.d[s - 1] - 1, c.b.freq.d[b], false) } else {
            let phi = c.ra.t.phi.d[i] - 1
            mut j = 0
            while j < c.b.pn.d[b] {
                let p = c.b.pred.d[c.b.pat.d[b] + j]
                let f = edge_freq(c.b, p, b)
                if phi < 0 { xra_link(c, n, c.lv.mark.d[c.b.sp.d[p] + c.b.spn.d[p] - 1] - 1, f, false) }
                else { xra_link_arg(c, w, n, c.h.at.d[phi] + j, f) }
                j += 1
            }
        }
    }
    if live < 0 {
        if s + 1 < end { xra_link(c, n, c.lv.mark.d[s + 1] - 1, c.b.freq.d[b], true) } else {
            mut j = 0
            while j < c.b.sn.d[b] {
                let t = c.b.succ.d[c.b.sat.d[b] + j]
                let k = c.lv.mark.d[c.b.sp.d[t]] - 1
                if k >= 0 {
                    if (c.ra.t.live.d[k] & 1) != 0 {
                        let phi = c.ra.t.phi.d[k] - 1
                        mut same = phi < 0
                        if !same { same = c.lv.argat.d[c.h.at.d[phi] + pred_index(c.b, t, b)] == i }
                        if same { xra_link(c, n, k, edge_freq(c.b, b, t), true) }
                    }
                }
                j += 1
            }
        }
    }
}

// The argument of a phi that is in the same web
fn xra_link_arg(mut c: X64, w: int, n: int, row: int, freq: int) {
    let j = c.lv.argat.d[row]
    if j < 0 { return }
    if c.ra.p.web.d[c.ra.t.piece.d[j]] == w { xra_link(c, n, j, freq, false) }
}

// What the references of atom i cost when it is in memory
fn xra_refs_cost(c: X64, i: int, w: int) -> int {
    let refs = c.ra.t.refs.d[i]
    let f = xspan_freq(c, c.ra.t.span.d[i])
    let again = c.ra.w.konst.d[w] != 0
    let reads = refs & (SPAN_READS() ^ SPAN_GAPS())
    let gaps = refs & bor(SPAN_GAPS(), SPAN_EDGE())
    let writes = refs & SPAN_WRITES()
    let load = if again { xkonst_price(c, w) } else { 4 }
    mut cost = 0
    if reads != 0 && (writes == 0 || ctz64(reads) < ctz64(writes)) { cost += load }
    else if gaps != 0 { cost += max2(load - 2, 1) * pop64(gaps) }
    if !again && c.ra.w.defs.d[w] > 1 { cost += 4 * (pop64(writes) + b2i(c.ra.t.phi.d[i] != 0)) }
    return cost * f
}

fn xra_graph(mut c: X64, p: int) {
    let w = c.ra.p.web.d[p]
    xweb_hold(c, w)
    ints_fill_up(c.ra.num, c.ra.t.span.n)
    c.ra.node.n = 0
    c.ra.zero.n = 0
    c.ra.one.n = 0
    c.ra.out.n = 0
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        c.ra.num.d[a - 1] = ints_push(c.ra.node, a - 1) + 1
        ints_push(c.ra.zero, xra_refs_cost(c, a - 1, w))
        // A constant that lives in memory only is not made at the place of its definition
        let made = c.ra.w.konst.d[w] != 0 && (c.ra.t.refs.d[a - 1] & SPAN_WRITES()) != 0
        ints_push(c.ra.one, if made { xkonst_price(c, w) * xspan_freq(c, c.ra.t.span.d[a - 1]) } else { 0 })
        a = c.ra.t.pnext.d[a - 1]
    }
    cut_begin(c.ra.g, c.ra.node.n)
    mut i = 0
    while i < c.ra.node.n {
        xra_links(c, w, i)
        i += 1
    }
    cut_plan(c.ra.g)
}

fn xra_node_fits(c: X64, i: int, r: int) -> bool {
    let a = c.ra.node.d[i]
    let s = c.ra.t.span.d[a]
    let live = c.ra.t.live.d[a]
    if (c.ra.occ[r * c.ra.ns + s] & live) != 0 { return false }
    return true
}

// Costs of the graph for register r; returns what could be saved at best
fn xra_costs(mut c: X64, r: int) -> int {
    let n = c.ra.node.n
    mut i = 0
    while i < n {
        c.ra.g.zero.d[i] = c.ra.zero.d[i]
        c.ra.g.one.d[i] = if xra_node_fits(c, i, r) { c.ra.one.d[i] } else { CUT_NEVER() }
        i += 1
    }
    i = 0
    while i < c.ra.out.n {
        let u = c.ra.out.d[i]
        let q = c.ra.out.d[i + 1]
        if q >= 0 { c.ra.g.zero.d[u] += c.ra.out.d[i + 3] }
        if c.ra.g.one.d[u] < CUT_NEVER() && q != r { c.ra.g.one.d[u] += if q >= 0 { c.ra.out.d[i + 4] } else { c.ra.out.d[i + 2] } }
        i += 5
    }
    mut most = 0
    i = 0
    while i < n {
        if c.ra.g.one.d[i] < CUT_NEVER() { most += max2(c.ra.g.zero.d[i] - c.ra.g.one.d[i], 0) }
        i += 1
    }
    return most
}

// Finds the register and the part of piece p that save most; c.ra.label tells the part. -1 = nothing is worth it
fn xra_best_part(mut c: X64, p: int) -> int {
    let w = c.ra.p.web.d[p]
    let kind = c.t.kind.d[w]
    xra_graph(c, p)
    let n = c.ra.node.n
    // A value with one definition is stored right there if it is ever needed in memory
    let once = if c.ra.w.konst.d[w] == 0 && c.ra.w.defs.d[w] == 1 && c.ra.w.slot.d[w] == 0 { 4 * xweb_def_freq(c, w) } else { 0 }
    mut best = 0 - 1
    mut gain = 0
    mut k = kind * 64
    let end = k + c.ra.count.d[kind]
    while k < end {
        let r = c.ra.order.d[k]
        let price = xra_price(c, p, r)
        let most = xra_costs(c, r)
        if most + once - price > gain {
            mut all = 0
            mut i = 0
            while i < n {
                all += c.ra.g.zero.d[i]
                i += 1
            }
            cut_solve(c.ra.g)
            mut ones = 0
            i = 0
            while i < n {
                ones += cut_label(c.ra.g, i)
                i += 1
            }
            let saved = all - c.ra.g.cost + (if ones == n { once } else { 0 }) - price
            if ones > 0 && saved > gain {
                gain = saved
                best = r
                ints_fill(c.ra.label, n, 0)
                i = 0
                while i < n {
                    c.ra.label.d[i] = cut_label(c.ra.g, i)
                    i += 1
                }
                c.ra.whole = b2i(ones == n)
            }
        }
        k += 1
    }
    mut i = 0
    while i < n {
        c.ra.num.d[c.ra.node.d[i]] = 0
        i += 1
    }
    return best
}

fn xweb_def_freq(c: X64, w: int) -> int {
    mut a = c.ra.w.first.d[w]
    while a != 0 {
        if (c.ra.t.refs.d[a - 1] & SPAN_WRITES()) != 0 { return xspan_freq(c, c.ra.t.span.d[a - 1]) }
        a = c.ra.t.wnext.d[a - 1]
    }
    return ONE_RUN()
}

// The first node of the group that i belongs to
fn xra_group(mut c: X64, i: int) -> int {
    mut u = i
    while c.ra.group.d[u] != u {
        c.ra.group.d[u] = c.ra.group.d[c.ra.group.d[u]]
        u = c.ra.group.d[u]
    }
    return u
}

// Connected nodes with the same label are one group
fn xra_groups(mut c: X64) {
    c.ra.group.n = 0
    mut i = 0
    while i < c.ra.node.n {
        ints_push(c.ra.group, i)
        i += 1
    }
    i = 0
    while i < c.ra.g.arcs {
        let u = c.ra.g.to.d[i]
        let v = c.ra.g.to.d[i + 1]
        if c.ra.label.d[u] == c.ra.label.d[v] {
            let a = xra_group(c, u)
            let b = xra_group(c, v)
            c.ra.group.d[max2(a, b)] = min2(a, b)
        }
        i += 2
    }
}

// Makes a piece of every connected group of nodes with the same label. Those with 1 get register r,
// the others wait for another one; without a register all of them do
fn xra_part(mut c: X64, p: int, r: int) {
    let w = c.ra.p.web.d[p]
    let stage = if r >= 0 { ST_PART() } else { ST_WHOLE() }
    xra_groups(c)
    let first = c.ra.p.web.n
    c.work.n = 0
    mut i = 0
    while i < c.ra.node.n {
        let g = xra_group(c, i)
        // The number of the new piece takes the place of the group's first node
        if g == i { ints_push(c.work, xpiece_new(c, w, stage)) } else { ints_push(c.work, c.work.d[g]) }
        xpiece_add(c, c.work.d[i], c.ra.node.d[i])
        i += 1
    }
    i = 0
    mut q = first
    let end = c.ra.p.web.n
    while q < end {
        while c.work.d[i] != q { i += 1 }
        xpiece_weigh(c, q)
        if c.ra.label.d[i] == 1 && r >= 0 { xra_take(c, q, r) }
        else if r < 0 && c.ra.w.konst.d[w] != 0 && !xra_reads(c, q) { xra_to_memory(c, q) }
        else { xpiece_queue(c, q) }
        q += 1
    }
    c.ra.p.n.d[p] = 0
    c.ra.p.first.d[p] = 0
    c.ra.w.pieces.d[w] -= 1
}

// Does any instruction in this piece need the value?
fn xra_reads(c: X64, p: int) -> bool {
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        if (c.ra.t.refs.d[a - 1] & bor(SPAN_READS(), SPAN_EDGE())) != 0 { return true }
        a = c.ra.t.pnext.d[a - 1]
    }
    return false
}

// ---- the part with the frame ----------------------------------------------------------------------------------
// Calls need a frame, and values that live across them registers that the caller wants back.
// When a function gets by without calls on some ways, both are kept to the blocks in between:
// what lives across a call is split where the frame comes and goes
fn xra_region(mut c: X64) {
    ints_fill(c.ra.inside, c.b.n, 1)
    c.ra.enter = ONE_RUN()
    if c.sel.calls == 0 || c.z.size.n > 0 { return }
    cut_begin(c.ra.g, c.b.n)
    xframe_calls(c)
    let all = xframe_ways(c)
    cut_plan(c.ra.g)
    cut_solve(c.ra.g)
    if c.ra.g.cost * 5 >= all * 4 { return }
    c.ra.enter = max2(c.ra.g.cost / 2, 1)
    mut b = 0
    while b < c.b.n {
        c.ra.inside.d[b] = cut_label(c.ra.g, b)
        b += 1
    }
}

// Is there no register at all that calls leave alone while piece p lives, except those the caller wants back?
// Asked before anything has a register
fn xra_crosses(c: X64, p: int) -> bool {
    let kind = c.t.kind.d[c.ra.p.web.d[p]]
    mut i = kind * 64
    let end = i + (if kind == 0 { 9 } else { 16 })
    while i < end {
        if xra_fits(c, p, c.ra.order.d[i]) { return false }
        i += 1
    }
    return true
}

fn xra_part_region(mut c: X64, p: int) {
    xra_graph(c, p)
    let n = c.ra.node.n
    ints_fill(c.ra.label, n, 0)
    mut i = 0
    while i < n {
        let a = c.ra.node.d[i]
        c.ra.num.d[a] = 0
        c.ra.label.d[i] = c.ra.inside.d[c.sp.block.d[c.ra.t.span.d[a]]]
        i += 1
    }
    xra_part(c, p, 0 - 1)
}

fn xra_split(mut c: X64, p: int) {
    let r = xra_best_part(c, p)
    if r >= 0 && c.ra.whole == 1 {
        xra_take(c, p, r)
        return
    }
    if c.ra.p.weight.d[p] > 0 {
        if xra_evict(c, p) { return }
    }
    if r >= 0 { xra_part(c, p, r) } else { xra_to_memory(c, p) }
}

// ---- memory ------------------------------------------------------------------------------------------------------
fn xra_to_memory(mut c: X64, p: int) {
    let w = c.ra.p.web.d[p]
    c.ra.p.reg.d[p] = IN_MEMORY()
    if c.ra.w.konst.d[w] == 0 && c.ra.w.slot.d[w] == 0 { c.ra.w.slot.d[w] = xframe_slot(c, c.t.kind.d[w]) + 1 }
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        let need = xra_needs(c, a - 1, w)
        if need != 0 {
            if (ctz64(need) >> 2) == ((63 - clz64(need)) >> 2) { xra_stay(c, a - 1, w, need, ST_TINY()) } else { xra_stay(c, a - 1, w, need, ST_STAY()) }
        }
        a = c.ra.t.pnext.d[a - 1]
    }
}

fn xra_same(mut c: X64, r: int, w: int) -> bool {
    if r < VIRT() { return false }
    return xweb_of(c, r) == w
}

// Can instruction i read web w where it lies in memory? Only as the operand r/m, and in no other place
fn xra_direct(mut c: X64, i: int, w: int) -> bool {
    let f = c.p.f[i]
    if (f & XR_MOK()) == 0 || (f & XR_MEM()) != 0 { return false }
    if !xra_same(c, c.p.m[i], w) { return false }
    if (f & XR_N()) != 0 { if xra_same(c, c.p.n[i], w) { return false } }
    if (f & XR_A()) != 0 { if xra_same(c, c.p.a[i], w) { return false } }
    let konst = c.ra.w.konst.d[w]
    if konst == 0 { return true }
    let kind = c.k.kind.d[konst - 1]
    return kind == KC_INT() || kind == KC_FLT() || kind == KC_ARG()
}

// The references of atom a that need a register: moves read and write memory themselves,
// and a constant is not made where its definition stood
fn xra_needs(mut c: X64, a: int, w: int) -> int {
    let refs = c.ra.t.refs.d[a]
    mut need = refs & (SPAN_READS() ^ SPAN_GAPS())
    mut reads = need
    while reads != 0 {
        let low = reads & (0 - reads)
        if xra_direct(c, c.sp.at.d[c.ra.t.span.d[a]] + (ctz64(low) >> 2), w) { need -= low }
        reads -= low
    }
    if c.ra.w.konst.d[w] != 0 { return need }
    mut writes = refs & SPAN_WRITES()
    while writes != 0 {
        let low = writes & (0 - writes)
        let kind = xi_kind(c.p.f[c.sp.at.d[c.ra.t.span.d[a]] + (ctz64(low) >> 2)])
        if kind != XK_COPY() && kind != XK_DEFS() { need += low }
        writes -= low
    }
    return need
}

fn xra_stay(mut c: X64, a: int, w: int, need: int, stage: int) {
    let lo = ctz64(need)
    // Operands that are needed beyond the write of the result stay as long here
    let held = bor(need, c.hold.d[a] & ((need & SPAN_READS()) << 1))
    let live = lv_mask(if (lo & 3) == 2 { lo - 1 } else { lo }, 63 - clz64(held))
    let x = xat_new(c, c.ra.t.span.d[a], live, need)
    c.ra.t.wnext.d[x] = c.ra.t.sub.d[a]
    c.ra.t.sub.d[a] = x + 1
    let p = xpiece_new(c, w, stage)
    c.ra.w.pieces.d[w] -= 1
    xpiece_add(c, p, x)
    xpiece_weigh(c, p)
    xpiece_queue(c, p)
}

// No register for a whole stay: every instruction gets its own
fn xra_tiny(mut c: X64, p: int) {
    let w = c.ra.p.web.d[p]
    let x = c.ra.p.first.d[p] - 1
    xweb_hold(c, w)
    let a = c.lv.mark.d[c.ra.t.span.d[x]] - 1
    c.ra.t.sub.d[a] = 0
    c.ra.p.first.d[p] = 0
    c.ra.p.n.d[p] = 0
    mut need = c.ra.t.refs.d[x]
    while need != 0 {
        let k = ctz64(need) >> 2
        let here = need & (15 << (4 * k))
        xra_stay(c, a, w, here, ST_TINY())
        need = need ^ here
    }
}

// ---- everything together ---------------------------------------------------------------------------------------------
fn xra_step(mut c: X64, p: int) {
    let stage = c.ra.p.stage.d[p]
    if stage == ST_PART() {
        xra_split(c, p)
        return
    }
    let r = xra_look(c, p)
    if r >= 0 {
        xra_take(c, p, r)
    } else if stage == ST_TINY() {
        assert(xra_evict(c, p), "no register left for an instruction")
    } else if stage == ST_STAY() {
        xra_tiny(c, p)
    } else if r < 0 - 1 {
        // Free, but it has to be saved: only if nothing cheaper turns up
        xra_split(c, p)
    } else if !xra_evict(c, p) {
        c.ra.p.stage.d[p] = ST_PART()
        xpiece_queue(c, p)
    }
}

fn xra_reset(mut c: X64) {
    let nv = c.t.kind.n
    let ns = c.sp.cnt
    c.ra.t.span.n = 0
    c.ra.t.live.n = 0
    c.ra.t.refs.n = 0
    c.ra.t.wnext.n = 0
    c.ra.t.pnext.n = 0
    c.ra.t.cnext.n = 0
    c.ra.t.piece.n = 0
    c.ra.t.phi.n = 0
    c.ra.t.sub.n = 0
    c.hold.n = 0
    ints_fill(c.ra.w.up, nv, 0)
    ints_fill(c.ra.w.first, nv, 0)
    ints_fill(c.ra.w.last, nv, 0)
    ints_fill(c.ra.w.n, nv, 0)
    ints_fill(c.ra.w.lo, nv, 0)
    ints_fill(c.ra.w.hi, nv, 0)
    ints_fill(c.ra.w.hint, nv, 0)
    ints_fill(c.ra.w.hlast, nv, 0)
    ints_fill(c.ra.w.konst, nv, 0)
    ints_fill(c.ra.w.defs, nv, 0)
    ints_fill(c.ra.w.slot, nv, 0)
    ints_fill(c.ra.w.main, nv, 0 - 1)
    ints_fill(c.ra.w.pieces, nv, 0)
    ints_fill(c.ra.w.early, nv, 0)
    mut v = 0
    while v < nv {
        c.ra.w.up.d[v] = v
        v += 1
    }
    c.ra.p.web.n = 0
    c.ra.p.first.n = 0
    c.ra.p.n.n = 0
    c.ra.p.reg.n = 0
    c.ra.p.weight.n = 0
    c.ra.p.size.n = 0
    c.ra.p.stage.n = 0
    c.ra.p.inside.n = 0
    c.ra.h.next.n = 0
    c.ra.h.to.n = 0
    c.ra.h.freq.n = 0
    c.ra.c.a.n = 0
    c.ra.c.b.n = 0
    c.ra.c.freq.n = 0
    c.ra.heap.n = 0
    c.ra.key.n = 0
    c.ra.num.n = 0
    c.ra.used = 0
    c.ra.wide = 0
    ints_fill(c.ra.score, 64, 0)
    xra_tables(c, ns)
}

fn xra_tables(mut c: X64, ns: int) {
    c.ra.ns = ns
    if ns * 64 > len(c.ra.occ) {
        let n = ns * 96
        c.ra.occ = i64_buf(n)
        c.ra.fix = i64_buf(n)
        c.ra.cell = i64_buf(n)
        c.ra.zeros = i64_buf(n)
        return
    }
    buf_copy(c.ra.occ, 0, c.ra.zeros, 0, ns * 64)
    buf_copy(c.ra.fix, 0, c.ra.zeros, 0, ns * 64)
    buf_copy(c.ra.cell, 0, c.ra.zeros, 0, ns * 64)
}

fn xra_function(mut c: X64) {
    xra_reset(c)
    xra_orders(c)
    xlv_build(c)
    xra_region(c)
    mut v = 0
    while v < c.t.kind.n {
        if c.ra.w.up.d[v] == v && c.ra.w.first.d[v] != 0 {
            let p = xpiece_new(c, v, ST_WHOLE())
            mut a = c.ra.w.first.d[v]
            mut defs = 0
            while a != 0 {
                xpiece_add(c, p, a - 1)
                // A phi is written on several ways: there is no single place to store it
                defs += pop64(c.ra.t.refs.d[a - 1] & SPAN_WRITES()) + 2 * b2i(c.ra.t.phi.d[a - 1] != 0)
                a = c.ra.t.wnext.d[a - 1]
            }
            c.ra.w.defs.d[v] = defs
            xpiece_weigh(c, p)
        }
        v += 1
    }
    let n = c.ra.p.web.n
    mut p = 0
    while p < n {
        if c.ra.enter < ONE_RUN() && c.ra.p.inside.d[p] == 0 && xra_crosses(c, p) { xra_part_region(c, p) }
        else { xpiece_queue(c, p) }
        p += 1
    }
    c.ra.steps = 1000 + 20 * c.ra.p.web.n
    while c.ra.heap.n > 0 { xra_step(c, xheap_pop(c)) }
}
