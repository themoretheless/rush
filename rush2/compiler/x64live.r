// Where virtual registers are alive and which of them share a register: a64live.r for x86-64.
// New here: an operand can be needed beyond the write of the result (hold), and operations that
// overwrite their first operand ask for one register for both.

fn xat_new(mut c: X64, s: int, live: int, refs: int) -> int {
    ints_push(c.hold, 0)
    return at_new(c.ra.t, s, live, refs)
}

// Where virtual registers are alive, and which of them can share one register from
// the start (webs): both sides of copies and the arguments of phis.
//
// Time inside a span is a word of 64 bits, four for each of its at most 15 instructions:
//   bit 0  moves in front of the instruction read      bit 2  the instruction reads
//   bit 1  moves in front of the instruction write     bit 3  the instruction writes
// Bit 63 stands for the way to the next block: what a phi takes from here is read there.
// Two values can share a register in a span when their masks have no bit in common.

fn xweb_append(mut c: X64, v: int, a: int) {
    let l = c.ra.w.last.d[v]
    if l == 0 { c.ra.w.first.d[v] = a + 1 } else { c.ra.t.wnext.d[l - 1] = a + 1 }
    c.ra.w.last.d[v] = a + 1
    c.ra.w.n.d[v] += 1
}

// ---- references ---------------------------------------------------------------------------
fn xlv_ref(mut c: X64, r: int, s: int, bits: int) -> int {
    if r < VIRT() { return NONE() }
    let v = r - VIRT()
    let l = c.ra.w.last.d[v] - 1
    if l >= 0 {
        if c.ra.t.span.d[l] == s {
            c.ra.t.refs.d[l] = bor(c.ra.t.refs.d[l], bits)
            return l
        }
    }
    let a = xat_new(c, s, 0, bits)
    xweb_append(c, v, a)
    return a
}

// Reads r, and keeps its register until the result has been written if hold is true
fn xlv_read(mut c: X64, r: int, s: int, gap: int, hold: bool) {
    let a = xlv_ref(c, r, s, gap << 2)
    if hold && a >= 0 { c.hold.d[a] = bor(c.hold.d[a], gap << 3) }
}

fn xhint_add(mut c: X64, r: int, to: int, freq: int) {
    if r < VIRT() || to < 0 { return }
    let v = r - VIRT()
    ints_push(c.ra.h.next, 0)
    ints_push(c.ra.h.freq, freq)
    let h = ints_push(c.ra.h.to, to) + 1
    if c.ra.w.hlast.d[v] == 0 { c.ra.w.hint.d[v] = h } else { c.ra.h.next.d[c.ra.w.hlast.d[v] - 1] = h }
    c.ra.w.hlast.d[v] = h
}

fn xcopy_add(mut c: X64, a: int, b: int, freq: int) {
    if a < VIRT() || b < VIRT() { return }
    ints_push(c.ra.c.a, a - VIRT())
    ints_push(c.ra.c.b, b - VIRT())
    ints_push(c.ra.c.freq, freq)
}

// Register r cannot be used at these places of span s
fn xfix_add(mut c: X64, r: int, s: int, bits: int) {
    let at = r * c.ra.ns + s
    c.ra.fix[at] = bor(c.ra.fix[at], bits)
    c.ra.occ[at] = bor(c.ra.occ[at], bits)
}

fn xlv_call(mut c: X64, i: int, s: int, gap: int, freq: int) {
    let row = c.p.q[i]
    let from = c.c.list.d[row]
    mut j = from
    while j < from + c.c.count.d[row] {
        let to = c.l.dst.d[j]
        xlv_ref(c, c.l.src.d[j], s, gap)
        if to >= 0 {
            xhint_add(c, c.l.src.d[j], to, freq)
            xfix_add(c, to, s, gap * 6)
        }
        j += 1
    }
    // No ymm register is kept, not even by those who keep the xmm registers
    let all = c.sel.wide == 1 && xi_kind(c.p.f[i]) == XK_CALL()
    mut left = if all { bor(c.c.clob.d[row], 0xFFFF << 32) } else { c.c.clob.d[row] }
    while left != 0 {
        xfix_add(c, ctz64(left), s, gap << 3)
        left = left & (left - 1)
    }
}

fn xlv_ins(mut c: X64, i: int, s: int, k: int, freq: int) {
    let f = c.p.f[i]
    let kind = xi_kind(f)
    let gap = 1 << (4 * k)
    let d = c.p.d[i]
    if kind == XK_COPY() {
        xlv_ref(c, c.p.n[i], s, gap)
        xlv_ref(c, d, s, gap << 3)
        xcopy_add(c, d, c.p.n[i], freq)
        return
    }
    if kind == XK_CALL() || kind == XK_FIX() || kind == XK_LOOP() { xlv_call(c, i, s, gap, freq) }
    else if kind == XK_DEFS() || kind == XK_RET() {
        mut j = c.p.x[i]
        let end = j + c.p.y[i]
        while j < end {
            if kind == XK_DEFS() {
                xlv_ref(c, c.l.dst.d[j], s, gap << 3)
                xhint_add(c, c.l.dst.d[j], c.l.src.d[j], freq)
                xfix_add(c, c.l.src.d[j], s, gap * 7)
            } else {
                xlv_ref(c, c.l.src.d[j], s, gap)
                xhint_add(c, c.l.src.d[j], c.l.dst.d[j], freq)
            }
            j += 1
        }
        return
    }
    let tie = (f & XR_TIE()) != 0
    let swap = (f & XR_SWAP()) != 0 || kind == XK_CMOV()
    let mem = (f & XR_MEM()) != 0
    let late = (f & XR_LATE()) != 0 || (tie && mem && !swap)
    if (f & XR_N()) != 0 { xlv_read(c, c.p.n[i], s, gap, (f & XR_NLATE()) != 0) }
    if (f & XR_M()) != 0 || mem { xlv_read(c, c.p.m[i], s, gap, late) }
    if mem { xlv_read(c, c.p.i[i], s, gap, late) }
    if (f & XR_A()) != 0 { xlv_read(c, c.p.a[i], s, gap, tie) }
    if (f & XR_D()) != 0 { xlv_ref(c, d, s, gap << 3) }
    if (f & XR_AW()) != 0 { xlv_ref(c, c.p.a[i], s, gap << 3) }
    // One register for the result and an operand saves a move
    let fma = kind == XK_FMA()
    // The number that is added first: in loops it is the sum
    if fma { xcopy_add(c, d, c.p.a[i], freq) }
    if tie || fma || kind == XK_ADDI() || kind == XK_SHI() || kind == XK_BSWAP() { xcopy_add(c, d, c.p.n[i], freq) }
    if ((tie && swap) || fma) && !mem { xcopy_add(c, d, c.p.m[i], freq) }
    if kind == XK_LEA() && c.p.k[i] == 0 && c.p.x[i] == 0 && c.p.i[i] >= 0 {
        xcopy_add(c, d, c.p.m[i], freq)
        xcopy_add(c, d, c.p.i[i], freq)
    }
}

// Phis of the following blocks read their arguments behind the last instruction of block b
fn xlv_edges(mut c: X64, b: int, s: int) {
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
                    c.lv.argat.d[row] = xlv_ref(c, code, s, SPAN_EDGE())
                    xcopy_add(c, c.h.reg.d[i], code, edge_freq(c.b, b, t))
                }
                i += 1
            }
        }
        j += 1
    }
}

fn xlv_scan(mut c: X64) {
    ints_fill(c.lv.phiat, c.h.v.n, 0 - 1)
    ints_fill(c.lv.argat, c.h.arg.n, 0 - 1)
    mut b = 0
    while b < c.b.n {
        mut s = c.b.sp.d[b]
        let end = s + c.b.spn.d[b]
        mut i = c.b.phat.d[b]
        while i < c.b.phat.d[b] + c.b.phn.d[b] {
            let a = xat_new(c, s, 0, 0)
            c.ra.t.phi.d[a] = i + 1
            c.lv.phiat.d[i] = a
            xweb_append(c, c.h.reg.d[i] - VIRT(), a)
            i += 1
        }
        while s < end {
            mut k = 0
            while k < c.sp.n.d[s] {
                xlv_ins(c, c.sp.at.d[s] + k, s, k, c.b.freq.d[b])
                k += 1
            }
            s += 1
        }
        xlv_edges(c, b, end - 1)
        b += 1
    }
}

fn xlv_through(mut c: X64, v: int, from: int, to: int) {
    mut s = from
    while s < to {
        xweb_append(c, v, xat_new(c, s, 0 - 1, 0))
        s += 1
    }
}

// Blocks between the definitions and the uses of register v: backwards from every block
// that reads it before writing it
fn xlv_blocks(mut c: X64, v: int) {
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
                    xlv_through(c, v, c.b.sp.d[p], c.b.sp.d[p] + c.b.spn.d[p])
                }
            }
            j += 1
        }
    }
}

fn xlv_register(mut c: X64, v: int) {
    let end = c.ra.w.last.d[v]
    if end == 0 { return }
    xlv_blocks(c, v)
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
        let held = bor(refs, c.hold.d[a])
        mut lo = 0
        mut hi = 63
        if before != b && c.lv.lin.d[b] != me && c.ra.t.phi.d[a] == 0 { lo = ctz64(refs) }
        if last && c.lv.lout.d[b] != me { hi = if refs == 0 { lo } else { 63 - clz64(held) } }
        c.ra.t.live.d[a] = lv_mask(lo, hi)
        if before != b && c.lv.lin.d[b] == me { xlv_through(c, v, from, s) }
        if !last { xlv_through(c, v, s + 1, next) }
        if last && c.lv.lout.d[b] == me { xlv_through(c, v, s + 1, ends) }
        before = b
        a = nx
    }
}

// ---- webs ------------------------------------------------------------------------------------------
fn xweb_of(mut c: X64, r: int) -> int {
    mut v = r - VIRT()
    while c.ra.w.up.d[v] != v {
        c.ra.w.up.d[v] = c.ra.w.up.d[c.ra.w.up.d[v]]
        v = c.ra.w.up.d[v]
    }
    return v
}

// Makes c.lv.mark tell the atoms of web w by span
fn xweb_hold(mut c: X64, w: int) {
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

fn xweb_meets(mut c: X64, big: int, small: int) -> bool {
    if c.ra.w.hi.d[small] < c.ra.w.lo.d[big] || c.ra.w.hi.d[big] < c.ra.w.lo.d[small] { return false }
    xweb_hold(c, big)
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
fn xweb_join(mut c: X64, x: int, y: int) -> bool {
    let p = xweb_of(c, x + VIRT())
    let q = xweb_of(c, y + VIRT())
    if p == q { return true }
    if c.t.kind.d[p] != c.t.kind.d[q] { return false }
    let big = if c.ra.w.n.d[p] >= c.ra.w.n.d[q] { p } else { q }
    let small = p + q - big
    if xweb_meets(c, big, small) { return false }
    xweb_hold(c, big)
    mut a = c.ra.w.first.d[small]
    while a != 0 {
        let i = a - 1
        a = c.ra.t.wnext.d[i]
        c.ra.t.wnext.d[i] = 0
        let o = c.lv.mark.d[c.ra.t.span.d[i]] - 1
        if o >= 0 {
            c.ra.t.live.d[o] = bor(c.ra.t.live.d[o], c.ra.t.live.d[i])
            c.ra.t.refs.d[o] = bor(c.ra.t.refs.d[o], c.ra.t.refs.d[i])
            c.hold.d[o] = bor(c.hold.d[o], c.hold.d[i])
            c.ra.t.phi.d[o] = c.ra.t.phi.d[o] + c.ra.t.phi.d[i]
            c.ra.t.sub.d[i] = o + 1
        } else {
            xweb_append(c, big, i)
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
fn xweb_join_copies(mut c: X64) {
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
        if !xweb_join(c, c.ra.c.a.d[k], c.ra.c.b.d[k]) {
            xhint_add(c, xweb_of(c, c.ra.c.a.d[k] + VIRT()) + VIRT(), c.ra.c.b.d[k] + VIRT(), c.ra.c.freq.d[k])
            xhint_add(c, xweb_of(c, c.ra.c.b.d[k] + VIRT()) + VIRT(), c.ra.c.a.d[k] + VIRT(), c.ra.c.freq.d[k])
        }
        i += 1
    }
}

fn xlv_build(mut c: X64) {
    let nv = c.t.kind.n
    ints_fill(c.lv.lin, c.b.n, 0)
    ints_fill(c.lv.lout, c.b.n, 0)
    ints_fill(c.lv.lref, c.b.n, 0)
    ints_fill(c.lv.mark, c.sp.cnt, 0)
    c.lv.held = 0 - 1
    xlv_scan(c)
    mut v = 0
    while v < nv {
        xlv_register(c, v)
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
    xweb_join_copies(c)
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
