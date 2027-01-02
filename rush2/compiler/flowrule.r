// The solver of the memory trace, second part: the rules. Contract: docs/flow.md, section 4
//
// f.gt.m holds the decisions: MH_BITS until a rule finds that a get has to be a copy. Decisions only grow, so the rounds end.
// A get whose source is dead afterwards hands the memory on (a move), every other one makes an alias. Which of both it is follows from
// the lists of flowset.r and is not stored. An alias may stand anywhere, in a container too, as long as nobody changes what it sees.

// ---- paths ----------------------------------------------------------------------------------------------------------------------
// Is q the path p itself or above it?
fn path_has(t: Mt, p: int, q: int) -> bool {
    if q == 0 { return true }
    mut x = p
    let n = t.pa.depth.d[q]
    while t.pa.depth.d[x] > n { x = t.pa.up.d[x] }
    return x == q
}
// Path r, which begins with `from`, with `to` in its stead
fn path_move(mut t: Mt, r: int, from: int, to: int) -> int {
    if r == from { return to }
    if from == 0 { return path_join(t.pa, to, r) }
    return path_step(t.pa, path_move(t, t.pa.up.d[r], from, to), t.pa.step.d[r])
}

// Does a value stored at d belong to what happens at r? l = 0: bits at r change, 1: something at or below r, 2: the container at r with
// its buffer. 0 = no, 1 = d is r or above it, 2 = d is below r
fn fl_rel(t: Mt, d: int, r: int, l: int) -> int {
    if path_has(t, r, d) {
        if l != 0 || t.pa.el.d[r] > t.pa.el.d[d] { return 1 }
        return 0
    }
    if l == 0 { return 0 }
    if path_has(t, d, r) { if l == 1 || t.pa.el.d[d] == t.pa.el.d[r] { return 2 } }
    return 0
}

// ---- rule M: who owns the memory ------------------------------------------------------------------------------------------------------------
// The get hands on what its source has: nobody uses the source afterwards
fn fl_free(t: Mt, f: FlState, g: int) -> bool {
    let fl = f.gt.f.d[g]
    if (fl & TR_OO()) == 0 { return false }
    let s = f.gt.s.d[g]
    if f.vr.k.d[f.nd.v.d[s]] == MK_STATIC() { return false }
    if (fl & FG_FIX()) != 0 && (fl & FG_ONCE()) == 0 { return false }
    if (fl & FG_OUT()) != 0 { return true }
    if f.gt.dead.d[g] == 0 { return false }
    return true
}

// The value left its source with get g: a move, or the resource in it moved and its memory was copied. An argument has left when the callee
// takes it or hands it on. What is reached by its address stays where it is, until it is moved from there
fn fl_left(t: Mt, f: FlState, g: int) -> bool {
    if f.gt.m.d[g] != 0 && (f.gt.f.d[g] & FG_RES()) == 0 { return false }
    if !fl_free(t, f, g) { return false }
    let v = f.nd.v.d[f.gt.d.d[g]]
    if v >= f.vn && (f.gt.f.d[g] & (FG_NEED() + FG_TAKE())) == 0 {
        if f.gt.pt.d[g] < 0 || fl_off(f, FX_LEFT()) { return true }
        for i in irange(f.gt.sf.d[g], f.gt.sf.d[g] + f.gt.sn.d[g]) { if fl_free(t, f, f.li.d[i]) { return true } }
        return false
    }
    return v >= f.vn || (f.gt.f.d[g] & FG_ADDR()) == 0
}

// Variable from which op o takes, or which it changes
fn fl_var(f: FlState, o: int) -> int {
    if f.op.k.d[o] == FO_GET() { return f.nd.v.d[f.gt.s.d[f.op.g.d[o]]] }
    return f.nd.v.d[f.op.n.d[o]]
}

fn rw_push(mut f: FlState, o: int, r: int, l: int, g: int, b: int) -> int {
    ints_push(f.rw.o, o)
    ints_push(f.rw.r, r)
    ints_push(f.rw.l, l)
    ints_push(f.rw.g, g)
    return ints_push(f.rw.b, b)
}

// The places through which the memory at path r of the variable of op o came there: rows in f.rw, each with the get that handed it on.
// strict = 1: answers the first row that shows that the variable does not own it, -1 when it does. strict = 0: follows only gets that hand on.
// -2 = too many rows
fn fl_walk(mut t: Mt, mut f: FlState, o0: int, r0: int, l0: int, strict: int) -> int {
    f.rw.stamp += 1
    f.rw.o.n = 0 ; f.rw.r.n = 0 ; f.rw.l.n = 0 ; f.rw.g.n = 0 ; f.rw.b.n = 0
    rw_push(f, o0, r0, l0, 0 - 1, 0 - 1)
    mut i = 0
    while i < f.rw.o.n {
        if i > 2000 { return 0 - 2 }
        let o = f.rw.o.d[i]
        let r = f.rw.r.d[i]
        let l = f.rw.l.d[i]
        let x = fl_var(f, o)
        let k = f.vr.k.d[x]
        if strict == 1 && (k == MK_STATIC() || k == MK_READ() && f.vr.own.d[x] == 0) { return i }
        for j in irange(f.op.bf.d[o], f.op.bf.d[o] + f.op.bn.d[o]) {
            let g = f.li.d[j]
            let fl = f.gt.f.d[g]
            if f.gt.m.d[g] != 0 || (fl & (TR_OO() + TR_VO())) == 0 { continue }
            let d = f.nd.p.d[f.gt.d.d[g]]
            let how = fl_rel(t, d, r, l)
            if how == 0 { continue }
            mut to = f.nd.p.d[f.gt.s.d[g]]
            mut l2 = l
            if (fl & (FG_LD() + FG_LS())) != 0 { l2 = 1 } else if how == 1 { to = path_move(t, r, d, to) }
            if t.pa.step.d[to] == PS_BELOW() {
                to = t.pa.up.d[to]
                l2 = 1
            }
            if !fl_free(t, f, g) {
                if strict == 1 { return rw_push(f, f.gt.op.d[g], to, l2, g, i) }
                continue
            }
            if f.gt.vis.d[g] == f.rw.stamp && f.gt.vp.d[g] == to * 4 + l2 { continue }
            f.gt.vis.d[g] = f.rw.stamp
            f.gt.vp.d[g] = to * 4 + l2
            rw_push(f, f.gt.op.d[g], to, l2, g, i)
        }
        i += 1
    }
    return 0 - 1
}

fn fl_copy_why(mut f: FlState, g: int, how: int, kind: int, cause: int) {
    if f.gt.m.d[g] >= how { return }
    f.gt.m.d[g] = how
    if f.gt.wk.d[g] == 0 && kind != 0 { f.gt.wk.d[g] = kind ; f.gt.we.d[g] = cause }
    f.version += 1
}
fn fl_copy(mut f: FlState, g: int, how: int) { fl_copy_why(f, g, how, 0, 0 - 1) }
fn fl_can(f: FlState, g: int) -> bool { return f.gt.pt.d[g] >= 0 && (f.gt.f.d[g] & FG_RES()) == 0 }

// What a copy costs: first how often it happens, then its size: a structure of which only a part is wanted, a text
fn fl_cost(f: FlState, g: int, more: int) -> int { return f.gt.dep.d[g] * 1000 + more * 2 + (if (f.gt.f.d[g] & FG_FLAT()) != 0 { 0 } else { 1 }) }

// Op o needs memory that nobody else owns. 1 = a decision was changed
fn fl_need(mut t: Mt, mut f: FlState, o: int) -> int {
    if fl_off(f, FX_NEED()) { return 0 }
    let me = f.op.g.d[o]
    mut r = f.nd.p.d[f.op.n.d[o]]
    mut l = f.op.f.d[o] & FF_LOOSE()
    if me >= 0 {
        if f.gt.m.d[me] != 0 || (f.gt.f.d[me] & (TR_OO() + TR_VO())) == 0 { return 0 }
        if !fl_free(t, f, me) {
            if fl_can(f, me) {
                fl_copy_why(f, me, MH_COPY(), FC_NEED(), f.op.ev.d[o])
                return 1
            }
            // A resource cannot be copied. A read parameter that is not used again is handed over by its owner
            let from = f.nd.v.d[f.gt.s.d[me]]
            if f.vr.k.d[from] == MK_READ() && f.vr.own.d[from] == 0 && f.closed == 0 {
                f.vr.own.d[from] = 1
                f.version += 1
                if fl_free(t, f, me) { return 1 }
                f.vr.own.d[from] = 0
                f.version += 1
            }
            return 0                            // rule M, see fl_moved
        }
        r = f.nd.p.d[f.gt.s.d[me]]
        l = 1
    } else if f.op.k.d[o] == FO_APPEND() && l == 0 { l = 2 }
    let row = fl_walk(t, f, o, r, l, 1)
    if row == 0 - 1 { return 0 }
    mut at = if row < 0 { f.rw.o.n - 1 } else { row }
    // A read parameter that is not used again: its owner hands it over, if it goes on as a whole or if a copy would be expensive
    let x = fl_var(f, f.rw.o.d[at])
    let last = if f.rw.g.d[at] >= 0 { f.rw.g.d[at] } else { me }
    if row >= 0 && f.vr.k.d[x] == MK_READ() && last >= 0 && f.vr.own.d[x] == 0 && f.closed == 0 {
        if fl_free(t, f, last) && (f.nd.p.d[f.gt.s.d[last]] == 0 || (f.gt.f.d[last] & FG_FLAT()) == 0) {
            f.vr.own.d[x] = 1
            f.version += 1
            return 1
        }
    }
    mut best = 0 - 1
    mut cost = 1000000000
    while at >= 0 {
        let g = f.rw.g.d[at]
        if g >= 0 {
            let c = fl_cost(f, g, max2(0, t.pa.depth.d[f.rw.r.d[at]] - t.pa.depth.d[f.nd.p.d[f.gt.s.d[g]]]))
            if fl_can(f, g) && c <= cost { best = g ; cost = c }
        }
        at = f.rw.b.d[at]
    }
    if me >= 0 { if fl_can(f, me) && fl_cost(f, me, 0) <= cost { best = me } }
    if best < 0 { return if row < 0 { fl_all(f) } else { 0 } }
    fl_copy_why(f, best, MH_COPY(), FC_NEED(), f.op.ev.d[o])
    return 1
}

// ---- who else sees the memory ---------------------------------------------------------------------------------------------------------------
fn hold_push(mut f: FlState, g: int, form: int, path: int, low: int, up: int, at: int, addr: int) {
    // The same holder again counts only when it sees something else. Rows of one search begin at f.st.d[0]
    if f.gt.vis.d[g] == f.rw.stamp {
        for i in irange(f.st.d[0], f.ho.g.n) {
            if f.ho.g.d[i] == g && f.ho.form.d[i] == form && f.ho.path.d[i] == path && f.ho.low.d[i] == low && f.ho.at.d[i] == at && f.ho.addr.d[i] == addr { return }
        }
    }
    f.gt.vis.d[g] = f.rw.stamp
    ints_push(f.ho.g, g)
    ints_push(f.ho.form, form)
    ints_push(f.ho.path, path)
    ints_push(f.ho.low, low)
    ints_push(f.ho.up, up)
    ints_push(f.ho.at, at)
    ints_push(f.ho.addr, addr)
}

// Everything that refers to memory because of the alias made by get g: rows f.gt.hf .. + f.gt.hn of f.ho; paths are seen from the source
// of g. hn = -1: too many
fn fl_holders(mut t: Mt, mut f: FlState, g: int) {
    if f.gt.hv.d[g] == f.version { return }
    if f.ho.g.n > 1000000 {
        f.ho.g.n = 0 ; f.ho.form.n = 0 ; f.ho.path.n = 0 ; f.ho.low.n = 0 ; f.ho.up.n = 0 ; f.ho.at.n = 0 ; f.ho.addr.n = 0
        f.version += 1
    }
    f.gt.hv.d[g] = f.version
    f.gt.hf.d[g] = f.ho.g.n
    f.gt.hn.d[g] = hold_from(t, f, g, TR_OO() + TR_OV())
}

// The rows for get g, beginning with what its transitions `start` bring; gives their number, -1 = too many
fn hold_from(mut t: Mt, mut f: FlState, g: int, start: int) -> int {
    let base = f.ho.g.n
    f.rw.stamp += 1
    f.st.n = 0
    ints_push(f.st, base)
    let fl0 = f.gt.f.d[g]
    let s0 = f.nd.p.d[f.gt.s.d[g]]
    let d0 = f.nd.p.d[f.gt.d.d[g]]
    let low = b2i((fl0 & (FG_LS() + FG_LD())) != 0)
    let has = fl_links(f, g) & start
    let up = if (start & TR_OO()) != 0 { 0 - 1 } else { 0 - 2 }
    if (has & (TR_OO() + TR_VO())) != 0 { hold_push(f, g, 1, s0, low, up, d0, b2i((fl0 & FG_ADDR()) != 0)) }
    if (has & (TR_OV() + TR_VV())) != 0 { hold_push(f, g, 2, s0, low, up, d0, 0) }
    mut i = base
    while i < f.ho.g.n && i - base < 3000 {
        let h0 = f.ho.g.d[i]
        for j in irange(f.gt.sf.d[h0], f.gt.sf.d[h0] + f.gt.sn.d[h0]) { fl_pass(t, f, i, f.li.d[j]) }
        i += 1
    }
    return if i < f.ho.g.n { 0 - 1 } else { f.ho.g.n - base }
}

// What row i of the holders has goes on through get h
fn fl_pass(mut t: Mt, mut f: FlState, i: int, h: int) {
    let m = f.gt.m.d[h]
    if m == MH_DEEP() { return }
    let fl = f.gt.f.d[h]
    if m == MH_COPY() && fl_off(f, FX_DEEP()) { return }
    let tr = if m == MH_COPY() { fl & TR_VV() } else { fl & 15 }
    let form = f.ho.form.d[i]
    let as_own = (form == 1 && (tr & TR_OO()) != 0) || (form == 2 && (tr & TR_VO()) != 0)
    let as_view = (form == 1 && (tr & TR_OV()) != 0) || (form == 2 && (tr & TR_VV()) != 0)
    if !as_own && !as_view { return }
    let s = f.nd.p.d[f.gt.s.d[h]]
    let d = f.nd.p.d[f.gt.d.d[h]]
    let has = f.ho.at.d[i]
    mut path = f.ho.path.d[i]
    mut low = f.ho.low.d[i]
    mut keeps = d
    if path_has(t, has, s) {
        if (fl & (TR_OV() + TR_VO() + FG_LD() + FG_LS())) == 0 { keeps = path_move(t, has, s, d) }
    } else if path_has(t, s, has) {
        if form == 1 && low == 0 { path = path_move(t, s, has, path) }
    } else { return }
    if (fl & (FG_LD() + FG_LS())) != 0 { low = 1 }
    if t.pa.step.d[path] == PS_BELOW() {
        path = t.pa.up.d[path]
        low = 1
    }
    if t.pa.step.d[keeps] == PS_BELOW() { keeps = t.pa.up.d[keeps] }
    if as_own { hold_push(f, h, 1, path, low, i, keeps, b2i((fl & FG_ADDR()) != 0 && form == 1)) }
    if as_view { hold_push(f, h, 2, path, low, i, keeps, 0) }
}

// Is what row i keeps valid, and read after op o? A return: does the caller get it? The result may refer to what a `mut` parameter had from
// the beginning, a fact tells it; made = 1: the memory was made here, so the caller would not know
fn fl_alive(t: Mt, f: FlState, i: int, o: int, made: int) -> bool {
    let at = f.op.snap.d[o]
    let g = f.ho.g.d[i]
    if !bit_at(f.sn, at, f.gt.c.d[g]) { return false }
    let v = f.nd.v.d[f.gt.d.d[g]]
    if f.op.k.d[o] == FO_RET() {
        let k = f.vr.k.d[v]
        return k == MK_MUT() || k == MK_RESULT() && made == 1
    }
    let n = fl_node(t, f, v, f.ho.at.d[i])
    if n >= 0 { return live_at(f, f.sn, at + f.bk.cw, n, 0 - 1) }
    mut u = 0 - 1 - n
    if bit_at(f.sn, at + f.bk.cw, u) { return true }
    while u >= 0 {
        if bits_any(f.sn, at + f.bk.cw, f.nd.n + f.nd.e0.d[u], f.nd.n + f.nd.e0.d[u + 1]) { return true }
        u = f.nd.up.d[u]
    }
    return false
}

// Does somebody who sees the memory of place p notice a change at r? l as in fl_rel; addr = 1: he has the address of the place itself
fn fl_sees(t: Mt, f: FlState, r: int, l: int, p: int, low: int, addr: int) -> bool {
    let above = path_has(t, r, p)
    if !above { if !path_has(t, p, r) { return false } }
    if l == 1 || low == 1 { return true }
    if above && t.pa.el.d[r] > t.pa.el.d[p] { return true }
    return addr == 1 && t.pa.el.d[p] <= t.pa.el.d[r] && !fl_off(f, FX_ADDR())
}

// A buffer at r that is given back: does p refer to the container, to something that contains it, or has it an address inside?
fn fl_holds(t: Mt, r: int, l: int, p: int, low: int, addr: int) -> bool {
    if !path_has(t, r, p) { if !path_has(t, p, r) { return false } }
    return l == 1 || low == 1 || addr == 1 || t.pa.el.d[p] <= t.pa.el.d[r]
}

// The first holder that is in use after op o and sees what happens at path r of its variable: row of f.ho, -1 = nobody, -2 = not known;
// f.rw.x.d[0] is then the alias concerned or -1. buffer = 1: the buffer at r is given back, l is not used
fn fl_seen(mut t: Mt, mut f: FlState, o: int, r: int, l: int, buffer: int) -> int {
    let res = fl_walk(t, f, o, r, if buffer == 1 { 2 } else { l }, 0)
    ints_fill(f.rw.x, 1, 0 - 1)
    if res == 0 - 2 { return 0 - 2 }
    for i in irange(0, f.rw.o.n) {
        let at = f.rw.o.d[i]
        let rr = f.rw.r.d[i]
        let ll = f.rw.l.d[i]
        let made = b2i(fl_var(f, at) >= f.npar)
        for j in irange(f.op.lf.d[at], f.op.lf.d[at] + f.op.ln.d[at]) {
            let g = f.li.d[j]
            let fl = f.gt.f.d[g]
            if f.gt.m.d[g] != 0 || (fl & (TR_OO() + TR_OV())) == 0 || (fl & FG_OUT()) != 0 { continue }
            let s = f.nd.p.d[f.gt.s.d[g]]
            if !path_has(t, rr, s) { if !path_has(t, s, rr) { continue } }
            if fl_left(t, f, g) { continue }                    // this place has it no more
            fl_holders(t, f, g)
            if f.gt.hn.d[g] < 0 {
                f.rw.x.d[0] = g
                return 0 - 2
            }
            for h in irange(f.gt.hf.d[g], f.gt.hf.d[g] + f.gt.hn.d[g]) {
                let hit = if buffer == 1 { fl_holds(t, rr, ll, f.ho.path.d[h], f.ho.low.d[h], f.ho.addr.d[h]) } else { fl_sees(t, f, rr, ll, f.ho.path.d[h], f.ho.low.d[h], f.ho.addr.d[h]) }
                // Rule S: what the library does with its own addresses is right, the change went through them
                if hit && f.rw.raw == 1 { if (f.gt.f.d[f.ho.g.d[h]] & FG_RAW()) != 0 { continue } }
                if hit { if fl_alive(t, f, h, o, made) { if !fl_passed(f, h) { return h } } }
            }
        }
    }
    return 0 - 1
}

// ---- rules S and V ------------------------------------------------------------------------------------------------------------------------------
// One get between the alias and row h of the holders becomes a copy: the cheapest, the last one among equals
fn fl_break(mut f: FlState, h: int, kind: int, cause: int) -> int {
    mut best = 0 - 1
    mut how = 0
    mut cost = 1000000000
    mut i = h
    while i >= 0 {
        let g = f.ho.g.d[i]
        let b = f.ho.up.d[i]
        let through = if b >= 0 { f.ho.form.d[b] == 2 } else { b == 0 - 2 }
        let want = if through && f.ho.form.d[i] == 2 { MH_DEEP() } else { MH_COPY() }
        if fl_can(f, g) {
            let c = fl_cost(f, g, 0)
            if c < cost { best = g ; how = want ; cost = c }
        }
        i = b
    }
    if best < 0 { return 0 }
    fl_copy_why(f, best, how, kind, cause)
    return 1
}

// Op o changes a place (rule S), or the function returns and the caller gets what a variable owns (rule V: neither this value nor another
// one that the caller gets may see it). Whoever sees it and is in use afterwards gets a copy of his own. 1 = a decision was changed
// ---- two owners ---------------------------------------------------------------------------------------------------------------------------------
// A walk over the origins cannot tell the rounds of a loop apart: after `step(a, mut b); swap(mut a, mut b)` both variables have had both
// blocks. But memory has one owner at a time. Op o changes what x owns alone; get g looks at what another variable owns alone, and nothing has
// left that one between g and o: then it is other memory
fn fl_passed(f: FlState, h: int) -> bool {
    for i in irange(0, f.rw.two.n) { if f.rw.two.d[i] == h { return true } }
    return false
}
fn fl_two(mut t: Mt, mut f: FlState, g: int, o: int, r: int, l: int) -> bool {
    if fl_off(f, FX_TWO()) || f.rw.steps > 2000000 { return false }
    let x = fl_var(f, o)
    let k = f.vr.k.d[x]
    if k != MK_LOCAL() && k != MK_TEMP() && k != MK_MUT() { return false }
    if fl_walk(t, f, o, r, l, 1) != 0 - 1 { return false }
    return fl_other(t, f, g, o, x, 0)
}
fn fl_other(mut t: Mt, mut f: FlState, g: int, o: int, x: int, depth: int) -> bool {
    let fl = f.gt.f.d[g]
    let tr = fl & 15
    if depth > 6 || f.gt.m.d[g] != 0 || (fl & (FG_FIX() + FG_OUT())) != 0 { return false }
    let w = f.nd.v.d[f.gt.s.d[g]]
    let k = f.vr.k.d[w]
    if w == x || tr == 0 || (k != MK_LOCAL() && k != MK_TEMP() && k != MK_MUT()) { return false }
    let at = f.gt.op.d[g]
    if (tr & (TR_VV() + TR_VO())) == 0 {
        if fl_walk(t, f, at, f.nd.p.d[f.gt.s.d[g]], 1, 1) == 0 - 1 { return fl_stays(t, f, at, o, w) }
    } else if tr != TR_VV() { return false }
    // A view of a view, or a second name of a second name: all it can come from
    let n = f.op.bn.d[at]
    if n == 0 { return false }
    // An origin for just an element or a field says nothing about the
    // storage of the enclosing container. Only follow a whole definition
    // of the place we are comparing. A weak update can leave old storage.
    let path = f.nd.p.d[f.gt.s.d[g]]
    for i in irange(0, n) {
        let parent = f.li.d[f.op.bf.d[at] + i]
        if !fl_strong(t, f, parent) || !path_has(t, path, f.nd.p.d[f.gt.d.d[parent]]) { return false }
        if !fl_other(t, f, parent, o, x, depth + 1) { return false }
    }
    return true
}
// Does op y take memory out of variable w, or give it another value?
fn fl_leaves(t: Mt, f: FlState, y: int, w: int) -> bool {
    let k = f.op.k.d[y]
    if k == FO_GET() {
        let g = f.op.g.d[y]
        if f.nd.v.d[f.gt.d.d[g]] == w { return true }
        // Something that is only shared stays: whoever gets it from there does not own it alone
        return f.nd.v.d[f.gt.s.d[g]] == w && f.gt.m.d[g] == 0 && (f.gt.f.d[g] & (TR_OO() + TR_VO())) != 0 && (fl_free(t, f, g) || (f.gt.f.d[g] & (FG_TAKE() + FG_NEED())) != 0)
    }
    return (k == FO_DEF() || k == FO_NEW() || k == FO_SET() || k == FO_DROP()) && f.nd.v.d[f.op.n.d[y]] == w
}
// Is there no way from op `from` to op o on which memory leaves w, without coming to `from` again?
fn fl_stays(t: Mt, mut f: FlState, from: int, o: int, w: int) -> bool {
    if fl_off(f, FX_STAY()) { return true }
    // What a callee does with both at once has no order here
    for y in irange(f.bk.first.d[f.op.b.d[o]], f.bk.first.d[f.op.b.d[o]] + f.bk.n.d[f.op.b.d[o]]) { if f.op.ev.d[y] == f.op.ev.d[o] && y != from { if fl_leaves(t, f, y, w) { return false } } }
    while f.bk.mark.n < 2 * f.bk.bn { ints_push(f.bk.mark, 0) }
    f.bk.stamp += 1
    let b0 = t.iv.bfirst.d[f.inst]
    f.rw.x.n = 0
    mut b = f.op.b.d[from]
    mut y = from + 1
    mut left = 0
    while true {
        let to = f.bk.first.d[b] + f.bk.n.d[b]
        mut ends = false
        while y < to && !ends {
            f.rw.steps += 1
            if y == from { ends = true } else {
                if y == o && left == 1 { return false }
                if fl_leaves(t, f, y, w) { left = 1 }
            }
            y += 1
        }
        if !ends {
            for i in irange(0, t.bl.sn.d[b0 + b]) {
                let q = t.bl.succ.d[t.bl.sfirst.d[b0 + b] + i] * 2 + left
                if f.bk.mark.d[q] != f.bk.stamp { f.bk.mark.d[q] = f.bk.stamp ; ints_push(f.rw.x, q) }
            }
        }
        if f.rw.x.n == 0 { return true }
        let s = ints_pop(f.rw.x)
        b = s >> 1
        left = s & 1
        y = f.bk.first.d[b]
    }
    return true
}

fn fl_change(mut t: Mt, mut f: FlState, o: int) -> int {
    let r = f.nd.p.d[f.op.n.d[o]]
    let k = f.op.k.d[o]
    if k == FO_RET() && f.vr.k.d[f.nd.v.d[f.op.n.d[o]]] == MK_RESULT() { return fl_result(t, f, o) }
    if fl_off(f, if k == FO_RET() { FX_RETURN() } else if k == FO_APPEND() { FX_APPEND() } else if k == FO_SET() { FX_SET() } else { FX_WRITE() }) { return 0 }
    let l = if k == FO_RET() { 1 } else { f.op.f.d[o] & FF_LOOSE() }
    // A callee may give the old buffer back when a container grows
    mut twice = b2i(k == FO_APPEND() && (f.op.f.d[o] & (FF_LATE() + FF_KEPT())) == FF_LATE() && !fl_off(f, FX_GROW()))
    mut done = 0
    f.rw.two.n = 0
    let ck = if k == FO_RET() { FC_SELF() } else { FC_CHANGE() }
    while true {
        f.rw.raw = 1
        let h = fl_seen(t, f, o, r, l, twice)
        f.rw.raw = 0
        if h == 0 - 1 {
            if twice == 0 { return done }
            twice = 0
            continue
        }
        if h == 0 - 2 {
            let g = f.rw.x.d[0]
            if g < 0 { return bor(done, fl_all(f)) }
            if !fl_can(f, g) { return bor(done, fl_all(f)) }
            fl_copy_why(f, g, MH_COPY(), ck, f.op.ev.d[o])
            f.rw.two.n = 0
            done = 1
            continue
        }
        if k != FO_RET() { if fl_two(t, f, f.ho.g.d[h], o, r, l) { ints_push(f.rw.two, h) ; continue } }
        if fl_break(f, h, ck, f.op.ev.d[o]) == 0 {
            fl_error(f, 1, f.op.ev.d[o], f.op.ev.d[f.gt.op.d[f.ho.g.d[h]]])
            return done
        }
        f.rw.two.n = 0
        done = 1
    }
    return done
}

// ---- the result -----------------------------------------------------------------------------------------------------------------------------------
// The caller takes the memory of the result for its own and knows only what comes from parameters. So whatever was made here and is behind
// the result, by moves or by aliases, may be there only once. Rows: op, path, low, form (1 owned, 2 seen), get that led here, row before
fn back_push(mut f: FlState, o: int, r: int, l: int, form: int, g: int, b: int) {
    if g >= 0 {
        let key = r * 4 + l * 2 + form - 1
        if f.gt.vis.d[g] == f.rw.x.d[0] && f.gt.vp.d[g] == key { return }
        f.gt.vis.d[g] = f.rw.x.d[0]
        f.gt.vp.d[g] = key
    }
    ints_push(f.rw.o, o)
    ints_push(f.rw.r, r)
    ints_push(f.rw.l, l)
    ints_push(f.rw.y, form)
    ints_push(f.rw.g, g)
    ints_push(f.rw.b, b)
}

// Row i goes back through get g: what connects both sides of it
fn back_step(mut t: Mt, mut f: FlState, i: int, g: int) {
    let form = f.rw.y.d[i]
    let r = f.rw.r.d[i]
    let d = f.nd.p.d[f.gt.d.d[g]]
    let s = f.nd.p.d[f.gt.s.d[g]]
    let has = fl_links(f, g)
    for b in irange(0, 4) {
        let tr = 1 << b
        if (has & tr) == 0 || tr_to(tr) != form { continue }
        mut l = bor(f.rw.l.d[i], b2i((f.gt.f.d[g] & (FG_LD() + FG_LS())) != 0))
        mut from = s
        if path_has(t, r, d) {
            if tr == TR_OO() || tr == TR_VV() { if l == 0 { from = path_move(t, r, d, s) } } else if r != d { l = 1 }
        } else if !path_has(t, d, r) { continue }
        if t.pa.step.d[from] == PS_BELOW() {
            from = t.pa.up.d[from]
            l = 1
        }
        back_push(f, f.gt.op.d[g], from, l, tr_from(tr), g, i)
    }
}

// The gets that are valid in front of op o: the set at f.bk.cur
fn valid_front(t: Mt, mut f: FlState, o: int) {
    let b = f.op.b.d[o]
    let from = f.bk.fb + 2 * f.bk.bn * f.bk.fw + b * f.bk.fw
    for i in irange(0, f.bk.fw) { f.bk.bits.d[f.bk.cur + i] = f.bk.bits.d[from + i] }
    for i in irange(f.bk.first.d[b], o) { valid_step(t, f, f.bk.cur, i) }
}
// Did gets g and h take the same value from their common source: does the source still have for one of them what the other one took?
fn fl_common(t: Mt, mut f: FlState, g: int, h: int) -> bool {
    valid_front(t, f, f.gt.op.d[g])
    if bit_at(f.bk.bits, f.bk.cur, f.gt.d.n + f.gt.a.d[h]) { return true }
    valid_front(t, f, f.gt.op.d[h])
    return bit_at(f.bk.bits, f.bk.cur, f.gt.d.n + f.gt.a.d[g])
}

// Is somebody else the caller gets behind the memory of row i? Row of f.ho or -1, -2 = not known
fn back_twice(mut t: Mt, mut f: FlState, i: int, o: int) -> int {
    let r = f.rw.r.d[i]
    let mine = f.rw.g.d[i]
    if mine < 0 { return 0 - 1 }
    let form = f.rw.y.d[i]
    let root = f.vr.root.d[fl_var(f, f.rw.o.d[i])]
    let want = if form == 1 { TR_OO() + TR_OV() } else { TR_VV() + TR_VO() }
    for j in irange(f.nd.a0.d[root], f.nd.a0.d[f.nd.end.d[root]]) {
        let g = f.gt.bya.d[j]
        let fl = f.gt.f.d[g]
        if (fl_links(f, g) & want) == 0 || (fl & FG_OUT()) != 0 { continue }
        // The same get in the round before: its destination has got another value since. A callee may put the same memory into several elements
        if g == mine { if fl_strong(t, f, g) { continue } }
        let many = g == mine && (fl & (FG_FIX() + FG_ONCE())) == FG_FIX() && nd_el(t, f, f.gt.d.d[g]) > 0
        let s = f.nd.p.d[f.gt.s.d[g]]
        if !path_has(t, r, s) { if !path_has(t, s, r) { continue } }
        // An element that has left its container: who takes the container afterwards does not get it
        if g != mine && (f.gt.f.d[mine] & FG_OUT()) != 0 {
            valid_front(t, f, f.gt.op.d[mine])
            if !bit_at(f.bk.bits, f.bk.cur, g) { continue }
        }
        mut at = f.ho.g.n
        mut n = 0
        if form == 1 {
            fl_holders(t, f, g)
            at = f.gt.hf.d[g]
            n = f.gt.hn.d[g]
        } else { n = hold_from(t, f, g, want) }
        if n < 0 { return 0 - 2 }
        for h in irange(at, at + n) { if fl_alive(t, f, h, o, 1) { if many || fl_common(t, f, mine, g) { return h } ; break } }
        if form == 2 { fl_forget(f, at) }
    }
    return 0 - 1
}
fn fl_forget(mut f: FlState, n: int) { f.ho.g.n = n ; f.ho.form.n = n ; f.ho.path.n = n ; f.ho.low.n = n ; f.ho.up.n = n ; f.ho.at.n = n ; f.ho.addr.n = n }

fn fl_result(mut t: Mt, mut f: FlState, o: int) -> int {
    mut done = 0
    if fl_off(f, FX_RETURN()) { return 0 }
    while true {
        f.rw.stamp += 1
        ints_fill(f.rw.x, 1, f.rw.stamp)
        f.rw.o.n = 0 ; f.rw.r.n = 0 ; f.rw.l.n = 0 ; f.rw.y.n = 0 ; f.rw.g.n = 0 ; f.rw.b.n = 0
        back_push(f, o, 0, 1, 1, 0 - 1, 0 - 1)
        mut hit = 0 - 1
        mut i = 0
        while i < f.rw.o.n && hit == 0 - 1 {
            if i > 3000 { return bor(done, fl_all(f)) }
            let x = fl_var(f, f.rw.o.d[i])
            let k = f.vr.k.d[x]
            if k == MK_LOCAL() || k == MK_TEMP() || k == MK_RESULT() {
                hit = back_twice(t, f, i, o)
                let at = f.rw.o.d[i]
                for j in irange(f.op.bf.d[at], f.op.bf.d[at] + f.op.bn.d[at]) { back_step(t, f, i, f.li.d[j]) }
            }
            i += 1
        }
        if hit == 0 - 1 { return done }
        if hit == 0 - 2 { return bor(done, fl_all(f)) }
        if fl_break(f, hit, FC_SELF(), f.op.ev.d[o]) == 0 {
            // Then what leads to the result is copied
            mut b = i - 1
            while b >= 0 {
                let g = f.rw.g.d[b]
                if g >= 0 { if fl_can(f, g) { break } }
                b = f.rw.b.d[b]
            }
            if b < 0 {
                fl_error(f, 1, f.op.ev.d[o], f.op.ev.d[f.gt.op.d[f.ho.g.d[hit]]])
                return done
            }
            fl_copy_why(f, f.rw.g.d[b], if f.rw.y.d[b] == 2 { MH_DEEP() } else { MH_COPY() }, FC_SELF(), f.op.ev.d[o])
        }
        done = 1
    }
    return done
}

// The last resort: every get is a deep copy
fn fl_all(mut f: FlState) -> int {
    mut some = 0
    for g in irange(0, f.gt.d.n) {
        if fl_can(f, g) && f.gt.m.d[g] != MH_DEEP() {
            fl_copy_why(f, g, MH_DEEP(), FC_COMPLEX(), 0 - 1)
            some = 1
        }
    }
    return some
}

// kind: 1 changed or changed place seen by something that cannot be copied, 2 exclusive alias, 3 resource used after it was moved, 4 no region
fn fl_error(mut f: FlState, kind: int, e: int, e2: int) {
    mut i = 0
    while i < f.er.n {
        if f.er.d[i] == kind && f.er.d[i + 1] == f.inst && f.er.d[i + 2] == e { return }
        i += 4
    }
    ints_push(f.er, kind)
    ints_push(f.er, f.inst)
    ints_push(f.er, e)
    ints_push(f.er, e2)
}
