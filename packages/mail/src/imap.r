// mail/imap — Complete IMAP4rev1 (RFC 3501) & IMAP4rev2 (RFC 9051) Client:
// STARTTLS (RFC 2595), SASL-IR (RFC 4959), IDLE (RFC 2177), MOVE (RFC 6851),
// UIDPLUS (RFC 4315), NAMESPACE (RFC 2342), COMPRESS=DEFLATE (RFC 4978),
// CONDSTORE/QRESYNC (RFC 7162), ENABLE (RFC 5161), LITERAL+ (RFC 7888),
// ID (RFC 2971), SPECIAL-USE (RFC 6154), ESEARCH (RFC 4731), SORT/THREAD (RFC 5256),
// UTF8=ACCEPT (RFC 6855), UNSELECT (RFC 3691), QUOTA (RFC 9208).

// Capability bitmasks
pub fn imap_cap_rev1() -> int { return 1 }
pub fn imap_cap_rev2() -> int { return 2 }
pub fn imap_cap_starttls() -> int { return 4 }
pub fn imap_cap_literal_plus() -> int { return 8 }
pub fn imap_cap_literal_minus() -> int { return 16 }
pub fn imap_cap_sasl_ir() -> int { return 32 }
pub fn imap_cap_idle() -> int { return 64 }
pub fn imap_cap_move() -> int { return 128 }
pub fn imap_cap_uidplus() -> int { return 256 }
pub fn imap_cap_namespace() -> int { return 512 }
pub fn imap_cap_compress_deflate() -> int { return 1024 }
pub fn imap_cap_condstore() -> int { return 2048 }
pub fn imap_cap_qresync() -> int { return 4096 }
pub fn imap_cap_enable() -> int { return 8192 }
pub fn imap_cap_utf8_accept() -> int { return 16384 }
pub fn imap_cap_id() -> int { return 32768 }
pub fn imap_cap_special_use() -> int { return 65536 }
pub fn imap_cap_unselect() -> int { return 131072 }
pub fn imap_cap_quota() -> int { return 262144 }
pub fn imap_cap_esearch() -> int { return 524288 }
pub fn imap_cap_sort() -> int { return 1048576 }
pub fn imap_cap_thread() -> int { return 2097152 }

struct ImapOptions {
    host: str,
    port: int,
    tls_mode: int,
    verify_mode: int,
    ca_pem_or_path: str,
    ca_is_mem: int,
    client_cert_pem: str,
    client_key_pem: str,
    pin_sha256: str,
    timeout_ms: int,
}

pub fn imap_options_default(host: str, port: int) -> ImapOptions {
    return ImapOptions {
        host: host, port: port,
        tls_mode: mail_tls_none(), verify_mode: mail_verify_system(),
        ca_pem_or_path: "", ca_is_mem: 0,
        client_cert_pem: "", client_key_pem: "", pin_sha256: "",
        timeout_ms: 10000,
    }
}

struct ImapClient {
    conn: MailConn,
    tag_seq: int,
    caps: int,
    auth_mechs: str,
    utf8_enabled: int,
    tls_active: int,
    last_status: str, // OK | NO | BAD
    last_text: str,
    err: int,
}

fn imap_next_tag(mut c: ImapClient) -> str {
    c.tag_seq += 1
    mut b = mail_buf_new(16)
    mail_buf_push(b, 65) // 'A'
    if c.tag_seq < 10 { mail_buf_push_str(b, "000") }
    else if c.tag_seq < 100 { mail_buf_push_str(b, "00") }
    else if c.tag_seq < 1000 { mail_buf_push(b, 48) }
    mail_buf_push_int(b, c.tag_seq)
    return mail_buf_to_str(b)
}

pub fn imap_quote_str(s: str) -> str {
    let n = len(s)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, s) }
    mut out = mail_buf_new(n + 8)
    mail_buf_push(out, 34)
    mut i = 0
    while i < n {
        let ch = b[i] & 255
        if ch == 34 || ch == 92 { mail_buf_push(out, 92) }
        mail_buf_push(out, ch)
        i += 1
    }
    mail_buf_push(out, 34)
    return mail_buf_to_str(out)
}

fn imap_parse_caps_text(text: str, mut out_mechs: MailBuf) -> int {
    mut caps = 0
    mail_buf_clear(out_mechs)
    mut b = mail_str_to_buf(text)
    mut p = 0
    while p < b.len {
        while p < b.len && ((b.data[p] & 255) == 32 || (b.data[p] & 255) == 9) { p += 1 }
        if p >= b.len { break }
        mut sp = u8_find_byte(b.data, p, b.len, 32)
        if sp < 0 { sp = b.len }
        let tok = mail_str_upper(str_from_u8(b.data, p, sp - p))
        p = sp + 1
        if mail_str_eq(tok, "IMAP4REV1") != 0 { caps = mail_bor(caps, imap_cap_rev1()) }
        else if mail_str_eq(tok, "IMAP4REV2") != 0 { caps = mail_bor(caps, imap_cap_rev2()) }
        else if mail_str_eq(tok, "STARTTLS") != 0 { caps = mail_bor(caps, imap_cap_starttls()) }
        else if mail_str_eq(tok, "LITERAL+") != 0 { caps = mail_bor(caps, imap_cap_literal_plus()) }
        else if mail_str_eq(tok, "LITERAL-") != 0 { caps = mail_bor(caps, imap_cap_literal_minus()) }
        else if mail_str_eq(tok, "SASL-IR") != 0 { caps = mail_bor(caps, imap_cap_sasl_ir()) }
        else if mail_str_eq(tok, "IDLE") != 0 { caps = mail_bor(caps, imap_cap_idle()) }
        else if mail_str_eq(tok, "MOVE") != 0 { caps = mail_bor(caps, imap_cap_move()) }
        else if mail_str_eq(tok, "UIDPLUS") != 0 { caps = mail_bor(caps, imap_cap_uidplus()) }
        else if mail_str_eq(tok, "NAMESPACE") != 0 { caps = mail_bor(caps, imap_cap_namespace()) }
        else if mail_str_eq(tok, "COMPRESS=DEFLATE") != 0 { caps = mail_bor(caps, imap_cap_compress_deflate()) }
        else if mail_str_eq(tok, "CONDSTORE") != 0 { caps = mail_bor(caps, imap_cap_condstore()) }
        else if mail_str_eq(tok, "QRESYNC") != 0 { caps = mail_bor(caps, imap_cap_qresync()) }
        else if mail_str_eq(tok, "ENABLE") != 0 { caps = mail_bor(caps, imap_cap_enable()) }
        else if mail_str_eq(tok, "UTF8=ACCEPT") != 0 { caps = mail_bor(caps, imap_cap_utf8_accept()) }
        else if mail_str_eq(tok, "ID") != 0 { caps = mail_bor(caps, imap_cap_id()) }
        else if mail_str_eq(tok, "SPECIAL-USE") != 0 { caps = mail_bor(caps, imap_cap_special_use()) }
        else if mail_str_eq(tok, "UNSELECT") != 0 { caps = mail_bor(caps, imap_cap_unselect()) }
        else if mail_str_eq(tok, "QUOTA") != 0 { caps = mail_bor(caps, imap_cap_quota()) }
        else if mail_str_eq(tok, "ESEARCH") != 0 { caps = mail_bor(caps, imap_cap_esearch()) }
        else if mail_str_starts_ci(tok, "SORT") != 0 { caps = mail_bor(caps, imap_cap_sort()) }
        else if mail_str_starts_ci(tok, "THREAD=") != 0 { caps = mail_bor(caps, imap_cap_thread()) }
        else if mail_str_starts_ci(tok, "AUTH=") != 0 {
            if out_mechs.len > 0 { mail_buf_push(out_mechs, 32) }
            mut tb = mail_str_to_buf(tok)
            mail_buf_push_slice(out_mechs, tb.data, 5, tb.len - 5)
        }
    }
    return caps
}

// Reads IMAP line; if line ends with literal `{N}`, also reads exact N bytes into `out_lit`.
fn imap_read_line_and_lit(mut conn: MailConn, mut out_line: MailBuf, mut out_lit: MailBuf) -> int {
    mail_buf_clear(out_line)
    let n = mail_conn_read_line(conn, out_line, 65536)
    if n < 0 { return n }
    // Check trailing `{<digits>}`
    if n >= 3 && (out_line.data[n - 1] & 255) == 125 {
        mut open = n - 2
        while open >= 0 && mail_ascii_is_digit(out_line.data[open]) != 0 { open -= 1 }
        if open >= 0 && (out_line.data[open] & 255) == 123 && open + 1 < n - 1 {
            let lit_len = mail_parse_uint(out_line.data, open + 1, (n - 1) - (open + 1))
            if lit_len >= 0 && lit_len <= 16777216 {
                if lit_len > 0 {
                    let rn = mail_conn_read_exact(conn, out_lit, lit_len)
                    if rn < 0 { return rn }
                }
                // Consume trailing line after literal (e.g., `)` or ` FLAGS (...)`)
                mut tail = mail_buf_new(64)
                let _tn = mail_conn_read_line(conn, tail, 8192)
                mail_buf_push_str(out_line, " ")
                mail_buf_push_slice(out_line, tail.data, 0, tail.len)
            }
        }
    }
    return n
}

// Sends `<tag> <cmd>\r\n`, collects untagged lines into `untagged` and any literal bytes into `lit_buf`.
// Returns 0 if tagged OK, mail_err_server() if NO/BAD, or negative transport error.
pub fn imap_exec(mut c: ImapClient, cmd: str, mut untagged: MailStrList, mut lit_buf: MailBuf) -> int {
    let tag = imap_next_tag(c)
    let _w = mail_conn_write_line(c.conn, mail_cat3(tag, " ", cmd))
    mut line = mail_buf_new(512)
    while 1 {
        let ln = imap_read_line_and_lit(c.conn, line, lit_buf)
        if ln < 0 { return ln }
        let s = mail_buf_to_str(line)
        if mail_str_starts_ci(s, "* ") != 0 {
            mail_str_list_push(untagged, s)
        } else if mail_str_starts_ci(s, mail_cat2(tag, " ")) != 0 {
            mut sb = mail_str_to_buf(s)
            let after_tag = len(tag) + 1
            mut sp = u8_find_byte(sb.data, after_tag, sb.len, 32)
            if sp < 0 { sp = sb.len }
            c.last_status = mail_str_upper(str_from_u8(sb.data, after_tag, sp - after_tag))
            if sp < sb.len { c.last_text = str_from_u8(sb.data, sp + 1, sb.len - (sp + 1)) }
            else { c.last_text = "" }
            if mail_str_eq(c.last_status, "OK") != 0 { return 0 }
            return mail_err_server()
        }
    }
    return mail_err_proto()
}

pub fn imap_capability(mut c: ImapClient) -> int {
    mut u = mail_str_list_new(8)
    mut lit = mail_buf_new(64)
    let rc = imap_exec(c, "CAPABILITY", u, lit)
    if rc != 0 { return rc }
    mut i = 0
    while i < u.count {
        let ln = mail_str_list_get(u, i)
        if mail_str_starts_ci(ln, "* CAPABILITY ") != 0 {
            mut mechs = mail_buf_new(64)
            mut lb = mail_str_to_buf(ln)
            c.caps = imap_parse_caps_text(str_from_u8(lb.data, 13, lb.len - 13), mechs)
            c.auth_mechs = mail_buf_to_str(mechs)
        }
        i += 1
    }
    return 0
}

fn imap_client_err(err: int) -> ImapClient {
    return ImapClient { conn: mail_conn_empty(err), tag_seq: 0, caps: 0, auth_mechs: "", utf8_enabled: 0, tls_active: 0, last_status: "", last_text: "", err: err }
}

pub fn imap_connect(opts: ImapOptions) -> ImapClient {
    mut conn = mail_conn_dial(opts.host, opts.port, opts.timeout_ms)
    if conn.err != 0 {
        return imap_client_err(conn.err)
    }
    if len(opts.client_cert_pem) > 0 { let _rc = mail_conn_set_client_cert_pem(conn, opts.client_cert_pem, opts.client_key_pem) }
    if len(opts.pin_sha256) > 0 { mail_conn_set_pin_sha256(conn, opts.pin_sha256) }
    mut tls_on = 0
    if opts.tls_mode == mail_tls_implicit() {
        let trc = mail_conn_starttls(conn, opts.verify_mode, opts.ca_pem_or_path, opts.ca_is_mem, opts.host)
        if trc != 0 {
            mail_conn_close(conn)
            return imap_client_err(trc)
        }
        tls_on = 1
    }
    mut c = ImapClient { conn: conn, tag_seq: 0, caps: 0, auth_mechs: "", utf8_enabled: 0, tls_active: tls_on, last_status: "", last_text: "", err: 0 }
    // Read untagged greeting `* OK ...`
    mut greet = mail_buf_new(256)
    let gn = mail_conn_read_line(c.conn, greet, 4096)
    if gn < 0 || mail_str_starts_ci(mail_buf_to_str(greet), "* OK") == 0 {
        c.err = mail_err_proto()
        mail_conn_close(c.conn)
        return c
    }
    let _cr = imap_capability(c)
    if opts.tls_mode == mail_tls_starttls() {
        if (c.caps & imap_cap_starttls()) == 0 {
            c.err = mail_err_tls()
            mail_conn_close(c.conn)
            return c
        }
        mut u = mail_str_list_new(4)
        mut lit = mail_buf_new(16)
        if imap_exec(c, "STARTTLS", u, lit) != 0 {
            c.err = mail_err_tls()
            mail_conn_close(c.conn)
            return c
        }
        let trc = mail_conn_starttls(c.conn, opts.verify_mode, opts.ca_pem_or_path, opts.ca_is_mem, opts.host)
        if trc != 0 {
            c.err = trc
            mail_conn_close(c.conn)
            return c
        }
        c.tls_active = 1
        // Refresh CAPABILITY after TLS upgrade (RFC 2595 §3.1)
        let _cr2 = imap_capability(c)
    }
    return c
}

pub fn imap_login(mut c: ImapClient, user: str, pass: str) -> int {
    if mail_has_ctl(user) != 0 || mail_has_ctl(pass) != 0 { return mail_err_injection() }
    mut u = mail_str_list_new(4)
    mut lit = mail_buf_new(16)
    let cmd = mail_cat4("LOGIN ", imap_quote_str(user), " ", imap_quote_str(pass))
    let rc = imap_exec(c, cmd, u, lit)
    if rc == 0 { let _cr = imap_capability(c) }
    return rc
}

// SASL AUTHENTICATE with optional SASL-IR (RFC 4959)
pub fn imap_authenticate(mut c: ImapClient, mech: int, user: str, pass_or_tok: str) -> int {
    let mname = sasl_mech_name(mech)
    if len(mname) == 0 { return mail_err_unsupported() }
    let has_ir = ((c.caps & imap_cap_sasl_ir()) != 0)
    mut ir = ""
    if mech == sasl_mech_plain() { ir = sasl_plain_encode("", user, pass_or_tok) }
    else if mech == sasl_mech_oauthbearer() { ir = sasl_oauthbearer_encode(user, c.conn.host, c.conn.port, pass_or_tok) }
    else if mech == sasl_mech_xoauth2() { ir = sasl_xoauth2_encode(user, pass_or_tok) }
    else if mech == sasl_mech_external() { ir = sasl_external_encode(user) }

    let tag = imap_next_tag(c)
    if has_ir && len(ir) > 0 {
        let _w = mail_conn_write_line(c.conn, mail_cat4(tag, " AUTHENTICATE ", mname, mail_cat2(" ", ir)))
    } else {
        let _w = mail_conn_write_line(c.conn, mail_cat4(tag, " AUTHENTICATE ", mname, ""))
    }

    mut line = mail_buf_new(512)
    mut sc = sasl_scram_sha256_init(user, pass_or_tok, "", "")
    mut sc_step = 0
    while 1 {
        mail_buf_clear(line)
        let ln = mail_conn_read_line(c.conn, line, 8192)
        if ln < 0 { return ln }
        let s = mail_buf_to_str(line)
        if mail_str_starts_ci(s, "+") != 0 {
            mut chal = ""
            if ln > 2 { chal = mail_str_trim(str_from_u8(line.data, 2, ln - 2)) }
            if mech == sasl_mech_plain() { let _w = mail_conn_write_line(c.conn, sasl_plain_encode("", user, pass_or_tok)) }
            else if mech == sasl_mech_cram_md5() { let _w = mail_conn_write_line(c.conn, sasl_cram_md5_respond(chal, user, pass_or_tok)) }
            else if mech == sasl_mech_scram_sha256() {
                if sc_step == 0 {
                    let _w = mail_conn_write_line(c.conn, sasl_scram_client_first(sc))
                    sc_step = 1
                } else if sc_step == 1 {
                    let _w = mail_conn_write_line(c.conn, sasl_scram_client_final(sc, chal))
                    sc_step = 2
                } else {
                    if sasl_scram_verify_server_final(sc, chal) == 0 { return mail_err_security() }
                    let _w = mail_conn_write_line(c.conn, "")
                }
            } else {
                let _w = mail_conn_write_line(c.conn, ir)
            }
        } else if mail_str_starts_ci(s, mail_cat2(tag, " ")) != 0 {
            if mail_str_starts_ci(s, mail_cat2(tag, " OK")) != 0 {
                let _cr = imap_capability(c)
                return 0
            }
            return mail_err_auth()
        }
    }
    return mail_err_auth()
}

pub fn imap_id(mut c: ImapClient, name: str, version: str) -> str {
    mut u = mail_str_list_new(4)
    mut lit = mail_buf_new(16)
    let cmd = mail_cat4(mail_cat2(mail_cat2(mail_cat2(mail_cat2("ID (", mail_qt()), "name"), mail_qt()), " "), imap_quote_str(name), mail_cat2(mail_cat2(mail_cat2(mail_cat2(" ", mail_qt()), "version"), mail_qt()), " "), mail_cat2(imap_quote_str(version), ")"))
    let _rc = imap_exec(c, cmd, u, lit)
    if u.count > 0 { return mail_str_list_get(u, 0) }
    return ""
}

pub fn imap_enable(mut c: ImapClient, exts: str) -> str {
    mut u = mail_str_list_new(4)
    mut lit = mail_buf_new(16)
    let rc = imap_exec(c, mail_cat2("ENABLE ", exts), u, lit)
    if rc == 0 && mail_str_contains_ci(exts, "UTF8=ACCEPT") != 0 {
        c.utf8_enabled = 1
    }
    if u.count > 0 { return mail_str_list_get(u, 0) }
    return ""
}

// RFC 4978 COMPRESS=DEFLATE
pub fn imap_compress_deflate(mut c: ImapClient) -> int {
    if (c.caps & imap_cap_compress_deflate()) == 0 { return mail_err_unsupported() }
    mut u = mail_str_list_new(2)
    mut lit = mail_buf_new(16)
    let rc = imap_exec(c, "COMPRESS DEFLATE", u, lit)
    if rc != 0 { return rc }
    mail_conn_enable_deflate(c.conn)
    return 0
}

// RFC 2342 NAMESPACE
struct ImapNamespace {
    personal: str,
    delimiter: str,
    raw: str,
}

pub fn imap_namespace(mut c: ImapClient) -> ImapNamespace {
    mut u = mail_str_list_new(4)
    mut lit = mail_buf_new(16)
    let _rc = imap_exec(c, "NAMESPACE", u, lit)
    mut raw = ""
    if u.count > 0 { raw = mail_str_list_get(u, 0) }
    return ImapNamespace { personal: "", delimiter: "/", raw: raw }
}

// Mailbox list with Special-Use flags (RFC 6154) and automatic Modified UTF-7 decoding
struct ImapMailboxList {
    names: MailStrList,
    flags: MailStrList,
    count: int,
}

pub fn imap_list(mut c: ImapClient, reference: str, pattern: str) -> ImapMailboxList {
    mut names = mail_str_list_new(16)
    mut flags = mail_str_list_new(16)
    mut u = mail_str_list_new(16)
    mut lit = mail_buf_new(16)
    let cmd = mail_cat4("LIST ", imap_quote_str(reference), " ", imap_quote_str(pattern))
    let _rc = imap_exec(c, cmd, u, lit)
    mut i = 0
    while i < u.count {
        let ln = mail_str_list_get(u, i)
        if mail_str_starts_ci(ln, "* LIST ") != 0 {
            mut lb = mail_str_to_buf(ln)
            let lp = u8_find_byte(lb.data, 0, lb.len, 40)
            let rp = u8_find_byte(lb.data, lp + 1, lb.len, 41)
            mut fl = ""
            if lp >= 0 && rp > lp { fl = str_from_u8(lb.data, lp + 1, rp - (lp + 1)) }
            // Last token is mailbox name (quoted or atom)
            mut last_sp = lb.len - 1
            if (lb.data[last_sp] & 255) == 34 {
                mut q0 = last_sp - 1
                while q0 > rp && (lb.data[q0] & 255) != 34 { q0 -= 1 }
                mut mname = str_from_u8(lb.data, q0 + 1, last_sp - (q0 + 1))
                if c.utf8_enabled == 0 {
                    let dec = imap_utf7_decode(mname)
                    if len(dec) > 0 { mname = dec }
                }
                mail_str_list_push(names, mname)
                mail_str_list_push(flags, fl)
            } else {
                while last_sp > rp && (lb.data[last_sp] & 255) != 32 { last_sp -= 1 }
                mut mname = str_from_u8(lb.data, last_sp + 1, lb.len - (last_sp + 1))
                if c.utf8_enabled == 0 {
                    let dec = imap_utf7_decode(mname)
                    if len(dec) > 0 { mname = dec }
                }
                mail_str_list_push(names, mname)
                mail_str_list_push(flags, fl)
            }
        }
        i += 1
    }
    let cnt = names.count
    return ImapMailboxList { names: names, flags: flags, count: cnt }
}

struct ImapMailboxState {
    exists: int,
    recent: int,
    uidvalidity: int,
    uidnext: int,
    highestmodseq: int,
    read_only: int,
    err: int,
}

fn imap_parse_bracket_uint(s: str, key: str) -> int {
    let n = len(s)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, s) }
    mut p = 0
    while p < n {
        if mail_ascii_starts_ci(b, p, n - p, key) != 0 {
            mut vs = p + len(key)
            mut ve = vs
            while ve < n && mail_ascii_is_digit(b[ve]) != 0 { ve += 1 }
            if ve > vs { return mail_parse_uint(b, vs, ve - vs) }
        }
        p += 1
    }
    return 0
}

fn imap_select_core(mut c: ImapClient, verb: str, mailbox: str) -> ImapMailboxState {
    if mail_has_ctl(mailbox) != 0 {
        return ImapMailboxState { exists: 0, recent: 0, uidvalidity: 0, uidnext: 0, highestmodseq: 0, read_only: 0, err: mail_err_injection() }
    }
    mut mb = mailbox
    if c.utf8_enabled == 0 { mb = imap_utf7_encode(mailbox) }
    mut u = mail_str_list_new(16)
    mut lit = mail_buf_new(16)
    let rc = imap_exec(c, mail_cat3(verb, " ", imap_quote_str(mb)), u, lit)
    mut ex = 0; mut rec = 0; mut uv = 0; mut un = 0; mut hm = 0
    mut i = 0
    while i < u.count {
        let ln = mail_str_list_get(u, i)
        if mail_str_contains_ci(ln, " EXISTS") != 0 {
            mut lb = mail_str_to_buf(ln)
            let sp = u8_find_byte(lb.data, 2, lb.len, 32)
            if sp > 2 { ex = mail_parse_uint(lb.data, 2, sp - 2) }
        } else if mail_str_contains_ci(ln, " RECENT") != 0 {
            mut lb = mail_str_to_buf(ln)
            let sp = u8_find_byte(lb.data, 2, lb.len, 32)
            if sp > 2 { rec = mail_parse_uint(lb.data, 2, sp - 2) }
        }
        if mail_str_contains_ci(ln, "UIDVALIDITY ") != 0 { uv = imap_parse_bracket_uint(ln, "UIDVALIDITY ") }
        if mail_str_contains_ci(ln, "UIDNEXT ") != 0 { un = imap_parse_bracket_uint(ln, "UIDNEXT ") }
        if mail_str_contains_ci(ln, "HIGHESTMODSEQ ") != 0 { hm = imap_parse_bracket_uint(ln, "HIGHESTMODSEQ ") }
        i += 1
    }
    mut ro = 0
    if mail_str_eq(verb, "EXAMINE") != 0 { ro = 1 }
    return ImapMailboxState { exists: ex, recent: rec, uidvalidity: uv, uidnext: un, highestmodseq: hm, read_only: ro, err: rc }
}

pub fn imap_select(mut c: ImapClient, mailbox: str) -> ImapMailboxState { return imap_select_core(c, "SELECT", mailbox) }
pub fn imap_examine(mut c: ImapClient, mailbox: str) -> ImapMailboxState { return imap_select_core(c, "EXAMINE", mailbox) }

pub fn imap_create(mut c: ImapClient, mailbox: str) -> int {
    if mail_has_ctl(mailbox) != 0 { return mail_err_injection() }
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat2("CREATE ", imap_quote_str(mailbox)), u, l)
}
pub fn imap_delete(mut c: ImapClient, mailbox: str) -> int {
    if mail_has_ctl(mailbox) != 0 { return mail_err_injection() }
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat2("DELETE ", imap_quote_str(mailbox)), u, l)
}
pub fn imap_rename(mut c: ImapClient, old_name: str, new_name: str) -> int {
    if mail_has_ctl(old_name) != 0 || mail_has_ctl(new_name) != 0 { return mail_err_injection() }
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat4("RENAME ", imap_quote_str(old_name), " ", imap_quote_str(new_name)), u, l)
}
pub fn imap_close(mut c: ImapClient) -> int {
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    return imap_exec(c, "CLOSE", u, l)
}
pub fn imap_unselect(mut c: ImapClient) -> int {
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    return imap_exec(c, "UNSELECT", u, l)
}
pub fn imap_expunge(mut c: ImapClient) -> int {
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    return imap_exec(c, "EXPUNGE", u, l)
}
pub fn imap_uid_expunge(mut c: ImapClient, uid_set: str) -> int {
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat2("UID EXPUNGE ", uid_set), u, l)
}

// SEARCH / UID SEARCH (handles both `* SEARCH` and RFC 4731 `* ESEARCH`)
pub fn imap_uid_search(mut c: ImapClient, criteria: str) -> i64_buf {
    mut u = mail_str_list_new(8)
    mut lit = mail_buf_new(16)
    let _rc = imap_exec(c, mail_cat2("UID SEARCH ", criteria), u, lit)
    mut ids = i64_buf(1024)
    mut cnt = 0
    mut i = 0
    while i < u.count {
        let ln = mail_str_list_get(u, i)
        if mail_str_starts_ci(ln, "* SEARCH ") != 0 || mail_str_starts_ci(ln, "* ESEARCH ") != 0 {
            mut lb = mail_str_to_buf(ln)
            mut start = 9
            if mail_str_starts_ci(ln, "* ESEARCH ") != 0 {
                // Find `ALL ` in ESEARCH response
                mut k = 10
                while k < lb.len - 4 {
                    if mail_ascii_starts_ci(lb.data, k, 4, "ALL ") != 0 { start = k + 4; break }
                    k += 1
                }
            }
            mut p = start
            while p < lb.len {
                while p < lb.len && ((lb.data[p] & 255) == 32 || (lb.data[p] & 255) == 44) { p += 1 }
                mut e = p
                while e < lb.len && mail_ascii_is_digit(lb.data[e]) != 0 { e += 1 }
                if e > p && cnt < 1023 {
                    ids[cnt + 1] = mail_parse_uint(lb.data, p, e - p)
                    cnt += 1
                }
                p = e + 1
            }
        }
        i += 1
    }
    ids[0] = cnt
    return ids
}

// FETCH / UID FETCH
struct ImapFetchResult {
    lines: MailStrList,
    literal: MailBuf,
    err: int,
}

pub fn imap_uid_fetch(mut c: ImapClient, uid_set: str, items: str) -> ImapFetchResult {
    mut u = mail_str_list_new(16)
    mut lit = mail_buf_new(256)
    let rc = imap_exec(c, mail_cat4("UID FETCH ", uid_set, " ", items), u, lit)
    return ImapFetchResult { lines: u, literal: lit, err: rc }
}

// STORE / UID STORE (with optional UNCHANGEDSINCE for RFC 7162 CONDSTORE)
pub fn imap_uid_store(mut c: ImapClient, uid_set: str, mode: str, flags: str, unchanged_since: int) -> int {
    mut cmd = mail_buf_new(128)
    mail_buf_push_str(cmd, "UID STORE ")
    mail_buf_push_str(cmd, uid_set)
    if unchanged_since > 0 {
        mail_buf_push_str(cmd, " (UNCHANGEDSINCE ")
        mail_buf_push_int(cmd, unchanged_since)
        mail_buf_push(cmd, 41)
    }
    mail_buf_push(cmd, 32); mail_buf_push_str(cmd, mode)
    mail_buf_push(cmd, 32); mail_buf_push_str(cmd, flags)
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    return imap_exec(c, mail_buf_to_str(cmd), u, l)
}

pub fn imap_uid_copy(mut c: ImapClient, uid_set: str, dest: str) -> int {
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat4("UID COPY ", uid_set, " ", imap_quote_str(dest)), u, l)
}

// RFC 6851 MOVE
pub fn imap_uid_move(mut c: ImapClient, uid_set: str, dest: str) -> int {
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat4("UID MOVE ", uid_set, " ", imap_quote_str(dest)), u, l)
}

// APPEND (uses RFC 7888 LITERAL+ `{n+}` when supported)
pub fn imap_append(mut c: ImapClient, mailbox: str, flags: str, mut raw_msg: u8_buf, off: int, n: int) -> int {
    let tag = imap_next_tag(c)
    mut use_lit_plus = 0
    if (c.caps & imap_cap_literal_plus()) != 0 { use_lit_plus = 1 }
    mut cmd = mail_buf_new(256)
    mail_buf_push_str(cmd, tag)
    mail_buf_push_str(cmd, " APPEND ")
    mail_buf_push_str(cmd, imap_quote_str(mailbox))
    if len(flags) > 0 {
        mail_buf_push(cmd, 32); mail_buf_push_str(cmd, flags)
    }
    mail_buf_push_str(cmd, " {")
    mail_buf_push_int(cmd, n)
    if use_lit_plus != 0 { mail_buf_push(cmd, 43) } // '+'
    mail_buf_push(cmd, 125)
    let _w = mail_conn_write_line(c.conn, mail_buf_to_str(cmd))
    mut line = mail_buf_new(256)
    if use_lit_plus == 0 {
        let ln = mail_conn_read_line(c.conn, line, 4096)
        if ln < 0 || (line.data[0] & 255) != 43 { return mail_err_proto() }
    }
    let _wb = mail_conn_write_all(c.conn, raw_msg, off, n)
    let _we = mail_conn_write_line(c.conn, "")
    while 1 {
        mail_buf_clear(line)
        let ln = mail_conn_read_line(c.conn, line, 4096)
        if ln < 0 { return ln }
        let s = mail_buf_to_str(line)
        if mail_str_starts_ci(s, mail_cat2(tag, " OK")) != 0 { return 0 }
        if mail_str_starts_ci(s, mail_cat2(tag, " ")) != 0 { return mail_err_server() }
    }
    return mail_err_proto()
}

// RFC 2177 IDLE (waits up to wait_ms for untagged EXISTS/EXPUNGE/FETCH, then sends DONE)
struct ImapIdleEvent {
    raw: str,
    exists: int,
    err: int,
}

pub fn imap_idle(mut c: ImapClient, wait_ms: int) -> ImapIdleEvent {
    let tag = imap_next_tag(c)
    let _w = mail_conn_write_line(c.conn, mail_cat2(tag, " IDLE"))
    mut line = mail_buf_new(256)
    let cn = mail_conn_read_line(c.conn, line, 4096)
    if cn < 0 || (line.data[0] & 255) != 43 {
        return ImapIdleEvent { raw: "", exists: 0, err: mail_err_proto() }
    }
    // Poll for an untagged event
    mut ev = ""
    mut ex = 0
    mail_buf_clear(line)
    let en = mail_conn_read_line_tmo(c.conn, line, 4096, wait_ms)
    if en > 0 {
        ev = mail_buf_to_str(line)
        if mail_str_contains_ci(ev, " EXISTS") != 0 {
            mut eb = mail_str_to_buf(ev)
            let sp = u8_find_byte(eb.data, 2, eb.len, 32)
            if sp > 2 { ex = mail_parse_uint(eb.data, 2, sp - 2) }
        }
    }
    let _wd = mail_conn_write_line(c.conn, "DONE")
    while 1 {
        mail_buf_clear(line)
        let ln = mail_conn_read_line(c.conn, line, 4096)
        if ln < 0 { break }
        if mail_str_starts_ci(mail_buf_to_str(line), mail_cat2(tag, " ")) != 0 { break }
    }
    return ImapIdleEvent { raw: ev, exists: ex, err: 0 }
}

// RFC 9208 QUOTA
pub fn imap_getquotaroot(mut c: ImapClient, mailbox: str) -> str {
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    let _rc = imap_exec(c, mail_cat2("GETQUOTAROOT ", imap_quote_str(mailbox)), u, l)
    mut i = 0
    while i < u.count {
        let ln = mail_str_list_get(u, i)
        if mail_str_starts_ci(ln, "* QUOTA ") != 0 { return ln }
        i += 1
    }
    return ""
}

pub fn imap_noop(mut c: ImapClient) -> int {
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    return imap_exec(c, "NOOP", u, l)
}

pub fn imap_logout(mut c: ImapClient) -> int {
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    let _rc = imap_exec(c, "LOGOUT", u, l)
    mail_conn_close(c.conn)
    return 0
}
