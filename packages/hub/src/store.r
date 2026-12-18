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
    benches: i64_buf,
    bench_vals: f64_buf,
}

// meta layout (16 i64):
//   [0]=started_at_ms, [1]=text_used, [2]=text_cap,
//   [3]=span_count, [4]=log_count, [5]=metric_count,
//   [6]=test_count, [7]=test_pass, [8]=test_fail, [9]=test_skip,
//   [10]=bench_count, [11]=text_wraps

// caps
fn hub_span_cap() -> int { return 256 }
fn hub_log_cap() -> int { return 512 }
fn hub_metric_cap() -> int { return 256 }
fn hub_test_cap() -> int { return 256 }
fn hub_bench_cap() -> int { return 128 }

pub fn hub_store_new() -> HubStore {
    mut m = i64_buf(16)
    m[0] = io_now_ms()
    m[1] = 0
    m[2] = 524288
    return HubStore {
        meta: m,
        text: u8_buf(524288),
        spans: i64_buf(256 * 16),
        logs: i64_buf(512 * 10),
        metrics: i64_buf(256 * 10),
        metric_vals: f64_buf(256),
        tests: i64_buf(256 * 12),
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

// tests stride 12:
//   [0]=suite_off, [1]=suite_len, [2]=name_off, [3]=name_len,
//   [4]=status (0=pass, 1=fail, 2=skip), [5]=dur_us,
//   [6]=msg_off, [7]=msg_len
pub fn hub_store_add_test(mut st: HubStore, src: u8_buf, args: i64_buf) -> int {
    let idx = st.meta[6] % hub_test_cap()
    let base = idx * 12
    st.tests[base + 0] = hub_arena_put(st, src, args[0], args[1])
    st.tests[base + 1] = args[1]
    st.tests[base + 2] = hub_arena_put(st, src, args[2], args[3])
    st.tests[base + 3] = args[3]
    let status = args[4]
    st.tests[base + 4] = status
    st.tests[base + 5] = args[5]
    st.tests[base + 6] = hub_arena_put(st, src, args[6], args[7])
    st.tests[base + 7] = args[7]
    st.meta[6] = st.meta[6] + 1
    if status == 0 {
        st.meta[7] = st.meta[7] + 1
    } else if status == 1 {
        st.meta[8] = st.meta[8] + 1
    } else {
        st.meta[9] = st.meta[9] + 1
    }
    return st.meta[6]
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

pub fn hub_write_tests_json(st: HubStore, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "total"); jw_i64(w, st.meta[6])
    jw_key_raw(w, "passed"); jw_i64(w, st.meta[7])
    jw_key_raw(w, "failed"); jw_i64(w, st.meta[8])
    jw_key_raw(w, "skipped"); jw_i64(w, st.meta[9])
    jw_key_raw(w, "tests")
    jw_begin_arr(w)
    mut count = st.meta[6]
    let cap = hub_test_cap()
    mut start = 0
    if count > cap {
        start = count - cap
    }
    mut k = start
    while k < count {
        let base = (k % cap) * 12
        let status = st.tests[base + 4]
        jw_begin_obj(w)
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
        jw_end_obj(w)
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
