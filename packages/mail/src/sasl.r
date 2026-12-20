// mail/sasl — Complete SASL Auth Engine (RFC 4422):
// PLAIN (RFC 4616), LOGIN, CRAM-MD5 (RFC 2195), DIGEST-MD5 (RFC 2831),
// SCRAM-SHA-256 & SCRAM-SHA-256-PLUS (RFC 5802 / RFC 7677 / RFC 5929),
// OAUTHBEARER (RFC 7628), XOAUTH2, EXTERNAL, ANONYMOUS.

pub fn sasl_mech_none() -> int { return 0 }
pub fn sasl_mech_plain() -> int { return 1 }
pub fn sasl_mech_login() -> int { return 2 }
pub fn sasl_mech_cram_md5() -> int { return 3 }
pub fn sasl_mech_digest_md5() -> int { return 4 }
pub fn sasl_mech_scram_sha256() -> int { return 5 }
pub fn sasl_mech_scram_sha256_plus() -> int { return 6 }
pub fn sasl_mech_oauthbearer() -> int { return 7 }
pub fn sasl_mech_xoauth2() -> int { return 8 }
pub fn sasl_mech_external() -> int { return 9 }
pub fn sasl_mech_anonymous() -> int { return 10 }

pub fn sasl_mech_name(mech: int) -> str {
    if mech == 1 { return "PLAIN" }
    if mech == 2 { return "LOGIN" }
    if mech == 3 { return "CRAM-MD5" }
    if mech == 4 { return "DIGEST-MD5" }
    if mech == 5 { return "SCRAM-SHA-256" }
    if mech == 6 { return "SCRAM-SHA-256-PLUS" }
    if mech == 7 { return "OAUTHBEARER" }
    if mech == 8 { return "XOAUTH2" }
    if mech == 9 { return "EXTERNAL" }
    if mech == 10 { return "ANONYMOUS" }
    return ""
}

pub fn sasl_parse_mech(name: str) -> int {
    let u = mail_str_upper(mail_str_trim(name))
    if mail_str_eq(u, "PLAIN") != 0 { return 1 }
    if mail_str_eq(u, "LOGIN") != 0 { return 2 }
    if mail_str_eq(u, "CRAM-MD5") != 0 { return 3 }
    if mail_str_eq(u, "DIGEST-MD5") != 0 { return 4 }
    if mail_str_eq(u, "SCRAM-SHA-256") != 0 { return 5 }
    if mail_str_eq(u, "SCRAM-SHA-256-PLUS") != 0 { return 6 }
    if mail_str_eq(u, "OAUTHBEARER") != 0 { return 7 }
    if mail_str_eq(u, "XOAUTH2") != 0 { return 8 }
    if mail_str_eq(u, "EXTERNAL") != 0 { return 9 }
    if mail_str_eq(u, "ANONYMOUS") != 0 { return 10 }
    return 0
}

// Raw 16-byte MD5 (direct crypto::md5_bytes, zero allocations)
pub fn sasl_md5_bytes(src: u8_buf, off: int, n: int, mut out16: u8_buf, out_off: int) -> int {
    return md5_bytes(src, off, n, out16, out_off)
}

// RFC 2104 HMAC-MD5 writing 16 raw bytes into out16[out_off..out_off+16]
pub fn sasl_hmac_md5_bytes(key: u8_buf, k_off: int, k_len: int, msg: u8_buf, m_off: int, m_len: int, mut out16: u8_buf, out_off: int) -> int {
    if k_len < 0 || m_len < 0 || out_off < 0 || out_off > len(out16) - 16 { return -1 }
    mut kblk = u8_buf(64)
    if k_len > 64 {
        if sasl_md5_bytes(key, k_off, k_len, kblk, 0) != 16 { return -1 }
    } else if k_len > 0 {
        buf_copy(kblk, 0, key, k_off, k_len)
    }
    mut inner = u8_buf(64 + m_len + 4)
    mut i = 0
    while i < 64 {
        inner[i] = (kblk[i] & 255) ^ 54 // 0x36
        i += 1
    }
    if m_len > 0 { buf_copy(inner, 64, msg, m_off, m_len) }

    mut outer = u8_buf(80)
    i = 0
    while i < 64 {
        outer[i] = (kblk[i] & 255) ^ 92 // 0x5c
        i += 1
    }
    buf_fill(kblk, 0)
    let r1 = sasl_md5_bytes(inner, 0, 64 + m_len, outer, 64)
    buf_fill(inner, 0)
    if r1 != 16 { buf_fill(outer, 0); return -1 }
    let r2 = sasl_md5_bytes(outer, 0, 80, out16, out_off)
    buf_fill(outer, 0)
    return r2
}

pub fn sasl_hmac_md5_hex(key: u8_buf, k_off: int, k_len: int, msg: u8_buf, m_off: int, m_len: int) -> str {
    mut mac = u8_buf(16)
    if sasl_hmac_md5_bytes(key, k_off, k_len, msg, m_off, m_len, mac, 0) != 16 { return "" }
    let res = mail_bytes_to_hex(mac, 0, 16)
    buf_fill(mac, 0)
    return res
}

// PLAIN (RFC 4616): base64(authzid \0 authcid \0 password)
pub fn sasl_plain_encode(authzid: str, authcid: str, password: str) -> str {
    mut b = mail_buf_new(len(authzid) + len(authcid) + len(password) + 8)
    mail_buf_push_str(b, authzid)
    mail_buf_push(b, 0)
    mail_buf_push_str(b, authcid)
    mail_buf_push(b, 0)
    mail_buf_push_str(b, password)
    let res = mail_b64_encode(b.data, 0, b.len)
    buf_fill(b.data, 0)
    return res
}

// LOGIN (step 0 -> username, step 1 -> password)
pub fn sasl_login_step(step: int, username: str, password: str) -> str {
    if step == 0 { return mail_b64_encode_str(username) }
    return mail_b64_encode_str(password)
}

// CRAM-MD5 (RFC 2195): base64(username + " " + hex(HMAC-MD5(password, challenge)))
pub fn sasl_cram_md5_respond(challenge_b64: str, username: str, password: str) -> str {
    mut ch = mail_buf_new(len(challenge_b64) + 16)
    if mail_b64_decode_str(challenge_b64, ch) < 0 { return "" }
    mut pb = mail_str_to_buf(password)
    let digest = sasl_hmac_md5_hex(pb.data, 0, pb.len, ch.data, 0, ch.len)
    buf_fill(pb.data, 0)
    if len(digest) != 32 { return "" }
    mut out = mail_buf_new(len(username) + 40)
    mail_buf_push_str(out, username)
    mail_buf_push(out, 32)
    mail_buf_push_str(out, digest)
    return mail_b64_encode(out.data, 0, out.len)
}

// Helper to parse key=val or key="val" from comma-separated challenge (DIGEST-MD5)
fn sasl_kv_find(src: str, key: str) -> str {
    let n = len(src)
    mut b = u8_buf(n + 4)
    let _w = u8_write_str(b, 0, src)
    mut p = 0
    while p < n {
        while p < n && ((b[p] & 255) == 32 || (b[p] & 255) == 9 || (b[p] & 255) == 44) { p += 1 }
        if p >= n { break }
        let eq = u8_find_byte(b, p, n, 61)
        if eq < 0 { break }
        let k = mail_str_lower(mail_str_trim(str_from_u8(b, p, eq - p)))
        mut vs = eq + 1
        mut ve = vs
        if vs < n && (b[vs] & 255) == 34 {
            vs += 1
            ve = vs
            while ve < n {
                let c = b[ve] & 255
                if c == 92 && ve + 1 < n { ve += 2; continue }
                if c == 34 { break }
                ve += 1
            }
            p = ve + 1
        } else {
            mut com = u8_find_byte(b, vs, n, 44)
            if com < 0 { com = n }
            ve = com
            p = com + 1
        }
        if mail_str_eq(k, key) != 0 {
            return str_from_u8(b, vs, ve - vs)
        }
    }
    return ""
}

// DIGEST-MD5 (RFC 2831)
pub fn sasl_digest_md5_respond(challenge_b64: str, username: str, password: str, service: str, host: str, cnonce: str) -> str {
    mut ch = mail_buf_new(len(challenge_b64) + 16)
    if mail_b64_decode_str(challenge_b64, ch) < 0 { return "" }
    let chal = mail_buf_to_str(ch)
    let realm = sasl_kv_find(chal, "realm")
    let nonce = sasl_kv_find(chal, "nonce")
    if len(nonce) == 0 { return "" }
    let nc = "00000001"
    let qop = "auth"
    let digest_uri = mail_cat3(service, "/", host)

    // HA1 = MD5(MD5(user:realm:pass):nonce:cnonce)
    mut a1_pre = mail_buf_new(len(username) + len(realm) + len(password) + 8)
    mail_buf_push_str(a1_pre, username); mail_buf_push(a1_pre, 58)
    mail_buf_push_str(a1_pre, realm); mail_buf_push(a1_pre, 58)
    mail_buf_push_str(a1_pre, password)
    mut h_pre = u8_buf(16)
    let _r1 = sasl_md5_bytes(a1_pre.data, 0, a1_pre.len, h_pre, 0)
    buf_fill(a1_pre.data, 0)

    mut a1 = mail_buf_new(32 + len(nonce) + len(cnonce) + 8)
    mail_buf_push_slice(a1, h_pre, 0, 16)
    mail_buf_push(a1, 58); mail_buf_push_str(a1, nonce)
    mail_buf_push(a1, 58); mail_buf_push_str(a1, cnonce)
    let ha1 = md5_hex(a1.data, 0, a1.len)

    // HA2 = MD5(AUTHENTICATE:digest-uri)
    let a2_s = mail_cat2("AUTHENTICATE:", digest_uri)
    mut a2 = mail_str_to_buf(a2_s)
    let ha2 = md5_hex(a2.data, 0, a2.len)

    // response = MD5(ha1:nonce:nc:cnonce:qop:ha2)
    mut rsp = mail_buf_new(256)
    mail_buf_push_str(rsp, ha1); mail_buf_push(rsp, 58)
    mail_buf_push_str(rsp, nonce); mail_buf_push(rsp, 58)
    mail_buf_push_str(rsp, nc); mail_buf_push(rsp, 58)
    mail_buf_push_str(rsp, cnonce); mail_buf_push(rsp, 58)
    mail_buf_push_str(rsp, qop); mail_buf_push(rsp, 58)
    mail_buf_push_str(rsp, ha2)
    let resp_hex = md5_hex(rsp.data, 0, rsp.len)

    mut out = mail_buf_new(512)
    mail_buf_push_str(out, mail_cat2("username=", mail_qt())); mail_buf_push_str(out, username); mail_buf_push_str(out, mail_cat2(mail_qt(), ","))
    if len(realm) > 0 {
        mail_buf_push_str(out, mail_cat2("realm=", mail_qt())); mail_buf_push_str(out, realm); mail_buf_push_str(out, mail_cat2(mail_qt(), ","))
    }
    mail_buf_push_str(out, mail_cat2("nonce=", mail_qt())); mail_buf_push_str(out, nonce); mail_buf_push_str(out, mail_cat2(mail_qt(), ","))
    mail_buf_push_str(out, mail_cat2("cnonce=", mail_qt())); mail_buf_push_str(out, cnonce); mail_buf_push_str(out, mail_cat2(mail_qt(), ","))
    mail_buf_push_str(out, "nc=00000001,qop=auth,")
    mail_buf_push_str(out, mail_cat2("digest-uri=", mail_qt())); mail_buf_push_str(out, digest_uri); mail_buf_push_str(out, mail_cat2(mail_qt(), ","))
    mail_buf_push_str(out, "response="); mail_buf_push_str(out, resp_hex)
    mail_buf_push_str(out, ",charset=utf-8")
    return mail_b64_encode(out.data, 0, out.len)
}

// SCRAM-SHA-256 & SCRAM-SHA-256-PLUS (RFC 5802 / RFC 7677 / RFC 5929)
fn sasl_scram_escape_user(u: str) -> str {
    let n = len(u)
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, u)
    mut out = mail_buf_new(n + 8)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c == 61 { mail_buf_push_str(out, "=3D") }
        else if c == 44 { mail_buf_push_str(out, "=2C") }
        else { mail_buf_push(out, c) }
        i += 1
    }
    return mail_buf_to_str(out)
}

pub fn sasl_gen_nonce() -> str {
    mut rb = u8_buf(18)
    let _rr = io_random(rb, 0, 18)
    return mail_b64_encode(rb, 0, 18)
}

struct ScramClient {
    username: str,
    password: str,
    client_nonce: str,
    client_first_bare: str,
    gs2_header: str,
    cb_bytes: u8_buf,
    cb_len: int,
    server_sig: u8_buf,
    has_cb: int,
    err: int,
}

// cb_tls_cert_sha256_hex: pass peer cert SHA-256 hex for SCRAM-SHA-256-PLUS (tls-server-end-point), or "" for plain SCRAM-SHA-256.
pub fn sasl_scram_sha256_init(username: str, password: str, client_nonce0: str, cb_tls_cert_sha256_hex: str) -> ScramClient {
    mut cnonce = client_nonce0
    if len(cnonce) == 0 { cnonce = sasl_gen_nonce() }
    let esc_u = sasl_scram_escape_user(username)
    let cfb = mail_cat4("n=", esc_u, ",r=", cnonce)
    mut gs2 = "n,,"
    mut cb_buf = u8_buf(64)
    mut cb_len = 0
    mut has_cb = 0
    if len(cb_tls_cert_sha256_hex) == 64 {
        gs2 = "p=tls-server-end-point,,"
        let dn = mail_hex_to_bytes(cb_tls_cert_sha256_hex, cb_buf, 0)
        if dn == 32 {
            cb_len = 32
            has_cb = 1
        }
    }
    return ScramClient {
        username: username,
        password: password,
        client_nonce: cnonce,
        client_first_bare: cfb,
        gs2_header: gs2,
        cb_bytes: cb_buf,
        cb_len: cb_len,
        server_sig: u8_buf(32),
        has_cb: has_cb,
        err: 0,
    }
}

pub fn sasl_scram_client_first(sc: ScramClient) -> str {
    let msg = mail_cat2(sc.gs2_header, sc.client_first_bare)
    return mail_b64_encode_str(msg)
}

fn sasl_scram_attr(src: str, key_ch: int) -> str {
    let n = len(src)
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, src)
    mut p = 0
    while p < n {
        mut com = u8_find_byte(b, p, n, 44)
        if com < 0 { com = n }
        if com - p >= 2 && (b[p] & 255) == key_ch && (b[p + 1] & 255) == 61 {
            return str_from_u8(b, p + 2, com - (p + 2))
        }
        p = com + 1
    }
    return ""
}

pub fn sasl_scram_client_final(mut sc: ScramClient, server_first_b64: str) -> str {
    mut sf_b = mail_buf_new(len(server_first_b64) + 16)
    if mail_b64_decode_str(server_first_b64, sf_b) < 0 { sc.err = mail_err_auth(); return "" }
    let server_first = mail_buf_to_str(sf_b)

    let r_full = sasl_scram_attr(server_first, 114) // 'r'
    let s_b64 = sasl_scram_attr(server_first, 115)  // 's'
    let i_str = sasl_scram_attr(server_first, 105)  // 'i'
    let iters = mail_str_parse_uint(i_str)
    // The iteration count is chosen by the server: bound the PBKDF2 work it can demand.
    if len(r_full) <= len(sc.client_nonce) || iters < 1 || iters > 1000000 { sc.err = mail_err_auth(); return "" }

    // Security (RFC 5802 §5.1): verify server nonce starts with client nonce
    let cn_len = len(sc.client_nonce)
    mut rfb = mail_str_to_buf(r_full)
    mut cnb = mail_str_to_buf(sc.client_nonce)
    if ct_eq_buf(rfb.data, 0, cnb.data, 0, cn_len) == 0 {
        sc.err = mail_err_security()
        return ""
    }

    mut salt_b = mail_buf_new(len(s_b64) + 8)
    if mail_b64_decode_str(s_b64, salt_b) <= 0 { sc.err = mail_err_auth(); return "" }
    mut salt_exact = u8_buf(salt_b.len)
    buf_copy(salt_exact, 0, salt_b.data, 0, salt_b.len)

    // SaltedPassword = PBKDF2-HMAC-SHA256(password, salt, iterations, 32)
    mut pw_exact = u8_buf(len(sc.password))
    if len(sc.password) > 0 { let _wp = u8_write_str(pw_exact, 0, sc.password) }
    mut salted_pw = u8_buf(32)
    if pbkdf2_hmac_sha256_bytes(pw_exact, salt_exact, iters, salted_pw, 32) != 32 {
        buf_fill(pw_exact, 0)
        sc.err = mail_err_auth()
        return ""
    }
    buf_fill(pw_exact, 0)

    // ClientKey = HMAC(SaltedPassword, "Client Key")
    mut ck_lbl = mail_str_to_buf("Client Key")
    mut client_key = u8_buf(32)
    let _r1 = hmac_sha256_bytes(salted_pw, 0, 32, ck_lbl.data, 0, ck_lbl.len, client_key, 0)
    // StoredKey = H(ClientKey)
    mut stored_key = u8_buf(32)
    let _r2 = sha256_bytes(client_key, 0, 32, stored_key, 0)
    // ServerKey = HMAC(SaltedPassword, "Server Key")
    mut sk_lbl = mail_str_to_buf("Server Key")
    mut server_key = u8_buf(32)
    let _r3 = hmac_sha256_bytes(salted_pw, 0, 32, sk_lbl.data, 0, sk_lbl.len, server_key, 0)
    buf_fill(salted_pw, 0)

    // cbind-input = gs2-header || [channel-binding-data]
    mut cbind = mail_buf_new(len(sc.gs2_header) + sc.cb_len + 4)
    mail_buf_push_str(cbind, sc.gs2_header)
    if sc.has_cb != 0 && sc.cb_len > 0 {
        mail_buf_push_slice(cbind, sc.cb_bytes, 0, sc.cb_len)
    }
    let c_b64 = mail_b64_encode(cbind.data, 0, cbind.len)
    let cf_without_proof = mail_cat4("c=", c_b64, ",r=", r_full)

    // AuthMessage = client-first-bare "," server-first "," client-final-without-proof
    mut auth_msg = mail_buf_new(len(sc.client_first_bare) + len(server_first) + len(cf_without_proof) + 8)
    mail_buf_push_str(auth_msg, sc.client_first_bare)
    mail_buf_push(auth_msg, 44)
    mail_buf_push_str(auth_msg, server_first)
    mail_buf_push(auth_msg, 44)
    mail_buf_push_str(auth_msg, cf_without_proof)

    // ClientSignature = HMAC(StoredKey, AuthMessage)
    mut client_sig = u8_buf(32)
    let _r4 = hmac_sha256_bytes(stored_key, 0, 32, auth_msg.data, 0, auth_msg.len, client_sig, 0)
    buf_fill(stored_key, 0)
    // ClientProof = ClientKey XOR ClientSignature
    mut proof = u8_buf(32)
    mut i = 0
    while i < 32 {
        proof[i] = (client_key[i] & 255) ^ (client_sig[i] & 255)
        i += 1
    }
    buf_fill(client_key, 0)
    buf_fill(client_sig, 0)

    // ServerSignature = HMAC(ServerKey, AuthMessage)
    let _r5 = hmac_sha256_bytes(server_key, 0, 32, auth_msg.data, 0, auth_msg.len, sc.server_sig, 0)
    buf_fill(server_key, 0)

    let proof_b64 = mail_b64_encode(proof, 0, 32)
    buf_fill(proof, 0)
    let final_msg = mail_cat3(cf_without_proof, ",p=", proof_b64)
    return mail_b64_encode_str(final_msg)
}

// Constant-time verification of server-final-message `v=<base64(ServerSignature)>` (RFC 5802 §5.1)
pub fn sasl_scram_verify_server_final(sc: ScramClient, server_final_b64: str) -> int {
    if sc.err != 0 { return 0 }
    mut sf = mail_buf_new(len(server_final_b64) + 16)
    if mail_b64_decode_str(server_final_b64, sf) < 0 { return 0 }
    let s = mail_buf_to_str(sf)
    let v_b64 = sasl_scram_attr(s, 118) // 'v'
    if len(v_b64) == 0 { return 0 }
    mut got = mail_buf_new(48)
    if mail_b64_decode_str(v_b64, got) != 32 { return 0 }
    return ct_eq_buf(got.data, 0, sc.server_sig, 0, 32)
}

// OAUTHBEARER (RFC 7628)
pub fn sasl_oauthbearer_encode(user: str, host: str, port: int, token: str) -> str {
    mut out = mail_buf_new(len(user) + len(host) + len(token) + 64)
    mail_buf_push_str(out, "n,a=")
    mail_buf_push_str(out, user)
    mail_buf_push(out, 44)
    mail_buf_push(out, 1) // SOH
    if len(host) > 0 {
        mail_buf_push_str(out, "host=")
        mail_buf_push_str(out, host)
        mail_buf_push(out, 1)
    }
    if port > 0 {
        mail_buf_push_str(out, "port=")
        mail_buf_push_int(out, port)
        mail_buf_push(out, 1)
    }
    mail_buf_push_str(out, "auth=Bearer ")
    mail_buf_push_str(out, token)
    mail_buf_push(out, 1)
    mail_buf_push(out, 1)
    return mail_b64_encode(out.data, 0, out.len)
}

// XOAUTH2
pub fn sasl_xoauth2_encode(user: str, token: str) -> str {
    mut out = mail_buf_new(len(user) + len(token) + 32)
    mail_buf_push_str(out, "user=")
    mail_buf_push_str(out, user)
    mail_buf_push(out, 1)
    mail_buf_push_str(out, "auth=Bearer ")
    mail_buf_push_str(out, token)
    mail_buf_push(out, 1)
    mail_buf_push(out, 1)
    return mail_b64_encode(out.data, 0, out.len)
}

// EXTERNAL (RFC 4422)
pub fn sasl_external_encode(authzid: str) -> str {
    if len(authzid) == 0 { return "=" }
    return mail_b64_encode_str(authzid)
}

// ANONYMOUS (RFC 4505)
pub fn sasl_anonymous_encode(trace: str) -> str {
    if len(trace) == 0 { return mail_b64_encode_str("anonymous@localhost") }
    return mail_b64_encode_str(trace)
}

// Best-mechanism negotiation helper
fn sasl_has_token_ci(list_upper: str, token: str) -> int {
    let n = len(list_upper)
    let tn = len(token)
    if n < tn { return 0 }
    mut lb = u8_buf(n + 2)
    let _wl = u8_write_str(lb, 0, list_upper)
    mut p = 0
    while p < n {
        while p < n && ((lb[p] & 255) == 32 || (lb[p] & 255) == 9) { p += 1 }
        mut sp = p
        while sp < n && (lb[sp] & 255) != 32 && (lb[sp] & 255) != 9 { sp += 1 }
        if sp - p == tn && mail_buf_eq_ci_str(lb, p, tn, token) != 0 { return 1 }
        p = sp + 1
    }
    return 0
}

pub fn sasl_select_mechanism(server_mechs_upper: str, has_password: int, has_oauth: int, has_tls_cb: int) -> int {
    if has_oauth != 0 {
        if sasl_has_token_ci(server_mechs_upper, "OAUTHBEARER") != 0 { return sasl_mech_oauthbearer() }
        if sasl_has_token_ci(server_mechs_upper, "XOAUTH2") != 0 { return sasl_mech_xoauth2() }
    }
    if has_password != 0 {
        if has_tls_cb != 0 && sasl_has_token_ci(server_mechs_upper, "SCRAM-SHA-256-PLUS") != 0 {
            return sasl_mech_scram_sha256_plus()
        }
        if sasl_has_token_ci(server_mechs_upper, "SCRAM-SHA-256") != 0 { return sasl_mech_scram_sha256() }
        if sasl_has_token_ci(server_mechs_upper, "CRAM-MD5") != 0 { return sasl_mech_cram_md5() }
        if sasl_has_token_ci(server_mechs_upper, "DIGEST-MD5") != 0 { return sasl_mech_digest_md5() }
        if sasl_has_token_ci(server_mechs_upper, "PLAIN") != 0 { return sasl_mech_plain() }
        if sasl_has_token_ci(server_mechs_upper, "LOGIN") != 0 { return sasl_mech_login() }
    }
    if sasl_has_token_ci(server_mechs_upper, "EXTERNAL") != 0 { return sasl_mech_external() }
    if sasl_has_token_ci(server_mechs_upper, "ANONYMOUS") != 0 { return sasl_mech_anonymous() }
    return sasl_mech_none()
}
