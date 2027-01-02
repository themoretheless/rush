// Declarations and whole files in canonical form: see format.r

fn w_other(f: Front, mut w: Pen, n: int, k: int) {
    if k < Y_NAME() { w_pattern(f, w, n, 1) ; return }
    if k < D_FN() { w_type(f, w, n, 0) ; return }
    w_member(f, w, n)
}

// ---- documentation and attributes ----------------------------------------------------------------------
// The place in the pool that holds start and end of the documentation, 0 = none
fn w_doc_of(f: Front, d: int) -> int {
    let k = f.ast.k.d[d]
    mut r = 0
    if k >= D_FN() && k <= D_USE() { r = f.ast.a.d[d] + R_DOC() } else { if w_has_record(f, d) { r = f.ast.xt.d[d] + M_DOC() } }
    if r == 0 { return 0 }
    if f.ast.pool.d[r + 1] == 0 { return 0 }
    return r
}

fn w_has_record(f: Front, d: int) -> bool {
    let k = f.ast.k.d[d]
    return (k == D_PARAM() || k == D_FIELD() || k == D_VARIANT()) && f.ast.xt.d[d] != 0
}

// List of the attributes of a declaration, parameter, field or variant
fn w_attrs_of(f: Front, d: int) -> int {
    if f.ast.k.d[d] >= D_FN() && f.ast.k.d[d] <= D_USE() { return dec(f.ast, d, R_ATTRS()) }
    if w_has_record(f, d) { return f.ast.pool.d[f.ast.xt.d[d] + M_ATTRS()] }
    return 0
}

// Where a declaration begins, with its documentation
fn w_start(f: Front, d: int) -> int {
    let r = w_doc_of(f, d)
    if r == 0 { return f.ast.at.d[d] }
    return min2(f.ast.at.d[d], f.ast.pool.d[r])
}

// A declaration with everything in front of it
fn w_decl(f: Front, mut w: Pen, d: int) {
    let k = f.ast.k.d[d]
    if k == D_CLAUSE() { w_clause_here(f, w, d) ; return }
    let r = w_doc_of(f, d)
    if r != 0 {
        if w.flat == 1 { w.over = 1 ; return }
        w_doc(f, w, f.ast.pool.d[r], f.ast.pool.d[r + 1])
        w_next(f, w, max2(f.ast.at.d[d], f.ast.pool.d[r + 1]), 1)
    }
    if w_attrs_of(f, d) != 0 { w_attrs(f, w, w_attrs_of(f, d)) }
    if w.flat == 0 {
        w_begin(w)
        w_member(f, w, d)
        if w_done(w) { return }
    }
    w_member(f, w, d)
}

// @name(args): what follows stays on the line when the author wrote it there
fn w_attrs(f: Front, mut w: Pen, list: int) {
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        if w.next < f.ast.at.d[a] { w_inline(f, w, f.ast.at.d[a]) }
        w_c(w, 64)
        w_name(f, w, f.ast.a.d[a])
        if f.ast.b.d[a] != 0 { w_args(f, w, f.ast.b.d[a], f.ast.to.d[a] - 1) }
        mut q = f.ast.to.d[a]
        while f.src.text.d[q] == 32 { q += 1 }
        let c = f.src.text.d[q]
        if c == 10 || c == 13 || c == 47 { w_line(w) } else { w_c(w, 32) }
    }
}

// ---- parts of declarations -------------------------------------------------------------------------------
// The first sign c between two places that does not stand in a comment, or `to`
fn w_find(f: Front, from: int, to: int, c: int) -> int {
    mut q = from
    mut i = first_comment(f, from)
    while q < to {
        if i < f.src.cs.n && f.src.cs.d[i] == q { q = f.src.ce.d[i] ; i += 1 ; continue }
        if f.src.text.d[q] == c { return q }
        q += 1
    }
    return to
}

fn w_modifiers(mut w: Pen, flags: int) {
    if (flags & RF_PUB()) != 0 { w_s(w, "pub ") }
    if (flags & RF_PROVE()) != 0 { w_s(w, "prove ") }
    if (flags & RF_LEMMA()) != 0 { w_s(w, "lemma ") }
    if (flags & RF_EXTERN()) != 0 { w_s(w, "extern ") }
}

fn w_bounds(f: Front, mut w: Pen, list: int) {
    for i in irange(0, list_len(f.ast, list)) {
        if i > 0 { w_s(w, " + ") }
        w_type(f, w, list_at(f.ast, list, i), 2)
    }
}

fn w_generics(f: Front, mut w: Pen, list: int) {
    if list == 0 { return }
    w_c(w, 60)
    for i in irange(0, list_len(f.ast, list)) {
        if i > 0 { w_s(w, ", ") }
        w_member(f, w, list_at(f.ast, list, i))
    }
    w_c(w, 62)
}

fn w_group(f: Front, d: int) -> int {
    if !w_has_record(f, d) { return 0 }
    return f.ast.pool.d[f.ast.xt.d[d] + M_GROUP()]
}

fn w_group_names(f: Front, mut w: Pen, d: int) {
    w_name(f, w, f.ast.a.d[d])
    let group = w_group(f, d)
    for i in irange(1, list_len(f.ast, group)) {
        let x = list_at(f.ast, group, i)
        let at = f.ast.at.d[x]
        w_comma(f, w, at)
        if w.next < at && w_com_line(f, w) { w_next(f, w, at, 0) } else {
            w_c(w, 32)
            if w.next < at { w_inline(f, w, at) }
        }
        w_name(f, w, f.ast.a.d[x])
    }
}

// Parameters, fields, variants and everything else that is declared
fn w_member(f: Front, mut w: Pen, d: int) {
    if w.over == 1 { return }
    let k = f.ast.k.d[d]
    let a = f.ast.a.d[d]
    let b = f.ast.b.d[d]
    let c = f.ast.c.d[d]
    let at = f.ast.at.d[d]
    if w.next < at { w_inline(f, w, at) }
    if k == D_PARAM() {
        if f.ast.d.d[d] == 1 { w_s(w, "mut ") }
        w_group_names(f, w, d)
        if b != 0 { w_s(w, ": ") ; w_type(f, w, b, 0) }
        if c != 0 { w_s(w, " = ") ; w_expr(f, w, c, 0) }
        return
    }
    if k == D_GENERIC() {
        w_name(f, w, a)
        if b != 0 { w_s(w, ": ") ; w_bounds(f, w, b) }
        if c != 0 { w_s(w, " = ") ; w_type(f, w, c, 0) }
        return
    }
    if k == D_FIELD() {
        if f.ast.d.d[d] == 1 { w_s(w, "pub ") }
        if a != 0 { w_group_names(f, w, d) ; w_s(w, ": ") }
        w_type(f, w, b, 0)
        if c != 0 { w_s(w, " =") ; w_behind(f, w, c) }
        return
    }
    if k == D_VARIANT() {
        w_name(f, w, a)
        if b != 0 { w_fields(f, w, b, at, f.ast.to.d[d]) }
        if c != 0 { w_s(w, " = ") ; w_expr(f, w, c, 0) }
        return
    }
    if k == D_ATYPE() {
        w_s(w, "type ")
        w_name(f, w, a)
        if c != 0 { w_s(w, ": ") ; w_bounds(f, w, c) }
        if b != 0 { w_s(w, " = ") ; w_type(f, w, b, 0) }
        return
    }
    if k == D_CLAUSE() { w_clause_here(f, w, d) ; return }
    if k == D_USE() { w_use(f, w, d) ; return }
    if k == D_CONST() || k == D_STATIC() || k == D_ALIAS() { w_const(f, w, d, k) ; return }
    if k == D_FN() || k == D_TEST() || k == D_BENCH() { w_fn(f, w, d, a) ; return }
    w_structure(f, w, d, a, k)
}

// (int, pub b: str) behind the name of a structure or variant that stands between `from` and `to`
fn w_fields(f: Front, mut w: Pen, list: int, from: int, to: int) {
    let last = list_at(f.ast, list, list_len(f.ast, list) - 1)
    w_list(f, w, list, 40, w_find(f, max2(f.ast.to.d[last], from), to, 41), 0)
}

// const NAME: T = value, static NAME = value, type Name<T> = other
fn w_const(f: Front, mut w: Pen, d: int, k: int) {
    let r = f.ast.a.d[d]
    let ty = f.ast.pool.d[r + R_RESULT()]
    let v = f.ast.pool.d[r + R_BODY()]
    w_modifiers(w, f.ast.pool.d[r])
    if k == D_CONST() { w_s(w, "const ") }
    if k == D_STATIC() { w_s(w, "static ") }
    if k == D_ALIAS() { w_s(w, "type ") }
    w_name(f, w, f.ast.b.d[d])
    if k == D_ALIAS() {
        w_generics(f, w, f.ast.pool.d[r + R_GENS()])
        w_s(w, " = ")
        w_type(f, w, ty, 0)
        return
    }
    if ty != 0 { w_s(w, ": ") ; w_type(f, w, ty, 0) }
    if v != 0 { w_s(w, " =") ; w_behind(f, w, v) }
}

// use geo.mesh as gm, use geo.{mesh, vec}
fn w_use(f: Front, mut w: Pen, d: int) {
    let r = f.ast.a.d[d]
    let path = f.ast.pool.d[r + R_RESULT()]
    let list = f.ast.pool.d[r + R_ITEMS()]
    let name = f.ast.b.d[d]
    w_modifiers(w, f.ast.pool.d[r])
    w_s(w, "use ")
    w_expr(f, w, path, 0)
    if list != 0 { w_c(w, 46) ; w_list(f, w, list, 123, f.ast.to.d[d] - 1, 0) ; return }
    if name != 0 && name != path_last(f, path) { w_s(w, " as ") ; w_name(f, w, name) }
}

// ---- what stands in front of a body ------------------------------------------------------------------------
// Clauses that say something about values stand on lines of their own
fn w_has_contract(f: Front, r: int) -> bool {
    let list = f.ast.pool.d[r + R_CLAUSES()]
    for i in irange(0, list_len(f.ast, list)) { if f.ast.a.d[list_at(f.ast, list, i)] != CL_USES() { return true } }
    return false
}

fn w_has_words(f: Front, r: int) -> bool {
    if f.ast.pool.d[r + R_WHERE()] != 0 || f.ast.pool.d[r + R_CLAUSES()] != 0 { return true }
    return (f.ast.pool.d[r] & (RF_NOALLOC() + RF_NOTRAP() + RF_TOTAL())) != 0
}

// where T: A + B, U: C
fn w_where(f: Front, mut w: Pen, list: int) {
    w_s(w, "where ")
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        if i > 0 { w_s(w, ", ") }
        w_type(f, w, f.ast.c.d[c], 2)
        w_s(w, ": ")
        w_bounds(f, w, f.ast.d.d[c])
    }
}

fn w_flag_words(mut w: Pen, flags: int) {
    mut n = 0
    if (flags & RF_NOALLOC()) != 0 { w_s(w, "noalloc") ; n = 1 }
    if (flags & RF_NOTRAP()) != 0 { if n == 1 { w_c(w, 32) } ; w_s(w, "notrap") ; n = 1 }
    if (flags & RF_TOTAL()) != 0 { if n == 1 { w_c(w, 32) } ; w_s(w, "total") }
}

// where, uses, noalloc notrap total behind the signature on the same line
fn w_clause_words(f: Front, mut w: Pen, r: int) {
    let flags = f.ast.pool.d[r]
    let clauses = f.ast.pool.d[r + R_CLAUSES()]
    if f.ast.pool.d[r + R_WHERE()] != 0 { w_c(w, 32) ; w_where(f, w, f.ast.pool.d[r + R_WHERE()]) }
    for i in irange(0, list_len(f.ast, clauses)) { w_c(w, 32) ; w_clause_here(f, w, list_at(f.ast, clauses, i)) }
    if (flags & (RF_NOALLOC() + RF_NOTRAP() + RF_TOTAL())) != 0 { w_c(w, 32) ; w_flag_words(w, flags) }
}

// The same on lines of their own
fn w_clause_lines(f: Front, mut w: Pen, r: int) {
    let where_list = f.ast.pool.d[r + R_WHERE()]
    let list = f.ast.pool.d[r + R_CLAUSES()]
    let flags = f.ast.pool.d[r] & (RF_NOALLOC() + RF_NOTRAP() + RF_TOTAL())
    let ind = w.ind
    w.ind = w.base + 4
    if where_list != 0 { w_next(f, w, w_word_at(f, f.ast.at.d[list_at(f.ast, where_list, 0)], "where"), 1) ; w_where(f, w, where_list) }
    for i in irange(0, list_len(f.ast, list)) { if f.ast.a.d[list_at(f.ast, list, i)] == CL_USES() { w_clause(f, w, list_at(f.ast, list, i)) } }
    if flags != 0 { w_line(w) ; w_flag_words(w, flags) }
    for j in irange(0, list_len(f.ast, list)) { if f.ast.a.d[list_at(f.ast, list, j)] != CL_USES() { w_clause(f, w, list_at(f.ast, list, j)) } }
    w.ind = ind
}

// Everything in front of the body, `tail` columns follow on the same line: the parameters below each other when the line is too
// long, clauses on lines of their own. true: the brace follows on the same line
fn w_heading(f: Front, mut w: Pen, d: int, r: int, tail: int) -> bool {
    let rest = w.rest
    let lines = w_has_contract(f, r)
    if !lines {
        w.rest = tail
        w_begin(w)
        w_title(f, w, d, r, 0)
        w_clause_words(f, w, r)
        if w_done(w) { w.rest = rest ; return true }
    }
    if lines || w_has_words(f, r) { w.rest = 0 }
    w_begin(w)
    w_title(f, w, d, r, 0)
    if !w_done(w) { w_title(f, w, d, r, 1) }
    w.rest = tail
    mut same = !lines
    if same {
        w_begin(w)
        w_clause_words(f, w, r)
        same = w_done(w)
    }
    if !same { w_clause_lines(f, w, r) }
    w.rest = rest
    return same
}

// Words, name, parameters and result. rows = 1: every parameter on a line of its own
fn w_title(f: Front, mut w: Pen, d: int, r: int, rows: int) {
    let k = f.ast.k.d[d]
    let gens = f.ast.pool.d[r + R_GENS()]
    let own = f.ast.pool.d[r + R_SELF()]
    w_modifiers(w, f.ast.pool.d[r])
    if k == D_TEST() || k == D_BENCH() { w_test_title(f, w, d, r, k) ; return }
    if k == D_IMPL() {
        w_s(w, "impl")
        w_generics(f, w, gens)
        w_c(w, 32)
        if f.ast.pool.d[r + R_TRAIT()] != 0 { w_type(f, w, f.ast.pool.d[r + R_TRAIT()], 0) ; w_s(w, " for ") }
        w_type(f, w, own, 0)
        return
    }
    if k == D_FN() { w_s(w, "fn ") }
    if k == D_STRUCT() { w_s(w, "struct ") }
    if k == D_ENUM() { w_s(w, "enum ") }
    if k == D_TRAIT() { w_s(w, "trait ") }
    w_name(f, w, f.ast.b.d[d])
    w_generics(f, w, gens)
    if k == D_FN() { w_signature(f, w, r, rows) ; return }
    if k == D_STRUCT() && (f.ast.pool.d[r] & RF_TUPLE()) != 0 {
        let fields = f.ast.pool.d[r + R_FIELDS()]
        if fields != 0 { w_fields(f, w, fields, f.ast.at.d[d], f.ast.to.d[d]) } else { w_s(w, "()") }
    }
    if own == 0 { return }
    w_s(w, ": ")
    if k == D_TRAIT() { w_bounds(f, w, own) } else { w_type(f, w, own, 0) }
}

// (parameters) -> result
fn w_signature(f: Front, mut w: Pen, r: int, rows: int) {
    let list = f.ast.pool.d[r + R_PARAMS()]
    let n = list_len(f.ast, list)
    mut from = f.ast.pool.d[r + R_NAME_AT()]
    if n > 0 { from = max2(from, f.ast.to.d[list_at(f.ast, list, n - 1)]) }
    let shut = w_find(f, from, max2(from, f.ast.pool.d[r + R_HEAD_TO()]), 41)
    if rows == 1 && n > 0 { w_items_rows(f, w, list, 40, shut, 0) } else { w_items_flat(f, w, list, 40, shut) }
    if f.ast.pool.d[r + R_RESULT()] != 0 { w_result(f, w, f.ast.pool.d[r + R_RESULT()]) }
}

// test "name" for a: int, b: int
fn w_test_title(f: Front, mut w: Pen, d: int, r: int, k: int) {
    let id = f.ast.b.d[d]
    let list = f.ast.pool.d[r + R_PARAMS()]
    if k == D_TEST() { w_s(w, "test ") } else { w_s(w, "bench ") }
    w_c(w, 34)
    w_literal(f.nm.text.d, w, f.nm.start.d[id], f.nm.size.d[id], 0, 0)
    w_c(w, 34)
    for i in irange(0, list_len(f.ast, list)) {
        if i == 0 { w_s(w, " for ") } else { w_s(w, ", ") }
        w_member(f, w, list_at(f.ast, list, i))
    }
}

// ---- functions, structures and the like ------------------------------------------------------------------------
fn w_fn(f: Front, mut w: Pen, d: int, r: int) {
    let body = f.ast.pool.d[r + R_BODY()]
    if w.flat == 1 {
        if w_has_contract(f, r) { w.over = 1 ; return }
        w_title(f, w, d, r, 0)
        w_clause_words(f, w, r)
        if body != 0 { w_c(w, 32) ; w_block(f, w, body) }
        return
    }
    let same = w_heading(f, w, d, r, 2 * b2i(body != 0))
    if body == 0 { return }
    if same { w_c(w, 32) ; w_block(f, w, body) ; return }
    w_next(f, w, f.ast.at.d[body], 1)
    if !w_try(f, w, body, N_BLOCK()) { w_block(f, w, body) }
}

fn w_structure(f: Front, mut w: Pen, d: int, r: int, k: int) {
    let tuple = k == D_STRUCT() && (f.ast.pool.d[r] & RF_TUPLE()) != 0
    let to = f.ast.to.d[d]
    let from = w.row.n
    if w.flat == 1 {
        w_title(f, w, d, r, 0)
        if f.ast.pool.d[r + R_WHERE()] != 0 { w_c(w, 32) ; w_where(f, w, f.ast.pool.d[r + R_WHERE()]) }
        if tuple { return }
        w_members(f, w, r)
        w_members_flat(f, w, from, f.ast.pool.d[r + R_HEAD_TO()], to)
        w.row.n = from
        return
    }
    // the clauses of a structure are invariants, they stand between the braces
    let clauses = f.ast.pool.d[r + R_CLAUSES()]
    let same = w_struct_heading(f, w, d, r, 2 * b2i(!tuple))
    if tuple { return }
    if same { w_c(w, 32) } else { w_line(w) }
    w_members(f, w, r)
    let n = w.row.n
    w_c(w, 123)
    if n > from || w.next < to - 1 {
        let ind = w.ind
        let base = w.base
        w.ind = base + 4
        for i in irange(from, n) {
            let x = w.row.d[i]
            w_next(f, w, w_start(f, x), b2i(i == from))
            w_decl(f, w, x)
        }
        w_shut(f, w, to - 1, base)
        w.ind = ind
    }
    w_c(w, 125)
    w.row.n = from
}

fn w_struct_heading(f: Front, mut w: Pen, d: int, r: int, tail: int) -> bool {
    let list = f.ast.pool.d[r + R_WHERE()]
    let rest = w.rest
    w.rest = tail
    w_begin(w)
    w_title(f, w, d, r, 0)
    if list != 0 { w_c(w, 32) ; w_where(f, w, list) }
    let same = w_done(w)
    w.rest = rest
    if same { return true }
    w_title(f, w, d, r, 1)
    if list == 0 { return true }
    let ind = w.ind
    w.ind = w.base + 4
    w_next(f, w, w_word_at(f, f.ast.at.d[list_at(f.ast, list, 0)], "where"), 1)
    w_where(f, w, list)
    w.ind = ind
    return false
}

// Fields, invariants, functions, types, constants onto w.row in the order of the source
fn w_members(f: Front, mut w: Pen, r: int) {
    let from = w.row.n
    for part in irange(0, 3) {
        mut list = f.ast.pool.d[r + R_FIELDS()]
        if part == 1 { list = f.ast.pool.d[r + R_CLAUSES()] }
        if part == 2 { list = f.ast.pool.d[r + R_ITEMS()] }
        mut i = 0
        while i < list_len(f.ast, list) {
            let x = list_at(f.ast, list, i)
            ints_push(w.row, x)
            i += max2(1, list_len(f.ast, w_group(f, x)))
        }
    }
    w_sort(f, w, from)
}

// All members on one line, as the author wrote them; functions only one
fn w_members_flat(f: Front, mut w: Pen, from: int, head: int, to: int) {
    let n = w.row.n
    if !w_one_line(f, head, to) || w.over == 1 { w.over = 1 ; return }
    w_c(w, 32)
    w_c(w, 123)
    mut funs = 0
    for i in irange(from, n) {
        let x = w.row.d[i]
        if f.ast.k.d[x] == D_FN() { funs += 1 }
        if funs > 1 { w.over = 1 }
        if w.over == 1 { return }
        if i > from { w_comma(f, w, w_start(f, x)) }
        w_c(w, 32)
        w_decl(f, w, x)
    }
    if n > from { w_c(w, 32) }
    w_inline_shut(f, w, to - 1)
    if n > from && w_last(w) != 32 { w_c(w, 32) }
    w_c(w, 125)
}

// Puts the nodes from `from` on into the order of the source. They are a few runs that are in order already
fn w_sort(f: Front, mut w: Pen, from: int) {
    let n = w.row.n
    while true {
        mut i = from
        mut runs = 0
        while i < n {
            let mid = w_run(f, w, i, n)
            let end = w_run(f, w, mid, n)
            if i == from && mid == n { return }
            mut a = i
            mut b = mid
            while a < mid || b < end {
                mut left = b >= end
                if a < mid && b < end { left = w_start(f, w.row.d[a]) <= w_start(f, w.row.d[b]) }
                if left { ints_push(w.row, w.row.d[a]) ; a += 1 } else { ints_push(w.row, w.row.d[b]) ; b += 1 }
            }
            i = end
            runs += 1
        }
        for j in irange(from, n) { w.row.d[j] = w.row.d[n + j - from] }
        w.row.n = n
        if runs < 2 { return }
    }
}

// End of the part of w.row that begins at i and is in order
fn w_run(f: Front, w: Pen, i: int, n: int) -> int {
    if i >= n { return n }
    mut j = i + 1
    while j < n {
        if w_start(f, w.row.d[j - 1]) > w_start(f, w.row.d[j]) { return j }
        j += 1
    }
    return n
}

fn format_file(mut f: Front, list: int, file: int, mut o: Bytes) -> bool {
    mut w = writer_new()
    return format_text(f, w, list, file, o)
}

// The same with a writer that may have been used before
fn format_text(mut f: Front, mut w: Pen, list: int, file: int, mut o: Bytes) -> bool {
    let at = f.src.starts.d[file]
    let to = file_end(f, file)
    if w_has_errors(f, at, to) { put_slice(o, f.src.text.d, at, to - at) ; return false }
    w.o.n = 0 ; w.row.n = 0 ; w.kept.n = 0 ; w.hole.n = 0
    w.col = 0 ; w.ind = 0 ; w.base = 0 ; w.rest = 0 ; w.bad = 0
    w_comments(f, w, at, to)
    for i in irange(0, list_len(f.ast, list)) {
        let d = list_at(f.ast, list, i)
        mut script = false
        if f.ast.k.d[d] == D_FN() { script = dec_has(f.ast, d, RF_SCRIPT()) }
        if !script { ints_push(w.row, d) ; continue }
        let body = dec(f.ast, d, R_BODY())
        for j in irange(0, list_len(f.ast, f.ast.a.d[body])) { ints_push(w.row, list_at(f.ast, f.ast.a.d[body], j)) }
        if f.ast.b.d[body] != 0 { ints_push(w.row, f.ast.b.d[body]) }
    }
    w_sort(f, w, 0)
    w.rows = w.row.n
    mut q = 0
    while q < w.rows { q = w_row(f, w, q) }
    w_above(f, w, to, b2i(w.o.n == 0))
    if w.o.n > 0 { put(w.o, 10) }
    if w.bad == 1 { put_slice(o, f.src.text.d, at, to - at) ; return false }
    put_slice(o, w.o.d, 0, w.o.n)
    return true
}

// Part q of the file, and behind it the functions that were declared inside of it. Returns the next part
fn w_row(f: Front, mut w: Pen, q: int) -> int {
    let x = w.row.d[q]
    let to = f.ast.to.d[x]
    if f.ast.k.d[x] < P_WILD() { w_next(f, w, w_outer(f, x), b2i(w.o.n == 0)) } else { w_next(f, w, w_start(f, x), b2i(w.o.n == 0)) }
    mut next = q + 1
    // what stands inside is not a part of x any more, with the comments above it
    while next < w.rows {
        let y = w.row.d[next]
        let at = w_start(f, y)
        if at >= to { break }
        mut inside = false
        if w.hole.n > 0 { inside = at < w.hole.d[w.hole.n - 1] }
        if !inside { ints_push(w.hole, w_comments_above(f, at)) ; ints_push(w.hole, f.ast.to.d[y]) }
        next += 1
    }
    if w.hole.n > 0 { w_com_next(f, w) }
    if f.ast.k.d[x] < P_WILD() { w_stmt(f, w, x, 1) } else { w_decl(f, w, x) }
    w.hole.n = 0
    if next == q + 1 { return next }
    // the comment behind x stays with it
    while w.next < w.end { if rows_above(f, w.next) > 0 { break } ; w_gap(f, w) ; w_comment(f, w) }
    let com = w.com
    let end = w.end
    mut r = q + 1
    while r < next {
        let z = w.row.d[r]
        w_comments(f, w, w_comments_above(f, w_start(f, z)), f.ast.to.d[z])
        r = w_row(f, w, r)
    }
    w.com = com
    w.end = end
    w_com_next(f, w)
    return next
}

// The beginning of the comments that stand directly above a declaration, or `at`
fn w_comments_above(f: Front, at: int) -> int {
    mut r = at
    mut i = first_comment(f, at) - 1
    while i >= 0 && rows_above(f, r) == 1 {
        let c = f.src.cs.d[i]
        if w_blanks_back(f, r) > c || rows_above(f, c) == 0 { return r }
        r = c
        i -= 1
    }
    return r
}

fn format_node(mut f: Front, n: int, mut o: Bytes) -> bool {
    let at = f.ast.at.d[n]
    mut w = writer_new()
    mut p = at
    while p > 0 && f.src.text.d[p - 1] != 10 && f.src.text.d[p - 1] != 0 { p -= 1 }
    while f.src.text.d[p + w.ind] == 32 { w.ind += 1 }
    w.base = w.ind
    w.col = at - p
    w_comments(f, w, at, f.ast.to.d[n])
    w_whole(f, w, n, f.ast.k.d[n])
    if w.bad == 1 { put_slice(o, f.src.text.d, at, f.ast.to.d[n] - at) ; return false }
    put_slice(o, w.o.d, 0, w.o.n)
    return true
}
