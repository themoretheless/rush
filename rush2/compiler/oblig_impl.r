// An impl keeps the word of its trait (spec 4.3): whoever calls a function of the trait knows only the clauses there. Two goals for each function of an
// impl: what it demands follows from what the trait demands, and at every return holds what the trait promises. Both have to be proved, no program
// tests them. And what `notrap` says holds in everything that is called.

// The function of the trait that d stands for, 0 = none
fn im_of(f: Front, d: int) -> int {
    let own = f.de.own.d[d]
    if own == 0 || f.de.kind.d[d] != D_FN() { return 0 }
    if f.de.kind.d[own] != D_IMPL() { return 0 }
    return info(f, d, I_TRAITFN())
}

// The activation of g, the function of the trait, with the parameters of the body that is walked: Self, the arguments of the trait, those of the function
fn im_act(mut f: Front, mut o: Ob, d: int, g: int) -> int {
    let own = f.de.own.d[d]
    let from = o.tmp2.n
    ints_push(o.tmp2, info(f, own, I_SELF()))
    let tr = info(f, own, I_TRAIT())
    if tr != 0 { for i in irange(0, tl_len(f.ty, f.ty.b.d[tr])) { ints_push(o.tmp2, ty_head(f.ty, tl_at(f.ty, f.ty.b.d[tr], i))) } }
    let gs = info(f, d, I_GENS())
    for j in irange(0, tl_len(f.ty, gs)) { ints_push(o.tmp2, tl_at(f.ty, gs, j)) }
    let args = tl_of(f.ty, o.tmp2, from)
    o.tmp2.n = from
    let a = ob_act_new(f, o, g, args)
    let base = o.ac.base.d[a]
    let mine = o.ac.base.d[0]
    for k in irange(0, min2(info(f, g, I_NPAR()), info(f, d, I_NPAR()))) {
        o.cur.d[base + k] = o.cur.d[mine + k]
        o.ent.d[base + k] = o.ent.d[mine + k]
    }
    return a
}

// At the entry of d, before its own `requires` are known
fn im_demands(mut f: Front, mut o: Ob, d: int) {
    let g = im_of(f, d)
    if g == 0 || !ob_has_clause(f, d, CL_REQUIRES()) { return }
    let known = sig(f, g)
    if !known { return }
    let here = o.x.here
    let act = o.x.act
    let a = im_act(f, o, d, g)
    let theirs = ob_clauses(f, g)
    ob_act_enter(o, a)
    for i in irange(0, list_len(f.ast, theirs)) {
        let c = list_at(f.ast, theirs, i)
        if f.ast.a.d[c] == CL_REQUIRES() { ob_fact(o, ob_clause(f, o, f.ast.c.d[c])) }
    }
    ob_act_enter(o, act)
    let mine = ob_clauses(f, d)
    for j in irange(0, list_len(f.ast, mine)) {
        let e = list_at(f.ast, mine, j)
        if f.ast.a.d[e] == CL_REQUIRES() && o.x.dead == 0 { ob_register(f, o, e, GO_WORD(), ob_claim(f, o, f.ast.c.d[e]), e, e, 0) }
    }
    o.x.dead = 0
    ob_goto(o, here)
}

// At a return of d, behind its own `ensures`
fn im_promises(mut f: Front, mut o: Ob, d: int, n: int, v: int) {
    let g = im_of(f, d)
    if g == 0 || o.x.quiet != 0 || o.x.dead != 0 { return }
    if !ob_has_clause(f, g, CL_ENSURES()) { return }
    let known = sig(f, g)
    if !known { return }
    let act = o.x.act
    let res = o.x.res
    let a = im_act(f, o, d, g)
    let theirs = ob_clauses(f, g)
    // What the caller of the trait has to know is known here
    ob_act_enter(o, a)
    o.x.res = v
    for i in irange(0, list_len(f.ast, theirs)) {
        let c = list_at(f.ast, theirs, i)
        if f.ast.a.d[c] == CL_ENSURES() && o.x.dead == 0 {
            let x = ob_claim(f, o, f.ast.c.d[c])
            ob_register(f, o, f.de.node.d[d], GO_WORD(), x, n, c, 0)
        }
    }
    o.x.res = res
    ob_act_enter(o, act)
}

// ---- notrap ------------------------------------------------------------------------------------------------------------------------------------
// The call n of d in a function that never fails
fn im_calm(mut f: Front, mut o: Ob, n: int, d: int) {
    if o.x.quiet != 0 || o.x.cl != 0 || o.x.dead != 0 || !im_flagged(f, o.x.top) || d == o.x.top { return }
    if !im_is_calm(f, o, d) { ob_register(f, o, n, GO_CALM(), f_false(o.p), n, 0, 0) }
}
fn im_flagged(f: Front, d: int) -> bool {
    if f.de.kind.d[d] != D_FN() { return false }
    let n = f.de.node.d[d]
    return dec_has(f.ast, n, RF_NOTRAP()) || dec_has(f.ast, n, RF_TOTAL()) || dec_has(f.ast, n, RF_LEMMA())
}

// Are all checks of d proved, and of everything it calls? Asked behind the proofs of these bodies (ob_callees proves them first)
fn im_is_calm(mut f: Front, mut o: Ob, d: int) -> bool {
    let base = o.sm.todo.n
    ints_push(o.sm.todo, d)
    mut i = base
    mut good = true
    while i < o.sm.todo.n && good {
        let g = o.sm.todo.d[i]
        i += 1
        if im_flagged(f, g) || ob_believed(f, g) { continue }
        if builtin_no(f, g) != 0 { continue }
        while o.sm.calm.n <= g { ints_push(o.sm.calm, 0) }
        if ob_of_trait(f, g) && !ob_is_len(f, g) || o.sm.calm.d[g] != 1 || i - base > 400 { good = false } else { im_called(f, o, g, base) }
    }
    o.sm.todo.n = base
    return good
}
fn im_called(f: Front, mut o: Ob, d: int, base: int) {
    let from = o.wk.n
    ints_push(o.wk, dec(f.ast, f.de.node.d[d], R_BODY()))
    while o.wk.n > from {
        o.wk.n -= 1
        let x = o.wk.d[o.wk.n]
        let rf = f.ast.rf.d[x]
        if rk(rf) == RK_DECL() || rk(rf) == RK_METHOD() {
            let g = rnum(rf)
            if f.de.kind.d[g] == D_FN() {
                mut old = false
                for i in irange(base, o.sm.todo.n) { if o.sm.todo.d[i] == g { old = true } }
                if !old { ints_push(o.sm.todo, g) }
            }
        }
        // Somebody else's function may do anything
        if rk(rf) == RK_CALLVAL() { while o.sm.calm.n <= d { ints_push(o.sm.calm, 0) } ; o.sm.calm.d[d] = 2 ; ints_push(o.sm.todo, d) }
        kids(f.ast, o.wk, x)
    }
}
// The body of d has been walked: was everything proved?
fn im_note(mut o: Ob, d: int) {
    mut all = o.x.steps > 0 && o.x.nodes > 0
    for i in irange(o.sm.from, o.go.key.n) { if o.go.val.d[i] != OUT_PROVED() && o.go.val.d[i] != OUT_IF() { all = false } }
    while o.sm.calm.n <= d { ints_push(o.sm.calm, 0) }
    o.sm.calm.d[d] = if all { 1 } else { 2 }
}
