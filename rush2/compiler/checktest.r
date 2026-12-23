// checktest [-t] [-l] [-f] [-j] [-m] [-e] [-q] FILE...   checks a program and prints the messages.
//   -t  then the annotated tree of the bodies outside of the library: line:column, text, type, what it refers to, conversions
//   -l  the bodies of the library too     -f  safe repairs are applied and the program is read again, at most 8 times; the result is printed
//   -j  messages as JSON                  -m  every message on a line of its own, all of them
//   -e  then the effects and rights of all functions outside of the library                 -q  only numbers
// Files whose names begin with std/ are the library.

fn read_all(mut f: Front, first: int, fixed: Bytes, cell: bool) {
    mut lx = lexer_new(f)
    mut p = parser_new(f)
    let base = f.src.starts.n
    for i in irange(first, io_argc()) {
        if fixed.n >= 0 && i == io_argc() - 1 { file_add(f, name_of_str(f.nm, io_arg(i)), fixed) } else {
            let text = read_file(io_arg(i))
            if text.n < 0 { die("cannot read a file") }
            file_add(f, name_of_str(f.nm, io_arg(i)), text)
        }
    }
    for j in irange(base, f.src.starts.n) { lex_file(f, lx, j) }
    for k in irange(base, f.src.starts.n) {
        if cell && k == f.src.starts.n - 1 { ints_push(f.mods, parse_cell(f, p, k)) } else { ints_push(f.mods, parse_file(f, p, k)) }
        ints_push(f.modfile, k)
    }
}

// ---- the annotated tree ------------------------------------------------------------------------------------------
fn put_at(mut o: Bytes, mut f: Front, at: int) {
    put_int(o, line_of(f, at))
    put(o, 58)
    put_int(o, column_of(f, at))
}

fn put_piece(mut o: Bytes, mut f: Front, at: int, to: int) {
    mut p = at
    while p < to && p < at + 70 && f.src.text.d[p] != 10 { put(o, f.src.text.d[p]) ; p += 1 }
    if p < to { put_str(o, "...") }
}

fn cv_word(v: int) -> str {
    if v == CV_WIDEN() { return "widen" }
    if v == CV_NARROW() { return "narrow" }
    if v == CV_TOFLOAT() { return "tofloat" }
    if v == CV_FWIDEN() { return "fwiden" }
    if v == CV_SOME() { return "some" }
    if v == CV_OK() { return "ok" }
    if v == CV_FREEZE() { return "freeze" }
    if v == CV_DYN() { return "dyn" }
    if v == CV_NEVER() { return "never" }
    if v == CV_LITERAL() { return "literal" }
    if v == CV_ERROR() { return "error" }
    if v == CV_GROW() { return "grow" }
    if v == CV_ITER() { return "iter" }
    if v == CV_PLACES() { return "places" }
    if v == CV_SHAPE() { return "shape" }
    if v == CV_TENSOR() { return "tensor" }
    if v == CV_ITEMS() { return "items" }
    if v == CV_JSON() { return "json" }
    if v == CV_CALLER() { return "caller" }
    if v == CV_EXACT() { return "exact" }
    if v == CV_ROWS() { return "rows" }
    if v == CV_TEXT() { return "text" }
    return "?"
}

fn put_target(mut o: Bytes, mut f: Front, d: int) {
    let own = f.de.own.d[d]
    if own != 0 {
        if f.de.kind.d[own] == D_IMPL() {
            if info(f, own, I_TRAIT()) != 0 { type_text(f, info(f, own, I_TRAIT()), o) ; put_str(o, " for ") }
            type_text(f, info(f, own, I_SELF()), o)
        } else { put_name(o, f.nm, f.de.name.d[own]) }
        put(o, 46)
    }
    put_name(o, f.nm, f.de.name.d[d])
}

fn put_reference(mut o: Bytes, mut f: Front, n: int) {
    let r = f.ast.rf.d[n]
    let k = rk(r)
    if r == 0 { return }
    put_str(o, "  = ")
    if k == RK_LOCAL() { put_str(o, "local ") ; put_name(o, f.nm, f.lo.name.d[rnum(r)]) ; return }
    if k == RK_FIELD() { put_str(o, "field ") ; put_int(o, rnum(r)) ; return }
    if k == RK_VARIANT() { put_str(o, "variant ") ; put_int(o, rnum(r)) ; return }
    if k == RK_TYPE() { put_str(o, "type") ; return }
    if k == RK_MODULE() { put_str(o, "module") ; return }
    if k == RK_CALLVAL() { put_str(o, "value") ; return }
    if k == RK_NEW() { put_str(o, "new") ; return }
    if k == RK_BUILTIN() { put_str(o, "builtin ") ; put_int(o, rnum(r)) ; return }
    if k == RK_METHOD() { put_str(o, "method ") } else { put_str(o, "decl ") }
    put_target(o, f, rnum(r))
    let xt = f.ast.xt.d[n]
    if xt != 0 {
        put(o, 60)
        for i in irange(0, tl_len(f.ty, xt)) { if i > 0 { put_str(o, ", ") } ; type_text(f, tl_at(f.ty, xt, i), o) }
        put(o, 62)
    }
}

fn print_node(mut o: Bytes, mut f: Front, n: int) {
    put_at(o, f, f.ast.at.d[n])
    put(o, 9)
    put_piece(o, f, f.ast.at.d[n], f.ast.to.d[n])
    put(o, 9)
    if f.ast.ty.d[n] == 0 { put_str(o, "-") } else { type_text(f, f.ast.ty.d[n], o) }
    put_reference(o, f, n)
    let cv = f.ast.cv.d[n]
    if cv != 0 {
        put_str(o, "  >")
        mut rest = cv & 4294967295
        while rest > 0 { put(o, 32) ; put_str(o, cv_word(rest & 255)) ; rest = rest >> 8 }
        put_str(o, " to ")
        type_text(f, cv >> 32, o)
    }
    put(o, 10)
}

fn print_tree(mut o: Bytes, mut f: Front, mut w: Ints, n: int) {
    let base = w.n
    ints_push(w, n)
    while w.n > base {
        let x = w.d[w.n - 1]
        w.n -= 1
        let k = f.ast.k.d[x]
        if k != D_CLAUSE() { print_node(o, f, x) }
        let from = w.n
        if k == D_CLAUSE() { print_kids(f, w, x) } else { kids(f.ast, w, x) }
        // the first one comes first
        mut a = from
        mut b = w.n - 1
        while a < b { let t = w.d[a] ; w.d[a] = w.d[b] ; w.d[b] = t ; a += 1 ; b -= 1 }
    }
}

fn print_kids(f: Front, mut w: Ints, cl: int) {
    let k = f.ast.a.d[cl]
    if k == CL_DECREASES() { kid_list(f.ast, w, f.ast.c.d[cl]) ; return }
    if k != CL_USES() && k != CL_WHERE() { kid(w, f.ast.c.d[cl]) }
}

fn print_body(mut o: Bytes, mut f: Front, mut w: Ints, d: int) {
    let k = f.de.kind.d[d]
    if k == D_IMPL() || k == D_USE() || k == D_ALIAS() || k == D_TRAIT() { return }
    let n = f.de.node.d[d]
    put_str(o, "== ")
    put_target(o, f, d)
    put_str(o, ": ")
    if k == D_CONST() || k == D_STATIC() { type_text(f, info(f, d, I_RESULT()), o) }
    let first = info(f, d, I_LOCALS())
    for i in irange(first, first + info(f, d, I_NLOCALS())) {
        if i > first { put_str(o, ", ") }
        if f.lo.mu.d[i] != 0 { put_str(o, "mut ") }
        if f.lo.name.d[i] == 0 { put_str(o, "|") } else { put_name(o, f.nm, f.lo.name.d[i]) }
        put_str(o, ": ")
        if f.lo.ty.d[i] == 0 { put_str(o, "-") } else { type_text(f, f.lo.ty.d[i], o) }
    }
    put(o, 10)
    if k == D_FN() || k == D_STRUCT() { for j in irange(0, list_len(f.ast, dec(f.ast, n, R_CLAUSES()))) { print_tree(o, f, w, list_at(f.ast, dec(f.ast, n, R_CLAUSES()), j)) } }
    if k == D_STRUCT() || k == D_ENUM() { return }
    let body = dec(f.ast, n, R_BODY())
    if body != 0 { print_tree(o, f, w, body) }
}

// All messages, not only the first ten: code, place, text
fn print_short(mut o: Bytes, mut f: Front) {
    for i in irange(0, f.dg.code.n) {
        let at = f.dg.at.d[i]
        if f.dg.code.d[i] >= 1000 { put_str(o, "note ") ; put_int(o, f.dg.code.d[i] - 1000) } else { put_str(o, "error ") ; put_int(o, f.dg.code.d[i]) }
        put(o, 32)
        let k = file_of(f, at)
        put_name(o, f.nm, f.src.names.d[k])
        put(o, 58)
        put_at(o, f, at)
        put(o, 32)
        put_slice(o, f.dg.text.d, f.dg.msg.d[i], f.dg.msgn.d[i])
        put(o, 10)
    }
}

fn print_effects(mut o: Bytes, mut f: Front, d: int) {
    if f.de.kind.d[d] != D_FN() && f.de.kind.d[d] != D_TEST() && f.de.kind.d[d] != D_BENCH() { return }
    put_target(o, f, d)
    put(o, 58)
    let bits = info(f, d, I_EFFECTS())
    let from = f.dg.text.n
    mut b = 1
    while b < 65536 {
        if (bits & b) != 0 { say(f, " ") ; say_effect(f, b) }
        b = b * 2
    }
    let list = info(f, d, I_RIGHTS())
    if list != 0 {
        say(f, " |")
        for i in irange(0, f.de.pool.d[list]) {
            let r = list + 1 + 4 * i
            say(f, " ")
            say_right(f, d, f.de.pool.d[r], f.de.pool.d[r + 1], f.de.pool.d[r + 2])
            if f.de.pool.d[r + 1] == RT_OPEN() { say(f, "(?)") }
        }
    }
    put_slice(o, f.dg.text.d, from, f.dg.text.n - from)
    f.dg.text.n = from
    put(o, 10)
}

fn main() {
    mut first = 0
    mut tree = false
    mut lib = false
    mut fixing = false
    mut json = false
    mut quiet = false
    mut short = false
    mut effects = false
    mut cell = false
    while first < io_argc() && io_arg(first)[0] == 45 {
        let a = io_arg(first)[1]
        if a == 116 { tree = true }
        if a == 108 { lib = true }
        if a == 102 { fixing = true }
        if a == 106 { json = true }
        if a == 113 { quiet = true }
        if a == 109 { short = true }
        if a == 101 { effects = true }
        if a == 99 { cell = true }
        first += 1
    }
    mut o = bytes_new(65536)
    mut w = ints_new(256)
    mut text = bytes_new(16)
    text.n = 0 - 1
    mut rounds = 0
    mut more = true
    mut f = front_new()
    while more {
        more = false
        if rounds > 0 { f = front_new() }
        read_all(f, first, text, cell)
        collect(f)
        sig_all(f, 0)
        check_program(f, lib)
        say_end(f)
        if fixing && rounds < 8 {
            mut o2 = bytes_new(65536)
            if fixes_apply(f, f.src.starts.n - 1, 1, o2) > 0 { text = o2 ; more = true ; rounds += 1 }
        }
    }
    if json { diags_json(f, o) } else { if short { print_short(o, f) } else { if !quiet { diags_text(f, o) } } }
    if fixing && rounds > 0 && !quiet { put_str(o, "-- after ") ; put_int(o, rounds) ; put_str(o, " rounds") ; put(o, 10) ; put_slice(o, text.d, 0, text.n) }
    if tree { for d in irange(1, f.de.kind.n) { if lib || pkg_of(f, d) != 1 { print_body(o, f, w, d) } } }
    if effects { for d2 in irange(1, f.de.kind.n) { if pkg_of(f, d2) != 1 { print_effects(o, f, d2) } } }
    if quiet {
        put_int(o, f.dg.errors.n) ; put_str(o, " errors, ") ; put_int(o, f.dg.code.n - f.dg.errors.n) ; put_str(o, " notes, ")
        put_int(o, f.ast.k.n) ; put_str(o, " nodes, ") ; put_int(o, f.lo.name.n) ; put_str(o, " locals") ; put(o, 10)
    }
    write_out(1, o)
}
