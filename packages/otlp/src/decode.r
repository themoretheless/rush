// Zero-alloc OTLP/HTTP JSON decoders built on JsonTape (`json`).

// items stride 16:
//   [0..1]=service, [2..3]=scope, [4..5]=trace_id, [6..7]=span_id,
//   [8..9]=parent_span_id, [10..11]=name, [12]=start_ns, [13]=end_ns, [14]=status (1=OK,2=ERR), [15]=kind
// extras stride 4:
//   [0..1]=error_msg, [2..3]=stacktrace
struct OtlpDecodedSpans {
    meta: i64_buf, // [0]=count, [1]=cap, [2]=text_used, [3]=text_cap, [4]=err
    text: u8_buf,
    items: i64_buf,
    extras: i64_buf,
}

// items stride 12:
//   [0..1]=service, [2..3]=scope, [4..5]=level, [6..7]=body, [8]=time_ms, [9]=severity_num, [10..11]=trace_id
// extras stride 8:
//   [0..1]=span_id, [2..3]=stacktrace, [4..5]=log.template, [6..7]=params_json
struct OtlpDecodedLogs {
    meta: i64_buf, // [0]=count, [1]=cap, [2]=text_used, [3]=text_cap, [4]=err
    text: u8_buf,
    items: i64_buf,
    extras: i64_buf,
}

// items stride 8:
//   [0..1]=service, [2..3]=name, [4..5]=unit, [6]=time_ms, [7]=kind (1=gauge,2=sum)
struct OtlpDecodedMetrics {
    meta: i64_buf, // [0]=count, [1]=cap, [2]=text_used, [3]=text_cap, [4]=err
    text: u8_buf,
    items: i64_buf,
    vals: f64_buf,
}

pub fn otlp_decoded_spans_new(cap: int) -> OtlpDecodedSpans {
    mut m = i64_buf(8)
    m[1] = cap
    m[3] = 262144
    return OtlpDecodedSpans { meta: m, text: u8_buf(262144), items: i64_buf(cap * 16), extras: i64_buf(cap * 4) }
}

pub fn otlp_decoded_logs_new(cap: int) -> OtlpDecodedLogs {
    mut m = i64_buf(8)
    m[1] = cap
    m[3] = 262144
    return OtlpDecodedLogs { meta: m, text: u8_buf(262144), items: i64_buf(cap * 12), extras: i64_buf(cap * 8) }
}

pub fn otlp_decoded_metrics_new(cap: int) -> OtlpDecodedMetrics {
    mut m = i64_buf(8)
    m[1] = cap
    m[3] = 131072
    return OtlpDecodedMetrics { meta: m, text: u8_buf(131072), items: i64_buf(cap * 8), vals: f64_buf(cap) }
}

fn otlp_arena_put_lit(mut dst: u8_buf, mut meta: i64_buf, s: str, mut out_pair: i64_buf) {
    let n = len(s)
    let used = meta[2]
    if n <= 0 || used + n > meta[3] {
        out_pair[0] = 0
        out_pair[1] = 0
        return 0
    }
    u8_write_str(dst, used, s)
    meta[2] = used + n
    out_pair[0] = used
    out_pair[1] = n
    return n
}

fn otlp_arena_put_tape_str(src: u8_buf, t: JsonTape, idx: int, mut dst: u8_buf, mut meta: i64_buf, mut out_pair: i64_buf) {
    if idx < 0 {
        out_pair[0] = 0
        out_pair[1] = 0
        return 0
    }
    let k = json_tape_kind(t, idx)
    if k != 6 && k != 7 {
        out_pair[0] = 0
        out_pair[1] = 0
        return 0
    }
    let slen = t.b[idx]
    let used = meta[2]
    if slen <= 0 || used + slen > meta[3] {
        out_pair[0] = 0
        out_pair[1] = 0
        return 0
    }
    let copied = json_tape_copy_str(src, t, idx, dst, used)
    meta[2] = used + copied
    out_pair[0] = used
    out_pair[1] = copied
    return copied
}

fn otlp_parse_dec_i64(buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return 0 }
    mut i = off
    let end = off + n
    mut neg = 0
    if buf[i] == 45 { neg = 1; i += 1 }
    mut acc = 0
    while i < end {
        let ch = buf[i]
        if ch >= 48 && ch <= 57 {
            acc = acc * 10 + (ch - 48)
            i += 1
        } else {
            break
        }
    }
    if neg != 0 { return -acc }
    return acc
}

fn otlp_tape_i64(src: u8_buf, t: JsonTape, idx: int) -> int {
    if idx < 0 { return 0 }
    let k = json_tape_kind(t, idx)
    if k == 4 { return json_tape_i64(t, idx) }
    if k == 5 { return int(json_tape_f64(t, idx)) }
    if k == 6 { return otlp_parse_dec_i64(src, t.a[idx], t.b[idx]) }
    if k == 7 { return otlp_parse_dec_i64(t.scratch, t.a[idx], t.b[idx]) }
    return 0
}

fn otlp_tape_f64(src: u8_buf, t: JsonTape, idx: int) -> float {
    if idx < 0 { return 0.0 }
    let k = json_tape_kind(t, idx)
    if k == 5 || k == 4 { return json_tape_f64(t, idx) }
    return float(otlp_tape_i64(src, t, idx))
}

fn otlp_extract_service_name(src: u8_buf, t: JsonTape, res_wrapper: int, mut dst: u8_buf, mut meta: i64_buf, mut out_pair: i64_buf) {
    let res_obj = json_tape_obj_get(src, t, res_wrapper, "resource")
    if res_obj >= 0 && json_tape_kind(t, res_obj) == 8 {
        let attrs = json_tape_obj_get(src, t, res_obj, "attributes")
        if attrs >= 0 && json_tape_kind(t, attrs) == 10 {
            let end_idx = t.a[attrs]
            mut cur = attrs + 1
            while cur < end_idx {
                if json_tape_kind(t, cur) == 8 {
                    let k_idx = json_tape_obj_get(src, t, cur, "key")
                    if k_idx >= 0 && json_tape_str_eq(src, t, k_idx, "service.name") != 0 {
                        let v_obj = json_tape_obj_get(src, t, cur, "value")
                        if v_obj >= 0 && json_tape_kind(t, v_obj) == 8 {
                            let sv = json_tape_obj_get(src, t, v_obj, "stringValue")
                            if sv >= 0 {
                                otlp_arena_put_tape_str(src, t, sv, dst, meta, out_pair)
                                if out_pair[1] > 0 { return 1 }
                            }
                        }
                    }
                }
                cur = json_tape_next(t, cur)
            }
        }
    }
    otlp_arena_put_lit(dst, meta, "otlp", out_pair)
    return 0
}

fn otlp_extract_scope_name(src: u8_buf, t: JsonTape, scope_wrapper: int, mut dst: u8_buf, mut meta: i64_buf, mut out_pair: i64_buf) {
    let sc = json_tape_obj_get(src, t, scope_wrapper, "scope")
    if sc >= 0 && json_tape_kind(t, sc) == 8 {
        let nm = json_tape_obj_get(src, t, sc, "name")
        if nm >= 0 {
            otlp_arena_put_tape_str(src, t, nm, dst, meta, out_pair)
            return out_pair[1]
        }
    }
    out_pair[0] = 0
    out_pair[1] = 0
    return 0
}

fn otlp_find_attr_str(src: u8_buf, t: JsonTape, obj_idx: int, attr_key: str, mut dst: u8_buf, mut meta: i64_buf, mut out_pair: i64_buf) -> int {
    out_pair[0] = 0
    out_pair[1] = 0
    if obj_idx < 0 || json_tape_kind(t, obj_idx) != 8 { return 0 }
    let attrs = json_tape_obj_get(src, t, obj_idx, "attributes")
    if attrs < 0 || json_tape_kind(t, attrs) != 10 { return 0 }
    let end_idx = t.a[attrs]
    mut cur = attrs + 1
    while cur < end_idx {
        if json_tape_kind(t, cur) == 8 {
            let k_idx = json_tape_obj_get(src, t, cur, "key")
            if k_idx >= 0 && json_tape_str_eq(src, t, k_idx, attr_key) != 0 {
                let v_obj = json_tape_obj_get(src, t, cur, "value")
                if v_obj >= 0 && json_tape_kind(t, v_obj) == 8 {
                    let sv = json_tape_obj_get(src, t, v_obj, "stringValue")
                    if sv >= 0 {
                        otlp_arena_put_tape_str(src, t, sv, dst, meta, out_pair)
                        if out_pair[1] > 0 { return 1 }
                    }
                }
            }
        }
        cur = json_tape_next(t, cur)
    }
    return 0
}

fn otlp_decode_one_span(src: u8_buf, t: JsonTape, sp_obj: int, svc_pair: i64_buf, sc_pair: i64_buf, mut out: OtlpDecodedSpans, mut pair: i64_buf) -> int {
    let idx = out.meta[0]
    if idx >= out.meta[1] { return 0 }
    let base = idx * 16
    let eb = idx * 4

    out.items[base + 0] = svc_pair[0]; out.items[base + 1] = svc_pair[1]
    out.items[base + 2] = sc_pair[0];  out.items[base + 3] = sc_pair[1]

    otlp_arena_put_tape_str(src, t, json_tape_obj_get(src, t, sp_obj, "traceId"), out.text, out.meta, pair)
    out.items[base + 4] = pair[0]; out.items[base + 5] = pair[1]

    otlp_arena_put_tape_str(src, t, json_tape_obj_get(src, t, sp_obj, "spanId"), out.text, out.meta, pair)
    out.items[base + 6] = pair[0]; out.items[base + 7] = pair[1]

    otlp_arena_put_tape_str(src, t, json_tape_obj_get(src, t, sp_obj, "parentSpanId"), out.text, out.meta, pair)
    out.items[base + 8] = pair[0]; out.items[base + 9] = pair[1]

    otlp_arena_put_tape_str(src, t, json_tape_obj_get(src, t, sp_obj, "name"), out.text, out.meta, pair)
    out.items[base + 10] = pair[0]; out.items[base + 11] = pair[1]

    out.items[base + 12] = otlp_tape_i64(src, t, json_tape_obj_get(src, t, sp_obj, "startTimeUnixNano"))
    out.items[base + 13] = otlp_tape_i64(src, t, json_tape_obj_get(src, t, sp_obj, "endTimeUnixNano"))

    mut status = 1
    out.extras[eb + 0] = 0; out.extras[eb + 1] = 0
    out.extras[eb + 2] = 0; out.extras[eb + 3] = 0
    let st_obj = json_tape_obj_get(src, t, sp_obj, "status")
    if st_obj >= 0 && json_tape_kind(t, st_obj) == 8 {
        if otlp_tape_i64(src, t, json_tape_obj_get(src, t, st_obj, "code")) == 2 {
            status = 2
        }
        let sm_idx = json_tape_obj_get(src, t, st_obj, "message")
        if sm_idx >= 0 {
            otlp_arena_put_tape_str(src, t, sm_idx, out.text, out.meta, pair)
            out.extras[eb + 0] = pair[0]; out.extras[eb + 1] = pair[1]
        }
    }
    if out.extras[eb + 1] == 0 {
        if otlp_find_attr_str(src, t, sp_obj, "exception.message", out.text, out.meta, pair) != 0 {
            out.extras[eb + 0] = pair[0]; out.extras[eb + 1] = pair[1]
        }
    }
    if otlp_find_attr_str(src, t, sp_obj, "exception.stacktrace", out.text, out.meta, pair) != 0 {
        out.extras[eb + 2] = pair[0]; out.extras[eb + 3] = pair[1]
    } else if otlp_find_attr_str(src, t, sp_obj, "code.stacktrace", out.text, out.meta, pair) != 0 {
        out.extras[eb + 2] = pair[0]; out.extras[eb + 3] = pair[1]
    }
    let evs = json_tape_obj_get(src, t, sp_obj, "events")
    if evs >= 0 && json_tape_kind(t, evs) == 10 {
        let ev_end = t.a[evs]
        mut ei = evs + 1
        while ei < ev_end {
            if json_tape_kind(t, ei) == 8 {
                let enm = json_tape_obj_get(src, t, ei, "name")
                if enm >= 0 && json_tape_str_eq(src, t, enm, "exception") != 0 {
                    if out.extras[eb + 1] == 0 && otlp_find_attr_str(src, t, ei, "exception.message", out.text, out.meta, pair) != 0 {
                        out.extras[eb + 0] = pair[0]; out.extras[eb + 1] = pair[1]
                    }
                    if out.extras[eb + 3] == 0 && otlp_find_attr_str(src, t, ei, "exception.stacktrace", out.text, out.meta, pair) != 0 {
                        out.extras[eb + 2] = pair[0]; out.extras[eb + 3] = pair[1]
                    }
                }
            }
            ei = json_tape_next(t, ei)
        }
    }
    out.items[base + 14] = status
    out.items[base + 15] = otlp_tape_i64(src, t, json_tape_obj_get(src, t, sp_obj, "kind"))
    out.meta[0] = idx + 1
    return 1
}

pub fn otlp_decode_traces(src: u8_buf, off: int, n: int, mut out: OtlpDecodedSpans) -> int {
    out.meta[0] = 0; out.meta[2] = 0; out.meta[4] = 0
    if n <= 0 { out.meta[4] = 1; return -1 }
    mut added = 0
    mut err = 0
    region {
        mut t = json_tape_new(4096, 128, 16384, 32)
        let rc = json_parse_tape(src, off, off + n, t)
        if rc != 0 || json_tape_err(t) != 0 || json_tape_len(t) == 0 || json_tape_kind(t, 0) != 8 {
            err = 1
        } else {
            let rs = json_tape_obj_get(src, t, 0, "resourceSpans")
            if rs >= 0 && json_tape_kind(t, rs) == 10 {
                mut svc_pair = i64_buf(2)
                mut sc_pair = i64_buf(2)
                mut pair = i64_buf(2)
                let rs_end = t.a[rs]
                mut ri = rs + 1
                while ri < rs_end {
                    if json_tape_kind(t, ri) == 8 {
                        otlp_extract_service_name(src, t, ri, out.text, out.meta, svc_pair)
                        let ss = json_tape_obj_get(src, t, ri, "scopeSpans")
                        if ss >= 0 && json_tape_kind(t, ss) == 10 {
                            let ss_end = t.a[ss]
                            mut si = ss + 1
                            while si < ss_end {
                                if json_tape_kind(t, si) == 8 {
                                    otlp_extract_scope_name(src, t, si, out.text, out.meta, sc_pair)
                                    let spans = json_tape_obj_get(src, t, si, "spans")
                                    if spans >= 0 && json_tape_kind(t, spans) == 10 {
                                        let sp_end = t.a[spans]
                                        mut pi = spans + 1
                                        while pi < sp_end {
                                            if json_tape_kind(t, pi) == 8 {
                                                added += otlp_decode_one_span(src, t, pi, svc_pair, sc_pair, out, pair)
                                            }
                                            pi = json_tape_next(t, pi)
                                        }
                                    }
                                }
                                si = json_tape_next(t, si)
                            }
                        }
                    }
                    ri = json_tape_next(t, ri)
                }
            }
        }
    }
    if err != 0 { out.meta[4] = 1; return -1 }
    return added
}

fn otlp_extract_log_params_json(src: u8_buf, t: JsonTape, lr_obj: int, mut dst: u8_buf, mut meta: i64_buf, mut out_pair: i64_buf) -> int {
    out_pair[0] = 0
    out_pair[1] = 0
    if lr_obj < 0 || json_tape_kind(t, lr_obj) != 8 { return 0 }
    let attrs = json_tape_obj_get(src, t, lr_obj, "attributes")
    if attrs < 0 || json_tape_kind(t, attrs) != 10 { return 0 }
    mut found = 0
    region {
        // An escaped byte takes at most six
        mut text = 0
        for i in irange(attrs, t.a[attrs]) {
            if t.kinds[i] == 6 || t.kinds[i] == 7 { text += t.b[i] }
        }
        mut pw = jw_new(16384 + text * 6, 8)
        jw_begin_obj(pw)
        mut kbuf = u8_buf(512)
        mut vbuf = u8_buf(2048)
        let end_idx = t.a[attrs]
        mut cur = attrs + 1
        while cur < end_idx {
            if json_tape_kind(t, cur) == 8 {
                let k_idx = json_tape_obj_get(src, t, cur, "key")
                let v_obj = json_tape_obj_get(src, t, cur, "value")
                if k_idx >= 0 && v_obj >= 0 && json_tape_kind(t, v_obj) == 8 {
                    let is_meta = if json_tape_str_eq(src, t, k_idx, "log.template") != 0 ||
                                     json_tape_str_eq(src, t, k_idx, "exception.stacktrace") != 0 ||
                                     json_tape_str_eq(src, t, k_idx, "code.stacktrace") != 0 { 1 } else { 0 }
                    if is_meta == 0 {
                        if t.b[k_idx] > len(kbuf) { kbuf = u8_buf(t.b[k_idx]) }
                        let kn = json_tape_copy_str(src, t, k_idx, kbuf, 0)
                        if kn > 0 {
                            let sv = json_tape_obj_get(src, t, v_obj, "stringValue")
                            let iv = json_tape_obj_get(src, t, v_obj, "intValue")
                            let dv = json_tape_obj_get(src, t, v_obj, "doubleValue")
                            let bv = json_tape_obj_get(src, t, v_obj, "boolValue")
                            if sv >= 0 {
                                if t.b[sv] > len(vbuf) { vbuf = u8_buf(t.b[sv]) }
                                let vn = json_tape_copy_str(src, t, sv, vbuf, 0)
                                jw_key_bytes(pw, kbuf, 0, kn)
                                jw_str_bytes(pw, vbuf, 0, vn)
                                found += 1
                            } else if iv >= 0 {
                                jw_key_bytes(pw, kbuf, 0, kn)
                                jw_i64(pw, otlp_tape_i64(src, t, iv))
                                found += 1
                            } else if dv >= 0 {
                                jw_key_bytes(pw, kbuf, 0, kn)
                                jw_f64(pw, otlp_tape_f64(src, t, dv))
                                found += 1
                            } else if bv >= 0 {
                                jw_key_bytes(pw, kbuf, 0, kn)
                                jw_bool(pw, json_tape_bool(t, bv))
                                found += 1
                            }
                        }
                    }
                }
            }
            cur = json_tape_next(t, cur)
        }
        jw_end_obj(pw)
        if found > 0 && jw_err(pw) == 0 {
            let plen = jw_len(pw)
            let used = meta[2]
            if plen > 0 && used + plen <= meta[3] {
                buf_copy(dst, used, pw.buf, 0, plen)
                meta[2] = used + plen
                out_pair[0] = used
                out_pair[1] = plen
            }
        }
    }
    return found
}

fn otlp_decode_one_log(src: u8_buf, t: JsonTape, lr_obj: int, svc_pair: i64_buf, sc_pair: i64_buf, mut out: OtlpDecodedLogs, mut pair: i64_buf) -> int {
    let idx = out.meta[0]
    if idx >= out.meta[1] { return 0 }
    let base = idx * 12

    out.items[base + 0] = svc_pair[0]; out.items[base + 1] = svc_pair[1]
    out.items[base + 2] = sc_pair[0];  out.items[base + 3] = sc_pair[1]

    let sev_num = otlp_tape_i64(src, t, json_tape_obj_get(src, t, lr_obj, "severityNumber"))
    let sev_txt = json_tape_obj_get(src, t, lr_obj, "severityText")
    if sev_txt >= 0 && (json_tape_kind(t, sev_txt) == 6 || json_tape_kind(t, sev_txt) == 7) && t.b[sev_txt] > 0 {
        otlp_arena_put_tape_str(src, t, sev_txt, out.text, out.meta, pair)
    } else {
        otlp_arena_put_lit(out.text, out.meta, log_level_name(sev_num), pair)
    }
    out.items[base + 4] = pair[0]; out.items[base + 5] = pair[1]

    let body = json_tape_obj_get(src, t, lr_obj, "body")
    pair[0] = 0; pair[1] = 0
    if body >= 0 {
        let bk = json_tape_kind(t, body)
        if bk == 8 {
            otlp_arena_put_tape_str(src, t, json_tape_obj_get(src, t, body, "stringValue"), out.text, out.meta, pair)
        } else if bk == 6 || bk == 7 {
            otlp_arena_put_tape_str(src, t, body, out.text, out.meta, pair)
        }
    }
    out.items[base + 6] = pair[0]; out.items[base + 7] = pair[1]

    let t_ns = otlp_tape_i64(src, t, json_tape_obj_get(src, t, lr_obj, "timeUnixNano"))
    out.items[base + 8] = t_ns / 1000000
    out.items[base + 9] = sev_num

    otlp_arena_put_tape_str(src, t, json_tape_obj_get(src, t, lr_obj, "traceId"), out.text, out.meta, pair)
    out.items[base + 10] = pair[0]; out.items[base + 11] = pair[1]

    let eb = idx * 8
    otlp_arena_put_tape_str(src, t, json_tape_obj_get(src, t, lr_obj, "spanId"), out.text, out.meta, pair)
    out.extras[eb + 0] = pair[0]; out.extras[eb + 1] = pair[1]
    if otlp_find_attr_str(src, t, lr_obj, "exception.stacktrace", out.text, out.meta, pair) != 0 {
        out.extras[eb + 2] = pair[0]; out.extras[eb + 3] = pair[1]
    } else if otlp_find_attr_str(src, t, lr_obj, "code.stacktrace", out.text, out.meta, pair) != 0 {
        out.extras[eb + 2] = pair[0]; out.extras[eb + 3] = pair[1]
    } else {
        out.extras[eb + 2] = 0; out.extras[eb + 3] = 0
    }
    if otlp_find_attr_str(src, t, lr_obj, "log.template", out.text, out.meta, pair) != 0 {
        out.extras[eb + 4] = pair[0]; out.extras[eb + 5] = pair[1]
    } else {
        out.extras[eb + 4] = 0; out.extras[eb + 5] = 0
    }
    otlp_extract_log_params_json(src, t, lr_obj, out.text, out.meta, pair)
    out.extras[eb + 6] = pair[0]; out.extras[eb + 7] = pair[1]

    out.meta[0] = idx + 1
    return 1
}

pub fn otlp_decode_logs(src: u8_buf, off: int, n: int, mut out: OtlpDecodedLogs) -> int {
    out.meta[0] = 0; out.meta[2] = 0; out.meta[4] = 0
    if n <= 0 { out.meta[4] = 1; return -1 }
    mut added = 0
    mut err = 0
    region {
        mut t = json_tape_new(4096, 128, 16384, 32)
        let rc = json_parse_tape(src, off, off + n, t)
        if rc != 0 || json_tape_err(t) != 0 || json_tape_len(t) == 0 || json_tape_kind(t, 0) != 8 {
            err = 1
        } else {
            let rl = json_tape_obj_get(src, t, 0, "resourceLogs")
            if rl >= 0 && json_tape_kind(t, rl) == 10 {
                mut svc_pair = i64_buf(2)
                mut sc_pair = i64_buf(2)
                mut pair = i64_buf(2)
                let rl_end = t.a[rl]
                mut ri = rl + 1
                while ri < rl_end {
                    if json_tape_kind(t, ri) == 8 {
                        otlp_extract_service_name(src, t, ri, out.text, out.meta, svc_pair)
                        let sl = json_tape_obj_get(src, t, ri, "scopeLogs")
                        if sl >= 0 && json_tape_kind(t, sl) == 10 {
                            let sl_end = t.a[sl]
                            mut si = sl + 1
                            while si < sl_end {
                                if json_tape_kind(t, si) == 8 {
                                    otlp_extract_scope_name(src, t, si, out.text, out.meta, sc_pair)
                                    let recs = json_tape_obj_get(src, t, si, "logRecords")
                                    if recs >= 0 && json_tape_kind(t, recs) == 10 {
                                        let r_end = t.a[recs]
                                        mut pi = recs + 1
                                        while pi < r_end {
                                            if json_tape_kind(t, pi) == 8 {
                                                added += otlp_decode_one_log(src, t, pi, svc_pair, sc_pair, out, pair)
                                            }
                                            pi = json_tape_next(t, pi)
                                        }
                                    }
                                }
                                si = json_tape_next(t, si)
                            }
                        }
                    }
                    ri = json_tape_next(t, ri)
                }
            }
        }
    }
    if err != 0 { out.meta[4] = 1; return -1 }
    return added
}

fn otlp_decode_one_metric(src: u8_buf, t: JsonTape, m_obj: int, svc_pair: i64_buf, mut out: OtlpDecodedMetrics, mut name_pair: i64_buf, mut unit_pair: i64_buf) -> int {
    otlp_arena_put_tape_str(src, t, json_tape_obj_get(src, t, m_obj, "name"), out.text, out.meta, name_pair)
    otlp_arena_put_tape_str(src, t, json_tape_obj_get(src, t, m_obj, "unit"), out.text, out.meta, unit_pair)

    mut kind = 1
    mut holder = json_tape_obj_get(src, t, m_obj, "gauge")
    if holder < 0 || json_tape_kind(t, holder) != 8 {
        holder = json_tape_obj_get(src, t, m_obj, "sum")
        kind = 2
    }
    if holder < 0 || json_tape_kind(t, holder) != 8 { return 0 }
    let dps = json_tape_obj_get(src, t, holder, "dataPoints")
    if dps < 0 || json_tape_kind(t, dps) != 10 { return 0 }

    mut added = 0
    let dp_end = t.a[dps]
    mut di = dps + 1
    while di < dp_end {
        if json_tape_kind(t, di) == 8 {
            let idx = out.meta[0]
            if idx < out.meta[1] {
                let base = idx * 8
                out.items[base + 0] = svc_pair[0];  out.items[base + 1] = svc_pair[1]
                out.items[base + 2] = name_pair[0]; out.items[base + 3] = name_pair[1]
                out.items[base + 4] = unit_pair[0]; out.items[base + 5] = unit_pair[1]
                let t_ns = otlp_tape_i64(src, t, json_tape_obj_get(src, t, di, "timeUnixNano"))
                out.items[base + 6] = t_ns / 1000000
                out.items[base + 7] = kind
                let d_idx = json_tape_obj_get(src, t, di, "asDouble")
                if d_idx >= 0 {
                    out.vals[idx] = otlp_tape_f64(src, t, d_idx)
                } else {
                    out.vals[idx] = float(otlp_tape_i64(src, t, json_tape_obj_get(src, t, di, "asInt")))
                }
                out.meta[0] = idx + 1
                added += 1
            }
        }
        di = json_tape_next(t, di)
    }
    return added
}

pub fn otlp_decode_metrics(src: u8_buf, off: int, n: int, mut out: OtlpDecodedMetrics) -> int {
    out.meta[0] = 0; out.meta[2] = 0; out.meta[4] = 0
    if n <= 0 { out.meta[4] = 1; return -1 }
    mut added = 0
    mut err = 0
    region {
        mut t = json_tape_new(4096, 256, 16384, 32)
        let rc = json_parse_tape(src, off, off + n, t)
        if rc != 0 || json_tape_err(t) != 0 || json_tape_len(t) == 0 || json_tape_kind(t, 0) != 8 {
            err = 1
        } else {
            let rm = json_tape_obj_get(src, t, 0, "resourceMetrics")
            if rm >= 0 && json_tape_kind(t, rm) == 10 {
                mut svc_pair = i64_buf(2)
                mut name_pair = i64_buf(2)
                mut unit_pair = i64_buf(2)
                let rm_end = t.a[rm]
                mut ri = rm + 1
                while ri < rm_end {
                    if json_tape_kind(t, ri) == 8 {
                        otlp_extract_service_name(src, t, ri, out.text, out.meta, svc_pair)
                        let sm = json_tape_obj_get(src, t, ri, "scopeMetrics")
                        if sm >= 0 && json_tape_kind(t, sm) == 10 {
                            let sm_end = t.a[sm]
                            mut si = sm + 1
                            while si < sm_end {
                                if json_tape_kind(t, si) == 8 {
                                    let ms = json_tape_obj_get(src, t, si, "metrics")
                                    if ms >= 0 && json_tape_kind(t, ms) == 10 {
                                        let m_end = t.a[ms]
                                        mut mi = ms + 1
                                        while mi < m_end {
                                            if json_tape_kind(t, mi) == 8 {
                                                added += otlp_decode_one_metric(src, t, mi, svc_pair, out, name_pair, unit_pair)
                                            }
                                            mi = json_tape_next(t, mi)
                                        }
                                    }
                                }
                                si = json_tape_next(t, si)
                            }
                        }
                    }
                    ri = json_tape_next(t, ri)
                }
            }
        }
    }
    if err != 0 { out.meta[4] = 1; return -1 }
    return added
}
