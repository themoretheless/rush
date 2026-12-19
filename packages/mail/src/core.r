// mail/core — Error codes, bitwise helpers, growable MailBuf, dot-stuffing, and unified TCP/TLS/STARTTLS/mTLS/DEFLATE MailConn.

// Error codes
pub fn mail_ok() -> int { return 0 }
pub fn mail_err_dial() -> int { return -201 }
pub fn mail_err_write() -> int { return -202 }
pub fn mail_err_read() -> int { return -203 }
pub fn mail_err_timeout() -> int { return -204 }
pub fn mail_err_proto() -> int { return -205 }
pub fn mail_err_cap() -> int { return -206 }
pub fn mail_err_tls() -> int { return -208 }
pub fn mail_err_auth() -> int { return -209 }
pub fn mail_err_syntax() -> int { return -210 }
pub fn mail_err_injection() -> int { return -211 }
pub fn mail_err_security() -> int { return -212 }
pub fn mail_err_too_deep() -> int { return -213 }
pub fn mail_err_size() -> int { return -214 }
pub fn mail_err_unsupported() -> int { return -215 }
pub fn mail_err_server() -> int { return -216 }

// TLS & verification modes
pub fn mail_tls_none() -> int { return 0 }
pub fn mail_tls_starttls() -> int { return 1 }
pub fn mail_tls_implicit() -> int { return 2 }

pub fn mail_verify_system() -> int { return 3 }
pub fn mail_verify_ca() -> int { return 1 }
pub fn mail_verify_insecure() -> int { return 2 }

// Bitwise helpers (Rush reserves `|` for pipe operator and has no `~`)
pub fn mail_bor(a: int, b: int) -> int {
    return (a ^ b) + (a & b)
}

pub fn mail_bnot32(a: int) -> int {
    return (a & 4294967295) ^ 4294967295
}

// Growable byte buffer
struct MailBuf {
    data: u8_buf,
    len: int,
    cap: int,
}

pub fn mail_buf_new(cap0: int) -> MailBuf {
    mut cap = cap0
    if cap < 64 { cap = 64 }
    return MailBuf { data: u8_buf(cap), len: 0, cap: cap }
}

pub fn mail_buf_clear(mut b: MailBuf) {
    b.len = 0
    return 0
}

pub fn mail_buf_grow(mut b: MailBuf, need: int) {
    if need <= 0 { return 0 }
    let want = b.len + need
    if want <= b.cap { return 0 }
    mut nc = b.cap
    if nc < 64 { nc = 64 }
    while nc < want { nc = nc * 2 }
    mut nd = u8_buf(nc)
    if b.len > 0 { buf_copy(nd, 0, b.data, 0, b.len) }
    b.data = nd
    b.cap = nc
    return 0
}

pub fn mail_buf_push(mut b: MailBuf, ch: int) {
    mail_buf_grow(b, 1)
    b.data[b.len] = ch & 255
    b.len += 1
    return 0
}

pub fn mail_buf_push_crlf(mut b: MailBuf) {
    mail_buf_grow(b, 2)
    b.data[b.len] = 13
    b.data[b.len + 1] = 10
    b.len += 2
    return 0
}

pub fn mail_buf_push_str(mut b: MailBuf, s: str) {
    let n = len(s)
    if n <= 0 { return 0 }
    mail_buf_grow(b, n)
    let _w = u8_write_str(b.data, b.len, s)
    b.len += n
    return 0
}

pub fn mail_buf_push_slice(mut b: MailBuf, src: u8_buf, off: int, n: int) {
    if n <= 0 || off < 0 || off > len(src) || n > len(src) - off { return 0 }
    mail_buf_grow(b, n)
    buf_copy(b.data, b.len, src, off, n)
    b.len += n
    return 0
}

pub fn mail_buf_push_int(mut b: MailBuf, v: int) {
    mail_buf_grow(b, 24)
    let n = u8_write_int(b.data, b.len, v)
    b.len += n
    return 0
}

fn mail_hex_digit_upper(n: int) -> int {
    let d = n & 15
    if d < 10 { return 48 + d }
    return 55 + d
}

fn mail_hex_digit_lower(n: int) -> int {
    let d = n & 15
    if d < 10 { return 48 + d }
    return 87 + d
}

pub fn mail_buf_push_hex_byte(mut b: MailBuf, v: int) {
    mail_buf_grow(b, 2)
    let bv = v & 255
    b.data[b.len] = mail_hex_digit_upper(bv >> 4)
    b.data[b.len + 1] = mail_hex_digit_upper(bv)
    b.len += 2
    return 0
}

pub fn mail_buf_push_hex_byte_lower(mut b: MailBuf, v: int) {
    mail_buf_grow(b, 2)
    let bv = v & 255
    b.data[b.len] = mail_hex_digit_lower(bv >> 4)
    b.data[b.len + 1] = mail_hex_digit_lower(bv)
    b.len += 2
    return 0
}

pub fn mail_buf_to_str(b: MailBuf) -> str {
    if b.len <= 0 { return "" }
    return str_from_u8(b.data, 0, b.len)
}

pub fn mail_str_to_buf(s: str) -> MailBuf {
    let n = len(s)
    mut b = mail_buf_new(n + 4)
    if n > 0 {
        let _w = u8_write_str(b.data, 0, s)
        b.len = n
    }
    return b
}

// ASCII, string, and hex helpers
pub fn mail_ascii_lower(ch: int) -> int {
    let c = ch & 255
    if c >= 65 && c <= 90 { return c + 32 }
    return c
}

pub fn mail_ascii_upper(ch: int) -> int {
    let c = ch & 255
    if c >= 97 && c <= 122 { return c - 32 }
    return c
}

pub fn mail_ascii_is_digit(ch: int) -> int {
    let c = ch & 255
    if c >= 48 && c <= 57 { return 1 }
    return 0
}

pub fn mail_ascii_is_alpha(ch: int) -> int {
    let c = ch & 255
    if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) { return 1 }
    return 0
}

pub fn mail_ascii_is_alnum(ch: int) -> int {
    if mail_ascii_is_alpha(ch) != 0 || mail_ascii_is_digit(ch) != 0 { return 1 }
    return 0
}

pub fn mail_ascii_eq_ci(a: u8_buf, a_off: int, a_len: int, b: u8_buf, b_off: int, b_len: int) -> int {
    if a_len != b_len || a_len < 0 { return 0 }
    if a_off < 0 || b_off < 0 || a_off + a_len > len(a) || b_off + b_len > len(b) { return 0 }
    mut i = 0
    while i < a_len {
        if mail_ascii_lower(a[a_off + i]) != mail_ascii_lower(b[b_off + i]) { return 0 }
        i += 1
    }
    return 1
}

pub fn mail_has_ctl(s: str) -> int {
    let n = len(s)
    if n <= 0 { return 0 }
    mut found = 0
    region {
        mut b = u8_buf(n + 1)
        let _w = u8_write_str(b, 0, s)
        if u8_find_byte(b, 0, n, 13) >= 0 || u8_find_byte(b, 0, n, 10) >= 0 || u8_find_byte(b, 0, n, 0) >= 0 {
            found = 1
        }
    }
    return found
}

pub fn mail_str_eq(a: str, b: str) -> int {
    return str_eq(a, b)
}

pub fn mail_str_eq_ci(a: str, b: str) -> int {
    let na = len(a)
    let nb = len(b)
    if na != nb { return 0 }
    if na == 0 { return 1 }
    mut ba = u8_buf(na + 2)
    mut bb = u8_buf(nb + 2)
    let _wa = u8_write_str(ba, 0, a)
    let _wb = u8_write_str(bb, 0, b)
    return mail_ascii_eq_ci(ba, 0, na, bb, 0, nb)
}

pub fn mail_buf_eq_ci_str(a: u8_buf, a_off: int, a_len: int, target: str) -> int {
    let tl = len(target)
    if a_len != tl { return 0 }
    if tl == 0 { return 1 }
    mut tb = u8_buf(tl + 2)
    let _w = u8_write_str(tb, 0, target)
    return mail_ascii_eq_ci(a, a_off, a_len, tb, 0, tl)
}

pub fn mail_ascii_starts_ci(a: u8_buf, a_off: int, a_len: int, prefix: str) -> int {
    let pl = len(prefix)
    if a_len < pl { return 0 }
    if pl == 0 { return 1 }
    mut pb = u8_buf(pl + 2)
    let _w = u8_write_str(pb, 0, prefix)
    return mail_ascii_eq_ci(a, a_off, pl, pb, 0, pl)
}

pub fn mail_str_starts_ci(s: str, prefix: str) -> int {
    let n = len(s)
    let pl = len(prefix)
    if n < pl { return 0 }
    mut sb = u8_buf(n + 2)
    let _w = u8_write_str(sb, 0, s)
    return mail_ascii_starts_ci(sb, 0, n, prefix)
}

pub fn mail_str_contains_ci(hay: str, needle: str) -> int {
    let hn = len(hay)
    let nn = len(needle)
    if nn == 0 { return 1 }
    if hn < nn { return 0 }
    mut hb = u8_buf(hn + 2)
    mut nb = u8_buf(nn + 2)
    let _wh = u8_write_str(hb, 0, hay)
    let _wn = u8_write_str(nb, 0, needle)
    mut i = 0
    while i <= hn - nn {
        if mail_ascii_eq_ci(hb, i, nn, nb, 0, nn) != 0 { return 1 }
        i += 1
    }
    return 0
}

pub fn mail_str_lower(s: str) -> str {
    let n = len(s)
    if n <= 0 { return "" }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        b[i] = mail_ascii_lower(b[i])
        i += 1
    }
    return str_from_u8(b, 0, n)
}

pub fn mail_str_upper(s: str) -> str {
    let n = len(s)
    if n <= 0 { return "" }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        b[i] = mail_ascii_upper(b[i])
        i += 1
    }
    return str_from_u8(b, 0, n)
}

pub fn mail_str_trim(s: str) -> str {
    let n = len(s)
    if n <= 0 { return "" }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, s)
    mut lo = 0
    while lo < n && (b[lo] == 32 || b[lo] == 9 || b[lo] == 13 || b[lo] == 10) { lo += 1 }
    mut hi = n
    while hi > lo && (b[hi - 1] == 32 || b[hi - 1] == 9 || b[hi - 1] == 13 || b[hi - 1] == 10) { hi -= 1 }
    if hi <= lo { return "" }
    return str_from_u8(b, lo, hi - lo)
}

pub fn mail_find_crlf(buf: u8_buf, start: int, total: int) -> int {
    if total - start < 2 { return -1 }
    mut p = start
    let lim = total - 1
    while p < lim {
        let hit = u8_find_byte(buf, p, lim, 13)
        if hit < 0 { return -1 }
        if (buf[hit + 1] & 255) == 10 { return hit }
        p = hit + 1
    }
    return -1
}

pub fn mail_find_crlfcrlf(buf: u8_buf, start: int, total: int) -> int {
    if total - start < 4 { return -1 }
    mut p = start
    let lim = total - 3
    while p < lim {
        let hit = u8_find_byte(buf, p, lim, 13)
        if hit < 0 { return -1 }
        if u8_le(buf, hit, 4) == 168626701 {
            return hit
        }
        p = hit + 1
    }
    return -1
}

pub fn mail_parse_uint(buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 || off < 0 || off + n > len(buf) { return -1 }
    mut acc = 0
    mut i = 0
    while i < n {
        let d = (buf[off + i] & 255) - 48
        if d < 0 || d > 9 { return -1 }
        acc = acc * 10 + d
        i += 1
    }
    return acc
}

pub fn mail_parse_int(buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 || off < 0 || off + n > len(buf) { return 0 }
    mut p = off
    mut neg = 0
    if (buf[p] & 255) == 45 { neg = 1; p += 1 }
    else if (buf[p] & 255) == 43 { p += 1 }
    let v = mail_parse_uint(buf, p, (off + n) - p)
    if v < 0 { return 0 }
    if neg != 0 { return 0 - v }
    return v
}

pub fn mail_str_parse_uint(s: str) -> int {
    let n = len(s)
    if n <= 0 { return -1 }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, s)
    return mail_parse_uint(b, 0, n)
}

pub fn mail_hex_val(ch: int) -> int {
    let c = ch & 255
    if c >= 48 && c <= 57 { return c - 48 }
    if c >= 65 && c <= 70 { return c - 55 }
    if c >= 97 && c <= 102 { return c - 87 }
    return -1
}

pub fn mail_bytes_to_hex(src: u8_buf, off: int, n: int) -> str {
    if n <= 0 || off < 0 || off + n > len(src) { return "" }
    mut out = u8_buf(n * 2 + 2)
    mut i = 0
    while i < n {
        let bv = src[off + i] & 255
        out[i * 2] = mail_hex_digit_lower(bv >> 4)
        out[i * 2 + 1] = mail_hex_digit_lower(bv)
        i += 1
    }
    return str_from_u8(out, 0, n * 2)
}

pub fn mail_hex_to_bytes(hex_str: str, mut dst: u8_buf, dst_off: int) -> int {
    let n = len(hex_str)
    if n < 0 || (n % 2) != 0 { return -1 }
    let out_n = n / 2
    if dst_off < 0 || dst_off + out_n > len(dst) { return -1 }
    if n == 0 { return 0 }
    mut src = u8_buf(n + 2)
    let _w = u8_write_str(src, 0, hex_str)
    mut i = 0
    while i < out_n {
        let hi = mail_hex_val(src[i * 2])
        let lo = mail_hex_val(src[i * 2 + 1])
        if hi < 0 || lo < 0 { return -1 }
        dst[dst_off + i] = ((hi << 4) + lo) & 255
        i += 1
    }
    return out_n
}

// Header/command injection guard: returns 1 if string contains CR (13), LF (10), or NUL (0).
pub fn mail_has_crlf(s: str) -> int {
    return mail_has_ctl(s)
}

pub fn mail_has_non_ascii_buf(src: u8_buf, off: int, n: int) -> int {
    mut i = 0
    while i < n {
        if (src[off + i] & 255) >= 128 { return 1 }
        i += 1
    }
    return 0
}

pub fn mail_is_ascii(s: str) -> int {
    let n = len(s)
    if n <= 0 { return 1 }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, s)
    if mail_has_non_ascii_buf(b, 0, n) != 0 { return 0 }
    return 1
}

// String concatenation helpers (clean, safe, zero fragile escapes)
pub fn mail_crlf() -> str {
    mut b = u8_buf(4)
    b[0] = 13
    b[1] = 10
    return str_from_u8(b, 0, 2)
}

pub fn mail_lf() -> str {
    mut b = u8_buf(4)
    b[0] = 10
    return str_from_u8(b, 0, 1)
}

pub fn mail_qt() -> str {
    mut b = u8_buf(4)
    b[0] = 34
    return str_from_u8(b, 0, 1)
}

pub fn mail_bs() -> str {
    mut b = u8_buf(4)
    b[0] = 92
    return str_from_u8(b, 0, 1)
}

pub fn mail_cat2(a: str, b: str) -> str {
    mut out = mail_buf_new(len(a) + len(b) + 4)
    mail_buf_push_str(out, a)
    mail_buf_push_str(out, b)
    return mail_buf_to_str(out)
}

pub fn mail_cat3(a: str, b: str, c: str) -> str {
    mut out = mail_buf_new(len(a) + len(b) + len(c) + 4)
    mail_buf_push_str(out, a)
    mail_buf_push_str(out, b)
    mail_buf_push_str(out, c)
    return mail_buf_to_str(out)
}

pub fn mail_cat4(a: str, b: str, c: str, d: str) -> str {
    mut out = mail_buf_new(len(a) + len(b) + len(c) + len(d) + 4)
    mail_buf_push_str(out, a)
    mail_buf_push_str(out, b)
    mail_buf_push_str(out, c)
    mail_buf_push_str(out, d)
    return mail_buf_to_str(out)
}

// Base64 helpers reusing packages/crypto pem_b64_* (which handles decode & encode cleanly)
pub fn mail_b64_encode(src: u8_buf, off: int, n: int) -> str {
    if n <= 0 { return "" }
    let need = ((n + 2) / 3) * 4
    mut dst = u8_buf(need + 4)
    let out_n = pem_b64_encode_into(src, off, n, dst, 0)
    if out_n <= 0 { return "" }
    return str_from_u8(dst, 0, out_n)
}

pub fn mail_b64_encode_str(s: str) -> str {
    let n = len(s)
    if n <= 0 { return "" }
    mut b = u8_buf(n + 4)
    let _w = u8_write_str(b, 0, s)
    return mail_b64_encode(b, 0, n)
}

pub fn mail_b64_decode_into(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    return pem_b64_decode_into(src, off, n, dst, dst_off)
}

pub fn mail_b64_decode_str(s: str, mut out: MailBuf) -> int {
    let n = len(s)
    if n <= 0 { return 0 }
    mut src = u8_buf(n + 4)
    let _w = u8_write_str(src, 0, s)
    let cap = (n / 4 + 2) * 3
    mail_buf_grow(out, cap)
    let dn = pem_b64_decode_into(src, 0, n, out.data, out.len)
    if dn < 0 { return dn }
    out.len += dn
    return dn
}

// RFC 5321 §4.5.2 / RFC 1939 §3 Dot-Stuffing
// Normalizes bare LF or CR to CRLF, prefixes lines beginning with '.' with '..',
// and appends trailing ".\r\n" when add_terminator != 0.
pub fn mail_dot_stuff(src: u8_buf, off: int, n: int, add_terminator: int, mut out: MailBuf) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off { return mail_err_syntax() }
    let start_len = out.len
    let end = off + n
    mut p = off
    mut bol = 1
    while p < end {
        if bol != 0 && (src[p] & 255) == 46 {
            mail_buf_push(out, 46)
        }
        let cr = u8_find_byte(src, p, end, 13)
        let lf = u8_find_byte(src, p, end, 10)
        mut nl = end
        mut is_cr = 0
        if cr >= 0 && (lf < 0 || cr < lf) {
            nl = cr
            is_cr = 1
        } else if lf >= 0 {
            nl = lf
        }
        if nl > p {
            mail_buf_push_slice(out, src, p, nl - p)
            bol = 0
        }
        if nl >= end {
            p = end
        } else if is_cr != 0 {
            mail_buf_push_crlf(out)
            p = nl + 1
            if p < end && (src[p] & 255) == 10 {
                p += 1
            }
            bol = 1
        } else {
            mail_buf_push_crlf(out)
            p = nl + 1
            bol = 1
        }
    }
    if add_terminator != 0 {
        if n == 0 || bol == 0 {
            mail_buf_push_crlf(out)
        }
        mail_buf_push(out, 46)
        mail_buf_push_crlf(out)
    }
    return out.len - start_len
}

// Reverses RFC 5321 §4.5.2 / RFC 1939 §3 dot-stuffing.
// Expects lines ending in CRLF (or LF); stops at terminator line ".\r\n" if present.
pub fn mail_dot_unstuff(src: u8_buf, off: int, n: int, mut out: MailBuf) -> int {
    if n < 0 || off < 0 || off + n > len(src) { return mail_err_syntax() }
    let start_len = out.len
    mut p = off
    let end = off + n
    while p < end {
        mut eol = mail_find_crlf(src, p, end)
        mut next_p = end
        mut has_crlf = 0
        if eol >= 0 {
            next_p = eol + 2
            has_crlf = 1
        } else {
            let lf = u8_find_byte(src, p, end, 10)
            if lf >= 0 {
                eol = lf
                next_p = lf + 1
                has_crlf = 1
            } else {
                eol = end
            }
        }
        let ll = eol - p
        if ll == 1 && (src[p] & 255) == 46 {
            // End-of-data terminator
            break
        }
        mut s = p
        if ll >= 1 && (src[p] & 255) == 46 {
            s = p + 1
        }
        if eol > s {
            mail_buf_push_slice(out, src, s, eol - s)
        }
        if has_crlf != 0 {
            mail_buf_push_crlf(out)
        }
        p = next_p
    }
    return out.len - start_len
}

// Simple CSV/span-list helpers reused across addr/auth_sec/smtp/imap
struct MailStrList {
    pool: MailBuf,
    offs: i64_buf,
    lens: i64_buf,
    count: int,
    cap: int,
}

pub fn mail_str_list_new(cap0: int) -> MailStrList {
    mut cap = cap0
    if cap < 8 { cap = 8 }
    return MailStrList {
        pool: mail_buf_new(cap * 16),
        offs: i64_buf(cap),
        lens: i64_buf(cap),
        count: 0,
        cap: cap,
    }
}

pub fn mail_str_list_push(mut l: MailStrList, s: str) {
    if l.count >= l.cap {
        let nc = l.cap * 2
        mut no = i64_buf(nc)
        mut nl = i64_buf(nc)
        mut i = 0
        while i < l.count {
            no[i] = l.offs[i]
            nl[i] = l.lens[i]
            i += 1
        }
        l.offs = no
        l.lens = nl
        l.cap = nc
    }
    l.offs[l.count] = l.pool.len
    l.lens[l.count] = len(s)
    mail_buf_push_str(l.pool, s)
    l.count += 1
    return 0
}

pub fn mail_str_list_get(l: MailStrList, idx: int) -> str {
    if idx < 0 || idx >= l.count { return "" }
    let n = l.lens[idx]
    if n <= 0 { return "" }
    return str_from_u8(l.pool.data, l.offs[idx], n)
}

pub fn mail_str_list_find_ci(l: MailStrList, needle: str) -> int {
    mut i = 0
    while i < l.count {
        if mail_buf_eq_ci_str(l.pool.data, l.offs[i], l.lens[i], needle) != 0 {
            return i
        }
        i += 1
    }
    return -1
}

// Unified MailConn Transport (TCP + TLS 1.3 + STARTTLS + mTLS + Cert Pinning + RFC 4978 DEFLATE)
struct MailConn {
    fd: int,
    tls: int,
    tls_ctx: int,
    owns_ctx: int,
    rbuf: u8_buf,
    rpos: int,
    rlen: int,
    timeout_ms: int,
    compressed: int,
    cbuf: u8_buf,
    cpos: int,
    clen: int,
    host: str,
    port: int,
    pin_sha256: str,
    client_cert_pem: str,
    client_key_pem: str,
    err: int,
}

fn mail_conn_empty(err: int) -> MailConn {
    return MailConn {
        fd: -1,
        tls: 0,
        tls_ctx: 0,
        owns_ctx: 0,
        rbuf: u8_buf(64),
        rpos: 0,
        rlen: 0,
        timeout_ms: 10000,
        compressed: 0,
        cbuf: u8_buf(64),
        cpos: 0,
        clen: 0,
        host: "",
        port: 0,
        pin_sha256: "",
        client_cert_pem: "",
        client_key_pem: "",
        err: err,
    }
}

pub fn mail_conn_from_fd(fd: int, host: str, port: int, timeout_ms: int) -> MailConn {
    mut tmo = timeout_ms
    if tmo <= 0 { tmo = 10000 }
    return MailConn {
        fd: fd,
        tls: 0,
        tls_ctx: 0,
        owns_ctx: 0,
        rbuf: u8_buf(16384),
        rpos: 0,
        rlen: 0,
        timeout_ms: tmo,
        compressed: 0,
        cbuf: u8_buf(16384),
        cpos: 0,
        clen: 0,
        host: host,
        port: port,
        pin_sha256: "",
        client_cert_pem: "",
        client_key_pem: "",
        err: 0,
    }
}

pub fn mail_conn_dial(host: str, port: int, timeout_ms: int) -> MailConn {
    mut tmo = timeout_ms
    if tmo <= 0 { tmo = 10000 }
    let fd = io_net_dial(host, port, tmo)
    if fd < 0 { return mail_conn_empty(mail_err_dial()) }
    return mail_conn_from_fd(fd, host, port, tmo)
}

pub fn mail_conn_set_client_cert_pem(mut c: MailConn, cert_pem: str, key_pem: str) -> int {
    c.client_cert_pem = cert_pem
    c.client_key_pem = key_pem
    return 0
}

pub fn mail_conn_set_pin_sha256(mut c: MailConn, pin_hex: str) {
    c.pin_sha256 = mail_str_lower(mail_str_trim(pin_hex))
    return 0
}

pub fn mail_conn_has_buffered(c: MailConn) -> int {
    if c.rpos < c.rlen { return 1 }
    if c.compressed != 0 && c.cpos < c.clen { return 1 }
    return 0
}

pub fn mail_conn_peer_cert_sha256(c: MailConn) -> str {
    if c.tls <= 0 { return "" }
    mut der = u8_buf(16384)
    let dn = io_tls_peer_cert(c.tls, der, 16384)
    if dn <= 0 { return "" }
    return sha256_hex(der, 0, dn)
}

pub fn mail_conn_peer_cert_sha256_bytes(c: MailConn, mut out32: u8_buf) -> int {
    if c.tls <= 0 || len(out32) < 32 { return -1 }
    mut der = u8_buf(16384)
    let dn = io_tls_peer_cert(c.tls, der, 16384)
    if dn <= 0 { return -1 }
    return sha256_bytes(der, 0, dn, out32, 0)
}

pub fn mail_conn_tls_info(c: MailConn, kind: int) -> str {
    if c.tls <= 0 { return "" }
    return io_tls_info(c.tls, kind)
}

fn mail_conn_verify_pin(c: MailConn) -> int {
    if len(c.pin_sha256) == 0 { return 1 }
    let actual = mail_conn_peer_cert_sha256(c)
    if len(actual) == 0 { return 0 }
    return ct_eq_str(actual, c.pin_sha256)
}

fn mail_conn_make_tls_ctx(verify_mode: int, ca_pem_or_path: str, is_mem: int) -> int {
    if is_mem != 0 {
        let cn = len(ca_pem_or_path)
        mut cb = u8_buf(cn + 4)
        if cn > 0 { let _w = u8_write_str(cb, 0, ca_pem_or_path) }
        return io_tls_make_mem(verify_mode, cb, cn, u8_buf(0), 0)
    }
    return io_tls_make(verify_mode, ca_pem_or_path, "")
}

// Upgrades an existing TCP connection to TLS (RFC 3207 STARTTLS / RFC 2595 STLS/STARTTLS).
// Security: rejects upgrade with mail_err_security() if any plaintext bytes are already buffered
// after the STARTTLS 220/OK response (defeats STARTTLS plaintext command-injection attacks).
pub fn mail_conn_starttls(mut c: MailConn, verify_mode: int, ca_pem_or_path: str, is_mem: int, sni: str) -> int {
    if c.fd < 0 { return mail_err_dial() }
    if c.tls > 0 { return mail_err_tls() }
    if c.rpos < c.rlen { return mail_err_security() }

    let ctx = mail_conn_make_tls_ctx(verify_mode, ca_pem_or_path, is_mem)
    if ctx <= 0 { return mail_err_tls() }

    if len(c.client_cert_pem) > 0 && len(c.client_key_pem) > 0 {
        let ccn = len(c.client_cert_pem)
        let ckn = len(c.client_key_pem)
        mut ccb = u8_buf(ccn + 4)
        mut ckb = u8_buf(ckn + 4)
        let _wc = u8_write_str(ccb, 0, c.client_cert_pem)
        let _wk = u8_write_str(ckb, 0, c.client_key_pem)
        let id_rc = io_tls_set_identity(ctx, ccb, ccn, ckb, ckn)
        buf_fill(ckb, 0)
        if id_rc != 0 {
            io_tls_free(ctx)
            return mail_err_tls()
        }
    }

    let tls = io_tls_start(ctx, c.fd, sni)
    if tls <= 0 {
        io_tls_free(ctx)
        return mail_err_tls()
    }
    mut dummy = u8_buf(4)
    if io_tls_net(tls, 0, dummy, 0, 0, c.timeout_ms) != 1 {
        io_tls_free(tls)
        io_tls_free(ctx)
        return mail_err_tls()
    }
    c.tls = tls
    c.tls_ctx = ctx
    c.owns_ctx = 1
    c.rpos = 0
    c.rlen = 0
    if mail_conn_verify_pin(c) == 0 {
        io_tls_free(tls)
        io_tls_free(ctx)
        c.tls = 0
        c.tls_ctx = 0
        c.owns_ctx = 0
        return mail_err_security()
    }
    return 0
}

// Server-side TLS upgrade for an accepted TCP connection using an existing server SSL_CTX.
pub fn mail_conn_accept_tls(mut c: MailConn, server_tls_ctx: int) -> int {
    if c.fd < 0 || server_tls_ctx <= 0 { return mail_err_tls() }
    if c.rpos < c.rlen { return mail_err_security() }
    let tls = io_tls_start(server_tls_ctx, c.fd, "")
    if tls <= 0 { return mail_err_tls() }
    mut dummy = u8_buf(4)
    if io_tls_net(tls, 0, dummy, 0, 0, c.timeout_ms) != 1 {
        io_tls_free(tls)
        return mail_err_tls()
    }
    c.tls = tls
    c.tls_ctx = server_tls_ctx
    c.owns_ctx = 0
    c.rpos = 0
    c.rlen = 0
    return 0
}

pub fn mail_conn_dial_tls(
    host: str,
    port: int,
    verify_mode: int,
    ca_pem_or_path: str,
    is_mem: int,
    timeout_ms: int
) -> MailConn {
    mut c = mail_conn_dial(host, port, timeout_ms)
    if c.err != 0 { return c }
    let rc = mail_conn_starttls(c, verify_mode, ca_pem_or_path, is_mem, host)
    if rc != 0 {
        io_close(c.fd)
        c.fd = -1
        c.err = rc
    }
    return c
}

// Activates RFC 4978 COMPRESS=DEFLATE framing on this connection.
pub fn mail_conn_enable_deflate(mut c: MailConn) {
    c.compressed = 1
    c.cpos = 0
    c.clen = 0
    return 0
}

fn mail_conn_raw_write(c: MailConn, mut src: u8_buf, off: int, n: int) -> int {
    if c.fd < 0 { return mail_err_dial() }
    mut sent = 0
    while sent < n {
        mut wn = 0
        if c.tls > 0 {
            wn = io_tls_net(c.tls, 2, src, off + sent, n - sent, c.timeout_ms)
        } else {
            wn = io_net_write(c.fd, src, off + sent, n - sent, c.timeout_ms)
        }
        if wn <= 0 {
            if wn == -60 { return mail_err_timeout() }
            return mail_err_write()
        }
        sent += wn
    }
    return sent
}

fn mail_conn_raw_read(c: MailConn, mut dst: u8_buf, off: int, cap: int, timeout_ms: int) -> int {
    if c.fd < 0 { return mail_err_dial() }
    if c.tls > 0 {
        return io_tls_net(c.tls, 1, dst, off, cap, timeout_ms)
    }
    return io_net_read(c.fd, dst, off, cap, timeout_ms)
}

// RFC 4978 / RFC 1951 Z_SYNC_FLUSH streaming DEFLATE encoder.
// Emits non-final stored block(s) (BFINAL=0, BTYPE=00) up to 65535 bytes each,
// terminated by an empty sync-flush stored block (00 00 00 ff ff -> ends with 00 00 ff ff).
// Compatible with zlib/OpenSSL/Dovecot/Gmail inflate(-15) streams without sending Z_STREAM_END.
pub fn mail_deflate_sync_encode(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    if n < 0 || off < 0 || off + n > len(src) || dst_off < 0 { return mail_err_proto() }
    mut w = dst_off
    mut pos = 0
    while pos < n {
        mut chunk = n - pos
        if chunk > 65535 { chunk = 65535 }
        let nlen = (chunk ^ 65535) & 65535
        if w + 5 + chunk > len(dst) { return mail_err_cap() }
        dst[w] = 0 // BFINAL=0, BTYPE=00
        dst[w + 1] = chunk & 255
        dst[w + 2] = (chunk >> 8) & 255
        dst[w + 3] = nlen & 255
        dst[w + 4] = (nlen >> 8) & 255
        w += 5
        buf_copy(dst, w, src, off + pos, chunk)
        w += chunk
        pos += chunk
    }
    if w + 5 > len(dst) { return mail_err_cap() }
    dst[w] = 0
    dst[w + 1] = 0
    dst[w + 2] = 0
    dst[w + 3] = 255
    dst[w + 4] = 255
    w += 5
    return w - dst_off
}

// Decodes one RFC 4978 Z_SYNC_FLUSH delimited raw-DEFLATE chunk (ending with 00 00 ff ff)
// from src[off..off+n] into dst[dst_off..]. Sets out_consumed[0] to wire bytes consumed.
// Works for Stored, Fixed-Huffman, and Dynamic-Huffman DEFLATE streams from Dovecot/Gmail/zlib.
// Falls back to direct BFINAL=1 inflate_raw_into when no sync-flush marker is present.
pub fn mail_inflate_sync_chunk(
    src: u8_buf, off: int, n: int,
    mut dst: u8_buf, dst_off: int, max_out: int,
    mut out_consumed: i64_buf
) -> int {
    out_consumed[0] = 0
    if n <= 0 || off < 0 || off + n > len(src) { return -1 }
    // Scan for 4-byte Z_SYNC_FLUSH marker: 00 00 ff ff
    mut m = -1
    mut i = off
    let lim = off + n - 4
    while i <= lim {
        if (src[i] & 255) == 0 && (src[i + 1] & 255) == 0 &&
           (src[i + 2] & 255) == 255 && (src[i + 3] & 255) == 255 {
            m = i
            break
        }
        i += 1
    }
    if m >= 0 {
        let clen = (m + 4) - off
        mut tmp = u8_buf(clen + 4)
        buf_copy(tmp, 0, src, off, clen)
        // Append final empty Fixed-Huffman EOB block: BFINAL=1, BTYPE=01, EOB(256)=0000000 -> [3, 0]
        tmp[clen] = 3
        tmp[clen + 1] = 0
        mut ep = i64_buf(2)
        let dn = inflate_raw_into(tmp, 0, clen + 2, dst, dst_off, max_out, ep)
        if dn >= 0 {
            out_consumed[0] = clen
            return dn
        }
        return -1
    }
    // Fallback: direct BFINAL=1 raw-DEFLATE block
    mut ep = i64_buf(2)
    let dn = inflate_raw_into(src, off, n, dst, dst_off, max_out, ep)
    if dn >= 0 {
        out_consumed[0] = ep[0] - off
        return dn
    }
    return -1
}

pub fn mail_conn_write_all(mut c: MailConn, mut src: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return 0 }
    if c.compressed == 0 {
        return mail_conn_raw_write(c, src, off, n)
    }
    // RFC 4978 Z_SYNC_FLUSH streaming raw-DEFLATE write (compatible with Dovecot/Gmail/zlib)
    let blocks = (n + 65534) / 65535
    let cap = n + blocks * 5 + 16
    mut ctmp = u8_buf(cap)
    let cn = mail_deflate_sync_encode(src, off, n, ctmp, 0)
    if cn < 0 { return mail_err_proto() }
    return mail_conn_raw_write(c, ctmp, 0, cn)
}

pub fn mail_conn_write_str(mut c: MailConn, s: str) -> int {
    let n = len(s)
    if n <= 0 { return 0 }
    mut b = u8_buf(n + 4)
    let _w = u8_write_str(b, 0, s)
    return mail_conn_write_all(c, b, 0, n)
}

pub fn mail_conn_write_line(mut c: MailConn, line: str) -> int {
    let n = len(line)
    mut b = u8_buf(n + 4)
    if n > 0 { let _w = u8_write_str(b, 0, line) }
    b[n] = 13
    b[n + 1] = 10
    let rc = mail_conn_write_all(c, b, 0, n + 2)
    buf_fill(b, 0)
    return rc
}

// Ensures at least 1 plaintext byte is available in active buffer (cbuf if compressed, else rbuf).
fn mail_conn_fill(mut c: MailConn, timeout_ms: int) -> int {
    if c.compressed == 0 {
        if c.rpos < c.rlen { return c.rlen - c.rpos }
        c.rpos = 0
        let nr = mail_conn_raw_read(c, c.rbuf, 0, len(c.rbuf), timeout_ms)
        if nr <= 0 {
            if nr == -60 { return mail_err_timeout() }
            if nr == 0 { return 0 }
            return mail_err_read()
        }
        c.rlen = nr
        return nr
    }

    if c.cpos < c.clen { return c.clen - c.cpos }
    c.cpos = 0
    c.clen = 0
    mut consumed = i64_buf(2)
    while 1 {
        if c.rpos < c.rlen {
            let avail = c.rlen - c.rpos
            let dn = mail_inflate_sync_chunk(c.rbuf, c.rpos, avail, c.cbuf, 0, len(c.cbuf), consumed)
            if dn >= 0 && consumed[0] > 0 {
                c.rpos += consumed[0]
                if c.rpos >= c.rlen {
                    c.rpos = 0
                    c.rlen = 0
                }
                c.clen = dn
                if dn > 0 { return dn }
                continue
            }
        }
        // Need more compressed bytes from the wire
        if c.rpos > 0 && c.rpos < c.rlen {
            let rem = c.rlen - c.rpos
            buf_copy(c.rbuf, 0, c.rbuf, c.rpos, rem)
            c.rlen = rem
            c.rpos = 0
        } else if c.rpos >= c.rlen {
            c.rpos = 0
            c.rlen = 0
        }
        let space = len(c.rbuf) - c.rlen
        if space <= 0 { return mail_err_cap() }
        let nr = mail_conn_raw_read(c, c.rbuf, c.rlen, space, timeout_ms)
        if nr <= 0 {
            if nr == -60 { return mail_err_timeout() }
            if nr == 0 { return 0 }
            return mail_err_read()
        }
        c.rlen += nr
    }
    return 0
}

// Reads one line ending in LF (strips trailing CRLF or LF) into `out` (appending to out.len).
// Returns bytes appended (>=0), mail_err_timeout() on timeout, or negative error.
// Note: sets out_got_eof[0] = 1 on clean EOF with 0 bytes read.
pub fn mail_conn_read_line_tmo(mut c: MailConn, mut out: MailBuf, max_len: int, timeout_ms: int) -> int {
    let start_len = out.len
    while 1 {
        let av = mail_conn_fill(c, timeout_ms)
        if av < 0 { return av }
        if av == 0 {
            if out.len == start_len { return mail_err_read() }
            return out.len - start_len
        }
        if c.compressed == 0 {
            let lf = u8_find_byte(c.rbuf, c.rpos, c.rlen, 10)
            if lf >= 0 {
                mut copy_end = lf
                if copy_end > c.rpos && (c.rbuf[copy_end - 1] & 255) == 13 {
                    copy_end -= 1
                }
                let chunk = copy_end - c.rpos
                if (out.len - start_len) + chunk > max_len { return mail_err_size() }
                if chunk > 0 { mail_buf_push_slice(out, c.rbuf, c.rpos, chunk) }
                // Handle CR split across previous fill
                if lf == c.rpos && out.len > start_len && (out.data[out.len - 1] & 255) == 13 {
                    out.len -= 1
                }
                c.rpos = lf + 1
                if c.rpos >= c.rlen { c.rpos = 0; c.rlen = 0 }
                return out.len - start_len
            }
            let chunk = c.rlen - c.rpos
            if (out.len - start_len) + chunk > max_len { return mail_err_size() }
            mail_buf_push_slice(out, c.rbuf, c.rpos, chunk)
            c.rpos = 0
            c.rlen = 0
        } else {
            let lf = u8_find_byte(c.cbuf, c.cpos, c.clen, 10)
            if lf >= 0 {
                mut copy_end = lf
                if copy_end > c.cpos && (c.cbuf[copy_end - 1] & 255) == 13 {
                    copy_end -= 1
                }
                let chunk = copy_end - c.cpos
                if (out.len - start_len) + chunk > max_len { return mail_err_size() }
                if chunk > 0 { mail_buf_push_slice(out, c.cbuf, c.cpos, chunk) }
                if lf == c.cpos && out.len > start_len && (out.data[out.len - 1] & 255) == 13 {
                    out.len -= 1
                }
                c.cpos = lf + 1
                if c.cpos >= c.clen { c.cpos = 0; c.clen = 0 }
                return out.len - start_len
            }
            let chunk = c.clen - c.cpos
            if (out.len - start_len) + chunk > max_len { return mail_err_size() }
            mail_buf_push_slice(out, c.cbuf, c.cpos, chunk)
            c.cpos = 0
            c.clen = 0
        }
    }
    return mail_err_read()
}

pub fn mail_conn_read_line(mut c: MailConn, mut out: MailBuf, max_len: int) -> int {
    return mail_conn_read_line_tmo(c, out, max_len, c.timeout_ms)
}

pub fn mail_conn_read_exact(mut c: MailConn, mut out: MailBuf, n: int) -> int {
    if n <= 0 { return 0 }
    mail_buf_grow(out, n)
    mut rem = n
    while rem > 0 {
        let av = mail_conn_fill(c, c.timeout_ms)
        if av < 0 { return av }
        if av == 0 { return mail_err_read() }
        mut take = av
        if take > rem { take = rem }
        if c.compressed == 0 {
            mail_buf_push_slice(out, c.rbuf, c.rpos, take)
            c.rpos += take
            if c.rpos >= c.rlen { c.rpos = 0; c.rlen = 0 }
        } else {
            mail_buf_push_slice(out, c.cbuf, c.cpos, take)
            c.cpos += take
            if c.cpos >= c.clen { c.cpos = 0; c.clen = 0 }
        }
        rem -= take
    }
    return n
}

pub fn mail_conn_close(mut c: MailConn) {
    if c.tls > 0 {
        io_tls_free(c.tls)
        c.tls = 0
    }
    if c.owns_ctx != 0 && c.tls_ctx > 0 {
        io_tls_free(c.tls_ctx)
        c.tls_ctx = 0
        c.owns_ctx = 0
    }
    if c.fd >= 0 {
        io_close(c.fd)
        c.fd = -1
    }
    return 0
}
