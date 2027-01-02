// Spellings of other languages in expressions: S { a: 1 }, &x, x as T, a::b, x++, c ? a : b, a if c else b, x => e, and or not, x in xs

// ---- in front of a value -------------------------------------------------------------------------------------------------------
fn foreign_prefix(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let k = p.k
    let i = p.pos
    p_next(f, p)
    if k == PU_INC() || k == PU_DEC() {
        let x = p_unary(f, p)
        return foreign_plus_plus(f, p, x, at, i, k)
    }
    let base = p.fo.ed.n
    if k == PU_ADD() {
        ed_cut(f, p, i, p.pos)
        foreign_tell(f, p, base, 1556, at, at + 1, "`+` in front of a value does nothing")
        return p_unary(f, p)
    }
    // &x &mut x &'a x && x *x **x
    if p.k == TK_LIFE() { p_next(f, p) }
    ed_cut(f, p, i, p.pos)
    foreign_tell(f, p, base, 1505, at, f.src.te.d[i], "`&x` and `*x` are written `x`; `mut x` lets a function change x")
    return p_unary(f, p)
}

// Is the form that began at this position a statement of its own, and does it end here?
fn foreign_alone(f: Front, p: Parser, at: int) -> bool {
    if f.src.ts.d[p.stat] != at { return false }
    return p.pos >= p.stop || p.k == PU_SEMI() || p.k == PU_COMMA() || f.src.tnl.d[p.pos] == 1
}

// x++, --x: the sign is token i, the token in hand stands behind the form
fn foreign_plus_plus(mut f: Front, mut p: Parser, x: int, at: int, i: int, k: int) -> int {
    let to = p_to(f, p)
    let before = f.src.ts.d[i] == at
    let one = node3(f.ast, N_INT(), to, to, 1, 0, 0)
    mut op = OP_ADD()
    if k == PU_DEC() { op = OP_SUB() }
    if foreign_alone(f, p, at) {
        let base = p.fo.ed.n
        if before { ed(p, at, f.ast.at.d[x], "") } else { ed(p, f.src.te.d[i - 1], f.src.te.d[i], "") }
        if before { ed(p, to, to, "") }
        if k == PU_DEC() { ed_put(p, " -= 1") } else { ed_put(p, " += 1") }
        foreign_tell(f, p, base, 1513, at, to, "`x++` is written `x += 1`")
        return node3(f.ast, N_ASSIGN(), at, to, x, op, one)
    }
    let d = p_err(f, p, 135, at, to)
    if d >= 0 {
        say(f, "`++` and `--` are statements of their own here: `x += 1` has no value")
        // the statement above or below, not in the head of a loop
        let first = f.src.ts.d[p.stat]
        mut last = p.pos
        while f.src.tnl.d[last] == 0 && last < p.end { last += 1 }
        let q = f.src.te.d[last - 1]
        if (p.mode & 2) == 0 && has_text(f, p.stat) {
            if before { fix(f, d, first, first, 0) } else { fix(f, d, f.src.te.d[i - 1], f.src.te.d[i], 0) ; fix_also(f, q, q) ; foreign_new_line(f, p) }
            say_source(f, f.ast.at.d[x], f.ast.to.d[x])
            if k == PU_DEC() { say(f, " -= 1") } else { say(f, " += 1") }
            if before { foreign_new_line(f, p) ; fix_also(f, at, f.ast.at.d[x]) }
        } else { fix(f, d, at, to, 0) ; say_source(f, f.ast.at.d[x], f.ast.to.d[x]) }
    }
    return x
}

// A line end and the indentation of the present statement, into the text of a message
fn foreign_new_line(mut f: Front, p: Parser) {
    put(f.dg.text, 10)
    for i in irange(0, p_column(f, p.stat)) { put(f.dg.text, 32) }
}

// x as f32 means f32(x). at: where the operand begins, its parentheses included; word: the position of `as`
fn foreign_cast(mut f: Front, mut p: Parser, a: int, ty: int, at: int, word: int) -> int {
    let y = f.ast.k.d[ty]
    mut what = 0
    mut id = 0
    if y == Y_NAME() {
        what = f.ast.a.d[ty]
        id = path_last(f, what)
        if f.ast.b.d[ty] != 0 { what = node3(f.ast, N_INST(), f.ast.at.d[ty], f.ast.to.d[ty], what, f.ast.b.d[ty], 0) }
    }
    if what == 0 {
        let d = p_err(f, p, 128, word, f.ast.to.d[ty])
        if d >= 0 {
            say(f, "a value becomes another type by a call: `f32(x)`, `int(x)`")
            fix(f, d, f.ast.to.d[a], f.ast.to.d[ty], 0)
        }
        return a
    }
    let to = p_to(f, p)
    let from = p.work.n
    p_push(p, node3(f.ast, N_ARG(), f.ast.at.d[a], f.ast.to.d[a], a, 0, 0))
    let x = node3(f.ast, N_CALL(), at, to, what, p_list(f, p, from), 0)
    // an integer that may lose its upper digits: the checker chooses between u8(x), u8.wrapping(x) and u8.saturating(x)
    if id >= NM_I8() && id <= NM_U64() && f.ast.k.d[a] != N_INT() { f.ast.c.d[x] = 2 ; return x }
    let base = p.fo.ed.n
    let wraps = f.ast.at.d[a] > at && f.src.text.d[at] == 40 && f.src.text.d[f.ast.at.d[a] - 1] == 40
    mut end = word
    while end > at && f.src.text.d[end - 1] <= 32 { end -= 1 }
    ed(p, at, at, "")
    if id == FW_I64() || id == FW_USIZE() || id == FW_ISIZE() { ed_put(p, "int") ; let whole1 = node3(f.ast, N_NAME(), f.ast.at.d[ty], f.ast.to.d[ty], NM_INT(), 0, 0) ; f.ast.a.d[x] = whole1 } else { ed_source(f, p, f.ast.at.d[ty], f.ast.to.d[ty]) }
    if wraps { ed(p, end, to, "") } else { ed_put(p, "(") ; ed(p, end, to, ")") }
    foreign_tell(f, p, base, 1521, word, to, "`x as T` is written `T(x)`")
    return x
}

// ---- behind a value --------------------------------------------------------------------------------------------------------------
// 0 when the token in hand does not belong to x
fn foreign_postfix(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    let k = p.k
    if k == PU_COLON2() { return foreign_colons(f, p, x, at) }
    if k == PU_LBRC() {
        if (p.mode & 2) != 0 || !foreign_fields_here(f, p, x) { return 0 }
        return foreign_fields(f, p, x, at)
    }
    if k == PU_INC() || k == PU_DEC() {
        let i = p.pos
        if !p_glued(f, p) && p.sta.d[p_peek(f, p, 1)] > 0 && f.src.tnl.d[i + 1] == 0 { return 0 }
        p_next(f, p)
        return foreign_plus_plus(f, p, x, at, i, k)
    }
    if k == PU_BANG() && p_glued(f, p) {
        // x! x!!
        let i2 = p.pos
        p_next(f, p)
        // {x!r} of Python
        if p.k == TK_NAME() && p_glued(f, p) && p.pos + 1 == p.stop && f.src.tk.d[p.stop] == TK_FEND() {
            let word = f.src.te.d[p.pos] - f.src.ts.d[p.pos]
            let c = f.src.text.d[p_at(f, p)]
            if word == 1 && (c == 114 || c == 115) {
                p_next(f, p)
                if c == 114 { foreign_swap(f, p, 1536, f.src.ts.d[i2], p_to(f, p), ":?", "`{x!r}` is written `{x:?}`") } else { foreign_swap(f, p, 1536, f.src.ts.d[i2], p_to(f, p), "", "`{x!s}` is written `{x}`") }
                return x
            }
        }
        if p.k == PU_BANG() && p_glued(f, p) { p_next(f, p) }
        let base = p.fo.ed.n
        ed(p, f.src.ts.d[i2], p_to(f, p), ".unwrap()")
        foreign_tell(f, p, base, 1529, f.src.ts.d[i2], p_to(f, p), "`x!` is written `x.unwrap()`; `x?` hands a missing value to the caller, `x ?? y` puts another one in its place")
        let g = node3(f.ast, N_FIELD(), at, p_to(f, p), x, NM_UNWRAP(), 0)
        return node3(f.ast, N_CALL(), at, p_to(f, p), g, 0, 0)
    }
    if k == PU_ARROW() && p_peek(f, p, 1) == TK_NAME() && p_glued(f, p) {
        // p->x
        foreign_swap(f, p, 1557, p_at(f, p), f.src.te.d[p.pos], ".", "`p->x` is written `p.x`")
        return p_member(f, p, x, at)
    }
    return 0
}

// a::b, a::<T>
fn foreign_colons(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    let i = p.pos
    if p_peek(f, p, 1) == PU_LT() {
        foreign_swap(f, p, 1541, f.src.ts.d[i], f.src.ts.d[i + 1], "", "`f::<T>(x)` is written `f<T>(x)`")
        p_next(f, p)
        let types = p_type_args(f, p)
        return node3(f.ast, N_INST(), at, p_to(f, p), x, types, 0)
    }
    foreign_dots(f, p)
    return p_member(f, p, x, at)
}

// `::` in hand is a point
fn foreign_dots(mut f: Front, mut p: Parser) {
    foreign_swap(f, p, 1506, p_at(f, p), f.src.te.d[p.pos], ".", "`a::b` is written `a.b`")
}

// Does the brace in hand hold the parts of the structure x?
fn foreign_fields_here(f: Front, p: Parser, x: int) -> bool {
    if f.src.tnl.d[p.pos] == 1 && (p.mode & 1) == 0 { return false }
    let k = f.ast.k.d[x]
    if k != N_NAME() && k != N_FIELD() && k != N_INST() { return false }
    if f.ast.to.d[x] != f.src.te.d[p.pos - 1] || !has_text(f, p.pos) || !has_text(f, p_mate(p)) { return false }
    mut y = x
    if k == N_INST() { y = f.ast.a.d[x] }
    let id = path_last(f, y)
    if id == 0 { return false }
    if name_is_upper(f, id) { return true }
    return p_is_word(p_peek(f, p, 1)) && p_peek(f, p, 2) == PU_COLON() && f.src.tk.d[p.pos + 1] != TK_END()
}

// S { a: 1, b, ..old } as S(..old, a: 1, b: b)
fn foreign_fields(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    let open = p.pos
    let end = p_mate(p)
    let base = p.fo.ed.n
    let from = p.work.n
    ed_open(f, p, open, "(")
    p_push(p, 0)
    mut spread = 0
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        if p.k == TK_DOC() { p_loose(f, p) ; continue }
        if p.k == PU_DOT2() || p.k == PU_DOT3() { spread = foreign_spread(f, p, x, open) } else { p_push(p, foreign_field(f, p)) }
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    foreign_shut_list(f, p, end)
    foreign_tell(f, p, base, 1508, f.src.ts.d[open], f.src.te.d[open], "a value of a structure is written like a call: `S(a: 1, b: b)`")
    p.work.d[from] = spread
    mut list = 0
    if spread != 0 { list = p_list(f, p, from) } else { list = p_list(f, p, from + 1) ; p.work.n = from }
    return node3(f.ast, N_CALL(), at, p_to(f, p), x, list, 0)
}

// The closing brace becomes a parenthesis; a comma in front of it goes when both stand in one line
fn foreign_shut_list(f: Front, mut p: Parser, end: int) {
    let last = f.src.tk.d[end - 1]
    if last == PU_COMMA() && f.src.tnl.d[end] == 0 { ed(p, f.src.ts.d[end - 1], f.src.te.d[end], ")") } else {
        let n = p.fo.ed.n
        ed_shut(f, p, end, ")")
        // the place before it may reach up to here
        if p.fo.ed.d[n - 4] <= f.src.ts.d[end] { p.fo.ed.d[n] = max2(p.fo.ed.d[n], p.fo.ed.d[n - 4]) }
    }
}

// a: 1    a = 1    .a = 1    a, which means a: a    or a value by position
fn foreign_field(mut f: Front, mut p: Parser) -> int {
    if p.k == PU_DOT() && p_peek(f, p, 2) == PU_EQ() {
        ed(p, p_at(f, p), f.src.te.d[p.pos], "")
        p_next(f, p)
    }
    let at = p_at(f, p)
    let next = p_peek(f, p, 1)
    let name = p_val(f, p)
    if p_is_word(p.k) && (next == PU_COLON() || next == PU_EQ()) {
        p_next(f, p)
        let sign = p.pos
        p_next(f, p)
        if next == PU_EQ() { ed(p, f.src.te.d[sign - 1], max2(p_at(f, p), f.src.te.d[sign]), ": ") }
        let v = p_expr(f, p)
        return node3(f.ast, N_ARG(), at, p_to(f, p), v, name, 0)
    }
    if p.k == TK_NAME() && (next == PU_COMMA() || p.pos + 1 >= p.stop || f.src.tnl.d[p.pos + 1] == 1) {
        p_next(f, p)
        let to = p_to(f, p)
        ed(p, to, to, ": ")
        ed_name(f, p, name)
        return node3(f.ast, N_ARG(), at, to, node3(f.ast, N_NAME(), at, to, name, 0, 0), name, 0)
    }
    let y = p_expr(f, p)
    return node3(f.ast, N_ARG(), at, p_to(f, p), y, 0, 0)
}

// ..old, ...old: moves to the front when it is a plain value, as the parts then replace what it gives. x: the structure
fn foreign_spread(mut f: Front, mut p: Parser, x: int, open: int) -> int {
    let i = p.pos
    let at = p_at(f, p)
    let three = p.k == PU_DOT3()
    p_next(f, p)
    if p.pos >= p.stop {
        ed_cut(f, p, i, p.pos)
        return 0
    }
    let old = p_expr(f, p)
    let to = p_to(f, p)
    // ..Default::default() means the values of this structure
    mut own = false
    if f.ast.k.d[old] == N_CALL() {
        let g = f.ast.a.d[old]
        if f.ast.k.d[g] == N_FIELD() { if f.ast.k.d[f.ast.a.d[g]] == N_NAME() && f.ast.a.d[f.ast.a.d[g]] == FW_BIG_DEFAULT() { own = !foreign_mine(p, FW_BIG_DEFAULT()) } }
        if own { f.ast.a.d[g] = x }
    }
    let first = open + 1
    let k = f.ast.k.d[old]
    let moves = i > first && (own || k == N_NAME() || k == N_FIELD())
    if moves {
        // behind the opening bracket, with the same distance to the first part as that has to the bracket
        let q = f.src.ts.d[first]
        ed(p, q, q, "..")
        if own { ed_source(f, p, f.ast.at.d[x], f.ast.to.d[x]) ; ed_put(p, ".default()") } else { ed_source(f, p, f.ast.at.d[old], f.ast.to.d[old]) }
        ed_put(p, ",")
        if f.src.tnl.d[first] == 1 {
            put(p.fo.edt, 10)
            for j in irange(0, p_column(f, first)) { put(p.fo.edt, 32) }
        } else { ed_put(p, " ") }
        mut start = f.src.ts.d[i]
        if f.src.tk.d[i - 1] == PU_COMMA() { start = f.src.te.d[i - 2] } else { start = f.src.te.d[i - 1] }
        ed(p, start, to, "")
    } else {
        if three { ed(p, at, at + 3, "..") }
        if own { ed(p, f.ast.at.d[old], to, "") ; ed_source(f, p, f.ast.at.d[x], f.ast.to.d[x]) ; ed_put(p, ".default()") }
    }
    return node3(f.ast, N_ARG(), at, to, old, 0, 1)
}

// .await, 5.seconds
fn foreign_member(mut f: Front, mut p: Parser, x: int, at: int, id: int) -> int {
    if id <= NM_LAST() || id > FW_LAST() { return 0 }
    if id == FW_AWAIT() {
        let base = p.fo.ed.n
        ed(p, f.src.te.d[p.pos - 2], f.src.te.d[p.pos], "")
        foreign_tell(f, p, base, 1528, p_at(f, p), f.src.te.d[p.pos], "a call waits by itself: there is no `await`")
        p_next(f, p)
        return x
    }
    if f.ast.k.d[x] != N_INT() || id < FW_SECONDS() || id > FW_H() || p_peek(f, p, 1) == PU_LPAR() { return 0 }
    p_next(f, p)
    return foreign_duration(f, p, x, at, id, f.src.te.d[p.pos - 3])
}

// Duration.from_secs(5) for 5.seconds, 5s, 100ms. `end`: where the number ends
fn foreign_duration(mut f: Front, mut p: Parser, x: int, at: int, id: int, end: int) -> int {
    mut s = "from_secs"
    mut times = 1
    if id == FW_MILLIS() || id == FW_MILLISECONDS() || id == FW_MS() { s = "from_millis" }
    if id == FW_MICROS() || id == FW_US() { s = "from_micros" }
    if id == FW_NANOS() || id == FW_NS() { s = "from_nanos" }
    if id == FW_MINUTES() || id == FW_MINUTE() { times = 60 }
    if id == FW_HOURS() || id == FW_HOUR() || id == FW_H() { times = 3600 }
    let base = p.fo.ed.n
    let to = p_to(f, p)
    ed(p, at, at, "Duration.")
    ed_put(p, s)
    ed_put(p, "(")
    ed(p, end, to, "")
    if times == 60 { ed_put(p, " * 60") }
    if times == 3600 { ed_put(p, " * 3600") }
    ed_put(p, ")")
    foreign_tell(f, p, base, 1520, at, to, "a time is written `Duration.from_secs(5)`, `Duration.from_millis(100)`")
    mut v = x
    if times > 1 { v = node3(f.ast, N_BIN(), at, to, OP_MUL(), x, node3(f.ast, N_INT(), to, to, times, 0, 0)) }
    let name = node3(f.ast, N_NAME(), at, to, name_of_str(f.nm, "Duration"), 0, 0)
    let y = foreign_method(f, p, name, name_of_str(f.nm, s), v)
    f.ast.to.d[y] = to
    return y
}

// f(a = 1)
fn foreign_named_arg(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    if f.ast.k.d[x] != N_NAME() || f.ast.at.d[x] != at { return node3(f.ast, N_ARG(), at, p_to(f, p), x, 0, 0) }
    let base = p.fo.ed.n
    let sign = p.pos
    p_next(f, p)
    ed(p, f.src.te.d[sign - 1], max2(p_at(f, p), f.src.te.d[sign]), ": ")
    foreign_tell(f, p, base, 1522, at, f.src.te.d[sign], "an argument with a name is written `f(a: 1)`")
    let v = p_expr(f, p)
    return node3(f.ast, N_ARG(), at, p_to(f, p), v, f.ast.a.d[x], 0)
}

// ---- choices -----------------------------------------------------------------------------------------------------------------------
// `?` in hand: 0 = the sign that hands an error on; -1 = c ? a : b, which p_expr reads; otherwise the value of a ?: b
fn foreign_question(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    let next = p_peek(f, p, 1)
    if next == PU_COLON() && f.src.ts.d[p.pos + 1] == f.src.te.d[p.pos] && p.sta.d[p_peek(f, p, 2)] > 0 {
        let sign = p.pos
        foreign_swap(f, p, 1512, p_at(f, p), f.src.te.d[p.pos + 1], "??", "`a ?: b` is written `a ?? b`")
        p_next(f, p)
        p_next(f, p)
        let b = p_binary(f, p, 6)
        return node3(f.ast, N_BIN(), at, p_to(f, p), OP_ELSE(), x, b)
    }
    if foreign_ternary_here(f, p) { return 0 - 1 }
    return 0
}

// Does c ? a : b go on at the `?` in hand? A colon has to follow before the expression ends
fn foreign_ternary_here(f: Front, p: Parser) -> bool {
    let next = p_peek(f, p, 1)
    if p.sta.d[next] == 0 || next == PU_DOT() || next == PU_DOT2() || next == PU_DOT2EQ() { return false }
    let flat = (p.mode & 1) != 0
    if f.src.tnl.d[p.pos + 1] == 1 && !flat { return false }
    mut i = p.pos + 1
    mut open = 1
    mut left = 400
    while i < p.stop && left > 0 {
        let k = f.src.tk.d[i]
        let before = f.src.tk.d[i - 1]
        if f.src.tnl.d[i] == 1 && !flat && k != PU_COLON() && k != PU_QUEST() && before != PU_COLON() && before != PU_QUEST() { return false }
        if k == PU_COMMA() || k == PU_SEMI() || k == PU_FAT() { return false }
        if k == PU_QUEST() { let then = f.src.tk.d[i + 1] ; if p.sta.d[then] > 0 && then != PU_DOT() && then != PU_DOT2() && f.src.tnl.d[i + 1] == 0 { open += 1 } }
        if k == PU_COLON() { open -= 1 ; if open == 0 { return true } }
        if p_is_opener(k) { i = max2(i, p.mate.d[i - p.base]) }
        i += 1
        left -= 1
    }
    return false
}

fn foreign_block_of(mut f: Front, v: int) -> int { return node3(f.ast, N_BLOCK(), f.ast.at.d[v], f.ast.to.d[v], 0, v, 0) }

// Behind a whole expression x that began at `at`: c ? a : b, a if c else b, a ==> b
fn foreign_behind(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    if p.k == PU_QUEST() {
        if !foreign_ternary_here(f, p) { return x }
        p_next(f, p)
        let a = p_expr(f, p)
        p_want(f, p, PU_COLON())
        let b = p_expr(f, p)
        let whole = foreign_if(f, p, x, a, b, at)
        foreign_if_tell(f, p, whole, at, "`c ? a : b` is written `if c { a } else { b }`")
        return whole
    }
    if p.k == KW_IF() {
        if f.src.tnl.d[p.pos] == 1 && (p.mode & 1) == 0 { return x }
        if !foreign_else_follows(f, p) { return x }
        p_next(f, p)
        let c = p_binary(f, p, 1)
        if p.k != KW_ELSE() { p_want(f, p, KW_ELSE()) ; return x }
        p_next(f, p)
        let other = p_expr(f, p)
        let whole2 = foreign_if(f, p, c, x, other, at)
        foreign_if_tell(f, p, whole2, at, "`a if c else b` is written `if c { a } else { b }`")
        return whole2
    }
    // a ==> b, a implies b
    let word = p.k == TK_NAME()
    let sign = p.pos
    if word { if p_val(f, p) != FW_IMPLIES() || f.src.tnl.d[p.pos] == 1 || p.sta.d[p_peek(f, p, 1)] == 0 { return x } } else {
        if p.k != PU_EQ2() || p_peek(f, p, 1) != PU_GT() || f.src.ts.d[p.pos + 1] != f.src.te.d[p.pos] { return x }
        p_next(f, p)
    }
    p_next(f, p)
    let base = p.fo.ed.n
    let k = f.ast.k.d[x]
    let wide = f.ast.at.d[x] == at && (k == N_BIN() || k == N_CHAIN() || k == N_IS() || k == N_QUANT() || k == N_RANGE() || k == N_IF() || k == N_MATCH())
    if wide { ed(p, at, at, "!(") } else { ed(p, at, at, "!") }
    ed(p, f.src.te.d[sign - 1], p_at(f, p), "")
    if wide { ed_put(p, ")") }
    ed_put(p, " || ")
    foreign_tell(f, p, base, 1514, f.src.ts.d[sign], f.src.te.d[p.pos - 1], "`a ==> b` is written `!a || b`")
    let then = p_expr(f, p)
    let no = node3(f.ast, N_UN(), at, f.ast.to.d[x], OP_NOT(), x, 0)
    return node3(f.ast, N_BIN(), at, p_to(f, p), OP_LOR(), no, then)
}

// Is there an `else` for the `if` in hand before this expression ends?
fn foreign_else_follows(f: Front, p: Parser) -> bool {
    let flat = (p.mode & 1) != 0
    mut i = p.pos + 1
    mut left = 400
    while i < p.stop && left > 0 {
        let k = f.src.tk.d[i]
        if k == KW_ELSE() { return true }
        if f.src.tnl.d[i] == 1 && !flat { return false }
        if k == PU_COMMA() || k == PU_SEMI() || k == PU_LBRC() || k == PU_FAT() { return false }
        if p_is_opener(k) { i = max2(i, p.mate.d[i - p.base]) }
        i += 1
        left -= 1
    }
    return false
}

fn foreign_if(mut f: Front, mut p: Parser, c: int, a: int, b: int, at: int) -> int {
    p.high += 2
    let x = foreign_block_of(f, a)
    let y = foreign_block_of(f, b)
    return node3(f.ast, N_IF(), at, p_to(f, p), c, x, y)
}

fn foreign_if_tell(mut f: Front, mut p: Parser, x: int, at: int, s: str) {
    let base = p.fo.ed.n
    let to = p_to(f, p)
    let head = (p.mode & 2) != 0
    if head { ed(p, at, at, "(") }
    ed_node(p, at, to, x)
    if head { ed(p, to, to, ")") }
    foreign_tell(f, p, base, 1512, at, to, s)
}

// ---- operators -----------------------------------------------------------------------------------------------------------------------
// An operator of another language in hand behind the operand a; 0 when there is none, or when it binds less than `low`
fn foreign_operator(mut f: Front, mut p: Parser, a: int, at: int, low: int) -> int {
    let k = p.k
    let word = p_at(f, p)
    let sign = p.pos
    if f.src.tnl.d[sign] == 1 && (p.mode & 1) == 0 { return 0 }
    if k == TK_NAME() {
        let id = p_val(f, p)
        if id < FW_AND() || id > FW_NOT() { return 0 }
        let next = p_peek(f, p, 1)
        if id == FW_NOT() {
            if next != KW_IN() || low > 3 { return 0 }
            p_next(f, p)
            p_next(f, p)
            return foreign_contains(f, p, a, at, word, 1)
        }
        if p.sta.d[next] == 0 || (id == FW_AND() && low > 2) || (id == FW_OR() && low > 1) { return 0 }
        if id == FW_AND() { foreign_swap(f, p, 1514, word, f.src.te.d[sign], "&&", "`a and b` is written `a && b`") } else {
            foreign_swap(f, p, 1514, word, f.src.te.d[sign], "||", "`a or b` is written `a || b`")
        }
        p_next(f, p)
        if id == FW_AND() { let b = p_binary(f, p, 3) ; return node3(f.ast, N_BIN(), at, p_to(f, p), OP_LAND(), a, b) }
        let b2 = p_binary(f, p, 2)
        return node3(f.ast, N_BIN(), at, p_to(f, p), OP_LOR(), a, b2)
    }
    if k == KW_IN() {
        if low > 3 { return 0 }
        p_next(f, p)
        return foreign_contains(f, p, a, at, word, 0)
    }
    if p.sta.d[p_peek(f, p, 1)] == 0 { return 0 }
    if k == PU_AT() {
        if low > 11 { return 0 }
        p_next(f, p)
        return foreign_as_method(f, p, a, at, sign, name_of_str(f.nm, "matmul"), 12, "`a @ b` is written `a.matmul(b)`")
    }
    if k == PU_POW() {
        p_next(f, p)
        return foreign_as_method(f, p, a, at, sign, NM_POW(), 0, "`a ** b` is written `a.pow(b)`")
    }
    return 0
}

// a @ b, a ** b as a.name(b). level 0: the operator binds tighter than a sign in front of a
fn foreign_as_method(mut f: Front, mut p: Parser, a: int, at: int, sign: int, name: int, level: int, s: str) -> int {
    let start = p_at(f, p)
    mut b = 0
    if level == 0 {
        b = p_unary(f, p)
        if p.k == PU_POW() && p.sta.d[p_peek(f, p, 1)] > 0 { let more = foreign_operator(f, p, b, start, 12) ; if more != 0 { b = more } }
    } else { b = p_binary(f, p, level) }
    let base = p.fo.ed.n
    let k = f.ast.k.d[a]
    let own = f.ast.at.d[a] > at
    let wraps = !own && (k == N_BIN() || (k == N_UN() && level > 0) || k == N_IF() || k == N_MATCH() || k == N_CLOSURE())
    if wraps { ed(p, at, at, "(") }
    ed(p, f.src.te.d[sign - 1], start, "")
    if wraps { ed_put(p, ")") }
    ed_put(p, ".")
    ed_name(f, p, name)
    ed_put(p, "(")
    let to = p_to(f, p)
    // b in parentheses keeps them as those of the call
    if f.src.text.d[start] == 40 && f.ast.at.d[b] > start && f.src.text.d[to - 1] == 41 { ed(p, start, start + 1, "") } else { ed(p, to, to, ")") }
    foreign_tell(f, p, base, 1534, f.src.ts.d[sign], f.src.te.d[sign], s)
    if k == N_UN() && level == 0 && !own {
        // -x ** 2 is -(x ** 2)
        let inner = foreign_method(f, p, f.ast.b.d[a], name, b)
        f.ast.to.d[inner] = to
        return node3(f.ast, N_UN(), at, to, f.ast.a.d[a], inner, 0)
    }
    let x = foreign_method(f, p, a, name, b)
    f.ast.at.d[x] = at
    f.ast.to.d[x] = to
    return x
}

// x in xs, x not in xs: xs.contains(x)
fn foreign_contains(mut f: Front, mut p: Parser, a: int, at: int, word: int, no: int) -> int {
    let xs = p_binary(f, p, 4)
    let to = p_to(f, p)
    mut x = foreign_method(f, p, xs, name_of_str(f.nm, "contains"), a)
    f.ast.at.d[x] = at
    f.ast.to.d[x] = to
    if no == 1 { x = node3(f.ast, N_UN(), at, to, OP_NOT(), x, 0) }
    let base = p.fo.ed.n
    ed_node(p, at, to, x)
    foreign_tell(f, p, base, 1533, word, f.src.te.d[p.pos - 1], "`x in xs` is written `xs.contains(x)`")
    return x
}

// === and !==: the token before the one in hand
fn foreign_equal(mut f: Front, mut p: Parser) {
    let i = p.pos - 1
    if f.src.tk.d[i] == PU_EQ3() { foreign_swap(f, p, 1514, f.src.ts.d[i], f.src.te.d[i], "==", "`a === b` is written `a == b`") }
    if f.src.tk.d[i] == PU_NE3() { foreign_swap(f, p, 1514, f.src.ts.d[i], f.src.te.d[i], "!=", "`a !== b` is written `a != b`") }
}

// x is not P: !(x is P)
fn foreign_is_not(mut f: Front, mut p: Parser, a: int, at: int) -> int {
    let word = p.pos
    p_next(f, p)
    let base = p.fo.ed.n
    ed(p, at, at, "!(")
    ed_cut(f, p, word, word + 1)
    let pat = p_pattern_any(f, p)
    let to = p_to(f, p)
    ed(p, to, to, ")")
    foreign_tell(f, p, base, 1514, f.src.ts.d[word], f.src.te.d[word], "`x is not None` is written `!(x is None)`")
    return node3(f.ast, N_UN(), at, to, OP_NOT(), node3(f.ast, N_IS(), at, to, a, pat, 0), 0)
}

// a..<b of Swift: the sign behind the points goes; a...b means two things
fn foreign_range(mut f: Front, mut p: Parser, sign: int) {
    if p.k == PU_LT() && p_glued(f, p) {
        let base = p.fo.ed.n
        ed_cut(f, p, p.pos, p.pos + 1)
        foreign_tell(f, p, base, 1531, f.src.ts.d[sign], f.src.te.d[p.pos], "`a..<b` is written `a..b`: the upper end is not part of it")
        p_next(f, p)
        return
    }
    if f.src.tk.d[sign] != PU_DOT3() { return }
    let d = p_err(f, p, 143, f.src.ts.d[sign], f.src.te.d[sign])
    if d < 0 { return }
    say(f, "`a...b` includes b in some languages and leaves it out in others")
    let x = fix(f, d, f.src.ts.d[sign], f.src.te.d[sign], 0)
    say(f, "..=")
    fix_title(f, x)
    say(f, "with the upper end")
    let y = fix(f, d, f.src.ts.d[sign], f.src.te.d[sign], 0)
    say(f, "..")
    fix_title(f, y)
    say(f, "without the upper end")
}

// ---- values that begin with a word ------------------------------------------------------------------------------------------------------
// 0 when the word is an ordinary name here
fn foreign_word(mut f: Front, mut p: Parser, id: int) -> int {
    let at = p_at(f, p)
    let i = p.pos
    let next = p_peek(f, p, 1)
    if id <= NM_LAST() { return 0 }
    if f.src.tnl.d[i + 1] == 1 && (p.mode & 1) == 0 { return 0 }
    // a variable may be called not: only something that can be nothing but an operand makes a sign of it
    if id == FW_NOT() && ((next >= TK_NAME() && next <= TK_FOPEN()) || next == PU_LPAR() || next == PU_BANG() || (next >= KW_TRUE() && next <= KW_SELFTYPE())) && !foreign_mine(p, id) { return foreign_not(f, p, at) }
    if id == FW_NEW() && next == TK_NAME() {
        foreign_skip(f, p, 1509, "`new S(1)` is written `S(1)`")
        return p_primary(f, p)
    }
    if id == FW_AWAIT() && (next == TK_NAME() || next == PU_LPAR() || next == KW_SELF()) && !foreign_mine(p, id) {
        foreign_skip(f, p, 1528, "a call waits by itself: there is no `await`")
        return p_postfix(f, p)
    }
    if id == FW_LAMBDA() && (next == TK_NAME() || next == PU_COLON() || next == PU_LPAR()) { return foreign_lambda(f, p, at) }
    if id == FW_MOVE() && (next == PU_OR() || next == PU_LOR()) {
        foreign_skip(f, p, 1517, "a closure takes what it needs by itself: there is no `move`")
        return p_closure(f, p, p_at(f, p))
    }
    if id == FW_ASYNC() && (next == PU_OR() || next == PU_LOR() || next == PU_LPAR() || (next == TK_NAME() && p_peek(f, p, 2) == PU_FAT())) {
        foreign_skip(f, p, 1528, "every function can wait: there is no `async`")
        return p_primary(f, p)
    }
    if (id == FW_FUNCTION() || id == FW_FUNC() || id == FW_FUN()) && next == PU_LPAR() && !foreign_mine(p, id) { return foreign_function(f, p, at) }
    if id == FW_TRY() && next == TK_NAME() {
        // let x = try f() of Swift
        let base = p.fo.ed.n
        p_next(f, p)
        ed_cut(f, p, i, p.pos)
        let x = p_postfix(f, p)
        ed(p, p_to(f, p), p_to(f, p), "?")
        foreign_tell(f, p, base, 1558, at, f.src.te.d[i], "`try f()` is written `f()?`")
        return node3(f.ast, N_TRY(), at, p_to(f, p), x, 0, 0)
    }
    if id >= FW_CRATE() && id <= FW_ALLOC() && next == PU_COLON2() { return foreign_namespace(f, p) }
    if id >= FW_CONSOLE() && id <= FW_WRITELINE() && next == PU_DOT() { return foreign_console(f, p, id, at) }
    if (id == FW_HASHMAP() && next == PU_DOT()) || ((id == FW_HASHMAP() || id == FW_BIG_MAP()) && next == PU_COLON2()) { return foreign_map_from(f, p, at) }
    if id == FW_DICT() && next == PU_LPAR() && p_is_word(p_peek(f, p, 2)) && p_peek(f, p, 3) == PU_EQ() && !foreign_mine(p, id) { return foreign_dict(f, p, at) }
    if id == FW_STATIC_CAST() && next == PU_LT() {
        // static_cast<int>(x)
        let base2 = p.fo.ed.n
        p_next(f, p)
        p_next(f, p)
        ed(p, at, p_at(f, p), "")
        let ty = p_type(f, p)
        let end = p_to(f, p)
        p_close_angle(f, p)
        ed(p, end, p_to(f, p), "")
        foreign_tell(f, p, base2, 1521, at, p_to(f, p), "`static_cast<T>(x)` is written `T(x)`")
        if f.ast.k.d[ty] == Y_NAME() { return f.ast.a.d[ty] }
        return node(f.ast, N_ERROR(), at, p_to(f, p))
    }
    return 0
}

// not a == b is !(a == b)
fn foreign_not(mut f: Front, mut p: Parser, at: int) -> int {
    let i = p.pos
    p_next(f, p)
    let start = p_at(f, p)
    let x = p_binary(f, p, 3)
    let base = p.fo.ed.n
    let k = f.ast.k.d[x]
    let wide = f.ast.at.d[x] == start && (k == N_BIN() || k == N_CHAIN() || k == N_IS() || k == N_RANGE())
    ed(p, at, start, "!")
    if wide { ed_put(p, "(") ; ed(p, p_to(f, p), p_to(f, p), ")") }
    foreign_tell(f, p, base, 1514, at, f.src.te.d[i], "`not a` is written `!a`")
    p.high += 1
    return node3(f.ast, N_UN(), at, p_to(f, p), OP_NOT(), x, 0)
}

// std::collections::HashMap, crate::geo::Mesh, super::x: the prefix goes, and the modules in front of a type with it
fn foreign_prefix_end(f: Front, p: Parser) -> int {
    mut i = p.pos + 2
    let word = p_val(f, p)
    while f.src.tk.d[i] == TK_NAME() && f.src.tk.d[i + 1] == PU_COLON2() && i < p.stop {
        let id = f.src.tv.d[i]
        let then = f.src.tk.d[i + 2]
        if word == FW_CRATE() || word == FW_SUPER() {
            // super::super::x
            if id != FW_SUPER() { return i }
            i += 2
            continue
        }
        if name_is_upper(f, id) || then != TK_NAME() { return i }
        if is_type_word(id) {
            if f.src.tv.d[i + 2] != FW_CONSTS() { return i }
            i += 2
            continue
        }
        // std::cmp::max, std::iter::repeat: names that need no module; fs, env, time keep theirs
        if !name_is_upper(f, f.src.tv.d[i + 2]) && id != FW_CMP() && id != FW_CONSTS() && id != FW_COLLECTIONS() && id != FW_SYNC() && id != FW_RC() { return i }
        i += 2
    }
    return i
}

fn foreign_namespace(mut f: Front, mut p: Parser) -> int {
    foreign_namespace_drop(f, p)
    return p_primary(f, p)
}

fn foreign_namespace_drop(mut f: Front, mut p: Parser) {
    let i = p.pos
    let base = p.fo.ed.n
    p_go(f, p, foreign_prefix_end(f, p))
    ed_cut(f, p, i, p.pos)
    foreign_tell(f, p, base, 1506, f.src.ts.d[i], f.src.te.d[p.pos - 1], "names of the library and of other files need no `std::` or `crate::` in front")
}

fn foreign_console_name(word: int) -> int {
    if word == FW_ERROR() || word == FW_WARN() { return NM_EPRINT() }
    if word == FW_LOG() || word == FW_INFO() || word == FW_DEBUG() { return NM_PRINT() }
    return 0
}

// console.log(x), fmt.Println(x), System.out.println(x), Console.WriteLine(x)
fn foreign_console(mut f: Front, mut p: Parser, id: int, at: int) -> int {
    mut last = p.pos + 2
    if f.src.tk.d[last] != TK_NAME() || foreign_mine(p, id) { return 0 }
    mut word = f.src.tv.d[last]
    mut name = NM_PRINT()
    if id == FW_SYSTEM() {
        if (word != FW_OUT() && word != FW_ERR()) || f.src.tk.d[last + 1] != PU_DOT() { return 0 }
        if word == FW_ERR() { name = NM_EPRINT() }
        last += 2
        word = f.src.tv.d[last]
        if word != FW_PRINTLN() { return 0 }
    } else {
        if id == FW_CONSOLE() {
            name = foreign_console_name(word)
            if name == 0 || p.fo.console != 0 || foreign_mine(p, name) { return 0 }
        } else {
            if !(id == FW_FMT() && word == FW_GO_PRINTLN()) && !(id == FW_BIG_CONSOLE() && word == FW_WRITELINE()) { return 0 }
        }
    }
    if f.src.tk.d[last + 1] != PU_LPAR() { return 0 }
    let base = p.fo.ed.n
    p_go(f, p, last + 1)
    ed(p, at, f.src.te.d[last], "")
    ed_name(f, p, name)
    foreign_tell(f, p, base, 1507, at, f.src.te.d[last], "a line is written with `print(x)`, or with `eprint(x)` for messages about errors")
    return node3(f.ast, N_NAME(), at, f.src.te.d[last], name, 0, 0)
}

// ---- closures ---------------------------------------------------------------------------------------------------------------------------------
// Parameters between the token in hand and token `end`, onto p.work
fn foreign_params(mut f: Front, mut p: Parser, end: int) {
    let stop = p.stop
    p.stop = end
    while p.pos < end {
        let before = p.pos
        let start = p_at(f, p)
        let begin = f.ast.k.n
        let pat = p_pattern(f, p)
        p_runs(f, begin)
        mut ty = 0
        if p_take(f, p, PU_COLON()) { ty = p_type(f, p) } else {
            // func(x int)
            if p.pos < end && p.k != PU_COMMA() && p_type_here(f, p) { ed(p, p_to(f, p), p_to(f, p), ":") ; ty = p_type(f, p) }
        }
        p_push(p, node3(f.ast, N_CPAR(), start, p_to(f, p), pat, ty, 0))
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p.stop = stop
}

// x => e, (a, b) => e: parameters between the tokens first and end, the arrow is the token `arrow`; edits so far lie from `base` on
fn foreign_closure(mut f: Front, mut p: Parser, at: int, first: int, end: int, arrow: int) -> int {
    let base = p.fo.ed.n
    let from = p.work.n
    ed(p, at, f.src.ts.d[first], "|")
    if end == first { p.fo.ed.d[p.fo.ed.n - 4] = at }
    p_go(f, p, first)
    foreign_params(f, p, end)
    p_go(f, p, arrow)
    mut left = at
    if end > first { left = f.src.te.d[end - 1] }
    ed(p, left, f.src.te.d[arrow], "|")
    p_next(f, p)
    foreign_tell(f, p, base, 1517, at, f.src.te.d[arrow], "a closure is written `|x| x + 1`")
    let list = p_list(f, p, from)
    let body = p_small(f, p)
    p.high += 3
    return node3(f.ast, N_CLOSURE(), at, p_to(f, p), list, 0, body)
}

// (a, b) => e with the parenthesis in hand
fn foreign_paren(mut f: Front, mut p: Parser) -> int {
    let end = p_mate(p)
    if (p.mode & PM_GUARD()) != 0 || end + 1 >= p.stop { return 0 }
    // (key): x => e can be a map entry. Require a type on the first parameter.
    if f.src.tk.d[end + 1] == PU_COLON() && end > p.pos + 3 && p_peek(f, p, 1) == TK_NAME() && p_peek(f, p, 2) == PU_COLON() {
        return foreign_typed_arrow(f, p, end)
    }
    if f.src.tk.d[end + 1] != PU_FAT() { return 0 }
    return foreign_closure(f, p, p_at(f, p), p.pos + 1, end, end + 1)
}

// (x: T): U => e. Keep the result annotation and put braces around an expression:
// in `-> bool !x` the exclamation mark would be part of the type.
fn foreign_typed_arrow(mut f: Front, mut p: Parser, end: int) -> int {
    let at = p_at(f, p)
    let base = p.fo.ed.n
    let from = p.work.n
    ed(p, at, f.src.te.d[p.pos], "|")
    p_next(f, p)
    foreign_params(f, p, end)
    ed(p, f.src.ts.d[end], f.src.te.d[end], "|")
    ed_open(f, p, end + 1, " -> ")
    p_go(f, p, end + 2)
    let ty = p_type(f, p)
    let arrow = p.pos
    let list = p_list(f, p, from)
    if !p_want(f, p, PU_FAT()) {
        ed_drop(p, base)
        return node(f.ast, N_ERROR(), at, p_to(f, p))
    }
    let block = p.k == PU_LBRC() && !p_map_here(f, p)
    let body = p_small(f, p)
    let to = p_to(f, p)
    if block { ed_open(f, p, arrow, " ") } else {
        ed_open(f, p, arrow, " { ")
        ed(p, to, to, " }")
    }
    if f.dg.errors.n > 0 && w_has_errors(f, at, to) { ed_drop(p, base) } else {
        foreign_tell(f, p, base, 1517, at, f.src.te.d[arrow], "a closure with a result type is written `|x: int| -> int { x + 1 }`")
    }
    p.high += 3
    return node3(f.ast, N_CLOSURE(), at, to, list, ty, body)
}

// lambda x, y: e
fn foreign_lambda(mut f: Front, mut p: Parser, at: int) -> int {
    let colon = foreign_find(f, p, PU_COLON(), p.pos + 1, min2(p.pos + 60, p.stop))
    if colon < 0 { return 0 }
    return foreign_closure(f, p, at, p.pos + 1, colon, colon)
}

// function (x) { … }, func(x int) int { … }, fn(x) { … } as a value
fn foreign_function(mut f: Front, mut p: Parser, at: int) -> int {
    let base = p.fo.ed.n
    let from = p.work.n
    let word = p.pos
    p_next(f, p)
    let end = p_mate(p)
    ed(p, at, f.src.te.d[p.pos], "|")
    p_next(f, p)
    foreign_params(f, p, end)
    p_go(f, p, end)
    ed(p, f.src.ts.d[end], f.src.te.d[end], "|")
    p_next(f, p)
    mut r = 0
    if p.k == PU_COLON() {
        ed(p, p_to(f, p), f.src.te.d[p.pos], " ->")
        p_next(f, p)
        r = p_type(f, p)
    } else {
        if p_take(f, p, PU_ARROW()) { r = p_type(f, p) } else { if p.k == TK_NAME() && f.src.tnl.d[p.pos] == 0 { ed(p, p_at(f, p), p_at(f, p), "-> ") ; r = p_type(f, p) } }
    }
    if p.k == PU_FAT() { ed(p, p_to(f, p), f.src.te.d[p.pos], "") ; p_next(f, p) }
    foreign_tell(f, p, base, 1517, at, f.src.te.d[word], "a closure is written `|x| x + 1`")
    let list = p_list(f, p, from)
    let body = p_small(f, p)
    p.high += 3
    return node3(f.ast, N_CLOSURE(), at, p_to(f, p), list, r, body)
}

// A name is read, `=>` or `!` follows
fn foreign_after_name(mut f: Front, mut p: Parser, id: int, at: int) -> int {
    if p.k == PU_FAT() {
        if (p.mode & 16) != 0 || p.pos >= p.stop { return 0 }
        return foreign_closure(f, p, at, p.pos - 1, p.pos, p.pos)
    }
    let next = p_peek(f, p, 1)
    if next != PU_LPAR() && next != PU_LBRK() && next != PU_LBRC() { return 0 }
    if !p_glued(f, p) || f.src.ts.d[p.pos + 1] != f.src.te.d[p.pos] { return 0 }
    return foreign_macro(f, p, id, at)
}

// ---- values that begin with a sign -----------------------------------------------------------------------------------------------------------------
fn foreign_primary(mut f: Front, mut p: Parser, k: int) -> int {
    let at = p_at(f, p)
    if k == KW_FN() && p_peek(f, p, 1) == PU_LPAR() { return foreign_function(f, p, at) }
    if k == PU_COLON2() && p_peek(f, p, 1) == TK_NAME() {
        // ::std::x
        foreign_skip(f, p, 1506, "names of the library and of other files need no `std::` or `crate::` in front")
        return p_primary(f, p)
    }
    if k == PU_DOT3() && p.sta.d[p_peek(f, p, 1)] > 0 {
        let d = p_err(f, p, 144, at, f.src.te.d[p.pos])
        if d >= 0 {
            say(f, "`...xs` does not exist here: lists are joined with `a + b`, a map takes others with `m.extend(other)`, a changed structure is `S(..old, a: 1)`")
            fix(f, d, at, f.src.te.d[p.pos], 0)
        }
        p_next(f, p)
        return p_unary(f, p)
    }
    return 0
}

// 1u8, 0.5f, 5s: the name glued to number x is in hand
fn foreign_suffix(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    let id = p_val(f, p)
    let start = p_at(f, p)
    let float = f.ast.k.d[x] == N_FLOAT()
    p_next(f, p)
    let to = p_to(f, p)
    if id >= FW_S() && id <= FW_H() && !float && p.fo.plain == 0 { return foreign_duration(f, p, x, at, id, start) }
    let base = p.fo.ed.n
    mut name = 0
    if id >= NM_I8() && id <= NM_F64() { name = id }
    if id == FW_F() || id == FW_BIG_F() { name = NM_F32() }
    let plain = id == FW_I64() || id == FW_ISIZE() || id == FW_USIZE() || id == FW_BIG_L() || id == FW_SMALL_L() || id == FW_N() || id == FW_D() || id == NM_INT()
    if plain || (name == NM_F64() && float) || (name != 0 && p.fo.plain == 1) {
        ed(p, start, to, "")
        foreign_tell(f, p, base, 1520, start, to, "a number needs no type behind it: `1` is an `int`, `1.0` an `f64`")
        return x
    }
    if id == FW_BIG_UL() || id == FW_SMALL_U() { name = NM_U64() ; if id == FW_SMALL_U() { name = NM_U32() } }
    if name != 0 {
        ed(p, at, at, "")
        ed_name(f, p, name)
        ed_put(p, "(")
        ed(p, start, to, ")")
        foreign_tell(f, p, base, 1520, start, to, "the type of a number is written like a call: `u8(1)`, `f32(0.5)`")
        let from = p.work.n
        p_push(p, node3(f.ast, N_ARG(), at, start, x, 0, 0))
        let list = p_list(f, p, from)
        return node3(f.ast, N_CALL(), at, to, node3(f.ast, N_NAME(), start, to, name, 0, 0), list, 0)
    }
    let d = p_err(f, p, 145, start, to)
    if d >= 0 {
        say(f, "nothing is known about `")
        say_name(f, id)
        say(f, "` behind a number")
        fix(f, d, start, to, 0)
    }
    return x
}

// ---- lists by a rule -----------------------------------------------------------------------------------------------------------------------------------
// [e for x in xs if c] with `for` in hand; e is the last thing on p.work. The value without the brackets around it, or 0
fn foreign_rule(mut f: Front, mut p: Parser, e: int, at: int, list: int) -> int {
    let around = p.pos
    p_next(f, p)
    let begin = f.ast.k.n
    let start = p_at(f, p)
    mut pat = p_pattern(f, p)
    if p.k == PU_COMMA() {
        let own = p.work.n
        p_push(p, pat)
        while p_take(f, p, PU_COMMA()) { p_push(p, p_pattern(f, p)) }
        let names = p_list(f, p, own)
        pat = node3(f.ast, P_TUPLE(), start, p_to(f, p), names, 0, 0)
    }
    p_runs(f, begin)
    p_want(f, p, KW_IN())
    mut xs = p_binary(f, p, 1)
    let to = p_to(f, p)
    while p.k == KW_IF() {
        p_next(f, p)
        let c = p_binary(f, p, 1)
        xs = foreign_method(f, p, xs, NM_FILTER(), foreign_closure_of(f, p, pat, c))
    }
    if p.k == KW_FOR() || p.pos < p.stop {
        let d = p_err(f, p, 146, f.src.ts.d[around], p_to(f, p))
        if d >= 0 {
            say(f, "this list is made by a rule that needs a loop here: `mut out = []`, then `for x in xs { out.push(…) }`")
            fix(f, d, at, p_to(f, p), 0)
            say(f, "?")
        }
        p_go(f, p, max2(p.stop, p.pos))
        return node(f.ast, N_ERROR(), at, p_to(f, p))
    }
    // the value alone needs no map
    mut same = f.ast.k.d[e] == N_NAME() && f.ast.k.d[pat] == P_BIND()
    if same { same = f.ast.a.d[e] == f.ast.a.d[pat] }
    if !same { xs = foreign_method(f, p, xs, NM_MAP(), foreign_closure_of(f, p, pat, e)) }
    if list == 1 { xs = foreign_method(f, p, xs, NM_COLLECT(), 0) }
    p.high += 8
    return xs
}

// |pat| e at the place of e
fn foreign_closure_of(mut f: Front, mut p: Parser, pat: int, e: int) -> int {
    let from = p.work.n
    p_push(p, node3(f.ast, N_CPAR(), f.ast.at.d[pat], f.ast.to.d[pat], pat, 0, 0))
    let list = p_list(f, p, from)
    mut at = f.ast.at.d[pat]
    mut to = f.ast.to.d[pat]
    if f.ast.to.d[e] > f.ast.at.d[e] {
        if at == to { at = f.ast.at.d[e] }
        at = min2(at, f.ast.at.d[e])
        to = max2(to, f.ast.to.d[e])
    }
    return node3(f.ast, N_CLOSURE(), at, to, list, 0, e)
}

// Inside of an array something stands behind an element that began at `from` of p.work
fn foreign_in_array(mut f: Front, mut p: Parser, from: int, at: int) -> int {
    if p.k != KW_FOR() || p.work.n != from + 1 { return 0 }
    let x = foreign_rule(f, p, p.work.d[from], at, 1)
    p.work.n = from
    p_leave(f, p)
    let to = p_to(f, p)
    f.ast.at.d[x] = at
    f.ast.to.d[x] = to
    if f.ast.k.d[x] == N_ERROR() { return x }
    let base = p.fo.ed.n
    ed_node(p, at, to, x)
    foreign_tell(f, p, base, 1534, at, to, "`[f(x) for x in xs if c]` is written `xs.filter(|x| c).map(|x| f(x)).collect()`")
    return x
}

// f(e for x in xs): the argument in hand
fn foreign_rule_arg(mut f: Front, mut p: Parser, e: int, at: int) -> int {
    let x = foreign_rule(f, p, e, at, 0)
    if f.ast.k.d[x] == N_ERROR() { return x }
    let base = p.fo.ed.n
    ed_node(p, at, p_to(f, p), x)
    foreign_tell(f, p, base, 1534, at, p_to(f, p), "`f(x) for x in xs` is written `xs.map(|x| f(x))`")
    return x
}

// xs[1:3], xs[:n], xs[n:], xs[:-1]: `:` is in hand, a is the lower end or 0, `at` where it begins
fn foreign_slice(mut f: Front, mut p: Parser, a: int, at: int) -> int {
    let base = p.fo.ed.n
    let sign = p.pos
    mut low = a
    if a != 0 { low = foreign_from_end(f, p, a) }
    ed(p, f.src.te.d[sign - 1], f.src.te.d[sign], "..")
    if sign > p.base { if !p_only_blanks(f, f.src.te.d[sign - 1], f.src.ts.d[sign]) { p.fo.ed.d[p.fo.ed.n - 5] = f.src.ts.d[sign] } }
    p_next(f, p)
    mut b = 0
    if p.pos < p.stop && p.k != PU_COMMA() && p.k != PU_COLON() {
        let start = p_at(f, p)
        if start > f.src.te.d[sign] { p.fo.ed.d[p.fo.ed.n - 4] = start }
        b = foreign_from_end(f, p, p_binary(f, p, 5))
    }
    let to = p_to(f, p)
    if p.k == PU_COLON() {
        ed_drop(p, base)
        let d = p_err(f, p, 147, p_at(f, p), f.src.te.d[p.pos])
        if d >= 0 {
            say(f, "steps are a method: `xs[a..b].step_by(2)`, and `xs.reversed()` runs backwards")
            fix(f, d, at, f.src.ts.d[p.stop], 0)
            say(f, "..")
        }
        p_skip_item(f, p)
    } else { foreign_tell(f, p, base, 1532, f.src.ts.d[sign], f.src.te.d[sign], "`xs[a:b]` is written `xs[a..b]`") }
    return node3(f.ast, N_RANGE(), at, to, low, b, 0)
}

// m[k, default: d] with the bracket in hand: m.entry(k, d)
fn foreign_default(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    let open = p.pos
    let end = p_mate(p)
    // only a word followed by a colon behind a comma, near the end
    let c = foreign_find(f, p, PU_COMMA(), open + 1, min2(end, open + 40))
    if c < 0 || f.src.tk.d[c + 1] != TK_NAME() || f.src.tk.d[c + 2] != PU_COLON() { return 0 }
    if f.src.tv.d[c + 1] != FW_DEFAULT() { return 0 }
    let from = p.work.n
    let base = p.fo.ed.n
    ed(p, f.src.ts.d[open], f.src.te.d[open], ".entry(")
    p_enter(f, p)
    p_push(p, node3(f.ast, N_ARG(), p_at(f, p), f.src.te.d[c - 1], p_expr(f, p), 0, 0))
    p_go(f, p, c + 3)
    ed(p, f.src.ts.d[c + 1], p_at(f, p), "")
    let start = p_at(f, p)
    let d = p_expr(f, p)
    p_push(p, node3(f.ast, N_ARG(), start, p_to(f, p), d, 0, 0))
    if p.pos < p.stop { p_list_junk(f, p) }
    p_leave(f, p)
    ed(p, f.src.ts.d[end], f.src.te.d[end], ")")
    foreign_tell(f, p, base, 1539, f.src.ts.d[open], f.src.te.d[end], "`m[k, default: d]` is written `m.entry(k, d)`")
    let g = node3(f.ast, N_FIELD(), at, f.src.te.d[open], x, name_of_str(f.nm, "entry"), 0)
    return node3(f.ast, N_CALL(), at, p_to(f, p), g, p_list(f, p, from), 0)
}

// -1 as an end of a part counts from the end: ^1
fn foreign_from_end(mut f: Front, mut p: Parser, x: int) -> int {
    if f.ast.k.d[x] != N_UN() || f.ast.a.d[x] != OP_NEG() { return x }
    if f.ast.k.d[f.ast.b.d[x]] != N_INT() { return x }
    let at = f.ast.at.d[x]
    ed(p, at, at + 1, "^")
    return node3(f.ast, N_FROMEND(), at, f.ast.to.d[x], f.ast.b.d[x], 0, 0)
}

// HashMap::from([("a", 1), ("b", 2)]) as {"a": 1, "b": 2}
fn foreign_map_from(mut f: Front, mut p: Parser, at: int) -> int {
    let i = p.pos
    if f.src.tk.d[i + 2] != TK_NAME() || f.src.tk.d[i + 3] != PU_LPAR() || f.src.tk.d[i + 4] != PU_LBRK() { return 0 }
    if f.src.tv.d[i + 2] != FW_FROM() { return 0 }
    let shut = p.mate.d[i + 3 - p.base]
    if p.mate.d[i + 4 - p.base] != shut - 1 || shut == i + 6 { return 0 }
    mut j = i + 5
    while j < shut - 1 {
        if f.src.tk.d[j] != PU_LPAR() { return 0 }
        j = p.mate.d[j - p.base] + 1
        if f.src.tk.d[j] == PU_COMMA() { j += 1 }
    }
    p_go(f, p, i + 4)
    let list = p_exprs(f, p)
    p_go(f, p, shut + 1)
    let from = p.work.n
    for q in irange(0, list_len(f.ast, list)) {
        let t = list_at(f.ast, list, q)
        if f.ast.k.d[t] != N_TUPLE() || list_len(f.ast, f.ast.a.d[t]) != 2 { p.work.n = from ; p_go(f, p, i) ; return 0 }
        p_push(p, node3(f.ast, N_PAIR(), f.ast.at.d[t], f.ast.to.d[t], list_at(f.ast, f.ast.a.d[t], 0), list_at(f.ast, f.ast.a.d[t], 1), 0))
        // {(a): 1}: a name as a key is a value here
        let pair = p.work.d[p.work.n - 1]
        if f.ast.k.d[f.ast.a.d[pair]] == N_NAME() { f.ast.c.d[pair] = 1 }
    }
    let x = node3(f.ast, N_MAP(), at, p_to(f, p), p_list(f, p, from), 0, 0)
    foreign_map_tell(f, p, x, at, "a map is written `{~a~: 1}`")
    return x
}

// dict(a=1, b=2) as {"a": 1, "b": 2}
fn foreign_dict(mut f: Front, mut p: Parser, at: int) -> int {
    let from = p.work.n
    p_next(f, p)
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        let start = p_at(f, p)
        let name = p_name(f, p, "a key")
        p_want(f, p, PU_EQ())
        let v = p_expr(f, p)
        let lit = lit_begin(f)
        put_name(f.src.lits, f.nm, name)
        lit_end(f, lit)
        let key = node3(f.ast, N_STR(), start, start, f.src.ls.d[lit], f.src.ln.d[lit], 0)
        p_push(p, node3(f.ast, N_PAIR(), start, p_to(f, p), key, v, 0))
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    let x = node3(f.ast, N_MAP(), at, p_to(f, p), p_list(f, p, from), 0, 0)
    foreign_map_tell(f, p, x, at, "a map is written `{~a~: 1}`")
    return x
}

fn foreign_map_tell(mut f: Front, mut p: Parser, x: int, at: int, s: str) {
    let base = p.fo.ed.n
    p.high += 2
    ed_node(p, at, p_to(f, p), x)
    foreign_tell(f, p, base, 1539, at, p_to(f, p), s)
}

// ---- if and labels ---------------------------------------------------------------------------------------------------------------------------------------------
// elif, elsif, elseif in hand
fn foreign_else_if(mut f: Front, mut p: Parser) -> bool {
    if p.k != TK_NAME() { return false }
    let id = p_val(f, p)
    if id < FW_ELIF() || id > FW_ELSEIF() || p.sta.d[p_peek(f, p, 1)] == 0 { return false }
    foreign_swap(f, p, 1516, p_at(f, p), f.src.te.d[p.pos], "else if", "`elif` is written `else if`")
    return true
}

// break 'outer
fn foreign_label(mut f: Front, mut p: Parser) -> int {
    if p.k != TK_LIFE() || p_line(f, p) { return 0 }
    return foreign_life(f, p)
}

// 'outer in hand: the name without the quote
fn foreign_life(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let to = f.src.te.d[p.pos]
    foreign_swap(f, p, 1519, at, at + 1, "", "the name of a loop has no quote: `outer: for … { break outer }`")
    p_next(f, p)
    return name_of(f.nm, f.src.text.d, at + 1, to - at - 1)
}

// spawn || f(x) means spawn f(x)
fn foreign_spawned(mut f: Front, mut p: Parser, x: int) -> int {
    if f.ast.k.d[x] != N_CLOSURE() || f.ast.a.d[x] != 0 || f.ast.b.d[x] != 0 { return x }
    let body = f.ast.c.d[x]
    let base = p.fo.ed.n
    ed(p, f.ast.at.d[x], f.ast.at.d[body], "")
    foreign_tell(f, p, base, 1528, f.ast.at.d[x], f.ast.at.d[x] + 2, "`spawn` takes a call or a block: `spawn f(x)`, `spawn { … }`")
    return body
}
