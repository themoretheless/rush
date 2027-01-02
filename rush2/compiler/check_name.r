// Names, paths, fields: which variable, function, constant, type or variant a piece of text means.
//
// A variable of the function hides everything else. a.b.c is one path as long as its left part is a module or a type;
// from the first value on the dots are fields.

// ---- names ------------------------------------------------------------------------------------------------------
fn ck_name(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let name = f.ast.a.d[n]
    let v = c.vis.d[name]
    if v == 0 { return ck_global(f, c, n, name, want) }
    f.ast.rf.d[n] = ref_make(RK_LOCAL(), v)
    if v >= c.lo0 {
        let x = c.us.num.d[v - c.lo0]
        if x != 0 { if number_again(f, c, n, x) { var_read(c, v) ; return check_expr(f, c, n, want) } }
    }
    if f.lo.own.d[v] != c.own { ints_push(c.us.caps, v) }
    if c.fl.una.n > 0 { una_read(f, c, n, v) }
    if c.us.mp.watch != 0 { alive_use(f, c, n, v) }
    var_read(c, v)
    if f.lo.kind.d[v] == LK_WAITS() { closure_wanted(f, c, v, want) }
    return typed(f, c, n, ty_head(f.ty, f.lo.ty.d[v]))
}

// A variable declared without a value is read: does it have one by now?
fn una_read(mut f: Front, mut c: Check, n: int, v: int) {
    let i = una_find(c, v)
    if i < 0 || c.fl.dead != 0 { return }
    let s = c.fl.una.d[i + 1]
    if (s & 1) == 0 { return }
    msg_no_value(f, c, n, v, s)
    c.fl.una.d[i + 1] = 2
}

fn is_capital(f: Front, name: int) -> bool {
    let x = f.nm.text.d[f.nm.start.d[name]]
    return x >= 65 && x <= 90
}

// The number of the variant `name` of the enum that is wanted, -1 = none is wanted or it has no such variant
fn variant_wanted(mut f: Front, name: int, want: int) -> int {
    if want == 0 { return 0 - 1 }
    let w = ty_head(f.ty, want)
    if f.ty.kind.d[w] != K_NOM() { return 0 - 1 }
    let d = f.ty.a.d[w]
    if f.de.kind.d[d] != D_ENUM() { return 0 - 1 }
    let i = variant_find(f, d, name)
    if i >= 0 || (!is_opt(f, w) && !is_res(f, w)) { return i }
    return variant_wanted(f, name, nom_arg(f, w, 0))
}

// The enum behind T? and T ! E that has this variant; call it only after variant_wanted
fn enum_wanted(mut f: Front, name: int, want: int) -> int {
    let w = ty_head(f.ty, want)
    if variant_find(f, f.ty.a.d[w], name) >= 0 { return w }
    return enum_wanted(f, name, nom_arg(f, w, 0))
}

// What a bare name means in an expression. A trait is no value: `Num` is a variant there when an enum has one
fn value_find(mut f: Front, m: int, name: int, at: int) -> int {
    let own = tab_first(f.ix.tab, KT_MODULE(m), name)
    if own < 0 {
        // A variant of this module goes before the names of other modules
        let e = tab_first(f.ix.tab, KT_VARIANT(f.ix.mpkg.d[m]), name)
        mut i = e
        mut hit = 0
        mut count = 0
        while i >= 0 {
            if f.de.mod.d[variant_decl(f.ix.tab.val.d[i])] == m { hit = f.ix.tab.val.d[i] ; count += 1 }
            i = f.ix.tab.next.d[i]
        }
        if count == 1 { return ref_make(RK_VARIANT(), hit) }
    }
    let r = name_find(f, m, name, at)
    if rk(r) != RK_TYPE() || rnum(r) == 0 { return r }
    if f.ty.kind.d[rnum(r)] != K_TRAIT() { return r }
    let v = variant_bare(f, m, name, at)
    if v > 0 { return v }
    return r
}

fn ck_global(mut f: Front, mut c: Check, n: int, name: int, want: int) -> int {
    if c.contract == CT_STRUCT() {
        let sd = f.ty.a.d[c.selfty]
        let i = field_find(f, sd, name)
        if i >= 0 { return refer(f, c, n, ref_make(RK_FIELD(), i), ty_head(f.ty, field_type(f, c.selfty, sd, field_rec(f, sd, i)))) }
    }
    if is_capital(f, name) {
        let vi = variant_wanted(f, name, want)
        if vi >= 0 { return ref_variant(f, c, n, enum_wanted(f, name, want), vi, want) }
    }
    if c.d > 0 {
        let g = generic_find(f, c.d, name)
        if g != 0 { return ref_type(f, c, n, g) }
    }
    if name == NM_SELFTYPE() { return ref_type(f, c, n, self_or_error(f, c, n)) }
    mut r = past_module(f, value_find(f, c.module, name, f.ast.at.d[n]), name)
    if r == 0 { r = name_special(f, c, n, name) }
    if r == 0 || rk(r) == RK_MODULE() {
        let q = name_foreign(f, c, n, name, want)
        if q >= 0 { return q }
    }
    if r > 0 { return ck_ref(f, c, n, r, want) }
    if r == 0 { unknown_name(f, c, n, name) }
    return typed(f, c, n, TY_ERR())
}

// The file exit.rush has the name of a function that is known everywhere: where a value is wanted that one is meant
fn past_module(mut f: Front, r: int, name: int) -> int {
    if rk(r) != RK_MODULE() { return r }
    let l = tab_first(f.ix.tab, KT_PRELUDE(), name)
    if l < 0 { return r }
    return ref_of(f, f.ix.tab.val.d[l])
}

fn self_or_error(mut f: Front, mut c: Check, n: int) -> int {
    if c.selfty != 0 { return c.selfty }
    let d = err(f, 220, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "`Self` means the type of an impl, a trait or a structure, and there is none around this place")
    why(f, d, f.ast.at.d[n])
    say(f, "write the name of the type")
    return TY_ERR()
}

// Reports a name nobody knows, with the variables that look like it. Afterwards the name is silent in this body
fn unknown_name(mut f: Front, mut c: Check, n: int, name: int) {
    if name == 0 { return }
    if name == NM_WILD() {
        let u = err(f, 201, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "`_` is a place for a value nobody needs; it cannot be read")
        why(f, u, f.ast.at.d[n])
        say(f, "give the value a name where it is made, and use the name here")
        return
    }
    if name == NM_SELF() { msg_self(f, c, n) ; return }
    // In Scale(gain:) a replacement at the identifier would change the
    // field too. Explain the missing value without renaming the field.
    let arg = around(f, n)
    if f.ast.k.d[arg] == N_ARG() && f.ast.d.d[arg] == 1 && f.ast.a.d[arg] == n {
        let msg = err_at(f, 201, n)
        tell_name(f, name)
        say(f, " is not known here")
        why_node(f, msg, arg)
        say(f, "give this argument a value after the colon")
    } else if !library_paths(f, c, n, name) {
        near_locals(f, c, name)
        name_unknown(f, c.module, name, f.ast.at.d[n], f.ast.to.d[n], NW_VALUE())
    }
    let v = local_new(f, c, name, n, TY_ERR(), 1, LK_ERROR())
    local_show(f, c, v)
}

// The spelling is exact but a library function needs its module. Several
// modules can offer it, and a call can require rights. Never choose for the user.
fn library_paths(mut f: Front, c: Check, n: int, name: int) -> bool {
    if f.ix.mpkg.d[c.module] == 1 || f.ix.nears >= 60 { return false }
    mut entry = tab_first(f.ix.tab, KT_PACKAGE(1), name)
    mut count = 0
    mut x = 0
    mut call = 0
    while entry >= 0 && count < 4 {
        let d = f.ix.tab.val.d[entry]
        entry = f.ix.tab.next.d[entry]
        if f.de.kind.d[d] != D_FN() || !is_pub(f, d) || has_flag(f, d, DF_PRELUDE()) { continue }
        let node = f.ix.mnode.d[f.de.mod.d[d]]
        if node <= 1 || name_is(f.nm, f.ix.nname.d[node], "incell") { continue }
        if count == 0 {
            f.ix.nears += 1
            x = err_at(f, 201, n)
            tell_name(f, name)
            say(f, " is not known here")
            call = around(f, n)
            if f.ast.k.d[call] == N_INST() { call = around(f, call) }
        }
        why(f, x, decl_at(f, d))
        say(f, "near: ")
        say_path(f, d)
        say(f, "  ")
        say_decl(f, d)
        if library_call_fits(f, d, call) {
            fix_node(f, x, n, 0)
            say_path(f, d)
        }
        count += 1
    }
    return count > 0
}

// A qualified name alone cannot repair missing or extra arguments. Still show
// the signature in that case, and leave the original arguments untouched.
fn library_call_fits(f: Front, d: int, call: int) -> bool {
    if f.ast.k.d[call] != N_CALL() { return true }
    let args = f.ast.b.d[call]
    let np = info(f, d, I_NPAR())
    if list_len(f.ast, args) > np { return false }
    for i in irange(0, np) {
        let p = param_node(f, d, i)
        if i >= list_len(f.ast, args) {
            if f.ast.c.d[p] == 0 { return false }
        } else {
            let label = f.ast.b.d[list_at(f.ast, args, i)]
            if label != 0 && label != f.ast.a.d[p] { return false }
        }
    }
    return true
}

// `self` in a function that has none
fn msg_self(mut f: Front, mut c: Check, n: int) {
    let d = err_at(f, 201, n)
    mut g = c.d
    if g > 0 { if f.de.kind.d[g] != D_FN() { g = 0 } }
    mut own = 0
    if g > 0 { own = f.de.own.d[g] }
    if own != 0 {
        say(f, "`self` is the value a method is called on, and ")
        tell_name(f, f.de.name.d[g])
        say(f, " has no parameter `self`")
        why(f, d, decl_at(f, g))
        say_decl(f, g)
        let ps = dec(f.ast, f.de.node.d[g], R_PARAMS())
        mut p = decl_at(f, g)
        while p < f.src.text.n && f.src.text.d[p] != 40 { p += 1 }
        fix(f, d, p + 1, p + 1, 1)
        if self_changes(f, n) { say(f, "mut self") } else { say(f, "self") }
        if list_len(f.ast, ps) > 0 { say(f, ", ") }
    } else {
        say(f, "`self` is the value a method is called on, and this is no method")
        why_node(f, d, n)
        say(f, "methods stand in the braces of their type or in an `impl`, with `self` as the first parameter")
    }
    let v = local_new(f, c, NM_SELF(), n, TY_ERR(), 1, LK_ERROR())
    local_show(f, c, v)
}

// Is self, or a part of it, the place of an assignment?
fn self_changes(f: Front, n: int) -> bool {
    mut x = n
    for i in irange(0, 20) {
        let p = around(f, x)
        let k = f.ast.k.d[p]
        if k == N_ASSIGN() { return f.ast.a.d[p] == x }
        if (k != N_FIELD() && k != N_INDEX() && k != N_TUPAT()) || f.ast.a.d[p] != x { return false }
        x = p
    }
    return false
}

fn near_locals(mut f: Front, mut c: Check, name: int) {
    mut i = c.jn.n - 2
    mut left = 200
    while i >= 0 && left > 0 {
        let x = c.jn.d[i]
        if c.vis.d[x] != 0 && x != 0 { if f.lo.kind.d[c.vis.d[x]] != LK_ERROR() { near_try(f, name, x, 0, 0 - 1) } }
        i -= 2
        left -= 1
    }
}

// ---- what a reference is as a value --------------------------------------------------------------------------------
fn ck_ref(mut f: Front, mut c: Check, n: int, r: int, want: int) -> int {
    let k = rk(r)
    let x = rnum(r)
    if k == RK_DECL() { return ref_decl(f, c, n, x) }
    if k == RK_VARIANT() { return ref_variant(f, c, n, enum_want(f, variant_decl(x), n, want), variant_number(x), want) }
    if k == RK_TYPE() { return ref_type(f, c, n, x) }
    if k == RK_MODULE() { msg_module_value(f, c, n) }
    return typed(f, c, n, TY_ERR())
}

// The enum d with unknown arguments, or as it is wanted
fn enum_want(mut f: Front, d: int, n: int, want: int) -> int {
    if want != 0 {
        mut w = ty_head(f.ty, want)
        for i in irange(0, 8) {
            if f.ty.kind.d[w] == K_NOM() {
                if f.ty.a.d[w] == d { return w }
                if is_opt(f, w) || is_res(f, w) { w = nom_arg(f, w, 0) }
            }
        }
    }
    return enum_fresh(f, d, n)
}

// s in `x: Tensor<f32, s>` as a value: a parameter of the function has it
fn shape_word(mut f: Front, mut c: Check, n: int, t: int) -> int {
    let d = err_at(f, 202, n)
    tell_name(f, f.pa.name.d[f.ty.a.d[t]])
    say(f, " stands for the dimensions in types; the numbers are the `shape` of a tensor")
    let own = f.pa.own.d[f.ty.a.d[t]]
    let pars = info(f, own, I_PARAMS())
    for i in irange(0, tl_len(f.ty, pars)) {
        let p = ty_head(f.ty, tl_at(f.ty, pars, i))
        if is_nom(f, p, f.lang.d[LANG_TENSOR()]) && nom_arg(f, p, 1) == t {
            fix_node(f, d, n, 1)
            say_name(f, f.lo.name.d[info(f, own, I_LOCALS()) + i])
            say(f, ".shape")
            break
        }
    }
    return typed(f, c, n, TY_ERR())
}

fn ref_type(mut f: Front, mut c: Check, n: int, t: int) -> int {
    if t == TY_ERR() { return typed(f, c, n, TY_ERR()) }
    if f.ty.kind.d[t] == K_PAR() && f.ty.b.d[t] == PK_NUM() {
        if is_shape(f, t) { return shape_word(f, c, n, t) }
        return refer(f, c, n, ref_make(RK_TYPE(), t), TY_INT())
    }
    return refer(f, c, n, RK_TYPE(), ty_make(f.ty, K_META(), t, 0))
}

// Unknown type arguments for the generic parameters `pars`
fn args_fresh(mut f: Front, pars: int, n: int) -> int {
    if pars == 0 { return 0 }
    let xt = args_unknown(f, pars, f.ast.at.d[n])
    let own = f.pa.own.d[f.ty.a.d[tl_at(f.ty, pars, tl_len(f.ty, pars) - 1)]]
    args_defaults(f, own, pars, xt)
    return xt
}

// Record defaults only for the selected declaration. Method lookup
// supplies its own fresh variables after the receiver's type arguments.
fn args_defaults(mut f: Front, d: int, pars: int, xt: int) {
    if d <= 0 || info(f, d, I_GENS()) == 0 { return }
    let list = dec(f.ast, f.de.node.d[d], R_GENS())
    let count = list_len(f.ast, list)
    let skip = tl_len(f.ty, pars) - count
    if skip < 0 || tl_len(f.ty, xt) != skip + count { return }
    for i in irange(0, count) {
        if f.ast.c.d[list_at(f.ast, list, i)] != 0 {
            let value = generic_default(f, d, info(f, d, I_GENS()), i)
            ints_push(f.ix.defs, tl_at(f.ty, xt, skip + i))
            ints_push(f.ix.defs, ty_subst(f.ty, value, pars, xt))
        }
    }
}

fn ref_decl(mut f: Front, mut c: Check, n: int, d: int) -> int {
    let k = f.de.kind.d[d]
    f.ast.rf.d[n] = ref_make(RK_DECL(), d)
    if k == D_FN() {
        use_decl(f, c, d, n)
        let t = fn_type(f, d)
        let pars = fn_pars(f, d)
        if pars == 0 { return typed(f, c, n, t) }
        let xt = args_fresh(f, pars, n)
        f.ast.xt.d[n] = xt
        ints_push(c.us.insts, n)
        return typed(f, c, n, ty_subst(f.ty, t, pars, xt))
    }
    use_decl(f, c, d, n)
    let ct = const_type(f, c, d)
    if ct == TY_ERR() { return typed(f, c, n, ct) }
    if k == D_CONST() { return const_ref(f, c, n, d, ct) }
    return typed(f, c, n, ct)
}

// A constant without a written type whose value is a number is as flexible as the number itself: PI * r is an f32 when r is one
fn const_ref(mut f: Front, mut c: Check, n: int, d: int, ct: int) -> int {
    if !has_flag(f, d, DF_NUMBER()) { return typed(f, c, n, ct) }
    if ct == TY_F64() { return typed(f, c, n, fresh(f, VC_FLOAT(), n)) }
    ints_push(c.consts, n * 2)
    return typed(f, c, n, fresh(f, VC_INT(), n))
}

// Type of a constant or static; when its declaration says nothing, its value is checked now
fn const_type(mut f: Front, mut c: Check, d: int) -> int {
    sig(f, d)
    let t = info(f, d, I_RESULT())
    if t != 0 { return t }
    if has_flag(f, d, DF_BAD()) { return TY_ERR() }
    if f.de.state.d[d] >= 3 {
        circle(f, d)
        return TY_ERR()
    }
    const_first(f, c, d)
    return info(f, d, I_RESULT())
}

// The body names declaration d in node n (0 = it stands behind a conversion): its own body is needed as well
fn use_decl(mut f: Front, mut c: Check, d: int, n: int) {
    ints_push(c.us.edges, c.d)
    ints_push(c.us.edges, d)
    ints_push(c.us.edges, n)
    ints_push(c.us.edges, c.clo * 2 + b2i(c.contract != 0))
    if f.de.state.d[d] < 3 { ints_push(c.us.todo, d) }
}

// A variant as a value: the value itself, or the function that makes it
fn ref_variant(mut f: Front, mut c: Check, n: int, e: int, i: int, want: int) -> int {
    let d = f.ty.a.d[e]
    sig(f, d)
    f.ast.rf.d[n] = ref_make(RK_VARIANT(), i)
    let nf = variant_fields(f, d, i)
    if nf == 0 { return typed(f, c, n, e) }
    let w = kind_of(f, want_inner(f, want))
    if want != 0 && w != K_FN() && w != K_DFN() && w != K_VAR() {
        msg_variant_fields(f, c, n, d, i)
        return typed(f, c, n, e)
    }
    let base = f.ix.stk.n
    let first = f.de.pool.d[variant_rec(f, d, i) + VI_FIELDS()]
    for j in irange(0, nf) {
        let ft = field_type(f, e, d, first + j * FI_SIZE())
        ints_push(f.ix.stk, ft)
    }
    return typed(f, c, n, ty_make(f.ty, K_FN(), stk_list(f, base), e))
}

// The type of the field with record rec of a value of type t, whose declaration is d
fn field_type(mut f: Front, t: int, d: int, rec: int) -> int {
    let ft = f.de.pool.d[rec + FI_TYPE()]
    if (f.ty.flags.d[ft] & TF_PAR()) == 0 { return ft }
    return ty_subst(f.ty, ft, info(f, d, I_GENS()), f.ty.b.d[t])
}

// ---- paths ----------------------------------------------------------------------------------------------------------
// Does x name a module or a type? RK_MODULE, RK_TYPE with their numbers, 0 = it is a value (or unknown), -1 = reported
fn path_of(mut f: Front, mut c: Check, x: int) -> int {
    let k = f.ast.k.d[x]
    mut r = 0
    if k == N_NAME() {
        let name = f.ast.a.d[x]
        if c.vis.d[name] != 0 { return 0 }
        r = name_ref(f, c, x, name)
    }
    if k == N_FIELD() {
        // the leftmost name decides quickly in the usual case
        mut root = f.ast.a.d[x]
        while f.ast.k.d[root] == N_FIELD() { root = f.ast.a.d[root] }
        if f.ast.k.d[root] == N_NAME() {
            let v = c.vis.d[f.ast.a.d[root]]
            if v != 0 {
                if f.lo.kind.d[v] == LK_META() && root == f.ast.a.d[x] { return meta_path(f, c, x, v) }
                return 0
            }
        }
        let up = path_of(f, c, f.ast.a.d[x])
        if up <= 0 { return up }
        if rk(up) != RK_MODULE() { return 0 }
        let name2 = f.ast.b.d[x]
        r = mod_find(f, rnum(up), name2, c.module, f.ast.to.d[x] - f.nm.size.d[name2])
    }
    if k == N_INST() {
        meta_types(f, c, x)
        let t = type_path(f, x, ck_place(c))
        if t != 0 { r = ref_make(RK_TYPE(), t) }
    }
    if r <= 0 { return r }
    if rk(r) == RK_MODULE() {
        f.ast.rf.d[x] = r
        return r
    }
    if rk(r) != RK_TYPE() { return 0 }
    let ty = type_open(f, c, x, rnum(r))
    if f.ty.kind.d[ty] == K_PAR() && f.ty.b.d[ty] == PK_NUM() { return 0 }
    ref_type(f, c, x, ty)
    return ref_make(RK_TYPE(), ty)
}

// A generic type named without arguments: its own parameters become unknown
// The parameters of `type Image<P> = Tensor<P, [_, _]>` are open where the alias is used without them
fn alias_open(mut f: Front, t: int, at: int) -> int {
    if (f.ty.flags.d[t] & TF_PAR()) == 0 { return t }
    let p = first_par(f, t, 0)
    if p == 0 { return t }
    let own = f.pa.own.d[f.ty.a.d[p]]
    if own <= 0 { return t }
    if f.de.kind.d[own] != D_ALIAS() { return t }
    let pars = info(f, own, I_GENS())
    return ty_subst(f.ty, t, pars, open_type_args(f, own, at))
}
fn first_par(f: Front, ty: int, depth: int) -> int {
    let t = ty_head(f.ty, ty)
    let k = f.ty.kind.d[t]
    if k == K_PAR() { return t }
    if (f.ty.flags.d[t] & TF_PAR()) == 0 || depth > 20 { return 0 }
    mut list = 0
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() { list = f.ty.b.d[t] }
    if k == K_TUPLE() || k == K_DIMS() || k == K_FN() || k == K_DFN() { list = f.ty.a.d[t] }
    for i in irange(0, tl_len(f.ty, list)) {
        let p = first_par(f, tl_at(f.ty, list, i), depth + 1)
        if p != 0 { return p }
    }
    if list != 0 && k != K_FN() && k != K_DFN() { return 0 }
    if k == K_FN() || k == K_DFN() { return first_par(f, f.ty.b.d[t], depth + 1) }
    return first_par(f, f.ty.a.d[t], depth + 1)
}

fn type_open(mut f: Front, mut c: Check, x: int, t: int) -> int {
    let k = f.ty.kind.d[t]
    if k != K_NOM() && k != K_TRAIT() { return t }
    let d = f.ty.a.d[t]
    let pars = info(f, d, I_GENS())
    if f.ty.b.d[t] == 0 { return t }
    if f.ty.b.d[t] != pars { return alias_open(f, t, f.ast.at.d[x]) }
    // Inside of its own impl the name without arguments means Self
    if k == K_NOM() && c.selfty == t { return t }
    return ty_make(f.ty, k, d, args_fresh(f, pars, x))
}

// A bare name that is not a variable, as path_find sees it
fn name_ref(mut f: Front, mut c: Check, n: int, name: int) -> int {
    if c.d > 0 {
        let g = generic_find(f, c.d, name)
        if g != 0 { return ref_make(RK_TYPE(), g) }
    }
    if name == NM_SELFTYPE() { return ref_make(RK_TYPE(), self_or_error(f, c, n)) }
    // In front of a dot a name that other modules of the library or the package use for functions is the module of this name
    if tab_first(f.ix.tab, KT_MODULE(c.module), name) < 0 {
        let front = module_find(f, c.module, name, f.ast.at.d[n])
        if front >= 0 { return ref_make(RK_MODULE(), front) }
    }
    let r = name_find(f, c.module, name, f.ast.at.d[n])
    if r == 0 {
        let special = name_special(f, c, n, name)
        if special != 0 { return special }
    }
    if r != 0 && !(rk(r) == RK_DECL() && f.de.kind.d[rnum(r)] == D_FN()) { return r }
    // The name of a function in front of a dot can only be a module of the same name
    let node = module_find(f, c.module, name, f.ast.at.d[n])
    if node >= 0 { return ref_make(RK_MODULE(), node) }
    return r
}

// Types that no declaration makes: f32x4 and Ptr, 0 = the name is none
fn name_special(mut f: Front, mut c: Check, n: int, name: int) -> int {
    if name == word(f, WR_PTR()) { return ref_make(RK_TYPE(), ty_make(f.ty, K_PTR(), fresh(f, VC_ANY(), n), 0)) }
    let size = f.nm.size.d[name]
    if size < 4 || size > 8 { return 0 }
    let last = f.nm.text.d[f.nm.start.d[name] + size - 1]
    if last < 48 || last > 57 { return 0 }
    let t = type_lanes(f, name)
    if t == 0 { return 0 }
    return ref_make(RK_TYPE(), t)
}

fn name_at(f: Front, n: int) -> int {
    if f.ast.k.d[n] == N_FIELD() && f.ast.d.d[n] == 1 { return f.ast.at.d[n] }
    return f.ast.to.d[n] - f.nm.size.d[f.ast.b.d[n]]
}

fn ck_field(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let x = f.ast.a.d[n]
    let name = f.ast.b.d[n]
    if x == 0 || name == 0 { return field_alone(f, c, n, name, want) }
    let p = path_of(f, c, x)
    if p < 0 { return typed(f, c, n, TY_ERR()) }
    if p > 0 {
        if rk(p) == RK_TYPE() { return type_member(f, c, n, rnum(p), name, want) }
        let r = mod_find(f, rnum(p), name, c.module, name_at(f, n))
        if r == 0 { return msg_no_member_mod(f, c, n, rnum(p), name) }
        return ck_ref(f, c, n, r, want)
    }
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    if t == TY_ERR() || t == TY_NEVER() { return typed(f, c, n, t) }
    return field_of(f, c, n, x, t, name, want)
}

// .name without anything in front of the dot: the variant of the enum that is wanted
fn field_alone(mut f: Front, mut c: Check, n: int, name: int, want: int) -> int {
    if name != 0 && want != 0 {
        let w = want_inner(f, want)
        if f.ty.kind.d[w] == K_NOM() {
            let i = variant_like(f, f.ty.a.d[w], name)
            if i >= 0 { return variant_spelled(f, c, n, w, i) }
        }
    }
    if name != 0 { msg_dot_name(f, c, n, name) }
    return typed(f, c, n, TY_ERR())
}

// The variant of enum d whose name has the same letters, whatever their case; -1 = none
fn variant_like(mut f: Front, d: int, name: int) -> int {
    if f.de.kind.d[d] != D_ENUM() { return 0 - 1 }
    sig(f, d)
    for i in irange(0, info(f, d, I_NFIELDS())) { if same_letters(f, f.de.pool.d[variant_rec(f, d, i) + VI_NAME()], name) { return i } }
    return 0 - 1
}

fn small(x: int) -> int {
    if x >= 65 && x <= 90 { return x + 32 }
    return x
}

fn same_letters(f: Front, a: int, b: int) -> bool {
    let sa = f.nm.start.d[a]
    let sb = f.nm.start.d[b]
    mut i = 0
    mut j = 0
    let na = f.nm.size.d[a]
    let nb = f.nm.size.d[b]
    while true {
        while i < na && f.nm.text.d[sa + i] == 95 { i += 1 }
        while j < nb && (f.nm.text.d[sb + j] == 95 || f.nm.text.d[sb + j] == 45) { j += 1 }
        if i >= na || j >= nb { return i >= na && j >= nb }
        if small(f.nm.text.d[sa + i]) != small(f.nm.text.d[sb + j]) { return false }
        i += 1
        j += 1
    }
    return false
}

// "gpu" or .gpu where the enum has a variant Gpu: the name is meant
fn variant_spelled(mut f: Front, mut c: Check, n: int, e: int, i: int) -> int {
    let d = f.ty.a.d[e]
    let x = err(f, 205, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "a choice of ")
    tell_name(f, f.de.name.d[d])
    say(f, " is written with its name")
    why(f, x, decl_at(f, d))
    say(f, "the enum is declared here")
    fix(f, x, f.ast.at.d[n], f.ast.to.d[n], 1)
    say_name(f, f.de.pool.d[variant_rec(f, d, i) + VI_NAME()])
    f.ast.rf.d[n] = ref_make(RK_VARIANT(), i)
    return typed(f, c, n, e)
}

// ---- T.name ------------------------------------------------------------------------------------------------------------
// A member of a type as a value: a constant, a variant, a function
fn type_member(mut f: Front, mut c: Check, n: int, t: int, name: int, want: int) -> int {
    if t == TY_ERR() { return typed(f, c, n, t) }
    if f.ty.kind.d[t] == K_NOM() {
        let d = f.ty.a.d[t]
        if f.de.kind.d[d] == D_ENUM() {
            let i = variant_find(f, d, name)
            if i >= 0 { return ref_variant(f, c, n, enum_same(f, t, want), i, want) }
        }
    }
    let count = member_of(f, c, t, name, n)
    if count == 1 {
        let g = c.us.got.d[0]
        let xt = c.us.got.d[1]
        // int.max: the constant is written with capitals
        if f.de.kind.d[g] == D_FN() && t >= TY_I8() && t <= TY_F64() && (name == NM_MAX() || name == NM_MIN()) { return type_limit(f, c, n, t, name) }
        return ref_member(f, c, n, g, xt)
    }
    if count > 1 { return msg_ambiguous(f, c, n, t, name) }
    if name == c.nm.d[CN_NAME()] { return refer(f, c, n, ref_make(RK_BUILTIN(), B_TYPE_NAME()), TY_STR()) }
    if name_is(f.nm, name, "qualified_name") { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_QUALIFIED_NAME()), TY_STR()) }
    if name == c.nm.d[CN_DOC()] { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_TYPE_DOC()), TY_STR()) }
    if name == NM_MAX() || name == NM_MIN() { if t >= TY_I8() && t <= TY_F64() { return type_limit(f, c, n, t, name) } }
    let q = meta_question(c, name)
    if q != 0 { return refer(f, c, n, ref_make(RK_BUILTIN(), q), TY_BOOL()) }
    return msg_no_static(f, c, n, t, name)
}

// t with the arguments of the wanted type when both are the same enum
fn enum_same(mut f: Front, t: int, want: int) -> int {
    if want == 0 || (f.ty.flags.d[t] & TF_VAR()) == 0 { return t }
    mut w = ty_head(f.ty, want)
    for i in irange(0, 8) {
        if f.ty.kind.d[w] == K_NOM() {
            if f.ty.a.d[w] == f.ty.a.d[t] { if unify(f, t, w) { return w } ; return t }
            if is_opt(f, w) || is_res(f, w) { w = nom_arg(f, w, 0) }
        }
    }
    return t
}

// Functions and constants called `name` of type t: how many; the triples are in c.us.got
fn member_of(mut f: Front, mut c: Check, t: int, name: int, n: int) -> int {
    f.ix.at = f.ast.at.d[n]
    return assoc_find(f, t, name, c.us.got)
}

fn ref_member(mut f: Front, mut c: Check, n: int, g: int, xt: int) -> int {
    f.ast.rf.d[n] = ref_make(RK_DECL(), g)
    f.ast.xt.d[n] = xt
    use_decl(f, c, g, n)
    if xt != 0 { ints_push(c.us.insts, n) }
    if f.de.kind.d[g] == D_FN() {
        let pars = fn_pars(f, g)
        args_defaults(f, g, pars, xt)
        return typed(f, c, n, ty_subst(f.ty, fn_type(f, g), pars, xt))
    }
    let ct = const_type(f, c, g)
    if ct == TY_ERR() { return typed(f, c, n, ct) }
    if xt == 0 { return const_ref(f, c, n, g, ct) }
    return typed(f, c, n, ty_subst(f.ty, ct, fn_pars(f, g), xt))
}

fn type_limit(mut f: Front, mut c: Check, n: int, t: int, name: int) -> int {
    let x = err(f, 205, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "the limits of a number type are constants, written with capitals")
    fix(f, x, name_at(f, n), f.ast.to.d[n], 1)
    if name == NM_MAX() { say(f, "MAX") } else { say(f, "MIN") }
    return typed(f, c, n, t)
}

// ---- value.name -----------------------------------------------------------------------------------------------------------
// May code of this body look at field record r of declaration d?
fn field_near(f: Front, c: Check, d: int, r: int) -> bool {
    // The parts of a variant are as visible as the enum
    if f.de.kind.d[d] == D_ENUM() || pkg_of(f, d) == f.ix.mpkg.d[c.module] { return true }
    return f.ast.d.d[f.de.pool.d[r + FI_NODE()]] == 1
}

fn field_of(mut f: Front, mut c: Check, n: int, x: int, t: int, name: int, want: int) -> int {
    let k = f.ty.kind.d[t]
    if k == K_NOM() {
        let d = f.ty.a.d[t]
        if f.de.kind.d[d] == D_STRUCT() {
            sig(f, d)
            let i = field_find(f, d, name)
            if i >= 0 {
                let r = field_rec(f, d, i)
                if field_near(f, c, d, r) {
                    if name_is(f.nm, name, "status") { note_status(f, c, n, d) }
                    let ft = ty_head(f.ty, field_type(f, t, d, r))
                    return refer(f, c, n, ref_make(RK_FIELD(), i), ft)
                }
            }
            if d == f.lang.d[LANG_SOA()] {
                let col = soa_column(f, c, n, t, name)
                if col != 0 { return col }
            }
        }
    }
    if k == K_MUT() { return field_of(f, c, n, x, ty_head(f.ty, f.ty.a.d[t]), name, want) }
    if k == K_META() { return meta_field(f, c, n, x, t, name) }
    // i.len of an index variable or a dimension is how many values it has
    if t == TY_INT() && name == NM_LEN() && f.ast.k.d[x] == N_NAME() {
        let r1 = f.ast.rf.d[x]
        mut extent = rk(r1) == RK_TYPE()
        if rk(r1) == RK_LOCAL() { extent = f.lo.kind.d[rnum(r1)] == LK_INDEX() }
        if extent { return refer(f, c, n, RK_FIELD(), TY_INT()) }
    }
    return field_else(f, c, n, x, t, name, want)
}

// ps.pos of a Soa<Particle>: the column as a run
fn soa_column(mut f: Front, mut c: Check, n: int, t: int, name: int) -> int {
    let e = nom_arg(f, t, 0)
    if f.ty.kind.d[e] != K_NOM() { return 0 }
    let d = f.ty.a.d[e]
    if f.de.kind.d[d] != D_STRUCT() { return 0 }
    sig(f, d)
    let i = field_find(f, d, name)
    if i < 0 { return 0 }
    let r = field_rec(f, d, i)
    if !field_near(f, c, d, r) { msg_hidden(f, c, n, d, r) ; return typed(f, c, n, TY_ERR()) }
    let u = ty_head(f.ty, field_type(f, e, d, r))
    // The columns of a structure inside are a Soa too: ps.pos.x
    if f.ty.kind.d[u] == K_NOM() {
        if f.de.kind.d[f.ty.a.d[u]] == D_STRUCT() { return refer(f, c, n, ref_make(RK_FIELD(), i), ty_make(f.ty, K_NOM(), f.lang.d[LANG_SOA()], tl_one(f.ty, u))) }
        if f.de.kind.d[f.ty.a.d[u]] != D_ENUM() || is_opt(f, u) || is_res(f, u) { return 0 }
    } else { if f.ty.kind.d[u] == K_TUPLE() || f.ty.kind.d[u] == K_ARR() { return 0 } }
    return refer(f, c, n, ref_make(RK_FIELD(), i), ty_run(f.ty, u))
}

// The value has no such field that may be seen: a method without its parentheses, a module with the name of the variable, a mistake
fn field_else(mut f: Front, mut c: Check, n: int, x: int, t: int, name: int, want: int) -> int {
    let m = module_behind(f, c, x, name)
    if m > 0 { return ck_ref(f, c, n, m, want) }
    if var_class(f, t) >= 0 {
        let known = var_settle(f, c, x, t, want)
        if known == 0 { return msg_unknown_member(f, c, n, x, name) }
        return field_of(f, c, n, x, known, name, want)
    }
    let size = length_name(f, c, n, t, name)
    if size != 0 {
        // xs.length, xs.count, xs.len without parentheses
        let e = err(f, 205, name_at(f, n), f.ast.to.d[n])
        say(f, "the number of elements is `")
        say_name(f, size)
        say(f, "()`")
        fix(f, e, name_at(f, n), f.ast.to.d[n], 1)
        say_name(f, size)
        say(f, "()")
        return typed(f, c, n, TY_INT())
    }
    f.ix.at = f.ast.at.d[n]
    let count = method_find(f, t, name, c.us.got)
    if count >= 1 {
        let g = c.us.got.d[0]
        let xt = c.us.got.d[1]
        if f.de.kind.d[g] != D_FN() { return ref_member(f, c, n, g, xt) }
        return method_bare(f, c, n, g, xt)
    }
    return msg_no_field(f, c, n, x, t, name)
}

// x.len where a method is meant: with () behind it when it needs no arguments
fn method_bare(mut f: Front, mut c: Check, n: int, g: int, xt: int) -> int {
    sig(f, g)
    mut need = 0
    for i in irange(1, info(f, g, I_NPAR())) { if f.ast.c.d[param_node(f, g, i)] == 0 { need += 1 } }
    let d = err(f, 205, name_at(f, n), f.ast.to.d[n])
    tell_name(f, f.ast.b.d[n])
    if need == 0 { say(f, " is a method: it is called with ()") } else { say(f, " is a method and needs its arguments") }
    why(f, d, decl_at(f, g))
    say_decl(f, g)
    fix(f, d, f.ast.to.d[n], f.ast.to.d[n], b2i(need == 0))
    if need == 0 { say(f, "()") } else { say(f, "(") ; say_params(f, g, 1) ; say(f, ")") }
    return typed(f, c, n, ty_subst(f.ty, info(f, g, I_RESULT()), fn_pars(f, g), xt))
}

// x is a variable that hides a module of the same name, and the variable lacks this member: the thing in the module, or 0
fn module_behind(mut f: Front, mut c: Check, x: int, name: int) -> int {
    if f.ast.k.d[x] != N_NAME() || rk(f.ast.rf.d[x]) != RK_LOCAL() { return 0 }
    let node = module_find(f, c.module, f.ast.a.d[x], f.ast.at.d[x])
    if node < 0 { return 0 }
    let mark = diags_mark(f)
    let r = mod_find(f, node, name, c.module, f.ast.at.d[x])
    if r <= 0 { diags_drop(f, mark) ; return 0 }
    var_unread(c, rnum(f.ast.rf.d[x]))
    f.ast.rf.d[x] = ref_make(RK_MODULE(), node)
    f.ast.ty.d[x] = TY_UNIT()
    return r
}

// A member of a value whose type is still a variable: constants become int or f64, others take their default.
// 0 = nothing is known
fn var_settle(mut f: Front, mut c: Check, x: int, t: int, want: int) -> int {
    let class = var_class(f, t)
    if class == VC_INT() {
        let w = want_inner(f, want)
        if is_float_ty(w) && const_expr(f, x) { var_bind(f, t, w) ; return w }
        var_bind(f, t, TY_INT())
        return TY_INT()
    }
    if class == VC_FLOAT() {
        mut u = want_inner(f, want)
        if u != TY_F32() { u = TY_F64() }
        var_bind(f, t, u)
        return u
    }
    mut i = 0
    while i < f.ix.defs.n {
        if ty_head(f.ty, f.ix.defs.d[i]) == t {
            let to = f.ix.defs.d[i + 1]
            if ty_head(f.ty, to) != t && unify(f, t, to) { return ty_head(f.ty, t) }
        }
        i += 2
    }
    return 0
}

// ---- t.0 -------------------------------------------------------------------------------------------------------------------
fn ck_tupat(mut f: Front, mut c: Check, n: int) -> int {
    let x = f.ast.a.d[n]
    let i = f.ast.b.d[n]
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    if t == TY_ERR() || t == TY_NEVER() { return typed(f, c, n, t) }
    return tupat_of(f, c, n, t, i)
}

fn tupat_of(mut f: Front, mut c: Check, n: int, t: int, i: int) -> int {
    let k = f.ty.kind.d[t]
    if k == K_TUPLE() {
        if i < tl_len(f.ty, f.ty.a.d[t]) { return refer(f, c, n, ref_make(RK_FIELD(), i), ty_head(f.ty, tl_at(f.ty, f.ty.a.d[t], i))) }
    }
    if k == K_NOM() {
        let d = f.ty.a.d[t]
        if f.de.kind.d[d] == D_STRUCT() {
            sig(f, d)
            if i < info(f, d, I_NFIELDS()) {
                let r = field_rec(f, d, i)
                if f.de.pool.d[r + FI_NAME()] == 0 { return refer(f, c, n, ref_make(RK_FIELD(), i), ty_head(f.ty, field_type(f, t, d, r))) }
            }
        }
    }
    if k == K_MUT() { return tupat_of(f, c, n, ty_head(f.ty, f.ty.a.d[t]), i) }
    return msg_no_place(f, c, n, t, i)
}

// f<int>, List<int> as a value
fn ck_inst(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let p = path_of(f, c, n)
    if p < 0 { return typed(f, c, n, TY_ERR()) }
    if p > 0 { return f.ast.ty.d[n] }
    let x = f.ast.a.d[n]
    let t = check_hint(f, c, x, want)
    if t == TY_ERR() { return typed(f, c, n, t) }
    let r = f.ast.rf.d[x]
    if rk(r) == RK_DECL() {
        let d = rnum(r)
        if f.de.kind.d[d] == D_FN() {
            let given = args_written(f, c, n, d, f.ast.xt.d[x])
            f.ast.xt.d[n] = given
            f.ast.rf.d[n] = r
            ints_push(c.us.insts, n)
            return typed(f, c, n, ty_full(f.ty, t))
        }
    }
    return msg_no_generics(f, c, n)
}

// The types written in f<int, str> for the own parameters of function d. xt: arguments that exist already; the same list comes back
fn args_written(mut f: Front, mut c: Check, n: int, d: int, xt: int) -> int {
    let list = f.ast.b.d[n]
    mut mine = info(f, d, I_GENS())
    // Ptr.empty<T>(): the function has no parameters of its own, those of its type are meant
    if mine == 0 { mine = fn_pars(f, d) }
    let count = tl_len(f.ty, mine)
    let given = list_len(f.ast, list)
    let skip = tl_len(f.ty, xt) - count
    if given > count || skip < 0 {
        args_wrong(f, n, d, given, count)
        return xt
    }
    meta_types(f, c, n)
    for i in irange(0, given) {
        let t = arg_node(f, list_at(f.ast, list, i), c.d, tl_at(f.ty, mine, i))
        if t != TY_ERR() { unify(f, tl_at(f.ty, xt, skip + i), t) }
    }
    return xt
}
