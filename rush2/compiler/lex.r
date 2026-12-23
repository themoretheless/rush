// Text to tokens. One pass over the bytes; the table `cls` gives the class of each byte.
//   0 other, 1 letter or _, 2 digit, 3 blank, 4 line end

// stack: end of the file, then for every f-text around: 1 or 3 quotes, brackets open inside of its braces (a brace counts 65537)
struct Lexer { cls: u8_buf, kw: Ints, stack: Ints, num: Ints }

fn lexer_new(mut f: Front) -> Lexer {
    mut x = Lexer { cls: u8_buf(256), kw: ints_new(64), stack: ints_new(16), num: ints_new(4) }
    for i in irange(0, 26) {
        x.cls[65 + i] = 1
        x.cls[97 + i] = 1
    }
    x.cls[95] = 1
    for i in irange(0, 10) { x.cls[48 + i] = 2 }
    x.cls[32] = 3
    x.cls[9] = 3
    x.cls[13] = 3
    x.cls[10] = 4
    // The hard keywords get the first names, in the order of their token kinds
    let first = name_of_str(f.nm, "fn")
    ints_push(x.kw, first)
    name_of_str(f.nm, "let") ; name_of_str(f.nm, "mut") ; name_of_str(f.nm, "const") ; name_of_str(f.nm, "static")
    name_of_str(f.nm, "struct") ; name_of_str(f.nm, "enum") ; name_of_str(f.nm, "trait") ; name_of_str(f.nm, "impl")
    name_of_str(f.nm, "if") ; name_of_str(f.nm, "else") ; name_of_str(f.nm, "match") ; name_of_str(f.nm, "for")
    name_of_str(f.nm, "in") ; name_of_str(f.nm, "while") ; name_of_str(f.nm, "loop") ; name_of_str(f.nm, "break")
    name_of_str(f.nm, "continue") ; name_of_str(f.nm, "return") ; name_of_str(f.nm, "true") ; name_of_str(f.nm, "false")
    name_of_str(f.nm, "None") ; name_of_str(f.nm, "self") ; name_of_str(f.nm, "Self") ; name_of_str(f.nm, "pub")
    name_of_str(f.nm, "as") ; name_of_str(f.nm, "is") ; name_of_str(f.nm, "defer")      // `None` and `defer` are names: NM_NOTHING, NM_DEFER
    return x
}

// Adds a file; the text ends with a zero byte that belongs to no line. Notes where the lines begin and
// refuses bytes that a reader could not see or would see in another order
fn file_add(mut f: Front, name: int, text: Bytes) -> int {
    let start = f.src.text.n
    let id = ints_push(f.src.starts, start)
    ints_push(f.src.names, name)
    ints_push(f.src.ft, 0)
    ints_push(f.src.lf, f.src.lines.n)
    ints_push(f.src.lines, start)
    put_slice(f.src.text, text.d, 0, text.n)
    put(f.src.text, 0)
    let end = f.src.text.n - 1
    mut p = start
    while p < end {
        let c = f.src.text.d[p]
        p += 1
        if c >= 32 && c < 127 { continue }
        if c == 10 { ints_push(f.src.lines, p) ; continue }
        if c == 9 || c == 13 { continue }
        p = hidden_byte(f, p - 1, end)
    }
    return id
}

// A byte outside of printable ASCII at p; returns the position behind its character
fn hidden_byte(mut f: Front, p: int, end: int) -> int {
    mut size = ints_new(2)
    let c = utf8_at(f.src.text.d, p, size)
    let n = size.d[0]
    if c < 0 {
        let d = err(f, 107, p, p + 1)
        say(f, "source is UTF-8, and this byte is not: ")
        put_hex(f.dg.text, f.src.text.d[p], 2)
        why(f, d, p)
        say(f, "bytes stand in b-text as an escape with x and two digits")
        return p + 1
    }
    let turns = (c >= 8234 && c <= 8238) || (c >= 8294 && c <= 8297) || c == 8206 || c == 8207 || c == 1564
    if c < 32 || c == 127 || turns {
        let d = err(f, 108, p, p + n)
        if turns { say(f, "this character changes the direction of the text that a reader sees") } else { say(f, "a control character stands in the source") }
        fix(f, d, p, p + n, 0)
        put(f.dg.text, 92) ; put(f.dg.text, 117) ; put(f.dg.text, 123)
        put_hex(f.dg.text, c, 4)
        put(f.dg.text, 125)
    }
    return p + n
}

fn file_end(f: Front, file: int) -> int {
    if file + 1 < f.src.starts.n { return f.src.starts.d[file + 1] - 1 }
    return f.src.text.n - 1
}

fn tok(mut f: Front, kind: int, at: int, to: int, value: int, line: int) -> int {
    ints_push(f.src.tk, kind)
    ints_push(f.src.ts, at)
    ints_push(f.src.te, to)
    ints_push(f.src.tv, value)
    return ints_push(f.src.tnl, line)
}

fn lit_begin(mut f: Front) -> int {
    ints_push(f.src.ln, 0)
    return ints_push(f.src.ls, f.src.lits.n)
}
fn lit_end(mut f: Front, lit: int) { f.src.ln.d[lit] = f.src.lits.n - f.src.ls.d[lit] }

fn put_utf8(mut o: Bytes, c: int) {
    if c < 128 { put(o, c) ; return }
    if c < 2048 { put(o, 192 + (c >> 6)) ; put(o, 128 + (c & 63)) ; return }
    if c < 65536 { put(o, 224 + (c >> 12)) ; put(o, 128 + ((c >> 6) & 63)) ; put(o, 128 + (c & 63)) ; return }
    put(o, 240 + (c >> 18)) ; put(o, 128 + ((c >> 12) & 63)) ; put(o, 128 + ((c >> 6) & 63)) ; put(o, 128 + (c & 63))
}

fn digit_value(c: int) -> int {
    if c >= 48 && c <= 57 { return c - 48 }
    if c >= 97 && c <= 122 { return c - 87 }
    if c >= 65 && c <= 90 { return c - 55 }
    return 99
}

// Code point at p; the number of bytes goes to size. A byte that is not valid UTF-8 gives -1 and size 1
fn utf8_at(d: u8_buf, p: int, mut size: Ints) -> int {
    let a = d[p]
    size.n = 0
    if a < 128 { ints_push(size, 1) ; return a }
    let b = d[p + 1]
    if a >= 194 && a < 224 && (b & 192) == 128 { ints_push(size, 2) ; return ((a & 31) << 6) + (b & 63) }
    let c = d[p + 2]
    if a >= 224 && a < 240 && (b & 192) == 128 && (c & 192) == 128 {
        let v = ((a & 15) << 12) + ((b & 63) << 6) + (c & 63)
        if v >= 2048 && (v < 55296 || v > 57343) { ints_push(size, 3) ; return v }
    }
    if a >= 240 && a < 245 && (b & 192) == 128 && (c & 192) == 128 && (d[p + 3] & 192) == 128 {
        let v = ((a & 7) << 18) + ((b & 63) << 12) + ((c & 63) << 6) + (d[p + 3] & 63)
        if v >= 65536 && v < 1114112 { ints_push(size, 4) ; return v }
    }
    ints_push(size, 1)
    return 0 - 1
}

// An escape: p stands behind the backslash. Appends the character to the literals, returns the position behind the escape.
// Text goes up to x7f, so that it always is UTF-8; `bytes` = b-text, which takes every byte
fn lex_escape(mut f: Front, p: int, bytes: bool) -> int {
    let c = f.src.text.d[p]
    if c == 110 { put(f.src.lits, 10) ; return p + 1 }
    if c == 116 { put(f.src.lits, 9) ; return p + 1 }
    if c == 114 { put(f.src.lits, 13) ; return p + 1 }
    if c == 48 { put(f.src.lits, 0) ; return p + 1 }
    if c == 101 { put(f.src.lits, 27) ; return p + 1 }
    if c == 92 || c == 34 || c == 39 || c == 123 || c == 125 { put(f.src.lits, c) ; return p + 1 }
    if c == 120 {
        let h = digit_value(f.src.text.d[p + 1])
        let l = digit_value(f.src.text.d[p + 2])
        if h < 16 && l < 16 {
            if h < 8 || bytes { put(f.src.lits, h * 16 + l) ; return p + 3 }
            let d = err(f, 104, p - 1, p + 3)
            say(f, "in text x goes up to 7f, because text is UTF-8")
            why(f, d, p - 1)
            say(f, "bytes stand in b-text; the character with this number is written with u")
            fix(f, d, p, p + 3, 0)
            put(f.dg.text, 117) ; put(f.dg.text, 123)
            put_hex(f.dg.text, h * 16 + l, 2)
            put(f.dg.text, 125)
            put_utf8(f.src.lits, h * 16 + l)
            return p + 3
        }
    }
    if c == 117 {
        mut v = 0
        mut q = p + 1
        if f.src.text.d[q] == 123 {
            q += 1
            while digit_value(f.src.text.d[q]) < 16 && v < 1114112 {
                v = v * 16 + digit_value(f.src.text.d[q])
                q += 1
            }
            if f.src.text.d[q] == 125 && v < 1114112 { put_utf8(f.src.lits, v) ; return q + 1 }
        } else {
            while q < p + 5 && digit_value(f.src.text.d[q]) < 16 {
                v = v * 16 + digit_value(f.src.text.d[q])
                q += 1
            }
            if q == p + 5 { put_utf8(f.src.lits, v) ; return q }
        }
    }
    if c == 10 {
        mut q = p + 1
        while f.src.text.d[q] == 32 || f.src.text.d[q] == 9 { q += 1 }
        return q
    }
    let d = err(f, 104, p - 1, p + 1)
    say(f, "this escape does not exist")
    why(f, d, p - 1)
    say(f, "after a backslash stand n t r 0 e, a quote, a brace, a backslash, x and two digits, or u{HEX}")
    fix(f, d, p - 1, p, 0)
    put(f.dg.text, 92) ; put(f.dg.text, 92)
    put(f.src.lits, 92)
    return p
}

fn too_long(mut f: Front, at: int, to: int, what: str, limit: int) {
    err(f, 109, at, to)
    say(f, what)
    say(f, " has at most ")
    say_int(f, limit)
    say(f, " characters")
}

// Numbers: p is the first digit. Returns the position behind the number
fn lex_number(mut f: Front, mut x: Lexer, at: int, line: int) -> int {
    mut p = at
    mut base = 10
    if f.src.text.d[p] == 48 {
        let c = f.src.text.d[p + 1]
        if c == 120 || c == 88 { base = 16 }
        if c == 98 || c == 66 { base = 2 }
        if c == 111 || c == 79 { base = 8 }
        if base != 10 { p += 2 }
    }
    mut v = 0
    mut big = false
    mut over = false
    mut count = 0
    while true {
        let c = f.src.text.d[p]
        if c != 95 {
            let g = digit_value(c)
            if g >= base { break }
            // 1844674407370955161 = (2^64 - 1) / 10; compared without the sign
            if base == 10 {
                if v < 0 || v > 1844674407370955161 || (v == 1844674407370955161 && g > 5) { over = true }
            } else {
                if (v >> 60) != 0 && base == 16 { over = true }
                if (v >> 63) != 0 && base == 2 { over = true }
                if (v >> 61) != 0 && base == 8 { over = true }
            }
            v = v * base + g
            if v < 0 { big = true }
            count += 1
        }
        p += 1
    }
    if p - at > 1000 { too_long(f, at, p, "a number", 1000) ; tok(f, TK_INT(), at, p, 0, line) ; return p }
    let c = f.src.text.d[p]
    mut real = false
    if base == 10 {
        if c == 46 && x.cls[f.src.text.d[p + 1]] == 2 {
            real = true
            p += 1
            while x.cls[f.src.text.d[p]] == 2 || f.src.text.d[p] == 95 { p += 1 }
        } else {
            // 1. at the end of a number, as in C: only when no name, dot or digit follows
            if c == 46 && x.cls[f.src.text.d[p + 1]] != 1 && f.src.text.d[p + 1] != 46 {
                real = true
                p += 1
            }
        }
        if f.src.text.d[p] == 101 || f.src.text.d[p] == 69 {
            mut q = p + 1
            if f.src.text.d[q] == 43 || f.src.text.d[q] == 45 { q += 1 }
            if x.cls[f.src.text.d[q]] == 2 {
                real = true
                while x.cls[f.src.text.d[q]] == 2 { q += 1 }
                p = q
            }
        }
    }
    if real && p - at > 1000 { too_long(f, at, p, "a number", 1000) ; tok(f, TK_INT(), at, p, 0, line) ; return p }
    if real {
        dec_float(f.src.text.d, at, p, x.num)
        let i = ints_push(f.src.fl, x.num.d[0])
        ints_push(f.src.fl, x.num.d[1])
        tok(f, TK_FLOAT(), at, p, i / 2, line)
    } else {
        if over || count == 0 {
            err(f, 105, at, p)
            if count == 0 { say(f, "digits are missing") } else { say(f, "this number does not fit into 64 bits") }
        }
        if big { tok(f, TK_BIG(), at, p, v, line) } else { tok(f, TK_INT(), at, p, v, line) }
    }
    if x.cls[f.src.text.d[p]] == 1 {
        let s = p
        while x.cls[f.src.text.d[p]] == 1 || x.cls[f.src.text.d[p]] == 2 { p += 1 }
        tok(f, TK_SUFFIX(), s, p, name_of(f.nm, f.src.text.d, s, p - s), 0)
    }
    return p
}

// Removes the indentation of the closing quotes from a literal of several lines and the line end after the opening ones
fn dedent(mut f: Front, lit: int, from: int, indent: int) {
    mut r = from
    mut w = from
    if f.src.lits.d[r] == 10 { r += 1 }
    mut start = true
    while r < f.src.lits.n {
        if start {
            mut k = 0
            while k < indent && r < f.src.lits.n && (f.src.lits.d[r] == 32 || f.src.lits.d[r] == 9) {
                r += 1
                k += 1
            }
            start = false
            if r >= f.src.lits.n { break }
        }
        let c = f.src.lits.d[r]
        f.src.lits.d[w] = c
        w += 1
        r += 1
        if c == 10 { start = true }
    }
    f.src.lits.n = w
}

// A text literal: p stands behind the opening quote. mode: 1 = values in braces (f"), 2 = raw. quotes: 1 or 3, q = the quote.
// 4 = bytes. For mode 1 the function stops at { and at the end; the caller continues. Returns the position; the end is marked in x.num
fn lex_text(mut f: Front, mut x: Lexer, from: int, mode: int, quotes: int, q: int) -> int {
    mut p = from
    x.num.n = 0
    while true {
        let c = f.src.text.d[p]
        if c == q {
            if quotes == 1 { ints_push(x.num, 1) ; return p + 1 }
            if f.src.text.d[p + 1] == q && f.src.text.d[p + 2] == q { ints_push(x.num, 1) ; return p + 3 }
        }
        if c == 0 && p >= x.stack.d[0] { ints_push(x.num, 2) ; return p }
        if c == 10 && quotes == 1 { ints_push(x.num, 2) ; return p }
        if c == 92 && mode != 2 {
            p = lex_escape(f, p + 1, mode == 4)
        } else {
            if mode == 1 && (c == 123 || c == 125) {
                if f.src.text.d[p + 1] == c {
                    put(f.src.lits, c)
                    p += 2
                    continue
                }
                if c == 123 { ints_push(x.num, 3) ; return p }
                let d = err(f, 106, p, p + 1)
                say(f, "a closing brace inside f-text is written twice")
                fix(f, d, p, p + 1, 1)
                put(f.dg.text, 125) ; put(f.dg.text, 125)
            }
            put(f.src.lits, c)
            p += 1
        }
    }
    return p
}

// Does a text that reaches the end of its line at p go on below, as other languages allow? Its closing quote is the next one, and behind
// it stands the end of the line or something that follows a value. The position behind that quote, or 0
fn lex_long(f: Front, x: Lexer, at: int) -> int {
    mut p = at
    let end = x.stack.d[0]
    while p < end && f.src.text.d[p] != 34 { if f.src.text.d[p] == 92 { p += 1 } ; p += 1 }
    if p >= end { return 0 }
    p += 1
    mut q = p
    while f.src.text.d[q] == 32 || f.src.text.d[q] == 13 { q += 1 }
    let c = f.src.text.d[q]
    if c == 10 || c == 59 || c == 44 || c == 46 || c == 41 || c == 93 || c == 125 || q >= end { return p }
    return 0
}

// Its bytes between the quotes. A backslash at the end of a line takes the blanks of the next one away
fn lex_long_text(mut f: Front, from: int, to: int) {
    mut p = from
    while p < to {
        let c = f.src.text.d[p]
        if c != 92 { put(f.src.lits, c) ; p += 1 ; continue }
        if f.src.text.d[p + 1] != 10 { p = lex_escape(f, p + 1, false) ; continue }
        p += 2
        while p < to && f.src.text.d[p] <= 32 { p += 1 }
    }
}

fn unclosed(mut f: Front, at: int, to: int, quotes: int) {
    let d = err(f, 103, at, to)
    say(f, "this text has no closing quote")
    if quotes == 1 { why(f, d, at) ; say(f, "a text over several lines stands between three quotes: `") ; for i in irange(0, 3) { put(f.dg.text, 34) } ; put(f.dg.text, 96) }
    fix(f, d, to, to, 0)
    if quotes == 3 { put(f.dg.text, 34) ; put(f.dg.text, 34) }
    put(f.dg.text, 34)
}

// One operator or bracket at p: its kind, 0 = none; its length goes to x.num
fn punct(f: Front, mut x: Lexer, p: int) -> int {
    let c = f.src.text.d[p]
    let n = f.src.text.d[p + 1]
    let m = f.src.text.d[p + 2]
    x.num.n = 0
    ints_push(x.num, 1)
    if c == 40 { return PU_LPAR() }
    if c == 41 { return PU_RPAR() }
    if c == 44 { return PU_COMMA() }
    if c == 46 {
        if n == 46 {
            x.num.d[0] = 3
            if m == 61 { return PU_DOT2EQ() }
            if m == 46 { return PU_DOT3() }
            x.num.d[0] = 2
            return PU_DOT2()
        }
        return PU_DOT()
    }
    if c == 58 {
        x.num.d[0] = 2
        if n == 58 { return PU_COLON2() }
        if n == 61 { return PU_WALRUS() }
        x.num.d[0] = 1
        return PU_COLON()
    }
    if c == 91 { return PU_LBRK() }
    if c == 93 { return PU_RBRK() }
    if c == 123 { return PU_LBRC() }
    if c == 125 { return PU_RBRC() }
    if c == 59 { return PU_SEMI() }
    if c == 61 {
        x.num.d[0] = 2
        if n == 61 {
            if m == 61 { x.num.d[0] = 3 ; return PU_EQ3() }
            return PU_EQ2()
        }
        if n == 62 { return PU_FAT() }
        x.num.d[0] = 1
        return PU_EQ()
    }
    return punct2(x, c, n, m)
}

fn punct2(mut x: Lexer, c: int, n: int, m: int) -> int {
    x.num.d[0] = 2
    if c == 33 {
        if n == 61 {
            if m == 61 { x.num.d[0] = 3 ; return PU_NE3() }
            return PU_NE()
        }
        x.num.d[0] = 1
        return PU_BANG()
    }
    if c == 60 {
        if n == 60 {
            if m == 61 { x.num.d[0] = 3 ; return PU_SHLEQ() }
            return PU_SHL()
        }
        if n == 61 { return PU_LE() }
        x.num.d[0] = 1
        return PU_LT()
    }
    if c == 62 {
        if n == 62 {
            if m == 61 { x.num.d[0] = 3 ; return PU_SHREQ() }
            return PU_SHR()
        }
        if n == 61 { return PU_GE() }
        x.num.d[0] = 1
        return PU_GT()
    }
    if c == 38 {
        if n == 38 { return PU_LAND() }
        if n == 61 { return PU_ANDEQ() }
        x.num.d[0] = 1
        return PU_AND()
    }
    if c == 124 {
        if n == 124 { return PU_LOR() }
        if n == 61 { return PU_OREQ() }
        if n == 62 { return PU_PIPE() }
        x.num.d[0] = 1
        return PU_OR()
    }
    return punct3(x, c, n, m)
}

fn punct3(mut x: Lexer, c: int, n: int, m: int) -> int {
    if m == 61 && (n == 37 || n == 124) && (c == 43 || c == 45 || c == 42) {
        x.num.d[0] = 3
        if c == 43 { if n == 37 { return PU_WADDEQ() } ; return PU_SADDEQ() }
        if c == 45 { if n == 37 { return PU_WSUBEQ() } ; return PU_SSUBEQ() }
        if n == 37 { return PU_WMULEQ() }
        return PU_SMULEQ()
    }
    if c == 43 {
        if n == 61 { return PU_ADDEQ() }
        if n == 37 { return PU_WADD() }
        if n == 124 { return PU_SADD() }
        if n == 43 { return PU_INC() }
        x.num.d[0] = 1
        return PU_ADD()
    }
    if c == 45 {
        if n == 62 { return PU_ARROW() }
        if n == 61 { return PU_SUBEQ() }
        if n == 37 { return PU_WSUB() }
        if n == 124 { return PU_SSUB() }
        if n == 45 { return PU_DEC() }
        x.num.d[0] = 1
        return PU_SUB()
    }
    if c == 42 {
        if n == 61 { return PU_MULEQ() }
        if n == 37 { return PU_WMUL() }
        if n == 124 { return PU_SMUL() }
        if n == 42 { return PU_POW() }
        x.num.d[0] = 1
        return PU_MUL()
    }
    if c == 63 {
        if n == 63 { return PU_QUEST2() }
        x.num.d[0] = 1
        return PU_QUEST()
    }
    x.num.d[0] = 2
    if n == 61 {
        if c == 47 { return PU_DIVEQ() }
        if c == 37 { return PU_REMEQ() }
        if c == 94 { return PU_XOREQ() }
    }
    x.num.d[0] = 1
    if c == 47 { return PU_DIV() }
    if c == 37 { return PU_REM() }
    if c == 94 { return PU_XOR() }
    if c == 126 { return PU_INV() }
    if c == 64 { return PU_AT() }
    if c == 35 { return PU_HASH() }
    if c == 36 { return PU_DOLLAR() }
    if c == 92 { return PU_BSLASH() }
    return 0
}

fn note_foreign(mut f: Front, code: int, at: int, to: int) {
    ints_push(f.src.notes, code)
    ints_push(f.src.notes, at)
    ints_push(f.src.notes, to)
}

fn comment(mut f: Front, at: int, to: int) {
    ints_push(f.src.cs, at)
    ints_push(f.src.ce, to)
    ints_push(f.src.ct, f.src.tk.n)
}

fn line_end(f: Front, at: int, end: int) -> int {
    mut p = at
    while p < end && f.src.text.d[p] != 10 { p += 1 }
    return p
}

// A comment at p (two slashes or slash and star stand there); returns the position behind it
fn lex_comment(mut f: Front, at: int, end: int, line: int) -> int {
    if f.src.text.d[at + 1] == 42 {
        mut depth = 1
        mut p = at + 2
        while p < end && depth > 0 {
            if f.src.text.d[p] == 42 && f.src.text.d[p + 1] == 47 { depth -= 1 ; p += 2 ; continue }
            if f.src.text.d[p] == 47 && f.src.text.d[p + 1] == 42 {
                depth += 1
                if depth == 901 { err(f, 130, p, p + 2) ; say(f, "comments are nested deeper than 900 levels") }
                p += 2
                continue
            }
            p += 1
        }
        if depth > 0 {
            let d = err(f, 102, at, at + 2)
            say(f, "this comment is never closed")
            fix(f, d, end, end, 0)
            put(f.dg.text, 42) ; put(f.dg.text, 47)
        }
        comment(f, at, p)
        return p
    }
    mut p = line_end(f, at, end)
    // //! belongs to the file, which has no node: it is a comment like others
    let doc = f.src.text.d[at + 2] == 47 && f.src.text.d[at + 3] != 47
    if !doc { comment(f, at, p) ; return p }
    // Documentation: the lines that follow directly belong to it
    while true {
        mut q = p
        if q >= end { break }
        q += 1
        while f.src.text.d[q] == 32 || f.src.text.d[q] == 9 { q += 1 }
        if f.src.text.d[q] != 47 || f.src.text.d[q + 1] != 47 || f.src.text.d[q + 2] != 47 || f.src.text.d[q + 3] == 47 { break }
        p = line_end(f, q, end)
    }
    tok(f, TK_DOC(), at, p, 0, line)
    return p
}

// A character in single quotes, a text in single quotes (foreign), or a lifetime of Rust
fn lex_quote(mut f: Front, mut x: Lexer, at: int, line: int) -> int {
    let lit = lit_begin(f)
    let c = f.src.text.d[at + 1]
    if x.cls[c] == 1 && f.src.text.d[at + 2] != 39 {
        // 'a without a closing quote on this line is a lifetime
        mut p = at + 1
        while x.cls[f.src.text.d[p]] == 1 || x.cls[f.src.text.d[p]] == 2 { p += 1 }
        mut q = p
        while f.src.text.d[q] != 39 && f.src.text.d[q] != 10 && f.src.text.d[q] != 0 { q += 1 }
        if f.src.text.d[p] != 39 && (f.src.text.d[q] != 39 || f.src.text.d[p] == 62 || f.src.text.d[p] == 44 || f.src.text.d[p] == 58) {
            tok(f, TK_LIFE(), at, p, 0, line)
            return p
        }
    }
    let p = lex_text(f, x, at + 1, 0, 1, 39)
    let ending = x.num.d[0]
    lit_end(f, lit)
    if ending == 2 {
        let d = err(f, 103, at, p)
        say(f, "this character has no closing quote")
        fix(f, d, p, p, 0)
        put(f.dg.text, 39)
    }
    let s = f.src.ls.d[lit]
    let v = utf8_at(f.src.lits.d, s, x.num)
    if f.src.ln.d[lit] > 0 && x.num.d[0] == f.src.ln.d[lit] {
        tok(f, TK_CHAR(), at, p, v, line)
        return p
    }
    note_foreign(f, 1501, at, p)
    tok(f, TK_STR(), at, p, lit, line)
    return p
}

// The blanks before the closing quotes at p when nothing else stands before them on their line, otherwise 0
fn closing_indent(f: Front, at: int) -> int {
    mut p = at
    while p > 0 && (f.src.text.d[p - 1] == 32 || f.src.text.d[p - 1] == 9) { p -= 1 }
    if p > 0 && f.src.text.d[p - 1] == 10 { return at - p }
    return 0
}

// A text whose opening quote stands at p, `at` = first byte of the token. kind: TK_STR or TK_BYTES
fn lex_string(mut f: Front, mut x: Lexer, at: int, p: int, kind: int, mode: int, line: int) -> int {
    mut quotes = 1
    if f.src.text.d[p + 1] == 34 && f.src.text.d[p + 2] == 34 { quotes = 3 }
    let lit = lit_begin(f)
    let from = f.src.lits.n
    let q = lex_text(f, x, p + quotes, mode, quotes, 34)
    if x.num.d[0] == 2 {
        if quotes == 1 && kind == TK_STR() && mode == 0 && f.src.text.d[q] == 10 {
            let end = lex_long(f, x, q)
            if end > q {
                f.src.lits.n = from
                lex_long_text(f, p + 1, end - 1)
                lit_end(f, lit)
                note_foreign(f, 1561, at, end)
                tok(f, kind, at, end, lit, line)
                return end
            }
        }
        unclosed(f, at, q, quotes)
    }
    if quotes == 3 { dedent(f, lit, from, closing_indent(f, q - 3)) }
    lit_end(f, lit)
    tok(f, kind, at, q, lit, line)
    return q
}

// The part of an f-text from p to the next value or the end
fn lex_fpart(mut f: Front, mut x: Lexer, p: int) -> int {
    let top = x.stack.n - 2
    let quotes = x.stack.d[top]
    let lit = lit_begin(f)
    let q = lex_text(f, x, p, 1, quotes, 34)
    let ending = x.num.d[0]
    lit_end(f, lit)
    if f.src.ln.d[lit] > 0 { tok(f, TK_FTEXT(), p, q, lit, 0) }
    if ending == 3 {
        tok(f, TK_FBEGIN(), q, q + 1, 0, 0)
        return q + 1
    }
    if ending == 2 { unclosed(f, p, q, quotes) }
    tok(f, TK_FCLOSE(), q - quotes, q, 0, 0)
    x.stack.n = top
    return q
}

// : and the text of the format up to the closing brace
fn lex_fspec(mut f: Front, mut x: Lexer, p: int, end: int) -> int {
    let lit = lit_begin(f)
    mut q = p + 1
    mut depth = 0
    let one_line = x.stack.d[x.stack.n - 2] == 1
    while q < end && f.src.text.d[q] != 10 {
        let c = f.src.text.d[q]
        if c == 125 {
            if depth == 0 { break }
            depth -= 1
        }
        if c == 34 && one_line {
            // a quote is a sign to fill with only in front of < > ^
            let n = f.src.text.d[q + 1]
            if n != 60 && n != 62 && n != 94 { break }
        }
        if c == 123 { depth += 1 }
        put(f.src.lits, c)
        q += 1
    }
    lit_end(f, lit)
    tok(f, TK_FSPEC(), p, q, lit, 0)
    return q
}

// Can a value end with this token? Then a quote behind it opens no text
fn ends_value(k: int) -> bool {
    if k <= TK_BYTES() { return k != TK_END() }
    if k == TK_FCLOSE() || k == TK_FSPEC() || (k >= KW_TRUE() && k <= KW_SELFTYPE()) { return true }
    return k == PU_RPAR() || k == PU_RBRK() || k == PU_RBRC() || k == PU_QUEST()
}

// The f-text in one line is over at p although a brace is open: at its closing quote (quote = 1) or at the end of the line
fn lex_fbreak(mut f: Front, mut x: Lexer, p: int, quote: int) -> int {
    mut i = f.src.tk.n - 1
    while i > 0 && f.src.tk.d[i] != TK_FBEGIN() { i -= 1 }
    let d = err(f, 129, f.src.ts.d[i], f.src.te.d[i])
    say(f, "this brace of an f-text is never closed")
    fix(f, d, p, p, 0)
    put(f.dg.text, 125)
    if quote == 0 { for j in irange(0, x.stack.d[x.stack.n - 2]) { put(f.dg.text, 34) } }
    tok(f, TK_FEND(), p, p, 0, 0)
    tok(f, TK_FCLOSE(), p, p + quote, 0, 0)
    x.stack.n -= 2
    return p + quote
}

// größe: a word with other letters is one mistake and one name
fn lex_foreign_name(mut f: Front, mut x: Lexer, p: int, n: int, line: int) -> int {
    let d = err(f, 101, p, p + n)
    say(f, "a name is made of the letters a to z, digits and _; this one has ")
    say_source(f, p, p + n)
    mut q = p + n
    while true {
        let b = f.src.text.d[q]
        if byte_is_letter(b) || byte_is_digit(b) { q += 1 ; continue }
        if b < 195 { break }
        let c = utf8_at(f.src.text.d, q, x.num)
        if (c >= 192 && c < 688 && c != 215 && c != 247) || (c >= 880 && c < 1424) { q += x.num.d[0] ; continue }
        break
    }
    let last = f.src.tk.n - 1
    if last >= f.src.ft.d[f.src.ft.n - 1] && f.src.te.d[last] == p && f.src.tk.d[last] == TK_NAME() {
        f.src.te.d[last] = q
        f.src.tv.d[last] = name_of(f.nm, f.src.text.d, f.src.ts.d[last], q - f.src.ts.d[last])
    } else { tok(f, TK_NAME(), p, q, name_of(f.nm, f.src.text.d, p, q - p), line) }
    return q
}

// A letter outside of ASCII, or a sign that is no token: often a typographic form of one
fn lex_strange(mut f: Front, mut x: Lexer, p: int, line: int) -> int {
    let c = utf8_at(f.src.text.d, p, x.num)
    let n = x.num.d[0]
    if c == 160 || c == 65279 || c == 8203 || c == 8239 || c == 0 || c == 12 { return p + n }
    if (c >= 192 && c < 688 && c != 215 && c != 247) || (c >= 880 && c < 1424) { return lex_foreign_name(f, x, p, n, line) }
    let d = err(f, 101, p, p + n)
    say(f, "this sign has no meaning here: ")
    say_source(f, p, p + n)
    mut a = 0
    mut b = 0
    if c == 8220 || c == 8221 || c == 8222 || c == 171 || c == 187 { a = 34 }
    if c == 8216 || c == 8217 { a = 39 }
    if c == 8722 || c == 8211 || c == 8212 { a = 45 }
    if c == 215 { a = 42 }
    if c == 247 { a = 47 }
    if c == 8804 { a = 60 ; b = 61 }
    if c == 8805 { a = 62 ; b = 61 }
    if c == 8800 { a = 33 ; b = 61 }
    if c == 8594 { a = 45 ; b = 62 }
    if c == 8230 { a = 46 ; b = 46 }
    if a != 0 {
        fix(f, d, p, p + n, 1)
        put(f.dg.text, a)
        if b != 0 { put(f.dg.text, b) }
    }
    return p + n
}

fn lex_file(mut f: Front, mut x: Lexer, file: int) {
    let start = f.src.starts.d[file]
    let end = file_end(f, file)
    f.src.ft.d[file] = f.src.tk.n
    x.stack.n = 0
    ints_push(x.stack, end)
    mut p = start
    mut line = 1
    if f.src.text.d[p] == 35 && f.src.text.d[p + 1] == 33 {
        p = line_end(f, p, end)
        comment(f, start, p)
    }
    while p < end {
        let c = f.src.text.d[p]
        let k = x.cls[c]
        if k == 3 { p += 1 ; continue }
        if k == 4 {
            while x.stack.n > 1 && x.stack.d[x.stack.n - 2] == 1 { lex_fbreak(f, x, p, 0) }
            p += 1
            line = 1
            continue
        }
        if k == 1 {
            let s = p
            while true {
                let e = f.src.text.d[p]
                let ek = x.cls[e]
                if ek != 1 && ek != 2 { break }
                p += 1
            }
            if f.src.text.d[p] == 34 && p - s <= 2 {
                let q = lex_prefixed(f, x, s, p, line)
                if q > 0 { p = q ; line = 0 ; continue }
            }
            if p - s > 255 { too_long(f, s, p, "a name", 255) }
            let id = name_of(f.nm, f.src.text.d, s, min2(p - s, 255))
            let kw = id - x.kw.d[0]
            if kw >= 0 && kw <= KW_LAST() - KW_FN() && kw != KW_NONE() - KW_FN() { tok(f, KW_FN() + kw, s, p, id, line) } else { tok(f, TK_NAME(), s, p, id, line) }
            line = 0
            continue
        }
        if k == 2 { p = lex_number(f, x, p, line) ; line = 0 ; continue }
        if c == 47 && (f.src.text.d[p + 1] == 47 || f.src.text.d[p + 1] == 42) {
            let before = f.src.tk.n
            p = lex_comment(f, p, end, line)
            if f.src.tk.n > before { line = 0 }
            continue
        }
        if c == 34 {
            mut over = false
            if x.stack.n > 1 { over = x.stack.d[x.stack.n - 2] == 1 && ends_value(f.src.tk.d[f.src.tk.n - 1]) }
            if over { p = lex_fbreak(f, x, p, 1) } else { p = lex_string(f, x, p, p, TK_STR(), 0, line) }
            line = 0
            continue
        }
        if c == 39 { p = lex_quote(f, x, p, line) ; line = 0 ; continue }
        if c == 35 && line == 1 && (f.src.text.d[p + 1] == 32 || f.src.text.d[p + 1] == 10) {
            let q = line_end(f, p, end)
            note_foreign(f, 1502, p, q)
            comment(f, p, q)
            p = q
            continue
        }
        p = lex_sign(f, x, p, end, line)
        line = 0
    }
    while x.stack.n > 1 { lex_fbreak(f, x, end, 0) }
    tok(f, TK_END(), end, end, 0, 1)
    ints_push(f.src.cs, end)
    ints_push(f.src.ce, end)
    ints_push(f.src.ct, f.src.tk.n)
}

// f"  b"  r"  br"  rf": the letters stand at s, the quote at p; 0 = not a prefix
fn lex_prefixed(mut f: Front, mut x: Lexer, s: int, p: int, line: int) -> int {
    let a = f.src.text.d[s]
    if p - s == 1 {
        if a == 98 { return lex_string(f, x, s, p, TK_BYTES(), 4, line) }
        if a == 114 { return lex_string(f, x, s, p, TK_STR(), 2, line) }
        if a == 102 {
            mut quotes = 1
            if f.src.text.d[p + 1] == 34 && f.src.text.d[p + 2] == 34 { quotes = 3 }
            tok(f, TK_FOPEN(), s, p + quotes, quotes, line)
            ints_push(x.stack, quotes)
            ints_push(x.stack, 0)
            return lex_fpart(f, x, p + quotes)
        }
    }
    return 0
}

// Inside a value of an f-text a quote may stand behind a backslash, as in languages where it must
fn lex_slash_quote(mut f: Front, mut x: Lexer, p: int, end: int, line: int) -> int {
    let quote = f.src.text.d[p + 1]
    let lit = lit_begin(f)
    mut q = p + 2
    while q < end && f.src.text.d[q] != 10 && f.src.text.d[q] != 34 && !(f.src.text.d[q] == 92 && f.src.text.d[q + 1] == quote) {
        if f.src.text.d[q] == 92 { q = lex_escape(f, q + 1, false) ; continue }
        put(f.src.lits, f.src.text.d[q])
        q += 1
    }
    lit_end(f, lit)
    if f.src.text.d[q] != 92 { unclosed(f, p, q, 1) ; tok(f, TK_STR(), p, q, lit, line) ; return q }
    if quote == 39 && f.src.ln.d[lit] > 0 {
        let v = utf8_at(f.src.lits.d, f.src.ls.d[lit], x.num)
        if x.num.d[0] == f.src.ln.d[lit] { tok(f, TK_CHAR(), p, q + 2, v, line) ; return q + 2 }
    }
    tok(f, TK_STR(), p, q + 2, lit, line)
    return q + 2
}

fn lex_sign(mut f: Front, mut x: Lexer, p: int, end: int, line: int) -> int {
    if x.stack.n > 1 && f.src.text.d[p] == 92 && (f.src.text.d[p + 1] == 34 || f.src.text.d[p + 1] == 39) { return lex_slash_quote(f, x, p, end, line) }
    let k = punct(f, x, p)
    if k == 0 { return lex_strange(f, x, p, line) }
    let size = x.num.d[0]
    if x.stack.n > 1 {
        // inside the braces of an f-text
        let top = x.stack.n - 1
        let depth = x.stack.d[top]
        if k == PU_LPAR() || k == PU_LBRK() { x.stack.d[top] = depth + 1 }
        if k == PU_LBRC() { x.stack.d[top] = depth + 65537 }
        if (k == PU_RPAR() || k == PU_RBRK()) && (depth & 65535) > (depth >> 16) { x.stack.d[top] = depth - 1 }
        if k == PU_RBRC() {
            // the first brace that closes nothing ends the value, also when a parenthesis is still open
            if depth < 65536 {
                tok(f, TK_FEND(), p, p + 1, 0, line)
                return lex_fpart(f, x, p + 1)
            }
            x.stack.d[top] = depth - 65537
        }
        if depth == 0 && k == PU_COLON() { return lex_fspec(f, x, p, end) }
        if depth == 0 && k == PU_WALRUS() { return lex_fspec(f, x, p, end) }
        if depth == 0 && k == PU_DOT() && f.src.text.d[p + 1] == 0 { return end }
    }
    tok(f, k, p, p + size, 0, line)
    return p + size
}
