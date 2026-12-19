// mail/header — RFC 5322 Headers, Folding/Unfolding, RFC 2047 Encoded-Words, RFC 2231 Params, Dates, Message-ID & List-* Headers.

// RFC 2047 Encoded-Word Codec (`=?UTF-8?B|Q?...?=`)
pub fn mail_rfc2047_encode_b(text: str) -> str {
    let n = len(text)
    if n <= 0 { return "" }
    mut sb = u8_buf(n + 4)
    let _w = u8_write_str(sb, 0, text)
    // "=?UTF-8?B?" (10) + "?=" (2) = 12 overhead; max 75 chars -> max 60 b64 chars -> max 45 raw bytes
    mut out = mail_buf_new(n * 2 + 32)
    mut pos = 0
    mut first = 1
    while pos < n {
        mut end = pos + 45
        if end > n { end = n }
        else {
            // Back up to UTF-8 character boundary (do not split continuation byte 10xxxxxx)
            while end > pos && ((sb[end] & 192) == 128) {
                end -= 1
            }
            if end == pos { end = pos + 45 }
        }
        if first == 0 {
            mail_buf_push_crlf(out)
            mail_buf_push(out, 32)
        }
        first = 0
        mail_buf_push_str(out, "=?UTF-8?B?")
        mail_buf_push_str(out, mail_b64_encode(sb, pos, end - pos))
        mail_buf_push_str(out, "?=")
        pos = end
    }
    return mail_buf_to_str(out)
}

fn mail_rfc2047_q_safe(ch: int) -> int {
    let c = ch & 255
    if (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) { return 1 }
    if c == 33 || c == 42 || c == 43 || c == 45 || c == 47 { return 1 } // ! * + - /
    return 0
}

pub fn mail_rfc2047_encode_q(text: str) -> str {
    let n = len(text)
    if n <= 0 { return "" }
    mut sb = u8_buf(n + 4)
    let _w = u8_write_str(sb, 0, text)
    mut out = mail_buf_new(n * 3 + 32)
    mut pos = 0
    mut first = 1
    while pos < n {
        if first == 0 {
            mail_buf_push_crlf(out)
            mail_buf_push(out, 32)
        }
        first = 0
        mail_buf_push_str(out, "=?UTF-8?Q?")
        mut line_len = 10
        while pos < n {
            // Check how many bytes next UTF-8 char needs when Q-encoded
            mut char_bytes = 1
            let b0 = sb[pos] & 255
            if b0 >= 194 && b0 <= 223 && pos + 2 <= n { char_bytes = 2 }
            else if b0 >= 224 && b0 <= 239 && pos + 3 <= n { char_bytes = 3 }
            else if b0 >= 240 && b0 <= 244 && pos + 4 <= n { char_bytes = 4 }
            mut enc_need = 0
            mut k = 0
            while k < char_bytes {
                let c = sb[pos + k] & 255
                if c == 32 || mail_rfc2047_q_safe(c) != 0 { enc_need += 1 } else { enc_need += 3 }
                k += 1
            }
            if line_len > 10 && line_len + enc_need + 2 > 75 { break }
            k = 0
            while k < char_bytes {
                let c = sb[pos + k] & 255
                if c == 32 { mail_buf_push(out, 95) } // '_'
                else if mail_rfc2047_q_safe(c) != 0 { mail_buf_push(out, c) }
                else {
                    mail_buf_push(out, 61) // '='
                    mail_buf_push_hex_byte(out, c)
                }
                k += 1
            }
            line_len += enc_need
            pos += char_bytes
        }
        mail_buf_push_str(out, "?=")
    }
    return mail_buf_to_str(out)
}

pub fn mail_rfc2047_encode(text: str) -> str {
    let n = len(text)
    if n <= 0 { return "" }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, text)
    mut needs = 0
    mut non_ascii = 0
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c >= 128 { needs = 1; non_ascii += 1 }
        else if c < 32 && c != 9 { needs = 1 }
        else if c == 127 { needs = 1 }
        i += 1
    }
    if needs == 0 {
        if mail_str_contains_ci(text, "=?") != 0 { needs = 1 }
    }
    if needs == 0 { return text }
    if non_ascii * 3 > n { return mail_rfc2047_encode_b(text) }
    return mail_rfc2047_encode_q(text)
}

// Transcodes raw bytes of a given charset (UTF-8, US-ASCII, ISO-8859-1/latin1) into UTF-8 in `out`.
fn mail_transcode_to_utf8(src: u8_buf, off: int, n: int, charset: str, mut out: MailBuf) {
    let cs = mail_str_lower(charset)
    if mail_str_eq(cs, "iso-8859-1") != 0 || mail_str_eq(cs, "latin1") != 0 || mail_str_eq(cs, "iso8859-1") != 0 || mail_str_eq(cs, "latin-1") != 0 {
        mut i = 0
        while i < n {
            let b = src[off + i] & 255
            if b < 128 { mail_buf_push(out, b) }
            else { let _e = mail_utf8_encode_one(b, out) }
            i += 1
        }
        return 0
    }
    mail_buf_push_slice(out, src, off, n)
    return 0
}

fn mail_rfc2047_decode_one(src: u8_buf, start: int, end: int, mut out: MailBuf) -> int {
    // Returns index right after "?=" if valid encoded-word, or -1 if not.
    if end - start < 8 { return -1 }
    if (src[start] & 255) != 61 || (src[start + 1] & 255) != 63 { return -1 }
    let q1 = u8_find_byte(src, start + 2, end, 63)
    if q1 < 0 || q1 + 3 >= end { return -1 }
    let enc_ch = mail_ascii_upper(src[q1 + 1])
    if (enc_ch != 66 && enc_ch != 81) || (src[q1 + 2] & 255) != 63 { return -1 }
    let q2 = u8_find_byte(src, q1 + 3, end, 63)
    if q2 < 0 || q2 + 1 >= end || (src[q2 + 1] & 255) != 61 { return -1 }

    mut charset = str_from_u8(src, start + 2, q1 - (start + 2))
    // Strip RFC 2231 language tag inside charset (`UTF-8*en`)
    mut csb = u8_buf(len(charset) + 2)
    let _wc = u8_write_str(csb, 0, charset)
    let star = u8_find_byte(csb, 0, len(charset), 42)
    if star >= 0 { charset = str_from_u8(csb, 0, star) }

    let payload_off = q1 + 3
    let payload_len = q2 - payload_off
    mut tmp = mail_buf_new(payload_len + 8)
    if enc_ch == 66 {
        let dn = pem_b64_decode_into(src, payload_off, payload_len, tmp.data, 0)
        if dn < 0 { return -1 }
        tmp.len = dn
    } else {
        mut i = payload_off
        while i < q2 {
            let c = src[i] & 255
            if c == 95 { mail_buf_push(tmp, 32); i += 1 }
            else if c == 61 && i + 2 < q2 {
                let hi = mail_hex_val(src[i + 1])
                let lo = mail_hex_val(src[i + 2])
                if hi >= 0 && lo >= 0 {
                    mail_buf_push(tmp, ((hi << 4) + lo) & 255)
                    i += 3
                } else {
                    mail_buf_push(tmp, c)
                    i += 1
                }
            } else {
                mail_buf_push(tmp, c)
                i += 1
            }
        }
    }
    mail_transcode_to_utf8(tmp.data, 0, tmp.len, charset, out)
    return q2 + 2
}

pub fn mail_rfc2047_decode(s: str) -> str {
    let n = len(s)
    if n <= 0 { return "" }
    mut src = u8_buf(n + 4)
    let _w = u8_write_str(src, 0, s)
    mut out = mail_buf_new(n + 8)
    mut pos = 0
    mut prev_was_ew = 0
    mut pending_ws_start = -1

    while pos < n {
        let c = src[pos] & 255
        if prev_was_ew != 0 && (c == 32 || c == 9 || c == 13 || c == 10) {
            if pending_ws_start < 0 { pending_ws_start = pos }
            pos += 1
            continue
        }
        if c == 61 && pos + 1 < n && (src[pos + 1] & 255) == 63 {
            let next_p = mail_rfc2047_decode_one(src, pos, n, out)
            if next_p > pos {
                // RFC 2047 §6.2: collapse linear whitespace between adjacent encoded-words
                pending_ws_start = -1
                prev_was_ew = 1
                pos = next_p
                continue
            }
        }
        if pending_ws_start >= 0 {
            mail_buf_push_slice(out, src, pending_ws_start, pos - pending_ws_start)
            pending_ws_start = -1
        }
        mail_buf_push(out, c)
        prev_was_ew = 0
        pos += 1
    }
    if pending_ws_start >= 0 {
        mail_buf_push_slice(out, src, pending_ws_start, n - pending_ws_start)
    }
    return mail_buf_to_str(out)
}

// RFC 2231 parameter encoding & decoding (`filename*=UTF-8''...`)
fn mail_rfc2231_attr_char(ch: int) -> int {
    let c = ch & 255
    if mail_ascii_is_alnum(c) != 0 { return 1 }
    if c == 33 || c == 35 || c == 36 || c == 38 || c == 43 || c == 45 || c == 46 || c == 94 || c == 95 || c == 96 || c == 124 || c == 126 {
        return 1
    }
    return 0
}

pub fn mail_rfc2231_encode_param(name: str, value: str) -> str {
    let vn = len(value)
    mut vb = u8_buf(vn + 4)
    if vn > 0 { let _w = u8_write_str(vb, 0, value) }
    mut needs_ext = 0
    mut i = 0
    while i < vn {
        let c = vb[i] & 255
        if c >= 128 || c < 32 || c == 127 || c == 34 || c == 92 { needs_ext = 1; break }
        i += 1
    }
    if needs_ext == 0 && len(name) + vn + 4 <= 78 {
        return mail_cat4(name, mail_cat2("=", mail_qt()), value, mail_qt())
    }
    mut pct = mail_buf_new(vn * 3 + 16)
    i = 0
    while i < vn {
        let c = vb[i] & 255
        if mail_rfc2231_attr_char(c) != 0 {
            mail_buf_push(pct, c)
        } else {
            mail_buf_push(pct, 37) // '%'
            mail_buf_push_hex_byte(pct, c)
        }
        i += 1
    }
    if len(name) + 10 + pct.len <= 78 {
        return mail_cat3(name, "*=UTF-8''", mail_buf_to_str(pct))
    }
    // Emit RFC 2231 continuations (`name*0*=UTF-8''...; name*1*=...`)
    mut out = mail_buf_new(pct.len + 64)
    mut chunk_idx = 0
    mut p = 0
    while p < pct.len {
        if chunk_idx > 0 { mail_buf_push_str(out, "; ") }
        mail_buf_push_str(out, name)
        mail_buf_push(out, 42)
        mail_buf_push_int(out, chunk_idx)
        mail_buf_push_str(out, "*=")
        mut budget = 56
        if chunk_idx == 0 {
            mail_buf_push_str(out, "UTF-8''")
            budget = 48
        }
        mut end = p + budget
        if end > pct.len { end = pct.len }
        else {
            // Do not split %XX escape
            if end >= 2 && (pct.data[end - 1] & 255) == 37 { end -= 1 }
            else if end >= 3 && (pct.data[end - 2] & 255) == 37 { end -= 2 }
        }
        mail_buf_push_slice(out, pct.data, p, end - p)
        p = end
        chunk_idx += 1
    }
    return mail_buf_to_str(out)
}

pub fn mail_rfc2231_decode_value(raw: str) -> str {
    let n = len(raw)
    if n <= 0 { return "" }
    mut b = u8_buf(n + 4)
    let _w = u8_write_str(b, 0, raw)
    mut charset = "utf-8"
    mut start = 0
    let sq1 = u8_find_byte(b, 0, n, 39) // '\''
    if sq1 >= 0 {
        let sq2 = u8_find_byte(b, sq1 + 1, n, 39)
        if sq2 > sq1 {
            charset = str_from_u8(b, 0, sq1)
            start = sq2 + 1
        }
    }
    mut tmp = mail_buf_new(n + 4)
    mut i = start
    while i < n {
        let c = b[i] & 255
        if c == 37 && i + 2 < n {
            let hi = mail_hex_val(b[i + 1])
            let lo = mail_hex_val(b[i + 2])
            if hi >= 0 && lo >= 0 {
                mail_buf_push(tmp, ((hi << 4) + lo) & 255)
                i += 3
                continue
            }
        }
        mail_buf_push(tmp, c)
        i += 1
    }
    mut out = mail_buf_new(tmp.len * 2 + 4)
    mail_transcode_to_utf8(tmp.data, 0, tmp.len, charset, out)
    return mail_buf_to_str(out)
}

// RFC 5322 §2.2.3 Header folding and unfolding
pub fn mail_header_unfold(val: str) -> str {
    let n = len(val)
    if n <= 0 { return "" }
    mut b = u8_buf(n + 4)
    let _w = u8_write_str(b, 0, val)
    mut out = mail_buf_new(n + 4)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c == 13 && i + 1 < n && (b[i + 1] & 255) == 10 {
            if i + 2 < n && ((b[i + 2] & 255) == 32 || (b[i + 2] & 255) == 9) {
                mail_buf_push(out, b[i + 2] & 255)
                i += 3
            } else {
                i += 2
            }
        } else if c == 10 {
            if i + 1 < n && ((b[i + 1] & 255) == 32 || (b[i + 1] & 255) == 9) {
                mail_buf_push(out, b[i + 1] & 255)
                i += 2
            } else {
                i += 1
            }
        } else {
            mail_buf_push(out, c)
            i += 1
        }
    }
    return mail_str_trim(mail_buf_to_str(out))
}

pub fn mail_header_fold(name: str, val: str, max_col0: int, mut out: MailBuf) {
    if mail_header_name_valid(name) == 0 || mail_header_val_has_injection(val) != 0 {
        return 0
    }
    mut max_col = max_col0
    if max_col < 20 { max_col = 78 }
    if max_col > 998 { max_col = 998 }
    mail_buf_push_str(out, name)
    mail_buf_push(out, 58) // ':'
    mail_buf_push(out, 32) // ' '
    let vn = len(val)
    if vn == 0 {
        mail_buf_push_crlf(out)
        return 0
    }
    mut vb = u8_buf(vn + 4)
    let _w = u8_write_str(vb, 0, val)
    mut col = len(name) + 2
    mut pos = 0
    mut last_ws_out = -1
    mut last_ws_in = -1
    while pos < vn {
        let c = vb[pos] & 255
        if c == 13 && pos + 1 < vn && (vb[pos + 1] & 255) == 10 {
            // Preserve existing intentional CRLF fold
            mail_buf_push_crlf(out)
            pos += 2
            col = 0
            last_ws_out = -1
            last_ws_in = -1
            continue
        }
        if c == 32 || c == 9 {
            last_ws_out = out.len
            last_ws_in = pos
        }
        if col >= max_col && last_ws_out >= 0 && last_ws_in >= 0 {
            // Fold at last whitespace by inserting CRLF before the WSP char
            let tail_len = out.len - last_ws_out
            mail_buf_grow(out, 2)
            mut k = tail_len - 1
            while k >= 0 {
                out.data[last_ws_out + 2 + k] = out.data[last_ws_out + k]
                k -= 1
            }
            out.data[last_ws_out] = 13
            out.data[last_ws_out + 1] = 10
            out.len += 2
            col = tail_len
            last_ws_out = -1
            last_ws_in = -1
        }
        mail_buf_push(out, c)
        col += 1
        pos += 1
    }
    mail_buf_push_crlf(out)
    return 0
}

// Header collection (`MailHeaders`)
struct MailHeaders {
    pool: MailBuf,
    // stride 4: name_off, name_len, val_off, val_len
    spans: i64_buf,
    count: int,
    cap: int,
}

pub fn mail_headers_new() -> MailHeaders {
    return MailHeaders {
        pool: mail_buf_new(512),
        spans: i64_buf(32 * 4),
        count: 0,
        cap: 32,
    }
}

fn mail_headers_grow(mut h: MailHeaders) {
    if h.count < h.cap { return 0 }
    let nc = h.cap * 2
    mut ns = i64_buf(nc * 4)
    mut i = 0
    while i < h.count * 4 { ns[i] = h.spans[i]; i += 1 }
    h.spans = ns
    h.cap = nc
    return 0
}

fn mail_header_name_valid(name: str) -> int {
    let n = len(name)
    if n <= 0 { return 0 }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, name)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        // RFC 5322 ftext: 33..126 except ':' (58)
        if c < 33 || c > 126 || c == 58 { return 0 }
        i += 1
    }
    return 1
}

fn mail_header_val_has_injection(val: str) -> int {
    let n = len(val)
    if n <= 0 { return 0 }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, val)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c == 0 { return 1 }
        if c == 13 {
            // Allow only valid RFC 5322 folding: CRLF followed by SP or TAB
            if i + 2 >= n || (b[i + 1] & 255) != 10 { return 1 }
            let next_c = b[i + 2] & 255
            if next_c != 32 && next_c != 9 { return 1 }
            i += 3
            continue
        }
        if c == 10 { return 1 }
        i += 1
    }
    return 0
}

pub fn mail_headers_add(mut h: MailHeaders, name: str, val: str) -> int {
    if mail_header_name_valid(name) == 0 { return mail_err_injection() }
    if mail_header_val_has_injection(val) != 0 { return mail_err_injection() }
    mail_headers_grow(h)
    let base = h.count * 4
    h.spans[base] = h.pool.len
    h.spans[base + 1] = len(name)
    mail_buf_push_str(h.pool, name)
    h.spans[base + 2] = h.pool.len
    h.spans[base + 3] = len(val)
    mail_buf_push_str(h.pool, val)
    h.count += 1
    return 0
}

// Raw insert used by parser for already-delimited wire headers (unfolded/raw preserved)
pub fn mail_headers_add_raw(mut h: MailHeaders, name: str, raw_val: str) {
    mail_headers_grow(h)
    let base = h.count * 4
    h.spans[base] = h.pool.len
    h.spans[base + 1] = len(name)
    mail_buf_push_str(h.pool, name)
    h.spans[base + 2] = h.pool.len
    h.spans[base + 3] = len(raw_val)
    mail_buf_push_str(h.pool, raw_val)
    h.count += 1
    return 0
}

pub fn mail_headers_count(h: MailHeaders) -> int {
    return h.count
}

pub fn mail_headers_name_at(h: MailHeaders, idx: int) -> str {
    if idx < 0 || idx >= h.count { return "" }
    let base = idx * 4
    return str_from_u8(h.pool.data, h.spans[base], h.spans[base + 1])
}

pub fn mail_headers_val_at(h: MailHeaders, idx: int) -> str {
    if idx < 0 || idx >= h.count { return "" }
    let base = idx * 4
    return str_from_u8(h.pool.data, h.spans[base + 2], h.spans[base + 3])
}

pub fn mail_headers_get(h: MailHeaders, name: str) -> str {
    mut i = 0
    while i < h.count {
        let base = i * 4
        if mail_buf_eq_ci_str(h.pool.data, h.spans[base], h.spans[base + 1], name) != 0 {
            return str_from_u8(h.pool.data, h.spans[base + 2], h.spans[base + 3])
        }
        i += 1
    }
    return ""
}

pub fn mail_headers_get_unfolded(h: MailHeaders, name: str) -> str {
    return mail_header_unfold(mail_headers_get(h, name))
}

pub fn mail_headers_get_all_count(h: MailHeaders, name: str) -> int {
    mut cnt = 0
    mut i = 0
    while i < h.count {
        let base = i * 4
        if mail_buf_eq_ci_str(h.pool.data, h.spans[base], h.spans[base + 1], name) != 0 {
            cnt += 1
        }
        i += 1
    }
    return cnt
}

pub fn mail_headers_remove(mut h: MailHeaders, name: str) {
    mut w = 0
    mut i = 0
    while i < h.count {
        let base = i * 4
        if mail_buf_eq_ci_str(h.pool.data, h.spans[base], h.spans[base + 1], name) == 0 {
            if w != i {
                let wb = w * 4
                h.spans[wb] = h.spans[base]
                h.spans[wb + 1] = h.spans[base + 1]
                h.spans[wb + 2] = h.spans[base + 2]
                h.spans[wb + 3] = h.spans[base + 3]
            }
            w += 1
        }
        i += 1
    }
    h.count = w
    return 0
}

pub fn mail_headers_set(mut h: MailHeaders, name: str, val: str) -> int {
    if mail_header_name_valid(name) == 0 { return mail_err_injection() }
    if mail_header_val_has_injection(val) != 0 { return mail_err_injection() }
    mail_headers_remove(h, name)
    return mail_headers_add(h, name, val)
}

// Parses RFC 5322 header section from raw[off..off+n].
// Stores byte offset (relative to `off`) of start of message body in out_body_off[0].
pub fn mail_headers_parse(raw: u8_buf, off: int, n: int, mut out_body_off: i64_buf) -> MailHeaders {
    mut h = mail_headers_new()
    if n <= 0 || off < 0 || off + n > len(raw) {
        out_body_off[0] = 0
        return h
    }
    let end = off + n
    mut hdr_end = mail_find_crlfcrlf(raw, off, end)
    mut body_rel = n
    if hdr_end >= 0 {
        body_rel = (hdr_end + 4) - off
    } else {
        // Also support LF-only separator for local files
        mut lp = off
        while lp < end - 1 {
            if (raw[lp] & 255) == 10 && (raw[lp + 1] & 255) == 10 {
                hdr_end = lp
                body_rel = (lp + 2) - off
                break
            }
            lp += 1
        }
        if hdr_end < 0 { hdr_end = end }
    }
    // Check if message starts with empty header block ("\r\n...")
    if end - off >= 2 && (raw[off] & 255) == 13 && (raw[off + 1] & 255) == 10 {
        out_body_off[0] = 2
        return h
    }
    if (raw[off] & 255) == 10 {
        out_body_off[0] = 1
        return h
    }
    out_body_off[0] = body_rel

    mut cur_name = ""
    mut cur_val = mail_buf_new(128)
    mut has_cur = 0
    mut p = off
    while p < hdr_end {
        mut eol = mail_find_crlf(raw, p, hdr_end)
        mut next_p = hdr_end
        if eol >= 0 {
            next_p = eol + 2
        } else {
            let lf = u8_find_byte(raw, p, hdr_end, 10)
            if lf >= 0 { eol = lf; next_p = lf + 1 }
            else { eol = hdr_end }
        }
        if eol == p { break }
        let fc = raw[p] & 255
        if has_cur != 0 && (fc == 32 || fc == 9) {
            // Folded continuation line
            mail_buf_push_crlf(cur_val)
            mail_buf_push_slice(cur_val, raw, p, eol - p)
        } else {
            if has_cur != 0 {
                mail_headers_add_raw(h, cur_name, mail_buf_to_str(cur_val))
                mail_buf_clear(cur_val)
                has_cur = 0
            }
            let col = u8_find_byte(raw, p, eol, 58)
            if col > p {
                cur_name = mail_str_trim(str_from_u8(raw, p, col - p))
                mut vs = col + 1
                if vs < eol && (raw[vs] & 255) == 32 { vs += 1 }
                if eol > vs { mail_buf_push_slice(cur_val, raw, vs, eol - vs) }
                has_cur = 1
            }
        }
        p = next_p
    }
    if has_cur != 0 {
        mail_headers_add_raw(h, cur_name, mail_buf_to_str(cur_val))
    }
    return h
}

// RFC 5322 Date format & parse (delegating to packages/time)
pub fn mail_date_format(unix_secs: int, offset_sec: int) -> str {
    let c = time_codec_new()
    let dt = DateTime { unix_secs: unix_secs, nsec: 0, offset_sec: offset_sec }
    return dt_to_rfc2822_str(c, dt)
}

fn mail_obs_zone_to_offset(tz_raw: str) -> str {
    let z = mail_str_upper(tz_raw)
    if mail_str_eq(z, "UT") != 0 || mail_str_eq(z, "GMT") != 0 { return "+0000" }
    if mail_str_eq(z, "EST") != 0 { return "-0500" }
    if mail_str_eq(z, "EDT") != 0 { return "-0400" }
    if mail_str_eq(z, "CST") != 0 { return "-0600" }
    if mail_str_eq(z, "CDT") != 0 { return "-0500" }
    if mail_str_eq(z, "MST") != 0 { return "-0700" }
    if mail_str_eq(z, "MDT") != 0 { return "-0600" }
    if mail_str_eq(z, "PST") != 0 { return "-0800" }
    if mail_str_eq(z, "PDT") != 0 { return "-0700" }
    if len(z) == 1 {
        mut zb = u8_buf(4)
        let _w = u8_write_str(zb, 0, z)
        let ch = zb[0] & 255
        // RFC 5322 §4.3 military zones: single alpha A..Z except J (74) -> -0000
        if ch >= 65 && ch <= 90 && ch != 74 { return "-0000" }
    }
    return tz_raw
}

fn mail_normalize_obs_zone(s: str) -> str {
    let n = len(s)
    if n <= 0 { return s }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, s)
    mut sp = n - 1
    while sp >= 0 && (b[sp] & 255) != 32 { sp -= 1 }
    if sp <= 0 { return s }
    let last_tok = str_from_u8(b, sp + 1, n - (sp + 1))
    let mapped = mail_obs_zone_to_offset(last_tok)
    if mail_str_eq(mapped, last_tok) != 0 { return s }
    return mail_cat2(str_from_u8(b, 0, sp + 1), mapped)
}

pub fn mail_date_parse(date_hdr: str, mut out_unix_off: i64_buf) -> int {
    let unf = mail_header_unfold(date_hdr)
    let n = len(unf)
    if n <= 0 { return -1 }
    mut raw = u8_buf(n + 4)
    let _w = u8_write_str(raw, 0, unf)
    mut clean = mail_buf_new(n + 4)
    // Strip RFC 5322 comments like `(UTC)` or `(PDT)`
    mut cdepth = 0
    mut i = 0
    while i < n {
        let c = raw[i] & 255
        if cdepth > 0 {
            if c == 40 { cdepth += 1 }
            else if c == 41 { cdepth -= 1 }
        } else if c == 40 {
            cdepth = 1
        } else if c == 9 {
            mail_buf_push(clean, 32)
        } else {
            mail_buf_push(clean, c)
        }
        i += 1
    }
    let s = mail_normalize_obs_zone(mail_str_trim(mail_buf_to_str(clean)))
    mut triple = i64_buf(4)
    let rc = dt_parse_rfc2822_str(s, triple)
    if rc != 0 { return rc }
    out_unix_off[0] = triple[0]
    out_unix_off[1] = triple[2]
    return 0
}

// RFC 5322 Message-ID generation (using packages/uuid v7)
pub fn mail_generate_message_id(domain: str) -> str {
    let sg = uuid_shared_new()
    let id = uuid_shared_v7(sg)
    let codec = uuid_codec_new()
    let ustr = uuid_to_str(codec, id)
    mut dom = domain
    if len(dom) == 0 { dom = "localhost" }
    return mail_cat4("<", ustr, "@", mail_cat2(dom, ">"))
}

// Extracts `<id@domain>` entries from In-Reply-To / References headers (RFC 5322 / RFC 5256).
pub fn mail_parse_msg_ids(hdr_val: str) -> MailStrList {
    mut list = mail_str_list_new(8)
    let n = len(hdr_val)
    if n <= 0 { return list }
    mut b = u8_buf(n + 4)
    let _w = u8_write_str(b, 0, hdr_val)
    mut p = 0
    while p < n {
        let lt = u8_find_byte(b, p, n, 60)
        if lt < 0 { break }
        let gt = u8_find_byte(b, lt + 1, n, 62)
        if gt < 0 { break }
        let mid = mail_str_trim(str_from_u8(b, lt + 1, gt - (lt + 1)))
        if len(mid) > 0 { mail_str_list_push(list, mid) }
        p = gt + 1
    }
    return list
}

// RFC 2369 & RFC 8058 One-Click List-Unsubscribe helpers
pub fn mail_headers_set_list_unsubscribe_one_click(mut h: MailHeaders, https_url: str, mailto_url: str) -> int {
    mut val = mail_buf_new(len(https_url) + len(mailto_url) + 16)
    if len(mailto_url) > 0 {
        mail_buf_push(val, 60)
        mail_buf_push_str(val, mailto_url)
        mail_buf_push(val, 62)
    }
    if len(https_url) > 0 {
        if val.len > 0 { mail_buf_push_str(val, ", ") }
        mail_buf_push(val, 60)
        mail_buf_push_str(val, https_url)
        mail_buf_push(val, 62)
    }
    let rc1 = mail_headers_set(h, "List-Unsubscribe", mail_buf_to_str(val))
    if rc1 != 0 { return rc1 }
    if len(https_url) > 0 {
        return mail_headers_set(h, "List-Unsubscribe-Post", "List-Unsubscribe=One-Click")
    }
    return 0
}

// RFC 2919 List-Id header helper
pub fn mail_headers_set_list_id(mut h: MailHeaders, desc: str, list_id: str) -> int {
    if len(desc) > 0 {
        return mail_headers_set(h, "List-Id", mail_cat4(mail_rfc2047_encode(desc), " <", list_id, ">"))
    }
    return mail_headers_set(h, "List-Id", mail_cat3("<", list_id, ">"))
}

// RFC 3834 Auto-Submitted header helper
pub fn mail_headers_set_auto_submitted(mut h: MailHeaders, mode: str) -> int {
    return mail_headers_set(h, "Auto-Submitted", mode)
}
