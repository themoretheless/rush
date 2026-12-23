// bodyfuzz repairs FILE...                      every repair of every message about the last file is written into it, and the file is checked again:
//                                                the message has to be gone and no new error may stand at this place. Repairs with a ?hole are counted only
// bodyfuzz run|trace|show SEED FIRST COUNT FILE...   damaged programs through the checker of bodies; one file is damaged in each case
//   Files whose names begin with std/ are the library.

fn cf_reset(mut f: Front, mut c: Check) {
    f.lo.name.n = 0 ; f.lo.node.n = 0 ; f.lo.ty.n = 0 ; f.lo.mu.n = 0 ; f.lo.own.n = 0 ; f.lo.kind.n = 0 ; f.lo.depth.n = 0
    c.d = 0 ; c.module = 0 ; c.selfty = 0 ; c.ret = 0 ; c.retn = 0 ; c.own = 0 ; c.clo = 0 ; c.depth = 0 ; c.nest = 0 ; c.wk = 0 ; c.wa = 0 ; c.lo0 = 0 ; c.var0 = 0
    c.patlo = 0 ; c.orm = 0 ; c.patmu = 0 ; c.loopnow = 0 ; c.unused = 0 ; c.contract = 0
    for i in irange(0, c.vis.n) { c.vis.d[i] = 0 }
    c.vis.n = 0 ; c.jn.n = 0 ; c.late.n = 0 ; c.wait.n = 0 ; c.consts.n = 0 ; c.loops.n = 0 ; c.pend.n = 0
    c.fl.una.n = 0 ; c.fl.snap.n = 0 ; c.fl.dead = 0
    c.us.read.n = 0 ; c.us.before.n = 0 ; c.us.change.n = 0 ; c.us.chnode.n = 0 ; c.us.copyof.n = 0 ; c.us.capof.n = 0 ; c.us.value.n = 0 ; c.us.log.n = 0 ; c.us.seq = 0
    c.us.caps.n = 0 ; c.us.insts.n = 0 ; c.us.got.n = 0 ; c.us.wall = 0 ; c.us.meta = 0 ; c.us.todo.n = 0 ; c.us.edges.n = 0 ; c.us.drops.n = 0 ; c.us.holds.n = 0 ; c.us.hid.n = 0
    c.us.cell = 0 ; c.us.defs0 = 0 ; c.us.needless = 0 ; c.us.grow = 0 ; c.us.claim = 0
    c.us.num.n = 0 ; c.us.asint.n = 0 ; c.us.starts.n = 0 ; c.us.brk.n = 0 ; c.us.callee = 0 ; c.us.block = 0 ; c.us.early = 0
    c.us.mp.quiet.n = 0 ; c.us.mp.added.n = 0 ; c.us.mp.filled.n = 0 ; c.us.mp.adding = 0 ; c.us.mp.refs.n = 0 ; c.us.mp.moves.n = 0 ; c.us.mp.watch = 0 ; c.us.mp.recv = 0
    c.pm.k.n = 0 ; c.pm.a.n = 0 ; c.pm.b.n = 0 ; c.pm.n.n = 0 ; c.pm.ty.n = 0 ; c.pm.args.n = 0 ; c.pm.rows.n = 0 ; c.pm.wit.n = 0 ; c.pm.seen.n = 0 ; c.pm.order.n = 0
    c.pm.steps = 0 ; c.pm.limit = 0 ; c.pm.known = true
    pat_new(c.pm, 0, 0, 0, 0, 0)
    c.work.n = 0 ; c.out.n = 0
}

struct Texts { all: Bytes, from: Ints, to: Ints, names: Ints }

// Reads the files from argument `first` on, once
fn texts_read(mut f: Front, first: int) -> Texts {
    mut t = Texts { all: bytes_new(65536), from: ints_new(64), to: ints_new(64), names: ints_new(64) }
    for i in irange(first, io_argc()) {
        let text = read_file(io_arg(i))
        if text.n < 0 { die("cannot read a file") }
        ints_push(t.from, t.all.n)
        put_slice(t.all, text.d, 0, text.n)
        ints_push(t.to, t.all.n)
        ints_push(t.names, i)
    }
    return t
}

// Everything once more from the beginning; file `other` has the text o
fn cf_check(mut f: Front, mut c: Check, mut lx: Lexer, mut p: Parser, t: Texts, other: int, o: Bytes, mut part: Bytes) {
    fz_reset(f)
    df_reset(f)
    cf_reset(f, c)
    for i in irange(0, t.from.n) {
        let name = name_of_str(f.nm, io_arg(t.names.d[i]))
        if i == other { file_add(f, name, o) } else {
            part.n = 0
            put_slice(part, t.all.d, t.from.d[i], t.to.d[i] - t.from.d[i])
            file_add(f, name, part)
        }
    }
    for j in irange(0, t.from.n) { lex_file(f, lx, j) }
    for k in irange(0, t.from.n) { ints_push(f.mods, parse_file(f, p, k)) ; ints_push(f.modfile, k) }
    collect(f)
    sig_all(f, 0)
    ck_names(f, c)
    local_new(f, c, 0, 0, 0, 0, 0)
    check_run(f, c, false)
    say_end(f)
}

// Messages of a run: code, place in the last file, the text. Kept while the next runs change everything
struct Kept { code: Ints, at: Ints, to: Ints, msg: Ints, msgn: Ints, text: Bytes }

fn kept_new() -> Kept { return Kept { code: ints_new(256), at: ints_new(256), to: ints_new(256), msg: ints_new(256), msgn: ints_new(256), text: bytes_new(4096) } }

fn keep_all(f: Front, start: int, mut k: Kept) {
    k.code.n = 0 ; k.at.n = 0 ; k.to.n = 0 ; k.msg.n = 0 ; k.msgn.n = 0 ; k.text.n = 0
    for d in irange(0, f.dg.code.n) {
        ints_push(k.code, f.dg.code.d[d])
        ints_push(k.at, f.dg.at.d[d] - start)
        ints_push(k.to, f.dg.to.d[d] - start)
        ints_push(k.msg, k.text.n)
        ints_push(k.msgn, f.dg.msgn.d[d])
        put_slice(k.text, f.dg.text.d, f.dg.msg.d[d], f.dg.msgn.d[d])
    }
}

fn same_words(f: Front, d: int, k: Kept, e: int) -> bool {
    if f.dg.code.d[d] != k.code.d[e] || f.dg.msgn.d[d] != k.msgn.d[e] { return false }
    for i in irange(0, k.msgn.d[e]) { if f.dg.text.d[f.dg.msg.d[d] + i] != k.text.d[k.msg.d[e] + i] { return false } }
    return true
}

// A place that the author has to fill in: ?value, ?0
fn has_hole(b: Bytes, from: int) -> bool {
    mut quote = false
    for i in irange(from, b.n - 1) {
        let x = b.d[i]
        if x == 34 { quote = !quote }
        if x == 63 && !quote {
            let y = b.d[i + 1]
            mut before = 32
            if i > 0 { before = b.d[i - 1] }
            if ((y >= 97 && y <= 122) || y == 95) && !(char_in_name(before) || before == 41 || before == 93 || before == 63 || before == 34) { return true }
        }
    }
    return false
}
fn char_in_name(x: int) -> bool { return (x >= 97 && x <= 122) || (x >= 65 && x <= 90) || (x >= 48 && x <= 57) || x == 95 }

fn put_kept(mut o: Bytes, f: Front, k: Kept, e: int, line: int) {
    put_name(o, f.nm, f.src.names.d[f.src.names.n - 1])
    put(o, 58)
    put_int(o, line)
    put(o, 32)
    put_code(o, k.code.d[e])
    put(o, 32)
    put_slice(o, k.text.d, k.msg.d[e], k.msgn.d[e])
}

fn line_in(b: Bytes, at: int) -> int {
    mut line = 1
    for i in irange(0, min2(at, b.n)) { if b.d[i] == 10 { line += 1 } }
    return line
}

// The whole lines of the text from p to q
fn put_text_lines(mut o: Bytes, b: Bytes, p: int, q: int) {
    mut from = p
    while from > 0 && b.d[from - 1] != 10 { from -= 1 }
    mut to = q
    while to < b.n && b.d[to] != 10 { to += 1 }
    while from < to && b.d[from] == 32 { from += 1 }
    put_slice(o, b.d, from, min2(to - from, 300))
}

// The repairs of the last file. rows: message, certain or not, first edit, number of edits; edits: from, to, begin and end of the new text
struct Tries { rows: Ints, edits: Ints, words: Bytes }

fn tries_of(mut f: Front, start: int) -> Tries {
    mut t = Tries { rows: ints_new(64), edits: ints_new(64), words: bytes_new(4096) }
    for d in irange(0, f.dg.code.n) {
        let list = diag_fixes(f, d)
        for i in irange(0, list.n) {
            let x = list.d[i]
            if f.dg.xat.d[x] >= start && fix_changes(f, x) {
                ints_push(t.rows, d)
                ints_push(t.rows, f.dg.xsafe.d[x])
                ints_push(t.rows, t.edits.n / 4)
                ints_push(t.rows, 1 + f.dg.xmore.d[x])
                for y in irange(x, x + 1 + f.dg.xmore.d[x]) {
                    ints_push(t.edits, f.dg.xat.d[y] - start)
                    ints_push(t.edits, f.dg.xto.d[y] - start)
                    ints_push(t.edits, t.words.n)
                    fix_text(f, y, t.words)
                    ints_push(t.edits, t.words.n)
                }
            }
        }
    }
    return t
}

// Writes the edits of row r into the text; ends: where each of them ends in the new text. False = one of them has a hole
fn try_write(t: Tries, r: int, whole: Bytes, mut fresh: Bytes, mut ends: Ints) -> bool {
    fresh.n = 0
    ends.n = 0
    mut full = true
    mut p = 0
    for i in irange(t.rows.d[r + 2], t.rows.d[r + 2] + t.rows.d[r + 3]) {
        let from = t.edits.d[4 * i]
        let a = t.edits.d[4 * i + 2]
        let b = t.edits.d[4 * i + 3]
        mut text = bytes_new(16)
        put_slice(text, t.words.d, a, b - a)
        put_slice(fresh, whole.d, p, from - p)
        // A hole is written as the name behind its question mark: the text around it has to be read without a mistake
        if has_hole(text, 0) { full = false }
        for j in irange(0, text.n) {
            mut hole = false
            if text.d[j] == 63 && j + 1 < text.n { hole = byte_is_letter(text.d[j + 1]) }
            if !hole { put(fresh, text.d[j]) }
        }
        ints_push(ends, fresh.n)
        p = t.edits.d[4 * i + 1]
    }
    put_slice(fresh, whole.d, p, whole.n - p)
    return full
}

// Does an edit of repair r begin or end in the middle of a name or a number? cuts: begin and end of these in the text
fn try_cuts(t: Tries, r: int, cuts: Ints) -> bool {
    for i in irange(t.rows.d[r + 2], t.rows.d[r + 2] + t.rows.d[r + 3]) {
        for side in irange(0, 2) {
            let e = t.edits.d[4 * i + side]
            mut lo = 0
            mut hi = cuts.n / 2
            while lo < hi { let mid = (lo + hi) / 2 ; if cuts.d[2 * mid + 1] <= e { lo = mid + 1 } else { hi = mid } }
            if 2 * lo < cuts.n { if cuts.d[2 * lo] < e { return true } }
        }
    }
    return false
}

// A place of the old text in the new one
fn try_place(t: Tries, r: int, ends: Ints, at: int) -> int {
    mut shift = 0
    for i in irange(0, t.rows.d[r + 3]) {
        let e = 4 * (t.rows.d[r + 2] + i)
        if at >= t.edits.d[e + 1] && at > t.edits.d[e] { shift = ends.d[i] - t.edits.d[e + 1] }
    }
    return at + shift
}

// Does at..to in the new text touch what an edit has written, or begin right behind it?
fn try_touches(t: Tries, r: int, ends: Ints, fresh: Bytes, at: int, to: int) -> bool {
    for i in irange(0, t.rows.d[r + 3]) {
        let e = 4 * (t.rows.d[r + 2] + i)
        let from = ends.d[i] - (t.edits.d[e + 3] - t.edits.d[e + 2])
        if at < ends.d[i] && to > from { return true }
        mut p = ends.d[i]
        while p < fresh.n && fresh.d[p] <= 32 { p += 1 }
        if at == p { return true }
    }
    return false
}

fn repairs(mut f: Front, mut c: Check, mut lx: Lexer, mut p: Parser, files: Texts, verbose: bool) {
    let last = files.from.n - 1
    mut whole = bytes_new(4096)
    mut part = bytes_new(65536)
    put_slice(whole, files.all.d, files.from.d[last], files.to.d[last] - files.from.d[last])
    cf_check(f, c, lx, p, files, last, whole, part)
    let start = f.src.starts.d[last]
    mut k = kept_new()
    keep_all(f, start, k)
    let t = tries_of(f, start)
    mut cuts = ints_new(1024)
    for w in irange(0, f.src.tk.n) {
        let tk = f.src.tk.d[w]
        if (tk == TK_NAME() || tk == TK_INT() || tk == TK_FLOAT()) && f.src.ts.d[w] >= start { ints_push(cuts, f.src.ts.d[w] - start) ; ints_push(cuts, f.src.te.d[w] - start) }
    }
    mut o = bytes_new(4096)
    mut fresh = bytes_new(4096)
    mut ends = ints_new(16)
    mut tried = 0
    mut holes = 0
    mut bad = 0
    mut r = 0
    while r < t.rows.n {
        let e = t.rows.d[r]
        let full = try_write(t, r, whole, fresh, ends)
        if !full { holes += 1 }
        tried += 1
        cf_check(f, c, lx, p, files, last, fresh, part)
        let s2 = f.src.starts.d[last]
        let first = 4 * t.rows.d[r + 2]
        mut wrong = 0 - 1
        mut still = false
        for d in irange(0, f.dg.code.n) {
            let at = f.dg.at.d[d] - s2
            let to = f.dg.to.d[d] - s2
            if at < 0 { continue }
            mut old = false
            for u in irange(0, k.code.n) { if u != e && same_words(f, d, k, u) { if try_place(t, r, ends, k.at.d[u]) == at { old = true } } }
            for q in irange(0, k.code.n) {
                if !old && same_words(f, d, k, q) {
                    let there = try_place(t, r, ends, k.at.d[q])
                    if there == at || (try_touches(t, r, ends, fresh, at, to) && q == e) { old = true ; if q == e { still = true } }
                }
            }
            if !full && (f.dg.code.d[d] < 100 || f.dg.code.d[d] > 199) { continue }
            if !old && f.dg.code.d[d] < 1000 {
                if try_touches(t, r, ends, fresh, at, to) && wrong < 0 { wrong = d }
                if verbose { put_str(o, "   new ") ; put_int(o, line_in(fresh, at)) ; put(o, 32) ; put_code(o, f.dg.code.d[d]) ; put(o, 32) ; put_slice(o, f.dg.text.d, f.dg.msg.d[d], f.dg.msgn.d[d]) ; put(o, 10) }
            }
        }
        let cut = try_cuts(t, r, cuts)
        if (still && full) || wrong >= 0 || cut {
            bad += 1
            put_kept(o, f, k, e, line_in(whole, k.at.d[e]))
            put_str(o, " | ")
            if t.rows.d[r + 1] == 1 { put_str(o, "fix: ") } else { put_str(o, "try: ") }
            for i in irange(0, t.rows.d[r + 3]) {
                if i > 0 { put_str(o, " ... ") }
                put_text_lines(o, fresh, ends.d[i] - (t.edits.d[first + 4 * i + 3] - t.edits.d[first + 4 * i + 2]), ends.d[i])
            }
            if cut { put_str(o, " | cuts a word") } else { if still && full { put_str(o, " | still there") } else { put_str(o, " | then ") ; put_code(o, f.dg.code.d[wrong]) ; put(o, 32) ; put_slice(o, f.dg.text.d, f.dg.msg.d[wrong], f.dg.msgn.d[wrong]) } }
            put(o, 10)
        }
        r += 4
    }
    if bad > 0 || verbose {
        put_int(o, tried) ; put_str(o, " repairs tried, ") ; put_int(o, holes) ; put_str(o, " with a hole, ") ; put_int(o, bad) ; put_str(o, " bad") ; put(o, 10)
    }
    write_out(1, o)
}

fn main() -> int {
    mut f = front_new()
    mut lx = lexer_new(f)
    mut p = parser_new(f)
    mut c = check_new(f)
    if arg_is(0, "repairs") || arg_is(0, "verbose") {
        let t0 = texts_read(f, 1)
        repairs(f, c, lx, p, t0, arg_is(0, "verbose"))
        return 0
    }
    let seed = arg_int(1)
    let first = arg_int(2)
    let count = arg_int(3)
    let t = texts_read(f, 4)
    let files = t.from.n
    mut z = Fuzz { seed: 1, text: bytes_new(65536), from: bytes_new(65536), ts: ints_new(4096), te: ints_new(4096), pick: 0 - 1 }
    mut part = bytes_new(65536)
    mut line = bytes_new(100)
    mut msgs = 0
    mut clean = 0
    // The library is damaged as well, but not as often
    mut own = 0
    while own < files - 1 && io_arg(t.names.d[own])[0] == 115 && io_arg(t.names.d[own])[1] == 116 { own += 1 }
    for n in irange(first, first + count) {
        z.seed = (seed * 1000003 + n) * 7919 + 13
        mut file = own + (n / 8) % (files - own)
        if n % 64 == 63 { file = fz(z, files) }
        if file != z.pick {
            z.pick = file
            z.from.n = 0
            put_slice(z.from, t.all.d, t.from.d[file], t.to.d[file] - t.from.d[file])
            fz_reset(f)
            let whole = file_add(f, 0, z.from)
            lex_file(f, lx, whole)
            z.ts.n = 0
            z.te.n = 0
            for i in irange(0, f.src.tk.n) { ints_push(z.ts, f.src.ts.d[i]) ; ints_push(z.te, f.src.te.d[i]) }
        }
        fz_make(z)
        if arg_is(0, "show") { write_out(1, z.text) ; continue }
        if arg_is(0, "trace") { line.n = 0 ; put_int(line, n) ; put(line, 10) ; write_out(2, line) }
        cf_check(f, c, lx, p, t, file, z.text, part)
        msgs += f.dg.code.n
        if f.dg.code.n == 0 { clean += 1 }
    }
    line.n = 0
    put_str(line, "cases ") ; put_int(line, count) ; put_str(line, " messages ") ; put_int(line, msgs) ; put_str(line, " without ") ; put_int(line, clean)
    put(line, 10)
    write_out(1, line)
    return 0
}
