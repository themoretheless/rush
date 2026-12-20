// log — Structured logging for Rush 0.1.0 (OpenTelemetry SeverityNumber levels, text & JSON formats).

pub mod async_log

// Severity levels aligned with OpenTelemetry SeverityNumber.
pub fn log_level_trace() -> int { return 1 }
pub fn log_level_debug() -> int { return 5 }
pub fn log_level_info() -> int { return 9 }
pub fn log_level_warn() -> int { return 13 }
pub fn log_level_error() -> int { return 17 }
pub fn log_level_fatal() -> int { return 21 }

pub fn log_fmt_text() -> int { return 0 }
pub fn log_fmt_json() -> int { return 1 }

pub fn log_level_name(level: int) -> str {
    if level >= 21 { return "FATAL" }
    if level >= 17 { return "ERROR" }
    if level >= 13 { return "WARN" }
    if level >= 9 { return "INFO" }
    if level >= 5 { return "DEBUG" }
    return "TRACE"
}

pub fn log_level_parse(s: str) -> int {
    let n = len(s)
    if n < 4 || n > 7 { return 9 }
    mut lvl = 9
    region {
        mut b = u8_buf(n + 2)
        u8_write_str(b, 0, s)
        mut i = 0
        while i < n {
            let ch = b[i]
            if ch >= 65 && ch <= 90 { b[i] = ch + 32 }
            i += 1
        }
        if n == 4 {
            if u8_eq(b, 0, 4, "info") != 0 { lvl = 9 }
            else if u8_eq(b, 0, 4, "warn") != 0 { lvl = 13 }
        } else if n == 5 {
            if u8_eq(b, 0, 5, "trace") != 0 { lvl = 1 }
            else if u8_eq(b, 0, 5, "debug") != 0 { lvl = 5 }
            else if u8_eq(b, 0, 5, "error") != 0 { lvl = 17 }
            else if u8_eq(b, 0, 5, "fatal") != 0 { lvl = 21 }
        } else if n == 7 {
            if u8_eq(b, 0, 7, "warning") != 0 { lvl = 13 }
        }
    }
    return lvl
}

struct Logger {
    fd: int,
    min_level: int,
    fmt: int,
    service: str,
    trace_id: str,
    span_id: str,
    out: u8_buf,
    // meta[0]=out_len, meta[1]=out_cap, meta[2]=emitted_count
    meta: i64_buf,
    jw: JsonWriter,
}

// fidx stride 6:
//   [0]=key_off, [1]=key_len, [2]=kind (1=str,2=int,3=f64,4=bool),
//   [3]=val_off_or_int, [4]=val_len, [5]=fval_slot
// meta[0]=text_used, meta[1]=field_count, meta[2]=field_cap, meta[3]=fval_count
struct LogEntry {
    level: int,
    time_ms: int,
    msg: str,
    fbuf: u8_buf,
    fidx: i64_buf,
    fvals: f64_buf,
    meta: i64_buf,
}

pub fn logger_new_fd(service: str, min_level: int, fmt: int, fd: int) -> Logger {
    mut m = i64_buf(4)
    m[0] = 0
    m[1] = 16384
    m[2] = 0
    return Logger {
        fd: fd,
        min_level: min_level,
        fmt: fmt,
        service: service,
        trace_id: "",
        span_id: "",
        out: u8_buf(16384),
        meta: m,
        jw: jw_new(8192, 16),
    }
}

pub fn logger_new(service: str, min_level: int, fmt: int) -> Logger {
    return logger_new_fd(service, min_level, fmt, 2)
}

pub fn logger_from_env(default_service: str) -> Logger {
    mut svc = io_env("OTEL_SERVICE_NAME")
    if len(svc) == 0 { svc = default_service }
    let lvl_str = io_env("RUSH_LOG_LEVEL")
    mut lvl = 9
    if len(lvl_str) > 0 { lvl = log_level_parse(lvl_str) }
    let fmt_str = io_env("RUSH_LOG_FORMAT")
    mut fmt = 0
    if len(fmt_str) == 4 {
        region {
            mut fb = u8_buf(6)
            u8_write_str(fb, 0, fmt_str)
            mut i = 0
            while i < 4 {
                let ch = fb[i]
                if ch >= 65 && ch <= 90 { fb[i] = ch + 32 }
                i += 1
            }
            if u8_eq(fb, 0, 4, "json") != 0 { fmt = 1 }
        }
    }
    return logger_new(svc, lvl, fmt)
}

pub fn logger_set_level(mut l: Logger, level: int) {
    l.min_level = level
}

pub fn logger_set_fd(mut l: Logger, fd: int) {
    l.fd = fd
}

pub fn logger_set_trace(mut l: Logger, trace_id: str, span_id: str) {
    l.trace_id = trace_id
    l.span_id = span_id
}

pub fn logger_clear_trace(mut l: Logger) {
    l.trace_id = ""
    l.span_id = ""
}

pub fn logger_buf_len(l: Logger) -> int { return l.meta[0] }
pub fn logger_emitted_count(l: Logger) -> int { return l.meta[2] }

pub fn logger_buf_reset(mut l: Logger) {
    l.meta[0] = 0
}

pub fn log_entry_new(level: int, msg: str) -> LogEntry {
    mut m = i64_buf(4)
    m[0] = 0
    m[1] = 0
    m[2] = 32
    m[3] = 0
    return LogEntry {
        level: level,
        time_ms: io_now_ms(),
        msg: msg,
        fbuf: u8_buf(4096),
        fidx: i64_buf(32 * 6),
        fvals: f64_buf(32),
        meta: m,
    }
}

/// Creates a structured log entry with a message template (e.g. `"Order {order_id} for {item}"`).
/// Placeholders are rendered from typed fields attached via `log_field_*`, while the raw
/// template and parameters remain stored separately for indexing and search.
pub fn log_tpl(level: int, template: str) -> LogEntry {
    return log_entry_new(level, template)
}

/// Computes a stable non-zero hash for a message template (returns `0` if empty).
pub fn log_template_hash(template: str) -> int {
    let n = len(template)
    if n <= 0 { return 0 }
    mut h = 0
    region {
        mut b = u8_buf(n + 2)
        u8_write_str(b, 0, template)
        h = u8_hash(b, 0, n)
    }
    return h
}

fn log_find_field(e: LogEntry, kbuf: u8_buf, k_off: int, k_len: int) -> int {
    let fc = e.meta[1]
    mut i = 0
    while i < fc {
        let b = i * 6
        if e.fidx[b + 1] == k_len && k_len > 0 {
            let fo = e.fidx[b + 0]
            mut eq = 1
            mut j = 0
            while j < k_len {
                if e.fbuf[fo + j] != kbuf[k_off + j] {
                    eq = 0
                    break
                }
                j += 1
            }
            if eq != 0 { return i }
        }
        i += 1
    }
    return -1
}

/// Renders `e.msg` template into `dst[0..cap)` by substituting `{name}` / `{name:spec}`
/// placeholders from `e`'s typed fields. Supports `{{` / `}}` escaping and preserves unknown
/// placeholders verbatim. Returns bytes written to `dst`.
pub fn log_render_template(e: LogEntry, mut dst: u8_buf, cap: int) -> int {
    let tl = len(e.msg)
    if tl <= 0 || cap <= 0 { return 0 }
    mut p = 0
    region {
        mut tbuf = u8_buf(tl + 2)
        u8_write_str(tbuf, 0, e.msg)
        mut i = 0
        while i < tl && p < cap {
            let ch = tbuf[i]
            if ch == 123 { // '{'
                if i + 1 < tl && tbuf[i + 1] == 123 {
                    dst[p] = 123; p += 1
                    i += 2
                } else {
                    mut close = i + 1
                    while close < tl && tbuf[close] != 125 { close += 1 }
                    if close < tl && close > i + 1 {
                        mut k_end = i + 1
                        while k_end < close && tbuf[k_end] != 58 { k_end += 1 }
                        let fidx = log_find_field(e, tbuf, i + 1, k_end - (i + 1))
                        if fidx >= 0 {
                            let b = fidx * 6
                            let kind = e.fidx[b + 2]
                            if kind == 1 {
                                p = log_buf_slice(dst, p, cap, e.fbuf, e.fidx[b + 3], e.fidx[b + 4])
                            } else if kind == 2 {
                                if p + 24 < cap { p += u8_write_int(dst, p, e.fidx[b + 3]) }
                            } else if kind == 3 {
                                p = log_append_f64_3(dst, p, cap, e.fvals[e.fidx[b + 5]])
                            } else {
                                if e.fidx[b + 3] != 0 { p = log_buf_str(dst, p, cap, "true") }
                                else { p = log_buf_str(dst, p, cap, "false") }
                            }
                        } else {
                            p = log_buf_slice(dst, p, cap, tbuf, i, close - i + 1)
                        }
                        i = close + 1
                    } else {
                        dst[p] = ch; p += 1
                        i += 1
                    }
                }
            } else if ch == 125 && i + 1 < tl && tbuf[i + 1] == 125 {
                dst[p] = 125; p += 1
                i += 2
            } else {
                dst[p] = ch; p += 1
                i += 1
            }
        }
    }
    return p
}

/// Renders `e.msg` template with `e`'s fields and returns the rendered string.
pub fn log_entry_rendered(e: LogEntry) -> str {
    let fc = e.meta[1]
    if fc == 0 && len(e.msg) == 0 { return "" }
    mut out = e.msg
    mut need = 0
    region {
        mut tbuf = u8_buf(len(e.msg) + 2)
        u8_write_str(tbuf, 0, e.msg)
        mut i = 0
        let tl = len(e.msg)
        while i < tl {
            if tbuf[i] == 123 || tbuf[i] == 125 { need = 1; break }
            i += 1
        }
    }
    if need != 0 {
        mut rb = u8_buf(4096)
        let rn = log_render_template(e, rb, 4096)
        out = io_string(rb, 0, rn)
    }
    return out
}

fn log_put_text(mut e: LogEntry, s: str) -> int {
    let n = len(s)
    if n <= 0 { return e.meta[0] }
    let used = e.meta[0]
    if used + n > 4096 { return -1 }
    u8_write_str(e.fbuf, used, s)
    e.meta[0] = used + n
    return used
}

pub fn log_field_str(mut e: LogEntry, key: str, val: str) -> int {
    let fc = e.meta[1]
    if fc >= e.meta[2] { return 0 }
    let saved_used = e.meta[0]
    let ko = log_put_text(e, key)
    if ko < 0 { return 0 }
    let vo = log_put_text(e, val)
    if vo < 0 {
        e.meta[0] = saved_used
        return 0
    }
    let b = fc * 6
    e.fidx[b + 0] = ko
    e.fidx[b + 1] = len(key)
    e.fidx[b + 2] = 1
    e.fidx[b + 3] = vo
    e.fidx[b + 4] = len(val)
    e.fidx[b + 5] = 0
    e.meta[1] = fc + 1
    return 1
}

pub fn log_field_int(mut e: LogEntry, key: str, val: int) -> int {
    let fc = e.meta[1]
    if fc >= e.meta[2] { return 0 }
    let ko = log_put_text(e, key)
    if ko < 0 { return 0 }
    let b = fc * 6
    e.fidx[b + 0] = ko
    e.fidx[b + 1] = len(key)
    e.fidx[b + 2] = 2
    e.fidx[b + 3] = val
    e.fidx[b + 4] = 0
    e.fidx[b + 5] = 0
    e.meta[1] = fc + 1
    return 1
}

pub fn log_field_f64(mut e: LogEntry, key: str, val: float) -> int {
    let fc = e.meta[1]
    if fc >= e.meta[2] { return 0 }
    let ko = log_put_text(e, key)
    if ko < 0 { return 0 }
    let fv = e.meta[3]
    e.fvals[fv] = val
    e.meta[3] = fv + 1
    let b = fc * 6
    e.fidx[b + 0] = ko
    e.fidx[b + 1] = len(key)
    e.fidx[b + 2] = 3
    e.fidx[b + 3] = 0
    e.fidx[b + 4] = 0
    e.fidx[b + 5] = fv
    e.meta[1] = fc + 1
    return 1
}

pub fn log_field_bool(mut e: LogEntry, key: str, val: int) -> int {
    let fc = e.meta[1]
    if fc >= e.meta[2] { return 0 }
    let ko = log_put_text(e, key)
    if ko < 0 { return 0 }
    let b = fc * 6
    e.fidx[b + 0] = ko
    e.fidx[b + 1] = len(key)
    e.fidx[b + 2] = 4
    if val != 0 { e.fidx[b + 3] = 1 } else { e.fidx[b + 3] = 0 }
    e.fidx[b + 4] = 0
    e.fidx[b + 5] = 0
    e.meta[1] = fc + 1
    return 1
}

// Captures and symbolicates the current call stack into `"exception.stacktrace"`.
pub fn log_field_stack(mut e: LogEntry, max_frames: int) -> int {
    mut mf = max_frames
    if mf <= 0 { return 0 }
    if mf > 32 { mf = 32 }
    mut res = 0
    region {
        mut pcs = i64_buf(32)
        let n = capture_pcs(pcs, 0, mf)
        if n > 0 {
            mut out = u8_buf(2048)
            let bn = symbolicate_pcs(pcs, 0, n, out, 0, 2048)
            if bn > 0 {
                res = log_field_str(e, "exception.stacktrace", io_string(out, 0, bn))
            }
        }
    }
    return res
}

fn log_sink_bytes(mut l: Logger, src: u8_buf, n: int) {
    if l.fd >= 0 {
        mut sent = 0
        while sent < n {
            let wn = io_write(l.fd, src, sent, n - sent)
            if wn <= 0 { break }
            sent += wn
        }
    } else {
        let used = l.meta[0]
        let cap = l.meta[1]
        if used + n <= cap {
            buf_copy(l.out, used, src, 0, n)
            l.meta[0] = used + n
        }
    }
}

fn log_append_f64_3(mut dst: u8_buf, pos0: int, cap: int, v: float) -> int {
    mut p = pos0
    if p + 32 >= cap { return p }
    if v != v {
        return log_buf_str(dst, p, cap, "NaN")
    }
    mut x = v
    if x < 0.0 {
        dst[p] = 45
        p += 1
        x = -x
    }
    if x > 0.0 && x * 0.5 == x {
        return log_buf_str(dst, p, cap, "Inf")
    }
    mut w = int(x)
    mut f = int((x - float(w)) * 1000.0 + 0.5)
    if f >= 1000 {
        w += 1
        f -= 1000
    }
    p += u8_write_int(dst, p, w)
    dst[p] = 46; p += 1
    dst[p] = 48 + (f / 100); p += 1
    dst[p] = 48 + ((f / 10) % 10); p += 1
    dst[p] = 48 + (f % 10); p += 1
    return p
}

fn log_buf_str(mut dst: u8_buf, p: int, cap: int, s: str) -> int {
    let n = len(s)
    if n <= 0 || p + n >= cap { return p }
    u8_write_str(dst, p, s)
    return p + n
}

fn log_buf_slice(mut dst: u8_buf, p: int, cap: int, src: u8_buf, off: int, n: int) -> int {
    if n <= 0 || p + n >= cap { return p }
    buf_copy(dst, p, src, off, n)
    return p + n
}

// A text record is exactly one line: CR and LF inside the message, service, trace ids,
// field keys or field values are written as spaces, so logged data cannot start a new record.
fn log_text_one_line(mut dst: u8_buf, n: int) {
    mut i = 0
    while i < n {
        let ch = dst[i]
        if ch == 10 || ch == 13 { dst[i] = 32 }
        i += 1
    }
}

fn log_format_text_hdr(l: Logger, level: int, time_ms: int, msg: str, mut dst: u8_buf, cap: int) -> int {
    mut p = 0
    if p + 4 >= cap { return 0 }
    dst[p] = 91; p += 1
    if p + 24 < cap { p += u8_write_int(dst, p, time_ms) }
    if p + 2 < cap { dst[p] = 93; dst[p + 1] = 32; p += 2 }
    p = log_buf_str(dst, p, cap, log_level_name(level))
    if len(l.service) > 0 {
        if p + 1 < cap { dst[p] = 32; p += 1 }
        p = log_buf_str(dst, p, cap, l.service)
    }
    if len(l.trace_id) > 0 || len(l.span_id) > 0 {
        p = log_buf_str(dst, p, cap, " [trace=")
        p = log_buf_str(dst, p, cap, l.trace_id)
        if len(l.span_id) > 0 {
            p = log_buf_str(dst, p, cap, " span=")
            p = log_buf_str(dst, p, cap, l.span_id)
        }
        p = log_buf_str(dst, p, cap, "]")
    }
    if p + 1 < cap { dst[p] = 32; p += 1 }
    p = log_buf_str(dst, p, cap, msg)
    return p
}

fn log_format_text(l: Logger, e: LogEntry, mut dst: u8_buf, cap: int) -> int {
    let rendered = log_entry_rendered(e)
    mut p = log_format_text_hdr(l, e.level, e.time_ms, rendered, dst, cap)
    let fc = e.meta[1]
    mut i = 0
    while i < fc {
        let b = i * 6
        if p + 2 < cap { dst[p] = 32; p += 1 }
        p = log_buf_slice(dst, p, cap, e.fbuf, e.fidx[b + 0], e.fidx[b + 1])
        if p + 1 < cap { dst[p] = 61; p += 1 }
        let kind = e.fidx[b + 2]
        if kind == 1 {
            p = log_buf_slice(dst, p, cap, e.fbuf, e.fidx[b + 3], e.fidx[b + 4])
        } else if kind == 2 {
            if p + 24 < cap { p += u8_write_int(dst, p, e.fidx[b + 3]) }
        } else if kind == 3 {
            p = log_append_f64_3(dst, p, cap, e.fvals[e.fidx[b + 5]])
        } else {
            if e.fidx[b + 3] != 0 { p = log_buf_str(dst, p, cap, "true") }
            else { p = log_buf_str(dst, p, cap, "false") }
        }
        i += 1
    }
    log_text_one_line(dst, p)
    if p < cap { dst[p] = 10; p += 1 }
    return p
}

fn log_format_json_hdr(mut l: Logger, level: int, time_ms: int, msg: str) {
    jw_reset(l.jw)
    jw_begin_obj(l.jw)
    jw_key_raw(l.jw, "time_ms"); jw_i64(l.jw, time_ms)
    jw_key_raw(l.jw, "level"); jw_str(l.jw, log_level_name(level))
    jw_key_raw(l.jw, "severity"); jw_i64(l.jw, level)
    jw_key_raw(l.jw, "service"); jw_str(l.jw, l.service)
    if len(l.trace_id) > 0 {
        jw_key_raw(l.jw, "trace_id"); jw_str(l.jw, l.trace_id)
    }
    if len(l.span_id) > 0 {
        jw_key_raw(l.jw, "span_id"); jw_str(l.jw, l.span_id)
    }
    jw_key_raw(l.jw, "message"); jw_str(l.jw, msg)
}

fn log_format_json(mut l: Logger, e: LogEntry) -> int {
    let rendered = log_entry_rendered(e)
    log_format_json_hdr(l, e.level, e.time_ms, rendered)
    jw_key_raw(l.jw, "template"); jw_str(l.jw, e.msg)
    jw_key_raw(l.jw, "template_hash"); jw_i64(l.jw, log_template_hash(e.msg))
    let fc = e.meta[1]
    if fc > 0 {
        jw_key_raw(l.jw, "fields")
        jw_begin_obj(l.jw)
        mut i = 0
        while i < fc {
            let b = i * 6
            jw_key_bytes(l.jw, e.fbuf, e.fidx[b + 0], e.fidx[b + 1])
            let kind = e.fidx[b + 2]
            if kind == 1 {
                jw_str_bytes(l.jw, e.fbuf, e.fidx[b + 3], e.fidx[b + 4])
            } else if kind == 2 {
                jw_i64(l.jw, e.fidx[b + 3])
            } else if kind == 3 {
                jw_f64(l.jw, e.fvals[e.fidx[b + 5]])
            } else {
                jw_bool(l.jw, e.fidx[b + 3])
            }
            i += 1
        }
        jw_end_obj(l.jw)
    }
    jw_end_obj(l.jw)
    jw_newline(l.jw)
    return jw_len(l.jw)
}

pub fn log_write_entry(mut l: Logger, e: LogEntry) -> int {
    if e.level < l.min_level { return 0 }
    if l.fmt == 1 {
        let n = log_format_json(l, e)
        if jw_err(l.jw) != 0 { return 0 }
        log_sink_bytes(l, l.jw.buf, n)
    } else {
        let n = log_format_text(l, e, l.jw.buf, l.jw.cap)
        log_sink_bytes(l, l.jw.buf, n)
    }
    l.meta[2] = l.meta[2] + 1
    return 1
}

pub fn log_emit(mut l: Logger, level: int, msg: str) -> int {
    if level < l.min_level { return 0 }
    let now = io_now_ms()
    if l.fmt == 1 {
        log_format_json_hdr(l, level, now, msg)
        jw_end_obj(l.jw)
        jw_newline(l.jw)
        if jw_err(l.jw) != 0 { return 0 }
        log_sink_bytes(l, l.jw.buf, jw_len(l.jw))
    } else {
        mut p = log_format_text_hdr(l, level, now, msg, l.jw.buf, l.jw.cap)
        log_text_one_line(l.jw.buf, p)
        if p < l.jw.cap { l.jw.buf[p] = 10; p += 1 }
        log_sink_bytes(l, l.jw.buf, p)
    }
    l.meta[2] = l.meta[2] + 1
    return 1
}

pub fn log_trace(mut l: Logger, msg: str) -> int { return log_emit(l, 1, msg) }
pub fn log_debug(mut l: Logger, msg: str) -> int { return log_emit(l, 5, msg) }
pub fn log_info(mut l: Logger, msg: str) -> int { return log_emit(l, 9, msg) }
pub fn log_warn(mut l: Logger, msg: str) -> int { return log_emit(l, 13, msg) }
pub fn log_error(mut l: Logger, msg: str) -> int { return log_emit(l, 17, msg) }
pub fn log_fatal(mut l: Logger, msg: str) -> int { return log_emit(l, 21, msg) }
