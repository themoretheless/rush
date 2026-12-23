// Where virtual registers are alive, and which of them can share one register from
// the start (webs): both sides of copies and the arguments of phis.
//
// Time inside a span is a word of 64 bits, four for each of its at most 15 instructions:
//   bit 0  moves in front of the instruction read      bit 2  the instruction reads
//   bit 1  moves in front of the instruction write     bit 3  the instruction writes
// Bit 63 stands for the way to the next block: what a phi takes from here is read there.
// Two values can share a register in a span when their masks have no bit in common.

fn SPAN_READS() -> int { return 0x5555555555555555 }
fn SPAN_WRITES() -> int { return 0x0888888888888888 }
fn SPAN_GAPS() -> int { return 0x1111111111111111 }
fn SPAN_EDGE() -> int { return 1 << 63 }

// An atom: the life of a register in one span
struct Atoms {
    span: Ints,
    live: Ints,
    refs: Ints,                         // where it is read or written
    wnext: Ints,                        // next atom of the web, + 1
    pnext: Ints,                        // next atom of the piece, + 1
    cnext: Ints,                        // next one that has the same register in this span, + 1
    piece: Ints,
    phi: Ints,                          // row + 1 of the phi that starts the span
    sub: Ints                           // short stays in registers of an atom in memory, + 1; while webs are joined: the atom it went into, + 1
}

// By virtual register - VIRT(); up leads to the one that stands for the whole web
struct Webs {
    up: Ints,
    first: Ints, last: Ints, n: Ints,   // atoms
    lo: Ints, hi: Ints,                 // first and last span
    hint: Ints, hlast: Ints,            // wishes, + 1
    konst: Ints,                        // row + 1 of a constant that is made again where it is needed
    defs: Ints,                         // how many places write it, phis included
    slot: Ints,                         // place in the frame + 1
    main: Ints,                         // a register that one of its pieces got, or -1
    pieces: Ints,
    early: Ints                         // 1 = goes to its place in the frame where it is defined
}

// Wishes: the register `to`, or the one of the virtual register `to`
struct Hints { next: Ints, to: Ints, freq: Ints }
struct Copies { a: Ints, b: Ints, freq: Ints }

struct Live {
    lin: Ints, lout: Ints, lref: Ints,  // by block: v + 1 of the last register that is alive at its start, end, mentioned in it
    mark: Ints,                         // by span: atom + 1 of the web `held`
    held: int,
    phiat: Ints,                        // by phi: atom where it starts
    argat: Ints                         // by argument of a phi: atom that ends there, or -1
}

fn at_new(mut t: Atoms, s: int, live: int, refs: int) -> int {
    ints_push(t.live, live)
    ints_push(t.refs, refs)
    ints_push(t.wnext, 0)
    ints_push(t.pnext, 0)
    ints_push(t.cnext, 0)
    ints_push(t.piece, 0 - 1)
    ints_push(t.phi, 0)
    ints_push(t.sub, 0)
    return ints_push(t.span, s)
}

fn web_append(mut c: A64, v: int, a: int) {
    let l = c.ra.w.last.d[v]
    if l == 0 { c.ra.w.first.d[v] = a + 1 } else { c.ra.t.wnext.d[l - 1] = a + 1 }
    c.ra.w.last.d[v] = a + 1
    c.ra.w.n.d[v] += 1
}

// ---- references ---------------------------------------------------------------------------
fn lv_ref(mut c: A64, r: int, s: int, bits: int) -> int {
    if r < VIRT() { return NONE() }
    let v = r - VIRT()
    let l = c.ra.w.last.d[v] - 1
    if l >= 0 {
        if c.ra.t.span.d[l] == s {
            c.ra.t.refs.d[l] = bor(c.ra.t.refs.d[l], bits)
            return l
        }
    }
    let a = at_new(c.ra.t, s, 0, bits)
    web_append(c, v, a)
    return a
}

fn hint_add(mut c: A64, r: int, to: int, freq: int) {
    if r < VIRT() || to < 0 { return }
    let v = r - VIRT()
    ints_push(c.ra.h.next, 0)
    ints_push(c.ra.h.freq, freq)
    let h = ints_push(c.ra.h.to, to) + 1
    if c.ra.w.hlast.d[v] == 0 { c.ra.w.hint.d[v] = h } else { c.ra.h.next.d[c.ra.w.hlast.d[v] - 1] = h }
    c.ra.w.hlast.d[v] = h
}

fn copy_add(mut c: A64, a: int, b: int, freq: int) {
    if a < VIRT() || b < VIRT() { return }
    ints_push(c.ra.c.a, a - VIRT())
    ints_push(c.ra.c.b, b - VIRT())
    ints_push(c.ra.c.freq, freq)
}

// Register r cannot be used at these places of span s
fn fix_add(mut c: A64, r: int, s: int, bits: int) {
    let at = r * c.ra.ns + s
    c.ra.fix[at] = bor(c.ra.fix[at], bits)
    c.ra.occ[at] = bor(c.ra.occ[at], bits)
}

fn lv_call(mut c: A64, i: int, s: int, gap: int, freq: int) {
    let row = c.p.x[i]
    let from = c.c.list.d[row]
    mut j = from
    while j < from + c.c.count.d[row] {
        let to = c.l.dst.d[j]
        lv_ref(c, c.l.src.d[j], s, gap)
        if to >= 0 {
            hint_add(c, c.l.src.d[j], to, freq)
            fix_add(c, to, s, gap * 6)
        }
        j += 1
    }
    let clob = c.c.clob.d[row]
    if (clob & CLOB_UPPER()) != 0 { c.ra.upper.d[s] = bor(c.ra.upper.d[s], gap << 3) }
    mut left = clob & ~CLOB_UPPER()
    while left != 0 {
        fix_add(c, ctz64(left), s, gap << 3)
        left = left & (left - 1)
    }
}

fn lv_ins(mut c: A64, i: int, s: int, k: int, freq: int) {
    let f = c.p.f[i]
    let kind = f >> KIND_SHIFT()
    let gap = 1 << (4 * k)
    if kind == MK_COPY() {
        lv_ref(c, c.p.n[i], s, gap)
        lv_ref(c, c.p.d[i], s, gap << 3)
        copy_add(c, c.p.d[i], c.p.n[i], freq)
        return
    }
    if kind == MK_CALL() { lv_call(c, i, s, gap, freq) }
    else if kind == MK_DEFS() || kind == MK_RET() {
        mut j = c.p.x[i]
        let end = j + c.p.y[i]
        while j < end {
            if kind == MK_DEFS() {
                lv_ref(c, c.l.dst.d[j], s, gap << 3)
                hint_add(c, c.l.dst.d[j], c.l.src.d[j], freq)
                fix_add(c, c.l.src.d[j], s, gap * 7)
            } else {
                lv_ref(c, c.l.src.d[j], s, gap)
                hint_add(c, c.l.src.d[j], c.l.dst.d[j], freq)
            }
            j += 1
        }
        return
    }
    else if kind == MK_LOADN() || kind == MK_STOREN() {
        for q in irange(c.p.x[i], c.p.x[i] + c.p.y[i]) {
            if kind == MK_LOADN() {
                lv_ref(c, c.l.dst.d[q], s, gap << 3)
                hint_add(c, c.l.dst.d[q], c.l.src.d[q], freq)
            } else {
                lv_ref(c, c.l.src.d[q], s, gap)
                hint_add(c, c.l.src.d[q], c.l.dst.d[q], freq)
            }
        }
        // All registers of the group change, those that nobody wants as well
        let group = 32 + (c.p.w[i] & 31)
        for t in irange(0, 4) { fix_add(c, group + t, s, if kind == MK_LOADN() { gap * 7 } else { gap * 6 }) }
    }
    else if kind == MK_TBLN() {
        for q in irange(c.p.x[i], c.p.x[i] + c.p.y[i]) {
            lv_ref(c, c.l.src.d[q], s, gap)
            hint_add(c, c.l.src.d[q], c.l.dst.d[q], freq)
        }
        let group = 32 + ((c.p.w[i] >> 5) & 31)
        let k = ((c.p.w[i] >> 13) & 3) + 1
        for t in irange(0, k) { fix_add(c, group + t, s, gap * 6) }
    }
    else if kind == MK_SWITCH() {
        fix_add(c, 16, s, gap * 6)
        fix_add(c, 17, s, gap * 6)
    }
    if (f & RO_N()) != 0 { lv_ref(c, c.p.n[i], s, gap << 2) }
    if (f & RO_M()) != 0 { lv_ref(c, c.p.m[i], s, gap << 2) }
    if (f & RO_A()) != 0 { lv_ref(c, c.p.a[i], s, gap << 2) }
    if (f & RO_DR()) != 0 { lv_ref(c, c.p.d[i], s, gap << 2) }
    if (f & RO_D()) != 0 { lv_ref(c, c.p.d[i], s, gap << 3) }
    if (f & RO_MW()) != 0 { lv_ref(c, c.p.m[i], s, gap << 3) }
}

fn edge_freq(b: Mb, p: int, s: int) -> int { return if b.sn.d[p] == 1 { b.freq.d[p] } else { b.freq.d[s] } }

// The place of block p among the predecessors of s
fn pred_index(b: Mb, s: int, p: int) -> int {
    mut j = 0
    while b.pred.d[b.pat.d[s] + j] != p { j += 1 }
    return j
}

// Phis of the following blocks read their arguments behind the last instruction of block b
fn lv_edges(mut c: A64, b: int, s: int) {
    mut j = 0
    while j < c.b.sn.d[b] {
        let t = c.b.succ.d[c.b.sat.d[b] + j]
        mut i = c.b.phat.d[t]
        let end = i + c.b.phn.d[t]
        if i < end {
            let at = pred_index(c.b, t, b)
            while i < end {
                let row = c.h.at.d[i] + at
                let code = c.h.arg.d[row]
                if code >= VIRT() {
                    c.lv.argat.d[row] = lv_ref(c, code, s, SPAN_EDGE())
                    copy_add(c, c.h.reg.d[i], code, edge_freq(c.b, b, t))
                }
                i += 1
            }
        }
        j += 1
    }
}

fn lv_scan(mut c: A64) {
    ints_fill(c.lv.phiat, c.h.v.n, 0 - 1)
    ints_fill(c.lv.argat, c.h.arg.n, 0 - 1)
    mut b = 0
    while b < c.b.n {
        mut s = c.b.sp.d[b]
        let end = s + c.b.spn.d[b]
        mut i = c.b.phat.d[b]
        while i < c.b.phat.d[b] + c.b.phn.d[b] {
            let a = at_new(c.ra.t, s, 0, 0)
            c.ra.t.phi.d[a] = i + 1
            c.lv.phiat.d[i] = a
            web_append(c, c.h.reg.d[i] - VIRT(), a)
            i += 1
        }
        while s < end {
            mut k = 0
            while k < c.sp.n.d[s] {
                lv_ins(c, c.sp.at.d[s] + k, s, k, c.b.freq.d[b])
                k += 1
            }
            s += 1
        }
        lv_edges(c, b, end - 1)
        b += 1
    }
}

// ---- lives ------------------------------------------------------------------------------------
fn lv_mask(lo: int, hi: int) -> int { return ((0 - 1) << lo) & lsr64(0 - 1, 63 - hi) }

fn lv_through(mut c: A64, v: int, from: int, to: int) {
    mut s = from
    while s < to {
        web_append(c, v, at_new(c.ra.t, s, 0 - 1, 0))
        s += 1
    }
}

// Blocks between the definitions and the uses of register v: backwards from every block
// that reads it before writing it
fn lv_blocks(mut c: A64, v: int) {
    let me = v + 1
    c.work.n = 0
    mut a = c.ra.w.first.d[v] - 1
    mut block = 0 - 1
    while a >= 0 {
        let b = c.sp.block.d[c.ra.t.span.d[a]]
        if b != block {
            block = b
            c.lv.lref.d[b] = me
            let p = ctz64(c.ra.t.refs.d[a])
            if c.ra.t.phi.d[a] == 0 && (p == 63 || (p & 1) == 0) {
                c.lv.lin.d[b] = me
                ints_push(c.work, b)
            }
        }
        a = c.ra.t.wnext.d[a] - 1
    }
    while c.work.n > 0 {
        let b = ints_pop(c.work)
        mut j = c.b.pat.d[b]
        let end = j + c.b.pn.d[b]
        while j < end {
            let p = c.b.pred.d[j]
            if c.lv.lout.d[p] != me {
                c.lv.lout.d[p] = me
                if c.lv.lref.d[p] != me {
                    c.lv.lin.d[p] = me
                    ints_push(c.work, p)
                    lv_through(c, v, c.b.sp.d[p], c.b.sp.d[p] + c.b.spn.d[p])
                }
            }
            j += 1
        }
    }
}

fn lv_register(mut c: A64, v: int) {
    let end = c.ra.w.last.d[v]
    if end == 0 { return }
    lv_blocks(c, v)
    let me = v + 1
    mut a = c.ra.w.first.d[v] - 1
    mut before = 0 - 1
    while a >= 0 {
        let s = c.ra.t.span.d[a]
        let b = c.sp.block.d[s]
        let nx = if a + 1 == end { 0 - 1 } else { c.ra.t.wnext.d[a] - 1 }
        let from = if before != b { c.b.sp.d[b] } else { s }
        let next = if nx >= 0 { c.ra.t.span.d[nx] } else { 0 - 1 }
        let ends = c.b.sp.d[b] + c.b.spn.d[b]
        let last = next < 0 || next >= ends || next < s
        let refs = c.ra.t.refs.d[a]
        mut lo = 0
        mut hi = 63
        if before != b && c.lv.lin.d[b] != me && c.ra.t.phi.d[a] == 0 { lo = ctz64(refs) }
        if last && c.lv.lout.d[b] != me { hi = if refs == 0 { lo } else { 63 - clz64(refs) } }
        c.ra.t.live.d[a] = lv_mask(lo, hi)
        if before != b && c.lv.lin.d[b] == me { lv_through(c, v, from, s) }
        if !last { lv_through(c, v, s + 1, next) }
        if last && c.lv.lout.d[b] == me { lv_through(c, v, s + 1, ends) }
        before = b
        a = nx
    }
}

// ---- webs ------------------------------------------------------------------------------------------
fn web_of(mut c: A64, r: int) -> int {
    mut v = r - VIRT()
    while c.ra.w.up.d[v] != v {
        c.ra.w.up.d[v] = c.ra.w.up.d[c.ra.w.up.d[v]]
        v = c.ra.w.up.d[v]
    }
    return v
}

// Makes c.lv.mark tell the atoms of web w by span
fn web_hold(mut c: A64, w: int) {
    if c.lv.held == w { return }
    if c.lv.held >= 0 {
        mut a = c.ra.w.first.d[c.lv.held]
        while a != 0 {
            c.lv.mark.d[c.ra.t.span.d[a - 1]] = 0
            a = c.ra.t.wnext.d[a - 1]
        }
    }
    c.lv.held = w
    mut a = c.ra.w.first.d[w]
    while a != 0 {
        c.lv.mark.d[c.ra.t.span.d[a - 1]] = a
        a = c.ra.t.wnext.d[a - 1]
    }
}

fn web_meets(mut c: A64, big: int, small: int) -> bool {
    if c.ra.w.hi.d[small] < c.ra.w.lo.d[big] || c.ra.w.hi.d[big] < c.ra.w.lo.d[small] { return false }
    web_hold(c, big)
    mut a = c.ra.w.first.d[small]
    while a != 0 {
        let o = c.lv.mark.d[c.ra.t.span.d[a - 1]]
        if o != 0 {
            if (c.ra.t.live.d[o - 1] & c.ra.t.live.d[a - 1]) != 0 { return true }
        }
        a = c.ra.t.wnext.d[a - 1]
    }
    return false
}

// Puts two virtual registers into one web unless they are alive at the same time
fn web_join(mut c: A64, x: int, y: int) -> bool {
    let p = web_of(c, x + VIRT())
    let q = web_of(c, y + VIRT())
    if p == q { return true }
    if c.t.kind.d[p] != c.t.kind.d[q] { return false }
    let big = if c.ra.w.n.d[p] >= c.ra.w.n.d[q] { p } else { q }
    let small = p + q - big
    if web_meets(c, big, small) { return false }
    web_hold(c, big)
    mut a = c.ra.w.first.d[small]
    while a != 0 {
        let i = a - 1
        a = c.ra.t.wnext.d[i]
        c.ra.t.wnext.d[i] = 0
        let o = c.lv.mark.d[c.ra.t.span.d[i]] - 1
        if o >= 0 {
            c.ra.t.live.d[o] = bor(c.ra.t.live.d[o], c.ra.t.live.d[i])
            c.ra.t.refs.d[o] = bor(c.ra.t.refs.d[o], c.ra.t.refs.d[i])
            c.ra.t.phi.d[o] = c.ra.t.phi.d[o] + c.ra.t.phi.d[i]
            c.ra.t.sub.d[i] = o + 1
        } else {
            web_append(c, big, i)
            c.lv.mark.d[c.ra.t.span.d[i]] = i + 1
        }
    }
    c.ra.w.up.d[small] = big
    c.ra.w.lo.d[big] = min2(c.ra.w.lo.d[big], c.ra.w.lo.d[small])
    c.ra.w.hi.d[big] = max2(c.ra.w.hi.d[big], c.ra.w.hi.d[small])
    c.ra.w.konst.d[big] = 0
    if c.ra.w.hint.d[small] != 0 {
        if c.ra.w.hint.d[big] == 0 { c.ra.w.hint.d[big] = c.ra.w.hint.d[small] } else { c.ra.h.next.d[c.ra.w.hlast.d[big] - 1] = c.ra.w.hint.d[small] }
        c.ra.w.hlast.d[big] = c.ra.w.hlast.d[small]
    }
    return true
}

// Joins the ends of all copies, those that run most often first; the rest becomes wishes
fn web_join_copies(mut c: A64) {
    let n = c.ra.c.a.n
    ints_fill(c.work, 65, 0)
    mut i = 0
    while i < n {
        c.work.d[clz64(c.ra.c.freq.d[i]) + 1] += 1
        i += 1
    }
    i = 1
    while i < 65 {
        c.work.d[i] += c.work.d[i - 1]
        i += 1
    }
    ints_fill(c.near, n, 0)
    i = 0
    while i < n {
        let b = clz64(c.ra.c.freq.d[i])
        c.near.d[c.work.d[b]] = i
        c.work.d[b] += 1
        i += 1
    }
    i = 0
    while i < n {
        let k = c.near.d[i]
        if !web_join(c, c.ra.c.a.d[k], c.ra.c.b.d[k]) {
            hint_add(c, web_of(c, c.ra.c.a.d[k] + VIRT()) + VIRT(), c.ra.c.b.d[k] + VIRT(), c.ra.c.freq.d[k])
            hint_add(c, web_of(c, c.ra.c.b.d[k] + VIRT()) + VIRT(), c.ra.c.a.d[k] + VIRT(), c.ra.c.freq.d[k])
        }
        i += 1
    }
}

// a, b = b, a % b: when the new value takes the register that the old a leaves, the moves at the
// end of the round form a circle and need one more. So it is told to keep away from the
// registers of all phis that pass on what it replaces
fn web_circles(mut c: A64) {
    mut b = 0
    while b < c.b.n {
        let n = c.b.phn.d[b]
        if n > 1 && n <= 32 {
            mut j = 0
            while j < c.b.pn.d[b] {
                mut i = c.b.phat.d[b]
                let end = i + n
                while i < end {
                    web_circle(c, b, i, j)
                    i += 1
                }
                j += 1
            }
        }
        b += 1
    }
}

// Web of what phi i gets on way j, -1 for constants
fn arg_web(mut c: A64, i: int, j: int) -> int {
    let code = c.h.arg.d[c.h.at.d[i] + j]
    return if code >= VIRT() { web_of(c, code) } else { 0 - 1 }
}

fn web_circle(mut c: A64, b: int, i: int, j: int) {
    let new = arg_web(c, i, j)
    let freq = edge_freq(c.b, c.b.pred.d[c.b.pat.d[b] + j], b)
    mut old = web_of(c, c.h.reg.d[i])
    if new < 0 || new == old { return }
    mut left = c.b.phn.d[b]
    while left > 0 {
        // Which phi gets the old one?
        mut k = c.b.phat.d[b]
        let end = k + c.b.phn.d[b]
        while k < end {
            if arg_web(c, k, j) == old && web_of(c, c.h.reg.d[k]) != old { break }
            k += 1
        }
        if k == end { return }
        old = web_of(c, c.h.reg.d[k])
        if old == new { return }
        hint_add(c, new + VIRT(), old + VIRT(), 0 - freq)
        hint_add(c, old + VIRT(), new + VIRT(), 0 - freq)
        left -= 1
    }
}

// The atom an atom went into
fn at_final(t: Atoms, a: int) -> int {
    mut i = a
    while i >= 0 {
        if t.sub.d[i] == 0 { return i }
        i = t.sub.d[i] - 1
    }
    return i
}

fn lv_build(mut c: A64) {
    let nv = c.t.kind.n
    ints_fill(c.lv.lin, c.b.n, 0)
    ints_fill(c.lv.lout, c.b.n, 0)
    ints_fill(c.lv.lref, c.b.n, 0)
    ints_fill(c.lv.mark, c.sp.cnt, 0)
    c.lv.held = 0 - 1
    lv_scan(c)
    mut v = 0
    while v < nv {
        lv_register(c, v)
        let own = c.t.own.d[v]
        if own > 0 {
            if c.k.kind.d[own - 1] <= KC_ARG() { c.ra.w.konst.d[v] = own }
        }
        mut a = c.ra.w.first.d[v]
        mut lo = 1 << 40
        mut hi = 0 - 1
        while a != 0 {
            lo = min2(lo, c.ra.t.span.d[a - 1])
            hi = max2(hi, c.ra.t.span.d[a - 1])
            a = c.ra.t.wnext.d[a - 1]
        }
        c.ra.w.lo.d[v] = lo
        c.ra.w.hi.d[v] = hi
        v += 1
    }
    web_join_copies(c)
    web_circles(c)
    mut i = 0
    while i < c.lv.phiat.n {
        c.lv.phiat.d[i] = at_final(c.ra.t, c.lv.phiat.d[i])
        i += 1
    }
    i = 0
    while i < c.lv.argat.n {
        c.lv.argat.d[i] = at_final(c.ra.t, c.lv.argat.d[i])
        i += 1
    }
    ints_fill(c.ra.t.sub, c.ra.t.span.n, 0)
}
