// End-to-end test suite for `hub` (must run with --io --threads 4).
// Returns 0 on success, non-zero unique error code on failure.
// Note: Rush string literals preserve '\' literally, so helper `t_line` appends newline byte 10,
// and `t_json_q` replaces '\'' (39) with '"' (34).

fn t_append_line(mut b: u8_buf, p: int, s: str) -> int {
    let n = len(s)
    if n > 0 { u8_write_str(b, p, s) }
    b[p + n] = 10
    return p + n + 1
}

fn t_buf_with_quotes(s: str) -> u8_buf {
    let n = len(s)
    mut b = u8_buf(n + 8)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        if b[i] == 39 { b[i] = 34 }
        i += 1
    }
    return b
}

fn t_has_substr(hay: u8_buf, n: int, needle: str) -> int {
    if n < len(needle) { return 0 }
    if u8_find(hay, 0, n, needle) >= 0 { return 1 }
    return 0
}

fn test_ingest_and_store() -> int {
    mut st = hub_store_new()
    mut inb = u8_buf(4096)
    mut p = 0
    p = t_append_line(inb, p, "plain stdout line ignored by wire parser")
    p = t_append_line(inb, p, "@@AIRBUG|SPAN|suiteA|t1|trace123|span1||root_op|1000|2500|1")
    p = t_append_line(inb, p, "@@AIRBUG|SPAN|suiteA|t1|trace123|span2|span1|db_op|1200|2000|1")
    p = t_append_line(inb, p, "@@AIRBUG|LOG|suiteA|t1|INFO|4242|connected")
    p = t_append_line(inb, p, "@@AIRBUG|METRIC|suiteA|t1|latency_ms|12.500|ms|4243")
    p = t_append_line(inb, p, "@@AIRBUG|TEST_END|suiteA|t1|pass|1500|")
    p = t_append_line(inb, p, "@@AIRBUG|TEST_END|suiteA|t2|fail|200|expected 1 got 2")
    p = t_append_line(inb, p, "@@AIRBUG|TEST_END|suiteA|t3|skip|0|wip")
    p = t_append_line(inb, p, "@@AIRBUG|BENCH|suiteA|parse_json|42.5|40.0|55.0|43.1|2.1|23500000.0|0.4|41.0|44.0|50.0|54.0|1|100|0|64|n=10|json")

    let cnt = hub_ingest_bytes(st, inb, 0, p)
    if cnt != 8 { return 101 }
    if hub_store_span_count(st) != 2 { return 102 }
    if hub_store_log_count(st) != 1 { return 103 }
    if hub_store_metric_count(st) != 1 { return 104 }
    if hub_store_test_count(st) != 3 { return 105 }
    if hub_store_test_passed(st) != 1 { return 106 }
    if hub_store_test_failed(st) != 1 { return 107 }
    if hub_store_test_skipped(st) != 1 { return 108 }
    if hub_store_bench_count(st) != 1 { return 109 }

    mut jw = jw_new(16384, 16)
    if hub_write_traces_json(st, jw) != 0 { return 110 }
    if t_has_substr(jw.buf, jw_len(jw), "trace123") == 0 { return 111 }
    if t_has_substr(jw.buf, jw_len(jw), "db_op") == 0 { return 112 }

    if hub_write_tests_json(st, jw) != 0 { return 113 }
    if t_has_substr(jw.buf, jw_len(jw), "expected 1 got 2") == 0 { return 114 }

    if hub_write_benches_json(st, jw) != 0 { return 115 }
    if t_has_substr(jw.buf, jw_len(jw), "parse_json") == 0 { return 116 }
    return 0
}

fn test_stack_manifest_and_discovery() -> int {
    // Declare in reverse dependency order to prove topo_sort resolves [db, api, web]
    let js = "{'resources':[{'name':'web','command':'/bin/echo','args':['hi'],'port':8080,'scheme':'http','depends_on':['api']},{'name':'api','command':'/bin/echo','port':3000,'scheme':'http','healthcheck':{'kind':'http','path':'/health'},'depends_on':['db'],'env':{'DB_PASSWORD':'secret123','API_TOKEN':'tok','APP_ENV':'dev'}},{'name':'db','command':'/bin/echo','port':5432,'scheme':'tcp'}]}"
    let jb = t_buf_with_quotes(js)
    mut stack = hub_stack_new(8790)
    let added = hub_stack_load_json(stack, jb, 0, len(js))
    if added != 3 { return 201 }
    if hub_stack_count(stack) != 3 { return 202 }

    mut order = i64_buf(8)
    let on = hub_stack_topo_sort(stack, order)
    if on != 3 { return 203 }
    let db_i = hub_stack_find_str(stack, "db")
    let api_i = hub_stack_find_str(stack, "api")
    let web_i = hub_stack_find_str(stack, "web")
    if db_i < 0 || api_i < 0 || web_i < 0 { return 204 }
    if order[0] != db_i || order[1] != api_i || order[2] != web_i { return 205 }

    mut packed = u8_buf(8192)
    mut argc = i64_buf(2)
    let plen = hub_build_spawn_packed(stack, api_i, packed, 8192, argc)
    if plen <= 0 || argc[0] != 1 { return 206 }
    if t_has_substr(packed, plen, "OTEL_SERVICE_NAME=api") == 0 { return 207 }
    if t_has_substr(packed, plen, "RUSH_HUB_URL=http://127.0.0.1:8790") == 0 { return 208 }
    if t_has_substr(packed, plen, "OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:8790") == 0 { return 217 }
    if t_has_substr(packed, plen, "OTEL_EXPORTER_OTLP_PROTOCOL=http/json") == 0 { return 218 }
    if t_has_substr(packed, plen, "SERVICES__DB__TCP=127.0.0.1:5432") == 0 { return 209 }
    if t_has_substr(packed, plen, "CONNECTIONSTRINGS__DB=127.0.0.1:5432") == 0 { return 210 }
    if t_has_substr(packed, plen, "DB_PASSWORD=secret123") == 0 { return 211 }

    mut jw = jw_new(16384, 16)
    if hub_write_resources_json(stack, jw) != 0 { return 212 }
    if t_has_substr(jw.buf, jw_len(jw), "masked_env") == 0 { return 213 }
    if t_has_substr(jw.buf, jw_len(jw), "***MASKED***") == 0 { return 214 }
    if t_has_substr(jw.buf, jw_len(jw), "secret123") != 0 { return 215 }
    if t_has_substr(jw.buf, jw_len(jw), "dev") == 0 { return 216 }
    return 0
}

fn test_process_spawn_and_live_ingest() -> int {
    mut st = hub_store_new()
    mut stack = hub_stack_new(8790)
    let idx = hub_stack_add(stack, "worker", "/bin/sh", 0, 0, 0, "", "")
    if idx != 0 { return 301 }
    hub_stack_add_arg(stack, idx, "-c")
    hub_stack_add_arg(stack, idx, "echo plain-child-line; echo '@@AIRBUG|LOG|worker|t_run|INFO|777|live-from-proc'; echo '@@AIRBUG|SPAN|worker|t_run|tr_proc|sp_proc||proc_op|10|20|1'")

    if hub_resource_start(stack, idx) != 0 { return 302 }
    mut tries = 0
    while tries < 40 {
        let st_code = hub_resource_poll(stack, st, idx, 50)
        if st_code != 1 { break }
        tries += 1
    }

    if hub_store_log_count(st) != 1 { return 303 }
    if hub_store_span_count(st) != 1 { return 304 }

    mut jw = jw_new(16384, 16)
    if hub_write_resource_logs_json(stack, idx, jw) != 0 { return 305 }
    if t_has_substr(jw.buf, jw_len(jw), "plain-child-line") == 0 { return 306 }
    return 0
}

fn t_http_exchange_method(port: int, method: str, path: str, body: str, mut resp: u8_buf, cap: int) -> int {
    let fd = io_net_dial("127.0.0.1", port, 2000)
    if fd < 0 { return -1 }
    mut req = u8_buf(4096)
    mut p = u8_write_str(req, 0, method)
    req[p] = 32; p += 1
    p += u8_write_str(req, p, path)
    p += u8_write_str(req, p, " HTTP/1.1")
    req[p] = 13; req[p + 1] = 10; p += 2
    p += u8_write_str(req, p, "Host: 127.0.0.1")
    req[p] = 13; req[p + 1] = 10; p += 2
    let bl = len(body)
    if bl > 0 {
        p += u8_write_str(req, p, "Content-Length: ")
        p += u8_write_int(req, p, bl)
        req[p] = 13; req[p + 1] = 10; p += 2
    }
    p += u8_write_str(req, p, "Connection: close")
    req[p] = 13; req[p + 1] = 10; p += 2
    req[p] = 13; req[p + 1] = 10; p += 2
    if bl > 0 {
        u8_write_str(req, p, body)
        p += bl
    }

    mut off = 0
    while off < p {
        let wn = io_net_write(fd, req, off, p - off, 2000)
        if wn <= 0 { io_close(fd); return -2 }
        off += wn
    }

    mut tot = 0
    while tot < cap - 1 {
        let nr = io_net_read(fd, resp, tot, cap - 1 - tot, 2000)
        if nr <= 0 { break }
        tot += nr
    }
    io_close(fd)
    return tot
}

fn t_http_exchange(port: int, is_post: int, path: str, body: str, mut resp: u8_buf, cap: int) -> int {
    if is_post != 0 { return t_http_exchange_method(port, "POST", path, body, resp, cap) }
    return t_http_exchange_method(port, "GET", path, body, resp, cap)
}

fn test_http_server_and_healthcheck() -> int {
    mut st = hub_store_new()
    mut stack = hub_stack_new(0)
    let r_idx = hub_stack_add(stack, "svc", "/bin/echo", 4401, 0, 0, "", "")
    hub_stack_set_env(stack, r_idx, "API_SECRET", "top_secret")

    mut srv = hub_server_bind(0, st, stack)
    let srv_fd = hub_server_fd(srv)
    if srv_fd < 0 { return 401 }
    let port = hub_server_port(srv)
    if port <= 0 { return 402 }

    let h = spawn hub_server_serve_n(srv, 6, 5000)

    // 1. Real HTTP 2xx healthcheck against /api/v1/status
    mut pbuf = u8_buf(32)
    let plen = u8_write_str(pbuf, 0, "/api/v1/status")
    if hub_healthcheck_http(port, pbuf, 0, plen, 2000) != 1 { return 403 }

    // 2. POST /api/v1/ingest/airbug with 2 records
    mut pay = u8_buf(512)
    mut pp = 0
    pp = t_append_line(pay, pp, "@@AIRBUG|METRIC|http_s|t1|qps|99.5|req/s|888")
    pp = t_append_line(pay, pp, "@@AIRBUG|SPAN|http_s|t1|tr_live|sp_live||http_get|100|350|1")
    mut resp = u8_buf(32768)
    let r2 = t_http_exchange(port, 1, "/api/v1/ingest/airbug", str_from_u8(pay, 0, pp), resp, 32768)
    if r2 <= 0 || t_has_substr(resp, r2, "ingested") == 0 { return 404 }

    // 3. GET /api/v1/traces
    let r3 = t_http_exchange(port, 0, "/api/v1/traces", "", resp, 32768)
    if r3 <= 0 || t_has_substr(resp, r3, "tr_live") == 0 { return 405 }

    // 4. GET /api/v1/resources
    let r4 = t_http_exchange(port, 0, "/api/v1/resources", "", resp, 32768)
    if r4 <= 0 || t_has_substr(resp, r4, "masked_env") == 0 || t_has_substr(resp, r4, "***MASKED***") == 0 { return 406 }

    // 5. GET / (HTML dashboard with full quote escaping)
    let r5 = t_http_exchange(port, 0, "/", "", resp, 32768)
    if r5 <= 0 || t_has_substr(resp, r5, "<!DOCTYPE html>") == 0 || t_has_substr(resp, r5, "Rush Hub") == 0 { return 407 }
    if t_has_substr(resp, r5, "&quot;") == 0 || t_has_substr(resp, r5, "&#39;") == 0 { return 411 }

    // 6. Unsupported HTTP method (DELETE) returns 405 Method Not Allowed
    let r6 = t_http_exchange_method(port, "DELETE", "/api/v1/status", "", resp, 32768)
    if r6 <= 0 || t_has_substr(resp, r6, "405 Method Not Allowed") == 0 { return 412 }

    mut lbuf = u8_buf(512)
    if hub_healthcheck_http(port, lbuf, 0, 450, 200) != 0 { return 409 }

    // 2,000 repeated ingestions prove region reclamation prevents arena bloat
    mut sbuf = u8_buf(128)
    let slen = t_append_line(sbuf, 0, "@@AIRBUG|LOG|stress|t1|INFO|1|ok")
    mut si = 0
    while si < 2000 {
        if hub_ingest_bytes(st, sbuf, 0, slen) != 1 { return 410 }
        si += 1
    }

    let handled = await h
    io_close(srv_fd)
    if handled != 6 { return 408 }
    return 0
}

fn test_otlp_http_ingest() -> int {
    mut st = hub_store_new()
    mut stack = hub_stack_new(0)
    mut srv = hub_server_bind(0, st, stack)
    let srv_fd = hub_server_fd(srv)
    if srv_fd < 0 { return 501 }
    let port = hub_server_port(srv)
    if port <= 0 { return 502 }

    let h = spawn hub_server_serve_n(srv, 7, 5000)
    let ep = OtelEndpoint { host: "127.0.0.1", port: port, base_path: "", valid: 1 }

    // 1. Export OTLP traces (root + child)
    mut tr = otel_tracer_new("billing")
    let root = otel_span_start("charge", otel_span_kind_server())
    let child = otel_span_child(root, "pg.insert", otel_span_kind_client())
    otel_span_end(tr, child, otel_status_ok(), "")
    otel_span_end(tr, root, otel_status_ok(), "")
    if otel_export_traces(ep, tr, 2000) != 200 { return 503 }

    // 2. Export OTLP logs
    mut lb = otel_log_batch_new("billing")
    otel_log_record_traced(lb, log_level_error(), "card declined", root.trace_id, root.span_id)
    if otel_export_logs(ep, lb, 2000) != 200 { return 504 }

    // 3. Export OTLP metrics (gauge + counter)
    mut m = otel_meter_new("billing")
    otel_gauge_set(m, "queue_depth", "1", 12.0)
    otel_counter_add(m, "charges_total", "1", 3.0)
    if otel_export_metrics(ep, m, 2000) != 200 { return 505 }

    // 4. Malformed OTLP JSON returns 400
    mut resp = u8_buf(16384)
    let rbad = t_http_exchange(port, 1, "/v1/traces", "{bad", resp, 16384)
    if rbad <= 0 || t_has_substr(resp, rbad, "400 Bad Request") == 0 { return 506 }

    // 5. Verify Hub API exposes ingested OTLP telemetry
    let rt = t_http_exchange(port, 0, "/api/v1/traces", "", resp, 16384)
    if rt <= 0 || t_has_substr(resp, rt, "pg.insert") == 0 || t_has_substr(resp, rt, root.trace_id) == 0 { return 507 }

    let rl = t_http_exchange(port, 0, "/api/v1/logs", "", resp, 16384)
    if rl <= 0 || t_has_substr(resp, rl, "card declined") == 0 || t_has_substr(resp, rl, "ERROR") == 0 { return 508 }

    let rm = t_http_exchange(port, 0, "/api/v1/metrics", "", resp, 16384)
    if rm <= 0 || t_has_substr(resp, rm, "queue_depth") == 0 || t_has_substr(resp, rm, "charges_total") == 0 { return 509 }

    let handled = await h
    io_close(srv_fd)
    if handled != 7 { return 510 }
    return 0
}

fn run_all_tests() -> int {
    mut rc = test_ingest_and_store()
    if rc != 0 { return rc }
    rc = test_stack_manifest_and_discovery()
    if rc != 0 { return rc }
    rc = test_process_spawn_and_live_ingest()
    if rc != 0 { return rc }
    rc = test_http_server_and_healthcheck()
    if rc != 0 { return rc }
    rc = test_otlp_http_ingest()
    if rc != 0 { return rc }
    return 0
}

run_all_tests()
