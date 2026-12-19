// OTLP/HTTP JSON endpoint parser and minimal HTTP/1.1 exporter client.

struct OtelEndpoint {
    host: str,
    port: int,
    base_path: str,
    valid: int,
}

fn otel_invalid_endpoint() -> OtelEndpoint {
    return OtelEndpoint { host: "", port: 0, base_path: "", valid: 0 }
}

pub fn otel_parse_endpoint(url: str) -> OtelEndpoint {
    let n = len(url)
    if n < 8 { return otel_invalid_endpoint() }
    mut b = u8_buf(n + 2)
    u8_write_str(b, 0, url)
    if u8_eq(b, 0, 7, "http://") == 0 { return otel_invalid_endpoint() }

    let h_start = 7
    mut h_end = h_start
    while h_end < n && b[h_end] != 58 && b[h_end] != 47 {
        h_end += 1
    }
    if h_end <= h_start { return otel_invalid_endpoint() }
    let host = io_string(b, h_start, h_end - h_start)

    mut port = 4318
    mut p = h_end
    if p < n && b[p] == 58 {
        p += 1
        let p_start = p
        mut acc = 0
        while p < n && b[p] != 47 {
            let ch = b[p]
            if ch < 48 || ch > 57 { return otel_invalid_endpoint() }
            acc = acc * 10 + (ch - 48)
            p += 1
        }
        if p == p_start || acc <= 0 || acc > 65535 { return otel_invalid_endpoint() }
        port = acc
    }

    mut pe = n
    while pe > p && b[pe - 1] == 47 {
        pe -= 1
    }
    mut base_path = ""
    if pe > p {
        base_path = io_string(b, p, pe - p)
    }
    return OtelEndpoint {
        host: host,
        port: port,
        base_path: base_path,
        valid: 1,
    }
}

pub fn otel_endpoint_from_env() -> OtelEndpoint {
    let ep = io_env("OTEL_EXPORTER_OTLP_ENDPOINT")
    if len(ep) > 0 { return otel_parse_endpoint(ep) }
    let hub = io_env("RUSH_HUB_URL")
    if len(hub) > 0 { return otel_parse_endpoint(hub) }
    return OtelEndpoint { host: "", port: 0, base_path: "", valid: 0 }
}

fn otel_join_path(base_path: str, suffix: str) -> str {
    let bl = len(base_path)
    let sl = len(suffix)
    mut b = u8_buf(bl + sl + 2)
    if bl > 0 { u8_write_str(b, 0, base_path) }
    u8_write_str(b, bl, suffix)
    return io_string(b, 0, bl + sl)
}

fn otel_has_ctl(s: str) -> int {
    let n = len(s)
    if n <= 0 { return 0 }
    mut found = 0
    region {
        mut b = u8_buf(n + 2)
        u8_write_str(b, 0, s)
        mut i = 0
        while i < n {
            let c = b[i]
            if c == 13 || c == 10 || c == 0 { found = 1; break }
            i += 1
        }
    }
    return found
}

pub fn otel_http_post_raw(host: str, port: int, path: str, content_type: str, extra_hdr: str, body: u8_buf, body_len: int, timeout_ms: int) -> int {
    if body_len < 0 || body_len > len(body) { return -7 }
    if len(path) == 0 || len(host) == 0 || len(content_type) == 0 { return -7 }
    if len(path) + len(host) + len(content_type) + len(extra_hdr) + 128 > 1024 { return -7 }
    if otel_has_ctl(host) != 0 || otel_has_ctl(path) != 0 || otel_has_ctl(content_type) != 0 || otel_has_ctl(extra_hdr) != 0 { return -7 }
    let fd = io_net_dial(host, port, timeout_ms)
    if fd < 0 { return -1 }

    mut status = -4
    region {
        mut hdr = u8_buf(1024)
        mut p = u8_write_str(hdr, 0, "POST ")
        p += u8_write_str(hdr, p, path)
        p += u8_write_str(hdr, p, " HTTP/1.1")
        hdr[p] = 13; hdr[p + 1] = 10; p += 2
        p += u8_write_str(hdr, p, "Host: ")
        p += u8_write_str(hdr, p, host)
        hdr[p] = 13; hdr[p + 1] = 10; p += 2
        p += u8_write_str(hdr, p, "Content-Type: ")
        p += u8_write_str(hdr, p, content_type)
        hdr[p] = 13; hdr[p + 1] = 10; p += 2
        if len(extra_hdr) > 0 {
            p += u8_write_str(hdr, p, extra_hdr)
            hdr[p] = 13; hdr[p + 1] = 10; p += 2
        }
        p += u8_write_str(hdr, p, "Content-Length: ")
        p += u8_write_int(hdr, p, body_len)
        hdr[p] = 13; hdr[p + 1] = 10; p += 2
        p += u8_write_str(hdr, p, "Connection: close")
        hdr[p] = 13; hdr[p + 1] = 10; p += 2
        hdr[p] = 13; hdr[p + 1] = 10; p += 2

        mut sent = 0
        mut werr = 0
        while sent < p {
            let wn = io_net_write(fd, hdr, sent, p - sent, timeout_ms)
            if wn <= 0 { werr = -2; break }
            sent += wn
        }
        if werr == 0 {
            sent = 0
            while sent < body_len {
                let wn = io_net_write(fd, body, sent, body_len - sent, timeout_ms)
                if wn <= 0 { werr = -3; break }
                sent += wn
            }
        }
        if werr != 0 {
            status = werr
        } else {
            mut resp = u8_buf(256)
            mut rn = 0
            while rn < 12 {
                let nr = io_net_read(fd, resp, rn, 255 - rn, timeout_ms)
                if nr <= 0 { break }
                rn += nr
            }
            if rn < 12 {
                status = -4
            } else if u8_eq(resp, 0, 9, "HTTP/1.1 ") == 0 && u8_eq(resp, 0, 9, "HTTP/1.0 ") == 0 {
                status = -5
            } else {
                let d0 = resp[9] - 48
                let d1 = resp[10] - 48
                let d2 = resp[11] - 48
                if d0 < 0 || d0 > 9 || d1 < 0 || d1 > 9 || d2 < 0 || d2 > 9 {
                    status = -6
                } else {
                    status = d0 * 100 + d1 * 10 + d2
                }
            }
        }
    }
    io_close(fd)
    return status
}

pub fn otel_http_post_json(host: str, port: int, path: str, body: u8_buf, body_len: int, timeout_ms: int) -> int {
    return otel_http_post_raw(host, port, path, "application/json", "", body, body_len, timeout_ms)
}

pub fn otel_export_traces(ep: OtelEndpoint, tr: OtelTracer, timeout_ms: int) -> int {
    if ep.valid == 0 { return -1 }
    mut rc = -2
    region {
        mut w = jw_new(262144, 32)
        if otel_encode_traces_json(tr, w) == 0 {
            let path = otel_join_path(ep.base_path, "/v1/traces")
            rc = otel_http_post_json(ep.host, ep.port, path, w.buf, jw_len(w), timeout_ms)
        }
    }
    return rc
}

pub fn otel_export_logs(ep: OtelEndpoint, b: OtelLogBatch, timeout_ms: int) -> int {
    if ep.valid == 0 { return -1 }
    mut rc = -2
    region {
        mut w = jw_new(262144, 32)
        if otel_encode_logs_json(b, w) == 0 {
            let path = otel_join_path(ep.base_path, "/v1/logs")
            rc = otel_http_post_json(ep.host, ep.port, path, w.buf, jw_len(w), timeout_ms)
        }
    }
    return rc
}

pub fn otel_export_metrics(ep: OtelEndpoint, m: OtelMeter, timeout_ms: int) -> int {
    if ep.valid == 0 { return -1 }
    mut rc = -2
    region {
        mut w = jw_new(262144, 32)
        if otel_encode_metrics_json(m, w) == 0 {
            let path = otel_join_path(ep.base_path, "/v1/metrics")
            rc = otel_http_post_json(ep.host, ep.port, path, w.buf, jw_len(w), timeout_ms)
        }
    }
    return rc
}
