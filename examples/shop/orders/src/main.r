// Shop Orders Service (port 18102, depends_on: inventory)
// Exposes GET /health and GET /create?item=<name>&qty=<int>
// Discovers inventory via SERVICES__INVENTORY__HTTP and propagates W3C traceparent.

fn ord_eq_str(a: str, b: str) -> int {
    let n = len(a)
    if n != len(b) { return 0 }
    if n == 0 { return 1 }
    mut buf = u8_buf(n + 2)
    u8_write_str(buf, 0, a)
    return u8_eq(buf, 0, n, b)
}

fn ord_parse_i64(buf: u8_buf, off: int, n: int) -> int {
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

fn ord_parse_port(default_port: int) -> int {
    let ev = io_env("PORT")
    if len(ev) > 0 {
        mut b = u8_buf(len(ev) + 2)
        let w = u8_write_str(b, 0, ev)
        let p = ord_parse_i64(b, 0, w)
        if p > 0 && p < 65536 { return p }
    }
    if io_argc() >= 1 {
        let a0 = io_arg(0)
        if len(a0) > 0 {
            mut b = u8_buf(len(a0) + 2)
            let w = u8_write_str(b, 0, a0)
            let p = ord_parse_i64(b, 0, w)
            if p > 0 && p < 65536 { return p }
        }
    }
    return default_port
}

fn ord_lower(ch: int) -> int {
    if ch >= 65 && ch <= 90 { return ch + 32 }
    return ch
}

fn ord_header_eq_ci(buf: u8_buf, off: int, lit: str) -> int {
    let nl = len(lit)
    mut lb = u8_buf(nl + 2)
    u8_write_str(lb, 0, lit)
    mut i = 0
    while i < nl {
        if ord_lower(buf[off + i]) != ord_lower(lb[i]) { return 0 }
        i += 1
    }
    return 1
}

fn ord_extract_traceparent(req: u8_buf, req_len: int) -> str {
    mut i = 0
    while i < req_len {
        mut line_end = i
        while line_end < req_len && req[line_end] != 10 { line_end += 1 }
        mut end_trim = line_end
        if end_trim > i && req[end_trim - 1] == 13 { end_trim -= 1 }
        if end_trim - i > 12 && ord_header_eq_ci(req, i, "traceparent:") != 0 {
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

fn ord_extract_target(req: u8_buf, req_len: int) -> str {
    mut sp1 = -1
    mut i = 0
    while i < req_len && req[i] != 10 {
        if req[i] == 32 { sp1 = i; break }
        i += 1
    }
    if sp1 < 0 { return "/" }
    let ts = sp1 + 1
    mut te = ts
    while te < req_len && req[te] != 32 && req[te] != 13 && req[te] != 10 { te += 1 }
    if te <= ts { return "/" }
    return io_string(req, ts, te - ts)
}

fn ord_query_param(target: str, key: str) -> str {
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

fn ord_path_starts(target: str, prefix: str) -> int {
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

fn ord_write_all(fd: int, buf: u8_buf, total: int, timeout_ms: int) -> int {
    mut sent = 0
    while sent < total {
        let wn = io_net_write(fd, buf, sent, total - sent, timeout_ms)
        if wn <= 0 { return -1 }
        sent += wn
    }
    return 0
}

fn ord_http_respond(fd: int, code: int, reason: str, body: u8_buf, body_len: int, trace_id: str) -> int {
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
    if ord_write_all(fd, hdr, p, 1000) != 0 { return -1 }
    if body_len > 0 {
        if ord_write_all(fd, body, body_len, 1000) != 0 { return -1 }
    }
    return 0
}

fn ord_http_get_traced(host: str, port: int, path: str, tp: str, mut out_body: u8_buf, mut out_len: i64_buf, timeout_ms: int) -> int {
    out_len[0] = 0
    let fd = io_net_dial(host, port, timeout_ms)
    if fd < 0 { return -1 }

    mut req = u8_buf(512)
    mut p = u8_write_str(req, 0, "GET ")
    p += u8_write_str(req, p, path)
    p += u8_write_str(req, p, " HTTP/1.1")
    req[p] = 13; req[p + 1] = 10; p += 2
    p += u8_write_str(req, p, "Host: ")
    p += u8_write_str(req, p, host)
    req[p] = 13; req[p + 1] = 10; p += 2
    if len(tp) > 0 {
        p += u8_write_str(req, p, "traceparent: ")
        p += u8_write_str(req, p, tp)
        req[p] = 13; req[p + 1] = 10; p += 2
    }
    p += u8_write_str(req, p, "Connection: close")
    req[p] = 13; req[p + 1] = 10; p += 2
    req[p] = 13; req[p + 1] = 10; p += 2

    if ord_write_all(fd, req, p, timeout_ms) != 0 {
        io_close(fd)
        return -2
    }

    mut raw = u8_buf(4096)
    mut rn = 0
    while rn < 4095 {
        let nr = io_net_read(fd, raw, rn, 4095 - rn, timeout_ms)
        if nr <= 0 { break }
        rn += nr
    }
    io_close(fd)

    if rn < 12 { return -3 }
    let d0 = raw[9] - 48
    let d1 = raw[10] - 48
    let d2 = raw[11] - 48
    if d0 < 0 || d0 > 9 || d1 < 0 || d1 > 9 || d2 < 0 || d2 > 9 { return -4 }
    let status = d0 * 100 + d1 * 10 + d2

    mut hdr_end = -1
    mut i = 0
    while i + 3 < rn {
        if raw[i] == 13 && raw[i + 1] == 10 && raw[i + 2] == 13 && raw[i + 3] == 10 {
            hdr_end = i + 4
            break
        }
        i += 1
    }
    if hdr_end >= 0 && hdr_end < rn {
        mut blen = rn - hdr_end
        if blen > len(out_body) { blen = len(out_body) }
        buf_copy(out_body, 0, raw, hdr_end, blen)
        out_len[0] = blen
    }
    return status
}

fn ord_price_cents(item: str) -> int {
    if ord_eq_str(item, "pizza") != 0 { return 1290 }
    if ord_eq_str(item, "burger") != 0 { return 890 }
    if ord_eq_str(item, "sushi") != 0 { return 1590 }
    return 500
}

fn ord_build_reserve_path(item: str, qty: int) -> str {
    mut b = u8_buf(256)
    mut p = u8_write_str(b, 0, "/reserve?item=")
    p += u8_write_str(b, p, item)
    p += u8_write_str(b, p, "&qty=")
    p += u8_write_int(b, p, qty)
    return io_string(b, 0, p)
}

fn ord_handle_request(cfd: int, mut lg: Logger, ep: OtelEndpoint, inv_ep: OtelEndpoint, mut seq: i64_buf) -> int {
    mut req = u8_buf(4096)
    let rn = io_net_read(cfd, req, 0, 4095, 500)
    if rn <= 0 { io_close(cfd); return 0 }

    let target = ord_extract_target(req, rn)
    let tp = ord_extract_traceparent(req, rn)

    if ord_path_starts(target, "/health") != 0 {
        mut jw = jw_new(256, 8)
        jw_begin_obj(jw)
        jw_key_raw(jw, "status"); jw_str(jw, "ok")
        jw_key_raw(jw, "service"); jw_str(jw, "orders")
        jw_end_obj(jw)
        ord_http_respond(cfd, 200, "OK", jw.buf, jw_len(jw), "")
        io_close(cfd)
        return 0
    }

    if ord_path_starts(target, "/create") != 0 {
        mut item = ord_query_param(target, "item")
        if len(item) == 0 { item = "pizza" }
        let qty_str = ord_query_param(target, "qty")
        mut qty = 1
        if len(qty_str) > 0 {
            mut qb = u8_buf(len(qty_str) + 2)
            let qw = u8_write_str(qb, 0, qty_str)
            qty = ord_parse_i64(qb, 0, qw)
        }

        mut tr = otel_tracer_new("orders")
        mut lb = otel_log_batch_new("orders")
        mut meter = otel_meter_new("orders")

        mut root = otel_span_from_traceparent(tp, "orders.create", otel_span_kind_server())
        otel_span_attr_str(root, "shop.item", item)
        otel_span_attr_int(root, "shop.qty", qty)
        logger_set_trace(lg, root.trace_id, root.span_id)

        io_sleep(2)
        mut inv_sp = otel_span_child(root, "HTTP GET inventory/reserve", otel_span_kind_client())
        let inv_path = ord_build_reserve_path(item, qty)
        mut inv_body = u8_buf(1024)
        mut inv_blen = i64_buf(2)
        let inv_status = ord_http_get_traced(inv_ep.host, inv_ep.port, inv_path, otel_span_traceparent(inv_sp), inv_body, inv_blen, 1500)
        otel_span_attr_int(inv_sp, "http.status_code", inv_status)

        io_sleep(5)

        mut jw = jw_new(512, 8)
        if inv_status == 200 {
            otel_span_end(tr, inv_sp, otel_status_ok(), "")
            seq[0] = seq[0] + 1
            let oid = seq[0]
            let total_cents = ord_price_cents(item) * qty
            jw_begin_obj(jw)
            jw_key_raw(jw, "order_id"); jw_i64(jw, oid)
            jw_key_raw(jw, "item"); jw_str(jw, item)
            jw_key_raw(jw, "qty"); jw_i64(jw, qty)
            jw_key_raw(jw, "total_cents"); jw_i64(jw, total_cents)
            jw_end_obj(jw)
            otel_span_attr_int(root, "shop.order_id", oid)
            otel_span_attr_int(root, "shop.total_cents", total_cents)
            otel_span_attr_int(root, "http.status_code", 201)
            otel_span_end(tr, root, otel_status_ok(), "")
            mut le = log_tpl(log_level_info(), "Order {order_id} created for {item} x{qty} total {total_cents} cents")
            log_field_int(le, "order_id", oid)
            log_field_str(le, "item", item)
            log_field_int(le, "qty", qty)
            log_field_int(le, "total_cents", total_cents)
            log_write_entry(lg, le)
            otel_log_record_entry(lb, le, root.trace_id, root.span_id)
            otel_counter_add(meter, "orders_created_total", "1", 1.0)
            otel_gauge_set(meter, "orders_amount_cents", "cents", float(total_cents))
            ord_http_respond(cfd, 201, "Created", jw.buf, jw_len(jw), root.trace_id)
        } else {
            otel_span_end(tr, inv_sp, otel_status_error(), "inventory_unavailable")
            otel_span_attr_int(root, "http.status_code", 409)
            otel_span_end(tr, root, otel_status_error(), "inventory_unavailable")
            jw_begin_obj(jw)
            jw_key_raw(jw, "error"); jw_str(jw, "inventory_unavailable")
            jw_key_raw(jw, "item"); jw_str(jw, item)
            jw_end_obj(jw)
            mut lw = log_tpl(log_level_warn(), "Inventory unavailable for {item} x{qty} (inv_status={inv_status})")
            log_field_str(lw, "item", item)
            log_field_int(lw, "qty", qty)
            log_field_int(lw, "inv_status", inv_status)
            log_write_entry(lg, lw)
            otel_log_record_entry(lb, lw, root.trace_id, root.span_id)
            mut le = log_tpl(log_level_error(), "Order creation failed for {item} x{qty}: {error}")
            log_field_str(le, "item", item)
            log_field_int(le, "qty", qty)
            log_field_str(le, "error", "inventory_unavailable")
            log_write_entry(lg, le)
            otel_log_record_entry(lb, le, root.trace_id, root.span_id)
            otel_counter_add(meter, "orders_failed_total", "1", 1.0)
            ord_http_respond(cfd, 409, "Conflict", jw.buf, jw_len(jw), root.trace_id)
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
    ord_http_respond(cfd, 404, "Not Found", jw.buf, jw_len(jw), "")
    io_close(cfd)
    return 0
}

fn ord_main() -> int {
    let port = ord_parse_port(18102)
    let srv_fd = io_listen("127.0.0.1", port, 32)
    if srv_fd < 0 { return 1 }

    mut inv_url = io_env("SERVICES__INVENTORY__HTTP")
    if len(inv_url) == 0 { inv_url = "http://127.0.0.1:18101" }
    let inv_ep = otel_parse_endpoint(inv_url)

    mut lg = logger_from_env("orders")
    logger_set_fd(lg, 1)
    let ep = otel_endpoint_from_env()
    mut seq = i64_buf(2)
    seq[0] = 1000
    log_info(lg, "orders listening")

    while 1 {
        let cfd = io_net_accept(srv_fd, 200)
        if cfd >= 0 {
            ord_handle_request(cfd, lg, ep, inv_ep, seq)
        }
    }
    io_close(srv_fd)
    return 0
}

ord_main()
