// OpenTelemetry LogBatch with OTLP/HTTP JSON (`resourceLogs`) encoder.
// Supports structured message templates (`log.template`) and typed attributes.

// items stride 16:
//   [0..1]=body, [2..3]=trace_id, [4..5]=span_id, [6]=severity_num, [7]=time_unix_ns,
//   [8..9]=exception.stacktrace, [10..11]=log.template, [12]=attr_start, [13]=attr_count, [14..15]=0
// attrs stride 6:
//   [0..1]=key, [2]=kind (1=str, 2=int, 3=f64, 4=bool), [3]=val_off_or_int, [4]=val_len, [5]=fval_slot
// meta: [0]=text_used, [1]=text_cap, [2]=count, [3]=cap,
//       [4]=attr_count, [5]=attr_cap, [6]=fval_count, [7]=fval_cap
struct OtelLogBatch {
    service: str,
    scope_name: str,
    version: str,
    text: u8_buf,
    items: i64_buf,
    attrs: i64_buf,
    attr_vals: f64_buf,
    meta: i64_buf,
}

pub fn otel_log_batch_new(service: str) -> OtelLogBatch {
    mut m = i64_buf(8)
    m[0] = 0
    m[1] = 262144
    m[2] = 0
    m[3] = 512
    m[4] = 0
    m[5] = 4096
    m[6] = 0
    m[7] = 1024
    return OtelLogBatch {
        service: service,
        scope_name: "rush-otlp",
        version: "0.2.0",
        text: u8_buf(262144),
        items: i64_buf(512 * 16),
        attrs: i64_buf(4096 * 6),
        attr_vals: f64_buf(1024),
        meta: m,
    }
}

pub fn otel_log_batch_count(b: OtelLogBatch) -> int { return b.meta[2] }

pub fn otel_log_batch_clear(mut b: OtelLogBatch) {
    b.meta[0] = 0
    b.meta[2] = 0
    b.meta[4] = 0
    b.meta[6] = 0
}

fn otel_log_put_bytes(mut b: OtelLogBatch, src: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return b.meta[0] }
    let used = b.meta[0]
    if used + n > b.meta[1] { return -1 }
    buf_copy(b.text, used, src, off, n)
    b.meta[0] = used + n
    return used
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
    let p = idx * 16
    b.items[p + 0] = bo; b.items[p + 1] = len(body)
    b.items[p + 2] = to; b.items[p + 3] = len(trace_id)
    b.items[p + 4] = so; b.items[p + 5] = len(span_id)
    b.items[p + 6] = severity
    b.items[p + 7] = io_now_ms() * 1000000
    b.items[p + 8] = ko; b.items[p + 9] = len(stacktrace)
    b.items[p + 10] = 0; b.items[p + 11] = 0
    b.items[p + 12] = b.meta[4]
    b.items[p + 13] = 0
    b.items[p + 14] = 0; b.items[p + 15] = 0
    b.meta[2] = idx + 1
    return idx + 1
}

/// Records a structured `LogEntry` (message template + typed fields) in `b`.
/// Stores the rendered message in `body`, the raw template in `log.template`,
/// `"exception.stacktrace"` (if present) separately, and all other fields as typed OTLP attributes.
pub fn otel_log_record_entry(mut b: OtelLogBatch, e: LogEntry, trace_id: str, span_id: str) -> int {
    let idx = b.meta[2]
    if idx >= b.meta[3] { return -1 }
    let rendered = log_entry_rendered(e)
    let saved_used = b.meta[0]
    let saved_ac = b.meta[4]
    let saved_fc = b.meta[6]

    let bo = otel_arena_put_str(b.text, b.meta, rendered)
    let to = otel_arena_put_str(b.text, b.meta, trace_id)
    let so = otel_arena_put_str(b.text, b.meta, span_id)
    let tpo = otel_arena_put_str(b.text, b.meta, e.msg)
    if bo < 0 || to < 0 || so < 0 || tpo < 0 {
        b.meta[0] = saved_used
        return -1
    }

    mut st_off = 0
    mut st_len = 0
    let attr_start = b.meta[4]
    mut copied = 0
    let fc = e.meta[1]
    mut i = 0
    while i < fc {
        let fb = i * 6
        let k_off = e.fidx[fb + 0]
        let k_len = e.fidx[fb + 1]
        let kind = e.fidx[fb + 2]
        if kind == 1 && k_len == 20 && u8_eq(e.fbuf, k_off, 20, "exception.stacktrace") != 0 {
            let s_off = otel_log_put_bytes(b, e.fbuf, e.fidx[fb + 3], e.fidx[fb + 4])
            if s_off >= 0 {
                st_off = s_off
                st_len = e.fidx[fb + 4]
            }
        } else if b.meta[4] < b.meta[5] {
            let ab = b.meta[4] * 6
            let dst_ko = otel_log_put_bytes(b, e.fbuf, k_off, k_len)
            if dst_ko >= 0 {
                b.attrs[ab + 0] = dst_ko
                b.attrs[ab + 1] = k_len
                b.attrs[ab + 2] = kind
                if kind == 1 {
                    let vl = e.fidx[fb + 4]
                    let dst_vo = otel_log_put_bytes(b, e.fbuf, e.fidx[fb + 3], vl)
                    if dst_vo >= 0 {
                        b.attrs[ab + 3] = dst_vo
                        b.attrs[ab + 4] = vl
                        b.attrs[ab + 5] = 0
                        b.meta[4] = b.meta[4] + 1
                        copied += 1
                    }
                } else if kind == 3 {
                    if b.meta[6] < b.meta[7] {
                        let fslot = b.meta[6]
                        b.attr_vals[fslot] = e.fvals[e.fidx[fb + 5]]
                        b.meta[6] = fslot + 1
                        b.attrs[ab + 3] = 0
                        b.attrs[ab + 4] = 0
                        b.attrs[ab + 5] = fslot
                        b.meta[4] = b.meta[4] + 1
                        copied += 1
                    }
                } else {
                    b.attrs[ab + 3] = e.fidx[fb + 3]
                    b.attrs[ab + 4] = 0
                    b.attrs[ab + 5] = 0
                    b.meta[4] = b.meta[4] + 1
                    copied += 1
                }
            }
        }
        i += 1
    }

    let p = idx * 16
    b.items[p + 0] = bo; b.items[p + 1] = len(rendered)
    b.items[p + 2] = to; b.items[p + 3] = len(trace_id)
    b.items[p + 4] = so; b.items[p + 5] = len(span_id)
    b.items[p + 6] = e.level
    b.items[p + 7] = e.time_ms * 1000000
    b.items[p + 8] = st_off; b.items[p + 9] = st_len
    b.items[p + 10] = tpo; b.items[p + 11] = len(e.msg)
    b.items[p + 12] = attr_start
    b.items[p + 13] = copied
    b.items[p + 14] = 0; b.items[p + 15] = 0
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
        let p = i * 16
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
        let st_len = b.items[p + 9]
        let tpl_len = b.items[p + 11]
        let a_start = b.items[p + 12]
        let a_cnt = b.items[p + 13]
        if st_len > 0 || tpl_len > 0 || a_cnt > 0 {
            jw_key_raw(w, "attributes")
            jw_begin_arr(w)
            if tpl_len > 0 {
                jw_begin_obj(w)
                jw_key_raw(w, "key"); jw_str(w, "log.template")
                jw_key_raw(w, "value")
                jw_begin_obj(w)
                jw_key_raw(w, "stringValue"); jw_str_bytes(w, b.text, b.items[p + 10], tpl_len)
                jw_end_obj(w)
                jw_end_obj(w)
            }
            if st_len > 0 {
                jw_begin_obj(w)
                jw_key_raw(w, "key"); jw_str(w, "exception.stacktrace")
                jw_key_raw(w, "value")
                jw_begin_obj(w)
                jw_key_raw(w, "stringValue"); jw_str_bytes(w, b.text, b.items[p + 8], st_len)
                jw_end_obj(w)
                jw_end_obj(w)
            }
            mut ai = 0
            while ai < a_cnt {
                let ab = (a_start + ai) * 6
                let kind = b.attrs[ab + 2]
                jw_begin_obj(w)
                jw_key_raw(w, "key"); jw_str_bytes(w, b.text, b.attrs[ab + 0], b.attrs[ab + 1])
                jw_key_raw(w, "value")
                jw_begin_obj(w)
                if kind == 1 {
                    jw_key_raw(w, "stringValue"); jw_str_bytes(w, b.text, b.attrs[ab + 3], b.attrs[ab + 4])
                } else if kind == 2 {
                    jw_key_raw(w, "intValue"); otel_write_i64_str(w, b.attrs[ab + 3])
                } else if kind == 3 {
                    jw_key_raw(w, "doubleValue"); jw_f64(w, b.attr_vals[b.attrs[ab + 5]])
                } else {
                    jw_key_raw(w, "boolValue"); jw_bool(w, b.attrs[ab + 3])
                }
                jw_end_obj(w)
                jw_end_obj(w)
                ai += 1
            }
            jw_end_arr(w)
        }
        jw_end_obj(w)
        i += 1
    }
    jw_end_arr(w)
    otel_write_resource_scope_ftr(w)
    return jw_err(w)
}
