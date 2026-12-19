// `.tests/*.json` report ingester using JsonTape from `packages/json`.

fn hub_ti_copy_obj_str(src: u8_buf, tape: JsonTape, obj_idx: int, key: str, mut dst: u8_buf, dst_off: int) -> int {
    let idx = json_tape_obj_get(src, tape, obj_idx, key)
    if idx < 0 { return 0 }
    return json_tape_copy_str(src, tape, idx, dst, dst_off)
}

fn hub_ti_obj_i64(src: u8_buf, tape: JsonTape, obj_idx: int, key: str) -> int {
    let idx = json_tape_obj_get(src, tape, obj_idx, key)
    if idx < 0 || json_tape_kind(tape, idx) != 4 { return 0 }
    return json_tape_i64(tape, idx)
}

fn hub_ti_str_hash(buf: u8_buf, off: int, n: int) -> int {
    mut h = 2166136261
    mut i = 0
    while i < n {
        h = (h ^ buf[off + i]) * 16777619
        i += 1
    }
    if h < 0 { h = 0 - h }
    return h
}

fn hub_ti_ends_json(buf: u8_buf, off: int, n: int) -> int {
    if n < 5 { return 0 }
    return u8_eq(buf, off + n - 5, 5, ".json")
}

fn hub_ti_ingest_steps(mut st: HubStore, test_seq: int, src: u8_buf, tape: JsonTape, tobj: int, mut scratch: u8_buf) {
    let arr_idx = json_tape_obj_get(src, tape, tobj, "steps")
    if arr_idx < 0 || json_tape_kind(tape, arr_idx) != 10 { return 0 }
    let end_idx = tape.a[arr_idx]
    mut cur = arr_idx + 1
    while cur < end_idx {
        let kn = json_tape_copy_str(src, tape, cur, scratch, 0)
        if kn > 0 {
            hub_store_add_test_detail(st, test_seq, 0, scratch, 0, kn, 0, 0)
        }
        cur = json_tape_next(tape, cur)
    }
    return 0
}

fn hub_ti_ingest_kv(mut st: HubStore, test_seq: int, src: u8_buf, tape: JsonTape, tobj: int, kind: int, mut scratch: u8_buf) {
    mut field = "attachments"
    mut k1 = "key"
    mut k2 = "value"
    if kind == 2 {
        field = "params"
    } else if kind == 3 {
        field = "links"
        k1 = "kind"
        k2 = "target"
    }
    let arr_idx = json_tape_obj_get(src, tape, tobj, field)
    if arr_idx < 0 || json_tape_kind(tape, arr_idx) != 10 { return 0 }
    let end_idx = tape.a[arr_idx]
    mut cur = arr_idx + 1
    while cur < end_idx {
        if json_tape_kind(tape, cur) == 8 {
            let kn = hub_ti_copy_obj_str(src, tape, cur, k1, scratch, 0)
            let vn = hub_ti_copy_obj_str(src, tape, cur, k2, scratch, kn)
            if kn > 0 || vn > 0 {
                hub_store_add_test_detail(st, test_seq, kind, scratch, 0, kn, kn, vn)
            }
        }
        cur = json_tape_next(tape, cur)
    }
    return 0
}

/// Parses a single `.tests/<suite>.json` report and records its launch and tests in `HubStore`.
/// Returns number of ingested tests, or `-1` on invalid JSON.
pub fn hub_ingest_test_report_json(mut st: HubStore, src: u8_buf, off: int, n: int) -> int {
    if n <= 2 { return -1 }
    mut count = -1
    region {
        mut tape = json_tape_new(4096, 64, 65536, 32)
        if json_parse_tape(src, off, off + n, tape) != 0 || json_tape_err(tape) != 0 {
            count = -1
        } else if json_tape_kind(tape, 0) != 8 {
            count = -1
        } else {
            mut scratch = u8_buf(16384)
            mut s_len = hub_ti_copy_obj_str(src, tape, 0, "suite", scratch, 0)
            if s_len <= 0 {
                s_len = u8_write_str(scratch, 0, "suite")
            }
            let f_off = s_len
            let f_len = hub_ti_copy_obj_str(src, tape, 0, "filter", scratch, f_off)
            let passed = hub_ti_obj_i64(src, tape, 0, "passed")
            let failed = hub_ti_obj_i64(src, tape, 0, "failed")
            let skipped = hub_ti_obj_i64(src, tape, 0, "skipped")
            let dur_us = hub_ti_obj_i64(src, tape, 0, "duration_us")
            let jobs = hub_ti_obj_i64(src, tape, 0, "jobs")
            let finished_ms = hub_ti_obj_i64(src, tape, 0, "finished_ms")

            let rid = hub_store_next_run_id(st)
            mut largs = i64_buf(12)
            largs[0] = 0; largs[1] = s_len
            largs[2] = rid
            largs[3] = passed
            largs[4] = failed
            largs[5] = skipped
            largs[6] = dur_us
            largs[7] = jobs
            largs[8] = finished_ms
            largs[9] = 1 // source = .tests
            largs[10] = f_off; largs[11] = f_len
            hub_store_add_launch(st, scratch, largs)

            let base_p = f_off + f_len
            mut ingested = 0
            let tests_idx = json_tape_obj_get(src, tape, 0, "tests")
            if tests_idx >= 0 && json_tape_kind(tape, tests_idx) == 10 {
                mut bargs = i64_buf(16)
                mut dscratch = u8_buf(8192)
                let tend = tape.a[tests_idx]
                mut cur = tests_idx + 1
                while cur < tend {
                    if json_tape_kind(tape, cur) == 8 {
                        mut p = base_p
                        let name_o = p; let name_l = hub_ti_copy_obj_str(src, tape, cur, "name", scratch, p); p += name_l
                        let epic_o = p; let epic_l = hub_ti_copy_obj_str(src, tape, cur, "epic", scratch, p); p += epic_l
                        let feat_o = p; let feat_l = hub_ti_copy_obj_str(src, tape, cur, "feature", scratch, p); p += feat_l
                        let stor_o = p; let stor_l = hub_ti_copy_obj_str(src, tape, cur, "story", scratch, p); p += stor_l
                        let sev_o = p; let sev_l = hub_ti_copy_obj_str(src, tape, cur, "severity", scratch, p); p += sev_l
                        let tags_o = p; let tags_l = hub_ti_copy_obj_str(src, tape, cur, "tags", scratch, p); p += tags_l
                        let own_o = p; let own_l = hub_ti_copy_obj_str(src, tape, cur, "owner", scratch, p); p += own_l
                        let lay_o = p; let lay_l = hub_ti_copy_obj_str(src, tape, cur, "layer", scratch, p); p += lay_l
                        let msg_o = p; let msg_l = hub_ti_copy_obj_str(src, tape, cur, "message", scratch, p); p += msg_l

                        mut tst = 0
                        let st_idx = json_tape_obj_get(src, tape, cur, "status")
                        if st_idx >= 0 {
                            if json_tape_str_eq(src, tape, st_idx, "fail") != 0 { tst = 1 }
                            else if json_tape_str_eq(src, tape, st_idx, "skip") != 0 { tst = 2 }
                        }
                        let tdur = hub_ti_obj_i64(src, tape, cur, "duration_us")
                        let tstart = hub_ti_obj_i64(src, tape, cur, "started_ms")

                        bargs[0] = 0; bargs[1] = s_len
                        bargs[2] = name_o; bargs[3] = name_l
                        bargs[4] = epic_o; bargs[5] = epic_l
                        bargs[6] = feat_o; bargs[7] = feat_l
                        bargs[8] = stor_o; bargs[9] = stor_l
                        bargs[10] = sev_o; bargs[11] = sev_l
                        bargs[12] = tags_o; bargs[13] = tags_l
                        bargs[14] = rid
                        bargs[15] = 1
                        let tseq = hub_store_begin_test(st, scratch, bargs)
                        hub_store_set_test_field(st, tseq, 18, scratch, own_o, own_l)
                        hub_store_set_test_field(st, tseq, 20, scratch, lay_o, lay_l)
                        hub_store_set_test_field(st, tseq, 6, scratch, msg_o, msg_l)
                        hub_store_set_test_meta_nums(st, tseq, tst, tdur, tstart)

                        let desc_l = hub_ti_copy_obj_str(src, tape, cur, "description", dscratch, 0)
                        if desc_l > 0 {
                            hub_store_add_test_detail(st, tseq, 4, dscratch, 0, desc_l, 0, 0)
                        }

                        hub_ti_ingest_steps(st, tseq, src, tape, cur, dscratch)
                        hub_ti_ingest_kv(st, tseq, src, tape, cur, 1, dscratch)
                        hub_ti_ingest_kv(st, tseq, src, tape, cur, 2, dscratch)
                        hub_ti_ingest_kv(st, tseq, src, tape, cur, 3, dscratch)
                        ingested += 1
                    }
                    cur = json_tape_next(tape, cur)
                }
            }
            count = ingested
        }
    }
    return count
}

/// Scans `dir` (typically `.tests`) for `*.json` reports (skipping `latest.json`).
/// When `force == 0`, skips files whose `(name_hash, size, mtime)` signature has not changed.
/// Returns total number of ingested tests.
pub fn hub_store_load_tests_dir(mut st: HubStore, dir: str, force: int) -> int {
    if len(dir) == 0 { return 0 }
    if (io_stat(dir, 1) & 61440) != 16384 { return 0 }
    mut loaded = 0
    region {
        mut listing = u8_buf(32768)
        let ln = io_listdir(dir, listing)
        if ln > 0 {
            mut p = 0
            while p < ln {
                let dtype = listing[p]
                let ns = p + 1
                mut ne = ns
                while ne < ln && listing[ne] != 0 { ne += 1 }
                let flen = ne - ns
                if flen >= 5 && dtype == 8 && hub_ti_ends_json(listing, ns, flen) != 0 {
                    let is_latest = if flen == 11 && u8_eq(listing, ns, 11, "latest.json") != 0 { 1 } else { 0 }
                    if is_latest == 0 {
                        region {
                            mut pb = u8_buf(len(dir) + flen + 8)
                            mut pp = u8_write_str(pb, 0, dir)
                            if pp > 0 && pb[pp - 1] != 47 { pb[pp] = 47; pp += 1 }
                            buf_copy(pb, pp, listing, ns, flen)
                            pp += flen
                            let path = io_string(pb, 0, pp)
                            let fsz = io_stat(path, 0)
                            let fmtime = io_stat(path, 2)
                            let nh = u8_hash(listing, ns, flen)
                            if fsz > 2 && fsz <= 1048576 && hub_store_check_file_sig(st, nh, fsz, fmtime, force) != 0 {
                                let fd = io_open(path, 0)
                                if fd >= 0 {
                                    mut raw = u8_buf(fsz + 8)
                                    mut got = 0
                                    while got < fsz {
                                        let nr = io_read(fd, raw, got, fsz - got)
                                        if nr <= 0 { break }
                                        got += nr
                                    }
                                    io_close(fd)
                                    if got > 2 {
                                        let rc = hub_ingest_test_report_json(st, raw, 0, got)
                                        if rc > 0 { loaded += rc }
                                    }
                                }
                            }
                        }
                    }
                }
                p = ne + 1
            }
        }
    }
    return loaded
}
