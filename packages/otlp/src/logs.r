// OpenTelemetry LogBatch with OTLP/HTTP JSON (`resourceLogs`) encoder.

// items stride 12:
//   [0..1]=body, [2..3]=trace_id, [4..5]=span_id, [6]=severity_num, [7]=time_unix_ns,
//   [8..9]=exception.stacktrace
// meta: [0]=text_used, [1]=text_cap, [2]=count, [3]=cap
struct OtelLogBatch {
    service: str,
    scope_name: str,
    version: str,
    text: u8_buf,
    items: i64_buf,
    meta: i64_buf,
}

pub fn otel_log_batch_new(service: str) -> OtelLogBatch {
    mut m = i64_buf(4)
    m[0] = 0
    m[1] = 262144
    m[2] = 0
    m[3] = 512
    return OtelLogBatch {
        service: service,
        scope_name: "rush-otlp",
        version: "0.2.0",
        text: u8_buf(262144),
        items: i64_buf(512 * 12),
        meta: m,
    }
}

pub fn otel_log_batch_count(b: OtelLogBatch) -> int { return b.meta[2] }

pub fn otel_log_batch_clear(mut b: OtelLogBatch) {
    b.meta[0] = 0
    b.meta[2] = 0
}

pub fn otel_log_record_error(mut b: OtelLogBatch, severity: int, body: str, trace_id: str, span_id: str, stacktrace: str) -> int {
    let idx = b.meta[2]
    if idx >= b.meta[3] { return -1 }
    let saved_used = b.meta[0]
    let bo = otel_arena_put_str(b.text, b.meta, body)
    let to = otel_arena_put_str(b.text, b.meta, trace_id)
    let so = otel_arena_put_str(b.text, b.meta, span_id)
    let ko = otel_arena_put_str(b.text, b.meta, stacktrace)
    if bo < 0 || to < 0 || so < 0 || ko < 0 {
        b.meta[0] = saved_used
        return -1
    }
    let p = idx * 12
    b.items[p + 0] = bo; b.items[p + 1] = len(body)
    b.items[p + 2] = to; b.items[p + 3] = len(trace_id)
    b.items[p + 4] = so; b.items[p + 5] = len(span_id)
    b.items[p + 6] = severity
    b.items[p + 7] = io_now_ms() * 1000000
    b.items[p + 8] = ko; b.items[p + 9] = len(stacktrace)
    b.items[p + 10] = 0; b.items[p + 11] = 0
    b.meta[2] = idx + 1
    return idx + 1
}

pub fn otel_log_record_traced(mut b: OtelLogBatch, severity: int, body: str, trace_id: str, span_id: str) -> int {
    return otel_log_record_error(b, severity, body, trace_id, span_id, "")
}

pub fn otel_log_record(mut b: OtelLogBatch, severity: int, body: str) -> int {
    return otel_log_record_error(b, severity, body, "", "", "")
}

pub fn otel_encode_logs_json(b: OtelLogBatch, mut w: JsonWriter) -> int {
    jw_reset(w)
    otel_write_resource_scope_hdr(w, "resourceLogs", "scopeLogs", b.service, b.scope_name, b.version)
    jw_key_raw(w, "logRecords")
    jw_begin_arr(w)
    let count = b.meta[2]
    mut i = 0
    while i < count {
        let p = i * 12
        let sev = b.items[p + 6]
        jw_begin_obj(w)
        jw_key_raw(w, "timeUnixNano"); otel_write_i64_str(w, b.items[p + 7])
        jw_key_raw(w, "severityNumber"); jw_i64(w, sev)
        jw_key_raw(w, "severityText"); jw_str(w, log_level_name(sev))
        jw_key_raw(w, "body")
        jw_begin_obj(w)
        jw_key_raw(w, "stringValue"); jw_str_bytes(w, b.text, b.items[p + 0], b.items[p + 1])
        jw_end_obj(w)
        if b.items[p + 3] > 0 {
            jw_key_raw(w, "traceId"); jw_str_bytes(w, b.text, b.items[p + 2], b.items[p + 3])
        }
        if b.items[p + 5] > 0 {
            jw_key_raw(w, "spanId"); jw_str_bytes(w, b.text, b.items[p + 4], b.items[p + 5])
        }
        if b.items[p + 9] > 0 {
            jw_key_raw(w, "attributes")
            jw_begin_arr(w)
            jw_begin_obj(w)
            jw_key_raw(w, "key"); jw_str(w, "exception.stacktrace")
            jw_key_raw(w, "value")
            jw_begin_obj(w)
            jw_key_raw(w, "stringValue"); jw_str_bytes(w, b.text, b.items[p + 8], b.items[p + 9])
            jw_end_obj(w)
            jw_end_obj(w)
            jw_end_arr(w)
        }
        jw_end_obj(w)
        i += 1
    }
    jw_end_arr(w)
    otel_write_resource_scope_ftr(w)
    return jw_err(w)
}
