// Messages for people and for programs, types as text, repairs written into the source.
//
//   say_type(mut f, ty)                      the canonical text of a type, at most 200 characters, into the message in hand
//   type_text(mut f, ty, mut o)              the same into any output
//   diags_text(mut f, mut o)                 all messages: errors, then notes; diags_colour does the same for a terminal
//   diags_json(mut f, mut o)                 a list of objects: code at in msg want got why near fix more (spec 8.1)
//   fixes_apply(mut f, file, only_safe, mut o) -> int
//                                            the source of a file with the repairs written into it, and their number; f.dg.edits then
//                                            says what was replaced, and place_before(edits, at) takes a place back to the older text
//   fixes_take(mut f, file, picks, mut o) -> int
//                                            the same with the repairs of these numbers: 1 is what the last output called F1
//
// Whatever comes from a source goes through `shown`: nobody can hide or turn around what the reader sees.

fn MOST_SHOWN() -> int { return 10 }
fn MOST_TEXT() -> int { return 500 }
fn MOST_TYPE() -> int { return 200 }

// ---- characters -----------------------------------------------------------------------------------
// Bytes of the character at p; 0 when these bytes are no character. Reads nothing from `to` on
fn char_size(d: u8_buf, p: int, to: int) -> int {
    let a = d[p]
    if a < 128 { return 1 }
    mut need = 2
    if a >= 224 { need = 3 }
    if a >= 240 { need = 4 }
    if a < 194 || a > 244 || p + need > to { return 0 }
    for i in irange(1, need) { if (d[p + i] & 192) != 128 { return 0 } }
    return need
}

fn char_code(d: u8_buf, p: int, n: int) -> int {
    let a = d[p]
    if n == 2 { return ((a & 31) << 6) + (d[p + 1] & 63) }
    if n == 3 { return ((a & 15) << 12) + ((d[p + 1] & 63) << 6) + (d[p + 2] & 63) }
    if n == 4 { return ((a & 7) << 18) + ((d[p + 1] & 63) << 12) + ((d[p + 2] & 63) << 6) + (d[p + 3] & 63) }
    return a
}

// Control characters, signs that change the direction of the text, signs without width
fn char_hidden(c: int) -> bool {
    if c < 32 || (c >= 127 && c < 160) { return true }
    if c < 1564 { return false }
    if c == 1564 || c == 8203 || c == 8206 || c == 8207 || c == 8232 || c == 8233 || c == 8288 || c == 65279 { return true }
    return (c >= 8234 && c <= 8238) || (c >= 8294 && c <= 8297)
}

// Columns a terminal gives to a character
fn char_width(c: int) -> int {
    if c < 768 { return 1 }
    if c < 880 || c == 8205 || (c >= 65024 && c <= 65039) { return 0 }
    if c < 4352 { return 1 }
    if c <= 4447 || (c >= 11904 && c <= 42191) || (c >= 44032 && c <= 55203) || (c >= 63744 && c <= 64255) { return 2 }
    if (c >= 65072 && c <= 65135) || (c >= 65280 && c <= 65376) || (c >= 65504 && c <= 65510) { return 2 }
    if (c >= 127744 && c <= 129791) || (c >= 131072 && c <= 262141) { return 2 }
    return 1
}

fn put_hidden(mut o: Bytes, c: int) {
    put(o, 92) ; put(o, 117) ; put(o, 123)
    mut digits = 2
    while (c >> (digits * 4)) != 0 { digits += 1 }
    put_hex(o, c, digits)
    put(o, 125)
}

// The bytes at..to without anything a reader cannot see. At most `most` characters, then three dots. lines = 1: line ends stay
fn shown(mut o: Bytes, d: u8_buf, at: int, to: int, most: int, lines: int) {
    mut p = at
    mut left = most
    while p < to {
        if left == 0 { put_str(o, "...") ; return }
        left -= 1
        let n = char_size(d, p, to)
        if n == 0 { put_hidden(o, d[p]) ; p += 1 ; continue }
        let c = char_code(d, p, n)
        if c == 9 { put_str(o, "    ") } else {
            if c == 10 && lines == 1 { put(o, 10) } else {
                if char_hidden(c) { if c == 10 { put(o, 32) } else { put_hidden(o, c) } } else { put_slice(o, d, p, n) }
            }
        }
        p += n
    }
}

// ---- types ------------------------------------------------------------------------------------------
fn say_type(mut f: Front, ty: int) {
    let at = f.dg.text.n
    type_say(f, ty, 0, at + MOST_TYPE())
    if f.dg.text.n > at + MOST_TYPE() {
        f.dg.text.n = at + MOST_TYPE()
        say(f, "...")
    }
}

fn type_text(mut f: Front, ty: int, mut o: Bytes) {
    let at = f.dg.text.n
    say_type(f, ty)
    put_slice(o, f.dg.text.d, at, f.dg.text.n - at)
    f.dg.text.n = at
}

// The item of the language with this number: 1 = Option, 2 = Result, 8 = Error (LANG_* in decl.r)
fn is_lang(f: Front, d: int, number: int) -> bool {
    if number >= f.lang.n || d == 0 { return false }
    return f.lang.d[number] == d
}

// Writing stops at `stop`: a type may be a small table and a text without end. how: 1 when ? follows, or something else that would take
// only the last part of a function or result; plus twice the depth
fn type_say(mut f: Front, ty: int, how: int, stop: int) {
    if f.dg.text.n > stop { return }
    if how > 400 { say(f, "...") ; return }
    let t = ty_head(f.ty, ty)
    let k = f.ty.kind.d[t]
    let a = f.ty.a.d[t]
    let b = f.ty.b.d[t]
    let tight = how & 1
    let deep = how - tight + 2
    if k == K_FIXED() { put_word(f.dg.text, "_ () never bool char i8 i16 i32 int u8 u16 u32 u64 f16 bf16 f32 f64 str Region", a) ; return }
    if k == K_NOM() { type_nominal(f, a, b, how, stop) ; return }
    if k == K_ITEM() { say(f, "fn ") ; say_name(f, f.de.name.d[a]) ; type_args(f, b, deep, stop) ; return }
    if k == K_TRAIT() { say_name(f, f.de.name.d[a]) ; type_args(f, b, deep, stop) ; return }
    if k == K_PAR() { say_name(f, f.pa.name.d[a]) ; return }
    if k == K_NUM() { if a < 0 { say(f, "_") } else { say_int(f, a) } ; return }
    if k == K_VAR() { put_word(f.dg.text, "_ int f64", f.ty.vclass.d[a]) ; return }
    if k == K_TUPLE() { say(f, "(") ; type_items(f, a, deep, stop) ; say(f, ")") ; return }
    if k == K_DIMS() { say(f, "[") ; type_items(f, a, deep, stop) ; say(f, "]") ; return }
    if k == K_META() { say(f, "type ") ; type_say(f, a, deep + tight, stop) ; return }
    let open = tight == 1 && (k == K_FN() || k == K_DFN() || k == K_MRUN() || k == K_MUT())
    if open { say(f, "(") }
    if k == K_DFN() || k == K_DYN() { say(f, "dyn ") }
    if k == K_MRUN() || k == K_MUT() { say(f, "mut ") }
    if k == K_DYN() || k == K_MUT() { type_say(f, a, deep + tight, stop) }
    if k == K_FN() || k == K_DFN() {
        say(f, "fn(")
        type_items(f, a, deep, stop)
        say(f, ")")
        if ty_head(f.ty, b) != TY_UNIT() { say(f, " -> ") ; type_say(f, b, deep, stop) }
    }
    if k == K_RANK() || k == K_BLANK() { say(f, "[_; ") ; type_say(f, a, deep, stop) ; say(f, "]") }
    if k == K_ARR() && f.ty.kind.d[ty_head(f.ty, b)] == K_RANK() { say(f, "Shape<") ; type_say(f, f.ty.a.d[ty_head(f.ty, b)], deep, stop) ; say(f, ">") ; return }
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() {
        say(f, "[")
        type_say(f, a, deep, stop)
        if k == K_ARR() { say(f, "; ") ; type_say(f, b, deep, stop) }
        say(f, "]")
    }
    if k == K_PTR() || k == K_SIMD() {
        if k == K_PTR() { say(f, "Ptr<") } else { say(f, "simd<") }
        type_say(f, a, deep, stop)
        if k == K_SIMD() { say(f, ", ") ; type_say(f, b, deep, stop) }
        say(f, ">")
    }
    if open { say(f, ")") }
}

fn type_items(mut f: Front, list: int, how: int, stop: int) {
    mut i = 0
    let n = tl_len(f.ty, list)
    while i < n && f.dg.text.n <= stop {
        if i > 0 { say(f, ", ") }
        type_say(f, tl_at(f.ty, list, i), how, stop)
        i += 1
    }
}

fn type_args(mut f: Front, list: int, how: int, stop: int) {
    if tl_len(f.ty, list) == 0 { return }
    say(f, "<")
    type_items(f, list, how, stop)
    say(f, ">")
}

// T?, T ! E, Name<A, B>
fn type_nominal(mut f: Front, d: int, args: int, how: int, stop: int) {
    let n = tl_len(f.ty, args)
    let tight = how & 1
    let deep = how - tight + 2
    if n == 1 && is_lang(f, d, 1) {
        type_say(f, tl_at(f.ty, args, 0), deep + 1, stop)
        say(f, "?")
        return
    }
    if n == 2 && is_lang(f, d, 2) {
        if tight == 1 { say(f, "(") }
        type_say(f, tl_at(f.ty, args, 0), deep + 1, stop)
        say(f, " !")
        let e = ty_head(f.ty, tl_at(f.ty, args, 1))
        mut plain = false
        if f.ty.kind.d[e] == K_NOM() { plain = is_lang(f, f.ty.a.d[e], 8) }
        if !plain { say(f, " ") ; type_say(f, e, deep, stop) }
        if tight == 1 { say(f, ")") }
        return
    }
    say_name(f, f.de.name.d[d])
    type_args(f, args, deep, stop)
}

// ---- order and choice ---------------------------------------------------------------------------------
fn diag_note(f: Front, d: int) -> bool { return f.dg.code.d[d] >= 1000 }

// Errors of syntax come first, then the others; each group in the order of the text
fn diag_before(f: Front, a: int, b: int) -> bool {
    let ka = f.dg.code.d[a] >= 200
    let kb = f.dg.code.d[b] >= 200
    if ka != kb { return kb }
    if f.dg.at.d[a] != f.dg.at.d[b] { return f.dg.at.d[a] < f.dg.at.d[b] }
    return a < b
}

// Numbers of the errors (notes = false) or notes in the order in which they are shown; there are at most 1,000
fn diag_order(f: Front, notes: bool) -> Ints {
    mut list = ints_new(64)
    for d in irange(0, f.dg.code.n) {
        if diag_note(f, d) != notes { continue }
        mut i = ints_push(list, d)
        while i > 0 {
            if !diag_before(f, d, list.d[i - 1]) { break }
            list.d[i] = list.d[i - 1]
            i -= 1
        }
        list.d[i] = d
    }
    return list
}

// The repairs of a message in the order in which they were given
fn diag_fixes(f: Front, d: int) -> Ints {
    mut back = ints_new(8)
    mut x = f.dg.xfirst.d[d]
    while x >= 0 && back.n < 64 {
        ints_push(back, x)
        x = f.dg.xnext.d[x]
    }
    mut list = ints_new(8)
    while back.n > 0 { ints_push(list, ints_pop(back)) }
    return list
}

// The only certain repair of a message, or -1
fn diag_safe(f: Front, d: int) -> int {
    mut found = 0 - 1
    mut x = f.dg.xfirst.d[d]
    while x >= 0 {
        if f.dg.xsafe.d[x] == 1 {
            if found >= 0 { return 0 - 1 }
            found = x
        }
        x = f.dg.xnext.d[x]
    }
    return found
}

// ---- places ----------------------------------------------------------------------------------------------
// The code as it is shown: E0308, N504
fn put_code(mut o: Bytes, code: int) {
    if code >= 1000 { put(o, 78) ; put_int(o, code - 1000) ; return }
    put(o, 69)
    put(o, 48 + (code / 1000) % 10)
    put(o, 48 + (code / 100) % 10)
    put(o, 48 + (code / 10) % 10)
    put(o, 48 + code % 10)
}

fn put_shown_name(mut o: Bytes, f: Front, name: int, most: int) {
    let s = f.nm.start.d[name]
    shown(o, f.nm.text.d, s, s + f.nm.size.d[name], most, 0)
}

// line:column, with the file in front when it is another one than `file`
// Where the author finds a place: messages speak of his text, not of the one with repairs that was checked
fn place_told(f: Front, at: int) -> int {
    if f.src.was.n == 0 { return at }
    let file = file_of(f, at)
    if file >= f.src.was.n || f.src.was.d[file] == 0 { return at }
    mut p = at - f.src.starts.d[file]
    mut r = f.src.wrows.n - 3
    while r >= 0 {
        if f.src.wrows.d[r] == file {
            let first = f.src.wrows.d[r + 1]
            let count = f.src.wrows.d[r + 2]
            if count >= 0 { p = place_older(f.src.wedits, first, 3 * count, p) } else {
                for a in irange(0, 0 - count) {
                    let e = first + 4 * a
                    let start = f.src.wedits.d[e]
                    if p < start { break }
                    if p < f.src.wedits.d[e + 1] {
                        p = min2(f.src.wedits.d[e + 2] + p - start, f.src.wedits.d[e + 3])
                        break
                    }
                }
            }
        }
        r -= 3
    }
    let pos = f.src.starts.d[f.src.was.d[file]] + p
    if pos > file_end(f, f.src.was.d[file]) { return at }
    return pos
}

fn put_place(mut o: Bytes, f: Front, place: int, near: int) {
    let at = place_told(f, place)
    mut file = near
    if near >= 0 && near < f.src.was.n { if f.src.was.d[near] != 0 { file = f.src.was.d[near] } }
    let own = file_of(f, at)
    if own != file {
        put_shown_name(o, f, f.src.names.d[own], MOST_TEXT())
        put(o, 58)
    }
    put_int(o, line_of(f, at))
    put(o, 58)
    put_int(o, column_of(f, at))
}

// The declaration around a place: its node, and in `outer` the one around that
fn diag_inside(f: Front, at: int, mut outer: Ints) -> int {
    outer.n = 0
    mut best = 0
    mut next = 0
    for n in irange(1, f.ast.k.n) {
        let k = f.ast.k.d[n]
        if k < D_FN() || k > D_BENCH() { continue }
        if f.ast.at.d[n] > at || f.ast.to.d[n] < at { continue }
        let size = f.ast.to.d[n] - f.ast.at.d[n]
        if best == 0 { best = n ; continue }
        if size < f.ast.to.d[best] - f.ast.at.d[best] {
            next = best
            best = n
        } else {
            if next == 0 || size < f.ast.to.d[next] - f.ast.at.d[next] { next = n }
        }
    }
    ints_push(outer, next)
    return best
}

fn type_last_name(f: Front, y: int) -> int {
    if y == 0 { return 0 }
    if f.ast.k.d[y] != Y_NAME() { return 0 }
    let x = f.ast.a.d[y]
    if f.ast.k.d[x] == N_FIELD() { return f.ast.b.d[x] }
    if f.ast.k.d[x] == N_NAME() { return f.ast.a.d[x] }
    return 0
}

// Parser.factor, main, test "name"; nothing outside of declarations
fn put_inside(mut o: Bytes, f: Front, at: int) -> bool {
    mut outer = ints_new(2)
    let n = diag_inside(f, at, outer)
    if n == 0 { return false }
    let k = f.ast.k.d[n]
    if dec_has(f.ast, n, RF_SCRIPT()) { return false }
    if k == D_TEST() || k == D_BENCH() {
        put_word(o, "test bench", k - D_TEST())
        put_str(o, " ")
        put(o, 34)
        put_shown_name(o, f, f.ast.b.d[n], 60)
        put(o, 34)
        return true
    }
    if k == D_IMPL() {
        put_str(o, "impl ")
        put_shown_name(o, f, type_last_name(f, dec(f.ast, n, R_SELF())), 60)
        return true
    }
    let p = outer.d[0]
    if p != 0 {
        let pk = f.ast.k.d[p]
        mut own = 0
        if pk == D_IMPL() { own = type_last_name(f, dec(f.ast, p, R_SELF())) }
        if pk == D_STRUCT() || pk == D_TRAIT() || pk == D_ENUM() { own = f.ast.b.d[p] }
        if own != 0 { put_shown_name(o, f, own, 60) ; put(o, 46) }
    }
    if f.ast.b.d[n] == 0 { return false }
    put_shown_name(o, f, f.ast.b.d[n], 60)
    return true
}

// ---- lines of source ------------------------------------------------------------------------------------------
fn row_end(f: Front, row: int) -> int {
    mut p = f.src.lines.d[row]
    while p < f.src.text.n {
        let c = f.src.text.d[p]
        if c == 10 || (c == 0 && p == file_end(f, file_of(f, f.src.lines.d[row]))) { break }
        p += 1
    }
    if p > f.src.lines.d[row] { if f.src.text.d[p - 1] == 13 { p -= 1 } }
    return p
}

// To the beginning of the character that holds byte p
fn char_start(d: u8_buf, p: int, from: int) -> int {
    mut q = p
    while q > from && (d[q] & 192) == 128 { q -= 1 }
    return q
}

// A line and signs under the part at..to of it. Of a long line only the surroundings
fn put_marked(mut o: Bytes, f: Front, from: int, end_of_it: int, colour: int) {
    let at = place_told(f, from)
    let to = max2(at, place_told(f, end_of_it))
    let row = line_row(f, at)
    let end = row_end(f, row)
    let start = f.src.lines.d[row]
    mut first = start
    if at - start > 100 { first = char_start(f.src.text.d, at - 70, start) }
    mut last = end
    if last - first > 160 { last = char_start(f.src.text.d, max2(first + 140, min2(to, first + 160)), first) }
    mut mark = bytes_new(200)
    let line = line_of(f, at)
    let margin = o.n
    paint(o, colour, 34)
    put_int(o, line)
    put_str(o, " | ")
    paint(o, colour, 0)
    mut blanks = 3
    mut v = line
    while v > 0 { blanks += 1 ; v = v / 10 }
    if margin > 0 { for i in irange(0, blanks) { put(mark, 32) } }
    if first > start { put_str(o, "...") ; put_str(mark, "   ") }
    mut p = first
    mut under = 0
    while p < last {
        let before = o.n
        mut n = char_size(f.src.text.d, p, last)
        mut width = 1
        if n > 1 { width = char_width(char_code(f.src.text.d, p, n)) }
        if n == 0 { n = 1 }
        shown(o, f.src.text.d, p, p + n, 1, 0)
        if n == 1 || o.n - before > 4 { width = o.n - before }
        let inside = p >= at && p < to
        for j in irange(0, width) { if inside { put(mark, 94) ; under += 1 } else { if p < at { put(mark, 32) } } }
        p += n
    }
    if last < end { put_str(o, "...") }
    if under == 0 { put(mark, 94) }
    put(o, 10)
    paint(o, colour, 31)
    put_slice(o, mark.d, 0, mark.n)
    paint(o, colour, 0)
    put(o, 10)
}

// ---- repairs -----------------------------------------------------------------------------------------------------
// The text a repair writes
fn fix_text(mut f: Front, x: int, mut o: Bytes) {
    if f.dg.xnode.d[x] != 0 { format_node(f, f.dg.xnode.d[x], o) ; return }
    put_slice(o, f.dg.text.d, f.dg.xtext.d[x], f.dg.xtextn.d[x])
}

// The lines a repair touches as they are after it; of long lines the part around the change
fn fix_lines(mut f: Front, x: int, mut o: Bytes) {
    let at = f.dg.xat.d[x]
    mut to = f.dg.xto.d[x]
    mut start = f.src.lines.d[line_row(f, at)]
    if at - start > 120 {
        start = char_start(f.src.text.d, at - 80, start)
        put_str(o, "...")
    }
    put_slice(o, f.src.text.d, start, at - start)
    fix_text(f, x, o)
    for i in irange(x + 1, x + 1 + f.dg.xmore.d[x]) {
        // of many lines the first ones are enough
        if o.n > 2000 || f.dg.xat.d[i] < to { break }
        put_slice(o, f.src.text.d, to, f.dg.xat.d[i] - to)
        fix_text(f, i, o)
        to = f.dg.xto.d[i]
    }
    let end = row_end(f, line_row(f, to))
    mut last = end
    if end - to > 120 { last = char_start(f.src.text.d, to + 80, to) }
    if last > to { put_slice(o, f.src.text.d, to, last - to) }
    if last < end { put_str(o, "...") }
}

fn blanks_at(b: Bytes, p: int) -> int {
    mut q = p
    while q < b.n {
        if b.d[q] != 32 && b.d[q] != 9 { break }
        q += 1
    }
    return q - p
}

// The lines of b without their common indentation; at most eight. Several lines stand below each other behind the text `lead`
fn put_lines(mut o: Bytes, b: Bytes, lead: str) {
    mut indent = 1000
    mut p = 0
    while p < b.n {
        let n = blanks_at(b, p)
        if p + n < b.n { if b.d[p + n] != 10 { indent = min2(indent, n) } }
        while p < b.n && b.d[p] != 10 { p += 1 }
        p += 1
    }
    p = 0
    mut left = 8
    while p < b.n && left > 0 {
        mut q = p
        while q < b.n && b.d[q] != 10 { q += 1 }
        mut from = p + min2(indent, blanks_at(b, p))
        if left < 8 || len(lead) > 0 { put(o, 10) ; put_str(o, lead) } else { put(o, 32) }
        shown(o, b.d, from, q, 200, 0)
        p = q + 1
        left -= 1
    }
    if p < b.n { put(o, 10) ; put_str(o, lead) ; put_str(o, "...") }
}

fn has_line_end(b: Bytes) -> bool {
    for i in irange(0, b.n) { if b.d[i] == 10 { return true } }
    return false
}

fn only_blanks(b: Bytes) -> bool {
    for i in irange(0, b.n) { if b.d[i] != 32 && b.d[i] != 9 && b.d[i] != 10 && b.d[i] != 13 { return false } }
    return true
}

// `fix` is certain, `try` is a proposal. Both show the finished lines
fn put_fix(mut f: Front, x: int, colour: int, mut o: Bytes) {
    let change = fix_changes(f, x)
    if !change && f.dg.xtitlen.d[x] == 0 { return }
    put_str(o, "  ")
    paint(o, colour, 32)
    if f.dg.xsafe.d[x] == 1 { put_str(o, "fix") } else { put_str(o, "try") }
    if change { put_str(o, " F") ; ints_push(f.dg.shown, x) ; put_int(o, f.dg.shown.n) }
    put(o, 58)
    paint(o, colour, 0)
    if f.dg.xtitlen.d[x] > 0 {
        put(o, 32)
        shown(o, f.dg.text.d, f.dg.xtitle.d[x], f.dg.xtitle.d[x] + f.dg.xtitlen.d[x], MOST_TEXT(), 0)
        if change { put_str(o, ":") }
    }
    if change {
        mut b = bytes_new(200)
        fix_lines(f, x, b)
        if only_blanks(b) { put_str(o, " remove this line") } else {
            if has_line_end(b) { put_lines(o, b, "       ") } else { put_lines(o, b, "") }
        }
    }
    if f.dg.xthenn.d[x] > 0 {
        put(o, 10)
        put_str(o, "       then: ")
        shown(o, f.dg.text.d, f.dg.xthen.d[x], f.dg.xthen.d[x] + f.dg.xthenn.d[x], MOST_TEXT(), 0)
    }
    put(o, 10)
}

// Does this repair write anything?
fn fix_changes(f: Front, x: int) -> bool { return f.dg.xmore.d[x] > 0 || f.dg.xtextn.d[x] > 0 || f.dg.xnode.d[x] != 0 || f.dg.xto.d[x] > f.dg.xat.d[x] }

// ---- messages as text ----------------------------------------------------------------------------------------------
fn paint(mut o: Bytes, colour: int, what: int) {
    if colour == 0 { return }
    put(o, 27) ; put(o, 91) ; put_int(o, what) ; put(o, 109)
}

fn diags_text(mut f: Front, mut o: Bytes) { diags_show(f, 0, o) }
fn diags_colour(mut f: Front, mut o: Bytes) { diags_show(f, 1, o) }

// The errors that are shown: ten, and beside them those with a certain repair, which cost nobody a thought (spec 8.1)
fn diag_picks(f: Front, errors: Ints) -> Ints {
    mut list = ints_new(16)
    mut open = 0
    for i in irange(0, errors.n) {
        let sure = diag_safe(f, errors.d[i]) >= 0
        if !sure { open += 1 }
        if (sure && list.n < 50) || (!sure && open <= MOST_SHOWN()) { ints_push(list, errors.d[i]) }
    }
    return list
}

fn diags_show(mut f: Front, colour: int, mut o: Bytes) {
    say_end(f)
    f.dg.shown.n = 0
    let errors = diag_order(f, false)
    let picks = diag_picks(f, errors)
    for i in irange(0, picks.n) { diag_show(f, picks.d[i], colour, o) }
    if errors.n > picks.n {
        put_str(o, "and ")
        put_int(o, errors.n - picks.n)
        put_str(o, " more errors")
        put(o, 10)
    }
    notes_show(f, colour, o)
}

// A reason that names a relative: "near: signature"
fn why_near(f: Front, w: int) -> bool {
    let s = f.dg.wmsg.d[w]
    if f.dg.wmsgn.d[w] < 6 { return false }
    return f.dg.text.d[s] == 110 && f.dg.text.d[s + 1] == 101 && f.dg.text.d[s + 2] == 97 && f.dg.text.d[s + 3] == 114 && f.dg.text.d[s + 4] == 58
}

fn diag_show(mut f: Front, d: int, colour: int, mut o: Bytes) {
    let at = f.dg.at.d[d]
    let file = file_of(f, at)
    paint(o, colour, 31)
    if diag_note(f, d) { put_str(o, "note[") } else { put_str(o, "error[") }
    put_code(o, f.dg.code.d[d])
    put_str(o, "]")
    paint(o, colour, 0)
    put_str(o, ": ")
    paint(o, colour, 1)
    shown(o, f.dg.text.d, f.dg.msg.d[d], f.dg.msg.d[d] + f.dg.msgn.d[d], MOST_TEXT(), 0)
    paint(o, colour, 0)
    put(o, 10)
    put_str(o, "  --> ")
    put_place(o, f, at, 0 - 1)
    mut inside = bytes_new(80)
    if put_inside(inside, f, at) { put_str(o, " in ") ; put_slice(o, inside.d, 0, inside.n) }
    put(o, 10)
    put_marked(o, f, at, f.dg.to.d[d], colour)
    diag_types(f, d, o)
    mut w = f.dg.wfirst.d[d]
    mut left = 8
    while w >= 0 && left > 0 {
        put_str(o, "  ")
        let same = f.dg.wat.d[w] == at
        if !same { put_place(o, f, f.dg.wat.d[w], file) ; put_str(o, " ") }
        shown(o, f.dg.text.d, f.dg.wmsg.d[w], f.dg.wmsg.d[w] + f.dg.wmsgn.d[w], MOST_TEXT(), 0)
        put(o, 10)
        w = f.dg.wnext.d[w]
        left -= 1
    }
    let fixes = diag_fixes(f, d)
    for i in irange(0, min2(fixes.n, 4)) { put_fix(f, fixes.d[i], colour, o) }
}

// The wanted type and the type that was found. Two types with the same text are told apart by their files
fn diag_types(mut f: Front, d: int, mut o: Bytes) {
    let want = f.dg.want.d[d]
    let got = f.dg.got.d[d]
    if want == 0 && got == 0 { return }
    put_str(o, "  ")
    if want != 0 { put_str(o, "wanted `") ; type_text(f, want, o) ; put(o, 96) ; if got != 0 { put_str(o, ", ") } }
    if got != 0 { put_str(o, "found `") ; type_text(f, got, o) ; put(o, 96) }
    if want != 0 && got != 0 { if types_same_text(f, want, got) { put_type_file(o, f, want) ; put_str(o, " and") ; put_type_file(o, f, got) } }
    put(o, 10)
}

fn types_same_text(mut f: Front, a: int, b: int) -> bool {
    mut x = bytes_new(64)
    mut y = bytes_new(64)
    type_text(f, a, x)
    type_text(f, b, y)
    if x.n != y.n { return false }
    for i in irange(0, x.n) { if x.d[i] != y.d[i] { return false } }
    return true
}

fn put_type_file(mut o: Bytes, f: Front, ty: int) {
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] != K_NOM() { return }
    let n = f.de.node.d[f.ty.a.d[t]]
    if n == 0 { return }
    put_str(o, " from ")
    put_place(o, f, f.ast.at.d[n], 0 - 1)
}

// ---- notes ------------------------------------------------------------------------------------------------------------
fn same_message(f: Front, a: int, b: int) -> bool {
    if f.dg.code.d[a] != f.dg.code.d[b] || f.dg.msgn.d[a] != f.dg.msgn.d[b] { return false }
    let s = f.dg.msg.d[a]
    let t = f.dg.msg.d[b]
    for i in irange(0, f.dg.msgn.d[a]) { if f.dg.text.d[s + i] != f.dg.text.d[t + i] { return false } }
    return true
}

// Notes with the same text are one line with all their places
fn notes_show(mut f: Front, colour: int, mut o: Bytes) {
    mut list = diag_order(f, true)
    mut lines = 0
    mut hidden = 0
    for i in irange(0, list.n) {
        let d = list.d[i]
        if d < 0 { continue }
        if lines == MOST_SHOWN() { hidden += 1 ; continue }
        lines += 1
        paint(o, colour, 34)
        put_str(o, "note[")
        put_code(o, f.dg.code.d[d])
        put_str(o, "]")
        paint(o, colour, 0)
        put_str(o, ": ")
        shown(o, f.dg.text.d, f.dg.msg.d[d], f.dg.msg.d[d] + f.dg.msgn.d[d], MOST_TEXT(), 0)
        put_str(o, " (")
        mut places = 0
        mut file = 0 - 1
        for j in irange(i, list.n) {
            let e = list.d[j]
            if e < 0 { continue }
            if e != d { if !same_message(f, d, e) { continue } }
            places += 1
            list.d[j] = 0 - 1
            if places > 5 { continue }
            if places > 1 { put_str(o, ", ") }
            put_place(o, f, f.dg.at.d[e], file)
            file = file_of(f, f.dg.at.d[e])
        }
        if places > 5 { put_str(o, " and ") ; put_int(o, places - 5) ; put_str(o, " more") }
        put_str(o, ")")
        put(o, 10)
    }
    if hidden > 0 { put_str(o, "and ") ; put_int(o, hidden) ; put_str(o, " more notes") ; put(o, 10) }
}

// ---- messages as data -----------------------------------------------------------------------------------------------------
fn j_shown(mut o: Bytes, d: u8_buf, at: int, to: int, most: int) {
    mut b = bytes_new(to - at + 16)
    shown(b, d, at, to, most, 1)
    j_all(o, b)
}

fn diags_json(mut f: Front, mut o: Bytes) {
    say_end(f)
    f.dg.shown.n = 0
    j_arr(o)
    let errors = diag_order(f, false)
    let picks = diag_picks(f, errors)
    let n = picks.n
    for i in irange(0, n) {
        mut more = 0
        if i == n - 1 { more = errors.n - n }
        diag_json(f, picks.d[i], more, o)
    }
    let notes = diag_order(f, true)
    let m = min2(notes.n, MOST_SHOWN())
    for i2 in irange(0, m) {
        mut more2 = 0
        if i2 == m - 1 { more2 = notes.n - m }
        diag_json(f, notes.d[i2], more2, o)
    }
    j_shut(o)
}

// The exact bytes at..to: a program writes them into a file. What nobody can see is written as a number
fn j_exact(mut o: Bytes, d: u8_buf, at: int, to: int) {
    j_sep(o)
    put(o, 34)
    mut p = at
    while p < to {
        let n = char_size(d, p, to)
        if n > 1 {
            let c = char_code(d, p, n)
            if char_hidden(c) { j_unicode(o, c) } else { put_slice(o, d, p, n) }
            p += n
        } else {
            if d[p] >= 32 && d[p] != 34 && d[p] != 92 && d[p] < 127 { put(o, d[p]) } else { j_special(o, d, p, to) }
            p += 1
        }
    }
    put(o, 34)
}

fn j_place(mut o: Bytes, f: Front, key: str, at: int, file: int) {
    j_key(o, key)
    mut b = bytes_new(64)
    put_place(b, f, at, file)
    j_all(o, b)
}

fn diag_json(mut f: Front, d: int, more: int, mut o: Bytes) {
    let at = f.dg.at.d[d]
    let file = file_of(f, at)
    j_obj(o)
    mut b = bytes_new(64)
    put_code(b, f.dg.code.d[d])
    j_key(o, "code")
    j_all(o, b)
    j_place(o, f, "at", at, 0 - 1)
    b.n = 0
    if put_inside(b, f, at) { j_key(o, "in") ; j_all(o, b) }
    j_key(o, "msg")
    j_shown(o, f.dg.text.d, f.dg.msg.d[d], f.dg.msg.d[d] + f.dg.msgn.d[d], MOST_TEXT())
    let want = f.dg.want.d[d]
    let got = f.dg.got.d[d]
    mut same = false
    if want != 0 && got != 0 { same = types_same_text(f, want, got) }
    if want != 0 { j_key(o, "want") ; j_type(o, f, want, same) }
    if got != 0 { j_key(o, "got") ; j_type(o, f, got, same) }
    diag_json_why(f, d, false, o)
    diag_json_why(f, d, true, o)
    let fixes = diag_fixes(f, d)
    if fixes.n > 0 {
        j_key(o, "fix")
        j_arr(o)
        for i in irange(0, min2(fixes.n, 8)) { fix_json(f, fixes.d[i], file, o) }
        j_shut(o)
    }
    if more > 0 { j_kint(o, "more", more) }
    j_end(o)
}

fn j_type(mut o: Bytes, mut f: Front, ty: int, place: bool) {
    mut b = bytes_new(64)
    type_text(f, ty, b)
    if place { put_type_file(b, f, ty) }
    j_all(o, b)
}

// The reasons, or the relatives among them (near = true) without the word in front
fn diag_json_why(mut f: Front, d: int, near: bool, mut o: Bytes) {
    mut open = false
    mut w = f.dg.wfirst.d[d]
    mut left = 8
    while w >= 0 && left > 0 {
        if why_near(f, w) == near {
            if !open {
                if near { j_key(o, "near") } else { j_key(o, "why") }
                j_arr(o)
                open = true
            }
            mut b = bytes_new(100)
            mut from = f.dg.wmsg.d[w]
            let to = from + f.dg.wmsgn.d[w]
            if near { from += 6 }
            if !near && f.dg.wat.d[w] != f.dg.at.d[d] { put_place(b, f, f.dg.wat.d[w], file_of(f, f.dg.at.d[d])) ; put(b, 32) }
            shown(b, f.dg.text.d, from, to, MOST_TEXT(), 0)
            j_all(o, b)
            left -= 1
        }
        w = f.dg.wnext.d[w]
    }
    if open { j_shut(o) }
}

// at and to: the place to replace; new: what to write there; line: the finished lines
fn fix_json(mut f: Front, x: int, file: int, mut o: Bytes) {
    if !fix_changes(f, x) && f.dg.xtitlen.d[x] == 0 { return }
    j_obj(o)
    if fix_changes(f, x) {
        ints_push(f.dg.shown, x)
        j_key(o, "id")
        put(o, 34) ; put(o, 70) ; put_int(o, f.dg.shown.n) ; put(o, 34)
    }
    j_key(o, "safe")
    j_bool(o, f.dg.xsafe.d[x] == 1)
    if f.dg.xtitlen.d[x] > 0 {
        j_key(o, "title")
        j_shown(o, f.dg.text.d, f.dg.xtitle.d[x], f.dg.xtitle.d[x] + f.dg.xtitlen.d[x], MOST_TEXT())
    }
    if f.dg.xthenn.d[x] > 0 {
        j_key(o, "then")
        j_shown(o, f.dg.text.d, f.dg.xthen.d[x], f.dg.xthen.d[x] + f.dg.xthenn.d[x], MOST_TEXT())
    }
    if !fix_changes(f, x) { j_end(o) ; return }
    j_place(o, f, "at", f.dg.xat.d[x], file)
    if f.dg.xto.d[x] > f.dg.xat.d[x] { j_place(o, f, "to", f.dg.xto.d[x], file) }
    mut b = bytes_new(100)
    fix_text(f, x, b)
    if b.n <= 4000 { j_key(o, "new") ; j_exact(o, b.d, 0, b.n) }
    if f.dg.xmore.d[x] > 0 { fix_json_also(f, x, file, o) }
    b.n = 0
    fix_lines(f, x, b)
    j_key(o, "line")
    j_shown(o, b.d, blanks_at(b, 0), b.n, 1000)
    j_end(o)
}

// The other places of the same repair, at most 50 of them
fn fix_json_also(mut f: Front, x: int, file: int, mut o: Bytes) {
    j_key(o, "also")
    j_arr(o)
    for i in irange(x + 1, x + 1 + min2(f.dg.xmore.d[x], 50)) {
        j_obj(o)
        j_place(o, f, "at", f.dg.xat.d[i], file)
        if f.dg.xto.d[i] > f.dg.xat.d[i] { j_place(o, f, "to", f.dg.xto.d[i], file) }
        mut b = bytes_new(100)
        fix_text(f, i, b)
        j_key(o, "new")
        j_exact(o, b.d, 0, min2(b.n, 4000))
        j_end(o)
    }
    j_shut(o)
}

// ---- repairs in the source --------------------------------------------------------------------------------------------------------
// Is edit a written before edit b? What is put in comes in front of what is replaced there; the outer one of two that begin together
// comes first, and so do the words that begin the outer one of two forms, which was read later
fn edit_before(f: Front, a: int, b: int) -> bool {
    let at = f.dg.xat.d[a]
    if at != f.dg.xat.d[b] { return at < f.dg.xat.d[b] }
    let ins = f.dg.xto.d[a] == at
    if ins != (f.dg.xto.d[b] == at) { return ins }
    if !ins && f.dg.xto.d[a] != f.dg.xto.d[b] { return f.dg.xto.d[a] > f.dg.xto.d[b] }
    let opens = f.dg.xmore.d[a] > 0
    if opens && f.dg.xmore.d[b] > 0 { return a > b }
    if opens != (f.dg.xmore.d[b] > 0) { return !opens }
    return a < b
}

// only_safe = 1: the certain repairs, one for each message that has exactly one; 0: the first repair of every message.
// Of two repairs that touch the same text the outer one is written; the other comes back when the new text is read
fn fixes_apply(mut f: Front, file: int, only_safe: int, mut o: Bytes) -> int {
    say_end(f)
    mut list = ints_new(64)
    for d in irange(0, f.dg.code.n) {
        mut x = diag_safe(f, d)
        if x < 0 && only_safe == 0 {
            let all = diag_fixes(f, d)
            if all.n > 0 { x = all.d[0] }
        }
        if x >= 0 { edit_add(f, file, x, list) }
    }
    return fixes_write(f, file, list, o)
}

fn fixes_take(mut f: Front, file: int, picks: Ints, mut o: Bytes) -> int {
    say_end(f)
    mut list = ints_new(8)
    for i in irange(0, picks.n) { if picks.d[i] > 0 && picks.d[i] <= f.dg.shown.n { edit_add(f, file, f.dg.shown.d[picks.d[i] - 1], list) } }
    return fixes_write(f, file, list, o)
}

// Puts all edits of repair x into the list when it changes something in this file
fn edit_add(f: Front, file: int, x: int, mut list: Ints) {
    if f.dg.xat.d[x] < f.src.starts.d[file] || f.dg.xto.d[x] > file_end(f, file) || !fix_changes(f, x) { return }
    for i in irange(x, x + 1 + f.dg.xmore.d[x]) { ints_push(list, i) }
}

// The edits in the order of the text. They come in a few runs that are in order already
fn edits_sort(f: Front, mut list: Ints) {
    let n = list.n
    while true {
        mut i = 0
        mut runs = 0
        while i < n {
            let mid = edits_run(f, list, i, n)
            let end = edits_run(f, list, mid, n)
            if i == 0 && mid == n { return }
            mut a = i
            mut b = mid
            while a < mid || b < end {
                mut left = b >= end
                if a < mid && b < end { left = !edit_before(f, list.d[b], list.d[a]) }
                if left { ints_push(list, list.d[a]) ; a += 1 } else { ints_push(list, list.d[b]) ; b += 1 }
            }
            i = end
            runs += 1
        }
        for j in irange(0, n) { list.d[j] = list.d[n + j] }
        list.n = n
        if runs < 2 { return }
    }
}

fn edits_run(f: Front, list: Ints, i: int, n: int) -> int {
    if i >= n { return n }
    mut j = i + 1
    while j < n {
        if edit_before(f, list.d[j], list.d[j - 1]) { return j }
        j += 1
    }
    return n
}

fn edit_head(f: Front, x: int) -> int { return x + min2(f.dg.xmore.d[x], 0) }

// Leaves out repairs that touch the text of others, always with all their edits
fn edits_apart(f: Front, mut list: Ints) {
    mut dead = ints_new(f.dg.xat.n + 1)
    ints_fill(dead, f.dg.xat.n, 0)
    mut rounds = 0
    mut again = true
    while again {
        again = false
        rounds += 1
        mut p = 0
        for i in irange(0, list.n) {
            let e = list.d[i]
            let head = edit_head(f, e)
            if dead.d[head] == 1 { continue }
            // after many rounds only simple repairs stay
            if f.dg.xat.d[e] < p || (rounds > 40 && f.dg.xmore.d[head] > 0) { dead.d[head] = 1 ; again = true ; continue }
            p = f.dg.xto.d[e]
        }
    }
    mut n = 0
    for j in irange(0, list.n) {
        if dead.d[edit_head(f, list.d[j])] == 1 { continue }
        list.d[n] = list.d[j]
        n += 1
    }
    list.n = n
}

fn fixes_write(mut f: Front, file: int, mut list: Ints, mut o: Bytes) -> int {
    edits_sort(f, list)
    edits_apart(f, list)
    let start = f.src.starts.d[file]
    let end = file_end(f, file)
    f.dg.edits.n = 0
    mut p = start
    mut count = 0
    for j in irange(0, list.n) {
        let e = list.d[j]
        put_slice(o, f.src.text.d, p, f.dg.xat.d[e] - p)
        let before = o.n
        fix_text(f, e, o)
        p = f.dg.xto.d[e]
        ints_push(f.dg.edits, f.dg.xat.d[e] - start)
        ints_push(f.dg.edits, p - start)
        ints_push(f.dg.edits, o.n - before)
        count += 1
    }
    put_slice(o, f.src.text.d, p, end - p)
    return count
}

// A place in the new text (offset in the file) as the place in the older one. edits: triples start, end in the older text, size of the new part
fn place_before(edits: Ints, at: int) -> int { return place_older(edits, 0, edits.n, at) }

// The same with the n numbers from `first` on
fn place_older(edits: Ints, first: int, n: int, at: int) -> int {
    mut shift = 0
    mut i = first
    while i + 2 < first + n {
        let from = edits.d[i]
        let to = edits.d[i + 1]
        let size = edits.d[i + 2]
        if at < from + shift { return at - shift }
        if at < from + shift + size { return min2(from + (at - from - shift), to) }
        shift += size - (to - from)
        i += 3
    }
    return at - shift
}
