// mail/message — High-Level RFC 5322/MIME Message Builder & Parser, DSN (RFC 3464), MDN (RFC 8098), iCalendar & mbox (RFC 4155).

struct MailBuilder {
    from_name: str,
    from_addr: str,
    sender: str,
    reply_to: str,
    to_list: MailAddrList,
    cc_list: MailAddrList,
    bcc_list: MailAddrList,
    subject: str,
    date_str: str,
    message_id: str,
    in_reply_to: str,
    references: str,
    extra_headers: MailHeaders,
    text_body: str,
    html_body: str,
    ical_body: str,
    ical_method: str,
    inlines_pool: MailBuf,
    // stride 8: fn_o, fn_l, mt_o, mt_l, cid_o, cid_l, d_o, d_l
    inlines_sp: i64_buf,
    inlines_n: int,
    atts_pool: MailBuf,
    atts_sp: i64_buf,
    atts_n: int,
    allow_8bit: int,
    smtputf8: int,
    domain: str,
    err: int,
}

struct MailBuilt {
    raw: MailBuf,
    from_addr: str,
    envelope_rcpts: MailStrList,
    message_id: str,
    uses_8bit: int,
    uses_smtputf8: int,
    err: int,
}

pub fn mail_builder_new() -> MailBuilder {
    return MailBuilder {
        from_name: "",
        from_addr: "",
        sender: "",
        reply_to: "",
        to_list: mail_addr_list_new(4),
        cc_list: mail_addr_list_new(4),
        bcc_list: mail_addr_list_new(4),
        subject: "",
        date_str: "",
        message_id: "",
        in_reply_to: "",
        references: "",
        extra_headers: mail_headers_new(),
        text_body: "",
        html_body: "",
        ical_body: "",
        ical_method: "REQUEST",
        inlines_pool: mail_buf_new(256),
        inlines_sp: i64_buf(16 * 8),
        inlines_n: 0,
        atts_pool: mail_buf_new(256),
        atts_sp: i64_buf(32 * 8),
        atts_n: 0,
        allow_8bit: 0,
        smtputf8: 0,
        domain: "localhost",
        err: 0,
    }
}

pub fn mail_set_from(mut b: MailBuilder, name: str, addr: str) -> int {
    if mail_has_crlf(name) != 0 || mail_has_crlf(addr) != 0 { b.err = mail_err_injection(); return b.err }
    b.from_name = name
    b.from_addr = addr
    let parsed = mail_parse_addr(addr)
    if parsed.valid != 0 && len(parsed.domain) > 0 { b.domain = parsed.domain }
    return 0
}

pub fn mail_add_to(mut b: MailBuilder, name: str, addr: str) -> int {
    if mail_has_crlf(name) != 0 || mail_has_crlf(addr) != 0 { b.err = mail_err_injection(); return b.err }
    mail_addr_list_push(b.to_list, MailAddress { name: name, local: "", domain: "", addr: addr, group: "", valid: 1 })
    return 0
}

pub fn mail_add_cc(mut b: MailBuilder, name: str, addr: str) -> int {
    if mail_has_crlf(name) != 0 || mail_has_crlf(addr) != 0 { b.err = mail_err_injection(); return b.err }
    mail_addr_list_push(b.cc_list, MailAddress { name: name, local: "", domain: "", addr: addr, group: "", valid: 1 })
    return 0
}

pub fn mail_add_bcc(mut b: MailBuilder, name: str, addr: str) -> int {
    if mail_has_crlf(name) != 0 || mail_has_crlf(addr) != 0 { b.err = mail_err_injection(); return b.err }
    mail_addr_list_push(b.bcc_list, MailAddress { name: name, local: "", domain: "", addr: addr, group: "", valid: 1 })
    return 0
}

pub fn mail_set_reply_to(mut b: MailBuilder, name: str, addr: str) -> int {
    if mail_has_crlf(name) != 0 || mail_has_crlf(addr) != 0 { b.err = mail_err_injection(); return b.err }
    b.reply_to = mail_format_addr(name, addr)
    return 0
}

pub fn mail_set_subject(mut b: MailBuilder, subject: str) -> int {
    if mail_has_crlf(subject) != 0 { b.err = mail_err_injection(); return b.err }
    b.subject = subject
    return 0
}

pub fn mail_set_date(mut b: MailBuilder, unix_secs: int, offset_sec: int) {
    b.date_str = mail_date_format(unix_secs, offset_sec)
    return 0
}

pub fn mail_set_date_now(mut b: MailBuilder) {
    let now_s = io_now_ms() / 1000
    b.date_str = mail_date_format(now_s, 0)
    return 0
}

pub fn mail_set_message_id(mut b: MailBuilder, msg_id: str) -> int {
    if mail_has_crlf(msg_id) != 0 { b.err = mail_err_injection(); return b.err }
    b.message_id = msg_id
    return 0
}

pub fn mail_set_reply_headers(mut b: MailBuilder, in_reply_to: str, references: str) -> int {
    if mail_has_crlf(in_reply_to) != 0 || mail_has_crlf(references) != 0 { b.err = mail_err_injection(); return b.err }
    b.in_reply_to = in_reply_to
    b.references = references
    return 0
}

pub fn mail_add_header(mut b: MailBuilder, name: str, val: str) -> int {
    let rc = mail_headers_add(b.extra_headers, name, val)
    if rc != 0 { b.err = rc }
    return rc
}

pub fn mail_set_text(mut b: MailBuilder, text: str) {
    b.text_body = text
    return 0
}

pub fn mail_set_html(mut b: MailBuilder, html: str) {
    b.html_body = html
    return 0
}

pub fn mail_add_calendar(mut b: MailBuilder, ical_body: str, method: str) {
    b.ical_body = ical_body
    if mail_has_crlf(method) != 0 { b.err = mail_err_injection(); return b.err }
    if len(method) > 0 { b.ical_method = method }
    return 0
}

pub fn mail_set_list_unsubscribe(mut b: MailBuilder, https_url: str, mailto_url: str) -> int {
    return mail_headers_set_list_unsubscribe_one_click(b.extra_headers, https_url, mailto_url)
}

pub fn mail_set_smtputf8(mut b: MailBuilder, enable: int) {
    b.smtputf8 = enable
    return 0
}

pub fn mail_set_allow_8bit(mut b: MailBuilder, enable: int) {
    b.allow_8bit = enable
    return 0
}

pub fn mail_add_inline(mut b: MailBuilder, cid: str, filename: str, mime_type: str, data: u8_buf, off: int, n: int) {
    if b.inlines_n >= 16 { return mail_err_cap() }
    if mail_has_crlf(cid) != 0 || mail_has_crlf(filename) != 0 || mail_has_crlf(mime_type) != 0 { b.err = mail_err_injection(); return b.err }
    let base = b.inlines_n * 8
    b.inlines_sp[base] = b.inlines_pool.len
    b.inlines_sp[base + 1] = len(filename)
    mail_buf_push_str(b.inlines_pool, filename)
    b.inlines_sp[base + 2] = b.inlines_pool.len
    b.inlines_sp[base + 3] = len(mime_type)
    mail_buf_push_str(b.inlines_pool, mime_type)
    b.inlines_sp[base + 4] = b.inlines_pool.len
    b.inlines_sp[base + 5] = len(cid)
    mail_buf_push_str(b.inlines_pool, cid)
    b.inlines_sp[base + 6] = b.inlines_pool.len
    b.inlines_sp[base + 7] = n
    if n > 0 { mail_buf_push_slice(b.inlines_pool, data, off, n) }
    b.inlines_n += 1
    return 0
}

pub fn mail_add_attachment(mut b: MailBuilder, filename: str, mime_type: str, data: u8_buf, off: int, n: int) {
    if b.atts_n >= 32 { return mail_err_cap() }
    if mail_has_crlf(filename) != 0 || mail_has_crlf(mime_type) != 0 { b.err = mail_err_injection(); return b.err }
    let base = b.atts_n * 8
    b.atts_sp[base] = b.atts_pool.len
    b.atts_sp[base + 1] = len(filename)
    mail_buf_push_str(b.atts_pool, filename)
    b.atts_sp[base + 2] = b.atts_pool.len
    b.atts_sp[base + 3] = len(mime_type)
    mail_buf_push_str(b.atts_pool, mime_type)
    b.atts_sp[base + 4] = 0
    b.atts_sp[base + 5] = 0
    b.atts_sp[base + 6] = b.atts_pool.len
    b.atts_sp[base + 7] = n
    if n > 0 { mail_buf_push_slice(b.atts_pool, data, off, n) }
    b.atts_n += 1
    return 0
}

pub fn mail_add_attachment_file(mut b: MailBuilder, path: str, filename: str, mime_type: str) -> int {
    let sz = io_stat(path, 0)
    if sz < 0 { return mail_err_read() }
    let fd = io_open(path, 0)
    if fd < 0 { return mail_err_read() }
    mut buf = u8_buf(sz + 4)
    mut pos = 0
    while pos < sz {
        let got = io_read(fd, buf, pos, sz - pos)
        if got <= 0 { io_close(fd); return mail_err_read() }
        pos += got
    }
    io_close(fd)
    return mail_add_attachment(b, filename, mime_type, buf, 0, sz)
}

fn mail_emit_text_part(mut out: MailBuf, ctype: str, body: str, allow_8bit: int) -> int {
    let n = len(body)
    mut sb = u8_buf(n + 4)
    if n > 0 { let _w = u8_write_str(sb, 0, body) }
    let non_ascii = mail_has_non_ascii_buf(sb, 0, n)
    mail_buf_push_str(out, "Content-Type: ")
    mail_buf_push_str(out, ctype)
    mail_buf_push_crlf(out)
    if non_ascii == 0 {
        mail_buf_push_str(out, "Content-Transfer-Encoding: 7bit")
        mail_buf_push_crlf(out)
        mail_buf_push_crlf(out)
        if n > 0 { mail_buf_push_slice(out, sb, 0, n) }
        return 0
    }
    if allow_8bit != 0 {
        mail_buf_push_str(out, "Content-Transfer-Encoding: 8bit")
        mail_buf_push_crlf(out)
        mail_buf_push_crlf(out)
        mail_buf_push_slice(out, sb, 0, n)
        return 1
    }
    mail_buf_push_str(out, "Content-Transfer-Encoding: quoted-printable")
    mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)
    let _r = mime_qp_encode(sb, 0, n, out)
    return 0
}

fn mail_make_boundary(tag: str) -> str {
    let sg = uuid_shared_new()
    let id = uuid_shared_v7(sg)
    let codec = uuid_codec_new()
    return mail_cat4("=_rush_", tag, "_", uuid_fmt_simple_str(codec, id))
}

fn uuid_fmt_simple_str(c: UuidCodec, u: Uuid) -> str {
    mut b = u8_buf(36)
    let n = uuid_fmt_simple(c, u, b, 0)
    return str_from_u8(b, 0, n)
}

fn mail_format_addr_hdr_val(name: str, addr: str, smtputf8: int) -> str {
    if len(name) == 0 { return addr }
    if smtputf8 != 0 { return mail_format_addr(name, addr) }
    return mail_format_addr(mail_rfc2047_encode(name), addr)
}

fn mail_emit_addr_list_hdr(mut out: MailBuf, hdr_name: str, l: MailAddrList, smtputf8: int, mut rcpts: MailStrList, mut uses_utf8: i64_buf) {
    if l.count <= 0 { return 0 }
    mut val = mail_buf_new(l.count * 48)
    mut i = 0
    while i < l.count {
        let a = mail_addr_list_get(l, i)
        if i > 0 { mail_buf_push_str(val, ", ") }
        mail_buf_push_str(val, mail_format_addr_hdr_val(a.name, a.addr, smtputf8))
        mail_str_list_push(rcpts, a.addr)
        if mail_is_ascii(a.addr) == 0 { uses_utf8[0] = 1 }
        i += 1
    }
    mail_header_fold(hdr_name, mail_buf_to_str(val), 78, out)
    return 0
}

fn mail_emit_binary_part(mut out: MailBuf, pool: MailBuf, sp: i64_buf, idx: int, is_inline: int) {
    let base = idx * 8
    let fn_s = str_from_u8(pool.data, sp[base], sp[base + 1])
    let mt_s = str_from_u8(pool.data, sp[base + 2], sp[base + 3])
    let cid_s = str_from_u8(pool.data, sp[base + 4], sp[base + 5])
    let doff = sp[base + 6]
    let dlen = sp[base + 7]

    mail_buf_push_str(out, "Content-Type: ")
    if len(mt_s) > 0 { mail_buf_push_str(out, mt_s) } else { mail_buf_push_str(out, "application/octet-stream") }
    if len(fn_s) > 0 {
        mail_buf_push_str(out, "; ")
        mail_buf_push_str(out, mail_rfc2231_encode_param("name", fn_s))
    }
    mail_buf_push_crlf(out)

    mail_buf_push_str(out, "Content-Transfer-Encoding: base64")
    mail_buf_push_crlf(out)

    if is_inline != 0 {
        mail_buf_push_str(out, "Content-Disposition: inline")
        if len(fn_s) > 0 {
            mail_buf_push_str(out, "; ")
            mail_buf_push_str(out, mail_rfc2231_encode_param("filename", fn_s))
        }
        mail_buf_push_crlf(out)
        if len(cid_s) > 0 {
            mail_buf_push_str(out, "Content-ID: <")
            mail_buf_push_str(out, cid_s)
            mail_buf_push(out, 62)
            mail_buf_push_crlf(out)
        }
    } else {
        mail_buf_push_str(out, "Content-Disposition: attachment")
        if len(fn_s) > 0 {
            mail_buf_push_str(out, "; ")
            mail_buf_push_str(out, mail_rfc2231_encode_param("filename", fn_s))
        }
        mail_buf_push_crlf(out)
    }
    mail_buf_push_crlf(out)
    if dlen > 0 {
        let _r = mime_b64_encode(pool.data, doff, dlen, out)
    }
    return 0
}

fn mail_emit_alt_body(mut out: MailBuf, b: MailBuilder, mut uses_8bit: i64_buf) {
    let has_t = len(b.text_body) > 0
    let has_h = len(b.html_body) > 0
    if has_t && has_h {
        let balt = mail_make_boundary("alt")
        mail_buf_push_str(out, mail_cat2("Content-Type: multipart/alternative; boundary=", mail_qt()))
        mail_buf_push_str(out, balt)
        mail_buf_push(out, 34)
        mail_buf_push_crlf(out)
        mail_buf_push_crlf(out)
        mail_buf_push_str(out, "--")
        mail_buf_push_str(out, balt)
        mail_buf_push_crlf(out)
        if mail_emit_text_part(out, mail_cat2(mail_cat2(mail_cat2("text/plain; charset=", mail_qt()), "utf-8"), mail_qt()), b.text_body, b.allow_8bit) != 0 { uses_8bit[0] = 1 }
        mail_buf_push_crlf(out)
        mail_buf_push_str(out, "--")
        mail_buf_push_str(out, balt)
        mail_buf_push_crlf(out)
        if mail_emit_text_part(out, mail_cat2(mail_cat2(mail_cat2("text/html; charset=", mail_qt()), "utf-8"), mail_qt()), b.html_body, b.allow_8bit) != 0 { uses_8bit[0] = 1 }
        mail_buf_push_crlf(out)
        mail_buf_push_str(out, "--")
        mail_buf_push_str(out, balt)
        mail_buf_push_str(out, "--")
        mail_buf_push_crlf(out)
    } else if has_h {
        if mail_emit_text_part(out, mail_cat2(mail_cat2(mail_cat2("text/html; charset=", mail_qt()), "utf-8"), mail_qt()), b.html_body, b.allow_8bit) != 0 { uses_8bit[0] = 1 }
    } else {
        if mail_emit_text_part(out, mail_cat2(mail_cat2(mail_cat2("text/plain; charset=", mail_qt()), "utf-8"), mail_qt()), b.text_body, b.allow_8bit) != 0 { uses_8bit[0] = 1 }
    }
    return 0
}

fn mail_emit_related_body(mut out: MailBuf, b: MailBuilder, mut uses_8bit: i64_buf) {
    if b.inlines_n <= 0 {
        mail_emit_alt_body(out, b, uses_8bit)
        return 0
    }
    let brel = mail_make_boundary("rel")
    mail_buf_push_str(out, mail_cat2("Content-Type: multipart/related; boundary=", mail_qt()))
    mail_buf_push_str(out, brel)
    mail_buf_push(out, 34)
    mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, "--")
    mail_buf_push_str(out, brel)
    mail_buf_push_crlf(out)
    mail_emit_alt_body(out, b, uses_8bit)
    mail_buf_push_crlf(out)
    mut i = 0
    while i < b.inlines_n {
        mail_buf_push_str(out, "--")
        mail_buf_push_str(out, brel)
        mail_buf_push_crlf(out)
        mail_emit_binary_part(out, b.inlines_pool, b.inlines_sp, i, 1)
        i += 1
    }
    mail_buf_push_str(out, "--")
    mail_buf_push_str(out, brel)
    mail_buf_push_str(out, "--")
    mail_buf_push_crlf(out)
    return 0
}

pub fn mail_build(b: MailBuilder) -> MailBuilt {
    if b.err != 0 {
        return MailBuilt { raw: mail_buf_new(64), from_addr: b.from_addr, envelope_rcpts: mail_str_list_new(1), message_id: "", uses_8bit: 0, uses_smtputf8: 0, err: b.err }
    }
    mut rcpts = mail_str_list_new(8)
    mut out = mail_buf_new(2048)
    mut uses_utf8 = i64_buf(2)
    mut uses_8bit = i64_buf(2)
    if b.smtputf8 != 0 { uses_utf8[0] = 1 }
    if mail_is_ascii(b.from_addr) == 0 { uses_utf8[0] = 1 }

    mut msg_id = b.message_id
    if len(msg_id) == 0 { msg_id = mail_generate_message_id(b.domain) }
    mut date_s = b.date_str
    if len(date_s) == 0 { date_s = mail_date_format(io_now_ms() / 1000, 0) }

    mail_header_fold("From", mail_format_addr_hdr_val(b.from_name, b.from_addr, b.smtputf8), 78, out)
    if len(b.sender) > 0 { mail_header_fold("Sender", b.sender, 78, out) }
    if len(b.reply_to) > 0 { mail_header_fold("Reply-To", b.reply_to, 78, out) }
    mail_emit_addr_list_hdr(out, "To", b.to_list, b.smtputf8, rcpts, uses_utf8)
    mail_emit_addr_list_hdr(out, "Cc", b.cc_list, b.smtputf8, rcpts, uses_utf8)
    // Security/RFC 5322: Bcc addresses are added to SMTP envelope ONLY, never emitted in wire headers!
    mut bi = 0
    while bi < b.bcc_list.count {
        let ba = mail_addr_list_get(b.bcc_list, bi)
        mail_str_list_push(rcpts, ba.addr)
        if mail_is_ascii(ba.addr) == 0 { uses_utf8[0] = 1 }
        bi += 1
    }

    if len(b.subject) > 0 {
        mut subj_hdr = b.subject
        if b.smtputf8 == 0 { subj_hdr = mail_rfc2047_encode(b.subject) }
        mail_header_fold("Subject", subj_hdr, 78, out)
    }
    mail_header_fold("Date", date_s, 78, out)
    mail_header_fold("Message-ID", msg_id, 78, out)
    if len(b.in_reply_to) > 0 { mail_header_fold("In-Reply-To", b.in_reply_to, 78, out) }
    if len(b.references) > 0 { mail_header_fold("References", b.references, 78, out) }
    mail_buf_push_str(out, "MIME-Version: 1.0")
    mail_buf_push_crlf(out)

    mut hi = 0
    while hi < b.extra_headers.count {
        mail_header_fold(mail_headers_name_at(b.extra_headers, hi), mail_headers_val_at(b.extra_headers, hi), 78, out)
        hi += 1
    }

    let has_ical = len(b.ical_body) > 0
    if b.atts_n > 0 || has_ical {
        let bmix = mail_make_boundary("mix")
        mail_buf_push_str(out, mail_cat2("Content-Type: multipart/mixed; boundary=", mail_qt()))
        mail_buf_push_str(out, bmix)
        mail_buf_push(out, 34)
        mail_buf_push_crlf(out)
        mail_buf_push_crlf(out)
        mail_buf_push_str(out, "--")
        mail_buf_push_str(out, bmix)
        mail_buf_push_crlf(out)
        mail_emit_related_body(out, b, uses_8bit)
        mail_buf_push_crlf(out)
        if has_ical {
            mail_buf_push_str(out, "--")
            mail_buf_push_str(out, bmix)
            mail_buf_push_crlf(out)
            let ict = mail_cat3(mail_cat2(mail_cat2(mail_cat2(mail_cat2("text/calendar; charset=", mail_qt()), "utf-8"), mail_qt()), "; method="), b.ical_method, "")
            if mail_emit_text_part(out, ict, b.ical_body, b.allow_8bit) != 0 { uses_8bit[0] = 1 }
            mail_buf_push_crlf(out)
        }
        mut ai = 0
        while ai < b.atts_n {
            mail_buf_push_str(out, "--")
            mail_buf_push_str(out, bmix)
            mail_buf_push_crlf(out)
            mail_emit_binary_part(out, b.atts_pool, b.atts_sp, ai, 0)
            ai += 1
        }
        mail_buf_push_str(out, "--")
        mail_buf_push_str(out, bmix)
        mail_buf_push_str(out, "--")
        mail_buf_push_crlf(out)
    } else {
        mail_emit_related_body(out, b, uses_8bit)
    }

    return MailBuilt {
        raw: out,
        from_addr: b.from_addr,
        envelope_rcpts: rcpts,
        message_id: msg_id,
        uses_8bit: uses_8bit[0],
        uses_smtputf8: uses_utf8[0],
        err: 0,
    }
}

// High-level Parsed Message wrapper
struct MailParsed {
    headers: MailHeaders,
    tree: MimeTree,
    text_body: str,
    html_body: str,
    att_idxs: i64_buf,
    att_count: int,
    inline_idxs: i64_buf,
    inline_count: int,
    err: int,
}

pub fn mail_parse_message(raw: u8_buf, off: int, n: int) -> MailParsed {
    mut bo = i64_buf(2)
    mut hdrs = mail_headers_parse(raw, off, n, bo)
    mut tree = mime_parse_tree(raw, off, n)
    mut text_b = ""
    mut html_b = ""
    mut att_idxs = i64_buf(64)
    mut att_n = 0
    mut inl_idxs = i64_buf(32)
    mut inl_n = 0

    if tree.err == 0 {
        mut i = 0
        while i < tree.count {
            if mime_tree_is_multipart(tree, i) == 0 {
                let ct = mime_tree_content_type(tree, i)
                let disp = mime_tree_disposition(tree, i)
                let cid = mime_tree_content_id(tree, i)
                let fn_s = mime_tree_filename(tree, i)
                if mail_str_eq(disp, "attachment") != 0 || (len(fn_s) > 0 && mail_str_eq(disp, "inline") == 0) {
                    if att_n < 64 { att_idxs[att_n] = i; att_n += 1 }
                } else if len(cid) > 0 || (mail_str_eq(disp, "inline") != 0 && len(fn_s) > 0) {
                    if inl_n < 32 { inl_idxs[inl_n] = i; inl_n += 1 }
                } else if mail_str_eq(ct, "text/plain") != 0 && len(text_b) == 0 {
                    text_b = mime_tree_body_str(tree, i)
                } else if mail_str_eq(ct, "text/html") != 0 && len(html_b) == 0 {
                    html_b = mime_tree_body_str(tree, i)
                }
            }
            i += 1
        }
    }
    let terr = tree.err
    return MailParsed {
        headers: hdrs,
        tree: tree,
        text_body: text_b,
        html_body: html_b,
        att_idxs: att_idxs,
        att_count: att_n,
        inline_idxs: inl_idxs,
        inline_count: inl_n,
        err: terr,
    }
}

pub fn mail_parsed_subject(p: MailParsed) -> str {
    return mail_rfc2047_decode(mail_headers_get_unfolded(p.headers, "Subject"))
}
pub fn mail_parsed_from(p: MailParsed) -> str {
    return mail_rfc2047_decode(mail_headers_get_unfolded(p.headers, "From"))
}
pub fn mail_parsed_to(p: MailParsed) -> str {
    return mail_rfc2047_decode(mail_headers_get_unfolded(p.headers, "To"))
}
pub fn mail_parsed_message_id(p: MailParsed) -> str {
    return mail_headers_get_unfolded(p.headers, "Message-ID")
}
pub fn mail_parsed_date_unix(p: MailParsed) -> int {
    mut out = i64_buf(2)
    if mail_date_parse(mail_headers_get(p.headers, "Date"), out) != 0 { return 0 }
    return out[0]
}
pub fn mail_parsed_attachment_count(p: MailParsed) -> int { return p.att_count }
pub fn mail_parsed_attachment_filename(p: MailParsed, idx: int) -> str {
    if idx < 0 || idx >= p.att_count { return "" }
    return mime_tree_filename(p.tree, p.att_idxs[idx])
}
pub fn mail_parsed_attachment_data(p: MailParsed, idx: int, mut out: MailBuf) -> int {
    if idx < 0 || idx >= p.att_count { return 0 }
    return mime_tree_body_bytes(p.tree, p.att_idxs[idx], out)
}
pub fn mail_parsed_inline_by_cid(p: MailParsed, cid: str, mut out: MailBuf) -> int {
    mut i = 0
    while i < p.inline_count {
        let tidx = p.inline_idxs[i]
        if mail_str_eq_ci(mime_tree_content_id(p.tree, tidx), cid) != 0 {
            return mime_tree_body_bytes(p.tree, tidx, out)
        }
        i += 1
    }
    return -1
}

// DSN (RFC 3464 Delivery Status Notification)
struct MailDsnReport {
    reporting_mta: str,
    final_recipient: str,
    action: str,
    status: str,
    diagnostic_code: str,
    valid: int,
}

pub fn mail_build_dsn(
    reporting_mta: str,
    orig_rcpt: str,
    final_rcpt: str,
    action: str,
    status_code: str,
    diag_code: str,
    human_text: str,
    orig_headers: str
) -> MailBuf {
    let bnd = mail_make_boundary("dsn")
    mut out = mail_buf_new(1024)
    mail_buf_push_str(out, "From: Mail Delivery Subsystem <MAILER-DAEMON@")
    mail_buf_push_str(out, reporting_mta)
    mail_buf_push(out, 62)
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Subject: Delivery Status Notification")
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Auto-Submitted: auto-replied")
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, "MIME-Version: 1.0")
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, mail_cat2("Content-Type: multipart/report; report-type=delivery-status; boundary=", mail_qt()))
    mail_buf_push_str(out, bnd)
    mail_buf_push(out, 34)
    mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)

    // Part 1: human-readable
    mail_buf_push_str(out, "--"); mail_buf_push_str(out, bnd); mail_buf_push_crlf(out)
    mail_buf_push_str(out, mail_cat2(mail_cat2(mail_cat2("Content-Type: text/plain; charset=", mail_qt()), "utf-8"), mail_qt())); mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, human_text); mail_buf_push_crlf(out)

    // Part 2: message/delivery-status
    mail_buf_push_str(out, "--"); mail_buf_push_str(out, bnd); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Content-Type: message/delivery-status"); mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Reporting-MTA: dns; "); mail_buf_push_str(out, reporting_mta); mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)
    if len(orig_rcpt) > 0 {
        mail_buf_push_str(out, "Original-Recipient: rfc822;"); mail_buf_push_str(out, orig_rcpt); mail_buf_push_crlf(out)
    }
    mail_buf_push_str(out, "Final-Recipient: rfc822;"); mail_buf_push_str(out, final_rcpt); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Action: "); mail_buf_push_str(out, action); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Status: "); mail_buf_push_str(out, status_code); mail_buf_push_crlf(out)
    if len(diag_code) > 0 {
        mail_buf_push_str(out, "Diagnostic-Code: smtp; "); mail_buf_push_str(out, diag_code); mail_buf_push_crlf(out)
    }
    mail_buf_push_crlf(out)

    // Part 3: optional original headers
    if len(orig_headers) > 0 {
        mail_buf_push_str(out, "--"); mail_buf_push_str(out, bnd); mail_buf_push_crlf(out)
        mail_buf_push_str(out, "Content-Type: text/rfc822-headers"); mail_buf_push_crlf(out)
        mail_buf_push_crlf(out)
        mail_buf_push_str(out, orig_headers); mail_buf_push_crlf(out)
    }
    mail_buf_push_str(out, "--"); mail_buf_push_str(out, bnd); mail_buf_push_str(out, "--"); mail_buf_push_crlf(out)
    return out
}

pub fn mail_parse_dsn(raw: u8_buf, off: int, n: int) -> MailDsnReport {
    let tree = mime_parse_tree(raw, off, n)
    mut i = 0
    while i < tree.count {
        if mail_str_eq(mime_tree_content_type(tree, i), "message/delivery-status") != 0 {
            let body = mime_tree_body_str(tree, i)
            mut bb = mail_str_to_buf(body)
            mut bo1 = i64_buf(2)
            let h1 = mail_headers_parse(bb.data, 0, bb.len, bo1)
            mut bo2 = i64_buf(2)
            let h2 = mail_headers_parse(bb.data, bo1[0], bb.len - bo1[0], bo2)
            return MailDsnReport {
                reporting_mta: mail_headers_get_unfolded(h1, "Reporting-MTA"),
                final_recipient: mail_headers_get_unfolded(h2, "Final-Recipient"),
                action: mail_headers_get_unfolded(h2, "Action"),
                status: mail_headers_get_unfolded(h2, "Status"),
                diagnostic_code: mail_headers_get_unfolded(h2, "Diagnostic-Code"),
                valid: 1,
            }
        }
        i += 1
    }
    return MailDsnReport { reporting_mta: "", final_recipient: "", action: "", status: "", diagnostic_code: "", valid: 0 }
}

// MDN (RFC 8098 Message Disposition Notification)
struct MailMdnReport {
    reporting_ua: str,
    final_recipient: str,
    original_message_id: str,
    disposition: str,
    valid: int,
}

pub fn mail_build_mdn(reporting_ua: str, final_rcpt: str, orig_msg_id: str, disposition: str, human_text: str) -> MailBuf {
    let bnd = mail_make_boundary("mdn")
    mut out = mail_buf_new(512)
    mail_buf_push_str(out, "MIME-Version: 1.0"); mail_buf_push_crlf(out)
    mail_buf_push_str(out, mail_cat2("Content-Type: multipart/report; report-type=disposition-notification; boundary=", mail_qt()))
    mail_buf_push_str(out, bnd); mail_buf_push(out, 34); mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, "--"); mail_buf_push_str(out, bnd); mail_buf_push_crlf(out)
    mail_buf_push_str(out, mail_cat2(mail_cat2(mail_cat2("Content-Type: text/plain; charset=", mail_qt()), "utf-8"), mail_qt())); mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, human_text); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "--"); mail_buf_push_str(out, bnd); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Content-Type: message/disposition-notification"); mail_buf_push_crlf(out)
    mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Reporting-UA: "); mail_buf_push_str(out, reporting_ua); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Final-Recipient: rfc822;"); mail_buf_push_str(out, final_rcpt); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Original-Message-ID: "); mail_buf_push_str(out, orig_msg_id); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "Disposition: "); mail_buf_push_str(out, disposition); mail_buf_push_crlf(out)
    mail_buf_push_str(out, "--"); mail_buf_push_str(out, bnd); mail_buf_push_str(out, "--"); mail_buf_push_crlf(out)
    return out
}

pub fn mail_parse_mdn(raw: u8_buf, off: int, n: int) -> MailMdnReport {
    let tree = mime_parse_tree(raw, off, n)
    mut i = 0
    while i < tree.count {
        if mail_str_eq(mime_tree_content_type(tree, i), "message/disposition-notification") != 0 {
            let body = mime_tree_body_str(tree, i)
            mut bb = mail_str_to_buf(body)
            mut bo = i64_buf(2)
            let h = mail_headers_parse(bb.data, 0, bb.len, bo)
            return MailMdnReport {
                reporting_ua: mail_headers_get_unfolded(h, "Reporting-UA"),
                final_recipient: mail_headers_get_unfolded(h, "Final-Recipient"),
                original_message_id: mail_headers_get_unfolded(h, "Original-Message-ID"),
                disposition: mail_headers_get_unfolded(h, "Disposition"),
                valid: 1,
            }
        }
        i += 1
    }
    return MailMdnReport { reporting_ua: "", final_recipient: "", original_message_id: "", disposition: "", valid: 0 }
}

// RFC 4155 mbox format (`From ` separator + `>From ` escaping)
pub fn mail_mbox_append(mut dst: MailBuf, from_addr: str, unix_secs: int, msg: u8_buf, off: int, n: int) {
    mail_buf_push_str(dst, "From ")
    if len(from_addr) > 0 { mail_buf_push_str(dst, from_addr) } else { mail_buf_push_str(dst, "MAILER-DAEMON") }
    mail_buf_push(dst, 32)
    mail_buf_push_str(dst, mail_date_format(unix_secs, 0))
    mail_buf_push_crlf(dst)

    mut p = off
    let end = off + n
    while p < end {
        mut eol = mail_find_crlf(msg, p, end)
        mut next_p = end
        mut has_eol = 0
        if eol >= 0 { next_p = eol + 2; has_eol = 1 }
        else {
            let lf = u8_find_byte(msg, p, end, 10)
            if lf >= 0 { eol = lf; next_p = lf + 1; has_eol = 1 }
            else { eol = end }
        }
        // Escape `>*From ` lines per mboxrd convention
        mut gp = p
        while gp < eol && (msg[gp] & 255) == 62 { gp += 1 }
        if eol - gp >= 5 && u8_eq(msg, gp, 5, "From ") != 0 {
            mail_buf_push(dst, 62)
        }
        if eol > p { mail_buf_push_slice(dst, msg, p, eol - p) }
        if has_eol != 0 { mail_buf_push_crlf(dst) }
        p = next_p
    }
    mail_buf_push_crlf(dst)
    return 0
}

pub fn mail_mbox_count(mbox: u8_buf, off: int, n: int) -> int {
    mut cnt = 0
    mut p = off
    let end = off + n
    while p < end {
        mut eol = mail_find_crlf(mbox, p, end)
        mut next_p = end
        if eol >= 0 { next_p = eol + 2 }
        else {
            let lf = u8_find_byte(mbox, p, end, 10)
            if lf >= 0 { eol = lf; next_p = lf + 1 }
            else { eol = end }
        }
        if eol - p >= 5 && u8_eq(mbox, p, 5, "From ") != 0 { cnt += 1 }
        p = next_p
    }
    return cnt
}

pub fn mail_mbox_get_message(mbox: u8_buf, off: int, n: int, target_idx: int, mut out: MailBuf) -> int {
    mut cur_idx = -1
    mut p = off
    let end = off + n
    let start_len = out.len
    while p < end {
        mut eol = mail_find_crlf(mbox, p, end)
        mut next_p = end
        mut has_eol = 0
        if eol >= 0 { next_p = eol + 2; has_eol = 1 }
        else {
            let lf = u8_find_byte(mbox, p, end, 10)
            if lf >= 0 { eol = lf; next_p = lf + 1; has_eol = 1 }
            else { eol = end }
        }
        if eol - p >= 5 && u8_eq(mbox, p, 5, "From ") != 0 {
            cur_idx += 1
            if cur_idx > target_idx { break }
            p = next_p
            continue
        }
        if cur_idx == target_idx {
            // Unescape mboxrd `>*From `
            mut gp = p
            while gp < eol && (mbox[gp] & 255) == 62 { gp += 1 }
            mut s = p
            if gp > p && eol - gp >= 5 && u8_eq(mbox, gp, 5, "From ") != 0 {
                s = p + 1
            }
            if eol > s { mail_buf_push_slice(out, mbox, s, eol - s) }
            if has_eol != 0 { mail_buf_push_crlf(out) }
        }
        p = next_p
    }
    // Strip single trailing blank line separating mbox entries
    if out.len >= start_len + 2 && (out.data[out.len - 2] & 255) == 13 && (out.data[out.len - 1] & 255) == 10 {
        if out.len >= start_len + 4 && (out.data[out.len - 4] & 255) == 13 && (out.data[out.len - 3] & 255) == 10 {
            out.len -= 2
        }
    }
    return out.len - start_len
}
