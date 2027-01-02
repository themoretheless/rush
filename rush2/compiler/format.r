// The canonical layout: from the tree, the literals of the source and the comments beside it.
//
//   format_file(mut f, list, file, mut o) -> bool    the text of a file; list is what parse_file gave. false: the file has errors of
//                                                    syntax, o gets the source as it is
//   format_node(mut f, n, mut o) -> bool             one node as it would stand at its place; false when a part of it could not be read
//
// Every part is first written flat, on one line (w.flat = 1). As soon as it is longer than the line, or a comment or the author's
// own lines forbid it, w.over = 1: everybody returns, the text is taken back, and the part is broken at its outermost bracket,
// operator or dot; its parts are tried again. An attempt ends after 110 columns, so a line costs a bounded amount of work.
// What the author decides: whether a block, match or declaration in braces that fits into one line stays there, blank lines (at
// most one), the blanks in front of a comment behind code, and parentheses around the operands of operators.
// Comments are written when the writer reaches a position behind them: between parts that stand below each other on lines of
// their own (w_next), otherwise in front of the next word (w_inline). So none is lost.
// Files: format.r (output, comments, statements), format_expr.r (expressions), format_type.r (literals, patterns, types),
// format_item.r (declarations, files).

fn W_MOST() -> int { return 110 }
fn W_FAR() -> int { return 1099511627776 }

struct Pen {
    o: Bytes, col: int,              // text, column of the next character
    ind: int, base: int,             // indentation of the next line, and of the line in hand: what is broken stands one step to the right of it
    rest: int,                       // columns that what follows needs on the same line
    flat: int, over: int, stop: int, // attempt to write on one line; its last column
    com: int, next: int, end: int,   // next comment, its position; where the comments of others begin
    head: int,                       // 1 between if, while, for, match and their brace, 2 in a clause: a block stands in parentheses
    free: int,                       // 1 when nothing follows that an expression without an end (return, closure) could swallow
    muts: int,                       // 1 inside of `mut (a, b)`
    bad: int,                        // 1: something that could not be read
    size: Ints,                      // of utf8_at
    lev: Ints, lop: Ints,            // how tight a node, an operator holds together
    row: Ints, kept: Ints,           // lists under construction; state in front of attempts
    rows: int,                       // the first ones of w.row are the parts of the file
    hole: Ints                       // parts of the text that are written later: from, to, from, to …
}

fn writer_new() -> Pen {
    mut w = Pen { o: bytes_new(4096), col: 0, ind: 0, base: 0, rest: 0, flat: 0, over: 0, stop: W_FAR(), com: 0, next: W_FAR(), end: 0, head: 0, free: 1, muts: 0, bad: 0,
                     size: ints_new(8), lev: ints_new(128), lop: ints_new(32), row: ints_new(64), kept: ints_new(64), rows: 0, hole: ints_new(8) }
    ints_fill(w.lev, 128, 20)
    ints_fill(w.lop, 32, 20)
    // 0: has no end of its own, or ends with a brace
    w.lev.d[N_IF()] = 0 ; w.lev.d[N_MATCH()] = 0 ; w.lev.d[N_BLOCK()] = 0 ; w.lev.d[N_CLOSURE()] = 0 ; w.lev.d[N_LOOP()] = 0
    w.lev.d[N_SPAWN()] = 0 ; w.lev.d[N_SCOPE()] = 0 ; w.lev.d[N_ATTEMPT()] = 0 ; w.lev.d[N_REGION()] = 0 ; w.lev.d[N_QUANT()] = 0
    w.lev.d[N_CONST_IF()] = 0 ; w.lev.d[N_RETURN()] = 0 ; w.lev.d[N_BREAK()] = 0 ; w.lev.d[N_CONTINUE()] = 0
    w.lev.d[N_IS()] = 3 ; w.lev.d[N_CHAIN()] = 3 ; w.lev.d[N_LETCOND()] = 3
    w.lev.d[N_RANGE()] = 4
    w.lev.d[N_FROMEND()] = 5
    w.lev.d[N_UN()] = 13 ; w.lev.d[N_MUT()] = 13 ; w.lev.d[N_HOLE()] = 14
    w_levels(w)
    return w
}

// The levels of the parser: see p_operators
fn w_levels(mut w: Pen) {
    w.lop.d[OP_LOR()] = 1
    w.lop.d[OP_LAND()] = 2
    for i in irange(OP_EQ(), OP_GE() + 1) { w.lop.d[i] = 3 }
    w.lop.d[OP_ELSE()] = 5
    w.lop.d[OP_OR()] = 6
    w.lop.d[OP_XOR()] = 7
    w.lop.d[OP_AND()] = 8
    w.lop.d[OP_SHL()] = 9
    w.lop.d[OP_SHR()] = 9
    w.lop.d[OP_ADD()] = 10 ; w.lop.d[OP_SUB()] = 10 ; w.lop.d[OP_WADD()] = 10 ; w.lop.d[OP_WSUB()] = 10 ; w.lop.d[OP_SADD()] = 10 ; w.lop.d[OP_SSUB()] = 10
    w.lop.d[OP_MUL()] = 11 ; w.lop.d[OP_DIV()] = 11 ; w.lop.d[OP_REM()] = 11 ; w.lop.d[OP_WMUL()] = 11 ; w.lop.d[OP_SMUL()] = 11
}

// ---- output ----------------------------------------------------------------------------------------
fn w_c(mut w: Pen, c: int) {
    put(w.o, c)
    w.col += 1
    if w.col > w.stop { w.over = 1 }
}

fn w_s(mut w: Pen, s: str) {
    put_str(w.o, s)
    w.col += len(s)
    if w.col > w.stop { w.over = 1 }
}

fn w_name(f: Front, mut w: Pen, id: int) {
    let n = f.nm.size.d[id]
    put_slice(w.o, f.nm.text.d, f.nm.start.d[id], n)
    w.col += n
    if w.col > w.stop { w.over = 1 }
}

// A blank, unless one stands there
fn w_blank(mut w: Pen) { if w.o.n > 0 { if w.o.d[w.o.n - 1] != 32 { w_c(w, 32) } } }

fn w_int(mut w: Pen, v: int) {
    let n = w.o.n
    put_int(w.o, v)
    w.col += w.o.n - n
    if w.col > w.stop { w.over = 1 }
}

fn w_op(mut w: Pen, op: int) {
    let n = w.o.n
    put_op(w.o, op)
    w.col += w.o.n - n
    if w.col > w.stop { w.over = 1 }
}

// The source at..to as it is; there is no line end in it
fn w_src(f: Front, mut w: Pen, at: int, to: int) {
    put_slice(w.o, f.src.text.d, at, to - at)
    w.col += to - at
    for i in irange(at, to) { if f.src.text.d[i] >= 128 { if f.src.text.d[i] < 192 { w.col -= 1 } } }
    if w.col > w.stop { w.over = 1 }
}

fn w_line(mut w: Pen) {
    if w.flat == 1 { w.over = 1 ; return }
    if w.o.n > 0 { put(w.o, 10) }
    for i in irange(0, w.ind) { put(w.o, 32) }
    w.col = w.ind
    w.base = w.ind
}

// Indentation of the lines on which an expression goes on; in a head they stand deeper than the body
fn w_deeper(w: Pen) -> int { if w.head == 1 { return w.base + 8 } ; return w.base + 4 }

fn w_empty_line(mut w: Pen) { if w.o.n > 0 { put(w.o, 10) } }

fn w_last(w: Pen) -> int {
    if w.o.n == 0 { return 10 }
    return w.o.d[w.o.n - 1]
}

// ---- attempts ----------------------------------------------------------------------------------------
fn w_keep(mut w: Pen) {
    ints_push(w.kept, w.o.n)
    ints_push(w.kept, w.col)
    ints_push(w.kept, w.base)
    ints_push(w.kept, w.com)
    ints_push(w.kept, w.next)
}

// Back to the state in front of the last w_keep
fn w_back(mut w: Pen) {
    let at = w.kept.n - 5
    w.o.n = w.kept.d[at]
    w.col = w.kept.d[at + 1]
    w.base = w.kept.d[at + 2]
    w.com = w.kept.d[at + 3]
    w.next = w.kept.d[at + 4]
}

// Only outside of another attempt
fn w_begin(mut w: Pen) {
    w_keep(w)
    w.flat = 1
    w.over = 0
    w.stop = W_MOST() - w.rest
    if w.col > w.stop { w.over = 1 }
}

// The end of an attempt: false when it failed and nothing of it is left
fn w_done(mut w: Pen) -> bool {
    let ok = w.over == 0
    w.flat = 0
    w.over = 0
    w.stop = W_FAR()
    if !ok { w_back(w) }
    w.kept.n -= 5
    return ok
}

// A node of any kind on this line; false when that is not possible
fn w_try(f: Front, mut w: Pen, n: int, k: int) -> bool {
    w_begin(w)
    w_kind(f, w, n, k)
    return w_done(w)
}

// ---- comments ------------------------------------------------------------------------------------------
// The comments between from and to are to be written
fn w_comments(f: Front, mut w: Pen, from: int, to: int) {
    w.com = first_comment(f, from)
    w.end = to
    w_com_next(f, w)
}

fn w_com_next(f: Front, mut w: Pen) {
    w.next = W_FAR()
    while w.com < f.src.cs.n {
        let at = f.src.cs.d[w.com]
        if at >= w.end { return }
        w.next = at
        if w.hole.n == 0 { return }
        let i = last_below(w.hole, 0, w.hole.n, at)
        if at < w.hole.d[0] || i % 2 == 1 { return }
        // it belongs to a function that is written later
        w.next = W_FAR()
        w.com = first_comment(f, w.hole.d[i + 1])
    }
}

// Does the comment in hand reach to the end of its line?
fn w_com_line(f: Front, w: Pen) -> bool { return f.src.text.d[w.next] == 35 || f.src.text.d[w.next + 1] == 47 }

// The comments up to `at` have been written as part of the source
fn w_com_skip(f: Front, mut w: Pen, at: int) {
    while w.next < at { w.com += 1 ; w_com_next(f, w) }
}

fn has_row_end(f: Front, at: int, to: int) -> bool {
    for i in irange(at, to) { if f.src.text.d[i] == 10 { return true } }
    return false
}

// Line ends directly in front of this place: 0 when something else stands in front of it on its line, 2 when an empty line does
fn rows_above(f: Front, at: int) -> int {
    mut n = 0
    mut q = at
    while q > 0 {
        let c = f.src.text.d[q - 1]
        if c != 32 && c != 10 && c != 13 && c != 9 { return n }
        if c == 10 {
            n += 1
            if n == 2 { return 2 }
        }
        q -= 1
    }
    return 2
}

// The place behind the last thing in front of `at` that is neither blank nor comment
fn w_blanks_back(f: Front, at: int) -> int {
    mut q = at
    while q > 0 {
        let c = f.src.text.d[q - 1]
        if c == 32 || c == 10 || c == 13 || c == 9 { q -= 1 ; continue }
        // only the end of a comment looks like this
        if c == 40 || f.src.cs.n == 0 { return q }
        let i = first_comment(f, q) - 1
        if i < 0 { return q }
        if f.src.ce.d[i] != q { return q }
        q = f.src.cs.d[i]
    }
    return q
}

// The comment in hand; the next one follows
fn w_comment(f: Front, mut w: Pen) {
    let at = w.next
    let to = f.src.ce.d[w.com]
    if f.src.text.d[at] == 35 && f.src.text.d[at + 1] != 33 {
        // # of Python; #! names the program that runs the file
        w_s(w, "//")
        w_doc(f, w, at + 1, to)
    } else {
        if f.src.text.d[at + 1] == 47 { w_doc(f, w, at, to) } else {
            w_src(f, w, at, to)
            // of several lines the last one counts
            mut q = to
            while q > at && f.src.text.d[q - 1] != 10 { q -= 1 }
            if q > at { w.col = to - q ; if w.flat == 1 { w.over = 1 } }
        }
    }
    w.com += 1
    w_com_next(f, w)
}

// Comments // or documentation: every line at the present indentation, without blanks at its ends
fn w_doc(f: Front, mut w: Pen, at: int, to: int) {
    mut p = at
    while p < to {
        mut q = p
        while q < to && f.src.text.d[q] != 10 { q += 1 }
        mut e = q
        if p > at { while p < e && (f.src.text.d[p] == 32 || f.src.text.d[p] == 9) { p += 1 } }
        while e > p && (f.src.text.d[e - 1] == 32 || f.src.text.d[e - 1] == 13 || f.src.text.d[e - 1] == 9) { e -= 1 }
        if p > at { w_line(w) }
        w_src(f, w, p, e)
        p = q + 1
    }
    if w.flat == 1 { w.over = 1 }
}

// Comments in front of position `at`, in the middle of something
fn w_inline(f: Front, mut w: Pen, at: int) {
    if w.next >= at { return }
    let ind = w.ind
    // at the beginning of a line it is a line of its own, with the same indentation
    if ind <= w.base && w.col > w.base { w.ind = w_deeper(w) }
    while w.next < at && w.over == 0 {
        let row = w_com_line(f, w)
        if w.flat == 1 && row { w.over = 1 ; break }
        let c = w_last(w)
        if c != 32 && c != 40 && c != 91 && c != 10 { w_c(w, 32) }
        w_comment(f, w)
        if row { w_line(w) } else { w_c(w, 32) }
    }
    w.ind = ind
}

// The same in front of a closing bracket: no blank between them
fn w_inline_shut(f: Front, mut w: Pen, at: int) {
    if w.next >= at { return }
    w_inline(f, w, at)
    if w.over == 0 && w.o.n > 0 && w.col > w.base { if w.o.d[w.o.n - 1] == 32 { w.o.n -= 1 ; w.col -= 1 } }
}

// Indentation of the line in hand as it was written
fn w_indent(w: Pen) -> int {
    mut p = w.o.n
    while p > 0 { if w.o.d[p - 1] == 10 { break } ; p -= 1 }
    mut n = 0
    while p + n < w.o.n && w.o.d[p + n] == 32 { n += 1 }
    return n
}

// Blanks in front of a comment behind code: one or two stay as they are. With more of them the comment stands in a column that the
// author chose, and stays there as long as the code leaves room
fn w_gap(f: Front, mut w: Pen) {
    let at = w.next
    mut q = at
    while q > 0 && (f.src.text.d[q - 1] == 32 || f.src.text.d[q - 1] == 9) { q -= 1 }
    mut n = at - q
    if n > 2 {
        mut p = q
        while p > 0 && f.src.text.d[p - 1] != 10 && f.src.text.d[p - 1] != 0 { p -= 1 }
        mut old = 0
        while f.src.text.d[p + old] == 32 { old += 1 }
        mut column = at - p
        for i in irange(p, at) { if f.src.text.d[i] >= 128 { if f.src.text.d[i] < 192 { column -= 1 } } }
        n = column - old + w_indent(w) - w.col
    }
    for j in irange(0, min2(max2(n, 1), 200)) { w_c(w, 32) }
}

// All comments in front of `at`: on lines of their own, or behind the code in hand when the author put them there.
// top = 1: nothing stands above them. true when nothing but comments /* */ stands in the line
fn w_above(f: Front, mut w: Pen, at: int, top: int) -> bool {
    mut first = top
    mut inside = true
    mut alone = false
    while w.next < at && w.over == 0 {
        let rows = rows_above(f, w.next)
        // behind a comment that ends its line nothing else can stand
        if rows == 0 && w.o.n > 0 && inside { w_gap(f, w) } else {
            if rows > 1 && first == 0 { w_empty_line(w) }
            w_line(w)
            alone = true
        }
        inside = !w_com_line(f, w)
        w_comment(f, w)
        first = 0
    }
    return inside && alone
}

// A new line for the part that stands at `at` in the source, with the comments and the empty line in front of it
fn w_next(f: Front, mut w: Pen, at: int, top: int) {
    if w.flat == 1 { w.over = 1 ; return }
    mut inside = false
    mut first = top
    if w.next < at { inside = w_above(f, w, at, top) ; first = 0 }
    let rows = rows_above(f, at)
    // a comment /* … */ in front of something on its line
    if inside && rows == 0 { w_c(w, 32) ; return }
    if rows > 1 && first == 0 { w_empty_line(w) }
    w_line(w)
}

// The same for the next line of something that goes on: no empty line in front of it
fn w_go_on(f: Front, mut w: Pen, at: int) {
    if w.flat == 1 { w.over = 1 ; return }
    if w.next < at { if w_above(f, w, at, 1) { if rows_above(f, at) == 0 { w_c(w, 32) ; return } } }
    w_line(w)
}

// The last comments, then a new line for the closing bracket at `at`: in the column in which the line of the opening one begins
fn w_shut(f: Front, mut w: Pen, at: int, base: int) {
    if w.flat == 1 { w.over = 1 ; return }
    if w.next < at { w_above(f, w, at, 0) }
    w.ind = base
    w_line(w)
}

// A comma in front of what stands at `at`; comments that stood in front of the comma stay there
fn w_comma(f: Front, mut w: Pen, at: int) {
    while w.next < at && w.over == 0 {
        if w_com_line(f, w) { break }
        mut q = f.src.ce.d[w.com]
        while q < at && f.src.text.d[q] == 32 { q += 1 }
        if f.src.text.d[q] != 44 { break }
        w_c(w, 32)
        w_comment(f, w)
    }
    w_c(w, 44)
}

// ---- blocks ----------------------------------------------------------------------------------------------
// Where a statement begins, with the parentheses around it
fn w_outer(f: Front, s: int) -> int {
    let at = f.ast.at.d[s]
    if f.src.text.d[f.ast.to.d[s]] == 10 { return at }
    mut q = at
    mut r = at
    while true {
        q = w_blanks_back(f, q)
        if q == 0 { return r }
        if f.src.text.d[q - 1] != 40 { return r }
        q -= 1
        r = q
    }
    return r
}

// The statement that is a body without braces: Some(x) => n += x
fn w_bare(f: Front, n: int) -> int {
    let at = f.ast.at.d[n]
    if f.src.text.d[at] == 123 && f.ast.to.d[n] > at { return 0 }
    if list_len(f.ast, f.ast.a.d[n]) != 1 || f.ast.b.d[n] != 0 { return 0 }
    return list_at(f.ast, f.ast.a.d[n], 0)
}

// Did the author write this into one line?
fn w_one_line(f: Front, at: int, to: int) -> bool {
    if to - at > 400 { return false }
    return !has_row_end(f, at, to)
}

fn w_block(f: Front, mut w: Pen, n: int) {
    if f.ast.c.d[n] != 0 { w_match(f, w, n) ; return }
    let head = w.head
    let free = w.free
    w.head = 0
    w.free = 1
    if w.flat == 1 { w_block_flat(f, w, n) } else {
        let rest = w.rest
        w.rest = 0
        w_c(w, 123)
        w_rows_of(f, w, n)
        w_c(w, 125)
        w.rest = rest
    }
    w.head = head
    w.free = free
}

// The statements of a block, one below the other
fn w_rows_of(f: Front, mut w: Pen, n: int) {
    let list = f.ast.a.d[n]
    let last = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let shut = max2(f.ast.to.d[n] - 1, f.ast.at.d[n])
    if count == 0 && last == 0 && w.next >= shut { return }
    let ind = w.ind
    let base = w.base
    w.ind = base + 4
    for i in irange(0, count) {
        let s = list_at(f.ast, list, i)
        w_next(f, w, w_outer(f, s), b2i(i == 0))
        w_stmt(f, w, s, 1)
    }
    if last != 0 {
        w_next(f, w, w_outer(f, last), b2i(count == 0))
        w_stmt(f, w, last, 1)
    }
    w_shut(f, w, shut, base)
    w.ind = ind
}

fn w_block_flat(f: Front, mut w: Pen, n: int) {
    let last = f.ast.b.d[n]
    let list = f.ast.a.d[n]
    let count = list_len(f.ast, list) + b2i(last != 0)
    let to = f.ast.to.d[n]
    if count > 1 || !w_one_line(f, f.ast.at.d[n], to) { w.over = 1 ; return }
    if count == 0 {
        w_c(w, 123)
        if w.next < to - 1 { w_c(w, 32) ; w_inline(f, w, to - 1) }
        w_c(w, 125)
        return
    }
    w_s(w, "{ ")
    mut s = last
    if s == 0 { s = list_at(f.ast, list, 0) }
    w_inline(f, w, f.ast.at.d[s])
    w_stmt(f, w, s, 1)
    w_inline(f, w, to - 1)
    if w_last(w) != 32 { w_c(w, 32) }
    w_c(w, 125)
}

// A body: an expression, a block, or one statement
fn w_small(f: Front, mut w: Pen, n: int) {
    if f.ast.k.d[n] == N_BLOCK() {
        let s = w_bare(f, n)
        if s != 0 { w_stmt(f, w, s, 0) ; return }
    }
    w_expr(f, w, n, 0)
}

// ---- statements ----------------------------------------------------------------------------------------------
// Would a statement that begins with this expression be read in another way? `mut` begins a declaration; `||`, `..`, `.name`
// continue the line above. under = 0: the body of an arm or closure
fn w_joins(f: Front, n: int, under: int) -> bool {
    let x = w_first(f, n)
    let k = f.ast.k.d[x]
    if k == N_MUT() { return true }
    if under == 0 { return false }
    return (k == N_CLOSURE() && f.ast.a.d[x] == 0) || k == N_FROMEND() || ((k == N_RANGE() || k == N_FIELD()) && f.ast.a.d[x] == 0)
}

fn w_stmt(f: Front, mut w: Pen, s: int, under: int) {
    if w.over == 1 { return }
    let k = f.ast.k.d[s]
    if k < N_LET() || k == N_DO() {
        if w_joins(f, s, under) {
            // in parentheses it is a line of its own
            w_c(w, 40)
            w_whole(f, w, s, k)
            w_c(w, 41)
            return
        }
    }
    w_whole(f, w, s, k)
}

fn w_whole(f: Front, mut w: Pen, s: int, k: int) {
    if w.flat == 0 { if w_try(f, w, s, k) { return } }
    w_kind(f, w, s, k)
}

fn w_kind(f: Front, mut w: Pen, n: int, k: int) {
    if w.next < f.ast.at.d[n] { w_inline(f, w, f.ast.at.d[n]) }
    if k < N_LET() { w_value(f, w, n, k) ; return }
    let a = f.ast.a.d[n]
    let b = f.ast.b.d[n]
    let c = f.ast.c.d[n]
    if k == N_LET() { w_let(f, w, n) ; return }
    if k == N_DO() { w_expr(f, w, a, 0) ; return }
    if k == N_ASSIGN() {
        if w_joins(f, a, 1) { w_paren(f, w, a, f.ast.k.d[a]) } else { w_expr(f, w, a, 0) }
        w_c(w, 32)
        if b != 0 { w_op(w, b) }
        w_c(w, 61)
        w_behind(f, w, c)
        return
    }
    if k == N_FOR() { w_for(f, w, n) ; return }
    if k == N_WHILE() {
        w_label(f, w, b)
        w_s(w, "while ")
        w_head(f, w, a)
        w_loop_body(f, w, c, b)
        return
    }
    if k == N_RETURN() {
        w_s(w, "return")
        if a != 0 { w_c(w, 32) ; w_here(f, w, a, 0) }
        return
    }
    if k == N_BREAK() || k == N_CONTINUE() {
        if k == N_BREAK() { w_s(w, "break") } else { w_s(w, "continue") }
        if a != 0 { w_c(w, 32) ; w_name(f, w, a) }
        if k == N_BREAK() && b != 0 {
            w_c(w, 32)
            // break (outer): a value with the name of a loop
            if a == 0 && f.ast.k.d[w_first(f, b)] == N_NAME() && w_own_parens(f, b) { w_paren(f, w, b, f.ast.k.d[b]) } else { w_here(f, w, b, 0) }
        }
        return
    }
    if k == N_ASSERT() {
        w_s(w, "assert ")
        let first = w_first(f, a)
        if f.ast.k.d[first] == N_FIELD() && f.ast.a.d[first] == 0 { w_paren(f, w, a, f.ast.k.d[a]) } else { w_here(f, w, a, 0) }
        if c != 0 { w_s(w, " by exhaust") }
        if b != 0 { w_comma(f, w, f.ast.at.d[b]) ; w_c(w, 32) ; w_expr(f, w, b, 0) }
        return
    }
    if k == N_TLET() { w_tensor(f, w, n) ; return }
    w_other(f, w, n, k)
}

// A blank and the value behind = or =>. One that is too long and cannot be broken goes to the next line when it fits there
fn w_behind(f: Front, mut w: Pen, v: int) {
    if w.flat == 1 || w_breaks(f, v) || w.next < f.ast.to.d[v] { w_c(w, 32) ; w_expr(f, w, v, 0) ; return }
    let k = f.ast.k.d[v]
    w_begin(w)
    w_c(w, 32)
    w_expr(f, w, v, 0)
    if w_done(w) { return }
    w_keep(w)
    let ind = w.ind
    w.ind = w.base + 4
    w_line(w)
    let ok = w_try(f, w, v, k)
    w.ind = ind
    if !ok { w_back(w) }
    w.kept.n -= 5
    if !ok { w_c(w, 32) ; w_expr(f, w, v, 0) }
}

// Has this expression places where its line can be broken?
fn w_breaks(f: Front, v: int) -> bool {
    let k = f.ast.k.d[v]
    if k == N_STR() || k == N_FSTR() || k == N_BYTES() { return has_row_end(f, f.ast.at.d[v], f.ast.to.d[v]) }
    if k <= N_FIELD() || k == N_TUPAT() || k == N_INST() || k == N_HOLE() || k == N_ERROR() { return false }
    if k == N_CALL() { return f.ast.b.d[v] != 0 }
    if k == N_UN() { return w_breaks(f, f.ast.b.d[v]) }
    if k == N_TRY() || k == N_MUT() || k == N_RETURN() { return w_breaks(f, f.ast.a.d[v]) }
    return true
}

fn w_let(f: Front, mut w: Pen, n: int) {
    let pat = f.ast.a.d[n]
    let ty = f.ast.b.d[n]
    let v = f.ast.c.d[n]
    let other = f.ast.d.d[n]
    let muts = w.muts
    if w_muts(f, pat) == 2 { w_s(w, "mut ") ; w.muts = 1 } else { w_s(w, "let ") }
    w_pattern(f, w, pat, 0)
    w.muts = muts
    if ty != 0 { w_s(w, ": ") ; w_type(f, w, ty, 0) }
    if v == 0 { return }
    w_s(w, " =")
    if other == 0 { w_behind(f, w, v) ; return }
    w_c(w, 32)
    let rest = w.rest
    let free = w.free
    let base = w.base
    w.rest = 7
    w.free = 0
    w_expr(f, w, v, 1)
    w.rest = rest
    w.free = free
    w.base = base
    w_s(w, " else ")
    w_block(f, w, other)
}

// 0 a name without mut, 1 no name at all, 2 all names with mut
fn w_muts(f: Front, pat: int) -> int {
    let k = f.ast.k.d[pat]
    if k == N_ARG() { return w_muts(f, f.ast.a.d[pat]) }
    if k == P_BIND() {
        if f.ast.c.d[pat] == 0 { return 0 }
        if f.ast.b.d[pat] != 0 { if w_muts(f, f.ast.b.d[pat]) == 0 { return 0 } }
        return 2
    }
    if k == P_RUN() { if f.ast.d.d[pat] != 0 { return 0 } }
    if k != P_TUPLE() && k != P_RUN() && k != P_OR() && k != P_CTOR() { return 1 }
    mut found = 1
    for part in irange(0, 2) {
        mut list = f.ast.a.d[pat]
        if part == 1 { list = f.ast.b.d[pat] }
        if (part == 0 && k == P_CTOR()) || (part == 1 && (k == P_TUPLE() || k == P_OR())) { continue }
        for i in irange(0, list_len(f.ast, list)) {
            let r = w_muts(f, list_at(f.ast, list, i))
            if r == 0 { return 0 }
            found = max2(found, r)
        }
    }
    return found
}

// ---- loops --------------------------------------------------------------------------------------------------------
fn w_label(f: Front, mut w: Pen, rec: int) {
    let id = loop_rec(f.ast, rec, L_LABEL())
    if id != 0 { w_name(f, w, id) ; w_s(w, ": ") }
}

fn w_par(f: Front, mut w: Pen, rec: int) {
    let kind = loop_rec(f.ast, rec, L_PAR())
    if kind == 0 { return }
    if kind == L_STRICT() { w_s(w, "strict ") ; return }
    w_s(w, "par")
    let args = loop_rec(f.ast, rec, L_ARGS())
    if kind == 2 || args != 0 {
        w_c(w, 40)
        if kind == 2 { w_s(w, "gpu") ; if args != 0 { w_s(w, ", ") } }
        for i in irange(0, list_len(f.ast, args)) {
            if i > 0 { w_s(w, ", ") }
            w_arg(f, w, list_at(f.ast, args, i))
        }
        w_c(w, 41)
    }
    w_c(w, 32)
}

// The condition or sequence in the head of something. The body behind it begins as if all were one line
fn w_head(f: Front, mut w: Pen, x: int) {
    let head = w.head
    let rest = w.rest
    let base = w.base
    w.head = 1
    // a brace stands behind it
    w.rest = 2
    w_expr(f, w, x, 0)
    w.rest = rest
    w.head = head
    w.base = base
}

fn w_for(f: Front, mut w: Pen, n: int) {
    let rec = f.ast.d.d[n]
    w_label(f, w, rec)
    w_par(f, w, rec)
    w_s(w, "for ")
    w_pattern(f, w, f.ast.a.d[n], 0)
    w_s(w, " in ")
    w_head(f, w, f.ast.b.d[n])
    w_loop_body(f, w, f.ast.c.d[n], rec)
}

// Clauses stand on lines of their own, and so does the brace behind them
fn w_loop_body(f: Front, mut w: Pen, body: int, rec: int) {
    let inv = loop_rec(f.ast, rec, L_INV())
    let less = loop_rec(f.ast, rec, L_DEC())
    if inv == 0 && less == 0 { w_c(w, 32) ; w_block(f, w, body) ; return }
    if w.flat == 1 { w.over = 1 ; return }
    let ind = w.ind
    let base = w.base
    w.ind = base + 4
    for i in irange(0, list_len(f.ast, inv)) { w_clause(f, w, list_at(f.ast, inv, i)) }
    if less != 0 {
        w_next(f, w, w_word_at(f, f.ast.at.d[list_at(f.ast, less, 0)], "decreases"), 1)
        w_s(w, "decreases ")
        w_clause_items(f, w, less)
    }
    w.ind = base
    w_next(f, w, f.ast.at.d[body], 1)
    w_block(f, w, body)
    w.ind = ind
}

// The place of the word in front of `at`, whose own position is not in the tree
fn w_word_at(f: Front, at: int, word: str) -> int {
    mut q = w_blanks_back(f, at)
    while q > 0 && f.src.text.d[q - 1] == 40 { q = w_blanks_back(f, q - 1) }
    let n = len(word)
    if q < n { return at }
    for i in irange(0, n) { if f.src.text.d[q - n + i] != word[i] { return at } }
    return q - n
}

// requires name: condition, on a line of its own
fn w_clause(f: Front, mut w: Pen, c: int) {
    w_next(f, w, f.ast.at.d[c], 1)
    w_clause_here(f, w, c)
}

fn w_clause_here(f: Front, mut w: Pen, c: int) {
    let k = f.ast.a.d[c]
    let list = f.ast.c.d[c]
    if k == CL_USES() {
        if list == 0 { w_s(w, "uses none") } else { w_s(w, "uses ") ; w_clause_items(f, w, list) }
        return
    }
    if k == CL_DECREASES() { w_s(w, "decreases ") ; w_clause_items(f, w, list) ; return }
    if k == CL_REQUIRES() { w_s(w, "requires ") }
    if k == CL_ENSURES() { w_s(w, "ensures ") }
    if k == CL_INVARIANT() { w_s(w, "invariant ") }
    if f.ast.b.d[c] != 0 { w_name(f, w, f.ast.b.d[c]) ; w_s(w, ": ") }
    let head = w.head
    w.head = 2
    w_expr(f, w, list, 0)
    w.head = head
}

// fs.read("data/"), net    and   n, m
fn w_clause_items(f: Front, mut w: Pen, list: int) {
    let head = w.head
    w.head = 2
    for i in irange(0, list_len(f.ast, list)) {
        if i > 0 { w_s(w, ", ") }
        w_expr(f, w, list_at(f.ast, list, i), 0)
    }
    w.head = head
}

// let c[i, j in 0..n] = value
fn w_tensor(f: Front, mut w: Pen, n: int) {
    let rec = f.ast.d.d[n]
    w_label(f, w, rec)
    w_par(f, w, rec)
    w_s(w, "let ")
    w_name(f, w, f.ast.a.d[n])
    w_indices(f, w, f.ast.b.d[n])
    w_s(w, " =")
    w_behind(f, w, f.ast.c.d[n])
}

// [i, j in 0..n]
fn w_indices(f: Front, mut w: Pen, list: int) {
    w_c(w, 91)
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        if i > 0 { w_s(w, ", ") }
        w_inline(f, w, f.ast.at.d[a])
        w_name(f, w, f.ast.b.d[a])
        if f.ast.a.d[a] != 0 { w_s(w, " in ") ; w_expr(f, w, f.ast.a.d[a], 0) }
    }
    w_c(w, 93)
}
