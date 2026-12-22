// Pure Rush Loopback HTTP/1.1 Server & Embedded Aspire-style Web Dashboard for Hub.
// Note: Rush 0.1.0 string literals preserve '\' literally, so all newlines/CRLF/quotes
// are emitted as explicit bytes or single quotes inside HTML/JS lines.

struct HubServer {
    srv_fd: int,
    port: int,
    store: HubStore,
    stack: HubStack,
    rbuf: u8_buf,
    wbuf: u8_buf,
    jw: JsonWriter,
    tests_dir: str,
    tls_ctx: int,
    is_tls: int,
    tls_cert_pem: str,
    tls_fingerprint: str,
    html_cache: u8_buf,
    html_len: int,
}

fn hub_str_eq_lit(s: str, lit: str) -> int {
    return str_eq(s, lit)
}

fn hub_default_tests_dir() -> str {
    let raw = io_env("RUSH_TEST_OUT")
    if len(raw) == 0 { return ".tests" }
    if hub_str_eq_lit(raw, "none") != 0 || hub_str_eq_lit(raw, "off") != 0 { return "" }
    return raw
}

pub fn hub_server_bind(port: int, mut store: HubStore, mut stack: HubStack) -> HubServer {
    let fd = io_listen("127.0.0.1", port, 32)
    mut bound = port
    if fd >= 0 {
        bound = io_socket(fd, 1)
        hub_stack_set_port(stack, bound)
    }
    return HubServer {
        srv_fd: fd,
        port: bound,
        store: store,
        stack: stack,
        rbuf: u8_buf(65536),
        wbuf: u8_buf(196608),
        jw: jw_new(262144, 32),
        tests_dir: hub_default_tests_dir(),
        tls_ctx: 0,
        is_tls: 0,
        tls_cert_pem: "",
        tls_fingerprint: "",
        html_cache: u8_buf(0),
        html_len: 0,
    }
}

pub fn hub_server_bind_tls(port: int, cert_path: str, key_path: str, mut store: HubStore, mut stack: HubStack) -> HubServer {
    let ctx = io_tls_make(0, cert_path, key_path)
    mut srv = hub_server_bind(port, store, stack)
    if ctx <= 0 {
        if srv.srv_fd >= 0 { io_close(srv.srv_fd); srv.srv_fd = -1 }
        return srv
    }
    srv.tls_ctx = ctx
    srv.is_tls = 1
    let cfd = io_open(cert_path, 0)
    if cfd >= 0 {
        mut cb = u8_buf(32768)
        mut tot = 0
        while tot < 32768 {
            let nr = io_read(cfd, cb, tot, 32768 - tot)
            if nr <= 0 { break }
            tot += nr
        }
        io_close(cfd)
        if tot > 0 {
            let cpem = io_string(cb, 0, tot)
            srv.tls_cert_pem = cpem
            let parsed = x509_parse_pem(cpem)
            if parsed.valid != 0 { srv.tls_fingerprint = parsed.fingerprint_sha256 }
        }
    }
    return srv
}

pub fn hub_server_bind_tls_pem(port: int, cert_pem: str, key_pem: str, mut store: HubStore, mut stack: HubStack) -> HubServer {
    let cn = len(cert_pem)
    let kn = len(key_pem)
    mut cb = u8_buf(cn + 4)
    mut kb = u8_buf(kn + 4)
    if cn > 0 { u8_write_str(cb, 0, cert_pem) }
    if kn > 0 { u8_write_str(kb, 0, key_pem) }
    let ctx = io_tls_make_mem(0, cb, cn, kb, kn)
    buf_fill(kb, 0)
    mut srv = hub_server_bind(port, store, stack)
    if ctx <= 0 {
        if srv.srv_fd >= 0 { io_close(srv.srv_fd); srv.srv_fd = -1 }
        return srv
    }
    srv.tls_ctx = ctx
    srv.is_tls = 1
    srv.tls_cert_pem = cert_pem
    let parsed = x509_parse_pem(cert_pem)
    if parsed.valid != 0 { srv.tls_fingerprint = parsed.fingerprint_sha256 }
    return srv
}

pub fn hub_server_bind_tls_auto(port: int, mut store: HubStore, mut stack: HubStack) -> HubServer {
    mut seed = u8_buf(32)
    let rc = io_random(seed, 0, 32)
    mut cert_pem = ""
    mut key_pem = ""
    if rc == 0 {
        cert_pem = x509_generate_self_signed_ed25519(seed, "localhost", "Rush Hub", "localhost", "127.0.0.1", 1)
        key_pem = pkcs8_encode_ed25519_pem(seed)
    }
    buf_fill(seed, 0)
    mut srv = hub_server_bind_tls_pem(port, cert_pem, key_pem, store, stack)
    if rc != 0 {
        if srv.srv_fd >= 0 { io_close(srv.srv_fd); srv.srv_fd = -1 }
        srv.port = 0
        srv.is_tls = 0
    }
    return srv
}

pub fn hub_server_set_client_ca_pem(mut srv: HubServer, ca_pem: str, require: int) -> int {
    if srv.tls_ctx <= 0 { return -22 }
    let cn = len(ca_pem)
    if cn <= 0 { return -22 }
    mut cb = u8_buf(cn + 4)
    u8_write_str(cb, 0, ca_pem)
    return io_tls_set_client_ca(srv.tls_ctx, cb, cn, require)
}

pub fn hub_server_cert_pem(srv: HubServer) -> str { return srv.tls_cert_pem }
pub fn hub_server_cert_fingerprint(srv: HubServer) -> str { return srv.tls_fingerprint }

pub fn hub_server_set_tests_dir(mut srv: HubServer, dir: str) -> int {
    srv.tests_dir = dir
    return 0
}

pub fn hub_server_fd(srv: HubServer) -> int { return srv.srv_fd }
pub fn hub_server_port(srv: HubServer) -> int { return srv.port }

pub fn hub_server_close(mut srv: HubServer) -> int {
    if srv.tls_ctx > 0 {
        io_tls_free(srv.tls_ctx)
        srv.tls_ctx = 0
    }
    if srv.srv_fd >= 0 {
        io_close(srv.srv_fd)
        srv.srv_fd = -1
    }
    return 0
}

fn hub_find_crlf(buf: u8_buf, start: int, end: int) -> int {
    mut i = start
    while i + 1 < end {
        let cr = u8_find_byte(buf, i, end - 1, 13)
        if cr < 0 { return -1 }
        if buf[cr + 1] == 10 { return cr }
        i = cr + 1
    }
    return -1
}

fn hub_find_hdr_end(buf: u8_buf, start: int, end: int) -> int {
    mut i = start
    while i + 3 < end {
        let cr = u8_find_byte(buf, i, end - 3, 13)
        if cr < 0 { return -1 }
        if u8_le(buf, cr, 4) == 168626701 { return cr }
        i = cr + 1
    }
    return -1
}

fn hub_ascii_eq_ci(buf: u8_buf, off: int, n: int, lower_lit: str) -> int {
    let ll = len(lower_lit)
    if n != ll || off < 0 || off > len(buf) || n > len(buf) - off { return 0 }
    mut eq = 0
    region {
        mut lb = u8_buf(ll + 2)
        u8_write_str(lb, 0, lower_lit)
        eq = 1
        mut i = 0
        while i < ll {
            mut ch = buf[off + i]
            if ch >= 65 && ch <= 90 { ch += 32 }
            if ch != lb[i] { eq = 0; break }
            i += 1
        }
    }
    return eq
}

fn hub_is_safe_rel_dir(buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 || n > 256 || off < 0 || off > len(buf) || n > len(buf) - off { return 0 }
    if buf[off] == 47 || buf[off] == 92 { return 0 }
    mut i = 0
    while i < n {
        let c = buf[off + i]
        if c == 0 || c == 13 || c == 10 || c == 92 { return 0 }
        if c == 46 && i + 1 < n && buf[off + i + 1] == 46 { return 0 }
        i += 1
    }
    return 1
}

fn hub_conn_read(fd: int, tls: int, mut buf: u8_buf, off: int, n: int, timeout_ms: int) -> int {
    if tls > 0 { return io_tls_net(tls, 1, buf, off, n, timeout_ms) }
    return io_net_read(fd, buf, off, n, timeout_ms)
}

fn hub_send_all(fd: int, tls: int, mut buf: u8_buf, off: int, n: int) -> int {
    mut sent = 0
    while sent < n {
        mut wn = 0
        if tls > 0 { wn = io_tls_net(tls, 2, buf, off + sent, n - sent, 3000) }
        else { wn = io_net_write(fd, buf, off + sent, n - sent, 3000) }
        if wn <= 0 { return -1 }
        sent += wn
    }
    return sent
}

fn hub_send_http(fd: int, tls: int, status: str, ctype: str, mut body: u8_buf, body_len: int) -> int {
    mut hdr = u8_buf(512)
    mut p = u8_write_str(hdr, 0, "HTTP/1.1 ")
    p += u8_write_str(hdr, p, status)
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    p += u8_write_str(hdr, p, "Content-Type: ")
    p += u8_write_str(hdr, p, ctype)
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    p += u8_write_str(hdr, p, "Content-Length: ")
    p += u8_write_int(hdr, p, body_len)
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    p += u8_write_str(hdr, p, "Connection: close")
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    hdr[p] = 13; hdr[p + 1] = 10; p += 2

    if hub_send_all(fd, tls, hdr, 0, p) < 0 { return -1 }
    if body_len > 0 {
        if hub_send_all(fd, tls, body, 0, body_len) < 0 { return -1 }
    }
    return 0
}

fn hub_send_json_ok(fd: int, tls: int, mut w: JsonWriter) -> int {
    return hub_send_http(fd, tls, "200 OK", "application/json", w.buf, jw_len(w))
}

fn hub_send_json_msg(fd: int, tls: int, status: str, ok_flag: int, msg: str, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "ok"); jw_bool(w, ok_flag)
    if ok_flag != 0 {
        jw_key_raw(w, "message"); jw_str(w, msg)
    } else {
        jw_key_raw(w, "error"); jw_str(w, msg)
    }
    jw_end_obj(w)
    return hub_send_http(fd, tls, status, "application/json", w.buf, jw_len(w))
}

// Returns 1 when buf[off..off+n] is a loopback authority: localhost, 127.0.0.1 or [::1],
// optionally followed by ":<port>". The port is not compared: a forwarded local port is fine,
// the name is what a page on another site cannot fake.
fn hub_is_local_authority(buf: u8_buf, off: int, n: int) -> int {
    mut hl = 0
    if n >= 9 && hub_ascii_eq_ci(buf, off, 9, "localhost") != 0 { hl = 9 }
    else if n >= 9 && u8_eq(buf, off, 9, "127.0.0.1") != 0 { hl = 9 }
    else if n >= 5 && u8_eq(buf, off, 5, "[::1]") != 0 { hl = 5 }
    if hl == 0 { return 0 }
    if n == hl { return 1 }
    if buf[off + hl] != 58 || n == hl + 1 || n > hl + 6 { return 0 }
    mut i = off + hl + 1
    while i < off + n {
        let d = (buf[i] & 255) - 48
        if d < 0 || d > 9 { return 0 }
        i += 1
    }
    return 1
}

// Returns 1 when buf[a..a+n] and buf[b..b+n] are equal ignoring ASCII case.
fn hub_span_eq_ci(buf: u8_buf, a: int, b: int, n: int) -> int {
    mut i = 0
    while i < n {
        mut x = buf[a + i] & 255
        mut y = buf[b + i] & 255
        if x >= 65 && x <= 90 { x += 32 }
        if y >= 65 && y <= 90 { y += 32 }
        if x != y { return 0 }
        i += 1
    }
    return 1
}

// The hub listens on loopback only. A request is served only when it was addressed to a
// loopback name, so a page on another site cannot reach the hub through its own DNS name.
// A management POST (/api/v1/... outside /api/v1/ingest/) that carries an Origin is served
// only when that origin is the page the hub itself served, so no other page can start or
// stop resources. Ingest endpoints accept any origin: telemetry SDKs post across origins.
// host/origin spans come from hub_read_req (len -1 = header absent).
fn hub_req_allowed(buf: u8_buf, meta: i64_buf, is_tls: int) -> int {
    if meta[8] <= 0 || hub_is_local_authority(buf, meta[7], meta[8]) == 0 { return 0 }
    if meta[6] != 2 || meta[10] < 0 { return 1 }
    if meta[3] < 8 || u8_eq(buf, meta[2], 8, "/api/v1/") == 0 { return 1 }
    if meta[3] >= 15 && u8_eq(buf, meta[2], 15, "/api/v1/ingest/") != 0 { return 1 }
    mut so = 7
    if is_tls != 0 { so = 8 }
    if meta[10] != so + meta[8] { return 0 }
    if is_tls != 0 {
        if hub_ascii_eq_ci(buf, meta[9], so, "https://") == 0 { return 0 }
    } else {
        if hub_ascii_eq_ci(buf, meta[9], so, "http://") == 0 { return 0 }
    }
    return hub_span_eq_ci(buf, meta[9] + so, meta[7], meta[8])
}

fn hub_read_req(fd: int, tls: int, mut buf: u8_buf, cap: int, mut meta: i64_buf) -> int {
    // The whole request must arrive within 5 s: the server handles one connection at a time,
    // so a peer that trickles bytes may not hold it longer than that.
    let t0 = io_now_ms()
    mut tot = 0
    mut hdr_end = -1
    while hdr_end < 0 {
        if tot >= cap { return -1 }
        mut tmo = 5000 - (io_now_ms() - t0)
        if tmo <= 0 { return -1 }
        if tmo > 2000 { tmo = 2000 }
        let nr = hub_conn_read(fd, tls, buf, tot, cap - tot, tmo)
        if nr <= 0 { return -1 }
        mut sf = tot - 3
        if sf < 0 { sf = 0 }
        tot += nr
        hdr_end = hub_find_hdr_end(buf, sf, tot)
    }

    // Parse method & request-target strictly on line 0 (1=GET, 2=POST, 0=unsupported)
    let nl0 = hub_find_crlf(buf, 0, hdr_end)
    mut line0_end = hdr_end
    if nl0 >= 0 { line0_end = nl0 }
    mut sp1 = u8_find_byte(buf, 0, line0_end, 32)
    if sp1 <= 0 { return -1 }
    mut method = 0
    if sp1 == 3 && u8_eq(buf, 0, 3, "GET") != 0 { method = 1 }
    else if sp1 == 4 && u8_eq(buf, 0, 4, "POST") != 0 { method = 2 }

    let tgt_start = sp1 + 1
    let sp2 = u8_find_byte(buf, tgt_start, line0_end, 32)
    if sp2 <= tgt_start { return -1 }

    let qm = u8_find_byte(buf, tgt_start, sp2, 63) // '?'
    mut path_end = sp2
    mut q_off = 0
    mut q_len = 0
    if qm >= tgt_start && qm < sp2 {
        path_end = qm
        q_off = qm + 1
        q_len = sp2 - q_off
    }

    // Parse Content-Length strictly; reject Transfer-Encoding and duplicate/overflowing Content-Length
    mut cl = 0
    mut seen_cl = 0
    mut host_off = 0
    mut host_len = -1
    mut origin_off = 0
    mut origin_len = -1
    mut p = nl0 + 2
    while nl0 >= 0 && p < hdr_end {
        mut nl = hub_find_crlf(buf, p, hdr_end)
        if nl < 0 { nl = hdr_end }
        let col = u8_find_byte(buf, p, nl, 58)
        if col > p {
            if hub_ascii_eq_ci(buf, p, col - p, "transfer-encoding") != 0 {
                return -1
            }
            let is_host = hub_ascii_eq_ci(buf, p, col - p, "host")
            if is_host != 0 || hub_ascii_eq_ci(buf, p, col - p, "origin") != 0 {
                mut h0 = col + 1
                while h0 < nl && (buf[h0] == 32 || buf[h0] == 9) { h0 += 1 }
                mut h1 = nl
                while h1 > h0 && (buf[h1 - 1] == 32 || buf[h1 - 1] == 9) { h1 -= 1 }
                if is_host != 0 {
                    if host_len >= 0 { return -1 }
                    host_off = h0
                    host_len = h1 - h0
                } else {
                    if origin_len >= 0 { return -1 }
                    origin_off = h0
                    origin_len = h1 - h0
                }
            }
            if hub_ascii_eq_ci(buf, p, col - p, "content-length") != 0 {
                if seen_cl != 0 { return -1 }
                seen_cl = 1
                mut v0 = col + 1
                while v0 < nl && (buf[v0] == 32 || buf[v0] == 9) { v0 += 1 }
                mut v1 = nl
                while v1 > v0 && (buf[v1 - 1] == 32 || buf[v1 - 1] == 9) { v1 -= 1 }
                if v1 <= v0 { return -1 }
                mut acc = 0
                mut vi = v0
                while vi < v1 {
                    let d = (buf[vi] & 255) - 48
                    if d < 0 || d > 9 { return -1 }
                    if acc > 922337203685477580 || (acc == 922337203685477580 && d > 7) { return -1 }
                    acc = acc * 10 + d
                    vi += 1
                }
                cl = acc
            }
        }
        p = nl + 2
    }

    let bstart = hdr_end + 4
    if bstart > cap || cl > cap - bstart { return -1 }
    while tot < bstart + cl {
        mut btmo = 5000 - (io_now_ms() - t0)
        if btmo <= 0 { return -1 }
        if btmo > 2000 { btmo = 2000 }
        let nr = hub_conn_read(fd, tls, buf, tot, bstart + cl - tot, btmo)
        if nr <= 0 { return -1 }
        tot += nr
    }

    meta[0] = bstart
    meta[1] = cl
    meta[2] = tgt_start
    meta[3] = path_end - tgt_start
    meta[4] = q_off
    meta[5] = q_len
    meta[6] = method
    meta[7] = host_off
    meta[8] = host_len
    meta[9] = origin_off
    meta[10] = origin_len
    return tot
}

// Extracts query param `<key>=<val>` from buf[q_off..q_off+q_len] into `out_span[0..2]`
fn hub_query_param(buf: u8_buf, q_off: int, q_len: int, key_eq: str, mut out_span: i64_buf) -> int {
    let kl = len(key_eq)
    out_span[0] = 0
    out_span[1] = 0
    mut p = q_off
    let end = q_off + q_len
    while p < end {
        let amp = u8_find_byte(buf, p, end, 38)
        mut seg_end = amp
        if amp < 0 || amp >= end { seg_end = end }
        if seg_end - p > kl && u8_eq(buf, p, kl, key_eq) != 0 {
            out_span[0] = p + kl
            out_span[1] = seg_end - (p + kl)
            return 1
        }
        p = seg_end + 1
    }
    return 0
}

fn hub_query_name(buf: u8_buf, q_off: int, q_len: int, mut out_span: i64_buf) -> int {
    return hub_query_param(buf, q_off, q_len, "name=", out_span)
}

// Matches `/api/<project_id>/envelope[/]` (returns 1) or `/api/<project_id>/store[/]` (returns 2).
fn hub_match_sentry_path(buf: u8_buf, path_off: int, path_len: int, mut proj_span: i64_buf) -> int {
    proj_span[0] = 0
    proj_span[1] = 0
    if path_len < 12 || u8_eq(buf, path_off, 5, "/api/") == 0 { return 0 }
    mut end = path_off + path_len
    if buf[end - 1] == 47 { end -= 1 }
    let p_start = path_off + 5
    let sl = u8_find_byte(buf, p_start, end, 47)
    if sl <= p_start || sl >= end { return 0 }
    let plen = sl - p_start
    if plen > 64 { return 0 }
    let tail_off = sl + 1
    let tail_len = end - tail_off
    if tail_len == 8 && u8_eq(buf, tail_off, 8, "envelope") != 0 {
        proj_span[0] = p_start; proj_span[1] = plen
        return 1
    }
    if tail_len == 5 && u8_eq(buf, tail_off, 5, "store") != 0 {
        proj_span[0] = p_start; proj_span[1] = plen
        return 2
    }
    return 0
}

fn hub_write_sentry_dsn_json(port: int, mut w: JsonWriter) -> int {
    mut b = u8_buf(256)
    mut p = u8_write_str(b, 0, "http://rush@127.0.0.1:")
    p += u8_write_int(b, p, port)
    p += u8_write_str(b, p, "/1")
    let dsn = io_string(b, 0, p)

    p = u8_write_str(b, 0, "http://127.0.0.1:")
    p += u8_write_int(b, p, port)
    p += u8_write_str(b, p, "/api/1/envelope/")
    let env_url = io_string(b, 0, p)

    p = u8_write_str(b, 0, "http://127.0.0.1:")
    p += u8_write_int(b, p, port)
    p += u8_write_str(b, p, "/api/1/store/")
    let st_url = io_string(b, 0, p)

    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "ok"); jw_bool(w, 1)
    jw_key_raw(w, "dsn"); jw_str(w, dsn)
    jw_key_raw(w, "project_id"); jw_str(w, "1")
    jw_key_raw(w, "envelope_url"); jw_str(w, env_url)
    jw_key_raw(w, "store_url"); jw_str(w, st_url)
    jw_end_obj(w)
    return jw_err(w)
}

fn _hs(mut b: u8_buf, p: int, line: str) -> int {
    let n = len(line)
    if n > 0 { u8_write_str(b, p, line) }
    b[p + n] = 10
    return p + n + 1
}

pub fn hub_emit_dashboard_html(mut b: u8_buf) -> int {
    mut p = 0
    p = _hs(b, p, "<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'>")
    p = _hs(b, p, "<meta name='viewport' content='width=device-width,initial-scale=1'>")
    p = _hs(b, p, "<title>Rush Hub — Allure, TestOps &amp; Telemetry</title><style>")
    p = _hs(b, p, ":root{--bg:#0d1117;--card:#161b22;--bd:#30363d;--fg:#e6edf3;--mut:#8b949e;--acc:#58a6ff;--ok:#3fb950;--bad:#f85149;--warn:#d29922;--purp:#a371f7}")
    p = _hs(b, p, "*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:13px/1.45 ui-sans-serif,system-ui,sans-serif}")
    p = _hs(b, p, ".shell{display:flex;min-height:100vh}")
    p = _hs(b, p, ".side{width:256px;flex-shrink:0;position:sticky;top:0;height:100vh;overflow-y:auto;display:flex;flex-direction:column;border-right:1px solid var(--bd);background:var(--card)}")
    p = _hs(b, p, ".side-brand{display:flex;align-items:center;gap:8px;padding:14px 16px;border-bottom:1px solid var(--bd)}")
    p = _hs(b, p, ".side-brand .sub{display:block;font-size:10.5px;color:var(--mut);margin-top:1px}")
    p = _hs(b, p, ".side-nav{flex:1;padding:10px 8px;display:flex;flex-direction:column;gap:2px}")
    p = _hs(b, p, ".side-sec{font-size:10.5px;font-weight:600;text-transform:uppercase;letter-spacing:.6px;color:var(--mut);padding:12px 10px 4px}")
    p = _hs(b, p, ".side-sec:first-child{padding-top:2px}")
    p = _hs(b, p, ".side-nav button.tab{width:100%;display:flex;align-items:center;justify-content:space-between;gap:6px;background:transparent;color:var(--mut);border:0;border-left:3px solid transparent;border-radius:0 6px 6px 0;padding:7px 10px;cursor:pointer;font-size:12.5px;text-align:left}")
    p = _hs(b, p, ".side-nav button.tab:hover{background:rgba(139,148,158,.1);color:var(--fg)}")
    p = _hs(b, p, ".side-nav button.tab.on{background:rgba(88,166,255,.12);color:var(--acc);border-left-color:var(--acc);font-weight:600}")
    p = _hs(b, p, ".tab-l{display:inline-flex;align-items:center;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}")
    p = _hs(b, p, ".tab-b{font-size:11px;font-weight:600;color:var(--mut);background:#090c10;border:1px solid var(--bd);border-radius:99px;padding:0 7px;min-width:22px;text-align:center;line-height:17px;flex-shrink:0}")
    p = _hs(b, p, ".side-nav button.tab.on .tab-b{color:var(--acc);border-color:rgba(88,166,255,.4);background:rgba(88,166,255,.1)}")
    p = _hs(b, p, ".side-foot{padding:10px 14px;border-top:1px solid var(--bd);font-size:11.5px;color:var(--mut);display:flex;align-items:center;gap:6px}")
    p = _hs(b, p, ".dot-ok{width:7px;height:7px;border-radius:50%;background:var(--ok);flex-shrink:0}")
    p = _hs(b, p, ".content{flex:1;min-width:0;display:flex;flex-direction:column}")
    p = _hs(b, p, ".topbar{display:flex;align-items:center;justify-content:space-between;padding:12px 22px;border-bottom:1px solid var(--bd);background:var(--card)}")
    p = _hs(b, p, ".topbar h1{margin:0;font-size:15px;font-weight:600;display:inline-flex;align-items:center;gap:6px}")
    p = _hs(b, p, ".subnav,.fbar{display:flex;gap:6px;padding:8px 0;margin-bottom:10px;flex-wrap:wrap;align-items:center;border:0}")
    p = _hs(b, p, "button.stab{background:transparent;color:var(--mut);border:1px solid var(--bd);padding:5px 11px;border-radius:6px;cursor:pointer;font-size:12px}")
    p = _hs(b, p, "button.stab.on{background:var(--acc);color:#0d1117;border-color:var(--acc);font-weight:600}")
    p = _hs(b, p, "button.act{background:var(--card);color:var(--fg);border:1px solid var(--bd);padding:4px 9px;border-radius:5px;cursor:pointer;font-size:12px;margin-right:4px}")
    p = _hs(b, p, "button.act:hover{border-color:var(--acc)}")
    p = _hs(b, p, "input.ctl,select.ctl{background:#090c10;color:var(--fg);border:1px solid var(--bd);padding:5px 8px;border-radius:6px;font-size:12px}")
    p = _hs(b, p, "main{padding:16px 22px;max-width:1440px;width:100%;margin:0 auto}")
    p = _hs(b, p, "@media(max-width:860px){.shell{flex-direction:column}.side{width:100%;height:auto;position:static;border-right:0;border-bottom:1px solid var(--bd)}.side-nav{flex-direction:row;flex-wrap:wrap;padding:6px 8px}.side-sec{display:none}.side-nav button.tab{width:auto;border-left:0;border-radius:6px;padding:5px 9px}.side-nav button.tab.on{background:var(--acc);color:#0d1117}.side-nav button.tab.on .tab-b{color:#0d1117;border-color:rgba(13,17,23,.25);background:rgba(13,17,23,.12)}.side-foot{display:none}}")
    p = _hs(b, p, ".cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(145px,1fr));gap:10px;margin-bottom:14px}")
    p = _hs(b, p, ".card{background:var(--card);border:1px solid var(--bd);border-radius:8px;padding:11px}")
    p = _hs(b, p, ".card .k{color:var(--mut);font-size:11px;text-transform:uppercase;letter-spacing:.4px}.card .v{font-size:20px;font-weight:700;margin-top:2px}")
    p = _hs(b, p, "table{width:100%;border-collapse:collapse;background:var(--card);border:1px solid var(--bd);border-radius:8px;overflow:hidden;margin-bottom:12px}")
    p = _hs(b, p, "th,td{text-align:left;padding:8px 11px;border-bottom:1px solid var(--bd);font-size:12px}th{color:var(--mut);font-weight:600}")
    p = _hs(b, p, ".pill{display:inline-block;padding:1px 7px;border-radius:99px;font-size:11px;font-weight:600;margin-right:3px}")
    p = _hs(b, p, ".ok{background:rgba(63,185,80,.15);color:var(--ok)}.bad{background:rgba(248,81,73,.15);color:var(--bad)}.warn{background:rgba(210,153,34,.15);color:var(--warn)}.info{background:rgba(88,166,255,.15);color:var(--acc)}.flaky{background:rgba(163,113,247,.18);color:var(--purp)}")
    p = _hs(b, p, "pre{background:#090c10;border:1px solid var(--bd);border-radius:8px;padding:10px;overflow:auto;max-height:280px;font:12px/1.45 ui-monospace,monospace;margin:6px 0}")
    p = _hs(b, p, "svg.g{width:100%;height:190px;background:var(--card);border:1px solid var(--bd);border-radius:8px;margin-bottom:14px}")
    p = _hs(b, p, ".bar{height:8px;background:var(--acc);border-radius:4px;min-width:4px;display:inline-block;vertical-align:middle}")
    p = _hs(b, p, ".split{display:grid;grid-template-columns:1.15fr 1fr;gap:14px;align-items:start}@media(max-width:900px){.split{grid-template-columns:1fr}}")
    p = _hs(b, p, ".panel{background:var(--card);border:1px solid var(--bd);border-radius:8px;padding:12px}")
    p = _hs(b, p, ".tree-row{display:flex;justify-content:space-between;align-items:center;padding:6px 8px;border-radius:6px;cursor:pointer;border-bottom:1px solid rgba(48,54,61,.45)}")
    p = _hs(b, p, ".tree-row:hover,.tree-row.sel{background:rgba(88,166,255,.12)}")
    p = _hs(b, p, ".tree-grp{font-weight:600;color:var(--fg);padding:6px 4px;cursor:pointer;user-select:none}.tree-kid{padding-left:16px;border-left:1px solid var(--bd);margin-left:7px}")
    p = _hs(b, p, ".step{padding:5px 8px;background:#090c10;border-left:2px solid var(--acc);margin:4px 0;border-radius:4px}")
    p = _hs(b, p, ".kv{display:flex;gap:8px;font-size:12px;padding:3px 0;border-bottom:1px solid rgba(48,54,61,.35)}.kv b{color:var(--mut);min-width:105px;display:inline-flex;align-items:center}")
    p = _hs(b, p, ".ico{width:13px;height:13px;margin-right:5px;flex-shrink:0;display:inline-block;vertical-align:-2px}")
    p = _hs(b, p, ".ico-lg{width:16px;height:16px;margin-right:6px;vertical-align:-3px}")
    p = _hs(b, p, ".stab,.act,.pill,.card .k{display:inline-flex;align-items:center}")
    p = _hs(b, p, ".desc-box{background:rgba(88,166,255,.07);border:1px solid rgba(88,166,255,.25);border-radius:6px;padding:8px 10px;margin:8px 0;font-size:12.5px;line-height:1.5;color:var(--fg)}")
    p = _hs(b, p, ".res-desc{color:var(--mut);font-size:11.5px;margin-top:2px;max-width:340px}")
    p = _hs(b, p, ".h-ico{display:inline-flex;align-items:center;margin:10px 0 4px}")
    p = _hs(b, p, ".grid2{display:grid;grid-template-columns:1fr 1fr;gap:12px}@media(max-width:900px){.grid2{grid-template-columns:1fr}}")
    p = _hs(b, p, ".muted{color:var(--mut);font-size:12px}")
    p = _hs(b, p, ".tchain{display:flex;align-items:center;gap:5px;flex-wrap:wrap;margin:6px 0 10px}")
    p = _hs(b, p, ".tarrow{color:var(--mut);font-size:11px}")
    p = _hs(b, p, ".svc-b{display:inline-flex;align-items:center;gap:3px;padding:1px 7px;border-radius:5px;font-size:11px;font-weight:600;border:1px solid transparent;white-space:nowrap}")
    p = _hs(b, p, ".wf-hdr,.wf-row{display:grid;grid-template-columns:minmax(280px,44%) 1fr;align-items:center;gap:10px;padding:5px 8px;border-bottom:1px solid rgba(48,54,61,.45)}")
    p = _hs(b, p, ".wf-hdr{font-size:11px;color:var(--mut);font-weight:600;background:#090c10;border-radius:6px 6px 0 0;border:1px solid var(--bd);border-bottom:1px solid var(--bd)}")
    p = _hs(b, p, ".wf-row{cursor:pointer;font-size:12px}.wf-row:hover,.wf-row.sel{background:rgba(88,166,255,.12)}")
    p = _hs(b, p, ".wf-name{display:flex;align-items:center;gap:5px;min-width:0;overflow:hidden}")
    p = _hs(b, p, ".wf-op{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}")
    p = _hs(b, p, ".wf-branch{color:var(--mut);font-family:ui-monospace,monospace;font-size:11px;flex-shrink:0;opacity:.75}")
    p = _hs(b, p, ".wf-track{position:relative;height:20px;background:rgba(9,12,16,.75);border-radius:4px;overflow:hidden;border:1px solid rgba(48,54,61,.5)}")
    p = _hs(b, p, ".wf-bar{position:absolute;top:3px;height:12px;border-radius:3px;min-width:4px}")
    p = _hs(b, p, ".wf-dur{position:absolute;top:2px;font-size:10.5px;color:var(--fg);white-space:nowrap;pointer-events:none;text-shadow:0 1px 2px #090c10}")
    p = _hs(b, p, ".wf-ruler{display:flex;justify-content:space-between;gap:6px;font-size:10px;color:var(--mut);font-family:ui-monospace,monospace;white-space:nowrap}")
    p = _hs(b, p, ".tr-list{display:flex;flex-direction:column;gap:8px}")
    p = _hs(b, p, ".tr-card{background:var(--card);border:1px solid var(--bd);border-radius:8px;overflow:hidden}")
    p = _hs(b, p, ".tr-card.open{border-color:rgba(88,166,255,.5)}")
    p = _hs(b, p, ".tr-head{display:flex;align-items:center;gap:8px;padding:9px 12px;cursor:pointer;user-select:none;flex-wrap:wrap}")
    p = _hs(b, p, ".tr-head:hover{background:rgba(88,166,255,.08)}")
    p = _hs(b, p, ".tr-chev{color:var(--mut);width:14px;display:inline-flex;justify-content:center;flex-shrink:0;font-size:12px}")
    p = _hs(b, p, ".tr-main{display:flex;align-items:center;gap:6px;min-width:0;flex:1;flex-wrap:wrap}")
    p = _hs(b, p, ".tr-meta{display:flex;align-items:center;gap:8px;margin-left:auto;flex-shrink:0;flex-wrap:wrap}")
    p = _hs(b, p, ".tr-dur-bar{width:64px;height:6px;background:#090c10;border:1px solid var(--bd);border-radius:99px;overflow:hidden;display:inline-block;vertical-align:middle}")
    p = _hs(b, p, ".tr-dur-fill{height:100%;border-radius:99px}")
    p = _hs(b, p, ".tr-body{padding:12px 14px;border-top:1px solid var(--bd);background:rgba(9,12,16,.35)}")
    p = _hs(b, p, ".tr-stats{display:flex;gap:12px;flex-wrap:wrap;align-items:center;padding:8px 12px;background:var(--card);border:1px solid var(--bd);border-radius:8px;margin-bottom:10px;font-size:12px}")
    p = _hs(b, p, ".tr-brk{display:flex;height:8px;border-radius:99px;overflow:hidden;background:#090c10;border:1px solid var(--bd);margin:6px 0 8px}")
    p = _hs(b, p, ".tr-brk-leg{display:flex;gap:10px;flex-wrap:wrap;align-items:center;margin-bottom:10px;font-size:11.5px}")
    p = _hs(b, p, ".sp-box{background:#090c10;border:1px solid var(--bd);border-radius:6px;padding:10px 12px;margin:4px 8px 8px 24px}")
    p = _hs(b, p, ".pager{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap;margin:10px 0}")
    p = _hs(b, p, ".pager-btns{display:flex;align-items:center;gap:4px;flex-wrap:wrap}")
    p = _hs(b, p, "button.pg{background:var(--card);color:var(--fg);border:1px solid var(--bd);padding:4px 9px;border-radius:5px;cursor:pointer;font-size:12px;min-width:30px}")
    p = _hs(b, p, "button.pg:hover:not(:disabled){border-color:var(--acc)}")
    p = _hs(b, p, "button.pg.on{background:var(--acc);color:#0d1117;border-color:var(--acc);font-weight:600}")
    p = _hs(b, p, "button.pg:disabled{opacity:.4;cursor:default}")
    p = _hs(b, p, "button.act.on{background:rgba(248,81,73,.15);border-color:var(--bad);color:var(--bad)}")
    p = _hs(b, p, ".act-grp{display:inline-flex;align-items:center;gap:5px;white-space:nowrap}")
    p = _hs(b, p, "button.act.ic{width:28px;height:28px;padding:0;margin:0;justify-content:center;border-radius:6px;transition:background .15s,border-color .15s,transform .1s}")
    p = _hs(b, p, "button.act.ic .ico{margin-right:0;width:14px;height:14px}")
    p = _hs(b, p, "button.act.ic:active{transform:scale(.94)}")
    p = _hs(b, p, "button.act.ic-ok{color:var(--ok);background:rgba(63,185,80,.14);border-color:rgba(63,185,80,.42)}button.act.ic-ok:hover{background:rgba(63,185,80,.26);border-color:var(--ok)}")
    p = _hs(b, p, "button.act.ic-bad{color:var(--bad);background:rgba(248,81,73,.14);border-color:rgba(248,81,73,.42)}button.act.ic-bad:hover{background:rgba(248,81,73,.26);border-color:var(--bad)}")
    p = _hs(b, p, "button.act.ic-warn{color:var(--warn);background:rgba(210,153,34,.14);border-color:rgba(210,153,34,.42)}button.act.ic-warn:hover{background:rgba(210,153,34,.26);border-color:var(--warn)}")
    p = _hs(b, p, "button.act.ic-acc{color:var(--acc);background:rgba(88,166,255,.14);border-color:rgba(88,166,255,.42)}button.act.ic-acc:hover,button.act.ic-acc.sel{background:rgba(88,166,255,.28);border-color:var(--acc)}")
    p = _hs(b, p, "#topnav .tab[data-tab='resources'] .ico{color:var(--acc)}#topnav .tab[data-tab='logs'] .ico{color:#39c5cf}#topnav .tab[data-tab='traces'] .ico{color:var(--purp)}#topnav .tab[data-tab='errors'] .ico{color:var(--bad)}#topnav .tab[data-tab='metrics'] .ico{color:var(--ok)}#topnav .tab[data-tab='tests'] .ico{color:var(--ok)}#topnav .tab[data-tab='benches'] .ico{color:var(--warn)}")
    p = _hs(b, p, ".tl-card{background:var(--card);border:1px solid var(--bd);border-radius:8px;overflow:hidden;margin-bottom:12px}")
    p = _hs(b, p, ".tl-head{display:flex;align-items:center;gap:8px;padding:9px 12px;border-bottom:1px solid var(--bd);flex-wrap:wrap;background:rgba(9,12,16,.45)}")
    p = _hs(b, p, ".tl-gantt{padding:8px 12px 10px;border-bottom:1px solid var(--bd);background:rgba(9,12,16,.25)}")
    p = _hs(b, p, ".tl-lane{display:grid;grid-template-columns:64px 1fr;align-items:center;gap:8px;margin-top:5px}")
    p = _hs(b, p, ".tl-lane-lbl{font:11px ui-monospace,monospace;color:var(--mut);text-align:right;white-space:nowrap}")
    p = _hs(b, p, ".tl-lane-track{position:relative;height:24px;background:rgba(9,12,16,.8);border:1px solid rgba(48,54,61,.55);border-radius:4px;overflow:hidden;background-image:linear-gradient(to right,rgba(48,54,61,.3) 1px,transparent 1px);background-size:25% 100%}")
    p = _hs(b, p, ".tl-seg{position:absolute;top:3px;height:16px;border-radius:3px;min-width:5px;cursor:pointer;display:flex;align-items:center;padding:0 5px;font-size:10.5px;font-weight:600;color:#090c10;overflow:hidden;white-space:nowrap;text-overflow:ellipsis;opacity:.92;transition:opacity .12s,filter .12s}")
    p = _hs(b, p, ".tl-seg:hover{opacity:1;filter:brightness(1.12);z-index:2}")
    p = _hs(b, p, ".tl-seg.sel{opacity:1;outline:2px solid var(--fg);outline-offset:1px;z-index:3}")
    p = _hs(b, p, ".tl-gap{position:absolute;top:0;bottom:0;background:repeating-linear-gradient(-45deg,rgba(139,148,158,.12),rgba(139,148,158,.12) 3px,transparent 3px,transparent 6px);border-left:1px dashed rgba(139,148,158,.45);border-right:1px dashed rgba(139,148,158,.45);pointer-events:none;z-index:1}")
    p = _hs(b, p, ".tl-gap-tag{position:absolute;top:1px;left:50%;transform:translateX(-50%);font:9.5px ui-monospace,monospace;color:var(--mut);background:#090c10;padding:0 3px;border-radius:3px;white-space:nowrap;border:1px solid rgba(48,54,61,.7)}")
    p = _hs(b, p, ".tl-grid{background-image:linear-gradient(to right,rgba(48,54,61,.3) 1px,transparent 1px);background-size:25% 100%}")
    p = _hs(b, p, ".tl-time{font:11px ui-monospace,monospace;color:var(--mut);flex-shrink:0}")
    p = _hs(b, p, ".tl-lane-tag{font:10px ui-monospace,monospace;color:var(--mut);background:#090c10;border:1px solid var(--bd);border-radius:4px;padding:0 4px;flex-shrink:0}")
    p = _hs(b, p, ".tl-det{padding:10px 12px;background:rgba(9,12,16,.55);border-bottom:1px solid var(--bd)}")
    p = _hs(b, p, ".tl-mode-grp{display:inline-flex;border:1px solid var(--bd);border-radius:6px;overflow:hidden}.tl-mode-grp button{border:0;border-radius:0;margin:0}.tl-mode-grp button.on{background:var(--acc);color:#0d1117;font-weight:600}")
    p = _hs(b, p, "button.act.tl-on{background:rgba(88,166,255,.15);border-color:var(--acc);color:var(--acc)}")
    p = _hs(b, p, ".log-row{cursor:pointer}.log-row:hover{background:rgba(88,166,255,.07)}.log-row.open{background:rgba(88,166,255,.1)}")
    p = _hs(b, p, ".log-msg{display:flex;align-items:baseline;gap:6px;min-width:0}.log-msg-txt{word-break:break-word}")
    p = _hs(b, p, ".log-det-row td{padding:0;background:rgba(9,12,16,.45);border-bottom:1px solid var(--bd)}")
    p = _hs(b, p, ".log-box{padding:10px 14px 12px 28px;border-left:2px solid var(--acc);margin:4px 8px 8px 10px;background:#090c10;border-radius:0 6px 6px 0}")
    p = _hs(b, p, ".log-sec{font-size:10.5px;font-weight:600;text-transform:uppercase;letter-spacing:.5px;color:var(--mut);margin:8px 0 4px}.log-sec:first-child{margin-top:0}")
    p = _hs(b, p, ".log-tpl-row{display:flex;align-items:center;gap:6px;flex-wrap:wrap;background:rgba(163,113,247,.08);border:1px solid rgba(163,113,247,.25);border-radius:6px;padding:6px 9px}")
    p = _hs(b, p, ".log-tpl-code{font:12px/1.4 ui-monospace,monospace;color:#d2a8ff;word-break:break-word;flex:1;min-width:140px}")
    p = _hs(b, p, ".log-params{display:flex;flex-direction:column;border:1px solid var(--bd);border-radius:6px;overflow:hidden;background:var(--card)}")
    p = _hs(b, p, ".log-param{display:grid;grid-template-columns:minmax(120px,220px) 1fr auto;gap:10px;align-items:center;padding:5px 10px;border-bottom:1px solid rgba(48,54,61,.45);font-size:12px;cursor:pointer}")
    p = _hs(b, p, ".log-param:last-child{border-bottom:0}.log-param:hover{background:rgba(88,166,255,.1)}")
    p = _hs(b, p, ".log-pk{font-family:ui-monospace,monospace;color:var(--mut);font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}")
    p = _hs(b, p, ".log-pv{font-family:ui-monospace,monospace;color:var(--fg);word-break:break-word}")
    p = _hs(b, p, ".log-meta{display:flex;gap:12px;flex-wrap:wrap;align-items:center;font-size:11.5px;color:var(--mut);margin-top:8px}")
    p = _hs(b, p, "</style></head><body>")
    p = _hs(b, p, "<div class='shell'><aside class='side'><div class='side-brand'><span id='brand-ico' style='color:var(--acc);display:inline-flex'></span><div><strong>Rush Hub</strong><span class='sub'>Aspire &middot; OTEL &middot; Allure</span></div></div>")
    p = _hs(b, p, "<nav class='side-nav' id='topnav'>")
    p = _hs(b, p, "<div class='side-sec'>Runtime</div>")
    p = _hs(b, p, "<button class='tab on' data-tab='resources' data-ico='layers' data-title='Resources &amp; Graph' onclick='go(this.dataset.tab,this)'><span class='tab-l'>Resources &amp; Graph</span><span class='tab-b' id='b-resources'>0</span></button>")
    p = _hs(b, p, "<div class='side-sec'>Telemetry</div>")
    p = _hs(b, p, "<button class='tab' data-tab='logs' data-ico='file' data-title='Logs' onclick='go(this.dataset.tab,this)'><span class='tab-l'>Logs</span><span class='tab-b' id='b-logs'>0</span></button>")
    p = _hs(b, p, "<button class='tab' data-tab='traces' data-ico='git' data-title='Traces' onclick='go(this.dataset.tab,this)'><span class='tab-l'>Traces</span><span class='tab-b' id='b-traces'>0</span></button>")
    p = _hs(b, p, "<button class='tab' data-tab='errors' data-ico='bug' data-title='Errors (Sentry)' onclick='go(this.dataset.tab,this)'><span class='tab-l'>Errors (Sentry)</span><span class='tab-b' id='b-errors'>0</span></button>")
    p = _hs(b, p, "<button class='tab' data-tab='metrics' data-ico='chart' data-title='Metrics' onclick='go(this.dataset.tab,this)'><span class='tab-l'>Metrics</span><span class='tab-b' id='b-metrics'>0</span></button>")
    p = _hs(b, p, "<div class='side-sec'>Quality</div>")
    p = _hs(b, p, "<button class='tab' data-tab='tests' data-ico='check_sq' data-title='Tests (Allure / TestOps)' onclick='go(this.dataset.tab,this)'><span class='tab-l'>Tests (Allure / TestOps)</span><span class='tab-b' id='b-tests'>0</span></button>")
    p = _hs(b, p, "<button class='tab' data-tab='benches' data-ico='gauge' data-title='Benchmarks' onclick='go(this.dataset.tab,this)'><span class='tab-l'>Benchmarks</span><span class='tab-b' id='b-benches'>0</span></button>")
    p = _hs(b, p, "</nav><div class='side-foot'><span class='dot-ok'></span><span id='st'>loading...</span></div></aside>")
    p = _hs(b, p, "<div class='content'><div class='topbar'><h1 id='page-title'>Resources &amp; Graph</h1><div id='st-top' class='muted'>loading...</div></div><main><div class='cards' id='summary'></div><div id='view'></div></main></div></div><script>")
    p = _hs(b, p, "const IC={zap:'<path d=\x22M13 2L3 14h9l-1 8 10-12h-9l1-8z\x22/>',layers:'<path d=\x22M12 2L2 7l10 5 10-5-10-5zM2 17l10 5 10-5M2 12l10 5 10-5\x22/>',bug:'<rect x=\x228\x22 y=\x226\x22 width=\x228\x22 height=\x2214\x22 rx=\x224\x22/><path d=\x22M19 7l-3 2M5 7l3 2M19 19l-3-2M5 19l3-2M20 13h-4M4 13h4M10 4l-1-2M14 4l1-2\x22/>',git:'<circle cx=\x2218\x22 cy=\x2218\x22 r=\x223\x22/><circle cx=\x226\x22 cy=\x226\x22 r=\x223\x22/><path d=\x22M6 21V9a9 9 0 0 0 9 9\x22/>',file:'<path d=\x22M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z\x22/><path d=\x22M14 2v6h6M8 13h8M8 17h5\x22/>',chart:'<path d=\x22M3 3v18h18\x22/><path d=\x22M18 17V9M13 17V5M8 17v-3\x22/>',check_sq:'<rect x=\x223\x22 y=\x223\x22 width=\x2218\x22 height=\x2218\x22 rx=\x222\x22/><path d=\x22M9 12l2 2 4-4\x22/>',gauge:'<path d=\x22M12 14l4-4M3.34 19a10 10 0 1 1 17.32 0\x22/>',box:'<path d=\x22M21 8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16z\x22/><path d=\x22M3.3 7L12 12l8.7-5M12 22V12\x22/>',cart:'<circle cx=\x229\x22 cy=\x2221\x22 r=\x221\x22/><circle cx=\x2220\x22 cy=\x2221\x22 r=\x221\x22/><path d=\x22M1 1h4l2.7 13.4a2 2 0 0 0 2 1.6h9.7a2 2 0 0 0 2-1.6L23 6H6\x22/>',globe:'<circle cx=\x2212\x22 cy=\x2212\x22 r=\x2210\x22/><path d=\x22M2 12h20M12 2a15.3 15.3 0 0 1 4 10 15.3 15.3 0 0 1-4 10 15.3 15.3 0 0 1-4-10 15.3 15.3 0 0 1 4-10z\x22/>',db:'<ellipse cx=\x2212\x22 cy=\x225\x22 rx=\x229\x22 ry=\x223\x22/><path d=\x22M21 12c0 1.66-4 3-9 3s-9-1.34-9-3M3 5v14c0 1.66 4 3 9 3s9-1.34 9-3V5\x22/>',lock:'<rect x=\x223\x22 y=\x2211\x22 width=\x2218\x22 height=\x2211\x22 rx=\x222\x22/><path d=\x22M7 11V7a5 5 0 0 1 10 0v4\x22/>',server:'<rect x=\x222\x22 y=\x222\x22 width=\x2220\x22 height=\x228\x22 rx=\x222\x22/><rect x=\x222\x22 y=\x2214\x22 width=\x2220\x22 height=\x228\x22 rx=\x222\x22/><path d=\x22M6 6h.01M6 18h.01\x22/>',mail:'<rect x=\x222\x22 y=\x224\x22 width=\x2220\x22 height=\x2216\x22 rx=\x222\x22/><path d=\x22M22 7l-10 6L2 7\x22/>',cpu:'<rect x=\x224\x22 y=\x224\x22 width=\x2216\x22 height=\x2216\x22 rx=\x222\x22/><rect x=\x229\x22 y=\x229\x22 width=\x226\x22 height=\x226\x22/>',ok:'<circle cx=\x2212\x22 cy=\x2212\x22 r=\x2210\x22/><path d=\x22M9 12l2 2 4-4\x22/>',bad:'<circle cx=\x2212\x22 cy=\x2212\x22 r=\x2210\x22/><path d=\x22M15 9l-6 6M9 9l6 6\x22/>',warn:'<path d=\x22M10.3 3.9L1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z\x22/><path d=\x22M12 9v4M12 17h.01\x22/>',skip:'<circle cx=\x2212\x22 cy=\x2212\x22 r=\x2210\x22/><path d=\x22M8 12h8\x22/>',info:'<circle cx=\x2212\x22 cy=\x2212\x22 r=\x2210\x22/><path d=\x22M12 16v-4M12 8h.01\x22/>',play:'<polygon points=\x225 3 19 12 5 21 5 3\x22/>',stop:'<rect x=\x226\x22 y=\x226\x22 width=\x2212\x22 height=\x2212\x22 rx=\x221\x22/>',refresh:'<path d=\x22M21 12a9 9 0 1 1-2.64-6.36L21 8\x22/><path d=\x22M21 3v5h-5\x22/>',term:'<path d=\x22M4 17l6-6-6-6M12 19h8\x22/>',pie:'<path d=\x22M21.2 15.9A10 10 0 1 1 8 2.8\x22/><path d=\x22M22 12A10 10 0 0 0 12 2v10z\x22/>',folder:'<path d=\x22M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z\x22/>',tag:'<path d=\x22M20.6 13.4l-7.2 7.2a2 2 0 0 1-2.8 0L2 12V2h10l8.6 8.6a2 2 0 0 1 0 2.8z\x22/><path d=\x22M7 7h.01\x22/>',flame:'<path d=\x22M8.5 14.5A2.5 2.5 0 0 0 11 12c0-1.38-.5-2-1-3-1-2 0-4 2-6 1 2 3 3 3 6a5 5 0 0 1-10 0c0-1.5.5-3 1.5-4.5\x22/>',clock:'<circle cx=\x2212\x22 cy=\x2212\x22 r=\x2210\x22/><path d=\x22M12 6v6l4 2\x22/>',sliders:'<path d=\x22M4 21v-7M4 10V3M12 21v-9M12 8V3M20 21v-5M20 12V3M1 14h6M9 8h6M17 16h6\x22/>',doc:'<path d=\x22M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z\x22/><path d=\x22M14 2v6h6M8 13h8M8 17h8M8 9h2\x22/>',list:'<path d=\x22M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01\x22/>',clip:'<path d=\x22M21.4 11.1l-9.2 9.2a6 6 0 0 1-8.5-8.5l9.2-9.2a4 4 0 0 1 5.7 5.7l-9.2 9.2a2 2 0 0 1-2.8-2.8l8.5-8.5\x22/>',link:'<path d=\x22M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7l-1.7 1.7\x22/><path d=\x22M14 11a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7l1.7-1.7\x22/>',hist:'<path d=\x22M3 3v5h5\x22/><path d=\x22M3.1 13A9 9 0 1 0 6 5.3L3 8\x22/><path d=\x22M12 7v5l4 2\x22/>',shield:'<path d=\x22M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z\x22/>',user:'<path d=\x22M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2\x22/><circle cx=\x2212\x22 cy=\x227\x22 r=\x224\x22/>'};")
    p = _hs(b, p, "const ico=(k,lg)=>`<svg class='${lg?'ico-lg':'ico'}' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'>${IC[k]||IC.server}</svg>`;")
    p = _hs(b, p, "const resIco=r=>{if(r.icon&&IC[r.icon])return ico(r.icon);const n=(r.name||'').toLowerCase();if(n.includes('inv')||n.includes('stock'))return ico('box');if(n.includes('ord')||n.includes('cart'))return ico('cart');if(n.includes('gw')||n.includes('gate')||n.includes('web'))return ico('globe');if(n.includes('db')||n.includes('pg')||n.includes('sql'))return ico('db');if(n.includes('auth')||n.includes('tok'))return ico('lock');if(n.includes('mail'))return ico('mail');return ico('server');};")
    p = _hs(b, p, "document.getElementById('brand-ico').innerHTML=ico('zap',1);document.querySelectorAll('#topnav .tab').forEach(b=>{const lb=b.querySelector('.tab-l');if(lb)lb.innerHTML=ico(b.dataset.ico)+lb.innerHTML;});")
    p = _hs(b, p, "let cur='resources',tTab='overview',selRes=null,selTid=null,selIid=null,selEidx=0,openTraces={},openSpan={},focusTraceId=null,openGrp={},fQ='',fSt='',fSev='',fLay='',fOwn='',fSui='',eQ='',eSt='unresolved',eLv='',eEnv='',eRel='',lQ='',lSvc='',lLv='',lTpl='',openLogs={},lastVisLogIds=[],tlMode='unified',tlGap=true,tlSort='start',tQ='',tSvc='',tOp='',tSt='',tMinMs='',tMinSp='',tSort='newest',tPage=1,tPageSize=20,tPaused=false,lastPageTids=[],lastD=null,lastErr=null,lastLogs=null,lastTraces=null;")
    p = _hs(b, p, "const esc=s=>String(s??'').replace(/[&<>'\x22]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','\x22':'&quot;','\x27':'&#39;'}[c]));")
    p = _hs(b, p, "const pil=(v,t)=>{const isOk=v==='running'||v==='healthy'||v==='pass'||v===1||v==='INFO'||v==='resolved',isBad=v==='failed'||v==='unhealthy'||v==='fail'||v===2||v==='ERROR'||v==='FATAL'||v==='unresolved',c=isOk?'ok':(isBad?'bad':'warn'),ic=isOk?'ok':(isBad?'bad':(v==='skip'||v==='ignored'?'skip':'warn'));return `<span class='pill ${c}'>${ico(ic)}${esc(t||v)}</span>`};")
    p = _hs(b, p, "const sevPil=s=>{const c=s==='blocker'||s==='critical'?'bad':(s==='minor'||s==='trivial'?'info':'warn'),ic=s==='blocker'||s==='critical'?'flame':(s==='minor'||s==='trivial'?'info':'warn');return `<span class='pill ${c}'>${ico(ic)}${esc(s||'normal')}</span>`};")
    p = _hs(b, p, "const fmtD=u=>u>=1e6?(u/1e6).toFixed(2)+'s':(u>=1000?(u/1000).toFixed(1)+'ms':(u||0)+'us');")
    p = _hs(b, p, "const fmtClock=ms=>{if(!ms||ms<=0)return '-';if(ms<1e11)return fmtD(Math.round(ms*1000));const d=new Date(ms);return String(d.getHours()).padStart(2,'0')+':'+String(d.getMinutes()).padStart(2,'0')+':'+String(d.getSeconds()).padStart(2,'0')+'.'+String(d.getMilliseconds()).padStart(3,'0');};")
    p = _hs(b, p, "const fmtGap=u=>{if(u>=3600e6){const h=Math.floor(u/3600e6),m=Math.floor((u%3600e6)/60e6);return h+'h '+m+'m';}if(u>=60e6){const m=Math.floor(u/60e6),s=Math.floor((u%60e6)/1e6);return m+'m '+s+'s';}return fmtD(u);};")
    p = _hs(b, p, "function copyTxt(txt,btn){try{if(navigator.clipboard&&navigator.clipboard.writeText)navigator.clipboard.writeText(txt);}catch(e){}if(btn){const old=btn.innerHTML;btn.textContent='Copied!';setTimeout(()=>{btn.innerHTML=old;},1200);}}")
    p = _hs(b, p, "const UIK='rush_hub_ui_v1';let lastSavedUI='';")
    p = _hs(b, p, "function saveUI(){try{const raw=JSON.stringify({cur,tTab,selRes,selTid,selIid,selEidx,openTraces,openSpan,openGrp,openLogs,tlMode,tlGap,tlSort,fQ,fSt,fSev,fLay,fOwn,fSui,eQ,eSt,eLv,eEnv,eRel,lQ,lSvc,lLv,lTpl,tQ,tSvc,tOp,tSt,tMinMs,tMinSp,tSort,tPage,tPageSize,tPaused});if(raw!==lastSavedUI){localStorage.setItem(UIK,raw);lastSavedUI=raw;}}catch(e){}try{if(cur&&location.hash!=='#'+cur)history.replaceState(null,'','#'+cur);}catch(e){}}")
    p = _hs(b, p, "function syncNav(){document.querySelectorAll('#topnav .tab').forEach(x=>x.classList.toggle('on',x.dataset.tab===cur));setPageTitle();}")
    p = _hs(b, p, "function loadUI(){try{const s=JSON.parse(localStorage.getItem(UIK)||'null');if(s&&typeof s==='object'){if(typeof s.cur==='string')cur=s.cur;if(typeof s.tTab==='string')tTab=s.tTab;if(s.selRes===null||typeof s.selRes==='string')selRes=s.selRes;if(s.selTid===null||typeof s.selTid==='number'||typeof s.selTid==='string')selTid=s.selTid;if(s.selIid===null||typeof s.selIid==='number'||typeof s.selIid==='string')selIid=s.selIid;if(typeof s.selEidx==='number'&&isFinite(s.selEidx)&&s.selEidx>=0)selEidx=Math.floor(s.selEidx);if(s.openTraces&&typeof s.openTraces==='object'&&!Array.isArray(s.openTraces))openTraces=s.openTraces;if(s.openSpan&&typeof s.openSpan==='object'&&!Array.isArray(s.openSpan))openSpan=s.openSpan;if(s.openGrp&&typeof s.openGrp==='object'&&!Array.isArray(s.openGrp))openGrp=s.openGrp;if(s.openLogs&&typeof s.openLogs==='object'&&!Array.isArray(s.openLogs))openLogs=s.openLogs;if(s.tlMode==='unified'||s.tlMode==='launch')tlMode=s.tlMode;if(typeof s.tlGap==='boolean')tlGap=s.tlGap;if(['start','dur','lane','status'].includes(s.tlSort))tlSort=s.tlSort;if(typeof s.fQ==='string')fQ=s.fQ;if(typeof s.fSt==='string')fSt=s.fSt;if(typeof s.fSev==='string')fSev=s.fSev;if(typeof s.fLay==='string')fLay=s.fLay;if(typeof s.fOwn==='string')fOwn=s.fOwn;if(typeof s.fSui==='string')fSui=s.fSui;if(typeof s.eQ==='string')eQ=s.eQ;if(typeof s.eSt==='string')eSt=s.eSt;if(typeof s.eLv==='string')eLv=s.eLv;if(typeof s.eEnv==='string')eEnv=s.eEnv;if(typeof s.eRel==='string')eRel=s.eRel;if(typeof s.lQ==='string')lQ=s.lQ;if(typeof s.lSvc==='string')lSvc=s.lSvc;if(typeof s.lLv==='string')lLv=s.lLv;if(typeof s.lTpl==='string')lTpl=s.lTpl;if(typeof s.tQ==='string')tQ=s.tQ;if(typeof s.tSvc==='string')tSvc=s.tSvc;if(typeof s.tOp==='string')tOp=s.tOp;if(typeof s.tSt==='string')tSt=s.tSt;if(typeof s.tMinMs==='string')tMinMs=s.tMinMs;if(typeof s.tMinSp==='string')tMinSp=s.tMinSp;if(typeof s.tSort==='string')tSort=s.tSort;if(typeof s.tPage==='number'&&isFinite(s.tPage)&&s.tPage>=1)tPage=Math.floor(s.tPage);if([10,20,50,100].includes(s.tPageSize))tPageSize=s.tPageSize;if(typeof s.tPaused==='boolean')tPaused=s.tPaused;}}catch(e){}const hh=(location.hash||'').replace(/^#/,'');if(hh&&document.querySelector('#topnav .tab[data-tab=\x22'+hh+'\x22]'))cur=hh;if(!document.querySelector('#topnav .tab[data-tab=\x22'+cur+'\x22]'))cur='resources';syncNav();saveUI();}")
    p = _hs(b, p, "function setPageTitle(){const b=document.querySelector('#topnav .tab.on'),el=document.getElementById('page-title');if(b&&el)el.innerHTML=ico(b.dataset.ico,1)+esc(b.dataset.title||b.dataset.tab);}")
    p = _hs(b, p, "function go(t,b){cur=t;syncNav();saveUI();render();}loadUI();window.addEventListener('hashchange',()=>{const hh=(location.hash||'').replace(/^#/,'');if(hh&&hh!==cur){const b=document.querySelector('#topnav .tab[data-tab=\x22'+hh+'\x22]');if(b)go(hh,b);}});")
    p = _hs(b, p, "function goTrace(tid){openTraces={};openTraces[tid]=true;openSpan={};tQ='';tSvc='';tOp='';tSt='';tMinMs='';tMinSp='';tSort='newest';tPage=1;focusTraceId=tid;const b=document.querySelector('#topnav .tab[data-tab=\x22traces\x22]');go('traces',b);}")
    p = _hs(b, p, "function togTrace(tid){openTraces[tid]=!openTraces[tid];saveUI();if(lastTraces)drawTraces(lastTraces);}")
    p = _hs(b, p, "function togSpan(tid,sid){openSpan[tid]=openSpan[tid]===sid?null:sid;saveUI();if(lastTraces)drawTraces(lastTraces);}")
    p = _hs(b, p, "function expandAllTraces(){(lastPageTids||[]).forEach(id=>{openTraces[id]=true;});saveUI();if(lastTraces)drawTraces(lastTraces);}")
    p = _hs(b, p, "function collapseAllTraces(){openTraces={};openSpan={};saveUI();if(lastTraces)drawTraces(lastTraces);}")
    p = _hs(b, p, "function setTPage(pg){tPage=Math.max(1,pg);saveUI();if(lastTraces)drawTraces(lastTraces);}")
    p = _hs(b, p, "function resetTFilters(){tQ='';tSvc='';tOp='';tSt='';tMinMs='';tMinSp='';tPage=1;saveUI();if(lastTraces)drawTraces(lastTraces);}")
    p = _hs(b, p, "function goLogsForTrace(tid){lQ=tid;lSvc='';lLv='';lTpl='';const b=document.querySelector('#topnav .tab[data-tab=\x22logs\x22]');go('logs',b);}")
    p = _hs(b, p, "function goT(t){tTab=t;saveUI();if(lastD)drawTests(lastD);else render();}")
    p = _hs(b, p, "function selT(id){selTid=id;saveUI();if(lastD)drawTests(lastD);}")
    p = _hs(b, p, "function selTl(id){selTid=selTid===id?null:id;saveUI();if(lastD)drawTests(lastD);}")
    p = _hs(b, p, "function setTlMode(m){tlMode=m;saveUI();if(lastD)drawTests(lastD);}")
    p = _hs(b, p, "function togTlGap(){tlGap=!tlGap;saveUI();if(lastD)drawTests(lastD);}")
    p = _hs(b, p, "function setTlSort(s){tlSort=s;saveUI();if(lastD)drawTests(lastD);}")
    p = _hs(b, p, "function togLog(k){openLogs[k]=!openLogs[k];saveUI();if(lastLogs)drawLogs(lastLogs);}")
    p = _hs(b, p, "function expandAllLogs(){(lastVisLogIds||[]).forEach(k=>{openLogs[k]=true;});saveUI();if(lastLogs)drawLogs(lastLogs);}")
    p = _hs(b, p, "function collapseAllLogs(){openLogs={};saveUI();if(lastLogs)drawLogs(lastLogs);}")
    p = _hs(b, p, "function togG(k){openGrp[k]=openGrp[k]===false;saveUI();if(lastD)drawTests(lastD);}")
    p = _hs(b, p, "async function reloadTests(){await fetch('/api/v1/tests/reload',{method:'POST'});render();}")
    p = _hs(b, p, "async function act(name,op){await fetch('/api/v1/resources/'+op+'?name='+encodeURIComponent(name),{method:'POST'});render();}")
    p = _hs(b, p, "async function inspectRes(name){selRes=name;saveUI();render();}")
    p = _hs(b, p, "async function selIssue(id){selIid=id;selEidx=0;saveUI();render();}")
    p = _hs(b, p, "async function setIssueSt(id,st){await fetch('/api/v1/issues/status?id='+id+'&status='+encodeURIComponent(st),{method:'POST'});render();}")
    p = _hs(b, p, "function drawErrors(ctx){saveUI();const {d,dsn,det,logs,spans}=ctx;const all=d.issues||[];const opts=(arr,curv,lbl)=>`<option value=''>${lbl}</option>`+[...new Set(arr.filter(Boolean))].sort().map(x=>`<option value='${esc(x)}' ${x===curv?'selected':''}>${esc(x)}</option>`).join('');const sTot=(d.sessions_ok||0)+(d.sessions_errored||0)+(d.sessions_crashed||0);const cfr=sTot>0?(((sTot-(d.sessions_crashed||0))*100)/sTot).toFixed(1)+'%':'n/a';")
    p = _hs(b, p, "const flt=all.filter(x=>{if(eSt&&x.status!==eSt)return false;if(eLv&&x.level!==eLv)return false;if(eEnv&&x.environment!==eEnv)return false;if(eRel&&x.release!==eRel)return false;if(eQ){const q=eQ.toLowerCase(),hay=[x.title,x.type,x.culprit,x.project,x.environment,x.release].join(' ').toLowerCase();if(!hay.includes(q))return false;}return true;});")
    p = _hs(b, p, "let h=`<div class='panel' style='margin-bottom:10px;display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px'><div><strong>DSN:</strong> <code>${esc(dsn.dsn||'')}</code></div><div class='muted'>Crash-free sessions: <strong>${cfr}</strong> (${d.sessions_ok||0} ok / ${d.sessions_errored||0} err / ${d.sessions_crashed||0} crash)</div></div>`;")
    p = _hs(b, p, "h+=`<div class='fbar'><input class='ctl' style='min-width:190px' placeholder='Search type, title, culprit...' value='${esc(eQ)}' oninput='eQ=this.value;drawErrors(lastErr)'><select class='ctl' onchange='eSt=this.value;drawErrors(lastErr)'><option value=''>All Status</option><option value='unresolved' ${eSt==='unresolved'?'selected':''}>unresolved</option><option value='resolved' ${eSt==='resolved'?'selected':''}>resolved</option><option value='ignored' ${eSt==='ignored'?'selected':''}>ignored</option></select><select class='ctl' onchange='eLv=this.value;drawErrors(lastErr)'>${opts(all.map(x=>x.level),eLv,'All Level')}</select><select class='ctl' onchange='eEnv=this.value;drawErrors(lastErr)'>${opts(all.map(x=>x.environment),eEnv,'All Env')}</select><select class='ctl' onchange='eRel=this.value;drawErrors(lastErr)'>${opts(all.map(x=>x.release),eRel,'All Release')}</select></div>`;")
    p = _hs(b, p, "let lh=flt.map(x=>`<div class='tree-row ${selIid===x.id?'sel':''}' onclick='selIssue(${x.id})'><div style='min-width:0'><div>${pil(x.status==='resolved'?'pass':(x.status==='ignored'?'skip':'fail'),x.status)}${x.regressed?`<span class='pill flaky'>REGRESSED</span>`:''}<strong>${esc(x.title||x.type)}</strong></div><div class='muted'>${esc(x.culprit||x.project)} &middot; ${esc(x.level)} &middot; ${esc(x.environment||'-')} ${esc(x.release||'')}</div></div><span class='pill info'>${x.count}x</span></div>`).join('')||`<div class='muted'>No matching issues.</div>`;")
    p = _hs(b, p, "let rh=`<div class='panel muted'>Select an issue to inspect stacktrace frames, breadcrumbs, tags, user, extra, and correlated traces/logs.</div>`;")
    p = _hs(b, p, "if(det&&det.ok&&det.issue){const iss=det.issue,evs=det.events||[],ev=evs[selEidx]||evs[0]||null;rh=`<div class='panel'><div style='display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap'><div>${pil(iss.status==='resolved'?'pass':(iss.status==='ignored'?'skip':'fail'),iss.status)}${iss.regressed?`<span class='pill flaky'>REGRESSED</span>`:''}<strong>#${iss.id} ${esc(iss.title)}</strong></div><div><button class='act' onclick='setIssueSt(${iss.id},\x22resolved\x22)'>Resolve</button><button class='act' onclick='setIssueSt(${iss.id},\x22unresolved\x22)'>Unresolve</button><button class='act' onclick='setIssueSt(${iss.id},\x22ignored\x22)'>Ignore</button></div></div>`;")
    p = _hs(b, p, "if(evs.length>1){rh+=`<div style='margin-top:8px'><span class='muted'>Event: </span><select class='ctl' onchange='selEidx=Number(this.value);drawErrors(lastErr)'>`+evs.map((e,i)=>`<option value='${i}' ${i===selEidx?'selected':''}>${esc(e.event_id)} (${esc(e.environment||'-')})</option>`).join('')+`</select></div>`;}")
    p = _hs(b, p, "if(ev){rh+=`<div class='kv' style='margin-top:8px'><b>Event</b><span><code>${esc(ev.event_id)}</code> &middot; ${esc(ev.platform)} &middot; ${esc(ev.release||'-')}</span></div>`;if(ev.trace_id)rh+=`<div class='kv'><b>Trace</b><span><code>${esc(ev.trace_id)}</code> / <code>${esc(ev.span_id||'-')}</code></span></div>`;")
    p = _hs(b, p, "const fr=ev.frames||[];if(fr.length){rh+=`<h4 style='margin:10px 0 4px'>Stacktrace (${fr.length} frames)</h4>`+fr.map(f=>`<div class='step' style='border-left-color:${f.in_app?'var(--bad)':'var(--mut)'}'><strong>${esc(f.function||f.instruction_addr||'(frame)')}</strong> ${f.lineno?':'+f.lineno:''} ${f.in_app?`<span class='pill bad'>in_app</span>`:''}<div class='muted'>${esc(f.filename||'')} ${esc(f.instruction_addr||'')}</div></div>`).join('');}else if(ev.stacktrace){rh+=`<h4 style='margin:10px 0 4px'>Stacktrace</h4><pre>${esc(ev.stacktrace)}</pre>`;}")
    p = _hs(b, p, "const tg=ev.tags||[];if(tg.length)rh+=`<h4 style='margin:10px 0 4px'>Tags</h4><div>`+tg.map(t=>`<span class='pill info'>${esc(t.key)}=${esc(t.value)}</span>`).join('')+`</div>`;")
    p = _hs(b, p, "const u=ev.user||{};if(Object.keys(u).length)rh+=`<h4 style='margin:10px 0 4px'>User</h4>`+Object.entries(u).map(([k,v])=>`<div class='kv'><b>${esc(k)}</b><span>${esc(v)}</span></div>`).join('');")
    p = _hs(b, p, "const bc=ev.breadcrumbs||[];if(bc.length)rh+=`<h4 style='margin:10px 0 4px'>Breadcrumbs (${bc.length})</h4>`+bc.map(x=>`<div class='kv'><b>${esc(x.category||'bc')}</b><span>${pil(x.level==='error'?'fail':'pass',x.level||'info')}${esc(x.message||'')}</span></div>`).join('');")
    p = _hs(b, p, "const ex=ev.extra||[];if(ex.length)rh+=`<h4 style='margin:10px 0 4px'>Extra</h4>`+ex.map(x=>`<div class='kv'><b>${esc(x.key)}</b><span>${esc(x.value)}</span></div>`).join('');")
    p = _hs(b, p, "if(ev.trace_id){const cl=logs.filter(l=>l.trace_id===ev.trace_id),cs=spans.filter(s=>s.trace_id===ev.trace_id);if(cs.length)rh+=`<h4 style='margin:10px 0 4px'>Correlated Spans (${cs.length})</h4>`+cs.map(s=>`<div class='kv'><b>${esc(s.name)}</b><span>${fmtD(Math.round((s.duration_ns||0)/1000))} ${pil(s.status,s.status===1?'OK':'ERR')}</span></div>`).join('');if(cl.length)rh+=`<h4 style='margin:10px 0 4px'>Correlated Logs (${cl.length})</h4><pre>${cl.map(l=>esc('['+l.level+'] '+l.message)).join(String.fromCharCode(10))}</pre>`;}}")
    p = _hs(b, p, "rh+='</div>';}h+=`<div class='split'><div class='panel'>${lh}</div>${rh}</div>`;document.getElementById('view').innerHTML=h;}")
    p = _hs(b, p, "function drawGraph(list){if(!list.length)return '';const hub=list.find(x=>x.is_hub),svcs=list.filter(x=>!x.is_hub),pos={};let out='<svg class=\x22g\x22 viewBox=\x220 0 880 180\x22>';if(hub){pos[hub.name]={x:440,y:42};const sn=svcs.length;svcs.forEach((r,i)=>{const x=sn===1?440:120+i*(640/Math.max(sn-1,1));pos[r.name]={x,y:132};});svcs.forEach(r=>{const a=pos[r.name],b=pos[hub.name];out+=`<line x1='${a.x}' y1='${a.y}' x2='${b.x}' y2='${b.y}' stroke='#39c5cf' stroke-width='1.5' stroke-dasharray='4 4' stroke-opacity='.35'/>`;});}else{const n=list.length;list.forEach((r,i)=>{const x=80+i*(720/Math.max(n-1,1)),y=85+(i%2?26:-26);pos[r.name]={x,y};});}svcs.forEach(r=>(r.depends_on||[]).forEach(d=>{if(pos[d]&&pos[r.name]){const a=pos[d],b=pos[r.name];out+=`<line x1='${a.x}' y1='${a.y}' x2='${b.x}' y2='${b.y}' stroke='#58a6ff' stroke-width='2' stroke-opacity='.7'/>`;}}));list.forEach(r=>{const p=pos[r.name],c=r.health==='healthy'?'#3fb950':(r.state==='running'?'#d29922':'#8b949e');if(r.is_hub){out+=`<g style='cursor:pointer' data-n='${esc(r.name)}' onclick='inspectRes(this.dataset.n)'><title>${esc(r.name+(r.description?': '+r.description:''))}</title><circle cx='${p.x}' cy='${p.y}' r='18' fill='#161b22' stroke='#58a6ff' stroke-width='2' stroke-opacity='.85'/><circle cx='${p.x}' cy='${p.y}' r='13' fill='#0d1117' stroke='#3fb950' stroke-width='2'/><circle cx='${p.x}' cy='${p.y}' r='4.5' fill='#58a6ff'/><text x='${p.x}' y='${p.y+30}' text-anchor='middle' fill='#e6edf3' font-size='12' font-weight='700'>${esc(r.name)}</text></g>`;}else{const ic=svcCol(r.name).fg;out+=`<g style='cursor:pointer' data-n='${esc(r.name)}' onclick='inspectRes(this.dataset.n)'><title>${esc(r.name+(r.description?': '+r.description:''))}</title><circle cx='${p.x}' cy='${p.y}' r='14' fill='#161b22' stroke='${c}' stroke-width='2.5'/><circle cx='${p.x}' cy='${p.y}' r='4.5' fill='${ic}'/><text x='${p.x}' y='${p.y+28}' text-anchor='middle' fill='#e6edf3' font-size='12'>${esc(r.name)}</text></g>`;}});return out+'</svg>';}")
    p = _hs(b, p, "function donutSvg(ps,fl,sk){const tot=Math.max(1,ps+fl+sk),r=46,c=2*Math.PI*r,lp=ps/tot*c,lf=fl/tot*c,ls=sk/tot*c,pct=ps+fl+sk?Math.round(ps*100/tot):0;return `<svg width='120' height='120' viewBox='0 0 120 120'><circle cx='60' cy='60' r='${r}' fill='none' stroke='#30363d' stroke-width='14'/><circle cx='60' cy='60' r='${r}' fill='none' stroke='#3fb950' stroke-width='14' stroke-dasharray='${lp} ${c}' transform='rotate(-90 60 60)'/><circle cx='60' cy='60' r='${r}' fill='none' stroke='#f85149' stroke-width='14' stroke-dasharray='${lf} ${c}' stroke-dashoffset='${-lp}' transform='rotate(-90 60 60)'/><circle cx='60' cy='60' r='${r}' fill='none' stroke='#d29922' stroke-width='14' stroke-dasharray='${ls} ${c}' stroke-dashoffset='${-(lp+lf)}' transform='rotate(-90 60 60)'/><text x='60' y='65' text-anchor='middle' fill='#e6edf3' font-size='18' font-weight='700'>${pct}%</text></svg>`;}")
    p = _hs(b, p, "function calcFlaky(all){const m={};all.forEach(t=>{const k=t.suite+'::'+t.name;(m[k]||(m[k]=[])).push(t);});const out={};Object.keys(m).forEach(k=>{const a=m[k],st=new Set(a.map(x=>x.status));if(st.has('pass')&&st.has('fail'))out[k]={count:a.length,pass:a.filter(x=>x.status==='pass').length,items:a};});return out;}")
    p = _hs(b, p, "function matchT(t){if(fSt&&t.status!==fSt)return false;if(fSev&&(t.severity||'normal')!==fSev)return false;if(fLay&&t.layer!==fLay)return false;if(fOwn&&t.owner!==fOwn)return false;if(fSui&&t.suite!==fSui)return false;if(fQ){const q=fQ.toLowerCase(),hay=[t.suite,t.name,t.description,t.epic,t.feature,t.story,t.tags,t.owner,t.layer,t.message].join(' ').toLowerCase();if(!hay.includes(q))return false;}return true;}")
    p = _hs(b, p, "function buildTree(list,keyFn){const root={n:'root',c:{},t:[],p:0,f:0,s:0,d:0};list.forEach(t=>{const parts=keyFn(t);let nd=root;nd.p+=t.status==='pass'?1:0;nd.f+=t.status==='fail'?1:0;nd.s+=t.status==='skip'?1:0;nd.d+=t.duration_us||0;parts.forEach((pt,i)=>{if(i===parts.length-1){nd.t.push(t);}else{nd=nd.c[pt]||(nd.c[pt]={n:pt,c:{},t:[],p:0,f:0,s:0,d:0});nd.p+=t.status==='pass'?1:0;nd.f+=t.status==='fail'?1:0;nd.s+=t.status==='skip'?1:0;nd.d+=t.duration_us||0;}});});return root;}")
    p = _hs(b, p, "function renderTree(nd,path,flaky){let h='';Object.keys(nd.c).sort().forEach(k=>{const ch=nd.c[k],pk=path+'/'+k,op=openGrp[pk]!==false;h+=`<div class='tree-grp' data-k='${esc(pk)}' onclick=\x22togG(this.dataset.k)\x22>${op?'&#9662;':'&#9656;'} ${ico('folder')}${esc(k)} <span class='pill ok'>${ch.p}</span>${ch.f?`<span class='pill bad'>${ch.f}</span>`:''}${ch.s?`<span class='pill warn'>${ch.s}</span>`:''}<span class='muted'>${fmtD(ch.d)}</span></div>`;if(op)h+=`<div class='tree-kid'>${renderTree(ch,pk,flaky)}</div>`;});nd.t.forEach(t=>{const fl=flaky[t.suite+'::'+t.name];h+=`<div class='tree-row ${selTid===t.id?'sel':''}' onclick='selT(${t.id})'><span style='display:inline-flex;align-items:center'>${pil(t.status)}${fl?`<span class='pill flaky'>${ico('zap')}FLAKY</span>`:''}${esc(t.name.split('/').pop())}</span><span class='muted'>${sevPil(t.severity)} ${fmtD(t.duration_us)}</span></div>`;});return h;}")
    p = _hs(b, p, "function renderDetail(t,all,logs,spans,flaky){if(!t)return `<div class='panel muted'>Select a test to inspect Allure description, steps, params, attachments, links, correlated logs/traces and run history.</div>`;const fk=t.suite+'::'+t.name,hist=all.filter(x=>x.suite+'::'+x.name===fk),cl=logs.filter(l=>l.suite===t.suite&&l.test===t.name),cs=spans.filter(s=>s.suite===t.suite&&s.test===t.name);let h=`<div class='panel'><div style='display:flex;justify-content:space-between;align-items:center;margin-bottom:8px'><div style='display:flex;align-items:center;gap:4px;flex-wrap:wrap'>${pil(t.status)}${flaky[fk]?`<span class='pill flaky'>${ico('zap')}FLAKY</span>`:''}<strong>${esc(t.suite)} / ${esc(t.name)}</strong></div><span class='muted'>run #${t.run_id||1} &middot; ${fmtD(t.duration_us)}</span></div>`;")
    p = _hs(b, p, "if(t.description)h+=`<h4 class='h-ico'>${ico('doc')}Description</h4><div class='desc-box'>${esc(t.description)}</div>`;")
    p = _hs(b, p, "h+=`<div class='kv'><b>${ico('shield')}Severity</b><span>${sevPil(t.severity)}</span></div><div class='kv'><b>${ico('tag')}Behavior</b><span>${esc([t.epic,t.feature,t.story].filter(Boolean).join(' / ')||'-')}</span></div><div class='kv'><b>${ico('user')}Owner / Layer</b><span>${esc(t.owner||'-')} / ${esc(t.layer||'-')}</span></div><div class='kv'><b>${ico('tag')}Tags</b><span>${t.tags?t.tags.split(',').map(x=>`<span class='pill info'>${esc(x)}</span>`).join(''):'-'}</span></div><div class='kv'><b>${ico('info')}Source</b><span>${esc(t.source||'live')}</span></div>`;")
    p = _hs(b, p, "if(t.started_ms>0){const endMs=t.started_ms+Math.round((t.duration_us||0)/1000);h+=`<div class='kv'><b>${ico('clock')}Timing</b><span><code>${fmtClock(t.started_ms)}</code> &rarr; <code>${fmtClock(endMs)}</code> (${fmtD(t.duration_us)})</span></div>`;}")
    p = _hs(b, p, "if(t.message)h+=`<h4 class='h-ico'>${ico('bad')}Message</h4><pre>${esc(t.message)}</pre>`;")
    p = _hs(b, p, "if((t.steps||[]).length)h+=`<h4 class='h-ico'>${ico('list')}Steps (${t.steps.length})</h4>`+t.steps.map((s,i)=>`<div class='step'><b>#${i+1}</b> ${esc(s)}</div>`).join('');")
    p = _hs(b, p, "if((t.params||[]).length)h+=`<h4 class='h-ico'>${ico('sliders')}Parameters</h4>`+t.params.map(x=>`<div class='kv'><b>${esc(x.key)}</b><span>${esc(x.value)}</span></div>`).join('');")
    p = _hs(b, p, "if((t.attachments||[]).length)h+=`<h4 class='h-ico'>${ico('clip')}Attachments</h4>`+t.attachments.map(x=>`<div class='muted' style='display:flex;align-items:center;gap:4px;flex-wrap:wrap'><b>${esc(x.key)}</b>${x.key==='trace_id'&&x.value?`<button class='act' style='margin-left:6px' data-tid='${esc(x.value)}' onclick='goTrace(this.dataset.tid)'>${ico('git')}Open Trace</button>`:''}</div><pre>${esc(x.value)}</pre>`).join('');")
    p = _hs(b, p, "if((t.links||[]).length)h+=`<h4 class='h-ico'>${ico('link')}Links</h4>`+t.links.map(x=>`<span class='pill info'>${ico('link')}${esc(x.kind)}: ${esc(x.target)}</span>`).join('');")
    p = _hs(b, p, "if(cl.length)h+=`<h4 class='h-ico'>${ico('file')}Correlated Logs (${cl.length})</h4><pre>${cl.map(l=>esc('['+l.level+'] '+l.message)).join(String.fromCharCode(10))}</pre>`;")
    p = _hs(b, p, "if(cs.length)h+=`<h4 class='h-ico'>${ico('git')}Correlated Traces (${cs.length})</h4>`+cs.map(s=>`<div class='kv'><b>${esc(s.name)}</b><span>${fmtD(Math.round((s.duration_ns||0)/1000))} &middot; ${esc(s.trace_id)}</span></div>`).join('');")
    p = _hs(b, p, "h+=`<h4 class='h-ico'>${ico('hist')}Run History (${hist.length})</h4>`+hist.map(x=>`<div class='kv'><b>#${x.run_id||1}</b><span>${pil(x.status)} ${fmtD(x.duration_us)} <span class='muted'>${esc(x.source||'live')}</span></span></div>`).join('')+'</div>';return h;}")
    p = _hs(b, p, "function buildTestTimeline(list,compressGaps){const hasTs=list.some(t=>(t.started_ms||0)>0);let baseUs=Infinity;list.forEach(t=>{if((t.started_ms||0)>0){const u=t.started_ms*1000;if(u<baseUs)baseUs=u;}});if(!isFinite(baseUs))baseUs=0;let cur=baseUs;const items=list.map(t=>{const durUs=Math.max(0,t.duration_us||0);let sUs;if((t.started_ms||0)>0){sUs=t.started_ms*1000;}else{sUs=cur;cur+=Math.max(1,durUs);}return {t,sUs,eUs:sUs+durUs,durUs,lane:0};});items.sort((a,b)=>(a.sUs-b.sUs)||(b.durUs-a.durUs)||((a.t.id||0)-(b.t.id||0)));")
    p = _hs(b, p, "const lanes=[];items.forEach(it=>{let pl=-1;for(let i=0;i<lanes.length;i++){const ln=lanes[i],tol=it.sUs>ln.lastStartUs?1000:0;if(it.sUs+tol>=ln.endUs){pl=i;break;}}if(pl<0){pl=lanes.length;lanes.push({endUs:0,lastStartUs:-1,items:[]});}it.lane=pl;lanes[pl].lastStartUs=it.sUs;lanes[pl].endUs=Math.max(lanes[pl].endUs,it.eUs);lanes[pl].items.push(it);});")
    p = _hs(b, p, "let minS=items.length?items[0].sUs:0,maxE=minS;items.forEach(it=>{if(it.sUs<minS)minS=it.sUs;if(it.eUs>maxE)maxE=it.eUs;});const wallUs=Math.max(1,maxE-minS),sumDurUs=items.reduce((a,x)=>a+x.durUs,0);")
    p = _hs(b, p, "const segs=[],gaps=[];let activeUs=wallUs,visTotal=wallUs;if(compressGaps&&items.length>1){const ivs=items.map(it=>[it.sUs,Math.max(it.eUs,it.sUs+1000)]).sort((a,b)=>a[0]-b[0]);const cls=[];ivs.forEach(iv=>{if(!cls.length||iv[0]>cls[cls.length-1][1])cls.push([iv[0],iv[1]]);else if(iv[1]>cls[cls.length-1][1])cls[cls.length-1][1]=iv[1];});activeUs=Math.max(1,cls.reduce((a,c)=>a+(c[1]-c[0]),0));const thr=Math.max(2000000,activeUs*0.25),slot=Math.max(1,activeUs*0.045);let cv=0;for(let i=0;i<cls.length;i++){if(i>0){const g0=cls[i-1][1],g1=cls[i][0],g=g1-g0;if(g>thr){segs.push({r0:g0,r1:g1,v0:cv,v1:cv+slot,isGap:true,gapUs:g});gaps.push({r0:g0,r1:g1,v0:cv,v1:cv+slot,gapUs:g});cv+=slot;}else if(g>0){segs.push({r0:g0,r1:g1,v0:cv,v1:cv+g,isGap:false,gapUs:0});cv+=g;}}const cw=Math.max(1,cls[i][1]-cls[i][0]);segs.push({r0:cls[i][0],r1:cls[i][1],v0:cv,v1:cv+cw,isGap:false,gapUs:0});cv+=cw;}visTotal=Math.max(1,cv);}else{segs.push({r0:minS,r1:maxE,v0:0,v1:wallUs,isGap:false,gapUs:0});}")
    p = _hs(b, p, "const toPct=rawUs=>{if(rawUs<=minS)return 0;if(rawUs>=maxE)return 100;for(let i=0;i<segs.length;i++){const sg=segs[i];if(rawUs>=sg.r0&&rawUs<=sg.r1){const dr=Math.max(1,sg.r1-sg.r0);return ((sg.v0+(sg.v1-sg.v0)*((rawUs-sg.r0)/dr))*100)/visTotal;}}return Math.min(100,Math.max(0,((rawUs-minS)*100)/wallUs));};")
    p = _hs(b, p, "const pctLabel=(f,rel)=>{const v=f*visTotal;let raw=minS+f*wallUs;for(let i=0;i<segs.length;i++){const sg=segs[i];if(v>=sg.v0&&v<=sg.v1){const dv=Math.max(1,sg.v1-sg.v0);raw=sg.r0+(sg.r1-sg.r0)*((v-sg.v0)/dv);break;}}return (rel||!hasTs)?'+'+fmtD(Math.round(Math.max(0,raw-minS))):fmtClock(Math.round(raw/1000));};")
    p = _hs(b, p, "return {items,lanes,minS,maxE,wallUs,sumDurUs,activeUs,gaps,visTotal,hasTs,toPct,pctLabel};}")
    p = _hs(b, p, "function renderTimelineBlock(hdrHtml,list,compressGaps,showSuite,all,logs,spans,flaky,relRuler){const tl=buildTestTimeline(list,compressGaps);const ticks=[0,0.25,0.5,0.75,1].map(f=>`<span>${esc(tl.pctLabel(f,relRuler))}</span>`).join('');const gapsBar=tl.gaps.map(g=>`<div class='tl-gap' style='left:${(g.v0*100/tl.visTotal).toFixed(2)}%;width:${Math.max(0.8,(g.v1-g.v0)*100/tl.visTotal).toFixed(2)}%'></div>`).join('');")
    p = _hs(b, p, "const lanesHtml=tl.lanes.map((ln,li)=>{const gTags=tl.gaps.map(g=>`<div class='tl-gap' style='left:${(g.v0*100/tl.visTotal).toFixed(2)}%;width:${Math.max(0.8,(g.v1-g.v0)*100/tl.visTotal).toFixed(2)}%'>${li===0?`<span class='tl-gap-tag'>+${fmtGap(g.gapUs)}</span>`:''}</div>`).join('');const segsHtml=ln.items.map(it=>{const t=it.t,lp=Math.min(99,Math.max(0,tl.toPct(it.sUs))),rp=Math.min(100,Math.max(lp,tl.toPct(it.eUs))),wp=Math.max(0.6,Math.min(100-lp,rp-lp)),col=t.status==='fail'?'var(--bad)':(t.status==='skip'?'var(--warn)':'var(--ok)'),sn=(t.name||'').split('/').pop(),endMs=(t.started_ms||0)+Math.round(it.durUs/1000),offUs=Math.round(Math.max(0,it.sUs-tl.minS)),tip=(t.suite?t.suite+' / ':'')+t.name+' | '+t.status+' | '+(t.started_ms>0?fmtClock(t.started_ms)+' -> '+fmtClock(endMs)+' (+'+fmtD(offUs)+')':'+'+fmtD(offUs))+' | '+fmtD(it.durUs)+' | W'+(li+1);return `<div class='tl-seg ${selTid===t.id?'sel':''}' title='${esc(tip)}' style='left:${lp.toFixed(2)}%;width:${wp.toFixed(2)}%;background:${col}' onclick='selTl(${t.id})'>${wp>=6?esc(sn+' '+fmtD(it.durUs)):''}</div>`;}).join('');return `<div class='tl-lane'><span class='tl-lane-lbl'>W${li+1} (${ln.items.length})</span><div class='tl-lane-track'>${gTags}${segsHtml}</div></div>`;}).join('');")
    p = _hs(b, p, "const ord=tl.items.slice();const stR=s=>s==='fail'?0:(s==='skip'?1:2);if(tlSort==='dur')ord.sort((a,b)=>(b.durUs-a.durUs)||(a.sUs-b.sUs));else if(tlSort==='lane')ord.sort((a,b)=>(a.lane-b.lane)||(a.sUs-b.sUs));else if(tlSort==='status')ord.sort((a,b)=>(stR(a.t.status)-stR(b.t.status))||(a.sUs-b.sUs));else ord.sort((a,b)=>(a.sUs-b.sUs)||(b.durUs-a.durUs));")
    p = _hs(b, p, "const rowsHtml=ord.map(it=>{const t=it.t,lp=Math.min(98.5,Math.max(0,tl.toPct(it.sUs))),rp=Math.min(100,Math.max(lp,tl.toPct(it.eUs))),wp=Math.max(0.8,Math.min(100-lp,rp-lp)),col=t.status==='fail'?'var(--bad)':(t.status==='skip'?'var(--warn)':'var(--ok)'),offUs=Math.round(Math.max(0,it.sUs-tl.minS)),durTxt=fmtD(it.durUs),durPos=(lp+wp<74)?`left:calc(${(lp+wp).toFixed(2)}% + 5px)`:(wp>=22?`right:calc(${(100-lp-wp).toFixed(2)}% + 6px);color:#090c10;font-weight:700;text-shadow:none`:`right:calc(${(100-lp).toFixed(2)}% + 5px)`),isSel=selTid===t.id,fl=flaky[t.suite+'::'+t.name];")
    p = _hs(b, p, "let row=`<div class='wf-row ${isSel?'sel':''}' onclick='selTl(${t.id})'><div class='wf-name'><span class='tr-chev' style='width:12px'>${isSel?'&#9662;':'&#9656;'}</span>${pil(t.status)}${showSuite?svcPill(t.suite):''}<span class='wf-op' title='${esc((t.suite?t.suite+' / ':'')+t.name)}'>${esc(t.name)}</span>${fl?`<span class='pill flaky' style='flex-shrink:0'>FLAKY</span>`:''}${tl.lanes.length>1?`<span class='tl-lane-tag'>W${it.lane+1}</span>`:''}<span class='tl-time' title='Offset +${fmtD(offUs)}'>${t.started_ms>0?fmtClock(t.started_ms):'+'+fmtD(offUs)}</span></div><div class='wf-track tl-grid'>${gapsBar}<div class='wf-bar' style='left:${lp.toFixed(2)}%;width:${wp.toFixed(2)}%;background:${col}'></div><span class='wf-dur' style='${durPos}'>${durTxt}</span></div></div>`;if(isSel)row+=`<div class='tl-det'>${renderDetail(t,all,logs,spans,flaky)}</div>`;return row;}).join('');")
    p = _hs(b, p, "const meta=`<span class='tl-time'>${tl.hasTs?fmtClock(Math.round(tl.minS/1000))+' &rarr; '+fmtClock(Math.round(tl.maxE/1000)):'0 &rarr; '+fmtD(tl.wallUs)}</span><span class='pill info'>wall ${fmtD(tl.wallUs)}</span><span class='pill info'>max ${tl.lanes.length} lane${tl.lanes.length===1?'':'s'}</span>${tl.gaps.length?`<span class='pill warn'>${tl.gaps.length} gap${tl.gaps.length===1?'':'s'} compressed</span>`:''}`;")
    p = _hs(b, p, "return `<div class='tl-card'><div class='tl-head'>${hdrHtml}<div style='margin-left:auto;display:flex;align-items:center;gap:6px;flex-wrap:wrap'>${meta}</div></div><div class='tl-gantt'><div class='tl-lane'><span class='tl-lane-lbl'>Lanes</span><div class='wf-ruler'>${ticks}</div></div>${lanesHtml}</div><div class='wf-hdr'><span>Test &amp; Start Time (click row for Allure details)</span><div class='wf-ruler'>${ticks}</div></div>${rowsHtml}</div>`;}")
    p = _hs(b, p, "function drawTests(ctx){saveUI();const {d,logs,spans}=ctx;const all=d.tests||[],lau=d.launches||[],flaky=calcFlaky(all),flt=all.filter(matchT);const sel=all.find(x=>x.id===selTid)||flt[0]||null;")
    p = _hs(b, p, "const opts=(arr,curv,lbl)=>`<option value=''>${lbl}</option>`+[...new Set(arr.filter(Boolean))].sort().map(x=>`<option value='${esc(x)}' ${x===curv?'selected':''}>${esc(x)}</option>`).join('');")
    p = _hs(b, p, "let h=`<div class='subnav'>`+[['overview','Overview','pie'],['suites','Suites','folder'],['behaviors','Behaviors','tag'],['defects','Defects','flame'],['timeline','Timeline','clock'],['testops','TestOps','sliders']].map(([id,lb,ic])=>`<button class='stab ${tTab===id?'on':''}' onclick=\x22goT('${id}')\x22>${ico(ic)}${lb}</button>`).join('')+`<button class='act' style='margin-left:auto' onclick='reloadTests()'>${ico('refresh')}Reload .tests</button></div>`;")
    p = _hs(b, p, "h+=`<div class='fbar'><input class='ctl' style='min-width:190px' placeholder='Search suite, test, epic, tag...' value='${esc(fQ)}' oninput='fQ=this.value;drawTests(lastD)'><select class='ctl' onchange='fSt=this.value;drawTests(lastD)'><option value=''>All Status</option><option value='pass' ${fSt==='pass'?'selected':''}>pass</option><option value='fail' ${fSt==='fail'?'selected':''}>fail</option><option value='skip' ${fSt==='skip'?'selected':''}>skip</option></select><select class='ctl' onchange='fSev=this.value;drawTests(lastD)'>${opts(all.map(x=>x.severity||'normal'),fSev,'All Severity')}</select><select class='ctl' onchange='fLay=this.value;drawTests(lastD)'>${opts(all.map(x=>x.layer),fLay,'All Layer')}</select><select class='ctl' onchange='fOwn=this.value;drawTests(lastD)'>${opts(all.map(x=>x.owner),fOwn,'All Owner')}</select><select class='ctl' onchange='fSui=this.value;drawTests(lastD)'>${opts(all.map(x=>x.suite),fSui,'All Suite')}</select></div>`;")
    p = _hs(b, p, "const ps=flt.filter(x=>x.status==='pass').length,fl=flt.filter(x=>x.status==='fail').length,sk=flt.filter(x=>x.status==='skip').length,totD=flt.reduce((a,x)=>a+(x.duration_us||0),0);")
    p = _hs(b, p, "if(tTab==='overview'){const defs={};flt.filter(x=>x.status==='fail').forEach(x=>{const k=x.message||'(no message)';defs[k]=(defs[k]||0)+1;});const own={},lay={};flt.forEach(x=>{const o=x.owner||'(none)',l=x.layer||'(none)';own[o]=(own[o]||0)+1;lay[l]=(lay[l]||0)+1;});h+=`<div class='cards'><div class='card'><div class='k'>Total</div><div class='v'>${flt.length}</div></div><div class='card'><div class='k'>Passed</div><div class='v' style='color:var(--ok)'>${ps}</div></div><div class='card'><div class='k'>Failed</div><div class='v' style='color:var(--bad)'>${fl}</div></div><div class='card'><div class='k'>Skipped</div><div class='v' style='color:var(--warn)'>${sk}</div></div><div class='card'><div class='k'>Flaky</div><div class='v' style='color:var(--purp)'>${Object.keys(flaky).length}</div></div><div class='card'><div class='k'>Launches</div><div class='v'>${lau.length}</div></div><div class='card'><div class='k'>Duration</div><div class='v'>${fmtD(totD)}</div></div></div>`;")
    p = _hs(b, p, "h+=`<div class='grid2'><div class='panel' style='display:flex;gap:18px;align-items:center'>${donutSvg(ps,fl,sk)}<div><h3 style='margin:0 0 6px'>Pass Rate</h3><div class='muted'>Passed: ${ps} &middot; Failed: ${fl} &middot; Skipped: ${sk}</div><div class='muted' style='margin-top:6px'>Owners: ${Object.entries(own).map(([k,v])=>esc(k)+' ('+v+')').join(', ')||'-'}</div><div class='muted'>Layers: ${Object.entries(lay).map(([k,v])=>esc(k)+' ('+v+')').join(', ')||'-'}</div></div></div><div class='panel'><h3 style='margin:0 0 8px'>Top Defects</h3>`+(Object.entries(defs).sort((a,b)=>b[1]-a[1]).slice(0,5).map(([m,c])=>`<div class='kv'><b>${c}x</b><span>${esc(m)}</span></div>`).join('')||`<div class='muted'>No failures.</div>`)+'</div></div>';}")
    p = _hs(b, p, "else if(tTab==='suites'){const tr=buildTree(flt,t=>[t.suite||'suite',...t.name.split('/')]);h+=`<div class='split'><div class='panel'>${renderTree(tr,'S',flaky)||`<div class='muted'>No tests match filter.</div>`}</div>${renderDetail(sel,all,logs,spans,flaky)}</div>`;}")
    p = _hs(b, p, "else if(tTab==='behaviors'){const tr=buildTree(flt,t=>[t.epic||'(no epic)',t.feature||'(no feature)',t.story||'(no story)',t.name]);h+=`<div class='split'><div class='panel'>${renderTree(tr,'B',flaky)||`<div class='muted'>No tests match filter.</div>`}</div>${renderDetail(sel,all,logs,spans,flaky)}</div>`;}")
    p = _hs(b, p, "else if(tTab==='defects'){const grps={};flt.filter(x=>x.status==='fail').forEach(t=>{const k=t.message||'(no message)';(grps[k]||(grps[k]=[])).push(t);});let lh=Object.entries(grps).sort((a,b)=>b[1].length-a[1].length).map(([m,ts])=>`<div class='panel' style='margin-bottom:8px'><div><span class='pill bad'>${ts.length}</span><strong>${esc(m)}</strong></div>${ts.map(t=>`<div class='tree-row' onclick='selT(${t.id})'><span>${esc(t.suite)} / ${esc(t.name)}</span><span class='muted'>${fmtD(t.duration_us)}</span></div>`).join('')}</div>`).join('')||`<div class='panel muted'>No defects.</div>`;h+=`<div class='split'><div>${lh}</div>${renderDetail(sel,all,logs,spans,flaky)}</div>`;}")
    p = _hs(b, p, "else if(tTab==='timeline'){if(!flt.length){h+=`<div class='panel muted'>No tests match filter.</div>`;}else{const gt=buildTestTimeline(flt,tlMode==='unified'&&tlGap);h+=`<div class='tr-stats'><span><strong>${flt.length}</strong> tests</span><span>Window: <strong>${gt.hasTs?fmtClock(Math.round(gt.minS/1000))+' &rarr; '+fmtClock(Math.round(gt.maxE/1000)):'relative'}</strong></span><span>Wall: <strong>${fmtD(gt.wallUs)}</strong>${gt.gaps.length?` <span class='muted'>(active ${fmtD(gt.activeUs)})</span>`:''}</span><span>Sum: <strong>${fmtD(gt.sumDurUs)}</strong></span><span>Peak: <strong>${gt.lanes.length}</strong> lane${gt.lanes.length===1?'':'s'}</span><div style='margin-left:auto;display:flex;gap:6px;align-items:center;flex-wrap:wrap'><div class='tl-mode-grp'><button class='act ${tlMode==='unified'?'on':''}' onclick=\x22setTlMode('unified')\x22>Unified</button><button class='act ${tlMode==='launch'?'on':''}' onclick=\x22setTlMode('launch')\x22>By Launch</button></div>${tlMode==='unified'?`<button class='act ${tlGap?'tl-on':''}' onclick='togTlGap()'>${ico('clock')}Compress gaps</button>`:''}<select class='ctl' onchange='setTlSort(this.value)'><option value='start' ${tlSort==='start'?'selected':''}>Sort: Start time</option><option value='dur' ${tlSort==='dur'?'selected':''}>Sort: Slowest</option><option value='lane' ${tlSort==='lane'?'selected':''}>Sort: Worker lane</option><option value='status' ${tlSort==='status'?'selected':''}>Sort: Failures first</option></select></div></div>`;")
    p = _hs(b, p, "if(tlMode==='unified'){const uHdr=`<strong>All Tests Timeline</strong><span class='pill ok'>${ps}</span>${fl?`<span class='pill bad'>${fl}</span>`:''}${sk?`<span class='pill warn'>${sk}</span>`:''}`;h+=renderTimelineBlock(uHdr,flt,tlGap,true,all,logs,spans,flaky,false);}else{const grp=new Map();flt.forEach(t=>{const k=(t.run_id>0)?'r:'+t.run_id:'s:'+(t.suite||'suite');if(!grp.has(k))grp.set(k,{rid:t.run_id||0,suite:t.suite||'suite',items:[]});grp.get(k).items.push(t);});const arr=[...grp.values()].map(g=>{const linfo=lau.find(l=>l.id===g.rid)||null;let minS=Infinity;g.items.forEach(t=>{const u=(t.started_ms||0)*1000;if(u>0&&u<minS)minS=u;});return {rid:g.rid,suite:g.suite,items:g.items,linfo,minS:isFinite(minS)?minS:0};}).sort((a,b)=>(a.minS-b.minS)||(a.rid-b.rid));arr.forEach(g=>{const lp=g.items.filter(x=>x.status==='pass').length,lf=g.items.filter(x=>x.status==='fail').length,ls=g.items.filter(x=>x.status==='skip').length,jobs=g.linfo&&g.linfo.jobs?`<span class='pill info'>jobs=${g.linfo.jobs}</span>`:'',lh=`<strong>${g.rid?'#'+g.rid:''}</strong>${svcPill(g.suite)}<span class='pill ok'>${lp}</span>${lf?`<span class='pill bad'>${lf}</span>`:''}${ls?`<span class='pill warn'>${ls}</span>`:''}${jobs}`;h+=renderTimelineBlock(lh,g.items,false,false,all,logs,spans,flaky,true);});}}}")
    p = _hs(b, p, "else if(tTab==='testops'){const lh='<table><thead><tr><th>Launch</th><th>Suite</th><th>Pass</th><th>Fail</th><th>Skip</th><th>Duration</th><th>Jobs</th><th>Source</th><th>Filter</th></tr></thead><tbody>'+lau.slice().reverse().map(l=>`<tr><td>#${l.id}</td><td>${esc(l.suite)}</td><td>${l.passed}</td><td>${l.failed}</td><td>${l.skipped}</td><td>${fmtD(l.duration_us)}</td><td>${l.jobs||'-'}</td><td>${esc(l.source)}</td><td>${esc(l.filter||'-')}</td></tr>`).join('')+'</tbody></table>';const fkh='<table><thead><tr><th>Flaky Test</th><th>Runs</th><th>Pass Rate</th></tr></thead><tbody>'+Object.entries(flaky).map(([k,v])=>`<tr><td>${esc(k)}</td><td>${v.count}</td><td>${Math.round(v.pass*100/v.count)}%</td></tr>`).join('')+'</tbody></table>';const mat={};flt.forEach(t=>{const k=(t.owner||'(none)')+' / '+(t.layer||'(none)');const r=mat[k]||(mat[k]={p:0,f:0,s:0});r[t.status==='pass'?'p':(t.status==='fail'?'f':'s')]++;});const mh='<table><thead><tr><th>Owner / Layer</th><th>Pass</th><th>Fail</th><th>Skip</th></tr></thead><tbody>'+Object.entries(mat).map(([k,v])=>`<tr><td>${esc(k)}</td><td>${v.p}</td><td>${v.f}</td><td>${v.s}</td></tr>`).join('')+'</tbody></table>';h+=`<h3>Launches</h3>${lh}<div class='grid2'><div><h3>Flaky Tests</h3>${fkh}</div><div><h3>Owners &amp; Layers</h3>${mh}</div></div>`;}")
    p = _hs(b, p, "document.getElementById('view').innerHTML=h;}")
    p = _hs(b, p, "function drawLogs(all){saveUI();const tpls={};all.forEach(l=>{if(l.template)tpls[l.template]=(tpls[l.template]||0)+1;});const opts=(arr,curv,lbl)=>`<option value=''>${lbl}</option>`+[...new Set(arr.filter(Boolean))].sort().map(x=>`<option value='${esc(x)}' ${x===curv?'selected':''}>${esc(x)}</option>`).join('');const tplOpts=`<option value=''>All Templates (${Object.keys(tpls).length})</option>`+Object.entries(tpls).sort((a,b)=>b[1]-a[1]).map(([t,c])=>`<option value='${esc(t)}' ${t===lTpl?'selected':''}>${esc(t)} (${c}x)</option>`).join('');const flt=all.filter(l=>{if(lSvc&&l.suite!==lSvc)return false;if(lLv&&l.level!==lLv)return false;if(lTpl&&l.template!==lTpl)return false;if(lQ){const q=lQ.toLowerCase(),ps=l.params?Object.entries(l.params).map(([k,v])=>k+'='+v).join(' '):'',hay=[l.suite,l.test,l.level,l.message,l.template||'',l.trace_id||'',ps].join(' ').toLowerCase();if(!hay.includes(q))return false;}return true;});lastVisLogIds=flt.map((l,i)=>String(l.id!==undefined?l.id:i));const hasF=lQ||lSvc||lLv||lTpl;")
    p = _hs(b, p, "let h=`<div class='fbar'><input class='ctl' style='min-width:220px' placeholder='Search message, template, key=val, trace...' value='${esc(lQ)}' oninput='lQ=this.value;drawLogs(lastLogs)'><select class='ctl' onchange='lSvc=this.value;drawLogs(lastLogs)'>${opts(all.map(x=>x.suite),lSvc,'All Service')}</select><select class='ctl' onchange='lLv=this.value;drawLogs(lastLogs)'>${opts(all.map(x=>x.level),lLv,'All Level')}</select><select class='ctl' style='max-width:340px' onchange='lTpl=this.value;drawLogs(lastLogs)'>${tplOpts}</select>${hasF?`<button class='act' onclick='lQ=\x22\x22;lSvc=\x22\x22;lLv=\x22\x22;lTpl=\x22\x22;drawLogs(lastLogs)'>${ico('bad')}Clear</button>`:''}<button class='act' onclick='expandAllLogs()'>${ico('list')}Expand all</button><button class='act' onclick='collapseAllLogs()'>${ico('skip')}Collapse all</button><span class='muted' style='margin-left:auto'>${flt.length} / ${all.length}</span></div>`;")
    p = _hs(b, p, "h+='<table><thead><tr><th style=\x22width:104px\x22>Time</th><th style=\x22width:130px\x22>Service</th><th style=\x22width:86px\x22>Level</th><th>Message</th><th style=\x22width:128px\x22>Trace</th></tr></thead><tbody>';")
    p = _hs(b, p, "flt.forEach((l,idx)=>{const lid=String(l.id!==undefined?l.id:idx),isOpen=!!openLogs[lid],pe=(l.params&&typeof l.params==='object')?Object.entries(l.params):[];const trCell=l.trace_id?`<code style='cursor:pointer;color:var(--acc)' title='Open trace chain' data-tid='${esc(l.trace_id)}' onclick='event.stopPropagation();goTrace(this.dataset.tid)'>${esc(l.trace_id.slice(0,12))}</code>`:'<code>-</code>';")
    p = _hs(b, p, "h+=`<tr class='log-row ${isOpen?'open':''}' data-lid='${esc(lid)}' onclick='togLog(this.dataset.lid)'><td><span class='tl-time'>${fmtClock(l.time_ms)}</span></td><td>${svcPill(l.suite)}</td><td>${pil(l.level)}</td><td><div class='log-msg'><span class='tr-chev'>${isOpen?'&#9662;':'&#9656;'}</span><span class='log-msg-txt'>${esc(l.message)}</span></div></td><td>${trCell}</td></tr>`;")
    p = _hs(b, p, "if(isOpen){let box='';if(l.template)box+=`<div class='log-sec'>Template</div><div class='log-tpl-row'><code class='log-tpl-code'>${esc(l.template)}</code><button class='act' data-t='${esc(l.template)}' onclick='event.stopPropagation();lTpl=this.dataset.t;drawLogs(lastLogs)'>Filter</button><button class='act' data-txt='${esc(l.template)}' onclick='event.stopPropagation();copyTxt(this.dataset.txt,this)'>Copy</button></div>`;")
    p = _hs(b, p, "if(pe.length)box+=`<div class='log-sec'>Parameters (${pe.length})</div><div class='log-params'>`+pe.map(([k,v])=>{const sv=(typeof v==='object'&&v!==null)?JSON.stringify(v):String(v);return `<div class='log-param' title='Click to filter by ${esc(k+'='+sv)}' data-q='${esc(k+'='+sv)}' onclick='event.stopPropagation();lQ=this.dataset.q;drawLogs(lastLogs)'><span class='log-pk'>${esc(k)}</span><span class='log-pv'>${esc(sv)}</span><span class='muted' style='font-size:11px'>filter</span></div>`;}).join('')+`</div>`;")
    p = _hs(b, p, "if(l.stacktrace)box+=`<div class='log-sec'>Stacktrace</div><pre>${esc(l.stacktrace)}</pre>`;")
    p = _hs(b, p, "box+=`<div class='log-meta'><span>Service: <strong>${esc(l.suite)}</strong></span><span>Level: <strong>${esc(l.level)}</strong></span><span>Time: <code>${fmtClock(l.time_ms)}</code></span>${l.test?`<span>Test: <code>${esc(l.test)}</code></span>`:''}${l.trace_id?`<span>Trace: <code>${esc(l.trace_id)}</code> <button class='act' data-tid='${esc(l.trace_id)}' onclick='event.stopPropagation();goTrace(this.dataset.tid)'>Open Trace</button><button class='act' data-txt='${esc(l.trace_id)}' onclick='event.stopPropagation();copyTxt(this.dataset.txt,this)'>Copy</button></span>`:''}<button class='act' style='margin-left:auto' data-txt='${esc(l.message)}' onclick='event.stopPropagation();copyTxt(this.dataset.txt,this)'>Copy message</button></div>`;")
    p = _hs(b, p, "h+=`<tr class='log-det-row'><td colspan='5'><div class='log-box'>${box}</div></td></tr>`;}});document.getElementById('view').innerHTML=h+'</tbody></table>';}")
    p = _hs(b, p, "const SVCC=[{bg:'rgba(88,166,255,.15)',fg:'#58a6ff',bd:'rgba(88,166,255,.35)',bar:'#58a6ff'},{bg:'rgba(163,113,247,.15)',fg:'#a371f7',bd:'rgba(163,113,247,.35)',bar:'#a371f7'},{bg:'rgba(63,185,80,.15)',fg:'#3fb950',bd:'rgba(63,185,80,.35)',bar:'#3fb950'},{bg:'rgba(210,153,34,.15)',fg:'#d29922',bd:'rgba(210,153,34,.35)',bar:'#d29922'},{bg:'rgba(57,197,207,.15)',fg:'#39c5cf',bd:'rgba(57,197,207,.35)',bar:'#39c5cf'},{bg:'rgba(219,97,162,.15)',fg:'#db61a2',bd:'rgba(219,97,162,.35)',bar:'#db61a2'}];")
    p = _hs(b, p, "function svcCol(n){let h=0;const s=String(n||'');for(let i=0;i<s.length;i++)h=(h*31+s.charCodeAt(i))>>>0;return SVCC[h%SVCC.length];}")
    p = _hs(b, p, "function svcPill(n){const c=svcCol(n);return `<span class='svc-b' style='background:${c.bg};color:${c.fg};border-color:${c.bd}'>${resIco({name:n})}${esc(n||'unknown')}</span>`;}")
    p = _hs(b, p, "function buildTraceTree(spans){const byId=new Map();spans.forEach(s=>{if(s.span_id)byId.set(s.span_id,s);});const kids=new Map(),roots=[];const cmp=(a,b)=>((a.t0_ns||0)-(b.t0_ns||0))||((b.duration_ns||0)-(a.duration_ns||0));spans.forEach(s=>{const pid=s.parent_span_id;if(!pid||!byId.has(pid)||pid===s.span_id){roots.push(s);}else{if(!kids.has(pid))kids.set(pid,[]);kids.get(pid).push(s);}});roots.sort(cmp);kids.forEach(arr=>arr.sort(cmp));const rows=[],seen=new Set();const walk=(s,d,last)=>{const k=s.span_id||('r'+rows.length);if(seen.has(k))return;seen.add(k);rows.push({s,depth:d,isLast:last,selfNs:0});const ch=kids.get(s.span_id)||[];ch.forEach((c,i)=>walk(c,d+1,i===ch.length-1));};roots.forEach((r,i)=>walk(r,0,i===roots.length-1));spans.forEach(s=>{if(s.span_id&&!seen.has(s.span_id))walk(s,0,true);});let minT=Infinity,maxT=-Infinity;spans.forEach(s=>{const t0=s.t0_ns||0,t1=Math.max(s.t1_ns||0,t0+(s.duration_ns||0));if(t0<minT)minT=t0;if(t1>maxT)maxT=t1;});if(!isFinite(minT))minT=0;if(!isFinite(maxT)||maxT<minT)maxT=minT;const totalNs=Math.max(1,maxT-minT);const hops=[];let slowId=null,slowNs=-1;const svcSelf={};rows.forEach(r=>{const s=r.s,dur=Math.max(0,s.duration_ns||((s.t1_ns||0)-(s.t0_ns||0)));const ch=(kids.get(s.span_id)||[]).reduce((a,c)=>a+Math.max(0,c.duration_ns||((c.t1_ns||0)-(c.t0_ns||0))),0);r.durNs=dur;r.selfNs=Math.max(0,dur-ch);if(dur>slowNs){slowNs=dur;slowId=s.span_id;}const sv=s.suite||'unknown';svcSelf[sv]=(svcSelf[sv]||0)+r.selfNs;if(!hops.length||hops[hops.length-1]!==sv)hops.push(sv);});return {rows,minT,maxT,totalNs,hops,svcSelf,slowId,hasErr:spans.some(s=>s.status===2),root:(rows[0]&&rows[0].s)||spans[0]};}")
    p = _hs(b, p, "function drawPager(page,totPages,totItems,ps){const start=totItems?(page-1)*ps+1:0,end=Math.min(totItems,page*ps);const pages=[];const push=x=>{if(pages[pages.length-1]!==x)pages.push(x);};if(totPages<=7){for(let i=1;i<=totPages;i++)pages.push(i);}else{push(1);if(page>3)pages.push('...');for(let i=Math.max(2,page-1);i<=Math.min(totPages-1,page+1);i++)pages.push(i);if(page<totPages-2)pages.push('...');push(totPages);}const btns=pages.map(x=>x==='...'?`<span class='muted' style='padding:0 4px'>...</span>`:`<button class='pg ${x===page?'on':''}' onclick='setTPage(${x})'>${x}</button>`).join('');const szOpts=[10,20,50,100].map(n=>`<option value='${n}' ${n===ps?'selected':''}>${n} / page</option>`).join('');return `<div class='pager'><div class='muted'>Showing <strong>${start}&ndash;${end}</strong> of <strong>${totItems}</strong> traces</div><div class='pager-btns'><button class='pg' ${page<=1?'disabled':''} onclick='setTPage(1)'>&laquo;</button><button class='pg' ${page<=1?'disabled':''} onclick='setTPage(${page-1})'>&lsaquo;</button>${btns}<button class='pg' ${page>=totPages?'disabled':''} onclick='setTPage(${page+1})'>&rsaquo;</button><button class='pg' ${page>=totPages?'disabled':''} onclick='setTPage(${totPages})'>&raquo;</button><select class='ctl' style='margin-left:6px' onchange='tPageSize=Number(this.value);tPage=1;drawTraces(lastTraces)'>${szOpts}</select></div></div>`;}")
    p = _hs(b, p, "function drawTraces(ctx){saveUI();const allSp=ctx.spans||[],allLg=ctx.logs||[];const logMap=new Map();allLg.forEach(l=>{if(!l.trace_id)return;if(!logMap.has(l.trace_id))logMap.set(l.trace_id,[]);logMap.get(l.trace_id).push(l);});const map=new Map();allSp.forEach((s,i)=>{const tid=s.trace_id||('span-'+i);if(!map.has(tid))map.set(tid,{trace_id:tid,spans:[]});map.get(tid).spans.push(s);});")
    p = _hs(b, p, "const traces=[...map.values()].map(g=>{const tree=buildTraceTree(g.spans);const services=[...new Set(g.spans.map(s=>s.suite).filter(Boolean))];const rootOp=(tree.root&&tree.root.name)||'(root)';const clogs=logMap.get(g.trace_id)||[];return {trace_id:g.trace_id,spans:g.spans,tree,services,rootOp,durMs:tree.totalNs/1e6,clogs};});")
    p = _hs(b, p, "const allSvcs=[...new Set(allSp.map(s=>s.suite).filter(Boolean))].sort();const allOps=[...new Set(traces.map(t=>t.rootOp).filter(Boolean))].sort();const opts=(arr,curv,lbl)=>`<option value=''>${lbl}</option>`+arr.map(x=>`<option value='${esc(x)}' ${x===curv?'selected':''}>${esc(x)}</option>`).join('');")
    p = _hs(b, p, "const minMsVal=tMinMs!==''?Number(tMinMs):null;const minSpVal=tMinSp!==''?Number(tMinSp):null;")
    p = _hs(b, p, "const flt=traces.filter(t=>{if(tSvc&&!t.services.includes(tSvc))return false;if(tOp&&t.rootOp!==tOp)return false;if(tSt==='ok'&&t.tree.hasErr)return false;if(tSt==='err'&&!t.tree.hasErr)return false;if(minMsVal!==null&&!isNaN(minMsVal)&&t.durMs<minMsVal)return false;if(minSpVal!==null&&!isNaN(minSpVal)&&t.spans.length<minSpVal)return false;if(tQ){const q=tQ.toLowerCase(),hay=[t.trace_id,...t.services,...t.spans.map(s=>s.name||''),...t.spans.map(s=>s.error_message||''),...t.clogs.map(l=>l.message||'')].join(' ').toLowerCase();if(!hay.includes(q))return false;}return true;});")
    p = _hs(b, p, "if(tSort==='oldest')flt.sort((a,b)=>a.tree.maxT-b.tree.maxT);else if(tSort==='slowest')flt.sort((a,b)=>b.tree.totalNs-a.tree.totalNs);else if(tSort==='fastest')flt.sort((a,b)=>a.tree.totalNs-b.tree.totalNs);else if(tSort==='spans')flt.sort((a,b)=>b.spans.length-a.spans.length);else if(tSort==='errors')flt.sort((a,b)=>((b.tree.hasErr?1:0)-(a.tree.hasErr?1:0))||(b.tree.maxT-a.tree.maxT));else flt.sort((a,b)=>b.tree.maxT-a.tree.maxT);")
    p = _hs(b, p, "const totPages=Math.max(1,Math.ceil(flt.length/tPageSize));if(focusTraceId){const fIdx=flt.findIndex(x=>x.trace_id===focusTraceId);if(fIdx>=0)tPage=Math.floor(fIdx/tPageSize)+1;focusTraceId=null;}if(tPage>totPages)tPage=totPages;if(tPage<1)tPage=1;const pageItems=flt.slice((tPage-1)*tPageSize,tPage*tPageSize);lastPageTids=pageItems.map(x=>x.trace_id);")
    p = _hs(b, p, "const fltSp=flt.reduce((a,t)=>a+t.spans.length,0),errCnt=flt.filter(t=>t.tree.hasErr).length,errPct=flt.length?((errCnt*100)/flt.length).toFixed(1):'0.0';const durs=flt.map(t=>Math.round(t.tree.totalNs/1000)).sort((a,b)=>a-b);const pct=(arr,f)=>arr.length?arr[Math.min(arr.length-1,Math.floor(arr.length*f))]:0;const maxUs=durs.length?Math.max(1,durs[durs.length-1]):1;")
    p = _hs(b, p, "const hasF=tQ||tSvc||tOp||tSt||tMinMs!==''||tMinSp!=='';let h=`<div class='fbar'><input class='ctl' style='min-width:220px;flex:1' placeholder='Search trace id, service, operation, error, log...' value='${esc(tQ)}' oninput='tQ=this.value;tPage=1;drawTraces(lastTraces)'><select class='ctl' onchange='tSvc=this.value;tPage=1;drawTraces(lastTraces)'>${opts(allSvcs,tSvc,'All Services')}</select><select class='ctl' style='max-width:220px' onchange='tOp=this.value;tPage=1;drawTraces(lastTraces)'>${opts(allOps,tOp,'All Operations')}</select><select class='ctl' onchange='tSt=this.value;tPage=1;drawTraces(lastTraces)'><option value=''>All Status</option><option value='ok' ${tSt==='ok'?'selected':''}>OK</option><option value='err' ${tSt==='err'?'selected':''}>Error</option></select><input class='ctl' type='number' min='0' step='any' style='width:88px' placeholder='Min ms' value='${esc(tMinMs)}' oninput='tMinMs=this.value;tPage=1;drawTraces(lastTraces)'><input class='ctl' type='number' min='1' step='1' style='width:96px' placeholder='Min spans' value='${esc(tMinSp)}' oninput='tMinSp=this.value;tPage=1;drawTraces(lastTraces)'><select class='ctl' onchange='tSort=this.value;tPage=1;drawTraces(lastTraces)'><option value='newest' ${tSort==='newest'?'selected':''}>Sort: Newest</option><option value='oldest' ${tSort==='oldest'?'selected':''}>Sort: Oldest</option><option value='slowest' ${tSort==='slowest'?'selected':''}>Sort: Slowest</option><option value='fastest' ${tSort==='fastest'?'selected':''}>Sort: Fastest</option><option value='spans' ${tSort==='spans'?'selected':''}>Sort: Most spans</option><option value='errors' ${tSort==='errors'?'selected':''}>Sort: Errors first</option></select><button class='act ${tSt==='err'?'on':''}' onclick=\x22tSt=tSt==='err'?'':'err';tPage=1;drawTraces(lastTraces)\x22>${ico('bad')}Errors only</button>${hasF?`<button class='act' onclick='resetTFilters()'>${ico('refresh')}Clear</button>`:''}</div>`;")
    p = _hs(b, p, "h+=`<div class='tr-stats'><span><strong>${flt.length}</strong> traces / <strong>${fltSp}</strong> spans</span><span>Errors: <strong style='color:${errCnt?'var(--bad)':'var(--ok)'}'>${errCnt} (${errPct}%)</strong></span><span>p50: <strong>${fmtD(pct(durs,0.5))}</strong></span><span>p95: <strong>${fmtD(pct(durs,0.95))}</strong></span><span>max: <strong>${fmtD(durs.length?durs[durs.length-1]:0)}</strong></span><div style='margin-left:auto;display:flex;gap:4px;flex-wrap:wrap'><button class='act' onclick='expandAllTraces()'>${ico('list')}Expand all</button><button class='act' onclick='collapseAllTraces()'>${ico('skip')}Collapse all</button><button class='act ${tPaused?'on':''}' onclick='tPaused=!tPaused;drawTraces(lastTraces)'>${ico(tPaused?'play':'stop')}${tPaused?'Resume':'Pause'}</button></div></div>`;")
    p = _hs(b, p, "const pagerHtml=flt.length>0?drawPager(tPage,totPages,flt.length,tPageSize):'';h+=pagerHtml;")
    p = _hs(b, p, "const listHtml=pageItems.map(t=>{const tr=t.tree,rt=tr.root||{},totUs=Math.round(tr.totalNs/1000),isOpen=!!openTraces[t.trace_id],relW=Math.max(4,Math.min(100,Math.round((totUs*100)/maxUs))),barCol=tr.hasErr?'var(--bad)':'var(--acc)';")
    p = _hs(b, p, "const hdr=`<div class='tr-head' data-tid='${esc(t.trace_id)}' onclick='togTrace(this.dataset.tid)'><span class='tr-chev'>${isOpen?'&#9662;':'&#9656;'}</span><div class='tr-main'>${pil(tr.hasErr?2:1,tr.hasErr?'ERR':'OK')}${svcPill(rt.suite)}<strong>${esc(t.rootOp)}</strong><span class='muted'>${esc(tr.hops.join(' &rarr; '))}</span></div><div class='tr-meta'><span class='pill info'>${t.spans.length} spans</span>${t.clogs.length?`<span class='pill flaky'>${t.clogs.length} logs</span>`:''}<code class='muted' style='font-size:11px'>${esc(t.trace_id.slice(0,12))}</code><span class='tr-dur-bar' title='${fmtD(totUs)}'><span class='tr-dur-fill' style='display:block;width:${relW}%;background:${barCol}'></span></span><strong style='min-width:56px;text-align:right;font-size:12px'>${fmtD(totUs)}</strong></div></div>`;")
    p = _hs(b, p, "if(!isOpen)return `<div class='tr-card'>${hdr}</div>`;")
    p = _hs(b, p, "const chainHtml=tr.hops.map(sv=>svcPill(sv)).join(`<span class='tarrow'>&rarr;</span>`);const ticks=[0,0.25,0.5,0.75,1].map(f=>`<span>${fmtD(Math.round(totUs*f))}</span>`).join('');")
    p = _hs(b, p, "const selfTot=Math.max(1,Object.values(tr.svcSelf).reduce((a,x)=>a+x,0));const brkEntries=Object.entries(tr.svcSelf).sort((a,b)=>b[1]-a[1]);const brkBar=brkEntries.map(([sv,ns])=>{const pctW=((ns*100)/selfTot).toFixed(2);return `<span title='${esc(sv)}: ${pctW}%' style='width:${pctW}%;background:${svcCol(sv).bar};display:block'></span>`;}).join('');const brkLeg=brkEntries.map(([sv,ns])=>`<span style='display:inline-flex;align-items:center;gap:4px'><span style='width:8px;height:8px;border-radius:2px;background:${svcCol(sv).bar};display:inline-block'></span><span>${esc(sv)}</span><span class='muted'>${((ns*100)/selfTot).toFixed(0)}%</span></span>`).join('');")
    p = _hs(b, p, "const selSid=openSpan[t.trace_id]||null;const rowsHtml=tr.rows.map(r=>{const s=r.s,offNs=Math.max(0,(s.t0_ns||tr.minT)-tr.minT),durNs=r.durNs,lPct=Math.min(98.5,(offNs*100)/tr.totalNs),wPct=Math.max(1.2,Math.min(100-lPct,(durNs*100)/tr.totalNs)),col=s.status===2?'var(--bad)':svcCol(s.suite).bar,isSel=selSid===s.span_id,durTxt=fmtD(Math.round(durNs/1000)),durPos=(lPct+wPct<74)?`left:calc(${(lPct+wPct).toFixed(2)}% + 5px)`:(wPct>=22?`right:calc(${(100-lPct-wPct).toFixed(2)}% + 6px);color:#090c10;font-weight:700;text-shadow:none`:`right:calc(${(100-lPct).toFixed(2)}% + 5px)`);const isSlow=tr.rows.length>1&&s.span_id===tr.slowId;")
    p = _hs(b, p, "let row=`<div class='wf-row ${isSel?'sel':''}' data-tid='${esc(t.trace_id)}' data-sid='${esc(s.span_id)}' onclick='togSpan(this.dataset.tid,this.dataset.sid)'><div class='wf-name' style='padding-left:${r.depth*16}px'><span class='tr-chev' style='width:12px'>${isSel?'&#9662;':'&#9656;'}</span>${r.depth>0?`<span class='wf-branch'>&#9492;&#9472;</span>`:''}${svcPill(s.suite)}<span class='wf-op' title='${esc(s.name)}'>${esc(s.name)}</span>${s.status===2?`<span class='pill bad' style='flex-shrink:0'>ERR</span>`:''}${isSlow?`<span class='pill warn' style='flex-shrink:0'>SLOWEST</span>`:''}</div><div class='wf-track'><div class='wf-bar' style='left:${lPct.toFixed(2)}%;width:${wPct.toFixed(2)}%;background:${col}'></div><span class='wf-dur' style='${durPos}'>${durTxt}</span></div></div>`;")
    p = _hs(b, p, "if(isSel){const sOffUs=Math.round(offNs/1000),sDurUs=Math.round(durNs/1000),sSelfUs=Math.round(r.selfNs/1000);row+=`<div class='sp-box'><div class='kv'><b>Service</b><span>${svcPill(s.suite)}</span></div><div class='kv'><b>Operation</b><span>${esc(s.name)}</span></div><div class='kv'><b>Status</b><span>${pil(s.status,s.status===2?'ERR':'OK')}</span></div><div class='kv'><b>Duration</b><span><strong>${fmtD(sDurUs)}</strong> <span class='muted'>(self ${fmtD(sSelfUs)} &middot; start +${fmtD(sOffUs)})</span></span></div><div class='kv'><b>Span ID</b><span><code>${esc(s.span_id||'-')}</code></span></div><div class='kv'><b>Parent Span ID</b><span><code>${esc(s.parent_span_id||'(root)')}</code></span></div><div class='kv'><b>Trace ID</b><span><code>${esc(s.trace_id||'-')}</code></span></div>${s.error_message?`<div class='kv'><b>Error</b><span style='color:var(--bad)'>${esc(s.error_message)}</span></div>`:''}${s.stacktrace?`<pre>${esc(s.stacktrace)}</pre>`:''}</div>`;}return row;}).join('');")
    p = _hs(b, p, "const logsHtml=t.clogs.length?`<h4 class='h-ico'>${ico('file')}Correlated Trace Logs (${t.clogs.length})</h4>`+t.clogs.map(l=>{const pHtml=l.params?Object.entries(l.params).map(([k,v])=>`<span class='pill info'>${esc(k)}=${esc(v)}</span>`).join(''):'';return `<div class='step' style='border-left-color:${svcCol(l.suite).bar}'><div style='display:flex;align-items:center;gap:6px;flex-wrap:wrap'>${svcPill(l.suite)}${pil(l.level)}<span>${esc(l.message)}</span></div>${pHtml?`<div style='margin-top:4px'>${pHtml}</div>`:''}</div>`;}).join(''):'';")
    p = _hs(b, p, "const body=`<div class='tr-body'><div style='display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;margin-bottom:6px'><div class='muted'>Trace ID: <code>${esc(t.trace_id)}</code></div><div style='display:flex;gap:4px'><button class='act' data-txt='${esc(t.trace_id)}' onclick='event.stopPropagation();copyTxt(this.dataset.txt,this)'>${ico('clip')}Copy ID</button><button class='act' data-tid='${esc(t.trace_id)}' onclick='event.stopPropagation();goLogsForTrace(this.dataset.tid)'>${ico('file')}View in Logs</button></div></div><div class='tchain'>${chainHtml}</div><div class='tr-brk'>${brkBar}</div><div class='tr-brk-leg'>${brkLeg}</div><div style='border:1px solid var(--bd);border-radius:6px;overflow:hidden;margin-bottom:8px'><div class='wf-hdr'><span>Service &amp; Operation (click span for details)</span><div class='wf-ruler'>${ticks}</div></div>${rowsHtml}</div>${logsHtml}</div>`;")
    p = _hs(b, p, "return `<div class='tr-card open'>${hdr}${body}</div>`;}).join('')||`<div class='panel muted'>No matching traces.</div>`;")
    p = _hs(b, p, "h+=`<div class='tr-list'>${listHtml}</div>${pagerHtml}`;document.getElementById('view').innerHTML=h;}")
    p = _hs(b, p, "async function render(){const st=await (await fetch('/api/v1/status')).json();const stTxt='port '+st.port+' | uptime '+Math.floor((st.uptime_ms||0)/1000)+'s';document.getElementById('st').textContent=stTxt;const stTop=document.getElementById('st-top');if(stTop)stTop.textContent=stTxt;const sb=(id,v)=>{const e=document.getElementById(id);if(e)e.textContent=v;};sb('b-resources',((st.resources_running||0)+1)+'/'+((st.resources_total||0)+1));sb('b-errors',st.issues_unresolved||0);sb('b-traces',st.spans||0);sb('b-logs',st.logs||0);sb('b-metrics',st.metrics||0);sb('b-tests',(st.tests_passed||0)+'/'+(st.tests||((st.tests_passed||0)+(st.tests_failed||0)+(st.tests_skipped||0))));sb('b-benches',st.benches||0);")
    p = _hs(b, p, "document.getElementById('summary').innerHTML=[['Resources',((st.resources_running||0)+1)+'/'+((st.resources_total||0)+1),'layers','var(--acc)'],['Logs',st.logs,'file','#39c5cf'],['Spans',st.spans,'git','var(--purp)'],['Issues',(st.issues_unresolved||0)+' open / '+(st.issues||0),'bug','var(--bad)'],['Metrics',st.metrics,'chart','var(--ok)'],['Tests',st.tests_passed+' pass / '+st.tests_failed+' fail','check_sq','var(--ok)'],['Benches',st.benches,'gauge','var(--warn)']].map(x=>`<div class='card' style='border-top:2px solid ${x[3]}'><div class='k'><span style='color:${x[3]};display:inline-flex'>${ico(x[2])}</span>${x[0]}</div><div class='v'>${esc(x[1])}</div></div>`).join('');")
    p = _hs(b, p, "const v=document.getElementById('view');")
    p = _hs(b, p, "if(cur==='resources'){const d=await (await fetch('/api/v1/resources')).json();const hubRes={name:'rush-hub',icon:'zap',is_hub:true,description:'Rush Hub orchestrator, OTLP collector, Allure/TestOps & Sentry dashboard',state:'running',health:'healthy',endpoint:'http://127.0.0.1:'+st.port,pid:'self',depends_on:[],masked_env:{engine:st.engine||'rush-hub',port:st.port,uptime_s:Math.floor((st.uptime_ms||0)/1000),otlp_traces:'/v1/traces',otlp_logs:'/v1/logs',otlp_metrics:'/v1/metrics',airbug_ingest:'/api/v1/ingest/airbug',sentry_dsn:'/api/v1/sentry/dsn'}};const ls=[hubRes,...(d.resources||[])];let h=drawGraph(ls)+'<table><thead><tr><th>Name</th><th>Description</th><th>State</th><th>Health</th><th>Endpoint</th><th>PID</th><th>Actions</th></tr></thead><tbody>';ls.forEach(r=>{if(r.is_hub){h+=`<tr style='background:rgba(88,166,255,.05)'><td><strong style='display:inline-flex;align-items:center'><span style='color:var(--acc);display:inline-flex'>${ico('zap')}</span>${esc(r.name)}<span class='pill info' style='margin-left:6px'>HUB</span></strong></td><td class='muted'>${esc(r.description)}</td><td>${pil(r.state)}</td><td>${pil(r.health)}</td><td><a href='${esc(r.endpoint)}' target='_blank' style='color:var(--acc);text-decoration:none'>${esc(r.endpoint)}</a></td><td>${esc(r.pid)}</td><td><div class='act-grp'><button class='act ic ic-ok' title='Start (always running)' aria-label='Start' disabled style='opacity:.3;cursor:not-allowed'>${ico('play')}</button><button class='act ic ic-bad' title='Stop (self)' aria-label='Stop' disabled style='opacity:.3;cursor:not-allowed'>${ico('stop')}</button><button class='act ic ic-warn' title='Refresh status' aria-label='Refresh status' onclick='render()'>${ico('refresh')}</button><button class='act ic ic-acc ${selRes==='rush-hub'?'sel':''}' title='Hub Info &amp; Endpoints' aria-label='Hub Info &amp; Endpoints' onclick=\x22inspectRes('rush-hub')\x22>${ico('term')}</button></div></td></tr>`;}else{h+=`<tr><td><strong style='display:inline-flex;align-items:center'><span style='color:${svcCol(r.name).fg};display:inline-flex'>${resIco(r)}</span>${esc(r.name)}</strong></td><td class='muted'>${esc(r.description||'-')}</td><td>${pil(r.state)}</td><td>${pil(r.health)}</td><td>${esc(r.endpoint||'-')}</td><td>${r.pid||'-'}</td><td><div class='act-grp'><button class='act ic ic-ok' title='Start' aria-label='Start' data-n='${esc(r.name)}' onclick=\x22act(this.dataset.n,'start')\x22>${ico('play')}</button><button class='act ic ic-bad' title='Stop' aria-label='Stop' data-n='${esc(r.name)}' onclick=\x22act(this.dataset.n,'stop')\x22>${ico('stop')}</button><button class='act ic ic-warn' title='Restart' aria-label='Restart' data-n='${esc(r.name)}' onclick=\x22act(this.dataset.n,'restart')\x22>${ico('refresh')}</button><button class='act ic ic-acc ${selRes===r.name?'sel':''}' title='Console &amp; Env' aria-label='Console &amp; Env' data-n='${esc(r.name)}' onclick=\x22inspectRes(this.dataset.n)\x22>${ico('term')}</button></div></td></tr>`;}});h+='</tbody></table>';if(selRes==='rush-hub'){const up=Math.floor((st.uptime_ms||0)/1000);const lines=['engine:   '+(st.engine||'rush-hub'),'endpoint: '+hubRes.endpoint,'uptime:   '+up+'s','services: '+(st.resources_running||0)+'/'+(st.resources_total||0)+' running (+ rush-hub)','telemetry: spans='+(st.spans||0)+' logs='+(st.logs||0)+' metrics='+(st.metrics||0),'quality:   tests='+(st.tests_passed||0)+' pass / '+(st.tests_failed||0)+' fail / '+(st.tests_skipped||0)+' skip, issues='+(st.issues_unresolved||0)+' open','endpoints: /v1/traces  /v1/logs  /v1/metrics  /api/v1/ingest/airbug  /api/v1/sentry/dsn'].join(String.fromCharCode(10));h+=`<h3 class='h-ico' style='margin-top:16px'>${ico('zap')}Hub Info: rush-hub</h3><div class='desc-box'>${esc(hubRes.description)}</div><pre>${esc(lines)}</pre><h3 class='h-ico'>${ico('sliders')}Hub Config &amp; Status</h3><pre>`+esc(JSON.stringify(hubRes.masked_env,null,2))+'</pre>';}else if(selRes){const lg=await (await fetch('/api/v1/resources/logs?name='+encodeURIComponent(selRes))).json();const rr=ls.find(x=>x.name===selRes);h+=`<h3 class='h-ico' style='margin-top:16px'>${ico('term')}Console: ${esc(selRes)}</h3>${rr&&rr.description?`<div class='desc-box'>${esc(rr.description)}</div>`:''}<pre>${esc(lg.output||'(empty)')}</pre>`;if(rr)h+=`<h3 class='h-ico'>${ico('lock')}Masked Env</h3><pre>`+esc(JSON.stringify(rr.masked_env,null,2))+'</pre>';}v.innerHTML=h;}")
    p = _hs(b, p, "else if(cur==='errors'){const [d,dsn,lg,tr]=await Promise.all([fetch('/api/v1/issues').then(r=>r.json()),fetch('/api/v1/sentry/dsn').then(r=>r.json()),fetch('/api/v1/logs').then(r=>r.json()),fetch('/api/v1/traces').then(r=>r.json())]);if(!selIid&&(d.issues||[]).length)selIid=d.issues[0].id;let det=null;if(selIid){const dr=await fetch('/api/v1/issues/detail?id='+selIid);if(dr.ok)det=await dr.json();}lastErr={d,dsn,det,logs:lg.logs||[],spans:tr.spans||[]};drawErrors(lastErr);}")
    p = _hs(b, p, "else if(cur==='traces'){const [d,lg]=await Promise.all([fetch('/api/v1/traces').then(r=>r.json()),fetch('/api/v1/logs').then(r=>r.json())]);lastTraces={spans:d.spans||[],logs:lg.logs||[]};drawTraces(lastTraces);}")
    p = _hs(b, p, "else if(cur==='logs'){const d=await (await fetch('/api/v1/logs')).json();lastLogs=d.logs||[];drawLogs(lastLogs);}")
    p = _hs(b, p, "else if(cur==='metrics'){const d=await (await fetch('/api/v1/metrics')).json();let h='<table><thead><tr><th>Suite</th><th>Metric</th><th>Value</th><th>Unit</th></tr></thead><tbody>';(d.metrics||[]).forEach(m=>{h+='<tr><td>'+esc(m.suite)+'</td><td>'+esc(m.name)+'</td><td>'+esc(m.value)+'</td><td>'+esc(m.unit)+'</td></tr>';});v.innerHTML=h+'</tbody></table>';}")
    p = _hs(b, p, "else if(cur==='tests'){const [d,lg,tr]=await Promise.all([fetch('/api/v1/tests').then(r=>r.json()),fetch('/api/v1/logs').then(r=>r.json()),fetch('/api/v1/traces').then(r=>r.json())]);lastD={d,logs:lg.logs||[],spans:tr.spans||[]};drawTests(lastD);}")
    p = _hs(b, p, "else if(cur==='benches'){const d=await (await fetch('/api/v1/benches')).json();let h='<table><thead><tr><th>Suite</th><th>Benchmark</th><th>Median ns</th><th>Ops/s</th><th>Alloc B</th></tr></thead><tbody>';(d.benches||[]).forEach(x=>{h+='<tr><td>'+esc(x.suite)+'</td><td>'+esc(x.name)+'</td><td>'+esc(x.median_ns)+'</td><td>'+esc(x.ops_per_sec)+'</td><td>'+esc(x.alloc_bytes)+'</td></tr>';});v.innerHTML=h+'</tbody></table>';}}")
    p = _hs(b, p, "render();setInterval(()=>{const ae=document.activeElement;if(ae&&ae.matches('input.ctl,select.ctl'))return;if(cur==='traces'&&tPaused)return;render();},2500);</script></body></html>")
    return p
}

fn hub_handle_otlp_post(c: int, tls: int, mut srv: HubServer, path_off: int, path_len: int, body_off: int, body_len: int) -> int {
    mut rc = -2
    if path_len == 10 && u8_eq(srv.rbuf, path_off, path_len, "/v1/traces") != 0 {
        rc = hub_ingest_otlp_traces(srv.store, srv.rbuf, body_off, body_len)
    } else if path_len == 8 && u8_eq(srv.rbuf, path_off, path_len, "/v1/logs") != 0 {
        rc = hub_ingest_otlp_logs(srv.store, srv.rbuf, body_off, body_len)
    } else if path_len == 11 && u8_eq(srv.rbuf, path_off, path_len, "/v1/metrics") != 0 {
        rc = hub_ingest_otlp_metrics(srv.store, srv.rbuf, body_off, body_len)
    } else {
        return 0
    }
    if rc < 0 {
        hub_send_json_msg(c, tls, "400 Bad Request", 0, "invalid OTLP JSON payload", srv.jw)
    } else {
        jw_reset(srv.jw)
        jw_begin_obj(srv.jw)
        jw_end_obj(srv.jw)
        hub_send_json_ok(c, tls, srv.jw)
    }
    return 1
}

fn hub_send_json_ingested(fd: int, tls: int, n_in: int, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "ok"); jw_bool(w, 1)
    jw_key_raw(w, "ingested"); jw_i64(w, n_in)
    jw_end_obj(w)
    return hub_send_json_ok(fd, tls, w)
}

fn hub_handle_res_action(c: int, tls: int, mut srv: HubServer, q_off: int, q_len: int, action: int) -> int {
    mut qspan = i64_buf(4)
    if hub_query_name(srv.rbuf, q_off, q_len, qspan) == 0 {
        return hub_send_json_msg(c, tls, "400 Bad Request", 0, "missing ?name=", srv.jw)
    }
    let r_idx = hub_stack_find(srv.stack, srv.rbuf, qspan[0], qspan[1])
    mut rc = -1
    mut ok_msg = "started"
    if r_idx >= 0 {
        if action == 1 { rc = hub_resource_start(srv.stack, r_idx); ok_msg = "started" }
        else if action == 2 { rc = hub_resource_stop(srv.stack, r_idx); ok_msg = "stopped" }
        else { rc = hub_resource_restart(srv.stack, r_idx); ok_msg = "restarted" }
    }
    if r_idx >= 0 && rc == 0 {
        return hub_send_json_msg(c, tls, "200 OK", 1, ok_msg, srv.jw)
    }
    return hub_send_json_msg(c, tls, "404 Not Found", 0, "resource not found", srv.jw)
}

pub fn hub_server_handle_one(mut srv: HubServer, accept_timeout_ms: int) -> int {
    if srv.srv_fd < 0 { return -1 }
    let c = io_net_accept(srv.srv_fd, accept_timeout_ms)
    if c < 0 { return 0 }

    mut tls = 0
    if srv.is_tls != 0 && srv.tls_ctx > 0 {
        tls = io_tls_start(srv.tls_ctx, c, "")
        if tls <= 0 {
            io_close(c)
            return -1
        }
        mut hs_ok = 0
        region {
            mut hs_buf = u8_buf(8)
            hs_ok = io_tls_net(tls, 0, hs_buf, 0, 0, 3000)
        }
        if hs_ok != 1 {
            io_tls_free(tls)
            io_close(c)
            return -1
        }
    }

    mut res = 1
    region {
        mut meta = i64_buf(12)
        let tot = hub_read_req(c, tls, srv.rbuf, 65536, meta)
        if tot <= 0 {
            res = -1
        } else if hub_req_allowed(srv.rbuf, meta, srv.is_tls) == 0 {
            hub_send_json_msg(c, tls, "403 Forbidden", 0, "request not addressed to or not sent from this hub", srv.jw)
        } else {
            let body_off = meta[0]
            let body_len = meta[1]
            let path_off = meta[2]
            let path_len = meta[3]
            let q_off = meta[4]
            let q_len = meta[5]
            let method = meta[6]

            if method == 0 {
                hub_send_json_msg(c, tls, "405 Method Not Allowed", 0, "method not allowed", srv.jw)
            } else {
                hub_stack_poll_all(srv.stack, srv.store)

                if method == 1 && path_len == 1 && srv.rbuf[path_off] == 47 {
                    if srv.html_len == 0 {
                        srv.html_cache = u8_buf(196608)
                        srv.html_len = hub_emit_dashboard_html(srv.html_cache)
                    }
                    buf_copy(srv.wbuf, 0, srv.html_cache, 0, srv.html_len)
                    hub_send_http(c, tls, "200 OK", "text/html; charset=utf-8", srv.wbuf, srv.html_len)
                } else if method == 1 && path_len == 14 && u8_eq(srv.rbuf, path_off, 14, "/api/v1/status") != 0 {
                    let total = hub_stack_count(srv.stack)
                    let running = hub_stack_running_count(srv.stack)
                    hub_write_status_json(srv.store, srv.port, total, running, srv.jw)
                    hub_send_json_ok(c, tls, srv.jw)
                } else if method == 1 && path_len == 17 && u8_eq(srv.rbuf, path_off, 17, "/api/v1/resources") != 0 {
                    hub_write_resources_json(srv.stack, srv.jw)
                    hub_send_json_ok(c, tls, srv.jw)
                } else if method == 1 && path_len == 22 && u8_eq(srv.rbuf, path_off, 22, "/api/v1/resources/logs") != 0 {
                    mut qspan = i64_buf(4)
                    if hub_query_name(srv.rbuf, q_off, q_len, qspan) != 0 {
                        let r_idx = hub_stack_find(srv.stack, srv.rbuf, qspan[0], qspan[1])
                        hub_write_resource_logs_json(srv.stack, r_idx, srv.jw)
                        if r_idx >= 0 {
                            hub_send_json_ok(c, tls, srv.jw)
                        } else {
                            hub_send_http(c, tls, "404 Not Found", "application/json", srv.jw.buf, jw_len(srv.jw))
                        }
                    } else {
                        hub_send_json_msg(c, tls, "400 Bad Request", 0, "missing ?name=", srv.jw)
                    }
                } else if method == 2 && path_len == 23 && u8_eq(srv.rbuf, path_off, 23, "/api/v1/resources/start") != 0 {
                    hub_handle_res_action(c, tls, srv, q_off, q_len, 1)
                } else if method == 2 && path_len == 22 && u8_eq(srv.rbuf, path_off, 22, "/api/v1/resources/stop") != 0 {
                    hub_handle_res_action(c, tls, srv, q_off, q_len, 2)
                } else if method == 2 && path_len == 25 && u8_eq(srv.rbuf, path_off, 25, "/api/v1/resources/restart") != 0 {
                    hub_handle_res_action(c, tls, srv, q_off, q_len, 3)
                } else if method == 1 && path_len == 14 && u8_eq(srv.rbuf, path_off, 14, "/api/v1/traces") != 0 {
                    hub_write_traces_json(srv.store, srv.jw)
                    hub_send_json_ok(c, tls, srv.jw)
                } else if method == 1 && path_len == 12 && u8_eq(srv.rbuf, path_off, 12, "/api/v1/logs") != 0 {
                    hub_write_logs_json(srv.store, srv.jw)
                    hub_send_json_ok(c, tls, srv.jw)
                } else if method == 1 && path_len == 15 && u8_eq(srv.rbuf, path_off, 15, "/api/v1/metrics") != 0 {
                    hub_write_metrics_json(srv.store, srv.jw)
                    hub_send_json_ok(c, tls, srv.jw)
                } else if method == 1 && path_len == 13 && u8_eq(srv.rbuf, path_off, 13, "/api/v1/tests") != 0 {
                    if len(srv.tests_dir) > 0 {
                        hub_store_load_tests_dir(srv.store, srv.tests_dir, 0)
                    }
                    hub_write_tests_json(srv.store, srv.jw)
                    hub_send_json_ok(c, tls, srv.jw)
                } else if method == 2 && path_len == 20 && u8_eq(srv.rbuf, path_off, 20, "/api/v1/tests/reload") != 0 {
                    mut dir_to_load = srv.tests_dir
                    mut qspan = i64_buf(4)
                    mut bad_dir = 0
                    if hub_query_param(srv.rbuf, q_off, q_len, "dir=", qspan) != 0 {
                        if hub_is_safe_rel_dir(srv.rbuf, qspan[0], qspan[1]) == 0 {
                            bad_dir = 1
                        } else {
                            dir_to_load = io_string(srv.rbuf, qspan[0], qspan[1])
                        }
                    }
                    if bad_dir != 0 {
                        hub_send_json_msg(c, tls, "400 Bad Request", 0, "invalid dir parameter", srv.jw)
                    } else {
                        let n_ld = hub_store_load_tests_dir(srv.store, dir_to_load, 1)
                        jw_reset(srv.jw)
                        jw_begin_obj(srv.jw)
                        jw_key_raw(srv.jw, "ok"); jw_bool(srv.jw, 1)
                        jw_key_raw(srv.jw, "loaded"); jw_i64(srv.jw, n_ld)
                        jw_end_obj(srv.jw)
                        hub_send_json_ok(c, tls, srv.jw)
                    }
                } else if method == 2 && path_len == 25 && u8_eq(srv.rbuf, path_off, 25, "/api/v1/ingest/tests-json") != 0 {
                    let n_in = hub_ingest_test_report_json(srv.store, srv.rbuf, body_off, body_len)
                    if n_in < 0 {
                        hub_send_json_msg(c, tls, "400 Bad Request", 0, "invalid test report JSON", srv.jw)
                    } else {
                        hub_send_json_ingested(c, tls, n_in, srv.jw)
                    }
                } else if method == 1 && path_len == 15 && u8_eq(srv.rbuf, path_off, 15, "/api/v1/benches") != 0 {
                    hub_write_benches_json(srv.store, srv.jw)
                    hub_send_json_ok(c, tls, srv.jw)
                } else if method == 2 && path_len == 21 && u8_eq(srv.rbuf, path_off, 21, "/api/v1/ingest/airbug") != 0 {
                    let n_in = hub_ingest_bytes(srv.store, srv.rbuf, body_off, body_len)
                    hub_send_json_ingested(c, tls, n_in, srv.jw)
                } else if method == 1 && path_len == 14 && u8_eq(srv.rbuf, path_off, 14, "/api/v1/issues") != 0 {
                    hub_write_issues_json(srv.store, srv.jw)
                    hub_send_json_ok(c, tls, srv.jw)
                } else if method == 1 && path_len == 21 && u8_eq(srv.rbuf, path_off, 21, "/api/v1/issues/detail") != 0 {
                    mut qspan = i64_buf(4)
                    if hub_query_param(srv.rbuf, q_off, q_len, "id=", qspan) == 0 {
                        hub_send_json_msg(c, tls, "400 Bad Request", 0, "missing ?id=", srv.jw)
                    } else {
                        let iid = hub_parse_i64(srv.rbuf, qspan[0], qspan[1])
                        if hub_write_issue_detail_json(srv.store, iid, srv.jw) != 0 {
                            hub_send_json_msg(c, tls, "404 Not Found", 0, "issue not found", srv.jw)
                        } else {
                            hub_send_json_ok(c, tls, srv.jw)
                        }
                    }
                } else if method == 2 && path_len == 21 && u8_eq(srv.rbuf, path_off, 21, "/api/v1/issues/status") != 0 {
                    mut id_sp = i64_buf(4)
                    mut st_sp = i64_buf(4)
                    if hub_query_param(srv.rbuf, q_off, q_len, "id=", id_sp) == 0 ||
                       hub_query_param(srv.rbuf, q_off, q_len, "status=", st_sp) == 0 {
                        hub_send_json_msg(c, tls, "400 Bad Request", 0, "missing ?id= or &status=", srv.jw)
                    } else {
                        let iid = hub_parse_i64(srv.rbuf, id_sp[0], id_sp[1])
                        mut code = -1
                        if st_sp[1] == 10 && u8_eq(srv.rbuf, st_sp[0], 10, "unresolved") != 0 { code = 0 }
                        else if st_sp[1] == 8 && u8_eq(srv.rbuf, st_sp[0], 8, "resolved") != 0 { code = 1 }
                        else if st_sp[1] == 7 && u8_eq(srv.rbuf, st_sp[0], 7, "ignored") != 0 { code = 2 }
                        if code < 0 {
                            hub_send_json_msg(c, tls, "400 Bad Request", 0, "invalid status", srv.jw)
                        } else if hub_store_set_issue_status(srv.store, iid, code) == 0 {
                            hub_send_json_msg(c, tls, "404 Not Found", 0, "issue not found", srv.jw)
                        } else {
                            hub_send_json_msg(c, tls, "200 OK", 1, "updated", srv.jw)
                        }
                    }
                } else if method == 1 && path_len == 14 && u8_eq(srv.rbuf, path_off, 14, "/api/v1/events") != 0 {
                    hub_write_events_json(srv.store, srv.jw)
                    hub_send_json_ok(c, tls, srv.jw)
                } else if method == 1 && path_len == 18 && u8_eq(srv.rbuf, path_off, 18, "/api/v1/sentry/dsn") != 0 {
                    hub_write_sentry_dsn_json(srv.port, srv.jw)
                    hub_send_json_ok(c, tls, srv.jw)
                } else if method == 2 && hub_handle_otlp_post(c, tls, srv, path_off, path_len, body_off, body_len) != 0 {
                    // handled OTLP/HTTP JSON endpoint
                } else if method == 2 {
                    mut pspan = i64_buf(4)
                    let sm = hub_match_sentry_path(srv.rbuf, path_off, path_len, pspan)
                    if sm == 1 || sm == 2 {
                        mut oid = u8_buf(64)
                        let oln = if sm == 1 {
                            hub_ingest_sentry_envelope(srv.store, srv.rbuf, body_off, body_len, srv.rbuf, pspan[0], pspan[1], oid)
                        } else {
                            hub_ingest_sentry_event_json(srv.store, srv.rbuf, body_off, body_len, srv.rbuf, pspan[0], pspan[1], oid)
                        }
                        if oln < 0 {
                            hub_send_json_msg(c, tls, "400 Bad Request", 0, "invalid Sentry payload", srv.jw)
                        } else {
                            jw_reset(srv.jw)
                            jw_begin_obj(srv.jw)
                            jw_key_raw(srv.jw, "id"); jw_str_bytes(srv.jw, oid, 0, oln)
                            jw_end_obj(srv.jw)
                            hub_send_json_ok(c, tls, srv.jw)
                        }
                    } else {
                        hub_send_json_msg(c, tls, "404 Not Found", 0, "not found", srv.jw)
                    }
                } else {
                    hub_send_json_msg(c, tls, "404 Not Found", 0, "not found", srv.jw)
                }
            }
        }
    }

    if tls > 0 {
        region {
            mut sd_buf = u8_buf(4)
            let _sd = io_tls_net(tls, 4, sd_buf, 0, 0, 200)
        }
        io_tls_free(tls)
    }
    io_close(c)
    return res
}

pub fn hub_server_serve_n(mut srv: HubServer, max_reqs: int, timeout_ms: int) -> int {
    mut handled = 0
    while handled < max_reqs {
        let rc = hub_server_handle_one(srv, timeout_ms)
        if rc <= 0 { break }
        handled += 1
    }
    return handled
}

pub fn hub_server_serve_forever(mut srv: HubServer) -> int {
    while srv.srv_fd >= 0 {
        let rc = hub_server_handle_one(srv, 500)
        if rc == 0 {
            region {
                hub_stack_poll_all(srv.stack, srv.store)
            }
        }
    }
    return 0
}
