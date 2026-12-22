struct HttpFactory {
    h1_plain: HttpClientFactory,
    h1_tls_sys: HttpClientFactory,
    h1_tls_dev: HttpClientFactory,
    h1_tls_ca: HttpClientFactory,
    h2_tls_sys: int,
    h2_tls_dev: int,
    h2_tls_ca: int,
    h3_ctx_sys: int,
    h3_ctx_dev: int,
    h3_ctx_ca: int,
    proto_cache: Mutex<HttpProtoCache>,
    has_ca: int,
    ca_file: str,
    pin_sha256: str,
    max_conns: int,
    clients_created: atomic_i64,
    h_box: Mutex<HttpHandlerBox>,
    h_count: atomic_i64
}

fn http_factory_build_core(
    max_conns: int,
    max_clients: int,
    ca_file: str,
    h_box: Mutex<HttpHandlerBox>,
    h_count: atomic_i64
) -> HttpFactory {
    mut mc = max_conns
    if mc < 4 { mc = 4 }
    mut mcl = max_clients
    if mcl < 4 { mcl = 4 }

    mut h1p = http_factory_new(mc, mcl)
    mut h1s = http_factory_new_tls(mc, mcl, 3, "")
    mut h1d = http_factory_new_tls(mc, mcl, 2, "")
    mut has_ca = 0
    mut h1c = http_factory_new(1, 1)
    mut h2c = 0
    mut h3c = 0
    if len(ca_file) > 0 {
        has_ca = 1
        h1c = http_factory_new_tls(mc, mcl, 1, ca_file)
        h2c = io_tls_make(1, ca_file, "")
        h3c = http3_ctx_new(1, ca_file, "")
    }

    let h2s = io_tls_make(3, "", "")
    let h2d = io_tls_make(2, "", "")
    let h3s = http3_ctx_new(3, "", "")
    let h3d = http3_ctx_new(2, "", "")

    return HttpFactory {
        h1_plain: h1p,
        h1_tls_sys: h1s,
        h1_tls_dev: h1d,
        h1_tls_ca: h1c,
        h2_tls_sys: h2s,
        h2_tls_dev: h2d,
        h2_tls_ca: h2c,
        h3_ctx_sys: h3s,
        h3_ctx_dev: h3d,
        h3_ctx_ca: h3c,
        proto_cache: http_proto_cache_new(),
        has_ca: has_ca,
        ca_file: ca_file,
        pin_sha256: "",
        max_conns: mc,
        clients_created: atomic_i64(0),
        h_box: h_box,
        h_count: h_count
    }
}

pub fn http_factory_with_ca(max_conns: int, max_clients: int, ca_file: str) -> HttpFactory {
    return http_factory_build_core(max_conns, max_clients, ca_file, http_hbox_new(), atomic_i64(0))
}

pub fn http_factory() -> HttpFactory {
    return http_factory_with_ca(64, 64, "")
}

pub fn http_factory_with_tls_pem(
    max_conns: int, max_clients: int,
    ca_pem: str, client_cert_pem: str, client_key_pem: str,
    pin_sha256: str
) -> HttpFactory {
    mut mc = max_conns
    if mc < 4 { mc = 4 }
    mut mcl = max_clients
    if mcl < 4 { mcl = 4 }
    mut h1p = http_factory_new(mc, mcl)
    mut h1s = http_factory_new_tls(mc, mcl, 3, "")
    mut h1d = http_factory_new_tls(mc, mcl, 2, "")
    mut has_ca = 0
    mut h1c = http_factory_new(1, 1)
    mut h2c = 0
    mut h3c = 0
    if len(ca_pem) > 0 {
        has_ca = 1
        h1c = http_factory_new_tls_mem(mc, mcl, 1, ca_pem)
        let cn = len(ca_pem)
        mut cb = u8_buf(cn + 4)
        u8_write_str(cb, 0, ca_pem)
        h2c = io_tls_make_mem(1, cb, cn, u8_buf(0), 0)
        if len(client_cert_pem) > 0 && len(client_key_pem) > 0 {
            let _rc1 = http_factory_set_client_cert_pem(h1c, client_cert_pem, client_key_pem)
            let ccn = len(client_cert_pem)
            let ckn = len(client_key_pem)
            mut ccb = u8_buf(ccn + 4)
            mut ckb = u8_buf(ckn + 4)
            u8_write_str(ccb, 0, client_cert_pem)
            u8_write_str(ckb, 0, client_key_pem)
            let _rc2 = io_tls_set_identity(h2c, ccb, ccn, ckb, ckn)
            buf_fill(ckb, 0)
        }
    }
    if len(pin_sha256) > 0 {
        http_factory_set_pin_sha256(h1c, pin_sha256)
        http_factory_set_pin_sha256(h1s, pin_sha256)
        http_factory_set_pin_sha256(h1d, pin_sha256)
    }
    let h2s = io_tls_make(3, "", "")
    let h2d = io_tls_make(2, "", "")
    let h3s = http3_ctx_new(3, "", "")
    let h3d = http3_ctx_new(2, "", "")
    return HttpFactory {
        h1_plain: h1p,
        h1_tls_sys: h1s,
        h1_tls_dev: h1d,
        h1_tls_ca: h1c,
        h2_tls_sys: h2s,
        h2_tls_dev: h2d,
        h2_tls_ca: h2c,
        h3_ctx_sys: h3s,
        h3_ctx_dev: h3d,
        h3_ctx_ca: h3c,
        proto_cache: http_proto_cache_new(),
        has_ca: has_ca,
        ca_file: "",
        pin_sha256: pin_sha256,
        max_conns: mc,
        clients_created: atomic_i64(0),
        h_box: http_hbox_new(),
        h_count: atomic_i64(0)
    }
}

pub fn http_factory_set_mtls_pem(mut f: HttpFactory, cert_pem: str, key_pem: str) -> int {
    let cn = len(cert_pem)
    let kn = len(key_pem)
    if cn <= 0 || kn <= 0 { return -22 }
    mut cb = u8_buf(cn + 4)
    mut kb = u8_buf(kn + 4)
    u8_write_str(cb, 0, cert_pem)
    u8_write_str(kb, 0, key_pem)
    mut rc = 0
    if f.h1_tls_sys.tls_ctx > 0 { rc = io_tls_set_identity(f.h1_tls_sys.tls_ctx, cb, cn, kb, kn) }
    if f.h1_tls_dev.tls_ctx > 0 { let _r = io_tls_set_identity(f.h1_tls_dev.tls_ctx, cb, cn, kb, kn) }
    if f.has_ca != 0 && f.h1_tls_ca.tls_ctx > 0 { rc = io_tls_set_identity(f.h1_tls_ca.tls_ctx, cb, cn, kb, kn) }
    if f.h2_tls_sys > 0 { let _r = io_tls_set_identity(f.h2_tls_sys, cb, cn, kb, kn) }
    if f.h2_tls_dev > 0 { let _r = io_tls_set_identity(f.h2_tls_dev, cb, cn, kb, kn) }
    if f.h2_tls_ca > 0 { let _r = io_tls_set_identity(f.h2_tls_ca, cb, cn, kb, kn) }
    buf_fill(kb, 0)
    return rc
}

pub fn http_factory_set_pin_sha256_all(mut f: HttpFactory, pin_hex: str) -> int {
    f.pin_sha256 = pin_hex
    http_factory_set_pin_sha256(f.h1_tls_sys, pin_hex)
    http_factory_set_pin_sha256(f.h1_tls_dev, pin_hex)
    http_factory_set_pin_sha256(f.h1_tls_ca, pin_hex)
    return 0
}

fn http_factory_ref(f: HttpFactory) -> HttpFactory {
    return HttpFactory {
        h1_plain: http_fac_mut_ref(f.h1_plain),
        h1_tls_sys: http_fac_mut_ref(f.h1_tls_sys),
        h1_tls_dev: http_fac_mut_ref(f.h1_tls_dev),
        h1_tls_ca: http_fac_mut_ref(f.h1_tls_ca),
        h2_tls_sys: f.h2_tls_sys,
        h2_tls_dev: f.h2_tls_dev,
        h2_tls_ca: f.h2_tls_ca,
        h3_ctx_sys: f.h3_ctx_sys,
        h3_ctx_dev: f.h3_ctx_dev,
        h3_ctx_ca: f.h3_ctx_ca,
        proto_cache: f.proto_cache,
        has_ca: f.has_ca,
        ca_file: f.ca_file,
        pin_sha256: f.pin_sha256,
        max_conns: f.max_conns,
        clients_created: f.clients_created,
        h_box: f.h_box,
        h_count: f.h_count
    }
}

struct Http {
    version: int,
    timeout_ms: int,
    is_open_flag: int,
    is_tls_flag: int,
    max_streams: int,
    origin_host: str,
    origin_port: int,
    opts_insecure: int,
    factory: HttpFactory,
    proto_cache: Mutex<HttpProtoCache>,
    h1_cli: HttpClient,
    h1_async: HttpAsyncPool,
    h2: Http2Conn,
    h3: Http3Conn,
    ex: HttpExchange,
    cts: HttpCts,
    post_buf: u8_buf,
    h3_slots: i64_buf,
    stream_st: i64_buf,
    fac_h_box: Mutex<HttpHandlerBox>,
    fac_h_count: atomic_i64,
    cli_h_slots: dyn HttpHandler[],
    cli_h_count: atomic_i64,
    ctx_meta: i64_buf,
    ctx_path_buf: u8_buf,
    exec_pair: i64_buf
}

fn http_factory_pick_h1_fac(f: HttpFactory, opts: HttpOptions) -> HttpClientFactory {
    if opts.tls == 0 { return http_fac_mut_ref(f.h1_plain) }
    if opts.insecure != 0 { return http_fac_mut_ref(f.h1_tls_dev) }
    if f.has_ca != 0 { return http_fac_mut_ref(f.h1_tls_ca) }
    return http_fac_mut_ref(f.h1_tls_sys)
}

fn http_factory_pick_qctx(f: HttpFactory, opts: HttpOptions) -> int {
    if opts.insecure != 0 { return f.h3_ctx_dev }
    if f.has_ca != 0 { return f.h3_ctx_ca }
    return f.h3_ctx_sys
}

fn http_from_factory_v1_proxy(
    f: HttpFactory,
    host: str,
    port: int,
    opts: HttpOptions,
    mut cli_slots: dyn HttpHandler[],
    cli_cnt: atomic_i64,
    proxy: HttpProxyConfig
) -> Http {
    mut ms = opts.max_streams
    if ms <= 0 { ms = 16 } else if ms < 4 { ms = 4 }
    mut aw = opts.async_workers
    if aw <= 0 { aw = 4 }
    mut tmo = opts.timeout_ms
    if tmo <= 0 { tmo = 5000 }
    mut rq = opts.req_buf_cap
    if rq <= 0 { rq = 4096 } else if rq < 512 { rq = 512 }
    mut rs = opts.resp_buf_cap
    if rs <= 0 { rs = 65536 } else if rs < 1024 { rs = 1024 }
    mut mh = opts.max_hdrs
    if mh <= 0 { mh = 32 } else if mh < 8 { mh = 8 }
    mut ret = opts.retries
    if ret < 0 { ret = 0 }

    mut fac = http_factory_pick_h1_fac(http_factory_ref(f), http_opts_copy(opts))
    mut cfg = http_config_default(host, port)
    if opts.tls != 0 { cfg = http_config_tls(host, port) }
    cfg.max_conns_per_server = ms
    cfg.max_retries = ret
    if ret == 0 { cfg.cb_failure_threshold = 0 }
    cfg.attempt_timeout_ms = tmo
    cfg.total_timeout_ms = tmo
    cfg.proxy = HttpProxyConfig { host: proxy.host, port: proxy.port, auth: proxy.auth }

    mut cli = http_factory_create_client(fac, cfg)
    mut cli_async = http_factory_create_client(fac, cfg)
    mut hap = http_async_pool_new(cli_async, aw, ms, rq, rs, mh)
    mut h2 = h2_conn_invalid(host, port, 0)
    mut h3 = h3_conn_invalid(host, port)
    mut ex = http_exchange_new(rq, rs, mh)
    mut cts = http_cts_new()
    mut open_ok = 1
    if opts.tls != 0 && fac.tls_ctx <= 0 { open_ok = 0 }

    mut tls_f = 0
    if opts.tls != 0 { tls_f = 1 }

    return Http {
        version: 1,
        timeout_ms: tmo,
        is_open_flag: open_ok,
        is_tls_flag: tls_f,
        max_streams: ms,
        origin_host: host,
        origin_port: port,
        opts_insecure: opts.insecure,
        factory: http_factory_ref(f),
        proto_cache: f.proto_cache,
        h1_cli: cli,
        h1_async: hap,
        h2: h2,
        h3: h3,
        ex: ex,
        cts: cts,
        post_buf: u8_buf(rq),
        h3_slots: i64_buf(4),
        stream_st: i64_buf(16),
        fac_h_box: f.h_box,
        fac_h_count: f.h_count,
        cli_h_slots: cli_slots,
        cli_h_count: cli_cnt,
        ctx_meta: i64_buf(32),
        ctx_path_buf: u8_buf(3072),
        exec_pair: i64_buf(4)
    }
}

fn http_from_factory_v1(
    f: HttpFactory,
    host: str,
    port: int,
    opts: HttpOptions,
    mut cli_slots: dyn HttpHandler[],
    cli_cnt: atomic_i64
) -> Http {
    return http_from_factory_v1_proxy(f, host, port, opts, cli_slots, cli_cnt, HttpProxyConfig { host: "", port: 0, auth: "" })
}

fn http_from_factory_v2_from_conn(
    f: HttpFactory,
    host: str,
    port: int,
    opts: HttpOptions,
    mut h2: Http2Conn,
    mut cli_slots: dyn HttpHandler[],
    cli_cnt: atomic_i64
) -> Http {
    mut ms = opts.max_streams
    if ms <= 0 { ms = 16 } else if ms < 4 { ms = 4 }
    mut tmo = opts.timeout_ms
    if tmo <= 0 { tmo = 5000 }
    mut rq = opts.req_buf_cap
    if rq <= 0 { rq = 4096 } else if rq < 512 { rq = 512 }
    mut rs = opts.resp_buf_cap
    if rs <= 0 { rs = 65536 } else if rs < 1024 { rs = 1024 }
    mut mh = opts.max_hdrs
    if mh <= 0 { mh = 32 } else if mh < 8 { mh = 8 }

    let open_ok = http2_is_open(h2)
    mut fac = http_fac_mut_ref(f.h1_plain)
    mut cli = http_factory_create_client(fac, http_config_default(host, port))
    mut hap = http_async_pool_new(cli, 1, 2, 256, 512, 8)
    mut cli_main = http_factory_create_client(fac, http_config_default(host, port))
    mut h3 = h3_conn_invalid(host, port)
    mut ex = http_exchange_new(rq, rs + mh * 128, mh)
    mut cts = http_cts_new()

    return Http {
        version: 2,
        timeout_ms: tmo,
        is_open_flag: open_ok,
        is_tls_flag: h2.is_tls,
        max_streams: ms,
        origin_host: host,
        origin_port: port,
        opts_insecure: opts.insecure,
        factory: http_factory_ref(f),
        proto_cache: f.proto_cache,
        h1_cli: cli_main,
        h1_async: hap,
        h2: h2,
        h3: h3,
        ex: ex,
        cts: cts,
        post_buf: u8_buf(rq),
        h3_slots: i64_buf(4),
        stream_st: i64_buf(16),
        fac_h_box: f.h_box,
        fac_h_count: f.h_count,
        cli_h_slots: cli_slots,
        cli_h_count: cli_cnt,
        ctx_meta: i64_buf(32),
        ctx_path_buf: u8_buf(3072),
        exec_pair: i64_buf(4)
    }
}

fn http_from_factory_v2_proxy(
    f: HttpFactory,
    host: str,
    port: int,
    opts: HttpOptions,
    mut cli_slots: dyn HttpHandler[],
    cli_cnt: atomic_i64,
    proxy: HttpProxyConfig
) -> Http {
    mut ms = opts.max_streams
    if ms <= 0 { ms = 16 } else if ms < 4 { ms = 4 }
    mut rs = opts.resp_buf_cap
    if rs <= 0 { rs = 65536 } else if rs < 1024 { rs = 1024 }

    mut tls_ctx = 0
    if opts.tls != 0 {
        if opts.insecure != 0 { tls_ctx = f.h2_tls_dev }
        else if f.has_ca != 0 { tls_ctx = f.h2_tls_ca }
        else { tls_ctx = f.h2_tls_sys }
    }
    mut h2 = h2_conn_invalid(host, port, opts.tls)
    if opts.tls == 0 || tls_ctx > 0 {
        if opts.tls != 0 && len(proxy.host) > 0 && proxy.port > 0 {
            h2 = http2_connect_proxy(host, port, tls_ctx, ms, rs, proxy)
        } else {
            h2 = http2_connect(host, port, opts.tls, tls_ctx, ms, rs)
        }
        if opts.tls != 0 && h2.tls > 0 && len(f.pin_sha256) > 0 {
            if http_verify_tls_pin(h2.tls, f.pin_sha256) == 0 {
                http2_close(h2)
                h2 = h2_conn_invalid(host, port, opts.tls)
            }
        }
    }
    return http_from_factory_v2_from_conn(f, host, port, http_opts_copy(opts), h2, cli_slots, cli_cnt)
}

fn http_from_factory_v2(
    f: HttpFactory,
    host: str,
    port: int,
    opts: HttpOptions,
    mut cli_slots: dyn HttpHandler[],
    cli_cnt: atomic_i64
) -> Http {
    return http_from_factory_v2_proxy(f, host, port, opts, cli_slots, cli_cnt, HttpProxyConfig { host: "", port: 0, auth: "" })
}

fn http_from_factory_v3_from_conn(
    f: HttpFactory,
    host: str,
    port: int,
    opts: HttpOptions,
    mut h3: Http3Conn,
    mut cli_slots: dyn HttpHandler[],
    cli_cnt: atomic_i64
) -> Http {
    mut ms = opts.max_streams
    if ms <= 0 { ms = 16 } else if ms < 4 { ms = 4 }
    mut tmo = opts.timeout_ms
    if tmo <= 0 { tmo = 5000 }
    mut rq = opts.req_buf_cap
    if rq <= 0 { rq = 4096 } else if rq < 512 { rq = 512 }
    mut rs = opts.resp_buf_cap
    if rs <= 0 { rs = 65536 } else if rs < 1024 { rs = 1024 }
    mut mh = opts.max_hdrs
    if mh <= 0 { mh = 32 } else if mh < 8 { mh = 8 }

    let open_ok = http3_is_open(h3)
    mut fac = http_fac_mut_ref(f.h1_plain)
    mut cli = http_factory_create_client(fac, http_config_default(host, port))
    mut hap = http_async_pool_new(cli, 1, 2, 256, 512, 8)
    mut cli_main = http_factory_create_client(fac, http_config_default(host, port))
    mut h2 = h2_conn_invalid(host, port, 1)
    mut ex = http_exchange_new(rq, rs, mh)
    mut cts = http_cts_new()
    mut slots = i64_buf(ms)
    mut i = 0
    while i < ms { slots[i] = -1; i += 1 }

    return Http {
        version: 3,
        timeout_ms: tmo,
        is_open_flag: open_ok,
        is_tls_flag: 1,
        max_streams: ms,
        origin_host: host,
        origin_port: port,
        opts_insecure: opts.insecure,
        factory: http_factory_ref(f),
        proto_cache: f.proto_cache,
        h1_cli: cli_main,
        h1_async: hap,
        h2: h2,
        h3: h3,
        ex: ex,
        cts: cts,
        post_buf: u8_buf(rq),
        h3_slots: slots,
        stream_st: i64_buf(16),
        fac_h_box: f.h_box,
        fac_h_count: f.h_count,
        cli_h_slots: cli_slots,
        cli_h_count: cli_cnt,
        ctx_meta: i64_buf(32),
        ctx_path_buf: u8_buf(3072),
        exec_pair: i64_buf(4)
    }
}

fn http_from_factory_v3(
    f: HttpFactory,
    host: str,
    port: int,
    opts: HttpOptions,
    mut cli_slots: dyn HttpHandler[],
    cli_cnt: atomic_i64
) -> Http {
    mut tmo = opts.timeout_ms
    if tmo <= 0 { tmo = 5000 }
    let qctx = http_factory_pick_qctx(f, http_opts_copy(opts))
    mut h3 = h3_conn_invalid(host, port)
    if qctx > 0 {
        h3 = http3_connect(host, port, qctx, tmo)
    }
    return http_from_factory_v3_from_conn(f, host, port, http_opts_copy(opts), h3, cli_slots, cli_cnt)
}

fn http_factory_create_unified_proxy(
    f: HttpFactory,
    host: str,
    port: int,
    opts: HttpOptions,
    mut cli_slots: dyn HttpHandler[],
    cli_cnt: atomic_i64,
    proxy: HttpProxyConfig
) -> Http {
    let pol = opts.policy
    let ver = opts.version
    mut ms = opts.max_streams
    if ms <= 0 { ms = 16 } else if ms < 4 { ms = 4 }
    mut tmo = opts.timeout_ms
    if tmo <= 0 { tmo = 5000 }
    mut rs = opts.resp_buf_cap
    if rs <= 0 { rs = 65536 } else if rs < 1024 { rs = 1024 }
    let has_proxy = len(proxy.host) > 0 && proxy.port > 0

    // 1. Strict Exact policy or explicit version with policy == auto (0)
    if pol == 3 || (pol == 0 && ver > 0) {
        if ver == 3 {
            return http_from_factory_v3(f, host, port, http_opts_copy(opts), cli_slots, cli_cnt)
        }
        if ver == 2 {
            if pol == 3 && opts.tls != 0 {
                mut h1f = http_factory_pick_h1_fac(f, http_opts_copy(opts))
                mut po = i64_buf(4)
                mut h2_exact = h2_conn_invalid(host, port, 1)
                if has_proxy {
                    h2_exact = http2_connect_alpn_probe_proxy(host, port, h1f.tls_ctx, ms, rs, proxy, po)
                } else {
                    h2_exact = http2_connect_alpn_probe(host, port, h1f.tls_ctx, ms, rs, tmo, po)
                }
                if http2_is_open(h2_exact) == 0 && po[0] == 2 {
                    io_tls_free(po[2])
                    io_close(po[1])
                }
                return http_from_factory_v2_from_conn(f, host, port, http_opts_copy(opts), h2_exact, cli_slots, cli_cnt)
            }
            return http_from_factory_v2_proxy(f, host, port, http_opts_copy(opts), cli_slots, cli_cnt, proxy)
        }
        return http_from_factory_v1_proxy(f, host, port, http_opts_copy(opts), cli_slots, cli_cnt, proxy)
    }

    // 2. Plaintext path without TLS (h2c only when explicitly requested with OrLower)
    if opts.tls == 0 && ver != 3 {
        if ver == 2 && pol == 1 {
            mut h2c_conn = http2_connect(host, port, 0, 0, ms, rs)
            if http2_is_open(h2c_conn) != 0 {
                return http_from_factory_v2_from_conn(f, host, port, http_opts_copy(opts), h2c_conn, cli_slots, cli_cnt)
            }
        }
        return http_from_factory_v1_proxy(f, host, port, http_opts_copy(opts), cli_slots, cli_cnt, proxy)
    }

    // 3. Auto / OrLower / OrHigher TLS negotiation (C#-style ALPN + Alt-Svc + Per-Origin Cache)
    mut cpair = i64_buf(4)
    let _cg = http_proto_cache_get(f.proto_cache, host, port, cpair)
    let cached_proto = cpair[0]
    let cached_alt_port = cpair[1]

    mut max_v = 3
    if pol == 1 && ver > 0 { max_v = ver }
    let qctx = http_factory_pick_qctx(f, http_opts_copy(opts))

    // 3a. HTTP/3 when Alt-Svc cached h3 or caller asked v3 OrLower (skip UDP when TCP proxy is active)
    if !has_proxy && max_v >= 3 && (cached_proto == 3 || (pol == 1 && ver == 3)) && qctx > 0 {
        mut h3_port = port
        if cached_proto == 3 && cached_alt_port > 0 { h3_port = cached_alt_port }
        mut probe_tmo = tmo
        if probe_tmo > 400 { probe_tmo = 400 }
        mut h3_conn = http3_connect(host, h3_port, qctx, probe_tmo)
        if http3_is_open(h3_conn) != 0 {
            let _cs = http_proto_cache_set(f.proto_cache, host, port, 3, h3_port, 3600)
            return http_from_factory_v3_from_conn(f, host, port, http_opts_copy(opts), h3_conn, cli_slots, cli_cnt)
        }
        if cached_proto == 3 {
            let _cc = http_proto_cache_set(f.proto_cache, host, port, 0, 0, 0)
        }
    }

    // 3b. Fast path when server is cached HTTP/1.1 only (unless OrHigher probes again)
    if !has_proxy && cached_proto == 1 && pol != 2 {
        return http_from_factory_v1_proxy(f, host, port, http_opts_copy(opts), cli_slots, cli_cnt, proxy)
    }

    // 3c. Zero-RTT TLS ALPN "h2" probe (seeds live socket into H1 pool on fallback -> 0 wasted handshakes)
    if max_v >= 2 {
        mut h1f = http_factory_pick_h1_fac(f, http_opts_copy(opts))
        mut po = i64_buf(4)
        mut h2_conn = h2_conn_invalid(host, port, 1)
        if has_proxy {
            h2_conn = http2_connect_alpn_probe_proxy(host, port, h1f.tls_ctx, ms, rs, proxy, po)
        } else {
            h2_conn = http2_connect_alpn_probe(host, port, h1f.tls_ctx, ms, rs, tmo, po)
        }
        if http2_is_open(h2_conn) != 0 {
            if !has_proxy { let _cs = http_proto_cache_set(f.proto_cache, host, port, 2, port, 3600) }
            return http_from_factory_v2_from_conn(f, host, port, http_opts_copy(opts), h2_conn, cli_slots, cli_cnt)
        }
        if po[0] == 2 {
            mut ep_hash = http_hash_endpoint(host, port, 1)
            if has_proxy { ep_hash = ep_hash ^ http_hash_endpoint(proxy.host, proxy.port, 1) }
            if http_pool_seed_idle(h1f.pool, ep_hash, po[1], po[2]) == 0 {
                io_tls_free(po[2])
                io_close(po[1])
            }
            if !has_proxy { let _cs = http_proto_cache_set(f.proto_cache, host, port, 1, port, 3600) }
            return http_from_factory_v1_proxy(f, host, port, http_opts_copy(opts), cli_slots, cli_cnt, proxy)
        }
        if po[0] == 1 {
            if !has_proxy { let _cs = http_proto_cache_set(f.proto_cache, host, port, 1, port, 3600) }
            return http_from_factory_v1_proxy(f, host, port, http_opts_copy(opts), cli_slots, cli_cnt, proxy)
        }
        // po[0] == 0 (TCP refused, e.g. UDP-only QUIC endpoint) -> try HTTP/3 directly
        if !has_proxy && max_v >= 3 && cached_proto != 3 && qctx > 0 {
            mut h3_conn = http3_connect(host, port, qctx, tmo)
            if http3_is_open(h3_conn) != 0 {
                let _cs = http_proto_cache_set(f.proto_cache, host, port, 3, port, 3600)
                return http_from_factory_v3_from_conn(f, host, port, http_opts_copy(opts), h3_conn, cli_slots, cli_cnt)
            }
        }
    }

    return http_from_factory_v1_proxy(f, host, port, http_opts_copy(opts), cli_slots, cli_cnt, proxy)
}

fn http_factory_create_unified(
    f: HttpFactory,
    host: str,
    port: int,
    opts: HttpOptions,
    mut cli_slots: dyn HttpHandler[],
    cli_cnt: atomic_i64
) -> Http {
    return http_factory_create_unified_proxy(f, host, port, opts, cli_slots, cli_cnt, HttpProxyConfig { host: "", port: 0, auth: "" })
}

struct HttpFactoryBuilder {
    max_conns: int,
    max_clients: int,
    ca_file: str,
    h_box: Mutex<HttpHandlerBox>,
    h_count: atomic_i64
}

pub fn http_factory_builder() -> HttpFactoryBuilder {
    return HttpFactoryBuilder {
        max_conns: 64,
        max_clients: 64,
        ca_file: "",
        h_box: http_hbox_new(),
        h_count: atomic_i64(0)
    }
}

impl HttpFactoryBuilder {
    pub fn max_conns(self, max_conns: int, max_clients: int) -> HttpFactoryBuilder {
        return HttpFactoryBuilder {
            max_conns: max_conns,
            max_clients: max_clients,
            ca_file: self.ca_file,
            h_box: self.h_box,
            h_count: self.h_count
        }
    }

    pub fn ca_file(self, path: str) -> HttpFactoryBuilder {
        return HttpFactoryBuilder {
            max_conns: self.max_conns,
            max_clients: self.max_clients,
            ca_file: path,
            h_box: self.h_box,
            h_count: self.h_count
        }
    }

    pub fn handler(self, mut h: dyn HttpHandler) -> HttpFactoryBuilder {
        let n = self.h_box.lock(b => http_hbox_add_locked(b, h))
        if n > 0 { atomic_store(self.h_count, n) }
        return HttpFactoryBuilder {
            max_conns: self.max_conns,
            max_clients: self.max_clients,
            ca_file: self.ca_file,
            h_box: self.h_box,
            h_count: self.h_count
        }
    }

    pub fn header(self, name: str, val: str) -> HttpFactoryBuilder {
        return self.handler(http_header_handler(name, val))
    }

    pub fn trace_id(self, header_name: str, prefix: str) -> HttpFactoryBuilder {
        return self.handler(http_trace_id_handler(header_name, prefix))
    }

    pub fn status_guard(self, min_err_status: int) -> HttpFactoryBuilder {
        return self.handler(http_status_guard_handler(min_err_status))
    }

    pub fn build(self) -> HttpFactory {
        return http_factory_build_core(self.max_conns, self.max_clients, self.ca_file, self.h_box, self.h_count)
    }
}

struct HttpClientBuilder {
    factory: HttpFactory,
    host: str,
    port: int,
    opts: HttpOptions,
    cli_h_slots: dyn HttpHandler[],
    cli_h_count: atomic_i64,
    proxy: HttpProxyConfig
}

impl HttpClientBuilder {
    pub fn options(mut self, opts: HttpOptions) -> HttpClientBuilder {
        return HttpClientBuilder {
            factory: http_factory_ref(self.factory),
            host: self.host,
            port: self.port,
            opts: http_opts_copy(opts),
            cli_h_slots: self.cli_h_slots,
            cli_h_count: self.cli_h_count,
            proxy: HttpProxyConfig { host: self.proxy.host, port: self.proxy.port, auth: self.proxy.auth }
        }
    }

    pub fn handler(mut self, mut h: dyn HttpHandler) -> HttpClientBuilder {
        let n = atomic_load(self.cli_h_count)
        if n < len(self.cli_h_slots) {
            self.cli_h_slots[n] = h
            atomic_store(self.cli_h_count, n + 1)
        }
        return HttpClientBuilder {
            factory: http_factory_ref(self.factory),
            host: self.host,
            port: self.port,
            opts: http_opts_copy(self.opts),
            cli_h_slots: self.cli_h_slots,
            cli_h_count: self.cli_h_count,
            proxy: HttpProxyConfig { host: self.proxy.host, port: self.proxy.port, auth: self.proxy.auth }
        }
    }

    pub fn proxy(mut self, proxy_host: str, proxy_port: int) -> HttpClientBuilder {
        return HttpClientBuilder {
            factory: http_factory_ref(self.factory),
            host: self.host,
            port: self.port,
            opts: http_opts_copy(self.opts),
            cli_h_slots: self.cli_h_slots,
            cli_h_count: self.cli_h_count,
            proxy: HttpProxyConfig { host: proxy_host, port: proxy_port, auth: self.proxy.auth }
        }
    }

    pub fn proxy_auth(mut self, user: str, pass: str) -> HttpClientBuilder {
        let tok = "Basic " + http_base64_encode(user + ":" + pass)
        return HttpClientBuilder {
            factory: http_factory_ref(self.factory),
            host: self.host,
            port: self.port,
            opts: http_opts_copy(self.opts),
            cli_h_slots: self.cli_h_slots,
            cli_h_count: self.cli_h_count,
            proxy: HttpProxyConfig { host: self.proxy.host, port: self.proxy.port, auth: tok }
        }
    }

    pub fn base_path(mut self, prefix: str) -> HttpClientBuilder {
        return self.handler(http_base_path_handler(prefix))
    }

    pub fn header(mut self, name: str, val: str) -> HttpClientBuilder {
        return self.handler(http_header_handler(name, val))
    }

    pub fn bearer_auth(mut self, token: str) -> HttpClientBuilder {
        return self.handler(http_bearer_auth_handler(token))
    }

    pub fn trace_id(mut self, header_name: str, prefix: str) -> HttpClientBuilder {
        return self.handler(http_trace_id_handler(header_name, prefix))
    }

    pub fn cache(mut self, max_entries: int, ttl_ms: int) -> HttpClientBuilder {
        return self.handler(http_cache_handler(max_entries, ttl_ms))
    }

    pub fn status_guard(mut self, min_err_status: int) -> HttpClientBuilder {
        return self.handler(http_status_guard_handler(min_err_status))
    }

    pub fn cookies(mut self) -> HttpClientBuilder {
        return self.handler(http_cookie_handler(http_cookie_jar(64)))
    }

    pub fn cookie_jar(mut self, jar: HttpCookieJar) -> HttpClientBuilder {
        return self.handler(http_cookie_handler(jar))
    }

    pub fn follow_redirects(mut self, max_redirects: int) -> HttpClientBuilder {
        return self.handler(http_redirect_handler(max_redirects))
    }

    pub fn decompress(mut self) -> HttpClientBuilder {
        return self.handler(http_decompress_handler())
    }

    pub fn basic_auth(mut self, user: str, pass: str) -> HttpClientBuilder {
        return self.handler(http_basic_auth_handler(user, pass))
    }

    pub fn digest_auth(mut self, user: str, pass: str) -> HttpClientBuilder {
        return self.handler(http_digest_auth_handler(user, pass))
    }

    pub fn digest_auth_int(mut self, user: str, pass: str) -> HttpClientBuilder {
        return self.handler(http_digest_auth_int_handler(user, pass))
    }

    pub fn build(mut self) -> Http {
        let _inc = atomic_add(self.factory.clients_created, 1)
        return http_factory_create_unified_proxy(
            http_factory_ref(self.factory),
            self.host,
            self.port,
            http_opts_copy(self.opts),
            self.cli_h_slots,
            self.cli_h_count,
            self.proxy
        )
    }
}

impl HttpFactory {
    pub fn client(self, host: str, port: int, opts: HttpOptions) -> Http {
        let _inc = atomic_add(self.clients_created, 1)
        mut empty_slots = array(16, dyn HttpHandler(HttpNoopHandler { dummy: 0 }))
        return http_factory_create_unified(self, host, port, opts, empty_slots, atomic_i64(0))
    }

    pub fn client_default(self, host: str, port: int) -> Http {
        return self.client(host, port, http_options())
    }

    pub fn builder(self, host: str, port: int) -> HttpClientBuilder {
        mut empty_slots = array(16, dyn HttpHandler(HttpNoopHandler { dummy: 0 }))
        return HttpClientBuilder {
            factory: http_factory_ref(self),
            host: host,
            port: port,
            opts: http_options(),
            cli_h_slots: empty_slots,
            cli_h_count: atomic_i64(0),
            proxy: HttpProxyConfig { host: "", port: 0, auth: "" }
        }
    }

    pub fn cached_proto(self, host: str, port: int) -> int {
        mut pair = i64_buf(4)
        return http_proto_cache_get(self.proto_cache, host, port, pair)
    }

    pub fn clear_proto_cache(self) -> int {
        return http_proto_cache_clear(self.proto_cache)
    }

    pub fn add_handler(self, mut h: dyn HttpHandler) -> int {
        let n = self.h_box.lock(b => http_hbox_add_locked(b, h))
        if n > 0 { atomic_store(self.h_count, n) }
        return n
    }

    pub fn handler_count(self) -> int {
        return atomic_load(self.h_count)
    }

    pub fn stats(self, mut out_stats: i64_buf) -> int {
        return http_factory_stats(http_fac_mut_ref(self.h1_plain), out_stats)
    }

    pub fn stats_tls(self, is_dev: int, mut out_stats: i64_buf) -> int {
        if is_dev != 0 { return http_factory_stats(http_fac_mut_ref(self.h1_tls_dev), out_stats) }
        if self.has_ca != 0 { return http_factory_stats(http_fac_mut_ref(self.h1_tls_ca), out_stats) }
        return http_factory_stats(http_fac_mut_ref(self.h1_tls_sys), out_stats)
    }

    pub fn reap_idle(self) -> int {
        let idle_ms = 60000
        mut n = http_factory_reap_idle(http_fac_mut_ref(self.h1_plain), idle_ms)
        n += http_factory_reap_idle(http_fac_mut_ref(self.h1_tls_sys), idle_ms)
        n += http_factory_reap_idle(http_fac_mut_ref(self.h1_tls_dev), idle_ms)
        if self.has_ca != 0 { n += http_factory_reap_idle(http_fac_mut_ref(self.h1_tls_ca), idle_ms) }
        return n
    }

    pub fn clients_created(self) -> int {
        return atomic_load(self.clients_created)
    }

    pub fn close(self) -> int {
        http_factory_close(http_fac_mut_ref(self.h1_plain))
        http_factory_close(http_fac_mut_ref(self.h1_tls_sys))
        http_factory_close(http_fac_mut_ref(self.h1_tls_dev))
        if self.has_ca != 0 { http_factory_close(http_fac_mut_ref(self.h1_tls_ca)) }
        if self.h2_tls_sys > 0 { io_tls_free(self.h2_tls_sys) }
        if self.h2_tls_dev > 0 { io_tls_free(self.h2_tls_dev) }
        if self.h2_tls_ca > 0 { io_tls_free(self.h2_tls_ca) }
        http3_ctx_close(self.h3_ctx_sys)
        http3_ctx_close(self.h3_ctx_dev)
        http3_ctx_close(self.h3_ctx_ca)
        return 0
    }
}

fn http_init_ctx_meta(mut m: i64_buf, attempt: int, off: int, n: int) -> int {
    m[0] = attempt
    m[1] = clock_ns()
    m[2] = 0
    m[3] = 0
    m[4] = 0
    m[5] = 0
    m[6] = 0
    m[8] = off
    m[9] = n
    m[26] = 0
    // A new request always starts with the client's own origin identity; only a
    // redirect retry (attempt > 0) keeps the cross-origin target set by the handler.
    if attempt == 0 {
        m[21] = 0
        m[22] = 0
        m[23] = 0
        m[24] = 0
    }
    return 0
}

impl Http {
    pub fn add_handler(mut self, mut h: dyn HttpHandler) -> int {
        let n = atomic_load(self.cli_h_count)
        if n >= len(self.cli_h_slots) { return -1 }
        self.cli_h_slots[n] = h
        atomic_store(self.cli_h_count, n + 1)
        return n + 1
    }

    pub fn handler_count(self) -> int {
        return atomic_load(self.cli_h_count)
    }

    pub fn is_open(self) -> int { return self.is_open_flag }
    pub fn version(self) -> int { return self.version }

    pub fn timeout(mut self, ms: int) -> int {
        mut t = ms
        if t <= 0 { t = 1 }
        self.timeout_ms = t
        self.h1_cli.cfg.attempt_timeout_ms = t
        self.h1_cli.cfg.total_timeout_ms = t
        self.h3.timeout_ms = t
        return 0
    }

    pub fn byte_budget(self, max_bytes: int) -> int {
        return http_cts_set_byte_budget(self.cts, max_bytes)
    }

    pub fn attempt_budget(self, max_attempts: int) -> int {
        return http_cts_set_attempt_budget(self.cts, max_attempts)
    }

    pub fn cancel(self) -> int {
        let _ca = http_async_cancel_all(self.h1_async)
        return http_cts_cancel(self.cts)
    }

    pub fn reset_cancel(self) -> int {
        return http_cts_try_reset(self.cts)
    }

    pub fn cts(mut self) -> HttpCts { return self.cts }

    fn run_req_pipeline(mut self, mut ctx: HttpContext, mut out_exec: i64_buf) -> int {
        out_exec[0] = 0
        out_exec[1] = 0
        mut sc = 0
        if atomic_load(self.fac_h_count) > 0 {
            mut fex = i64_buf(2)
            sc = self.fac_h_box.lock(b => http_hbox_run_req_locked(b, ctx, fex))
            out_exec[0] = fex[0]
        }
        if sc == 0 {
            let cn = atomic_load(self.cli_h_count)
            mut i = 0
            while i < cn {
                let r = self.cli_h_slots[i].on_request(ctx)
                out_exec[1] = i + 1
                if r != 0 { sc = r; break }
                i += 1
            }
        }
        return sc
    }

    fn run_resp_pipeline(mut self, mut ctx: HttpContext, fexec: int, cexec: int) -> int {
        mut j = cexec - 1
        while j >= 0 {
            let _rc = self.cli_h_slots[j].on_response(ctx)
            j -= 1
        }
        if fexec > 0 {
            let _rf = self.fac_h_box.lock(b => http_hbox_run_resp_locked(b, ctx, fexec))
        }
        return 0
    }

    fn await_req_raw(mut self, req_id: int) -> int {
        if self.is_open_flag == 0 { return http_err_read() }
        if req_id < 0 { return req_id }
        let tok = http_cts_token(self.cts)
        if self.version == 1 {
            let rc = http_async_await_into(self.h1_async, req_id, self.ex)
            if rc == 0 { let _as = http_record_alt_svc(self.proto_cache, self.origin_host, self.origin_port, self.ex) }
            return rc
        }
        if self.version == 2 {
            let rc = http2_await_tok(self.h2, req_id, self.timeout_ms, tok)
            if rc == http_err_cancelled() {
                http_exchange_reset(self.ex)
                self.ex.meta[1] = http_err_cancelled()
                self.ex.meta[19] = http_cts_reason(self.cts)
                http2_slot_release(self.h2, req_id)
                return http_err_cancelled()
            }
            if rc == http_err_timeout() {
                http_exchange_reset(self.ex)
                self.ex.meta[1] = http_err_timeout()
                let _cs = http2_cancel_stream(self.h2, req_id)
                http2_slot_release(self.h2, req_id)
                return http_err_timeout()
            }
            let _cp = http2_slot_to_exchange(self.h2, req_id, self.ex)
            http2_slot_release(self.h2, req_id)
            if self.ex.meta[1] == 0 {
                let _as = http_record_alt_svc(self.proto_cache, self.origin_host, self.origin_port, self.ex)
            }
            return self.ex.meta[1]
        }
        if req_id >= self.max_streams { return http_err_proto() }
        let strm = self.h3_slots[req_id]
        if strm < 0 { return http_err_proto() }
        self.h3_slots[req_id] = -1
        http_exchange_reset(self.ex)
        return h3_read_resp_frames(self.h3, strm, clock_ns() + self.timeout_ms * 1000000, self.cts, self.ex)
    }

    fn send_transport_raw(mut self, method: int, eff_path: str, body: u8_buf, off: int, n: int) -> int {
        let tok = http_cts_token(self.cts)
        if self.version == 1 {
            self.ex.meta[14] = off
            self.ex.meta[15] = n
            mut no_ct = self.ex.no_ct
            let rc = http_client_send_core(self.h1_cli, method, eff_path, "", body, self.ex, no_ct, self.cts)
            if rc == 0 { let _as = http_record_alt_svc(self.proto_cache, self.origin_host, self.origin_port, self.ex) }
            return rc
        }
        if self.version == 2 {
            let packed = (off << 24) + (n & 16777215)
            let sl = http2_submit_with_hdrs(self.h2, method, eff_path, body, packed, self.ex)
            if sl < 0 { self.ex.meta[1] = sl; return sl }
            return self.await_req_raw(sl)
        }
        return http3_send_tok(self.h3, method, eff_path, body, off, n, self.ex, tok)
    }

    // --- Non-blocking Async Requests (0 allocations on hot path) ---

    pub fn send_async(mut self, method: int, path: str, body: u8_buf, off: int, n: int) -> int {
        if self.is_open_flag == 0 { return http_err_read() }
        let _ch = http_req_clear_headers(self.ex)
        mut eff_path = path
        mut eff_method = method
        mut eff_off = off
        mut eff_n = n
        let has_h = atomic_load(self.fac_h_count) + atomic_load(self.cli_h_count)
        self.ctx_meta[7] = 3
        self.ctx_meta[10] = 0
        self.ctx_meta[11] = 0
        self.ctx_meta[12] = 0
        self.ctx_meta[15] = 0
        self.ctx_meta[16] = method
        self.ctx_meta[17] = self.is_tls_flag
        self.ctx_meta[18] = 0
        self.ctx_meta[19] = 0
        if has_h > 0 {
            if eff_n > 0 && eff_n <= self.ex.req_cap {
                buf_copy(self.ex.req_buf, 0, body, eff_off, eff_n)
            }
            let _im = http_init_ctx_meta(self.ctx_meta, 0, off, n)
            mut ctx = HttpContext {
                host: self.origin_host, port: self.origin_port, protocol_version: self.version,
                method: method, raw_path: path, ex: self.ex, meta: self.ctx_meta, path_buf: self.ctx_path_buf
            }
            mut exec_pair = self.exec_pair
            let sc = self.run_req_pipeline(ctx, exec_pair)
            eff_path = ctx.path()
            eff_method = self.ctx_meta[16]
            if self.ctx_meta[19] != 0 { eff_off = 0; eff_n = 0 }
            if sc != 0 {
                self.ctx_meta[2] = clock_ns() - self.ctx_meta[1]
                let _ur = self.run_resp_pipeline(ctx, exec_pair[0], exec_pair[1])
                let _ch2 = http_req_clear_headers(self.ex)
                self.ctx_meta[12] = 1
                return 9999
            }
            self.ctx_meta[13] = exec_pair[0]
            self.ctx_meta[14] = exec_pair[1]
            self.ctx_meta[15] = eff_method
        }
        let tok = http_cts_token(self.cts)
        if self.version == 1 {
            let _ch2 = http_req_clear_headers(self.ex)
            return http_async_submit_send_tok(self.h1_async, eff_method, eff_path, body, eff_off, eff_n, tok)
        }
        if self.version == 2 {
            let packed = (eff_off << 24) + (eff_n & 16777215)
            let sl = http2_submit_with_hdrs(self.h2, eff_method, eff_path, body, packed, self.ex)
            let _ch2 = http_req_clear_headers(self.ex)
            return sl
        }
        mut slot = -1
        mut i = 0
        while i < self.max_streams {
            if self.h3_slots[i] < 0 { slot = i; break }
            i += 1
        }
        if slot < 0 { let _ch2 = http_req_clear_headers(self.ex); return http_err_pool_busy() }
        let packed = (eff_off << 24) + (eff_n & 16777215)
        let strm = h3_open_async_stream(self.h3, eff_method, eff_path, body, packed, self.ex, self.cts)
        let _ch2 = http_req_clear_headers(self.ex)
        if strm < 0 { return strm }
        self.h3_slots[slot] = strm
        return slot
    }

    pub fn get_async(mut self, path: str) -> int {
        return self.send_async(1, path, self.post_buf, 0, 0)
    }

    pub fn post_bytes_async(mut self, path: str, body: u8_buf, off: int, n: int) -> int {
        return self.send_async(2, path, body, off, n)
    }

    pub fn post_async(mut self, path: str, body: str) -> int {
        let bl = len(body)
        if bl > len(self.post_buf) { return http_err_cap() }
        if bl > 0 { let _w = u8_write_str(self.post_buf, 0, body) }
        return self.send_async(2, path, self.post_buf, 0, bl)
    }

    pub fn await_req(mut self, req_id: int) -> int {
        if self.is_open_flag == 0 { return http_err_read() }
        if req_id == 9999 && self.ctx_meta[12] != 0 {
            self.ctx_meta[12] = 0
            return self.ctx_meta[3]
        }
        let rc = self.await_req_raw(req_id)
        if self.ctx_meta[15] != 0 {
            let m = self.ctx_meta[15]
            self.ctx_meta[15] = 0
            self.ctx_meta[3] = rc
            self.ctx_meta[2] = clock_ns() - self.ctx_meta[1]
            mut ctx = HttpContext {
                host: self.origin_host, port: self.origin_port, protocol_version: self.version,
                method: m, raw_path: "", ex: self.ex, meta: self.ctx_meta, path_buf: self.ctx_path_buf
            }
            let _ur = self.run_resp_pipeline(ctx, self.ctx_meta[13], self.ctx_meta[14])
            return self.ctx_meta[3]
        }
        return rc
    }

    pub fn await_any(mut self) -> int {
        if self.is_open_flag == 0 { return -1 }
        if self.ctx_meta[12] != 0 {
            self.ctx_meta[12] = 0
            return 9999
        }
        mut id = -1
        if self.version == 1 {
            id = http_async_await_any_into(self.h1_async, self.ex)
            if id >= 0 { let _as = http_record_alt_svc(self.proto_cache, self.origin_host, self.origin_port, self.ex) }
        } else if self.version == 2 {
            id = http2_await_any_into(self.h2, self.timeout_ms, self.ex)
            if id >= 0 { let _as = http_record_alt_svc(self.proto_cache, self.origin_host, self.origin_port, self.ex) }
        } else {
            mut i = 0
            while i < self.max_streams {
                let strm = self.h3_slots[i]
                if strm >= 0 {
                    self.h3_slots[i] = -1
                    http_exchange_reset(self.ex)
                    let _rc = h3_read_resp_frames(self.h3, strm, clock_ns() + self.timeout_ms * 1000000, self.cts, self.ex)
                    id = i
                    break
                }
                i += 1
            }
        }
        if id >= 0 && self.ctx_meta[15] != 0 {
            let m = self.ctx_meta[15]
            self.ctx_meta[15] = 0
            self.ctx_meta[3] = self.ex.meta[1]
            self.ctx_meta[2] = clock_ns() - self.ctx_meta[1]
            mut ctx = HttpContext {
                host: self.origin_host, port: self.origin_port, protocol_version: self.version,
                method: m, raw_path: "", ex: self.ex, meta: self.ctx_meta, path_buf: self.ctx_path_buf
            }
            let _ur = self.run_resp_pipeline(ctx, self.ctx_meta[13], self.ctx_meta[14])
        }
        return id
    }

    // --- Direct Non-Blocking Fiber Requests (0 allocations) ---

    fn send_with_content_hdrs(
        mut self,
        method: int,
        path: str,
        body: u8_buf,
        off: int,
        n: int,
        ct: str,
        ce: str
    ) -> int {
        if self.is_open_flag == 0 {
            self.ex.meta[1] = http_err_read()
            return http_err_read()
        }
        if n + 2048 > self.ex.req_cap {
            let ncap = n + 2048
            self.ex.req_buf = u8_buf(ncap)
            self.ex.req_cap = ncap
        }
        let has_h = atomic_load(self.fac_h_count) + atomic_load(self.cli_h_count)
        if has_h == 0 {
            let _ch = http_req_clear_headers(self.ex)
            if len(ct) > 0 { let _h1 = http_req_add_header(self.ex, "Content-Type", ct) }
            if len(ce) > 0 { let _h2 = http_req_add_header(self.ex, "Content-Encoding", ce) }
            let rc = self.send_transport_raw(method, path, body, off, n)
            let _ch2 = http_req_clear_headers(self.ex)
            return rc
        }
        mut attempt = 0
        self.ctx_meta[7] = 3
        self.ctx_meta[10] = 0
        self.ctx_meta[11] = 0
        self.ctx_meta[16] = method
        self.ctx_meta[17] = self.is_tls_flag
        self.ctx_meta[18] = 0
        self.ctx_meta[19] = 0
        self.ctx_meta[20] = 0
        self.ctx_meta[21] = 0
        self.ctx_meta[22] = 0
        self.ctx_meta[23] = 0
        self.ctx_meta[24] = 0
        self.ctx_meta[25] = 0
        while 1 {
            let _ch = http_req_clear_headers(self.ex)
            mut eff_off = off
            mut eff_n = n
            if self.ctx_meta[19] != 0 {
                eff_off = 0
                eff_n = 0
            } else {
                if len(ct) > 0 { let _h1 = http_req_add_header(self.ex, "Content-Type", ct) }
                if len(ce) > 0 { let _h2 = http_req_add_header(self.ex, "Content-Encoding", ce) }
            }
            let _im = http_init_ctx_meta(self.ctx_meta, attempt, eff_off, eff_n)
            if eff_n > 0 && eff_n <= self.ex.req_cap {
                buf_copy(self.ex.req_buf, 0, body, eff_off, eff_n)
            }
            mut ctx = HttpContext {
                host: self.origin_host, port: self.origin_port, protocol_version: self.version,
                method: self.ctx_meta[16], raw_path: path, ex: self.ex, meta: self.ctx_meta, path_buf: self.ctx_path_buf
            }
            mut exec_pair = self.exec_pair
            let sc = self.run_req_pipeline(ctx, exec_pair)
            if sc == 0 {
                let eff_path = ctx.path()
                let send_m = self.ctx_meta[16]
                mut send_off = eff_off
                mut send_n = eff_n
                if self.ctx_meta[19] != 0 {
                    send_off = 0
                    send_n = 0
                }
                if self.ctx_meta[21] != 0 && self.ctx_meta[24] > 0 {
                    let rhost = str_from_u8(self.ctx_path_buf, 1024, self.ctx_meta[24])
                    let rtls = self.ctx_meta[22]
                    let rport = self.ctx_meta[23]
                    mut hop = self.factory.client(rhost, rport, HttpOptions {
                        tls: rtls,
                        timeout_ms: self.timeout_ms,
                        retries: 0,
                        insecure: self.opts_insecure
                    })
                    if hop.is_open() == 0 {
                        hop.close()
                        self.ex.meta[1] = http_err_dial()
                        self.ctx_meta[3] = http_err_dial()
                    } else {
                        let chl = self.ex.meta[5]
                        if chl > 0 {
                            buf_copy(hop.ex.custom_hdrs, 0, self.ex.custom_hdrs, 0, chl)
                            hop.ex.meta[5] = chl
                        }
                        if send_n + 2048 > hop.ex.req_cap {
                            hop.ex.req_buf = u8_buf(send_n + 2048)
                            hop.ex.req_cap = send_n + 2048
                        }
                        let rc = hop.send_transport_raw(send_m, eff_path, body, send_off, send_n)
                        let _cp = http_hop_copy_resp(self.ex, hop.ex)
                        hop.close()
                        self.ctx_meta[3] = rc
                    }
                } else {
                    let rc = self.send_transport_raw(send_m, eff_path, body, send_off, send_n)
                    self.ctx_meta[3] = rc
                }
            }
            self.ctx_meta[2] = clock_ns() - self.ctx_meta[1]
            let _ur = self.run_resp_pipeline(ctx, exec_pair[0], exec_pair[1])
            let _ch2 = http_req_clear_headers(self.ex)
            if self.ctx_meta[5] != 0 && attempt < self.ctx_meta[7] {
                if self.ctx_meta[6] > 0 { io_sleep(self.ctx_meta[6]) }
                attempt += 1
            } else {
                return self.ctx_meta[3]
            }
        }
        return self.ctx_meta[3]
    }

    pub fn send(mut self, method: int, path: str, body: u8_buf, off: int, n: int) -> int {
        return self.send_with_content_hdrs(method, path, body, off, n, "", "")
    }

    pub fn get(mut self, path: str) -> int {
        return self.send(1, path, self.post_buf, 0, 0)
    }

    pub fn head(mut self, path: str) -> int {
        return self.send(5, path, self.post_buf, 0, 0)
    }

    pub fn delete(mut self, path: str) -> int {
        return self.send(4, path, self.post_buf, 0, 0)
    }

    pub fn post_bytes(mut self, path: str, body: u8_buf, off: int, n: int) -> int {
        return self.send(2, path, body, off, n)
    }

    pub fn put_bytes(mut self, path: str, body: u8_buf, off: int, n: int) -> int {
        return self.send(3, path, body, off, n)
    }

    pub fn post(mut self, path: str, body: str) -> int {
        let bl = len(body)
        if bl > len(self.post_buf) { return http_err_cap() }
        if bl > 0 { let _w = u8_write_str(self.post_buf, 0, body) }
        return self.send(2, path, self.post_buf, 0, bl)
    }

    pub fn put(mut self, path: str, body: str) -> int {
        let bl = len(body)
        if bl > len(self.post_buf) { return http_err_cap() }
        if bl > 0 { let _w = u8_write_str(self.post_buf, 0, body) }
        return self.send(3, path, self.post_buf, 0, bl)
    }

    pub fn patch(mut self, path: str, body: str) -> int {
        let bl = len(body)
        if bl > len(self.post_buf) { return http_err_cap() }
        if bl > 0 { let _w = u8_write_str(self.post_buf, 0, body) }
        return self.send(6, path, self.post_buf, 0, bl)
    }

    pub fn options(mut self, path: str) -> int {
        return self.send(7, path, self.post_buf, 0, 0)
    }

    pub fn trace(mut self, path: str) -> int {
        return self.send(8, path, self.post_buf, 0, 0)
    }

    pub fn send_content(mut self, method: int, path: str, content: HttpContent) -> int {
        if content.len < 0 { return http_err_io() }
        return self.send_with_content_hdrs(
            method,
            path,
            content.buf,
            content.off,
            content.len,
            content.content_type,
            content.content_encoding
        )
    }

    pub fn post_content(mut self, path: str, content: HttpContent) -> int {
        return self.send_content(2, path, content)
    }

    pub fn put_content(mut self, path: str, content: HttpContent) -> int {
        return self.send_content(3, path, content)
    }

    pub fn patch_content(mut self, path: str, content: HttpContent) -> int {
        return self.send_content(6, path, content)
    }

    pub fn post_json(mut self, path: str, json_body: str) -> int {
        return self.post_content(path, http_json(json_body))
    }

    pub fn post_form(mut self, path: str, mut form: HttpForm) -> int {
        return self.post_content(path, form.build())
    }

    pub fn post_multipart(mut self, path: str, mut mp: HttpMultipart) -> int {
        return self.post_content(path, mp.build())
    }

    pub fn upload_file(mut self, path: str, file_path: str) -> int {
        let c = http_file_content(file_path)
        if c.len < 0 { return http_err_io() }
        return self.put_content(path, c)
    }

    pub fn upload_file_multipart(mut self, path: str, field_name: str, file_path: str) -> int {
        mut mp = http_multipart().file(field_name, file_path)
        return self.post_multipart(path, mp)
    }

    pub fn upload_file_chunked(mut self, path: str, file_path: str) -> int {
        if self.is_open_flag == 0 { return http_err_read() }
        let _ch = http_req_clear_headers(self.ex)
        mut eff_path = path
        let has_h = atomic_load(self.fac_h_count) + atomic_load(self.cli_h_count)
        if has_h > 0 {
            let _im = http_init_ctx_meta(self.ctx_meta, 0, 0, 0)
            self.ctx_meta[16] = 3
            self.ctx_meta[17] = self.is_tls_flag
            self.ctx_meta[21] = 0
            mut ctx = HttpContext {
                host: self.origin_host, port: self.origin_port, protocol_version: self.version,
                method: 3, raw_path: path, ex: self.ex, meta: self.ctx_meta, path_buf: self.ctx_path_buf
            }
            mut exec_pair = self.exec_pair
            let sc = self.run_req_pipeline(ctx, exec_pair)
            eff_path = ctx.path()
            if sc != 0 { let _ch2 = http_req_clear_headers(self.ex); return self.ctx_meta[3] }
        }
        let spec = HttpUploadStreamSpec {
            method: 3, path: eff_path, ct: http_mime_from_ext(file_path), file_path: file_path,
            pre: u8_buf(1), pre_len: 0, post: u8_buf(1), post_len: 0
        }
        mut rc = 0
        if self.version == 2 {
            rc = http2_upload_stream_core(self.h2, self.ex, self.cts, spec, self.timeout_ms)
        } else if self.version == 3 {
            rc = h3_upload_stream_core(self.h3, self.ex, self.cts, spec, self.timeout_ms)
        } else {
            rc = http_h1_upload_stream(self.h1_cli, self.ex, self.cts, spec)
        }
        let _ch2 = http_req_clear_headers(self.ex)
        return rc
    }

    pub fn upload_file_multipart_stream(mut self, path: str, field_name: str, file_path: str) -> int {
        if self.is_open_flag == 0 { return http_err_read() }
        let _ch = http_req_clear_headers(self.ex)
        mut eff_path = path
        let has_h = atomic_load(self.fac_h_count) + atomic_load(self.cli_h_count)
        if has_h > 0 {
            let _im = http_init_ctx_meta(self.ctx_meta, 0, 0, 0)
            self.ctx_meta[16] = 2
            self.ctx_meta[17] = self.is_tls_flag
            self.ctx_meta[21] = 0
            mut ctx = HttpContext {
                host: self.origin_host, port: self.origin_port, protocol_version: self.version,
                method: 2, raw_path: path, ex: self.ex, meta: self.ctx_meta, path_buf: self.ctx_path_buf
            }
            mut exec_pair = self.exec_pair
            let sc = self.run_req_pipeline(ctx, exec_pair)
            eff_path = ctx.path()
            if sc != 0 { let _ch2 = http_req_clear_headers(self.ex); return self.ctx_meta[3] }
        }
        mut bbuf = u8_buf(64)
        mut bp = u8_write_str(bbuf, 0, "----RushStreamBoundary")
        bp += u8_write_int(bbuf, bp, clock_ns() & 2147483647)
        let boundary = str_from_u8(bbuf, 0, bp)
        mut bname = http_basename(file_path)
        if len(bname) == 0 { bname = "file.bin" }
        mut pre = u8_buf(512)
        let pre_len = http_mp_write_file_header(pre, 0, boundary, field_name, bname, http_mime_from_ext(file_path))
        mut post = u8_buf(128)
        mut pp = http_write_crlf(post, 0)
        post[pp] = 45; post[pp + 1] = 45; pp += 2
        pp += u8_write_str(post, pp, boundary)
        post[pp] = 45; post[pp + 1] = 45; pp += 2
        pp = http_write_crlf(post, pp)
        let spec = HttpUploadStreamSpec {
            method: 2, path: eff_path, ct: "multipart/form-data; boundary=" + boundary,
            file_path: file_path, pre: pre, pre_len: pre_len, post: post, post_len: pp
        }
        mut rc = 0
        if self.version == 2 {
            rc = http2_upload_stream_core(self.h2, self.ex, self.cts, spec, self.timeout_ms)
        } else if self.version == 3 {
            rc = h3_upload_stream_core(self.h3, self.ex, self.cts, spec, self.timeout_ms)
        } else {
            rc = http_h1_upload_stream(self.h1_cli, self.ex, self.cts, spec)
        }
        let _ch2 = http_req_clear_headers(self.ex)
        return rc
    }

    pub fn save_body(self, dest_path: str) -> int {
        if http_resp_err(self.ex) != 0 { return http_resp_err(self.ex) }
        return http_write_file_path(dest_path, self.ex.resp_buf, http_resp_body_off(self.ex), http_resp_body_len(self.ex))
    }

    fn download_stream_into(
        mut self,
        path: str,
        dest_path: str,
        dir_mode: int,
        fallback_name: str,
        range_start: int
    ) -> int {
        let rc = self.stream_send_with_range(1, path, self.post_buf, 0, 0, range_start, 1)
        if rc != 0 { return rc }
        mut buf = u8_buf(16384)
        let first_r = self.stream_read(buf, 0, 16384)
        if first_r < 0 {
            let _sc = self.stream_close()
            return first_r
        }
        let st = self.status()
        if st == 416 && range_start >= 0 {
            let _sc = self.stream_close()
            return range_start
        }
        if st != 200 && st != 206 {
            let _sc = self.stream_close()
            return http_err_status()
        }

        mut target = dest_path
        if dir_mode != 0 {
            let _mk = io_mkdir(dest_path)
            mut fname = http_content_disposition_filename(self.header("content-disposition"))
            if len(fname) == 0 { fname = http_basename(fallback_name) }
            if len(fname) == 0 { fname = "download.bin" }
            mut dlen = len(dest_path)
            mut need_slash = 1
            if dlen > 0 {
                mut db = u8_buf(dlen + 2)
                let _wd = u8_write_str(db, 0, dest_path)
                if db[dlen - 1] == 47 { need_slash = 0 }
            }
            if need_slash != 0 { target = dest_path + "/" + fname }
            else { target = dest_path + fname }
        }

        let fd = io_open(target, 5)
        if fd < 0 {
            let _sc = self.stream_close()
            return http_err_io()
        }

        mut total = 0
        if st == 206 && range_start > 0 {
            if io_seek(fd, 0, 2) < 0 {
                io_close(fd)
                let _sc = self.stream_close()
                return http_err_io()
            }
            total = range_start
        } else {
            if io_truncate(fd, 0) < 0 {
                io_close(fd)
                let _sc = self.stream_close()
                return http_err_io()
            }
        }

        if first_r > 0 {
            let w0 = http_write_file_fd_all(fd, buf, 0, first_r)
            if w0 < 0 {
                io_close(fd)
                let _sc = self.stream_close()
                return w0
            }
            total += first_r
        }

        while 1 {
            let nr = self.stream_read(buf, 0, 16384)
            if nr < 0 {
                io_close(fd)
                let _sc = self.stream_close()
                return nr
            }
            if nr == 0 { break }
            let wn = http_write_file_fd_all(fd, buf, 0, nr)
            if wn < 0 {
                io_close(fd)
                let _sc = self.stream_close()
                return wn
            }
            total += nr
        }

        io_close(fd)
        let _sc = self.stream_close()
        return total
    }

    pub fn download_file(mut self, path: str, dest_path: str) -> int {
        return self.download_stream_into(path, dest_path, 0, "", -1)
    }

    pub fn download_file_resume(mut self, path: str, dest_path: str) -> int {
        let existing = io_stat(dest_path, 0)
        mut rs = -1
        if existing > 0 { rs = existing }
        return self.download_stream_into(path, dest_path, 0, "", rs)
    }

    pub fn download_to_dir(mut self, path: str, dir_path: str, fallback_name: str) -> int {
        return self.download_stream_into(path, dir_path, 1, fallback_name, -1)
    }

    // --- Parallel Multiplexed Batch (HttpAsyncPool / HTTP/2 / HTTP/3) ---

    pub fn batch_get(
        mut self,
        mut paths_buf: u8_buf,
        mut path_offs: i64_buf,
        mut path_lens: i64_buf,
        count: int,
        mut out_meta: i64_buf,
        mut out_bodies: u8_buf
    ) -> int {
        if self.is_open_flag == 0 || count <= 0 { return 0 }
        let tok = http_cts_token(self.cts)
        if self.version == 2 {
            return http2_batch_get_tok(self.h2, paths_buf, path_offs, path_lens, count, tok, out_meta, out_bodies)
        }
        if self.version == 3 {
            return http3_batch_get_tok(self.h3, paths_buf, path_offs, path_lens, count, tok, out_meta, out_bodies)
        }
        return http_async_batch_get_ex_tok(self.h1_async, paths_buf, path_offs, path_lens, count, tok, out_meta, out_bodies)
    }

    // --- Zero-Alloc Chunked Streaming (HTTP/1.1, HTTP/2, HTTP/3) ---

    pub fn stream_close(mut self) -> int {
        let p = self.stream_st[14]
        if p == 0 { return 0 }
        if p == 1 {
            self.stream_st[14] = 0
            return http_stream_close_core(self.h1_cli, self.ex, self.cts, self.stream_st)
        }
        if p == 2 {
            if self.stream_st[5] == 0 && self.stream_st[1] >= 0 {
                let _cs = http2_cancel_stream(self.h2, self.stream_st[1])
                http2_slot_release(self.h2, self.stream_st[1])
            } else if self.stream_st[1] >= 0 {
                http2_slot_release(self.h2, self.stream_st[1])
            }
            self.stream_st[14] = 0
            self.stream_st[1] = -1
            return 0
        }
        return h3_stream_close_core(self.h3, self.stream_st)
    }

    fn stream_send_with_range(
        mut self,
        method: int,
        path: str,
        body: u8_buf,
        off: int,
        n: int,
        range_start: int,
        skip_ae: int
    ) -> int {
        if self.is_open_flag == 0 { return http_err_read() }
        if self.stream_st[14] != 0 { let _sc = self.stream_close() }
        let _ch = http_req_clear_headers(self.ex)
        if range_start >= 0 {
            mut rbuf = self.ex.ci_scratch
            mut rp = u8_write_str(rbuf, 0, "bytes=")
            rp += u8_write_int(rbuf, rp, range_start)
            rbuf[rp] = 45
            rp += 1
            let _hr = http_req_append_custom_bytes(self.ex, "Range", "", rbuf, 0, rp)
        }
        mut eff_path = path
        mut eff_method = method
        mut eff_off = off
        mut eff_n = n
        let has_h = atomic_load(self.fac_h_count) + atomic_load(self.cli_h_count)
        self.ctx_meta[7] = 3
        self.ctx_meta[10] = 0
        self.ctx_meta[11] = 0
        self.ctx_meta[16] = method
        self.ctx_meta[17] = self.is_tls_flag
        self.ctx_meta[18] = 0
        self.ctx_meta[19] = 0
        self.ctx_meta[20] = skip_ae
        if has_h > 0 {
            if eff_n > 0 && eff_n <= self.ex.req_cap {
                buf_copy(self.ex.req_buf, 0, body, eff_off, eff_n)
            }
            let _im = http_init_ctx_meta(self.ctx_meta, 0, off, n)
            mut ctx = HttpContext {
                host: self.origin_host, port: self.origin_port, protocol_version: self.version,
                method: method, raw_path: path, ex: self.ex, meta: self.ctx_meta, path_buf: self.ctx_path_buf
            }
            mut exec_pair = self.exec_pair
            let sc = self.run_req_pipeline(ctx, exec_pair)
            eff_path = ctx.path()
            eff_method = self.ctx_meta[16]
            if self.ctx_meta[19] != 0 { eff_off = 0; eff_n = 0 }
            if sc != 0 {
                self.ctx_meta[20] = 0
                let _ch2 = http_req_clear_headers(self.ex)
                return self.ctx_meta[3]
            }
        }
        self.ctx_meta[20] = 0
        let packed = (eff_off << 24) + (eff_n & 16777215)
        if self.version == 1 {
            let rc = http_stream_open_core(self.h1_cli, eff_method, eff_path, body, packed, self.ex, self.cts, self.stream_st)
            let _ch2 = http_req_clear_headers(self.ex)
            if rc == 0 {
                self.stream_st[14] = 1
                let _as = http_record_alt_svc(self.proto_cache, self.origin_host, self.origin_port, self.ex)
            }
            return rc
        }
        if self.version == 2 {
            let sl = http2_submit_stream_with_hdrs(self.h2, eff_method, eff_path, body, packed, self.ex)
            let _ch2 = http_req_clear_headers(self.ex)
            if sl < 0 { self.ex.meta[1] = sl; return sl }
            self.stream_st[1] = sl
            self.stream_st[2] = 0
            self.stream_st[3] = 0
            self.stream_st[4] = 0
            self.stream_st[5] = 0
            self.stream_st[7] = 0
            self.stream_st[8] = clock_ns() + self.timeout_ms * 1000000
            self.stream_st[12] = 0
            self.stream_st[14] = 2
            return 0
        }
        let rc3 = h3_stream_open_core(self.h3, eff_method, eff_path, body, packed, self.ex, self.cts, self.stream_st)
        let _ch2 = http_req_clear_headers(self.ex)
        return rc3
    }

    pub fn stream_send(mut self, method: int, path: str, body: u8_buf, off: int, n: int) -> int {
        return self.stream_send_with_range(method, path, body, off, n, -1, 0)
    }

    pub fn stream_get(mut self, path: str) -> int {
        return self.stream_send(1, path, self.post_buf, 0, 0)
    }

    pub fn stream_read(mut self, mut dst: u8_buf, off: int, max_len: int) -> int {
        let p = self.stream_st[14]
        if p == 0 { return http_err_proto() }
        if p == 1 {
            return http_stream_read_core(self.ex, self.cts, self.stream_st, dst, off, max_len)
        }
        if p == 2 {
            let had_h = self.stream_st[2]
            let r = http2_stream_read_core(self.h2, self.ex, self.cts, self.stream_st, dst, off, max_len)
            if had_h == 0 && self.stream_st[2] != 0 && self.ex.meta[1] == 0 {
                let _as = http_record_alt_svc(self.proto_cache, self.origin_host, self.origin_port, self.ex)
            }
            return r
        }
        return h3_stream_read_core(self.ex, self.cts, self.stream_st, dst, off, max_len)
    }

    pub fn stream_total_read(self) -> int { return self.stream_st[12] }

    // --- Response Inspection (zero-copy / string) ---

    pub fn status(self) -> int { return http_resp_status(self.ex) }
    pub fn err(self) -> int { return http_resp_err(self.ex) }
    pub fn cancel_reason(self) -> int { return http_resp_cancel_reason(self.ex) }
    pub fn body_off(self) -> int { return http_resp_body_off(self.ex) }
    pub fn body_len(self) -> int { return http_resp_body_len(self.ex) }
    pub fn body_eq(self, target: str) -> int { return http_resp_body_eq(self.ex, target) }
    pub fn body_copy(self, mut dst: u8_buf, off: int) -> int { return http_resp_body_copy(self.ex, dst, off) }
    pub fn body(self) -> str { return http_resp_body_str(self.ex) }

    pub fn header(mut self, lower_name: str) -> str {
        let idx = http_resp_header_find(self.ex, lower_name)
        if idx < 0 { return "" }
        let vl = self.ex.hdr_vlen[idx]
        if vl <= 0 { return "" }
        return str_from_u8(self.ex.resp_buf, self.ex.hdr_voff[idx], vl)
    }

    pub fn header_eq(mut self, lower_name: str, val: str) -> int {
        let idx = http_resp_header_find(self.ex, lower_name)
        if idx < 0 { return 0 }
        return http_resp_header_val_eq(self.ex, idx, val)
    }

    pub fn close(mut self) -> int {
        let _sc = self.stream_close()
        if self.version == 1 {
            http_async_pool_close(self.h1_async)
        } else if self.version == 2 {
            http2_close(self.h2)
        } else if self.version == 3 {
            mut i = 0
            while i < self.max_streams {
                if self.h3_slots[i] >= 0 {
                    io_quic_close(self.h3_slots[i])
                    self.h3_slots[i] = -1
                }
                i += 1
            }
            http3_close(self.h3)
        }
        self.is_open_flag = 0
        return 0
    }
}
