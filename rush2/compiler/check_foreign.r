// Calls that people write as in other languages: len(xs), xs.iter(), x.unwrap_or(0), ",".join(xs), m.get(k, 0).
//
// Each one gets its text in this language. Where that is certain the call goes on with the function that is meant, so that
// the rest of the program is read with the right types.

// ---- names --------------------------------------------------------------------------------------------------------------
// A name that nobody declared and that other languages know: null, True, INT64_MAX, RED for the variant Red. -1 = none of these
fn name_foreign(mut f: Front, mut c: Check, n: int, name: int, want: int) -> int {
    if want != 0 {
        let w = want_inner(f, want)
        if f.ty.kind.d[w] == K_NOM() {
            let i = variant_like(f, f.ty.a.d[w], name)
            if i >= 0 { return variant_spelled(f, c, n, w, i) }
        }
    }
    let s = "null=1 nil=1 none=1 undefined=1 NULL=1 nullptr=1 NONE=1 True=2 TRUE=2 False=3 FALSE=3 this=4 INT64_MAX=5 INT64_MIN=6 UINT64_MAX=5 INT32_MAX=5 INT32_MIN=6 UINT32_MAX=5 Infinity=7 INFINITY=7 NaN=8 NAN=8"
    let at = foreign_at(f, s, name)
    if at < 0 { return 0 - 1 }
    let row = s[at] - 48
    if row == 1 {
        let opt = f.lang.d[LANG_OPTION()]
        if opt == 0 { return 0 - 1 }
        let d0 = foreign_instead(f, n, name, "None")
        // Whether something says what is missing here is looked at when the name is right
        let from = f.ty.vat.n
        let t0 = enum_want(f, opt, n, want)
        for v0 in irange(from, f.ty.vat.n) { f.ty.vat.d[v0] = 0 - 2 - d0 }
        return ref_variant(f, c, n, t0, 0, want)
    }
    if row == 2 { foreign_instead(f, n, name, "true") ; return typed(f, c, n, TY_BOOL()) }
    if row == 3 { foreign_instead(f, n, name, "false") ; return typed(f, c, n, TY_BOOL()) }
    if row == 4 {
        let v = c.vis.d[NM_SELF()]
        if v == 0 { return 0 - 1 }
        foreign_instead(f, n, name, "self")
        f.ast.rf.d[n] = ref_make(RK_LOCAL(), v)
        return typed(f, c, n, ty_head(f.ty, f.lo.ty.d[v]))
    }
    if row == 7 { foreign_instead(f, n, name, "f64.INFINITY") ; return typed(f, c, n, TY_F64()) }
    if row == 8 { foreign_instead(f, n, name, "f64.NAN") ; return typed(f, c, n, TY_F64()) }
    // INT64_MAX: I or U, the bits behind INT
    mut t = TY_INT()
    let b = f.nm.start.d[name]
    if f.nm.text.d[b] == 85 { t = TY_U64() }
    let bits = f.nm.text.d[b + 3 + b2i(t == TY_U64())]
    if bits == 51 { if t == TY_INT() { t = TY_I32() } else { t = TY_U32() } }
    let d = foreign_said(f, n, name)
    say_ty(f, t)
    if row == 5 { say(f, ".MAX") } else { say(f, ".MIN") }
    fix_node(f, d, n, 1)
    say_ty(f, t)
    if row == 5 { say(f, ".MAX") } else { say(f, ".MIN") }
    return typed(f, c, n, t)
}

fn foreign_said(mut f: Front, n: int, name: int) -> int {
    let d = err_at(f, 201, n)
    tell_name(f, name)
    say(f, " is written ")
    return d
}

fn foreign_instead(mut f: Front, n: int, name: int, to: str) -> int {
    let d = foreign_said(f, n, name)
    say(f, to)
    fix_node(f, d, n, 1)
    say(f, to)
    return d
}

// ---- functions ----------------------------------------------------------------------------------------------------------
// The parser deferred console.log because a name involved may have a binding.
// Only an unbound console and the library's own print allow this repair.
fn call_console(mut f: Front, mut c: Check, n: int, g: int, x: int, word: int, want: int) -> int {
    let name = foreign_console_name(word)
    if name == 0 || c.vis.d[FW_CONSOLE()] != 0 { return 0 - 1 }
    if name_ref(f, c, x, FW_CONSOLE()) != 0 { return 0 - 1 }
    if c.vis.d[name] != 0 {
        let hidden = err_at(f, 201, g)
        say(f, "`console` is unknown and a local name hides the library function ")
        tell_name(f, name)
        why_node(f, hidden, f.lo.node.d[c.vis.d[name]])
        say(f, "rename this binding to use ")
        tell_name(f, name)
        say(f, " for output")
        return call_bad(f, c, n)
    }
    let r = past_module(f, value_find(f, c.module, name, f.ast.at.d[g]), name)
    if rk(r) != RK_DECL() || pkg_of(f, rnum(r)) != 1 { return 0 - 1 }
    let d = err_at(f, 205, g)
    say(f, "a line is written with `print(x)`, or with `eprint(x)` for messages about errors")
    fix_node(f, d, g, 1)
    say_name(f, name)
    return call_ref(f, c, n, g, r, want)
}

// range(a, b), iter(xs), bisect_left(xs, k), float("inf"). -1 = none of these
fn call_known(mut f: Front, mut c: Check, n: int, g: int, name: int, want: int) -> int {
    let s = "range=1 xrange=1 iter=2 bisect_left=3 bisect_right=4 bisect=4 float=5 parseInt=6 parseFloat=7"
    let at = foreign_at(f, s, name)
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    if at < 0 || count == 0 { return 0 - 1 }
    let row = s[at] - 48
    let x = f.ast.a.d[list_at(f.ast, list, 0)]
    for i in irange(0, count) { if f.ast.b.d[list_at(f.ast, list, i)] != 0 || f.ast.a.d[list_at(f.ast, list, i)] == 0 { return 0 - 1 } }
    if row == 1 && count <= 3 { return call_range(f, c, n, list, count) }
    if row == 2 && count == 1 {
        let d = err_at(f, 205, n)
        say(f, "iter is not needed here")
        fix_node(f, d, n, 1)
        say_node(f, x)
        return typed(f, c, n, check_hint(f, c, x, want))
    }
    if (row == 3 || row == 4) && count == 2 {
        mut real = name_of_str(f.nm, "lower_bound")
        if row == 4 { real = name_of_str(f.nm, "upper_bound") }
        return foreign_receiver(f, c, n, g, real, list, count, want)
    }
    if f.ast.k.d[x] != N_STR() || count != 1 || row < 5 { return 0 - 1 }
    if row != 5 { return 0 - 1 }
    if lit_is(f, x, "inf") || lit_is(f, x, "infinity") || lit_is(f, x, "Infinity") || lit_is(f, x, "+inf") { foreign_instead(f, n, name, "f64.INFINITY") ; return typed(f, c, n, TY_F64()) }
    if lit_is(f, x, "-inf") { foreign_instead(f, n, name, "-f64.INFINITY") ; return typed(f, c, n, TY_F64()) }
    if lit_is(f, x, "nan") { foreign_instead(f, n, name, "f64.NAN") ; return typed(f, c, n, TY_F64()) }
    return 0 - 1
}

// Is the constant x of N_STR the text s?
fn lit_is(f: Front, x: int, s: str) -> bool {
    if f.ast.b.d[x] != len(s) { return false }
    for i in irange(0, len(s)) { if f.src.lits.d[f.ast.a.d[x] + i] != s[i] { return false } }
    return true
}

// range(n) is 0..n, range(a, b) is a..b, range(a, b, s) is (a..b).step_by(s) where s is a constant above zero
fn call_range(mut f: Front, mut c: Check, n: int, list: int, count: int) -> int {
    let d = err_at(f, 205, n)
    say(f, "a range is written with two dots")
    let bare = n == c.us.needless
    let x = f.ast.a.d[list_at(f.ast, list, 0)]
    mut y = 0
    mut z = 0
    if count > 1 { y = f.ast.a.d[list_at(f.ast, list, 1)] }
    if count > 2 { z = f.ast.a.d[list_at(f.ast, list, 2)] }
    mut sure = true
    if z != 0 { sure = f.ast.k.d[z] == N_INT() }
    fix_node(f, d, n, b2i(sure))
    if !bare || z != 0 { say(f, "(") }
    if y == 0 { say(f, "0..") ; say_bound(f, x) } else { say_bound(f, x) ; say(f, "..") ; say_bound(f, y) }
    if !bare || z != 0 { say(f, ")") }
    if z != 0 { say(f, ".step_by(") ; say_node(f, z) ; say(f, ")") }
    check_to(f, c, x, TY_INT(), WHY_COUNT(), n)
    if y != 0 { check_to(f, c, y, TY_INT(), WHY_COUNT(), n) }
    if z != 0 { check_to(f, c, z, TY_INT(), WHY_COUNT(), n) }
    if f.lang.d[LANG_RANGE()] == 0 { return typed(f, c, n, TY_ERR()) }
    return typed(f, c, n, ty_make(f.ty, K_NOM(), f.lang.d[LANG_RANGE()], 0))
}

// x as an end of a range
fn say_bound(mut f: Front, x: int) {
    if f.ast.k.d[x] == N_BIN() && f.ast.a.d[x] <= OP_REM() { say_node(f, x) } else {
        if f.ast.k.d[x] == N_INT() { say_node(f, x) } else { say_operand(f, x) }
    }
}

// The function `name` is unknown
fn call_foreign(mut f: Front, mut c: Check, n: int, g: int, name: int, want: int) -> int {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    if (name == NM_MAX() || name == NM_MIN()) && count > 0 { return foreign_largest(f, c, n, g, name, list, count, want) }
    let at = foreign_at(f, foreign_values(), name)
    if at >= 0 && count > 0 {
        let real = receiver_first(f, foreign_values(), at)
        if real != 0 {
            let r = foreign_receiver(f, c, n, g, real, list, count, want)
            if r >= 0 { return r }
        }
    }
    if at >= 0 {
        let other = foreign_name(f, foreign_values(), at)
        let r2 = name_find(f, c.module, other, f.ast.at.d[g])
        if r2 > 0 && !several_at(foreign_values(), at) {
            // println, printf, puts: another name for a function that is here
            let d = err_at(f, 201, g)
            tell_name(f, name)
            say(f, " is called ")
            tell_name(f, other)
            say(f, " here")
            mut door = false
            if rk(r2) == RK_DECL() { door = opens_door(f, rnum(r2)) }
            fix_node(f, d, g, b2i(!door))
            say_name(f, other)
            return call_ref(f, c, n, g, r2, want)
        }
    }
    unknown_name(f, c, g, name)
    return call_bad(f, c, n)
}

// "x.len()" in the table: the name behind the dot, 0 = the entry has another form
fn receiver_first(mut f: Front, table: str, at: int) -> int {
    mut i = at
    while i < len(table) && table[i] != 46 && table[i] != 32 { i += 1 }
    if i >= len(table) || i - at > 2 { return 0 }
    if table[i] != 46 || (table[at] != 120 && table[at] != 115) { return 0 }
    mut b = bytes_new(32)
    i += 1
    while i < len(table) && table[i] != 40 && table[i] != 32 { put(b, table[i]) ; i += 1 }
    if i >= len(table) { return 0 }
    if table[i] != 40 { return 0 }
    return name_of(f.nm, b.d, 0, b.n)
}

// len(xs) is xs.len(): the first argument becomes the receiver. -1 = its type has no such method either
fn foreign_receiver(mut f: Front, mut c: Check, n: int, g: int, real: int, list: int, count: int, want: int) -> int {
    let a = list_at(f.ast, list, 0)
    let x = f.ast.a.d[a]
    if f.ast.b.d[a] != 0 || x == 0 || f.ast.k.d[x] == N_CLOSURE() { return 0 - 1 }
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    if t == TY_ERR() || t == TY_NEVER() {
        for i in irange(1, count) { arg_any(f, c, f.ast.a.d[list_at(f.ast, list, i)]) }
        return typed(f, c, n, TY_ERR())
    }
    mut name = real
    f.ix.at = f.ast.at.d[g]
    if method_find(f, t, name, c.us.got) == 0 { name = NM_COUNT() ; if real != NM_LEN() || method_find(f, t, name, c.us.got) == 0 { return 0 - 1 } }
    let keyed = by_key(f, name, list, 1)
    if keyed != 0 && method_find(f, t, keyed, c.us.got) > 0 { name = keyed ; f.ast.b.d[list_at(f.ast, list, 1)] = 0 }
    let d = err_at(f, 205, n)
    tell_node(f, g)
    say(f, " is a method here: the value stands in front")
    fix_node(f, d, n, 1)
    say_operand(f, x)
    say(f, ".")
    say_name(f, name)
    say(f, "(")
    for j in irange(1, count) { if j > 1 { say(f, ", ") } ; if keyed != 0 { say_node(f, f.ast.a.d[list_at(f.ast, list, j)]) } else { say_node(f, list_at(f.ast, list, j)) } }
    say(f, ")")
    // The same call in the tree
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    let fld = node3(f.ast, N_FIELD(), at, to, x, name, 0)
    let base = c.work.n
    for k in irange(1, count) { ints_push(c.work, list_at(f.ast, list, k)) }
    let rest = list_of(f.ast, c.work, base)
    let call1 = node3(f.ast, N_CALL(), at, to, fld, rest, 0)
    return typed(f, c, n, call_method(f, c, call1, fld, x, t, want))
}

// max(a, b) is a.max(b); max(xs) is xs.max(), which is an option
fn foreign_largest(mut f: Front, mut c: Check, n: int, g: int, name: int, list: int, count: int, want: int) -> int {
    let x = f.ast.a.d[list_at(f.ast, list, 0)]
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    let e = elem_of(f, t)
    let d = err_at(f, 205, n)
    tell_name(f, name)
    say(f, " is a method here: the value stands in front")
    if count == 1 {
        fix_node(f, d, n, b2i(e != 0))
        say_operand(f, x)
        say(f, ".")
        say_name(f, name)
        say(f, "().unwrap()")
        if e != 0 { return typed(f, c, n, e) }
        return typed(f, c, n, TY_ERR())
    }
    fix_node(f, d, n, 1)
    say_operand(f, x)
    mut common = t
    for i in irange(1, count) {
        let y = f.ast.a.d[list_at(f.ast, list, i)]
        say(f, ".")
        say_name(f, name)
        say(f, "(")
        say_node(f, y)
        say(f, ")")
        say_end(f)
        let u = check_hint(f, c, y, common)
        let j = common_type(f, common, u)
        if j != 0 { common = j }
        // The message goes on where it stopped
        say_more(f, d)
    }
    return typed(f, c, n, ty_head(f.ty, common))
}

// Goes on with the text of the last repair of message d
fn say_more(mut f: Front, d: int) {
    let x = f.dg.xfirst.d[d]
    if x < 0 { return }
    let size = f.dg.xtextn.d[x]
    let at = f.dg.xtext.d[x]
    if at + size == f.dg.text.n { f.dg.cur.n = 0 ; ints_push(f.dg.cur, 2) ; ints_push(f.dg.cur, x) ; ints_push(f.dg.cur, at) ; return }
    // Other messages came in between: the text moves to the end
    say_end(f)
    let to = f.dg.text.n
    for i in irange(0, size) { put(f.dg.text, f.dg.text.d[at + i]) }
    f.dg.xtext.d[x] = to
    f.dg.cur.n = 0
    ints_push(f.dg.cur, 2)
    ints_push(f.dg.cur, x)
    ints_push(f.dg.cur, to)
}

// ---- methods ------------------------------------------------------------------------------------------------------------------
// What a name of another language means for every type: 1 = nothing, 2 = a place, 3 = a copy, 4 = ??, 5 = ?? with a closure, 6 = ?? with a default
fn general_row(f: Front, name: int) -> int {
    let s = "iter=1 iterator=1 values_iter=1 into_iter=1 copied=1 cloned=1 as_slice=1 as_ref=1 as_mut=2 as_str=1 as_deref=1 borrow=1 borrow_mut=2 deref=1 by_ref=1 peekable=1 items=1 iteritems=1 entrySet=1 stream=1 asIterable=1 into=1 try_into=1 iter_mut=2 clone=3 to_owned=3 to_vec=3 toList=3 toArray=3 to_list=3 into_boxed_slice=3 unwrap_or=4 unwrapOr=4 getOrElse=5 get_or_else=5 orElse=5 or_else=5 valueOr=4 value_or=4 unwrap_or_else=5 unwrap_or_default=6 await=7"
    let at = foreign_at(f, s, name)
    if at < 0 { return 0 }
    return s[at] - 48
}

// Nobody has a method `name` for the type t
fn method_foreign(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, name: int, want: int) -> int {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let row = general_row(f, name)
    let packed = is_opt(f, t) || is_res(f, t)
    let grown = method_grown(f, c, n, fld, obj, t, name, want)
    if grown >= 0 { return grown }
    let q = method_translated(f, c, n, fld, obj, t, name, want)
    if q >= 0 { return q }
    if row > 0 && row < 4 && count == 0 { return method_dropped(f, c, n, fld, obj, t, name, row) }
    if row >= 4 && row < 7 && packed && count == b2i(row != 6) { return method_or(f, c, n, obj, t, row, list) }
    if row == 7 && count == 0 { return method_dropped(f, c, n, fld, obj, t, name, 1) }
    if is_text(f, t) && count == 1 && name_is(f.nm, name, "join") {
        let r = text_joins(f, c, n, obj, f.ast.a.d[list_at(f.ast, list, 0)])
        if r >= 0 { return r }
    }
    if count == 0 {
        let real = length_name(f, c, fld, t, name)
        if real != 0 { return renamed_call(f, c, n, fld, obj, t, real, want) }
    }
    if packed {
        // The value inside has the method
        let inner = nom_arg(f, t, 0)
        if member_in(f, c, inner, name, n) {
            let d = err(f, 206, name_at(f, fld), f.ast.to.d[fld])
            f.dg.got.d[d] = t
            tell_a(f, t)
            say(f, " has no method ")
            tell_name(f, name)
            if is_opt(f, t) { say(f, "; the value inside has it, but there may be none") } else { say(f, "; the value inside has it, but there may be an error instead") }
            fix_unwrap(f, c, d, obj, t, inner)
            args_any(f, c, n)
            return typed(f, c, n, TY_ERR())
        }
    }
    member_unknown(f, t, name, name_at(f, fld), f.ast.to.d[fld], 1)
    return call_bad(f, c, n)
}

// xs.push(4) where xs is an array, a run or a text that cannot grow: the List or String that has the method. -1 = there is none
fn method_grown(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, name: int, want: int) -> int {
    let e = elem_of(f, t)
    mut to = 0
    if e != 0 && !is_list(f, t) { to = nom1(f, LANG_LIST(), e) }
    if t == TY_STR() { to = ty_make(f.ty, K_NOM(), f.lang.d[LANG_STRING()], 0) }
    if to == 0 { return 0 - 1 }
    f.ix.at = f.ast.at.d[fld]
    if method_find(f, to, name, c.us.got) != 1 { return 0 - 1 }
    let g = c.us.got.d[0]
    if f.de.kind.d[g] != D_FN() || !param_mut(f, g, 0) { return 0 - 1 }
    let d = err(f, 206, name_at(f, fld), f.ast.to.d[fld])
    f.dg.got.d[d] = t
    tell_name(f, name)
    say(f, " needs a ")
    if e != 0 { say(f, "`List`, which grows; this is ") } else { say(f, "`String`, which grows; this is ") }
    tell_a(f, t)
    if f.ty.kind.d[t] == K_ARR() { say(f, " and always has the same length") }
    why(f, d, decl_at(f, g))
    say_decl(f, g)
    let v = root_local(f, obj)
    if v != 0 && f.ast.k.d[obj] == N_NAME() {
        let p = f.lo.node.d[v]
        why_node(f, d, p)
        tell_name(f, f.lo.name.d[v])
        say(f, " is declared here")
        grown_fix(f, c, d, v, p, to)
        f.lo.ty.d[v] = to
        f.lo.mu.d[v] = 1
        typed(f, c, obj, to)
        return call_method(f, c, n, fld, obj, to, want)
    }
    if f.ast.k.d[obj] == N_FIELD() && rk(f.ast.rf.d[obj]) == RK_FIELD() {
        let ot = ty_head(f.ty, f.ast.ty.d[f.ast.a.d[obj]])
        if f.ty.kind.d[ot] == K_NOM() {
            let own = f.ty.a.d[ot]
            let node = f.de.pool.d[field_rec(f, own, rnum(f.ast.rf.d[obj])) + FI_NODE()]
            why_node(f, d, node)
            say(f, "the field is declared here")
            if pkg_of(f, own) == f.ix.mpkg.d[c.module] && f.ast.b.d[node] != 0 { fix_node(f, d, f.ast.b.d[node], 0) ; say_ty(f, to) }
        }
    }
    args_any(f, c, n)
    return typed(f, c, n, TY_ERR())
}

// Variable v gets the type `to`, in the place where it is declared
fn grown_fix(mut f: Front, mut c: Check, d: int, v: int, p: int, to: int) {
    if f.ast.k.d[p] == D_PARAM() {
        if f.ast.b.d[p] == 0 { return }
        fix_node(f, d, p, 0)
        say(f, "mut ")
        say_name(f, f.lo.name.d[v])
        say(f, ": ")
        say_ty(f, to)
        return
    }
    if !made_alone(f, c, v) { return }
    let s = made_by(c, v)
    let y = f.ast.b.d[s]
    let k = f.ast.k.d[f.ast.c.d[s]]
    if y == 0 && f.lo.mu.d[v] == 0 && has_let(f, f.ast.at.d[s]) {
        // `mut` alone makes a List of a run and a String of a text
        fix(f, d, f.ast.at.d[s], f.ast.at.d[s] + 3, b2i(k == N_ARRAY() || k == N_REPEAT() || k == N_STR()))
        say(f, "mut")
        return
    }
    if y == 0 { return }
    if has_let(f, f.ast.at.d[s]) && f.lo.mu.d[v] == 0 {
        fix(f, d, f.ast.at.d[s], f.ast.at.d[s] + 3, 0)
        say(f, "mut")
        fix_also(f, f.ast.at.d[y], f.ast.to.d[y])
    } else { fix_node(f, d, y, 0) }
    say_ty(f, to)
}

// x.length, x.size(): the method that is meant for the type t, 0 = none. The elements of a chain have to be counted
fn length_name(mut f: Front, mut c: Check, fld: int, t: int, name: int) -> int {
    if foreign_at(f, "len=1 size=1 length=1 count=1 Length=1 Count=1", name) < 0 { return 0 }
    f.ix.at = f.ast.at.d[fld]
    if method_find(f, t, NM_LEN(), c.us.got) == 1 { return NM_LEN() }
    if method_find(f, t, NM_COUNT(), c.us.got) == 1 { return NM_COUNT() }
    return 0
}

// Members whose translation has another form than a method. -1 = none of these
fn method_translated(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, name: int, want: int) -> int {
    let s = "to_string=1 toString=1 to_str=1 __str__=1 set=2 put=2 insert_or_assign=2 getOrDefault=3 get_or_default=3 get_or=3 getOrElse=3 setdefault=4 get_or_insert=4 getOrPut=4 computeIfAbsent=4 fma=5 mul_add=5 mulAdd=5 chunks_exact=6 as_chunks=6"
    let at = foreign_at(f, s, name)
    if at < 0 { return 0 - 1 }
    let row = s[at] - 48
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    for i in irange(0, count) { if f.ast.b.d[list_at(f.ast, list, i)] != 0 || f.ast.a.d[list_at(f.ast, list, i)] == 0 { return 0 - 1 } }
    if row == 1 && count == 0 {
        if name_is(f.nm, name, "toString") && text_in_sum(f, c, n, obj, t) { return typed(f, c, n, TY_STR()) }
        let d = err_at(f, 205, n)
        if is_text(f, t) {
            tell_name(f, name)
            say(f, " is not needed here")
            fix(f, d, f.ast.to.d[obj], f.ast.to.d[n], 1)
            return typed(f, c, n, t)
        }
        say(f, "a value becomes a text inside of an f-text")
        fix_node(f, d, n, 1)
        say_ftext(f, obj)
        return typed(f, c, n, TY_STR())
    }
    mut x = 0
    mut y = 0
    if count > 0 { x = f.ast.a.d[list_at(f.ast, list, 0)] }
    if count > 1 { y = f.ast.a.d[list_at(f.ast, list, 1)] }
    if row >= 2 && row <= 4 && count == 2 {
        // Only for containers with keys
        f.ix.at = f.ast.at.d[fld]
        if method_find(f, t, c.nm.d[CN_ENTRY()], c.us.got) == 0 { return 0 - 1 }
        if row == 2 { if c.unused == n { return put_index(f, c, n, obj, x, y) } ; return 0 - 1 }
        if row == 3 { return get_or(f, c, n, fld, obj, x, y, want) }
        if row == 4 {
            if f.ast.k.d[y] == N_CLOSURE() { return 0 - 1 }
            return renamed_call(f, c, n, fld, obj, t, c.nm.d[CN_ENTRY()], want)
        }
        return 0 - 1
    }
    if row == 5 && count == 2 {
        let e = err_at(f, 205, n)
        say(f, "the three numbers of fma stand in its parentheses")
        fix_node(f, e, n, 1)
        say(f, "fma(")
        say_node(f, obj)
        say(f, ", ")
        say_node(f, x)
        say(f, ", ")
        say_node(f, y)
        say(f, ")")
        check_hint(f, c, x, t)
        check_hint(f, c, y, t)
        return typed(f, c, n, t)
    }
    if row == 6 { return exact_chunks(f, c, n, fld, obj, t, want) }
    return 0 - 1
}

// m.put(k, v), m.entry(k, d) = v: the element with key k gets a value
fn put_index(mut f: Front, mut c: Check, n: int, m: int, k: int, v: int) -> int {
    let d = err_at(f, 205, n)
    say(f, "an element gets its value by an assignment")
    fix_node(f, d, n, 1)
    say_operand(f, m)
    say(f, "[")
    say_node(f, k)
    say(f, "] = ")
    say_node(f, v)
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    let p = node3(f.ast, N_INDEX(), at, f.ast.at.d[v], m, list_one(f.ast, k), 0)
    let s = node3(f.ast, N_ASSIGN(), at, to, p, 0, v)
    st_assign(f, c, s)
    return typed(f, c, n, TY_UNIT())
}

// m.getOrDefault(k, d) is m.get(k) ?? d
fn get_or(mut f: Front, mut c: Check, n: int, fld: int, obj: int, k: int, v: int, want: int) -> int {
    let t = seen_type(f, obj)
    let bare = !binds(f, n)
    let x = err_at(f, 205, n)
    say(f, "`get` gives an option; another value for a missing one is written with `??`")
    fix_node(f, x, n, 1)
    if !bare { say(f, "(") }
    say_node(f, obj)
    say(f, ".get(")
    say_node(f, k)
    say(f, ") ?? ")
    say_node(f, v)
    if !bare { say(f, ")") }
    let old = f.ast.b.d[fld]
    f.ast.b.d[fld] = NM_GET()
    let g = node3(f.ast, N_CALL(), f.ast.at.d[n], f.ast.to.d[n], fld, list_one(f.ast, node3(f.ast, N_ARG(), f.ast.at.d[k], f.ast.to.d[k], k, 0, 0)), 0)
    let gt = call_method(f, c, g, fld, obj, t, 0)
    f.ast.b.d[fld] = old
    let both = node3(f.ast, N_BIN(), f.ast.at.d[n], f.ast.to.d[n], OP_ELSE(), g, v)
    return typed(f, c, n, bin_else(f, c, both, ty_head(f.ty, gt), want))
}

// xs.chunks_exact(3), xs.as_chunks<3>(): arrays of three elements
fn exact_chunks(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, want: int) -> int {
    let g = f.ast.a.d[n]
    let count = list_len(f.ast, f.ast.b.d[n])
    mut x = 0
    if count == 1 { x = f.ast.a.d[list_at(f.ast, f.ast.b.d[n], 0)] }
    let real = name_of_str(f.nm, "array_chunks")
    f.ix.at = f.ast.at.d[fld]
    if method_find(f, t, real, c.us.got) == 0 { return 0 - 1 }
    if f.ast.k.d[g] == N_INST() && count == 0 { return renamed_call(f, c, n, fld, obj, t, real, want) }
    if count != 1 || f.ast.k.d[g] == N_INST() { return 0 - 1 }
    let known = f.ast.k.d[x] == N_INT()
    let d = err_at(f, 205, n)
    if known { say(f, "parts of a fixed length are arrays: the length is an argument of the type") } else { say(f, "parts of a length that is computed: `chunks` gives all of them, the last one may be shorter") }
    fix_node(f, d, n, b2i(known))
    say_operand(f, obj)
    if !known {
        say(f, ".chunks(")
        say_node(f, x)
        say(f, ")")
        return typed(f, c, n, TY_ERR())
    }
    say(f, ".array_chunks<")
    say_node(f, x)
    say(f, ">()")
    let ty1 = node3(f.ast, Y_GIVEN(), f.ast.at.d[x], f.ast.to.d[x], ty_num(f.ty, f.ast.a.d[x]), 0, 0)
    let inst = node3(f.ast, N_INST(), f.ast.at.d[n], f.ast.to.d[n], fld, list_one(f.ast, ty1), 0)
    let call1 = node3(f.ast, N_CALL(), f.ast.at.d[n], f.ast.to.d[n], inst, 0, 0)
    let old = f.ast.b.d[fld]
    f.ast.b.d[fld] = real
    let r = call_method(f, c, call1, fld, obj, t, want)
    f.ast.b.d[fld] = old
    return typed(f, c, n, r)
}

// .iter(), .clone(), .iter_mut(): the value itself, or the place
fn method_dropped(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, name: int, row: int) -> int {
    // iter() of a container is right, but says nothing: a note, where other names are mistakes
    mut code = 205
    if name == c.nm.d[CN_ITER()] && row == 1 { code = 1501 }
    let d = err(f, code, name_at(f, fld), f.ast.to.d[n])
    let k = f.ty.kind.d[t]
    let from = f.ast.to.d[obj]
    if row == 2 {
        say(f, "a place is lent with `mut` in front of it")
        fix_node(f, d, n, 1)
        say(f, "mut ")
        say_node(f, obj)
        if place_like(f, obj) { if place(f, c, obj, PL_ARG()) == TY_ERR() { return typed(f, c, n, TY_ERR()) } }
        return typed(f, c, n, ty_make(f.ty, K_MUT(), t, 0))
    }
    if row == 3 && !name_is(f.nm, name, "clone") {
        // toList of a chain: a List of its elements. Runs and lists are values already
        let e = chain_item(f, c, t, n)
        if e != 0 && elem_of(f, t) == 0 {
            say(f, "a List of the elements is made with `collect`")
            fix(f, d, from, f.ast.to.d[n], 1)
            say(f, ".collect()")
            return typed(f, c, n, nom1(f, LANG_LIST(), e))
        }
    }
    say_name(f, name)
    if row == 3 { say(f, " is not needed: every variable is a value of its own") } else { say(f, " is not needed here") }
    fix(f, d, from, f.ast.to.d[n], 1)
    return typed(f, c, n, t)
}

// x.unwrap_or(y) is x ?? y
fn method_or(mut f: Front, mut c: Check, n: int, obj: int, t: int, row: int, list: int) -> int {
    let inner = nom_arg(f, t, 0)
    mut y = 0
    if row != 6 { y = f.ast.a.d[list_at(f.ast, list, 0)] }
    if y != 0 { if f.ast.k.d[y] == N_CLOSURE() { y = f.ast.c.d[y] } }
    let bare = !binds(f, n)
    let d = err_at(f, 205, n)
    say(f, "another value for a missing one is written with `??`")
    fix_node(f, d, n, 1)
    if !bare { say(f, "(") }
    say_node(f, obj)
    say(f, " ?? ")
    if y == 0 { say_default(f, inner) } else {
        let k = f.ast.k.d[y]
        let loose = k == N_CLOSURE() || k == N_CHAIN() || k == N_RANGE() || k == N_IS()
        mut low = loose
        if k == N_BIN() { low = f.ast.a.d[y] >= OP_EQ() && f.ast.a.d[y] != OP_ELSE() }
        if low { say(f, "(") }
        say_node(f, y)
        if low { say(f, ")") }
    }
    if !bare { say(f, ")") }
    if y == 0 { return typed(f, c, n, inner) }
    let both = node3(f.ast, N_BIN(), f.ast.at.d[n], f.ast.to.d[n], OP_ELSE(), obj, y)
    return typed(f, c, n, bin_else(f, c, both, t, 0))
}

// ",".join(xs) is xs.join(","). -1 = x is no sequence of texts
fn text_joins(mut f: Front, mut c: Check, n: int, obj: int, x: int) -> int {
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    if t == TY_ERR() { return typed(f, c, n, TY_ERR()) }
    f.ix.at = f.ast.at.d[n]
    let name = f.ast.b.d[f.ast.a.d[n]]
    if method_find(f, t, name, c.us.got) == 0 { return 0 - 1 }
    let d = err_at(f, 205, n)
    say(f, "the texts stand in front of `join`, what comes between them behind it")
    fix_node(f, d, n, 1)
    say_operand(f, x)
    say(f, ".join(")
    say_node(f, obj)
    say(f, ")")
    return typed(f, c, n, TY_STR())
}

// ---- calls whose function exists, but is called in another way elsewhere ------------------------------------------------------------
// d = the method that was found, which takes other arguments than were given. -1 = nothing special
// A closure, or the name of a function
fn gives_function(mut f: Front, c: Check, y: int) -> bool {
    if f.ast.k.d[y] == N_CLOSURE() { return true }
    if f.ast.k.d[y] != N_NAME() || c.vis.d[f.ast.a.d[y]] != 0 { return false }
    let r = name_find(f, c.module, f.ast.a.d[y], f.ast.at.d[y])
    if rk(r) != RK_DECL() { return false }
    return f.de.kind.d[rnum(r)] == D_FN()
}

// xs.count(|x| x > 0) of Kotlin, Swift and Ruby: the function chooses or changes the elements before they are counted, added, compared.
// It is never left out. -1 = no such method
fn with_function(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, want: int) -> int {
    let name = f.ast.b.d[fld]
    let y = f.ast.a.d[list_at(f.ast, f.ast.b.d[n], 0)]
    mut front = 0
    mut real = name
    if name == NM_COUNT() || name == NM_LEN() { front = name_of_str(f.nm, "filter") ; real = NM_COUNT() }
    if name_is(f.nm, name, "last") { front = name_of_str(f.nm, "filter") }
    if name_is(f.nm, name, "sum") || name_is(f.nm, name, "product") || name_is(f.nm, name, "mean") { front = name_of_str(f.nm, "map") }
    if name_is(f.nm, name, "first") { real = name_of_str(f.nm, "find") }
    if name == NM_MAX() || name == NM_MIN() { mut b = bytes_new(16) ; put_name(b, f.nm, name) ; put_str(b, "_by_key") ; real = name_of(f.nm, b.d, 0, b.n) }
    if front == 0 {
        if real == name { return 0 - 1 }
        f.ix.at = f.ast.at.d[fld]
        if method_find(f, t, real, c.us.got) == 0 { return 0 - 1 }
        return renamed_call(f, c, n, fld, obj, t, real, want)
    }
    let d = err(f, 205, name_at(f, fld), f.ast.to.d[n])
    tell_name(f, name)
    say(f, " takes no function; ")
    tell_name(f, front)
    say(f, " in front of it does")
    fix(f, d, name_at(f, fld), f.ast.to.d[n], 1)
    say_name(f, front)
    say(f, "(")
    say_node(f, y)
    say(f, ").")
    say_name(f, real)
    say(f, "()")
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    let fld1 = node3(f.ast, N_FIELD(), at, to, obj, front, 0)
    let args = f.ast.b.d[n]
    let call1 = node3(f.ast, N_CALL(), at, to, fld1, args, 0)
    let u = ty_head(f.ty, call_method(f, c, call1, fld1, obj, t, 0))
    if u == TY_ERR() { return typed(f, c, n, u) }
    f.ast.b.d[n] = 0
    f.ast.a.d[fld] = call1
    f.ast.b.d[fld] = real
    return call_method(f, c, n, fld, call1, u, want)
}

fn method_special(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, d: int, want: int) -> int {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let name = f.ast.b.d[fld]
    let np = info(f, d, I_NPAR()) - 1
    if count == np && (count == 0 || f.ast.b.d[list_at(f.ast, list, 0)] == 0) { return 0 - 1 }
    let a = list_at(f.ast, list, 0)
    // Only the standard Scene has these two spellings. Keep both arguments, including the name,
    // and let the canonical method check their types and the mutability of the receiver.
    if count == 2 && np == 1 && name_is(f.nm, name, "add_light") && pkg_of(f, d) == 1 && f.ty.kind.d[t] == K_NOM() {
        let b = list_at(f.ast, list, 1)
        if name_is(f.nm, f.de.name.d[f.ty.a.d[t]], "Scene") && pkg_of(f, f.ty.a.d[t]) == 1 && f.ast.b.d[a] == 0 && f.ast.c.d[a] == 0 && f.ast.c.d[b] == 0 {
            let label = f.ast.b.d[b]
            mut real = 0
            if name_is(f.nm, label, "power") { real = name_of_str(f.nm, "add_point_light") }
            if label == 0 || name_is(f.nm, label, "light") { real = name_of_str(f.nm, "add_named_light") }
            if real != 0 && method_find(f, t, real, c.us.got) == 1 {
                if pkg_of(f, c.us.got.d[0]) == 1 { return renamed_call(f, c, n, fld, obj, t, real, want) }
            }
        }
    }
    if name == NM_GET() && count == 2 && np == 1 {
        // d.get(k, 0)
        return get_or(f, c, n, fld, obj, f.ast.a.d[a], f.ast.a.d[list_at(f.ast, list, 1)], want)
    }
    if count != 1 || np != 0 { return 0 - 1 }
    let y = f.ast.a.d[a]
    if f.ast.b.d[a] == 0 && gives_function(f, c, y) {
        let done = with_function(f, c, n, fld, obj, t, want)
        if done >= 0 { return done }
    }
    if name_is(f.nm, name, "pop") {
        // xs.pop(0)
        let real = name_of_str(f.nm, "remove")
        f.ix.at = f.ast.at.d[fld]
        if method_find(f, t, real, c.us.got) != 1 { return 0 - 1 }
        return renamed_call(f, c, n, fld, obj, t, real, want)
    }
    // sort(key=f), sort(|a, b| …), max(key=f)
    let by_key = f.ast.b.d[a] != 0 && name_is(f.nm, f.ast.b.d[a], "key")
    if f.ast.k.d[y] != N_CLOSURE() && !by_key { return 0 - 1 }
    mut b = bytes_new(32)
    put_name(b, f.nm, name)
    put_str(b, "_by")
    mut two = false
    if f.ast.k.d[y] == N_CLOSURE() { two = list_len(f.ast, f.ast.a.d[y]) == 2 }
    if !two { put_str(b, "_key") }
    let real2 = name_of(f.nm, b.d, 0, b.n)
    f.ix.at = f.ast.at.d[fld]
    if method_find(f, t, real2, c.us.got) != 1 { return 0 - 1 }
    if by_key {
        let e = err_at(f, 205, n)
        say(f, "the function that gives the key is the argument of ")
        tell_name(f, real2)
        fix(f, e, name_at(f, fld), f.ast.at.d[y], 1)
        say_name(f, real2)
        say(f, "(")
        f.ast.b.d[a] = 0
        f.ast.b.d[fld] = real2
        let r = call_method(f, c, n, fld, obj, t, want)
        f.ast.b.d[fld] = name
        return r
    }
    return renamed_call(f, c, n, fld, obj, t, real2, want)
}

fn renamed_call(mut f: Front, mut c: Check, n: int, fld: int, obj: int, t: int, real: int, want: int) -> int {
    let name = f.ast.b.d[fld]
    msg_renamed(f, c, fld, name, real)
    f.ast.b.d[fld] = real
    let r = call_method(f, c, n, fld, obj, t, want)
    f.ast.b.d[fld] = name
    return r
}

// m.entry(k).or_insert(v) is m.entry(k, v). -1 = n is no such call
fn entry_call(mut f: Front, mut c: Check, n: int, g: int, want: int) -> int {
    let name = f.ast.b.d[g]
    let size = f.nm.size.d[name]
    if size < 9 || size > 14 { return 0 - 1 }
    let plain = name_is(f.nm, name, "or_insert")
    let with = name_is(f.nm, name, "or_insert_with")
    let none = name_is(f.nm, name, "or_default")
    if !plain && !with && !none { return 0 - 1 }
    let inner = f.ast.a.d[g]
    if f.ast.k.d[inner] != N_CALL() { return 0 - 1 }
    let h = f.ast.a.d[inner]
    if f.ast.k.d[h] != N_FIELD() { return 0 - 1 }
    if f.ast.b.d[h] != c.nm.d[CN_ENTRY()] || list_len(f.ast, f.ast.b.d[inner]) != 1 || f.ast.a.d[h] == 0 { return 0 - 1 }
    if list_len(f.ast, f.ast.b.d[n]) != b2i(!none) { return 0 - 1 }
    let key = list_at(f.ast, f.ast.b.d[inner], 0)
    let m = f.ast.a.d[h]
    let t = ty_head(f.ty, check_hint(f, c, m, 0))
    mut y = 0
    mut vt = 0
    if none {
        if tl_len(f.ty, f.ty.b.d[t]) == 2 && f.ty.kind.d[t] == K_NOM() { vt = nom_arg(f, t, 1) }
    } else {
        y = f.ast.a.d[list_at(f.ast, f.ast.b.d[n], 0)]
        if with && f.ast.k.d[y] == N_CLOSURE() { y = f.ast.c.d[y] }
    }
    let d = err_at(f, 205, n)
    say(f, "`entry` takes the value for a new key as its second argument and gives the place")
    fix_node(f, d, n, 1)
    say_node(f, m)
    say(f, ".entry(")
    say_node(f, key)
    say(f, ", ")
    if none { if vt != 0 { say_default(f, vt) } else { say(f, "?default") } } else { say_node(f, y) }
    say(f, ")")
    if none {
        arg_any(f, c, f.ast.a.d[key])
        if vt == 0 { return typed(f, c, n, TY_ERR()) }
        typed(f, c, n, ty_make(f.ty, K_MUT(), vt, 0))
        return vt
    }
    let at = f.ast.at.d[n]
    let base = c.work.n
    ints_push(c.work, key)
    ints_push(c.work, node3(f.ast, N_ARG(), f.ast.at.d[y], f.ast.to.d[y], y, 0, 0))
    let call1 = node3(f.ast, N_CALL(), at, f.ast.to.d[n], h, list_of(f.ast, c.work, base), 0)
    let r = call_method(f, c, call1, h, m, t, want)
    typed(f, c, n, f.ast.ty.d[call1])
    return r
}
