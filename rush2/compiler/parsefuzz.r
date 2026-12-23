// parsefuzz SEED FIRST COUNT WHAT FILE...   damaged programs through the parser
//   WHAT  run    all cases, one line at the end      trace  prints the number of every case first      show  prints the damaged text
//         list   prints every case whose layout is wrong      cut    beginnings of correct programs, which have to be accepted when the
//                text may stop anywhere                       showcut   prints one of them
// Every second case only changes blanks, line ends and comments. A text without errors has to keep its tree and comments when it is formatted
// The messages in all forms, and the repairs. 0 = everything is as it should be
fn fz_print(mut f: Front, mut j: Json, file: int, mut o: Bytes) -> int {
    o.n = 0
    diags_text(f, o)
    for i in irange(0, o.n) { if (o.d[i] < 32 && o.d[i] != 10) || o.d[i] == 127 { return 1 } }
    o.n = 0
    diags_json(f, o)
    if !json_load(j, o.d, 0, o.n) { return 2 }
    if j.half > 0 { return 3 }
    o.n = 0
    let safe = fixes_apply(f, file, 1, o)
    if safe == 0 && o.n != file_end(f, file) - f.src.starts.d[file] { return 4 }
    o.n = 0
    // more repairs may touch each other, and one of several places counts as much as its places
    if fixes_apply(f, file, 0, o) == 0 && safe > 0 { return 5 }
    return 0
}

// The same tokens in another layout, into z.text
fn fz_shake(mut z: Fuzz) {
    let n = z.ts.n
    z.text.n = 0
    if n < 2 { return }
    mut at = 0
    let mean = max2(n / (1 + fz(z, 6)), 1)
    mut i = 1 + fz(z, mean)
    while i < n {
        let gap = z.te.d[i - 1]
        let next = z.ts.d[i]
        if gap >= at && next >= gap {
            fz_copy(z, at, gap)
            at = gap
            let what = fz(z, 12)
            if what == 0 { put(z.text, 10) }
            if what == 1 { put(z.text, 10) ; put(z.text, 10) ; put(z.text, 10) }
            if what == 2 { fz_note(z, i, 42) }
            if what == 3 || what == 4 { fz_note(z, i, 47) }
            if what == 5 { put(z.text, 10) ; fz_note(z, i, 47) ; put(z.text, 10) ; put(z.text, 32) }
            if what == 6 { for j in irange(0, fz(z, 40)) { put(z.text, 32) } }
            if what == 7 { at = next ; put(z.text, 32) }                               // a line end less
            if what == 8 { fz_note(z, i, 47) ; fz_note(z, i + 1, 47) }
            if what == 9 { fz_note(z, i, 42) ; fz_note(z, i, 47) }
            if what == 10 { put(z.text, 40) ; fz_copy(z, at, z.te.d[i]) ; put(z.text, 41) ; at = z.te.d[i] }
            if what == 11 { put(z.text, 44) }
        }
        i += 1 + fz(z, mean)
    }
    fz_copy(z, at, z.from.n)
}

// The beginning of the program, up to any character
fn fz_cut(mut z: Fuzz) {
    mut n = fz(z, z.from.n + 1)
    while n > 0 && n < z.from.n && (z.from.d[n] & 192) == 128 { n -= 1 }
    z.text.n = 0
    fz_copy(z, 0, n)
}

// A comment with a number of its own
fn fz_note(mut z: Fuzz, i: int, kind: int) {
    for j in irange(0, 1 + fz(z, 5)) { put(z.text, 32) }
    put(z.text, 47)
    put(z.text, kind)
    put_str(z.text, " c")
    put_int(z.text, i)
    if kind == 42 { put_str(z.text, " */") } else { put(z.text, 10) }
}

fn main() -> int {
    let seed = arg_int(0)
    let first = arg_int(1)
    let count = arg_int(2)
    let files = io_argc() - 4
    mut f = front_new()
    mut x = lexer_new(f)
    mut p = parser_new(f)
    mut z = Fuzz { seed: 1, text: bytes_new(65536), from: bytes_new(65536), ts: ints_new(4096), te: ints_new(4096), pick: 0 - 1 }
    mut t = Tree { o: bytes_new(65536), pos: 0, bad: 0 }
    mut j = json_new()
    mut forms = formats_new()
    mut t2 = Tree { o: bytes_new(65536), pos: 0, bad: 0 }
    mut lay = 0
    mut why_lay = 0
    mut msgs = 0
    mut clean = 0
    mut wrong = 0
    mut what = 0
    mut line = bytes_new(100)
    mut bad = 0
    mut refused = 0
    let cuts = arg_is(3, "cut") || arg_is(3, "showcut")
    for n in irange(first, first + count) {
        // the same number always gives the same case
        z.seed = (seed * 1000003 + n) * 7919 + 13
        let file = (n / 64) % files
        if file != z.pick {
            z.pick = file
            z.from = read_file(io_arg(4 + file))
            fz_reset(f)
            let whole = file_add(f, 0, z.from)
            lex_file(f, x, whole)
            z.ts.n = 0
            z.te.n = 0
            for i in irange(0, f.src.tk.n) { ints_push(z.ts, f.src.ts.d[i]) ; ints_push(z.te, f.src.te.d[i]) }
        }
        if cuts { fz_cut(z) } else { if n % 2 == 1 { fz_shake(z) } else { fz_make(z) } }
        if arg_is(3, "show") || arg_is(3, "showcut") { write_out(1, z.text) ; continue }
        if arg_is(3, "trace") { line.n = 0 ; put_int(line, n) ; put(line, 10) ; write_out(2, line) }
        fz_reset(f)
        let id = file_add(f, 0, z.text)
        lex_file(f, x, id)
        p.open = b2i(fz(z, 4) == 0 || cuts)
        let list = parse_file(f, p, id)
        t.o.n = 0
        t.bad = 0
        tree_file(f, list, t)
        if t.bad != 0 && bad == 0 { bad = n + 1 }
        msgs += f.dg.code.n
        if cuts && f.dg.errors.n > 0 && refused == 0 { refused = n + 1 }
        if f.dg.code.n == 0 {
            clean += 1
            mut q = 0
            if p.open == 0 { q = format_test(f, x, p, forms, id, list, t, t2) }
            if q != 0 && lay == 0 { lay = n + 1 ; why_lay = q }
            if q != 0 && arg_is(3, "list") {
                line.n = 0
                put_int(line, n) ; put(line, 32) ; put_word(line, "fine errors tree again comments refused", q) ; put(line, 10)
                write_out(1, line)
            }
        }
        if f.dg.code.n > 0 && n % 16 == 0 {
            let r = fz_print(f, j, id, t.o)
            if r != 0 && wrong == 0 { wrong = n + 1 ; what = r }
        }
    }
    line.n = 0
    put_str(line, "cases ") ; put_int(line, count) ; put_str(line, " messages ") ; put_int(line, msgs) ; put_str(line, " without ") ; put_int(line, clean)
    if lay > 0 { put_str(line, " WRONG LAYOUT in case ") ; put_int(line, lay - 1) ; put(line, 32) ; put_word(line, "fine errors tree again comments refused", why_lay) }
    if refused > 0 { put_str(line, " WRONG PREFIX in case ") ; put_int(line, refused - 1) }
    if bad > 0 { put_str(line, " WRONG PLACE in case ") ; put_int(line, bad - 1) }
    if wrong > 0 { put_str(line, " WRONG MESSAGES in case ") ; put_int(line, wrong - 1) ; put_str(line, " check ") ; put_int(line, what) }
    put(line, 10)
    write_out(1, line)
    return 0
}
