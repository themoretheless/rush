// Declarations, parameters, types and patterns of other languages

// ---- declarations -----------------------------------------------------------------------------------------------------------------
fn foreign_is_fn(id: int) -> bool { return id >= FW_DEF() && id <= FW_FUN() }

// Does the word in hand, a name of the table, begin a declaration?
fn foreign_item_here(f: Front, p: Parser, id: int, next: int) -> bool {
    if id > FW_LAST() || f.src.tnl.d[p.pos + 1] == 1 { return false }
    let then = f.src.tk.d[min2(p.pos + 2, p.end)]
    if foreign_is_fn(id) { return next == TK_NAME() && (then == PU_LPAR() || then == PU_LT()) }
    if id >= FW_CLASS() && id <= FW_EXTENSION() { return next == TK_NAME() && (then == PU_LBRC() || then == PU_COLON() || then == PU_LT() || then == TK_NAME()) }
    if id >= FW_PUBLIC() && id <= FW_SEALED() && id != FW_AWAIT() { return foreign_modifies(f, p, next) }
    if id == FW_IMPORT() { return next == TK_NAME() || next == TK_STR() || next == PU_LBRC() || next == PU_MUL() || next == PU_LPAR() }
    if id == FW_FROM() { return next == TK_NAME() && foreign_find(f, p, TK_NAME(), p.pos + 2, p.stop) >= 0 && foreign_line_has(f, p, FW_IMPORT()) }
    if id == FW_PACKAGE() { return next == TK_NAME() && (f.src.tnl.d[p.pos + 2] == 1 || then == PU_SEMI()) }
    if id == FW_USING() { return next == TK_NAME() }
    if id == FW_MOD() || id == FW_NAMESPACE() { return next == TK_NAME() && (then == PU_LBRC() || then == PU_SEMI()) }
    return false
}

fn foreign_line_has(f: Front, p: Parser, id: int) -> bool {
    mut i = p.pos + 1
    while i < p.end && f.src.tnl.d[i] == 0 {
        if f.src.tk.d[i] == TK_NAME() { if f.src.tv.d[i] == id { return true } }
        i += 1
    }
    return false
}

// A word like public or async is in hand: does a declaration follow?
fn foreign_modifies(f: Front, p: Parser, next: int) -> bool {
    if next == KW_FN() || next == KW_STRUCT() || next == KW_ENUM() || next == KW_TRAIT() || next == KW_CONST() || next == KW_STATIC() || next == KW_PUB() { return true }
    if next != TK_NAME() { return next == KW_IMPL() }
    let id = f.src.tv.d[p.pos + 1]
    let then = f.src.tk.d[min2(p.pos + 2, p.end)]
    return (id >= FW_DEF() && id <= FW_SEALED() && id <= FW_LAST()) && (then == TK_NAME() || then == KW_FN() || then == KW_CONST() || then == KW_STATIC() || then == KW_STRUCT())
}

// public, export: pub; private, async, unsafe and others say nothing here
fn foreign_modifier(mut f: Front, mut p: Parser, id: int, next: int) -> bool {
    if id < FW_PUBLIC() || id > FW_SEALED() || f.src.tnl.d[p.pos + 1] == 1 || !foreign_modifies(f, p, next) { return false }
    if (id == FW_PUBLIC() || id == FW_EXPORT()) && next != KW_PUB() {
        foreign_swap(f, p, 1524, p_at(f, p), f.src.te.d[p.pos], "pub", "what other files may use is marked with `pub`")
        p_next(f, p)
        return true
    }
    if id == FW_ASYNC() { foreign_skip(f, p, 1528, "every function can wait: there is no `async`") } else {
        if id == FW_UNSAFE() { foreign_skip(f, p, 1552, "there is no `unsafe`: all code is checked") } else { foreign_skip(f, p, 1524, "only `pub` stands in front of declarations: everything else is private to its file") }
    }
    return true
}

// pub(crate)
fn foreign_pub(mut f: Front, mut p: Parser) {
    if p.k != PU_LPAR() || !p_glued(f, p) { return }
    let k = p_peek(f, p, 1)
    if p_mate(p) != p.pos + 2 { return }
    if k != KW_SELF() { if k != TK_NAME() { return } ; if f.src.tv.d[p.pos + 1] != FW_CRATE() && f.src.tv.d[p.pos + 1] != FW_SUPER() { return } }
    let base = p.fo.ed.n
    let at = p_at(f, p)
    ed(p, at, f.src.te.d[p.pos + 2], "")
    foreign_tell(f, p, base, 1524, at, f.src.te.d[p.pos + 2], "`pub(crate)` is written `pub`")
    p_go(f, p, p.pos + 3)
}

fn foreign_item(mut f: Front, mut p: Parser, at: int, flags: int, id: int) -> int {
    let start = p_at(f, p)
    let to = f.src.te.d[p.pos]
    if foreign_is_fn(id) {
        foreign_swap(f, p, 1524, start, to, "fn", "a function begins with `fn`")
        return p_fn(f, p, at, flags, 0)
    }
    if id == FW_CLASS() {
        foreign_swap(f, p, 1525, start, to, "struct", "there are no classes: a `struct` has fields, `impl` gives it functions")
        return p_struct(f, p, at, flags)
    }
    if id == FW_INTERFACE() || id == FW_PROTOCOL() {
        let open = foreign_find(f, p, PU_LBRC(), p.pos, p.stop)
        if open >= 0 {
            let end = p.mate.d[open - p.base]
            if end > open + 1 && foreign_find(f, p, PU_LPAR(), open + 1, end) < 0 {
                foreign_swap(f, p, 1525, start, to, "struct", "fields stand in a `struct`, functions in a `trait`")
                return p_struct(f, p, at, flags)
            }
        }
        foreign_swap(f, p, 1525, start, to, "trait", "fields stand in a `struct`, functions in a `trait`")
        return p_trait(f, p, at, flags)
    }
    if id == FW_EXTENSION() {
        foreign_swap(f, p, 1525, start, to, "impl", "`extension T { }` is written `impl T { }`")
        return p_impl(f, p, at, flags)
    }
    if (id == FW_MOD() || id == FW_NAMESPACE()) && p_peek(f, p, 2) == PU_LBRC() { return foreign_module(f, p) }
    foreign_import(f, p)
    return 0 - 1
}

// The line in hand goes, or a block in parentheses that begins in it
fn foreign_import(mut f: Front, mut p: Parser) {
    let from = p.pos
    p_next(f, p)
    while p.pos < p.stop && f.src.tnl.d[p.pos] == 0 && p.k != PU_SEMI() { p_hop(f, p) }
    if p.k == PU_SEMI() && p.pos < p.stop { p_next(f, p) }
    let base = p.fo.ed.n
    ed_cut_line(f, p, from, p.pos)
    foreign_tell(f, p, base, 1527, f.src.ts.d[from], f.src.te.d[p.pos - 1], "nothing is imported: the library and the other files of the program are known by their names")
}

// mod tests { … }: the declarations stand in the file itself
fn foreign_module(mut f: Front, mut p: Parser) -> int {
    let from = p.pos
    let end = p.mate.d[from + 2 - p.base]
    let base = p.fo.ed.n
    ed_cut_line(f, p, from, from + 3)
    ed_cut_line(f, p, end, end + 1)
    if has_text(f, end) { foreign_tell(f, p, base, 1527, f.src.ts.d[from], f.src.te.d[from + 1], "every file is a module, there are none inside of it") } else { ed_drop(p, base) }
    p_go(f, p, from + 2)
    p_enter(f, p)
    p.mode = 0
    while p.pos < p.stop {
        let before = p.pos
        if p.k == PU_SEMI() { p_semi(f, p) ; continue }
        if p_item_here(f, p) { p_inner_item(f, p) } else { p_item_kind(f, p, p_at(f, p), 0) }
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return 0 - 1
}

fn foreign_use(mut f: Front, mut p: Parser) -> int {
    let id = f.src.tv.d[p.pos + 1]
    if p_peek(f, p, 2) != PU_COLON2() && !(id >= FW_CRATE() && id <= FW_ALLOC()) { return 0 }
    foreign_import(f, p)
    return 0 - 1
}

// #[inline], #[derive(…)], #include <x>
fn foreign_attr(mut f: Front, mut p: Parser) {
    let from = p.pos
    let at = p_at(f, p)
    p_next(f, p)
    p_take(f, p, PU_BANG())
    if p.k != PU_LBRK() { p.pos = from ; foreign_import(f, p) ; return }
    let word = f.src.tv.d[p.pos + 1]
    let named = p_peek(f, p, 1) == TK_NAME()
    let one = p_mate(p) == p.pos + 2
    p_hop(f, p)
    let base = p.fo.ed.n
    if named && one && word == NM_INLINE() {
        ed(p, at, p_to(f, p), "@inline")
        foreign_tell(f, p, base, 1523, at, p_to(f, p), "`#[inline]` is written `@inline`")
        p_push(p, node3(f.ast, D_ATTR(), at, p_to(f, p), NM_INLINE(), 0, 0))
        return
    }
    ed_cut_line(f, p, from, p.pos)
    if named && one && word == NM_TEST() {
        p.fo.test = at
        foreign_tell(f, p, base, 1523, at, p_to(f, p), "a test is written `test ~what it shows~ { … }`")
        return
    }
    foreign_tell(f, p, base, 1523, at, p_to(f, p), "structures can be compared, copied and printed by themselves: nothing is derived")
}

// fn fmt in impl Display: show
fn foreign_show(mut f: Front, mut p: Parser, name: int) -> int {
    let y = p.fo.trait_y
    if name != FW_FMT() || y == 0 { return name }
    if f.ast.k.d[y] != Y_NAME() { return name }
    let id = path_last(f, f.ast.a.d[y])
    if id != FW_DISPLAY() && id != FW_BIG_DEBUG() && id != FW_BIG_SHOW() { return name }
    let to = p_to(f, p)
    foreign_swap(f, p, 1542, to - 3, to, "show", "how a value is written as text is told by `impl Show for T { fn show(self, mut w: String) { … } }`")
    return FW_SHOW()
}

// #[test] fn adds() {   the head of the function is read
fn foreign_test(mut f: Front, mut p: Parser, r: int) {
    p.fo.test = 0 - 1
    let name = f.ast.pool.d[r + R_NAME_AT()]
    mut at = name
    while at > 0 && f.src.text.d[at - 1] <= 32 { at -= 1 }
    at -= 2
    if at < 0 || f.src.text.d[at] != 102 || f.src.text.d[at + 1] != 110 || p.k != PU_LBRC() { return }
    mut end = name
    while byte_is_letter(f.src.text.d[end]) || byte_is_digit(f.src.text.d[end]) { end += 1 }
    let base = p.fo.ed.n
    ed(p, at, p_to(f, p), "test ")
    put(p.fo.edt, 34)
    ed_source(f, p, name, end)
    put(p.fo.edt, 34)
    foreign_tell(f, p, base, 1523, at, end, "a test is written `test ~what it shows~ { … }`")
}

// ---- functions ----------------------------------------------------------------------------------------------------------------------
// Behind the parameters stands something that is no arrow: `: T` of TypeScript, `T` of Go
fn foreign_result(mut f: Front, mut p: Parser) -> int {
    if p_line(f, p) || p.pos >= p.stop { return 0 }
    let base = p.fo.ed.n
    let at = p_at(f, p)
    if p.k == PU_COLON() {
        if f.src.tnl.d[p.pos + 1] == 1 { return 0 }
        ed(p, p_to(f, p), f.src.te.d[p.pos], " ->")
        p_next(f, p)
    } else {
        if p.k == PU_LPAR() || p.k == KW_FN() || !p_type_here(f, p) { return 0 }
        ed(p, at, at, "-> ")
    }
    foreign_tell(f, p, base, 1524, at, f.src.te.d[p.pos], "the type of the result stands behind `->`")
    return foreign_nothing(f, p, p_type(f, p), at)
}

// -> (), -> void, -> None, -> () ! E: t is the type that was read, `at` where the arrow stands. What the function gives, or 0
fn foreign_nothing(mut f: Front, mut p: Parser, t: int, at: int) -> int {
    let k = f.ast.k.d[t]
    let to = p_to(f, p)
    mut start = at
    while start > 0 && f.src.text.d[start - 1] == 32 { start -= 1 }
    if k == Y_RES() {
        let u = f.ast.a.d[t]
        if !foreign_unit(f, u) || f.src.text.d[f.ast.at.d[u]] == 60 { return t }
        // the sign ! behind it; a Result<(), E> has none yet
        mut q = f.ast.to.d[u]
        while q < to && f.src.text.d[q] == 32 { q += 1 }
        if f.src.text.d[q] != 33 { return t }
        let base = p.fo.ed.n
        ed(p, start, q, " ")
        foreign_tell(f, p, base, 1525, at, q, "a function without a value names only its error: `fn f() ! Error`")
        return t
    }
    if !foreign_unit(f, t) { return t }
    let base2 = p.fo.ed.n
    ed(p, start, to, "")
    foreign_tell(f, p, base2, 1525, at, to, "a function without a value has no `->`")
    return 0
}

fn foreign_unit(f: Front, t: int) -> bool {
    let k = f.ast.k.d[t]
    if k == Y_TUPLE() { return list_len(f.ast, f.ast.a.d[t]) == 0 }
    if k != Y_NAME() || f.ast.b.d[t] != 0 { return false }
    let id = path_last(f, f.ast.a.d[t])
    return id == FW_VOID() || id == NM_NOTHING() || id == FW_UNIT() || id == FW_BIG_VOID()
}

// A last Ok(()) of a function without a value
fn foreign_fn_end(mut f: Front, mut p: Parser, r: int, alias: int) {
    p.fo.alias.n = alias
    let body = f.ast.pool.d[r + R_BODY()]
    let t = f.ast.pool.d[r + R_RESULT()]
    if body == 0 || t == 0 { return }
    if f.ast.k.d[t] != Y_RES() || f.ast.k.d[body] != N_BLOCK() { return }
    if !foreign_unit(f, f.ast.a.d[t]) { return }
    let x = f.ast.b.d[body]
    if x == 0 { return }
    if f.ast.k.d[x] != N_CALL() || list_len(f.ast, f.ast.b.d[x]) != 1 { return }
    let g = f.ast.a.d[x]
    if f.ast.k.d[g] != N_NAME() || f.ast.k.d[f.ast.a.d[list_at(f.ast, f.ast.b.d[x], 0)]] != N_UNIT() { return }
    if f.ast.a.d[g] != NM_OK() { return }
    f.ast.b.d[body] = 0
    mut at = f.ast.at.d[x]
    mut to = f.ast.to.d[x]
    while f.src.text.d[to] == 59 || f.src.text.d[to] == 32 { to += 1 }
    if f.src.text.d[to] == 10 { while at > 0 && f.src.text.d[at - 1] == 32 { at -= 1 } }
    let base = p.fo.ed.n
    ed(p, at, f.ast.to.d[x], "")
    foreign_tell(f, p, base, 1525, f.ast.at.d[x], f.ast.to.d[x], "a function without a value needs no `Ok(())` at its end")
}

// No { behind the head: `:` of Python, `=` and `=>` in front of one expression
fn foreign_fn_body(mut f: Front, mut p: Parser) -> int {
    if (p.k != PU_EQ() && p.k != PU_FAT()) || p_line(f, p) { return p_no_brace(f, p) }
    let at = p_at(f, p)
    let base = p.fo.ed.n
    ed(p, at, f.src.te.d[p.pos], "{")
    p_next(f, p)
    let v = p_expr(f, p)
    ed(p, p_to(f, p), p_to(f, p), " }")
    foreign_tell(f, p, base, 1524, at, p_to(f, p), "the body of a function stands in braces: `fn f(x: int) -> int { x + 1 }`")
    return foreign_block_of(f, v)
}

// &self, &mut self, `int x` and `x int` as parameters; -1 = an ordinary one
fn foreign_param(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    if p.k == PU_AND() {
        mut i = p.pos + 1
        if f.src.tk.d[i] == TK_LIFE() { i += 1 }
        mut changes = 0
        if f.src.tk.d[i] == KW_MUT() { changes = 1 }
        if f.src.tk.d[i + changes] != KW_SELF() { return 0 - 1 }
        let base = p.fo.ed.n
        ed(p, at, f.src.ts.d[i], "")
        foreign_tell(f, p, base, 1505, at, f.src.te.d[i], "`&self` is written `self`, `&mut self` is written `mut self`")
        p_go(f, p, i + changes + 1)
        return node4(f.ast, D_PARAM(), at, p_to(f, p), NM_SELF(), 0, 0, changes)
    }
    if p.k != TK_NAME() || p_peek(f, p, 1) != TK_NAME() { return 0 - 1 }
    let then = f.src.tk.d[p.pos + 2]
    if p.pos + 2 < p.stop && then != PU_COMMA() && then != PU_EQ() { return 0 - 1 }
    let a = p_val(f, p)
    let b = f.src.tv.d[p.pos + 1]
    let base2 = p.fo.ed.n
    let to = f.src.te.d[p.pos + 1]
    mut name = a
    mut ty = p.pos + 1
    if foreign_is_type(f, a) && !foreign_is_type(f, b) {
        name = b
        ty = p.pos
        ed(p, at, to, "")
        ed_name(f, p, b)
        ed_put(p, ": ")
        ed_name(f, p, a)
    } else { ed(p, f.src.te.d[p.pos], f.src.te.d[p.pos], ":") }
    foreign_tell(f, p, base2, 1524, at, to, "the type stands behind the name: `x: int`")
    let word = node3(f.ast, N_NAME(), f.src.ts.d[ty], f.src.te.d[ty], f.src.tv.d[ty], 0, 0)
    let t = node3(f.ast, Y_NAME(), f.src.ts.d[ty], f.src.te.d[ty], word, 0, 0)
    p_go(f, p, p.pos + 2)
    mut other = 0
    if p_take(f, p, PU_EQ()) { other = p_expr(f, p) }
    return node4(f.ast, D_PARAM(), at, p_to(f, p), name, t, other, 0)
}

// self: &Self
fn foreign_self_type(mut f: Front, mut p: Parser) {
    if p.k != PU_COLON() { return }
    let at = p_to(f, p)
    let mark = diags_mark(f)
    p_next(f, p)
    let ty = p_type(f, p)
    if ty > 0 { diags_drop(f, mark) }
    foreign_swap(f, p, 1505, at, p_to(f, p), "", "`self` needs no type")
}

// x: &mut T is mut x: T. at: where the parameter begins; the colon is read. The type, or 0
fn foreign_mut_param(mut f: Front, mut p: Parser, at: int, changes: int) -> int {
    if p.k != PU_AND() { return 0 }
    mut i = p.pos + 1
    if f.src.tk.d[i] == TK_LIFE() { i += 1 }
    if f.src.tk.d[i] != KW_MUT() { return 0 }
    let base = p.fo.ed.n
    let from = p.pos
    if changes == 0 { ed(p, at, at, "mut ") }
    ed_cut(f, p, from, i + 1)
    foreign_tell(f, p, base, 1505, f.src.ts.d[from], f.src.te.d[i], "a parameter that the function changes is written `mut x: T`")
    p_go(f, p, i + 1)
    return p_type(f, p)
}

// ---- type parameters that are functions: fn f<F: Fn(int) -> int>(g: F) -------------------------------------------------------------------
fn foreign_fn_bounds(mut f: Front, mut p: Parser, r: int) {
    let gens = f.ast.pool.d[r + R_GENS()]
    let count = list_len(f.ast, gens)
    if count == 0 { return }
    let rules = f.ast.pool.d[r + R_WHERE()]
    for i in irange(0, count) {
        let g = list_at(f.ast, gens, i)
        let id = f.ast.a.d[g]
        mut t = foreign_only_fn(f, f.ast.b.d[g])
        mut rule = 0
        for j in irange(0, list_len(f.ast, rules)) {
            let c = list_at(f.ast, rules, j)
            let who = f.ast.c.d[c]
            if t != 0 || f.ast.k.d[who] != Y_NAME() || f.ast.b.d[who] != 0 { continue }
            if path_last(f, f.ast.a.d[who]) == id && f.ast.k.d[f.ast.a.d[who]] == N_NAME() { t = foreign_only_fn(f, f.ast.d.d[c]) ; rule = c }
        }
        if t == 0 { continue }
        let base = p.fo.ed.n
        foreign_cut_item(f, p, g, count == 1, 1)
        if rule != 0 { foreign_cut_item(f, p, rule, list_len(f.ast, rules) == 1, 5) }
        let list = f.ast.pool.d[r + R_PARAMS()]
        for q in irange(0, list_len(f.ast, list)) { foreign_put_type(f, p, f.ast.b.d[list_at(f.ast, list, q)], id, t) }
        foreign_tell(f, p, base, 1540, f.ast.at.d[g], f.ast.to.d[g], "a parameter that is a function has its type in place: `f: fn(int) -> int`")
    }
}

fn foreign_only_fn(f: Front, bounds: int) -> int {
    if list_len(f.ast, bounds) != 1 { return 0 }
    let t = list_at(f.ast, bounds, 0)
    if f.ast.k.d[t] != Y_FN() { return 0 }
    return t
}

// Takes an item with its comma out of <…> or where …; alone: with the sign or the word (n letters) in front of it
fn foreign_cut_item(f: Front, mut p: Parser, x: int, alone: bool, n: int) {
    mut at = f.ast.at.d[x]
    mut to = f.ast.to.d[x]
    mut q = to
    while f.src.text.d[q] == 32 { q += 1 }
    if f.src.text.d[q] == 44 { to = q + 1 }
    if alone {
        while at > 0 && f.src.text.d[at - 1] <= 32 { at -= 1 }
        at -= n
        if n == 1 { while f.src.text.d[to] == 32 { to += 1 } ; to += 1 } else { while at > 0 && f.src.text.d[at - 1] == 32 { at -= 1 } }
    } else {
        if to > q { while f.src.text.d[to] <= 32 && f.src.text.d[to] > 0 { to += 1 } } else {
            while at > 0 && f.src.text.d[at - 1] <= 32 { at -= 1 }
            if at > 0 && f.src.text.d[at - 1] == 44 { at -= 1 }
        }
    }
    ed(p, at, to, "")
}

fn foreign_put_type(mut f: Front, mut p: Parser, y: int, id: int, t: int) {
    if y == 0 || y == t { return }
    if f.ast.k.d[y] == Y_NAME() && f.ast.b.d[y] == 0 {
        let w = f.ast.a.d[y]
        if f.ast.k.d[w] == N_NAME() && f.ast.a.d[w] == id { ed_node(p, f.ast.at.d[y], f.ast.to.d[y], t) }
        return
    }
    if f.ast.k.d[y] == Y_OPT() || f.ast.k.d[y] == Y_MUT() || f.ast.k.d[y] == Y_RUN() { foreign_put_type(f, p, f.ast.a.d[y], id, t) }
}

// ---- structures and enums ------------------------------------------------------------------------------------------------------------------
// struct P;
fn foreign_no_fields(mut f: Front, mut p: Parser, r: int) {
    if p.k == PU_SEMI() || p.pos >= p.stop || f.src.tnl.d[p.pos] == 1 {
        let to = p_to(f, p)
        foreign_swap(f, p, 1525, to, to, " { }", "a structure without fields is written `struct P { }`")
        return
    }
    p_missing(f, p, PU_LBRC(), "before the fields")
    p_skip_line(f, p)
}

// `int x` as a field; -1 = nothing foreign
fn foreign_part(mut f: Front, mut p: Parser, kind: int, doc: int, at: int) -> int {
    if kind != 0 || p.k != TK_NAME() || p_peek(f, p, 1) != TK_NAME() || f.src.tnl.d[p.pos + 1] == 1 { return 0 - 1 }
    let a = p_val(f, p)
    if a >= FW_PUBLIC() && a <= FW_SEALED() && p_peek(f, p, 2) == PU_COLON() {
        if a == FW_PUBLIC() { foreign_swap(f, p, 1524, p_at(f, p), f.src.te.d[p.pos], "pub", "what other files may use is marked with `pub`") ; p_next(f, p) } else {
            foreign_skip(f, p, 1524, "only `pub` stands in front of declarations: everything else is private to its file")
        }
        return 0 - 1
    }
    if (a == FW_VAR() || a == FW_VAL()) && p_peek(f, p, 2) == PU_COLON() { foreign_skip(f, p, 1525, "a field is written `name: type`") ; return 0 - 1 }
    if !(p.pos + 2 >= p.stop || f.src.tnl.d[p.pos + 2] == 1 || p_peek(f, p, 2) == PU_SEMI() || p_peek(f, p, 2) == PU_COMMA()) { return 0 - 1 }
    let x = foreign_param_like(f, p)
    f.ast.xt.d[x] = p_doc_record(f, doc, 0)
    return x
}

fn foreign_param_like(mut f: Front, mut p: Parser) -> int {
    let stop = p.stop
    p.stop = p.pos + 2
    let x = foreign_param(f, p)
    p.stop = stop
    return node4(f.ast, D_FIELD(), f.ast.at.d[x], f.ast.to.d[x], f.ast.a.d[x], f.ast.b.d[x], 0, 0)
}

// y [int], y *T: a type without the colon
fn foreign_field_type(mut f: Front, mut p: Parser, name: int) -> int {
    if name == 0 || !p_type_here(f, p) { return p_untyped(f, p, name) }
    let to = p_to(f, p)
    foreign_swap(f, p, 1525, to, to, ":", "a field is written `name: type`")
    return p_type(f, p)
}

// Box { w: f32 } as a variant
fn foreign_variant_parts(mut f: Front, mut p: Parser) -> int {
    if p.k != PU_LBRC() || f.src.tnl.d[p.pos] == 1 { return 0 }
    let open = p.pos
    let end = p_mate(p)
    let base = p.fo.ed.n
    if open + 1 == end { ed(p, f.src.te.d[open - 1], f.src.te.d[end], "") ; p_go(f, p, end + 1) } else { ed_open(f, p, open, "(") }
    mut list = 0
    if p.pos == open {
        list = p_places(f, p)
        foreign_shut_list(f, p, end)
    }
    if has_text(f, end) { foreign_tell(f, p, base, 1508, f.src.ts.d[open], f.src.te.d[open], "the parts of a variant stand in parentheses: `Box(w: f32, h: f32)`") } else { ed_drop(p, base) }
    return list
}

fn foreign_member_item(mut f: Front, mut p: Parser, kind: int, at: int, flags: int) -> int {
    let id = p_val(f, p)
    if kind > 1 && p_peek(f, p, 1) == PU_LPAR() && p.pos > p.base {
        // name(): T of TypeScript
        let at2 = p_at(f, p)
        foreign_swap(f, p, 1524, at2, at2, "fn ", "a function begins with `fn`")
        p.pos -= 1
        return p_fn(f, p, at, flags, b2i(kind == 2))
    }
    if !foreign_is_fn(id) || p_peek(f, p, 1) != TK_NAME() { return 0 }
    foreign_swap(f, p, 1524, p_at(f, p), f.src.te.d[p.pos], "fn", "a function begins with `fn`")
    return p_fn(f, p, at, flags, b2i(kind == 2))
}

// enum class Color
fn foreign_enum_word(mut f: Front, mut p: Parser) {
    if !p_word(f, p, FW_CLASS()) || p_peek(f, p, 1) != TK_NAME() { return }
    foreign_skip(f, p, 1525, "`enum class` is written `enum`")
}

fn foreign_impl_end(mut f: Front, mut p: Parser, r: int, alias: int) { p.fo.alias.n = alias }

// type Item = T in an impl: T itself is written where Item stands, and as an argument of the trait
fn foreign_member_type(mut f: Front, mut p: Parser, kind: int) {
    let from = p.pos
    let at = p_at(f, p)
    p_next(f, p)
    let name = p_name(f, p, "a type")
    if kind == 2 || p.k != PU_EQ() {
        p_skip_line(f, p)
        p.quiet = from - 1
        let d = p_err(f, p, 127, at, p_to(f, p))
        if d >= 0 {
            say(f, "a trait has functions and constants; a type that belongs to it is a parameter of the trait")
            why(f, d, at)
            say(f, "`trait Shelf<T> { fn first(self) -> T? }`, `impl Shelf<Book> for Room`")
            fix(f, d, at, p_to(f, p), 0)
        }
        p.quiet = max2(p.quiet, p.pos - 1)
        return
    }
    p_next(f, p)
    let t = p_type(f, p)
    if name != 0 { ints_push(p.fo.alias, name) ; ints_push(p.fo.alias, t) }
    if p.k == PU_SEMI() && p.pos < p.stop { p_next(f, p) }
    let base = p.fo.ed.n
    foreign_trait_argument(f, p, name, t)
    ed_cut_line(f, p, from, p.pos)
    foreign_tell(f, p, base, 1542, at, p_to(f, p), "an implementation names no types: `impl Iter<int> for Count`, `impl Add<V, V> for V`")
}

fn foreign_trait_argument(f: Front, mut p: Parser, name: int, t: int) {
    let y = p.fo.trait_y
    if y == 0 || (name != FW_OUTPUT() && name != FW_ITEM()) { return }
    if f.ast.k.d[y] != Y_NAME() { return }
    let to = f.ast.to.d[y]
    if f.ast.b.d[y] != 0 { ed(p, to - 1, to - 1, ", ") } else {
        ed(p, to, to, "<")
        let id = path_last(f, f.ast.a.d[y])
        if name == FW_OUTPUT() && !name_is(f.nm, id, "Neg") && p.fo.self_y != 0 { ed_source(f, p, f.ast.at.d[p.fo.self_y], f.ast.to.d[p.fo.self_y]) ; ed_put(p, ", ") }
    }
    ed_source(f, p, f.ast.at.d[t], f.ast.to.d[t])
    if f.ast.b.d[y] == 0 { ed_put(p, ">") }
}

// ---- types -------------------------------------------------------------------------------------------------------------------------------
// No type of the language begins with the token in hand; 0 = none of another language either
fn foreign_no_type(mut f: Front, mut p: Parser) -> int {
    let k = p.k
    let i = p.pos
    let at = p_at(f, p)
    let base = p.fo.ed.n
    if k == PU_AND() || k == PU_LAND() || k == PU_MUL() {
        p_next(f, p)
        if p.k == TK_LIFE() { p_next(f, p) }
        if p.k == KW_CONST() { p_next(f, p) }
        if k == PU_MUL() && p.k == KW_MUT() { p_next(f, p) }
        ed_cut(f, p, i, p.pos)
        foreign_tell(f, p, base, 1510, at, f.src.te.d[i], "`&T` is written `T`, `&mut T` is written `mut T`: nobody handles addresses")
        return p_type_base(f, p)
    }
    if k == KW_CONST() && p_peek(f, p, 1) == TK_NAME() {
        foreign_skip(f, p, 1510, "`&T` is written `T`, `&mut T` is written `mut T`: nobody handles addresses")
        return p_type_base(f, p)
    }
    if k == KW_IMPL() {
        p_next(f, p)
        let id = p_val(f, p)
        if p.k == KW_FN() || (p.k == TK_NAME() && id >= FW_FN() && id <= FW_FNONCE()) {
            ed_cut(f, p, i, i + 1)
            foreign_tell(f, p, base, 1510, at, f.src.te.d[i], "a function as a type is written `fn(A) -> B`")
            return p_type_base(f, p)
        }
        ed(p, at, f.src.te.d[i], "dyn")
        foreign_tell(f, p, base, 1510, at, f.src.te.d[i], "`impl Shape` as a type is written `dyn Shape`")
        let t = p_type_base(f, p)
        foreign_more_bounds(f, p)
        return node3(f.ast, Y_DYN(), at, p_to(f, p), t, 0, 0)
    }
    return 0
}

// + Send + 'static behind dyn T
fn foreign_more_bounds(mut f: Front, mut p: Parser) {
    if p.k != PU_ADD() { return }
    let base = p.fo.ed.n
    let from = p.pos
    let mark = p_to(f, p)
    while p.k == PU_ADD() && p.pos < p.stop {
        p_next(f, p)
        if p.k == TK_NAME() { p_path(f, p) } else { if p.k == TK_LIFE() { p_next(f, p) } }
    }
    ed(p, mark, p_to(f, p), "")
    foreign_tell(f, p, base, 1510, f.src.ts.d[from], p_to(f, p), "only one trait stands behind `dyn`; what tasks may share is known by itself")
}

// []T of Go: the brackets are in hand
fn foreign_go_run(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let base = p.fo.ed.n
    ed(p, f.src.ts.d[p.pos + 1], f.src.te.d[p.pos + 1], "")
    p_go(f, p, p.pos + 2)
    let t = p_type_base(f, p)
    ed(p, p_to(f, p), p_to(f, p), "]")
    foreign_tell(f, p, base, 1510, at, p_to(f, p), "a run is written `[T]`, a list that grows `List<T>`")
    return node3(f.ast, Y_RUN(), at, p_to(f, p), t, 0, 0)
}

// Behind the type t: T[] of TypeScript, T | null. The new type or 0
fn foreign_type_on(mut f: Front, mut p: Parser, t: int, at: int) -> int {
    let i = p.pos
    let base = p.fo.ed.n
    if f.src.tnl.d[i] == 1 { return 0 }
    if p.k == PU_LBRK() {
        if p_mate(p) != i + 1 || !p_glued(f, p) { return 0 }
        ed(p, at, at, "[")
        ed(p, f.src.ts.d[i], f.src.te.d[i], "")
        foreign_tell(f, p, base, 1510, at, f.src.te.d[i + 1], "a run is written `[T]`, a list that grows `List<T>`")
        p_go(f, p, i + 2)
        return node3(f.ast, Y_RUN(), at, p_to(f, p), t, 0, 0)
    }
    if p.k != PU_OR() || p.fo.bars == 1 || p_peek(f, p, 1) != TK_NAME() { return 0 }
    let id = f.src.tv.d[i + 1]
    if id != NM_NOTHING() && !(id >= FW_NULL() && id <= FW_NULLPTR()) { return 0 }
    ed(p, f.src.te.d[i - 1], f.src.te.d[i + 1], "?")
    foreign_tell(f, p, base, 1510, f.src.ts.d[i], f.src.te.d[i + 1], "a value that may be missing has the type `T?`")
    p_go(f, p, i + 2)
    return node3(f.ast, Y_OPT(), at, p_to(f, p), t, 0, 0)
}

// Option<T>, Result<T, E>, Fn(A) -> B, List[int], Self::Item: the type that begins with this name, or 0
fn foreign_type_name(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let i = p.pos
    let id = p_val(f, p)
    let next = p_peek(f, p, 1)
    if id >= FW_CRATE() && id <= FW_ALLOC() && next == PU_COLON2() { foreign_namespace_drop(f, p) ; return p_type_base(f, p) }
    if (id == FW_FMT() || id == FW_IO() || id == FW_ANYHOW()) && next == PU_COLON2() && p_peek(f, p, 2) == TK_NAME() {
        if id != FW_ANYHOW() && f.src.tv.d[i + 2] == FW_BIG_RESULT() && p_peek(f, p, 3) != PU_LT() {
            // fmt::Result: nothing can fail there
            p_go(f, p, i + 3)
            return node(f.ast, Y_TUPLE(), at, p_to(f, p))
        }
        let base3 = p.fo.ed.n
        p_go(f, p, i + 2)
        ed_cut(f, p, i, p.pos)
        foreign_tell(f, p, base3, 1506, at, f.src.te.d[i + 1], "names of the library and of other files need no `std::` or `crate::` in front")
        return p_type_base(f, p)
    }
    if id == FW_FORMATTER() && !foreign_mine(p, id) {
        p_next(f, p)
        if p.k == PU_LT() { p_type_args(f, p) }
        foreign_swap(f, p, 1542, at, p_to(f, p), "String", "how a value is written as text is told by `impl Show for T { fn show(self, mut w: String) { … } }`")
        return node3(f.ast, Y_NAME(), at, p_to(f, p), node3(f.ast, N_NAME(), at, p_to(f, p), FW_BIG_STRING(), 0, 0), 0, 0)
    }
    if p.k == KW_SELFTYPE() && (next == PU_COLON2() || next == PU_DOT()) && p_peek(f, p, 2) == TK_NAME() {
        let part = f.src.tv.d[i + 2]
        mut j = 0
        while j + 1 < p.fo.alias.n {
            if p.fo.alias.d[j] == part {
                let t = p.fo.alias.d[j + 1]
                let base = p.fo.ed.n
                ed(p, at, f.src.te.d[i + 2], "")
                ed_source(f, p, f.ast.at.d[t], f.ast.to.d[t])
                foreign_tell(f, p, base, 1542, at, f.src.te.d[i + 2], "an implementation names no types: `impl Iter<int> for Count`, `impl Add<V, V> for V`")
                p_go(f, p, i + 3)
                // the text is read again; the type itself has its place elsewhere
                return node(f.ast, Y_ANY(), at, p_to(f, p))
            }
            j += 2
        }
        return 0
    }
    if id >= FW_FN() && id <= FW_FNONCE() && next == PU_LPAR() {
        foreign_swap(f, p, 1510, at, f.src.te.d[i], "fn", "a function as a type is written `fn(A) -> B`")
        return p_type_fn(f, p, at, 0)
    }
    if next != PU_LT() || foreign_mine(p, id) || f.src.ts.d[i + 1] != f.src.te.d[i] { return 0 }
    if id != FW_OPTION() && id != FW_OPTIONAL() && id != FW_BIG_RESULT() { return 0 }
    let base2 = p.fo.ed.n
    p_next(f, p)
    p_next(f, p)
    let first = p_at(f, p)
    let a = p_type(f, p)
    let k = f.ast.k.d[a]
    if id != FW_BIG_RESULT() {
        let end = p_to(f, p)
        p_close_angle(f, p)
        let wraps = k == Y_FN() || k == Y_RES() || k == Y_DYN() || k == Y_MUT()
        if wraps { ed(p, at, first, "(") ; ed(p, end, p_to(f, p), ")?") } else { ed(p, at, first, "") ; ed(p, end, p_to(f, p), "?") }
        foreign_tell(f, p, base2, 1510, at, f.src.te.d[i], "`Option<T>` is written `T?`")
        return node3(f.ast, Y_OPT(), at, p_to(f, p), a, 0, 0)
    }
    ed(p, at, first, "")
    let end2 = p_to(f, p)
    mut e = 0
    if p_take(f, p, PU_COMMA()) {
        ed(p, end2, p_at(f, p), " ! ")
        e = p_type(f, p)
        let q = p_to(f, p)
        p_close_angle(f, p)
        ed(p, q, p_to(f, p), "")
    } else {
        p_close_angle(f, p)
        ed(p, end2, p_to(f, p), " ! Error")
    }
    foreign_tell(f, p, base2, 1510, at, f.src.te.d[i], "`Result<T, E>` is written `T ! E`")
    return node3(f.ast, Y_RES(), at, p_to(f, p), a, e, 0)
}

// List[int], dict[str, int]: the bracket is in hand behind the path. The arguments, or 0
fn foreign_type_brackets(mut f: Front, mut p: Parser) -> int {
    let open = p.pos
    let end = p_mate(p)
    if !p_glued(f, p) || end == open + 1 || !has_text(f, end) { return 0 }
    let base = p.fo.ed.n
    ed(p, f.src.ts.d[open], f.src.te.d[open], "<")
    let from = p.work.n
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        p_push(p, p_type_arg(f, p))
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    ed(p, f.src.ts.d[end], f.src.te.d[end], ">")
    foreign_tell(f, p, base, 1510, f.src.ts.d[open], f.src.te.d[end], "arguments of types stand between `<` and `>`: `List<int>`")
    return p_list(f, p, from)
}

// dyn Error, Box<dyn std::error::Error>: errors of every kind are an Error. The words behind dyn are read
fn foreign_dyn(mut f: Front, mut p: Parser, at: int, t: int) -> int {
    foreign_more_bounds(f, p)
    if f.ast.k.d[t] != Y_NAME() { return 0 }
    if path_last(f, f.ast.a.d[t]) != FW_BIG_ERROR() || foreign_mine(p, FW_BIG_ERROR()) { return 0 }
    foreign_swap(f, p, 1510, at, f.ast.at.d[t], "", "`Error` is the type for errors of every kind")
    return t
}

// <'a, T>: the sign < is read
fn foreign_lives(mut f: Front, mut p: Parser) -> bool {
    mut alone = false
    while p.k == TK_LIFE() && p.pos < p.stop {
        let i = p.pos
        let base = p.fo.ed.n
        p_next(f, p)
        if p.k == PU_COLON() && p_peek(f, p, 1) == TK_LIFE() { p_next(f, p) ; p_next(f, p) }
        if p_take(f, p, PU_COMMA()) { ed_cut(f, p, i, p.pos) } else {
            alone = f.src.tk.d[i - 1] == PU_LT()
            if alone { ed(p, f.src.ts.d[i - 1], p_at(f, p) + 1, "") } else { ed(p, f.src.ts.d[i], p_to(f, p), "") }
        }
        foreign_tell(f, p, base, 1510, f.src.ts.d[i], f.src.te.d[i], "how long a value lives is found by the compiler: there are no `'a`")
        if p_angle_end(p.k) { return alone }
    }
    return false
}

// T: 'a + Show
fn foreign_life_bound(mut f: Front, mut p: Parser) -> bool {
    if p.k != TK_LIFE() { return false }
    let i = p.pos
    let base = p.fo.ed.n
    p_next(f, p)
    let more = p_take(f, p, PU_ADD())
    if more { ed_cut(f, p, i, p.pos) } else { ed(p, f.src.te.d[i - 2], p_to(f, p), "") }
    foreign_tell(f, p, base, 1510, f.src.ts.d[i], f.src.te.d[i], "how long a value lives is found by the compiler: there are no `'a`")
    return !more
}

// ---- patterns ---------------------------------------------------------------------------------------------------------------------------------
// &x, ref x, else: the pattern, or 0
fn foreign_pattern(mut f: Front, mut p: Parser) -> int {
    let i = p.pos
    let at = p_at(f, p)
    if p.k == PU_AND() || p.k == PU_LAND() || (p.k == TK_NAME() && p_val(f, p) == FW_REF()) {
        if p.k == TK_NAME() { let t = p_peek(f, p, 1) ; if t != TK_NAME() && t != KW_MUT() { return 0 } }
        if p.k == PU_AND() && p_peek(f, p, 1) == KW_MUT() { p_next(f, p) }
        p_next(f, p)
        let base = p.fo.ed.n
        ed_cut(f, p, i, p.pos)
        foreign_tell(f, p, base, 1505, at, f.src.te.d[i], "`&x` and `*x` are written `x`; `mut x` lets a function change x")
        return p_pattern(f, p)
    }
    if p.k == KW_ELSE() && (p_peek(f, p, 1) == PU_FAT() || p_peek(f, p, 1) == PU_ARROW()) {
        foreign_swap(f, p, 1543, at, f.src.te.d[i], "_", "the arm for everything else is `_ => …`")
        p_next(f, p)
        return node(f.ast, P_WILD(), at, p_to(f, p))
    }
    return 0
}

// null as a pattern would be a new name that fits everything
fn foreign_null(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    foreign_swap(f, p, 1515, at, f.src.te.d[p.pos], "None", "a missing value is `None`")
    p_next(f, p)
    let x = node(f.ast, N_NONE(), at, p_to(f, p))
    return node3(f.ast, P_LIT(), at, p_to(f, p), x, 0, 0)
}

// Does the brace in hand hold parts of a pattern? In a head it does when =, { or && follow it
fn foreign_pattern_brace(f: Front, p: Parser, i: int) -> bool {
    if f.src.tk.d[i] != PU_LBRC() || f.src.tnl.d[i] == 1 || i >= p.stop { return false }
    let end = p.mate.d[i - p.base]
    if !has_text(f, end) || !has_text(f, i) { return false }
    if (p.mode & 2) == 0 { return true }
    let k = f.src.tk.d[end + 1]
    return f.src.tnl.d[end + 1] == 0 && (k == PU_EQ() || k == PU_LBRC() || k == PU_LAND() || k == PU_OR())
}

// Box { w, h: 0, .. } as Box(w: w, h: 0, ..)
fn foreign_pattern_parts(mut f: Front, mut p: Parser, at: int, path: int) -> int {
    let open = p.pos
    let end = p_mate(p)
    let base = p.fo.ed.n
    let from = p.work.n
    mut rest = 0
    ed_open(f, p, open, "(")
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        let start = p_at(f, p)
        if p.k == PU_DOT2() { rest = 1 ; p_next(f, p) } else {
            let changes = p.k == KW_MUT()
            if changes { p_next(f, p) }
            let name = p_val(f, p)
            let next = p_peek(f, p, 1)
            if p_is_word(p.k) && next != PU_COLON() && name != FW_REF() {
                p_next(f, p)
                ed(p, start, start, "")
                ed_name(f, p, name)
                ed_put(p, ": ")
                let b = node3(f.ast, P_BIND(), start, p_to(f, p), name, 0, b2i(changes))
                p_push(p, node3(f.ast, N_ARG(), start, p_to(f, p), b, name, 0))
            } else {
                mut id = 0
                if p_is_word(p.k) && next == PU_COLON() { id = name ; p_next(f, p) ; p_next(f, p) }
                let x = p_pattern_any(f, p)
                p_push(p, node3(f.ast, N_ARG(), start, p_to(f, p), x, id, 0))
            }
        }
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    foreign_shut_list(f, p, end)
    foreign_tell(f, p, base, 1508, f.src.ts.d[open], f.src.te.d[open], "the parts of a structure stand in parentheses: `Box(w: w, h: h) => …`")
    return node3(f.ast, P_CTOR(), at, p_to(f, p), path, p_list(f, p, from), rest)
}

// case P => and P -> in the arms of a match
fn foreign_case(mut f: Front, mut p: Parser) {
    if !p_word(f, p, FW_CASE()) { return }
    let next = p_peek(f, p, 1)
    if next == PU_FAT() || next == PU_LPAR() || p.sta.d[next] == 0 || f.src.tnl.d[p.pos + 1] == 1 { return }
    foreign_skip(f, p, 1543, "an arm needs no `case`: `1 => …`")
}

fn foreign_arm_sign(mut f: Front, mut p: Parser) -> bool {
    if (p.k != PU_ARROW() && p.k != PU_COLON()) || p_line(f, p) || f.src.tnl.d[p.pos + 1] == 1 { return false }
    let at = p_at(f, p)
    if p.k == PU_COLON() { foreign_swap(f, p, 1543, p_to(f, p), f.src.te.d[p.pos], " =>", "`=>` stands between a pattern and what to do") } else {
        foreign_swap(f, p, 1543, at, f.src.te.d[p.pos], "=>", "`=>` stands between a pattern and what to do")
    }
    p_next(f, p)
    return true
}
