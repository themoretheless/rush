// RFC 7468 PEM and Base64 Codec (Pure Rush)
// Prefixed pem_b64_* to avoid colliding with packages/encoding base64_* symbols.

fn pem_b64_val(ch: int) -> int {
    if ch >= 65 && ch <= 90 { return ch - 65 }       // A-Z
    if ch >= 97 && ch <= 122 { return ch - 71 }      // a-z (97-71=26)
    if ch >= 48 && ch <= 57 { return ch + 4 }        // 0-9 (48+4=52)
    if ch == 43 { return 62 }                        // +
    if ch == 47 { return 63 }                        // /
    if ch == 61 { return -2 }                        // =
    return -1
}

fn pem_b64_char(v: int) -> int {
    if v < 26 { return 65 + v }
    if v < 52 { return 71 + v }
    if v < 62 { return v - 4 }
    if v == 62 { return 43 }
    return 47
}

pub fn pem_b64_encode_into(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off { return -22 }
    if n == 0 { return 0 }
    let need = ((n + 2) / 3) * 4
    if dst_off < 0 || dst_off + need > len(dst) { return crypto_err_cap() }
    mut i = 0
    mut w = dst_off
    let full_end = n - 2
    while i < full_end {
        let b0 = src[off + i] & 255
        let b1 = src[off + i + 1] & 255
        let b2 = src[off + i + 2] & 255
        let triple = (b0 << 16) + (b1 << 8) + b2
        dst[w] = pem_b64_char((triple >> 18) & 63)
        dst[w + 1] = pem_b64_char((triple >> 12) & 63)
        dst[w + 2] = pem_b64_char((triple >> 6) & 63)
        dst[w + 3] = pem_b64_char(triple & 63)
        i += 3
        w += 4
    }
    let rem = n - i
    if rem == 1 {
        let b0 = src[off + i] & 255
        dst[w] = pem_b64_char((b0 >> 2) & 63)
        dst[w + 1] = pem_b64_char((b0 & 3) << 4)
        dst[w + 2] = 61
        dst[w + 3] = 61
        w += 4
    } else if rem == 2 {
        let b0 = src[off + i] & 255
        let b1 = src[off + i + 1] & 255
        let triple = (b0 << 16) + (b1 << 8)
        dst[w] = pem_b64_char((triple >> 18) & 63)
        dst[w + 1] = pem_b64_char((triple >> 12) & 63)
        dst[w + 2] = pem_b64_char((triple >> 6) & 63)
        dst[w + 3] = 61
        w += 4
    }
    return w - dst_off
}

// Decodes base64 ignoring CR/LF/space/tab. Returns decoded byte count or negative on error.
pub fn pem_b64_decode_into(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off || dst_off < 0 { return -22 }
    mut q0 = 0
    mut q1 = 0
    mut q2 = 0
    mut q3 = 0
    mut qn = 0
    mut w = dst_off
    let dcap = len(dst)
    mut done_pad = 0
    mut i = 0
    while i < n {
        let ch = src[off + i] & 255
        i += 1
        if ch == 10 || ch == 13 || ch == 32 || ch == 9 { continue }
        if done_pad != 0 { return -22 }
        let v = pem_b64_val(ch)
        if v == -1 { return -22 }
        if qn == 0 { q0 = v; qn = 1 }
        else if qn == 1 { q1 = v; qn = 2 }
        else if qn == 2 { q2 = v; qn = 3 }
        else {
            q3 = v
            if q0 < 0 || q1 < 0 { return -22 }
            if w + 1 > dcap { return crypto_err_cap() }
            dst[w] = ((q0 << 2) + (q1 >> 4)) & 255
            w += 1
            if q2 == -2 {
                if q3 != -2 { return -22 }
                done_pad = 1
            } else {
                if w + 1 > dcap { return crypto_err_cap() }
                dst[w] = (((q1 & 15) << 4) + (q2 >> 2)) & 255
                w += 1
                if q3 == -2 {
                    done_pad = 1
                } else {
                    if w + 1 > dcap { return crypto_err_cap() }
                    dst[w] = (((q2 & 3) << 6) + q3) & 255
                    w += 1
                }
            }
            qn = 0
        }
    }
    if qn != 0 { return -22 }
    return w - dst_off
}

// Encodes DER bytes into a PEM block wrapped at 64 chars/line with LF.
pub fn pem_encode(label: str, der: u8_buf, der_off: int, der_len: int) -> str {
    if der_len < 0 || der_off < 0 || der_off > len(der) || der_len > len(der) - der_off { return "" }
    let b64_len = ((der_len + 2) / 3) * 4
    mut b64 = u8_buf(b64_len + 4)
    let enc_n = pem_b64_encode_into(der, der_off, der_len, b64, 0)
    if enc_n < 0 { buf_fill(b64, 0); return "" }

    let ln = len(label)
    let n_lines = (enc_n + 63) / 64
    let cap = 16 + ln + 6 + enc_n + n_lines + 16 + ln + 8
    mut out = u8_buf(cap)
    mut p = u8_write_str(out, 0, "-----BEGIN ")
    p += u8_write_str(out, p, label)
    p += u8_write_str(out, p, "-----")
    out[p] = 10; p += 1

    mut i = 0
    while i < enc_n {
        mut take = enc_n - i
        if take > 64 { take = 64 }
        buf_copy(out, p, b64, i, take)
        p += take
        out[p] = 10; p += 1
        i += take
    }

    p += u8_write_str(out, p, "-----END ")
    p += u8_write_str(out, p, label)
    p += u8_write_str(out, p, "-----")
    out[p] = 10; p += 1
    let res = str_from_u8(out, 0, p)
    buf_fill(b64, 0)
    buf_fill(out, 0)
    return res
}

pub fn pem_encode_str(label: str, raw: str) -> str {
    let n = len(raw)
    mut b = u8_buf(n + 4)
    if n > 0 { let _w = u8_write_str(b, 0, raw) }
    return pem_encode(label, b, 0, n)
}

// Finds the next PEM block starting at `start_pos` in src[0..src_len].
// Writes [body_off, body_len, label_off, label_len, next_off] to out_meta.
// Returns 1 if found, 0 if not found.
fn pem_next_block(src: u8_buf, src_len: int, start_pos: int, mut out_meta: i64_buf) -> int {
    if start_pos >= src_len { return 0 }
    let b = u8_find(src, start_pos, src_len, "-----BEGIN ")
    if b < 0 { return 0 }
    let l_start = b + 11
    let l_end = u8_find(src, l_start, src_len, "-----")
    if l_end < 0 || l_end <= l_start { return 0 }
    let label_len = l_end - l_start
    let body_start = l_end + 5

    let e = u8_find(src, body_start, src_len, "-----END ")
    if e < 0 { return 0 }
    let el_start = e + 9
    let el_end = u8_find(src, el_start, src_len, "-----")
    if el_end < 0 { return 0 }

    if el_end - el_start != label_len { return 0 }
    mut k = 0
    while k < label_len {
        if (src[l_start + k] & 255) != (src[el_start + k] & 255) { return 0 }
        k += 1
    }

    out_meta[0] = body_start
    out_meta[1] = e - body_start
    out_meta[2] = l_start
    out_meta[3] = label_len
    out_meta[4] = el_end + 5
    return 1
}

fn pem_locate_block(src: u8_buf, src_len: int, idx: int, mut out_meta: i64_buf) -> int {
    mut pos = 0
    mut cur = 0
    while pem_next_block(src, src_len, pos, out_meta) != 0 {
        if cur == idx { return 1 }
        cur += 1
        pos = out_meta[4]
    }
    return 0
}

pub fn pem_count_blocks(pem: str) -> int {
    let n = len(pem)
    if n <= 0 { return 0 }
    mut src = u8_buf(n + 4)
    let _w = u8_write_str(src, 0, pem)
    mut meta = i64_buf(6)
    mut pos = 0
    mut cnt = 0
    while pem_next_block(src, n, pos, meta) != 0 {
        cnt += 1
        pos = meta[4]
    }
    return cnt
}

pub fn pem_block_label(pem: str, idx: int) -> str {
    let n = len(pem)
    if n <= 0 || idx < 0 { return "" }
    mut src = u8_buf(n + 4)
    let _w = u8_write_str(src, 0, pem)
    mut meta = i64_buf(6)
    if pem_locate_block(src, n, idx, meta) == 0 { return "" }
    return str_from_u8(src, meta[2], meta[3])
}

// Decodes the idx-th PEM block into out_der.
// Returns decoded byte length (>0), 0 if not found, or negative on error.
pub fn pem_decode_block(pem: str, idx: int, mut out_der: u8_buf, out_off: int) -> int {
    let n = len(pem)
    if n <= 0 || idx < 0 { return 0 }
    mut src = u8_buf(n + 4)
    let _w = u8_write_str(src, 0, pem)
    mut meta = i64_buf(6)
    if pem_locate_block(src, n, idx, meta) == 0 { return 0 }
    return pem_b64_decode_into(src, meta[0], meta[1], out_der, out_off)
}

// Decodes the first PEM block matching want_label (or any block if want_label == "").
pub fn pem_decode_first(pem: str, want_label: str, mut out_der: u8_buf, out_off: int) -> int {
    let n = len(pem)
    if n <= 0 { return 0 }
    mut src = u8_buf(n + 4)
    let _w = u8_write_str(src, 0, pem)
    let wl = len(want_label)
    mut meta = i64_buf(6)
    mut pos = 0
    while pem_next_block(src, n, pos, meta) != 0 {
        if wl == 0 {
            return pem_b64_decode_into(src, meta[0], meta[1], out_der, out_off)
        }
        if meta[3] == wl && u8_eq(src, meta[2], wl, want_label) != 0 {
            return pem_b64_decode_into(src, meta[0], meta[1], out_der, out_off)
        }
        pos = meta[4]
    }
    return 0
}
