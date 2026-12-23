// Tokens to the syntax tree: recursive descent with one token in hand.
//
// A function p_... that reads something returns a node and leaves the token behind it in p.pos, p.k. Brackets are put right before
// anything is read (p_pairs, p_mend): where one is missing, a token without text is inserted at the place the indentation shows.
// So the functions below see complete pairs only, and no error spreads beyond the brackets it stands in.
// Files: parse.r (state, brackets, messages, whole files), parse_item.r, parse_stmt.r, parse_expr.r, parse_type.r (types and
// patterns), foreign.r and foreign_*.r (spellings of other languages).

struct Parser {
    pos: int, k: int,                // token in hand and its kind
    base: int, end: int,             // first token of the file and its TK_END
    stop: int,                       // the token that closes what is being read
    mode: int,                       // bits PM_*
    depth: int,                      // how many expressions, types, blocks are open
    stat: int,                       // first token of the present statement
    quiet: int,                      // the last message was about this token: no other one up to it
    open: int, tail: int,            // open = 1: the text may stop anywhere; tail: first token that was added at its end
    cut: int,                        // a token >> whose first half has been used
    file: int,
    high: int,                       // height of the tree that was read since the frame around was opened, see p_frame
    work: Ints,                      // lists under construction, one upon the other
    stack: Ints, mate: Ints, mend: Ints,
    nest: Ints,                      // mode and stop of the brackets around
    own: int,                        // first file of the package in hand; the files before it are the library
    com: int, coms: int,             // comments of the file: the next one that nobody has looked at, the end
    first: int, col: int,            // while brackets are put right: first token of the line and its column
    lev: Ints, opn: Ints, sta: Ints, // by kind of token: level of the operator, its OP_*, 1 when an expression can begin with it, 2 for a sign in front of one
    labels: Ints,                    // names of the loops around
    script: Ints,                    // statements outside of functions
    lift: Ints,                      // declarations found inside of functions
    loose: Ints,                     // documentation that belongs to nothing: start, end; they join the comments at the end
    fo: Foreign
}

fn PM_FLAT() -> int { return 1 }     // inside ( ) and [ ]: a line end means nothing
fn PM_HEAD() -> int { return 2 }     // between if, while, for, match and the {: a brace opens the body
fn PM_COND() -> int { return 4 }     // `let pattern = value` may stand here
fn PM_PROOF() -> int { return 8 }    // in a contract: old(e)
fn PM_TEST() -> int { return 32 }    // a condition: `=` can only mean ==
fn PM_GUARD() -> int { return 16 }   // the condition of an arm: name => is not a closure

fn parser_new(mut f: Front) -> Parser {
    words_new(f.nm)
    mut p = Parser { pos: 0, k: 0, base: 0, end: 0, stop: 0, mode: 0, depth: 0, stat: 0, quiet: 0 - 1, open: 0, tail: 0, cut: 0 - 1, file: 0, high: 0,
                     work: ints_new(1024), stack: ints_new(256), mate: ints_new(1024), mend: ints_new(16), nest: ints_new(64), own: 0, first: 0, col: 0,
                     lev: ints_new(160), opn: ints_new(160), sta: ints_new(160), labels: ints_new(16), script: ints_new(64), lift: ints_new(16),
                     loose: ints_new(16), com: 0, coms: 0, fo: foreign_new(f.nm) }
    ints_fill(p.lev, 160, 0)
    ints_fill(p.opn, 160, 0)
    ints_fill(p.sta, 160, 0)
    p_operators(p)
    return p
}

fn p_operator(mut p: Parser, kind: int, level: int, op: int) {
    p.lev.d[kind] = level
    p.opn.d[kind] = op
}

// Levels: 1 || 2 && 3 comparison 4 range 5 ?? 6 | 7 ^ 8 & 9 shifts 10 sums 11 products 12 as
fn p_operators(mut p: Parser) {
    p_operator(p, PU_LOR(), 1, OP_LOR())
    p_operator(p, PU_LAND(), 2, OP_LAND())
    p_operator(p, PU_EQ2(), 3, OP_EQ())
    p_operator(p, PU_NE(), 3, OP_NE())
    p_operator(p, PU_EQ3(), 3, OP_EQ())
    p_operator(p, PU_NE3(), 3, OP_NE())
    p_operator(p, PU_LT(), 3, OP_LT())
    p_operator(p, PU_LE(), 3, OP_LE())
    p_operator(p, PU_GT(), 3, OP_GT())
    p_operator(p, PU_GE(), 3, OP_GE())
    p_operator(p, KW_IS(), 3, 0)
    p_operator(p, PU_DOT2(), 4, 0)
    p_operator(p, PU_DOT2EQ(), 4, 0)
    p_operator(p, PU_DOT3(), 4, 0)
    p_operator(p, PU_QUEST2(), 5, OP_ELSE())
    p_operator(p, PU_OR(), 6, OP_OR())
    p_operator(p, PU_XOR(), 7, OP_XOR())
    p_operator(p, PU_AND(), 8, OP_AND())
    p_operator(p, PU_SHL(), 9, OP_SHL())
    p_operator(p, PU_SHR(), 9, OP_SHR())
    p_operator(p, PU_ADD(), 10, OP_ADD())
    p_operator(p, PU_SUB(), 10, OP_SUB())
    p_operator(p, PU_WADD(), 10, OP_WADD())
    p_operator(p, PU_WSUB(), 10, OP_WSUB())
    p_operator(p, PU_SADD(), 10, OP_SADD())
    p_operator(p, PU_SSUB(), 10, OP_SSUB())
    p_operator(p, PU_MUL(), 11, OP_MUL())
    p_operator(p, PU_DIV(), 11, OP_DIV())
    p_operator(p, PU_REM(), 11, OP_REM())
    p_operator(p, PU_WMUL(), 11, OP_WMUL())
    p_operator(p, PU_SMUL(), 11, OP_SMUL())
    p_operator(p, KW_AS(), 12, 0)
    for i in irange(TK_NAME(), TK_FOPEN() + 1) { p.sta.d[i] = 1 }
    p.sta.d[KW_FN()] = 1
    p.sta.d[KW_MUT()] = 2
    p.sta.d[KW_IF()] = 1
    p.sta.d[KW_MATCH()] = 1
    p.sta.d[KW_LOOP()] = 1
    p.sta.d[KW_BREAK()] = 1
    p.sta.d[KW_CONTINUE()] = 1
    p.sta.d[KW_RETURN()] = 1
    for i in irange(KW_TRUE(), KW_SELFTYPE() + 1) { p.sta.d[i] = 1 }
    p.sta.d[PU_LPAR()] = 1
    p.sta.d[PU_LBRK()] = 1
    p.sta.d[PU_LBRC()] = 1
    p.sta.d[PU_DOT2()] = 1
    p.sta.d[PU_DOT2EQ()] = 1
    p.sta.d[PU_QUEST()] = 1
    p.sta.d[PU_BANG()] = 2
    p.sta.d[PU_OR()] = 1
    p.sta.d[PU_LOR()] = 1
    p.sta.d[PU_XOR()] = 2
    p.sta.d[PU_INV()] = 2
    p.sta.d[PU_SUB()] = 2
    p.sta.d[PU_AND()] = 2
    p.sta.d[PU_LAND()] = 2
    p.sta.d[PU_MUL()] = 2
    p.sta.d[PU_POW()] = 2
    p.sta.d[PU_ADD()] = 2
    p.sta.d[PU_INC()] = 2
    p.sta.d[PU_DEC()] = 2
    p.sta.d[PU_DOT()] = 1
}

// ---- the token in hand --------------------------------------------------------------------
fn p_next(f: Front, mut p: Parser) {
    if p.pos < p.end { p.pos += 1 }
    p.k = f.src.tk.d[p.pos]
}

fn p_go(f: Front, mut p: Parser, to: int) {
    p.pos = to
    p.k = f.src.tk.d[to]
}

fn p_take(f: Front, mut p: Parser, kind: int) -> bool {
    if p.k != kind { return false }
    p_next(f, p)
    return true
}

// Kind of the token n places ahead
fn p_peek(f: Front, p: Parser, n: int) -> int {
    if p.pos + n >= p.end { return 0 }
    return f.src.tk.d[p.pos + n]
}

fn p_at(f: Front, p: Parser) -> int { return f.src.ts.d[p.pos] }
fn p_val(f: Front, p: Parser) -> int { return f.src.tv.d[p.pos] }

// End of what has been read
fn p_to(f: Front, p: Parser) -> int {
    if p.cut == p.pos || p.pos == p.base { return f.src.ts.d[p.pos] }
    return f.src.te.d[p.pos - 1]
}

// The token in hand begins a new line, and line ends count here
fn p_line(f: Front, p: Parser) -> bool {
    if (p.mode & 1) != 0 { return false }
    return f.src.tnl.d[p.pos] == 1
}

// Nothing stands between the token in hand and the one before
fn p_glued(f: Front, p: Parser) -> bool {
    if p.pos == p.base { return false }
    return f.src.te.d[p.pos - 1] == f.src.ts.d[p.pos]
}

// Number of the name in hand when it is this word, as a condition
fn p_word(f: Front, p: Parser, name: int) -> bool {
    if p.k != TK_NAME() { return false }
    return f.src.tv.d[p.pos] == name
}

// The token that closes the bracket in hand
fn p_mate(p: Parser) -> int { return p.mate.d[p.pos - p.base] }

// A line that begins with token i continues the one above when the token stands only in the middle of something; `- * & |` do when
// a blank is behind them
fn p_goes_on(f: Front, i: int) -> bool {
    let k = f.src.tk.d[i]
    if k < PU_DOT() { return k == KW_AS() || k == KW_IS() || k == KW_ELSE() }
    if k == PU_SUB() || k == PU_MUL() || k == PU_AND() || k == PU_OR() { return f.src.text.d[f.src.te.d[i]] <= 32 }
    if k == PU_BANG() || k == PU_AT() || k == PU_HASH() || k == PU_DOLLAR() || k == PU_QUEST() || k == PU_DOT3() || k == PU_WALRUS() { return false }
    return k != PU_INV() && k != PU_INC() && k != PU_DEC() && k != PU_POW() && k != PU_BSLASH()
}

// ---- brackets --------------------------------------------------------------------------------
fn p_is_opener(k: int) -> bool { return k == PU_LPAR() || k == PU_LBRK() || k == PU_LBRC() || k == TK_FBEGIN() }
fn p_is_closer(k: int) -> bool { return k == PU_RPAR() || k == PU_RBRK() || k == PU_RBRC() || k == TK_FEND() }
fn p_closer_of(k: int) -> int { if k == TK_FBEGIN() { return TK_FEND() } ; return k + 1 }

// Fills p.mate for the whole file; the number of brackets that have no partner
fn p_pairs(f: Front, mut p: Parser) -> int {
    mut n = p.base
    while f.src.tk.d[n] != TK_END() { n += 1 }
    p.end = n
    ints_fill(p.mate, n - p.base + 1, n)
    p.stack.n = 0
    mut odd = 0
    mut i = p.base
    while i < n {
        let k = f.src.tk.d[i]
        if (k >= PU_LPAR() && k <= PU_RBRC()) || k == TK_FBEGIN() || k == TK_FEND() {
            if p_is_opener(k) { ints_push(p.stack, i) } else {
                mut fits = false
                if p.stack.n > 0 { if p_closer_of(f.src.tk.d[p.stack.d[p.stack.n - 1]]) == k { fits = true } }
                if fits {
                    let o = ints_pop(p.stack)
                    p.mate.d[o - p.base] = i
                    p.mate.d[i - p.base] = o
                } else { odd += 1 }
            }
        }
        i += 1
    }
    return odd + p.stack.n
}

fn p_column(f: Front, i: int) -> int {
    let s = f.src.ts.d[i]
    mut q = s
    while q > 0 {
        let c = f.src.text.d[q - 1]
        if c == 10 || c == 0 { break }
        q -= 1
    }
    return s - q
}

// p.mend: what has to change, in order: token, kind of the closing bracket to put before it (0 = the token goes), its opening bracket.
// p.stack: open brackets: token, column where its line begins, first token of its line
fn p_mend_note(mut p: Parser, at: int, kind: int, opener: int) {
    ints_push(p.mend, at)
    ints_push(p.mend, kind)
    ints_push(p.mend, opener)
}

fn p_mend_pop(f: Front, mut p: Parser, at: int) {
    p.stack.n -= 3
    let o = p.stack.d[p.stack.n]
    p_mend_note(p, at, p_closer_of(f.src.tk.d[o]), o)
}

// Words that begin a statement or declaration and never stand inside of ( ) or [ ]
fn p_never_inside(k: int) -> bool {
    if k == KW_FN() || k == KW_LET() || k == KW_FOR() || k == KW_WHILE() || k == KW_PUB() { return true }
    return k == KW_CONST() || k == KW_STATIC() || k == KW_STRUCT() || k == KW_ENUM() || k == KW_TRAIT() || k == KW_IMPL()
}

// The line that begins with token i: does its column say that something above should have been closed?
fn p_mend_line(f: Front, mut p: Parser, i: int, k: int) {
    if p_is_closer(k) { return }
    while p.stack.n > 0 {
        let o = p.stack.d[p.stack.n - 3]
        let inside = f.src.tk.d[o] == PU_LBRC()
        let deeper = p.col > p.stack.d[p.stack.n - 2]
        if inside && deeper { return }
        if !inside && deeper && !p_never_inside(k) { return }
        if k == PU_COMMA() || k == PU_COLON() || p_goes_on(f, i) { return }
        if inside && k == PU_LBRC() { return }
        p_mend_pop(f, p, i)
    }
}

// if (a && (b || c) {   the { ends its line and the bracket was opened behind the word: it is the bracket that is missing
fn p_mend_head(f: Front, mut p: Parser, i: int) {
    if f.src.tnl.d[i + 1] == 0 { return }
    while p.stack.n > 0 {
        let o = p.stack.d[p.stack.n - 3]
        if p.stack.d[p.stack.n - 1] != p.first || f.src.tk.d[o] == PU_LBRC() { return }
        mut w = f.src.tk.d[p.first]
        if w == PU_RBRC() || w == KW_PUB() { w = f.src.tk.d[p.first + 1] }
        if w == KW_ELSE() { w = KW_IF() }
        if w != KW_IF() && w != KW_WHILE() && w != KW_FOR() && w != KW_MATCH() && w != KW_FN() { return }
        let before = f.src.tk.d[i - 1]
        if before == PU_OR() || before == PU_LOR() || before == PU_FAT() || before == KW_ELSE() { return }
        for j in irange(o + 1, i) {
            let t = f.src.tk.d[j]
            if t == KW_IF() || t == KW_MATCH() || t == KW_LOOP() || t == PU_OR() || t == PU_LOR() { return }
        }
        p_mend_pop(f, p, i)
    }
}

// Place in the stack of the bracket that token i closes, -1 when there is none
fn p_mend_find(f: Front, p: Parser, k: int, column: int) -> int {
    mut j = p.stack.n - 3
    mut left = 64
    while j >= 0 && left > 0 {
        let o = p.stack.d[j]
        if p_closer_of(f.src.tk.d[o]) == k && (column < 0 || p.stack.d[j + 1] == column) { return j }
        if k != PU_RBRC() && f.src.tk.d[o] == PU_LBRC() && p.stack.d[j + 2] != p.first { return 0 - 1 }
        if f.src.tk.d[o] == TK_FBEGIN() { return 0 - 1 }
        j -= 3
        left -= 1
    }
    return 0 - 1
}

fn p_mend_close(f: Front, mut p: Parser, i: int, k: int, clever: int) {
    if p.stack.n == 0 { p_mend_note(p, i, 0, i) ; return }
    mut j = 0 - 1
    if clever == 1 && k == PU_RBRC() && i == p.first {
        // a } that begins a line belongs to the { whose line begins in the same column
        j = p_mend_find(f, p, k, p.col)
        if j < 0 {
            if f.src.tk.d[p.stack.d[p.stack.n - 3]] == PU_LBRC() && p.col > p.stack.d[p.stack.n - 2] { p_mend_note(p, i, 0, i) ; return }
        }
    }
    if j < 0 { j = p_mend_find(f, p, k, 0 - 1) }
    if j < 0 {
        // ( closed by ], opened in the same line
        if k != PU_RBRC() && p.stack.d[p.stack.n - 1] == p.first && f.src.tk.d[p.stack.d[p.stack.n - 3]] != PU_LBRC() { p_mend_pop(f, p, i) }
        p_mend_note(p, i, 0, i)
        return
    }
    while p.stack.n > j + 3 { p_mend_pop(f, p, i) }
    p.stack.n = j
}

fn p_mend_scan(f: Front, mut p: Parser, clever: int) -> int {
    p.stack.n = 0
    p.mend.n = 0
    mut i = p.base
    while i <= p.end {
        let k = f.src.tk.d[i]
        if f.src.tnl.d[i] == 1 || i == p.base {
            p.first = i
            p.col = p_column(f, i)
            if clever == 1 { p_mend_line(f, p, i, k) }
        }
        if p_is_opener(k) {
            if clever == 1 && k == PU_LBRC() { p_mend_head(f, p, i) }
            ints_push(p.stack, i)
            ints_push(p.stack, p.col)
            ints_push(p.stack, p.first)
        }
        if p_is_closer(k) { p_mend_close(f, p, i, k, clever) }
        i += 1
    }
    while p.stack.n > 0 { p_mend_pop(f, p, p.end) }
    return p.mend.n
}

// Unbalanced brackets: finds the smallest set of changes, reports them and makes a copy of the tokens with the changes
fn p_mend(mut f: Front, mut p: Parser) {
    let plain = p_mend_scan(f, p, 0)
    mut clever = 0
    mut inner = 0
    for i in irange(0, plain / 3) { if p.mend.d[i * 3] != p.end { inner += 1 } }
    if p.open == 0 || inner > 0 {
        if p_mend_scan(f, p, 1) <= plain { clever = 1 } else { p_mend_scan(f, p, 0) }
    }
    p_mend_tell(f, p, clever)
    let start = f.src.tk.n
    mut m = 0
    mut i = p.base
    while i <= p.end {
        mut stays = true
        while m < p.mend.n && p.mend.d[m] == i {
            let kind = p.mend.d[m + 1]
            if kind == 0 { stays = false } else {
                mut at = f.src.ts.d[i]
                if i > p.base { at = f.src.te.d[i - 1] }
                if i == p.end && p.tail < 0 { p.tail = f.src.tk.n }
                tok(f, kind, at, at, 0, 0)
            }
            m += 3
        }
        if stays { tok(f, f.src.tk.d[i], f.src.ts.d[i], f.src.te.d[i], f.src.tv.d[i], f.src.tnl.d[i]) }
        i += 1
    }
    p.base = start
    f.src.ft.d[p.file] = start
    p_pairs(f, p)
}

// ---- comments that were meant as a division: a // b ---------------------------------------------
// Number of the first comment that begins at or behind this position
fn first_comment(f: Front, at: int) -> int {
    let n = f.src.cs.n
    if n == 0 { return 0 }
    let i = last_below(f.src.cs, 0, n, at)
    if f.src.cs.d[i] < at { return i + 1 }
    return i
}

fn p_only_blanks(f: Front, at: int, to: int) -> bool {
    for i in irange(at, to) { if f.src.text.d[i] != 32 && f.src.text.d[i] != 9 { return false } }
    return true
}

// Is this a number or a name and nothing else?
fn p_one_word(f: Front, at: int, to: int) -> bool {
    if to <= at || to - at > 40 { return false }
    let number = byte_is_digit(f.src.text.d[at])
    for i in irange(at, to) {
        let c = f.src.text.d[i]
        if !byte_is_digit(c) && !byte_is_letter(c) && !(number && c == 46) { return false }
    }
    return true
}

// The value `v` of a statement is followed by a comment that consists of a number or a name: a // 2, a // b
fn p_slash(mut f: Front, mut p: Parser, v: int) {
    while p.com < p.coms && f.src.ct.d[p.com] < p.pos { p.com += 1 }
    if v == 0 || p.com >= p.coms || p.pos == p.base { return }
    let at = f.src.cs.d[p.com]
    if f.src.ct.d[p.com] != p.pos || f.src.text.d[at] != 47 || f.src.text.d[at + 1] != 47 { return }
    let k = f.src.tk.d[p.pos - 1]
    if k != TK_NAME() && k != TK_INT() && k != TK_FLOAT() && k != PU_RPAR() && k != PU_RBRK() { return }
    if !p_only_blanks(f, f.src.te.d[p.pos - 1], at) { return }
    // print(x)    // 6.0: a comment that is set apart is one
    if at - f.src.te.d[p.pos - 1] > 1 { return }
    mut q = at + 2
    mut to = f.src.ce.d[p.com]
    while q < to && f.src.text.d[q] == 32 { q += 1 }
    while to > q && (f.src.text.d[to - 1] == 32 || f.src.text.d[to - 1] == 13) { to -= 1 }
    if !p_one_word(f, q, to) { return }
    mut x = p_last_part(f, v)
    // a part in parentheses ends before the last token
    let end = f.src.te.d[p.pos - 1]
    while f.ast.k.d[x] == N_BIN() && p_loose_op(f.ast.a.d[x]) && f.ast.to.d[x] == end { x = f.ast.c.d[x] }
    if f.ast.k.d[x] >= N_LET() { return }
    // a number, or a name that has been given a value above
    if !byte_is_digit(f.src.text.d[q]) && !p_named_above(f, p, name_of(f.nm, f.src.text.d, q, to - q)) { return }
    mut from = f.ast.at.d[x]
    if f.ast.to.d[x] < end && k == PU_RPAR() { from = f.src.ts.d[p.mate.d[p.pos - 1 - p.base]] }
    let d = err(f, 148, at, to)
    say(f, "`//` begins a comment, and this one looks like the divisor of `")
    say_source(f, from, end)
    say(f, "`")
    why(f, d, at)
    say(f, "`a / b` cuts the part behind the point away, `a.div_floor(b)` rounds down; a comment has more words")
    fix(f, d, from, to, 0)
    p_say_division(f, x, from, end)
    say(f, ".div_floor(")
    say_source(f, q, to)
    say(f, ")")
    fix(f, d, at, at + 2, 0)
    say(f, "/")
}

// a, or (-a) when a point behind it would belong to a part only
fn p_say_division(mut f: Front, x: int, from: int, to: int) {
    let wraps = from == f.ast.at.d[x] && (f.ast.k.d[x] == N_UN() || f.ast.k.d[x] == N_BIN())
    if wraps { say(f, "(") }
    say_source(f, from, to)
    if wraps { say(f, ")") }
}

// Does this name get a value in the tokens before, the nearest thousand?
fn p_named_above(f: Front, p: Parser, id: int) -> bool {
    mut i = p.pos - 1
    let low = max2(p.base + 1, i - 1000)
    while i >= low {
        if f.src.tk.d[i] == TK_NAME() {
            let k = f.src.tk.d[i - 1]
            if f.src.tv.d[i] == id && (k == KW_LET() || k == KW_MUT() || k == KW_FOR() || k == KW_CONST() || k == PU_LPAR() || k == PU_COMMA() || k == PU_OR()) { return true }
        }
        i -= 1
    }
    return false
}

// The value that ends a statement
fn p_last_part(f: Front, s: int) -> int {
    let k = f.ast.k.d[s]
    if k == N_LET() || k == N_ASSIGN() || k == N_TLET() { if f.ast.c.d[s] != 0 { return f.ast.c.d[s] } }
    if (k == N_RETURN() || k == N_DO() || k == N_ASSERT()) && f.ast.a.d[s] != 0 { return f.ast.a.d[s] }
    if k == N_BREAK() && f.ast.b.d[s] != 0 { return f.ast.b.d[s] }
    return s
}

// Operators that hold their sides less tight than a division
fn p_loose_op(op: int) -> bool { return op != OP_MUL() && op != OP_DIV() && op != OP_REM() && op != OP_WMUL() && op != OP_SMUL() }

// The bracket that is missing stands in a comment behind `from` on the same line: the position of its //, or -1
fn p_slash_hides(f: Front, from: int, kind: int) -> int {
    let i = first_comment(f, from)
    if i >= f.src.cs.n { return 0 - 1 }
    let at = f.src.cs.d[i]
    if f.src.text.d[at] != 47 || f.src.text.d[at + 1] != 47 { return 0 - 1 }
    for j in irange(from, at) { if f.src.text.d[j] == 10 { return 0 - 1 } }
    mut q = at + 2
    let to = f.src.ce.d[i]
    while q < to && f.src.text.d[q] == 32 { q += 1 }
    let c = f.src.text.d[q]
    if !byte_is_digit(c) && !byte_is_letter(c) && c != 40 { return 0 - 1 }
    mut want = 41
    if kind == PU_RBRK() { want = 93 }
    if kind == PU_LBRC() { want = 123 }
    if kind == PU_RBRC() { want = 125 }
    while q < to { if f.src.text.d[q] == want { return at } ; q += 1 }
    return 0 - 1
}

fn p_say_slash(mut f: Front, d: int, at: int, kind: int) {
    why(f, d, at)
    say(f, "`//` begins a comment here, so the ")
    say_kind(f, kind)
    say(f, " behind it is not seen; `a / b` divides integers, `a.div_floor(b)` rounds down")
    fix(f, d, at, at + 2, 0)
    put(f.dg.text, 47)
}

// ---- messages about brackets -------------------------------------------------------------------
// The lexer has already complained that a text ends here
fn p_text_broken(f: Front, at: int) -> bool {
    mut i = 0
    while i < f.dg.code.n && i < 64 {
        if f.dg.code.d[i] == 103 && f.dg.to.d[i] == at { return true }
        if f.dg.code.d[i] == 102 && f.dg.at.d[i] >= at && file_of(f, f.dg.at.d[i]) == file_of(f, at) { return true }
        i += 1
    }
    return false
}

fn p_mend_tell(mut f: Front, mut p: Parser, clever: int) {
    mut m = 0
    while m < p.mend.n {
        let i = p.mend.d[m]
        mut last = m
        while last + 3 < p.mend.n && p.mend.d[last + 3] == i && p.mend.d[last + 4] != 0 { last += 3 }
        mut wrong = 0
        if last + 3 < p.mend.n { if p.mend.d[last + 3] == i && p.mend.d[last + 1] != 0 { wrong = 1 } }
        if p.mend.d[m + 1] == 0 { p_tell_stray(f, i) } else {
            if wrong == 1 { p_tell_wrong(f, p, m, i) } else { p_tell_missing(f, p, m, last, clever) }
        }
        m = last + 3 + wrong * 3
    }
}

fn say_kind(mut f: Front, kind: int) {
    put(f.dg.text, 96)
    put_token(f.dg.text, f.nm, kind)
    put(f.dg.text, 96)
}

fn p_tell_stray(mut f: Front, i: int) {
    if i > 0 && p_text_broken(f, f.src.te.d[i - 1]) { return }
    let k = f.src.tk.d[i]
    let d = err(f, 113, f.src.ts.d[i], f.src.te.d[i])
    say(f, "this ")
    say_kind(f, k)
    say(f, " closes nothing")
    mut safe = 0
    if i > 0 && f.src.tk.d[i - 1] == k { safe = 1 }
    fix(f, d, f.src.ts.d[i], f.src.te.d[i], safe)
}

fn p_tell_wrong(mut f: Front, p: Parser, m: int, i: int) {
    let d = err(f, 113, f.src.ts.d[i], f.src.te.d[i])
    say(f, "this ")
    say_kind(f, f.src.tk.d[i])
    say(f, " should be ")
    say_kind(f, p.mend.d[m + 1])
    why(f, d, f.src.ts.d[p.mend.d[m + 2]])
    say(f, "it closes the bracket that was opened here")
    fix(f, d, f.src.ts.d[i], f.src.te.d[i], 1)
    put_token(f.dg.text, f.nm, p.mend.d[m + 1])
}

// Operators between an opening bracket and token i leave more than one place for the closing one
fn p_one_place(f: Front, p: Parser, o: int, i: int) -> int {
    mut inner = 0
    for j in irange(o + 1, i) {
        let k = f.src.tk.d[j]
        if p_is_opener(k) { inner += 1 }
        if p_is_closer(k) { inner -= 1 }
        if inner == 0 && p.lev.d[k] > 0 && k != PU_DOT2() { return 0 }
    }
    return 1
}

fn p_tell_missing(mut f: Front, mut p: Parser, m: int, last: int, clever: int) {
    let i = p.mend.d[m]
    let o = p.mend.d[m + 2]
    if p.open == 1 && f.src.ts.d[i] >= f.src.ts.d[p.end] { return }
    let at = f.src.te.d[i - 1]
    if p_text_broken(f, at) { return }
    if f.src.tk.d[o] == TK_FBEGIN() { return }
    // a text with values that ends nowhere: said by the lexer
    if f.src.tk.d[i - 1] == TK_FCLOSE() && f.src.ts.d[i - 1] == at { return }
    let d = err(f, 112, f.src.ts.d[o], f.src.te.d[o])
    say(f, "this ")
    say_kind(f, f.src.tk.d[o])
    say(f, " is never closed")
    let slash = p_slash_hides(f, f.src.te.d[o], p.mend.d[m + 1])
    if slash >= 0 { p_say_slash(f, d, slash, p.mend.d[m + 1]) ; return }
    why(f, d, at)
    say_kind(f, p.mend.d[m + 1])
    if clever == 1 && i != p.end { say(f, " belongs here, as the next line shows") } else { say(f, " belongs here at the latest") }
    mut safe = 1
    // at the end of the text a part of the program may be missing
    if f.src.tk.d[o] != PU_LBRC() { safe = p_one_place(f, p, o, i) } else { if i == p.end { safe = 0 } }
    mut q = m + 3
    while q <= last && q <= m + 9 {
        why(f, d, f.src.ts.d[p.mend.d[q + 2]])
        say(f, "and this one is open too")
        q += 3
    }
    fix(f, d, at, at, safe)
    q = m
    while q <= last {
        if p.mend.d[q + 1] == PU_RBRC() {
            put(f.dg.text, 10)
            mut first = p.mend.d[q + 2]
            while first > p.base && f.src.tnl.d[first] == 0 { first -= 1 }
            for j in irange(0, p_column(f, first)) { put(f.dg.text, 32) }
        }
        put_token(f.dg.text, f.nm, p.mend.d[q + 1])
        q += 3
    }
}

// ---- messages ------------------------------------------------------------------------------------
// The text ends here and that is allowed
fn p_over(p: Parser) -> bool {
    if p.open == 0 { return false }
    return p.pos >= p.tail - 1
}

// Opens a message; -1 when one about this place has been given already, then nothing may be said
fn p_err(mut f: Front, mut p: Parser, code: int, at: int, to: int) -> int {
    if p.pos <= p.quiet || p_over(p) { return 0 - 1 }
    p.quiet = p.pos
    return err(f, code, at, to)
}

// What stands at the token in hand, for messages
// A repair that writes `s` between the last token and this one, with the blanks that belong around it
fn p_put_in(mut f: Front, p: Parser, d: int, s: str, safe: int) {
    let from = p_to(f, p)
    mut to = from
    if !p_line(f, p) && p.pos < p.stop && p.k != TK_END() { to = f.src.ts.d[p.pos] }
    for i in irange(from, to) { if f.src.text.d[i] != 32 { to = from } }
    fix(f, d, from, to, safe)
    mut before = 40
    if p.pos > p.base { before = f.src.text.d[from - 1] }
    if before != 40 && before != 91 && s[0] != 44 && s[0] != 58 { say(f, " ") }
    say(f, s)
    let c = f.src.text.d[to]
    if !p_line(f, p) && c != 41 && c != 93 && c != 44 && c != 32 && c != 10 && p.k != TK_END() { say(f, " ") }
}

fn say_found(mut f: Front, p: Parser) {
    if p.k == TK_END() { say(f, "the end of the text") ; return }
    if p_line(f, p) { say(f, "the end of the line") ; return }
    let at = f.src.ts.d[p.pos]
    let to = f.src.te.d[p.pos]
    if at == to { say(f, "nothing") ; return }
    if p.k == TK_DOC() { say(f, "a documentation comment") ; return }
    put(f.dg.text, 96)
    if to - at > 40 {
        say_source(f, at, at + 37)
        say(f, "...")
    } else { say_source(f, at, to) }
    put(f.dg.text, 96)
}

// This token has to stand here. Without it a message, and reading goes on as if it were there
fn p_want(mut f: Front, mut p: Parser, kind: int) -> bool {
    if p.k == kind { p_next(f, p) ; return true }
    p_missing(f, p, kind, "")
    return false
}

fn p_missing(mut f: Front, mut p: Parser, kind: int, place: str) {
    mut to = p_to(f, p)
    mut at = p_at(f, p)
    if p_line(f, p) || p.k == TK_END() || p.pos >= p.stop { at = to }
    let d = p_err(f, p, 111, at, max2(at, f.src.te.d[p.pos]))
    if d < 0 { return }
    if at == to { f.dg.to.d[d] = at }
    say_kind(f, kind)
    say(f, " is missing")
    if len(place) > 0 { put(f.dg.text, 32) ; say(f, place) }
    say(f, ", found ")
    say_found(f, p)
    if kind == PU_LBRC() {
        let slash = p_slash_hides(f, to, kind)
        if slash >= 0 { p_say_slash(f, d, slash, kind) ; return }
    }
    fix(f, d, to, to, 0)
    if kind == PU_FAT() || kind == PU_EQ() || kind == KW_IN() || kind == PU_LBRC() { put(f.dg.text, 32) }
    put_token(f.dg.text, f.nm, kind)
}

// ---- finding the way back --------------------------------------------------------------------------
// To the token behind the bracket pair in hand, or behind one token
fn p_hop(f: Front, mut p: Parser) {
    if p_is_opener(p.k) { p_go(f, p, min2(p_mate(p), p.stop)) }
    if p.pos < p.stop { p_next(f, p) }
}

// To the end of the statement: the next line at this depth
fn p_skip_line(f: Front, mut p: Parser) {
    mut going = true
    while going && p.pos < p.stop {
        p_hop(f, p)
        if f.src.tnl.d[p.pos] == 1 || p.k == PU_SEMI() { going = false }
    }
    p.quiet = max2(p.quiet, p.pos - 1)
}

// To the next comma of this list or its end
fn p_skip_item(f: Front, mut p: Parser) {
    while p.pos < p.stop && p.k != PU_COMMA() { p_hop(f, p) }
    p.quiet = max2(p.quiet, p.pos - 1)
}

// Behind an item of a list: a comma or a line end separates it from the next one
fn p_list_next(mut f: Front, mut p: Parser) {
    if p.pos >= p.stop { return }
    if p.k == PU_COMMA() { p_next(f, p) ; return }
    if f.src.tnl.d[p.pos] == 1 { return }
    p_list_junk(f, p)
}

// Is the token in hand surely another item, so that a comma was forgotten? A name with a colon, or a constant behind a constant
fn p_next_item(f: Front, p: Parser) -> bool {
    if p_is_word(p.k) && p_peek(f, p, 1) == PU_COLON() { return true }
    let before = f.src.tk.d[max2(p.pos - 1, 0)]
    return p.k > TK_NAME() && p.k <= TK_FOPEN() && ((before > TK_NAME() && before <= TK_BYTES()) || before == TK_FCLOSE())
}

fn p_list_junk(mut f: Front, mut p: Parser) {
    let to = p_to(f, p)
    let d = p_err(f, p, 114, p_at(f, p), f.src.te.d[p.pos])
    if d >= 0 {
        if p.k == PU_SEMI() { say(f, "items of a list are separated by commas") } else {
            say(f, "a comma or ")
            say_kind(f, f.src.tk.d[p.stop])
            say(f, " is missing before ")
            say_found(f, p)
        }
        if p.k == PU_SEMI() { fix(f, d, p_at(f, p), f.src.te.d[p.pos], 1) } else { fix(f, d, to, to, b2i(p_next_item(f, p))) }
        put(f.dg.text, 44)
    }
    if p.k == PU_SEMI() { p_next(f, p) ; return }
    // something that can begin an item is taken as the next one
    if p.sta.d[p.k] == 0 { p_skip_item(f, p) ; p_take(f, p, PU_COMMA()) }
}

// ---- depth ----------------------------------------------------------------------------------------------
// Two things are limited to 900: p.depth, how often the parser may call itself, and the height of the tree, so that every pass
// that walks over it may call itself too. p.high is the height of what was read since the frame around was opened: a function
// that may run several times inside of another one keeps the old value, sets p.high to 1 and calls p_frame at its end; one
// that runs once for each frame only adds the levels it makes
fn P_DEEPEST() -> int { return 900 }

// Closes a frame that adds `more` levels; true when the tree became too high and has to go
fn p_frame(mut f: Front, mut p: Parser, around: int, more: int, at: int) -> bool {
    let high = p.high + more
    if high > P_DEEPEST() {
        p.quiet = min2(p.quiet, p.pos - 1)
        p_say_deep(f, p, at)
        p.high = max2(around, 1)
        return true
    }
    p.high = max2(around, high)
    return false
}

fn p_say_deep(mut f: Front, mut p: Parser, at: int) {
    let d = p_err(f, p, 130, at, at + 1)
    if d < 0 { return }
    say(f, "this is nested deeper than 900 levels")
    why(f, d, at)
    say(f, "brackets, operators, `else if`, types and patterns count; give a part a name with `let` or make it a function")
    fix(f, d, at, at, 0)
    say(f, "let part = ")
}

// Too deep to go on: leaves everything up to the closing bracket aside
fn p_too_deep(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    p_say_deep(f, p, at)
    p_go(f, p, max2(p.pos, p.stop))
    p.quiet = max2(p.quiet, p.pos)
    return node(f.ast, N_ERROR(), at, p_to(f, p))
}

// Many parts one behind the other: a + b + c, x.f().g(), else if
fn p_too_long(mut f: Front, mut p: Parser) {
    let d = p_err(f, p, 131, p_at(f, p), f.src.te.d[p.pos])
    if d >= 0 {
        say(f, "this expression has more than 900 parts one behind the other")
        fix(f, d, p_at(f, p), p_at(f, p), 0)
        say(f, "let part = ")
    }
    p_skip_item(f, p)
}

// ---- lists --------------------------------------------------------------------------------------------
// Into the brackets in hand and out of them: p.stop becomes their closing one, line ends mean nothing inside
fn p_enter(f: Front, mut p: Parser) {
    ints_push(p.nest, p.mode)
    ints_push(p.nest, p.stop)
    p.stop = p_mate(p)
    p.mode = bor(p.mode & 8, 1)
    p_next(f, p)
}

fn p_leave(f: Front, mut p: Parser) {
    p_go(f, p, p.stop)
    p.stop = ints_pop(p.nest)
    p.mode = ints_pop(p.nest)
    p_next(f, p)
}

fn p_push(mut p: Parser, n: int) { ints_push(p.work, n) }
fn p_list(mut f: Front, mut p: Parser, from: int) -> int { return list_of(f.ast, p.work, from) }

// ---- whole files --------------------------------------------------------------------------------------
fn p_begin(mut f: Front, mut p: Parser, file: int) {
    p.file = file
    p.base = f.src.ft.d[file]
    p.tail = 0 - 1
    p.quiet = 0 - 1
    p.cut = 0 - 1
    p.mode = 0
    p.depth = 0
    p.high = 0
    p.work.n = 0
    p.nest.n = 0
    p.labels.n = 0
    p.script.n = 0
    p.lift.n = 0
    p.loose.n = 0
    p.com = first_comment(f, f.src.starts.d[file])
    p.coms = first_comment(f, file_end(f, file))
    if p.open == 1 { p_open_end(f, p) }
    let odd = p_pairs(f, p)
    if odd > 0 { p_mend(f, p) }
    if p.tail < 0 { p.tail = p.end }
    // the lexer closes a text at the end too
    if p.open == 1 { while p.tail > p.base && f.src.ts.d[p.tail - 1] >= f.src.ts.d[p.end] { p.tail -= 1 } }
    p.quiet = p.base - 1
    p.stop = p.end
    p_go(f, p, p.base)
    foreign_begin(f, p)
}

// The text may stop inside of a literal or a comment: the message of the lexer about that is taken back
fn p_open_end(mut f: Front, p: Parser) {
    let end = file_end(f, p.file)
    mut going = true
    while going && f.dg.code.n > 0 {
        let d = f.dg.code.n - 1
        going = false
        if f.dg.code.d[d] >= 102 && f.dg.code.d[d] <= 105 && f.dg.to.d[d] >= end - 1 {
            diags_drop(f, d)
            going = true
        }
        // half of an escape
        if d < f.dg.code.n && f.dg.code.d[d] == 104 && f.dg.at.d[d] >= end - 12 { diags_drop(f, d) ; going = true }
        if d < f.dg.code.n && f.dg.code.d[d] == 129 {
            if f.dg.xat.d[f.dg.xfirst.d[d]] >= end - 1 { diags_drop(f, d) ; going = true }
        }
        if d < f.dg.code.n && f.dg.code.d[d] == 102 {
            diags_drop(f, d)
            going = true
        }
    }
}

// The declarations of a file as a list; `uses …` in its first line is a D_CLAUSE in front of them. Statements outside of functions become the body of a function `main` with the mark
// RF_SCRIPT. All files of a package should have been through the lexer before the first is parsed: a name that is declared
// anywhere is never taken for one of another language
fn parse_file(mut f: Front, mut p: Parser, file: int) -> int {
    p_begin(f, p, file)
    return p_whole(f, p, 0)
}

// The same for a cell of code mode: statements beside a function `main` are fine
fn parse_cell(mut f: Front, mut p: Parser, file: int) -> int {
    p_begin(f, p, file)
    return p_whole(f, p, 1)
}

fn p_whole(mut f: Front, mut p: Parser, cell: int) -> int {
    mut has_main = 0
    while p.pos < p.end {
        let before = p.pos
        p.high = 0
        if p.k == PU_SEMI() { p_semi(f, p) ; continue }
        if p_file_uses(f, p) { continue }
        if p_item_here(f, p) {
            let d = p_item(f, p)
            if d != 0 {
                if p.k == TK_NAME() && f.ast.k.d[d] == D_STRUCT() { foreign_invariants(f, p, d) }
                p_push(p, d)
                if f.ast.k.d[d] == D_FN() && f.ast.b.d[d] == NM_MAIN() { has_main = d }
            }
            p_item_end(f, p)
        } else {
            p_outside(f, p)
        }
        // what was declared inside stands behind it
        for i in irange(0, p.lift.n) {
            let inner = p.lift.d[i]
            if inner == 0 { continue }
            p_push(p, inner)
            if f.ast.k.d[inner] == D_FN() && f.ast.b.d[inner] == NM_MAIN() { has_main = inner }
        }
        p.lift.n = 0
        if p.pos == before { p_next(f, p) }
    }
    if p.script.n > 0 { p_script(f, p, has_main, cell) }
    foreign_finish(f, p)
    p_loose_docs(f, p)
    say_end(f)
    return p_list(f, p, 0)
}

// Documentation that belongs to nothing becomes a comment, for the formatter
fn p_loose_docs(mut f: Front, p: Parser) {
    mut i = f.src.cs.n - 1
    for more in irange(0, p.loose.n / 2) { ints_push(f.src.cs, 0) ; ints_push(f.src.ce, 0) ; ints_push(f.src.ct, 0) }
    // two sorted lists become one, from the end
    mut j = p.loose.n - 2
    mut to = f.src.cs.n
    while j >= 0 {
        to -= 1
        mut late = i >= 0
        if late { late = f.src.cs.d[i] > p.loose.d[j] }
        if late {
            f.src.cs.d[to] = f.src.cs.d[i]
            f.src.ce.d[to] = f.src.ce.d[i]
            f.src.ct.d[to] = f.src.ct.d[i]
            i -= 1
        } else {
            f.src.cs.d[to] = p.loose.d[j]
            f.src.ce.d[to] = p.loose.d[j + 1]
            f.src.ct.d[to] = p.end
            j -= 2
        }
    }
}

// A statement outside of functions
fn p_outside(mut f: Front, mut p: Parser) {
    let from = p.work.n
    p_statement(f, p)
    let s = p.work.n
    for i in irange(from, s) { ints_push(p.script, p.work.d[i]) }
    p.work.n = from
}

fn p_script(mut f: Front, mut p: Parser, has_main: int, cell: int) {
    let from = p.work.n
    for i in irange(0, p.script.n) { p_push(p, p.script.d[i]) }
    let n = p.script.n
    let at = f.ast.at.d[p.script.d[0]]
    let to = f.ast.to.d[p.script.d[n - 1]]
    let last = p_value_last(f, p, from)
    let body = node3(f.ast, N_BLOCK(), at, to, p_list(f, p, from), last, 0)
    let r = rec_new(f.ast, R_SIZE())
    mut name = NM_MAIN()
    if has_main != 0 {
        name = NM_CELL()
        if cell == 0 { p_beside_main(f, p, has_main, at, to) }
    }
    f.ast.pool.d[r + R_FLAGS()] = RF_SCRIPT()
    if cell != 0 { f.ast.pool.d[r + R_FLAGS()] = RF_SCRIPT() + RF_CELL() }
    f.ast.pool.d[r + R_BODY()] = body
    f.ast.pool.d[r + R_NAME_AT()] = at
    f.ast.pool.d[r + R_HEAD_TO()] = at
    p_push(p, node3(f.ast, D_FN(), at, to, r, name, 0))
}

// Statements beside a function `main`
fn p_beside_main(mut f: Front, mut p: Parser, has_main: int, at: int, to: int) {
    p.quiet = 0 - 1
    let first = p.script.d[0]
    let d = p_err(f, p, 125, at, f.ast.to.d[first])
    if d < 0 { return }
    say(f, "statements stand inside of `main` when the program has one")
    why(f, d, f.ast.at.d[has_main])
    say(f, "`main` is declared here; values for the whole program are constants: `const NAME = value`")
    if f.ast.k.d[first] == N_LET() {
        fix(f, d, at, at + 3, 0)
        say(f, "const")
    } else {
        let body = dec(f.ast, has_main, R_BODY())
        if body != 0 {
            let q = f.ast.to.d[body] - 1
            fix(f, d, q, q, 0)
            say(f, "    ")
            say_source(f, at, f.ast.to.d[first])
            put(f.dg.text, 10)
        }
    }
}
