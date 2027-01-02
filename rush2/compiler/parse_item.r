// Declarations

fn rec_set(mut f: Front, r: int, field: int, value: int) { f.ast.pool.d[r + field] = value }

// Does a declaration begin with the token in hand?
fn p_item_here(f: Front, p: Parser) -> bool {
    let k = p.k
    if k == TK_NAME() {
        let id = p_val(f, p)
        let next = p_peek(f, p, 1)
        if id > NM_LAST() { return foreign_item_here(f, p, id, next) }
        if id == NM_USE() && next == KW_SELF() { return p_peek(f, p, 2) == PU_COLON2() }
        if f.src.tnl.d[p.pos + 1] == 1 { return false }
        if id == NM_TEST() || id == NM_BENCH() { return next == TK_STR() }
        if id == NM_TYPE() || id == NM_USE() { return next == TK_NAME() }
        if id == NM_PROVE() || id == NM_LEMMA() || id == NM_EXTERN() || id == NM_TRUSTED() || id == NM_TOTAL() { return next == KW_FN() }
        return false
    }
    if k == KW_FN() { return p_peek(f, p, 1) != PU_LPAR() }
    if k == KW_STRUCT() || k == KW_ENUM() || k == KW_TRAIT() || k == KW_IMPL() || k == KW_PUB() || k == KW_CONST() || k == KW_STATIC() { return true }
    return k == TK_DOC() || k == PU_AT() || k == PU_HASH()
}

// Documentation that belongs to no declaration is kept for the formatter
fn p_loose(f: Front, mut p: Parser) {
    ints_push(p.loose, p_at(f, p))
    ints_push(p.loose, f.src.te.d[p.pos])
    p_next(f, p)
}

// Documentation in front of something: its token or -1. Of several pieces the last one counts
fn p_docs(f: Front, mut p: Parser) -> int {
    mut doc = 0 - 1
    while p.k == TK_DOC() {
        p_doc_loose(f, p, doc)
        doc = p.pos
        p_next(f, p)
    }
    return doc
}

fn p_doc_loose(f: Front, mut p: Parser, doc: int) {
    if doc < 0 { return }
    ints_push(p.loose, f.src.ts.d[doc])
    ints_push(p.loose, f.src.te.d[doc])
}

// The record of documentation and attributes of a parameter, field or variant
fn p_doc_record(mut f: Front, doc: int, attrs: int) -> int {
    if doc < 0 && attrs == 0 { return 0 }
    let r = rec_new(f.ast, M_SIZE())
    if doc >= 0 {
        f.ast.pool.d[r + M_DOC()] = f.src.ts.d[doc]
        f.ast.pool.d[r + M_DOC() + 1] = f.src.te.d[doc]
    }
    f.ast.pool.d[r + M_ATTRS()] = attrs
    return r
}

fn p_doc_set(mut f: Front, r: int, doc: int) {
    if doc < 0 { return }
    rec_set(f, r, R_DOC(), f.src.ts.d[doc])
    rec_set(f, r, R_DOC() + 1, f.src.te.d[doc])
}

// @name(args), any number, onto p.work. Documentation may also stand behind them: returns its token, or the one in hand
fn p_attrs(mut f: Front, mut p: Parser, before: int) -> int {
    mut doc = before
    while p.k == PU_AT() || p.k == PU_HASH() || p.k == TK_DOC() {
        if p.k == PU_HASH() { foreign_attr(f, p) ; continue }
        if p.k == TK_DOC() {
            p_doc_loose(f, p, doc)
            doc = p.pos
            p_next(f, p)
            continue
        }
        let at = p_at(f, p)
        p_next(f, p)
        let name = p_name(f, p, "an attribute")
        mut args = 0
        if p.k == PU_LPAR() && p_glued(f, p) { args = p_args(f, p) }
        p_push(p, node3(f.ast, D_ATTR(), at, p_to(f, p), name, args, 0))
    }
    return doc
}

// What the attributes from `from` on say about the flags of the declaration: @layout(c)
fn p_attr_flags(f: Front, p: Parser, from: int) -> int {
    mut flags = 0
    mut i = from
    while i < p.work.n {
        let a = p.work.d[i]
        i += 1
        if f.ast.a.d[a] != NM_LAYOUT() || list_len(f.ast, f.ast.b.d[a]) != 1 { continue }
        let x = f.ast.a.d[list_at(f.ast, f.ast.b.d[a], 0)]
        if f.ast.k.d[x] != N_NAME() { continue }
        if name_is(f.nm, f.ast.a.d[x], "c") { flags = bor(flags, RF_LAYOUT_C()) }
    }
    return flags
}

// One declaration with everything in front of it; 0 when only documentation or attributes were found
fn p_item(mut f: Front, mut p: Parser) -> int {
    mut doc = p_docs(f, p)
    if !p_item_here(f, p) { p_doc_loose(f, p, doc) ; return 0 }
    let from = p.work.n
    let at = p_at(f, p)
    p.stat = p.pos
    p.fo.test = 0 - 1
    doc = p_attrs(f, p, doc)
    // an attribute or a line that was dropped, and a statement behind it
    if p.pos > p.stat && p.work.n == from && !p_item_here(f, p) { p_doc_loose(f, p, doc) ; return 0 }
    mut flags = p_attr_flags(f, p, from)
    let attrs = p_list(f, p, from)
    flags = bor(flags, p_modifiers(f, p))
    let d = p_item_kind(f, p, at, flags)
    if d <= 0 { p_doc_loose(f, p, doc) ; return 0 }
    if f.ast.k.d[d] < D_FN() || f.ast.k.d[d] > D_USE() { return d }
    rec_set(f, f.ast.a.d[d], R_ATTRS(), attrs)
    p_doc_set(f, f.ast.a.d[d], doc)
    return d
}

// pub, prove, lemma, extern, total in any order
fn p_modifiers(mut f: Front, mut p: Parser) -> int {
    mut flags = 0
    while true {
        mut bit = 0
        if p.k == KW_PUB() { bit = RF_PUB() }
        if p.k == TK_NAME() {
            let id = p_val(f, p)
            let next = p_peek(f, p, 1)
            if next == KW_FN() || next == KW_PUB() || next == TK_NAME() {
                if id == NM_PROVE() { bit = RF_PROVE() }
                if id == NM_LEMMA() { bit = RF_LEMMA() }
                if id == NM_EXTERN() || id == NM_TRUSTED() { bit = RF_EXTERN() }
                if id == NM_TOTAL() { bit = RF_TOTAL() }
            }
            if bit == 0 { if foreign_modifier(f, p, id, next) { continue } }
        }
        if bit == 0 { break }
        flags = bor(flags, bit)
        p_next(f, p)
        if bit == RF_PUB() { foreign_pub(f, p) }
    }
    return flags
}

fn p_item_kind(mut f: Front, mut p: Parser, at: int, flags: int) -> int {
    let k = p.k
    if k == KW_FN() { return p_fn(f, p, at, flags, 0) }
    if k == KW_STRUCT() { return p_struct(f, p, at, flags) }
    if k == KW_ENUM() { return p_enum(f, p, at, flags) }
    if k == KW_TRAIT() { return p_trait(f, p, at, flags) }
    if k == KW_IMPL() { return p_impl(f, p, at, flags) }
    if k == KW_CONST() { return p_const(f, p, at, flags, D_CONST()) }
    if k == KW_STATIC() { return p_const(f, p, at, flags, D_STATIC()) }
    if k == TK_NAME() {
        let id = p_val(f, p)
        if id == NM_TYPE() { return p_alias(f, p, at, flags) }
        if id == NM_USE() { return p_use(f, p, at, flags) }
        if (id == NM_TEST() || id == NM_BENCH()) && p_peek(f, p, 1) == TK_STR() { return p_test(f, p, at, flags, id) }
        if id > NM_LAST() { return foreign_item(f, p, at, flags, id) }
    }
    let d = p_err(f, p, 123, p_at(f, p), f.src.te.d[p.pos])
    if d >= 0 {
        say(f, "a declaration is expected here, found ")
        say_found(f, p)
        why(f, d, at)
        say(f, "it is announced here")
        fix(f, d, p_at(f, p), p_at(f, p), 0)
        say(f, "fn ")
    }
    p_skip_line(f, p)
    return 0
}

// Behind a declaration
fn p_item_end(mut f: Front, mut p: Parser) {
    if p.pos >= p.stop || p.k == PU_SEMI() || p.k == PU_COMMA() { return }
    if f.src.tnl.d[p.pos] == 1 { return }
    p_behind(f, p)
}

// From the nodes at from .. n of p.work those of one kind as a list; kind 0 = all but `other` and clauses
fn p_pick(mut f: Front, mut p: Parser, from: int, n: int, kind: int, other: int) -> int {
    let top = p.work.n
    for i in irange(from, n) {
        let k = f.ast.k.d[p.work.d[i]]
        if k == kind || (kind == 0 && k != other && k != D_CLAUSE()) { p_push(p, p.work.d[i]) }
    }
    return p_list(f, p, top)
}

// ---- functions ---------------------------------------------------------------------------------------
// bare = 1: a body may be missing, as in a trait
fn p_fn(mut f: Front, mut p: Parser, at: int, flags: int, bare: int) -> int {
    p_next(f, p)
    let r = rec_new(f.ast, R_SIZE())
    rec_set(f, r, R_FLAGS(), flags)
    rec_set(f, r, R_NAME_AT(), p_at(f, p))
    mut name = p_val(f, p)
    // behind `fn` a word of the language is a name
    if p_is_word(p.k) && (p_peek(f, p, 1) == PU_LPAR() || p_peek(f, p, 1) == PU_LT()) { p_next(f, p) } else { name = p_name(f, p, "a function") }
    name = foreign_show(f, p, name)
    let alias = p.fo.alias.n
    let gens = p_generics(f, p)
    rec_set(f, r, R_GENS(), gens)
    p_signature(f, p, r)
    p.fo.heads = 1
    p_clauses(f, p, r)
    p.fo.heads = 0
    foreign_fn_bounds(f, p, r)
    if p.fo.test >= 0 { foreign_test(f, p, r) }
    rec_set(f, r, R_HEAD_TO(), p_to(f, p))
    p_fn_body(f, p, r, bare)
    foreign_fn_end(f, p, r, alias)
    return node3(f.ast, D_FN(), at, p_to(f, p), r, name, 0)
}

// (parameters) -> type ! error
fn p_signature(mut f: Front, mut p: Parser, r: int) {
    if p.k == PU_LPAR() {
        let list = p_params(f, p)
        rec_set(f, r, R_PARAMS(), list)
        if list_len(f.ast, list) > 0 {
            if f.ast.a.d[list_at(f.ast, list, 0)] == NM_SELF() { rec_set(f, r, R_FLAGS(), bor(f.ast.pool.d[r], RF_SELF())) }
        }
    } else { p_missing(f, p, PU_LPAR(), "behind the name of the function") }
    let at = p_at(f, p)
    if p.k == PU_ARROW() {
        p_next(f, p)
        rec_set(f, r, R_RESULT(), foreign_nothing(f, p, p_type(f, p), at))
        return
    }
    if p.k == PU_BANG() { rec_set(f, r, R_RESULT(), p_only_error(f, p, at)) ; return }
    rec_set(f, r, R_RESULT(), foreign_result(f, p))
}

fn p_fn_body(mut f: Front, mut p: Parser, r: int, bare: int) {
    if p.k == PU_LBRC() || p.fo.brace >= 0 {
        let labels = p.labels.n
        rec_set(f, r, R_BODY(), p_block_behind(f, p))
        p.labels.n = labels
        return
    }
    if (f.ast.pool.d[r] & RF_EXTERN()) != 0 { return }
    if bare == 1 && (f.src.tnl.d[p.pos] == 1 || p.pos >= p.stop || p.k == PU_SEMI() || p.k == PU_COMMA()) { return }
    rec_set(f, r, R_BODY(), foreign_fn_body(f, p))
}

fn p_params(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        p_param_whole(f, p)
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return p_list(f, p, from)
}

// A parameter with documentation and attributes in front of it, onto p.work
fn p_param_whole(mut f: Front, mut p: Parser) {
    let own = p.work.n
    let doc = p_attrs(f, p, 0 - 1)
    let attrs = p_list(f, p, own)
    if p.pos >= p.stop { p_doc_loose(f, p, doc) ; return }
    let changes = b2i(p.k == KW_MUT())
    let first = p.pos + changes
    if p_peek(f, p, changes + 1) == PU_COMMA() {
        let last = p_group_end(f, p, first)
        if last > first {
            let at = if attrs == 0 { p_at(f, p) } else { f.ast.at.d[list_at(f.ast, attrs, 0)] }
            p_group(f, p, first, last, at, D_PARAM(), changes, p_doc_record(f, doc, attrs))
            return
        }
    }
    let x = p_param(f, p)
    if x == 0 { return }
    f.ast.xt.d[x] = p_doc_record(f, doc, attrs)
    if attrs != 0 { f.ast.at.d[x] = f.ast.at.d[list_at(f.ast, attrs, 0)] }
    p_push(p, x)
}

fn p_param(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let y = foreign_param(f, p)
    if y >= 0 { return y }
    mut changes = b2i(p_take(f, p, KW_MUT()))
    if p.k == KW_SELF() {
        p_next(f, p)
        foreign_self_type(f, p)
        return node4(f.ast, D_PARAM(), at, p_to(f, p), NM_SELF(), 0, 0, changes)
    }
    let before = p.pos
    let name = p_name(f, p, "a parameter")
    if p.pos == before { p_skip_item(f, p) }
    mut ty = 0
    if p_take(f, p, PU_COLON()) {
        if p.k == PU_AND() { ty = foreign_mut_param(f, p, at, changes) ; if ty != 0 { changes = 1 } }
        if ty == 0 { ty = p_type(f, p) }
    } else { ty = foreign_field_type(f, p, name) }
    mut other = 0
    if p_take(f, p, PU_EQ()) { other = p_expr(f, p) }
    if ty == 0 { ty = p_type_of_value(f, p, name, other) }
    return node4(f.ast, D_PARAM(), at, p_to(f, p), name, ty, other, changes)
}

// A parameter or field without a type; with a value behind it p_type_of_value says what is missing
fn p_untyped(mut f: Front, mut p: Parser, name: int) -> int {
    if p.k == PU_EQ() { return 0 }
    return p_needs_type(f, p, name, p_to(f, p), 0, 0, 0)
}

// ty: the type that the value shows, with its name and where its text stands; 0 = unknown
fn p_needs_type(mut f: Front, mut p: Parser, name: int, to: int, ty: int, id: int, call: int) -> int {
    mut d = 0 - 1
    // without a name something else has been said
    if name != 0 { d = p_err(f, p, 124, to - f.nm.size.d[name], to) }
    if d >= 0 {
        put(f.dg.text, 96)
        say_name(f, name)
        say(f, "` needs a type; only names inside of functions get theirs from the value")
        fix(f, d, to, to, b2i(ty != 0))
        say(f, ": ")
        if call != 0 { say_source(f, f.ast.at.d[call], f.ast.to.d[call]) } else { if ty == 0 { say(f, "int") } else { say_name(f, id) } }
    }
    if ty != 0 { return ty }
    return node(f.ast, Y_ANY(), to, to)
}

// name = value: 0, 1.5, "text", true and Name(…) show their type
fn p_type_of_value(mut f: Front, mut p: Parser, name: int, v: int) -> int {
    // the place behind the name
    mut to = f.ast.at.d[v]
    while to > 0 && f.src.text.d[to - 1] != 61 { to -= 1 }
    to -= 1
    while to > 0 && f.src.text.d[to - 1] <= 32 { to -= 1 }
    mut x = v
    if f.ast.k.d[x] == N_UN() { x = f.ast.b.d[x] }
    let k = f.ast.k.d[x]
    mut id = 0
    mut args = 0
    mut call = 0
    if k == N_INT() { id = NM_INT() }
    if k == N_FLOAT() { id = NM_F64() }
    if k == N_STR() || k == N_FSTR() { id = NM_STR() }
    if k == N_BOOL() { id = NM_BOOL() }
    if k == N_CHAR() { id = NM_CHAR() }
    if k == N_CALL() {
        call = f.ast.a.d[x]
        mut y = call
        if f.ast.k.d[y] == N_INST() { args = f.ast.b.d[y] ; y = f.ast.a.d[y] }
        if f.ast.k.d[y] == N_NAME() { if name_is_upper(f, f.ast.a.d[y]) { id = f.ast.a.d[y] } }
    }
    if id == 0 { return p_needs_type(f, p, name, to, 0, 0, 0) }
    // the type stands where the value shows it
    let from = f.ast.at.d[v]
    let end = f.ast.to.d[v]
    let word = node3(f.ast, N_NAME(), from, end, id, 0, 0)
    return p_needs_type(f, p, name, to, node3(f.ast, Y_NAME(), from, end, word, args, 0), id, call)
}

// ---- clauses ---------------------------------------------------------------------------------------------
fn is_clause_word(id: int) -> bool { return id >= NM_USES() && id <= NM_TOTAL() && id != NM_INVARIANT() }

// where, uses, noalloc, notrap, total, requires, ensures, decreases behind a signature
fn p_clauses(mut f: Front, mut p: Parser, r: int) {
    let from = p.work.n
    mut flags = 0
    while p.k == TK_NAME() && p.pos < p.stop {
        let id = p_val(f, p)
        if !is_clause_word(id) { break }
        mut bit = 0
        if id == NM_NOALLOC() { bit = RF_NOALLOC() }
        if id == NM_NOTRAP() { bit = RF_NOTRAP() }
        if id == NM_TOTAL() { bit = RF_TOTAL() }
        flags = bor(flags, bit)
        if bit != 0 { p_next(f, p) } else { if id == NM_WHERE() { p_where(f, p) } else { p_clause(f, p, id) } }
        if p.k == PU_COMMA() && p.pos < p.stop { if f.src.tnl.d[p.pos] == 0 { p_next(f, p) } }
    }
    if p.k == PU_LBRC() && p.fo.heads == 1 { foreign_contracts(f, p, false) }
    if flags != 0 { rec_set(f, r, R_FLAGS(), bor(f.ast.pool.d[r], flags)) }
    let n = p.work.n
    if n == from { return }
    for i in irange(from, n) { if f.ast.a.d[p.work.d[i]] == CL_WHERE() { p_push(p, p.work.d[i]) } }
    rec_set(f, r, R_WHERE(), p_list(f, p, n))
    // in the order in which they are written in canonical form
    for q in irange(from, n) { if f.ast.a.d[p.work.d[q]] == CL_USES() { p_push(p, p.work.d[q]) } }
    for j in irange(from, n) { if f.ast.a.d[p.work.d[j]] != CL_WHERE() && f.ast.a.d[p.work.d[j]] != CL_USES() { p_push(p, p.work.d[j]) } }
    rec_set(f, r, R_CLAUSES(), p_list(f, p, n))
    p.work.n = from
}

// where T: A + B, U: C
fn p_where(mut f: Front, mut p: Parser) {
    p_next(f, p)
    while p.pos < p.stop && p.k != PU_LBRC() {
        let at = p_at(f, p)
        let before = p.pos
        let ty = p_type_base(f, p)
        p_want(f, p, PU_COLON())
        let bounds = p_bounds(f, p)
        p_push(p, node4(f.ast, D_CLAUSE(), at, p_to(f, p), CL_WHERE(), 0, ty, bounds))
        if p.k != PU_COMMA() || p.pos == before { return }
        p_next(f, p)
        if p.k == TK_NAME() { if is_clause_word(p_val(f, p)) { return } }
    }
}

// One clause with an expression, a list of expressions or of effects, onto p.work
fn p_clause(mut f: Front, mut p: Parser, id: int) {
    let at = p_at(f, p)
    p_next(f, p)
    if id == NM_DECREASES() || id == NM_USES() { p_clause_list(f, p, id, at) ; return }
    mut kind = CL_REQUIRES()
    if id == NM_ENSURES() { kind = CL_ENSURES() }
    if id == NM_INVARIANT() { kind = CL_INVARIANT() }
    mut name = 0
    if p.k == TK_NAME() && p_peek(f, p, 1) == PU_COLON() {
        name = p_val(f, p)
        p_next(f, p)
        p_next(f, p)
    }
    let x = p_head(f, p, PM_PROOF() + PM_TEST())
    p_push(p, node3(f.ast, D_CLAUSE(), at, p_to(f, p), kind, name, x))
}

// decreases a, b    uses fs.read, net    uses none
fn p_clause_list(mut f: Front, mut p: Parser, id: int, at: int) {
    let from = p.work.n
    mut going = true
    if id == NM_USES() && p_word(f, p, NM_NONE()) {
        p_next(f, p)
        going = false
    }
    while going {
        if id == NM_USES() { p_push(p, p_effect(f, p)) } else { p_push(p, p_head(f, p, PM_PROOF() + PM_TEST())) }
        going = false
        if p.k == PU_COMMA() && p.pos < p.stop {
            // a comma may also stand between two clauses
            going = true
            if p_peek(f, p, 1) == TK_NAME() && p_peek(f, p, 2) != PU_DOT() && p.fo.heads != 2 { if is_clause_word(f.src.tv.d[p.pos + 1]) { going = false } }
            if going { p_next(f, p) }
        }
    }
    let list = p_list(f, p, from)
    mut kind = CL_DECREASES()
    if id == NM_USES() { kind = CL_USES() }
    p_push(p, node3(f.ast, D_CLAUSE(), at, p_to(f, p), kind, 0, list))
}

// fs.read, fs.read("data/"), net("db.local", 5432)
fn p_effect(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    if p.k != TK_NAME() || p.pos >= p.stop {
        p_no_name(f, p, "an effect")
        return node(f.ast, N_ERROR(), p_to(f, p), p_to(f, p))
    }
    let x = p_path(f, p)
    if p.k != PU_LPAR() || !p_glued(f, p) { return x }
    let args = p_args(f, p)
    return node3(f.ast, N_CALL(), at, p_to(f, p), x, args, 0)
}

// uses fs.read("data/"), net   as the first line of a file: the bound for everything in it
fn p_file_uses(mut f: Front, mut p: Parser) -> bool {
    if !p_word(f, p, NM_USES()) || p_peek(f, p, 1) != TK_NAME() { return false }
    if f.src.tnl.d[p.pos + 1] == 1 { return false }
    if p.work.n > 0 || p.script.n > 0 {
        let d = p_err(f, p, 132, p_at(f, p), f.src.te.d[p.pos])
        if d >= 0 {
            say(f, "`uses` for a whole file is its first line")
            fix(f, d, f.src.starts.d[p.file], f.src.starts.d[p.file], 0)
            say(f, "uses none")
            put(f.dg.text, 10)
        }
    }
    p.fo.heads = 2
    p_clause(f, p, NM_USES())
    p.fo.heads = 0
    p_item_end(f, p)
    return true
}

// ---- structures and enums --------------------------------------------------------------------------------------
fn p_struct(mut f: Front, mut p: Parser, at: int, flags: int) -> int {
    p_next(f, p)
    let r = rec_new(f.ast, R_SIZE())
    rec_set(f, r, R_FLAGS(), flags)
    rec_set(f, r, R_NAME_AT(), p_at(f, p))
    let name = p_name(f, p, "a structure")
    rec_set(f, r, R_GENS(), p_generics(f, p))
    p_clauses(f, p, r)
    rec_set(f, r, R_HEAD_TO(), p_to(f, p))
    if p.k == PU_LPAR() {
        rec_set(f, r, R_FLAGS(), bor(flags, RF_TUPLE()))
        rec_set(f, r, R_FIELDS(), p_places(f, p))
        p_clauses(f, p, r)
    } else {
        if p.k == PU_LBRC() { p_struct_body(f, p, r, 0) } else { foreign_no_fields(f, p, r) }
    }
    return node3(f.ast, D_STRUCT(), at, p_to(f, p), r, name, 0)
}

// Fields between ( and ), with or without names: (int, pub str), (r: f32)
fn p_places(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        let own = p.work.n
        let first = p_docs(f, p)
        let at = p_at(f, p)
        let doc = p_attrs(f, p, first)
        let attrs = p_list(f, p, own)
        mut open = 0
        if p_take(f, p, KW_PUB()) { open = 1 ; foreign_pub(f, p) }
        mut name = 0
        if p_peek(f, p, 1) == PU_COLON() && (p.k == TK_NAME() || (p.k >= KW_FN() && p.k <= KW_LAST())) {
            name = p_val(f, p)
            p_next(f, p)
            p_next(f, p)
        }
        let ty = p_type(f, p)
        mut other = 0
        if p_take(f, p, PU_EQ()) { other = p_expr(f, p) }
        let x = node4(f.ast, D_FIELD(), at, p_to(f, p), name, ty, other, open)
        f.ast.xt.d[x] = p_doc_record(f, doc, attrs)
        p_push(p, x)
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return p_list(f, p, from)
}

// What stands between the braces of struct (kind 0), enum (1), trait (2), impl (3): fields, variants, invariants, functions, types, constants
fn p_struct_body(mut f: Front, mut p: Parser, r: int, kind: int) {
    if p.depth >= P_DEEPEST() { p_too_deep(f, p) ; return }
    let from = p.work.n
    let stat = p.stat
    p.depth += 1
    p_enter(f, p)
    p.mode = 0
    while p.pos < p.stop {
        let before = p.pos
        if p.k == PU_SEMI() { p_semi(f, p) ; continue }
        if p.k == PU_COMMA() { p_next(f, p) ; continue }
        p.stat = p.pos
        let doc = p_docs(f, p)
        if p.pos >= p.stop { p_doc_loose(f, p, doc) ; break }
        let x = p_part(f, p, kind, doc)
        if x != 0 { p_push(p, x) }
        if p.pos < p.stop && f.src.tnl.d[p.pos] == 0 && p.k != PU_COMMA() && p.k != PU_SEMI() { p_part_end(f, p, kind) }
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    p.stat = stat
    p.depth -= 1
    let n = p.work.n
    mut own = D_FIELD()
    if kind == 1 { own = D_VARIANT() }
    rec_set(f, r, R_FIELDS(), p_pick(f, p, from, n, own, 0))
    let clauses = p_pick(f, p, from, n, D_CLAUSE(), 0)
    if clauses != 0 { rec_set(f, r, R_CLAUSES(), clauses) }
    rec_set(f, r, R_ITEMS(), p_pick(f, p, from, n, 0, own))
    p.work.n = from
}

fn p_part_end(mut f: Front, mut p: Parser, kind: int) {
    if f.src.tk.d[p.pos - 1] == PU_RBRC() { return }
    if kind < 2 { p_list_junk(f, p) } else { p_behind(f, p) }
}

// One field, variant, function and so on of a body
fn p_part(mut f: Front, mut p: Parser, kind: int, before: int) -> int {
    let at = p_at(f, p)
    let from = p.work.n
    p.fo.test = 0 - 1
    // the attributes lie on p.work until somebody takes them
    let doc = p_attrs(f, p, before)
    // in front of a `:` a word of the language is a name
    if kind == 0 && p_is_word(p.k) && p_peek(f, p, 1) == PU_COLON() { return p_field(f, p, at, doc, p_list(f, p, from)) }
    if p.k == KW_FN() || p.k == KW_CONST() || p.k == KW_IMPL() { return p_member_item(f, p, kind, at, doc, from) }
    if p.k == KW_PUB() {
        // pub name: type is a field
        let then = p_peek(f, p, 1)
        if kind > 1 || then == KW_FN() || then == KW_CONST() || (then == TK_NAME() && p_peek(f, p, 2) == KW_FN()) { return p_member_item(f, p, kind, at, doc, from) }
    }
    if p.k == TK_NAME() {
        let id = p_val(f, p)
        let next = p_peek(f, p, 1)
        if id == NM_INVARIANT() && next != PU_COLON() && next != PU_COMMA() && kind < 2 {
            p_doc_loose(f, p, doc)
            p.work.n = from
            p_clause(f, p, id)
            return 0
        }
        if next == KW_FN() || next == KW_PUB() { return p_member_item(f, p, kind, at, doc, from) }
        if id == NM_TYPE() && next == TK_NAME() && kind > 1 { p.work.n = from ; p_doc_loose(f, p, doc) ; foreign_member_type(f, p, kind) ; return 0 }
        let y = foreign_part(f, p, kind, doc, at)
        if y >= 0 { return y }
    }
    if kind == 0 { return p_field(f, p, at, doc, p_list(f, p, from)) }
    if kind == 1 { return p_variant(f, p, at, doc, p_list(f, p, from)) }
    return p_member_item(f, p, kind, at, doc, from)
}

// A comma only groups names if the last name has an explicit type. A
// trailing comma, another modifier and an inferred default end the search.
fn p_group_end(f: Front, p: Parser, first: int) -> int {
    if first >= p.stop || f.src.tk.d[first] != TK_NAME() { return first }
    mut last = first
    while last + 2 < p.stop && f.src.tk.d[last + 1] == PU_COMMA() && f.src.tk.d[last + 2] == TK_NAME() {
        last += 2
    }
    if last + 1 < p.stop && f.src.tk.d[last + 1] == PU_COLON() { return last }
    return first
}

// Keep separate declaration nodes and name positions for checking, reflection
// and training. Only the formatter needs to put the names back together.
fn p_group(mut f: Front, mut p: Parser, first: int, last: int, at: int, kind: int, flags: int, record: int) {
    p_go(f, p, last + 2)
    let ty = p_type(f, p)
    mut init = 0
    if p_take(f, p, PU_EQ()) { init = p_expr(f, p) }
    let from = p.work.n
    mut j = first
    while j <= last {
        let start = if j == first { at } else { f.src.ts.d[j] }
        let x = node4(f.ast, kind, start, p_to(f, p), f.src.tv.d[j], ty, init, flags)
        p_push(p, x)
        j += 2
    }
    let head = p.work.d[from]
    mut meta = record
    if meta == 0 { meta = rec_new(f.ast, M_SIZE()) }
    f.ast.xt.d[head] = meta
    let names = p_list(f, p, from)
    f.ast.pool.d[meta + M_GROUP()] = names
    // Reflection sees the documentation and attributes on every field.
    // Only the first field owns the list used for formatting.
    mut tail = 0
    if record != 0 {
        tail = rec_new(f.ast, M_SIZE())
        for i in irange(0, M_GROUP()) { f.ast.pool.d[tail + i] = f.ast.pool.d[meta + i] }
    }
    for i in irange(0, list_len(f.ast, names)) {
        let part = list_at(f.ast, names, i)
        if i > 0 { f.ast.xt.d[part] = tail }
        p_push(p, part)
    }
}

fn p_field(mut f: Front, mut p: Parser, at: int, doc: int, attrs: int) -> int {
    mut open = 0
    if p.k == KW_PUB() && p_peek(f, p, 1) != PU_COLON() { p_next(f, p) ; open = 1 ; foreign_pub(f, p) }
    if p_peek(f, p, 1) == PU_COMMA() {
        let last = p_group_end(f, p, p.pos)
        if last > p.pos {
            p_group(f, p, p.pos, last, at, D_FIELD(), open, p_doc_record(f, doc, attrs))
            return 0
        }
    }
    let before = p.pos
    mut name = p_val(f, p)
    if p_is_word(p.k) && p_peek(f, p, 1) == PU_COLON() { p_next(f, p) } else { name = p_name(f, p, "a field") }
    if p.pos == before {
        p_doc_loose(f, p, doc)
        p_skip_line(f, p)
        return 0
    }
    mut ty = 0
    if p_take(f, p, PU_COLON()) { ty = p_type(f, p) } else { ty = foreign_field_type(f, p, name) }
    mut other = 0
    if p_take(f, p, PU_EQ()) { other = p_expr(f, p) }
    if ty == 0 { ty = p_type_of_value(f, p, name, other) }
    let x = node4(f.ast, D_FIELD(), at, p_to(f, p), name, ty, other, open)
    f.ast.xt.d[x] = p_doc_record(f, doc, attrs)
    return x
}

// Name, Name(r: f32), Name = 5
fn p_variant(mut f: Front, mut p: Parser, at: int, doc: int, attrs: int) -> int {
    let before = p.pos
    let name = p_name(f, p, "a variant")
    if p.pos == before {
        p_doc_loose(f, p, doc)
        p_skip_line(f, p)
        return 0
    }
    mut parts = 0
    if p.k == PU_LPAR() { parts = p_places(f, p) } else { parts = foreign_variant_parts(f, p) }
    mut number = 0
    if p_take(f, p, PU_EQ()) { number = p_expr(f, p) }
    let x = node3(f.ast, D_VARIANT(), at, p_to(f, p), name, parts, number)
    f.ast.xt.d[x] = p_doc_record(f, doc, attrs)
    return x
}

// A function or constant inside of another declaration; its attributes lie on p.work from `from` on
fn p_member_item(mut f: Front, mut p: Parser, kind: int, at: int, doc: int, from: int) -> int {
    mut flags = p_attr_flags(f, p, from)
    let attrs = p_list(f, p, from)
    flags = bor(flags, p_modifiers(f, p))
    mut d = 0
    if p.k == KW_FN() { d = p_fn(f, p, at, flags, b2i(kind == 2)) } else {
        if p.k == KW_CONST() { d = p_const(f, p, at, flags, D_CONST()) } else {
            if p.k == TK_NAME() { d = foreign_member_item(f, p, kind, at, flags) }
            if d == 0 { p_no_member(f, p, kind) }
        }
    }
    if d <= 0 { p_doc_loose(f, p, doc) ; return 0 }
    if f.ast.k.d[d] < D_FN() || f.ast.k.d[d] > D_USE() { return d }
    rec_set(f, f.ast.a.d[d], R_ATTRS(), attrs)
    p_doc_set(f, f.ast.a.d[d], doc)
    return d
}

fn p_no_member(mut f: Front, mut p: Parser, kind: int) {
    let d = p_err(f, p, 127, p_at(f, p), f.src.te.d[p.pos])
    if d >= 0 {
        say_found(f, p)
        if kind < 2 { say(f, " is neither a field nor a function") } else { say(f, " cannot stand here: functions, constants and types make up a trait or an impl") }
        fix(f, d, p_at(f, p), p_at(f, p), 0)
        say(f, "fn ")
    }
    p_skip_line(f, p)
}

fn p_enum(mut f: Front, mut p: Parser, at: int, flags: int) -> int {
    p_next(f, p)
    foreign_enum_word(f, p)
    let r = rec_new(f.ast, R_SIZE())
    rec_set(f, r, R_FLAGS(), flags)
    rec_set(f, r, R_NAME_AT(), p_at(f, p))
    let name = p_name(f, p, "an enum")
    rec_set(f, r, R_GENS(), p_generics(f, p))
    if p_take(f, p, PU_COLON()) { rec_set(f, r, R_SELF(), p_type(f, p)) }
    p_clauses(f, p, r)
    rec_set(f, r, R_HEAD_TO(), p_to(f, p))
    p_parts_body(f, p, r, 1, "before the variants")
    return node3(f.ast, D_ENUM(), at, p_to(f, p), r, name, 0)
}

fn p_parts_body(mut f: Front, mut p: Parser, r: int, kind: int, place: str) {
    if p.k == PU_LBRC() { p_struct_body(f, p, r, kind) ; return }
    p_missing(f, p, PU_LBRC(), place)
    if p.pos < p.stop && f.src.tnl.d[p.pos] == 0 { p_skip_line(f, p) }
}

// ---- traits and implementations ----------------------------------------------------------------------------------
fn p_trait(mut f: Front, mut p: Parser, at: int, flags: int) -> int {
    p_next(f, p)
    let r = rec_new(f.ast, R_SIZE())
    rec_set(f, r, R_FLAGS(), flags)
    rec_set(f, r, R_NAME_AT(), p_at(f, p))
    let name = p_name(f, p, "a trait")
    rec_set(f, r, R_GENS(), p_generics(f, p))
    if p_take(f, p, PU_COLON()) { rec_set(f, r, R_SELF(), p_bounds(f, p)) }
    p_clauses(f, p, r)
    rec_set(f, r, R_HEAD_TO(), p_to(f, p))
    p_parts_body(f, p, r, 2, "before the functions")
    return node3(f.ast, D_TRAIT(), at, p_to(f, p), r, name, 0)
}

fn p_impl(mut f: Front, mut p: Parser, at: int, flags: int) -> int {
    p_next(f, p)
    let r = rec_new(f.ast, R_SIZE())
    let alias = p.fo.alias.n
    rec_set(f, r, R_FLAGS(), flags)
    rec_set(f, r, R_GENS(), p_generics(f, p))
    rec_set(f, r, R_NAME_AT(), p_at(f, p))
    let ty = p_type(f, p)
    if p_take(f, p, KW_FOR()) {
        rec_set(f, r, R_TRAIT(), ty)
        rec_set(f, r, R_SELF(), p_type(f, p))
    } else { rec_set(f, r, R_SELF(), ty) }
    p_clauses(f, p, r)
    rec_set(f, r, R_HEAD_TO(), p_to(f, p))
    let trait_y = p.fo.trait_y
    let self_y = p.fo.self_y
    p.fo.trait_y = f.ast.pool.d[r + R_TRAIT()]
    p.fo.self_y = f.ast.pool.d[r + R_SELF()]
    p_parts_body(f, p, r, 3, "before the functions")
    p.fo.trait_y = trait_y
    p.fo.self_y = self_y
    foreign_impl_end(f, p, r, alias)
    return node3(f.ast, D_IMPL(), at, p_to(f, p), r, 0, 0)
}

// ---- constants, aliases, tests, use ----------------------------------------------------------------------------------
fn p_const(mut f: Front, mut p: Parser, at: int, flags: int, kind: int) -> int {
    p_next(f, p)
    let r = rec_new(f.ast, R_SIZE())
    rec_set(f, r, R_FLAGS(), flags)
    rec_set(f, r, R_NAME_AT(), p_at(f, p))
    let name = p_name(f, p, "a constant")
    if p_take(f, p, PU_COLON()) { rec_set(f, r, R_RESULT(), p_type(f, p)) }
    rec_set(f, r, R_HEAD_TO(), p_to(f, p))
    if p_take(f, p, PU_EQ()) {
        let v = p_expr(f, p)
        rec_set(f, r, R_BODY(), v)
        if p.com < p.coms { p_slash(f, p, v) }
    } else {
        // in a trait only the type is given
        if f.ast.pool.d[r + R_RESULT()] == 0 || p_value_here(f, p) { p_missing(f, p, PU_EQ(), "behind the name of the constant") }
    }
    return node3(f.ast, kind, at, p_to(f, p), r, name, 0)
}

fn p_alias(mut f: Front, mut p: Parser, at: int, flags: int) -> int {
    p_next(f, p)
    let r = rec_new(f.ast, R_SIZE())
    rec_set(f, r, R_FLAGS(), flags)
    rec_set(f, r, R_NAME_AT(), p_at(f, p))
    let name = p_name(f, p, "a type")
    rec_set(f, r, R_GENS(), p_generics(f, p))
    rec_set(f, r, R_HEAD_TO(), p_to(f, p))
    p_want(f, p, PU_EQ())
    rec_set(f, r, R_RESULT(), p_type(f, p))
    return node3(f.ast, D_ALIAS(), at, p_to(f, p), r, name, 0)
}

// test "name" for xs: [int] uses net("localhost") { … }, bench "name" { … }
fn p_test(mut f: Front, mut p: Parser, at: int, flags: int, id: int) -> int {
    p_next(f, p)
    let r = rec_new(f.ast, R_SIZE())
    rec_set(f, r, R_FLAGS(), flags)
    rec_set(f, r, R_NAME_AT(), p_at(f, p))
    let v = p_val(f, p)
    let name = name_of(f.nm, f.src.lits.d, f.src.ls.d[v], f.src.ln.d[v])
    p_next(f, p)
    if p_take(f, p, KW_FOR()) {
        let from = p.work.n
        mut going = true
        while going && p.pos < p.stop && p.k != PU_LBRC() {
            p_param_whole(f, p)
            going = p_take(f, p, PU_COMMA())
        }
        rec_set(f, r, R_PARAMS(), p_list(f, p, from))
    }
    p_clauses(f, p, r)
    rec_set(f, r, R_HEAD_TO(), p_to(f, p))
    let labels = p.labels.n
    rec_set(f, r, R_BODY(), p_body(f, p))
    p.labels.n = labels
    mut kind = D_TEST()
    if id == NM_BENCH() { kind = D_BENCH() }
    return node3(f.ast, kind, at, p_to(f, p), r, name, 0)
}

// use geo.mesh as gm, use geo.{mesh, vec}
fn p_use(mut f: Front, mut p: Parser, at: int, flags: int) -> int {
    let y = foreign_use(f, p)
    if y != 0 { return y }
    p_next(f, p)
    let r = rec_new(f.ast, R_SIZE())
    rec_set(f, r, R_FLAGS(), flags)
    rec_set(f, r, R_NAME_AT(), p_at(f, p))
    let start = p_at(f, p)
    mut name = p_val(f, p)
    p_next(f, p)
    mut x = node3(f.ast, N_NAME(), start, p_to(f, p), name, 0, 0)
    mut list = 0
    while p.k == PU_DOT() && list == 0 {
        p_next(f, p)
        if p.k == PU_LBRC() {
            name = 0
            list = p_exprs(f, p)
            if list == 0 { break }
        } else {
            name = p_name(f, p, "a module")
            x = node3(f.ast, N_FIELD(), start, p_to(f, p), x, name, 0)
        }
    }
    if p_take(f, p, KW_AS()) { name = p_name(f, p, "a module") }
    rec_set(f, r, R_RESULT(), x)
    rec_set(f, r, R_ITEMS(), list)
    rec_set(f, r, R_HEAD_TO(), p_to(f, p))
    return node3(f.ast, D_USE(), at, p_to(f, p), r, name, 0)
}
