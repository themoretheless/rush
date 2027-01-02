// Types, generic parameters and patterns

// ---- names ---------------------------------------------------------------------------------
fn is_type_word(id: int) -> bool { return id >= NM_INT() && id <= NM_SIMD() }

// First letter of a name
fn name_first(f: Front, id: int) -> int {
    if f.nm.size.d[id] == 0 { return 0 }
    return f.nm.text.d[f.nm.start.d[id]]
}
fn name_is_upper(f: Front, id: int) -> bool {
    let c = name_first(f, id)
    return c >= 65 && c <= 90
}

// A name that is being declared or named; 0 when there is none. `what` says for the message what is missing
fn p_name(mut f: Front, mut p: Parser, what: str) -> int {
    let id = p_val(f, p)
    if p.k == TK_NAME() { p_next(f, p) ; return id }
    if p.k >= KW_FN() && p.k <= KW_LAST() && f.src.tnl.d[p.pos] == 0 {
        let d = p_err(f, p, 116, p_at(f, p), f.src.te.d[p.pos])
        if d >= 0 {
            say_found(f, p)
            say(f, " is a word of the language and cannot be ")
            say(f, what)
            fix(f, d, p_at(f, p), f.src.te.d[p.pos], 0)
            say_name(f, id)
            say(f, "_")
        }
        p_next(f, p)
        return id
    }
    p_no_name(f, p, what)
    return 0
}

fn p_no_name(mut f: Front, mut p: Parser, what: str) {
    mut at = p_at(f, p)
    mut to = f.src.te.d[p.pos]
    if p_line(f, p) || p.pos >= p.stop { at = p_to(f, p) ; to = at }
    let d = p_err(f, p, 117, at, to)
    if d < 0 { return }
    say(f, what)
    say(f, " needs a name, found ")
    say_found(f, p)
    fix(f, d, at, at, 0)
    say(f, "name")
}

// ---- types -----------------------------------------------------------------------------------
fn p_type(mut f: Front, mut p: Parser) -> int {
    if p.depth >= P_DEEPEST() { return p_type_too_deep(f, p) }
    let around = p.high
    p.high = 0
    p.depth += 1
    let at = p_at(f, p)
    mut t = p_type_base(f, p)
    while p.k == PU_LBRK() || p.k == PU_OR() { let u = foreign_type_on(f, p, t, at) ; if u == 0 { break } ; t = u }
    while (p.k == PU_QUEST() || p.k == PU_QUEST2()) && f.src.tnl.d[p.pos] == 0 {
        let twice = p.k == PU_QUEST2()
        p_next(f, p)
        p.high += 2
        if p.high >= P_DEEPEST() { p_too_long(f, p) ; break }
        t = node3(f.ast, Y_OPT(), at, p_to(f, p), t, 0, 0)
        if twice { t = node3(f.ast, Y_OPT(), at, p_to(f, p), t, 0, 0) }
    }
    if p.k == PU_BANG() && !p_line(f, p) {
        p_next(f, p)
        mut e = 0
        if p_type_here(f, p) { e = p_type(f, p) }
        t = node3(f.ast, Y_RES(), at, p_to(f, p), t, e, 0)
        p.high += 1
    }
    p.depth -= 1
    if p_frame(f, p, around, 0, at) { return node(f.ast, Y_ANY(), at, p_to(f, p)) }
    if p.k == PU_OR() { let v = foreign_type_on(f, p, t, at) ; if v != 0 { return v } }
    return t
}

// Can the token in hand begin a type, in the same line?
fn p_type_here(f: Front, p: Parser) -> bool {
    if p_line(f, p) || p.pos >= p.stop { return false }
    if p.k == TK_NAME() {
        let id = p_val(f, p)
        return id < NM_USES() || id > NM_TOTAL()
    }
    return p.k == PU_LPAR() || p.k == PU_LBRK() || p.k == KW_FN() || p.k == KW_MUT() || p.k == KW_SELFTYPE()
}

fn p_type_too_deep(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    p_too_deep(f, p)
    return node(f.ast, Y_ANY(), at, p_to(f, p))
}

// A type without ? and ! behind it
fn p_type_base(mut f: Front, mut p: Parser) -> int {
    if p.depth >= P_DEEPEST() { return p_type_too_deep(f, p) }
    let at = p_at(f, p)
    let around = p.high
    p.high = 1
    p.depth += 1
    let t = p_type_kind(f, p)
    p.depth -= 1
    if p_frame(f, p, around, 1, at) { return node(f.ast, Y_ANY(), at, p_to(f, p)) }
    return t
}

fn p_type_kind(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let k = p.k
    if k == TK_NAME() {
        let id = p_val(f, p)
        if id == NM_WILD() { p_next(f, p) ; return node(f.ast, Y_ANY(), at, p_to(f, p)) }
        if id == NM_DYN() { return p_type_dyn(f, p) }
        if id >= FW_VAR() && id <= FW_LAST() { let y = foreign_type_name(f, p) ; if y != 0 { return y } }
        return p_type_name(f, p)
    }
    if k == KW_SELFTYPE() {
        if p.fo.alias.n > 0 { let y2 = foreign_type_name(f, p) ; if y2 != 0 { return y2 } }
        if p_peek(f, p, 1) == PU_DOT() || p_peek(f, p, 1) == PU_COLON2() { return p_type_name(f, p) }
        p_next(f, p)
        return node(f.ast, Y_SELF(), at, p_to(f, p))
    }
    if k == PU_LBRK() { return p_type_run(f, p) }
    if k == PU_LPAR() { return p_type_tuple(f, p) }
    if k == KW_FN() { return p_type_fn(f, p, at, 0) }
    if k == KW_MUT() {
        p_next(f, p)
        let t = p_type_base(f, p)
        return node3(f.ast, Y_MUT(), at, p_to(f, p), t, 0, 0)
    }
    return p_no_type(f, p)
}

fn p_no_type(mut f: Front, mut p: Parser) -> int {
    let y = foreign_no_type(f, p)
    if y != 0 { return y }
    mut at = p_at(f, p)
    mut to = f.src.te.d[p.pos]
    if p_line(f, p) || p.pos >= p.stop { at = p_to(f, p) ; to = at }
    let d = p_err(f, p, 118, at, to)
    if d >= 0 {
        say(f, "a type is missing here, found ")
        say_found(f, p)
        why(f, d, at)
        say(f, "types are names (`int`, `List<str>`), `[T]`, `(A, B)`, `T?`, `T ! E`, `fn(A) -> B`")
        fix(f, d, at, at, 0)
        say(f, "int")
    }
    return node(f.ast, Y_ANY(), p_to(f, p), p_to(f, p))
}

fn p_type_dyn(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    p_next(f, p)
    if p.k == KW_FN() { return p_type_fn(f, p, at, 1) }
    if p.k == TK_NAME() { let id = p_val(f, p) ; if id >= FW_FN() && id <= FW_FNONCE() && p_peek(f, p, 1) == PU_LPAR() { foreign_swap(f, p, 1510, p_at(f, p), f.src.te.d[p.pos], "fn", "a function as a type is written `fn(A) -> B`") ; return p_type_fn(f, p, at, 1) } }
    let t = p_type_base(f, p)
    let e = foreign_dyn(f, p, at, t)
    if e != 0 { return e }
    return node3(f.ast, Y_DYN(), at, p_to(f, p), t, 0, 0)
}

// A path of names: geo.Mesh
fn p_path(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let id = p_val(f, p)
    p_next(f, p)
    mut x = node3(f.ast, N_NAME(), at, p_to(f, p), id, 0, 0)
    while p.k == PU_DOT() || p.k == PU_COLON2() {
        if p.k == PU_COLON2() {
            if p_peek(f, p, 1) == PU_LT() { foreign_swap(f, p, 1541, p_at(f, p), f.src.ts.d[p.pos + 1], "", "`f::<T>(x)` is written `f<T>(x)`") ; p_next(f, p) ; break }
            foreign_dots(f, p)
        }
        p.high += 1
        if p.high >= P_DEEPEST() { p_too_long(f, p) ; break }
        p_next(f, p)
        let part = p_name(f, p, "a path")
        x = node3(f.ast, N_FIELD(), at, p_to(f, p), x, part, 0)
    }
    return x
}

// The last name of a path expression
fn path_last(f: Front, x: int) -> int {
    if f.ast.k.d[x] == N_FIELD() { return f.ast.b.d[x] }
    if f.ast.k.d[x] == N_NAME() { return f.ast.a.d[x] }
    return 0
}

fn p_type_name(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let path = p_path(f, p)
    mut args = 0
    if p.k == PU_LT() && (p_glued(f, p) || f.src.tk.d[p.pos - 1] == PU_COLON2()) { args = p_type_args(f, p) }
    if p.k == PU_LBRK() { args = foreign_type_brackets(f, p) }
    return node3(f.ast, Y_NAME(), at, p_to(f, p), path, args, 0)
}

// One > closes the list; of >> only the first half is taken
fn p_close_angle(mut f: Front, mut p: Parser) {
    if p.k == PU_GT() { p_next(f, p) ; return }
    mut rest = 0
    if p.k == PU_SHR() { rest = PU_GT() }
    if p.k == PU_GE() { rest = PU_EQ() }
    if p.k == PU_SHREQ() { rest = PU_GE() }
    if rest == 0 { p_missing(f, p, PU_GT(), "behind the type arguments") ; return }
    f.src.tk.d[p.pos] = rest
    f.src.ts.d[p.pos] += 1
    p.k = rest
    p.cut = p.pos
}

fn p_angle_end(k: int) -> bool { return k == PU_GT() || k == PU_SHR() || k == PU_GE() || k == PU_SHREQ() }

// <A, n, [m, n]>: types and numbers
fn p_type_args(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    let mode = p.mode
    p.mode = PM_FLAT()
    p_next(f, p)
    if p.k == TK_LIFE() { foreign_lives(f, p) }
    while !p_angle_end(p.k) && p.pos < p.stop {
        let before = p.pos
        p_push(p, p_type_arg(f, p))
        if p.k == PU_COMMA() { p_next(f, p) ; continue }
        if p.pos == before || !p_angle_end(p.k) { break }
    }
    p.mode = mode
    p_close_angle(f, p)
    return p_list(f, p, from)
}

fn p_is_sum(k: int) -> bool { return p_is_product(k) || k == PU_ADD() || k == PU_SUB() }
fn p_is_product(k: int) -> bool { return k == PU_MUL() || k == PU_DIV() || k == PU_REM() }

// A name that stands for a number: lower-case and not a type of the language
fn p_is_number_name(f: Front, i: int) -> bool {
    let id = f.src.tv.d[i]
    let c = name_first(f, id)
    if c < 97 || c > 122 || is_type_word(id) { return false }
    let next = f.src.tk.d[i + 1]
    return next == PU_COMMA() || next == PU_RBRK() || p_is_sum(next)
}

fn p_type_arg(mut f: Front, mut p: Parser) -> int {
    let next = p_peek(f, p, 1)
    if p.k == TK_INT() || p.k == PU_SUB() || (p.k == TK_NAME() && p_is_sum(next)) { return p_binary(f, p, 10) }
    if p.k == PU_LPAR() && (next == TK_INT() || (next == TK_NAME() && p_is_sum(p_peek(f, p, 2)))) { return p_binary(f, p, 10) }
    if p.k == PU_LBRK() && p_dims_here(f, p) { return p_dims(f, p) }
    return p_type(f, p)
}

// [m, n] as an argument: several items, or one that is a number
fn p_dims_here(f: Front, p: Parser) -> bool {
    let end = p_mate(p)
    let first = p.pos + 1
    if first >= end {
        let behind = f.src.tk.d[end + 1]
        return behind == PU_COMMA() || p_angle_end(behind)
    }
    mut i = first
    while i < end {
        let k = f.src.tk.d[i]
        if k == PU_COMMA() { return true }
        if k == PU_SEMI() { return false }
        if p_is_opener(k) { i = max2(i, p.mate.d[i - p.base]) }
        i += 1
    }
    let k2 = f.src.tk.d[first]
    if k2 == TK_INT() { return true }
    if k2 != TK_NAME() { return false }
    return f.src.tv.d[first] == NM_WILD() || p_is_number_name(f, first)
}

fn p_dims(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let from = p.work.n
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        if p_word(f, p, NM_WILD()) {
            p_push(p, node(f.ast, Y_ANY(), p_at(f, p), f.src.te.d[p.pos]))
            p_next(f, p)
        } else {
            let x = p_expr(f, p)
            if f.ast.k.d[x] == N_NAME() { if f.ast.a.d[x] == NM_WILD() { f.ast.k.d[x] = Y_ANY() ; f.ast.a.d[x] = 0 } }
            p_push(p, x)
        }
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return node3(f.ast, Y_DIMS(), at, p_to(f, p), p_list(f, p, from), 0, 0)
}

// [T], [T; n]
fn p_type_run(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    if p_mate(p) == p.pos + 1 && f.src.tnl.d[p.pos + 2] == 0 && p.pos + 2 < p.stop { let next = p_peek(f, p, 2) ; if next == TK_NAME() || next == PU_LBRK() || next == PU_MUL() { return foreign_go_run(f, p) } }
    p_enter(f, p)
    let t = p_type(f, p)
    mut n = 0
    let counted = p.k == PU_SEMI()
    if counted {
        p_next(f, p)
        n = p_expr(f, p)
    }
    if p.pos < p.stop { p_junk_in_type(f, p) }
    p_leave(f, p)
    if counted { return node3(f.ast, Y_ARR(), at, p_to(f, p), t, n, 0) }
    return node3(f.ast, Y_RUN(), at, p_to(f, p), t, 0, 0)
}

fn p_junk_in_type(mut f: Front, mut p: Parser) {
    let d = p_err(f, p, 119, p_at(f, p), f.src.te.d[p.pos])
    if d < 0 { return }
    say_found(f, p)
    say(f, " does not belong into this type")
    why(f, d, p_at(f, p))
    say(f, "a run is `[T]`, an array `[T; 4]`, a map `Map<K, V>`, a tuple `(A, B)`")
    fix(f, d, p_at(f, p), f.src.ts.d[p.stop], 0)
}

// Types in brackets up to p.stop, onto the pool
fn p_type_list(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        p_push(p, p_type(f, p))
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return p_list(f, p, from)
}

fn p_type_tuple(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let list = p_type_list(f, p)
    if list_len(f.ast, list) == 1 { return list_at(f.ast, list, 0) }
    return node3(f.ast, Y_TUPLE(), at, p_to(f, p), list, 0, 0)
}

// ! E behind the parameters: no value, only an error
fn p_only_error(mut f: Front, mut p: Parser, at: int) -> int {
    p_next(f, p)
    mut e = 0
    if p_type_here(f, p) { e = p_type(f, p) }
    let unit = node(f.ast, Y_TUPLE(), at, at)
    p.high += 1
    return node3(f.ast, Y_RES(), at, p_to(f, p), unit, e, 0)
}

fn p_type_fn(mut f: Front, mut p: Parser, at: int, stored: int) -> int {
    p_next(f, p)
    mut list = 0
    if p.k == PU_LPAR() { list = p_type_list(f, p) } else { p_missing(f, p, PU_LPAR(), "behind `fn`") }
    mut r = 0
    let from = p_at(f, p)
    if p.k == PU_ARROW() {
        p_next(f, p)
        r = p_type(f, p)
    } else { if p.k == PU_BANG() && !p_line(f, p) { r = p_only_error(f, p, from) } }
    return node3(f.ast, Y_FN(), at, p_to(f, p), list, r, stored)
}

// ---- generic parameters -------------------------------------------------------------------------
// A + B behind a colon
fn p_bounds(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    if p.k == TK_LIFE() { if foreign_life_bound(f, p) { return 0 } }
    p_push(p, p_type_base(f, p))
    while p.k == PU_ADD() {
        if p_peek(f, p, 1) == TK_LIFE() { foreign_more_bounds(f, p) ; break }
        p_next(f, p)
        p_push(p, p_type_base(f, p))
    }
    return p_list(f, p, from)
}

fn p_generics(mut f: Front, mut p: Parser) -> int {
    if p.k != PU_LT() { return 0 }
    let from = p.work.n
    let mode = p.mode
    p.mode = PM_FLAT()
    p_next(f, p)
    if p.k == TK_LIFE() { foreign_lives(f, p) }
    while !p_angle_end(p.k) && p.pos < p.stop {
        let before = p.pos
        let at = p_at(f, p)
        let name = p_name(f, p, "a type parameter")
        mut bounds = 0
        if p_take(f, p, PU_COLON()) { bounds = p_bounds(f, p) }
        mut other = 0
        if p_take(f, p, PU_EQ()) { other = p_type_arg(f, p) }
        p_push(p, node3(f.ast, D_GENERIC(), at, p_to(f, p), name, bounds, other))
        if p.k == PU_COMMA() { p_next(f, p) ; continue }
        if p.pos == before || !p_angle_end(p.k) { break }
    }
    p.mode = mode
    p_close_angle(f, p)
    return p_list(f, p, from)
}

// ---- patterns -------------------------------------------------------------------------------------
// A | B | C
fn p_pattern_any(mut f: Front, mut p: Parser) -> int {
    p_take(f, p, PU_OR())
    let at = p_at(f, p)
    let first = p_pattern(f, p)
    if p.k != PU_OR() { return first }
    let from = p.work.n
    p_push(p, first)
    while p_take(f, p, PU_OR()) { p_push(p, p_pattern(f, p)) }
    return node3(f.ast, P_OR(), at, p_to(f, p), p_list(f, p, from), 0, 0)
}

fn p_pattern(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    if p.depth >= P_DEEPEST() { p_too_deep(f, p) ; return node(f.ast, P_WILD(), at, p_to(f, p)) }
    let around = p.high
    p.high = 1
    p.depth += 1
    let x = p_pattern_one(f, p)
    p.depth -= 1
    if p_frame(f, p, around, 3, at) { return node(f.ast, P_WILD(), at, p_to(f, p)) }
    return x
}

fn p_pattern_one(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let k = p.k
    if k == TK_NAME() || k == KW_SELFTYPE() { return p_pattern_name(f, p, 0) }
    if k == KW_MUT() {
        p_next(f, p)
        let x = p_pattern_name(f, p, 1)
        f.ast.at.d[x] = at
        return x
    }
    if (k >= TK_INT() && k <= TK_FOPEN()) || k == PU_SUB() || k == KW_TRUE() || k == KW_FALSE() { return p_pattern_value(f, p) }
    if k == PU_LPAR() {
        let list = p_patterns(f, p)
        if list_len(f.ast, list) == 1 { return list_at(f.ast, list, 0) }
        return node3(f.ast, P_TUPLE(), at, p_to(f, p), list, 0, 0)
    }
    if k == PU_LBRK() { return p_pattern_run(f, p) }
    if k == PU_LBRC() { return p_pattern_parts(f, p, at, 0) }
    if k == PU_DOT() && p_peek(f, p, 1) == TK_NAME() {
        let path = p_dot_name(f, p)
        if p.k == PU_LPAR() && f.src.tnl.d[p.pos] == 0 { return p_pattern_parts(f, p, at, path) }
        return node3(f.ast, P_CTOR(), at, p_to(f, p), path, 0, 0)
    }
    if k == PU_DOT2() || k == PU_DOT2EQ() {
        p_next(f, p)
        let to = p_pattern_end(f, p)
        return node3(f.ast, P_RANGE(), at, p_to(f, p), 0, to, b2i(k == PU_DOT2EQ()))
    }
    return p_no_pattern(f, p)
}

fn p_no_pattern(mut f: Front, mut p: Parser) -> int {
    let y = foreign_pattern(f, p)
    if y != 0 { return y }
    mut at = p_at(f, p)
    mut to = f.src.te.d[p.pos]
    if p_line(f, p) || p.pos >= p.stop { at = p_to(f, p) ; to = at }
    let d = p_err(f, p, 120, at, to)
    if d >= 0 {
        say(f, "a pattern is missing here, found ")
        say_found(f, p)
        why(f, d, at)
        say(f, "patterns are names, constants, `1..=5`, `Some(x)`, `(a, b)`, `[first, ..rest]` and `_`")
        fix(f, d, at, at, 0)
        say(f, "_")
    }
    return node(f.ast, P_WILD(), p_to(f, p), p_to(f, p))
}

// Patterns in brackets as a list
fn p_patterns(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        p_push(p, p_pattern_any(f, p))
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return p_list(f, p, from)
}

// A constant or a range that begins with one
fn p_pattern_value(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let from = p_pattern_const(f, p)
    if p.k != PU_DOT2() && p.k != PU_DOT2EQ() { return node3(f.ast, P_LIT(), at, p_to(f, p), from, 0, 0) }
    let incl = b2i(p.k == PU_DOT2EQ())
    p_next(f, p)
    let to = p_pattern_end(f, p)
    return node3(f.ast, P_RANGE(), at, p_to(f, p), from, to, incl)
}

// The upper end of a range, or 0. It may stand on the next line, like everything behind an operator
fn p_pattern_end(mut f: Front, mut p: Parser) -> int {
    if p.pos >= p.stop { return 0 }
    if (p.k >= TK_INT() && p.k <= TK_CHAR()) || p.k == PU_SUB() || (p.k == TK_NAME() && name_is_upper(f, p_val(f, p))) { return p_pattern_const(f, p) }
    return 0
}

// A number, sign, text, true, false, None or the name of a constant
fn p_pattern_const(mut f: Front, mut p: Parser) -> int {
    p.fo.plain = 1
    let x = p_pattern_fixed(f, p)
    p.fo.plain = 0
    return x
}

fn p_pattern_fixed(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    if p.k == PU_SUB() {
        p_next(f, p)
        if p.k != TK_INT() && p.k != TK_BIG() && p.k != TK_FLOAT() { return p_no_pattern(f, p) }
        let x = p_primary(f, p)
        return node3(f.ast, N_UN(), at, p_to(f, p), OP_NEG(), x, 0)
    }
    if p.k == TK_NAME() && p_val(f, p) != NM_NOTHING() { return p_path(f, p) }
    return p_primary(f, p)
}

fn p_pattern_name(mut f: Front, mut p: Parser, changes: int) -> int {
    let at = p_at(f, p)
    if p.k != TK_NAME() && p.k != KW_SELFTYPE() { return p_no_pattern(f, p) }
    let id = p_val(f, p)
    if id == NM_WILD() { p_next(f, p) ; return node(f.ast, P_WILD(), at, p_to(f, p)) }
    mut next = p_peek(f, p, 1)
    // the parts of a variant follow without a blank
    if next == PU_LPAR() && f.src.ts.d[p.pos + 1] != f.src.te.d[p.pos] && f.src.tnl.d[p.pos + 1] == 1 { next = 0 }
    if id == NM_NOTHING() && next != PU_LPAR() && next != PU_DOT() { return p_pattern_value(f, p) }
    if id >= FW_VAR() && id <= FW_LAST() {
        if id >= FW_NULL() && id <= FW_NULLPTR() && (next == PU_FAT() || next == PU_OR() || next == PU_ARROW() || next == KW_IF() || (next == PU_RPAR() && f.src.tk.d[p.pos - 1] == PU_LPAR() && f.src.tk.d[p.stat] != KW_LET() && f.src.tk.d[p.stat] != KW_MUT() && f.src.tk.d[p.stat] != KW_FOR())) { return foreign_null(f, p) }
        if id == FW_REF() { let y = foreign_pattern(f, p) ; if y != 0 { return y } }
        if id >= FW_CRATE() && id <= FW_ALLOC() && next == PU_COLON2() { foreign_namespace_drop(f, p) ; return p_pattern_name(f, p, changes) }
    }
    if next == PU_LBRC() { if (name_is_upper(f, id) || id == NM_SELFTYPE()) && foreign_pattern_brace(f, p, p.pos + 1) { next = PU_LPAR() } }
    if next == PU_COLON2() { next = PU_DOT() }
    if next != PU_DOT() && next != PU_LPAR() {
        p_next(f, p)
        mut inner = 0
        if p.k == PU_AT() {
            p_next(f, p)
            inner = p_pattern(f, p)
        }
        // A..B with constants as ends
        if (p.k == PU_DOT2() || p.k == PU_DOT2EQ()) && name_is_upper(f, id) {
            let incl = b2i(p.k == PU_DOT2EQ())
            let low = node3(f.ast, N_NAME(), at, p_to(f, p), id, 0, 0)
            p_next(f, p)
            let high = p_pattern_end(f, p)
            return node3(f.ast, P_RANGE(), at, p_to(f, p), low, high, incl)
        }
        return node3(f.ast, P_BIND(), at, p_to(f, p), id, inner, changes)
    }
    let path = p_path(f, p)
    if p.k == PU_LBRC() { if foreign_pattern_brace(f, p, p.pos) { return foreign_pattern_parts(f, p, at, path) } }
    if p.k != PU_LPAR() || f.src.tnl.d[p.pos] == 1 { return node3(f.ast, P_CTOR(), at, p_to(f, p), path, 0, 0) }
    return p_pattern_parts(f, p, at, path)
}

// ..5 is a pattern, .. alone stands for the rest
fn p_number_next(f: Front, p: Parser) -> bool {
    let next = p_peek(f, p, 1)
    return (next >= TK_INT() && next <= TK_CHAR()) || next == PU_SUB()
}

// Some(x), Circle(r: 0.0, ..), {x, y: other, ..}
fn p_pattern_parts(mut f: Front, mut p: Parser, at: int, path: int) -> int {
    let from = p.work.n
    mut open = 0
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        let start = p_at(f, p)
        if p.k == PU_DOT2() && !p_number_next(f, p) {
            if open == 1 {
                let d = p_err(f, p, 139, start, f.src.te.d[p.pos])
                if d >= 0 { say(f, "a pattern may leave out the other parts with `..` only once") }
            }
            open = 1
            p_next(f, p)
        } else if p_short_here(f, p) {
            p_push(p, p_short_arg(f, p, true))
        } else {
            mut name = 0
            if p_is_word(p.k) && p_peek(f, p, 1) == PU_COLON() {
                name = p_val(f, p)
                p_next(f, p)
                p_next(f, p)
            }
            let x = p_pattern_any(f, p)
            mut short = 0
            if path == 0 && name == 0 {
                if f.ast.k.d[x] == P_BIND() && f.ast.b.d[x] == 0 {
                    name = f.ast.a.d[x]
                    short = 2
                } else {
                    let d = p_err(f, p, 120, start, p_to(f, p))
                    if d >= 0 { say(f, "each part of a structure pattern in braces needs a name, as in `{x, y: other, ..}`") }
                }
            }
            p_push(p, node4(f.ast, N_ARG(), start, p_to(f, p), x, name, 0, short))
        }
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return node3(f.ast, P_CTOR(), at, p_to(f, p), path, p_list(f, p, from), open)
}

// [.., a, ..]
fn p_second_rest(mut f: Front, mut p: Parser) {
    let at = p_at(f, p)
    p_next(f, p)
    if p.k == TK_NAME() { p_next(f, p) }
    let d = p_err(f, p, 139, at, p_to(f, p))
    if d < 0 { return }
    say(f, "`..` stands only once among the parts of a run: where the second one begins, nobody knows")
    fix(f, d, at, p_to(f, p), 0)
    say(f, "_")
}

// [a, b, ..rest, z]
fn p_pattern_run(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let from = p.work.n
    mut open = 0
    mut name = 0
    mut front = 0
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        if p.k == PU_DOT2() && open == 0 && !p_number_next(f, p) {
            open = 1
            p_next(f, p)
            if p.k == TK_NAME() {
                name = p_val(f, p)
                p_next(f, p)
            }
            front = p_list(f, p, from)
        } else {
            if p.k == PU_DOT2() && !p_number_next(f, p) { p_second_rest(f, p) } else { p_push(p, p_pattern_any(f, p)) }
        }
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    let rest = p_list(f, p, from)
    if open == 0 { return node4(f.ast, P_RUN(), at, p_to(f, p), rest, 0, 0, 0) }
    return node4(f.ast, P_RUN(), at, p_to(f, p), front, rest, 1, name)
}
