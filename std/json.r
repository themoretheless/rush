//! Sandboxed JSON serialization and lookup helpers (`use json`) for Code Mode scripts.

/// Escapes `s` and wraps it in JSON double quotes (`"..."`).
///
/// ## Params
/// - `s: str` — raw string to encode
///
/// ## Returns
/// - `str` — quoted and escaped JSON string literal
fn _json_hex_digit(v: int) -> int {
    if v < 10 { return 48 + v }
    return 87 + v
}

fn _json_write_escaped_into(mut out: u8_buf, start: int, src: u8_buf, n: int) -> int {
    mut j = start
    mut run = 0
    mut i = 0
    while i < n {
        let c = src[i] & 255
        if c == 34 || c == 92 || c < 32 {
            if i > run {
                buf_copy(out, j, src, run, i - run)
                j += i - run
            }
            out[j] = 92
            if c == 34 {
                out[j + 1] = 34; j += 2
            } else if c == 92 {
                out[j + 1] = 92; j += 2
            } else if c == 10 {
                out[j + 1] = 110; j += 2
            } else if c == 13 {
                out[j + 1] = 114; j += 2
            } else if c == 9 {
                out[j + 1] = 116; j += 2
            } else if c == 8 {
                out[j + 1] = 98; j += 2
            } else if c == 12 {
                out[j + 1] = 102; j += 2
            } else {
                out[j + 1] = 117
                out[j + 2] = 48
                out[j + 3] = 48
                out[j + 4] = _json_hex_digit(c >> 4)
                out[j + 5] = _json_hex_digit(c & 15)
                j += 6
            }
            run = i + 1
        }
        i += 1
    }
    if n > run {
        buf_copy(out, j, src, run, n - run)
        j += n - run
    }
    return j
}

pub fn json_str(s: str) -> str {
    let n = len(s)
    if n == 0 { return "\"\"" }
    mut out = u8_buf(n + 2)
    out[0] = 34
    u8_write_str(out, 1, s)
    mut needs = 0
    mut i = 1
    while i <= n {
        let c = out[i] & 255
        if c == 34 || c == 92 || c < 32 {
            needs = 1
            break
        }
        i += 1
    }
    if needs == 0 {
        out[n + 1] = 34
        return str_from_u8(out, 0, n + 2)
    }
    mut src = u8_buf(n)
    buf_copy(src, 0, out, 1, n)
    mut esc = u8_buf(n * 6 + 2)
    esc[0] = 34
    let j = _json_write_escaped_into(esc, 1, src, n)
    esc[j] = 34
    return str_from_u8(esc, 0, j + 1)
}

/// Formats integer `n` as a JSON number string.
///
/// ## Params
/// - `n: int` — integer value
///
/// ## Returns
/// - `str` — decimal string representation
pub fn json_int(n: int) -> str {
    mut b = u8_buf(32)
    let w = u8_write_int(b, 0, n)
    return str_from_u8(b, 0, w)
}

/// Formats integer boolean flag `b` as `"true"` or `"false"`.
///
/// ## Params
/// - `b: int` — boolean flag (`!= 0` is true)
///
/// ## Returns
/// - `str` — `"true"` or `"false"`
pub fn json_bool(b: int) -> str {
    if b != 0 { return "true" }
    return "false"
}

fn _json_join_kv(k: str, v_raw: str) -> str {
    let ks = json_str(k)
    let kl = len(ks)
    let vl = len(v_raw)
    mut out = u8_buf(kl + 1 + vl)
    u8_write_str(out, 0, ks)
    out[kl] = 58
    u8_write_str(out, kl + 1, v_raw)
    return str_from_u8(out, 0, kl + 1 + vl)
}

/// Builds a JSON object property `"k":"v"` with string value.
///
/// ## Params
/// - `k: str` — property key name
/// - `v: str` — string value
///
/// ## Returns
/// - `str` — JSON `"k":"v"` fragment
pub fn json_kv_str(k: str, v: str) -> str {
    return _json_join_kv(k, json_str(v))
}

/// Builds a JSON object property `"k":n` with integer value.
///
/// ## Params
/// - `k: str` — property key name
/// - `v: int` — integer value
///
/// ## Returns
/// - `str` — JSON `"k":123` fragment
pub fn json_kv_int(k: str, v: int) -> str {
    return _json_join_kv(k, json_int(v))
}

/// Builds a JSON object property `"k":raw` with a pre-encoded JSON fragment.
///
/// ## Params
/// - `k: str` — property key name
/// - `raw: str` — pre-formatted JSON value
///
/// ## Returns
/// - `str` — JSON `"k":raw` fragment
pub fn json_kv_raw(k: str, raw: str) -> str {
    return _json_join_kv(k, raw)
}

/// Combines two `"k":v` fragments into a JSON object `{kv1,kv2}`.
///
/// ## Params
/// - `kv1: str` — first `"k":v` property fragment
/// - `kv2: str` — second `"k":v` property fragment
///
/// ## Returns
/// - `str` — formatted JSON object string
pub fn json_obj2(kv1: str, kv2: str) -> str {
    let l1 = len(kv1)
    let l2 = len(kv2)
    mut out = u8_buf(l1 + l2 + 3)
    out[0] = 123
    u8_write_str(out, 1, kv1)
    out[1 + l1] = 44
    u8_write_str(out, 2 + l1, kv2)
    out[2 + l1 + l2] = 125
    return str_from_u8(out, 0, l1 + l2 + 3)
}

/// Combines three `"k":v` fragments into a JSON object `{kv1,kv2,kv3}`.
///
/// ## Params
/// - `kv1: str` — first `"k":v` property fragment
/// - `kv2: str` — second `"k":v` property fragment
/// - `kv3: str` — third `"k":v` property fragment
///
/// ## Returns
/// - `str` — formatted JSON object string
pub fn json_obj3(kv1: str, kv2: str, kv3: str) -> str {
    let l1 = len(kv1)
    let l2 = len(kv2)
    let l3 = len(kv3)
    mut out = u8_buf(l1 + l2 + l3 + 4)
    out[0] = 123
    u8_write_str(out, 1, kv1)
    out[1 + l1] = 44
    u8_write_str(out, 2 + l1, kv2)
    out[2 + l1 + l2] = 44
    u8_write_str(out, 3 + l1 + l2, kv3)
    out[3 + l1 + l2 + l3] = 125
    return str_from_u8(out, 0, l1 + l2 + l3 + 4)
}

/// # Fluent JSON Builder (`JsonBuilder`)
///
/// Pipe-friendly incremental builder for JSON objects and arrays.
///
/// ## Fields
/// - `buf: u8_buf` — byte buffer starting with `{` or `[`
/// - `len: int` — active byte length
/// - `cap: int` — allocated buffer capacity
/// - `count: int` — number of appended fields or elements
/// - `is_arr: int` — `0` for object (`{}`), `1` for array (`[]`)
struct JsonBuilder {
    buf: u8_buf,
    len: int,
    cap: int,
    count: int,
    is_arr: int
}

fn _json_builder_new(open_ch: int, is_arr: int) -> JsonBuilder {
    mut buf = u8_buf(64)
    buf[0] = open_ch
    return JsonBuilder { buf: buf, len: 1, cap: 64, count: 0, is_arr: is_arr }
}

fn _jb_reserve(mut b: JsonBuilder, extra: int) {
    if extra <= 0 { return }
    if b.len > 4611686018427387904 - extra { return }
    let need = b.len + extra
    if need <= b.cap { return }
    mut cap = b.cap
    if cap < 64 { cap = 64 }
    while cap < need {
        if cap >= 2305843009213693952 { cap = need; break }
        cap *= 2
    }
    mut next_buf = u8_buf(cap)
    buf_copy(next_buf, 0, b.buf, 0, b.len)
    b.buf = next_buf
    b.cap = cap
}

fn _jb_write_comma(mut b: JsonBuilder) {
    if b.count > 0 {
        b.buf[b.len] = 44
        b.len += 1
    }
}

fn _jb_write_quoted(mut b: JsonBuilder, s: str) {
    let n = len(s)
    if n == 0 {
        _jb_reserve(b, 2)
        b.buf[b.len] = 34
        b.buf[b.len + 1] = 34
        b.len += 2
        return
    }
    _jb_reserve(b, n + 2)
    let start = b.len
    b.buf[start] = 34
    u8_write_str(b.buf, start + 1, s)
    mut needs = 0
    mut i = 0
    while i < n {
        let c = b.buf[start + 1 + i] & 255
        if c == 34 || c == 92 || c < 32 {
            needs = 1
            break
        }
        i += 1
    }
    if needs == 0 {
        b.buf[start + 1 + n] = 34
        b.len = start + n + 2
        return
    }
    mut src = u8_buf(n)
    buf_copy(src, 0, b.buf, start + 1, n)
    _jb_reserve(b, n * 6 + 2)
    let j = _json_write_escaped_into(b.buf, start + 1, src, n)
    b.buf[j] = 34
    b.len = j + 1
}

fn _jb_write_key(mut b: JsonBuilder, k: str) {
    _jb_reserve(b, len(k) + 4)
    _jb_write_comma(b)
    _jb_write_quoted(b, k)
    _jb_reserve(b, 1)
    b.buf[b.len] = 58
    b.len += 1
}

fn _jb_write_raw(mut b: JsonBuilder, raw: str) {
    let n = len(raw)
    _jb_reserve(b, n + 1)
    u8_write_str(b.buf, b.len, raw)
    b.len += n
}

fn _jb_write_int(mut b: JsonBuilder, v: int) {
    _jb_reserve(b, 25)
    b.len += u8_write_int(b.buf, b.len, v)
}

fn _jb_write_bool(mut b: JsonBuilder, v: int) {
    if v != 0 {
        _jb_reserve(b, 5)
        u8_write_str(b.buf, b.len, "true")
        b.len += 4
    } else {
        _jb_reserve(b, 6)
        u8_write_str(b.buf, b.len, "false")
        b.len += 5
    }
}

/// Starts a fluent JSON object builder (`{...}`).
///
/// ## Returns
/// - `JsonBuilder` — empty JSON object builder
pub fn json_obj() -> JsonBuilder {
    return _json_builder_new(123, 0)
}

/// Starts a fluent JSON array builder (`[...]`).
///
/// ## Returns
/// - `JsonBuilder` — empty JSON array builder
pub fn json_arr() -> JsonBuilder {
    return _json_builder_new(91, 1)
}

/// Generates typed `json_field_*` object-builder methods via comptime specialization.
comptime fn _gen_json_field(Suffix, ValTy, WriteFn) {
    pub fn json_field_${Suffix}(mut b: JsonBuilder, k: str, v: $ValTy) -> JsonBuilder {
        _jb_write_key(b, k)
        $WriteFn(b, v)
        b.count += 1
        return JsonBuilder { buf: b.buf, len: b.len, cap: b.cap, count: b.count, is_arr: b.is_arr }
    }
}

/// Generates typed `json_push_*` array-builder methods via comptime specialization.
comptime fn _gen_json_push(Suffix, ValTy, WriteFn) {
    pub fn json_push_${Suffix}(mut b: JsonBuilder, v: $ValTy) -> JsonBuilder {
        _jb_reserve(b, 2)
        _jb_write_comma(b)
        $WriteFn(b, v)
        b.count += 1
        return JsonBuilder { buf: b.buf, len: b.len, cap: b.cap, count: b.count, is_arr: b.is_arr }
    }
}

_gen_json_field!(str, str, _jb_write_quoted)
_gen_json_field!(int, int, _jb_write_int)
_gen_json_field!(bool, int, _jb_write_bool)
_gen_json_field!(raw, str, _jb_write_raw)

_gen_json_push!(str, str, _jb_write_quoted)
_gen_json_push!(int, int, _jb_write_int)
_gen_json_push!(bool, int, _jb_write_bool)
_gen_json_push!(raw, str, _jb_write_raw)

/// Finalizes `b` into a closed JSON object or array string.
///
/// ## Params
/// - `b: JsonBuilder` — populated builder
///
/// ## Returns
/// - `str` — serialized JSON string
pub fn json_build(mut b: JsonBuilder) -> str {
    let close_ch = if b.is_arr != 0 { 93 } else { 125 }
    if b.len < b.cap {
        b.buf[b.len] = close_ch
        return str_from_u8(b.buf, 0, b.len + 1)
    }
    mut out = u8_buf(b.len + 1)
    buf_copy(out, 0, b.buf, 0, b.len)
    out[b.len] = close_ch
    return str_from_u8(out, 0, b.len + 1)
}

fn _json_find_val(buf: u8_buf, n: int, key: str) -> int {
    let pat = json_str(key)
    let plen = len(pat)
    mut p = 0
    mut depth = 0
    while p < n {
        let c = buf[p] & 255
        if c == 34 {
            if depth == 1 && plen <= n - p && u8_eq(buf, p, plen, pat) != 0 {
                mut q = p + plen
                while q < n && (buf[q] == 32 || buf[q] == 9 || buf[q] == 10 || buf[q] == 13) { q += 1 }
                if q < n && buf[q] == 58 {
                    q += 1
                    while q < n && (buf[q] == 32 || buf[q] == 9 || buf[q] == 10 || buf[q] == 13) { q += 1 }
                    return q
                }
            }
            p += 1
            while p < n {
                let sc = buf[p] & 255
                if sc == 92 {
                    if p + 1 < n { p += 2 } else { p += 1 }
                } else if sc == 34 {
                    p += 1
                    break
                } else {
                    p += 1
                }
            }
        } else if c == 123 || c == 91 {
            depth += 1
            p += 1
        } else if c == 125 || c == 93 {
            if depth > 0 { depth -= 1 }
            p += 1
        } else {
            p += 1
        }
    }
    return -1
}

/// Checks whether a JSON object string contains a property named `key`.
///
/// ## Params
/// - `json: str` — JSON source text
/// - `key: str` — property name to check
///
/// ## Returns
/// - `int` — `1` if `"key":` is present, `0` otherwise
pub fn json_has_key(json: str, key: str) -> int {
    let n = len(json)
    mut buf = u8_buf(n)
    u8_write_str(buf, 0, json)
    if _json_find_val(buf, n, key) >= 0 { return 1 }
    return 0
}

fn _json_decode_str_at(buf: u8_buf, n: int, p0: int, fallback: str) -> str {
    if p0 < 0 || p0 >= n || buf[p0] != 34 { return fallback }
    let start = p0 + 1
    mut p = start
    mut has_esc = 0
    mut closed = 0
    while p < n {
        let c = buf[p] & 255
        if c == 34 { closed = 1; break }
        if c == 92 {
            has_esc = 1
            if p + 1 < n { p += 2 } else { p += 1 }
        } else {
            p += 1
        }
    }
    if closed == 0 { return fallback }
    if has_esc == 0 {
        return str_from_u8(buf, start, p - start)
    }
    mut out = u8_buf(p - start)
    mut k = 0
    mut q = start
    while q < p {
        let c = buf[q] & 255
        if c == 92 && q + 1 < p {
            let e = buf[q + 1] & 255
            if e == 110 { out[k] = 10 }
            else if e == 114 { out[k] = 13 }
            else if e == 116 { out[k] = 9 }
            else if e == 98 { out[k] = 8 }
            else if e == 102 { out[k] = 12 }
            else { out[k] = e }
            k += 1
            q += 2
        } else {
            out[k] = c
            k += 1
            q += 1
        }
    }
    return str_from_u8(out, 0, k)
}

fn _json_decode_int_at(buf: u8_buf, n: int, p0: int, fallback: int) -> int {
    if p0 < 0 || p0 >= n { return fallback }
    mut p = p0
    mut neg = 0
    if buf[p] == 45 {
        neg = 1
        p += 1
    }
    if p >= n { return fallback }
    let c0 = buf[p] & 255
    if c0 < 48 || c0 > 57 { return fallback }
    mut acc = 0
    while p < n {
        let c = buf[p] & 255
        if c < 48 || c > 57 { break }
        let d = c - 48
        if acc < -922337203685477580 || (acc == -922337203685477580 && d > 8) { return fallback }
        acc = acc * 10 - d
        p += 1
    }
    if neg != 0 { return acc }
    if acc == (1 << 63) { return fallback }
    return 0 - acc
}

/// Extracts and unescapes the string value associated with `key` in `json`.
///
/// ## Params
/// - `json: str` — JSON source text
/// - `key: str` — property name
///
/// ## Returns
/// - `str` — unescaped string value (or `""` if missing or not a string)
pub fn json_get_str(json: str, key: str) -> str {
    let n = len(json)
    mut buf = u8_buf(n)
    u8_write_str(buf, 0, json)
    return _json_decode_str_at(buf, n, _json_find_val(buf, n, key), "")
}

/// Extracts the integer value associated with `key` in `json`.
///
/// ## Params
/// - `json: str` — JSON source text
/// - `key: str` — property name
///
/// ## Returns
/// - `int` — parsed signed integer (or `0` if missing or non-numeric)
pub fn json_get_int(json: str, key: str) -> int {
    let n = len(json)
    mut buf = u8_buf(n)
    u8_write_str(buf, 0, json)
    return _json_decode_int_at(buf, n, _json_find_val(buf, n, key), 0)
}

// ===========================================================================
// Additional JSON Value & Defaulted Lookup Helpers (#264)
// ===========================================================================

/// Returns the JSON literal `"null"`.
pub fn json_null() -> str {
    return "null"
}

/// Builds a JSON object property `"k":true` or `"k":false`.
pub fn json_kv_bool(k: str, b: int) -> str {
    return _json_join_kv(k, json_bool(b))
}

/// Builds a JSON object property `"k":null`.
pub fn json_kv_null(k: str) -> str {
    return _json_join_kv(k, "null")
}

/// Reads boolean property `key` from `json`. Returns `1` (`true`), `0` (`false`), or `-1` (missing/other).
pub fn json_get_bool(json: str, key: str) -> int {
    let n = len(json)
    mut buf = u8_buf(n)
    u8_write_str(buf, 0, json)
    let p = _json_find_val(buf, n, key)
    if p < 0 || p >= n { return -1 }
    if p + 4 <= n && u8_eq(buf, p, 4, "true") != 0 { return 1 }
    if p + 5 <= n && u8_eq(buf, p, 5, "false") != 0 { return 0 }
    return -1
}

/// Reads integer property `key` from `json`, or returns `fallback` if missing or non-numeric.
pub fn json_get_int_or(json: str, key: str, fallback: int) -> int {
    let n = len(json)
    mut buf = u8_buf(n)
    u8_write_str(buf, 0, json)
    return _json_decode_int_at(buf, n, _json_find_val(buf, n, key), fallback)
}

/// Reads string property `key` from `json`, or returns `fallback` if missing or not a string.
pub fn json_get_str_or(json: str, key: str, fallback: str) -> str {
    let n = len(json)
    mut buf = u8_buf(n)
    u8_write_str(buf, 0, json)
    return _json_decode_str_at(buf, n, _json_find_val(buf, n, key), fallback)
}
