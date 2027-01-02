// Calls: functions, constructions, variants, values of function types. Methods, bounds and operators: check_meth.r
//
// The type arguments of a generic function begin as unknowns. The arguments make them known, those that are closures
// come last, because the types of their parameters follow from the others. Then the bounds are tested.

// f[int](x): types stand between < and >
fn types_in_brackets(mut f: Front, mut c: Check, n: int, g: int) -> bool {
    let x = f.ast.a.d[g]
    if f.ast.k.d[x] != N_NAME() { return false }
    if c.vis.d[f.ast.a.d[x]] != 0 { return false }
    let r = name_find(f, c.module, f.ast.a.d[x], f.ast.at.d[x])
    if rk(r) != RK_DECL() && rk(r) != RK_TYPE() { return false }
    let list = f.ast.b.d[g]
    let d = err(f, 205, f.ast.to.d[x], f.ast.to.d[g])
    say(f, "types stand between `<` and `>`")
    fix(f, d, f.ast.to.d[x], f.ast.to.d[g], 1)
    say(f, "<")
    for i in irange(0, list_len(f.ast, list)) { if i > 0 { say(f, ", ") } ; say_node(f, list_at(f.ast, list, i)) }
    say(f, ">")
    args_any(f, c, n)
    return true
}

// The callee without explicit type arguments, for both lowering and AD.
fn callee(f: Front, n: int) -> int {
    let c = f.ast.a.d[n]
    return if f.ast.k.d[c] == N_INST() { f.ast.a.d[c] } else { c }
}

fn ck_call(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let g = f.ast.a.d[n]
    let k = f.ast.k.d[g]
    if k == N_NAME() {
        let name = f.ast.a.d[g]
        if name == 0 { return call_known_ref(f, c, n, g, want) }
        let v = c.vis.d[name]
        if v != 0 { return call_local(f, c, n, g, v, want) }
        if dict_meant(f, c, n, g) { return ck_map(f, c, n, want) }
        return call_name(f, c, n, g, name, want)
    }
    if k == N_FIELD() && f.ast.c.d[n] == 0 { return call_field(f, c, n, g, want) }
    if k == N_INST() { return call_inst(f, c, n, g, want) }
    if k == N_INDEX() { if types_in_brackets(f, c, n, g) { return typed(f, c, n, TY_ERR()) } }
    let t = check_hint(f, c, g, 0)
    return call_value(f, c, n, g, ty_head(f.ty, t), want)
}

// Arguments of a call that has a mistake already: only their own mistakes count. The body of a closure stays unread
fn args_any(mut f: Front, mut c: Check, n: int) {
    let list = f.ast.b.d[n]
    for i in irange(0, list_len(f.ast, list)) { arg_any(f, c, f.ast.a.d[list_at(f.ast, list, i)]) }
}

fn arg_any(mut f: Front, mut c: Check, x: int) {
    let k = f.ast.k.d[x]
    if k == N_CLOSURE() || x == 0 { return }
    if k == N_MUT() { check_hint(f, c, f.ast.a.d[x], 0) } else { check_hint(f, c, x, 0) }
}

fn call_bad(mut f: Front, mut c: Check, n: int) -> int {
    args_any(f, c, n)
    return typed(f, c, n, TY_ERR())
}

// ---- which thing is called -----------------------------------------------------------------------------------------
fn call_name(mut f: Front, mut c: Check, n: int, g: int, name: int, want: int) -> int {
    if is_capital(f, name) {
        let vi = variant_wanted(f, name, want)
        if vi >= 0 { return call_variant(f, c, n, enum_wanted(f, name, want), vi) }
    }
    mut r = 0
    if c.d > 0 {
        let p = generic_find(f, c.d, name)
        if p != 0 { r = ref_make(RK_TYPE(), p) }
    }
    if r == 0 && name == NM_SELFTYPE() { r = ref_make(RK_TYPE(), self_or_error(f, c, g)) }
    if r == 0 { r = past_module(f, value_find(f, c.module, name, f.ast.at.d[g]), name) }
    // A local enum variant can share a name with a visible constructor.
    // The expected type selects the constructor just as it selects a
    // variant above. Without that context the local variant still wins.
    if want != 0 && r > 0 && rk(r) == RK_VARIANT() {
        let w = ty_head(f.ty, want)
        if f.ty.kind.d[w] == K_NOM() {
            let d = f.ty.a.d[w]
            if f.de.kind.d[d] == D_STRUCT() && f.de.name.d[d] == name {
                if name_decl(f, c.module, name, f.ast.at.d[g]) == d { r = ref_of(f, d) }
            }
        }
    }
    if r == 0 { r = name_special(f, c, g, name) }
    if r == 0 || rk(r) == RK_MODULE() {
        let q = call_known(f, c, n, g, name, want)
        if q >= 0 { return q }
        // sorted(xs): a module cannot be called, so the function of another language is meant
        if r != 0 && foreign_at(f, foreign_values(), name) >= 0 { return call_foreign(f, c, n, g, name, want) }
    }
    if r > 0 { return call_ref(f, c, n, g, r, want) }
    if r == 0 { return call_foreign(f, c, n, g, name, want) }
    return call_bad(f, c, n)
}

// The thing r is called; g = node that names it, perhaps an N_INST with types
fn call_ref(mut f: Front, mut c: Check, n: int, g: int, r: int, want: int) -> int {
    let k = rk(r)
    let x = rnum(r)
    if k == RK_DECL() {
        if f.de.kind.d[x] != D_FN() { return call_value(f, c, n, g, ty_head(f.ty, ref_decl(f, c, g, x)), want) }
        let pars = fn_pars(f, x)
        mut xt = 0
        if pars != 0 {
            xt = args_unknown(f, pars, f.ast.at.d[g])
            if f.ast.k.d[g] == N_INST() { args_written(f, c, g, x, xt) }
        } else { if f.ast.k.d[g] == N_INST() { args_wrong(f, g, x, list_len(f.ast, f.ast.b.d[g]), 0) } }
        f.ast.rf.d[g] = r
        if item_spread(f, n) && f.lang.d[LANG_NAMED()] != 0 { return item_call(f, c, n, g, item_type(f, x, xt), want) }
        f.ast.rf.d[n] = r
        return call_fn(f, c, n, x, xt, 0, want)
    }
    if k == RK_VARIANT() {
        f.ast.rf.d[g] = ref_make(RK_VARIANT(), variant_number(x))
        return call_variant(f, c, n, enum_want(f, variant_decl(x), n, want), variant_number(x))
    }
    if k == RK_TYPE() { return call_type(f, c, n, g, type_open(f, c, g, x), want) }
    msg_module_value(f, c, g)
    return call_bad(f, c, n)
}

fn call_field(mut f: Front, mut c: Check, n: int, g: int, want: int) -> int {
    let x = f.ast.a.d[g]
    let name = f.ast.b.d[g]
    if name == 0 { return call_bad(f, c, n) }
    if x == 0 {
        if want != 0 {
            let w = want_inner(f, want)
            if f.ty.kind.d[w] == K_NOM() {
                let i = variant_like(f, f.ty.a.d[w], name)
                if i >= 0 { variant_spelled(f, c, g, w, i) ; return call_variant(f, c, n, w, i) }
            }
        }
        msg_dot_name(f, c, g, name)
        return call_bad(f, c, n)
    }
    if name_is(f.nm, name, "is_empty") && list_len(f.ast, f.ast.b.d[n]) == 0 {
        // v.fields.is_empty() is v.fields.len() == 0
        f.ast.b.d[g] = NM_LEN()
        let none = meta_count(f, c, n, g)
        if none >= 0 {
            let call1 = node3(f.ast, N_CALL(), f.ast.at.d[n], f.ast.to.d[n], g, 0, 0)
            f.ast.rf.d[call1] = f.ast.rf.d[n]
            f.ast.xt.d[call1] = f.ast.xt.d[n]
            f.ast.ty.d[call1] = TY_INT()
            let zero = node3(f.ast, N_INT(), f.ast.at.d[n], f.ast.to.d[n], 0, 0, 0)
            f.ast.ty.d[zero] = TY_INT()
            f.ast.k.d[n] = N_BIN()
            f.ast.a.d[n] = OP_EQ()
            f.ast.b.d[n] = call1
            f.ast.c.d[n] = zero
            f.ast.rf.d[n] = 0
            f.ast.xt.d[n] = 0
            return typed(f, c, n, TY_BOOL())
        }
        f.ast.b.d[g] = name
    }
    let many = meta_count(f, c, n, g)
    if many >= 0 { return many }
    let p = path_of(f, c, x)
    if p < 0 { return call_bad(f, c, n) }
    if p > 0 {
        if rk(p) == RK_TYPE() { return call_static(f, c, n, g, rnum(p), name, want) }
        return call_in_module(f, c, n, g, g, rnum(p), name, want)
    }
    if f.ast.k.d[x] == N_NAME() && f.ast.a.d[x] == FW_CONSOLE() {
        let out = call_console(f, c, n, g, x, name, want)
        if out >= 0 { return out }
    }
    if f.ast.k.d[x] == N_CALL() {
        let e = entry_call(f, c, n, g, want)
        if e >= 0 { return e }
        c.us.needless = x
    }
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    return call_method(f, c, n, g, x, t, want)
}

// The function `name` of a module; g = node that names it, fld = the N_FIELD in it
fn call_in_module(mut f: Front, mut c: Check, n: int, g: int, fld: int, node: int, name: int, want: int) -> int {
    let r = mod_find(f, node, name, c.module, name_at(f, fld))
    if r > 0 { return call_ref(f, c, n, g, r, want) }
    if r == 0 { msg_no_member_mod(f, c, fld, node, name) }
    return call_bad(f, c, n)
}

// A heap of (priority, value) pairs gives the highest priority first.
// The ordinary constructor is checked again after the spelling change.
fn pair_heap(mut f: Front, c: Check, n: int, g: int, x: int) -> bool {
    if !name_is(f.nm, f.ast.a.d[x], "Heap") || f.ast.b.d[n] != 0 { return false }
    let args = f.ast.b.d[g]
    if list_len(f.ast, args) != 1 { return false }
    let t = list_at(f.ast, args, 0)
    if f.ast.k.d[t] != Y_TUPLE() || list_len(f.ast, f.ast.a.d[t]) != 2 { return false }
    let name = name_of_str(f.nm, "MaxHeap")
    let d = name_decl(f, c.module, name, f.ast.at.d[x])
    return d > 0 && pkg_of(f, d) == 1 && c.vis.d[name] == 0
}

// f<int>(x), List<int>(), json.read<T>(text), x.parse<int>()
fn call_inst(mut f: Front, mut c: Check, n: int, g: int, want: int) -> int {
    let p = path_of(f, c, g)
    if p < 0 { return call_bad(f, c, n) }
    if p > 0 { return call_type(f, c, n, g, rnum(p), want) }
    let x = f.ast.a.d[g]
    let k = f.ast.k.d[x]
    if k == N_NAME() {
        let name = f.ast.a.d[x]
        if c.vis.d[name] == 0 {
            let r = name_find(f, c.module, name, f.ast.at.d[x])
            if r > 0 { return call_ref(f, c, n, g, r, want) }
            if r == 0 && pair_heap(f, c, n, g, x) {
                foreign_instead(f, x, name, "MaxHeap")
                return call_bad(f, c, n)
            }
            if r == 0 { unknown_name(f, c, x, name) }
            return call_bad(f, c, n)
        }
    }
    if k == N_FIELD() {
        let obj = f.ast.a.d[x]
        let name2 = f.ast.b.d[x]
        let q = path_of(f, c, obj)
        if obj == 0 {
            // .name<T>(…): a choice of an enum has no type arguments
            if want == 0 { msg_dot_name(f, c, x, name2) } else { msg_no_generics(f, c, g) }
            return call_bad(f, c, n)
        }
        if q < 0 { return call_bad(f, c, n) }
        if q > 0 {
            if rk(q) == RK_TYPE() { return call_static(f, c, n, x, rnum(q), name2, want) }
            return call_in_module(f, c, n, g, x, rnum(q), name2, want)
        }
        let t = ty_head(f.ty, check_hint(f, c, obj, 0))
        return call_method(f, c, n, x, obj, t, want)
    }
    let value = ty_head(f.ty, check_hint(f, c, x, 0))
    let result = call_object(f, c, n, x, value, want)
    if result >= 0 { return result }
    msg_no_generics(f, c, g)
    return call_bad(f, c, n)
}

// T.name(...): a variant, a function of the type or of its bounds
fn call_static(mut f: Front, mut c: Check, n: int, g: int, t: int, name: int, want: int) -> int {
    if t == TY_ERR() { return call_bad(f, c, n) }
    let k = f.ty.kind.d[t]
    if k == K_NOM() {
        let d = f.ty.a.d[t]
        if f.de.kind.d[d] == D_ENUM() {
            let i = variant_find(f, d, name)
            if i >= 0 {
                f.ast.rf.d[g] = ref_make(RK_VARIANT(), i)
                return call_variant(f, c, n, enum_same(f, t, want), i)
            }
        }
    }
    if k == K_TRAIT() {
        // Trait.name(x): the first argument decides whose function it is
        let m = member_find(f, f.ty.a.d[t], name)
        if m != 0 { if f.de.kind.d[m] == D_FN() { return call_ref(f, c, n, g, ref_make(RK_DECL(), m), want) } }
    }
    let count = member_of(f, c, t, name, g)
    if count == 0 && name == c.nm.d[CN_ATTR()] { return meta_attr(f, c, n, g) }
    if count == 0 { return static_else(f, c, n, g, t, name, want) }
    let h = c.us.got.d[0]
    let xt = c.us.got.d[1]
    if count > 1 { msg_ambiguous(f, c, g, t, name) ; return call_bad(f, c, n) }
    if f.de.kind.d[h] != D_FN() { return call_value(f, c, n, g, ty_head(f.ty, ref_member(f, c, g, h, xt)), want) }
    let gi = f.ast.a.d[n]
    if f.ast.k.d[gi] == N_INST() { args_written(f, c, gi, h, xt) }
    f.ast.rf.d[g] = ref_make(RK_DECL(), h)
    f.ast.rf.d[n] = ref_make(RK_DECL(), h)
    if builtin_no(f, h) == B_BITS() && xt != 0 { return call_bits(f, c, n, h, xt, t) }
    return call_fn(f, c, n, h, xt, 0, want)
}

// T.bits(x) keeps the bits, so x is as large as T: a constant takes the float or integer type of this size
fn call_bits(mut f: Front, mut c: Check, n: int, h: int, xt: int, t: int) -> int {
    let from = tl_at(f.ty, xt, tl_len(f.ty, xt) - 1)
    let size = number_bits(t)
    let list = f.ast.b.d[n]
    if list_len(f.ast, list) == 1 {
        let x = f.ast.a.d[list_at(f.ast, list, 0)]
        mut lit = x
        if f.ast.k.d[x] == N_UN() { lit = f.ast.b.d[x] }
        if f.ast.k.d[lit] == N_FLOAT() || (f.ast.k.d[lit] == N_INT() && is_int_ty(t)) {
            mut to = TY_F64()
            if size == 32 { to = TY_F32() }
            if size == 16 { to = TY_F16() }
            unify(f, from, to)
        }
        if f.ast.k.d[lit] == N_INT() && is_float_ty(t) {
            mut whole = TY_U64()
            if size == 32 { whole = TY_U32() }
            if size == 16 { whole = TY_U16() }
            unify(f, from, whole)
        }
    }
    let r = call_fn(f, c, n, h, xt, 0, 0)
    let u = ty_head(f.ty, from)
    // The size of a type parameter is known where the function is used
    if u >= TY_I8() && u <= TY_F64() && size != 0 && number_bits(u) != size {
        let d = err_at(f, 328, n)
        tell_ty(f, u)
        say(f, " has ")
        say_int(f, number_bits(u))
        say(f, " bits, ")
        tell_ty(f, t)
        say(f, " has ")
        say_int(f, size)
        why(f, d, f.ast.at.d[f.ast.a.d[n]])
        say(f, "`bits` keeps every bit, so both types have the same size")
    }
    return r
}

fn number_bits(t: int) -> int {
    if is_int_ty(t) { return int_bits(t) }
    if t == TY_F64() { return 64 }
    if t == TY_F32() { return 32 }
    return if is_float_ty(t) { 16 } else { 0 }
}

// Functions that types have without declaring them, and the usual mistakes
fn static_else(mut f: Front, mut c: Check, n: int, g: int, t: int, name: int, want: int) -> int {
    let list = f.ast.b.d[n]
    if (name == c.nm.d[CN_FROM_INT()] || name == c.nm.d[CN_FROM()]) && is_plain_enum(f, t) && list_len(f.ast, list) == 1 {
        // Level.from(5): Level?
        check_to(f, c, f.ast.a.d[list_at(f.ast, list, 0)], TY_INT(), WHY_COUNT(), n)
        return refer(f, c, n, RK_TYPE(), nom1(f, LANG_OPTION(), t))
    }
    if name == c.nm.d[CN_NEW()] && f.ty.kind.d[t] == K_NOM() {
        // Point.new(1, 2) without such a function: the construction is meant
        let x = err(f, 205, f.ast.at.d[g], f.ast.to.d[g])
        tell_ty(f, t)
        say(f, " has no function `new`; the name of the type makes a value")
        why(f, x, decl_at(f, f.ty.a.d[t]))
        say_decl(f, f.ty.a.d[t])
        fix(f, x, name_at(f, g) - 1, f.ast.to.d[g], 1)
        return call_type(f, c, n, g, t, want)
    }
    msg_no_static(f, c, g, t, name)
    return call_bad(f, c, n)
}

// ---- T(...) ---------------------------------------------------------------------------------------------------------------
fn call_type(mut f: Front, mut c: Check, n: int, g: int, t: int, want: int) -> int {
    if t == TY_ERR() { return call_bad(f, c, n) }
    let k = f.ty.kind.d[t]
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    if (t >= TY_CHAR() && t <= TY_F64()) || (k == K_PAR() && number_bound(f, t)) {
        if count == 1 { return ck_cast(f, c, n, t, f.ast.a.d[list_at(f.ast, list, 0)]) }
        msg_cast_count(f, c, n, t, count)
        args_any(f, c, n)
        return typed(f, c, n, t)
    }
    if t == TY_STR() || t == TY_BOOL() { return call_text(f, c, n, g, t) }
    if k == K_SIMD() { return call_lanes(f, c, n, t, list, count) }
    if k != K_NOM() { msg_not_made(f, c, n, g, t) ; return call_bad(f, c, n) }
    let d = f.ty.a.d[t]
    sig(f, d)
    if f.de.kind.d[d] == D_ENUM() { return call_enum(f, c, n, g, t, d) }
    if is_string(f, t) && count == 1 { return call_text(f, c, n, g, t) }
    let made = enum_same(f, t, want)
    if new_of(f, c, n, d) {
        if member_of(f, c, made, c.nm.d[CN_NEW()], g) == 1 {
            let h = c.us.got.d[0]
            let xt = c.us.got.d[1]
            f.ast.rf.d[n] = ref_make(RK_DECL(), h)
            f.ast.rf.d[g] = RK_TYPE()
            return call_fn(f, c, n, h, xt, 0, want)
        }
    }
    f.ast.rf.d[n] = RK_NEW()
    f.ast.rf.d[g] = RK_TYPE()
    typed(f, c, n, made)
    fields_fill(f, c, n, made, d, info(f, d, I_FIELDS()), info(f, d, I_NFIELDS()))
    bounds_wait(f, c, n, info(f, d, I_GENS()), f.ty.b.d[made])
    return ty_head(f.ty, made)
}

// Does T(...) mean the function T.new? It does where the fields cannot be seen from here, or where the arguments cannot be the fields
fn new_of(mut f: Front, mut c: Check, n: int, d: int) -> bool {
    if tab_get(f.ix.tab, KT_METHOD(d * 32 + K_NOM()), c.nm.d[CN_NEW()]) == 0 { return false }
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let first = info(f, d, I_FIELDS())
    mut need = 0
    for i in irange(0, info(f, d, I_NFIELDS())) {
        let r = first + i * FI_SIZE()
        if !field_near(f, c, d, r) { return true }
        if f.de.pool.d[r + FI_DEFAULT()] == 0 { need += 1 }
    }
    if pkg_of(f, d) != 1 { return false }
    for j in irange(0, count) {
        let a = list_at(f.ast, list, j)
        if f.ast.b.d[a] != 0 || f.ast.c.d[a] == 1 { return false }
    }
    return count < need
}

fn tell_enum_from(mut f: Front, d: int, v: int) {
    say_name(f, f.de.name.d[d])
    say(f, ".from_int(")
    say_node(f, v)
    say(f, ").unwrap()")
}

fn call_enum(mut f: Front, mut c: Check, n: int, g: int, t: int, d: int) -> int {
    if f.ast.at.d[n] < f.ast.at.d[g] && list_len(f.ast, f.ast.b.d[n]) == 1 {
        // d as Cat
        let v = f.ast.a.d[list_at(f.ast, f.ast.b.d[n], 0)]
        let u = ty_head(f.ty, check_hint(f, c, v, 0))
        if u == TY_ERR() { return typed(f, c, n, t) }
        let x0 = err(f, 308, f.ast.at.d[n], f.ast.to.d[n])
        tell_ty(f, ty_shown(f, u))
        say(f, " does not become ")
        tell_a(f, t)
        why(f, x0, decl_at(f, d))
        say_decl(f, d)
        if is_plain_enum(f, t) && (is_int_ty(u) || var_class(f, u) == VC_INT()) { fix_node(f, x0, n, 0) ; tell_enum_from(f, d, v) }
        return typed(f, c, n, t)
    }
    let x = err(f, 317, f.ast.at.d[n], f.ast.to.d[n])
    tell_name(f, f.de.name.d[d])
    say(f, " is an enum; a value is made with one of its variants")
    why(f, x, decl_at(f, d))
    say_decl(f, d)
    if is_plain_enum(f, t) && list_len(f.ast, f.ast.b.d[n]) == 1 {
        fix(f, x, f.ast.to.d[g], f.ast.to.d[g], 0)
        say(f, ".from_int")
    }
    args_any(f, c, n)
    return typed(f, c, n, t)
}

// str(x), String(x), bool(x)
fn call_text(mut f: Front, mut c: Check, n: int, g: int, t: int) -> int {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    if count != 1 {
        if count == 0 && t != TY_BOOL() {
            let x0 = err(f, 317, f.ast.at.d[n], f.ast.to.d[n])
            say(f, "a text is written between quotes")
            fix(f, x0, f.ast.at.d[n], f.ast.to.d[n], 1)
            put(f.dg.text, 34)
            put(f.dg.text, 34)
        } else { msg_cast_count(f, c, n, t, count) }
        args_any(f, c, n)
        return typed(f, c, n, t)
    }
    let a = f.ast.a.d[list_at(f.ast, list, 0)]
    let u = ty_head(f.ty, check_hint(f, c, a, 0))
    typed(f, c, n, t)
    if u == TY_ERR() || u == TY_NEVER() { return t }
    if t != TY_BOOL() && text_in_sum(f, c, n, a, u) { return t }
    let x = err(f, 206, f.ast.at.d[n], f.ast.to.d[n])
    if t == TY_BOOL() {
        say(f, "a condition is written as a comparison")
        fix(f, x, f.ast.at.d[n], f.ast.to.d[n], b2i(is_int_ty(u)))
        say_operand(f, a)
        if is_text(f, u) { say(f, ".len()") }
        say(f, " != 0")
        return t
    }
    if is_text(f, u) {
        say(f, "this is a text already")
        fix(f, x, f.ast.at.d[n], f.ast.to.d[n], 1)
        say_source(f, f.ast.at.d[a], f.ast.to.d[a])
        return t
    }
    say(f, "a value becomes a text inside of an f-text")
    fix(f, x, f.ast.at.d[n], f.ast.to.d[n], 1)
    say_ftext(f, a)
    return t
}

// Show.to_string() gives String, interpolation gives str. They are interchangeable
// in a sum with a text literal: + freezes both sides and always gives str.
fn text_in_sum(mut f: Front, mut c: Check, n: int, x: int, t: int) -> bool {
    if !is_number(f, t) || f.lang.d[LANG_SHOW()] == 0 { return false }
    let b = around(f, n)
    if f.ast.k.d[b] != N_BIN() || f.ast.a.d[b] != OP_ADD() { return false }
    let left = f.ast.b.d[b]
    let right = f.ast.c.d[b]
    if !(left == n && f.ast.k.d[right] == N_STR() || right == n && f.ast.k.d[left] == N_STR()) { return false }
    mut ty = t
    if var_class(f, t) == VC_INT() { ty = TY_INT() }
    if var_class(f, t) == VC_FLOAT() { ty = TY_F64() }
    if method_find(f, ty, name_of_str(f.nm, "to_string"), c.us.got) != 1 { return false }
    if f.de.own.d[c.us.got.d[0]] != f.lang.d[LANG_SHOW()] { return false }
    let d = err_at(f, 205, n)
    say(f, "use `.to_string()` to join a number with text")
    fix_node(f, d, n, 1)
    if rk(f.ast.rf.d[x]) == RK_LOCAL() { say_node(f, x) } else { say_operand(f, x) }
    say(f, ".to_string()")
    return true
}

// f"{x}" for the text of node a
fn say_ftext(mut f: Front, a: int) {
    put(f.dg.text, 102)
    put(f.dg.text, 34)
    put(f.dg.text, 123)
    say_source(f, f.ast.at.d[a], f.ast.to.d[a])
    put(f.dg.text, 125)
    put(f.dg.text, 34)
}

// simd<f32, 4>(x): all lanes equal; with four arguments one for each lane
fn call_lanes(mut f: Front, mut c: Check, n: int, t: int, list: int, count: int) -> int {
    f.ast.rf.d[n] = RK_NEW()
    let e = ty_head(f.ty, f.ty.a.d[t])
    for i in irange(0, count) { check_to(f, c, f.ast.a.d[list_at(f.ast, list, i)], e, WHY_LANE(), n) }
    let size = ty_head(f.ty, f.ty.b.d[t])
    if count != 1 && f.ty.kind.d[size] == K_NUM() { if f.ty.a.d[size] != count { msg_lanes(f, c, n, t, count) } }
    return typed(f, c, n, t)
}

// ---- variants ----------------------------------------------------------------------------------------------------------------
fn call_variant(mut f: Front, mut c: Check, n: int, e: int, i: int) -> int {
    let d = f.ty.a.d[e]
    sig(f, d)
    f.ast.rf.d[n] = ref_make(RK_VARIANT(), i)
    f.ast.rf.d[f.ast.a.d[n]] = ref_make(RK_VARIANT(), i)
    typed(f, c, n, e)
    let r = variant_rec(f, d, i)
    let nf = f.de.pool.d[r + VI_NFIELDS()]
    if nf == 0 {
        msg_variant_bare(f, c, n, d, i)
        args_any(f, c, n)
        return e
    }
    fields_fill(f, c, n, e, d, f.de.pool.d[r + VI_FIELDS()], nf)
    return ty_head(f.ty, e)
}

// ---- parts given in parentheses -------------------------------------------------------------------------------------------------
// The part of the declaration that an argument is for; -1 = none. `at` = its position among those without a name
fn part_of(f: Front, name: int, at: int, first: int, nf: int) -> int {
    if name == 0 {
        if at < nf { return at }
        return 0 - 1
    }
    for m in irange(0, nf) { if f.de.pool.d[first + m * FI_SIZE() + FI_NAME()] == name { return m } }
    return 0 - 1
}

// Arguments of n against nf fields from `first` on of the type t (declaration d). Closures come after the others
fn fields_fill(mut f: Front, mut c: Check, n: int, t: int, d: int, first: int, nf: int) {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let from = c.out.n
    for i in irange(0, nf) { ints_push(c.out, 0) }
    mut old = 0
    mut extra = 0
    mut seat = 0
    mut wrong = 0
    mut later = false
    for j in irange(0, count) {
        let a = list_at(f.ast, list, j)
        let x = f.ast.a.d[a]
        let name = f.ast.b.d[a]
        if f.ast.c.d[a] == 1 {
            old = a
            check_to(f, c, x, t, WHY_OLD(), n)
            field_rest(f, c, a, d, first, nf)
        } else {
            mut k = part_of(f, name, seat, first, nf)
            if name == 0 { seat += 1 }
            if k < 0 {
                if name == 0 { extra += 1 } else {
                    k = part_renamed(f, first, nf, name, f.ast.at.d[a])
                    // Which parts are free is known behind the last argument
                    if k < 0 { if wrong == 0 { wrong = a } else { k = msg_no_part(f, c, a, name, t, d, first, nf) } }
                }
            }
            if k >= 0 { if c.out.d[from + k] != 0 { msg_part_twice(f, c, a, f.de.pool.d[first + k * FI_SIZE() + FI_NAME()]) ; k = 0 - 1 } }
            if k < 0 { arg_any(f, c, x) } else {
                let r = first + k * FI_SIZE()
                if name == 0 { note_position(f, c, x, first, nf, k) }
                if !field_near(f, c, d, r) { msg_hidden(f, c, a, d, r) }
                c.out.d[from + k] = a
                f.ast.rf.d[a] = ref_make(RK_FIELD(), k)
                if f.ast.k.d[x] == N_CLOSURE() { later = true } else { field_give(f, c, x, t, d, r) }
            }
        }
    }
    if later {
        for q in irange(0, nf) {
            let b = c.out.d[from + q]
            if b != 0 { if f.ast.k.d[f.ast.a.d[b]] == N_CLOSURE() { field_give(f, c, f.ast.a.d[b], t, d, first + q * FI_SIZE()) } }
        }
    }
    mut missing = 0
    if old == 0 {
        mut defaults = false
        for s in irange(0, nf) {
            if c.out.d[from + s] == 0 {
                if f.de.pool.d[first + s * FI_SIZE() + FI_DEFAULT()] == 0 { missing += 1 } else { defaults = true }
            }
        }
        // Library field initializers have a body too. Check them before
        // lowering and account for the calls that a default makes.
        if defaults { use_decl(f, c, d, n) }
    }
    if wrong != 0 { if part_free(f, c, wrong, t, d, first, nf, from) { missing -= 1 } }
    if missing > 0 || extra > 0 { msg_parts(f, c, n, d, first, nf, from, missing + extra * 65536) }
    c.out.n = from
}

// S(..old) would copy fields that cannot be reached from here
fn field_rest(mut f: Front, mut c: Check, a: int, d: int, first: int, nf: int) {
    if f.de.kind.d[d] != D_STRUCT() { return }
    for i in irange(0, nf) {
        let r = first + i * FI_SIZE()
        if !field_near(f, c, d, r) { msg_hidden(f, c, a, d, r) ; return }
    }
}

fn field_give(mut f: Front, mut c: Check, x: int, t: int, d: int, r: int) {
    let ft = field_type(f, ty_head(f.ty, t), d, r)
    if f.ast.k.d[x] == N_MUT() {
        msg_mut_extra(f, c, x)
        let y = f.ast.a.d[x]
        check_to(f, c, y, ft, WHY_FIELD(), f.de.pool.d[r + FI_NODE()])
        f.ast.ty.d[x] = seen_type(f, y)
        return
    }
    check_to(f, c, x, ft, WHY_FIELD(), f.de.pool.d[r + FI_NODE()])
}

// S(y, x) where the parts are called x and y: probably exchanged
fn note_position(mut f: Front, mut c: Check, x: int, first: int, nf: int, k: int) {
    if f.ast.k.d[x] != N_NAME() || nf > 64 { return }
    let name = f.ast.a.d[x]
    let mine = f.de.pool.d[first + k * FI_SIZE() + FI_NAME()]
    if mine == name || mine == 0 || part_of(f, name, nf, first, nf) < 0 { return }
    let d = err(f, 1405, f.ast.at.d[x], f.ast.to.d[x])
    tell_name(f, name)
    say(f, " is given for the part ")
    tell_name(f, mine)
    say(f, ", and another part has its name")
    why(f, d, f.ast.at.d[f.de.pool.d[first + k * FI_SIZE() + FI_NODE()]])
    say(f, "positions follow the declaration")
    fix(f, d, f.ast.at.d[x], f.ast.at.d[x], 0)
    say_name(f, name)
    say(f, ": ")
}

// ---- functions ---------------------------------------------------------------------------------------------------------------------
// Type of parameter i with the type arguments put in; a run that may be changed is an exclusive run
fn par_type(mut f: Front, d: int, i: int, pars: int, xt: int) -> int {
    mut t = tl_at(f.ty, info(f, d, I_PARAMS()), i)
    if xt != 0 { t = ty_subst(f.ty, t, pars, xt) }
    if f.ty.kind.d[t] == K_RUN() { if param_mut(f, d, i) { return ty_make(f.ty, K_MRUN(), f.ty.a.d[t], 0) } }
    return t
}

// Function d is called in n with the type arguments xt; obj = node of the receiver, which is checked already, or 0
// Tensor.from([[1, 2], [3, 4]]): the literal says the shape, so it is Tensor.from([1, 2, 3, 4], [2, 2])
fn rows_literal(mut f: Front, mut c: Check, n: int, d: int) {
    let own = f.de.own.d[d]
    if own == 0 { return }
    if f.de.kind.d[own] != D_IMPL() { return }
    if !is_nom(f, impl_self(f, own), f.lang.d[LANG_TENSOR()]) { return }
    let a = list_at(f.ast, f.ast.b.d[n], 0)
    let x = f.ast.a.d[a]
    if f.ast.k.d[x] != N_ARRAY() || f.ast.b.d[a] != 0 || f.ast.c.d[a] != 0 { return }
    let base = c.work.n
    mut dims = 0
    mut sizes = ints_new(8)
    ints_push(c.work, x)
    mut from = base
    while from < c.work.n && f.ast.k.d[c.work.d[from]] == N_ARRAY() && dims < 8 {
        // One more level: all rows have the same length
        let end = c.work.n
        let count = list_len(f.ast, f.ast.a.d[c.work.d[from]])
        for i in irange(from, end) {
            let y = c.work.d[i]
            if f.ast.k.d[y] != N_ARRAY() || list_len(f.ast, f.ast.a.d[y]) != count {
                let e = err_at(f, 321, y)
                say(f, "the rows of a tensor have one length, ")
                say_int(f, count)
                why_node(f, e, c.work.d[from])
                say(f, "the first row")
                c.work.n = base
                return
            }
        }
        for j in irange(from, end) {
            let r = f.ast.a.d[c.work.d[j]]
            for q in irange(0, count) { ints_push(c.work, list_at(f.ast, r, q)) }
        }
        ints_push(sizes, count)
        dims += 1
        from = end
        if count == 0 { break }
    }
    let at = f.ast.at.d[x]
    let to = f.ast.to.d[x]
    let items = node3(f.ast, N_ARRAY(), at, to, list_of(f.ast, c.work, from), 0, 0)
    c.work.n = base
    for s in irange(0, dims) { let sz = node3(f.ast, N_INT(), at, to, sizes.d[s], 0, 0) ; ints_push(c.work, sz) }
    let shape = node3(f.ast, N_ARRAY(), at, to, list_of(f.ast, c.work, base), 0, 0)
    c.work.n = base
    let one = node3(f.ast, N_ARG(), at, to, items, 0, 0)
    let two = node3(f.ast, N_ARG(), at, to, shape, 0, 0)
    ints_push(c.work, one)
    ints_push(c.work, two)
    ints_set(f.ast.b, n, list_of(f.ast, c.work, base))
    c.work.n = base
}

// print(a, b): the second parameter is `end` and needs its name; several values are one f-string. False: nothing is wrong
fn print_many(mut f: Front, n: int, d: int) -> bool {
    let name = f.de.name.d[d]
    if pkg_of(f, d) != 1 || f.de.own.d[d] != 0 || !(name_is(f.nm, name, "print") || name_is(f.nm, name, "eprint")) { return false }
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    mut many = 0
    for i in irange(0, count) { if f.ast.b.d[list_at(f.ast, list, i)] == 0 { many += 1 } }
    if many < 2 { return false }
    let x = err_at(f, 205, n)
    tell_name(f, name)
    say(f, " takes one value; several stand in one f-string, and `end` is written with its name")
    fix_node(f, x, n, 1)
    say_name(f, name)
    say(f, "(f")
    put(f.dg.text, 34)
    mut first = true
    for j in irange(0, count) {
        let a = list_at(f.ast, list, j)
        let v = f.ast.a.d[a]
        if f.ast.b.d[a] == 0 {
            if !first { say(f, " ") }
            first = false
            let k = f.ast.k.d[v]
            let from = f.ast.at.d[v]
            let to = f.ast.to.d[v]
            if k == N_FSTR() && f.src.text.d[from + 1] == 34 && f.src.text.d[from + 2] != 34 { say_source(f, from + 2, to - 1) } else {
                if k == N_STR() && f.src.text.d[from] == 34 && f.src.text.d[from + 1] != 34 {
                    // Braces are letters in a plain text
                    for q in irange(from + 1, to - 1) { let ch = f.src.text.d[q] ; if ch == 123 || ch == 125 { put(f.dg.text, ch) } ; put(f.dg.text, ch) }
                } else { put(f.dg.text, 123) ; say_node(f, v) ; put(f.dg.text, 125) }
            }
        }
    }
    put(f.dg.text, 34)
    for m in irange(0, count) { let e = list_at(f.ast, list, m) ; if f.ast.b.d[e] != 0 { say(f, ", ") ; say_node(f, e) } }
    say(f, ")")
    return true
}

// json.parse(text, Note): a type where no parameter takes one is a type argument, json.parse<Note>(text)
fn type_moved(mut f: Front, mut c: Check, n: int, d: int, xt: int) -> bool {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let a = list_at(f.ast, list, count - 1)
    let x = f.ast.a.d[a]
    let g = f.ast.a.d[n]
    let mine = tl_len(f.ty, info(f, d, I_GENS()))
    mut head = x
    if f.ast.k.d[x] == N_INST() { head = f.ast.a.d[x] }
    if mine != 1 || f.ast.k.d[head] != N_NAME() || f.ast.k.d[g] == N_INST() { return false }
    if !is_capital(f, f.ast.a.d[head]) || c.vis.d[f.ast.a.d[head]] != 0 { return false }
    // This is only a probe for a misplaced type argument. A value
    // such as Auto needs its parameter's expected enum to disambiguate
    // it. Check a non-type normally in arg_to, including all errors.
    let mark = diags_mark(f)
    mut r = name_find(f, c.module, f.ast.a.d[head], f.ast.at.d[head])
    if rk(r) != RK_TYPE() { diags_drop(f, mark) ; return false }
    if head != x && rk(r) == RK_TYPE() { r = path_of(f, c, x) }
    if rk(r) != RK_TYPE() || rnum(r) == 0 { return false }
    if f.ty.kind.d[rnum(r)] == K_TRAIT() { return false }
    let e = err_at(f, 1561, n)
    say(f, "a type stands between angle brackets behind the name of the function")
    fix_node(f, e, n, 1)
    say_node(f, g)
    say(f, "<")
    say_node(f, x)
    say(f, ">(")
    let base = c.work.n
    for i in irange(0, count - 1) { if i > 0 { say(f, ", ") } ; say_node(f, list_at(f.ast, list, i)) ; ints_push(c.work, list_at(f.ast, list, i)) }
    say(f, ")")
    ints_set(f.ast.b, n, list_of(f.ast, c.work, base))
    unify(f, tl_at(f.ty, xt, tl_len(f.ty, xt) - 1), type_open(f, c, x, rnum(r)))
    return true
}

// std.json.stringify when d is std.json.write, 0 = something else is called
fn stringify_of(mut f: Front, c: Check, n: int, d: int) -> int {
    if !name_is(f.nm, f.de.name.d[d], "write") || f.ast.k.d[f.ast.a.d[n]] != N_FIELD() || f.de.own.d[d] != 0 { return 0 }
    let list = f.ast.b.d[n]
    if f.ast.k.d[f.ast.a.d[list_at(f.ast, list, 0)]] == N_MUT() { return 0 }
    let t = tab_first(f.ix.tab, KT_MODULE(f.de.mod.d[d]), name_of_str(f.nm, "stringify"))
    if t < 0 { return 0 }
    return f.ix.tab.val.d[t]
}

fn call_fn(mut f: Front, mut c: Check, n: int, d: int, xt: int, obj: int, want: int) -> int {
    sig(f, d)
    if f.de.state.d[d] < 2 { return call_bad(f, c, n) }
    use_decl(f, c, d, n)
    if xt != 0 && list_len(f.ast, f.ast.b.d[n]) == 1 && f.lang.d[LANG_TENSOR()] != 0 { if name_is(f.nm, f.de.name.d[d], "from") { rows_literal(f, c, n, d) } }
    mut list = f.ast.b.d[n]
    mut count = list_len(f.ast, list)
    if count > 1 && xt != 0 && obj == 0 { if print_many(f, n, d) { args_any(f, c, n) ; for q in irange(0, tl_len(f.ty, xt)) { vars_error(f, tl_at(f.ty, xt, q)) } ; return typed(f, c, n, TY_UNIT()) } }
    if count == 1 && xt != 0 && obj == 0 && pkg_of(f, d) == 1 {
        let text = stringify_of(f, c, n, d)
        if text != 0 {
            // json.write(x) of earlier drafts, of Go and of others: with one value it is the function that gives the text
            let g0 = f.ast.a.d[n]
            let e0 = err(f, 205, name_at(f, g0), f.ast.to.d[g0])
            say(f, "`write` puts the text into a writer; the text of one value is made by `stringify`")
            fix(f, e0, name_at(f, g0), f.ast.to.d[g0], 1)
            say_name(f, f.de.name.d[text])
            return call_ref(f, c, n, g0, ref_make(RK_DECL(), text), want)
        }
    }
    if count > 0 && xt != 0 && info(f, d, I_NPAR()) > 0 { if type_moved(f, c, n, d, xt) { list = f.ast.b.d[n] ; count = list_len(f.ast, list) } }
    let np = info(f, d, I_NPAR())
    let skip = b2i(obj != 0)
    mut pars = 0
    if xt != 0 {
        pars = fn_pars(f, d)
        args_defaults(f, d, pars, xt)
        f.ast.xt.d[n] = xt
        ints_push(c.us.insts, n)
    }
    mut plain = count + skip == np
    if xt != 0 && want != 0 && plain { constant_takes(f, d, list, skip, pars, xt, ty_head(f.ty, want)) }
    for i in irange(0, count) {
        let a = list_at(f.ast, list, i)
        if f.ast.b.d[a] != 0 || f.ast.c.d[a] != 0 { plain = false }
    }
    if xt != 0 { item_bind(f, c, n, d, xt, pars, skip) }
    if xt == 0 && count > np - skip && count - (np - skip) <= 3 && np > skip {
        // add_light("sun", light): the argument that fits no parameter goes, wherever it stands
        if extra_dropped(f, c, n, d, skip) { plain = true }
    }
    let around = c.us.mp.recv
    c.us.mp.recv = obj
    if plain { args_plain(f, c, n, d, xt, pars, skip, want) } else {
        if xt != 0 && np == 0 && args_types(f, c, n, d, xt) { plain = true } else { args_named(f, c, n, d, xt, pars, skip, want) }
    }
    c.us.mp.recv = around
    // The closure given to lock holds the value: it may not wait
    if has_flag(f, d, DF_NO_WAIT()) { span_push(f, c, n, false) }
    mut rt = info(f, d, I_RESULT())
    if xt != 0 {
        mut good = bounds_wait(f, c, n, pars, xt)
        if !where_wait(f, c, n, d, pars, xt) { good = false }
        // Without the trait the result is no type to go on with
        if !good && (f.ty.flags.d[rt] & TF_PAR()) != 0 {
            for i in irange(0, tl_len(f.ty, xt)) { vars_error(f, tl_at(f.ty, xt, i)) }
            rt = TY_ERR()
        }
        rt = ty_subst(f.ty, rt, pars, xt)
    }
    return call_done(f, c, n, rt)
}

// bytes.fold(5381, |h, b| h *% 33 ^ b) where a u64 is wanted: the parameter that is the type of the result and that of a constant takes the
// whole number type that is wanted, before the constant makes it an int
fn constant_takes(mut f: Front, d: int, list: int, skip: int, pars: int, xt: int, want: int) {
    let rt = info(f, d, I_RESULT())
    if !is_int_ty(want) || f.ty.kind.d[rt] != K_PAR() { return }
    let v = ty_head(f.ty, ty_subst(f.ty, rt, pars, xt))
    if var_class(f, v) != VC_ANY() { return }
    for i in irange(0, list_len(f.ast, list)) {
        if tl_at(f.ty, info(f, d, I_PARAMS()), i + skip) == rt { if const_expr(f, f.ast.a.d[list_at(f.ast, list, i)]) { unify(f, v, want) ; return } }
    }
}

// The call is complete, its result has type rt
fn call_done(mut f: Front, mut c: Check, n: int, rt: int) -> int {
    let t = ty_head(f.ty, rt)
    typed(f, c, n, t)
    if t == TY_NEVER() { c.fl.dead = 1 }
    if f.ty.kind.d[t] == K_MUT() { return ty_head(f.ty, f.ty.a.d[t]) }
    return t
}

// size_of(T): types in the place of values are the type arguments
fn args_types(mut f: Front, mut c: Check, n: int, d: int, xt: int) -> bool {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let mine = tl_len(f.ty, info(f, d, I_GENS()))
    if count == 0 || count != mine { return false }
    for i in irange(0, count) {
        let x = f.ast.a.d[list_at(f.ast, list, i)]
        let p = path_of(f, c, x)
        if p <= 0 || rk(p) != RK_TYPE() { return false }
        f.ast.rf.d[list_at(f.ast, list, i)] = RK_TYPE()
        unify(f, tl_at(f.ty, xt, tl_len(f.ty, xt) - mine + i), rnum(p))
    }
    return true
}

// The usual case: one argument for each parameter, in order
// The type parameter that is the whole type of two parameters or more, as T in max(a: T, b: T), and that nobody knows yet; 0 = none
fn par_shared(mut f: Front, d: int, skip: int, count: int, pars: int, xt: int) -> int {
    let list = info(f, d, I_PARAMS())
    for i in irange(skip, skip + count) {
        let t = tl_at(f.ty, list, i)
        if f.ty.kind.d[t] == K_PAR() {
            for j in irange(i + 1, skip + count) {
                if tl_at(f.ty, list, j) == t {
                    if var_class(f, ty_head(f.ty, ty_subst(f.ty, t, pars, xt))) == VC_ANY() { return t }
                    return 0
                }
            }
        }
    }
    return 0
}

// One more argument for such a parameter: the common type so far
fn arg_shared(mut f: Front, mut c: Check, x: int, common: int) -> int {
    mut hint = 0
    if common > TY_NEVER() { hint = common }
    let t = check_hint(f, c, x, hint)
    ints_push(c.work, x)
    ints_push(c.work, t)
    if t == TY_ERR() || common == TY_ERR() { return TY_ERR() }
    let k = common_type(f, common, t)
    if k != 0 { return k }
    // The first one says what is wanted
    convert(f, c, x, t, common, WHY_OTHER(), c.work.d[c.work.n - 4])
    return TY_ERR()
}

// s.bytes().fold(5381, |h, b| h *% 33 ^ b) where a u64 is wanted: the wanted type reaches a result that only a constant has spoken for,
// before the closures are read
fn result_wanted(mut f: Front, d: int, pars: int, xt: int, want: int) {
    if want == 0 || xt == 0 { return }
    let w = want_inner(f, want)
    let r = ty_head(f.ty, ty_subst(f.ty, info(f, d, I_RESULT()), pars, xt))
    let class = var_class(f, r)
    if class == VC_INT() && (w == TY_U64() || w == TY_INT() || w == TY_F32() || w == TY_F64()) { var_bind(f, r, w) }
    if class == VC_FLOAT() && (w == TY_F32() || w == TY_F64()) { var_bind(f, r, w) }
}

// More arguments than parameters: leaves out those that no parameter takes, when the others fit in their order. The call goes on without them
fn extra_dropped(mut f: Front, mut c: Check, n: int, d: int, skip: int) -> bool {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let np = info(f, d, I_NPAR())
    let base = c.work.n
    mut i = skip
    mut gap = false
    for j in irange(0, count) {
        let a = list_at(f.ast, list, j)
        let x = f.ast.a.d[a]
        if f.ast.b.d[a] != 0 || f.ast.c.d[a] == 1 || f.ast.k.d[x] == N_CLOSURE() { c.work.n = base ; return false }
        mut suits = false
        if i < np {
            let w = ty_head(f.ty, tl_at(f.ty, info(f, d, I_PARAMS()), i))
            if f.ast.k.d[x] == N_MUT() { suits = param_mut(f, d, i) } else {
                let u = ty_head(f.ty, check_hint(f, c, x, w))
                let mark = trail_open(f)
                suits = u == TY_ERR() || (is_number(f, u) && is_number(f, w)) || (is_text(f, u) && is_text(f, w)) || unify(f, u, w)
                trail_close(f, mark, false)
            }
        }
        if suits { if c.work.n - base < j { gap = true } ; ints_push(c.work, a) ; i += 1 }
    }
    // Those at the end are the usual case, which has its message
    if i < np || !gap { c.work.n = base ; return false }
    let e = err_at(f, 314, n)
    tell_name(f, f.de.name.d[d])
    say(f, " takes ")
    say_count(f, np - skip, "argument")
    say(f, ", ")
    say_here(f, count)
    why(f, e, decl_at(f, d))
    say_decl(f, d)
    fix_node(f, e, n, 0)
    say_node(f, f.ast.a.d[n])
    say(f, "(")
    for q in irange(base, c.work.n) { if q > base { say(f, ", ") } ; say_node(f, c.work.d[q]) }
    say(f, ")")
    f.ast.b.d[n] = list_of(f.ast, c.work, base)
    return true
}

fn args_plain(mut f: Front, mut c: Check, n: int, d: int, xt: int, pars: int, skip: int, want: int) {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    mut later = false
    mut both = 0
    if xt != 0 && count > 1 { both = par_shared(f, d, skip, count, pars, xt) }
    let base = c.work.n
    mut common = TY_NEVER()
    for i in irange(0, count) {
        let a = list_at(f.ast, list, i)
        f.ast.rf.d[a] = ref_make(RK_FIELD(), i + skip)
        let k = f.ast.k.d[f.ast.a.d[a]]
        if k == N_CLOSURE() { later = true } else {
            if both != 0 && k != N_MUT() && tl_at(f.ty, info(f, d, I_PARAMS()), i + skip) == both && !param_mut(f, d, i + skip) {
                common = arg_shared(f, c, f.ast.a.d[a], common)
            } else { arg_give(f, c, a, d, i + skip, pars, xt) }
        }
    }
    if both != 0 {
        // The other arguments may have said what the parameter is
        let t = ty_head(f.ty, ty_subst(f.ty, both, pars, xt))
        if f.ty.kind.d[t] == K_VAR() && common != TY_ERR() { unify(f, t, common) } else { if f.ty.kind.d[t] != K_VAR() { common = t } }
        mut q = base
        while q < c.work.n {
            let have = c.work.d[q + 1]
            if common != TY_ERR() && have != TY_ERR() { convert(f, c, c.work.d[q], have, common, WHY_OTHER(), c.work.d[base]) }
            q += 2
        }
        c.work.n = base
    }
    if !later { return }
    result_wanted(f, d, pars, xt, want)
    if xt != 0 { bounds_early(f, c, n, pars, xt) }
    for j in irange(0, count) {
        let b = list_at(f.ast, list, j)
        if f.ast.k.d[f.ast.a.d[b]] == N_CLOSURE() { arg_give(f, c, b, d, j + skip, pars, xt) }
    }
}

// Names, defaults, a wrong number of arguments
fn args_named(mut f: Front, mut c: Check, n: int, d: int, xt: int, pars: int, skip: int, want: int) {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let np = info(f, d, I_NPAR())
    let from = c.out.n
    for i in irange(0, np) { ints_push(c.out, 0) }
    mut next = skip
    mut extra = 0
    mut later = false
    for j in irange(0, count) {
        let a = list_at(f.ast, list, j)
        let name = f.ast.b.d[a]
        let x = f.ast.a.d[a]
        mut p = 0 - 1
        if f.ast.c.d[a] == 1 { msg_spread(f, c, a) } else {
            if name == 0 {
                p = next
                next += 1
                if p >= np { extra += 1 ; p = 0 - 1 }
            } else {
                for m in irange(skip, np) { if f.ast.a.d[param_node(f, d, m)] == name { p = m } }
                if p < 0 { p = msg_no_param(f, c, a, name, d, skip) }
            }
        }
        if p >= 0 { if c.out.d[from + p] != 0 { msg_part_twice(f, c, a, f.ast.a.d[param_node(f, d, p)]) ; p = 0 - 1 } }
        f.ast.rf.d[a] = 0
        if p < 0 { arg_any(f, c, x) } else {
            c.out.d[from + p] = a
            f.ast.rf.d[a] = ref_make(RK_FIELD(), p)
            if f.ast.k.d[x] == N_CLOSURE() { later = true } else { arg_give(f, c, a, d, p, pars, xt) }
        }
    }
    if later {
        result_wanted(f, d, pars, xt, want)
        if xt != 0 { bounds_early(f, c, n, pars, xt) }
        for q in irange(skip, np) {
            let b = c.out.d[from + q]
            if b != 0 { if f.ast.k.d[f.ast.a.d[b]] == N_CLOSURE() { arg_give(f, c, b, d, q, pars, xt) } }
        }
    }
    mut missing = 0
    for s in irange(skip, np) { if c.out.d[from + s] == 0 && f.ast.c.d[param_node(f, d, s)] == 0 { missing += 1 } }
    if missing > 0 || extra > 0 {
        msg_count(f, c, n, d, skip, from, missing, extra)
        // What the arguments would have told is not asked for again
        for t in irange(0, tl_len(f.ty, xt)) { vars_error(f, tl_at(f.ty, xt, t)) }
    }
    c.out.n = from
}

// Argument a goes to parameter i of function d
fn arg_give(mut f: Front, mut c: Check, a: int, d: int, i: int, pars: int, xt: int) {
    let t = par_type(f, d, i, pars, xt)
    c.us.callee = d
    arg_to(f, c, f.ast.a.d[a], t, param_mut(f, d, i), param_node(f, d, i))
}

// The value x goes where a parameter of type t waits; mu: the parameter changes the variable of the caller
// Does a value of this type have memory of its own that a function may be expected to change, as a list has?
fn owns_memory(mut f: Front, ty: int, depth: int) -> bool {
    let t = ty_head(f.ty, ty)
    if t <= TY_F64() && t != TY_ERR() { return false }
    if depth > 6 { return true }
    let k = f.ty.kind.d[t]
    if k == K_ARR() { return owns_memory(f, f.ty.a.d[t], depth + 1) }
    if k == K_TUPLE() {
        for i in irange(0, tl_len(f.ty, f.ty.a.d[t])) { if owns_memory(f, tl_at(f.ty, f.ty.a.d[t], i), depth + 1) { return true } }
        return false
    }
    if k != K_NOM() { return k != K_SIMD() }
    if is_opt(f, t) { return owns_memory(f, nom_arg(f, t, 0), depth + 1) }
    let d = f.ty.a.d[t]
    sig(f, d)
    if pkg_of(f, d) == 1 { return parts_numbers(f, t) == 0 }
    let pars = info(f, d, I_GENS())
    let count = info(f, d, I_NFIELDS())
    if f.de.kind.d[d] == D_ENUM() {
        for v in irange(0, count) { if f.de.pool.d[variant_rec(f, d, v) + VI_NFIELDS()] > 0 { return true } }
        return false
    }
    let first = info(f, d, I_FIELDS())
    for j in irange(0, count) {
        if owns_memory(f, ty_subst(f.ty, f.de.pool.d[first + j * FI_SIZE() + FI_TYPE()], pars, f.ty.b.d[t]), depth + 1) { return true }
    }
    return false
}

// Argument x for a parameter of type Shape<r>, r unknown: the numbers and parameters of a literal are the dimensions of the type, `x.shape` has those of x
fn arg_shape(mut f: Front, mut c: Check, x: int, t: int) {
    let h = ty_head(f.ty, t)
    if f.ty.kind.d[h] != K_ARR() { return }
    let size = ty_head(f.ty, f.ty.b.d[h])
    if f.ty.kind.d[size] != K_RANK() { return }
    let r = ty_head(f.ty, f.ty.a.d[size])
    if f.ast.k.d[x] == N_ARRAY() {
        let list = f.ast.a.d[x]
        let base = f.ix.stk.n
        mut computed = 0
        for i in irange(0, list_len(f.ast, list)) {
            let y = list_at(f.ast, list, i)
            mut dim = ty_num(f.ty, 0 - 1)
            if f.ast.k.d[y] == N_INT() && rk(f.ast.rf.d[y]) == 0 { dim = ty_num(f.ty, f.ast.a.d[y]) }
            if f.ast.k.d[y] == N_NAME() {
                let name = f.ast.a.d[y]
                if name == NM_WILD() {
                    computed += 1
                    if computed == 1 && c.us.callee != 0 { if name_is(f.nm, f.de.name.d[c.us.callee], "reshape") { size_computed(f, y) } }
                } else { if c.vis.d[name] == 0 && c.d > 0 { let g = generic_find(f, c.d, name) ; if g != 0 { if f.ty.b.d[g] == PK_NUM() { dim = g } } } }
            }
            ints_push(f.ix.stk, dim)
        }
        let dims = ty_make(f.ty, K_DIMS(), stk_list(f, base), 0)
        if f.ty.kind.d[r] == K_VAR() { unify(f, r, dims) }
        return
    }
    if f.ast.k.d[x] == N_FIELD() && f.ty.kind.d[r] == K_VAR() {
        if f.ast.b.d[x] != c.nm.d[CN_SHAPE()] || f.ast.a.d[x] == 0 { return }
        check_hint(f, c, x, 0)
        c.us.early = x
        let o = ty_head(f.ty, seen_type(f, f.ast.a.d[x]))
        // Recover the dimensions before substitution reduces Shape<s>
        // to [int; rank]. Tensor, the tape and user wrappers can each
        // carry their shape in a different type argument.
        if f.ty.kind.d[o] != K_NOM() || rk(f.ast.rf.d[x]) != RK_FIELD() { return }
        let d = f.ty.a.d[o]
        if f.de.kind.d[d] != D_STRUCT() { return }
        let field = field_find(f, d, c.nm.d[CN_SHAPE()])
        if field < 0 { return }
        let ft = f.de.pool.d[field_rec(f, d, field) + FI_TYPE()]
        if f.ty.kind.d[ft] != K_ARR() { return }
        let rank = f.ty.b.d[ft]
        if f.ty.kind.d[rank] != K_RANK() { return }
        let shape = ty_subst(f.ty, f.ty.a.d[rank], info(f, d, I_GENS()), f.ty.b.d[o])
        unify(f, r, shape)
    }
}

// reshape([_, 4]): the entry that the function computes itself is -1
fn size_computed(mut f: Front, y: int) {
    let one = node3(f.ast, N_INT(), f.ast.at.d[y], f.ast.to.d[y], 1, 0, 0)
    f.ast.k.d[y] = N_UN()
    f.ast.a.d[y] = OP_NEG()
    f.ast.b.d[y] = one
}

fn arg_to(mut f: Front, mut c: Check, x: int, t: int, mu: bool, par: int) {
    empty_map(f, x)
    let k = f.ast.k.d[x]
    if !mu && f.lang.d[LANG_TENSOR()] != 0 { arg_shape(f, c, x, t) }
    if !mu {
        if k != N_MUT() { check_to(f, c, x, t, WHY_PARAM(), par) ; return }
        msg_mut_extra(f, c, x)
        let y = f.ast.a.d[x]
        check_to(f, c, y, t, WHY_PARAM(), par)
        f.ast.ty.d[x] = seen_type(f, y)
        return
    }
    mut p = x
    if k == N_MUT() { p = f.ast.a.d[x] } else {
        if !place_like(f, x) {
            let u = check_to(f, c, x, t, WHY_PARAM(), par)
            // What a function lends may be changed without a name of its own
            let lent = f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[x])]
            if u != TY_ERR() && lent != K_MRUN() && lent != K_MUT() { msg_mut_value(f, c, x, par) }
            return
        }
    }
    // digits(x) with `mut n: int`: a number of its own may have been meant, so nothing is changed without a question
    if k != N_MUT() && !owns_memory(f, t, 0) {
        let g = c.us.callee
        let u1 = check_hint(f, c, x, t)
        if ty_head(f.ty, u1) != TY_ERR() { msg_mut_choice(f, c, x, par, g) }
        return
    }
    let gives = gives_more(f, c.us.callee)
    let got = place(f, c, p, PL_ARG())
    if got == TY_ERR() { return }
    if k != N_MUT() { msg_mut_missing(f, c, x, par) }
    place_lent(f, c, p, x, gives)
    if k == N_MUT() {
        if f.ty.kind.d[got] == K_MRUN() { typed(f, c, x, got) } else { typed(f, c, x, ty_make(f.ty, K_MUT(), got, 0)) }
    }
    place_fits(f, c, x, p, got, t, par)
}

// Is a call of g of use to anybody who does not look at what it changed? It has a result, or changes another argument as well
fn gives_more(mut f: Front, g: int) -> bool {
    if g <= 0 { return true }
    if f.de.kind.d[g] != D_FN() { return true }
    if info(f, g, I_RESULT()) != TY_UNIT() { return true }
    mut n = 0
    for i in irange(0, info(f, g, I_NPAR())) { n += b2i(param_mut(f, g, i)) }
    return n > 1
}

// Does the text look like something that may be changed?
fn place_like(f: Front, x: int) -> bool {
    mut y = x
    while f.ast.k.d[y] == N_FIELD() || f.ast.k.d[y] == N_INDEX() || f.ast.k.d[y] == N_TUPAT() { y = f.ast.a.d[y] }
    return f.ast.k.d[y] == N_NAME()
}

// A place has exactly the type of the parameter; a list, an array lends its run
fn place_fits(mut f: Front, mut c: Check, x: int, p: int, got: int, t: int, par: int) {
    let w = ty_head(f.ty, t)
    if got == w { return }
    let gk = f.ty.kind.d[got]
    if f.ty.kind.d[w] == K_MRUN() {
        if gk == K_RUN() { msg_run_fixed(f, c, x, p, got) ; return }
        // What collect() makes without a wish lends its run too
        let made = default_of(f, got)
        if gk == K_VAR() && made != 0 { var_bind(f, got, made) ; place_fits(f, c, x, p, ty_head(f.ty, made), t, par) ; return }
        let e = elem_of(f, got)
        if e != 0 { if unify(f, e, f.ty.a.d[w]) {
            if gk != K_MRUN() { cv_set(f, c, x, CV_FREEZE(), w) }
            return
        } }
    }
    if f.ty.kind.d[w] == K_DYN() && gk != K_DYN() {
        f.ix.at = f.ast.at.d[x]
        if bound_ok(f, got, f.ty.a.d[w]) { cv_set(f, c, x, CV_DYN(), w) ; return }
    }
    if var_class(f, got) > VC_ANY() || var_class(f, w) > VC_ANY() { if fit(f, c, p, got, w) == 0 { return } }
    if unify(f, got, w) { return }
    msg_mismatch(f, c, p, got, w, WHY_PARAM(), par)
}

// ---- values of function types ---------------------------------------------------------------------------------------------------------
fn call_value(mut f: Front, mut c: Check, n: int, g: int, t: int, want: int) -> int {
    let k = f.ty.kind.d[t]
    if t == TY_ERR() || t == TY_NEVER() { args_any(f, c, n) ; return typed(f, c, n, t) }
    if k == K_MUT() { return call_value(f, c, n, g, ty_head(f.ty, f.ty.a.d[t]), want) }
    if k != K_FN() && k != K_DFN() {
        let out = call_object(f, c, n, g, t, want)
        if out >= 0 { return out }
        if f.ast.k.d[g] == N_NAME() && rk(f.ast.rf.d[g]) == RK_LOCAL() {
            // Something else has the same name outside of the function.
            let mark = diags_mark(f)
            let r = name_find(f, c.module, f.ast.a.d[g], f.ast.at.d[g])
            diags_drop(f, mark)
            if r > 0 && rk(r) != RK_MODULE() { msg_hides(f, c, n, g, rnum(f.ast.rf.d[g]), r) ; return call_bad(f, c, n) }
        }
        return msg_not_callable(f, c, n, g, t)
    }
    f.ast.rf.d[n] = RK_CALLVAL()
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let ps = f.ty.a.d[t]
    if count != tl_len(f.ty, ps) {
        msg_value_count(f, c, n, t, count)
        args_any(f, c, n)
        return call_done(f, c, n, f.ty.b.d[t])
    }
    for i in irange(0, count) {
        let a = list_at(f.ast, list, i)
        if f.ast.b.d[a] != 0 { msg_value_name(f, c, a) }
        f.ast.rf.d[a] = ref_make(RK_FIELD(), i)
        let p = ty_head(f.ty, tl_at(f.ty, ps, i))
        mut pt = p
        if f.ty.kind.d[p] == K_MUT() { pt = ty_head(f.ty, f.ty.a.d[p]) }
        arg_to(f, c, f.ast.a.d[a], pt, pt != p || f.ty.kind.d[p] == K_MRUN(), 0)
    }
    return call_done(f, c, n, f.ty.b.d[t])
}

fn call_local(mut f: Front, mut c: Check, n: int, g: int, v: int, want: int) -> int {
    // The first call of a waiting closure tells the types of its parameters
    if f.lo.kind.d[v] == LK_WAITS() { return call_waiting(f, c, n, g, v) }
    let h = ty_head(f.ty, check_hint(f, c, g, 0))
    if h == TY_ERR() { return call_bad(f, c, n) }
    let k = f.ty.kind.d[h]
    if k == K_PAR() && item_spread(f, n) && f.lang.d[LANG_NAMED()] != 0 { return item_call(f, c, n, g, h, want) }
    return call_value(f, c, n, g, h, want)
}
