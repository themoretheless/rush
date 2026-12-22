// RFC 4648 Base64 Encoder (Pure Rush)

fn _b64_char(v: int) -> int {
    if v < 26 { return 65 + v }
    if v < 52 { return 71 + v }
    if v < 62 { return v - 4 }
    if v == 62 { return 43 }
    return 47
}

pub fn base64_encode_into(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int
) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off { return encoding_err_cap() }
    if dst_off < 0 || dst_off > len(dst) { return encoding_err_cap() }
    if n == 0 { return 0 }
    if n > 6917529027641081853 { return encoding_err_cap() }
    let groups = (n - 1) / 3 + 1
    let need = groups * 4
    if need > len(dst) - dst_off { return encoding_err_cap() }
    mut i = 0
    mut w = dst_off
    let full_end = n - 2
    while i < full_end {
        let b0 = src[off + i] & 255
        let b1 = src[off + i + 1] & 255
        let b2 = src[off + i + 2] & 255
        let triple = (b0 << 16) + (b1 << 8) + b2
        dst[w] = _b64_char((triple >> 18) & 63)
        dst[w + 1] = _b64_char((triple >> 12) & 63)
        dst[w + 2] = _b64_char((triple >> 6) & 63)
        dst[w + 3] = _b64_char(triple & 63)
        i += 3
        w += 4
    }
    let rem = n - i
    if rem == 1 {
        let b0 = src[off + i] & 255
        dst[w] = _b64_char((b0 >> 2) & 63)
        dst[w + 1] = _b64_char((b0 & 3) << 4)
        dst[w + 2] = 61
        dst[w + 3] = 61
        w += 4
    } else if rem == 2 {
        let b0 = src[off + i] & 255
        let b1 = src[off + i + 1] & 255
        let triple = (b0 << 16) + (b1 << 8)
        dst[w] = _b64_char((triple >> 18) & 63)
        dst[w + 1] = _b64_char((triple >> 12) & 63)
        dst[w + 2] = _b64_char((triple >> 6) & 63)
        dst[w + 3] = 61
        w += 4
    }
    return w - dst_off
}

pub fn base64_encode(s: str) -> str {
    let n = len(s)
    if n <= 0 { return "" }
    mut src = u8_buf(n + 4)
    let _w = u8_write_str(src, 0, s)
    mut dst = u8_buf(((n + 2) / 3) * 4 + 4)
    let out_len = base64_encode_into(src, 0, n, dst, 0)
    if out_len <= 0 { return "" }
    return str_from_u8(dst, 0, out_len)
}

