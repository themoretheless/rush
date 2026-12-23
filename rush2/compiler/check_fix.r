// Repairs that several messages use: values that may be missing, defaults, traits written out.
//
// A repair is a finished text: where nothing real can be offered there is none. tests/check.sh writes every one of them into its
// program and reads the program again.

// ---- where a value stands -------------------------------------------------------------------------------------------
// The form around node n, 0 = unknown. The parser makes the parts of a form before the whole
fn around(f: Front, n: int) -> int {
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    let k = f.ast.k.d[n]
    for m in irange(n + 1, min2(n + 5000, f.ast.k.n)) {
        if f.ast.k.d[m] > 0 && f.ast.at.d[m] <= at && f.ast.to.d[m] >= to {
            if f.ast.at.d[m] != at || f.ast.to.d[m] != to || f.ast.k.d[m] != k { return m }
        }
    }
    return 0
}

// Would `a ?? b` in the place of n be torn apart, by a dot behind it or a * beside it?
fn binds(f: Front, n: int) -> bool {
    let p = around(f, n)
    let k = f.ast.k.d[p]
    if k == N_FIELD() || k == N_TUPAT() || k == N_TRY() || k == N_UN() || k == N_MUT() || k == N_INST() { return true }
    if k == N_INDEX() || k == N_CALL() { return f.ast.a.d[p] == n }
    if k == N_BIN() { return f.ast.a.d[p] <= OP_SHR() }
    return false
}

fn say_open(mut f: Front, open: bool) { if open { say(f, "(") } }
fn say_shut(mut f: Front, open: bool) { if open { say(f, ")") } }

// ---- a value to begin with ---------------------------------------------------------------------------------------------
// Is there a value of type ty that says nothing, like 0 or an empty text?
fn is_easy(f: Front, ty: int, depth: int) -> bool {
    let t = ty_head(f.ty, ty)
    if is_int_ty(t) || is_float_ty(t) || var_class(f, t) > VC_ANY() || t == TY_BOOL() || is_text(f, t) || is_opt(f, t) { return true }
    let k = f.ty.kind.d[t]
    if k == K_ARR() { return depth < 3 && f.ty.kind.d[ty_head(f.ty, f.ty.b.d[t])] == K_NUM() && f.ty.a.d[ty_head(f.ty, f.ty.b.d[t])] >= 0 && is_easy(f, f.ty.a.d[t], depth + 1) }
    if elem_of(f, t) != 0 || is_nom(f, t, f.lang.d[LANG_MAP()]) { return true }
    if k == K_TUPLE() {
        for i in irange(0, tl_len(f.ty, f.ty.a.d[t])) { if depth > 3 || !is_easy(f, tl_at(f.ty, f.ty.a.d[t], i), depth + 1) { return false } }
        return true
    }
    if k == K_NOM() { return depth < 3 && parts_numbers(f, t) != 0 }
    return false
}

// Only where the text that is replaced means just this value (unwrap_or_default). A repair never invents a value: it has a hole there, ?value,
// because 0 passes the check and says something false
fn say_default(mut f: Front, ty: int) {
    let t = ty_head(f.ty, ty)
    let k = f.ty.kind.d[t]
    if is_int_ty(t) || var_class(f, t) == VC_INT() { say(f, "0") ; return }
    if is_float_ty(t) || var_class(f, t) == VC_FLOAT() { say(f, "0.0") ; return }
    if t == TY_BOOL() { say(f, "false") ; return }
    if is_text(f, t) { say_quote(f) ; say_quote(f) ; return }
    if is_opt(f, t) { say(f, "None") ; return }
    if !is_easy(f, t, 0) { say(f, "?value") ; return }
    if k == K_ARR() { say(f, "[") ; say_default(f, f.ty.a.d[t]) ; say(f, "; ") ; say_int(f, f.ty.a.d[ty_head(f.ty, f.ty.b.d[t])]) ; say(f, "]") ; return }
    if is_nom(f, t, f.lang.d[LANG_MAP()]) { say(f, "Map()") ; return }
    if elem_of(f, t) != 0 { say(f, "[]") ; return }
    if k == K_TUPLE() {
        say(f, "(")
        for i in irange(0, tl_len(f.ty, f.ty.a.d[t])) { if i > 0 { say(f, ", ") } ; say_default(f, tl_at(f.ty, f.ty.a.d[t], i)) }
        say(f, ")")
        return
    }
    let d = f.ty.a.d[t]
    say_name(f, f.de.name.d[d])
    say(f, "(")
    for j in irange(0, info(f, d, I_NFIELDS())) { if j > 0 { say(f, ", ") } ; say_default(f, f.de.pool.d[field_rec(f, d, j) + FI_TYPE()]) }
    say(f, ")")
}

// The number type of all parts of a small structure, 0 = its parts are something else or cannot be reached
fn parts_numbers(f: Front, ty: int) -> int {
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] != K_NOM() { return 0 }
    let d = f.ty.a.d[t]
    if f.de.kind.d[d] != D_STRUCT() || f.de.state.d[d] < 2 { return 0 }
    let nf = info(f, d, I_NFIELDS())
    if nf == 0 || nf > 8 { return 0 }
    let first = f.de.pool.d[field_rec(f, d, 0) + FI_TYPE()]
    if !is_int_ty(first) && !is_float_ty(first) { return 0 }
    for i in irange(0, nf) { if f.de.pool.d[field_rec(f, d, i) + FI_TYPE()] != first || f.de.pool.d[field_rec(f, d, i) + FI_NAME()] == 0 { return 0 } }
    return first
}

// ---- a value that may be missing --------------------------------------------------------------------------------------------
// Can `?` take the value out of type h here? 0 = no, 1 = yes, 2 = when the function gets a `!` behind its result
fn passes(f: Front, c: Check, h: int) -> int {
    if c.contract != 0 || par_round(c) != 0 { return 0 }
    let r = ty_head(f.ty, c.ret)
    if c.ret == 0 || var_class(f, r) == VC_ANY() { return 1 }
    if is_opt(f, h) { return b2i(is_opt(f, r)) }
    if is_res(f, r) { return 1 }
    if c.clo != 0 || c.d <= 0 || is_opt(f, r) { return 0 }
    if f.de.kind.d[c.d] != D_FN() { return 0 }
    // The signature of a function of a trait is not its own
    let own = f.de.own.d[c.d]
    if own != 0 { if f.de.kind.d[own] == D_TRAIT() { return 0 } ; if f.de.kind.d[own] == D_IMPL() { if info(f, own, I_TRAIT()) != 0 { return 0 } } }
    return 2
}

fn say_error_type(mut f: Front, h: int) {
    let e = nom_arg(f, h, 1)
    say(f, " !")
    if !is_nom(f, e, f.lang.d[LANG_ERROR()]) && e != TY_ERR() && var_class(f, e) < 0 { say(f, " ") ; say_ty(f, e) }
}

// The value n of type T? or T ! E is wanted without its wrapping: `?` behind it, when that is possible here
fn fix_pass(mut f: Front, mut c: Check, d: int, n: int, h: int) {
    let way = passes(f, c, h)
    let bare = is_tight(f, n)
    mut at = f.ast.at.d[n]
    if bare { at = f.ast.to.d[n] }
    if way == 0 {
        // None on the way to an error
        if is_opt(f, h) && is_res(f, ty_head(f.ty, c.ret)) && c.contract == 0 && par_round(c) == 0 {
            let y = fix_node(f, d, n, 0)
            say_operand(f, n)
            // The error of the function: Error takes a text, for another type only its author knows the value
            if is_nom(f, nom_arg(f, ty_head(f.ty, c.ret), 1), f.lang.d[LANG_ERROR()]) {
                say(f, ".ok_or(Error(")
                say_quote(f)
                say(f, "nothing found")
                say_quote(f)
                say(f, "))?")
            } else { say(f, ".ok_or(?error)?") }
            fix_title(f, y)
            say(f, "an error when there is none")
        }
        return
    }
    mut x = 0
    if way == 1 { x = fix(f, d, at, f.ast.to.d[n], 0) } else {
        let s = sig_end(f, c.d)
        x = fix(f, d, s, s, 0)
        say_error_type(f, h)
        fix_also(f, at, f.ast.to.d[n])
    }
    if !bare { say_operand(f, n) }
    say(f, "?")
    fix_title(f, x)
    if is_opt(f, h) { say(f, "return None when there is none") ; return }
    say(f, "pass the error on")
    if way == 2 && f.de.name.d[c.d] != NM_MAIN() { say(f, "; who calls ") ; tell_name(f, f.de.name.d[c.d]) ; say(f, " does the same") }
}

// T? or T ! E where the T is wanted, a value of type w
fn fix_unwrap(mut f: Front, mut c: Check, d: int, n: int, h: int, w: int) {
    let open = binds(f, n)
    fix_pass(f, c, d, n, h)
    if is_easy(f, w, 0) {
        let y = fix_node(f, d, n, 0)
        say_open(f, open)
        say_operand(f, n)
        say(f, " ?? ?value")
        say_shut(f, open)
        fix_title(f, y)
        say(f, "another value instead")
    }
    let z = fix_node(f, d, n, 0)
    say_operand(f, n)
    say(f, ".unwrap()")
    fix_title(f, z)
    say(f, "it is always there; otherwise the task ends")
}

// The text x is read as a number of type t. n = what is replaced: x itself, or int(x)
fn fix_parse(mut f: Front, mut c: Check, d: int, n: int, x: int, t: int) {
    let way = passes(f, c, nom2(f, LANG_RESULT(), t, ty_make(f.ty, K_NOM(), f.lang.d[LANG_ERROR()], 0)))
    if way > 0 {
        mut y = 0
        if way == 1 { y = fix_node(f, d, n, 0) } else {
            let s = sig_end(f, c.d)
            y = fix(f, d, s, s, 0)
            say(f, " !")
            fix_also(f, f.ast.at.d[n], f.ast.to.d[n])
        }
        say_parse(f, x, t)
        say(f, "?")
        fix_title(f, y)
        say(f, "read the number, pass an error on")
    }
    let open = binds(f, n)
    let z = fix_node(f, d, n, 0)
    say_open(f, open)
    say_parse(f, x, t)
    say(f, " ?? ?value")
    say_shut(f, open)
    fix_title(f, z)
    say(f, "read the number, or take another one")
}

fn say_parse(mut f: Front, n: int, t: int) {
    say_ty(f, t)
    say(f, ".parse(")
    say_node(f, n)
    say(f, ")")
}

// ---- traits --------------------------------------------------------------------------------------------------------------------------
// The type h lacks the trait t: the impl as text with its functions as holes
fn fix_impl(mut f: Front, d: int, n: int, h: int, t: int) {
    let td = f.ty.a.d[t]
    if f.de.kind.d[td] != D_TRAIT() { return }
    let k = f.ty.kind.d[h]
    if k != K_NOM() || is_opt(f, h) || is_res(f, h) { why(f, d, decl_at(f, td)) ; say_decl(f, td) ; return }
    let own = f.ty.a.d[h]
    if pkg_of(f, own) == 1 { why(f, d, decl_at(f, td)) ; say_decl(f, td) ; return }
    let x = impl_begin(f, d, own)
    say_ty(f, t)
    say(f, " for ")
    say_ty(f, h)
    say(f, " {")
    let list = info(f, td, I_MEMBERS())
    let pars = tl_cat(f, tl_one(f.ty, info(f, td, I_SELF())), info(f, td, I_GENS()))
    for i in irange(0, pool_len(f, list)) {
        let g = pool_at(f, list, i)
        if f.de.kind.d[g] == D_FN() { if !has_body(f, g) {
            put(f.dg.text, 10)
            say(f, "    ")
            sig(f, g)
            say_fn_as(f, g, pars, tl_cat(f, tl_one(f.ty, h), f.ty.b.d[t]))
            say(f, " { ?")
            say_name(f, f.de.name.d[g])
            say(f, " }")
        } }
    }
    put(f.dg.text, 10)
    say(f, "}")
    fix_title(f, x)
    say(f, "implement the trait")
}

// A new impl stands behind the declaration of the type
fn impl_begin(mut f: Front, d: int, own: int) -> int {
    let end = f.ast.to.d[f.de.node.d[own]]
    let x = fix(f, d, end, end, 0)
    put(f.dg.text, 10)
    put(f.dg.text, 10)
    say(f, "impl ")
    return x
}

fn tl_cat(mut f: Front, a: int, b: int) -> int {
    let base = f.ix.stk.n
    for i in irange(0, tl_len(f.ty, a)) { ints_push(f.ix.stk, tl_at(f.ty, a, i)) }
    for j in irange(0, tl_len(f.ty, b)) { ints_push(f.ix.stk, tl_at(f.ty, b, j)) }
    return stk_list(f, base)
}

// An operator for a structure of numbers, written out: part by part. b = 0 for one operand. False: this is not such a case
fn fix_operator(mut f: Front, d: int, op: int, a: int, b: int) -> bool {
    let num = parts_numbers(f, a)
    let same = b == a
    if num == 0 || op_trait(op) == 0 { return false }
    if !same && b != 0 && !is_number(f, b) { return false }
    if op == OP_ADD() || op == OP_SUB() { if b != 0 && !same { return false } }
    if op == OP_REM() || (op == OP_NEG() && num == TY_U64()) { return false }
    let own = f.ty.a.d[a]
    if pkg_of(f, own) == 1 { return false }
    let td = f.lang.d[op_trait(op)]
    if td == 0 { return false }
    let g = op_function(f, td)
    if g == 0 { return false }
    let x = impl_begin(f, d, own)
    say_name(f, f.de.name.d[td])
    if b != 0 && !same { say(f, "<") ; say_ty(f, num) ; say(f, ">") }
    say(f, " for ")
    say_ty(f, a)
    say(f, " {")
    put(f.dg.text, 10)
    say(f, "    fn ")
    say_name(f, f.de.name.d[g])
    say(f, "(self")
    if same { say(f, ", other: ") ; say_ty(f, a) }
    if b != 0 && !same { say(f, ", k: ") ; say_ty(f, num) }
    say(f, ") -> ")
    say_ty(f, a)
    say(f, " { ")
    say_ty(f, a)
    say(f, "(")
    for i in irange(0, info(f, own, I_NFIELDS())) {
        let name = f.de.pool.d[field_rec(f, own, i) + FI_NAME()]
        if i > 0 { say(f, ", ") }
        if b == 0 { say(f, "-") }
        say(f, "self.")
        say_name(f, name)
        if b != 0 { say(f, " ") ; put_op(f.dg.text, op) ; say(f, " ") }
        if same { say(f, "other.") ; say_name(f, name) }
        if b != 0 && !same { say(f, "k") }
    }
    say(f, ") }")
    put(f.dg.text, 10)
    say(f, "}")
    fix_title(f, x)
    say(f, "say once what ")
    say_op(f, op)
    say(f, " means")
    return true
}
