// Flat arena & ring-buffer storage for Hub traces, logs, metrics, tests, and benchmarks.
// Uses pre-allocated u8_buf/i64_buf/f64_buf arenas and JsonWriter from `json` for zero-alloc serialization.

struct HubStore {
    meta: i64_buf,
    text: u8_buf,
    spans: i64_buf,
    logs: i64_buf,
    metrics: i64_buf,
    metric_vals: f64_buf,
    tests: i64_buf,
    test_details: i64_buf,
    launches: i64_buf,
    file_sigs: i64_buf,
    benches: i64_buf,
    bench_vals: f64_buf,
}

// meta layout (24 i64):
//   [0]=started_at_ms, [1]=text_used, [2]=text_cap,
//   [3]=span_count, [4]=log_count, [5]=metric_count,
//   [6]=test_count, [7]=test_pass, [8]=test_fail, [9]=test_skip,
//   [10]=bench_count, [11]=text_wraps,
//   [12]=detail_count, [13]=launch_count, [14]=current_run_id,
//   [15]=file_sig_count

// caps
fn hub_span_cap() -> int { return 256 }
fn hub_log_cap() -> int { return 512 }
fn hub_metric_cap() -> int { return 256 }
fn hub_test_cap() -> int { return 256 }
fn hub_detail_cap() -> int { return 2048 }
fn hub_launch_cap() -> int { return 64 }
fn hub_file_sig_cap() -> int { return 64 }
fn hub_bench_cap() -> int { return 128 }

pub fn hub_store_new() -> HubStore {
    mut m = i64_buf(24)
    m[0] = io_now_ms()
    m[1] = 0
    m[2] = 1048576
    m[14] = 1
    return HubStore {
        meta: m,
        text: u8_buf(1048576),
        spans: i64_buf(256 * 16),
        logs: i64_buf(512 * 10),
        metrics: i64_buf(256 * 10),
        metric_vals: f64_buf(256),
        tests: i64_buf(256 * 28),
        test_details: i64_buf(2048 * 8),
        launches: i64_buf(64 * 16),
        file_sigs: i64_buf(64 * 4),
        benches: i64_buf(128 * 8),
        bench_vals: f64_buf(128 * 4),
    }
}

fn hub_arena_put(mut st: HubStore, src: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return 0 }
    let cap = st.meta[2]
    mut used = st.meta[1]
    if n > cap { return 0 }
    if used + n > cap {
        used = 0
        st.meta[11] = st.meta[11] + 1
    }
    buf_copy(st.text, used, src, off, n)
    st.meta[1] = used + n
    return used
}

pub fn hub_store_span_count(st: HubStore) -> int { return st.meta[3] }
pub fn hub_store_log_count(st: HubStore) -> int { return st.meta[4] }
pub fn hub_store_metric_count(st: HubStore) -> int { return st.meta[5] }
pub fn hub_store_test_count(st: HubStore) -> int { return st.meta[6] }
pub fn hub_store_test_passed(st: HubStore) -> int { return st.meta[7] }
pub fn hub_store_test_failed(st: HubStore) -> int { return st.meta[8] }
pub fn hub_store_test_skipped(st: HubStore) -> int { return st.meta[9] }
pub fn hub_store_bench_count(st: HubStore) -> int { return st.meta[10] }
pub fn hub_store_detail_count(st: HubStore) -> int { return st.meta[12] }
pub fn hub_store_launch_count(st: HubStore) -> int { return st.meta[13] }
pub fn hub_store_current_run_id(st: HubStore) -> int { return st.meta[14] }

pub fn hub_store_next_run_id(mut st: HubStore) -> int {
    let cur = st.meta[14]
    st.meta[14] = cur + 1
    return cur
}

// Checks/updates (name_hash, size, mtime) cache for `.tests/*.json`.
// Returns 1 if new/changed (and records the new signature), 0 if unchanged.
pub fn hub_store_check_file_sig(mut st: HubStore, name_hash: int, size: int, mtime: int, force: int) -> int {
    let cnt = st.meta[15]
    let cap = hub_file_sig_cap()
    mut i = 0
    while i < cnt && i < cap {
        let base = i * 4
        if st.file_sigs[base + 0] == name_hash {
            if force == 0 && st.file_sigs[base + 1] == size && st.file_sigs[base + 2] == mtime {
                return 0
            }
            st.file_sigs[base + 1] = size
            st.file_sigs[base + 2] = mtime
            return 1
        }
        i += 1
    }
    let idx = cnt % cap
    let base = idx * 4
    st.file_sigs[base + 0] = name_hash
    st.file_sigs[base + 1] = size
    st.file_sigs[base + 2] = mtime
    if cnt < cap {
        st.meta[15] = cnt + 1
    }
    return 1
}

// spans stride 16:
//   [0]=suite_off, [1]=suite_len, [2]=test_off, [3]=test_len,
//   [4]=trace_off, [5]=trace_len, [6]=span_off, [7]=span_len,
//   [8]=parent_off, [9]=parent_len, [10]=name_off, [11]=name_len,
//   [12]=t0_ns, [13]=t1_ns, [14]=status (1=OK, 2=ERR)
// Packed into args[0..15] to respect the 8-register ABI call limit.
pub fn hub_store_add_span(mut st: HubStore, src: u8_buf, args: i64_buf) -> int {
    let idx = st.meta[3] % hub_span_cap()
    let base = idx * 16
    mut k = 0
    while k < 6 {
        let s = k * 2
        st.spans[base + s] = hub_arena_put(st, src, args[s], args[s + 1])
        st.spans[base + s + 1] = args[s + 1]
        k += 1
    }
    st.spans[base + 12] = args[12]
    st.spans[base + 13] = args[13]
    st.spans[base + 14] = args[14]
    st.meta[3] = st.meta[3] + 1
    return st.meta[3]
}

// logs stride 10:
//   [0]=suite_off, [1]=suite_len, [2]=test_off, [3]=test_len,
//   [4]=level_off, [5]=level_len, [6]=msg_off, [7]=msg_len, [8]=time_ms
pub fn hub_store_add_log(mut st: HubStore, src: u8_buf, args: i64_buf) -> int {
    let idx = st.meta[4] % hub_log_cap()
    let base = idx * 10
    mut k = 0
    while k < 4 {
        let s = k * 2
        st.logs[base + s] = hub_arena_put(st, src, args[s], args[s + 1])
        st.logs[base + s + 1] = args[s + 1]
        k += 1
    }
    st.logs[base + 8] = args[8]
    st.meta[4] = st.meta[4] + 1
    return st.meta[4]
}

// metrics stride 10 + metric_vals[idx]:
//   [0]=suite_off, [1]=suite_len, [2]=name_off, [3]=name_len,
//   [4]=unit_off, [5]=unit_len, [6]=time_ms
pub fn hub_store_add_metric(mut st: HubStore, src: u8_buf, args: i64_buf, val: float) -> int {
    let idx = st.meta[5] % hub_metric_cap()
    let base = idx * 10
    mut k = 0
    while k < 3 {
        let s = k * 2
        st.metrics[base + s] = hub_arena_put(st, src, args[s], args[s + 1])
        st.metrics[base + s + 1] = args[s + 1]
        k += 1
    }
    st.metrics[base + 6] = args[6]
    st.metric_vals[idx] = val
    st.meta[5] = st.meta[5] + 1
    return st.meta[5]
}

// tests stride 28:
//   [0..1]=suite, [2..3]=name, [4]=status (0=pass, 1=fail, 2=skip, 3=running), [5]=dur_us, [6..7]=msg,
//   [8..9]=epic, [10..11]=feature, [12..13]=story, [14..15]=severity, [16..17]=tags,
//   [18..19]=owner, [20..21]=layer, [22]=run_id, [23]=started_ms, [24]=source (0=live, 1=.tests),
//   [25]=detail_head_seq1 (0=empty, else seq+1), [26]=detail_tail_seq1, [27]=suite_name_hash
fn hub_arena_eq(st: HubStore, off: int, n: int, src: u8_buf, soff: int, sn: int) -> int {
    if n != sn { return 0 }
    if n == 0 { return 1 }
    if off < 0 || off + n > st.meta[2] { return 0 }
    mut i = 0
    while i + 8 <= n {
        if u8_le(st.text, off + i, 8) != u8_le(src, soff + i, 8) { return 0 }
        i += 8
    }
    while i < n {
        if st.text[off + i] != src[soff + i] { return 0 }
        i += 1
    }
    return 1
}

fn hub_pair_hash(src: u8_buf, s_off: int, s_len: int, n_off: int, n_len: int) -> int {
    let h1 = u8_hash(src, s_off, s_len)
    let h2 = u8_hash(src, n_off, n_len)
    return (h1 * 1099511628211) ^ h2
}

fn hub_test_clear_slot(mut st: HubStore, base: int) {
    mut i = 0
    while i < 28 {
        st.tests[base + i] = 0
        i += 1
    }
    return 0
}

pub fn hub_store_find_test_rev(st: HubStore, src: u8_buf, s_off: int, s_len: int, n_off: int, n_len: int, only_pending: int) -> int {
    let count = st.meta[6]
    let cap = hub_test_cap()
    mut low = 0
    if count > cap { low = count - cap }
    let h = hub_pair_hash(src, s_off, s_len, n_off, n_len)
    mut k = count - 1
    while k >= low {
        let base = (k % cap) * 28
        if (only_pending == 0 || st.tests[base + 4] == 3) && st.tests[base + 27] == h {
            if hub_arena_eq(st, st.tests[base + 0], st.tests[base + 1], src, s_off, s_len) != 0 &&
               hub_arena_eq(st, st.tests[base + 2], st.tests[base + 3], src, n_off, n_len) != 0 {
                return k
            }
        }
        k -= 1
    }
    return -1
}

pub fn hub_store_add_test(mut st: HubStore, src: u8_buf, args: i64_buf) -> int {
    let seq = st.meta[6]
    let idx = seq % hub_test_cap()
    let base = idx * 28
    hub_test_clear_slot(st, base)
    st.tests[base + 0] = hub_arena_put(st, src, args[0], args[1])
    st.tests[base + 1] = args[1]
    st.tests[base + 2] = hub_arena_put(st, src, args[2], args[3])
    st.tests[base + 3] = args[3]
    let status = args[4]
    st.tests[base + 4] = status
    st.tests[base + 5] = args[5]
    st.tests[base + 6] = hub_arena_put(st, src, args[6], args[7])
    st.tests[base + 7] = args[7]
    st.tests[base + 22] = st.meta[14]
    st.tests[base + 23] = io_now_ms()
    st.tests[base + 24] = 0
    st.tests[base + 27] = hub_pair_hash(src, args[0], args[1], args[2], args[3])
    st.meta[6] = seq + 1
    if status == 0 {
        st.meta[7] = st.meta[7] + 1
    } else if status == 1 {
        st.meta[8] = st.meta[8] + 1
    } else if status == 2 {
        st.meta[9] = st.meta[9] + 1
    }
    return seq
}

// args (16 i64): [0..1]=suite, [2..3]=name, [4..5]=epic, [6..7]=feature, [8..9]=story,
//                [10..11]=severity, [12..13]=tags, [14]=run_id, [15]=source
pub fn hub_store_begin_test(mut st: HubStore, src: u8_buf, args: i64_buf) -> int {
    let seq = st.meta[6]
    let idx = seq % hub_test_cap()
    let base = idx * 28
    hub_test_clear_slot(st, base)
    st.tests[base + 0] = hub_arena_put(st, src, args[0], args[1])
    st.tests[base + 1] = args[1]
    st.tests[base + 2] = hub_arena_put(st, src, args[2], args[3])
    st.tests[base + 3] = args[3]
    st.tests[base + 4] = 3 // pending/running
    st.tests[base + 8] = hub_arena_put(st, src, args[4], args[5])
    st.tests[base + 9] = args[5]
    st.tests[base + 10] = hub_arena_put(st, src, args[6], args[7])
    st.tests[base + 11] = args[7]
    st.tests[base + 12] = hub_arena_put(st, src, args[8], args[9])
    st.tests[base + 13] = args[9]
    st.tests[base + 14] = hub_arena_put(st, src, args[10], args[11])
    st.tests[base + 15] = args[11]
    st.tests[base + 16] = hub_arena_put(st, src, args[12], args[13])
    st.tests[base + 17] = args[13]
    mut rid = args[14]
    if rid <= 0 { rid = st.meta[14] }
    st.tests[base + 22] = rid
    st.tests[base + 23] = io_now_ms()
    st.tests[base + 24] = args[15]
    st.tests[base + 27] = hub_pair_hash(src, args[0], args[1], args[2], args[3])
    st.meta[6] = seq + 1
    return seq
}

// Updates a pending TEST_START slot matching (suite, name), or appends a new completed test slot.
// args (8 i64): [0..1]=suite, [2..3]=name, [4]=status, [5]=dur_us, [6..7]=msg
pub fn hub_store_finish_test(mut st: HubStore, src: u8_buf, args: i64_buf) -> int {
    let found = hub_store_find_test_rev(st, src, args[0], args[1], args[2], args[3], 1)
    if found >= 0 {
        let base = (found % hub_test_cap()) * 28
        let status = args[4]
        st.tests[base + 4] = status
        st.tests[base + 5] = args[5]
        st.tests[base + 6] = hub_arena_put(st, src, args[6], args[7])
        st.tests[base + 7] = args[7]
        if status == 0 {
            st.meta[7] = st.meta[7] + 1
        } else if status == 1 {
            st.meta[8] = st.meta[8] + 1
        } else if status == 2 {
            st.meta[9] = st.meta[9] + 1
        }
        return found
    }
    return hub_store_add_test(st, src, args)
}

// Directly sets a metadata field pair at `field_slot` (6,8,10,12,14,16,18,20) on `test_seq`.
pub fn hub_store_set_test_field(mut st: HubStore, test_seq: int, field_slot: int, src: u8_buf, off: int, n: int) -> int {
    let count = st.meta[6]
    let cap = hub_test_cap()
    if test_seq < 0 || test_seq >= count || (count > cap && test_seq < count - cap) || n <= 0 { return 0 }
    if field_slot < 0 || field_slot > 20 { return 0 }
    let base = (test_seq % cap) * 28
    st.tests[base + field_slot] = hub_arena_put(st, src, off, n)
    st.tests[base + field_slot + 1] = n
    return 1
}

pub fn hub_store_set_test_meta_nums(mut st: HubStore, test_seq: int, status: int, dur_us: int, started_ms: int) -> int {
    let count = st.meta[6]
    let cap = hub_test_cap()
    if test_seq < 0 || test_seq >= count || (count > cap && test_seq < count - cap) { return 0 }
    let base = (test_seq % cap) * 28
    let prev = st.tests[base + 4]
    st.tests[base + 4] = status
    st.tests[base + 5] = dur_us
    if started_ms > 0 { st.tests[base + 23] = started_ms }
    if prev == 3 {
        if status == 0 {
            st.meta[7] = st.meta[7] + 1
        } else if status == 1 {
            st.meta[8] = st.meta[8] + 1
        } else if status == 2 {
            st.meta[9] = st.meta[9] + 1
        }
    }
    return 1
}

// kind: 0=step, 1=attachment, 2=param, 3=link
// test_details[base+7] chains next detail seq+1 (0=end) for O(T+D) serialization.
pub fn hub_store_add_test_detail(mut st: HubStore, test_seq: int, kind: int, src: u8_buf, k_off: int, k_len: int, v_off: int, v_len: int) -> int {
    let tcount = st.meta[6]
    let tcap = hub_test_cap()
    if test_seq < 0 || test_seq >= tcount || (tcount > tcap && test_seq < tcount - tcap) { return -1 }
    let seq = st.meta[12]
    let dcap = hub_detail_cap()
    let base = (seq % dcap) * 8
    st.test_details[base + 0] = test_seq
    st.test_details[base + 1] = kind
    st.test_details[base + 2] = hub_arena_put(st, src, k_off, k_len)
    st.test_details[base + 3] = k_len
    st.test_details[base + 4] = hub_arena_put(st, src, v_off, v_len)
    st.test_details[base + 5] = v_len
    st.test_details[base + 6] = io_now_ms()
    st.test_details[base + 7] = 0
    let tbase = (test_seq % tcap) * 28
    let seq1 = seq + 1
    let tail1 = st.tests[tbase + 26]
    if tail1 > 0 && tail1 <= seq && (seq < dcap || tail1 - 1 >= seq - dcap) {
        let pbase = ((tail1 - 1) % dcap) * 8
        if st.test_details[pbase + 0] == test_seq {
            st.test_details[pbase + 7] = seq1
        } else {
            st.tests[tbase + 25] = seq1
        }
    } else {
        st.tests[tbase + 25] = seq1
    }
    st.tests[tbase + 26] = seq1
    st.meta[12] = seq1
    return seq
}

// launches stride 16:
//   [0..1]=suite, [2]=run_id, [3]=passed, [4]=failed, [5]=skipped,
//   [6]=dur_us, [7]=jobs, [8]=time_ms, [9]=source (0=live, 1=.tests), [10..11]=filter
pub fn hub_store_add_launch(mut st: HubStore, src: u8_buf, args: i64_buf) -> int {
    let seq = st.meta[13]
    let base = (seq % hub_launch_cap()) * 16
    st.launches[base + 0] = hub_arena_put(st, src, args[0], args[1])
    st.launches[base + 1] = args[1]
    st.launches[base + 2] = args[2]
    st.launches[base + 3] = args[3]
    st.launches[base + 4] = args[4]
    st.launches[base + 5] = args[5]
    st.launches[base + 6] = args[6]
    st.launches[base + 7] = args[7]
    mut tms = args[8]
    if tms <= 0 { tms = io_now_ms() }
    st.launches[base + 8] = tms
    st.launches[base + 9] = args[9]
    st.launches[base + 10] = hub_arena_put(st, src, args[10], args[11])
    st.launches[base + 11] = args[11]
    st.meta[13] = seq + 1
    return seq
}

// benches stride 8 + bench_vals stride 4:
//   ints: [0]=suite_off, [1]=suite_len, [2]=name_off, [3]=name_len, [4]=is_base, [5]=alloc_b
//   vals: [0]=med_ns, [1]=min_ns, [2]=max_ns, [3]=ops_s
pub fn hub_store_add_bench(mut st: HubStore, src: u8_buf, args: i64_buf, vals: f64_buf) -> int {
    let idx = st.meta[10] % hub_bench_cap()
    let base = idx * 8
    st.benches[base + 0] = hub_arena_put(st, src, args[0], args[1])
    st.benches[base + 1] = args[1]
    st.benches[base + 2] = hub_arena_put(st, src, args[2], args[3])
    st.benches[base + 3] = args[3]
    st.benches[base + 4] = args[4]
    st.benches[base + 5] = args[5]
    let vbase = idx * 4
    st.bench_vals[vbase + 0] = vals[0]
    st.bench_vals[vbase + 1] = vals[1]
    st.bench_vals[vbase + 2] = vals[2]
    st.bench_vals[vbase + 3] = vals[3]
    st.meta[10] = st.meta[10] + 1
    return st.meta[10]
}

pub fn hub_write_status_json(st: HubStore, port: int, res_total: int, res_running: int, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "ok"); jw_bool(w, 1)
    jw_key_raw(w, "engine"); jw_str(w, "rush-hub")
    jw_key_raw(w, "port"); jw_i64(w, port)
    jw_key_raw(w, "started_at_ms"); jw_i64(w, st.meta[0])
    jw_key_raw(w, "uptime_ms"); jw_i64(w, io_now_ms() - st.meta[0])
    jw_key_raw(w, "resources_total"); jw_i64(w, res_total)
    jw_key_raw(w, "resources_running"); jw_i64(w, res_running)
    jw_key_raw(w, "spans"); jw_i64(w, st.meta[3])
    jw_key_raw(w, "logs"); jw_i64(w, st.meta[4])
    jw_key_raw(w, "metrics"); jw_i64(w, st.meta[5])
    jw_key_raw(w, "tests"); jw_i64(w, st.meta[6])
    jw_key_raw(w, "tests_passed"); jw_i64(w, st.meta[7])
    jw_key_raw(w, "tests_failed"); jw_i64(w, st.meta[8])
    jw_key_raw(w, "tests_skipped"); jw_i64(w, st.meta[9])
    jw_key_raw(w, "benches"); jw_i64(w, st.meta[10])
    jw_end_obj(w)
    return jw_err(w)
}

pub fn hub_write_traces_json(st: HubStore, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "total"); jw_i64(w, st.meta[3])
    jw_key_raw(w, "spans")
    jw_begin_arr(w)
    mut count = st.meta[3]
    let cap = hub_span_cap()
    mut start = 0
    if count > cap {
        start = count - cap
    }
    mut k = start
    while k < count {
        let base = (k % cap) * 16
        let dur_ns = st.spans[base + 13] - st.spans[base + 12]
        jw_begin_obj(w)
        jw_key_raw(w, "suite"); jw_str_bytes(w, st.text, st.spans[base + 0], st.spans[base + 1])
        jw_key_raw(w, "test"); jw_str_bytes(w, st.text, st.spans[base + 2], st.spans[base + 3])
        jw_key_raw(w, "trace_id"); jw_str_bytes(w, st.text, st.spans[base + 4], st.spans[base + 5])
        jw_key_raw(w, "span_id"); jw_str_bytes(w, st.text, st.spans[base + 6], st.spans[base + 7])
        jw_key_raw(w, "parent_span_id"); jw_str_bytes(w, st.text, st.spans[base + 8], st.spans[base + 9])
        jw_key_raw(w, "name"); jw_str_bytes(w, st.text, st.spans[base + 10], st.spans[base + 11])
        jw_key_raw(w, "t0_ns"); jw_i64(w, st.spans[base + 12])
        jw_key_raw(w, "t1_ns"); jw_i64(w, st.spans[base + 13])
        jw_key_raw(w, "duration_ns"); jw_i64(w, dur_ns)
        jw_key_raw(w, "status"); jw_i64(w, st.spans[base + 14])
        jw_end_obj(w)
        k += 1
    }
    jw_end_arr(w)
    jw_end_obj(w)
    return jw_err(w)
}

pub fn hub_write_logs_json(st: HubStore, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "total"); jw_i64(w, st.meta[4])
    jw_key_raw(w, "logs")
    jw_begin_arr(w)
    mut count = st.meta[4]
    let cap = hub_log_cap()
    mut start = 0
    if count > cap {
        start = count - cap
    }
    mut k = start
    while k < count {
        let base = (k % cap) * 10
        jw_begin_obj(w)
        jw_key_raw(w, "suite"); jw_str_bytes(w, st.text, st.logs[base + 0], st.logs[base + 1])
        jw_key_raw(w, "test"); jw_str_bytes(w, st.text, st.logs[base + 2], st.logs[base + 3])
        jw_key_raw(w, "level"); jw_str_bytes(w, st.text, st.logs[base + 4], st.logs[base + 5])
        jw_key_raw(w, "message"); jw_str_bytes(w, st.text, st.logs[base + 6], st.logs[base + 7])
        jw_key_raw(w, "time_ms"); jw_i64(w, st.logs[base + 8])
        jw_end_obj(w)
        k += 1
    }
    jw_end_arr(w)
    jw_end_obj(w)
    return jw_err(w)
}

pub fn hub_write_metrics_json(st: HubStore, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "total"); jw_i64(w, st.meta[5])
    jw_key_raw(w, "metrics")
    jw_begin_arr(w)
    mut count = st.meta[5]
    let cap = hub_metric_cap()
    mut start = 0
    if count > cap {
        start = count - cap
    }
    mut k = start
    while k < count {
        let idx = k % cap
        let base = idx * 10
        jw_begin_obj(w)
        jw_key_raw(w, "suite"); jw_str_bytes(w, st.text, st.metrics[base + 0], st.metrics[base + 1])
        jw_key_raw(w, "name"); jw_str_bytes(w, st.text, st.metrics[base + 2], st.metrics[base + 3])
        jw_key_raw(w, "unit"); jw_str_bytes(w, st.text, st.metrics[base + 4], st.metrics[base + 5])
        jw_key_raw(w, "value"); jw_f64(w, st.metric_vals[idx])
        jw_key_raw(w, "time_ms"); jw_i64(w, st.metrics[base + 6])
        jw_end_obj(w)
        k += 1
    }
    jw_end_arr(w)
    jw_end_obj(w)
    return jw_err(w)
}

fn hub_write_test_details_arr(st: HubStore, test_seq: int, head1: int, kind: int, k1: str, k2: str, mut w: JsonWriter) {
    jw_begin_arr(w)
    let dcount = st.meta[12]
    let dcap = hub_detail_cap()
    mut dstart = 0
    if dcount > dcap { dstart = dcount - dcap }
    mut cur1 = head1
    mut guard = 0
    while cur1 > 0 && guard < dcap {
        let j = cur1 - 1
        if j < dstart || j >= dcount { break }
        let db = (j % dcap) * 8
        if st.test_details[db + 0] != test_seq { break }
        if st.test_details[db + 1] == kind {
            if kind == 0 {
                jw_str_bytes(w, st.text, st.test_details[db + 2], st.test_details[db + 3])
            } else {
                jw_begin_obj(w)
                jw_key_raw(w, k1); jw_str_bytes(w, st.text, st.test_details[db + 2], st.test_details[db + 3])
                jw_key_raw(w, k2); jw_str_bytes(w, st.text, st.test_details[db + 4], st.test_details[db + 5])
                jw_end_obj(w)
            }
        }
        cur1 = st.test_details[db + 7]
        guard += 1
    }
    jw_end_arr(w)
    return 0
}

pub fn hub_write_tests_json(st: HubStore, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "total"); jw_i64(w, st.meta[6])
    jw_key_raw(w, "passed"); jw_i64(w, st.meta[7])
    jw_key_raw(w, "failed"); jw_i64(w, st.meta[8])
    jw_key_raw(w, "skipped"); jw_i64(w, st.meta[9])
    jw_key_raw(w, "launches")
    jw_begin_arr(w)
    let lcount = st.meta[13]
    let lcap = hub_launch_cap()
    mut lstart = 0
    if lcount > lcap { lstart = lcount - lcap }
    mut lk = lstart
    while lk < lcount {
        let lb = (lk % lcap) * 16
        jw_begin_obj(w)
        jw_key_raw(w, "id"); jw_i64(w, st.launches[lb + 2])
        jw_key_raw(w, "suite"); jw_str_bytes(w, st.text, st.launches[lb + 0], st.launches[lb + 1])
        jw_key_raw(w, "passed"); jw_i64(w, st.launches[lb + 3])
        jw_key_raw(w, "failed"); jw_i64(w, st.launches[lb + 4])
        jw_key_raw(w, "skipped"); jw_i64(w, st.launches[lb + 5])
        jw_key_raw(w, "duration_us"); jw_i64(w, st.launches[lb + 6])
        jw_key_raw(w, "jobs"); jw_i64(w, st.launches[lb + 7])
        jw_key_raw(w, "time_ms"); jw_i64(w, st.launches[lb + 8])
        jw_key_raw(w, "source")
        if st.launches[lb + 9] == 1 { jw_str(w, ".tests") } else { jw_str(w, "live") }
        jw_key_raw(w, "filter"); jw_str_bytes(w, st.text, st.launches[lb + 10], st.launches[lb + 11])
        jw_end_obj(w)
        lk += 1
    }
    jw_end_arr(w)
    jw_key_raw(w, "tests")
    jw_begin_arr(w)
    let count = st.meta[6]
    let cap = hub_test_cap()
    mut start = 0
    if count > cap {
        start = count - cap
    }
    mut k = start
    while k < count {
        let base = (k % cap) * 28
        let status = st.tests[base + 4]
        if status != 3 {
            jw_begin_obj(w)
            jw_key_raw(w, "id"); jw_i64(w, k)
            jw_key_raw(w, "run_id"); jw_i64(w, st.tests[base + 22])
            jw_key_raw(w, "suite"); jw_str_bytes(w, st.text, st.tests[base + 0], st.tests[base + 1])
            jw_key_raw(w, "name"); jw_str_bytes(w, st.text, st.tests[base + 2], st.tests[base + 3])
            jw_key_raw(w, "status")
            if status == 0 {
                jw_str(w, "pass")
            } else if status == 1 {
                jw_str(w, "fail")
            } else {
                jw_str(w, "skip")
            }
            jw_key_raw(w, "duration_us"); jw_i64(w, st.tests[base + 5])
            jw_key_raw(w, "message"); jw_str_bytes(w, st.text, st.tests[base + 6], st.tests[base + 7])
            jw_key_raw(w, "started_ms"); jw_i64(w, st.tests[base + 23])
            jw_key_raw(w, "source")
            if st.tests[base + 24] == 1 { jw_str(w, ".tests") } else { jw_str(w, "live") }
            jw_key_raw(w, "epic"); jw_str_bytes(w, st.text, st.tests[base + 8], st.tests[base + 9])
            jw_key_raw(w, "feature"); jw_str_bytes(w, st.text, st.tests[base + 10], st.tests[base + 11])
            jw_key_raw(w, "story"); jw_str_bytes(w, st.text, st.tests[base + 12], st.tests[base + 13])
            jw_key_raw(w, "severity")
            if st.tests[base + 15] > 0 {
                jw_str_bytes(w, st.text, st.tests[base + 14], st.tests[base + 15])
            } else {
                jw_str(w, "normal")
            }
            jw_key_raw(w, "tags"); jw_str_bytes(w, st.text, st.tests[base + 16], st.tests[base + 17])
            jw_key_raw(w, "owner"); jw_str_bytes(w, st.text, st.tests[base + 18], st.tests[base + 19])
            jw_key_raw(w, "layer"); jw_str_bytes(w, st.text, st.tests[base + 20], st.tests[base + 21])
            let dh = st.tests[base + 25]
            jw_key_raw(w, "steps"); hub_write_test_details_arr(st, k, dh, 0, "", "", w)
            jw_key_raw(w, "attachments"); hub_write_test_details_arr(st, k, dh, 1, "key", "value", w)
            jw_key_raw(w, "params"); hub_write_test_details_arr(st, k, dh, 2, "key", "value", w)
            jw_key_raw(w, "links"); hub_write_test_details_arr(st, k, dh, 3, "kind", "target", w)
            jw_end_obj(w)
        }
        k += 1
    }
    jw_end_arr(w)
    jw_end_obj(w)
    return jw_err(w)
}

pub fn hub_write_benches_json(st: HubStore, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "total"); jw_i64(w, st.meta[10])
    jw_key_raw(w, "benches")
    jw_begin_arr(w)
    mut count = st.meta[10]
    let cap = hub_bench_cap()
    mut start = 0
    if count > cap {
        start = count - cap
    }
    mut k = start
    while k < count {
        let idx = k % cap
        let base = idx * 8
        let vbase = idx * 4
        jw_begin_obj(w)
        jw_key_raw(w, "suite"); jw_str_bytes(w, st.text, st.benches[base + 0], st.benches[base + 1])
        jw_key_raw(w, "name"); jw_str_bytes(w, st.text, st.benches[base + 2], st.benches[base + 3])
        jw_key_raw(w, "median_ns"); jw_f64(w, st.bench_vals[vbase + 0])
        jw_key_raw(w, "min_ns"); jw_f64(w, st.bench_vals[vbase + 1])
        jw_key_raw(w, "max_ns"); jw_f64(w, st.bench_vals[vbase + 2])
        jw_key_raw(w, "ops_per_sec"); jw_f64(w, st.bench_vals[vbase + 3])
        jw_key_raw(w, "is_baseline"); jw_bool(w, st.benches[base + 4])
        jw_key_raw(w, "alloc_bytes"); jw_i64(w, st.benches[base + 5])
        jw_end_obj(w)
        k += 1
    }
    jw_end_arr(w)
    jw_end_obj(w)
    return jw_err(w)
}
