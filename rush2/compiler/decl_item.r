// Functions with a name as types (spec 7.1). In `fn call<F>(f: F)` the F of call(scale) is the function scale itself: a K_ITEM, not only
// fn(int, int) -> int. Then Args<F> is the structure of its parameters with their names, types, defaults and documentation, F.Result its result,
// F.name and F.doc what its declaration says, and f(..a) calls it with the fields of a.
//
// Args<F> of a function that is known is an ordinary structure, a declaration that is made here; ty_make puts it into the place of Args<F>, and
// the result into that of F.Result. As long as F is a parameter both stay names (std/core/named.rush). f(..a) is written as Named.apply(f, a);
// trait_call answers it with the function itself. A value never has such a type for the checker: names of functions stay of type fn(..), only
// type parameters become one (item_bind). What a body asks of its F is tested for each instance like every trait nobody wrote down.

// The type that function d is, for the types xt of its generic parameters
fn item_type(mut f: Front, d: int, xt: int) -> int {
    sig(f, d)
    while f.ty.istr.n <= d {
        ints_push(f.ty.istr, 0 - 1)
        ints_push(f.ty.ires, 0)
        ints_push(f.ty.ipar, 0)
    }
    if f.ty.istr.d[d] < 0 {
        f.ty.ires.d[d] = info(f, d, I_RESULT())
        f.ty.ipar.d[d] = fn_pars(f, d)
        f.ty.istr.d[d] = 0
        f.ty.istr.d[d] = item_struct(f, d)
    }
    return ty_make(f.ty, K_ITEM(), d, xt)
}
// Has function d a structure for its arguments?
fn item_open(f: Front, d: int) -> bool { return if d < f.ty.istr.n { f.ty.istr.d[d] > 0 } else { false } }

// fn(..) -> .. of a K_ITEM
fn item_fn(mut f: Front, t: int) -> int {
    let d = f.ty.a.d[t]
    return ty_subst(f.ty, fn_type(f, d), fn_pars(f, d), f.ty.b.d[t])
}

// The structure of the parameters of d; 0 when it changes one of them: a field cannot be a place of somebody else
fn item_struct(mut f: Front, d: int) -> int {
    let np = info(f, d, I_NPAR())
    for i in irange(0, np) { if param_mut(f, d, i) { return 0 } }
    let n = f.de.node.d[d]
    let work = f.ix.stk.n
    for j in irange(0, np) {
        let p = param_node(f, d, j)
        let x = node4(f.ast, D_FIELD(), f.ast.at.d[p], f.ast.to.d[p], f.ast.a.d[p], f.ast.b.d[p], f.ast.c.d[p], 1)
        // The record with documentation and attributes
        f.ast.xt.d[x] = f.ast.xt.d[p]
        f.ast.ty.d[x] = tl_at(f.ty, info(f, d, I_PARAMS()), j)
        ints_push(f.ix.stk, x)
    }
    let list = list_of(f.ast, f.ix.stk, work)
    f.ix.stk.n = work
    let rec = f.ast.pool.n
    for k in irange(0, R_SIZE()) { ints_push(f.ast.pool, 0) }
    f.ast.pool.d[rec + R_FLAGS()] = RF_PUB()
    f.ast.pool.d[rec + R_FIELDS()] = list
    let node1 = node3(f.ast, D_STRUCT(), f.ast.at.d[n], f.ast.to.d[n], rec, 0, 0)
    mut o = bytes_new(32)
    put_str(o, "Args<")
    put_name(o, f.nm, f.de.name.d[d])
    put_str(o, ">")
    let s = decl_new(f.de, D_STRUCT(), node1, f.de.mod.d[d], name_of(f.nm, o.d, 0, o.n), 0)
    flag_set(f, s, DF_GENS())
    let pars = fn_pars(f, d)
    info_set(f, s, I_GENS(), pars)
    info_set(f, s, I_SELF(), ty_make(f.ty, K_NOM(), s, pars))
    let at = f.de.pool.n
    for a in irange(0, np * FI_SIZE()) { ints_push(f.de.pool, 0) }
    for b in irange(0, np) {
        let y = list_at(f.ast, list, b)
        f.de.pool.d[at + b * FI_SIZE() + FI_NAME()] = f.ast.a.d[y]
        f.de.pool.d[at + b * FI_SIZE() + FI_TYPE()] = f.ast.ty.d[y]
        f.de.pool.d[at + b * FI_SIZE() + FI_DEFAULT()] = f.ast.c.d[y]
        f.de.pool.d[at + b * FI_SIZE() + FI_NODE()] = y
        tab_add(f.ix.tab, KT_FIELD(s), f.ast.a.d[y], b)
    }
    info_set(f, s, I_NFIELDS(), np)
    info_set(f, s, I_FIELDS(), at)
    f.de.state.d[s] = 4
    return s
}

// ---- in written types ---------------------------------------------------------------------------------------------------------------------
// F.Result; 0 = the type n is something else
fn item_result(mut f: Front, n: int, d: int) -> int {
    let path = f.ast.a.d[n]
    if f.ast.k.d[path] != N_FIELD() || f.lang.d[LANG_RESULT_OF()] == 0 { return 0 }
    let x = f.ast.a.d[path]
    if x == 0 { return 0 }
    if f.ast.k.d[x] != N_NAME() || !name_is(f.nm, f.ast.b.d[path], "Result") { return 0 }
    let g = generic_find(f, d, f.ast.a.d[x])
    if g == 0 { return 0 }
    item_need(f, d, g, f.ast.at.d[x])
    return ty_make(f.ty, K_NOM(), f.lang.d[LANG_RESULT_OF()], tl_one(f.ty, g))
}

// The F of Args<F>: a type parameter, or the name of a function
fn item_arg(mut f: Front, x: int, d: int) -> int {
    if f.ast.k.d[x] == Y_NAME() {
        let path = f.ast.a.d[x]
        mut own = true
        if f.ast.k.d[path] == N_NAME() { own = generic_find(f, d, f.ast.a.d[path]) == 0 }
        if own {
            let mark = diags_mark(f)
            let to = thing_path(f, path, f.de.mod.d[d])
            diags_drop(f, mark)
            if to > 0 { if f.de.kind.d[to] == D_FN() { return item_written(f, x, d, to) } }
        }
    }
    let t = type_node(f, x, d)
    if t == TY_ERR() { return t }
    let h = ty_head(f.ty, t)
    if f.ty.kind.d[h] == K_PAR() { item_need(f, d, h, f.ast.at.d[x]) ; return t }
    if f.ty.kind.d[h] == K_ITEM() || f.ty.kind.d[h] == K_VAR() { return t }
    let e = err(f, 210, f.ast.at.d[x], f.ast.to.d[x])
    say(f, "`Args` is made of the parameters of a function, this is ")
    tell_ty(f, h)
    why(f, e, f.ast.at.d[x])
    say(f, "write the name of a function, or the type parameter that stands for one")
    return TY_ERR()
}
fn item_written(mut f: Front, x: int, d: int, to: int) -> int {
    if f.de.state.d[to] == 1 {
        err(f, 219, f.ast.at.d[x], f.ast.to.d[x])
        say(f, "a function cannot take its own arguments as a parameter")
        return TY_ERR()
    }
    sig(f, to)
    mut xt = 0
    if fn_pars(f, to) != 0 {
        xt = args_node(f, x, f.ast.b.d[x], d, to)
        if xt < 0 { return TY_ERR() }
    } else { if f.ast.b.d[x] != 0 { no_args(f, x) ; return TY_ERR() } }
    let t = item_type(f, to, xt)
    if item_open(f, to) { return t }
    let e = err(f, 210, f.ast.at.d[x], f.ast.to.d[x])
    tell_name(f, f.de.name.d[to])
    say(f, " changes a parameter of its caller, so no structure can hold its arguments")
    why(f, e, decl_at(f, to))
    say(f, "it is declared here")
    return TY_ERR()
}

// Function d asks that its type parameter g is a function with a name
fn item_need(mut f: Front, d: int, g: int, at: int) {
    if f.de.kind.d[d] != D_FN() || f.ix.guard > 0 || f.lang.d[LANG_NAMED()] == 0 || f.ty.kind.d[g] != K_PAR() { return }
    let num = f.ty.a.d[g]
    if f.pa.own.d[num] != d && f.pa.own.d[num] != f.de.own.d[d] { return }
    let t = ty_make(f.ty, K_TRAIT(), f.lang.d[LANG_NAMED()], 0)
    mut i = f.ix.se.needs.n - 4
    while i >= 0 {
        if f.ix.se.needs.d[i] != d { break }
        if f.ix.se.needs.d[i + 1] == num && f.ix.se.needs.d[i + 2] == t { return }
        i -= 4
    }
    ints_push(f.ix.se.needs, d)
    ints_push(f.ix.se.needs, num)
    ints_push(f.ix.se.needs, t)
    ints_push(f.ix.se.needs, at)
}

// Does type t0 contain p in another place than Args<p> and p.Result?
fn item_mixed(mut f: Front, t0: int, p: int, depth: int) -> bool {
    let t = ty_head(f.ty, t0)
    if t == p || depth > 50 { return true }
    if (f.ty.flags.d[t] & TF_PAR()) == 0 { return false }
    let k = f.ty.kind.d[t]
    let a = f.ty.a.d[t]
    let b = f.ty.b.d[t]
    if k == K_PAR() { return false }
    if k == K_NOM() && (a == f.lang.d[LANG_ARGS()] || a == f.lang.d[LANG_RESULT_OF()]) { if ty_head(f.ty, tl_at(f.ty, b, 0)) == p { return false } }
    mut list = 0
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() { list = b } else { if k == K_TUPLE() || k == K_DIMS() || k == K_FN() || k == K_DFN() { list = a } }
    for i in irange(0, tl_len(f.ty, list)) { if item_mixed(f, tl_at(f.ty, list, i), p, depth + 1) { return true } }
    if k == K_FN() || k == K_DFN() { return item_mixed(f, b, p, depth + 1) }
    return if list == 0 && k != K_NOM() && k != K_TRAIT() && k != K_ITEM() && k != K_TUPLE() && k != K_DIMS() { item_mixed(f, a, p, depth + 1) } else { false }
}
