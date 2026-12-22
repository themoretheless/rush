
// ===========================================================================
// String Formatting, Splitting & Padding (#270)
// ===========================================================================

/// Replaces all non-overlapping occurrences of `from` in `s` with `to`.
pub fn str_replace(s: str, from: str, to: str) -> str {
    let ns = len(s)
    let nf = len(from)
    if nf == 0 || nf > ns { return s }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    mut out = bytes_buf_with_cap(ns)
    mut i = 0
    while i < ns {
        if i + nf <= ns && u8_eq(bs, i, nf, from) != 0 {
            bytes_buf_push_str(out, to)
            i += nf
        } else {
            bytes_buf_push_u8(out, bs[i] & 255)
            i += 1
        }
    }
    return bytes_buf_to_str(out)
}

/// Counts parts when splitting `s` by `sep` (returns `1` if `sep` is empty).
pub fn str_split_count(s: str, sep: str) -> int {
    let ns = len(s)
    let np = len(sep)
    if np == 0 || np > ns { return 1 }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    mut cnt = 1
    mut i = 0
    while i + np <= ns {
        if u8_eq(bs, i, np, sep) != 0 {
            cnt += 1
            i += np
        } else {
            i += 1
        }
    }
    return cnt
}

/// Returns the 0-based `idx`-th part of `s` split by `sep`, or `""` if out of range.
pub fn str_split_get(s: str, sep: str, idx: int) -> str {
    if idx < 0 { return "" }
    let ns = len(s)
    let np = len(sep)
    if np == 0 {
        if idx == 0 { return s }
        return ""
    }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    mut cur = 0
    mut start = 0
    mut i = 0
    while i + np <= ns {
        if u8_eq(bs, i, np, sep) != 0 {
            if cur == idx { return str_from_u8(bs, start, i - start) }
            cur += 1
            i += np
            start = i
        } else {
            i += 1
        }
    }
    if cur == idx { return str_from_u8(bs, start, ns - start) }
    return ""
}

/// Splits `s` by `sep` into all its parts in one pass. An empty `sep` gives `s` alone.
pub fn str_split(s: str, sep: str) -> Vec<str> {
    mut parts = vec_new("")
    let ns = len(s)
    let np = len(sep)
    if np == 0 { parts.push(s); return parts }
    mut b = u8_buf(ns + 1)
    if ns > 0 { u8_write_str(b, 0, s) }
    mut start = 0
    mut i = 0
    while i + np <= ns {
        if u8_eq(b, i, np, sep) != 0 {
            parts.push(str_from_u8(b, start, i - start))
            i += np
            start = i
        } else {
            i += 1
        }
    }
    parts.push(str_from_u8(b, start, ns - start))
    return parts
}

/// Pads `s` on the left with `pad_byte` up to byte length `width`.
pub fn str_pad_left(s: str, width: int, pad_byte: int) -> str {
    let n = len(s)
    if width <= n { return s }
    mut bb = bytes_buf_with_cap(width)
    mut i = 0
    while i < width - n {
        bytes_buf_push_u8(bb, pad_byte)
        i += 1
    }
    bytes_buf_push_str(bb, s)
    return bytes_buf_to_str(bb)
}

/// Pads `s` on the right with `pad_byte` up to byte length `width`.
pub fn str_pad_right(s: str, width: int, pad_byte: int) -> str {
    let n = len(s)
    if width <= n { return s }
    mut bb = bytes_buf_with_cap(width)
    bytes_buf_push_str(bb, s)
    mut i = 0
    while i < width - n {
        bytes_buf_push_u8(bb, pad_byte)
        i += 1
    }
    return bytes_buf_to_str(bb)
}

/// Formats 64-bit integer `v` as lowercase hexadecimal with `"0x"` prefix.
pub fn str_format_hex(v: int) -> str {
    if v == 0 { return "0x0" }
    mut tmp = u8_buf(20)
    mut x = v
    mut n = 0
    while x != 0 {
        tmp[n] = _hex_digit(x & 15, 0)
        n += 1
        x = _lshr64(x, 4)
    }
    mut bb = bytes_buf_with_cap(n + 2)
    bytes_buf_push_str(bb, "0x")
    mut i = n - 1
    while i >= 0 {
        bytes_buf_push_u8(bb, tmp[i] & 255)
        i -= 1
    }
    return bytes_buf_to_str(bb)
}
