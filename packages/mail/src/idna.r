// mail/idna — UTF-8 codec, RFC 3492 Punycode, IDNA2008 (RFC 5890-5895) & IMAP Modified UTF-7 (RFC 3501 §5.1.3).

// Decodes one UTF-8 scalar value from buf[off..end].
// Sets out_len[0] to byte length (1..4). Returns codepoint or -1 on invalid UTF-8 (overlong/surrogate/>0x10FFFF).
pub fn mail_utf8_decode_one(buf: u8_buf, off: int, end: int, mut out_len: i64_buf) -> int {
    if off >= end || off < 0 { out_len[0] = 0; return -1 }
    let b0 = buf[off] & 255
    if b0 < 128 {
        out_len[0] = 1
        return b0
    }
    if b0 >= 194 && b0 <= 223 {
        if off + 2 > end { out_len[0] = 1; return -1 }
        let b1 = buf[off + 1] & 255
        if (b1 & 192) != 128 { out_len[0] = 1; return -1 }
        out_len[0] = 2
        return ((b0 & 31) << 6) + (b1 & 63)
    }
    if b0 >= 224 && b0 <= 239 {
        if off + 3 > end { out_len[0] = 1; return -1 }
        let b1 = buf[off + 1] & 255
        let b2 = buf[off + 2] & 255
        if (b1 & 192) != 128 || (b2 & 192) != 128 { out_len[0] = 1; return -1 }
        let cp = ((b0 & 15) << 12) + ((b1 & 63) << 6) + (b2 & 63)
        if cp < 2048 { out_len[0] = 1; return -1 } // overlong
        if cp >= 55296 && cp <= 57343 { out_len[0] = 1; return -1 } // UTF-16 surrogate
        out_len[0] = 3
        return cp
    }
    if b0 >= 240 && b0 <= 244 {
        if off + 4 > end { out_len[0] = 1; return -1 }
        let b1 = buf[off + 1] & 255
        let b2 = buf[off + 2] & 255
        let b3 = buf[off + 3] & 255
        if (b1 & 192) != 128 || (b2 & 192) != 128 || (b3 & 192) != 128 { out_len[0] = 1; return -1 }
        let cp = ((b0 & 7) << 18) + ((b1 & 63) << 12) + ((b2 & 63) << 6) + (b3 & 63)
        if cp < 65536 || cp > 1114111 { out_len[0] = 1; return -1 }
        out_len[0] = 4
        return cp
    }
    out_len[0] = 1
    return -1
}

// Encodes one Unicode scalar value into UTF-8 bytes appended to `out`.
pub fn mail_utf8_encode_one(cp: int, mut out: MailBuf) -> int {
    if cp < 0 || cp > 1114111 || (cp >= 55296 && cp <= 57343) { return -1 }
    if cp < 128 {
        mail_buf_push(out, cp)
        return 1
    }
    if cp < 2048 {
        mail_buf_push(out, mail_bor(192, cp >> 6))
        mail_buf_push(out, mail_bor(128, cp & 63))
        return 2
    }
    if cp < 65536 {
        mail_buf_push(out, mail_bor(224, cp >> 12))
        mail_buf_push(out, mail_bor(128, (cp >> 6) & 63))
        mail_buf_push(out, mail_bor(128, cp & 63))
        return 3
    }
    mail_buf_push(out, mail_bor(240, cp >> 18))
    mail_buf_push(out, mail_bor(128, (cp >> 12) & 63))
    mail_buf_push(out, mail_bor(128, (cp >> 6) & 63))
    mail_buf_push(out, mail_bor(128, cp & 63))
    return 4
}

// RFC 3492 Punycode bootstring helpers
// base=36, tmin=1, tmax=26, skew=38, damp=700, initial_bias=72, initial_n=128
fn idna_pc_adapt(delta0: int, numpoints: int, firsttime: int) -> int {
    mut d = delta0 / 2
    if firsttime != 0 {
        d = delta0 / 700
    }
    d += d / numpoints
    mut k = 0
    while d > 455 {
        // ((base - tmin) * tmax) / 2 = (35 * 26) / 2 = 455
        d = d / 35
        k += 36
    }
    return k + (36 * d) / (d + 38)
}

fn idna_pc_encode_digit(d: int) -> int {
    if d < 26 { return 97 + d } // 'a'..'z'
    return 48 + (d - 26)        // '0'..'9'
}

fn idna_pc_decode_digit(ch: int) -> int {
    let c = ch & 255
    if c >= 48 && c <= 57 { return c - 48 + 26 }
    if c >= 65 && c <= 90 { return c - 65 }
    if c >= 97 && c <= 122 { return c - 97 }
    return -1
}

pub fn idna_punycode_encode(utf8: str) -> str {
    let slen = len(utf8)
    if slen <= 0 { return "" }
    mut sb = u8_buf(slen + 4)
    let _w = u8_write_str(sb, 0, utf8)

    // Decode into codepoints
    mut cps = i64_buf(slen + 4)
    mut cpn = 0
    mut cl = i64_buf(2)
    mut pos = 0
    while pos < slen {
        let cp = mail_utf8_decode_one(sb, pos, slen, cl)
        if cp < 0 { return "" }
        cps[cpn] = cp
        cpn += 1
        pos += cl[0]
    }

    mut out = mail_buf_new(cpn * 2 + 8)
    mut h = 0
    mut i = 0
    while i < cpn {
        if cps[i] < 128 {
            mail_buf_push(out, cps[i])
            h += 1
        }
        i += 1
    }
    let b = h
    if b > 0 {
        mail_buf_push(out, 45) // '-'
    }

    mut n = 128
    mut delta = 0
    mut bias = 72
    while h < cpn {
        mut m = 2147483647
        i = 0
        while i < cpn {
            if cps[i] >= n && cps[i] < m { m = cps[i] }
            i += 1
        }
        delta += (m - n) * (h + 1)
        n = m
        i = 0
        while i < cpn {
            if cps[i] < n {
                delta += 1
            } else if cps[i] == n {
                mut q = delta
                mut k = 36
                while 1 {
                    mut t = k - bias
                    if t < 1 { t = 1 }
                    else if t > 26 { t = 26 }
                    if q < t { break }
                    let digit = t + ((q - t) % (36 - t))
                    mail_buf_push(out, idna_pc_encode_digit(digit))
                    q = (q - t) / (36 - t)
                    k += 36
                }
                mail_buf_push(out, idna_pc_encode_digit(q))
                mut ft = 0
                if h == b { ft = 1 }
                bias = idna_pc_adapt(delta, h + 1, ft)
                delta = 0
                h += 1
            }
            i += 1
        }
        delta += 1
        n += 1
    }
    return mail_buf_to_str(out)
}

pub fn idna_punycode_decode(ascii: str) -> str {
    let slen = len(ascii)
    if slen <= 0 { return "" }
    mut sb = u8_buf(slen + 4)
    let _w = u8_write_str(sb, 0, ascii)

    // Find last '-'
    mut delim = -1
    mut i = 0
    while i < slen {
        if (sb[i] & 255) == 45 { delim = i }
        i += 1
    }

    mut cap = slen + 16
    if cap < 64 { cap = 64 }
    mut cps = i64_buf(cap)
    mut cpn = 0
    mut pos = 0
    if delim >= 0 {
        i = 0
        while i < delim {
            let c = sb[i] & 255
            if c >= 128 { return "" }
            cps[cpn] = c
            cpn += 1
            i += 1
        }
        pos = delim + 1
    }

    mut n = 128
    mut idx = 0
    mut bias = 72
    while pos < slen {
        let oldi = idx
        mut w = 1
        mut k = 36
        while 1 {
            if pos >= slen { return "" }
            let digit = idna_pc_decode_digit(sb[pos])
            pos += 1
            if digit < 0 { return "" }
            if digit > (9223372036854775807 - idx) / w { return "" }
            idx += digit * w
            mut t = k - bias
            if t < 1 { t = 1 }
            else if t > 26 { t = 26 }
            if digit < t { break }
            if w > 9223372036854775807 / (36 - t) { return "" }
            w = w * (36 - t)
            k += 36
        }
        let out_len = cpn + 1
        mut ft = 0
        if oldi == 0 { ft = 1 }
        bias = idna_pc_adapt(idx - oldi, out_len, ft)
        let dn = idx / out_len
        if dn > 1114111 - n { return "" }
        n += dn
        idx = idx % out_len
        if n > 1114111 || idx < 0 || cpn >= 1024 { return "" }
        // Grow cps if needed
        if cpn + 1 >= cap {
            let ncap = cap * 2
            mut ncps = i64_buf(ncap)
            mut g = 0
            while g < cpn { ncps[g] = cps[g]; g += 1 }
            cps = ncps
            cap = ncap
        }
        // Shift right and insert n at idx
        mut j = cpn
        while j > idx {
            cps[j] = cps[j - 1]
            j -= 1
        }
        cps[idx] = n
        cpn += 1
        idx += 1
    }

    mut out = mail_buf_new(cpn * 3 + 4)
    i = 0
    while i < cpn {
        if mail_utf8_encode_one(cps[i], out) < 0 { return "" }
        i += 1
    }
    return mail_buf_to_str(out)
}

// IDNA2008 domain conversion (RFC 5890-5895)
fn idna_is_label_sep(cp: int) -> int {
    // '.', U+3002, U+FF0E, U+FF61
    if cp == 46 || cp == 12290 || cp == 65294 || cp == 65377 { return 1 }
    return 0
}

fn idna_validate_a_label(lbl: u8_buf, off: int, n: int) -> int {
    if n <= 0 || n > 63 { return 0 }
    if (lbl[off] & 255) == 45 || (lbl[off + n - 1] & 255) == 45 { return 0 }
    return 1
}

pub fn idna_to_ascii(domain: str) -> str {
    let slen = len(domain)
    if slen <= 0 { return "" }
    mut sb = u8_buf(slen + 4)
    let _w = u8_write_str(sb, 0, domain)

    mut out = mail_buf_new(slen * 2 + 16)
    mut lbl = mail_buf_new(128)
    mut cl = i64_buf(2)
    mut pos = 0
    mut first = 1
    mut has_non_ascii = 0

    while 1 {
        mut is_sep = 0
        mut cp = -1
        if pos >= slen {
            is_sep = 1
        } else {
            cp = mail_utf8_decode_one(sb, pos, slen, cl)
            if cp < 0 { return "" }
            pos += cl[0]
            if idna_is_label_sep(cp) != 0 { is_sep = 1 }
        }
        if is_sep != 0 {
            if lbl.len > 0 {
                if first == 0 { mail_buf_push(out, 46) }
                first = 0
                if has_non_ascii != 0 {
                    let encoded = idna_punycode_encode(mail_buf_to_str(lbl))
                    if len(encoded) == 0 { return "" }
                    if 4 + len(encoded) > 63 { return "" }
                    mail_buf_push_str(out, "xn--")
                    mail_buf_push_str(out, encoded)
                } else {
                    if idna_validate_a_label(lbl.data, 0, lbl.len) == 0 { return "" }
                    mail_buf_push_slice(out, lbl.data, 0, lbl.len)
                }
                mail_buf_clear(lbl)
                has_non_ascii = 0
            } else if pos < slen {
                // Empty interior label invalid
                return ""
            }
            if pos >= slen { break }
        } else {
            if cp >= 128 {
                has_non_ascii = 1
                let _e = mail_utf8_encode_one(cp, lbl)
            } else {
                mail_buf_push(lbl, mail_ascii_lower(cp))
            }
        }
    }
    return mail_buf_to_str(out)
}

pub fn idna_to_unicode(domain: str) -> str {
    let slen = len(domain)
    if slen <= 0 { return "" }
    mut sb = u8_buf(slen + 4)
    let _w = u8_write_str(sb, 0, domain)

    mut out = mail_buf_new(slen * 2 + 16)
    mut pos = 0
    mut first = 1
    while pos <= slen {
        mut dot = u8_find_byte(sb, pos, slen, 46)
        if dot < 0 { dot = slen }
        let ll = dot - pos
        if ll > 0 {
            if first == 0 { mail_buf_push(out, 46) }
            first = 0
            if ll > 4 && mail_ascii_starts_ci(sb, pos, ll, "xn--") != 0 {
                let decoded = idna_punycode_decode(str_from_u8(sb, pos + 4, ll - 4))
                if len(decoded) == 0 { return "" }
                mail_buf_push_str(out, decoded)
            } else {
                mail_buf_push_slice(out, sb, pos, ll)
            }
        }
        if dot >= slen { break }
        pos = dot + 1
    }
    return mail_buf_to_str(out)
}

// RFC 3501 §5.1.3 IMAP Modified UTF-7 (uses ',' instead of '/', '&' escaped as '&-')
fn imap_mb64_val(ch: int) -> int {
    let c = ch & 255
    if c >= 65 && c <= 90 { return c - 65 }
    if c >= 97 && c <= 122 { return c - 71 }
    if c >= 48 && c <= 57 { return c + 4 }
    if c == 43 { return 62 } // '+'
    if c == 44 { return 63 } // ',' instead of '/'
    return -1
}

fn imap_flush_mutf7_block(utf16_bytes: MailBuf, mut out: MailBuf) {
    if utf16_bytes.len <= 0 { return 0 }
    mut alpha = u8_buf(68)
    let _w = u8_write_str(alpha, 0, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+,")
    mail_buf_push(out, 38) // '&'
    let n = utf16_bytes.len
    mut i = 0
    while i < n {
        let b0 = utf16_bytes.data[i] & 255
        mut b1 = 0
        mut b2 = 0
        let has1 = i + 1 < n
        let has2 = i + 2 < n
        if has1 { b1 = utf16_bytes.data[i + 1] & 255 }
        if has2 { b2 = utf16_bytes.data[i + 2] & 255 }
        let triple = (b0 << 16) + (b1 << 8) + b2
        mail_buf_push(out, alpha[(triple >> 18) & 63])
        mail_buf_push(out, alpha[(triple >> 12) & 63])
        if has1 { mail_buf_push(out, alpha[(triple >> 6) & 63]) }
        if has2 { mail_buf_push(out, alpha[triple & 63]) }
        i += 3
    }
    mail_buf_push(out, 45) // '-'
    return 0
}

pub fn imap_utf7_encode(utf8: str) -> str {
    let slen = len(utf8)
    if slen <= 0 { return "" }
    mut sb = u8_buf(slen + 4)
    let _w = u8_write_str(sb, 0, utf8)

    mut out = mail_buf_new(slen * 2 + 8)
    mut u16 = mail_buf_new(64)
    mut cl = i64_buf(2)
    mut pos = 0
    while pos < slen {
        let cp = mail_utf8_decode_one(sb, pos, slen, cl)
        if cp < 0 { return "" }
        pos += cl[0]
        if cp >= 32 && cp <= 126 {
            if u16.len > 0 {
                imap_flush_mutf7_block(u16, out)
                mail_buf_clear(u16)
            }
            if cp == 38 {
                mail_buf_push(out, 38)
                mail_buf_push(out, 45) // '&-'
            } else {
                mail_buf_push(out, cp)
            }
        } else if cp < 65536 {
            mail_buf_push(u16, (cp >> 8) & 255)
            mail_buf_push(u16, cp & 255)
        } else {
            let v = cp - 65536
            let hi = 55296 + ((v >> 10) & 1023)
            let lo = 56320 + (v & 1023)
            mail_buf_push(u16, (hi >> 8) & 255)
            mail_buf_push(u16, hi & 255)
            mail_buf_push(u16, (lo >> 8) & 255)
            mail_buf_push(u16, lo & 255)
        }
    }
    if u16.len > 0 {
        imap_flush_mutf7_block(u16, out)
    }
    return mail_buf_to_str(out)
}

pub fn imap_utf7_decode(mutf7: str) -> str {
    let slen = len(mutf7)
    if slen <= 0 { return "" }
    mut sb = u8_buf(slen + 4)
    let _w = u8_write_str(sb, 0, mutf7)

    mut out = mail_buf_new(slen * 2 + 8)
    mut pos = 0
    while pos < slen {
        let ch = sb[pos] & 255
        if ch != 38 {
            mail_buf_push(out, ch)
            pos += 1
        } else {
            pos += 1
            if pos < slen && (sb[pos] & 255) == 45 {
                mail_buf_push(out, 38) // '&-' -> '&'
                pos += 1
            } else {
                mut end = u8_find_byte(sb, pos, slen, 45)
                if end < 0 { return "" }
                // Decode modified base64 into UTF-16BE bytes (no '=' padding in IMAP UTF-7)
                mut raw = mail_buf_new((end - pos) + 4)
                mut q = i64_buf(4)
                mut qn = 0
                mut i = pos
                while i < end {
                    let v = imap_mb64_val(sb[i])
                    if v < 0 { return "" }
                    q[qn] = v
                    qn += 1
                    if qn == 4 {
                        mail_buf_push(raw, ((q[0] << 2) + (q[1] >> 4)) & 255)
                        mail_buf_push(raw, (((q[1] & 15) << 4) + (q[2] >> 2)) & 255)
                        mail_buf_push(raw, (((q[2] & 3) << 6) + q[3]) & 255)
                        qn = 0
                    }
                    i += 1
                }
                if qn == 2 {
                    mail_buf_push(raw, ((q[0] << 2) + (q[1] >> 4)) & 255)
                } else if qn == 3 {
                    mail_buf_push(raw, ((q[0] << 2) + (q[1] >> 4)) & 255)
                    mail_buf_push(raw, (((q[1] & 15) << 4) + (q[2] >> 2)) & 255)
                }
                // Decode UTF-16BE bytes (with surrogate pairs) -> UTF-8
                mut j = 0
                while j + 1 < raw.len {
                    let u = ((raw.data[j] & 255) << 8) + (raw.data[j + 1] & 255)
                    j += 2
                    if u >= 55296 && u <= 56319 && j + 1 < raw.len {
                        let lo = ((raw.data[j] & 255) << 8) + (raw.data[j + 1] & 255)
                        if lo >= 56320 && lo <= 57343 {
                            j += 2
                            let cp = 65536 + ((u - 55296) << 10) + (lo - 56320)
                            let _e = mail_utf8_encode_one(cp, out)
                        } else {
                            return ""
                        }
                    } else {
                        let _e = mail_utf8_encode_one(u, out)
                    }
                }
                pos = end + 1
            }
        }
    }
    return mail_buf_to_str(out)
}
