// Shop Inventory Service (port 18101)
// Exposes GET /health and GET /reserve?item=<name>&qty=<int>
// Propagates W3C traceparent and exports OTLP/HTTP JSON traces, logs, and metrics to Rush Hub.

fn inv_eq_str(a: str, b: str) -> int {
    let n = len(a)
    if n != len(b) { return 0 }
    if n == 0 { return 1 }
    mut buf = u8_buf(n + 2)
    u8_write_str(buf, 0, a)
    return u8_eq(buf, 0, n, b)
}

fn inv_parse_i64(buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return 0 }
    mut i = 0
    mut neg = 0
    if buf[off] == 45 {
        neg = 1
        i = 1
    }
    mut acc = 0
    mut digits = 0
    while i < n {
        let ch = buf[off + i]
        if ch < 48 || ch > 57 { break }
        acc = acc * 10 + (ch - 48)
        digits += 1
        i += 1
    }
    if digits == 0 { return 0 }
    if neg != 0 { return 0 - acc }
    return acc
}

fn inv_parse_port(default_port: int) -> int {
    let ev = io_env("PORT")
    if len(ev) > 0 {
        mut b = u8_buf(len(ev) + 2)
        let w = u8_write_str(b, 0, ev)
        let p = inv_parse_i64(b, 0, w)
        if p > 0 && p < 65536 { return p }
    }
    if io_argc() >= 1 {
        let a0 = io_arg(0)
        if len(a0) > 0 {
            mut b = u8_buf(len(a0) + 2)
            let w = u8_write_str(b, 0, a0)
            let p = inv_parse_i64(b, 0, w)
            if p > 0 && p < 65536 { return p }
        }
    }
    return default_port
}

fn inv_lower(ch: int) -> int {
    if ch >= 65 && ch <= 90 { return ch + 32 }
    return ch
}

fn inv_header_eq_ci(buf: u8_buf, off: int, lit: str) -> int {
    let nl = len(lit)
    mut lb = u8_buf(nl + 2)
    u8_write_str(lb, 0, lit)
    mut i = 0
    while i < nl {
        if inv_lower(buf[off + i]) != inv_lower(lb[i]) { return 0 }
        i += 1
    }
    return 1
}

fn inv_extract_traceparent(req: u8_buf, req_len: int) -> str {
    mut i = 0
    while i < req_len {
        mut line_end = i
        while line_end < req_len && req[line_end] != 10 {
            line_end += 1
        }
        mut end_trim = line_end
        if end_trim > i && req[end_trim - 1] == 13 { end_trim -= 1 }
        if end_trim - i > 12 && inv_header_eq_ci(req, i, "traceparent:") != 0 {
            mut vs = i + 12
            while vs < end_trim && (req[vs] == 32 || req[vs] == 9) { vs += 1 }
            mut ve = end_trim
            while ve > vs && (req[ve - 1] == 32 || req[ve - 1] == 9) { ve -= 1 }
            if ve > vs { return io_string(req, vs, ve - vs) }
        }
        i = line_end + 1
    }
    return ""
}

fn inv_extract_target(req: u8_buf, req_len: int) -> str {
    mut sp1 = -1
    mut i = 0
    while i < req_len && req[i] != 10 {
        if req[i] == 32 {
            sp1 = i
            break
        }
        i += 1
    }
    if sp1 < 0 { return "/" }
    let ts = sp1 + 1
    mut te = ts
    while te < req_len && req[te] != 32 && req[te] != 13 && req[te] != 10 {
        te += 1
    }
    if te <= ts { return "/" }
    return io_string(req, ts, te - ts)
}

fn inv_query_param(target: str, key: str) -> str {
    let tl = len(target)
    let kl = len(key)
    if tl == 0 || kl == 0 { return "" }
    mut tb = u8_buf(tl + 2)
    u8_write_str(tb, 0, target)
    mut q = -1
    mut i = 0
    while i < tl {
        if tb[i] == 63 { q = i + 1; break }
        i += 1
    }
    if q < 0 { return "" }
    mut p = q
    while p < tl {
        mut amp = p
        while amp < tl && tb[amp] != 38 { amp += 1 }
        if amp - p > kl && tb[p + kl] == 61 && u8_eq(tb, p, kl, key) != 0 {
            let vs = p + kl + 1
            if amp > vs { return io_string(tb, vs, amp - vs) }
            return ""
        }
        p = amp + 1
    }
    return ""
}

fn inv_path_starts(target: str, prefix: str) -> int {
    let tl = len(target)
    let pl = len(prefix)
    if tl < pl { return 0 }
    mut tb = u8_buf(tl + 2)
    u8_write_str(tb, 0, target)
    if u8_eq(tb, 0, pl, prefix) == 0 { return 0 }
    if tl == pl { return 1 }
    let next = tb[pl]
    if next == 63 || next == 47 { return 1 }
    return 0
}

fn inv_write_all(fd: int, buf: u8_buf, total: int, timeout_ms: int) -> int {
    mut sent = 0
    while sent < total {
        let wn = io_net_write(fd, buf, sent, total - sent, timeout_ms)
        if wn <= 0 { return -1 }
        sent += wn
    }
    return 0
}

fn inv_http_respond(fd: int, code: int, reason: str, body: u8_buf, body_len: int, trace_id: str) -> int {
    mut hdr = u8_buf(512)
    mut p = u8_write_str(hdr, 0, "HTTP/1.1 ")
    p += u8_write_int(hdr, p, code)
    hdr[p] = 32; p += 1
    p += u8_write_str(hdr, p, reason)
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    p += u8_write_str(hdr, p, "Content-Type: application/json")
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    p += u8_write_str(hdr, p, "Content-Length: ")
    p += u8_write_int(hdr, p, body_len)
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    if len(trace_id) > 0 {
        p += u8_write_str(hdr, p, "X-Trace-Id: ")
        p += u8_write_str(hdr, p, trace_id)
        hdr[p] = 13; hdr[p + 1] = 10; p += 2
    }
    p += u8_write_str(hdr, p, "Connection: close")
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    if inv_write_all(fd, hdr, p, 1000) != 0 { return -1 }
    if body_len > 0 {
        if inv_write_all(fd, body, body_len, 1000) != 0 { return -1 }
    }
    return 0
}

fn inv_stock_for(item: str) -> int {
    if inv_eq_str(item, "pizza") != 0 { return 50 }
    if inv_eq_str(item, "burger") != 0 { return 30 }
    if inv_eq_str(item, "sushi") != 0 { return 20 }
    if inv_eq_str(item, "out_of_stock") != 0 { return 0 }
    return 10
}

fn inv_handle_request(cfd: int, mut lg: Logger, ep: OtelEndpoint) -> int {
    mut req = u8_buf(4096)
    let rn = io_net_read(cfd, req, 0, 4095, 500)
    if rn <= 0 { io_close(cfd); return 0 }

    let target = inv_extract_target(req, rn)
    let tp = inv_extract_traceparent(req, rn)

    if inv_path_starts(target, "/health") != 0 {
        mut jw = jw_new(256, 8)
        jw_begin_obj(jw)
        jw_key_raw(jw, "status"); jw_str(jw, "ok")
        jw_key_raw(jw, "service"); jw_str(jw, "inventory")
        jw_end_obj(jw)
        inv_http_respond(cfd, 200, "OK", jw.buf, jw_len(jw), "")
        io_close(cfd)
        return 0
    }

    if inv_path_starts(target, "/reserve") != 0 {
        mut item = inv_query_param(target, "item")
        if len(item) == 0 { item = "unknown" }
        let qty_str = inv_query_param(target, "qty")
        mut qty = 1
        if len(qty_str) > 0 {
            mut qb = u8_buf(len(qty_str) + 2)
            let qw = u8_write_str(qb, 0, qty_str)
            qty = inv_parse_i64(qb, 0, qw)
        }

        mut tr = otel_tracer_new("inventory")
        mut lb = otel_log_batch_new("inventory")
        mut meter = otel_meter_new("inventory")

        let t0 = clock_ns()
        mut sp = otel_span_from_traceparent(tp, "inventory.reserve", otel_span_kind_server())
        otel_span_attr_str(sp, "shop.item", item)
        otel_span_attr_int(sp, "shop.qty", qty)
        logger_set_trace(lg, sp.trace_id, sp.span_id)

        let stock = inv_stock_for(item)
        io_sleep(6)
        let dur_ms = float(clock_ns() - t0) / 1000000.0

        mut jw = jw_new(512, 8)
        if qty <= 0 || qty > stock {
            jw_begin_obj(jw)
            jw_key_raw(jw, "ok"); jw_bool(jw, 0)
            jw_key_raw(jw, "reason"); jw_str(jw, "out_of_stock")
            jw_key_raw(jw, "item"); jw_str(jw, item)
            jw_key_raw(jw, "stock"); jw_i64(jw, stock)
            jw_end_obj(jw)
            otel_span_attr_int(sp, "http.status_code", 409)
            otel_span_end(tr, sp, otel_status_error(), "out_of_stock")
            mut le = log_tpl(log_level_error(), "Reserve rejected for {item}: requested {qty}, stock {stock} ({reason})")
            log_field_str(le, "item", item)
            log_field_int(le, "qty", qty)
            log_field_int(le, "stock", stock)
            log_field_str(le, "reason", "out_of_stock")
            log_write_entry(lg, le)
            otel_log_record_entry(lb, le, sp.trace_id, sp.span_id)
            otel_counter_add(meter, "inventory_rejected_total", "1", 1.0)
            otel_gauge_set(meter, "inventory_latency_ms", "ms", dur_ms)
            inv_http_respond(cfd, 409, "Conflict", jw.buf, jw_len(jw), sp.trace_id)
        } else {
            let rem = stock - qty
            jw_begin_obj(jw)
            jw_key_raw(jw, "ok"); jw_bool(jw, 1)
            jw_key_raw(jw, "item"); jw_str(jw, item)
            jw_key_raw(jw, "reserved"); jw_i64(jw, qty)
            jw_key_raw(jw, "remaining"); jw_i64(jw, rem)
            jw_end_obj(jw)
            otel_span_attr_int(sp, "http.status_code", 200)
            otel_span_end(tr, sp, otel_status_ok(), "")
            mut le = log_tpl(log_level_info(), "Reserved {qty}x {item} (remaining={remaining}) in {latency_ms}ms")
            log_field_str(le, "item", item)
            log_field_int(le, "qty", qty)
            log_field_int(le, "remaining", rem)
            log_field_f64(le, "latency_ms", dur_ms)
            log_write_entry(lg, le)
            otel_log_record_entry(lb, le, sp.trace_id, sp.span_id)
            otel_counter_add(meter, "inventory_reserved_total", "1", float(qty))
            otel_gauge_set(meter, "inventory_latency_ms", "ms", dur_ms)
            inv_http_respond(cfd, 200, "OK", jw.buf, jw_len(jw), sp.trace_id)
        }
        io_close(cfd)

        if ep.valid != 0 {
            otel_export_traces(ep, tr, 500)
            otel_export_logs(ep, lb, 500)
            otel_export_metrics(ep, meter, 500)
        }
        otel_tracer_clear(tr)
        otel_log_batch_clear(lb)
        otel_meter_clear(meter)
        logger_clear_trace(lg)
        return 0
    }

    mut jw = jw_new(128, 8)
    jw_begin_obj(jw)
    jw_key_raw(jw, "error"); jw_str(jw, "not_found")
    jw_end_obj(jw)
    inv_http_respond(cfd, 404, "Not Found", jw.buf, jw_len(jw), "")
    io_close(cfd)
    return 0
}

fn inv_main() -> int {
    let port = inv_parse_port(18101)
    let srv_fd = io_listen("127.0.0.1", port, 32)
    if srv_fd < 0 { return 1 }

    mut lg = logger_from_env("inventory")
    logger_set_fd(lg, 1)
    let ep = otel_endpoint_from_env()
    log_info(lg, "inventory listening")

    while 1 {
        let cfd = io_net_accept(srv_fd, 200)
        if cfd >= 0 {
            inv_handle_request(cfd, lg, ep)
        }
    }
    io_close(srv_fd)
    return 0
}

inv_main()
