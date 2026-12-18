// OpenTelemetry Meter (gauge, monotonic sum/counter) with OTLP/HTTP JSON (`resourceMetrics`) encoder.

pub fn otel_metric_gauge() -> int { return 1 }
pub fn otel_metric_sum() -> int { return 2 }

// items stride 8:
//   [0..1]=name, [2..3]=unit, [4]=kind (1=gauge, 2=sum), [5]=time_unix_ns
// meta: [0]=text_used, [1]=text_cap, [2]=count, [3]=cap
struct OtelMeter {
    service: str,
    scope_name: str,
    version: str,
    text: u8_buf,
    items: i64_buf,
    vals: f64_buf,
    meta: i64_buf,
}

pub fn otel_meter_new(service: str) -> OtelMeter {
    mut m = i64_buf(4)
    m[0] = 0
    m[1] = 131072
    m[2] = 0
    m[3] = 256
    return OtelMeter {
        service: service,
        scope_name: "rush-otlp",
        version: "0.2.0",
        text: u8_buf(131072),
        items: i64_buf(256 * 8),
        vals: f64_buf(256),
        meta: m,
    }
}

pub fn otel_meter_count(m: OtelMeter) -> int { return m.meta[2] }

pub fn otel_meter_clear(mut m: OtelMeter) {
    m.meta[0] = 0
    m.meta[2] = 0
}

fn otel_meter_put_str(mut m: OtelMeter, s: str) -> int {
    let n = len(s)
    if n <= 0 { return m.meta[0] }
    let used = m.meta[0]
    if used + n > m.meta[1] { return -1 }
    u8_write_str(m.text, used, s)
    m.meta[0] = used + n
    return used
}

fn otel_meter_add(mut m: OtelMeter, kind: int, name: str, unit: str, val: float) -> int {
    let idx = m.meta[2]
    if idx >= m.meta[3] { return -1 }
    let no = otel_meter_put_str(m, name)
    let uo = otel_meter_put_str(m, unit)
    if no < 0 || uo < 0 { return -1 }
    let b = idx * 8
    m.items[b + 0] = no; m.items[b + 1] = len(name)
    m.items[b + 2] = uo; m.items[b + 3] = len(unit)
    m.items[b + 4] = kind
    m.items[b + 5] = io_now_ms() * 1000000
    m.vals[idx] = val
    m.meta[2] = idx + 1
    return idx + 1
}

pub fn otel_gauge_set(mut m: OtelMeter, name: str, unit: str, val: float) -> int {
    return otel_meter_add(m, 1, name, unit, val)
}

pub fn otel_counter_add(mut m: OtelMeter, name: str, unit: str, val: float) -> int {
    return otel_meter_add(m, 2, name, unit, val)
}

pub fn otel_encode_metrics_json(m: OtelMeter, mut w: JsonWriter) -> int {
    jw_reset(w)
    otel_write_resource_scope_hdr(w, "resourceMetrics", "scopeMetrics", m.service, m.scope_name, m.version)
    jw_key_raw(w, "metrics")
    jw_begin_arr(w)
    let count = m.meta[2]
    mut i = 0
    while i < count {
        let b = i * 8
        let kind = m.items[b + 4]
        jw_begin_obj(w)
        jw_key_raw(w, "name"); jw_str_bytes(w, m.text, m.items[b + 0], m.items[b + 1])
        if m.items[b + 3] > 0 {
            jw_key_raw(w, "unit"); jw_str_bytes(w, m.text, m.items[b + 2], m.items[b + 3])
        }
        if kind == 2 {
            jw_key_raw(w, "sum")
            jw_begin_obj(w)
            jw_key_raw(w, "isMonotonic"); jw_bool(w, 1)
            jw_key_raw(w, "aggregationTemporality"); jw_i64(w, 2)
        } else {
            jw_key_raw(w, "gauge")
            jw_begin_obj(w)
        }
        jw_key_raw(w, "dataPoints")
        jw_begin_arr(w)
        jw_begin_obj(w)
        jw_key_raw(w, "timeUnixNano"); otel_write_i64_str(w, m.items[b + 5])
        jw_key_raw(w, "asDouble"); jw_f64(w, m.vals[i])
        jw_end_obj(w)
        jw_end_arr(w)
        jw_end_obj(w)
        jw_end_obj(w)
        i += 1
    }
    jw_end_arr(w)
    otel_write_resource_scope_ftr(w)
    return jw_err(w)
}
