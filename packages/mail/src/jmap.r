// mail/jmap — JMAP Core (RFC 8620) & JMAP Mail (RFC 8621) Client over HTTP/1.1 + TLS 1.3.

// RFC 8259 JSON string escaping
pub fn jmap_json_escape(s: str) -> str {
    let n = len(s)
    if n <= 0 { return "" }
    mut sb = u8_buf(n + 2)
    let _w = u8_write_str(sb, 0, s)
    mut out = mail_buf_new(n + 16)
    mut i = 0
    while i < n {
        let c = sb[i] & 255
        if c == 34 { mail_buf_push(out, 92); mail_buf_push(out, 34) }
        else if c == 92 { mail_buf_push(out, 92); mail_buf_push(out, 92) }
        else if c == 13 { mail_buf_push(out, 92); mail_buf_push(out, 114) }
        else if c == 10 { mail_buf_push(out, 92); mail_buf_push(out, 110) }
        else if c == 9 { mail_buf_push(out, 92); mail_buf_push(out, 116) }
        else if c < 32 {
            mail_buf_push(out, 92); mail_buf_push_str(out, "u00")
            mail_buf_push_hex_byte_lower(out, c)
        } else {
            mail_buf_push(out, c)
        }
        i += 1
    }
    return mail_buf_to_str(out)
}

fn jmap_json_qstr(s: str) -> str {
    return mail_cat3(mail_qt(), jmap_json_escape(s), mail_qt())
}

// Lightweight JSON field extractors (no external json package dep needed)
fn jmap_find_key_val(json: str, key: str) -> int {
    let needle = mail_cat2(mail_qt(), mail_cat2(key, mail_qt()))
    mut jb = mail_str_to_buf(json)
    mut p = 0
    while p < jb.len {
        let hit = u8_find(jb.data, p, jb.len, needle)
        if hit < 0 { return -1 }
        mut vp = hit + len(needle)
        while vp < jb.len && ((jb.data[vp] & 255) == 32 || (jb.data[vp] & 255) == 9 || (jb.data[vp] & 255) == 13 || (jb.data[vp] & 255) == 10) { vp += 1 }
        if vp < jb.len && (jb.data[vp] & 255) == 58 {
            vp += 1
            while vp < jb.len && ((jb.data[vp] & 255) == 32 || (jb.data[vp] & 255) == 9 || (jb.data[vp] & 255) == 13 || (jb.data[vp] & 255) == 10) { vp += 1 }
            return vp
        }
        p = hit + 1
    }
    return -1
}

pub fn jmap_json_get_str(json: str, key: str) -> str {
    let vp = jmap_find_key_val(json, key)
    if vp < 0 { return "" }
    mut jb = mail_str_to_buf(json)
    if vp >= jb.len || (jb.data[vp] & 255) != 34 { return "" }
    mut p = vp + 1
    mut out = mail_buf_new(64)
    while p < jb.len {
        let ch = jb.data[p] & 255
        if ch == 92 && p + 1 < jb.len {
            let esc = jb.data[p + 1] & 255
            if esc == 34 || esc == 92 || esc == 47 { mail_buf_push(out, esc) }
            else if esc == 110 { mail_buf_push(out, 10) }
            else if esc == 114 { mail_buf_push(out, 13) }
            else if esc == 116 { mail_buf_push(out, 9) }
            else { mail_buf_push(out, esc) }
            p += 2
        } else if ch == 34 {
            return mail_buf_to_str(out)
        } else {
            mail_buf_push(out, ch)
            p += 1
        }
    }
    return mail_buf_to_str(out)
}

pub fn jmap_json_get_int(json: str, key: str) -> int {
    let vp = jmap_find_key_val(json, key)
    if vp < 0 { return 0 }
    mut jb = mail_str_to_buf(json)
    mut e = vp
    if e < jb.len && (jb.data[e] & 255) == 45 { e += 1 }
    while e < jb.len && mail_ascii_is_digit(jb.data[e]) != 0 { e += 1 }
    if e <= vp { return 0 }
    return mail_parse_int(jb.data, vp, e - vp)
}

pub fn jmap_json_get_obj(json: str, key: str) -> str {
    let vp = jmap_find_key_val(json, key)
    if vp < 0 { return "" }
    mut jb = mail_str_to_buf(json)
    if vp >= jb.len || (jb.data[vp] & 255) != 123 { return "" }
    mut depth = 0
    mut in_q = 0
    mut i = vp
    while i < jb.len {
        let ch = jb.data[i] & 255
        if in_q != 0 {
            if ch == 92 && i + 1 < jb.len { i += 2; continue }
            if ch == 34 { in_q = 0 }
        } else {
            if ch == 34 { in_q = 1 }
            else if ch == 123 { depth += 1 }
            else if ch == 125 {
                depth -= 1
                if depth == 0 { return str_from_u8(jb.data, vp, i - vp + 1) }
            }
        }
        i += 1
    }
    return ""
}

// JMAP Session (RFC 8620 §2)
struct JmapSession {
    api_url: str,
    download_url: str,
    upload_url: str,
    event_source_url: str,
    primary_mail_account: str,
    state: str,
    has_mail: int,
    has_submission: int,
    raw: str,
    valid: int,
}

pub fn jmap_parse_session(json_body: str) -> JmapSession {
    let api_url = jmap_json_get_str(json_body, "apiUrl")
    let dl_url = jmap_json_get_str(json_body, "downloadUrl")
    let ul_url = jmap_json_get_str(json_body, "uploadUrl")
    let es_url = jmap_json_get_str(json_body, "eventSourceUrl")
    let state = jmap_json_get_str(json_body, "state")
    let prim = jmap_json_get_obj(json_body, "primaryAccounts")
    mut mail_acc = jmap_json_get_str(prim, "urn:ietf:params:jmap:mail")
    if len(mail_acc) == 0 { mail_acc = jmap_json_get_str(prim, "urn:ietf:params:jmap:core") }
    let has_mail = mail_str_contains_ci(json_body, "urn:ietf:params:jmap:mail")
    let has_sub = mail_str_contains_ci(json_body, "urn:ietf:params:jmap:submission")
    mut ok = 0
    if len(api_url) > 0 { ok = 1 }
    return JmapSession {
        api_url: api_url, download_url: dl_url, upload_url: ul_url, event_source_url: es_url,
        primary_mail_account: mail_acc, state: state,
        has_mail: has_mail, has_submission: has_sub, raw: json_body, valid: ok,
    }
}

// JMAP Request & Method Call Builders (RFC 8620 §3.3 + RFC 8621)
struct JmapRequest {
    using_caps: MailStrList,
    calls_json: MailBuf,
    call_count: int,
}

pub fn jmap_req_new() -> JmapRequest {
    mut caps = mail_str_list_new(4)
    mail_str_list_push(caps, "urn:ietf:params:jmap:core")
    mail_str_list_push(caps, "urn:ietf:params:jmap:mail")
    return JmapRequest { using_caps: caps, calls_json: mail_buf_new(512), call_count: 0 }
}

pub fn jmap_req_add_cap(mut r: JmapRequest, uri: str) {
    if mail_str_list_find_ci(r.using_caps, uri) < 0 {
        mail_str_list_push(r.using_caps, uri)
    }
    return 0
}

pub fn jmap_req_add_call(mut r: JmapRequest, method: str, args_json: str, call_id: str) {
    if r.call_count > 0 { mail_buf_push(r.calls_json, 44) }
    mail_buf_push(r.calls_json, 91) // '['
    mail_buf_push_str(r.calls_json, jmap_json_qstr(method))
    mail_buf_push(r.calls_json, 44)
    mail_buf_push_str(r.calls_json, args_json)
    mail_buf_push(r.calls_json, 44)
    mail_buf_push_str(r.calls_json, jmap_json_qstr(call_id))
    mail_buf_push(r.calls_json, 93) // ']'
    r.call_count += 1
    return 0
}

pub fn jmap_call_mailbox_get(mut r: JmapRequest, account_id: str, ids_json: str, call_id: str) {
    mut args = mail_buf_new(128)
    mail_buf_push_str(args, "{")
    mail_buf_push_str(args, jmap_json_qstr("accountId")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(account_id))
    if len(ids_json) > 0 {
        mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("ids")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, ids_json)
    }
    mail_buf_push_str(args, "}")
    jmap_req_add_call(r, "Mailbox/get", mail_buf_to_str(args), call_id)
    return 0
}

pub fn jmap_call_email_query(mut r: JmapRequest, account_id: str, filter_json: str, sort_json: str, limit: int, call_id: str) {
    mut args = mail_buf_new(256)
    mail_buf_push_str(args, "{")
    mail_buf_push_str(args, jmap_json_qstr("accountId")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(account_id))
    if len(filter_json) > 0 {
        mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("filter")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, filter_json)
    }
    if len(sort_json) > 0 {
        mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("sort")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, sort_json)
    }
    if limit > 0 {
        mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("limit")); mail_buf_push_str(args, ":"); mail_buf_push_int(args, limit)
    }
    mail_buf_push_str(args, "}")
    jmap_req_add_call(r, "Email/query", mail_buf_to_str(args), call_id)
    return 0
}

pub fn jmap_call_email_get(mut r: JmapRequest, account_id: str, ids_or_ref_key: str, ref_of_call: str, properties_json: str, call_id: str) {
    mut args = mail_buf_new(256)
    mail_buf_push_str(args, "{")
    mail_buf_push_str(args, jmap_json_qstr("accountId")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(account_id))
    if len(ref_of_call) > 0 {
        // RFC 8620 §3.7 back-reference `#ids`
        mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("#ids")); mail_buf_push_str(args, ":{")
        mail_buf_push_str(args, jmap_json_qstr("resultOf")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(ref_of_call))
        mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("name")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr("Email/query"))
        mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("path")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr("/ids"))
        mail_buf_push_str(args, "}")
    } else if len(ids_or_ref_key) > 0 {
        mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("ids")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, ids_or_ref_key)
    }
    if len(properties_json) > 0 {
        mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("properties")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, properties_json)
    }
    mail_buf_push_str(args, "}")
    jmap_req_add_call(r, "Email/get", mail_buf_to_str(args), call_id)
    return 0
}

pub fn jmap_call_email_set_create(mut r: JmapRequest, account_id: str, create_id: str, mailbox_id: str, from_addr: str, to_addr: str, subject: str, call_id: str) {
    mut args = mail_buf_new(512)
    mail_buf_push_str(args, "{")
    mail_buf_push_str(args, jmap_json_qstr("accountId")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(account_id))
    mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("create")); mail_buf_push_str(args, ":{")
    mail_buf_push_str(args, jmap_json_qstr(create_id)); mail_buf_push_str(args, ":{")
    mail_buf_push_str(args, jmap_json_qstr("mailboxIds")); mail_buf_push_str(args, ":{"); mail_buf_push_str(args, jmap_json_qstr(mailbox_id)); mail_buf_push_str(args, ":true}")
    mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("from")); mail_buf_push_str(args, ":[{"); mail_buf_push_str(args, jmap_json_qstr("email")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(from_addr)); mail_buf_push_str(args, "}]")
    mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("to")); mail_buf_push_str(args, ":[{"); mail_buf_push_str(args, jmap_json_qstr("email")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(to_addr)); mail_buf_push_str(args, "}]")
    mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("subject")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(subject))
    mail_buf_push_str(args, "}}}")
    jmap_req_add_call(r, "Email/set", mail_buf_to_str(args), call_id)
    return 0
}

pub fn jmap_call_submission_set(mut r: JmapRequest, account_id: str, identity_id: str, email_id_ref: str, call_id: str) {
    jmap_req_add_cap(r, "urn:ietf:params:jmap:submission")
    mut args = mail_buf_new(256)
    mail_buf_push_str(args, "{")
    mail_buf_push_str(args, jmap_json_qstr("accountId")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(account_id))
    mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("create")); mail_buf_push_str(args, ":{")
    mail_buf_push_str(args, jmap_json_qstr("s1")); mail_buf_push_str(args, ":{")
    mail_buf_push_str(args, jmap_json_qstr("identityId")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(identity_id))
    mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("emailId")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(email_id_ref))
    mail_buf_push_str(args, "}}}")
    jmap_req_add_call(r, "EmailSubmission/set", mail_buf_to_str(args), call_id)
    return 0
}

pub fn jmap_call_changes(mut r: JmapRequest, entity_name: str, account_id: str, since_state: str, call_id: str) {
    mut args = mail_buf_new(128)
    mail_buf_push_str(args, "{")
    mail_buf_push_str(args, jmap_json_qstr("accountId")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(account_id))
    mail_buf_push_str(args, ","); mail_buf_push_str(args, jmap_json_qstr("sinceState")); mail_buf_push_str(args, ":"); mail_buf_push_str(args, jmap_json_qstr(since_state))
    mail_buf_push_str(args, "}")
    jmap_req_add_call(r, mail_cat2(entity_name, "/changes"), mail_buf_to_str(args), call_id)
    return 0
}

pub fn jmap_req_build(r: JmapRequest) -> str {
    mut out = mail_buf_new(r.calls_json.len + 256)
    mail_buf_push_str(out, "{")
    mail_buf_push_str(out, jmap_json_qstr("using")); mail_buf_push_str(out, ":[")
    mut i = 0
    while i < r.using_caps.count {
        if i > 0 { mail_buf_push(out, 44) }
        mail_buf_push_str(out, jmap_json_qstr(mail_str_list_get(r.using_caps, i)))
        i += 1
    }
    mail_buf_push_str(out, "],")
    mail_buf_push_str(out, jmap_json_qstr("methodCalls")); mail_buf_push_str(out, ":[")
    mail_buf_push_slice(out, r.calls_json.data, 0, r.calls_json.len)
    mail_buf_push_str(out, "]}")
    return mail_buf_to_str(out)
}

struct JmapResponse {
    session_state: str,
    raw: str,
    status: int,
    err: int,
}

pub fn jmap_parse_response(http_status: int, body: str) -> JmapResponse {
    mut err = 0
    if http_status < 200 || http_status >= 300 { err = mail_err_server() }
    return JmapResponse {
        session_state: jmap_json_get_str(body, "sessionState"),
        raw: body,
        status: http_status,
        err: err,
    }
}

pub fn jmap_response_has_call(resp: JmapResponse, call_id: str) -> int {
    return mail_str_contains_ci(resp.raw, jmap_json_qstr(call_id))
}

// Live HTTP/1.1 + TLS 1.3 JMAP Client
struct JmapClient {
    host: str,
    port: int,
    use_tls: int,
    verify_mode: int,
    ca_pem: str,
    ca_is_mem: int,
    bearer_token: str,
    basic_user: str,
    basic_pass: str,
    timeout_ms: int,
}

pub fn jmap_client_new(host: str, port: int, use_tls: int, bearer_token: str) -> JmapClient {
    return JmapClient {
        host: host, port: port, use_tls: use_tls,
        verify_mode: mail_verify_system(), ca_pem: "", ca_is_mem: 0,
        bearer_token: bearer_token, basic_user: "", basic_pass: "",
        timeout_ms: 10000,
    }
}

pub fn jmap_http_exchange(c: JmapClient, method: str, path: str, body: str, mut out_status: i64_buf, mut out_body: MailBuf) -> int {
    out_status[0] = 0
    mut conn = mail_conn_dial(c.host, c.port, c.timeout_ms)
    if conn.err != 0 { return conn.err }
    if c.use_tls != 0 {
        let trc = mail_conn_starttls(conn, c.verify_mode, c.ca_pem, c.ca_is_mem, c.host)
        if trc != 0 { mail_conn_close(conn); return trc }
    }
    mut req = mail_buf_new(len(body) + 512)
    mail_buf_push_str(req, method); mail_buf_push(req, 32)
    mail_buf_push_str(req, path); mail_buf_push_str(req, " HTTP/1.1"); mail_buf_push_crlf(req)
    mail_buf_push_str(req, "Host: "); mail_buf_push_str(req, c.host); mail_buf_push_crlf(req)
    if len(c.bearer_token) > 0 {
        mail_buf_push_str(req, "Authorization: Bearer "); mail_buf_push_str(req, c.bearer_token); mail_buf_push_crlf(req)
    } else if len(c.basic_user) > 0 {
        mail_buf_push_str(req, "Authorization: Basic ")
        mail_buf_push_str(req, mail_b64_encode_str(mail_cat3(c.basic_user, ":", c.basic_pass)))
        mail_buf_push_crlf(req)
    }
    mail_buf_push_str(req, "Accept: application/json"); mail_buf_push_crlf(req)
    if len(body) > 0 {
        mail_buf_push_str(req, "Content-Type: application/json"); mail_buf_push_crlf(req)
        mail_buf_push_str(req, "Content-Length: "); mail_buf_push_int(req, len(body)); mail_buf_push_crlf(req)
    }
    mail_buf_push_str(req, "Connection: close"); mail_buf_push_crlf(req)
    mail_buf_push_crlf(req)
    if len(body) > 0 { mail_buf_push_str(req, body) }
    let _w = mail_conn_write_all(conn, req.data, 0, req.len)

    // Read status line
    mut line = mail_buf_new(256)
    let sln = mail_conn_read_line(conn, line, 4096)
    if sln < 12 { mail_conn_close(conn); return mail_err_proto() }
    let sp1 = u8_find_byte(line.data, 0, sln, 32)
    if sp1 < 0 || sp1 + 4 > sln { mail_conn_close(conn); return mail_err_proto() }
    out_status[0] = mail_parse_uint(line.data, sp1 + 1, 3)

    // Read headers
    mut content_len = -1
    mut is_chunked = 0
    while 1 {
        mail_buf_clear(line)
        let hl = mail_conn_read_line(conn, line, 8192)
        if hl < 0 { mail_conn_close(conn); return hl }
        if hl == 0 { break }
        let hs = mail_buf_to_str(line)
        if mail_str_starts_ci(hs, "content-length:") != 0 {
            content_len = mail_str_parse_uint(mail_str_trim(str_from_u8(line.data, 15, hl - 15)))
        } else if mail_str_starts_ci(hs, "transfer-encoding:") != 0 && mail_str_contains_ci(hs, "chunked") != 0 {
            is_chunked = 1
        }
    }

    if is_chunked != 0 {
        while 1 {
            mail_buf_clear(line)
            let cl = mail_conn_read_line(conn, line, 256)
            if cl <= 0 { break }
            mut csz = 0
            mut i = 0
            while i < cl {
                let hv = mail_hex_val(line.data[i])
                if hv < 0 { break }
                csz = (csz << 4) + hv
                i += 1
            }
            if csz <= 0 { break }
            let _re = mail_conn_read_exact(conn, out_body, csz)
            mail_buf_clear(line)
            let _crlf = mail_conn_read_line(conn, line, 16)
        }
    } else if content_len > 0 {
        let _re = mail_conn_read_exact(conn, out_body, content_len)
    } else if content_len < 0 {
        while 1 {
            let av = mail_conn_fill(conn, c.timeout_ms)
            if av <= 0 { break }
            mail_buf_push_slice(out_body, conn.rbuf, conn.rpos, av)
            conn.rpos = 0
            conn.rlen = 0
        }
    }
    mail_conn_close(conn)
    return 0
}

pub fn jmap_get_session(c: JmapClient, well_known_path: str) -> JmapSession {
    mut path = well_known_path
    if len(path) == 0 { path = "/.well-known/jmap" }
    mut st = i64_buf(2)
    mut body = mail_buf_new(1024)
    let rc = jmap_http_exchange(c, "GET", path, "", st, body)
    if rc != 0 || st[0] < 200 || st[0] >= 300 {
        return JmapSession { api_url: "", download_url: "", upload_url: "", event_source_url: "", primary_mail_account: "", state: "", has_mail: 0, has_submission: 0, raw: "", valid: 0 }
    }
    return jmap_parse_session(mail_buf_to_str(body))
}

pub fn jmap_execute(c: JmapClient, api_path: str, req: JmapRequest) -> JmapResponse {
    mut path = api_path
    if len(path) == 0 { path = "/jmap" }
    mut st = i64_buf(2)
    mut body = mail_buf_new(2048)
    let rc = jmap_http_exchange(c, "POST", path, jmap_req_build(req), st, body)
    if rc != 0 {
        return JmapResponse { session_state: "", raw: "", status: 0, err: rc }
    }
    return jmap_parse_response(st[0], mail_buf_to_str(body))
}
