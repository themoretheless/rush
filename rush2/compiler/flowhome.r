// The solver of the memory trace, third part: where memory lives. Contract: docs/flow.md, sections 3 and 4
//
// Every variable has two homes: `o` for the memory it owns, `v` for memory that was made to be seen by it. Both begin with the scope that
// declares the variable and move outwards when a place that lives longer sees or gets the memory. After a move both sides have one home.

fn MR_GIVEN() -> int { return 0 - 4 }     // memory behind a read parameter: the caller keeps it. Never an answer
fn MR_NONE() -> int { return 0 - 5 }

// Is scope s0 the scope k or inside of it?
fn fl_inside(t: Mt, f: FlState, s0: int, k: int) -> bool {
    mut s = s0
    let base = t.iv.sfirst.d[f.inst]
    while s > k { s = t.sc.up.d[base + s] }
    return s == k
}

// Does region a live at least as long as region b? Hidden regions: as far as the caller has been asked for it
fn fl_outer(t: Mt, f: FlState, a: int, b: int) -> bool {
    if a == b || a == MR_STATIC() { return true }
    if b == MR_STATIC() { return false }
    if a <= MR_S(0) {
        if b < 0 { return false }
        return fl_inside(t, f, b, f.vr.sc.d[MR_S(0) - a])
    }
    if b <= MR_S(0) { return false }
    if a == MR_GIVEN() { return true }
    if b == MR_GIVEN() { return false }
    if a == MR_TASK() { return true }
    if b == MR_TASK() { return false }
    if a >= 0 { return b >= 0 && fl_inside(t, f, b, a) }
    if b >= 0 { return true }
    mut i = 0
    while i < f.mine.n {
        if f.mine.d[i] == a && f.mine.d[i + 1] == b { return true }
        i += 2
    }
    return false
}

// Hidden region a has to live as long as b: a wish to the caller, with everything that follows from it and the ones before
fn fl_wish(mut f: FlState, a: int, b: int) {
    let n = f.mine.n
    ints_push(f.mine, a)
    ints_push(f.mine, b)
    mut i = 0
    while i < n {
        if f.mine.d[i + 1] == a { fl_wish_new(f, f.mine.d[i], b) }
        if f.mine.d[i] == b { fl_wish_new(f, a, f.mine.d[i + 1]) }
        i += 2
    }
}
fn fl_wish_new(mut f: FlState, a: int, b: int) {
    if a == b { return }
    mut i = 0
    while i < f.mine.n {
        if f.mine.d[i] == a && f.mine.d[i + 1] == b { return }
        i += 2
    }
    fl_wish(f, a, b)
}

// The shortest region that lives as long as both; a is the one that stays when only the caller can compare them
fn fl_join(t: Mt, mut f: FlState, a: int, b: int) -> int {
    if fl_outer(t, f, a, b) { return a }
    if fl_outer(t, f, b, a) { return b }
    if a <= MR_S(0) || b <= MR_S(0) { return MR_NONE() }
    if a < 0 || b < 0 {
        if f.closed == 1 { return MR_NONE() }
        fl_wish(f, a, b)
        return a
    }
    mut s = a
    while !fl_outer(t, f, s, b) { s = t.sc.up.d[t.iv.sfirst.d[f.inst] + s] }
    return s
}

// The home variable v gets when its memory has to live as long as region `need`: only local variables move, for hidden regions the caller is asked
fn fl_fit(t: Mt, mut f: FlState, v: int, now: int, need: int) -> int {
    if f.vr.k.d[v] == MK_LOCAL() || f.vr.k.d[v] == MK_TEMP() { return fl_join(t, f, now, need) }
    if fl_outer(t, f, now, need) { return now }
    if now >= 0 || now <= MR_S(0) || need <= MR_S(0) || f.closed == 1 { return MR_NONE() }
    fl_wish(f, now, need)
    return now
}

fn fl_begin(mut f: FlState) {
    let n = f.vr.k.n
    ints_fill(f.vr.o, n, 0)
    ints_fill(f.vr.v, n, 0)
    ints_fill(f.vr.q, n, 1)
    f.st.n = 0
    f.so.n = 0
    f.mine.n = 0
    for g in irange(0, f.gt.d.n) {
        f.gt.soft.d[g] = 0
        // One copy with owned parts and views: one region for both
        if f.gt.m.d[g] == MH_DEEP() && (f.gt.f.d[g] & (TR_OO() + TR_VO())) != 0 && (f.gt.f.d[g] & (TR_VV() + TR_OV())) != 0 { f.vr.eq.d[f.nd.v.d[f.gt.d.d[g]]] = 1 }
    }
    for v in irange(0, n) {
        let k = f.vr.k.d[v]
        let home = if k == MK_READ() { if f.closed == 1 && f.vr.own.d[v] == 1 { MR_TASK() } else { MR_GIVEN() } } else if k == MK_MUT() { MR_P(v) } else if k == MK_RESULT() { MR_D() } else if k == MK_STATIC() { MR_STATIC() } else if k == MK_SHARED() { MR_S(v) } else { f.vr.sc.d[v] }
        f.vr.o.d[v] = home
        f.vr.v.d[v] = home
        ints_push(f.st, v)
    }
}

fn fl_home(f: FlState, v: int, side: int) -> int { return if side == 1 { f.vr.o.d[v] } else { f.vr.v.d[v] } }

fn fl_move(mut f: FlState, v: int, side: int, home: int) {
    if side == 1 || f.vr.eq.d[v] == 1 { f.vr.o.d[v] = home }
    if side == 2 || f.vr.eq.d[v] == 1 { f.vr.v.d[v] = home }
    if f.vr.q.d[v] == 0 {
        f.vr.q.d[v] = 1
        ints_push(f.st, v)
    }
}

// The kinds of memory that transition tr (one bit) connects: at the source, at the destination
fn tr_from(tr: int) -> int { return if tr == TR_OO() || tr == TR_OV() { 1 } else { 2 } }
fn tr_to(tr: int) -> int { return if tr == TR_OO() || tr == TR_VO() { 1 } else { 2 } }

// What still connects source and destination of get g
fn fl_links(f: FlState, g: int) -> int {
    let m = f.gt.m.d[g]
    if m == MH_DEEP() { return 0 }
    if m == MH_COPY() { return f.gt.f.d[g] & TR_VV() }
    return f.gt.f.d[g] & 15
}

// ---- what is rather copied than kept alive --------------------------------------------------------------------------------------------------------
// The innermost loop at or around a scope, -1 = none
fn fl_loop(t: Mt, f: FlState, s0: int) -> int {
    mut s = s0
    let base = t.iv.sfirst.d[f.inst]
    while s > 0 {
        let k = t.sc.kind.d[base + s]
        if k == MS_LOOP() || k == MS_TASK() { return s }
        s = t.sc.up.d[base + s]
    }
    return 0 - 1
}

// Is there a way from block `from` to the next round of loop s that does not touch block `avoid`?
fn fl_skips(t: Mt, mut f: FlState, from: int, avoid: int, s: int) -> bool {
    if from == avoid || from < 0 { return false }
    let b0 = t.iv.bfirst.d[f.inst]
    let head = t.sc.head.d[t.iv.sfirst.d[f.inst] + s]
    while f.bk.mark.n < f.bk.bn { ints_push(f.bk.mark, 0) }
    f.bk.stamp += 1
    f.rw.x.n = 0
    ints_push(f.rw.x, from)
    while f.rw.x.n > 0 {
        let b = ints_pop(f.rw.x)
        for i in irange(0, t.bl.sn.d[b0 + b]) {
            let to = t.bl.succ.d[t.bl.sfirst.d[b0 + b] + i]
            if to == head { return true }
            if to == avoid || f.bk.mark.d[to] == f.bk.stamp { continue }
            f.bk.mark.d[to] = f.bk.stamp
            f.bk.work += 1
            if t.bl.sc.d[b0 + to] < 0 || !fl_inside(t, f, t.bl.sc.d[b0 + to], s) { continue }
            ints_push(f.rw.x, to)
        }
    }
    return false
}

// Memory made for variable x in a round of a loop leaves the round through get g. Are there rounds without it?
fn fl_rare(t: Mt, mut f: FlState, g: int, x: int) -> bool {
    let last = fl_loop(t, f, f.vr.sc.d[x])
    if last < 0 || f.bk.work > 1000000 { return false }
    let base = t.iv.sfirst.d[f.inst]
    let o = f.gt.op.d[g]
    mut at = f.op.b.d[o]
    mut s = fl_loop(t, f, f.op.sc.d[o])
    while s > last {
        let head = t.sc.head.d[base + s]
        if fl_skips(t, f, head, at, s) { return true }
        at = head
        s = fl_loop(t, f, t.sc.up.d[base + s])
    }
    if s != last { return false }
    return fl_skips(t, f, f.vr.def.d[x], at, last)
}

// The result of a call, handed on by get g, is one block and only a part of what an argument has: nobody can give back the rest of the
// argument any more
fn fl_picked(t: Mt, f: FlState, g: int) -> bool {
    let w = f.nd.v.d[f.gt.s.d[g]]
    if w < f.vn || (f.gt.f.d[g] & FG_FLAT()) == 0 { return false }
    let root = f.vr.root.d[w]
    for i in irange(f.nd.c0.d[root], f.nd.c0.d[f.nd.end.d[root]]) {
        let h = f.gt.byc.d[i]
        let fl = f.gt.f.d[h]
        if (fl & FG_FIX()) != 0 && (fl & (TR_OO() + TR_OV())) != 0 && (f.nd.p.d[f.gt.s.d[h]] != 0 || (fl & FG_LS()) != 0) { return true }
    }
    return false
}

// A part of a local value, not in a loop below it: a copy of it is one memcpy, and the value need not live as long as the part
fn fl_part(t: Mt, f: FlState, g: int) -> bool {
    let fl = f.gt.f.d[g]
    if (fl & (TR_OO() + TR_OV())) == 0 || (fl & FG_ONLY()) != 0 { return false }
    let s = f.gt.s.d[g]
    if (fl & FG_PART()) == 0 && ((fl & FG_FLAT()) == 0 || f.nd.p.d[s] == 0) { return false }
    return f.gt.dep.d[g] == f.bk.sd.d[f.vr.sc.d[f.nd.v.d[s]]]
}

// May get g be a copy in order to keep memory short? It has to be possible, and the source has to be a part or something from a round of a loop
fn fl_soft(t: Mt, f: FlState, g: int, tr: int, need: int) -> bool {
    if !fl_can(f, g) || fl_off(f, FX_SOFT()) { return false }
    if fl_part(t, f, g) || fl_picked(t, f, g) { return true }
    if tr == TR_OO() && fl_free(t, f, g) { return false }
    let s = fl_loop(t, f, f.vr.sc.d[f.nd.v.d[f.gt.s.d[g]]])
    if s < 0 { return false }
    return need < 0 || !fl_inside(t, f, need, s)
}

// Would memory made for some variable in this function live longer than its scope if get g took region `need` to its source, although a copy
// of what g brings is better: a part that leaves the function once, or something that only some rounds of a loop hand out?
fn fl_grows(t: Mt, mut f: FlState, g: int, tr: int, need: int) -> bool {
    let once = (fl_part(t, f, g) && f.gt.dep.d[g] == 0) || fl_picked(t, f, g)
    f.rw.stamp += 1
    f.rw.o.n = 0 ; f.rw.r.n = 0
    let mark = f.rw.stamp * 4
    ints_push(f.rw.o, f.nd.v.d[f.gt.s.d[g]])
    ints_push(f.rw.r, tr_from(tr))
    mut i = 0
    while i < f.rw.o.n {
        if i > 400 { return true }
        let x = f.rw.o.d[i]
        let side = f.rw.r.d[i]
        i += 1
        if f.vr.mark.d[x] < mark { f.vr.mark.d[x] = mark }
        if (f.vr.mark.d[x] & side) != 0 { continue }
        f.vr.mark.d[x] += side
        if f.vr.k.d[x] != MK_LOCAL() && f.vr.k.d[x] != MK_TEMP() { continue }
        if fl_outer(t, f, fl_home(f, x, side), need) { continue }
        mut made = (f.vr.cell.d[x] & side) != 0
        let root = f.vr.root.d[x]
        for j in irange(f.nd.c0.d[root], f.nd.c0.d[f.nd.end.d[root]]) {
            let h = f.gt.byc.d[j]
            let m = f.gt.m.d[h]
            if m != 0 { if (side == 1 && (f.gt.f.d[h] & (TR_OO() + TR_VO())) != 0) || (side == 2 && (m == MH_DEEP() || (f.gt.f.d[h] & TR_OV()) != 0)) { made = true } }
            let has = fl_links(f, h)
            for b in irange(0, 4) {
                let r = 1 << b
                if (has & r) == 0 || tr_to(r) != side { continue }
                ints_push(f.rw.o, f.nd.v.d[f.gt.s.d[h]])
                ints_push(f.rw.r, tr_from(r))
            }
        }
        if made { if once || fl_rare(t, f, g, x) { return true } }
    }
    return false
}

// ---- moving homes outwards --------------------------------------------------------------------------------------------------------------------------
// The memory that transition tr of get g takes from its source has to live as long as region `need`. hard = 0: a get that may rather be a copy
// only goes to the list f.so. 1 = a decision was changed
fn fl_raise(t: Mt, mut f: FlState, g: int, tr: int, need: int, hard: int) -> int {
    let w = f.nd.v.d[f.gt.s.d[g]]
    let side = tr_from(tr)
    let k = f.vr.k.d[w]
    if k == MK_STATIC() { return 0 }
    let shared = need <= MR_S(0)
    if k == MK_READ() {
        if shared || (f.closed == 1 && need <= MR_P(0)) { return fl_ways(t, f, g, tr) }
        return 0
    }
    let now = fl_home(f, w, side)
    if fl_outer(t, f, now, need) { return 0 }
    let moves = tr == TR_OO() && fl_free(t, f, g)
    if k == MK_MUT() && !shared && !moves {
        // Views of what the caller has: a fact tells him. A closed function may only give them back as its result
        if f.closed == 0 || tr == TR_VV() && need == MR_D() || tr == TR_OV() && need == MR_D() || need == MR_TASK() { return 0 }
        return fl_ways(t, f, g, tr)
    }
    if hard == 0 && (k == MK_LOCAL() || k == MK_TEMP()) {
        if fl_soft(t, f, g, tr, need) {
            if f.gt.soft.d[g] == 0 { ints_push(f.so, g) }
            f.gt.soft.d[g] = 1
            return 0
        }
    }
    let home = fl_fit(t, f, w, now, need)
    if home == MR_NONE() { return fl_ways(t, f, g, tr) }
    if home != now { fl_move(f, w, side, home) }
    return 0
}

// A move: the destination owns now what the source owned, so its home has to be the same region
fn fl_same(t: Mt, mut f: FlState, g: int) -> int {
    let v = f.nd.v.d[f.gt.d.d[g]]
    let w = f.nd.v.d[f.gt.s.d[g]]
    let from = f.vr.o.d[w]
    let now = f.vr.o.d[v]
    if from == MR_GIVEN() {
        // A read parameter that is taken: only the caller knows where its memory lies. In a region of this function that is of no
        // importance, everywhere else it has to be the same region
        if now >= 0 || fl_off(f, FX_GIVEN()) { return 0 }
        if !fl_outer(t, f, now, MR_P(w)) { fl_wish(f, now, MR_P(w)) }
        if !fl_outer(t, f, MR_P(w), now) { fl_wish(f, MR_P(w), now) }
        return 0
    }
    if fl_outer(t, f, now, from) { return 0 }
    let home = fl_fit(t, f, v, now, from)
    if home == MR_NONE() { return fl_ways(t, f, g, TR_OO()) }
    if home != now { fl_move(f, v, 1, home) }
    return 0
}

// The two sides of get g cannot live in one region: a copy. What a callee does cannot be a copy: then the get behind it, or the one that
// brought the argument
fn fl_ways(t: Mt, mut f: FlState, g: int, tr: int) -> int {
    let ev = f.op.ev.d[f.gt.op.d[g]]
    if fl_can(f, g) {
        fl_copy_why(f, g, if tr == TR_VV() { MH_DEEP() } else { MH_COPY() }, FC_HOME(), ev)
        return 1
    }
    if (f.gt.f.d[g] & FG_RES()) != 0 && fl_free(t, f, g) {
        // The entry of a resource can move to another region; memory it comes with is copied
        if (f.gt.f.d[g] & FG_MIX()) != 0 { fl_copy_why(f, g, MH_DEEP(), FC_HOME(), ev) }
        return 0
    }
    let v = f.nd.v.d[f.gt.d.d[g]]
    let w = f.nd.v.d[f.gt.s.d[g]]
    if v >= f.vn {
        let root = f.vr.root.d[v]
        for i in irange(f.nd.a0.d[root], f.nd.a0.d[f.nd.end.d[root]]) {
            let h = f.gt.bya.d[i]
            if fl_can(f, h) && f.gt.m.d[h] != MH_DEEP() {
                fl_copy_why(f, h, MH_DEEP(), FC_HOME(), ev)
                return 1
            }
        }
    }
    if w >= f.vn {
        let top = f.vr.root.d[w]
        for i in irange(f.nd.c0.d[top], f.nd.c0.d[f.nd.end.d[top]]) {
            let h2 = f.gt.byc.d[i]
            let how = if tr_from(tr) == 1 { MH_COPY() } else { MH_DEEP() }
            if fl_can(f, h2) && f.gt.m.d[h2] < how {
                fl_copy_why(f, h2, how, FC_HOME(), ev)
                return 1
            }
        }
    }
    fl_error(f, 4, f.op.ev.d[f.gt.op.d[g]], f.op.ev.d[f.gt.op.d[g]])
    return 0
}

fn fl_edge(t: Mt, mut f: FlState, g: int, hard: int) -> int {
    let links = fl_links(f, g)
    if links == 0 { return 0 }
    let v = f.nd.v.d[f.gt.d.d[g]]
    for b in irange(0, 4) {
        let tr = 1 << b
        if (links & tr) == 0 || (tr == TR_OV() && fl_off(f, FX_LOOK())) || (tr == TR_VV() && fl_off(f, FX_VIEW())) { continue }
        if fl_raise(t, f, g, tr, fl_home(f, v, tr_to(tr)), hard) == 1 { return 1 }
        if tr == TR_OO() && !fl_off(f, FX_SAME()) { if fl_free(t, f, g) { if fl_same(t, f, g) == 1 { return 1 } } }
    }
    return 0
}

// Follows all consequences of the homes that moved
fn fl_settle(t: Mt, mut f: FlState) -> int {
    mut done = 0
    while f.st.n > 0 {
        let v = ints_pop(f.st)
        f.vr.q.d[v] = 0
        let root = f.vr.root.d[v]
        let to = f.nd.end.d[root]
        for i in irange(f.nd.c0.d[root], f.nd.c0.d[to]) { done = bor(done, fl_edge(t, f, f.gt.byc.d[i], 0)) }
        for i in irange(f.nd.a0.d[root], f.nd.a0.d[to]) {
            let g = f.gt.bya.d[i]
            if (f.gt.f.d[g] & TR_OO()) != 0 && f.gt.m.d[g] == 0 { if fl_free(t, f, g) { done = bor(done, fl_edge(t, f, g, 0)) } }
        }
        if f.st.n == 0 { done = bor(done, fl_asked(t, f)) }
    }
    return done
}

// What callees ask for: one of their regions has to live as long as another one
fn fl_asked(t: Mt, mut f: FlState) -> int {
    mut i = 0
    while i < f.ov.n && !fl_off(f, FX_OVER()) {
        let a = f.ov.d[i]
        let need = f.vr.o.d[f.ov.d[i + 1]]
        let now = f.vr.o.d[a]
        i += 2
        if need == MR_GIVEN() || fl_outer(t, f, now, need) { continue }
        let home = fl_fit(t, f, a, now, need)
        if home == MR_NONE() {
            fl_error(f, 4, f.cl.d[1], f.cl.d[1])
            continue
        }
        if home != now { fl_move(f, a, 1, home) }
    }
    return 0
}

// Homes of all variables under the decisions so far. 1 = a decision was changed: something is copied because its homes do not fit
fn fl_homes(t: Mt, mut f: FlState) -> int {
    fl_begin(f)
    mut done = fl_settle(t, f)
    mut i = 0
    while i < f.so.n {
        let g = f.so.d[i]
        i += 1
        f.gt.soft.d[g] = 0
        let v = f.nd.v.d[f.gt.d.d[g]]
        for b in irange(0, 4) {
            let tr = 1 << b
            if (fl_links(f, g) & tr) == 0 { continue }
            let need = fl_home(f, v, tr_to(tr))
            if fl_outer(t, f, fl_home(f, f.nd.v.d[f.gt.s.d[g]], tr_from(tr)), need) { continue }
            if fl_grows(t, f, g, tr, need) {
                fl_copy_why(f, g, if tr == TR_VV() { MH_DEEP() } else { MH_COPY() }, FC_SOFT(), f.op.ev.d[f.gt.op.d[g]])
                done = 1
            }
        }
        done = bor(done, fl_edge(t, f, g, 1))
        done = bor(done, fl_settle(t, f))
    }
    return done
}
