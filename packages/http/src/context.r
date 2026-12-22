// ---------------------------------------------------------------------------
// 19. Singleton `HttpFactory` & Configured Async / Zero-Alloc / Streaming `Http` Client
// ---------------------------------------------------------------------------

pub fn http_policy_auto() -> int { return 0 }
pub fn http_policy_or_lower() -> int { return 1 }
pub fn http_policy_or_higher() -> int { return 2 }
pub fn http_policy_exact() -> int { return 3 }

struct HttpOptions {
    version: int,       // 0 = auto (H3 -> H2 -> H1.1), 1 = HTTP/1.1, 2 = HTTP/2, 3 = HTTP/3 (QUIC)
    policy: int,        // 0 = auto, 1 = or_lower, 2 = or_higher, 3 = exact
    tls: int,           // 0 = plaintext (v3 always uses QUIC/TLS), 1 = TLS
    timeout_ms: int,    // 0 -> 5000 ms
    retries: int,       // 0 = no retries (http_options() sets 2)
    max_streams: int,   // 0 -> 16
    async_workers: int, // 0 -> 4
    req_buf_cap: int,   // 0 -> 4096
    resp_buf_cap: int,  // 0 -> 65536
    max_hdrs: int,      // 0 -> 32
    insecure: int       // 0 = verify CA / system store, 1 = dev skip verify
}

pub fn http_options() -> HttpOptions {
    return HttpOptions {
        version: 0,
        policy: 0,
        tls: 0,
        timeout_ms: 5000,
        retries: 2,
        max_streams: 16,
        async_workers: 4,
        req_buf_cap: 4096,
        resp_buf_cap: 65536,
        max_hdrs: 32,
        insecure: 0
    }
}

fn http_opts_copy(o: HttpOptions) -> HttpOptions {
    return HttpOptions {
        version: o.version,
        policy: o.policy,
        tls: o.tls,
        timeout_ms: o.timeout_ms,
        retries: o.retries,
        max_streams: o.max_streams,
        async_workers: o.async_workers,
        req_buf_cap: o.req_buf_cap,
        resp_buf_cap: o.resp_buf_cap,
        max_hdrs: o.max_hdrs,
        insecure: o.insecure
    }
}

struct HttpProtoCache {
    hosts: u8_buf,
    meta: i64_buf,
    cap: int
}

fn http_proto_cache_new() -> Mutex<HttpProtoCache> {
    let cap = 64
    mut st = HttpProtoCache {
        hosts: u8_buf(cap * 128),
        meta: i64_buf(cap * 6),
        cap: cap
    }
    return mutex(st)
}

fn http_proto_cache_get_locked(mut c: HttpProtoCache, host: str, mut args: i64_buf) -> int {
    let port = args[0]
    let now_ns = args[1]
    let hlen = len(host)
    args[2] = 0
    args[3] = 0
    if hlen <= 0 || hlen > 128 { return 0 }
    mut i = 0
    while i < c.cap {
        let b = i * 6
        let slen = c.meta[b]
        if slen == hlen && c.meta[b + 1] == port {
            if u8_eq(c.hosts, i * 128, slen, host) != 0 {
                let exp = c.meta[b + 4]
                if exp > 0 && now_ns > exp {
                    c.meta[b] = 0
                    c.meta[b + 2] = 0
                    return 0
                }
                c.meta[b + 5] = now_ns
                args[2] = c.meta[b + 2]
                args[3] = c.meta[b + 3]
                return c.meta[b + 2]
            }
        }
        i += 1
    }
    return 0
}

fn http_proto_cache_get(mu: Mutex<HttpProtoCache>, host: str, port: int, mut out_pair: i64_buf) -> int {
    mut args = i64_buf(4)
    args[0] = port
    args[1] = clock_ns()
    let p = mu.lock(c => http_proto_cache_get_locked(c, host, args))
    out_pair[0] = args[2]
    out_pair[1] = args[3]
    return p
}

fn http_proto_cache_set_locked(mut c: HttpProtoCache, host: str, args: i64_buf) -> int {
    let port = args[0]
    let proto = args[1]
    let alt_port = args[2]
    let exp_ns = args[3]
    let now_ns = args[4]
    let hlen = len(host)
    if hlen <= 0 || hlen > 128 { return 0 }

    mut free_i = -1
    mut old_i = 0
    mut old_ts = now_ns + 1
    mut i = 0
    while i < c.cap {
        let b = i * 6
        let slen = c.meta[b]
        if slen == 0 {
            if free_i < 0 { free_i = i }
        } else {
            if slen == hlen && c.meta[b + 1] == port {
                if u8_eq(c.hosts, i * 128, slen, host) != 0 {
                    c.meta[b + 2] = proto
                    c.meta[b + 3] = alt_port
                    c.meta[b + 4] = exp_ns
                    c.meta[b + 5] = now_ns
                    if proto == 0 { c.meta[b] = 0 }
                    return 1
                }
            }
            if c.meta[b + 5] < old_ts {
                old_ts = c.meta[b + 5]
                old_i = i
            }
        }
        i += 1
    }
    if proto == 0 { return 0 }
    mut slot = free_i
    if slot < 0 { slot = old_i }
    let _w = u8_write_str(c.hosts, slot * 128, host)
    let sb = slot * 6
    c.meta[sb] = hlen
    c.meta[sb + 1] = port
    c.meta[sb + 2] = proto
    c.meta[sb + 3] = alt_port
    c.meta[sb + 4] = exp_ns
    c.meta[sb + 5] = now_ns
    return 1
}

fn http_proto_cache_set(
    mu: Mutex<HttpProtoCache>,
    host: str,
    port: int,
    proto: int,
    alt_port: int,
    ttl_sec: int
) -> int {
    let now = clock_ns()
    mut args = i64_buf(6)
    args[0] = port
    args[1] = proto
    args[2] = alt_port
    mut exp = 0
    if ttl_sec > 0 { exp = now + ttl_sec * 1000000000 }
    args[3] = exp
    args[4] = now
    return mu.lock(c => http_proto_cache_set_locked(c, host, args))
}

fn http_proto_cache_clear_locked(mut c: HttpProtoCache) -> int {
    mut i = 0
    while i < c.cap {
        let b = i * 6
        c.meta[b] = 0
        c.meta[b + 2] = 0
        i += 1
    }
    return 0
}

fn http_proto_cache_clear(mu: Mutex<HttpProtoCache>) -> int {
    return mu.lock(c => http_proto_cache_clear_locked(c))
}

fn http_parse_alt_svc_h3(buf: u8_buf, off: int, vlen: int, def_port: int, mut out_pair: i64_buf) -> int {
    if vlen <= 0 { return 0 }
    let end = off + vlen
    mut s = off
    while s < end && (buf[s] == 32 || buf[s] == 9) { s += 1 }
    mut e = end
    while e > s && (buf[e - 1] == 32 || buf[e - 1] == 9) { e -= 1 }
    if e - s == 5 {
        if (buf[s] & 223) == 67 && (buf[s + 1] & 223) == 76 && (buf[s + 2] & 223) == 69 && (buf[s + 3] & 223) == 65 && (buf[s + 4] & 223) == 82 {
            return -1
        }
    }

    mut p = s
    while p < e {
        while p < e && (buf[p] == 32 || buf[p] == 9 || buf[p] == 44) { p += 1 }
        if p >= e { break }
        mut comma = p
        while comma < e && buf[comma] != 44 { comma += 1 }

        if p + 4 < comma {
            let b0 = buf[p] & 255
            let b1 = buf[p + 1] & 255
            let b2 = buf[p + 2] & 255
            let b3 = buf[p + 3] & 255
            if (b0 == 104 || b0 == 72) && b1 == 51 && b2 == 61 && b3 == 34 {
                mut qp = p + 4
                mut colon = -1
                while qp < comma && buf[qp] != 34 {
                    if buf[qp] == 58 { colon = qp }
                    qp += 1
                }
                if qp < comma && buf[qp] == 34 {
                    mut h3_port = def_port
                    if colon >= 0 && colon + 1 < qp {
                        mut pv = 0
                        mut k = colon + 1
                        mut any_d = 0
                        while k < qp {
                            let ch = buf[k] & 255
                            if ch >= 48 && ch <= 57 {
                                pv = pv * 10 + (ch - 48)
                                any_d = 1
                            } else { any_d = 0; break }
                            k += 1
                        }
                        if any_d != 0 && pv > 0 { h3_port = pv }
                    }
                    mut ma = 86400
                    mut sp = qp + 1
                    while sp < comma {
                        if buf[sp] == 59 {
                            sp += 1
                            while sp < comma && (buf[sp] == 32 || buf[sp] == 9) { sp += 1 }
                            if sp + 3 < comma {
                                let m0 = buf[sp] & 255
                                let m1 = buf[sp + 1] & 255
                                let m2 = buf[sp + 2] & 255
                                if (m0 == 109 || m0 == 77) && (m1 == 97 || m1 == 65) && m2 == 61 {
                                    mut mp = sp + 3
                                    mut mv = 0
                                    mut md = 0
                                    while mp < comma {
                                        let mc = buf[mp] & 255
                                        if mc >= 48 && mc <= 57 {
                                            mv = mv * 10 + (mc - 48)
                                            md = 1
                                        } else { break }
                                        mp += 1
                                    }
                                    if md != 0 { ma = mv }
                                }
                            }
                        }
                        sp += 1
                    }
                    out_pair[0] = h3_port
                    out_pair[1] = ma
                    return 1
                }
            }
        }
        p = comma + 1
    }
    return 0
}

fn http_record_alt_svc(cache: Mutex<HttpProtoCache>, host: str, port: int, mut ex: HttpExchange) -> int {
    if len(host) <= 0 || ex.meta[1] != 0 { return 0 }
    let idx = http_resp_header_find(ex, "alt-svc")
    if idx < 0 { return 0 }
    let vo = ex.hdr_voff[idx]
    let vl = ex.hdr_vlen[idx]
    mut pair = i64_buf(4)
    let r = http_parse_alt_svc_h3(ex.resp_buf, vo, vl, port, pair)
    if r == 1 {
        if pair[1] <= 0 {
            return http_proto_cache_set(cache, host, port, 0, 0, 0)
        }
        return http_proto_cache_set(cache, host, port, 3, pair[0], pair[1])
    }
    if r == -1 {
        return http_proto_cache_set(cache, host, port, 0, 0, 0)
    }
    return 0
}

fn http_fac_mut_ref(f: HttpClientFactory) -> HttpClientFactory {
    return HttpClientFactory {
        pool: f.pool,
        tls_ctx: f.tls_ctx,
        next_id: f.next_id,
        max_clients: f.max_clients,
        pin_sha256: f.pin_sha256
    }
}

// ---------------------------------------------------------------------------
// 19b. Advanced DelegatingHandler-Style `HttpHandler` Pipeline
// ---------------------------------------------------------------------------


struct HttpContext {
    host: str,
    port: int,
    protocol_version: int,
    method: int,
    raw_path: str,
    ex: HttpExchange,
    meta: i64_buf, // [0]=attempt, [1]=start_ns, [2]=elapsed_ns, [3]=rc, [4]=sc, [5]=retry_req, [6]=retry_delay_ms, [7]=max_retries, [8]=body_off, [9]=body_len, [10]=has_path_override, [11]=path_len, [12]=async_sc_done, [13..15]=async, [16]=cur_method, [17]=is_tls, [18]=redirect_count, [19]=clear_body, [21..24]=redirect target (cross-origin flag, is_tls, port, host_len), [26..28]=identity of the request the current response answers once a redirect replaced it (1 + is_tls or -1 if not kept, host_len, path_len)
    path_buf: u8_buf // [0..1024)=path override, [1024..1536)=redirect target host, [1536..2048)=answered request host, [2048..3072)=answered request path
}

fn http_req_append_custom_line(
    mut ex: HttpExchange,
    name: str,
    prefix: str,
    val: str,
    int_val: int,
    use_int: int
) -> int {
    let nlen = len(name)
    let plen = len(prefix)
    let vlen = len(val)
    if nlen <= 0 || http_has_ctl_or_sp(name) != 0 { return http_err_proto() }
    if http_has_ctl(prefix) != 0 || (use_int == 0 && http_has_ctl(val) != 0) { return http_err_proto() }
    let p = ex.meta[5]
    if p < 0 || nlen > ex.custom_hdr_cap - p || plen > ex.custom_hdr_cap - p - nlen || vlen > ex.custom_hdr_cap - p - nlen - plen - 32 {
        return http_err_cap()
    }
    mut q = p + u8_write_str(ex.custom_hdrs, p, name)
    if u8_find_byte(ex.custom_hdrs, p, q, 58) >= 0 { return http_err_proto() }
    ex.custom_hdrs[q] = 58
    ex.custom_hdrs[q + 1] = 32
    q += 2
    if plen > 0 { q += u8_write_str(ex.custom_hdrs, q, prefix) }
    if use_int != 0 {
        q += u8_write_int(ex.custom_hdrs, q, int_val)
    } else if vlen > 0 {
        q += u8_write_str(ex.custom_hdrs, q, val)
    }
    ex.meta[5] = http_write_crlf(ex.custom_hdrs, q)
    return 0
}

fn http_req_append_custom_bytes(
    mut ex: HttpExchange,
    name: str,
    prefix: str,
    src: u8_buf,
    off: int,
    n: int
) -> int {
    let nlen = len(name)
    let plen = len(prefix)
    if nlen <= 0 || n < 0 || off < 0 || off > len(src) || n > len(src) - off { return http_err_proto() }
    if http_has_ctl_or_sp(name) != 0 || http_has_ctl(prefix) != 0 || http_has_ctl_buf(src, off, n) != 0 {
        return http_err_proto()
    }
    let p = ex.meta[5]
    if p < 0 || nlen > ex.custom_hdr_cap - p || plen > ex.custom_hdr_cap - p - nlen || n > ex.custom_hdr_cap - p - nlen - plen - 8 {
        return http_err_cap()
    }
    mut q = p + u8_write_str(ex.custom_hdrs, p, name)
    if u8_find_byte(ex.custom_hdrs, p, q, 58) >= 0 { return http_err_proto() }
    ex.custom_hdrs[q] = 58
    ex.custom_hdrs[q + 1] = 32
    q += 2
    if plen > 0 { q += u8_write_str(ex.custom_hdrs, q, prefix) }
    if n > 0 {
        buf_copy(ex.custom_hdrs, q, src, off, n)
        q += n
    }
    ex.meta[5] = http_write_crlf(ex.custom_hdrs, q)
    return 0
}

impl HttpContext {
    pub fn host(self) -> str {
        if self.meta[21] != 0 && self.meta[24] > 0 {
            return str_from_u8(self.path_buf, 1024, self.meta[24])
        }
        return self.host
    }
    pub fn port(self) -> int {
        if self.meta[21] != 0 && self.meta[23] > 0 { return self.meta[23] }
        return self.port
    }
    pub fn version(self) -> int { return self.protocol_version }
    pub fn is_tls(self) -> int {
        if self.meta[21] != 0 { return self.meta[22] }
        return self.meta[17]
    }
    pub fn method(self) -> int { return self.meta[16] }
    pub fn set_method(mut self, m: int) -> int {
        self.meta[16] = m
        return 0
    }
    pub fn clear_body(mut self) -> int {
        self.meta[19] = 1
        self.meta[8] = 0
        self.meta[9] = 0
        return 0
    }
    pub fn req_body_off(self) -> int { return self.meta[8] }
    pub fn req_body_len(self) -> int { return self.meta[9] }
    pub fn attempt(self) -> int { return self.meta[0] }
    pub fn elapsed_ns(self) -> int { return self.meta[2] }
    pub fn redirect_count(self) -> int { return self.meta[18] }
    pub fn inc_redirect_count(mut self) -> int {
        let c = self.meta[18] + 1
        self.meta[18] = c
        return c
    }
    pub fn set_max_retries(mut self, max_r: int) -> int {
        if max_r > self.meta[7] { self.meta[7] = max_r }
        return self.meta[7]
    }

    pub fn path(self) -> str {
        if self.meta[10] != 0 {
            return str_from_u8(self.path_buf, 0, self.meta[11])
        }
        return self.raw_path
    }

    pub fn set_path(mut self, p: str) -> int {
        let n = len(p)
        if n > 1024 { return http_err_cap() }
        if n > 0 { let _w = u8_write_str(self.path_buf, 0, p) }
        self.meta[10] = 1
        self.meta[11] = n
        return 0
    }

    pub fn prepend_path(mut self, prefix: str) -> int {
        let cur = self.path()
        let pl = len(prefix)
        let cl = len(cur)
        if pl + cl > 1024 { return http_err_cap() }
        mut tmp = u8_buf(1024)
        mut wp = 0
        if pl > 0 { wp += u8_write_str(tmp, wp, prefix) }
        if cl > 0 { wp += u8_write_str(tmp, wp, cur) }
        if wp > 0 { buf_copy(self.path_buf, 0, tmp, 0, wp) }
        self.meta[10] = 1
        self.meta[11] = wp
        return 0
    }

    pub fn set_header(mut self, name: str, val: str) -> int {
        return http_req_add_header(self.ex, name, val)
    }

    pub fn set_header_prefix(mut self, name: str, prefix: str, val: str) -> int {
        return http_req_append_custom_line(self.ex, name, prefix, val, 0, 0)
    }

    pub fn set_header_int(mut self, name: str, prefix: str, v: int) -> int {
        return http_req_append_custom_line(self.ex, name, prefix, "", v, 1)
    }

    pub fn set_header_bytes(mut self, name: str, prefix: str, src: u8_buf, off: int, n: int) -> int {
        return http_req_append_custom_bytes(self.ex, name, prefix, src, off, n)
    }

    pub fn status(self) -> int { return http_resp_status(self.ex) }
    pub fn err(self) -> int { return http_resp_err(self.ex) }
    pub fn rc(self) -> int { return self.meta[3] }
    pub fn is_short_circuit(self) -> int { return self.meta[4] }
    pub fn body_len(self) -> int { return http_resp_body_len(self.ex) }
    pub fn body_off(self) -> int { return http_resp_body_off(self.ex) }
    pub fn body_eq(self, s: str) -> int { return http_resp_body_eq(self.ex, s) }
    pub fn body(self) -> str { return http_resp_body_str(self.ex) }
    pub fn body_copy(self, mut dst: u8_buf, off: int) -> int { return http_resp_body_copy(self.ex, dst, off) }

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

    pub fn set_status(mut self, code: int) -> int {
        self.ex.meta[0] = code
        return 0
    }

    pub fn set_err(mut self, code: int) -> int {
        self.ex.meta[1] = code
        self.meta[3] = code
        return 0
    }

    pub fn respond(mut self, status: int, body: str) -> int {
        let bl = len(body)
        if bl > self.ex.resp_cap { return http_err_cap() }
        http_exchange_reset(self.ex)
        if bl > 0 { let _w = u8_write_str(self.ex.resp_buf, 0, body) }
        self.ex.meta[0] = status
        self.ex.meta[1] = 0
        self.ex.meta[2] = 0
        self.ex.meta[3] = bl
        self.meta[3] = 0
        self.meta[4] = 1
        return 1
    }

    pub fn respond_bytes(mut self, status: int, src: u8_buf, off: int, n: int) -> int {
        if n > self.ex.resp_cap { return http_err_cap() }
        http_exchange_reset(self.ex)
        if n > 0 { buf_copy(self.ex.resp_buf, 0, src, off, n) }
        self.ex.meta[0] = status
        self.ex.meta[1] = 0
        self.ex.meta[2] = 0
        self.ex.meta[3] = n
        self.meta[3] = 0
        self.meta[4] = 1
        return 1
    }

    pub fn fail(mut self, err_code: int) -> int {
        http_exchange_reset(self.ex)
        self.ex.meta[1] = err_code
        self.meta[3] = err_code
        self.meta[4] = 1
        return 1
    }

    pub fn retry(mut self, delay_ms: int) -> int {
        self.meta[5] = 1
        self.meta[6] = delay_ms
        return 0
    }

    pub fn replace_body_bytes(mut self, src: u8_buf, off: int, n: int) -> int {
        let boff = self.ex.meta[2]
        if boff + n > self.ex.resp_cap { return http_err_cap() }
        if n > 0 { buf_copy(self.ex.resp_buf, boff, src, off, n) }
        self.ex.meta[3] = n
        return 0
    }
}

trait HttpHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int { return 0 }
    fn on_response(mut self, mut ctx: HttpContext) -> int { return 0 }
}

struct HttpNoopHandler { dummy: int }
impl HttpHandler for HttpNoopHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int { return 0 }
}

struct HttpHandlerBox {
    slots: dyn HttpHandler[],
    count: int
}

fn http_hbox_new() -> Mutex<HttpHandlerBox> {
    mut b = HttpHandlerBox {
        slots: array(16, dyn HttpHandler(HttpNoopHandler { dummy: 0 })),
        count: 0
    }
    return mutex(b)
}

fn http_hbox_add_locked(mut b: HttpHandlerBox, mut h: dyn HttpHandler) -> int {
    if b.count >= len(b.slots) { return -1 }
    b.slots[b.count] = h
    b.count = b.count + 1
    return b.count
}

fn http_hbox_run_req_locked(mut b: HttpHandlerBox, mut ctx: HttpContext, mut out_exec: i64_buf) -> int {
    mut i = 0
    mut sc = 0
    while i < b.count {
        let r = b.slots[i].on_request(ctx)
        out_exec[0] = i + 1
        if r != 0 { sc = r; break }
        i += 1
    }
    return sc
}

fn http_hbox_run_resp_locked(mut b: HttpHandlerBox, mut ctx: HttpContext, exec_n: int) -> int {
    mut j = exec_n - 1
    while j >= 0 {
        let _r = b.slots[j].on_response(ctx)
        j -= 1
    }
    return 0
}

