// asttest FILE MODE   the parser from the command line
//   tree    the tree and the messages, one line each      pos    the same with positions
//   text    the messages                                  colour, json   the same in the other forms
//   fix     the source with all certain repairs           quiet  counts only
//   cell    tree of a cell of code mode                   open   tree of a text that may stop anywhere
//   format  the source in canonical form, after the certain repairs
//   same    nothing when the canonical form of a file without errors has the same tree and stays as it is, otherwise what is wrong
//   all     tree, messages, repaired source, canonical form: one file of tests/parse/cases
fn main() -> int {
    let mode = io_arg(1)
    mut f = front_new()
    mut x = lexer_new(f)
    mut p = parser_new(f)
    let text = read_file(io_arg(0))
    if text.n < 0 { die("the file cannot be read") }
    let file = file_add(f, base_name(f, io_arg(0)), text)
    lex_file(f, x, file)
    mut t = Tree { o: bytes_new(65536), pos: b2i(test_is(mode, "pos")), bad: 0 }
    if test_is(mode, "open") { p.open = 1 }
    mut list = 0
    if test_is(mode, "cell") { list = parse_cell(f, p, file) } else { list = parse_file(f, p, file) }
    if test_is(mode, "tree") || test_is(mode, "pos") || test_is(mode, "cell") || test_is(mode, "open") {
        tree_file(f, list, t)
        test_messages(f, t.o)
    }
    if test_is(mode, "quiet") {
        put_str(t.o, "tokens ") ; put_int(t.o, f.src.tk.n)
        put_str(t.o, " nodes ") ; put_int(t.o, f.ast.k.n)
        put_str(t.o, " messages ") ; put_int(t.o, f.dg.code.n) ; put(t.o, 10)
    }
    if test_is(mode, "text") { diags_text(f, t.o) }
    if test_is(mode, "colour") { diags_colour(f, t.o) }
    if test_is(mode, "json") { diags_json(f, t.o) ; put(t.o, 10) }
    if test_is(mode, "fix") { test_fix(f, x, p, file, t.o) }
    if test_is(mode, "same") { test_same(f, x, p, file, list, t) }
    if test_is(mode, "format") { test_format(f, x, p, file, list, t.o) }
    if test_is(mode, "all") {
        tree_file(f, list, t)
        mut last = test_last(file, list)
        if f.dg.code.n > 0 {
            put_str(t.o, "---- messages") ; put(t.o, 10)
            diags_text(f, t.o)
            test_repair(f, x, p, last)
            if last.d[0] != file {
                put_str(t.o, "---- repaired") ; put(t.o, 10)
                test_source(f, last.d[0], t.o)
            }
        }
        if !w_has_errors(f, f.src.starts.d[last.d[0]], file_end(f, last.d[0])) { test_layout(f, x, p, last, t.o) }
    }
    if t.bad != 0 {
        put_str(t.o, "WRONG PLACE of node ") ; put_int(t.o, t.bad) ; put_str(t.o, " kind ") ; put_int(t.o, f.ast.k.d[t.bad])
        put_str(t.o, " at ") ; put_int(t.o, f.ast.at.d[t.bad]) ; put(t.o, 45) ; put_int(t.o, f.ast.to.d[t.bad]) ; put(t.o, 10)
    }
    write_out(1, t.o)
    return 0
}

// Repairs and parses again until nothing certain is left, as the driver does. last: the file, its declarations
fn test_repair(mut f: Front, mut x: Lexer, mut p: Parser, mut last: Ints) {
    for round in irange(0, 8) {
        mut b = bytes_new(4096)
        if fixes_apply(f, last.d[0], 1, b) == 0 { return }
        diags_drop(f, 0)
        last.d[0] = file_add(f, f.src.names.d[last.d[0]], b)
        lex_file(f, x, last.d[0])
        last.d[1] = parse_file(f, p, last.d[0])
    }
}

fn test_last(file: int, list: int) -> Ints {
    mut r = ints_new(2)
    ints_push(r, file)
    ints_push(r, list)
    return r
}

fn test_fix(mut f: Front, mut x: Lexer, mut p: Parser, first: int, mut o: Bytes) {
    mut last = test_last(first, 0)
    test_repair(f, x, p, last)
    test_source(f, last.d[0], o)
}

fn test_source(f: Front, file: int, mut o: Bytes) {
    put_slice(o, f.src.text.d, f.src.starts.d[file], file_end(f, file) - f.src.starts.d[file])
    test_messages(f, o)
}

// The canonical form, and what is wrong with it
fn test_layout(mut f: Front, mut x: Lexer, mut p: Parser, last: Ints, mut o: Bytes) {
    mut z = formats_new()
    mut a = Tree { o: bytes_new(65536), pos: 0, bad: 0 }
    mut b = Tree { o: bytes_new(65536), pos: 0, bad: 0 }
    let r = format_test(f, x, p, z, last.d[0], last.d[1], a, b)
    put_str(o, "---- formatted") ; put(o, 10)
    put_slice(o, z.one.d, 0, z.one.n)
    if r != 0 { put_str(o, "WRONG LAYOUT: ") ; put_word(o, "fine errors tree again comments refused", r) ; put(o, 10) }
}

fn test_same(mut f: Front, mut x: Lexer, mut p: Parser, file: int, list: int, mut t: Tree) {
    if f.dg.code.n > 0 { put_str(t.o, "has errors") ; put(t.o, 10) ; return }
    mut z = formats_new()
    mut b = Tree { o: bytes_new(65536), pos: 0, bad: 0 }
    let r = format_test(f, x, p, z, file, list, t, b)
    if r == 0 { t.o.n = 0 ; return }
    mut o = bytes_new(65536)
    put_word(o, "fine errors tree again comments refused", r)
    put(o, 10)
    put_slice(o, z.one.d, 0, z.one.n)
    put_str(o, "----") ; put(o, 10)
    if r == 1 { test_messages(f, o) }
    if r == 3 { put_slice(o, z.two.d, 0, z.two.n) }
    if r == 2 { tree_differ(t.o, b.o, o) }
    if r == 4 { put_slice(o, z.notes.d, 0, z.notes.n) ; put(o, 10) ; put_slice(o, z.others.d, 0, z.others.n) ; put(o, 10) }
    t.o.n = 0
    put_slice(t.o, o.d, 0, o.n)
}

// The lines around the first difference of two trees
fn tree_differ(a: Bytes, b: Bytes, mut o: Bytes) {
    mut i = 0
    while i < a.n && i < b.n && a.d[i] == b.d[i] { i += 1 }
    let from = max2(i - 200, 0)
    put_slice(o, a.d, from, min2(a.n, i + 100) - from)
    put(o, 10)
    put_str(o, "---- after formatting") ; put(o, 10)
    put_slice(o, b.d, from, min2(b.n, i + 100) - from)
    put(o, 10)
}

// The canonical text; of a source with certain repairs the repaired one
fn test_format(mut f: Front, mut x: Lexer, mut p: Parser, first: int, whole: int, mut o: Bytes) {
    mut last = test_last(first, whole)
    test_repair(f, x, p, last)
    format_file(f, last.d[1], last.d[0], o)
}

fn test_is(a: str, b: str) -> bool {
    let n = len(a)
    if n != len(b) { return false }
    for i in irange(0, n) { if a[i] != b[i] { return false } }
    return true
}

// The part behind the last slash as a name
fn base_name(mut f: Front, path: str) -> int {
    mut b = bytes_new(64)
    put_str(b, path)
    mut from = 0
    for i in irange(0, b.n) { if b.d[i] == 47 { from = i + 1 } }
    return name_of(f.nm, b.d, from, b.n - from)
}

fn test_messages(f: Front, mut o: Bytes) {
    for d in irange(0, min2(f.dg.code.n, 50)) {
        put_int(o, line_of(f, f.dg.at.d[d])) ; put(o, 58) ; put_int(o, column_of(f, f.dg.at.d[d]))
        put(o, 32) ; put_code(o, f.dg.code.d[d]) ; put(o, 32)
        put_slice(o, f.dg.text.d, f.dg.msg.d[d], f.dg.msgn.d[d]) ; put(o, 10)
    }
}
