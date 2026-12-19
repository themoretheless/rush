// mail/pop3 — Complete POP3 Client:
// RFC 1939 (POP3 + APOP + dot-unstuffing), RFC 2449 (CAPA + resp-codes),
// RFC 2595 (STLS), RFC 5034 (SASL AUTH), RFC 6856 (UTF8), RFC 8314 (POP3S).

pub fn pop3_cap_top() -> int { return 1 }
pub fn pop3_cap_user() -> int { return 2 }
pub fn pop3_cap_sasl() -> int { return 4 }
pub fn pop3_cap_uidl() -> int { return 8 }
pub fn pop3_cap_stls() -> int { return 16 }
pub fn pop3_cap_pipelining() -> int { return 32 }
pub fn pop3_cap_utf8() -> int { return 64 }
pub fn pop3_cap_resp_codes() -> int { return 128 }

struct Pop3Reply {
    ok: int,
    resp_code: str,
    text: str,
    err: int,
}

pub fn pop3_read_reply(mut conn: MailConn) -> Pop3Reply {
    mut line = mail_buf_new(256)
    let n = mail_conn_read_line(conn, line, 4096)
    if n < 0 { return Pop3Reply { ok: 0, resp_code: "", text: "", err: n } }
    let s = mail_buf_to_str(line)
    mut ok = 0
    mut rest = ""
    if mail_str_starts_ci(s, "+OK") != 0 {
        ok = 1
        if n > 4 { rest = str_from_u8(line.data, 4, n - 4) }
    } else if mail_str_starts_ci(s, "-ERR") != 0 {
        ok = 0
        if n > 5 { rest = str_from_u8(line.data, 5, n - 5) }
    } else {
        return Pop3Reply { ok: 0, resp_code: "", text: s, err: mail_err_proto() }
    }
    // Parse RFC 2449 `[RESP-CODE]`
    mut rcode = ""
    mut txt = rest
    if len(rest) > 2 {
        mut rb = mail_str_to_buf(rest)
        if (rb.data[0] & 255) == 91 {
            let cl = u8_find_byte(rb.data, 1, rb.len, 93)
            if cl > 1 {
                rcode = str_from_u8(rb.data, 1, cl - 1)
                if cl + 2 <= rb.len { txt = str_from_u8(rb.data, cl + 2, rb.len - (cl + 2)) }
                else { txt = "" }
            }
        }
    }
    return Pop3Reply { ok: ok, resp_code: rcode, text: txt, err: 0 }
}

fn pop3_read_multiline(mut conn: MailConn, mut out: MailBuf) -> int {
    mut raw = mail_buf_new(2048)
    mut line = mail_buf_new(512)
    while 1 {
        mail_buf_clear(line)
        let n = mail_conn_read_line(conn, line, 65536)
        if n < 0 { return n }
        if n == 1 && (line.data[0] & 255) == 46 { break }
        if raw.len + n + 2 > 16777216 { return mail_err_size() }
        if n > 0 { mail_buf_push_slice(raw, line.data, 0, n) }
        mail_buf_push_crlf(raw)
    }
    return mail_dot_unstuff(raw.data, 0, raw.len, out)
}

struct Pop3Options {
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

pub fn pop3_options_default(host: str, port: int) -> Pop3Options {
    return Pop3Options {
        host: host, port: port,
        tls_mode: mail_tls_none(), verify_mode: mail_verify_system(),
        ca_pem_or_path: "", ca_is_mem: 0,
        client_cert_pem: "", client_key_pem: "", pin_sha256: "",
        timeout_ms: 10000,
    }
}

struct Pop3Client {
    conn: MailConn,
    caps: int,
    sasl_mechs: str,
    apop_timestamp: str,
    last_reply: Pop3Reply,
    err: int,
}

fn pop3_set_reply(mut c: Pop3Client, r: Pop3Reply) -> int {
    c.last_reply.ok = r.ok
    c.last_reply.resp_code = r.resp_code
    c.last_reply.text = r.text
    c.last_reply.err = r.err
    return 0
}

pub fn pop3_capa(mut c: Pop3Client) -> int {
    let _w = mail_conn_write_line(c.conn, "CAPA")
    let r = pop3_read_reply(c.conn)
    let _sr = pop3_set_reply(c, r)
    if r.err != 0 || r.ok == 0 { return mail_err_server() }
    mut body = mail_buf_new(512)
    let _m = pop3_read_multiline(c.conn, body)
    mut caps = 0
    mut mechs = mail_buf_new(64)
    mut p = 0
    while p < body.len {
        mut eol = mail_find_crlf(body.data, p, body.len)
        mut next_p = body.len
        if eol >= 0 { next_p = eol + 2 } else { eol = body.len }
        let ln = mail_str_upper(mail_str_trim(str_from_u8(body.data, p, eol - p)))
        if mail_str_eq(ln, "TOP") != 0 { caps = mail_bor(caps, pop3_cap_top()) }
        else if mail_str_eq(ln, "USER") != 0 { caps = mail_bor(caps, pop3_cap_user()) }
        else if mail_str_eq(ln, "UIDL") != 0 { caps = mail_bor(caps, pop3_cap_uidl()) }
        else if mail_str_eq(ln, "STLS") != 0 { caps = mail_bor(caps, pop3_cap_stls()) }
        else if mail_str_eq(ln, "PIPELINING") != 0 { caps = mail_bor(caps, pop3_cap_pipelining()) }
        else if mail_str_eq(ln, "UTF8") != 0 { caps = mail_bor(caps, pop3_cap_utf8()) }
        else if mail_str_eq(ln, "RESP-CODES") != 0 { caps = mail_bor(caps, pop3_cap_resp_codes()) }
        else if mail_str_starts_ci(ln, "SASL ") != 0 {
            caps = mail_bor(caps, pop3_cap_sasl())
            mut lb = mail_str_to_buf(ln)
            if mechs.len > 0 { mail_buf_push(mechs, 32) }
            mail_buf_push_slice(mechs, lb.data, 5, lb.len - 5)
        }
        p = next_p
    }
    c.caps = caps
    c.sasl_mechs = mail_buf_to_str(mechs)
    return 0
}

fn pop3_extract_apop_ts(greeting: str) -> str {
    let n = len(greeting)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, greeting) }
    let lt = u8_find_byte(b, 0, n, 60)
    if lt >= 0 {
        let gt = u8_find_byte(b, lt + 1, n, 62)
        if gt > lt { return str_from_u8(b, lt, gt - lt + 1) }
    }
    return ""
}

fn pop3_client_err(err: int) -> Pop3Client {
    return Pop3Client { conn: mail_conn_empty(err), caps: 0, sasl_mechs: "", apop_timestamp: "", last_reply: Pop3Reply { ok: 0, resp_code: "", text: "", err: err }, err: err }
}

pub fn pop3_connect(opts: Pop3Options) -> Pop3Client {
    mut er = Pop3Reply { ok: 0, resp_code: "", text: "", err: 0 }
    mut conn = mail_conn_dial(opts.host, opts.port, opts.timeout_ms)
    if conn.err != 0 {
        return pop3_client_err(conn.err)
    }
    if len(opts.client_cert_pem) > 0 { let _rc = mail_conn_set_client_cert_pem(conn, opts.client_cert_pem, opts.client_key_pem) }
    if len(opts.pin_sha256) > 0 { mail_conn_set_pin_sha256(conn, opts.pin_sha256) }
    if opts.tls_mode == mail_tls_implicit() {
        let trc = mail_conn_starttls(conn, opts.verify_mode, opts.ca_pem_or_path, opts.ca_is_mem, opts.host)
        if trc != 0 {
            mail_conn_close(conn)
            return pop3_client_err(trc)
        }
    }
    mut c = Pop3Client { conn: conn, caps: 0, sasl_mechs: "", apop_timestamp: "", last_reply: er, err: 0 }
    let gr = pop3_read_reply(c.conn)
    let _sr_gr = pop3_set_reply(c, gr)
    if gr.err != 0 || gr.ok == 0 {
        c.err = mail_err_proto()
        mail_conn_close(c.conn)
        return c
    }
    c.apop_timestamp = pop3_extract_apop_ts(gr.text)
    let _cr = pop3_capa(c)

    if opts.tls_mode == mail_tls_starttls() {
        if (c.caps & pop3_cap_stls()) == 0 {
            c.err = mail_err_tls()
            mail_conn_close(c.conn)
            return c
        }
        let _w = mail_conn_write_line(c.conn, "STLS")
        let sr = pop3_read_reply(c.conn)
        let _sr_sr = pop3_set_reply(c, sr)
        if sr.err != 0 || sr.ok == 0 {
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
        // RFC 2595 §4: discard pre-STLS capabilities before re-querying
        // (preserve greeting apop_timestamp because POP3 does not resend greeting after STLS)
        c.caps = 0
        c.sasl_mechs = ""
        if pop3_capa(c) != 0 {
            c.err = mail_err_tls()
            mail_conn_close(c.conn)
            return c
        }
    }
    return c
}

pub fn pop3_user_pass(mut c: Pop3Client, user: str, pass: str) -> int {
    if mail_has_ctl(user) != 0 || mail_has_ctl(pass) != 0 { return mail_err_injection() }
    let _w1 = mail_conn_write_line(c.conn, mail_cat2("USER ", user))
    let r1 = pop3_read_reply(c.conn)
    let _sr_r1 = pop3_set_reply(c, r1)
    if r1.err != 0 || r1.ok == 0 { return mail_err_auth() }
    let _w2 = mail_conn_write_line(c.conn, mail_cat2("PASS ", pass))
    let r2 = pop3_read_reply(c.conn)
    let _sr_r2 = pop3_set_reply(c, r2)
    if r2.err != 0 || r2.ok == 0 { return mail_err_auth() }
    return 0
}

// RFC 1939 §7 APOP authentication: MD5(timestamp + secret)
pub fn pop3_apop(mut c: Pop3Client, user: str, secret: str) -> int {
    if mail_has_ctl(user) != 0 { return mail_err_injection() }
    if len(c.apop_timestamp) == 0 { return mail_err_unsupported() }
    mut buf = mail_str_to_buf(mail_cat2(c.apop_timestamp, secret))
    let digest = md5_hex(buf.data, 0, buf.len)
    buf_fill(buf.data, 0)
    let _w = mail_conn_write_line(c.conn, mail_cat4("APOP ", user, " ", digest))
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err == 0 && r.ok != 0 { return 0 }
    return mail_err_auth()
}

// RFC 5034 SASL AUTH: PLAIN, LOGIN, CRAM-MD5, DIGEST-MD5, SCRAM-SHA-256[-PLUS], OAUTHBEARER, XOAUTH2, EXTERNAL
pub fn pop3_auth(mut c: Pop3Client, mech: int, user: str, pass_or_tok: str) -> int {
    let mname = sasl_mech_name(mech)
    if len(mname) == 0 { return mail_err_unsupported() }
    if mech == sasl_mech_plain() {
        let ir = sasl_plain_encode("", user, pass_or_tok)
        let _w = mail_conn_write_line(c.conn, mail_cat4("AUTH ", mname, " ", ir))
        let r = pop3_read_reply(c.conn)
        let _sr_r = pop3_set_reply(c, r)
        if r.err == 0 && r.ok != 0 { return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_oauthbearer() {
        let ir = sasl_oauthbearer_encode(user, c.conn.host, c.conn.port, pass_or_tok)
        let _w = mail_conn_write_line(c.conn, mail_cat2("AUTH OAUTHBEARER ", ir))
        let r = pop3_read_reply(c.conn)
        let _sr_r = pop3_set_reply(c, r)
        if r.err == 0 && r.ok != 0 { return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_xoauth2() {
        let ir = sasl_xoauth2_encode(user, pass_or_tok)
        let _w = mail_conn_write_line(c.conn, mail_cat2("AUTH XOAUTH2 ", ir))
        let r = pop3_read_reply(c.conn)
        let _sr_r = pop3_set_reply(c, r)
        if r.err == 0 && r.ok != 0 { return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_external() {
        let ir = sasl_external_encode(user)
        let _w = mail_conn_write_line(c.conn, mail_cat2("AUTH EXTERNAL ", ir))
        let r = pop3_read_reply(c.conn)
        let _sr_r = pop3_set_reply(c, r)
        if r.err == 0 && r.ok != 0 { return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_login() {
        let _w0 = mail_conn_write_line(c.conn, "AUTH LOGIN")
        mut chal = mail_buf_new(256)
        let cn0 = mail_conn_read_line(c.conn, chal, 4096)
        if cn0 < 1 || (chal.data[0] & 255) != 43 { return mail_err_auth() }
        let _w1 = mail_conn_write_line(c.conn, sasl_login_step(0, user, pass_or_tok))
        mail_buf_clear(chal)
        let cn1 = mail_conn_read_line(c.conn, chal, 4096)
        if cn1 < 1 || (chal.data[0] & 255) != 43 { return mail_err_auth() }
        let _w2 = mail_conn_write_line(c.conn, sasl_login_step(1, user, pass_or_tok))
        let r = pop3_read_reply(c.conn)
        let _sr_r = pop3_set_reply(c, r)
        if r.err == 0 && r.ok != 0 { return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_cram_md5() {
        let _w0 = mail_conn_write_line(c.conn, "AUTH CRAM-MD5")
        mut chal = mail_buf_new(256)
        let cn = mail_conn_read_line(c.conn, chal, 4096)
        if cn < 2 || (chal.data[0] & 255) != 43 { return mail_err_auth() }
        let resp = sasl_cram_md5_respond(mail_str_trim(str_from_u8(chal.data, 2, cn - 2)), user, pass_or_tok)
        let _w1 = mail_conn_write_line(c.conn, resp)
        let r = pop3_read_reply(c.conn)
        let _sr_r = pop3_set_reply(c, r)
        if r.err == 0 && r.ok != 0 { return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_digest_md5() {
        let _w0 = mail_conn_write_line(c.conn, "AUTH DIGEST-MD5")
        mut chal = mail_buf_new(512)
        let cn = mail_conn_read_line(c.conn, chal, 4096)
        if cn < 2 || (chal.data[0] & 255) != 43 { return mail_err_auth() }
        let resp = sasl_digest_md5_respond(mail_str_trim(str_from_u8(chal.data, 2, cn - 2)), user, pass_or_tok, "pop", c.conn.host, sasl_gen_nonce())
        let _w1 = mail_conn_write_line(c.conn, resp)
        let r = pop3_read_reply(c.conn)
        let _sr_r = pop3_set_reply(c, r)
        if r.err == 0 && r.ok != 0 { return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_scram_sha256() || mech == sasl_mech_scram_sha256_plus() {
        mut cb_hex = ""
        if mech == sasl_mech_scram_sha256_plus() { cb_hex = mail_conn_peer_cert_sha256(c.conn) }
        mut sc = sasl_scram_sha256_init(user, pass_or_tok, "", cb_hex)
        let cf = sasl_scram_client_first(sc)
        let _w0 = mail_conn_write_line(c.conn, mail_cat4("AUTH ", mname, " ", cf))
        mut line = mail_buf_new(512)
        let cn0 = mail_conn_read_line(c.conn, line, 4096)
        if cn0 < 2 || (line.data[0] & 255) != 43 { return mail_err_auth() }
        let cfin = sasl_scram_client_final(sc, mail_str_trim(str_from_u8(line.data, 2, cn0 - 2)))
        if sc.err != 0 { return sc.err }
        let _w1 = mail_conn_write_line(c.conn, cfin)
        mail_buf_clear(line)
        let cn1 = mail_conn_read_line(c.conn, line, 4096)
        if cn1 < 2 { return mail_err_auth() }
        if (line.data[0] & 255) == 43 {
            if sasl_scram_verify_server_final(sc, mail_str_trim(str_from_u8(line.data, 2, cn1 - 2))) == 0 {
                return mail_err_security()
            }
            let _w2 = mail_conn_write_line(c.conn, "")
            let r = pop3_read_reply(c.conn)
            let _sr_r = pop3_set_reply(c, r)
            if r.err == 0 && r.ok != 0 { return 0 }
            return mail_err_auth()
        }
        let s1 = mail_buf_to_str(line)
        if mail_str_starts_ci(s1, "+OK") != 0 { return 0 }
        return mail_err_auth()
    }
    return mail_err_unsupported()
}

pub fn pop3_stat(mut c: Pop3Client, mut out_count_size: i64_buf) -> int {
    let _w = mail_conn_write_line(c.conn, "STAT")
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err != 0 || r.ok == 0 { return mail_err_server() }
    mut tb = mail_str_to_buf(r.text)
    let sp = u8_find_byte(tb.data, 0, tb.len, 32)
    if sp <= 0 { return mail_err_proto() }
    out_count_size[0] = mail_parse_uint(tb.data, 0, sp)
    out_count_size[1] = mail_parse_uint(tb.data, sp + 1, tb.len - (sp + 1))
    return 0
}

pub fn pop3_list(mut c: Pop3Client) -> MailStrList {
    mut list = mail_str_list_new(16)
    let _w = mail_conn_write_line(c.conn, "LIST")
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err != 0 || r.ok == 0 { return list }
    mut body = mail_buf_new(512)
    let _m = pop3_read_multiline(c.conn, body)
    mut p = 0
    while p < body.len {
        mut eol = mail_find_crlf(body.data, p, body.len)
        mut next_p = body.len
        if eol >= 0 { next_p = eol + 2 } else { eol = body.len }
        if eol > p { mail_str_list_push(list, str_from_u8(body.data, p, eol - p)) }
        p = next_p
    }
    return list
}

pub fn pop3_uidl(mut c: Pop3Client) -> MailStrList {
    mut list = mail_str_list_new(16)
    let _w = mail_conn_write_line(c.conn, "UIDL")
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err != 0 || r.ok == 0 { return list }
    mut body = mail_buf_new(512)
    let _m = pop3_read_multiline(c.conn, body)
    mut p = 0
    while p < body.len {
        mut eol = mail_find_crlf(body.data, p, body.len)
        mut next_p = body.len
        if eol >= 0 { next_p = eol + 2 } else { eol = body.len }
        if eol > p { mail_str_list_push(list, str_from_u8(body.data, p, eol - p)) }
        p = next_p
    }
    return list
}

pub fn pop3_list_one(mut c: Pop3Client, msg_num: int) -> int {
    mut cmd = mail_buf_new(32)
    mail_buf_push_str(cmd, "LIST "); mail_buf_push_int(cmd, msg_num)
    let _w = mail_conn_write_line(c.conn, mail_buf_to_str(cmd))
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err != 0 || r.ok == 0 { return mail_err_server() }
    mut tb = mail_str_to_buf(r.text)
    let sp = u8_find_byte(tb.data, 0, tb.len, 32)
    if sp < 0 { return mail_err_proto() }
    return mail_parse_uint(tb.data, sp + 1, tb.len - (sp + 1))
}

pub fn pop3_uidl_one(mut c: Pop3Client, msg_num: int) -> str {
    mut cmd = mail_buf_new(32)
    mail_buf_push_str(cmd, "UIDL "); mail_buf_push_int(cmd, msg_num)
    let _w = mail_conn_write_line(c.conn, mail_buf_to_str(cmd))
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err != 0 || r.ok == 0 { return "" }
    mut tb = mail_str_to_buf(r.text)
    let sp = u8_find_byte(tb.data, 0, tb.len, 32)
    if sp < 0 || sp + 1 >= tb.len { return "" }
    return str_from_u8(tb.data, sp + 1, tb.len - (sp + 1))
}

pub fn pop3_retr(mut c: Pop3Client, msg_num: int, mut out: MailBuf) -> int {
    mut cmd = mail_buf_new(32)
    mail_buf_push_str(cmd, "RETR "); mail_buf_push_int(cmd, msg_num)
    let _w = mail_conn_write_line(c.conn, mail_buf_to_str(cmd))
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err != 0 || r.ok == 0 { return mail_err_server() }
    return pop3_read_multiline(c.conn, out)
}

pub fn pop3_top(mut c: Pop3Client, msg_num: int, lines: int, mut out: MailBuf) -> int {
    mut cmd = mail_buf_new(32)
    mail_buf_push_str(cmd, "TOP "); mail_buf_push_int(cmd, msg_num)
    mail_buf_push(cmd, 32); mail_buf_push_int(cmd, lines)
    let _w = mail_conn_write_line(c.conn, mail_buf_to_str(cmd))
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err != 0 || r.ok == 0 { return mail_err_server() }
    return pop3_read_multiline(c.conn, out)
}

pub fn pop3_dele(mut c: Pop3Client, msg_num: int) -> int {
    mut cmd = mail_buf_new(32)
    mail_buf_push_str(cmd, "DELE "); mail_buf_push_int(cmd, msg_num)
    let _w = mail_conn_write_line(c.conn, mail_buf_to_str(cmd))
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err == 0 && r.ok != 0 { return 0 }
    return mail_err_server()
}

pub fn pop3_rset(mut c: Pop3Client) -> int {
    let _w = mail_conn_write_line(c.conn, "RSET")
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err == 0 && r.ok != 0 { return 0 }
    return mail_err_server()
}

pub fn pop3_noop(mut c: Pop3Client) -> int {
    let _w = mail_conn_write_line(c.conn, "NOOP")
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err == 0 && r.ok != 0 { return 0 }
    return mail_err_server()
}

pub fn pop3_utf8(mut c: Pop3Client) -> int {
    let _w = mail_conn_write_line(c.conn, "UTF8")
    let r = pop3_read_reply(c.conn)
    let _sr_r = pop3_set_reply(c, r)
    if r.err == 0 && r.ok != 0 { return 0 }
    return mail_err_server()
}

pub fn pop3_quit(mut c: Pop3Client) -> int {
    let _w = mail_conn_write_line(c.conn, "QUIT")
    let _r = pop3_read_reply(c.conn)
    mail_conn_close(c.conn)
    return 0
}
