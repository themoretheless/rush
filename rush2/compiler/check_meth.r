// Methods, bounds of type arguments, operators that come from traits.

// obj.name(...): fld is the N_FIELD, objt the type of the receiver, which is checked already
fn call_method(mut f: Front, mut c: Check, n: int, fld: int, obj: int, objt: int, want: int) -> int {
    let name = f.ast.b.d[fld]
    mut t = ty_head(f.ty, objt)
    if t == TY_ERR() || t == TY_NEVER() { args_any(f, c, n) ; return typed(f, c, n, t) }
    if f.ty.kind.d[t] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[t]) }
    if f.ty.kind.d[t] == K_META() { return meta_call(f, c, n, fld, obj, t, name) }
    if is_partial(f, t) { if partial_knows(f, c, name, list_len(f.ast, f.ast.b.d[n])) { return partial_call(f, c, n, fld, obj, t, name) } }
    if var_class(f, t) == VC_FLOAT() { float_meets(f, c, n, t) ; t = ty_head(f.ty, t) }
    if var_class(f, t) >= 0 {
        let known = var_settle(f, c, obj, t, want)
        if known == 0 { msg_unknown_member(f, c, fld, obj, name) ; return call_bad(f, c, n) }
        t = known
    }
    f.ix.at = f.ast.at.d[fld]
    if list_len(f.ast, f.ast.b.d[n]) == 1 {
        let keyed = by_key(f, name, f.ast.b.d[n], 0)
        if keyed != 0 && method_find(f, t, keyed, c.us.got) > 0 {
            let a = list_at(f.ast, f.ast.b.d[n], 0)
            let d0 = err(f, 205, name_at(f, fld), f.ast.to.d[n])
            say(f, "with a key it is ")
            tell_name(f, keyed)
            fix(f, d0, name_at(f, fld), f.ast.to.d[n], 1)
            say_name(f, keyed)
            say(f, "(")
            say_node(f, f.ast.a.d[a])
            say(f, ")")
            f.ast.b.d[a] = 0
            f.ast.b.d[fld] = keyed
            return call_method(f, c, n, fld, obj, objt, want)
        }
    }
    mut count = method_find(f, t, name, c.us.got)
    // xs[1..3].fill(0): a part of something that may be changed
    let part = f.ty.kind.d[t] == K_RUN() && f.ast.k.d[obj] == N_INDEX()
    if count == 0 && part {
        if may_change(f, c, obj) {
            let lent = ty_make(f.ty, K_MRUN(), f.ty.a.d[t], 0)
            count = method_find(f, lent, name, c.us.got)
            if count > 0 { t = lent }
        }
    }
    if count == 0 { return method_else(f, c, n, fld, obj, t, name, want) }
    if count == 1 && (part || f.ty.kind.d[t] != K_RUN()) { if elem_of(f, t) != 0 { both_parts(f, c, obj, t, name) } }
    return call_found(f, c, n, fld, obj, t, count, want)
}

// Direct calls and conversion to callbacks use the same receiver kinds.
fn call_receiver(k: int) -> bool { return k == K_NOM() || k == K_PAR() || k == K_DYN() }

// A callable value explicitly supplies a method named call. Keep the
// already checked receiver, including its evaluation order, place and type.
// Do not look through optional values, take a spelling repair or call a
// static function as if it were a method.
fn call_object(mut f: Front, mut c: Check, n: int, obj: int, t: int, want: int) -> int {
    if !call_receiver(f.ty.kind.d[t]) { return 0 - 1 }
    let name = name_of_str(f.nm, "call")
    f.ix.at = f.ast.at.d[obj]
    let count = method_find(f, t, name, c.us.got)
    if count == 0 { return 0 - 1 }
    if count == 1 {
        let d = c.us.got.d[0]
        if f.de.kind.d[d] != D_FN() { return 0 - 1 }
        sig(f, d)
        if !has_self(f, d) { return 0 - 1 }
    }
    let fld = node4(f.ast, N_FIELD(), f.ast.at.d[obj], f.ast.to.d[obj], obj, name, 0, 1)
    // Keep an explicit layer<T>(x) attached to the selected method.
    // Dropping the instantiation would silently infer another T.
    let callee = f.ast.a.d[n]
    if f.ast.k.d[callee] == N_INST() { f.ast.a.d[callee] = fld }
    else { f.ast.a.d[n] = fld }
    f.ast.c.d[n] = 0
    return call_found(f, c, n, fld, obj, t, count, want)
}

// The same resolution rules apply to obj.call(args) and obj(args).
fn call_found(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, count: int, want: int) -> int {
    let name = f.ast.b.d[fld]
    let d = c.us.got.d[0]
    let xt = c.us.got.d[1]
    let cv = c.us.got.d[2]
    if count > 1 { msg_ambiguous(f, c, fld, t, name) ; return call_bad(f, c, n) }
    if f.de.kind.d[d] != D_FN() { return call_value(f, c, n, fld, ty_head(f.ty, ref_member(f, c, fld, d, xt)), want) }
    sig(f, d)
    if !has_self(f, d) { return call_unbound(f, c, n, fld, obj, t, d, xt) }
    if n == c.us.needless && name == c.nm.d[CN_ITER()] && list_len(f.ast, f.ast.b.d[n]) == 0 {
        // The method behind it and the loop ask for the elements themselves
        if pkg_of(f, d) == 1 && f.ix.mpkg.d[c.module] != 1 { return method_dropped(f, c, n, fld, obj, t, name, 1) }
    }
    if list_len(f.ast, f.ast.b.d[n]) != info(f, d, I_NPAR()) - 1 {
        let special = method_special(f, c, n, fld, obj, t, d, want)
        if special >= 0 {
            // Nobody asks what the unknowns of the method that was not meant are
            for q in irange(0, tl_len(f.ty, xt)) { let u0 = ty_head(f.ty, tl_at(f.ty, xt, q)) ; if f.ty.kind.d[u0] == K_VAR() { if f.ty.vclass.d[f.ty.a.d[u0]] == VC_ANY() { f.ty.vat.d[f.ty.a.d[u0]] = 0 - 1 } } }
            return special
        }
    }
    let gi = f.ast.a.d[n]
    if f.ast.k.d[gi] == N_INST() { args_written(f, c, gi, d, xt) }
    let changes = param_mut(f, d, 0)
    if changes { receiver_place(f, c, obj) }
    if cv != 0 { receiver_cv(f, c, obj, t, xt, cv, changes) }
    f.ast.rf.d[n] = ref_make(RK_METHOD(), d)
    f.ast.rf.d[fld] = ref_make(RK_METHOD(), d)
    f.ast.ty.d[fld] = TY_UNIT()
    let r = call_fn(f, c, n, d, xt, obj, want)
    if changes { place_lent(f, c, obj, n, r != TY_UNIT()) }
    return r
}

// xs.split(k), xs.get_two(i, j) on a place that may be changed: the version for `mut [T]` gives two parts to write to
fn both_parts(mut f: Front, mut c: Check, obj: int, t: int, name: int) {
    let run = ty_make(f.ty, K_MRUN(), elem_of(f, t), 0)
    let e = tab_first(f.ix.tab, KT_METHOD(head_of(f, run)), name)
    if e < 0 { return }
    let g = f.ix.tab.val.d[e]
    if f.de.kind.d[g] != D_FN() { return }
    sig(f, g)
    if f.ty.kind.d[ty_head(f.ty, info(f, g, I_RESULT()))] != K_TUPLE() || !param_mut(f, g, 0) { return }
    if !may_change(f, c, obj) { return }
    let a = c.us.got.d[0]
    let b = c.us.got.d[1]
    let cv = c.us.got.d[2]
    if method_find(f, run, name, c.us.got) == 1 {
        if c.us.got.d[0] == g {
            c.us.got.d[2] = CV_FREEZE()
            if f.ty.kind.d[t] == K_MRUN() || f.ty.kind.d[t] == K_RUN() { c.us.got.d[2] = 0 }
            return
        }
    }
    c.us.got.n = 0
    ints_push(c.us.got, a)
    ints_push(c.us.got, b)
    ints_push(c.us.got, cv)
}

// Is x a path below a variable that may be changed? Nothing is reported
fn may_change(f: Front, c: Check, x: int) -> bool {
    mut p = x
    while f.ast.k.d[p] == N_FIELD() || f.ast.k.d[p] == N_INDEX() || f.ast.k.d[p] == N_TUPAT() {
        if f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[p])] == K_MRUN() { return true }
        p = f.ast.a.d[p]
    }
    if f.ast.k.d[p] != N_NAME() || rk(f.ast.rf.d[p]) != RK_LOCAL() { return false }
    let v = rnum(f.ast.rf.d[p])
    let k = f.ty.kind.d[ty_head(f.ty, f.lo.ty.d[v])]
    return f.lo.mu.d[v] != 0 || k == K_MRUN() || k == K_MUT()
}

// The method changes its receiver: is it a place that may be changed? A value without a name will do as well
fn receiver_place(mut f: Front, mut c: Check, obj: int) {
    if c.contract != 0 && c.clo == 0 { clause_changes(f, obj) }
    if place_like(f, obj) || kind_of(f, f.ast.ty.d[obj]) == K_MUT() { place_walk(f, c, obj, PL_SELF()) }
}

// What happens to the receiver before the method sees it: first perhaps a view (String to str, List to a run), then iter()
fn receiver_cv(mut f: Front, mut c: Check, obj: int, t: int, xt: int, cv: int, changes: bool) {
    mut left = cv
    // mut xs.chunks(n) has lent the run already
    if (left & 255) == CV_FREEZE() && f.ast.cv.d[obj] != 0 { left = left >> 8 }
    if left == CV_FREEZE() {
        let e = elem_of(f, t)
        mut to = TY_STR()
        if e != 0 { if changes { to = ty_make(f.ty, K_MRUN(), e, 0) } else { to = ty_run(f.ty, e) } }
        cv_set(f, c, obj, left, to)
        return
    }
    // Self of the method is what the conversions give
    if left != 0 && xt != 0 { cv_set(f, c, obj, left, ty_head(f.ty, tl_at(f.ty, xt, 0))) }
}

// x.new(): the function belongs to the type, not to a value
fn call_unbound(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, d: int, xt: int) -> int {
    let x = err(f, 205, name_at(f, fld), f.ast.to.d[fld])
    tell_name(f, f.de.name.d[d])
    say(f, " belongs to the type and has no `self`")
    why(f, x, decl_at(f, d))
    say_decl(f, d)
    fix(f, x, f.ast.at.d[obj], f.ast.to.d[obj], 0)
    say_ty(f, t)
    f.ast.rf.d[n] = ref_make(RK_DECL(), d)
    return call_fn(f, c, n, d, xt, 0, 0)
}

// ---- bounds --------------------------------------------------------------------------------------------------------------------------------------
// A bound with unknown arguments (I: Iter<T>) tells them as soon as its type is known; closures need that before they are read
fn bounds_early(mut f: Front, mut c: Check, n: int, pars: int, xt: int) {
    for i in irange(0, tl_len(f.ty, pars)) {
        let bs = f.pa.bounds.d[f.ty.a.d[tl_at(f.ty, pars, i)]]
        for j in irange(0, tl_len(f.ty, bs)) {
            let b = ty_full(f.ty, ty_subst(f.ty, tl_at(f.ty, bs, j), pars, xt))
            if (f.ty.flags.d[b] & TF_VAR()) != 0 {
                let a = ty_head(f.ty, tl_at(f.ty, xt, i))
                if f.ty.kind.d[a] != K_VAR() && a != TY_ERR() {
                    f.ix.at = f.ast.at.d[n]
                    bound_ok(f, a, b)
                }
            }
        }
    }
}

// Every type argument has the traits of its parameter: now, or at the end when it is not known yet
fn bounds_wait(mut f: Front, mut c: Check, n: int, pars: int, xt: int) -> bool {
    mut good = true
    for i in irange(0, tl_len(f.ty, pars)) {
        let bs = f.pa.bounds.d[f.ty.a.d[tl_at(f.ty, pars, i)]]
        for j in irange(0, tl_len(f.ty, bs)) {
            let b = ty_subst(f.ty, tl_at(f.ty, bs, j), pars, xt)
            let td = f.ty.a.d[b]
            if td == f.lang.d[LANG_GATHER()] && td != 0 { gather_default(f, tl_at(f.ty, xt, i), b) }
            if !bound_test(f, c, n, tl_at(f.ty, xt, i), b) { good = false }
        }
    }
    return good
}

// collect() without a wish makes a List
fn gather_default(mut f: Front, t: int, b: int) {
    let h = ty_head(f.ty, t)
    if var_class(f, h) != VC_ANY() || tl_len(f.ty, f.ty.b.d[b]) != 1 { return }
    ints_push(f.ix.defs, h)
    ints_push(f.ix.defs, nom1(f, LANG_LIST(), tl_at(f.ty, f.ty.b.d[b], 0)))
}

fn where_wait(mut f: Front, mut c: Check, n: int, d: int, pars: int, xt: int) -> bool {
    mut x = d
    mut good = true
    for round in irange(0, 2) {
        let list = info(f, x, I_BOUNDS())
        if list != 0 {
            for i in irange(0, f.de.pool.d[list]) {
                let t = ty_subst(f.ty, f.de.pool.d[list + 1 + i * 2], pars, xt)
                if !bound_test(f, c, n, t, ty_subst(f.ty, f.de.pool.d[list + 2 + i * 2], pars, xt)) { good = false }
            }
        }
        x = f.de.own.d[d]
        if x == 0 { return good }
        if f.de.kind.d[x] != D_IMPL() { return good }
    }
    return good
}

// False: type t has not the trait b; it is reported, and what the trait would have told about other types stays unknown for good
fn bound_test(mut f: Front, mut c: Check, n: int, t: int, b: int) -> bool {
    let h = ty_head(f.ty, t)
    if h == TY_ERR() || h == TY_NEVER() { return true }
    if f.ty.kind.d[h] == K_VAR() {
        ints_push(c.wait, n)
        ints_push(c.wait, h)
        ints_push(c.wait, b)
        ints_push(c.wait, WHY_BOUND())
        ints_push(c.wait, 0)
        return true
    }
    f.ix.at = f.ast.at.d[n]
    let full = ty_full(f.ty, b)
    if bound_ok(f, h, full) { return true }
    msg_bound(f, c, n, h, full)
    let args = f.ty.b.d[full]
    for i in irange(0, tl_len(f.ty, args)) { vars_error(f, tl_at(f.ty, args, i)) }
    return false
}

// Is T one of the number traits, so that T(x) converts?
fn number_bound(mut f: Front, t: int) -> bool { return par_number(f, t, VC_ANY()) }

// ---- operators of traits ---------------------------------------------------------------------------------------------------------------------------
fn op_trait(op: int) -> int {
    if op == OP_ADD() { return LANG_ADD() }
    if op == OP_SUB() { return LANG_SUB() }
    if op == OP_MUL() { return LANG_MUL() }
    if op == OP_DIV() { return LANG_DIV() }
    if op == OP_REM() { return LANG_REM() }
    if op == OP_NEG() { return LANG_NEG() }
    return 0
}

fn op_function(mut f: Front, td: int) -> int {
    let list = info(f, td, I_MEMBERS())
    if list == 0 { return 0 }
    let g = f.de.pool.d[list + 1]
    sig(f, g)
    return g
}

// Unknowns that were made for nothing do not count as unknown types
fn vars_drop(mut f: Front, args: int, from: int) {
    for i in irange(from, tl_len(f.ty, args)) {
        let t = ty_head(f.ty, tl_at(f.ty, args, i))
        if f.ty.kind.d[t] == K_VAR() { var_error(f.ty, t) }
    }
}

// Has t the operator with `first` on the right side (0 = any)? The arguments of the trait, 0 = no
fn op_args(mut f: Front, n: int, td: int, t: int, first: int) -> int {
    let count = tl_len(f.ty, info(f, td, I_GENS()))
    let base = f.ix.stk.n
    for i in irange(0, count) {
        if i == 0 && first != 0 { ints_push(f.ix.stk, first) } else { ints_push(f.ix.stk, fresh(f, VC_ANY(), n)) }
    }
    let args = stk_list(f, base)
    f.ix.at = f.ast.at.d[n]
    if bound_ok(f, t, ty_make(f.ty, K_TRAIT(), td, args)) { return args }
    vars_drop(f, args, b2i(first != 0))
    return 0
}

// The operator is found: node n calls function g of the trait td with these arguments
fn op_done(mut f: Front, mut c: Check, n: int, td: int, t: int, args: int) -> int {
    let g = op_function(f, td)
    if g == 0 { return typed(f, c, n, TY_ERR()) }
    let base = f.ix.stk.n
    ints_push(f.ix.stk, t)
    for i in irange(0, tl_len(f.ty, args)) { ints_push(f.ix.stk, tl_at(f.ty, args, i)) }
    let xt = stk_list(f, base)
    f.ast.xt.d[n] = xt
    f.ast.rf.d[n] = ref_make(RK_METHOD(), g)
    ints_push(c.us.insts, n)
    use_decl(f, c, g, n)
    return typed(f, c, n, ty_head(f.ty, ty_subst(f.ty, info(f, g, I_RESULT()), fn_pars(f, g), xt)))
}

// a op b through `impl Add<B, R> for A`. n is an N_BIN or an N_ASSIGN; its right side is c in both
// The type of the right side when several impls of the trait stand for a: a constant takes the only one for a number, everything else
// the only one it can be converted to. 0 = none, or more than one
fn op_choose(mut f: Front, mut c: Check, n: int, td: int, a: int, b: int) -> int {
    let r = f.ast.c.d[n]
    let constant = var_class(f, b) > VC_ANY()
    let count = tl_len(f.ty, info(f, td, I_GENS()))
    mut hit = 0
    mut e = tab_first(f.ix.tab, KT_IMPL(td), head_of(f, a))
    while e >= 0 {
        let d = f.ix.tab.val.d[e]
        let mark = trail_open(f)
        let base = f.ix.stk.n
        for i in irange(0, count) { ints_push(f.ix.stk, ty_var(f.ty, VC_ANY(), 0)) }
        let args = stk_list(f, base)
        search_begin(f)
        mut w = 0
        if impl_try(f, ty_make(f.ty, K_TRAIT(), td, args), a, d) {
            w = ty_full(f.ty, tl_at(f.ty, args, 0))
            if (f.ty.flags.d[w] & TF_VAR()) != 0 { w = 0 }
        }
        if w != 0 {
            if constant { if !is_number(f, w) || (is_int_ty(w) && var_class(f, b) == VC_FLOAT()) { w = 0 } } else { if fit(f, c, r, b, w) < 0 { w = 0 } }
        }
        trail_close(f, mark, false)
        if w != 0 {
            if hit != 0 { return 0 }
            hit = w
        }
        e = f.ix.tab.next.d[e]
    }
    return hit
}

// Tensors element by element: equal shapes, or a number for all of them. An operation of the language, rf = 0
fn bin_tensor(mut f: Front, mut c: Check, n: int, a: int, b: int) -> int {
    let l = f.ast.b.d[n]
    let r = f.ast.c.d[n]
    let ta = is_nom(f, a, f.lang.d[LANG_TENSOR()])
    let tb = is_nom(f, b, f.lang.d[LANG_TENSOR()])
    mut t = a
    if !ta { t = b }
    let e = nom_arg(f, t, 0)
    if !is_number(f, e) && !par_number(f, e, VC_ANY()) { return msg_operator(f, c, n, a, b) }
    if ta && tb {
        let cv = fit_tensor(f, b, a)
        if cv < 0 {
            // The left side may be the one whose sizes are open
            if fit_tensor(f, a, b) < 0 { return msg_operator(f, c, n, a, b) }
            return typed(f, c, n, b)
        }
        return typed(f, c, n, a)
    }
    mut x = r
    mut u = b
    if !ta { x = l ; u = a }
    if !is_number(f, u) && u != e { return msg_operator(f, c, n, a, b) }
    if convert(f, c, x, u, e, WHY_OPERAND(), n) == TY_ERR() { return typed(f, c, n, TY_ERR()) }
    return typed(f, c, n, t)
}

fn bin_trait(mut f: Front, mut c: Check, n: int, op: int, a: int, b: int, want: int) -> int {
    if op <= OP_REM() && (is_nom(f, a, f.lang.d[LANG_TENSOR()]) || is_nom(f, b, f.lang.d[LANG_TENSOR()])) { return bin_tensor(f, c, n, a, b) }
    let l = op_trait(op)
    let td = f.lang.d[l]
    if l == 0 || td == 0 { return msg_operator(f, c, n, a, b) }
    gens(f, td)
    // The right side as it is, otherwise as the only thing the left side takes
    if var_class(f, b) < 0 {
        let args = op_args(f, n, td, a, b)
        if args != 0 { return op_done(f, c, n, td, a, args) }
    }
    if var_class(f, a) < 0 {
        let one = op_choose(f, c, n, td, a, b)
        if one > 0 {
            let chosen = op_args(f, n, td, a, one)
            if chosen != 0 { if right_fits(f, c, n, b, one) { return op_done(f, c, n, td, a, chosen) } }
        }
        let any = op_args(f, n, td, a, 0)
        if any != 0 {
            let w = ty_head(f.ty, tl_at(f.ty, any, 0))
            if f.ty.kind.d[w] != K_VAR() && right_fits(f, c, n, b, w) { return op_done(f, c, n, td, a, any) }
            vars_drop(f, any, 0)
        }
        // A Vec3 whose impl stands at f32 with 1.0f64 on the right (among several impls of the trait)
        if b == TY_F64() {
            let narrowed = op_args(f, n, td, a, TY_F32())
            if narrowed != 0 {
                convert(f, c, f.ast.c.d[n], b, TY_F32(), WHY_OPERAND(), n)
                return op_done(f, c, n, td, a, narrowed)
            }
        }
        // 1.0f64 on the left of a Vec3 whose impl stands at f32
        if a == TY_F64() && f.ast.k.d[n] == N_BIN() {
            let swapped = op_args(f, n, td, TY_F32(), b)
            if swapped != 0 {
                convert(f, c, f.ast.b.d[n], a, TY_F32(), WHY_OPERAND(), n)
                return op_done(f, c, n, td, TY_F32(), swapped)
            }
        }
    } else {
        // A constant on the left takes the number type that has the operator: 2.0 * v
        for i in irange(0, 3) {
            mut t = TY_F32()
            if i == 1 { t = TY_F64() }
            if i == 2 { t = TY_INT() }
            if var_class(f, a) != VC_ANY() && !(i == 2 && var_class(f, a) == VC_FLOAT()) {
                let found = op_args(f, n, td, t, b)
                if found != 0 {
                    if f.ast.k.d[n] == N_BIN() { convert(f, c, f.ast.b.d[n], a, t, WHY_OPERAND(), n) } else { unify(f, a, t) }
                    return op_done(f, c, n, td, t, found)
                }
            }
        }
    }
    return msg_operator(f, c, n, a, b)
}

// The right side has type b, the operator takes w
fn right_fits(mut f: Front, mut c: Check, n: int, b: int, w: int) -> bool {
    if f.ty.kind.d[w] == K_VAR() { return unify(f, b, w) }
    let r = f.ast.c.d[n]
    let got = fit(f, c, r, b, w)
    if got == FIT_NO() || got == FIT_DIV() { if !(b == TY_F64() && w == TY_F32()) { return false } }
    convert(f, c, r, b, w, WHY_OPERAND(), n)
    return true
}

// -a through `impl Neg for A`
fn un_trait(mut f: Front, mut c: Check, n: int, op: int, t: int) -> int {
    let l = op_trait(op)
    let td = f.lang.d[l]
    if l == 0 || td == 0 { return msg_operator(f, c, n, t, t) }
    gens(f, td)
    let args = op_args(f, n, td, t, 0)
    if args == 0 && tl_len(f.ty, info(f, td, I_GENS())) > 0 { return msg_operator(f, c, n, t, t) }
    if args == 0 { if !bound_ok(f, t, ty_make(f.ty, K_TRAIT(), td, 0)) { return msg_operator(f, c, n, t, t) } }
    return op_done(f, c, n, td, t, args)
}

// ---- a method nobody has ---------------------------------------------------------------------------------------------------------------------------------
// The name with _ in front of every capital inside of it: isLetter, is_letter; 0 = there is none
fn snake_name(mut f: Front, name: int) -> int {
    let s = f.nm.start.d[name]
    let size = f.nm.size.d[name]
    mut any = false
    for i in irange(1, size) { let ch = f.nm.text.d[s + i] ; if ch >= 65 && ch <= 90 { any = true } }
    if !any { return 0 }
    mut b = bytes_new(size * 2)
    for j in irange(0, size) {
        let x = f.nm.text.d[s + j]
        if x >= 65 && x <= 90 { if j > 0 { put(b, 95) } ; put(b, x + 32) } else { put(b, x) }
    }
    return name_of(f.nm, b.d, 0, b.n)
}

// xs.sort(key: f), xs.max(key: f): the function that takes a key has a name of its own. 0 = this is not such a call
fn by_key(mut f: Front, name: int, list: int, first: int) -> int {
    if list_len(f.ast, list) != first + 1 { return 0 }
    let a = list_at(f.ast, list, first)
    if f.ast.b.d[a] == 0 { return 0 }
    if !name_is(f.nm, f.ast.b.d[a], "key") { return 0 }
    mut b = bytes_new(32)
    put_name(b, f.nm, name)
    put_str(b, "_by_key")
    return name_of(f.nm, b.d, 0, b.n)
}

fn method_else(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, name: int, want: int) -> int {
    let m = module_behind(f, c, obj, name)
    if m > 0 { return call_ref(f, c, n, fld, m, want) }
    // A field that holds a function is called through parentheses
    if f.ty.kind.d[t] == K_NOM() {
        let d = f.ty.a.d[t]
        if f.de.kind.d[d] == D_STRUCT() {
            sig(f, d)
            let i = field_find(f, d, name)
            if i >= 0 { if field_near(f, c, d, field_rec(f, d, i)) { return method_field(f, c, n, fld, t, d, i, want) } }
        }
    }
    // m.put(k, v) is an assignment, and what a run or a list is called with nothing more than its value
    let early = general_row(f, name)
    let count = list_len(f.ast, f.ast.b.d[n])
    let snake = snake_name(f, name)
    if snake != 0 {
        // isLetter is is_letter, whatever that is called here
        f.ix.at = f.ast.at.d[fld]
        if method_find(f, t, snake, c.us.got) == 0 && alias_find(f, t, snake) != 0 { return method_alias(f, c, n, fld, obj, t, snake, want) }
    }
    // d.items(): a map is the sequence of its pairs
    if count == 0 && map_kind(f, t) == 1 && name_is(f.nm, name, "items") { return method_dropped(f, c, n, fld, obj, t, name, 1) }
    if early > 0 && early < 4 && count == 0 && elem_of(f, t) != 0 { return method_dropped(f, c, n, fld, obj, t, name, early) }
    if count == 2 && c.unused == n {
        let q = method_translated(f, c, n, fld, obj, t, name, want)
        if q >= 0 { return q }
    }
    return method_alias(f, c, n, fld, obj, t, name, want)
}

fn method_alias(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, name: int, want: int) -> int {
    // Names from other languages and libraries; the method that is meant is called then
    let real = alias_find(f, t, name)
    if real != 0 && real != name {
        msg_renamed(f, c, fld, name, real)
        f.ast.b.d[fld] = real
        let r1 = call_method(f, c, n, fld, obj, t, want)
        f.ast.b.d[fld] = name
        return r1
    }
    return method_foreign(f, c, n, fld, obj, t, name, want)
}

// self.keep(x) where keep is a field
fn method_field(mut f: Front, mut c: Check, n: int, fld: int, t: int, d: int, i: int, want: int) -> int {
    let r = field_rec(f, d, i)
    let ft = ty_head(f.ty, field_type(f, t, d, r))
    let bare = list_len(f.ast, f.ast.b.d[n]) == 0
    refer(f, c, fld, ref_make(RK_FIELD(), i), ft)
    let k = f.ty.kind.d[ft]
    let value = call_object(f, c, n, fld, ft, want)
    if value >= 0 { return value }
    let x = err(f, 205, name_at(f, fld), f.ast.to.d[fld])
    tell_name(f, f.ast.b.d[fld])
    if k == K_FN() || k == K_DFN() { say(f, " is a field that holds a function; it is called through parentheses, a name behind a dot is a method") } else { say(f, " is a field, not a method") }
    why(f, x, f.ast.at.d[f.de.pool.d[r + FI_NODE()]])
    say(f, "it is declared here")
    if k == K_FN() || k == K_DFN() {
        fix(f, x, f.ast.at.d[fld], f.ast.to.d[fld], 1)
        say(f, "(")
        say_source(f, f.ast.at.d[fld], f.ast.to.d[fld])
        say(f, ")")
        return call_value(f, c, n, fld, ft, 0)
    }
    fix(f, x, f.ast.to.d[fld], f.ast.to.d[n], b2i(bare))
    args_any(f, c, n)
    if bare { return typed(f, c, n, ft) }
    return typed(f, c, n, TY_ERR())
}
