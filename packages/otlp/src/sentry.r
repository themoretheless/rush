// Non-blocking Sentry SDK + async OTLP error exporter for Rush 0.1.0.
// Supports DSN parsing, SentryScope (release/env/user/tags/extra/breadcrumbs ring),
// Sentry Envelopes (event/session), and deferred PC symbolication on a detached worker.

struct SentryDsn {
    valid: int,
    scheme: str,
    public_key: str,
    host: str,
    port: int,
    project_id: str,
}

fn _sd_parse_u16(buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 || n > 5 { return -1 }
    mut acc = 0
    mut i = 0
    while i < n {
        let ch = buf[off + i]
        if ch < 48 || ch > 57 { return -1 }
        acc = acc * 10 + (ch - 48)
        i += 1
    }
    if acc <= 0 || acc > 65535 { return -1 }
    return acc
}

pub fn sentry_parse_dsn(dsn: str) -> SentryDsn {
    let n = len(dsn)
    if n < 12 || n > 512 {
        return SentryDsn { valid: 0, scheme: "", public_key: "", host: "", port: 0, project_id: "" }
    }
    mut out = SentryDsn { valid: 0, scheme: "", public_key: "", host: "", port: 0, project_id: "" }
    mut b = u8_buf(n + 4)
    u8_write_str(b, 0, dsn)
    mut p = 0
    mut scheme = "http"
    mut def_port = 80
    if n > 7 && u8_eq(b, 0, 7, "http://") != 0 {
        p = 7
        scheme = "http"
        def_port = 80
    } else if n > 8 && u8_eq(b, 0, 8, "https://") != 0 {
        p = 8
        scheme = "https"
        def_port = 443
    } else {
        p = -1
    }
    if p >= 0 {
        let at = u8_find_byte(b, p, n, 64) // '@'
        if at > p {
            mut key_end = at
            let kcol = u8_find_byte(b, p, at, 58) // optional ':secret'
            if kcol > p && kcol < at { key_end = kcol }
            let pub_key = io_string(b, p, key_end - p)
            let hp = at + 1
            let sl = u8_find_byte(b, hp, n, 47) // '/'
            if sl > hp && sl + 1 < n {
                mut host_end = sl
                mut port = def_port
                mut bad_port = 0
                let hcol = u8_find_byte(b, hp, sl, 58)
                if hcol > hp && hcol < sl {
                    host_end = hcol
                    let pt = _sd_parse_u16(b, hcol + 1, sl - (hcol + 1))
                    if pt < 0 { bad_port = 1 } else { port = pt }
                }
                mut proj_start = sl + 1
                mut proj_end = n
                let qm = u8_find_byte(b, proj_start, n, 63)
                if qm >= proj_start { proj_end = qm }
                while proj_end > proj_start && b[proj_end - 1] == 47 {
                    proj_end -= 1
                }
                if bad_port == 0 && host_end > hp && proj_end > proj_start {
                    out = SentryDsn {
                        valid: 1,
                        scheme: scheme,
                        public_key: pub_key,
                        host: io_string(b, hp, host_end - hp),
                        port: port,
                        project_id: io_string(b, proj_start, proj_end - proj_start),
                    }
                }
            }
        }
    }
    return out
}

pub fn sentry_dsn_from_env() -> SentryDsn {
    let raw = io_env("SENTRY_DSN")
    if len(raw) > 0 {
        return sentry_parse_dsn(raw)
    }
    let hub = io_env("RUSH_HUB_URL")
    if len(hub) > 0 {
        let ep = otel_parse_endpoint(hub)
        if ep.valid != 0 {
            return SentryDsn {
                valid: 1,
                scheme: "http",
                public_key: "rush",
                host: ep.host,
                port: ep.port,
                project_id: "1",
            }
        }
    }
    return SentryDsn { valid: 0, scheme: "", public_key: "", host: "", port: 0, project_id: "" }
}

// Scope: release, env, server_name, user, tags[16], extra[16], breadcrumbs ring[32].
// meta: [0]=tags_used, [1]=tags_cnt, [2]=extra_used, [3]=extra_cnt, [4]=bc_used, [5]=bc_cnt, [6]=bc_head
struct SentryScope {
    release: str,
    environment: str,
    server_name: str,
    user_id: str,
    user_email: str,
    user_username: str,
    tags_buf: u8_buf,
    tags_idx: i64_buf,
    extra_buf: u8_buf,
    extra_idx: i64_buf,
    bc_buf: u8_buf,
    bc_idx: i64_buf,
    meta: i64_buf,
}

pub fn sentry_scope_new(release: str, env: str) -> SentryScope {
    return SentryScope {
        release: release,
        environment: env,
        server_name: "",
        user_id: "",
        user_email: "",
        user_username: "",
        tags_buf: u8_buf(2048),
        tags_idx: i64_buf(16 * 4),
        extra_buf: u8_buf(2048),
        extra_idx: i64_buf(16 * 4),
        bc_buf: u8_buf(4096),
        bc_idx: i64_buf(32 * 8),
        meta: i64_buf(8),
    }
}

pub fn sentry_scope_set_user(mut sc: SentryScope, id: str, email: str, username: str) -> int {
    sc.user_id = id
    sc.user_email = email
    sc.user_username = username
    return 1
}

pub fn sentry_scope_set_server(mut sc: SentryScope, name: str) -> int {
    sc.server_name = name
    return 1
}

pub fn sentry_scope_set_tag(mut sc: SentryScope, key: str, val: str) -> int {
    let kl = len(key)
    let vl = len(val)
    if kl <= 0 { return 0 }
    let cnt = sc.meta[1]
    if cnt >= 16 { return 0 }
    let used = sc.meta[0]
    if used + kl + vl > 2048 { return 0 }
    u8_write_str(sc.tags_buf, used, key)
    if vl > 0 { u8_write_str(sc.tags_buf, used + kl, val) }
    let b = cnt * 4
    sc.tags_idx[b + 0] = used
    sc.tags_idx[b + 1] = kl
    sc.tags_idx[b + 2] = used + kl
    sc.tags_idx[b + 3] = vl
    sc.meta[0] = used + kl + vl
    sc.meta[1] = cnt + 1
    return 1
}

pub fn sentry_scope_set_extra(mut sc: SentryScope, key: str, val: str) -> int {
    let kl = len(key)
    let vl = len(val)
    if kl <= 0 { return 0 }
    let cnt = sc.meta[3]
    if cnt >= 16 { return 0 }
    let used = sc.meta[2]
    if used + kl + vl > 2048 { return 0 }
    u8_write_str(sc.extra_buf, used, key)
    if vl > 0 { u8_write_str(sc.extra_buf, used + kl, val) }
    let b = cnt * 4
    sc.extra_idx[b + 0] = used
    sc.extra_idx[b + 1] = kl
    sc.extra_idx[b + 2] = used + kl
    sc.extra_idx[b + 3] = vl
    sc.meta[2] = used + kl + vl
    sc.meta[3] = cnt + 1
    return 1
}

pub fn sentry_scope_add_breadcrumb(mut sc: SentryScope, category: str, message: str, level: str) -> int {
    let cl = len(category)
    let ml = len(message)
    let ll = len(level)
    let need = cl + ml + ll
    if need <= 0 || need > 1024 { return 0 }
    mut used = sc.meta[4]
    if used + need > 4096 { used = 0 }
    if cl > 0 { u8_write_str(sc.bc_buf, used, category) }
    if ml > 0 { u8_write_str(sc.bc_buf, used + cl, message) }
    if ll > 0 { u8_write_str(sc.bc_buf, used + cl + ml, level) }
    let head = sc.meta[6]
    let slot = head % 32
    let b = slot * 8
    sc.bc_idx[b + 0] = used
    sc.bc_idx[b + 1] = cl
    sc.bc_idx[b + 2] = used + cl
    sc.bc_idx[b + 3] = ml
    sc.bc_idx[b + 4] = used + cl + ml
    sc.bc_idx[b + 5] = ll
    sc.bc_idx[b + 6] = io_now_ms()
    sc.bc_idx[b + 7] = 0
    sc.meta[4] = used + need
    sc.meta[6] = head + 1
    if sc.meta[5] < 32 { sc.meta[5] = sc.meta[5] + 1 }
    return 1
}

fn _se_encode_scope_frag(sc: SentryScope, mut dst: u8_buf, off: int, cap: int) -> int {
    mut len_out = 0
    region {
        mut w = jw_new(cap, 16)
        jw_begin_obj(w)
        if sc.meta[1] > 0 {
            jw_key_raw(w, "tags")
            jw_begin_obj(w)
            mut i = 0
            while i < sc.meta[1] {
                let b = i * 4
                jw_key_bytes(w, sc.tags_buf, sc.tags_idx[b + 0], sc.tags_idx[b + 1])
                jw_str_bytes(w, sc.tags_buf, sc.tags_idx[b + 2], sc.tags_idx[b + 3])
                i += 1
            }
            jw_end_obj(w)
        }
        if sc.meta[3] > 0 {
            jw_key_raw(w, "extra")
            jw_begin_obj(w)
            mut i = 0
            while i < sc.meta[3] {
                let b = i * 4
                jw_key_bytes(w, sc.extra_buf, sc.extra_idx[b + 0], sc.extra_idx[b + 1])
                jw_str_bytes(w, sc.extra_buf, sc.extra_idx[b + 2], sc.extra_idx[b + 3])
                i += 1
            }
            jw_end_obj(w)
        }
        let bc_cnt = sc.meta[5]
        if bc_cnt > 0 {
            jw_key_raw(w, "breadcrumbs")
            jw_begin_obj(w)
            jw_key_raw(w, "values")
            jw_begin_arr(w)
            let head = sc.meta[6]
            mut start = 0
            if head > 32 { start = head - 32 }
            mut k = start
            while k < head {
                let b = (k % 32) * 8
                jw_begin_obj(w)
                jw_key_raw(w, "category"); jw_str_bytes(w, sc.bc_buf, sc.bc_idx[b + 0], sc.bc_idx[b + 1])
                jw_key_raw(w, "message"); jw_str_bytes(w, sc.bc_buf, sc.bc_idx[b + 2], sc.bc_idx[b + 3])
                if sc.bc_idx[b + 5] > 0 {
                    jw_key_raw(w, "level"); jw_str_bytes(w, sc.bc_buf, sc.bc_idx[b + 4], sc.bc_idx[b + 5])
                } else {
                    jw_key_raw(w, "level"); jw_str(w, "info")
                }
                jw_key_raw(w, "timestamp"); jw_i64(w, sc.bc_idx[b + 6] / 1000)
                jw_end_obj(w)
                k += 1
            }
            jw_end_arr(w)
            jw_end_obj(w)
        }
        jw_end_obj(w)
        if jw_err(w) == 0 {
            let n = jw_len(w)
            if n > 2 && n <= cap {
                buf_copy(dst, off, w.buf, 0, n)
                len_out = n
            }
        }
    }
    return len_out
}

// Non-blocking Sentry + async OTLP error client.
struct SentryArena {
    slot_meta: i64_buf,
    slot_text: u8_buf,
    slot_pcs: i64_buf,
}

struct SentryClient {
    dsn_valid: int,
    dsn_key: str,
    dsn_host: str,
    dsn_port: int,
    dsn_project: str,
    service: str,
    release: str,
    environment: str,
    cap: int,
    flush_ms: int,
    timeout_ms: int,
    free_ch: chan,
    ready_ch: chan,
    arena: Mutex<SentryArena>,
    dropped: atomic_i64,
    sent: atomic_i64,
    failed: atomic_i64,
    closed: atomic_i64,
    flush_req: atomic_i64,
    flush_done: atomic_i64,
    worker_done: atomic_i64,
}

fn _se_copy_trunc(mut dst: u8_buf, off: int, s: str, max_n: int) -> int {
    mut n = len(s)
    if n > max_n { n = max_n }
    if n > 0 { u8_write_str(dst, off, s) }
    return n
}

fn _se_write_hex64(mut dst: u8_buf, off: int, val: int) -> int {
    let hex = "0123456789abcdef"
    mut tmp = u8_buf(16)
    u8_write_str(tmp, 0, hex)
    mut i = 0
    while i < 16 {
        let shift = (15 - i) * 4
        let nib = (val >> shift) & 15
        dst[off + i] = tmp[nib]
        i += 1
    }
    return 16
}

fn _se_write_addr_json(mut w: JsonWriter, pc: int) {
    mut ab = u8_buf(20)
    ab[0] = 48
    ab[1] = 120
    _se_write_hex64(ab, 2, pc)
    jw_str_bytes(w, ab, 0, 18)
}

fn _se_build_auth_hdr(pub_key: str) -> str {
    mut b = u8_buf(256)
    mut p = u8_write_str(b, 0, "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=")
    if len(pub_key) > 0 && len(pub_key) < 120 {
        p += u8_write_str(b, p, pub_key)
    }
    p += u8_write_str(b, p, ", sentry_client=rush-sentry/0.2.0")
    return io_string(b, 0, p)
}

fn _se_build_api_path(proj: str, suffix: str) -> str {
    mut b = u8_buf(256)
    mut p = u8_write_str(b, 0, "/api/")
    if len(proj) > 0 && len(proj) < 120 {
        p += u8_write_str(b, p, proj)
    }
    p += u8_write_str(b, p, suffix)
    return io_string(b, 0, p)
}

fn _se_build_envelope(item_type: str, ev_id: str, payload: u8_buf, plen: int, mut out: u8_buf, out_cap: int) -> int {
    mut env_hdr = jw_new(512, 8)
    jw_begin_obj(env_hdr)
    if len(ev_id) > 0 {
        jw_key_raw(env_hdr, "event_id"); jw_str(env_hdr, ev_id)
    }
    jw_key_raw(env_hdr, "sdk")
    jw_begin_obj(env_hdr)
    jw_key_raw(env_hdr, "name"); jw_str(env_hdr, "rush-sentry")
    jw_key_raw(env_hdr, "version"); jw_str(env_hdr, "0.2.0")
    jw_end_obj(env_hdr)
    jw_end_obj(env_hdr)

    mut item_hdr = jw_new(256, 4)
    jw_begin_obj(item_hdr)
    jw_key_raw(item_hdr, "type"); jw_str(item_hdr, item_type)
    jw_key_raw(item_hdr, "length"); jw_i64(item_hdr, plen)
    jw_end_obj(item_hdr)

    let eh = jw_len(env_hdr)
    let ih = jw_len(item_hdr)
    if eh + 1 + ih + 1 + plen + 1 > out_cap { return -1 }
    mut p = 0
    buf_copy(out, p, env_hdr.buf, 0, eh); p += eh
    out[p] = 10; p += 1
    buf_copy(out, p, item_hdr.buf, 0, ih); p += ih
    out[p] = 10; p += 1
    buf_copy(out, p, payload, 0, plen); p += plen
    out[p] = 10; p += 1
    return p
}

fn _se_encode_event(c: SentryClient, loc_meta: i64_buf, loc_text: u8_buf, loc_pcs: i64_buf, ev_id: str, mut w: JsonWriter) -> int {
    let ts_ms = loc_meta[1]
    let pc_n = loc_meta[2]
    let p6 = loc_meta[6]
    let et_len = p6 & 65535
    let em_len = (p6 >> 16) & 65535
    let lv_len = (p6 >> 32) & 65535
    let fp_len = (p6 >> 48) & 65535
    let p7 = loc_meta[7]
    let tr_len = p7 & 65535
    let sp_len = (p7 >> 16) & 65535
    let p8 = loc_meta[8]
    let rel_len = p8 & 65535
    let env_len = (p8 >> 16) & 65535
    let srv_len = (p8 >> 32) & 65535
    let uid_len = (p8 >> 48) & 65535
    let p9 = loc_meta[9]
    let uem_len = p9 & 65535
    let unm_len = (p9 >> 16) & 65535
    let sc_len = (p9 >> 32) & 65535

    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "event_id"); jw_str(w, ev_id)
    jw_key_raw(w, "platform"); jw_str(w, "rush")
    jw_key_raw(w, "timestamp"); jw_i64(w, ts_ms / 1000)
    jw_key_raw(w, "level")
    if lv_len > 0 { jw_str_bytes(w, loc_text, 640, lv_len) } else { jw_str(w, "error") }
    if rel_len > 0 {
        jw_key_raw(w, "release"); jw_str_bytes(w, loc_text, 1056, rel_len)
    }
    if env_len > 0 {
        jw_key_raw(w, "environment"); jw_str_bytes(w, loc_text, 1120, env_len)
    }
    if srv_len > 0 {
        jw_key_raw(w, "server_name"); jw_str_bytes(w, loc_text, 1184, srv_len)
    }
    if fp_len > 0 {
        jw_key_raw(w, "fingerprint")
        jw_begin_arr(w)
        jw_str_bytes(w, loc_text, 672, fp_len)
        jw_end_arr(w)
    }
    if et_len > 0 {
        jw_key_raw(w, "exception")
        jw_begin_obj(w)
        jw_key_raw(w, "values")
        jw_begin_arr(w)
        jw_begin_obj(w)
        jw_key_raw(w, "type"); jw_str_bytes(w, loc_text, 0, et_len)
        jw_key_raw(w, "value"); jw_str_bytes(w, loc_text, 128, em_len)
        if pc_n > 0 {
            jw_key_raw(w, "stacktrace")
            jw_begin_obj(w)
            jw_key_raw(w, "frames")
            jw_begin_arr(w)
            mut fname_buf = u8_buf(256)
            mut fline_buf = i64_buf(1)
            // Bottom-to-top order per Sentry specification
            mut i = pc_n - 1
            while i >= 0 {
                let pc = loc_pcs[i]
                let r = symtab_lookup(pc, fname_buf, 0, 256, fline_buf)
                if r > 0 {
                    jw_begin_obj(w)
                    jw_key_raw(w, "function"); jw_str_bytes(w, fname_buf, 0, r)
                    if fline_buf[0] > 0 {
                        jw_key_raw(w, "lineno"); jw_i64(w, fline_buf[0])
                    }
                    jw_key_raw(w, "instruction_addr"); _se_write_addr_json(w, pc)
                    jw_key_raw(w, "in_app"); jw_bool(w, 1)
                    jw_end_obj(w)
                } else if r < 0 {
                    jw_begin_obj(w)
                    jw_key_raw(w, "instruction_addr"); _se_write_addr_json(w, pc)
                    jw_key_raw(w, "in_app"); jw_bool(w, 1)
                    jw_end_obj(w)
                }
                i -= 1
            }
            jw_end_arr(w)
            jw_end_obj(w)
        }
        jw_end_obj(w)
        jw_end_arr(w)
        jw_end_obj(w)
    } else {
        jw_key_raw(w, "message"); jw_str_bytes(w, loc_text, 128, em_len)
    }

    if uid_len > 0 || uem_len > 0 || unm_len > 0 {
        jw_key_raw(w, "user")
        jw_begin_obj(w)
        if uid_len > 0 { jw_key_raw(w, "id"); jw_str_bytes(w, loc_text, 1248, uid_len) }
        if uem_len > 0 { jw_key_raw(w, "email"); jw_str_bytes(w, loc_text, 1312, uem_len) }
        if unm_len > 0 { jw_key_raw(w, "username"); jw_str_bytes(w, loc_text, 1440, unm_len) }
        jw_end_obj(w)
    }

    if tr_len > 0 || sp_len > 0 {
        jw_key_raw(w, "contexts")
        jw_begin_obj(w)
        jw_key_raw(w, "trace")
        jw_begin_obj(w)
        if tr_len > 0 { jw_key_raw(w, "trace_id"); jw_str_bytes(w, loc_text, 800, tr_len) }
        if sp_len > 0 { jw_key_raw(w, "span_id"); jw_str_bytes(w, loc_text, 864, sp_len) }
        jw_end_obj(w)
        jw_end_obj(w)
    }

    // Splice pre-encoded scope fragment `{"tags":...,"extra":...,"breadcrumbs":...}`
    if sc_len > 2 {
        let wp = jw_len(w)
        if wp + sc_len < w.cap && loc_text[1504] == 123 && loc_text[1504 + sc_len - 1] == 125 {
            w.buf[wp] = 44 // ','
            buf_copy(w.buf, wp + 1, loc_text, 1504 + 1, sc_len - 2)
            w.meta[0] = wp + 1 + (sc_len - 2)
        }
    }

    jw_end_obj(w)
    return jw_err(w)
}

fn _se_encode_otlp_span_err(c: SentryClient, loc_meta: i64_buf, loc_text: u8_buf, st_buf: u8_buf, st_len: int, mut w: JsonWriter) -> int {
    let p6 = loc_meta[6]
    let et_len = p6 & 65535
    let em_len = (p6 >> 16) & 65535
    let p7 = loc_meta[7]
    let tr_len = p7 & 65535
    let sp_len = (p7 >> 16) & 65535
    let pp_len = (p7 >> 32) & 65535
    let nm_len = (p7 >> 48) & 65535

    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "resourceSpans")
    jw_begin_arr(w)
    jw_begin_obj(w)
    jw_key_raw(w, "resource")
    jw_begin_obj(w)
    jw_key_raw(w, "attributes")
    jw_begin_arr(w)
    jw_begin_obj(w)
    jw_key_raw(w, "key"); jw_str(w, "service.name")
    jw_key_raw(w, "value"); jw_begin_obj(w); jw_key_raw(w, "stringValue"); jw_str(w, c.service); jw_end_obj(w)
    jw_end_obj(w)
    jw_end_arr(w)
    jw_end_obj(w)
    jw_key_raw(w, "scopeSpans")
    jw_begin_arr(w)
    jw_begin_obj(w)
    jw_key_raw(w, "scope"); jw_begin_obj(w); jw_key_raw(w, "name"); jw_str(w, "rush-otlp"); jw_end_obj(w)
    jw_key_raw(w, "spans")
    jw_begin_arr(w)
    jw_begin_obj(w)
    jw_key_raw(w, "traceId"); jw_str_bytes(w, loc_text, 800, tr_len)
    jw_key_raw(w, "spanId"); jw_str_bytes(w, loc_text, 864, sp_len)
    if pp_len > 0 { jw_key_raw(w, "parentSpanId"); jw_str_bytes(w, loc_text, 896, pp_len) }
    jw_key_raw(w, "name"); jw_str_bytes(w, loc_text, 928, nm_len)
    jw_key_raw(w, "kind"); jw_i64(w, loc_meta[3])
    jw_key_raw(w, "startTimeUnixNano"); jw_i64(w, loc_meta[4])
    jw_key_raw(w, "endTimeUnixNano"); jw_i64(w, loc_meta[5])
    jw_key_raw(w, "attributes")
    jw_begin_arr(w)
    if et_len > 0 {
        jw_begin_obj(w)
        jw_key_raw(w, "key"); jw_str(w, "exception.type")
        jw_key_raw(w, "value"); jw_begin_obj(w); jw_key_raw(w, "stringValue"); jw_str_bytes(w, loc_text, 0, et_len); jw_end_obj(w)
        jw_end_obj(w)
    }
    if em_len > 0 {
        jw_begin_obj(w)
        jw_key_raw(w, "key"); jw_str(w, "exception.message")
        jw_key_raw(w, "value"); jw_begin_obj(w); jw_key_raw(w, "stringValue"); jw_str_bytes(w, loc_text, 128, em_len); jw_end_obj(w)
        jw_end_obj(w)
    }
    if st_len > 0 {
        jw_begin_obj(w)
        jw_key_raw(w, "key"); jw_str(w, "exception.stacktrace")
        jw_key_raw(w, "value"); jw_begin_obj(w); jw_key_raw(w, "stringValue"); jw_str_bytes(w, st_buf, 0, st_len); jw_end_obj(w)
        jw_end_obj(w)
    }
    jw_end_arr(w)
    jw_key_raw(w, "status")
    jw_begin_obj(w)
    jw_key_raw(w, "code"); jw_i64(w, 2)
    if em_len > 0 { jw_key_raw(w, "message"); jw_str_bytes(w, loc_text, 128, em_len) }
    jw_end_obj(w)
    jw_end_obj(w)
    jw_end_arr(w)
    jw_end_obj(w)
    jw_end_arr(w)
    jw_end_obj(w)
    jw_end_arr(w)
    jw_end_obj(w)
    return jw_err(w)
}

fn _se_process_item(c: SentryClient, loc_meta: i64_buf, loc_text: u8_buf, loc_pcs: i64_buf, auth_hdr: str, env_path: str, mut w: JsonWriter, mut env_buf: u8_buf) {
    if c.dsn_valid == 0 {
        c.failed.add(1)
        return 0
    }
    let kind = loc_meta[0]
    let pc_n = loc_meta[2]
    mut rc = -1
    if kind == 1 {
        let ev_id = otel_new_trace_id()
        if _se_encode_event(c, loc_meta, loc_text, loc_pcs, ev_id, w) == 0 {
            let elen = _se_build_envelope("event", ev_id, w.buf, jw_len(w), env_buf, 65536)
            if elen > 0 {
                rc = otel_http_post_raw(c.dsn_host, c.dsn_port, env_path, "application/x-sentry-envelope", auth_hdr, env_buf, elen, c.timeout_ms)
            }
        }
    } else if kind == 2 {
        let st_len = loc_meta[6] & 65535
        jw_reset(w)
        jw_begin_obj(w)
        jw_key_raw(w, "sid"); jw_str(w, otel_new_trace_id())
        jw_key_raw(w, "status"); jw_str_bytes(w, loc_text, 0, st_len)
        jw_key_raw(w, "errors"); jw_i64(w, loc_meta[3])
        if len(c.release) > 0 {
            jw_key_raw(w, "attrs")
            jw_begin_obj(w)
            jw_key_raw(w, "release"); jw_str(w, c.release)
            jw_key_raw(w, "environment"); jw_str(w, c.environment)
            jw_end_obj(w)
        }
        jw_end_obj(w)
        let elen = _se_build_envelope("session", "", w.buf, jw_len(w), env_buf, 65536)
        if elen > 0 {
            rc = otel_http_post_raw(c.dsn_host, c.dsn_port, env_path, "application/x-sentry-envelope", auth_hdr, env_buf, elen, c.timeout_ms)
        }
    } else if kind == 3 {
        mut st_str = ""
        if pc_n > 0 {
            mut st_out = u8_buf(2048)
            let sn = symbolicate_pcs(loc_pcs, 0, pc_n, st_out, 0, 2048)
            if sn > 0 { st_str = io_string(st_out, 0, sn) }
        }
        let em_len = (loc_meta[6] >> 16) & 65535
        let tr_len = loc_meta[7] & 65535
        let sp_len = (loc_meta[7] >> 16) & 65535
        mut lb = otel_log_batch_new(c.service)
        otel_log_record_error(lb, loc_meta[3], io_string(loc_text, 128, em_len), io_string(loc_text, 800, tr_len), io_string(loc_text, 864, sp_len), st_str)
        if otel_encode_logs_json(lb, w) == 0 {
            rc = otel_http_post_raw(c.dsn_host, c.dsn_port, "/v1/logs", "application/json", "", w.buf, jw_len(w), c.timeout_ms)
        }
    } else if kind == 4 {
        mut st_out = u8_buf(2048)
        mut sn = 0
        if pc_n > 0 {
            sn = symbolicate_pcs(loc_pcs, 0, pc_n, st_out, 0, 2048)
        }
        if _se_encode_otlp_span_err(c, loc_meta, loc_text, st_out, sn, w) == 0 {
            rc = otel_http_post_raw(c.dsn_host, c.dsn_port, "/v1/traces", "application/json", "", w.buf, jw_len(w), c.timeout_ms)
        }
    }
    if rc >= 200 && rc < 300 {
        c.sent.add(1)
    } else {
        c.failed.add(1)
    }
    return 0
}

fn _sentry_worker(c: SentryClient) -> int {
    mut loc_meta = i64_buf(16)
    mut loc_text = u8_buf(4096)
    mut loc_pcs = i64_buf(24)
    mut jw = jw_new(49152, 32)
    mut env_buf = u8_buf(65536)
    let auth_hdr = _se_build_auth_hdr(c.dsn_key)
    let env_path = _se_build_api_path(c.dsn_project, "/envelope/")
    mut done = 0
    mut flush_seen = 0

    while done == 0 {
        let msg = c.ready_ch.try_recv()
        if msg == -1 {
            if c.closed.load() != 0 && c.ready_ch.chan_len() == 0 {
                done = 1
                continue
            }
            io_sleep(1)
            continue
        }
        if msg == -10 {
            done = 1
            continue
        }
        if msg == -20 {
            flush_seen += 1
            c.flush_done.store(flush_seen)
            continue
        }
        if msg < 0 || msg >= c.cap { continue }

        let slot = msg
        c.arena.lock(a => {
            let mb = slot * 16
            mut k = 0
            while k < 16 { loc_meta[k] = a.slot_meta[mb + k]; k += 1 }
            buf_copy(loc_text, 0, a.slot_text, slot * 4096, 4096)
            let pcn = loc_meta[2]
            mut pi = 0
            while pi < pcn { loc_pcs[pi] = a.slot_pcs[slot * 24 + pi]; pi += 1 }
            0
        })
        c.free_ch.send(slot)
        _se_process_item(c, loc_meta, loc_text, loc_pcs, auth_hdr, env_path, jw, env_buf)
    }

    c.worker_done.store(1)
    return 0
}

pub fn sentry_init(dsn_str: str, service: str, release: str, env: str, cap0: int, flush_ms: int) -> SentryClient {
    mut dsn = sentry_parse_dsn(dsn_str)
    if len(dsn_str) == 0 { dsn = sentry_dsn_from_env() }
    // The exporter transport is cleartext HTTP. An https DSN is never sent over it:
    // the client stays disabled and every capture is counted as failed.
    mut dsn_ok = dsn.valid
    if dsn.scheme == "https" { dsn_ok = 0 }
    mut cap = cap0
    if cap < 8 { cap = 8 }
    if cap > 128 { cap = 128 }
    mut fms = flush_ms
    if fms < 5 { fms = 5 }
    let free_ch = chan(cap + 8)
    let ready_ch = chan(cap + 32)
    mut i = 0
    while i < cap {
        free_ch.send(i)
        i += 1
    }
    let arena = mutex(SentryArena {
        slot_meta: i64_buf(cap * 16),
        slot_text: u8_buf(cap * 4096),
        slot_pcs: i64_buf(cap * 24),
    })
    let dropped = atomic_i64(0)
    let sent = atomic_i64(0)
    let failed = atomic_i64(0)
    let closed = atomic_i64(0)
    let flush_req = atomic_i64(0)
    let flush_done = atomic_i64(0)
    let worker_done = atomic_i64(0)
    spawn _sentry_worker(SentryClient {
        dsn_valid: dsn_ok,
        dsn_key: dsn.public_key,
        dsn_host: dsn.host,
        dsn_port: dsn.port,
        dsn_project: dsn.project_id,
        service: service,
        release: release,
        environment: env,
        cap: cap,
        flush_ms: fms,
        timeout_ms: 2000,
        free_ch: free_ch,
        ready_ch: ready_ch,
        arena: arena,
        dropped: dropped,
        sent: sent,
        failed: failed,
        closed: closed,
        flush_req: flush_req,
        flush_done: flush_done,
        worker_done: worker_done,
    })
    return SentryClient {
        dsn_valid: dsn_ok,
        dsn_key: dsn.public_key,
        dsn_host: dsn.host,
        dsn_port: dsn.port,
        dsn_project: dsn.project_id,
        service: service,
        release: release,
        environment: env,
        cap: cap,
        flush_ms: fms,
        timeout_ms: 2000,
        free_ch: free_ch,
        ready_ch: ready_ch,
        arena: arena,
        dropped: dropped,
        sent: sent,
        failed: failed,
        closed: closed,
        flush_req: flush_req,
        flush_done: flush_done,
        worker_done: worker_done,
    }
}

fn _se_enqueue_event(c: SentryClient, sc: SentryScope, err_type: str, err_msg: str, level: str, fp: str, trace_id: str, span_id: str) -> int {
    if c.closed.load() != 0 { return 0 }
    let slot = c.free_ch.try_recv()
    if slot < 0 {
        c.dropped.add(1)
        return 0
    }
    mut pc_n = 0
    mut pcs = i64_buf(24)
    if len(err_type) > 0 {
        pc_n = capture_pcs(pcs, 0, 24)
    }
    let now_ms = io_now_ms()
    mut rel = sc.release
    if len(rel) == 0 { rel = c.release }
    mut env = sc.environment
    if len(env) == 0 { env = c.environment }

    c.arena.lock(a => {
        let tb = slot * 4096
        let et_n = _se_copy_trunc(a.slot_text, tb + 0, err_type, 128)
        let em_n = _se_copy_trunc(a.slot_text, tb + 128, err_msg, 512)
        let lv_n = _se_copy_trunc(a.slot_text, tb + 640, level, 32)
        let fp_n = _se_copy_trunc(a.slot_text, tb + 672, fp, 128)
        let tr_n = _se_copy_trunc(a.slot_text, tb + 800, trace_id, 64)
        let sp_n = _se_copy_trunc(a.slot_text, tb + 864, span_id, 32)
        let rl_n = _se_copy_trunc(a.slot_text, tb + 1056, rel, 64)
        let ev_n = _se_copy_trunc(a.slot_text, tb + 1120, env, 64)
        let sv_n = _se_copy_trunc(a.slot_text, tb + 1184, sc.server_name, 64)
        let ui_n = _se_copy_trunc(a.slot_text, tb + 1248, sc.user_id, 64)
        let ue_n = _se_copy_trunc(a.slot_text, tb + 1312, sc.user_email, 128)
        let un_n = _se_copy_trunc(a.slot_text, tb + 1440, sc.user_username, 64)
        let sc_n = _se_encode_scope_frag(sc, a.slot_text, tb + 1504, 2592)
        mut pi = 0
        while pi < pc_n { a.slot_pcs[slot * 24 + pi] = pcs[pi]; pi += 1 }
        let mb = slot * 16
        a.slot_meta[mb + 0] = 1
        a.slot_meta[mb + 1] = now_ms
        a.slot_meta[mb + 2] = pc_n
        a.slot_meta[mb + 3] = 0
        a.slot_meta[mb + 4] = 0
        a.slot_meta[mb + 5] = 0
        a.slot_meta[mb + 6] = et_n + (em_n << 16) + (lv_n << 32) + (fp_n << 48)
        a.slot_meta[mb + 7] = tr_n + (sp_n << 16)
        a.slot_meta[mb + 8] = rl_n + (ev_n << 16) + (sv_n << 32) + (ui_n << 48)
        a.slot_meta[mb + 9] = ue_n + (un_n << 16) + (sc_n << 32)
        0
    })
    c.ready_ch.send(slot)
    return 1
}

pub fn sentry_capture_exception(c: SentryClient, sc: SentryScope, err_type: str, err_msg: str, level: str, trace_id: str, span_id: str) -> int {
    return _se_enqueue_event(c, sc, err_type, err_msg, level, "", trace_id, span_id)
}

pub fn sentry_capture_fingerprint(c: SentryClient, sc: SentryScope, err_type: str, err_msg: str, fingerprint: str, trace_id: str, span_id: str) -> int {
    return _se_enqueue_event(c, sc, err_type, err_msg, "error", fingerprint, trace_id, span_id)
}

pub fn sentry_capture_message(c: SentryClient, sc: SentryScope, msg: str, level: str, trace_id: str, span_id: str) -> int {
    return _se_enqueue_event(c, sc, "", msg, level, "", trace_id, span_id)
}

pub fn sentry_send_session(c: SentryClient, status: str, errors: int) -> int {
    if c.closed.load() != 0 { return 0 }
    let slot = c.free_ch.try_recv()
    if slot < 0 {
        c.dropped.add(1)
        return 0
    }
    let now_ms = io_now_ms()
    c.arena.lock(a => {
        let tb = slot * 4096
        let st_n = _se_copy_trunc(a.slot_text, tb, status, 32)
        let mb = slot * 16
        a.slot_meta[mb + 0] = 2
        a.slot_meta[mb + 1] = now_ms
        a.slot_meta[mb + 2] = 0
        a.slot_meta[mb + 3] = errors
        a.slot_meta[mb + 6] = st_n
        0
    })
    c.ready_ch.send(slot)
    return 1
}

pub fn otel_async_log_error(c: SentryClient, severity: int, msg: str, trace_id: str, span_id: str) -> int {
    if c.closed.load() != 0 { return 0 }
    let slot = c.free_ch.try_recv()
    if slot < 0 {
        c.dropped.add(1)
        return 0
    }
    mut pcs = i64_buf(24)
    let pc_n = capture_pcs(pcs, 0, 24)
    let now_ms = io_now_ms()
    c.arena.lock(a => {
        let tb = slot * 4096
        let em_n = _se_copy_trunc(a.slot_text, tb + 128, msg, 512)
        let tr_n = _se_copy_trunc(a.slot_text, tb + 800, trace_id, 64)
        let sp_n = _se_copy_trunc(a.slot_text, tb + 864, span_id, 32)
        mut pi = 0
        while pi < pc_n { a.slot_pcs[slot * 24 + pi] = pcs[pi]; pi += 1 }
        let mb = slot * 16
        a.slot_meta[mb + 0] = 3
        a.slot_meta[mb + 1] = now_ms
        a.slot_meta[mb + 2] = pc_n
        a.slot_meta[mb + 3] = severity
        a.slot_meta[mb + 6] = (em_n << 16)
        a.slot_meta[mb + 7] = tr_n + (sp_n << 16)
        0
    })
    c.ready_ch.send(slot)
    return 1
}

pub fn otel_async_span_err(c: SentryClient, trace_id: str, span_id: str, parent_span_id: str, name: str, err_type: str, err_msg: str, start_ns: int) -> int {
    if c.closed.load() != 0 { return 0 }
    let slot = c.free_ch.try_recv()
    if slot < 0 {
        c.dropped.add(1)
        return 0
    }
    mut pcs = i64_buf(24)
    let pc_n = capture_pcs(pcs, 0, 24)
    let now_ms = io_now_ms()
    mut end_ns = now_ms * 1000000
    if end_ns <= start_ns { end_ns = start_ns + 1 }
    c.arena.lock(a => {
        let tb = slot * 4096
        let et_n = _se_copy_trunc(a.slot_text, tb + 0, err_type, 128)
        let em_n = _se_copy_trunc(a.slot_text, tb + 128, err_msg, 512)
        let tr_n = _se_copy_trunc(a.slot_text, tb + 800, trace_id, 64)
        let sp_n = _se_copy_trunc(a.slot_text, tb + 864, span_id, 32)
        let pp_n = _se_copy_trunc(a.slot_text, tb + 896, parent_span_id, 32)
        let nm_n = _se_copy_trunc(a.slot_text, tb + 928, name, 128)
        mut pi = 0
        while pi < pc_n { a.slot_pcs[slot * 24 + pi] = pcs[pi]; pi += 1 }
        let mb = slot * 16
        a.slot_meta[mb + 0] = 4
        a.slot_meta[mb + 1] = now_ms
        a.slot_meta[mb + 2] = pc_n
        a.slot_meta[mb + 3] = 1
        a.slot_meta[mb + 4] = start_ns
        a.slot_meta[mb + 5] = end_ns
        a.slot_meta[mb + 6] = et_n + (em_n << 16)
        a.slot_meta[mb + 7] = tr_n + (sp_n << 16) + (pp_n << 32) + (nm_n << 48)
        0
    })
    c.ready_ch.send(slot)
    return 1
}

pub fn sentry_dropped_count(c: SentryClient) -> int { return c.dropped.load() }
pub fn sentry_sent_count(c: SentryClient) -> int { return c.sent.load() }
pub fn sentry_failed_count(c: SentryClient) -> int { return c.failed.load() }

pub fn sentry_flush(c: SentryClient, timeout_ms: int) -> int {
    if c.closed.load() != 0 { return 0 }
    let target = c.flush_req.add(1) + 1
    c.ready_ch.send(-20)
    mut waited = 0
    while c.flush_done.load() < target && waited < timeout_ms {
        io_sleep(1)
        waited += 1
    }
    if c.flush_done.load() >= target { return 1 }
    return 0
}

pub fn sentry_close(c: SentryClient) -> int {
    if c.closed.swap(1) != 0 { return 0 }
    c.ready_ch.send(-10)
    mut waited = 0
    while c.worker_done.load() == 0 && waited < 3000 {
        io_sleep(1)
        waited += 1
    }
    return 1
}
