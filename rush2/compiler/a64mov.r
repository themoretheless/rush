// Moves that happen at once: arguments of calls, results, values of phis, and what
// goes from one place to another where the parts of a split life meet.
//
// A place is a number: 0..63 = register, 64 and up = PLACE() + a row of c.frame.width;
// as a source below -1: constant -2 - row; as a destination below 0: -2 - offset in the
// area for arguments on the stack.

fn PLACE() -> int { return 64 }

struct Par {
    dst: Ints, src: Ints, ty: Ints,
    busy: Ints,                         // by place: how many moves still read it
    into: Ints,                         // by place: move + 1 that writes it, -1 = one of this group has written it, so it is not free any more
    wrote: Ints,                        // places with -1 in `into`
    ready: Ints,
    // Where to look for a free v register: two spans with the bits that matter there
    s1: int, b1: int, s2: int, b2: int
}

// Moves between spans and on the ways between blocks
struct Bounds {
    next: Ints, dst: Ints, src: Ints, ty: Ints,
    start: Ints,                        // by span: first row + 1
    ends: Ints,                         // by block
    early: Ints                         // by block: in front of the branch at its end
}

fn moves_new() -> Par {
    return Par { dst: ints_new(64), src: ints_new(64), ty: ints_new(64), busy: ints_new(128), into: ints_new(128), wrote: ints_new(64), ready: ints_new(64), s1: 0, b1: 0, s2: 0, b2: 0 }
}

// Type of a move that keeps everything a register of this kind holds
fn kind_type(kind: int) -> int { return if kind == 0 { T_I64() } else if kind == 1 { T_F64() } else { T_V() } }

// Where the value of a web is while atom a lives
fn at_place(c: A64, a: int) -> int {
    let p = c.ra.t.piece.d[a]
    let r = c.ra.p.reg.d[p]
    if r >= 0 { return r }
    let w = c.ra.p.web.d[p]
    if c.ra.w.konst.d[w] != 0 { return 0 - 1 - c.ra.w.konst.d[w] }
    return PLACE() + c.ra.w.slot.d[w] - 1
}

fn bound_row(mut c: A64, dst: int, src: int, ty: int, next: int) -> int {
    ints_push(c.bo.dst, dst)
    ints_push(c.bo.src, src)
    ints_push(c.bo.ty, ty)
    return ints_push(c.bo.next, next) + 1
}

// On the way from block p to block s
fn bound_edge(mut c: A64, p: int, s: int, dst: int, src: int, ty: int) {
    if c.b.sn.d[p] == 1 {
        c.bo.ends.d[p] = bound_row(c, dst, src, ty, c.bo.ends.d[p])
    } else {
        let at = c.b.sp.d[s]
        c.bo.start.d[at] = bound_row(c, dst, src, ty, c.bo.start.d[at])
    }
}

// Is this move needed? Some values are in memory since their definition, constants never are
fn bound_needed(c: A64, w: int, dst: int, src: int) -> bool {
    return dst != src && dst >= 0 && !(dst >= PLACE() && c.ra.w.early.d[w] == 1)
}

fn bound_web(mut c: A64, w: int) {
    web_hold(c, w)
    let ty = kind_type(c.t.kind.d[w])
    mut a = c.ra.w.first.d[w]
    while a != 0 {
        let i = a - 1
        a = c.ra.t.wnext.d[i]
        if (c.ra.t.live.d[i] & 1) != 0 && c.ra.t.phi.d[i] == 0 {
            let s = c.ra.t.span.d[i]
            let b = c.sp.block.d[s]
            let dst = at_place(c, i)
            if s > c.b.sp.d[b] {
                let src = at_place(c, c.lv.mark.d[s - 1] - 1)
                if bound_needed(c, w, dst, src) { c.bo.start.d[s] = bound_row(c, dst, src, ty, c.bo.start.d[s]) }
            } else {
                mut j = 0
                while j < c.b.pn.d[b] {
                    let p = c.b.pred.d[c.b.pat.d[b] + j]
                    let src = at_place(c, c.lv.mark.d[c.b.sp.d[p] + c.b.spn.d[p] - 1] - 1)
                    if bound_needed(c, w, dst, src) { bound_edge(c, p, b, dst, src, ty) }
                    j += 1
                }
            }
        }
    }
}

fn bound_phis(mut c: A64, b: int) {
    mut i = c.b.phat.d[b]
    let end = i + c.b.phn.d[b]
    while i < end {
        let dst = at_place(c, c.lv.phiat.d[i])
        let ty = kind_type(c.t.kind.d[c.h.reg.d[i] - VIRT()])
        mut j = 0
        while j < c.b.pn.d[b] {
            let row = c.h.at.d[i] + j
            mut src = c.h.arg.d[row]
            mut none = false
            if src >= VIRT() { src = at_place(c, c.lv.argat.d[row]) }
            else if src < NONE() { none = c.k.kind.d[0 - 2 - src] == KC_UNDEF() }
            if src != dst && !none { bound_edge(c, c.b.pred.d[c.b.pat.d[b] + j], b, dst, src, ty) }
            j += 1
        }
        i += 1
    }
}

fn bound_build(mut c: A64) {
    c.bo.next.n = 0
    c.bo.dst.n = 0
    c.bo.src.n = 0
    c.bo.ty.n = 0
    ints_fill(c.bo.start, c.sp.cnt, 0)
    ints_fill(c.bo.ends, c.b.n, 0)
    mut w = 0
    while w < c.t.kind.n {
        if c.ra.w.up.d[w] == w && c.ra.w.pieces.d[w] > 1 { bound_web(c, w) }
        w += 1
    }
    mut b = 0
    while b < c.b.nrir {
        if c.b.phn.d[b] > 0 { bound_phis(c, b) }
        b += 1
    }
}

// ---- doing it ----------------------------------------------------------------------------------
fn par_add(mut c: A64, dst: int, src: int, ty: int) {
    if dst == src && dst >= 0 { return }
    ints_push(c.pa.src, src)
    ints_push(c.pa.ty, ty)
    ints_push(c.pa.dst, dst)
}

fn par_rows(mut c: A64, first: int) {
    mut r = first
    while r != 0 {
        par_add(c, c.bo.dst.d[r - 1], c.bo.src.d[r - 1], c.bo.ty.d[r - 1])
        r = c.bo.next.d[r - 1]
    }
}

fn par_around(mut c: A64, s1: int, b1: int, s2: int, b2: int) {
    c.pa.s1 = s1
    c.pa.b1 = b1
    c.pa.s2 = s2
    c.pa.b2 = b2
}

// A v register nobody needs while these moves happen, or -1
fn par_spare(c: A64) -> int {
    mut i = 64
    while i < 64 + 24 {
        let r = c.ra.order.d[i]
        let row = r * c.ra.ns
        if (c.ra.occ[row + c.pa.s1] & c.pa.b1) == 0 && (c.ra.occ[row + c.pa.s2] & c.pa.b2) == 0 {
            if c.pa.busy.d[r] == 0 && c.pa.into.d[r] == 0 { return r }
        }
        i += 1
    }
    return 0 - 1
}

// The place holds what it was meant to get: whoever looks for a free register has to pass it by
fn par_wrote(mut c: A64, place: int) {
    c.pa.into.d[place] = 0 - 1
    ints_push(c.pa.wrote, place)
}

fn par_one(mut c: A64, m: Ir, i: int) {
    let src = c.pa.src.d[i]
    let dst = c.pa.dst.d[i]
    out_move(c, m, dst, src, c.pa.ty.d[i])
    if dst >= 0 { par_wrote(c, dst) }
    c.pa.dst.d[i] = NONE()
    if src >= 0 {
        c.pa.busy.d[src] -= 1
        if c.pa.busy.d[src] == 0 && c.pa.into.d[src] > 0 { ints_push(c.pa.ready, c.pa.into.d[src] - 1) }
    }
}

// Only circles are left: the first value of one is put aside
fn par_circle(mut c: A64, m: Ir, i: int) {
    let first = c.pa.dst.d[i]
    let ty = c.pa.ty.d[i]
    mut aside = 17
    if ty > T_I64() {
        aside = par_spare(c)
        // Callers have to know that it changes
        if aside >= 0 { c.ra.used = bor(c.ra.used, 1 << aside) }
    }
    if aside >= 0 { out_move(c, m, aside, first, ty) } else { out_aside(c, first, ty, false) }
    mut at = i
    while c.pa.src.d[at] != first {
        let src = c.pa.src.d[at]
        out_move(c, m, c.pa.dst.d[at], src, c.pa.ty.d[at])
        c.pa.busy.d[src] = 0
        c.pa.dst.d[at] = NONE()
        at = c.pa.into.d[src] - 1
        par_wrote(c, src)
    }
    if aside >= 0 { out_move(c, m, c.pa.dst.d[at], aside, c.pa.ty.d[at]) } else { out_aside(c, c.pa.dst.d[at], c.pa.ty.d[at], true) }
    c.pa.dst.d[at] = NONE()
    c.pa.busy.d[first] = 0
    par_wrote(c, first)
}

fn par_run(mut c: A64, m: Ir) {
    let n = c.pa.dst.n
    if n == 1 {
        out_move(c, m, c.pa.dst.d[0], c.pa.src.d[0], c.pa.ty.d[0])
        c.pa.dst.n = 0
        c.pa.src.n = 0
        c.pa.ty.n = 0
        return
    }
    ints_fill_up(c.pa.busy, PLACE() + c.frame.width.n)
    ints_fill_up(c.pa.into, PLACE() + c.frame.width.n)
    mut i = 0
    while i < n {
        if c.pa.src.d[i] >= 0 { c.pa.busy.d[c.pa.src.d[i]] += 1 }
        if c.pa.dst.d[i] >= 0 { c.pa.into.d[c.pa.dst.d[i]] = i + 1 }
        i += 1
    }
    // Constants last: they set nothing free and may need registers that others leave
    c.pa.ready.n = 0
    i = n - 1
    while i >= 0 {
        if c.pa.src.d[i] >= 0 {
            if c.pa.dst.d[i] < 0 { ints_push(c.pa.ready, i) }
            else if c.pa.busy.d[c.pa.dst.d[i]] == 0 { ints_push(c.pa.ready, i) }
        }
        i -= 1
    }
    while c.pa.ready.n > 0 {
        let k = ints_pop(c.pa.ready)
        // A constant that became ready waits for the last round
        if c.pa.src.d[k] >= 0 { par_one(c, m, k) }
    }
    i = 0
    while i < n {
        if c.pa.src.d[i] >= 0 && c.pa.dst.d[i] != NONE() { par_circle(c, m, i) }
        i += 1
    }
    i = 0
    while i < n {
        if c.pa.src.d[i] < 0 { par_one(c, m, i) }
        i += 1
    }
    for w in irange(0, c.pa.wrote.n) { c.pa.into.d[c.pa.wrote.d[w]] = 0 }
    c.pa.wrote.n = 0
    c.pa.dst.n = 0
    c.pa.src.n = 0
    c.pa.ty.n = 0
}
