// Comprehensive live-loopback tests for http (must run with --io --threads 4).
// Returns 0 on success, non-zero unique error code on failure.

fn tst_write_crlf(mut b: u8_buf, p: int) -> int {
    b[p] = 13; b[p + 1] = 10
    return p + 2
}

fn tst_send_all(fd: int, b: u8_buf, off: int, n: int) -> int {
    mut s = 0
    while s < n {
        let wn = io_net_write(fd, b, off + s, n - s, 3000)
        if wn <= 0 { return -1 }
        s += wn
    }
    return s
}

// Reads one complete HTTP/1.1 request (headers + optional Content-Length body) from fd.
// Returns total bytes read, 0 on clean EOF, or < 0 on error.
// Writes meta_out[0] = hdr_end, meta_out[1] = body_len.
fn tst_read_one_req(fd: int, mut buf: u8_buf, cap: int, mut meta_out: i64_buf) -> int {
    mut tot = 0
    mut hdr_end = -1
    while hdr_end < 0 {
        if tot >= cap { return -1 }
        let nr = io_net_read(fd, buf, tot, cap - tot, 3000)
        if nr < 0 { return -1 }
        if nr == 0 {
            if tot == 0 { return 0 }
            return -1
        }
        mut sf = tot - 3
        if sf < 0 { sf = 0 }
        tot += nr
        hdr_end = http_find_crlfcrlf(buf, sf, tot)
    }
    // Find Content-Length if any
    mut cl = 0
    let first_nl = http_find_crlf(buf, 0, hdr_end)
    mut p = first_nl + 2
    mut tmp = u8_buf(64)
    while first_nl >= 0 && p < hdr_end {
        mut nl = http_find_crlf(buf, p, hdr_end)
        if nl < 0 { nl = hdr_end }
        let col = u8_find_byte(buf, p, nl, 58)
        if col > p {
            if http_ascii_eq_ci_buf(buf, p, col - p, tmp, "content-length") != 0 {
                mut v0 = col + 1
                while v0 < nl && buf[v0] == 32 { v0 += 1 }
                let parsed = http_parse_uint(buf, v0, nl - v0)
                if parsed >= 0 { cl = parsed }
            }
        }
        p = nl + 2
    }
    let bstart = hdr_end + 4
    while tot < bstart + cl {
        let nr = io_net_read(fd, buf, tot, cap - tot, 3000)
        if nr <= 0 { return -1 }
        tot += nr
    }
    meta_out[0] = hdr_end
    meta_out[1] = cl
    return tot
}

// Generic keep-alive echo/counter connection handler
fn srv_ka_conn(fd: int, m_cnt: Mutex<i64_buf>) -> int {
    m_cnt.lock(c => { c[3] = c[3] + 1; 0 })
    mut rbuf = u8_buf(4096)
    mut wbuf = u8_buf(512)
    mut meta = i64_buf(4)
    mut b = u8_buf(64)
    mut handled = 0
    while 1 {
        let rn = tst_read_one_req(fd, rbuf, 4096, meta)
        if rn <= 0 { break }
        handled += 1
        let req_id = m_cnt.lock(c => { let v = c[0]; c[0] = v + 1; v })
        let blen = u8_write_int(b, 0, req_id + 100)

        mut p = u8_write_str(wbuf, 0, "HTTP/1.1 200 OK")
        p = tst_write_crlf(wbuf, p)
        p += u8_write_str(wbuf, p, "Connection: keep-alive")
        p = tst_write_crlf(wbuf, p)
        p += u8_write_str(wbuf, p, "Content-Length: ")
        p += u8_write_int(wbuf, p, blen)
        p = tst_write_crlf(wbuf, p)
        p = tst_write_crlf(wbuf, p)
        buf_copy(wbuf, p, b, 0, blen)
        p += blen
        if tst_send_all(fd, wbuf, 0, p) < 0 { break }
    }
    io_close(fd)
    m_cnt.lock(c => { c[3] = c[3] - 1; 0 })
    return handled
}

fn srv_accept_n_ka(srv: int, n_accepts: int, m_cnt: Mutex<i64_buf>) -> int {
    mut i = 0
    while i < n_accepts {
        let c = io_net_accept(srv, 5000)
        if c < 0 { return -1 }
        m_cnt.lock(cnt => { cnt[1] = cnt[1] + 1; 0 })
        let h = spawn srv_ka_conn(c, m_cnt)
        let _r = await h
        i += 1
    }
    return 0
}

fn test_keep_alive_reuse() -> int {
    let srv = io_listen("127.0.0.1", 0, 16)
    if srv < 0 { return 101 }
    let port = io_socket(srv, 1)

    mut raw_cnt = i64_buf(4) // [0]=reqs, [1]=accepts, [2]=stop, [3]=active
    let m_cnt = mutex(raw_cnt)
    let sa = spawn srv_accept_n_ka(srv, 1, m_cnt)

    mut fac = http_factory_new(16, 16)
    let cli = http_factory_create_client(fac, http_config_default("127.0.0.1", port))
    mut ex = http_exchange_new(4096, 8192, 32)

    mut i = 0
    while i < 50 {
        let rc = http_client_get(cli, "/ping", ex)
        if rc != 0 || http_resp_status(ex) != 200 { io_close(srv); return 102 }
        if i > 0 && http_resp_was_reused(ex) != 1 { io_close(srv); return 103 }
        i += 1
    }

    mut st = i64_buf(16)
    http_factory_stats(fac, st)
    // st[0]=reqs(50), st[1]=dials(1), st[2]=reuses(49)
    if st[0] != 50 || st[1] != 1 || st[2] != 49 { io_close(srv); return 104 }

    http_factory_close(fac)
    let _sa = await sa
    io_close(srv)
    let r_tot = m_cnt.lock(c => c[0])
    let a_tot = m_cnt.lock(c => c[1])
    if r_tot != 50 || a_tot != 1 { return 105 }
    return 0
}

// Server handling: (1) chunked GET split across writes, (2) POST body echo + custom header, (3) 204 DELETE
fn srv_proto_conn(fd: int) -> int {
    mut rbuf = u8_buf(4096)
    mut wbuf = u8_buf(512)
    mut meta = i64_buf(4)

    // Req 1: Transfer-Encoding: chunked in 2 fragments!
    if tst_read_one_req(fd, rbuf, 4096, meta) <= 0 { io_close(fd); return -1 }
    mut p = u8_write_str(wbuf, 0, "HTTP/1.1 200 OK")
    p = tst_write_crlf(wbuf, p)
    p += u8_write_str(wbuf, p, "Transfer-Encoding: chunked")
    p = tst_write_crlf(wbuf, p)
    p += u8_write_str(wbuf, p, "X-Request-Id: abc-123")
    p = tst_write_crlf(wbuf, p)
    p = tst_write_crlf(wbuf, p)
    // Chunk 1: "hello " (6 = 0x6)
    p += u8_write_str(wbuf, p, "6;ext=1")
    p = tst_write_crlf(wbuf, p)
    p += u8_write_str(wbuf, p, "hello ")
    p = tst_write_crlf(wbuf, p)
    if tst_send_all(fd, wbuf, 0, p) < 0 { io_close(fd); return -2 }

    io_sleep(5)
    mut p2 = u8_write_str(wbuf, 0, "5")
    p2 = tst_write_crlf(wbuf, p2)
    p2 += u8_write_str(wbuf, p2, "world")
    p2 = tst_write_crlf(wbuf, p2)
    p2 += u8_write_str(wbuf, p2, "0")
    p2 = tst_write_crlf(wbuf, p2)
    p2 = tst_write_crlf(wbuf, p2)
    if tst_send_all(fd, wbuf, 0, p2) < 0 { io_close(fd); return -3 }

    // Req 2: POST echo body len
    if tst_read_one_req(fd, rbuf, 4096, meta) <= 0 { io_close(fd); return -4 }
    let cl = meta[1]
    mut b = u8_buf(32)
    let bl = u8_write_int(b, 0, cl)
    p = u8_write_str(wbuf, 0, "HTTP/1.1 201 Created")
    p = tst_write_crlf(wbuf, p)
    p += u8_write_str(wbuf, p, "Content-Length: ")
    p += u8_write_int(wbuf, p, bl)
    p = tst_write_crlf(wbuf, p)
    p = tst_write_crlf(wbuf, p)
    buf_copy(wbuf, p, b, 0, bl)
    p += bl
    if tst_send_all(fd, wbuf, 0, p) < 0 { io_close(fd); return -5 }

    // Req 3: 204 No Content
    if tst_read_one_req(fd, rbuf, 4096, meta) <= 0 { io_close(fd); return -6 }
    p = u8_write_str(wbuf, 0, "HTTP/1.1 204 No Content")
    p = tst_write_crlf(wbuf, p)
    p = tst_write_crlf(wbuf, p)
    if tst_send_all(fd, wbuf, 0, p) < 0 { io_close(fd); return -7 }

    io_close(fd)
    return 0
}

fn srv_accept_one_proto(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    return srv_proto_conn(c)
}

fn test_chunked_headers_post_204() -> int {
    let srv = io_listen("127.0.0.1", 0, 16)
    if srv < 0 { return 201 }
    let port = io_socket(srv, 1)
    let stask = spawn srv_accept_one_proto(srv)

    mut fac = http_factory_new(8, 8)
    let cli = http_factory_create_client(fac, http_config_default("127.0.0.1", port))
    mut ex = http_exchange_new(4096, 8192, 32)
    http_req_add_header(ex, "X-Trace", "trace-99")

    // 1. Chunked GET
    if http_client_get(cli, "/chunked", ex) != 0 { return 202 }
    if http_resp_status(ex) != 200 { return 203 }
    if http_resp_body_eq(ex, "hello world") == 0 { return 204 }
    let hidx = http_resp_header_find(ex, "x-request-id")
    if hidx < 0 || http_resp_header_val_eq(ex, hidx, "abc-123") == 0 { return 205 }

    // 2. POST JSON bytes on SAME keep-alive connection
    mut payload = u8_buf(32)
    payload[0] = 123; payload[1] = 34
    mut plen = 2 + u8_write_str(payload, 2, "hello")
    payload[plen] = 34; plen += 1
    plen += u8_write_str(payload, plen, ":12345}")
    if http_client_post_bytes(cli, "/post", "application/json", payload, 0, plen, ex) != 0 { return 206 }
    if http_resp_status(ex) != 201 || http_resp_was_reused(ex) != 1 { return 207 }
    if http_resp_body_eq(ex, "15") == 0 { return 208 }

    // 3. 204 No Content DELETE on SAME keep-alive connection
    if http_client_delete(cli, "/item/1", ex) != 0 { return 209 }
    if http_resp_status(ex) != 204 || http_resp_body_len(ex) != 0 || http_resp_was_reused(ex) != 1 { return 210 }

    http_factory_close(fac)
    if (await stask) != 0 { return 211 }
    io_close(srv)
    return 0
}

fn srv_accept_sequential_2(srv: int) -> int {
    mut raw = i64_buf(4)
    let m_cnt = mutex(raw)
    let c1 = io_net_accept(srv, 5000)
    if c1 < 0 { return -1 }
    let h1 = spawn srv_ka_conn(c1, m_cnt)
    let c2 = io_net_accept(srv, 5000)
    if c2 < 0 { return -2 }
    let h2 = spawn srv_ka_conn(c2, m_cnt)
    let _w1 = await h1
    let _w2 = await h2
    return 0
}

fn test_lifetime_and_idle_eviction() -> int {
    // Part A: PooledConnectionLifetime (DNS refresh rotation)
    let srv = io_listen("127.0.0.1", 0, 16)
    if srv < 0 { return 301 }
    let port = io_socket(srv, 1)
    let st1 = spawn srv_accept_sequential_2(srv)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_default("127.0.0.1", port)
    cfg.conn_lifetime_ms = 30
    cfg.conn_idle_timeout_ms = 5000
    let cli = http_factory_create_client(fac, cfg)
    mut ex = http_exchange_new(2048, 4096, 16)

    if http_client_get(cli, "/a", ex) != 0 || http_resp_status(ex) != 200 { return 302 }
    io_sleep(45)
    if http_client_get(cli, "/b", ex) != 0 || http_resp_status(ex) != 200 { return 303 }
    if http_resp_was_reused(ex) != 0 { return 304 }

    mut stats = i64_buf(16)
    http_factory_stats(fac, stats)
    // stats[1]=dials(2), stats[3]=evict_lifetime(>=1)
    if stats[1] != 2 || stats[3] < 1 { return 305 }
    http_factory_close(fac)
    if (await st1) != 0 { return 306 }
    io_close(srv)

    // Part B: PooledConnectionIdleTimeout + explicit reaper
    let srv2 = io_listen("127.0.0.1", 0, 16)
    if srv2 < 0 { return 307 }
    let port2 = io_socket(srv2, 1)
    let st2 = spawn srv_accept_sequential_2(srv2)

    mut fac2 = http_factory_new(8, 8)
    mut cfg2 = http_config_default("127.0.0.1", port2)
    cfg2.conn_lifetime_ms = 60000
    cfg2.conn_idle_timeout_ms = 30
    let cli2 = http_factory_create_client(fac2, cfg2)

    if http_client_get(cli2, "/c", ex) != 0 || http_resp_status(ex) != 200 { return 308 }
    io_sleep(45)
    if http_client_get(cli2, "/d", ex) != 0 || http_resp_status(ex) != 200 { return 309 }
    http_factory_stats(fac2, stats)
    if stats[1] != 2 || stats[4] < 1 { return 310 }

    http_factory_close(fac2)
    if (await st2) != 0 { return 311 }
    io_close(srv2)
    return 0
}

fn srv_stale_then_good(srv: int) -> int {
    mut rbuf = u8_buf(2048)
    mut wbuf = u8_buf(256)
    mut meta = i64_buf(4)

    // Conn 1: promise keep-alive, send 1 response, wait until client pools it, then CLOSE behind client's back!
    let c1 = io_net_accept(srv, 5000)
    if c1 < 0 { return -1 }
    if tst_read_one_req(c1, rbuf, 2048, meta) <= 0 { io_close(c1); return -2 }
    mut p = u8_write_str(wbuf, 0, "HTTP/1.1 200 OK")
    p = tst_write_crlf(wbuf, p)
    p += u8_write_str(wbuf, p, "Connection: keep-alive")
    p = tst_write_crlf(wbuf, p)
    p += u8_write_str(wbuf, p, "Content-Length: 2")
    p = tst_write_crlf(wbuf, p)
    p = tst_write_crlf(wbuf, p)
    p += u8_write_str(wbuf, p, "ok")
    tst_send_all(c1, wbuf, 0, p)
    io_close(c1)

    // Conn 2: serve the stale-retry request cleanly
    let c2 = io_net_accept(srv, 5000)
    if c2 < 0 { return -3 }
    if tst_read_one_req(c2, rbuf, 2048, meta) <= 0 { io_close(c2); return -4 }
    tst_send_all(c2, wbuf, 0, p)
    io_close(c2)
    return 0
}

fn test_stale_keepalive_retry() -> int {
    let srv = io_listen("127.0.0.1", 0, 16)
    if srv < 0 { return 401 }
    let port = io_socket(srv, 1)
    let st = spawn srv_stale_then_good(srv)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_default("127.0.0.1", port)
    cfg.max_retries = 0 // Verify stale keep-alive retry succeeds EVEN with max_retries == 0!
    let cli = http_factory_create_client(fac, cfg)
    mut ex = http_exchange_new(2048, 4096, 16)

    if http_client_get(cli, "/1", ex) != 0 || http_resp_body_eq(ex, "ok") == 0 { return 402 }
    io_sleep(15)
    if http_client_get(cli, "/2", ex) != 0 || http_resp_body_eq(ex, "ok") == 0 { return 403 }

    mut stats = i64_buf(16)
    http_factory_stats(fac, stats)
    // stats[1]=dials(2), stats[5]=evict_dead or stats[6]=stale_retries (>= 1 either way!)
    if stats[1] != 2 || (stats[5] + stats[6]) < 1 { return 404 }

    http_factory_close(fac)
    if (await st) != 0 { return 405 }
    io_close(srv)
    return 0
}

// Answers one request, takes the next one and hangs up on it. Returns how many
// connections came after that.
fn srv_drop_second(srv: int) -> int {
    mut rbuf = u8_buf(2048)
    mut meta = i64_buf(4)
    let c1 = io_net_accept(srv, 5000)
    if c1 < 0 { return -1 }
    if tst_read_one_req(c1, rbuf, 2048, meta) <= 0 { io_close(c1); return -2 }
    if tst_send_simple_resp(c1, "HTTP/1.1 200 OK", "", "ok") < 0 { io_close(c1); return -3 }
    if tst_read_one_req(c1, rbuf, 2048, meta) <= 0 { io_close(c1); return -4 }
    io_close(c1)
    let c2 = io_net_accept(srv, 300)
    if c2 < 0 { return 0 }
    io_close(c2)
    return 1
}

fn test_stale_post_is_not_repeated() -> int {
    let srv = io_listen("127.0.0.1", 0, 16)
    if srv < 0 { return 411 }
    let st = spawn srv_drop_second(srv)
    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_default("127.0.0.1", io_socket(srv, 1))
    cfg.max_retries = 0
    let cli = http_factory_create_client(fac, cfg)
    mut ex = http_exchange_new(2048, 4096, 16)
    if http_client_get(cli, "/1", ex) != 0 { return 412 }
    let body = u8_buf(4)
    if http_client_send(cli, http_method_post(), "/pay", "text/plain", body, 0, 4, ex) == 0 { return 413 }
    http_factory_close(fac)
    let extra = await st
    io_close(srv)
    if extra != 0 { return 414 }
    return 0
}

fn late_get(c: HttpClient) -> int {
    io_sleep(100)
    mut ex = http_exchange_new(2048, 4096, 16)
    return http_client_get(c, "/q", ex)
}

// The only connection is busy for longer than the whole request may take
fn test_total_timeout_while_waiting_for_a_connection() -> int {
    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 421 }
    mut stop = mutex(i64_buf(1))
    let sv = spawn srv_delay_accept(srv, 700, stop)
    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_default("127.0.0.1", io_socket(srv, 1))
    cfg.max_retries = 0
    cfg.max_conns_per_server = 1
    cfg.connect_timeout_ms = 3000
    let slow = http_factory_create_client(fac, cfg)
    // The same client with less time: connections are counted per client
    mut short = http_config_default("127.0.0.1", io_socket(srv, 1))
    short.max_retries = 0
    short.max_conns_per_server = 1
    short.connect_timeout_ms = 3000
    short.total_timeout_ms = 120
    mut hurried = http_factory_create_client(fac, short)
    hurried.client_id = slow.client_id
    let late = spawn late_get(hurried)
    mut ex = http_exchange_new(2048, 4096, 16)
    let done = http_client_get(slow, "/slow", ex)
    let rc = await late
    stop.lock(s => { s[0] = 1; 0 })
    http_factory_close(fac)
    let _sv = await sv
    io_close(srv)
    if done != 0 { return 422 }
    if rc != http_err_timeout() { return 423 }
    return 0
}

fn srv_503_sequence(srv: int, fail_count: int) -> int {
    mut rbuf = u8_buf(2048)
    mut wbuf = u8_buf(256)
    mut meta = i64_buf(4)
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    mut i = 0
    while 1 {
        if tst_read_one_req(c, rbuf, 2048, meta) <= 0 { break }
        mut p = 0
        if i < fail_count {
            p = u8_write_str(wbuf, 0, "HTTP/1.1 503 Unavailable")
            p = tst_write_crlf(wbuf, p)
            p += u8_write_str(wbuf, p, "Content-Length: 4")
            p = tst_write_crlf(wbuf, p)
            p = tst_write_crlf(wbuf, p)
            p += u8_write_str(wbuf, p, "busy")
        } else {
            p = u8_write_str(wbuf, 0, "HTTP/1.1 200 OK")
            p = tst_write_crlf(wbuf, p)
            p += u8_write_str(wbuf, p, "Content-Length: 2")
            p = tst_write_crlf(wbuf, p)
            p = tst_write_crlf(wbuf, p)
            p += u8_write_str(wbuf, p, "ok")
        }
        tst_send_all(c, wbuf, 0, p)
        i += 1
    }
    io_close(c)
    return 0
}

fn test_retries_and_circuit_breaker() -> int {
    // Part A: 503 x 2 -> 200 OK via backoff retries
    let srv = io_listen("127.0.0.1", 0, 16)
    if srv < 0 { return 501 }
    let port = io_socket(srv, 1)
    let s1 = spawn srv_503_sequence(srv, 2)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_default("127.0.0.1", port)
    cfg.max_retries = 3
    cfg.retry_base_ms = 5
    let cli = http_factory_create_client(fac, cfg)
    mut ex = http_exchange_new(2048, 4096, 16)

    if http_client_get(cli, "/retry", ex) != 0 { return 502 }
    if http_resp_status(ex) != 200 || http_resp_attempts(ex) != 3 || http_resp_body_eq(ex, "ok") == 0 { return 503 }

    mut stats = i64_buf(16)
    http_factory_stats(fac, stats)
    if stats[7] != 2 { return 504 }
    http_factory_close(fac)
    let _w1 = await s1
    io_close(srv)

    // Part B: Circuit Breaker Closed -> Open -> Half-Open -> Closed
    let srv2 = io_listen("127.0.0.1", 0, 16)
    if srv2 < 0 { return 505 }
    let port2 = io_socket(srv2, 1)
    let s2 = spawn srv_503_sequence(srv2, 2)

    mut fac2 = http_factory_new(8, 8)
    mut cfg2 = http_config_default("127.0.0.1", port2)
    cfg2.max_retries = 0
    cfg2.cb_failure_threshold = 2
    cfg2.cb_break_ms = 40
    let cli2 = http_factory_create_client(fac2, cfg2)

    // 2 failures trip circuit open
    let _r1 = http_client_get(cli2, "/cb", ex)
    if http_resp_status(ex) != 503 { return 506 }
    let _r2 = http_client_get(cli2, "/cb", ex)
    if http_resp_status(ex) != 503 { return 507 }

    // 3rd call must be rejected immediately by Circuit Breaker without hitting server
    if http_client_get(cli2, "/cb", ex) != http_err_circuit_open() { return 508 }

    // Wait past cb_break_ms -> Half-Open probe succeeds (200) -> Closed!
    io_sleep(55)
    if http_client_get(cli2, "/cb", ex) != 0 || http_resp_status(ex) != 200 { return 509 }
    http_factory_stats(fac2, stats)
    if stats[8] != 1 { return 510 }

    http_factory_close(fac2)
    let _w2 = await s2
    io_close(srv2)
    return 0
}

fn conc_worker(cli: HttpClient, reqs: int) -> int {
    mut ex = http_exchange_new(2048, 4096, 16)
    mut i = 0
    while i < reqs {
        let rc = http_client_get(cli, "/fast", ex)
        if rc != 0 || http_resp_status(ex) != 200 { return -1 }
        i += 1
    }
    return reqs
}

fn srv_accept_until_stop(srv: int, m_cnt: Mutex<i64_buf>) -> int {
    mut empty_polls = 0
    while m_cnt.lock(c => c[2]) == 0 {
        let c = io_net_accept(srv, 30)
        if c >= 0 {
            m_cnt.lock(cnt => { cnt[1] = cnt[1] + 1; 0 })
            let _h = spawn srv_ka_conn(c, m_cnt)
            empty_polls = 0
        } else {
            empty_polls += 1
            if empty_polls > 200 { break }
        }
    }
    while m_cnt.lock(c => c[3]) > 0 {
        io_sleep(2)
    }
    return 0
}

fn test_concurrent_factory_pool() -> int {
    let srv = io_listen("127.0.0.1", 0, 32)
    if srv < 0 { return 601 }
    let port = io_socket(srv, 1)
    mut raw_cnt = i64_buf(4) // [0]=reqs, [1]=accepts, [2]=stop, [3]=active
    let m_cnt = mutex(raw_cnt)

    mut fac = http_factory_new(16, 16)
    mut cfg = http_config_default("127.0.0.1", port)
    cfg.max_conns_per_server = 4
    let cli = http_factory_create_client(fac, cfg)

    let srv_t = spawn srv_accept_until_stop(srv, m_cnt)
    let w0 = spawn conc_worker(cli, 25)
    let w1 = spawn conc_worker(cli, 25)
    let w2 = spawn conc_worker(cli, 25)
    let w3 = spawn conc_worker(cli, 25)

    let tot = (await w0) + (await w1) + (await w2) + (await w3)
    http_factory_close(fac)
    m_cnt.lock(c => { c[2] = 1; 0 })
    let _sw = await srv_t
    io_close(srv)

    if tot != 100 { return 602 }
    mut stats = i64_buf(16)
    http_factory_stats(fac, stats)
    // stats[0]=100 reqs, stats[1]<=4 dials, stats[2]>=96 reuses!
    if stats[0] != 100 || stats[1] > 4 || stats[2] < 96 { return 603 }
    let r_tot = m_cnt.lock(c => c[0])
    if r_tot != 100 { return 604 }
    return 0
}

// ---------- Suite 7: CancelToken in-flight, backoff cancel, byte budget ----------
fn tst_send_simple_resp(fd: int, status_line: str, hdrs: str, body: str) -> int {
    mut b = u8_buf(512)
    mut p = u8_write_str(b, 0, status_line)
    p = tst_write_crlf(b, p)
    if len(hdrs) > 0 {
        p += u8_write_str(b, p, hdrs)
        p = tst_write_crlf(b, p)
    }
    p += u8_write_str(b, p, "Connection: keep-alive")
    p = tst_write_crlf(b, p)
    p += u8_write_str(b, p, "Content-Length: ")
    p += u8_write_int(b, p, len(body))
    p = tst_write_crlf(b, p)
    p = tst_write_crlf(b, p)
    if len(body) > 0 { p += u8_write_str(b, p, body) }
    return tst_send_all(fd, b, 0, p)
}

fn srv_ct_suite(srv: int, mode: int) -> int {
    // mode 0: accept conn1 (hang 300ms on req1 then close), accept conn2 (fast 200 OK)
    // mode 1: return 503 on req1 then close
    // mode 2: return 200 OK with 24-byte body
    let c1 = io_net_accept(srv, 5000)
    if c1 < 0 { return -1 }
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    if tst_read_one_req(c1, rb, 2048, meta) <= 0 { io_close(c1); return -2 }

    if mode == 0 {
        io_sleep(250)
        io_close(c1)
        let c2 = io_net_accept(srv, 5000)
        if c2 < 0 { return -3 }
        if tst_read_one_req(c2, rb, 2048, meta) <= 0 { io_close(c2); return -4 }
        let _s = tst_send_simple_resp(c2, "HTTP/1.1 200 OK", "", "ok")
        io_close(c2)
        return 0
    } else if mode == 1 {
        let _s = tst_send_simple_resp(c1, "HTTP/1.1 503 Service Unavailable", "", "busy")
        io_close(c1)
        return 0
    }
    let _s = tst_send_simple_resp(c1, "HTTP/1.1 200 OK", "", "0123456789abcdef01234567")
    io_close(c1)
    return 0
}

fn cli_get_ct_worker(c: HttpClient, path: str, m_out: Mutex<i64_buf>, mut ct: CancelToken) -> int {
    mut ex = http_exchange_new(2048, 4096, 16)
    let rc = http_client_get_ct(c, path, ex, ct)
    let att = http_resp_attempts(ex)
    m_out.lock(o => { o[0] = rc; o[1] = att; o[2] = http_resp_status(ex); 0 })
    return rc
}

fn test_ct_inflight_and_backoff_cancel() -> int {
    // Part A: in-flight hung server cancelled -> -110, CB not tripped, pool not poisoned
    let srv_a = io_listen("127.0.0.1", 0, 8)
    if srv_a < 0 { return 701 }
    let port_a = io_socket(srv_a, 1)
    let st_a = spawn srv_ct_suite(srv_a, 0)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_default("127.0.0.1", port_a)
    cfg.max_retries = 0
    cfg.cb_failure_threshold = 1
    cfg.attempt_timeout_ms = 2000
    cfg.total_timeout_ms = 3000
    let cli = http_factory_create_client(fac, cfg)

    mut cts_a = cancel_token(0)
    mut child_a = cancel_child(cts_a, 0)
    let m_a = mutex(i64_buf(4))
    let t_a = spawn cli_get_ct_worker(cli, "/hang", m_a, child_a)
    io_sleep(35)
    cts_a.cancel_trigger()
    let rc_a = await t_a
    if rc_a != -110 { io_close(srv_a); return 702 }

    // Follow-up fast request must succeed (CB was NOT tripped by cancellation, hung socket was closed)
    mut ex = http_exchange_new(2048, 4096, 16)
    let rc_a2 = http_client_get(cli, "/ok", ex)
    if rc_a2 != 0 || http_resp_status(ex) != 200 || http_resp_was_reused(ex) != 0 { io_close(srv_a); return 703 }
    let _sa = await st_a
    io_close(srv_a)

    // Part B: cancel during long retry backoff sleep
    let srv_b = io_listen("127.0.0.1", 0, 8)
    if srv_b < 0 { return 704 }
    let port_b = io_socket(srv_b, 1)
    let st_b = spawn srv_ct_suite(srv_b, 1)

    mut cfg_b = http_config_default("127.0.0.1", port_b)
    cfg_b.max_retries = 3
    cfg_b.retry_base_ms = 800
    cfg_b.retry_backoff_mode = http_backoff_constant()
    cfg_b.retry_jitter_mode = http_jitter_none()
    let cli_b = http_factory_create_client(fac, cfg_b)

    mut cts_b = cancel_token(0)
    mut child_b = cancel_child(cts_b, 0)
    let m_b = mutex(i64_buf(4))
    let t0_b = clock_ns()
    let t_b = spawn cli_get_ct_worker(cli_b, "/503", m_b, child_b)
    io_sleep(45)
    cts_b.cancel_trigger()
    let rc_b = await t_b
    let dt_b = (clock_ns() - t0_b) / 1000000
    let att_b = m_b.lock(o => o[1])
    if rc_b != -110 || att_b != 1 || dt_b >= 300 { io_close(srv_b); return 705 }
    let _sb = await st_b
    io_close(srv_b)

    // Part C: CancelToken byte budget exceeded via cancel_charge
    let srv_c = io_listen("127.0.0.1", 0, 8)
    if srv_c < 0 { return 706 }
    let port_c = io_socket(srv_c, 1)
    let st_c = spawn srv_ct_suite(srv_c, 2)
    mut cfg_c = http_config_default("127.0.0.1", port_c)
    cfg_c.max_retries = 0
    let cli_c = http_factory_create_client(fac, cfg_c)
    mut cts_c = cancel_token(12)
    mut child_c = cancel_child(cts_c, 12)
    let rc_c = http_client_get_ct(cli_c, "/big", ex, child_c)
    if rc_c != -110 { io_close(srv_c); return 707 }

    mut stats = i64_buf(20)
    http_factory_stats(fac, stats)
    if stats[14] < 3 { io_close(srv_c); return 708 }
    let _sc = await st_c
    http_factory_close(fac)
    io_close(srv_c)
    return 0
}

// ---------- Suite 8: Retry-After + Backoff/Jitter strategies ----------
fn srv_retry_after(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    if tst_read_one_req(c, rb, 2048, meta) <= 0 { io_close(c); return -2 }
    if tst_send_simple_resp(c, "HTTP/1.1 429 Too Many Requests", "Retry-After: 0", "slow") < 0 { io_close(c); return -3 }
    if tst_read_one_req(c, rb, 2048, meta) <= 0 { io_close(c); return -4 }
    if tst_send_simple_resp(c, "HTTP/1.1 200 OK", "", "after-429") < 0 { io_close(c); return -5 }
    if tst_read_one_req(c, rb, 2048, meta) <= 0 { io_close(c); return -6 }
    if tst_send_simple_resp(c, "HTTP/1.1 429 Too Many Requests", "Retry-After: 2", "stop") < 0 { io_close(c); return -7 }
    io_close(c)
    return 0
}

fn test_retry_after_and_jitter_modes() -> int {
    // Pure delay math checks
    if http_compute_retry_delay_ms(0, 0, 50, 500, 2, 0, 1) != 50 { return 801 }
    if http_compute_retry_delay_ms(1, 0, 50, 500, 2, 0, 1) != 150 { return 802 }
    if http_compute_retry_delay_ms(2, 0, 50, 500, 3, 0, 1) != 400 { return 803 }
    let d_eq = http_compute_retry_delay_ms(2, http_jitter_equal(), 100, 1000, 1, 0, 999)
    if d_eq < 100 || d_eq > 200 { return 804 }
    let d_dec = http_compute_retry_delay_ms(2, http_jitter_decorrelated(), 50, 500, 1, 100, 777)
    if d_dec < 50 || d_dec > 300 { return 805 }

    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 806 }
    let port = io_socket(srv, 1)
    let st = spawn srv_retry_after(srv)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_standard_resilience("127.0.0.1", port)
    cfg.retry_base_ms = 500
    let cli = http_factory_create_client(fac, cfg)
    mut ex = http_exchange_new(2048, 4096, 16)

    let t0 = clock_ns()
    let rc = http_client_get(cli, "/ra", ex)
    let dt_ms = (clock_ns() - t0) / 1000000
    // Retry-After: 0 bypasses 500ms retry_base_ms!
    if rc != 0 || http_resp_status(ex) != 200 || http_resp_attempts(ex) != 2 || dt_ms >= 250 { return 807 }
    if http_resp_body_eq(ex, "after-429") == 0 { return 808 }

    // Standalone Retry-After: 2 inspection (max_retries = 0)
    mut cfg2 = http_config_default("127.0.0.1", port)
    cfg2.max_retries = 0
    let cli2 = http_factory_create_client(fac, cfg2)
    let rc2 = http_client_get(cli2, "/ra2", ex)
    if rc2 != 0 || http_resp_status(ex) != 429 || http_resp_retry_after_ms(ex) != 2000 { return 809 }

    mut stats = i64_buf(20)
    http_factory_stats(fac, stats)
    if stats[15] < 1 { return 810 }

    http_factory_close(fac)
    if (await st) != 0 { return 811 }
    io_close(srv)
    return 0
}

// ---------- Suite 9: Sliding-Window Failure-Ratio Circuit Breaker ----------
fn srv_ratio_cb(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    mut step = 0
    while 1 {
        if tst_read_one_req(c, rb, 2048, meta) <= 0 { break }
        step += 1
        if step <= 2 {
            let _s = tst_send_simple_resp(c, "HTTP/1.1 200 OK", "", "ok")
        } else if step <= 4 {
            let _s = tst_send_simple_resp(c, "HTTP/1.1 503 Service Unavailable", "", "bad")
        } else {
            let _s = tst_send_simple_resp(c, "HTTP/1.1 200 OK", "", "recovered")
        }
    }
    io_close(c)
    return 0
}

fn test_sliding_window_ratio_circuit_breaker() -> int {
    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 901 }
    let port = io_socket(srv, 1)
    let st = spawn srv_ratio_cb(srv)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_standard_resilience("127.0.0.1", port)
    cfg.max_retries = 0
    cfg.cb_failure_ratio_pct = 50
    cfg.cb_min_throughput = 4
    cfg.cb_sampling_ms = 10000
    cfg.cb_break_ms = 60
    let cli = http_factory_create_client(fac, cfg)
    mut ex = http_exchange_new(2048, 4096, 16)

    // 200, 200, 503, 503 => 2/4 = 50% >= 50%, total=4 >= min_throughput => OPEN!
    if http_client_get(cli, "/r", ex) != 0 || http_resp_status(ex) != 200 { return 902 }
    if http_client_get(cli, "/r", ex) != 0 || http_resp_status(ex) != 200 { return 903 }
    if http_client_get(cli, "/r", ex) != 0 || http_resp_status(ex) != 503 { return 904 }
    if http_client_get(cli, "/r", ex) != 0 || http_resp_status(ex) != 503 { return 905 }

    // 5th must short-circuit immediately with -107!
    if http_client_get(cli, "/r", ex) != -107 { return 906 }

    // Wait past cb_break_ms -> Half-Open probe -> 200 OK -> Closed!
    io_sleep(75)
    if http_client_get(cli, "/r", ex) != 0 || http_resp_status(ex) != 200 || http_resp_body_eq(ex, "recovered") == 0 { return 907 }
    if http_client_get(cli, "/r", ex) != 0 || http_resp_status(ex) != 200 { return 908 }

    mut stats = i64_buf(20)
    http_factory_stats(fac, stats)
    if stats[16] < 1 || stats[8] < 1 { return 909 }

    http_factory_close(fac)
    if (await st) != 0 { return 910 }
    io_close(srv)
    return 0
}

// ---------- Suite 10: Token Bucket Rate Limiter & Bulkhead Concurrency Limiter ----------
fn srv_delay_conn(fd: int, delay_ms: int) -> int {
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    while 1 {
        if tst_read_one_req(fd, rb, 2048, meta) <= 0 { break }
        if delay_ms > 0 { io_sleep(delay_ms) }
        if tst_send_simple_resp(fd, "HTTP/1.1 200 OK", "", "ok") < 0 { break }
    }
    io_close(fd)
    return 0
}

fn srv_delay_accept(srv: int, delay_ms: int, m_stop: Mutex<i64_buf>) -> int {
    while 1 {
        if m_stop.lock(s => s[0]) != 0 { break }
        let c = io_net_accept(srv, 30)
        if c >= 0 { spawn srv_delay_conn(c, delay_ms) }
    }
    return 0
}

fn bh_slow_worker(c: HttpClient) -> int {
    mut ex = http_exchange_new(2048, 4096, 16)
    return http_client_get(c, "/slow", ex)
}

fn test_rate_limiter_and_bulkhead() -> int {
    // Part A: Token Bucket Rate Limiter (burst=2, 50 rps)
    let srv1 = io_listen("127.0.0.1", 0, 8)
    if srv1 < 0 { return 1001 }
    let port1 = io_socket(srv1, 1)
    let m1 = mutex(i64_buf(2))
    let ac1 = spawn srv_delay_accept(srv1, 0, m1)

    mut fac = http_factory_new(8, 8)
    mut cfg_rl = http_config_default("127.0.0.1", port1)
    cfg_rl.max_retries = 0
    cfg_rl.rate_limit_rps = 10
    cfg_rl.rate_limit_burst = 2
    cfg_rl.rate_limit_wait_ms = 0
    let cli_rl = http_factory_create_client(fac, cfg_rl)
    mut ex = http_exchange_new(2048, 4096, 16)

    if http_client_get(cli_rl, "/rl1", ex) != 0 { m1.lock(s => { s[0] = 1; 0 }); return 1002 }
    if http_client_get(cli_rl, "/rl2", ex) != 0 { m1.lock(s => { s[0] = 1; 0 }); return 1003 }
    if http_client_get(cli_rl, "/rl3", ex) != -111 { m1.lock(s => { s[0] = 1; 0 }); return 1004 }
    io_sleep(120)
    if http_client_get(cli_rl, "/rl4", ex) != 0 { m1.lock(s => { s[0] = 1; 0 }); return 1005 }
    m1.lock(s => { s[0] = 1; 0 })
    let _ac1 = await ac1
    io_close(srv1)

    // Part B: Bulkhead Concurrency Isolation (max_concurrent = 1)
    let srv2 = io_listen("127.0.0.1", 0, 8)
    if srv2 < 0 { return 1006 }
    let port2 = io_socket(srv2, 1)
    let m2 = mutex(i64_buf(2))
    let ac2 = spawn srv_delay_accept(srv2, 90, m2)

    mut cfg_bh = http_config_default("127.0.0.1", port2)
    cfg_bh.max_retries = 0
    cfg_bh.bulkhead_max_concurrent = 1
    let cli_bh = http_factory_create_client(fac, cfg_bh)

    let w1 = spawn bh_slow_worker(cli_bh)
    io_sleep(20)
    if http_client_get(cli_bh, "/bh2", ex) != -112 { m2.lock(s => { s[0] = 1; 0 }); return 1007 }
    if (await w1) != 0 { m2.lock(s => { s[0] = 1; 0 }); return 1008 }
    if http_client_get(cli_bh, "/bh3", ex) != 0 { m2.lock(s => { s[0] = 1; 0 }); return 1009 }

    mut stats = i64_buf(20)
    http_factory_stats(fac, stats)
    if stats[12] < 1 || stats[13] < 1 { m2.lock(s => { s[0] = 1; 0 }); return 1010 }

    m2.lock(s => { s[0] = 1; 0 })
    let _ac2 = await ac2
    http_factory_close(fac)
    io_close(srv2)
    return 0
}

// ---------- Suite 11: Hedged Request Tail-Latency Mitigation ----------
fn srv_hedge_conn(fd: int, is_first: int) -> int {
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    if tst_read_one_req(fd, rb, 2048, meta) <= 0 { io_close(fd); return -1 }
    if is_first != 0 {
        io_sleep(240)
        let _s = tst_send_simple_resp(fd, "HTTP/1.1 200 OK", "", "slow")
    } else {
        io_sleep(5)
        let _s = tst_send_simple_resp(fd, "HTTP/1.1 200 OK", "", "fast-hedge")
    }
    io_close(fd)
    return 0
}

fn srv_hedge_pair(srv: int) -> int {
    let c1 = io_net_accept(srv, 5000)
    if c1 < 0 { return -1 }
    let t1 = spawn srv_hedge_conn(c1, 1)
    let c2 = io_net_accept(srv, 5000)
    if c2 < 0 { let _r = await t1; return -2 }
    let t2 = spawn srv_hedge_conn(c2, 0)
    let _r1 = await t1
    let _r2 = await t2
    return 0
}

fn test_hedging_tail_latency() -> int {
    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 1101 }
    let port = io_socket(srv, 1)
    let st = spawn srv_hedge_pair(srv)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_standard_resilience("127.0.0.1", port)
    cfg.hedge_delay_ms = 35
    cfg.max_retries = 0
    cfg.attempt_timeout_ms = 2000
    cfg.total_timeout_ms = 2000
    mut cli = http_factory_create_client(fac, cfg)
    mut runner = http_hedge_runner_new(2048, 4096, 16)
    mut ex = http_exchange_new(2048, 4096, 16)
    mut ct = cancel_token(0)

    let t0 = clock_ns()
    let rc = http_client_get_hedged_ct(cli, "/hedge", runner, ex, ct)
    let dt_ms = (clock_ns() - t0) / 1000000
    if rc != 0 || http_resp_status(ex) != 200 { return 1102 }
    if http_resp_body_eq(ex, "fast-hedge") == 0 { return 1103 }
    if http_resp_hedged_win(ex) != 1 || dt_ms >= 180 { return 1104 }

    mut stats = i64_buf(20)
    http_factory_stats(fac, stats)
    if stats[17] < 1 || stats[18] < 1 { return 1105 }

    http_factory_close(fac)
    if (await st) != 0 { return 1106 }
    io_close(srv)
    return 0
}

// ---------- Suite 12: Fallback Client Strategy ----------
fn srv_one_resp(srv: int, status_line: str, body: str) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    if tst_read_one_req(c, rb, 2048, meta) <= 0 { io_close(c); return -2 }
    let _s = tst_send_simple_resp(c, status_line, "", body)
    io_close(c)
    return 0
}

fn test_fallback_client() -> int {
    let srv_p = io_listen("127.0.0.1", 0, 8)
    let srv_f = io_listen("127.0.0.1", 0, 8)
    if srv_p < 0 || srv_f < 0 { return 1201 }
    let port_p = io_socket(srv_p, 1)
    let port_f = io_socket(srv_f, 1)
    let sp = spawn srv_one_resp(srv_p, "HTTP/1.1 503 Service Unavailable", "down")
    let sf = spawn srv_one_resp(srv_f, "HTTP/1.1 200 OK", "backup-ok")

    mut fac = http_factory_new(8, 8)
    mut cfg_p = http_config_default("127.0.0.1", port_p)
    cfg_p.max_retries = 0
    mut cfg_f = http_config_default("127.0.0.1", port_f)
    cfg_f.max_retries = 0
    let cli_p = http_factory_create_client(fac, cfg_p)
    let cli_f = http_factory_create_client(fac, cfg_f)
    mut ex = http_exchange_new(2048, 4096, 16)
    mut ct = cancel_token(0)

    let rc = http_client_get_with_fallback_ct(cli_p, cli_f, "/fb", ex, ct)
    if rc != 0 || http_resp_status(ex) != 200 || http_resp_body_eq(ex, "backup-ok") == 0 { return 1202 }
    if http_resp_fallback_used(ex) != 1 { return 1203 }

    mut stats = i64_buf(20)
    http_factory_stats(fac, stats)
    if stats[19] < 1 { return 1204 }

    // Pre-cancelled ct must NOT invoke fallback!
    mut pre_ct = cancel_token(0)
    pre_ct.cancel_trigger()
    let rc_cancel = http_client_get_with_fallback_ct(cli_p, cli_f, "/fb2", ex, pre_ct)
    if rc_cancel != -110 { return 1205 }

    http_factory_close(fac)
    if (await sp) != 0 || (await sf) != 0 { return 1206 }
    io_close(srv_p)
    io_close(srv_f)
    return 0
}

// ---------- Suite 13: Zero-alloc HttpCts (io_shutdown, link2, causes, TryReset, budgets) ----------
fn srv_cts_suite(srv: int) -> int {
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    mut dummy = u8_buf(8)

    // Conn 1: hang until peer shuts down socket (or max 500ms)
    let c1 = io_net_accept(srv, 5000)
    if c1 < 0 { return -1 }
    if tst_read_one_req(c1, rb, 2048, meta) <= 0 { io_close(c1); return -2 }
    mut wait_loops = 0
    while wait_loops < 25 {
        let nr = io_net_read(c1, dummy, 0, 8, 20)
        if nr == 0 || (nr < 0 && nr != -60) { break }
        wait_loops += 1
    }
    io_close(c1)

    // Conn 2: 200 OK ("ok"), then 200 OK (24-byte body), then 503
    let c2 = io_net_accept(srv, 5000)
    if c2 < 0 { return -3 }
    if tst_read_one_req(c2, rb, 2048, meta) <= 0 { io_close(c2); return -4 }
    let _s1 = tst_send_simple_resp(c2, "HTTP/1.1 200 OK", "", "ok")
    if tst_read_one_req(c2, rb, 2048, meta) <= 0 { io_close(c2); return -5 }
    let _s2 = tst_send_simple_resp(c2, "HTTP/1.1 200 OK", "", "0123456789abcdef01234567")
    io_close(c2)

    // Conn 3: 503 after byte-budget abort closed Conn 2 cleanly
    let c3 = io_net_accept(srv, 5000)
    if c3 < 0 { return -6 }
    if tst_read_one_req(c3, rb, 2048, meta) <= 0 { io_close(c3); return -7 }
    let _s3 = tst_send_simple_resp(c3, "HTTP/1.1 503 Service Unavailable", "", "busy")
    io_close(c3)
    return 0
}

fn cli_get_tok_worker(c: HttpClient, path: str, tok: HttpToken, m_out: Mutex<i64_buf>) -> int {
    mut ex = http_exchange_new(2048, 4096, 16)
    let rc = http_client_get_tok(c, path, ex, tok)
    let rsn = http_resp_cancel_reason(ex)
    m_out.lock(o => { o[0] = rc; o[1] = rsn; 0 })
    return rc
}

fn test_http_cts_instant_shutdown_link2_budgets_reset() -> int {
    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 1301 }
    let port = io_socket(srv, 1)
    let st = spawn srv_cts_suite(srv)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_default("127.0.0.1", port)
    cfg.attempt_timeout_ms = 2000
    cfg.total_timeout_ms = 3000
    cfg.max_retries = 3
    cfg.retry_base_ms = 5
    cfg.cb_failure_threshold = 0
    let cli = http_factory_create_client(fac, cfg)

    // 1. Multi-parent link2 + instant io_shutdown wakeup (< 100 ms)
    mut p1 = http_cts_new()
    mut p2 = http_cts_new()
    mut child = http_cts_new()
    http_cts_link2(child, p1, p2)
    let tok = http_cts_token(child)
    let m_out = mutex(i64_buf(4))

    let t0 = clock_ns()
    let w = spawn cli_get_tok_worker(cli, "/hang", tok, m_out)
    io_sleep(25)
    http_cts_cancel(p1)
    let rc1 = await w
    let dt_ms = (clock_ns() - t0) / 1000000
    let rsn1 = m_out.lock(o => o[1])
    if rc1 != -110 || rsn1 != http_cancel_manual() || dt_ms >= 100 { io_close(srv); return 1302 }
    if http_cts_is_cancelled(p2) != 0 { io_close(srv); return 1303 }

    // 2. TryReset reuses exact same HttpCts zero-alloc!
    if http_cts_try_reset(child) != 1 { io_close(srv); return 1304 }
    mut ex = http_exchange_new(2048, 4096, 16)
    let tok_ok = http_cts_token(child)
    if http_client_get_tok(cli, "/ok", ex, tok_ok) != 0 || http_resp_body_eq(ex, "ok") == 0 { io_close(srv); return 1305 }

    // 3. Atomic byte budget overflow -> http_cancel_byte_budget()
    if http_cts_try_reset(child) != 1 { io_close(srv); return 1306 }
    http_cts_set_byte_budget(child, 12)
    let tok_b = http_cts_token(child)
    let rcb = http_client_get_tok(cli, "/big", ex, tok_b)
    if rcb != -110 || http_resp_cancel_reason(ex) != http_cancel_byte_budget() { io_close(srv); return 1307 }

    if http_cts_used_bytes(child) <= 12 || http_tok_used_bytes(tok_b) != http_cts_used_bytes(child) { return 3562 }
    // 4. Atomic attempt budget -> stops retries cleanly with http_cancel_attempt_budget()
    if http_cts_try_reset(child) != 1 { io_close(srv); return 1308 }
    http_cts_set_byte_budget(child, 0)
    http_cts_set_attempt_budget(child, 1)
    let tok_a = http_cts_token(child)
    let rca = http_client_get_tok(cli, "/503", ex, tok_a)
    if rca != -110 || http_resp_attempts(ex) != 1 || http_resp_cancel_reason(ex) != http_cancel_attempt_budget() {
        io_close(srv)
        return 1309
    }

    if http_cts_used_attempts(child) != 2 || http_tok_used_attempts(tok_a) != http_cts_used_attempts(child) { return 3563 }
    http_factory_close(fac)
    if (await st) != 0 { return 1310 }
    io_close(srv)
    return 0
}

// ---------- Suite 14: Google SRE / Envoy Retry Budget (retry storm protection) ----------
fn srv_always_503(srv: int, m_stop: Mutex<i64_buf>) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    while 1 {
        if m_stop.lock(s => s[0]) != 0 { break }
        if tst_read_one_req(c, rb, 2048, meta) <= 0 { break }
        if tst_send_simple_resp(c, "HTTP/1.1 503 Service Unavailable", "", "down") < 0 { break }
    }
    io_close(c)
    return 0
}

fn test_retry_budget_storm_protection() -> int {
    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 1401 }
    let port = io_socket(srv, 1)
    let m_stop = mutex(i64_buf(2))
    let st = spawn srv_always_503(srv, m_stop)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_default("127.0.0.1", port)
    cfg = http_config_set_retry_budget(cfg, 20, 2, 2)
    cfg.max_retries = 3
    cfg.retry_base_ms = 5
    cfg.retry_jitter_mode = 0
    cfg.cb_failure_threshold = 0
    let cli = http_factory_create_client(fac, cfg)
    mut ex = http_exchange_new(2048, 4096, 16)

    // Req 1: starts with 2 retry tokens -> executes 1 initial + 2 retries = 3 attempts, 3rd retry denied by budget!
    let _r1 = http_client_get(cli, "/rb1", ex)
    if http_resp_status(ex) != 503 || http_resp_attempts(ex) != 3 { return 1402 }

    // Req 2: budget has only 0.2 tokens (< 1.0) -> immediate 1 attempt with 0 retries!
    let _r2 = http_client_get(cli, "/rb2", ex)
    if http_resp_status(ex) != 503 || http_resp_attempts(ex) != 1 { return 1403 }
    if http_client_retry_budget(cli) != 0 { return 1404 }

    mut stats = i64_buf(24)
    http_factory_stats(fac, stats)
    if stats[20] < 2 { return 1405 }

    m_stop.lock(s => { s[0] = 1; 0 })
    http_factory_close(fac)
    if (await st) != 0 { return 1406 }
    io_close(srv)
    return 0
}

// ---------- Suite 15: Netflix / Envoy AIMD Adaptive Concurrency Limiter ----------
fn srv_aimd_pattern(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    mut step = 0
    while 1 {
        if tst_read_one_req(c, rb, 2048, meta) <= 0 { break }
        step += 1
        if step <= 3 || step >= 7 {
            let _s = tst_send_simple_resp(c, "HTTP/1.1 200 OK", "", "ok")
        } else {
            let _s = tst_send_simple_resp(c, "HTTP/1.1 503 Service Unavailable", "", "hot")
        }
    }
    io_close(c)
    return 0
}

fn test_aimd_adaptive_concurrency() -> int {
    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 1501 }
    let port = io_socket(srv, 1)
    let st = spawn srv_aimd_pattern(srv)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_default("127.0.0.1", port)
    cfg = http_config_set_aimd(cfg, 1, 8, 2, 16, 100000, 75)
    cfg.max_retries = 0
    cfg.cb_failure_threshold = 0
    let cli = http_factory_create_client(fac, cfg)
    mut ex = http_exchange_new(2048, 4096, 16)

    mut i = 0
    while i < 3 {
        if http_client_get(cli, "/a", ex) != 0 || http_resp_status(ex) != 200 { return 1502 }
        i += 1
    }
    let l_up = http_client_aimd_limit(cli)
    if l_up != 11 { return 1503 }

    i = 0
    while i < 3 {
        if http_client_get(cli, "/a", ex) != 0 || http_resp_status(ex) != 503 { return 1504 }
        i += 1
    }
    let l_down = http_client_aimd_limit(cli)
    if l_down >= 8 || l_down < 2 { return 1505 }

    i = 0
    while i < 3 {
        if http_client_get(cli, "/a", ex) != 0 || http_resp_status(ex) != 200 { return 1506 }
        i += 1
    }
    let l_rec = http_client_aimd_limit(cli)
    if l_rec <= l_down { return 1507 }

    http_factory_close(fac)
    if (await st) != 0 { return 1508 }
    io_close(srv)
    return 0
}

// ---------- Suite 16: Live Loopback TLS Keep-Alive & Instant Cancellation ----------
fn srv_tls_read_req(tls: int, mut buf: u8_buf, cap: int) -> int {
    mut tot = 0
    while tot < cap {
        let nr = io_tls_net(tls, 1, buf, tot, cap - tot, 3000)
        if nr <= 0 {
            if tot == 0 && nr == 0 { return 0 }
            return -1
        }
        mut sf = tot - 3
        if sf < 0 { sf = 0 }
        tot += nr
        if http_find_crlfcrlf(buf, sf, tot) >= 0 { return tot }
    }
    return -1
}

fn srv_tls_write_all(tls: int, mut b: u8_buf, n: int) -> int {
    mut s = 0
    while s < n {
        let wn = io_tls_net(tls, 2, b, s, n - s, 3000)
        if wn <= 0 { return -1 }
        s += wn
    }
    return s
}

fn srv_tls_loopback(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }

    let c1 = io_net_accept(srv, 5000)
    if c1 < 0 { io_tls_free(ctx); return -11 }
    let t1 = io_tls_start(ctx, c1, "")
    if t1 <= 0 { io_close(c1); io_tls_free(ctx); return -12 }
    mut dummy = u8_buf(8)
    if io_tls_net(t1, 0, dummy, 0, 0, 3000) != 1 { io_tls_free(t1); io_close(c1); io_tls_free(ctx); return -13 }

    mut rb = u8_buf(2048)
    mut wb = u8_buf(256)
    mut p = u8_write_str(wb, 0, "HTTP/1.1 200 OK")
    p = tst_write_crlf(wb, p)
    p += u8_write_str(wb, p, "Connection: keep-alive")
    p = tst_write_crlf(wb, p)
    p += u8_write_str(wb, p, "Content-Length: 6")
    p = tst_write_crlf(wb, p)
    p = tst_write_crlf(wb, p)
    p += u8_write_str(wb, p, "tls-ok")

    mut i = 0
    while i < 5 {
        if srv_tls_read_req(t1, rb, 2048) <= 0 { io_tls_free(t1); io_close(c1); io_tls_free(ctx); return -14 }
        if srv_tls_write_all(t1, wb, p) < 0 { io_tls_free(t1); io_close(c1); io_tls_free(ctx); return -15 }
        i += 1
    }
    io_tls_free(t1)
    io_close(c1)

    // Conn 2: hang after TLS handshake & request read until peer cancels/shutdown
    let c2 = io_net_accept(srv, 5000)
    if c2 < 0 { io_tls_free(ctx); return -16 }
    let t2 = io_tls_start(ctx, c2, "")
    if t2 <= 0 { io_close(c2); io_tls_free(ctx); return -17 }
    if io_tls_net(t2, 0, dummy, 0, 0, 3000) != 1 { io_tls_free(t2); io_close(c2); io_tls_free(ctx); return -18 }
    if srv_tls_read_req(t2, rb, 2048) <= 0 { io_tls_free(t2); io_close(c2); io_tls_free(ctx); return -19 }
    mut w = 0
    while w < 25 {
        let nr = io_tls_net(t2, 1, dummy, 0, 8, 20)
        if nr == 0 || (nr < 0 && nr != -60) { break }
        w += 1
    }
    io_tls_free(t2)
    io_close(c2)
    io_tls_free(ctx)
    return 0
}

fn test_live_tls_keepalive_and_cancel() -> int {
    if io_argc() < 2 { return 0 }
    let cert = io_arg(0)
    let key = io_arg(1)

    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 1601 }
    let port = io_socket(srv, 1)
    let st = spawn srv_tls_loopback(srv, cert, key)

    mut fac = http_factory_new_tls(8, 8, 1, cert)
    if fac.tls_ctx <= 0 { io_close(srv); return 1602 }
    mut cfg = http_config_tls("127.0.0.1", port)
    cfg.max_retries = 0
    let cli = http_factory_create_client(fac, cfg)
    mut ex = http_exchange_new(2048, 4096, 16)

    mut i = 0
    while i < 5 {
        let rc = http_client_get(cli, "/tls", ex)
        if rc != 0 || http_resp_status(ex) != 200 || http_resp_body_eq(ex, "tls-ok") == 0 {
            http_factory_close(fac); io_close(srv); return 1603
        }
        if i > 0 && http_resp_was_reused(ex) != 1 {
            http_factory_close(fac); io_close(srv); return 1604
        }
        i += 1
    }

    mut stats = i64_buf(24)
    http_factory_stats(fac, stats)
    if stats[1] != 1 || stats[2] != 4 { http_factory_close(fac); io_close(srv); return 1605 }

    // Cancel hung TLS response instantaneously via HttpCts
    mut cts = http_cts_new()
    let tok = http_cts_token(cts)
    let m_out = mutex(i64_buf(4))
    let t0 = clock_ns()
    let wk = spawn cli_get_tok_worker(cli, "/tls-hang", tok, m_out)
    io_sleep(30)
    http_cts_cancel(cts)
    let rc_cancel = await wk
    let dt_ms = (clock_ns() - t0) / 1000000
    if rc_cancel != -110 || dt_ms >= 150 { http_factory_close(fac); io_close(srv); return 1606 }

    http_factory_close(fac)
    if (await st) != 0 { io_close(srv); return 1607 }
    io_close(srv)
    return 0
}

// ---------- Suite 17: HttpStream Zero-Alloc Streaming (CL 64 KiB + Chunked 32 KiB + Keep-Alive) ----------
fn srv_stream_cl_and_chunked(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    if tst_read_one_req(c, rb, 2048, meta) <= 0 { io_close(c); return -2 }

    // 1. Content-Length: 65536 bytes streamed over keep-alive
    let cl_tot = 65536
    mut hdr = u8_buf(256)
    mut p = u8_write_str(hdr, 0, "HTTP/1.1 200 OK")
    p = tst_write_crlf(hdr, p)
    p += u8_write_str(hdr, p, "Connection: keep-alive")
    p = tst_write_crlf(hdr, p)
    p += u8_write_str(hdr, p, "Content-Length: 65536")
    p = tst_write_crlf(hdr, p)
    p = tst_write_crlf(hdr, p)
    if tst_send_all(c, hdr, 0, p) < 0 { io_close(c); return -3 }

    mut pay = u8_buf(cl_tot)
    mut i = 0
    while i < cl_tot {
        pay[i] = 65 + (i % 26)
        i += 1
    }
    if tst_send_all(c, pay, 0, cl_tot) < 0 { io_close(c); return -4 }

    // 2. Second request on SAME TCP connection -> Transfer-Encoding: chunked (32 * 1024 = 32768B)
    if tst_read_one_req(c, rb, 2048, meta) <= 0 { io_close(c); return -5 }
    mut hp = u8_write_str(hdr, 0, "HTTP/1.1 200 OK")
    hp = tst_write_crlf(hdr, hp)
    hp += u8_write_str(hdr, hp, "Connection: keep-alive")
    hp = tst_write_crlf(hdr, hp)
    hp += u8_write_str(hdr, hp, "Transfer-Encoding: chunked")
    hp = tst_write_crlf(hdr, hp)
    hp = tst_write_crlf(hdr, hp)
    if tst_send_all(c, hdr, 0, hp) < 0 { io_close(c); return -6 }

    mut cbuf = u8_buf(1040)
    mut k = 0
    while k < 32 {
        mut cp = u8_write_str(cbuf, 0, "400")
        cp = tst_write_crlf(cbuf, cp)
        mut j = 0
        while j < 1024 {
            cbuf[cp + j] = 97 + ((k * 1024 + j) % 26)
            j += 1
        }
        cp += 1024
        cp = tst_write_crlf(cbuf, cp)
        if tst_send_all(c, cbuf, 0, cp) < 0 { io_close(c); return -7 }
        k += 1
    }
    cbuf[0] = 48; cbuf[1] = 13; cbuf[2] = 10; cbuf[3] = 13; cbuf[4] = 10
    let _z = tst_send_all(c, cbuf, 0, 5)
    io_close(c)
    return 0
}

fn tst_str_bytes(s: str) -> u8_buf {
    mut b = u8_buf(len(s) + 1)
    let _w = u8_write_str(b, 0, s)
    return b
}

fn test_http_stream_cl_and_chunked() -> int {
    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 1701 }
    let port = io_socket(srv, 1)
    let st = spawn srv_stream_cl_and_chunked(srv)

    mut fac = http_factory_new(4, 4)
    mut cfg = http_config_default("127.0.0.1", port)
    cfg.max_retries = 0
    mut cli = http_factory_create_client(fac, cfg)
    // Intentionally tiny 2 KiB HttpExchange buffer to prove true streaming!
    mut ex = http_exchange_new(1024, 2048, 16)

    mut s1 = http_stream_open_get(cli, "/big-cl", ex)
    if http_stream_is_open(s1) != 1 || http_stream_status(s1) != 200 { http_factory_close(fac); io_close(srv); return 1702 }

    mut chunk = u8_buf(512)
    mut pos1 = 0
    while 1 {
        let nr = http_stream_read(s1, chunk, 0, 512)
        if nr < 0 { http_stream_close(s1); http_factory_close(fac); io_close(srv); return 1703 }
        if nr == 0 { break }
        mut j = 0
        while j < nr {
            if chunk[j] != 65 + ((pos1 + j) % 26) {
                http_stream_close(s1); http_factory_close(fac); io_close(srv); return 1704
            }
            j += 1
        }
        pos1 += nr
    }
    if pos1 != 65536 || http_stream_total_read(s1) != 65536 { http_stream_close(s1); http_factory_close(fac); io_close(srv); return 1705 }
    http_stream_close(s1)

    // Second stream must reuse the SAME pooled keep-alive socket and decode chunked streaming
    mut s2 = http_stream_open_get(cli, "/big-chunked", ex)
    if http_stream_is_open(s2) != 1 || http_stream_status(s2) != 200 || http_resp_was_reused(ex) != 1 {
        http_stream_close(s2); http_factory_close(fac); io_close(srv); return 1706
    }
    mut pos2 = 0
    while 1 {
        let nr = http_stream_read(s2, chunk, 0, 333)
        if nr < 0 { http_stream_close(s2); http_factory_close(fac); io_close(srv); return 1707 }
        if nr == 0 { break }
        mut j = 0
        while j < nr {
            if chunk[j] != 97 + ((pos2 + j) % 26) {
                http_stream_close(s2); http_factory_close(fac); io_close(srv); return 1708
            }
            j += 1
        }
        pos2 += nr
    }
    if pos2 != 32768 || http_stream_total_read(s2) != 32768 { http_stream_close(s2); http_factory_close(fac); io_close(srv); return 1709 }
    http_stream_close(s2)

    mut stats = i64_buf(24)
    http_factory_stats(fac, stats)
    if stats[1] != 1 || stats[2] != 1 { http_factory_close(fac); io_close(srv); return 1710 }

    http_factory_close(fac)
    if (await st) != 0 { io_close(srv); return 1711 }
    io_close(srv)
    return 0
}

// ---------- Suite 18: HttpAsyncPool (0-alloc M:N workers) & Fail-Fast Fan-Out ----------
fn srv_async_conn(c: int) -> int {
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    while 1 {
        if tst_read_one_req(c, rb, 2048, meta) <= 0 { break }
        if u8_find(rb, 0, meta[0], "/fail503") >= 0 {
            if tst_send_simple_resp(c, "HTTP/1.1 503 Service Unavailable", "", "boom") < 0 { break }
        } else if u8_find(rb, 0, meta[0], "/slow") >= 0 {
            io_sleep(40)
            // Keep checking peer shutdown for 2s
            mut w = 0
            mut dummy = u8_buf(8)
            while w < 100 {
                let nr = io_net_read(c, dummy, 0, 8, 20)
                if nr == 0 || (nr < 0 && nr != -60) { break }
                w += 1
            }
            break
        } else {
            if tst_send_simple_resp(c, "HTTP/1.1 200 OK", "", "async-ok") < 0 { break }
        }
    }
    io_close(c)
    return 0
}

fn srv_async_accept(srv: int, m_stop: Mutex<i64_buf>) -> int {
    while 1 {
        if m_stop.lock(s => s[0]) != 0 { break }
        let c = io_net_accept(srv, 40)
        if c >= 0 { spawn srv_async_conn(c) }
    }
    return 0
}

fn test_http_async_pool_and_fan_out() -> int {
    let srv = io_listen("127.0.0.1", 0, 16)
    if srv < 0 { return 1801 }
    let port = io_socket(srv, 1)
    let m_stop = mutex(i64_buf(2))
    let st = spawn srv_async_accept(srv, m_stop)

    mut fac = http_factory_new(8, 8)
    mut cfg = http_config_default("127.0.0.1", port)
    cfg.max_retries = 0
    cfg.cb_failure_threshold = 0
    cfg.total_timeout_ms = 5000
    mut cli = http_factory_create_client(fac, cfg)

    let pool = http_async_pool_new(cli, 4, 8, 512, 1024, 16)

    // 1. Submit 6 concurrent GETs, await out-of-order and check results
    mut sids = i64_buf(8)
    mut i = 0
    while i < 6 {
        sids[i] = http_async_submit_get(pool, "/item")
        if sids[i] < 0 { return 1802 }
        i += 1
    }
    // Wait for slot 5 before slot 0 to verify out-of-order ready queue
    if http_async_await(pool, sids[5]) != 0 || http_async_body_eq(pool, sids[5], "async-ok") == 0 { return 1803 }
    http_async_release(pool, sids[5])
    i = 0
    while i < 5 {
        if http_async_await(pool, sids[i]) != 0 || http_async_status(pool, sids[i]) != 200 || http_async_body_eq(pool, sids[i], "async-ok") == 0 {
            return 1804
        }
        http_async_release(pool, sids[i])
        i += 1
    }

    // 2. Fan-out 12 GETs (12 > max_slots=8 -> proves sliding window submission!)
    mut pbuf = u8_buf(512)
    mut poffs = i64_buf(16)
    mut plens = i64_buf(16)
    mut wp = 0
    i = 0
    while i < 12 {
        poffs[i] = wp
        let ln = u8_write_str(pbuf, wp, "/ok-item")
        plens[i] = ln
        wp += ln
        i += 1
    }
    mut rcs = i64_buf(16)
    mut sts = i64_buf(16)
    let oks = http_async_fan_out_get(pool, pbuf, poffs, plens, 12, 0, rcs, sts)
    if oks != 12 { return 1805 }

    // 3. Fail-fast fan-out: 3 `/slow` + 1 `/fail503` -> must abort siblings via io_shutdown quickly!
    wp = 0
    i = 0
    while i < 3 {
        poffs[i] = wp
        let ln = u8_write_str(pbuf, wp, "/slow")
        plens[i] = ln
        wp += ln
        i += 1
    }
    poffs[3] = wp
    plens[3] = u8_write_str(pbuf, wp, "/fail503")
    let t0 = clock_ns()
    let ff_oks = http_async_fan_out_get(pool, pbuf, poffs, plens, 4, 1, rcs, sts)
    let el_ms = (clock_ns() - t0) / 1000000
    if ff_oks != 0 || sts[3] != 503 || el_ms >= 600 { return 1806 }
    mut cancelled = 0
    i = 0
    while i < 3 {
        if rcs[i] == -110 { cancelled += 1 }
        i += 1
    }
    if cancelled < 1 { return 1807 }

    http_async_pool_close(pool)
    http_factory_close(fac)
    m_stop.lock(s => { s[0] = 1; 0 })
    if (await st) != 0 { return 1808 }
    io_close(srv)
    return 0
}

// ---------- Suite 19: HTTP/2 (`h2c`) Single-Socket Multiplexing + HPACK + Huffman ----------
fn srv_h2_read_exact(fd: int, tls: int, mut b: u8_buf, off: int, n: int) -> int {
    mut got = 0
    while got < n {
        mut nr = 0
        if tls > 0 { nr = io_tls_net(tls, 1, b, off + got, n - got, 4000) }
        else { nr = io_net_read(fd, b, off + got, n - got, 4000) }
        if nr <= 0 { return nr }
        got += nr
    }
    return got
}

fn srv_h2_write_frame(
    fd: int,
    tls: int,
    ftype: int,
    flags: int,
    sid: int,
    pl: u8_buf,
    plen: int
) -> int {
    mut fb = u8_buf(9 + plen)
    h2_write_u24_be(fb, 0, plen)
    fb[3] = ftype
    fb[4] = flags
    h2_write_u32_be(fb, 5, sid)
    if plen > 0 { buf_copy(fb, 9, pl, 0, plen) }
    if tls > 0 { return srv_tls_write_all(tls, fb, 9 + plen) }
    return tst_send_all(fd, fb, 0, 9 + plen)
}

fn srv_h2_hex_byte(hi: int, lo: int) -> int {
    mut a = hi - 48
    if hi >= 97 { a = hi - 87 }
    mut b = lo - 48
    if lo >= 97 { b = lo - 87 }
    return (a << 4) + b
}

fn srv_h2_write_hex(hex: str, mut dst: u8_buf, off: int) -> int {
    let n = len(hex) / 2
    mut hb = tst_str_bytes(hex)
    mut i = 0
    while i < n {
        dst[off + i] = srv_h2_hex_byte(hb[i * 2], hb[i * 2 + 1])
        i += 1
    }
    return n
}

fn srv_h2_loop(fd: int, tls: int, total_expected: int, expect_cancel_sid: int) -> int {
    mut rx = u8_buf(4096)
    mut dummy = u8_buf(8)
    // Expect 24-byte HTTP/2 connection preface
    if srv_h2_read_exact(fd, tls, rx, 0, 24) != 24 { return -1 }
    if u8_eq(rx, 0, 14, "PRI * HTTP/2.0") == 0 { return -2 }

    // Send empty server SETTINGS
    if srv_h2_write_frame(fd, tls, 4, 0, 0, dummy, 0) < 0 { return -3 }

    mut sids = i64_buf(32)
    mut cnt = 0
    mut got_rst = 0
    if expect_cancel_sid <= 0 { got_rst = 1 }
    while cnt < total_expected || got_rst == 0 {
        if srv_h2_read_exact(fd, tls, rx, 0, 9) != 9 { return -4 }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 {
            if srv_h2_read_exact(fd, tls, rx, 0, flen) != flen { return -5 }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(fd, tls, 4, 1, 0, dummy, 0)
        } else if ftype == 1 {
            sids[cnt] = sid
            cnt += 1
        } else if ftype == 3 && sid == expect_cancel_sid {
            got_rst = 1
        }
    }

    // Reply OUT OF ORDER (reverse order) testing:
    //   - Indexed `:status: 200` (0x88)
    //   - Literal + Incremental Indexing (`0x40`): `"x-h2-dyn"` = `"h2-ok"` (first reply), then Indexed dynamic idx 62 (`0xbe`)!
    //   - Huffman-encoded header (`"custom-key": "custom-value"` from RFC 7541 C.4!)
    //   - Two DATA frames per stream ending with END_STREAM
    mut hpl = u8_buf(256)
    mut dpl = u8_buf(64)
    mut i = cnt - 1
    mut first_rep = 1
    while i >= 0 {
        let sid = sids[i]
        if sid != expect_cancel_sid {
            mut hp = 0
            hpl[hp] = 136; hp += 1 // 0x88 = :status: 200
            if first_rep != 0 {
                // 0x40 literal + inc index: x-h2-dyn = h2-ok
                hpl[hp] = 64; hp += 1
                hpl[hp] = 8; hp += 1; hp += u8_write_str(hpl, hp, "x-h2-dyn")
                hpl[hp] = 5; hp += 1; hp += u8_write_str(hpl, hp, "h2-ok")
                first_rep = 0
            } else {
                // Indexed dynamic entry #62 (`0x80 + 62 = 190 = 0xbe`)
                hpl[hp] = 190; hp += 1
            }
            // Literal without indexing + Huffman name "custom-key" & value "custom-value" (RFC 7541 C.4.1/C.4.2)
            hpl[hp] = 0; hp += 1
            hpl[hp] = 128 + 7; hp += 1
            hp += srv_h2_write_hex("25a849e95ba97d", hpl, hp)
            // Wait: use exact C.4.1 8-byte "custom-key" = 25a849e95ba97d7f
            hp -= 7
            hpl[hp - 1] = 128 + 8
            hp += srv_h2_write_hex("25a849e95ba97d7f", hpl, hp)
            hpl[hp] = 128 + 9; hp += 1
            hp += srv_h2_write_hex("25a849e95bb8e8b4bf", hpl, hp)

            if srv_h2_write_frame(fd, tls, 1, 4, sid, hpl, hp) < 0 { return -6 }

            // Frame 1 of DATA: "s-"
            mut dp1 = u8_write_str(dpl, 0, "s-")
            if srv_h2_write_frame(fd, tls, 0, 0, sid, dpl, dp1) < 0 { return -7 }
            // Frame 2 of DATA: "<sid>" + END_STREAM
            let dp2 = u8_write_int(dpl, 0, sid)
            if srv_h2_write_frame(fd, tls, 0, 1, sid, dpl, dp2) < 0 { return -8 }
        }
        i -= 1
    }

    // Wait briefly until client closes or sends GOAWAY
    mut w = 0
    while w < 50 {
        mut nr = 0
        if tls > 0 { nr = io_tls_net(tls, 1, rx, 0, 64, 20) }
        else { nr = io_net_read(fd, rx, 0, 64, 20) }
        if nr == 0 || (nr < 0 && nr != -60) { break }
        w += 1
    }
    return 0
}

fn srv_h2c_single(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    let rc = srv_h2_loop(c, 0, 12, 11)
    io_close(c)
    return rc
}

// Answers `total` requests one after another on a single connection
fn srv_h2c_sequential(srv: int, total: int) -> int {
    let fd = io_net_accept(srv, 5000)
    if fd < 0 { return -1 }
    mut rx = u8_buf(4096)
    mut out = u8_buf(8)
    if srv_h2_read_exact(fd, 0, rx, 0, 24) != 24 { io_close(fd); return -2 }
    if srv_h2_write_frame(fd, 0, 4, 0, 0, out, 0) < 0 { io_close(fd); return -3 }
    mut done = 0
    while done < total {
        if srv_h2_read_exact(fd, 0, rx, 0, 9) != 9 { io_close(fd); return -4 }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 && srv_h2_read_exact(fd, 0, rx, 0, flen) != flen { io_close(fd); return -5 }
        if ftype == 4 && (fflags & 1) == 0 {
            srv_h2_write_frame(fd, 0, 4, 1, 0, out, 0)
        } else if ftype == 1 {
            out[0] = 136 // :status: 200
            if srv_h2_write_frame(fd, 0, 1, 4, sid, out, 1) < 0 { io_close(fd); return -6 }
            out[0] = 111; out[1] = 107
            if srv_h2_write_frame(fd, 0, 0, 1, sid, out, 2) < 0 { io_close(fd); return -7 }
            done += 1
        }
    }
    io_net_read(fd, rx, 0, 64, 500)
    io_close(fd)
    return 0
}

// A long-lived connection serves far more streams than its table has entries
fn test_http2_many_sequential_streams() -> int {
    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 1921 }
    let st = spawn srv_h2c_sequential(srv, 60)
    let conn = http2_connect("127.0.0.1", io_socket(srv, 1), 0, 0, 4, 2048)
    mut bad = 0
    mut i = 0
    while i < 60 && bad == 0 {
        let slot = http2_submit_get(conn, "/h2")
        if slot < 0 { bad = 1922 }
        else {
            if http2_await(conn, slot, 1500) != 0 || http2_slot_status(conn, slot) != 200 || http2_slot_body_eq(conn, slot, "ok") == 0 { bad = 2000 + i }
            http2_slot_release(conn, slot)
        }
        i += 1
    }
    http2_close(conn)
    let rc = await st
    io_close(srv)
    if bad != 0 { return bad }
    if rc != 0 { return 1923 }
    return 0
}

fn test_http2_hpack_huffman_and_h2c_multiplex() -> int {
    // 1. Verify RFC 7541 Appendix C.4 Huffman vectors directly
    let trie = h2_huff_init_trie()
    mut src = u8_buf(64)
    mut dst = u8_buf(64)
    let n1 = srv_h2_write_hex("f1e3c2e5f23a6ba0ab90f4ff", src, 0)
    let d1 = h2_huffman_decode(trie, src, 0, n1, dst, 0, 64)
    if d1 != 15 || u8_eq(dst, 0, 15, "www.example.com") == 0 { return 1901 }

    let n2 = srv_h2_write_hex("d07abe941054d444a8200595040b8166e082a62d1bff", src, 0)
    let d2 = h2_huffman_decode(trie, src, 0, n2, dst, 0, 64)
    if d2 != 29 || u8_eq(dst, 0, 29, "Mon, 21 Oct 2013 20:13:21 GMT") == 0 { return 1902 }

    // 2. Live single-socket HTTP/2 `h2c` server with 12 concurrent streams (out-of-order + RST_STREAM + HPACK dyn/Huff)
    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 1903 }
    let port = io_socket(srv, 1)
    let st = spawn srv_h2c_single(srv)

    let conn = http2_connect("127.0.0.1", port, 0, 0, 16, 2048)
    if http2_is_open(conn) != 1 || http2_is_alpn_h2(conn) != 0 { io_close(srv); return 1904 }

    mut slots = i64_buf(16)
    mut i = 0
    while i < 12 {
        slots[i] = http2_submit_get(conn, "/h2")
        if slots[i] < 0 { http2_close(conn); io_close(srv); return 1905 }
        i += 1
    }

    // Cancel slot 5 (stream_id 11) via RST_STREAM
    http2_cancel_stream(conn, slots[5])
    if http2_await(conn, slots[5], 3000) != -110 || http2_slot_err(conn, slots[5]) != -110 {
        http2_close(conn); io_close(srv); return 1906
    }

    // Verify all 11 remaining streams receive out-of-order 200 OK + dynamic & Huffman headers + split DATA!
    mut exp_b = u8_buf(32)
    mut hdr_b = u8_buf(64)
    i = 0
    while i < 12 {
        if i != 5 {
            let sl = slots[i]
            let rc = http2_await(conn, sl, 5000)
            if rc != 0 || http2_slot_status(conn, sl) != 200 {
                http2_close(conn); io_close(srv); return 1907
            }
            let exp_sid = 1 + i * 2
            mut ep = u8_write_str(exp_b, 0, "s-")
            ep += u8_write_int(exp_b, ep, exp_sid)
            if http2_slot_body_len(conn, sl) != ep || http2_slot_body_eq(conn, sl, str_from_u8(exp_b, 0, ep)) == 0 {
                http2_close(conn); io_close(srv); return 1908
            }
            let h1 = http2_slot_header_find(conn, sl, "x-h2-dyn")
            if h1 < 0 || http2_slot_header_copy(conn, sl, h1, hdr_b, 0) != 5 || u8_eq(hdr_b, 0, 5, "h2-ok") == 0 {
                http2_close(conn); io_close(srv); return 1909
            }
            let h2 = http2_slot_header_find(conn, sl, "custom-key")
            if h2 < 0 || http2_slot_header_copy(conn, sl, h2, hdr_b, 0) != 12 || u8_eq(hdr_b, 0, 12, "custom-value") == 0 {
                http2_close(conn); io_close(srv); return 1910
            }
        }
        http2_slot_release(conn, slots[i])
        i += 1
    }

    http2_close(conn)
    if (await st) != 0 { io_close(srv); return 1911 }
    io_close(srv)
    return 0
}

// ---------- Suite 20: HTTP/2 Over TLS (`h2`) with Live ALPN `"h2"` Negotiation ----------
fn srv_h2_tls_single(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    if io_tls_alpn(ctx, "h2") != 0 { io_tls_free(ctx); return -11 }

    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -12 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -13 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 5000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }
    if io_tls_proto(t) != "h2" { io_tls_free(t); io_close(c); io_tls_free(ctx); return -15 }

    let rc = srv_h2_loop(c, t, 8, -1)
    io_tls_free(t)
    io_close(c)
    io_tls_free(ctx)
    return rc
}

fn test_http2_tls_alpn_h2() -> int {
    if io_argc() < 2 { return 0 }
    let cert = io_arg(0)
    let key = io_arg(1)

    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 2001 }
    let port = io_socket(srv, 1)
    let st = spawn srv_h2_tls_single(srv, cert, key)

    let cli_ctx = io_tls_make(1, cert, "")
    if cli_ctx <= 0 { io_close(srv); return 2002 }

    let conn = http2_connect("127.0.0.1", port, 1, cli_ctx, 16, 2048)
    if http2_is_open(conn) != 1 || http2_is_alpn_h2(conn) != 1 {
        io_tls_free(cli_ctx); io_close(srv); return 2003
    }

    mut slots = i64_buf(8)
    mut i = 0
    while i < 8 {
        slots[i] = http2_submit_get(conn, "/tls-h2")
        if slots[i] < 0 { http2_close(conn); io_tls_free(cli_ctx); io_close(srv); return 2004 }
        i += 1
    }

    mut exp_b = u8_buf(32)
    i = 0
    while i < 8 {
        let sl = slots[i]
        if http2_await(conn, sl, 5000) != 0 || http2_slot_status(conn, sl) != 200 {
            http2_close(conn); io_tls_free(cli_ctx); io_close(srv); return 2005
        }
        let exp_sid = 1 + i * 2
        mut ep = u8_write_str(exp_b, 0, "s-")
        ep += u8_write_int(exp_b, ep, exp_sid)
        if http2_slot_body_len(conn, sl) != ep || http2_slot_body_eq(conn, sl, str_from_u8(exp_b, 0, ep)) == 0 {
            http2_close(conn); io_tls_free(cli_ctx); io_close(srv); return 2006
        }
        http2_slot_release(conn, sl)
        i += 1
    }

    http2_close(conn)
    io_tls_free(cli_ctx)
    if (await st) != 0 { io_close(srv); return 2007 }
    io_close(srv)
    return 0
}

// ---------- Suite 21: Zero-Alloc HttpAsyncPool HttpExchange-Slots, HttpCts & batch_get ----------
fn srv_async2_conn(c: int) -> int {
    mut rb = u8_buf(2048)
    mut meta = i64_buf(4)
    while 1 {
        if tst_read_one_req(c, rb, 2048, meta) <= 0 { break }
        if u8_find(rb, 0, meta[0], "/fail503") >= 0 {
            if tst_send_simple_resp(c, "HTTP/1.1 503 Service Unavailable", "X-Async-Slot: err", "boom") < 0 { break }
        } else if u8_find(rb, 0, meta[0], "/slow") >= 0 {
            io_sleep(40)
            mut w = 0
            mut dummy = u8_buf(8)
            while w < 100 {
                let nr = io_net_read(c, dummy, 0, 8, 20)
                if nr == 0 || (nr < 0 && nr != -60) { break }
                w += 1
            }
            break
        } else if u8_find(rb, 0, meta[0], "/echo") >= 0 {
            let bl = meta[1]
            let hs = meta[0] + 4
            let bstr = str_from_u8(rb, hs, bl)
            if tst_send_simple_resp(c, "HTTP/1.1 201 Created", "Content-Type: text/plain", bstr) < 0 { break }
        } else {
            if tst_send_simple_resp(c, "HTTP/1.1 200 OK", "Content-Type: text/plain", "slot-ok") < 0 { break }
        }
    }
    io_close(c)
    return 0
}

fn srv_async2_accept(srv: int, m_stop: Mutex<i64_buf>) -> int {
    while 1 {
        if m_stop.lock(s => s[0]) != 0 { break }
        let c = io_net_accept(srv, 40)
        if c >= 0 { spawn srv_async2_conn(c) }
    }
    return 0
}

fn cancel_after_delay(cts: HttpCts, ms: int) -> int {
    io_sleep(ms)
    return http_cts_cancel(cts)
}

fn test_http_async_exchange_slots_cts_and_batch_get() -> int {
    let srv = io_listen("127.0.0.1", 0, 32)
    if srv < 0 { return 2101 }
    let port = io_socket(srv, 1)
    let m_stop = mutex(i64_buf(2))
    let st = spawn srv_async2_accept(srv, m_stop)

    mut fac = http_factory_new(8, 16)
    mut cfg = http_config_default("127.0.0.1", port)
    cfg.max_retries = 0
    cfg.cb_failure_threshold = 0
    cfg.total_timeout_ms = 5000
    mut cli = http_factory_create_client(fac, cfg)

    let pool = http_async_pool_new(cli, 4, 8, 512, 1024, 16)
    mut ex = http_exchange_new(512, 1024, 16)

    // 1. submit_get + await_into: full HttpExchange-slot parity (status, body, headers)
    let s0 = http_async_submit_get(pool, "/item")
    if s0 < 0 { return 2102 }
    if http_async_await_into(pool, s0, ex) != 0 { return 2103 }
    let hct = http_resp_header_find(ex, "content-type")
    if http_resp_status(ex) != 200 || http_resp_body_eq(ex, "slot-ok") == 0 || hct < 0 || http_resp_header_val_eq(ex, hct, "text/plain") == 0 {
        return 2104
    }

    // 2. submit_send (POST body) + await_any + per-slot header accessors + slot_to_exchange + await_any_into
    mut post_b = tst_str_bytes("hi-slot")
    let s1 = http_async_submit_send(pool, 2, "/echo", post_b, 0, len("hi-slot"))
    if s1 < 0 { return 2105 }
    let rd1 = http_async_await_any(pool)
    if rd1 != s1 || http_async_status(pool, rd1) != 201 || http_async_body_eq(pool, rd1, "hi-slot") == 0 {
        return 2106
    }
    let shct = http_async_header_find(pool, rd1, "content-type")
    if shct < 0 || http_async_header_val_eq(pool, rd1, shct, "text/plain") == 0 { return 2107 }
    if http_async_slot_to_exchange(pool, rd1, ex) != 0 || http_resp_body_eq(ex, "hi-slot") == 0 { return 2108 }
    let views = tst_async_views(pool, rd1, shct, ex)
    if views != 0 { return views }
    http_async_release(pool, rd1)

    let s2 = http_async_submit_get(pool, "/a2")
    let rd2 = http_async_await_any_into(pool, ex)
    if rd2 != s2 || http_resp_status(ex) != 200 || http_resp_body_eq(ex, "slot-ok") == 0 { return 2109 }

    // 3. Zero-alloc batch_get (12 items > max_slots=8) & batch_get_ex_tok (packed bodies + metadata)
    mut pbuf = u8_buf(512)
    mut poffs = i64_buf(16)
    mut plens = i64_buf(16)
    mut wp = 0
    mut i = 0
    while i < 12 {
        poffs[i] = wp
        let ln = u8_write_str(pbuf, wp, "/batch-ok")
        plens[i] = ln
        wp += ln
        i += 1
    }
    mut rcs = i64_buf(16)
    mut sts = i64_buf(16)
    let b_oks = http_async_batch_get(pool, pbuf, poffs, plens, 12, 0, rcs, sts)
    if b_oks != 12 { return 2110 }

    mut ok_cts = http_cts_new_timeout(4000)
    let ok_tok = http_cts_token(ok_cts)
    mut out_meta = i64_buf(16 * 8)
    mut out_bodies = u8_buf(1024)
    let bex_oks = http_async_batch_get_ex_tok(pool, pbuf, poffs, plens, 10, ok_tok, out_meta, out_bodies)
    if bex_oks != 10 { return 2111 }
    i = 0
    while i < 10 {
        let mo = i * 8
        if out_meta[mo] != 0 || out_meta[mo + 1] != 200 || out_meta[mo + 3] != 7 || out_meta[mo + 4] < 2 {
            return 2112
        }
        if u8_eq(out_bodies, out_meta[mo + 2], 7, "slot-ok") == 0 { return 2113 }
        i += 1
    }

    // 4. External HttpCts cancellation during submit_get_tok + batch_get_tok on /slow (< 300 ms)
    mut ext_cts = http_cts_new()
    let ext_tok = http_cts_token(ext_cts)
    let ss0 = http_async_submit_get_tok(pool, "/slow", ext_tok)
    let ss1 = http_async_submit_get_tok(pool, "/slow", ext_tok)
    if ss0 < 0 || ss1 < 0 { return 2114 }
    let t0 = clock_ns()
    let cf1 = spawn cancel_after_delay(ext_cts, 50)
    let rc0 = http_async_await_into(pool, ss0, ex)
    let cr0 = http_resp_cancel_reason(ex)
    let rc1 = http_async_await_into(pool, ss1, ex)
    let dt0 = (clock_ns() - t0) / 1000000
    let _cf1 = await cf1
    if rc0 != -110 || rc1 != -110 || cr0 != http_cancel_manual() || dt0 >= 300 { return 2115 }

    mut ext2 = http_cts_new()
    let ext2_tok = http_cts_token(ext2)
    wp = 0
    i = 0
    while i < 4 {
        poffs[i] = wp
        let ln = u8_write_str(pbuf, wp, "/slow")
        plens[i] = ln
        wp += ln
        i += 1
    }
    let t1 = clock_ns()
    let cf2 = spawn cancel_after_delay(ext2, 50)
    let c_oks = http_async_batch_get_tok(pool, pbuf, poffs, plens, 4, ext2_tok, rcs, sts)
    let dt1 = (clock_ns() - t1) / 1000000
    let _cf2 = await cf2
    if c_oks != 0 || dt1 >= 300 { return 2116 }
    i = 0
    while i < 4 {
        if rcs[i] != -110 { return 2117 }
        i += 1
    }

    // 5. External HttpCts byte_budget enforced across batch_get_ex_tok (20B budget for 12 x ~90B responses)
    mut bcts = http_cts_new()
    http_cts_set_byte_budget(bcts, 20)
    let btok = http_cts_token(bcts)
    wp = 0
    i = 0
    while i < 12 {
        poffs[i] = wp
        let ln = u8_write_str(pbuf, wp, "/bb")
        plens[i] = ln
        wp += ln
        i += 1
    }
    let bb_oks = http_async_batch_get_ex_tok(pool, pbuf, poffs, plens, 12, btok, out_meta, out_bodies)
    if bb_oks >= 12 { return 2118 }
    mut bb_cancelled = 0
    i = 0
    while i < 12 {
        if out_meta[i * 8] == -110 { bb_cancelled += 1 }
        i += 1
    }
    if bb_cancelled < 1 { return 2119 }

    http_async_clear_cts(pool)
    http_async_pool_close(pool)
    http_factory_close(fac)
    m_stop.lock(s => { s[0] = 1; 0 })
    if (await st) != 0 { return 2120 }
    io_close(srv)
    return 0
}

// ---------- Suite 22: HTTP/2 HttpExchange-Slots, HttpCts Stream Cancel & batch_get_tok ----------
fn srv_h2_v2_reply(fd: int, sid: int, first_rep: int) -> int {
    mut hpl = u8_buf(256)
    mut dpl = u8_buf(64)
    mut hp = 0
    hpl[hp] = 136; hp += 1 // :status: 200
    if first_rep != 0 {
        hpl[hp] = 64; hp += 1
        hpl[hp] = 8; hp += 1; hp += u8_write_str(hpl, hp, "x-h2-dyn")
        hpl[hp] = 5; hp += 1; hp += u8_write_str(hpl, hp, "h2-ok")
    } else {
        hpl[hp] = 190; hp += 1 // indexed dynamic entry #62
    }
    // Huffman "custom-key": "custom-value"
    hpl[hp] = 0; hp += 1
    hpl[hp] = 128 + 8; hp += 1
    hp += srv_h2_write_hex("25a849e95ba97d7f", hpl, hp)
    hpl[hp] = 128 + 9; hp += 1
    hp += srv_h2_write_hex("25a849e95bb8e8b4bf", hpl, hp)
    if srv_h2_write_frame(fd, 0, 1, 4, sid, hpl, hp) < 0 { return -1 }

    let dp = u8_write_str(dpl, 0, "h2-ex-ok")
    if srv_h2_write_frame(fd, 0, 0, 1, sid, dpl, dp) < 0 { return -2 }
    return 0
}

fn srv_h2_v2_single(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    mut rx = u8_buf(4096)
    mut dummy = u8_buf(8)
    if srv_h2_read_exact(c, 0, rx, 0, 24) != 24 { io_close(c); return -2 }
    if srv_h2_write_frame(c, 0, 4, 0, 0, dummy, 0) < 0 { io_close(c); return -3 }

    mut first_rep = 1
    mut rst_seen = 0
    while 1 {
        if srv_h2_read_exact(c, 0, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 {
            if srv_h2_read_exact(c, 0, rx, 0, flen) != flen { break }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, 0, 4, 1, 0, dummy, 0)
        } else if ftype == 1 {
            // Stream 5 (`sid == 5`) stays open until RST_STREAM from http2_await_tok
            if sid != 5 {
                if srv_h2_v2_reply(c, sid, first_rep) < 0 { break }
                first_rep = 0
            }
        } else if ftype == 3 && sid == 5 {
            rst_seen = 1
        } else if ftype == 7 {
            break
        }
    }
    io_close(c)
    if rst_seen == 1 { return 0 }
    return -9
}

fn test_http2_exchange_cts_and_batch_get() -> int {
    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 2201 }
    let port = io_socket(srv, 1)
    let st = spawn srv_h2_v2_single(srv)

    let conn = http2_connect("127.0.0.1", port, 0, 0, 16, 2048)
    if http2_is_open(conn) != 1 { io_close(srv); return 2202 }
    mut ex = http_exchange_new(512, 2048, 32)

    // 1. submit + await_into -> full HttpExchange (status, body, dynamic & Huffman headers)
    let s1 = http2_submit_get(conn, "/one")
    if s1 < 0 { http2_close(conn); io_close(srv); return 2203 }
    if http2_await_into(conn, s1, 4000, ex) != 0 { http2_close(conn); io_close(srv); return 2204 }
    let hd = http_resp_header_find(ex, "x-h2-dyn")
    let hk = http_resp_header_find(ex, "custom-key")
    if http_resp_status(ex) != 200 || http_resp_body_eq(ex, "h2-ex-ok") == 0 || hd < 0 || http_resp_header_val_eq(ex, hd, "h2-ok") == 0 || hk < 0 || http_resp_header_val_eq(ex, hk, "custom-value") == 0 {
        http2_close(conn); io_close(srv); return 2205
    }

    // 2. submit + await_any_into
    let s2 = http2_submit_get(conn, "/two")
    let d2 = http2_await_any_into(conn, 4000, ex)
    if d2 != s2 || http_resp_status(ex) != 200 || http_resp_body_eq(ex, "h2-ex-ok") == 0 {
        http2_close(conn); io_close(srv); return 2206
    }

    // 3. Stream 5 (sid=5): http2_await_tok cancelled via HttpCts -> sends RST_STREAM and returns -110
    let s3 = http2_submit_get(conn, "/slow")
    if s3 < 0 { http2_close(conn); io_close(srv); return 2207 }
    mut c_cts = http_cts_new()
    let c_tok = http_cts_token(c_cts)
    let t0 = clock_ns()
    let cf = spawn cancel_after_delay(c_cts, 40)
    let r3 = http2_await_tok(conn, s3, 4000, c_tok)
    let dt = (clock_ns() - t0) / 1000000
    let _cf = await cf
    http2_slot_release(conn, s3)
    if r3 != -110 || dt >= 300 { http2_close(conn); io_close(srv); return 2208 }

    // 4. http2_batch_get_tok: 12 concurrent GETs over 1 HTTP/2 socket
    mut pbuf = u8_buf(512)
    mut poffs = i64_buf(16)
    mut plens = i64_buf(16)
    mut wp = 0
    mut i = 0
    while i < 12 {
        poffs[i] = wp
        let ln = u8_write_str(pbuf, wp, "/batch")
        plens[i] = ln
        wp += ln
        i += 1
    }
    mut ok_cts = http_cts_new_timeout(5000)
    let ok_tok = http_cts_token(ok_cts)
    mut out_meta = i64_buf(16 * 8)
    mut out_bodies = u8_buf(1024)
    let oks = http2_batch_get_tok(conn, pbuf, poffs, plens, 12, ok_tok, out_meta, out_bodies)
    if oks != 12 { http2_close(conn); io_close(srv); return 2209 }
    i = 0
    while i < 12 {
        let mo = i * 8
        if out_meta[mo] != 0 || out_meta[mo + 1] != 200 || out_meta[mo + 3] != 8 || u8_eq(out_bodies, out_meta[mo + 2], 8, "h2-ex-ok") == 0 {
            http2_close(conn); io_close(srv); return 2210
        }
        i += 1
    }

    http2_close(conn)
    if (await st) != 0 { io_close(srv); return 2211 }
    io_close(srv)
    return 0
}

// ---------- Suite 23: HTTP/3 Over OpenSSL 3.5 QUIC + QPACK RFC 9204 + Multiplexing + HttpCts ----------
fn srv_h3_write_item_resp(strm: int) -> int {
    // QPACK HEADERS:
    //   [0, 0] prefix
    //   217 (0xC0 + 25 = :status: 200)
    //   238 (0xC0 + 46 = content-type: application/json)
    //   Literal Huffman name "custom-key" (8B) & value "custom-value" (9B)
    mut hpl = u8_buf(128)
    mut hp = 0
    hpl[hp] = 0; hpl[hp + 1] = 0; hp += 2
    hpl[hp] = 217; hp += 1
    hpl[hp] = 238; hp += 1
    hpl[hp] = 47; hpl[hp + 1] = 1; hp += 2
    hp += srv_h2_write_hex("25a849e95ba97d7f", hpl, hp)
    hpl[hp] = 128 + 9; hp += 1
    hp += srv_h2_write_hex("25a849e95bb8e8b4bf", hpl, hp)

    mut out = u8_buf(256)
    mut p = h3_write_varint(out, 0, 1) // HEADERS
    p = h3_write_varint(out, p, hp)
    buf_copy(out, p, hpl, 0, hp)
    p += hp

    // GREASE frame (type=0x21=33, len=3, "xyz") to prove clean skipping
    p = h3_write_varint(out, p, 33)
    p = h3_write_varint(out, p, 3)
    p += u8_write_str(out, p, "xyz")

    // DATA frame 1: "h3-"
    p = h3_write_varint(out, p, 0)
    p = h3_write_varint(out, p, 3)
    p += u8_write_str(out, p, "h3-")

    // DATA frame 2: "ok"
    p = h3_write_varint(out, p, 0)
    p = h3_write_varint(out, p, 2)
    p += u8_write_str(out, p, "ok")

    return io_quic_write(strm, out, 0, p, 1, 3000)
}

fn srv_h3_stream_worker(strm: int) -> int {
    mut rx = u8_buf(4096)
    let n0 = io_quic_read(strm, rx, 0, 4096, 3000)
    if n0 <= 0 { io_quic_close(strm); return 0 }
    if rx[0] == 0 {
        // Control uni-stream (0x00 + SETTINGS)
        io_quic_close(strm)
        return 0
    }
    mut tot = n0
    while tot < 4096 {
        let m = io_quic_read(strm, rx, tot, 4096 - tot, 3000)
        if m <= 0 { break }
        tot += m
    }

    mut out = u8_buf(512)
    if u8_find(rx, 0, tot, "/slow") >= 0 {
        io_sleep(350)
        mut p = h3_write_varint(out, 0, 1)
        p = h3_write_varint(out, p, 3)
        out[p] = 0; out[p + 1] = 0; out[p + 2] = 217
        p += 3
        let _w = io_quic_write(strm, out, 0, p, 1, 500)
    } else if u8_find(rx, 0, tot, "/echo") >= 0 {
        // Parse HEADERS then DATA frames to extract posted body
        mut iv = i64_buf(2)
        mut rp = h3_read_varint(rx, 0, tot, iv)
        rp = h3_read_varint(rx, rp, tot, iv)
        rp += iv[0]
        mut bpos = 0
        mut blen = 0
        if rp < tot {
            rp = h3_read_varint(rx, rp, tot, iv)
            if rp >= 0 && iv[0] == 0 {
                rp = h3_read_varint(rx, rp, tot, iv)
                if rp >= 0 { bpos = rp; blen = iv[0] }
            }
        }
        mut p = h3_write_varint(out, 0, 1)
        p = h3_write_varint(out, p, 8)
        // [0, 0] + Literal static name ref :status (idx 24 -> 01 0 1 15, + 9) + len 3 + "201"
        out[p] = 0; out[p + 1] = 0; out[p + 2] = 95; out[p + 3] = 9
        out[p + 4] = 3; p += 5
        p += u8_write_str(out, p, "201")
        p = h3_write_varint(out, p, 0)
        p = h3_write_varint(out, p, blen)
        if blen > 0 { buf_copy(out, p, rx, bpos, blen); p += blen }
        let _w = io_quic_write(strm, out, 0, p, 1, 3000)
    } else if u8_find(rx, 0, tot, "/item") >= 0 {
        let _w = srv_h3_write_item_resp(strm)
    } else {
        mut p = h3_write_varint(out, 0, 1)
        p = h3_write_varint(out, p, 3)
        out[p] = 0; out[p + 1] = 0; out[p + 2] = 217; p += 3
        p = h3_write_varint(out, p, 0)
        p = h3_write_varint(out, p, 4)
        p += u8_write_str(out, p, "m-ok")
        let _w = io_quic_write(strm, out, 0, p, 1, 3000)
    }
    io_quic_close(strm)
    return 1
}

fn srv_h3_accept_loop(lis: int, cert: str, key: str, m_stop: Mutex<i64_buf>) -> int {
    let qconn = io_quic_accept(lis, 5000)
    if qconn < 0 { return -1 }
    while 1 {
        if m_stop.lock(s => s[0]) != 0 { break }
        let s = io_quic_accept_stream(qconn, 50)
        if s >= 0 {
            spawn srv_h3_stream_worker(s)
        } else if s != -60 {
            break
        }
    }
    io_quic_close(qconn)
    return 0
}

fn test_http3_quic_qpack_multiplex_and_cts() -> int {
    if io_argc() < 2 { return 0 }
    let cert = io_arg(0)
    let key = io_arg(1)

    let sctx = http3_ctx_new(0, cert, key)
    let cctx = http3_ctx_new(2, "", "")
    if sctx <= 0 || cctx <= 0 { return 2301 }

    let lis = io_quic_listen(sctx, "127.0.0.1", 0)
    if lis < 0 { http3_ctx_close(cctx); http3_ctx_close(sctx); return 2302 }
    let port = io_quic_port(lis)
    let m_stop = mutex(i64_buf(2))
    let st = spawn srv_h3_accept_loop(lis, cert, key, m_stop)

    let conn = http3_connect("127.0.0.1", port, cctx, 4000)
    if http3_is_open(conn) != 1 {
        m_stop.lock(s => { s[0] = 1; 0 })
        http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx)
        return 2303
    }

    mut ex = http_exchange_new(2048, 8192, 32)

    // 1. GET /item: QPACK static + literal Huffman headers + GREASE skip + 2 DATA chunks
    if http3_get(conn, "/item", ex) != 0 {
        http3_close(conn); m_stop.lock(s => { s[0] = 1; 0 }); let _sw = await st
        http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); return 2304
    }
    let hct = http_resp_header_find(ex, "content-type")
    let hck = http_resp_header_find(ex, "custom-key")
    if http_resp_status(ex) != 200 || http_resp_body_eq(ex, "h3-ok") == 0 || hct < 0 || http_resp_header_val_eq(ex, hct, "application/json") == 0 || hck < 0 || http_resp_header_val_eq(ex, hck, "custom-value") == 0 {
        http3_close(conn); m_stop.lock(s => { s[0] = 1; 0 }); let _sw = await st
        http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); return 2305
    }

    // 2. POST /echo with body + 201 status via QPACK literal static name ref
    mut ok_cts = http_cts_new_timeout(4000)
    let ok_tok = http_cts_token(ok_cts)
    mut pdata = tst_str_bytes("quic-post")
    if http3_post_bytes_tok(conn, "/echo", pdata, 0, len("quic-post"), ex, ok_tok) != 0 {
        http3_close(conn); m_stop.lock(s => { s[0] = 1; 0 }); let _sw = await st
        http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); return 2306
    }
    if http_resp_status(ex) != 201 || http_resp_body_eq(ex, "quic-post") == 0 {
        http3_close(conn); m_stop.lock(s => { s[0] = 1; 0 }); let _sw = await st
        http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); return 2307
    }

    // 3. Concurrent multiplexed QUIC batch_get_tok: 16 requests across 8 workers over 1 QUIC conn
    mut pbuf = u8_buf(512)
    mut poffs = i64_buf(16)
    mut plens = i64_buf(16)
    mut wp = 0
    mut i = 0
    while i < 16 {
        poffs[i] = wp
        let ln = u8_write_str(pbuf, wp, "/multi")
        plens[i] = ln
        wp += ln
        i += 1
    }
    mut out_meta = i64_buf(16 * 8)
    mut out_bodies = u8_buf(1024)
    let oks = http3_batch_get_tok(conn, pbuf, poffs, plens, 16, ok_tok, out_meta, out_bodies)
    if oks != 16 || http3_streams_served(conn) < 18 {
        http3_close(conn); m_stop.lock(s => { s[0] = 1; 0 }); let _sw = await st
        http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); return 2308
    }
    i = 0
    while i < 16 {
        let mo = i * 8
        if out_meta[mo] != 0 || out_meta[mo + 1] != 200 || out_meta[mo + 3] != 4 || u8_eq(out_bodies, out_meta[mo + 2], 4, "m-ok") == 0 {
            http3_close(conn); m_stop.lock(s => { s[0] = 1; 0 }); let _sw = await st
            http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); return 2309
        }
        i += 1
    }

    // 4. HttpCts manual cancel on /slow (< 250 ms) + byte_budget enforcement
    mut s_cts = http_cts_new()
    let s_tok = http_cts_token(s_cts)
    let t0 = clock_ns()
    let cf = spawn cancel_after_delay(s_cts, 40)
    let rc_s = http3_get_tok(conn, "/slow", ex, s_tok)
    let dt_s = (clock_ns() - t0) / 1000000
    let _cf = await cf
    if rc_s != -110 || http_resp_cancel_reason(ex) != http_cancel_manual() || dt_s >= 250 {
        http3_close(conn); m_stop.lock(s => { s[0] = 1; 0 }); let _sw = await st
        http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); return 2310
    }

    mut bb_cts = http_cts_new()
    http_cts_set_byte_budget(bb_cts, 2)
    let bb_tok = http_cts_token(bb_cts)
    let rc_b = http3_get_tok(conn, "/item", ex, bb_tok)
    if rc_b != -110 || http_resp_cancel_reason(ex) != http_cancel_byte_budget() {
        http3_close(conn); m_stop.lock(s => { s[0] = 1; 0 }); let _sw = await st
        http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); return 2311
    }

    http3_close(conn)
    m_stop.lock(s => { s[0] = 1; 0 })
    if (await st) != 0 { http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); return 2312 }
    http3_ctx_close(cctx)
    io_quic_close(lis)
    http3_ctx_close(sctx)
    return 0
}

// ---------- Suite 24: Unified `Http` & `HttpOptions` Facade Across HTTP/1.1, HTTP/2 (TLS) & HTTP/3 (QUIC) ----------
fn srv_h2_tls_facade(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    if io_tls_alpn(ctx, "h2") != 0 { io_tls_free(ctx); return -11 }

    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -12 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -13 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 5000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }
    if io_tls_proto(t) != "h2" { io_tls_free(t); io_close(c); io_tls_free(ctx); return -15 }

    mut rx = u8_buf(4096)
    if srv_h2_read_exact(c, t, rx, 0, 24) != 24 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -16 }
    if srv_h2_write_frame(c, t, 4, 0, 0, dummy, 0) < 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -17 }

    mut hpl = u8_buf(256)
    mut dpl = u8_buf(256)
    while 1 {
        if srv_h2_read_exact(c, t, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 {
            if srv_h2_read_exact(c, t, rx, 0, flen) != flen { break }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, t, 4, 1, 0, dummy, 0)
        } else if ftype == 1 && (fflags & 1) != 0 {
            mut hp = 0
            hpl[hp] = 136; hp += 1 // :status: 200
            hpl[hp] = 0; hp += 1
            hpl[hp] = 12; hp += 1; hp += u8_write_str(hpl, hp, "content-type")
            hpl[hp] = 10; hp += 1; hp += u8_write_str(hpl, hp, "text/plain")
            if srv_h2_write_frame(c, t, 1, 4, sid, hpl, hp) < 0 { break }
            let dp = u8_write_str(dpl, 0, "slot-ok")
            if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
        } else if ftype == 0 && (fflags & 1) != 0 {
            mut hp = 0
            hpl[hp] = 8; hp += 1 // literal without indexing :status
            hpl[hp] = 3; hp += 1; hp += u8_write_str(hpl, hp, "201")
            if srv_h2_write_frame(c, t, 1, 4, sid, hpl, hp) < 0 { break }
            if flen > 0 { buf_copy(dpl, 0, rx, 0, flen) }
            if srv_h2_write_frame(c, t, 0, 1, sid, dpl, flen) < 0 { break }
        } else if ftype == 7 {
            break
        }
    }
    io_tls_free(t)
    io_close(c)
    io_tls_free(ctx)
    return 0
}

fn facade_exercise(
    factory: HttpFactory,
    port: int,
    opts: HttpOptions,
    exp_ct: str,
    exp_get: str,
    exp_batch: str,
    check_budget: int
) -> int {
    mut h = factory.client("127.0.0.1", port, opts)
    if h.is_open() != 1 { return 1 }
    h.timeout(4000)

    // 1. Concurrent non-blocking async: get_async + await_any + await_req
    let a0 = h.get_async("/item")
    let a1 = h.get_async("/item")
    if a0 < 0 || a1 < 0 { h.close(); return 2 }
    let first = h.await_any()
    if first < 0 || h.status() != 200 || h.body() != exp_get {
        h.close(); return 3
    }
    if h.header("content-type") != exp_ct || h.header_eq("content-type", exp_ct) == 0 {
        h.close(); return 4
    }
    mut other = a1
    if first == a1 { other = a0 }
    if h.await_req(other) != 0 || h.status() != 200 || h.body() != exp_get {
        h.close(); return 5
    }

    // 2. Direct fiber-async POST
    if h.post("/echo", "unified-ok") != 0 || h.status() != 201 || h.body_eq("unified-ok") == 0 {
        h.close(); return 6
    }

    // 3. Parallel multiplexed batch_get
    mut pbuf = u8_buf(256)
    mut poffs = i64_buf(8)
    mut plens = i64_buf(8)
    mut wp = 0
    mut i = 0
    while i < 8 {
        poffs[i] = wp
        let ln = u8_write_str(pbuf, wp, "/multi")
        plens[i] = ln
        wp += ln
        i += 1
    }
    mut out_meta = i64_buf(64)
    mut out_bodies = u8_buf(512)
    let oks = h.batch_get(pbuf, poffs, plens, 8, out_meta, out_bodies)
    if oks != 8 { h.close(); return 7 }
    i = 0
    while i < 8 {
        let mo = i * 8
        if out_meta[mo] != 0 || out_meta[mo + 1] != 200 || out_meta[mo + 3] != len(exp_batch) {
            h.close(); return 8
        }
        if u8_eq(out_bodies, out_meta[mo + 2], len(exp_batch), exp_batch) == 0 {
            h.close(); return 9
        }
        i += 1
    }

    // 4. Zero-alloc chunked streaming (2-byte chunks across all 3 protocols)
    if h.stream_get("/item") != 0 { h.close(); return 10 }
    mut chunk = u8_buf(4)
    mut acc = u8_buf(64)
    mut tot = 0
    while 1 {
        let nr = h.stream_read(chunk, 0, 2)
        if nr < 0 { h.stream_close(); h.close(); return 11 }
        if nr == 0 { break }
        buf_copy(acc, tot, chunk, 0, nr)
        tot += nr
    }
    if h.status() != 200 || h.header("content-type") != exp_ct {
        h.stream_close(); h.close(); return 12
    }
    if tot != len(exp_get) || h.stream_total_read() != tot || u8_eq(acc, 0, tot, exp_get) == 0 {
        h.stream_close(); h.close(); return 13
    }
    h.stream_close()

    if check_budget != 0 {
        h.byte_budget(2)
        if h.get("/item") != -110 || h.cancel_reason() != http_cancel_byte_budget() {
            h.close(); return 14
        }
    }

    h.close()
    return 0
}

fn test_singleton_factory_unified_async_streaming_v1_v2_v3() -> int {
    if io_argc() < 2 { return 0 }
    let cert = io_arg(0)
    let key = io_arg(1)

    // ONE application singleton factory shared across all clients & protocols
    let factory = http_factory_with_ca(32, 32, cert)

    // 1. Shared keep-alive pool proof across 2 clients + unified HTTP/1.1 facade
    let s1 = io_listen("127.0.0.1", 0, 16)
    if s1 < 0 { factory.close(); return 2401 }
    let p1 = io_socket(s1, 1)
    let st1_stop = mutex(i64_buf(2))
    let st1 = spawn srv_async2_accept(s1, st1_stop)

    let o_def = HttpOptions {}
    let o1 = HttpOptions { version: 1 }
    mut c1 = factory.client("127.0.0.1", p1, o_def)
    mut c2 = factory.client("127.0.0.1", p1, o1)
    if c1.get("/item") != 0 || c1.status() != 200 { c1.close(); c2.close(); factory.close(); return 2405 }
    c1.close()
    if c2.get("/item") != 0 || c2.status() != 200 { c2.close(); factory.close(); return 2406 }
    c2.close()
    mut fstats = i64_buf(24)
    factory.stats(fstats)
    if fstats[1] != 1 || fstats[2] < 1 {
        st1_stop.lock(s => { s[0] = 1; 0 }); let _w = await st1; io_close(s1); factory.close(); return 2407
    }

    let r1 = facade_exercise(factory, p1, o1, "text/plain", "slot-ok", "slot-ok", 0)
    st1_stop.lock(s => { s[0] = 1; 0 })
    let _w1 = await st1
    io_close(s1)
    if r1 != 0 { factory.close(); return 2410 + r1 }

    // 2. HTTP/2 over TLS ALPN "h2" via SAME factory & facade_exercise (only opts changed!)
    let s2 = io_listen("127.0.0.1", 0, 8)
    if s2 < 0 { factory.close(); return 2402 }
    let p2 = io_socket(s2, 1)
    let st2 = spawn srv_h2_tls_facade(s2, cert, key)

    let o2 = HttpOptions { version: 2, tls: 1, timeout_ms: 4000 }
    let r2 = facade_exercise(factory, p2, o2, "text/plain", "slot-ok", "slot-ok", 0)
    if (await st2) != 0 { io_close(s2); factory.close(); return 2430 }
    io_close(s2)
    if r2 != 0 { factory.close(); return 2430 + r2 }

    // 3. HTTP/3 over OpenSSL 3.5 QUIC via SAME factory & facade_exercise (only opts changed!)
    let sc3 = http3_ctx_new(0, cert, key)
    if sc3 <= 0 { factory.close(); return 2403 }
    let lis3 = io_quic_listen(sc3, "127.0.0.1", 0)
    if lis3 < 0 { http3_ctx_close(sc3); factory.close(); return 2404 }
    let p3 = io_quic_port(lis3)
    let st3_stop = mutex(i64_buf(2))
    let st3 = spawn srv_h3_accept_loop(lis3, cert, key, st3_stop)

    let o3 = HttpOptions { ..http_options(), version: 3, insecure: 1 }
    let r3 = facade_exercise(factory, p3, o3, "application/json", "h3-ok", "m-ok", 1)
    st3_stop.lock(s => { s[0] = 1; 0 })
    if (await st3) != 0 { io_quic_close(lis3); http3_ctx_close(sc3); factory.close(); return 2450 }
    io_quic_close(lis3)
    http3_ctx_close(sc3)
    if factory.clients_created() < 5 { factory.close(); return 2469 }
    factory.close()
    if r3 != 0 { return 2450 + r3 }

    return 0
}

// ---------- Suite 25: C#-Style Auto Protocol Negotiation (ALPN + Alt-Svc + Per-Origin Cache + Policies) ----------
fn srv_h2_tls_altsvc(srv: int, cert: str, key: str, h3_port: int) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    if io_tls_alpn(ctx, "h2") != 0 { io_tls_free(ctx); return -11 }

    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -12 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -13 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 5000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }

    mut rx = u8_buf(4096)
    if srv_h2_read_exact(c, t, rx, 0, 24) != 24 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -16 }
    if srv_h2_write_frame(c, t, 4, 0, 0, dummy, 0) < 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -17 }

    mut alt_val = u8_buf(64)
    mut av_p = u8_write_str(alt_val, 0, "h3=")
    alt_val[av_p] = 34; av_p += 1 // '"'
    alt_val[av_p] = 58; av_p += 1 // ':'
    av_p += u8_write_int(alt_val, av_p, h3_port)
    alt_val[av_p] = 34; av_p += 1 // '"'
    av_p += u8_write_str(alt_val, av_p, "; ma=3600")

    mut hpl = u8_buf(256)
    mut dpl = u8_buf(256)
    while 1 {
        if srv_h2_read_exact(c, t, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 {
            if srv_h2_read_exact(c, t, rx, 0, flen) != flen { break }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, t, 4, 1, 0, dummy, 0)
        } else if ftype == 1 && (fflags & 1) != 0 {
            mut hp = 0
            hpl[hp] = 136; hp += 1 // :status: 200
            hpl[hp] = 0; hp += 1
            hpl[hp] = 7; hp += 1; hp += u8_write_str(hpl, hp, "alt-svc")
            hpl[hp] = av_p; hp += 1
            buf_copy(hpl, hp, alt_val, 0, av_p); hp += av_p
            if srv_h2_write_frame(c, t, 1, 4, sid, hpl, hp) < 0 { break }
            let dp = u8_write_str(dpl, 0, "h2-alt")
            if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
        } else if ftype == 7 {
            break
        }
    }
    io_tls_free(t)
    io_close(c)
    io_tls_free(ctx)
    return 0
}

fn srv_h1_tls_single_accept(srv: int, cert: str, key: str, expect_req: int) -> int {
    // Plain TLS server without ALPN "h2"; accepts EXACTLY ONE TCP connection!
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -11 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -12 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 5000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -13 }

    if expect_req != 0 {
        mut rb = u8_buf(2048)
        if srv_tls_read_req(t, rb, 2048) <= 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }
        mut wb = u8_buf(256)
        mut p = u8_write_str(wb, 0, "HTTP/1.1 200 OK")
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "Connection: close")
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "Content-Length: 9")
        p = tst_write_crlf(wb, p)
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "h1-tls-ok")
        if srv_tls_write_all(t, wb, p) < 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -15 }
    } else {
        mut rb = u8_buf(64)
        let _r = io_tls_net(t, 1, rb, 0, 64, 1000)
    }

    io_tls_free(t)
    io_close(c)
    io_tls_free(ctx)
    return 0
}

fn test_auto_protocol_negotiation_alpn_altsvc_and_policies() -> int {
    if io_argc() < 2 { return 0 }
    let cert = io_arg(0)
    let key = io_arg(1)

    let factory = http_factory_with_ca(32, 32, cert)
    let auto_tls = HttpOptions { tls: 1, insecure: 1, timeout_ms: 4000 }

    // 1 + 2. H2 TLS server advertises Alt-Svc: h3=":PORT_H3"; ma=3600 -> auto H2 then auto-upgrade H3!
    let sc3 = http3_ctx_new(0, cert, key)
    if sc3 <= 0 { factory.close(); return 2501 }
    let lis3 = io_quic_listen(sc3, "127.0.0.1", 0)
    if lis3 < 0 { http3_ctx_close(sc3); factory.close(); return 2502 }
    let p_h3 = io_quic_port(lis3)
    let st3_stop = mutex(i64_buf(2))
    let st3 = spawn srv_h3_accept_loop(lis3, cert, key, st3_stop)

    let s_h2 = io_listen("127.0.0.1", 0, 8)
    if s_h2 < 0 { st3_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3; io_quic_close(lis3); http3_ctx_close(sc3); factory.close(); return 2503 }
    let p_h2 = io_socket(s_h2, 1)
    let st_h2 = spawn srv_h2_tls_altsvc(s_h2, cert, key, p_h3)

    mut c_auto1 = factory.client("127.0.0.1", p_h2, auto_tls)
    if c_auto1.is_open() != 1 || c_auto1.version() != 2 || factory.cached_proto("127.0.0.1", p_h2) != 2 {
        c_auto1.close(); let _wh = await st_h2; io_close(s_h2)
        st3_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3; io_quic_close(lis3); http3_ctx_close(sc3); factory.close()
        return 2504
    }
    if c_auto1.get("/item") != 0 || c_auto1.status() != 200 || c_auto1.body_eq("h2-alt") == 0 {
        c_auto1.close(); let _wh = await st_h2; io_close(s_h2)
        st3_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3; io_quic_close(lis3); http3_ctx_close(sc3); factory.close()
        return 2505
    }
    // Alt-Svc: h3=":p_h3" must have promoted origin (127.0.0.1, p_h2) in factory cache to H3!
    if factory.cached_proto("127.0.0.1", p_h2) != 3 {
        c_auto1.close(); let _wh = await st_h2; io_close(s_h2)
        st3_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3; io_quic_close(lis3); http3_ctx_close(sc3); factory.close()
        return 2506
    }
    c_auto1.close()
    if (await st_h2) != 0 {
        io_close(s_h2); st3_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3; io_quic_close(lis3); http3_ctx_close(sc3); factory.close()
        return 2507
    }
    io_close(s_h2)

    // Second client on SAME (127.0.0.1, p_h2) with SAME auto_tls automatically connects via HTTP/3 (QUIC)!
    mut c_auto2 = factory.client("127.0.0.1", p_h2, auto_tls)
    if c_auto2.is_open() != 1 || c_auto2.version() != 3 {
        c_auto2.close(); st3_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3; io_quic_close(lis3); http3_ctx_close(sc3); factory.close()
        return 2508
    }
    if c_auto2.get("/item") != 0 || c_auto2.status() != 200 || c_auto2.body_eq("h3-ok") == 0 {
        c_auto2.close(); st3_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3; io_quic_close(lis3); http3_ctx_close(sc3); factory.close()
        return 2509
    }
    c_auto2.close()
    st3_stop.lock(s => { s[0] = 1; 0 })
    if (await st3) != 0 { io_quic_close(lis3); http3_ctx_close(sc3); factory.close(); return 2512 }
    io_quic_close(lis3)
    http3_ctx_close(sc3)

    // 4. Direct auto on UDP-only QUIC port p_h3b (no TCP listener on p_h3b) -> falls through TCP refused to H3!
    let sc3b = http3_ctx_new(0, cert, key)
    if sc3b <= 0 { factory.close(); return 2524 }
    let lis3b = io_quic_listen(sc3b, "127.0.0.1", 0)
    if lis3b < 0 { http3_ctx_close(sc3b); factory.close(); return 2525 }
    let p_h3b = io_quic_port(lis3b)
    let st3b_stop = mutex(i64_buf(2))
    let st3b = spawn srv_h3_accept_loop(lis3b, cert, key, st3b_stop)

    mut c_udp_h3 = factory.client("127.0.0.1", p_h3b, auto_tls)
    if c_udp_h3.is_open() != 1 || c_udp_h3.version() != 3 || factory.cached_proto("127.0.0.1", p_h3b) != 3 {
        c_udp_h3.close(); st3b_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3b; io_quic_close(lis3b); http3_ctx_close(sc3b); factory.close()
        return 2510
    }
    if c_udp_h3.get("/item") != 0 || c_udp_h3.status() != 200 || c_udp_h3.body_eq("h3-ok") == 0 {
        c_udp_h3.close(); st3b_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3b; io_quic_close(lis3b); http3_ctx_close(sc3b); factory.close()
        return 2511
    }
    c_udp_h3.close()
    st3b_stop.lock(s => { s[0] = 1; 0 })
    if (await st3b) != 0 { io_quic_close(lis3b); http3_ctx_close(sc3b); factory.close(); return 2526 }
    io_quic_close(lis3b)
    http3_ctx_close(sc3b)

    // 3. Single-accept TLS H1.1 server (no ALPN "h2") -> auto fallback seeds live TLS socket (0 extra handshakes)!
    let s_h1 = io_listen("127.0.0.1", 0, 8)
    if s_h1 < 0 { factory.close(); return 2513 }
    let p_h1 = io_socket(s_h1, 1)
    let st_h1 = spawn srv_h1_tls_single_accept(s_h1, cert, key, 1)

    mut c_h1 = factory.client("127.0.0.1", p_h1, auto_tls)
    if c_h1.is_open() != 1 || c_h1.version() != 1 || factory.cached_proto("127.0.0.1", p_h1) != 1 {
        c_h1.close(); let _w = await st_h1; io_close(s_h1); factory.close(); return 2514
    }
    if c_h1.get("/item") != 0 || c_h1.status() != 200 || c_h1.body_eq("h1-tls-ok") == 0 {
        c_h1.close(); let _w = await st_h1; io_close(s_h1); factory.close(); return 2515
    }
    c_h1.close()
    if (await st_h1) != 0 { io_close(s_h1); factory.close(); return 2516 }
    io_close(s_h1)

    // 5. OrLower from version=3 against H2-only server (no QUIC) -> gracefully falls back to H2!
    let s_h2_only = io_listen("127.0.0.1", 0, 8)
    if s_h2_only < 0 { factory.close(); return 2517 }
    let p_h2_only = io_socket(s_h2_only, 1)
    let st_h2_only = spawn srv_h2_tls_facade(s_h2_only, cert, key)

    let opts_or_lower = HttpOptions {
        version: 3,
        policy: http_policy_or_lower(),
        tls: 1,
        insecure: 1,
        timeout_ms: 300
    }
    mut c_or_low = factory.client("127.0.0.1", p_h2_only, opts_or_lower)
    if c_or_low.is_open() != 1 || c_or_low.version() != 2 {
        c_or_low.close(); let _w = await st_h2_only; io_close(s_h2_only); factory.close(); return 2518
    }
    if c_or_low.get("/item") != 0 || c_or_low.status() != 200 || c_or_low.body_eq("slot-ok") == 0 {
        c_or_low.close(); let _w = await st_h2_only; io_close(s_h2_only); factory.close(); return 2519
    }
    c_or_low.close()
    if (await st_h2_only) != 0 { io_close(s_h2_only); factory.close(); return 2520 }
    io_close(s_h2_only)

    // 6. Exact policy v2 against TLS H1.1-only server -> refuses downgrade (is_open == 0)!
    let s_ex = io_listen("127.0.0.1", 0, 8)
    if s_ex < 0 { factory.close(); return 2521 }
    let p_ex = io_socket(s_ex, 1)
    let st_ex = spawn srv_h1_tls_single_accept(s_ex, cert, key, 0)

    let opts_exact = HttpOptions {
        version: 2,
        policy: http_policy_exact(),
        tls: 1,
        insecure: 1,
        timeout_ms: 3000
    }
    mut c_ex = factory.client("127.0.0.1", p_ex, opts_exact)
    let ex_open = c_ex.is_open()
    c_ex.close()
    let _we = await st_ex
    io_close(s_ex)
    if ex_open != 0 { factory.close(); return 2522 }

    factory.clear_proto_cache()
    if factory.cached_proto("127.0.0.1", p_h2) != 0 { factory.close(); return 2523 }
    factory.close()
    return 0
}


// ---------- Suite 26: Advanced `HttpHandler` Pipeline (Onion, Header Injection across H1/H2/H3, Cache, 401 Refresh+Retry, StatusGuard, Mock) ----------
struct RefreshOn401Handler {
    auth: HttpBearerAuthHandler,
    new_tok: str
}
impl HttpHandler for RefreshOn401Handler {
    fn on_response(mut self, mut ctx: HttpContext) -> int {
        if ctx.status() == 401 && ctx.attempt() == 0 {
            let _s = http_bearer_auth_set_token(self.auth, self.new_tok)
            let _r = ctx.retry(0)
        }
        return 0
    }
}

struct MockReplyHandler {
    trigger_path: str,
    code: int,
    body: str
}
impl HttpHandler for MockReplyHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        if ctx.path() == self.trigger_path {
            return ctx.respond(self.code, self.body)
        }
        return 0
    }
}

fn srv_h1_handler_check(srv: int, cached_hits: atomic_i64) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -10 }
    mut rb = u8_buf(4096)
    mut wb = u8_buf(512)
    mut rm = i64_buf(4)
    while 1 {
        let nr = tst_read_one_req(c, rb, 4096, rm)
        if nr <= 0 { break }
        mut code = 400
        mut cstr = "400 Bad Request"
        mut rbody = "bad"
        if u8_find(rb, 0, nr, "/api/v1/cached") >= 0 {
            let _h = atomic_add(cached_hits, 1)
            code = 200; cstr = "200 OK"; rbody = "cached-v1"
        } else if u8_find(rb, 0, nr, "/api/v1/secret") >= 0 {
            if u8_find(rb, 0, nr, "Bearer fresh-tok") >= 0 {
                code = 200; cstr = "200 OK"; rbody = "authed-ok"
            } else {
                code = 401; cstr = "401 Unauthorized"; rbody = "unauth"
            }
        } else if u8_find(rb, 0, nr, "/api/v1/err503") >= 0 {
            code = 503; cstr = "503 Service Unavailable"; rbody = "busy"
        } else if u8_find(rb, 0, nr, "/api/v1/check") >= 0
            && u8_find(rb, 0, nr, "Bearer tok-1") >= 0
            && u8_find(rb, 0, nr, "x-custom: yes") >= 0
            && u8_find(rb, 0, nr, "x-trace-id: tr-") >= 0 {
            code = 200; cstr = "200 OK"; rbody = "h1-mw-ok"
        }
        mut p = u8_write_str(wb, 0, "HTTP/1.1 ")
        p += u8_write_str(wb, p, cstr)
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "Connection: keep-alive")
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "Content-Length: ")
        p += u8_write_int(wb, p, len(rbody))
        p = tst_write_crlf(wb, p)
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, rbody)
        if tst_send_all(c, wb, 0, p) < 0 { break }
    }
    io_close(c)
    return 0
}

fn srv_h2_tls_handler_check(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    if io_tls_alpn(ctx, "h2") != 0 { io_tls_free(ctx); return -11 }

    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -12 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -13 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 5000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }

    mut rx = u8_buf(4096)
    if srv_h2_read_exact(c, t, rx, 0, 24) != 24 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -16 }
    if srv_h2_write_frame(c, t, 4, 0, 0, dummy, 0) < 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -17 }

    mut hpl = u8_buf(256)
    mut dpl = u8_buf(256)
    while 1 {
        if srv_h2_read_exact(c, t, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 {
            if srv_h2_read_exact(c, t, rx, 0, flen) != flen { break }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, t, 4, 1, 0, dummy, 0)
        } else if ftype == 1 && (fflags & 1) != 0 {
            mut ok = 0
            if u8_find(rx, 0, flen, "/api/v1/check") >= 0
                && u8_find(rx, 0, flen, "Bearer tok-1") >= 0
                && u8_find(rx, 0, flen, "x-custom") >= 0
                && u8_find(rx, 0, flen, "yes") >= 0
                && u8_find(rx, 0, flen, "x-trace-id") >= 0
                && u8_find(rx, 0, flen, "tr-") >= 0 {
                ok = 1
            }
            mut hp = 0
            if ok != 0 {
                hpl[hp] = 136; hp += 1 // :status 200
            } else {
                hpl[hp] = 8; hp += 1; hpl[hp] = 3; hp += 1; hp += u8_write_str(hpl, hp, "400")
            }
            if srv_h2_write_frame(c, t, 1, 4, sid, hpl, hp) < 0 { break }
            mut rbody = "bad"
            if ok != 0 { rbody = "h2-mw-ok" }
            let dp = u8_write_str(dpl, 0, rbody)
            if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
        } else if ftype == 7 {
            break
        }
    }
    io_tls_free(t)
    io_close(c)
    io_tls_free(ctx)
    return 0
}

fn srv_h3_handler_worker(strm: int) -> int {
    mut rx = u8_buf(4096)
    let n0 = io_quic_read(strm, rx, 0, 4096, 3000)
    if n0 <= 0 { io_quic_close(strm); return 0 }
    if rx[0] == 0 { io_quic_close(strm); return 0 }
    mut tot = n0
    while tot < 4096 {
        let m = io_quic_read(strm, rx, tot, 4096 - tot, 3000)
        if m <= 0 { break }
        tot += m
    }
    mut ok = 0
    if u8_find(rx, 0, tot, "/api/v1/check") >= 0
        && u8_find(rx, 0, tot, "Bearer tok-1") >= 0
        && u8_find(rx, 0, tot, "x-custom") >= 0
        && u8_find(rx, 0, tot, "yes") >= 0
        && u8_find(rx, 0, tot, "x-trace-id") >= 0
        && u8_find(rx, 0, tot, "tr-") >= 0 {
        ok = 1
    }
    mut out = u8_buf(256)
    mut p = h3_write_varint(out, 0, 1)
    if ok != 0 {
        p = h3_write_varint(out, p, 3)
        out[p] = 0; out[p + 1] = 0; out[p + 2] = 217; p += 3
        p = h3_write_varint(out, p, 0)
        p = h3_write_varint(out, p, 8)
        p += u8_write_str(out, p, "h3-mw-ok")
    } else {
        p = h3_write_varint(out, p, 8)
        out[p] = 0; out[p + 1] = 0; out[p + 2] = 95; out[p + 3] = 9; out[p + 4] = 3; p += 5
        p += u8_write_str(out, p, "400")
        p = h3_write_varint(out, p, 0)
        p = h3_write_varint(out, p, 3)
        p += u8_write_str(out, p, "bad")
    }
    let _w = io_quic_write(strm, out, 0, p, 1, 3000)
    io_quic_close(strm)
    return 0
}

fn srv_h3_handler_accept_loop(lis: int, m_stop: Mutex<i64_buf>) -> int {
    let qconn = io_quic_accept(lis, 5000)
    if qconn < 0 { return -1 }
    while 1 {
        if m_stop.lock(s => s[0]) != 0 { break }
        let s = io_quic_accept_stream(qconn, 50)
        if s >= 0 { spawn srv_h3_handler_worker(s) }
        else if s != -60 { break }
    }
    io_quic_close(qconn)
    return 0
}

fn test_advanced_http_handlers_onion_auth_cache_retry_h1_h2_h3() -> int {
    if io_argc() < 2 { return 0 }
    let cert = io_arg(0)
    let key = io_arg(1)

    let factory = http_factory_with_ca(32, 32, cert)
    mut metrics = http_metrics_handler()
    if factory.add_handler(metrics) != 1 { factory.close(); return 2601 }
    if factory.add_handler(http_trace_id_handler("x-trace-id", "tr-")) != 2 { factory.close(); return 2602 }
    if factory.handler_count() != 2 { factory.close(); return 2603 }

    mut base_h = http_base_path_handler("/api/v1")
    mut auth_h = http_bearer_auth_handler("tok-1")
    mut auth_clone = HttpBearerAuthHandler { tok_buf: auth_h.tok_buf, tok_len: auth_h.tok_len }
    mut custom_h = http_header_handler("x-custom", "yes")
    mut cache_h = http_cache_handler(8, 5000)
    mut refresh_h = RefreshOn401Handler { auth: auth_clone, new_tok: "fresh-tok" }
    mut guard_h = http_status_guard_handler(400)
    mut mock_h = MockReplyHandler { trigger_path: "/api/v1/mock", code: 202, body: "mocked-mw" }

    // 1. HTTP/1.1: header injection + base-path + Cache HIT + 401 refresh & replay + StatusGuard + Mock short-circuit
    let s1 = io_listen("127.0.0.1", 0, 8)
    if s1 < 0 { factory.close(); return 2604 }
    let p1 = io_socket(s1, 1)
    let cached_hits = atomic_i64(0)
    let st1 = spawn srv_h1_handler_check(s1, cached_hits)

    let o1 = HttpOptions { version: 1, retries: 0, timeout_ms: 4000 }
    mut c1 = factory.client("127.0.0.1", p1, o1)
    if c1.is_open() != 1 { c1.close(); io_close(s1); factory.close(); return 2605 }
    c1.add_handler(base_h)
    c1.add_handler(auth_h)
    c1.add_handler(custom_h)
    c1.add_handler(guard_h)
    c1.add_handler(refresh_h)
    c1.add_handler(cache_h)
    c1.add_handler(mock_h)
    if c1.handler_count() != 7 { c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2606 }

    if c1.get("/check") != 0 || c1.status() != 200 || c1.body_eq("h1-mw-ok") == 0 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2607
    }

    // Cache miss -> hits server once; second call -> short-circuit hit (server count stays 1!)
    if c1.get("/cached") != 0 || c1.status() != 200 || c1.body_eq("cached-v1") == 0 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2608
    }
    if c1.get("/cached") != 0 || c1.status() != 200 || c1.body_eq("cached-v1") == 0 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2609
    }
    // /check missed (1) + first /cached missed (2); second /cached hit (1) while server hits stayed 1
    if atomic_load(cached_hits) != 1 || http_cache_misses(cache_h) != 2 || http_cache_hits(cache_h) != 1 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2610
    }

    http_cache_clear(cache_h)
    if http_cache_hits(cache_h) != 0 || http_cache_misses(cache_h) != 0 { return 3565 }

    // Mock short-circuit inside client pipeline (unwinds metrics short_circuits counter!)
    if c1.get("/mock") != 0 || c1.status() != 202 || c1.body_eq("mocked-mw") == 0 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2611
    }
    if http_metrics_short_circuits(metrics) != 2 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2612
    }

    // Custom 401 -> RefreshOn401Handler rotates token -> transparent replay returns 200 "authed-ok"!
    if c1.get("/secret") != 0 || c1.status() != 200 || c1.body_eq("authed-ok") == 0 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2613
    }

    // HttpStatusGuardHandler marks 503 as error (-115) while preserving status == 503
    if c1.get("/err503") != http_err_status() || c1.status() != 503 || c1.err() != http_err_status() {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2614
    }
    c1.close()
    if (await st1) != 0 { io_close(s1); factory.close(); return 2615 }
    io_close(s1)

    // Restore token for HTTP/2 & HTTP/3 header checks
    http_bearer_auth_set_token(auth_h, "tok-1")

    // 2. HTTP/2 (TLS ALPN "h2"): same factory + client handlers inject path & headers via HPACK
    let s2 = io_listen("127.0.0.1", 0, 8)
    if s2 < 0 { factory.close(); return 2616 }
    let p2 = io_socket(s2, 1)
    let st2 = spawn srv_h2_tls_handler_check(s2, cert, key)

    let o2 = HttpOptions { version: 2, tls: 1, insecure: 1, timeout_ms: 4000 }
    mut c2 = factory.client("127.0.0.1", p2, o2)
    if c2.is_open() != 1 { c2.close(); let _w = await st2; io_close(s2); factory.close(); return 2617 }
    c2.add_handler(http_base_path_handler("/api/v1"))
    c2.add_handler(auth_h)
    c2.add_handler(http_header_handler("x-custom", "yes"))
    if c2.get("/check") != 0 || c2.status() != 200 || c2.body_eq("h2-mw-ok") == 0 {
        c2.close(); let _w = await st2; io_close(s2); factory.close(); return 2618
    }
    c2.close()
    if (await st2) != 0 { io_close(s2); factory.close(); return 2619 }
    io_close(s2)

    // 3. HTTP/3 (QUIC): same factory + client handlers inject path & headers via QPACK
    let sc3 = http3_ctx_new(0, cert, key)
    if sc3 <= 0 { factory.close(); return 2620 }
    let lis3 = io_quic_listen(sc3, "127.0.0.1", 0)
    if lis3 < 0 { http3_ctx_close(sc3); factory.close(); return 2621 }
    let p3 = io_quic_port(lis3)
    let st3_stop = mutex(i64_buf(2))
    let st3 = spawn srv_h3_handler_accept_loop(lis3, st3_stop)

    let o3 = HttpOptions { version: 3, insecure: 1, timeout_ms: 4000 }
    mut c3 = factory.client("127.0.0.1", p3, o3)
    if c3.is_open() != 1 {
        c3.close(); st3_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3
        io_quic_close(lis3); http3_ctx_close(sc3); factory.close(); return 2622
    }
    c3.add_handler(http_base_path_handler("/api/v1"))
    c3.add_handler(auth_h)
    c3.add_handler(http_header_handler("x-custom", "yes"))
    if c3.get("/check") != 0 || c3.status() != 200 || c3.body_eq("h3-mw-ok") == 0 {
        c3.close(); st3_stop.lock(s => { s[0] = 1; 0 }); let _w = await st3
        io_quic_close(lis3); http3_ctx_close(sc3); factory.close(); return 2623
    }
    c3.close()
    st3_stop.lock(s => { s[0] = 1; 0 })
    if (await st3) != 0 { io_quic_close(lis3); http3_ctx_close(sc3); factory.close(); return 2624 }
    io_quic_close(lis3)
    http3_ctx_close(sc3)

    // Verify HttpMetricsHandler captured all attempts (including retry attempt 0 = 401 & attempt 1 = 200, plus guard -115)
    if http_metrics_avg_ns(metrics) <= 0 || http_metrics_avg_ns(metrics) > http_metrics_max_ns(metrics) { return 3566 }
    if http_metrics_total(metrics) < 9 || http_metrics_ok_2xx(metrics) < 7 || http_metrics_transport_err(metrics) < 1 || http_metrics_max_ns(metrics) <= 0 {
        factory.close()
        return 2625
    }

    factory.close()
    return 0
}


// ---------- Suite 27: Fluent `HttpFactoryBuilder` & `HttpClientBuilder` Alternative ----------
fn test_factory_and_client_builders_fluent_api() -> int {
    if io_argc() < 2 { return 0 }
    let cert = io_arg(0)
    let key = io_arg(1)

    mut metrics = http_metrics_handler()
    let factory = http_factory_builder()
        .max_conns(32, 32)
        .ca_file(cert)
        .handler(metrics)
        .trace_id("x-trace-id", "tr-")
        .build()
    if factory.handler_count() != 2 { factory.close(); return 2701 }

    // Client #1: HTTP/1.1 via fluent factory.builder(...) + external HttpOptions
    let s1 = io_listen("127.0.0.1", 0, 8)
    if s1 < 0 { factory.close(); return 2702 }
    let p1 = io_socket(s1, 1)
    let cached_hits = atomic_i64(0)
    let st1 = spawn srv_h1_handler_check(s1, cached_hits)

    let o1 = HttpOptions {
        version: 1,
        retries: 0,
        timeout_ms: 4000
    }
    mut c1 = factory.builder("127.0.0.1", p1)
        .options(o1)
        .base_path("/api/v1")
        .bearer_auth("tok-1")
        .header("x-custom", "yes")
        .cache(8, 5000)
        .status_guard(400)
        .build()
    if c1.is_open() != 1 || c1.handler_count() != 5 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2703
    }
    if c1.get("/check") != 0 || c1.status() != 200 || c1.body_eq("h1-mw-ok") == 0 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2704
    }
    if c1.get("/cached") != 0 || c1.status() != 200 || c1.body_eq("cached-v1") == 0 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2705
    }
    if c1.get("/cached") != 0 || c1.status() != 200 || c1.body_eq("cached-v1") == 0 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2706
    }
    if atomic_load(cached_hits) != 1 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2707
    }
    if c1.get("/err503") != http_err_status() || c1.status() != 503 {
        c1.close(); let _w = await st1; io_close(s1); factory.close(); return 2708
    }
    c1.close()
    if (await st1) != 0 { io_close(s1); factory.close(); return 2709 }
    io_close(s1)

    // Client #2: HTTPS auto-negotiated HTTP/2 (NO version in opts!) via fluent factory.builder(...)
    let s2 = io_listen("127.0.0.1", 0, 8)
    if s2 < 0 { factory.close(); return 2710 }
    let p2 = io_socket(s2, 1)
    let st2 = spawn srv_h2_tls_handler_check(s2, cert, key)

    let o2 = HttpOptions {
        tls: 1,
        insecure: 1,
        timeout_ms: 4000
    }
    mut c2 = factory.builder("127.0.0.1", p2)
        .options(o2)
        .base_path("/api/v1")
        .bearer_auth("tok-1")
        .header("x-custom", "yes")
        .build()
    if c2.is_open() != 1 || c2.version() != 2 {
        c2.close(); let _w = await st2; io_close(s2); factory.close(); return 2711
    }
    if c2.get("/check") != 0 || c2.status() != 200 || c2.body_eq("h2-mw-ok") == 0 {
        c2.close(); let _w = await st2; io_close(s2); factory.close(); return 2712
    }
    c2.close()
    if (await st2) != 0 { io_close(s2); factory.close(); return 2713 }
    io_close(s2)

    if factory.clients_created() != 2 { factory.close(); return 2714 }
    if http_metrics_total(metrics) < 5 || http_metrics_ok_2xx(metrics) < 4 || http_metrics_short_circuits(metrics) < 1 || http_metrics_transport_err(metrics) < 1 {
        factory.close(); return 2715
    }

    factory.close()
    return 0
}

fn srv_h1_suite28(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -10 }
    mut rb = u8_buf(8192)
    mut wb = u8_buf(8192)
    mut comp_src = u8_buf(256)
    mut comp_dst = u8_buf(2048)
    mut rm = i64_buf(4)
    while 1 {
        let nr = tst_read_one_req(c, rb, 8192, rm)
        if nr <= 0 { break }
        let hdr_end = rm[0]
        let bstart = hdr_end + 4
        let blen = rm[1]
        mut code = 400
        mut cstr = "400 Bad Request"
        mut eh1 = ""
        mut eh2 = ""
        mut eh3 = ""
        mut use_bytes = 0
        mut body_bytes_len = 0
        mut rbody = "bad"

        if u8_find(rb, 0, hdr_end, "GET /auth ") >= 0 {
            if u8_find(rb, 0, hdr_end, "Basic dXNlcjpzM2NyM3Q=") >= 0
                && u8_find(rb, 0, hdr_end, "gzip, deflate") >= 0 {
                code = 200; cstr = "200 OK"; rbody = "auth-ok"
            } else {
                code = 401; cstr = "401 Unauthorized"; rbody = "no-auth"
            }
        } else if u8_find(rb, 0, hdr_end, "GET /set-cookies ") >= 0 {
            code = 200; cstr = "200 OK"; rbody = "cookies-set"
            eh1 = "Set-Cookie: sid=abc123; Path=/app; HttpOnly"
            eh2 = "Set-Cookie: theme=dark; Path=/"
            eh3 = "Set-Cookie: sec=topsecret; Path=/; Secure"
        } else if u8_find(rb, 0, hdr_end, "GET /app/check-cookies?") >= 0 {
            let p_sid = u8_find(rb, 0, hdr_end, "sid=abc123")
            let p_thm = u8_find(rb, 0, hdr_end, "theme=dark")
            let p_sec = u8_find(rb, 0, hdr_end, "sec=topsecret")
            if p_sid >= 0 && p_thm >= 0 && p_sid < p_thm && p_sec < 0 {
                code = 200; cstr = "200 OK"; rbody = "app-cookies-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "GET /other/check-cookies ") >= 0 {
            if u8_find(rb, 0, hdr_end, "theme=dark") >= 0
                && u8_find(rb, 0, hdr_end, "sid=abc123") < 0
                && u8_find(rb, 0, hdr_end, "sec=topsecret") < 0 {
                code = 200; cstr = "200 OK"; rbody = "other-cookies-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "GET /del-cookie ") >= 0 {
            code = 200; cstr = "200 OK"; rbody = "deleted"
            eh1 = "Set-Cookie: theme=gone; Path=/; Max-Age=0"
        } else if u8_find(rb, 0, hdr_end, "GET /app/after-del ") >= 0 {
            if u8_find(rb, 0, hdr_end, "sid=abc123") >= 0 && u8_find(rb, 0, hdr_end, "theme=") < 0 {
                code = 200; cstr = "200 OK"; rbody = "after-del-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "POST /redir-302 ") >= 0 {
            if blen == 9 && u8_eq(rb, bstart, 9, "payload-1") != 0 {
                code = 302; cstr = "302 Found"; rbody = "go"
                eh1 = "Set-Cookie: rtoken=r99; Path=/"
                eh2 = "Location: /redir-target"
            }
        } else if u8_find(rb, 0, hdr_end, "GET /redir-target ") >= 0 {
            if blen == 0 && u8_find(rb, 0, hdr_end, "rtoken=r99") >= 0 {
                code = 200; cstr = "200 OK"; rbody = "redir-302-get-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "POST /redir-307 ") >= 0 {
            if blen == 14 && u8_eq(rb, bstart, 14, "keep-this-body") != 0 {
                code = 307; cstr = "307 Temporary Redirect"; rbody = "temp"
                eh1 = "Location: /redir-307-target"
            }
        } else if u8_find(rb, 0, hdr_end, "POST /redir-307-target ") >= 0 {
            if blen == 14 && u8_eq(rb, bstart, 14, "keep-this-body") != 0 {
                code = 200; cstr = "200 OK"; rbody = "redir-307-post-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "GET /loop ") >= 0 {
            code = 302; cstr = "302 Found"; rbody = "loop"
            eh1 = "Location: /loop"
        } else if u8_find(rb, 0, hdr_end, "GET /gzip ") >= 0 {
            let gn = srv_h2_write_hex("1f8b08000000000000ffcb48cdc9c9d74dafca2cd04dcbac484dd1cd284d4bcb4dccd3cdcf0600c683c4911b000000", comp_dst, 0)
            code = 200; cstr = "200 OK"
            eh1 = "Content-Encoding: gzip"
            use_bytes = 1
            body_bytes_len = gn
        } else if u8_find(rb, 0, hdr_end, "GET /gzip-dyn ") >= 0 {
            let dn = srv_h2_write_hex("1f8b08000000000002ffbd8ddd098030108357b2f59f70c35c69b1c5ab16ac204eef75095ff22510129612990c5ca84c161be7ccd4c307d13c20942bc979d088b71526349d5163e382742a56ec5c8a8e7410ceceab33c837198b43b5c793c80ce0df9e3e96559986d4000000", comp_dst, 0)
            code = 200; cstr = "200 OK"
            eh1 = "Content-Encoding: gzip"
            use_bytes = 1
            body_bytes_len = dn
        } else if u8_find(rb, 0, hdr_end, "GET /gzip-stored ") >= 0 {
            let ml = u8_write_str(comp_src, 0, "hello-gzip-stored-block-1234567890")
            let sn = http_gzip_encode_stored(comp_src, 0, ml, comp_dst, 0)
            if sn > 0 {
                code = 200; cstr = "200 OK"
                eh1 = "Content-Encoding: gzip"
                use_bytes = 1
                body_bytes_len = sn
            }
        } else if u8_find(rb, 0, hdr_end, "GET /deflate ") >= 0 {
            let zn = srv_h2_write_hex("789ccb48cdc9c9d74d494dcb492c49d5adcac94c027292f3730b8a528b8b53537493f2532a75139392812ad23332b300b1f8121f", comp_dst, 0)
            code = 200; cstr = "200 OK"
            eh1 = "Content-Encoding: deflate"
            use_bytes = 1
            body_bytes_len = zn
        } else if u8_find(rb, 0, hdr_end, "GET /bad-gzip ") >= 0 {
            code = 200; cstr = "200 OK"; rbody = "not-valid-gzip"
            eh1 = "Content-Encoding: gzip"
        }

        mut bl = len(rbody)
        if use_bytes != 0 { bl = body_bytes_len }
        mut p = u8_write_str(wb, 0, "HTTP/1.1 ")
        p += u8_write_str(wb, p, cstr)
        p = tst_write_crlf(wb, p)
        if len(eh1) > 0 { p += u8_write_str(wb, p, eh1); p = tst_write_crlf(wb, p) }
        if len(eh2) > 0 { p += u8_write_str(wb, p, eh2); p = tst_write_crlf(wb, p) }
        if len(eh3) > 0 { p += u8_write_str(wb, p, eh3); p = tst_write_crlf(wb, p) }
        p += u8_write_str(wb, p, "Connection: keep-alive")
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "Content-Length: ")
        p += u8_write_int(wb, p, bl)
        p = tst_write_crlf(wb, p)
        p = tst_write_crlf(wb, p)
        if use_bytes != 0 {
            buf_copy(wb, p, comp_dst, 0, bl)
            p += bl
        } else {
            p += u8_write_str(wb, p, rbody)
        }
        if tst_send_all(c, wb, 0, p) < 0 { break }
    }
    io_close(c)
    return 0
}

fn srv_h2_tls_suite28(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    if io_tls_alpn(ctx, "h2") != 0 { io_tls_free(ctx); return -11 }

    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -12 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -13 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 5000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }

    mut rx = u8_buf(4096)
    if srv_h2_read_exact(c, t, rx, 0, 24) != 24 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -16 }
    if srv_h2_write_frame(c, t, 4, 0, 0, dummy, 0) < 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -17 }

    mut hpl = u8_buf(256)
    mut dpl = u8_buf(512)
    while 1 {
        if srv_h2_read_exact(c, t, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 {
            if srv_h2_read_exact(c, t, rx, 0, flen) != flen { break }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, t, 4, 1, 0, dummy, 0)
        } else if ftype == 1 && (fflags & 1) != 0 {
            mut ok = 0
            if u8_find(rx, 0, flen, "/secure-check") >= 0
                && u8_find(rx, 0, flen, "sec=topsecret") >= 0
                && u8_find(rx, 0, flen, "rtoken=r99") >= 0 {
                ok = 1
            }
            mut hp = 0
            if ok != 0 {
                hpl[hp] = 136; hp += 1 // :status 200
                hpl[hp] = 0; hp += 1
                hpl[hp] = 16; hp += 1
                hp += u8_write_str(hpl, hp, "content-encoding")
                hpl[hp] = 4; hp += 1
                hp += u8_write_str(hpl, hp, "gzip")
            } else {
                hpl[hp] = 8; hp += 1; hpl[hp] = 3; hp += 1; hp += u8_write_str(hpl, hp, "400")
            }
            if srv_h2_write_frame(c, t, 1, 4, sid, hpl, hp) < 0 { break }
            if ok != 0 {
                let gn = srv_h2_write_hex("1f8b08000000000002ffcb30d22dc929d64dafca2cd02d4e4d2e2d4ad5cdcf0600247ef32f15000000", dpl, 0)
                if gn <= 0 || srv_h2_write_frame(c, t, 0, 1, sid, dpl, gn) < 0 { break }
            } else {
                let dp = u8_write_str(dpl, 0, "bad")
                if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
            }
        } else if ftype == 7 {
            break
        }
    }
    io_tls_free(t)
    io_close(c)
    io_tls_free(ctx)
    return 0
}

fn test_cookies_redirects_gzip_zstd_basic_auth_and_query() -> int {
    // 1. URL Encoder + Query Builder + Base64
    let enc = http_url_encode("hello world+a/b?c=1&d=~_.-")
    if enc != "hello%20world%2Ba%2Fb%3Fc%3D1%26d%3D~_.-" { return 2801 }

    let q1 = http_query("/search").add("q", "a b").add_int("page", 2).add("tag", "c++").build()
    if q1 != "/search?q=a%20b&page=2&tag=c%2B%2B" { return 2802 }

    let q2 = http_query("/items?active=1").add("sort", "a&b").build()
    if q2 != "/items?active=1&sort=a%26b" { return 2803 }

    if http_base64_encode("user:s3cr3t") != "dXNlcjpzM2NyM3Q=" { return 2804 }

    // 2. Live HTTP/1.1 tests: Basic Auth, Cookies, Redirects, Gzip (Fixed/Dyn/Stored), Deflate
    let s1 = io_listen("127.0.0.1", 0, 8)
    if s1 < 0 { return 2805 }
    let p1 = io_socket(s1, 1)
    let st1 = spawn srv_h1_suite28(s1)

    let cert = io_arg(0)
    let key = io_arg(1)
    let factory = http_factory_builder().ca_file(cert).build()
    let jar = http_cookie_jar(32)

    mut c1 = factory.builder("127.0.0.1", p1)
        .options(HttpOptions { timeout_ms: 3000 })
        .basic_auth("user", "s3cr3t")
        .cookie_jar(http_cookie_jar_ref(jar))
        .follow_redirects(4)
        .decompress()
        .build()
    if c1.is_open() == 0 { c1.close(); io_close(s1); factory.close(); return 2806 }

    if c1.get("/auth") != 0 || c1.status() != 200 || c1.body_eq("auth-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2807
    }

    if c1.get("/set-cookies") != 0 || c1.status() != 200 || jar.count() != 3 {
        c1.close(); io_close(s1); factory.close(); return 2808
    }
    if jar.get("127.0.0.1", "/app", "sid") != "abc123" || jar.get("127.0.0.1", "/", "sec") != "topsecret" {
        c1.close(); io_close(s1); factory.close(); return 2809
    }

    // Plaintext HTTP/1.1: Secure cookie omitted, longest Path (/app) first
    if c1.get("/app/check-cookies?x=1") != 0 || c1.status() != 200 || c1.body_eq("app-cookies-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2810
    }
    if c1.get("/other/check-cookies") != 0 || c1.status() != 200 || c1.body_eq("other-cookies-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2811
    }

    // Max-Age=0 deletion
    if c1.get("/del-cookie") != 0 || c1.status() != 200 || jar.count() != 2 {
        c1.close(); io_close(s1); factory.close(); return 2812
    }
    if c1.get("/app/after-del") != 0 || c1.status() != 200 || c1.body_eq("after-del-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2813
    }

    // 302 POST -> GET (clears body + picks up Set-Cookie on 302)
    if c1.post("/redir-302", "payload-1") != 0 || c1.status() != 200 || c1.body_eq("redir-302-get-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2814
    }

    // 307 POST -> POST (preserves method and body)
    if c1.post("/redir-307", "keep-this-body") != 0 || c1.status() != 200 || c1.body_eq("redir-307-post-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2815
    }

    // Redirect loop guard -> http_err_too_many_redirects() == -116
    if c1.get("/loop") != http_err_too_many_redirects() {
        c1.close(); io_close(s1); factory.close(); return 2816
    }

    // Live gzip (fixed, dynamic, stored) and deflate decompression
    if c1.get("/gzip") != 0 || c1.status() != 200 || c1.body_eq("hello-gzip-fixed-huffman-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2817
    }
    if c1.get("/gzip-dyn") != 0 || c1.status() != 200 || c1.body_eq("alpha=1;beta=2;gamma=3;delta=4;epsilon=5;zeta=6;eta=7;theta=8;iota=9;kappa=10;lambda=11;mu=12;nu=13;xi=14;alpha=1;beta=2;gamma=3;delta=4;epsilon=5;zeta=6;eta=7;theta=8;iota=9;kappa=10;lambda=11;mu=12;nu=13;xi=14;") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2818
    }
    if c1.get("/gzip-stored") != 0 || c1.status() != 200 || c1.body_eq("hello-gzip-stored-block-1234567890") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2818
    }
    if c1.get("/deflate") != 0 || c1.status() != 200 || c1.body_eq("hello-deflate-zlib-decompressed-body-abcdefghij") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2818
    }

    // Invalid gzip -> http_err_decompress() == -117
    if c1.get("/bad-gzip") != http_err_decompress() {
        c1.close(); io_close(s1); factory.close(); return 2819
    }

    c1.close()
    if (await st1) != 0 { io_close(s1); factory.close(); return 2820 }
    io_close(s1)

    // 3. Shared cookie jar across HTTPS H2 (ALPN "h2") sends Secure cookie + gzip decode
    if io_argc() < 2 { factory.close(); return 2821 }
    let s2 = io_listen("127.0.0.1", 0, 8)
    if s2 < 0 { factory.close(); return 2822 }
    let p2 = io_socket(s2, 1)
    let st2 = spawn srv_h2_tls_suite28(s2, cert, key)

    mut c2 = factory.builder("127.0.0.1", p2)
        .options(HttpOptions { tls: 1, timeout_ms: 3000 })
        .cookie_jar(http_cookie_jar_ref(jar))
        .decompress()
        .build()
    if c2.is_open() == 0 || c2.version() != 2 {
        c2.close(); io_close(s2); factory.close(); return 2823
    }
    if c2.get("/secure-check") != 0 || c2.status() != 200 || c2.body_eq("h2-tls-gzip-secure-ok") == 0 {
        c2.close(); io_close(s2); factory.close(); return 2824
    }

    c2.close()
    if (await st2) != 0 { io_close(s2); factory.close(); return 2825 }
    io_close(s2)
    factory.close()
    return 0
}

// Public wire codes must agree with the numbers used by callers and handlers.
fn test_http_contracts() -> int {
    if http_err_dial() != -101 || http_err_write() != -102 || http_err_read() != -103 { return 3501 }
    if http_err_cap() != -106 || http_err_pool_busy() != -109 || http_err_cancelled() != -110 { return 3502 }
    if http_err_rate_limited() != -111 || http_err_bulkhead() != -112 { return 3503 }
    if http_options().policy != http_policy_auto() || http_policy_or_higher() != 2 { return 3504 }
    if http_proto_h1() != 1 || http_proto_h2() != 2 || http_proto_h3() != 3 { return 3505 }
    if http_compute_retry_delay_ms(http_backoff_linear(), http_jitter_none(), 10, 100, 2, 0, 9) != 30 { return 3506 }
    if http_compute_retry_delay_ms(http_backoff_exponential(), http_jitter_none(), 10, 100, 2, 0, 9) != 40 { return 3507 }
    for i in 0..16 {
        let delay = http_compute_retry_delay_ms(http_backoff_exponential(), http_jitter_full(), 10, 35, 2, 0, i)
        if delay < 0 || delay > 35 { return 3508 }
    }

    mut buf = tst_str_bytes("!Wikipedia[]!")
    if http_adler32(buf, 1, 9) != 300286872 { return 3509 }
    mut zipped = u8_buf(128)
    mut plain = u8_buf(16)
    let size = http_deflate_raw_encode(buf, 1, 9, zipped, 3)
    if size <= 0 || http_inflate_raw(zipped, 3, size, plain, 9) != 9 || u8_eq(plain, 0, 9, "Wikipedia") == 0 { return 3510 }
    if http_inflate_raw(zipped, 3, size, plain, 8) >= 0 { return 3511 }
    let binary = http_bytes(buf, 1, 9, "")
    if binary.is_valid() == 0 || binary.content_type != "application/octet-stream" || binary.off != 1 || binary.len != 9 { return 3512 }
    let json = http_json_bytes(buf, 10, 2)
    if json.content_type != "application/json; charset=utf-8" || u8_eq(json.buf, json.off, json.len, "[]") == 0 { return 3513 }

    let jar = http_cookie_jar(4)
    jar.set_opts("local.test", "/sub", "key", "abc", 60, 1, 1)
    if jar.count() != 1 || jar.get("local.test", "/sub", "key") != "abc" { return 3514 }
    jar.set_opts("local.test", "/sub", "key", "deleted", 0, 1, 1)
    if jar.count() != 0 || jar.get("local.test", "/sub", "key") != "" { return 3515 }
    jar.set("local.test", "/", "session", "abc")
    if jar.count() != 1 || jar.clear() != 0 || jar.count() != 0 { return 3516 }
    return 0
}

// One persistent connection. Reject a wrong request line or a body with
// either sentinel byte outside the requested slice.
fn tst_method(fd: int, path: str, expected: str) -> int {
    mut buf = u8_buf(4096)
    mut meta = i64_buf(4)
    let n = tst_read_one_req(fd, buf, 4096, meta)
    if n <= 0 || u8_eq(buf, 0, len(path), path) == 0 || buf[len(path)] != 32 { return 0 }
    if meta[1] != len(expected) || (meta[1] > 0 && u8_eq(buf, meta[0] + 4, meta[1], expected) == 0) { return 0 }
    return tst_send_simple_resp(fd, "HTTP/1.1 204 No Content", "X-Method: checked", "") >= 0
}

fn srv_method_script(fd: int) -> int {
    if tst_method(fd, "GET /token", "") == 0 { return 3521 }
    if tst_method(fd, "HEAD /token", "") == 0 { return 3522 }
    if tst_method(fd, "DELETE /token", "") == 0 { return 3523 }
    if tst_method(fd, "POST /token", "abc") == 0 { return 3524 }
    if tst_method(fd, "PUT /token", "bc") == 0 { return 3525 }
    if tst_method(fd, "PATCH /legacy", "!abc") == 0 { return 3526 }
    if tst_method(fd, "HEAD /legacy", "") == 0 { return 3527 }
    if tst_method(fd, "DELETE /legacy", "") == 0 { return 3528 }
    if tst_method(fd, "POST /legacy", "ab") == 0 { return 3529 }
    if tst_method(fd, "PUT /legacy", "abc") == 0 { return 3530 }
    if tst_method(fd, "HEAD /plain", "") == 0 { return 3531 }
    if tst_method(fd, "PUT /plain", "c") == 0 { return 3532 }
    if tst_method(fd, "PUT /generic", "!abc") == 0 { return 3533 }
    if tst_method(fd, "HEAD /generic", "") == 0 { return 3534 }
    if tst_method(fd, "DELETE /generic", "") == 0 { return 3535 }
    return 0
}

fn srv_methods(lis: int) -> int {
    let fd = io_net_accept(lis, 5000)
    if fd < 0 { return 3536 }
    let status = srv_method_script(fd)
    io_close(fd)
    return status
}

fn tst_methods(mut cli: HttpClient) -> int {
    mut ex = http_exchange_new(2048, 4096, 16)
    mut cts = http_cts_new()
    mut tok = http_cts_token(cts)
    mut ct = cancel_token(0)
    let b = tst_str_bytes("!abc!")
    let kind = "text/plain"
    if http_client_send_tok(cli, http_method_get(), "/token", "", b, 0, ex, tok) != http_ok() { return 3541 }
    if http_client_head_tok(cli, "/token", ex, tok) != 0 || http_resp_status(ex) != 204 { return 3542 }
    if http_client_delete_tok(cli, "/token", ex, tok) != 0 { return 3543 }
    if http_client_post_bytes_tok(cli, "/token", kind, b, 1, 3, ex, tok) != 0 { return 3544 }
    if http_client_put_bytes_tok(cli, "/token", kind, b, 2, 2, ex, tok) != 0 { return 3545 }
    if http_client_send_ct(cli, http_method_patch(), "/legacy", kind, b, 4, ex, ct) != 0 { return 3546 }
    if http_client_head_ct(cli, "/legacy", ex, ct) != 0 { return 3547 }
    if http_client_delete_ct(cli, "/legacy", ex, ct) != 0 { return 3548 }
    if http_client_post_bytes_ct(cli, "/legacy", kind, b, 1, 2, ex, ct) != 0 { return 3549 }
    if http_client_put_bytes_ct(cli, "/legacy", kind, b, 1, 3, ex, ct) != 0 { return 3550 }
    if http_client_head(cli, "/plain", ex) != 0 { return 3551 }
    if http_client_put_bytes(cli, "/plain", kind, b, 3, 1, ex) != 0 { return 3552 }
    if http_client_send_tok(cli, http_method_put(), "/generic", kind, b, 4, ex, tok) != 0 { return 3553 }
    if http_client_send_tok(cli, http_method_head(), "/generic", "", b, 0, ex, tok) != 0 { return 3554 }
    if http_client_send_tok(cli, http_method_delete(), "/generic", "", b, 0, ex, tok) != 0 { return 3555 }

    if http_tok_is_cancelled(tok) != 0 || http_tok_reason(tok) != http_cancel_none() { return 3556 }
    if http_cts_cancel_after(cts, 0) != 1 || http_tok_is_cancelled(tok) != 1 || http_tok_reason(tok) != http_cancel_timeout() { return 3557 }
    if http_client_get_with_fallback_tok(cli, cli, "/cancel", ex, tok) != http_err_cancelled() || http_resp_fallback_used(ex) != 0 { return 3558 }
    mut stream = http_stream_open_get_tok(cli, "/cancel", ex, tok)
    if http_stream_is_open(stream) != 0 || http_stream_err(stream) != http_err_cancelled() { return 3559 }
    return 0
}

fn test_http_methods() -> int {
    let lis = io_listen("127.0.0.1", 0, 4)
    if lis < 0 { return 3560 }
    let task = spawn srv_methods(lis)
    mut fac = http_factory_new(2, 2)
    mut cfg = http_config_default("127.0.0.1", io_socket(lis, 1))
    cfg.max_retries = 0
    mut cli = http_factory_create_client(fac, cfg)
    let rc = tst_methods(cli)
    let reaped = http_factory_reap_idle(fac, 0)
    http_factory_close(fac)
    let srv = await task
    io_close(lis)
    if srv != 0 { return srv }
    if rc != 0 { return rc }
    if reaped != 1 { return 3561 }
    return 0
}

fn tst_async_views(pool: HttpAsyncPool, slot: int, hidx: int, ex: HttpExchange) -> int {
    if http_async_rc(pool, slot) != http_ok() || http_async_cancel_reason(pool, slot) != http_cancel_none() { return 3571 }
    if http_async_body_len(pool, slot) != 7 || http_async_header_count(pool, slot) != http_resp_header_count(ex) { return 3572 }
    if http_async_attempts(pool, slot) != 1 || http_resp_attempts(ex) != 1 { return 3573 }
    if http_async_latency_ns(pool, slot) <= 0 || http_resp_latency_ns(ex) != http_async_latency_ns(pool, slot) { return 3574 }
    mut dst = u8_buf(40)
    buf_fill(dst, 33)
    if http_async_body_copy(pool, slot, dst, 1) != 7 || http_resp_body_copy(ex, dst, 10) != 7 { return 3575 }
    if u8_eq(dst, 0, 18, "!hi-slot!!hi-slot!") == 0 { return 3576 }
    if http_async_header_copy(pool, slot, hidx, dst, 1) != 10 || http_resp_header_copy(ex, hidx, dst, 12) != 10 { return 3577 }
    if u8_eq(dst, 1, 10, "text/plain") == 0 || u8_eq(dst, 12, 10, "text/plain") == 0 { return 3578 }
    if http_async_header_copy(pool, slot, -1, dst, 0) != -1 || http_resp_header_copy(ex, -1, dst, 0) != 0 || dst[0] != 33 { return 3579 }
    return 0
}

fn test_http2_copy_slots() -> int {
    let srv = io_listen("127.0.0.1", 0, 4)
    if srv < 0 { return 3580 }
    let st = spawn srv_h2c_sequential(srv, 2)
    let conn = http2_connect("127.0.0.1", io_socket(srv, 1), 0, 0, 4, 2048)
    mut bad = 0
    mut dst = u8_buf(8)
    buf_fill(dst, 33)
    let slot = http2_submit_get(conn, "/one")
    if slot < 0 || http2_await_any(conn, 3000) != slot { bad = 3581 }
    if bad == 0 {
        if http2_slot_body_copy(conn, slot, dst, 1) != 2 { bad = 3582 }
        http2_slot_release(conn, slot)
        let second = http2_get(conn, "/two", 3000)
        if second < 0 || http2_slot_status(conn, second) != 200 { bad = 3583 }
        if second >= 0 {
            if http2_slot_body_copy(conn, second, dst, 4) != 2 || u8_eq(dst, 0, 7, "!ok!ok!") == 0 { bad = 3584 }
            http2_slot_release(conn, second)
        }
    }
    http2_close(conn)
    let rc = await st
    io_close(srv)
    if bad != 0 { return bad }
    if rc != 0 { return 3585 }
    return 0
}

fn test_http_tls_factories(lis: int, sctx: int, ca: str, cert: str, key: str, pin: str) -> int {
    mut factory = http_factory_with_tls_pem(4, 4, ca, "", "", "")
    mut bad = 0
    mut stats = i64_buf(24)
    if http_factory_set_mtls_pem(factory, cert, "") != -22 { bad = 3591 }
    if http_factory_set_mtls_pem(factory, cert, key) != 0 { bad = 3592 }
    if http_factory_set_pin_sha256_all(factory, pin) != 0 || factory.pin_sha256 != pin { bad = 3593 }
    if bad == 0 {
        let task = spawn srv_mtls_one(lis, sctx)
        mut opts = http_options()
        opts.version = http_proto_h1()
        opts.tls = 1
        opts.retries = 0
        mut cli = factory.client("127.0.0.1", io_socket(lis, 1), opts)
        if cli.get("/mtls") != 0 || cli.status() != 200 || cli.body_eq("mtls-ok") == 0 { bad = 3596 }
        cli.close()
        if (await task) != 0 { bad = 3597 }
        if factory.stats_tls(0, stats) != 24 || stats[1] != 1 || factory.reap_idle() != 0 { bad = 3594 }
    }
    factory.close()
    if io_argc() >= 2 {
        mut files = http_factory_new_tls(2, 2, 1, io_arg(0))
        if http_factory_set_client_cert_files(files, io_arg(0), io_arg(1)) != 0 { bad = 3595 }
        http_factory_close(files)
    }
    return bad
}

struct SliceHeaderHandler {
    copied: atomic_i64
}
impl HttpHandler for SliceHeaderHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        if ctx.path() == "/slice" {
            if ctx.req_body_off() != 1 || ctx.req_body_len() != 3 { return ctx.respond(400, "bad slice") }
            if ctx.set_path("/rewritten") != 0 || ctx.set_header_prefix("x-part", "id-", "42") != 0 {
                return ctx.respond(400, "bad header")
            }
        }
        if ctx.path() == "/blocked" { return ctx.fail(http_err_rate_limited()) }
        if ctx.path() == "/missing" && ctx.method() == http_method_delete() { return ctx.respond(404, "missing") }
        if ctx.path() == "/busy" { return ctx.respond(503, "busy") }
        return 0
    }
    fn on_response(mut self, mut ctx: HttpContext) -> int {
        if ctx.path() == "/rewritten" {
            mut dst = u8_buf(8)
            buf_fill(dst, 33)
            if ctx.body_copy(dst, 1) == 2 && u8_eq(dst, 0, 4, "!ok!") != 0 { atomic_store(self.copied, 1) }
        }
        return 0
    }
}

fn tst_upload_request(fd: int, step: int) -> int {
    mut buf = u8_buf(8192)
    mut meta = i64_buf(4)
    let n = tst_read_one_req(fd, buf, 8192, meta)
    if n <= 0 { return 3600 }
    let start = meta[0] + 4
    if step == 0 {
        if u8_find(buf, 0, n, "POST /rewritten ") != 0 || u8_find(buf, 0, meta[0], "x-part: id-42") < 0 { return 3601 }
        if meta[1] != 3 || u8_eq(buf, start, 3, "abc") == 0 { return 3602 }
    } else if step == 1 {
        if u8_find(buf, 0, n, "PUT /update ") != 0 || meta[1] != 2 || u8_eq(buf, start, 2, "bc") == 0 { return 3603 }
    } else if step == 2 {
        if u8_find(buf, 0, n, "POST /async ") != 0 || meta[1] != 2 || u8_eq(buf, start, 2, "ab") == 0 { return 3604 }
    } else if step == 3 {
        if u8_find(buf, 0, n, "POST /text ") != 0 || meta[1] != 4 || u8_eq(buf, start, 4, "text") == 0 { return 3605 }
    } else {
        if u8_find(buf, 0, n, "POST /upload ") != 0 || u8_find(buf, 0, meta[0], "multipart/form-data") < 0 { return 3606 }
        if u8_find(buf, start, n, "document") < 0 || u8_find(buf, start, n, "sample_upload.txt") < 0 || u8_find(buf, start, n, "hello file content from disk!") < 0 { return 3607 }
    }
    mut out = u8_buf(128)
    mut p = u8_write_str(out, 0, "HTTP/1.1 200 OK")
    p = tst_write_crlf(out, p)
    p += u8_write_str(out, p, "Content-Length: 2")
    p = tst_write_crlf(out, p)
    p += u8_write_str(out, p, "Connection: close")
    p = tst_write_crlf(out, p)
    p = tst_write_crlf(out, p)
    p += u8_write_str(out, p, "ok")
    if tst_send_all(fd, out, 0, p) < 0 { return 3608 }
    return 0
}

fn srv_upload_requests(lis: int) -> int {
    for i in 0..5 {
        let fd = io_net_accept(lis, 5000)
        if fd < 0 { return 3609 }
        let rc = tst_upload_request(fd, i)
        io_close(fd)
        if rc != 0 { return rc }
    }
    return 0
}

fn tst_upload_client(mut cli: Http, path: str) -> int {
    if cli.is_open() != 1 || cli.version() != http_proto_h1() { return 3610 }
    cli.cancel()
    if cli.reset_cancel() != 1 { return 3611 }
    let b = tst_str_bytes("!abc!")
    if cli.post_bytes("/slice", b, 1, 3) != 0 || cli.body_eq("ok") == 0 { return 3612 }
    if cli.put_bytes("/update", b, 2, 2) != 0 || cli.body_eq("ok") == 0 { return 3613 }
    let first = cli.post_bytes_async("/async", b, 1, 2)
    if first < 0 || cli.await_req(first) != 0 || cli.body_eq("ok") == 0 { return 3614 }
    let next = cli.post_async("/text", "text")
    if next < 0 || cli.await_req(next) != 0 || cli.body_eq("ok") == 0 { return 3615 }
    if cli.upload_file_multipart("/upload", "document", path) != 0 || cli.body_eq("ok") == 0 { return 3616 }
    if cli.get("/blocked") != http_err_rate_limited() || cli.err() != http_err_rate_limited() || cli.status() != 0 { return 3621 }
    if cli.delete("/missing") != 0 || cli.status() != 404 || cli.get("/busy") != 0 || cli.status() != 503 { return 3617 }
    return 0
}

fn test_http_upload_wrappers(path: str) -> int {
    let lis = io_listen("127.0.0.1", 0, 4)
    if lis < 0 { return 3619 }
    let task = spawn srv_upload_requests(lis)
    let factory = http_factory()
    let copied = atomic_i64(0)
    mut metrics = http_metrics_handler()
    factory.add_handler(metrics)
    factory.add_handler(SliceHeaderHandler { copied: copied })
    mut cli = factory.client_default("127.0.0.1", io_socket(lis, 1))
    let rc = tst_upload_client(cli, path)
    cli.close()
    factory.close()
    let srv = await task
    io_close(lis)
    if srv != 0 && srv != 3609 { return srv }
    if rc != 0 { return rc }
    if srv != 0 { return srv }
    if atomic_load(copied) != 1 || http_metrics_err_4xx(metrics) != 1 || http_metrics_err_5xx(metrics) != 1 { return 3620 }
    return 0
}

fn run_all_tests() -> int {
    mut rc = test_keep_alive_reuse()
    if rc != 0 { return rc }
    rc = test_http_contracts()
    if rc != 0 { return rc }
    rc = test_http_methods()
    if rc != 0 { return rc }
    rc = test_chunked_headers_post_204()
    if rc != 0 { return rc }
    rc = test_lifetime_and_idle_eviction()
    if rc != 0 { return rc }
    rc = test_stale_keepalive_retry()
    if rc != 0 { return rc }
    rc = test_stale_post_is_not_repeated()
    if rc != 0 { return rc }
    rc = test_total_timeout_while_waiting_for_a_connection()
    if rc != 0 { return rc }
    rc = test_retries_and_circuit_breaker()
    if rc != 0 { return rc }
    rc = test_concurrent_factory_pool()
    if rc != 0 { return rc }
    rc = test_ct_inflight_and_backoff_cancel()
    if rc != 0 { return rc }
    rc = test_retry_after_and_jitter_modes()
    if rc != 0 { return rc }
    rc = test_sliding_window_ratio_circuit_breaker()
    if rc != 0 { return rc }
    rc = test_rate_limiter_and_bulkhead()
    if rc != 0 { return rc }
    rc = test_hedging_tail_latency()
    if rc != 0 { return rc }
    rc = test_fallback_client()
    if rc != 0 { return rc }
    rc = test_http_cts_instant_shutdown_link2_budgets_reset()
    if rc != 0 { return rc }
    rc = test_retry_budget_storm_protection()
    if rc != 0 { return rc }
    rc = test_aimd_adaptive_concurrency()
    if rc != 0 { return rc }
    rc = test_live_tls_keepalive_and_cancel()
    if rc != 0 { return rc }
    rc = test_http_stream_cl_and_chunked()
    if rc != 0 { return rc }
    rc = test_http_async_pool_and_fan_out()
    if rc != 0 { return rc }
    rc = test_http2_hpack_huffman_and_h2c_multiplex()
    if rc != 0 { return rc }
    rc = test_http2_copy_slots()
    if rc != 0 { return rc }
    rc = test_http2_many_sequential_streams()
    if rc != 0 { return rc }
    rc = test_http2_tls_alpn_h2()
    if rc != 0 { return rc }
    rc = test_http_async_exchange_slots_cts_and_batch_get()
    if rc != 0 { return rc }
    rc = test_http2_exchange_cts_and_batch_get()
    if rc != 0 { return rc }
    rc = test_http3_quic_qpack_multiplex_and_cts()
    if rc != 0 { return rc }
    rc = test_singleton_factory_unified_async_streaming_v1_v2_v3()
    if rc != 0 { return rc }
    rc = test_auto_protocol_negotiation_alpn_altsvc_and_policies()
    if rc != 0 { return rc }
    rc = test_advanced_http_handlers_onion_auth_cache_retry_h1_h2_h3()
    if rc != 0 { return rc }
    rc = test_factory_and_client_builders_fluent_api()
    if rc != 0 { return rc }
    rc = test_cookies_redirects_gzip_zstd_basic_auth_and_query()
    if rc != 0 { return rc }
    rc = test_files_content_gzip_multipart_and_range_downloads()
    if rc != 0 { return rc }
    rc = test_rfc_wave1_methods_1xx_trailers_chunked_multigzip_cross_origin()
    if rc != 0 { return rc }
    rc = test_rfc_wave2_cookies6265bis_cache9111_and_digest7616()
    if rc != 0 { return rc }
    rc = test_rfc_wave3_proxy_connect_h2_push_and_h3_qpack_dyn()
    if rc != 0 { return rc }
    rc = test_o1_streaming_h2_backpressure_and_h2_h3_upload()
    if rc != 0 { return rc }
    rc = test_http_mtls_and_pinning()
    if rc != 0 { return rc }
    return 0
}

fn tst_dirname(p: str) -> str {
    let n = len(p)
    if n <= 0 { return "." }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, p)
    mut last = -1
    mut i = 0
    while i < n {
        if b[i] == 47 { last = i }
        i += 1
    }
    if last <= 0 { return "." }
    return str_from_u8(b, 0, last)
}

fn tst_fill_bin_pattern(mut dst: u8_buf, n: int) -> int {
    mut i = 0
    while i < n {
        dst[i] = (i * 37 + 13) & 255
        i += 1
    }
    return n
}

fn srv_h1_suite29(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -10 }
    mut rb = u8_buf(16384)
    mut wb = u8_buf(45000)
    mut bin40k = u8_buf(40004)
    let _fp = tst_fill_bin_pattern(bin40k, 40000)
    mut dec = u8_buf(4096)
    mut gz_src = u8_buf(512)
    mut gz_out = u8_buf(1024)
    mut rm = i64_buf(4)
    while 1 {
        let nr = tst_read_one_req(c, rb, 16384, rm)
        if nr <= 0 { break }
        let hdr_end = rm[0]
        let bstart = hdr_end + 4
        let blen = rm[1]
        mut code = 400
        mut cstr = "400 Bad Request"
        mut eh1 = ""
        mut eh2 = ""
        mut use_bin = 0
        mut bin_off = 0
        mut bin_len = 0
        mut use_gz_out = 0
        mut rbody = "bad"

        if u8_find(rb, 0, hdr_end, "POST /json ") >= 0 {
            if u8_find(rb, 0, hdr_end, "application/json; charset=utf-8") >= 0
                && blen == 11 && u8_eq(rb, bstart, 11, "items=[1,2]") != 0 {
                code = 200; cstr = "200 OK"; rbody = "json-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "POST /json-gz ") >= 0 {
            let exp_rep = "repeat-gzip-payload-rush-http-repeat-gzip-payload-rush-http-repeat-gzip-payload-rush-http-repeat-gzip-payload-rush-http-"
            if u8_find(rb, 0, hdr_end, "application/json; charset=utf-8") >= 0
                && u8_find(rb, 0, hdr_end, "Content-Encoding: gzip") >= 0
                && blen > 18 && blen < len(exp_rep) {
                let dn = http_gzip_decode(rb, bstart, blen, dec, 4096)
                if dn == len(exp_rep) && u8_eq(dec, 0, dn, exp_rep) != 0 {
                    code = 200; cstr = "200 OK"; rbody = "gzip-up-ok"
                }
            }
        } else if u8_find(rb, 0, hdr_end, "PATCH /item ") >= 0 {
            if u8_find(rb, 0, hdr_end, "text/plain; charset=utf-8") >= 0
                && blen == 8 && u8_eq(rb, bstart, 8, "patch-v2") != 0 {
                code = 200; cstr = "200 OK"; rbody = "patch-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "POST /form ") >= 0 {
            if u8_find(rb, 0, hdr_end, "application/x-www-form-urlencoded") >= 0
                && blen == 30 && u8_eq(rb, bstart, 30, "name=ivan%20petrov&role=dev&lvl=7") == 0 {
                // Note: length of "name=ivan%20petrov&role=dev&lvl=7" is 33
                rbody = "bad"
            } else if u8_find(rb, 0, hdr_end, "application/x-www-form-urlencoded") >= 0
                && blen == 33 && u8_eq(rb, bstart, 33, "name=ivan%20petrov&role=dev&lvl=7") != 0 {
                code = 200; cstr = "200 OK"; rbody = "form-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "POST /multipart ") >= 0 {
            let bend = bstart + blen
            if u8_find(rb, 0, hdr_end, "multipart/form-data; boundary=") >= 0
                && u8_find(rb, bstart, bend, "author") >= 0
                && u8_find(rb, bstart, bend, "ivan") >= 0
                && u8_find(rb, bstart, bend, "sample_upload.txt") >= 0
                && u8_find(rb, bstart, bend, "text/plain; charset=utf-8") >= 0
                && u8_find(rb, bstart, bend, "hello file content from disk!") >= 0 {
                code = 200; cstr = "200 OK"; rbody = "mp-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "PUT /upload ") >= 0 {
            if u8_find(rb, 0, hdr_end, "text/plain; charset=utf-8") >= 0
                && blen == 29 && u8_eq(rb, bstart, 29, "hello file content from disk!") != 0 {
                code = 201; cstr = "201 Created"; rbody = "put-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "GET /bin40k ") >= 0 {
            if u8_find(rb, 0, hdr_end, "Range: bytes=40000-") >= 0 {
                code = 416; cstr = "416 Range Not Satisfiable"; rbody = ""
            } else if u8_find(rb, 0, hdr_end, "Range: bytes=10000-") >= 0 {
                code = 206; cstr = "206 Partial Content"
                eh1 = "Content-Range: bytes 10000-39999/40000"
                use_bin = 1; bin_off = 10000; bin_len = 30000
            } else {
                code = 200; cstr = "200 OK"
                use_bin = 1; bin_off = 0; bin_len = 40000
            }
        } else if u8_find(rb, 0, hdr_end, "GET /report ") >= 0 {
            code = 200; cstr = "200 OK"; rbody = "q4-revenue=999"
            // Build Content-Disposition with byte 34 quotes without escape
            mut cd = u8_buf(64)
            mut cp = u8_write_str(cd, 0, "Content-Disposition: attachment; filename=")
            cd[cp] = 34; cp += 1
            cp += u8_write_str(cd, cp, "q4-report.txt")
            cd[cp] = 34; cp += 1
            eh1 = str_from_u8(cd, 0, cp)
        } else if u8_find(rb, 0, hdr_end, "GET /gz-save ") >= 0 {
            let msg = "saved-after-gzip-decompress-saved-after-gzip-decompress"
            let ml = u8_write_str(gz_src, 0, msg)
            let gn = http_gzip_encode(gz_src, 0, ml, gz_out, 0)
            if gn > 0 {
                code = 200; cstr = "200 OK"
                eh1 = "Content-Encoding: gzip"
                use_gz_out = 1
                bin_len = gn
            }
        }

        mut bl = len(rbody)
        if use_bin != 0 || use_gz_out != 0 { bl = bin_len }
        mut p = u8_write_str(wb, 0, "HTTP/1.1 ")
        p += u8_write_str(wb, p, cstr)
        p = tst_write_crlf(wb, p)
        if len(eh1) > 0 { p += u8_write_str(wb, p, eh1); p = tst_write_crlf(wb, p) }
        if len(eh2) > 0 { p += u8_write_str(wb, p, eh2); p = tst_write_crlf(wb, p) }
        p += u8_write_str(wb, p, "Connection: keep-alive")
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "Content-Length: ")
        p += u8_write_int(wb, p, bl)
        p = tst_write_crlf(wb, p)
        p = tst_write_crlf(wb, p)
        if use_bin != 0 {
            buf_copy(wb, p, bin40k, bin_off, bl)
            p += bl
        } else if use_gz_out != 0 {
            buf_copy(wb, p, gz_out, 0, bl)
            p += bl
        } else if bl > 0 {
            p += u8_write_str(wb, p, rbody)
        }
        if tst_send_all(c, wb, 0, p) < 0 { break }
    }
    io_close(c)
    return 0
}

fn srv_h2_tls_suite29(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    if io_tls_alpn(ctx, "h2") != 0 { io_tls_free(ctx); return -11 }

    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -12 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -13 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 5000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }

    mut rx = u8_buf(8192)
    if srv_h2_read_exact(c, t, rx, 0, 24) != 24 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -16 }
    if srv_h2_write_frame(c, t, 4, 0, 0, dummy, 0) < 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -17 }

    mut hpl = u8_buf(256)
    mut dpl = u8_buf(512)
    mut hdr_save = u8_buf(2048)
    mut hdr_len = 0
    mut dec = u8_buf(1024)
    while 1 {
        if srv_h2_read_exact(c, t, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 {
            if srv_h2_read_exact(c, t, rx, 0, flen) != flen { break }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, t, 4, 1, 0, dummy, 0)
        } else if ftype == 1 {
            if (fflags & 1) != 0 {
                mut ok = 0
                if u8_find(rx, 0, flen, "/h2-dl") >= 0 { ok = 1 }
                mut hp = 0
                if ok != 0 { hpl[hp] = 136; hp += 1 }
                else { hpl[hp] = 8; hp += 1; hpl[hp] = 3; hp += 1; hp += u8_write_str(hpl, hp, "400") }
                if srv_h2_write_frame(c, t, 1, 4, sid, hpl, hp) < 0 { break }
                mut msg = "bad"
                if ok != 0 { msg = "h2-file-stream-ok-0123456789" }
                let dp = u8_write_str(dpl, 0, msg)
                if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
            } else {
                buf_copy(hdr_save, 0, rx, 0, flen)
                hdr_len = flen
            }
        } else if ftype == 0 && (fflags & 1) != 0 {
            let exp = "h2-gzip-up-ok-h2-gzip-up-ok-h2-gzip-up-ok-h2-gzip-up-ok"
            mut ok = 0
            if u8_find(hdr_save, 0, hdr_len, "/h2-gz") >= 0
                && u8_find(hdr_save, 0, hdr_len, "application/json; charset=utf-8") >= 0
                && u8_find(hdr_save, 0, hdr_len, "content-encoding") >= 0
                && u8_find(hdr_save, 0, hdr_len, "gzip") >= 0 {
                let dn = http_gzip_decode(rx, 0, flen, dec, 1024)
                if dn == len(exp) && u8_eq(dec, 0, dn, exp) != 0 { ok = 1 }
            }
            mut hp = 0
            if ok != 0 { hpl[hp] = 136; hp += 1 }
            else { hpl[hp] = 8; hp += 1; hpl[hp] = 3; hp += 1; hp += u8_write_str(hpl, hp, "400") }
            if srv_h2_write_frame(c, t, 1, 4, sid, hpl, hp) < 0 { break }
            mut msg = "bad"
            if ok != 0 { msg = "h2-gz-accepted" }
            let dp = u8_write_str(dpl, 0, msg)
            if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
        } else if ftype == 7 {
            break
        }
    }
    io_tls_free(t)
    io_close(c)
    io_tls_free(ctx)
    return 0
}

fn test_files_content_gzip_multipart_and_range_downloads() -> int {
    // 1. MIME, URL decode, Content-Disposition, real gzip/deflate compression
    if http_mime_from_ext("/a/b/config.JSON") != "application/json; charset=utf-8" { return 2901 }
    if http_mime_from_ext("pic.PNG") != "image/png" { return 2902 }
    if http_mime_from_ext("mod.WASM") != "application/wasm" { return 2903 }
    if http_mime_from_ext("Makefile") != "application/octet-stream" { return 2904 }
    if http_url_decode("hello%20world+100%25") != "hello world 100%" { return 2905 }

    mut cd1 = u8_buf(64)
    mut cdp = u8_write_str(cd1, 0, "attachment; filename=")
    cd1[cdp] = 34; cdp += 1; cdp += u8_write_str(cd1, cdp, "q4-report.pdf"); cd1[cdp] = 34; cdp += 1
    if http_content_disposition_filename(str_from_u8(cd1, 0, cdp)) != "q4-report.pdf" { return 2906 }
    if http_content_disposition_filename("attachment; filename=ignored.txt; filename*=UTF-8''report%20Q4%20final.pdf") != "report Q4 final.pdf" { return 2907 }
    if http_content_disposition_filename("attachment; filename=../../etc/passwd") != "passwd" { return 2908 }

    let rep = "alpha-beta-gamma-delta-1234567890-alpha-beta-gamma-delta-1234567890-alpha-beta-gamma-delta-1234567890-alpha-beta-gamma-delta-1234567890"
    let gz_c = http_text(rep).gzip()
    let df_c = http_text(rep).deflate()
    if gz_c.len() <= 0 || gz_c.len() >= len(rep) / 2 { return 2909 }
    if df_c.len() <= 0 || df_c.len() >= len(rep) / 2 { return 2910 }
    mut dec = u8_buf(512)
    let gd = http_gzip_decode(gz_c.buf, gz_c.off, gz_c.len, dec, 512)
    if gd != len(rep) || u8_eq(dec, 0, gd, rep) == 0 { return 2911 }
    let dd = http_deflate_decode(df_c.buf, df_c.off, df_c.len, dec, 512)
    if dd != len(rep) || u8_eq(dec, 0, dd, rep) == 0 { return 2912 }

    // 2. Prepare temp dir under SCRATCH (alongside cert file)
    let cert = io_arg(0)
    let key = io_arg(1)
    let base_dir = tst_dirname(cert)
    let work_dir = base_dir + "/s29_work"
    let dl_dir = work_dir + "/out_dir"
    let _m1 = io_mkdir(work_dir)
    let _m2 = io_mkdir(dl_dir)

    let up_path = work_dir + "/sample_upload.txt"
    let dl_path = work_dir + "/downloaded.bin"
    let res_path = work_dir + "/resumed.bin"
    let save_path = work_dir + "/saved_gzip_body.txt"
    let h2_dl_path = work_dir + "/h2_dl.bin"
    let dir_dl_file = dl_dir + "/q4-report.txt"

    mut up_bytes = u8_buf(64)
    let ulen = u8_write_str(up_bytes, 0, "hello file content from disk!")
    if http_write_file_path(up_path, up_bytes, 0, ulen) != ulen { return 2913 }

    let wrappers_rc = test_http_upload_wrappers(up_path)
    if wrappers_rc != 0 { return wrappers_rc }

    // 3. Live HTTP/1.1 tests
    let s1 = io_listen("127.0.0.1", 0, 8)
    if s1 < 0 { return 2914 }
    let p1 = io_socket(s1, 1)
    let st1 = spawn srv_h1_suite29(s1)

    let factory = http_factory_builder().ca_file(cert).build()
    mut c1 = factory.builder("127.0.0.1", p1)
        .options(HttpOptions { timeout_ms: 4000 })
        .decompress()
        .build()
    if c1.is_open() == 0 { c1.close(); io_close(s1); factory.close(); return 2915 }

    if c1.post_json("/json", "items=[1,2]") != 0 || c1.status() != 200 || c1.body_eq("json-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2916
    }

    let gz_up_payload = "repeat-gzip-payload-rush-http-repeat-gzip-payload-rush-http-repeat-gzip-payload-rush-http-repeat-gzip-payload-rush-http-"
    if c1.post_content("/json-gz", http_json(gz_up_payload).gzip()) != 0 || c1.status() != 200 || c1.body_eq("gzip-up-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2917
    }

    if c1.patch_content("/item", http_text("patch-v2")) != 0 || c1.status() != 200 || c1.body_eq("patch-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2918
    }

    if c1.post_form("/form", http_form().field("name", "ivan petrov").field("role", "dev").field_int("lvl", 7)) != 0 || c1.status() != 200 || c1.body_eq("form-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2919
    }

    if c1.post_multipart("/multipart", http_multipart().field("author", "ivan").file("doc", up_path)) != 0 || c1.status() != 200 || c1.body_eq("mp-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2920
    }

    if c1.upload_file("/upload", up_path) != 0 || c1.status() != 201 || c1.body_eq("put-ok") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2921
    }

    // Streaming download 40,000 bytes (> 16KB stream buffer) & CRC32 verify
    mut exp_bin = u8_buf(40004)
    let _ep = tst_fill_bin_pattern(exp_bin, 40000)
    let exp_crc = http_crc32(exp_bin, 0, 40000)
    if c1.download_file("/bin40k", dl_path) != 40000 {
        c1.close(); io_close(s1); factory.close(); return 2922
    }
    mut rl = i64_buf(2)
    let dl_read = http_read_file_buf(dl_path, rl)
    if rl[0] != 40000 || http_crc32(dl_read, 0, 40000) != exp_crc {
        c1.close(); io_close(s1); factory.close(); return 2923
    }

    // Resume download from 10,000 bytes (206 Partial Content), then 416 already complete
    if http_write_file_path(res_path, exp_bin, 0, 10000) != 10000 {
        c1.close(); io_close(s1); factory.close(); return 2924
    }
    if c1.download_file_resume("/bin40k", res_path) != 40000 {
        c1.close(); io_close(s1); factory.close(); return 2925
    }
    let res_read = http_read_file_buf(res_path, rl)
    if rl[0] != 40000 || http_crc32(res_read, 0, 40000) != exp_crc {
        c1.close(); io_close(s1); factory.close(); return 2926
    }
    if c1.download_file_resume("/bin40k", res_path) != 40000 {
        c1.close(); io_close(s1); factory.close(); return 2927
    }

    // Content-Disposition download_to_dir + save_body after gzip decompress
    if c1.download_to_dir("/report", dl_dir, "fallback.bin") != 14 {
        c1.close(); io_close(s1); factory.close(); return 2928
    }
    let rep_read = http_read_file_buf(dir_dl_file, rl)
    if rl[0] != 14 || u8_eq(rep_read, 0, 14, "q4-revenue=999") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2929
    }
    if c1.get("/gz-save") != 0 || c1.status() != 200 || c1.save_body(save_path) != 55 {
        c1.close(); io_close(s1); factory.close(); return 2930
    }
    let sv_read = http_read_file_buf(save_path, rl)
    if rl[0] != 55 || u8_eq(sv_read, 0, 55, "saved-after-gzip-decompress-saved-after-gzip-decompress") == 0 {
        c1.close(); io_close(s1); factory.close(); return 2931
    }

    c1.close()
    if (await st1) != 0 { io_close(s1); factory.close(); return 2932 }
    io_close(s1)

    // 4. Live HTTPS HTTP/2 ALPN "h2" gzip upload + streaming file download
    let s2 = io_listen("127.0.0.1", 0, 8)
    if s2 < 0 { factory.close(); return 2933 }
    let p2 = io_socket(s2, 1)
    let st2 = spawn srv_h2_tls_suite29(s2, cert, key)

    mut c2 = factory.builder("127.0.0.1", p2)
        .options(HttpOptions { tls: 1, timeout_ms: 4000 })
        .build()
    if c2.is_open() == 0 || c2.version() != 2 {
        c2.close(); io_close(s2); factory.close(); return 2934
    }
    if c2.post_content("/h2-gz", http_json("h2-gzip-up-ok-h2-gzip-up-ok-h2-gzip-up-ok-h2-gzip-up-ok").gzip()) != 0
        || c2.status() != 200 || c2.body_eq("h2-gz-accepted") == 0 {
        c2.close(); io_close(s2); factory.close(); return 2935
    }
    if c2.download_file("/h2-dl", h2_dl_path) != 28 {
        c2.close(); io_close(s2); factory.close(); return 2936
    }
    let h2_read = http_read_file_buf(h2_dl_path, rl)
    if rl[0] != 28 || u8_eq(h2_read, 0, 28, "h2-file-stream-ok-0123456789") == 0 {
        c2.close(); io_close(s2); factory.close(); return 2937
    }

    c2.close()
    if (await st2) != 0 { io_close(s2); factory.close(); return 2938 }
    io_close(s2)
    factory.close()

    let _u1 = io_unlink(up_path)
    let _u2 = io_unlink(dl_path)
    let _u3 = io_unlink(res_path)
    let _u4 = io_unlink(save_path)
    let _u5 = io_unlink(h2_dl_path)
    let _u6 = io_unlink(dir_dl_file)
    let _d1 = io_rmdir(dl_dir)
    let _d2 = io_rmdir(work_dir)
    return 0
}

fn srv_read_req_any(fd: int, mut buf: u8_buf, cap: int, mut meta_out: i64_buf) -> int {
    // Reads headers, then either Expect wait (skip body if caller handles 417), Transfer-Encoding: chunked, or Content-Length.
    // meta_out: [0]=hdr_end, [1]=body_start, [2]=body_len, [3]=is_chunked
    mut tot = 0
    mut hdr_end = -1
    while hdr_end < 0 {
        if tot >= cap { return -1 }
        let nr = io_net_read(fd, buf, tot, cap - tot, 4000)
        if nr <= 0 {
            if tot == 0 && nr == 0 { return 0 }
            return -1
        }
        mut sf = tot - 3
        if sf < 0 { sf = 0 }
        tot += nr
        hdr_end = http_find_crlfcrlf(buf, sf, tot)
    }
    mut cl = 0
    mut is_chk = 0
    mut has_exp100 = 0
    let first_nl = http_find_crlf(buf, 0, hdr_end)
    mut p = first_nl + 2
    mut tmp = u8_buf(128)
    while first_nl >= 0 && p < hdr_end {
        mut nl = http_find_crlf(buf, p, hdr_end)
        if nl < 0 { nl = hdr_end }
        let col = u8_find_byte(buf, p, nl, 58)
        if col > p {
            if http_ascii_eq_ci_buf(buf, p, col - p, tmp, "content-length") != 0 {
                mut v0 = col + 1
                while v0 < nl && buf[v0] == 32 { v0 += 1 }
                let parsed = http_parse_uint(buf, v0, nl - v0)
                if parsed >= 0 { cl = parsed }
            } else if http_ascii_eq_ci_buf(buf, p, col - p, tmp, "transfer-encoding") != 0 {
                if http_ascii_contains_ci_buf(buf, col + 1, nl - (col + 1), tmp, "chunked") != 0 {
                    is_chk = 1
                }
            } else if http_ascii_eq_ci_buf(buf, p, col - p, tmp, "expect") != 0 {
                if http_ascii_contains_ci_buf(buf, col + 1, nl - (col + 1), tmp, "100-continue") != 0 {
                    has_exp100 = 1
                }
            }
        }
        p = nl + 2
    }
    let bstart = hdr_end + 4
    meta_out[0] = hdr_end
    meta_out[1] = bstart
    meta_out[3] = is_chk
    meta_out[4] = has_exp100
    if has_exp100 != 0 {
        meta_out[2] = cl
        meta_out[5] = tot
        return tot
    }
    if is_chk != 0 {
        mut rp = bstart
        mut wp = bstart
        mut avail = tot
        while 1 {
            mut zeol = http_find_crlf(buf, rp, avail)
            while zeol < 0 {
                let nr = io_net_read(fd, buf, avail, cap - avail, 4000)
                if nr <= 0 { return -1 }
                avail += nr
                zeol = http_find_crlf(buf, rp, avail)
            }
            let csz = http_parse_hex_line(buf, rp, zeol - rp)
            if csz < 0 { return -1 }
            rp = zeol + 2
            if csz == 0 {
                while avail - rp < 2 {
                    let nr = io_net_read(fd, buf, avail, cap - avail, 4000)
                    if nr <= 0 { return -1 }
                    avail += nr
                }
                rp += 2
                meta_out[2] = wp - bstart
                return wp
            }
            while avail < rp + csz + 2 {
                let nr = io_net_read(fd, buf, avail, cap - avail, 4000)
                if nr <= 0 { return -1 }
                avail += nr
            }
            if wp != rp { buf_copy(buf, wp, buf, rp, csz) }
            wp += csz
            rp += csz + 2
        }
    }
    while tot < bstart + cl {
        let nr = io_net_read(fd, buf, tot, cap - tot, 4000)
        if nr <= 0 { return -1 }
        tot += nr
    }
    meta_out[2] = cl
    return tot
}

fn srv_h1_suite30_a(srv: int, port_b: int) -> int {
    mut rb = u8_buf(65536)
    mut wb = u8_buf(8192)
    mut rm = i64_buf(8)
    mut exp_bin = u8_buf(40004)
    let _fp = tst_fill_bin_pattern(exp_bin, 40000)
    let exp_crc = http_crc32(exp_bin, 0, 40000)
    mut done = 0
    while done == 0 {
        let c = io_net_accept(srv, 4000)
        if c < 0 { break }
        while 1 {
            let nr = srv_read_req_any(c, rb, 65536, rm)
            if nr <= 0 { break }
        let hdr_end = rm[0]
        let bstart = rm[1]
        mut blen = rm[2]
        let is_chk = rm[3]
        let has_exp = rm[4]

        mut code = 400
        mut cstr = "400 Bad Request"
        mut eh1 = ""
        mut eh2 = ""
        mut rbody = "bad"
        mut raw_mode = 0
        mut raw_len = 0

        if u8_find(rb, 0, hdr_end, "OPTIONS /cap ") >= 0 {
            code = 200; cstr = "200 OK"
            eh1 = "Allow: GET, POST, OPTIONS, TRACE"
            rbody = "opts-ok"
        } else if u8_find(rb, 0, hdr_end, "TRACE /echo ") >= 0 {
            code = 200; cstr = "200 OK"
            eh1 = "Content-Type: message/http"
            rbody = "trace-ok"
        } else if u8_find(rb, 0, hdr_end, "GET /hints ") >= 0 {
            // Send 103 Early Hints BEFORE 200 OK
            mut hp = u8_write_str(wb, 0, "HTTP/1.1 103 Early Hints")
            hp = tst_write_crlf(wb, hp)
            hp += u8_write_str(wb, hp, "Link: </app.css>; rel=preload")
            hp = tst_write_crlf(wb, hp)
            hp = tst_write_crlf(wb, hp)
            if tst_send_all(c, wb, 0, hp) < 0 { break }
            code = 200; cstr = "200 OK"; rbody = "after-103-ok"
        } else if u8_find(rb, 0, hdr_end, "POST /exp-ok ") >= 0 && has_exp != 0 {
            mut cp = u8_write_str(wb, 0, "HTTP/1.1 100 Continue")
            cp = tst_write_crlf(wb, cp)
            cp = tst_write_crlf(wb, cp)
            if tst_send_all(c, wb, 0, cp) < 0 { break }
            mut tot = rm[5]
            while tot < bstart + blen {
                let r2 = io_net_read(c, rb, tot, 65536 - tot, 4000)
                if r2 <= 0 { break }
                tot += r2
            }
            if tot >= bstart + blen && blen == 15 && u8_eq(rb, bstart, 15, "big-exp-payload") != 0 {
                code = 200; cstr = "200 OK"; rbody = "exp-100-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "POST /exp-reject ") >= 0 && has_exp != 0 {
            code = 417; cstr = "417 Expectation Failed"; rbody = "no-body-wanted"
        } else if u8_find(rb, 0, hdr_end, "GET /trailers ") >= 0 {
            mut tp = u8_write_str(wb, 0, "HTTP/1.1 200 OK")
            tp = tst_write_crlf(wb, tp)
            tp += u8_write_str(wb, tp, "Connection: keep-alive")
            tp = tst_write_crlf(wb, tp)
            tp += u8_write_str(wb, tp, "Transfer-Encoding: chunked")
            tp = tst_write_crlf(wb, tp)
            tp = tst_write_crlf(wb, tp)
            tp += u8_write_str(wb, tp, "6")
            tp = tst_write_crlf(wb, tp)
            tp += u8_write_str(wb, tp, "hello-")
            tp = tst_write_crlf(wb, tp)
            tp += u8_write_str(wb, tp, "8")
            tp = tst_write_crlf(wb, tp)
            tp += u8_write_str(wb, tp, "trailers")
            tp = tst_write_crlf(wb, tp)
            tp += u8_write_str(wb, tp, "0")
            tp = tst_write_crlf(wb, tp)
            tp += u8_write_str(wb, tp, "X-Checksum: deadbeef")
            tp = tst_write_crlf(wb, tp)
            tp = tst_write_crlf(wb, tp)
            raw_mode = 1; raw_len = tp
        } else if u8_find(rb, 0, hdr_end, "PUT /up-chunked ") >= 0 {
            if is_chk != 0 && blen == 40000 && http_crc32(rb, bstart, 40000) == exp_crc {
                code = 200; cstr = "200 OK"; rbody = "up-chk-ok"
            }
        } else if u8_find(rb, 0, hdr_end, "POST /mp-stream ") >= 0 {
            if is_chk != 0 {
                let bnd = http_multipart_extract_boundary(str_from_u8(rb, 0, hdr_end))
                let parsed = http_multipart_parse(rb, bstart, blen, bnd)
                if parsed.count() == 1 && parsed.name(0) == "bin" && parsed.filename(0) == "chunk40k.bin"
                    && parsed.body_len(0) == 40000 && http_crc32(parsed.src, parsed.body_off(0), 40000) == exp_crc {
                    code = 200; cstr = "200 OK"; rbody = "mp-stream-ok"
                }
            }
        } else if u8_find(rb, 0, hdr_end, "GET /multi-gzip ") >= 0 {
            mut src1 = u8_buf(64); mut src2 = u8_buf(64)
            let l1 = u8_write_str(src1, 0, "member-one-")
            let l2 = u8_write_str(src2, 0, "member-two")
            mut gbuf = u8_buf(512)
            let g1 = http_gzip_encode(src1, 0, l1, gbuf, 0)
            let g2 = http_gzip_encode(src2, 0, l2, gbuf, g1)
            mut p = u8_write_str(wb, 0, "HTTP/1.1 200 OK")
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Content-Encoding: gzip")
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Connection: keep-alive")
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Content-Length: ")
            p += u8_write_int(wb, p, g1 + g2)
            p = tst_write_crlf(wb, p)
            p = tst_write_crlf(wb, p)
            buf_copy(wb, p, gbuf, 0, g1 + g2)
            raw_mode = 1; raw_len = p + g1 + g2
        } else if u8_find(rb, 0, hdr_end, "GET /stacked-enc ") >= 0 {
            mut src = u8_buf(128); mut mid = u8_buf(256); mut gz = u8_buf(512)
            let ml = u8_write_str(src, 0, "stacked-deflate-then-gzip-ok")
            let df_n = http_deflate_encode(src, 0, ml, mid, 0)
            let gz_n = http_gzip_encode(mid, 0, df_n, gz, 0)
            mut p = u8_write_str(wb, 0, "HTTP/1.1 200 OK")
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Content-Encoding: deflate, gzip")
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Connection: keep-alive")
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Content-Length: ")
            p += u8_write_int(wb, p, gz_n)
            p = tst_write_crlf(wb, p)
            p = tst_write_crlf(wb, p)
            buf_copy(wb, p, gz, 0, gz_n)
            raw_mode = 1; raw_len = p + gz_n
        } else if u8_find(rb, 0, hdr_end, "GET /mp-resp ") >= 0 {
            let mc = http_multipart_boundary("B30").field("k1", "v1").file_text("f1", "note.txt", "text/plain", "note-body").build()
            mut p = u8_write_str(wb, 0, "HTTP/1.1 200 OK")
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Content-Type: multipart/form-data; boundary=B30")
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Connection: keep-alive")
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Content-Length: ")
            p += u8_write_int(wb, p, mc.len)
            p = tst_write_crlf(wb, p)
            p = tst_write_crlf(wb, p)
            buf_copy(wb, p, mc.buf, mc.off, mc.len)
            raw_mode = 1; raw_len = p + mc.len
        } else if u8_find(rb, 0, hdr_end, "GET /login ") >= 0 {
            if u8_find(rb, 0, hdr_end, "Basic YWxpY2U6cHc=") >= 0 {
                code = 200; cstr = "200 OK"; rbody = "logged-in"
                eh1 = "Set-Cookie: a_tok=secretA; Path=/"
            }
        } else if u8_find(rb, 0, hdr_end, "GET /go-other ") >= 0 {
            code = 302; cstr = "302 Found"; rbody = "redirecting"
            mut lb = u8_buf(128)
            mut lp = u8_write_str(lb, 0, "Location: http://127.0.0.1:")
            lp += u8_write_int(lb, lp, port_b)
            lp += u8_write_str(lb, lp, "/landed")
            eh1 = str_from_u8(lb, 0, lp)
            done = 1
        }

        if raw_mode != 0 {
            if tst_send_all(c, wb, 0, raw_len) < 0 { break }
        } else {
            mut p = u8_write_str(wb, 0, "HTTP/1.1 ")
            p += u8_write_str(wb, p, cstr)
            p = tst_write_crlf(wb, p)
            if len(eh1) > 0 { p += u8_write_str(wb, p, eh1); p = tst_write_crlf(wb, p) }
            if len(eh2) > 0 { p += u8_write_str(wb, p, eh2); p = tst_write_crlf(wb, p) }
            p += u8_write_str(wb, p, "Connection: keep-alive")
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Content-Length: ")
            p += u8_write_int(wb, p, len(rbody))
            p = tst_write_crlf(wb, p)
            p = tst_write_crlf(wb, p)
            if len(rbody) > 0 { p += u8_write_str(wb, p, rbody) }
            if tst_send_all(c, wb, 0, p) < 0 { break }
        }
        }
        io_close(c)
    }
    return 0
}

fn srv_h1_suite30_b(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -10 }
    mut rb = u8_buf(4096)
    mut wb = u8_buf(1024)
    mut rm = i64_buf(8)
    let nr = srv_read_req_any(c, rb, 4096, rm)
    if nr > 0 {
        let hdr_end = rm[0]
        mut code = 400
        mut cstr = "400 Bad Request"
        mut rbody = "leaked-creds"
        if u8_find(rb, 0, hdr_end, "GET /landed ") >= 0
            && u8_find(rb, 0, hdr_end, "Authorization:") < 0 {
            code = 200; cstr = "200 OK"; rbody = "cross-origin-safe"
        }
        mut p = u8_write_str(wb, 0, "HTTP/1.1 ")
        p += u8_write_str(wb, p, cstr)
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "Connection: close")
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "Content-Length: ")
        p += u8_write_int(wb, p, len(rbody))
        p = tst_write_crlf(wb, p)
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, rbody)
        let _s = tst_send_all(c, wb, 0, p)
    }
    io_close(c)
    return 0
}

fn srv_h2_tls_suite30(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    if io_tls_alpn(ctx, "h2") != 0 { io_tls_free(ctx); return -11 }

    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -12 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -13 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 5000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }

    mut rx = u8_buf(4096)
    if srv_h2_read_exact(c, t, rx, 0, 24) != 24 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -16 }
    if srv_h2_write_frame(c, t, 4, 0, 0, dummy, 0) < 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -17 }

    mut hpl = u8_buf(128)
    mut dpl = u8_buf(128)
    while 1 {
        if srv_h2_read_exact(c, t, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 {
            if srv_h2_read_exact(c, t, rx, 0, flen) != flen { break }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, t, 4, 1, 0, dummy, 0)
        } else if ftype == 1 && (fflags & 1) != 0 {
            if u8_find(rx, 0, flen, "OPTIONS") >= 0 {
                hpl[0] = 136
                if srv_h2_write_frame(c, t, 1, 4, sid, hpl, 1) < 0 { break }
                let dp = u8_write_str(dpl, 0, "h2-opts-ok")
                if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
            } else if u8_find(rx, 0, flen, "TRACE") >= 0 {
                // Send 103 Early Hints HEADERS frame (no END_STREAM) first, then 200 OK
                mut h103 = u8_buf(32)
                h103[0] = 8; h103[1] = 3; let _w1 = u8_write_str(h103, 2, "103")
                if srv_h2_write_frame(c, t, 1, 4, sid, h103, 5) < 0 { break }
                hpl[0] = 136
                if srv_h2_write_frame(c, t, 1, 4, sid, hpl, 1) < 0 { break }
                let dp = u8_write_str(dpl, 0, "h2-103-trace-ok")
                if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
            } else {
                hpl[0] = 8; hpl[1] = 3; let _w2 = u8_write_str(hpl, 2, "400")
                if srv_h2_write_frame(c, t, 1, 5, sid, hpl, 5) < 0 { break }
            }
        } else if ftype == 7 {
            break
        }
    }
    io_tls_free(t)
    io_close(c)
    io_tls_free(ctx)
    return 0
}

fn test_rfc_wave1_methods_1xx_trailers_chunked_multigzip_cross_origin() -> int {
    let cert = io_arg(0)
    let key = io_arg(1)
    let base_dir = tst_dirname(cert)
    let work_dir = base_dir + "/s30_work"
    let _mk = io_mkdir(work_dir)
    let chk_file = work_dir + "/chunk40k.bin"
    mut bin40k = u8_buf(40004)
    let _fp = tst_fill_bin_pattern(bin40k, 40000)
    if http_write_file_path(chk_file, bin40k, 0, 40000) != 40000 { return 3001 }

    let s_b = io_listen("127.0.0.1", 0, 4)
    if s_b < 0 { return 3002 }
    let p_b = io_socket(s_b, 1)
    let st_b = spawn srv_h1_suite30_b(s_b)

    let s_a = io_listen("127.0.0.1", 0, 8)
    if s_a < 0 { io_close(s_b); return 3003 }
    let p_a = io_socket(s_a, 1)
    let st_a = spawn srv_h1_suite30_a(s_a, p_b)

    let factory = http_factory_builder().ca_file(cert).build()
    mut c1 = factory.builder("127.0.0.1", p_a)
        .options(HttpOptions { timeout_ms: 4000 })
        .basic_auth("alice", "pw")
        .cookies()
        .follow_redirects(4)
        .decompress()
        .build()
    if c1.is_open() == 0 { c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3004 }

    if c1.options("/cap") != 0 || c1.status() != 200 || c1.body_eq("opts-ok") == 0 {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3005
    }
    if c1.trace("/echo") != 0 || c1.status() != 200 || c1.body_eq("trace-ok") == 0 {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3006
    }
    if c1.get("/hints") != 0 || c1.status() != 200 || c1.body_eq("after-103-ok") == 0 {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3007
    }

    // Expect: 100-continue accepted then rejected (417) via separate header-injected client
    mut c_exp = factory.builder("127.0.0.1", p_a)
        .options(HttpOptions { timeout_ms: 4000 })
        .header("Expect", "100-continue")
        .build()
    if c_exp.post("/exp-ok", "big-exp-payload") != 0 || c_exp.status() != 200 || c_exp.body_eq("exp-100-ok") == 0 {
        c_exp.close(); c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3008
    }
    if c_exp.post("/exp-reject", "never-sent-body") != 0 || c_exp.status() != 417 || c_exp.body_eq("no-body-wanted") == 0 {
        c_exp.close(); c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3009
    }
    c_exp.close()

    // Chunked trailers
    if c1.get("/trailers") != 0 || c1.status() != 200 || c1.body_eq("hello-trailers") == 0 || c1.header("x-checksum") != "deadbeef" {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3010
    }

    // Streaming chunked uploads (raw file + multipart wrapper)
    if c1.upload_file_chunked("/up-chunked", chk_file) != 0 || c1.status() != 200 || c1.body_eq("up-chk-ok") == 0 {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3011
    }
    if c1.upload_file_multipart_stream("/mp-stream", "bin", chk_file) != 0 || c1.status() != 200 || c1.body_eq("mp-stream-ok") == 0 {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3012
    }

    // Multi-member gzip + stacked "deflate, gzip"
    if c1.get("/multi-gzip") != 0 || c1.status() != 200 || c1.body_eq("member-one-member-two") == 0 {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3013
    }
    if c1.get("/stacked-enc") != 0 || c1.status() != 200 || c1.body_eq("stacked-deflate-then-gzip-ok") == 0 {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3014
    }

    // Incoming multipart parser
    if c1.get("/mp-resp") != 0 || c1.status() != 200 {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3015
    }
    let rbnd = http_multipart_extract_boundary(c1.header("content-type"))
    let mp_p = http_multipart_parse(c1.ex.resp_buf, c1.body_off(), c1.body_len(), rbnd)
    if mp_p.count() != 2 || mp_p.name(0) != "k1" || mp_p.body(0) != "v1"
        || mp_p.name(1) != "f1" || mp_p.filename(1) != "note.txt" || mp_p.body(1) != "note-body" {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3016
    }

    // Cross-origin redirect: get cookie on Origin A, then 302 -> Origin B strips Authorization + Origin A Cookie
    if c1.get("/login") != 0 || c1.status() != 200 || c1.body_eq("logged-in") == 0 {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3017
    }
    if c1.get("/go-other") != 0 || c1.status() != 200 || c1.body_eq("cross-origin-safe") == 0 {
        c1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3018
    }

    c1.close()
    if (await st_a) != 0 || (await st_b) != 0 { io_close(s_a); io_close(s_b); factory.close(); return 3019 }
    io_close(s_a)
    io_close(s_b)

    // HTTPS H2 ALPN "h2": OPTIONS, TRACE + 103 Early Hints
    if io_argc() >= 2 {
        let s2 = io_listen("127.0.0.1", 0, 8)
        if s2 < 0 { factory.close(); return 3020 }
        let p2 = io_socket(s2, 1)
        let st2 = spawn srv_h2_tls_suite30(s2, cert, key)

        mut c2 = factory.builder("127.0.0.1", p2)
            .options(HttpOptions { tls: 1, timeout_ms: 4000 })
            .build()
        if c2.is_open() == 0 || c2.version() != 2 { c2.close(); io_close(s2); factory.close(); return 3021 }
        if c2.options("/h2-opts") != 0 || c2.status() != 200 || c2.body_eq("h2-opts-ok") == 0 {
            c2.close(); io_close(s2); factory.close(); return 3022
        }
        if c2.trace("/h2-trace") != 0 || c2.status() != 200 || c2.body_eq("h2-103-trace-ok") == 0 {
            c2.close(); io_close(s2); factory.close(); return 3023
        }
        c2.close()
        if (await st2) != 0 { io_close(s2); factory.close(); return 3024 }
        io_close(s2)
    }

    factory.close()
    let _u1 = io_unlink(chk_file)
    let _d1 = io_rmdir(work_dir)
    return 0
}

fn srv_h1_suite31_a(srv: int, p_b: int, st_cnt: atomic_i64) -> int {
    mut rb = u8_buf(16384)
    mut wb = u8_buf(4096)
    mut rm = i64_buf(8)
    mut hdrs = array(6, "")
    mut done = 0
    while done == 0 {
        let c = io_net_accept(srv, 5000)
        if c < 0 { return -10 }
        while 1 {
            let nr = srv_read_req_any(c, rb, 16384, rm)
            if nr <= 0 { break }
            let hdr_end = rm[0]
            mut code = 400
            mut cstr = "400 Bad Request"
            mut rbody = "bad"
            mut hcnt = 0

            if u8_find(rb, 0, hdr_end, "GET /retry-date ") >= 0 {
                code = 503; cstr = "503 Service Unavailable"
                hdrs[0] = "Retry-After: Wed, 06 Nov 2030 08:49:37 GMT"
                hcnt = 1
                rbody = "busy"
            } else if u8_find(rb, 0, hdr_end, "GET /ck-exp ") >= 0 {
                code = 200; cstr = "200 OK"
                hdrs[0] = "Set-Cookie: fut=yes; Expires=Wed, 06 Nov 2030 08:49:37 GMT; Path=/"
                hdrs[1] = "Set-Cookie: old=gone; Expires=Sun, 06 Nov 1994 08:49:37 GMT; Path=/"
                hdrs[2] = "Set-Cookie: mwin=kept; Max-Age=120; Expires=Sun, 06 Nov 1994 08:49:37 GMT; Path=/"
                hdrs[3] = "Set-Cookie: __Secure-plain=no; Secure; Path=/"
                hdrs[4] = "Set-Cookie: __Host-plain=no; Secure; Path=/"
                hdrs[5] = "Set-Cookie: badnone=no; SameSite=None; Path=/"
                hcnt = 6
                rbody = "ck-exp-ok"
            } else if u8_find(rb, 0, hdr_end, "GET /ck-set-ss ") >= 0 {
                code = 200; cstr = "200 OK"
                hdrs[0] = "Set-Cookie: ss=sval; SameSite=Strict; Path=/"
                hdrs[1] = "Set-Cookie: sl=lval; SameSite=Lax; Path=/"
                hcnt = 2
                rbody = "ss-set"
            } else if u8_find(rb, 0, hdr_end, "GET /ck-redir-cross ") >= 0 {
                code = 302; cstr = "302 Found"
                mut lb = u8_buf(128)
                mut lp = u8_write_str(lb, 0, "Location: http://127.0.0.1:")
                lp += u8_write_int(lb, lp, p_b)
                lp += u8_write_str(lb, lp, "/ss-land")
                hdrs[0] = str_from_u8(lb, 0, lp)
                hcnt = 1
                rbody = ""
            } else if u8_find(rb, 0, hdr_end, "GET /c-nostore ") >= 0 {
                let _i = atomic_add(st_cnt, 1)
                code = 200; cstr = "200 OK"
                hdrs[0] = "Cache-Control: no-store"
                hcnt = 1
                rbody = "ns-body"
            } else if u8_find(rb, 0, hdr_end, "GET /c-maxage ") >= 0 {
                let _i = atomic_add(st_cnt, 256)
                code = 200; cstr = "200 OK"
                hdrs[0] = "Cache-Control: max-age=60"
                hcnt = 1
                rbody = "ma-body"
            } else if u8_find(rb, 0, hdr_end, "GET /c-reval ") >= 0 {
                let _i = atomic_add(st_cnt, 65536)
                mut inm_q = u8_buf(32)
                mut ip = u8_write_str(inm_q, 0, "If-None-Match: ")
                inm_q[ip] = 34; ip += 1
                ip += u8_write_str(inm_q, ip, "etag-v1")
                inm_q[ip] = 34; ip += 1
                if u8_find(rb, 0, hdr_end, str_from_u8(inm_q, 0, ip)) >= 0 {
                    code = 304; cstr = "304 Not Modified"
                    hdrs[0] = "Cache-Control: max-age=60"
                    hcnt = 1
                    rbody = ""
                } else {
                    mut eb = u8_buf(32)
                    mut ep = u8_write_str(eb, 0, "ETag: ")
                    eb[ep] = 34; ep += 1
                    ep += u8_write_str(eb, ep, "etag-v1")
                    eb[ep] = 34; ep += 1
                    code = 200; cstr = "200 OK"
                    hdrs[0] = "Cache-Control: no-cache"
                    hdrs[1] = str_from_u8(eb, 0, ep)
                    hcnt = 2
                    rbody = "reval-cached-body"
                }
            } else if u8_find(rb, 0, hdr_end, "GET /c-vary-lang ") >= 0 {
                let vl_hits = ((atomic_add(st_cnt, 1099511627776) >> 40) & 255) + 1
                mut lb = u8_buf(32)
                let _wl = u8_write_str(lb, 0, "X-Vary-Hits: ")
                let lp = 13 + u8_write_int(lb, 13, vl_hits)
                mut lang = "def"
                if u8_find(rb, 0, hdr_end, "Accept-Language: ru") >= 0 { lang = "ru" }
                else if u8_find(rb, 0, hdr_end, "Accept-Language: en") >= 0 { lang = "en" }
                mut fmt = "json"
                if u8_find(rb, 0, hdr_end, "X-Fmt: xml") >= 0 { fmt = "xml" }
                code = 200; cstr = "200 OK"
                hdrs[0] = "Cache-Control: max-age=60"
                hdrs[1] = "Vary: Accept-Language, X-Fmt"
                hdrs[2] = str_from_u8(lb, 0, lp)
                hcnt = 3
                rbody = lang + "-" + fmt
            } else if u8_find(rb, 0, hdr_end, "POST /c-vary-lang ") >= 0 {
                code = 200; cstr = "200 OK"
                rbody = "purged"
            } else if u8_find(rb, 0, hdr_end, "GET /c-vary-reval ") >= 0 {
                mut lang = "de"
                mut body_v = "hallo"
                if u8_find(rb, 0, hdr_end, "Accept-Language: fr") >= 0 { lang = "fr"; body_v = "bonjour" }
                mut inm_q = u8_buf(32)
                mut ip = u8_write_str(inm_q, 0, "If-None-Match: ")
                inm_q[ip] = 34; ip += 1
                ip += u8_write_str(inm_q, ip, lang + "-1")
                inm_q[ip] = 34; ip += 1
                if u8_find(rb, 0, hdr_end, str_from_u8(inm_q, 0, ip)) >= 0 {
                    code = 304; cstr = "304 Not Modified"
                    hdrs[0] = "Cache-Control: max-age=60"
                    hdrs[1] = "Vary: Accept-Language"
                    hcnt = 2
                    rbody = ""
                } else {
                    mut eb = u8_buf(32)
                    mut ep = u8_write_str(eb, 0, "ETag: ")
                    eb[ep] = 34; ep += 1
                    ep += u8_write_str(eb, ep, lang + "-1")
                    eb[ep] = 34; ep += 1
                    code = 200; cstr = "200 OK"
                    hdrs[0] = "Cache-Control: no-cache"
                    hdrs[1] = "Vary: Accept-Language"
                    hdrs[2] = str_from_u8(eb, 0, ep)
                    hcnt = 3
                    rbody = body_v
                }
            } else if u8_find(rb, 0, hdr_end, "GET /c-vary ") >= 0 {
                let _i = atomic_add(st_cnt, 16777216)
                code = 200; cstr = "200 OK"
                hdrs[0] = "Cache-Control: max-age=60"
                hdrs[1] = "Vary: *"
                hcnt = 2
                rbody = "vary-body"
            } else if u8_find(rb, 0, hdr_end, "GET /c-item ") >= 0 {
                let cur_it = ((atomic_add(st_cnt, 4294967296) >> 32) & 255) + 1
                code = 200; cstr = "200 OK"
                hdrs[0] = "Cache-Control: max-age=60"
                hcnt = 1
                if cur_it == 1 { rbody = "item-v1" } else { rbody = "item-v2" }
            } else if u8_find(rb, 0, hdr_end, "POST /c-item ") >= 0 {
                code = 200; cstr = "200 OK"
                rbody = "updated"
            } else if u8_find(rb, 0, hdr_end, "GET /dig-sha256") >= 0 {
                let ha1 = http_sha256_str("alice:api:secret")
                mut uri = "/dig-sha256"
                if u8_find(rb, 0, hdr_end, "GET /dig-sha256-2 ") >= 0 { uri = "/dig-sha256-2" }
                let ha2 = http_sha256_str("GET:" + uri)
                let ap = u8_find(rb, 0, hdr_end, "Authorization: Digest ")
                mut ok = 0
                if ap >= 0 {
                    let nc_need = if uri == "/dig-sha256-2" { "nc=00000002" } else { "nc=00000001" }
                    if u8_find(rb, ap, hdr_end, nc_need) >= 0 && u8_find(rb, ap, hdr_end, "algorithm=SHA-256") >= 0 {
                        mut cnq = u8_buf(16)
                        let cp0 = u8_write_str(cnq, 0, "cnonce=")
                        cnq[cp0] = 34
                        let cs = u8_find(rb, ap, hdr_end, str_from_u8(cnq, 0, cp0 + 1))
                        if cs >= 0 {
                            let cval_s = cs + cp0 + 1
                            let ce = u8_find_byte(rb, cval_s, hdr_end, 34)
                            if ce > cval_s {
                                let cval = str_from_u8(rb, cval_s, ce - cval_s)
                                let ncv = if uri == "/dig-sha256-2" { "00000002" } else { "00000001" }
                                let exp_r = http_sha256_str(ha1 + ":n123:" + ncv + ":" + cval + ":auth:" + ha2)
                                if u8_find(rb, ap, hdr_end, exp_r) >= 0 && u8_find(rb, ap, hdr_end, "op1") >= 0 {
                                    ok = 1
                                }
                            }
                        }
                    }
                }
                if ok != 0 {
                    code = 200; cstr = "200 OK"
                    rbody = if uri == "/dig-sha256-2" { "sha256-preempt-ok" } else { "sha256-digest-ok" }
                } else {
                    mut ch = u8_buf(256)
                    mut q = u8_write_str(ch, 0, "WWW-Authenticate: Digest realm=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "api"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", nonce=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "n123"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", qop=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "auth"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", algorithm=SHA-256, opaque=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "op1"); ch[q] = 34; q += 1
                    code = 401; cstr = "401 Unauthorized"
                    hdrs[0] = str_from_u8(ch, 0, q)
                    hcnt = 1
                    rbody = "need-digest"
                }
            } else if u8_find(rb, 0, hdr_end, "GET /dig-md5 ") >= 0 {
                let ha1 = http_md5_str("bob:legacy:pw")
                let ha2 = http_md5_str("GET:/dig-md5")
                let exp_r = http_md5_str(ha1 + ":m456:" + ha2)
                let ap = u8_find(rb, 0, hdr_end, "Authorization: Digest ")
                if ap >= 0 && u8_find(rb, ap, hdr_end, exp_r) >= 0 {
                    code = 200; cstr = "200 OK"; rbody = "md5-legacy-ok"
                } else {
                    mut ch = u8_buf(256)
                    mut q = u8_write_str(ch, 0, "WWW-Authenticate: Digest realm=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "legacy"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", nonce=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "m456"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", algorithm=MD5")
                    code = 401; cstr = "401 Unauthorized"
                    hdrs[0] = str_from_u8(ch, 0, q)
                    hcnt = 1
                    rbody = "need-md5"
                }
            } else if u8_find(rb, 0, hdr_end, "POST /dig-auth-int ") >= 0 || u8_find(rb, 0, hdr_end, "POST /dig-auth-int-bad ") >= 0 {
                let is_bad = u8_find(rb, 0, hdr_end, "POST /dig-auth-int-bad ") >= 0
                let nonce_use = if is_bad { "n7616-next" } else { "n7616" }
                let uri_use = if is_bad { "/dig-auth-int-bad" } else { "/dig-auth-int" }
                let b_str = if rm[2] > 0 { str_from_u8(rb, rm[0] + 4, rm[2]) } else { "" }
                let ha1 = http_sha256_str("carol:api-int:pwint")
                let hbody = http_sha256_str(b_str)
                let ha2 = http_sha256_str("POST:" + uri_use + ":" + hbody)
                let ap = u8_find(rb, 0, hdr_end, "Authorization: Digest ")
                mut ok = 0
                mut got_cnonce = ""
                if ap >= 0 && u8_find(rb, ap, hdr_end, "qop=auth-int") >= 0 && u8_find(rb, ap, hdr_end, "nc=00000001") >= 0 {
                    mut cnq = u8_buf(16)
                    let cp0 = u8_write_str(cnq, 0, "cnonce=")
                    cnq[cp0] = 34
                    let cs = u8_find(rb, ap, hdr_end, str_from_u8(cnq, 0, cp0 + 1))
                    if cs >= 0 {
                        let cval_s = cs + cp0 + 1
                        let ce = u8_find_byte(rb, cval_s, hdr_end, 34)
                        if ce > cval_s {
                            got_cnonce = str_from_u8(rb, cval_s, ce - cval_s)
                            let exp_r = http_sha256_str(ha1 + ":" + nonce_use + ":00000001:" + got_cnonce + ":auth-int:" + ha2)
                            if u8_find(rb, ap, hdr_end, exp_r) >= 0 { ok = 1 }
                        }
                    }
                }
                if ok != 0 {
                    code = 200; cstr = "200 OK"
                    rbody = "auth-int-ok"
                    let ha2_rsp = http_sha256_str(":" + uri_use + ":" + http_sha256_str(rbody))
                    mut rsp_val = http_sha256_str(ha1 + ":" + nonce_use + ":00000001:" + got_cnonce + ":auth-int:" + ha2_rsp)
                    if is_bad { rsp_val = "0000000000000000000000000000000000000000000000000000000000000000" }
                    mut aib = u8_buf(512)
                    mut q = u8_write_str(aib, 0, "Authentication-Info: qop=auth-int, nc=00000001, cnonce=")
                    aib[q] = 34; q += 1; q += u8_write_str(aib, q, got_cnonce); aib[q] = 34; q += 1
                    q += u8_write_str(aib, q, ", rspauth=")
                    aib[q] = 34; q += 1; q += u8_write_str(aib, q, rsp_val); aib[q] = 34; q += 1
                    if !is_bad {
                        q += u8_write_str(aib, q, ", nextnonce=")
                        aib[q] = 34; q += 1; q += u8_write_str(aib, q, "n7616-next"); aib[q] = 34; q += 1
                    }
                    hdrs[0] = str_from_u8(aib, 0, q)
                    hcnt = 1
                } else {
                    mut ch = u8_buf(256)
                    mut q = u8_write_str(ch, 0, "WWW-Authenticate: Digest realm=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "api-int"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", nonce=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "n7616"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", qop=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "auth-int"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", algorithm=SHA-256, opaque=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "opi"); ch[q] = 34; q += 1
                    code = 401; cstr = "401 Unauthorized"
                    hdrs[0] = str_from_u8(ch, 0, q)
                    hcnt = 1
                    rbody = "need-auth-int"
                }
            } else if u8_find(rb, 0, hdr_end, "POST /dig-auth-int-md5 ") >= 0 {
                let b_str = if rm[2] > 0 { str_from_u8(rb, rm[0] + 4, rm[2]) } else { "" }
                let ha1 = http_md5_str("dave:md5-int:pwmd5")
                let ha2 = http_md5_str("POST:/dig-auth-int-md5:" + http_md5_str(b_str))
                let ap = u8_find(rb, 0, hdr_end, "Authorization: Digest ")
                mut ok = 0
                if ap >= 0 && u8_find(rb, ap, hdr_end, "qop=auth-int") >= 0 {
                    mut cnq = u8_buf(16)
                    let cp0 = u8_write_str(cnq, 0, "cnonce=")
                    cnq[cp0] = 34
                    let cs = u8_find(rb, ap, hdr_end, str_from_u8(cnq, 0, cp0 + 1))
                    if cs >= 0 {
                        let cval_s = cs + cp0 + 1
                        let ce = u8_find_byte(rb, cval_s, hdr_end, 34)
                        if ce > cval_s {
                            let cval = str_from_u8(rb, cval_s, ce - cval_s)
                            let exp_r = http_md5_str(ha1 + ":m7616:00000001:" + cval + ":auth-int:" + ha2)
                            if u8_find(rb, ap, hdr_end, exp_r) >= 0 { ok = 1 }
                        }
                    }
                }
                if ok != 0 {
                    code = 200; cstr = "200 OK"; rbody = "md5-auth-int-ok"
                    done = 1
                } else {
                    mut ch = u8_buf(256)
                    mut q = u8_write_str(ch, 0, "WWW-Authenticate: Digest realm=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "md5-int"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", nonce=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "m7616"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", qop=")
                    ch[q] = 34; q += 1; q += u8_write_str(ch, q, "auth, auth-int"); ch[q] = 34; q += 1
                    q += u8_write_str(ch, q, ", algorithm=MD5")
                    code = 401; cstr = "401 Unauthorized"
                    hdrs[0] = str_from_u8(ch, 0, q)
                    hcnt = 1
                    rbody = "need-md5-int"
                }
            }

            mut p = u8_write_str(wb, 0, "HTTP/1.1 ")
            p += u8_write_str(wb, p, cstr)
            p = tst_write_crlf(wb, p)
            p += u8_write_str(wb, p, "Connection: keep-alive")
            p = tst_write_crlf(wb, p)
            mut hi = 0
            while hi < hcnt {
                p += u8_write_str(wb, p, hdrs[hi])
                p = tst_write_crlf(wb, p)
                hi += 1
            }
            p += u8_write_str(wb, p, "Content-Length: ")
            p += u8_write_int(wb, p, len(rbody))
            p = tst_write_crlf(wb, p)
            p = tst_write_crlf(wb, p)
            if len(rbody) > 0 { p += u8_write_str(wb, p, rbody) }
            if tst_send_all(c, wb, 0, p) < 0 { break }
        }
        io_close(c)
    }
    return 0
}

fn srv_h1_suite31_b(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -10 }
    mut rb = u8_buf(4096)
    mut wb = u8_buf(1024)
    mut rm = i64_buf(8)
    let nr = srv_read_req_any(c, rb, 4096, rm)
    if nr > 0 {
        let hdr_end = rm[0]
        mut code = 400
        mut cstr = "400 Bad Request"
        mut rbody = "ss-leaked"
        if u8_find(rb, 0, hdr_end, "GET /ss-land ") >= 0
            && u8_find(rb, 0, hdr_end, "ss=sval") < 0
            && u8_find(rb, 0, hdr_end, "sl=lval") >= 0 {
            code = 200; cstr = "200 OK"; rbody = "samesite-ok"
        }
        mut p = u8_write_str(wb, 0, "HTTP/1.1 ")
        p += u8_write_str(wb, p, cstr)
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "Connection: close")
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, "Content-Length: ")
        p += u8_write_int(wb, p, len(rbody))
        p = tst_write_crlf(wb, p)
        p = tst_write_crlf(wb, p)
        p += u8_write_str(wb, p, rbody)
        let _s = tst_send_all(c, wb, 0, p)
    }
    io_close(c)
    return 0
}

fn tst_h2_append_lit_hdr(mut dst: u8_buf, off: int, name: str, val: str) -> int {
    mut p = off
    dst[p] = 0; p += 1
    dst[p] = len(name); p += 1
    p += u8_write_str(dst, p, name)
    dst[p] = len(val); p += 1
    p += u8_write_str(dst, p, val)
    return p - off
}

fn srv_h2_tls_suite31(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    if io_tls_alpn(ctx, "h2") != 0 { io_tls_free(ctx); return -11 }

    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -12 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -13 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 5000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }

    mut rx = u8_buf(4096)
    if srv_h2_read_exact(c, t, rx, 0, 24) != 24 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -16 }
    if srv_h2_write_frame(c, t, 4, 0, 0, dummy, 0) < 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -17 }

    mut hpl = u8_buf(1024)
    mut dpl = u8_buf(128)
    while 1 {
        if srv_h2_read_exact(c, t, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 {
            if srv_h2_read_exact(c, t, rx, 0, flen) != flen { break }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, t, 4, 1, 0, dummy, 0)
        } else if ftype == 1 && (fflags & 1) != 0 {
            hpl[0] = 136
            mut hp = 1
            hp += tst_h2_append_lit_hdr(hpl, hp, "set-cookie", "__Secure-ok=yes; Secure; Path=/")
            hp += tst_h2_append_lit_hdr(hpl, hp, "set-cookie", "__Host-ok=yes; Secure; Path=/")
            hp += tst_h2_append_lit_hdr(hpl, hp, "set-cookie", "__Host-badp=1; Secure; Path=/sub")
            hp += tst_h2_append_lit_hdr(hpl, hp, "set-cookie", "__Host-badd=1; Secure; Path=/; Domain=127.0.0.1")
            if srv_h2_write_frame(c, t, 1, 4, sid, hpl, hp) < 0 { break }
            let dp = u8_write_str(dpl, 0, "tls-prefixes-ok")
            if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
        } else if ftype == 7 {
            break
        }
    }
    io_tls_free(t)
    io_close(c)
    io_tls_free(ctx)
    return 0
}

fn test_rfc_wave2_cookies6265bis_cache9111_and_digest7616() -> int {
    // 1. RFC 9110 HTTP-date parsing (IMF-fixdate, RFC 850, asctime)
    if http_parse_date_str("Sun, 06 Nov 1994 08:49:37 GMT") != 784111777000 { return 3101 }
    if http_parse_date_str("Sunday, 06-Nov-94 08:49:37 GMT") != 784111777000 { return 3102 }
    if http_parse_date_str("Sun Nov  6 08:49:37 1994") != 784111777000 { return 3103 }
    if http_parse_date_str("not-a-date") != -1 { return 3104 }

    // 2. Pure-Rush SHA-256 & MD5 RFC vectors
    if http_sha256_str("") != "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" { return 3105 }
    if http_sha256_str("abc") != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" { return 3106 }
    if http_md5_str("") != "d41d8cd98f00b204e9800998ecf8427e" { return 3107 }
    if http_md5_str("abc") != "900150983cd24fb0d6963f7d28e17f72" { return 3108 }

    let s_b = io_listen("127.0.0.1", 0, 4)
    if s_b < 0 { return 3109 }
    let p_b = io_socket(s_b, 1)
    let st_b = spawn srv_h1_suite31_b(s_b)

    let s_a = io_listen("127.0.0.1", 0, 8)
    if s_a < 0 { io_close(s_b); return 3110 }
    let p_a = io_socket(s_a, 1)
    let st_cnt = atomic_i64(0)
    let st_a = spawn srv_h1_suite31_a(s_a, p_b, st_cnt)

    let cert = io_arg(0)
    mut factory = http_factory_builder().ca_file(cert).build()

    // 3. Retry-After HTTP-date
    mut cr = factory.builder("127.0.0.1", p_a).options(HttpOptions { retries: 0, timeout_ms: 4000 }).build()
    if cr.get("/retry-date") != 0 || cr.status() != 503 || http_resp_retry_after_ms(cr.ex) <= 0 {
        cr.close(); io_close(s_a); io_close(s_b); factory.close(); return 3111
    }
    cr.close()

    // 4. Cookies RFC 6265bis (plaintext rejections, Expires/Max-Age, SameSite=Strict cross-origin)
    mut jar = http_cookie_jar(32)
    let _seed = jar.set("127.0.0.1", "/", "old", "initial")
    mut cc = factory.builder("127.0.0.1", p_a)
        .options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .cookie_jar(http_cookie_jar_ref(jar))
        .follow_redirects(3)
        .build()
    if cc.get("/ck-exp") != 0 || cc.status() != 200 {
        cc.close(); io_close(s_a); io_close(s_b); factory.close(); return 3112
    }
    if jar.get("127.0.0.1", "/", "fut") != "yes"
        || jar.get("127.0.0.1", "/", "old") != ""
        || jar.get("127.0.0.1", "/", "mwin") != "kept"
        || jar.get("127.0.0.1", "/", "__Secure-plain") != ""
        || jar.get("127.0.0.1", "/", "__Host-plain") != ""
        || jar.get("127.0.0.1", "/", "badnone") != "" {
        cc.close(); io_close(s_a); io_close(s_b); factory.close(); return 3113
    }
    if cc.get("/ck-set-ss") != 0 || cc.status() != 200 {
        cc.close(); io_close(s_a); io_close(s_b); factory.close(); return 3114
    }
    if cc.get("/ck-redir-cross") != 0 || cc.status() != 200 || cc.body_eq("samesite-ok") == 0 {
        cc.close(); io_close(s_a); io_close(s_b); factory.close(); return 3115
    }
    cc.close()

    // 5. Cache RFC 9111 (no-store, max-age, no-cache+ETag 304 revalidation, Vary: *, POST invalidation)
    mut ch = http_cache_handler(16, 100)
    mut ccache = factory.builder("127.0.0.1", p_a)
        .options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .handler(ch)
        .build()
    if ccache.get("/c-nostore") != 0 || ccache.get("/c-nostore") != 0 || (atomic_load(st_cnt) & 255) != 2 || http_cache_hits(ch) != 0 {
        ccache.close(); io_close(s_a); io_close(s_b); factory.close(); return 3116
    }
    if ccache.get("/c-maxage") != 0 || ccache.get("/c-maxage") != 0 || ((atomic_load(st_cnt) >> 8) & 255) != 1 || http_cache_hits(ch) != 1 || ccache.body_eq("ma-body") == 0 {
        ccache.close(); io_close(s_a); io_close(s_b); factory.close(); return 3117
    }
    if ccache.get("/c-reval") != 0 || ccache.status() != 200 || ccache.body_eq("reval-cached-body") == 0 {
        ccache.close(); io_close(s_a); io_close(s_b); factory.close(); return 3118
    }
    if ccache.get("/c-reval") != 0 || ccache.status() != 200 || ccache.body_eq("reval-cached-body") == 0 || http_cache_revalidated(ch) != 1 || ((atomic_load(st_cnt) >> 16) & 255) != 2 {
        ccache.close(); io_close(s_a); io_close(s_b); factory.close(); return 3119
    }
    if ccache.get("/c-vary") != 0 || ccache.get("/c-vary") != 0 || ((atomic_load(st_cnt) >> 24) & 255) != 2 {
        ccache.close(); io_close(s_a); io_close(s_b); factory.close(); return 3120
    }
    if ccache.get("/c-item") != 0 || ccache.body_eq("item-v1") == 0 {
        ccache.close(); io_close(s_a); io_close(s_b); factory.close(); return 3121
    }
    if ccache.post("/c-item", "x") != 0 || ccache.status() != 200 {
        ccache.close(); io_close(s_a); io_close(s_b); factory.close(); return 3122
    }
    if ccache.get("/c-item") != 0 || ccache.body_eq("item-v2") == 0 || ((atomic_load(st_cnt) >> 32) & 255) != 2 {
        ccache.close(); io_close(s_a); io_close(s_b); factory.close(); return 3123
    }
    ccache.close()

    // 5b. RFC 9111 §4.1 Multi-Variant Cache (Vary: Accept-Language, X-Fmt + 304 per-variant + POST purge)
    mut ch_v = http_cache_handler(16, 100)
    mut c_ru_j = factory.builder("127.0.0.1", p_a).options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .header("Accept-Language", "ru").header("X-Fmt", "json").handler(http_cache_ref(ch_v)).build()
    mut c_en_j = factory.builder("127.0.0.1", p_a).options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .header("Accept-Language", "en").header("X-Fmt", "json").handler(http_cache_ref(ch_v)).build()
    mut c_def_j = factory.builder("127.0.0.1", p_a).options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .header("X-Fmt", "json").handler(http_cache_ref(ch_v)).build()
    mut c_ru_x = factory.builder("127.0.0.1", p_a).options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .header("Accept-Language", "ru").header("X-Fmt", "xml").handler(http_cache_ref(ch_v)).build()

    if c_ru_j.get("/c-vary-lang") != 0 || c_ru_j.body_eq("ru-json") == 0
        || c_en_j.get("/c-vary-lang") != 0 || c_en_j.body_eq("en-json") == 0
        || c_def_j.get("/c-vary-lang") != 0 || c_def_j.body_eq("def-json") == 0
        || c_ru_x.get("/c-vary-lang") != 0 || c_ru_x.body_eq("ru-xml") == 0 {
        c_ru_j.close(); c_en_j.close(); c_def_j.close(); c_ru_x.close(); io_close(s_a); io_close(s_b); factory.close(); return 3133
    }
    if ((atomic_load(st_cnt) >> 40) & 255) != 4 || http_cache_hits(ch_v) != 0 {
        c_ru_j.close(); c_en_j.close(); c_def_j.close(); c_ru_x.close(); io_close(s_a); io_close(s_b); factory.close(); return 3134
    }
    // Second pass: all 4 variants served from cache (0 extra origin requests!)
    if c_ru_j.get("/c-vary-lang") != 0 || c_ru_j.body_eq("ru-json") == 0
        || c_en_j.get("/c-vary-lang") != 0 || c_en_j.body_eq("en-json") == 0
        || c_def_j.get("/c-vary-lang") != 0 || c_def_j.body_eq("def-json") == 0
        || c_ru_x.get("/c-vary-lang") != 0 || c_ru_x.body_eq("ru-xml") == 0 {
        c_ru_j.close(); c_en_j.close(); c_def_j.close(); c_ru_x.close(); io_close(s_a); io_close(s_b); factory.close(); return 3135
    }
    if ((atomic_load(st_cnt) >> 40) & 255) != 4 || http_cache_hits(ch_v) != 4 {
        c_ru_j.close(); c_en_j.close(); c_def_j.close(); c_ru_x.close(); io_close(s_a); io_close(s_b); factory.close(); return 3136
    }
    // POST invalidates ALL variants of /c-vary-lang
    if c_ru_j.post("/c-vary-lang", "x") != 0 || c_ru_j.status() != 200
        || c_ru_j.get("/c-vary-lang") != 0 || c_ru_j.body_eq("ru-json") == 0
        || c_en_j.get("/c-vary-lang") != 0 || c_en_j.body_eq("en-json") == 0
        || ((atomic_load(st_cnt) >> 40) & 255) != 6 {
        c_ru_j.close(); c_en_j.close(); c_def_j.close(); c_ru_x.close(); io_close(s_a); io_close(s_b); factory.close(); return 3137
    }
    c_ru_j.close(); c_en_j.close(); c_def_j.close(); c_ru_x.close()

    // Per-variant ETag + 304 conditional revalidation (de vs fr)
    mut c_de = factory.builder("127.0.0.1", p_a).options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .header("Accept-Language", "de").handler(http_cache_ref(ch_v)).build()
    mut c_fr = factory.builder("127.0.0.1", p_a).options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .header("Accept-Language", "fr").handler(http_cache_ref(ch_v)).build()
    if c_de.get("/c-vary-reval") != 0 || c_de.body_eq("hallo") == 0
        || c_fr.get("/c-vary-reval") != 0 || c_fr.body_eq("bonjour") == 0
        || c_de.get("/c-vary-reval") != 0 || c_de.status() != 200 || c_de.body_eq("hallo") == 0
        || c_fr.get("/c-vary-reval") != 0 || c_fr.status() != 200 || c_fr.body_eq("bonjour") == 0
        || http_cache_revalidated(ch_v) != 2 {
        c_de.close(); c_fr.close(); io_close(s_a); io_close(s_b); factory.close(); return 3138
    }
    c_de.close(); c_fr.close()

    // 6. RFC 7616 Digest Auth (SHA-256 qop="auth" + preemptive nc=2 + legacy MD5 no-qop)
    mut cdig1 = factory.builder("127.0.0.1", p_a)
        .options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .digest_auth("alice", "secret")
        .build()
    if cdig1.get("/dig-sha256") != 0 || cdig1.status() != 200 || cdig1.body_eq("sha256-digest-ok") == 0 {
        cdig1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3124
    }
    if cdig1.get("/dig-sha256-2") != 0 || cdig1.status() != 200 || cdig1.body_eq("sha256-preempt-ok") == 0 {
        cdig1.close(); io_close(s_a); io_close(s_b); factory.close(); return 3125
    }
    cdig1.close()

    mut cdig2 = factory.builder("127.0.0.1", p_a)
        .options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .digest_auth("bob", "pw")
        .build()
    if cdig2.get("/dig-md5") != 0 || cdig2.status() != 200 || cdig2.body_eq("md5-legacy-ok") == 0 {
        cdig2.close(); io_close(s_a); io_close(s_b); factory.close(); return 3126
    }
    cdig2.close()

    // 6b. RFC 7616 Digest qop="auth-int" + Authentication-Info rspauth & nextnonce + MD5 auth-int priority
    mut cdig_int = factory.builder("127.0.0.1", p_a)
        .options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .digest_auth("carol", "pwint")
        .build()
    if cdig_int.post("/dig-auth-int", "signed-payload-42") != 0 || cdig_int.status() != 200 || cdig_int.body_eq("auth-int-ok") == 0 {
        cdig_int.close(); io_close(s_a); io_close(s_b); factory.close(); return 3139
    }
    if cdig_int.post("/dig-auth-int-bad", "signed-payload-42") != http_err_proto() || cdig_int.err() != http_err_proto() {
        cdig_int.close(); io_close(s_a); io_close(s_b); factory.close(); return 3140
    }
    cdig_int.close()

    mut cdig_mint = factory.builder("127.0.0.1", p_a)
        .options(HttpOptions { retries: 0, timeout_ms: 4000 })
        .digest_auth_int("dave", "pwmd5")
        .build()
    if cdig_mint.post("/dig-auth-int-md5", "md5-int-payload") != 0 || cdig_mint.status() != 200 || cdig_mint.body_eq("md5-auth-int-ok") == 0 {
        cdig_mint.close(); io_close(s_a); io_close(s_b); factory.close(); return 3141
    }
    cdig_mint.close()

    if (await st_a) != 0 || (await st_b) != 0 { io_close(s_a); io_close(s_b); factory.close(); return 3127 }
    io_close(s_a)
    io_close(s_b)

    // 7. HTTPS H2 __Secure- & __Host- cookie prefix acceptance/rejection
    if io_argc() >= 2 {
        let key = io_arg(1)
        let s2 = io_listen("127.0.0.1", 0, 8)
        if s2 < 0 { factory.close(); return 3128 }
        let p2 = io_socket(s2, 1)
        let st2 = spawn srv_h2_tls_suite31(s2, cert, key)

        mut tls_jar = http_cookie_jar(16)
        mut c2 = factory.builder("127.0.0.1", p2)
            .options(HttpOptions { tls: 1, timeout_ms: 4000 })
            .cookie_jar(http_cookie_jar_ref(tls_jar))
            .build()
        if c2.is_open() == 0 || c2.version() != 2 { c2.close(); io_close(s2); factory.close(); return 3129 }
        if c2.get("/tls-ck") != 0 || c2.status() != 200 || c2.body_eq("tls-prefixes-ok") == 0 {
            c2.close(); io_close(s2); factory.close(); return 3130
        }
        if tls_jar.get("127.0.0.1", "/", "__Secure-ok") != "yes"
            || tls_jar.get("127.0.0.1", "/", "__Host-ok") != "yes"
            || tls_jar.get("127.0.0.1", "/sub", "__Host-badp") != ""
            || tls_jar.get("127.0.0.1", "/", "__Host-badd") != "" {
            c2.close(); io_close(s2); factory.close(); return 3131
        }
        c2.close()
        if (await st2) != 0 { io_close(s2); factory.close(); return 3132 }
        io_close(s2)
    }

    factory.close()
    return 0
}

fn srv_fwd_proxy_s32(srv: int, target_port: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -10 }
    mut rb = u8_buf(4096)
    mut rm = i64_buf(8)
    let nr = srv_read_req_any(c, rb, 4096, rm)
    mut ok = 0
    if nr > 0 {
        let hdr_end = rm[0]
        mut exp = u8_buf(128)
        mut ep = u8_write_str(exp, 0, "GET http://127.0.0.1:")
        ep += u8_write_int(exp, ep, target_port)
        ep += u8_write_str(exp, ep, "/proxied HTTP/1.1")
        if u8_find(rb, 0, hdr_end, str_from_u8(exp, 0, ep)) >= 0
            && u8_find(rb, 0, hdr_end, "Proxy-Authorization: Basic cHVzZXI6cHBhc3M=") >= 0 {
            ok = 1
        }
    }
    mut wb = u8_buf(512)
    mut code_s = "403 Forbidden"
    mut body = "bad-proxy"
    if ok != 0 { code_s = "200 OK"; body = "fwd-proxy-ok" }
    mut p = u8_write_str(wb, 0, "HTTP/1.1 ")
    p += u8_write_str(wb, p, code_s)
    p = tst_write_crlf(wb, p)
    p += u8_write_str(wb, p, "Connection: close")
    p = tst_write_crlf(wb, p)
    p += u8_write_str(wb, p, "Content-Length: ")
    p += u8_write_int(wb, p, len(body))
    p = tst_write_crlf(wb, p)
    p = tst_write_crlf(wb, p)
    p += u8_write_str(wb, p, body)
    let _s = tst_send_all(c, wb, 0, p)
    io_close(c)
    return 0
}

fn srv_relay_pipe_s32(src: int, dst: int, stop: atomic_i64) -> int {
    mut buf = u8_buf(4096)
    while atomic_load(stop) == 0 {
        let nr = io_net_read(src, buf, 0, 4096, 50)
        if nr > 0 {
            if tst_send_all(dst, buf, 0, nr) < 0 { break }
        } else if nr != -60 {
            break
        }
    }
    atomic_store(stop, 1)
    let _sh = io_shutdown(dst, 1)
    return 0
}

fn srv_connect_proxy_s32(srv: int, p_h1_tls: int, p_h2_tls: int) -> int {
    mut k = 0
    while k < 2 {
        let c = io_net_accept(srv, 5000)
        if c < 0 { return -10 }
        mut rb = u8_buf(2048)
        mut rp = 0
        while rp < 2048 {
            let nr = io_net_read(c, rb, rp, 1, 4000)
            if nr <= 0 { break }
            rp += nr
            if rp >= 4 && rb[rp - 4] == 13 && rb[rp - 3] == 10 && rb[rp - 2] == 13 && rb[rp - 1] == 10 {
                break
            }
        }
        mut tport = p_h1_tls
        if k == 1 { tport = p_h2_tls }
        mut exp = u8_buf(64)
        mut ep = u8_write_str(exp, 0, "CONNECT 127.0.0.1:")
        ep += u8_write_int(exp, ep, tport)
        mut wb = u8_buf(256)
        if rp > 0 && u8_find(rb, 0, rp, str_from_u8(exp, 0, ep)) >= 0
            && u8_find(rb, 0, rp, "Proxy-Authorization: Basic cHVzZXI6cHBhc3M=") >= 0 {
            let up = io_net_dial("127.0.0.1", tport, 4000)
            if up >= 0 {
                mut wp = u8_write_str(wb, 0, "HTTP/1.1 200 Connection Established")
                wp = tst_write_crlf(wb, wp)
                wp = tst_write_crlf(wb, wp)
                if tst_send_all(c, wb, 0, wp) > 0 {
                    let stop = atomic_i64(0)
                    let f1 = spawn srv_relay_pipe_s32(c, up, stop)
                    let f2 = spawn srv_relay_pipe_s32(up, c, stop)
                    let _a1 = await f1
                    let _a2 = await f2
                }
                io_close(up)
            }
        } else {
            mut wp = u8_write_str(wb, 0, "HTTP/1.1 407 Proxy Authentication Required")
            wp = tst_write_crlf(wb, wp)
            wp = tst_write_crlf(wb, wp)
            let _s = tst_send_all(c, wb, 0, wp)
        }
        io_close(c)
        k += 1
    }
    return 0
}

fn srv_h1_tls_tunnel_s32(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -11 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -12 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 4000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -13 }
    mut rb = u8_buf(2048)
    let nr = io_tls_net(t, 1, rb, 0, 2048, 4000)
    if nr > 0 && u8_find(rb, 0, nr, "GET /t-h1 ") >= 0 {
        mut wb = u8_buf(256)
        mut wp = u8_write_str(wb, 0, "HTTP/1.1 200 OK")
        wp = tst_write_crlf(wb, wp)
        wp += u8_write_str(wb, wp, "Connection: close")
        wp = tst_write_crlf(wb, wp)
        wp += u8_write_str(wb, wp, "Content-Length: 16")
        wp = tst_write_crlf(wb, wp)
        wp = tst_write_crlf(wb, wp)
        wp += u8_write_str(wb, wp, "h1-tls-tunnel-ok")
        let _w = io_tls_net(t, 2, wb, 0, wp, 4000)
    }
    io_tls_free(t); io_close(c); io_tls_free(ctx)
    return 0
}

fn srv_h2_tls_tunnel_s32(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    if io_tls_alpn(ctx, "h2") != 0 { io_tls_free(ctx); return -11 }
    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -12 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -13 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 4000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }

    mut rx = u8_buf(4096)
    if srv_h2_read_exact(c, t, rx, 0, 24) != 24 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -15 }
    if srv_h2_write_frame(c, t, 4, 0, 0, dummy, 0) < 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -16 }
    mut hpl = u8_buf(32)
    mut dpl = u8_buf(64)
    while 1 {
        if srv_h2_read_exact(c, t, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 && srv_h2_read_exact(c, t, rx, 0, flen) != flen { break }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, t, 4, 1, 0, dummy, 0)
        } else if ftype == 1 && (fflags & 1) != 0 {
            hpl[0] = 136
            if srv_h2_write_frame(c, t, 1, 4, sid, hpl, 1) < 0 { break }
            let dp = u8_write_str(dpl, 0, "h2-tls-tunnel-ok")
            if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
        } else if ftype == 7 {
            break
        }
    }
    io_tls_free(t); io_close(c); io_tls_free(ctx)
    return 0
}

fn srv_h2c_push_s32(srv: int, rst_seen: atomic_i64) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -10 }
    mut rx = u8_buf(4096)
    mut dummy = u8_buf(8)
    if srv_h2_read_exact(c, 0, rx, 0, 24) != 24 { io_close(c); return -11 }
    if srv_h2_write_frame(c, 0, 4, 0, 0, dummy, 0) < 0 { io_close(c); return -12 }

    mut ppl = u8_buf(16)
    mut hpl = u8_buf(16)
    mut dpl = u8_buf(64)
    while 1 {
        if srv_h2_read_exact(c, 0, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 && srv_h2_read_exact(c, 0, rx, 0, flen) != flen { break }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, 0, 4, 1, 0, dummy, 0)
        } else if ftype == 3 && sid == 2 && flen >= 4 {
            let ec = h2_read_u32_be(rx, 0) & 4294967295
            if ec == 8 { atomic_store(rst_seen, 1) }
        } else if ftype == 1 && (fflags & 1) != 0 {
            if sid == 1 {
                // Send unexpected PUSH_PROMISE (sid=1, promised sid=2) before response
                let _pw = h2_write_u32_be(ppl, 0, 2)
                ppl[4] = 130
                if srv_h2_write_frame(c, 0, 5, 4, 1, ppl, 5) < 0 { break }
                hpl[0] = 136
                if srv_h2_write_frame(c, 0, 1, 4, 1, hpl, 1) < 0 { break }
                let dp = u8_write_str(dpl, 0, "after-push-ok")
                if srv_h2_write_frame(c, 0, 0, 1, 1, dpl, dp) < 0 { break }
            } else {
                hpl[0] = 136
                if srv_h2_write_frame(c, 0, 1, 4, sid, hpl, 1) < 0 { break }
                let dp = u8_write_str(dpl, 0, "stream3-ok")
                if srv_h2_write_frame(c, 0, 0, 1, sid, dpl, dp) < 0 { break }
            }
        } else if ftype == 7 {
            break
        }
    }
    io_close(c)
    return 0
}

fn srv_h3_goaway_s32(lis: int) -> int {
    let qconn = io_quic_accept(lis, 5000)
    if qconn < 0 { return -1 }
    mut rx = u8_buf(4096)
    mut out = u8_buf(256)
    mut handled = 0
    while handled < 2 {
        let strm = io_quic_accept_stream(qconn, 4000)
        if strm < 0 { break }
        let n0 = io_quic_read(strm, rx, 0, 4096, 3000)
        if n0 > 0 && rx[0] == 0 {
            io_quic_close(strm)
            handled += 1
        } else if n0 > 0 {
            // Send HTTP/3 GOAWAY (type=7, len=1, id=4) then HEADERS 200 + DATA "h3-goaway-ok"
            mut p = h3_write_varint(out, 0, 7)
            p = h3_write_varint(out, p, 1)
            p = h3_write_varint(out, p, 4)
            p = h3_write_varint(out, p, 1)
            p = h3_write_varint(out, p, 3)
            out[p] = 0; out[p + 1] = 0; out[p + 2] = 217; p += 3
            p = h3_write_varint(out, p, 0)
            p = h3_write_varint(out, p, 12)
            p += u8_write_str(out, p, "h3-goaway-ok")
            let _w = io_quic_write(strm, out, 0, p, 1, 3000)
            io_quic_close(strm)
            handled += 1
        } else {
            io_quic_close(strm)
            break
        }
    }
    io_sleep(100)
    io_quic_close(qconn)
    return 0
}

fn test_rfc_wave3_proxy_connect_h2_push_and_h3_qpack_dyn() -> int {
    let cert = io_arg(0)
    let key = io_arg(1)
    mut factory = http_factory_builder().ca_file(cert).build()

    // 1. Plaintext Forward HTTP Proxy + Proxy-Authorization
    let s_fwd = io_listen("127.0.0.1", 0, 4)
    if s_fwd < 0 { factory.close(); return 3201 }
    let p_fwd = io_socket(s_fwd, 1)
    let st_fwd = spawn srv_fwd_proxy_s32(s_fwd, 18080)

    mut cfwd = factory.builder("127.0.0.1", 18080)
        .options(HttpOptions { version: 1, retries: 0, timeout_ms: 4000 })
        .proxy("127.0.0.1", p_fwd)
        .proxy_auth("puser", "ppass")
        .build()
    if cfwd.get("/proxied") != 0 || cfwd.status() != 200 || cfwd.body_eq("fwd-proxy-ok") == 0 {
        cfwd.close(); let _w = await st_fwd; io_close(s_fwd); factory.close(); return 3202
    }
    cfwd.close()
    if (await st_fwd) != 0 { io_close(s_fwd); factory.close(); return 3203 }
    io_close(s_fwd)

    // 2. HTTPS CONNECT Tunnel (H1 TLS & H2 TLS ALPN "h2")
    if io_argc() >= 2 {
        let s_h1t = io_listen("127.0.0.1", 0, 4)
        let s_h2t = io_listen("127.0.0.1", 0, 4)
        let s_con = io_listen("127.0.0.1", 0, 4)
        if s_h1t < 0 || s_h2t < 0 || s_con < 0 { factory.close(); return 3204 }
        let p_h1t = io_socket(s_h1t, 1)
        let p_h2t = io_socket(s_h2t, 1)
        let p_con = io_socket(s_con, 1)
        let st_h1t = spawn srv_h1_tls_tunnel_s32(s_h1t, cert, key)
        let st_h2t = spawn srv_h2_tls_tunnel_s32(s_h2t, cert, key)
        let st_con = spawn srv_connect_proxy_s32(s_con, p_h1t, p_h2t)

        mut ct1 = factory.builder("127.0.0.1", p_h1t)
            .options(HttpOptions { version: 1, tls: 1, retries: 0, timeout_ms: 4000 })
            .proxy("127.0.0.1", p_con)
            .proxy_auth("puser", "ppass")
            .build()
        if ct1.get("/t-h1") != 0 || ct1.status() != 200 || ct1.body_eq("h1-tls-tunnel-ok") == 0 {
            ct1.close(); io_close(s_con); io_close(s_h1t); io_close(s_h2t); factory.close(); return 3205
        }
        ct1.close()

        mut ct2 = factory.builder("127.0.0.1", p_h2t)
            .options(HttpOptions { tls: 1, retries: 0, timeout_ms: 4000 })
            .proxy("127.0.0.1", p_con)
            .proxy_auth("puser", "ppass")
            .build()
        if ct2.is_open() == 0 || ct2.version() != 2 || ct2.get("/t-h2") != 0 || ct2.status() != 200 || ct2.body_eq("h2-tls-tunnel-ok") == 0 {
            ct2.close(); io_close(s_con); io_close(s_h1t); io_close(s_h2t); factory.close(); return 3206
        }
        ct2.close()

        if (await st_con) != 0 || (await st_h1t) != 0 || (await st_h2t) != 0 {
            io_close(s_con); io_close(s_h1t); io_close(s_h2t); factory.close(); return 3207
        }
        io_close(s_con); io_close(s_h1t); io_close(s_h2t)
    }

    // 3. HTTP/2 PUSH_PROMISE RST_STREAM(CANCEL) guard
    let s_p2 = io_listen("127.0.0.1", 0, 4)
    if s_p2 < 0 { factory.close(); return 3208 }
    let p_p2 = io_socket(s_p2, 1)
    let rst_seen = atomic_i64(0)
    let st_p2 = spawn srv_h2c_push_s32(s_p2, rst_seen)

    mut cp2 = factory.builder("127.0.0.1", p_p2)
        .options(HttpOptions { version: 2, policy: 1, tls: 0, timeout_ms: 4000 })
        .build()
    if cp2.is_open() == 0 || cp2.version() != 2 { cp2.close(); io_close(s_p2); factory.close(); return 3209 }
    if cp2.get("/p1") != 0 || cp2.status() != 200 || cp2.body_eq("after-push-ok") == 0 {
        cp2.close(); io_close(s_p2); factory.close(); return 3210
    }
    if cp2.get("/p3") != 0 || cp2.status() != 200 || cp2.body_eq("stream3-ok") == 0 {
        cp2.close(); io_close(s_p2); factory.close(); return 3211
    }
    cp2.close()
    if (await st_p2) != 0 || atomic_load(rst_seen) != 1 { io_close(s_p2); factory.close(); return 3212 }
    io_close(s_p2)

    // 4. RFC 9204 QPACK Dynamic Table (Encoder Stream + Field Block Decode + FIFO Eviction)
    mut qd = h3_qpack_dyn_new(128)
    mut enc = u8_buf(128)
    mut ep = 0
    // Set Capacity = 128 (001_11111 = 63, 97 -> 31 + 97 = 128)
    enc[ep] = 63; ep += 1; enc[ep] = 97; ep += 1
    // Insert Static Name Ref (:status = idx 24 -> 11_011000 = 216), val = "201"
    enc[ep] = 216; ep += 1; enc[ep] = 3; ep += 1; ep += u8_write_str(enc, ep, "201")
    // Insert Literal Name ("x-q", len=3 -> 01_0_00011 = 67), val = "dyn"
    enc[ep] = 67; ep += 1; ep += u8_write_str(enc, ep, "x-q")
    enc[ep] = 3; ep += 1; ep += u8_write_str(enc, ep, "dyn")
    if h3_qpack_feed_encoder(qd, enc, 0, ep) != 2 || h3_qpack_dyn_size(qd) != 80 {
        factory.close(); return 3213
    }

    // Decode block with RIC=2 (EncIC=3, max_entries=4 -> full_range=8 -> 3-1=2), Sign=1, DeltaBase=0 -> Base=1
    // - Indexed Dynamic rel idx 0 (abs = 1 - 1 - 0 = 0 -> :status: 201) -> 10_000000 = 128
    // - Post-Base Indexed idx 0 (abs = 1 + 0 = 1 -> x-q: dyn) -> 0001_0000 = 16
    // - Literal With Dyn Name Ref rel idx 0 (abs = 0 -> ":status": "201" name ":status", val "ok") -> wait: idx=0 is 01_0_0_0000 = 64
    mut blk = u8_buf(64)
    mut bp = 0
    blk[bp] = 3; bp += 1
    blk[bp] = 128; bp += 1
    blk[bp] = 128; bp += 1
    blk[bp] = 16; bp += 1
    blk[bp] = 64; bp += 1
    blk[bp] = 3; bp += 1; bp += u8_write_str(blk, bp, "202")
    mut qex = http_exchange_new(256, 2048, 16)
    if h3_qpack_decode_block_dyn(qd, blk, 0, bp, qex) < 0 { factory.close(); return 3214 }
    if qex.meta[0] != 202 || qex.meta[4] != 3 || http_resp_header_val_eq(qex, 1, "dyn") == 0 {
        factory.close(); return 3215
    }

    // Feed Duplicate(0) (size +38 = 118) + Insert Literal "ov"="evict" (size +39 -> evicts entry 0 size 42 -> 115)
    mut enc2 = u8_buf(64)
    mut ep2 = 0
    enc2[ep2] = 0; ep2 += 1
    enc2[ep2] = 66; ep2 += 1; ep2 += u8_write_str(enc2, ep2, "ov")
    enc2[ep2] = 5; ep2 += 1; ep2 += u8_write_str(enc2, ep2, "evict")
    if h3_qpack_feed_encoder(qd, enc2, 0, ep2) != 4 || h3_qpack_dyn_dropped(qd) != 1 || h3_qpack_dyn_size(qd) != 115 {
        factory.close(); return 3216
    }

    if h3_qpack_dyn_inserted(qd) != 4 { factory.close(); return 3564 }
    // 5. HTTP/3 GOAWAY over live QUIC
    if io_argc() >= 2 {
        let sctx = http3_ctx_new(0, cert, key)
        let lis = io_quic_listen(sctx, "127.0.0.1", 0)
        if lis < 0 { http3_ctx_close(sctx); factory.close(); return 3217 }
        let hp3 = io_quic_port(lis)
        let st_h3 = spawn srv_h3_goaway_s32(lis)

        let cctx = http3_ctx_new(1, cert, "")
        mut h3c = http3_connect("127.0.0.1", hp3, cctx, 4000)
        if http3_is_open(h3c) == 0 { http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); factory.close(); return 3218 }
        mut hex3 = http_exchange_new(512, 4096, 16)
        if http3_get(h3c, "/g1", hex3) != 0 || hex3.meta[0] != 200 || http_resp_body_eq(hex3, "h3-goaway-ok") == 0 {
            http3_close(h3c); http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); factory.close(); return 3219
        }
        if http3_goaway_id(h3c) != 4 {
            http3_close(h3c); http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); factory.close(); return 3220
        }
        if http3_get(h3c, "/g2", hex3) != -103 {
            http3_close(h3c); http3_ctx_close(cctx); io_quic_close(lis); http3_ctx_close(sctx); factory.close(); return 3221
        }
        http3_close(h3c)
        let _w3 = await st_h3
        http3_ctx_close(cctx)
        io_quic_close(lis)
        http3_ctx_close(sctx)
    }

    factory.close()
    return 0
}

fn srv_h2c_stream_s33(srv: int, gate: atomic_i64) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    mut rx = u8_buf(4096)
    if srv_h2_read_exact(c, 0, rx, 0, 24) != 24 { io_close(c); return -2 }
    mut dummy = u8_buf(8)
    if srv_h2_write_frame(c, 0, 4, 0, 0, dummy, 0) < 0 { io_close(c); return -3 }

    mut hpl = u8_buf(16)
    mut dpl = u8_buf(15000)
    mut req_n = 0
    while 1 {
        if srv_h2_read_exact(c, 0, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > 0 {
            if srv_h2_read_exact(c, 0, rx, 0, flen) != flen { break }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, 0, 4, 1, 0, dummy, 0)
        } else if ftype == 1 && (fflags & 1) != 0 {
            hpl[0] = 136
            if srv_h2_write_frame(c, 0, 1, 4, sid, hpl, 1) < 0 { break }
            if req_n == 0 {
                // Stream 6 * 15000 = 90000 bytes deterministic pattern (> 5x resp_buf_cap=16384)
                mut f = 0
                while f < 6 {
                    let base = f * 15000
                    mut k = 0
                    while k < 15000 {
                        dpl[k] = ((base + k) * 37 + 13) & 255
                        k += 1
                    }
                    mut fl = 0
                    if f == 5 { fl = 1 }
                    if srv_h2_write_frame(c, 0, 0, fl, sid, dpl, 15000) < 0 { break }
                    f += 1
                }
            } else {
                // Two-phase incremental stream: send 100 bytes END_STREAM=0, wait on gate, then send 100 bytes END_STREAM=1
                mut k = 0
                while k < 100 { dpl[k] = 65; k += 1 }
                if srv_h2_write_frame(c, 0, 0, 0, sid, dpl, 100) < 0 { break }
                mut w = 0
                while atomic_load(gate) == 0 && w < 4000 {
                    io_sleep(1)
                    w += 1
                }
                k = 0
                while k < 100 { dpl[k] = 66; k += 1 }
                if srv_h2_write_frame(c, 0, 0, 1, sid, dpl, 100) < 0 { break }
            }
            req_n += 1
        } else if ftype == 7 {
            break
        }
    }
    io_close(c)
    return 0
}

fn srv_h2_upload_s33(srv: int, cert: str, key: str) -> int {
    let ctx = io_tls_make(0, cert, key)
    if ctx <= 0 { return -10 }
    if io_tls_alpn(ctx, "h2") != 0 { io_tls_free(ctx); return -11 }
    let c = io_net_accept(srv, 5000)
    if c < 0 { io_tls_free(ctx); return -12 }
    let t = io_tls_start(ctx, c, "")
    if t <= 0 { io_close(c); io_tls_free(ctx); return -13 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 5000) != 1 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -14 }

    mut rx = u8_buf(65536)
    if srv_h2_read_exact(c, t, rx, 0, 24) != 24 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -15 }
    if srv_h2_write_frame(c, t, 4, 0, 0, dummy, 0) < 0 { io_tls_free(t); io_close(c); io_tls_free(ctx); return -16 }

    mut acc = u8_buf(65536)
    mut acc_len = 0
    mut req_n = 0
    mut hpl = u8_buf(16)
    mut dpl = u8_buf(64)
    while 1 {
        if srv_h2_read_exact(c, t, rx, 0, 9) != 9 { break }
        let flen = h2_read_u24_be(rx, 0)
        let ftype = rx[3] & 255
        let fflags = rx[4] & 255
        let sid = h2_read_u32_be(rx, 5) & 2147483647
        if flen > len(rx) { break }
        if flen > 0 {
            if srv_h2_read_exact(c, t, rx, 0, flen) != flen { break }
        }
        if ftype == 4 && (fflags & 1) == 0 {
            let _sa = srv_h2_write_frame(c, t, 4, 1, 0, dummy, 0)
        } else if ftype == 1 {
            acc_len = 0
        } else if ftype == 0 {
            if flen > 0 && acc_len + flen <= len(acc) {
                buf_copy(acc, acc_len, rx, 0, flen)
                acc_len += flen
            }
            if (fflags & 1) != 0 {
                mut ok = 1
                if req_n == 0 {
                    if acc_len != 45000 { ok = 0 }
                    mut i = 0
                    while i < acc_len && ok != 0 {
                        if acc[i] != ((i * 37 + 13) & 255) { ok = 0 }
                        i += 1
                    }
                } else {
                    if acc_len <= 45000 { ok = 0 }
                    if u8_find(acc, 0, acc_len, "s33_upload.bin") < 0 { ok = 0 }
                }
                if ok != 0 {
                    hpl[0] = 136
                    if srv_h2_write_frame(c, t, 1, 4, sid, hpl, 1) < 0 { break }
                    mut dp = 0
                    if req_n == 0 { dp = u8_write_str(dpl, 0, "h2-up-ok:") }
                    else { dp = u8_write_str(dpl, 0, "h2-mp-ok:") }
                    dp += u8_write_int(dpl, dp, acc_len)
                    if srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp) < 0 { break }
                } else {
                    hpl[0] = 142
                    let _h5 = srv_h2_write_frame(c, t, 1, 4, sid, hpl, 1)
                    let dp = u8_write_str(dpl, 0, "h2-up-bad")
                    let _d5 = srv_h2_write_frame(c, t, 0, 1, sid, dpl, dp)
                }
                req_n += 1
            }
        } else if ftype == 7 {
            break
        }
    }
    io_tls_free(t)
    io_close(c)
    io_tls_free(ctx)
    return 0
}

fn srv_h3_upload_s33(lis: int) -> int {
    let qconn = io_quic_accept(lis, 5000)
    if qconn < 0 { return -1 }
    mut rx = u8_buf(65536)
    mut acc = u8_buf(65536)
    mut out = u8_buf(256)
    mut iv = i64_buf(4)
    mut handled = 0
    mut req_n = 0
    while handled < 4 {
        let strm = io_quic_accept_stream(qconn, 4000)
        if strm < 0 { break }
        let n0 = io_quic_read(strm, rx, 0, 65536, 3000)
        if n0 <= 0 {
            io_quic_close(strm)
            handled += 1
            continue
        }
        if rx[0] == 0 {
            io_quic_close(strm)
            handled += 1
            continue
        }
        mut tot = n0
        while tot < len(rx) {
            let nr = io_quic_read(strm, rx, tot, len(rx) - tot, 3000)
            if nr <= 0 { break }
            tot += nr
        }
        mut acc_len = 0
        mut rp = 0
        while rp < tot {
            let r1 = h3_read_varint(rx, rp, tot, iv)
            if r1 < 0 { break }
            let ft = iv[0]
            let r2 = h3_read_varint(rx, r1, tot, iv)
            if r2 < 0 { break }
            let fl = iv[0]
            rp = r2
            if rp + fl > tot { break }
            if ft == 0 && fl > 0 && acc_len + fl <= len(acc) {
                buf_copy(acc, acc_len, rx, rp, fl)
                acc_len += fl
            }
            rp += fl
        }
        mut ok = 1
        if req_n == 0 {
            if acc_len != 45000 { ok = 0 }
            mut i = 0
            while i < acc_len && ok != 0 {
                if acc[i] != ((i * 37 + 13) & 255) { ok = 0 }
                i += 1
            }
        } else {
            if acc_len <= 45000 { ok = 0 }
            if u8_find(acc, 0, acc_len, "s33_upload.bin") < 0 { ok = 0 }
        }
        mut p = h3_write_varint(out, 0, 1)
        p = h3_write_varint(out, p, 3)
        if ok != 0 {
            out[p] = 0; out[p + 1] = 0; out[p + 2] = 217; p += 3
        } else {
            out[p] = 0; out[p + 1] = 0; out[p + 2] = 223; p += 3
        }
        mut msg = u8_buf(64)
        mut mp = 0
        if ok != 0 {
            if req_n == 0 { mp = u8_write_str(msg, 0, "h3-up-ok:") }
            else { mp = u8_write_str(msg, 0, "h3-mp-ok:") }
            mp += u8_write_int(msg, mp, acc_len)
        } else {
            mp = u8_write_str(msg, 0, "h3-up-bad")
        }
        p = h3_write_varint(out, p, 0)
        p = h3_write_varint(out, p, mp)
        buf_copy(out, p, msg, 0, mp)
        p += mp
        let _w = io_quic_write(strm, out, 0, p, 1, 3000)
        io_quic_close(strm)
        req_n += 1
        handled += 1
        if req_n >= 2 { break }
    }
    io_sleep(100)
    io_quic_close(qconn)
    return 0
}

fn test_o1_streaming_h2_backpressure_and_h2_h3_upload() -> int {
    // Subtest A: H2 incremental streaming > resp_buf_cap (O(1) RAM backpressure) + chunk before END_STREAM
    let gate = atomic_i64(0)
    let s1 = io_listen("127.0.0.1", 0, 4)
    if s1 < 0 { return 3301 }
    let p1 = io_socket(s1, 1)
    let st1 = spawn srv_h2c_stream_s33(s1, gate)

    mut fac = http_factory()
    mut c1 = fac.client("127.0.0.1", p1, HttpOptions {
        version: 2,
        tls: 0,
        resp_buf_cap: 16384,
        timeout_ms: 5000
    })
    if c1.is_open() == 0 { c1.close(); io_close(s1); fac.close(); return 3302 }

    if c1.stream_get("/big90k") != 0 { c1.close(); io_close(s1); fac.close(); return 3303 }
    mut cbuf = u8_buf(8192)
    mut tot = 0
    while 1 {
        let nr = c1.stream_read(cbuf, 0, 8192)
        if nr < 0 { c1.stream_close(); c1.close(); io_close(s1); fac.close(); return 3304 }
        if nr == 0 { break }
        if tot == 0 && c1.status() != 200 { c1.stream_close(); c1.close(); io_close(s1); fac.close(); return 3305 }
        mut k = 0
        while k < nr {
            if cbuf[k] != (((tot + k) * 37 + 13) & 255) {
                c1.stream_close(); c1.close(); io_close(s1); fac.close(); return 3306
            }
            k += 1
        }
        tot += nr
    }
    if tot != 90000 || c1.stream_total_read() != 90000 {
        c1.stream_close(); c1.close(); io_close(s1); fac.close(); return 3307
    }
    c1.stream_close()

    if c1.stream_get("/incremental") != 0 { c1.close(); io_close(s1); fac.close(); return 3308 }
    let r1 = c1.stream_read(cbuf, 0, 256)
    if r1 != 100 || c1.status() != 200 || cbuf[0] != 65 || cbuf[99] != 65 {
        c1.stream_close(); c1.close(); io_close(s1); fac.close(); return 3309
    }
    atomic_store(gate, 1)
    let r2 = c1.stream_read(cbuf, 0, 256)
    if r2 != 100 || cbuf[0] != 66 || cbuf[99] != 66 {
        c1.stream_close(); c1.close(); io_close(s1); fac.close(); return 3310
    }
    if c1.stream_read(cbuf, 0, 256) != 0 {
        c1.stream_close(); c1.close(); io_close(s1); fac.close(); return 3311
    }
    c1.stream_close()
    c1.close()
    if (await st1) != 0 { io_close(s1); fac.close(); return 3312 }
    io_close(s1)

    if io_argc() >= 2 {
        let cert = io_arg(0)
        let key = io_arg(1)
        let base_dir = tst_dirname(cert)
        let up_file = base_dir + "/s33_upload.bin"
        mut bin45k = u8_buf(45000)
        let _fb = tst_fill_bin_pattern(bin45k, 45000)
        if http_write_file_path(up_file, bin45k, 0, 45000) != 45000 { fac.close(); return 3313 }

        // Subtest B: H2 TLS streaming upload_file_chunked + upload_file_multipart_stream
        mut tf = http_factory_builder().ca_file(cert).build()
        let s2 = io_listen("127.0.0.1", 0, 4)
        if s2 < 0 { tf.close(); fac.close(); return 3314 }
        let p2 = io_socket(s2, 1)
        let st2 = spawn srv_h2_upload_s33(s2, cert, key)
        mut c2 = tf.client("127.0.0.1", p2, HttpOptions {
            version: 2, tls: 1, insecure: 1, timeout_ms: 5000
        })
        if c2.is_open() == 0 { c2.close(); io_close(s2); tf.close(); fac.close(); return 3315 }
        if c2.upload_file_chunked("/up-raw", up_file) != 0 || c2.status() != 200 || c2.body() != "h2-up-ok:45000" {
            c2.close(); io_close(s2); tf.close(); fac.close(); return 3316
        }
        if c2.upload_file_multipart_stream("/up-mp", "doc", up_file) != 0 || c2.status() != 200 || u8_eq(c2.ex.resp_buf, c2.body_off(), 9, "h2-mp-ok:") == 0 {
            c2.close(); io_close(s2); tf.close(); fac.close(); return 3317
        }
        c2.close()
        if (await st2) != 0 { io_close(s2); tf.close(); fac.close(); return 3318 }
        io_close(s2)

        // Subtest C: H3 QUIC streaming upload_file_chunked + upload_file_multipart_stream
        let sctx = http3_ctx_new(0, cert, key)
        let lis = io_quic_listen(sctx, "127.0.0.1", 0)
        if lis < 0 { http3_ctx_close(sctx); tf.close(); fac.close(); return 3319 }
        let hp3 = io_quic_port(lis)
        let st3 = spawn srv_h3_upload_s33(lis)
        mut c3 = tf.client("127.0.0.1", hp3, HttpOptions {
            version: 3, tls: 1, insecure: 1, timeout_ms: 5000
        })
        if c3.is_open() == 0 {
            c3.close(); io_quic_close(lis); http3_ctx_close(sctx); tf.close(); fac.close(); return 3320
        }
        if c3.upload_file_chunked("/h3-up-raw", up_file) != 0 || c3.status() != 200 || c3.body() != "h3-up-ok:45000" {
            c3.close(); io_quic_close(lis); http3_ctx_close(sctx); tf.close(); fac.close(); return 3321
        }
        if c3.upload_file_multipart_stream("/h3-up-mp", "doc", up_file) != 0 || c3.status() != 200 || u8_eq(c3.ex.resp_buf, c3.body_off(), 9, "h3-mp-ok:") == 0 {
            c3.close(); io_quic_close(lis); http3_ctx_close(sctx); tf.close(); fac.close(); return 3322
        }
        c3.close()
        if (await st3) != 0 { io_quic_close(lis); http3_ctx_close(sctx); tf.close(); fac.close(); return 3323 }
        io_quic_close(lis)
        http3_ctx_close(sctx)
        tf.close()
    }

    fac.close()
    return 0
}

fn srv_mtls_one(srv: int, sctx: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c < 0 { return -1 }
    let t = io_tls_start(sctx, c, "")
    if t <= 0 { io_close(c); return -2 }
    mut dummy = u8_buf(8)
    if io_tls_net(t, 0, dummy, 0, 0, 3000) != 1 {
        io_tls_free(t); io_close(c); return -3
    }
    mut rb = u8_buf(2048)
    let _nr = srv_tls_read_req(t, rb, 2048)
    mut wb = u8_buf(256)
    mut p = u8_write_str(wb, 0, "HTTP/1.1 200 OK")
    wb[p] = 13; wb[p + 1] = 10; p += 2
    p += u8_write_str(wb, p, "Content-Length: 7")
    wb[p] = 13; wb[p + 1] = 10; p += 2
    p += u8_write_str(wb, p, "Connection: close")
    wb[p] = 13; wb[p + 1] = 10; p += 2
    wb[p] = 13; wb[p + 1] = 10; p += 2
    p += u8_write_str(wb, p, "mtls-ok")
    let _nw = srv_tls_write_all(t, wb, p)
    io_tls_free(t)
    io_close(c)
    return 0
}

fn test_http_mtls_and_pinning() -> int {
    mut ca_seed = u8_buf(32); buf_fill(ca_seed, 51)
    mut srv_seed = u8_buf(32); buf_fill(srv_seed, 62)
    mut cli_seed = u8_buf(32); buf_fill(cli_seed, 73)
    mut srv_pub = u8_buf(32); ed25519_public_key(srv_seed, srv_pub)
    mut cli_pub = u8_buf(32); ed25519_public_key(cli_seed, cli_pub)

    let ca_pem = x509_generate_self_signed_ed25519(ca_seed, "HTTP mTLS CA", "Rush", "", "", 1)
    let srv_pem = x509_generate_signed_ed25519(srv_pub, "127.0.0.1", "Rush", "localhost", "127.0.0.1", 0, ca_seed, "HTTP mTLS CA")
    let srv_key_pem = pkcs8_encode_ed25519_pem(srv_seed)
    let cli_pem = x509_generate_signed_ed25519(cli_pub, "rush-client", "Rush", "rush-client", "", 0, ca_seed, "HTTP mTLS CA")
    let cli_key_pem = pkcs8_encode_ed25519_pem(cli_seed)
    let srv_parsed = x509_parse_pem(srv_pem)
    if srv_parsed.valid != 1 { return 3401 }

    mut sc_b = u8_buf(len(srv_pem) + 4); u8_write_str(sc_b, 0, srv_pem)
    mut sk_b = u8_buf(len(srv_key_pem) + 4); u8_write_str(sk_b, 0, srv_key_pem)
    mut ca_b = u8_buf(len(ca_pem) + 4); u8_write_str(ca_b, 0, ca_pem)
    let sctx = io_tls_make_mem(0, sc_b, len(srv_pem), sk_b, len(srv_key_pem))
    if sctx <= 0 { return 3402 }
    if io_tls_set_client_ca(sctx, ca_b, len(ca_pem), 1) != 0 { io_tls_free(sctx); return 3403 }

    let lis = io_listen("127.0.0.1", 0, 4)
    if lis < 0 { io_tls_free(sctx); return 3404 }
    let port = io_socket(lis, 1)

    let fac_rc = test_http_tls_factories(lis, sctx, ca_pem, cli_pem, cli_key_pem, srv_parsed.fingerprint_sha256)
    if fac_rc != 0 { io_close(lis); io_tls_free(sctx); return fac_rc }
    // 1. Valid mTLS + matching SHA-256 pin succeeds
    let t1 = spawn srv_mtls_one(lis, sctx)
    mut f1 = http_factory_new_tls_mem(4, 4, 1, ca_pem)
    if http_factory_set_client_cert_pem(f1, cli_pem, cli_key_pem) != 0 {
        http_factory_close(f1); io_close(lis); io_tls_free(sctx); return 3405
    }
    http_factory_set_pin_sha256(f1, srv_parsed.fingerprint_sha256)
    mut cfg1 = http_config_tls("127.0.0.1", port)
    mut c1 = http_factory_create_client(f1, cfg1)
    mut ex1 = http_exchange_new(4096, 4096, 32)
    let rc1 = http_client_get(c1, "/mtls", ex1)
    let _s1 = await t1
    http_factory_close(f1)
    if rc1 != 0 || http_resp_status(ex1) != 200 || http_resp_body_eq(ex1, "mtls-ok") == 0 {
        io_close(lis); io_tls_free(sctx); return 3406
    }

    // 2. Missing client cert fails with http_err_tls()
    let t2 = spawn srv_mtls_one(lis, sctx)
    mut f2 = http_factory_new_tls_mem(4, 4, 1, ca_pem)
    mut c2 = http_factory_create_client(f2, http_config_tls("127.0.0.1", port))
    mut ex2 = http_exchange_new(4096, 4096, 32)
    let rc2 = http_client_get(c2, "/mtls", ex2)
    let _s2 = await t2
    http_factory_close(f2)
    if rc2 != http_err_tls() {
        io_close(lis); io_tls_free(sctx); return 3407
    }

    // 3. Wrong SHA-256 pin fails with http_err_tls()
    let t3 = spawn srv_mtls_one(lis, sctx)
    mut f3 = http_factory_new_tls_mem(4, 4, 1, ca_pem)
    http_factory_set_client_cert_pem(f3, cli_pem, cli_key_pem)
    http_factory_set_pin_sha256(f3, "0000000000000000000000000000000000000000000000000000000000000000")
    mut c3 = http_factory_create_client(f3, http_config_tls("127.0.0.1", port))
    mut ex3 = http_exchange_new(4096, 4096, 32)
    let rc3 = http_client_get(c3, "/mtls", ex3)
    let _s3 = await t3
    http_factory_close(f3)
    io_close(lis)
    io_tls_free(sctx)
    if rc3 != http_err_tls() { return 3408 }
    return 0
}

run_all_tests()
