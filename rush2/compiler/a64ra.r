// Register allocation. Webs wait in a queue, the longest first, and take a register
// that is free wherever they live. If there is none, one that costs more throws out
// lighter ones. What still has no register is split: a minimal cut finds the part of
// its life where some register is worth more than the loads and stores around it.
// The rest lives in memory and comes into a register for single instructions only.
//
// Costs are counted in quarters of an instruction times the frequency of its block.

struct Pieces {
    web: Ints,
    first: Ints, n: Ints,               // atoms
    reg: Ints,                          // -1 = waiting, -2 = in memory
    weight: Ints,                       // cost of not having a register, per instruction of its life
    size: Ints,
    stage: Ints,
    inside: Ints                        // 1 = all of it lies in the blocks of c.ra.inside
}

fn ST_WHOLE() -> int { return 0 }
fn ST_PART() -> int { return 1 }        // left over when something was split, or too light to get a register as a whole
fn ST_STAY() -> int { return 2 }        // several uses in one span of something that lives in memory
fn ST_TINY() -> int { return 3 }        // one use

fn IN_MEMORY() -> int { return 0 - 2 }

struct Ra {
    t: Atoms, w: Webs, p: Pieces, h: Hints, c: Copies,
    ns: int,                            // spans
    occ: i64_buf,                       // by register * ns + span: places taken
    fix: i64_buf,                       // of those: taken by calls and by values in fixed registers
    cell: i64_buf,                      // first atom that lives there, + 1
    zeros: i64_buf,
    upper: Ints,                        // by span: where calls destroy the upper halves of v8..v15
    heap: Ints, key: Ints,
    order: Ints, count: Ints,           // registers by kind of value, best first
    used: int, wide: int,               // a bit for every register in use, and for those in use outside of c.ra.inside
    inside: Ints,                       // by block: 1 = the frame has to be there because of calls
    enter: int,                         // how often this part is entered
    score: Ints, wish: Ints,
    steps: int,                         // evictions left before only the unavoidable ones are made
    g: Cut,
    node: Ints, num: Ints,              // atoms of the piece that is split; by atom: its node + 1
    zero: Ints, one: Ints,
    out: Ints,                          // edges to other pieces: node, register or -1, cost of a store, of a load, of a move
    label: Ints, group: Ints, same: Ints,
    whole: int                          // the best part is all of it
}

fn ra_new() -> Ra {
    mut o = ints_new(192)
    mut n = ints_new(3)
    ra_orders(o, n)
    return Ra {
        t: Atoms { span: ints_new(256), live: ints_new(256), refs: ints_new(256), wnext: ints_new(256), pnext: ints_new(256), cnext: ints_new(256), piece: ints_new(256), phi: ints_new(256), sub: ints_new(256) },
        w: Webs { up: ints_new(64), first: ints_new(64), last: ints_new(64), n: ints_new(64), lo: ints_new(64), hi: ints_new(64), hint: ints_new(64), hlast: ints_new(64), konst: ints_new(64), defs: ints_new(64), slot: ints_new(64), main: ints_new(64), pieces: ints_new(64), early: ints_new(64) },
        p: Pieces { web: ints_new(64), first: ints_new(64), n: ints_new(64), reg: ints_new(64), weight: ints_new(64), size: ints_new(64), stage: ints_new(64), inside: ints_new(64) },
        h: Hints { next: ints_new(64), to: ints_new(64), freq: ints_new(64) },
        c: Copies { a: ints_new(64), b: ints_new(64), freq: ints_new(64) },
        ns: 0, occ: i64_buf(4096), fix: i64_buf(4096), cell: i64_buf(4096), zeros: i64_buf(4096), upper: ints_new(64),
        heap: ints_new(64), key: ints_new(64), order: o, count: n, used: 0, wide: 0, inside: ints_new(64), enter: 0, score: ints_new(64), wish: ints_new(64), steps: 0,
        g: cut_new(), node: ints_new(64), num: ints_new(64), zero: ints_new(64), one: ints_new(64), out: ints_new(64), label: ints_new(64), group: ints_new(64), same: ints_new(64), whole: 0
    }
}

// Kinds: 0 = x registers, 1 = floats, 2 = whole v registers
fn ra_orders(mut o: Ints, mut n: Ints) {
    mut kind = 0
    while kind < 3 {
        o.n = kind * 64
        let base = if kind == 0 { 0 } else { 32 }
        let first = if kind == 0 { 8 } else { 48 }
        mut i = 0
        while i < (if kind == 0 { 8 } else { 16 }) {
            ints_push(o, first + i)
            i += 1
        }
        i = 7
        while i >= 0 {
            ints_push(o, base + i)
            i -= 1
        }
        i = 0
        while i < (if kind == 0 { 10 } else { 8 }) {
            ints_push(o, (if kind == 0 { 19 } else { 40 }) + i)
            i += 1
        }
        ints_push(n, o.n - kind * 64)
        ints_fill_up(o, kind * 64 + 64)
        kind += 1
    }
}
fn ints_fill_up(mut v: Ints, n: int) { while v.n < n { ints_push(v, 0) } }

fn is_kept(r: int) -> bool { return (r >= 19 && r <= 28) || (r >= 40 && r <= 47) }

// Saving and restoring a register the caller wants back for piece p; they go in pairs.
// Where the frame has to be anyway it costs only as often as this part of the function runs
fn ra_price(c: A64, p: int, r: int) -> int {
    let inside = c.ra.p.inside.d[p] == 1
    let have = if inside { c.ra.used } else { c.ra.wide }
    if !is_kept(r) || (have >> r & 1) == 1 { return 0 }
    let class = if r < 32 { 0x1FF80000 } else { 255 << 40 }
    if (pop64(have & class) & 1) == 1 { return 1 }
    return 6 * (if inside { c.ra.enter } else { ONE_RUN() })
}

fn span_freq(c: A64, s: int) -> int { return c.b.freq.d[c.sp.block.d[s]] }

// ---- queue ---------------------------------------------------------------------------------
fn heap_push(mut c: A64, p: int, key: int) {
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

fn heap_pop(mut c: A64) -> int {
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
fn piece_new(mut c: A64, w: int, stage: int) -> int {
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

fn piece_add(mut c: A64, p: int, a: int) {
    c.ra.t.piece.d[a] = p
    c.ra.t.pnext.d[a] = c.ra.p.first.d[p]
    c.ra.p.first.d[p] = a + 1
    c.ra.p.n.d[p] += 1
}

fn piece_weigh(mut c: A64, p: int) {
    mut a = c.ra.p.first.d[p]
    mut cost = 0
    mut size = 0
    c.ra.p.inside.d[p] = 1
    while a != 0 {
        let s = c.ra.t.span.d[a - 1]
        if c.ra.inside.d[c.sp.block.d[s]] == 0 { c.ra.p.inside.d[p] = 0 }
        cost += span_freq(c, s) * pop64(c.ra.t.refs.d[a - 1])
        let live = c.ra.t.live.d[a - 1]
        size += if live == 0 - 1 { c.sp.n.d[s] * 4 } else { pop64(live) }
        a = c.ra.t.pnext.d[a - 1]
    }
    c.ra.p.size.d[p] = size
    if c.ra.w.konst.d[c.ra.p.web.d[p]] != 0 { cost = cost / 2 }
    c.ra.p.weight.d[p] = if c.ra.p.stage.d[p] == ST_TINY() { CUT_NEVER() } else { cost / (size / 4 + 4) }
}

fn piece_queue(mut c: A64, p: int) {
    let stage = c.ra.p.stage.d[p]
    mut key = min2(c.ra.p.size.d[p], (1 << 39) - 1)
    if stage == ST_TINY() { key += 3 << 40 }
    else if stage == ST_STAY() || (stage == ST_WHOLE() && c.ra.p.n.d[p] == 1) {
        let a = c.ra.p.first.d[p] - 1
        key = (2 << 40) - c.ra.t.span.d[a] * 64 - ctz64(c.ra.t.live.d[a])
    }
    else if stage == ST_WHOLE() { key += 2 << 40 }
    heap_push(c, p, key)
}

fn ra_fits(c: A64, p: int, r: int, wide: bool) -> bool {
    let row = r * c.ra.ns
    let half = wide && r >= 40 && r <= 47
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        let s = c.ra.t.span.d[a - 1]
        if (c.ra.occ[row + s] & c.ra.t.live.d[a - 1]) != 0 { return false }
        if half {
            if (c.ra.upper.d[s] & c.ra.t.live.d[a - 1]) != 0 { return false }
        }
        a = c.ra.t.pnext.d[a - 1]
    }
    return true
}

fn ra_take(mut c: A64, p: int, r: int) {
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

fn ra_drop(mut c: A64, p: int) {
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
// Adds up what registers are worth for web w; less than nothing = better not
fn ra_wishes(mut c: A64, w: int) {
    c.ra.wish.n = 0
    mut h = c.ra.w.hint.d[w]
    while h != 0 {
        mut r = c.ra.h.to.d[h - 1]
        if r >= VIRT() { r = c.ra.w.main.d[web_of(c, r)] }
        if r >= 0 {
            if c.ra.score.d[r] == 0 { ints_push(c.ra.wish, r) }
            c.ra.score.d[r] += c.ra.h.freq.d[h - 1]
        }
        h = c.ra.h.next.d[h - 1]
    }
}

// The best register whose use costs nothing more; -1 if there is none, -2 - r if only r is free, at a price
fn ra_look(mut c: A64, p: int) -> int {
    let kind = c.t.kind.d[c.ra.p.web.d[p]]
    ra_wishes(c, c.ra.p.web.d[p])
    mut r = ra_wished(c, p, kind)
    if r < 0 { r = ra_any(c, p, kind) }
    mut i = 0
    while i < c.ra.wish.n {
        c.ra.score.d[c.ra.wish.d[i]] = 0
        i += 1
    }
    return r
}

fn ra_wished(c: A64, p: int, kind: int) -> int {
    mut best = 0 - 1
    mut most = 0
    mut i = 0
    while i < c.ra.wish.n {
        let r = c.ra.wish.d[i]
        let v = c.ra.score.d[r] * 4 - ra_price(c, p, r)
        let right = if kind == 0 { r < 16 || (r >= 19 && r <= 28) } else { r >= 32 }
        if right && v > most {
            if ra_fits(c, p, r, kind == 2) {
                best = r
                most = v
            }
        }
        i += 1
    }
    return best
}

// The first one that is free, but not one that somebody advises against if there is another
fn ra_any(c: A64, p: int, kind: int) -> int {
    let tiny = c.ra.p.stage.d[p] == ST_TINY()
    if tiny && kind == 0 {
        if ra_fits(c, p, 16, false) { return 16 }
        if ra_fits(c, p, 17, false) { return 17 }
    }
    mut best = 0 - 1
    mut least = 0
    mut i = kind * 64
    let end = i + c.ra.count.d[kind]
    while i < end {
        let r = c.ra.order.d[i]
        let price = ra_price(c, p, r)
        let score = c.ra.score.d[r]
        if best == 0 - 1 || (price == 0 && (best < 0 || score > least)) {
            if ra_fits(c, p, r, kind == 2) {
                if tiny || (price == 0 && score >= 0) { return r }
                best = if price == 0 { r } else { 0 - 2 - r }
                least = score
            }
        }
        i += 1
    }
    return best
}

// ---- throwing out lighter ones ------------------------------------------------------------------------
// The heaviest piece that is in the way in register r; -1 if it cannot be cleared or is not lighter than `limit`
fn ra_in_way(c: A64, p: int, r: int, limit: int) -> int {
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
        if r >= 40 && r <= 47 && c.t.kind.d[c.ra.p.web.d[p]] == 2 {
            if (c.ra.upper.d[s] & live) != 0 { return 0 - 1 }
        }
        a = c.ra.t.pnext.d[a - 1]
    }
    return most
}

fn ra_clear(mut c: A64, p: int, r: int) {
    let row = r * c.ra.ns
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        let at = row + c.ra.t.span.d[a - 1]
        while (c.ra.occ[at] & c.ra.t.live.d[a - 1]) != 0 {
            mut b = c.ra.cell[at]
            while (c.ra.t.live.d[b - 1] & c.ra.t.live.d[a - 1]) == 0 { b = c.ra.t.cnext.d[b - 1] }
            let q = c.ra.t.piece.d[b - 1]
            ra_drop(c, q)
            piece_queue(c, q)
        }
        a = c.ra.t.pnext.d[a - 1]
    }
}

fn ra_evict(mut c: A64, p: int) -> bool {
    let kind = c.t.kind.d[c.ra.p.web.d[p]]
    if c.ra.steps == 0 && c.ra.p.stage.d[p] != ST_TINY() { return false }
    mut limit = c.ra.p.weight.d[p]
    mut best = 0 - 1
    mut i = kind * 64
    let end = i + c.ra.count.d[kind]
    while i < end {
        let r = c.ra.order.d[i]
        let v = ra_in_way(c, p, r, limit)
        if v >= 0 {
            best = r
            limit = v
        }
        i += 1
    }
    if best < 0 { return false }
    if c.ra.steps > 0 { c.ra.steps -= 1 }
    ra_clear(c, p, best)
    ra_take(c, p, best)
    return true
}

// ---- splitting ----------------------------------------------------------------------------------------------
// Making a constant again
fn konst_price(c: A64, w: int) -> int {
    let row = c.ra.w.konst.d[w] - 1
    let kind = c.k.kind.d[row]
    if kind == KC_ARG() { return 4 }
    if kind == KC_INT() {
        let x = c.k.val.d[row]
        if (x >= 0 - 65536 && x < 65536) || logic_code(x, c.k.aux.d[row]) >= 0 { return 3 }
    }
    return 5
}

// Adds what connects atom i (node n) with atom j of the same web: i comes first when `down`
fn ra_link(mut c: A64, n: int, j: int, freq: int, down: bool) {
    let w = c.ra.p.web.d[c.ra.t.piece.d[j]]
    let again = c.ra.w.konst.d[w] != 0
    let load = freq * (if again { konst_price(c, w) } else { 4 })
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

fn ra_links(mut c: A64, w: int, n: int) {
    let i = c.ra.node.d[n]
    let s = c.ra.t.span.d[i]
    let b = c.sp.block.d[s]
    let live = c.ra.t.live.d[i]
    let from = c.b.sp.d[b]
    let end = from + c.b.spn.d[b]
    if (live & 1) != 0 {
        if s > from { ra_link(c, n, c.lv.mark.d[s - 1] - 1, c.b.freq.d[b], false) } else {
            let phi = c.ra.t.phi.d[i] - 1
            mut j = 0
            while j < c.b.pn.d[b] {
                let p = c.b.pred.d[c.b.pat.d[b] + j]
                let f = edge_freq(c.b, p, b)
                if phi < 0 { ra_link(c, n, c.lv.mark.d[c.b.sp.d[p] + c.b.spn.d[p] - 1] - 1, f, false) }
                else { ra_link_arg(c, w, n, c.h.at.d[phi] + j, f) }
                j += 1
            }
        }
    }
    if live < 0 {
        if s + 1 < end { ra_link(c, n, c.lv.mark.d[s + 1] - 1, c.b.freq.d[b], true) } else {
            mut j = 0
            while j < c.b.sn.d[b] {
                let t = c.b.succ.d[c.b.sat.d[b] + j]
                let k = c.lv.mark.d[c.b.sp.d[t]] - 1
                if k >= 0 {
                    if (c.ra.t.live.d[k] & 1) != 0 {
                        let phi = c.ra.t.phi.d[k] - 1
                        mut same = phi < 0
                        if !same { same = c.lv.argat.d[c.h.at.d[phi] + pred_index(c.b, t, b)] == i }
                        if same { ra_link(c, n, k, edge_freq(c.b, b, t), true) }
                    }
                }
                j += 1
            }
        }
    }
}

// The argument of a phi that is in the same web
fn ra_link_arg(mut c: A64, w: int, n: int, row: int, freq: int) {
    let j = c.lv.argat.d[row]
    if j < 0 { return }
    if c.ra.p.web.d[c.ra.t.piece.d[j]] == w { ra_link(c, n, j, freq, false) }
}

// What the references of atom i cost when it is in memory
fn ra_refs_cost(c: A64, i: int, w: int) -> int {
    let refs = c.ra.t.refs.d[i]
    let f = span_freq(c, c.ra.t.span.d[i])
    let again = c.ra.w.konst.d[w] != 0
    let reads = refs & (SPAN_READS() ^ SPAN_GAPS())
    let gaps = refs & bor(SPAN_GAPS(), SPAN_EDGE())
    let writes = refs & SPAN_WRITES()
    let load = if again { konst_price(c, w) } else { 4 }
    mut cost = 0
    if reads != 0 && (writes == 0 || ctz64(reads) < ctz64(writes)) { cost += load }
    else if gaps != 0 { cost += max2(load - 2, 1) * pop64(gaps) }
    if !again && c.ra.w.defs.d[w] > 1 { cost += 4 * (pop64(writes) + b2i(c.ra.t.phi.d[i] != 0)) }
    return cost * f
}

fn ra_graph(mut c: A64, p: int) {
    let w = c.ra.p.web.d[p]
    web_hold(c, w)
    ints_fill_up(c.ra.num, c.ra.t.span.n)
    c.ra.node.n = 0
    c.ra.zero.n = 0
    c.ra.one.n = 0
    c.ra.out.n = 0
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        c.ra.num.d[a - 1] = ints_push(c.ra.node, a - 1) + 1
        ints_push(c.ra.zero, ra_refs_cost(c, a - 1, w))
        // A constant that lives in memory only is not made at the place of its definition
        let made = c.ra.w.konst.d[w] != 0 && (c.ra.t.refs.d[a - 1] & SPAN_WRITES()) != 0
        ints_push(c.ra.one, if made { konst_price(c, w) * span_freq(c, c.ra.t.span.d[a - 1]) } else { 0 })
        a = c.ra.t.pnext.d[a - 1]
    }
    cut_begin(c.ra.g, c.ra.node.n)
    mut i = 0
    while i < c.ra.node.n {
        ra_links(c, w, i)
        i += 1
    }
    cut_plan(c.ra.g)
}

fn ra_node_fits(c: A64, i: int, r: int, half: bool) -> bool {
    let a = c.ra.node.d[i]
    let s = c.ra.t.span.d[a]
    let live = c.ra.t.live.d[a]
    if (c.ra.occ[r * c.ra.ns + s] & live) != 0 { return false }
    return !half || (c.ra.upper.d[s] & live) == 0
}

// Costs of the graph for register r; returns what could be saved at best
fn ra_costs(mut c: A64, r: int, half: bool) -> int {
    let n = c.ra.node.n
    mut i = 0
    while i < n {
        c.ra.g.zero.d[i] = c.ra.zero.d[i]
        c.ra.g.one.d[i] = if ra_node_fits(c, i, r, half) { c.ra.one.d[i] } else { CUT_NEVER() }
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

// Has a register with these costs and this price been looked at? Two sums over the costs stand for them. If they are ever equal by chance, a
// register is passed over, which costs speed and nothing else
fn ra_seen(mut c: A64, n: int, price: int) -> bool {
    mut x = price
    mut y = 1
    for i in irange(0, n) {
        // CUT_NEVER is one high bit: a product moves it further up and out, so the upper half comes down after each step
        x = (x ^ c.ra.g.zero.d[i]) * 6364136223846793005
        x = ((x ^ (x >> 29)) ^ c.ra.g.one.d[i]) * 2862933555777941757
        x = x ^ (x >> 32)
        y = (y ^ c.ra.g.one.d[i]) * 5851209386173842613
        y = ((y ^ (y >> 31)) + c.ra.g.zero.d[i]) * 3202034522624059733
        y = y ^ (y >> 28)
    }
    for j in irange(0, c.ra.same.n / 2) { if c.ra.same.d[2 * j] == x && c.ra.same.d[2 * j + 1] == y { return true } }
    ints_push(c.ra.same, x)
    ints_push(c.ra.same, y)
    return false
}

// Reuse the scratch list for ra_seen until the ranked candidates are known.
// The first scan of a long piece only needs the upper bound from ra_costs.
// Most spans just carry the value through. With no outside edges and no
// positive saving such a span contributes zero for every register. Keep
// the others in node order, together with the edge range made by ra_links.
fn ra_savings(mut c: A64) {
    mut next = 0
    for i in irange(0, c.ra.node.n) {
        let start = next
        mut zero = c.ra.zero.d[i]
        while next < c.ra.out.n && c.ra.out.d[next] == i {
            if c.ra.out.d[next + 1] >= 0 { zero += c.ra.out.d[next + 3] }
            next += 5
        }
        let one = c.ra.one.d[i]
        if start == next && zero <= one { continue }
        let a = c.ra.node.d[i]
        ints_push(c.ra.same, c.ra.t.span.d[a])
        ints_push(c.ra.same, c.ra.t.live.d[a])
        ints_push(c.ra.same, zero)
        ints_push(c.ra.same, one)
        ints_push(c.ra.same, start)
        ints_push(c.ra.same, next)
    }
}

fn ra_bound(c: A64, r: int, half: bool) -> int {
    mut most = 0
    mut i = 0
    while i < c.ra.same.n {
        let s = c.ra.same.d[i]
        let live = c.ra.same.d[i + 1]
        if (c.ra.occ[r * c.ra.ns + s] & live) == 0 && (!half || (c.ra.upper.d[s] & live) == 0) {
            let zero = c.ra.same.d[i + 2]
            mut one = c.ra.same.d[i + 3]
            mut j = c.ra.same.d[i + 4]
            let end = c.ra.same.d[i + 5]
            while j < end && one < CUT_NEVER() {
                let q = c.ra.out.d[j + 1]
                if q != r { one += if q >= 0 { c.ra.out.d[j + 4] } else { c.ra.out.d[j + 2] } }
                j += 5
            }
            if one < CUT_NEVER() { most += max2(zero - one, 0) }
        }
        i += 6
    }
    return most
}

// Find the best register and part of piece p. c.ra.label tells the part, -1 means no gain.
fn ra_best_part(mut c: A64, p: int) -> int {
    let w = c.ra.p.web.d[p]
    let kind = c.t.kind.d[w]
    ra_graph(c, p)
    let n = c.ra.node.n
    // A value with one definition is stored right there if it is ever needed in memory
    let once = if c.ra.w.konst.d[w] == 0 && c.ra.w.defs.d[w] == 1 && c.ra.w.slot.d[w] == 0 { 4 * web_def_freq(c, w) } else { 0 }
    mut best = 0 - 1
    mut gain = 0
    mut k = kind * 64
    let end = k + c.ra.count.d[kind]
    c.ra.same.n = 0
    // In a long life each look costs much and the best one is nearly always among the two that could save most
    mut one = 0 - 1
    mut two = 0 - 1
    if n > 48 {
        ra_savings(c)
        mut high = 0
        mut next = 0
        for z in irange(k, end) {
            let r1 = c.ra.order.d[z]
            let could = ra_bound(c, r1, kind == 2 && r1 >= 40 && r1 <= 47) + once - ra_price(c, p, r1)
            if could > high { next = high ; two = one ; high = could ; one = z } else if could > next { next = could ; two = z }
        }
    }
    // ra_seen now uses this list for registers with identical costs.
    c.ra.same.n = 0
    while k < end {
        if n > 48 && k != one && k != two { k += 1 ; continue }
        let r = c.ra.order.d[k]
        let price = ra_price(c, p, r)
        let most = ra_costs(c, r, kind == 2 && r >= 40 && r <= 47)
        if most + once - price > gain && !ra_seen(c, n, price) {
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

fn web_def_freq(c: A64, w: int) -> int {
    mut a = c.ra.w.first.d[w]
    while a != 0 {
        if (c.ra.t.refs.d[a - 1] & SPAN_WRITES()) != 0 { return span_freq(c, c.ra.t.span.d[a - 1]) }
        a = c.ra.t.wnext.d[a - 1]
    }
    return ONE_RUN()
}

// The first node of the group that i belongs to
fn ra_group(mut c: A64, i: int) -> int {
    mut u = i
    while c.ra.group.d[u] != u {
        c.ra.group.d[u] = c.ra.group.d[c.ra.group.d[u]]
        u = c.ra.group.d[u]
    }
    return u
}

// Connected nodes with the same label are one group
fn ra_groups(mut c: A64) {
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
            let a = ra_group(c, u)
            let b = ra_group(c, v)
            c.ra.group.d[max2(a, b)] = min2(a, b)
        }
        i += 2
    }
}

// Makes a piece of every connected group of nodes with the same label. Those with 1 get register r,
// the others wait for another one; without a register all of them do
fn ra_part(mut c: A64, p: int, r: int) {
    let w = c.ra.p.web.d[p]
    let stage = if r >= 0 { ST_PART() } else { ST_WHOLE() }
    ra_groups(c)
    let first = c.ra.p.web.n
    c.work.n = 0
    mut i = 0
    while i < c.ra.node.n {
        let g = ra_group(c, i)
        // The number of the new piece takes the place of the group's first node
        if g == i { ints_push(c.work, piece_new(c, w, stage)) } else { ints_push(c.work, c.work.d[g]) }
        piece_add(c, c.work.d[i], c.ra.node.d[i])
        i += 1
    }
    i = 0
    mut q = first
    let end = c.ra.p.web.n
    while q < end {
        while c.work.d[i] != q { i += 1 }
        piece_weigh(c, q)
        if c.ra.label.d[i] == 1 && r >= 0 { ra_take(c, q, r) }
        else if r < 0 && c.ra.w.konst.d[w] != 0 && !ra_reads(c, q) { ra_to_memory(c, q) }
        else { piece_queue(c, q) }
        q += 1
    }
    c.ra.p.n.d[p] = 0
    c.ra.p.first.d[p] = 0
    c.ra.w.pieces.d[w] -= 1
}

// Does any instruction in this piece need the value?
fn ra_reads(c: A64, p: int) -> bool {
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
fn ra_region(mut c: A64) {
    ints_fill(c.ra.inside, c.b.n, 1)
    c.ra.enter = ONE_RUN()
    if c.sel.calls == 0 || c.z.size.n > 0 { return }
    cut_begin(c.ra.g, c.b.n)
    frame_calls(c)
    let all = frame_ways(c)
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
fn ra_crosses(c: A64, p: int) -> bool {
    let kind = c.t.kind.d[c.ra.p.web.d[p]]
    mut i = kind * 64
    let end = i + (if kind == 0 { 16 } else { 24 })
    while i < end {
        if ra_fits(c, p, c.ra.order.d[i], false) { return false }
        i += 1
    }
    return true
}

fn ra_part_region(mut c: A64, p: int) {
    ra_graph(c, p)
    let n = c.ra.node.n
    ints_fill(c.ra.label, n, 0)
    mut i = 0
    while i < n {
        let a = c.ra.node.d[i]
        c.ra.num.d[a] = 0
        c.ra.label.d[i] = c.ra.inside.d[c.sp.block.d[c.ra.t.span.d[a]]]
        i += 1
    }
    ra_part(c, p, 0 - 1)
}

fn ra_split(mut c: A64, p: int) {
    let r = ra_best_part(c, p)
    if r >= 0 && c.ra.whole == 1 {
        ra_take(c, p, r)
        return
    }
    if c.ra.p.weight.d[p] > 0 {
        if ra_evict(c, p) { return }
    }
    if r >= 0 { ra_part(c, p, r) } else { ra_to_memory(c, p) }
}

// ---- memory ------------------------------------------------------------------------------------------------------
fn ra_to_memory(mut c: A64, p: int) {
    let w = c.ra.p.web.d[p]
    c.ra.p.reg.d[p] = IN_MEMORY()
    if c.ra.w.konst.d[w] == 0 && c.ra.w.slot.d[w] == 0 { c.ra.w.slot.d[w] = frame_slot(c, c.t.kind.d[w]) + 1 }
    mut a = c.ra.p.first.d[p]
    while a != 0 {
        let need = ra_needs(c, a - 1, w)
        if need != 0 {
            if (ctz64(need) >> 2) == ((63 - clz64(need)) >> 2) { ra_stay(c, a - 1, w, need, ST_TINY()) } else { ra_stay(c, a - 1, w, need, ST_STAY()) }
        }
        a = c.ra.t.pnext.d[a - 1]
    }
}

// The references of atom a that need a register: moves read and write memory themselves,
// and a constant is not made where its definition stood
fn ra_needs(c: A64, a: int, w: int) -> int {
    let refs = c.ra.t.refs.d[a]
    mut need = refs & (SPAN_READS() ^ SPAN_GAPS())
    if c.ra.w.konst.d[w] != 0 { return need }
    mut writes = refs & SPAN_WRITES()
    while writes != 0 {
        let low = writes & (0 - writes)
        let kind = c.p.f[c.sp.at.d[c.ra.t.span.d[a]] + (ctz64(low) >> 2)] >> KIND_SHIFT()
        if kind != MK_COPY() && kind != MK_DEFS() && kind != MK_LOADN() { need += low }
        writes -= low
    }
    return need
}

fn ra_stay(mut c: A64, a: int, w: int, need: int, stage: int) {
    let lo = ctz64(need)
    let live = lv_mask(if (lo & 3) == 2 { lo - 1 } else { lo }, 63 - clz64(need))
    let x = at_new(c.ra.t, c.ra.t.span.d[a], live, need)
    c.ra.t.wnext.d[x] = c.ra.t.sub.d[a]
    c.ra.t.sub.d[a] = x + 1
    let p = piece_new(c, w, stage)
    c.ra.w.pieces.d[w] -= 1
    piece_add(c, p, x)
    piece_weigh(c, p)
    piece_queue(c, p)
}

// No register for a whole stay: every instruction gets its own
fn ra_tiny(mut c: A64, p: int) {
    let w = c.ra.p.web.d[p]
    let x = c.ra.p.first.d[p] - 1
    web_hold(c, w)
    let a = c.lv.mark.d[c.ra.t.span.d[x]] - 1
    c.ra.t.sub.d[a] = 0
    c.ra.p.first.d[p] = 0
    c.ra.p.n.d[p] = 0
    mut need = c.ra.t.refs.d[x]
    while need != 0 {
        let k = ctz64(need) >> 2
        let here = need & (15 << (4 * k))
        ra_stay(c, a, w, here, ST_TINY())
        need = need ^ here
    }
}

// ---- everything together ---------------------------------------------------------------------------------------------
fn ra_step(mut c: A64, p: int) {
    let stage = c.ra.p.stage.d[p]
    if stage == ST_PART() {
        ra_split(c, p)
        return
    }
    let r = ra_look(c, p)
    if r >= 0 {
        ra_take(c, p, r)
    } else if stage == ST_TINY() {
        assert(ra_evict(c, p), "no register left for an instruction")
    } else if stage == ST_STAY() {
        ra_tiny(c, p)
    } else if r < 0 - 1 {
        // Free, but it has to be saved: only if nothing cheaper turns up
        ra_split(c, p)
    } else if !ra_evict(c, p) {
        c.ra.p.stage.d[p] = ST_PART()
        piece_queue(c, p)
    }
}

fn ra_reset(mut c: A64) {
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
    ints_fill(c.ra.upper, ns, 0)
    ints_fill(c.ra.score, 64, 0)
    ra_tables(c, ns)
}

fn ra_tables(mut c: A64, ns: int) {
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

fn ra_function(mut c: A64) {
    ra_reset(c)
    lv_build(c)
    ra_region(c)
    mut v = 0
    while v < c.t.kind.n {
        if c.ra.w.up.d[v] == v && c.ra.w.first.d[v] != 0 {
            let p = piece_new(c, v, ST_WHOLE())
            mut a = c.ra.w.first.d[v]
            mut defs = 0
            while a != 0 {
                piece_add(c, p, a - 1)
                // A phi is written on several ways: there is no single place to store it
                defs += pop64(c.ra.t.refs.d[a - 1] & SPAN_WRITES()) + 2 * b2i(c.ra.t.phi.d[a - 1] != 0)
                a = c.ra.t.wnext.d[a - 1]
            }
            c.ra.w.defs.d[v] = defs
            piece_weigh(c, p)
        }
        v += 1
    }
    let n = c.ra.p.web.n
    mut p = 0
    while p < n {
        if c.ra.enter < ONE_RUN() && c.ra.p.inside.d[p] == 0 && ra_crosses(c, p) { ra_part_region(c, p) }
        else { piece_queue(c, p) }
        p += 1
    }
    c.ra.steps = 1000 + 20 * c.ra.p.web.n
    while c.ra.heap.n > 0 { ra_step(c, heap_pop(c)) }
}
