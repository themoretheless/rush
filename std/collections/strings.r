
// ===========================================================================
// String Utilities (#261)
// ===========================================================================

/// Byte-exact string equality (`1` if equal, `0` otherwise).
pub fn str_equals(a: str, b: str) -> int {
    return str_eq(a, b)
}

/// Returns `1` if `s` starts with `prefix`.
pub fn str_starts_with(s: str, prefix: str) -> int {
    let ns = len(s)
    let np = len(prefix)
    if np == 0 { return 1 }
    if np > ns { return 0 }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    return u8_eq(bs, 0, np, prefix)
}

/// Returns `1` if `s` ends with `suffix`.
pub fn str_ends_with(s: str, suffix: str) -> int {
    let ns = len(s)
    let nf = len(suffix)
    if nf == 0 { return 1 }
    if nf > ns { return 0 }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    return u8_eq(bs, ns - nf, nf, suffix)
}

/// Returns first byte offset of `needle` inside `s`, or `-1` if absent.
pub fn str_index_of(s: str, needle: str) -> int {
    let ns = len(s)
    let nn = len(needle)
    if nn == 0 { return 0 }
    if nn > ns { return -1 }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    return u8_find(bs, 0, ns, needle)
}

/// Returns last byte offset of `needle` inside `s`, or `-1` if absent.
pub fn str_last_index_of(s: str, needle: str) -> int {
    let ns = len(s)
    let nn = len(needle)
    if nn == 0 { return ns }
    if nn > ns { return -1 }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    mut nb = u8_buf(nn)
    u8_write_str(nb, 0, needle)
    let b0 = nb[0] & 255
    mut i = ns - nn
    while i >= 0 {
        if (bs[i] & 255) == b0 && u8_eq(bs, i, nn, needle) != 0 { return i }
        i -= 1
    }
    return -1
}

/// Returns `1` if `s` contains `needle`.
pub fn str_contains(s: str, needle: str) -> int {
    if str_index_of(s, needle) >= 0 { return 1 }
    return 0
}

fn _is_ascii_ws(c: int) -> int {
    if c == 32 || c == 9 || c == 10 || c == 13 { return 1 }
    return 0
}

/// Trims leading ASCII whitespace (`' '`, `'\t'`, `'\n'`, `'\r'`).
pub fn str_trim_start(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n && _is_ascii_ws(b[i] & 255) != 0 { i += 1 }
    if i == 0 { return s }
    if i >= n { return "" }
    return str_from_u8(b, i, n - i)
}

/// Trims trailing ASCII whitespace (`' '`, `'\t'`, `'\n'`, `'\r'`).
pub fn str_trim_end(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut e = n
    while e > 0 && _is_ascii_ws(b[e - 1] & 255) != 0 { e -= 1 }
    if e == n { return s }
    if e <= 0 { return "" }
    return str_from_u8(b, 0, e)
}

/// Trims leading and trailing ASCII whitespace.
pub fn str_trim(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n && _is_ascii_ws(b[i] & 255) != 0 { i += 1 }
    mut e = n
    while e > i && _is_ascii_ws(b[e - 1] & 255) != 0 { e -= 1 }
    if i == 0 && e == n { return s }
    if e <= i { return "" }
    return str_from_u8(b, i, e - i)
}

/// Converts ASCII uppercase letters `A..Z` to lowercase `a..z`.
pub fn str_to_lower_ascii(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c >= 65 && c <= 90 { b[i] = c + 32 }
        i += 1
    }
    return str_from_u8(b, 0, n)
}

/// Converts ASCII lowercase letters `a..z` to uppercase `A..Z`.
pub fn str_to_upper_ascii(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c >= 97 && c <= 122 { b[i] = c - 32 }
        i += 1
    }
    return str_from_u8(b, 0, n)
}

/// Repeats `s` `count` times (returns `""` if `count <= 0` or `s` is empty).
pub fn str_repeat(s: str, count: int) -> str {
    let n = len(s)
    if n == 0 || count <= 0 { return "" }
    if count == 1 { return s }
    if count > 536870912 / n { return "" }
    let total = n * count
    mut out = u8_buf(total)
    u8_write_str(out, 0, s)
    mut written = n
    while written < total {
        mut chunk = written
        if chunk > total - written { chunk = total - written }
        buf_copy(out, written, out, 0, chunk)
        written += chunk
    }
    return str_from_u8(out, 0, total)
}

/// Parses a signed base-10 64-bit integer (including `INT64_MIN`).
/// Sets `out_ok[0] = 1` on success, `0` on empty/non-digit/overflow.
pub fn str_parse_int(s: str, mut out_ok: i64_buf) -> int {
    out_ok[0] = 0
    let n = len(s)
    if n == 0 { return 0 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    mut neg = 0
    let first = b[0] & 255
    if first == 45 {
        neg = 1
        i = 1
    } else if first == 43 {
        i = 1
    }
    if i >= n { return 0 }
    // Accumulate as negative to handle INT64_MIN (-9223372036854775808) cleanly.
    let min_div10 = -922337203685477580
    let min_rem10 = -8
    mut acc = 0
    while i < n {
        let c = b[i] & 255
        if c < 48 || c > 57 { return 0 }
        let d = c - 48
        if acc < min_div10 { return 0 }
        if acc == min_div10 && (0 - d) < min_rem10 { return 0 }
        acc = acc * 10 - d
        i += 1
    }
    if neg == 0 {
        let min_i64 = -9223372036854775807 - 1
        if acc == min_i64 { return 0 }
        out_ok[0] = 1
        return 0 - acc
    }
    out_ok[0] = 1
    return acc
}
