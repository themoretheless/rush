// Moves that happen at once: arguments of calls, results, values of phis, and what
// goes from one place to another where the parts of a split life meet.
//
// A place is a number: 0..63 = register, 64 and up = PLACE() + a row of c.frame.width;
// as a source below -1: constant -2 - row; as a destination below 0: -2 - offset in the
// area for arguments on the stack.

// Where the value of a web is while atom a lives
fn xat_place(c: X64, a: int) -> int {
    let p = c.ra.t.piece.d[a]
    let r = c.ra.p.reg.d[p]
    if r >= 0 { return r }
    let w = c.ra.p.web.d[p]
    if c.ra.w.konst.d[w] != 0 { return 0 - 1 - c.ra.w.konst.d[w] }
    return PLACE() + c.ra.w.slot.d[w] - 1
}

fn xbound_row(mut c: X64, dst: int, src: int, ty: int, next: int) -> int {
    ints_push(c.bo.dst, dst)
    ints_push(c.bo.src, src)
    ints_push(c.bo.ty, ty)
    return ints_push(c.bo.next, next) + 1
}

// On the way from block p to block s
fn xbound_edge(mut c: X64, p: int, s: int, dst: int, src: int, ty: int) {
    if c.b.sn.d[p] == 1 {
        c.bo.ends.d[p] = xbound_row(c, dst, src, ty, c.bo.ends.d[p])
    } else {
        let at = c.b.sp.d[s]
        c.bo.start.d[at] = xbound_row(c, dst, src, ty, c.bo.start.d[at])
    }
}

// Is this move needed? Some values are in memory since their definition, constants never are
fn xbound_needed(c: X64, w: int, dst: int, src: int) -> bool {
    return dst != src && dst >= 0 && !(dst >= PLACE() && c.ra.w.early.d[w] == 1)
}

fn xbound_web(mut c: X64, w: int) {
    xweb_hold(c, w)
    let ty = xkind_type(c.t.kind.d[w])
    mut a = c.ra.w.first.d[w]
    while a != 0 {
        let i = a - 1
        a = c.ra.t.wnext.d[i]
        if (c.ra.t.live.d[i] & 1) != 0 && c.ra.t.phi.d[i] == 0 {
            let s = c.ra.t.span.d[i]
            let b = c.sp.block.d[s]
            let dst = xat_place(c, i)
            if s > c.b.sp.d[b] {
                let src = xat_place(c, c.lv.mark.d[s - 1] - 1)
                if xbound_needed(c, w, dst, src) { c.bo.start.d[s] = xbound_row(c, dst, src, ty, c.bo.start.d[s]) }
            } else {
                mut j = 0
                while j < c.b.pn.d[b] {
                    let p = c.b.pred.d[c.b.pat.d[b] + j]
                    let src = xat_place(c, c.lv.mark.d[c.b.sp.d[p] + c.b.spn.d[p] - 1] - 1)
                    if xbound_needed(c, w, dst, src) { xbound_edge(c, p, b, dst, src, ty) }
                    j += 1
                }
            }
        }
    }
}

fn xbound_phis(mut c: X64, b: int) {
    mut i = c.b.phat.d[b]
    let end = i + c.b.phn.d[b]
    while i < end {
        let dst = xat_place(c, c.lv.phiat.d[i])
        let ty = xkind_type(c.t.kind.d[c.h.reg.d[i] - VIRT()])
        mut j = 0
        while j < c.b.pn.d[b] {
            let row = c.h.at.d[i] + j
            mut src = c.h.arg.d[row]
            mut none = false
            if src >= VIRT() { src = xat_place(c, c.lv.argat.d[row]) }
            else if src < NONE() { none = c.k.kind.d[0 - 2 - src] == KC_UNDEF() }
            if src != dst && !none { xbound_edge(c, c.b.pred.d[c.b.pat.d[b] + j], b, dst, src, ty) }
            j += 1
        }
        i += 1
    }
}

fn xbound_build(mut c: X64) {
    c.bo.next.n = 0
    c.bo.dst.n = 0
    c.bo.src.n = 0
    c.bo.ty.n = 0
    ints_fill(c.bo.start, c.sp.cnt, 0)
    ints_fill(c.bo.ends, c.b.n, 0)
    mut w = 0
    while w < c.t.kind.n {
        if c.ra.w.up.d[w] == w && c.ra.w.pieces.d[w] > 1 { xbound_web(c, w) }
        w += 1
    }
    mut b = 0
    while b < c.b.nrir {
        if c.b.phn.d[b] > 0 { xbound_phis(c, b) }
        b += 1
    }
}

// ---- doing it ----------------------------------------------------------------------------------
fn xpar_add(mut c: X64, dst: int, src: int, ty: int) {
    if dst == src && dst >= 0 { return }
    ints_push(c.pa.src, src)
    ints_push(c.pa.ty, ty)
    ints_push(c.pa.dst, dst)
}

fn xpar_rows(mut c: X64, first: int) {
    mut r = first
    while r != 0 {
        xpar_add(c, c.bo.dst.d[r - 1], c.bo.src.d[r - 1], c.bo.ty.d[r - 1])
        r = c.bo.next.d[r - 1]
    }
}

fn xpar_around(mut c: X64, s1: int, b1: int, s2: int, b2: int) {
    c.pa.s1 = s1
    c.pa.b1 = b1
    c.pa.s2 = s2
    c.pa.b2 = b2
}

// A register nobody needs while these moves happen, or -1
fn xpar_spare(mut c: X64, kind: int) -> int {
    mut i = kind * 64
    let end = i + (if kind == 0 { 9 } else { 16 })
    while i < end {
        let r = c.ra.order.d[i]
        let row = r * c.ra.ns
        if (c.ra.occ[row + c.pa.s1] & c.pa.b1) == 0 && (c.ra.occ[row + c.pa.s2] & c.pa.b2) == 0 {
            if c.pa.busy.d[r] == 0 && c.pa.into.d[r] == 0 {
                // Callers have to know that it changes
                c.ra.used = bor(c.ra.used, 1 << r)
                return r
            }
        }
        i += 1
    }
    return 0 - 1
}

// A circle of general registers: every exchange brings one value to its place
fn xpar_exchange(mut c: X64, i: int, first: int) -> bool {
    mut at = i
    while c.pa.src.d[at] != first {
        if c.pa.src.d[at] >= 16 { return false }
        at = c.pa.into.d[c.pa.src.d[at]] - 1
    }
    if first >= 16 { return false }
    at = i
    while c.pa.src.d[at] != first {
        let r = c.pa.src.d[at]
        xe_xchg(c.out.b, c.pa.dst.d[at], r)
        c.pa.dst.d[at] = NONE()
        c.pa.busy.d[r] = 0
        at = c.pa.into.d[r] - 1
        c.pa.into.d[r] = 0 - 1
    }
    c.pa.dst.d[at] = NONE()
    c.pa.busy.d[first] = 0
    c.pa.into.d[first] = 0 - 1
    return true
}

fn xpar_one(mut c: X64, m: Ir, i: int) {
    let src = c.pa.src.d[i]
    let dst = c.pa.dst.d[i]
    xout_move(c, m, dst, src, c.pa.ty.d[i])
    // Written: it keeps its value, so it is no free register for the moves behind (see xpar_run)
    if dst >= 0 { c.pa.into.d[dst] = 0 - 1 }
    c.pa.dst.d[i] = NONE()
    if src >= 0 {
        c.pa.busy.d[src] -= 1
        if c.pa.busy.d[src] == 0 && c.pa.into.d[src] > 0 { ints_push(c.pa.ready, c.pa.into.d[src] - 1) }
    }
}

// Only circles are left: the first value of one is put aside
fn xpar_circle(mut c: X64, m: Ir, i: int) {
    let first = c.pa.dst.d[i]
    let ty = c.pa.ty.d[i]
    if xpar_exchange(c, i, first) { return }
    let aside = xpar_spare(c, if ty > T_I64() { 2 } else { 0 })
    // Moves from memory to memory look for a free register as well
    if aside >= 0 { c.pa.busy.d[aside] = 1 }
    if aside >= 0 { xout_move(c, m, aside, first, ty) } else { xout_aside(c, first, ty, false) }
    mut at = i
    while c.pa.src.d[at] != first {
        let src = c.pa.src.d[at]
        xout_move(c, m, c.pa.dst.d[at], src, c.pa.ty.d[at])
        c.pa.busy.d[src] = 0
        c.pa.dst.d[at] = NONE()
        at = c.pa.into.d[src] - 1
        c.pa.into.d[src] = 0 - 1
    }
    if aside >= 0 { xout_move(c, m, c.pa.dst.d[at], aside, c.pa.ty.d[at]) } else { xout_aside(c, c.pa.dst.d[at], c.pa.ty.d[at], true) }
    if aside >= 0 { c.pa.busy.d[aside] = 0 }
    c.pa.dst.d[at] = NONE()
    c.pa.busy.d[first] = 0
    c.pa.into.d[first] = 0 - 1
}

fn xpar_run(mut c: X64, m: Ir) {
    let n = c.pa.dst.n
    if n == 1 {
        xout_move(c, m, c.pa.dst.d[0], c.pa.src.d[0], c.pa.ty.d[0])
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
    // Constants last: they set nothing free and may xneed registers that others leave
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
        if c.pa.src.d[k] >= 0 { xpar_one(c, m, k) }
    }
    i = 0
    while i < n {
        if c.pa.src.d[i] >= 0 && c.pa.dst.d[i] != NONE() { xpar_circle(c, m, i) }
        i += 1
    }
    i = 0
    while i < n {
        if c.pa.src.d[i] < 0 { xpar_one(c, m, i) }
        i += 1
    }
    ints_fill(c.pa.into, c.pa.into.n, 0)
    c.pa.dst.n = 0
    c.pa.src.n = 0
    c.pa.ty.n = 0
}
