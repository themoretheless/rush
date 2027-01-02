// Places: what may be changed, and the way to it. Elements and parts of runs, texts, tensors, maps.
//
// A place is first checked like a value; that gives all types. Then place_walk goes from the outside to the variable
// at the root and looks whether each step may be changed: `let` variables, elements of a [T], results of calls may not.

fn PL_SET() -> int { return 1 }       // gets a new value
fn PL_CHANGE() -> int { return 2 }    // x += v: is read and changed
fn PL_ARG() -> int { return 3 }       // mut x: argument, or a second name
fn PL_SELF() -> int { return 4 }      // receiver of a method with mut self; a value without a name will do as well

// Kinds of local names (f.lo.kind)
fn LK_VAR() -> int { return 0 }
fn LK_PARAM() -> int { return 1 }
fn LK_INDEX() -> int { return 2 }     // index of a tensor
fn LK_CLOSURE() -> int { return 3 }   // number of a closure, without a name
fn LK_META() -> int { return 4 }      // f in `for f in fields(T)`
fn LK_RESULT() -> int { return 5 }    // `result` in an ensures clause
fn LK_QUANT() -> int { return 6 }     // name after forall, exists
fn LK_ERROR() -> int { return 7 }     // a name that nobody knows; it was reported once
fn LK_WAITS() -> int { return 8 }     // variable whose value is a closure that waits for the types of its parameters
fn LK_PLACE() -> int { return 9 }     // second name of a place

// requires up(mut xs) > 0: a clause changes nothing (spec 4.2)
fn clause_changes(mut f: Front, n: int) {
    if tab_first(f.ix.tab, KT_TOLD(), f.ast.at.d[n]) >= 0 { return }
    tab_add(f.ix.tab, KT_TOLD(), f.ast.at.d[n], 1)
    let d = err_at(f, 601, n)
    say(f, "a clause of a contract changes nothing, and here ")
    tell_node(f, n)
    say(f, " may change")
    why(f, d, f.ast.at.d[n])
    say(f, "a clause may be tested, proved or left out; compute the value in the body and compare it with `assert`")
}

// The type of the place n, which is going to change; TY_ERR after a message
fn place(mut f: Front, mut c: Check, n: int, mode: int) -> int {
    if c.contract != 0 && c.clo == 0 { clause_changes(f, n) }
    if f.ast.k.d[n] == N_NAME() { return place_name(f, c, n, mode) }
    let t = ty_head(f.ty, check_hint(f, c, n, 0))
    if t == TY_ERR() || t == TY_NEVER() { return TY_ERR() }
    columns_lent(f, n)
    if !place_walk(f, c, n, mode) { return TY_ERR() }
    let now = ty_head(f.ty, f.ast.ty.d[n])
    if f.ty.kind.d[now] == K_MUT() { return ty_head(f.ty, f.ty.a.d[now]) }
    return now
}

// ps.x[i] = v, mut ps.x: the elements of a column of a Soa may be changed when ps may
fn columns_lent(mut f: Front, n: int) {
    mut x = n
    while f.ast.k.d[x] == N_FIELD() || f.ast.k.d[x] == N_TUPAT() || f.ast.k.d[x] == N_INDEX() {
        let obj = f.ast.a.d[x]
        if f.ast.k.d[x] == N_FIELD() && f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[x])] == K_RUN() && rk(f.ast.rf.d[x]) == RK_FIELD() && obj != 0 {
            mut t = ty_head(f.ty, f.ast.ty.d[obj])
            if f.ty.kind.d[t] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[t]) }
            if is_nom(f, t, f.lang.d[LANG_SOA()]) { f.ast.ty.d[x] = ty_make(f.ty, K_MRUN(), f.ty.a.d[ty_head(f.ty, f.ast.ty.d[x])], 0) }
        }
        x = obj
    }
}

// ps.pos, where pos is a structure and ps a Soa
fn column_view(f: Front, n: int) -> bool {
    if f.ast.k.d[n] != N_FIELD() || rk(f.ast.rf.d[n]) != RK_FIELD() || f.ast.a.d[n] == 0 { return false }
    mut t = ty_head(f.ty, f.ast.ty.d[f.ast.a.d[n]])
    if f.ty.kind.d[t] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[t]) }
    let soa = f.lang.d[LANG_SOA()]
    return soa != 0 && is_nom(f, t, soa) && is_nom(f, ty_head(f.ty, f.ast.ty.d[n]), soa)
}

fn place_name(mut f: Front, mut c: Check, n: int, mode: int) -> int {
    let name = f.ast.a.d[n]
    let v = c.vis.d[name]
    if v == 0 {
        let t0 = ck_global(f, c, n, name, 0)
        if t0 != TY_ERR() { msg_not_variable(f, c, n) }
        return TY_ERR()
    }
    refer(f, c, n, ref_make(RK_LOCAL(), v), ty_head(f.ty, f.lo.ty.d[v]))
    if f.lo.own.d[v] != c.own { ints_push(c.us.caps, v) }
    if f.lo.kind.d[v] == LK_ERROR() { return TY_ERR() }
    if mode != PL_SET() && c.fl.una.n > 0 { una_read(f, c, n, v) }
    if !place_local(f, c, n, v, mode, true) { return TY_ERR() }
    return ty_head(f.ty, f.lo.ty.d[v])
}

// May variable v change here? whole: all of it, not a part
fn place_local(mut f: Front, mut c: Check, n: int, v: int, mode: int, whole: bool) -> bool {
    if v < c.us.wall && f.lo.kind.d[v] != LK_ERROR() { msg_wall(f, c, n, v) ; return true }
    if f.lo.mu.d[v] == 1 { return true }
    let k = f.lo.kind.d[v]
    if k == LK_ERROR() { return false }
    if k == LK_VAR() && whole && mode == PL_SET() {
        let i = una_find(c, v)
        if i >= 0 {
            if (c.fl.una.d[i + 1] & 2) != 0 && c.fl.dead == 0 { msg_twice(f, c, v, n, 0) ; f.lo.mu.d[v] = 1 }
            return true
        }
    }
    msg_not_mut(f, c, n, v, mode, whole)
    // Said once; from now on it counts as written
    f.lo.mu.d[v] = 1
    return true
}

fn place_walk(mut f: Front, mut c: Check, n: int, mode: int) -> bool {
    if column_view(f, n) {
        let d = err(f, 411, f.ast.at.d[n], f.ast.to.d[n])
        tell_node(f, n)
        say(f, " is a view of the columns of a structure inside of a `Soa`: its elements can be changed, but not the view itself")
        why(f, d, f.ast.at.d[f.ast.a.d[n]])
        say(f, "how many elements there are is a matter of the whole; change them one by one, or a column of numbers: ")
        say_node(f, n)
        say(f, "[i] = …")
        return false
    }
    mut x = n
    while true {
        let k = f.ast.k.d[x]
        let r = f.ast.rf.d[x]
        if k == N_NAME() {
            if rk(r) == RK_LOCAL() {
                var_unread(c, rnum(r))
                return place_local(f, c, x, rnum(r), mode, x == n)
            }
            if mode == PL_SELF() { return true }
            msg_not_variable(f, c, x)
            return false
        }
        if (k == N_FIELD() || k == N_TUPAT()) && rk(r) == RK_FIELD() {
            // Tensor indices rely on the shape matching the storage.
            // A copied shape is an ordinary array and can be edited.
            if k == N_FIELD() && rnum(r) == 1 {
                mut owner = ty_head(f.ty, f.ast.ty.d[f.ast.a.d[x]])
                if f.ty.kind.d[owner] == K_MUT() { owner = ty_head(f.ty, f.ty.a.d[owner]) }
                if is_tensor(f, owner) {
                    let d = err_at(f, 411, x)
                    tell_node(f, x)
                    say(f, " is the read-only shape of a tensor")
                    why_node(f, d, x)
                    say(f, "copy the shape into a variable, then use `reshape` to check the number of elements")
                    return false
                }
            }
            if k == N_FIELD() { place_field(f, c, x) }
            x = f.ast.a.d[x]
            continue
        }
        if k == N_INDEX() {
            if !place_index(f, c, x, mode, x == n) { return false }
            x = f.ast.a.d[x]
            continue
        }
        if k == N_CALL() || k == N_TRY() || k == N_BLOCK() || k == N_IF() || k == N_MATCH() {
            let tk = kind_of(f, f.ast.ty.d[x])
            if tk == K_MUT() || tk == K_MRUN() || (mode == PL_SELF() && x == n) { return true }
            msg_not_place(f, c, n, x, mode)
            return false
        }
        if mode == PL_SELF() { return true }
        msg_not_place(f, c, n, x, mode)
        return false
    }
    return false
}

// Fields of a structure with an invariant change only in functions inside of its braces or of an impl in its file
fn place_field(mut f: Front, mut c: Check, x: int) {
    let t = ty_head(f.ty, f.ast.ty.d[f.ast.a.d[x]])
    if f.ty.kind.d[t] != K_NOM() { return }
    let d = f.ty.a.d[t]
    if dec(f.ast, f.de.node.d[d], R_CLAUSES()) == 0 || f.de.kind.d[d] != D_STRUCT() || c.d <= 0 { return }
    let own = f.de.own.d[c.d]
    if own == d { return }
    if own != 0 && f.de.mod.d[c.d] == f.de.mod.d[d] {
        if f.de.kind.d[own] == D_IMPL() && c.selfty != 0 { if f.ty.kind.d[c.selfty] == K_NOM() { if f.ty.a.d[c.selfty] == d { return } } }
    }
    msg_invariant(f, c, x, d)
}

// Step from an element or part x to the container it is in
fn place_index(mut f: Front, mut c: Check, x: int, mode: int, last: bool) -> bool {
    let obj = f.ast.a.d[x]
    let r = f.ast.rf.d[x]
    mut ot = ty_head(f.ty, f.ast.ty.d[obj])
    if f.ty.kind.d[ot] == K_MUT() { ot = ty_head(f.ty, f.ty.a.d[ot]) }
    if r != 0 { return place_trait(f, c, x, mode, last) }
    let k = f.ty.kind.d[ot]
    if k == K_RUN() { msg_run_fixed(f, c, x, obj, ot) ; return false }
    if is_text(f, ot) { msg_text_fixed(f, c, x, ot) ; return false }
    if is_list(f, ot) {
        // the run inside of the list, now with elements that may change
        f.ast.cv.d[obj] = 0
        cv_set(f, c, obj, CV_FREEZE(), ty_make(f.ty, K_MRUN(), nom_arg(f, ot, 0), 0))
    }
    if last && mode != PL_SET() && f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[x])] == K_RUN() {
        typed(f, c, x, ty_make(f.ty, K_MRUN(), f.ty.a.d[ty_head(f.ty, f.ast.ty.d[x])], 0))
    }
    return true
}

// m[k] = v sets, everything else needs the place of the element: functions of IndexMut
fn place_trait(mut f: Front, mut c: Check, x: int, mode: int, last: bool) -> bool {
    if f.de.own.d[rnum(f.ast.rf.d[x])] != f.lang.d[LANG_INDEX()] { return true }
    let td = f.lang.d[LANG_INDEX_MUT()]
    let xt = f.ast.xt.d[x]
    let self1 = ty_head(f.ty, tl_at(f.ty, xt, 0))
    let base = f.ix.stk.n
    ints_push(f.ix.stk, tl_at(f.ty, xt, 1))
    ints_push(f.ix.stk, tl_at(f.ty, xt, 2))
    let args = stk_list(f, base)
    f.ix.at = f.ast.at.d[x]
    mut ok = td != 0
    if ok { ok = bound_ok(f, self1, ty_make(f.ty, K_TRAIT(), td, args)) }
    if !ok { msg_index_fixed(f, c, x, self1) ; return false }
    mut name = c.nm.d[CN_INDEX_MUT()]
    if last && mode == PL_SET() { name = c.nm.d[CN_INDEX_SET()] }
    let g = member_find(f, td, name)
    if g != 0 {
        f.ast.rf.d[x] = ref_make(RK_METHOD(), g)
        use_decl(f, c, g, x)
    }
    return true
}

// The variable a place belongs to, 0 = none
fn root_local(f: Front, n: int) -> int {
    mut x = n
    while f.ast.k.d[x] == N_FIELD() || f.ast.k.d[x] == N_TUPAT() || f.ast.k.d[x] == N_INDEX() { x = f.ast.a.d[x] }
    if f.ast.k.d[x] != N_NAME() || rk(f.ast.rf.d[x]) != RK_LOCAL() { return 0 }
    return rnum(f.ast.rf.d[x])
}

// Place p has got its new value in statement n
fn place_done(mut f: Front, mut c: Check, p: int, n: int) {
    let v = root_local(f, p)
    if v == 0 { return }
    if f.lo.kind.d[v] == LK_ERROR() { return }
    if f.ast.k.d[p] == N_NAME() && c.fl.una.n > 0 {
        let i = una_find(c, v)
        if i >= 0 && c.fl.dead == 0 {
            c.fl.una.d[i + 1] = 2
            c.fl.una.d[i + 2] = n
        }
    }
    var_change(f, c, v, n)
}

// The place is handed to a function that changes it. gives: the function has a result, so the change is of some use
fn place_lent(mut f: Front, mut c: Check, p: int, n: int, gives: bool) {
    let v = root_local(f, p)
    if v == 0 { return }
    if f.lo.kind.d[v] == LK_ERROR() { return }
    var_change(f, c, v, n)
    if gives { var_read(c, v) }
}

// mut x outside of the arguments of a call: a second name for the place, a loop or match that changes it
fn ck_mut(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let x = f.ast.a.d[n]
    if is_method_call(f, x) {
        let t0 = mut_call(f, c, x, c.us.needless == n)
        if t0 != 0 {
            let h = ty_head(f.ty, t0)
            return typed(f, c, n, h)
        }
    }
    let t = place(f, c, x, PL_ARG())
    if t == TY_ERR() { return typed(f, c, n, t) }
    place_lent(f, c, x, n, true)
    if f.ty.kind.d[t] == K_MRUN() { return typed(f, c, n, t) }
    return typed(f, c, n, ty_make(f.ty, K_MUT(), t, 0))
}

// x.f(…), x.f<T>(…)
fn is_method_call(f: Front, x: int) -> bool { return f.ast.k.d[x] == N_CALL() && f.ast.k.d[callee_of(f, x)] == N_FIELD() }
fn callee_of(f: Front, x: int) -> int { let g = f.ast.a.d[x] ; return if f.ast.k.d[g] == N_INST() { f.ast.a.d[g] } else { g } }

// mut m.entry(k, 0): the method gets a container that may change. In the head of a loop also a chain over places: mut xs.skip(1).rev().
// 0 = x is no such call
fn mut_call(mut f: Front, mut c: Check, x: int, head: bool) -> int {
    let fld = callee_of(f, x)
    let obj = f.ast.a.d[fld]
    if obj == 0 { return 0 }
    if path_of(f, c, obj) != 0 { return 0 }
    let k = f.ast.k.d[obj]
    mut t = 0
    if head && is_method_call(f, obj) {
        t = mut_call(f, c, obj, true)
        if t == 0 || t == TY_ERR() { return t }
        // The chain goes on
        if f.ty.kind.d[t] != K_MUT() && f.ty.kind.d[t] != K_MRUN() { return ty_head(f.ty, call_method(f, c, x, fld, obj, t, 0)) }
        if f.ty.kind.d[t] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[t]) }
    } else {
        if k != N_NAME() && k != N_FIELD() && k != N_INDEX() && k != N_TUPAT() { return 0 }
        t = place(f, c, obj, PL_SELF())
        if t == TY_ERR() { return TY_ERR() }
        place_lent(f, c, obj, x, true)
    }
    if head {
        let u = places_of(f, c, obj, t, f.ast.b.d[fld])
        if u != 0 { return if u == TY_ERR() { u } else { ty_head(f.ty, call_method(f, c, x, fld, obj, u, 0)) } }
    }
    mut ot = t
    let e = elem_of(f, t)
    if e != 0 {
        ot = ty_make(f.ty, K_MRUN(), e, 0)
        if ot != t { f.ast.cv.d[obj] = 0 ; cv_set(f, c, obj, CV_FREEZE(), ot) }
    }
    let r = ty_head(f.ty, call_method(f, c, x, fld, obj, ot, 0))
    let own = ty_head(f.ty, f.ast.ty.d[x])
    if f.ty.kind.d[own] == K_MUT() { return own }
    return r
}

// The container n of type t in the head of a loop `mut n` or in front of a chain `mut n.name(…)`: the type of what its iter_mut() gives.
// 0 = it has none, or `name` changes the container itself and gives a place: m.entry(k, []), xs.split_at(2)
fn places_of(mut f: Front, mut c: Check, n: int, t: int, name: int) -> int {
    let e = elem_of(f, t)
    mut ct = t
    if e != 0 {
        if f.ty.kind.d[t] == K_RUN() { msg_run_fixed(f, c, n, n, t) ; return TY_ERR() }
        ct = ty_make(f.ty, K_MRUN(), e, 0)
    }
    f.ix.at = f.ast.at.d[n]
    if name != 0 {
        let first = f.ty.vto.n
        if method_find(f, ct, name, c.us.got) == 1 {
            let own = c.us.got.d[0]
            sig(f, own)
            if f.de.kind.d[own] == D_FN() { if param_mut(f, own, 0) { return 0 } }
        }
        // Nobody uses the types of this answer
        for i in irange(first, f.ty.vto.n) { f.ty.vat.d[i] = 0 }
    }
    if method_find(f, ct, c.nm.d[CN_ITER_MUT()], c.us.got) != 1 { return 0 }
    let g = c.us.got.d[0]
    let xt = c.us.got.d[1]
    sig(f, g)
    use_decl(f, c, g, n)
    let u = ty_head(f.ty, ty_subst(f.ty, info(f, g, I_RESULT()), fn_pars(f, g), xt))
    f.ast.cv.d[n] = 0
    cv_set(f, c, n, CV_PLACES(), u)
    return u
}

// ---- x[i] -------------------------------------------------------------------------------------------------------------
fn ck_index(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let x = f.ast.a.d[n]
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    return index_of(f, c, n, x, t, want)
}

fn index_of(mut f: Front, mut c: Check, n: int, x: int, t: int, want: int) -> int {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    if t == TY_ERR() || t == TY_NEVER() || count == 0 {
        for i in irange(0, count) { index_any(f, c, list_at(f.ast, list, i)) }
        return typed(f, c, n, t)
    }
    let k = f.ty.kind.d[t]
    if k == K_MUT() { return index_of(f, c, n, x, ty_head(f.ty, f.ty.a.d[t]), want) }
    let e = elem_of(f, t)
    if e != 0 || is_list(f, t) || k == K_RUN() || k == K_MRUN() || k == K_ARR() {
        if count > 1 { return index_many(f, c, n, x, t, e) }
        return index_run(f, c, n, x, t, e, list_at(f.ast, list, 0))
    }
    if is_text(f, t) { return index_text(f, c, n, x, t, list_at(f.ast, list, 0)) }
    if k == K_SIMD() {
        check_to(f, c, list_at(f.ast, list, 0), TY_INT(), WHY_INDEX(), n)
        return typed(f, c, n, ty_head(f.ty, f.ty.a.d[t]))
    }
    if is_nom(f, t, f.lang.d[LANG_TENSOR()]) { return index_tensor(f, c, n, t, list) }
    if var_class(f, t) >= 0 {
        let known = var_settle(f, c, x, t, 0)
        if known != 0 { return index_of(f, c, n, x, known, want) }
        index_any(f, c, list_at(f.ast, list, 0))
        return msg_unknown_member(f, c, n, x, 0)
    }
    return index_other(f, c, n, x, t, list, count, want)
}

// An index of something that cannot be indexed: only its own mistakes count
fn index_any(mut f: Front, mut c: Check, i: int) {
    if f.ast.k.d[i] == N_RANGE() { index_range(f, c, i) } else { check_hint(f, c, i, 0) }
}

fn index_range(mut f: Front, mut c: Check, i: int) {
    let a = f.ast.a.d[i]
    let b = f.ast.b.d[i]
    if a != 0 { check_to(f, c, a, TY_INT(), WHY_INDEX(), i) }
    if b != 0 { check_to(f, c, b, TY_INT(), WHY_INDEX(), i) }
    f.ast.ty.d[i] = TY_UNIT()
}

// ^k: only behind an index does it reach the checker as an expression of its own
fn ck_fromend(mut f: Front, mut c: Check, n: int) -> int {
    check_to(f, c, f.ast.a.d[n], TY_INT(), WHY_INDEX(), n)
    return typed(f, c, n, TY_INT())
}

fn index_run(mut f: Front, mut c: Check, n: int, x: int, t: int, e: int, i: int) -> int {
    if is_list(f, t) { cv_set(f, c, x, CV_FREEZE(), ty_run(f.ty, e)) }
    if f.ast.k.d[i] == N_RANGE() {
        index_range(f, c, i)
        if f.ty.kind.d[t] == K_MRUN() { return typed(f, c, n, t) }
        return typed(f, c, n, ty_run(f.ty, e))
    }
    if f.ast.k.d[i] == N_UN() {
        if f.ast.a.d[i] == OP_NEG() && f.ast.k.d[f.ast.b.d[i]] == N_INT() { msg_index_back(f, c, n, i) ; return typed(f, c, n, e) }
    }
    let it = ty_head(f.ty, check_hint(f, c, i, TY_INT()))
    if it != TY_INT() {
        if is_nom(f, it, f.lang.d[LANG_RANGE()]) { return typed(f, c, n, ty_run(f.ty, e)) }
        convert(f, c, i, it, TY_INT(), WHY_INDEX(), n)
    }
    if f.ast.k.d[i] == N_NAME() {
        // The index of a definition or a reduction gets its range from the run
        if f.ty.kind.d[t] == K_ARR() { index_extent(f, c, n, i, f.ty.b.d[t], 0) } else { index_extent(f, c, n, i, ty_num(f.ty, 0 - 1), 0) }
    }
    return typed(f, c, n, e)
}

// m[i, j] on a list of lists
fn index_many(mut f: Front, mut c: Check, n: int, x: int, t: int, e: int) -> int {
    let list = f.ast.b.d[n]
    for i in irange(0, list_len(f.ast, list)) { index_any(f, c, list_at(f.ast, list, i)) }
    let d = err(f, 329, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "several indices in one pair of brackets are for tensors; this is ")
    tell_a(f, t)
    why(f, d, f.ast.at.d[x])
    say(f, "each index looks into one run")
    let first = f.ast.to.d[x]
    fix(f, d, first, f.ast.to.d[n], b2i(list_len(f.ast, list) == 2 && elem_of(f, e) != 0))
    mut inner = t
    for j in irange(0, list_len(f.ast, list)) {
        say(f, "[")
        say_source(f, f.ast.at.d[list_at(f.ast, list, j)], f.ast.to.d[list_at(f.ast, list, j)])
        say(f, "]")
        if inner != 0 { inner = elem_of(f, inner) }
    }
    if inner == 0 { inner = TY_ERR() }
    return typed(f, c, n, inner)
}

fn index_text(mut f: Front, mut c: Check, n: int, x: int, t: int, i: int) -> int {
    if t != TY_STR() { cv_set(f, c, x, CV_FREEZE(), TY_STR()) }
    if f.ast.k.d[i] == N_RANGE() {
        index_range(f, c, i)
        return typed(f, c, n, TY_STR())
    }
    let it = ty_head(f.ty, check_hint(f, c, i, TY_INT()))
    if is_nom(f, it, f.lang.d[LANG_RANGE()]) { return typed(f, c, n, TY_STR()) }
    msg_index_text(f, c, n, x, i)
    return typed(f, c, n, TY_ERR())
}

// t[i, j] is an element, t[i] and t[a..b] are parts
// One element. In a format that packs several numbers it is an f32 that Packed.get reads from the block
fn tensor_item(mut f: Front, mut c: Check, n: int, e: int) -> int {
    let td = f.lang.d[LANG_PACKED()]
    let k = f.ty.kind.d[e]
    if td == 0 || (k != K_PAR() && k != K_NOM()) { return typed(f, c, n, e) }
    if k == K_PAR() { if !par_has(f, e, td) { return typed(f, c, n, e) } }
    f.ix.at = f.ast.at.d[n]
    if !bound_ok(f, e, ty_make(f.ty, K_TRAIT(), td, 0)) { return typed(f, c, n, e) }
    let xt = tl_one(f.ty, e)
    let list = info(f, td, I_MEMBERS())
    for i in irange(0, pool_len(f, list)) {
        let g = pool_at(f, list, i)
        let name = f.de.name.d[g]
        if name_is(f.nm, name, "get") {
            f.ast.rf.d[n] = ref_make(RK_METHOD(), g)
            f.ast.xt.d[n] = xt
            ints_push(c.us.insts, n)
            use_decl(f, c, g, n)
        }
        if name_is(f.nm, name, "block") { ints_push(c.us.hid, g) ; ints_push(c.us.hid, xt) ; ints_push(c.us.hid, f.ast.at.d[n]) }
    }
    return typed(f, c, n, TY_F32())
}

// An Image<Rgba8> has two axes. Its third subscript reads a channel of the pixel.
// Change only the separator so neither the index expressions nor their order change.
fn pixel_channel(mut f: Front, n: int, e: int, list: int) -> bool {
    if f.ty.kind.d[e] != K_NOM() || pkg_of(f, f.ty.a.d[e]) != 1 || !name_is(f.nm, f.de.name.d[f.ty.a.d[e]], "Rgba8") { return false }
    let at = f.ast.to.d[list_at(f.ast, list, 1)]
    let to = f.ast.at.d[list_at(f.ast, list, 2)]
    mut comma = at
    while comma < to && (f.src.text.d[comma] == 32 || f.src.text.d[comma] == 9) { comma += 1 }
    if comma >= to || f.src.text.d[comma] != 44 { return false }
    mut end = comma + 1
    while end < to && (f.src.text.d[end] == 32 || f.src.text.d[end] == 9) { end += 1 }
    let d = err_at(f, 329, n)
    say(f, "index the pixel first, then its channel (red, green, blue, alpha)")
    fix(f, d, at, end, 1)
    say(f, "][")
    return true
}

fn index_tensor(mut f: Front, mut c: Check, n: int, t: int, list: int) -> int {
    let dims = nom_arg(f, t, 1)
    let e = nom_arg(f, t, 0)
    let count = list_len(f.ast, list)
    mut rank = 0 - 1
    if f.ty.kind.d[dims] == K_DIMS() { rank = tl_len(f.ty, f.ty.a.d[dims]) }
    let base = f.ix.stk.n
    mut parts = false
    for i in irange(0, count) {
        let x = list_at(f.ast, list, i)
        if f.ast.k.d[x] == N_RANGE() {
            index_range(f, c, x)
            parts = true
            ints_push(f.ix.stk, ty_num(f.ty, 0 - 1))
        } else {
            check_to(f, c, x, TY_INT(), WHY_INDEX(), n)
            if i < rank { index_extent(f, c, n, x, tl_at(f.ty, f.ty.a.d[dims], i), i) }
        }
    }
    if rank >= 0 && count > rank {
        f.ix.stk.n = base
        if rank == 2 && count == 3 && !parts && pixel_channel(f, n, e, list) { return typed(f, c, n, TY_U8()) }
        msg_rank(f, c, n, t, rank, count)
        return typed(f, c, n, e)
    }
    if (count == rank || rank < 0) && !parts { return tensor_item(f, c, n, e) }
    for j in irange(count, rank) { ints_push(f.ix.stk, tl_at(f.ty, f.ty.a.d[dims], j)) }
    let left = ty_make(f.ty, K_DIMS(), stk_list(f, base), 0)
    ints_push(f.ix.stk, e)
    ints_push(f.ix.stk, left)
    return typed(f, c, n, ty_make(f.ty, K_NOM(), f.ty.a.d[t], stk_list(f, base)))
}

// Maps and everything else with an impl of Index; chains; mistakes
fn index_other(mut f: Front, mut c: Check, n: int, x: int, t: int, list: int, count: int, want: int) -> int {
    let i = list_at(f.ast, list, 0)
    let td = f.lang.d[LANG_INDEX()]
    if td != 0 && count == 1 {
        let kt = fresh(f, VC_ANY(), i)
        let vt = fresh(f, VC_ANY(), n)
        f.ix.at = f.ast.at.d[n]
        if bound_ok(f, t, ty_make(f.ty, K_TRAIT(), td, tl_two(f.ty, kt, vt))) {
            if var_class(f, ty_head(f.ty, vt)) == VC_ANY() && var_class(f, ty_head(f.ty, kt)) == VC_ANY() {
                // j["a"] and j[1] of a Json: the index says which impl is meant
                ints_close(f, check_hint(f, c, i, 0), 0)
                unify(f, kt, ty_head(f.ty, f.ast.ty.d[i]))
                f.ix.at = f.ast.at.d[n]
                if !bound_ok(f, t, ty_make(f.ty, K_TRAIT(), td, tl_two(f.ty, kt, vt))) { return msg_no_index(f, c, n, x, t) }
            } else { check_to(f, c, i, ty_head(f.ty, kt), WHY_KEY(), n) }
            let g = member_find(f, td, c.nm.d[CN_INDEX()])
            f.ast.rf.d[n] = ref_make(RK_METHOD(), g)
            use_decl(f, c, g, n)
            let base = f.ix.stk.n
            ints_push(f.ix.stk, t)
            ints_push(f.ix.stk, kt)
            ints_push(f.ix.stk, vt)
            f.ast.xt.d[n] = stk_list(f, base)
            ints_push(c.us.insts, n)
            return typed(f, c, n, ty_head(f.ty, vt))
        }
        var_error(f.ty, kt)
        var_error(f.ty, vt)
    }
    let v = chain_item(f, c, t, n)
    if v != 0 { return index_chain(f, c, n, x, t, v, i, want) }
    for j in irange(0, count) { index_any(f, c, list_at(f.ast, list, j)) }
    return msg_no_index(f, c, n, x, t)
}

// Type of the elements of a sequence that is computed while it is read (map, split, chars); 0 = t is no such thing
fn chain_item(mut f: Front, mut c: Check, t: int, n: int) -> int {
    if f.ty.kind.d[t] != K_NOM() || is_opt(f, t) || is_res(f, t) || is_list(f, t) || is_string(f, t) { return 0 }
    if f.de.kind.d[f.ty.a.d[t]] != D_STRUCT() || pkg_of(f, f.ty.a.d[t]) != 1 { return 0 }
    let v = fresh(f, VC_ANY(), n)
    if seq_of(f, t, v, LANG_ITER()) || seq_of(f, t, v, LANG_SEQ()) { return ty_head(f.ty, v) }
    var_error(f.ty, v)
    return 0
}

// Has t the trait item<v>? v becomes known when it has
fn seq_of(mut f: Front, t: int, v: int, item: int) -> bool {
    if f.lang.d[item] == 0 { return false }
    f.ix.at = 0
    return bound_ok(f, t, ty_make(f.ty, K_TRAIT(), f.lang.d[item], tl_one(f.ty, v)))
}

// s.split(",")[1]: the element of the chain, which must exist. A chain in a variable is collected where the variable is made
fn index_chain(mut f: Front, mut c: Check, n: int, x: int, t: int, v: int, i: int, want: int) -> int {
    if f.ast.k.d[x] == N_NAME() || f.ast.k.d[i] == N_RANGE() || f.ast.k.d[i] == N_FROMEND() {
        let list = msg_collect(f, c, x, t, v)
        return index_of(f, c, n, x, list, want)
    }
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    let arg = node3(f.ast, N_ARG(), f.ast.at.d[i], f.ast.to.d[i], i, 0, 0)
    let fld1 = node3(f.ast, N_FIELD(), at, to, x, c.nm.d[CN_NTH()], 0)
    let call1 = node3(f.ast, N_CALL(), at, to, fld1, list_one(f.ast, arg), 0)
    let t1 = ty_head(f.ty, call_method(f, c, call1, fld1, x, t, 0))
    if t1 == TY_ERR() { return typed(f, c, n, t1) }
    let fld2 = node3(f.ast, N_FIELD(), at, to, call1, c.nm.d[CN_PICKED()], 0)
    f.ast.k.d[n] = N_CALL()
    f.ast.a.d[n] = fld2
    f.ast.b.d[n] = 0
    f.ast.c.d[n] = 0
    return call_method(f, c, n, fld2, call1, t1, want)
}

// ---- what a loop runs over ---------------------------------------------------------------------------------------------
// The type of the elements of s; what the loop does with it is written into its node n
fn for_items(mut f: Front, mut c: Check, n: int, s: int) -> int {
    let k = f.ast.k.d[s]
    if k == N_RANGE() { return for_range(f, c, s) }
    if k == N_TUPLE() {
        let list = f.ast.a.d[s]
        mut ranges = true
        for i in irange(0, list_len(f.ast, list)) { if f.ast.k.d[list_at(f.ast, list, i)] != N_RANGE() { ranges = false } }
        if ranges {
            let base = f.ix.stk.n
            for j in irange(0, list_len(f.ast, list)) {
                let rt = for_range(f, c, list_at(f.ast, list, j))
                ints_push(f.ix.stk, rt)
            }
            return typed(f, c, s, ty_make(f.ty, K_TUPLE(), stk_list(f, base), 0))
        }
    }
    c.us.needless = s
    mut t = ty_head(f.ty, check_hint(f, c, s, 0))
    // mut y = chain.collect(), and `for x in mut y` is the first line that asks for its type: a List
    if f.ty.kind.d[t] == K_MUT() {
        let inner = ty_head(f.ty, f.ty.a.d[t])
        let made = default_of(f, inner)
        if made != 0 && var_class(f, inner) == VC_ANY() { unify(f, inner, made) ; t = ty_make(f.ty, K_MUT(), ty_head(f.ty, made), 0) }
    }
    if t == TY_ERR() || t == TY_NEVER() { return TY_ERR() }
    return for_type(f, c, n, s, t)
}

fn for_range(mut f: Front, mut c: Check, s: int) -> int {
    let a = f.ast.a.d[s]
    let b = f.ast.b.d[s]
    if a == 0 { ck_range(f, c, s) ; return TY_INT() }
    let t = ty_head(f.ty, check_hint(f, c, a, TY_INT()))
    typed(f, c, s, TY_INT())
    if t == TY_CHAR() && b != 0 {
        check_to(f, c, b, t, WHY_COUNT(), s)
        return typed(f, c, s, t)
    }
    convert(f, c, a, t, TY_INT(), WHY_COUNT(), s)
    if b != 0 { check_to(f, c, b, TY_INT(), WHY_COUNT(), s) }
    return TY_INT()
}

fn for_type(mut f: Front, mut c: Check, n: int, s: int, t: int) -> int {
    let k = f.ty.kind.d[t]
    if is_nom(f, t, f.lang.d[LANG_RANGE()]) { return TY_INT() }
    let seq = f.lang.d[LANG_SEQ()]
    mut e = elem_of(f, t)
    if e != 0 {
        if is_list(f, t) || k == K_ARR() { cv_set(f, c, s, CV_FREEZE(), ty_run(f.ty, e)) }
        f.ast.rf.d[n] = ref_make(RK_DECL(), seq)
        f.ast.xt.d[n] = tl_one(f.ty, e)
        ints_push(c.us.insts, n)
        return e
    }
    if k == K_MUT() || (f.ast.k.d[s] == N_MUT() && k == K_MRUN()) { return for_places(f, c, n, s, t) }
    if k == K_VAR() {
        let known = var_settle(f, c, s, t, 0)
        if known == 0 || known == t { msg_unknown_member(f, c, s, s, 0) ; return TY_ERR() }
        return for_type(f, c, n, s, known)
    }
    let v = fresh(f, VC_ANY(), n)
    mut item = 0
    if seq_of(f, t, v, LANG_SEQ()) { item = seq } else { if seq_of(f, t, v, LANG_ITER()) { item = f.lang.d[LANG_ITER()] } }
    if item == 0 {
        let u = for_iter(f, c, s, t)
        if u != 0 { if seq_of(f, u, v, LANG_ITER()) { item = f.lang.d[LANG_ITER()] } else { if seq_of(f, u, v, LANG_SEQ()) { item = seq } } }
    }
    if item == 0 {
        var_error(f.ty, v)
        msg_no_loop_over(f, c, s, t)
        return TY_ERR()
    }
    f.ast.rf.d[n] = ref_make(RK_DECL(), item)
    f.ast.xt.d[n] = tl_one(f.ty, v)
    ints_push(c.us.insts, n)
    return ty_head(f.ty, v)
}

// What the method iter() of the value gives (maps, sets, channels); 0 = it has none
fn for_iter(mut f: Front, mut c: Check, s: int, t: int) -> int {
    f.ix.at = f.ast.at.d[s]
    if method_find(f, t, c.nm.d[CN_ITER()], c.us.got) != 1 { return 0 }
    let g = c.us.got.d[0]
    let xt = c.us.got.d[1]
    if f.de.kind.d[g] != D_FN() || info(f, g, I_NPAR()) != 1 { return 0 }
    use_decl(f, c, g, s)
    let u = ty_head(f.ty, ty_subst(f.ty, info(f, g, I_RESULT()), fn_pars(f, g), xt))
    cv_set(f, c, s, CV_ITER(), u)
    return u
}

// for p in mut xs: the elements are places
fn for_places(mut f: Front, mut c: Check, n: int, s: int, t: int) -> int {
    let inner = ty_head(f.ty, f.ty.a.d[t])
    if f.ty.kind.d[t] == K_MRUN() {
        f.ast.rf.d[n] = ref_make(RK_DECL(), f.lang.d[LANG_SEQ()])
        f.ast.xt.d[n] = tl_one(f.ty, inner)
        ints_push(c.us.insts, n)
        return inner
    }
    let e = elem_of(f, inner)
    if e != 0 {
        if f.ty.kind.d[inner] == K_RUN() { msg_run_fixed(f, c, s, f.ast.a.d[s], inner) ; return e }
        cv_set(f, c, s, CV_FREEZE(), ty_make(f.ty, K_MRUN(), e, 0))
        f.ast.rf.d[n] = ref_make(RK_DECL(), f.lang.d[LANG_SEQ()])
        f.ast.xt.d[n] = tl_one(f.ty, e)
        ints_push(c.us.insts, n)
        return e
    }
    // Containers with a method that gives places one after the other
    let u = places_of(f, c, s, inner, 0)
    if u != 0 {
        let v = fresh(f, VC_ANY(), n)
        let as_iter = seq_of(f, u, v, LANG_ITER())
        if as_iter || seq_of(f, u, v, LANG_SEQ()) {
            f.ast.rf.d[n] = ref_make(RK_DECL(), f.lang.d[if as_iter { LANG_ITER() } else { LANG_SEQ() }])
            f.ast.xt.d[n] = tl_one(f.ty, v)
            ints_push(c.us.insts, n)
            return ty_head(f.ty, v)
        }
    }
    msg_no_loop_mut(f, c, s, inner)
    return TY_ERR()
}
