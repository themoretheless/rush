// Does it end? In a `lemma` and in a `total` function every loop and every recursion has to be shown to end, because nothing else holds: a lemma leaves
// no code, so one that calls itself with the same argument would "prove" whatever it promises.
//   loops       the `decreases` of the author, or for `while a < b` the distance b - a
//   recursion   the `decreases` of the signature, or the first parameter that shrinks at every call
//   others      functions that end by themselves, `total` functions and lemmas that do not lead back here

fn en_flagged(f: Front, d: int) -> bool {
    if f.de.kind.d[d] != D_FN() { return false }
    return dec_has(f.ast, f.de.node.d[d], RF_LEMMA()) || dec_has(f.ast, f.de.node.d[d], RF_TOTAL())
}
fn en_must(f: Front, o: Ob) -> bool { return o.x.quiet == 0 && o.x.cl == 0 && o.x.dead == 0 && en_flagged(f, o.x.top) }

// The call n of d, whose parameters have their values in activation a
fn en_call(mut f: Front, mut o: Ob, n: int, a: int, d: int) {
    if !en_must(f, o) || ob_believed(f, d) { return }
    if d == o.x.top { en_again(f, o, n, a, d) ; return }
    if en_flagged(f, d) {
        if en_leads(f, d, o.x.top) { ob_register(f, o, n, GO_DEC(), f_false(o.p), n, 0, 0) }
        return
    }
    if (ob_about(f, o, d) & AB_WILD()) != 0 && !ob_of_trait(f, d) { ob_register(f, o, n, GO_DEC(), f_false(o.p), n, 0, 0) }
    // A function of a trait is whatever an impl makes of it
    if ob_of_trait(f, d) && !ob_is_len(f, d) { ob_register(f, o, n, GO_DEC(), f_false(o.p), n, 0, 0) }
}

// d calls itself
fn en_again(mut f: Front, mut o: Ob, n: int, a: int, d: int) {
    let list = en_clause(f, d)
    let act = o.x.act
    if list != 0 {
        ob_act_enter(o, 0)
        let olds = o.x.olds
        o.x.olds = 1
        let before = ob_measure(f, o, list)
        o.x.olds = olds
        ob_act_enter(o, a)
        ob_shrinks(f, o, list, before, n)
        ob_act_enter(o, act)
        return
    }
    let base = o.ac.base.d[a]
    let first = o.ac.base.d[0]
    for i in irange(0, info(f, d, I_NPAR())) {
        if o.sm.meas < 0 || o.sm.meas == i {
            let x = ob_plain(f, o, o.ent.d[first + i])
            let y = ob_plain(f, o, o.cur.d[base + i])
            if x > 0 && y > 0 {
                if ob_shape(f, o, o.v.ty.d[x]) == SH_INT() {
                    let less = f_and(o.p, f_lt(o.p, ob_term(f, o, y), ob_term(f, o, x)), f_le(o.p, t_int(o.p, 0), ob_term(f, o, x)))
                    if o.sm.meas == i || ob_ask(o, less, ST_QUICK()) == PV_PROVED() {
                        o.sm.meas = i
                        ob_register(f, o, n, GO_DEC(), less, n, 0, 0)
                        return
                    }
                }
            }
        }
    }
    ob_register(f, o, n, GO_DEC(), f_false(o.p), n, 0, 0)
}

fn en_clause(f: Front, d: int) -> int {
    let list = dec(f.ast, f.de.node.d[d], R_CLAUSES())
    for i in irange(0, list_len(f.ast, list)) { if f.ast.a.d[list_at(f.ast, list, i)] == CL_DECREASES() { return f.ast.c.d[list_at(f.ast, list, i)] } }
    return 0
}

// Does the body of d lead to a call of `to`?
fn en_leads(f: Front, d: int, to: int) -> bool {
    mut seen = ints_new(64)
    mut todo = ints_new(256)
    ints_push(seen, d)
    mut i = 0
    while i < seen.n && i < 5000 {
        let body = dec(f.ast, f.de.node.d[seen.d[i]], R_BODY())
        if body != 0 && f.de.state.d[seen.d[i]] >= 4 { ints_push(todo, body) }
        while todo.n > 0 {
            todo.n -= 1
            let x = todo.d[todo.n]
            let rf = f.ast.rf.d[x]
            if rk(rf) == RK_DECL() || rk(rf) == RK_METHOD() {
                let g = rnum(rf)
                if g == to { return true }
                if f.de.kind.d[g] == D_FN() {
                    mut old = false
                    for j in irange(0, seen.n) { if seen.d[j] == g { old = true } }
                    if !old { ints_push(seen, g) }
                }
            }
            kids(f.ast, todo, x)
        }
        i += 1
    }
    return i >= 5000
}

// What shrinks in loop q: the list of the author; -c for `while` with the comparison c in front; 0 = nothing is asked. A loop without either is a goal
// that nobody can prove
fn en_list(f: Front, o: Ob, q: int) -> int {
    let own = loop_rec(f.ast, o.lp.rec.d[q], L_DEC())
    if own != 0 || !en_flagged(f, o.x.top) || o.x.quiet != 0 { return own }
    let n = o.lp.node.d[q]
    if f.ast.k.d[n] != N_WHILE() { return 0 }
    mut c = f.ast.a.d[n]
    while f.ast.k.d[c] == N_BIN() && f.ast.a.d[c] == OP_LAND() { c = f.ast.b.d[c] }
    if f.ast.k.d[c] != N_BIN() || f.ast.rf.d[c] != 0 { return 0 }
    let op = f.ast.a.d[c]
    if op != OP_LT() && op != OP_LE() && op != OP_GT() && op != OP_GE() { return 0 }
    if ty_head(f.ty, f.ast.ty.d[f.ast.b.d[c]]) != TY_INT() || ty_head(f.ty, f.ast.ty.d[f.ast.c.d[c]]) != TY_INT() { return 0 }
    return 0 - c
}
fn en_loop(mut f: Front, mut o: Ob, q: int) {
    if !en_must(f, o) { return }
    let n = o.lp.node.d[q]
    let k = f.ast.k.d[n]
    if k == N_FOR() && o.lp.cu.d[q] > 0 { return }
    if en_list(f, o, q) == 0 { ob_register(f, o, n, GO_DEC(), f_false(o.p), n, 0, 0) }
}
