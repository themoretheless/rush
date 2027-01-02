// Expressions, patterns and types in canonical form: see format.r

// ---- parentheses ----------------------------------------------------------------------------------------
// The part of an expression that is written first
fn w_first(f: Front, n: int) -> int {
    mut x = n
    while true {
        let k = f.ast.k.d[x]
        let a = f.ast.a.d[x]
        if k == N_BIN() { x = f.ast.b.d[x] ; continue }
        if k == N_CHAIN() { x = list_at(f.ast, a, 0) ; continue }
        if a == 0 || (k == N_CALL() && f.ast.c.d[x] == 1) { return x }
        if (k >= N_FIELD() && k <= N_RANGE() && k != N_ARG()) || k == N_IS() || k == N_TRY() || k == N_ASSIGN() || k == N_DO() { x = a ; continue }
        return x
    }
    return x
}

// Did the author put this operand into parentheses?
fn w_own_parens(f: Front, n: int) -> bool {
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    if to <= at { return false }
    let q = w_blanks_back(f, at)
    if q == 0 { return false }
    if f.src.text.d[q - 1] != 40 { return false }
    return f.src.text.d[w_paren_end(f, n)] == 41
}

// (a + b) // n   may be meant as a division: the parentheses show of what. Those of a call are others: f(a + b)
fn w_before_slash(f: Front, w: Pen, n: int) -> bool {
    if w.next >= w.end || !w_own_parens(f, n) { return false }
    let open = w_blanks_back(f, f.ast.at.d[n]) - 1
    if open > 0 {
        let c = f.src.text.d[open - 1]
        if byte_is_letter(c) || byte_is_digit(c) || c == 41 || c == 93 || c == 62 || c == 63 { return false }
    }
    let q = w_paren_end(f, n) + 1
    return p_only_blanks(f, q, w.next) && f.src.text.d[w.next + 1] == 47
}

// need: how tight the expression has to hold together. 0 it stands alone, 1 to 11 it is an operand of an operator of this level,
// 13 a sign stands in front of it, 20 a dot or bracket follows it directly
fn w_needs(f: Front, w: Pen, n: int, k: int, need: int) -> bool {
    if w.head > 0 {
        // a brace would open the body
        if k == N_BLOCK() || k == N_MAP() || k == N_SCOPE() || k == N_ATTEMPT() || k == N_REGION() { return true }
        if w.head == 1 && (k == N_IF() || k == N_MATCH() || k == N_LOOP() || k == N_CONST_IF()) { return true }
    }
    if need == 0 { return k == N_BIN() && w_before_slash(f, w, n) }
    mut level = w.lev.d[k]
    if k == N_BIN() { level = w.lop.d[f.ast.a.d[n]] }
    if level == 0 {
        if need > 12 || w.free == 0 { return true }
        return (w_is_if(f, n) || k == N_MATCH()) && w_own_parens(f, n)
    }
    if level < need { return true }
    if k == N_INST() { return need < 20 }
    if need == 20 { return false }
    if k == N_RANGE() { if f.ast.b.d[n] == 0 && w.free == 0 { return true } }
    if k == N_BIN() || k == N_CHAIN() || k == N_IS() || k == N_RANGE() { return w_own_parens(f, n) }
    return false
}

fn w_expr(f: Front, mut w: Pen, n: int, need: int) {
    if w.over == 1 { return }
    let k = f.ast.k.d[n]
    if k == N_NAME() {
        let id = f.ast.a.d[n]
        // spawn in front of a value is not a name
        if id != NM_SPAWN() || need == 0 || need == 20 {
            if w.next < f.ast.at.d[n] { w_inline(f, w, f.ast.at.d[n]) }
            w_name(f, w, id)
            return
        }
        w_paren(f, w, n, k)
        return
    }
    if w_needs(f, w, n, k, need) { w_paren(f, w, n, k) ; return }
    if w.flat == 0 && k > N_UNIT() { if w_try(f, w, n, k) { return } }
    w_kind(f, w, n, k)
}

fn w_paren(f: Front, mut w: Pen, n: int, k: int) {
    let head = w.head
    let free = w.free
    w.head = 0
    w.free = 1
    w_c(w, 40)
    if w.flat == 1 { w_kind(f, w, n, k) } else {
        w.rest += 1
        if !w_try(f, w, n, k) { w_kind(f, w, n, k) }
        w.rest -= 1
    }
    if w.next < w.end { w_inline_shut(f, w, w_paren_end(f, n)) }
    w_c(w, 41)
    w.head = head
    w.free = free
}

// Where the parentheses around a node end in the source; the end of the node when it has none
fn w_paren_end(f: Front, n: int) -> int {
    let to = f.ast.to.d[n]
    mut q = to
    mut i = first_comment(f, to)
    while true {
        if i < f.src.cs.n { if f.src.cs.d[i] == q { q = f.src.ce.d[i] ; i += 1 ; continue } }
        let c = f.src.text.d[q]
        if c == 41 { return q }
        if c != 32 && c != 10 && c != 13 && c != 9 { return to }
        q += 1
    }
    return to
}

// An expression that has to begin on this line: return x, spawn x, a..x. With a comment in front of it that ends the line it gets parentheses
fn w_here(f: Front, mut w: Pen, n: int, need: int) {
    let at = f.ast.at.d[n]
    mut i = w.com
    while w.next < at && f.src.cs.d[i] < at {
        if f.src.text.d[f.src.cs.d[i]] == 35 || f.src.text.d[f.src.cs.d[i] + 1] == 47 { w_paren(f, w, n, f.ast.k.d[n]) ; return }
        i += 1
    }
    w_expr(f, w, n, need)
}

// ---- values ------------------------------------------------------------------------------------------------
fn w_value(f: Front, mut w: Pen, n: int, k: int) {
    let a = f.ast.a.d[n]
    let b = f.ast.b.d[n]
    if k <= N_UNIT() || (k == N_NAME()) { w_leaf(f, w, n, k) ; return }
    if (k >= N_FIELD() && k <= N_INDEX() && k != N_ARG()) || k == N_TRY() {
        if k == N_FIELD() && a == 0 { w_dot_name(f, w, n) } else { w_postfix(f, w, n) }
        return
    }
    if k == N_BIN() || k == N_CHAIN() { w_operators(f, w, n, k) ; return }
    if k == N_BLOCK() { w_block(f, w, n) ; return }
    if k == N_IF() || k == N_CONST_IF() { w_if(f, w, n) ; return }
    if k == N_MATCH() { w_match(f, w, n) ; return }
    if k == N_CLOSURE() { w_closure(f, w, n) ; return }
    if k == N_FSTR() { w_ftext(f, w, n) ; return }
    if k == N_ARRAY() { w_list(f, w, a, 91, f.ast.to.d[n] - 1, w_all_short(f, a)) ; return }
    if k == N_TUPLE() { w_list(f, w, a, 40, f.ast.to.d[n] - 1, 0) ; return }
    if k == N_MAP() { w_map(f, w, n) ; return }
    if k == N_PAIR() { w_pair(f, w, a, b, f.ast.c.d[n]) ; return }
    if k == N_UN() {
        w_op(w, a)
        // - -x are two signs, -- would be one
        if a == OP_NEG() && f.ast.k.d[b] == N_UN() { if f.ast.a.d[b] == OP_NEG() { w_paren(f, w, b, N_UN()) ; return } }
        // a sign with a blank behind it would continue the line above: a comment there moves into parentheses
        if w.next < f.ast.at.d[b] { w_paren(f, w, b, f.ast.k.d[b]) ; return }
        w_expr(f, w, b, 13)
        return
    }
    if k == N_RANGE() { w_range(f, w, n) ; return }
    if k == N_FROMEND() { w_c(w, 94) ; w_expr(f, w, a, 5) ; return }
    if k == N_IS() {
        let free = w.free
        w.free = 0
        w_expr(f, w, a, 4)
        w.free = free
        w_s(w, " is ")
        w_pattern(f, w, b, 1)
        return
    }
    if k == N_MUT() { w_s(w, "mut ") ; w_expr(f, w, a, 13) ; return }
    if k == N_LETCOND() {
        w_s(w, "let ")
        w_pattern(f, w, a, 1)
        w_s(w, " = ")
        w_expr(f, w, b, 3)
        return
    }
    w_words(f, w, n, k)
}

// {"a": 1}: on lines of its own when the author began a line behind the brace
fn w_map(f: Front, mut w: Pen, n: int) {
    let list = f.ast.a.d[n]
    let at = f.ast.at.d[n]
    if has_row_end(f, at, f.ast.at.d[list_at(f.ast, list, 0)]) {
        if w.flat == 1 { w.over = 1 ; return }
        let head = w.head
        let free = w.free
        w.head = 0
        w.free = 1
        w_items_rows(f, w, list, 123, f.ast.to.d[n] - 1, 0)
        w.head = head
        w.free = free
        return
    }
    w_list(f, w, list, 123, f.ast.to.d[n] - 1, 0)
}

fn w_pair(f: Front, mut w: Pen, key: int, v: int, inner: int) {
    let free = w.free
    w.free = 0
    if inner == 1 { w_paren(f, w, key, N_NAME()) } else { w_expr(f, w, key, 1) }
    w.free = free
    w_c(w, 58)
    w_behind(f, w, v)
}

// Values that begin with a word of their own
fn w_words(f: Front, mut w: Pen, n: int, k: int) {
    let a = f.ast.a.d[n]
    let b = f.ast.b.d[n]
    let c = f.ast.c.d[n]
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    if k == N_REPEAT() {
        w_c(w, 91)
        w_inner(f, w, a, 1)
        w_s(w, "; ")
        w_inner(f, w, b, 1)
        w_inline_shut(f, w, to - 1)
        w_c(w, 93)
        return
    }
    if k == N_LOOP() { w_label(f, w, b) ; w_s(w, "loop") ; w_loop_body(f, w, a, b) ; return }
    if k == N_SPAWN() {
        w_s(w, "spawn ")
        let first = w_first(f, a)
        if f.ast.a.d[first] == 0 && (f.ast.k.d[first] == N_FIELD() || f.ast.k.d[first] == N_RANGE()) { w_paren(f, w, a, f.ast.k.d[a]) } else { w_here(f, w, a, 0) }
        return
    }
    if k == N_SCOPE() {
        w_s(w, "scope")
        if b != 0 { w_args(f, w, b, f.ast.at.d[a] - 1) }
        w_c(w, 32)
        w_block(f, w, a)
        return
    }
    if k == N_ATTEMPT() { w_s(w, "attempt ") ; w_block(f, w, a) ; return }
    if k == N_REGION() { w_s(w, "region ") ; w_block(f, w, a) ; return }
    if k == N_HOLE() { w_c(w, 63) ; if a != 0 { w_name(f, w, a) } ; return }
    if k == N_OLD() { w_s(w, "old(") ; w_inner(f, w, a, 1) ; w_inline_shut(f, w, to - 1) ; w_c(w, 41) ; return }
    if k == N_QUANT() { w_quant(f, w, n) ; return }
    if k == N_REDUCE() {
        w_name(f, w, a)
        w_indices(f, w, b)
        w_c(w, 40)
        w_inner(f, w, c, 1)
        w_inline_shut(f, w, to - 1)
        w_c(w, 41)
        return
    }
    // something that could not be read
    w.bad = 1
    w_src(f, w, at, to)
}

// An expression inside of brackets
fn w_inner(f: Front, mut w: Pen, x: int, rest: int) {
    let head = w.head
    let free = w.free
    w.head = 0
    w.free = 1
    w.rest += rest
    w_expr(f, w, x, 0)
    w.rest -= rest
    w.head = head
    w.free = free
}

// .circle
fn w_dot_name(f: Front, mut w: Pen, n: int) {
    w_c(w, 46)
    w_name(f, w, f.ast.b.d[n])
}

fn w_range(f: Front, mut w: Pen, n: int) {
    let a = f.ast.a.d[n]
    let b = f.ast.b.d[n]
    let free = w.free
    if a != 0 {
        w.free = 0
        let from = w.o.n
        w_expr(f, w, a, 5)
        w.free = free
        // (x?)..y: ?. would reach into a value
        if w_last(w) == 63 {
            w_c(w, 41)
            put(w.o, 0)
            mut i = w.o.n - 1
            while i > from { w.o.d[i] = w.o.d[i - 1] ; i -= 1 }
            w.o.d[from] = 40
            w.col += 1
        }
    }
    w_s(w, "..")
    if f.ast.c.d[n] == 1 { w_c(w, 61) }
    if b == 0 { return }
    // 0..(.end): three dots in a row are something else
    let first = w_first(f, b)
    if f.ast.k.d[first] == N_FIELD() && f.ast.a.d[first] == 0 { w_paren(f, w, b, f.ast.k.d[b]) } else { w_here(f, w, b, 5) }
}

// forall i in 0..n, j in 0..i: P. Several names are nested nodes at the same place
fn w_quant(f: Front, mut w: Pen, n: int) {
    let kind = f.ast.a.d[n]
    let free = w.free
    if kind == 1 { w_s(w, "exists ") } else { w_s(w, "forall ") }
    mut x = n
    mut going = true
    w.free = 0
    while going && w.over == 0 {
        let c = f.ast.c.d[x]
        w_name(f, w, f.ast.b.d[x])
        if f.ast.k.d[c] >= Y_NAME() && f.ast.k.d[c] <= Y_ANY() { w_s(w, ": ") ; w_type(f, w, c, 0) } else { w_s(w, " in ") ; w_expr(f, w, c, 4) }
        let d = f.ast.d.d[x]
        going = f.ast.k.d[d] == N_QUANT() && f.ast.at.d[d] == f.ast.at.d[x] && f.ast.a.d[d] == kind
        if going { w_s(w, ", ") ; x = d }
    }
    w.free = free
    w_s(w, ": ")
    w_expr(f, w, f.ast.d.d[x], 0)
}

// ---- operators ------------------------------------------------------------------------------------------------
// a + b - c: operators of one level. When the line is too long && and || have an operand on each line, others as many as fit.
// The operator stands at the end of a line, since a line that begins with - * & is a new statement
fn w_operators(f: Front, mut w: Pen, n: int, k: int) {
    let from = w.row.n
    let free = w.free
    let rest = w.rest
    let level = w_operands(f, w, n, k)
    mut need = level
    if level == 3 { need = 4 }
    // the first operand is the last one in the row
    mut i = w.row.n - 1
    let first = i
    let ind = w.ind
    w.ind = w_deeper(w)
    w.free = 0
    w.rest = 3
    while i >= from && w.over == 0 {
        let x = w.row.d[i]
        if i == from { w.free = free ; w.rest = rest }
        if i == first { w_expr(f, w, x, need) } else { w_operand(f, w, x, need, level) }
        if i > from { w_c(w, 32) ; w_op(w, w.row.d[i - 1]) }
        need = level + 1
        i -= 2
    }
    w.ind = ind
    w.free = free
    w.rest = rest
    w.row.n = from
}

// Operands and operators of one level onto w.row, from the last to the first; returns the level
fn w_operands(f: Front, mut w: Pen, n: int, k: int) -> int {
    if k == N_CHAIN() {
        let list = f.ast.a.d[n]
        mut j = list_len(f.ast, list)
        while j > 0 { j -= 1 ; ints_push(w.row, list_at(f.ast, list, j)) }
        return 3
    }
    let level = w.lop.d[f.ast.a.d[n]]
    mut x = n
    mut going = true
    while going {
        ints_push(w.row, f.ast.c.d[x])
        ints_push(w.row, f.ast.a.d[x])
        x = f.ast.b.d[x]
        going = false
        if f.ast.k.d[x] == N_BIN() && level != 3 { if w.lop.d[f.ast.a.d[x]] == level { going = !w_own_parens(f, x) } }
    }
    ints_push(w.row, x)
    return level
}

// What stands behind an operator: on the same line where it fits
fn w_operand(f: Front, mut w: Pen, x: int, need: int, level: int) {
    if w.flat == 1 { w_c(w, 32) ; w_expr(f, w, x, need) ; return }
    if level > 2 && w.next >= f.ast.at.d[x] {
        w_begin(w)
        w_c(w, 32)
        w_expr(f, w, x, need)
        if w_done(w) { return }
    }
    w_go_on(f, w, f.ast.at.d[x])
    w_expr(f, w, x, need)
}

// ---- parts behind a value: x.f(a)?[i].g ------------------------------------------------------------------------
fn w_links(f: Front, x: int, k: int) -> bool {
    if k == N_FIELD() { return f.ast.a.d[x] != 0 }
    return k == N_TUPAT() || k == N_CALL() || k == N_INDEX() || k == N_TRY() || k == N_INST()
}

// A call of a method: x.f(…), x.f<int>(…)
fn w_method(f: Front, x: int) -> bool {
    if f.ast.k.d[x] != N_CALL() || f.ast.c.d[x] == 1 { return false }
    mut y = f.ast.a.d[x]
    if f.ast.k.d[y] == N_INST() { y = f.ast.a.d[y] }
    if f.ast.k.d[y] != N_FIELD() { return false }
    return f.ast.a.d[y] != 0
}

// The parts are collected from the outside to the inside and written from the inside to the outside
fn w_postfix(f: Front, mut w: Pen, n: int) {
    let from = w.row.n
    mut x = n
    mut calls = 0
    mut going = true
    while going {
        ints_push(w.row, x)
        let k = f.ast.k.d[x]
        if w_method(f, x) { calls += 1 }
        let callee = k == N_CALL() && f.ast.c.d[x] == 1
        x = f.ast.a.d[x]
        let inner = f.ast.k.d[x]
        // (x.f)(a) and (x?)? need their parentheses
        going = w_links(f, x, inner) && !callee && !(k == N_TRY() && inner == N_TRY())
    }
    let top = w.row.n
    if w.flat == 1 {
        w_root(f, w, x, from)
        w_links_from(f, w, top, from)
    } else {
        if calls < 2 { w_broken_links(f, w, x, from) } else { if !w_last_call(f, w, x, from) { w_chain(f, w, x, from) } }
    }
    w.row.n = from
}

// The value in front of the parts that lie in w.row from `from` on
fn w_root(f: Front, mut w: Pen, x: int, from: int) {
    let k = f.ast.k.d[x]
    let link = w.row.d[w.row.n - 1]
    let then = f.ast.k.d[link]
    mut paren = (then == N_CALL() && f.ast.c.d[link] == 1) || (then == N_TRY() && k == N_TRY())
    // 1.0 is a number, (1).0 a part of one
    if then == N_TUPAT() && (k == N_INT() || k == N_FLOAT()) { paren = true }
    if k == N_NAME() && then != N_FIELD() {
        // sum[k](x) is a reduction, (sum)[k](x) a call of an element; spawn (x) and old(x) are no calls of functions
        let id = f.ast.a.d[x]
        if id == NM_SPAWN() || (id == NM_OLD() && then == N_CALL()) { paren = true }
        if then == N_INDEX() && w.row.n - from > 1 {
            if f.ast.k.d[w.row.d[w.row.n - 2]] == N_CALL() && ((id >= NM_SUM() && id <= NM_ALL()) || (id >= NM_ARGMIN() && id <= NM_SOFTMAX())) { paren = true }
        }
    }
    if paren { w_paren(f, w, x, k) } else { w_expr(f, w, x, 20) }
}

fn w_links_from(f: Front, mut w: Pen, top: int, from: int) {
    mut i = top
    while i > from && w.over == 0 {
        i -= 1
        w_link(f, w, w.row.d[i])
    }
}

fn w_link(f: Front, mut w: Pen, x: int) {
    let k = f.ast.k.d[x]
    let b = f.ast.b.d[x]
    if k == N_FIELD() {
        let at = f.ast.to.d[x] - f.nm.size.d[b]
        if w.next < at { w_inline(f, w, at) }
        w_c(w, 46)
        w_name(f, w, b)
        return
    }
    if k == N_CALL() { w_args(f, w, b, f.ast.to.d[x] - 1) ; return }
    if k == N_INDEX() { w_list(f, w, b, 91, f.ast.to.d[x] - 1, 0) ; return }
    if k == N_TRY() { w_c(w, 63) ; return }
    if k == N_TUPAT() { w_c(w, 46) ; w_int(w, b) ; return }
    w_type_args(f, w, b, f.ast.to.d[x] - 1)
}

// Columns that the parts below w.row[i] need up to the next place where the line can end. chain = 1: the dot of a method is one
fn w_tail(f: Front, w: Pen, i: int, from: int, chain: int) -> int {
    mut n = 0
    mut j = i
    while j > from {
        j -= 1
        let x = w.row.d[j]
        let k = f.ast.k.d[x]
        if chain == 1 && w_is_dot(f, w, j, from) { return n }
        if k == N_FIELD() { n += 1 + f.nm.size.d[f.ast.b.d[x]] ; continue }
        if k == N_CALL() || k == N_INDEX() {
            if f.ast.b.d[x] != 0 { return n + 1 }
            n += 2
            continue
        }
        if k == N_INST() { n += 8 } else { n += 2 }
    }
    return n + w.rest
}

// Is w.row[i] the name of a method that is called?
fn w_is_dot(f: Front, w: Pen, i: int, from: int) -> bool {
    if f.ast.k.d[w.row.d[i]] != N_FIELD() || i == from { return false }
    let then = f.ast.k.d[w.row.d[i - 1]]
    if then == N_CALL() { return true }
    if then != N_INST() || i - 1 == from { return false }
    return f.ast.k.d[w.row.d[i - 2]] == N_CALL()
}

// Too long for one line, less than two methods: the lists in brackets are broken
fn w_broken_links(f: Front, mut w: Pen, root: int, from: int) {
    let rest = w.rest
    let top = w.row.n
    w.rest = w_tail(f, w, top, from, 0) + b2i(top == from) * rest
    w_root(f, w, root, from)
    mut i = top
    while i > from {
        i -= 1
        w.rest = rest
        w.rest = w_tail(f, w, i, from, 0)
        w_link(f, w, w.row.d[i])
    }
    w.rest = rest
}

// xs.iter().map(|x| { … }): everything up to the block of the last call fits into the line. false: nothing has been written
fn w_last_call(f: Front, mut w: Pen, root: int, from: int) -> bool {
    let top = w.row.n
    mut last = from
    while last < top && f.ast.k.d[w.row.d[last]] != N_CALL() { last += 1 }
    if last == top { return false }
    let x = w.row.d[last]
    if !w_hugs(f, f.ast.b.d[x]) { return false }
    w_begin(w)
    w_root(f, w, root, from)
    w_links_from(f, w, top, last + 1)
    if !w_done(w) { return false }
    w_link(f, w, x)
    w_links_from(f, w, last, from)
    return true
}

// Every method on a line of its own. The first one stays behind a short name or the name of a type
fn w_chain(f: Front, mut w: Pen, root: int, from: int) {
    let rest = w.rest
    let k = f.ast.k.d[root]
    mut stay = false
    if k == N_NAME() { stay = f.nm.size.d[f.ast.a.d[root]] <= 8 || name_is_upper(f, f.ast.a.d[root]) }
    w.rest = w_tail(f, w, w.row.n, from, 1)
    let ind = w.ind
    w.ind = w_deeper(w)
    w_root(f, w, root, from)
    mut i = w.row.n
    while i > from {
        i -= 1
        let x = w.row.d[i]
        w.rest = rest
        w.rest = w_tail(f, w, i, from, 1)
        if w_is_dot(f, w, i, from) {
            if !stay { w_go_on(f, w, f.ast.to.d[x] - f.nm.size.d[f.ast.b.d[x]]) }
            stay = false
        }
        w_link(f, w, x)
    }
    w.ind = ind
    w.rest = rest
}

// ---- lists -------------------------------------------------------------------------------------------------------
fn w_closer(open: int) -> int { if open == 40 { return 41 } ; return open + 2 }

fn w_item(f: Front, mut w: Pen, x: int) {
    let k = f.ast.k.d[x]
    if k == N_ARG() { w_arg(f, w, x) ; return }
    if k < P_WILD() { w_expr(f, w, x, 0) ; return }
    if k < Y_NAME() { w_pattern(f, w, x, 1) ; return }
    if k < D_FN() { w_type(f, w, x, 0) ; return }
    w_decl(f, w, x)
}

// Where an item begins, with its documentation
fn w_item_at(f: Front, x: int) -> int {
    if f.ast.k.d[x] >= D_FN() { return w_start(f, x) }
    return f.ast.at.d[x]
}

// a, name: a, ..old
fn w_arg(f: Front, mut w: Pen, a: int) {
    let x = f.ast.a.d[a]
    if w.next < f.ast.at.d[a] { w_inline(f, w, f.ast.at.d[a]) }
    if f.ast.c.d[a] == 1 { w_s(w, "..") ; w_expr(f, w, x, 0) ; return }
    if f.ast.d.d[a] == 1 { w_name(f, w, f.ast.b.d[a]) ; w_c(w, 58) ; return }
    if f.ast.b.d[a] != 0 { w_name(f, w, f.ast.b.d[a]) ; w_s(w, ": ") }
    let first = w_first(f, x)
    if f.ast.k.d[first] == N_RANGE() && f.ast.a.d[first] == 0 && f.ast.b.d[a] == 0 && f.ast.c.d[first] == 0 { w_paren(f, w, x, f.ast.k.d[x]) ; return }
    if f.ast.k.d[x] >= P_WILD() { w_pattern(f, w, x, 1) ; return }
    w_expr(f, w, x, 0)
}

// The items of a list in brackets. shut: position of the closing one. fill = 1: short items, many on a line
fn w_list(f: Front, mut w: Pen, list: int, open: int, shut: int, fill: int) {
    let head = w.head
    let free = w.free
    w.head = 0
    w.free = 1
    if w.flat == 1 { w_items_flat(f, w, list, open, shut) } else {
        w_begin(w)
        w_items_flat(f, w, list, open, shut)
        if !w_done(w) { w_items_rows(f, w, list, open, shut, fill) }
    }
    w.head = head
    w.free = free
}

fn w_items_flat(f: Front, mut w: Pen, list: int, open: int, shut: int) {
    w_c(w, open)
    mut i = 0
    while i < list_len(f.ast, list) {
        if w.over == 1 { return }
        let x = list_at(f.ast, list, i)
        if i > 0 { w_comma(f, w, w_item_at(f, x)) ; w_c(w, 32) }
        w_item(f, w, x)
        i += if f.ast.k.d[x] == D_PARAM() { max2(1, list_len(f.ast, w_group(f, x))) } else { 1 }
    }
    w_inline_shut(f, w, shut)
    w_c(w, w_closer(open))
}

fn w_items_rows(f: Front, mut w: Pen, list: int, open: int, shut: int, fill: int) {
    let n = list_len(f.ast, list)
    let rest = w.rest
    let ind = w.ind
    let base = w.base
    w_c(w, open)
    w.ind = base + 4
    w.rest = 1
    mut i = 0
    while i < n {
        let x = list_at(f.ast, list, i)
        mut done = false
        if fill == 1 && i > 0 && w.next >= f.ast.at.d[x] {
            w_begin(w)
            w_c(w, 32)
            w_item(f, w, x)
            done = w_done(w)
        }
        if !done {
            w_next(f, w, w_item_at(f, x), b2i(i == 0))
            w_item(f, w, x)
        }
        i += if f.ast.k.d[x] == D_PARAM() { max2(1, list_len(f.ast, w_group(f, x))) } else { 1 }
        if i < n { w_comma(f, w, w_item_at(f, list_at(f.ast, list, i))) } else { w_comma(f, w, shut) }
    }
    w.rest = rest
    w_shut(f, w, shut, base)
    w.ind = ind
    w_c(w, w_closer(open))
}

// Numbers, names and words: they stand side by side in a long list
fn w_all_short(f: Front, list: int) -> int {
    let n = list_len(f.ast, list)
    if n < 4 { return 0 }
    for i in irange(0, n) {
        mut x = list_at(f.ast, list, i)
        if f.ast.k.d[x] == N_UN() { x = f.ast.b.d[x] }
        let k = f.ast.k.d[x]
        if k == N_STR() { if f.ast.b.d[x] > 14 { return 0 } } else {
            if k == N_NAME() { if f.nm.size.d[f.ast.a.d[x]] > 14 { return 0 } } else { if k > N_NONE() { return 0 } }
        }
    }
    return 1
}

// ---- arguments ---------------------------------------------------------------------------------------------------
fn w_args(f: Front, mut w: Pen, list: int, shut: int) {
    let head = w.head
    let free = w.free
    w.head = 0
    w.free = 1
    if w.flat == 1 { w_items_flat(f, w, list, 40, shut) } else {
        w_begin(w)
        w_items_flat(f, w, list, 40, shut)
        if !w_done(w) {
            mut done = false
            if w_hugs(f, list) { done = w_hug(f, w, list, shut) }
            if !done { w_items_rows(f, w, list, 40, shut, 0) }
        }
    }
    w.head = head
    w.free = free
}

// Can the last argument begin on the line of the call and go on below it?
fn w_hugs(f: Front, list: int) -> bool {
    let n = list_len(f.ast, list)
    if n == 0 { return false }
    let a = list_at(f.ast, list, n - 1)
    let x = f.ast.a.d[a]
    let k = f.ast.k.d[x]
    if f.ast.c.d[a] == 1 { return false }
    if k == N_CLOSURE() {
        let b = f.ast.c.d[x]
        if f.ast.k.d[b] == N_BLOCK() { return w_bare(f, b) == 0 }
        return w_hugs_kind(f, b)
    }
    if k == N_BLOCK() { return true }
    if k == N_STR() || k == N_FSTR() || k == N_BYTES() { return has_row_end(f, f.ast.at.d[x], f.ast.to.d[x]) }
    if n > 1 { return false }
    return w_hugs_kind(f, x)
}

// Kinds that end with a bracket
fn w_hugs_kind(f: Front, x: int) -> bool {
    let k = f.ast.k.d[x]
    if k == N_CALL() { return f.ast.b.d[x] != 0 }
    return k == N_ARRAY() || k == N_MAP() || k == N_REPEAT() || k == N_TUPLE() || k == N_MATCH() || k == N_IF()
}

// f(a, |x| {   : false when this does not fit into the line, then nothing has been written
fn w_hug(f: Front, mut w: Pen, list: int, shut: int) -> bool {
    let n = list_len(f.ast, list)
    let a = list_at(f.ast, list, n - 1)
    let x = f.ast.a.d[a]
    w_begin(w)
    w_c(w, 40)
    for i in irange(0, n - 1) {
        w_item(f, w, list_at(f.ast, list, i))
        w_comma(f, w, f.ast.at.d[list_at(f.ast, list, i + 1)])
        w_c(w, 32)
    }
    if f.ast.b.d[a] != 0 { w_name(f, w, f.ast.b.d[a]) ; w_s(w, ": ") }
    if !w_done(w) { return false }
    w.rest += 1
    w_kind(f, w, x, f.ast.k.d[x])
    w.rest -= 1
    w_inline_shut(f, w, shut)
    w_c(w, 41)
    return true
}

// ---- if, match, closures -------------------------------------------------------------------------------------------
// The word if and the condition
fn w_if_head(f: Front, mut w: Pen, x: int) {
    if w.next < f.ast.at.d[x] { w_inline(f, w, f.ast.at.d[x]) }
    if f.ast.k.d[x] == N_CONST_IF() { w_s(w, "if const ") } else { w_s(w, "if ") }
    w_head(f, w, f.ast.a.d[x])
    w_c(w, 32)
}

fn w_is_if(f: Front, x: int) -> bool { return f.ast.k.d[x] == N_IF() || f.ast.k.d[x] == N_CONST_IF() }

fn w_if(f: Front, mut w: Pen, n: int) {
    if w.flat == 1 {
        mut x = n
        while w.over == 0 {
            w_if_head(f, w, x)
            w_block(f, w, f.ast.b.d[x])
            let other = f.ast.c.d[x]
            if other == 0 { return }
            // else on a line of its own stays there
            if has_row_end(f, f.ast.to.d[f.ast.b.d[x]], f.ast.at.d[other]) { w.over = 1 ; return }
            w_s(w, " else ")
            if !w_is_if(f, other) { w_block(f, w, other) ; return }
            x = other
        }
        return
    }
    if f.ast.c.d[n] != 0 { if w_if_lines(f, w, n) { return } }
    mut y = n
    while true {
        w_if_head(f, w, y)
        w_block(f, w, f.ast.b.d[y])
        let then = f.ast.c.d[y]
        if then == 0 { return }
        if w.next < f.ast.at.d[then] { w_go_on(f, w, f.ast.at.d[then]) ; w_s(w, "else ") } else { w_s(w, " else ") }
        if !w_is_if(f, then) { w_block(f, w, then) ; return }
        y = then
    }
}

// Every branch on one line, as the author wrote it:   if a { x }   and below it   else { y }.  false: it cannot be written like this
fn w_if_lines(f: Front, mut w: Pen, n: int) -> bool {
    mut x = n
    w_keep(w)
    let ind = w.ind
    w.ind = w.base + 4 * b2i(w.col > w.base)
    mut ok = true
    mut going = true
    while going {
        let b = f.ast.b.d[x]
        let other = f.ast.c.d[x]
        w_begin(w)
        w_if_head(f, w, x)
        w_block(f, w, b)
        ok = w_done(w)
        if !ok || other == 0 { break }
        if !has_row_end(f, f.ast.to.d[b], f.ast.at.d[other]) { ok = false ; break }
        w_go_on(f, w, f.ast.at.d[other])
        w_s(w, "else ")
        x = other
        going = w_is_if(f, other)
        if !going {
            w_begin(w)
            w_block(f, w, other)
            ok = w_done(w)
        }
    }
    w.ind = ind
    if !ok { w_back(w) }
    w.kept.n -= 5
    return ok
}

fn w_match(f: Front, mut w: Pen, n: int) {
    let select = f.ast.k.d[n] == N_BLOCK()
    let v = if select { 0 } else { f.ast.a.d[n] }
    let list = if select { f.ast.c.d[n] } else { f.ast.b.d[n] }
    let to = f.ast.to.d[n]
    if select { w_s(w, "select") } else { w_s(w, "match ") ; w_head(f, w, v) }
    w_s(w, " {")
    let head = w.head
    let free = w.free
    let rest = w.rest
    w.head = 0
    w.free = 1
    w.rest = 0
    if w.flat == 1 {
        if !w_one_line(f, if select { f.ast.at.d[n] } else { f.ast.to.d[v] }, to) { w.over = 1 }
        for i in irange(0, list_len(f.ast, list)) {
            if w.over == 1 { break }
            let x = list_at(f.ast, list, i)
            if i > 0 { w_comma(f, w, f.ast.at.d[x]) }
            w_c(w, 32)
            w_arm(f, w, x)
        }
        if list != 0 { w_c(w, 32) }
    } else { w_arms(f, w, list, to - 1) }
    w_c(w, 125)
    w.head = head
    w.free = free
    w.rest = rest
}

fn w_arms(f: Front, mut w: Pen, list: int, shut: int) {
    let n = list_len(f.ast, list)
    if n == 0 && w.next >= shut { return }
    let ind = w.ind
    let base = w.base
    w.ind = base + 4
    for j in irange(0, n) {
        let x = list_at(f.ast, list, j)
        let pat = f.ast.a.d[x]
        if j > 0 && f.ast.k.d[pat] == P_RANGE() { if f.ast.a.d[pat] == 0 { w_c(w, 44) } }
        w_next(f, w, f.ast.at.d[x], b2i(j == 0))
        w_begin(w)
        w_arm(f, w, x)
        if !w_done(w) { w_arm(f, w, x) }
    }
    w_shut(f, w, shut, base)
    w.ind = ind
}

// pattern if guard => body
fn w_arm(f: Front, mut w: Pen, x: int) {
    let receive = f.ast.d.d[x]
    let guard = if receive == 0 { f.ast.b.d[x] } else { 0 }
    let body = f.ast.c.d[x]
    let base = w.base
    if f.ast.a.d[x] != 0 { w_pattern(f, w, f.ast.a.d[x], 1) }
    if receive != 0 {
        if f.ast.a.d[x] != 0 { w_s(w, " = ") }
        w_expr(f, w, receive, 1)
    }
    if guard != 0 {
        w_s(w, " if ")
        w.free = 0
        w.rest = 5
        w.head = 2
        w_expr(f, w, guard, 1)
        w.head = 0
        w.rest = 0
        w.free = 1
    }
    w.base = base
    w_s(w, " =>")
    if f.ast.k.d[body] == N_BLOCK() { if w_bare(f, body) != 0 { w_c(w, 32) ; w_small(f, w, body) ; return } }
    w_behind(f, w, body)
}

// |a, mut b: int| body
fn w_closure(f: Front, mut w: Pen, n: int) {
    let list = f.ast.a.d[n]
    let result = f.ast.b.d[n]
    let body = f.ast.c.d[n]
    w_c(w, 124)
    for i in irange(0, list_len(f.ast, list)) {
        let p = list_at(f.ast, list, i)
        if i > 0 { w_s(w, ", ") }
        if w.next < f.ast.at.d[p] { w_inline(f, w, f.ast.at.d[p]) }
        if f.ast.c.d[p] == 1 { w_s(w, "mut ") }
        w_pattern(f, w, f.ast.a.d[p], 0)
        if f.ast.b.d[p] != 0 { w_s(w, ": ") ; w_type(f, w, f.ast.b.d[p], 0) }
    }
    w_s(w, "| ")
    let free = w.free
    w.free = 1
    if result != 0 {
        w_s(w, "-> ")
        w_type(f, w, result, 0)
        w_c(w, 32)
        if f.ast.k.d[body] == N_BLOCK() { if w_bare(f, body) == 0 { w_block(f, w, body) ; w.free = free ; return } }
        w_paren(f, w, body, f.ast.k.d[body])
    } else {
        if f.ast.k.d[body] == N_BLOCK() { if w_bare(f, body) == 0 { w_block(f, w, body) ; w.free = free ; return } }
        w_small(f, w, body)
    }
    w.free = free
}
