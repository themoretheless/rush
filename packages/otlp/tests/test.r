// Test suite for `otlp` package. Returns 0 on success.

fn t_eq(buf: u8_buf, off: int, n: int, lit: str) -> int {
    if n != len(lit) { return 0 }
    if n == 0 { return 1 }
    return u8_eq(buf, off, n, lit)
}

fn t_eq_str(a: str, b: str) -> int {
    let n = len(a)
    if n != len(b) { return 0 }
    if n == 0 { return 1 }
    mut ba = u8_buf(n + 2)
    u8_write_str(ba, 0, a)
    return u8_eq(ba, 0, n, b)
}

fn test_traceparent() -> int {
    let tid = otel_new_trace_id()
    let sid = otel_new_span_id()
    if len(tid) != 32 { return 101 }
    if len(sid) != 16 { return 102 }
    let tp = otel_format_traceparent(tid, sid, 1)
    if len(tp) != 55 { return 103 }
    let ctx = otel_parse_traceparent(tp)
    if ctx.valid != 1 { return 104 }
    if t_eq_str(ctx.trace_id, tid) == 0 { return 105 }
    if t_eq_str(ctx.span_id, sid) == 0 { return 106 }
    if ctx.flags != 1 { return 107 }

    let bad1 = otel_parse_traceparent("00-00000000000000000000000000000000-0123456789abcdef-01")
    if bad1.valid != 0 { return 108 }
    let bad2 = otel_parse_traceparent("01-0123456789abcdef0123456789abcdef-0123456789abcdef-01")
    if bad2.valid != 0 { return 109 }
    let bad3 = otel_parse_traceparent("not-a-traceparent")
    if bad3.valid != 0 { return 110 }
    return 0
}

fn test_traces_roundtrip() -> int {
    mut tr = otel_tracer_new("checkout")
    mut root = otel_span_start("POST /pay", otel_span_kind_server())
    otel_span_attr_str(root, "http.method", "POST")
    otel_span_attr_int(root, "http.status_code", 200)
    mut child = otel_span_child(root, "db.charge", otel_span_kind_client())
    let tp = otel_span_traceparent(child)
    mut remote = otel_span_from_traceparent(tp, "fraud.check", otel_span_kind_server())
    otel_span_end(tr, remote, otel_status_error(), "timeout")
    otel_span_end(tr, child, otel_status_ok(), "")
    otel_span_end(tr, root, otel_status_ok(), "")
    if otel_tracer_count(tr) != 3 { return 201 }

    mut jw = jw_new(65536, 32)
    if otel_encode_traces_json(tr, jw) != 0 { return 202 }

    mut dec = otlp_decoded_spans_new(16)
    let n = otlp_decode_traces(jw.buf, 0, jw_len(jw), dec)
    if n != 3 || dec.meta[4] != 0 { return 203 }

    // Span 0: remote (status ERR=2, parent=child.span_id)
    let b0 = 0
    if t_eq(dec.text, dec.items[b0 + 0], dec.items[b0 + 1], "checkout") == 0 { return 204 }
    if t_eq(dec.text, dec.items[b0 + 2], dec.items[b0 + 3], "rush-otlp") == 0 { return 205 }
    if t_eq(dec.text, dec.items[b0 + 4], dec.items[b0 + 5], root.trace_id) == 0 { return 206 }
    if t_eq(dec.text, dec.items[b0 + 8], dec.items[b0 + 9], child.span_id) == 0 { return 207 }
    if t_eq(dec.text, dec.items[b0 + 10], dec.items[b0 + 11], "fraud.check") == 0 { return 208 }
    if dec.items[b0 + 14] != 2 { return 209 }
    if dec.items[b0 + 13] <= dec.items[b0 + 12] { return 210 }

    // Span 2: root (no parent, status OK=1)
    let b2 = 2 * 16
    if dec.items[b2 + 9] != 0 { return 211 }
    if dec.items[b2 + 14] != 1 { return 212 }
    if t_eq(dec.text, dec.items[b2 + 10], dec.items[b2 + 11], "POST /pay") == 0 { return 213 }
    otel_tracer_clear(tr)
    if otel_tracer_count(tr) != 0 { return 219 }
    return 0
}

fn test_logs_roundtrip() -> int {
    mut lb = otel_log_batch_new("orders")
    let tid = otel_new_trace_id()
    let sid = otel_new_span_id()
    otel_log_record(lb, log_level_info(), "started")
    otel_log_record_traced(lb, log_level_error(), "payment failed", tid, sid)
    if otel_log_batch_count(lb) != 2 { return 301 }

    mut jw = jw_new(65536, 32)
    if otel_encode_logs_json(lb, jw) != 0 { return 302 }

    mut dec = otlp_decoded_logs_new(16)
    let n = otlp_decode_logs(jw.buf, 0, jw_len(jw), dec)
    if n != 2 || dec.meta[4] != 0 { return 303 }

    if t_eq(dec.text, dec.items[0], dec.items[1], "orders") == 0 { return 304 }
    if t_eq(dec.text, dec.items[4], dec.items[5], "INFO") == 0 { return 305 }
    if t_eq(dec.text, dec.items[6], dec.items[7], "started") == 0 { return 306 }

    let b1 = 12
    if t_eq(dec.text, dec.items[b1 + 4], dec.items[b1 + 5], "ERROR") == 0 { return 307 }
    if t_eq(dec.text, dec.items[b1 + 6], dec.items[b1 + 7], "payment failed") == 0 { return 308 }
    if dec.items[b1 + 9] != 17 { return 309 }
    if t_eq(dec.text, dec.items[b1 + 10], dec.items[b1 + 11], tid) == 0 { return 310 }
    otel_log_batch_clear(lb)
    if otel_log_batch_count(lb) != 0 { return 319 }
    return 0
}

fn test_metrics_roundtrip() -> int {
    mut m = otel_meter_new("gateway")
    otel_gauge_set(m, "cpu_usage", "%", 42.5)
    otel_counter_add(m, "http_requests", "1", 7.0)
    if otel_meter_count(m) != 2 { return 401 }

    mut jw = jw_new(65536, 32)
    if otel_encode_metrics_json(m, jw) != 0 { return 402 }

    mut dec = otlp_decoded_metrics_new(16)
    let n = otlp_decode_metrics(jw.buf, 0, jw_len(jw), dec)
    if n != 2 || dec.meta[4] != 0 { return 403 }

    if t_eq(dec.text, dec.items[0], dec.items[1], "gateway") == 0 { return 404 }
    if t_eq(dec.text, dec.items[2], dec.items[3], "cpu_usage") == 0 { return 405 }
    if t_eq(dec.text, dec.items[4], dec.items[5], "%") == 0 { return 406 }
    if dec.items[7] != 1 { return 407 }
    if dec.vals[0] < 42.4 || dec.vals[0] > 42.6 { return 408 }

    let b1 = 8
    if t_eq(dec.text, dec.items[b1 + 2], dec.items[b1 + 3], "http_requests") == 0 { return 409 }
    if dec.items[b1 + 7] != 2 { return 410 }
    if dec.vals[1] < 6.9 || dec.vals[1] > 7.1 { return 411 }
    otel_meter_clear(m)
    if otel_meter_count(m) != 0 { return 419 }
    return 0
}

fn test_endpoint_and_errors() -> int {
    let configured = otel_endpoint_from_env()
    let primary = io_env("OTEL_EXPORTER_OTLP_ENDPOINT")
    let fallback = io_env("RUSH_HUB_URL")
    let expected = otel_parse_endpoint(if len(primary) > 0 { primary } else { fallback })
    if configured.valid != expected.valid || configured.port != expected.port { return 510 }
    if configured.host != expected.host || configured.base_path != expected.base_path { return 511 }

    let ep1 = otel_parse_endpoint("http://127.0.0.1:4318")
    if ep1.valid != 1 || ep1.port != 4318 || t_eq_str(ep1.host, "127.0.0.1") == 0 || len(ep1.base_path) != 0 { return 501 }

    let ep2 = otel_parse_endpoint("http://localhost:8790/otlp/")
    if ep2.valid != 1 || ep2.port != 8790 || t_eq_str(ep2.host, "localhost") == 0 || t_eq_str(ep2.base_path, "/otlp") == 0 { return 502 }

    let ep3 = otel_parse_endpoint("http://collector")
    if ep3.valid != 1 || ep3.port != 4318 { return 503 }

    let bad = otel_parse_endpoint("https://collector:4318")
    if bad.valid != 0 { return 504 }

    mut bad_json = u8_buf(16)
    let bl = u8_write_str(bad_json, 0, "{not json")
    mut ds = otlp_decoded_spans_new(4)
    if otlp_decode_traces(bad_json, 0, bl, ds) >= 0 || ds.meta[4] != 1 { return 505 }
    mut dl = otlp_decoded_logs_new(4)
    if otlp_decode_logs(bad_json, 0, bl, dl) >= 0 || dl.meta[4] != 1 { return 506 }
    mut dm = otlp_decoded_metrics_new(4)
    if otlp_decode_metrics(bad_json, 0, bl, dm) >= 0 || dm.meta[4] != 1 { return 507 }
    return 0
}

fn t_has(hay: u8_buf, n: int, needle: str) -> int {
    if n < len(needle) { return 0 }
    if u8_find(hay, 0, n, needle) >= 0 { return 1 }
    return 0
}

fn t_rec_err_span(mut sp: OtelSpan) -> int {
    return otel_span_record_error(sp, "DbError", "connection reset")
}

fn test_stacktrace_encode_decode() -> int {
    mut tr = otel_tracer_new("billing")
    mut sp = otel_span_start("charge", otel_span_kind_server())
    if t_rec_err_span(sp) != 1 { return 601 }
    otel_span_end(tr, sp, otel_status_error(), "connection reset")
    mut jw = jw_new(65536, 32)
    if otel_encode_traces_json(tr, jw) != 0 { return 602 }
    mut ds = otlp_decoded_spans_new(8)
    if otlp_decode_traces(jw.buf, 0, jw_len(jw), ds) != 1 { return 603 }
    if t_eq(ds.text, ds.extras[0], ds.extras[1], "connection reset") == 0 { return 604 }
    if ds.extras[3] <= 0 { return 605 }
    if t_has(ds.text, ds.extras[2] + ds.extras[3], "t_rec_err_span") == 0 &&
       t_has(ds.text, ds.extras[2] + ds.extras[3], "0x") == 0 { return 606 }

    mut lb = otel_log_batch_new("billing")
    otel_log_record_error(lb, log_level_error(), "charge failed", sp.trace_id, sp.span_id, "  at charge (line 10)")
    if otel_encode_logs_json(lb, jw) != 0 { return 607 }
    mut dl = otlp_decoded_logs_new(8)
    if otlp_decode_logs(jw.buf, 0, jw_len(jw), dl) != 1 { return 608 }
    if t_eq(dl.text, dl.extras[0], dl.extras[1], sp.span_id) == 0 { return 609 }
    if t_eq(dl.text, dl.extras[2], dl.extras[3], "  at charge (line 10)") == 0 { return 610 }
    return 0
}

struct MockSentrySrv {
    srv: int,
    reqs: atomic_i64,
    ok_env: atomic_i64,
    ok_sess: atomic_i64,
    ok_log: atomic_i64,
    ok_span: atomic_i64,
    done: atomic_i64,
}

fn mock_sentry_serve(ms: MockSentrySrv) -> int {
    mut buf = u8_buf(32768)
    mut resp = u8_buf(128)
    mut rp = u8_write_str(resp, 0, "HTTP/1.1 200 OK")
    resp[rp] = 13; resp[rp + 1] = 10; rp += 2
    rp += u8_write_str(resp, rp, "Content-Length: 10")
    resp[rp] = 13; resp[rp + 1] = 10; rp += 2
    rp += u8_write_str(resp, rp, "Connection: close")
    resp[rp] = 13; resp[rp + 1] = 10; rp += 2
    resp[rp] = 13; resp[rp + 1] = 10; rp += 2
    resp[rp] = 123; resp[rp + 1] = 34; resp[rp + 2] = 105; resp[rp + 3] = 100
    resp[rp + 4] = 34; resp[rp + 5] = 58; resp[rp + 6] = 34; resp[rp + 7] = 49
    resp[rp + 8] = 34; resp[rp + 9] = 125; rp += 10

    mut handled = 0
    while handled < 4 {
        let c = io_net_accept(ms.srv, 3000)
        if c < 0 { break }
        mut tot = 0
        mut idle = 0
        while tot < 32000 && idle < 200 {
            let nr = io_net_read(c, buf, tot, 32000 - tot, 50)
            if nr <= 0 {
                if tot > 0 { break }
                idle += 1
            } else {
                tot += nr
                if u8_find(buf, 0, tot, "exception") >= 0 || u8_find(buf, 0, tot, "session") >= 0 ||
                   u8_find(buf, 0, tot, "resourceLogs") >= 0 || u8_find(buf, 0, tot, "resourceSpans") >= 0 {
                    break
                }
            }
        }
        ms.reqs.add(1)
        if t_has(buf, tot, "POST /api/7/envelope/") != 0 &&
           t_has(buf, tot, "application/x-sentry-envelope") != 0 &&
           t_has(buf, tot, "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=pub123") != 0 {
            if t_has(buf, tot, "stacktrace") != 0 && t_has(buf, tot, "breadcrumbs") != 0 &&
               t_has(buf, tot, "orders-api") == 0 && t_has(buf, tot, "alice@example.com") != 0 &&
               t_has(buf, tot, "region") != 0 {
                ms.ok_env.add(1)
            } else if t_has(buf, tot, "session") != 0 {
                ms.ok_sess.add(1)
            }
        } else if t_has(buf, tot, "POST /v1/logs") != 0 && t_has(buf, tot, "exception.stacktrace") != 0 {
            ms.ok_log.add(1)
        } else if t_has(buf, tot, "POST /v1/traces") != 0 && t_has(buf, tot, "exception.stacktrace") != 0 {
            ms.ok_span.add(1)
        }
        io_net_write(c, resp, 0, rp, 1000)
        io_close(c)
        handled += 1
    }
    ms.done.store(1)
    return 0
}

fn t_fire_sentry(c: SentryClient, sc: SentryScope, tid: str, sid: str) -> int {
    return sentry_capture_exception(c, sc, "TimeoutError", "db timed out", "error", tid, sid)
}

fn test_sentry_dsn_and_async_client() -> int {
    let d1 = sentry_parse_dsn("http://pub123@127.0.0.1:8790/7")
    if d1.valid != 1 || d1.port != 8790 || t_eq_str(d1.public_key, "pub123") == 0 ||
       t_eq_str(d1.host, "127.0.0.1") == 0 || t_eq_str(d1.project_id, "7") == 0 { return 701 }
    let d2 = sentry_parse_dsn("https://abc:sec@sentry.local/42/")
    if d2.valid != 1 || d2.port != 443 || t_eq_str(d2.public_key, "abc") == 0 ||
       t_eq_str(d2.project_id, "42") == 0 { return 702 }
    let bad = sentry_parse_dsn("ftp://x@y/1")
    if bad.valid != 0 { return 703 }

    let srv = io_listen("127.0.0.1", 0, 8)
    if srv < 0 { return 704 }
    let port = io_socket(srv, 1)
    let reqs = atomic_i64(0)
    let ok_env = atomic_i64(0)
    let ok_sess = atomic_i64(0)
    let ok_log = atomic_i64(0)
    let ok_span = atomic_i64(0)
    let done = atomic_i64(0)
    spawn mock_sentry_serve(MockSentrySrv {
        srv: srv, reqs: reqs, ok_env: ok_env, ok_sess: ok_sess, ok_log: ok_log, ok_span: ok_span, done: done
    })

    mut db = u8_buf(128)
    mut dp = u8_write_str(db, 0, "http://pub123@127.0.0.1:")
    dp += u8_write_int(db, dp, port)
    dp += u8_write_str(db, dp, "/7")
    let dsn = io_string(db, 0, dp)

    let cl = sentry_init(dsn, "checkout", "v1.2.3", "prod", 16, 10)
    mut sc = sentry_scope_new("v1.2.3", "prod")
    sentry_scope_set_user(sc, "u-42", "alice@example.com", "alice")
    sentry_scope_set_tag(sc, "region", "eu-west")
    if sentry_scope_set_server(sc, "local") != 1 || sc.server_name != "local" { return 716 }
    sentry_scope_set_extra(sc, "attempt", "3")
    sentry_scope_add_breadcrumb(sc, "http", "POST /pay", "info")

    let tid = otel_new_trace_id()
    let sid = otel_new_span_id()
    let sp = otel_span_from_traceparent(otel_format_traceparent(tid, sid, 1), "db.query", otel_span_kind_client())
    if t_fire_sentry(cl, sc, tid, sid) != 1 { return 705 }
    if sentry_send_session(cl, "ok", 0) != 1 { return 706 }
    if otel_async_log_error(cl, log_level_error(), "db err", tid, sid) != 1 { return 707 }
    if otel_async_span_error(cl, sp, "DbError", "reset") != 1 { return 708 }
    if sentry_flush(cl, 3000) != 1 { return 709 }
    let _cl = sentry_close(cl)
    // A closed client refuses new envelopes without contacting the receiver.
    if sentry_capture_fingerprint(cl, sc, "DbError", "reset", "db", tid, sid) != 0 { return 717 }
    if sentry_capture_message(cl, sc, "closed", "warning", tid, sid) != 0 { return 718 }
    if sentry_failed_count(cl) != 0 { return 719 }

    mut w = 0
    while done.load() == 0 && w < 3000 { io_sleep(1); w += 1 }
    io_close(srv)
    if sentry_sent_count(cl) != 4 { return 710 }
    if sentry_dropped_count(cl) != 0 { return 711 }
    if ok_env.load() != 1 { return 712 }
    if ok_sess.load() != 1 { return 713 }
    if ok_log.load() != 1 { return 714 }
    if ok_span.load() != 1 { return 715 }
    return 0
}

fn test_log_template_otlp_roundtrip() -> int {
    mut lb = otel_log_batch_new("orders")
    mut e = log_tpl(log_level_info(), "Order {order_id} for {item} x{qty} (ok={ok})")
    log_field_int(e, "order_id", 1042)
    log_field_str(e, "item", "pizza")
    log_field_int(e, "qty", 2)
    log_field_f64(e, "latency_ms", 12.5)
    log_field_bool(e, "ok", 1)
    let tid = otel_new_trace_id()
    let sid = otel_new_span_id()
    if otel_log_record_entry(lb, e, tid, sid) != 1 { return 801 }

    mut jw = jw_new(65536, 32)
    if otel_encode_logs_json(lb, jw) != 0 { return 802 }
    mut dl = otlp_decoded_logs_new(8)
    if otlp_decode_logs(jw.buf, 0, jw_len(jw), dl) != 1 { return 803 }
    if t_eq(dl.text, dl.items[6], dl.items[7], "Order 1042 for pizza x2 (ok=true)") == 0 { return 804 }
    if t_eq(dl.text, dl.extras[4], dl.extras[5], "Order {order_id} for {item} x{qty} (ok={ok})") == 0 { return 805 }
    if dl.extras[7] <= 0 { return 806 }
    if t_has(dl.text, dl.extras[6] + dl.extras[7], "pizza") == 0 { return 807 }
    if t_has(dl.text, dl.extras[6] + dl.extras[7], "1042") == 0 { return 808 }
    if t_has(dl.text, dl.extras[6] + dl.extras[7], "latency_ms") == 0 { return 809 }
    return 0
}

// Attributes longer than the first buffers arrive whole
fn test_long_log_attributes() -> int {
    let head = "{'resourceLogs':[{'scopeLogs':[{'logRecords':[{'body':{'stringValue':'m'},'attributes':[{'key':'"
    let mid = "','value':{'stringValue':'"
    let tail = "'}},{'key':'after','value':{'intValue':'7'}}]}]}]}]}"
    mut b = u8_buf(8192)
    mut p = u8_write_str(b, 0, head)
    for i in 0..513 { b[p] = 107; p += 1 }
    p += u8_write_str(b, p, mid)
    for i in 0..3000 { b[p] = 118; p += 1 }
    p += u8_write_str(b, p, tail)
    for i in 0..p { if b[i] == 39 { b[i] = 34 } }
    mut dl = otlp_decoded_logs_new(4)
    if otlp_decode_logs(b, 0, p, dl) != 1 { return 821 }
    // The object, two quoted names, a quoted text and a number
    if dl.extras[7] != 2 + 513 + 3 + 3002 + 1 + 9 { return 822 }
    if t_has(dl.text, dl.extras[6] + dl.extras[7], "after") == 0 { return 823 }
    return 0
}

fn run_all() -> int {
    mut rc = test_traceparent()
    if rc != 0 { return rc }
    rc = test_traces_roundtrip()
    if rc != 0 { return rc }
    rc = test_logs_roundtrip()
    if rc != 0 { return rc }
    rc = test_metrics_roundtrip()
    if rc != 0 { return rc }
    rc = test_endpoint_and_errors()
    if rc != 0 { return rc }
    rc = test_stacktrace_encode_decode()
    if rc != 0 { return rc }
    rc = test_sentry_dsn_and_async_client()
    if rc != 0 { return rc }
    rc = test_log_template_otlp_roundtrip()
    if rc != 0 { return rc }
    rc = test_long_log_attributes()
    if rc != 0 { return rc }
    // The numbers of trace.proto, and the two shapes metrics.r writes
    if otel_span_kind_internal() != 1 || otel_span_kind_server() != 2 || otel_span_kind_client() != 3 { return 1901 }
    if otel_span_kind_producer() != 4 || otel_span_kind_consumer() != 5 { return 1902 }
    if otel_status_unset() != 0 || otel_status_ok() != 1 || otel_status_error() != 2 { return 1903 }
    if otel_metric_gauge() == otel_metric_sum() { return 1904 }
    return 0
}

run_all()
