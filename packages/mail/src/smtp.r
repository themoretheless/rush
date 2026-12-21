// mail/smtp — ESMTP / Submission / SMTPS / LMTP Client & Reusable Server:
// RFC 5321, 6409, 8314, 3207 (STARTTLS), 4954 (AUTH), 3463/2034 (Enhanced Status),
// 1870 (SIZE), 6152 (8BITMIME), 6531 (SMTPUTF8), 2920 (PIPELINING),
// 3030 (CHUNKING/BDAT), 3461 (DSN), 8689 (REQUIRETLS), 2033 (LMTP), 6710 (MT-PRIORITY), 2852 (DELIVERBY).

// Capability bitmasks
pub fn smtp_cap_starttls() -> int { return 1 }
pub fn smtp_cap_auth() -> int { return 2 }
pub fn smtp_cap_size() -> int { return 4 }
pub fn smtp_cap_8bitmime() -> int { return 8 }
pub fn smtp_cap_smtputf8() -> int { return 16 }
pub fn smtp_cap_pipelining() -> int { return 32 }
pub fn smtp_cap_chunking() -> int { return 64 }
pub fn smtp_cap_dsn() -> int { return 128 }
pub fn smtp_cap_enhanced() -> int { return 256 }
pub fn smtp_cap_requiretls() -> int { return 512 }
pub fn smtp_cap_mt_priority() -> int { return 1024 }
pub fn smtp_cap_deliverby() -> int { return 2048 }
pub fn smtp_cap_vrfy() -> int { return 4096 }
pub fn smtp_cap_expn() -> int { return 8192 }

struct SmtpReply {
    code: int,
    enh_class: int,
    enh_subject: int,
    enh_detail: int,
    text: str,
    lines_count: int,
    err: int,
}

fn smtp_parse_enh_code(buf: u8_buf, off: int, n: int, mut out3: i64_buf) -> int {
    // Matches "X.Y.Z" at start of text
    if n < 5 { return 0 }
    let d1 = (buf[off] & 255) - 48
    if d1 < 2 || d1 > 5 || (buf[off + 1] & 255) != 46 { return 0 }
    let dot2 = u8_find_byte(buf, off + 2, off + n, 46)
    if dot2 <= off + 2 { return 0 }
    let s = mail_parse_uint(buf, off + 2, dot2 - (off + 2))
    if s < 0 || s > 999 { return 0 }
    mut end_d = dot2 + 1
    while end_d < off + n && mail_ascii_is_digit(buf[end_d]) != 0 { end_d += 1 }
    if end_d == dot2 + 1 { return 0 }
    let d = mail_parse_uint(buf, dot2 + 1, end_d - (dot2 + 1))
    if d < 0 || d > 999 { return 0 }
    out3[0] = d1
    out3[1] = s
    out3[2] = d
    return 1
}

pub fn smtp_read_reply(mut conn: MailConn, mut out_lines: MailStrList) -> SmtpReply {
    mut line = mail_buf_new(256)
    mut full = mail_buf_new(256)
    mut code = 0
    mut lines_n = 0
    mut e3 = i64_buf(4)
    mut has_enh = 0

    while lines_n < 128 {
        mail_buf_clear(line)
        let n = mail_conn_read_line(conn, line, 4096)
        if n < 0 {
            return SmtpReply { code: 0, enh_class: 0, enh_subject: 0, enh_detail: 0, text: "", lines_count: lines_n, err: n }
        }
        if n < 3 {
            return SmtpReply { code: 0, enh_class: 0, enh_subject: 0, enh_detail: 0, text: "", lines_count: lines_n, err: mail_err_proto() }
        }
        let lc = mail_parse_uint(line.data, 0, 3)
        if lc < 100 || lc > 599 {
            return SmtpReply { code: 0, enh_class: 0, enh_subject: 0, enh_detail: 0, text: "", lines_count: lines_n, err: mail_err_proto() }
        }
        code = lc
        lines_n += 1
        mut sep = 32
        if n >= 4 { sep = line.data[3] & 255 }
        mut txt = ""
        if n > 4 { txt = str_from_u8(line.data, 4, n - 4) }
        if out_lines.cap > 0 { mail_str_list_push(out_lines, txt) }
        if full.len > 0 { mail_buf_push_crlf(full) }
        mail_buf_push_str(full, txt)
        if has_enh == 0 && n > 4 && smtp_parse_enh_code(line.data, 4, n - 4, e3) != 0 {
            has_enh = 1
        }
        if sep != 45 { break } // '-' means more lines follow
    }
    return SmtpReply {
        code: code,
        enh_class: e3[0],
        enh_subject: e3[1],
        enh_detail: e3[2],
        text: mail_buf_to_str(full),
        lines_count: lines_n,
        err: 0,
    }
}

struct SmtpOptions {
    host: str,
    port: int,
    tls_mode: int,       // mail_tls_none / starttls / implicit
    verify_mode: int,    // mail_verify_system / ca / insecure
    ca_pem_or_path: str,
    ca_is_mem: int,
    client_cert_pem: str,
    client_key_pem: str,
    pin_sha256: str,
    helo_domain: str,
    username: str,
    password: str,
    oauth_token: str,
    auth_mech: int,      // 0 = auto
    timeout_ms: int,
    use_pipelining: int,
    use_chunking: int,
    require_tls: int,
    lmtp: int,
}

pub fn smtp_options_default(host: str, port: int) -> SmtpOptions {
    return SmtpOptions {
        host: host, port: port,
        tls_mode: mail_tls_none(), verify_mode: mail_verify_system(),
        ca_pem_or_path: "", ca_is_mem: 0,
        client_cert_pem: "", client_key_pem: "", pin_sha256: "",
        helo_domain: "localhost",
        username: "", password: "", oauth_token: "", auth_mech: 0,
        timeout_ms: 10000, use_pipelining: 1, use_chunking: 1,
        require_tls: 0, lmtp: 0,
    }
}

struct SmtpClient {
    conn: MailConn,
    caps: int,
    auth_mechs: str,
    max_size: int,
    opts: SmtpOptions,
    tls_active: int,
    authenticated: int,
    last_reply: SmtpReply,
    err: int,
}

fn smtp_parse_ehlo_caps(lines: MailStrList, mut out_max_size: i64_buf, mut out_mechs: MailBuf) -> int {
    mut caps = 0
    out_max_size[0] = 0
    mail_buf_clear(out_mechs)
    mut i = 1 // skip greeting line 0
    while i < lines.count {
        let ln = mail_str_trim(mail_str_list_get(lines, i))
        let u = mail_str_upper(ln)
        if mail_str_eq(u, "STARTTLS") != 0 { caps = mail_bor(caps, smtp_cap_starttls()) }
        else if mail_str_eq(u, "8BITMIME") != 0 { caps = mail_bor(caps, smtp_cap_8bitmime()) }
        else if mail_str_eq(u, "SMTPUTF8") != 0 { caps = mail_bor(caps, smtp_cap_smtputf8()) }
        else if mail_str_eq(u, "PIPELINING") != 0 { caps = mail_bor(caps, smtp_cap_pipelining()) }
        else if mail_str_eq(u, "CHUNKING") != 0 { caps = mail_bor(caps, smtp_cap_chunking()) }
        else if mail_str_eq(u, "DSN") != 0 { caps = mail_bor(caps, smtp_cap_dsn()) }
        else if mail_str_eq(u, "ENHANCEDSTATUSCODES") != 0 { caps = mail_bor(caps, smtp_cap_enhanced()) }
        else if mail_str_eq(u, "REQUIRETLS") != 0 { caps = mail_bor(caps, smtp_cap_requiretls()) }
        else if mail_str_starts_ci(u, "MT-PRIORITY") != 0 { caps = mail_bor(caps, smtp_cap_mt_priority()) }
        else if mail_str_starts_ci(u, "DELIVERBY") != 0 { caps = mail_bor(caps, smtp_cap_deliverby()) }
        else if mail_str_eq(u, "VRFY") != 0 { caps = mail_bor(caps, smtp_cap_vrfy()) }
        else if mail_str_eq(u, "EXPN") != 0 { caps = mail_bor(caps, smtp_cap_expn()) }
        else if mail_str_starts_ci(u, "AUTH ") != 0 || mail_str_starts_ci(u, "AUTH=") != 0 {
            caps = mail_bor(caps, smtp_cap_auth())
            mut ub = mail_str_to_buf(u)
            if out_mechs.len > 0 { mail_buf_push(out_mechs, 32) }
            mail_buf_push_slice(out_mechs, ub.data, 5, ub.len - 5)
        } else if mail_str_starts_ci(u, "SIZE") != 0 {
            caps = mail_bor(caps, smtp_cap_size())
            if len(u) > 5 {
                mut ub = mail_str_to_buf(u)
                let sz = mail_parse_uint(ub.data, 5, ub.len - 5)
                if sz > 0 { out_max_size[0] = sz }
            }
        }
        i += 1
    }
    return caps
}

fn smtp_set_reply(mut c: SmtpClient, r: SmtpReply) -> int {
    c.last_reply.code = r.code
    c.last_reply.enh_class = r.enh_class
    c.last_reply.enh_subject = r.enh_subject
    c.last_reply.enh_detail = r.enh_detail
    c.last_reply.text = r.text
    c.last_reply.lines_count = r.lines_count
    c.last_reply.err = r.err
    return 0
}

fn smtp_do_ehlo(mut c: SmtpClient) -> int {
    if mail_has_ctl(c.opts.helo_domain) != 0 { return mail_err_injection() }
    mut verb = "EHLO "
    if c.opts.lmtp != 0 { verb = "LHLO " }
    let _w = mail_conn_write_line(c.conn, mail_cat2(verb, c.opts.helo_domain))
    mut lines = mail_str_list_new(16)
    let r = smtp_read_reply(c.conn, lines)
    let _s1 = smtp_set_reply(c, r)
    if r.err != 0 { return r.err }
    if r.code >= 500 && c.opts.lmtp == 0 {
        // Fallback to HELO (RFC 5321 §4.1.4)
        let _w2 = mail_conn_write_line(c.conn, mail_cat2("HELO ", c.opts.helo_domain))
        mut l2 = mail_str_list_new(4)
        let r2 = smtp_read_reply(c.conn, l2)
        let _s2 = smtp_set_reply(c, r2)
        if r2.err != 0 { return r2.err }
        if r2.code != 250 { return mail_err_proto() }
        c.caps = 0
        c.auth_mechs = ""
        c.max_size = 0
        return 0
    }
    if r.code != 250 { return mail_err_proto() }
    mut ms = i64_buf(2)
    mut mechs = mail_buf_new(128)
    c.caps = smtp_parse_ehlo_caps(lines, ms, mechs)
    c.max_size = ms[0]
    c.auth_mechs = mail_buf_to_str(mechs)
    return 0
}

pub fn smtp_auth(mut c: SmtpClient, mech0: int, user: str, pass_or_tok: str) -> int {
    mut mech = mech0
    mut has_pw = 0
    mut has_oa = 0
    if len(pass_or_tok) > 0 { has_pw = 1 }
    if len(c.opts.oauth_token) > 0 { has_oa = 1 }
    let cb_hex = mail_conn_peer_cert_sha256(c.conn)
    mut has_cb = 0
    if len(cb_hex) == 64 { has_cb = 1 }
    if mech == 0 {
        mech = sasl_select_mechanism(c.auth_mechs, has_pw, has_oa, has_cb)
    }
    if mech == 0 { return mail_err_auth() }

    mut lines = mail_str_list_new(4)
    if mech == sasl_mech_plain() {
        let ir = sasl_plain_encode("", user, pass_or_tok)
        let _w = mail_conn_write_line(c.conn, mail_cat2("AUTH PLAIN ", ir))
        let r = smtp_read_reply(c.conn, lines)
        let _sr_r = smtp_set_reply(c, r)
        if r.err != 0 { return r.err }
        if r.code == 235 { c.authenticated = 1; return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_login() {
        let _w0 = mail_conn_write_line(c.conn, "AUTH LOGIN")
        let r0 = smtp_read_reply(c.conn, lines)
        if r0.err != 0 || r0.code != 334 { let _sr_r0 = smtp_set_reply(c, r0); return mail_err_auth() }
        let _w1 = mail_conn_write_line(c.conn, sasl_login_step(0, user, pass_or_tok))
        let r1 = smtp_read_reply(c.conn, lines)
        if r1.err != 0 || r1.code != 334 { let _sr_r1 = smtp_set_reply(c, r1); return mail_err_auth() }
        let _w2 = mail_conn_write_line(c.conn, sasl_login_step(1, user, pass_or_tok))
        let r2 = smtp_read_reply(c.conn, lines)
        let _sr_r2 = smtp_set_reply(c, r2)
        if r2.code == 235 { c.authenticated = 1; return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_cram_md5() {
        let _w0 = mail_conn_write_line(c.conn, "AUTH CRAM-MD5")
        let r0 = smtp_read_reply(c.conn, lines)
        if r0.err != 0 || r0.code != 334 { let _sr_r0 = smtp_set_reply(c, r0); return mail_err_auth() }
        let resp = sasl_cram_md5_respond(r0.text, user, pass_or_tok)
        let _w1 = mail_conn_write_line(c.conn, resp)
        let r1 = smtp_read_reply(c.conn, lines)
        let _sr_r1 = smtp_set_reply(c, r1)
        if r1.code == 235 { c.authenticated = 1; return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_scram_sha256() || mech == sasl_mech_scram_sha256_plus() {
        mut use_cb = ""
        if mech == sasl_mech_scram_sha256_plus() { use_cb = cb_hex }
        mut sc = sasl_scram_sha256_init(user, pass_or_tok, "", use_cb)
        let cf = sasl_scram_client_first(sc)
        let _w0 = mail_conn_write_line(c.conn, mail_cat4("AUTH ", sasl_mech_name(mech), " ", cf))
        let r0 = smtp_read_reply(c.conn, lines)
        if r0.err != 0 || r0.code != 334 { let _sr_r0 = smtp_set_reply(c, r0); return mail_err_auth() }
        let cfin = sasl_scram_client_final(sc, r0.text)
        if sc.err != 0 { return sc.err }
        let _w1 = mail_conn_write_line(c.conn, cfin)
        let r1 = smtp_read_reply(c.conn, lines)
        if r1.err != 0 { let _sr_r1 = smtp_set_reply(c, r1); return r1.err }
        if r1.code == 334 {
            if sasl_scram_verify_server_final(sc, r1.text) == 0 { return mail_err_security() }
            let _w2 = mail_conn_write_line(c.conn, "")
            let r2 = smtp_read_reply(c.conn, lines)
            let _sr_r2 = smtp_set_reply(c, r2)
            if r2.code == 235 { c.authenticated = 1; return 0 }
            return mail_err_auth()
        }
        let _sr_r1 = smtp_set_reply(c, r1)
        // RFC 5802: never accept 235 without verified server signature
        return mail_err_security()
    }
    if mech == sasl_mech_oauthbearer() {
        let tok = c.opts.oauth_token
        let ir = sasl_oauthbearer_encode(user, c.opts.host, c.opts.port, tok)
        let _w = mail_conn_write_line(c.conn, mail_cat2("AUTH OAUTHBEARER ", ir))
        let r = smtp_read_reply(c.conn, lines)
        let _sr_r = smtp_set_reply(c, r)
        if r.code == 235 { c.authenticated = 1; return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_xoauth2() {
        let tok = c.opts.oauth_token
        let ir = sasl_xoauth2_encode(user, tok)
        let _w = mail_conn_write_line(c.conn, mail_cat2("AUTH XOAUTH2 ", ir))
        let r = smtp_read_reply(c.conn, lines)
        let _sr_r = smtp_set_reply(c, r)
        if r.code == 235 { c.authenticated = 1; return 0 }
        return mail_err_auth()
    }
    if mech == sasl_mech_external() {
        let ir = sasl_external_encode(user)
        let _w = mail_conn_write_line(c.conn, mail_cat2("AUTH EXTERNAL ", ir))
        let r = smtp_read_reply(c.conn, lines)
        let _sr_r = smtp_set_reply(c, r)
        if r.code == 235 { c.authenticated = 1; return 0 }
        return mail_err_auth()
    }
    return mail_err_unsupported()
}

fn smtp_client_err(err: int) -> SmtpClient {
    return SmtpClient {
        conn: mail_conn_empty(err),
        caps: 0,
        auth_mechs: "",
        max_size: 0,
        opts: smtp_options_default("", 0),
        tls_active: 0,
        authenticated: 0,
        last_reply: SmtpReply { code: 0, enh_class: 0, enh_subject: 0, enh_detail: 0, text: "", lines_count: 0, err: err },
        err: err,
    }
}

pub fn smtp_connect(mut opts: SmtpOptions) -> SmtpClient {
    mut empty_r = SmtpReply { code: 0, enh_class: 0, enh_subject: 0, enh_detail: 0, text: "", lines_count: 0, err: 0 }
    mut conn = mail_conn_dial(opts.host, opts.port, opts.timeout_ms)
    if conn.err != 0 {
        return smtp_client_err(conn.err)
    }
    if len(opts.client_cert_pem) > 0 {
        let _rc = mail_conn_set_client_cert_pem(conn, opts.client_cert_pem, opts.client_key_pem)
    }
    if len(opts.pin_sha256) > 0 {
        mail_conn_set_pin_sha256(conn, opts.pin_sha256)
    }
    mut tls_on = 0
    if opts.tls_mode == mail_tls_implicit() {
        let trc = mail_conn_starttls(conn, opts.verify_mode, opts.ca_pem_or_path, opts.ca_is_mem, opts.host)
        if trc != 0 {
            mail_conn_close(conn)
            return smtp_client_err(trc)
        }
        tls_on = 1
    }
    mut c = SmtpClient { conn: conn, caps: 0, auth_mechs: "", max_size: 0, opts: opts, tls_active: tls_on, authenticated: 0, last_reply: empty_r, err: 0 }

    // 1. Read 220 greeting
    mut gl = mail_str_list_new(4)
    let gr = smtp_read_reply(c.conn, gl)
    let gr_err = gr.err
    let gr_code = gr.code
    let _sr_gr = smtp_set_reply(c, gr)
    if gr_err != 0 || gr_code != 220 {
        c.err = gr_err
        if c.err == 0 { c.err = mail_err_proto() }
        mail_conn_close(c.conn)
        return c
    }

    // 2. EHLO / LHLO
    let er = smtp_do_ehlo(c)
    if er != 0 { c.err = er; mail_conn_close(c.conn); return c }

    // 3. STARTTLS (RFC 3207)
    if c.opts.tls_mode == mail_tls_starttls() {
        if (c.caps & smtp_cap_starttls()) == 0 {
            c.err = mail_err_tls()
            mail_conn_close(c.conn)
            return c
        }
        let _ws = mail_conn_write_line(c.conn, "STARTTLS")
        mut sl = mail_str_list_new(4)
        let sr = smtp_read_reply(c.conn, sl)
        let sr_err = sr.err
        let sr_code = sr.code
        let _sr_sr = smtp_set_reply(c, sr)
        if sr_err != 0 || sr_code != 220 {
            c.err = mail_err_tls()
            mail_conn_close(c.conn)
            return c
        }
        // RFC 3207 §4.2 pre-TLS buffer injection defense inside mail_conn_starttls
        let trc = mail_conn_starttls(c.conn, c.opts.verify_mode, c.opts.ca_pem_or_path, c.opts.ca_is_mem, c.opts.host)
        if trc != 0 {
            c.err = trc
            mail_conn_close(c.conn)
            return c
        }
        c.tls_active = 1
        let er2 = smtp_do_ehlo(c)
        if er2 != 0 { c.err = er2; mail_conn_close(c.conn); return c }
    }

    // 4. Optional AUTH (RFC 4954)
    if len(c.opts.username) > 0 || len(c.opts.oauth_token) > 0 || c.opts.auth_mech == sasl_mech_external() {
        let arc = smtp_auth(c, c.opts.auth_mech, c.opts.username, c.opts.password)
        if arc != 0 {
            c.err = arc
            mail_conn_close(c.conn)
            return c
        }
    }
    return c
}

struct SmtpSendOptions {
    uses_8bit: int,
    uses_smtputf8: int,
    dsn_ret: str,    // "" | "FULL" | "HDRS"
    dsn_envid: str,
    dsn_notify: str, // "" | "SUCCESS,FAILURE,DELAY" | "NEVER"
    dsn_orcpt: str,  // "" | original recipient address for ORCPT=rfc822;...
    require_tls: int,
    mt_priority: int, // -9..9 (0 = omit)
    deliverby_sec: int,
    bdat_chunk_size: int,
}

pub fn smtp_send_options_default() -> SmtpSendOptions {
    return SmtpSendOptions {
        uses_8bit: 0, uses_smtputf8: 0,
        dsn_ret: "", dsn_envid: "", dsn_notify: "", dsn_orcpt: "",
        require_tls: 0, mt_priority: 0, deliverby_sec: 0,
        bdat_chunk_size: 16384,
    }
}

struct SmtpSendResult {
    ok: int,
    err: int,
    code: int,
    used_bdat: int,
    used_pipelining: int,
    rcpt_codes: i64_buf, // per-recipient LMTP/SMTP status code
    rcpt_count: int,
}

fn smtp_fail_result(err: int, code: int) -> SmtpSendResult {
    return SmtpSendResult { ok: 0, err: err, code: code, used_bdat: 0, used_pipelining: 0, rcpt_codes: i64_buf(4), rcpt_count: 0 }
}

fn smtp_env_addr_unsafe(addr: str) -> int {
    let n = len(addr)
    if n == 0 { return 0 }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, addr)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c < 33 || c == 127 || c == 62 { return 1 }
        i += 1
    }
    return 0
}

pub fn smtp_send_raw(
    mut c: SmtpClient,
    mail_from: str,
    rcpts: MailStrList,
    mut raw_msg: u8_buf, off: int, n: int,
    sopts: SmtpSendOptions
) -> SmtpSendResult {
    if smtp_env_addr_unsafe(mail_from) != 0 { return smtp_fail_result(mail_err_injection(), 0) }
    if mail_has_ctl(sopts.dsn_ret) != 0 || mail_has_ctl(sopts.dsn_envid) != 0 || mail_has_ctl(sopts.dsn_notify) != 0 || mail_has_ctl(sopts.dsn_orcpt) != 0 {
        return smtp_fail_result(mail_err_injection(), 0)
    }
    if (sopts.require_tls != 0 || c.opts.require_tls != 0) && (c.conn.tls <= 0 || (c.caps & smtp_cap_requiretls()) == 0) {
        return smtp_fail_result(mail_err_security(), 0)
    }
    if rcpts.count <= 0 { return smtp_fail_result(mail_err_syntax(), 0) }
    if c.max_size > 0 && n > c.max_size { return smtp_fail_result(mail_err_size(), 552) }
    mut ri = 0
    while ri < rcpts.count {
        if smtp_env_addr_unsafe(mail_str_list_get(rcpts, ri)) != 0 {
            return smtp_fail_result(mail_err_injection(), 0)
        }
        ri += 1
    }

    // Build MAIL FROM command with ESMTP extensions
    mut mf = mail_buf_new(256)
    mail_buf_push_str(mf, "MAIL FROM:<"); mail_buf_push_str(mf, mail_from); mail_buf_push(mf, 62)
    if (c.caps & smtp_cap_size()) != 0 {
        mail_buf_push_str(mf, " SIZE="); mail_buf_push_int(mf, n)
    }
    if sopts.uses_8bit != 0 && (c.caps & smtp_cap_8bitmime()) != 0 {
        mail_buf_push_str(mf, " BODY=8BITMIME")
    }
    if sopts.uses_smtputf8 != 0 && (c.caps & smtp_cap_smtputf8()) != 0 {
        mail_buf_push_str(mf, " SMTPUTF8")
    }
    if (c.caps & smtp_cap_dsn()) != 0 {
        if len(sopts.dsn_ret) > 0 { mail_buf_push_str(mf, " RET="); mail_buf_push_str(mf, sopts.dsn_ret) }
        if len(sopts.dsn_envid) > 0 { mail_buf_push_str(mf, " ENVID="); mail_buf_push_str(mf, sopts.dsn_envid) }
    }
    if (sopts.require_tls != 0 || c.opts.require_tls != 0) && (c.caps & smtp_cap_requiretls()) != 0 {
        mail_buf_push_str(mf, " REQUIRETLS")
    }
    if sopts.mt_priority != 0 && (c.caps & smtp_cap_mt_priority()) != 0 {
        mail_buf_push_str(mf, " MT-PRIORITY="); mail_buf_push_int(mf, sopts.mt_priority)
    }
    if sopts.deliverby_sec > 0 && (c.caps & smtp_cap_deliverby()) != 0 {
        mail_buf_push_str(mf, " BY="); mail_buf_push_int(mf, sopts.deliverby_sec); mail_buf_push_str(mf, ";R")
    }

    let use_pipe = (c.opts.use_pipelining != 0 && (c.caps & smtp_cap_pipelining()) != 0)
    let use_bdat = (c.opts.use_chunking != 0 && (c.caps & smtp_cap_chunking()) != 0)
    mut rcpt_codes = i64_buf(rcpts.count + 4)
    mut rcpt_n = rcpts.count
    mut accepted_n = 0

    if use_pipe {
        // RFC 2920 PIPELINING: batch MAIL FROM + all RCPT TO in a single write
        mut pipe_buf = mail_buf_new(512 + rcpts.count * 80)
        mail_buf_push_str(pipe_buf, mail_buf_to_str(mf)); mail_buf_push_crlf(pipe_buf)
        ri = 0
        while ri < rcpts.count {
            mail_buf_push_str(pipe_buf, "RCPT TO:<")
            mail_buf_push_str(pipe_buf, mail_str_list_get(rcpts, ri))
            mail_buf_push(pipe_buf, 62)
            if (c.caps & smtp_cap_dsn()) != 0 && len(sopts.dsn_notify) > 0 {
                mail_buf_push_str(pipe_buf, " NOTIFY="); mail_buf_push_str(pipe_buf, sopts.dsn_notify)
            }
            if (c.caps & smtp_cap_dsn()) != 0 && len(sopts.dsn_orcpt) > 0 {
                mail_buf_push_str(pipe_buf, " ORCPT=rfc822;"); mail_buf_push_str(pipe_buf, sopts.dsn_orcpt)
            }
            mail_buf_push_crlf(pipe_buf)
            ri += 1
        }
        let _wp = mail_conn_write_all(c.conn, pipe_buf.data, 0, pipe_buf.len)
        mut ltmp = mail_str_list_new(4)
        let rm = smtp_read_reply(c.conn, ltmp)
        let _sr_rm = smtp_set_reply(c, rm)
        if rm.err != 0 || rm.code != 250 { return smtp_fail_result(mail_err_server(), rm.code) }
        ri = 0
        while ri < rcpts.count {
            let rr = smtp_read_reply(c.conn, ltmp)
            rcpt_codes[ri] = rr.code
            if rr.err == 0 && (rr.code == 250 || rr.code == 251) { accepted_n += 1 }
            ri += 1
        }
    } else {
        let _wm = mail_conn_write_line(c.conn, mail_buf_to_str(mf))
        mut ltmp = mail_str_list_new(4)
        let rm = smtp_read_reply(c.conn, ltmp)
        let _sr_rm = smtp_set_reply(c, rm)
        if rm.err != 0 || rm.code != 250 { return smtp_fail_result(mail_err_server(), rm.code) }
        ri = 0
        while ri < rcpts.count {
            mut rc = mail_buf_new(128)
            mail_buf_push_str(rc, "RCPT TO:<")
            mail_buf_push_str(rc, mail_str_list_get(rcpts, ri))
            mail_buf_push(rc, 62)
            if (c.caps & smtp_cap_dsn()) != 0 && len(sopts.dsn_notify) > 0 {
                mail_buf_push_str(rc, " NOTIFY="); mail_buf_push_str(rc, sopts.dsn_notify)
            }
            if (c.caps & smtp_cap_dsn()) != 0 && len(sopts.dsn_orcpt) > 0 {
                mail_buf_push_str(rc, " ORCPT=rfc822;"); mail_buf_push_str(rc, sopts.dsn_orcpt)
            }
            let _wr = mail_conn_write_line(c.conn, mail_buf_to_str(rc))
            let rr = smtp_read_reply(c.conn, ltmp)
            rcpt_codes[ri] = rr.code
            if rr.err == 0 && (rr.code == 250 || rr.code == 251) { accepted_n += 1 }
            ri += 1
        }
    }

    if accepted_n <= 0 {
        mut ec = i64_buf(rcpt_n + 1)
        mut ei = 0
        while ei < rcpt_n { ec[ei] = rcpt_codes[ei]; ei += 1 }
        return SmtpSendResult { ok: 0, err: mail_err_server(), code: ec[0], used_bdat: 0, used_pipelining: 0, rcpt_codes: ec, rcpt_count: rcpt_n }
    }

    mut used_bdat_i = 0
    mut used_pipe_i = 0
    if use_pipe { used_pipe_i = 1 }
    mut ltmp = mail_str_list_new(4)

    if use_bdat {
        // RFC 3030 CHUNKING: BDAT <size> [LAST] (no dot-stuffing!)
        used_bdat_i = 1
        mut csz = sopts.bdat_chunk_size
        if csz < 512 { csz = 16384 }
        mut pos = 0
        while pos < n || (n == 0 && pos == 0) {
            mut take = n - pos
            if take > csz { take = csz }
            mut is_last = 0
            if pos + take >= n { is_last = 1 }
            mut hdr = mail_buf_new(64)
            mail_buf_push_str(hdr, "BDAT ")
            mail_buf_push_int(hdr, take)
            if is_last != 0 { mail_buf_push_str(hdr, " LAST") }
            mail_buf_push_crlf(hdr)
            let _wh = mail_conn_write_all(c.conn, hdr.data, 0, hdr.len)
            if take > 0 {
                let _wb = mail_conn_write_all(c.conn, raw_msg, off + pos, take)
            }
            if is_last == 0 {
                let rb = smtp_read_reply(c.conn, ltmp)
                if rb.err != 0 || rb.code != 250 { return smtp_fail_result(mail_err_server(), rb.code) }
            }
            pos += take
            if n == 0 { break }
        }
    } else {
        let _wd = mail_conn_write_line(c.conn, "DATA")
        let rd = smtp_read_reply(c.conn, ltmp)
        let _sr_rd = smtp_set_reply(c, rd)
        if rd.err != 0 || rd.code != 354 { return smtp_fail_result(mail_err_server(), rd.code) }
        mut stuffed = mail_buf_new(n + n / 32 + 64)
        let _ds = mail_dot_stuff(raw_msg, off, n, 1, stuffed)
        let _wb = mail_conn_write_all(c.conn, stuffed.data, 0, stuffed.len)
    }

    // RFC 2033 LMTP: server sends one reply per accepted recipient
    mut final_code = 250
    mut any_ok = 0
    if c.opts.lmtp != 0 {
        ri = 0
        while ri < rcpts.count {
            if rcpt_codes[ri] == 250 || rcpt_codes[ri] == 251 {
                let lr = smtp_read_reply(c.conn, ltmp)
                rcpt_codes[ri] = lr.code
                final_code = lr.code
                if lr.err == 0 && lr.code == 250 { any_ok = 1 }
            }
            ri += 1
        }
    } else {
        let fr = smtp_read_reply(c.conn, ltmp)
        let _sr_fr = smtp_set_reply(c, fr)
        final_code = fr.code
        if fr.err == 0 && fr.code == 250 { any_ok = 1 }
    }

    mut err_out = 0
    if any_ok == 0 { err_out = mail_err_server() }
    return SmtpSendResult {
        ok: any_ok, err: err_out, code: final_code,
        used_bdat: used_bdat_i, used_pipelining: used_pipe_i,
        rcpt_codes: rcpt_codes, rcpt_count: rcpts.count,
    }
}

pub fn smtp_send(mut c: SmtpClient, mut msg: MailBuilt) -> SmtpSendResult {
    if msg.err != 0 { return smtp_fail_result(msg.err, 0) }
    mut sopts = smtp_send_options_default()
    sopts.uses_8bit = msg.uses_8bit
    sopts.uses_smtputf8 = msg.uses_smtputf8
    return smtp_send_raw(c, msg.from_addr, msg.envelope_rcpts, msg.raw.data, 0, msg.raw.len, sopts)
}

pub fn smtp_rset(mut c: SmtpClient) -> int {
    let _w = mail_conn_write_line(c.conn, "RSET")
    mut l = mail_str_list_new(2)
    let r = smtp_read_reply(c.conn, l)
    let _sr_r = smtp_set_reply(c, r)
    if r.err == 0 && r.code == 250 { return 0 }
    return mail_err_server()
}

pub fn smtp_noop(mut c: SmtpClient) -> int {
    let _w = mail_conn_write_line(c.conn, "NOOP")
    mut l = mail_str_list_new(2)
    let r = smtp_read_reply(c.conn, l)
    let _sr_r = smtp_set_reply(c, r)
    if r.err == 0 && r.code == 250 { return 0 }
    return mail_err_server()
}

pub fn smtp_vrfy(mut c: SmtpClient, target: str) -> SmtpReply {
    if mail_has_ctl(target) != 0 {
        return SmtpReply { code: 0, enh_class: 0, enh_subject: 0, enh_detail: 0, text: "", lines_count: 0, err: mail_err_injection() }
    }
    let _w = mail_conn_write_line(c.conn, mail_cat2("VRFY ", target))
    mut l = mail_str_list_new(2)
    mut r = smtp_read_reply(c.conn, l)
    let _sr_r = smtp_set_reply(c, r)
    return r
}

pub fn smtp_expn(mut c: SmtpClient, list_name: str) -> MailStrList {
    if mail_has_ctl(list_name) != 0 { return mail_str_list_new(1) }
    mut out = mail_str_list_new(8)
    let _w = mail_conn_write_line(c.conn, mail_cat2("EXPN ", list_name))
    mut r = smtp_read_reply(c.conn, out)
    let _sr_r = smtp_set_reply(c, r)
    if r.err != 0 || r.code != 250 { return mail_str_list_new(1) }
    return out
}

pub fn smtp_help(mut c: SmtpClient, topic: str) -> SmtpReply {
    mut cmd = "HELP"
    if len(topic) > 0 { cmd = mail_cat2("HELP ", topic) }
    let _w = mail_conn_write_line(c.conn, cmd)
    mut l = mail_str_list_new(8)
    mut r = smtp_read_reply(c.conn, l)
    let _sr_r = smtp_set_reply(c, r)
    return r
}

pub fn smtp_quit(mut c: SmtpClient) -> int {
    let _w = mail_conn_write_line(c.conn, "QUIT")
    mut l = mail_str_list_new(2)
    let _r = smtp_read_reply(c.conn, l)
    mail_conn_close(c.conn)
    return 0
}

// ---------------------------------------------------------------------------
// Reusable Pure-Rush ESMTP / LMTP Server (with STARTTLS, AUTH, PIPELINING, BDAT, LMTP)
// ---------------------------------------------------------------------------
struct SmtpServerStore {
    msgs: MailStrList,
    froms: MailStrList,
    rcpts: MailStrList,
    auth_users: MailStrList,
    flags: i64_buf, // [0]=tls_used, [1]=bdat_used, [2]=smtputf8_used, [3]=lmtp_used
    last_raw: MailBuf,
}

pub fn smtp_server_store_new() -> Mutex<SmtpServerStore> {
    return mutex(SmtpServerStore {
        msgs: mail_str_list_new(8),
        froms: mail_str_list_new(8),
        rcpts: mail_str_list_new(16),
        auth_users: mail_str_list_new(8),
        flags: i64_buf(8),
        last_raw: mail_buf_new(512),
    })
}

fn smtp_store_record(
    mut st: SmtpServerStore,
    body_s: str,
    cur_from: str,
    cur_rcpts: MailStrList,
    auth_user: str,
    cur_body: MailBuf,
    flags4: i64_buf
) -> int {
    mail_str_list_push(st.msgs, body_s)
    mail_str_list_push(st.froms, cur_from)
    mut ri = 0
    while ri < cur_rcpts.count {
        mail_str_list_push(st.rcpts, mail_str_list_get(cur_rcpts, ri))
        ri += 1
    }
    mail_str_list_push(st.auth_users, auth_user)
    st.flags[0] = flags4[0]
    st.flags[1] = flags4[1]
    st.flags[2] = flags4[2]
    st.flags[3] = flags4[3]
    mail_buf_clear(st.last_raw)
    mail_buf_push_slice(st.last_raw, cur_body.data, 0, cur_body.len)
    return 0
}

fn smtp_srv_send_ehlo(mut conn: MailConn, tls_on: int, has_tls_ctx: int, lmtp: int, max_size: int) {
    mut b = mail_buf_new(512)
    mail_buf_push_str(b, "250-rush.local Hello"); mail_buf_push_crlf(b)
    mail_buf_push_str(b, "250-SIZE "); mail_buf_push_int(b, max_size); mail_buf_push_crlf(b)
    mail_buf_push_str(b, "250-8BITMIME"); mail_buf_push_crlf(b)
    mail_buf_push_str(b, "250-SMTPUTF8"); mail_buf_push_crlf(b)
    mail_buf_push_str(b, "250-PIPELINING"); mail_buf_push_crlf(b)
    mail_buf_push_str(b, "250-CHUNKING"); mail_buf_push_crlf(b)
    mail_buf_push_str(b, "250-DSN"); mail_buf_push_crlf(b)
    mail_buf_push_str(b, "250-ENHANCEDSTATUSCODES"); mail_buf_push_crlf(b)
    mail_buf_push_str(b, "250-REQUIRETLS"); mail_buf_push_crlf(b)
    if tls_on == 0 && has_tls_ctx != 0 {
        mail_buf_push_str(b, "250-STARTTLS"); mail_buf_push_crlf(b)
    }
    if lmtp == 0 {
        mail_buf_push_str(b, "250-AUTH PLAIN LOGIN CRAM-MD5 SCRAM-SHA-256-PLUS SCRAM-SHA-256 OAUTHBEARER XOAUTH2 EXTERNAL"); mail_buf_push_crlf(b)
    }
    mail_buf_push_str(b, "250 VRFY"); mail_buf_push_crlf(b)
    let _w = mail_conn_write_all(conn, b.data, 0, b.len)
    return 0
}

fn smtp_srv_extract_addr(arg: str) -> str {
    let n = len(arg)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, arg) }
    let lt = u8_find_byte(b, 0, n, 60)
    if lt >= 0 {
        let gt = u8_find_byte(b, lt + 1, n, 62)
        if gt > lt { return str_from_u8(b, lt + 1, gt - (lt + 1)) }
    }
    return mail_str_trim(arg)
}

fn smtp_srv_handle_auth(mut conn: MailConn, mut line: MailBuf, ln: int, upper: str) -> str {
    mut auth_user = ""
    if mail_str_starts_ci(upper, "AUTH PLAIN ") != 0 {
        mut db = mail_buf_new(256)
        let _d = mail_b64_decode_str(str_from_u8(line.data, 11, ln - 11), db)
        let z1 = u8_find_byte(db.data, 0, db.len, 0)
        if z1 >= 0 {
            let z2 = u8_find_byte(db.data, z1 + 1, db.len, 0)
            if z2 > z1 { auth_user = str_from_u8(db.data, z1 + 1, z2 - (z1 + 1)) }
        }
        let _w = mail_conn_write_line(conn, "235 2.7.0 Authentication successful")
        return auth_user
    }
    if mail_str_starts_ci(upper, "AUTH EXTERNAL") != 0 {
        let _w = mail_conn_write_line(conn, "235 2.7.0 External auth OK")
        return "mtls-client"
    }
    if mail_str_starts_ci(upper, "AUTH OAUTHBEARER") != 0 || mail_str_starts_ci(upper, "AUTH XOAUTH2") != 0 {
        let _w = mail_conn_write_line(conn, "235 2.7.0 OAuth OK")
        return "oauth-user"
    }
    if mail_str_starts_ci(upper, "AUTH CRAM-MD5") != 0 {
        let _w0 = mail_conn_write_line(conn, mail_cat2("334 ", mail_b64_encode_str("<1234@rush.local>")))
        mail_buf_clear(line)
        let _l1 = mail_conn_read_line(conn, line, 1024)
        let _w1 = mail_conn_write_line(conn, "235 2.7.0 CRAM-MD5 OK")
        return "cram-user"
    }
    if mail_str_starts_ci(upper, "AUTH SCRAM-SHA-256") != 0 {
        let sp1 = u8_find_byte(line.data, 5, ln, 32)
        if sp1 < 0 { return "" }
        mut cf_b = mail_buf_new(256)
        let _dc = mail_b64_decode_str(str_from_u8(line.data, sp1 + 1, ln - (sp1 + 1)), cf_b)
        let cf_s = mail_buf_to_str(cf_b)
        mut cfb_pos = 0
        if mail_str_starts_ci(cf_s, "n,,") != 0 { cfb_pos = 3 }
        else if mail_str_starts_ci(cf_s, "p=tls-server-end-point,,") != 0 { cfb_pos = 24 }
        let cfb = str_from_u8(cf_b.data, cfb_pos, cf_b.len - cfb_pos)
        let cnonce = sasl_scram_attr(cfb, 114)
        let snonce = mail_cat2(cnonce, "srvnonce99")
        let salt_b64 = mail_b64_encode_str("rushsalt")
        let sf = mail_cat4("r=", snonce, mail_cat2(",s=", salt_b64), ",i=4")
        let _w1 = mail_conn_write_line(conn, mail_cat2("334 ", mail_b64_encode_str(sf)))

        mail_buf_clear(line)
        let _l2 = mail_conn_read_line(conn, line, 1024)
        mut cfin_b = mail_buf_new(512)
        let _df = mail_b64_decode_str(mail_buf_to_str(line), cfin_b)
        let cfin = mail_buf_to_str(cfin_b)
        let p_pos = u8_find(cfin_b.data, 0, cfin_b.len, ",p=")
        mut cf_wo = cfin
        if p_pos > 0 { cf_wo = str_from_u8(cfin_b.data, 0, p_pos) }
        mut auth_msg = mail_buf_new(512)
        mail_buf_push_str(auth_msg, cfb); mail_buf_push(auth_msg, 44)
        mail_buf_push_str(auth_msg, sf); mail_buf_push(auth_msg, 44)
        mail_buf_push_str(auth_msg, cf_wo)
        mut pw_b = u8_buf(6); let _wpw = u8_write_str(pw_b, 0, "secret")
        mut salt_b = u8_buf(8); let _ws = u8_write_str(salt_b, 0, "rushsalt")
        mut salted = u8_buf(32)
        let _pk = pbkdf2_hmac_sha256_bytes(pw_b, salt_b, 4, salted, 32)
        mut sk_lbl = mail_str_to_buf("Server Key")
        mut sk = u8_buf(32)
        let _rk = hmac_sha256_bytes(salted, 0, 32, sk_lbl.data, 0, sk_lbl.len, sk, 0)
        mut ssig = u8_buf(32)
        let _rs = hmac_sha256_bytes(sk, 0, 32, auth_msg.data, 0, auth_msg.len, ssig, 0)
        let sfin = mail_cat2("v=", mail_b64_encode(ssig, 0, 32))
        buf_fill(pw_b, 0)
        buf_fill(salt_b, 0)
        buf_fill(salted, 0)
        buf_fill(sk, 0)
        buf_fill(ssig, 0)
        let _w2 = mail_conn_write_line(conn, mail_cat2("334 ", mail_b64_encode_str(sfin)))
        mail_buf_clear(line)
        let _l3 = mail_conn_read_line(conn, line, 64)
        let _w3 = mail_conn_write_line(conn, "235 2.7.0 SCRAM OK")
        return sasl_scram_attr(cfb, 110)
    }
    let _w = mail_conn_write_line(conn, "504 Unrecognized auth")
    return ""
}

// Handles one SMTP or LMTP client session.
// server_tls_ctx: >0 enables STARTTLS (or implicit TLS if implicit_tls != 0).
// reject_rcpt_sub: optional substring of recipient address to reject with 550 in LMTP partial-delivery testing.
pub fn smtp_server_handle_conn(
    fd: int,
    server_tls_ctx: int,
    implicit_tls: int,
    lmtp: int,
    reject_rcpt_sub: str,
    store: Mutex<SmtpServerStore>
) -> int {
    mut conn = mail_conn_from_fd(fd, "127.0.0.1", 0, 5000)
    mut tls_on = 0
    if implicit_tls != 0 && server_tls_ctx > 0 {
        if mail_conn_accept_tls(conn, server_tls_ctx) != 0 {
            mail_conn_close(conn)
            return -1
        }
        tls_on = 1
    }
    let _wg = mail_conn_write_line(conn, "220 rush.local ESMTP ready")

    mut cur_from = ""
    mut cur_rcpts = mail_str_list_new(8)
    mut cur_body = mail_buf_new(1024)
    mut auth_user = ""
    mut used_bdat = 0
    mut used_utf8 = 0
    mut line = mail_buf_new(512)
    mut has_tls = 0
    if server_tls_ctx > 0 { has_tls = 1 }

    while 1 {
        mail_buf_clear(line)
        let ln = mail_conn_read_line(conn, line, 8192)
        if ln < 0 { break }
        let cmd_line = mail_buf_to_str(line)
        let upper = mail_str_upper(cmd_line)

        if mail_str_starts_ci(upper, "EHLO") != 0 || mail_str_starts_ci(upper, "LHLO") != 0 {
            smtp_srv_send_ehlo(conn, tls_on, has_tls, lmtp, 10485760)
        } else if mail_str_starts_ci(upper, "HELO") != 0 {
            let _w = mail_conn_write_line(conn, "250 rush.local")
        } else if mail_str_eq(upper, "STARTTLS") != 0 {
            if server_tls_ctx <= 0 || tls_on != 0 {
                let _w = mail_conn_write_line(conn, "454 TLS not available")
            } else {
                let _w = mail_conn_write_line(conn, "220 2.0.0 Ready to start TLS")
                if mail_conn_accept_tls(conn, server_tls_ctx) != 0 { break }
                tls_on = 1
                cur_from = ""
                cur_rcpts = mail_str_list_new(8)
                mail_buf_clear(cur_body)
                auth_user = ""
                used_bdat = 0
                used_utf8 = 0
            }
        } else if mail_str_starts_ci(upper, "AUTH ") != 0 {
            auth_user = smtp_srv_handle_auth(conn, line, ln, upper)
        } else if mail_str_starts_ci(upper, "MAIL FROM:") != 0 {
            cur_from = smtp_srv_extract_addr(str_from_u8(line.data, 10, ln - 10))
            if mail_str_contains_ci(upper, "SMTPUTF8") != 0 { used_utf8 = 1 }
            cur_rcpts = mail_str_list_new(8)
            mail_buf_clear(cur_body)
            let _w = mail_conn_write_line(conn, "250 2.1.0 OK")
        } else if mail_str_starts_ci(upper, "RCPT TO:") != 0 {
            let ra = smtp_srv_extract_addr(str_from_u8(line.data, 8, ln - 8))
            mail_str_list_push(cur_rcpts, ra)
            let _w = mail_conn_write_line(conn, "250 2.1.5 OK")
        } else if mail_str_eq(upper, "DATA") != 0 {
            let _w = mail_conn_write_line(conn, "354 End data with <CR><LF>.<CR><LF>")
            mut raw_data = mail_buf_new(2048)
            mut data_too_big = 0
            while 1 {
                mail_buf_clear(line)
                let dl = mail_conn_read_line(conn, line, 65536)
                if dl < 0 { break }
                if dl == 1 && (line.data[0] & 255) == 46 { break }
                if raw_data.len + dl + 2 > 10485760 {
                    data_too_big = 1
                } else {
                    if dl > 0 { mail_buf_push_slice(raw_data, line.data, 0, dl) }
                    mail_buf_push_crlf(raw_data)
                }
            }
            if data_too_big != 0 {
                mail_buf_clear(cur_body)
                let _wd = mail_conn_write_line(conn, "552 5.3.4 Message size exceeds fixed limit")
                continue
            }
            let _du = mail_dot_unstuff(raw_data.data, 0, raw_data.len, cur_body)
            let body_s = mail_buf_to_str(cur_body)
            mut f4 = i64_buf(4)
            f4[0] = tls_on
            f4[1] = used_bdat
            f4[2] = used_utf8
            f4[3] = lmtp
            let _rec = store.lock(st => smtp_store_record(st, body_s, cur_from, cur_rcpts, auth_user, cur_body, f4))
            if lmtp != 0 {
                mut ri = 0
                while ri < cur_rcpts.count {
                    let ra = mail_str_list_get(cur_rcpts, ri)
                    if len(reject_rcpt_sub) > 0 && mail_str_contains_ci(ra, reject_rcpt_sub) != 0 {
                        let _wr = mail_conn_write_line(conn, "550 5.1.1 User unknown")
                    } else {
                        let _wr = mail_conn_write_line(conn, "250 2.0.0 Delivered")
                    }
                    ri += 1
                }
            } else {
                let _wd = mail_conn_write_line(conn, "250 2.0.0 Queued")
            }
        } else if mail_str_starts_ci(upper, "BDAT ") != 0 {
            used_bdat = 1
            mut sp2 = u8_find_byte(line.data, 5, ln, 32)
            mut sz_end = ln
            if sp2 >= 0 { sz_end = sp2 }
            let chunk_n = mail_parse_uint(line.data, 5, sz_end - 5)
            let is_last = mail_str_contains_ci(upper, "LAST")
            if chunk_n < 0 || cur_body.len + chunk_n > 10485760 {
                mail_buf_clear(cur_body)
                let _wd = mail_conn_write_line(conn, "552 5.3.4 Message size exceeds fixed limit")
                continue
            }
            if chunk_n > 0 {
                let _re = mail_conn_read_exact(conn, cur_body, chunk_n)
            }
            if is_last != 0 {
                let body_s = mail_buf_to_str(cur_body)
                mut f4 = i64_buf(4)
                f4[0] = tls_on; f4[1] = used_bdat; f4[2] = used_utf8; f4[3] = lmtp
                let _rec = store.lock(st => smtp_store_record(st, body_s, cur_from, cur_rcpts, auth_user, cur_body, f4))
                if lmtp != 0 {
                    mut ri = 0
                    while ri < cur_rcpts.count {
                        let _wr = mail_conn_write_line(conn, "250 2.0.0 Delivered")
                        ri += 1
                    }
                } else {
                    let _wd = mail_conn_write_line(conn, "250 2.0.0 BDAT accepted")
                }
            } else {
                let _wd = mail_conn_write_line(conn, "250 2.5.0 Chunk OK")
            }
        } else if mail_str_eq(upper, "RSET") != 0 {
            cur_from = ""; cur_rcpts = mail_str_list_new(8); mail_buf_clear(cur_body)
            let _w = mail_conn_write_line(conn, "250 2.0.0 Reset OK")
        } else if mail_str_eq(upper, "NOOP") != 0 {
            let _w = mail_conn_write_line(conn, "250 2.0.0 OK")
        } else if mail_str_starts_ci(upper, "VRFY") != 0 {
            let _w = mail_conn_write_line(conn, "252 Cannot VRFY user")
        } else if mail_str_starts_ci(upper, "EXPN") != 0 {
            let _w1 = mail_conn_write_line(conn, "250-alice@rush.local")
            let _w2 = mail_conn_write_line(conn, "250 bob@rush.local")
        } else if mail_str_starts_ci(upper, "HELP") != 0 {
            let _w = mail_conn_write_line(conn, "214 Rush ESMTP server ready")
        } else if mail_str_eq(upper, "QUIT") != 0 {
            let _w = mail_conn_write_line(conn, "221 2.0.0 Bye")
            break
        } else {
            let _w = mail_conn_write_line(conn, "500 Command unrecognized")
        }
    }
    mail_conn_close(conn)
    return 0
}
