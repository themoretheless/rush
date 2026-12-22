// RFC 3986 URL Encode / Decode (Pure Rush)

pub fn url_is_unreserved(c: int) -> int {
    if c >= 65 && c <= 90 { return 1 }
    if c >= 97 && c <= 122 { return 1 }
    if c >= 48 && c <= 57 { return 1 }
    if c == 45 || c == 46 || c == 95 || c == 126 { return 1 }
    return 0
}

fn _url_hex_upper(v: int) -> int {
    if v < 10 { return 48 + v }
    return 55 + v
}

pub fn url_encode_into(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int
) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off { return encoding_err_cap() }
    if dst_off < 0 || dst_off > len(dst) { return encoding_err_cap() }
    if n == 0 { return 0 }
    let dcap = len(dst)
    mut w = dst_off
    mut i = 0
    while i < n {
        let c = src[off + i] & 255
        if url_is_unreserved(c) != 0 {
            if w + 1 > dcap { return encoding_err_cap() }
            dst[w] = c
            w += 1
        } else {
            if w + 3 > dcap { return encoding_err_cap() }
            dst[w] = 37
            dst[w + 1] = _url_hex_upper((c >> 4) & 15)
            dst[w + 2] = _url_hex_upper(c & 15)
            w += 3
        }
        i += 1
    }
    return w - dst_off
}

pub fn url_encode(s: str) -> str {
    let n = len(s)
    if n <= 0 { return "" }
    mut src = u8_buf(n + 4)
    let _w = u8_write_str(src, 0, s)
    mut dst = u8_buf(n * 3 + 4)
    let ol = url_encode_into(src, 0, n, dst, 0)
    if ol <= 0 { return "" }
    return str_from_u8(dst, 0, ol)
}


pub fn url_hex_val(c: int) -> int {
    if c >= 48 && c <= 57 { return c - 48 }
    if c >= 65 && c <= 70 { return c - 55 }
    if c >= 97 && c <= 102 { return c - 87 }
    return -1
}

pub fn url_decode_into(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int
) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off { return encoding_err_cap() }
    if dst_off < 0 || dst_off > len(dst) { return encoding_err_cap() }
    if n == 0 { return 0 }
    let dcap = len(dst)
    mut i = 0
    mut w = dst_off
    if dst_off >= 0 && dst_off <= dcap && n <= dcap - dst_off {
        while i < n {
            let c = src[off + i] & 255
            if c == 37 && i + 2 < n {
                let hi = url_hex_val(src[off + i + 1] & 255)
                let lo = url_hex_val(src[off + i + 2] & 255)
                if hi >= 0 && lo >= 0 {
                    dst[w] = (hi << 4) + lo
                    w += 1
                    i += 3
                    continue
                }
            }
            if c == 43 {
                dst[w] = 32
            } else {
                dst[w] = c
            }
            w += 1
            i += 1
        }
        return w - dst_off
    }
    while i < n {
        let c = src[off + i] & 255
        if c == 37 && i + 2 < n {
            let hi = url_hex_val(src[off + i + 1] & 255)
            let lo = url_hex_val(src[off + i + 2] & 255)
            if hi >= 0 && lo >= 0 {
                if w + 1 > dcap { return encoding_err_cap() }
                dst[w] = (hi << 4) + lo
                w += 1
                i += 3
                continue
            }
        }
        if w + 1 > dcap { return encoding_err_cap() }
        if c == 43 {
            dst[w] = 32
        } else {
            dst[w] = c
        }
        w += 1
        i += 1
    }
    return w - dst_off
}

// Decodes form data: `+` is a space and a `%` without two hex digits stays as
// it is. `url_decode` of `std/collections.r` follows RFC 3986 instead: `+` stays
// and a broken escape is an error.
pub fn url_decode(s: str) -> str {
    let n = len(s)
    if n <= 0 { return "" }
    mut src = u8_buf(n + 4)
    let _w = u8_write_str(src, 0, s)
    mut dst = u8_buf(n + 4)
    let dl = url_decode_into(src, 0, n, dst, 0)
    if dl <= 0 { return "" }
    return str_from_u8(dst, 0, dl)
}

