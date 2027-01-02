// Equality of types, search of impls, search of methods.
//
//   unify(mut f, a, b) -> bool                       makes two types equal by binding unknowns; binds nothing when it fails.
//                                                    An integer constant takes every number type, a float constant every float, neither a parameter
//   impl_find(mut f, trait_ty, self_ty, mut args) -> int
//                                                    how a type has a trait: an impl (args = its type arguments) or IMPL_*. trait_ty is of kind K_TRAIT;
//                                                    unknowns in its arguments become known when exactly one impl fits
//   bound_ok(mut f, ty, trait_ty) -> bool            has the type the trait? True as well while that depends on unknown types
//   method_find(mut f, ty, name, mut out) -> int     number of functions x.name(...) can mean; for each one three numbers in out: the function, its type
//                                                    arguments in the order of fn_pars (fresh unknowns for its own), conversions of the receiver
//                                                    (0, CV_FREEZE, CV_ITER or both, the first one in the lowest byte)
//   assoc_find(mut f, ty, name, mut out) -> int      the same for T.name: no conversions, constants too; ty may be a K_TRAIT
//   alias_find(mut f, ty, name) -> name              real name of the method that lists `name` in @alias, 0 = none
//   aliases_find(mut f, ty, name, mut out) -> int    all functions that list it: declarations in `out`; aliases_module(mut f, node, name, mut out) in a module
//   from_find(mut f, e1, e2, mut out) -> int         the function `from` that makes an e2 of an e1, 0 = none; out = list of its type arguments
//   trait_call(mut f, g, xt, mut out) -> int         which function runs when function g of a trait is called with type arguments xt (no unknowns, no
//                                                    parameters): a declaration, out = list of its type arguments; or IMPL_AUTO, IMPL_BUILTIN, IMPL_DYN; 0
//   trail_open(mut f) -> mark, trail_close(mut f, mark, keep)   try something and take its bindings back
//   need_call(mut f, g, xt, at)                      the body f.ix.env calls the generic function g; when xt has no unknowns any more
//   needs_test(mut f)                                after all bodies: is there what generic bodies need of their parameters without saying so?
//   field_par(mut f, ty) -> ty                       f.Type of `for f in fields(ty)`: a parameter that is believed to have every trait it is asked for
//
// Rules. An impl written for a type goes before one for all types (impl<T> X for T), that one before what the machine or the compiler make: so the
// library gives floats their own order, and an impl for all types serves numbers too.
// A generic parameter has the traits of its bounds and their parents, and those a `where` of the present declaration (f.ix.env) adds.
// Eq Ord Hash Show Copy are believed of every parameter: the need is recorded with the position f.ix.at and tested where a type is put in
// (not while f.ix.guard > 0, inside of `if const`: such code exists only for some types, the lowering tests it). The same five hold for structures,
// enums, tuples and arrays when all parts have them and nothing is a resource or a function, even if there is an impl for all types; Default
// as well for structures. Numbers have the operators and the order of the machine.
// Limits (spec 7.5): conditions of impls 32 deep, parts of types 400 deep. Each is reported once at f.ix.at and counts as "no".

fn IMPL_NONE() -> int { return 0 }
fn IMPL_AUTO() -> int { return 0 - 1 }     // part by part, made by the compiler
fn IMPL_BUILTIN() -> int { return 0 - 2 }  // operation of the machine on a built-in type
fn IMPL_BOUND() -> int { return 0 - 3 }    // promised by a bound of a generic parameter
fn IMPL_DYN() -> int { return 0 - 4 }      // through the table of a dyn
fn IMPL_MANY() -> int { return 0 - 5 }     // several fit
fn IMPL_LATER() -> int { return 0 - 6 }    // depends on a type that is not known yet

// ---- unify ------------------------------------------------------------------------------------------------------
// Unknowns made after the mark are forgotten too: the checker would report them as never found out
fn trail_open(mut f: Front) -> int {
    ints_push(f.ix.se.marks, f.ix.se.needs.n)
    ints_push(f.ix.se.marks, f.ty.vto.n)
    return f.ix.se.trail.n
}

fn trail_close(mut f: Front, mark: int, keep: bool) {
    f.ix.se.marks.n -= 2
    if !keep {
        while f.ix.se.trail.n > mark {
            f.ix.se.trail.n -= 1
            f.ty.vto.d[f.ix.se.trail.d[f.ix.se.trail.n]] = 0
        }
        f.ix.se.needs.n = f.ix.se.marks.d[f.ix.se.marks.n]
        let vars = f.ix.se.marks.d[f.ix.se.marks.n + 1]
        f.ty.vto.n = vars
        f.ty.vclass.n = vars
        f.ty.vat.n = vars
    }
    if f.ix.se.marks.n == 0 { f.ix.se.trail.n = 0 }
}

fn unify(mut f: Front, a: int, b: int) -> bool {
    if a == b { return true }
    let mark = trail_open(f)
    let ok = same_all(f, a, b)
    trail_close(f, mark, ok)
    return ok
}

// same_type with a fresh count of steps
fn same_all(mut f: Front, a: int, b: int) -> bool {
    f.ix.se.steps = 0
    return same_type(f, a, b, 0)
}

// Reports a limit of the search once for each position
fn limit_met(mut f: Front, s: str) {
    if tab_first(f.ix.tab, KT_TOLD(), f.ix.at) >= 0 { return }
    tab_add(f.ix.tab, KT_TOLD(), f.ix.at, 1)
    err(f, 219, f.ix.at, f.ix.at + 1)
    say(f, s)
}

fn bind(mut f: Front, v: int, to: int) {
    ints_push(f.ix.se.trail, f.ty.a.d[v])
    f.ty.vto.d[f.ty.a.d[v]] = to
}

// Does the unknown v occur in ty? Each type is looked at once
fn occurs(mut f: Front, v: int, ty: int) -> bool {
    f.ty.stamp += 1
    return occurs_in(f, v, ty)
}
fn occurs_in(mut f: Front, v: int, ty: int) -> bool {
    let t = ty_head(f.ty, ty)
    if t == v { return true }
    let k = f.ty.kind.d[t]
    if (f.ty.flags.d[t] & TF_VAR()) == 0 || k == K_VAR() || ty_seen(f.ty, t) { return false }
    ty_keep(f.ty, t, 0)
    let a = f.ty.a.d[t]
    let b = f.ty.b.d[t]
    if k == K_TUPLE() || k == K_DIMS() { return occurs_list(f, v, a) }
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() { return occurs_list(f, v, b) }
    if k == K_FN() || k == K_DFN() { return occurs_list(f, v, a) || occurs_in(f, v, b) }
    if k == K_ARR() || k == K_SIMD() { if occurs_in(f, v, b) { return true } }
    return occurs_in(f, v, a)
}
fn occurs_list(mut f: Front, v: int, list: int) -> bool {
    for i in irange(0, tl_len(f.ty, list)) { if occurs_in(f, v, tl_at(f.ty, list, i)) { return true } }
    return false
}

fn same_type(mut f: Front, a: int, b: int, depth: int) -> bool {
    let x = ty_head(f.ty, a)
    let y = ty_head(f.ty, b)
    if x == y || x == TY_ERR() || y == TY_ERR() { return true }
    let k = f.ty.kind.d[x]
    let l = f.ty.kind.d[y]
    if k == K_VAR() { return same_var(f, x, y, l) }
    if l == K_VAR() { return same_var(f, y, x, k) }
    if k == K_RANK() || k == K_BLANK() || l == K_RANK() || l == K_BLANK() { return same_shape(f, x, y) }
    // A function with a name is one of its type
    if k == K_ITEM() && l == K_FN() { return same_type(f, item_fn(f, x), y, depth + 1) }
    if l == K_ITEM() && k == K_FN() { return same_type(f, x, item_fn(f, y), depth + 1) }
    if k != l { return false }
    f.ix.se.steps += 1
    if f.ix.se.steps > 200000 || depth > 900 {
        limit_met(f, "the types here have too many parts to be compared")
        return true
    }
    // Different types without unknowns are different
    if (bor(f.ty.flags.d[x], f.ty.flags.d[y]) & 13) == 0 && k != K_NUM() && k != K_DIMS() && k != K_NOM() { return false }
    let xa = f.ty.a.d[x]
    let ya = f.ty.a.d[y]
    let xb = f.ty.b.d[x]
    let yb = f.ty.b.d[y]
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() { return xa == ya && same_list(f, xb, yb, depth + 1) }
    if k == K_RUN() || k == K_MRUN() || k == K_PTR() || k == K_MUT() || k == K_DYN() || k == K_META() { return same_type(f, xa, ya, depth + 1) }
    if k == K_ARR() || k == K_SIMD() {
        if !same_type(f, xa, ya, depth + 1) { return false }
        return same_type(f, xb, yb, depth + 1)
    }
    if k == K_TUPLE() || k == K_DIMS() { return same_list(f, xa, ya, depth + 1) }
    if k == K_FN() || k == K_DFN() {
        if !same_list(f, xa, ya, depth + 1) { return false }
        return same_type(f, xb, yb, depth + 1)
    }
    // A dimension that is known only at run time goes with every other
    if k == K_NUM() { return xa < 0 || ya < 0 }
    return false
}

// One of both is the number of dimensions of a shape, or a list of dimensions whose sizes are open
fn same_shape(mut f: Front, x: int, y: int) -> bool {
    let k = f.ty.kind.d[x]
    let l = f.ty.kind.d[y]
    if (k == K_RANK() && l != K_RANK()) || (l == K_RANK() && k != K_RANK()) {
        // Shape<s> and [int; 3]
        mut s = x
        mut n = y
        if l == K_RANK() { s = y ; n = x }
        if f.ty.kind.d[n] != K_NUM() { return false }
        return same_rank(f, f.ty.a.d[s], dims_open(f.ty, min2(max2(f.ty.a.d[n], 0), 64)))
    }
    return same_rank(f, x, y)
}

// Have both as many dimensions? What is unknown gets them, with open sizes
fn same_rank(mut f: Front, a: int, b: int) -> bool {
    let x = rank_of(f, a)
    let y = rank_of(f, b)
    if x == y || x == TY_ERR() || y == TY_ERR() { return true }
    let k = f.ty.kind.d[x]
    let l = f.ty.kind.d[y]
    if k == K_VAR() && l == K_VAR() { return same_var(f, x, y, l) }
    if k == K_VAR() { return same_var(f, x, ty_shaped(f.ty, K_BLANK(), y, 0), K_BLANK()) }
    if l == K_VAR() { return same_var(f, y, ty_shaped(f.ty, K_BLANK(), x, 0), K_BLANK()) }
    return k == K_DIMS() && l == K_DIMS() && tl_len(f.ty, f.ty.a.d[x]) == tl_len(f.ty, f.ty.a.d[y])
}
fn rank_of(f: Front, a: int) -> int {
    mut x = ty_head(f.ty, a)
    while f.ty.kind.d[x] == K_RANK() || f.ty.kind.d[x] == K_BLANK() { x = ty_head(f.ty, f.ty.a.d[x]) }
    return x
}

fn same_list(mut f: Front, a: int, b: int, depth: int) -> bool {
    if a == b { return true }
    let n = tl_len(f.ty, a)
    if tl_len(f.ty, b) != n { return false }
    for i in irange(0, n) { if !same_type(f, tl_at(f.ty, a, i), tl_at(f.ty, b, i), depth) { return false } }
    return true
}

// v is unknown, t something else whose kind is k
fn same_var(mut f: Front, v: int, t: int, k: int) -> bool {
    let cv1 = f.ty.vclass.d[f.ty.a.d[v]]
    if k == K_VAR() {
        // The one that says less follows the other; an integer constant beside a float one becomes a float. Otherwise the younger one follows
        let ct = f.ty.vclass.d[f.ty.a.d[t]]
        if cv1 < ct || (cv1 == ct && f.ty.a.d[v] > f.ty.a.d[t]) { bind(f, v, t) } else { bind(f, t, v) }
        return true
    }
    if cv1 == VC_ANY() {
        if occurs(f, v, t) { return false }
        bind(f, v, t)
        return true
    }
    if is_float_ty(t) || (cv1 == VC_INT() && is_int_ty(t)) { bind(f, v, t) ; return true }
    // x * 0.5 with x: T and T: Float: the constant becomes a T where T is known
    if k == K_PAR() { if par_number(f, t, cv1) { bind(f, v, t) ; return true } }
    return false
}

// Does the type parameter t stand for a number that a constant of this class can become (VC_ANY: for any number)? The traits above its bounds count
fn par_number(mut f: Front, t: int, class: int) -> bool {
    if f.ty.b.d[t] == PK_FIELD() && class > VC_ANY() {
        // The type of a field: whether it is a number is tested for every field
        need_add(f, t, ty_make(f.ty, K_TRAIT(), f.lang.d[if class == VC_FLOAT() { LANG_FLOAT() } else { LANG_NUM() }], 0))
        return true
    }
    if f.ty.b.d[t] != PK_TYPE() { return false }
    let from = f.ix.stk.n
    par_bounds(f, t)
    mut yes = false
    for i in irange(from, f.ix.stk.n) {
        let l = lang_no(f, f.ty.a.d[f.ix.stk.d[i]])
        if l == LANG_FLOAT() || (class != VC_FLOAT() && (l == LANG_NUM() || l == LANG_INT())) { yes = true }
    }
    f.ix.stk.n = from
    return yes
}

// ---- bounds of parameters --------------------------------------------------------------------------------------------
// Appends all traits that parameter p is known to have to f.ix.stk: its bounds, those of a where of the present
// declaration, and the parents of all of them. Parents of a trait come behind it
fn par_bounds(mut f: Front, p: int) {
    let from = f.ix.stk.n
    // F.Result has only what a where says of it
    if f.ty.kind.d[p] == K_PAR() {
        let num = f.ty.a.d[p]
        if f.ty.b.d[p] == PK_FIELD() { return }
        if f.de.state.d[f.pa.own.d[num]] == 0 { sig(f, f.pa.own.d[num]) }
        let list = f.pa.bounds.d[num]
        for i in irange(0, tl_len(f.ty, list)) { ints_push(f.ix.stk, tl_at(f.ty, list, i)) }
    }
    mut e = f.ix.env
    while e > 0 {
        let pairs = info(f, e, I_BOUNDS())
        if pairs != 0 && f.de.kind.d[e] != D_TRAIT() {
            for j in irange(0, f.de.pool.d[pairs]) {
                if f.de.pool.d[pairs + 1 + j * 2] == p { ints_push(f.ix.stk, f.de.pool.d[pairs + 2 + j * 2]) }
            }
        }
        e = f.de.own.d[e]
    }
    parents_all(f, from, p)
}

// Has the parameter p a written bound with trait td, whatever its arguments?
fn par_has(mut f: Front, p: int, td: int) -> bool {
    let from = f.ix.stk.n
    par_bounds(f, p)
    mut yes = false
    for i in irange(from, f.ix.stk.n) { if f.ty.a.d[f.ix.stk.d[i]] == td { yes = true } }
    f.ix.stk.n = from
    return yes
}

// Appends the parents of the traits on the stack from `from` on, and theirs
fn parents_all(mut f: Front, from: int, whose: int) {
    mut at = from
    while at < f.ix.stk.n && f.ix.stk.n - from < 200 {
        parents_push(f, f.ix.stk.d[at], whose, from)
        at += 1
    }
}

// The parents of trait type t with Self replaced by `whose`, unless the stack has them from `from` on
fn parents_push(mut f: Front, t: int, whose: int, from: int) {
    let td = f.ty.a.d[t]
    if f.de.state.d[td] == 0 { sig(f, td) }
    let me = info(f, td, I_SELF())
    let up = f.pa.bounds.d[f.ty.a.d[me]]
    if tl_len(f.ty, up) < 2 { return }
    let pars = info(f, td, I_GENS())
    for i in irange(1, tl_len(f.ty, up)) {
        let u = ty_subst(f.ty, ty_subst(f.ty, tl_at(f.ty, up, i), pars, f.ty.b.d[t]), tl_one(f.ty, me), tl_one(f.ty, whose))
        mut seen = false
        for j in irange(from, f.ix.stk.n) { if f.ix.stk.d[j] == u { seen = true } }
        if !seen { ints_push(f.ix.stk, u) }
    }
}

// ---- table of impls -------------------------------------------------------------------------------------------------------
// The outermost constructor of a type as a number; HEAD_ANY for a parameter: such an impl is for every type
fn HEAD_ANY() -> int { return K_PAR() }
fn head_of(f: Front, ty: int) -> int {
    let k = f.ty.kind.d[ty]
    if k == K_FIXED() || k == K_NOM() { return f.ty.a.d[ty] * 32 + k }
    if k == K_DYN() { return f.ty.a.d[f.ty.a.d[ty]] * 32 + k }
    return k
}

// The same from the written type of an impl, without reading more than its outermost name; -1 = unknown
fn head_node(mut f: Front, n: int, d: int) -> int {
    let k = f.ast.k.d[n]
    let a = f.ast.a.d[n]
    if k == Y_RUN() { return K_RUN() }
    if k == Y_ARR() { return K_ARR() }
    if k == Y_MUT() { if f.ast.k.d[a] == Y_RUN() { return K_MRUN() } ; return head_node(f, a, d) }
    if k == Y_OPT() { return f.lang.d[LANG_OPTION()] * 32 + K_NOM() }
    if k == Y_RES() { return f.lang.d[LANG_RESULT()] * 32 + K_NOM() }
    if k == Y_FN() { if f.ast.c.d[n] == 1 { return K_DFN() } ; return K_FN() }
    if k == Y_TUPLE() {
        if list_len(f.ast, a) == 0 { return TY_UNIT() * 32 }
        if list_len(f.ast, a) == 1 { return head_node(f, list_at(f.ast, a, 0), d) }
        return K_TUPLE()
    }
    if k == Y_DYN() {
        if f.ast.k.d[a] == Y_FN() { return K_DFN() }
        if f.ast.k.d[a] != Y_NAME() { return 0 - 1 }
        let td = quiet_path(f, f.ast.a.d[a], d)
        if td > 0 { return td * 32 + K_DYN() }
        return 0 - 1
    }
    if k != Y_NAME() { return 0 - 1 }
    if f.ast.k.d[a] == N_NAME() {
        let name = f.ast.a.d[a]
        if generic_find(f, d, name) != 0 { return HEAD_ANY() }
        let e = tab_first(f.ix.tab, KT_BUILTIN(), name)
        if e >= 0 { return f.ix.tab.val.d[e] * 32 }
        if name == word(f, WR_PTR()) { return K_PTR() }
        if name == word(f, WR_SIMD()) { return K_SIMD() }
    }
    let t = quiet_path(f, a, d)
    if t <= 0 {
        if t == 0 && f.ast.k.d[a] == N_NAME() && type_lanes(f, f.ast.a.d[a]) != 0 { return K_SIMD() }
        return 0 - 1
    }
    if f.de.kind.d[t] == D_ALIAS() {
        // Impls are entered for every program: a mistake in the alias is told to those who reach it, who then read it again
        let mark = diags_mark(f)
        let known = f.de.state.d[t] == 2
        let good = sig(f, t)
        if !known && f.dg.code.n > mark {
            diags_drop(f, mark)
            f.de.state.d[t] = 0
            return 0 - 1
        }
        if !good { return 0 - 1 }
        return head_of(f, info(f, t, I_RESULT()))
    }
    return t * 32 + K_NOM()
}

// The declaration a path names, without messages; the signature of the impl reports them later
fn quiet_path(mut f: Front, path: int, d: int) -> int {
    let mark = diags_mark(f)
    let t = thing_path(f, path, f.de.mod.d[d])
    diags_drop(f, mark)
    return t
}

fn impls_enter(mut f: Front) {
    for i in irange(f.ix.idone, f.ix.impls.n) {
        let d = f.ix.impls.d[i]
        let n = f.de.node.d[d]
        let h = head_node(f, dec(f.ast, n, R_SELF()), d)
        info_set(f, d, I_NPAR(), h)
        let tn = dec(f.ast, n, R_TRAIT())
        if tn != 0 {
            if f.ast.k.d[tn] == Y_NAME() {
                let td = quiet_path(f, f.ast.a.d[tn], d)
                if td > 0 { tab_add(f.ix.tab, KT_IMPL(td), h, d) }
            }
        } else {
            let list = info(f, d, I_MEMBERS())
            for j in irange(0, pool_len(f, list)) {
                let g = pool_at(f, list, j)
                if h >= 0 && f.de.kind.d[g] != D_ATYPE() {
                    tab_add(f.ix.tab, KT_METHOD(h), f.de.name.d[g], g)
                    if has_flag(f, g, DF_ALIAS()) { aliases_enter(f, g, KT_ALIAS(h)) }
                }
            }
        }
    }
    f.ix.idone = f.ix.impls.n
    f.ix.se.epoch += 1
}

// The names in @alias("a", "b") of function g into table `key`
fn aliases_enter(mut f: Front, g: int, key: int) {
    let args = f.ast.b.d[attr_find(f, g, word(f, WD_ATTR() + AT_ALIAS()))]
    for i in irange(0, list_len(f.ast, args)) {
        let x = f.ast.a.d[list_at(f.ast, args, i)]
        if f.ast.k.d[x] == N_STR() { tab_add(f.ix.tab, key, name_of(f.nm, f.src.lits.d, f.ast.a.d[x], f.ast.b.d[x]), g) }
    }
}

// ---- search of impls ----------------------------------------------------------------------------------------------------------
fn impl_find(mut f: Front, trait_ty: int, self_ty: int, mut args: Ints) -> int {
    args.n = 0
    let r = impl_get(f, trait_ty, self_ty)
    if r > 0 { for i in irange(0, tl_len(f.ty, f.ix.se.got)) { ints_push(args, tl_at(f.ty, f.ix.se.got, i)) } }
    return r
}

fn bound_ok(mut f: Front, ty: int, trait_ty: int) -> bool { return impl_get(f, trait_ty, ty) != 0 }

// The trait td with an unknown for each argument
fn trait_open(mut f: Front, td: int) -> int {
    gens(f, td)
    let pars = info(f, td, I_GENS())
    if pars == 0 { return ty_make(f.ty, K_TRAIT(), td, 0) }
    return ty_make(f.ty, K_TRAIT(), td, args_unknown(f, pars, 0))
}

// How type s has the trait td, whatever its arguments; they are in f.ix.se.full afterwards, a K_TRAIT. Remembered for types that are known completely
fn trait_of(mut f: Front, td: int, self_ty: int) -> int {
    let s = ty_full(f.ty, self_ty)
    gens(f, td)
    if info(f, td, I_GENS()) == 0 {
        let t0 = ty_make(f.ty, K_TRAIT(), td, 0)
        let r0 = impl_get(f, t0, s)
        f.ix.se.full = t0
        return r0
    }
    let plain = (f.ty.flags.d[s] & 7) == 0
    if plain {
        let e = tab_first(f.ix.tab, KT_ANYARGS(td), s)
        if e >= 0 {
            let at0 = f.ix.tab.val.d[e]
            if f.ix.se.found.d[at0 + 2] == f.ix.se.epoch {
                f.ix.se.got = f.ix.se.found.d[at0 + 1]
                f.ix.se.full = f.ix.se.found.d[at0 + 3]
                return f.ix.se.found.d[at0]
            }
        }
    }
    let t = trait_open(f, td)
    let r = impl_get(f, t, s)
    f.ix.se.full = ty_full(f.ty, t)
    if plain && f.ix.se.busy.n == 0 && r != IMPL_MANY() { found_put(f, KT_ANYARGS(td), s, r, f.ix.se.full) }
    return r
}

fn found_put(mut f: Front, key: int, s: int, r: int, full: int) {
    // Finding an impl for Linear<i,o> can leave the batch dimension
    // unknown. A speculative lookup rolls back its variables and the next
    // lookup may reuse their numbers. Only cache fully resolved answers.
    if (f.ty.flags.d[full] & TF_VAR()) != 0 || (list_flags(f.ty, f.ix.se.got) & TF_VAR()) != 0 { return }
    let at = ints_push(f.ix.se.found, r)
    ints_push(f.ix.se.found, f.ix.se.got)
    ints_push(f.ix.se.found, f.ix.se.epoch)
    ints_push(f.ix.se.found, full)
    let old = tab_first(f.ix.tab, key, s)
    if old >= 0 { f.ix.tab.val.d[old] = at } else { tab_add(f.ix.tab, key, s, at) }
}

// The impl as impl_find answers it; its type arguments are the list f.ix.se.got
fn impl_get(mut f: Front, trait_ty: int, self_ty: int) -> int {
    let s = ty_full(f.ty, self_ty)
    let t = ty_full(f.ty, trait_ty)
    f.ix.se.got = 0
    if s == TY_ERR() || s == TY_NEVER() || t == TY_ERR() { return IMPL_AUTO() }
    let plain = (bor(f.ty.flags.d[s], f.ty.flags.d[t]) & 7) == 0
    if plain {
        let e = tab_first(f.ix.tab, KT_FOUND(t), s)
        if e >= 0 {
            let at = f.ix.tab.val.d[e]
            if f.ix.se.found.d[at + 2] == f.ix.se.epoch {
                f.ix.se.got = f.ix.se.found.d[at + 1]
                return f.ix.se.found.d[at]
            }
        }
    }
    // Impls whose conditions branch or lead to ever larger types must not run for ever
    search_begin(f)
    f.ix.se.fuel -= 1
    if f.ix.se.fuel <= 0 || f.ix.se.depth > 32 || f.ix.se.busy.n > 800 {
        if f.ix.se.fuel == 0 { f.ix.se.tired += 1 }
        limit_met(f, "the search for an implementation leads through more than 32 conditions or 400 nested types")
        return IMPL_NONE()
    }
    // What an answer rests on: a type that contains itself is believed to have the trait while its other parts are looked at
    let outer = f.ix.se.lean
    f.ix.se.lean = LEAN_NONE()
    let r = impl_search(f, t, s)
    let mine = f.ix.se.lean
    if plain && f.ix.se.fuel > 0 && (r == 0 || mine >= f.ix.se.busy.n) { found_put(f, KT_FOUND(t), s, r, t) }
    if mine >= f.ix.se.busy.n { f.ix.se.lean = outer } else { f.ix.se.lean = min2(outer, mine) }
    return r
}
fn LEAN_NONE() -> int { return 1000000000 }

// A question from outside gets its steps
fn search_begin(mut f: Front) {
    if f.ix.se.depth != 0 || f.ix.se.busy.n != 0 { return }
    f.ix.se.fuel = 100000
    if f.ix.se.tired > 20 { f.ix.se.fuel = 300 }
    f.ix.se.lean = LEAN_NONE()
}

// t and s are complete except for unknowns that are really unknown
fn impl_search(mut f: Front, t: int, s: int) -> int {
    let td = f.ty.a.d[t]
    let k = f.ty.kind.d[s]
    if k == K_VAR() { return impl_var(f, t, s) }
    if k == K_PAR() && f.ty.b.d[s] == PK_FIELD() { need_add(f, s, t) ; return IMPL_BOUND() }
    if k == K_ITEM() {
        // Everything but its name is that of a function of its type
        if lang_no(f, td) != LANG_NAMED() { return impl_get(f, t, item_fn(f, s)) }
        return if item_open(f, f.ty.a.d[s]) { IMPL_BUILTIN() } else { IMPL_NONE() }
    }
    if k == K_PAR() || k == K_DYN() || k == K_NOM() && f.ty.a.d[s] == f.ty.res_d && f.ty.res_d != 0 {
        let b = impl_promised(f, t, s, k)
        if b != 0 { return b }
    }
    let item = lang_no(f, td)
    if k == K_PAR() && is_believed(item) { need_add(f, s, t) ; return IMPL_BOUND() }
    let open = (f.ty.flags.d[t] & TF_VAR()) != 0
    // What somebody wrote for this very type. With open arguments the machine is one more candidate: f32 * ? may be f32 * f32 or f32 * Vec3
    let r = impl_written(f, t, s, tab_first(f.ix.tab, KT_IMPL(td), head_of(f, s)), item, open)
    if r != 0 { return r }
    if item != 0 && open { if impl_machine(f, t, s, item) { return IMPL_BUILTIN() } }
    if k == K_PAR() { return IMPL_NONE() }
    // An exclusive run has what a run has
    if k == K_MRUN() { return impl_get(f, t, ty_run(f.ty, f.ty.a.d[s])) }
    let general = tab_first(f.ix.tab, KT_IMPL(td), HEAD_ANY())
    if is_believed(item) && (k == K_NOM() || k == K_TUPLE() || k == K_ARR() || k == K_FN() || k == K_DFN() || k == K_DYN()) {
        // An impl for all types says how, the parts say whether
        if !impl_auto(f, item, s, k) { return IMPL_NONE() }
        if general < 0 { return IMPL_AUTO() }
    }
    if general >= 0 {
        let g = impl_written(f, t, s, general, 0, false)
        if g != 0 { return g }
    }
    if item != 0 && !open { if impl_machine(f, t, s, item) { return IMPL_BUILTIN() } }
    if impl_auto(f, item, s, k) { return IMPL_AUTO() }
    return IMPL_NONE()
}

// Traits that need no written bound
fn is_believed(item: int) -> bool { return item == LANG_EQ() || item == LANG_ORD() || item == LANG_HASH() || item == LANG_SHOW() || item == LANG_COPY() || item == LANG_NAMED() }

// The type is not known. A constant can only be one of the numbers: int and f64 first
fn impl_var(mut f: Front, t: int, s: int) -> int {
    let class = f.ty.vclass.d[f.ty.a.d[s]]
    if class == VC_ANY() { return IMPL_LATER() }
    if class == VC_INT() {
        let r = impl_get(f, t, TY_INT())
        if r != 0 { return r }
    }
    let r2 = impl_get(f, t, TY_F64())
    if r2 != 0 { bind(f, s, TY_F64()) ; return r2 }
    mut ty = TY_I8()
    if class == VC_FLOAT() { ty = TY_F16() }
    while ty <= TY_F32() {
        let r3 = impl_get(f, t, ty)
        if r3 != 0 { bind(f, s, ty) ; return r3 }
        ty += 1
    }
    return IMPL_NONE()
}

// What the bounds of a parameter or the trait of a dyn promise
fn impl_promised(mut f: Front, t: int, s: int, k: int) -> int {
    let from = f.ix.stk.n
    if k == K_PAR() || k == K_NOM() { par_bounds(f, s) } else {
        ints_push(f.ix.stk, f.ty.a.d[s])
        parents_all(f, from, s)
    }
    let to = f.ix.stk.n
    mut hit = 0
    mut count = 0
    for i in irange(from, to) {
        let b = f.ix.stk.d[i]
        if f.ty.a.d[b] == f.ty.a.d[t] {
            let mark = trail_open(f)
            let ok = same_all(f, b, t)
            trail_close(f, mark, false)
            if ok { count += 1 ; if hit == 0 { hit = b } }
        }
    }
    f.ix.stk.n = from
    if count == 0 { return 0 }
    if count > 1 { return IMPL_MANY() }
    unify(f, hit, t)
    if k == K_PAR() || k == K_NOM() { return IMPL_BOUND() }
    return IMPL_DYN()
}

// The impls in the table from entry `first` on that fit. open: the arguments of the trait are not known, so the operation of the
// machine is a candidate as well
fn impl_written(mut f: Front, t: int, s: int, first: int, item: int, open: bool) -> int {
    if first < 0 { return 0 }
    let more = item != 0 && open
    if f.ix.tab.next.d[first] < 0 && !more { return impl_one(f, t, s, f.ix.tab.val.d[first]) }
    mut hit = 0
    mut count = 0
    mut e = first
    while e >= 0 && f.ix.se.fuel > 0 {
        let d = f.ix.tab.val.d[e]
        let mark = trail_open(f)
        let ok = impl_try(f, t, s, d)
        trail_close(f, mark, false)
        if ok { count += 1 ; hit = d }
        e = f.ix.tab.next.d[e]
    }
    if count == 0 { return 0 }
    if count > 1 { return IMPL_MANY() }
    if more {
        let mark2 = trail_open(f)
        let both = impl_machine(f, t, s, item)
        trail_close(f, mark2, false)
        if both { return IMPL_MANY() }
    }
    return impl_one(f, t, s, hit)
}

fn impl_one(mut f: Front, t: int, s: int, d: int) -> int {
    let mark = trail_open(f)
    let ok = impl_try(f, t, s, d)
    trail_close(f, mark, ok)
    if !ok { return 0 }
    return d
}

// Does impl d give type s the trait t? Binds unknowns; the arguments of the impl are left in f.ix.se.got
fn impl_try(mut f: Front, t: int, s: int, d: int) -> bool {
    if f.de.state.d[d] == 0 { sig(f, d) }
    let have = info(f, d, I_TRAIT())
    if have == 0 { return false }
    let pars = info(f, d, I_GENS())
    let args = args_unknown(f, pars, 0)
    if !same_all(f, ty_subst(f.ty, info(f, d, I_SELF()), pars, args), s) { return false }
    if !same_all(f, ty_subst(f.ty, have, pars, args), t) { return false }
    if !bounds_hold(f, d, pars, args) { return false }
    f.ix.se.got = tl_full(f.ty, args)
    return true
}

// Are the bounds of declaration d true when its parameters stand for args? A bound on an unknown type counts as true once
// the others had the chance to make it known
fn bounds_hold(mut f: Front, d: int, pars: int, args: int) -> bool {
    search_begin(f)
    f.ix.se.depth += 1
    let ok = bounds_all(f, d, pars, args)
    f.ix.se.depth -= 1
    return ok
}

fn bounds_all(mut f: Front, d: int, pars: int, args: int) -> bool {
    mut round = 0
    while round < 2 {
        mut open = false
        for i in irange(0, tl_len(f.ty, pars)) {
            let list = f.pa.bounds.d[f.ty.a.d[tl_at(f.ty, pars, i)]]
            for j in irange(0, tl_len(f.ty, list)) {
                let r = impl_get(f, ty_subst(f.ty, tl_at(f.ty, list, j), pars, args), tl_at(f.ty, args, i))
                if r == 0 { return false }
                if r == IMPL_LATER() || r == IMPL_MANY() { open = true }
            }
        }
        let pairs = info(f, d, I_BOUNDS())
        if pairs != 0 {
            for q in irange(0, f.de.pool.d[pairs]) {
                let r2 = impl_get(f, ty_subst(f.ty, f.de.pool.d[pairs + 2 + q * 2], pars, args), ty_subst(f.ty, f.de.pool.d[pairs + 1 + q * 2], pars, args))
                if r2 == 0 { return false }
                if r2 == IMPL_LATER() || r2 == IMPL_MANY() { open = true }
            }
        }
        if !open { return true }
        round += 1
    }
    return true
}

// Traits the machine gives to built-in types. The operators stay inside the type
fn impl_machine(mut f: Front, t: int, s: int, item: int) -> bool {
    let k = f.ty.kind.d[s]
    if item == LANG_RESOURCE() { return k == K_NOM() && routine_of(f, f.ty.a.d[s]) != 0 }
    if item == LANG_COPY() { return k == K_FIXED() || k == K_RUN() || k == K_MRUN() || k == K_PTR() || k == K_SIMD() }
    if k == K_PTR() { return item == LANG_EQ() || item == LANG_ORD() }
    if k != K_FIXED() { return false }
    let number = s >= TY_I8() && s <= TY_F64()
    if item == LANG_EQ() || item == LANG_ORD() { return s >= TY_UNIT() && s <= TY_F64() }
    if item == LANG_NUM() { return number }
    if item == LANG_INT() { return is_int_ty(s) }
    if item == LANG_FLOAT() { return is_float_ty(s) }
    if item < LANG_ADD() || item > LANG_NEG() || !number { return false }
    if item == LANG_NEG() && is_int_ty(s) && !is_signed_ty(s) { return false }
    let mark = trail_open(f)
    let args = f.ty.b.d[t]
    mut ok = true
    for i in irange(0, tl_len(f.ty, args)) { if ok { ok = same_type(f, tl_at(f.ty, args, i), s, 0) } }
    trail_close(f, mark, ok)
    return ok
}

// The routine in @resource("routine") of structure d: the node of its text, 0 = none
fn routine_of(f: Front, d: int) -> int {
    if !has_flag(f, d, DF_RESOURCE()) { return 0 }
    let args = f.ast.b.d[attr_find(f, d, word(f, WD_ATTR() + AT_RESOURCE()))]
    if list_len(f.ast, args) == 0 { return 0 }
    return f.ast.a.d[list_at(f.ast, args, 0)]
}

// Part by part. A type that contains itself has the trait when all its other parts have it
fn impl_auto(mut f: Front, item: int, s: int, k: int) -> bool {
    if item < LANG_EQ() || item > LANG_COPY() { return false }
    // The table of a dyn knows how its value is copied
    if k == K_DYN() { return item == LANG_COPY() }
    if k != K_NOM() && k != K_TUPLE() && k != K_ARR() { return false }
    mut i = 0
    while i < f.ix.se.busy.n {
        if f.ix.se.busy.d[i] == item && f.ix.se.busy.d[i + 1] == s {
            f.ix.se.lean = min2(f.ix.se.lean, i)
            return true
        }
        i += 2
    }
    ints_push(f.ix.se.busy, item)
    ints_push(f.ix.se.busy, s)
    mut ok = false
    if k == K_NOM() { ok = parts_nominal(f, item, s) }
    if k == K_TUPLE() {
        ok = true
        let list = f.ty.a.d[s]
        for j in irange(0, tl_len(f.ty, list)) { if ok { ok = part_has(f, item, tl_at(f.ty, list, j)) } }
    }
    if k == K_ARR() { ok = part_has(f, item, f.ty.a.d[s]) }
    f.ix.se.busy.n -= 2
    return ok
}

// Has the type an impl of Eq that somebody wrote for it?
fn eq_written(mut f: Front, s: int) -> bool {
    let td = f.lang.d[LANG_EQ()]
    if td == 0 { return false }
    let e = tab_first(f.ix.tab, KT_IMPL(td), head_of(f, s))
    if e < 0 { return false }
    return impl_get(f, ty_make(f.ty, K_TRAIT(), td, 0), s) > 0
}

fn part_has(mut f: Front, item: int, ty: int) -> bool {
    let td = f.lang.d[item]
    if td == 0 { return true }
    return impl_get(f, ty_make(f.ty, K_TRAIT(), td, 0), ty) != 0
}

fn parts_nominal(mut f: Front, item: int, s: int) -> bool {
    let d = f.ty.a.d[s]
    let args = f.ty.b.d[s]
    if f.de.state.d[d] == 0 { sig(f, d) }
    let pars = info(f, d, I_GENS())
    if has_flag(f, d, DF_RESOURCE()) { return false }
    // Two values that are equal by an own `==` need equal hashes: nobody but the author knows how
    if item == LANG_HASH() && eq_written(f, s) { return false }
    if f.de.kind.d[d] == D_STRUCT() { return parts_fields(f, item, info(f, d, I_FIELDS()), info(f, d, I_NFIELDS()), pars, args) }
    if item == LANG_DEFAULT() { return false }
    for v in irange(0, info(f, d, I_NFIELDS())) {
        let r = variant_rec(f, d, v)
        if !parts_fields(f, item, f.de.pool.d[r + VI_FIELDS()], f.de.pool.d[r + VI_NFIELDS()], pars, args) { return false }
    }
    return true
}

fn parts_fields(mut f: Front, item: int, at: int, count: int, pars: int, args: int) -> bool {
    for i in irange(0, count) {
        let r = at + i * FI_SIZE()
        if item != LANG_DEFAULT() || f.de.pool.d[r + FI_DEFAULT()] == 0 {
            if !part_has(f, item, ty_subst(f.ty, f.de.pool.d[r + FI_TYPE()], pars, args)) { return false }
        }
    }
    return true
}

// ---- functions of traits and impls ------------------------------------------------------------------------------------------------
// The function of the trait that function g of an impl stands for, 0 = none
fn trait_fn(mut f: Front, g: int) -> int {
    let known = info(f, g, I_TRAITFN())
    if known != 0 { return known }
    let own = f.de.own.d[g]
    if own == 0 { return 0 }
    if f.de.kind.d[own] != D_IMPL() { return 0 }
    if f.de.state.d[own] == 0 { sig(f, own) }
    let t = info(f, own, I_TRAIT())
    if t == 0 { return 0 }
    let tf = member_find(f, f.ty.a.d[t], f.de.name.d[g])
    if tf != 0 { info_set(f, g, I_TRAITFN(), tf) }
    return tf
}

fn has_body(f: Front, g: int) -> bool { return dec(f.ast, f.de.node.d[g], R_BODY()) != 0 }

// Does a dyn value call trait function g through its table? Not when each type of a call needs a function of its own, and only when the type
// of the value stands in front of the dot and nowhere else
fn by_table(mut f: Front, g: int) -> bool {
    if f.de.kind.d[g] != D_FN() { return false }
    sig(f, g)
    let np = info(f, g, I_NPAR())
    if info(f, g, I_GENS()) != 0 || np == 0 { return false }
    if f.ast.a.d[param_node(f, g, 0)] != NM_SELF() { return false }
    let me = info(f, f.de.own.d[g], I_SELF())
    for i in irange(1, np) { if has_in(f, tl_at(f.ty, info(f, g, I_PARAMS()), i), me) { return false } }
    return !has_in(f, info(f, g, I_RESULT()), me)
}

fn trait_call(mut f: Front, g: int, xt: int, mut out: Ints) -> int {
    out.n = 0
    let td = f.de.own.d[g]
    if lang_no(f, td) == LANG_NAMED() {
        // f(..a) calls the function itself
        let me = ty_head(f.ty, tl_at(f.ty, xt, 0))
        if f.ty.kind.d[me] == K_ITEM() { ints_push(out, f.ty.b.d[me]) ; return f.ty.a.d[me] }
    }
    gens(f, td)
    let count = tl_len(f.ty, info(f, td, I_GENS()))
    let base = f.ix.stk.n
    for i in irange(0, count) { ints_push(f.ix.stk, tl_at(f.ty, xt, 1 + i)) }
    let r = impl_get(f, ty_make(f.ty, K_TRAIT(), td, stk_list(f, base)), tl_at(f.ty, xt, 0))
    if r > 0 {
        let h = member_find(f, r, f.de.name.d[g])
        if h != 0 {
            let got = f.ix.se.got
            for a in irange(0, tl_len(f.ty, got)) { ints_push(f.ix.stk, tl_at(f.ty, got, a)) }
            for b in irange(1 + count, tl_len(f.ty, xt)) { ints_push(f.ix.stk, tl_at(f.ty, xt, b)) }
            ints_push(out, stk_list(f, base))
            return h
        }
    }
    if r == 0 { return 0 }
    // The type behind a dyn may have a function of its own in the place of the body in the trait
    if r == IMPL_DYN() { if by_table(f, g) { return r } }
    // Not in the impl: the body the trait gives, also for what is automatic when it is not one of the basic functions
    if has_body(f, g) { ints_push(out, xt) ; return g }
    return min2(r, 0)
}

fn from_find(mut f: Front, e1: int, e2: int, mut out: Ints) -> int {
    out.n = 0
    let td = f.lang.d[LANG_FROM()]
    if td == 0 { return 0 }
    let r = impl_get(f, ty_make(f.ty, K_TRAIT(), td, tl_one(f.ty, e1)), e2)
    if r <= 0 { return 0 }
    ints_push(out, f.ix.se.got)
    return member_find(f, r, word(f, WR_FROM()))
}

// ---- search of methods --------------------------------------------------------------------------------------------------------------
// One more answer: function g, the arguments of what is around it, conversions of the receiver
fn mf_add(mut f: Front, mut out: Ints, g: int, args: int, cv: int) {
    sig(f, g)
    let mine = info(f, g, I_GENS())
    ints_push(out, g)
    if mine == 0 { ints_push(out, args) } else {
        let base = f.ix.stk.n
        for i in irange(0, tl_len(f.ty, args)) { ints_push(f.ix.stk, tl_at(f.ty, args, i)) }
        for j in irange(0, tl_len(f.ty, mine)) { ints_push(f.ix.stk, ty_var(f.ty, VC_ANY(), f.ix.at)) }
        ints_push(out, stk_list(f, base))
    }
    ints_push(out, cv)
}

// What the value turns into where a view is wanted: String to str, List and array to a run; 0 = nothing
fn frozen(mut f: Front, t: int) -> int {
    let k = f.ty.kind.d[t]
    if k == K_NOM() {
        if f.ty.a.d[t] == f.lang.d[LANG_STRING()] { return TY_STR() }
        if f.ty.a.d[t] == f.lang.d[LANG_LIST()] && f.ty.b.d[t] != 0 { return ty_run(f.ty, tl_at(f.ty, f.ty.b.d[t], 0)) }
        return 0
    }
    if k == K_ARR() || k == K_MRUN() { return ty_run(f.ty, f.ty.a.d[t]) }
    return 0
}

fn method_find(mut f: Front, ty: int, name: int, mut out: Ints) -> int {
    out.n = 0
    let t = ty_full(f.ty, ty)
    if f.ty.kind.d[t] != K_VAR() { return method_known(f, t, name, out) }
    // A constant whose method is called is an int or, when an int does not have it, an f64
    let class = f.ty.vclass.d[f.ty.a.d[t]]
    if class == VC_ANY() { return 0 }
    if class == VC_INT() {
        let n = method_known(f, TY_INT(), name, out)
        if n > 0 { unify(f, t, TY_INT()) ; return n }
    }
    let m = method_known(f, TY_F64(), name, out)
    if m > 0 { unify(f, t, TY_F64()) }
    return m
}

fn method_known(mut f: Front, ty: int, name: int, mut out: Ints) -> int {
    mut t = ty
    if f.ty.kind.d[t] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[t]) }
    let view = frozen(f, t)
    mut place = 0
    if view != 0 && view != TY_STR() && f.ty.kind.d[t] != K_MRUN() { place = ty_make(f.ty, K_MRUN(), f.ty.a.d[view], 0) }
    // Functions of the type itself, then of the run or text it can turn into, then of traits
    mut n = method_own(f, t, name, out, 0)
    if n == 0 && view != 0 { n = method_own(f, view, name, out, CV_FREEZE()) }
    if n == 0 && place != 0 { n = method_own(f, place, name, out, CV_FREEZE()) }
    let first = f.ty.vto.n
    if n == 0 { n = method_trait(f, t, name, out, 0) }
    if view != 0 {
        // A list is a sequence itself, but a chain that begins at its run holds two numbers instead of a container
        let seq = f.lang.d[LANG_SEQ()]
        mut again = n == 0
        if n == 1 && seq != 0 { again = f.de.own.d[out.d[0]] == seq }
        if again {
            // Nobody asks what the unknowns of the first answer are
            for v in irange(first, f.ty.vto.n) { f.ty.vat.d[v] = 0 }
            out.n = 0
            n = method_trait(f, view, name, out, CV_FREEZE())
        }
    }
    if n == 0 { n = method_iter(f, t, view, name, out) }
    return n
}

// Containers and sequences have an iter() whose result has the methods of Iter
fn method_iter(mut f: Front, t: int, view: int, name: int, mut out: Ints) -> int {
    let w = word(f, WR_ITER())
    if name == w || f.lang.d[LANG_ITER()] == 0 { return 0 }
    let by = f.ix.se.alias
    f.ix.se.alias = 0
    mut cv = 0
    mut n = method_own(f, t, w, out, 0)
    if n == 0 { n = method_trait(f, t, w, out, 0) }
    if n == 0 && view != 0 {
        cv = CV_FREEZE()
        n = method_own(f, view, w, out, cv)
        if n == 0 { n = method_trait(f, view, w, out, cv) }
    }
    f.ix.se.alias = by
    if n != 1 { out.n = 0 ; return 0 }
    let g = out.d[0]
    let args = out.d[1]
    out.n = 0
    if f.de.kind.d[g] != D_FN() || info(f, g, I_NPAR()) != 1 { return 0 }
    let it = ty_full(f.ty, ty_subst(f.ty, info(f, g, I_RESULT()), fn_pars(f, g), args))
    if cv == 0 { cv = CV_ITER() } else { cv += CV_ITER() << 8 }
    return method_trait(f, it, name, out, cv)
}

// The package from which functions are looked at
fn env_pkg(f: Front) -> int {
    if f.ix.env > 0 { return pkg_of(f, f.ix.env) }
    return 0
}

// Functions written in impls without a trait, or in the braces of the type
fn method_own(mut f: Front, t: int, name: int, mut out: Ints, cv: int) -> int {
    mut key1 = KT_METHOD(head_of(f, t))
    mut key2 = KT_METHOD(HEAD_ANY())
    if f.ix.se.alias == 1 { key1 = KT_ALIAS(head_of(f, t)) ; key2 = KT_ALIAS(HEAD_ANY()) }
    let e1 = tab_first(f.ix.tab, key1, name)
    mut e2 = 0 - 1
    if key1 != key2 { e2 = tab_first(f.ix.tab, key2, name) }
    if e1 < 0 && e2 < 0 { return 0 }
    let base = f.ix.stk.n
    let from = env_pkg(f)
    mut lib = true
    mut hidden = false
    for side in irange(0, 2) {
        mut e = e1
        // An impl for the type itself hides one for all types
        if side == 1 { e = e2 ; hidden = f.ix.stk.n > base }
        while e >= 0 {
            let g = f.ix.tab.val.d[e]
            let q = pkg_of(f, g)
            if (q == from || is_pub(f, g)) && !(q == 1 && !lib) && !(hidden && (q == 1) == lib) {
                let mark = trail_open(f)
                let fits = owner_fits(f, g, t) >= 0
                trail_close(f, mark, false)
                if fits {
                    // What the program adds to a type goes before what the library has
                    if q != 1 && lib { lib = false ; f.ix.stk.n = base }
                    ints_push(f.ix.stk, g)
                }
            }
            e = f.ix.tab.next.d[e]
        }
    }
    let count = f.ix.stk.n - base
    for i in irange(0, count) {
        let h = f.ix.stk.d[base + i]
        // Unknowns in the receiver get their values only when there is one answer
        let mark2 = trail_open(f)
        let args = owner_fits(f, h, t)
        trail_close(f, mark2, count == 1)
        mf_add(f, out, h, args, cv)
    }
    f.ix.stk.n = base
    return count
}

// Type arguments of the impl or the structure around g when its Self is t; -1 = it does not fit
fn owner_fits(mut f: Front, g: int, t: int) -> int {
    let own = f.de.own.d[g]
    if f.de.state.d[own] == 0 { sig(f, own) }
    if f.de.kind.d[own] != D_IMPL() { return f.ty.b.d[t] }
    let pars = info(f, own, I_GENS())
    let args = args_unknown(f, pars, 0)
    if !same_all(f, ty_subst(f.ty, info(f, own, I_SELF()), pars, args), t) { return 0 - 1 }
    if !bounds_hold(f, own, pars, args) { return 0 - 1 }
    return tl_full(f.ty, args)
}

// Functions of the traits the type has
fn method_trait(mut f: Front, t: int, name: int, mut out: Ints, cv: int) -> int {
    mut e = tab_first(f.ix.tab, KT_TRAITFN(), name)
    if f.ix.se.alias == 1 { e = tab_first(f.ix.tab, KT_TRAITALIAS(), name) }
    if e < 0 { return 0 }
    let base = f.ix.stk.n
    let from = env_pkg(f)
    while e >= 0 {
        let g = f.ix.tab.val.d[e]
        mut r = 0
        // Traits without `pub` belong to their package alone
        if from == pkg_of(f, g) || is_pub(f, f.de.own.d[g]) {
            let mark = trail_open(f)
            r = trait_of(f, f.de.own.d[g], t)
            trail_close(f, mark, false)
        }
        let believed = r == IMPL_BOUND() && f.ty.kind.d[t] == K_PAR() && !par_has(f, t, f.de.own.d[g])
        if r != 0 && r != IMPL_LATER() {
            ints_push(f.ix.stk, g)
            ints_push(f.ix.stk, b2i(believed))
        }
        e = f.ix.tab.next.d[e]
    }
    traits_thin(f, base)
    let count = f.ix.stk.n - base
    for i in irange(0, count) {
        let h = f.ix.stk.d[base + i]
        let td = f.de.own.d[h]
        let mark2 = trail_open(f)
        trait_of(f, td, t)
        let full = f.ix.se.full
        trail_close(f, mark2, count == 1)
        let top = f.ix.stk.n
        ints_push(f.ix.stk, t)
        for j in irange(0, tl_len(f.ty, f.ty.b.d[full])) { ints_push(f.ix.stk, tl_at(f.ty, f.ty.b.d[full], j)) }
        mf_add(f, out, h, stk_list(f, top), cv)
    }
    f.ix.stk.n = base
    return count
}

// Pairs (function, believed) on the stack become the functions that stay: those whose trait is not a parent of the trait of another one, because
// the child says it more exactly; and what is written in a bound goes before what is only believed
fn traits_thin(mut f: Front, base: int) {
    let to = f.ix.stk.n
    mut sure = false
    mut i = base
    while i < to { if f.ix.stk.d[i + 1] == 0 { sure = true } ; i += 2 }
    i = base
    while i < to {
        if f.ix.stk.d[i + 1] == 1 && sure { f.ix.stk.d[i + 1] = 2 } else {
            mut better = false
            mut j = base
            while j < to {
                if j != i { if is_parent(f, f.de.own.d[f.ix.stk.d[i]], f.de.own.d[f.ix.stk.d[j]]) { better = true } }
                j += 2
            }
            if better { f.ix.stk.d[i + 1] = 2 }
        }
        i += 2
    }
    mut keep = base
    i = base
    while i < to {
        if f.ix.stk.d[i + 1] != 2 { f.ix.stk.d[keep] = f.ix.stk.d[i] ; keep += 1 }
        i += 2
    }
    f.ix.stk.n = keep
}

// Is trait a a parent of trait b, over any number of steps?
fn is_parent(mut f: Front, a: int, b: int) -> bool {
    if a == b { return false }
    let from = f.ix.stk.n
    if f.de.state.d[b] == 0 { sig(f, b) }
    ints_push(f.ix.stk, ty_make(f.ty, K_TRAIT(), b, info(f, b, I_GENS())))
    parents_all(f, from, info(f, b, I_SELF()))
    mut yes = false
    for i in irange(from, f.ix.stk.n) { if f.ty.a.d[f.ix.stk.d[i]] == a { yes = true } }
    f.ix.stk.n = from
    return yes
}

fn assoc_find(mut f: Front, ty: int, name: int, mut out: Ints) -> int {
    out.n = 0
    let t = ty_full(f.ty, ty)
    if f.ty.kind.d[t] == K_TRAIT() {
        // Trait.name(x): the type follows from the arguments
        let td = f.ty.a.d[t]
        let g = member_find(f, td, name)
        if g == 0 { return 0 }
        let base = f.ix.stk.n
        ints_push(f.ix.stk, ty_var(f.ty, VC_ANY(), f.ix.at))
        let own = f.ty.b.d[t]
        for i in irange(0, tl_len(f.ty, own)) {
            // Its own parameters: no arguments were written
            if own == info(f, td, I_GENS()) { ints_push(f.ix.stk, ty_var(f.ty, VC_ANY(), f.ix.at)) } else { ints_push(f.ix.stk, tl_at(f.ty, own, i)) }
        }
        mf_add(f, out, g, stk_list(f, base), 0)
        return 1
    }
    mut n = method_own(f, t, name, out, 0)
    if n == 0 { n = method_trait(f, t, name, out, 0) }
    // List.len(xs), String.trim(s): functions of the view
    let view = frozen(f, t)
    if n == 0 && view != 0 { n = method_own(f, view, name, out, CV_FREEZE()) }
    return n
}

fn alias_find(mut f: Front, ty: int, name: int) -> int {
    mut out = ints_new(6)
    if aliases_find(f, ty, name, out) == 0 { return 0 }
    return f.de.name.d[out.d[0]]
}

// The functions of the type that list `name` in @alias, in the order in which they are declared: write stands at write_text and at write_bytes.
// The one is meant that takes the arguments of the call
fn aliases_find(mut f: Front, ty: int, name: int, mut out: Ints) -> int {
    out.n = 0
    mut found = ints_new(6)
    f.ix.se.alias = 1
    let mark = trail_open(f)
    let n = method_find(f, ty, name, found)
    trail_close(f, mark, false)
    f.ix.se.alias = 0
    for i in irange(0, n) { ints_push(out, found.d[i * 3]) }
    return n
}

// The same for the functions of a module, `node` as in ref_make(RK_MODULE(), node)
fn aliases_module(mut f: Front, node: int, name: int, mut out: Ints) -> int {
    out.n = 0
    let m = f.ix.nmod.d[node]
    if m < 0 { return 0 }
    mut e = tab_first(f.ix.tab, KT_FNALIAS(m), name)
    while e >= 0 { ints_push(out, f.ix.tab.val.d[e]) ; e = f.ix.tab.next.d[e] }
    return out.n
}
