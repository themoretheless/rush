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

fn test_otlp_sentry_scratch_bounds() -> int {
    mut st = hub_store_new()
    mut src = u8_buf(8000)
    buf_fill(src, 65)
    mut args = i64_buf(16)
    args[0] = 0; args[1] = 2000
    args[2] = 2000; args[3] = 2000
    args[4] = 4000; args[5] = 2000
    args[6] = 6000; args[7] = 2000
    if hub_bridge_otlp_error_to_sentry(st, src, args, 1) != -1 { return 920 }
    if hub_store_issue_count(st) != 0 || hub_store_event_count(st) != 0 { return 921 }

    mut small = u8_buf(1)
    small[0] = 65
    args[0] = 0; args[1] = 1
    args[2] = 0; args[3] = 1
    args[4] = 0; args[5] = 1
    args[6] = 0; args[7] = 1
    if hub_bridge_otlp_error_to_sentry(st, small, args, 2) <= 0 { return 922 }
    if hub_store_issue_count(st) != 1 || hub_store_event_count(st) != 1 { return 923 }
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
    return t_http_exchange_from(port, method, path, "127.0.0.1", "", body, resp, cap)
}

fn t_http_exchange_from(port: int, method: str, path: str, host: str, origin: str, body: str, mut resp: u8_buf, cap: int) -> int {
    let fd = io_net_dial("127.0.0.1", port, 2000)
    if fd < 0 { return -1 }
    mut req = u8_buf(4096)
    mut p = u8_write_str(req, 0, method)
    req[p] = 32; p += 1
    p += u8_write_str(req, p, path)
    p += u8_write_str(req, p, " HTTP/1.1")
    req[p] = 13; req[p + 1] = 10; p += 2
    p += u8_write_str(req, p, "Host: ")
    p += u8_write_str(req, p, host)
    req[p] = 13; req[p + 1] = 10; p += 2
    if len(origin) > 0 {
        p += u8_write_str(req, p, "Origin: ")
        p += u8_write_str(req, p, origin)
        req[p] = 13; req[p + 1] = 10; p += 2
    }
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

// A page on another site must neither read the hub through its own DNS name nor drive it.
fn test_request_origin_guard() -> int {
    mut srv = hub_server_bind(0, hub_store_new(), hub_stack_new(0))
    let srv_fd = hub_server_fd(srv)
    if srv_fd < 0 { return 701 }
    let port = hub_server_port(srv)
    let h = spawn hub_server_serve_n(srv, 6, 5000)
    mut resp = u8_buf(8192)
    let stop = "/api/v1/resources/stop?name=svc"
    let denied = "403 Forbidden"

    let r1 = t_http_exchange_from(port, "GET", "/api/v1/status", "attacker.example", "", "", resp, 8192)
    if r1 <= 0 || t_has_substr(resp, r1, denied) == 0 { return 702 }
    let r2 = t_http_exchange_from(port, "GET", "/api/v1/status", "localhost:9000", "", "", resp, 8192)
    if r2 <= 0 || t_has_substr(resp, r2, denied) != 0 { return 703 }
    let r3 = t_http_exchange_from(port, "POST", stop, "localhost:9000", "http://attacker.example", "", resp, 8192)
    if r3 <= 0 || t_has_substr(resp, r3, denied) == 0 { return 704 }
    let r4 = t_http_exchange_from(port, "POST", stop, "localhost:9000", "null", "", resp, 8192)
    if r4 <= 0 || t_has_substr(resp, r4, denied) == 0 { return 705 }
    let r5 = t_http_exchange_from(port, "POST", stop, "localhost:9000", "http://localhost:9000", "", resp, 8192)
    if r5 <= 0 || t_has_substr(resp, r5, denied) != 0 { return 706 }
    // telemetry SDKs post across origins
    let r6 = t_http_exchange_from(port, "POST", "/api/v1/ingest/airbug", "localhost:9000", "http://localhost:3000", "@@AIRBUG|LOG|s|t|INFO|1|ok", resp, 8192)
    if r6 <= 0 || t_has_substr(resp, r6, "ingested") == 0 { return 707 }

    let handled = await h
    io_close(srv_fd)
    if handled != 6 { return 708 }
    return 0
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
    if t_has_substr(resp, rl, t_qstr("'id':")) == 0 { return 511 }

    let rm = t_http_exchange(port, 0, "/api/v1/metrics", "", resp, 16384)
    if rm <= 0 || t_has_substr(resp, rm, "queue_depth") == 0 || t_has_substr(resp, rm, "charges_total") == 0 { return 509 }

    let handled = await h
    io_close(srv_fd)
    if handled != 7 { return 510 }
    return 0
}

fn test_allure_testops_and_dot_tests() -> int {
    mut st = hub_store_new()
    mut stack = hub_stack_new(0)
    mut srv = hub_server_bind(0, st, stack)
    let srv_fd = hub_server_fd(srv)
    if srv_fd < 0 { return 601 }
    let port = hub_server_port(srv)
    if port <= 0 { return 602 }

    // Prepare isolated .tests dir with a real report file.
    mut base_b = u8_buf(128)
    mut bp = u8_write_str(base_b, 0, "/tmp/rush_hub_tests_")
    bp += u8_write_int(base_b, bp, io_now_ms())
    base_b[bp] = 95; bp += 1
    bp += u8_write_int(base_b, bp, io_serial())
    let base = str_from_u8(base_b, 0, bp)
    io_mkdir(base)
    let rep_js = "{'suite':'orders','passed':1,'failed':1,'skipped':0,'duration_us':450,'jobs':2,'filter':'','finished_ms':999,'tests':[{'name':'with_db/insert','status':'pass','duration_us':120,'message':'','started_ms':990,'epic':'Orders','feature':'Cart','story':'Add','severity':'critical','tags':'smoke,db','owner':'team-core','layer':'api','steps':['begin tx','insert row'],'attachments':[{'key':'sql','value':'INSERT 1'}],'params':[{'key':'env','value':'ci'}],'links':[{'kind':'tms','target':'TC-101'}]},{'name':'with_db/delete','status':'fail','duration_us':330,'message':'boom 404','started_ms':995,'epic':'Orders','feature':'Cart','story':'Del','severity':'blocker','tags':'db','owner':'team-core','layer':'api','steps':['delete row'],'attachments':[],'params':[],'links':[{'kind':'issue','target':'BUG-9'}]}]}"
    let rep_b = t_buf_with_quotes(rep_js)
    mut fp_b = u8_buf(len(base) + 32)
    mut fp = u8_write_str(fp_b, 0, base)
    fp += u8_write_str(fp_b, fp, "/orders.json")
    let fpath = str_from_u8(fp_b, 0, fp)
    let fd = io_open(fpath, 5)
    if fd < 0 { return 603 }
    io_truncate(fd, 0)
    io_write(fd, rep_b, 0, len(rep_js))
    io_close(fd)
    hub_server_set_tests_dir(srv, base)

    let h = spawn hub_server_serve_n(srv, 6, 5000)
    mut resp = u8_buf(98304)

    // 1. Live @@AIRBUG Allure/TestOps stream
    mut live = u8_buf(1024)
    mut lp = 0
    lp = t_append_line(live, lp, "@@AIRBUG|TEST_START|auth|login|Auth|SSO|OAuth|high|smoke")
    lp = t_append_line(live, lp, "@@AIRBUG|STEP|auth|login|open browser")
    lp = t_append_line(live, lp, "@@AIRBUG|ATTACH|auth|login|resp|200 OK")
    lp = t_append_line(live, lp, "@@AIRBUG|TESTOPS|auth|login|owner|team-sec")
    lp = t_append_line(live, lp, "@@AIRBUG|TESTOPS|auth|login|layer|e2e")
    lp = t_append_line(live, lp, "@@AIRBUG|TESTOPS|auth|login|param|browser=safari")
    lp = t_append_line(live, lp, "@@AIRBUG|TESTOPS|auth|login|link|issue:SEC-1")
    lp = t_append_line(live, lp, "@@AIRBUG|TEST_END|auth|login|pass|777|")
    lp = t_append_line(live, lp, "@@AIRBUG|SUITE_END|auth|1|0|0")
    let r1 = t_http_exchange(port, 1, "/api/v1/ingest/airbug", str_from_u8(live, 0, lp), resp, 32768)
    if r1 <= 0 || t_has_substr(resp, r1, "ingested") == 0 { return 604 }

    // 2. Reload .tests/ directory explicitly
    let r2 = t_http_exchange(port, 1, "/api/v1/tests/reload", "", resp, 32768)
    if r2 <= 0 || t_has_substr(resp, r2, "loaded") == 0 { return 605 }

    // 3. Ingest JSON report directly via POST /api/v1/ingest/tests-json
    let r3 = t_http_exchange(port, 1, "/api/v1/ingest/tests-json", str_from_u8(rep_b, 0, len(rep_js)), resp, 32768)
    if r3 <= 0 || t_has_substr(resp, r3, "ingested") == 0 { return 606 }

    // 4. Malformed JSON returns 400 Bad Request
    let r4 = t_http_exchange(port, 1, "/api/v1/ingest/tests-json", "{bad", resp, 32768)
    if r4 <= 0 || t_has_substr(resp, r4, "400 Bad Request") == 0 { return 607 }

    // 5. GET /api/v1/tests exposes Allure steps, attachments, params, links, behaviors, owners, layers, launches
    let r5 = t_http_exchange(port, 0, "/api/v1/tests", "", resp, 32768)
    if r5 <= 0 { return 608 }
    if t_has_substr(resp, r5, "open browser") == 0 || t_has_substr(resp, r5, "team-sec") == 0 { return 609 }
    if t_has_substr(resp, r5, "safari") == 0 || t_has_substr(resp, r5, "SEC-1") == 0 { return 610 }
    if t_has_substr(resp, r5, "with_db/insert") == 0 || t_has_substr(resp, r5, "INSERT 1") == 0 { return 611 }
    if t_has_substr(resp, r5, "TC-101") == 0 || t_has_substr(resp, r5, "BUG-9") == 0 { return 612 }
    if t_has_substr(resp, r5, "launches") == 0 || t_has_substr(resp, r5, "boom 404") == 0 { return 613 }

    // 6. GET / includes Allure + TestOps UI tabs & fits inside 96 KiB
    let r6 = t_http_exchange(port, 0, "/", "", resp, 98304)
    if r6 <= 0 || r6 >= 98304 { return 614 }
    if t_has_substr(resp, r6, "Suites") == 0 || t_has_substr(resp, r6, "Behaviors") == 0 { return 615 }
    if t_has_substr(resp, r6, "Defects") == 0 || t_has_substr(resp, r6, "Timeline") == 0 { return 616 }
    if t_has_substr(resp, r6, "TestOps") == 0 || t_has_substr(resp, r6, "Reload .tests") == 0 { return 617 }
    if t_has_substr(resp, r6, "buildTestTimeline") == 0 || t_has_substr(resp, r6, "By Launch") == 0 || t_has_substr(resp, r6, "Compress gaps") == 0 { return 619 }
    if t_has_substr(resp, r6, "togLog") == 0 || t_has_substr(resp, r6, "log-params") == 0 { return 620 }

    let handled = await h
    io_close(srv_fd)
    io_unlink(fpath)
    io_rmdir(base)
    if handled != 6 { return 618 }
    return 0
}

fn test_hub_https_and_mtls() -> int {
    mut st = hub_store_new()
    mut stack = hub_stack_new(0)
    if hub_store_detail_count(st) != 0 || hub_store_launch_count(st) != 0 { return 714 }
    if hub_stack_start_all(stack, st, 0) != 0 || hub_stack_stop_all(stack) != 0 { return 715 }
    if hub_wait_healthy(stack, st, 0, -1) != 0 { return 716 }
    mut invalid = hub_server_bind_tls(0, "", "", st, stack)
    if hub_server_fd(invalid) >= 0 { hub_server_close(invalid); return 717 }
    if hub_server_serve_forever(invalid) != 0 { return 718 }
    mut srv = hub_server_bind_tls_auto(0, st, stack)
    if hub_server_fd(srv) < 0 || srv.is_tls == 0 { return 701 }
    let port = hub_server_port(srv)
    let cert_pem = hub_server_cert_pem(srv)
    let fp = hub_server_cert_fingerprint(srv)
    if len(cert_pem) < 64 || len(fp) != 64 { hub_server_close(srv); return 702 }

    // Set up CA + client cert for mTLS
    mut ca_seed = u8_buf(32); buf_fill(ca_seed, 17)
    mut cli_seed = u8_buf(32); buf_fill(cli_seed, 29)
    mut cli_pub = u8_buf(32); ed25519_public_key(cli_seed, cli_pub)
    let ca_pem = x509_generate_self_signed_ed25519(ca_seed, "Hub Test CA", "Rush", "", "", 1)
    let cli_pem = x509_generate_signed_ed25519(cli_pub, "hub-client", "Rush", "hub-client", "", 0, ca_seed, "Hub Test CA")
    let cli_key_pem = pkcs8_encode_ed25519_pem(cli_seed)

    let h1 = spawn hub_server_serve_n(srv, 1, 5000)

    // 1. Plain HTTPS client verifies server cert from memory & matches fingerprint
    mut s_cert_b = u8_buf(len(cert_pem) + 4)
    u8_write_str(s_cert_b, 0, cert_pem)
    let cctx = io_tls_make_mem(1, s_cert_b, len(cert_pem), u8_buf(0), 0)
    if cctx <= 0 { return 703 }
    let fd = io_net_dial("127.0.0.1", port, 3000)
    if fd < 0 { io_tls_free(cctx); return 704 }
    let tls = io_tls_start(cctx, fd, "127.0.0.1")
    mut dummy = u8_buf(8)
    if tls <= 0 || io_tls_net(tls, 0, dummy, 0, 0, 3000) != 1 {
        if tls > 0 { io_tls_free(tls) }
        io_close(fd); io_tls_free(cctx); return 705
    }
    mut peer_der = u8_buf(8192)
    let p_n = io_tls_peer_cert(tls, peer_der, 8192)
    let peer_parsed = x509_parse_der(peer_der, 0, p_n)
    if peer_parsed.valid != 1 || x509_pin_matches(peer_parsed.fingerprint_sha256, fp) != 1 {
        io_tls_free(tls); io_close(fd); io_tls_free(cctx); return 706
    }
    mut req = u8_buf(128)
    mut rp = u8_write_str(req, 0, "GET /api/v1/status HTTP/1.1")
    req[rp] = 13; req[rp + 1] = 10; rp += 2
    rp += u8_write_str(req, rp, "Host: 127.0.0.1")
    req[rp] = 13; req[rp + 1] = 10; rp += 2
    rp += u8_write_str(req, rp, "Connection: close")
    req[rp] = 13; req[rp + 1] = 10; rp += 2
    req[rp] = 13; req[rp + 1] = 10; rp += 2
    if io_tls_net(tls, 2, req, 0, rp, 3000) != rp {
        io_tls_free(tls); io_close(fd); io_tls_free(cctx); return 707
    }
    mut resp = u8_buf(8192)
    mut got = 0
    while got < 8192 {
        let nr = io_tls_net(tls, 1, resp, got, 8192 - got, 3000)
        if nr <= 0 { break }
        got += nr
    }
    io_tls_free(tls); io_close(fd)
    let handled1 = await h1
    io_tls_free(cctx)
    if handled1 != 1 || t_has_substr(resp, got, "200 OK") == 0 { return 708 }

    // 2. Enable mTLS client CA on a second HubServer and verify valid client cert succeeds
    mut srv2 = hub_server_bind_tls_auto(0, st, stack)
    if hub_server_fd(srv2) < 0 || srv2.is_tls == 0 { return 708 }
    let port2 = hub_server_port(srv2)
    let cert_pem2 = hub_server_cert_pem(srv2)
    if hub_server_set_client_ca_pem(srv2, ca_pem, 1) != 0 {
        hub_server_close(srv2); return 709
    }
    mut s_cert_b2 = u8_buf(len(cert_pem2) + 4)
    u8_write_str(s_cert_b2, 0, cert_pem2)
    let cctx2 = io_tls_make_mem(1, s_cert_b2, len(cert_pem2), u8_buf(0), 0)
    if cctx2 <= 0 { hub_server_close(srv2); return 709 }
    mut cc_b = u8_buf(len(cli_pem) + 4); u8_write_str(cc_b, 0, cli_pem)
    mut ck_b = u8_buf(len(cli_key_pem) + 4); u8_write_str(ck_b, 0, cli_key_pem)
    if io_tls_set_identity(cctx2, cc_b, len(cli_pem), ck_b, len(cli_key_pem)) != 0 {
        io_tls_free(cctx2); hub_server_close(srv2); return 710
    }
    let h2 = spawn hub_server_serve_n(srv2, 1, 5000)
    let fd2 = io_net_dial("127.0.0.1", port2, 3000)
    let tls2 = io_tls_start(cctx2, fd2, "127.0.0.1")
    if tls2 <= 0 || io_tls_net(tls2, 0, dummy, 0, 0, 3000) != 1 {
        if tls2 > 0 { io_tls_free(tls2) }
        io_close(fd2); io_tls_free(cctx2); return 711
    }
    io_tls_net(tls2, 2, req, 0, rp, 3000)
    got = 0
    while got < 8192 {
        let nr = io_tls_net(tls2, 1, resp, got, 8192 - got, 3000)
        if nr <= 0 { break }
        got += nr
    }
    io_tls_free(tls2); io_close(fd2); io_tls_free(cctx2)
    let handled2 = await h2
    if handled2 != 1 || t_has_substr(resp, got, "200 OK") == 0 { return 712 }
    return 0
}

fn test_stack_toml_manifest() -> int {
    mut tb = u8_buf(2048)
    mut p = 0
    p = t_append_line(tb, p, "[workspace]")
    p = t_append_line(tb, p, "members = ['web', 'api', 'db']")
    p = t_append_line(tb, p, "[hub]")
    p = t_append_line(tb, p, "port = 8791 # custom port")
    p = t_append_line(tb, p, "[services.web]")
    p = t_append_line(tb, p, "command = 'build/web'")
    p = t_append_line(tb, p, "port = 8080")
    p = t_append_line(tb, p, "args = ['--fast']")
    p = t_append_line(tb, p, "depends_on = ['api']")
    p = t_append_line(tb, p, "[services.api]")
    p = t_append_line(tb, p, "project = 'api'")
    p = t_append_line(tb, p, "command = 'build/api'")
    p = t_append_line(tb, p, "port = 3000")
    p = t_append_line(tb, p, "scheme = 'http'")
    p = t_append_line(tb, p, "health = 'http:/health'")
    p = t_append_line(tb, p, "depends_on = ['db']")
    p = t_append_line(tb, p, "[services.api.env]")
    p = t_append_line(tb, p, "DB_PASSWORD = 'secret'")
    p = t_append_line(tb, p, "APP_ENV = 'dev'")
    p = t_append_line(tb, p, "[services.db]")
    p = t_append_line(tb, p, "port = 5432")
    p = t_append_line(tb, p, "scheme = 'tcp'")
    p = t_append_line(tb, p, "health = 'tcp'")

    mut stack = hub_stack_new(8790)
    let added = hub_stack_load_auto(stack, tb, 0, p, "examples/shop")
    if added != 3 { return 801 }
    if hub_stack_port(stack) != 8791 { return 802 }

    mut order = i64_buf(8)
    let on = hub_stack_topo_sort(stack, order)
    if on != 3 { return 803 }
    let db_i = hub_stack_find_str(stack, "db")
    let api_i = hub_stack_find_str(stack, "api")
    let web_i = hub_stack_find_str(stack, "web")
    if db_i < 0 || api_i < 0 || web_i < 0 { return 804 }
    if order[0] != db_i || order[1] != api_i || order[2] != web_i { return 805 }

    mut packed = u8_buf(8192)
    mut argc = i64_buf(2)
    let plen = hub_build_spawn_packed(stack, api_i, packed, 8192, argc)
    if plen <= 0 || argc[0] != 1 { return 806 }
    if t_has_substr(packed, plen, "examples/shop/build/api") == 0 { return 807 }
    if t_has_substr(packed, plen, "DB_PASSWORD=secret") == 0 { return 808 }
    if t_has_substr(packed, plen, "SERVICES__DB__TCP=127.0.0.1:5432") == 0 { return 809 }
    if t_has_substr(packed, plen, "SENTRY_DSN=http://rush@127.0.0.1:8791/1") == 0 { return 810 }
    if t_has_substr(packed, plen, "SENTRY_ENVIRONMENT=local") == 0 { return 811 }
    return 0
}

fn t_fire_hub_sentry(c: SentryClient, sc: SentryScope, tid: str, sid: str) -> int {
    return sentry_capture_exception(c, sc, "SqlError", "deadlock detected", "error", tid, sid)
}

fn t_qstr(s: str) -> str {
    let b = t_buf_with_quotes(s)
    return io_string(b, 0, len(s))
}

fn test_sentry_end_to_end() -> int {
    mut st = hub_store_new()
    mut stack = hub_stack_new(0)
    mut srv = hub_server_bind(0, st, stack)
    if hub_server_fd(srv) < 0 { return 901 }
    let port = hub_server_port(srv)

    // Serve up to 20 requests across direct HTTP + live SentryClient tests
    let h = spawn hub_server_serve_n(srv, 20, 5000)

    mut resp = u8_buf(98304)

    // 1. Verify dashboard HTML exposes Errors (Sentry) tab & API
    let r_html = t_http_exchange(port, 0, "/", "", resp, 98304)
    if r_html <= 0 || t_has_substr(resp, r_html, "Errors (Sentry)") == 0 ||
       t_has_substr(resp, r_html, "/api/v1/issues") == 0 { return 902 }

    // 2. GET /api/v1/sentry/dsn
    let r_dsn = t_http_exchange(port, 0, "/api/v1/sentry/dsn", "", resp, 65536)
    if r_dsn <= 0 || t_has_substr(resp, r_dsn, "http://rush@127.0.0.1:") == 0 ||
       t_has_substr(resp, r_dsn, "/api/1/envelope/") == 0 { return 903 }

    // 3. POST /api/1/store/ twice with same error -> grouped into 1 issue (count == 2)
    let ev1 = t_qstr("{'event_id':'aaaa1111bbbb2222cccc3333dddd4444','level':'error','release':'1.0.0','environment':'prod','exception':{'values':[{'type':'KeyError','value':'missing user_id','stacktrace':{'frames':[{'function':'handle_req','lineno':42,'in_app':true}]}}]},'breadcrumbs':[{'category':'http','message':'GET /me','level':'info'}],'tags':{'region':'us-east'},'user':{'id':'u1','email':'dev@example.com'}}")
    let rs1 = t_http_exchange(port, 1, "/api/1/store/", ev1, resp, 65536)
    if rs1 <= 0 || t_has_substr(resp, rs1, "200 OK") == 0 ||
       t_has_substr(resp, rs1, "aaaa1111bbbb2222cccc3333dddd4444") == 0 { return 904 }
    let rs2 = t_http_exchange(port, 1, "/api/1/store/", ev1, resp, 65536)
    if rs2 <= 0 || t_has_substr(resp, rs2, "200 OK") == 0 { return 905 }

    // 4. GET /api/v1/issues & detail
    let ri1 = t_http_exchange(port, 0, "/api/v1/issues", "", resp, 65536)
    if ri1 <= 0 || t_has_substr(resp, ri1, "KeyError") == 0 ||
       t_has_substr(resp, ri1, t_qstr("'count':2")) == 0 ||
       t_has_substr(resp, ri1, t_qstr("'total':1")) == 0 { return 906 }
    let rd1 = t_http_exchange(port, 0, "/api/v1/issues/detail?id=1", "", resp, 65536)
    if rd1 <= 0 || t_has_substr(resp, rd1, "handle_req") == 0 ||
       t_has_substr(resp, rd1, "GET /me") == 0 ||
       t_has_substr(resp, rd1, "us-east") == 0 ||
       t_has_substr(resp, rd1, "dev@example.com") == 0 { return 907 }

    // 5. Resolve issue #1, then re-send matching event -> auto-reopened with regressed:true!
    let r_res = t_http_exchange(port, 1, "/api/v1/issues/status?id=1&status=resolved", "", resp, 65536)
    if r_res <= 0 || t_has_substr(resp, r_res, "200 OK") == 0 { return 908 }
    let ri_res = t_http_exchange(port, 0, "/api/v1/issues", "", resp, 65536)
    if ri_res <= 0 || t_has_substr(resp, ri_res, t_qstr("'resolved':1")) == 0 { return 909 }
    let _rs3 = t_http_exchange(port, 1, "/api/1/store/", ev1, resp, 65536)
    let ri_reg = t_http_exchange(port, 0, "/api/v1/issues", "", resp, 65536)
    if ri_reg <= 0 || t_has_substr(resp, ri_reg, t_qstr("'unresolved':1")) == 0 ||
       t_has_substr(resp, ri_reg, t_qstr("'regressed':true")) == 0 ||
       t_has_substr(resp, ri_reg, t_qstr("'count':3")) == 0 { return 910 }

    // 6. POST /api/1/envelope/ directly (session + transaction)
    mut envb = u8_buf(2048)
    mut ep = 0
    ep = t_append_line(envb, ep, t_qstr("{'event_id':'eeeeeeee111122223333444455556666'}"))
    ep = t_append_line(envb, ep, t_qstr("{'type':'session'}"))
    ep = t_append_line(envb, ep, t_qstr("{'status':'crashed','errors':1}"))
    ep = t_append_line(envb, ep, t_qstr("{'type':'transaction'}"))
    ep = t_append_line(envb, ep, t_qstr("{'transaction':'GET /orders','contexts':{'trace':{'trace_id':'t111','span_id':'s111'}}}"))
    let env_str = io_string(envb, 0, ep)
    let re = t_http_exchange(port, 1, "/api/1/envelope/", env_str, resp, 65536)
    if re <= 0 || t_has_substr(resp, re, "eeeeeeee111122223333444455556666") == 0 { return 911 }

    // 7. Live non-blocking SentryClient -> HubServer (exception + session + async OTLP error log + span)
    mut db = u8_buf(128)
    mut dp = u8_write_str(db, 0, "http://rush@127.0.0.1:")
    dp += u8_write_int(db, dp, port)
    dp += u8_write_str(db, dp, "/1")
    let cl = sentry_init(io_string(db, 0, dp), "orders", "2.0.0", "staging", 16, 10)
    mut sc = sentry_scope_new("2.0.0", "staging")
    sentry_scope_set_user(sc, "u99", "sre@example.com", "sre")
    sentry_scope_set_tag(sc, "pod", "ord-1")
    sentry_scope_add_breadcrumb(sc, "sql", "BEGIN TX", "info")
    let tid = otel_new_trace_id()
    let sid = otel_new_span_id()
    let sp = otel_span_from_traceparent(otel_format_traceparent(tid, sid, 1), "db.tx", otel_span_kind_client())
    t_fire_hub_sentry(cl, sc, tid, sid)
    sentry_send_session(cl, "ok", 0)
    otel_async_log_error(cl, log_level_error(), "tx rolled back", tid, sid)
    otel_async_span_error(cl, sp, "SqlError", "deadlock")
    if sentry_flush(cl, 3000) != 1 { return 912 }
    sentry_close(cl)

    // 8. Query issues, events, logs, traces, status
    let ri_f = t_http_exchange(port, 0, "/api/v1/issues", "", resp, 65536)
    if ri_f <= 0 || t_has_substr(resp, ri_f, "SqlError") == 0 ||
       t_has_substr(resp, ri_f, "deadlock") == 0 ||
       t_has_substr(resp, ri_f, t_qstr("'sessions_crashed':1")) == 0 ||
       t_has_substr(resp, ri_f, t_qstr("'sessions_ok':1")) == 0 { return 913 }
    let r_ev = t_http_exchange(port, 0, "/api/v1/events", "", resp, 65536)
    if r_ev <= 0 || t_has_substr(resp, r_ev, tid) == 0 { return 914 }
    let r_lg = t_http_exchange(port, 0, "/api/v1/logs", "", resp, 65536)
    if r_lg <= 0 || t_has_substr(resp, r_lg, "tx rolled back") == 0 ||
       t_has_substr(resp, r_lg, "stacktrace") == 0 { return 915 }
    let r_tr = t_http_exchange(port, 0, "/api/v1/traces", "", resp, 65536)
    if r_tr <= 0 || t_has_substr(resp, r_tr, "GET /orders") == 0 ||
       t_has_substr(resp, r_tr, "db.tx") == 0 ||
       t_has_substr(resp, r_tr, "stacktrace") == 0 { return 916 }
    let _st = t_http_exchange(port, 0, "/api/v1/status", "", resp, 65536)
    if t_has_substr(resp, _st, "issues_unresolved") == 0 { return 917 }

    let handled = await h
    if handled < 14 { return 918 }
    return 0
}

// A text larger than the whole arena is stored as empty, with the length
// saying so, and the rest of the record stays readable.
fn test_store_text_larger_than_the_arena() -> int {
    let huge = 2097152 + 1
    mut st = hub_store_new()
    mut b = u8_buf(huge)
    buf_fill(b, 120)
    mut args = i64_buf(10)
    args[1] = 5
    args[7] = huge
    if hub_store_add_log(st, b, args) != 1 { return 2901 }
    if st.logs[1] != 5 || st.logs[6] != 0 || st.logs[7] != 0 { return 2902 }
    mut w = jw_new(4096, 8)
    if hub_write_logs_json(st, w) != 0 || jw_err(w) != 0 { return 2903 }
    if jw_len(w) > 1024 || t_has_substr(w.buf, jw_len(w), "xxxxx") == 0 { return 2904 }
    return 0
}

fn run_all_tests() -> int {
    mut rc = test_ingest_and_store()
    if rc != 0 { return rc }
    rc = test_otlp_sentry_scratch_bounds()
    if rc != 0 { return rc }
    rc = test_stack_manifest_and_discovery()
    if rc != 0 { return rc }
    rc = test_stack_toml_manifest()
    if rc != 0 { return rc }
    rc = test_process_spawn_and_live_ingest()
    if rc != 0 { return rc }
    rc = test_store_text_larger_than_the_arena()
    if rc != 0 { return rc }
    rc = test_request_origin_guard()
    if rc != 0 { return rc }
    rc = test_http_server_and_healthcheck()
    if rc != 0 { return rc }
    rc = test_otlp_http_ingest()
    if rc != 0 { return rc }
    rc = test_allure_testops_and_dot_tests()
    if rc != 0 { return rc }
    rc = test_hub_https_and_mtls()
    if rc != 0 { return rc }
    rc = test_sentry_end_to_end()
    if rc != 0 { return rc }
    return 0
}

run_all_tests()
