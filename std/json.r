//! Sandboxed JSON serialization and lookup helpers (`use json`) for Code Mode scripts.

/// Escapes `s` and wraps it in JSON double quotes (`"..."`).
///
/// ## Params
/// - `s: str` — raw string to encode
///
/// ## Returns
/// - `str` — quoted and escaped JSON string literal
pub fn json_str(s: str) -> str {
    let n = len(s)
    mut src = u8_buf(n)
    u8_write_str(src, 0, s)
    mut out = u8_buf(n * 2 + 2)
    out[0] = 34
    mut j = 1
    mut i = 0
    while i < n {
        let c = src[i]
        if c == 34 {
            out[j] = 92; out[j + 1] = 34; j += 2
        } else if c == 92 {
            out[j] = 92; out[j + 1] = 92; j += 2
        } else if c == 10 {
            out[j] = 92; out[j + 1] = 110; j += 2
        } else if c == 13 {
            out[j] = 92; out[j + 1] = 114; j += 2
        } else if c == 9 {
            out[j] = 92; out[j + 1] = 116; j += 2
        } else {
            out[j] = c; j += 1
        }
        i += 1
    }
    out[j] = 34
    return str_from_u8(out, 0, j + 1)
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

fn _json_builder_append(mut b: JsonBuilder, frag: str) -> JsonBuilder {
    let flen = len(frag)
    let comma = if b.count > 0 { 1 } else { 0 }
    let need = b.len + comma + flen + 1
    mut cap = b.cap
    mut target = b.buf
    if need > cap {
        while cap < need { cap *= 2 }
        mut next_buf = u8_buf(cap)
        buf_copy(next_buf, 0, b.buf, 0, b.len)
        target = next_buf
    }
    mut pos = b.len
    if comma != 0 {
        target[pos] = 44
        pos += 1
    }
    u8_write_str(target, pos, frag)
    return JsonBuilder {
        buf: target,
        len: pos + flen,
        cap: cap,
        count: b.count + 1,
        is_arr: b.is_arr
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

fn _json_kv_bool(k: str, v: int) -> str {
    return json_kv_raw(k, json_bool(v))
}

fn _json_raw_id(v: str) -> str {
    return v
}

/// Generates typed `json_field_*` object-builder methods via comptime specialization.
comptime fn _gen_json_field(Suffix, ValTy, KvFn) {
    pub fn json_field_${Suffix}(mut b: JsonBuilder, k: str, v: $ValTy) -> JsonBuilder {
        return _json_builder_append(b, $KvFn(k, v))
    }
}

/// Generates typed `json_push_*` array-builder methods via comptime specialization.
comptime fn _gen_json_push(Suffix, ValTy, ValFn) {
    pub fn json_push_${Suffix}(mut b: JsonBuilder, v: $ValTy) -> JsonBuilder {
        return _json_builder_append(b, $ValFn(v))
    }
}

_gen_json_field!(str, str, json_kv_str)
_gen_json_field!(int, int, json_kv_int)
_gen_json_field!(bool, int, _json_kv_bool)
_gen_json_field!(raw, str, json_kv_raw)

_gen_json_push!(str, str, json_str)
_gen_json_push!(int, int, json_int)
_gen_json_push!(bool, int, json_bool)
_gen_json_push!(raw, str, _json_raw_id)

/// Finalizes `b` into a closed JSON object or array string.
///
/// ## Params
/// - `b: JsonBuilder` — populated builder
///
/// ## Returns
/// - `str` — serialized JSON string
pub fn json_build(b: JsonBuilder) -> str {
    mut out = u8_buf(b.len + 1)
    buf_copy(out, 0, b.buf, 0, b.len)
    out[b.len] = if b.is_arr != 0 { 93 } else { 125 }
    return str_from_u8(out, 0, b.len + 1)
}

fn _json_find_val(buf: u8_buf, n: int, key: str) -> int {
    let pat = json_str(key)
    let plen = len(pat)
    mut pos = u8_find(buf, 0, n, pat)
    while pos >= 0 {
        mut p = pos + plen
        while p < n && (buf[p] == 32 || buf[p] == 9 || buf[p] == 10 || buf[p] == 13) { p += 1 }
        if p < n && buf[p] == 58 {
            p += 1
            while p < n && (buf[p] == 32 || buf[p] == 9 || buf[p] == 10 || buf[p] == 13) { p += 1 }
            return p
        }
        pos = u8_find(buf, pos + plen, n, pat)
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
    mut p = _json_find_val(buf, n, key)
    if p < 0 || p >= n || buf[p] != 34 { return "" }
    p += 1
    mut out = u8_buf(n - p)
    mut k = 0
    while p < n {
        let c = buf[p]
        if c == 34 { break }
        if c == 92 && p + 1 < n {
            let e = buf[p + 1]
            if e == 110 { out[k] = 10 }
            else if e == 114 { out[k] = 13 }
            else if e == 116 { out[k] = 9 }
            else { out[k] = e }
            k += 1
            p += 2
        } else {
            out[k] = c
            k += 1
            p += 1
        }
    }
    return str_from_u8(out, 0, k)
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
    mut p = _json_find_val(buf, n, key)
    if p < 0 || p >= n { return 0 }
    mut neg = 0
    if buf[p] == 45 {
        neg = 1
        p += 1
    }
    mut val = 0
    while p < n {
        let c = buf[p]
        if c < 48 || c > 57 { break }
        val = val * 10 + (c - 48)
        p += 1
    }
    if neg != 0 { return -val }
    return val
}
