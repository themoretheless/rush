// Loops over the fields of a type and the variants of an enum, and questions about types (docs/consts.md 3).
//
// The body of `for f in fields_of<T>()` is read once. f.Type is a type nobody knows; which traits it needs is written down and tested
// for every field when a real type is put in for T. The lowering makes one copy of the body for each field.

fn MB_FIELDS() -> int { return 100 }       // N_FOR over fields_of<T>() or v.fields; xt = list with T
fn MB_VARIANTS() -> int { return 101 }
fn MB_NAME() -> int { return 102 }         // f.name, v.name
fn MB_INDEX() -> int { return 103 }
fn MB_DOC() -> int { return 104 }
fn MB_HAS_DEFAULT() -> int { return 105 }
fn MB_GET() -> int { return 107 }          // f.get(x)
fn MB_AT() -> int { return 108 }           // f.at(mut x), a place
fn MB_DEFAULT() -> int { return 109 }      // f.default()
fn MB_IS() -> int { return 110 }           // v.is(x)
fn MB_PARTIAL() -> int { return 111 }      // v.partial()
fn MB_IS_STRUCT() -> int { return 113 }    // T.is_struct
fn MB_IS_ENUM() -> int { return 114 }
fn MB_IS_NUMBER() -> int { return 115 }
fn MB_ATTR() -> int { return 117 }         // f.attr("name"), v.attr("name")
fn MB_TYPE_ATTR() -> int { return 118 }    // T.attr("name")
fn MB_SET() -> int { return 119 }          // p.set(f, value) of a Partial
fn MB_HAS() -> int { return 120 }          // p.has(f)
fn MB_PART() -> int { return 121 }         // p.part(f), only for the library: what set has put there
fn MB_BUILD() -> int { return 122 }        // v.build(p), p.build(), only for the library: the variant or structure made of all parts of p

fn MB_FIELDS_LEN() -> int { return 123 }   // fields_of<T>().len(), v.fields.len(); xt = list with T
fn MB_VARIANTS_LEN() -> int { return 124 }
fn MB_BROKEN() -> int { return 126 }       // p.broken(), only for the library: the text of the first invariant that the finished value would not fulfil, "" = none
fn MB_TYPE_DOC() -> int { return 125 }     // T.doc, F.doc: the first line of the documentation
fn MB_QUALIFIED_NAME() -> int { return 127 } // T.qualified_name: including modules of type arguments
fn MB_VALUE() -> int { return 125 }          // inside of the checker only: the function that makes a Value of a type

fn meta_question(c: Check, name: int) -> int {
    if name == c.nm.d[CN_IS_STRUCT()] { return MB_IS_STRUCT() }
    if name == c.nm.d[CN_IS_ENUM()] { return MB_IS_ENUM() }
    if name == c.nm.d[CN_IS_NUMBER()] { return MB_IS_NUMBER() }
    return 0
}

// for p in fields_of<T>(), variants_of<T>(), v.fields. False: s is something else
fn meta_loop(mut f: Front, mut c: Check, n: int, p: int, s: int) -> bool {
    let t = meta_list(f, c, s)
    if t < 0 { return false }
    meta_body(f, c, n, p, t & 4294967295, (t >> 32) == 0)
    return true
}

// s.len()
fn meta_count(mut f: Front, mut c: Check, n: int, g: int) -> int {
    if f.ast.b.d[g] != NM_LEN() || list_len(f.ast, f.ast.b.d[n]) != 0 { return 0 - 1 }
    let t = meta_list(f, c, f.ast.a.d[g])
    if t < 0 { return t }
    if (t & 4294967295) == 0 { return typed(f, c, n, TY_ERR()) }
    f.ast.ty.d[g] = TY_UNIT()
    f.ast.xt.d[n] = tl_one(f.ty, t & 4294967295)
    return refer(f, c, n, ref_make(RK_BUILTIN(), if (t >> 32) == 0 { MB_FIELDS_LEN() } else { MB_VARIANTS_LEN() }), TY_INT())
}

// The type whose fields, or variants (added: 2^32), the expression s lists. -1: s is something else, 0 = after an error
fn meta_list(mut f: Front, mut c: Check, s: int) -> int {
    let k = f.ast.k.d[s]
    if k == N_CALL() {
        let g = f.ast.a.d[s]
        // With the type in angle brackets, or where an argument stands
        let inst = f.ast.k.d[g] == N_INST()
        let nm = if inst { f.ast.a.d[g] } else { g }
        if f.ast.k.d[nm] != N_NAME() { return 0 - 1 }
        let name = f.ast.a.d[nm]
        let fields1 = name == c.nm.d[CN_FIELDS_OF()]
        if !fields1 && name != c.nm.d[CN_VARIANTS_OF()] { return 0 - 1 }
        let types = if inst { f.ast.b.d[g] } else { f.ast.b.d[s] }
        if c.vis.d[name] != 0 { return 0 - 1 }
        let mark = diags_mark(f)
        let r = name_find(f, c.module, name, f.ast.at.d[nm])
        diags_drop(f, mark)
        if r > 0 && rk(r) == RK_DECL() { if pkg_of(f, rnum(r)) != 1 { return 0 - 1 } }
        mut t = 0
        if list_len(f.ast, types) != 1 || inst && list_len(f.ast, f.ast.b.d[s]) != 0 {
            let e = err_at(f, 338, s)
            say_name(f, name)
            say(f, " takes one type and no values")
            fix_node(f, e, s, 0)
            put_name(f.dg.text, f.nm, name)
            say(f, "<?Type>()")
        } else if inst {
            t = ck_type(f, c, list_at(f.ast, types, 0))
            if t == TY_ERR() { t = 0 }
        } else {
            let x = f.ast.a.d[list_at(f.ast, types, 0)]
            let q = path_of(f, c, x)
            if q == 0 {
                let d = err_at(f, 338, x)
                if fields1 { say(f, "`fields_of` lists the fields of a type") } else { say(f, "`variants_of` lists the variants of an enum") }
                say(f, "; this is a value")
                fix_node(f, d, x, 0)
                say(f, "?Type")
            }
            if q > 0 { if rk(q) == RK_TYPE() { t = rnum(q) } }
        }
        if t != 0 && !meta_kind_ok(f, s, t, fields1) { t = 0 }
        return t + if fields1 { 0 } else { 1 << 32 }
    }
    if k == N_FIELD() {
        // v.fields
        let v = f.ast.a.d[s]
        if f.ast.b.d[s] != c.nm.d[CN_FIELDS()] || f.ast.k.d[v] != N_NAME() { return 0 - 1 }
        let w = c.vis.d[f.ast.a.d[v]]
        if w == 0 { return 0 - 1 }
        if f.lo.kind.d[w] != LK_META() { return 0 - 1 }
        f.ast.rf.d[v] = ref_make(RK_LOCAL(), w)
        typed(f, c, v, f.lo.ty.d[w])
        let inner = f.ty.a.d[f.lo.ty.d[w]]
        if is_field_par(f, inner) { return 0 - 1 }
        return inner
    }
    return 0 - 1
}

// Has a type that is known fields, or variants? A parameter may turn out to be anything: then the loop makes no round
fn meta_kind_ok(mut f: Front, s: int, t: int, fields1: bool) -> bool {
    let h = ty_head(f.ty, t)
    let k = f.ty.kind.d[h]
    if k == K_PAR() || h == TY_ERR() || k == K_VAR() { return true }
    let one = k == K_TUPLE() || k == K_NOM() && !is_enum_ty(f, h)
    if fields1 && one || !fields1 && is_enum_ty(f, h) { return true }
    let d = err_at(f, 338, s)
    say_ty(f, h)
    if fields1 {
        say(f, " has no fields")
        why_node(f, d, s)
        if is_enum_ty(f, h) { say(f, "it is an enum: `for v in variants_of<…>()`, then `for f in v.fields`") } else { say(f, "structures and tuples have fields; `if const T.is_struct { … }` asks first") }
    } else {
        say(f, " has no variants")
        why_node(f, d, s)
        say(f, "only an enum has them; `if const T.is_enum { … }` asks first")
    }
    return false
}

// Is t the type of a field, whatever it is?
fn is_field_par(f: Front, t: int) -> bool { return f.ty.kind.d[t] == K_PAR() && f.ty.b.d[t] == PK_FIELD() }

// The loop itself; t = 0 after an error
fn meta_body(mut f: Front, mut c: Check, n: int, p: int, t: int, fields1: bool) {
    let rec = f.ast.d.d[n]
    let body = f.ast.c.d[n]
    let at = loop_open(f, c, n, rec, 0)
    reach_join(c, c.loops.d[at + LP_FLOW()])
    let mark = scope_in(c)
    mut ty = TY_ERR()
    mut kind = LK_ERROR()
    if t != 0 {
        kind = LK_META()
        mut number = MB_VARIANTS()
        if fields1 { number = MB_FIELDS() ; f.ix.at = f.ast.at.d[n] ; ty = ty_make(f.ty, K_META(), field_par(f, t), 0) } else { ty = ty_make(f.ty, K_META(), t, 0) }
        f.ast.rf.d[n] = ref_make(RK_BUILTIN(), number)
        f.ast.xt.d[n] = tl_one(f.ty, t)
    }
    if f.ast.k.d[p] == P_BIND() && f.ast.b.d[p] == 0 {
        let v = local_new(f, c, f.ast.a.d[p], p, ty, 0, kind)
        local_show(f, c, v)
        f.ast.rf.d[p] = ref_make(RK_LOCAL(), v)
        typed(f, c, p, ty)
    } else { check_pattern(f, c, p, TY_ERR(), 0) }
    c.us.meta += 1
    c.unused = body
    check_hint(f, c, body, 0)
    c.us.meta -= 1
    scope_out(f, c, mark)
    loop_close(f, c, at)
}

// f.Type of the loop variable v as a type: a reference, -1 = f.name and the like are no types
fn meta_path(mut f: Front, mut c: Check, x: int, v: int) -> int {
    if f.ast.b.d[x] != c.nm.d[CN_TYPE()] { return 0 }
    let t = f.ty.a.d[f.lo.ty.d[v]]
    if !is_field_par(f, t) { return 0 }
    f.ast.rf.d[f.ast.a.d[x]] = ref_make(RK_LOCAL(), v)
    ref_type(f, c, x, t)
    return ref_make(RK_TYPE(), t)
}

// Written types inside of such a loop may contain f.Type: the parser made a path of it, decl gets the type itself
fn meta_types(mut f: Front, mut c: Check, x: int) {
    if c.us.meta == 0 { return }
    let list = f.ast.b.d[x]
    for i in irange(0, list_len(f.ast, list)) { meta_type(f, c, list_at(f.ast, list, i), 0) }
}

fn meta_type(mut f: Front, mut c: Check, y: int, depth: int) {
    if y == 0 || depth > 100 { return }
    let k = f.ast.k.d[y]
    if k == Y_NAME() {
        let path = f.ast.a.d[y]
        if f.ast.k.d[path] == N_FIELD() && f.ast.b.d[path] == c.nm.d[CN_TYPE()] {
            let root = f.ast.a.d[path]
            if f.ast.k.d[root] == N_NAME() {
                let v = c.vis.d[f.ast.a.d[root]]
                if v != 0 { if f.lo.kind.d[v] == LK_META() {
                    let t = f.ty.a.d[f.lo.ty.d[v]]
                    if is_field_par(f, t) { f.ast.k.d[y] = Y_GIVEN() ; f.ast.a.d[y] = t ; return }
                } }
            }
        }
        for i in irange(0, list_len(f.ast, f.ast.b.d[y])) { meta_type(f, c, list_at(f.ast, f.ast.b.d[y], i), depth + 1) }
        return
    }
    if k == Y_RUN() || k == Y_ARR() || k == Y_OPT() || k == Y_MUT() || k == Y_DYN() { meta_type(f, c, f.ast.a.d[y], depth + 1) }
    if k == Y_RES() || k == Y_FN() { meta_type(f, c, f.ast.b.d[y], depth + 1) }
    if k == Y_RES() { meta_type(f, c, f.ast.a.d[y], depth + 1) }
    if k == Y_TUPLE() || k == Y_FN() { for j in irange(0, list_len(f.ast, f.ast.a.d[y])) { meta_type(f, c, list_at(f.ast, f.ast.a.d[y], j), depth + 1) } }
}

// A type written in a body
fn ck_type(mut f: Front, mut c: Check, y: int) -> int {
    if c.us.meta > 0 { meta_type(f, c, y, 0) }
    return type_node(f, y, c.d)
}

// f.name, f.index, f.doc, f.has_default; v.name, v.index, v.doc
fn meta_field(mut f: Front, mut c: Check, n: int, x: int, t: int, name: int) -> int {
    let inner = f.ty.a.d[t]
    if name == c.nm.d[CN_NAME()] { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_NAME()), TY_STR()) }
    if name == c.nm.d[CN_DOC()] { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_DOC()), TY_STR()) }
    if name == c.nm.d[CN_INDEX()] { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_INDEX()), TY_INT()) }
    if name == c.nm.d[CN_HAS_DEFAULT()] && is_field_par(f, inner) { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_HAS_DEFAULT()), TY_BOOL()) }
    return meta_unknown(f, c, n, inner, name)
}

fn meta_unknown(mut f: Front, mut c: Check, n: int, inner: int, name: int) -> int {
    let field1 = is_field_par(f, inner)
    let to = f.ast.to.d[n]
    for i in irange(0, CN_LAST() + 1) {
        let good = i == CN_NAME() || i == CN_INDEX() || i == CN_DOC() || (field1 && (i == CN_HAS_DEFAULT() || i == CN_AT() || i == CN_DEFAULT() || i == CN_TYPE())) || (!field1 && (i == CN_IS() || i == CN_PARTIAL() || i == CN_FIELDS()))
        if good { near_try(f, name, c.nm.d[i], 0, 0) }
    }
    near_try(f, name, c.nm.d[CN_ATTR()], 0, 0)
    if field1 { near_try(f, name, NM_GET(), 0, 0) }
    let d = err(f, 206, name_at(f, n), to)
    if field1 { say(f, "the description of a field has no ") } else { say(f, "the description of a variant has no ") }
    tell_name(f, name)
    why_node(f, d, n)
    if field1 { say(f, "it has name, index, doc, Type, has_default, default(), attr(name), get(x), at(mut x)") } else { say(f, "it has name, index, doc, fields, attr(name), is(x), partial()") }
    near_say(f, d, name_at(f, n), to)
    return typed(f, c, n, TY_ERR())
}

// f.get(x), f.at(mut x), f.default(); v.is(x), v.partial(); f.attr(name)
fn meta_call(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, name: int) -> int {
    let inner = f.ty.a.d[t]
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    f.ast.ty.d[fld] = TY_UNIT()
    if name == c.nm.d[CN_ATTR()] { return attr_asked(f, c, n, MB_ATTR()) }
    if is_field_par(f, inner) {
        let whole = f.pa.bounds.d[f.ty.a.d[inner]]
        if name == c.nm.d[CN_DEFAULT()] && count == 0 { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_DEFAULT()), inner) }
        if (name == NM_GET() || name == c.nm.d[CN_AT()]) && count == 1 {
            let a = list_at(f.ast, list, 0)
            f.ast.rf.d[a] = ref_make(RK_FIELD(), 0)
            let lends = name != NM_GET()
            arg_to(f, c, f.ast.a.d[a], whole, lends, 0)
            if !lends { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_GET()), inner) }
            refer(f, c, n, ref_make(RK_BUILTIN(), MB_AT()), ty_make(f.ty, K_MUT(), inner, 0))
            return inner
        }
    } else {
        if name == c.nm.d[CN_IS()] && count == 1 {
            check_to(f, c, f.ast.a.d[list_at(f.ast, list, 0)], inner, WHY_PARAM(), 0)
            return refer(f, c, n, ref_make(RK_BUILTIN(), MB_IS()), TY_BOOL())
        }
        if name == c.nm.d[CN_PARTIAL()] && count == 0 { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_PARTIAL()), partial_of(f, inner)) }
        if name == c.nm.d[CN_BUILD()] && count == 1 && f.ix.mpkg.d[c.module] == 1 {
            check_to(f, c, f.ast.a.d[list_at(f.ast, list, 0)], partial_of(f, inner), WHY_PARAM(), 0)
            return refer(f, c, n, ref_make(RK_BUILTIN(), MB_BUILD()), inner)
        }
    }
    args_any(f, c, n)
    meta_unknown(f, c, fld, inner, name)
    return typed(f, c, n, TY_ERR())
}

// T.attr("name")
fn meta_attr(mut f: Front, mut c: Check, n: int, g: int) -> int {
    f.ast.ty.d[g] = TY_UNIT()
    return attr_asked(f, c, n, MB_TYPE_ATTR())
}
fn attr_asked(mut f: Front, mut c: Check, n: int, what: int) -> int {
    let list = f.ast.b.d[n]
    let ty = ty_make(f.ty, K_NOM(), f.lang.d[LANG_OPTION()], tl_one(f.ty, TY_STR()))
    if list_len(f.ast, list) == 1 {
        check_to(f, c, f.ast.a.d[list_at(f.ast, list, 0)], TY_STR(), WHY_PARAM(), 0)
        return refer(f, c, n, ref_make(RK_BUILTIN(), what), ty)
    }
    let d = err_at(f, 338, n)
    say(f, "`attr` takes the name of one attribute")
    fix_node(f, d, n, 0)
    say_node(f, f.ast.a.d[n])
    say_quoted(f, "(^name^)")
    args_any(f, c, n)
    return typed(f, c, n, ty)
}

// ---- Partial: a value that is filled field by field ------------------------------------------------------------------------------------------
fn is_partial(f: Front, t: int) -> bool { return f.ty.kind.d[t] == K_NOM() && f.ty.a.d[t] == f.lang.d[LANG_PARTIAL()] && f.lang.d[LANG_PARTIAL()] != 0 }
fn partial_of(mut f: Front, t: int) -> int { return ty_make(f.ty, K_NOM(), f.lang.d[LANG_PARTIAL()], tl_one(f.ty, t)) }

fn partial_knows(f: Front, c: Check, name: int, count: int) -> bool {
    if name == c.nm.d[CN_SET()] || name == c.nm.d[CN_HAS()] { return true }
    return f.ix.mpkg.d[c.module] == 1 && (name == c.nm.d[CN_PART()] || (name == c.nm.d[CN_BUILD()] || name == c.nm.d[CN_BROKEN()]) && count == 0)
}

// p.set(f, value), p.has(f), p.part(f): which field is meant is known while compiling, so these are no functions
fn partial_call(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, name: int) -> int {
    let list = f.ast.b.d[n]
    let set = name == c.nm.d[CN_SET()]
    f.ast.ty.d[fld] = TY_UNIT()
    if name == c.nm.d[CN_BUILD()] { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_BUILD()), nom_arg(f, t, 0)) }
    if name == c.nm.d[CN_BROKEN()] { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_BROKEN()), TY_STR()) }
    if list_len(f.ast, list) != (if set { 2 } else { 1 }) {
        let d = err_at(f, 338, n)
        if set { say(f, "`set` takes the description of a field and its value") } else { say(f, "`has` takes the description of a field") }
        fix_node(f, d, n, 0)
        say_node(f, f.ast.a.d[n])
        if set { say(f, "(?f, ?value)") } else { say(f, "(?f)") }
        return call_bad(f, c, n)
    }
    let x = f.ast.a.d[list_at(f.ast, list, 0)]
    mut v = 0
    if f.ast.k.d[x] == N_NAME() { v = c.vis.d[f.ast.a.d[x]] }
    if v != 0 { if f.lo.kind.d[v] != LK_META() { v = 0 } }
    mut inner = 0
    if v != 0 { inner = f.ty.a.d[f.lo.ty.d[v]] ; if !is_field_par(f, inner) { v = 0 } }
    let whole = nom_arg(f, t, 0)
    if v == 0 {
        let e = err_at(f, 338, x)
        say(f, "this is no description of a field")
        why_node(f, e, x)
        say(f, "`for f in fields_of<")
        put_type(f.dg.text, f, whole)
        say(f, ">() { … }` gives them, for a variant `for f in v.fields { … }`")
        return call_bad(f, c, n)
    }
    f.ast.rf.d[x] = ref_make(RK_LOCAL(), v)
    typed(f, c, x, f.lo.ty.d[v])
    if !unify(f, whole, f.pa.bounds.d[f.ty.a.d[inner]]) {
        let e2 = err_at(f, 338, x)
        say(f, "this describes a field of ")
        say_ty(f, f.pa.bounds.d[f.ty.a.d[inner]])
        say(f, ", the value that is filled is of type ")
        say_ty(f, whole)
        why_node(f, e2, x)
        say(f, "loop over the fields of the type that is made")
        return call_bad(f, c, n)
    }
    if name == c.nm.d[CN_HAS()] { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_HAS()), TY_BOOL()) }
    if !set { return refer(f, c, n, ref_make(RK_BUILTIN(), MB_PART()), inner) }
    check_to(f, c, f.ast.a.d[list_at(f.ast, list, 1)], inner, WHY_PARAM(), 0)
    receiver_place(f, c, obj)
    refer(f, c, n, ref_make(RK_BUILTIN(), MB_SET()), TY_UNIT())
    place_lent(f, c, obj, n, false)
    return TY_UNIT()
}
