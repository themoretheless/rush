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
    if io_random(seed, 0, 32) != 0 {
        return HubServer {
            srv_fd: -1,
            port: 0,
            store: store,
            stack: stack,
            rbuf: u8_buf(0),
            wbuf: u8_buf(0),
            jw: jw_new(16, 4),
            tests_dir: "",
            tls_ctx: 0,
            is_tls: 0,
            tls_cert_pem: "",
            tls_fingerprint: "",
        }
    }
    let cert_pem = x509_generate_self_signed_ed25519(seed, "localhost", "Rush Hub", "localhost", "127.0.0.1", 1)
    let key_pem = pkcs8_encode_ed25519_pem(seed)
    buf_fill(seed, 0)
    return hub_server_bind_tls_pem(port, cert_pem, key_pem, store, stack)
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

fn hub_read_req(fd: int, tls: int, mut buf: u8_buf, cap: int, mut meta: i64_buf) -> int {
    mut tot = 0
    mut hdr_end = -1
    while hdr_end < 0 {
        if tot >= cap { return -1 }
        let nr = hub_conn_read(fd, tls, buf, tot, cap - tot, 2000)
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
    mut p = nl0 + 2
    while nl0 >= 0 && p < hdr_end {
        mut nl = hub_find_crlf(buf, p, hdr_end)
        if nl < 0 { nl = hdr_end }
        let col = u8_find_byte(buf, p, nl, 58)
        if col > p {
            if hub_ascii_eq_ci(buf, p, col - p, "transfer-encoding") != 0 {
                return -1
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
        let nr = hub_conn_read(fd, tls, buf, tot, bstart + cl - tot, 2000)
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
    p = _hs(b, p, "header{display:flex;align-items:center;justify-content:space-between;padding:12px 20px;border-bottom:1px solid var(--bd);background:var(--card)}")
    p = _hs(b, p, "nav,.subnav,.fbar{display:flex;gap:6px;padding:9px 20px;border-bottom:1px solid var(--bd);flex-wrap:wrap;align-items:center}")
    p = _hs(b, p, ".subnav,.fbar{padding:8px 0;margin-bottom:10px;border:0}")
    p = _hs(b, p, "button.tab,button.stab{background:transparent;color:var(--mut);border:1px solid var(--bd);padding:5px 11px;border-radius:6px;cursor:pointer;font-size:12px}")
    p = _hs(b, p, "button.tab.on,button.stab.on{background:var(--acc);color:#0d1117;border-color:var(--acc);font-weight:600}")
    p = _hs(b, p, "button.act{background:var(--card);color:var(--fg);border:1px solid var(--bd);padding:4px 9px;border-radius:5px;cursor:pointer;font-size:12px;margin-right:4px}")
    p = _hs(b, p, "button.act:hover{border-color:var(--acc)}")
    p = _hs(b, p, "input.ctl,select.ctl{background:#090c10;color:var(--fg);border:1px solid var(--bd);padding:5px 8px;border-radius:6px;font-size:12px}")
    p = _hs(b, p, "main{padding:16px 20px;max-width:1360px;margin:0 auto}")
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
    p = _hs(b, p, ".kv{display:flex;gap:8px;font-size:12px;padding:3px 0;border-bottom:1px solid rgba(48,54,61,.35)}.kv b{color:var(--mut);min-width:90px}")
    p = _hs(b, p, ".grid2{display:grid;grid-template-columns:1fr 1fr;gap:12px}@media(max-width:900px){.grid2{grid-template-columns:1fr}}")
    p = _hs(b, p, ".muted{color:var(--mut);font-size:12px}")
    p = _hs(b, p, "</style></head><body>")
    p = _hs(b, p, "<header><div><strong>Rush Hub</strong> <span class='muted'>Aspire + OTEL + Sentry + Allure + TestOps</span></div><div id='st' class='muted'>loading...</div></header>")
    p = _hs(b, p, "<nav><button class='tab on' data-tab='resources' onclick='go(this.dataset.tab,this)'>Resources &amp; Graph</button><button class='tab' data-tab='errors' onclick='go(this.dataset.tab,this)'>Errors (Sentry)</button><button class='tab' data-tab='traces' onclick='go(this.dataset.tab,this)'>Traces</button><button class='tab' data-tab='logs' onclick='go(this.dataset.tab,this)'>Logs</button><button class='tab' data-tab='metrics' onclick='go(this.dataset.tab,this)'>Metrics</button><button class='tab' data-tab='tests' onclick='go(this.dataset.tab,this)'>Tests (Allure / TestOps)</button><button class='tab' data-tab='benches' onclick='go(this.dataset.tab,this)'>Benchmarks</button></nav>")
    p = _hs(b, p, "<main><div class='cards' id='summary'></div><div id='view'></div></main><script>")
    p = _hs(b, p, "let cur='resources',tTab='overview',selRes=null,selTid=null,selIid=null,selEidx=0,openGrp={},fQ='',fSt='',fSev='',fLay='',fOwn='',fSui='',eQ='',eSt='unresolved',eLv='',eEnv='',eRel='',lastD=null,lastErr=null;")
    p = _hs(b, p, "const esc=s=>String(s??'').replace(/[&<>'\x22]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','\x22':'&quot;','\x27':'&#39;'}[c]));")
    p = _hs(b, p, "const pil=(v,t)=>{const c=v==='running'||v==='healthy'||v==='pass'||v===1?'ok':(v==='failed'||v==='unhealthy'||v==='fail'||v===2?'bad':'warn');return `<span class='pill ${c}'>${esc(t||v)}</span>`};")
    p = _hs(b, p, "const sevPil=s=>{const c=s==='blocker'||s==='critical'?'bad':(s==='minor'||s==='trivial'?'info':'warn');return `<span class='pill ${c}'>${esc(s||'normal')}</span>`};")
    p = _hs(b, p, "const fmtD=u=>u>=1e6?(u/1e6).toFixed(2)+'s':(u>=1000?(u/1000).toFixed(1)+'ms':(u||0)+'us');")
    p = _hs(b, p, "function go(t,b){cur=t;document.querySelectorAll('.tab').forEach(x=>x.classList.remove('on'));if(b)b.classList.add('on');render();}")
    p = _hs(b, p, "function goT(t){tTab=t;if(lastD)drawTests(lastD);else render();}")
    p = _hs(b, p, "function selT(id){selTid=id;if(lastD)drawTests(lastD);}")
    p = _hs(b, p, "function togG(k){openGrp[k]=openGrp[k]===false;if(lastD)drawTests(lastD);}")
    p = _hs(b, p, "async function reloadTests(){await fetch('/api/v1/tests/reload',{method:'POST'});render();}")
    p = _hs(b, p, "async function act(name,op){await fetch('/api/v1/resources/'+op+'?name='+encodeURIComponent(name),{method:'POST'});render();}")
    p = _hs(b, p, "async function inspectRes(name){selRes=name;render();}")
    p = _hs(b, p, "async function selIssue(id){selIid=id;selEidx=0;render();}")
    p = _hs(b, p, "async function setIssueSt(id,st){await fetch('/api/v1/issues/status?id='+id+'&status='+encodeURIComponent(st),{method:'POST'});render();}")
    p = _hs(b, p, "function drawErrors(ctx){const {d,dsn,det,logs,spans}=ctx;const all=d.issues||[];const opts=(arr,curv,lbl)=>`<option value=''>${lbl}</option>`+[...new Set(arr.filter(Boolean))].sort().map(x=>`<option value='${esc(x)}' ${x===curv?'selected':''}>${esc(x)}</option>`).join('');const sTot=(d.sessions_ok||0)+(d.sessions_errored||0)+(d.sessions_crashed||0);const cfr=sTot>0?(((sTot-(d.sessions_crashed||0))*100)/sTot).toFixed(1)+'%':'n/a';")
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
    p = _hs(b, p, "function drawGraph(list){if(!list.length)return '';const n=list.length,pos={};let out='<svg class=\x22g\x22 viewBox=\x220 0 880 180\x22>';list.forEach((r,i)=>{const x=80+i*(720/Math.max(n-1,1)),y=85+(i%2?26:-26);pos[r.name]={x,y};});list.forEach(r=>(r.depends_on||[]).forEach(d=>{if(pos[d]&&pos[r.name]){const a=pos[d],b=pos[r.name];out+=`<line x1='${a.x}' y1='${a.y}' x2='${b.x}' y2='${b.y}' stroke='#58a6ff' stroke-width='2' stroke-opacity='.55'/>`;}}));list.forEach(r=>{const p=pos[r.name],c=r.health==='healthy'?'#3fb950':(r.state==='running'?'#d29922':'#8b949e');out+=`<circle cx='${p.x}' cy='${p.y}' r='14' fill='#161b22' stroke='${c}' stroke-width='2.5'/><text x='${p.x}' y='${p.y+28}' text-anchor='middle' fill='#e6edf3' font-size='12'>${esc(r.name)}</text>`;});return out+'</svg>';}")
    p = _hs(b, p, "function donutSvg(ps,fl,sk){const tot=Math.max(1,ps+fl+sk),r=46,c=2*Math.PI*r,lp=ps/tot*c,lf=fl/tot*c,ls=sk/tot*c,pct=ps+fl+sk?Math.round(ps*100/tot):0;return `<svg width='120' height='120' viewBox='0 0 120 120'><circle cx='60' cy='60' r='${r}' fill='none' stroke='#30363d' stroke-width='14'/><circle cx='60' cy='60' r='${r}' fill='none' stroke='#3fb950' stroke-width='14' stroke-dasharray='${lp} ${c}' transform='rotate(-90 60 60)'/><circle cx='60' cy='60' r='${r}' fill='none' stroke='#f85149' stroke-width='14' stroke-dasharray='${lf} ${c}' stroke-dashoffset='${-lp}' transform='rotate(-90 60 60)'/><circle cx='60' cy='60' r='${r}' fill='none' stroke='#d29922' stroke-width='14' stroke-dasharray='${ls} ${c}' stroke-dashoffset='${-(lp+lf)}' transform='rotate(-90 60 60)'/><text x='60' y='65' text-anchor='middle' fill='#e6edf3' font-size='18' font-weight='700'>${pct}%</text></svg>`;}")
    p = _hs(b, p, "function calcFlaky(all){const m={};all.forEach(t=>{const k=t.suite+'::'+t.name;(m[k]||(m[k]=[])).push(t);});const out={};Object.keys(m).forEach(k=>{const a=m[k],st=new Set(a.map(x=>x.status));if(st.has('pass')&&st.has('fail'))out[k]={count:a.length,pass:a.filter(x=>x.status==='pass').length,items:a};});return out;}")
    p = _hs(b, p, "function matchT(t){if(fSt&&t.status!==fSt)return false;if(fSev&&(t.severity||'normal')!==fSev)return false;if(fLay&&t.layer!==fLay)return false;if(fOwn&&t.owner!==fOwn)return false;if(fSui&&t.suite!==fSui)return false;if(fQ){const q=fQ.toLowerCase(),hay=[t.suite,t.name,t.epic,t.feature,t.story,t.tags,t.owner,t.layer,t.message].join(' ').toLowerCase();if(!hay.includes(q))return false;}return true;}")
    p = _hs(b, p, "function buildTree(list,keyFn){const root={n:'root',c:{},t:[],p:0,f:0,s:0,d:0};list.forEach(t=>{const parts=keyFn(t);let nd=root;nd.p+=t.status==='pass'?1:0;nd.f+=t.status==='fail'?1:0;nd.s+=t.status==='skip'?1:0;nd.d+=t.duration_us||0;parts.forEach((pt,i)=>{if(i===parts.length-1){nd.t.push(t);}else{nd=nd.c[pt]||(nd.c[pt]={n:pt,c:{},t:[],p:0,f:0,s:0,d:0});nd.p+=t.status==='pass'?1:0;nd.f+=t.status==='fail'?1:0;nd.s+=t.status==='skip'?1:0;nd.d+=t.duration_us||0;}});});return root;}")
    p = _hs(b, p, "function renderTree(nd,path,flaky){let h='';Object.keys(nd.c).sort().forEach(k=>{const ch=nd.c[k],pk=path+'/'+k,op=openGrp[pk]!==false;h+=`<div class='tree-grp' data-k='${esc(pk)}' onclick=\x22togG(this.dataset.k)\x22>${op?'&#9662;':'&#9656;'} ${esc(k)} <span class='pill ok'>${ch.p}</span>${ch.f?`<span class='pill bad'>${ch.f}</span>`:''}${ch.s?`<span class='pill warn'>${ch.s}</span>`:''}<span class='muted'>${fmtD(ch.d)}</span></div>`;if(op)h+=`<div class='tree-kid'>${renderTree(ch,pk,flaky)}</div>`;});nd.t.forEach(t=>{const fl=flaky[t.suite+'::'+t.name];h+=`<div class='tree-row ${selTid===t.id?'sel':''}' onclick='selT(${t.id})'><span>${pil(t.status)}${fl?`<span class='pill flaky'>FLAKY</span>`:''}${esc(t.name.split('/').pop())}</span><span class='muted'>${sevPil(t.severity)} ${fmtD(t.duration_us)}</span></div>`;});return h;}")
    p = _hs(b, p, "function renderDetail(t,all,logs,spans,flaky){if(!t)return `<div class='panel muted'>Select a test to inspect Allure steps, params, attachments, links, correlated logs/traces and run history.</div>`;const fk=t.suite+'::'+t.name,hist=all.filter(x=>x.suite+'::'+x.name===fk),cl=logs.filter(l=>l.suite===t.suite&&l.test===t.name),cs=spans.filter(s=>s.suite===t.suite&&s.test===t.name);let h=`<div class='panel'><div style='display:flex;justify-content:space-between;align-items:center;margin-bottom:8px'><div>${pil(t.status)}${flaky[fk]?`<span class='pill flaky'>FLAKY</span>`:''}<strong>${esc(t.suite)} / ${esc(t.name)}</strong></div><span class='muted'>run #${t.run_id||1} &middot; ${fmtD(t.duration_us)}</span></div>`;")
    p = _hs(b, p, "h+=`<div class='kv'><b>Severity</b><span>${sevPil(t.severity)}</span></div><div class='kv'><b>Behavior</b><span>${esc([t.epic,t.feature,t.story].filter(Boolean).join(' / ')||'-')}</span></div><div class='kv'><b>Owner / Layer</b><span>${esc(t.owner||'-')} / ${esc(t.layer||'-')}</span></div><div class='kv'><b>Tags</b><span>${t.tags?t.tags.split(',').map(x=>`<span class='pill info'>${esc(x)}</span>`).join(''):'-'}</span></div><div class='kv'><b>Source</b><span>${esc(t.source||'live')}</span></div>`;")
    p = _hs(b, p, "if(t.message)h+=`<h4 style='margin:10px 0 4px'>Message</h4><pre>${esc(t.message)}</pre>`;")
    p = _hs(b, p, "if((t.steps||[]).length)h+=`<h4 style='margin:10px 0 4px'>Steps (${t.steps.length})</h4>`+t.steps.map((s,i)=>`<div class='step'><b>#${i+1}</b> ${esc(s)}</div>`).join('');")
    p = _hs(b, p, "if((t.params||[]).length)h+=`<h4 style='margin:10px 0 4px'>Parameters</h4>`+t.params.map(x=>`<div class='kv'><b>${esc(x.key)}</b><span>${esc(x.value)}</span></div>`).join('');")
    p = _hs(b, p, "if((t.attachments||[]).length)h+=`<h4 style='margin:10px 0 4px'>Attachments</h4>`+t.attachments.map(x=>`<div class='muted'><b>${esc(x.key)}</b></div><pre>${esc(x.value)}</pre>`).join('');")
    p = _hs(b, p, "if((t.links||[]).length)h+=`<h4 style='margin:10px 0 4px'>Links</h4>`+t.links.map(x=>`<span class='pill info'>${esc(x.kind)}: ${esc(x.target)}</span>`).join('');")
    p = _hs(b, p, "if(cl.length)h+=`<h4 style='margin:10px 0 4px'>Correlated Logs (${cl.length})</h4><pre>${cl.map(l=>esc('['+l.level+'] '+l.message)).join(String.fromCharCode(10))}</pre>`;")
    p = _hs(b, p, "if(cs.length)h+=`<h4 style='margin:10px 0 4px'>Correlated Traces (${cs.length})</h4>`+cs.map(s=>`<div class='kv'><b>${esc(s.name)}</b><span>${fmtD(Math.round((s.duration_ns||0)/1000))} &middot; ${esc(s.trace_id)}</span></div>`).join('');")
    p = _hs(b, p, "h+=`<h4 style='margin:10px 0 4px'>Run History (${hist.length})</h4>`+hist.map(x=>`<div class='kv'><b>#${x.run_id||1}</b><span>${pil(x.status)} ${fmtD(x.duration_us)} <span class='muted'>${esc(x.source||'live')}</span></span></div>`).join('')+'</div>';return h;}")
    p = _hs(b, p, "function drawTests(ctx){const {d,logs,spans}=ctx;const all=d.tests||[],lau=d.launches||[],flaky=calcFlaky(all),flt=all.filter(matchT);const sel=all.find(x=>x.id===selTid)||flt[0]||null;")
    p = _hs(b, p, "const opts=(arr,curv,lbl)=>`<option value=''>${lbl}</option>`+[...new Set(arr.filter(Boolean))].sort().map(x=>`<option value='${esc(x)}' ${x===curv?'selected':''}>${esc(x)}</option>`).join('');")
    p = _hs(b, p, "let h=`<div class='subnav'>`+[['overview','Overview'],['suites','Suites'],['behaviors','Behaviors'],['defects','Defects'],['timeline','Timeline'],['testops','TestOps']].map(([id,lb])=>`<button class='stab ${tTab===id?'on':''}' onclick=\x22goT('${id}')\x22>${lb}</button>`).join('')+`<button class='act' style='margin-left:auto' onclick='reloadTests()'>Reload .tests</button></div>`;")
    p = _hs(b, p, "h+=`<div class='fbar'><input class='ctl' style='min-width:190px' placeholder='Search suite, test, epic, tag...' value='${esc(fQ)}' oninput='fQ=this.value;drawTests(lastD)'><select class='ctl' onchange='fSt=this.value;drawTests(lastD)'><option value=''>All Status</option><option value='pass' ${fSt==='pass'?'selected':''}>pass</option><option value='fail' ${fSt==='fail'?'selected':''}>fail</option><option value='skip' ${fSt==='skip'?'selected':''}>skip</option></select><select class='ctl' onchange='fSev=this.value;drawTests(lastD)'>${opts(all.map(x=>x.severity||'normal'),fSev,'All Severity')}</select><select class='ctl' onchange='fLay=this.value;drawTests(lastD)'>${opts(all.map(x=>x.layer),fLay,'All Layer')}</select><select class='ctl' onchange='fOwn=this.value;drawTests(lastD)'>${opts(all.map(x=>x.owner),fOwn,'All Owner')}</select><select class='ctl' onchange='fSui=this.value;drawTests(lastD)'>${opts(all.map(x=>x.suite),fSui,'All Suite')}</select></div>`;")
    p = _hs(b, p, "const ps=flt.filter(x=>x.status==='pass').length,fl=flt.filter(x=>x.status==='fail').length,sk=flt.filter(x=>x.status==='skip').length,totD=flt.reduce((a,x)=>a+(x.duration_us||0),0);")
    p = _hs(b, p, "if(tTab==='overview'){const defs={};flt.filter(x=>x.status==='fail').forEach(x=>{const k=x.message||'(no message)';defs[k]=(defs[k]||0)+1;});const own={},lay={};flt.forEach(x=>{const o=x.owner||'(none)',l=x.layer||'(none)';own[o]=(own[o]||0)+1;lay[l]=(lay[l]||0)+1;});h+=`<div class='cards'><div class='card'><div class='k'>Total</div><div class='v'>${flt.length}</div></div><div class='card'><div class='k'>Passed</div><div class='v' style='color:var(--ok)'>${ps}</div></div><div class='card'><div class='k'>Failed</div><div class='v' style='color:var(--bad)'>${fl}</div></div><div class='card'><div class='k'>Skipped</div><div class='v' style='color:var(--warn)'>${sk}</div></div><div class='card'><div class='k'>Flaky</div><div class='v' style='color:var(--purp)'>${Object.keys(flaky).length}</div></div><div class='card'><div class='k'>Launches</div><div class='v'>${lau.length}</div></div><div class='card'><div class='k'>Duration</div><div class='v'>${fmtD(totD)}</div></div></div>`;")
    p = _hs(b, p, "h+=`<div class='grid2'><div class='panel' style='display:flex;gap:18px;align-items:center'>${donutSvg(ps,fl,sk)}<div><h3 style='margin:0 0 6px'>Pass Rate</h3><div class='muted'>Passed: ${ps} &middot; Failed: ${fl} &middot; Skipped: ${sk}</div><div class='muted' style='margin-top:6px'>Owners: ${Object.entries(own).map(([k,v])=>esc(k)+' ('+v+')').join(', ')||'-'}</div><div class='muted'>Layers: ${Object.entries(lay).map(([k,v])=>esc(k)+' ('+v+')').join(', ')||'-'}</div></div></div><div class='panel'><h3 style='margin:0 0 8px'>Top Defects</h3>`+(Object.entries(defs).sort((a,b)=>b[1]-a[1]).slice(0,5).map(([m,c])=>`<div class='kv'><b>${c}x</b><span>${esc(m)}</span></div>`).join('')||`<div class='muted'>No failures.</div>`)+'</div></div>';}")
    p = _hs(b, p, "else if(tTab==='suites'){const tr=buildTree(flt,t=>[t.suite||'suite',...t.name.split('/')]);h+=`<div class='split'><div class='panel'>${renderTree(tr,'S',flaky)||`<div class='muted'>No tests match filter.</div>`}</div>${renderDetail(sel,all,logs,spans,flaky)}</div>`;}")
    p = _hs(b, p, "else if(tTab==='behaviors'){const tr=buildTree(flt,t=>[t.epic||'(no epic)',t.feature||'(no feature)',t.story||'(no story)',t.name]);h+=`<div class='split'><div class='panel'>${renderTree(tr,'B',flaky)||`<div class='muted'>No tests match filter.</div>`}</div>${renderDetail(sel,all,logs,spans,flaky)}</div>`;}")
    p = _hs(b, p, "else if(tTab==='defects'){const grps={};flt.filter(x=>x.status==='fail').forEach(t=>{const k=t.message||'(no message)';(grps[k]||(grps[k]=[])).push(t);});let lh=Object.entries(grps).sort((a,b)=>b[1].length-a[1].length).map(([m,ts])=>`<div class='panel' style='margin-bottom:8px'><div><span class='pill bad'>${ts.length}</span><strong>${esc(m)}</strong></div>${ts.map(t=>`<div class='tree-row' onclick='selT(${t.id})'><span>${esc(t.suite)} / ${esc(t.name)}</span><span class='muted'>${fmtD(t.duration_us)}</span></div>`).join('')}</div>`).join('')||`<div class='panel muted'>No defects.</div>`;h+=`<div class='split'><div>${lh}</div>${renderDetail(sel,all,logs,spans,flaky)}</div>`;}")
    p = _hs(b, p, "else if(tTab==='timeline'){const mx=Math.max(1,...flt.map(x=>x.duration_us||1));let th='<table><thead><tr><th>Suite / Test</th><th>Status</th><th>Duration</th><th>Bar</th></tr></thead><tbody>'+flt.map(t=>{const w=Math.max(4,Math.round((t.duration_us||1)*220/mx)),bc=t.status==='fail'?'var(--bad)':(t.status==='skip'?'var(--warn)':'var(--ok)');return `<tr style='cursor:pointer' onclick='selT(${t.id})'><td>${esc(t.suite)} / ${esc(t.name)}</td><td>${pil(t.status)}</td><td>${fmtD(t.duration_us)}</td><td><div class='bar' style='width:${w}px;background:${bc}'></div></td></tr>`;}).join('')+'</tbody></table>';h+=th;}")
    p = _hs(b, p, "else if(tTab==='testops'){const lh='<table><thead><tr><th>Launch</th><th>Suite</th><th>Pass</th><th>Fail</th><th>Skip</th><th>Duration</th><th>Jobs</th><th>Source</th><th>Filter</th></tr></thead><tbody>'+lau.slice().reverse().map(l=>`<tr><td>#${l.id}</td><td>${esc(l.suite)}</td><td>${l.passed}</td><td>${l.failed}</td><td>${l.skipped}</td><td>${fmtD(l.duration_us)}</td><td>${l.jobs||'-'}</td><td>${esc(l.source)}</td><td>${esc(l.filter||'-')}</td></tr>`).join('')+'</tbody></table>';const fkh='<table><thead><tr><th>Flaky Test</th><th>Runs</th><th>Pass Rate</th></tr></thead><tbody>'+Object.entries(flaky).map(([k,v])=>`<tr><td>${esc(k)}</td><td>${v.count}</td><td>${Math.round(v.pass*100/v.count)}%</td></tr>`).join('')+'</tbody></table>';const mat={};flt.forEach(t=>{const k=(t.owner||'(none)')+' / '+(t.layer||'(none)');const r=mat[k]||(mat[k]={p:0,f:0,s:0});r[t.status==='pass'?'p':(t.status==='fail'?'f':'s')]++;});const mh='<table><thead><tr><th>Owner / Layer</th><th>Pass</th><th>Fail</th><th>Skip</th></tr></thead><tbody>'+Object.entries(mat).map(([k,v])=>`<tr><td>${esc(k)}</td><td>${v.p}</td><td>${v.f}</td><td>${v.s}</td></tr>`).join('')+'</tbody></table>';h+=`<h3>Launches</h3>${lh}<div class='grid2'><div><h3>Flaky Tests</h3>${fkh}</div><div><h3>Owners &amp; Layers</h3>${mh}</div></div>`;}")
    p = _hs(b, p, "document.getElementById('view').innerHTML=h;}")
    p = _hs(b, p, "async function render(){const st=await (await fetch('/api/v1/status')).json();document.getElementById('st').textContent='port '+st.port+' | uptime '+Math.floor((st.uptime_ms||0)/1000)+'s';")
    p = _hs(b, p, "document.getElementById('summary').innerHTML=[['Resources',st.resources_running+'/'+st.resources_total],['Issues',(st.issues_unresolved||0)+' open / '+(st.issues||0)],['Spans',st.spans],['Logs',st.logs],['Metrics',st.metrics],['Tests',st.tests_passed+' pass / '+st.tests_failed+' fail'],['Benches',st.benches]].map(x=>`<div class='card'><div class='k'>${x[0]}</div><div class='v'>${esc(x[1])}</div></div>`).join('');")
    p = _hs(b, p, "const v=document.getElementById('view');")
    p = _hs(b, p, "if(cur==='resources'){const d=await (await fetch('/api/v1/resources')).json();const ls=d.resources||[];let h=drawGraph(ls)+'<table><thead><tr><th>Name</th><th>State</th><th>Health</th><th>Endpoint</th><th>PID</th><th>Actions</th></tr></thead><tbody>';ls.forEach(r=>{h+=`<tr><td><strong>${esc(r.name)}</strong></td><td>${pil(r.state)}</td><td>${pil(r.health)}</td><td>${esc(r.endpoint||'-')}</td><td>${r.pid||'-'}</td><td><button class='act' data-n='${esc(r.name)}' onclick=\x22act(this.dataset.n,'start')\x22>Start</button><button class='act' data-n='${esc(r.name)}' onclick=\x22act(this.dataset.n,'stop')\x22>Stop</button><button class='act' data-n='${esc(r.name)}' onclick=\x22act(this.dataset.n,'restart')\x22>Restart</button><button class='act' data-n='${esc(r.name)}' onclick=\x22inspectRes(this.dataset.n)\x22>Console &amp; Env</button></td></tr>`;});h+='</tbody></table>';if(selRes){const lg=await (await fetch('/api/v1/resources/logs?name='+encodeURIComponent(selRes))).json();const rr=ls.find(x=>x.name===selRes);h+=`<h3 style='margin-top:16px'>Console: ${esc(selRes)}</h3><pre>${esc(lg.output||'(empty)')}</pre>`;if(rr)h+='<h3>Masked Env</h3><pre>'+esc(JSON.stringify(rr.masked_env,null,2))+'</pre>';}v.innerHTML=h;}")
    p = _hs(b, p, "else if(cur==='errors'){const [d,dsn,lg,tr]=await Promise.all([fetch('/api/v1/issues').then(r=>r.json()),fetch('/api/v1/sentry/dsn').then(r=>r.json()),fetch('/api/v1/logs').then(r=>r.json()),fetch('/api/v1/traces').then(r=>r.json())]);if(!selIid&&(d.issues||[]).length)selIid=d.issues[0].id;let det=null;if(selIid){const dr=await fetch('/api/v1/issues/detail?id='+selIid);if(dr.ok)det=await dr.json();}lastErr={d,dsn,det,logs:lg.logs||[],spans:tr.spans||[]};drawErrors(lastErr);}")
    p = _hs(b, p, "else if(cur==='traces'){const d=await (await fetch('/api/v1/traces')).json();const sp=d.spans||[];const mx=Math.max(1,...sp.map(x=>x.duration_ns||1));let h='<table><thead><tr><th>Operation</th><th>Trace</th><th>Span</th><th>Parent</th><th>Duration</th><th>Status</th></tr></thead><tbody>';sp.forEach(s=>{const w=Math.max(4,Math.round(((s.duration_ns||1)/mx)*140));h+=`<tr><td>${esc(s.name)}${s.error_message?`<div class='muted'>${esc(s.error_message)}</div>`:''}${s.stacktrace?`<pre>${esc(s.stacktrace)}</pre>`:''}</td><td><code>${esc(s.trace_id)}</code></td><td><code>${esc(s.span_id)}</code></td><td><code>${esc(s.parent_span_id||'-')}</code></td><td><div class='bar' style='width:${w}px'></div> ${Math.round((s.duration_ns||0)/1000)} us</td><td>${pil(s.status,s.status===1?'OK':'ERR')}</td></tr>`;});v.innerHTML=h+'</tbody></table>';}")
    p = _hs(b, p, "else if(cur==='logs'){const d=await (await fetch('/api/v1/logs')).json();let h='<table><thead><tr><th>Suite</th><th>Test</th><th>Level</th><th>Trace</th><th>Message</th></tr></thead><tbody>';(d.logs||[]).forEach(l=>{h+='<tr><td>'+esc(l.suite)+'</td><td>'+esc(l.test)+'</td><td>'+pil(l.level==='ERROR'||l.level==='FATAL'?'fail':'pass',l.level)+'</td><td><code>'+esc(l.trace_id||'-')+'</code></td><td>'+esc(l.message)+(l.stacktrace?'<pre>'+esc(l.stacktrace)+'</pre>':'')+'</td></tr>';});v.innerHTML=h+'</tbody></table>';}")
    p = _hs(b, p, "else if(cur==='metrics'){const d=await (await fetch('/api/v1/metrics')).json();let h='<table><thead><tr><th>Suite</th><th>Metric</th><th>Value</th><th>Unit</th></tr></thead><tbody>';(d.metrics||[]).forEach(m=>{h+='<tr><td>'+esc(m.suite)+'</td><td>'+esc(m.name)+'</td><td>'+esc(m.value)+'</td><td>'+esc(m.unit)+'</td></tr>';});v.innerHTML=h+'</tbody></table>';}")
    p = _hs(b, p, "else if(cur==='tests'){const [d,lg,tr]=await Promise.all([fetch('/api/v1/tests').then(r=>r.json()),fetch('/api/v1/logs').then(r=>r.json()),fetch('/api/v1/traces').then(r=>r.json())]);lastD={d,logs:lg.logs||[],spans:tr.spans||[]};drawTests(lastD);}")
    p = _hs(b, p, "else if(cur==='benches'){const d=await (await fetch('/api/v1/benches')).json();let h='<table><thead><tr><th>Suite</th><th>Benchmark</th><th>Median ns</th><th>Ops/s</th><th>Alloc B</th></tr></thead><tbody>';(d.benches||[]).forEach(x=>{h+='<tr><td>'+esc(x.suite)+'</td><td>'+esc(x.name)+'</td><td>'+esc(x.median_ns)+'</td><td>'+esc(x.ops_per_sec)+'</td><td>'+esc(x.alloc_bytes)+'</td></tr>';});v.innerHTML=h+'</tbody></table>';}}")
    p = _hs(b, p, "render();setInterval(render,2500);</script></body></html>")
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
        mut meta = i64_buf(8)
        let tot = hub_read_req(c, tls, srv.rbuf, 65536, meta)
        if tot <= 0 {
            res = -1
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
                    let hlen = hub_emit_dashboard_html(srv.wbuf)
                    hub_send_http(c, tls, "200 OK", "text/html; charset=utf-8", srv.wbuf, hlen)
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
