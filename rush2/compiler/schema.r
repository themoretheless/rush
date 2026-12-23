// The part of JSON Schema that our own tools use: type, properties, required, additionalProperties, items, enum, $ref to $defs.
// The same schemas that a client reads check what comes in and shape what goes out: an answer of a worker is never passed on,
// it is copied field by field in the order of the schema.

// ---- keys that are not constants ------------------------------------------------------------
// The value of the key that stands in d[at .. at + n]
fn js_find(j: Json, i: int, d: u8_buf, at: int, n: int) -> int {
    if js_kind(j, i) != 7 { return 0 - 1 }
    let last = j.t.d[i] >> 4
    mut k = i + 2
    while k < last {
        if j.t.d[k + 1] == n {
            if same_run(j.d.d, j.t.d[k] >> 4, d, at, n) { return k + 2 }
        }
        k = js_next(j, k + 2)
    }
    return 0 - 1
}

fn same_run(a: u8_buf, p: int, b: u8_buf, q: int, n: int) -> bool {
    for i in irange(0, n) {
        if a[p + i] != b[q + i] { return false }
    }
    return true
}

// The text at i begins with s, `off` bytes behind its start
fn js_starts(j: Json, i: int, off: int, s: str) -> bool {
    if js_kind(j, i) != 5 { return false }
    let n = len(s)
    if j.t.d[i + 1] < off + n { return false }
    let at = (j.t.d[i] >> 4) + off
    for k in irange(0, n) {
        if j.d.d[at + k] != s[k] { return false }
    }
    return true
}

// The text at i is equal to b
fn js_same(j: Json, i: int, b: Bytes) -> bool {
    if js_kind(j, i) != 5 { return false }
    if j.t.d[i + 1] != b.n { return false }
    return same_run(j.d.d, j.t.d[i] >> 4, b.d, 0, b.n)
}

// ---- schemas -------------------------------------------------------------------------------------
// The schema a reference points to
fn sc_node(s: Json, i: int) -> int {
    let r = js_get(s, i, "$ref")
    if r < 0 { return i }
    // "#/$defs/NAME"
    return js_find(s, js_get(s, 0, "$defs"), s.d.d, js_at(s, r) + 8, js_size(s, r) - 8)
}

// Copies a schema and puts the definitions in place of references
fn sc_inline(s: Json, i: int, mut o: Bytes) {
    let at = sc_node(s, i)
    let kind = js_kind(s, at)
    if kind < 6 { js_write(s, at, o) ; return }
    let last = s.t.d[at] >> 4
    mut k = at + 2
    if kind == 6 {
        j_arr(o)
        while k < last { sc_inline(s, k, o) ; k = js_next(s, k) }
        j_shut(o)
        return
    }
    j_obj(o)
    while k < last {
        j_bytes(o, s.d.d, js_at(s, k), js_size(s, k))
        put(o, 58)
        sc_inline(s, k + 2, o)
        k = js_next(s, k + 2)
    }
    j_end(o)
}

fn sc_kind_name(k: int) -> str {
    if k == 0 { return "null" }
    if k == 1 || k == 2 { return "a boolean" }
    if k == 3 { return "an integer" }
    if k == 4 { return "a number" }
    if k == 5 { return "a text" }
    if k == 6 { return "a list" }
    return "an object"
}

fn sc_fits(s: Json, t: int, k: int) -> bool {
    if js_is(s, t, "string") { return k == 5 }
    if js_is(s, t, "integer") { return k == 3 }
    if js_is(s, t, "boolean") { return k == 1 || k == 2 }
    if js_is(s, t, "array") { return k == 6 }
    if js_is(s, t, "object") { return k == 7 }
    if js_is(s, t, "number") { return k == 3 || k == 4 }
    return true
}

fn sc_type_name(s: Json, t: int) -> str {
    if js_is(s, t, "string") { return "a text" }
    if js_is(s, t, "integer") { return "an integer" }
    if js_is(s, t, "boolean") { return "true or false" }
    if js_is(s, t, "array") { return "a list" }
    if js_is(s, t, "object") { return "an object" }
    return "a number"
}

// Does the value j of v fit the schema i of s? path: where we are; e: the advice when it does not
fn sc_check(s: Json, i: int, v: Json, j: int, mut path: Bytes, mut e: Bytes) -> bool {
    let at = sc_node(s, i)
    let t = js_get(s, at, "type")
    let kind = js_kind(v, j)
    if t < 0 { return true }
    if !sc_fits(s, t, kind) {
        sc_where(path, e)
        put_str(e, " must be ") ; put_str(e, sc_type_name(s, t)) ; put_str(e, ", not ") ; put_str(e, sc_kind_name(kind))
        return false
    }
    if kind == 5 { return sc_enum(s, at, v, j, path, e) }
    let mark = path.n
    let last = js_next(v, j)
    if kind == 6 {
        let items = js_get(s, at, "items")
        mut k = j + 2
        mut n = 0
        while k < last && items >= 0 {
            put(path, 91) ; put_int(path, n) ; put(path, 93)
            if !sc_check(s, items, v, k, path, e) { return false }
            path.n = mark
            k = js_next(v, k)
            n += 1
        }
        return true
    }
    if kind != 7 { return true }
    let props = js_get(s, at, "properties")
    if props < 0 { return true }
    mut f = j + 2
    while f < last {
        let p = js_find(s, props, v.d.d, js_at(v, f), js_size(v, f))
        if p < 0 { sc_unknown(s, props, v, f, path, e) ; return false }
        if mark > 0 { put(path, 46) }
        put_slice(path, v.d.d, js_at(v, f), js_size(v, f))
        if !sc_check(s, p, v, f + 2, path, e) { return false }
        path.n = mark
        f = js_next(v, f + 2)
    }
    return sc_required(s, at, v, j, path, e)
}

fn sc_where(path: Bytes, mut e: Bytes) {
    if path.n == 0 { put_str(e, "The arguments") ; return }
    put(e, 96) ; put_slice(e, path.d, 0, path.n) ; put(e, 96)
}

fn sc_required(s: Json, at: int, v: Json, j: int, path: Bytes, mut e: Bytes) -> bool {
    let req = js_get(s, at, "required")
    if req < 0 { return true }
    mut k = req + 2
    while k < js_next(s, req) {
        if js_find(v, j, s.d.d, js_at(s, k), js_size(s, k)) < 0 {
            put(e, 96)
            if path.n > 0 { put_slice(e, path.d, 0, path.n) ; put(e, 46) }
            js_text(s, k, e)
            put(e, 96)
            put_str(e, " is missing")
            return false
        }
        k = js_next(s, k)
    }
    return true
}

fn sc_enum(s: Json, at: int, v: Json, j: int, path: Bytes, mut e: Bytes) -> bool {
    let en = js_get(s, at, "enum")
    if en < 0 { return true }
    mut k = en + 2
    let last = js_next(s, en)
    while k < last {
        if js_size(s, k) == js_size(v, j) {
            if same_run(s.d.d, js_at(s, k), v.d.d, js_at(v, j), js_size(v, j)) { return true }
        }
        k = js_next(s, k)
    }
    sc_where(path, e)
    put_str(e, " must be one of ")
    sc_names(s, en + 2, last, 2, e)
    return false
}

// The texts between two places, joined by commas; step 2 for lists, 0 for the keys of an object
fn sc_names(s: Json, from: int, last: int, step: int, mut e: Bytes) {
    mut k = from
    while k < last {
        if k > from { put_str(e, ", ") }
        put(e, 96) ; js_text(s, k, e) ; put(e, 96)
        if step == 0 { k = js_next(s, k + 2) } else { k = js_next(s, k) }
    }
}

fn sc_unknown(s: Json, props: int, v: Json, f: int, path: Bytes, mut e: Bytes) {
    sc_where(path, e)
    put_str(e, " cannot have `")
    put_slice(e, v.d.d, js_at(v, f), min2(js_size(v, f), 64))
    put_str(e, "`; allowed: ")
    sc_names(s, props + 2, js_next(s, props), 0, e)
}

// Writes the value in the order of the schema; fields the schema does not know are left out. The value must have passed sc_check
fn sc_copy(s: Json, i: int, v: Json, j: int, mut o: Bytes) {
    let at = sc_node(s, i)
    let kind = js_kind(v, j)
    if kind == 5 {
        j_sep(o)
        plain_quote(o, v.d.d, js_at(v, j), js_size(v, j))
        return
    }
    if kind == 6 {
        let items = js_get(s, at, "items")
        j_arr(o)
        mut k = j + 2
        while k < js_next(v, j) {
            if items >= 0 { sc_copy(s, items, v, k, o) } else { sc_free(v, k, o) }
            k = js_next(v, k)
        }
        j_shut(o)
        return
    }
    let props = js_get(s, at, "properties")
    if kind != 7 || props < 0 { sc_free(v, j, o) ; return }
    j_obj(o)
    mut p = props + 2
    while p < js_next(s, props) {
        let x = js_find(v, j, s.d.d, js_at(s, p), js_size(s, p))
        if x >= 0 {
            j_bytes(o, s.d.d, js_at(s, p), js_size(s, p))
            put(o, 58)
            sc_copy(s, p + 2, v, x, o)
        }
        p = js_next(s, p + 2)
    }
    j_end(o)
}

// A value without a schema
fn sc_free(v: Json, j: int, mut o: Bytes) {
    let kind = js_kind(v, j)
    if kind < 5 { js_write(v, j, o) ; return }
    if kind == 5 {
        j_sep(o)
        plain_quote(o, v.d.d, js_at(v, j), js_size(v, j))
        return
    }
    let last = js_next(v, j)
    mut k = j + 2
    if kind == 6 {
        j_arr(o)
        while k < last { sc_free(v, k, o) ; k = js_next(v, k) }
        j_shut(o)
        return
    }
    j_obj(o)
    while k < last {
        j_sep(o)
        plain_quote(o, v.d.d, js_at(v, k), js_size(v, k))
        put(o, 58)
        sc_free(v, k + 2, o)
        k = js_next(v, k + 2)
    }
    j_end(o)
}

// ---- text that shows what it is ---------------------------------------------------------------------
// Signs that move the cursor, turn the direction of the text or cannot be seen would let output look like something else.
// They are written as \u{...}. How many bytes the sign at p has when it is of that kind, 0 = harmless
fn sly_sign(d: u8_buf, p: int, last: int) -> int {
    let c = d[p]
    if c < 32 {
        if c == 10 || c == 9 { return 0 }
        return 1
    }
    if c == 127 { return 1 }
    if c < 128 { return 0 }
    if c == 194 && p + 1 < last { if d[p + 1] < 160 { return 2 } }
    if c == 226 && p + 2 < last {
        let v = ((d[p + 1] & 63) << 6) + (d[p + 2] & 63)
        // 2028 to 202E, 2060 to 206F, 200E and 200F
        if v >= 40 && v <= 46 { return 3 }
        if v >= 96 && v <= 111 { return 3 }
        if v == 14 || v == 15 { return 3 }
    }
    if c == 239 && p + 2 < last { if d[p + 1] == 187 && d[p + 2] == 191 { return 3 } }
    // E0000 to E0FFF: letters that nobody sees
    if c == 243 && p + 3 < last { if d[p + 1] == 160 { return 4 } }
    return 0
}

fn sly_value(d: u8_buf, p: int, k: int) -> int {
    if k == 1 { return d[p] }
    if k == 2 { return ((d[p] & 31) << 6) + (d[p + 1] & 63) }
    if k == 3 { return ((d[p] & 15) << 12) + ((d[p + 1] & 63) << 6) + (d[p + 2] & 63) }
    return ((d[p] & 7) << 18) + ((d[p + 1] & 63) << 12) + ((d[p + 2] & 63) << 6) + (d[p + 3] & 63)
}

fn put_sly(mut o: Bytes, v: int) {
    put_str(o, "u{")
    mut digits = 1
    while digits < 6 && (v >> (digits * 4)) > 0 { digits += 1 }
    put_hex(o, v, digits)
    put(o, 125)
}

fn has_sly(d: u8_buf, at: int, n: int) -> bool {
    for p in irange(at, at + n) {
        if d[p] < 32 || d[p] >= 127 {
            if sly_sign(d, p, at + n) > 0 { return true }
        }
    }
    return false
}

// The text with sly signs made visible
fn put_plain(mut o: Bytes, d: u8_buf, at: int, n: int) {
    let last = at + n
    mut p = at
    while p < last {
        let k = sly_sign(d, p, last)
        if k == 0 {
            put(o, d[p])
            p += 1
        } else {
            put(o, 92)
            put_sly(o, sly_value(d, p, k))
            p += k
        }
    }
}

// The same as a JSON text
fn plain_quote(mut o: Bytes, d: u8_buf, at: int, n: int) {
    if !has_sly(d, at, n) { j_quote(o, d, at, n) ; return }
    mut t = bytes_new(n + n / 4 + 64)
    put_plain(t, d, at, n)
    j_quote(o, t.d, 0, t.n)
}

// How much of a text of n bytes fits into `most` without cutting a sign
fn cut_at(d: u8_buf, at: int, n: int, most: int) -> int {
    if n <= most { return n }
    mut k = most
    while k > 0 && (d[at + k] & 192) == 128 { k -= 1 }
    return k
}
