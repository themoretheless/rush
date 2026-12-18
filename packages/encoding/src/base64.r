// RFC 4648 Base64 Encoder (Pure Rush)

pub fn base64_encode_into(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int
) -> int {
    if n <= 0 { return 0 }
    let need = ((n + 2) / 3) * 4
    if dst_off + need > len(dst) { return -106 }
    mut alpha = u8_buf(68)
    let _wa = u8_write_str(alpha, 0, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
    mut i = 0
    mut w = dst_off
    while i < n {
        let b0 = src[off + i] & 255
        mut b1 = 0
        mut b2 = 0
        let has1 = i + 1 < n
        let has2 = i + 2 < n
        if has1 { b1 = src[off + i + 1] & 255 }
        if has2 { b2 = src[off + i + 2] & 255 }
        let triple = (b0 << 16) + (b1 << 8) + b2
        dst[w] = alpha[(triple >> 18) & 63]
        dst[w + 1] = alpha[(triple >> 12) & 63]
        if has1 {
            dst[w + 2] = alpha[(triple >> 6) & 63]
        } else {
            dst[w + 2] = 61
        }
        if has2 {
            dst[w + 3] = alpha[triple & 63]
        } else {
            dst[w + 3] = 61
        }
        i += 3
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

