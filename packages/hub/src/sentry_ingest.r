// Sentry Event JSON, Sentry Envelope (`event`, `session`, `transaction`, `client_report`),
// and OTLP-to-Sentry error bridge for Rush Hub.

fn _si_put_lit(mut dst: u8_buf, mut meta: i64_buf, s: str, mut pair: i64_buf) -> int {
    let n = len(s)
    let u = meta[0]
    if n <= 0 || u + n > meta[1] {
        pair[0] = 0; pair[1] = 0
        return 0
    }
    u8_write_str(dst, u, s)
    meta[0] = u + n
    pair[0] = u; pair[1] = n
    return n
}

fn _si_put_bytes(mut dst: u8_buf, mut meta: i64_buf, src: u8_buf, off: int, n: int, mut pair: i64_buf) -> int {
    let u = meta[0]
    if n <= 0 || u + n > meta[1] {
        pair[0] = 0; pair[1] = 0
        return 0
    }
    buf_copy(dst, u, src, off, n)
    meta[0] = u + n
    pair[0] = u; pair[1] = n
    return n
}

fn _si_put_tape_str(src: u8_buf, t: JsonTape, idx: int, mut dst: u8_buf, mut meta: i64_buf, mut pair: i64_buf) -> int {
    pair[0] = 0; pair[1] = 0
    if idx < 0 { return 0 }
    let k = json_tape_kind(t, idx)
    if k != 6 && k != 7 { return 0 }
    let slen = t.b[idx]
    let u = meta[0]
    if slen <= 0 || u + slen > meta[1] { return 0 }
    let cp = json_tape_copy_str(src, t, idx, dst, u)
    meta[0] = u + cp
    pair[0] = u; pair[1] = cp
    return cp
}

fn _si_tape_i64(src: u8_buf, t: JsonTape, idx: int) -> int {
    if idx < 0 { return 0 }
    let k = json_tape_kind(t, idx)
    if k == 4 { return json_tape_i64(t, idx) }
    if k == 5 { return int(json_tape_f64(t, idx)) }
    if k == 6 { return hub_parse_i64(src, t.a[idx], t.b[idx]) }
    if k == 7 { return hub_parse_i64(t.scratch, t.a[idx], t.b[idx]) }
    return 0
}

fn _si_tape_val_str(src: u8_buf, t: JsonTape, idx: int, mut dst: u8_buf, mut meta: i64_buf, mut pair: i64_buf) -> int {
    pair[0] = 0; pair[1] = 0
    if idx < 0 { return 0 }
    let k = json_tape_kind(t, idx)
    if k == 6 || k == 7 {
        return _si_put_tape_str(src, t, idx, dst, meta, pair)
    }
    let u = meta[0]
    if k == 4 && u + 24 <= meta[1] {
        let wn = u8_write_int(dst, u, json_tape_i64(t, idx))
        meta[0] = u + wn
        pair[0] = u; pair[1] = wn
        return wn
    }
    if k == 2 { return _si_put_lit(dst, meta, "true", pair) }
    if k == 3 { return _si_put_lit(dst, meta, "false", pair) }
    if k == 1 { return _si_put_lit(dst, meta, "null", pair) }
    return 0
}

fn _si_is_default_fp(buf: u8_buf, off: int, n: int) -> int {
    if n == 13 && u8_eq(buf, off, 13, "{{ default }}") != 0 { return 1 }
    if n == 11 && u8_eq(buf, off, 11, "{{default}}") != 0 { return 1 }
    return 0
}

fn _si_parse_and_add_stack_frames(mut st: HubStore, ev_seq: int, src: u8_buf, off: int, n: int, mut scratch: u8_buf, mut smeta: i64_buf, mut pair: i64_buf) {
    mut dargs = i64_buf(8)
    mut p = off
    let end = off + n
    mut lines = 0
    while p < end && lines < 32 {
        mut nl = u8_find_byte(src, p, end, 10)
        if nl < 0 || nl > end { nl = end }
        mut ls = p
        mut le = nl
        while ls < le && (src[ls] == 32 || src[ls] == 9 || src[ls] == 13) { ls += 1 }
        while le > ls && (src[le - 1] == 32 || src[le - 1] == 9 || src[le - 1] == 13) { le -= 1 }
        if le - ls >= 4 && u8_eq(src, ls, 3, "at ") != 0 {
            ls += 3
            let lp = u8_find_byte(src, ls, le, 40) // '('
            mut fn_end = le
            mut lineno = 0
            mut addr_off = 0
            mut addr_len = 0
            if lp > ls && lp < le {
                fn_end = lp
                while fn_end > ls && src[fn_end - 1] == 32 { fn_end -= 1 }
                if lp + 6 < le && u8_eq(src, lp, 6, "(line ") != 0 {
                    let rp = u8_find_byte(src, lp + 6, le, 41)
                    if rp > lp + 6 {
                        lineno = hub_parse_i64(src, lp + 6, rp - (lp + 6))
                    }
                }
            } else if le - ls > 2 && u8_eq(src, ls, 2, "0x") != 0 {
                addr_off = ls
                addr_len = le - ls
            }
            let fn_len = fn_end - ls
            if fn_len > 0 {
                _si_put_bytes(scratch, smeta, src, ls, fn_len, pair)
                dargs[0] = pair[0]; dargs[1] = pair[1]
                dargs[2] = 0; dargs[3] = 0
                dargs[4] = addr_off; dargs[5] = addr_len
                if addr_len > 0 {
                    _si_put_bytes(scratch, smeta, src, addr_off, addr_len, pair)
                    dargs[4] = pair[0]; dargs[5] = pair[1]
                    dargs[0] = 0; dargs[1] = 0
                }
                dargs[6] = lineno
                dargs[7] = 1
                hub_store_add_event_detail(st, ev_seq, 0, scratch, dargs)
                lines += 1
            }
        }
        p = nl + 1
    }
    return 0
}

fn _si_ingest_kv_obj(mut st: HubStore, src: u8_buf, t: JsonTape, obj_idx: int, ev_seq: int, kind: int, mut scratch: u8_buf, mut smeta: i64_buf) {
    if obj_idx < 0 || json_tape_kind(t, obj_idx) != 8 { return 0 }
    mut pair = i64_buf(2)
    mut dargs = i64_buf(8)
    let end_i = t.a[obj_idx]
    mut i = obj_idx + 1
    while i < end_i {
        let vn = json_tape_next(t, i)
        _si_put_tape_str(src, t, i, scratch, smeta, pair)
        dargs[0] = pair[0]; dargs[1] = pair[1]
        _si_tape_val_str(src, t, vn, scratch, smeta, pair)
        dargs[2] = pair[0]; dargs[3] = pair[1]
        dargs[4] = 0; dargs[5] = 0; dargs[6] = 0; dargs[7] = 0
        if dargs[1] > 0 && (kind != 4 || dargs[3] > 0) {
            hub_store_add_event_detail(st, ev_seq, kind, scratch, dargs)
        }
        i = json_tape_next(t, vn)
    }
    return 0
}

fn _si_ingest_event_details(mut st: HubStore, src: u8_buf, t: JsonTape, frames_idx: int, ev_seq: int, mut scratch: u8_buf, mut smeta: i64_buf) {
    mut pair = i64_buf(2)
    mut dargs = i64_buf(8)
    if frames_idx >= 0 {
        let f_end = t.a[frames_idx]
        mut fi = frames_idx + 1
        while fi < f_end {
            if json_tape_kind(t, fi) == 8 {
                _si_put_tape_str(src, t, json_tape_obj_get(src, t, fi, "function"), scratch, smeta, pair)
                dargs[0] = pair[0]; dargs[1] = pair[1]
                _si_put_tape_str(src, t, json_tape_obj_get(src, t, fi, "filename"), scratch, smeta, pair)
                dargs[2] = pair[0]; dargs[3] = pair[1]
                _si_put_tape_str(src, t, json_tape_obj_get(src, t, fi, "instruction_addr"), scratch, smeta, pair)
                dargs[4] = pair[0]; dargs[5] = pair[1]
                dargs[6] = _si_tape_i64(src, t, json_tape_obj_get(src, t, fi, "lineno"))
                let ia_idx = json_tape_obj_get(src, t, fi, "in_app")
                dargs[7] = if ia_idx >= 0 && json_tape_kind(t, ia_idx) == 3 { 0 } else { 1 }
                hub_store_add_event_detail(st, ev_seq, 0, scratch, dargs)
            }
            fi = json_tape_next(t, fi)
        }
    }
    mut bc_arr = json_tape_obj_get(src, t, 0, "breadcrumbs")
    if bc_arr >= 0 && json_tape_kind(t, bc_arr) == 8 {
        bc_arr = json_tape_obj_get(src, t, bc_arr, "values")
    }
    if bc_arr >= 0 && json_tape_kind(t, bc_arr) == 10 {
        let b_end = t.a[bc_arr]
        mut bi = bc_arr + 1
        while bi < b_end {
            if json_tape_kind(t, bi) == 8 {
                _si_put_tape_str(src, t, json_tape_obj_get(src, t, bi, "category"), scratch, smeta, pair)
                dargs[0] = pair[0]; dargs[1] = pair[1]
                _si_put_tape_str(src, t, json_tape_obj_get(src, t, bi, "message"), scratch, smeta, pair)
                dargs[2] = pair[0]; dargs[3] = pair[1]
                if _si_put_tape_str(src, t, json_tape_obj_get(src, t, bi, "level"), scratch, smeta, pair) == 0 {
                    _si_put_lit(scratch, smeta, "info", pair)
                }
                dargs[4] = pair[0]; dargs[5] = pair[1]
                let bt = _si_tape_i64(src, t, json_tape_obj_get(src, t, bi, "timestamp"))
                dargs[6] = if bt > 0 && bt < 100000000000 { bt * 1000 } else { bt }
                dargs[7] = 0
                hub_store_add_event_detail(st, ev_seq, 1, scratch, dargs)
            }
            bi = json_tape_next(t, bi)
        }
    }
    _si_ingest_kv_obj(st, src, t, json_tape_obj_get(src, t, 0, "tags"), ev_seq, 2, scratch, smeta)
    _si_ingest_kv_obj(st, src, t, json_tape_obj_get(src, t, 0, "extra"), ev_seq, 3, scratch, smeta)
    _si_ingest_kv_obj(st, src, t, json_tape_obj_get(src, t, 0, "user"), ev_seq, 4, scratch, smeta)
    return 0
}

pub fn hub_ingest_sentry_event_json(mut st: HubStore, src: u8_buf, off: int, n: int, proj: u8_buf, proj_off: int, proj_len: int, mut out_id: u8_buf) -> int {
    if n <= 0 || off < 0 || off + n > len(src) { return -1 }
    mut id_len = 0
    region {
        mut t = json_tape_new(4096, 128, 32768, 32)
        let rc = json_parse_tape(src, off, off + n, t)
        if rc != 0 || json_tape_err(t) != 0 || json_tape_len(t) == 0 || json_tape_kind(t, 0) != 8 {
            id_len = -1
        } else {
            mut scratch = u8_buf(65536)
            mut smeta = i64_buf(4)
            smeta[0] = 0; smeta[1] = 65536
            mut pair = i64_buf(2)
            mut ev_id_p = i64_buf(2)
            mut proj_p = i64_buf(2)
            mut plat_p = i64_buf(2)
            mut lvl_p = i64_buf(2)
            mut rel_p = i64_buf(2)
            mut env_p = i64_buf(2)
            mut srv_p = i64_buf(2)
            mut cul_p = i64_buf(2)
            mut etype_p = i64_buf(2)
            mut eval_p = i64_buf(2)
            mut tr_p = i64_buf(2)
            mut sp_p = i64_buf(2)
            mut fp_p = i64_buf(2)

            if _si_put_tape_str(src, t, json_tape_obj_get(src, t, 0, "event_id"), scratch, smeta, ev_id_p) == 0 {
                let gen = otel_new_trace_id()
                _si_put_lit(scratch, smeta, gen, ev_id_p)
            }
            if proj_len > 0 {
                _si_put_bytes(scratch, smeta, proj, proj_off, proj_len, proj_p)
            } else {
                _si_put_lit(scratch, smeta, "1", proj_p)
            }
            if _si_put_tape_str(src, t, json_tape_obj_get(src, t, 0, "platform"), scratch, smeta, plat_p) == 0 {
                _si_put_lit(scratch, smeta, "rush", plat_p)
            }
            if _si_put_tape_str(src, t, json_tape_obj_get(src, t, 0, "level"), scratch, smeta, lvl_p) == 0 {
                _si_put_lit(scratch, smeta, "error", lvl_p)
            }
            _si_put_tape_str(src, t, json_tape_obj_get(src, t, 0, "release"), scratch, smeta, rel_p)
            _si_put_tape_str(src, t, json_tape_obj_get(src, t, 0, "environment"), scratch, smeta, env_p)
            _si_put_tape_str(src, t, json_tape_obj_get(src, t, 0, "server_name"), scratch, smeta, srv_p)
            if _si_put_tape_str(src, t, json_tape_obj_get(src, t, 0, "culprit"), scratch, smeta, cul_p) == 0 {
                _si_put_tape_str(src, t, json_tape_obj_get(src, t, 0, "transaction"), scratch, smeta, cul_p)
            }

            mut ts_ms = io_now_ms()
            let ts_idx = json_tape_obj_get(src, t, 0, "timestamp")
            if ts_idx >= 0 {
                let tv = _si_tape_i64(src, t, ts_idx)
                if tv > 1000000000 && tv < 100000000000 { ts_ms = tv * 1000 }
                else if tv >= 100000000000 { ts_ms = tv }
            }

            let msg_idx = json_tape_obj_get(src, t, 0, "message")
            if msg_idx >= 0 {
                let mk = json_tape_kind(t, msg_idx)
                if mk == 6 || mk == 7 {
                    _si_put_tape_str(src, t, msg_idx, scratch, smeta, eval_p)
                } else if mk == 8 {
                    _si_put_tape_str(src, t, json_tape_obj_get(src, t, msg_idx, "formatted"), scratch, smeta, eval_p)
                }
            }

            mut frames_idx = -1
            let exc = json_tape_obj_get(src, t, 0, "exception")
            if exc >= 0 && json_tape_kind(t, exc) == 8 {
                let vals = json_tape_obj_get(src, t, exc, "values")
                if vals >= 0 && json_tape_kind(t, vals) == 10 && vals + 1 < t.a[vals] {
                    let e0 = vals + 1
                    if json_tape_kind(t, e0) == 8 {
                        _si_put_tape_str(src, t, json_tape_obj_get(src, t, e0, "type"), scratch, smeta, etype_p)
                        if _si_put_tape_str(src, t, json_tape_obj_get(src, t, e0, "value"), scratch, smeta, pair) > 0 {
                            eval_p[0] = pair[0]; eval_p[1] = pair[1]
                        }
                        let st_obj = json_tape_obj_get(src, t, e0, "stacktrace")
                        if st_obj >= 0 && json_tape_kind(t, st_obj) == 8 {
                            let fr = json_tape_obj_get(src, t, st_obj, "frames")
                            if fr >= 0 && json_tape_kind(t, fr) == 10 { frames_idx = fr }
                        }
                    }
                }
            }
            if etype_p[1] == 0 { _si_put_lit(scratch, smeta, "Message", etype_p) }

            // Compute culprit from top-most frame (last frame in Sentry array) if missing
            if cul_p[1] == 0 && frames_idx >= 0 {
                let f_end = t.a[frames_idx]
                mut fi = frames_idx + 1
                while fi < f_end {
                    if json_tape_kind(t, fi) == 8 {
                        let ffn = json_tape_obj_get(src, t, fi, "function")
                        if ffn >= 0 && _si_put_tape_str(src, t, ffn, scratch, smeta, pair) > 0 {
                            cul_p[0] = pair[0]; cul_p[1] = pair[1]
                        }
                    }
                    fi = json_tape_next(t, fi)
                }
            }

            // Trace context
            let ctx = json_tape_obj_get(src, t, 0, "contexts")
            if ctx >= 0 && json_tape_kind(t, ctx) == 8 {
                let tr_obj = json_tape_obj_get(src, t, ctx, "trace")
                if tr_obj >= 0 && json_tape_kind(t, tr_obj) == 8 {
                    _si_put_tape_str(src, t, json_tape_obj_get(src, t, tr_obj, "trace_id"), scratch, smeta, tr_p)
                    _si_put_tape_str(src, t, json_tape_obj_get(src, t, tr_obj, "span_id"), scratch, smeta, sp_p)
                }
            }

            // Fingerprint: explicit array (unless "{{ default }}") or default project|type|culprit
            let fp_arr = json_tape_obj_get(src, t, 0, "fingerprint")
            if fp_arr >= 0 && json_tape_kind(t, fp_arr) == 10 {
                let fstart = smeta[0]
                mut fi = fp_arr + 1
                let f_end = t.a[fp_arr]
                mut parts = 0
                while fi < f_end {
                    if _si_put_tape_str(src, t, fi, scratch, smeta, pair) > 0 {
                        if parts == 0 && _si_is_default_fp(scratch, pair[0], pair[1]) != 0 {
                            smeta[0] = fstart
                            parts = 0
                            break
                        }
                        if smeta[0] < smeta[1] { scratch[smeta[0]] = 124; smeta[0] = smeta[0] + 1 }
                        parts += 1
                    }
                    fi = json_tape_next(t, fi)
                }
                if parts > 0 {
                    fp_p[0] = fstart
                    fp_p[1] = smeta[0] - fstart
                }
            }
            if fp_p[1] == 0 {
                let fstart = smeta[0]
                if fstart + proj_p[1] + etype_p[1] + cul_p[1] + 4 < smeta[1] {
                    buf_copy(scratch, smeta[0], scratch, proj_p[0], proj_p[1]); smeta[0] = smeta[0] + proj_p[1]
                    scratch[smeta[0]] = 124; smeta[0] = smeta[0] + 1
                    buf_copy(scratch, smeta[0], scratch, etype_p[0], etype_p[1]); smeta[0] = smeta[0] + etype_p[1]
                    scratch[smeta[0]] = 124; smeta[0] = smeta[0] + 1
                    buf_copy(scratch, smeta[0], scratch, cul_p[0], cul_p[1]); smeta[0] = smeta[0] + cul_p[1]
                    fp_p[0] = fstart
                    fp_p[1] = smeta[0] - fstart
                }
            }

            // Build title: "<type>: <value>" or "<type>"
            mut title_p = i64_buf(2)
            let tstart = smeta[0]
            if tstart + etype_p[1] + eval_p[1] + 4 < smeta[1] {
                buf_copy(scratch, smeta[0], scratch, etype_p[0], etype_p[1]); smeta[0] = smeta[0] + etype_p[1]
                if eval_p[1] > 0 {
                    scratch[smeta[0]] = 58; scratch[smeta[0] + 1] = 32; smeta[0] = smeta[0] + 2
                    mut vl = eval_p[1]
                    if vl > 160 { vl = 160 }
                    buf_copy(scratch, smeta[0], scratch, eval_p[0], vl); smeta[0] = smeta[0] + vl
                }
                title_p[0] = tstart
                title_p[1] = smeta[0] - tstart
            }

            mut iargs = i64_buf(16)
            iargs[0] = fp_p[0];    iargs[1] = fp_p[1]
            iargs[2] = proj_p[0];  iargs[3] = proj_p[1]
            iargs[4] = etype_p[0]; iargs[5] = etype_p[1]
            iargs[6] = title_p[0]; iargs[7] = title_p[1]
            iargs[8] = cul_p[0];   iargs[9] = cul_p[1]
            iargs[10] = lvl_p[0];  iargs[11] = lvl_p[1]
            iargs[12] = rel_p[0];  iargs[13] = rel_p[1]
            iargs[14] = env_p[0];  iargs[15] = env_p[1]
            let issue_id = hub_store_upsert_issue(st, scratch, iargs, ts_ms)

            mut eargs = i64_buf(26)
            eargs[0] = ev_id_p[0];  eargs[1] = ev_id_p[1]
            eargs[2] = proj_p[0];   eargs[3] = proj_p[1]
            eargs[4] = plat_p[0];   eargs[5] = plat_p[1]
            eargs[6] = lvl_p[0];    eargs[7] = lvl_p[1]
            eargs[8] = etype_p[0];  eargs[9] = etype_p[1]
            eargs[10] = eval_p[0];  eargs[11] = eval_p[1]
            eargs[12] = cul_p[0];   eargs[13] = cul_p[1]
            eargs[14] = rel_p[0];   eargs[15] = rel_p[1]
            eargs[16] = env_p[0];   eargs[17] = env_p[1]
            eargs[18] = srv_p[0];   eargs[19] = srv_p[1]
            eargs[20] = tr_p[0];    eargs[21] = tr_p[1]
            eargs[22] = sp_p[0];    eargs[23] = sp_p[1]
            eargs[24] = ts_ms
            let ev_seq = hub_store_add_event(st, issue_id, scratch, eargs)
            _si_ingest_event_details(st, src, t, frames_idx, ev_seq, scratch, smeta)

            // Copy event_id to caller out_id
            mut cl = ev_id_p[1]
            if cl > len(out_id) { cl = len(out_id) }
            if cl > 0 { buf_copy(out_id, 0, scratch, ev_id_p[0], cl) }
            id_len = cl
        }
    }
    return id_len
}

fn _si_ingest_session_json(mut st: HubStore, src: u8_buf, off: int, n: int) -> int {
    mut ok = 0
    region {
        mut t = json_tape_new(256, 16, 2048, 8)
        if json_parse_tape(src, off, off + n, t) == 0 && json_tape_err(t) == 0 && json_tape_kind(t, 0) == 8 {
            let st_idx = json_tape_obj_get(src, t, 0, "status")
            let errs = _si_tape_i64(src, t, json_tape_obj_get(src, t, 0, "errors"))
            if st_idx >= 0 && json_tape_str_eq(src, t, st_idx, "crashed") != 0 {
                hub_store_record_session(st, 2)
            } else if st_idx >= 0 && json_tape_str_eq(src, t, st_idx, "errored") != 0 {
                hub_store_record_session(st, 1)
            } else if errs > 0 {
                hub_store_record_session(st, 1)
            } else {
                hub_store_record_session(st, 0)
            }
            ok = 1
        }
    }
    return ok
}

fn _si_ingest_tx_json(mut st: HubStore, src: u8_buf, off: int, n: int, proj: u8_buf, proj_off: int, proj_len: int) -> int {
    mut ok = 0
    region {
        mut t = json_tape_new(1024, 32, 8192, 16)
        if json_parse_tape(src, off, off + n, t) == 0 && json_tape_err(t) == 0 && json_tape_kind(t, 0) == 8 {
            mut scratch = u8_buf(4096)
            mut smeta = i64_buf(4)
            smeta[0] = 0; smeta[1] = 4096
            mut pair = i64_buf(2)
            mut args = i64_buf(16)
            if proj_len > 0 { _si_put_bytes(scratch, smeta, proj, proj_off, proj_len, pair) }
            else { _si_put_lit(scratch, smeta, "sentry", pair) }
            args[0] = pair[0]; args[1] = pair[1]
            _si_put_lit(scratch, smeta, "transaction", pair)
            args[2] = pair[0]; args[3] = pair[1]
            let ctx = json_tape_obj_get(src, t, 0, "contexts")
            mut tr_idx = -1
            mut sp_idx = -1
            if ctx >= 0 && json_tape_kind(t, ctx) == 8 {
                let tro = json_tape_obj_get(src, t, ctx, "trace")
                if tro >= 0 && json_tape_kind(t, tro) == 8 {
                    tr_idx = json_tape_obj_get(src, t, tro, "trace_id")
                    sp_idx = json_tape_obj_get(src, t, tro, "span_id")
                }
            }
            _si_put_tape_str(src, t, tr_idx, scratch, smeta, pair)
            args[4] = pair[0]; args[5] = pair[1]
            _si_put_tape_str(src, t, sp_idx, scratch, smeta, pair)
            args[6] = pair[0]; args[7] = pair[1]
            args[8] = 0; args[9] = 0
            if _si_put_tape_str(src, t, json_tape_obj_get(src, t, 0, "transaction"), scratch, smeta, pair) == 0 {
                _si_put_lit(scratch, smeta, "tx", pair)
            }
            args[10] = pair[0]; args[11] = pair[1]
            let t0 = _si_tape_i64(src, t, json_tape_obj_get(src, t, 0, "start_timestamp"))
            let t1 = _si_tape_i64(src, t, json_tape_obj_get(src, t, 0, "timestamp"))
            args[12] = if t0 > 0 && t0 < 100000000000 { t0 * 1000000000 } else { t0 }
            args[13] = if t1 > 0 && t1 < 100000000000 { t1 * 1000000000 } else { args[12] + 1000000 }
            args[14] = 1
            hub_store_add_span(st, scratch, args)
            ok = 1
        }
    }
    return ok
}

// Parses newline-delimited Sentry Envelope (`<env_hdr>\n<item_hdr>\n<payload>[\n]...`).
// Copies envelope/event id into out_id and returns its length (or -1 on error).
pub fn hub_ingest_sentry_envelope(mut st: HubStore, src: u8_buf, off: int, n: int, proj: u8_buf, proj_off: int, proj_len: int, mut out_id: u8_buf) -> int {
    if n <= 0 || off < 0 || off + n > len(src) { return -1 }
    let end = off + n
    let nl0 = u8_find_byte(src, off, end, 10)
    if nl0 <= off { return -1 }

    mut id_len = 0
    mut ok_items = 0
    region {
        mut t = json_tape_new(512, 16, 4096, 8)
        if json_parse_tape(src, off, nl0, t) == 0 && json_tape_err(t) == 0 && json_tape_kind(t, 0) == 8 {
            let eid = json_tape_obj_get(src, t, 0, "event_id")
            if eid >= 0 {
                let cp = json_tape_copy_str(src, t, eid, out_id, 0)
                if cp > 0 { id_len = cp }
            }
        }
        mut p = nl0 + 1
        while p < end {
            while p < end && (src[p] == 10 || src[p] == 13) { p += 1 }
            if p >= end { break }
            let hnl = u8_find_byte(src, p, end, 10)
            if hnl <= p { break }
            let hrc = json_parse_tape(src, p, hnl, t)
            if hrc != 0 || json_tape_err(t) != 0 || json_tape_kind(t, 0) != 8 { break }
            let tp_idx = json_tape_obj_get(src, t, 0, "type")
            let declared_len = _si_tape_i64(src, t, json_tape_obj_get(src, t, 0, "length"))
            let pay_start = hnl + 1
            mut pay_end = pay_start
            if declared_len > 0 && pay_start + declared_len <= end {
                pay_end = pay_start + declared_len
                p = pay_end
                if p < end && src[p] == 10 { p += 1 }
            } else {
                let pnl = u8_find_byte(src, pay_start, end, 10)
                if pnl < 0 || pnl > end { pay_end = end; p = end }
                else { pay_end = pnl; p = pnl + 1 }
            }
            let plen = pay_end - pay_start
            if tp_idx >= 0 && plen > 0 {
                if json_tape_str_eq(src, t, tp_idx, "event") != 0 {
                    mut tmp_id = u8_buf(64)
                    let rl = hub_ingest_sentry_event_json(st, src, pay_start, plen, proj, proj_off, proj_len, tmp_id)
                    if rl > 0 {
                        if id_len == 0 {
                            mut c = rl
                            if c > len(out_id) { c = len(out_id) }
                            buf_copy(out_id, 0, tmp_id, 0, c)
                            id_len = c
                        }
                        ok_items += 1
                    }
                } else if json_tape_str_eq(src, t, tp_idx, "session") != 0 {
                    ok_items += _si_ingest_session_json(st, src, pay_start, plen)
                } else if json_tape_str_eq(src, t, tp_idx, "transaction") != 0 {
                    ok_items += _si_ingest_tx_json(st, src, pay_start, plen, proj, proj_off, proj_len)
                } else if json_tape_str_eq(src, t, tp_idx, "client_report") != 0 {
                    ok_items += 1
                }
            }
        }
    }
    if ok_items == 0 { return -1 }
    if id_len == 0 {
        let gen = otel_new_trace_id()
        mut c = len(gen)
        if c > len(out_id) { c = len(out_id) }
        u8_write_str(out_id, 0, gen)
        id_len = c
    }
    return id_len
}

// Bridges an OTLP error span or ERROR/FATAL log with stacktrace/message into a Sentry issue.
// args (16 i64): [0..1]=service, [2..3]=err_type, [4..5]=msg, [6..7]=culprit,
//   [8..9]=level, [10..11]=trace_id, [12..13]=span_id, [14..15]=stacktrace
pub fn hub_bridge_otlp_error_to_sentry(mut st: HubStore, src: u8_buf, args: i64_buf, ts_ms: int) -> int {
    mut scratch = u8_buf(8192)
    mut smeta = i64_buf(4)
    smeta[0] = 0; smeta[1] = 8192
    mut pair = i64_buf(2)
    mut proj_p = i64_buf(2)
    mut et_p = i64_buf(2)
    mut em_p = i64_buf(2)
    mut cul_p = i64_buf(2)
    mut lvl_p = i64_buf(2)
    mut tr_p = i64_buf(2)
    mut sp_p = i64_buf(2)
    mut st_p = i64_buf(2)
    mut ev_id_p = i64_buf(2)
    mut plat_p = i64_buf(2)
    mut env_p = i64_buf(2)

    if args[1] > 0 { _si_put_bytes(scratch, smeta, src, args[0], args[1], proj_p) }
    else { _si_put_lit(scratch, smeta, "otlp", proj_p) }
    if args[3] > 0 { _si_put_bytes(scratch, smeta, src, args[2], args[3], et_p) }
    else { _si_put_lit(scratch, smeta, "OtlpError", et_p) }
    _si_put_bytes(scratch, smeta, src, args[4], args[5], em_p)
    _si_put_bytes(scratch, smeta, src, args[6], args[7], cul_p)
    if args[9] > 0 { _si_put_bytes(scratch, smeta, src, args[8], args[9], lvl_p) }
    else { _si_put_lit(scratch, smeta, "error", lvl_p) }
    _si_put_bytes(scratch, smeta, src, args[10], args[11], tr_p)
    _si_put_bytes(scratch, smeta, src, args[12], args[13], sp_p)
    _si_put_bytes(scratch, smeta, src, args[14], args[15], st_p)
    _si_put_lit(scratch, smeta, otel_new_trace_id(), ev_id_p)
    _si_put_lit(scratch, smeta, "rush-otlp", plat_p)
    _si_put_lit(scratch, smeta, "local", env_p)

    // Fingerprint: project|type|culprit
    mut fp_p = i64_buf(2)
    if smeta[0] + proj_p[1] + et_p[1] + cul_p[1] + 4 > smeta[1] { return -1 }
    let f0 = smeta[0]
    buf_copy(scratch, smeta[0], scratch, proj_p[0], proj_p[1]); smeta[0] = smeta[0] + proj_p[1]
    scratch[smeta[0]] = 124; smeta[0] = smeta[0] + 1
    buf_copy(scratch, smeta[0], scratch, et_p[0], et_p[1]); smeta[0] = smeta[0] + et_p[1]
    scratch[smeta[0]] = 124; smeta[0] = smeta[0] + 1
    buf_copy(scratch, smeta[0], scratch, cul_p[0], cul_p[1]); smeta[0] = smeta[0] + cul_p[1]
    fp_p[0] = f0; fp_p[1] = smeta[0] - f0

    mut title_p = i64_buf(2)
    let t0 = smeta[0]
    mut vl = 0
    mut sep = 0
    if em_p[1] > 0 {
        vl = em_p[1]
        if vl > 160 { vl = 160 }
        sep = 2
    }
    if t0 + et_p[1] + sep + vl > smeta[1] { return -1 }
    buf_copy(scratch, smeta[0], scratch, et_p[0], et_p[1]); smeta[0] = smeta[0] + et_p[1]
    if em_p[1] > 0 {
        scratch[smeta[0]] = 58; scratch[smeta[0] + 1] = 32; smeta[0] = smeta[0] + 2
        buf_copy(scratch, smeta[0], scratch, em_p[0], vl); smeta[0] = smeta[0] + vl
    }
    title_p[0] = t0; title_p[1] = smeta[0] - t0

    mut iargs = i64_buf(16)
    iargs[0] = fp_p[0]; iargs[1] = fp_p[1]
    iargs[2] = proj_p[0]; iargs[3] = proj_p[1]
    iargs[4] = et_p[0]; iargs[5] = et_p[1]
    iargs[6] = title_p[0]; iargs[7] = title_p[1]
    iargs[8] = cul_p[0]; iargs[9] = cul_p[1]
    iargs[10] = lvl_p[0]; iargs[11] = lvl_p[1]
    iargs[12] = 0; iargs[13] = 0
    iargs[14] = env_p[0]; iargs[15] = env_p[1]
    let issue_id = hub_store_upsert_issue(st, scratch, iargs, ts_ms)

    mut eargs = i64_buf(26)
    eargs[0] = ev_id_p[0]; eargs[1] = ev_id_p[1]
    eargs[2] = proj_p[0]; eargs[3] = proj_p[1]
    eargs[4] = plat_p[0]; eargs[5] = plat_p[1]
    eargs[6] = lvl_p[0]; eargs[7] = lvl_p[1]
    eargs[8] = et_p[0]; eargs[9] = et_p[1]
    eargs[10] = em_p[0]; eargs[11] = em_p[1]
    eargs[12] = cul_p[0]; eargs[13] = cul_p[1]
    eargs[14] = 0; eargs[15] = 0
    eargs[16] = env_p[0]; eargs[17] = env_p[1]
    eargs[18] = 0; eargs[19] = 0
    eargs[20] = tr_p[0]; eargs[21] = tr_p[1]
    eargs[22] = sp_p[0]; eargs[23] = sp_p[1]
    eargs[24] = ts_ms
    let ev_seq = hub_store_add_event(st, issue_id, scratch, eargs)

    mut dargs = i64_buf(8)
    if st_p[1] > 0 {
        dargs[0] = st_p[0]; dargs[1] = st_p[1]
        dargs[2] = 0; dargs[3] = 0
        dargs[4] = 0; dargs[5] = 0
        dargs[6] = 0; dargs[7] = 0
        hub_store_add_event_detail(st, ev_seq, 5, scratch, dargs)
        _si_parse_and_add_stack_frames(st, ev_seq, src, args[14], args[15], scratch, smeta, pair)
    }
    return issue_id
}
