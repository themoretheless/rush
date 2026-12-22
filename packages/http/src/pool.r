// ---------------------------------------------------------------------------
// 4. Pooled Connection State & HttpClientFactory (C# SocketsHttpHandler style)
// ---------------------------------------------------------------------------

struct HttpPoolState {
    slot_used: u8_buf,
    slot_ep_hash: i64_buf,
    slot_fd: i64_buf,
    slot_tls: i64_buf,
    slot_created_ns: i64_buf,
    slot_idle_ns: i64_buf,

    cli_active: i64_buf,
    cli_cb_state: i64_buf,
    cli_cb_fails: i64_buf,
    cli_cb_open_until: i64_buf,
    cli_cb_win_start_ns: i64_buf,
    cli_cb_win_total: i64_buf,
    cli_cb_win_fails: i64_buf,
    cli_cb_halfopen_inflight: i64_buf,
    cli_rl_tokens_x1000: i64_buf,
    cli_rl_last_ns: i64_buf,
    cli_bh_inflight: i64_buf,
    cli_rb_tokens_x1000: i64_buf,
    cli_rb_init: u8_buf,
    cli_aimd_limit_x100: i64_buf,
    cli_aimd_min_rtt_ns: i64_buf,
    cli_aimd_inflight: i64_buf,
    cli_aimd_samples: i64_buf,

    // [0]=total_reqs, [1]=total_dials, [2]=total_reuses,
    // [3]=evict_lifetime, [4]=evict_idle, [5]=evict_dead,
    // [6]=stale_retries, [7]=transient_retries, [8]=cb_rejects,
    // [9]=idle_count, [10]=active_count, [11]=max_conns,
    // [12]=rate_limit_rejects, [13]=bulkhead_rejects, [14]=cancellations,
    // [15]=retry_after_hits, [16]=cb_opens, [17]=hedges_launched,
    // [18]=hedges_won, [19]=fallbacks_used,
    // [20]=retry_budget_rejects, [21]=aimd_rejects, [22]=tls_ctx_freed
    meta: i64_buf,
    max_conns: int,
    max_clients: int
}

struct HttpRetryBudgetConfig {
    ratio_pct: int,
    min_tokens: int,
    max_tokens: int
}

struct HttpAimdConfig {
    enabled: int,
    init_limit: int,
    min_limit: int,
    max_limit: int,
    rtt_tol_pct: int,
    backoff_pct: int
}

struct HttpProxyConfig {
    host: str,
    port: int,
    auth: str
}

struct HttpClientConfig {
    host: str,
    port: int,
    is_tls: int,
    max_conns_per_server: int,
    conn_lifetime_ms: int,
    conn_idle_timeout_ms: int,
    connect_timeout_ms: int,
    attempt_timeout_ms: int,
    total_timeout_ms: int,
    max_retries: int,
    retry_base_ms: int,
    retry_backoff_mode: int,
    retry_jitter_mode: int,
    retry_max_delay_ms: int,
    respect_retry_after: int,
    retry_on_500: int,
    retry_non_idempotent: int,
    cb_failure_threshold: int,
    cb_break_ms: int,
    cb_failure_ratio_pct: int,
    cb_min_throughput: int,
    cb_sampling_ms: int,
    rate_limit_rps: int,
    rate_limit_burst: int,
    rate_limit_wait_ms: int,
    bulkhead_max_concurrent: int,
    ct_poll_slice_ms: int,
    hedge_delay_ms: int,
    user_agent: str,
    retry_budget: HttpRetryBudgetConfig,
    aimd: HttpAimdConfig,
    proxy: HttpProxyConfig
}

struct HttpClientFactory {
    pool: Mutex<HttpPoolState>,
    tls_ctx: int,
    next_id: Mutex<i64_buf>,
    max_clients: int,
    pin_sha256: str
}

struct HttpClient {
    factory: HttpClientFactory,
    client_id: int,
    ep_hash: int,
    cfg: HttpClientConfig
}

pub fn http_config_default(host: str, port: int) -> HttpClientConfig {
    return HttpClientConfig {
        host: host,
        port: port,
        is_tls: 0,
        max_conns_per_server: 64,
        conn_lifetime_ms: 120000,
        conn_idle_timeout_ms: 60000,
        connect_timeout_ms: 3000,
        attempt_timeout_ms: 5000,
        total_timeout_ms: 15000,
        max_retries: 2,
        retry_base_ms: 25,
        retry_backoff_mode: 2,
        retry_jitter_mode: 2,
        retry_max_delay_ms: 5000,
        respect_retry_after: 1,
        retry_on_500: 0,
        retry_non_idempotent: 0,
        cb_failure_threshold: 5,
        cb_break_ms: 5000,
        cb_failure_ratio_pct: 0,
        cb_min_throughput: 10,
        cb_sampling_ms: 10000,
        rate_limit_rps: 0,
        rate_limit_burst: 0,
        rate_limit_wait_ms: 0,
        bulkhead_max_concurrent: 0,
        ct_poll_slice_ms: 25,
        hedge_delay_ms: 100,
        user_agent: "http/0.1",
        retry_budget: HttpRetryBudgetConfig { ratio_pct: 0, min_tokens: 10, max_tokens: 100 },
        aimd: HttpAimdConfig { enabled: 0, init_limit: 16, min_limit: 2, max_limit: 128, rtt_tol_pct: 200, backoff_pct: 85 },
        proxy: HttpProxyConfig { host: "", port: 0, auth: "" }
    }
}

pub fn http_config_tls(host: str, port: int) -> HttpClientConfig {
    mut cfg = http_config_default(host, port)
    cfg.is_tls = 1
    return cfg
}

pub fn http_config_standard_resilience(host: str, port: int) -> HttpClientConfig {
    mut cfg = http_config_default(host, port)
    cfg.max_retries = 3
    cfg.retry_base_ms = 50
    cfg.retry_backoff_mode = 2
    cfg.retry_jitter_mode = 2
    cfg.retry_max_delay_ms = 5000
    cfg.respect_retry_after = 1
    cfg.retry_budget = HttpRetryBudgetConfig { ratio_pct: 20, min_tokens: 10, max_tokens: 100 }
    cfg.cb_failure_ratio_pct = 50
    cfg.cb_min_throughput = 10
    cfg.cb_sampling_ms = 10000
    cfg.cb_break_ms = 5000
    cfg.attempt_timeout_ms = 5000
    cfg.total_timeout_ms = 15000
    cfg.ct_poll_slice_ms = 25
    cfg.hedge_delay_ms = 100
    return cfg
}

pub fn http_config_set_retry_budget(
    mut cfg: HttpClientConfig,
    ratio_pct: int,
    min_tokens: int,
    max_tokens: int
) -> HttpClientConfig {
    cfg.retry_budget = HttpRetryBudgetConfig { ratio_pct: ratio_pct, min_tokens: min_tokens, max_tokens: max_tokens }
    return cfg
}

pub fn http_config_set_aimd(
    mut cfg: HttpClientConfig,
    enabled: int,
    init_limit: int,
    min_limit: int,
    max_limit: int,
    rtt_tol_pct: int,
    backoff_pct: int
) -> HttpClientConfig {
    cfg.aimd = HttpAimdConfig {
        enabled: enabled,
        init_limit: init_limit,
        min_limit: min_limit,
        max_limit: max_limit,
        rtt_tol_pct: rtt_tol_pct,
        backoff_pct: backoff_pct
    }
    return cfg
}

fn http_pool_state_new(max_conns: int, max_clients: int) -> HttpPoolState {
    mut m = i64_buf(24)
    m[11] = max_conns
    return HttpPoolState {
        slot_used: u8_buf(max_conns),
        slot_ep_hash: i64_buf(max_conns),
        slot_fd: i64_buf(max_conns),
        slot_tls: i64_buf(max_conns),
        slot_created_ns: i64_buf(max_conns),
        slot_idle_ns: i64_buf(max_conns),
        cli_active: i64_buf(max_clients),
        cli_cb_state: i64_buf(max_clients),
        cli_cb_fails: i64_buf(max_clients),
        cli_cb_open_until: i64_buf(max_clients),
        cli_cb_win_start_ns: i64_buf(max_clients),
        cli_cb_win_total: i64_buf(max_clients),
        cli_cb_win_fails: i64_buf(max_clients),
        cli_cb_halfopen_inflight: i64_buf(max_clients),
        cli_rl_tokens_x1000: i64_buf(max_clients),
        cli_rl_last_ns: i64_buf(max_clients),
        cli_bh_inflight: i64_buf(max_clients),
        cli_rb_tokens_x1000: i64_buf(max_clients),
        cli_rb_init: u8_buf(max_clients),
        cli_aimd_limit_x100: i64_buf(max_clients),
        cli_aimd_min_rtt_ns: i64_buf(max_clients),
        cli_aimd_inflight: i64_buf(max_clients),
        cli_aimd_samples: i64_buf(max_clients),
        meta: m,
        max_conns: max_conns,
        max_clients: max_clients
    }
}

pub fn http_factory_new(max_pool_conns: int, max_clients: int) -> HttpClientFactory {
    mut ps = http_pool_state_new(max_pool_conns, max_clients)
    mut nid = i64_buf(2)
    return HttpClientFactory {
        pool: mutex(ps),
        tls_ctx: 0,
        next_id: mutex(nid),
        max_clients: max_clients,
        pin_sha256: ""
    }
}

pub fn http_factory_new_tls(max_pool_conns: int, max_clients: int, tls_mode: int, ca_path: str) -> HttpClientFactory {
    mut ps = http_pool_state_new(max_pool_conns, max_clients)
    mut nid = i64_buf(2)
    let ctx = io_tls_make(tls_mode, ca_path, "")
    return HttpClientFactory {
        pool: mutex(ps),
        tls_ctx: ctx,
        next_id: mutex(nid),
        max_clients: max_clients,
        pin_sha256: ""
    }
}

pub fn http_factory_new_tls_mem(max_pool_conns: int, max_clients: int, tls_mode: int, ca_pem: str) -> HttpClientFactory {
    mut ps = http_pool_state_new(max_pool_conns, max_clients)
    mut nid = i64_buf(2)
    let cn = len(ca_pem)
    mut cb = u8_buf(cn + 4)
    if cn > 0 { u8_write_str(cb, 0, ca_pem) }
    let ctx = io_tls_make_mem(tls_mode, cb, cn, u8_buf(0), 0)
    return HttpClientFactory {
        pool: mutex(ps),
        tls_ctx: ctx,
        next_id: mutex(nid),
        max_clients: max_clients,
        pin_sha256: ""
    }
}

pub fn http_factory_set_client_cert_pem(mut f: HttpClientFactory, cert_pem: str, key_pem: str) -> int {
    if f.tls_ctx <= 0 { return -22 }
    let cn = len(cert_pem)
    let kn = len(key_pem)
    if cn <= 0 || kn <= 0 { return -22 }
    mut cb = u8_buf(cn + 4)
    mut kb = u8_buf(kn + 4)
    u8_write_str(cb, 0, cert_pem)
    u8_write_str(kb, 0, key_pem)
    let rc = io_tls_set_identity(f.tls_ctx, cb, cn, kb, kn)
    buf_fill(kb, 0)
    return rc
}

fn http_read_file_bytes(path: str, mut out: u8_buf, max_n: int) -> int {
    let fd = io_open(path, 0)
    if fd < 0 { return -1 }
    mut tot = 0
    while tot < max_n {
        let nr = io_read(fd, out, tot, max_n - tot)
        if nr <= 0 { break }
        tot += nr
    }
    io_close(fd)
    return tot
}

pub fn http_factory_set_client_cert_files(mut f: HttpClientFactory, cert_path: str, key_path: str) -> int {
    if f.tls_ctx <= 0 { return -22 }
    mut cb = u8_buf(65536)
    mut kb = u8_buf(65536)
    let cn = http_read_file_bytes(cert_path, cb, 65536)
    let kn = http_read_file_bytes(key_path, kb, 65536)
    if cn <= 0 || kn <= 0 {
        buf_fill(kb, 0)
        return -22
    }
    let rc = io_tls_set_identity(f.tls_ctx, cb, cn, kb, kn)
    buf_fill(kb, 0)
    return rc
}

pub fn http_factory_set_pin_sha256(mut f: HttpClientFactory, pin_hex: str) -> int {
    f.pin_sha256 = pin_hex
    return 0
}

pub fn http_verify_tls_pin(tls: int, pin_sha256: str) -> int {
    if len(pin_sha256) == 0 { return 1 }
    if tls <= 0 { return 0 }
    mut der = u8_buf(16384)
    let n = io_tls_peer_cert(tls, der, 16384)
    if n <= 0 { return 0 }
    let fp = sha256_hex(der, 0, n)
    return x509_pin_matches(fp, pin_sha256)
}

pub fn http_factory_create_client(mut f: HttpClientFactory, mut cfg: HttpClientConfig) -> HttpClient {
    let cid = f.next_id.lock(n => {
        let id = n[0]
        if id + 1 < f.max_clients { n[0] = id + 1 }
        id
    })
    mut eh = http_hash_endpoint(cfg.host, cfg.port, cfg.is_tls)
    if len(cfg.proxy.host) > 0 && cfg.proxy.port > 0 {
        eh = eh ^ http_hash_endpoint(cfg.proxy.host, cfg.proxy.port, 1)
        if len(cfg.proxy.auth) > 0 {
            eh = eh ^ http_hash_endpoint(cfg.proxy.auth, cfg.proxy.port, 0)
        }
    }
    return HttpClient {
        factory: f,
        client_id: cid,
        ep_hash: eh,
        cfg: cfg
    }
}

pub fn http_factory_stats(f: HttpClientFactory, mut out_stats: i64_buf) -> int {
    mut n = len(out_stats)
    if n > 24 { n = 24 }
    if n <= 0 { return 0 }
    return f.pool.lock(st => buf_copy(out_stats, 0, st.meta, 0, n))
}

fn http_rb_deposit_locked(mut st: HttpPoolState, c: HttpClient) -> int {
    let rb = c.cfg.retry_budget
    if rb.ratio_pct <= 0 { return 0 }
    let cid = c.client_id
    if cid < 0 || cid >= st.max_clients { return 0 }
    mut max_tok = rb.max_tokens * 1000
    if max_tok <= 0 { max_tok = rb.min_tokens * 1000 }
    if st.cli_rb_init[cid] == 0 {
        st.cli_rb_init[cid] = 1
        mut init_tok = rb.min_tokens * 1000
        if init_tok > max_tok { init_tok = max_tok }
        st.cli_rb_tokens_x1000[cid] = init_tok
    }
    mut tok = st.cli_rb_tokens_x1000[cid] + rb.ratio_pct * 10
    if tok > max_tok { tok = max_tok }
    st.cli_rb_tokens_x1000[cid] = tok
    return 0
}

fn http_rb_try_consume_locked(mut st: HttpPoolState, c: HttpClient) -> int {
    let rb = c.cfg.retry_budget
    if rb.ratio_pct <= 0 { return 1 }
    let cid = c.client_id
    if cid < 0 || cid >= st.max_clients { return 0 }
    if st.cli_rb_tokens_x1000[cid] >= 1000 {
        st.cli_rb_tokens_x1000[cid] = st.cli_rb_tokens_x1000[cid] - 1000
        return 1
    }
    st.meta[20] = st.meta[20] + 1
    return 0
}

pub fn http_client_retry_budget(c: HttpClient) -> int {
    let cid = c.client_id
    let rb = c.cfg.retry_budget
    let def_min = rb.min_tokens
    return c.factory.pool.lock(st => {
        mut res = def_min
        if st.cli_rb_init[cid] != 0 { res = st.cli_rb_tokens_x1000[cid] / 1000 }
        res
    })
}

pub fn http_client_aimd_limit(c: HttpClient) -> int {
    let cid = c.client_id
    let ac = c.cfg.aimd
    let init_lim = ac.init_limit
    return c.factory.pool.lock(st => {
        let lx = st.cli_aimd_limit_x100[cid]
        mut res = init_lim
        if lx > 0 { res = lx / 100 }
        res
    })
}

fn http_resilience_enter_locked(mut st: HttpPoolState, c: HttpClient, now_ns: int) -> int {
    let cid = c.client_id
    if cid < 0 || cid >= st.max_clients { return http_err_bulkhead() }
    let ac = c.cfg.aimd
    let rb = c.cfg.retry_budget
    if c.cfg.bulkhead_max_concurrent > 0 && st.cli_bh_inflight[cid] >= c.cfg.bulkhead_max_concurrent {
        st.meta[13] = st.meta[13] + 1
        return http_err_bulkhead()
    }
    if ac.enabled != 0 {
        if st.cli_aimd_limit_x100[cid] <= 0 {
            mut init_l = ac.init_limit
            if init_l <= 0 { init_l = 16 }
            st.cli_aimd_limit_x100[cid] = init_l * 100
        }
        let cur_lim = st.cli_aimd_limit_x100[cid] / 100
        if st.cli_aimd_inflight[cid] >= cur_lim {
            st.meta[21] = st.meta[21] + 1
            st.meta[13] = st.meta[13] + 1
            return http_err_bulkhead()
        }
    }
    if c.cfg.rate_limit_rps > 0 {
        mut burst = c.cfg.rate_limit_burst
        if burst <= 0 { burst = c.cfg.rate_limit_rps }
        let max_tok = burst * 1000
        let last = st.cli_rl_last_ns[cid]
        if last == 0 {
            st.cli_rl_last_ns[cid] = now_ns
            st.cli_rl_tokens_x1000[cid] = max_tok
        } else {
            let dt = now_ns - last
            if dt > 0 {
                let add = (dt * c.cfg.rate_limit_rps) / 1000000
                if add > 0 {
                    mut nt = st.cli_rl_tokens_x1000[cid] + add
                    if nt > max_tok { nt = max_tok }
                    st.cli_rl_tokens_x1000[cid] = nt
                    st.cli_rl_last_ns[cid] = now_ns
                }
            }
        }
        if st.cli_rl_tokens_x1000[cid] < 1000 {
            return http_err_rate_limited()
        }
        st.cli_rl_tokens_x1000[cid] = st.cli_rl_tokens_x1000[cid] - 1000
    }
    if c.cfg.bulkhead_max_concurrent > 0 {
        st.cli_bh_inflight[cid] = st.cli_bh_inflight[cid] + 1
    }
    if ac.enabled != 0 {
        st.cli_aimd_inflight[cid] = st.cli_aimd_inflight[cid] + 1
    }
    if rb.ratio_pct > 0 {
        http_rb_deposit_locked(st, c)
    }
    return 0
}

fn http_resilience_finish_locked(mut st: HttpPoolState, c: HttpClient, info: i64_buf) -> int {
    let cid = c.client_id
    if cid < 0 || cid >= st.max_clients { return 0 }
    let ac = c.cfg.aimd
    if c.cfg.bulkhead_max_concurrent > 0 && st.cli_bh_inflight[cid] > 0 {
        st.cli_bh_inflight[cid] = st.cli_bh_inflight[cid] - 1
    }
    if ac.enabled == 0 { return 0 }
    if st.cli_aimd_inflight[cid] > 0 {
        st.cli_aimd_inflight[cid] = st.cli_aimd_inflight[cid] - 1
    }
    let rc = info[0]
    if rc == http_err_cancelled() || rc == http_err_circuit_open() { return 0 }
    let status = info[1]
    let rtt_ns = info[2]

    mut min_lim = ac.min_limit
    if min_lim <= 0 { min_lim = 1 }
    mut max_lim = ac.max_limit
    if max_lim < min_lim { max_lim = min_lim }
    let min_x100 = min_lim * 100
    let max_x100 = max_lim * 100
    mut bpct = ac.backoff_pct
    if bpct <= 0 || bpct >= 100 { bpct = 85 }

    mut lim = st.cli_aimd_limit_x100[cid]
    let congested = rc != 0 || status == 429 || status >= 500
    if congested {
        lim = (lim * bpct) / 100
        if lim < min_x100 { lim = min_x100 }
        st.cli_aimd_limit_x100[cid] = lim
        return 0
    }

    if rtt_ns > 0 {
        mut mrtt = st.cli_aimd_min_rtt_ns[cid]
        let samples = st.cli_aimd_samples[cid] + 1
        st.cli_aimd_samples[cid] = samples
        if mrtt == 0 || rtt_ns < mrtt {
            mrtt = rtt_ns
        } else if (samples & 31) == 0 {
            mrtt = (mrtt * 101) / 100
        }
        st.cli_aimd_min_rtt_ns[cid] = mrtt

        mut tol = ac.rtt_tol_pct
        if tol <= 100 { tol = 200 }
        if mrtt > 0 && rtt_ns * 100 > mrtt * tol {
            lim = (lim * bpct) / 100
            if lim < min_x100 { lim = min_x100 }
        } else {
            lim += 100
            if lim > max_x100 { lim = max_x100 }
        }
        st.cli_aimd_limit_x100[cid] = lim
    }
    return 0
}

fn http_record_metric(f: HttpClientFactory, idx: int) -> int {
    return f.pool.lock(st => { st.meta[idx] = st.meta[idx] + 1; 0 })
}

fn http_close_conn(fd: int, tls: int) -> int {
    if tls > 0 { io_tls_free(tls) }
    if fd >= 0 { io_close(fd) }
    return 0
}

fn http_pop_any_for_close_locked(mut st: HttpPoolState, mut out: i64_buf) -> int {
    mut i = 0
    while i < st.max_conns {
        if st.slot_used[i] != 0 {
            st.slot_used[i] = 0
            st.meta[9] = st.meta[9] - 1
            out[0] = st.slot_fd[i]
            out[1] = st.slot_tls[i]
            return 1
        }
        i += 1
    }
    return 0
}

pub fn http_factory_close(f: HttpClientFactory) -> int {
    mut tmp = i64_buf(4)
    while f.pool.lock(st => http_pop_any_for_close_locked(st, tmp)) != 0 {
        http_close_conn(tmp[0], tmp[1])
    }
    let should_free = f.pool.lock(st => {
        mut do_free = 0
        if st.meta[22] == 0 {
            st.meta[22] = 1
            do_free = 1
        }
        do_free
    })
    if should_free != 0 && f.tls_ctx > 0 {
        io_tls_free(f.tls_ctx)
    }
    return 0
}

// Reaps one expired idle connection (evicts idle sockets past max_idle_ms).
fn http_reap_one_locked(mut st: HttpPoolState, now_ns: int, max_idle_ns: int, mut out: i64_buf) -> int {
    mut i = 0
    while i < st.max_conns {
        if st.slot_used[i] != 0 && (now_ns - st.slot_idle_ns[i] >= max_idle_ns || io_socket(st.slot_fd[i], 0) != 0) {
            st.slot_used[i] = 0
            st.meta[9] = st.meta[9] - 1
            st.meta[4] = st.meta[4] + 1
            out[0] = st.slot_fd[i]
            out[1] = st.slot_tls[i]
            return 1
        }
        i += 1
    }
    return 0
}

pub fn http_factory_reap_idle(f: HttpClientFactory, max_idle_ms: int) -> int {
    let now_ns = clock_ns()
    let max_idle_ns = max_idle_ms * 1000000
    mut tmp = i64_buf(4)
    mut closed = 0
    while f.pool.lock(st => http_reap_one_locked(st, now_ns, max_idle_ns, tmp)) != 0 {
        http_close_conn(tmp[0], tmp[1])
        closed += 1
    }
    return closed
}

// Attempts a single lock-free-IO lease step inside Mutex<HttpPoolState>.
// Return codes:
//   1  : leased hot pooled conn in out[0]=fd, out[1]=tls, out[2]=created_ns
//   0  : must dial fresh conn (cli_active incremented, out[2]=now_ns)
//   2  : evicted 1 stale/expired/dead idle conn in out[0]=fd, out[1]=tls (close outside lock & retry!)
//  -1  : MaxConnectionsPerServer saturated (sleep 1ms outside lock & retry)
//  -2  : Circuit Breaker OPEN (reject immediately)
fn http_pool_lease_step_locked(
    mut st: HttpPoolState,
    c: HttpClient,
    now_ns: int,
    count_req: int,
    mut out: i64_buf
) -> int {
    let cid = c.client_id
    if count_req != 0 {
        st.meta[0] = st.meta[0] + 1
    }

    // Circuit Breaker check (do not mutate Half-Open inflight until lease actually succeeds!)
    let cbs = st.cli_cb_state[cid]
    mut cb_probe = 0
    if cbs == 1 {
        if now_ns < st.cli_cb_open_until[cid] {
            st.meta[8] = st.meta[8] + 1
            return -2
        }
        if st.cli_cb_halfopen_inflight[cid] != 0 {
            st.meta[8] = st.meta[8] + 1
            return -2
        }
        cb_probe = 1
    } else if cbs == 2 {
        if st.cli_cb_halfopen_inflight[cid] != 0 {
            st.meta[8] = st.meta[8] + 1
            return -2
        }
        cb_probe = 1
    }

    if st.cli_active[cid] >= c.cfg.max_conns_per_server {
        return -1
    }

    let life_ns = c.cfg.conn_lifetime_ms * 1000000
    let idle_ns = c.cfg.conn_idle_timeout_ms * 1000000

    // Pick MOST RECENTLY USED matching idle socket (LIFO keeps TCP cwnd hot!)
    mut best = -1
    mut best_idle = -1
    mut i = 0
    while i < st.max_conns {
        if st.slot_used[i] != 0 && st.slot_ep_hash[i] == c.ep_hash {
            if life_ns > 0 && now_ns - st.slot_created_ns[i] >= life_ns {
                st.slot_used[i] = 0
                st.meta[9] = st.meta[9] - 1
                st.meta[3] = st.meta[3] + 1
                out[0] = st.slot_fd[i]
                out[1] = st.slot_tls[i]
                return 2
            }
            if idle_ns > 0 && now_ns - st.slot_idle_ns[i] >= idle_ns {
                st.slot_used[i] = 0
                st.meta[9] = st.meta[9] - 1
                st.meta[4] = st.meta[4] + 1
                out[0] = st.slot_fd[i]
                out[1] = st.slot_tls[i]
                return 2
            }
            if io_socket(st.slot_fd[i], 0) != 0 {
                st.slot_used[i] = 0
                st.meta[9] = st.meta[9] - 1
                st.meta[5] = st.meta[5] + 1
                out[0] = st.slot_fd[i]
                out[1] = st.slot_tls[i]
                return 2
            }
            if st.slot_idle_ns[i] > best_idle {
                best_idle = st.slot_idle_ns[i]
                best = i
            }
        }
        i += 1
    }

    st.cli_active[cid] = st.cli_active[cid] + 1
    st.meta[10] = st.meta[10] + 1
    if cb_probe != 0 {
        st.cli_cb_state[cid] = 2
        st.cli_cb_halfopen_inflight[cid] = 1
    }

    if best >= 0 {
        st.slot_used[best] = 0
        st.meta[9] = st.meta[9] - 1
        st.meta[2] = st.meta[2] + 1
        out[0] = st.slot_fd[best]
        out[1] = st.slot_tls[best]
        out[2] = st.slot_created_ns[best]
        return 1
    }

    st.meta[1] = st.meta[1] + 1
    out[0] = -1
    out[1] = 0
    out[2] = now_ns
    return 0
}

// Releases checked-out connection and updates Circuit Breaker.
// Input io[0..5] = (fd, tls, created_ns, now_ns, keep_alive, cb_outcome) where cb_outcome: 0=ok, 1=failure, 2=ignore.
// Sets io[0..1] = (close_fd, close_tls) if socket shouldn't stay pooled or evicted an oldest idle slot.
fn http_pool_release_locked(
    mut st: HttpPoolState,
    c: HttpClient,
    mut io: i64_buf
) -> int {
    let fd = io[0]
    let tls = io[1]
    let created_ns = io[2]
    let now_ns = io[3]
    let keep_alive = io[4]
    let cb_outcome = io[5]
    let cid = c.client_id
    io[0] = -1
    io[1] = 0

    if st.cli_active[cid] > 0 {
        st.cli_active[cid] = st.cli_active[cid] - 1
        st.meta[10] = st.meta[10] - 1
    }

    if cb_outcome == 0 {
        if st.cli_cb_state[cid] == 2 {
            st.cli_cb_state[cid] = 0
            st.cli_cb_halfopen_inflight[cid] = 0
            st.cli_cb_fails[cid] = 0
            st.cli_cb_win_start_ns[cid] = now_ns
            st.cli_cb_win_total[cid] = 0
            st.cli_cb_win_fails[cid] = 0
        } else {
            st.cli_cb_fails[cid] = 0
            st.cli_cb_state[cid] = 0
            if c.cfg.cb_failure_ratio_pct > 0 {
                let samp_ns = c.cfg.cb_sampling_ms * 1000000
                let wstart = st.cli_cb_win_start_ns[cid]
                if wstart == 0 || (samp_ns > 0 && now_ns - wstart >= samp_ns) {
                    st.cli_cb_win_start_ns[cid] = now_ns
                    st.cli_cb_win_total[cid] = 0
                    st.cli_cb_win_fails[cid] = 0
                }
                st.cli_cb_win_total[cid] = st.cli_cb_win_total[cid] + 1
            }
        }
    } else if cb_outcome == 1 {
        if st.cli_cb_state[cid] == 2 {
            // Failed probe re-opens circuit immediately
            st.cli_cb_state[cid] = 1
            st.cli_cb_halfopen_inflight[cid] = 0
            st.cli_cb_open_until[cid] = now_ns + c.cfg.cb_break_ms * 1000000
            st.meta[16] = st.meta[16] + 1
        } else if c.cfg.cb_failure_ratio_pct > 0 {
            let samp_ns = c.cfg.cb_sampling_ms * 1000000
            let wstart = st.cli_cb_win_start_ns[cid]
            if wstart == 0 || (samp_ns > 0 && now_ns - wstart >= samp_ns) {
                st.cli_cb_win_start_ns[cid] = now_ns
                st.cli_cb_win_total[cid] = 0
                st.cli_cb_win_fails[cid] = 0
            }
            let wt = st.cli_cb_win_total[cid] + 1
            let wf = st.cli_cb_win_fails[cid] + 1
            st.cli_cb_win_total[cid] = wt
            st.cli_cb_win_fails[cid] = wf
            mut min_tp = c.cfg.cb_min_throughput
            if min_tp <= 0 { min_tp = 1 }
            if wt >= min_tp && wf * 100 >= wt * c.cfg.cb_failure_ratio_pct {
                st.cli_cb_state[cid] = 1
                st.cli_cb_open_until[cid] = now_ns + c.cfg.cb_break_ms * 1000000
                st.meta[16] = st.meta[16] + 1
                st.cli_cb_win_total[cid] = 0
                st.cli_cb_win_fails[cid] = 0
                st.cli_cb_win_start_ns[cid] = now_ns
            }
        } else {
            let thr = c.cfg.cb_failure_threshold
            if thr > 0 {
                let nf = st.cli_cb_fails[cid] + 1
                st.cli_cb_fails[cid] = nf
                if nf >= thr {
                    st.cli_cb_state[cid] = 1
                    st.cli_cb_open_until[cid] = now_ns + c.cfg.cb_break_ms * 1000000
                    st.meta[16] = st.meta[16] + 1
                }
            }
        }
    } else if st.cli_cb_state[cid] == 2 {
        // Cancelled or stale-retry Half-Open probe: clear inflight slot without tripping circuit
        st.cli_cb_halfopen_inflight[cid] = 0
    }

    let life_ns = c.cfg.conn_lifetime_ms * 1000000
    let can_pool = keep_alive != 0 && fd >= 0 && (life_ns <= 0 || now_ns - created_ns < life_ns)
    if can_pool == 0 {
        io[0] = fd
        io[1] = tls
        return 0
    }

    mut free_slot = -1
    mut oldest_slot = -1
    mut oldest_idle = now_ns + 1
    mut i = 0
    while i < st.max_conns {
        if st.slot_used[i] == 0 {
            free_slot = i
            break
        }
        if st.slot_idle_ns[i] < oldest_idle {
            oldest_idle = st.slot_idle_ns[i]
            oldest_slot = i
        }
        i += 1
    }

    if free_slot >= 0 {
        st.slot_used[free_slot] = 1
        st.slot_ep_hash[free_slot] = c.ep_hash
        st.slot_fd[free_slot] = fd
        st.slot_tls[free_slot] = tls
        st.slot_created_ns[free_slot] = created_ns
        st.slot_idle_ns[free_slot] = now_ns
        st.meta[9] = st.meta[9] + 1
        return 1
    }

    if oldest_slot >= 0 {
        io[0] = st.slot_fd[oldest_slot]
        io[1] = st.slot_tls[oldest_slot]
        st.slot_ep_hash[oldest_slot] = c.ep_hash
        st.slot_fd[oldest_slot] = fd
        st.slot_tls[oldest_slot] = tls
        st.slot_created_ns[oldest_slot] = created_ns
        st.slot_idle_ns[oldest_slot] = now_ns
        return 1
    }

    io[0] = fd
    io[1] = tls
    return 0
}

fn http_pool_seed_idle_locked(mut st: HttpPoolState, args: i64_buf) -> int {
    let ep_hash = args[0]
    let fd = args[1]
    let tls = args[2]
    let now_ns = args[3]
    mut i = 0
    while i < st.max_conns {
        if st.slot_used[i] == 0 {
            st.slot_used[i] = 1
            st.slot_ep_hash[i] = ep_hash
            st.slot_fd[i] = fd
            st.slot_tls[i] = tls
            st.slot_created_ns[i] = now_ns
            st.slot_idle_ns[i] = now_ns
            st.meta[1] = st.meta[1] + 1
            st.meta[9] = st.meta[9] + 1
            return 1
        }
        i += 1
    }
    return 0
}

fn http_pool_seed_idle(pool: Mutex<HttpPoolState>, ep_hash: int, fd: int, tls: int) -> int {
    mut args = i64_buf(4)
    args[0] = ep_hash
    args[1] = fd
    args[2] = tls
    args[3] = clock_ns()
    return pool.lock(st => http_pool_seed_idle_locked(st, args))
}

