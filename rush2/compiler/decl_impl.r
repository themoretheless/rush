// Impls compared with their traits, bounds of written types, two impls for the same thing: what sig_all looks at besides the signatures.

fn sig_all(mut f: Front, pkg: int) {
    f.ix.env = 0
    let to = f.de.kind.n
    for d in irange(1, to) { if pkg_of(f, d) == pkg { f.ix.at = decl_at(f, d) ; sig(f, d) } }
    for i in irange(0, f.ix.impls.n) {
        let m = f.ix.impls.d[i]
        if pkg_of(f, m) == pkg && !has_flag(f, m, DF_BAD()) && info(f, m, I_TRAIT()) != 0 {
            f.ix.at = decl_at(f, m)
            impl_check(f, m)
            impl_place(f, m, pkg)
            impl_twice(f, m)
        }
    }
    types_check(f)
}

// An impl stands in the package of the trait or of the type; the program may write any
fn impl_place(mut f: Front, d: int, pkg: int) {
    if pkg == 0 { return }
    let td = f.ty.a.d[info(f, d, I_TRAIT())]
    if pkg_of(f, td) == pkg { return }
    let t = info(f, d, I_SELF())
    if f.ty.kind.d[t] == K_NOM() { if pkg_of(f, f.ty.a.d[t]) == pkg { return } }
    let x = err(f, 214, decl_at(f, d), f.ast.to.d[f.de.node.d[d]])
    say(f, "an impl stands in the package of the trait or in the package of the type; only the program itself may write others")
    why(f, x, decl_at(f, td))
    say(f, "the trait is defined here")
}

// Bounds of the parameters of types that were written with arguments
fn types_check(mut f: Front) {
    mut i = 0
    while i < f.ix.later.n {
        let n = f.ix.later.d[i]
        let t = f.ix.later.d[i + 1]
        i += 2
        let d = f.ty.a.d[t]
        let pars = info(f, d, I_GENS())
        let args = f.ty.b.d[t]
        if (f.ty.flags.d[t] & 5) == 0 && sig(f, d) {
            f.ix.at = f.ast.at.d[n]
            for j in irange(0, tl_len(f.ty, pars)) {
                let bounds = f.pa.bounds.d[f.ty.a.d[tl_at(f.ty, pars, j)]]
                for k in irange(0, tl_len(f.ty, bounds)) {
                    let want = ty_subst(f.ty, tl_at(f.ty, bounds, k), pars, args)
                    if !bound_ok(f, tl_at(f.ty, args, j), want) { bound_missing(f, f.ast.at.d[n], f.ast.to.d[n], tl_at(f.ty, args, j), want, d) }
                }
            }
        }
    }
    f.ix.later.n = 0
}

// Type t lacks the trait that declaration d demands of it
fn bound_missing(mut f: Front, at: int, to: int, t: int, trait_ty: int, d: int) {
    let x = err(f, 311, at, to)
    tell_ty(f, t)
    say_cannot(f, trait_ty)
    why(f, x, decl_at(f, d))
    tell_name(f, f.de.name.d[d])
    say(f, " demands it: ")
    say_decl(f, d)
}

// ---- one impl against its trait ------------------------------------------------------------------------------------------
fn impl_check(mut f: Front, d: int) {
    let t = info(f, d, I_TRAIT())
    let td = f.ty.a.d[t]
    let wanted = info(f, td, I_MEMBERS())
    mut missing = 0
    for i in irange(0, pool_len(f, wanted)) {
        let tf = pool_at(f, wanted, i)
        let g = member_find(f, d, f.de.name.d[tf])
        if g == 0 {
            if !has_body(f, tf) { missing += 1 }
        } else {
            if f.de.kind.d[tf] == D_FN() && f.de.kind.d[g] == D_FN() { same_signature(f, d, tf, g) }
        }
    }
    if missing > 0 { impl_lacks(f, d, td, missing) }
    let have = info(f, d, I_MEMBERS())
    for j in irange(0, pool_len(f, have)) {
        let h = pool_at(f, have, j)
        if member_find(f, td, f.de.name.d[h]) == 0 && f.de.kind.d[h] != D_ATYPE() { not_in_trait(f, d, td, h) }
    }
}

// Generic parameters of the function tf of a trait and what they are in impl d, whose function is g (0 = none): lists left in out
fn trait_view(mut f: Front, d: int, tf: int, g: int, mut out: Ints) {
    let t = info(f, d, I_TRAIT())
    let td = f.ty.a.d[t]
    let base = f.ix.stk.n
    ints_push(f.ix.stk, info(f, d, I_SELF()))
    for i in irange(0, tl_len(f.ty, f.ty.b.d[t])) { ints_push(f.ix.stk, tl_at(f.ty, f.ty.b.d[t], i)) }
    let own = info(f, tf, I_GENS())
    mut mine = own
    if g != 0 { if tl_len(f.ty, info(f, g, I_GENS())) == tl_len(f.ty, own) { mine = info(f, g, I_GENS()) } }
    for j in irange(0, tl_len(f.ty, own)) { ints_push(f.ix.stk, tl_at(f.ty, mine, j)) }
    out.n = 0
    ints_push(out, fn_pars(f, tf))
    ints_push(out, stk_list(f, base))
    gens(f, td)
}

fn same_signature(mut f: Front, d: int, tf: int, g: int) {
    if !sig(f, tf) || !sig(f, g) { return }
    mut v = ints_new(2)
    trait_view(f, d, tf, g, v)
    let pars = v.d[0]
    let args = v.d[1]
    let count = info(f, tf, I_NPAR())
    mut same = info(f, g, I_NPAR()) == count && tl_len(f.ty, info(f, g, I_GENS())) == tl_len(f.ty, info(f, tf, I_GENS()))
    mut i = 0
    while same && i < count {
        same = ty_subst(f.ty, tl_at(f.ty, info(f, tf, I_PARAMS()), i), pars, args) == tl_at(f.ty, info(f, g, I_PARAMS()), i) && param_mut(f, tf, i) == param_mut(f, g, i)
        i += 1
    }
    if same { same = ty_subst(f.ty, info(f, tf, I_RESULT()), pars, args) == info(f, g, I_RESULT()) }
    if same { info_set(f, g, I_TRAITFN(), tf) ; return }
    let n = f.de.node.d[g]
    let x = err(f, 215, decl_at(f, g), decl_to(f, g))
    say(f, "the trait wants another signature: ")
    say_fn_as(f, tf, pars, args)
    why(f, x, decl_at(f, tf))
    say(f, "it is declared here")
    fix(f, x, f.ast.at.d[n], dec(f.ast, n, R_HEAD_TO()), 0)
    say_fn_as(f, tf, pars, args)
}

// The signature of function d with its parameters replaced
fn say_fn_as(mut f: Front, d: int, pars: int, args: int) {
    say(f, "fn ")
    say_name(f, f.de.name.d[d])
    put(f.dg.text, 40)
    let list = info(f, d, I_PARAMS())
    for i in irange(0, info(f, d, I_NPAR())) {
        if i > 0 { say(f, ", ") }
        let p = param_node(f, d, i)
        if f.ast.d.d[p] == 1 { say(f, "mut ") }
        say_name(f, f.ast.a.d[p])
        if !is_self(f, p) { say(f, ": ") ; say_ty(f, ty_subst(f.ty, tl_at(f.ty, list, i), pars, args)) }
    }
    put(f.dg.text, 41)
    let r = ty_subst(f.ty, info(f, d, I_RESULT()), pars, args)
    if r != TY_UNIT() { say(f, " -> ") ; say_ty(f, r) }
}

fn impl_lacks(mut f: Front, d: int, td: int, missing: int) {
    let n = f.de.node.d[d]
    let x = err(f, 313, decl_at(f, d), dec(f.ast, n, R_HEAD_TO()))
    if missing == 1 { say(f, "a part of ") } else { say(f, "parts of ") }
    tell_name(f, f.de.name.d[td])
    if missing == 1 { say(f, " is missing") } else { say(f, " are missing") }
    let wanted = info(f, td, I_MEMBERS())
    for i in irange(0, pool_len(f, wanted)) {
        let tf = pool_at(f, wanted, i)
        if member_find(f, d, f.de.name.d[tf]) == 0 && !has_body(f, tf) {
            why(f, x, decl_at(f, tf))
            say(f, "this one")
        }
    }
    let end = f.ast.to.d[n] - 1
    let y = fix(f, x, end, end, 0)
    mut v = ints_new(2)
    for j in irange(0, pool_len(f, wanted)) {
        let tg = pool_at(f, wanted, j)
        if member_find(f, d, f.de.name.d[tg]) == 0 && !has_body(f, tg) {
            sig(f, tg)
            trait_view(f, d, tg, 0, v)
            say(f, "    ")
            if f.de.kind.d[tg] == D_FN() {
                say_fn_as(f, tg, v.d[0], v.d[1])
                say(f, " { todo() }")
            }
            if f.de.kind.d[tg] == D_ATYPE() {
                say(f, "type ")
                say_name(f, f.de.name.d[tg])
                say(f, " = ()")
            }
            if f.de.kind.d[tg] == D_CONST() {
                say(f, "const ")
                say_name(f, f.de.name.d[tg])
                say(f, ": ")
                say_ty(f, ty_subst(f.ty, info(f, tg, I_RESULT()), v.d[0], v.d[1]))
                say(f, " = ")
            }
            put(f.dg.text, 10)
        }
    }
    fix_title(f, y)
    say(f, "add what is missing")
}

fn not_in_trait(mut f: Front, d: int, td: int, g: int) {
    f.ix.nears += 1
    let list = info(f, td, I_MEMBERS())
    for i in irange(0, pool_len(f, list)) { near_try(f, f.de.name.d[g], f.de.name.d[pool_at(f, list, i)], pool_at(f, list, i), 0) }
    let x = err(f, 214, decl_at(f, g), decl_to(f, g))
    tell_name(f, f.de.name.d[td])
    say(f, " has no ")
    tell_name(f, f.de.name.d[g])
    say(f, "; functions of the type itself stand in an impl without a trait")
    near_say(f, x, decl_at(f, g), decl_to(f, g))
}

// ---- two impls -------------------------------------------------------------------------------------------------------------
// Impl d against the earlier ones of the same trait and rank (for one type, for all types). The first 60 are compared by
// their patterns, all by their complete headers
fn impl_twice(mut f: Front, d: int) {
    let t = info(f, d, I_TRAIT())
    let s = info(f, d, I_SELF())
    if info(f, d, I_GENS()) == 0 {
        let e = tab_first(f.ix.tab, KT_HEADER(t), s)
        if e >= 0 { if f.ix.tab.val.d[e] != d { say_twice(f, f.ix.tab.val.d[e], d) } ; return }
        tab_add(f.ix.tab, KT_HEADER(t), s, d)
    }
    mut x = tab_first(f.ix.tab, KT_IMPL(f.ty.a.d[t]), head_of(f, s))
    mut k = 0
    while x >= 0 && k < 60 {
        let o = f.ix.tab.val.d[x]
        if o == d { return }
        if (info(f, d, I_GENS()) != 0 || info(f, o, I_GENS()) != 0) && sig(f, o) && info(f, o, I_TRAIT()) != 0 {
            if impl_covers(f, o, d) || impl_covers(f, d, o) { say_twice(f, o, d) ; return }
        }
        x = f.ix.tab.next.d[x]
        k += 1
    }
}

// Does impl o fit every type that impl d fits? Two impls that only meet at some types are reported where such a type is used
fn impl_covers(mut f: Front, o: int, d: int) -> bool {
    let mark = trail_open(f)
    let args = args_unknown(f, info(f, o, I_GENS()), 0)
    mut ok = same_all(f, ty_subst(f.ty, info(f, o, I_SELF()), info(f, o, I_GENS()), args), info(f, d, I_SELF()))
    if ok { ok = same_all(f, ty_subst(f.ty, info(f, o, I_TRAIT()), info(f, o, I_GENS()), args), info(f, d, I_TRAIT())) }
    if ok { ok = bounds_hold(f, o, info(f, o, I_GENS()), args) }
    trail_close(f, mark, false)
    return ok
}

fn say_twice(mut f: Front, a: int, b: int) {
    let x = err(f, 216, decl_at(f, b), dec(f.ast, f.de.node.d[b], R_HEAD_TO()))
    say(f, "a type gets the trait ")
    tell_name(f, f.de.name.d[f.ty.a.d[info(f, b, I_TRAIT())]])
    say(f, " twice: both impls fit it")
    why(f, x, decl_at(f, a))
    say_decl(f, a)
}
