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
            let lit_digits = (n - 1) - (open + 1)
            // An announced literal is either consumed in full or fails the response:
            // its bytes must never be left in the stream to be read as protocol lines.
            if lit_digits > 18 { return mail_err_size() }
            let lit_len = mail_parse_uint(out_line.data, open + 1, lit_digits)
            if lit_len < 0 || lit_len > 16777216 { return mail_err_size() }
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
    return n
}

// Sends `<tag> <cmd>\r\n`, collects untagged lines into `untagged` and any literal bytes into `lit_buf`.
// Returns 0 if tagged OK, mail_err_server() if NO/BAD, or negative transport error.
pub fn imap_exec(mut c: ImapClient, cmd: str, mut untagged: MailStrList, mut lit_buf: MailBuf) -> int {
    if mail_has_ctl(cmd) != 0 { return mail_err_injection() }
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
        c.caps = 0
        c.auth_mechs = ""
        if imap_capability(c) != 0 {
            c.err = mail_err_tls()
            mail_conn_close(c.conn)
            return c
        }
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
// Supports PLAIN, LOGIN, CRAM-MD5, DIGEST-MD5, SCRAM-SHA-256, SCRAM-SHA-256-PLUS, OAUTHBEARER, XOAUTH2, EXTERNAL.
pub fn imap_authenticate(mut c: ImapClient, mech: int, user: str, pass_or_tok: str) -> int {
    let mname = sasl_mech_name(mech)
    if len(mname) == 0 { return mail_err_unsupported() }
    mut has_ir = 0
    if (c.caps & imap_cap_sasl_ir()) != 0 { has_ir = 1 }
    mut cb_hex = ""
    if mech == sasl_mech_scram_sha256_plus() { cb_hex = mail_conn_peer_cert_sha256(c.conn) }
    mut sc = sasl_scram_sha256_init(user, pass_or_tok, "", cb_hex)

    mut ir = ""
    if mech == sasl_mech_plain() { ir = sasl_plain_encode("", user, pass_or_tok) }
    else if mech == sasl_mech_oauthbearer() { ir = sasl_oauthbearer_encode(user, c.conn.host, c.conn.port, pass_or_tok) }
    else if mech == sasl_mech_xoauth2() { ir = sasl_xoauth2_encode(user, pass_or_tok) }
    else if mech == sasl_mech_external() { ir = sasl_external_encode(user) }
    else if mech == sasl_mech_scram_sha256() || mech == sasl_mech_scram_sha256_plus() {
        ir = sasl_scram_client_first(sc)
    }

    let tag = imap_next_tag(c)
    mut sc_step = 0
    if has_ir != 0 && len(ir) > 0 {
        let _w = mail_conn_write_line(c.conn, mail_cat4(tag, " AUTHENTICATE ", mname, mail_cat2(" ", ir)))
        if mech == sasl_mech_scram_sha256() || mech == sasl_mech_scram_sha256_plus() { sc_step = 1 }
    } else {
        let _w = mail_conn_write_line(c.conn, mail_cat4(tag, " AUTHENTICATE ", mname, ""))
    }

    mut line = mail_buf_new(512)
    mut login_step = 0
    let is_scram = (mech == sasl_mech_scram_sha256() || mech == sasl_mech_scram_sha256_plus())
    mut sc_verified = 0
    while 1 {
        mail_buf_clear(line)
        let ln = mail_conn_read_line(c.conn, line, 8192)
        if ln < 0 { return ln }
        let s = mail_buf_to_str(line)
        if mail_str_starts_ci(s, "+") != 0 {
            mut chal = ""
            if ln > 2 { chal = mail_str_trim(str_from_u8(line.data, 2, ln - 2)) }
            if mech == sasl_mech_plain() {
                let _w = mail_conn_write_line(c.conn, sasl_plain_encode("", user, pass_or_tok))
            } else if mech == sasl_mech_login() {
                let _w = mail_conn_write_line(c.conn, sasl_login_step(login_step, user, pass_or_tok))
                login_step += 1
            } else if mech == sasl_mech_cram_md5() {
                let _w = mail_conn_write_line(c.conn, sasl_cram_md5_respond(chal, user, pass_or_tok))
            } else if mech == sasl_mech_digest_md5() {
                let _w = mail_conn_write_line(c.conn, sasl_digest_md5_respond(chal, user, pass_or_tok, "imap", c.conn.host, sasl_gen_nonce()))
            } else if is_scram {
                if sc_step == 0 {
                    let _w = mail_conn_write_line(c.conn, sasl_scram_client_first(sc))
                    sc_step = 1
                } else if sc_step == 1 {
                    let cfin = sasl_scram_client_final(sc, chal)
                    if sc.err != 0 { return sc.err }
                    let _w = mail_conn_write_line(c.conn, cfin)
                    sc_step = 2
                } else {
                    if sasl_scram_verify_server_final(sc, chal) == 0 { return mail_err_security() }
                    sc_verified = 1
                    let _w = mail_conn_write_line(c.conn, "")
                }
            } else {
                let _w = mail_conn_write_line(c.conn, ir)
            }
        } else if mail_str_starts_ci(s, mail_cat2(tag, " ")) != 0 {
            if mail_str_starts_ci(s, mail_cat2(tag, " OK")) != 0 {
                if is_scram && sc_verified == 0 { return mail_err_security() }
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

// RFC 3501 S-expression cursor helpers (for NAMESPACE, ENVELOPE, BODYSTRUCTURE)
fn imap_sexp_skip_ws(b: u8_buf, pos0: int, end: int) -> int {
    mut p = pos0
    while p < end && ((b[p] & 255) == 32 || (b[p] & 255) == 9) { p += 1 }
    return p
}

fn imap_sexp_read_nstring(b: u8_buf, end: int, mut cur: i64_buf) -> str {
    mut p = imap_sexp_skip_ws(b, cur[0], end)
    if p >= end { cur[0] = end; return "" }
    if (b[p] & 255) == 34 {
        p += 1
        mut out = mail_buf_new(64)
        while p < end {
            let ch = b[p] & 255
            if ch == 92 && p + 1 < end {
                mail_buf_push(out, b[p + 1] & 255)
                p += 2
            } else if ch == 34 {
                cur[0] = p + 1
                return mail_buf_to_str(out)
            } else {
                mail_buf_push(out, ch)
                p += 1
            }
        }
        cur[0] = end
        return mail_buf_to_str(out)
    }
    if p + 3 <= end && mail_buf_eq_ci_str(b, p, 3, "NIL") != 0 {
        cur[0] = p + 3
        return ""
    }
    mut e = p
    while e < end && (b[e] & 255) != 32 && (b[e] & 255) != 41 && (b[e] & 255) != 40 { e += 1 }
    cur[0] = e
    if e <= p { return "" }
    return str_from_u8(b, p, e - p)
}

fn imap_sexp_skip_elem(b: u8_buf, end: int, mut cur: i64_buf) {
    let p = imap_sexp_skip_ws(b, cur[0], end)
    cur[0] = p
    if p >= end { return 0 }
    if (b[p] & 255) == 40 {
        mut depth = 0
        mut i = p
        mut in_q = 0
        while i < end {
            let ch = b[i] & 255
            if in_q != 0 {
                if ch == 92 && i + 1 < end { i += 2; continue }
                if ch == 34 { in_q = 0 }
            } else {
                if ch == 34 { in_q = 1 }
                else if ch == 40 { depth += 1 }
                else if ch == 41 {
                    depth -= 1
                    if depth == 0 { cur[0] = i + 1; return 0 }
                }
            }
            i += 1
        }
        cur[0] = end
        return 0
    }
    let _s = imap_sexp_read_nstring(b, end, cur)
    return 0
}

// Parses RFC 3501 address list `((name adl mailbox host) ...)` into comma-joined `mailbox@host`.
fn imap_sexp_read_addr_list(b: u8_buf, end: int, mut cur: i64_buf) -> str {
    mut p = imap_sexp_skip_ws(b, cur[0], end)
    if p >= end { cur[0] = end; return "" }
    if p + 3 <= end && mail_buf_eq_ci_str(b, p, 3, "NIL") != 0 {
        cur[0] = p + 3
        return ""
    }
    if (b[p] & 255) != 40 {
        let _s = imap_sexp_read_nstring(b, end, cur)
        return ""
    }
    cur[0] = p + 1
    mut out = mail_buf_new(128)
    while cur[0] < end {
        let np = imap_sexp_skip_ws(b, cur[0], end)
        cur[0] = np
        if np >= end { break }
        if (b[np] & 255) == 41 { cur[0] = np + 1; break }
        if (b[np] & 255) == 40 {
            cur[0] = np + 1
            let _name = imap_sexp_read_nstring(b, end, cur)
            let _adl = imap_sexp_read_nstring(b, end, cur)
            let mbox = imap_sexp_read_nstring(b, end, cur)
            let host = imap_sexp_read_nstring(b, end, cur)
            // Skip to closing ')'
            while cur[0] < end {
                let cp = imap_sexp_skip_ws(b, cur[0], end)
                cur[0] = cp
                if cp >= end { break }
                if (b[cp] & 255) == 41 { cur[0] = cp + 1; break }
                imap_sexp_skip_elem(b, end, cur)
            }
            if len(mbox) > 0 && len(host) > 0 {
                if out.len > 0 { mail_buf_push_str(out, ", ") }
                mail_buf_push_str(out, mbox)
                mail_buf_push(out, 64)
                mail_buf_push_str(out, host)
            }
        } else {
            imap_sexp_skip_elem(b, end, cur)
        }
    }
    return mail_buf_to_str(out)
}

fn imap_sexp_read_ns_first(b: u8_buf, end: int, mut cur: i64_buf, mut out_delim: MailBuf) -> str {
    mut p = imap_sexp_skip_ws(b, cur[0], end)
    if p >= end { cur[0] = end; return "" }
    if p + 3 <= end && mail_buf_eq_ci_str(b, p, 3, "NIL") != 0 {
        cur[0] = p + 3
        return ""
    }
    if (b[p] & 255) != 40 { cur[0] = p; return "" }
    let save = p
    cur[0] = p + 1
    mut first_prefix = ""
    let np = imap_sexp_skip_ws(b, cur[0], end)
    if np < end && (b[np] & 255) == 40 {
        cur[0] = np + 1
        first_prefix = imap_sexp_read_nstring(b, end, cur)
        let delim = imap_sexp_read_nstring(b, end, cur)
        if out_delim.len == 0 && len(delim) > 0 { mail_buf_push_str(out_delim, delim) }
    }
    cur[0] = save
    imap_sexp_skip_elem(b, end, cur)
    return first_prefix
}

// RFC 2342 NAMESPACE
struct ImapNamespace {
    personal: str,
    delimiter: str,
    other: str,
    shared: str,
    raw: str,
}

pub fn imap_namespace(mut c: ImapClient) -> ImapNamespace {
    mut u = mail_str_list_new(4)
    mut lit = mail_buf_new(16)
    let _rc = imap_exec(c, "NAMESPACE", u, lit)
    mut raw = ""
    if u.count > 0 { raw = mail_str_list_get(u, 0) }
    mut personal = ""
    mut other = ""
    mut shared = ""
    mut delim_b = mail_buf_new(8)
    if mail_str_starts_ci(raw, "* NAMESPACE ") != 0 {
        mut rb = mail_str_to_buf(raw)
        mut cur = i64_buf(2)
        cur[0] = 12
        personal = imap_sexp_read_ns_first(rb.data, rb.len, cur, delim_b)
        other = imap_sexp_read_ns_first(rb.data, rb.len, cur, delim_b)
        shared = imap_sexp_read_ns_first(rb.data, rb.len, cur, delim_b)
    }
    mut delim = "/"
    if delim_b.len > 0 { delim = mail_buf_to_str(delim_b) }
    return ImapNamespace { personal: personal, delimiter: delim, other: other, shared: shared, raw: raw }
}

// Structured RFC 3501 §7.4.2 ENVELOPE parser
struct ImapEnvelope {
    date: str,
    subject: str,
    from_addr: str,
    sender_addr: str,
    reply_to_addr: str,
    to_addr: str,
    cc_addr: str,
    bcc_addr: str,
    in_reply_to: str,
    message_id: str,
    valid: int,
}

fn imap_env_invalid() -> ImapEnvelope {
    return ImapEnvelope { date: "", subject: "", from_addr: "", sender_addr: "", reply_to_addr: "", to_addr: "", cc_addr: "", bcc_addr: "", in_reply_to: "", message_id: "", valid: 0 }
}

pub fn imap_parse_envelope(fetch_line: str) -> ImapEnvelope {
    mut fb = mail_str_to_buf(fetch_line)
    mut pos = -1
    mut i = 0
    while i <= fb.len - 9 {
        if mail_ascii_starts_ci(fb.data, i, 9, "ENVELOPE ") != 0 {
            pos = i + 9
            break
        }
        i += 1
    }
    if pos < 0 { return imap_env_invalid() }
    mut cur = i64_buf(2)
    cur[0] = imap_sexp_skip_ws(fb.data, pos, fb.len)
    if cur[0] >= fb.len || (fb.data[cur[0]] & 255) != 40 { return imap_env_invalid() }
    cur[0] += 1
    let date = imap_sexp_read_nstring(fb.data, fb.len, cur)
    let subj = mail_rfc2047_decode(imap_sexp_read_nstring(fb.data, fb.len, cur))
    let from_a = imap_sexp_read_addr_list(fb.data, fb.len, cur)
    let sender_a = imap_sexp_read_addr_list(fb.data, fb.len, cur)
    let reply_a = imap_sexp_read_addr_list(fb.data, fb.len, cur)
    let to_a = imap_sexp_read_addr_list(fb.data, fb.len, cur)
    let cc_a = imap_sexp_read_addr_list(fb.data, fb.len, cur)
    let bcc_a = imap_sexp_read_addr_list(fb.data, fb.len, cur)
    let irt = imap_sexp_read_nstring(fb.data, fb.len, cur)
    let mid = imap_sexp_read_nstring(fb.data, fb.len, cur)
    return ImapEnvelope {
        date: date, subject: subj, from_addr: from_a, sender_addr: sender_a,
        reply_to_addr: reply_a, to_addr: to_a, cc_addr: cc_a, bcc_addr: bcc_a,
        in_reply_to: irt, message_id: mid, valid: 1,
    }
}

// Structured RFC 3501 §7.4.2 BODYSTRUCTURE summary parser
struct ImapBodySummary {
    media_type: str,
    subtype: str,
    encoding: str,
    part_count: int,
    is_multipart: int,
    valid: int,
}

fn imap_body_invalid() -> ImapBodySummary {
    return ImapBodySummary { media_type: "", subtype: "", encoding: "", part_count: 0, is_multipart: 0, valid: 0 }
}

pub fn imap_parse_bodystructure(fetch_line: str) -> ImapBodySummary {
    mut fb = mail_str_to_buf(fetch_line)
    mut pos = -1
    mut i = 0
    while i <= fb.len - 14 {
        if mail_ascii_starts_ci(fb.data, i, 14, "BODYSTRUCTURE ") != 0 {
            pos = i + 14
            break
        }
        i += 1
    }
    if pos < 0 { return imap_body_invalid() }
    mut cur = i64_buf(2)
    cur[0] = imap_sexp_skip_ws(fb.data, pos, fb.len)
    if cur[0] >= fb.len || (fb.data[cur[0]] & 255) != 40 { return imap_body_invalid() }
    cur[0] += 1
    let first_p = imap_sexp_skip_ws(fb.data, cur[0], fb.len)
    if first_p < fb.len && (fb.data[first_p] & 255) == 40 {
        // Multipart: one or more nested `(...)` parts followed by subtype string
        mut cnt = 0
        while cur[0] < fb.len {
            let np = imap_sexp_skip_ws(fb.data, cur[0], fb.len)
            cur[0] = np
            if np >= fb.len || (fb.data[np] & 255) != 40 { break }
            imap_sexp_skip_elem(fb.data, fb.len, cur)
            cnt += 1
        }
        let sub = mail_str_lower(imap_sexp_read_nstring(fb.data, fb.len, cur))
        return ImapBodySummary { media_type: "multipart", subtype: sub, encoding: "", part_count: cnt, is_multipart: 1, valid: 1 }
    }
    // Single-part: type subtype params id desc encoding size ...
    let mt = mail_str_lower(imap_sexp_read_nstring(fb.data, fb.len, cur))
    let st = mail_str_lower(imap_sexp_read_nstring(fb.data, fb.len, cur))
    imap_sexp_skip_elem(fb.data, fb.len, cur) // params
    imap_sexp_skip_elem(fb.data, fb.len, cur) // id
    imap_sexp_skip_elem(fb.data, fb.len, cur) // desc
    let enc = mail_str_lower(imap_sexp_read_nstring(fb.data, fb.len, cur))
    return ImapBodySummary { media_type: mt, subtype: st, encoding: enc, part_count: 1, is_multipart: 0, valid: 1 }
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

// APPEND (uses RFC 7888 LITERAL+ `{n+}` when supported and RFC 6855 `UTF8 (~{n})` when UTF8=ACCEPT enabled)
pub fn imap_append(mut c: ImapClient, mailbox: str, flags: str, mut raw_msg: u8_buf, off: int, n: int) -> int {
    if mail_has_ctl(mailbox) != 0 || mail_has_ctl(flags) != 0 { return mail_err_injection() }
    let tag = imap_next_tag(c)
    mut use_lit_plus = 0
    if (c.caps & imap_cap_literal_plus()) != 0 { use_lit_plus = 1 }
    mut use_utf8 = 0
    if c.utf8_enabled != 0 && mail_has_non_ascii_buf(raw_msg, off, n) != 0 { use_utf8 = 1 }
    mut cmd = mail_buf_new(256)
    mail_buf_push_str(cmd, tag)
    mail_buf_push_str(cmd, " APPEND ")
    mail_buf_push_str(cmd, imap_quote_str(mailbox))
    if len(flags) > 0 {
        mail_buf_push(cmd, 32); mail_buf_push_str(cmd, flags)
    }
    if use_utf8 != 0 {
        mail_buf_push_str(cmd, " UTF8 (~{")
    } else {
        mail_buf_push_str(cmd, " {")
    }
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
    if use_utf8 != 0 {
        let _we = mail_conn_write_line(c.conn, ")")
    } else {
        let _we = mail_conn_write_line(c.conn, "")
    }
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

pub fn imap_getquota(mut c: ImapClient, root: str) -> str {
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    let _rc = imap_exec(c, mail_cat2("GETQUOTA ", imap_quote_str(root)), u, l)
    mut i = 0
    while i < u.count {
        let ln = mail_str_list_get(u, i)
        if mail_str_starts_ci(ln, "* QUOTA ") != 0 { return ln }
        i += 1
    }
    return ""
}

// STATUS (RFC 3501 / RFC 9051)
struct ImapStatusResult {
    messages: int,
    recent: int,
    uidnext: int,
    uidvalidity: int,
    unseen: int,
    highestmodseq: int,
    err: int,
}

pub fn imap_status(mut c: ImapClient, mailbox: str, items: str) -> ImapStatusResult {
    mut mb = mailbox
    if c.utf8_enabled == 0 { mb = imap_utf7_encode(mailbox) }
    mut use_items = items
    if len(use_items) == 0 { use_items = "MESSAGES RECENT UIDNEXT UIDVALIDITY UNSEEN" }
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    let rc = imap_exec(c, mail_cat4("STATUS ", imap_quote_str(mb), " (", mail_cat2(use_items, ")")), u, l)
    mut msgs = 0; mut rec = 0; mut un = 0; mut uv = 0; mut uns = 0; mut hm = 0
    mut i = 0
    while i < u.count {
        let ln = mail_str_list_get(u, i)
        if mail_str_starts_ci(ln, "* STATUS ") != 0 {
            msgs = imap_parse_bracket_uint(ln, "MESSAGES ")
            rec = imap_parse_bracket_uint(ln, "RECENT ")
            un = imap_parse_bracket_uint(ln, "UIDNEXT ")
            uv = imap_parse_bracket_uint(ln, "UIDVALIDITY ")
            uns = imap_parse_bracket_uint(ln, "UNSEEN ")
            hm = imap_parse_bracket_uint(ln, "HIGHESTMODSEQ ")
        }
        i += 1
    }
    return ImapStatusResult { messages: msgs, recent: rec, uidnext: un, uidvalidity: uv, unseen: uns, highestmodseq: hm, err: rc }
}

pub fn imap_subscribe(mut c: ImapClient, mailbox: str) -> int {
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat2("SUBSCRIBE ", imap_quote_str(mailbox)), u, l)
}

pub fn imap_unsubscribe(mut c: ImapClient, mailbox: str) -> int {
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat2("UNSUBSCRIBE ", imap_quote_str(mailbox)), u, l)
}

// RFC 5819 LIST-STATUS
pub fn imap_list_status(mut c: ImapClient, reference: str, pattern: str, status_items: str) -> MailStrList {
    mut u = mail_str_list_new(16); mut l = mail_buf_new(16)
    mut si = status_items
    if len(si) == 0 { si = "MESSAGES UNSEEN" }
    let cmd = mail_cat4("LIST ", imap_quote_str(reference), " ", mail_cat4(imap_quote_str(pattern), " RETURN (STATUS (", si, "))"))
    let _rc = imap_exec(c, cmd, u, l)
    return u
}

// RFC 5256 UID SORT
pub fn imap_sort(mut c: ImapClient, sort_keys: str, charset: str, criteria: str) -> i64_buf {
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    let cmd = mail_cat4("UID SORT (", sort_keys, ") ", mail_cat3(charset, " ", criteria))
    let _rc = imap_exec(c, cmd, u, l)
    mut ids = i64_buf(1024)
    mut cnt = 0
    mut i = 0
    while i < u.count {
        let ln = mail_str_list_get(u, i)
        if mail_str_starts_ci(ln, "* SORT ") != 0 {
            mut lb = mail_str_to_buf(ln)
            mut p = 7
            while p < lb.len {
                while p < lb.len && (lb.data[p] & 255) == 32 { p += 1 }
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

// RFC 5256 UID THREAD
pub fn imap_thread(mut c: ImapClient, alg: str, charset: str, criteria: str) -> str {
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    let cmd = mail_cat4("UID THREAD ", alg, " ", mail_cat3(charset, " ", criteria))
    let _rc = imap_exec(c, cmd, u, l)
    mut i = 0
    while i < u.count {
        let ln = mail_str_list_get(u, i)
        if mail_str_starts_ci(ln, "* THREAD ") != 0 { return ln }
        i += 1
    }
    return ""
}

// Non-UID sequence-number wrappers
pub fn imap_fetch(mut c: ImapClient, seq_set: str, items: str) -> ImapFetchResult {
    mut u = mail_str_list_new(16); mut lit = mail_buf_new(256)
    let rc = imap_exec(c, mail_cat4("FETCH ", seq_set, " ", items), u, lit)
    return ImapFetchResult { lines: u, literal: lit, err: rc }
}

pub fn imap_search(mut c: ImapClient, criteria: str) -> i64_buf {
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    let _rc = imap_exec(c, mail_cat2("SEARCH ", criteria), u, l)
    mut ids = i64_buf(1024)
    mut cnt = 0
    mut i = 0
    while i < u.count {
        let ln = mail_str_list_get(u, i)
        if mail_str_starts_ci(ln, "* SEARCH ") != 0 {
            mut lb = mail_str_to_buf(ln)
            mut p = 9
            while p < lb.len {
                while p < lb.len && (lb.data[p] & 255) == 32 { p += 1 }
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

pub fn imap_store(mut c: ImapClient, seq_set: str, mode: str, flags: str) -> int {
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat4("STORE ", seq_set, " ", mail_cat3(mode, " ", flags)), u, l)
}

pub fn imap_copy(mut c: ImapClient, seq_set: str, dest: str) -> int {
    mut u = mail_str_list_new(4); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat4("COPY ", seq_set, " ", imap_quote_str(dest)), u, l)
}

pub fn imap_move(mut c: ImapClient, seq_set: str, dest: str) -> int {
    mut u = mail_str_list_new(8); mut l = mail_buf_new(16)
    return imap_exec(c, mail_cat4("MOVE ", seq_set, " ", imap_quote_str(dest)), u, l)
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
