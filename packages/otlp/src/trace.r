// OpenTelemetry Span & Tracer with OTLP/HTTP JSON (`resourceSpans`) encoder.

pub fn otel_span_kind_internal() -> int { return 1 }
pub fn otel_span_kind_server() -> int { return 2 }
pub fn otel_span_kind_client() -> int { return 3 }
pub fn otel_span_kind_producer() -> int { return 4 }
pub fn otel_span_kind_consumer() -> int { return 5 }

pub fn otel_status_unset() -> int { return 0 }
pub fn otel_status_ok() -> int { return 1 }
pub fn otel_status_error() -> int { return 2 }

// attr_idx stride 6:
//   [0]=key_off, [1]=key_len, [2]=kind (1=str, 2=int), [3]=val_off_or_int, [4]=val_len, [5]=reserved
// attr_meta[0]=text_used, attr_meta[1]=attr_count, attr_meta[2]=attr_cap
struct OtelSpan {
    trace_id: str,
    span_id: str,
    parent_span_id: str,
    name: str,
    kind: int,
    start_ns: int,
    start_mono: int,
    attr_buf: u8_buf,
    attr_idx: i64_buf,
    attr_meta: i64_buf,
}

// spans stride 18:
//   [0..1]=trace_id, [2..3]=span_id, [4..5]=parent_span_id, [6..7]=name,
//   [8]=kind, [9]=start_ns, [10]=end_ns, [11]=status,
//   [12..13]=status_msg, [14]=attr_start, [15]=attr_count
// attrs stride 6:
//   [0..1]=key, [2]=kind (1=str, 2=int), [3]=val_off_or_int, [4]=val_len, [5]=reserved
// meta: [0]=text_used, [1]=text_cap, [2]=span_count, [3]=span_cap, [4]=attr_count, [5]=attr_cap
struct OtelTracer {
    service: str,
    scope_name: str,
    version: str,
    text: u8_buf,
    spans: i64_buf,
    attrs: i64_buf,
    meta: i64_buf,
}

pub fn otel_tracer_new(service: str) -> OtelTracer {
    mut m = i64_buf(8)
    m[0] = 0
    m[1] = 262144
    m[2] = 0
    m[3] = 256
    m[4] = 0
    m[5] = 2048
    return OtelTracer {
        service: service,
        scope_name: "rush-otlp",
        version: "0.2.0",
        text: u8_buf(262144),
        spans: i64_buf(256 * 18),
        attrs: i64_buf(2048 * 6),
        meta: m,
    }
}

pub fn otel_tracer_count(tr: OtelTracer) -> int { return tr.meta[2] }

pub fn otel_tracer_clear(mut tr: OtelTracer) {
    tr.meta[0] = 0
    tr.meta[2] = 0
    tr.meta[4] = 0
}

fn otel_make_span(trace_id: str, parent_id: str, name: str, kind: int) -> OtelSpan {
    mut am = i64_buf(4)
    am[0] = 0
    am[1] = 0
    am[2] = 32
    return OtelSpan {
        trace_id: trace_id,
        span_id: otel_new_span_id(),
        parent_span_id: parent_id,
        name: name,
        kind: kind,
        start_ns: io_now_ms() * 1000000,
        start_mono: clock_ns(),
        attr_buf: u8_buf(4096),
        attr_idx: i64_buf(32 * 6),
        attr_meta: am,
    }
}

pub fn otel_span_start(name: str, kind: int) -> OtelSpan {
    return otel_make_span(otel_new_trace_id(), "", name, kind)
}

pub fn otel_span_child(parent: OtelSpan, name: str, kind: int) -> OtelSpan {
    return otel_make_span(parent.trace_id, parent.span_id, name, kind)
}

pub fn otel_span_from_traceparent(tp: str, name: str, kind: int) -> OtelSpan {
    let ctx = otel_parse_traceparent(tp)
    if ctx.valid != 0 {
        return otel_make_span(ctx.trace_id, ctx.span_id, name, kind)
    }
    return otel_span_start(name, kind)
}

pub fn otel_span_traceparent(sp: OtelSpan) -> str {
    return otel_format_traceparent(sp.trace_id, sp.span_id, 1)
}

fn otel_span_put_attr_text(mut sp: OtelSpan, s: str) -> int {
    let n = len(s)
    let used = sp.attr_meta[0]
    if used + n > 4096 { return -1 }
    if n > 0 { u8_write_str(sp.attr_buf, used, s) }
    sp.attr_meta[0] = used + n
    return used
}

pub fn otel_span_attr_str(mut sp: OtelSpan, key: str, val: str) -> int {
    let c = sp.attr_meta[1]
    if c >= sp.attr_meta[2] { return 0 }
    let saved_used = sp.attr_meta[0]
    let ko = otel_span_put_attr_text(sp, key)
    if ko < 0 { return 0 }
    let vo = otel_span_put_attr_text(sp, val)
    if vo < 0 {
        sp.attr_meta[0] = saved_used
        return 0
    }
    let b = c * 6
    sp.attr_idx[b + 0] = ko
    sp.attr_idx[b + 1] = len(key)
    sp.attr_idx[b + 2] = 1
    sp.attr_idx[b + 3] = vo
    sp.attr_idx[b + 4] = len(val)
    sp.attr_idx[b + 5] = 0
    sp.attr_meta[1] = c + 1
    return 1
}

pub fn otel_span_attr_int(mut sp: OtelSpan, key: str, val: int) -> int {
    let c = sp.attr_meta[1]
    if c >= sp.attr_meta[2] { return 0 }
    let ko = otel_span_put_attr_text(sp, key)
    if ko < 0 { return 0 }
    let b = c * 6
    sp.attr_idx[b + 0] = ko
    sp.attr_idx[b + 1] = len(key)
    sp.attr_idx[b + 2] = 2
    sp.attr_idx[b + 3] = val
    sp.attr_idx[b + 4] = 0
    sp.attr_idx[b + 5] = 0
    sp.attr_meta[1] = c + 1
    return 1
}

// Records OTel semantic exception attributes (`exception.type`, `exception.message`, `exception.stacktrace`).
pub fn otel_span_record_error_stack(mut sp: OtelSpan, err_type: str, err_msg: str, stacktrace: str) -> int {
    mut ok = 1
    if len(err_type) > 0 {
        if otel_span_attr_str(sp, "exception.type", err_type) == 0 { ok = 0 }
    }
    if len(err_msg) > 0 {
        if otel_span_attr_str(sp, "exception.message", err_msg) == 0 { ok = 0 }
    }
    if len(stacktrace) > 0 {
        if otel_span_attr_str(sp, "exception.stacktrace", stacktrace) == 0 { ok = 0 }
    }
    return ok
}

// Captures & symbolicates the current call stack and attaches OTel exception attributes to `sp`.
pub fn otel_span_record_error(mut sp: OtelSpan, err_type: str, err_msg: str) -> int {
    mut pcs = i64_buf(24)
    let n = capture_pcs(pcs, 0, 24)
    mut st = ""
    if n > 0 {
        mut out = u8_buf(2048)
        let bn = symbolicate_pcs(pcs, 0, n, out, 0, 2048)
        if bn > 0 {
            st = io_string(out, 0, bn)
        }
    }
    return otel_span_record_error_stack(sp, err_type, err_msg, st)
}

// Non-blocking async OTLP error span submission (captures raw PCs on caller thread).
pub fn otel_async_span_error(c: SentryClient, sp: OtelSpan, err_type: str, err_msg: str) -> int {
    return otel_async_span_err(c, sp.trace_id, sp.span_id, sp.parent_span_id, sp.name, err_type, err_msg, sp.start_ns)
}

fn otel_tr_put_bytes(mut tr: OtelTracer, src: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return tr.meta[0] }
    let used = tr.meta[0]
    if used + n > tr.meta[1] { return -1 }
    buf_copy(tr.text, used, src, off, n)
    tr.meta[0] = used + n
    return used
}

pub fn otel_span_end(mut tr: OtelTracer, sp: OtelSpan, status: int, status_msg: str) -> int {
    let idx = tr.meta[2]
    if idx >= tr.meta[3] { return -1 }
    mut dt = clock_ns() - sp.start_mono
    if dt < 1 { dt = 1 }
    let end_ns = sp.start_ns + dt

    let saved_used = tr.meta[0]
    let to = otel_arena_put_str(tr.text, tr.meta, sp.trace_id)
    let so = otel_arena_put_str(tr.text, tr.meta, sp.span_id)
    let po = otel_arena_put_str(tr.text, tr.meta, sp.parent_span_id)
    let no = otel_arena_put_str(tr.text, tr.meta, sp.name)
    let mo = otel_arena_put_str(tr.text, tr.meta, status_msg)
    if to < 0 || so < 0 || po < 0 || no < 0 || mo < 0 {
        tr.meta[0] = saved_used
        return -1
    }

    let attr_start = tr.meta[4]
    let n_attrs = sp.attr_meta[1]
    mut copied = 0
    mut i = 0
    while i < n_attrs {
        let ac = tr.meta[4]
        if ac >= tr.meta[5] { break }
        let sb = i * 6
        let ko = otel_tr_put_bytes(tr, sp.attr_buf, sp.attr_idx[sb + 0], sp.attr_idx[sb + 1])
        if ko < 0 { break }
        let kind = sp.attr_idx[sb + 2]
        mut vval = sp.attr_idx[sb + 3]
        if kind == 1 {
            vval = otel_tr_put_bytes(tr, sp.attr_buf, sp.attr_idx[sb + 3], sp.attr_idx[sb + 4])
            if vval < 0 { break }
        }
        let db = ac * 6
        tr.attrs[db + 0] = ko
        tr.attrs[db + 1] = sp.attr_idx[sb + 1]
        tr.attrs[db + 2] = kind
        tr.attrs[db + 3] = vval
        tr.attrs[db + 4] = sp.attr_idx[sb + 4]
        tr.attrs[db + 5] = 0
        tr.meta[4] = ac + 1
        copied += 1
        i += 1
    }

    let b = idx * 18
    tr.spans[b + 0] = to; tr.spans[b + 1] = len(sp.trace_id)
    tr.spans[b + 2] = so; tr.spans[b + 3] = len(sp.span_id)
    tr.spans[b + 4] = po; tr.spans[b + 5] = len(sp.parent_span_id)
    tr.spans[b + 6] = no; tr.spans[b + 7] = len(sp.name)
    tr.spans[b + 8] = sp.kind
    tr.spans[b + 9] = sp.start_ns
    tr.spans[b + 10] = end_ns
    tr.spans[b + 11] = status
    tr.spans[b + 12] = mo; tr.spans[b + 13] = len(status_msg)
    tr.spans[b + 14] = attr_start
    tr.spans[b + 15] = copied
    tr.meta[2] = idx + 1
    return idx + 1
}

pub fn otel_encode_traces_json(tr: OtelTracer, mut w: JsonWriter) -> int {
    jw_reset(w)
    otel_write_resource_scope_hdr(w, "resourceSpans", "scopeSpans", tr.service, tr.scope_name, tr.version)
    jw_key_raw(w, "spans")
    jw_begin_arr(w)
    let count = tr.meta[2]
    mut i = 0
    while i < count {
        let b = i * 18
        jw_begin_obj(w)
        jw_key_raw(w, "traceId"); jw_str_bytes(w, tr.text, tr.spans[b + 0], tr.spans[b + 1])
        jw_key_raw(w, "spanId"); jw_str_bytes(w, tr.text, tr.spans[b + 2], tr.spans[b + 3])
        if tr.spans[b + 5] > 0 {
            jw_key_raw(w, "parentSpanId"); jw_str_bytes(w, tr.text, tr.spans[b + 4], tr.spans[b + 5])
        }
        jw_key_raw(w, "name"); jw_str_bytes(w, tr.text, tr.spans[b + 6], tr.spans[b + 7])
        jw_key_raw(w, "kind"); jw_i64(w, tr.spans[b + 8])
        jw_key_raw(w, "startTimeUnixNano"); otel_write_i64_str(w, tr.spans[b + 9])
        jw_key_raw(w, "endTimeUnixNano"); otel_write_i64_str(w, tr.spans[b + 10])
        let ac = tr.spans[b + 15]
        if ac > 0 {
            let a0 = tr.spans[b + 14]
            jw_key_raw(w, "attributes")
            jw_begin_arr(w)
            mut k = 0
            while k < ac {
                let ab = (a0 + k) * 6
                jw_begin_obj(w)
                jw_key_raw(w, "key"); jw_str_bytes(w, tr.text, tr.attrs[ab + 0], tr.attrs[ab + 1])
                jw_key_raw(w, "value")
                jw_begin_obj(w)
                if tr.attrs[ab + 2] == 1 {
                    jw_key_raw(w, "stringValue"); jw_str_bytes(w, tr.text, tr.attrs[ab + 3], tr.attrs[ab + 4])
                } else {
                    jw_key_raw(w, "intValue"); otel_write_i64_str(w, tr.attrs[ab + 3])
                }
                jw_end_obj(w)
                jw_end_obj(w)
                k += 1
            }
            jw_end_arr(w)
        }
        jw_key_raw(w, "status")
        jw_begin_obj(w)
        jw_key_raw(w, "code"); jw_i64(w, tr.spans[b + 11])
        if tr.spans[b + 13] > 0 {
            jw_key_raw(w, "message"); jw_str_bytes(w, tr.text, tr.spans[b + 12], tr.spans[b + 13])
        }
        jw_end_obj(w)
        jw_end_obj(w)
        i += 1
    }
    jw_end_arr(w)
    otel_write_resource_scope_ftr(w)
    return jw_err(w)
}
