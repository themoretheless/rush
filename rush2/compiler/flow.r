// The solver of the memory trace, last part: rounds, answers, summaries, order of the instances. Contract: docs/flow.md, sections 4 and 5

// ---- rounds -----------------------------------------------------------------------------------------------------------------------------
fn fl_rounds(mut t: Mt, mut f: FlState) {
    let kept = f.er.n
    f.rounds = 0
    f.rw.steps = 0
    mut again = true
    while again {
        again = false
        f.er.n = kept
        f.rounds += 1
        if f.rounds > 30 { fl_all(f) }
        for i in irange(0, f.need.n) { while fl_need(t, f, f.need.d[i]) == 1 { again = true } }
        for i in irange(0, f.chg.n) { if fl_change(t, f, f.chg.d[i]) == 1 { again = true } }
        if !again { if fl_homes(t, f) == 1 { again = true } }
    }
    fl_moved(t, f)
}
// Is the source of get g not used again, and neither is anything it is a second name for? `for t in tasks { t.join() }` goes through a view of
// the list. A read parameter is taken from the caller then
fn fl_last(mut t: Mt, mut f: FlState, g: int, depth: int) -> bool {
    f.rw.again = g
    if depth > 12 { return false }
    if (f.gt.f.d[g] & FG_OUT()) != 0 { return true }
    if (f.gt.f.d[g] & FG_EACH()) != 0 {
        // The loop looks at its list in every round; what counts is whether somebody else takes elements from the same one
        let list = f.nd.v.d[f.gt.s.d[g]]
        for q in irange(0, f.gt.d.n) { if q != g && (f.gt.f.d[q] & FG_RES()) != 0 && f.nd.v.d[f.gt.s.d[q]] == list { return false } }
    } else if f.gt.dead.d[g] == 0 { return false }
    let o = f.gt.op.d[g]
    let x = f.nd.v.d[f.gt.s.d[g]]
    if f.vr.k.d[x] == MK_STATIC() { return false }
    if f.vr.k.d[x] == MK_READ() {
        if f.vr.own.d[x] == 1 { return true }
        if f.closed == 1 { return false }
        if f.vr.own.d[x] == 0 { f.vr.own.d[x] = 1 ; f.version += 1 }
        return true
    }
    let r = f.nd.p.d[f.gt.s.d[g]]
    for j in irange(f.op.bf.d[o], f.op.bf.d[o] + f.op.bn.d[o]) {
        let h = f.li.d[j]
        if (f.gt.f.d[h] & FG_RES()) == 0 || h == g { continue }
        if fl_rel(t, f.nd.p.d[f.gt.d.d[h]], r, 1) == 0 { continue }
        if !fl_last(t, f, h, depth + 1) { return false }
    }
    return true
}
// Rule M: a resource goes to somebody who has to own it (join takes the task), but it is used again afterwards
fn fl_moved(mut t: Mt, mut f: FlState) {
    for i in irange(0, f.need.n) {
        let g = f.op.g.d[f.need.d[i]]
        if g < 0 { continue }
        if (f.gt.f.d[g] & (FG_RES() + FG_NEED())) != FG_RES() + FG_NEED() || f.gt.m.d[g] != 0 { continue }
        // Also when it is only a second name for something that somebody else goes on using: `for t in tasks { t.join() }` twice
        let o = f.need.d[i]
        if !fl_last(t, f, g, 0) { fl_error(f, 3, f.op.ev.d[o], f.op.ev.d[f.gt.op.d[f.rw.again]]) }
    }
}

// ---- facts ---------------------------------------------------------------------------------------------------------------------------------
// The first n steps of a path
fn path_cut(t: Mt, p: int, n: int) -> int {
    mut x = p
    while t.pa.depth.d[x] > n { x = t.pa.up.d[x] }
    return x
}

// Does a fact with flags a say at least as much as one with flags b? The more bits, the more it says, but MF_KEEP and MF_OUT are promises
fn fl_covers(a: int, b: int) -> bool {
    if (a & MF_KEEP()) != (b & MF_KEEP()) || ((a & MF_OUT()) != 0 && (b & MF_OUT()) == 0) { return false }
    return (bor(a, MF_OUT()) & b) == b
}

// A fact about parameter i: paths have at most 3 steps, fewer when there are many facts of this kind
fn fl_fact(mut t: Mt, mut f: FlState, kind: int, i: int, p: int, j: int, q: int, flags: int) {
    mut steps = 3
    mut many = 0
    mut x = t.iv.fact.d[f.inst]
    while x >= 0 {
        if t.su.kind.d[x] == kind && t.su.i.d[x] == i { many += 1 }
        x = t.su.next.d[x]
    }
    if many > 12 { steps = 1 }
    if many > 24 { steps = 0 }
    let p2 = path_cut(t, p, steps)
    let q2 = path_cut(t, q, steps)
    mut fl = flags
    if p2 != p || q2 != q || t.pa.step.d[p2] == PS_BELOW() || t.pa.step.d[q2] == PS_BELOW() { fl = bor(fl, MF_BELOW()) }
    mut k = kind
    if kind == MU_APPENDS() && (fl & MF_BELOW()) != 0 {
        k = MU_WRITES()
        fl = MF_BELOW()
    }
    // An older fact that says at least as much
    x = t.iv.fact.d[f.inst]
    while x >= 0 {
        if t.su.kind.d[x] == k && t.su.i.d[x] == i && t.su.j.d[x] == j && fl_covers(t.su.flags.d[x], fl) {
            if t.su.p.d[x] == p2 && t.su.q.d[x] == q2 { return }
            if (t.su.flags.d[x] & MF_BELOW()) != 0 && path_has(t, p2, t.su.p.d[x]) && path_has(t, q2, t.su.q.d[x]) { return }
        }
        x = t.su.next.d[x]
    }
    if mt_fact(t, f.inst, k, i, p2, j, q2, fl) { f.news += 1 }
}

// Op o changes (l as in fl_rel) or gives back what is at path r of its variable: a fact for every parameter from which the memory came
fn fl_tell(mut t: Mt, mut f: FlState, o: int, r: int, l: int, kind: int, flags: int) {
    if fl_walk(t, f, o, r, l, 0) == 0 - 2 {
        for i in irange(0, f.npar) { if f.vr.k.d[i] == MK_MUT() || f.vr.own.d[i] == 1 { fl_fact(t, f, MU_WRITES(), i, 0, 0, 0, MF_BELOW()) } }
        return
    }
    for i in irange(0, f.rw.o.n) {
        let x = fl_var(f, f.rw.o.d[i])
        if x >= f.npar { continue }
        if f.vr.k.d[x] != MK_MUT() && f.vr.own.d[x] == 0 { continue }
        fl_fact(t, f, kind, x, f.rw.r.d[i], 0, 0, flags + (if f.rw.l.d[i] == 1 { MF_BELOW() } else { 0 }))
    }
}

// Region used by an answer. what: 1 = memory is made there, 0 = given back
fn fl_uses(mut t: Mt, mut f: FlState, home: int, what: int) -> int {
    mut s = home
    // The time a lock is held has no region of its own
    while s > 0 {
        if t.sc.kind.d[t.iv.sfirst.d[f.inst] + s] != MS_LOCK() { break }
        s = t.sc.up.d[t.iv.sfirst.d[f.inst] + s]
    }
    if s == MR_D() { fl_fact(t, f, MU_FRESH(), 0, 0, 0, 0, 0) }
    if s <= MR_P(0) && s > MR_S(0) { fl_fact(t, f, MU_NEWS(), 0 - 16 - s, 0, 0, 0, 0) }
    if what == 1 { fl_fact(t, f, MU_ALLOC(), 0, 0, 0, 0, 0) }
    return s
}

// ---- what is still there ------------------------------------------------------------------------------------------------------------------------
// Gets that move something out of the place that get g took from: g itself, or what goes on from the address it gave. They will mark the place
// as empty, which nobody else may notice. false = one of them cannot
fn fl_marks(mut t: Mt, mut f: FlState, g: int, depth: int) -> bool {
    if (f.gt.f.d[g] & FG_OUT()) != 0 { return true }
    if fl_left(t, f, g) {
        if f.gt.pt.d[g] < 0 || fl_off(f, FL_PLAIN()) { return false }
        if fl_seen(t, f, f.gt.op.d[g], f.nd.p.d[f.gt.s.d[g]], 0, 0) != 0 - 1 { return false }
        ints_push(f.mk, g)
        return true
    }
    // An address of a place that is still in use: what goes on from there are second names
    if (f.gt.f.d[g] & FG_ADDR()) == 0 || !fl_free(t, f, g) || f.gt.m.d[g] != 0 { return true }
    if depth > 4 { return false }
    for i in irange(f.gt.sf.d[g], f.gt.sf.d[g] + f.gt.sn.d[g]) { if !fl_marks(t, f, f.li.d[i], depth + 1) { return false } }
    return true
}

// Variables that end or get another value and are also moved as a whole: f.vr.q = number + 1, 0 = the others. Gives how many
fn fl_leavers(t: Mt, mut f: FlState) -> int {
    let n = f.vr.k.n
    ints_fill(f.vr.q, n, 0)
    for g in irange(0, f.gt.d.n) {
        let s = f.gt.s.d[g]
        if f.nd.p.d[s] == 0 && (f.gt.f.d[g] & (FG_OUT() + FG_EACH())) == 0 { if fl_left(t, f, g) { f.vr.q.d[f.nd.v.d[s]] = 1 } }
    }
    // A variable can end at several exits and can be assigned repeatedly.
    // Mark it once. Toggling the mark loses the move after every even
    // number of drops and may release a transferred resource twice.
    for o in irange(0, f.op.k.n) {
        if f.op.k.d[o] == FO_DROP() || f.op.k.d[o] == FO_SET() {
            let v = f.nd.v.d[f.op.n.d[o]]
            if f.vr.q.d[v] == 1 { f.vr.q.d[v] = 2 }
        }
    }
    mut count = 0
    for v in irange(0, n) {
        if f.vr.q.d[v] == 2 {
            count += 1
            f.vr.q.d[v] = count
        } else { f.vr.q.d[v] = 0 }
    }
    return count
}

fn left_step(t: Mt, mut f: FlState, base: int, o: int) {
    let k = f.op.k.d[o]
    let v = f.nd.v.d[f.op.n.d[o]]
    if k == FO_GET() {
        let g = f.op.g.d[o]
        let s = f.gt.s.d[g]
        let w = f.vr.q.d[f.nd.v.d[s]]
        if w > 0 && f.nd.p.d[s] == 0 && (f.gt.f.d[g] & (FG_OUT() + FG_EACH())) == 0 { if fl_left(t, f, g) { bits_cut(f.bk.bits, base, w - 1, w) } }
    }
    let i = f.vr.q.d[v]
    if i == 0 { return }
    if k == FO_GET() || k == FO_NEW() || k == FO_APPEND() || k == FO_WRITE() { bits_set(f.bk.bits, base, i - 1, i) }
    if k == FO_DEF() || (k == FO_SET() && f.nd.p.d[f.op.n.d[o]] == 0) { bits_cut(f.bk.bits, base, i - 1, i) }
}

// For each block the variables of fl_leavers that may still have a value at its beginning: first word of the table, w words for each block
fn fl_still(t: Mt, mut f: FlState, count: int) -> int {
    let w = (count + 63) >> 6
    let n = f.bk.bn
    let lg = f.bk.cur + f.bk.lw + f.bk.fw
    let lk = lg + n * w
    let li = lk + n * w
    f.bk.bits.n = lg
    ints_room(f.bk.bits, 3 * n * w + w)
    for i in irange(lg, li + n * w + w) { ints_push(f.bk.bits, 0) }
    for x in irange(0, f.bk.order.n) {
        let b = f.bk.order.d[x]
        for i in irange(lk + b * w, lk + b * w + w) { f.bk.bits.d[i] = 0 - 1 }
        for o in irange(f.bk.first.d[b], f.bk.first.d[b] + f.bk.n.d[b]) {
            left_step(t, f, lg + b * w, o)
            left_step(t, f, lk + b * w, o)
        }
    }
    for v in irange(0, f.npar) { if f.vr.q.d[v] > 0 { bits_set(f.bk.bits, li, f.vr.q.d[v] - 1, f.vr.q.d[v]) } }
    let b0 = t.iv.bfirst.d[f.inst]
    mut again = true
    while again {
        again = false
        mut y = f.bk.order.n - 1
        while y >= 0 {
            let c = f.bk.order.d[y]
            for j in irange(0, t.bl.sn.d[b0 + c]) {
                let to = li + t.bl.succ.d[t.bl.sfirst.d[b0 + c] + j] * w
                for i in irange(0, w) {
                    let set = bor(f.bk.bits.d[to + i], bor(f.bk.bits.d[lg + c * w + i], f.bk.bits.d[li + c * w + i] & f.bk.bits.d[lk + c * w + i]))
                    if set != f.bk.bits.d[to + i] {
                        f.bk.bits.d[to + i] = set
                        again = true
                    }
                }
            }
            y -= 1
        }
    }
    return li
}

// ---- answers ------------------------------------------------------------------------------------------------------------------------------------------
// May the memory at the place of op o go back to its region? there = 0: the value has left it on every path
fn fl_gives(mut t: Mt, mut f: FlState, o: int, there: int) -> bool {
    let k = f.op.k.d[o]
    let v = f.nd.v.d[f.op.n.d[o]]
    let r = f.nd.p.d[f.op.n.d[o]]
    let home = f.vr.o.d[v]
    // No previous allocation to release or grow after every path moved it.
    // An overwrite starts a new lifetime. Keep its give/clear pair so
    // that the old owner is empty before the storage is reused in a loop.
    if (k != FO_SET() && there == 0 && !fl_off(f, FX_STILL())) || fl_off(f, FX_KEEP()) || (f.op.f.d[o] & FF_VIEW()) != 0 { return false }
    mut res = 0
    if v < t.iv.vn.d[f.inst] { res = b2i(t.va.class.d[t.iv.vfirst.d[f.inst] + v] == MC_RESOURCE()) }
    if home == MR_STATIC() || f.vr.k.d[v] == MK_STATIC() { return false }
    if home == MR_GIVEN() && res == 0 { return false }
    // It pays when it can happen again while the region lives
    if k != FO_APPEND() && res == 0 && home >= 0 { if f.bk.sd.d[f.op.sc.d[o]] <= f.bk.sd.d[home] { return false } }
    let l = if k == FO_APPEND() { 2 } else { 1 }
    if !fl_off(f, FX_GSEEN()) { if fl_seen(t, f, o, r, l, b2i(k == FO_APPEND())) != 0 - 1 { return false } }
    if !fl_off(f, FX_GOWN()) { if fl_walk(t, f, o, r, l, 1) != 0 - 1 { return false } }
    if k != FO_APPEND() && !fl_off(f, FX_MARK()) {
        // A part of a value that has left as a whole
        for i in irange(f.op.lf.d[o], f.op.lf.d[o] + f.op.ln.d[o]) {
            let g = f.li.d[i]
            let s = f.gt.s.d[g]
            if s < f.op.n.d[o] && (f.gt.f.d[g] & (FG_OUT() + FG_EACH())) == 0 { if fl_left(t, f, g) { return false } }
        }
        // The address of another place
        for i in irange(f.op.bf.d[o], f.op.bf.d[o] + f.op.bn.d[o]) {
            let a = f.li.d[i]
            if (f.gt.f.d[a] & FG_ADDR()) != 0 && f.gt.m.d[a] == 0 { return false }
        }
        // What left it on some paths, or in part, is marked
        f.mk.n = 0
        for i in irange(f.op.lf.d[o], f.op.lf.d[o] + f.op.ln.d[o]) { if !fl_marks(t, f, f.li.d[i], 0) { return false } }
        for i in irange(0, f.mk.n) { f.gt.clr.d[f.mk.d[i]] = 1 }
    }
    fl_tell(t, f, o, r, l, MU_WRITES(), 0)
    return true
}

fn fl_answer_op(mut t: Mt, mut f: FlState, o: int, there: int) {
    let k = f.op.k.d[o]
    let v = f.nd.v.d[f.op.n.d[o]]
    let r = f.nd.p.d[f.op.n.d[o]]
    if k == FO_WRITE() || k == FO_SET() { fl_tell(t, f, o, r, f.op.f.d[o] & FF_LOOSE(), MU_WRITES(), 0) }
    if (f.op.f.d[o] & FF_LATE()) != 0 {
        if k == FO_APPEND() { fl_tell(t, f, o, r, 2, MU_APPENDS(), if (f.op.f.d[o] & FF_KEPT()) != 0 { MF_OUT() } else { 0 }) }
        return
    }
    if k != FO_NEW() && k != FO_SET() && k != FO_DROP() && k != FO_APPEND() { return }
    let e = f.op.ev.d[o]
    let row = t.iv.pfirst.d[f.inst] + t.ev.pt.d[e]
    if k == FO_NEW() {
        let side = fl_new_side(t, f, v + (r << 32), (t.ev.op.d[e] >> 8) & 65535)
        t.dp.reg.d[row] = fl_uses(t, f, if side == 2 { f.vr.v.d[v] } else { f.vr.o.d[v] }, 1)
        return
    }
    let gives = fl_gives(t, f, o, there)
    t.dp.giv.d[row] = b2i(gives)
    if k == FO_APPEND() {
        t.dp.reg.d[row] = fl_uses(t, f, f.vr.o.d[v], 1)
        fl_tell(t, f, o, r, 2, MU_APPENDS(), if gives { 0 } else { MF_OUT() })
        return
    }
    t.dp.reg.d[row] = if gives { fl_uses(t, f, f.vr.o.d[v], 0) } else { f.vr.o.d[v] }
}

fn fl_answer_get(mut t: Mt, mut f: FlState, g: int) {
    let row = f.gt.pt.d[g]
    if row < 0 { return }
    let v = f.nd.v.d[f.gt.d.d[g]]
    let w = f.nd.v.d[f.gt.s.d[g]]
    let fl = f.gt.f.d[g]
    let m = f.gt.m.d[g]
    let own = (fl & (TR_OO() + TR_VO())) != 0
    let home = if own { f.vr.o.d[v] } else { f.vr.v.d[v] }
    t.dp.how.d[row] = m
    t.dp.giv.d[row] = 0
    t.dp.tmp.d[row] = f.vr.o.d[w]
    t.dp.reg.d[row] = if m != 0 { fl_uses(t, f, home, 1) } else { home }
    if m != 0 && (fl & FG_OUT()) != 0 && (fl & TR_OO()) != 0 && !fl_off(f, FX_KEEP()) {
        // The original of an element that left its container by a copy
        let o = f.gt.op.d[g]
        let p = f.nd.p.d[f.gt.s.d[g]]
        if f.vr.o.d[w] != MR_GIVEN() && f.vr.o.d[w] != MR_STATIC() {
            if fl_seen(t, f, o, p, 1, 0) == 0 - 1 || fl_off(f, FX_OUT()) {
                if fl_walk(t, f, o, p, 1, 1) == 0 - 1 {
                    t.dp.giv.d[row] = 1
                    t.dp.tmp.d[row] = fl_uses(t, f, f.vr.o.d[w], 0)
                    fl_tell(t, f, o, p, 1, MU_WRITES(), 0)
                }
            }
        }
    }
}

// Regions handed to callees
fn fl_answer_call(mut t: Mt, mut f: FlState, at: int) {
    let c = f.cl.d[at]
    let r = f.cl.d[at + 2]
    let pt = f.cl.d[at + 4]
    let to = t.ca.to.d[c]
    let n = t.ca.n.d[c]
    if mt_has(t, to, MU_ALLOC(), 0) { fl_fact(t, f, MU_ALLOC(), 0, 0, 0, 0, 0) }
    for i in irange(0, n) {
        let a = t.ca.a.d[t.ca.first.d[c] + i]
        if a < 0 || (t.ca.af.d[t.ca.first.d[c] + i] & MF_MUT()) == 0 { continue }
        let x = a & 4294967295
        t.dp.how.d[pt + i] = MH_BITS()
        t.dp.reg.d[pt + i] = if mt_wants_r(t, to, i) { fl_uses(t, f, f.vr.o.d[x], 0) } else { f.vr.o.d[x] }
    }
    if r >= 0 { t.dp.tmp.d[pt + n] = if mt_wants_d(t, to) { fl_uses(t, f, f.vr.o.d[r], 0) } else { f.vr.o.d[r] } }
}

fn fl_answers(mut t: Mt, mut f: FlState) {
    let count = fl_leavers(t, f)
    let w = (count + 63) >> 6
    let li = fl_still(t, f, count)
    let cur = li + f.bk.bn * w
    for g in irange(0, f.gt.d.n) { f.gt.clr.d[g] = 0 }
    for x in irange(0, f.bk.order.n) {
        let b = f.bk.order.d[x]
        for i in irange(0, w) { f.bk.bits.d[cur + i] = f.bk.bits.d[li + b * w + i] }
        for o in irange(f.bk.first.d[b], f.bk.first.d[b] + f.bk.n.d[b]) {
            let q = f.vr.q.d[f.nd.v.d[f.op.n.d[o]]]
            fl_answer_op(t, f, o, if q == 0 { 1 } else { b2i(bit_at(f.bk.bits, cur, q - 1)) })
            left_step(t, f, cur, o)
        }
    }
    for g in irange(0, f.gt.d.n) {
        fl_answer_get(t, f, g)
        if f.gt.pt.d[g] >= 0 { t.dp.clr.d[f.gt.pt.d[g]] = f.gt.clr.d[g] }
    }
    mut c = 0
    while c < f.cl.n {
        fl_answer_call(t, f, c)
        c += 5
    }
}

// ---- what refers to parameters when the function returns -------------------------------------------------------------------------------------------------
// Rows: op, path r in its variable, 1 = somewhere below, kind of memory there (1 owned, 2 seen); path in the output, kind there;
// 1 = every get on the way was a move. The marks 1 for "somewhere below" are common to both paths
fn flow_push(mut f: FlState, o: int, r: int, l: int, form: int, q: int, to: int, once: int) {
    for i in irange(0, f.rw.o.n) {
        if f.rw.o.d[i] == o && f.rw.r.d[i] == r && f.rw.l.d[i] == l && f.rw.g.d[i] == form && f.rw.x.d[i] == q && f.rw.y.d[i] == to && f.rw.z.d[i] == once { return }
    }
    ints_push(f.rw.o, o)
    ints_push(f.rw.r, r)
    ints_push(f.rw.l, l)
    ints_push(f.rw.g, form)
    ints_push(f.rw.x, q)
    ints_push(f.rw.y, to)
    ints_push(f.rw.z, once)
}

// Row i goes back through get h, transition tr
fn flow_behind(mut t: Mt, mut f: FlState, i: int, h: int, tr: int) {
    let r = f.rw.r.d[i]
    let d = f.nd.p.d[f.gt.d.d[h]]
    let s = f.nd.p.d[f.gt.s.d[h]]
    let fl = f.gt.f.d[h]
    mut l = bor(f.rw.l.d[i], b2i((fl & (FG_LD() + FG_LS())) != 0))
    mut from = s
    mut q = f.rw.x.d[i]
    if path_has(t, r, d) {
        if tr == TR_OO() || tr == TR_VV() { if l == 0 { from = path_move(t, r, d, s) } } else if r != d { l = 1 }
    } else if path_has(t, d, r) {
        if l == 0 { q = path_move(t, d, r, q) }
    } else { return }
    if t.pa.step.d[from] == PS_BELOW() {
        from = t.pa.up.d[from]
        l = 1
    }
    if t.pa.step.d[q] == PS_BELOW() {
        q = t.pa.up.d[q]
        l = 1
    }
    flow_push(f, f.gt.op.d[h], from, l, tr_from(tr), q, f.rw.y.d[i], b2i(f.rw.z.d[i] == 1 && tr == TR_OO() && fl_free(t, f, h)))
}

fn flow_fact(mut t: Mt, mut f: FlState, i: int, y: int) {
    let x = fl_var(f, f.rw.o.d[i])
    let k = f.vr.k.d[x]
    if k != MK_READ() && k != MK_MUT() && k != MK_STATIC() { return }
    let form = f.rw.g.d[i]
    let to = f.rw.y.d[i]
    mut fl = if form == 1 { if to == 1 { MV_OWN() } else { MF_LOOK() } } else if to == 1 { MF_THRU() } else { MV_SEE() }
    if f.rw.l.d[i] == 1 { fl += MF_BELOW() }
    let j = if f.vr.k.d[y] == MK_RESULT() { 0 - 1 } else { y }
    if k == MK_STATIC() {
        if form == 1 { fl_fact(t, f, MU_FLOWS(), 0 - 2, 0, j, f.rw.x.d[i], fl & 0 - 1 - MF_BELOW()) }
        return
    }
    if x == y && f.rw.r.d[i] == f.rw.x.d[i] && form == to && f.rw.l.d[i] == 0 { return }
    // Nothing the caller gets back sees what a `mut` parameter owns (rule V), so this one has got another value there since
    if k == MK_MUT() && form == 1 && to == 2 && f.vr.k.d[y] == MK_MUT() { fl += MF_OUT() }
    if f.rw.z.d[i] == 1 && form == 1 && to == 1 { fl += MF_KEEP() }
    fl_fact(t, f, MU_FLOWS(), x, f.rw.r.d[i], j, f.rw.x.d[i], fl)
}

fn fl_returns(mut t: Mt, mut f: FlState) {
    for o in irange(0, f.op.k.n) {
        if f.op.k.d[o] != FO_RET() { continue }
        let y = f.nd.v.d[f.op.n.d[o]]
        f.rw.o.n = 0 ; f.rw.r.n = 0 ; f.rw.l.n = 0 ; f.rw.g.n = 0 ; f.rw.x.n = 0 ; f.rw.y.n = 0 ; f.rw.z.n = 0
        for j in irange(f.op.bf.d[o], f.op.bf.d[o] + f.op.bn.d[o]) {
            let g = f.li.d[j]
            let has = fl_links(f, g)
            for b in irange(0, 4) {
                let tr = 1 << b
                if (has & tr) == 0 { continue }
                let s = f.nd.p.d[f.gt.s.d[g]]
                flow_push(f, f.gt.op.d[g], s, b2i((f.gt.f.d[g] & (FG_LD() + FG_LS())) != 0), tr_from(tr), f.nd.p.d[f.gt.d.d[g]], tr_to(tr), b2i(tr == TR_OO() && fl_free(t, f, g)))
            }
        }
        mut i = 0
        while i < f.rw.o.n && i < 3000 {
            flow_fact(t, f, i, y)
            let at = f.rw.o.d[i]
            for j2 in irange(f.op.bf.d[at], f.op.bf.d[at] + f.op.bn.d[at]) {
                let h = f.li.d[j2]
                let links = fl_links(f, h)
                for b2 in irange(0, 4) {
                    let tr2 = 1 << b2
                    if (links & tr2) != 0 && tr_to(tr2) == f.rw.g.d[i] { flow_behind(t, f, i, h, tr2) }
                }
            }
            i += 1
        }
        if i < f.rw.o.n { fl_general(t, f, y) }
    }
}

// Too many ways: output y may refer to everything that every parameter has
fn fl_general(mut t: Mt, mut f: FlState, y: int) {
    let j = if f.vr.k.d[y] == MK_RESULT() { 0 - 1 } else { y }
    for i in irange(0, f.npar) {
        if i == y { continue }
        fl_fact(t, f, MU_FLOWS(), i, 0, j, 0, MF_BELOW() + MV_OWN() + MV_SEE() + MF_LOOK() + MF_THRU())
    }
}

fn fl_summary(mut t: Mt, mut f: FlState) {
    for i in irange(0, f.npar) { if f.vr.own.d[i] == 1 { fl_fact(t, f, MU_TAKES(), i, 0, 0, 0, 0) } }
    fl_returns(t, f)
    mut w = 0
    while w < f.mine.n {
        let a = f.mine.d[w]
        let b = f.mine.d[w + 1]
        fl_fact(t, f, MU_OVER(), if a == MR_D() { 0 - 1 } else { 0 - 16 - a }, 0, if b == MR_D() { 0 - 1 } else { 0 - 16 - b }, 0, 0)
        w += 2
    }
}

// ---- instances without analysis ------------------------------------------------------------------------------------------------------------------------------
// Everything is a deep copy. Parameters and results have their own regions, everything else goes into the region of the task
fn fl_coarse_home(f: FlState, v: int) -> int {
    let k = f.vr.k.d[v]
    if k == MK_MUT() { return MR_P(v) }
    if k == MK_RESULT() { return MR_D() }
    if k == MK_SHARED() { return MR_S(v) }
    return MR_TASK()
}
fn fl_coarse(mut t: Mt, mut f: FlState) {
    for g in irange(0, f.gt.d.n) {
        let row = f.gt.pt.d[g]
        if row < 0 { continue }
        let v = f.nd.v.d[f.gt.d.d[g]]
        t.dp.how.d[row] = if (f.gt.f.d[g] & FG_RES()) != 0 && (f.gt.f.d[g] & FG_NEED()) == 0 { MH_BITS() } else { MH_DEEP() }
        t.dp.reg.d[row] = fl_uses(t, f, fl_coarse_home(f, v), 1)
        t.dp.tmp.d[row] = MR_TASK()
        t.dp.giv.d[row] = 0
    }
    for o in irange(0, f.op.k.n) {
        let k = f.op.k.d[o]
        if (f.op.f.d[o] & FF_LATE()) != 0 || (k != FO_NEW() && k != FO_SET() && k != FO_DROP() && k != FO_APPEND()) { continue }
        let at = t.iv.pfirst.d[f.inst] + t.ev.pt.d[f.op.ev.d[o]]
        t.dp.reg.d[at] = fl_uses(t, f, fl_coarse_home(f, f.nd.v.d[f.op.n.d[o]]), 1)
        t.dp.giv.d[at] = 0
    }
    mut c = 0
    while c < f.cl.n {
        let call = f.cl.d[c]
        let r = f.cl.d[c + 2]
        let pt = f.cl.d[c + 4]
        let n = t.ca.n.d[call]
        for i in irange(0, n) {
            let a = t.ca.a.d[t.ca.first.d[call] + i]
            if a < 0 || (t.ca.af.d[t.ca.first.d[call] + i] & MF_MUT()) == 0 { continue }
            t.dp.how.d[pt + i] = MH_BITS()
            t.dp.reg.d[pt + i] = fl_uses(t, f, fl_coarse_home(f, a & 4294967295), 0)
        }
        if r >= 0 { t.dp.tmp.d[pt + n] = MR_TASK() }
        c += 5
    }
    for p in irange(0, f.npar) {
        if f.vr.k.d[p] != MK_MUT() { continue }
        fl_fact(t, f, MU_WRITES(), p, 0, 0, 0, MF_BELOW())
    }
}

// ---- one instance -------------------------------------------------------------------------------------------------------------------------------------------------
// Gives the number of new facts
// Every value that goes into a variable, a container or a result is a copy. A temporary may share what it was read from for the moment it lives, and
// what was just made is not copied again: there the rules decide. But what comes out of a temporary that shares is copied
fn fl_taken(t: Mt, mut f: FlState) {
    mut shares = ints_new(f.vn + 1)
    ints_fill(shares, f.vn + 1, 0)
    mut again = true
    while again {
        again = false
        for g in irange(0, f.gt.d.n) {
            let to = f.nd.v.d[f.gt.d.d[g]]
            if fl_traced(t, f, g) && f.vr.k.d[to] == MK_TEMP() && shares.d[to] == 0 && fl_borrowed(f, shares, f.nd.v.d[f.gt.s.d[g]]) {
                shares.d[to] = 1
                again = true
            }
        }
    }
    for h in irange(0, f.gt.d.n) {
        let dest = f.vr.k.d[f.nd.v.d[f.gt.d.d[h]]]
        // An owner that is not used again moves in this mode too: a copy of a list has no room behind its elements, and the library counts on it
        let last = (f.gt.f.d[h] & TR_OO()) != 0 && fl_free(t, f, h)
        if fl_traced(t, f, h) && dest != MK_TEMP() && fl_can(f, h) && !last && fl_borrowed(f, shares, f.nd.v.d[f.gt.s.d[h]]) { fl_copy(f, h, MH_DEEP()) }
    }
}
// Does variable v hold what somebody else has too?
fn fl_borrowed(f: FlState, shares: Ints, v: int) -> bool { return f.vr.k.d[v] != MK_TEMP() || shares.d[v] == 1 }
// Is get g one of the trace, and not the argument of a call or a bare address?
fn fl_traced(t: Mt, f: FlState, g: int) -> bool {
    let o = f.gt.op.d[g]
    return o >= 0 && (f.gt.f.d[g] & FG_RAW()) == 0 && (t.ev.op.d[f.op.ev.d[o]] & 255) == ME_GET()
}

fn fl_one(mut t: Mt, mut f: FlState, inst: int) -> int {
    f.news = 0
    // Errors of an earlier round of the same group
    mut keep = 0
    mut i = 0
    while i < f.er.n {
        if f.er.d[i + 1] != inst {
            for j in irange(0, 4) { f.er.d[keep + j] = f.er.d[i + j] }
            keep += 4
        }
        i += 4
    }
    f.er.n = keep
    mut keep_cp = 0
    mut ci = 0
    while ci < f.cp.n {
        if f.cp.d[ci + 1] != inst {
            for j in irange(0, 5) { f.cp.d[keep_cp + j] = f.cp.d[ci + j] }
            keep_cp += 5
        }
        ci += 5
    }
    f.cp.n = keep_cp
    fl_build(t, f, inst)
    if f.coarse == 0 {
        if fl_off(f, FL_COPIES()) && (t.iv.flags.d[inst] & MI_MOVES()) == 0 { fl_taken(t, f) }
        fl_rounds(t, f)
        fl_answers(t, f)
        fl_summary(t, f)
    } else { fl_coarse(t, f) }
    if !fl_off(f, FL_COPIES()) {
        if f.coarse != 0 {
            ints_push(f.cp, FC_COARSE()) ; ints_push(f.cp, inst) ; ints_push(f.cp, 0 - 1) ; ints_push(f.cp, 0 - 1) ; ints_push(f.cp, 0)
        } else {
            for g in irange(0, f.gt.d.n) {
                if f.gt.m.d[g] != 0 && f.gt.pt.d[g] >= 0 && f.gt.wk.d[g] != 0 {
                    let gev = f.op.ev.d[f.gt.op.d[g]]
                    let fl = b2i(f.gt.m.d[g] == MH_DEEP()) + 2 * f.closed + 4 * b2i(f.gt.dep.d[g] > 0) + 8 * b2i((t.iv.flags.d[inst] & MI_ONCE()) != 0)
                    ints_push(f.cp, f.gt.wk.d[g]) ; ints_push(f.cp, inst) ; ints_push(f.cp, gev) ; ints_push(f.cp, f.gt.we.d[g]) ; ints_push(f.cp, fl)
                }
            }
        }
    }
    if !fl_off(f, FX_EXCL()) { fl_exclusive(t, f) }
    t.iv.state.d[inst] = 2
    return f.news
}

// ---- all instances: callees before callers, groups that call each other together ------------------------------------------------------------------------------------
struct FlOrder { num: Ints, low: Ints, at: Ints, on: Ints, open: Ints, st: Ints, count: int }

fn flow_solve(mut t: Mt, mut f: FlState) {
    let n = t.iv.state.n
    mut g = FlOrder { num: ints_new(n + 1), low: ints_new(n + 1), at: ints_new(n + 1), on: ints_new(n + 1), open: ints_new(64), st: ints_new(64), count: 0 }
    ints_fill(g.num, n, 0) ; ints_fill(g.low, n, 0) ; ints_fill(g.at, n, 0) ; ints_fill(g.on, n, 0)
    for i in irange(0, n) { if g.num.d[i] == 0 && t.iv.state.d[i] != 0 { fl_reach(t, f, g, i) } }
}

fn fl_enter(mut g: FlOrder, x: int) {
    g.count += 1
    g.num.d[x] = g.count
    g.low.d[x] = g.count
    g.on.d[x] = 1
    ints_push(g.open, x)
    ints_push(g.st, x)
}

fn fl_reach(mut t: Mt, mut f: FlState, mut g: FlOrder, root: int) {
    fl_enter(g, root)
    while g.st.n > 0 {
        let x = g.st.d[g.st.n - 1]
        if g.at.d[x] < t.iv.cn.d[x] {
            let y = t.ca.to.d[t.iv.cfirst.d[x] + g.at.d[x]]
            g.at.d[x] += 1
            if g.num.d[y] == 0 { fl_enter(g, y) } else if g.on.d[y] == 1 { g.low.d[x] = min2(g.low.d[x], g.num.d[y]) }
            continue
        }
        g.st.n -= 1
        if g.st.n > 0 {
            let up = g.st.d[g.st.n - 1]
            g.low.d[up] = min2(g.low.d[up], g.low.d[x])
        }
        if g.low.d[x] == g.num.d[x] { fl_group(t, f, g, x) }
    }
}

// The members of a group are the last ones in g.open, down to x
fn fl_group(mut t: Mt, mut f: FlState, mut g: FlOrder, x: int) {
    mut first = g.open.n - 1
    while g.open.d[first] != x { first -= 1 }
    let n = g.open.n
    mut again = true
    while again {
        again = false
        mut i = n - 1
        while i >= first {
            let y = g.open.d[i]
            i -= 1
            g.on.d[y] = 0
            if (t.iv.flags.d[y] & MI_EXTERN()) != 0 { continue }
            if t.iv.state.d[y] == 0 { if fl_unknown(t, y) { again = true } ; continue }
            if fl_one(t, f, y) > 0 { again = true }
        }
        if fl_off(f, FX_GROUP()) { again = false }
        if again && n - first == 1 { again = fl_calls_itself(t, x) }
    }
    g.open.n = first
}

fn fl_calls_itself(t: Mt, x: int) -> bool {
    for c in irange(t.iv.cfirst.d[x], t.iv.cfirst.d[x] + t.iv.cn.d[x]) { if t.ca.to.d[c] == x { return true } }
    return false
}

// An instance that was called and never walked: its result sees everything, what it may change it changes. 1 = that is new
fn fl_unknown(mut t: Mt, x: int) -> bool {
    mut fresh = mt_fact(t, x, MU_FRESH(), 0, 0, 0, 0, 0)
    for i in irange(0, 16) {
        if mt_fact(t, x, MU_FLOWS(), i, 0, 0 - 1, 0, MF_BELOW() + MF_LOOK() + MV_SEE() + MV_OWN()) { fresh = true }
        mt_fact(t, x, MU_WRITES(), i, 0, 0, 0, MF_BELOW())
        mt_fact(t, x, MU_NEWS(), i, 0, 0, 0, 0)
    }
    return fresh
}
