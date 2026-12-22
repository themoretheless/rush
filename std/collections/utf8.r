
// ===========================================================================
// RFC 3629 Strict UTF-8 Validation, Decoding, Encoding & Slicing (#258)
// ===========================================================================

/// Decodes one UTF-8 scalar value at `src[off..end]`.
/// Writes consumed byte width (1..4) into `out_step[0]` and returns codepoint,
/// or sets `out_step[0] = 0` and returns `-1` on invalid UTF-8.
pub fn utf8_decode_at(src: u8_buf, off: int, end: int, mut out_step: i64_buf) -> int {
    if off < 0 || end > len(src) || off >= end {
        out_step[0] = 0
        return -1
    }
    let b0 = src[off] & 255
    if b0 < 128 {
        out_step[0] = 1
        return b0
    }
    if b0 >= 194 && b0 <= 223 {
        if off + 2 > end { out_step[0] = 0; return -1 }
        let b1 = src[off + 1] & 255
        if (b1 & 192) != 128 { out_step[0] = 0; return -1 }
        out_step[0] = 2
        return ((b0 & 31) << 6) + (b1 & 63)
    }
    if b0 >= 224 && b0 <= 239 {
        if off + 3 > end { out_step[0] = 0; return -1 }
        let b1 = src[off + 1] & 255
        let b2 = src[off + 2] & 255
        if (b1 & 192) != 128 || (b2 & 192) != 128 { out_step[0] = 0; return -1 }
        if b0 == 224 && b1 < 160 { out_step[0] = 0; return -1 }
        if b0 == 237 && b1 >= 160 { out_step[0] = 0; return -1 }
        out_step[0] = 3
        return ((b0 & 15) << 12) + ((b1 & 63) << 6) + (b2 & 63)
    }
    if b0 >= 240 && b0 <= 244 {
        if off + 4 > end { out_step[0] = 0; return -1 }
        let b1 = src[off + 1] & 255
        let b2 = src[off + 2] & 255
        let b3 = src[off + 3] & 255
        if (b1 & 192) != 128 || (b2 & 192) != 128 || (b3 & 192) != 128 { out_step[0] = 0; return -1 }
        if b0 == 240 && b1 < 144 { out_step[0] = 0; return -1 }
        if b0 == 244 && b1 > 143 { out_step[0] = 0; return -1 }
        out_step[0] = 4
        return ((b0 & 7) << 18) + ((b1 & 63) << 12) + ((b2 & 63) << 6) + (b3 & 63)
    }
    out_step[0] = 0
    return -1
}

fn _utf8_step(src: u8_buf, off: int, end: int) -> int {
    let b0 = src[off] & 255
    if b0 < 128 { return 1 }
    if b0 >= 194 && b0 <= 223 {
        if off + 2 > end { return -1 }
        if (src[off + 1] & 192) != 128 { return -1 }
        return 2
    }
    if b0 >= 224 && b0 <= 239 {
        if off + 3 > end { return -1 }
        let b1 = src[off + 1] & 255
        let b2 = src[off + 2] & 255
        if (b1 & 192) != 128 || (b2 & 192) != 128 { return -1 }
        if b0 == 224 && b1 < 160 { return -1 }
        if b0 == 237 && b1 >= 160 { return -1 }
        return 3
    }
    if b0 >= 240 && b0 <= 244 {
        if off + 4 > end { return -1 }
        let b1 = src[off + 1] & 255
        let b2 = src[off + 2] & 255
        let b3 = src[off + 3] & 255
        if (b1 & 192) != 128 || (b2 & 192) != 128 || (b3 & 192) != 128 { return -1 }
        if b0 == 240 && b1 < 144 { return -1 }
        if b0 == 244 && b1 > 143 { return -1 }
        return 4
    }
    return -1
}

/// Returns `1` iff `src[off..off+n]` is strictly valid RFC 3629 UTF-8.
pub fn utf8_valid_bytes(src: u8_buf, off: int, n: int) -> int {
    if off < 0 || n < 0 || off > len(src) || n > len(src) - off { return 0 }
    let end = off + n
    mut p = off
    while p < end {
        if (src[p] & 255) < 128 {
            p += 1
        } else {
            let step = _utf8_step(src, p, end)
            if step < 0 { return 0 }
            p += step
        }
    }
    return 1
}

/// Returns `1` iff `s` is strictly valid RFC 3629 UTF-8.
pub fn utf8_valid_str(s: str) -> int {
    let n = len(s)
    if n == 0 { return 1 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    return utf8_valid_bytes(b, 0, n)
}

/// Returns exact Unicode scalar count in `src[off..off+n]`, or `-1` if invalid UTF-8.
pub fn utf8_char_count_bytes(src: u8_buf, off: int, n: int) -> int {
    if off < 0 || n < 0 || off > len(src) || n > len(src) - off { return -1 }
    let end = off + n
    mut p = off
    mut count = 0
    while p < end {
        if (src[p] & 255) < 128 {
            p += 1
        } else {
            let step = _utf8_step(src, p, end)
            if step < 0 { return -1 }
            p += step
        }
        count += 1
    }
    return count
}

/// Returns exact Unicode scalar count in `s`, or `-1` if invalid UTF-8.
pub fn utf8_char_count(s: str) -> int {
    let n = len(s)
    if n == 0 { return 0 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    return utf8_char_count_bytes(b, 0, n)
}

/// Encodes Unicode scalar value `cp` into `dst[off..]`.
/// Returns byte width (1..4), or `-1` on surrogate/out-of-range/short buffer.
pub fn utf8_encode_cp(cp: int, mut dst: u8_buf, off: int) -> int {
    if off < 0 || cp < 0 || cp > 1114111 || (cp >= 55296 && cp <= 57343) { return -1 }
    let cap = len(dst)
    if cp <= 127 {
        if off + 1 > cap { return -1 }
        dst[off] = cp
        return 1
    }
    if cp <= 2047 {
        if off + 2 > cap { return -1 }
        dst[off] = 192 + (cp >> 6)
        dst[off + 1] = 128 + (cp & 63)
        return 2
    }
    if cp <= 65535 {
        if off + 3 > cap { return -1 }
        dst[off] = 224 + (cp >> 12)
        dst[off + 1] = 128 + ((cp >> 6) & 63)
        dst[off + 2] = 128 + (cp & 63)
        return 3
    }
    if off + 4 > cap { return -1 }
    dst[off] = 240 + (cp >> 18)
    dst[off + 1] = 128 + ((cp >> 12) & 63)
    dst[off + 2] = 128 + ((cp >> 6) & 63)
    dst[off + 3] = 128 + (cp & 63)
    return 4
}

/// Returns `1` if `idx` lies on a UTF-8 character boundary within `src[off..off+n]`.
pub fn utf8_is_char_boundary(src: u8_buf, off: int, n: int, idx: int) -> int {
    if off < 0 || n < 0 || off > len(src) || n > len(src) - off { return 0 }
    if idx < 0 || idx > n { return 0 }
    if idx == 0 || idx == n { return 1 }
    if (src[off + idx] & 192) != 128 { return 1 }
    return 0
}

/// Returns substring of `s` covering Unicode scalar indices `[start_char, end_char)`.
/// Returns `""` for empty, inverted, or invalid UTF-8 inputs.
pub fn utf8_slice_chars(s: str, start_char: int, end_char: int) -> str {
    if start_char < 0 || end_char <= start_char { return "" }
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut p = 0
    mut ci = 0
    mut byte_start = -1
    mut byte_end = -1
    while p < n {
        if ci == start_char { byte_start = p }
        if ci == end_char { byte_end = p; break }
        if (b[p] & 255) < 128 {
            p += 1
        } else {
            let step = _utf8_step(b, p, n)
            if step < 0 { return "" }
            p += step
        }
        ci += 1
    }
    if byte_start < 0 { return "" }
    if byte_end < 0 { byte_end = n }
    if byte_end <= byte_start { return "" }
    return str_from_u8(b, byte_start, byte_end - byte_start)
}
