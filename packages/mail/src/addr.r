// mail/addr — RFC 5322 §3.4 & RFC 6530/6532 Address Parser/Formatter & RFC 6068 mailto: URI.

struct MailAddress {
    name: str,
    local: str,
    domain: str,
    addr: str,
    group: str,
    valid: int,
}

pub fn mail_addr_empty() -> MailAddress {
    return MailAddress { name: "", local: "", domain: "", addr: "", group: "", valid: 0 }
}

// Arena-backed list of MailAddress
struct MailAddrList {
    pool: MailBuf,
    // stride 10: name_off, name_len, local_off, local_len, dom_off, dom_len, addr_off, addr_len, grp_off, grp_len
    spans: i64_buf,
    count: int,
    cap: int,
}

pub fn mail_addr_list_new(cap0: int) -> MailAddrList {
    mut cap = cap0
    if cap < 8 { cap = 8 }
    return MailAddrList {
        pool: mail_buf_new(cap * 48),
        spans: i64_buf(cap * 10),
        count: 0,
        cap: cap,
    }
}

fn mail_addr_list_put_s(mut l: MailAddrList, s: str, base: int, slot: int) {
    l.spans[base + slot * 2] = l.pool.len
    l.spans[base + slot * 2 + 1] = len(s)
    mail_buf_push_str(l.pool, s)
    return 0
}

pub fn mail_addr_list_push(mut l: MailAddrList, a: MailAddress) {
    if l.count >= l.cap {
        let nc = l.cap * 2
        mut ns = i64_buf(nc * 10)
        mut i = 0
        while i < l.count * 10 { ns[i] = l.spans[i]; i += 1 }
        l.spans = ns
        l.cap = nc
    }
    let base = l.count * 10
    mail_addr_list_put_s(l, a.name, base, 0)
    mail_addr_list_put_s(l, a.local, base, 1)
    mail_addr_list_put_s(l, a.domain, base, 2)
    mail_addr_list_put_s(l, a.addr, base, 3)
    mail_addr_list_put_s(l, a.group, base, 4)
    l.count += 1
    return 0
}

fn mail_addr_list_get_s(l: MailAddrList, base: int, slot: int) -> str {
    let n = l.spans[base + slot * 2 + 1]
    if n <= 0 { return "" }
    return str_from_u8(l.pool.data, l.spans[base + slot * 2], n)
}

pub fn mail_addr_list_get(l: MailAddrList, idx: int) -> MailAddress {
    if idx < 0 || idx >= l.count { return mail_addr_empty() }
    let base = idx * 10
    return MailAddress {
        name: mail_addr_list_get_s(l, base, 0),
        local: mail_addr_list_get_s(l, base, 1),
        domain: mail_addr_list_get_s(l, base, 2),
        addr: mail_addr_list_get_s(l, base, 3),
        group: mail_addr_list_get_s(l, base, 4),
        valid: 1,
    }
}

// Strips RFC 5322 comments (including nested `(outer (inner))` and escaped `\)`) outside quoted strings.
fn mail_addr_strip_comments(buf: u8_buf, off: int, n: int, mut out: MailBuf) {
    mut i = off
    let end = off + n
    mut in_quote = 0
    mut cdepth = 0
    while i < end {
        let ch = buf[i] & 255
        if cdepth > 0 {
            if ch == 92 && i + 1 < end {
                i += 2
                continue
            }
            if ch == 40 { cdepth += 1 }
            else if ch == 41 {
                cdepth -= 1
                if cdepth == 0 { mail_buf_push(out, 32) }
            }
            i += 1
            continue
        }
        if in_quote != 0 {
            mail_buf_push(out, ch)
            if ch == 92 && i + 1 < end {
                mail_buf_push(out, buf[i + 1] & 255)
                i += 2
                continue
            }
            if ch == 34 { in_quote = 0 }
            i += 1
            continue
        }
        if ch == 34 {
            in_quote = 1
            mail_buf_push(out, ch)
            i += 1
        } else if ch == 40 {
            cdepth = 1
            i += 1
        } else if ch == 13 || ch == 10 {
            mail_buf_push(out, 32)
            i += 1
        } else {
            mail_buf_push(out, ch)
            i += 1
        }
    }
    return 0
}

// Unquotes a display name or local-part when wrapped in `"..."`.
fn mail_addr_unquote(s: str) -> str {
    let t = mail_str_trim(s)
    let n = len(t)
    if n < 2 { return t }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, t)
    if (b[0] & 255) != 34 || (b[n - 1] & 255) != 34 { return t }
    mut out = mail_buf_new(n)
    mut i = 1
    while i < n - 1 {
        let ch = b[i] & 255
        if ch == 92 && i + 1 < n - 1 {
            mail_buf_push(out, b[i + 1] & 255)
            i += 2
        } else {
            mail_buf_push(out, ch)
            i += 1
        }
    }
    return mail_buf_to_str(out)
}

// Parses a bare addr-spec (with optional obs-route `@a,@b:` prefix) into local/domain/addr.
fn mail_parse_addr_spec(raw_spec: str, name: str, group: str) -> MailAddress {
    let s0 = mail_str_trim(raw_spec)
    let n0 = len(s0)
    if n0 <= 0 { return mail_addr_empty() }
    mut b = u8_buf(n0 + 4)
    let _w = u8_write_str(b, 0, s0)

    // Strip obsolete source route: @relay1,@relay2:user@domain
    mut start = 0
    if (b[0] & 255) == 64 {
        let col = u8_find_byte(b, 0, n0, 58)
        if col > 0 { start = col + 1 }
    }

    // Find '@' outside quotes
    mut at = -1
    mut in_q = 0
    mut i = start
    while i < n0 {
        let ch = b[i] & 255
        if in_q != 0 {
            if ch == 92 && i + 1 < n0 { i += 2; continue }
            if ch == 34 { in_q = 0 }
        } else {
            if ch == 34 { in_q = 1 }
            else if ch == 64 {
                if at >= 0 { return mail_addr_empty() }
                at = i
            }
        }
        i += 1
    }
    if at <= start || at + 1 >= n0 { return mail_addr_empty() }

    let local_raw = mail_str_trim(str_from_u8(b, start, at - start))
    let domain = mail_str_trim(str_from_u8(b, at + 1, n0 - (at + 1)))
    if len(local_raw) == 0 || len(domain) == 0 { return mail_addr_empty() }

    // Reject CR/LF/NUL/CTL anywhere
    if mail_has_ctl(local_raw) != 0 || mail_has_ctl(domain) != 0 { return mail_addr_empty() }

    // Domain literal `[...]` must end with `]`
    mut db = u8_buf(len(domain) + 2)
    let _wd = u8_write_str(db, 0, domain)
    if (db[0] & 255) == 91 {
        if (db[len(domain) - 1] & 255) != 93 || len(domain) < 3 {
            return mail_addr_empty()
        }
    } else {
        // Basic domain validation: no spaces, no leading/trailing dot
        if (db[0] & 255) == 46 || (db[len(domain) - 1] & 255) == 46 {
            return mail_addr_empty()
        }
        mut j = 0
        while j < len(domain) {
            let dc = db[j] & 255
            if dc == 32 || dc == 9 || dc == 64 || dc == 60 || dc == 62 {
                return mail_addr_empty()
            }
            j += 1
        }
    }

    let addr = mail_cat3(local_raw, "@", domain)
    return MailAddress {
        name: name,
        local: mail_addr_unquote(local_raw),
        domain: domain,
        addr: addr,
        group: group,
        valid: 1,
    }
}

fn mail_parse_one_mailbox(s: str, group: str) -> MailAddress {
    let t = mail_str_trim(s)
    let n = len(t)
    if n <= 0 { return mail_addr_empty() }
    mut b = u8_buf(n + 4)
    let _w = u8_write_str(b, 0, t)

    // Find '<' and matching '>' outside quotes
    mut lt = -1
    mut gt = -1
    mut in_q = 0
    mut i = 0
    while i < n {
        let ch = b[i] & 255
        if in_q != 0 {
            if ch == 92 && i + 1 < n { i += 2; continue }
            if ch == 34 { in_q = 0 }
        } else {
            if ch == 34 { in_q = 1 }
            else if ch == 60 { lt = i }
            else if ch == 62 && lt >= 0 { gt = i; break }
        }
        i += 1
    }

    if lt >= 0 && gt > lt {
        let disp_raw = mail_str_trim(str_from_u8(b, 0, lt))
        let disp = mail_addr_unquote(disp_raw)
        let spec = str_from_u8(b, lt + 1, gt - (lt + 1))
        return mail_parse_addr_spec(spec, disp, group)
    }
    return mail_parse_addr_spec(t, "", group)
}

// Parses RFC 5322 / RFC 6532 address-list (supports groups, quoted strings, nested comments, domain literals, UTF-8).
pub fn mail_parse_addr_list(input: str) -> MailAddrList {
    mut list = mail_addr_list_new(8)
    let n = len(input)
    if n <= 0 { return list }
    mut raw = u8_buf(n + 4)
    let _w = u8_write_str(raw, 0, input)
    mut clean = mail_buf_new(n + 4)
    mail_addr_strip_comments(raw, 0, n, clean)

    mut cur_group = ""
    mut tok_start = 0
    mut in_q = 0
    mut in_ang = 0
    mut i = 0
    while i <= clean.len {
        mut ch = 0
        if i < clean.len { ch = clean.data[i] & 255 }
        if i < clean.len {
            if in_q != 0 {
                if ch == 92 && i + 1 < clean.len { i += 2; continue }
                if ch == 34 { in_q = 0 }
                i += 1
                continue
            }
            if ch == 34 { in_q = 1; i += 1; continue }
            if ch == 60 { in_ang = 1; i += 1; continue }
            if ch == 62 { in_ang = 0; i += 1; continue }
            if in_ang == 0 && ch == 58 {
                // Group start: `Group Name: ...`
                cur_group = mail_addr_unquote(str_from_u8(clean.data, tok_start, i - tok_start))
                tok_start = i + 1
                i += 1
                continue
            }
        }
        if i == clean.len || (in_ang == 0 && (ch == 44 || ch == 59)) {
            if i > tok_start {
                let piece = mail_str_trim(str_from_u8(clean.data, tok_start, i - tok_start))
                if len(piece) > 0 {
                    let parsed = mail_parse_one_mailbox(piece, cur_group)
                    if parsed.valid != 0 {
                        mail_addr_list_push(list, parsed)
                    }
                }
            }
            if i < clean.len && ch == 59 { cur_group = "" }
            tok_start = i + 1
        }
        i += 1
    }
    return list
}

pub fn mail_parse_addr(input: str) -> MailAddress {
    let list = mail_parse_addr_list(input)
    if list.count <= 0 { return mail_addr_empty() }
    return mail_addr_list_get(list, 0)
}

pub fn mail_addr_validate(addr: str) -> int {
    if mail_has_crlf(addr) != 0 { return 0 }
    let a = mail_parse_addr(addr)
    return a.valid
}

pub fn mail_addr_needs_smtputf8(addr: str) -> int {
    if mail_is_ascii(addr) == 0 { return 1 }
    return 0
}

// Formats a display name + address. Quotes display name if it contains RFC 5322 specials.
fn mail_needs_quoting(s: str) -> int {
    let n = len(s)
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c == 40 || c == 41 || c == 60 || c == 62 || c == 64 || c == 44 || c == 59 || c == 58 || c == 92 || c == 34 || c == 46 || c == 91 || c == 93 {
            return 1
        }
        i += 1
    }
    return 0
}

pub fn mail_format_addr(name: str, addr: str) -> str {
    let a = mail_str_trim(addr)
    let nm = mail_str_trim(name)
    if len(nm) == 0 { return a }
    mut out = mail_buf_new(len(nm) + len(a) + 16)
    if mail_needs_quoting(nm) != 0 {
        mail_buf_push(out, 34)
        mut nb = u8_buf(len(nm) + 2)
        let _w = u8_write_str(nb, 0, nm)
        mut i = 0
        while i < len(nm) {
            let c = nb[i] & 255
            if c == 34 || c == 92 { mail_buf_push(out, 92) }
            mail_buf_push(out, c)
            i += 1
        }
        mail_buf_push(out, 34)
    } else {
        mail_buf_push_str(out, nm)
    }
    mail_buf_push(out, 32)
    mail_buf_push(out, 60)
    mail_buf_push_str(out, a)
    mail_buf_push(out, 62)
    return mail_buf_to_str(out)
}

pub fn mail_format_addr_ascii(name: str, addr: str) -> str {
    let parsed = mail_parse_addr(addr)
    if parsed.valid == 0 { return addr }
    let dom_ascii = idna_to_ascii(parsed.domain)
    if len(dom_ascii) == 0 { return addr }
    let final_addr = mail_cat3(parsed.local, "@", dom_ascii)
    return mail_format_addr(name, final_addr)
}

// RFC 6068 mailto: URI parser & builder
struct MailtoUri {
    to: str,
    cc: str,
    bcc: str,
    subject: str,
    body: str,
    valid: int,
}

pub fn mail_parse_mailto(uri: str) -> MailtoUri {
    let n = len(uri)
    if n < 7 || mail_str_starts_ci(uri, "mailto:") == 0 {
        return MailtoUri { to: "", cc: "", bcc: "", subject: "", body: "", valid: 0 }
    }
    mut b = u8_buf(n + 4)
    let _w = u8_write_str(b, 0, uri)
    let qpos = u8_find_byte(b, 7, n, 63) // '?'
    mut to_raw = ""
    if qpos < 0 {
        to_raw = str_from_u8(b, 7, n - 7)
        return MailtoUri { to: url_decode(to_raw), cc: "", bcc: "", subject: "", body: "", valid: 1 }
    }
    to_raw = str_from_u8(b, 7, qpos - 7)
    mut to = url_decode(to_raw)
    mut cc = ""
    mut bcc = ""
    mut subject = ""
    mut body = ""
    mut p = qpos + 1
    while p < n {
        mut amp = u8_find_byte(b, p, n, 38) // '&'
        if amp < 0 { amp = n }
        let eq = u8_find_byte(b, p, amp, 61) // '='
        if eq > p {
            let k = mail_str_lower(url_decode(str_from_u8(b, p, eq - p)))
            let v = url_decode(str_from_u8(b, eq + 1, amp - (eq + 1)))
            if mail_str_eq(k, "to") != 0 {
                if len(to) == 0 { to = v } else { to = mail_cat3(to, ",", v) }
            } else if mail_str_eq(k, "cc") != 0 {
                cc = v
            } else if mail_str_eq(k, "bcc") != 0 {
                bcc = v
            } else if mail_str_eq(k, "subject") != 0 {
                subject = v
            } else if mail_str_eq(k, "body") != 0 {
                body = v
            }
        }
        p = amp + 1
    }
    return MailtoUri { to: to, cc: cc, bcc: bcc, subject: subject, body: body, valid: 1 }
}

pub fn mail_build_mailto(to: str, cc: str, bcc: str, subject: str, body: str) -> str {
    mut out = mail_buf_new(len(to) + len(cc) + len(bcc) + len(subject) + len(body) + 32)
    mail_buf_push_str(out, "mailto:")
    if len(to) > 0 { mail_buf_push_str(out, url_encode(to)) }
    mut first_q = 1
    if len(cc) > 0 {
        if first_q != 0 { mail_buf_push(out, 63); first_q = 0 } else { mail_buf_push(out, 38) }
        mail_buf_push_str(out, "cc=")
        mail_buf_push_str(out, url_encode(cc))
    }
    if len(bcc) > 0 {
        if first_q != 0 { mail_buf_push(out, 63); first_q = 0 } else { mail_buf_push(out, 38) }
        mail_buf_push_str(out, "bcc=")
        mail_buf_push_str(out, url_encode(bcc))
    }
    if len(subject) > 0 {
        if first_q != 0 { mail_buf_push(out, 63); first_q = 0 } else { mail_buf_push(out, 38) }
        mail_buf_push_str(out, "subject=")
        mail_buf_push_str(out, url_encode(subject))
    }
    if len(body) > 0 {
        if first_q != 0 { mail_buf_push(out, 63); first_q = 0 } else { mail_buf_push(out, 38) }
        mail_buf_push_str(out, "body=")
        mail_buf_push_str(out, url_encode(body))
    }
    return mail_buf_to_str(out)
}
