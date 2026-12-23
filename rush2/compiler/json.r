// JSON. The reader is strict and makes a tape of numbers, the writer appends to Bytes.
//
// A value takes two words of the tape: kind + (a << 4), then b.
//   J_NULL J_FALSE J_TRUE   nothing
//   J_INT    b = the value (it fits into 64 bits)
//   J_NUM    every other number: a = start of its text, b = its length; the digits are kept as they were written
//   J_STR    a = start, b = length of the decoded text
//   J_ARR    a = place behind the last element, b = number of elements; the elements follow
//   J_OBJ    the same for pairs; key (J_STR) and value follow in turn
// Texts are decoded in place: `d` is a private copy of the message, and no escape is shorter than what it stands for.

fn J_NULL() -> int { return 0 }
fn J_FALSE() -> int { return 1 }
fn J_TRUE() -> int { return 2 }
fn J_INT() -> int { return 3 }
fn J_NUM() -> int { return 4 }
fn J_STR() -> int { return 5 }
fn J_ARR() -> int { return 6 }
fn J_OBJ() -> int { return 7 }

fn J_DEPTH() -> int { return 128 }

// cls: 1 ends a run of plain characters in a text, 2 blank, 4 digit
// key: for the table of the keys of large objects; whoever reads texts of strangers sets it to a random number
struct Json { d: Bytes, t: Ints, cls: u8_buf, seen: Ints, depth: int, half: int, bad: int, at: int, key: int }

fn json_new() -> Json {
    mut j = Json { d: bytes_new(4096), t: ints_new(1024), cls: u8_buf(256), seen: ints_new(64), depth: 0, half: 0, bad: 0, at: 0, key: 16777619 }
    for i in irange(0, 32) { j.cls[i] = 1 }
    for i in irange(128, 256) { j.cls[i] = 1 }
    j.cls[34] = 1
    j.cls[92] = 1
    j.cls[32] = 2
    j.cls[9] = 3
    j.cls[10] = 3
    j.cls[13] = 3
    for i in irange(48, 58) { j.cls[i] = 4 }
    return j
}

// Reads the n bytes at `at`. false: j.bad says what is wrong (see json_why), j.at where.
// j.half counts halves of surrogate pairs: they become U+FFFD, a caller that needs the exact text must refuse them
fn json_load(mut j: Json, src: u8_buf, at: int, n: int) -> bool {
    j.d.n = 0
    j.t.n = 0
    j.half = 0
    j.bad = 0
    j.depth = 0
    bytes_room(j.d, n + 8)
    buf_copy(j.d.d, 0, src, at, n)
    j.d.n = n
    // Ends every scan, and leaves room for looking three bytes ahead
    put(j.d, 10) ; put(j.d, 0) ; put(j.d, 0) ; put(j.d, 0)
    let done = json_values(j, n)
    return done
}

fn json_fail(mut j: Json, code: int, at: int) -> int {
    if j.bad == 0 {
        j.bad = code
        j.at = at
    }
    return 0 - 1
}

fn json_why(j: Json, mut o: Bytes) {
    if j.bad == 1 { put_str(o, "a value is missing or not valid JSON") }
    if j.bad == 2 { put_str(o, "text without closing quote") }
    if j.bad == 3 { put_str(o, "control character inside a text") }
    if j.bad == 4 { put_str(o, "bytes that are not UTF-8") }
    if j.bad == 5 { put_str(o, "unknown escape") }
    if j.bad == 6 { put_str(o, "number that is not JSON") }
    if j.bad == 7 { put_str(o, "comma or closing bracket expected") }
    if j.bad == 8 { put_str(o, "key in quotes expected") }
    if j.bad == 9 { put_str(o, "colon expected") }
    if j.bad == 10 { put_str(o, "more than 128 levels") }
    if j.bad == 11 { put_str(o, "the same key twice in one object") }
    if j.bad == 12 { put_str(o, "more text after the value") }
    put_str(o, " at byte ")
    put_int(o, j.at)
}

fn json_node(mut j: Json, kind: int, a: int, b: int) -> int {
    let at = j.t.n
    if at + 2 > len(j.t.d) { ints_room(j.t, 2) }
    j.t.d[at] = kind + (a << 4)
    j.t.d[at + 1] = b
    j.t.n = at + 2
    return at
}

fn json_blank(d: u8_buf, cls: u8_buf, from: int) -> int {
    mut p = from
    while (cls[d[p]] & 2) != 0 { p += 1 }
    return p
}

// want: 0 comma or end, 1 value, 2 value or ], 3 key, 4 key or }
fn json_values(mut j: Json, n: int) -> bool {
    mut p = 0
    mut top = 0 - 1
    mut want = 1
    while true {
        mut c = j.d.d[p]
        if (j.cls[c] & 2) != 0 {
            p = json_blank(j.d.d, j.cls, p)
            c = j.d.d[p]
        }
        if p >= n {
            if want == 0 && top < 0 { return true }
            json_fail(j, 1, n)
            return false
        }
        if want == 0 {
            if top < 0 { json_fail(j, 12, p) ; return false }
            let kind = j.t.d[top] & 15
            j.t.d[top + 1] += 1
            if c == 44 {
                want = 1
                if kind == 7 { want = 3 }
            } else {
                if (kind == 6 && c != 93) || (kind == 7 && c != 125) { json_fail(j, 7, p) ; return false }
                top = json_shut(j, top, p)
                if j.bad != 0 { return false }
            }
            p += 1
        } else {
            if want >= 3 {
                if c == 34 {
                    p = json_text(j, p + 1)
                    if p < 0 { return false }
                    p = json_blank(j.d.d, j.cls, p)
                    if j.d.d[p] != 58 { json_fail(j, 9, p) ; return false }
                    p += 1
                    want = 1
                } else {
                    if c != 125 || want == 3 { json_fail(j, 8, p) ; return false }
                    top = json_shut(j, top, p)
                    p += 1
                    want = 0
                }
            } else {
                if c == 123 || c == 91 {
                    j.depth += 1
                    if j.depth > J_DEPTH() { json_fail(j, 10, p) ; return false }
                    // While it is open a container holds its parent and the number of its commas
                    if c == 123 { top = json_node(j, 7, top + 1, 0) ; want = 4 } else { top = json_node(j, 6, top + 1, 0) ; want = 2 }
                    p += 1
                } else {
                    if c == 93 && want == 2 {
                        top = json_shut(j, top, p)
                        p += 1
                    } else {
                        p = json_scalar(j, c, p)
                        if p < 0 { return false }
                    }
                    want = 0
                }
            }
        }
    }
    return false
}

// Closes the container and returns the one around it
fn json_shut(mut j: Json, top: int, p: int) -> int {
    let w = j.t.d[top]
    j.t.d[top] = (w & 15) + (j.t.n << 4)
    j.depth -= 1
    if (w & 15) == 7 && j.t.d[top + 1] > 1 {
        if json_twice(j, top) { json_fail(j, 11, p) }
    }
    return (w >> 4) - 1
}

fn json_scalar(mut j: Json, c: int, p: int) -> int {
    if c == 34 { return json_text(j, p + 1) }
    if c == 45 || (c >= 48 && c <= 57) { return json_number(j, p) }
    if c == 116 && j.d.d[p + 1] == 114 && j.d.d[p + 2] == 117 && j.d.d[p + 3] == 101 { json_node(j, 2, p, 0) ; return p + 4 }
    if c == 110 && j.d.d[p + 1] == 117 && j.d.d[p + 2] == 108 && j.d.d[p + 3] == 108 { json_node(j, 0, p, 0) ; return p + 4 }
    if c == 102 && j.d.d[p + 1] == 97 && j.d.d[p + 2] == 108 && j.d.d[p + 3] == 115 {
        if j.d.d[p + 4] == 101 { json_node(j, 1, p, 0) ; return p + 5 }
    }
    return json_fail(j, 1, p)
}

fn json_digits(d: u8_buf, from: int) -> int {
    mut p = from
    while d[p] >= 48 && d[p] <= 57 { p += 1 }
    return p
}

fn json_number(mut j: Json, at: int) -> int {
    mut p = at
    if j.d.d[p] == 45 { p += 1 }
    let first = p
    mut v = 0
    mut c = j.d.d[p]
    while c >= 48 && c <= 57 {
        v = v * 10 + (c - 48)
        p += 1
        c = j.d.d[p]
    }
    let digits = p - first
    if digits == 0 || (digits > 1 && j.d.d[first] == 48) { return json_fail(j, 6, at) }
    // 19 digits are below 2^64, so a value of 2^63 and more shows as a negative one
    mut whole = digits <= 19
    if c == 46 {
        let q = json_digits(j.d.d, p + 1)
        if q == p + 1 { return json_fail(j, 6, at) }
        p = q
        whole = false
    }
    c = j.d.d[p]
    if c == 101 || c == 69 {
        mut e = p + 1
        if j.d.d[e] == 43 || j.d.d[e] == 45 { e += 1 }
        let r = json_digits(j.d.d, e)
        if r == e { return json_fail(j, 6, at) }
        p = r
        whole = false
    }
    if whole {
        if first > at {
            // -0 is not an integer of ours, and -2^63 is the one value whose amount does not fit
            if v == 0 || (v < 0 && v != (1 << 63)) { whole = false }
            v = 0 - v
        } else {
            if v < 0 { whole = false }
        }
    }
    if whole { json_node(j, 3, at, v) } else { json_node(j, 4, at, p - at) }
    return p
}

// Length of the character that begins at p with a byte of 128 or more, 0 when it is not UTF-8
fn utf8_size(d: u8_buf, p: int) -> int {
    let a = d[p]
    let b = d[p + 1]
    if a < 194 || a > 244 || (b & 192) != 128 { return 0 }
    if a < 224 { return 2 }
    if (d[p + 2] & 192) != 128 { return 0 }
    if a < 240 {
        if a == 224 && b < 160 { return 0 }
        if a == 237 && b > 159 { return 0 }
        return 3
    }
    if (d[p + 3] & 192) != 128 { return 0 }
    if a == 240 && b < 144 { return 0 }
    if a == 244 && b > 143 { return 0 }
    return 4
}

fn json_plain(d: u8_buf, cls: u8_buf, from: int) -> int {
    mut p = from
    while (cls[d[p]] & 1) == 0 { p += 1 }
    return p
}

// A text whose first character is at `from`. Returns the place behind the closing quote
fn json_text(mut j: Json, from: int) -> int {
    mut p = from
    while true {
        p = json_plain(j.d.d, j.cls, p)
        let c = j.d.d[p]
        if c == 34 {
            json_node(j, 5, from, p - from)
            return p + 1
        }
        if c == 92 { return json_escaped(j, from, p) }
        if c < 128 { return json_control(j, p) }
        let k = utf8_size(j.d.d, p)
        if k == 0 { return json_fail(j, 4, p) }
        p += k
    }
    return 0 - 1
}

fn json_control(mut j: Json, p: int) -> int {
    if p >= j.d.n - 4 { return json_fail(j, 2, p) }
    return json_fail(j, 3, p)
}

// The same from the first backslash on: the decoded text moves down
fn json_escaped(mut j: Json, from: int, at: int) -> int {
    mut p = at
    mut w = at
    while true {
        mut c = j.d.d[p]
        while (j.cls[c] & 1) == 0 {
            j.d.d[w] = c
            w += 1
            p += 1
            c = j.d.d[p]
        }
        if c == 34 {
            json_node(j, 5, from, w - from)
            return p + 1
        }
        if c == 92 {
            let e = json_simple(j.d.d[p + 1])
            if e >= 0 {
                j.d.d[w] = e
                w += 1
                p += 2
            } else {
                if j.d.d[p + 1] != 117 { return json_fail(j, 5, p) }
                let u = json_unit(j.d.d, p + 2)
                if u < 0 { return json_fail(j, 5, p) }
                p += 6
                mut v = u
                if u >= 55296 && u < 57344 {
                    v = 65533
                    mut low = 0 - 1
                    if u < 56320 && j.d.d[p] == 92 && j.d.d[p + 1] == 117 { low = json_unit(j.d.d, p + 2) }
                    if low >= 56320 && low < 57344 {
                        v = 65536 + ((u - 55296) << 10) + (low - 56320)
                        p += 6
                    } else {
                        j.half += 1
                    }
                }
                w = json_char(j, w, v)
            }
        } else {
            if c < 128 { return json_control(j, p) }
            let k = utf8_size(j.d.d, p)
            if k == 0 { return json_fail(j, 4, p) }
            for i in irange(0, k) { j.d.d[w + i] = j.d.d[p + i] }
            w += k
            p += k
        }
    }
    return 0 - 1
}

fn json_simple(c: int) -> int {
    if c == 110 { return 10 }
    if c == 34 || c == 92 || c == 47 { return c }
    if c == 116 { return 9 }
    if c == 114 { return 13 }
    if c == 98 { return 8 }
    if c == 102 { return 12 }
    return 0 - 1
}

// Four hexadecimal digits, -1 when there are not four
fn json_unit(d: u8_buf, at: int) -> int {
    mut v = 0
    for i in irange(0, 4) {
        let c = d[at + i]
        mut g = 0 - 1
        if c >= 48 && c <= 57 { g = c - 48 }
        if c >= 97 && c <= 102 { g = c - 87 }
        if c >= 65 && c <= 70 { g = c - 55 }
        if g < 0 { return 0 - 1 }
        v = v * 16 + g
    }
    return v
}

fn json_char(mut j: Json, at: int, c: int) -> int {
    if c < 128 { j.d.d[at] = c ; return at + 1 }
    if c < 2048 {
        j.d.d[at] = 192 + (c >> 6)
        j.d.d[at + 1] = 128 + (c & 63)
        return at + 2
    }
    if c < 65536 {
        j.d.d[at] = 224 + (c >> 12)
        j.d.d[at + 1] = 128 + ((c >> 6) & 63)
        j.d.d[at + 2] = 128 + (c & 63)
        return at + 3
    }
    j.d.d[at] = 240 + (c >> 18)
    j.d.d[at + 1] = 128 + ((c >> 12) & 63)
    j.d.d[at + 2] = 128 + ((c >> 6) & 63)
    j.d.d[at + 3] = 128 + (c & 63)
    return at + 4
}

// Two readers of the same message must not see different values, so a key may stand only once in an object
fn json_twice(mut j: Json, obj: int) -> bool {
    let n = j.t.d[obj + 1]
    let last = j.t.n
    if n <= 8 {
        mut a = obj + 2
        while a < last {
            mut b = js_next(j, a + 2)
            while b < last {
                if j.t.d[a + 1] == j.t.d[b + 1] {
                    if json_same_text(j, a, b) { return true }
                }
                b = js_next(j, b + 2)
            }
            a = js_next(j, a + 2)
        }
        return false
    }
    mut size = 32
    while size < n * 2 { size = size * 2 }
    ints_fill(j.seen, size, 0)
    mut k = obj + 2
    while k < last {
        mut s = hash_bytes(j.d.d, j.t.d[k] >> 4, j.t.d[k + 1], j.key) & (size - 1)
        while j.seen.d[s] != 0 {
            let other = j.seen.d[s]
            if j.t.d[other + 1] == j.t.d[k + 1] {
                if json_same_text(j, other, k) { return true }
            }
            s = (s + 1) & (size - 1)
        }
        j.seen.d[s] = k
        k = js_next(j, k + 2)
    }
    return false
}

fn json_same_text(j: Json, a: int, b: int) -> bool {
    let p = j.t.d[a] >> 4
    let q = j.t.d[b] >> 4
    for i in irange(0, j.t.d[a + 1]) {
        if j.d.d[p + i] != j.d.d[q + i] { return false }
    }
    return true
}

// ---- looking at values -------------------------------------------------------------
// i is the place of a value on the tape; -1 stands for "not there" and is a legal argument everywhere

fn js_kind(j: Json, i: int) -> int { if i < 0 { return 0 - 1 } ; return j.t.d[i] & 15 }

// Behind the value at i
fn js_next(j: Json, i: int) -> int {
    let w = j.t.d[i]
    if (w & 15) >= 6 { return w >> 4 }
    return i + 2
}

// The value of a key, -1 when the object has none or i is not an object
fn js_get(j: Json, i: int, key: str) -> int {
    if js_kind(j, i) != 7 { return 0 - 1 }
    let last = j.t.d[i] >> 4
    let n = len(key)
    mut k = i + 2
    while k < last {
        if j.t.d[k + 1] == n {
            if js_is(j, k, key) { return k + 2 }
        }
        k = js_next(j, k + 2)
    }
    return 0 - 1
}

fn js_count(j: Json, i: int) -> int { if js_kind(j, i) < 6 { return 0 } ; return j.t.d[i + 1] }

// The text at i is exactly s
fn js_is(j: Json, i: int, s: str) -> bool {
    if js_kind(j, i) != 5 { return false }
    let n = len(s)
    if j.t.d[i + 1] != n { return false }
    let at = j.t.d[i] >> 4
    mut k = 0
    while k < n {
        if j.d.d[at + k] != s[k] { return false }
        k += 1
    }
    return true
}

fn js_at(j: Json, i: int) -> int { return j.t.d[i] >> 4 }     // text: start in j.d
fn js_size(j: Json, i: int) -> int { if js_kind(j, i) != 5 { return 0 } ; return j.t.d[i + 1] }

fn js_int(j: Json, i: int, or: int) -> int {
    if js_kind(j, i) != 3 { return or }
    return j.t.d[i + 1]
}

fn js_true(j: Json, i: int) -> bool { return js_kind(j, i) == 2 }

// Appends the decoded text
fn js_text(j: Json, i: int, mut o: Bytes) {
    if js_kind(j, i) != 5 { return }
    put_slice(o, j.d.d, j.t.d[i] >> 4, j.t.d[i + 1])
}

// Writes the value again, without blanks; returns the place behind it
fn js_write(j: Json, i: int, mut o: Bytes) -> int {
    let w = j.t.d[i]
    let kind = w & 15
    j_sep(o)
    if kind == 5 { j_quote(o, j.d.d, w >> 4, j.t.d[i + 1]) }
    if kind == 3 { put_int(o, j.t.d[i + 1]) }
    if kind == 4 { put_slice(o, j.d.d, w >> 4, j.t.d[i + 1]) }
    if kind == 0 { put_str(o, "null") }
    if kind == 1 { put_str(o, "false") }
    if kind == 2 { put_str(o, "true") }
    if kind < 6 { return i + 2 }
    let last = w >> 4
    mut k = i + 2
    if kind == 6 {
        put(o, 91)
        while k < last { k = js_write(j, k, o) }
        put(o, 93)
        return last
    }
    put(o, 123)
    while k < last {
        j_sep(o)
        j_quote(o, j.d.d, j.t.d[k] >> 4, j.t.d[k + 1])
        put(o, 58)
        k = js_write(j, k + 2, o)
    }
    put(o, 125)
    return last
}

fn js_before(j: Json, a: int, b: int) -> bool {
    let p = j.t.d[a] >> 4
    let q = j.t.d[b] >> 4
    let n = min2(j.t.d[a + 1], j.t.d[b + 1])
    for i in irange(0, n) {
        if j.d.d[p + i] != j.d.d[q + i] { return j.d.d[p + i] < j.d.d[q + i] }
    }
    return j.t.d[a + 1] < j.t.d[b + 1]
}

// The same value always gives the same text: keys in order of their bytes. For digests; quadratic in the keys of one object
fn js_canon(j: Json, i: int, mut o: Bytes) {
    let w = j.t.d[i]
    if (w & 15) < 6 { js_write(j, i, o) ; return }
    let last = w >> 4
    j_sep(o)
    if (w & 15) == 6 {
        put(o, 91)
        mut e = i + 2
        while e < last {
            js_canon(j, e, o)
            e = js_next(j, e)
        }
        put(o, 93)
        return
    }
    put(o, 123)
    mut done = 0 - 1
    for round in irange(0, j.t.d[i + 1]) {
        mut best = 0 - 1
        mut k = i + 2
        while k < last {
            if done < 0 || js_before(j, done, k) {
                if best < 0 || js_before(j, k, best) { best = k }
            }
            k = js_next(j, k + 2)
        }
        if best < 0 { break }
        j_sep(o)
        j_quote(o, j.d.d, j.t.d[best] >> 4, j.t.d[best + 1])
        put(o, 58)
        js_canon(j, best + 2, o)
        done = best
    }
    put(o, 125)
}

// ---- writing -------------------------------------------------------------------------
// The writer has no state: a comma is due exactly when the last byte is not an opening bracket, a colon or a line end.
// (Inside a text the last byte can be anything, but j_quote closes its text before it returns.)

fn j_sep(mut o: Bytes) {
    if o.n == 0 { return }
    let c = o.d[o.n - 1]
    if c == 123 || c == 91 || c == 58 || c == 10 { return }
    put(o, 44)
}

fn j_obj(mut o: Bytes) { j_sep(o) ; put(o, 123) }
fn j_arr(mut o: Bytes) { j_sep(o) ; put(o, 91) }
fn j_end(mut o: Bytes) { put(o, 125) }
fn j_shut(mut o: Bytes) { put(o, 93) }

fn j_key(mut o: Bytes, key: str) {
    j_sep(o)
    put(o, 34) ; put_str(o, key) ; put(o, 34) ; put(o, 58)
}

fn j_unicode(mut o: Bytes, c: int) {
    put(o, 92) ; put(o, 117)
    put_hex(o, c, 4)
}

// The quoted text. Bytes that are not UTF-8 become U+FFFD, so the result is JSON whatever comes in
fn j_quote(mut o: Bytes, d: u8_buf, at: int, n: int) {
    bytes_room(o, n + 2)
    put(o, 34)
    mut p = at
    let last = at + n
    while p < last {
        let c = d[p]
        if c >= 32 && c != 34 && c != 92 && c < 128 {
            put(o, c)
            p += 1
        } else {
            p += j_special(o, d, p, last)
        }
    }
    put(o, 34)
}

fn j_special(mut o: Bytes, d: u8_buf, p: int, last: int) -> int {
    let c = d[p]
    if c >= 128 {
        mut k = 0
        // Looking ahead must stay inside the text; 3 is the longest look
        if p + 3 < last { k = utf8_size(d, p) } else { k = utf8_size_short(d, p, last) }
        if k == 0 {
            put(o, 239) ; put(o, 191) ; put(o, 189)
            return 1
        }
        for i in irange(0, k) { put(o, d[p + i]) }
        return k
    }
    if c == 10 { put(o, 92) ; put(o, 110) ; return 1 }
    if c == 34 || c == 92 { put(o, 92) ; put(o, c) ; return 1 }
    if c == 9 { put(o, 92) ; put(o, 116) ; return 1 }
    if c == 13 { put(o, 92) ; put(o, 114) ; return 1 }
    j_unicode(o, c)
    return 1
}

fn utf8_size_short(d: u8_buf, p: int, last: int) -> int {
    let a = d[p]
    mut need = 2
    if a >= 224 { need = 3 }
    if a >= 240 { need = 4 }
    if p + need > last || a < 194 || a > 244 { return 0 }
    for i in irange(1, need) {
        if (d[p + i] & 192) != 128 { return 0 }
    }
    if a == 224 && d[p + 1] < 160 { return 0 }
    if a == 237 && d[p + 1] > 159 { return 0 }
    if a == 240 && d[p + 1] < 144 { return 0 }
    if a == 244 && d[p + 1] > 143 { return 0 }
    return need
}

fn j_bytes(mut o: Bytes, d: u8_buf, at: int, n: int) { j_sep(o) ; j_quote(o, d, at, n) }
fn j_all(mut o: Bytes, b: Bytes) { j_sep(o) ; j_quote(o, b.d, 0, b.n) }

fn j_str(mut o: Bytes, s: str) {
    j_sep(o)
    put(o, 34)
    let n = len(s)
    mut i = 0
    while i < n {
        let c = s[i]
        if c == 34 || c == 92 || c < 32 {
            if c == 10 { put(o, 92) ; put(o, 110) } else {
                if c < 32 { j_unicode(o, c) } else { put(o, 92) ; put(o, c) }
            }
        } else {
            put(o, c)
        }
        i += 1
    }
    put(o, 34)
}

fn j_int(mut o: Bytes, v: int) { j_sep(o) ; put_int(o, v) }

fn j_bool(mut o: Bytes, v: bool) {
    j_sep(o)
    if v { put_str(o, "true") } else { put_str(o, "false") }
}

// Text that is JSON already
fn j_raw(mut o: Bytes, d: u8_buf, at: int, n: int) { j_sep(o) ; put_slice(o, d, at, n) }

// Pairs of a constant key and a value, the most frequent case
fn j_kstr(mut o: Bytes, key: str, v: str) { j_key(o, key) ; j_str(o, v) }
fn j_kint(mut o: Bytes, key: str, v: int) { j_key(o, key) ; put_int(o, v) }
fn j_kbool(mut o: Bytes, key: str, v: bool) { j_key(o, key) ; j_bool(o, v) }
fn j_kall(mut o: Bytes, key: str, b: Bytes) { j_key(o, key) ; j_quote(o, b.d, 0, b.n) }
