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
    return 0
}

fn test_endpoint_and_errors() -> int {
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
    return 0
}

run_all()
