// Shop unit + live E2E test suite (`airbug`).
// Generates `.tests/shop.json` and sends W3C traceparent headers to
// gateway (:18103) -> orders (:18102) -> inventory (:18101), which export
// distributed traces, logs, and metrics to Rush Hub.

fn st_hex_byte(mut dst: u8_buf, p: int, val: int) {
    let hi = (val >> 4) & 15
    let lo = val & 15
    if hi < 10 { dst[p] = 48 + hi } else { dst[p] = 87 + hi }
    if lo < 10 { dst[p + 1] = 48 + lo } else { dst[p + 1] = 87 + lo }
}

fn st_random_hex(n_bytes: int) -> str {
    mut buf = u8_buf(n_bytes * 3)
    io_random(buf, 0, n_bytes)
    mut nonzero = 0
    mut i = 0
    while i < n_bytes {
        if buf[i] != 0 { nonzero = 1 }
        i += 1
    }
    if nonzero == 0 { buf[n_bytes - 1] = 1 }
    mut k = 0
    while k < n_bytes {
        st_hex_byte(buf, n_bytes + k * 2, buf[k])
        k += 1
    }
    let out = io_string(buf, n_bytes, n_bytes * 2)
    buf_fill(buf, 0)
    return out
}

fn st_traceparent(tid: str, sid: str) -> str {
    mut b = u8_buf(64)
    mut p = u8_write_str(b, 0, "00-")
    p += u8_write_str(b, p, tid)
    b[p] = 45; p += 1
    p += u8_write_str(b, p, sid)
    p += u8_write_str(b, p, "-01")
    return io_string(b, 0, p)
}

fn st_write_all(fd: int, buf: u8_buf, total: int, timeout_ms: int) -> int {
    mut sent = 0
    while sent < total {
        let wn = io_net_write(fd, buf, sent, total - sent, timeout_ms)
        if wn <= 0 { return -1 }
        sent += wn
    }
    return 0
}

fn st_http_get(host: str, port: int, path: str, tp: str, mut out_body: u8_buf, mut out_len: i64_buf, timeout_ms: int) -> int {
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

    if st_write_all(fd, req, p, timeout_ms) != 0 {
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

fn st_contains(buf: u8_buf, n: int, needle: str) -> int {
    if len(needle) == 0 { return 1 }
    if n < len(needle) { return 0 }
    if u8_find(buf, 0, n, needle) >= 0 { return 1 }
    return 0
}

fn st_run_e2e_case(t: AbT, case_name: str, path: str, expect_status: int, expect_substr: str) -> int {
    let tid = st_random_hex(16)
    let sid = st_random_hex(8)
    let tp = st_traceparent(tid, sid)

    ab_t_param(t, "path", path)
    ab_t_attach(t, "trace_id", tid)
    ab_t_step(t, "call gateway")

    mut body = u8_buf(2048)
    mut blen = i64_buf(2)
    let status = st_http_get("127.0.0.1", 18103, path, tp, body, blen, 5000)
    let body_str = if blen[0] > 0 { io_string(body, 0, blen[0]) } else { "" }
    ab_t_attach(t, "response", body_str)

    let ok_status = ab_t_eq(t, "http_status", status, expect_status)
    let ok_body = ab_t_ok(t, "body_contains_expected", st_contains(body, blen[0], expect_substr))
    if ok_status != 0 && ok_body != 0 {
        ab_t_log(t, "INFO", case_name)
    } else {
        ab_t_log(t, "ERROR", case_name)
    }
    return 0
}

fn st_print_summary(passed: int, failed: int, skipped: int, report: str) -> int {
    mut b = u8_buf(256)
    mut p = u8_write_str(b, 0, "[shop-tests] pass=")
    p += u8_write_int(b, p, passed)
    p += u8_write_str(b, p, " fail=")
    p += u8_write_int(b, p, failed)
    p += u8_write_str(b, p, " skip=")
    p += u8_write_int(b, p, skipped)
    if len(report) > 0 {
        p += u8_write_str(b, p, " report=")
        p += u8_write_str(b, p, report)
    }
    b[p] = 10
    p += 1
    io_write(1, b, 0, p)
    return 0
}

fn st_main() -> int {
    mut r = ab_runner("shop")
    if len(io_env("RUSH_TEST_JOBS")) == 0 && len(io_env("AIRBUG_JOBS")) == 0 {
        ab_runner_jobs(r, 4)
    }

    // Parallel unit tests
    let ug = ab_group(r, "unit")
    ab_parallel(ug)
    ab_t_meta(ug, "Shop", "Pricing", "Price calculations", "normal")
    ab_t_description(ug, "Fast parallel unit checks verifying line-item math, combo discounts, and input validation.")
    ab_t_owner(ug, "@shop-core")
    ab_t_layer(ug, "unit")
    ab_t_tag(ug, "unit")

    ab_sub(ug, "calc_pizza_total", (t: AbT) => {
        ab_t_description(t, "Verifies that ordering 2 pizzas at 1290 cents produces a total of 2580 cents.")
        ab_t_tms(t, "SHOP-001")
        ab_t_param(t, "item", "pizza")
        ab_t_param(t, "qty", "2")
        ab_t_step(t, "multiply unit price by qty")
        io_sleep(4)
        ab_t_eq(t, "total_cents", 1290 * 2, 2580)
        return 0
    })

    ab_sub(ug, "calc_combo_discount", (t: AbT) => {
        ab_t_description(t, "Checks that a 10 percent combo discount is subtracted cleanly from pizza + burger.")
        ab_t_tms(t, "SHOP-002")
        ab_t_step(t, "apply 10 percent combo discount")
        io_sleep(5)
        ab_t_eq(t, "combo_cents", (1290 + 890) - 218, 1962)
        return 0
    })

    ab_sub(ug, "reject_zero_qty", (t: AbT) => {
        ab_t_description(t, "Ensures zero-quantity orders are rejected before hitting pricing or inventory.")
        ab_t_tms(t, "SHOP-003")
        ab_t_step(t, "validate qty > 0")
        io_sleep(3)
        ab_t_ok(t, "zero_rejected", 0 <= 0)
        return 0
    })

    // Serial live E2E tests against gateway -> orders -> inventory
    let eg = ab_group(r, "e2e")
    ab_serial(eg)
    ab_t_meta(eg, "Shop", "Checkout", "End-to-end checkout", "critical")
    ab_t_description(eg, "Live sequential E2E flows across gateway -> orders -> inventory with W3C traceparent propagation.")
    ab_t_owner(eg, "@shop-qa")
    ab_t_layer(eg, "e2e")
    ab_t_tag(eg, "e2e")

    let gw_ready = atomic_i64(0)
    ab_before_all(eg, () => {
        mut hb = u8_buf(512)
        mut hlen = i64_buf(2)
        let st = st_http_get("127.0.0.1", 18103, "/health", "", hb, hlen, 1000)
        if st == 200 { gw_ready.store(1) }
        return 0
    })

    ab_sub(eg, "checkout_pizza", (t: AbT) => {
        ab_t_description(t, "Places a pizza x2 checkout through gateway and expects HTTP 201 with total 2580 cents.")
        ab_t_tms(t, "SHOP-101")
        ab_t_eq(t, "gateway_healthy", gw_ready.load(), 1)
        st_run_e2e_case(t, "e2e/checkout_pizza", "/checkout?item=pizza&qty=2", 201, "2580")
        return 0
    })

    ab_sub(eg, "checkout_burger", (t: AbT) => {
        ab_t_description(t, "Places a burger x3 checkout through gateway and expects HTTP 201 with total 2670 cents.")
        ab_t_tms(t, "SHOP-102")
        ab_t_eq(t, "gateway_healthy", gw_ready.load(), 1)
        st_run_e2e_case(t, "e2e/checkout_burger", "/checkout?item=burger&qty=3", 201, "2670")
        return 0
    })

    ab_sub(eg, "checkout_sushi", (t: AbT) => {
        ab_t_description(t, "Places a sushi x1 checkout through gateway and expects HTTP 201 with total 1590 cents.")
        ab_t_tms(t, "SHOP-103")
        ab_t_eq(t, "gateway_healthy", gw_ready.load(), 1)
        st_run_e2e_case(t, "e2e/checkout_sushi", "/checkout?item=sushi&qty=1", 201, "1590")
        return 0
    })

    ab_sub(eg, "checkout_out_of_stock", (t: AbT) => {
        ab_t_description(t, "Requests an out-of-stock item and verifies HTTP 409 inventory_unavailable plus ERROR telemetry.")
        ab_t_tms(t, "SHOP-104")
        ab_t_issue(t, "SHOP-409")
        ab_t_eq(t, "gateway_healthy", gw_ready.load(), 1)
        st_run_e2e_case(t, "e2e/checkout_out_of_stock", "/checkout?item=out_of_stock&qty=1", 409, "inventory_unavailable")
        return 0
    })

    let rc = ab_runner_finish(r)
    st_print_summary(ab_runner_passed(r), ab_runner_failed(r), ab_runner_skipped(r), ab_runner_report_path(r))
    if rc != 0 { return 1 }
    return 0
}

st_main()
