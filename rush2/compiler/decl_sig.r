// Signatures and written types. Everything here happens on demand and once per declaration.
//
// A signature is read in steps, so that declarations may refer to each other in circles:
//   gens(f, d)        generic parameters exist, without their bounds; the type of Self of a structure, an enum, a trait
//   impl_self(f, d)   the type an impl is for
//   sig(f, d)         bounds, parameters, results, fields, variants, trait of an impl
// A type only needs the first step of the declaration it names. What remains a circle is a mistake: an alias of itself,
// a trait that is its own parent, a constant whose length depends on itself.

// The list of the types on the stack from `base` on, which are taken off
fn stk_list(mut f: Front, base: int) -> int { return tl_of(f.ty, f.ix.stk, base) }

fn is_lower(f: Front, name: int) -> bool {
    if f.nm.size.d[name] == 0 { return false }
    let c = f.nm.text.d[f.nm.start.d[name]]
    return c >= 97 && c <= 122
}

// ---- generic parameters --------------------------------------------------------------------------------------------
// Kinds of parameters (b of a K_PAR): a type, an integer, the type of a field in `for f in fields(T)`
fn PK_TYPE() -> int { return 0 }
fn PK_NUM() -> int { return 1 }
fn PK_FIELD() -> int { return 2 }

fn par_new(mut f: Front, name: int, own: int, num: int) -> int {
    let p = ints_push(f.pa.name, name)
    ints_push(f.pa.own, own)
    ints_push(f.pa.bounds, 0)
    ints_push(f.pa.num, num)
    ints_push(f.pa.uses, 0)
    ints_push(f.pa.like, 0 - 1)
    return ty_make(f.ty, K_PAR(), p, num)
}

fn gens(mut f: Front, d: int) {
    // 0 is no declaration; the lowering may ask for its signature
    if d == 0 || has_flag(f, d, DF_GENS()) { return }
    flag_set(f, d, DF_GENS())
    let k = f.de.kind.d[d]
    if k == D_ATYPE() { return }
    if k == D_TRAIT() { info_set(f, d, I_SELF(), par_new(f, word(f, WR_SELF()), d, 0)) }
    let list = dec(f.ast, f.de.node.d[d], R_GENS())
    let base = f.ix.stk.n
    for i in irange(0, list_len(f.ast, list)) {
        let g = list_at(f.ast, list, i)
        let name = f.ast.a.d[g]
        for j in irange(base, f.ix.stk.n) {
            if f.pa.name.d[f.ty.a.d[f.ix.stk.d[j]]] == name {
                err(f, 204, f.ast.at.d[g], f.ast.to.d[g])
                say(f, "two generic parameters have the name ")
                tell_name(f, name)
            }
        }
        ints_push(f.ix.stk, par_new(f, name, d, b2i(is_lower(f, name))))
    }
    info_set(f, d, I_GENS(), stk_list(f, base))
    if k == D_STRUCT() || k == D_ENUM() { info_set(f, d, I_SELF(), ty_make(f.ty, K_NOM(), d, info(f, d, I_GENS()))) }
}

fn is_par(f: Front, ty: int) -> bool { return f.ty.kind.d[ty] == K_PAR() }

// What a parameter with a small letter stands for follows from its places (f.pa.uses). A number: a constant of the machine code or a size that is
// known at run time; or all dimensions of a tensor
fn PU_CONST() -> int { return 1 }     // stands in [T; n] or simd<T, n>
fn PU_DIM() -> int { return 2 }       // stands among the dimensions of a tensor
fn PU_SHAPE() -> int { return 4 }     // stands in the place of all of them, or in Shape<s>

// The places of parameter p among those of others it was given to
fn par_uses(mut f: Front, p: int) -> int {
    mut num = f.ty.a.d[p]
    for i in irange(0, 100) {
        let own = f.pa.own.d[num]
        if f.de.state.d[own] == 0 { sig(f, own) }
        // A trait declares the roles of its shape parameters in its methods.
        // Library signatures are lazy, so an impl or dyn use can precede the
        // first call of any of those methods.
        if f.de.kind.d[own] == D_TRAIT() && f.pa.uses.d[num] == 0 && f.de.state.d[own] >= 2 {
            let members = info(f, own, I_MEMBERS())
            for j in irange(0, pool_len(f, members)) {
                let m = pool_at(f, members, j)
                if f.de.kind.d[m] == D_FN() && f.de.state.d[m] == 0 { sig(f, m) }
                if f.pa.uses.d[num] != 0 { break }
            }
        }
        if f.pa.uses.d[num] != 0 || f.pa.like.d[num] < 0 { return f.pa.uses.d[num] }
        num = f.pa.like.d[num]
    }
    return 0
}

fn is_shape(mut f: Front, p: int) -> bool { return (par_uses(f, p) & PU_SHAPE()) != 0 }

// Parameter p stands at node n, where a thing of kind `bit` belongs
fn par_place(mut f: Front, p: int, bit: int, n: int) -> bool {
    let num = f.ty.a.d[p]
    let all = bor(f.pa.uses.d[num], bit)
    if (all & PU_SHAPE()) != 0 && all != PU_SHAPE() {
        let e = err(f, 218, f.ast.at.d[n], f.ast.to.d[n])
        tell_name(f, f.pa.name.d[num])
        if bit == PU_SHAPE() { say(f, " stands for one number in another place, here for all dimensions of a tensor") } else { say(f, " stands for all dimensions of a tensor in another place, here for one number") }
        why(f, e, decl_at(f, f.pa.own.d[num]))
        say(f, "two parameters are needed, for example <s, n>")
        return false
    }
    f.pa.uses.d[num] = all
    return true
}

// The parameter with a small letter that node x names, 0 = none
fn small_par(mut f: Front, x: int, d: int) -> int {
    mut n = x
    if f.ast.k.d[n] == Y_NAME() && f.ast.b.d[n] == 0 { n = f.ast.a.d[n] }
    if f.ast.k.d[n] != N_NAME() { return 0 }
    let g = generic_find(f, d, f.ast.a.d[n])
    if g == 0 { return 0 }
    if f.ty.b.d[g] != PK_NUM() { return 0 }
    return g
}

// [_; s]
fn is_blank(f: Front, x: int) -> bool { return f.ast.k.d[x] == Y_ARR() && f.ast.k.d[f.ast.a.d[x]] == Y_ANY() }

// The only parameter of declaration d and of what is around it that stands for a shape, 0 = none or several
fn shape_known(mut f: Front, d: int) -> int {
    mut x = d
    mut hit = 0
    while x > 0 {
        gens(f, x)
        let list = info(f, x, I_GENS())
        for i in irange(0, tl_len(f.ty, list)) {
            let p = tl_at(f.ty, list, i)
            if f.ty.kind.d[p] == K_PAR() {
                if (f.pa.uses.d[f.ty.a.d[p]] & PU_SHAPE()) != 0 {
                    if hit != 0 { return 0 }
                    hit = p
                }
            }
        }
        x = f.de.own.d[x]
    }
    return hit
}

// A list of dimensions: [n, m], [_; s], s
fn shape_node(mut f: Front, x: int, d: int) -> int {
    let k = f.ast.k.d[x]
    if k == Y_DIMS() { return type_node(f, x, d) }
    if k == Y_ANY() && in_body(f, d) { return ty_var(f.ty, VC_ANY(), f.ast.at.d[x]) }
    if k == Y_ANY() {
        // As many dimensions as the shape that this function or its impl already has: the result of permute
        let same = shape_known(f, d)
        if same != 0 { let tb = ty_shaped(f.ty, K_BLANK(), same, 0) ; f.ast.ty.d[x] = tb ; return tb }
        let eb = err(f, 218, f.ast.at.d[x], f.ast.to.d[x])
        say(f, "nothing here says how many dimensions `_` stands for; a parameter does: `fn f<s>(x: Tensor<f32, s>) -> Tensor<f32, [_; s]>`")
        return TY_ERR()
    }
    let g = small_par(f, x, d)
    if g != 0 {
        if !par_place(f, g, PU_SHAPE(), x) { return TY_ERR() }
        f.ast.ty.d[x] = g
        return g
    }
    if is_blank(f, x) {
        let y = f.ast.b.d[x]
        let s = small_par(f, y, d)
        mut t = TY_ERR()
        if s != 0 && (f.pa.uses.d[f.ty.a.d[s]] & 3) == 0 {
            if par_place(f, s, PU_SHAPE(), y) { t = ty_shaped(f.ty, K_BLANK(), s, 0) }
        } else {
            t = length_node(f, y, d)
            if f.ty.kind.d[t] == K_NUM() && f.ty.a.d[t] <= 64 { t = dims_open(f.ty, f.ty.a.d[t]) } else { t = TY_ERR() }
        }
        f.ast.ty.d[x] = t
        if t != TY_ERR() { return t }
    }
    if k == N_ERROR() { return TY_ERR() }
    let e = err(f, 218, f.ast.at.d[x], f.ast.to.d[x])
    say(f, "a list of dimensions is wanted here: `[n, m]`, `[_, 3]` with `_` for a size that is known only at run time, or a parameter with a small letter for any number of dimensions")
    if (k == N_INT() || k == Y_NAME()) {
        fix(f, e, f.ast.at.d[x], f.ast.to.d[x], 0)
        say(f, "[")
        say_source(f, f.ast.at.d[x], f.ast.to.d[x])
        say(f, "]")
    }
    return TY_ERR()
}

// An argument for a parameter with a small letter
fn small_arg(mut f: Front, x: int, d: int, par: int) -> int {
    let g = small_par(f, x, d)
    if g == par { return g }
    let u = par_uses(f, par)
    if (u & PU_SHAPE()) != 0 { return shape_node(f, x, d) }
    // A tensor dimension in a named type has the same spelling as in
    // the expanded shape. Array lengths and lane counts stay static.
    if u == PU_DIM() && f.ast.k.d[x] == Y_ANY() {
        let owner = f.de.kind.d[f.pa.own.d[f.ty.a.d[par]]]
        if owner == D_ALIAS() || owner == D_STRUCT() { return ty_num(f.ty, 0 - 1) }
    }
    if f.ast.k.d[x] == Y_DIMS() || is_blank(f, x) {
        let e = err(f, 218, f.ast.at.d[x], f.ast.to.d[x])
        tell_name(f, f.pa.name.d[f.ty.a.d[par]])
        say(f, " stands for one number, here is a list of dimensions")
        why(f, e, decl_at(f, f.pa.own.d[f.ty.a.d[par]]))
        say(f, "it is declared here")
        return TY_ERR()
    }
    let t = length_node(f, x, d)
    if g == 0 || t != g { return t }
    if u != 0 { par_place(f, g, u, x) } else { f.pa.like.d[f.ty.a.d[g]] = f.ty.a.d[par] }
    return g
}

// Bounds after the colon of the parameters and in `where`
fn bounds_read(mut f: Front, d: int) {
    let n = f.de.node.d[d]
    let list = dec(f.ast, n, R_GENS())
    let pars = info(f, d, I_GENS())
    for i in irange(0, list_len(f.ast, list)) {
        let g = list_at(f.ast, list, i)
        if f.ast.b.d[g] != 0 {
            let p = tl_at(f.ty, pars, i)
            // The list first: reading it makes f.pa.bounds longer, perhaps at another place
            let bs = bounds_list(f, f.ast.b.d[g], d, p, 0)
            f.pa.bounds.d[f.ty.a.d[p]] = bs
        }
    }
    let conds = dec(f.ast, n, R_WHERE())
    if conds == 0 { return }
    mut pairs = ints_new(8)
    for j in irange(0, list_len(f.ast, conds)) {
        let c = list_at(f.ast, conds, j)
        let t = type_node(f, f.ast.c.d[c], d)
        if t != TY_ERR() {
            if is_par(f, t) && f.pa.own.d[f.ty.a.d[t]] == d {
                let num = f.ty.a.d[t]
                let all = bounds_list(f, f.ast.d.d[c], d, t, f.pa.bounds.d[num])
                f.pa.bounds.d[num] = all
            } else {
                let more = bounds_list(f, f.ast.d.d[c], d, t, 0)
                for k in irange(0, tl_len(f.ty, more)) {
                    ints_push(pairs, t)
                    ints_push(pairs, tl_at(f.ty, more, k))
                }
            }
        }
    }
    if pairs.n > 0 {
        info_set(f, d, I_BOUNDS(), ints_push(f.de.pool, pairs.n / 2))
        for q in irange(0, pairs.n) { ints_push(f.de.pool, pairs.d[q]) }
    }
}

// Types of kind K_TRAIT from a list of written bounds for the type `whose`, after those of the list `have`
fn bounds_list(mut f: Front, list: int, d: int, whose: int, have: int) -> int {
    let base = f.ix.stk.n
    for h in irange(0, tl_len(f.ty, have)) { ints_push(f.ix.stk, tl_at(f.ty, have, h)) }
    for i in irange(0, list_len(f.ast, list)) {
        let t = trait_node(f, list_at(f.ast, list, i), d, whose)
        if t != 0 { ints_push(f.ix.stk, t) }
    }
    return stk_list(f, base)
}

// A trait written as a bound of the type `whose`; 0 after an error
fn trait_node(mut f: Front, n: int, d: int, whose: int) -> int {
    let td = trait_named(f, n, d)
    if td == 0 { return 0 }
    let pars = info(f, td, I_GENS())
    let args = f.ast.b.d[n]
    let given = list_len(f.ast, args)
    let count = tl_len(f.ty, pars)
    if given > count { args_wrong(f, n, td, given, count) ; return 0 }
    // An operator without arguments stays inside the type: T: Add is Add<T, T>
    if given < count && !is_operator(f, td) { args_wrong(f, n, td, given, count) ; return 0 }
    let base = f.ix.stk.n
    for i in irange(0, count) {
        if i < given { ints_push(f.ix.stk, arg_node(f, list_at(f.ast, args, i), d, tl_at(f.ty, pars, i))) } else { ints_push(f.ix.stk, whose) }
    }
    let t = ty_make(f.ty, K_TRAIT(), td, stk_list(f, base))
    f.ast.ty.d[n] = t
    return t
}

fn is_operator(f: Front, td: int) -> bool {
    let l = lang_no(f, td)
    return l >= LANG_ADD() && l <= LANG_NEG()
}

// The declaration of the trait a node names; its generic parameters are entered. 0 after an error
fn trait_named(mut f: Front, n: int, d: int) -> int {
    if n == 0 { return 0 }
    if f.ast.k.d[n] != Y_NAME() {
        if f.ast.k.d[n] == N_ERROR() { return 0 }
        err(f, 210, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "a trait is wanted here")
        return 0
    }
    let path = f.ast.a.d[n]
    let m = f.de.mod.d[d]
    let td = thing_path(f, path, m)
    if td > 0 && f.de.kind.d[td] == D_TRAIT() {
        gens(f, td)
        return td
    }
    if td == 0 - 1 || f.ast.k.d[path] == N_ERROR() { return 0 }
    if td == 0 {
        let other = foreign_type(f, path, m)
        if other > 0 && f.de.kind.d[other] == D_TRAIT() {
            gens(f, other)
            return other
        }
        if other == 0 { name_unknown(f, m, last_name(f, path), f.ast.at.d[path], f.ast.to.d[path], NW_TRAIT()) }
        return 0
    }
    let x = err(f, 210, f.ast.at.d[n], f.ast.to.d[n])
    say_source(f, f.ast.at.d[path], f.ast.to.d[path])
    say(f, " is not a trait")
    if td > 0 { why(f, x, decl_at(f, td)) ; say(f, "it is defined here") }
    return 0
}

fn args_wrong(mut f: Front, n: int, td: int, given: int, count: int) {
    let x = err(f, 211, f.ast.at.d[n], f.ast.to.d[n])
    tell_name(f, f.de.name.d[td])
    if count == 0 { say(f, " has no parameters") } else {
        say(f, " needs ")
        say_int(f, count)
        if count == 1 { say(f, " argument") } else { say(f, " arguments") }
        if given > 0 { say(f, ", here are ") ; say_int(f, given) }
    }
    why(f, x, decl_at(f, td))
    say(f, "declared here")
    fix(f, x, f.ast.at.d[n], f.ast.to.d[n], b2i(count == 0))
    say_source(f, f.ast.at.d[f.ast.a.d[n]], f.ast.to.d[f.ast.a.d[n]])
    if count > 0 {
        let pars = info(f, td, I_GENS())
        say(f, "<")
        for i in irange(0, count) {
            if i > 0 { say(f, ", ") }
            if i < given {
                let a = list_at(f.ast, f.ast.b.d[n], i)
                say_source(f, f.ast.at.d[a], f.ast.to.d[a])
            } else { say_name(f, f.pa.name.d[f.ty.a.d[tl_at(f.ty, pars, i)]]) }
        }
        say(f, ">")
    }
}

// ---- types ------------------------------------------------------------------------------------------------------------
fn type_node(mut f: Front, n: int, d: int) -> int {
    if n == 0 { return TY_ERR() }
    f.ix.nest += 1
    mut t = TY_ERR()
    if f.ix.nest > 900 { too_nested(f, f.ast.at.d[n], f.ast.to.d[n]) } else { t = type_one(f, n, d, f.ast.k.d[n]) }
    f.ix.nest -= 1
    f.ast.ty.d[n] = t
    return t
}

fn too_nested(mut f: Front, at: int, to: int) {
    err(f, 219, at, to)
    say(f, "this is nested deeper than 900 levels, or it belongs to a chain of more than 900 definitions")
}

// Depth of type arguments: List<Map<str, int>> has 2. Types of 33 and more are an error, so that types which grow with every call come to an end
fn DEEPEST_ARGS() -> int { return 32 }
fn args_depth(mut f: Front, ty: int) -> int {
    f.ty.stamp += 1
    return depth_in(f, ty)
}
fn depth_in(mut f: Front, ty: int) -> int {
    let x = ty_head(f.ty, ty)
    let k = f.ty.kind.d[x]
    if k == K_FIXED() || k == K_VAR() || k == K_PAR() || k == K_NUM() { return 0 }
    if ty_seen(f.ty, x) { return f.ty.done.d[x] }
    let a = f.ty.a.d[x]
    let b = f.ty.b.d[x]
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() { if b == 0 { return 0 } ; return ty_keep(f.ty, x, depth_list(f, b) + 1) }
    if k == K_TUPLE() || k == K_DIMS() { return ty_keep(f.ty, x, depth_list(f, a)) }
    if k == K_FN() || k == K_DFN() { return ty_keep(f.ty, x, max2(depth_list(f, a), depth_in(f, b))) }
    return ty_keep(f.ty, x, depth_in(f, a))
}
fn depth_list(mut f: Front, list: int) -> int {
    mut most = 0
    for i in irange(0, tl_len(f.ty, list)) { most = max2(most, depth_in(f, tl_at(f.ty, list, i))) }
    return most
}

// Are types inside of a body read (then `_` and missing arguments are found by the checker) or signatures?
fn in_body(f: Front, d: int) -> bool { return f.de.state.d[d] >= 3 }

fn type_one(mut f: Front, n: int, d: int, k: int) -> int {
    let a = f.ast.a.d[n]
    if k == Y_NAME() { return type_named(f, n, d) }
    if k == Y_GIVEN() { return a }
    if k == Y_RUN() { return ty_run(f.ty, type_node(f, a, d)) }
    if k == Y_OPT() { return lang_type(f, n, LANG_OPTION(), type_node(f, a, d), 0) }
    if k == Y_RES() { return type_result(f, n, d) }
    if k == Y_SELF() {
        let s = self_type(f, d)
        if s == 0 {
            err(f, 220, f.ast.at.d[n], f.ast.to.d[n])
            say(f, "`Self` means the type of an impl, a trait or a structure, and there is none around this place")
        }
        return s
    }
    if k == Y_ARR() {
        let elem = type_node(f, a, d)
        let size = length_node(f, f.ast.b.d[n], d)
        if size == TY_ERR() { return TY_ERR() }
        if is_par(f, size) { if !par_place(f, size, PU_CONST(), f.ast.b.d[n]) { return TY_ERR() } }
        return ty_make(f.ty, K_ARR(), elem, size)
    }
    if k == Y_TUPLE() {
        let count = list_len(f.ast, a)
        if count == 0 { return TY_UNIT() }
        if count == 1 { return type_node(f, list_at(f.ast, a, 0), d) }
        return ty_make(f.ty, K_TUPLE(), type_list(f, a, d), 0)
    }
    if k == Y_FN() { return type_function(f, n, d, f.ast.c.d[n]) }
    if k == Y_DYN() {
        if f.ast.k.d[a] == Y_FN() { return type_function(f, a, d, 1) }
        let t = trait_node(f, a, d, TY_ERR())
        if t == 0 { return TY_ERR() }
        return ty_make(f.ty, K_DYN(), t, 0)
    }
    if k == Y_MUT() {
        if f.ast.k.d[a] == Y_RUN() {
            let e = type_node(f, f.ast.a.d[a], d)
            f.ast.ty.d[a] = ty_run(f.ty, e)
            return ty_make(f.ty, K_MRUN(), e, 0)
        }
        let to = type_node(f, a, d)
        if to == TY_ERR() || f.ty.kind.d[to] == K_MUT() { return to }
        return ty_make(f.ty, K_MUT(), to, 0)
    }
    return type_other(f, n, d, k)
}

fn type_other(mut f: Front, n: int, d: int, k: int) -> int {
    if k == Y_ANY() {
        if in_body(f, d) { return ty_var(f.ty, VC_ANY(), f.ast.at.d[n]) }
        // Without a text it stands for a type that is missing; the parser has said so
        if f.ast.at.d[n] == f.ast.to.d[n] { return TY_ERR() }
        err(f, 218, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "a signature names the complete type; `_` is possible only inside functions")
        return TY_ERR()
    }
    if k == Y_DIMS() {
        let list = f.ast.a.d[n]
        let base = f.ix.stk.n
        for i in irange(0, list_len(f.ast, list)) {
            let x = list_at(f.ast, list, i)
            // -1 = known only at run time
            if f.ast.k.d[x] == Y_ANY() { ints_push(f.ix.stk, ty_num(f.ty, 0 - 1)) } else {
                let one = length_node(f, x, d)
                if is_par(f, one) { par_place(f, one, PU_DIM(), x) }
                ints_push(f.ix.stk, one)
            }
        }
        return ty_make(f.ty, K_DIMS(), stk_list(f, base), 0)
    }
    if k != N_ERROR() {
        err(f, 210, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "a type is wanted here")
    }
    return TY_ERR()
}

fn type_list(mut f: Front, list: int, d: int) -> int {
    let base = f.ix.stk.n
    for i in irange(0, list_len(f.ast, list)) { ints_push(f.ix.stk, type_node(f, list_at(f.ast, list, i), d)) }
    return stk_list(f, base)
}

fn type_function(mut f: Front, n: int, d: int, stored: int) -> int {
    let pars = type_list(f, f.ast.a.d[n], d)
    mut r = TY_UNIT()
    if f.ast.b.d[n] != 0 { r = type_node(f, f.ast.b.d[n], d) }
    mut k = K_FN()
    if stored == 1 { k = K_DFN() }
    let t = ty_make(f.ty, k, pars, r)
    f.ast.ty.d[n] = t
    return t
}

// The nominal type of an item of the library with one or two arguments (b = 0: one)
fn lang_type(mut f: Front, n: int, item: int, a: int, b: int) -> int {
    let d = f.lang.d[item]
    if d == 0 {
        if a != TY_ERR() {
            err(f, 216, f.ast.at.d[n], f.ast.to.d[n])
            say(f, "the library that defines this type is missing")
        }
        return TY_ERR()
    }
    if b == 0 { return ty_make(f.ty, K_NOM(), d, tl_one(f.ty, a)) }
    return ty_make(f.ty, K_NOM(), d, tl_two(f.ty, a, b))
}

fn type_result(mut f: Front, n: int, d: int) -> int {
    mut good = TY_UNIT()
    if f.ast.a.d[n] != 0 { good = type_node(f, f.ast.a.d[n], d) }
    mut bad = 0
    if f.ast.b.d[n] != 0 { bad = type_node(f, f.ast.b.d[n], d) } else {
        let e = f.lang.d[LANG_ERROR()]
        if e != 0 { bad = ty_make(f.ty, K_NOM(), e, 0) }
    }
    if f.lang.d[LANG_RESULT()] == 0 || (bad == 0 && f.ast.b.d[n] == 0) { return lang_type(f, n, LANG_RESULT(), good, 0) }
    return ty_make(f.ty, K_NOM(), f.lang.d[LANG_RESULT()], tl_two(f.ty, good, bad))
}

// The type of Self at declaration d; 0 = there is none
fn self_type(mut f: Front, d: int) -> int {
    mut x = d
    while x > 0 {
        let k = f.de.kind.d[x]
        if k == D_IMPL() { return impl_self(f, x) }
        if k == D_STRUCT() || k == D_ENUM() || k == D_TRAIT() {
            gens(f, x)
            return info(f, x, I_SELF())
        }
        x = f.de.own.d[x]
    }
    return 0
}

fn impl_self(mut f: Front, d: int) -> int {
    if !has_flag(f, d, DF_HEAD()) {
        flag_set(f, d, DF_HEAD())
        gens(f, d)
        info_set(f, d, I_SELF(), type_node(f, dec(f.ast, f.de.node.d[d], R_SELF()), d))
    }
    return info(f, d, I_SELF())
}

// ---- names of types -----------------------------------------------------------------------------------------------------
fn type_named(mut f: Front, n: int, d: int) -> int {
    let path = f.ast.a.d[n]
    let args = f.ast.b.d[n]
    if f.ast.k.d[path] == N_NAME() {
        let name = f.ast.a.d[path]
        let g = generic_find(f, d, name)
        if g != 0 {
            if f.ty.b.d[g] == 1 {
                err(f, 210, f.ast.at.d[n], f.ast.to.d[n])
                tell_name(f, name)
                say(f, " is a number, a type is wanted here")
                return TY_ERR()
            }
            if args != 0 { no_args(f, n) }
            return g
        }
        let e = tab_first(f.ix.tab, KT_BUILTIN(), name)
        if e >= 0 {
            let t = f.ix.tab.val.d[e]
            if t == TY_REGION() { raw_memory(f, n, d) }
            if args != 0 { no_args(f, n) }
            return t
        }
        if name == word(f, WR_PTR()) || name == word(f, WR_SIMD()) { return type_special(f, n, d, name) }
        if name == word(f, WR_SELF()) {
            let s = self_type(f, d)
            if s != 0 { return s }
        }
    }
    if f.ast.k.d[path] == N_ERROR() { return TY_ERR() }
    let of = item_result(f, n, d)
    if of != 0 { return of }
    let m = f.de.mod.d[d]
    mut td = thing_path(f, path, m)
    if td == 0 - 1 { return TY_ERR() }
    // Shape<s> is the type of the language, also where a structure without parameters has this name
    if td > 0 && args != 0 && f.ast.k.d[path] == N_NAME() {
        if f.ast.a.d[path] == word(f, WR_SHAPE()) { gens(f, td) ; if info(f, td, I_GENS()) == 0 { return type_shape(f, n, d) } }
    }
    if td == 0 {
        if f.ast.k.d[path] == N_NAME() {
            let v = type_lanes(f, f.ast.a.d[path])
            if v != 0 { return v }
            if f.ast.a.d[path] == word(f, WR_SHAPE()) { return type_shape(f, n, d) }
        }
        td = foreign_type(f, path, m)
        if td == FT_INNER() { return foreign_inner(f, n, d) }
        if td == FT_BAD() { type_list(f, args, d) ; return TY_ERR() }
        if td < 0 { return 0 - td }
        if td == 0 && f.ast.k.d[path] == N_NAME() {
            // Solid: another name for the type Sdf of a module of the library
            let other = tab_first(f.ix.tab, KT_TYPEALIAS(), f.ast.a.d[path])
            if other >= 0 { if f.ix.tab.next.d[other] < 0 { td = f.ix.tab.val.d[other] ; name_renamed(f, td, f.ast.at.d[path], f.ast.a.d[path]) } }
        }
        if td == 0 {
            name_unknown(f, m, last_name(f, path), f.ast.at.d[path], f.ast.to.d[path], NW_TYPE())
            type_list(f, args, d)
            return TY_ERR()
        }
    }
    if td < 0 { return not_a_type(f, n, d, 0) }
    return type_of_decl(f, n, d, td)
}

fn type_of_decl(mut f: Front, n: int, d: int, td: int) -> int {
    let k = f.de.kind.d[td]
    if k == D_STRUCT() || k == D_ENUM() {
        gens(f, td)
        let args = args_node(f, n, f.ast.b.d[n], d, td)
        if args < 0 { return TY_ERR() }
        let t = ty_make(f.ty, K_NOM(), td, args)
        if args == 0 { return t }
        if args_depth(f, t) > DEEPEST_ARGS() {
            err(f, 219, f.ast.at.d[n], f.ast.to.d[n])
            say(f, "type arguments are nested deeper than 32 levels")
            return TY_ERR()
        }
        ints_push(f.ix.later, n)
        ints_push(f.ix.later, t)
        return t
    }
    if k == D_ALIAS() {
        if !sig(f, td) { return TY_ERR() }
        let pars = info(f, td, I_GENS())
        let given = args_node(f, n, f.ast.b.d[n], d, td)
        if given < 0 { return TY_ERR() }
        return ty_subst(f.ty, info(f, td, I_RESULT()), pars, given)
    }
    return not_a_type(f, n, d, td)
}

fn no_args(mut f: Front, n: int) {
    let x = err(f, 211, f.ast.at.d[n], f.ast.to.d[n])
    say_source(f, f.ast.at.d[f.ast.a.d[n]], f.ast.to.d[f.ast.a.d[n]])
    say(f, " has no parameters")
    fix(f, x, f.ast.at.d[n], f.ast.to.d[n], 1)
    say_source(f, f.ast.at.d[f.ast.a.d[n]], f.ast.to.d[f.ast.a.d[n]])
}

fn not_a_type(mut f: Front, n: int, d: int, td: int) -> int {
    let path = f.ast.a.d[n]
    let x = err(f, 210, f.ast.at.d[n], f.ast.to.d[n])
    say_source(f, f.ast.at.d[path], f.ast.to.d[path])
    if td == 0 { say(f, " is a module; a type is wanted here") ; return TY_ERR() }
    let k = f.de.kind.d[td]
    if k == D_TRAIT() {
        say(f, " is a trait; a value of any type that has it is `dyn ")
        say_source(f, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "`")
        fix(f, x, f.ast.at.d[n], f.ast.to.d[n], 1)
        say(f, "dyn ")
        say_source(f, f.ast.at.d[n], f.ast.to.d[n])
        let t = trait_node(f, n, d, TY_ERR())
        if t != 0 { return ty_make(f.ty, K_DYN(), t, 0) }
        return TY_ERR()
    }
    if k == D_FN() { say(f, " is a function; a type is wanted here") } else { say(f, " is a value; a type is wanted here") }
    why(f, x, decl_at(f, td))
    say(f, "it is defined here")
    return TY_ERR()
}

// Raw memory is for native code
fn raw_memory(mut f: Front, n: int, d: int) {
    if !is_native(f, pkg_of(f, d)) { native_only(f, f.ast.at.d[n], f.ast.to.d[n], false) }
}

// Ptr<T> and simd<T, N>
fn type_special(mut f: Front, n: int, d: int, name: int) -> int {
    let args = f.ast.b.d[n]
    let count = list_len(f.ast, args)
    if name == word(f, WR_PTR()) {
        raw_memory(f, n, d)
        if count == 1 { return ty_make(f.ty, K_PTR(), type_node(f, list_at(f.ast, args, 0), d), 0) }
        err(f, 211, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "write Ptr<T>")
        return TY_ERR()
    }
    if count == 2 {
        let elem = type_node(f, list_at(f.ast, args, 0), d)
        let size = length_node(f, list_at(f.ast, args, 1), d)
        if elem == TY_ERR() || size == TY_ERR() { return TY_ERR() }
        if is_par(f, size) { par_place(f, size, PU_CONST(), list_at(f.ast, args, 1)) }
        if (elem >= TY_BOOL() && elem <= TY_F64() && elem != TY_CHAR()) || is_par(f, elem) { return ty_make(f.ty, K_SIMD(), elem, size) }
    }
    err(f, 211, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "write simd<T, N> with a type of numbers and the number of lanes, for example simd<f32, 4>")
    return TY_ERR()
}

// Shape<s>: one int for each dimension
fn type_shape(mut f: Front, n: int, d: int) -> int {
    let args = f.ast.b.d[n]
    if list_len(f.ast, args) != 1 {
        err(f, 211, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "write `Shape<s>` with a parameter for the dimensions of a tensor; it is the type of `t.shape`")
        return TY_ERR()
    }
    let s = shape_node(f, list_at(f.ast, args, 0), d)
    if s == TY_ERR() { return s }
    return ty_make(f.ty, K_ARR(), TY_INT(), ty_shaped(f.ty, K_RANK(), s, 0))
}

// f32x4, u8x16: the short names of vectors; 0 = the name is none
fn type_lanes(mut f: Front, name: int) -> int {
    let s = f.nm.start.d[name]
    let size = f.nm.size.d[name]
    mut x = 0
    for i in irange(1, size) { if f.nm.text.d[s + i] == 120 { x = i } }
    if x == 0 || x + 1 >= size || size > 8 { return 0 }
    mut lanes = 0
    for j in irange(x + 1, size) {
        let c = f.nm.text.d[s + j]
        if c < 48 || c > 57 { return 0 }
        lanes = lanes * 10 + c - 48
    }
    f.ix.tmp.n = 0
    put_slice(f.ix.tmp, f.nm.text.d, s, x)
    let elem = tab_get(f.ix.tab, KT_BUILTIN(), name_of(f.nm, f.ix.tmp.d, 0, x))
    if elem < TY_I8() || elem > TY_F64() || lanes < 2 { return 0 }
    return ty_make(f.ty, K_SIMD(), elem, ty_num(f.ty, lanes))
}

// A default is read in its declaration. Its references are substituted
// at each use, after the preceding arguments have been chosen.
fn generic_default(mut f: Front, d: int, pars: int, i: int) -> int {
    let g = list_at(f.ast, dec(f.ast, f.de.node.d[d], R_GENS()), i)
    let n = f.ast.c.d[g]
    if n == 0 { return TY_ERR() }
    if f.ast.ty.d[g] > 0 { return f.ast.ty.d[g] }
    if f.ast.ty.d[g] < 0 {
        err(f, 210, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "the default of a generic parameter depends on itself")
        return TY_ERR()
    }
    f.ast.ty.d[g] = 0 - 1
    let p = tl_at(f.ty, pars, i)
    mut t = arg_node(f, n, d, p)
    if (f.ty.flags.d[t] & TF_PAR()) != 0 {
        // A reference to this parameter or a later one would create a
        // forward dependency, possibly behind a type alias or a shape.
        let base = f.ix.stk.n
        for j in irange(0, tl_len(f.ty, pars)) {
            ints_push(f.ix.stk, if j < i { tl_at(f.ty, pars, j) } else { TY_ERR() })
        }
        let earlier = stk_list(f, base)
        if ty_subst(f.ty, t, pars, earlier) != t {
            err(f, 210, f.ast.at.d[n], f.ast.to.d[n])
            say(f, "a default can only refer to earlier generic parameters")
            t = TY_ERR()
        }
    }
    f.ast.ty.d[g] = t
    return t
}

fn has_type_defaults(f: Front, td: int, given: int, pars: int) -> bool {
    let count = tl_len(f.ty, pars)
    let k = f.de.kind.d[td]
    if given >= count || (k != D_ALIAS() && k != D_STRUCT() && k != D_ENUM()) { return false }
    let gens = dec(f.ast, f.de.node.d[td], R_GENS())
    if list_len(f.ast, gens) != count { return false }
    for i in irange(given, count) {
        if f.ast.c.d[list_at(f.ast, gens, i)] == 0 { return false }
    }
    return true
}

// f.ix.stk[base..] already holds any explicit arguments.
fn complete_type_args(mut f: Front, td: int, pars: int, base: int) -> int {
    let given = f.ix.stk.n - base
    let count = tl_len(f.ty, pars)
    if given < count && f.de.state.d[td] == 0 { sig(f, td) }
    for i in irange(given, count) {
        mut t = generic_default(f, td, pars, i)
        if (f.ty.flags.d[t] & TF_PAR()) != 0 {
            let at = f.ix.stk.n
            for j in irange(0, count) {
                ints_push(f.ix.stk, if j < i { f.ix.stk.d[base + j] } else { TY_ERR() })
            }
            let prev = stk_list(f, at)
            t = ty_subst(f.ty, t, pars, prev)
        }
        ints_push(f.ix.stk, t)
    }
    return stk_list(f, base)
}

fn open_type_args(mut f: Front, td: int, at: int) -> int {
    let pars = info(f, td, I_GENS())
    if !has_type_defaults(f, td, 0, pars) { return args_unknown(f, pars, at) }
    return complete_type_args(f, td, pars, f.ix.stk.n)
}

// Arguments of a generic type as a list of types, -1 after an error
fn args_node(mut f: Front, n: int, args: int, d: int, td: int) -> int {
    let pars = info(f, td, I_GENS())
    let count = tl_len(f.ty, pars)
    let given = list_len(f.ast, args)
    if count == 0 && given == 0 { return 0 }
    if given != count && !has_type_defaults(f, td, given, pars) {
        if given == 0 && in_body(f, d) { return args_unknown(f, pars, f.ast.at.d[n]) }
        args_wrong(f, n, td, given, count)
        return 0 - 1
    }
    let base = f.ix.stk.n
    for i in irange(0, given) { ints_push(f.ix.stk, arg_node(f, list_at(f.ast, args, i), d, tl_at(f.ty, pars, i))) }
    return complete_type_args(f, td, pars, base)
}

// One unknown for each parameter
fn args_unknown(mut f: Front, pars: int, at: int) -> int {
    let base = f.ix.stk.n
    for i in irange(0, tl_len(f.ty, pars)) { ints_push(f.ix.stk, ty_var(f.ty, VC_ANY(), at)) }
    return stk_list(f, base)
}

// An argument for parameter `par`, which is a type or a number
fn arg_node(mut f: Front, x: int, d: int, par: int) -> int {
    if f.ty.b.d[par] == PK_NUM() { return small_arg(f, x, d, par) }
    let k = f.ast.k.d[x]
    if k < Y_NAME() && k != N_ERROR() {
        let e = err(f, 210, f.ast.at.d[x], f.ast.to.d[x])
        tell_name(f, f.pa.name.d[f.ty.a.d[par]])
        say(f, " stands for a type, here is a number")
        why(f, e, decl_at(f, f.pa.own.d[f.ty.a.d[par]]))
        say(f, "parameters for numbers have small letters")
        return TY_ERR()
    }
    if f.pa.own.d[f.ty.a.d[par]] == f.lang.d[LANG_ARGS()] { return item_arg(f, x, d) }
    return type_node(f, x, d)
}

// ---- types in expressions --------------------------------------------------------------------------------------------------
// The type an expression names: List<int>, geo.Mesh, T, Self, int; 0 = it names none. Nothing is reported for that
fn type_path(mut f: Front, n: int, d: int) -> int {
    let k = f.ast.k.d[n]
    if k == N_INST() {
        let td = type_decl(f, f.ast.a.d[n], d)
        if td <= 0 {
            if f.ast.k.d[f.ast.a.d[n]] != N_NAME() { return 0 }
            let nm1 = f.ast.a.d[f.ast.a.d[n]]
            if nm1 != word(f, WR_PTR()) && nm1 != word(f, WR_SIMD()) { return 0 }
            return type_special(f, n, d, nm1)
        }
        gens(f, td)
        let args = args_node(f, n, f.ast.b.d[n], d, td)
        if args < 0 { return TY_ERR() }
        return decl_with(f, td, args)
    }
    if k == Y_SELF() { return self_type(f, d) }
    if k == N_NAME() {
        let name = f.ast.a.d[n]
        let g = generic_find(f, d, name)
        if g != 0 { if f.ty.b.d[g] == 0 { return g } ; return 0 }
        if name == word(f, WR_SELF()) { return self_type(f, d) }
        let e = tab_first(f.ix.tab, KT_BUILTIN(), name)
        if e >= 0 { return f.ix.tab.val.d[e] }
    }
    let t = type_decl(f, n, d)
    if t <= 0 {
        if k == N_NAME() && t == 0 { return type_lanes(f, f.ast.a.d[n]) }
        return 0
    }
    gens(f, t)
    return decl_with(f, t, open_type_args(f, t, f.ast.at.d[n]))
}

// The declaration of a structure, an enum or an alias that a path names, 0 = none
fn type_decl(mut f: Front, n: int, d: int) -> int {
    let k = f.ast.k.d[n]
    if k != N_NAME() && k != N_FIELD() { return 0 }
    let mark = diags_mark(f)
    let td = thing_path(f, n, f.de.mod.d[d])
    if td <= 0 { diags_drop(f, mark) ; return 0 }
    let dk = f.de.kind.d[td]
    if dk == D_STRUCT() || dk == D_ENUM() || dk == D_ALIAS() { return td }
    return 0
}

// The type a declaration makes with these arguments
fn decl_with(mut f: Front, td: int, args: int) -> int {
    if f.de.kind.d[td] != D_ALIAS() { return ty_make(f.ty, K_NOM(), td, args) }
    if !sig(f, td) { return TY_ERR() }
    return ty_subst(f.ty, info(f, td, I_RESULT()), info(f, td, I_GENS()), args)
}

// ---- numbers in types -------------------------------------------------------------------------------------------------------
// A length or an integer argument: K_NUM or K_PAR
fn length_node(mut f: Front, n: int, d: int) -> int {
    if n == 0 { return TY_ERR() }
    mut x = n
    if f.ast.k.d[x] == Y_NAME() && f.ast.b.d[x] == 0 { x = f.ast.a.d[x] }
    if f.ast.k.d[x] == Y_ANY() && in_body(f, d) { return ty_var(f.ty, VC_ANY(), f.ast.at.d[x]) }
    if f.ast.k.d[x] == N_NAME() {
        let g = generic_find(f, d, f.ast.a.d[x])
        if g != 0 {
            f.ast.ty.d[n] = g
            // [0; n] may become a list, whose length is computed
            f.ast.rf.d[x] = ref_make(RK_TYPE(), g)
            if f.ty.b.d[g] == 1 { return g }
            let e = err(f, 218, f.ast.at.d[x], f.ast.to.d[x])
            tell_name(f, f.ast.a.d[x])
            say(f, " is a type, a number is wanted here")
            why(f, e, decl_at(f, f.pa.own.d[f.ty.a.d[g]]))
            say(f, "parameters for numbers have small letters")
            return TY_ERR()
        }
    }
    mut out = ints_new(4)
    ints_push(out, 0)
    ints_push(out, 0)
    ints_push(out, x)
    ints_push(out, d)
    if !length_found(f, x, out) { if !const_int(f, x, d, f.de.mod.d[d], out) { return TY_ERR() } }
    if out.d[0] < 0 {
        err(f, 218, f.ast.at.d[x], f.ast.to.d[x])
        say(f, "a length cannot be negative; this is ")
        say_int(f, out.d[0])
        return TY_ERR()
    }
    let t = ty_num(f.ty, out.d[0])
    f.ast.ty.d[n] = t
    return t
}

// Was the expression x computed before the front end began this round (consts_len.r)? Its value is out[0] then
fn length_found(f: Front, x: int, mut out: Ints) -> bool {
    for i in irange(0, f.va.lens.n / 2) { if f.va.lens.d[2 * i] == f.ast.at.d[x] { out.d[0] = f.va.lens.d[2 * i + 1] ; return true } }
    return false
}
// Notes the whole expression around n, out[2] in declaration out[3], as one that has to be computed. The type stays unknown until then
fn length_later(mut f: Front, n: int, out: Ints) -> bool {
    if f.va.lenient == 0 || out.n < 4 { return false }
    let k = f.ast.k.d[n]
    if k != N_CALL() && k != N_IF() && k != N_MATCH() && k != N_BLOCK() && k != N_INDEX() && k != N_BIN() && k != N_FIELD() { return false }
    for i in irange(0, f.va.lack.n / 2) { if f.va.lack.d[2 * i] == out.d[2] { return true } }
    ints_push(f.va.lack, out.d[2])
    ints_push(f.va.lack, out.d[3])
    return true
}

fn const_bad(mut f: Front, n: int, s: str) -> bool {
    if f.ast.k.d[n] == N_ERROR() { return false }
    err(f, 218, f.ast.at.d[n], f.ast.to.d[n])
    say(f, s)
    return false
}

// The value of a constant expression made of numbers: out[0]; out[1] = depth; for a length out[2], out[3] = the whole expression, its
// declaration. d = 0: inside another constant
fn const_int(mut f: Front, n: int, d: int, m: int, mut out: Ints) -> bool {
    let k = f.ast.k.d[n]
    if k == N_INT() {
        if f.ast.b.d[n] != 0 { return const_bad(f, n, "this number is too large here") }
        out.d[0] = f.ast.a.d[n]
        return true
    }
    if out.d[1] > 200 { return const_bad(f, n, "this constant depends on itself, or its expression is too long") }
    if k == N_UN() {
        if !const_int(f, f.ast.b.d[n], d, m, out) { return false }
        if f.ast.a.d[n] == OP_NEG() { out.d[0] = 0 - out.d[0] ; return true }
        if f.ast.a.d[n] == OP_INV() { out.d[0] = 0 - 1 - out.d[0] ; return true }
    }
    if k == N_BIN() { return const_bin(f, n, d, m, out) }
    if k == N_NAME() || k == N_FIELD() || k == Y_NAME() {
        mut x = n
        if k == Y_NAME() { x = f.ast.a.d[n] }
        if f.ast.k.d[x] == N_FIELD() && f.va.lenient == 1 {
            // A field of a constant structure
            let mark = diags_mark(f)
            let obj = if f.ast.a.d[x] == 0 { 0 } else { thing_path(f, f.ast.a.d[x], m) }
            diags_drop(f, mark)
            if obj > 0 { if f.de.kind.d[obj] == D_CONST() { if length_later(f, x, out) { return false } } }
        }
        let c = thing_path(f, x, m)
        if c > 0 && f.de.kind.d[c] == D_CONST() {
            f.ast.rf.d[x] = ref_make(RK_DECL(), c)
            let e = tab_first(f.ix.tab, KT_CONST(), c)
            if e >= 0 { out.d[0] = f.ix.tab.val.d[e] ; return true }
            out.d[1] += 1
            let body = dec(f.ast, f.de.node.d[c], R_BODY())
            let whole = if out.n >= 4 { out.d[2] } else { 0 }
            let own = if out.n >= 4 { out.d[3] } else { 0 }
            if out.n >= 4 { out.d[2] = body ; out.d[3] = c }
            mut ok = length_found(f, body, out)
            if !ok { ok = const_int(f, body, 0, f.de.mod.d[c], out) }
            if out.n >= 4 { out.d[2] = whole ; out.d[3] = own }
            out.d[1] -= 1
            if ok { tab_add(f.ix.tab, KT_CONST(), c, out.d[0]) }
            return ok
        }
        if c == 0 - 1 { return false }
        if c == 0 && d > 0 && k == N_NAME() && generic_find(f, d, f.ast.a.d[n]) != 0 {
            return const_bad(f, n, "a length is a number, a constant or one parameter; it cannot be computed from a parameter")
        }
        if c == 0 { name_unknown(f, m, last_name(f, x), f.ast.at.d[x], f.ast.to.d[x], NW_CONST()) ; return false }
    }
    if length_later(f, n, out) { return false }
    return const_bad(f, n, "a length is a number, a constant or a parameter with a small letter, or computed from numbers and constants")
}

fn const_bin(mut f: Front, n: int, d: int, m: int, mut out: Ints) -> bool {
    out.d[1] += 1
    let ok = const_int(f, f.ast.b.d[n], d, m, out)
    let a = out.d[0]
    if !ok || !const_int(f, f.ast.c.d[n], d, m, out) { return false }
    out.d[1] -= 1
    let b = out.d[0]
    let op = f.ast.a.d[n]
    mut r = 0
    let small = a < 2147483648 && b < 2147483648 && a > 0 - 2147483648 && b > 0 - 2147483648
    if op == OP_ADD() && small { r = a + b } else {
        if op == OP_SUB() && small { r = a - b } else {
            if op == OP_MUL() && small { r = a * b } else {
                if op == OP_DIV() && b != 0 { r = a / b } else {
                    if op == OP_REM() && b != 0 { r = a % b } else {
                        if op == OP_SHL() && a >= 0 && a < 65536 && b >= 0 && b < 40 { r = a << b } else {
                            if op == OP_SHR() && b >= 0 && b < 64 { r = a >> b } else {
                                if op == OP_AND() { r = a & b } else {
                                    if op == OP_OR() { r = bor(a, b) } else {
                                        return const_bad(f, n, "this cannot be computed here: only + - * / % << >> & | of numbers below 2147483648")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    out.d[0] = r
    return true
}

// ---- signatures ---------------------------------------------------------------------------------------------------------------
fn sig(mut f: Front, d: int) -> bool {
    let s = f.de.state.d[d]
    if s >= 2 { return !has_flag(f, d, DF_BAD()) }
    if s == 1 { circle(f, d) ; return false }
    if f.ix.nest > 900 { too_nested(f, decl_at(f, d), decl_to(f, d)) ; return false }
    f.ix.nest += 1
    f.de.state.d[d] = 1
    let before = f.dg.errors.n
    let k = f.de.kind.d[d]
    gens(f, d)
    if k != D_ATYPE() { bounds_read(f, d) }
    if k == D_FN() || k == D_TEST() { sig_fn(f, d) }
    if k == D_STRUCT() { sig_struct(f, d) }
    if k == D_ENUM() { sig_enum(f, d) }
    if k == D_IMPL() { sig_impl(f, d) }
    if k == D_TRAIT() { sig_trait(f, d) }
    if k == D_CONST() || k == D_STATIC() { sig_const(f, d) }
    if k == D_ALIAS() { info_set(f, d, I_RESULT(), type_node(f, dec(f.ast, f.de.node.d[d], R_RESULT()), d)) }
    if k == D_ALIAS() || k == D_ENUM() || k == D_STRUCT() || k == D_FN() {
        let pars = info(f, d, I_GENS())
        for i in irange(0, tl_len(f.ty, pars)) { generic_default(f, d, pars, i) }
    }
    if k == D_ATYPE() && f.ast.b.d[f.de.node.d[d]] != 0 { info_set(f, d, I_RESULT(), type_node(f, f.ast.b.d[f.de.node.d[d]], d)) }
    if f.dg.errors.n > before { flag_set(f, d, DF_BAD()) }
    if f.de.state.d[d] == 1 { f.de.state.d[d] = 2 }
    f.ix.nest -= 1
    return f.dg.errors.n == before
}

fn circle(mut f: Front, d: int) {
    if has_flag(f, d, DF_BAD()) { return }
    flag_set(f, d, DF_BAD())
    err(f, 212, decl_at(f, d), decl_to(f, d))
    tell_name(f, f.de.name.d[d])
    if f.de.kind.d[d] == D_TRAIT() { say(f, " is a parent of itself") } else { say(f, " is defined by itself") }
}

// A group may share descriptive attributes. Giving two fields the
// same external name would emit duplicate keys or repair to the first.
fn group_attrs(mut f: Front, x: int) {
    let m = f.ast.xt.d[x]
    if m == 0 || f.ast.pool.d[m + M_GROUP()] == 0 { return }
    let attrs = f.ast.pool.d[m + M_ATTRS()]
    for i in irange(0, list_len(f.ast, attrs)) {
        let a = list_at(f.ast, attrs, i)
        let id = f.ast.a.d[a]
        if name_is(f.nm, id, "alias") { attr_argument(f, a, "put @alias on a single field or parameter, with its own type") }
        if f.ast.k.d[x] == D_FIELD() && name_is(f.nm, id, "name") { attr_argument(f, a, "put @name on a single field, with its own type") }
    }
}

fn sig_fn(mut f: Front, d: int) {
    let n = f.de.node.d[d]
    let list = dec(f.ast, n, R_PARAMS())
    let base = f.ix.stk.n
    let count = list_len(f.ast, list)
    for i in irange(0, count) {
        let p = list_at(f.ast, list, i)
        let prev = if i > 0 { list_at(f.ast, list, i - 1) } else { 0 }
        let shared = f.ast.b.d[p] != 0 && f.ast.b.d[p] == f.ast.b.d[prev]
        if !shared { group_attrs(f, p) }
        let t = if shared { f.ast.ty.d[prev] } else { param_type(f, d, p) }
        f.ast.ty.d[p] = t
        ints_push(f.ix.stk, t)
        for j in irange(0, i) {
            let q = list_at(f.ast, list, j)
            if f.ast.a.d[q] == f.ast.a.d[p] && f.ast.a.d[p] != 0 && !name_is(f.nm, f.ast.a.d[p], "_") && i < 200 { name_again(f, p, q) }
        }
    }
    info_set(f, d, I_NPAR(), count)
    info_set(f, d, I_PARAMS(), stk_list(f, base))
    mut r = TY_UNIT()
    if f.de.kind.d[d] == D_FN() && dec(f.ast, n, R_RESULT()) != 0 { r = type_node(f, dec(f.ast, n, R_RESULT()), d) }
    info_set(f, d, I_RESULT(), r)
    if dec_has(f.ast, n, RF_EXTERN()) { sig_extern(f, d) }
}

fn is_self(f: Front, p: int) -> bool { return f.ast.a.d[p] == word(f, WR_ME()) && f.ast.b.d[p] == 0 }

fn param_type(mut f: Front, d: int, p: int) -> int {
    if f.ast.k.d[p] != D_PARAM() { return TY_ERR() }
    if is_self(f, p) {
        let me = self_type(f, d)
        if me == 0 {
            err(f, 220, f.ast.at.d[p], f.ast.to.d[p])
            say(f, "`self` is possible only in functions inside of an impl, a trait or a structure")
        }
        return me
    }
    // n = 5: the type is that of the constant
    if f.ast.b.d[p] == 0 {
        let u = literal_type(f, f.ast.c.d[p])
        if u != 0 { return u }
        let y = err(f, 221, f.ast.at.d[p], f.ast.to.d[p])
        say(f, "this parameter needs a type")
        fix(f, y, f.ast.at.d[p] + f.nm.size.d[f.ast.a.d[p]], f.ast.at.d[p] + f.nm.size.d[f.ast.a.d[p]], 0)
        say(f, ": int")
        return TY_ERR()
    }
    let t = type_node(f, f.ast.b.d[p], d)
    if t == TY_ERR() || f.ty.kind.d[t] != K_MUT() { return t }
    // x: mut T is another way to write mut x: T
    let x = err(f, 213, f.ast.at.d[p], f.ast.to.d[p])
    say(f, "a parameter that may be changed is written with `mut` in front of its name")
    let ty = f.ast.b.d[p]
    fix(f, x, f.ast.at.d[p], f.ast.to.d[ty], 1)
    say(f, "mut ")
    say_name(f, f.ast.a.d[p])
    say(f, ": ")
    if f.ast.k.d[ty] == Y_MUT() { say_source(f, f.ast.at.d[f.ast.a.d[ty]], f.ast.to.d[f.ast.a.d[ty]]) } else { say_ty(f, f.ty.a.d[t]) }
    f.ast.d.d[p] = 1
    return f.ty.a.d[t]
}

// The type of a constant without looking at any name, 0 = it is none
fn literal_type(f: Front, n: int) -> int {
    mut x = n
    if x == 0 { return 0 }
    if f.ast.k.d[x] == N_UN() && f.ast.a.d[x] == OP_NEG() { x = f.ast.b.d[x] }
    let k = f.ast.k.d[x]
    if k == N_INT() { return TY_INT() }
    if k == N_FLOAT() { return TY_F64() }
    if k == N_STR() { return TY_STR() }
    if k == N_CHAR() { return TY_CHAR() }
    if k == N_BOOL() { return TY_BOOL() }
    return 0
}

// A function of another language: numbers and addresses only. Operations of the compiler take everything
fn sig_extern(mut f: Front, d: int) {
    if builtin_no(f, d) != 0 { return }
    let n = f.de.node.d[d]
    if !is_native(f, pkg_of(f, d)) { native_only(f, f.ast.at.d[n], decl_to(f, d), false) ; return }
    if info(f, d, I_GENS()) != 0 {
        err(f, 222, decl_at(f, d), decl_to(f, d))
        say(f, "a foreign function has no generic parameters")
    }
    mut uses = false
    let clauses = dec(f.ast, n, R_CLAUSES())
    for j in irange(0, list_len(f.ast, clauses)) { if f.ast.a.d[list_at(f.ast, clauses, j)] == CL_USES() { uses = true } }
    if !uses {
        let x = err(f, 222, decl_at(f, d), decl_to(f, d))
        say(f, "a foreign function says which effects it has")
        fix(f, x, f.ast.to.d[n], f.ast.to.d[n], 0)
        say(f, " uses none")
    }
    let pars = info(f, d, I_PARAMS())
    for i in irange(0, info(f, d, I_NPAR())) { extern_type(f, tl_at(f.ty, pars, i), param_node(f, d, i)) }
    let r = dec(f.ast, n, R_RESULT())
    if r != 0 && info(f, d, I_RESULT()) != TY_UNIT() && info(f, d, I_RESULT()) != TY_NEVER() { extern_type(f, info(f, d, I_RESULT()), r) }
}

fn extern_type(mut f: Front, t: int, n: int) {
    let k = f.ty.kind.d[t]
    if t == TY_ERR() || k == K_PTR() || (k == K_FIXED() && ((t >= TY_BOOL() && t <= TY_F64()) || t == TY_REGION())) { return }
    err(f, 222, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "foreign functions take and give numbers and Ptr<T>, not ")
    tell_ty(f, t)
}

// Records FI_* for a list of D_FIELD; returns their start. key: declaration whose table of names gets them, 0 = none
fn fields_read(mut f: Front, list: int, d: int, key: int) -> int {
    let count = list_len(f.ast, list)
    let at = f.de.pool.n
    for i in irange(0, count * FI_SIZE()) { ints_push(f.de.pool, 0) }
    for j in irange(0, count) {
        let x = list_at(f.ast, list, j)
        let r = at + j * FI_SIZE()
        let name = f.ast.a.d[x]
        f.de.pool.d[r + FI_NAME()] = name
        f.de.pool.d[r + FI_NODE()] = x
        if f.ast.k.d[x] == D_FIELD() {
            group_attrs(f, x)
            f.de.pool.d[r + FI_DEFAULT()] = f.ast.c.d[x]
            let prev = if j > 0 { list_at(f.ast, list, j - 1) } else { 0 }
            let shared = f.ast.b.d[x] != 0 && f.ast.b.d[x] == f.ast.b.d[prev]
            let t = if shared { f.ast.ty.d[prev] } else { type_node(f, f.ast.b.d[x], d) }
            f.de.pool.d[r + FI_TYPE()] = t
            f.ast.ty.d[x] = t
            if !shared && t != TY_ERR() && f.ty.kind.d[t] == K_MUT() { field_mut(f, x) }
        }
        if name != 0 {
            if key != 0 {
                let e = tab_first(f.ix.tab, KT_FIELD(key), name)
                if e >= 0 { name_again(f, x, list_at(f.ast, list, f.ix.tab.val.d[e])) } else { tab_add(f.ix.tab, KT_FIELD(key), name, j) }
            } else {
                for q in irange(0, min2(j, 100)) { if f.ast.a.d[list_at(f.ast, list, q)] == name { name_again(f, x, list_at(f.ast, list, q)) } }
            }
        }
    }
    return at
}

fn field_mut(mut f: Front, x: int) {
    let e = err(f, 213, f.ast.at.d[x], f.ast.to.d[x])
    say(f, "a field cannot refer to a place of somebody else; store the value or an index")
    let t = f.ast.b.d[x]
    fix(f, e, f.ast.at.d[t], f.ast.to.d[t], 0)
    say_source(f, f.ast.at.d[f.ast.a.d[t]], f.ast.to.d[f.ast.a.d[t]])
}

fn name_again(mut f: Front, x: int, first: int) {
    let e = err(f, 204, f.ast.at.d[x], f.ast.to.d[x])
    tell_name(f, f.ast.a.d[x])
    say(f, " is here twice")
    why(f, e, f.ast.at.d[first])
    say(f, "the first one")
}

fn sig_struct(mut f: Front, d: int) {
    let list = dec(f.ast, f.de.node.d[d], R_FIELDS())
    info_set(f, d, I_NFIELDS(), list_len(f.ast, list))
    info_set(f, d, I_FIELDS(), fields_read(f, list, d, d))
    if has_flag(f, d, DF_SIMD()) { simd_struct(f, d) }
    if has_flag(f, d, DF_RESOURCE()) { resource_struct(f, d) }
}

// The type of field i when all types are known without type parameters, 0 otherwise
fn field_plain(f: Front, d: int, i: int) -> int {
    let t = f.de.pool.d[info(f, d, I_FIELDS()) + i * FI_SIZE() + FI_TYPE()]
    if t > TY_F64() { return 0 }
    return t
}

// @simd: 2 to 16 equal numbers, 16 bytes
fn simd_struct(mut f: Front, d: int) {
    let n = info(f, d, I_NFIELDS())
    mut ok = n >= 2 && n <= 16
    mut t = 0
    if ok { t = field_plain(f, d, 0) }
    for i in irange(0, n) { if ok { ok = field_plain(f, d, i) == t } }
    if ok { ok = t >= TY_I8() && num_bytes(t) * n == 16 }
    if ok { return }
    flag_drop(f, d, DF_SIMD())
    let a = attr_find(f, d, word(f, WD_ATTR() + AT_SIMD()))
    let x = err(f, 207, f.ast.at.d[a], f.ast.to.d[a])
    say(f, "@simd puts a structure into one register: it has 2 to 16 fields of one type of numbers, together 16 bytes")
    why(f, x, decl_at(f, d))
    say(f, "the fields of this one are others")
    fix(f, x, f.ast.at.d[a], f.ast.to.d[a], 1)
}

fn num_bytes(t: int) -> int {
    if t == TY_I8() || t == TY_U8() { return 1 }
    if t == TY_I16() || t == TY_U16() || t == TY_F16() || t == TY_BF16() { return 2 }
    if t == TY_I32() || t == TY_U32() || t == TY_F32() { return 4 }
    return 8
}

// @resource("routine"): one field of 64 bits, which the routine gets. Without a routine the parts close themselves
fn resource_struct(mut f: Front, d: int) {
    let a = attr_find(f, d, word(f, WD_ATTR() + AT_RESOURCE()))
    if a == 0 { return }
    if attr_word(f, a) == 0 { return }
    mut ok = info(f, d, I_NFIELDS()) == 1
    if ok {
        let t = f.de.pool.d[info(f, d, I_FIELDS()) + FI_TYPE()]
        ok = t == TY_INT() || t == TY_U64() || f.ty.kind.d[t] == K_PTR()
    }
    if ok { return }
    let x = err(f, 207, f.ast.at.d[a], f.ast.to.d[a])
    say(f, "a resource that a routine closes has exactly one field of 64 bits: the number or address that the routine gets")
    why(f, x, decl_at(f, d))
    say(f, "the fields of this one are others")
}

fn sig_enum(mut f: Front, d: int) {
    let n = f.de.node.d[d]
    let list = dec(f.ast, n, R_FIELDS())
    let count = list_len(f.ast, list)
    let at = f.de.pool.n
    for i in irange(0, count * VI_SIZE()) { ints_push(f.de.pool, 0) }
    info_set(f, d, I_FIELDS(), at)
    info_set(f, d, I_NFIELDS(), count)
    let rep = dec(f.ast, n, R_SELF())
    if rep != 0 {
        let t = type_node(f, rep, d)
        info_set(f, d, I_RESULT(), t)
        if t != TY_ERR() && !is_int_ty(t) {
            err(f, 210, f.ast.at.d[rep], f.ast.to.d[rep])
            say(f, "the numbers of an enum have an integer type")
        }
    }
    mut out = ints_new(2)
    ints_push(out, 0)
    ints_push(out, 0)
    mut next = 0
    for v in irange(0, count) {
        let x = list_at(f.ast, list, v)
        let r = at + v * VI_SIZE()
        let name = f.ast.a.d[x]
        if f.ast.k.d[x] == D_VARIANT() {
            f.de.pool.d[r + VI_NFIELDS()] = list_len(f.ast, f.ast.b.d[x])
            let own_fields = fields_read(f, f.ast.b.d[x], d, 0)
            f.de.pool.d[r + VI_FIELDS()] = own_fields
            if f.ast.c.d[x] != 0 {
                out.d[1] = 0
                if const_int(f, f.ast.c.d[x], d, f.de.mod.d[d], out) { next = out.d[0] }
            }
        }
        f.de.pool.d[r + VI_NAME()] = name
        f.de.pool.d[r + VI_NODE()] = x
        f.de.pool.d[r + VI_NUMBER()] = next
        next += 1
        if name != 0 {
            let e = tab_first(f.ix.tab, KT_FIELD(d), name)
            if e >= 0 { name_again(f, x, list_at(f.ast, list, f.ix.tab.val.d[e])) } else { tab_add(f.ix.tab, KT_FIELD(d), name, v) }
        }
    }
}

// Number of a field of structure d, -1 = there is none; the same for variants of an enum
fn field_find(mut f: Front, d: int, name: int) -> int {
    sig(f, d)
    let e = tab_first(f.ix.tab, KT_FIELD(d), name)
    if e < 0 { return 0 - 1 }
    return f.ix.tab.val.d[e]
}
fn variant_find(mut f: Front, d: int, name: int) -> int {
    let list = dec(f.ast, f.de.node.d[d], R_FIELDS())
    if list_len(f.ast, list) > 8 { return field_find(f, d, name) }
    for i in irange(0, list_len(f.ast, list)) { if f.ast.a.d[list_at(f.ast, list, i)] == name { return i } }
    return 0 - 1
}

// Records of fields: start of field i of structure d, of variant i of enum d
fn field_rec(f: Front, d: int, i: int) -> int { return info(f, d, I_FIELDS()) + i * FI_SIZE() }
fn variant_rec(f: Front, d: int, i: int) -> int { return info(f, d, I_FIELDS()) + i * VI_SIZE() }

// The type a constant says it has. Without a type the literal behind it decides; 0 = the checker has to look at the value.
// A number stays as free as the number itself: PI * r is an f32 when r is one
fn sig_const(mut f: Front, d: int) {
    let n = f.de.node.d[d]
    let t = dec(f.ast, n, R_RESULT())
    if t != 0 { info_set(f, d, I_RESULT(), type_node(f, t, d)) ; return }
    let x = dec(f.ast, n, R_BODY())
    let class = number_class(f, x, d, 0)
    if class == 0 { info_set(f, d, I_RESULT(), literal_type(f, x)) ; return }
    if class == 1 { info_set(f, d, I_RESULT(), TY_INT()) } else { info_set(f, d, I_RESULT(), TY_F64()) }
    if f.de.kind.d[d] == D_CONST() { flag_set(f, d, DF_NUMBER()) }
}

// 1 = an expression of integer constants, 2 = of numbers with floats among them, 0 = something else
fn number_class(mut f: Front, n: int, d: int, depth: int) -> int {
    if n == 0 || depth > 50 { return 0 }
    let k = f.ast.k.d[n]
    if k == N_INT() { return 1 }
    if k == N_FLOAT() { return 2 }
    if k == N_UN() && f.ast.a.d[n] != OP_NOT() { return number_class(f, f.ast.b.d[n], d, depth + 1) }
    if k == N_BIN() && f.ast.a.d[n] <= OP_SHR() {
        let a = number_class(f, f.ast.b.d[n], d, depth + 1)
        if a == 0 { return 0 }
        let b = number_class(f, f.ast.c.d[n], d, depth + 1)
        if b == 0 { return 0 }
        return max2(a, b)
    }
    if k == N_NAME() || k == N_FIELD() {
        let c = quiet_path(f, n, d)
        if c <= 0 { return 0 }
        if f.de.kind.d[c] != D_CONST() { return 0 }
        if !sig(f, c) || !has_flag(f, c, DF_NUMBER()) { return 0 }
        return 1 + b2i(info(f, c, I_RESULT()) == TY_F64())
    }
    return 0
}

// The bounds of Self of a trait: the trait itself, then its parents
fn sig_trait(mut f: Front, d: int) {
    let me = info(f, d, I_SELF())
    let num = f.ty.a.d[me]
    let own = tl_one(f.ty, ty_make(f.ty, K_TRAIT(), d, info(f, d, I_GENS())))
    f.pa.bounds.d[num] = own
    let list = dec(f.ast, f.de.node.d[d], R_SELF())
    if list == 0 { return }
    let all = bounds_list(f, list, d, me, own)
    for i in irange(1, tl_len(f.ty, all)) { sig(f, f.ty.a.d[tl_at(f.ty, all, i)]) }
    f.pa.bounds.d[num] = all
}

// ---- impls ------------------------------------------------------------------------------------------------------------------------
fn sig_impl(mut f: Front, d: int) {
    let n = f.de.node.d[d]
    let me = impl_self(f, d)
    let tn = dec(f.ast, n, R_TRAIT())
    if tn == 0 || me == TY_ERR() { return }
    let td = trait_named(f, tn, d)
    if td == 0 { return }
    let pars = info(f, td, I_GENS())
    let count = tl_len(f.ty, pars)
    let args = f.ast.b.d[tn]
    let given = list_len(f.ast, args)
    if given > count { args_wrong(f, tn, td, given, count) ; return }
    let base = f.ix.stk.n
    let var0 = f.ty.vto.n
    for i in irange(0, count) {
        if i < given { ints_push(f.ix.stk, arg_node(f, list_at(f.ast, args, i), d, tl_at(f.ty, pars, i))) } else {
            ints_push(f.ix.stk, ty_var(f.ty, VC_ANY(), f.ast.at.d[tn]))
        }
    }
    mut list = stk_list(f, base)
    if given < count {
        list = trait_args(f, d, td, me, pars, list)
        if (list_flags(f.ty, list) & TF_VAR()) != 0 { args_wrong(f, tn, td, given, count) ; list = 0 }
        f.ty.vto.n = var0
        f.ty.vclass.n = var0
        f.ty.vat.n = var0
        if list == 0 { return }
    }
    let t = ty_make(f.ty, K_TRAIT(), td, list)
    f.ast.ty.d[tn] = t
    info_set(f, d, I_TRAIT(), t)
    pars_used(f, d, me, t)
}

// Arguments of the trait that the head of the impl leaves out are read from the functions inside:
// impl Mul for Mat3 { fn mul(self, v: Vec3) -> Vec3 } is Mul<Vec3, Vec3>
fn trait_args(mut f: Front, d: int, td: int, me: int, pars: int, args: int) -> int {
    let list = info(f, d, I_MEMBERS())
    let from = f.ix.stk.n
    ints_push(f.ix.stk, info(f, td, I_SELF()))
    for i in irange(0, tl_len(f.ty, pars)) { ints_push(f.ix.stk, tl_at(f.ty, pars, i)) }
    let ps = stk_list(f, from)
    ints_push(f.ix.stk, me)
    for j in irange(0, tl_len(f.ty, args)) { ints_push(f.ix.stk, tl_at(f.ty, args, j)) }
    let as1 = stk_list(f, from)
    for k in irange(0, pool_len(f, list)) {
        let g = pool_at(f, list, k)
        let tf = member_find(f, td, f.de.name.d[g])
        if tf != 0 && f.de.kind.d[g] == D_FN() && f.de.kind.d[tf] == D_FN() && f.de.state.d[tf] != 1 && f.de.state.d[g] != 1 {
            sig(f, tf)
            sig(f, g)
            let pa = info(f, tf, I_PARAMS())
            let pb = info(f, g, I_PARAMS())
            for q in irange(0, min2(tl_len(f.ty, pa), tl_len(f.ty, pb))) { unify(f, ty_subst(f.ty, tl_at(f.ty, pa, q), ps, as1), tl_at(f.ty, pb, q)) }
            unify(f, ty_subst(f.ty, info(f, tf, I_RESULT()), ps, as1), info(f, g, I_RESULT()))
        }
        // type Item = int: the way of Rust to say the same
        if tf == 0 && f.de.kind.d[g] == D_ATYPE() && f.de.state.d[g] == 0 {
            sig(f, g)
            mut last = tl_len(f.ty, args) - 1
            for r in irange(0, tl_len(f.ty, args)) { if f.ty.kind.d[tl_at(f.ty, args, last)] != K_VAR() && last > 0 { last -= 1 } }
            if last >= 0 { unify(f, tl_at(f.ty, args, last), info(f, g, I_RESULT())) }
        }
    }
    return tl_full(f.ty, args)
}

fn pool_len(f: Front, list: int) -> int { return f.de.pool.d[list] }
fn pool_at(f: Front, list: int, i: int) -> int { return f.de.pool.d[list + 1 + i] }

// Every parameter of an impl must follow from the type or the trait, perhaps through a bound of another parameter
fn pars_used(mut f: Front, d: int, me: int, t: int) {
    let pars = info(f, d, I_GENS())
    if pars == 0 { return }
    for i in irange(0, tl_len(f.ty, pars)) {
        let p = tl_at(f.ty, pars, i)
        mut seen = ty_has(f, me, p) || ty_has(f, t, p)
        for j in irange(0, tl_len(f.ty, pars)) {
            let bs = f.pa.bounds.d[f.ty.a.d[tl_at(f.ty, pars, j)]]
            if j != i { for k in irange(0, tl_len(f.ty, bs)) { if ty_has(f, tl_at(f.ty, bs, k), p) { seen = true } } }
        }
        if !seen {
            let x = err(f, 217, decl_at(f, d), decl_at(f, d) + 4)
            say(f, "the parameter ")
            tell_name(f, f.pa.name.d[f.ty.a.d[p]])
            say(f, " does not follow from the type or the trait of this impl, so it could be anything")
            why(f, x, decl_at(f, d))
            say(f, "give it to the function that needs it, or use it in the type")
        }
    }
}

// Does type p occur in ty? Each type is looked at once
fn ty_has(mut f: Front, ty: int, p: int) -> bool {
    f.ty.stamp += 1
    return has_in(f, ty, p)
}
fn has_in(mut f: Front, ty: int, p: int) -> bool {
    if ty == p { return true }
    if (f.ty.flags.d[ty] & 3) == 0 { return false }
    let k = f.ty.kind.d[ty]
    if k == K_VAR() || k == K_PAR() || k == K_FIXED() || k == K_NUM() || ty_seen(f.ty, ty) { return false }
    ty_keep(f.ty, ty, 0)
    let a = f.ty.a.d[ty]
    let b = f.ty.b.d[ty]
    if k == K_TUPLE() || k == K_DIMS() { return list_has(f, a, p) }
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() { return list_has(f, b, p) }
    if k == K_FN() || k == K_DFN() { return list_has(f, a, p) || has_in(f, b, p) }
    if k == K_ARR() || k == K_SIMD() { if has_in(f, b, p) { return true } }
    return has_in(f, a, p)
}
fn list_has(mut f: Front, list: int, p: int) -> bool {
    for i in irange(0, tl_len(f.ty, list)) { if has_in(f, tl_at(f.ty, list, i), p) { return true } }
    return false
}

// ---- functions as values, order of type arguments -----------------------------------------------------------------------------------
// All generic parameters of function d in the order of the type arguments of a call: Self of a trait, those of the
// impl, the trait or the structure around it, its own
fn fn_pars(mut f: Front, d: int) -> int {
    let own = f.de.own.d[d]
    gens(f, d)
    let mine = info(f, d, I_GENS())
    if own == 0 { return mine }
    gens(f, own)
    let outer = info(f, own, I_GENS())
    if f.de.kind.d[own] != D_TRAIT() {
        if mine == 0 { return outer }
        if outer == 0 { return mine }
    }
    let base = f.ix.stk.n
    if f.de.kind.d[own] == D_TRAIT() { ints_push(f.ix.stk, info(f, own, I_SELF())) }
    for i in irange(0, tl_len(f.ty, outer)) { ints_push(f.ix.stk, tl_at(f.ty, outer, i)) }
    for j in irange(0, tl_len(f.ty, mine)) { ints_push(f.ix.stk, tl_at(f.ty, mine, j)) }
    return stk_list(f, base)
}

fn param_node(f: Front, d: int, i: int) -> int { return list_at(f.ast, dec(f.ast, f.de.node.d[d], R_PARAMS()), i) }
fn param_mut(f: Front, d: int, i: int) -> bool { return f.ast.d.d[param_node(f, d, i)] == 1 }

fn fn_type(mut f: Front, d: int) -> int {
    sig(f, d)
    let pars = info(f, d, I_PARAMS())
    let base = f.ix.stk.n
    for i in irange(0, info(f, d, I_NPAR())) {
        let t = tl_at(f.ty, pars, i)
        if param_mut(f, d, i) { ints_push(f.ix.stk, ty_make(f.ty, K_MUT(), t, 0)) } else { ints_push(f.ix.stk, t) }
    }
    return ty_make(f.ty, K_FN(), stk_list(f, base), info(f, d, I_RESULT()))
}
