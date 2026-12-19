// W3C TraceContext ID generation, formatting, and strict `traceparent` parsing.

struct OtelTraceContext {
    trace_id: str,
    span_id: str,
    flags: int,
    valid: int,
}

fn otel_hex_byte(mut dst: u8_buf, p: int, val: int) {
    let hi = (val >> 4) & 15
    let lo = val & 15
    if hi < 10 { dst[p] = 48 + hi } else { dst[p] = 87 + hi }
    if lo < 10 { dst[p + 1] = 48 + lo } else { dst[p + 1] = 87 + lo }
}

fn otel_random_hex(n_bytes: int) -> str {
    mut buf = u8_buf(n_bytes * 3)
    io_random(buf, 0, n_bytes)
    mut nonzero = 0
    mut i = 0
    while i < n_bytes {
        if buf[i] != 0 { nonzero = 1 }
        i += 1
    }
    if nonzero == 0 {
        buf[n_bytes - 1] = 1
    }
    mut k = 0
    while k < n_bytes {
        otel_hex_byte(buf, n_bytes + k * 2, buf[k])
        k += 1
    }
    let out = io_string(buf, n_bytes, n_bytes * 2)
    buf_fill(buf, 0)
    return out
}

pub fn otel_new_trace_id() -> str {
    return otel_random_hex(16)
}

pub fn otel_new_span_id() -> str {
    return otel_random_hex(8)
}

fn otel_is_hex(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return 1 }
    if ch >= 97 && ch <= 102 { return 1 }
    if ch >= 65 && ch <= 70 { return 1 }
    return 0
}

fn otel_hex_val(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return ch - 48 }
    if ch >= 97 && ch <= 102 { return ch - 87 }
    if ch >= 65 && ch <= 70 { return ch - 55 }
    return -1
}

fn otel_check_nonzero_hex(buf: u8_buf, off: int, n: int) -> int {
    mut nonzero = 0
    mut i = 0
    while i < n {
        let ch = buf[off + i]
        if otel_is_hex(ch) == 0 { return 0 }
        if ch != 48 { nonzero = 1 }
        i += 1
    }
    return nonzero
}

pub fn otel_format_traceparent(trace_id: str, span_id: str, sampled: int) -> str {
    if len(trace_id) != 32 || len(span_id) != 16 { return "" }
    mut out = u8_buf(56)
    out[0] = 48
    out[1] = 48
    out[2] = 45
    u8_write_str(out, 3, trace_id)
    out[35] = 45
    u8_write_str(out, 36, span_id)
    out[52] = 45
    out[53] = 48
    if sampled != 0 { out[54] = 49 } else { out[54] = 48 }
    return io_string(out, 0, 55)
}

fn otel_invalid_ctx() -> OtelTraceContext {
    return OtelTraceContext { trace_id: "", span_id: "", flags: 0, valid: 0 }
}

pub fn otel_parse_traceparent(header: str) -> OtelTraceContext {
    if len(header) != 55 { return otel_invalid_ctx() }
    mut b = u8_buf(56)
    u8_write_str(b, 0, header)
    if b[0] != 48 || b[1] != 48 || b[2] != 45 || b[35] != 45 || b[52] != 45 {
        return otel_invalid_ctx()
    }
    if otel_check_nonzero_hex(b, 3, 32) == 0 { return otel_invalid_ctx() }
    if otel_check_nonzero_hex(b, 36, 16) == 0 { return otel_invalid_ctx() }
    let fh = otel_hex_val(b[53])
    let fl = otel_hex_val(b[54])
    if fh < 0 || fl < 0 { return otel_invalid_ctx() }
    let flags = fh * 16 + fl
    return OtelTraceContext {
        trace_id: io_string(b, 3, 32),
        span_id: io_string(b, 36, 16),
        flags: flags,
        valid: 1,
    }
}

fn otel_write_i64_str(mut w: JsonWriter, val: int) {
    let n = u8_write_int(w.scratch, 0, val)
    jw_str_bytes(w, w.scratch, 0, n)
}

fn otel_arena_put_str(mut text: u8_buf, mut meta: i64_buf, s: str) -> int {
    let n = len(s)
    if n <= 0 { return meta[0] }
    let used = meta[0]
    if used + n > meta[1] { return -1 }
    u8_write_str(text, used, s)
    meta[0] = used + n
    return used
}

fn otel_write_resource_scope_hdr(mut w: JsonWriter, root_key: str, scope_key: str, service: str, scope_name: str, version: str) {
    jw_begin_obj(w)
    jw_key_raw(w, root_key)
    jw_begin_arr(w)
    jw_begin_obj(w)
    jw_key_raw(w, "resource")
    jw_begin_obj(w)
    jw_key_raw(w, "attributes")
    jw_begin_arr(w)
    jw_begin_obj(w)
    jw_key_raw(w, "key"); jw_str(w, "service.name")
    jw_key_raw(w, "value")
    jw_begin_obj(w)
    jw_key_raw(w, "stringValue"); jw_str(w, service)
    jw_end_obj(w)
    jw_end_obj(w)
    jw_end_arr(w)
    jw_end_obj(w)
    jw_key_raw(w, scope_key)
    jw_begin_arr(w)
    jw_begin_obj(w)
    jw_key_raw(w, "scope")
    jw_begin_obj(w)
    jw_key_raw(w, "name"); jw_str(w, scope_name)
    jw_key_raw(w, "version"); jw_str(w, version)
    jw_end_obj(w)
}

fn otel_write_resource_scope_ftr(mut w: JsonWriter) {
    jw_end_obj(w)
    jw_end_arr(w)
    jw_end_obj(w)
    jw_end_arr(w)
    jw_end_obj(w)
}
