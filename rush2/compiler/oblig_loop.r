// Loops of the walk (oblig.r).
//
// A loop is walked once. At its head everything the loop may change gets a new, unknown value; at each place where control enters the head
// (the entry, the end of the body, every `continue`) the values that arrive there are written down. When the outermost loop is finished the
// prover hears which unknowns stand at which head and what they become, looks for invariants, and answers the goals inside all at once.
// Nothing is changed in the meantime: values and facts of a position stay as they are, so the position can be visited later.

struct ObLoops {
    // loops: number in the prover, loop around, label, join of the exits, join of the rounds of a body that runs as a closure or -1, last fact at the
    // head, node, record L_*, 1 = in the body of another function
    l: Ints, up: Ints, label: Ints, join: Ints, round: Ints, head: Ints, node: Ints, rec: Ints, qt: Ints,
    // hidden counter: unknown, first value, slot of the name it is shown under or -1, value there
    cu: Ints, cfrom: Ints, cslot: Ints, shown: Ints,
    // changed parts: first, number; edges: first, last, number; clauses at the head in e.pool, number, measure, guesses in e.pool (three for each)
    ent: Ints, nent: Ints, edge: Ints, last: Ints, count: Ints, inv: Ints, ninv: Ints, meas: Ints, gs: Ints,
    c: ObChanges, e: ObEdges, u: ObHeads, s: ObScan,
    apt: Apart           // rounds of par loops (oblig_par.r)
}
// What a loop changes: slot, levels whose lengths stay (0 = nothing stays), steps to the part, value of the part at the head
struct ObChanges { slot: Ints, keep: Ints, path: Ints, head: Ints }
// Ways into a head: last fact, values of the changed parts, clauses of invariants there, node, next edge
struct ObEdges { at: Ints, val: Ints, inv: Ints, node: Ints, next: Ints, pool: Ints }
// Unknowns at heads. Records: loop, record above or -1, number of the changed part or of the part of the record above.
// Terms: record, what (0 number, 1 run, 2 length, 3 elements of a run of runs), term, start of its next terms in pool
struct ObHeads { hl: Ints, hu: Ints, hk: Ints, tr: Ints, tw: Ints, tt: Ints, tn: Ints, pool: Ints }
// Search for changes. Found: slot, levels, path. Names that are other names of places (slot and root, path, levels, cap, type), own variables of the
// piece, functions that may be called. The path being made: root, levels, how many of them are certain, type, steps
struct ObScan { slot: Ints, keep: Ints, path: Ints, an: Ints, ap: Ints, al: Ints, ac: Ints, at: Ints, own: Ints, fns: Ints, w: Ints, pool: Ints,
                root: int, lev: int, cap: int, ty: int, way: Ints, lost: int, begin: int, tfrom: int, gfrom: int, body: Ints }

fn ob_loops_new() -> ObLoops {
    return ObLoops {
        l: ints_new(64), up: ints_new(64), label: ints_new(64), join: ints_new(64), round: ints_new(64), head: ints_new(64), node: ints_new(64), rec: ints_new(64), qt: ints_new(64),
        cu: ints_new(64), cfrom: ints_new(64), cslot: ints_new(64), shown: ints_new(64),
        ent: ints_new(64), nent: ints_new(64), edge: ints_new(64), last: ints_new(64), count: ints_new(64), inv: ints_new(64), ninv: ints_new(64), meas: ints_new(64), gs: ints_new(64),
        apt: apart_new(),
        c: ObChanges { slot: ints_new(256), keep: ints_new(256), path: ints_new(256), head: ints_new(256) },
        e: ObEdges { at: ints_new(128), val: ints_new(128), inv: ints_new(128), node: ints_new(128), next: ints_new(128), pool: ints_new(1024) },
        u: ObHeads { hl: ints_new(256), hu: ints_new(256), hk: ints_new(256), tr: ints_new(256), tw: ints_new(256), tt: ints_new(256), tn: ints_new(256), pool: ints_new(1024) },
        s: ObScan { slot: ints_new(64), keep: ints_new(64), path: ints_new(64), an: ints_new(64), ap: ints_new(64), al: ints_new(64), ac: ints_new(64), at: ints_new(64), own: ints_new(64),
                    fns: ints_new(16), w: ints_new(256), pool: ints_new(256), root: 0, lev: 0, cap: 0, ty: 0, way: ints_new(16), lost: 0, begin: 0, tfrom: 0, gfrom: 0, body: ints_new(16) } }
}

fn ob_loops_reset(mut q: ObLoops) {
    q.l.n = 0 ; q.up.n = 0 ; q.label.n = 0 ; q.join.n = 0 ; q.round.n = 0 ; q.head.n = 0 ; q.node.n = 0 ; q.rec.n = 0 ; q.qt.n = 0
    q.cu.n = 0 ; q.cfrom.n = 0 ; q.cslot.n = 0 ; q.shown.n = 0
    q.ent.n = 0 ; q.nent.n = 0 ; q.edge.n = 0 ; q.last.n = 0 ; q.count.n = 0 ; q.inv.n = 0 ; q.ninv.n = 0 ; q.meas.n = 0 ; q.gs.n = 0
    q.c.slot.n = 0 ; q.c.keep.n = 0 ; q.c.path.n = 0 ; q.c.head.n = 0
    q.e.at.n = 0 ; q.e.val.n = 0 ; q.e.inv.n = 0 ; q.e.node.n = 0 ; q.e.next.n = 0 ; q.e.pool.n = 0
    q.u.hl.n = 0 ; q.u.hu.n = 0 ; q.u.hk.n = 0 ; q.u.tr.n = 0 ; q.u.tw.n = 0 ; q.u.tt.n = 0 ; q.u.tn.n = 0 ; q.u.pool.n = 0
    q.s.pool.n = 0 ; q.s.w.n = 0 ; q.s.lost = 0 ; q.s.body.n = 0
    ints_push(q.s.pool, 0)
    ints_push(q.e.pool, 0)
    // Loop 0 is no loop
    loop_push(q)
}

fn loop_push(mut q: ObLoops) -> int {
    ints_push(q.up, 0) ; ints_push(q.label, 0) ; ints_push(q.join, 0 - 1) ; ints_push(q.round, 0 - 1) ; ints_push(q.head, 0) ; ints_push(q.node, 0) ; ints_push(q.rec, 0) ; ints_push(q.qt, 0)
    ints_push(q.cu, 0) ; ints_push(q.cfrom, 0) ; ints_push(q.cslot, 0 - 1) ; ints_push(q.shown, 0)
    ints_push(q.ent, q.c.slot.n) ; ints_push(q.nent, 0) ; ints_push(q.edge, 0 - 1) ; ints_push(q.last, 0 - 1) ; ints_push(q.count, 0)
    ints_push(q.inv, 0) ; ints_push(q.ninv, 0) ; ints_push(q.meas, 0) ; ints_push(q.gs, 0)
    return ints_push(q.l, 0)
}

// ---- unknowns at heads, and the age of all others ----------------------------------------------------------------------------
// The term t was just made for the unknown value v; what: 0 number, 1 run, 2 length, 3 elements of a run of runs
fn ob_new_unknown(mut o: Ob, v: int, what: int, t: int) {
    let age = o.v.ag.d[v]
    mut first = age
    while first < o.lp.l.n && o.lp.l.d[first] == 0 { first += 1 }
    if first < o.lp.l.n { pv_born(o.p, t, o.lp.l.d[first]) }
    // An unknown the prover does not hear about here counts as one of the present round: nothing is claimed about it
    if o.v.og.d[v] == 0 || o.lp.u.tt.n - o.lp.s.tfrom > 400 { return }
    ints_push(o.lp.u.tr, o.v.og.d[v] - 1)
    ints_push(o.lp.u.tw, what)
    ints_push(o.lp.u.tn, 0 - 1)
    ints_push(o.lp.u.tt, t)
}

// Part k of the unknown v at a head: its record + 1; 0 = so deep inside that nobody follows it
fn ob_head_part(mut o: Ob, v: int, k: int) -> int {
    let r = o.v.og.d[v] - 1
    mut up = r
    mut deep = 0
    while up >= 0 && deep < 5 { up = o.lp.u.hu.d[up] ; deep += 1 }
    if deep == 5 { return 0 }
    ints_push(o.lp.u.hl, o.lp.u.hl.d[r])
    ints_push(o.lp.u.hu, r)
    return ints_push(o.lp.u.hk, k) + 1
}

// What the head unknown with record r becomes on edge e
fn ob_at_edge(mut f: Front, mut o: Ob, r: int, e: int) -> int {
    let up = o.lp.u.hu.d[r]
    if up < 0 { return o.lp.e.pool.d[o.lp.e.val.d[e] + o.lp.u.hk.d[r]] }
    return ob_part(f, o, ob_at_edge(f, o, up, e), o.lp.u.hk.d[r])
}

fn ob_edge_term(mut f: Front, mut o: Ob, x: int, e: int) -> int {
    let v = ob_at_edge(f, o, o.lp.u.tr.d[x], e)
    let what = o.lp.u.tw.d[x]
    if what == 0 { return ob_term(f, o, v) }
    if what == 1 { return ob_run(f, o, v) }
    if what == 2 { return ob_len(f, o, v) }
    return ob_grid(f, o, v)
}

// ---- what a piece of the program may change -----------------------------------------------------------------------------------------------------
// Starts a search; afterwards ob_scan for each piece
fn ob_scan_begin(mut o: Ob) {
    o.lp.s.slot.n = 0 ; o.lp.s.keep.n = 0 ; o.lp.s.path.n = 0
    o.lp.s.an.n = 0 ; o.lp.s.ap.n = 0 ; o.lp.s.al.n = 0 ; o.lp.s.ac.n = 0 ; o.lp.s.at.n = 0 ; o.lp.s.own.n = 0 ; o.lp.s.fns.n = 0
}

fn ob_scan(mut f: Front, mut o: Ob, n: int) {
    if n == 0 { return }
    let base = o.lp.s.w.n
    ints_push(o.lp.s.w, n)
    // Children are visited in the order of the text, so that a second name is known before it is used
    while o.lp.s.w.n > base {
        o.lp.s.w.n -= 1
        let x = o.lp.s.w.d[o.lp.s.w.n]
        ob_scan_one(f, o, x)
        let from = o.lp.s.w.n
        kids(f.ast, o.lp.s.w, x)
        mut i = from
        mut j = o.lp.s.w.n - 1
        while i < j {
            let t = o.lp.s.w.d[i]
            o.lp.s.w.d[i] = o.lp.s.w.d[j]
            o.lp.s.w.d[j] = t
            i += 1
            j -= 1
        }
    }
}

fn ob_scan_one(mut f: Front, mut o: Ob, n: int) {
    let k = f.ast.k.d[n]
    let rf = f.ast.rf.d[n]
    if k == N_NAME() {
        if rk(rf) == RK_LOCAL() {
            mut v = o.cur.d[ob_slot(f, o, rnum(rf))]
            if v != 0 { if o.v.k.d[v] == VK_ALIAS() { v = ob_load(f, o, o.v.a.d[v]) } }
            if v != 0 { ob_scan_value(f, o, v) }
        }
        return
    }
    if k == P_BIND() || k == P_RUN() {
        if rk(rf) == RK_LOCAL() { ints_push(o.lp.s.own, ob_slot(f, o, rnum(rf))) }
        return
    }
    if k == N_ASSIGN() { ob_scan_target(f, o, f.ast.a.d[n]) ; return }
    if k == N_LET() { ob_scan_names(f, o, f.ast.a.d[n], f.ast.c.d[n], 0) ; return }
    if k == N_LETCOND() { ob_scan_names(f, o, f.ast.a.d[n], f.ast.b.d[n], 0) ; return }
    if k == N_IS() { ob_scan_names(f, o, f.ast.b.d[n], f.ast.a.d[n], 0) ; return }
    if k == N_FOR() { ob_scan_for(f, o, n) ; return }
    if k == N_MATCH() {
        let arms = f.ast.b.d[n]
        for i in irange(0, list_len(f.ast, arms)) { ob_scan_names(f, o, f.ast.a.d[list_at(f.ast, arms, i)], f.ast.a.d[n], 0) }
        return
    }
    if k == N_ARG() {
        let m = f.ast.a.d[n]
        if f.ast.k.d[m] == N_MUT() { ob_scan_change(f, o, m, ob_fixed_run(f, o, m) || ob_fixed_run(f, o, f.ast.a.d[m])) }
        return
    }
    if (k == N_CALL() || k == N_INDEX()) && rk(rf) == RK_METHOD() {
        if ob_changes_self(f, rnum(rf)) {
            let r = if k == N_CALL() { ob_before_dot(f, n) } else { f.ast.a.d[n] }
            ob_scan_change(f, o, r, ob_fixed_run(f, o, r))
        }
    }
}

fn ob_changes_self(mut f: Front, d: int) -> bool {
    if f.de.kind.d[d] != D_FN() { return false }
    if !sig(f, d) { return true }
    if info(f, d, I_NPAR()) == 0 { return false }
    return param_mut(f, d, 0)
}

// Is the value of n, as its parent sees it, a run whose length nobody can change?
fn ob_fixed_run(mut f: Front, mut o: Ob, n: int) -> bool {
    mut t = f.ast.ty.d[n]
    if f.ast.cv.d[n] != 0 { t = f.ast.cv.d[n] >> 32 }
    t = ob_sub(f, o, t)
    if f.ty.kind.d[t] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[t]) }
    return f.ty.kind.d[t] == K_MRUN() || f.ty.kind.d[t] == K_ARR()
}

// Functions inside of a value may run and change variables
fn ob_scan_value(mut f: Front, mut o: Ob, v: int) {
    let k = o.v.k.d[v]
    if k == VK_FN() || k == VK_BODY() {
        for i in irange(0, o.lp.s.fns.n) { if o.lp.s.fns.d[i] == v { return } }
        ints_push(o.lp.s.fns, v)
        // Its names belong to the activation that made it
        let act = o.x.act
        let d = o.x.d
        let base = o.x.base
        o.x.act = o.v.b.d[v]
        o.x.d = o.ac.d.d[o.x.act]
        o.x.base = o.ac.base.d[o.x.act]
        if k == VK_BODY() { ob_scan_for(f, o, o.v.a.d[v]) }
        ob_scan(f, o, f.ast.c.d[o.v.a.d[v]])
        o.x.act = act
        o.x.d = d
        o.x.base = base
        return
    }
    if k == VK_ALIAS() { return }
    let s = ob_shape(f, o, o.v.ty.d[v])
    if s != SH_PARTS() && s != SH_ENUM() { return }
    // Only values that were put together here can hold a closure that somebody knows
    if (k != VK_MAKE() && k != VK_PICK()) || !ob_holds_fn(f, o, o.v.ty.d[v]) { return }
    for j in irange(0, ob_nparts(f, o, o.v.ty.d[v])) {
        let p = ob_part(f, o, v, j)
        if p != 0 { ob_scan_value(f, o, p) }
    }
}

// Names bound by pattern p to parts of the place e (only when e is `mut place`)
fn ob_scan_names(mut f: Front, mut o: Ob, p: int, e: int, more: int) {
    if e == 0 { return }
    if f.ast.k.d[e] != N_MUT() { return }
    if !ob_path(f, o, f.ast.a.d[e]) { return }
    let from = ints_push(o.lp.s.pool, o.lp.s.way.n)
    for i in irange(0, o.lp.s.way.n) { ints_push(o.lp.s.pool, o.lp.s.way.d[i]) }
    ob_scan_bind(f, o, p, from, o.lp.s.lev + more)
}

fn ob_scan_bind(mut f: Front, mut o: Ob, p: int, path: int, lev: int) {
    if p == 0 { return }
    let k = f.ast.k.d[p]
    if k == P_BIND() || k == P_RUN() {
        if rk(f.ast.rf.d[p]) == RK_LOCAL() {
            ints_push(o.lp.s.an, ob_slot(f, o, rnum(f.ast.rf.d[p])))
            ints_push(o.lp.s.an, o.lp.s.root)
            ints_push(o.lp.s.ap, path)
            ints_push(o.lp.s.al, lev)
            ints_push(o.lp.s.ac, o.lp.s.cap)
            ints_push(o.lp.s.at, o.lp.s.ty)
        }
    }
    // Names inside of the pattern are somewhere inside of the place: only the lengths around it stay
    let cap = o.lp.s.cap
    o.lp.s.cap = min2(cap, lev)
    let base = o.wk.n
    kids(f.ast, o.wk, p)
    let to = o.wk.n
    for i in irange(base, to) { ob_scan_bind(f, o, o.wk.d[i], path, lev) }
    o.wk.n = base
    o.lp.s.cap = cap
}

fn ob_scan_target(mut f: Front, mut o: Ob, a: int) {
    if f.ast.k.d[a] == N_TUPLE() {
        let list = f.ast.a.d[a]
        for i in irange(0, list_len(f.ast, list)) { ob_scan_target(f, o, list_at(f.ast, list, i)) }
        return
    }
    if f.ast.k.d[a] == N_NAME() && rk(f.ast.rf.d[a]) != RK_LOCAL() { return }
    ob_scan_change(f, o, a, false)
}

// The place n changes; fixed: only its elements
fn ob_scan_change(mut f: Front, mut o: Ob, n: int, fixed: bool) {
    if !ob_path(f, o, n) { return }
    let keep = min2(o.lp.s.lev + b2i(fixed), o.lp.s.cap)
    // The same part again?
    for i in irange(0, o.lp.s.slot.n) {
        if o.lp.s.slot.d[i] == o.lp.s.root && ob_same_way(o, o.lp.s.path.d[i]) {
            o.lp.s.keep.d[i] = min2(o.lp.s.keep.d[i], keep)
            return
        }
    }
    ints_push(o.lp.s.slot, o.lp.s.root)
    ints_push(o.lp.s.keep, keep)
    ints_push(o.lp.s.path, o.lp.s.pool.n)
    ints_push(o.lp.s.pool, o.lp.s.way.n)
    for j in irange(0, o.lp.s.way.n) { ints_push(o.lp.s.pool, o.lp.s.way.d[j]) }
}

fn ob_same_way(o: Ob, path: int) -> bool {
    if o.lp.s.pool.d[path] != o.lp.s.way.n { return false }
    for i in irange(0, o.lp.s.way.n) { if o.lp.s.pool.d[path + 1 + i] != o.lp.s.way.d[i] { return false } }
    return true
}

// Which part of which variable the place n is: slot in root, steps in way, then lev times "an element of", type of the part. Steps go through runs:
// field x of the elements of ps is an element of part x of ps. Behind a call (m.entry(k), xs.chunks(3)) it is somewhere inside: only the lengths of
// the first cap levels stay. false = no variable
fn ob_path(mut f: Front, mut o: Ob, n: int) -> bool {
    let k = f.ast.k.d[n]
    let rf = f.ast.rf.d[n]
    if k == N_NAME() {
        if rk(rf) != RK_LOCAL() { return false }
        ob_path_slot(f, o, ob_slot(f, o, rnum(rf)), ob_sub(f, o, f.lo.ty.d[rnum(rf)]))
        return o.lp.s.root >= 0
    }
    if k == N_MUT() { return ob_path(f, o, f.ast.a.d[n]) }
    if (k == N_FIELD() && rk(rf) == RK_FIELD()) || k == N_TUPAT() {
        if !ob_path(f, o, f.ast.a.d[n]) { return false }
        ob_path_step(f, o, if rk(rf) == RK_FIELD() { rnum(rf) } else { f.ast.b.d[n] })
        return true
    }
    if k == N_INDEX() && rf == 0 {
        if !ob_path(f, o, f.ast.a.d[n]) { return false }
        // A part x[a..b] is as deep as x itself: its elements are elements of x
        let i = list_at(f.ast, f.ast.b.d[n], 0)
        mut part = f.ast.k.d[i] == N_RANGE()
        if !part {
            let it = ob_sub(f, o, f.ast.ty.d[i])
            if f.ty.kind.d[it] == K_NOM() { part = f.ty.a.d[it] == f.lang.d[LANG_RANGE()] }
        }
        if !part { o.lp.s.lev += 1 }
        return true
    }
    mut inner = 0
    if k == N_INDEX() { inner = f.ast.a.d[n] }
    if k == N_CALL() && rk(rf) == RK_METHOD() { inner = ob_before_dot(f, n) }
    if inner == 0 { return false }
    if !ob_path(f, o, inner) { return false }
    o.lp.s.cap = min2(o.lp.s.cap, o.lp.s.lev + b2i(ob_fixed_run(f, o, inner)))
    return true
}

fn FREE_CAP() -> int { return 1000000 }

fn ob_path_slot(mut f: Front, mut o: Ob, slot: int, ty: int) {
    for i in irange(0, o.lp.s.ap.n) {
        if o.lp.s.an.d[2 * i] == slot {
            // another name, given inside of the loop
            o.lp.s.root = o.lp.s.an.d[2 * i + 1]
            o.lp.s.lev = o.lp.s.al.d[i]
            o.lp.s.cap = o.lp.s.ac.d[i]
            o.lp.s.ty = o.lp.s.at.d[i]
            o.lp.s.way.n = 0
            let from = o.lp.s.ap.d[i]
            for m in irange(0, o.lp.s.pool.d[from]) { ints_push(o.lp.s.way, o.lp.s.pool.d[from + 1 + m]) }
            return
        }
    }
    let v = o.cur.d[slot]
    if v != 0 {
        if o.v.k.d[v] == VK_ALIAS() { ob_path_place(f, o, o.v.a.d[v]) ; return }
    }
    o.lp.s.root = slot
    o.lp.s.lev = 0
    o.lp.s.cap = FREE_CAP()
    o.lp.s.ty = if v != 0 { o.v.ty.d[v] } else { ty }
    o.lp.s.way.n = 0
}

fn ob_path_place(mut f: Front, mut o: Ob, pl: int) {
    let k = o.pl.k.d[pl]
    if k == PL_VAR() { ob_path_slot(f, o, o.pl.a.d[pl], o.pl.ty.d[pl]) ; return }
    if k == PL_TEMP() || k == 0 {
        o.lp.s.root = 0 - 1
        o.lp.s.lev = 0
        o.lp.s.cap = FREE_CAP()
        o.lp.s.way.n = 0
        o.lp.s.ty = TY_UNIT()
        return
    }
    ob_path_place(f, o, o.pl.up.d[pl])
    if k == PL_PART() { ob_path_step(f, o, o.pl.a.d[pl]) }
    if k == PL_AT() { o.lp.s.lev += 1 }
    // A name for a part of a run changes elements only; the levels count as if it were the run
    if k == PL_CUT() { o.lp.s.cap = max2(o.lp.s.cap, 0) }
    if k == PL_BEHIND() { o.lp.s.cap = min2(o.lp.s.cap, o.lp.s.lev) }
}

fn ob_path_step(mut f: Front, mut o: Ob, k: int) {
    if o.lp.s.root < 0 || o.lp.s.cap < FREE_CAP() { return }
    // The thing whose field is meant lies lev levels below the part
    mut t = o.lp.s.ty
    for i in irange(0, o.lp.s.lev) { t = ob_elem(f, o, t) }
    let s = ob_shape(f, o, t)
    if s != SH_PARTS() && s != SH_ENUM() { return }
    let step = k + max2(o.lp.s.lev - 1, 0)
    ints_push(o.lp.s.way, step)
    o.lp.s.ty = ob_part_ty(f, o, o.lp.s.ty, step)
}

// ---- forgetting what something changed ---------------------------------------------------------------------------------------------------
// Does computing n perhaps change a variable?
fn ob_changes(mut f: Front, mut o: Ob, n: int) -> bool {
    let k = f.ast.k.d[n]
    if k <= N_UNIT() || k == N_NAME() { return false }
    ob_scan_begin(o)
    ob_scan(f, o, n)
    return o.lp.s.slot.n > 0
}

// n runs in a way nobody follows
fn ob_forget(mut f: Front, mut o: Ob, n: int) {
    if o.x.dead != 0 || n == 0 { return }
    ob_scan_begin(o)
    ob_scan(f, o, n)
    ob_forget_found(f, o)
    // Functions that were made outside of n and are named in it have run with unknown arguments
    let base = o.wk.n
    for i in irange(0, o.lp.s.fns.n) { ints_push(o.wk, o.lp.s.fns.d[i]) }
    while o.wk.n > base {
        o.wk.n -= 1
        ob_poison(o, o.wk.d[o.wk.n])
    }
}

fn ob_forget_found(mut f: Front, mut o: Ob) {
    let lost = o.wk.n
    for i in irange(0, o.lp.s.slot.n) {
        let slot = o.lp.s.slot.d[i]
        if slot >= 0 && !ob_scan_own(o, slot) {
            let v = o.cur.d[slot]
            if v != 0 { let part = ob_follow(f, o, v, o.lp.s.path.d[i]) ; if part > 0 { if ob_holds_fn(f, o, o.v.ty.d[part]) { ints_push(o.wk, part) } } }
            if v != 0 { ob_set(o, slot, ob_renew(f, o, v, o.lp.s.path.d[i], 0, o.lp.s.keep.d[i], 0, ob_name(o, NK_SLOT(), slot, 0))) }
        }
    }
    // Behind the loop, because looking for what a closure changes writes over the list
    while o.wk.n > lost { o.wk.n -= 1 ; let c = o.wk.d[o.wk.n] ; ob_escape(f, o, c) }
}

fn ob_scan_own(o: Ob, slot: int) -> bool {
    for i in irange(0, o.lp.s.own.n) { if o.lp.s.own.d[i] == slot { return true } }
    return false
}

// v with the part at the end of path (from step i on) replaced by something unknown; og: record of the head it belongs to, 0 = none; name: what v is
fn ob_renew(mut f: Front, mut o: Ob, v: int, path: int, i: int, keep: int, og: int, name: int) -> int {
    if v == 0 { return 0 }
    if i < o.lp.s.pool.d[path] {
        let k = o.lp.s.pool.d[path + 1 + i]
        return ob_with(f, o, v, k, ob_renew(f, o, ob_part(f, o, v, k), path, i + 1, keep, og, ob_name(o, NK_PART(), name, o.v.ty.d[v] * 4096 + min2(k, 4095))))
    }
    let ty = o.v.ty.d[v]
    let h = ob_fresh(o, ty, name)
    o.v.og.d[h] = og
    if (keep > 0 || f.ty.kind.d[ty] == K_MRUN() || f.ty.kind.d[ty] == K_ARR()) && ob_shape(f, o, ty) == SH_RUN() {
        let grown = ob_len(f, o, v)
        o.v.ln.d[h] = grown
        for m in irange(0, keep - 1) { if ob_slots(f, o, h) != 0 { if m < ob_nparts(f, o, o.v.ty.d[v]) { ob_put(o, h, m, ob_part(f, o, v, m)) } } }
    }
    return h
}

// The name an unknown keeps when it gets another value
fn ob_like(o: Ob, v: int) -> int { if o.v.k.d[v] == VK_FRESH() { return o.v.a.d[v] } ; return 0 }

// ---- heads and edges ----------------------------------------------------------------------------------------------------------------------------
// The names of a `for` over places are second names; a container that gives places through iter_mut changes itself
fn ob_scan_for(mut f: Front, mut o: Ob, n: int) {
    let e = f.ast.b.d[n]
    ob_scan_names(f, o, f.ast.a.d[n], e, 1)
    if f.ast.k.d[e] == N_MUT() && (f.ast.cv.d[e] & 255) == CV_ITER() { ob_scan_change(f, o, e, false) }
}

// Begins the loop at node n whose rounds run the pieces a and b, perhaps through functions inside of the value seq
fn ob_loop_open(mut f: Front, mut o: Ob, n: int, rec: int, a: int, b: int, seq: int) -> int {
    if o.x.nloop == 0 {
        o.lp.s.begin = o.lp.l.n
        o.lp.s.tfrom = o.lp.u.tt.n
        o.lp.s.gfrom = o.go.n.n
        o.lp.s.lost = 0
    }
    ob_scan_begin(o)
    if f.ast.k.d[n] == N_FOR() { ob_scan_for(f, o, n) }
    ob_scan(f, o, a)
    ob_scan(f, o, b)
    if seq != 0 { ob_scan_value(f, o, seq) }
    let q = loop_push(o.lp)
    o.lp.up.d[q] = o.x.lp
    o.lp.node.d[q] = n
    o.lp.rec.d[q] = rec
    pr_open(f, o, q)
    o.lp.label.d[q] = loop_rec(f.ast, rec, L_LABEL())
    o.lp.qt.d[q] = o.x.quiet
    ob_loop_changes(o, q)
    return q
}

// Copies what the search has found, without the parts of parts that change as a whole
fn ob_loop_changes(mut o: Ob, q: int) {
    for i in irange(0, o.lp.s.slot.n) {
        let slot = o.lp.s.slot.d[i]
        mut use = slot >= 0
        if use { use = o.cur.d[slot] != 0 && !ob_scan_own(o, slot) }
        if use {
            for j in irange(0, o.lp.s.slot.n) {
                if use && j != i && o.lp.s.slot.d[j] == slot && ob_way_below(o, o.lp.s.path.d[j], o.lp.s.path.d[i]) {
                    use = false
                    // What is written below it does not make it keep more
                    o.lp.s.keep.d[j] = min2(o.lp.s.keep.d[j], o.lp.s.keep.d[i])
                }
            }
        }
        if use {
            ints_push(o.lp.c.slot, slot)
            ints_push(o.lp.c.keep, i)
            ints_push(o.lp.c.path, o.lp.s.path.d[i])
            ints_push(o.lp.c.head, 0)
            o.lp.nent.d[q] += 1
        }
    }
    for m in irange(o.lp.ent.d[q], o.lp.c.slot.n) { o.lp.c.keep.d[m] = o.lp.s.keep.d[o.lp.c.keep.d[m]] }
}

// Does path p begin with the shorter path q?
fn ob_way_below(o: Ob, q: int, p: int) -> bool {
    let n = o.lp.s.pool.d[q]
    if n >= o.lp.s.pool.d[p] { return false }
    for i in irange(0, n) { if o.lp.s.pool.d[q + 1 + i] != o.lp.s.pool.d[p + 1 + i] { return false } }
    return true
}

// The entry has been recorded: from here on the changed parts are unknown
fn ob_loop_head(mut f: Front, mut o: Ob, q: int) {
    let from = o.lp.ent.d[q]
    // Closures inside of what changes are forgotten with it (`it.next()` on a chain): from now on they may run at any time
    for c in irange(0, o.lp.nent.d[q]) {
        let old = ob_follow(f, o, o.cur.d[o.lp.c.slot.d[from + c]], o.lp.c.path.d[from + c])
        ob_escape(f, o, old)
    }
    ints_set(o.lp.l, q, pv_loop(o.p))
    for i in irange(0, o.lp.nent.d[q]) {
        let slot = o.lp.c.slot.d[from + i]
        let v = o.cur.d[slot]
        ints_push(o.lp.u.hl, q)
        ints_push(o.lp.u.hu, 0 - 1)
        let r = ints_push(o.lp.u.hk, i)
        let w = ob_renew(f, o, v, o.lp.c.path.d[from + i], 0, o.lp.c.keep.d[from + i], r + 1, ob_name(o, NK_SLOT(), slot, 0))
        ob_set(o, slot, w)
        let grown = ob_follow(f, o, w, o.lp.c.path.d[from + i])
        o.lp.c.head.d[from + i] = grown
    }
    ob_total_heads(f, o, q)
    ob_fact(o, 0 - 1 - q)
    o.lp.head.d[q] = o.x.here
    o.x.nloop += 1
    o.x.lp = q
}

fn ob_follow(mut f: Front, mut o: Ob, v: int, path: int) -> int {
    mut x = v
    for i in irange(0, o.lp.s.pool.d[path]) { x = ob_part(f, o, x, o.lp.s.pool.d[path + 1 + i]) }
    return x
}

// Control goes from here to the head of loop q
fn ob_edge(mut f: Front, mut o: Ob, q: int, n: int) {
    if o.x.dead != 0 { return }
    let from = o.lp.ent.d[q]
    let at = o.lp.e.pool.n
    ints_room(o.lp.e.pool, o.lp.nent.d[q])
    for i in irange(0, o.lp.nent.d[q]) { ints_push(o.lp.e.pool, 0) }
    for j in irange(0, o.lp.nent.d[q]) {
        let v = ob_follow(f, o, ob_get(f, o, o.lp.c.slot.d[from + j]), o.lp.c.path.d[from + j])
        o.lp.e.pool.d[at + j] = v
    }
    let first = o.lp.edge.d[q] < 0
    let clauses = ob_edge_clauses(f, o, q, n, first)
    ints_push(o.lp.e.val, at)
    ints_push(o.lp.e.node, n)
    ints_push(o.lp.e.inv, clauses)
    ints_push(o.lp.e.at, o.x.here)
    let e = ints_push(o.lp.e.next, 0 - 1)
    if first { o.lp.edge.d[q] = e } else { o.lp.e.next.d[o.lp.last.d[q]] = e }
    o.lp.last.d[q] = e
    o.lp.count.d[q] += 1
}

// ---- invariants and measures of the author --------------------------------------------------------------------------------------------------------
fn ob_inv_list(f: Front, o: Ob, q: int) -> int { return if ob_is_par(f, o.lp.rec.d[q]) { 0 } else { loop_rec(f.ast, o.lp.rec.d[q], L_INV()) } }
fn ob_is_par(f: Front, rec: int) -> bool { return loop_rec(f.ast, rec, L_PAR()) != 0 && loop_rec(f.ast, rec, L_PAR()) != L_STRICT() }

// Behind the clauses of the author at loop q come those of the loops around it, four at most, as guesses: what an outer loop keeps, the inner one
// often has to keep as well (`for w in next { queue.push(w) }`). Nothing is owed or told about them
fn ob_inv_count(f: Front, o: Ob, q: int) -> int {
    mut n = list_len(f.ast, ob_inv_list(f, o, q))
    if o.x.act != 0 || o.x.quiet != 0 || ob_is_par(f, o.lp.rec.d[q]) { return n }
    let own = n
    mut u = o.lp.up.d[q]
    while u > 0 && n < own + 4 { n += list_len(f.ast, ob_inv_list(f, o, u)) ; u = o.lp.up.d[u] }
    return min2(n, own + 4)
}
fn ob_inv_nth(f: Front, o: Ob, q: int, i0: int) -> int {
    mut i = i0
    mut u = q
    while u > 0 {
        let list = ob_inv_list(f, o, u)
        if i < list_len(f.ast, list) { return list_at(f.ast, list, i) }
        i -= list_len(f.ast, list)
        u = o.lp.up.d[u]
    }
    return 0
}

// par for: the invariant speaks about one round and is owed at its end, wherever that is. Nothing is known at the head
fn ob_par_says(mut f: Front, mut o: Ob, q: int, n: int) {
    if o.x.dead != 0 || o.x.quiet != 0 || !ob_is_par(f, o.lp.rec.d[q]) { return }
    let list = loop_rec(f.ast, o.lp.rec.d[q], L_INV())
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        let e = ob_clause_of(f, c)
        if o.x.dead == 0 { ob_register(f, o, e, GO_INV(), ob_claim(f, o, e), n, c, b2i(!ob_cheap(f, o, e))) }
    }
}

// Is the clause a fact at the head because it is tested there, or because nothing of this function may stay open?
fn ob_inv_hard(mut f: Front, mut o: Ob, e: int) -> bool {
    if o.x.strict != 0 && o.x.quiet == 0 { return true }
    return ob_tested(f, o, e, BT_LOOP())
}

// The clauses with the values that arrive at the head on this edge. Hard ones are goals here; of the others the prover looks for the largest set that
// every edge keeps, their formulas are written down in e.pool
fn ob_edge_clauses(mut f: Front, mut o: Ob, q: int, n: int, first: bool) -> int {
    let own = list_len(f.ast, ob_inv_list(f, o, q))
    let count = ob_inv_count(f, o, q)
    if count == 0 && en_list(f, o, q) == 0 { return 0 }
    let at = o.lp.e.pool.n
    for i in irange(0, count) { ints_push(o.lp.e.pool, 0) }
    for j in irange(0, count) {
        let c = ob_inv_nth(f, o, q, j)
        let e = ob_clause_of(f, c)
        let owed = ob_claim(f, o, e)
        o.lp.e.pool.d[at + j] = owed
        if j < own && ob_inv_hard(f, o, e) && o.x.quiet == 0 { ob_register(f, o, e, GO_INV(), owed, n, c, b2i(!ob_cheap(f, o, e))) }
    }
    if !first { ob_shrinks(f, o, en_list(f, o, q), o.lp.meas.d[q], n) }
    return at
}

// At the head: what the author says about every round. A clause that is tested there, or must be proved, is a fact; one that nobody tests becomes a
// fact when the prover has shown it for every edge
fn ob_loop_clauses(mut f: Front, mut o: Ob, q: int) {
    let own = list_len(f.ast, ob_inv_list(f, o, q))
    let count = ob_inv_count(f, o, q)
    let at = o.lp.e.pool.n
    // Places for the guesses of ob_call_guesses behind them
    o.lp.inv.d[q] = at
    o.lp.ninv.d[q] = count + 4
    for i in irange(0, count + 4) { ints_push(o.lp.e.pool, 0) }
    for j in irange(0, count) {
        let e = ob_clause_of(f, ob_inv_nth(f, o, q, j))
        if j < own && ob_inv_hard(f, o, e) {
            // Behind the largest number (for i in a..=int.MAX) the counter has no value, so nobody tests the clause there
            let shown = o.lp.shown.d[q]
            let x = ob_clause(f, o, e)
            mut fits = f_true(o.p)
            if o.lp.cslot.d[q] >= 0 && shown != 0 { fits = ob_fits(f, o, o.lp.cu.d[q], o.v.ty.d[shown]) }
            if fits != f_true(o.p) { if ob_sure(o, fits) { fits = f_true(o.p) } }
            ob_fact(o, if fits == f_true(o.p) { x } else { f_implies(o.p, fits, x) })
        } else {
            let owed = ob_claim(f, o, e)
            o.lp.e.pool.d[at + j] = owed
            if j < own { ob_soft(o, ob_clause(f, o, e)) }
        }
    }
    ob_call_guesses(f, o, q, at + count)
    let grown = ob_measure(f, o, en_list(f, o, q))
    o.lp.meas.d[q] = grown
    en_loop(f, o, q)
}

// What a `prove fn` demands that is called in the loop is a guess for the head too: often the function gives back what it demands, and then nobody
// has to write it at the loop. Four at most; nothing is owed or told about them
fn ob_call_guesses(mut f: Front, mut o: Ob, q: int, at: int) {
    if o.sm.lean != 0 || o.x.quiet != 0 || o.x.act != 0 || ob_is_par(f, o.lp.rec.d[q]) || o.lp.node.d[q] <= 0 { return }
    let base = o.sm.todo.n
    ints_push(o.sm.todo, o.lp.node.d[q])
    mut left = 4
    while o.sm.todo.n > base {
        o.sm.todo.n -= 1
        let x = o.sm.todo.d[o.sm.todo.n]
        let rf = f.ast.rf.d[x]
        if left > 0 && f.ast.k.d[x] == N_CALL() && (rk(rf) == RK_DECL() || rk(rf) == RK_METHOD()) {
            if ob_is_strict(f, rnum(rf)) { left -= ob_call_guess(f, o, at + 4 - left, x, rnum(rf), left) }
        }
        kids(f.ast, o.sm.todo, x)
    }
}

fn ob_call_guess(mut f: Front, mut o: Ob, at: int, n: int, d: int, left: int) -> int {
    let list = ob_clauses(f, d)
    if list_len(f.ast, list) == 0 || !sig(f, d) || o.x.dead != 0 { return 0 }
    let act = o.x.act
    let cl = o.x.cl
    let def = o.x.def
    let qd = o.k.qd
    let mark = o.jn.n
    o.x.cl = 1
    let a = ob_act_new(f, o, d, ob_sub_list(f, o, f.ast.xt.d[n]))
    let slots = o.ac.base.d[a]
    let method = rk(f.ast.rf.d[n]) == RK_METHOD()
    for i in irange(0, info(f, d, I_NPAR())) {
        let e = if method && i == 0 { ob_before_dot(f, n) } else { ob_arg_node(f, n, i - b2i(method)) }
        let v = if ob_is_path(f, o, e) { ob_expr(f, o, if f.ast.k.d[e] == N_MUT() { f.ast.a.d[e] } else { e }) } else { 0 }
        let plain = ob_plain(f, o, v)
        o.cur.d[slots + i] = plain
        o.ent.d[slots + i] = plain
    }
    mut made = 0
    for j in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, j)
        if f.ast.a.d[c] == CL_REQUIRES() && made < left && o.x.dead == 0 {
            ob_act_enter(o, a)
            let owed = ob_claim(f, o, f.ast.c.d[c])
            ob_act_enter(o, act)
            if owed != f_true(o.p) {
                o.lp.e.pool.d[at + made] = owed
                made += 1
            }
        }
    }
    ob_undo(o, mark)
    o.x.cl = cl
    o.x.def = def
    o.k.qd = qd
    o.x.dead = 0
    return made
}

// A variable that lives at the head, or a field of one
fn ob_is_path(mut f: Front, mut o: Ob, e0: int) -> bool {
    if e0 <= 0 { return false }
    mut e = if f.ast.k.d[e0] == N_MUT() { f.ast.a.d[e0] } else { e0 }
    if f.ast.k.d[e] == N_INT() { return true }
    while f.ast.k.d[e] == N_FIELD() && f.ast.a.d[e] != 0 && rk(f.ast.rf.d[e]) == RK_FIELD() { e = f.ast.a.d[e] }
    if f.ast.k.d[e] != N_NAME() || rk(f.ast.rf.d[e]) != RK_LOCAL() { return false }
    return o.cur.d[ob_slot(f, o, rnum(f.ast.rf.d[e]))] != 0
}

// The argument for parameter k behind self, 0 = it is not given
fn ob_arg_node(f: Front, n: int, k: int) -> int {
    let list = f.ast.b.d[n]
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        let at = if rk(f.ast.rf.d[a]) == RK_FIELD() { rnum(f.ast.rf.d[a]) - b2i(rk(f.ast.rf.d[n]) == RK_METHOD()) } else { i }
        if at == k { return f.ast.a.d[a] }
    }
    return 0
}

// The terms of `decreases`: start in o.lp.e.pool, 0 = none
fn ob_measure(mut f: Front, mut o: Ob, list: int) -> int {
    if (list >= 0 && list_len(f.ast, list) == 0) || o.x.dead != 0 { return 0 }
    let from = o.wk.n
    if list < 0 { ints_push(o.wk, 0 - list) } else { dec_items(f, list, o.wk) }
    let count = o.wk.n - from
    let at = o.lp.e.pool.n
    for i in irange(0, count) { ints_push(o.lp.e.pool, 0) }
    let cl = o.x.cl
    let def = o.x.def
    let qd = o.k.qd
    let mark = o.jn.n
    o.x.cl = 1
    for j in irange(0, count) {
        let e = o.wk.d[from + j]
        mut t = 0
        if list < 0 {
            // `while a < b`: b - a
            let x = ob_term(f, o, ob_expr(f, o, f.ast.b.d[e]))
            let y = ob_term(f, o, ob_expr(f, o, f.ast.c.d[e]))
            t = if f.ast.a.d[e] == OP_LT() || f.ast.a.d[e] == OP_LE() { t_sub(o.p, y, x) } else { t_sub(o.p, x, y) }
        } else { t = ob_term(f, o, ob_expr(f, o, e)) }
        o.lp.e.pool.d[at + j] = t
    }
    o.wk.n = from
    ob_undo(o, mark)
    o.x.cl = cl
    o.x.def = def
    o.k.qd = qd
    o.x.dead = 0
    return at
}

// Now the measure is smaller than `before`, and it was not negative: tuples are compared like words
fn ob_shrinks(mut f: Front, mut o: Ob, list: int, before: int, n: int) {
    if before == 0 { return }
    let now = ob_measure(f, o, list)
    if now == 0 { return }
    mut x = f_false(o.p)
    mut same = f_true(o.p)
    let from = o.wk.n
    if list >= 0 { dec_items(f, list, o.wk) }
    let count = if list < 0 { 1 } else { o.wk.n - from }
    o.wk.n = from
    for i in irange(0, count) {
        let a = o.lp.e.pool.d[before + i]
        let b = o.lp.e.pool.d[now + i]
        x = f_or(o.p, x, f_and(o.p, same, f_and(o.p, f_lt(o.p, b, a), f_le(o.p, t_int(o.p, 0), a))))
        same = f_and(o.p, same, ob_eq(o, a, b))
    }
    if o.x.quiet == 0 { ob_register(f, o, if list < 0 { 0 - list } else { list_at(f.ast, list, 0) }, GO_DEC(), x, n, 0, 0) }
}

// ---- totals: what a loop only adds up ------------------------------------------------------------------------------------------------------------------
// Integers of the rows of accum_scan that no loop around adds up already
fn ob_totals_open(mut f: Front, mut o: Ob, n: int) {
    if o.x.cl != 0 { return }
    let count = accum_scan(f, o.tt.acc, n)
    for r in irange(0, count) {
        let op = o.tt.acc.rows.d[r * AC_SIZE() + AC_OP()]
        let place = o.tt.acc.rows.d[r * AC_SIZE() + AC_PLACE()]
        if op == OP_ADD() && is_int_ty(ob_ty(f, o, place)) {
            if ob_total_at(f, o, place) < 0 {
                ints_push(o.tt.place, place)
                ints_push(o.tt.act, o.x.act)
                ints_push(o.tt.lp, n)
                ints_push(o.tt.from, o.tt.nodes.n)
                ints_push(o.tt.gfrom, o.tt.goals.n)
            }
        }
    }
}

// The total that the place a of the present body is, -1 = none
fn ob_total_at(f: Front, o: Ob, a: int) -> int {
    mut i = o.tt.place.n - 1
    while i >= 0 {
        if o.tt.act.d[i] == o.x.act && o.tt.place.d[i] != 0 { if place_root(f.ast, a) != 0 && place_same(f.ast, o.tt.place.d[i], a) { return i } }
        i -= 1
    }
    return 0 - 1
}

// The values of open totals at the head of loop q have no limits: nobody has asked yet whether they fit
fn ob_total_heads(mut f: Front, mut o: Ob, q: int) {
    if o.tt.place.n == 0 { return }
    let from = o.lp.ent.d[q]
    for i in irange(0, o.tt.place.n) {
        if o.tt.place.d[i] != 0 && o.tt.act.d[i] == o.x.act {
            mut found = false
            if ob_path(f, o, o.tt.place.d[i]) {
                for j in irange(from, from + o.lp.nent.d[q]) {
                    let h = o.lp.c.head.d[j]
                    if h != 0 && o.lp.c.slot.d[j] == o.lp.s.root && ob_same_way(o, o.lp.c.path.d[j]) { if o.v.k.d[h] == VK_FRESH() { o.v.b.d[h] = 1 ; found = o.lp.s.lev == 0 } }
                }
            }
            // `for x in mut xs { for i in a { x += i } }`: a part of a run. Its type would limit it at the head although nobody has tested it there
            if !found && o.lp.node.d[q] == o.tt.lp.d[i] { while o.tt.lost.n <= i { ints_push(o.tt.lost, 0) } ; o.tt.lost.d[i] = o.tt.place.d[i] }
        }
    }
}

// Behind the loop n: each of its totals has to fit into its type. Every statement that adds to it gets the answers of all ways out
fn ob_totals_close(mut f: Front, mut o: Ob, n: int) {
    while o.tt.place.n > 0 {
        let i = o.tt.place.n - 1
        if o.tt.lp.d[i] != n || o.tt.act.d[i] != o.x.act { return }
        ob_total_fits(f, o, i)
        let from = o.tt.gfrom.d[i]
        ob_total_names(o, i)
        for m in irange(o.tt.from.d[i] / 2, o.tt.nodes.n / 2) {
            if o.tt.nodes.d[2 * m] == i {
                for r in irange(from / 2, o.tt.goals.n / 2) { if o.tt.goals.d[2 * r] == i { ob_total_answer(o, o.tt.goals.d[2 * r + 1], o.tt.nodes.d[2 * m + 1]) } }
            }
        }
        o.tt.place.n = i
        o.tt.act.n = i
        o.tt.lp.n = i
        o.tt.from.n = i
        o.tt.gfrom.n = i
        if i == 0 { o.tt.nodes.n = 0 ; o.tt.goals.n = 0 }
    }
}

// A jump to loop q, or out of the function (q = 0): the totals of the loops that end by it have to fit
fn ob_totals_leave(mut f: Front, mut o: Ob, q: int) {
    mut i = o.tt.place.n - 1
    while i >= 0 {
        if o.tt.act.d[i] == o.x.act {
            mut y = q
            while y > 0 && o.lp.node.d[y] != o.tt.lp.d[i] { y = o.lp.up.d[y] }
            if y > 0 { return }
            ob_total_fits(f, o, i)
        }
        i -= 1
    }
}

// Here total i has to fit into its type. The goal belongs to the place where the loop changes it first; which statements add to it is known at the end
fn ob_total_fits(mut f: Front, mut o: Ob, i: int) {
    if o.x.dead != 0 || o.x.quiet != 0 { return }
    let place = o.tt.place.d[i]
    let v = ob_load(f, o, ob_where(f, o, place))
    let g = o.go.n.n
    if i < o.tt.lost.n { if o.tt.lost.d[i] == place { ints_push(o.tt.goals, i) ; ints_push(o.tt.goals, 0 - 2) ; return } }
    if v != 0 { ob_goal(f, o, 0 - place, GO_OVER(), ob_fits(f, o, ob_term(f, o, v), o.v.ty.d[v])) }
    ints_push(o.tt.goals, i)
    ints_push(o.tt.goals, if v == 0 { 0 - 2 } else { if o.go.n.n == g { 0 - 1 } else { g } })
}

// The goals of total i stand at the first statement that adds to it
fn ob_total_names(mut o: Ob, i: int) {
    mut first = 0
    for j in irange(o.tt.from.d[i] / 2, o.tt.nodes.n / 2) { if o.tt.nodes.d[2 * j] == i && first == 0 { first = o.tt.nodes.d[2 * j + 1] } }
    for m in irange(o.tt.gfrom.d[i] / 2, o.tt.goals.n / 2) {
        let g = o.tt.goals.d[2 * m + 1]
        if o.tt.goals.d[2 * m] == i && g >= 0 && first != 0 {
            o.go.n.d[g] = first
            o.go.pos.d[g] = first
        }
    }
}

// The answer to goal g also counts for `node`: -1 = proved without a goal, -2 = nothing is known
fn ob_total_answer(mut o: Ob, g: int, node: int) {
    if g < 0 { ob_answer(o, node, GO_OVER(), if g == 0 - 1 { OUT_PROVED() } else { OUT_KEPT() }, 0 - 1) ; return }
    if o.go.out.d[g] != OUT_NONE() { ob_answer(o, node, GO_OVER(), o.go.out.d[g], g) ; return }
    ints_push(o.go.also, g)
    ints_push(o.go.also, node)
}

// ---- the end of a loop --------------------------------------------------------------------------------------------------------------------------------
// All ways out have come together. When this was the outermost loop everything inside is decided now
fn ob_loop_close(mut f: Front, mut o: Ob, q: int) {
    o.x.nloop -= 1
    o.x.lp = o.lp.up.d[q]
    if o.x.nloop > 0 { return }
    let here = o.x.here
    let dead = o.x.dead
    o.x.dead = 0
    if o.lp.s.lost == 0 {
        // Without a search for invariants what is not decided stays tested
        if o.sm.lean != 0 {
            for z in irange(o.lp.s.gfrom, o.go.n.n) { if o.go.out.d[z] == OUT_NONE() { ob_finish(o, z, OUT_KEPT()) } }
            tl_judge(o, true)
        } else { ob_solve(f, o) }
        o.x.dead = dead
        ob_goto(o, here)
        return
    }
    // Something that changes variables has got out of sight inside: nothing in these loops can be decided, and only what was known before is certain
    for g in irange(o.lp.s.gfrom, o.go.n.n) { if o.go.out.d[g] == OUT_NONE() { ob_finish(o, g, OUT_KEPT()) } }
    tl_judge(o, true)
    o.x.dead = dead
    let first = o.lp.edge.d[q]
    if first >= 0 { ob_goto(o, o.lp.e.at.d[first]) }
    let held = o.wk.n
    for y in irange(o.lp.s.begin, o.lp.l.n) {
        for i in irange(0, o.lp.nent.d[y]) {
            let slot = o.lp.c.slot.d[o.lp.ent.d[y] + i]
            if o.cur.d[slot] != 0 { ob_closures_in(f, o, o.cur.d[slot]) }
            if o.cur.d[slot] != 0 { ob_set(o, slot, ob_fresh(o, o.v.ty.d[o.cur.d[slot]], 0)) }
        }
    }
    while o.wk.n > held { o.wk.n -= 1 ; let c = o.wk.d[o.wk.n] ; ob_escape(f, o, c) }
    o.lp.s.lost = 0
}

// Numbers inside of v become unknowns of their own, so that the prover can tell what a loop does with them
fn ob_force(mut f: Front, mut o: Ob, v: int, deep: int) {
    if v == 0 || o.lp.u.tt.n - o.lp.s.tfrom > 160 { return }
    let s = ob_shape(f, o, o.v.ty.d[v])
    if s == SH_INT() { ob_term(f, o, v) ; return }
    if s == SH_RUN() {
        ob_len(f, o, v)
        if ob_is_leaf_run(f, o, o.v.ty.d[v]) { ob_run(f, o, v) ; return }
    }
    if deep == 0 || s == SH_THING() || s == SH_FLOAT() || s == SH_FN() { return }
    let n = ob_nparts(f, o, o.v.ty.d[v])
    for i in irange(0, min2(n, 24)) { ob_force(f, o, ob_part(f, o, v, i), deep - 1) }
}

fn ob_solve(mut f: Front, mut o: Ob) {
    let first = o.lp.s.begin
    let end = o.lp.l.n
    for q in irange(first, end) { for i in irange(0, o.lp.nent.d[q]) { ob_force(f, o, o.lp.c.head.d[o.lp.ent.d[q] + i], 3) } }
    // What each unknown becomes on each edge. This may ask for more unknowns of heads, they are appended
    mut x = o.lp.s.tfrom
    while x < o.lp.u.tt.n {
        let l = o.lp.u.hl.d[o.lp.u.tr.d[x]]
        let count = o.lp.count.d[l]
        let base = o.wk.n
        mut e = o.lp.edge.d[l]
        while e >= 0 {
            ob_goto(o, o.lp.e.at.d[e])
            let t = ob_edge_term(f, o, x, e)
            ints_push(o.wk, t)
            // Facts that came with the term belong to this position
            o.lp.e.at.d[e] = o.x.here
            e = o.lp.e.next.d[e]
        }
        o.lp.u.tn.d[x] = o.lp.u.pool.n
        for m in irange(0, count) { ints_push(o.lp.u.pool, o.wk.d[base + m]) }
        o.wk.n = base
        x += 1
    }
    mut outer = 0
    for r in irange(first, end) { if o.lp.l.d[r] != 0 { ob_tell(o, r) ; if outer == 0 { outer = o.lp.l.d[r] } } }
    if outer == 0 { tl_judge(o, true) ; return }
    for z in irange(first, end) { if o.lp.l.d[z] != 0 { pv_templates(o.p, o.lp.l.d[z]) } }
    let size = o.go.n.n - o.lp.s.gfrom
    mut must = o.x.strict != 0
    for h in irange(o.lp.s.gfrom, o.go.n.n) { if o.go.k.d[h] == GO_MUST() { must = true } }
    let most = if must { ST_GOAL() * 6 } else { ST_GOAL() }
    pv_solve(o.p, outer, min2(max2(o.x.steps, 0), most * (4 + size)))
    o.x.steps -= o.p.spent
    for y in irange(first, end) { ob_judge_loop(f, o, y) }
    for g in irange(o.lp.s.gfrom, o.go.n.n) { if o.go.out.d[g] == OUT_NONE() { ob_judge(o, g) } }
    tl_judge(o, false)
    pr_judge(f, o, first)
}

fn ob_tell(mut o: Ob, q: int) {
    let l = o.lp.l.d[q]
    let from = o.lp.s.tfrom
    let end = o.lp.u.tt.n
    o.ar.n = 0
    for x in irange(from, end) { if o.lp.u.hl.d[o.lp.u.tr.d[x]] == q { ints_push(o.ar, o.lp.u.tt.d[x]) } }
    if o.lp.cu.d[q] != 0 { ints_push(o.ar, o.lp.cu.d[q]) }
    pv_vars(o.p, l, o.ar)
    mut e = o.lp.edge.d[q]
    mut i = 0
    while e >= 0 {
        ob_goto(o, o.lp.e.at.d[e])
        o.ar.n = 0
        for y in irange(from, end) { if o.lp.u.hl.d[o.lp.u.tr.d[y]] == q { ints_push(o.ar, o.lp.u.pool.d[o.lp.u.tn.d[y] + i]) } }
        if o.lp.cu.d[q] != 0 { ints_push(o.ar, if i == 0 { o.lp.cfrom.d[q] } else { t_add(o.p, o.lp.cu.d[q], t_int(o.p, 1)) }) }
        pv_edge(o.p, l, o.ar)
        i += 1
        e = o.lp.e.next.d[e]
    }
    // Clauses that nobody tests are guesses, part by part: with hard facts alone, with what this function requires, with other clauses that nobody tests
    let at = o.lp.inv.d[q]
    o.lp.gs.d[q] = o.lp.e.pool.n
    for i in irange(0, o.lp.ninv.d[q]) { ints_push(o.lp.e.pool, 0) }
    for m in irange(0, o.lp.ninv.d[q]) {
        o.lp.e.pool.d[o.lp.gs.d[q] + m] = o.lp.e.pool.n
        let from = o.go.parts.n
        if o.lp.e.pool.d[at + m] != 0 { ob_split(o, o.lp.e.pool.d[at + m], 0) }
        ints_push(o.lp.e.pool, (o.go.parts.n - from) / 4)
        for j in irange(from / 4, o.go.parts.n / 4) {
            let c = o.go.parts.d[4 * j]
            ints_push(o.lp.e.pool, pv_guess(o.p, l, c))
            ints_push(o.lp.e.pool, if o.x.own != f_true(o.p) { pv_guess(o.p, l, f_implies(o.p, o.x.own, c)) } else { 0 - 1 })
            ints_push(o.lp.e.pool, if o.x.softs != 0 { pv_guess(o.p, l, f_implies(o.p, f_and(o.p, o.x.own, o.x.soft), c)) } else { 0 - 1 })
        }
        o.go.parts.n = from
    }
}

// Outcomes of the invariants the author wrote that are not goals of their own at each edge
fn ob_judge_loop(mut f: Front, mut o: Ob, q: int) {
    if o.lp.qt.d[q] != 0 { return }
    let list = ob_inv_list(f, o, q)
    for i in irange(0, min2(o.lp.ninv.d[q], list_len(f.ast, list))) {
        if o.lp.e.pool.d[o.lp.inv.d[q] + i] != 0 {
            let c = list_at(f.ast, list, i)
            let g = o.lp.e.pool.d[o.lp.gs.d[q] + i]
            mut out = OUT_PROVED()
            for j in irange(0, o.lp.e.pool.d[g]) { if out != OUT_KEPT() { if !ob_alive(o, g + 1 + 3 * j) && !ob_alive(o, g + 2 + 3 * j) { out = if ob_alive(o, g + 3 + 3 * j) { OUT_IF() } else { OUT_KEPT() } } } }
            if out != OUT_KEPT() { ob_answer(o, ob_clause_of(f, c), GO_INV(), out, 0 - 1) } else { ob_judge_edges(o, q, i, ob_clause_of(f, c), c) }
        }
    }
}

fn ob_alive(mut o: Ob, at: int) -> bool {
    let g = o.lp.e.pool.d[at]
    if g < 0 { return false }
    return pv_dead(o.p, g) < 0
}

// The clause is no invariant: on which edges does it fail?
fn ob_judge_edges(mut o: Ob, q: int, i: int, n: int, c: int) {
    mut e = o.lp.edge.d[q]
    while e >= 0 {
        ob_goto(o, o.lp.e.at.d[e])
        let x = o.lp.e.pool.d[o.lp.e.inv.d[e] + i]
        let g = ob_goal_new(o, n, GO_INV(), x, o.lp.e.node.d[e], c, 1)
        ob_parts(o, g)
        mut out = OUT_KEPT()
        if ob_ask(o, f_implies(o.p, f_and(o.p, o.x.own, o.x.soft), x), ST_GOAL()) == PV_PROVED() { out = OUT_IF() } else { if ob_broken(o, g) { out = OUT_REFUTED() } }
        ob_finish(o, g, out)
        e = o.lp.e.next.d[e]
    }
}

// The answer to a goal inside of loops
fn ob_judge(mut o: Ob, g: int) {
    mut out = OUT_PROVED()
    for i in irange(0, o.go.count.d[g]) {
        let at = o.go.first.d[g] + 4 * i
        if out != OUT_KEPT() {
            if !ob_got(o, o.go.parts.d[at + 1]) && !ob_got(o, o.go.parts.d[at + 2]) { out = if ob_got(o, o.go.parts.d[at + 3]) { OUT_IF() } else { OUT_KEPT() } }
        }
    }
    if out == OUT_KEPT() && o.go.cl.d[g] >= 0 {
        ob_goto(o, o.go.at.d[g])
        if ob_broken(o, g) { out = OUT_REFUTED() }
    }
    ob_finish(o, g, out)
}

fn ob_got(mut o: Ob, w: int) -> bool {
    if w == 0 - 2 { return true }
    if w < 0 { return false }
    return pv_got(o.p, w) == PV_PROVED()
}

// ---- loops of the language ---------------------------------------------------------------------------------------------------------------------------
// One round, and the way back to the head. When the round ends with `if` or `match` every way goes back by itself: each variable changes by a
// simple step there, where a common way would know only `if c { i + 1 } else { i }`
fn ob_turn(mut f: Front, mut o: Ob, q: int, body: int) {
    let block = f.ast.k.d[body] == N_BLOCK()
    let list = if block { f.ast.a.d[body] } else { 0 }
    let tail = if block { f.ast.b.d[body] } else { body }
    let count = list_len(f.ast, list)
    mut last = tail
    if tail == 0 && count > 0 { last = list_at(f.ast, list, count - 1) }
    if f.ast.k.d[last] == N_DO() { last = f.ast.a.d[last] }
    mut j = 0 - 1
    if f.ast.k.d[last] == N_IF() || f.ast.k.d[last] == N_MATCH() {
        for i in irange(0, if tail == 0 { count - 1 } else { count }) { ob_stmt(f, o, list_at(f.ast, list, i)) }
        if o.x.dead != 0 { return }
        j = if f.ast.k.d[last] == N_IF() { ob_if_ways(f, o, last) } else { ob_matching_ways(f, o, last) }
        if j < 0 { return }
        if o.j.count.d[j] < 2 || o.j.count.d[j] > 6 { ob_close(f, o, j) ; j = 0 - 1 }
    } else { ob_block(f, o, body) }
    if j >= 0 {
        mut e = o.j.first.d[j]
        while e >= 0 {
            ob_way(o, j, f_true(o.p))
            for m in irange(0, o.j.xn.d[e]) { ob_set(o, o.j.pool.d[o.j.xat.d[e] + 2 * m], o.j.pool.d[o.j.xat.d[e] + 2 * m + 1]) }
            ob_goto(o, o.j.xnode.d[e])
            ob_par_says(f, o, q, body)
            ob_next_round(o, q)
            ob_edge(f, o, q, body)
            e = o.j.xnext.d[e]
        }
        o.x.dead = 1
        return
    }
    ob_par_says(f, o, q, body)
    ob_next_round(o, q)
    ob_edge(f, o, q, body)
}

fn ob_while(mut f: Front, mut o: Ob, n: int) {
    ob_totals_open(f, o, n)
    let q = ob_loop_open(f, o, n, f.ast.b.d[n], f.ast.a.d[n], f.ast.c.d[n], 0)
    ob_edge(f, o, q, n)
    ob_loop_head(f, o, q)
    ob_loop_clauses(f, o, q)
    let c = ob_cond(f, o, f.ast.a.d[n])
    let j = ob_open(o)
    o.lp.join.d[q] = j
    ob_way(o, j, f_not(o.p, c))
    ob_exit(o, j, 0, 0)
    ob_way(o, j, c)
    ob_turn(f, o, q, f.ast.c.d[n])
    o.x.dead = 1
    ob_close(f, o, j)
    ob_totals_close(f, o, n)
    ob_loop_close(f, o, q)
}

fn ob_loop(mut f: Front, mut o: Ob, n: int) -> int {
    ob_totals_open(f, o, n)
    let q = ob_loop_open(f, o, n, f.ast.b.d[n], f.ast.a.d[n], 0, 0)
    ob_edge(f, o, q, n)
    ob_loop_head(f, o, q)
    ob_loop_clauses(f, o, q)
    let j = ob_open(o)
    o.lp.join.d[q] = j
    ob_turn(f, o, q, f.ast.a.d[n])
    o.x.dead = 1
    let v = ob_close(f, o, j)
    ob_totals_close(f, o, n)
    ob_loop_close(f, o, q)
    return v
}

// break and continue
fn ob_jump(mut f: Front, mut o: Ob, n: int, leave: bool) {
    let label = f.ast.a.d[n]
    let v = if leave && f.ast.b.d[n] != 0 { ob_expr(f, o, f.ast.b.d[n]) } else { 0 }
    if o.x.dead != 0 { return }
    mut q = o.x.lp
    if label != 0 { while q > 0 && o.lp.label.d[q] != label { q = o.lp.up.d[q] } }
    if q <= 0 { o.x.dead = 1 ; return }
    ob_totals_leave(f, o, q)
    if leave { ob_leave(o, o.lp.join.d[q], 0, v) ; return }
    if o.lp.round.d[q] >= 0 { ob_leave(o, o.lp.round.d[q], 0, ob_bool(o, f_true(o.p))) ; return }
    ob_par_says(f, o, q, n)
    ob_next_round(o, q)
    ob_edge(f, o, q, n)
    o.x.dead = 1
}

// The name of the counter means the number of the next round when the head is reached
fn ob_next_round(mut o: Ob, q: int) {
    if o.x.dead != 0 { return }
    let slot = o.lp.cslot.d[q]
    if slot >= 0 { ob_set(o, slot, ob_int(o, t_add(o.p, o.lp.cu.d[q], t_int(o.p, 1)), o.v.ty.d[o.lp.shown.d[q]])) }
}

fn ob_for(mut f: Front, mut o: Ob, n: int) {
    ob_totals_open(f, o, n)
    ob_for_source(f, o, n)
    // A loop that did not close its totals itself has ended by now
    ob_totals_close(f, o, n)
}

fn ob_for_source(mut f: Front, mut o: Ob, n: int) {
    let s = f.ast.b.d[n]
    if f.ast.k.d[s] == N_RANGE() && f.ast.a.d[s] != 0 && f.ast.b.d[s] != 0 && f.ast.cv.d[s] == 0 && f.ast.rf.d[n] == 0 {
        let a = ob_expr(f, o, f.ast.a.d[s])
        let b = ob_expr(f, o, f.ast.b.d[s])
        if o.x.dead != 0 { return }
        mut to = ob_term(f, o, b)
        if f.ast.c.d[s] == 1 { to = t_add(o.p, to, t_int(o.p, 1)) }
        ob_counted(f, o, n, ob_term(f, o, a), to, 0, 0, 0)
        return
    }
    if f.ast.k.d[s] == N_TUPLE() && f.ast.rf.d[n] == 0 { ob_for_grid(f, o, n, s) ; return }
    let v = ob_expr(f, o, s)
    if o.x.dead != 0 { return }
    let pl = ob_alias_place(o, v)
    let whole = if pl != 0 { ob_load(f, o, pl) } else { v }
    if whole == 0 { ob_for_blind(f, o, n, 0) ; return }
    let ty = o.v.ty.d[whole]
    if ob_shape(f, o, ty) == SH_RUN() { ob_counted(f, o, n, t_int(o.p, 0), ob_len(f, o, whole), whole, pl, 0) ; return }
    if f.ty.kind.d[ty] == K_NOM() && f.ty.a.d[ty] == f.lang.d[LANG_RANGE()] && pl == 0 {
        let from = ob_term(f, o, ob_part(f, o, whole, 0))
        let to2 = ob_term(f, o, ob_part(f, o, whole, 1))
        ob_counted(f, o, n, from, to2, 0, 0, 0)
        return
    }
    // The library knows how to walk over it: a sequence by position, everything else with next()
    let tr = f.ast.rf.d[n]
    if rk(tr) == RK_DECL() && rnum(tr) == f.lang.d[LANG_SEQ()] && f.lang.d[LANG_SEQ()] != 0 {
        let size = ob_ask_trait(f, o, n, NM_LEN(), v, 0, TY_INT())
        if o.x.dead != 0 { return }
        if size != 0 { ob_counted(f, o, n, t_int(o.p, 0), ob_term(f, o, size), 0, 0, v) ; return }
    }
    if rk(tr) == RK_DECL() && loop_rec(f.ast, f.ast.d.d[n], L_INV()) == 0 { if ob_for_each(f, o, n, v) { return } }
    ob_for_blind(f, o, n, v)
}

// Calls the function `name` of the trait of loop n for the source v; 0 = there is none
fn ob_ask_trait(mut f: Front, mut o: Ob, n: int, name: int, v: int, arg: int, ty: int) -> int {
    let d = ob_trait_fn(f, rnum(f.ast.rf.d[n]), name)
    if d == 0 { return 0 }
    let base = o.av.n
    ints_push(o.av, v)
    if arg != 0 { ints_push(o.av, arg) }
    let r = ob_apply(f, o, n, d, ob_self_args(f, o, n, v), base, ty)
    o.av.n = base
    return r
}

fn ob_trait_fn(mut f: Front, tr: int, name: int) -> int {
    for d in irange(tr + 1, f.de.kind.n) {
        if f.de.own.d[d] == tr { if f.de.name.d[d] == name && f.de.kind.d[d] == D_FN() { if sig(f, d) { return d } ; return 0 } }
    }
    return 0
}

// The type arguments of a function of the trait of loop n: the type of the source, then those of the trait
fn ob_self_args(mut f: Front, mut o: Ob, n: int, v: int) -> int {
    let from = o.tmp2.n
    let pv = ob_plain(f, o, v)
    ints_push(o.tmp2, if pv != 0 { o.v.ty.d[pv] } else { ob_ty(f, o, f.ast.b.d[n]) })
    let list = ob_sub_list(f, o, f.ast.xt.d[n])
    for i in irange(0, tl_len(f.ty, list)) { ints_push(o.tmp2, ty_head(f.ty, tl_at(f.ty, list, i))) }
    return tl_of(f.ty, o.tmp2, from)
}

// A loop with a counter from `from` to `to`; run != 0: the names stand for the elements of a run, pl != 0: for its places, seq != 0: for what seq.at gives
fn ob_counted(mut f: Front, mut o: Ob, n: int, from: int, to: int, run: int, pl: int, seq: int) {
    let p = f.ast.a.d[n]
    let body = f.ast.c.d[n]
    let plain = run == 0 && seq == 0 && f.ast.k.d[p] == P_BIND() && f.ast.b.d[p] == 0 && rk(f.ast.rf.d[p]) == RK_LOCAL()
    let slot = if plain { ob_slot(f, o, rnum(f.ast.rf.d[p])) } else { 0 - 1 }
    let ty = if ob_ty(f, o, n) == TY_CHAR() { TY_CHAR() } else { TY_INT() }
    if plain { ob_set(o, slot, ob_int(o, from, ty)) }
    let q = ob_loop_open(f, o, n, f.ast.d.d[n], body, 0, seq)
    o.lp.cfrom.d[q] = from
    tl_end(o, to)
    ob_edge(f, o, q, n)
    ob_loop_head(f, o, q)
    let u = t_var(o.p, ob_name(o, NK_ROUND(), n, 0), 0, 0)
    o.lp.cu.d[q] = u
    o.lp.cslot.d[q] = slot
    o.lp.shown.d[q] = ob_int(o, u, ty)
    if plain { ob_set(o, slot, o.lp.shown.d[q]) }
    ob_fact(o, f_le(o.p, from, u))
    ob_fact(o, f_or(o.p, f_le(o.p, u, to), ob_eq(o, u, from)))
    ob_loop_clauses(f, o, q)
    let j = ob_open(o)
    o.lp.join.d[q] = j
    let c = f_lt(o.p, u, to)
    ob_way(o, j, f_not(o.p, c))
    ob_exit(o, j, 0, 0)
    ob_way(o, j, c)
    ob_counted_names(f, o, n, q, run, pl, seq)
    ob_turn(f, o, q, body)
    o.x.dead = 1
    ob_close(f, o, j)
    ob_totals_close(f, o, n)
    ob_loop_close(f, o, q)
}

fn ob_counted_names(mut f: Front, mut o: Ob, n: int, q: int, run: int, pl: int, seq: int) {
    let p = f.ast.a.d[n]
    let u = o.lp.cu.d[q]
    if o.x.dead != 0 { return }
    if seq != 0 {
        let e = ob_ask_trait(f, o, n, name_of_str(f.nm, "at"), seq, ob_int(o, u, TY_INT()), ob_ty(f, o, n))
        if o.x.dead != 0 { return }
        let at = ob_alias_place(o, e)
        ob_match(f, o, p, if at != 0 { ob_load(f, o, at) } else { e }, at)
        return
    }
    if run == 0 {
        if o.lp.cslot.d[q] < 0 { ob_match(f, o, p, o.lp.shown.d[q], 0) }
        return
    }
    if pl == 0 { ob_match(f, o, p, ob_at(f, o, run, u), 0) ; return }
    let here = ob_place(o, PL_AT(), pl, u, 0, ob_elem(f, o, o.v.ty.d[run]))
    ob_match(f, o, p, ob_load(f, o, here), here)
}

// for (y, x) in (0..h, 0..w): each round has some y and some x
fn ob_for_grid(mut f: Front, mut o: Ob, n: int, s: int) {
    let list = f.ast.a.d[s]
    let count = list_len(f.ast, list)
    let p = f.ast.a.d[n]
    let base = o.wk.n
    for i in irange(0, count) {
        let r = list_at(f.ast, list, i)
        if f.ast.k.d[r] != N_RANGE() { o.wk.n = base ; ob_for_blind(f, o, n, 0) ; return }
        let from = ob_term(f, o, ob_expr(f, o, f.ast.a.d[r]))
        let to = ob_term(f, o, ob_expr(f, o, f.ast.b.d[r]))
        ints_push(o.wk, from)
        ints_push(o.wk, if f.ast.c.d[r] == 1 { t_add(o.p, to, t_int(o.p, 1)) } else { to })
    }
    if o.x.dead != 0 { o.wk.n = base ; return }
    let q = ob_loop_open(f, o, n, f.ast.d.d[n], f.ast.c.d[n], 0, 0)
    ob_edge(f, o, q, n)
    ob_loop_head(f, o, q)
    ob_loop_clauses(f, o, q)
    let j = ob_open(o)
    o.lp.join.d[q] = j
    ob_exit(o, j, 0, 0)
    let v = ob_make(f, o, ob_ty(f, o, n), 0)
    for m in irange(0, count) {
        let u = t_var(o.p, ob_name(o, NK_ROUND(), n, m + 1), 0, 0)
        ob_fact(o, f_and(o.p, f_le(o.p, o.wk.d[base + 2 * m], u), f_lt(o.p, u, o.wk.d[base + 2 * m + 1])))
        ob_put(o, v, m, ob_int(o, u, TY_INT()))
    }
    o.wk.n = base
    ob_match(f, o, p, v, 0)
    ob_turn(f, o, q, f.ast.c.d[n])
    o.x.dead = 1
    ob_close(f, o, j)
    ob_totals_close(f, o, n)
    ob_loop_close(f, o, q)
}

// Nobody knows how often the body runs and what the names stand for
fn ob_for_blind(mut f: Front, mut o: Ob, n: int, v: int) {
    if v != 0 { ob_escape(f, o, ob_plain(f, o, v)) }
    let q = ob_loop_open(f, o, n, f.ast.d.d[n], f.ast.b.d[n], f.ast.c.d[n], v)
    ob_edge(f, o, q, n)
    ob_loop_head(f, o, q)
    ob_loop_clauses(f, o, q)
    let j = ob_open(o)
    o.lp.join.d[q] = j
    ob_exit(o, j, 0, 0)
    ob_match(f, o, f.ast.a.d[n], ob_fresh(o, ob_ty(f, o, n), 0), 0)
    ob_turn(f, o, q, f.ast.c.d[n])
    o.x.dead = 1
    ob_close(f, o, j)
    ob_totals_close(f, o, n)
    ob_loop_close(f, o, q)
}

// The source is walked by the library: e.visit(|x| { body; true }). The body is a closure of a special kind: `break` leaves the call, `return` the
// function around. false = the trait has no such function
fn ob_for_each(mut f: Front, mut o: Ob, n: int, v: int) -> bool {
    // An opaque visit can still run the body and return from the enclosing
    // function. Walk an unknown round in that case, just as for a loop
    // without visit. Otherwise any, find, etc. only have their final return.
    if !ob_walk_depth(o) { return false }
    let d = ob_trait_fn(f, rnum(f.ast.rf.d[n]), word(f, WR_EACH()))
    if d == 0 { return false }
    if (ob_about(f, o, d) & AB_NONE()) != 0 { return false }
    let q = loop_push(o.lp)
    o.lp.up.d[q] = o.x.lp
    o.lp.node.d[q] = n
    o.lp.rec.d[q] = f.ast.d.d[n]
    o.lp.label.d[q] = loop_rec(f.ast, f.ast.d.d[n], L_LABEL())
    let ctx = ints_push(o.lp.s.body, o.x.ret)
    ints_push(o.lp.s.body, o.x.rt)
    ints_push(o.lp.s.body, o.x.quiet)
    ints_push(o.lp.s.body, o.x.res)
    o.lp.cu.d[q] = 0
    o.lp.inv.d[q] = ctx
    let j = ob_open(o)
    o.lp.join.d[q] = j
    let body = val_push(o.v, VK_BODY(), n, o.x.act, q, TY_BOOL(), o.lp.l.n)
    // The source moves while it is walked: it needs a place
    mut source = v
    if param_mut(f, d, 0) {
        if ob_alias_place(o, v) == 0 {
            ints_push(o.cur, v)
            ints_push(o.ent, 0)
            ints_push(o.vol, 0)
            let slot = ints_push(o.seen, 0)
            source = ob_alias(o, ob_place(o, PL_VAR(), 0, slot, 0, o.v.ty.d[v]))
        }
    }
    let base = o.av.n
    ints_push(o.av, source)
    ints_push(o.av, body)
    ob_apply(f, o, n, d, ob_self_args(f, o, n, source), base, TY_BOOL())
    o.av.n = base
    ob_exit(o, j, 0, 0)
    ob_close(f, o, j)
    return true
}

// One round of the body g with the element v; the answer says whether the walk goes on
fn ob_round(mut f: Front, mut o: Ob, g: int, v: int) -> int {
    let n = o.v.a.d[g]
    let q = o.v.c.d[g]
    let ctx = o.lp.inv.d[q]
    let act = o.x.act
    let ret = o.x.ret
    let rt = o.x.rt
    let quiet = o.x.quiet
    let res = o.x.res
    let around = o.x.lp
    let olds = o.x.olds
    ob_act_enter(o, o.v.b.d[g])
    o.x.ret = o.lp.s.body.d[ctx]
    o.x.rt = o.lp.s.body.d[ctx + 1]
    o.x.quiet = o.lp.s.body.d[ctx + 2]
    o.x.res = o.lp.s.body.d[ctx + 3]
    o.x.lp = q
    o.x.olds = 0
    o.x.calls += 1
    let j = ob_open(o)
    let before = o.lp.round.d[q]
    o.lp.round.d[q] = j
    let pl = ob_alias_place(o, v)
    ob_match(f, o, f.ast.a.d[n], if pl != 0 { ob_load(f, o, pl) } else { v }, pl)
    ob_block(f, o, f.ast.c.d[n])
    ob_exit(o, j, 0, ob_bool(o, f_true(o.p)))
    let r = ob_close(f, o, j)
    o.lp.round.d[q] = before
    o.x.calls -= 1
    ob_act_enter(o, act)
    o.x.ret = ret
    o.x.rt = rt
    o.x.quiet = quiet
    o.x.res = res
    o.x.lp = around
    o.x.olds = olds
    return r
}
