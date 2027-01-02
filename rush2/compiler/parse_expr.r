// Expressions: operators by precedence climbing, postfix parts, values, closures, texts with values

fn p_expr(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let x = p_binary(f, p, 1)
    if p.k == PU_QUEST() || p.k == KW_IF() || p.k == TK_NAME() || p.k == PU_EQ2() { return foreign_behind(f, p, x, at) }
    return x
}

// Everything held together by operators of level `low` and tighter ones
fn p_binary(mut f: Front, mut p: Parser, low: int) -> int {
    let at = p_at(f, p)
    let around = p.high
    p.high = 1
    mut a = 0
    if p.k == KW_LET() && low < 4 && (p.mode & 4) != 0 { a = p_let_cond(f, p) } else { a = p_unary(f, p) }
    mut count = 0
    while true {
        let k = p.k
        let level = p.lev.d[k]
        if k == PU_EQ() && low <= 3 && p.pos + 1 < p.stop && (p.mode & (PM_COND() + PM_TEST())) != 0 {
            // if a = 2: a condition gives nothing a value
            let q = err(f, 205, p_at(f, p), f.src.te.d[p.pos])
            say(f, "`=` gives a new value; two values are compared with `==`")
            fix(f, q, p_at(f, p), f.src.te.d[p.pos], 1)
            say(f, "==")
            f.src.tk.d[p.pos] = PU_EQ2()
            p.k = PU_EQ2()
            continue
        }
        if level < low || level == 0 {
            if level == 0 && (k == TK_NAME() || k == KW_IN() || k == PU_AT() || k == PU_POW()) {
                let y = foreign_operator(f, p, a, at, low)
                if y != 0 { a = y ; count += 1 ; continue }
            }
            break
        }
        if k == PU_EQ2() { if f.src.tk.d[p.pos + 1] == PU_GT() && f.src.ts.d[p.pos + 1] == f.src.te.d[p.pos] { break } }
        if f.src.tnl.d[p.pos] == 1 && (p.mode & 1) == 0 {
            if !p_goes_on(f, p.pos) { break }
        }
        count += 1
        if p.high + count >= P_DEEPEST() { p_too_long(f, p) ; break }
        if level == 3 { a = p_compare(f, p, a, at) ; continue }
        if level == 4 { a = p_range(f, p, a, at) ; continue }
        if level == 12 { a = p_cast(f, p, a, at) ; count += 1 ; continue }
        p_next(f, p)
        let b = p_binary(f, p, level + 1)
        a = node3(f.ast, N_BIN(), at, p_to(f, p), p.opn.d[k], a, b)
        if level == 1 && p.fo.lets != 0 { if f.ast.at.d[p.fo.lets] >= at { p_let_or(f, p) } }
    }
    p.high += count
    if p.high > P_DEEPEST() { p_frame(f, p, around, 0, at) ; return node(f.ast, N_ERROR(), at, p_to(f, p)) }
    p.high = max2(around, p.high)
    return a
}

// a == b, or a <= b < c as one node; e is Pattern
fn p_compare(mut f: Front, mut p: Parser, first: int, at: int) -> int {
    if p.k == KW_IS() {
        p_next(f, p)
        if p_word(f, p, FW_NOT()) && p.sta.d[p_peek(f, p, 1)] > 0 { return foreign_is_not(f, p, first, at) }
        let pat = p_pattern_any(f, p)
        return node3(f.ast, N_IS(), at, p_to(f, p), first, pat, 0)
    }
    let op = p.opn.d[p.k]
    p_next(f, p)
    foreign_equal(f, p)
    let b = p_binary(f, p, 4)
    if !p_compares(f, p) { return node3(f.ast, N_BIN(), at, p_to(f, p), op, first, b) }
    let from = p.work.n
    p_push(p, first)
    p_push(p, op)
    p_push(p, b)
    while p_compares(f, p) {
        p_push(p, p.opn.d[p.k])
        p_next(f, p)
        foreign_equal(f, p)
        p_push(p, p_binary(f, p, 4))
    }
    return node3(f.ast, N_CHAIN(), at, p_to(f, p), p_list(f, p, from), 0, 0)
}

fn p_compares(f: Front, p: Parser) -> bool {
    if p.lev.d[p.k] != 3 || p.k == KW_IS() { return false }
    // a > 1 ==> b
    if p.k == PU_EQ2() { if f.src.tk.d[p.pos + 1] == PU_GT() && f.src.ts.d[p.pos + 1] == f.src.te.d[p.pos] { return false } }
    return true
}

// a..b, a..=b, a.. ; the lower end is read already or 0
fn p_range(mut f: Front, mut p: Parser, a: int, at: int) -> int {
    let incl = b2i(p.k == PU_DOT2EQ())
    let sign = p.pos
    p_next(f, p)
    if p.k == PU_LT() || f.src.tk.d[sign] == PU_DOT3() { foreign_range(f, p, sign) }
    mut b = 0
    if p_value_here(f, p) { b = p_binary(f, p, 5) }
    return node3(f.ast, N_RANGE(), at, p_to(f, p), a, b, incl)
}

// Can the token in hand begin an expression that belongs to what stands before it?
fn p_value_here(f: Front, p: Parser) -> bool {
    if p.pos >= p.stop || p.sta.d[p.k] == 0 { return false }
    // assert … by exhaust
    if p.k == TK_NAME() { if p_val(f, p) == NM_BY() && p_peek(f, p, 1) == TK_NAME() { return false } }
    if p_line(f, p) { return false }
    if p.k == PU_LBRC() { return (p.mode & 2) == 0 }
    if p.k == TK_NAME() && (p.mode & 2) != 0 {
        // the next clause of a loop or function; `total` is far more often the name of a variable
        let id = p_val(f, p)
        let next = p_peek(f, p, 1)
        if id == NM_INVARIANT() || id == NM_DECREASES() { return p.sta.d[next] == 0 || next == PU_LBRC() }
        if (p.mode & 8) != 0 { return !is_clause_word(id) || id == NM_TOTAL() }
    }
    return true
}

// x as f32: the conversion f32(x)
fn p_cast(mut f: Front, mut p: Parser, a: int, at: int) -> int {
    let word = p_at(f, p)
    p_next(f, p)
    let ty = p_type_base(f, p)
    return foreign_cast(f, p, a, ty, at, word)
}

// ---- prefix ----------------------------------------------------------------------------------------
fn p_unary(mut f: Front, mut p: Parser) -> int {
    if p.depth >= P_DEEPEST() { return p_too_deep(f, p) }
    p.depth += 1
    mut x = 0
    if p.sta.d[p.k] == 2 { x = p_prefix(f, p) } else { x = p_postfix(f, p) }
    p.depth -= 1
    return x
}

fn p_prefix(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let k = p.k
    mut op = 0
    if k == PU_SUB() { op = OP_NEG() }
    if k == PU_BANG() { op = OP_NOT() }
    if k == PU_INV() { op = OP_INV() }
    if op != 0 {
        p_next(f, p)
        let x = p_unary(f, p)
        p.high += 1
        return node3(f.ast, N_UN(), at, p_to(f, p), op, x, 0)
    }
    if k == KW_MUT() {
        p_next(f, p)
        let place = p_unary(f, p)
        p.high += 1
        return node3(f.ast, N_MUT(), at, p_to(f, p), place, 0, 0)
    }
    if k == PU_XOR() {
        p_next(f, p)
        let n = p_binary(f, p, 5)
        p.high += 1
        return node3(f.ast, N_FROMEND(), at, p_to(f, p), n, 0, 0)
    }
    return foreign_prefix(f, p)
}

// ---- postfix ---------------------------------------------------------------------------------------
fn p_postfix(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let x = p_primary(f, p)
    if p.k < PU_LPAR() { return x }
    return p_postfix_on(f, p, x, at)
}

fn p_postfix_on(mut f: Front, mut p: Parser, first: int, at: int) -> int {
    mut x = first
    mut count = 0
    while true {
        let k = p.k
        if p.high + count >= P_DEEPEST() { p_too_long(f, p) ; break }
        count += 1
        if k == PU_DOT() {
            if p_line(f, p) { if p_arm_begins(f, p) { break } }
            x = p_member(f, p, x, at)
            continue
        }
        if p_line(f, p) { break }
        if k == PU_LPAR() {
            let value = b2i(f.ast.k.d[x] == N_FIELD() && f.ast.at.d[x] > at)
            let args = p_args(f, p)
            let callee = x
            x = node3(f.ast, N_CALL(), at, p_to(f, p), x, args, value)
            if f.ast.k.d[callee] == N_NAME() { if f.ast.a.d[callee] == NM_PRINT() || f.ast.a.d[callee] == NM_EPRINT() { x = foreign_print(f, p, x) } }
            continue
        }
        if k == PU_LBRK() { x = p_index(f, p, x, at) ; continue }
        if k == PU_QUEST() {
            let y = p_question(f, p, x, at)
            if y == 0 { break }
            x = y
            continue
        }
        if k == PU_LT() {
            if !p_inst_here(f, p) { break }
            let types = p_type_args(f, p)
            x = node3(f.ast, N_INST(), at, p_to(f, p), x, types, 0)
            continue
        }
        let z = foreign_postfix(f, p, x, at)
        if z == 0 { break }
        x = z
    }
    p.high += count
    return x
}

// .circle => …   in a line of its own is the next arm of a match, not a part of the value above
fn p_arm_begins(f: Front, p: Parser) -> bool {
    mut i = p.pos + 1
    while i < p.stop {
        let k = f.src.tk.d[i]
        if f.src.tnl.d[i] == 1 { return false }
        if k == PU_FAT() { return true }
        if p_is_opener(k) { i = max2(i, p.mate.d[i - p.base]) }
        i += 1
    }
    return false
}

fn p_question(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    let y = foreign_question(f, p, x, at)
    if y == 0 - 1 { return 0 }
    if y != 0 { return y }
    p_next(f, p)
    return node3(f.ast, N_TRY(), at, p_to(f, p), x, 0, 0)
}

// x.name, t.0; of t.0.1 the lexer makes the number 0.1
fn p_member(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    p_next(f, p)
    let k = p.k
    if k == TK_NAME() || (k >= KW_FN() && k <= KW_LAST()) {
        let id = p_val(f, p)
        let y = foreign_member(f, p, x, at, id)
        if y != 0 { return y }
        p_next(f, p)
        return node3(f.ast, N_FIELD(), at, p_to(f, p), x, id, 0)
    }
    if k == TK_INT() {
        p_next(f, p)
        return node3(f.ast, N_TUPAT(), at, p_to(f, p), x, f.src.tv.d[p.pos - 1], 0)
    }
    if k == TK_FLOAT() {
        let s = p_at(f, p)
        let e = f.src.te.d[p.pos]
        p_next(f, p)
        mut q = s
        mut a = 0
        while q < e && digit_value(f.src.text.d[q]) < 10 {
            a = a * 10 + digit_value(f.src.text.d[q])
            q += 1
        }
        let part = node3(f.ast, N_TUPAT(), at, q, x, a & 65535, 0)
        q += 1
        mut b = 0
        let digits = q
        while q < e && digit_value(f.src.text.d[q]) < 10 {
            b = b * 10 + digit_value(f.src.text.d[q])
            q += 1
        }
        if q == e && digits < e { return node3(f.ast, N_TUPAT(), at, e, part, b & 65535, 0) }
        return part
    }
    p_no_name(f, p, "a field or method")
    return node3(f.ast, N_FIELD(), at, p_to(f, p), x, 0, 0)
}

// (a, name: b, same:, ..rest) as a list of N_ARG
fn p_args(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        p_push(p, p_arg(f, p))
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return p_list(f, p, from)
}

// name: before a comma or closing parenthesis is short for name: name.
// The inner identifier has its own source span for diagnostics and AD.
fn p_short_arg(mut f: Front, mut p: Parser, binding: bool) -> int {
    let at = p_at(f, p)
    let name = p_val(f, p)
    p_next(f, p)
    let x = node3(f.ast, if binding { P_BIND() } else { N_NAME() }, at, p_to(f, p), name, 0, 0)
    p_next(f, p)
    return node4(f.ast, N_ARG(), at, p_to(f, p), x, name, 0, 1)
}

fn p_short_here(f: Front, p: Parser) -> bool {
    return p.k == TK_NAME() && p_val(f, p) != NM_WILD() && p_peek(f, p, 1) == PU_COLON() && (p.pos + 2 == p.stop || p_peek(f, p, 2) == PU_COMMA())
}

fn p_arg(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    if p.k == PU_DOT2() {
        p_next(f, p)
        let old = p_expr(f, p)
        return node3(f.ast, N_ARG(), at, p_to(f, p), old, 0, 1)
    }
    mut name = 0
    if p_peek(f, p, 1) == PU_COLON() && (p.k == TK_NAME() || (p.k >= KW_FN() && p.k <= KW_LAST())) {
        if p_short_here(f, p) { return p_short_arg(f, p, false) }
        name = p_val(f, p)
        p_next(f, p)
        p_next(f, p)
    }
    mut x = p_expr(f, p)
    if name == 0 && p.k == PU_EQ() { return foreign_named_arg(f, p, x, at) }
    if p.k == KW_FOR() && p.pos < p.stop { x = foreign_rule_arg(f, p, x, at) }
    return node3(f.ast, N_ARG(), at, p_to(f, p), x, name, 0)
}

// Expressions between the brackets in hand as a list
fn p_exprs(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        p_push(p, p_expr(f, p))
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return p_list(f, p, from)
}

// The indices between the brackets in hand
fn p_slices(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        let at = p_at(f, p)
        mut x = 0
        if p.k != PU_COLON() { x = p_expr(f, p) }
        if p.k == PU_COLON() && p.pos < p.stop { x = foreign_slice(f, p, x, at) }
        p_push(p, x)
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return p_list(f, p, from)
}

fn p_index(mut f: Front, mut p: Parser, x: int, at: int) -> int {
    let open = p.pos
    let y = foreign_default(f, p, x, at)
    if y != 0 { return y }
    let list = p_slices(f, p)
    if list == 0 {
        p.pos = open + 1
        p_no_value(f, p)
        p_go(f, p, p.mate.d[open - p.base] + 1)
    }
    return node3(f.ast, N_INDEX(), at, p_to(f, p), x, list, 0)
}

// f<int>(x), List<int>.new(): a list of types between < and >, no blank in front of it, and ( or . behind it. Anything else compares
fn p_inst_here(f: Front, p: Parser) -> bool {
    if !p_glued(f, p) { return false }
    mut i = p.pos + 1
    mut open = 1
    mut left = 256
    while open > 0 && left > 0 && i < p.stop && (p.open == 0 || i < p.tail) {
        let k = f.src.tk.d[i]
        if k == PU_LT() { open += 1 } else { if k == PU_GT() { open -= 1 } else { if k == PU_SHR() { open -= 2 } else {
            if k == PU_LPAR() || k == PU_LBRK() { i = max2(i, p.mate.d[i - p.base]) } else { if !p_in_types(k) { return false } }
        } } }
        i += 1
        left -= 1
    }
    // the text may stop between the arguments
    if open > 0 && p.open == 1 && i >= p.tail && left > 0 { return true }
    if open != 0 { return false }
    let next = f.src.tk.d[i]
    // no value begins with ) ] or a comma: a type in the place of an argument
    if next == PU_DOT() || next == PU_COLON2() || next == PU_RPAR() || next == PU_COMMA() || next == PU_RBRK() { return true }
    if f.src.tnl.d[i] == 1 && (p.mode & 1) == 0 { return false }
    // S<int> { a: 1 } of other languages
    return next == PU_LPAR() || (next == PU_LBRC() && (p.mode & 2) == 0)
}

fn p_in_types(k: int) -> bool {
    if k == TK_NAME() || k == TK_INT() || k == PU_COMMA() || k == PU_DOT() || k == PU_COLON2() || k == PU_QUEST() || k == PU_QUEST2() { return true }
    return k == KW_FN() || k == KW_MUT() || k == KW_SELFTYPE() || k == PU_ARROW() || k == PU_BANG() || k == TK_LIFE() || k == PU_AND() || p_is_sum(k)
}

// ---- values -------------------------------------------------------------------------------------------
fn p_primary(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let k = p.k
    if k == TK_NAME() {
        let id = f.src.tv.d[p.pos]
        if (p.mode & PM_HEAD()) == 0 && p_peek(f, p, 1) == PU_LBRC() && name_is(f.nm, id, "select") { return p_select(f, p) }
        if id < p.fo.known {
            mut x = 0
            if id == NM_NOTHING() { p_next(f, p) ; return node(f.ast, N_NONE(), at, p_to(f, p)) }
            if id <= NM_LAST() { x = p_word_value(f, p, id) } else { x = foreign_word(f, p, id) }
            if x != 0 { return x }
        }
        p_next(f, p)
        if p.k == PU_FAT() || p.k == PU_BANG() {
            let y = foreign_after_name(f, p, id, at)
            if y != 0 { return y }
        }
        return node3(f.ast, N_NAME(), at, f.src.te.d[p.pos - 1], id, 0, 0)
    }
    if k <= TK_BYTES() || k == TK_FOPEN() { if k != TK_END() { return p_literal(f, p, k) } }
    if k == PU_LPAR() { return p_paren(f, p) }
    if k == PU_LBRK() { return p_array(f, p) }
    if k == KW_IF() { return p_if(f, p) }
    if k == KW_SELF() || k == KW_SELFTYPE() {
        p_next(f, p)
        return node3(f.ast, N_NAME(), at, p_to(f, p), f.src.tv.d[p.pos - 1], 0, 0)
    }
    if k == KW_TRUE() || k == KW_FALSE() { p_next(f, p) ; return node3(f.ast, N_BOOL(), at, p_to(f, p), b2i(k == KW_TRUE()), 0, 0) }
    if k == PU_OR() || k == PU_LOR() { return p_closure(f, p, at) }
    if k == KW_MATCH() { return p_match(f, p) }
    if k == PU_LBRC() && (p.mode & 2) == 0 { return p_braces(f, p) }
    return p_primary_rest(f, p, k)
}

fn p_primary_rest(mut f: Front, mut p: Parser, k: int) -> int {
    let at = p_at(f, p)
    if k == KW_RETURN() {
        p_next(f, p)
        mut v = 0
        if p_value_here(f, p) { v = p_expr(f, p) }
        p.high += 1
        return node3(f.ast, N_RETURN(), at, p_to(f, p), v, 0, 0)
    }
    if k == KW_BREAK() || k == KW_CONTINUE() { return p_break(f, p, k) }
    if k == KW_LOOP() {
        let y = p_loop(f, p, at, 0)
        p.high += 1
        return y
    }
    if k == PU_DOT2() || k == PU_DOT2EQ() {
        let y = p_range(f, p, 0, at)
        p.high += 1
        return y
    }
    if k == PU_DOT() && p_peek(f, p, 1) == TK_NAME() { return p_dot_name(f, p) }
    if k == PU_QUEST() {
        p_next(f, p)
        mut name = 0
        if p.k == TK_NAME() && p_glued(f, p) {
            name = p_val(f, p)
            p_next(f, p)
        }
        return node3(f.ast, N_HOLE(), at, p_to(f, p), name, 0, 0)
    }
    let x = foreign_primary(f, p, k)
    if x != 0 { return x }
    return p_no_value(f, p)
}

// { in the place of an expression: a map or a block
fn p_braces(mut f: Front, mut p: Parser) -> int {
    if p_map_here(f, p) { return p_map(f, p) }
    // {} is an empty map where a value is wanted, and a block as a statement
    if p_mate(p) == p.pos + 1 && p.pos != p.stat { return p_map(f, p) }
    return p_block(f, p)
}

// Is there a `:` behind the first expression in the braces? No statement looks like this, except a loop with a name
fn p_map_here(f: Front, p: Parser) -> bool {
    let end = p_mate(p)
    mut i = p.pos + 1
    if f.src.tk.d[i + 1] == PU_COLON() && p_is_word(f.src.tk.d[i]) { return i + 1 < end && !p_loop_behind(f, i + 2) }
    // operands and operators in turn; `assert forall x: u8` are two words in a row
    mut left = 40
    mut value = false
    while i < end && left > 0 {
        let k = f.src.tk.d[i]
        if k == PU_COLON() { return value }
        if i > p.pos + 1 && f.src.tnl.d[i] == 1 { return false }
        if k == PU_LPAR() || k == PU_LBRK() { i = p.mate.d[i - p.base] ; value = true } else {
            if k == PU_DOT() || k == PU_SUB() || k == PU_ADD() || k == PU_MUL() { value = false } else {
                if value { return false }
                value = true
                if k == TK_FOPEN() { i = p_ftext_end(f, i, end) } else {
                    if k > TK_BYTES() && k != TK_NAME() && (k < KW_TRUE() || k > KW_SELFTYPE()) { return false }
                }
            }
        }
        i += 1
        left -= 1
    }
    return false
}

fn p_is_word(k: int) -> bool { return k == TK_NAME() || (k >= KW_FN() && k <= KW_LAST()) }

// for, while, loop, par for, strict for
fn p_loop_behind(f: Front, i: int) -> bool {
    let k = f.src.tk.d[i]
    if k == KW_FOR() || k == KW_WHILE() || k == KW_LOOP() { return true }
    if k != TK_NAME() { return false }
    let id = f.src.tv.d[i]
    return (id == NM_PAR() && (f.src.tk.d[i + 1] == KW_FOR() || f.src.tk.d[i + 1] == PU_LPAR())) || (id == NM_STRICT() && f.src.tk.d[i + 1] == KW_FOR())
}

// The token that closes the f-text which token i opens
fn p_ftext_end(f: Front, at: int, end: int) -> int {
    mut depth = 0
    mut i = at
    while i < end {
        let k = f.src.tk.d[i]
        if k == TK_FOPEN() { depth += 1 }
        if k == TK_FCLOSE() { depth -= 1 ; if depth == 0 { return i } }
        i += 1
    }
    return end
}

// {"a": 1, "b": 2}, {a: 1}
fn p_map(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let named = p_is_word(p_peek(f, p, 1)) && p_peek(f, p, 2) == PU_COLON()
    let from = p.work.n
    p_enter(f, p)
    p.mode = p.mode & PM_PROOF()
    while p.pos < p.stop {
        let before = p.pos
        if p.k == TK_DOC() { p_loose(f, p) ; continue }
        let start = p_at(f, p)
        mut key = 0
        if p_is_word(p.k) && p_peek(f, p, 1) == PU_COLON() {
            p_next(f, p)
            key = node3(f.ast, N_NAME(), start, p_to(f, p), f.src.tv.d[p.pos - 1], 0, 0)
            if f.src.tk.d[p.pos - 1] != TK_NAME() { f.ast.a.d[key] = f.src.tk.d[p.pos - 1] - KW_FN() + 1 }
        } else { key = p_expr(f, p) }
        // {(a): 1}
        let inner = b2i(f.ast.k.d[key] == N_NAME() && f.ast.at.d[key] > start)
        p_want(f, p, PU_COLON())
        let v = p_expr(f, p)
        p_push(p, node3(f.ast, N_PAIR(), start, p_to(f, p), key, v, inner))
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    p.high += 2
    return node3(f.ast, N_MAP(), at, p_to(f, p), p_list(f, p, from), b2i(named), 0)
}

// .circle: a variant whose enum is known from the type that is wanted
fn p_dot_name(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    p_next(f, p)
    p_next(f, p)
    return node3(f.ast, N_FIELD(), at, p_to(f, p), 0, f.src.tv.d[p.pos - 1], 0)
}

fn p_no_value(mut f: Front, mut p: Parser) -> int {
    mut at = p_at(f, p)
    mut to = f.src.te.d[p.pos]
    if p_line(f, p) || p.pos >= p.stop || p.k == TK_END() { at = p_to(f, p) ; to = at }
    if p_over(p) { return node(f.ast, N_HOLE(), p_to(f, p), p_to(f, p)) }
    let d = p_err(f, p, 110, at, to)
    if d >= 0 {
        if p.k == KW_LET() || p.k == KW_FOR() || p.k == KW_WHILE() {
            say_found(f, p)
            say(f, " is a statement; an expression is expected here")
            fix(f, d, at, at, 0)
            say(f, "{ ")
        } else {
            say(f, "an expression is missing here, found ")
            say_found(f, p)
            why(f, d, at)
            say(f, "`?` marks a place that is still open; `rush check` tells what fits there")
            p_put_in(f, p, d, "?", 0)
        }
    }
    return node(f.ast, N_ERROR(), p_to(f, p), p_to(f, p))
}

fn p_literal(mut f: Front, mut p: Parser, k: int) -> int {
    let at = p_at(f, p)
    let v = f.src.tv.d[p.pos]
    if k == TK_FOPEN() { return p_ftext(f, p) }
    p_next(f, p)
    let to = f.src.te.d[p.pos - 1]
    mut x = 0
    if k == TK_INT() { x = node3(f.ast, N_INT(), at, to, v, 0, 0) }
    if k == TK_BIG() { x = node3(f.ast, N_INT(), at, to, v, 1, 0) }
    if k == TK_FLOAT() { x = node3(f.ast, N_FLOAT(), at, to, f.src.fl.d[v * 2], f.src.fl.d[v * 2 + 1], 0) }
    if k == TK_CHAR() { x = node3(f.ast, N_CHAR(), at, to, v, 0, 0) }
    if k == TK_STR() { x = node3(f.ast, N_STR(), at, to, f.src.ls.d[v], f.src.ln.d[v], 0) }
    if k == TK_BYTES() { x = node3(f.ast, N_BYTES(), at, to, f.src.ls.d[v], f.src.ln.d[v], 0) }
    if p.k == TK_SUFFIX() { return foreign_suffix(f, p, x, at) }
    return x
}

// (), (a), (a, b)
fn p_paren(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let y = foreign_paren(f, p)
    if y != 0 { return y }
    let list = p_exprs(f, p)
    let n = list_len(f.ast, list)
    if n == 0 { return node(f.ast, N_UNIT(), at, p_to(f, p)) }
    if n == 1 { return list_at(f.ast, list, 0) }
    p.high += 1
    return node3(f.ast, N_TUPLE(), at, p_to(f, p), list, 0, 0)
}

// [a, b], [x; n]
fn p_array(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let from = p.work.n
    p_enter(f, p)
    mut count = 0
    while p.pos < p.stop {
        let before = p.pos
        p_push(p, p_expr(f, p))
        if p.k == PU_SEMI() && p.work.n == from + 1 {
            p_next(f, p)
            count = p_expr(f, p)
            if p.pos < p.stop { p_list_junk(f, p) }
            break
        }
        if p.k != PU_COMMA() && p.pos < p.stop {
            let y = foreign_in_array(f, p, from, at)
            if y != 0 { return y }
        }
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    p.high += 1
    if count != 0 {
        p.work.n = from
        return node3(f.ast, N_REPEAT(), at, p_to(f, p), p.work.d[from], count, 0)
    }
    return node3(f.ast, N_ARRAY(), at, p_to(f, p), p_list(f, p, from), 0, 0)
}

// ---- if, match --------------------------------------------------------------------------------------------
fn p_if(mut f: Front, mut p: Parser) -> int {
    // the chain of else if is read in a loop, so it may be as long as it likes
    let from = p.work.n
    let first = p_if_one(f, p)
    p_push(p, first)
    mut going = true
    while going {
        going = false
        if p.k != KW_ELSE() && !foreign_else_if(f, p) { break }
        mut other = 0
        let last = p.work.d[p.work.n - 1]
        if p.k == KW_ELSE() { p_next(f, p) }
        if p.k == KW_IF() || foreign_else_if(f, p) {
            other = p_if_one(f, p)
            p_push(p, other)
            going = true
        } else { other = p_body(f, p) }
        f.ast.c.d[last] = other
        if p.high + p.work.n - from >= P_DEEPEST() && going { p_too_long(f, p) ; break }
    }
    p.high += p.work.n - from
    let to = p_to(f, p)
    mut i = from
    while i < p.work.n {
        f.ast.to.d[p.work.d[i]] = to
        i += 1
    }
    p.work.n = from
    return first
}

// if cond { … } without what follows
fn p_if_one(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    p_next(f, p)
    mut kind = N_IF()
    if p.k == KW_CONST() {
        kind = N_CONST_IF()
        p_next(f, p)
    }
    let first = p.pos
    let c = p_head(f, p, PM_COND())
    foreign_parens(f, p, first)
    let b = p_body(f, p)
    return node3(f.ast, kind, at, p_to(f, p), c, b, 0)
}

// let pattern = value inside of a condition
fn p_let_cond(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    p_next(f, p)
    let pat = p_pattern_any(f, p)
    p_want(f, p, PU_EQ())
    let v = p_binary(f, p, 3)
    p.high += 1
    p.fo.lets = node3(f.ast, N_LETCOND(), at, p_to(f, p), pat, v, 0)
    return p.fo.lets
}

// let P = e || c: on the other side of || the names of P have no value
fn p_let_or(mut f: Front, mut p: Parser) {
    let n = p.fo.lets
    let d = p_err(f, p, 342, f.ast.at.d[n], f.ast.to.d[n])
    p.fo.lets = 0
    if d < 0 { return }
    say(f, "`let` cannot stand beside `||`: its names would have no value when only the other side is true")
    fix(f, d, f.ast.at.d[n], f.ast.to.d[n], 0)
    say_source(f, f.ast.at.d[f.ast.b.d[n]], f.ast.to.d[f.ast.b.d[n]])
    say(f, " is ")
    say_source(f, f.ast.at.d[f.ast.a.d[n]], f.ast.to.d[f.ast.a.d[n]])
    fix_title(f, f.dg.xat.n - 1)
    say(f, "ask for the form only")
}

// select { item = channel.recv() => body, timeout(d) => late }
// Capture each channel and the delay exactly once, in source order. The
// short-circuit test stops at the first successful receive. The arm bodies
// are outside the polling loop, so return, break and continue keep their
// ordinary meaning. The names introduced here cannot occur in a source.
fn select_name(mut f: Front, id: int, suffix: str) -> int {
    mut b = bytes_new(32)
    put_str(b, "$select")
    put_int(b, id)
    put_str(b, suffix)
    return name_of(f.nm, b.d, 0, b.n)
}

fn select_var(mut f: Front, anchor: int, name: int) -> int {
    return node3(f.ast, N_NAME(), f.ast.at.d[anchor], f.ast.to.d[anchor], name, 0, 0)
}

fn select_let(mut f: Front, anchor: int, name: int, ty: int, value: int) -> int {
    let at = f.ast.at.d[anchor]
    let to = f.ast.to.d[anchor]
    let pat = node4(f.ast, P_BIND(), at, to, name, 0, b2i(ty == 1), if ty == 2 { 2 } else { 0 })
    return node3(f.ast, N_LET(), at, to, pat, 0, value)
}

fn select_call(mut f: Front, a: int, name: int, method: str, first: int, second: int) -> int {
    let at = f.ast.at.d[a]
    let to = f.ast.to.d[a]
    let obj = select_var(f, a, name)
    let field = node3(f.ast, N_FIELD(), at, to, obj, name_of_str(f.nm, method), 0)
    mut args = 0
    if first != 0 {
        let v = select_var(f, a, first)
        let arg = node3(f.ast, N_ARG(), at, to, v, 0, 0)
        if second == 0 { args = list_one(f.ast, arg) } else {
            let w = select_var(f, a, second)
            let change = node3(f.ast, N_MUT(), at, to, w, 0, 0)
            let other = node3(f.ast, N_ARG(), at, to, change, 0, 0)
            args = rec_new(f.ast, 3)
            f.ast.pool.d[args] = 2
            f.ast.pool.d[args + 1] = arg
            f.ast.pool.d[args + 2] = other
        }
    }
    return node3(f.ast, N_CALL(), at, to, field, args, 0)
}

fn select_do(mut f: Front, mut p: Parser, x: int) {
    p_push(p, node3(f.ast, N_DO(), f.ast.at.d[x], f.ast.to.d[x], x, 0, 0))
}

fn select_choose(mut f: Front, arms: Ints, late: int) -> int {
    mut answer = if late == 0 { 0 } else { f.ast.c.d[late] }
    mut j = arms.n
    while j > 0 {
        j -= 1
        let a = arms.d[j]
        let src = f.ast.b.d[a]
        let id = select_name(f, a, "r")
        let pat = f.ast.a.d[a]
        let value = select_call(f, src, id, "received", 0, 0)
        let binding = node3(f.ast, N_LET(), f.ast.at.d[pat], f.ast.to.d[src], pat, 0, value)
        let stmts = list_one(f.ast, binding)
        let body = node3(f.ast, N_BLOCK(), f.ast.at.d[a], f.ast.to.d[a], stmts, f.ast.c.d[a], 0)
        if answer == 0 { answer = body } else {
            let chosen = select_call(f, src, id, "selected", 0, 0)
            answer = node3(f.ast, N_IF(), f.ast.at.d[a], f.ast.to.d[answer], chosen, body, answer)
        }
    }
    return answer
}

fn select_body(mut f: Front, mut p: Parser, at: int, from: int, arms: Ints, late: int) -> int {
    let first = arms.d[0]
    let src = f.ast.b.d[first]
    let watch = select_name(f, first, "w")
    let start = select_call(f, src, select_name(f, first, "r"), "begin_select", 0, 0)
    p_push(p, select_let(f, src, watch, 1, start))
    if late != 0 { select_do(f, p, select_call(f, f.ast.b.d[late], watch, "bound", select_name(f, late, "d"), 0)) }
    mut cond = 0
    for i in irange(0, arms.n) {
        let a = arms.d[i]
        let x = select_call(f, f.ast.b.d[a], select_name(f, a, "r"), "pending", select_name(f, a, "c"), watch)
        cond = if cond == 0 { x } else { node3(f.ast, N_BIN(), at, p_to(f, p), OP_LAND(), cond, x) }
    }
    let wait = select_call(f, src, watch, if late == 0 { "wait_next" } else { "before_timeout" }, 0, 0)
    cond = node3(f.ast, N_BIN(), at, p_to(f, p), OP_LAND(), cond, wait)
    let empty = node(f.ast, N_BLOCK(), at, p_to(f, p))
    p_push(p, node3(f.ast, N_WHILE(), at, p_to(f, p), cond, 0, empty))
    select_do(f, p, select_call(f, src, watch, "finish_select", 0, 0))
    for i in irange(0, arms.n) {
        let a = arms.d[i]
        select_do(f, p, select_call(f, f.ast.b.d[a], select_name(f, a, "r"), "withdraw", select_name(f, a, "c"), 0))
    }
    let answer = select_choose(f, arms, late)
    return node3(f.ast, N_BLOCK(), at, p_to(f, p), p_list(f, p, from), answer, 0)
}

fn p_select(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let from = p.work.n
    let stat = p.stat
    mut arms = ints_new(4)
    mut source = ints_new(4)
    mut late = 0
    p_next(f, p)
    p_enter(f, p)
    p.mode = p.mode & PM_PROOF()
    while p.pos < p.stop {
        if p.k == PU_COMMA() { p_next(f, p) ; continue }
        if p.k == PU_SEMI() { p_semi(f, p) ; continue }
        if p.k == TK_DOC() { p_loose(f, p) ; continue }
        let begin = p.pos
        p.stat = p.pos
        let start = p_at(f, p)
        let timed = p.k == TK_NAME() && name_is(f.nm, p_val(f, p), "timeout") && p_peek(f, p, 1) == PU_LPAR()
        mut pat = 0
        if !timed { pat = p_pattern(f, p) ; p_want(f, p, PU_EQ()) }
        let rhs = p_expr(f, p)
        let target = f.ast.a.d[rhs]
        let args = f.ast.b.d[rhs]
        mut expr = 0
        if f.ast.k.d[rhs] == N_CALL() {
            if timed {
                if list_len(f.ast, args) == 1 && f.ast.k.d[target] == N_NAME() {
                    let arg = list_at(f.ast, args, 0)
                    if f.ast.b.d[arg] == 0 && f.ast.c.d[arg] == 0 { expr = f.ast.a.d[arg] }
                }
            } else if f.ast.k.d[target] == N_FIELD() && list_len(f.ast, args) == 0 {
                if name_is(f.nm, f.ast.b.d[target], "recv") { expr = f.ast.a.d[target] }
            }
        }
        if expr == 0 || (timed && late != 0) {
            if p_err(f, p, 111, start, p_to(f, p)) >= 0 {
                if timed && late != 0 { say(f, "a select can have only one timeout") }
                else { say(f, "expected a receive arm like `x = ch.recv() => ...` or `timeout(duration) => ...`") }
            }
        }
        p_want(f, p, PU_FAT())
        let body = p_small(f, p)
        let a = node4(f.ast, N_ARM(), start, p_to(f, p), pat, expr, body, rhs)
        ints_push(source, a)
        if expr != 0 {
            if timed {
                late = a
                p_push(p, select_let(f, expr, select_name(f, a, "d"), 0, expr))
            } else {
                let channel = select_name(f, a, "c")
                p_push(p, select_let(f, expr, channel, 2, expr))
                let reserve = select_call(f, expr, channel, "select_recv", 0, 0)
                p_push(p, select_let(f, expr, select_name(f, a, "r"), 1, reserve))
                ints_push(arms, a)
            }
        }
        if p.pos == begin { p_next(f, p) }
        if p.pos < p.stop && p.k != PU_COMMA() && p.k != PU_SEMI() && f.src.tnl.d[p.pos] == 0 {
            if f.src.tk.d[p.pos - 1] != PU_RBRC() || f.ast.k.d[body] != N_BLOCK() { p_arm_junk(f, p) }
        }
    }
    if arms.n == 0 && (source.n == 0 || late != 0) { if p_err(f, p, 111, at, p_to(f, p)) >= 0 { say(f, "a select needs a receive arm") } }
    p_leave(f, p)
    p.stat = stat
    if arms.n == 0 { p.work.n = from ; return node(f.ast, N_ERROR(), at, p_to(f, p)) }
    if p_frame(f, p, 1, arms.n + 4, at) { p.work.n = from ; return node(f.ast, N_ERROR(), at, p_to(f, p)) }
    let result = select_body(f, p, at, from, arms, late)
    f.ast.c.d[result] = list_of(f.ast, source, 0)
    return result
}

fn p_match(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    p_next(f, p)
    let first = p.pos
    let v = p_head(f, p, 0)
    foreign_parens(f, p, first)
    if p.k != PU_LBRC() {
        p_missing(f, p, PU_LBRC(), "before the arms")
        p_skip_line(f, p)
        return node3(f.ast, N_MATCH(), at, p_to(f, p), v, 0, 0)
    }
    let list = p_arms(f, p)
    p.high += 4
    return node3(f.ast, N_MATCH(), at, p_to(f, p), v, list, 0)
}

fn p_arms(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    let stat = p.stat
    p_enter(f, p)
    p.mode = p.mode & PM_PROOF()
    while p.pos < p.stop {
        let before = p.pos
        if p.k == PU_SEMI() { p_semi(f, p) ; continue }
        if p.k == PU_COMMA() { p_next(f, p) ; continue }
        if p.k == TK_DOC() { p_loose(f, p) ; continue }
        p.stat = p.pos
        p_push(p, p_arm(f, p))
        if p.pos < p.stop && p.k != PU_COMMA() && p.k != PU_SEMI() && f.src.tnl.d[p.pos] == 0 {
            // only behind a block the comma may be missing
            if f.src.tk.d[p.pos - 1] != PU_RBRC() || f.ast.k.d[f.ast.c.d[p.work.d[p.work.n - 1]]] != N_BLOCK() { p_arm_junk(f, p) }
        }
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    p.stat = stat
    return p_list(f, p, from)
}

fn p_arm_junk(mut f: Front, mut p: Parser) {
    if p.sta.d[p.k] > 0 { p_list_junk(f, p) ; return }
    p_behind(f, p)
}

fn p_arm(mut f: Front, mut p: Parser) -> int {
    foreign_case(f, p)
    let at = p_at(f, p)
    let pat = p_pattern_any(f, p)
    mut guard = 0
    if p.k == KW_IF() {
        p_next(f, p)
        guard = p_head(f, p, PM_COND() + PM_GUARD())
    }
    let arrow = p.k != PU_FAT() && foreign_arm_sign(f, p)
    if !arrow && !p_want(f, p, PU_FAT()) {
        if !p_value_here(f, p) && p.k != PU_LBRC() {
            p_skip_line(f, p)
            return node3(f.ast, N_ARM(), at, p_to(f, p), pat, guard, node(f.ast, N_ERROR(), p_to(f, p), p_to(f, p)))
        }
    }
    let body = p_small(f, p)
    return node3(f.ast, N_ARM(), at, p_to(f, p), pat, guard, body)
}

// break label value, continue label
fn p_break(mut f: Front, mut p: Parser, k: int) -> int {
    let at = p_at(f, p)
    p_next(f, p)
    mut label = 0
    if p.k == TK_NAME() && !p_line(f, p) {
        let id = p_val(f, p)
        for i in irange(0, p.labels.n) { if p.labels.d[i] == id { label = id } }
        if label != 0 || k == KW_CONTINUE() {
            label = id
            p_next(f, p)
        }
    }
    if label == 0 { label = foreign_label(f, p) }
    if k == KW_CONTINUE() { return node3(f.ast, N_CONTINUE(), at, p_to(f, p), label, 0, 0) }
    mut v = 0
    if p_value_here(f, p) { v = p_expr(f, p) }
    p.high += 1
    return node3(f.ast, N_BREAK(), at, p_to(f, p), label, v, 0)
}

// ---- closures ------------------------------------------------------------------------------------------------
fn p_closure(mut f: Front, mut p: Parser, at: int) -> int {
    let from = p.work.n
    if p.k == PU_LOR() { p_next(f, p) } else {
        p_next(f, p)
        while p.k != PU_OR() && p.pos < p.stop {
            let start = p_at(f, p)
            mut changes = 0
            if p_take(f, p, KW_MUT()) { changes = 1 }
            let begin = f.ast.k.n
            let pat = p_pattern(f, p)
            p_runs(f, begin)
            mut ty = 0
            p.fo.bars = 1
            if p_take(f, p, PU_COLON()) { ty = p_type(f, p) }
            p.fo.bars = 0
            p_push(p, node3(f.ast, N_CPAR(), start, p_to(f, p), pat, ty, changes))
            if p.k != PU_COMMA() { break }
            p_next(f, p)
        }
        p_want(f, p, PU_OR())
    }
    mut r = 0
    if p_take(f, p, PU_ARROW()) { r = p_type(f, p) }
    let list = p_list(f, p, from)
    let body = p_small(f, p)
    p.high += 3
    return node3(f.ast, N_CLOSURE(), at, p_to(f, p), list, r, body)
}

// ---- words with a meaning in their position --------------------------------------------------------------------
// 0 when the word is an ordinary name here
fn p_word_value(mut f: Front, mut p: Parser, id: int) -> int {
    let at = p_at(f, p)
    let next = p_peek(f, p, 1)
    if (id >= NM_SUM() && id <= NM_ALL()) || (id >= NM_ARGMIN() && id <= NM_SOFTMAX()) {
        if next == PU_LBRK() && f.src.ts.d[p.pos + 1] == f.src.te.d[p.pos] { return p_reduce(f, p, id) }
        return 0
    }
    if id == NM_SPAWN() {
        if p.sta.d[next] == 0 || f.src.tnl.d[p.pos + 1] == 1 || next == PU_DOT2() || next == PU_DOT() { return 0 }
        p_next(f, p)
        let x = p_spawned(f, p)
        p.high += 1
        return node3(f.ast, N_SPAWN(), at, p_to(f, p), x, 0, 0)
    }
    if id == NM_FORALL() || id == NM_EXISTS() {
        if next != TK_NAME() { return 0 }
        return p_quant(f, p, at)
    }
    if id == NM_OLD() && (p.mode & 8) != 0 && next == PU_LPAR() {
        p_next(f, p)
        let list = p_exprs(f, p)
        if list_len(f.ast, list) != 1 { return 0 }
        p.high += 1
        return node3(f.ast, N_OLD(), at, p_to(f, p), list_at(f.ast, list, 0), 0, 0)
    }
    if (p.mode & 2) != 0 {
        // if let Err(e) = attempt { … } {   a second brace opens the body
        if next != PU_LBRC() || (id != NM_ATTEMPT() && id != NM_REGION() && id != NM_SCOPE()) { return 0 }
        let after = min2(p.mate.d[p.pos + 1 - p.base] + 1, p.end)
        if f.src.tk.d[after] != PU_LBRC() || f.src.tnl.d[after] == 1 { return 0 }
    }
    if next == PU_LBRC() && (id == NM_ATTEMPT() || id == NM_REGION() || id == NM_SCOPE()) && (f.src.tnl.d[p.pos + 1] == 0 || (p.mode & 1) != 0) {
        p_next(f, p)
        let b = p_block(f, p)
        p.high += 1
        mut kind = N_SCOPE()
        if id == NM_ATTEMPT() { kind = N_ATTEMPT() }
        if id == NM_REGION() { kind = N_REGION() }
        return node3(f.ast, kind, at, p_to(f, p), b, 0, 0)
    }
    if id == NM_SCOPE() && next == PU_LPAR() {
        let end = p.mate.d[p.pos + 1 - p.base]
        if f.src.tk.d[min2(end + 1, p.end)] != PU_LBRC() { return 0 }
        p_next(f, p)
        let args = p_args(f, p)
        let b2 = p_block(f, p)
        p.high += 2
        return node3(f.ast, N_SCOPE(), at, p_to(f, p), b2, args, 0)
    }
    return foreign_word(f, p, id)
}

// The work of a task: a call, a block; spawn || f(x) means the same as spawn f(x)
fn p_spawned(mut f: Front, mut p: Parser) -> int {
    let x = p_expr(f, p)
    return foreign_spawned(f, p, x)
}

// forall i in 0..n, j in 0..i: P   and   forall x: u8: P
fn p_quant(mut f: Front, mut p: Parser, at: int) -> int {
    let kind = b2i(p_val(f, p) == NM_EXISTS())
    let from = p.work.n
    p_next(f, p)
    while true {
        p_push(p, p_name(f, p, "a quantifier"))
        if p_take(f, p, KW_IN()) { p_push(p, p_binary(f, p, 4)) } else {
            if p_take(f, p, PU_COLON()) { p_push(p, p_type(f, p)) } else {
                p_missing(f, p, KW_IN(), "behind the name")
                p_push(p, node(f.ast, N_ERROR(), p_to(f, p), p_to(f, p)))
            }
        }
        if p.k != PU_COMMA() || p_peek(f, p, 1) != TK_NAME() { break }
        let then = p_peek(f, p, 2)
        // forall i in a, forall j in b: …
        let again = f.src.tv.d[p.pos + 1] == NM_FORALL() + kind && then == TK_NAME()
        if !again && then != KW_IN() && then != PU_COLON() { break }
        p_next(f, p)
        if again { foreign_skip(f, p, 1562, "the word stands once: `forall i in a, j in b: …`") }
    }
    p_want(f, p, PU_COLON())
    mut body = p_expr(f, p)
    let to = p_to(f, p)
    while p.work.n > from {
        p.work.n -= 2
        p.high += 1
        body = node4(f.ast, N_QUANT(), at, to, kind, p.work.d[p.work.n], p.work.d[p.work.n + 1], body)
    }
    return body
}

// sum[k](a[k] * b[k]), max[i in 0..n, j](a[i, j]); 0 when it is an index followed by a call. The parser does not know whether a variable has this name
fn p_reduce(mut f: Front, mut p: Parser, id: int) -> int {
    let at = p_at(f, p)
    let open = p.pos + 1
    let end = p.mate.d[open - p.base]
    if f.src.tk.d[open + 1] != TK_NAME() || f.src.tk.d[min2(end + 1, p.end)] != PU_LPAR() { return 0 }
    let then = f.src.tk.d[open + 2]
    if then != PU_COMMA() && then != PU_RBRK() && then != KW_IN() { return 0 }
    p_next(f, p)
    let list = p_indices(f, p)
    let body = p_exprs(f, p)
    mut x = 0
    if list_len(f.ast, body) == 1 { x = list_at(f.ast, body, 0) } else {
        p.pos -= 1
        p_no_value(f, p)
        p_next(f, p)
        x = node(f.ast, N_ERROR(), p_to(f, p), p_to(f, p))
    }
    p.high += 2
    return node3(f.ast, N_REDUCE(), at, p_to(f, p), id, list, x)
}

// ---- texts with values -------------------------------------------------------------------------------------------
fn p_ftext(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let from = p.work.n
    let quotes = p_val(f, p)
    mut indent = 0
    if quotes == 3 { indent = p_ftext_indent(f, p) }
    p_next(f, p)
    while p.k != TK_FCLOSE() && p.k != TK_END() && p.pos < p.stop {
        if p.k == TK_FTEXT() {
            mut v = p_val(f, p)
            if quotes == 3 { v = p_ftext_part(f, v, indent, b2i(p.work.n == from)) }
            p_push(p, node3(f.ast, N_STR(), p_at(f, p), f.src.te.d[p.pos], f.src.ls.d[v], f.src.ln.d[v], 0))
            p_next(f, p)
            continue
        }
        if p.k != TK_FBEGIN() { p_next(f, p) ; continue }
        p_push(p, p_fvalue(f, p))
    }
    if p.k == TK_FCLOSE() { p_next(f, p) }
    p.high += 2
    return node3(f.ast, N_FSTR(), at, p_to(f, p), p_list(f, p, from), 0, 0)
}

// The indentation of the quotes that close the text in hand
fn p_ftext_indent(f: Front, p: Parser) -> int {
    mut i = p.pos + 1
    while i < p.stop && f.src.tk.d[i] != TK_FCLOSE() {
        if f.src.tk.d[i] == TK_FBEGIN() { i = max2(i, p.mate.d[i - p.base]) }
        i += 1
    }
    if i >= p.stop { return 0 }
    return closing_indent(f, f.src.ts.d[i])
}

// A part of a text between triple quotes as a new literal: every line loses the indentation, the first part its first line end
fn p_ftext_part(mut f: Front, v: int, indent: int, first: int) -> int {
    let s = f.src.ls.d[v]
    let n = f.src.ln.d[v]
    let lit = lit_begin(f)
    mut i = 0
    mut skip = 0
    if first == 1 && n > 0 { if f.src.lits.d[s] == 10 { i = 1 ; skip = indent } }
    while i < n {
        let c = f.src.lits.d[s + i]
        i += 1
        if skip > 0 && (c == 32 || c == 9) { skip -= 1 ; continue }
        skip = 0
        put(f.src.lits, c)
        if c == 10 { skip = indent }
    }
    lit_end(f, lit)
    return lit
}

// {x}, {x:.2}, {x=}
fn p_fvalue(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    p_enter(f, p)
    let x = p_expr(f, p)
    mut echo = 0
    if p.k == PU_EQ() {
        echo = f.src.te.d[p.pos]
        p_next(f, p)
    }
    mut r = 0
    if p.k == TK_FSPEC() {
        // {x:} says nothing
        if f.src.te.d[p.pos] > f.src.ts.d[p.pos] + 1 { r = p_format(f, p) }
        p_next(f, p)
    }
    if echo != 0 {
        if r == 0 { r = rec_new(f.ast, F_SIZE()) }
        f.ast.pool.d[r + F_ECHO()] = echo
    }
    if p.pos < p.stop {
        let d = p_err(f, p, 122, p_at(f, p), f.src.te.d[p.pos])
        if d >= 0 {
            say(f, "one expression stands between the braces of an f-text, then ")
            say_found(f, p)
            fix(f, d, p_at(f, p), f.src.ts.d[p.stop], 0)
        }
    }
    p_leave(f, p)
    return node3(f.ast, N_FMT(), at, p_to(f, p), x, r, 0)
}

fn align_code(c: int) -> int {
    if c == 60 { return 1 }
    if c == 62 { return 2 }
    if c == 94 { return 3 }
    return 0
}

fn byte_is_digit(c: int) -> bool { return c >= 48 && c <= 57 }
fn byte_is_letter(c: int) -> bool { return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95 }

// The format in hand: [[fill]align][+][#][0][width][,][.precision][kind]
fn p_format(mut f: Front, mut p: Parser) -> int { return p_format_at(f, p, f.src.ts.d[p.pos] + 1, f.src.te.d[p.pos]) }

fn p_format_at(mut f: Front, mut p: Parser, from: int, end: int) -> int {
    let r = rec_new(f.ast, F_SIZE())
    mut q = from
    let fill = utf8_at(f.src.text.d, q, p.stack)
    let n = p.stack.d[0]
    if q + n < end && align_code(f.src.text.d[q + n]) != 0 {
        f.ast.pool.d[r + F_FILL()] = max2(fill, 0)
        f.ast.pool.d[r + F_ALIGN()] = align_code(f.src.text.d[q + n])
        q += n + 1
    } else {
        if q < end && align_code(f.src.text.d[q]) != 0 {
            f.ast.pool.d[r + F_ALIGN()] = align_code(f.src.text.d[q])
            q += 1
        }
    }
    if q < end && f.src.text.d[q] == 43 { f.ast.pool.d[r + F_SIGN()] = 1 ; q += 1 }
    if q < end && f.src.text.d[q] == 35 { f.ast.pool.d[r + F_PREFIX()] = 1 ; q += 1 }
    if q + 1 < end && f.src.text.d[q] == 48 { f.ast.pool.d[r + F_ZERO()] = 1 ; q += 1 }
    q = p_format_number(f, p, q, end, r + F_WIDTH())
    if q < end && (f.src.text.d[q] == 44 || f.src.text.d[q] == 95) { f.ast.pool.d[r + F_GROUP()] = f.src.text.d[q] ; q += 1 }
    if q < end && f.src.text.d[q] == 46 { q = p_format_number(f, p, q + 1, end, r + F_PREC()) }
    if q < end {
        let c = f.src.text.d[q]
        if q + 1 == end && (c == 120 || c == 88 || c == 98 || c == 111 || c == 101 || c == 63) { f.ast.pool.d[r + F_KIND()] = c ; return r }
        q = foreign_format(f, p, q, end, r)
    }
    if q < end { p_bad_format(f, p, q, end) }
    return r
}

// Digits, {name}, or name$ of Rust: the node goes to the place `slot` of the pool. Returns the position behind it
fn p_format_number(mut f: Front, mut p: Parser, from: int, end: int, slot: int) -> int {
    mut q = from
    mut v = 0
    while q < end && byte_is_digit(f.src.text.d[q]) {
        v = min2(v * 10 + f.src.text.d[q] - 48, 1000000)
        q += 1
    }
    if q > from && (q == end || f.src.text.d[q] != 36) {
        f.ast.pool.d[slot] = node3(f.ast, N_INT(), from, q, v, 0, 0)
        return q
    }
    q = from
    let brace = q < end && f.src.text.d[q] == 123
    if brace { q += 1 }
    let s = q
    while q < end && (byte_is_letter(f.src.text.d[q]) || byte_is_digit(f.src.text.d[q])) { q += 1 }
    if q == s { return from }
    if q >= end || (brace && f.src.text.d[q] != 125) || (!brace && f.src.text.d[q] != 36) { return from }
    f.ast.pool.d[slot] = node3(f.ast, N_NAME(), s, q, name_of(f.nm, f.src.text.d, s, q - s), 0, 0)
    return q + 1
}

fn p_bad_format(mut f: Front, mut p: Parser, q: int, end: int) {
    let d = p_err(f, p, 126, q, end)
    if d < 0 { return }
    say(f, "this format does not exist: `")
    say_source(f, q, end)
    say(f, "`")
    why(f, d, f.src.ts.d[p.pos])
    say(f, "a format is [[fill]< > ^][+][#][0][width][,][.precision][x X b o e ?], for instance `:>8.2` or `:08x`")
    fix(f, d, q, end, 0)
}
