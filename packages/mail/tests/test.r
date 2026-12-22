// Comprehensive unit, RFC-vector, adversarial-security, and live-loopback TCP/TLS/STARTTLS/mTLS tests for packages/mail.
// Must run with --io --threads 4. Returns 0 on success, unique non-zero code on failure.

fn mt_assert_eq(a: str, b: str, code: int) -> int {
    if mail_str_eq(a, b) != 0 { return 0 }
    return code
}

// ---------------------------------------------------------------------------
// 1. Core: dot-stuffing, CRLF injection guard, buffers
// ---------------------------------------------------------------------------
fn test_core() -> int {
    mut src = mail_str_to_buf(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("Hello", mail_crlf()), ".leading"), mail_crlf()), "..two"), mail_crlf()), "end"))
    mut stuffed = mail_buf_new(128)
    let _ds = mail_dot_stuff(src.data, 0, src.len, 1, stuffed)
    mut unstuffed = mail_buf_new(128)
    let _du = mail_dot_unstuff(stuffed.data, 0, stuffed.len, unstuffed)
    let got = mail_buf_to_str(unstuffed)
    if mail_str_eq(got, mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("Hello", mail_crlf()), ".leading"), mail_crlf()), "..two"), mail_crlf()), "end"), mail_crlf())) == 0 { return 101 }

    // CRLF injection guard
    if mail_has_crlf("alice@example.com") != 0 { return 102 }
    if mail_has_crlf(mail_cat2(mail_cat2("alice", mail_crlf()), "Bcc: evil@attacker.test")) == 0 { return 103 }
    if mail_has_crlf(mail_cat2(mail_cat2("alice", mail_lf()), "evil")) == 0 { return 104 }
    return 0
}

// ---------------------------------------------------------------------------
// 2. IDNA2008 (RFC 5890-5895), Punycode (RFC 3492) & IMAP Modified UTF-7 (RFC 3501 §5.1.3)
// ---------------------------------------------------------------------------
fn test_idna_and_utf7() -> int {
    if mail_str_eq(idna_to_ascii("пример.рф"), "xn--e1afmkfd.xn--p1ai") == 0 { return 201 }
    if mail_str_eq(idna_to_unicode("xn--e1afmkfd.xn--p1ai"), "пример.рф") == 0 { return 202 }
    if mail_str_eq(idna_to_ascii("bücher.example"), "xn--bcher-kva.example") == 0 { return 203 }
    if mail_str_eq(idna_to_unicode("xn--bcher-kva.example"), "bücher.example") == 0 { return 204 }
    if mail_str_eq(idna_to_ascii("Example.COM"), "example.com") == 0 { return 205 }
    if mail_str_eq(idna_to_ascii("-bad.com"), "") == 0 { return 206 }

    // IMAP Modified UTF-7
    if mail_str_eq(imap_utf7_encode("Отправленные"), "&BB4EQgQ,BEAEMAQyBDsENQQ9BD0ESwQ1-") == 0 { return 207 }
    if mail_str_eq(imap_utf7_decode("&BB4EQgQ,BEAEMAQyBDsENQQ9BD0ESwQ1-"), "Отправленные") == 0 { return 208 }
    if mail_str_eq(imap_utf7_encode("A&B"), "A&-B") == 0 { return 209 }
    if mail_str_eq(imap_utf7_decode("A&-B"), "A&B") == 0 { return 210 }
    return 0
}

// ---------------------------------------------------------------------------
// 3. RFC 5322 / RFC 6532 Addresses & RFC 6068 mailto:
// ---------------------------------------------------------------------------
fn test_addresses() -> int {
    let a1 = mail_parse_addr(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_qt(), "John "), mail_bs()), mail_qt()), "Q"), mail_bs()), mail_qt()), " Public"), mail_qt()), " (outer (inner) comment) <john@example.com>"))
    if a1.valid != 1 { return 301 }
    if mail_str_eq(a1.name, mail_cat2(mail_cat2(mail_cat2(mail_cat2("John ", mail_qt()), "Q"), mail_qt()), " Public")) == 0 { return 302 }
    if mail_str_eq(a1.addr, "john@example.com") == 0 { return 303 }

    // Domain literal & obs-route
    let a2 = mail_parse_addr("<@relay1.com,@relay2.com:user@[127.0.0.1]>")
    if a2.valid != 1 || mail_str_eq(a2.domain, "[127.0.0.1]") == 0 { return 304 }

    // Quoted local-part
    let a3 = mail_parse_addr(mail_cat2(mail_cat2(mail_cat2(mail_qt(), "very.unusual.@.unusual.com"), mail_qt()), "@example.com"))
    if a3.valid != 1 || mail_str_eq(a3.domain, "example.com") == 0 { return 305 }

    // Group syntax + empty group
    let gl = mail_parse_addr_list("Team: alice@example.com, Bob <bob@example.com>; Undisclosed:;")
    if gl.count != 2 { return 306 }
    if mail_str_eq(mail_addr_list_get(gl, 0).group, "Team") == 0 { return 307 }
    if mail_str_eq(mail_addr_list_get(gl, 1).addr, "bob@example.com") == 0 { return 308 }

    // Internationalized UTF-8 address (RFC 6532)
    let a4 = mail_parse_addr("Иван <иван@пример.рф>")
    if a4.valid != 1 || mail_addr_needs_smtputf8(a4.addr) != 1 { return 309 }
    let ascii_fmt = mail_format_addr_ascii("Ivan", "иван@пример.рф")
    if mail_str_contains_ci(ascii_fmt, "xn--e1afmkfd.xn--p1ai") == 0 { return 310 }

    // Header injection rejected
    if mail_addr_validate(mail_cat2(mail_cat2("bad", mail_crlf()), "@evil.com")) != 0 { return 311 }

    // RFC 6068 mailto:
    let uri = mail_build_mailto("alice@example.com", "bob@example.com", "", "Hello World", "Line 1")
    let mp = mail_parse_mailto(uri)
    if mp.valid != 1 { return 312 }
    if mail_str_eq(mp.to, "alice@example.com") == 0 { return 313 }
    if mail_str_eq(mp.subject, "Hello World") == 0 { return 314 }
    if mail_str_eq(mp.body, "Line 1") == 0 { return 315 }
    return 0
}

// ---------------------------------------------------------------------------
// 4. Headers, RFC 2047, RFC 2231, Dates, Folding & Injection Guard
// ---------------------------------------------------------------------------
fn test_headers() -> int {
    // RFC 2047 B and Q encode/decode + adjacent whitespace collapse (§6.2)
    let ru = "Привет, мир! Тест кодирования заголовка"
    let enc_b = mail_rfc2047_encode_b(ru)
    if mail_str_starts_ci(enc_b, "=?UTF-8?B?") == 0 { return 401 }
    if mail_str_eq(mail_rfc2047_decode(enc_b), ru) == 0 { return 402 }

    let q_src = "Café résumé"
    let enc_q = mail_rfc2047_encode_q(q_src)
    if mail_str_eq(mail_rfc2047_decode(enc_q), q_src) == 0 { return 403 }

    // ISO-8859-1 Q decode + adjacent whitespace collapse
    let adj = mail_rfc2047_decode("=?ISO-8859-1?Q?a?=   =?ISO-8859-1?Q?b?=")
    if mail_str_eq(adj, "ab") == 0 { return 404 }

    // RFC 2231 encode/decode
    let p2231 = mail_rfc2231_encode_param("filename", "отчёт.pdf")
    if mail_str_starts_ci(p2231, "filename*=UTF-8''") == 0 { return 405 }
    let dec2231 = mail_rfc2231_decode_value("UTF-8''%D0%BE%D1%82%D1%87%D1%91%D1%82.pdf")
    if mail_str_eq(dec2231, "отчёт.pdf") == 0 { return 406 }

    // Header injection rejected
    mut hdrs = mail_headers_new()
    if mail_headers_add(hdrs, "X-Test", mail_cat2(mail_cat2("ok", mail_crlf()), "Evil: 1")) != mail_err_injection() { return 407 }
    if mail_headers_add(hdrs, "Bad:Name", "ok") != mail_err_injection() { return 408 }
    if mail_headers_add(hdrs, "X-Fold", mail_cat2(mail_cat2("first", mail_crlf()), " second")) != 0 { return 409 }
    if mail_str_eq(mail_headers_get_unfolded(hdrs, "x-fold"), "first second") == 0 { return 410 }

    // Date roundtrip
    let dstr = mail_date_format(1797503083, 14400)
    mut dout = i64_buf(2)
    if mail_date_parse(dstr, dout) != 0 { return 411 }
    if dout[0] != 1797503083 { return 412 }
    // Comment in date
    if mail_date_parse("Thu, 17 Dec 2026 14:24:43 +0400 (MSK)", dout) != 0 { return 413 }
    if dout[0] != 1797503083 { return 414 }

    // Message-ID & Threading
    let mid = mail_generate_message_id("rush.dev")
    let mids = mail_parse_msg_ids(mail_cat3(mid, " ", "<ref2@rush.dev>"))
    if mids.count != 2 { return 415 }

    // List-Unsubscribe One-Click (RFC 8058)
    let _lu = mail_headers_set_list_unsubscribe_one_click(hdrs, "https://example.com/unsub", "mailto:unsub@example.com")
    if mail_str_eq(mail_headers_get(hdrs, "List-Unsubscribe-Post"), "List-Unsubscribe=One-Click") == 0 { return 416 }
    return 0
}

// ---------------------------------------------------------------------------
// 5. MIME (QP, Base64, format=flowed, builder/parser, Bcc stripping, bomb guard, DSN, MDN, mbox)
// ---------------------------------------------------------------------------
fn test_mime_and_message() -> int {
    // Quoted-Printable roundtrip
    let qp_src_s = mail_cat2(mail_cat2("Price=100€ trailing ", mail_crlf()), "Next line with UTF-8 Привет мир!")
    mut qp_src = mail_str_to_buf(qp_src_s)
    mut qp_enc = mail_buf_new(128)
    let _qe = mime_qp_encode(qp_src.data, 0, qp_src.len, qp_enc)
    mut qp_dec = mail_buf_new(128)
    let _qd = mime_qp_decode(qp_enc.data, 0, qp_enc.len, qp_dec)
    if mail_str_eq(mail_buf_to_str(qp_dec), qp_src_s) == 0 { return 501 }

    // RFC 3676 format=flowed; delsp=yes
    let fl_in = "This is a long line that should wrap smoothly across multiple lines when flowed encoded"
    let fl_enc = mime_flowed_encode(fl_in, 30, 1)
    let fl_dec = mime_flowed_decode(fl_enc, 1)
    if mail_str_contains_ci(fl_dec, "smoothly across multiple lines") == 0 { return 502 }

    // Full multipart message build + parse (plain + html + inline CID + UTF-8 attachment + Bcc stripping)
    mut b = mail_builder_new()
    let _r1 = mail_set_from(b, "Alice", "alice@example.com")
    let _r2 = mail_add_to(b, "Bob", "bob@example.com")
    let _r3 = mail_add_cc(b, "Carol", "carol@example.com")
    let _r4 = mail_add_bcc(b, "Secret", "secret@example.com")
    let _r5 = mail_set_subject(b, "Отчёт Q4")
    mail_set_date(b, 1797503083, 0)
    mail_set_text(b, "Plain text Привет")
    mail_set_html(b, mail_cat2(mail_cat2(mail_cat2(mail_cat2("<p>HTML <img src=", mail_qt()), "cid:logo1"), mail_qt()), "></p>"))
    mut img = u8_buf(8)
    img[0] = 137; img[1] = 80; img[2] = 78; img[3] = 71
    let _ri = mail_add_inline(b, "logo1", "logo.png", "image/png", img, 0, 4)
    mut att = mail_str_to_buf("PDFDATA-12345")
    let _ra = mail_add_attachment(b, "документ.pdf", "application/pdf", att.data, 0, att.len)
    let built = mail_build(b)
    if built.err != 0 { return 503 }
    // Bcc MUST NOT appear in wire headers, MUST be in envelope_rcpts
    let wire_s = mail_buf_to_str(built.raw)
    if mail_str_contains_ci(wire_s, "secret@example.com") != 0 { return 504 }
    if built.envelope_rcpts.count != 3 { return 505 }

    let parsed = mail_parse_message(built.raw.data, 0, built.raw.len)
    if parsed.err != 0 { return 506 }
    if mail_str_eq(mail_parsed_subject(parsed), "Отчёт Q4") == 0 { return 507 }
    if mail_str_contains_ci(parsed.text_body, "Plain text") == 0 { return 508 }
    if mail_str_contains_ci(parsed.html_body, "cid:logo1") == 0 { return 509 }
    if mail_parsed_attachment_count(parsed) != 1 { return 510 }
    if mail_str_eq(mail_parsed_attachment_filename(parsed, 0), "документ.pdf") == 0 { return 511 }
    mut att_out = mail_buf_new(64)
    let _ao = mail_parsed_attachment_data(parsed, 0, att_out)
    if mail_str_eq(mail_buf_to_str(att_out), "PDFDATA-12345") == 0 { return 512 }
    mut cid_out = mail_buf_new(16)
    if mail_parsed_inline_by_cid(parsed, "logo1", cid_out) != 4 { return 513 }
    if (cid_out.data[0] & 255) != 137 { return 514 }

    // MIME bomb depth guard (35 nested multiparts -> mail_err_too_deep)
    mut bomb = mail_buf_new(4096)
    mut d = 0
    while d < 35 {
        mail_buf_push_str(bomb, mail_cat2(mail_cat2("Content-Type: multipart/mixed; boundary=", mail_qt()), "b"))
        mail_buf_push_int(bomb, d)
        mail_buf_push_str(bomb, mail_qt()); mail_buf_push_crlf(bomb)
        mail_buf_push_crlf(bomb)
        mail_buf_push_str(bomb, "--b"); mail_buf_push_int(bomb, d); mail_buf_push_crlf(bomb)
        d += 1
    }
    mail_buf_push_str(bomb, "Content-Type: text/plain"); mail_buf_push_crlf(bomb); mail_buf_push_crlf(bomb)
    mail_buf_push_str(bomb, "boom"); mail_buf_push_crlf(bomb)
    d = 34
    while d >= 0 {
        mail_buf_push_str(bomb, "--b"); mail_buf_push_int(bomb, d); mail_buf_push_str(bomb, "--"); mail_buf_push_crlf(bomb)
        d -= 1
    }
    let bt = mime_parse_tree(bomb.data, 0, bomb.len)
    if bt.err != mail_err_too_deep() { return 515 }

    // DSN (RFC 3464) & MDN (RFC 8098)
    let dsn = mail_build_dsn("mx.example.com", "bad@dest.com", "bad@dest.com", "failed", "5.1.1", "550 No such user", "Bounced", "Subject: hi")
    let dp = mail_parse_dsn(dsn.data, 0, dsn.len)
    if dp.valid != 1 || mail_str_eq(dp.action, "failed") == 0 || mail_str_eq(dp.status, "5.1.1") == 0 { return 516 }
    let mdn = mail_build_mdn("RushMail/1.0", "bob@example.com", "<m1@example.com>", "manual-action/MDN-sent-manually; displayed", "Read")
    let mp = mail_parse_mdn(mdn.data, 0, mdn.len)
    if mp.valid != 1 || mail_str_eq(mp.original_message_id, "<m1@example.com>") == 0 { return 517 }

    // mbox (RFC 4155) roundtrip with `From ` escaping
    mut mb_raw = mail_str_to_buf(mail_cat2(mail_cat2(mail_cat2(mail_cat2("Subject: M1", mail_crlf()), mail_crlf()), "From the desk of Alice"), mail_crlf()))
    mut mbox = mail_buf_new(256)
    mail_mbox_append(mbox, "alice@example.com", 1797503083, mb_raw.data, 0, mb_raw.len)
    mail_mbox_append(mbox, "bob@example.com", 1797503084, mb_raw.data, 0, mb_raw.len)
    if mail_mbox_count(mbox.data, 0, mbox.len) != 2 { return 518 }
    mut ex_m = mail_buf_new(128)
    let _em = mail_mbox_get_message(mbox.data, 0, mbox.len, 0, ex_m)
    if mail_str_contains_ci(mail_buf_to_str(ex_m), "From the desk of Alice") == 0 { return 519 }
    return 0
}

// ---------------------------------------------------------------------------
// 6. SASL (PLAIN, CRAM-MD5 RFC 2195, DIGEST-MD5, SCRAM-SHA-256 RFC 7677, OAUTHBEARER, XOAUTH2)
// ---------------------------------------------------------------------------
fn test_sasl() -> int {
    // RFC 2195 official CRAM-MD5 test vector
    let cram = sasl_cram_md5_respond("PDE4OTYuNjk3MTcwOTUyQHBvc3RvZmZpY2UucmVzdG9uLm1jaS5uZXQ+", "tim", "tanstaaftanstaaf")
    if mail_str_eq(cram, "dGltIGI5MTNhNjAyYzdlZGE3YTQ5NWI0ZTZlNzMzNGQzODkw") == 0 { return 601 }

    // PLAIN
    let pl = sasl_plain_encode("", "alice", "secret")
    if mail_str_eq(pl, "AGFsaWNlAHNlY3JldA==") == 0 { return 602 }

    // RFC 7677 SCRAM-SHA-256 exact test vector
    mut sc = sasl_scram_sha256_init("user", "pencil", "rOprNGfwEbeRWgbNEkqO", "")
    let cf = sasl_scram_client_first(sc)
    if mail_str_eq(cf, "biwsbj11c2VyLHI9ck9wck5HZndFYmVSV2diTkVrcU8=") == 0 { return 603 }
    let sf = "cj1yT3ByTkdnd0ViZVJXZ2JORWtxTyVIeVJBd0ZTQVptUHVQSmtrLHM9UVN4Q1JDU0lJUTRrZ0x3TSxpPTQwOTY="
    // Use exact RFC 7677 server-first string
    let sf_rfc = mail_b64_encode_str("r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096")
    let cfin = sasl_scram_client_final(sc, sf_rfc)
    if sc.err != 0 { return 604 }
    let want_cfin = mail_b64_encode_str("c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ=")
    if mail_str_eq(cfin, want_cfin) == 0 { return 605 }
    let sfin_rfc = mail_b64_encode_str("v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=")
    if sasl_scram_verify_server_final(sc, sfin_rfc) != 1 { return 606 }

    // Bad server signature MUST fail
    let bad_sfin = mail_b64_encode_str("v=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
    if sasl_scram_verify_server_final(sc, bad_sfin) != 0 { return 607 }

    // Nonce mismatch MUST fail with mail_err_security
    mut sc_bad = sasl_scram_sha256_init("user", "pencil", "goodnonce", "")
    let _f = sasl_scram_client_final(sc_bad, mail_b64_encode_str("r=wrongnonce123,s=AAAA,i=10"))
    if sc_bad.err != mail_err_security() { return 608 }

    // DIGEST-MD5 smoke test
    let d5 = sasl_digest_md5_respond(mail_b64_encode_str(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("realm=", mail_qt()), "rush.local"), mail_qt()), ",nonce="), mail_qt()), "n1"), mail_qt()), ",qop="), mail_qt()), "auth"), mail_qt()), ",charset=utf-8")), "alice", "secret", "imap", "rush.local", "cn1")
    if len(d5) == 0 { return 609 }

    // OAUTHBEARER & XOAUTH2
    let oa = sasl_oauthbearer_encode("u@example.com", "imap.example.com", 993, "tok123")
    mut oad = mail_buf_new(128)
    let _od = mail_b64_decode_str(oa, oad)
    if mail_str_contains_ci(mail_buf_to_str(oad), "auth=Bearer tok123") == 0 { return 610 }

    let xo = sasl_xoauth2_encode("u@example.com", "tok123")
    if len(xo) == 0 { return 611 }

    // Negotiator prefers SCRAM-SHA-256-PLUS when TLS channel binding available
    if sasl_select_mechanism("PLAIN CRAM-MD5 SCRAM-SHA-256 SCRAM-SHA-256-PLUS", 1, 0, 1) != sasl_mech_scram_sha256_plus() { return 612 }
    if sasl_select_mechanism("PLAIN OAUTHBEARER", 1, 1, 0) != sasl_mech_oauthbearer() { return 613 }
    return 0
}

// ---------------------------------------------------------------------------
// 7. DKIM (Ed25519 + RSA-SHA256), ARC, SPF, DMARC, Auth-Results, MTA-STS, TLS-RPT, S/MIME
// ---------------------------------------------------------------------------
fn test_auth_security_rfcs() -> int {
    let raw_s = mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("From: alice@example.com", mail_crlf()), "To: bob@example.org"), mail_crlf()), "Subject: Signed Hello"), mail_crlf()), "Date: Thu, 17 Dec 2026 14:24:43 +0000"), mail_crlf()), "Message-ID: <1@example.com>"), mail_crlf()), mail_crlf()), "Hello world!   "), mail_crlf()), mail_crlf())
    mut raw = mail_str_to_buf(raw_s)

    let envelope = mail_parse_message(raw.data, 0, raw.len)
    if mail_parsed_from(envelope) != "alice@example.com" || mail_parsed_date_unix(envelope) != 1797517483 { return 2189 }

    // 7a. DKIM Ed25519 (RFC 8463)
    mut seed = u8_buf(32); buf_fill(seed, 42)
    mut pub32 = u8_buf(32); ed25519_public_key(seed, pub32)
    let dns_ed = dkim_format_dns_ed25519(pub32)
    let signed_ed = dkim_sign_ed25519(raw.data, 0, raw.len, "example.com", "ed1", "from:to:subject:date:message-id", seed, 1797503083)
    if dkim_verify(signed_ed.data, 0, signed_ed.len, dns_ed, 1797503100) != 1 { return 701 }

    // Tamper body -> MUST fail
    mut tampered = mail_buf_new(signed_ed.len)
    mail_buf_push_slice(tampered, signed_ed.data, 0, signed_ed.len)
    tampered.data[tampered.len - 6] = 88 // 'X'
    if dkim_verify(tampered.data, 0, tampered.len, dns_ed, 1797503100) != 0 { return 702 }

    // 7b. DKIM RSA-SHA256 (RFC 6376 / RFC 8301) using 512-bit throwaway vector
    let rsa_priv_b64 = "MIIBVAIBADANBgkqhkiG9w0BAQEFAASCAT4wggE6AgEAAkEAvEdV50W5n2LzXYMuGBJsCyp3lJiirVAxxPclTyJqO7Icpw/MNs5bVZ/aYJsm5wrsrRY+URbFFqUbV+1VofudtwIDAQABAkEAuZwZs8WpGNgT0zxfVJvUp61V9cgDl5hXeDWtMjZbRDy/bSZciIxlRFBy7FD+k3ee8tWqb1BEObnVkDiSOKqLAQIhAPRAEl5yQvBAbrU+PH46ukcicaQn+JDwEycC9WjTnJg1AiEAxVX594kKywAvRyDVK2Gr3cwdUoBfzmvO4egfONCqk7sCIDIvwBZ779khxB2ljhR5yLC5GRSbye0uByFq8DX71R9JAiAf0Jq6Y+fPjroQl6SGl/qjibL4iCXqG8uA9HGEMXAu3QIgNJNWxmMo8lBYj3MDl6W1WQhXnbjE4lfz3O9rBumH4Tg="
    let rsa_pub_b64 = "MFwwDQYJKoZIhvcNAQEBBQADSwAwSAJBALxHVedFuZ9i812DLhgSbAsqd5SYoq1QMcT3JU8iajuyHKcPzDbOW1Wf2mCbJucK7K0WPlEWxRalG1ftVaH7nbcCAwEAAQ=="
    mut rpriv_der = mail_buf_new(512)
    let rpriv_n = mail_b64_decode_str(rsa_priv_b64, rpriv_der)
    let rpriv = rsa_parse_private_der(rpriv_der.data, 0, rpriv_n)
    if rpriv.valid != 1 { return 703 }
    let dns_rsa = mail_cat2("v=DKIM1; k=rsa; p=", rsa_pub_b64)
    let signed_rsa = dkim_sign_rsa(raw.data, 0, raw.len, "example.com", "r1", "from:to:subject:date:message-id", rpriv, 1797503083)
    if dkim_verify(signed_rsa.data, 0, signed_rsa.len, dns_rsa, 1797503100) != 1 { return 704 }

    // 7c. ARC Chain (RFC 8617): 2 hops i=1 (cv=none) -> i=2 (cv=pass)
    mut dns = mail_dns_new()
    mail_dns_add_txt(dns, "arc1._domainkey.relay1.test", dns_ed)
    mail_dns_add_txt(dns, "arc2._domainkey.relay2.test", dns_ed)
    let hop1 = arc_seal_ed25519(raw, 1, "relay1.test", "arc1", "relay1.test; spf=pass", "none", seed)
    let hop2 = arc_seal_ed25519(hop1, 2, "relay2.test", "arc2", "relay2.test; arc=pass", "pass", seed)
    if arc_verify_chain(hop2.data, 0, hop2.len, dns) != 1 { return 705 }

    // 7d. SPF (RFC 7208) with IPv4 CIDR, IPv6 CIDR, include, macros, and 10-lookup limit
    mail_dns_add_txt(dns, "sender.test", "v=spf1 include:spf.helper.test ip6:2001:db8::/32 -all")
    mail_dns_add_txt(dns, "spf.helper.test", "v=spf1 ip4:198.51.100.0/24 ~all")
    if spf_check(dns, "198.51.100.42", "u@sender.test", "mail.sender.test") != spf_pass() { return 706 }
    if spf_check(dns, "2001:db8::1", "u@sender.test", "mail.sender.test") != spf_pass() { return 707 }
    if spf_check(dns, "203.0.113.5", "u@sender.test", "mail.sender.test") != spf_fail() { return 708 }
    let mac = spf_expand_macro("%{ir}.%{d}", "1.2.3.4", "u@example.com", "h", "example.com")
    if mail_str_eq(mac, "4.3.2.1.example.com") == 0 { return 709 }
    // Loop / >10 lookup limit -> permerror
    mail_dns_add_txt(dns, "loop.test", "v=spf1 include:loop.test -all")
    if spf_check(dns, "1.2.3.4", "u@loop.test", "h") != spf_permerror() { return 710 }

    // 7e. DMARC (RFC 7489)
    let dm_rec = dmarc_parse_record("v=DMARC1; p=reject; sp=quarantine; adkim=r; aspf=s; pct=100")
    if dm_rec.valid != 1 { return 711 }
    let r_pass = dmarc_evaluate(dm_rec, "mail.example.com", spf_fail(), "other.com", 1, "example.com")
    if r_pass.pass != 1 || r_pass.dkim_aligned != 1 { return 712 }
    let r_fail = dmarc_evaluate(dm_rec, "mail.example.com", spf_pass(), "example.com", 0, "")
    // aspf=s rejects subdomain alignment; sp=quarantine applies
    if r_fail.pass != 0 || mail_str_eq(r_fail.disposition, "quarantine") == 0 { return 713 }

    // 7f. Authentication-Results (RFC 8601)
    let ar_s = authres_build("mx.rush.dev", "pass", "alice@example.com", "pass", "example.com", "pass", "example.com")
    let ar_p = authres_parse(ar_s)
    if mail_str_eq(ar_p.spf, "pass") == 0 || mail_str_eq(ar_p.dkim, "pass") == 0 || mail_str_eq(ar_p.dmarc, "pass") == 0 { return 714 }

    // 7g. MTA-STS (RFC 8461) & TLS-RPT (RFC 8460)
    let sts_dns = mtasts_parse_dns("v=STSv1; id=20261219T000000;")
    if sts_dns.valid != 1 { return 715 }
    let sts_pol = mtasts_parse_policy(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("version: STSv1", mail_crlf()), "mode: enforce"), mail_crlf()), "mx: *.mail.example.com"), mail_crlf()), "mx: backup.example.org"), mail_crlf()), "max_age: 86400"), mail_crlf()))
    if sts_pol.valid != 1 || mail_str_eq(sts_pol.mode, "enforce") == 0 { return 716 }
    if mtasts_match_mx(sts_pol, "mx1.mail.example.com") != 1 { return 717 }
    if mtasts_match_mx(sts_pol, "a.b.mail.example.com") != 0 { return 718 } // single-label wildcard only
    let trpt = tlsrpt_parse_dns("v=TLSRPTv1; rua=mailto:tlsrpt@example.com")
    if trpt.valid != 1 { return 719 }

    // 7h. S/MIME multipart/signed (RFC 1847 / RFC 8551)
    mut ent = mail_str_to_buf(mail_cat2(mail_cat2(mail_cat2("Content-Type: text/plain", mail_crlf()), mail_crlf()), "Signed body"))
    let sm = smime_wrap_multipart_signed(ent.data, 0, ent.len, "QUJDRA==", "application/pkcs7-signature", "sha-256", "sm1")
    mut out_e = mail_buf_new(128)
    mut out_s = mail_buf_new(32)
    if smime_extract_multipart_signed(sm.data, 0, sm.len, out_e, out_s) != 1 { return 720 }
    if out_s.len != 4 { return 721 }
    return 0
}

// ---------------------------------------------------------------------------
// 8. Live Loopback: SMTP (STARTTLS + SCRAM-SHA-256-PLUS + BDAT + PIPELINING + DKIM + mTLS + LMTP)
// ---------------------------------------------------------------------------
struct MailSrvCfg {
    lis: int,
    sctx: int,
    implicit_tls: int,
    lmtp: int,
    rej_sub: str,
}

fn srv_verify_dkim_stored(st: SmtpServerStore, srv_pub: u8_buf) -> int {
    if st.msgs.count != 1 { return 0 }
    let m = mail_str_to_buf(mail_str_list_get(st.msgs, 0))
    return dkim_verify(m.data, 0, m.len, dkim_format_dns_ed25519(srv_pub), 1797503100)
}

fn srv_smtp_accept_one(cfg: MailSrvCfg, store: Mutex<SmtpServerStore>) -> int {
    let fd = io_net_accept(cfg.lis, 5000)
    if fd < 0 { return -1 }
    return smtp_server_handle_conn(fd, cfg.sctx, cfg.implicit_tls, cfg.lmtp, cfg.rej_sub, store)
}

fn srv_starttls_inject_mitm(lis: int) -> int {
    let fd = io_net_accept(lis, 5000)
    if fd < 0 { return -1 }
    mut c = mail_conn_from_fd(fd, "127.0.0.1", 0, 3000)
    let _w0 = mail_conn_write_line(c, "220 mitm.local ESMTP")
    mut l = mail_buf_new(256)
    let _l1 = mail_conn_read_line(c, l, 1024)
    let _w1 = mail_conn_write_line(c, mail_cat2(mail_cat2("250-mitm.local", mail_crlf()), "250 STARTTLS"))
    mail_buf_clear(l)
    let _l2 = mail_conn_read_line(c, l, 1024)
    // Inject pipelined plaintext command right after `220 Ready` before TLS handshake!
    let _w2 = mail_conn_write_str(c, mail_cat2(mail_cat2(mail_cat2("220 Ready to start TLS", mail_crlf()), "550 INJECTED"), mail_crlf()))
    io_sleep(100)
    mail_conn_close(c)
    return 0
}

fn test_live_smtp() -> int {
    // Generate ephemeral Ed25519 CA + server + client certs in memory
    mut ca_seed = u8_buf(32); buf_fill(ca_seed, 11)
    mut srv_seed = u8_buf(32); buf_fill(srv_seed, 22)
    mut cli_seed = u8_buf(32); buf_fill(cli_seed, 33)
    mut srv_pub = u8_buf(32); ed25519_public_key(srv_seed, srv_pub)
    mut cli_pub = u8_buf(32); ed25519_public_key(cli_seed, cli_pub)

    let ca_pem = x509_generate_self_signed_ed25519(ca_seed, "Mail Test CA", "Rush", "", "", 1)
    let srv_pem = x509_generate_signed_ed25519(srv_pub, "127.0.0.1", "Rush", "localhost", "127.0.0.1", 0, ca_seed, "Mail Test CA")
    let srv_key = pkcs8_encode_ed25519_pem(srv_seed)
    let cli_pem = x509_generate_signed_ed25519(cli_pub, "mail-client", "Rush", "mail-client", "", 0, ca_seed, "Mail Test CA")
    let cli_key = pkcs8_encode_ed25519_pem(cli_seed)
    let srv_parsed = x509_parse_pem(srv_pem)

    mut sc_b = mail_str_to_buf(srv_pem)
    mut sk_b = mail_str_to_buf(srv_key)
    mut ca_b = mail_str_to_buf(ca_pem)
    let sctx = io_tls_make_mem(0, sc_b.data, sc_b.len, sk_b.data, sk_b.len)
    if sctx <= 0 { return 801 }

    // 8a. STARTTLS + SCRAM-SHA-256-PLUS + PIPELINING + BDAT + DKIM delivery
    let lis1 = io_listen("127.0.0.1", 0, 8)
    let port1 = io_socket(lis1, 1)
    let st1 = smtp_server_store_new()
    let cfg1 = MailSrvCfg { lis: lis1, sctx: sctx, implicit_tls: 0, lmtp: 0, rej_sub: "" }
    let t1 = spawn srv_smtp_accept_one(cfg1, st1)

    mut o1 = smtp_options_default("127.0.0.1", port1)
    o1.tls_mode = mail_tls_starttls()
    o1.verify_mode = mail_verify_ca()
    o1.ca_pem_or_path = ca_pem
    o1.ca_is_mem = 1
    o1.pin_sha256 = srv_parsed.fingerprint_sha256
    o1.username = "alice"
    o1.password = "secret"
    mut c1 = smtp_connect(o1)
    if c1.err != 0 || c1.tls_active != 1 || c1.authenticated != 1 {
        io_close(lis1); io_tls_free(sctx); return 802
    }
    mut mb = mail_builder_new()
    let _f1 = mail_set_from(mb, "Alice", "alice@example.com")
    let _t1 = mail_add_to(mb, "Bob", "bob@example.com")
    let _s1 = mail_set_subject(mb, "Live TLS Mail")
    mail_set_text(mb, "Delivered over STARTTLS + BDAT + SCRAM-SHA-256-PLUS!")
    let built = mail_build(mb)
    mut dkim_raw = dkim_sign_ed25519(built.raw.data, 0, built.raw.len, "example.com", "s1", "from:to:subject:date:message-id", srv_seed, 1797503083)
    let res1 = smtp_send_raw(c1, "alice@example.com", built.envelope_rcpts, dkim_raw.data, 0, dkim_raw.len, smtp_send_options_default())
    let _q1 = smtp_quit(c1)
    let _j1 = await t1
    io_close(lis1)
    if res1.ok != 1 || res1.used_bdat != 1 || res1.used_pipelining != 1 { io_tls_free(sctx); return 803 }
    let verified = st1.lock(st => srv_verify_dkim_stored(st, srv_pub))
    if verified != 1 { io_tls_free(sctx); return 804 }

    // 8b. STARTTLS plaintext command-injection defense (MUST return mail_err_security)
    let lis2 = io_listen("127.0.0.1", 0, 4)
    let port2 = io_socket(lis2, 1)
    let t2 = spawn srv_starttls_inject_mitm(lis2)
    mut o2 = smtp_options_default("127.0.0.1", port2)
    o2.tls_mode = mail_tls_starttls()
    o2.verify_mode = mail_verify_insecure()
    mut c2 = smtp_connect(o2)
    let _j2 = await t2
    io_close(lis2)
    if c2.err != mail_err_security() { io_tls_free(sctx); return 805 }

    // 8c. SMTPS implicit TLS + mTLS + AUTH EXTERNAL
    let mctx = io_tls_make_mem(0, sc_b.data, sc_b.len, sk_b.data, sk_b.len)
    if io_tls_set_client_ca(mctx, ca_b.data, ca_b.len, 1) != 0 { io_tls_free(mctx); io_tls_free(sctx); return 806 }
    let lis3 = io_listen("127.0.0.1", 0, 4)
    let port3 = io_socket(lis3, 1)
    let st3 = smtp_server_store_new()
    let cfg3 = MailSrvCfg { lis: lis3, sctx: mctx, implicit_tls: 1, lmtp: 0, rej_sub: "" }
    let t3 = spawn srv_smtp_accept_one(cfg3, st3)
    mut o3 = smtp_options_default("127.0.0.1", port3)
    o3.tls_mode = mail_tls_implicit()
    o3.verify_mode = mail_verify_ca()
    o3.ca_pem_or_path = ca_pem
    o3.ca_is_mem = 1
    o3.client_cert_pem = cli_pem
    o3.client_key_pem = cli_key
    o3.auth_mech = sasl_mech_external()
    mut c3 = smtp_connect(o3)
    mut ok3 = 0
    if c3.err == 0 && c3.tls_active == 1 && c3.authenticated == 1 { ok3 = 1 }
    mut extra = 0
    if ok3 != 0 { extra = test_smtp_commands(c3, mb) }
    if ok3 != 0 { let _q3 = smtp_quit(c3) }
    let _j3 = await t3
    io_close(lis3)
    if extra == 0 { extra = test_mail_tls_info(sctx, ca_pem, srv_parsed.fingerprint_sha256) }
    io_tls_free(mctx)
    io_tls_free(sctx)
    if extra != 0 { return extra }
    if ok3 == 0 { return 807 }

    // 8d. LMTP (RFC 2033) per-recipient partial status (250 accepted, 550 rejected)
    let lis4 = io_listen("127.0.0.1", 0, 4)
    let port4 = io_socket(lis4, 1)
    let st4 = smtp_server_store_new()
    let cfg4 = MailSrvCfg { lis: lis4, sctx: 0, implicit_tls: 0, lmtp: 1, rej_sub: "bad@" }
    let t4 = spawn srv_smtp_accept_one(cfg4, st4)
    mut o4 = smtp_options_default("127.0.0.1", port4)
    o4.lmtp = 1
    o4.use_chunking = 0 // test classic DATA dot-stuffing path too
    mut c4 = smtp_connect(o4)
    mut rcpts4 = mail_str_list_new(4)
    mail_str_list_push(rcpts4, "good@local.test")
    mail_str_list_push(rcpts4, "bad@local.test")
    mut raw4 = mail_str_to_buf(mail_cat2(mail_cat2(mail_cat2(mail_cat2("Subject: LMTP", mail_crlf()), mail_crlf()), ".dotline"), mail_crlf()))
    let r4 = smtp_send_raw(c4, "sender@local.test", rcpts4, raw4.data, 0, raw4.len, smtp_send_options_default())
    let _q4 = smtp_quit(c4)
    let _j4 = await t4
    io_close(lis4)
    if r4.ok != 1 || r4.rcpt_codes[0] != 250 || r4.rcpt_codes[1] != 550 { return 808 }
    return 0
}

// ---------------------------------------------------------------------------
// 9. Live Loopback: IMAP4rev1/rev2 (STARTTLS, SASL-IR, ENABLE, COMPRESS=DEFLATE, LIST UTF-7, SELECT, APPEND LITERAL+, FETCH, ESEARCH, MOVE, IDLE)
// ---------------------------------------------------------------------------
fn srv_imap_mock(lis: int, sctx: int) -> int {
    let fd = io_net_accept(lis, 5000)
    if fd < 0 { return -1 }
    mut c = mail_conn_from_fd(fd, "127.0.0.1", 0, 5000)
    let _wg = mail_conn_write_line(c, "* OK [CAPABILITY IMAP4rev1 IMAP4rev2 STARTTLS LITERAL+ SASL-IR IDLE MOVE UIDPLUS NAMESPACE COMPRESS=DEFLATE CONDSTORE ENABLE UTF8=ACCEPT ID SPECIAL-USE UNSELECT QUOTA ESEARCH AUTH=PLAIN] Ready")
    mut line = mail_buf_new(512)
    while 1 {
        mail_buf_clear(line)
        let ln = mail_conn_read_line(c, line, 8192)
        if ln < 0 { break }
        let s = mail_buf_to_str(line)
        let sp = u8_find_byte(line.data, 0, ln, 32)
        if sp <= 0 { continue }
        let tag = str_from_u8(line.data, 0, sp)
        let rest = str_from_u8(line.data, sp + 1, ln - (sp + 1))
        let u = mail_str_upper(rest)

        if mail_str_eq(u, "CAPABILITY") != 0 {
            let _w1 = mail_conn_write_line(c, "* CAPABILITY IMAP4rev1 IMAP4rev2 STARTTLS LITERAL+ SASL-IR IDLE MOVE UIDPLUS NAMESPACE COMPRESS=DEFLATE CONDSTORE ENABLE UTF8=ACCEPT ID SPECIAL-USE UNSELECT QUOTA ESEARCH AUTH=PLAIN")
            let _w2 = mail_conn_write_line(c, mail_cat2(tag, " OK CAPABILITY completed"))
        } else if mail_str_eq(u, "STARTTLS") != 0 {
            let _w1 = mail_conn_write_line(c, mail_cat2(tag, " OK Begin TLS"))
            if mail_conn_accept_tls(c, sctx) != 0 { break }
        } else if mail_str_starts_ci(u, "AUTHENTICATE PLAIN") != 0 {
            let _w1 = mail_conn_write_line(c, mail_cat2(tag, " OK Authenticated"))
        } else if mail_str_starts_ci(u, "ID ") != 0 {
            let _w1 = mail_conn_write_line(c, mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("* ID (", mail_qt()), "name"), mail_qt()), " "), mail_qt()), "RushIMAP"), mail_qt()), ")"))
            let _w2 = mail_conn_write_line(c, mail_cat2(tag, " OK ID done"))
        } else if mail_str_starts_ci(u, "ENABLE ") != 0 {
            let _w1 = mail_conn_write_line(c, "* ENABLED IMAP4rev2 UTF8=ACCEPT")
            let _w2 = mail_conn_write_line(c, mail_cat2(tag, " OK ENABLE done"))
        } else if mail_str_eq(u, "COMPRESS DEFLATE") != 0 {
            let _w1 = mail_conn_write_line(c, mail_cat2(tag, " OK COMPRESS active"))
            mail_conn_enable_deflate(c)
        } else if mail_str_starts_ci(u, "LIST ") != 0 {
            let _w1 = mail_conn_write_line(c, mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("* LIST (", mail_bs()), "Sent) "), mail_qt()), "/"), mail_qt()), " "), mail_qt()), "&BB4EQgQ,BEAEMAQyBDsENQQ9BD0ESwQ1-"), mail_qt()))
            let _w2 = mail_conn_write_line(c, mail_cat2(tag, " OK LIST done"))
        } else if mail_str_starts_ci(u, "SELECT ") != 0 {
            let _w1 = mail_conn_write_line(c, "* 1 EXISTS")
            let _w2 = mail_conn_write_line(c, "* 1 RECENT")
            let _w3 = mail_conn_write_line(c, "* OK [UIDVALIDITY 42]")
            let _w4 = mail_conn_write_line(c, "* OK [UIDNEXT 10]")
            let _w5 = mail_conn_write_line(c, "* OK [HIGHESTMODSEQ 77]")
            let _w6 = mail_conn_write_line(c, mail_cat2(tag, " OK [READ-WRITE] SELECT done"))
        } else if mail_str_starts_ci(u, "APPEND ") != 0 {
            // Read LITERAL+ payload `{N+}`
            let op = u8_find_byte(line.data, 0, ln, 123)
            let pl = u8_find_byte(line.data, op + 1, ln, 43)
            if op >= 0 && pl > op {
                let lit_n = mail_parse_uint(line.data, op + 1, pl - (op + 1))
                mut payload = mail_buf_new(lit_n + 4)
                let _re = mail_conn_read_exact(c, payload, lit_n)
                mut tr = mail_buf_new(16)
                let _tr = mail_conn_read_line(c, tr, 64)
            }
            let _w1 = mail_conn_write_line(c, mail_cat2(tag, " OK APPEND done"))
        } else if mail_str_starts_ci(u, "UID SEARCH ") != 0 {
            let _w1 = mail_conn_write_line(c, mail_cat2(mail_cat2(mail_cat2(mail_cat2("* ESEARCH (TAG ", mail_qt()), "A"), mail_qt()), ") UID ALL 5,9"))
            let _w2 = mail_conn_write_line(c, mail_cat2(tag, " OK SEARCH done"))
        } else if mail_str_starts_ci(u, "UID FETCH ") != 0 {
            let body = "Hello IMAP!"
            mut hdr = mail_buf_new(64)
            mail_buf_push_str(hdr, "* 1 FETCH (UID 5 BODY[] {")
            mail_buf_push_int(hdr, len(body))
            mail_buf_push(hdr, 125)
            let _w1 = mail_conn_write_line(c, mail_buf_to_str(hdr))
            let _w2 = mail_conn_write_str(c, body)
            let _w3 = mail_conn_write_line(c, ")")
            let _w4 = mail_conn_write_line(c, mail_cat2(tag, " OK FETCH done"))
        } else if mail_str_starts_ci(u, "UID MOVE ") != 0 {
            let _w1 = mail_conn_write_line(c, mail_cat2(tag, " OK MOVE done"))
        } else if mail_str_eq(u, "IDLE") != 0 {
            let _w1 = mail_conn_write_line(c, "+ idling")
            let _w2 = mail_conn_write_line(c, "* 2 EXISTS")
            mail_buf_clear(line)
            let _d = mail_conn_read_line(c, line, 64)
            let _w3 = mail_conn_write_line(c, mail_cat2(tag, " OK IDLE terminated"))
        } else if mail_str_eq(u, "LOGOUT") != 0 {
            let _w1 = mail_conn_write_line(c, "* BYE logging out")
            let _w2 = mail_conn_write_line(c, mail_cat2(tag, " OK LOGOUT done"))
            break
        } else {
            let _w1 = mail_conn_write_line(c, mail_cat2(tag, " OK"))
        }
    }
    mail_conn_close(c)
    return 0
}

fn test_live_imap() -> int {
    mut ca_seed = u8_buf(32); buf_fill(ca_seed, 44)
    mut srv_seed = u8_buf(32); buf_fill(srv_seed, 55)
    mut srv_pub = u8_buf(32); ed25519_public_key(srv_seed, srv_pub)
    let ca_pem = x509_generate_self_signed_ed25519(ca_seed, "IMAP CA", "Rush", "", "", 1)
    let srv_pem = x509_generate_signed_ed25519(srv_pub, "127.0.0.1", "Rush", "localhost", "127.0.0.1", 0, ca_seed, "IMAP CA")
    let srv_key = pkcs8_encode_ed25519_pem(srv_seed)
    mut sc_b = mail_str_to_buf(srv_pem)
    mut sk_b = mail_str_to_buf(srv_key)
    let sctx = io_tls_make_mem(0, sc_b.data, sc_b.len, sk_b.data, sk_b.len)

    let lis = io_listen("127.0.0.1", 0, 4)
    let port = io_socket(lis, 1)
    let t = spawn srv_imap_mock(lis, sctx)

    mut opts = imap_options_default("127.0.0.1", port)
    opts.tls_mode = mail_tls_starttls()
    opts.verify_mode = mail_verify_ca()
    opts.ca_pem_or_path = ca_pem
    opts.ca_is_mem = 1
    mut ic = imap_connect(opts)
    if ic.err != 0 || ic.tls_active != 1 { io_close(lis); io_tls_free(sctx); return 901 }
    if imap_authenticate(ic, sasl_mech_plain(), "alice", "secret") != 0 { io_close(lis); io_tls_free(sctx); return 902 }
    let id_r = imap_id(ic, "RushMail", "0.2.0")
    if mail_str_contains_ci(id_r, "RushIMAP") == 0 { io_close(lis); io_tls_free(sctx); return 903 }

    // Activate RFC 4978 COMPRESS=DEFLATE!
    if imap_compress_deflate(ic) != 0 { io_close(lis); io_tls_free(sctx); return 904 }

    // LIST decodes Modified UTF-7 before UTF8=ACCEPT is enabled
    let mboxes = imap_list(ic, "", "*")
    if mboxes.count != 1 || mail_str_eq(mail_str_list_get(mboxes.names, 0), "Отправленные") == 0 {
        io_close(lis); io_tls_free(sctx); return 905
    }
    if mail_str_contains_ci(mail_str_list_get(mboxes.flags, 0), "Sent") == 0 {
        io_close(lis); io_tls_free(sctx); return 906
    }

    let _en = imap_enable(ic, "IMAP4rev2 UTF8=ACCEPT")
    if ic.utf8_enabled != 1 { io_close(lis); io_tls_free(sctx); return 907 }

    let st = imap_select(ic, "INBOX")
    if st.err != 0 || st.exists != 1 || st.uidvalidity != 42 || st.highestmodseq != 77 {
        io_close(lis); io_tls_free(sctx); return 908
    }

    mut msg = mail_str_to_buf(mail_cat2(mail_cat2(mail_cat2("Subject: Appended", mail_crlf()), mail_crlf()), "Body"))
    if imap_append(ic, "INBOX", mail_cat2(mail_cat2("(", mail_bs()), "Seen)"), msg.data, 0, msg.len) != 0 {
        io_close(lis); io_tls_free(sctx); return 909
    }

    let sres = imap_uid_search(ic, "ALL")
    if sres[0] != 2 || sres[1] != 5 || sres[2] != 9 { io_close(lis); io_tls_free(sctx); return 910 }

    let fres = imap_uid_fetch(ic, "5", "BODY[]")
    if fres.err != 0 || mail_str_eq(mail_buf_to_str(fres.literal), "Hello IMAP!") == 0 {
        io_close(lis); io_tls_free(sctx); return 911
    }

    if imap_uid_move(ic, "5", "Archive") != 0 { io_close(lis); io_tls_free(sctx); return 912 }

    let ev = imap_idle(ic, 2000)
    if ev.err != 0 || ev.exists != 2 { io_close(lis); io_tls_free(sctx); return 913 }

    let _lo = imap_logout(ic)
    let _j = await t
    io_close(lis)
    io_tls_free(sctx)
    return 0
}

// ---------------------------------------------------------------------------
// 10. Live Loopback: POP3 (CAPA, STLS, APOP, STAT, LIST, UIDL, RETR dot-unstuffing, TOP, DELE, RSET, QUIT)
// ---------------------------------------------------------------------------
fn srv_pop3_mock(lis: int, sctx: int) -> int {
    let fd = io_net_accept(lis, 5000)
    if fd < 0 { return -1 }
    mut c = mail_conn_from_fd(fd, "127.0.0.1", 0, 5000)
    let _wg = mail_conn_write_line(c, "+OK POP3 ready <1234.5678@rush.local>")
    mut line = mail_buf_new(256)
    while 1 {
        mail_buf_clear(line)
        let ln = mail_conn_read_line(c, line, 4096)
        if ln < 0 { break }
        let u = mail_str_upper(mail_buf_to_str(line))
        if mail_str_eq(u, "CAPA") != 0 {
            let _w = mail_conn_write_str(c, mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("+OK Capability list follows", mail_crlf()), "TOP"), mail_crlf()), "USER"), mail_crlf()), "UIDL"), mail_crlf()), "STLS"), mail_crlf()), "SASL PLAIN CRAM-MD5"), mail_crlf()), "."), mail_crlf()))
        } else if mail_str_eq(u, "STLS") != 0 {
            let _w = mail_conn_write_line(c, "+OK Begin TLS")
            if mail_conn_accept_tls(c, sctx) != 0 { break }
        } else if u == "UTF8" || u == "NOOP" || u == "USER ALICE" {
            mail_conn_write_line(c, "+OK")
        } else if u == "PASS WRONG" || mail_buf_to_str(line) == "AUTH PLAIN AGFsaWNlAHdyb25n" {
            mail_conn_write_line(c, "-ERR authentication failed")
        } else if u == "LIST 1" {
            mail_conn_write_line(c, "+OK 1 120")
        } else if u == "UIDL 1" {
            mail_conn_write_line(c, "+OK 1 uid-abc-123")
        } else if mail_str_starts_ci(u, "APOP ") != 0 {
            let _w = mail_conn_write_line(c, "+OK mailbox locked")
        } else if mail_str_eq(u, "STAT") != 0 {
            let _w = mail_conn_write_line(c, "+OK 1 120")
        } else if mail_str_eq(u, "LIST") != 0 {
            let _w = mail_conn_write_str(c, mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("+OK 1 messages", mail_crlf()), "1 120"), mail_crlf()), "."), mail_crlf()))
        } else if mail_str_eq(u, "UIDL") != 0 {
            let _w = mail_conn_write_str(c, mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("+OK", mail_crlf()), "1 uid-abc-123"), mail_crlf()), "."), mail_crlf()))
        } else if mail_str_starts_ci(u, "RETR ") != 0 {
            let _w = mail_conn_write_str(c, mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("+OK 120 octets", mail_crlf()), "Subject: Hi"), mail_crlf()), mail_crlf()), "..dot-stuffed line"), mail_crlf()), "End"), mail_crlf()), "."), mail_crlf()))
        } else if mail_str_starts_ci(u, "TOP ") != 0 {
            let _w = mail_conn_write_str(c, mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2(mail_cat2("+OK", mail_crlf()), "Subject: Hi"), mail_crlf()), mail_crlf()), "..dot-stuffed line"), mail_crlf()), "."), mail_crlf()))
        } else if mail_str_starts_ci(u, "DELE ") != 0 {
            let _w = mail_conn_write_line(c, "+OK deleted")
        } else if mail_str_eq(u, "RSET") != 0 {
            let _w = mail_conn_write_line(c, "+OK reset")
        } else if mail_str_eq(u, "QUIT") != 0 {
            let _w = mail_conn_write_line(c, "+OK bye")
            break
        } else {
            let _w = mail_conn_write_line(c, "-ERR unknown")
        }
    }
    mail_conn_close(c)
    return 0
}

fn test_live_pop3() -> int {
    mut ca_seed = u8_buf(32); buf_fill(ca_seed, 66)
    mut srv_seed = u8_buf(32); buf_fill(srv_seed, 77)
    mut srv_pub = u8_buf(32); ed25519_public_key(srv_seed, srv_pub)
    let ca_pem = x509_generate_self_signed_ed25519(ca_seed, "POP3 CA", "Rush", "", "", 1)
    let srv_pem = x509_generate_signed_ed25519(srv_pub, "127.0.0.1", "Rush", "localhost", "127.0.0.1", 0, ca_seed, "POP3 CA")
    let srv_key = pkcs8_encode_ed25519_pem(srv_seed)
    mut sc_b = mail_str_to_buf(srv_pem)
    mut sk_b = mail_str_to_buf(srv_key)
    let sctx = io_tls_make_mem(0, sc_b.data, sc_b.len, sk_b.data, sk_b.len)

    let lis = io_listen("127.0.0.1", 0, 4)
    let port = io_socket(lis, 1)
    let t = spawn srv_pop3_mock(lis, sctx)

    mut opts = pop3_options_default("127.0.0.1", port)
    opts.tls_mode = mail_tls_starttls()
    opts.verify_mode = mail_verify_ca()
    opts.ca_pem_or_path = ca_pem
    opts.ca_is_mem = 1
    mut pc = pop3_connect(opts)
    if pc.err != 0 { io_close(lis); io_tls_free(sctx); return 1001 }
    if pop3_utf8(pc) != 0 { return 2193 }
    if pop3_user_pass(pc, "alice", "wrong") != mail_err_auth() || pc.last_reply.text != "authentication failed" { return 2194 }
    if pop3_auth(pc, sasl_mech_plain(), "alice", "wrong") != mail_err_auth() || pc.last_reply.text != "authentication failed" { return 2195 }
    if pop3_apop(pc, "alice", "secret") != 0 { io_close(lis); io_tls_free(sctx); return 1002 }

    mut cs = i64_buf(2)
    if pop3_stat(pc, cs) != 0 || cs[0] != 1 || cs[1] != 120 { io_close(lis); io_tls_free(sctx); return 1003 }
    if pop3_noop(pc) != 0 || pop3_list_one(pc, 1) != 120 || pop3_uidl_one(pc, 1) != "uid-abc-123" { return 2196 }
    if pop3_list_one(pc, 2) != mail_err_server() || pop3_uidl_one(pc, 2) != "" { return 2197 }
    let lst = pop3_list(pc)
    if lst.count != 1 { io_close(lis); io_tls_free(sctx); return 1004 }
    let uids = pop3_uidl(pc)
    if uids.count != 1 || mail_str_contains_ci(mail_str_list_get(uids, 0), "uid-abc-123") == 0 {
        io_close(lis); io_tls_free(sctx); return 1005
    }
    mut body = mail_buf_new(256)
    if pop3_retr(pc, 1, body) < 0 { io_close(lis); io_tls_free(sctx); return 1006 }
    if mail_str_contains_ci(mail_buf_to_str(body), mail_cat2(mail_cat2(mail_crlf(), ".dot-stuffed line"), mail_crlf())) == 0 {
        io_close(lis); io_tls_free(sctx); return 1007
    }
    mut top_b = mail_buf_new(128)
    if pop3_top(pc, 1, 1, top_b) < 0 { io_close(lis); io_tls_free(sctx); return 1008 }
    if pop3_dele(pc, 1) != 0 { io_close(lis); io_tls_free(sctx); return 1009 }
    if pop3_rset(pc) != 0 { io_close(lis); io_tls_free(sctx); return 1010 }
    let _q = pop3_quit(pc)
    let _j = await t
    io_close(lis)
    io_tls_free(sctx)
    return 0
}

// ---------------------------------------------------------------------------
// 11. RFC 4978 Z_SYNC_FLUSH & RFC 5322 obs-zones
// ---------------------------------------------------------------------------
fn test_z_sync_flush_and_obs_dates() -> int {
    mut src = mail_str_to_buf("A0001 CAPABILITY\r\n* OK ready\r\n")
    mut enc = u8_buf(256)
    let en = mail_deflate_sync_encode(src.data, 0, src.len, enc, 0)
    if en <= 4 { return 1101 }
    // Verify canonical Z_SYNC_FLUSH trailer 00 00 ff ff
    if (enc[en - 4] & 255) != 0 || (enc[en - 3] & 255) != 0 ||
       (enc[en - 2] & 255) != 255 || (enc[en - 1] & 255) != 255 {
        return 1102
    }
    mut dec = u8_buf(256)
    mut cons = i64_buf(2)
    let dn = mail_inflate_sync_chunk(enc, 0, en, dec, 0, 256, cons)
    if dn != src.len || cons[0] != en { return 1103 }
    if mail_str_eq(str_from_u8(dec, 0, dn), mail_buf_to_str(src)) == 0 { return 1104 }

    // Also verify two concatenated Z_SYNC_FLUSH chunks decode one-by-one
    let en2 = mail_deflate_sync_encode(src.data, 0, src.len, enc, en)
    let dn1 = mail_inflate_sync_chunk(enc, 0, en + en2, dec, 0, 256, cons)
    if dn1 != src.len || cons[0] != en { return 1105 }
    let dn2 = mail_inflate_sync_chunk(enc, cons[0], (en + en2) - cons[0], dec, 0, 256, cons)
    if dn2 != src.len { return 1106 }

    // RFC 5322 §4.3 obs-zone parsing
    mut dout = i64_buf(2)
    if mail_date_parse("Thu, 17 Dec 2026 10:24:43 GMT", dout) != 0 { return 1107 }
    let gmt_ts = dout[0]
    if mail_date_parse("Thu, 17 Dec 2026 05:24:43 EST", dout) != 0 { return 1108 }
    if dout[0] != gmt_ts { return 1109 }
    if mail_date_parse("Thu, 17 Dec 2026 03:24:43 PDT", dout) != 0 { return 1110 }
    if dout[0] != gmt_ts { return 1111 }
    if mail_date_parse("Thu, 17 Dec 2026 10:24:43 Z", dout) != 0 { return 1112 }
    if dout[0] != gmt_ts { return 1113 }
    return 0
}

// ---------------------------------------------------------------------------
// 12. Multi-DKIM, Complete SPF (a/24, mx/24, ptr, macros), DMARC pct/fo, BIMI
// ---------------------------------------------------------------------------
fn test_multi_dkim_spf_bimi() -> int {
    mut raw = mail_str_to_buf(mail_cat2(mail_cat2("From: alice@example.com", mail_crlf()), mail_cat2(mail_cat2("To: bob@example.org", mail_crlf()), mail_cat2(mail_cat2("Subject: Dual", mail_crlf()), mail_cat2(mail_cat2("Date: Thu, 17 Dec 2026 14:24:43 +0000", mail_crlf()), mail_cat2(mail_cat2("Message-ID: <2@example.com>", mail_crlf()), mail_cat2(mail_crlf(), "Dual signed!")))))))
    mut seed = u8_buf(32); buf_fill(seed, 88)
    mut pub32 = u8_buf(32); ed25519_public_key(seed, pub32)
    let rsa_priv_b64 = "MIIBVAIBADANBgkqhkiG9w0BAQEFAASCAT4wggE6AgEAAkEAvEdV50W5n2LzXYMuGBJsCyp3lJiirVAxxPclTyJqO7Icpw/MNs5bVZ/aYJsm5wrsrRY+URbFFqUbV+1VofudtwIDAQABAkEAuZwZs8WpGNgT0zxfVJvUp61V9cgDl5hXeDWtMjZbRDy/bSZciIxlRFBy7FD+k3ee8tWqb1BEObnVkDiSOKqLAQIhAPRAEl5yQvBAbrU+PH46ukcicaQn+JDwEycC9WjTnJg1AiEAxVX594kKywAvRyDVK2Gr3cwdUoBfzmvO4egfONCqk7sCIDIvwBZ779khxB2ljhR5yLC5GRSbye0uByFq8DX71R9JAiAf0Jq6Y+fPjroQl6SGl/qjibL4iCXqG8uA9HGEMXAu3QIgNJNWxmMo8lBYj3MDl6W1WQhXnbjE4lfz3O9rBumH4Tg="
    let rsa_pub_b64 = "MFwwDQYJKoZIhvcNAQEBBQADSwAwSAJBALxHVedFuZ9i812DLhgSbAsqd5SYoq1QMcT3JU8iajuyHKcPzDbOW1Wf2mCbJucK7K0WPlEWxRalG1ftVaH7nbcCAwEAAQ=="
    mut rpriv_der = mail_buf_new(512)
    let rpriv_n = mail_b64_decode_str(rsa_priv_b64, rpriv_der)
    let rpriv = rsa_parse_private_der(rpriv_der.data, 0, rpriv_n)

    let signed1 = dkim_sign_rsa(raw.data, 0, raw.len, "example.com", "r1", "from:to:subject:date:message-id", rpriv, 1797503083)
    let signed2 = dkim_sign_ed25519(signed1.data, 0, signed1.len, "example.com", "ed1", "from:to:subject:date:message-id", seed, 1797503083)

    mut dns = mail_dns_new()
    mail_dns_add_txt(dns, "r1._domainkey.example.com", mail_cat2("v=DKIM1; k=rsa; p=", rsa_pub_b64))
    mail_dns_add_txt(dns, "ed1._domainkey.example.com", dkim_format_dns_ed25519(pub32))
    if dkim_verify_count(signed2.data, 0, signed2.len, dns, 1797503100) != 2 { return 1201 }
    if dkim_verify_all(signed2.data, 0, signed2.len, dns, 1797503100) != 1 { return 1202 }

    // SPF a/24, mx/24, ptr, and macro truncation/delimiters/uppercase
    mail_dns_add_txt(dns, "cidr.test", "v=spf1 a/24 -all")
    mail_dns_add_a(dns, "cidr.test", "192.0.2.10")
    if spf_check(dns, "192.0.2.99", "u@cidr.test", "h") != spf_pass() { return 1203 }
    if spf_check(dns, "192.0.3.99", "u@cidr.test", "h") != spf_fail() { return 1204 }

    mail_dns_add_txt(dns, "mxnet.test", "v=spf1 mx/24 -all")
    mail_dns_add_mx(dns, "mxnet.test", "m1.mxnet.test", 10)
    mail_dns_add_a(dns, "m1.mxnet.test", "198.51.100.1")
    if spf_check(dns, "198.51.100.200", "u@mxnet.test", "h") != spf_pass() { return 1205 }

    mail_dns_add_txt(dns, "ptrdom.test", "v=spf1 ptr -all")
    mail_dns_add_ptr(dns, "203.0.113.7", "mail.ptrdom.test")
    mail_dns_add_a(dns, "mail.ptrdom.test", "203.0.113.7")
    if spf_check(dns, "203.0.113.7", "u@ptrdom.test", "h") != spf_pass() { return 1206 }
    if spf_check(dns, "203.0.113.8", "u@ptrdom.test", "h") != spf_fail() { return 1207 }

    let m_d2 = spf_expand_macro("%{d2}", "1.2.3.4", "a+b@sub.example.com", "h", "sub.example.com")
    if mail_str_eq(m_d2, "example.com") == 0 { return 1208 }
    let m_del = spf_expand_macro("%{l+}", "1.2.3.4", "a+b@example.com", "h", "example.com")
    if mail_str_eq(m_del, "a.b") == 0 { return 1209 }
    let m_up = spf_expand_macro("%{S}", "1.2.3.4", "a@b.com", "h", "b.com")
    if mail_str_eq(m_up, "a%40b.com") == 0 { return 1210 }

    // DMARC pct & fo + BIMI
    let dm = dmarc_parse_record("v=DMARC1; p=reject; pct=50; fo=1")
    if mail_str_eq(dm.fo, "1") == 0 || dm.pct != 50 { return 1211 }
    let ds_in = dmarc_evaluate_sampled(dm, "example.com", spf_fail(), "x.com", 0, "", 20)
    if mail_str_eq(ds_in.disposition, "reject") == 0 { return 1212 }
    let ds_out = dmarc_evaluate_sampled(dm, "example.com", spf_fail(), "x.com", 0, "", 75)
    if mail_str_eq(ds_out.disposition, "quarantine") == 0 { return 1213 }

    let bimi = bimi_parse_dns("v=BIMI1; l=https://example.com/logo.svg; a=https://example.com/vmc.pem")
    if bimi.valid != 1 || mail_str_eq(bimi.logo_url, "https://example.com/logo.svg") == 0 { return 1214 }
    return 0
}

// ---------------------------------------------------------------------------
// 13. IMAP Parsers (ENVELOPE/BODYSTRUCTURE/NAMESPACE), Commands, SMTP EXPN/HELP/ORCPT, POP3 SASL
// ---------------------------------------------------------------------------
fn test_imap_parsers_and_ext() -> int {
    let q = mail_qt()
    mut eb = mail_buf_new(256)
    mail_buf_push_str(eb, "* 1 FETCH (UID 5 ENVELOPE (")
    mail_buf_push_str(eb, q); mail_buf_push_str(eb, "Thu, 17 Dec 2026 14:24:43 +0000"); mail_buf_push_str(eb, q); mail_buf_push(eb, 32)
    mail_buf_push_str(eb, q); mail_buf_push_str(eb, "Hello"); mail_buf_push_str(eb, q); mail_buf_push_str(eb, " ((")
    mail_buf_push_str(eb, q); mail_buf_push_str(eb, "Alice"); mail_buf_push_str(eb, q); mail_buf_push_str(eb, " NIL ")
    mail_buf_push_str(eb, q); mail_buf_push_str(eb, "alice"); mail_buf_push_str(eb, q); mail_buf_push(eb, 32)
    mail_buf_push_str(eb, q); mail_buf_push_str(eb, "example.com"); mail_buf_push_str(eb, q); mail_buf_push_str(eb, ")) NIL NIL ((")
    mail_buf_push_str(eb, q); mail_buf_push_str(eb, "Bob"); mail_buf_push_str(eb, q); mail_buf_push_str(eb, " NIL ")
    mail_buf_push_str(eb, q); mail_buf_push_str(eb, "bob"); mail_buf_push_str(eb, q); mail_buf_push(eb, 32)
    mail_buf_push_str(eb, q); mail_buf_push_str(eb, "example.org"); mail_buf_push_str(eb, q); mail_buf_push_str(eb, ")) NIL NIL NIL ")
    mail_buf_push_str(eb, q); mail_buf_push_str(eb, "<m1@example.com>"); mail_buf_push_str(eb, q); mail_buf_push_str(eb, "))")
    let env = imap_parse_envelope(mail_buf_to_str(eb))
    if env.valid != 1 { return 1301 }
    if mail_str_eq(env.subject, "Hello") == 0 { return 1302 }
    if mail_str_eq(env.from_addr, "alice@example.com") == 0 { return 1303 }
    if mail_str_eq(env.to_addr, "bob@example.org") == 0 { return 1304 }
    if mail_str_eq(env.message_id, "<m1@example.com>") == 0 { return 1305 }

    mut bb = mail_buf_new(256)
    mail_buf_push_str(bb, "* 1 FETCH (BODYSTRUCTURE ((")
    mail_buf_push_str(bb, q); mail_buf_push_str(bb, "TEXT"); mail_buf_push_str(bb, q); mail_buf_push(bb, 32)
    mail_buf_push_str(bb, q); mail_buf_push_str(bb, "PLAIN"); mail_buf_push_str(bb, q); mail_buf_push_str(bb, " NIL NIL NIL ")
    mail_buf_push_str(bb, q); mail_buf_push_str(bb, "7BIT"); mail_buf_push_str(bb, q); mail_buf_push_str(bb, " 12) (")
    mail_buf_push_str(bb, q); mail_buf_push_str(bb, "IMAGE"); mail_buf_push_str(bb, q); mail_buf_push(bb, 32)
    mail_buf_push_str(bb, q); mail_buf_push_str(bb, "PNG"); mail_buf_push_str(bb, q); mail_buf_push_str(bb, " NIL NIL NIL ")
    mail_buf_push_str(bb, q); mail_buf_push_str(bb, "BASE64"); mail_buf_push_str(bb, q); mail_buf_push_str(bb, " 99) ")
    mail_buf_push_str(bb, q); mail_buf_push_str(bb, "MIXED"); mail_buf_push_str(bb, q); mail_buf_push_str(bb, "))")
    let bs = imap_parse_bodystructure(mail_buf_to_str(bb))
    if bs.valid != 1 || bs.is_multipart != 1 || bs.part_count != 2 || mail_str_eq(bs.subtype, "mixed") == 0 { return 1306 }

    // SMTP EXPN, HELP, ORCPT loopback check
    let lis_s = io_listen("127.0.0.1", 0, 4)
    let port_s = io_socket(lis_s, 1)
    let st_s = smtp_server_store_new()
    let ts = spawn srv_smtp_accept_one(MailSrvCfg { lis: lis_s, sctx: 0, implicit_tls: 0, lmtp: 0, rej_sub: "" }, st_s)
    mut cs = smtp_connect(smtp_options_default("127.0.0.1", port_s))
    let exp_l = smtp_expn(cs, "team")
    let hlp = smtp_help(cs, "")
    mut sop = smtp_send_options_default()
    sop.dsn_orcpt = "orig@example.com"
    sop.dsn_notify = "FAILURE"
    mut rlist = mail_str_list_new(2)
    mail_str_list_push(rlist, "bob@example.com")
    mut smsg = mail_str_to_buf(mail_cat3("Subject: ORCPT", mail_crlf(), mail_cat2(mail_crlf(), "Test")))
    let sres = smtp_send_raw(cs, "alice@example.com", rlist, smsg.data, 0, smsg.len, sop)
    let _qs = smtp_quit(cs)
    let _js = await ts
    io_close(lis_s)
    if exp_l.count != 2 || hlp.code != 214 || sres.ok != 1 { return 1307 }
    return 0
}

// ---------------------------------------------------------------------------
// 14. Maildir Local Mailbox Storage
// ---------------------------------------------------------------------------
fn test_maildir() -> int {
    mut root_b = mail_buf_new(64)
    mail_buf_push_str(root_b, "/tmp/rush_maildir_")
    mail_buf_push_int(root_b, io_now_ms())
    mail_buf_push(root_b, 95)
    mail_buf_push_int(root_b, io_serial())
    let root = mail_buf_to_str(root_b)
    if maildir_init(root) != 0 { return 1401 }

    mut raw = mail_str_to_buf(mail_cat3("Subject: Maildir", mail_crlf(), mail_cat2(mail_crlf(), "Hello local box!")))
    let key = maildir_deliver(root, "rush.local", raw.data, 0, raw.len)
    if len(key) == 0 { return 1402 }
    let news = maildir_list_new(root)
    if news.count != 1 { return 1403 }

    let cur_name = maildir_move_to_cur(root, key, "SR")
    if len(cur_name) == 0 { return 1404 }
    if mail_str_eq(maildir_get_flags(cur_name), "RS") == 0 { return 1405 }
    let cur_name2 = maildir_set_flags(root, cur_name, "FSD")
    if mail_str_eq(maildir_get_flags(cur_name2), "DFS") == 0 { return 1406 }

    let current = maildir_list_cur(root)
    if current.count != 1 || mail_str_list_get(current, 0) != cur_name2 || maildir_list_new(root).count != 0 { return 2198 }
    mut read_b = mail_buf_new(128)
    if maildir_read(root, "cur", cur_name2, read_b) != raw.len { return 1407 }
    if mail_str_eq(mail_buf_to_str(read_b), mail_buf_to_str(raw)) == 0 { return 1408 }

    // Cleanup temp maildir
    let _u1 = io_unlink(mail_cat3(root, "/cur/", cur_name2))
    let _u2 = io_rmdir(mail_cat2(root, "/cur"))
    let _u3 = io_rmdir(mail_cat2(root, "/new"))
    let _u4 = io_rmdir(mail_cat2(root, "/tmp"))
    let _u5 = io_rmdir(root)
    return 0
}

// ---------------------------------------------------------------------------
// 15. Sieve (RFC 5228) & ManageSieve Client (RFC 5804)
// ---------------------------------------------------------------------------
fn srv_msieve_mock(lis: int, sctx: int) -> int {
    let fd = io_net_accept(lis, 5000)
    if fd < 0 { return -1 }
    mut c = mail_conn_from_fd(fd, "127.0.0.1", 0, 5000)
    let q = mail_qt()
    let _c1 = mail_conn_write_line(c, mail_cat4(q, "IMPLEMENTATION", q, mail_cat4(" ", q, "RushSieve", q)))
    let _c2 = mail_conn_write_line(c, mail_cat4(q, "SIEVE", q, mail_cat4(" ", q, "fileinto reject imap4flags", q)))
    let _c3 = mail_conn_write_line(c, mail_cat4(q, "SASL", q, mail_cat4(" ", q, "PLAIN", q)))
    let _c4 = mail_conn_write_line(c, mail_cat3(q, "STARTTLS", q))
    let _c5 = mail_conn_write_line(c, "OK")
    mut line = mail_buf_new(512)
    mut saved = ""
    while 1 {
        mail_buf_clear(line)
        let ln = mail_conn_read_line(c, line, 8192)
        if ln < 0 { break }
        let u = mail_str_upper(mail_buf_to_str(line))
        if mail_str_eq(u, "STARTTLS") != 0 {
            let _w = mail_conn_write_line(c, "OK Begin TLS")
            if mail_conn_accept_tls(c, sctx) != 0 { break }
            let _r1 = mail_conn_write_line(c, mail_cat4(q, "SIEVE", q, mail_cat2(" ", mail_cat3(q, "fileinto reject", q))))
            let _r2 = mail_conn_write_line(c, "OK")
        } else if mail_str_starts_ci(u, "AUTHENTICATE ") != 0 {
            let _w = mail_conn_write_line(c, "OK Authenticated")
        } else if mail_str_starts_ci(u, "PUTSCRIPT ") != 0 {
            let op = u8_find_byte(line.data, 0, ln, 123)
            let pl = u8_find_byte(line.data, op + 1, ln, 43)
            let sz = mail_parse_uint(line.data, op + 1, pl - (op + 1))
            mut pb = mail_buf_new(sz + 4)
            let _re = mail_conn_read_exact(c, pb, sz)
            saved = mail_buf_to_str(pb)
            mut nl = mail_buf_new(16)
            let _nl = mail_conn_read_line(c, nl, 64)
            let _w = mail_conn_write_line(c, "OK PUTSCRIPT ok")
        } else if mail_str_starts_ci(u, "CHECKSCRIPT ") != 0 {
            let op = u8_find_byte(line.data, 0, ln, 123)
            let pl = u8_find_byte(line.data, op + 1, ln, 43)
            let sz = mail_parse_uint(line.data, op + 1, pl - (op + 1))
            mut pb = mail_buf_new(sz + 4)
            let _re = mail_conn_read_exact(c, pb, sz)
            mut nl = mail_buf_new(16)
            let _nl = mail_conn_read_line(c, nl, 64)
            let _w = mail_conn_write_line(c, "OK CHECKSCRIPT ok")
        } else if mail_str_starts_ci(u, "GETSCRIPT ") != 0 {
            mut hdr = mail_buf_new(32)
            mail_buf_push(hdr, 123); mail_buf_push_int(hdr, len(saved)); mail_buf_push(hdr, 125)
            let _w1 = mail_conn_write_line(c, mail_buf_to_str(hdr))
            let _w2 = mail_conn_write_line(c, saved)
            let _w3 = mail_conn_write_line(c, "OK")
        } else if mail_str_eq(u, "LISTSCRIPTS") != 0 {
            let _w1 = mail_conn_write_line(c, mail_cat4(q, "main", q, " ACTIVE"))
            let _w2 = mail_conn_write_line(c, "OK")
        } else if mail_str_starts_ci(u, "SETACTIVE ") != 0 || mail_str_starts_ci(u, "HAVESPACE ") != 0 || mail_str_starts_ci(u, "DELETESCRIPT ") != 0 {
            let _w = mail_conn_write_line(c, "OK")
        } else if mail_str_eq(u, "LOGOUT") != 0 {
            let _w = mail_conn_write_line(c, "OK Bye")
            break
        } else {
            let _w = mail_conn_write_line(c, "OK")
        }
    }
    mail_conn_close(c)
    return 0
}

fn test_sieve_and_managesieve() -> int {
    let q = mail_qt()
    mut rb = mail_buf_new(256)
    mail_buf_push_str(rb, "require ["); mail_buf_push_str(rb, q); mail_buf_push_str(rb, "fileinto"); mail_buf_push_str(rb, q)
    mail_buf_push_str(rb, ", "); mail_buf_push_str(rb, q); mail_buf_push_str(rb, "imap4flags"); mail_buf_push_str(rb, q); mail_buf_push_str(rb, "]; ")
    mail_buf_push_str(rb, "if allof (header :matches "); mail_buf_push_str(rb, q); mail_buf_push_str(rb, "Subject"); mail_buf_push_str(rb, q)
    mail_buf_push(rb, 32); mail_buf_push_str(rb, q); mail_buf_push_str(rb, "[VIP]*"); mail_buf_push_str(rb, q)
    mail_buf_push_str(rb, ", address :domain :is "); mail_buf_push_str(rb, q); mail_buf_push_str(rb, "From"); mail_buf_push_str(rb, q)
    mail_buf_push(rb, 32); mail_buf_push_str(rb, q); mail_buf_push_str(rb, "boss.com"); mail_buf_push_str(rb, q)
    mail_buf_push_str(rb, ") { addflag "); mail_buf_push_str(rb, q); mail_buf_push_str(rb, "Flagged"); mail_buf_push_str(rb, q)
    mail_buf_push_str(rb, "; fileinto "); mail_buf_push_str(rb, q); mail_buf_push_str(rb, "Priority"); mail_buf_push_str(rb, q); mail_buf_push_str(rb, "; stop; }")
    let rule = mail_buf_to_str(rb)
    mut msg = mail_str_to_buf(mail_cat4("From: ceo@boss.com", mail_crlf(), "Subject: [VIP] Urgent", mail_cat3(mail_crlf(), mail_crlf(), "Hi")))
    let res = sieve_eval(rule, "ceo@boss.com", "me@rush.dev", msg.data, 0, msg.len)
    if mail_str_eq(res.action, "fileinto") == 0 || mail_str_eq(res.target, "Priority") == 0 { return 1501 }
    if mail_str_eq(res.flags, "Flagged") == 0 || res.stopped != 1 { return 1502 }

    let size_rule = "if size :over 1K { discard; }"
    let sr = sieve_eval(size_rule, "a@b.com", "c@d.com", msg.data, 0, msg.len)
    if mail_str_eq(sr.action, "keep") == 0 { return 1503 }

    // Live ManageSieve loopback with STARTTLS
    mut ca_seed = u8_buf(32); buf_fill(ca_seed, 91)
    mut srv_seed = u8_buf(32); buf_fill(srv_seed, 92)
    mut srv_pub = u8_buf(32); ed25519_public_key(srv_seed, srv_pub)
    let ca_pem = x509_generate_self_signed_ed25519(ca_seed, "Sieve CA", "Rush", "", "", 1)
    let srv_pem = x509_generate_signed_ed25519(srv_pub, "127.0.0.1", "Rush", "localhost", "127.0.0.1", 0, ca_seed, "Sieve CA")
    let srv_key = pkcs8_encode_ed25519_pem(srv_seed)
    mut sc_b = mail_str_to_buf(srv_pem)
    mut sk_b = mail_str_to_buf(srv_key)
    let sctx = io_tls_make_mem(0, sc_b.data, sc_b.len, sk_b.data, sk_b.len)

    let lis = io_listen("127.0.0.1", 0, 4)
    let port = io_socket(lis, 1)
    let t = spawn srv_msieve_mock(lis, sctx)
    mut mc = msieve_connect("127.0.0.1", port, mail_tls_starttls(), mail_verify_ca(), ca_pem, 1, 5000)
    if mc.err != 0 || mc.tls_active != 1 { io_close(lis); io_tls_free(sctx); return 1504 }
    if msieve_authenticate(mc, sasl_mech_plain(), "alice", "secret") != 0 { io_close(lis); io_tls_free(sctx); return 1505 }
    if msieve_havespace(mc, "main", 64) != 0 { io_close(lis); io_tls_free(sctx); return 1506 }
    if msieve_checkscript(mc, rule) != 0 { io_close(lis); io_tls_free(sctx); return 1507 }
    if msieve_putscript(mc, "main", size_rule) != 0 { io_close(lis); io_tls_free(sctx); return 1508 }
    if msieve_setactive(mc, "main") != 0 { io_close(lis); io_tls_free(sctx); return 1509 }
    mut got_s = mail_buf_new(128)
    if msieve_getscript(mc, "main", got_s) != 0 { io_close(lis); io_tls_free(sctx); return 1510 }
    if mail_str_eq(mail_buf_to_str(got_s), size_rule) == 0 { io_close(lis); io_tls_free(sctx); return 1511 }
    let lst = msieve_listscripts(mc)
    if lst.count != 1 { io_close(lis); io_tls_free(sctx); return 1512 }
    if msieve_deletescript(mc, "main") != 0 { io_close(lis); io_tls_free(sctx); return 1513 }
    let _lo = msieve_logout(mc)
    let _j = await t
    io_close(lis)
    io_tls_free(sctx)
    return 0
}

// ---------------------------------------------------------------------------
// 16. Live Loopback HTTPS JMAP Core & Mail (RFC 8620 / RFC 8621)
// ---------------------------------------------------------------------------
fn srv_jmap_mock(lis: int, sctx: int) -> int {
    let q = mail_qt()
    mut sb = mail_buf_new(256)
    mail_buf_push_str(sb, "{"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, "apiUrl"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, ":")
    mail_buf_push_str(sb, q); mail_buf_push_str(sb, "/jmap"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, ",")
    mail_buf_push_str(sb, q); mail_buf_push_str(sb, "state"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, ":")
    mail_buf_push_str(sb, q); mail_buf_push_str(sb, "s1"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, ",")
    mail_buf_push_str(sb, q); mail_buf_push_str(sb, "primaryAccounts"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, ":{")
    mail_buf_push_str(sb, q); mail_buf_push_str(sb, "urn:ietf:params:jmap:mail"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, ":")
    mail_buf_push_str(sb, q); mail_buf_push_str(sb, "acc1"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, "},")
    mail_buf_push_str(sb, q); mail_buf_push_str(sb, "capabilities"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, ":{")
    mail_buf_push_str(sb, q); mail_buf_push_str(sb, "urn:ietf:params:jmap:mail"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, ":{},")
    mail_buf_push_str(sb, q); mail_buf_push_str(sb, "urn:ietf:params:jmap:submission"); mail_buf_push_str(sb, q); mail_buf_push_str(sb, ":{}}}")
    let sess_full = mail_buf_to_str(sb)

    mut ab = mail_buf_new(256)
    mail_buf_push_str(ab, "{"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, "sessionState"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, ":")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "s2"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, ",")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "methodResponses"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, ":[[")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "Email/query"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, ",{")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "ids"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, ":[")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "e1"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, "]},")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "q1"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, "],[")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "Email/get"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, ",{")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "list"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, ":[{")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "id"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, ":")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "e1"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, "}]},")
    mail_buf_push_str(ab, q); mail_buf_push_str(ab, "g1"); mail_buf_push_str(ab, q); mail_buf_push_str(ab, "]]}")
    let api_done = mail_buf_to_str(ab)

    mut req_i = 0
    while req_i < 2 {
        let fd = io_net_accept(lis, 5000)
        if fd < 0 { return -1 }
        mut c = mail_conn_from_fd(fd, "127.0.0.1", 0, 5000)
        if mail_conn_accept_tls(c, sctx) != 0 { mail_conn_close(c); return -1 }
        mut l = mail_buf_new(512)
        let _rline = mail_conn_read_line(c, l, 4096)
        let req_line = mail_buf_to_str(l)
        mut cl = 0
        while 1 {
            mail_buf_clear(l)
            let hl = mail_conn_read_line(c, l, 4096)
            if hl <= 0 { break }
            let hs = mail_buf_to_str(l)
            if mail_str_starts_ci(hs, "content-length:") != 0 {
                cl = mail_str_parse_uint(mail_str_trim(str_from_u8(l.data, 15, hl - 15)))
            }
        }
        if cl > 0 {
            mut b = mail_buf_new(cl + 4)
            let _re = mail_conn_read_exact(c, b, cl)
        }
        mut resp_body = api_done
        if mail_str_contains_ci(req_line, "well-known") != 0 { resp_body = sess_full }
        mut hdr = mail_buf_new(128)
        mail_buf_push_str(hdr, "HTTP/1.1 200 OK"); mail_buf_push_crlf(hdr)
        mail_buf_push_str(hdr, "Content-Type: application/json"); mail_buf_push_crlf(hdr)
        mail_buf_push_str(hdr, "Content-Length: "); mail_buf_push_int(hdr, len(resp_body)); mail_buf_push_crlf(hdr)
        mail_buf_push_str(hdr, "Connection: close"); mail_buf_push_crlf(hdr)
        mail_buf_push_crlf(hdr)
        mail_buf_push_str(hdr, resp_body)
        let _w = mail_conn_write_all(c, hdr.data, 0, hdr.len)
        mail_conn_close(c)
        req_i += 1
    }
    return 0
}

fn test_live_jmap() -> int {
    mut ca_seed = u8_buf(32); buf_fill(ca_seed, 101)
    mut srv_seed = u8_buf(32); buf_fill(srv_seed, 102)
    mut srv_pub = u8_buf(32); ed25519_public_key(srv_seed, srv_pub)
    let ca_pem = x509_generate_self_signed_ed25519(ca_seed, "JMAP CA", "Rush", "", "", 1)
    let srv_pem = x509_generate_signed_ed25519(srv_pub, "127.0.0.1", "Rush", "localhost", "127.0.0.1", 0, ca_seed, "JMAP CA")
    let srv_key = pkcs8_encode_ed25519_pem(srv_seed)
    mut sc_b = mail_str_to_buf(srv_pem)
    mut sk_b = mail_str_to_buf(srv_key)
    let sctx = io_tls_make_mem(0, sc_b.data, sc_b.len, sk_b.data, sk_b.len)

    let lis = io_listen("127.0.0.1", 0, 8)
    let port = io_socket(lis, 1)
    let t = spawn srv_jmap_mock(lis, sctx)

    mut jc = jmap_client_new("127.0.0.1", port, 1, "jmap-tok-123")
    jc.verify_mode = mail_verify_ca()
    jc.ca_pem = ca_pem
    jc.ca_is_mem = 1

    let sess = jmap_get_session(jc, "/.well-known/jmap")
    if sess.valid != 1 || mail_str_eq(sess.primary_mail_account, "acc1") == 0 {
        io_close(lis); io_tls_free(sctx); return 1601
    }
    if sess.has_mail != 1 || sess.has_submission != 1 {
        io_close(lis); io_tls_free(sctx); return 1602
    }

    mut req = jmap_req_new()
    jmap_call_email_query(req, sess.primary_mail_account, "", "", 10, "q1")
    jmap_call_email_get(req, sess.primary_mail_account, "", "q1", "", "g1")
    jmap_call_submission_set(req, sess.primary_mail_account, "id1", "e1", "s1")
    let built_j = jmap_req_build(req)
    if mail_str_contains_ci(built_j, "#ids") == 0 {
        io_close(lis); io_tls_free(sctx); return 1603
    }
    let resp = jmap_execute(jc, sess.api_url, req)
    let _j = await t
    io_close(lis)
    io_tls_free(sctx)
    if resp.err != 0 || mail_str_eq(resp.session_state, "s2") == 0 { return 1604 }
    if jmap_response_has_call(resp, "q1") == 0 || jmap_response_has_call(resp, "g1") == 0 { return 1605 }
    return 0
}

fn mail_run_all_tests() -> int {
    mut rc = test_core(); if rc != 0 { return rc }
    rc = test_idna_and_utf7(); if rc != 0 { return rc }
    rc = test_addresses(); if rc != 0 { return rc }
    rc = test_headers(); if rc != 0 { return rc }
    rc = test_mime_and_message(); if rc != 0 { return rc }
    rc = test_sasl(); if rc != 0 { return rc }
    rc = test_auth_security_rfcs(); if rc != 0 { return rc }
    rc = test_mail_local_state(); if rc != 0 { return rc }
    rc = test_imap_commands(); if rc != 0 { return rc }
    rc = test_live_smtp(); if rc != 0 { return rc }
    rc = test_live_imap(); if rc != 0 { return rc }
    rc = test_live_pop3(); if rc != 0 { return rc }
    rc = test_z_sync_flush_and_obs_dates(); if rc != 0 { return rc }
    rc = test_multi_dkim_spf_bimi(); if rc != 0 { return rc }
    rc = test_imap_parsers_and_ext(); if rc != 0 { return rc }
    rc = test_maildir(); if rc != 0 { return rc }
    rc = test_sieve_and_managesieve(); if rc != 0 { return rc }
    rc = test_live_jmap(); if rc != 0 { return rc }
    rc = test_builder_refuses_lines(); if rc != 0 { return rc }
    rc = test_builder_headers(); if rc != 0 { return rc }
    rc = test_tree_and_keys(); if rc != 0 { return rc }
    return test_small_encoders()
}

// Text with a line end inside, the way a header is smuggled in
fn with_line(s: str) -> str {
    mut b = mail_buf_new(64)
    mail_buf_push_str(b, s)
    mail_buf_push_crlf(b)
    mail_buf_push_str(b, "X-Evil: 1")
    return mail_buf_to_str(b)
}

fn test_builder_refuses_lines() -> int {
    let d = u8_buf(4)
    for k in irange(0, 13) {
        mut b = mail_builder_new()
        let _f = mail_set_from(b, "A", "a@example.com")
        let _t = mail_add_to(b, "B", "b@example.com")
        mail_set_text(b, "body")
        mut rc = 0
        if k == 1 { rc = mail_add_calendar(b, "BEGIN:VCALENDAR", with_line("REQUEST")) }
        if k == 2 { rc = mail_add_attachment(b, "f.bin", with_line("application/pdf"), d, 0, 4) }
        if k == 3 { rc = mail_add_attachment(b, with_line("f.bin"), "application/pdf", d, 0, 4) }
        if k == 4 { rc = mail_add_inline(b, with_line("c1"), "f.png", "image/png", d, 0, 4) }
        if k == 5 { rc = mail_add_inline(b, "c1", with_line("f.png"), "image/png", d, 0, 4) }
        if k == 6 { rc = mail_add_inline(b, "c1", "f.png", with_line("image/png"), d, 0, 4) }
        if k == 7 { rc = mail_add_header(b, "X-A", with_line("v")) }
        if k == 8 { rc = mail_add_header(b, with_line("X-A"), "v") }
        if k == 9 { rc = mail_set_reply_to(b, with_line("R"), "r@example.com") }
        if k == 10 { rc = mail_set_message_id(b, with_line("<1@x>")) }
        if k == 11 { rc = mail_set_reply_headers(b, "<1@x>", with_line("<0@x>")) }
        if k == 12 { rc = mail_set_reply_headers(b, with_line("<1@x>"), "") }
        let built = mail_build(b)
        if k == 0 && (rc != 0 || built.err != 0) { return 1700 }
        if k > 0 && (rc != mail_err_injection() || built.err != mail_err_injection() || built.raw.len != 0) { return 1700 + k }
    }
    mut b = mail_builder_new()
    if mail_set_list_unsubscribe(b, with_line("https://x"), "") != mail_err_injection() { return 1720 }
    return 0
}

fn test_builder_headers() -> int {
    mut b = mail_builder_new()
    let _f = mail_set_from(b, "Alice", "alice@example.com")
    let _t = mail_add_to(b, "Bob", "bob@example.com")
    mail_set_text(b, "Привет")
    mail_set_date_now(b)
    mail_set_allow_8bit(b, 1)
    mail_set_smtputf8(b, 1)
    if mail_set_reply_to(b, "Desk", "desk@example.com") != 0 || mail_set_message_id(b, "<77@example.com>") != 0 { return 1801 }
    if mail_set_reply_headers(b, "<1@example.com>", "<0@example.com> <1@example.com>") != 0 { return 1802 }
    if mail_add_header(b, "X-Ticket", "42") != 0 { return 1803 }
    if mail_set_list_unsubscribe(b, "https://example.com/u", "mailto:u@example.com") != 0 { return 1804 }
    mail_add_calendar(b, "BEGIN:VCALENDAR", "CANCEL")
    if mail_add_attachment_file(b, "/dev/null/none", "a", "b/c") != mail_err_read() { return 1805 }
    let built = mail_build(b)
    if built.err != 0 || built.uses_smtputf8 != 1 || built.uses_8bit != 1 || built.message_id != "<77@example.com>" { return 1806 }
    let wire = mail_buf_to_str(built.raw)
    if mail_str_contains_ci(wire, "text/calendar") == 0 || mail_str_contains_ci(wire, "method=CANCEL") == 0 { return 1807 }

    let p = mail_parse_message(built.raw.data, 0, built.raw.len)
    if p.err != 0 || mail_parsed_message_id(p) != "<77@example.com>" { return 1808 }
    if mail_str_contains_ci(mail_parsed_to(p), "bob@example.com") == 0 { return 1809 }
    if mail_headers_get_unfolded(p.headers, "In-Reply-To") != "<1@example.com>" { return 1810 }
    if mail_headers_get_unfolded(p.headers, "References") != "<0@example.com> <1@example.com>" { return 1811 }
    if mail_headers_get_unfolded(p.headers, "X-Ticket") != "42" { return 1812 }
    if mail_headers_get_unfolded(p.headers, "List-Unsubscribe") != "<mailto:u@example.com>, <https://example.com/u>" { return 1813 }
    if mail_headers_get_unfolded(p.headers, "List-Unsubscribe-Post") != "List-Unsubscribe=One-Click" { return 1814 }
    if mail_str_contains_ci(mail_headers_get_unfolded(p.headers, "Reply-To"), "desk@example.com") == 0 { return 1815 }

    mut h = mail_headers_new()
    if mail_headers_set_list_id(h, "News", "news.example.com") != 0 || mail_headers_set_auto_submitted(h, "auto-replied") != 0 { return 1816 }
    if mail_headers_set_list_id(h, "", "news.example.com") != 0 || mail_headers_count(h) != 2 { return 1817 }
    if mail_headers_get_unfolded(h, "List-Id") != "<news.example.com>" { return 1818 }
    return 0
}

fn test_tree_and_keys() -> int {
    mut b = mail_builder_new()
    let _f = mail_set_from(b, "A", "a@example.com")
    let _t = mail_add_to(b, "B", "b@example.com")
    mail_set_text(b, "plain")
    mail_set_html(b, "<p>html</p>")
    let d = u8_buf(5)
    mail_add_attachment(b, "f.bin", "application/pdf", d, 0, 5)
    let built = mail_build(b)
    // mixed { alternative { plain, html }, attachment }
    let t = mime_parse_tree(built.raw.data, 0, built.raw.len)
    if mime_tree_err(t) != 0 || mime_tree_count(t) != 5 { return 1901 }
    if mime_tree_depth(t, 0) != 0 || mime_tree_depth(t, 1) != 1 || mime_tree_depth(t, 2) != 2 || mime_tree_depth(t, 4) != 1 { return 1902 }
    if mail_str_eq(mime_tree_cte(t, 4), "base64") == 0 { return 1903 }

    // The keys of the DKIM test as PEM, with and without the wrapping
    let priv = "MIIBVAIBADANBgkqhkiG9w0BAQEFAASCAT4wggE6AgEAAkEAvEdV50W5n2LzXYMuGBJsCyp3lJiirVAxxPclTyJqO7Icpw/MNs5bVZ/aYJsm5wrsrRY+URbFFqUbV+1VofudtwIDAQABAkEAuZwZs8WpGNgT0zxfVJvUp61V9cgDl5hXeDWtMjZbRDy/bSZciIxlRFBy7FD+k3ee8tWqb1BEObnVkDiSOKqLAQIhAPRAEl5yQvBAbrU+PH46ukcicaQn+JDwEycC9WjTnJg1AiEAxVX594kKywAvRyDVK2Gr3cwdUoBfzmvO4egfONCqk7sCIDIvwBZ779khxB2ljhR5yLC5GRSbye0uByFq8DX71R9JAiAf0Jq6Y+fPjroQl6SGl/qjibL4iCXqG8uA9HGEMXAu3QIgNJNWxmMo8lBYj3MDl6W1WQhXnbjE4lfz3O9rBumH4Tg="
    let pub = "MFwwDQYJKoZIhvcNAQEBBQADSwAwSAJBALxHVedFuZ9i812DLhgSbAsqd5SYoq1QMcT3JU8iajuyHKcPzDbOW1Wf2mCbJucK7K0WPlEWxRalG1ftVaH7nbcCAwEAAQ=="
    mut der = mail_buf_new(512)
    let pn = mail_b64_decode_str(priv, der)
    let sk = rsa_parse_private_pem(pem_encode("PRIVATE KEY", der.data, 0, pn))
    let raw = asn1_read_tlv(der.data, 26, pn) // the RSAPrivateKey inside
    let sk1 = rsa_parse_private_pem(pem_encode("RSA PRIVATE KEY", der.data, 26, raw.next_off - 26))
    if sk.valid != 1 || sk.mod_bytes != 64 || sk1.valid != 1 || sk1.mod_bytes != 64 { return 1904 }
    mut pder = mail_buf_new(256)
    let kn = mail_b64_decode_str(pub, pder)
    let pk = rsa_parse_public_pem(pem_encode("PUBLIC KEY", pder.data, 0, kn))
    if pk.valid != 1 || pk.mod_bytes != 64 { return 1905 }
    if rsa_parse_public_pem(pem_encode("CERTIFICATE", pder.data, 0, kn)).valid != 0 || rsa_parse_private_pem("").valid != 0 { return 1906 }
    if rsa_parse_public_pem(pem_encode("PUBLIC KEY", pder.data, 0, kn - 1)).valid != 0 { return 1907 }
    return 0
}

fn test_small_encoders() -> int {
    if mail_bnot32(0) != 4294967295 || mail_bnot32(-1) != 0 { return 2001 }
    let n = mail_str_to_buf("-120x+7")
    if mail_parse_int(n.data, 0, 4) != -120 || mail_parse_int(n.data, 5, 2) != 7 || mail_parse_int(n.data, 0, 5) != 0 { return 2002 }
    if mail_parse_int(n.data, 0, 0) != 0 || mail_parse_int(n.data, -1, 2) != 0 || mail_parse_int(n.data, 0, 99) != 0 { return 2003 }
    let e = mail_str_to_buf("aGk=")
    mut out = u8_buf(8)
    if mail_b64_decode_into(e.data, 0, 4, out, 3) != 2 || out[3] != 104 || out[4] != 105 { return 2004 }

    if sasl_parse_mech(" scram-sha-256-plus ") != 6 || sasl_parse_mech("SCRAM-SHA-1") != 0 || sasl_parse_mech("anonymous") != 10 { return 2005 }
    if sasl_anonymous_encode("me") != mail_b64_encode_str("me") || sasl_anonymous_encode("") == "" { return 2006 }
    if spf_result_name(3) != "fail" || spf_result_name(0) != "none" || spf_result_name(6) != "permerror" { return 2007 }

    let q = mail_qt()
    let json = mail_cat2(mail_cat2(mail_cat2(mail_cat2("{", q), "unread"), q), ":-12,")
    if jmap_json_get_int(json, "unread") != -12 || jmap_json_get_int(json, "total") != 0 { return 2008 }
    return 0
}


// Single quotes stand for wire double quotes in IMAP and JSON fixtures.
fn mt_wire(text: str) -> str {
    mut b = mail_str_to_buf(text)
    for i in 0..b.len {
        if b.data[i] == 39 { b.data[i] = 34 }
    }
    return mail_buf_to_str(b)
}

// The client chooses its tag. Check every other byte of the request, then
// send the untagged data (if any) and the matching completion together.
fn mt_imap_step(mut c: MailConn, want: str, data: str) -> int {
    mut line = mail_buf_new(128)
    let n = mail_conn_read_line(c, line, 4096)
    if n <= 0 { return 0 }
    let sp = u8_find_byte(line.data, 0, n, 32)
    if sp <= 0 || str_from_u8(line.data, sp + 1, n - sp - 1) != mt_wire(want) { return 0 }
    let tag = str_from_u8(line.data, 0, sp)
    mut response = mail_cat2(tag, " OK done")
    if len(data) > 0 { response = mail_cat3(mt_wire(data), mail_crlf(), response) }
    return mail_conn_write_line(c, response) >= 0
}

fn mt_imap_script(mut c: MailConn) -> int {
    let caps = "* CAPABILITY IMAP4rev1 NAMESPACE QUOTA UIDPLUS MOVE UNSELECT CONDSTORE SORT THREAD=REFERENCES"
    if mail_conn_write_line(c, "* OK ready") < 0 { return 2100 }
    if mt_imap_step(c, "CAPABILITY", caps) == 0 { return 2101 }
    if mt_imap_step(c, "LOGIN 'alice' 'test'", "") == 0 { return 2102 }
    if mt_imap_step(c, "CAPABILITY", caps) == 0 { return 2103 }
    if mt_imap_step(c, "NAMESPACE", "* NAMESPACE (('home/' '/')) NIL NIL") == 0 { return 2104 }
    if mt_imap_step(c, "CREATE 'Old Box'", "") == 0 { return 2105 }
    if mt_imap_step(c, "RENAME 'Old Box' 'New Box'", "") == 0 { return 2106 }
    if mt_imap_step(c, "SUBSCRIBE 'New Box'", "") == 0 { return 2107 }
    if mt_imap_step(c, "LIST '' '*' RETURN (STATUS (MESSAGES))", "* LIST () '/' 'New Box'") == 0 { return 2108 }
    if mt_imap_step(c, "STATUS 'INBOX' (MESSAGES UNSEEN)", "* STATUS INBOX (MESSAGES 4 UNSEEN 2)") == 0 { return 2109 }
    if mt_imap_step(c, "GETQUOTAROOT 'INBOX'", "* QUOTA user (STORAGE 2 99)") == 0 { return 2110 }
    if mt_imap_step(c, "GETQUOTA 'user'", "* QUOTA user (STORAGE 3 99)") == 0 { return 2111 }
    if mt_imap_step(c, "EXAMINE 'INBOX'", "* 4 EXISTS") == 0 { return 2112 }
    if mt_imap_step(c, "SEARCH UNSEEN", "* SEARCH 2 4") == 0 { return 2113 }
    if mt_imap_step(c, "FETCH 2 (UID)", "* 2 FETCH (UID 17)") == 0 { return 2114 }
    if mt_imap_step(c, "UID SORT (DATE) UTF-8 ALL", "* SORT 17 12") == 0 { return 2115 }
    if mt_imap_step(c, "UID THREAD REFERENCES UTF-8 ALL", "* THREAD (12 17)") == 0 { return 2116 }
    if mt_imap_step(c, "UNSELECT", "") == 0 { return 2117 }
    if mt_imap_step(c, "SELECT 'INBOX'", "* 4 EXISTS") == 0 { return 2118 }
    if mt_imap_step(c, "STORE 2 +FLAGS (blue)", "") == 0 { return 2119 }
    if mt_imap_step(c, "UID STORE 17 (UNCHANGEDSINCE 3) -FLAGS (blue)", "") == 0 { return 2120 }
    if mt_imap_step(c, "COPY 2 'New Box'", "") == 0 { return 2121 }
    if mt_imap_step(c, "UID COPY 17 'New Box'", "") == 0 { return 2122 }
    if mt_imap_step(c, "MOVE 4 'New Box'", "") == 0 { return 2123 }
    if mt_imap_step(c, "UID EXPUNGE 17", "") == 0 { return 2124 }
    if mt_imap_step(c, "EXPUNGE", "") == 0 { return 2125 }
    if mt_imap_step(c, "CLOSE", "") == 0 { return 2126 }
    if mt_imap_step(c, "UNSUBSCRIBE 'New Box'", "") == 0 { return 2127 }
    if mt_imap_step(c, "DELETE 'New Box'", "") == 0 { return 2128 }
    if mt_imap_step(c, "NOOP", "") == 0 { return 2129 }
    if mt_imap_step(c, "LOGOUT", "* BYE") == 0 { return 2130 }
    return 0
}

fn srv_imap_script(lis: int) -> int {
    let fd = io_net_accept(lis, 5000)
    if fd < 0 { return 2131 }
    mut conn = mail_conn_from_fd(fd, "127.0.0.1", 0, 5000)
    let rc = mt_imap_script(conn)
    mail_conn_close(conn)
    return rc
}

fn mt_imap_session(mut c: ImapClient) -> int {
    if imap_login(c, with_line("alice"), "test") != mail_err_injection() { return 2140 }
    if imap_login(c, "alice", "test") != mail_ok() { return 2141 }
    let ns = imap_namespace(c)
    if ns.personal != "home/" || ns.delimiter != "/" || ns.shared != "" { return 2142 }
    if imap_create(c, "Old Box") != 0 || imap_rename(c, "Old Box", "New Box") != 0 { return 2143 }
    if imap_subscribe(c, "New Box") != 0 { return 2144 }
    let boxes = imap_list_status(c, "", "*", "MESSAGES")
    if boxes.count != 1 || mail_str_list_get(boxes, 0) != mt_wire("* LIST () '/' 'New Box'") { return 2145 }
    let state = imap_status(c, "INBOX", "MESSAGES UNSEEN")
    if state.err != 0 || state.messages != 4 || state.unseen != 2 { return 2146 }
    if imap_getquotaroot(c, "INBOX") != "* QUOTA user (STORAGE 2 99)" { return 2147 }
    if imap_getquota(c, "user") != "* QUOTA user (STORAGE 3 99)" { return 2148 }
    let ro = imap_examine(c, "INBOX")
    if ro.err != 0 || ro.read_only != 1 || ro.exists != 4 { return 2149 }
    let found = imap_search(c, "UNSEEN")
    if found[0] != 2 || found[1] != 2 || found[2] != 4 { return 2150 }
    let msg = imap_fetch(c, "2", "(UID)")
    if msg.err != 0 || mail_str_list_get(msg.lines, 0) != "* 2 FETCH (UID 17)" { return 2151 }
    let sorted = imap_sort(c, "DATE", "UTF-8", "ALL")
    if sorted[0] != 2 || sorted[1] != 17 || sorted[2] != 12 { return 2152 }
    if imap_thread(c, "REFERENCES", "UTF-8", "ALL") != "* THREAD (12 17)" { return 2153 }
    if imap_unselect(c) != 0 || imap_select(c, "INBOX").read_only != 0 { return 2154 }
    if imap_store(c, "2", "+FLAGS", "(blue)") != 0 { return 2155 }
    if imap_uid_store(c, "17", "-FLAGS", "(blue)", 3) != 0 { return 2156 }
    if imap_copy(c, "2", "New Box") != 0 || imap_uid_copy(c, "17", "New Box") != 0 { return 2157 }
    if imap_move(c, "4", "New Box") != 0 { return 2158 }
    if imap_uid_expunge(c, "17") != 0 || imap_expunge(c) != 0 || imap_close(c) != 0 { return 2159 }
    if imap_unsubscribe(c, "New Box") != 0 || imap_delete(c, "New Box") != 0 { return 2160 }
    return imap_noop(c)
}

fn test_imap_commands() -> int {
    let lis = io_listen("127.0.0.1", 0, 4)
    if lis < 0 { return 2161 }
    let t = spawn srv_imap_script(lis)
    mut c = imap_connect(imap_options_default("127.0.0.1", io_socket(lis, 1)))
    mut rc = c.err
    if rc == 0 {
        rc = mt_imap_session(c)
        if rc == 0 { imap_logout(c) } else { mail_conn_close(c.conn) }
    }
    let srv = await t
    io_close(lis)
    if rc != 0 { return rc }
    return srv
}

fn srv_mail_tls_info(lis: int, sctx: int) -> int {
    let fd = io_net_accept(lis, 5000)
    if fd < 0 { return 2170 }
    mut conn = mail_conn_from_fd(fd, "127.0.0.1", 0, 5000)
    let rc = mail_conn_accept_tls(conn, sctx)
    if rc == 0 { mail_conn_write_line(conn, "+OK ready") }
    mail_conn_close(conn)
    return rc
}

fn test_mail_tls_info(sctx: int, ca: str, pin: str) -> int {
    let lis = io_listen("127.0.0.1", 0, 4)
    if lis < 0 { return 2171 }
    let t = spawn srv_mail_tls_info(lis, sctx)
    mut conn = mail_conn_dial_tls("127.0.0.1", io_socket(lis, 1), mail_verify_ca(), ca, 1, 5000)
    mut rc = conn.err
    if rc == 0 {
        mut small = u8_buf(31)
        mut hash = u8_buf(32)
        mut line = mail_buf_new(16)
        if mail_conn_peer_cert_sha256_bytes(conn, small) != -1 { rc = 2172 }
        if mail_conn_peer_cert_sha256_bytes(conn, hash) != 32 || crypto_bytes_to_hex(hash, 0, 32) != pin { rc = 2173 }
        if mail_str_starts_ci(mail_conn_tls_info(conn, 0), "TLS") == 0 || len(mail_conn_tls_info(conn, 1)) == 0 { rc = 2174 }
        if mail_conn_read_line(conn, line, 64) != 9 || mail_buf_to_str(line) != "+OK ready" { rc = 2175 }
        mail_conn_close(conn)
    }
    let srv = await t
    io_close(lis)
    if rc != 0 { return rc }
    return srv
}

fn test_mail_local_state() -> int {
    // A complete line in the receive buffer needs no socket read.
    mut conn = mail_conn_from_fd(-1, "", 0, 100)
    conn.rlen = u8_write_str(conn.rbuf, 0, mail_cat2("ok", mail_crlf()))
    mut line = mail_buf_new(8)
    if mail_conn_has_buffered(conn) != 1 || mail_conn_read_line(conn, line, 8) != 2 { return 2181 }
    if mail_conn_has_buffered(conn) != 0 || mail_buf_to_str(line) != "ok" { return 2182 }

    mut dns = mail_dns_new()
    mail_dns_add_txt(dns, "v6.test", "v=spf1 a -all")
    mail_dns_add_aaaa(dns, "v6.test", "2001:db8::3")
    if spf_check(dns, "2001:db8::3", "u@v6.test", "v6.test") != spf_pass() { return 2183 }
    if spf_check(dns, "2001:db8::4", "u@v6.test", "v6.test") != spf_fail() { return 2184 }

    mut req = jmap_req_new()
    jmap_call_mailbox_get(req, "acc", mt_wire("['box']"), "m1")
    jmap_call_email_set_create(req, "acc", "draft", "box", "a@example.test", "b@example.test", "hello", "e1")
    jmap_call_changes(req, "Email", "acc", "s12", "c1")
    let built = jmap_req_build(req)
    if mail_str_contains_ci(built, mt_wire("['Mailbox/get',{'accountId':'acc','ids':['box']},'m1']")) == 0 { return 2185 }
    if mail_str_contains_ci(built, mt_wire("['Email/set',{'accountId':'acc','create':{'draft':{'mailboxIds':{'box':true}")) == 0 { return 2186 }
    if mail_str_contains_ci(built, mt_wire("'subject':'hello'}}},'e1']")) == 0 { return 2187 }
    if mail_str_contains_ci(built, mt_wire("['Email/changes',{'accountId':'acc','sinceState':'s12'},'c1']")) == 0 { return 2188 }
    return 0
}

fn test_smtp_commands(mut client: SmtpClient, mut builder: MailBuilder) -> int {
    let check = smtp_vrfy(client, "bob@example.com")
    if check.err != 0 || check.code != 252 { return 2190 }
    if smtp_noop(client) != 0 || smtp_rset(client) != 0 { return 2191 }
    mut msg = mail_build(builder)
    let sent = smtp_send(client, msg)
    if sent.ok != 1 || sent.rcpt_codes[0] != 250 { return 2192 }
    return 0
}

mail_run_all_tests()
