// Spellings of other languages. The parser asks here where its own grammar has no answer; the answer is the canonical tree and a note
// (codes 1501 to 1599) with the repair of the text. The driver writes the certain repairs and reads the text again until none is left,
// so a form inside of another one may wait for the next round.
// Files: foreign.r (notes, statements, loops), foreign_expr.r (values), foreign_text.r (macros and formats), foreign_item.r
// (declarations, parameters, types, patterns). The words have fixed numbers, FW_* in words.r.

struct Foreign { known: int,         // names below this number may have a meaning in these files
                 test: int,          // the declaration in hand carries #[test]: where that begins, or -1
                 lets: int,          // the last `let` of the condition in hand, its node or 0
                 alias: Ints,        // names that stand for a type here: name, node of the type
                 ed: Ints, edt: Bytes, // places of the repairs in hand, see ed
                 semis: Ints,        // tokens `;` that end a line
                 mine: Ints, seen: int, own: int, // by word: 1 when the package declares it; tokens up to here have been searched for that; the package
                 console: int,       // a possible binding of console, print or eprint: defer console.log to the checker
                 fuel: int,          // how many tokens may still be looked at ahead of the parser
                 plain: int,         // 1 inside of a pattern: a number is a number
                 brace: int,         // the `{` of a body whose first lines were clauses, or -1
                 heads: int,         // 1 while the clauses of a function are read, 2 in `uses …` of a file
                 trait_y: int, self_y: int, // of the impl in hand: the types of the trait and of Self
                 bars: int }         // 1 between the bars of a closure: | is no part of a type

fn foreign_new(mut nm: Names) -> Foreign {
    foreign_words(nm)
    mut mine = ints_new(FW_LAST() + 2)
    ints_fill(mine, FW_LAST() + 1, 0)
    return Foreign { known: FW_KNOWN() + 1, test: 0 - 1, lets: 0, alias: ints_new(16), ed: ints_new(64), edt: bytes_new(256),
                     semis: ints_new(64), mine: mine, seen: 0, own: 0 - 1, console: 0, fuel: 0, plain: 0, brace: 0 - 1, heads: 0, trait_y: 0, self_y: 0, bars: 0 }
}

fn foreign_begin(mut f: Front, mut p: Parser) {
    p.fo.alias.n = 0
    p.fo.ed.n = 0
    p.fo.edt.n = 0
    p.fo.semis.n = 0
    p.fo.plain = 0
    p.fo.bars = 0
    p.fo.brace = 0 - 1
    p.fo.heads = 0
    p.fo.trait_y = 0
    p.fo.test = 0 - 1
    p.fo.fuel = 8 * (p.end - p.base) + 65536
    foreign_declared(f, p)
    foreign_from_lexer(f, p)
}

// Behind the last token of a file
fn foreign_finish(mut f: Front, mut p: Parser) {
    if p.fo.semis.n == 0 { return }
    let base = p.fo.ed.n
    for i in irange(0, p.fo.semis.n) {
        let t = p.fo.semis.d[i]
        mut at = f.src.ts.d[t]
        if t > p.base { if p_only_blanks(f, f.src.te.d[t - 1], at) { at = f.src.te.d[t - 1] } }
        ed(p, at, f.src.te.d[t], "")
    }
    let first = p.fo.semis.d[0]
    foreign_tell(f, p, base, 1503, f.src.ts.d[first], f.src.te.d[first], "the end of a line ends a statement: `;` is not needed there")
}

// Which of the words does the package declare itself? Such a name keeps its meaning
fn foreign_declared(f: Front, mut p: Parser) {
    let n = f.src.tk.n
    if p.fo.own != p.own { ints_fill(p.fo.mine, FW_LAST() + 1, 0) ; p.fo.own = p.own ; p.fo.seen = 0 ; p.fo.console = 0 }
    mut i = p.fo.seen
    if p.own > 0 { i = max2(i, f.src.ft.d[p.own]) }
    while i + 1 < n {
        let k = f.src.tk.d[i]
        i += 1
        if f.src.tk.d[i] != TK_NAME() { continue }
        let id = f.src.tv.d[i]
        if id > FW_LAST() || id < NM_USES() { continue }
        if id == FW_CONSOLE() && (i + 1 == n || f.src.tk.d[i + 1] != PU_DOT()) { p.fo.console = 1 }
        if (id == NM_PRINT() || id == NM_EPRINT()) && (i + 1 == n || f.src.tk.d[i + 1] != PU_LPAR()) { p.fo.console = 1 }
        // fn not(self) is known only behind a dot
        if k == KW_FN() && i + 3 < n { if f.src.tk.d[i + 1] == PU_LPAR() && (f.src.tk.d[i + 2] == KW_SELF() || (f.src.tk.d[i + 2] == KW_MUT() && f.src.tk.d[i + 3] == KW_SELF())) { continue } }
        if k == KW_FN() || k == KW_STRUCT() || k == KW_ENUM() || k == KW_TRAIT() || k == KW_CONST() || k == KW_STATIC() { p.fo.mine.d[id] = 1 }
        if k == TK_NAME() { if f.src.tv.d[i - 1] == NM_TYPE() { p.fo.mine.d[id] = 1 } }
    }
    p.fo.seen = max2(n - 1, 0)
}

fn foreign_mine(p: Parser, id: int) -> bool { return id <= FW_LAST() && p.fo.mine.d[id] == 1 }

// What the lexer has seen: 'text' and # comment
fn foreign_from_lexer(mut f: Front, mut p: Parser) {
    let start = f.src.starts.d[p.file]
    let end = file_end(f, p.file)
    mut i = 0
    while i < f.src.notes.n {
        let code = f.src.notes.d[i]
        let at = f.src.notes.d[i + 1]
        let to = f.src.notes.d[i + 2]
        i += 3
        if at < start || at >= end { continue }
        let base = p.fo.ed.n
        if code == 1561 {
            ed(p, at, to, "")
            ed_long(f, p, at, to)
            foreign_tell(f, p, base, 1561, at, to, "a text between single double quotes ends in its line; the end of a line inside of it is written as an escape, or the text stands between ~~~")
            continue
        }
        if code == 1501 {
            ed(p, at, to, "")
            ed_quoted(f, p, at + 1, to - 1)
            foreign_tell(f, p, base, 1501, at, to, "a text stands between double quotes; single quotes hold one character")
        } else {
            ed(p, at, at + 1, "//")
            foreign_tell(f, p, base, 1502, at, to, "a comment begins with `//`")
        }
    }
}

// The bytes at..to of a text over several lines, in one line
fn ed_long(f: Front, mut p: Parser, at: int, to: int) {
    mut i = at
    while i < to {
        let c = f.src.text.d[i]
        i += 1
        if c == 13 && f.src.text.d[i] == 10 { continue }
        if c == 10 { put(p.fo.edt, 92) ; put(p.fo.edt, 110) ; continue }
        if c == 92 && f.src.text.d[i] == 10 { while i < to && f.src.text.d[i] <= 32 { i += 1 } ; continue }
        put(p.fo.edt, c)
        if c == 92 && i < to { put(p.fo.edt, f.src.text.d[i]) ; i += 1 }
    }
}

// The bytes at..to of a text in single quotes, between double quotes
fn ed_quoted(f: Front, mut p: Parser, at: int, to: int) {
    put(p.fo.edt, 34)
    mut i = at
    while i < to {
        let c = f.src.text.d[i]
        if c == 34 { put(p.fo.edt, 92) }
        put(p.fo.edt, c)
        i += 1
        if c == 92 && i < to { put(p.fo.edt, f.src.text.d[i]) ; i += 1 }
    }
    put(p.fo.edt, 34)
}

// ---- repairs ------------------------------------------------------------------------------------------------------
// The places of a repair are collected while a form is read and told behind it: they have to lie next to each other in the tables of the
// messages, and forms stand inside of each other. A place: start, end, its text in p.fo.edt (start, size), a node whose canonical text
// is written instead or 0. `base` is p.fo.ed.n at the beginning of the form
fn ed(mut p: Parser, at: int, to: int, s: str) {
    ints_push(p.fo.ed, at)
    ints_push(p.fo.ed, to)
    ints_push(p.fo.ed, p.fo.edt.n)
    ints_push(p.fo.ed, 0)
    ints_push(p.fo.ed, 0)
    put_str(p.fo.edt, s)
}

fn ed_node(mut p: Parser, at: int, to: int, n: int) {
    ed(p, at, to, "")
    p.fo.ed.d[p.fo.ed.n - 1] = n
}

// More text for the last place
fn ed_put(mut p: Parser, s: str) { put_str(p.fo.edt, s) }
fn ed_name(f: Front, mut p: Parser, id: int) { put_name(p.fo.edt, f.nm, id) }
fn ed_source(f: Front, mut p: Parser, at: int, to: int) { put_slice(p.fo.edt, f.src.text.d, at, to - at) }

fn ed_drop(mut p: Parser, base: int) {
    if p.fo.ed.n == base { return }
    p.fo.edt.n = p.fo.ed.d[base + 2]
    p.fo.ed.n = base
}

// The opening bracket i becomes s, the blanks around it go
fn ed_open(f: Front, mut p: Parser, i: int, s: str) {
    mut at = f.src.ts.d[i]
    mut to = f.src.te.d[i]
    if i > p.base { if p_only_blanks(f, f.src.te.d[i - 1], at) { at = f.src.te.d[i - 1] } }
    if p_only_blanks(f, to, f.src.ts.d[i + 1]) { to = f.src.ts.d[i + 1] }
    ed(p, at, to, s)
}

// The closing bracket i becomes s, the blanks before it go
fn ed_shut(f: Front, mut p: Parser, i: int, s: str) {
    mut at = f.src.ts.d[i]
    if p_only_blanks(f, f.src.te.d[i - 1], at) { at = f.src.te.d[i - 1] }
    ed(p, at, f.src.te.d[i], s)
}

// Tokens from .. to - 1 go, with the blanks behind them
fn ed_cut(f: Front, mut p: Parser, from: int, to: int) {
    mut end = f.src.te.d[to - 1]
    if p_only_blanks(f, end, f.src.ts.d[to]) { end = f.src.ts.d[to] }
    ed(p, f.src.ts.d[from], end, "")
}

// The line of the tokens from .. to - 1 becomes empty when nothing else stands in it
fn ed_cut_line(f: Front, mut p: Parser, from: int, to: int) {
    mut at = f.src.ts.d[from]
    mut end = f.src.te.d[to - 1]
    let c = f.src.text.d[end]
    if f.src.tnl.d[to] == 1 && (c == 10 || c == 13 || c == 0) {
        while at > 0 && (f.src.text.d[at - 1] == 32 || f.src.text.d[at - 1] == 9) { at -= 1 }
    } else { if p_only_blanks(f, end, f.src.ts.d[to]) { end = f.src.ts.d[to] } }
    ed(p, at, end, "")
}

// Do the places touch text that is really there? A bracket that the parser has put in has none
fn has_text(f: Front, i: int) -> bool { return f.src.te.d[i] > f.src.ts.d[i] }

fn ed_sort(mut p: Parser, base: int) {
    mut i = base + 5
    while i < p.fo.ed.n {
        mut j = i
        while j > base && p.fo.ed.d[j] < p.fo.ed.d[j - 5] {
            for q in irange(j, j + 5) {
                let v = p.fo.ed.d[q]
                p.fo.ed.d[q] = p.fo.ed.d[q - 5]
                p.fo.ed.d[q - 5] = v
            }
            j -= 5
        }
        i += 5
    }
}

// Hands the places from `base` on to message d as one repair; its number or -1
fn ed_tell(mut f: Front, mut p: Parser, base: int, d: int, safe: int) -> int {
    let n = p.fo.ed.n
    if n == base { return 0 - 1 }
    if d < 0 { ed_drop(p, base) ; return 0 - 1 }
    let text = p.fo.ed.d[base + 2]
    mut i = base
    while i < n {
        mut next = p.fo.edt.n
        if i + 5 < n { next = p.fo.ed.d[i + 7] }
        p.fo.ed.d[i + 3] = next - p.fo.ed.d[i + 2]
        i += 5
    }
    ed_sort(p, base)
    mut x = 0 - 1
    i = base
    while i < n {
        if i == base { x = fix(f, d, p.fo.ed.d[i], p.fo.ed.d[i + 1], safe) } else { fix_also(f, p.fo.ed.d[i], p.fo.ed.d[i + 1]) }
        put_slice(f.dg.text, p.fo.edt.d, p.fo.ed.d[i + 2], p.fo.ed.d[i + 3])
        f.dg.xnode.d[f.dg.xnode.n - 1] = p.fo.ed.d[i + 4]
        i += 5
    }
    p.fo.ed.n = base
    p.fo.edt.n = text
    return x
}

// A note with the places from `base` on as its certain repair. The text names the form and not the program: equal notes are shown as one
fn foreign_tell(mut f: Front, mut p: Parser, base: int, code: int, at: int, to: int, s: str) {
    if p.fo.ed.n == base { return }
    // a node with a mistake inside cannot be written: that is repaired first
    if f.dg.errors.n > 0 {
        mut i = base
        while i < p.fo.ed.n {
            if p.fo.ed.d[i + 4] != 0 { if w_has_errors(f, p.fo.ed.d[i], p.fo.ed.d[i + 1]) { ed_drop(p, base) ; return } }
            i += 5
        }
    }
    let d = err(f, code, at, to)
    say_tilde(f, s)
    ed_tell(f, p, base, d, 1)
}

// Texts of the parser cannot hold a double quote: ~ stands for it
fn say_tilde(mut f: Front, s: str) {
    for i in irange(0, len(s)) { if s[i] == 126 { put(f.dg.text, 34) } else { put(f.dg.text, s[i]) } }
}

// The same for one place that is replaced by a text
fn foreign_swap(mut f: Front, mut p: Parser, code: int, at: int, to: int, new: str, s: str) {
    let base = p.fo.ed.n
    ed(p, at, to, new)
    foreign_tell(f, p, base, code, at, to, s)
}

// The word in hand goes
fn foreign_skip(mut f: Front, mut p: Parser, code: int, s: str) {
    let base = p.fo.ed.n
    let i = p.pos
    p_next(f, p)
    ed_cut(f, p, i, p.pos)
    foreign_tell(f, p, base, code, f.src.ts.d[i], f.src.te.d[i], s)
}

// `;` in hand: at the end of a line and before a closing brace it says nothing
fn p_semi(f: Front, mut p: Parser) {
    let i = p.pos
    p_next(f, p)
    if (f.src.tnl.d[p.pos] == 1 || p.pos >= p.stop) && has_text(f, i) { ints_push(p.fo.semis, i) }
}

// ---- looking ahead ------------------------------------------------------------------------------------------------------------
// Is the name given a new value between the tokens from and to? x = 1, x += 1, x++, x.a = 1, x[i] = 1, &mut x
fn foreign_changes(f: Front, mut p: Parser, id: int, from: int, to: int) -> bool {
    mut i = from
    while i < to {
        p.fo.fuel -= 1
        if p.fo.fuel < 0 { return false }
        let k = f.src.tk.d[i]
        i += 1
        if (k == PU_INC() || k == PU_DEC()) && f.src.tk.d[i] == TK_NAME() { if f.src.tv.d[i] == id { return true } }
        if k != TK_NAME() { continue }
        if f.src.tv.d[i - 1] != id || f.src.tk.d[max2(i - 2, 0)] == PU_DOT() { continue }
        if f.src.tk.d[max2(i - 2, 0)] == KW_MUT() { return true }
        mut j = i
        mut going = true
        while going && j < to {
            let t = f.src.tk.d[j]
            going = false
            if t == PU_DOT() && f.src.tk.d[j + 1] == TK_NAME() { j += 2 ; going = true }
            if t == PU_LBRK() { j = max2(j, p.mate.d[j - p.base]) + 1 ; going = true }
        }
        let t2 = f.src.tk.d[min2(j, to)]
        if j < to && (p_assigns(t2) || t2 == PU_INC() || t2 == PU_DEC()) { return true }
    }
    return false
}

// Methods after which a container has another length
fn foreign_grows(f: Front, id: int) -> bool {
    if id == NM_PUSH() || id == FW_APPEND() || id == FW_INSERT() || id == FW_REMOVE() || id == FW_CLEAR() || id == FW_POP() { return true }
    return id == FW_EXTEND() || id == FW_ADD() || id == FW_DELETE() || id == FW_TRUNCATE() || id == FW_PUSH_BACK() || id == FW_SHIFT()
}

// First token kind k at this depth between from and to, or -1. Brackets are skipped as wholes
fn foreign_find(f: Front, p: Parser, k: int, from: int, to: int) -> int {
    mut i = from
    while i < to {
        let t = f.src.tk.d[i]
        if t == k { return i }
        if p_is_opener(t) { i = max2(i, p.mate.d[i - p.base]) }
        i += 1
    }
    return 0 - 1
}

// Is this the name of a type? int, float, std names, names with a capital letter
fn foreign_is_type(f: Front, id: int) -> bool {
    if is_type_word(id) || name_is_upper(f, id) { return true }
    return (id >= FW_VOID() && id <= FW_STRING()) || id == FW_AUTO()
}

// ---- statements that begin with a name ------------------------------------------------------------------------------------------
// -1 = no form of another language; 0 = nothing is left of the statement
fn foreign_stmt(mut f: Front, mut p: Parser, id: int, next: int) -> int {
    let line = f.src.tnl.d[p.pos + 1] == 1
    if id == FW_PASS() && (line || p.pos + 1 >= p.stop) { foreign_skip(f, p, 1550, "`pass` is not needed: `{ }` is an empty body") ; return 0 }
    if line { return 0 - 1 }
    if next == PU_WALRUS() { return foreign_walrus(f, p, id) }
    if next == PU_COLON() { return foreign_colon_var(f, p, id) }
    if id > NM_LAST() || id == NM_DEFER() {
        let y = foreign_stmt_word(f, p, id, next)
        if y >= 0 { return y }
    }
    if next == TK_NAME() { return foreign_two_names(f, p, id) }
    if next == PU_LT() && foreign_is_type(f, id) { return foreign_typed_generic(f, p) }
    return 0 - 1
}

fn foreign_stmt_word(mut f: Front, mut p: Parser, id: int, next: int) -> int {
    let at = p_at(f, p)
    if id == FW_VAR() || id == FW_VAL() || id == FW_AUTO() {
        // Imported functions and local values may be called auto or val.
        // A foreign destructuring declaration needs a type or initializer
        // after its closing bracket. A call can end the block by itself.
        if next == PU_LPAR() || next == PU_LBRK() {
            if foreign_mine(p, id) { return 0 - 1 }
            if next == PU_LBRK() && f.src.te.d[p.pos] == f.src.ts.d[p.pos + 1] { return 0 - 1 }
            let after = p.mate.d[p.pos + 1 - p.base] + 1
            if after >= p.stop || (f.src.tk.d[after] != PU_EQ() && f.src.tk.d[after] != PU_COLON()) { return 0 - 1 }
        }
        if next == TK_NAME() || next == PU_LPAR() || next == PU_LBRK() { return foreign_var(f, p, id) }
        return 0 - 1
    }
    if (id == FW_THROW() || id == FW_RAISE()) && p.sta.d[next] > 0 && !foreign_mine(p, id) { return foreign_throw(f, p, at) }
    if id == FW_GO() && next == TK_NAME() {
        let base = p.fo.ed.n
        ed(p, at, f.src.te.d[p.pos], "spawn")
        foreign_tell(f, p, base, 1528, at, f.src.te.d[p.pos], "`go f(x)` is written `spawn f(x)`")
        p_next(f, p)
        let x = p_expr(f, p)
        return node3(f.ast, N_SPAWN(), at, p_to(f, p), x, 0, 0)
    }
    if id == FW_SWITCH() && (next == TK_NAME() || next == PU_LPAR()) { return foreign_switch(f, p, at) }
    if id == FW_TRY() && next == PU_LBRC() { return foreign_try(f, p, at) }
    if id == FW_DO() && next == PU_LBRC() { return foreign_do(f, p, at) }
    if id == FW_FOREACH() && next == PU_LPAR() {
        foreign_swap(f, p, 1518, at, f.src.te.d[p.pos], "for", "`foreach (x in xs)` is written `for x in xs`")
        return p_for(f, p, at, 0, 0, 0)
    }
    if id == FW_UNSAFE() && next == PU_LBRC() {
        foreign_skip(f, p, 1552, "there is no `unsafe`: all code is checked")
        return p_block(f, p)
    }
    if id == NM_DEFER() && p.sta.d[next] > 0 && next != PU_LPAR() && next != PU_DOT() { return foreign_defer(f, p, at) }
    return 0 - 1
}

// throw e, raise e: return Err(e)
fn foreign_throw(mut f: Front, mut p: Parser, at: int) -> int {
    let base = p.fo.ed.n
    let word = p.pos
    p_next(f, p)
    let first = p.pos
    let x = p_expr(f, p)
    mut v = x
    // throw new Error("text"): an error may be a text
    let inner = foreign_error_text(f, p, x)
    if inner != 0 { v = inner }
    ed(p, at, f.ast.at.d[v], "return Err(")
    ed(p, f.ast.to.d[v], max2(p_to(f, p), f.ast.to.d[v]), ")")
    if first > word { foreign_tell(f, p, base, 1526, at, f.src.te.d[word], "`throw e` and `raise e` are written `return Err(e)`") }
    let from = p.work.n
    p_push(p, node3(f.ast, N_ARG(), f.ast.at.d[v], f.ast.to.d[v], v, 0, 0))
    let list = p_list(f, p, from)
    let name = node3(f.ast, N_NAME(), at, f.src.te.d[word], NM_ERR(), 0, 0)
    let call = node3(f.ast, N_CALL(), at, p_to(f, p), name, list, 0)
    return node3(f.ast, N_RETURN(), at, p_to(f, p), call, 0, 0)
}

// Error("text"), ValueError("text"), std::runtime_error("text"): the text, when the package has no such name; otherwise 0
fn foreign_error_text(f: Front, p: Parser, x: int) -> int {
    if f.ast.k.d[x] != N_CALL() { return 0 }
    let id = path_last(f, f.ast.a.d[x])
    if id == 0 || list_len(f.ast, f.ast.b.d[x]) != 1 { return 0 }
    let n = f.nm.size.d[id]
    let s = f.nm.start.d[id]
    if n < 5 || foreign_mine(p, id) { return 0 }
    // ...Error, ...error, ...Exception
    let c = f.nm.text.d[s + n - 1]
    let e = f.nm.text.d[s + n - 2]
    if !(c == 114 && e == 111) && !(n >= 9 && c == 110 && e == 111 && f.nm.text.d[s + n - 4] == 116) { return 0 }
    let v = f.ast.a.d[list_at(f.ast, f.ast.b.d[x], 0)]
    if f.ast.k.d[v] != N_STR() && f.ast.k.d[v] != N_FSTR() { return 0 }
    return v
}

// defer f.close(): files and connections close by themselves. Everything else stands at the end of the block
fn foreign_defer(mut f: Front, mut p: Parser, at: int) -> int {
    let from = p.pos
    p_next(f, p)
    let x = p_small(f, p)
    mut name = 0
    if f.ast.k.d[x] == N_CALL() {
        let g = f.ast.a.d[x]
        if f.ast.k.d[g] == N_FIELD() { name = f.ast.b.d[g] }
    }
    if name == FW_CLOSE() || name == FW_BIG_CLOSE() || name == FW_UNLOCK() || name == FW_BIG_UNLOCK() {
        let base = p.fo.ed.n
        ed_cut_line(f, p, from, p.pos)
        foreign_tell(f, p, base, 1551, at, p_to(f, p), "there is no `defer`: files, connections and locks close by themselves at the end of the block")
        return 0
    }
    let d = p_err(f, p, 136, at, f.src.te.d[from])
    if d >= 0 {
        say(f, "there is no `defer`: write the call at the end of the block")
        why(f, d, at)
        say(f, "files, connections and locks close by themselves; before every `return` the call stands once more")
        let q = f.src.ts.d[p.stop]
        fix(f, d, at, p_to(f, p), 0)
        fix_also(f, q, q)
        say(f, "    ")
        say_source(f, f.ast.at.d[x], f.ast.to.d[x])
        put(f.dg.text, 10)
        for i in irange(0, max2(p_column(f, from) - 4, 0)) { put(f.dg.text, 32) }
    }
    return 0
}

// ---- variables --------------------------------------------------------------------------------------------------------------------
// x := 1
fn foreign_walrus(mut f: Front, mut p: Parser, id: int) -> int {
    let at = p_at(f, p)
    let base = p.fo.ed.n
    let changes = foreign_changes(f, p, id, p.pos + 2, p.stop)
    if changes { ed(p, at, at, "mut ") } else { ed(p, at, at, "let ") }
    p_next(f, p)
    let sign = p.pos
    ed(p, f.src.ts.d[sign], f.src.te.d[sign], "=")
    let pat = node3(f.ast, P_BIND(), at, p_to(f, p), id, 0, b2i(changes))
    p_next(f, p)
    let v = p_expr(f, p)
    foreign_tell(f, p, base, 1504, at, f.src.te.d[sign], "`x := 1` is written `let x = 1`, and `mut x = 1` when x gets other values later")
    return node4(f.ast, N_LET(), at, p_to(f, p), pat, 0, v, 0)
}

// x: int = 5 without a word in front
fn foreign_colon_var(mut f: Front, mut p: Parser, id: int) -> int {
    let t = f.src.tk.d[p.pos + 2]
    if f.src.tnl.d[p.pos + 2] == 1 || p.pos + 2 >= p.stop { return 0 - 1 }
    if t != TK_NAME() && t != PU_LBRK() && t != PU_LPAR() && t != PU_AND() { return 0 - 1 }
    if t == TK_NAME() { if !foreign_is_type(f, f.src.tv.d[p.pos + 2]) && f.src.tk.d[p.pos + 3] != PU_EQ() && f.src.tk.d[p.pos + 3] != PU_LT() { return 0 - 1 } }
    let at = p_at(f, p)
    let base = p.fo.ed.n
    let changes = foreign_changes(f, p, id, p.pos + 1, p.stop)
    if changes { ed(p, at, at, "mut ") } else { ed(p, at, at, "let ") }
    p_next(f, p)
    let pat = node3(f.ast, P_BIND(), at, p_to(f, p), id, 0, b2i(changes))
    p_next(f, p)
    let ty = p_type(f, p)
    mut v = 0
    if p_take(f, p, PU_EQ()) { v = p_expr(f, p) }
    foreign_tell(f, p, base, 1504, at, f.ast.to.d[pat], "a new name begins with `let`, or with `mut` when it gets other values later")
    return node4(f.ast, N_LET(), at, p_to(f, p), pat, ty, v, 0)
}

// var x = 1, var x int = 1, val x = 1, auto x = 1
fn foreign_var(mut f: Front, mut p: Parser, id: int) -> int {
    let at = p_at(f, p)
    let base = p.fo.ed.n
    let word = p.pos
    mut changes = id == FW_VAR()
    p_next(f, p)
    if id == FW_AUTO() && p.k == TK_NAME() { changes = foreign_changes(f, p, p_val(f, p), p.pos + 1, p.stop) }
    if changes { ed(p, at, f.src.te.d[word], "mut") } else { ed(p, at, f.src.te.d[word], "let") }
    let pat = p_pattern(f, p)
    if changes { p_all_mut(f, pat) }
    mut ty = 0
    if p_take(f, p, PU_COLON()) { ty = p_type(f, p) } else {
        // the type of Go stands behind the name
        if p.pos < p.stop && f.src.tnl.d[p.pos] == 0 && p_type_here(f, p) && p.k != PU_LPAR() {
            ed(p, p_to(f, p), p_to(f, p), ":")
            ty = p_type(f, p)
        }
    }
    mut v = 0
    mut other = 0
    if p_take(f, p, PU_EQ()) {
        v = p_expr(f, p)
        if p_take(f, p, KW_ELSE()) { other = p_body(f, p) }
    }
    if changes { foreign_tell(f, p, base, 1504, at, f.src.te.d[word], "a variable is written `mut x = 1`, a value that stays `let x = 1`") } else {
        foreign_tell(f, p, base, 1504, at, f.src.te.d[word], "a value that stays is written `let x = 1`")
    }
    return node4(f.ast, N_LET(), at, p_to(f, p), pat, ty, v, other)
}

// const x = 4 inside of a function; constants of the program have capital letters
fn foreign_const_here(f: Front, p: Parser) -> bool {
    let next = p_peek(f, p, 1)
    if next == TK_NAME() { return !name_is_upper(f, f.src.tv.d[p.pos + 1]) }
    return next == PU_LBRK() || next == PU_LPAR()
}

fn foreign_const(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    // const int x = 5
    if p_peek(f, p, 1) == TK_NAME() && p_peek(f, p, 2) == TK_NAME() {
        foreign_skip(f, p, 1504, "a value that stays is written `let x = 1`")
        let s = foreign_two_names(f, p, p_val(f, p))
        if s >= 0 { return s }
        return p_stmt_expr(f, p)
    }
    foreign_swap(f, p, 1504, at, f.src.te.d[p.pos], "let", "a value that stays is written `let x = 1`")
    return p_let(f, p)
}

// Two names in a row: int x = 5, print x, or nothing that is known
fn foreign_two_names(mut f: Front, mut p: Parser, id: int) -> int {
    let at = p_at(f, p)
    let then = p_peek(f, p, 2)
    let last = f.src.tnl.d[p.pos + 2] == 1 || p.pos + 2 >= p.stop || then == PU_SEMI()
    if foreign_is_type(f, id) && (then == PU_EQ() || last) { return foreign_typed(f, p, p.pos, p.pos + 1) }
    if (id == NM_PRINT() || id == FW_PRINTLN()) && !last {
        // print x
        let base = p.fo.ed.n
        p_next(f, p)
        ed(p, f.src.te.d[p.pos - 1], f.src.ts.d[p.pos], "(")
        let x = p_expr(f, p)
        ed(p, p_to(f, p), p_to(f, p), ")")
        foreign_tell(f, p, base, 1535, at, p_to(f, p), "a call has parentheses: `print(x)`")
        let from = p.work.n
        p_push(p, node3(f.ast, N_ARG(), f.ast.at.d[x], f.ast.to.d[x], x, 0, 0))
        return node3(f.ast, N_CALL(), at, p_to(f, p), node3(f.ast, N_NAME(), at, at + 5, NM_PRINT(), 0, 0), p_list(f, p, from), 0)
    }
    return 0 - 1
}

// vector<int> xs = …: the name stands behind the closing sign
fn foreign_typed_generic(mut f: Front, mut p: Parser) -> int {
    mut i = p.pos + 1
    mut open = 0
    mut left = 64
    while left > 0 && i < p.stop {
        let k = f.src.tk.d[i]
        if k == PU_LT() { open += 1 } else { if k == PU_GT() { open -= 1 } else { if k == PU_SHR() { open -= 2 } else { if !p_in_types(k) { return 0 - 1 } } } }
        if f.src.tnl.d[i] == 1 { return 0 - 1 }
        i += 1
        left -= 1
        if open <= 0 { left = 0 }
    }
    if open != 0 || f.src.tk.d[i] != TK_NAME() || i >= p.stop || f.src.tnl.d[i] == 1 { return 0 - 1 }
    let then = f.src.tk.d[i + 1]
    if then != PU_EQ() && then != PU_SEMI() && f.src.tnl.d[i + 1] == 0 { return 0 - 1 }
    return foreign_typed(f, p, p.pos, i)
}

// T x = v with the type at the tokens from .. name - 1: let x: T = v
fn foreign_typed(mut f: Front, mut p: Parser, from: int, name: int) -> int {
    let at = p_at(f, p)
    let base = p.fo.ed.n
    let id = f.src.tv.d[name]
    let changes = foreign_changes(f, p, id, name + 1, p.stop)
    if changes { ed(p, at, f.src.ts.d[name], "mut ") } else { ed(p, at, f.src.ts.d[name], "let ") }
    let ty = p_type(f, p)
    // a repair inside of the type waits for the next round
    if p.pos != name { p_go(f, p, name) }
    ed(p, f.src.te.d[name], f.src.te.d[name], ": ")
    ed_source(f, p, at, f.src.te.d[name - 1])
    p_next(f, p)
    let pat = node3(f.ast, P_BIND(), f.src.ts.d[name], f.src.te.d[name], id, 0, b2i(changes))
    mut v = 0
    if p_take(f, p, PU_EQ()) { v = p_expr(f, p) }
    foreign_tell(f, p, base, 1504, at, f.src.te.d[name], "the type stands behind the name: `let x: int = 5`, and `mut` when it gets other values later")
    return node4(f.ast, N_LET(), at, p_to(f, p), pat, ty, v, 0)
}

// Behind a statement a comma follows: a, b = b, a and return a, b. The statement that comes out of it, or s
fn foreign_commas(mut f: Front, mut p: Parser, s: int) -> int {
    let k = f.ast.k.d[s]
    let base = p.fo.ed.n
    let from = p.work.n
    let at = f.ast.at.d[s]
    if k == N_RETURN() || k == N_LET() || k == N_ASSIGN() {
        mut v = f.ast.a.d[s]
        if k != N_RETURN() { v = f.ast.c.d[s] }
        if v == 0 || f.ast.k.d[v] >= N_LET() { return s }
        // let a = 1, b = 2
        if k == N_LET() && p_peek(f, p, 1) == TK_NAME() && p_peek(f, p, 2) == PU_EQ() { return s }
        let first = f.ast.at.d[v]
        p_push(p, v)
        foreign_values_on(f, p)
        ed(p, first, first, "(")
        ed(p, p_to(f, p), p_to(f, p), ")")
        let list = p_list(f, p, from)
        let t = node3(f.ast, N_TUPLE(), first, p_to(f, p), list, 0, 0)
        if k == N_RETURN() { f.ast.a.d[s] = t } else { f.ast.c.d[s] = t }
        f.ast.to.d[s] = p_to(f, p)
        foreign_tell(f, p, base, 1538, first, p_to(f, p), "several values together stand in parentheses: `(a, b)`")
        return s
    }
    if k >= N_LET() || f.ast.to.d[s] == at { return s }
    // the left side: is there a = in this line?
    mut i = p.pos
    while i < p.stop && f.src.tnl.d[i] == 0 && f.src.tk.d[i] != PU_EQ() && f.src.tk.d[i] != PU_WALRUS() && f.src.tk.d[i] != PU_SEMI() {
        if p_is_opener(f.src.tk.d[i]) { i = max2(i, p.mate.d[i - p.base]) }
        i += 1
    }
    if i >= p.stop || f.src.tnl.d[i] == 1 || f.src.tk.d[i] == PU_SEMI() { return s }
    let fresh = f.src.tk.d[i] == PU_WALRUS()
    p_push(p, s)
    foreign_values_on(f, p)
    if p.pos != i { p.work.n = from ; return s }
    if fresh { ed(p, at, at, "let (") } else { ed(p, at, at, "(") }
    ed(p, p_to(f, p), p_to(f, p), ")")
    let places = p_list(f, p, from)
    let left = node3(f.ast, N_TUPLE(), at, p_to(f, p), places, 0, 0)
    if fresh { ed(p, f.src.ts.d[i], f.src.te.d[i], "=") }
    p_next(f, p)
    let start = p_at(f, p)
    mut value = p_expr(f, p)
    if p.k == PU_COMMA() && f.src.tnl.d[p.pos] == 0 {
        let own = p.work.n
        p_push(p, value)
        foreign_values_on(f, p)
        ed(p, start, start, "(")
        ed(p, p_to(f, p), p_to(f, p), ")")
        let more = p_list(f, p, own)
        value = node3(f.ast, N_TUPLE(), start, p_to(f, p), more, 0, 0)
    }
    foreign_tell(f, p, base, 1538, at, p_to(f, p), "several names together stand in parentheses: `(a, b) = (b, a)`, `let (a, b) = f()`")
    if fresh { return node4(f.ast, N_LET(), at, p_to(f, p), foreign_as_pattern(f, p, left), 0, value, 0) }
    return node3(f.ast, N_ASSIGN(), at, p_to(f, p), left, 0, value)
}

// , b, c   onto p.work
fn foreign_values_on(mut f: Front, mut p: Parser) {
    while p.k == PU_COMMA() && p.pos < p.stop && f.src.tnl.d[p.pos] == 0 {
        p_next(f, p)
        if p.pos >= p.stop || f.src.tnl.d[p.pos] == 1 { return }
        p_push(p, p_expr(f, p))
    }
}

// Names of a tuple as a pattern
fn foreign_as_pattern(mut f: Front, mut p: Parser, t: int) -> int {
    let list = f.ast.a.d[t]
    let from = p.work.n
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        let at = f.ast.at.d[x]
        let to = f.ast.to.d[x]
        if f.ast.k.d[x] == N_NAME() && f.ast.a.d[x] != NM_WILD() { p_push(p, node3(f.ast, P_BIND(), at, to, f.ast.a.d[x], 0, 0)) } else { p_push(p, node(f.ast, P_WILD(), at, to)) }
    }
    return node3(f.ast, P_TUPLE(), f.ast.at.d[t], f.ast.to.d[t], p_list(f, p, from), 0, 0)
}

// ---- heads ---------------------------------------------------------------------------------------------------------------------
// if (c) {: `first` is the token behind the word, the token in hand opens the body
fn foreign_parens(mut f: Front, mut p: Parser, first: int) {
    if f.src.tk.d[first] != PU_LPAR() { return }
    let end = p.mate.d[first - p.base]
    if end != p.pos - 1 || end == first + 1 || !has_text(f, end) || !has_text(f, first) { return }
    // a line end or a brace inside needs them, and so does a tuple
    mut i = first + 1
    while i <= end {
        let k = f.src.tk.d[i]
        if f.src.tnl.d[i] == 1 || k == PU_LBRC() || k == PU_COMMA() { return }
        if k == PU_LPAR() || k == PU_LBRK() || k == TK_FBEGIN() {
            let to = p.mate.d[i - p.base]
            for j in irange(i, to) { if f.src.tnl.d[j] == 1 { return } }
            i = max2(i, to)
        }
        i += 1
    }
    let base = p.fo.ed.n
    let at = f.src.ts.d[first]
    if first > p.base && f.src.te.d[first - 1] == at { ed(p, at, at + 1, " ") } else { ed(p, at, at + 1, "") }
    let q = f.src.ts.d[end]
    if f.src.ts.d[p.pos] == q + 1 { ed(p, q, q + 1, " ") } else { ed(p, q, q + 1, "") }
    foreign_tell(f, p, base, 1511, at, at + 1, "conditions need no parentheses: `if a < b {`")
}

// The message for a form that would have to be guessed: the head in its right form and nothing more. The body is not read
fn foreign_body_aside(f: Front, mut p: Parser) {
    if p.k == PU_LBRC() { p_go(f, p, min2(p_mate(p), p.stop)) ; if p.pos < p.stop { p_next(f, p) } }
    p.quiet = max2(p.quiet, p.pos - 1)
}

fn foreign_switch(mut f: Front, mut p: Parser, at: int) -> int {
    let word = p.pos
    p_next(f, p)
    let first = p.pos
    let v = p_head(f, p, 0)
    let d = p_err(f, p, 137, at, f.src.te.d[word])
    if d >= 0 {
        say(f, "`switch` is `match` here: every case is `value => what to do`, `_` stands for the others, and no case runs into the next one")
        why(f, d, at)
        say(f, "a `break` inside of it would leave the loop around")
        fix(f, d, at, p_to(f, p), 0)
        say(f, "match ")
        mut from = f.src.ts.d[first]
        mut to = p_to(f, p)
        if f.src.tk.d[first] == PU_LPAR() && p.mate.d[first - p.base] == p.pos - 1 { from += 1 ; to -= 1 }
        say_source(f, from, to)
    }
    foreign_body_aside(f, p)
    return node3(f.ast, N_MATCH(), at, p_to(f, p), v, 0, 0)
}

fn foreign_try(mut f: Front, mut p: Parser, at: int) -> int {
    let word = p.pos
    let d = p_err(f, p, 142, at, f.src.te.d[word])
    if d >= 0 {
        say(f, "there is no `try`/`catch`: a call that can fail gives a result, and `match` or `??` says what happens then")
        why(f, d, at)
        say(f, "`match f() { Ok(x) => use(x), Err(e) => print(e) }`; `f()?` hands the error to the caller; `attempt { … }` keeps a fault inside of its block")
        fix(f, d, at, f.src.te.d[word], 0)
        say(f, "let r = attempt")
    }
    p_next(f, p)
    foreign_body_aside(f, p)
    // catch (e) { … }, except E as e { … }, finally { … }
    while p.k == TK_NAME() && p.pos < p.stop {
        let id = p_val(f, p)
        if id != FW_CATCH() && id != FW_EXCEPT() && id != FW_FINALLY() { break }
        p_next(f, p)
        while p.pos < p.stop && p.k != PU_LBRC() && f.src.tnl.d[p.pos] == 0 { p_hop(f, p) }
        foreign_body_aside(f, p)
    }
    return node(f.ast, N_ERROR(), at, p_to(f, p))
}

// do { … } while (c)
fn foreign_do(mut f: Front, mut p: Parser, at: int) -> int {
    let word = p.pos
    p_next(f, p)
    let end = p_mate(p)
    let body = p_block(f, p)
    if p.k == KW_WHILE() {
        let first = p.pos + 1
        p_next(f, p)
        let c = p_expr(f, p)
        let base = p.fo.ed.n
        ed(p, at, f.src.te.d[word], "loop")
        // the condition moves to the end of the body
        let below = f.src.tnl.d[end] == 1
        if below { ed(p, f.src.ts.d[end], f.src.ts.d[end], "    if !(") } else { ed(p, f.src.te.d[end - 1], f.src.ts.d[end], "; if !(") }
        mut from = f.ast.at.d[c]
        ed_source(f, p, from, f.ast.to.d[c])
        ed_put(p, ") { break }")
        if below {
            put(p.fo.edt, 10)
            for i in irange(0, p_column(f, end)) { put(p.fo.edt, 32) }
        } else { ed_put(p, " ") }
        ed(p, f.src.te.d[end], p_to(f, p), "")
        if first > word && has_text(f, end) { foreign_tell(f, p, base, 1518, at, f.src.te.d[word], "`do { … } while (c)` is written `loop { … if !c { break } }`") } else { ed_drop(p, base) }
        let one = node3(f.ast, N_BREAK(), f.ast.at.d[c], f.ast.at.d[c], 0, 0, 0)
        let own = p.work.n
        p_push(p, one)
        let block = node3(f.ast, N_BLOCK(), f.ast.at.d[c], f.ast.to.d[c], p_list(f, p, own), 0, 0)
        let no = node3(f.ast, N_UN(), f.ast.at.d[c], f.ast.to.d[c], OP_NOT(), c, 0)
        let test = node3(f.ast, N_IF(), f.ast.at.d[c], f.ast.to.d[c], no, block, 0)
        let last = f.ast.b.d[body]
        for j in irange(0, list_len(f.ast, f.ast.a.d[body])) { p_push(p, list_at(f.ast, f.ast.a.d[body], j)) }
        if last != 0 { p_push(p, node3(f.ast, N_DO(), f.ast.at.d[last], f.ast.to.d[last], last, 0, 0)) }
        p_push(p, node3(f.ast, N_DO(), f.ast.at.d[test], f.ast.to.d[test], test, 0, 0))
        f.ast.a.d[body] = p_list(f, p, own)
        f.ast.b.d[body] = 0
        f.ast.to.d[body] = p_to(f, p)
        return node3(f.ast, N_LOOP(), at, p_to(f, p), body, 0, 0)
    }
    let d = p_err(f, p, 142, at, f.src.te.d[word])
    if d >= 0 {
        say(f, "`do` has no meaning: a block is `{ … }`")
        fix(f, d, at, f.src.te.d[word], 1)
    }
    return body
}

// A body by indentation: `:` ends the line of the head
fn foreign_colon_body(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let from = p.pos
    let d = p_err(f, p, 133, at, f.src.te.d[p.pos])
    if d >= 0 {
        say(f, "a body stands in braces: `")
        mut head = p.stat
        while head > p.base && f.src.tnl.d[head] == 0 { head -= 1 }
        mut start = f.src.ts.d[head]
        if f.src.tk.d[head] == TK_NAME() { if foreign_is_fn(f.src.tv.d[head]) { say(f, "fn") ; start = f.src.te.d[head] } }
        say_source(f, start, min2(p_to(f, p), start + 200))
        say(f, " {`, and `}` below its last line")
        why(f, d, at)
        say(f, "indentation alone does not end a body")
        fix(f, d, at, f.src.te.d[p.pos], 0)
        say(f, " {")
    }
    // the lines that stand further to the right are not read
    mut first = p.stat
    while first > p.base && f.src.tnl.d[first] == 0 { first -= 1 }
    let column = p_column(f, first)
    p_next(f, p)
    while p.pos < p.stop && (f.src.tnl.d[p.pos] == 0 || p_column(f, p.pos) > column) { p_hop(f, p) }
    p.quiet = max2(p.quiet, p.pos - 1)
    let end = p_to(f, p)
    return node3(f.ast, N_BLOCK(), f.src.ts.d[from], end, 0, node(f.ast, N_ERROR(), end, end), 0)
}

// if (x) return 1;   the statement in the line of the head is its body
fn foreign_line_body(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let from = p.work.n
    let base = p.fo.ed.n
    let mode = p.mode
    p.mode = 0
    ed(p, at, at, "{ ")
    let stat = p.stat
    p.stat = p.pos
    let s = p_stmt(f, p)
    p.stat = stat
    p.mode = mode
    ed(p, p_to(f, p), p_to(f, p), " }")
    if s != 0 { p_push(p, s) }
    foreign_tell(f, p, base, 1553, at, p_to(f, p), "a body always stands in braces: `if c { return x }`")
    let last = p_value_last(f, p, from)
    return node3(f.ast, N_BLOCK(), at, p_to(f, p), p_list(f, p, from), last, 0)
}

// ---- contracts inside of a body ------------------------------------------------------------------------------------------------
// requires, ensures … at token i, followed by what makes a clause of it. A function of this name keeps its meaning
fn foreign_contract_at(f: Front, p: Parser, i: int) -> bool {
    if f.src.tk.d[i] != TK_NAME() || i >= p.end { return false }
    let id = f.src.tv.d[i]
    if id < NM_USES() || id > NM_DECREASES() || f.src.tnl.d[i + 1] == 1 { return false }
    let k = f.src.tk.d[i + 1]
    if id == NM_USES() { return k == TK_NAME() }
    let glued = f.src.ts.d[i + 1] == f.src.te.d[i]
    if k == PU_LPAR() { return !glued || p.fo.mine.d[id] == 0 }
    if k == PU_SUB() || k == PU_BANG() || k == PU_INV() { return !glued && f.src.ts.d[i + 2] == f.src.te.d[i + 1] }
    return (k <= TK_FOPEN() && k != TK_END()) || (k >= KW_TRUE() && k <= KW_SELFTYPE())
}

// The first lines of the body whose brace is in hand are clauses: they are read, onto p.work, as if they stood in front of it. After
// that the last token of them is in hand and p.fo.brace is the brace: foreign_block reads the rest
fn foreign_contracts(mut f: Front, mut p: Parser, loops: bool) {
    let open = p.pos
    if !foreign_contract_at(f, p, open + 1) || !foreign_contract_fits(f, open + 1, loops) || f.src.te.d[open] == f.src.ts.d[open] { return }
    let end = p_mate(p)
    let stop = p.stop
    let mode = p.mode
    let first = f.src.ts.d[open + 1]
    p.stop = end
    p.mode = 0
    p_next(f, p)
    let d = err(f, 1560, first, f.src.te.d[open + 1])
    say(f, "a contract stands in front of the `{`: behind the signature of a function, behind the head of a loop")
    mut at = f.src.ts.d[open]
    if open > p.base { if p_only_blanks(f, f.src.te.d[open - 1], at) { at = f.src.te.d[open - 1] } }
    // what the clauses say themselves comes behind this message, so the places are kept until then
    let from = p.nest.n
    mut going = true
    while going {
        p_clause(f, p, p_val(f, p))
        if p.k != PU_SEMI() && p.k != PU_COMMA() && p.pos < p.stop { if f.src.tnl.d[p.pos] == 0 { p_behind(f, p) } }
        ints_push(p.nest, p.pos)
        while (p.k == PU_SEMI() || p.k == PU_COMMA()) && p.pos < p.stop { p_next(f, p) }
        ints_push(p.nest, p.pos)
        going = p.pos < end && foreign_contract_at(f, p, p.pos) && foreign_contract_fits(f, p.pos, loops)
    }
    fix(f, d, at, f.src.te.d[open], 1)
    if f.src.te.d[open] == first { say(f, " ") }
    mut i = from
    while i < p.nest.n {
        let behind = f.src.te.d[p.nest.d[i] - 1]
        mut to = behind
        if p.nest.d[i + 1] > p.nest.d[i] { to = f.src.te.d[p.nest.d[i + 1] - 1] }
        if i + 2 == p.nest.n || to > behind { fix_also(f, behind, to) }
        if i + 2 == p.nest.n { say(f, " {") }
        i += 2
    }
    p.nest.n = from
    p.stop = stop
    p.mode = mode
    p.fo.brace = open
    p_go(f, p, p.pos - 1)
}

// invariant belongs to a loop, requires, ensures and uses to a function, decreases to both
fn foreign_contract_fits(f: Front, i: int, loops: bool) -> bool {
    let id = f.src.tv.d[i]
    if id == NM_DECREASES() { return true }
    return (id == NM_INVARIANT()) == loops
}

// The body behind clauses that foreign_contracts has read
fn foreign_block(mut f: Front, mut p: Parser) -> int {
    let open = p.fo.brace
    let i = p.pos - p.base
    let mate = p.mate.d[i]
    p.fo.brace = 0 - 1
    p.mate.d[i] = p.mate.d[open - p.base]
    let b = p_block(f, p)
    p.mate.d[i] = mate
    f.ast.at.d[b] = f.src.ts.d[open]
    return b
}

// struct Ring { … } and behind it lines `invariant 0 <= self.head`: they belong between the braces, the fields without `self.`
fn foreign_invariants(mut f: Front, mut p: Parser, d: int) {
    let shut = p.pos - 1
    if f.src.tk.d[shut] != PU_RBRC() || !has_text(f, shut) || !p_word(f, p, NM_INVARIANT()) || !foreign_contract_at(f, p, p.pos) { return }
    let base = p.fo.ed.n
    let from = p.work.n
    let first = p.pos
    let below = f.src.tnl.d[shut] == 1
    let column = p_column(f, if below { shut } else { p.stat })
    let at = if below { f.src.ts.d[shut] } else { f.src.te.d[shut - 1] }
    ed(p, at, at, "")
    mut last = p.pos
    while p_word(f, p, NM_INVARIANT()) && foreign_contract_at(f, p, p.pos) {
        let start = p.pos
        p_clause(f, p, NM_INVARIANT())
        if !below { foreign_row(p, column) }
        ed_put(p, "    ")
        mut i = start
        mut q = f.src.ts.d[start]
        while i < p.pos {
            if f.src.tk.d[i] == KW_SELF() && f.src.tk.d[i + 1] == PU_DOT() {
                ed_source(f, p, q, f.src.ts.d[i])
                q = f.src.te.d[i + 1]
            }
            i += 1
        }
        ed_source(f, p, q, f.src.te.d[p.pos - 1])
        if below { foreign_row(p, column) }
        last = p.pos
        while p.k == PU_SEMI() || p.k == PU_COMMA() { p_next(f, p) ; last = p.pos }
    }
    if !below {
        foreign_row(p, column)
        p.fo.ed.d[base + 1] = f.src.ts.d[shut]
    }
    ed_cut_line(f, p, first, last)
    foreign_tell(f, p, base, 1560, f.src.ts.d[first], f.src.te.d[first], "the invariant of a structure stands between its braces, behind the fields")
    let r = f.ast.a.d[d]
    let old = f.ast.pool.d[r + R_CLAUSES()]
    let n = p.work.n
    for i in irange(0, list_len(f.ast, old)) { p_push(p, list_at(f.ast, old, i)) }
    for i in irange(from, n) { p_push(p, p.work.d[i]) }
    let made = p_list(f, p, n)
    f.ast.pool.d[r + R_CLAUSES()] = made
    p.work.n = from
    f.ast.to.d[d] = p_to(f, p)
}

// A line end and blanks for the place in hand
fn foreign_row(mut p: Parser, column: int) {
    put(p.fo.edt, 10)
    for i in irange(0, column) { put(p.fo.edt, 32) }
}

// A clause in the middle of a body
fn foreign_contract_late(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let to = f.src.te.d[p.pos]
    let id = p_val(f, p)
    let d = p_err(f, p, 115, at, to)
    if d >= 0 {
        say(f, "a contract stands between the signature and the `{` of the function, `invariant` between the head of the loop and its `{`")
        why(f, d, at)
        say(f, "`assert` tests a condition at this place")
        if id == NM_DECREASES() || id == NM_USES() {
            mut end = p.pos
            while end < p.stop && f.src.tnl.d[end + 1] == 0 { end += 1 }
            fix(f, d, at, f.src.te.d[min2(end, p.stop - 1)], 0)
        } else {
            fix(f, d, at, to, 0)
            say(f, "assert")
        }
    }
    let from = p.work.n
    p_clause(f, p, id)
    p.work.n = from
    return node(f.ast, N_ERROR(), at, p_to(f, p))
}

// ---- loops -------------------------------------------------------------------------------------------------------------------------
// The head behind `for` when it has the form of another language; the loop, or 0
fn foreign_for(mut f: Front, mut p: Parser, at: int, label: int, par: int, args: int) -> int {
    let k = p.k
    let word = p.pos - 1
    let next = p_peek(f, p, 1)
    mut end = 0 - 1
    if k == PU_LPAR() {
        let mate = p_mate(p)
        // for (a, b) in e
        if f.src.tk.d[mate + 1] == KW_IN() { return 0 }
        if foreign_find(f, p, PU_SEMI(), p.pos + 1, mate) >= 0 { return foreign_for_three(f, p, at, label, p.pos + 1, mate, mate + 1) }
        return foreign_for_each(f, p, at, label, mate)
    }
    if k == PU_LBRC() {
        // for {q, k, ..} in layers
        let close = p_mate(p)
        if close + 1 < p.stop && f.src.tk.d[close + 1] == KW_IN() { return 0 }
        // for { of Go
        foreign_swap(f, p, 1518, at, f.src.te.d[word], "loop", "`for { }` is written `loop { }`")
        let rec = p_loop_record(f, p, label, 0, 0)
        let b = p_loop_body(f, p, label)
        return node3(f.ast, N_LOOP(), at, p_to(f, p), b, rec, 0)
    }
    if k != TK_NAME() || next == KW_IN() { return 0 }
    end = foreign_find(f, p, PU_LBRC(), p.pos, p.stop)
    if end < 0 { return 0 }
    if next == PU_WALRUS() {
        if foreign_find(f, p, PU_SEMI(), p.pos, end) >= 0 { return foreign_for_three(f, p, at, label, p.pos, end, end) }
        return 0
    }
    if next == PU_COMMA() { return foreign_for_pair(f, p, at, label, par, args) }
    // for n < 3 { of Go
    if foreign_find(f, p, KW_IN(), p.pos, end) < 0 && f.src.tnl.d[end] == 0 && (next == PU_LT() || next == PU_GT() || next == PU_LE() || next == PU_GE() || next == PU_NE()) {
        foreign_swap(f, p, 1518, at, f.src.te.d[word], "while", "`for c { }` is written `while c { }`")
        p.pos -= 1
        return p_while(f, p, at, label)
    }
    if next == TK_NAME() { if f.src.tv.d[p.pos + 1] == FW_OF() { return foreign_for_of(f, p, at, label) } }
    return 0
}

// for x of xs {
fn foreign_for_of(mut f: Front, mut p: Parser, at: int, label: int) -> int {
    let from = f.ast.k.n
    let pat = p_pattern(f, p)
    p_runs(f, from)
    foreign_swap(f, p, 1518, p_at(f, p), f.src.te.d[p.pos], "in", "`for (x of xs)` is written `for x in xs`")
    p_next(f, p)
    let seq = p_head(f, p, 0)
    let rec = p_loop_record(f, p, label, 0, 0)
    let b = p_loop_body(f, p, label)
    return node4(f.ast, N_FOR(), at, p_to(f, p), pat, seq, b, rec)
}

// for (x of xs) {   for (const x in xs) {   for (auto x : xs) {   for (int x : xs) {
fn foreign_for_each(mut f: Front, mut p: Parser, at: int, label: int, mate: int) -> int {
    mut sep = 0 - 1
    mut i = p.pos + 1
    while i < mate && sep < 0 {
        let k = f.src.tk.d[i]
        if k == KW_IN() || k == PU_COLON() { sep = i }
        if k == TK_NAME() { if f.src.tv.d[i] == FW_OF() && i > p.pos + 1 { sep = i } }
        if p_is_opener(k) { i = max2(i, p.mate.d[i - p.base]) }
        i += 1
    }
    if sep < 0 || !has_text(f, mate) { return 0 }
    // the pattern is the last name, or the brackets, in front of the sign
    mut first = sep - 1
    if p_is_closer(f.src.tk.d[first]) { first = p.mate.d[first - p.base] }
    if first <= p.pos { return 0 }
    let base = p.fo.ed.n
    ed(p, f.src.ts.d[p.pos], f.src.ts.d[first], "")
    if f.src.te.d[p.pos - 1] == f.src.ts.d[p.pos] { ed_put(p, " ") }
    p_go(f, p, first)
    let from = f.ast.k.n
    let pat = p_pattern(f, p)
    p_runs(f, from)
    if f.src.tk.d[sep] == PU_COLON() { ed(p, p_to(f, p), f.src.te.d[sep], " in") } else { ed(p, f.src.ts.d[sep], f.src.te.d[sep], "in") }
    let stop = p.stop
    let mode = p.mode
    p.stop = mate
    p.mode = 1
    p_go(f, p, sep + 1)
    let seq = p_expr(f, p)
    if p.pos < mate { p_list_junk(f, p) }
    p.stop = stop
    p.mode = mode
    p_go(f, p, mate)
    ed(p, f.src.ts.d[mate], f.src.te.d[mate], "")
    p_next(f, p)
    if f.src.ts.d[p.pos] == f.src.te.d[mate] { ed_put(p, " ") }
    foreign_tell(f, p, base, 1518, f.src.ts.d[first], p_to(f, p), "a loop over values is written `for x in xs {`")
    let rec = p_loop_record(f, p, label, 0, 0)
    let b = p_loop_body(f, p, label)
    return node4(f.ast, N_FOR(), at, p_to(f, p), pat, seq, b, rec)
}

// for a, b in e {: the checker knows whether e has pairs or whether a is the number of the round
fn foreign_for_pair(mut f: Front, mut p: Parser, at: int, label: int, par: int, args: int) -> int {
    let start = p_at(f, p)
    let from = f.ast.k.n
    let own = p.work.n
    while p.pos < p.stop {
        p_push(p, p_pattern(f, p))
        if p.k != PU_COMMA() { break }
        p_next(f, p)
    }
    p_runs(f, from)
    let pat = node3(f.ast, P_TUPLE(), start, p_to(f, p), p_list(f, p, own), 0, 0)
    // for i, x := range xs of Go
    if p.k == PU_WALRUS() && p_peek(f, p, 1) == TK_NAME() {
        if f.src.tv.d[p.pos + 1] == FW_RANGE() {
            foreign_swap(f, p, 1518, p_at(f, p), f.src.te.d[p.pos + 1], "in", "`for i, x := range xs` is written `for (i, x) in xs.enumerate()`")
            p_next(f, p)
            p.k = KW_IN()
        }
    }
    p_want(f, p, KW_IN())
    let seq = p_head(f, p, 0)
    mut rec = p_loop_record(f, p, label, par, args)
    if rec == 0 { rec = rec_new(f.ast, L_SIZE()) }
    f.ast.pool.d[rec + L_PAIR()] = 1
    let b = p_loop_body(f, p, label)
    return node4(f.ast, N_FOR(), at, p_to(f, p), pat, seq, b, rec)
}

// let i = 0; i < n; i++   at the tokens from .. to - 1; `then` is the token behind the head
fn foreign_for_three(mut f: Front, mut p: Parser, at: int, label: int, from: int, to: int, then: int) -> int {
    let one = foreign_find(f, p, PU_SEMI(), from, to)
    let two = foreign_find(f, p, PU_SEMI(), one + 1, to)
    // the name stands before = or :=
    mut q = from
    while q < one && f.src.tk.d[q] != PU_EQ() && f.src.tk.d[q] != PU_WALRUS() { q += 1 }
    mut fits = two > 0 && q < one && q > from && q - from < 6
    if fits { fits = f.src.tk.d[q - 1] == TK_NAME() }
    if fits { fits = f.src.tk.d[one + 1] == TK_NAME() && f.src.tk.d[then] == PU_LBRC() }
    if !fits { return foreign_for_refused(f, p, at, from, to, then) }
    let id = f.src.tv.d[q - 1]
    let step = foreign_for_step(f, id, two + 1, to)
    let cmp = f.src.tk.d[one + 2]
    fits = step != 0 && f.src.tv.d[one + 1] == id && has_text(f, then)
    if step > 0 && cmp != PU_LT() && cmp != PU_LE() && !(cmp == PU_NE() && step == 1) { fits = false }
    if step < 0 && cmp != PU_GT() && cmp != PU_GE() { fits = false }
    let end = p.mate.d[then - p.base]
    if fits { fits = !foreign_changes(f, p, id, then + 1, end) && !foreign_bound_moves(f, p, one + 3, two, then + 1, end) }
    if !fits { return foreign_for_refused(f, p, at, from, to, then) }
    // the two bounds are read with the parser
    let word = p.pos - 1
    let stop = p.stop
    let mode = p.mode
    p.mode = 1
    p.stop = one
    p_go(f, p, q + 1)
    let a = p_expr(f, p)
    p.stop = two
    p_go(f, p, one + 3)
    let b = p_expr(f, p)
    p.stop = stop
    p.mode = mode
    p_go(f, p, then)
    let left = f.src.te.d[word]
    let right = f.src.te.d[then - 1]
    let seq = foreign_steps(f, p, a, b, cmp, step)
    let pat = node3(f.ast, P_BIND(), f.src.ts.d[q - 1], f.src.te.d[q - 1], id, 0, 0)
    f.ast.d.d[pat] = 1
    let base = p.fo.ed.n
    ed(p, left, f.ast.at.d[seq], " ")
    ed_name(f, p, id)
    ed_put(p, " in ")
    ed_node(p, f.ast.at.d[seq], right, seq)
    if f.src.ts.d[then] == right { ed(p, right, right, " ") }
    foreign_tell(f, p, base, 1518, at, right, "a loop that counts is written `for i in 0..n {`")
    let rec = p_loop_record(f, p, label, 0, 0)
    let body = p_loop_body(f, p, label)
    return node4(f.ast, N_FOR(), at, p_to(f, p), pat, seq, body, rec)
}

// i++, ++i, i += 2, i = i + 1: by how much; 0 = something else
fn foreign_for_step(f: Front, id: int, from: int, to: int) -> int {
    let n = to - from
    let k = f.src.tk.d[from]
    let k2 = f.src.tk.d[from + 1]
    if n == 2 {
        mut sign = k2
        mut name = from
        if k != TK_NAME() { sign = k ; name = from + 1 }
        if f.src.tk.d[name] != TK_NAME() || f.src.tv.d[name] != id { return 0 }
        if sign == PU_INC() { return 1 }
        if sign == PU_DEC() { return 0 - 1 }
        return 0
    }
    if k != TK_NAME() || f.src.tv.d[from] != id { return 0 }
    if n == 3 && f.src.tk.d[from + 2] == TK_INT() {
        let v = f.src.tv.d[from + 2]
        if v < 1 || v > 1000000 { return 0 }
        if k2 == PU_ADDEQ() { return v }
        if k2 == PU_SUBEQ() { return 0 - v }
        return 0
    }
    if n == 5 && k2 == PU_EQ() && f.src.tk.d[from + 2] == TK_NAME() && f.src.tv.d[from + 2] == id && f.src.tk.d[from + 4] == TK_INT() {
        let w = f.src.tv.d[from + 4]
        if w < 1 || w > 1000000 { return 0 }
        if f.src.tk.d[from + 3] == PU_ADD() { return w }
        if f.src.tk.d[from + 3] == PU_SUB() { return 0 - w }
    }
    return 0
}

// Does the body change a name that stands in the limit, or the length of a container there?
fn foreign_bound_moves(f: Front, mut p: Parser, from: int, to: int, first: int, end: int) -> bool {
    for i in irange(from, to) {
        if f.src.tk.d[i] != TK_NAME() || f.src.tk.d[i - 1] == PU_DOT() { continue }
        let id = f.src.tv.d[i]
        if f.src.tk.d[i + 1] == PU_LPAR() { continue }
        if foreign_changes(f, p, id, first, end) { return true }
        if f.src.tk.d[i + 1] != PU_DOT() { continue }
        mut j = first
        while j < end && p.fo.fuel > 0 {
            p.fo.fuel -= 1
            if f.src.tk.d[j] == TK_NAME() && f.src.tk.d[j + 1] == PU_DOT() { if f.src.tv.d[j] == id && foreign_grows(f, f.src.tv.d[j + 2]) { return true } }
            j += 1
        }
    }
    return false
}

// The values of a loop that counts: a..b, a..=b, (a..b).step_by(k), and downwards (b..=a).rev()
fn foreign_steps(mut f: Front, mut p: Parser, a: int, b: int, cmp: int, step: int) -> int {
    let at = f.ast.at.d[a]
    let to = f.ast.to.d[b]
    mut x = 0
    if step > 0 { x = node3(f.ast, N_RANGE(), at, to, a, b, b2i(cmp == PU_LE())) } else {
        mut low = b
        if cmp == PU_GT() {
            // i > b: down to b + 1
            if f.ast.k.d[b] == N_INT() && f.ast.b.d[b] == 0 { low = node3(f.ast, N_INT(), to, to, f.ast.a.d[b] + 1, 0, 0) } else {
                low = node3(f.ast, N_BIN(), f.ast.at.d[b], to, OP_ADD(), b, node3(f.ast, N_INT(), to, to, 1, 0, 0))
            }
        }
        x = node3(f.ast, N_RANGE(), at, to, low, a, 1)
        x = foreign_method(f, p, x, NM_REV(), 0)
    }
    if step == 1 || step == 0 - 1 { return x }
    return foreign_method(f, p, x, NM_STEP(), node3(f.ast, N_INT(), to, to, max2(step, 0 - step), 0, 0))
}

// x.name(v), or x.name() when v = 0, as a node at the place of x
fn foreign_method(mut f: Front, mut p: Parser, x: int, name: int, v: int) -> int {
    mut at = f.ast.at.d[x]
    mut to = f.ast.to.d[x]
    mut list = 0
    if v != 0 {
        if f.ast.to.d[v] > f.ast.at.d[v] {
            if to == at { at = f.ast.at.d[v] }
            at = min2(at, f.ast.at.d[v])
            to = max2(to, f.ast.to.d[v])
        }
        let from = p.work.n
        p_push(p, node3(f.ast, N_ARG(), f.ast.at.d[v], f.ast.to.d[v], v, 0, 0))
        list = p_list(f, p, from)
    }
    return node3(f.ast, N_CALL(), at, to, node3(f.ast, N_FIELD(), at, to, x, name, 0), list, 0)
}

fn foreign_for_refused(mut f: Front, mut p: Parser, at: int, from: int, to: int, then: int) -> int {
    let d = p_err(f, p, 138, at, f.src.te.d[max2(to - 1, p.pos)])
    if d >= 0 {
        say(f, "a `for` runs through values; a loop that changes its counter or its limit is a `while`")
        why(f, d, at)
        say(f, "`for i in 0..n {` counts up, `for i in (0..n).rev() {` down, `for i in (0..n).step_by(2) {` in steps; `mut i = 0`, then `while i < n { … i += 1 }` leaves everything open")
        // the condition as the head of a while
        let one = foreign_find(f, p, PU_SEMI(), from, to)
        mut two = 0 - 1
        if one >= 0 { two = foreign_find(f, p, PU_SEMI(), one + 1, to) }
        if two > one + 1 {
            fix(f, d, at, f.src.te.d[then - 1], 0)
            say(f, "while ")
            say_source(f, f.src.ts.d[one + 1], f.src.te.d[two - 1])
        }
    }
    p_go(f, p, max2(then, p.pos))
    foreign_body_aside(f, p)
    return node(f.ast, N_ERROR(), at, p_to(f, p))
}

// A declaration inside of a function: it moves out of it. The node of a statement that takes its place, or 0
fn p_inner_item(mut f: Front, mut p: Parser) -> int {
    let around = p.high
    // functions inside of this one come behind it
    let slot = p.lift.n
    ints_push(p.lift, 0)
    let d = p_item(f, p)
    p.high = around
    if d == 0 { return 0 }
    if f.ast.k.d[d] < D_FN() { return d }
    p.lift.d[slot] = d
    return 0
}
