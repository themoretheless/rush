// Messages of the checker, first part: types that do not fit, operators, calls.
//
// Each one says what is wrong, what was expected and why, and the text to write. Families: 2xx names, 3xx types, 4xx places,
// 6xx contracts. A repair is certain only where the repaired program is the one reading that makes sense (spec 8.1).

// ---- helpers ------------------------------------------------------------------------------------------------------
fn err_at(mut f: Front, code: int, n: int) -> int { return err(f, code, f.ast.at.d[n], f.ast.to.d[n]) }
fn why_node(mut f: Front, d: int, n: int) { why(f, d, f.ast.at.d[n]) }
fn fix_node(mut f: Front, d: int, n: int, safe: int) -> int { return fix(f, d, f.ast.at.d[n], f.ast.to.d[n], safe) }
fn fix_behind(mut f: Front, d: int, n: int, safe: int) -> int { return fix(f, d, f.ast.to.d[n], f.ast.to.d[n], safe) }
fn fix_before(mut f: Front, d: int, n: int, safe: int) -> int { return fix(f, d, f.ast.at.d[n], f.ast.at.d[n], safe) }
fn say_node(mut f: Front, n: int) { say_source(f, f.ast.at.d[n], f.ast.to.d[n]) }
fn say_quote(mut f: Front) { put(f.dg.text, 34) }

// The source of node n: its first line, not more than 60 bytes of it
fn tell_node(mut f: Front, n: int) {
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    mut p = at
    while p < to && p < at + 60 && f.src.text.d[p] != 10 { p += 1 }
    if p < to {
        // Not in the middle of a character
        while p > at && f.src.text.d[p] >= 128 && f.src.text.d[p] < 192 { p -= 1 }
        while p > at && f.src.text.d[p - 1] == 32 { p -= 1 }
    }
    say_tick(f)
    say_source(f, at, p)
    if p < to { say(f, " ...") }
    say_tick(f)
}

// Can .name stand behind the text of n without parentheses?
fn is_tight(f: Front, n: int) -> bool {
    let k = f.ast.k.d[n]
    return k == N_NAME() || k == N_FIELD() || k == N_CALL() || k == N_INDEX() || k == N_TUPAT() || k == N_INST() || k == N_TRY() || k == N_STR() || k == N_FSTR() || k == N_ARRAY() || k == N_REPEAT() || k == N_TUPLE() || k == N_CHAR()
}

fn say_operand(mut f: Front, n: int) {
    let bare = is_tight(f, n)
    if !bare { say(f, "(") }
    say_node(f, n)
    if !bare { say(f, ")") }
}

// 1 parameter, 2 parameters
fn say_count(mut f: Front, n: int, word1: str) {
    if n == 0 { say(f, "no") } else { say_int(f, n) }
    say(f, " ")
    say(f, word1)
    if n != 1 { say(f, "s") }
}

// The parameters from number `from` on as holes: ?x, ?y
fn say_params(mut f: Front, g: int, from: int) {
    mut first = true
    for i in irange(from, info(f, g, I_NPAR())) {
        let p = param_node(f, g, i)
        if f.ast.c.d[p] == 0 {
            if !first { say(f, ", ") }
            first = false
            if param_mut(f, g, i) { say(f, "mut ") }
            say(f, "?")
            say_name(f, f.ast.a.d[p])
        }
    }
}

fn say_here(mut f: Front, n: int) { if n == 1 { say(f, "here is one") } else { if n == 0 { say(f, "here is none") } else { say(f, "here are ") ; say_int(f, n) } } }

fn say_result(mut f: Front, r: int) { if ty_head(f.ty, r) == TY_UNIT() { say(f, "nothing") } else { tell_ty(f, r) } }

// Behind the result type of function d, or behind its parameters: where -> T and ! Error are written
fn sig_end(f: Front, d: int) -> int {
    let n = f.de.node.d[d]
    let r = dec(f.ast, n, R_RESULT())
    if r != 0 { return f.ast.to.d[r] }
    let ps = dec(f.ast, n, R_PARAMS())
    mut p = decl_to(f, d)
    if list_len(f.ast, ps) > 0 { p = f.ast.to.d[list_at(f.ast, ps, list_len(f.ast, ps) - 1)] }
    let end = f.ast.to.d[n]
    while p < end && f.src.text.d[p] != 41 { p += 1 }
    if p >= end { return decl_to(f, d) }
    return p + 1
}

// Behind the outermost declaration around d
fn decl_end(f: Front, d: int) -> int {
    if d <= 0 { return 0 }
    if f.de.own.d[d] != 0 { return f.ast.to.d[f.de.node.d[f.de.own.d[d]]] }
    return f.ast.to.d[f.de.node.d[d]]
}

// Why results have the type c.ret
fn msg_ret_why(mut f: Front, mut c: Check, d: int) {
    if c.clo != 0 && c.retn != 0 { why_node(f, d, c.retn) ; say(f, "the results of this closure go here") ; return }
    if c.retn != 0 { why_node(f, d, c.retn) ; say(f, "the type of the result is written here") ; return }
    if c.d > 0 { why(f, d, decl_at(f, c.d)) ; say(f, "no result is written at this function") }
}

// ---- why a type is wanted -------------------------------------------------------------------------------------------
fn why_type(mut f: Front, d: int, n: int, w: int, wk: int, wa: int) {
    if wk == 0 { return }
    if wk == WHY_PARAM() {
        if wa == 0 { return }
        why_node(f, d, wa)
        say(f, "the parameter is `")
        if f.ast.d.d[wa] == 1 { say(f, "mut ") }
        say_name(f, f.ast.a.d[wa])
        if f.ast.b.d[wa] != 0 { say(f, ": ") ; say_node(f, f.ast.b.d[wa]) }
        say(f, "`")
        return
    }
    if wk == WHY_FIELD() {
        if wa == 0 { return }
        why_node(f, d, wa)
        say(f, "the part is `")
        if f.ast.a.d[wa] != 0 { say_name(f, f.ast.a.d[wa]) ; say(f, ": ") }
        if f.ast.b.d[wa] != 0 { say_node(f, f.ast.b.d[wa]) }
        say(f, "`")
        return
    }
    if wk == WHY_INDEX() || wk == WHY_COUNT() || wk == WHY_COND() || wk == WHY_LOGIC() || wk == WHY_CLAUSE() || wk == WHY_TEXT() || wk == WHY_LANE() {
        why_node(f, d, n)
        if wk == WHY_INDEX() { say(f, "positions are `int`") }
        if wk == WHY_COUNT() { say(f, "numbers of things are `int`") }
        if wk == WHY_COND() { say(f, "a condition is a `bool`") }
        if wk == WHY_LOGIC() { say(f, "`&&`, `||` and `!` join conditions") }
        if wk == WHY_CLAUSE() { say(f, "a clause of a contract is a condition") }
        if wk == WHY_TEXT() { say(f, "the text of an assertion is a `str`") }
        if wk == WHY_LANE() { say(f, "every lane has this type") }
        return
    }
    if wa != 0 { why_other(f, d, w, wk, wa) }
}

fn why_other(mut f: Front, d: int, w: int, wk: int, wa: int) {
    if wk == WHY_LOCAL() { why_node(f, d, f.lo.node.d[wa]) } else { why_node(f, d, wa) }
    if wk == WHY_RESULT() { say(f, "the function returns ") ; tell_ty(f, w) ; return }
    if wk == WHY_TYPE() { say(f, "the type is written here") ; return }
    if wk == WHY_PLACE() { tell_node(f, wa) ; say(f, " has the type ") ; tell_ty(f, w) ; return }
    if wk == WHY_LITERAL() { say(f, "the value that is looked at is ") ; tell_a(f, w) ; return }
    if wk == WHY_OPERAND() { say(f, "the operation is done in ") ; tell_ty(f, w) ; return }
    if wk == WHY_CLOSURE() { say(f, "this closure has to give ") ; tell_ty(f, w) ; return }
    if wk == WHY_KEY() { say(f, "the keys are ") ; tell_ty(f, w) ; return }
    if wk == WHY_OLD() { say(f, "`..` takes over the parts of a value of the same type") ; return }
    if wk == WHY_DEFAULT() { say(f, "the type is written here") ; return }
    say(f, "this value is ")
    tell_a(f, w)
}

// ---- a value of type h where w is wanted ------------------------------------------------------------------------------
fn msg_mismatch(mut f: Front, mut c: Check, node1: int, h: int, w: int, wk: int, wa: int) {
    if h == TY_ERR() || w == TY_ERR() { return }
    if var_class(f, h) > VC_ANY() { msg_mismatch(f, c, node1, ty_shown(f, h), w, wk, wa) ; return }
    // The value of a block is its last expression
    mut n = node1
    while f.ast.k.d[n] == N_BLOCK() && f.ast.b.d[n] != 0 { n = f.ast.b.d[n] }
    if h == TY_UNIT() && (f.ast.k.d[n] == N_BLOCK() || is_if(f, n)) { msg_no_result(f, c, n, w, wk, wa) ; return }
    if mismatch_sure(f, c, n, h, w, wk, wa) { return }
    let d = err_at(f, 308, n)
    f.dg.want.d[d] = w
    f.dg.got.d[d] = h
    say(f, "expected ")
    tell_ty(f, w)
    if h == TY_UNIT() { say(f, ", but this has no value") } else { say(f, ", found ") ; tell_ty(f, h) }
    why_type(f, d, n, w, wk, wa)
    if wk == WHY_PARAM() && w == TY_STR() && http_arg(f, c, d, n, h, wa) { return }
    if f.ast.k.d[n] == N_NAME() && rk(f.ast.rf.d[n]) == RK_LOCAL() && elem_of(f, h) != 0 && is_list(f, w) {
        // mut all = [""] and later `return all` for a List<String>: the type belongs to the first line
        let v = rnum(f.ast.rf.d[n])
        if v >= c.lo0 && made_alone(f, c, v) && (f.ty.flags.d[w] & TF_VAR()) == 0 {
            let s = made_by(c, v)
            if f.ast.b.d[s] == 0 && f.ast.k.d[f.ast.c.d[s]] == N_ARRAY() {
                fix_behind(f, d, f.lo.node.d[v], 0)
                say(f, ": ")
                say_ty(f, w)
                return
            }
        }
    }
    if is_template(f, w) && is_text(f, h) {
        // A text that was computed may hold what somebody typed: it is one value, never a part of the command
        why(f, d, f.ast.at.d[n])
        say(f, "a template keeps texts and values apart, which a finished text does not; as one value it is written `{…}`")
        let y = fix_node(f, d, n, 0)
        say(f, "f") ; put(f.dg.text, 34) ; say(f, "{") ; say_node(f, n) ; say(f, "}") ; put(f.dg.text, 34)
        fix_title(f, y)
        say(f, "the whole text is one value")
        return
    }
    if wk == WHY_TYPE() { fix_written(f, d, wa, h, f.ast.at.d[n]) }
    if wk == WHY_PLACE() && w == TY_INT() && is_float_ty(h) && f.ast.k.d[wa] == N_NAME() {
        let root = root_local(f, wa)
        if fix_start(f, c, d, root) { f.lo.ty.d[root] = h ; return }
    }
    if wk == WHY_PARAM() && w == TY_INT() && is_float_ty(h) && c.us.mp.recv != 0 {
        // start.max(end[n]) with `mut start = 0`: the variable was meant to be a float
        let own = root_local(f, c.us.mp.recv)
        if f.ast.k.d[c.us.mp.recv] == N_NAME() { if fix_start(f, c, d, own) { f.lo.ty.d[own] = h ; return } }
    }
    mismatch_fix(f, c, d, n, h, w)
    if wk == WHY_PLACE() { fix_new_name(f, c, d, wa, n) }
}

// The end of a function or a branch without a value
fn msg_no_result(mut f: Front, mut c: Check, n: int, w: int, wk: int, wa: int) {
    let to = f.ast.to.d[n]
    let d = err(f, 331, max2(to - 1, f.ast.at.d[n]), to)
    f.dg.want.d[d] = w
    f.dg.got.d[d] = TY_UNIT()
    if is_if(f, n) { say(f, "this `if` gives no value when its condition is false, ") } else { say(f, "this block ends without a value, ") }
    tell_a(f, w)
    say(f, " is expected")
    why_type(f, d, n, w, wk, wa)
    if is_if(f, n) {
        fix(f, d, to, to, 0)
        say(f, " else { ")
        say(f, "?value }")
        return
    }
    // The body of |x| n += x has no braces around it
    if f.src.text.d[to - 1] != 125 || f.src.text.d[f.ast.at.d[n]] != 123 {
        fix(f, d, f.ast.at.d[n], f.ast.at.d[n], 0)
        say(f, "{ ")
        fix_also(f, to, to)
        say(f, "; ?value }")
        return
    }
    mut p = to - 1
    while p > f.ast.at.d[n] + 1 && f.src.text.d[p - 1] <= 32 { p -= 1 }
    fix(f, d, p, p, 0)
    if p < to - 1 && has_line(f, p, to - 1) { say_inner(f, to - 1) } else { say(f, " ") }
    say(f, "?value")
    if p == to - 1 { say(f, " ") }
}

// The value inside of T ! E: nobody writes an error as the value to begin with
fn want_easy(f: Front, w: int) -> int {
    let t = ty_head(f.ty, w)
    if is_res(f, t) { return ty_head(f.ty, nom_arg(f, t, 0)) }
    return t
}

fn has_line(f: Front, from: int, to: int) -> bool {
    for i in irange(from, to) { if f.src.text.d[i] == 10 { return true } }
    return false
}

// A new line inside of the block that ends with the } at `to`
fn say_inner(mut f: Front, to: int) {
    say_indent(f, to)
    say(f, "    ")
}

// Mistakes with one certain repair. True: reported
// (0, 1, 0) or [0, 1, 0] where a structure of as many numbers is wanted: Vec3(0, 1, 0)
fn numbers_made(mut f: Front, n: int, w: int, wk: int, wa: int) -> bool {
    let k = f.ast.k.d[n]
    if (k != N_TUPLE() && k != N_ARRAY()) || f.ty.kind.d[w] != K_NOM() { return false }
    let d = f.ty.a.d[w]
    if f.de.kind.d[d] != D_STRUCT() { return false }
    sig(f, d)
    let list = f.ast.a.d[n]
    let count = list_len(f.ast, list)
    if count < 2 || info(f, d, I_NFIELDS()) != count || parts_numbers(f, w) == 0 { return false }
    for i in irange(0, count) { if !is_number(f, ty_head(f.ty, seen_type(f, list_at(f.ast, list, i)))) { return false } }
    let x = err_at(f, 308, n)
    f.dg.want.d[x] = w
    say(f, "a value of ")
    tell_ty(f, w)
    say(f, " is made with its name")
    why_type(f, x, n, w, wk, wa)
    fix_node(f, x, n, 1)
    say_ty(f, w)
    say(f, "(")
    say_source(f, f.ast.at.d[n] + 1, f.ast.to.d[n] - 1)
    say(f, ")")
    return true
}

fn mismatch_sure(mut f: Front, mut c: Check, n: int, h: int, w: int, wk: int, wa: int) -> bool {
    let k = f.ast.k.d[n]
    let wi = want_inner(f, w)
    if numbers_made(f, n, wi, wk, wa) { return true }
    if h == TY_F64() && is_float_ty(wi) {
        let d = err_at(f, 308, n)
        f.dg.want.d[d] = wi
        f.dg.got.d[d] = h
        say(f, "an `f64` is rounded where ")
        tell_a(f, wi)
        say(f, " is wanted; that is written")
        why_type(f, d, n, wi, wk, wa)
        fix_node(f, d, n, 1)
        say_ty(f, wi)
        say(f, "(")
        say_node(f, n)
        say(f, ")")
        return true
    }
    if k == N_STR() && f.ty.kind.d[wi] == K_NOM() {
        // "gpu" where a variant Gpu exists
        let i = variant_like(f, f.ty.a.d[wi], name_of(f.nm, f.src.lits.d, f.ast.a.d[n], f.ast.b.d[n]))
        if i >= 0 { variant_spelled(f, c, n, wi, i) ; return true }
    }
    if k == N_CHAR() && is_text(f, wi) {
        let d2 = err_at(f, 308, n)
        say(f, "a text is written between double quotes, single quotes make a `char`")
        why_type(f, d2, n, wi, wk, wa)
        fix_node(f, d2, n, 1)
        say_quote(f)
        say_source(f, f.ast.at.d[n] + 1, f.ast.to.d[n] - 1)
        say_quote(f)
        return true
    }
    if k == N_STR() && wi == TY_CHAR() && f.ast.b.d[n] > 0 && f.ast.to.d[n] - f.ast.at.d[n] < 13 && one_char(f, n) {
        msg_char_text(f, c, n)
        return true
    }
    if f.ty.kind.d[h] == K_META() && (f.ty.kind.d[wi] == K_FN() || f.ty.kind.d[wi] == K_DFN()) {
        // xs.map(f64)
        let d3 = err_at(f, 205, n)
        say(f, "a type is no function; a closure calls it")
        fix_node(f, d3, n, 1)
        say(f, "|x| ")
        say_node(f, n)
        say(f, "(x)")
        return true
    }
    if elem_of(f, wi) != 0 {
        let v = chain_item(f, c, h, n)
        if v != 0 {
            msg_collect(f, c, n, h, v)
            return true
        }
    }
    return false
}

// Is the text of the constant one character?
fn one_char(f: Front, n: int) -> bool {
    let s = f.ast.a.d[n]
    let size = f.ast.b.d[n]
    let b = f.src.lits.d[s]
    if b < 128 { return size == 1 }
    if b < 224 { return size == 2 }
    if b < 240 { return size == 3 }
    return size == 4
}

// Texts that could be meant, none of them certain
// What a value that is no text offers where a text is wanted: bytes are read as UTF-8, an answer has its text, a structure its parts
fn fix_as_text(mut f: Front, mut c: Check, d: int, n: int, h: int, wi: int) {
    if part_of_run(f, h) == TY_U8() {
        fix_node(f, d, n, 0)
        say(f, "str.from_utf8(")
        say_node(f, n)
        say(f, ")")
        if passes(f, c, nom2(f, LANG_RESULT(), TY_STR(), ty_make(f.ty, K_NOM(), f.lang.d[LANG_ERROR()], 0))) == 1 { say(f, "?") } else { say(f, ".unwrap()") }
        return
    }
    if f.ty.kind.d[h] != K_NOM() { return }
    f.ix.at = f.ast.at.d[n]
    let name = name_of_str(f.nm, "text")
    if method_find(f, h, name, c.us.got) == 1 {
        let g = c.us.got.d[0]
        let r = ty_head(f.ty, info(f, g, I_RESULT()))
        if info(f, g, I_NPAR()) == 1 && (is_text(f, r) || is_res(f, r)) {
            fix_node(f, d, n, 0)
            say_operand(f, n)
            say(f, ".text()")
            if is_res(f, r) { say(f, "?") }
            return
        }
    }
    let e = f.ty.a.d[h]
    if f.de.kind.d[e] != D_STRUCT() { return }
    sig(f, e)
    if pkg_of(f, e) == 1 && name_is(f.nm, f.de.name.d[e], "Entry") && f.de.name.d[f.de.own.d[e]] == 0 {
        // for e in fs.read_dir(d)? { fs.read_text(e) }: the place, never the name alone
        fix_node(f, d, n, 1)
        say_operand(f, n)
        say(f, ".path")
        return
    }
    let first = info(f, e, I_FIELDS())
    mut said = 0
    for i in irange(0, info(f, e, I_NFIELDS())) {
        let r2 = first + i * FI_SIZE()
        if said < 3 && is_text(f, ty_head(f.ty, f.de.pool.d[r2 + FI_TYPE()])) && field_near(f, c, e, r2) {
            fix_node(f, d, n, 0)
            say_operand(f, n)
            say(f, ".")
            say_name(f, f.de.pool.d[r2 + FI_NAME()])
            said += 1
        }
    }
}

// Wrapping arithmetic and operations on bits: such a value uses all bits of its type, so T(x) around it ends the task as soon as the highest one
// is set. That it was meant to be a T from the beginning is as likely
fn uses_bits(f: Front, n: int) -> bool {
    for i in irange(f.ast.at.d[n], f.ast.to.d[n]) {
        let ch = f.src.text.d[i]
        let next = f.src.text.d[i + 1]
        if ch == 94 || ((ch == 42 || ch == 43 || ch == 45) && (next == 37 || next == 124)) || (ch == 60 && next == 60) { return true }
    }
    return false
}

fn mismatch_fix(mut f: Front, mut c: Check, d: int, n: int, h: int, w: int) {
    let wi = want_inner(f, w)
    if wi == TY_BOOL() && fix_truth(f, d, n, h) { return }
    if is_opt(f, h) || is_res(f, h) { fix_unwrap(f, c, d, n, h, wi) ; return }
    let hk = f.ty.kind.d[h]
    if hk == K_NOM() && f.ty.kind.d[wi] == K_NOM() {
        let sd = f.ty.a.d[h]
        let md = f.ty.a.d[wi]
        if pkg_of(f, sd) == 1 && pkg_of(f, md) == 1 && name_is(f.nm, f.de.name.d[sd], "Sdf") && name_is(f.nm, f.de.name.d[md], "Mesh") {
            fix_node(f, d, n, 0)
            say_operand(f, n)
            say(f, ".to_mesh(?cell)?")
            return
        }
    }
    if (hk == K_FN() || hk == K_DFN()) && f.ty.a.d[h] == 0 && is_tight(f, n) { fix_behind(f, d, n, 0) ; say(f, "()") ; return }
    if is_text(f, wi) && h != TY_UNIT() {
        // f"{x}" of a list, of bytes, a structure or an enum passes the check and means something else
        if h > TY_STR() && hk != K_VAR() && hk != K_PAR() { fix_as_text(f, c, d, n, h, wi) ; return }
        fix_node(f, d, n, 0)
        say_ftext(f, n)
        return
    }
    if (is_int_ty(wi) || is_float_ty(wi)) && is_text(f, h) { fix_parse(f, c, d, n, n, wi) ; return }
    if is_int_ty(wi) && (is_float_ty(h) || is_int_ty(h) || h == TY_BOOL() || h == TY_CHAR() || is_plain_enum(f, h)) {
        let x = fix_node(f, d, n, b2i(is_int_ty(h) && !uses_bits(f, n)))
        say_ty(f, wi)
        say(f, "(")
        say_node(f, n)
        say(f, ")")
        if is_float_ty(h) {
            fix_title(f, x)
            say(f, "cut off behind the point")
            let y = fix_node(f, d, n, 0)
            say_ty(f, wi)
            say(f, "(")
            say_operand(f, n)
            say(f, ".round())")
            fix_title(f, y)
            say(f, "rounded")
        }
        return
    }
    if is_float_ty(wi) && (is_int_ty(h) || is_float_ty(h)) {
        fix_node(f, d, n, 0)
        say_ty(f, wi)
        say(f, "(")
        say_node(f, n)
        say(f, ")")
        return
    }
    if f.ty.kind.d[wi] == K_NOM() { why(f, d, decl_at(f, f.ty.a.d[wi])) ; say_decl(f, f.ty.a.d[wi]) }
    if f.ty.kind.d[wi] == K_DYN() { fix_impl(f, d, n, h, f.ty.a.d[wi]) }
}

// let t: int = 3.7: perhaps the type is what is wrong
fn fix_written(mut f: Front, d: int, y: int, h: int, at: int) {
    // Only when the whole value has the other type, not a part of it: behind the type stands `=`
    mut p = f.ast.to.d[y]
    while f.src.text.d[p] == 32 || f.src.text.d[p] == 61 { p += 1 }
    if p != at { return }
    if y == 0 || h == TY_UNIT() { return }
    let whole = ty_full(f.ty, h)
    if (f.ty.flags.d[whole] & TF_VAR()) != 0 && var_class(f, h) <= VC_ANY() { return }
    let x = fix_node(f, d, y, 0)
    say_filled(f, ty_shown(f, h))
    fix_title(f, x)
    say(f, "the type of the value")
}

// u = "five" where u is an int: a new variable of this name
fn fix_new_name(mut f: Front, mut c: Check, d: int, p: int, n: int) {
    if f.ast.k.d[p] != N_NAME() || rk(f.ast.rf.d[p]) != RK_LOCAL() { return }
    let v = rnum(f.ast.rf.d[p])
    if f.lo.depth.d[v] != c.depth || f.lo.kind.d[v] != LK_VAR() || f.ast.k.d[around(f, n)] != N_ASSIGN() { return }
    let x = fix_before(f, d, p, 0)
    say(f, "let ")
    fix_title(f, x)
    say(f, "a new variable of this name")
}

// A value that is no bool as a condition. True: a text was offered
fn fix_truth(mut f: Front, d: int, n: int, h: int) -> bool {
    if is_number(f, h) {
        fix_behind(f, d, n, b2i(is_int_ty(h) || var_class(f, h) == VC_INT()))
        say(f, " != 0")
        return true
    }
    if is_text(f, h) || elem_of(f, h) != 0 {
        fix_node(f, d, n, 0)
        say(f, "!")
        say_operand(f, n)
        say(f, ".is_empty()")
        return true
    }
    if is_opt(f, h) || is_res(f, h) {
        fix_node(f, d, n, 0)
        say_operand(f, n)
        if is_opt(f, h) { say(f, ".is_some()") } else { say(f, ".is_ok()") }
        return true
    }
    return false
}

// ---- operators ------------------------------------------------------------------------------------------------------------
fn say_op(mut f: Front, op: int) {
    put(f.dg.text, 96)
    put_op(f.dg.text, op)
    put(f.dg.text, 96)
}

// The integer division inside of n whose quotient is used as a float
fn quotient_in(f: Front, n: int) -> int {
    mut x = n
    while f.ast.k.d[x] == N_UN() || f.ast.k.d[x] == N_BLOCK() || (f.ast.k.d[x] == N_BIN() && f.ast.a.d[x] != OP_DIV()) { x = f.ast.b.d[x] }
    return x
}

fn msg_quotient(mut f: Front, mut c: Check, n: int, w: int, wk: int, wa: int) {
    let x = quotient_in(f, n)
    mut a = f.ast.b.d[x]
    let d = err_at(f, 310, x)
    f.dg.want.d[d] = w
    f.dg.got.d[d] = TY_INT()
    say(f, "integer division: the part behind the point is cut off before the result becomes a float")
    why_type(f, d, n, w, wk, wa)
    // let half = 1 / 2: the division stands where the name is made
    let r = f.ast.rf.d[a]
    if (f.ast.k.d[a] == N_INT() || f.ast.k.d[a] == N_FLOAT()) && rk(r) == RK_LOCAL() && rnum(r) >= c.lo0 {
        let made = c.us.num.d[rnum(r) - c.lo0]
        if made != 0 {
            a = f.ast.b.d[quotient_in(f, made)]
            why_node(f, d, made)
            say(f, "here two integers are divided")
        }
    }
    let x1 = fix_node(f, d, a, 0)
    say(f, "f64(")
    say_node(f, a)
    say(f, ")")
    fix_title(f, x1)
    say(f, "divide as floats")
    let x2 = fix_node(f, d, n, 0)
    if is_float_ty(w) { say_ty(f, w) } else { say(f, "f64") }
    say(f, "(")
    say_node(f, n)
    say(f, ")")
    fix_title(f, x2)
    say(f, "the whole quotient is meant")
}

fn msg_const(mut f: Front, n: int, ty: int, neg: int) {
    mut at = f.ast.at.d[n]
    let named = rk(f.ast.rf.d[n]) == RK_LOCAL()
    if neg == 1 && !named { while at > 0 && f.src.text.d[at] != 45 { at -= 1 } }
    let d = err(f, 345, at, f.ast.to.d[n])
    f.dg.want.d[d] = ty
    if named { put(f.dg.text, 96) }
    say_source(f, at, f.ast.to.d[n])
    if named { put(f.dg.text, 96) }
    say(f, " does not fit into ")
    tell_ty(f, ty)
    if named {
        why(f, d, f.ast.at.d[f.lo.node.d[rnum(f.ast.rf.d[n])]])
        say(f, "it is the name of the number ")
        if neg == 1 { say(f, "-") }
        say_int(f, f.ast.a.d[n])
    }
    if ty != TY_INT() && ty != TY_U64() {
        why(f, d, at)
        say(f, "its values are ")
        say_int(f, int_low(ty))
        say(f, " to ")
        say_int(f, int_high(ty))
    } else {
        why(f, d, at)
        if ty == TY_INT() { say(f, "an `int` has 64 bits with a sign; larger numbers fit into `u64` or `f64`") } else { say(f, "a `u64` has no negative values") }
    }
    if ty == TY_INT() { return }
    let x = fix(f, d, at, f.ast.to.d[n], 0)
    say_ty(f, ty)
    say(f, ".wrapping(")
    say_source(f, at, f.ast.to.d[n])
    say(f, ")")
    fix_title(f, x)
    say(f, "only the lower bits")
}

fn msg_mixed(mut f: Front, mut c: Check, n: int, a: int, b: int) -> int {
    let d = err_at(f, 309, n)
    f.dg.want.d[d] = a
    f.dg.got.d[d] = b
    tell_ty(f, a)
    say(f, " and ")
    tell_ty(f, b)
    say(f, " have no common integer type: one of them has to be converted")
    mut r = f.ast.c.d[n]
    mut l = f.ast.b.d[n]
    if f.ast.k.d[n] == N_ASSIGN() { l = 0 }
    if f.ast.k.d[n] != N_BIN() && f.ast.k.d[n] != N_ASSIGN() { return typed(f, c, n, TY_ERR()) }
    if a == TY_U64() {
        fix_node(f, d, r, 0)
        say(f, "u64(")
        say_node(f, r)
        say(f, ")")
        if l != 0 { fix_node(f, d, l, 0) ; say(f, "int(") ; say_node(f, l) ; say(f, ")") }
    } else {
        fix_node(f, d, r, 0)
        say(f, "int(")
        say_node(f, r)
        say(f, ")")
        if l != 0 { fix_node(f, d, l, 0) ; say(f, "u64(") ; say_node(f, l) ; say(f, ")") }
    }
    let k = f.ast.a.d[n]
    if f.ast.k.d[n] == N_BIN() && k >= OP_EQ() { return TY_ERR() }
    return typed(f, c, n, TY_ERR())
}

fn msg_operator(mut f: Front, mut c: Check, n: int, a: int, b: int) -> int {
    if a == TY_ERR() || b == TY_ERR() { return typed(f, c, n, TY_ERR()) }
    let assign = f.ast.k.d[n] == N_ASSIGN()
    let one = f.ast.k.d[n] == N_UN()
    mut op = f.ast.a.d[n]
    if assign { op = f.ast.b.d[n] }
    let l = f.ast.b.d[n]
    let r = f.ast.c.d[n]
    if msg_par_point(f, n, a, b) { return typed(f, c, n, TY_ERR()) }
    let d = err_at(f, 312, n)
    f.dg.want.d[d] = a
    f.dg.got.d[d] = b
    say_op(f, op)
    say(f, " is not defined for ")
    tell_ty(f, a)
    if !one { say(f, " and ") ; tell_ty(f, b) }
    if one { op_impls(f, d, n, op, a, 0) ; return typed(f, c, n, TY_ERR()) }
    if assign { op_impls(f, d, n, op, a, b) ; return typed(f, c, n, TY_ERR()) }
    if is_opt(f, a) || is_res(f, a) { fix_unwrap(f, c, d, l, a, nom_arg(f, a, 0)) ; return typed(f, c, n, TY_ERR()) }
    if is_opt(f, b) || is_res(f, b) { fix_unwrap(f, c, d, r, b, nom_arg(f, b, 0)) ; return typed(f, c, n, TY_ERR()) }
    if op == OP_ADD() && (is_text(f, a) || is_text(f, b)) {
        // "a" + 1
        fix_node(f, d, n, 0)
        put(f.dg.text, 102)
        say_quote(f)
        text_piece(f, l)
        text_piece(f, r)
        say_quote(f)
        return typed(f, c, n, TY_STR())
    }
    if op == OP_MUL() && is_text(f, a) && is_number(f, b) {
        fix_node(f, d, n, 0)
        say_operand(f, l)
        say(f, ".repeat(")
        say_node(f, r)
        say(f, ")")
        return typed(f, c, n, TY_STR())
    }
    if op == OP_ADD() && elem_of(f, a) != 0 && elem_of(f, b) != 0 {
        why_node(f, d, n)
        say(f, "lists are joined with `extend`: `mut all = ?a ; all.extend(?b)`")
        fix_node(f, d, n, 0)
        say(f, "[")
        say_node(f, l)
        say(f, ", ")
        say_node(f, r)
        say(f, "].flat()")
        return typed(f, c, n, a)
    }
    op_impls(f, d, n, op, a, b)
    return typed(f, c, n, TY_ERR())
}

// x * 0.5 with x: T and T: Num
fn msg_par_point(mut f: Front, n: int, a: int, b: int) -> bool {
    mut p = a
    if f.ty.kind.d[a] != K_PAR() { p = b }
    if f.ty.kind.d[p] != K_PAR() || (var_class(f, a) != VC_FLOAT() && var_class(f, b) != VC_FLOAT()) { return false }
    if !par_number(f, p, VC_ANY()) { return false }
    let own = f.pa.own.d[f.ty.a.d[p]]
    let d = err_at(f, 312, n)
    tell_ty(f, p)
    say(f, " can also be a type of whole numbers, and those have no such constant")
    why(f, d, decl_at(f, own))
    say(f, "it is declared here")
    let gens1 = dec(f.ast, f.de.node.d[own], R_GENS())
    for i in irange(0, list_len(f.ast, gens1)) {
        let g = list_at(f.ast, gens1, i)
        if f.ast.a.d[g] == f.pa.name.d[f.ty.a.d[p]] && list_len(f.ast, f.ast.b.d[g]) == 1 {
            let x = list_at(f.ast, f.ast.b.d[g], 0)
            fix(f, d, f.ast.at.d[x], f.ast.to.d[x], 0)
            say(f, "Float")
        }
    }
    return true
}

// The content of a text constant, other values in braces
fn text_piece(mut f: Front, n: int) {
    let k = f.ast.k.d[n]
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    if k == N_STR() && f.src.text.d[at] == 34 && f.src.text.d[at + 1] != 34 { say_source(f, at + 1, to - 1) ; return }
    if k == N_STR() && to - at == 2 { return }
    if k == N_BIN() { if f.ast.a.d[n] == OP_ADD() && f.ast.rf.d[n] == 0 && f.ast.ty.d[n] == TY_STR() { text_piece(f, f.ast.b.d[n]) ; text_piece(f, f.ast.c.d[n]) ; return } }
    put(f.dg.text, 123)
    say_source(f, at, to)
    put(f.dg.text, 125)
}

// Which impls of the operator's trait the left type has, and the text of one more
fn op_impls(mut f: Front, d: int, n: int, op: int, a: int, b: int) {
    let td = f.lang.d[op_trait(op)]
    if op_trait(op) == 0 || td == 0 { return }
    mut e = tab_first(f.ix.tab, KT_IMPL(td), head_of(f, a))
    mut left = 3
    while e >= 0 && left > 0 {
        let m = f.ix.tab.val.d[e]
        sig(f, m)
        why(f, d, decl_at(f, m))
        say_decl(f, m)
        e = f.ix.tab.next.d[e]
        left -= 1
    }
    if fix_operator(f, d, op, a, b) || f.ty.kind.d[a] != K_NOM() { return }
    let base = f.ix.stk.n
    for i in irange(0, tl_len(f.ty, info(f, td, I_GENS()))) { if i == 0 && b != 0 { ints_push(f.ix.stk, b) } else { ints_push(f.ix.stk, a) } }
    fix_impl(f, d, n, a, ty_make(f.ty, K_TRAIT(), td, stk_list(f, base)))
}

fn msg_compare(mut f: Front, mut c: Check, n: int, l: int, a: int, r: int, b: int) {
    // status == "done" where an enum has this variant
    let kl = f.ast.k.d[l]
    let kr = f.ast.k.d[r]
    let ai = want_inner(f, a)
    let bi = want_inner(f, b)
    if kr == N_STR() && f.ty.kind.d[ai] == K_NOM() {
        let i = variant_like(f, f.ty.a.d[ai], name_of(f.nm, f.src.lits.d, f.ast.a.d[r], f.ast.b.d[r]))
        if i >= 0 { variant_spelled(f, c, r, ai, i) ; return }
    }
    if kl == N_STR() && f.ty.kind.d[bi] == K_NOM() {
        let j = variant_like(f, f.ty.a.d[bi], name_of(f.nm, f.src.lits.d, f.ast.a.d[l], f.ast.b.d[l]))
        if j >= 0 { variant_spelled(f, c, l, bi, j) ; return }
    }
    if kr == N_STR() && ai == TY_CHAR() && one_char(f, r) { msg_char_text(f, c, r) ; return }
    if kl == N_STR() && bi == TY_CHAR() && one_char(f, l) { msg_char_text(f, c, l) ; return }
    if (kr == N_CHAR() && is_text(f, ai)) || (kl == N_CHAR() && is_text(f, bi)) {
        if kr == N_CHAR() { mismatch_sure(f, c, r, b, TY_STR(), WHY_OPERAND(), n) } else { mismatch_sure(f, c, l, a, TY_STR(), WHY_OPERAND(), n) }
        return
    }
    let d = err_at(f, 319, n)
    f.dg.want.d[d] = a
    f.dg.got.d[d] = b
    tell_ty(f, a)
    say(f, " and ")
    tell_ty(f, b)
    say(f, " cannot be compared")
    if is_res(f, a) { fix_unwrap(f, c, d, l, a, nom_arg(f, a, 0)) ; return }
    if is_res(f, b) { fix_unwrap(f, c, d, r, b, nom_arg(f, b, 0)) ; return }
    if is_text(f, a) || is_text(f, b) {
        if is_text(f, a) { fix_node(f, d, r, 0) ; say_ftext(f, r) } else { fix_node(f, d, l, 0) ; say_ftext(f, l) }
        return
    }
    if (is_plain_enum(f, a) && is_int_ty(b)) || (is_plain_enum(f, b) && is_int_ty(a)) {
        mut x = l
        if is_int_ty(a) { x = r }
        fix_node(f, d, x, 0)
        say(f, "int(")
        say_node(f, x)
        say(f, ")")
        return
    }
}

fn msg_uncomparable(mut f: Front, mut c: Check, n: int, op: int, t: int) {
    let d = err_at(f, 319, n)
    f.dg.want.d[d] = t
    tell_ty(f, t)
    if op > OP_NE() { say(f, " has no order") } else { say(f, " cannot be compared with `==`") }
    mut item = f.lang.d[LANG_EQ()]
    if op > OP_NE() { item = f.lang.d[LANG_ORD()] }
    let tt = ty_make(f.ty, K_TRAIT(), item, 0)
    let part = lacking(f, tt, t, 0)
    if part != t {
        why_node(f, d, n)
        say(f, "because of its part ")
        tell_ty(f, part)
    }
    if f.ty.kind.d[t] == K_NOM() { fix_impl(f, d, n, t, tt) }
}

fn msg_else(mut f: Front, mut c: Check, n: int, l: int, a: int) {
    let d = err(f, 326, f.ast.to.d[l], f.ast.to.d[n])
    f.dg.got.d[d] = a
    if f.ast.k.d[l] == N_INDEX() {
        let obj = f.ast.a.d[l]
        let list = f.ast.b.d[l]
        let t = ty_head(f.ty, f.ast.ty.d[obj])
        if list_len(f.ast, list) == 1 && (elem_of(f, t) != 0 || is_nom(f, t, f.lang.d[LANG_MAP()])) {
            // m[k] ?? 0
            let i = list_at(f.ast, list, 0)
            let k = f.ast.k.d[i]
            say(f, "an index stops the program when nothing is there; `get` gives an option")
            mut last = false
            if k == N_FROMEND() { if f.ast.k.d[f.ast.a.d[i]] == N_INT() { last = f.ast.a.d[f.ast.a.d[i]] == 1 } }
            if k == N_RANGE() || (k == N_FROMEND() && !last) { return }
            fix(f, d, f.ast.to.d[obj], f.ast.to.d[l], 1)
            if last { say(f, ".last()") ; return }
            say(f, ".get(")
            say_node(f, i)
            say(f, ")")
            return
        }
    }
    say(f, "`??` stands behind a value that may be missing; this one is ")
    tell_a(f, a)
    say(f, " and always there")
    let x = fix(f, d, f.ast.to.d[l], f.ast.to.d[n], 0)
    fix_title(f, x)
    say(f, "nothing is missing")
}

fn msg_not(mut f: Front, mut c: Check, n: int, t: int) -> int {
    let x = f.ast.b.d[n]
    let d = err_at(f, 312, n)
    f.dg.want.d[d] = TY_BOOL()
    f.dg.got.d[d] = t
    say(f, "`!` turns a `bool` around; this is ")
    tell_a(f, t)
    let x1 = fix_node(f, d, n, 0)
    say_operand(f, x)
    say(f, " == 0")
    fix_title(f, x1)
    say(f, "is it zero?")
    let x2 = fix(f, d, f.ast.at.d[n], f.ast.at.d[n] + 1, 0)
    say(f, "~")
    fix_title(f, x2)
    say(f, "all bits turned around")
    return typed(f, c, n, TY_ERR())
}

fn msg_inv(mut f: Front, mut c: Check, n: int) -> int {
    let d = err_at(f, 312, n)
    say(f, "`~` turns the bits of integers around; a `bool` is turned around with `!`")
    fix(f, d, f.ast.at.d[n], f.ast.at.d[n] + 1, 1)
    say(f, "!")
    return typed(f, c, n, TY_BOOL())
}

fn msg_minus(mut f: Front, mut c: Check, n: int) -> int {
    let x = f.ast.b.d[n]
    let d = err_at(f, 312, n)
    say(f, "a `u64` has no negative values")
    let x1 = fix_node(f, d, n, 0)
    say(f, "0 -% ")
    say_operand(f, x)
    fix_title(f, x1)
    say(f, "modulo 2^64")
    let x2 = fix_node(f, d, n, 0)
    say(f, "-int(")
    say_node(f, x)
    say(f, ")")
    fix_title(f, x2)
    say(f, "as an `int`")
    return typed(f, c, n, TY_U64())
}

fn msg_cast(mut f: Front, mut c: Check, n: int, ty: int, x: int, t: int) {
    let d = err_at(f, 318, n)
    f.dg.want.d[d] = ty
    f.dg.got.d[d] = t
    tell_a(f, t)
    say(f, " does not become ")
    tell_a(f, ty)
    say(f, " in this way")
    if is_text(f, t) {
        why_node(f, d, x)
        say(f, "a text is read with `parse`, which can fail")
        fix_parse(f, c, d, n, x, ty)
        return
    }
    if is_opt(f, t) || is_res(f, t) { fix_unwrap(f, c, d, x, t, ty) ; return }
    if t == TY_BOOL() || t == TY_CHAR() || is_plain_enum(f, t) {
        fix_node(f, d, x, 0)
        say(f, "int(")
        say_node(f, x)
        say(f, ")")
        return
    }
    if ty == TY_CHAR() && is_float_ty(t) { fix_node(f, d, x, 0) ; say(f, "int(") ; say_node(f, x) ; say(f, ")") ; return }
}

fn msg_cast_count(mut f: Front, mut c: Check, n: int, t: int, count: int) {
    let d = err_at(f, 314, n)
    say(f, "a conversion takes one value, ")
    say_here(f, count)
    if count == 2 && is_int_ty(t) {
        let list = f.ast.b.d[n]
        let a = f.ast.a.d[list_at(f.ast, list, 0)]
        let b = f.ast.a.d[list_at(f.ast, list, 1)]
        if f.ast.k.d[b] == N_INT() && passes(f, c, nom2(f, LANG_RESULT(), t, ty_make(f.ty, K_NOM(), f.lang.d[LANG_ERROR()], 0))) == 1 {
            // int("ff", 16)
            fix_node(f, d, n, 0)
            say_ty(f, t)
            say(f, ".parse(")
            say_node(f, a)
            say(f, ", radix: ")
            say_node(f, b)
            say(f, ")?")
        }
    }
}

fn msg_shift(mut f: Front, n: int, t: int) {
    let d = err_at(f, 345, n)
    say(f, "a shift by ")
    tell_node(f, f.ast.c.d[n])
    say(f, " always fails: ")
    tell_a(f, t)
    say(f, " has ")
    say_int(f, int_bits(t))
    say(f, " bits")
    if int_bits(t) < 64 && f.ast.a.d[f.ast.c.d[n]] < 64 {
        let l = f.ast.b.d[n]
        fix_node(f, d, l, 0)
        if is_signed_ty(t) { say(f, "int(") } else { say(f, "u64(") }
        say_node(f, l)
        say(f, ")")
        return
    }
    fix_node(f, d, n, 0)
    if f.ast.a.d[n] == OP_SHL() || !is_signed_ty(t) {
        say(f, "0")
    } else {
        say_operand(f, f.ast.b.d[n])
        say(f, " >> ")
        say_int(f, int_bits(t) - 1)
    }
}

// ---- values nobody uses -----------------------------------------------------------------------------------------------------
fn msg_unused_result(mut f: Front, mut c: Check, n: int, t: int) {
    let d = err_at(f, 327, n)
    f.dg.got.d[d] = t
    say(f, "this can fail, and nobody looks at the error")
    fix_pass(f, c, d, n, t)
    let y = fix_node(f, d, n, 0)
    say_operand(f, n)
    say(f, ".ignore()")
    fix_title(f, y)
    say(f, "the error does not matter")
}

fn msg_unused_value(mut f: Front, mut c: Check, n: int) {
    let d = err_at(f, 327, n)
    say(f, "this computes a value that nobody uses")
    if f.ast.k.d[n] == N_BIN() && f.ast.a.d[n] == OP_EQ() {
        let l = f.ast.b.d[n]
        let r = f.ast.c.d[n]
        if place_like(f, l) {
            let x = fix(f, d, f.ast.to.d[l], f.ast.at.d[r], 0)
            say(f, " = ")
            fix_title(f, x)
            say(f, "an assignment")
        }
    }
    let y = fix_before(f, d, n, 0)
    say(f, "assert ")
    if f.ast.ty.d[n] != TY_BOOL() { f.dg.text.n -= 7 ; say(f, "let value = ") }
    fix_title(f, y)
    say(f, "use it")
}

// Result of a call that changes nothing: s.trim() on a line of its own. A chain with an effect in its closure: .for_each
// Is the variable that the place x belongs to declared with `mut`?
fn root_mutable(f: Front, x: int) -> bool {
    let v = root_local(f, x)
    if v == 0 { return false }
    return f.lo.mu.d[v] == 1
}

fn msg_pure_call(mut f: Front, n: int, g: int, t: int) {
    let d = err_at(f, 327, n)
    f.dg.got.d[d] = t
    tell_name(f, f.de.name.d[g])
    say(f, " changes nothing, and nobody uses its result")
    why(f, d, decl_at(f, g))
    say_decl(f, g)
    let a = f.ast.a.d[n]
    if f.ast.k.d[a] == N_FIELD() {
        let obj = f.ast.a.d[a]
        if place_like(f, obj) && obj != 0 && root_mutable(f, obj) && ty_head(f.ty, f.ast.ty.d[obj]) == ty_head(f.ty, t) {
            let x = fix_before(f, d, n, 0)
            say_node(f, obj)
            say(f, " = ")
            fix_title(f, x)
            say(f, "store the result")
            return
        }
    }
    fix_before(f, d, n, 0)
    say(f, "let value = ")
}

// ---- calls --------------------------------------------------------------------------------------------------------------------
// `mask` says which parts are given: c.out from `from` on
// xs.array_chunks(3): the number belongs between angle brackets, array_chunks<3>(). False: this is not such a call
fn fix_numbers(mut f: Front, d: int, n: int, g: int, extra: int) -> bool {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let pars = info(f, g, I_GENS())
    let name = f.ast.a.d[n]
    if count != extra || tl_len(f.ty, pars) != extra || f.ast.k.d[name] == N_INST() { return false }
    for i in irange(0, extra) {
        if f.ty.b.d[tl_at(f.ty, pars, i)] != PK_NUM() || f.ast.k.d[f.ast.a.d[list_at(f.ast, list, i)]] != N_INT() { return false }
    }
    fix(f, d, f.ast.to.d[name], f.ast.to.d[n], 1)
    say(f, "<")
    say_source(f, f.ast.at.d[list_at(f.ast, list, 0)], f.ast.to.d[list_at(f.ast, list, count - 1)])
    say(f, ">()")
    return true
}

fn msg_count(mut f: Front, mut c: Check, n: int, g: int, skip: int, from: int, missing: int, extra: int) {
    let list = f.ast.b.d[n]
    let d = err_at(f, 314, n)
    tell_name(f, f.de.name.d[g])
    say(f, " takes ")
    say_count(f, info(f, g, I_NPAR()) - skip, "argument")
    if missing > 0 {
        say(f, "; missing: ")
        mut first = true
        for i in irange(skip, info(f, g, I_NPAR())) {
            let p = param_node(f, g, i)
            if c.out.d[from + i] == 0 && f.ast.c.d[p] == 0 {
                if !first { say(f, ", ") }
                first = false
                tell_name(f, f.ast.a.d[p])
            }
        }
    } else { say(f, ", ") ; say_here(f, list_len(f.ast, list)) }
    why(f, d, decl_at(f, g))
    say_decl(f, g)
    let count = list_len(f.ast, list)
    if missing > 0 && extra == 0 {
        // The missing ones behind the last argument, by name when one before them is given by name
        let at = f.ast.to.d[n] - 1
        fix(f, d, at, at, 0)
        mut comma = count > 0
        for j in irange(skip, info(f, g, I_NPAR())) {
            let q = param_node(f, g, j)
            if c.out.d[from + j] == 0 && f.ast.c.d[q] == 0 {
                if comma { say(f, ", ") }
                comma = true
                say_name(f, f.ast.a.d[q])
                say(f, ": ")
                if param_mut(f, g, j) { say(f, "mut ") }
                say(f, "?")
                say_name(f, f.ast.a.d[q])
            }
        }
        return
    }
    if extra > 0 && missing == 0 && fix_numbers(f, d, n, g, extra) { return }
    if extra > 0 && missing == 0 && extra < count {
        let a = list_at(f.ast, list, count - extra)
        fix(f, d, f.ast.to.d[list_at(f.ast, list, count - extra - 1)], f.ast.to.d[list_at(f.ast, list, count - 1)], 0)
        return
    }
    fix(f, d, f.ast.at.d[n], f.ast.to.d[n], 0)
    say_node(f, f.ast.a.d[n])
    say(f, "(")
    say_params(f, g, skip)
    say(f, ")")
}

// Parts of a structure or variant that are missing or too many: both = missing + 65536 * extra
fn msg_parts(mut f: Front, mut c: Check, n: int, decl: int, first: int, nf: int, from: int, both: int) {
    let missing = both & 65535
    let extra = both >> 16
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let d = err_at(f, 314, n)
    if f.de.kind.d[decl] == D_ENUM() && rk(f.ast.rf.d[n]) == RK_VARIANT() { tell_name(f, f.de.pool.d[variant_rec(f, decl, rnum(f.ast.rf.d[n])) + VI_NAME()]) } else { tell_name(f, f.de.name.d[decl]) }
    say(f, " has ")
    say_count(f, nf, "part")
    if missing > 0 { say(f, "; missing: ") ; say_missing(f, c, first, nf, from, false) } else { say(f, ", ") ; say_here(f, count) }
    why(f, d, decl_at(f, decl))
    say_decl(f, decl)
    if missing > 0 && extra == 0 {
        let at = f.ast.to.d[n] - 1
        fix(f, d, at, at, 0)
        if count > 0 { say(f, ", ") }
        say_missing(f, c, first, nf, from, true)
        return
    }
    if extra > 0 && missing == 0 && extra < count { fix(f, d, f.ast.to.d[list_at(f.ast, list, count - extra - 1)], f.ast.to.d[list_at(f.ast, list, count - 1)], 0) ; return }
    fix_node(f, d, n, 0)
    say_node(f, f.ast.a.d[n])
    say(f, "(")
    for i in irange(0, nf) {
        if i > 0 { say(f, ", ") }
        say(f, "?")
        if f.de.pool.d[first + i * FI_SIZE() + FI_NAME()] != 0 { say_name(f, f.de.pool.d[first + i * FI_SIZE() + FI_NAME()]) }
    }
    say(f, ")")
}

// Names of the parts that are not given; holes: x: ?x
fn say_missing(mut f: Front, mut c: Check, first: int, nf: int, from: int, holes: bool) {
    mut comma = false
    for i in irange(0, nf) {
        let r = first + i * FI_SIZE()
        if c.out.d[from + i] == 0 && f.de.pool.d[r + FI_DEFAULT()] == 0 {
            if comma { say(f, ", ") }
            comma = true
            let name = f.de.pool.d[r + FI_NAME()]
            if name == 0 { if holes { say(f, "?value") } else { say(f, "number ") ; say_int(f, i + 1) } } else {
                say_name(f, name)
                if holes { say(f, ": ?") ; say_name(f, name) }
            }
        }
    }
}

// Box(w: 1, height: 2): the parts that are still free and can hold the value are what may be meant. True: one of them was offered
fn part_free(mut f: Front, mut c: Check, a: int, t: int, decl: int, first: int, nf: int, from: int) -> bool {
    let name = f.ast.b.d[a]
    let u = ty_head(f.ty, seen_type(f, f.ast.a.d[a]))
    let base = f.ix.stk.n
    for i in irange(0, nf) {
        let r = first + i * FI_SIZE()
        if c.out.d[from + i] == 0 && field_near(f, c, decl, r) {
            let w = ty_head(f.ty, field_type(f, t, decl, r))
            let mark = trail_open(f)
            let suits = u == TY_ERR() || (is_number(f, u) && is_number(f, w)) || (is_text(f, u) && is_text(f, w)) || unify(f, u, w)
            trail_close(f, mark, false)
            if suits { ints_push(f.ix.stk, f.de.pool.d[r + FI_NAME()]) }
        }
    }
    let end = f.ix.stk.n
    if end == base { msg_no_part(f, c, a, name, t, decl, first, nf) ; return false }
    let at = f.ast.at.d[a]
    let d = err(f, 206, at, at + f.nm.size.d[name])
    tell_ty(f, t)
    say(f, " has no part ")
    tell_name(f, name)
    why(f, d, decl_at(f, decl))
    say_decl(f, decl)
    for j in irange(base, min2(end, base + 4)) {
        fix(f, d, at, at + f.nm.size.d[name], 0)
        say_name(f, f.ix.stk.d[j])
    }
    f.ix.stk.n = base
    return true
}

fn msg_no_part(mut f: Front, mut c: Check, a: int, name: int, t: int, decl: int, first: int, nf: int) -> int {
    let at = f.ast.at.d[a]
    let to = at + f.nm.size.d[name]
    let k = part_renamed(f, first, nf, name, at)
    if k >= 0 { return k }
    for i in irange(0, nf) { near_try(f, name, f.de.pool.d[first + i * FI_SIZE() + FI_NAME()], 0, 0) }
    let near = f.ix.near.n
    let d = err(f, 206, at, to)
    tell_ty(f, t)
    say(f, " has no part ")
    tell_name(f, name)
    why(f, d, decl_at(f, decl))
    say_decl(f, decl)
    if near > 0 { near_say(f, d, at, to) } else { fix_drop_arg(f, d, a) }
    return 0 - 1
}

// Argument a goes, with the comma that belongs to it
fn fix_drop_arg(mut f: Front, d: int, a: int) {
    mut at = f.ast.at.d[a]
    mut to = f.ast.to.d[a]
    let end = f.src.text.n
    mut p = at
    while p > 0 && f.src.text.d[p - 1] <= 32 { p -= 1 }
    if p > 0 && f.src.text.d[p - 1] == 44 { at = p - 1 } else {
        while to < end && f.src.text.d[to] <= 32 { to += 1 }
        if to < end && f.src.text.d[to] == 44 { to += 1 ; while to < end && f.src.text.d[to] == 32 { to += 1 } } else { to = f.ast.to.d[a] }
    }
    let x = fix(f, d, at, to, 0)
    fix_title(f, x)
    say(f, "without it")
}

fn msg_no_param(mut f: Front, mut c: Check, a: int, name: int, g: int, skip: int) -> int {
    let at = f.ast.at.d[a]
    let to = at + f.nm.size.d[name]
    for i in irange(skip, info(f, g, I_NPAR())) {
        if node_alias(f, param_node(f, g, i), name) { told_renamed(f, f.ast.a.d[param_node(f, g, i)], param_node(f, g, i), name, at) ; return i }
    }
    for i in irange(skip, info(f, g, I_NPAR())) { near_try(f, name, f.ast.a.d[param_node(f, g, i)], 0, 0) }
    let d = err(f, 206, at, to)
    tell_name(f, f.de.name.d[g])
    say(f, " has no parameter ")
    tell_name(f, name)
    why(f, d, decl_at(f, g))
    say_decl(f, g)
    if f.ix.near.n == 0 {
        // Perhaps only the name is wrong: by position
        fix(f, d, at, f.ast.at.d[f.ast.a.d[a]], 0)
        return 0 - 1
    }
    near_say(f, d, at, to)
    return 0 - 1
}

fn msg_part_twice(mut f: Front, mut c: Check, a: int, name: int) {
    let d = err_at(f, 316, a)
    if name == 0 { say(f, "this part") } else { tell_name(f, name) }
    say(f, " is given twice")
    let x = f.ast.a.d[a]
    fix_drop_arg(f, d, a)
}

fn msg_hidden(mut f: Front, mut c: Check, a: int, decl: int, r: int) {
    let d = err_at(f, 208, a)
    let name = f.de.pool.d[r + FI_NAME()]
    say_tick(f)
    say_name(f, f.de.name.d[decl])
    say(f, ".")
    if name != 0 { say_name(f, name) } else { say(f, "0") }
    say(f, "` belongs to the inside of another package")
    why_node(f, d, f.de.pool.d[r + FI_NODE()])
    say(f, "it is declared here without `pub`")
    // Functions of the type that make one
    let list = info(f, decl, I_MEMBERS())
    mut left = 3
    for i in irange(0, pool_len(f, list)) {
        let g = pool_at(f, list, i)
        if left > 0 && f.de.kind.d[g] == D_FN() { if is_pub(f, g) && !has_self(f, g) { why(f, d, decl_at(f, g)) ; say_decl(f, g) ; left -= 1 } }
    }
    if f.ast.k.d[a] == N_ARG() { fix_drop_arg(f, d, a) }
    else { fix_node(f, d, a, 0) }
}

fn msg_mut_extra(mut f: Front, mut c: Check, x: int) {
    let d = err_at(f, 406, x)
    say(f, "nothing changes this value here: no `mut`")
    fix(f, d, f.ast.at.d[x], f.ast.at.d[f.ast.a.d[x]], 1)
}

// The parameter changes the variable of the caller, though its type is a plain value: function g may want a number of its own
fn msg_mut_choice(mut f: Front, c: Check, x: int, par: int, g: int) {
    let d = err_at(f, 405, x)
    say(f, "this parameter changes the variable of the caller, so the call has to say so, or the function works on a copy")
    why_type(f, d, x, 0, WHY_PARAM(), par)
    mut y = 0
    // The name of a number has been replaced by the number already
    mut root = root_local(f, x)
    if root == 0 && rk(f.ast.rf.d[x]) == RK_LOCAL() { root = rnum(f.ast.rf.d[x]) }
    mut s = 0
    if root != 0 { if f.lo.mu.d[root] == 0 && made_alone(f, c, root) { s = made_by(c, root) } }
    if s != 0 { if !has_let(f, f.ast.at.d[s]) { s = 0 } }
    if s != 0 {
        // Its declaration changes in the same repair
        y = fix(f, d, f.ast.at.d[s], f.ast.at.d[s] + 3, 0)
        say(f, "mut")
        fix_also(f, f.ast.at.d[x], f.ast.at.d[x])
    } else { y = fix_before(f, d, x, 0) }
    say(f, "mut ")
    fix_title(f, y)
    tell_node(f, x)
    say(f, " shall change")
    if pkg_of(f, g) == 1 || f.ast.k.d[par] != D_PARAM() { return }
    let body = dec(f.ast, f.de.node.d[g], R_BODY())
    let at = f.ast.at.d[par]
    if body == 0 || f.src.text.d[at] != 109 || f.src.text.d[at + 1] != 117 || f.src.text.d[at + 2] != 116 { return }
    let z = fix(f, d, at, at + 4, 0)
    fix_title(f, z)
    say_name(f, f.de.name.d[g])
    say(f, " counts in a copy")
    let b = f.ast.at.d[body] + 1
    fix_also(f, b, b)
    let line = f.src.text.d[b] == 10
    if line { put(f.dg.text, 10) ; say(f, "    mut ") } else { say(f, " mut ") }
    say_name(f, f.ast.a.d[par])
    say(f, " = ")
    say_name(f, f.ast.a.d[par])
    if !line { say(f, " ;") }
}

fn msg_mut_missing(mut f: Front, mut c: Check, x: int, par: int) {
    let d = err_at(f, 405, x)
    say(f, "the call may change ")
    tell_node(f, x)
    say(f, "; that is written at the call")
    why_type(f, d, x, 0, WHY_PARAM(), par)
    fix_before(f, d, x, 1)
    say(f, "mut ")
}

fn msg_mut_value(mut f: Front, mut c: Check, x: int, par: int) {
    let d = err_at(f, 407, x)
    say(f, "this parameter changes a variable of the caller, a value without a name cannot be changed")
    why_type(f, d, x, 0, WHY_PARAM(), par)
    why_node(f, d, x)
    say(f, "write `mut v = ")
    tell_node(f, x)
    say(f, "` in front of the call and give `mut v`")
}

fn msg_spread(mut f: Front, mut c: Check, a: int) {
    let d = err_at(f, 316, a)
    say(f, "`..` takes over the parts of another value and stands only where a structure is made")
    fix(f, d, f.ast.at.d[a], f.ast.at.d[f.ast.a.d[a]], 0)
}

fn msg_value_count(mut f: Front, mut c: Check, n: int, t: int, count: int) {
    let d = err_at(f, 314, n)
    f.dg.got.d[d] = t
    say(f, "this function takes ")
    say_count(f, tl_len(f.ty, f.ty.a.d[t]), "argument")
    say(f, ", ")
    say_here(f, count)
    why_node(f, d, f.ast.a.d[n])
    say(f, "its type is ")
    tell_ty(f, t)
    fix_node(f, d, n, 0)
    say_node(f, f.ast.a.d[n])
    say(f, "(")
    for i in irange(0, tl_len(f.ty, f.ty.a.d[t])) {
        if i > 0 { say(f, ", ") }
        let list = f.ast.b.d[n]
        if i < count { say_node(f, list_at(f.ast, list, i)) } else { say(f, "?value") }
    }
    say(f, ")")
}

fn msg_value_name(mut f: Front, mut c: Check, a: int) {
    let d = err_at(f, 316, a)
    say(f, "the parameters of a function value have no names")
    fix(f, d, f.ast.at.d[a], f.ast.at.d[f.ast.a.d[a]], 1)
}

fn msg_not_callable(mut f: Front, mut c: Check, n: int, g: int, t: int) -> int {
    args_any(f, c, n)
    let list = f.ast.b.d[n]
    let d = err_at(f, 317, n)
    f.dg.got.d[d] = t
    tell_node(f, g)
    say(f, " is ")
    tell_a(f, t)
    say(f, " and cannot be called")
    if rk(f.ast.rf.d[g]) == RK_LOCAL() { why_node(f, d, f.lo.node.d[rnum(f.ast.rf.d[g])]) ; say(f, "it is declared here") }
    if list_len(f.ast, list) == 1 && (elem_of(f, t) != 0 || is_nom(f, t, f.lang.d[LANG_MAP()])) {
        fix(f, d, f.ast.to.d[g], f.ast.to.d[n], 0)
        say(f, "[")
        say_node(f, list_at(f.ast, list, 0))
        say(f, "]")
        return typed(f, c, n, TY_ERR())
    }
    fix(f, d, f.ast.to.d[g], f.ast.to.d[n], b2i(list_len(f.ast, list) == 0))
    return typed(f, c, n, TY_ERR())
}

fn msg_not_made(mut f: Front, mut c: Check, n: int, g: int, t: int) {
    let d = err_at(f, 317, n)
    let k = f.ty.kind.d[t]
    if k == K_TRAIT() {
        tell_ty(f, t)
        say(f, " is a trait; values are made of types that have it")
        let td = f.ty.a.d[t]
        for i in irange(0, f.ix.impls.n) {
            let m = f.ix.impls.d[i]
            if info(f, m, I_TRAIT()) != 0 { if f.ty.a.d[info(f, m, I_TRAIT())] == td { why(f, d, decl_at(f, m)) ; say_decl(f, m) } }
        }
    } else {
        tell_ty(f, t)
        if k == K_PAR() { say(f, " is a type parameter: the function does not know how its values are made") } else { say(f, " is not made by a call") }
    }
    if k == K_PAR() {
        fix_node(f, d, n, 0)
        say_ty(f, t)
        say(f, ".default()")
        return
    }
}

fn msg_hides(mut f: Front, mut c: Check, n: int, g: int, v: int, r: int) {
    let d = err_at(f, 317, g)
    say(f, "the variable ")
    tell_name(f, f.lo.name.d[v])
    say(f, " hides the function of the same name")
    why_node(f, d, f.lo.node.d[v])
    say(f, "the variable, ")
    tell_a(f, f.lo.ty.d[v])
    if rk(r) == RK_DECL() {
        why(f, d, decl_at(f, rnum(r)))
        say_decl(f, rnum(r))
        let node = f.ix.mnode.d[f.de.mod.d[rnum(r)]]
        if node > 1 { fix_node(f, d, g, 0) ; say_path(f, rnum(r)) ; return }
    }
    why_node(f, d, g)
    say(f, "one of the two needs another name")
}

fn msg_lanes(mut f: Front, mut c: Check, n: int, t: int, count: int) {
    let d = err_at(f, 314, n)
    tell_ty(f, t)
    say(f, " takes one value for all lanes or one for each; ")
    say_here(f, count)
}

fn msg_variant_bare(mut f: Front, mut c: Check, n: int, decl: int, i: int) {
    let d = err(f, 314, f.ast.to.d[f.ast.a.d[n]], f.ast.to.d[n])
    tell_name(f, f.de.pool.d[variant_rec(f, decl, i) + VI_NAME()])
    say(f, " has no parts")
    why_node(f, d, f.de.pool.d[variant_rec(f, decl, i) + VI_NODE()])
    say(f, "it is declared here")
    fix(f, d, f.ast.to.d[f.ast.a.d[n]], f.ast.to.d[n], b2i(list_len(f.ast, f.ast.b.d[n]) == 0))
}

fn msg_bound(mut f: Front, mut c: Check, n: int, h: int, t: int) {
    // Told once for each position
    if tab_first(f.ix.tab, KT_TOLD(), f.ast.at.d[n]) >= 0 { return }
    tab_add(f.ix.tab, KT_TOLD(), f.ast.at.d[n], 1)
    let d = err_at(f, 311, n)
    f.dg.got.d[d] = h
    tell_ty(f, h)
    if say_secret(f, d, h, t, f.ast.at.d[n]) { return }
    say(f, " has no ")
    tell_ty(f, t)
    let g = rnum(f.ast.rf.d[n])
    if (rk(f.ast.rf.d[n]) == RK_DECL() || rk(f.ast.rf.d[n]) == RK_METHOD()) && g > 0 {
        say(f, ", which ")
        tell_name(f, f.de.name.d[g])
        say(f, " needs")
        why(f, d, decl_at(f, g))
        say_decl(f, g)
    }
    fix_impl(f, d, n, h, t)
}
