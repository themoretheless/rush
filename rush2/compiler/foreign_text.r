// Texts of other languages: println!("{} {x:.2}", a), format!, panic!, assert!, vec!, matches!, print(a, b)

// name!( … ): the sign ! is in hand, the name stands before it
fn foreign_macro(mut f: Front, mut p: Parser, id: int, at: int) -> int {
    let name = p.pos - 1
    let errors = f.dg.errors.n
    p_next(f, p)
    if id == FW_VEC() && p.k == PU_LBRK() {
        foreign_swap(f, p, 1507, at, p_at(f, p), "", "`vec![1, 2]` is written `[1, 2]`")
        return p_array(f, p)
    }
    if id == FW_MATCHES() && p.k == PU_LPAR() { return foreign_matches(f, p, at) }
    let known = id == NM_PRINT() || id == NM_EPRINT() || id == NM_PANIC() || id == NM_TODO() || id == NM_UNREACHABLE() || id == NM_ASSERT() || id == NM_WRITE()
    if !known && (id < FW_PRINTLN() || id > FW_UNIMPLEMENTED() || id == FW_PRINTF() || id == FW_VEC()) {
        let d = p_err(f, p, 140, at, f.src.te.d[name + 1])
        if d >= 0 {
            say(f, "there are no macros: a function is called without `!`")
            fix(f, d, f.src.te.d[name], f.src.te.d[name + 1], 0)
        }
        return node3(f.ast, N_NAME(), at, f.src.te.d[name], id, 0, 0)
    }
    let list = p_args(f, p)
    let to = p_to(f, p)
    let x = foreign_macro_value(f, p, id, list, at)
    if x == 0 || f.dg.errors.n > errors { return node(f.ast, N_ERROR(), at, to) }
    let base = p.fo.ed.n
    ed_node(p, at, p_to(f, p), x)
    foreign_tell(f, p, base, 1507, at, f.src.te.d[name + 1], foreign_macro_text(id))
    if f.ast.k.d[x] == N_ASSERT() && f.src.ts.d[p.stat] != at {
        let from = p.work.n
        p_push(p, x)
        return node3(f.ast, N_BLOCK(), at, to, p_list(f, p, from), 0, 0)
    }
    return x
}

fn foreign_macro_text(id: int) -> str {
    if id == FW_FORMAT() { return "`format!(…)` is written as an f-text: `f~{a} {b}~`" }
    if id == NM_ASSERT() || (id >= FW_ASSERT_EQ() && id <= FW_DEBUG_ASSERT_NE()) { return "`assert!(c)` and `assert_eq!(a, b)` are written `assert c` and `assert a == b`" }
    if id == NM_WRITE() || id == FW_WRITELN() { return "`write!(f, …)` is written `f.write(f~…~)`" }
    if id == NM_PANIC() || id == NM_TODO() || id == NM_UNREACHABLE() || id == FW_UNIMPLEMENTED() { return "`panic!(…)` and `todo!()` are functions: `panic(~…~)`, `todo()`" }
    return "`println!(…)` is written `print(f~{a} {b}~)`"
}

fn foreign_macro_value(mut f: Front, mut p: Parser, id: int, list: int, at: int) -> int {
    let n = list_len(f.ast, list)
    let to = p_to(f, p)
    if id == NM_ASSERT() || id == FW_DEBUG_ASSERT() {
        if n == 0 { return foreign_too_few(f, p, at) }
        let c = f.ast.a.d[list_at(f.ast, list, 0)]
        return node3(f.ast, N_ASSERT(), at, to, c, foreign_text(f, p, list, 1, 0, at), 0)
    }
    if id >= FW_ASSERT_EQ() && id <= FW_DEBUG_ASSERT_NE() {
        if n < 2 { return foreign_too_few(f, p, at) }
        mut op = OP_EQ()
        if id == FW_ASSERT_NE() || id == FW_DEBUG_ASSERT_NE() { op = OP_NE() }
        let a = f.ast.a.d[list_at(f.ast, list, 0)]
        let b = f.ast.a.d[list_at(f.ast, list, 1)]
        let c2 = node3(f.ast, N_BIN(), f.ast.at.d[a], f.ast.to.d[b], op, a, b)
        return node3(f.ast, N_ASSERT(), at, to, c2, foreign_text(f, p, list, 2, 0, at), 0)
    }
    if id == FW_FORMAT() {
        if n == 0 { return foreign_too_few(f, p, at) }
        return foreign_text(f, p, list, 0, 0, at)
    }
    if id == NM_WRITE() || id == FW_WRITELN() {
        if n < 1 { return foreign_too_few(f, p, at) }
        mut name = NM_WRITE()
        if id == FW_WRITELN() { name = FW_WRITELN() }
        // nothing can fail here
        if p.k == PU_QUEST() && p_glued(f, p) { p_next(f, p) }
        let y = foreign_method(f, p, f.ast.a.d[list_at(f.ast, list, 0)], name, foreign_text(f, p, list, 1, 0, at))
        f.ast.at.d[y] = at
        f.ast.to.d[y] = p_to(f, p)
        return y
    }
    mut call = NM_PRINT()
    if id == NM_EPRINT() || id == FW_EPRINTLN() { call = NM_EPRINT() }
    if id == NM_PANIC() || id == NM_TODO() || id == NM_UNREACHABLE() { call = id }
    if id == FW_UNIMPLEMENTED() { call = NM_TODO() }
    let from = p.work.n
    mut text = foreign_text(f, p, list, 0, b2i(call == NM_PRINT() || call == NM_EPRINT()), at)
    if text == 0 && (call == NM_PRINT() || call == NM_EPRINT() || call == NM_PANIC()) {
        let lit = lit_begin(f)
        if call == NM_PANIC() { put_str(f.src.lits, "explicit panic") }
        lit_end(f, lit)
        text = node3(f.ast, N_STR(), at, at, f.src.ls.d[lit], f.src.ln.d[lit], 0)
    }
    if text != 0 { p_push(p, node3(f.ast, N_ARG(), f.ast.at.d[text], f.ast.to.d[text], text, 0, 0)) }
    if id == NM_PRINT() || id == NM_EPRINT() {
        // print! ends no line
        let none = lit_begin(f)
        lit_end(f, none)
        p_push(p, node3(f.ast, N_ARG(), to, to, node3(f.ast, N_STR(), to, to, f.src.ls.d[none], 0, 0), name_of_str(f.nm, "end"), 0))
    }
    let args = p_list(f, p, from)
    return node3(f.ast, N_CALL(), at, to, node3(f.ast, N_NAME(), at, at, call, 0, 0), args, 0)
}

fn foreign_too_few(mut f: Front, mut p: Parser, at: int) -> int {
    let d = err(f, 141, at, p_to(f, p))
    say(f, "a value is missing between the parentheses")
    fix(f, d, p_to(f, p) - 1, p_to(f, p) - 1, 0)
    say(f, "?")
    return 0
}

// matches!(x, P) is x is P
fn foreign_matches(mut f: Front, mut p: Parser, at: int) -> int {
    let errors = f.dg.errors.n
    p_enter(f, p)
    let x = p_expr(f, p)
    p_want(f, p, PU_COMMA())
    let pat = p_pattern_any(f, p)
    if p.pos < p.stop { p_list_junk(f, p) }
    p_leave(f, p)
    let y = node3(f.ast, N_IS(), at, p_to(f, p), x, pat, 0)
    if f.dg.errors.n > errors { return y }
    let base = p.fo.ed.n
    // behind a sign or in front of a point the test needs parentheses
    mut q = at
    while q > 0 && f.src.text.d[q - 1] == 32 { q -= 1 }
    let wraps = f.src.text.d[max2(q - 1, 0)] == 33 || p.k == PU_DOT() || p.k == PU_QUEST()
    if wraps { ed(p, at, at, "(") }
    ed_node(p, at, p_to(f, p), y)
    if wraps { ed(p, p_to(f, p), p_to(f, p), ")") }
    foreign_tell(f, p, base, 1507, at, p_to(f, p), "`matches!(x, P)` is written `x is P`")
    return y
}

// ---- texts with places ------------------------------------------------------------------------------------------------------------
// The value of the arguments from number `first` on: a text with places and what stands in them, as an f-text; 0 = no arguments.
// plain = 1: one value alone may stay as it is; at: where the whole form begins, whose place the text takes
fn foreign_text(mut f: Front, mut p: Parser, list: int, first: int, plain: int, at: int) -> int {
    let n = list_len(f.ast, list)
    if first >= n { return 0 }
    let t = f.ast.a.d[list_at(f.ast, list, first)]
    if f.ast.k.d[t] != N_STR() || f.ast.to.d[t] == f.ast.at.d[t] {
        if n == first + 1 { return t }
        return foreign_joined(f, p, list, first, 0, at)
    }
    let s = f.ast.a.d[t]
    let size = f.ast.b.d[t]
    let from = p.work.n
    let errors = f.dg.errors.n
    mut i = 0
    mut next = first + 1
    mut doubled = false
    mut places = 0
    // the places in the source: escapes may make it longer than the text
    mut q = f.ast.at.d[t] + 1
    mut lit = lit_begin(f)
    while i < size {
        let c = f.src.lits.d[s + i]
        i += 1
        if (c == 123 || c == 125) && i < size { if f.src.lits.d[s + i] == c { put(f.src.lits, c) ; i += 1 ; doubled = true ; continue } }
        if c != 123 { put(f.src.lits, c) ; continue }
        lit_end(f, lit)
        if f.src.ln.d[lit] > 0 { foreign_piece(f, p, lit, t) }
        q = foreign_place(f, q, f.ast.to.d[t], b2i(f.src.text.d[f.ast.at.d[t]] == 114))
        let start = q + 1
        mut end = start
        while end < f.ast.to.d[t] && f.src.text.d[end] != 125 { end += 1 }
        q = end + 1
        while i < size && f.src.lits.d[s + i] != 125 { i += 1 }
        i += 1
        places += 1
        let x = foreign_place_value(f, p, list, first, next, start, end)
        if x == 0 { foreign_place_empty(f, p, start, end, n - first - 1) } else { p_push(p, x) ; if f.ast.d.d[x] == 1 { next += 1 } ; f.ast.d.d[x] = 0 }
        lit = lit_begin(f)
    }
    lit_end(f, lit)
    if f.dg.errors.n > errors { p.work.n = from ; return t }
    if places == 0 {
        p.work.n = from
        if n > first + 1 { return foreign_joined(f, p, list, first, 0, at) }
        if !doubled { return t }
        return node3(f.ast, N_STR(), f.ast.at.d[t], f.ast.at.d[t], f.src.ls.d[lit], f.src.ln.d[lit], 0)
    }
    if f.src.ln.d[lit] > 0 { foreign_piece(f, p, lit, t) }
    if plain == 1 && p.work.n == from + 1 && f.ast.b.d[p.work.d[from]] == 0 {
        p.work.n = from
        return f.ast.a.d[p.work.d[from]]
    }
    return node3(f.ast, N_FSTR(), at, p_to(f, p), p_list(f, p, from), 0, 0)
}

fn foreign_piece(mut f: Front, mut p: Parser, lit: int, t: int) {
    let at = f.ast.at.d[t]
    p_push(p, node3(f.ast, N_STR(), at, at, f.src.ls.d[lit], f.src.ln.d[lit], 0))
}

// The next { that opens a place in the source of a text; {{ and \u{…} do not
fn foreign_place(f: Front, from: int, end: int, raw: int) -> int {
    mut q = from
    while q < end {
        let c = f.src.text.d[q]
        if c == 92 && raw == 0 {
            q += 1
            if f.src.text.d[q] == 117 { while q < end && f.src.text.d[q] != 125 { q += 1 } }
        } else { if c == 123 { if f.src.text.d[q + 1] != 123 { return q } ; q += 1 } }
        q += 1
    }
    return end
}

// What stands in the place start..end of the source: {}, {0}, {name}, with a format behind a colon. As an N_FMT whose d says 1 when it
// took the next argument; 0 = there is no such argument
fn foreign_place_value(mut f: Front, mut p: Parser, list: int, first: int, next: int, start: int, end: int) -> int {
    let n = list_len(f.ast, list)
    mut q = start
    mut number = 0
    mut digits = true
    while q < end && f.src.text.d[q] != 58 {
        let c = f.src.text.d[q]
        if byte_is_digit(c) { number = min2(number * 10 + c - 48, 10000) } else { digits = false }
        q += 1
    }
    mut v = 0
    mut takes = 0
    if q == start {
        if next < n { v = f.ast.a.d[list_at(f.ast, list, next)] ; takes = 1 }
    } else {
        if digits { if first + 1 + number < n { v = f.ast.a.d[list_at(f.ast, list, first + 1 + number)] } } else {
            if !p_one_word(f, start, q) { return 0 }
            let id = name_of(f.nm, f.src.text.d, start, q - start)
            for i in irange(first + 1, n) { let a = list_at(f.ast, list, i) ; if f.ast.b.d[a] == id { v = f.ast.a.d[a] } }
            if v == 0 { v = node3(f.ast, N_NAME(), start, q, id, 0, 0) }
        }
    }
    if v == 0 { return 0 }
    mut r = 0
    if q + 1 < end { r = p_format_at(f, p, q + 1, end) }
    let x = node3(f.ast, N_FMT(), f.ast.at.d[v], f.ast.to.d[v], v, r, 0)
    f.ast.d.d[x] = takes
    return x
}

fn foreign_place_empty(mut f: Front, mut p: Parser, start: int, end: int, count: int) {
    let d = err(f, 141, start - 1, end + 1)
    say(f, "nothing is given for this place of the text; ")
    say_int(f, count)
    say(f, " values stand behind it")
    why(f, d, start - 1)
    say_tilde(f, "values stand in the text itself: `print(f~{name}: {n + 1}~)`; a brace is written `{{`")
    fix(f, d, start, end, 0)
    say(f, "?")
}

// Several values with a blank between them, as print writes them in other languages. sep: a literal to stand there, or 0
fn foreign_joined(mut f: Front, mut p: Parser, list: int, first: int, sep: int, at: int) -> int {
    let from = p.work.n
    let blank = lit_begin(f)
    if sep == 0 { put(f.src.lits, 32) }
    lit_end(f, blank)
    mut seen = 0
    for i in irange(first, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        if f.ast.b.d[a] != 0 { continue }
        let v = f.ast.a.d[a]
        let k = f.ast.k.d[v]
        if seen > 0 { if sep == 0 { p_push(p, node3(f.ast, N_STR(), at, at, f.src.ls.d[blank], 1, 0)) } else { p_push(p, node3(f.ast, N_STR(), at, at, f.ast.a.d[sep], f.ast.b.d[sep], 0)) } }
        seen += 1
        if k == N_STR() { p_push(p, node3(f.ast, N_STR(), at, at, f.ast.a.d[v], f.ast.b.d[v], 0)) } else {
            if k == N_FSTR() {
                let parts = f.ast.a.d[v]
                for j in irange(0, list_len(f.ast, parts)) {
                    let x = list_at(f.ast, parts, j)
                    if f.ast.k.d[x] == N_STR() { p_push(p, node3(f.ast, N_STR(), at, at, f.ast.a.d[x], f.ast.b.d[x], 0)) } else { p_push(p, x) }
                }
            } else { p_push(p, node3(f.ast, N_FMT(), f.ast.at.d[v], f.ast.to.d[v], v, 0, 0)) }
        }
    }
    return node3(f.ast, N_FSTR(), at, p_to(f, p), p_list(f, p, from), 0, 0)
}

// print(a, b), print(a, b, sep=", "): several values become one text. x: the call that was just read
fn foreign_print(mut f: Front, mut p: Parser, x: int) -> int {
    let list = f.ast.b.d[x]
    let n = list_len(f.ast, list)
    let name = f.ast.a.d[f.ast.a.d[x]]
    if n < 2 || p.fo.mine.d[name] == 1 { return x }
    mut plain = 0
    mut sep = 0
    let from = p.work.n
    p_push(p, 0)
    for i in irange(0, n) {
        let a = list_at(f.ast, list, i)
        let id = f.ast.b.d[a]
        if id == 0 && f.ast.c.d[a] == 0 { plain += 1 ; if f.ast.k.d[f.ast.a.d[a]] == N_ERROR() { p.work.n = from ; return x } ; continue }
        if name_is(f.nm, id, "sep") && f.ast.k.d[f.ast.a.d[a]] == N_STR() { sep = f.ast.a.d[a] } else { p_push(p, a) }
    }
    if plain == 0 || (plain == 1 && sep == 0) { p.work.n = from ; return x }
    let at = f.ast.at.d[x]
    let v = foreign_joined(f, p, list, 0, sep, at)
    p.work.d[from] = node3(f.ast, N_ARG(), f.ast.at.d[v], f.ast.to.d[v], v, 0, 0)
    let args = p_list(f, p, from)
    let y = node3(f.ast, N_CALL(), at, f.ast.to.d[x], f.ast.a.d[x], args, 0)
    let base = p.fo.ed.n
    ed_node(p, at, f.ast.to.d[x], y)
    foreign_tell(f, p, base, 1535, at, f.ast.to.d[x], "`print(a, b)` is written `print(f~{a} {b}~)`")
    return y
}

// {x:.2f}, {n:5d}: the letter says nothing. q: where the format is not known any more
fn foreign_format(mut f: Front, mut p: Parser, q: int, end: int, r: int) -> int {
    let c = f.src.text.d[q]
    if q + 1 != end || (c != 102 && c != 100 && c != 115) { return q }
    foreign_swap(f, p, 1536, q, end, "", "a format needs no letter for the type: `{x:.2}`")
    return end
}
