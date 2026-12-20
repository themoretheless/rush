// mail/auth_sec — Email Authentication & Security RFCs:
// DKIM (RFC 6376, RFC 8301, RFC 8463 Ed25519 & RSA-SHA256), ARC (RFC 8617),
// SPF (RFC 7208 w/ IPv4/IPv6 CIDR, macros & 10-lookup limit), DMARC (RFC 7489),
// Authentication-Results (RFC 8601), MTA-STS (RFC 8461), TLS-RPT (RFC 8460), S/MIME (RFC 1847/8551).

// ---------------------------------------------------------------------------
// 1. In-memory / Pluggable DNS Table (TXT, A, AAAA, MX, PTR)
// ---------------------------------------------------------------------------
struct MailDnsTable {
    // stride 6: kind (1=TXT,2=A,3=AAAA,4=MX,5=PTR), name_off, name_len, val_off, val_len, pref
    pool: MailBuf,
    recs: i64_buf,
    count: int,
    cap: int,
}

pub fn mail_dns_new() -> MailDnsTable {
    let cap = 64
    return MailDnsTable {
        pool: mail_buf_new(1024),
        recs: i64_buf(cap * 6),
        count: 0,
        cap: cap,
    }
}

fn mail_dns_add_rec(mut d: MailDnsTable, kind: int, name: str, val: str, pref: int) {
    if d.count >= d.cap {
        let nc = d.cap * 2
        mut nr = i64_buf(nc * 6)
        mut i = 0
        while i < d.count * 6 { nr[i] = d.recs[i]; i += 1 }
        d.recs = nr
        d.cap = nc
    }
    let ln = mail_str_lower(mail_str_trim(name))
    let b = d.count * 6
    d.recs[b] = kind
    d.recs[b + 1] = d.pool.len
    d.recs[b + 2] = len(ln)
    mail_buf_push_str(d.pool, ln)
    d.recs[b + 3] = d.pool.len
    d.recs[b + 4] = len(val)
    mail_buf_push_str(d.pool, val)
    d.recs[b + 5] = pref
    d.count += 1
    return 0
}

pub fn mail_dns_add_txt(mut d: MailDnsTable, name: str, txt: str) { return mail_dns_add_rec(d, 1, name, txt, 0) }
pub fn mail_dns_add_a(mut d: MailDnsTable, name: str, ip4: str) { return mail_dns_add_rec(d, 2, name, ip4, 0) }
pub fn mail_dns_add_aaaa(mut d: MailDnsTable, name: str, ip6: str) { return mail_dns_add_rec(d, 3, name, ip6, 0) }
pub fn mail_dns_add_mx(mut d: MailDnsTable, name: str, host: str, pref: int) { return mail_dns_add_rec(d, 4, name, host, pref) }
pub fn mail_dns_add_ptr(mut d: MailDnsTable, ip: str, host: str) { return mail_dns_add_rec(d, 5, ip, host, 0) }

pub fn mail_dns_query(d: MailDnsTable, kind: int, name: str) -> MailStrList {
    mut out = mail_str_list_new(4)
    let target = mail_str_lower(mail_str_trim(name))
    mut i = 0
    while i < d.count {
        let b = i * 6
        if d.recs[b] == kind && mail_buf_eq_ci_str(d.pool.data, d.recs[b + 1], d.recs[b + 2], target) != 0 {
            mail_str_list_push(out, str_from_u8(d.pool.data, d.recs[b + 3], d.recs[b + 4]))
        }
        i += 1
    }
    return out
}

// ---------------------------------------------------------------------------
// 2. DKIM Tag-Value Helpers, Canonicalization, Sign & Verify (RFC 6376 / 8301 / 8463)
// ---------------------------------------------------------------------------
fn dkim_tag_get(hdr_val: str, want_tag: str) -> str {
    let unf = mail_header_unfold(hdr_val)
    let n = len(unf)
    mut b = u8_buf(n + 4)
    if n > 0 { let _w = u8_write_str(b, 0, unf) }
    mut p = 0
    while p < n {
        mut semi = u8_find_byte(b, p, n, 59)
        if semi < 0 { semi = n }
        let eq = u8_find_byte(b, p, semi, 61)
        if eq > p {
            let k = mail_str_trim(str_from_u8(b, p, eq - p))
            if mail_str_eq(k, want_tag) != 0 {
                return mail_str_trim(str_from_u8(b, eq + 1, semi - (eq + 1)))
            }
        }
        p = semi + 1
    }
    return ""
}

fn dkim_strip_fws(s: str) -> str {
    let n = len(s)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, s) }
    mut out = mail_buf_new(n + 2)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c != 32 && c != 9 && c != 13 && c != 10 {
            mail_buf_push(out, c)
        }
        i += 1
    }
    return mail_buf_to_str(out)
}

// Relaxed body canonicalization (RFC 6376 §3.4.4)
pub fn dkim_canon_body_relaxed(body: u8_buf, off: int, n: int, mut out: MailBuf) {
    let start = out.len
    mut p = off
    let end = off + n
    mut line = mail_buf_new(256)
    while p < end {
        mut eol = mail_find_crlf(body, p, end)
        mut next_p = end
        if eol >= 0 { next_p = eol + 2 }
        else {
            let lf = u8_find_byte(body, p, end, 10)
            if lf >= 0 { eol = lf; next_p = lf + 1 }
            else { eol = end }
        }
        // Collapse WSP sequences to single SP; drop trailing WSP
        mail_buf_clear(line)
        mut in_wsp = 0
        mut i = p
        while i < eol {
            let c = body[i] & 255
            if c == 32 || c == 9 {
                in_wsp = 1
            } else {
                if in_wsp != 0 { mail_buf_push(line, 32); in_wsp = 0 }
                mail_buf_push(line, c)
            }
            i += 1
        }
        if line.len > 0 { mail_buf_push_slice(out, line.data, 0, line.len) }
        mail_buf_push_crlf(out)
        p = next_p
    }
    // Strip all trailing empty lines ("\r\n")
    while out.len >= start + 2 && (out.data[out.len - 2] & 255) == 13 && (out.data[out.len - 1] & 255) == 10 {
        if out.len == start + 2 {
            // Completely empty body -> empty string in relaxed mode
            out.len = start
            break
        }
        if (out.data[out.len - 4] & 255) == 13 && (out.data[out.len - 3] & 255) == 10 {
            out.len -= 2
        } else {
            break
        }
    }
    return 0
}

// Simple body canonicalization (RFC 6376 §3.4.3)
pub fn dkim_canon_body_simple(body: u8_buf, off: int, n: int, mut out: MailBuf) {
    let start = out.len
    if n > 0 {
        // Normalize bare LF to CRLF
        mut i = 0
        while i < n {
            let c = body[off + i] & 255
            if c == 13 && i + 1 < n && (body[off + i + 1] & 255) == 10 {
                mail_buf_push_crlf(out)
                i += 2
            } else if c == 10 {
                mail_buf_push_crlf(out)
                i += 1
            } else {
                mail_buf_push(out, c)
                i += 1
            }
        }
    }
    // Strip trailing empty lines, leave exactly one CRLF
    while out.len >= start + 4 &&
          (out.data[out.len - 4] & 255) == 13 && (out.data[out.len - 3] & 255) == 10 &&
          (out.data[out.len - 2] & 255) == 13 && (out.data[out.len - 1] & 255) == 10 {
        out.len -= 2
    }
    if out.len == start {
        mail_buf_push_crlf(out)
    } else if out.len < start + 2 || (out.data[out.len - 2] & 255) != 13 || (out.data[out.len - 1] & 255) != 10 {
        mail_buf_push_crlf(out)
    }
    return 0
}

// Relaxed header canonicalization (RFC 6376 §3.4.2): lowercase name, no WSP around ':', single SP WSP, trim end.
pub fn dkim_canon_header_relaxed(name: str, raw_val: str, mut out: MailBuf) {
    mail_buf_push_str(out, mail_str_lower(mail_str_trim(name)))
    mail_buf_push(out, 58)
    let unf = mail_header_unfold(raw_val)
    let n = len(unf)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, unf) }
    mut in_wsp = 0
    mut started = 0
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c == 32 || c == 9 {
            if started != 0 { in_wsp = 1 }
        } else {
            if in_wsp != 0 { mail_buf_push(out, 32); in_wsp = 0 }
            mail_buf_push(out, c)
            started = 1
        }
        i += 1
    }
    return 0
}

pub fn dkim_canon_header_simple(name: str, raw_val: str, mut out: MailBuf) {
    mail_buf_push_str(out, name)
    mail_buf_push(out, 58)
    mail_buf_push(out, 32)
    mail_buf_push_str(out, raw_val)
    return 0
}

struct DkimSig {
    version: str,
    alg: str,
    canon_hdr: str,
    canon_body: str,
    domain: str,
    selector: str,
    headers: str,
    bh_b64: str,
    b_b64: str,
    timestamp: int,
    expires: int,
    body_len: int,
    valid: int,
}

pub fn dkim_parse_sig(val: str) -> DkimSig {
    let v = dkim_tag_get(val, "v")
    let a = mail_str_lower(dkim_tag_get(val, "a"))
    let c = mail_str_lower(dkim_tag_get(val, "c"))
    let d = mail_str_lower(dkim_tag_get(val, "d"))
    let s = dkim_tag_get(val, "s")
    let h = mail_str_lower(dkim_tag_get(val, "h"))
    let bh = dkim_strip_fws(dkim_tag_get(val, "bh"))
    let b = dkim_strip_fws(dkim_tag_get(val, "b"))
    let t_s = dkim_tag_get(val, "t")
    let x_s = dkim_tag_get(val, "x")
    let l_s = dkim_tag_get(val, "l")

    mut ch = "simple"
    mut cb = "simple"
    if len(c) > 0 {
        mut cbuf = u8_buf(len(c) + 2)
        let _wc = u8_write_str(cbuf, 0, c)
        let sl = u8_find_byte(cbuf, 0, len(c), 47)
        if sl > 0 {
            ch = str_from_u8(cbuf, 0, sl)
            cb = str_from_u8(cbuf, sl + 1, len(c) - (sl + 1))
        } else {
            ch = c
        }
    }
    mut ts = 0
    mut ex = 0
    mut bl = -1
    if len(t_s) > 0 { ts = mail_str_parse_uint(t_s) }
    if len(x_s) > 0 { ex = mail_str_parse_uint(x_s) }
    if len(l_s) > 0 { bl = mail_str_parse_uint(l_s) }
    mut ok = 0
    if len(a) > 0 && len(d) > 0 && len(s) > 0 && len(h) > 0 && len(bh) > 0 && len(b) > 0 {
        ok = 1
    }
    return DkimSig {
        version: v, alg: a, canon_hdr: ch, canon_body: cb,
        domain: d, selector: s, headers: h, bh_b64: bh, b_b64: b,
        timestamp: ts, expires: ex, body_len: bl, valid: ok,
    }
}

struct DkimDnsKey {
    key_type: str, // "rsa" or "ed25519"
    pub_b64: str,
    valid: int,
}

pub fn dkim_parse_dns_key(txt: str) -> DkimDnsKey {
    let p = dkim_strip_fws(dkim_tag_get(txt, "p"))
    if len(p) == 0 { return DkimDnsKey { key_type: "", pub_b64: "", valid: 0 } } // revoked key
    mut k = mail_str_lower(dkim_tag_get(txt, "k"))
    if len(k) == 0 { k = "rsa" }
    return DkimDnsKey { key_type: k, pub_b64: p, valid: 1 }
}

pub fn dkim_format_dns_ed25519(pub32: u8_buf) -> str {
    return mail_cat2("v=DKIM1; k=ed25519; p=", mail_b64_encode(pub32, 0, 32))
}

// Replaces value of `b=<...>` tag with empty `b=` for signature verification (RFC 6376 §3.7).
fn dkim_clear_b_tag(raw_val: str) -> str {
    let n = len(raw_val)
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, raw_val)
    mut out = mail_buf_new(n + 4)
    mut p = 0
    while p < n {
        mut semi = u8_find_byte(b, p, n, 59)
        if semi < 0 { semi = n }
        let eq = u8_find_byte(b, p, semi, 61)
        if eq > p {
            let tag = mail_str_trim(str_from_u8(b, p, eq - p))
            if mail_str_eq(tag, "b") == 0 {
                mail_buf_push_slice(out, b, p, semi - p)
            } else {
                mail_buf_push_slice(out, b, p, eq - p + 1) // keep `b=` with empty value
            }
        } else {
            mail_buf_push_slice(out, b, p, semi - p)
        }
        if semi < n { mail_buf_push(out, 59) }
        p = semi + 1
    }
    return mail_buf_to_str(out)
}

fn dkim_split_h_list(h_csv: str) -> MailStrList {
    mut list = mail_str_list_new(16)
    let n = len(h_csv)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, h_csv) }
    mut p = 0
    while p < n {
        mut col = u8_find_byte(b, p, n, 58) // ':'
        if col < 0 { col = n }
        let nm = mail_str_lower(mail_str_trim(str_from_u8(b, p, col - p)))
        if len(nm) > 0 { mail_str_list_push(list, nm) }
        p = col + 1
    }
    return list
}

// Reconstructs DKIM signing input (canonicalized headers in bottom-up order + DKIM-Signature w/ empty b=).
fn dkim_build_signing_input(
    hdrs: MailHeaders,
    h_list: MailStrList,
    sig_hdr_name: str,
    sig_val_empty_b: str,
    relaxed_hdr: int,
    mut out: MailBuf
) {
    mut used = i64_buf(hdrs.count + 4)
    mut i = 0
    while i < h_list.count {
        let target = mail_str_list_get(h_list, i)
        // Search from bottom up (RFC 6376 §5.4.2)
        mut j = hdrs.count - 1
        while j >= 0 {
            if used[j] == 0 && mail_str_eq_ci(mail_headers_name_at(hdrs, j), target) != 0 {
                used[j] = 1
                if relaxed_hdr != 0 {
                    dkim_canon_header_relaxed(mail_headers_name_at(hdrs, j), mail_headers_val_at(hdrs, j), out)
                } else {
                    dkim_canon_header_simple(mail_headers_name_at(hdrs, j), mail_headers_val_at(hdrs, j), out)
                }
                mail_buf_push_crlf(out)
                break
            }
            j -= 1
        }
        i += 1
    }
    if relaxed_hdr != 0 {
        dkim_canon_header_relaxed(sig_hdr_name, sig_val_empty_b, out)
    } else {
        dkim_canon_header_simple(sig_hdr_name, sig_val_empty_b, out)
    }
    return 0
}

fn dkim_compute_body_hash(raw: u8_buf, body_off: int, body_len: int, relaxed_body: int, limit_l: int, mut out32: u8_buf) {
    mut cb = mail_buf_new(body_len + 8)
    if relaxed_body != 0 {
        dkim_canon_body_relaxed(raw, body_off, body_len, cb)
    } else {
        dkim_canon_body_simple(raw, body_off, body_len, cb)
    }
    mut use_len = cb.len
    if limit_l >= 0 && limit_l < use_len { use_len = limit_l }
    let _r = sha256_bytes(cb.data, 0, use_len, out32, 0)
    return 0
}

// Signs raw RFC 5322 message with Ed25519 (RFC 8463, `a=ed25519-sha256`, `c=relaxed/relaxed`).
pub fn dkim_sign_ed25519(
    raw_msg: u8_buf, off: int, n: int,
    domain: str, selector: str, headers_colon: str,
    seed32: u8_buf, timestamp_unix: int
) -> MailBuf {
    mut bo = i64_buf(2)
    let hdrs = mail_headers_parse(raw_msg, off, n, bo)
    let body_off = off + bo[0]
    mut body_len = n - bo[0]
    if body_len < 0 { body_len = 0 }

    mut bh = u8_buf(32)
    dkim_compute_body_hash(raw_msg, body_off, body_len, 1, -1, bh)
    let bh_b64 = mail_b64_encode(bh, 0, 32)

    mut h_csv = headers_colon
    if len(h_csv) == 0 { h_csv = "from:to:subject:date:message-id" }

    mut sig_pre = mail_buf_new(256)
    mail_buf_push_str(sig_pre, "v=1; a=ed25519-sha256; c=relaxed/relaxed; d=")
    mail_buf_push_str(sig_pre, domain)
    mail_buf_push_str(sig_pre, "; s=")
    mail_buf_push_str(sig_pre, selector)
    if timestamp_unix > 0 {
        mail_buf_push_str(sig_pre, "; t=")
        mail_buf_push_int(sig_pre, timestamp_unix)
    }
    mail_buf_push_str(sig_pre, "; h=")
    mail_buf_push_str(sig_pre, h_csv)
    mail_buf_push_str(sig_pre, "; bh=")
    mail_buf_push_str(sig_pre, bh_b64)
    mail_buf_push_str(sig_pre, "; b=")
    let sig_pre_s = mail_buf_to_str(sig_pre)

    let h_list = dkim_split_h_list(h_csv)
    mut sign_in = mail_buf_new(1024)
    dkim_build_signing_input(hdrs, h_list, "DKIM-Signature", sig_pre_s, 1, sign_in)

    // RFC 8463 §3.3: Ed25519 signs SHA-256(signing_input)
    mut h32 = u8_buf(32)
    let _rh = sha256_bytes(sign_in.data, 0, sign_in.len, h32, 0)
    mut sig64 = u8_buf(64)
    let _rs = ed25519_sign(seed32, h32, 0, 32, sig64, 0)
    let b_b64 = mail_b64_encode(sig64, 0, 64)

    mut out = mail_buf_new(n + 512)
    mail_buf_push_str(out, "DKIM-Signature: ")
    mail_buf_push_str(out, sig_pre_s)
    mail_buf_push_str(out, b_b64)
    mail_buf_push_crlf(out)
    mail_buf_push_slice(out, raw_msg, off, n)
    return out
}

// Signs raw RFC 5322 message with RSA-SHA256 (RFC 6376 / RFC 8301).
pub fn dkim_sign_rsa(
    raw_msg: u8_buf, off: int, n: int,
    domain: str, selector: str, headers_colon: str,
    priv: RsaPrivateKey, timestamp_unix: int
) -> MailBuf {
    mut bo = i64_buf(2)
    let hdrs = mail_headers_parse(raw_msg, off, n, bo)
    let body_off = off + bo[0]
    mut body_len = n - bo[0]
    if body_len < 0 { body_len = 0 }

    mut bh = u8_buf(32)
    dkim_compute_body_hash(raw_msg, body_off, body_len, 1, -1, bh)
    let bh_b64 = mail_b64_encode(bh, 0, 32)

    mut h_csv = headers_colon
    if len(h_csv) == 0 { h_csv = "from:to:subject:date:message-id" }

    mut sig_pre = mail_buf_new(256)
    mail_buf_push_str(sig_pre, "v=1; a=rsa-sha256; c=relaxed/relaxed; d=")
    mail_buf_push_str(sig_pre, domain)
    mail_buf_push_str(sig_pre, "; s=")
    mail_buf_push_str(sig_pre, selector)
    if timestamp_unix > 0 {
        mail_buf_push_str(sig_pre, "; t=")
        mail_buf_push_int(sig_pre, timestamp_unix)
    }
    mail_buf_push_str(sig_pre, "; h=")
    mail_buf_push_str(sig_pre, h_csv)
    mail_buf_push_str(sig_pre, "; bh=")
    mail_buf_push_str(sig_pre, bh_b64)
    mail_buf_push_str(sig_pre, "; b=")
    let sig_pre_s = mail_buf_to_str(sig_pre)

    let h_list = dkim_split_h_list(h_csv)
    mut sign_in = mail_buf_new(1024)
    dkim_build_signing_input(hdrs, h_list, "DKIM-Signature", sig_pre_s, 1, sign_in)

    mut sig_raw = u8_buf(priv.mod_bytes)
    let sl = rsa_sha256_sign(priv, sign_in.data, 0, sign_in.len, sig_raw, 0)
    if sl <= 0 { return mail_buf_new(64) }
    let b_b64 = mail_b64_encode(sig_raw, 0, sl)

    mut out = mail_buf_new(n + 1024)
    mail_buf_push_str(out, "DKIM-Signature: ")
    mail_buf_push_str(out, sig_pre_s)
    mail_buf_push_str(out, b_b64)
    mail_buf_push_crlf(out)
    mail_buf_push_slice(out, raw_msg, off, n)
    return out
}

// Verifies DKIM-Signature on message using provided DNS TXT record (`v=DKIM1; k=...; p=...`).
fn dkim_verify_hdr_val(
    raw_msg: u8_buf, body_off: int, body_len: int,
    hdrs: MailHeaders, sig_raw_val: str, dns_txt: str, now_unix: int
) -> int {
    if len(sig_raw_val) == 0 { return 0 }
    let sig = dkim_parse_sig(sig_raw_val)
    if sig.valid == 0 { return 0 }
    if sig.expires > 0 && now_unix > 0 && now_unix > sig.expires { return 0 }

    let dkey = dkim_parse_dns_key(dns_txt)
    if dkey.valid == 0 { return 0 }

    mut rel_b = 0
    if mail_str_eq(sig.canon_body, "relaxed") != 0 { rel_b = 1 }
    // The body hash always covers the whole body: a signature whose l= leaves trailing
    // content unsigned does not verify.
    mut bh_calc = u8_buf(32)
    dkim_compute_body_hash(raw_msg, body_off, body_len, rel_b, -1, bh_calc)
    mut bh_want = mail_buf_new(48)
    if mail_b64_decode_str(sig.bh_b64, bh_want) != 32 { return 0 }
    if ct_eq_buf(bh_calc, 0, bh_want.data, 0, 32) == 0 { return 0 }

    mut rel_h = 0
    if mail_str_eq(sig.canon_hdr, "relaxed") != 0 { rel_h = 1 }
    let cleared = dkim_clear_b_tag(sig_raw_val)
    let h_list = dkim_split_h_list(sig.headers)
    // RFC 6376 §5.4, §6.1.1: From must be signed. A From field the signature does not cover
    // (an instance added after signing) fails verification instead of riding along.
    mut h_from = 0
    mut hi = 0
    while hi < h_list.count {
        if mail_str_eq_ci(mail_str_list_get(h_list, hi), "from") != 0 { h_from += 1 }
        hi += 1
    }
    mut m_from = 0
    mut mi = 0
    while mi < hdrs.count {
        if mail_str_eq_ci(mail_headers_name_at(hdrs, mi), "from") != 0 { m_from += 1 }
        mi += 1
    }
    if h_from == 0 || m_from > h_from { return 0 }
    mut sign_in = mail_buf_new(1024)
    dkim_build_signing_input(hdrs, h_list, "DKIM-Signature", cleared, rel_h, sign_in)

    mut b_raw = mail_buf_new(512)
    let b_len = mail_b64_decode_str(sig.b_b64, b_raw)
    if b_len <= 0 { return 0 }

    mut pk_raw = mail_buf_new(512)
    let pk_len = mail_b64_decode_str(dkey.pub_b64, pk_raw)
    if pk_len <= 0 { return 0 }

    if mail_str_eq(sig.alg, "ed25519-sha256") != 0 {
        if pk_len != 32 || b_len != 64 { return 0 }
        mut h32 = u8_buf(32)
        let _rh = sha256_bytes(sign_in.data, 0, sign_in.len, h32, 0)
        return ed25519_verify(pk_raw.data, h32, 0, 32, b_raw.data, 0)
    }
    if mail_str_eq(sig.alg, "rsa-sha256") != 0 {
        let pubk = rsa_parse_public_der(pk_raw.data, 0, pk_len)
        return rsa_sha256_verify(pubk, sign_in.data, 0, sign_in.len, b_raw.data, 0, b_len)
    }
    return 0
}

// Returns 1 on pass, 0 on fail (verifies first DKIM-Signature header).
pub fn dkim_verify(raw_msg: u8_buf, off: int, n: int, dns_txt: str, now_unix: int) -> int {
    mut bo = i64_buf(2)
    let hdrs = mail_headers_parse(raw_msg, off, n, bo)
    let sig_raw_val = mail_headers_get(hdrs, "DKIM-Signature")
    let body_off = off + bo[0]
    mut body_len = n - bo[0]
    if body_len < 0 { body_len = 0 }
    return dkim_verify_hdr_val(raw_msg, body_off, body_len, hdrs, sig_raw_val, dns_txt, now_unix)
}

// Multi-signature DKIM verifier: checks ALL DKIM-Signature headers against `dns` table.
// Returns number of valid signatures (>= 0).
pub fn dkim_verify_count(raw_msg: u8_buf, off: int, n: int, dns: MailDnsTable, now_unix: int) -> int {
    mut bo = i64_buf(2)
    let hdrs = mail_headers_parse(raw_msg, off, n, bo)
    let body_off = off + bo[0]
    mut body_len = n - bo[0]
    if body_len < 0 { body_len = 0 }
    mut passed = 0
    mut i = 0
    while i < hdrs.count {
        if mail_str_eq_ci(mail_headers_name_at(hdrs, i), "DKIM-Signature") != 0 {
            let sval = mail_headers_val_at(hdrs, i)
            let sig = dkim_parse_sig(sval)
            if sig.valid != 0 {
                let qname = mail_cat3(sig.selector, "._domainkey.", sig.domain)
                let txts = mail_dns_query(dns, 1, qname)
                mut ti = 0
                while ti < txts.count {
                    let rec = mail_str_list_get(txts, ti)
                    if dkim_verify_hdr_val(raw_msg, body_off, body_len, hdrs, sval, rec, now_unix) != 0 {
                        passed += 1
                        break
                    }
                    ti += 1
                }
            }
        }
        i += 1
    }
    return passed
}

// Returns 1 if at least one DKIM-Signature verifies against `dns`, else 0.
pub fn dkim_verify_all(raw_msg: u8_buf, off: int, n: int, dns: MailDnsTable, now_unix: int) -> int {
    if dkim_verify_count(raw_msg, off, n, dns, now_unix) > 0 { return 1 }
    return 0
}

// ---------------------------------------------------------------------------
// 3. ARC — Authenticated Received Chain (RFC 8617)
// ---------------------------------------------------------------------------
fn arc_find_hdr_by_i(hdrs: MailHeaders, name: str, target_i: int) -> str {
    mut k = 0
    while k < hdrs.count {
        if mail_str_eq_ci(mail_headers_name_at(hdrs, k), name) != 0 {
            let v = mail_headers_val_at(hdrs, k)
            let iv = mail_str_parse_uint(dkim_tag_get(v, "i"))
            if iv == target_i { return v }
        }
        k += 1
    }
    return ""
}

fn arc_build_seal_input(hdrs: MailHeaders, max_i: int, cur_as_empty_b: str, mut out: MailBuf) {
    mut idx = 1
    while idx <= max_i {
        let aar = arc_find_hdr_by_i(hdrs, "ARC-Authentication-Results", idx)
        if len(aar) > 0 {
            dkim_canon_header_relaxed("arc-authentication-results", aar, out)
            mail_buf_push_crlf(out)
        }
        let ams = arc_find_hdr_by_i(hdrs, "ARC-Message-Signature", idx)
        if len(ams) > 0 {
            dkim_canon_header_relaxed("arc-message-signature", ams, out)
            mail_buf_push_crlf(out)
        }
        if idx < max_i {
            let asl = arc_find_hdr_by_i(hdrs, "ARC-Seal", idx)
            if len(asl) > 0 {
                dkim_canon_header_relaxed("arc-seal", asl, out)
                mail_buf_push_crlf(out)
            }
        }
        idx += 1
    }
    dkim_canon_header_relaxed("arc-seal", cur_as_empty_b, out)
    return 0
}

pub fn arc_seal_ed25519(
    raw_msg: MailBuf,
    instance_i: int, domain: str, selector: str,
    auth_results: str, cv_str: str, seed32: u8_buf
) -> MailBuf {
    let off = 0
    let n = raw_msg.len
    mut bo = i64_buf(2)
    let hdrs = mail_headers_parse(raw_msg.data, off, n, bo)
    let body_off = off + bo[0]
    mut body_len = n - bo[0]
    if body_len < 0 { body_len = 0 }

    // 1. ARC-Authentication-Results
    mut aar_b = mail_buf_new(256)
    mail_buf_push_str(aar_b, "i=")
    mail_buf_push_int(aar_b, instance_i)
    mail_buf_push_str(aar_b, "; ")
    mail_buf_push_str(aar_b, auth_results)
    let aar_val = mail_buf_to_str(aar_b)

    // 2. ARC-Message-Signature (Ed25519, relaxed/relaxed)
    mut bh = u8_buf(32)
    dkim_compute_body_hash(raw_msg.data, body_off, body_len, 1, -1, bh)
    let bh_b64 = mail_b64_encode(bh, 0, 32)
    let h_csv = "from:to:subject:date:message-id"
    mut ams_pre = mail_buf_new(256)
    mail_buf_push_str(ams_pre, "i="); mail_buf_push_int(ams_pre, instance_i)
    mail_buf_push_str(ams_pre, "; a=ed25519-sha256; c=relaxed/relaxed; d="); mail_buf_push_str(ams_pre, domain)
    mail_buf_push_str(ams_pre, "; s="); mail_buf_push_str(ams_pre, selector)
    mail_buf_push_str(ams_pre, "; h="); mail_buf_push_str(ams_pre, h_csv)
    mail_buf_push_str(ams_pre, "; bh="); mail_buf_push_str(ams_pre, bh_b64)
    mail_buf_push_str(ams_pre, "; b=")
    let ams_pre_s = mail_buf_to_str(ams_pre)
    mut ams_in = mail_buf_new(1024)
    dkim_build_signing_input(hdrs, dkim_split_h_list(h_csv), "ARC-Message-Signature", ams_pre_s, 1, ams_in)
    mut h32 = u8_buf(32)
    let _rh1 = sha256_bytes(ams_in.data, 0, ams_in.len, h32, 0)
    mut sig64 = u8_buf(64)
    let _rs1 = ed25519_sign(seed32, h32, 0, 32, sig64, 0)
    let ams_val = mail_cat2(ams_pre_s, mail_b64_encode(sig64, 0, 64))

    // Append new AAR + AMS temporarily to hdrs so AS seal covers them
    mail_headers_add_raw(hdrs, "ARC-Authentication-Results", aar_val)
    mail_headers_add_raw(hdrs, "ARC-Message-Signature", ams_val)

    // 3. ARC-Seal (covers AAR/AMS/AS 1..instance_i-1 + AAR/AMS instance_i)
    mut as_pre = mail_buf_new(256)
    mail_buf_push_str(as_pre, "i="); mail_buf_push_int(as_pre, instance_i)
    mail_buf_push_str(as_pre, "; a=ed25519-sha256; cv="); mail_buf_push_str(as_pre, cv_str)
    mail_buf_push_str(as_pre, "; d="); mail_buf_push_str(as_pre, domain)
    mail_buf_push_str(as_pre, "; s="); mail_buf_push_str(as_pre, selector)
    mail_buf_push_str(as_pre, "; b=")
    let as_pre_s = mail_buf_to_str(as_pre)
    mut as_in = mail_buf_new(1024)
    arc_build_seal_input(hdrs, instance_i, as_pre_s, as_in)
    let _rh2 = sha256_bytes(as_in.data, 0, as_in.len, h32, 0)
    let _rs2 = ed25519_sign(seed32, h32, 0, 32, sig64, 0)
    let as_val = mail_cat2(as_pre_s, mail_b64_encode(sig64, 0, 64))

    mut out = mail_buf_new(n + 1024)
    mail_buf_push_str(out, "ARC-Seal: "); mail_buf_push_str(out, as_val); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "ARC-Message-Signature: "); mail_buf_push_str(out, ams_val); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "ARC-Authentication-Results: "); mail_buf_push_str(out, aar_val); mail_buf_push_crlf(out)
    mail_buf_push_slice(out, raw_msg.data, off, n)
    return out
}

pub fn arc_verify_chain(raw_msg: u8_buf, off: int, n: int, dns: MailDnsTable) -> int {
    mut bo = i64_buf(2)
    let hdrs = mail_headers_parse(raw_msg, off, n, bo)
    let max_i = mail_headers_get_all_count(hdrs, "ARC-Seal")
    if max_i <= 0 { return 0 }
    if mail_headers_get_all_count(hdrs, "ARC-Message-Signature") != max_i { return 0 }
    if mail_headers_get_all_count(hdrs, "ARC-Authentication-Results") != max_i { return 0 }

    let body_off = off + bo[0]
    mut body_len = n - bo[0]
    if body_len < 0 { body_len = 0 }

    // Verify each ARC-Seal i = 1..max_i
    mut idx = 1
    while idx <= max_i {
        let asl = arc_find_hdr_by_i(hdrs, "ARC-Seal", idx)
        if len(asl) == 0 { return 0 }
        let cv = mail_str_lower(dkim_tag_get(asl, "cv"))
        if idx == 1 && mail_str_eq(cv, "none") == 0 { return 0 }
        if idx > 1 && mail_str_eq(cv, "pass") == 0 { return 0 }

        let dom = dkim_tag_get(asl, "d")
        let sel = dkim_tag_get(asl, "s")
        let b_b64 = dkim_strip_fws(dkim_tag_get(asl, "b"))
        let qname = mail_cat4(sel, "._domainkey.", dom, "")
        let txts = mail_dns_query(dns, 1, qname)
        if txts.count <= 0 { return 0 }
        let dkey = dkim_parse_dns_key(mail_str_list_get(txts, 0))
        if dkey.valid == 0 { return 0 }

        mut as_in = mail_buf_new(1024)
        arc_build_seal_input(hdrs, idx, dkim_clear_b_tag(asl), as_in)
        mut h32 = u8_buf(32)
        let _rh = sha256_bytes(as_in.data, 0, as_in.len, h32, 0)
        mut sig_b = mail_buf_new(128)
        mut pk_b = mail_buf_new(128)
        if mail_b64_decode_str(b_b64, sig_b) != 64 { return 0 }
        if mail_b64_decode_str(dkey.pub_b64, pk_b) != 32 { return 0 }
        if ed25519_verify(pk_b.data, h32, 0, 32, sig_b.data, 0) == 0 { return 0 }
        idx += 1
    }

    // Verify latest ARC-Message-Signature (body + headers)
    let ams = arc_find_hdr_by_i(hdrs, "ARC-Message-Signature", max_i)
    let ams_sig = dkim_parse_sig(ams)
    if ams_sig.valid == 0 { return 0 }
    let txts = mail_dns_query(dns, 1, mail_cat3(ams_sig.selector, "._domainkey.", ams_sig.domain))
    if txts.count <= 0 { return 0 }
    let dkey = dkim_parse_dns_key(mail_str_list_get(txts, 0))
    if dkey.valid == 0 { return 0 }

    mut bh_calc = u8_buf(32)
    dkim_compute_body_hash(raw_msg, body_off, body_len, 1, -1, bh_calc)
    mut bh_want = mail_buf_new(48)
    if mail_b64_decode_str(ams_sig.bh_b64, bh_want) != 32 { return 0 }
    if ct_eq_buf(bh_calc, 0, bh_want.data, 0, 32) == 0 { return 0 }

    mut ams_in = mail_buf_new(1024)
    dkim_build_signing_input(hdrs, dkim_split_h_list(ams_sig.headers), "ARC-Message-Signature", dkim_clear_b_tag(ams), 1, ams_in)
    mut h32 = u8_buf(32)
    let _rh2 = sha256_bytes(ams_in.data, 0, ams_in.len, h32, 0)
    mut sig_b = mail_buf_new(128)
    mut pk_b = mail_buf_new(128)
    if mail_b64_decode_str(ams_sig.b_b64, sig_b) != 64 { return 0 }
    if mail_b64_decode_str(dkey.pub_b64, pk_b) != 32 { return 0 }
    return ed25519_verify(pk_b.data, h32, 0, 32, sig_b.data, 0)
}

// ---------------------------------------------------------------------------
// 4. SPF — Sender Policy Framework (RFC 7208)
// ---------------------------------------------------------------------------
pub fn spf_none() -> int { return 0 }
pub fn spf_neutral() -> int { return 1 }
pub fn spf_pass() -> int { return 2 }
pub fn spf_fail() -> int { return 3 }
pub fn spf_softfail() -> int { return 4 }
pub fn spf_temperror() -> int { return 5 }
pub fn spf_permerror() -> int { return 6 }

pub fn spf_result_name(r: int) -> str {
    if r == 2 { return "pass" }
    if r == 3 { return "fail" }
    if r == 4 { return "softfail" }
    if r == 1 { return "neutral" }
    if r == 5 { return "temperror" }
    if r == 6 { return "permerror" }
    return "none"
}

fn spf_parse_ipv4(ip: str, mut out_u32: i64_buf) -> int {
    let n = len(ip)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, ip) }
    mut acc = 0
    mut parts = 0
    mut p = 0
    while p <= n {
        mut dot = u8_find_byte(b, p, n, 46)
        if dot < 0 { dot = n }
        let v = mail_parse_uint(b, p, dot - p)
        if v < 0 || v > 255 { return 0 }
        acc = (acc << 8) + v
        parts += 1
        if dot >= n { break }
        p = dot + 1
    }
    if parts != 4 { return 0 }
    out_u32[0] = acc & 4294967295
    return 1
}

pub fn spf_match_ipv4_cidr(ip: str, cidr: str) -> int {
    let n = len(cidr)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, cidr) }
    let sl = u8_find_byte(b, 0, n, 47)
    mut net_s = cidr
    mut prefix = 32
    if sl > 0 {
        net_s = str_from_u8(b, 0, sl)
        prefix = mail_parse_uint(b, sl + 1, n - (sl + 1))
        if prefix < 0 || prefix > 32 { return 0 }
    }
    mut a = i64_buf(2)
    mut net = i64_buf(2)
    if spf_parse_ipv4(ip, a) == 0 || spf_parse_ipv4(net_s, net) == 0 { return 0 }
    if prefix == 0 { return 1 }
    let sh = 32 - prefix
    if ((a[0] >> sh) & 4294967295) == ((net[0] >> sh) & 4294967295) { return 1 }
    return 0
}

// Parses IPv6 into 8 16-bit groups (supports `::` compression).
fn spf_parse_ipv6(ip: str, mut g8: i64_buf) -> int {
    mut i = 0
    while i < 8 { g8[i] = 0; i += 1 }
    let n = len(ip)
    if n < 2 { return 0 }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, ip)
    if u8_find_byte(b, 0, n, 58) < 0 { return 0 }

    mut left = i64_buf(8); mut ln = 0
    mut right = i64_buf(8); mut rn = 0
    mut saw_dcol = 0
    mut p = 0
    while p < n {
        if (b[p] & 255) == 58 {
            if p + 1 < n && (b[p + 1] & 255) == 58 {
                if saw_dcol != 0 { return 0 }
                saw_dcol = 1
                p += 2
                continue
            }
            p += 1
            continue
        }
        mut col = u8_find_byte(b, p, n, 58)
        if col < 0 { col = n }
        let gl = col - p
        if gl <= 0 || gl > 4 { return 0 }
        mut val = 0
        mut k = p
        while k < col {
            let hd = mail_hex_val(b[k])
            if hd < 0 { return 0 }
            val = (val << 4) + hd
            k += 1
        }
        if saw_dcol == 0 {
            if ln >= 8 { return 0 }
            left[ln] = val; ln += 1
        } else {
            if rn >= 8 { return 0 }
            right[rn] = val; rn += 1
        }
        p = col
    }
    if saw_dcol == 0 && ln != 8 { return 0 }
    if ln + rn > 8 { return 0 }
    i = 0
    while i < ln { g8[i] = left[i]; i += 1 }
    i = 0
    while i < rn { g8[8 - rn + i] = right[i]; i += 1 }
    return 1
}

pub fn spf_match_ipv6_cidr(ip: str, cidr: str) -> int {
    let n = len(cidr)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, cidr) }
    let sl = u8_find_byte(b, 0, n, 47)
    mut net_s = cidr
    mut prefix = 128
    if sl > 0 {
        net_s = str_from_u8(b, 0, sl)
        prefix = mail_parse_uint(b, sl + 1, n - (sl + 1))
        if prefix < 0 || prefix > 128 { return 0 }
    }
    mut a = i64_buf(8)
    mut net = i64_buf(8)
    if spf_parse_ipv6(ip, a) == 0 || spf_parse_ipv6(net_s, net) == 0 { return 0 }
    mut rem = prefix
    mut i = 0
    while i < 8 && rem > 0 {
        if rem >= 16 {
            if a[i] != net[i] { return 0 }
            rem -= 16
        } else {
            let sh = 16 - rem
            if (a[i] >> sh) != (net[i] >> sh) { return 0 }
            rem = 0
        }
        i += 1
    }
    return 1
}

fn spf_is_delim(ch: int, delims: u8_buf, dlen: int) -> int {
    let c = ch & 255
    if dlen <= 0 {
        if c == 46 { return 1 }
        return 0
    }
    mut i = 0
    while i < dlen {
        if (delims[i] & 255) == c { return 1 }
        i += 1
    }
    return 0
}

// RFC 7208 §7 Macro Expander (`%{s}`, `%{l}`, `%{o}`, `%{d}`, `%{i}`, `%{v}`, `%{h}`, `%%`, `%_`, `%-`)
// Supports digit truncation (`%{d2}`), reverse (`%{d2r}`), custom delimiters (`%{s.-}`),
// and uppercase URL percent-encoding (`%{S}`, `%{D}`).
pub fn spf_expand_macro(tmpl: str, ip: str, mail_from: str, helo: str, domain: str) -> str {
    let parsed = mail_parse_addr(mail_from)
    let local = parsed.local
    mut sender_dom = parsed.domain
    if len(sender_dom) == 0 { sender_dom = domain }
    let is_v6 = (u8_find_byte(mail_str_to_buf(ip).data, 0, len(ip), 58) >= 0)

    let n = len(tmpl)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, tmpl) }
    mut out = mail_buf_new(n + 64)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c == 37 && i + 1 < n {
            let nc = b[i + 1] & 255
            if nc == 37 { mail_buf_push(out, 37); i += 2; continue }
            if nc == 95 { mail_buf_push(out, 32); i += 2; continue }
            if nc == 45 { mail_buf_push_str(out, "%20"); i += 2; continue }
            if nc == 123 {
                let close = u8_find_byte(b, i + 2, n, 125)
                if close > i + 2 {
                    let raw_mc = b[i + 2] & 255
                    mut is_upper = 0
                    if raw_mc >= 65 && raw_mc <= 90 { is_upper = 1 }
                    let mc = mail_ascii_lower(raw_mc)
                    mut val = ""
                    if mc == 115 { val = mail_from }
                    else if mc == 108 { val = local }
                    else if mc == 111 { val = sender_dom }
                    else if mc == 100 { val = domain }
                    else if mc == 105 { val = ip }
                    else if mc == 104 { val = helo }
                    else if mc == 118 {
                        if is_v6 { val = "ip6" } else { val = "in-addr" }
                    }
                    // Parse optional digits, 'r', and delimiter chars in b[i+3..close]
                    mut sp = i + 3
                    mut dig_start = sp
                    while sp < close && mail_ascii_is_digit(b[sp]) != 0 { sp += 1 }
                    mut keep_n = 0
                    if sp > dig_start { keep_n = mail_parse_uint(b, dig_start, sp - dig_start) }
                    mut do_rev = 0
                    if sp < close && mail_ascii_lower(b[sp]) == 114 {
                        do_rev = 1
                        sp += 1
                    }
                    mut delims = u8_buf(16)
                    mut dlen = 0
                    while sp < close && dlen < 16 {
                        delims[dlen] = b[sp] & 255
                        dlen += 1
                        sp += 1
                    }
                    if do_rev != 0 || keep_n > 0 || dlen > 0 {
                        mut labels = mail_str_list_new(8)
                        mut vb = mail_str_to_buf(val)
                        mut ls = 0
                        mut vi = 0
                        while vi <= vb.len {
                            if vi == vb.len || spf_is_delim(vb.data[vi], delims, dlen) != 0 {
                                mail_str_list_push(labels, str_from_u8(vb.data, ls, vi - ls))
                                ls = vi + 1
                            }
                            vi += 1
                        }
                        if do_rev != 0 {
                            mut rev_l = mail_str_list_new(labels.count + 2)
                            mut li = labels.count - 1
                            while li >= 0 {
                                mail_str_list_push(rev_l, mail_str_list_get(labels, li))
                                li -= 1
                            }
                            labels = rev_l
                        }
                        mut start_l = 0
                        if keep_n > 0 && keep_n < labels.count {
                            start_l = labels.count - keep_n
                        }
                        mut joined = mail_buf_new(len(val) + 4)
                        mut ji = start_l
                        while ji < labels.count {
                            if ji > start_l { mail_buf_push(joined, 46) }
                            mail_buf_push_str(joined, mail_str_list_get(labels, ji))
                            ji += 1
                        }
                        val = mail_buf_to_str(joined)
                    }
                    if is_upper != 0 { val = url_encode(val) }
                    mail_buf_push_str(out, val)
                    i = close + 1
                    continue
                }
            }
        }
        mail_buf_push(out, c)
        i += 1
    }
    return mail_buf_to_str(out)
}

// Parses optional domain-spec + dual-cidr (`[domain][/v4][//v6]`).
// Stores out_cidr[0]=v4_prefix (default 32), out_cidr[1]=v6_prefix (default 128).
fn spf_parse_target_cidr(spec: str, default_dom: str, ip: str, mail_from: str, helo: str, mut out_cidr: i64_buf) -> str {
    out_cidr[0] = 32
    out_cidr[1] = 128
    if len(spec) == 0 { return default_dom }
    mut sb = mail_str_to_buf(spec)
    mut dom_end = sb.len
    mut sl = u8_find_byte(sb.data, 0, sb.len, 47) // '/'
    if sl >= 0 {
        dom_end = sl
        if sl + 1 < sb.len && (sb.data[sl + 1] & 255) == 47 {
            // `//v6`
            let v6 = mail_parse_uint(sb.data, sl + 2, sb.len - (sl + 2))
            if v6 >= 0 && v6 <= 128 { out_cidr[1] = v6 }
        } else {
            let dsl = u8_find(sb.data, sl + 1, sb.len, "//")
            if dsl >= 0 {
                let v4 = mail_parse_uint(sb.data, sl + 1, dsl - (sl + 1))
                let v6 = mail_parse_uint(sb.data, dsl + 2, sb.len - (dsl + 2))
                if v4 >= 0 && v4 <= 32 { out_cidr[0] = v4 }
                if v6 >= 0 && v6 <= 128 { out_cidr[1] = v6 }
            } else {
                let v4 = mail_parse_uint(sb.data, sl + 1, sb.len - (sl + 1))
                if v4 >= 0 && v4 <= 32 { out_cidr[0] = v4 }
            }
        }
    }
    if dom_end <= 0 { return default_dom }
    return spf_expand_macro(str_from_u8(sb.data, 0, dom_end), ip, mail_from, helo, default_dom)
}

fn spf_match_host_cidr(dns: MailDnsTable, host: str, ip: str, v4_pref: int, v6_pref: int) -> int {
    let a_recs = mail_dns_query(dns, 2, host)
    mut ai = 0
    while ai < a_recs.count {
        mut cidr = mail_buf_new(32)
        mail_buf_push_str(cidr, mail_str_list_get(a_recs, ai))
        mail_buf_push(cidr, 47)
        mail_buf_push_int(cidr, v4_pref)
        if spf_match_ipv4_cidr(ip, mail_buf_to_str(cidr)) != 0 { return 1 }
        ai += 1
    }
    let aaaa_recs = mail_dns_query(dns, 3, host)
    ai = 0
    while ai < aaaa_recs.count {
        mut cidr = mail_buf_new(64)
        mail_buf_push_str(cidr, mail_str_list_get(aaaa_recs, ai))
        mail_buf_push(cidr, 47)
        mail_buf_push_int(cidr, v6_pref)
        if spf_match_ipv6_cidr(ip, mail_buf_to_str(cidr)) != 0 { return 1 }
        ai += 1
    }
    return 0
}

fn spf_ptr_host_matches(host_l: str, target_l: str) -> int {
    if mail_str_eq(host_l, target_l) != 0 { return 1 }
    let suf = mail_cat2(".", target_l)
    if len(host_l) > len(suf) {
        mut hb = mail_str_to_buf(host_l)
        if mail_buf_eq_ci_str(hb.data, hb.len - len(suf), len(suf), suf) != 0 { return 1 }
    }
    return 0
}

fn spf_check_rec(dns: MailDnsTable, ip: str, mail_from: str, helo: str, domain: str, mut lookups: i64_buf, depth: int) -> int {
    if depth > 10 || lookups[0] > 10 { return spf_permerror() }
    let txts = mail_dns_query(dns, 1, domain)
    mut rec = ""
    mut i = 0
    while i < txts.count {
        let t = mail_str_list_get(txts, i)
        if mail_str_starts_ci(t, "v=spf1") != 0 {
            if len(t) == 6 || mail_str_starts_ci(t, "v=spf1 ") != 0 {
                if len(rec) > 0 { return spf_permerror() } // multiple SPF records
                rec = t
            }
        }
        i += 1
    }
    if len(rec) == 0 { return spf_none() }

    mut rb = mail_str_to_buf(rec)
    mut redirect_dom = ""
    mut p = 6
    while p < rb.len {
        while p < rb.len && ((rb.data[p] & 255) == 32 || (rb.data[p] & 255) == 9) { p += 1 }
        if p >= rb.len { break }
        mut sp = u8_find_byte(rb.data, p, rb.len, 32)
        if sp < 0 { sp = rb.len }
        let tok = str_from_u8(rb.data, p, sp - p)
        p = sp + 1
        if len(tok) == 0 { continue }

        // Handle redirect= modifier
        if mail_str_starts_ci(tok, "redirect=") != 0 {
            mut tb = mail_str_to_buf(tok)
            redirect_dom = spf_expand_macro(str_from_u8(tb.data, 9, tb.len - 9), ip, mail_from, helo, domain)
            continue
        }
        if mail_str_starts_ci(tok, "exp=") != 0 { continue }

        // Mechanism qualifier: +, -, ~, ? (default '+')
        mut tb = mail_str_to_buf(tok)
        mut q = tb.data[0] & 255
        mut m_start = 0
        mut qual_res = spf_pass()
        if q == 43 { qual_res = spf_pass(); m_start = 1 }
        else if q == 45 { qual_res = spf_fail(); m_start = 1 }
        else if q == 126 { qual_res = spf_softfail(); m_start = 1 }
        else if q == 63 { qual_res = spf_neutral(); m_start = 1 }
        let mech = str_from_u8(tb.data, m_start, tb.len - m_start)

        if mail_str_eq_ci(mech, "all") != 0 {
            return qual_res
        }
        if mail_str_starts_ci(mech, "ip4:") != 0 {
            mut mb = mail_str_to_buf(mech)
            if spf_match_ipv4_cidr(ip, str_from_u8(mb.data, 4, mb.len - 4)) != 0 { return qual_res }
        } else if mail_str_starts_ci(mech, "ip6:") != 0 {
            mut mb = mail_str_to_buf(mech)
            if spf_match_ipv6_cidr(ip, str_from_u8(mb.data, 4, mb.len - 4)) != 0 { return qual_res }
        } else if mail_str_starts_ci(mech, "include:") != 0 {
            lookups[0] += 1
            if lookups[0] > 10 { return spf_permerror() }
            mut mb = mail_str_to_buf(mech)
            let idom = spf_expand_macro(str_from_u8(mb.data, 8, mb.len - 8), ip, mail_from, helo, domain)
            let sub = spf_check_rec(dns, ip, mail_from, helo, idom, lookups, depth + 1)
            if sub == spf_pass() { return qual_res }
            if sub == spf_permerror() || sub == spf_none() { return spf_permerror() }
            if sub == spf_temperror() { return spf_temperror() }
        } else if mail_str_eq_ci(mech, "a") != 0 || mail_str_starts_ci(mech, "a:") != 0 || mail_str_starts_ci(mech, "a/") != 0 {
            lookups[0] += 1
            if lookups[0] > 10 { return spf_permerror() }
            mut spec = ""
            if mail_str_starts_ci(mech, "a:") != 0 {
                mut mb = mail_str_to_buf(mech)
                spec = str_from_u8(mb.data, 2, mb.len - 2)
            } else if mail_str_starts_ci(mech, "a/") != 0 {
                mut mb = mail_str_to_buf(mech)
                spec = str_from_u8(mb.data, 1, mb.len - 1)
            }
            mut c2 = i64_buf(2)
            let target = spf_parse_target_cidr(spec, domain, ip, mail_from, helo, c2)
            if spf_match_host_cidr(dns, target, ip, c2[0], c2[1]) != 0 { return qual_res }
        } else if mail_str_eq_ci(mech, "mx") != 0 || mail_str_starts_ci(mech, "mx:") != 0 || mail_str_starts_ci(mech, "mx/") != 0 {
            lookups[0] += 1
            if lookups[0] > 10 { return spf_permerror() }
            mut spec = ""
            if mail_str_starts_ci(mech, "mx:") != 0 {
                mut mb = mail_str_to_buf(mech)
                spec = str_from_u8(mb.data, 3, mb.len - 3)
            } else if mail_str_starts_ci(mech, "mx/") != 0 {
                mut mb = mail_str_to_buf(mech)
                spec = str_from_u8(mb.data, 2, mb.len - 2)
            }
            mut c2 = i64_buf(2)
            let target = spf_parse_target_cidr(spec, domain, ip, mail_from, helo, c2)
            let mxs = mail_dns_query(dns, 4, target)
            mut mi = 0
            while mi < mxs.count {
                if spf_match_host_cidr(dns, mail_str_list_get(mxs, mi), ip, c2[0], c2[1]) != 0 { return qual_res }
                mi += 1
            }
        } else if mail_str_eq_ci(mech, "ptr") != 0 || mail_str_starts_ci(mech, "ptr:") != 0 {
            lookups[0] += 1
            if lookups[0] > 10 { return spf_permerror() }
            mut target = domain
            if len(mech) > 4 {
                mut mb = mail_str_to_buf(mech)
                target = spf_expand_macro(str_from_u8(mb.data, 4, mb.len - 4), ip, mail_from, helo, domain)
            }
            let target_l = mail_str_lower(target)
            let ptrs = mail_dns_query(dns, 5, ip)
            mut pi = 0
            while pi < ptrs.count && pi < 10 {
                let p_host = mail_str_lower(mail_str_list_get(ptrs, pi))
                // RFC 7208 §5.5 forward-confirmed PTR check
                if spf_match_host_cidr(dns, p_host, ip, 32, 128) != 0 && spf_ptr_host_matches(p_host, target_l) != 0 {
                    return qual_res
                }
                pi += 1
            }
        } else if mail_str_starts_ci(mech, "exists:") != 0 {
            lookups[0] += 1
            if lookups[0] > 10 { return spf_permerror() }
            mut mb = mail_str_to_buf(mech)
            let target = spf_expand_macro(str_from_u8(mb.data, 7, mb.len - 7), ip, mail_from, helo, domain)
            let a_recs = mail_dns_query(dns, 2, target)
            if a_recs.count > 0 { return qual_res }
        }
    }
    if len(redirect_dom) > 0 {
        lookups[0] += 1
        if lookups[0] > 10 { return spf_permerror() }
        return spf_check_rec(dns, ip, mail_from, helo, redirect_dom, lookups, depth + 1)
    }
    return spf_neutral()
}

pub fn spf_check(dns: MailDnsTable, ip: str, mail_from: str, helo: str) -> int {
    let parsed = mail_parse_addr(mail_from)
    mut domain = parsed.domain
    if len(domain) == 0 { domain = helo }
    if len(domain) == 0 { return spf_none() }
    mut lookups = i64_buf(2)
    return spf_check_rec(dns, ip, mail_from, helo, mail_str_lower(domain), lookups, 0)
}

// ---------------------------------------------------------------------------
// 5. DMARC (RFC 7489)
// ---------------------------------------------------------------------------
struct DmarcRecord {
    policy: str,       // none | quarantine | reject
    sub_policy: str,
    adkim_strict: int, // 1=s, 0=r
    aspf_strict: int,  // 1=s, 0=r
    pct: int,
    fo: str,           // "0" | "1" | "d" | "s"
    rua: str,
    ruf: str,
    valid: int,
}

pub fn dmarc_parse_record(txt: str) -> DmarcRecord {
    let v = dkim_tag_get(txt, "v")
    if mail_str_eq(v, "DMARC1") == 0 {
        return DmarcRecord { policy: "none", sub_policy: "", adkim_strict: 0, aspf_strict: 0, pct: 100, fo: "0", rua: "", ruf: "", valid: 0 }
    }
    let p = mail_str_lower(dkim_tag_get(txt, "p"))
    mut sp = mail_str_lower(dkim_tag_get(txt, "sp"))
    if len(sp) == 0 { sp = p }
    let adkim = mail_str_lower(dkim_tag_get(txt, "adkim"))
    let aspf = mail_str_lower(dkim_tag_get(txt, "aspf"))
    let pct_s = dkim_tag_get(txt, "pct")
    mut pct = 100
    if len(pct_s) > 0 { pct = mail_str_parse_uint(pct_s) }
    mut fo = mail_str_lower(dkim_tag_get(txt, "fo"))
    if len(fo) == 0 { fo = "0" }
    mut ad_s = 0
    if mail_str_eq(adkim, "s") != 0 { ad_s = 1 }
    mut as_s = 0
    if mail_str_eq(aspf, "s") != 0 { as_s = 1 }
    return DmarcRecord {
        policy: p, sub_policy: sp, adkim_strict: ad_s, aspf_strict: as_s,
        pct: pct, fo: fo, rua: dkim_tag_get(txt, "rua"), ruf: dkim_tag_get(txt, "ruf"), valid: 1,
    }
}

pub fn dmarc_org_domain(domain: str) -> str {
    let d = mail_str_lower(mail_str_trim(domain))
    mut b = mail_str_to_buf(d)
    mut last_dot = -1
    mut prev_dot = -1
    mut i = 0
    while i < b.len {
        if (b.data[i] & 255) == 46 {
            prev_dot = last_dot
            last_dot = i
        }
        i += 1
    }
    if prev_dot < 0 { return d }
    return str_from_u8(b.data, prev_dot + 1, b.len - (prev_dot + 1))
}

pub fn dmarc_align(from_domain: str, auth_domain: str, strict: int) -> int {
    let f = mail_str_lower(mail_str_trim(from_domain))
    let a = mail_str_lower(mail_str_trim(auth_domain))
    if len(f) == 0 || len(a) == 0 { return 0 }
    if mail_str_eq(f, a) != 0 { return 1 }
    if strict != 0 { return 0 }
    if mail_str_eq(dmarc_org_domain(f), dmarc_org_domain(a)) != 0 { return 1 }
    return 0
}

struct DmarcResult {
    pass: int,
    spf_aligned: int,
    dkim_aligned: int,
    disposition: str, // "none" | "quarantine" | "reject"
}

pub fn dmarc_evaluate(rec: DmarcRecord, from_domain: str, spf_res: int, spf_domain: str, dkim_pass: int, dkim_domain: str) -> DmarcResult {
    mut sa = 0
    if spf_res == spf_pass() && dmarc_align(from_domain, spf_domain, rec.aspf_strict) != 0 { sa = 1 }
    mut da = 0
    if dkim_pass != 0 && dmarc_align(from_domain, dkim_domain, rec.adkim_strict) != 0 { da = 1 }
    if sa != 0 || da != 0 {
        return DmarcResult { pass: 1, spf_aligned: sa, dkim_aligned: da, disposition: "none" }
    }
    mut disp = rec.policy
    if mail_str_eq(mail_str_lower(from_domain), dmarc_org_domain(from_domain)) == 0 && len(rec.sub_policy) > 0 {
        disp = rec.sub_policy
    }
    if len(disp) == 0 { disp = "none" }
    return DmarcResult { pass: 0, spf_aligned: 0, dkim_aligned: 0, disposition: disp }
}

// RFC 7489 §6.6.4 pct sampling: when sample_0_99 >= rec.pct, downgrade reject->quarantine, quarantine->none.
pub fn dmarc_evaluate_sampled(rec: DmarcRecord, from_domain: str, spf_res: int, spf_domain: str, dkim_pass: int, dkim_domain: str, sample_0_99: int) -> DmarcResult {
    mut base = dmarc_evaluate(rec, from_domain, spf_res, spf_domain, dkim_pass, dkim_domain)
    if base.pass != 0 || sample_0_99 < rec.pct { return base }
    mut disp = base.disposition
    if mail_str_eq(disp, "reject") != 0 { disp = "quarantine" }
    else if mail_str_eq(disp, "quarantine") != 0 { disp = "none" }
    return DmarcResult { pass: 0, spf_aligned: 0, dkim_aligned: 0, disposition: disp }
}

// BIMI (Brand Indicators for Message Identification: `v=BIMI1; l=...; a=...`)
struct BimiRecord {
    version: str,
    logo_url: str,
    authority_url: str,
    valid: int,
}

pub fn bimi_parse_dns(txt: str) -> BimiRecord {
    let v = dkim_tag_get(txt, "v")
    if mail_str_eq(v, "BIMI1") == 0 {
        return BimiRecord { version: "", logo_url: "", authority_url: "", valid: 0 }
    }
    let l = dkim_tag_get(txt, "l")
    let a = dkim_tag_get(txt, "a")
    return BimiRecord { version: v, logo_url: l, authority_url: a, valid: 1 }
}

// ---------------------------------------------------------------------------
// 6. Authentication-Results (RFC 8601)
// ---------------------------------------------------------------------------
pub fn authres_build(authserv_id: str, spf_res: str, spf_mailfrom: str, dkim_res: str, dkim_d: str, dmarc_res: str, dmarc_from: str) -> str {
    mut out = mail_buf_new(256)
    mail_buf_push_str(out, authserv_id)
    if len(spf_res) > 0 {
        mail_buf_push_str(out, "; spf="); mail_buf_push_str(out, spf_res)
        if len(spf_mailfrom) > 0 {
            mail_buf_push_str(out, " smtp.mailfrom="); mail_buf_push_str(out, spf_mailfrom)
        }
    }
    if len(dkim_res) > 0 {
        mail_buf_push_str(out, "; dkim="); mail_buf_push_str(out, dkim_res)
        if len(dkim_d) > 0 {
            mail_buf_push_str(out, " header.d="); mail_buf_push_str(out, dkim_d)
        }
    }
    if len(dmarc_res) > 0 {
        mail_buf_push_str(out, "; dmarc="); mail_buf_push_str(out, dmarc_res)
        if len(dmarc_from) > 0 {
            mail_buf_push_str(out, " header.from="); mail_buf_push_str(out, dmarc_from)
        }
    }
    return mail_buf_to_str(out)
}

struct AuthResults {
    authserv_id: str,
    spf: str,
    dkim: str,
    dmarc: str,
}

fn authres_extract_method(s: str, prefix: str) -> str {
    let n = len(s)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, s) }
    mut p = 0
    while p < n {
        mut semi = u8_find_byte(b, p, n, 59)
        if semi < 0 { semi = n }
        let part = mail_str_trim(str_from_u8(b, p, semi - p))
        if mail_str_starts_ci(part, prefix) != 0 {
            mut pb = mail_str_to_buf(part)
            let pl = len(prefix)
            mut sp = u8_find_byte(pb.data, pl, pb.len, 32)
            if sp < 0 { sp = pb.len }
            return mail_str_lower(str_from_u8(pb.data, pl, sp - pl))
        }
        p = semi + 1
    }
    return ""
}

pub fn authres_parse(hdr_val: str) -> AuthResults {
    let unf = mail_header_unfold(hdr_val)
    mut b = mail_str_to_buf(unf)
    mut semi = u8_find_byte(b.data, 0, b.len, 59)
    if semi < 0 { semi = b.len }
    let asid = mail_str_trim(str_from_u8(b.data, 0, semi))
    return AuthResults {
        authserv_id: asid,
        spf: authres_extract_method(unf, "spf="),
        dkim: authres_extract_method(unf, "dkim="),
        dmarc: authres_extract_method(unf, "dmarc="),
    }
}

// ---------------------------------------------------------------------------
// 7. MTA-STS (RFC 8461) & TLS-RPT (RFC 8460)
// ---------------------------------------------------------------------------
struct MtaStsDns {
    version: str,
    id: str,
    valid: int,
}

pub fn mtasts_parse_dns(txt: str) -> MtaStsDns {
    let v = dkim_tag_get(txt, "v")
    let id = dkim_tag_get(txt, "id")
    mut ok = 0
    if mail_str_eq(v, "STSv1") != 0 && len(id) > 0 { ok = 1 }
    return MtaStsDns { version: v, id: id, valid: ok }
}

struct MtaStsPolicy {
    mode: str,     // enforce | testing | none
    mx_list: MailStrList,
    max_age: int,
    valid: int,
}

pub fn mtasts_parse_policy(body: str) -> MtaStsPolicy {
    mut mode = ""
    mut max_age = 0
    mut has_ver = 0
    mut mxs = mail_str_list_new(4)
    mut b = mail_str_to_buf(body)
    mut p = 0
    while p < b.len {
        mut eol = mail_find_crlf(b.data, p, b.len)
        mut next_p = b.len
        if eol >= 0 { next_p = eol + 2 }
        else {
            let lf = u8_find_byte(b.data, p, b.len, 10)
            if lf >= 0 { eol = lf; next_p = lf + 1 }
            else { eol = b.len }
        }
        let col = u8_find_byte(b.data, p, eol, 58)
        if col > p {
            let k = mail_str_lower(mail_str_trim(str_from_u8(b.data, p, col - p)))
            let v = mail_str_trim(str_from_u8(b.data, col + 1, eol - (col + 1)))
            if mail_str_eq(k, "version") != 0 && mail_str_eq(v, "STSv1") != 0 { has_ver = 1 }
            else if mail_str_eq(k, "mode") != 0 { mode = mail_str_lower(v) }
            else if mail_str_eq(k, "mx") != 0 { mail_str_list_push(mxs, mail_str_lower(v)) }
            else if mail_str_eq(k, "max_age") != 0 { max_age = mail_str_parse_uint(v) }
        }
        p = next_p
    }
    mut ok = 0
    if has_ver != 0 && len(mode) > 0 && max_age > 0 { ok = 1 }
    return MtaStsPolicy { mode: mode, mx_list: mxs, max_age: max_age, valid: ok }
}

pub fn mtasts_match_mx(pol: MtaStsPolicy, mx_host: str) -> int {
    let h = mail_str_lower(mail_str_trim(mx_host))
    mut i = 0
    while i < pol.mx_list.count {
        let pat = mail_str_list_get(pol.mx_list, i)
        if mail_str_eq(h, pat) != 0 { return 1 }
        if mail_str_starts_ci(pat, "*.") != 0 {
            mut pb = mail_str_to_buf(pat)
            let suffix = str_from_u8(pb.data, 1, pb.len - 1) // ".example.com"
            if len(h) > len(suffix) {
                mut hb = mail_str_to_buf(h)
                let start = hb.len - len(suffix)
                if mail_buf_eq_ci_str(hb.data, start, len(suffix), suffix) != 0 {
                    // Wildcard matches a single left-most label only (RFC 8461 §4.1)
                    if u8_find_byte(hb.data, 0, start, 46) < 0 { return 1 }
                }
            }
        }
        i += 1
    }
    return 0
}

struct TlsRptRecord {
    version: str,
    rua: str,
    valid: int,
}

pub fn tlsrpt_parse_dns(txt: str) -> TlsRptRecord {
    let v = dkim_tag_get(txt, "v")
    let rua = dkim_tag_get(txt, "rua")
    mut ok = 0
    if mail_str_eq(v, "TLSRPTv1") != 0 && len(rua) > 0 { ok = 1 }
    return TlsRptRecord { version: v, rua: rua, valid: ok }
}

// ---------------------------------------------------------------------------
// 8. S/MIME multipart/signed Helper (RFC 1847 / RFC 8551)
// ---------------------------------------------------------------------------
pub fn smime_wrap_multipart_signed(entity: u8_buf, e_off: int, e_len: int, sig_b64: str, protocol: str, micalg: str, boundary: str) -> MailBuf {
    mut bnd = boundary
    if len(bnd) == 0 { bnd = mail_make_boundary("smime") }
    mut out = mail_buf_new(e_len + len(sig_b64) + 256)
    mail_buf_push_str(out, "MIME-Version: 1.0"); mail_buf_push_crlf(out)
    mail_buf_push_str(out, mail_cat2("Content-Type: multipart/signed; protocol=", mail_qt()))
    mail_buf_push_str(out, protocol)
    mail_buf_push_str(out, mail_cat2(mail_cat2(mail_qt(), "; micalg="), mail_qt()))
    mail_buf_push_str(out, micalg)
    mail_buf_push_str(out, mail_cat2(mail_cat2(mail_qt(), "; boundary="), mail_qt()))
    mail_buf_push_str(out, bnd)
    mail_buf_push(out, 34); mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, "--"); mail_buf_push_str(out, bnd); mail_buf_push_crlf(out)
    mail_buf_push_slice(out, entity, e_off, e_len)
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, "--"); mail_buf_push_str(out, bnd); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Content-Type: "); mail_buf_push_str(out, protocol); mail_buf_push_str(out, mail_cat2(mail_cat2(mail_cat2("; name=", mail_qt()), "smime.p7s"), mail_qt())); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Content-Transfer-Encoding: base64"); mail_buf_push_crlf(out)
    mail_buf_push_str(out, mail_cat2(mail_cat2(mail_cat2("Content-Disposition: attachment; filename=", mail_qt()), "smime.p7s"), mail_qt())); mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, sig_b64); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "--"); mail_buf_push_str(out, bnd); mail_buf_push_str(out, "--"); mail_buf_push_crlf(out)
    return out
}

pub fn smime_extract_multipart_signed(raw: u8_buf, off: int, n: int, mut entity_out: MailBuf, mut sig_out: MailBuf) -> int {
    let tree = mime_parse_tree(raw, off, n)
    if tree.err != 0 || tree.count < 3 { return 0 }
    if mail_str_eq(mime_tree_content_type(tree, 0), "multipart/signed") == 0 { return 0 }
    let _e = mime_tree_body_bytes(tree, 1, entity_out)
    let _s = mime_tree_body_bytes(tree, 2, sig_out)
    return 1
}
