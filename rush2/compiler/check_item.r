// Calls that have to do with functions as types: which type parameters become one, and f(..a). See decl_item.r

// The function that expression x names, 0 = none
fn item_named(mut f: Front, mut c: Check, x: int) -> int {
    mut root = x
    while f.ast.k.d[root] == N_FIELD() && f.ast.a.d[root] != 0 { root = f.ast.a.d[root] }
    if f.ast.k.d[root] != N_NAME() { return 0 }
    if c.vis.d[f.ast.a.d[root]] != 0 { return 0 }
    if c.d > 0 { if generic_find(f, c.d, f.ast.a.d[root]) != 0 { return 0 } }
    let mark = diags_mark(f)
    let d = thing_path(f, x, c.module)
    diags_drop(f, mark)
    if d <= 0 { return 0 }
    if f.de.kind.d[d] != D_FN() || has_flag(f, d, DF_COMPTIME()) { return 0 }
    return d
}

// Call n of function d with the types xt: a type parameter that only says what one argument is, or what Args and Result make of it, becomes the
// function that this argument names
fn item_bind(mut f: Front, mut c: Check, n: int, d: int, xt: int, pars: int, skip: int) {
    if f.lang.d[LANG_NAMED()] == 0 { return }
    let list = f.ast.b.d[n]
    let np = info(f, d, I_NPAR())
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        mut at = i + skip
        if f.ast.b.d[a] != 0 { at = np ; for q in irange(skip, np) { if f.ast.a.d[param_node(f, d, q)] == f.ast.b.d[a] { at = q } } }
        if at < np && f.ast.c.d[a] == 0 {
            let p = tl_at(f.ty, info(f, d, I_PARAMS()), at)
            if f.ty.kind.d[p] == K_PAR() && !param_mut(f, d, at) { if item_wanted(f, d, p, at) { item_put(f, c, f.ast.a.d[a], ty_subst(f.ty, p, pars, xt)) } }
        }
    }
}
fn item_wanted(mut f: Front, d: int, p: int, at: int) -> bool {
    let num = f.ty.a.d[p]
    if f.pa.own.d[num] != d || f.ty.b.d[p] != PK_TYPE() { return false }
    let bounds = f.pa.bounds.d[num]
    for i in irange(0, tl_len(f.ty, bounds)) { if f.ty.a.d[tl_at(f.ty, bounds, i)] != f.lang.d[LANG_NAMED()] { return false } }
    for j in irange(0, info(f, d, I_NPAR())) { if j != at { if item_mixed(f, tl_at(f.ty, info(f, d, I_PARAMS()), j), p, 0) { return false } } }
    return !item_mixed(f, info(f, d, I_RESULT()), p, 0)
}
fn item_put(mut f: Front, mut c: Check, x: int, v0: int) {
    let v = ty_head(f.ty, v0)
    if f.ty.kind.d[v] != K_VAR() { return }
    let d = item_named(f, c, x)
    if d == 0 { return }
    let ps = fn_pars(f, d)
    unify(f, v, item_type(f, d, if ps == 0 { 0 } else { args_fresh(f, ps, x) }))
}

// Is call n f(..a), with nothing else?
fn item_spread(f: Front, n: int) -> bool {
    let list = f.ast.b.d[n]
    if list_len(f.ast, list) != 1 { return false }
    let a = list_at(f.ast, list, 0)
    return f.ast.c.d[a] == 1 && f.ast.b.d[a] == 0
}
// f(..a): Named.apply(f, a). g names f, me = its type as a function with a name, or a type parameter
fn item_call(mut f: Front, mut c: Check, n: int, g: int, me: int, want: int) -> int {
    let td = f.lang.d[LANG_NAMED()]
    let apply = pool_at(f, info(f, td, I_MEMBERS()), 0)
    if f.ty.kind.d[me] == K_PAR() { item_need(f, c.d, me, f.ast.at.d[g]) }
    if f.ty.kind.d[me] == K_ITEM() {
        if !item_open(f, f.ty.a.d[me]) {
            let e = err_at(f, 317, n)
            tell_name(f, f.de.name.d[f.ty.a.d[me]])
            say(f, " changes a parameter of its caller, so its arguments cannot come from a structure")
            why(f, e, decl_at(f, f.ty.a.d[me]))
            say(f, "it is declared here")
            return call_bad(f, c, n)
        }
    }
    let a = list_at(f.ast, f.ast.b.d[n], 0)
    let w = f.ix.stk.n
    ints_push(f.ix.stk, node3(f.ast, N_ARG(), f.ast.at.d[g], f.ast.to.d[g], g, 0, 0))
    ints_push(f.ix.stk, a)
    f.ast.c.d[a] = 0
    ints_set(f.ast.b, n, list_of(f.ast, f.ix.stk, w))
    f.ix.stk.n = w
    let name = node3(f.ast, N_NAME(), f.ast.at.d[g], f.ast.to.d[g], f.de.name.d[apply], 0, 0)
    f.ast.a.d[n] = name
    f.ast.rf.d[name] = ref_make(RK_DECL(), apply)
    f.ast.rf.d[n] = ref_make(RK_DECL(), apply)
    f.ast.ty.d[name] = TY_UNIT()
    return call_fn(f, c, n, apply, tl_one(f.ty, me), 0, want)
}
