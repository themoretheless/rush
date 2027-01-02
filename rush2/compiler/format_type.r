// Literals, patterns and types in canonical form: see format.r

// ---- literals ------------------------------------------------------------------------------------------
fn w_leaf(f: Front, mut w: Pen, n: int, k: int) {
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    let a = f.ast.a.d[n]
    if k == N_NAME() { w_name(f, w, a) ; return }
    if k == N_BOOL() { if a == 1 { w_s(w, "true") } else { w_s(w, "false") } ; return }
    if k == N_NONE() { w_s(w, "None") ; return }
    if k == N_UNIT() { w_c(w, 40) ; w_inline_shut(f, w, to - 1) ; w_c(w, 41) ; return }
    if k == N_STR() || k == N_BYTES() { w_text(f, w, n, k) ; return }
    // numbers and characters as the author wrote them
    let c = f.src.text.d[at]
    if at < to && ((c >= 48 && c <= 57) || (c == 39 && k == N_CHAR())) { w_src(f, w, at, to) ; return }
    if k == N_INT() { if f.ast.b.d[n] == 1 { w_s(w, "0x") ; put_hex(w.o, a, 16) ; w.col += 16 } else { w_int(w, a) } ; return }
    if k == N_CHAR() { w_c(w, 39) ; w_escaped(w, a, 39, 0) ; w_c(w, 39) ; return }
    w.bad = 1
    w_src(f, w, at, to)
}

// One character of a literal. quote: the sign that ends it; bytes = 1: of a b"text"
fn w_escaped(mut w: Pen, c: int, quote: int, bytes: int) {
    mut short = 0
    if c == 10 { short = 110 }
    if c == 9 { short = 116 }
    if c == 13 { short = 114 }
    if c == 0 { short = 48 }
    if c == 92 || c == quote { short = c }
    if short != 0 { w_c(w, 92) ; w_c(w, short) ; return }
    if c < 32 || c == 127 || (bytes == 1 && c > 127) {
        w_c(w, 92)
        w_c(w, 120)
        put_hex(w.o, c, 2)
        w.col += 2
        return
    }
    if c > 127 && char_hidden(c) {
        w_c(w, 92)
        w_s(w, "u{")
        mut digits = 2
        while digits < 6 && (c >> (4 * digits)) != 0 { digits += 1 }
        put_hex(w.o, c, digits)
        w.col += digits
        w_c(w, 125)
        return
    }
    put_utf8(w.o, c)
    w.col += 1
    if w.col > w.stop { w.over = 1 }
}

// The bytes of a decoded literal with escapes. braces = 1: a part of an f-text
fn w_literal(d: u8_buf, mut w: Pen, start: int, size: int, bytes: int, braces: int) {
    mut i = 0
    while i < size {
        let c = d[start + i]
        if c < 128 || bytes == 1 {
            if braces == 1 && (c == 123 || c == 125) { w_c(w, c) }
            w_escaped(w, c, 34, bytes)
            i += 1
            continue
        }
        let u = utf8_at(d, start + i, w.size)
        if u < 0 { w_escaped(w, c, 34, 1) } else { w_escaped(w, u, 34, 0) }
        i += max2(w.size.d[0], 1)
    }
}

fn w_text(f: Front, mut w: Pen, n: int, k: int) {
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    if at < to && w_quoted(f, at) {
        if has_row_end(f, at, to) { w_moved(f, w, at, to, w_shift(f, w, at, to)) } else { w_src(f, w, at, to) }
        return
    }
    // 'text' and others
    if k == N_BYTES() { w_c(w, 98) }
    w_c(w, 34)
    w_literal(f.src.lits.d, w, f.ast.a.d[n], f.ast.b.d[n], b2i(k == N_BYTES()), 0)
    w_c(w, 34)
}

// Does a text of this language begin here: "  r"  b"  br"  f"
fn w_quoted(f: Front, at: int) -> bool {
    mut q = at
    while q < at + 2 && (f.src.text.d[q] == 114 || f.src.text.d[q] == 98 || f.src.text.d[q] == 102) { q += 1 }
    return f.src.text.d[q] == 34
}

// A text of several lines whose closing quotes stand alone on their line moves with the code around it: by how many columns.
// The indentation of the quotes is not part of the text, so the text stays the same
fn w_shift(f: Front, w: Pen, at: int, to: int) -> int {
    let shut = to - 3
    mut q = shut
    while q > at && f.src.text.d[q - 1] == 32 { q -= 1 }
    if q <= at || f.src.text.d[shut] != 34 { return 0 }
    if f.src.text.d[q - 1] != 10 { return 0 }
    // the indentation of the line in which it begins
    mut p = at
    while p > 0 && f.src.text.d[p - 1] != 10 && f.src.text.d[p - 1] != 0 { p -= 1 }
    mut old = 0
    while f.src.text.d[p + old] == 32 { old += 1 }
    if f.src.text.d[p + old] == 9 { return 0 }
    mut begins = false
    for i in irange(at, to) {
        let c = f.src.text.d[i]
        if c == 9 && begins { return 0 }
        if c == 10 { begins = true } else { if c != 32 { begins = false } }
    }
    return max2(w.base - old, q - shut)
}

// The source at..to, its lines moved by `shift` columns
fn w_moved(f: Front, mut w: Pen, at: int, to: int, shift: int) {
    mut p = at
    while p < to {
        mut q = p
        while q < to && f.src.text.d[q] != 10 { q += 1 }
        w_src(f, w, p, q)
        if q >= to { return }
        if w.flat == 1 { w.over = 1 ; return }
        put(w.o, 10)
        w.col = 0
        p = q + 1
        mut blanks = 0
        while p < to && f.src.text.d[p] == 32 { p += 1 ; blanks += 1 }
        let ends = p < to && f.src.text.d[p] == 10
        if ends && blanks == 0 { continue }
        for i in irange(0, max2(blanks + shift, 0)) { put(w.o, 32) ; w.col += 1 }
    }
}

// ---- texts with values ------------------------------------------------------------------------------------
fn w_ftext(f: Front, mut w: Pen, n: int) {
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    let list = f.ast.a.d[n]
    if f.src.text.d[at] == 102 && f.src.text.d[at + 1] == 34 {
        // the parts between the values are copied
        mut shift = 0
        if f.src.text.d[at + 2] == 34 && f.src.text.d[at + 3] == 34 { shift = w_shift(f, w, at, to) }
        mut p = at
        for i in irange(0, list_len(f.ast, list)) {
            let x = list_at(f.ast, list, i)
            if f.ast.k.d[x] != N_FMT() { continue }
            w_moved(f, w, p, f.ast.at.d[x], shift)
            w_fvalue(f, w, x)
            p = f.ast.to.d[x]
        }
        w_moved(f, w, p, to, shift)
        return
    }
    w_c(w, 102)
    w_c(w, 34)
    for j in irange(0, list_len(f.ast, list)) {
        let y = list_at(f.ast, list, j)
        if f.ast.k.d[y] == N_FMT() { w_fvalue(f, w, y) } else { w_literal(f.src.lits.d, w, f.ast.a.d[y], f.ast.b.d[y], 0, 1) }
    }
    w_c(w, 34)
}

// {x}, {x:.2}, {x=}. Always on one line, however long it is
fn w_fvalue(f: Front, mut w: Pen, n: int) {
    let x = f.ast.a.d[n]
    let r = f.ast.b.d[n]
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    let outer = w.flat
    if outer == 0 { w_keep(w) ; w.flat = 1 }
    mut echo = 0
    if r != 0 { echo = f.ast.pool.d[r + F_ECHO()] }
    if echo != 0 {
        // the text of the expression is shown, so it stays
        w_moved(f, w, at, echo, 0)
        w_com_skip(f, w, echo)
    } else {
        let head = w.head
        let free = w.free
        let k = f.ast.k.d[x]
        w.head = 0
        w.free = 0
        w_c(w, 123)
        // two braces in a row are one that is shown
        let first = f.ast.k.d[w_first(f, x)]
        if first == N_MAP() || first == N_BLOCK() { w_paren(f, w, x, k) } else {
            if k == N_IF() || k == N_MATCH() || k == N_CONST_IF() { w_kind(f, w, x, k) } else { w_expr(f, w, x, 1) }
        }
        w.head = head
        w.free = free
    }
    // a comment behind the format would be a part of it
    w_inline_shut(f, w, to - 1)
    if r != 0 { w_format(f, w, r) }
    w_c(w, 125)
    if outer == 1 { return }
    w.flat = 0
    if w.over == 1 {
        // comments or several statements inside: as it was
        w.over = 0
        w_back(w)
        w_moved(f, w, at, to, 0)
        w_com_skip(f, w, to)
    }
    w.kept.n -= 5
}

// :[[fill]align][+][#][0][width][,][.precision][kind]
fn w_format(f: Front, mut w: Pen, r: int) {
    let align = f.ast.pool.d[r + F_ALIGN()]
    let kind = f.ast.pool.d[r + F_KIND()]
    let width = f.ast.pool.d[r + F_WIDTH()]
    let digits = f.ast.pool.d[r + F_PREC()]
    mut any = 0
    for i in irange(0, F_SIZE()) { if i != F_ECHO() { any += b2i(f.ast.pool.d[r + i] != 0) } }
    if any == 0 { return }
    w_c(w, 58)
    if align != 0 {
        if f.ast.pool.d[r + F_FILL()] != 0 { put_utf8(w.o, f.ast.pool.d[r + F_FILL()]) ; w.col += 1 }
        put_word(w.o, " < > ^", align)
        w.col += 1
    }
    if f.ast.pool.d[r + F_SIGN()] != 0 { w_c(w, 43) }
    if f.ast.pool.d[r + F_PREFIX()] != 0 { w_c(w, 35) }
    if f.ast.pool.d[r + F_ZERO()] != 0 { w_c(w, 48) }
    if width != 0 { w_format_number(f, w, width) }
    if f.ast.pool.d[r + F_GROUP()] != 0 { w_c(w, f.ast.pool.d[r + F_GROUP()]) }
    if digits != 0 { w_c(w, 46) ; w_format_number(f, w, digits) }
    if kind != 0 { w_c(w, kind) }
}

fn w_format_number(f: Front, mut w: Pen, x: int) {
    if f.ast.k.d[x] == N_NAME() { w_c(w, 123) ; w_name(f, w, f.ast.a.d[x]) ; w_c(w, 125) } else { w_int(w, f.ast.a.d[x]) }
}

// A constant in a pattern; a comment behind its sign moves in front of it
fn w_number(f: Front, mut w: Pen, n: int) {
    if f.ast.k.d[n] == N_UN() { w_inline(f, w, f.ast.at.d[f.ast.b.d[n]]) }
    w_expr(f, w, n, 0)
}

// ---- patterns ------------------------------------------------------------------------------------------------
// open = 1: alternatives A | B may stand here without parentheses
fn w_pattern(f: Front, mut w: Pen, n: int, open: int) {
    if w.over == 1 { return }
    let k = f.ast.k.d[n]
    let a = f.ast.a.d[n]
    let b = f.ast.b.d[n]
    let c = f.ast.c.d[n]
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    if w.next < at { w_inline(f, w, at) }
    if k == P_WILD() { w_c(w, 95) ; return }
    if k == P_BIND() {
        if c == 1 && w.muts == 0 { w_s(w, "mut ") }
        w_name(f, w, a)
        if b != 0 { w_s(w, " @ ") ; w_pattern(f, w, b, 0) }
        return
    }
    if k == P_LIT() { w_number(f, w, a) ; return }
    if k == P_RANGE() {
        if a != 0 { w_number(f, w, a) }
        if b != 0 { if w.next < f.ast.at.d[b] { w_inline(f, w, f.ast.at.d[b]) } }
        w_s(w, "..")
        if c == 1 { w_c(w, 61) }
        if b != 0 { w_number(f, w, b) }
        return
    }
    if k == P_CTOR() {
        if a == 0 { w_parts(f, w, b, 0, 0 - 1, c, 123, to - 1) ; return }
        w_expr(f, w, a, 0)
        if b != 0 || c == 1 || f.ast.k.d[a] == N_NAME() { w_parts(f, w, b, 0, 0 - 1, c, 40, to - 1) }
        return
    }
    if k == P_TUPLE() { w_list(f, w, a, 40, to - 1, 0) ; return }
    if k == P_RUN() { w_parts(f, w, a, b, f.ast.d.d[n], c, 91, to - 1) ; return }
    if k == P_OR() { w_choices(f, w, a, open) ; return }
    w.bad = 1
    w_src(f, w, at, to)
}

// A | B | C, one on each line when they need several
fn w_choices(f: Front, mut w: Pen, list: int, open: int) {
    let ind = w.ind
    let deep = w.base + 4
    if open == 0 { w_c(w, 40) }
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        if i > 0 {
            w_s(w, " |")
            mut same = w.flat == 1
            if !same && w.next >= f.ast.at.d[x] {
                w_begin(w)
                w_c(w, 32)
                w_pattern(f, w, x, 0)
                if w_done(w) { continue }
            }
            if same { w_c(w, 32) } else { w.ind = deep ; w_go_on(f, w, f.ast.at.d[x]) ; w.ind = ind }
        }
        w_pattern(f, w, x, 0)
    }
    if open == 0 { w_c(w, 41) }
}

// The parts of Some(x), Circle(r: 0.0, ..) and [first, ..rest, last]. rest: name behind the dots, 0 for none, -1 when they stand at the end
fn w_parts(f: Front, mut w: Pen, list: int, behind: int, rest: int, dots: int, open: int, shut: int) {
    w_c(w, open)
    let n = list_len(f.ast, list)
    if open == 123 && n + dots > 0 { w_c(w, 32) }
    for i in irange(0, n) {
        let x = list_at(f.ast, list, i)
        if i > 0 { w_s(w, ", ") }
        w_part_pattern(f, w, x)
    }
    if dots == 1 {
        if n > 0 { w_s(w, ", ") }
        w_s(w, "..")
        if rest > 0 { w_name(f, w, rest) }
        for j in irange(0, list_len(f.ast, behind)) { w_s(w, ", ") ; w_part_pattern(f, w, list_at(f.ast, behind, j)) }
    }
    w_inline_shut(f, w, shut)
    if open == 123 && n + dots > 0 { w_c(w, 32) }
    w_c(w, w_closer(open))
}

// ..5 would be read as the rest
fn w_part_pattern(f: Front, mut w: Pen, n: int) {
    mut x = n
    if f.ast.k.d[n] == N_ARG() {
        x = f.ast.a.d[n]
        if w.next < f.ast.at.d[n] { w_inline(f, w, f.ast.at.d[n]) }
        if f.ast.d.d[n] == 2 { w_pattern(f, w, x, 1) ; return }
        if f.ast.d.d[n] == 1 { w_name(f, w, f.ast.b.d[n]) ; w_c(w, 58) ; return }
        if f.ast.b.d[n] != 0 { w_name(f, w, f.ast.b.d[n]) ; w_s(w, ": ") }
    }
    mut first = x
    if f.ast.k.d[x] == P_OR() { first = list_at(f.ast, f.ast.a.d[x], 0) }
    if f.ast.k.d[first] == P_RANGE() && f.ast.a.d[first] == 0 && f.ast.c.d[first] == 0 {
        w_c(w, 40)
        w_pattern(f, w, x, 1)
        w_c(w, 41)
        return
    }
    w_pattern(f, w, x, 1)
}

// ---- types -----------------------------------------------------------------------------------------------------
// Does the type end with a function type? What follows would belong to its result
fn w_ends_fn(f: Front, n: int) -> bool {
    mut x = n
    while f.ast.k.d[x] == Y_MUT() || f.ast.k.d[x] == Y_DYN() { x = f.ast.a.d[x] }
    return f.ast.k.d[x] == Y_FN()
}

// need: 0 any type, 1 in front of ? and !, 2 behind mut and dyn, between + and as a bound
fn w_type(f: Front, mut w: Pen, n: int, need: int) {
    if w.over == 1 { return }
    let k = f.ast.k.d[n]
    let a = f.ast.a.d[n]
    let b = f.ast.b.d[n]
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    if k < Y_NAME() { w_expr(f, w, n, 10) ; return }
    if w.next < at { w_inline(f, w, at) }
    if (k == Y_RES() && need > 0) || (k == Y_OPT() && need > 1) || (need == 1 && w_ends_fn(f, n)) {
        w_c(w, 40)
        w_type(f, w, n, 0)
        w_c(w, 41)
        return
    }
    if k == Y_NAME() {
        w_expr(f, w, a, 0)
        if b != 0 { w_type_args(f, w, b, to - 1) }
        return
    }
    if k == Y_RUN() { w_c(w, 91) ; w_type(f, w, a, 0) ; w_inline_shut(f, w, to - 1) ; w_c(w, 93) ; return }
    if k == Y_ARR() { w_c(w, 91) ; w_type(f, w, a, 0) ; w_s(w, "; ") ; w_inner(f, w, b, 1) ; w_inline_shut(f, w, to - 1) ; w_c(w, 93) ; return }
    if k == Y_TUPLE() { w_types(f, w, a, 40, to - 1) ; return }
    if k == Y_OPT() { w_type(f, w, a, 1) ; w_c(w, 63) ; return }
    if k == Y_RES() {
        w_type(f, w, a, 1)
        w_error_type(f, w, b)
        return
    }
    if k == Y_FN() {
        if f.ast.c.d[n] == 1 { w_s(w, "dyn ") }
        w_s(w, "fn")
        // the bracket behind the last parameter
        mut q = at
        if a != 0 { q = f.ast.to.d[list_at(f.ast, a, list_len(f.ast, a) - 1)] }
        w_types(f, w, a, 40, w_find(f, q, to, 41))
        if b != 0 { w_result(f, w, b) }
        return
    }
    if k == Y_DYN() { w_s(w, "dyn ") ; w_type(f, w, a, 2) ; return }
    if k == Y_MUT() { w_s(w, "mut ") ; w_type(f, w, a, 2) ; return }
    if k == Y_SELF() { w_s(w, "Self") ; return }
    if k == Y_ANY() { w_c(w, 95) ; return }
    if k == Y_DIMS() { w_types(f, w, a, 91, to - 1) ; return }
    w.bad = 1
    w_src(f, w, at, to)
}

// The error stands on the line of the !
fn w_error_type(f: Front, mut w: Pen, e: int) {
    if e != 0 { if w.next < f.ast.at.d[e] { w_inline(f, w, f.ast.at.d[e]) } }
    w_blank(w)
    w_c(w, 33)
    if e != 0 { w_c(w, 32) ; w_type(f, w, e, 1) }
}

//  -> T   or   ! E   behind the parameters
fn w_result(f: Front, mut w: Pen, ty: int) {
    if f.ast.k.d[ty] == Y_RES() {
        let v = f.ast.a.d[ty]
        if f.ast.k.d[v] == Y_TUPLE() && f.ast.a.d[v] == 0 { w_error_type(f, w, f.ast.b.d[ty]) ; return }
    }
    w_s(w, " -> ")
    w_type(f, w, ty, 0)
}

fn w_type_args(f: Front, mut w: Pen, list: int, shut: int) { w_types(f, w, list, 60, shut) }

fn w_types(f: Front, mut w: Pen, list: int, open: int, shut: int) {
    w_c(w, open)
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        if i > 0 { w_s(w, ", ") }
        if f.ast.k.d[x] < Y_NAME() && open == 91 { w_inner(f, w, x, 1) } else { w_type(f, w, x, 0) }
    }
    w_inline_shut(f, w, shut)
    w_c(w, w_closer(open))
}
