
// ===========================================================================
// RFC 4648 Base64 & Base64URL (#266)
// ===========================================================================

fn _b64_enc_char(v: int, url_safe: int) -> int {
    if v < 26 { return 65 + v }
    if v < 52 { return 71 + v }
    if v < 62 { return v - 4 }
    if v == 62 {
        if url_safe != 0 { return 45 }
        return 43
    }
    if url_safe != 0 { return 95 }
    return 47
}

fn _b64_dec_char(c: int, url_safe: int) -> int {
    if c >= 65 && c <= 90 { return c - 65 }
    if c >= 97 && c <= 122 { return c - 71 }
    if c >= 48 && c <= 57 { return c + 4 }
    if url_safe != 0 {
        if c == 45 { return 62 }
        if c == 95 { return 63 }
        return -1
    }
    if c == 43 { return 62 }
    if c == 47 { return 63 }
    return -1
}

fn _base64_encode_impl(src: u8_buf, off: int, n: int, url_safe: int, pad: int) -> str {
    if off < 0 || n < 0 || off + n > len(src) { return "" }
    if n == 0 { return "" }
    let out_cap = ((n + 2) / 3) * 4
    mut out = u8_buf(out_cap)
    mut i = off
    let end = off + n
    mut op = 0
    while i + 3 <= end {
        let b0 = src[i] & 255
        let b1 = src[i + 1] & 255
        let b2 = src[i + 2] & 255
        let trip = (b0 << 16) + (b1 << 8) + b2
        out[op] = _b64_enc_char((trip >> 18) & 63, url_safe)
        out[op + 1] = _b64_enc_char((trip >> 12) & 63, url_safe)
        out[op + 2] = _b64_enc_char((trip >> 6) & 63, url_safe)
        out[op + 3] = _b64_enc_char(trip & 63, url_safe)
        i += 3
        op += 4
    }
    let rem = end - i
    if rem == 1 {
        let b0 = src[i] & 255
        out[op] = _b64_enc_char((b0 >> 2) & 63, url_safe)
        out[op + 1] = _b64_enc_char((b0 & 3) << 4, url_safe)
        op += 2
        if pad != 0 {
            out[op] = 61
            out[op + 1] = 61
            op += 2
        }
    } else if rem == 2 {
        let b0 = src[i] & 255
        let b1 = src[i + 1] & 255
        out[op] = _b64_enc_char((b0 >> 2) & 63, url_safe)
        out[op + 1] = _b64_enc_char(((b0 & 3) << 4) + ((b1 >> 4) & 15), url_safe)
        out[op + 2] = _b64_enc_char((b1 & 15) << 2, url_safe)
        op += 3
        if pad != 0 {
            out[op] = 61
            op += 1
        }
    }
    return str_from_u8(out, 0, op)
}

/// Standard RFC 4648 Base64 encoding (`+`, `/`, `=` padding).
pub fn base64_encode(src: u8_buf, off: int, n: int) -> str {
    return _base64_encode_impl(src, off, n, 0, 1)
}

/// RFC 4648 Base64URL encoding (`-`, `_`, unpadded).
pub fn base64url_encode(src: u8_buf, off: int, n: int) -> str {
    return _base64_encode_impl(src, off, n, 1, 0)
}

fn _base64_decode_impl(s: str, mut dst: u8_buf, dst_off: int, url_safe: int) -> int {
    let n = len(s)
    if dst_off < 0 || dst_off > len(dst) { return -1 }
    if n == 0 { return 0 }
    if url_safe == 0 && (n % 4) != 0 { return -1 }
    if (n % 4) == 1 { return -1 }
    mut src = u8_buf(n)
    u8_write_str(src, 0, s)
    mut eff = n
    if eff >= 1 && src[eff - 1] == 61 { eff -= 1 }
    if eff >= 1 && src[eff - 1] == 61 { eff -= 1 }
    if (eff % 4) == 1 { return -1 }
    mut i = 0
    mut op = dst_off
    let cap = len(dst)
    while i + 4 <= eff {
        let v0 = _b64_dec_char(src[i] & 255, url_safe)
        let v1 = _b64_dec_char(src[i + 1] & 255, url_safe)
        let v2 = _b64_dec_char(src[i + 2] & 255, url_safe)
        let v3 = _b64_dec_char(src[i + 3] & 255, url_safe)
        if v0 < 0 || v1 < 0 || v2 < 0 || v3 < 0 { return -1 }
        if op + 3 > cap { return -1 }
        let trip = (v0 << 18) + (v1 << 12) + (v2 << 6) + v3
        dst[op] = (trip >> 16) & 255
        dst[op + 1] = (trip >> 8) & 255
        dst[op + 2] = trip & 255
        i += 4
        op += 3
    }
    let rem = eff - i
    if rem == 2 {
        let v0 = _b64_dec_char(src[i] & 255, url_safe)
        let v1 = _b64_dec_char(src[i + 1] & 255, url_safe)
        if v0 < 0 || v1 < 0 { return -1 }
        if op + 1 > cap { return -1 }
        dst[op] = ((v0 << 2) + (v1 >> 4)) & 255
        op += 1
    } else if rem == 3 {
        let v0 = _b64_dec_char(src[i] & 255, url_safe)
        let v1 = _b64_dec_char(src[i + 1] & 255, url_safe)
        let v2 = _b64_dec_char(src[i + 2] & 255, url_safe)
        if v0 < 0 || v1 < 0 || v2 < 0 { return -1 }
        if op + 2 > cap { return -1 }
        dst[op] = ((v0 << 2) + (v1 >> 4)) & 255
        dst[op + 1] = (((v1 & 15) << 4) + (v2 >> 2)) & 255
        op += 2
    }
    return op - dst_off
}

/// Strict standard RFC 4648 Base64 decoder. Returns decoded byte count or `-1`.
pub fn base64_decode(s: str, mut dst: u8_buf, dst_off: int) -> int {
    return _base64_decode_impl(s, dst, dst_off, 0)
}

/// RFC 4648 Base64URL decoder (accepts padded or unpadded). Returns byte count or `-1`.
pub fn base64url_decode(s: str, mut dst: u8_buf, dst_off: int) -> int {
    return _base64_decode_impl(s, dst, dst_off, 1)
}

// ===========================================================================
// Hex Codec (#267)
// ===========================================================================

fn _hex_digit(v: int, upper: int) -> int {
    let d = v & 15
    if d < 10 { return 48 + d }
    if upper != 0 { return 55 + d }
    return 87 + d
}

fn _hex_nibble(c: int) -> int {
    if c >= 48 && c <= 57 { return c - 48 }
    if c >= 65 && c <= 70 { return c - 55 }
    if c >= 97 && c <= 102 { return c - 87 }
    return -1
}

fn _hex_encode_impl(src: u8_buf, off: int, n: int, upper: int) -> str {
    if off < 0 || n < 0 || off + n > len(src) { return "" }
    if n == 0 { return "" }
    mut out = u8_buf(n * 2)
    mut i = 0
    while i < n {
        let b = src[off + i] & 255
        out[i * 2] = _hex_digit(b >> 4, upper)
        out[i * 2 + 1] = _hex_digit(b, upper)
        i += 1
    }
    return str_from_u8(out, 0, n * 2)
}

/// Encodes `src[off..off+n]` as lowercase hexadecimal.
pub fn hex_encode(src: u8_buf, off: int, n: int) -> str {
    return _hex_encode_impl(src, off, n, 0)
}

/// Encodes `src[off..off+n]` as uppercase hexadecimal.
pub fn hex_encode_upper(src: u8_buf, off: int, n: int) -> str {
    return _hex_encode_impl(src, off, n, 1)
}

/// Decodes even-length hexadecimal string `s` (case-insensitive) into `dst[dst_off..]`.
/// Returns decoded byte count or `-1` on invalid input/overflow.
pub fn hex_decode(s: str, mut dst: u8_buf, dst_off: int) -> int {
    let n = len(s)
    if dst_off < 0 || (n % 2) != 0 { return -1 }
    let out_n = n / 2
    if dst_off + out_n > len(dst) { return -1 }
    if out_n == 0 { return 0 }
    mut src = u8_buf(n)
    u8_write_str(src, 0, s)
    mut i = 0
    while i < out_n {
        let hi = _hex_nibble(src[i * 2] & 255)
        let lo = _hex_nibble(src[i * 2 + 1] & 255)
        if hi < 0 || lo < 0 { return -1 }
        dst[dst_off + i] = (hi << 4) + lo
        i += 1
    }
    return out_n
}
