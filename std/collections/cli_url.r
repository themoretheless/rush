
// ===========================================================================
// CLI Flag Helpers (#273)
// ===========================================================================

/// Returns `1` if `arg` is a short/long CLI flag (`-x`, `--name`, `--k=v`).
pub fn cli_is_flag(arg: str) -> int {
    let n = len(arg)
    if n < 2 { return 0 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, arg)
    if b[0] != 45 { return 0 }
    if n == 2 && b[1] == 45 { return 0 }
    return 1
}

/// Extracts flag name (`"--port=8080"` -> `"port"`, `"-v"` -> `"v"`, positional -> `""`).
pub fn cli_flag_name(arg: str) -> str {
    if cli_is_flag(arg) == 0 { return "" }
    let n = len(arg)
    mut b = u8_buf(n)
    u8_write_str(b, 0, arg)
    mut start = 1
    if n >= 3 && b[1] == 45 { start = 2 }
    mut end = start
    while end < n && b[end] != 61 { end += 1 }
    return str_from_u8(b, start, end - start)
}

/// Extracts flag inline value (`"--port=8080"` -> `"8080"`, otherwise `""`).
pub fn cli_flag_val(arg: str) -> str {
    if cli_is_flag(arg) == 0 { return "" }
    let n = len(arg)
    mut b = u8_buf(n)
    u8_write_str(b, 0, arg)
    mut i = 0
    while i < n {
        if b[i] == 61 {
            return str_from_u8(b, i + 1, n - (i + 1))
        }
        i += 1
    }
    return ""
}

// ===========================================================================
// RFC 3986 URL Percent-Encoding / Decoding (#274)
// ===========================================================================

fn _url_is_unreserved(c: int) -> int {
    if c >= 65 && c <= 90 { return 1 }
    if c >= 97 && c <= 122 { return 1 }
    if c >= 48 && c <= 57 { return 1 }
    if c == 45 || c == 95 || c == 46 || c == 126 { return 1 }
    return 0
}

/// Percent-encodes `s` per RFC 3986 using uppercase `%XX` for non-unreserved bytes.
pub fn url_encode(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut out = bytes_buf_with_cap(n * 2)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if _url_is_unreserved(c) != 0 {
            bytes_buf_push_u8(out, c)
        } else {
            bytes_buf_push_u8(out, 37)
            bytes_buf_push_u8(out, _hex_digit(c >> 4, 1))
            bytes_buf_push_u8(out, _hex_digit(c, 1))
        }
        i += 1
    }
    return bytes_buf_to_str(out)
}

/// Decodes RFC 3986 `%XX` sequences in `s`. Sets `out_ok[0] = 1` on success, `0` on invalid `%`.
pub fn url_decode(s: str, mut out_ok: i64_buf) -> str {
    out_ok[0] = 0
    let n = len(s)
    if n == 0 { out_ok[0] = 1; return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut out = bytes_buf_with_cap(n)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c == 37 {
            if i + 2 >= n { return "" }
            let hi = _hex_nibble(b[i + 1] & 255)
            let lo = _hex_nibble(b[i + 2] & 255)
            if hi < 0 || lo < 0 { return "" }
            bytes_buf_push_u8(out, (hi << 4) + lo)
            i += 3
        } else {
            bytes_buf_push_u8(out, c)
            i += 1
        }
    }
    out_ok[0] = 1
    return bytes_buf_to_str(out)
}

