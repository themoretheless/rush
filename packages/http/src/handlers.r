// --- 7 Built-In Production Handlers ---

struct HttpHeaderHandler {
    name: str,
    val: str
}
pub fn http_header_handler(name: str, val: str) -> HttpHeaderHandler {
    return HttpHeaderHandler { name: name, val: val }
}
impl HttpHandler for HttpHeaderHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        // Default headers belong to the origin the client was built for: a redirect hop
        // to another scheme, host or port must not receive them (they may carry credentials).
        if ctx.meta[21] != 0 { return 0 }
        let _w = ctx.set_header(self.name, self.val)
        return 0
    }
}

struct HttpBearerAuthHandler {
    tok_buf: Mutex<u8_buf>,
    tok_len: atomic_i64
}
pub fn http_bearer_auth_set_token(h: HttpBearerAuthHandler, token: str) -> int {
    let n = len(token)
    if n > 512 { return http_err_cap() }
    let _w = h.tok_buf.lock(tb => {
        if n > 0 { let _x = u8_write_str(tb, 0, token) }
        n
    })
    atomic_store(h.tok_len, n)
    return 0
}
pub fn http_bearer_auth_handler(token: str) -> HttpBearerAuthHandler {
    mut tb = u8_buf(512)
    mut n = len(token)
    if n > 512 { n = 512 }
    if n > 0 { let _x = u8_write_str(tb, 0, token) }
    return HttpBearerAuthHandler { tok_buf: mutex(tb), tok_len: atomic_i64(n) }
}
impl HttpHandler for HttpBearerAuthHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        if ctx.meta[21] != 0 { return 0 }
        let tlen = atomic_load(self.tok_len)
        if tlen <= 0 { return 0 }
        mut ex = ctx.ex
        return self.tok_buf.lock(tb => http_req_append_custom_bytes(ex, "authorization", "Bearer ", tb, 0, tlen))
    }
}

struct HttpBasePathHandler {
    prefix: str
}
pub fn http_base_path_handler(prefix: str) -> HttpBasePathHandler {
    return HttpBasePathHandler { prefix: prefix }
}
impl HttpHandler for HttpBasePathHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        if ctx.meta[10] == 0 {
            let _p = ctx.prepend_path(self.prefix)
        }
        return 0
    }
}

struct HttpTraceIdHandler {
    header_name: str,
    prefix: str,
    seq: atomic_i64
}
pub fn http_trace_id_handler(header_name: str, prefix: str) -> HttpTraceIdHandler {
    return HttpTraceIdHandler { header_name: header_name, prefix: prefix, seq: atomic_i64(0) }
}
impl HttpHandler for HttpTraceIdHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        let id = atomic_add(self.seq, 1) + 1
        let _w = ctx.set_header_int(self.header_name, self.prefix, id)
        return 0
    }
}

struct HttpMetricsHandler {
    stats: Mutex<i64_buf> // [0]=total, [1]=2xx, [2]=4xx, [3]=5xx, [4]=transport_err, [5]=short_circuits, [6]=total_ns, [7]=max_ns
}
pub fn http_metrics_handler() -> HttpMetricsHandler {
    mut b = i64_buf(8)
    return HttpMetricsHandler { stats: mutex(b) }
}
fn http_metrics_record_locked(mut b: i64_buf, packed: int, el: int) -> int {
    let sc = packed & 1
    let status = (packed >> 1) & 1023
    let err = (packed >> 16) - 1024
    b[0] = b[0] + 1
    if sc != 0 { b[5] = b[5] + 1 }
    if err != 0 {
        b[4] = b[4] + 1
    } else if status >= 200 && status < 300 {
        b[1] = b[1] + 1
    } else if status >= 400 && status < 500 {
        b[2] = b[2] + 1
    } else if status >= 500 {
        b[3] = b[3] + 1
    }
    if el > 0 {
        b[6] = b[6] + el
        if el > b[7] { b[7] = el }
    }
    return 0
}
impl HttpHandler for HttpMetricsHandler {
    fn on_response(mut self, mut ctx: HttpContext) -> int {
        let err_u = ctx.err() + 1024
        let status = ctx.status()
        let sc = ctx.is_short_circuit() & 1
        let packed = (err_u << 16) + ((status & 1023) << 1) + sc
        let el = ctx.elapsed_ns()
        return self.stats.lock(b => http_metrics_record_locked(b, packed, el))
    }
}
pub fn http_metrics_total(h: HttpMetricsHandler) -> int { return h.stats.lock(b => b[0]) }
pub fn http_metrics_ok_2xx(h: HttpMetricsHandler) -> int { return h.stats.lock(b => b[1]) }
pub fn http_metrics_err_4xx(h: HttpMetricsHandler) -> int { return h.stats.lock(b => b[2]) }
pub fn http_metrics_err_5xx(h: HttpMetricsHandler) -> int { return h.stats.lock(b => b[3]) }
pub fn http_metrics_transport_err(h: HttpMetricsHandler) -> int { return h.stats.lock(b => b[4]) }
pub fn http_metrics_short_circuits(h: HttpMetricsHandler) -> int { return h.stats.lock(b => b[5]) }
pub fn http_metrics_avg_ns(h: HttpMetricsHandler) -> int {
    return h.stats.lock(b => {
        mut res = 0
        if b[0] > 0 { res = b[6] / b[0] }
        res
    })
}
pub fn http_metrics_max_ns(h: HttpMetricsHandler) -> int { return h.stats.lock(b => b[7]) }

struct HttpCacheState {
    origins: u8_buf,
    paths: u8_buf,
    bodies: u8_buf,
    etags: u8_buf,
    last_mods: u8_buf,
    vary_hdrs: u8_buf,
    vary_vals: u8_buf,
    scratch: u8_buf,
    vkey_buf: u8_buf,
    cc_tmp: i64_buf,
    vary_tmp: u8_buf,
    meta: i64_buf, // per slot i*14: [0]=plen,[1]=status,[2]=blen,[3]=exp_ms,[4]=valid,[5]=etag_len,[6]=lm_len,[7]=vary_len,[8]=vary_star,[9]=must_reval,[10]=no_cache,[11]=vary_val_len,[12]=port_tls,[13]=orig_len
    cap: int,
    max_body: int,
    next_slot: int,
    hits: int,
    misses: int,
    revalidated: int
}
struct HttpCacheHandler {
    state: Mutex<HttpCacheState>,
    ttl_ms: int
}
pub fn http_cache_handler(max_entries: int, ttl_ms: int) -> HttpCacheHandler {
    mut cap = max_entries
    if cap < 4 { cap = 4 }
    mut mb = 4096
    mut st = HttpCacheState {
        origins: u8_buf(cap * 256),
        paths: u8_buf(cap * 256),
        bodies: u8_buf(cap * mb),
        etags: u8_buf(cap * 128),
        last_mods: u8_buf(cap * 64),
        vary_hdrs: u8_buf(cap * 128),
        vary_vals: u8_buf(cap * 256),
        scratch: u8_buf(512),
        vkey_buf: u8_buf(256),
        cc_tmp: i64_buf(8),
        vary_tmp: u8_buf(128),
        meta: i64_buf(cap * 14),
        cap: cap,
        max_body: mb,
        next_slot: 0,
        hits: 0,
        misses: 0,
        revalidated: 0
    }
    return HttpCacheHandler { state: mutex(st), ttl_ms: ttl_ms }
}
fn http_cache_parse_cc_buf(b: u8_buf, voff: int, vlen: int, mut scratch: u8_buf, mut out_cc: i64_buf) -> int {
    let vend = voff + vlen
    mut p = voff
    while p < vend {
        while p < vend && (b[p] == 32 || b[p] == 9 || b[p] == 44) { p += 1 }
        if p >= vend { break }
        mut e = p
        while e < vend && b[e] != 44 { e += 1 }
        mut te = e
        while te > p && (b[te - 1] == 32 || b[te - 1] == 9) { te -= 1 }
        let eq = u8_find_byte(b, p, te, 61)
        if eq < 0 {
            let tlen = te - p
            if http_ascii_eq_ci_buf(b, p, tlen, scratch, "no-store") != 0 { out_cc[0] = 1 }
            else if http_ascii_eq_ci_buf(b, p, tlen, scratch, "no-cache") != 0 { out_cc[1] = 1 }
            else if http_ascii_eq_ci_buf(b, p, tlen, scratch, "must-revalidate") != 0 { out_cc[2] = 1 }
        } else {
            let klen = eq - p
            mut vs = eq + 1
            mut ve = te
            if vs + 1 < ve && b[vs] == 34 && b[ve - 1] == 34 { vs += 1; ve -= 1 }
            let iv = http_parse_uint(b, vs, ve - vs)
            if http_ascii_eq_ci_buf(b, p, klen, scratch, "max-age") != 0 {
                if iv >= 0 { out_cc[3] = iv }
            } else if http_ascii_eq_ci_buf(b, p, klen, scratch, "s-maxage") != 0 {
                if iv >= 0 { out_cc[4] = iv }
            } else if http_ascii_eq_ci_buf(b, p, klen, scratch, "no-cache") != 0 {
                out_cc[1] = 1
            }
        }
        p = e + 1
    }
    return 0
}
fn http_cache_ci_slice_eq(
    a: u8_buf,
    aoff: int,
    b: u8_buf,
    boff: int,
    n: int
) -> int {
    mut i = 0
    while i < n {
        mut ca = a[aoff + i] & 255
        mut cb = b[boff + i] & 255
        if ca >= 65 && ca <= 90 { ca += 32 }
        if cb >= 65 && cb <= 90 { cb += 32 }
        if ca != cb { return 0 }
        i += 1
    }
    return 1
}
fn http_cache_build_vary_key(
    vary_spec: u8_buf,
    voff: int,
    vlen: int,
    req_hdrs: u8_buf,
    req_len: int,
    mut scratch: u8_buf,
    mut dst: u8_buf
) -> int {
    if vlen <= 0 { return 0 }
    let vend = voff + vlen
    let dcap = len(dst)
    mut wp = 0
    mut p = voff
    while p < vend {
        while p < vend && (vary_spec[p] == 32 || vary_spec[p] == 9 || vary_spec[p] == 44) { p += 1 }
        if p >= vend { break }
        mut e = p
        while e < vend && vary_spec[e] != 44 { e += 1 }
        mut te = e
        while te > p && (vary_spec[te - 1] == 32 || vary_spec[te - 1] == 9) { te -= 1 }
        let fl = te - p
        if fl > 0 && fl <= 255 {
            let _lf = http_lower_bytes(vary_spec, p, fl, scratch, 0)
            if wp + fl + 2 > dcap { return -1 }
            buf_copy(dst, wp, scratch, 0, fl)
            wp += fl
            dst[wp] = 61
            wp += 1

            mut found = 0
            mut hp = 0
            while hp < req_len {
                mut nl = http_find_crlf(req_hdrs, hp, req_len)
                if nl < 0 { nl = req_len }
                let col = u8_find_byte(req_hdrs, hp, nl, 58)
                if col > hp {
                    mut ks = hp
                    mut ke = col
                    while ks < ke && (req_hdrs[ks] == 32 || req_hdrs[ks] == 9) { ks += 1 }
                    while ke > ks && (req_hdrs[ke - 1] == 32 || req_hdrs[ke - 1] == 9) { ke -= 1 }
                    if ke - ks == fl && http_cache_ci_slice_eq(req_hdrs, ks, scratch, 0, fl) != 0 {
                        mut vs = col + 1
                        mut ve = nl
                        while vs < ve && (req_hdrs[vs] == 32 || req_hdrs[vs] == 9) { vs += 1 }
                        while ve > vs && (req_hdrs[ve - 1] == 32 || req_hdrs[ve - 1] == 9) { ve -= 1 }
                        let vl = ve - vs
                        if found != 0 {
                            if wp + 2 > dcap { return -1 }
                            dst[wp] = 44; dst[wp + 1] = 32
                            wp += 2
                        }
                        if wp + vl > dcap { return -1 }
                        if vl > 0 {
                            buf_copy(dst, wp, req_hdrs, vs, vl)
                            wp += vl
                        }
                        found = 1
                    }
                }
                hp = nl + 2
            }
            if found == 0 {
                if wp + 1 > dcap { return -1 }
                dst[wp] = 1
                wp += 1
            }
            if wp + 1 > dcap { return -1 }
            dst[wp] = 0
            wp += 1
        }
        p = e + 1
    }
    return wp
}
fn http_cache_origin_match(st: HttpCacheState, slot: int, host: str, port_tls: int) -> int {
    let b = slot * 14
    let hlen = len(host)
    if st.meta[b + 12] != port_tls || st.meta[b + 13] != hlen { return 0 }
    if hlen == 0 { return 1 }
    return u8_eq(st.origins, slot * 256, hlen, host)
}
fn http_cache_clamp_sec(s: int) -> int {
    if s < 0 { return 0 }
    if s > 1000000000 { return 1000000000 }
    return s
}
fn http_cache_req_locked(mut st: HttpCacheState, mut ctx: HttpContext, now_ms: int) -> int {
    let host = ctx.host()
    let hlen = len(host)
    let port_tls = (ctx.port() << 1) + (ctx.is_tls() & 1)
    let path = ctx.path()
    let plen = len(path)
    let dst_cap = ctx.ex.resp_cap
    let req_hdrs = ctx.ex.custom_hdrs
    let req_len = ctx.ex.meta[5]
    if hlen > 256 || plen <= 0 || plen > 256 { st.misses = st.misses + 1; return 0 }
    mut vkey = st.vkey_buf
    mut i = 0
    while i < st.cap {
        let b = i * 14
        if st.meta[b + 4] != 0 && st.meta[b] == plen && http_cache_origin_match(st, i, host, port_tls) != 0 && u8_eq(st.paths, i * 256, plen, path) != 0 {
            if st.meta[b + 8] != 0 {
                i += 1
                continue
            }
            let vlen = st.meta[b + 7]
            if vlen > 0 {
                let vkl = http_cache_build_vary_key(st.vary_hdrs, i * 128, vlen, req_hdrs, req_len, st.scratch, vkey)
                if vkl < 0 || vkl != st.meta[b + 11] || http_slice_eq(st.vary_vals, i * 256, st.meta[b + 11], vkey, 0, vkl) == 0 {
                    i += 1
                    continue
                }
            }
            let exp_ms = st.meta[b + 3]
            let nc = st.meta[b + 10]
            let is_fresh = nc == 0 && exp_ms > 0 && now_ms < exp_ms
            if is_fresh {
                let blen = st.meta[b + 2]
                if blen > dst_cap { st.misses = st.misses + 1; return 0 }
                st.hits = st.hits + 1
                return ctx.respond_bytes(st.meta[b + 1], st.bodies, i * st.max_body, blen)
            }
            // Stale or no-cache: prepare conditional validators if stored
            let elen = st.meta[b + 5]
            let lmlen = st.meta[b + 6]
            if elen > 0 || lmlen > 0 {
                ctx.meta[25] = i + 1
                if elen > 0 {
                    let _hi = ctx.set_header_bytes("If-None-Match", "", st.etags, i * 128, elen)
                }
                if lmlen > 0 {
                    let _hm = ctx.set_header_bytes("If-Modified-Since", "", st.last_mods, i * 64, lmlen)
                }
                st.misses = st.misses + 1
                return 0
            }
            st.meta[b + 4] = 0
        }
        i += 1
    }
    st.misses = st.misses + 1
    return 0
}
fn http_cache_invalidate_locked(mut st: HttpCacheState, host: str, port_tls: int, path: str) -> int {
    let plen = len(path)
    if plen <= 0 || plen > 256 { return 0 }
    mut i = 0
    while i < st.cap {
        let b = i * 14
        if st.meta[b + 4] != 0 && st.meta[b] == plen && http_cache_origin_match(st, i, host, port_tls) != 0 && u8_eq(st.paths, i * 256, plen, path) != 0 {
            st.meta[b + 4] = 0
        }
        i += 1
    }
    return 0
}
fn http_cache_resp_locked(mut st: HttpCacheState, mut ctx: HttpContext, ttl_ms: int) -> int {
    let m = ctx.method()
    let status = ctx.status()
    let host = ctx.host()
    let hlen = len(host)
    let port_tls = (ctx.port() << 1) + (ctx.is_tls() & 1)
    let p = ctx.path()
    let plen = len(p)

    // RFC 9111 §4.4: Invalidate on unsafe methods returning 2xx/3xx
    if m == 2 || m == 3 || m == 4 || m == 6 {
        if status >= 200 && status < 400 {
            let _iv = http_cache_invalidate_locked(st, host, port_tls, p)
        }
        return 0
    }
    if m != 1 { return 0 }

    let hcnt = ctx.ex.meta[4]
    mut cc = st.cc_tmp
    cc[0] = 0
    cc[1] = 0
    cc[2] = 0
    cc[3] = -1
    cc[4] = -1
    mut age_s = 0
    mut exp_hdr_ms = -1
    mut date_hdr_ms = -1
    mut et_idx = -1
    mut lm_idx = -1
    mut vary_buf = st.vary_tmp
    mut vary_len = 0
    mut vary_star = 0

    mut hi = 0
    while hi < hcnt {
        let no = ctx.ex.hdr_noff[hi]
        let nl = ctx.ex.hdr_nlen[hi]
        let vo = ctx.ex.hdr_voff[hi]
        let vl = ctx.ex.hdr_vlen[hi]
        if http_ascii_eq_ci_buf(ctx.ex.resp_buf, no, nl, st.scratch, "cache-control") != 0 {
            let _pc = http_cache_parse_cc_buf(ctx.ex.resp_buf, vo, vl, st.scratch, cc)
        } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, no, nl, st.scratch, "age") != 0 {
            let av = http_parse_uint(ctx.ex.resp_buf, vo, vl)
            if av >= 0 { age_s = av }
        } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, no, nl, st.scratch, "expires") != 0 {
            exp_hdr_ms = http_parse_date_ms(ctx.ex.resp_buf, vo, vl)
        } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, no, nl, st.scratch, "date") != 0 {
            date_hdr_ms = http_parse_date_ms(ctx.ex.resp_buf, vo, vl)
        } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, no, nl, st.scratch, "etag") != 0 {
            et_idx = hi
        } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, no, nl, st.scratch, "last-modified") != 0 {
            lm_idx = hi
        } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, no, nl, st.scratch, "vary") != 0 {
            if vl == 1 && ctx.ex.resp_buf[vo] == 42 { vary_star = 1 }
            else if http_ascii_contains_ci_buf(ctx.ex.resp_buf, vo, vl, st.scratch, "*") != 0 { vary_star = 1 }
            if vl > 0 {
                if vary_len > 0 && vary_len + 2 <= 128 {
                    vary_buf[vary_len] = 44; vary_buf[vary_len + 1] = 32
                    vary_len += 2
                }
                mut cpy = vl
                if vary_len + cpy > 128 { cpy = 128 - vary_len }
                if cpy > 0 {
                    buf_copy(vary_buf, vary_len, ctx.ex.resp_buf, vo, cpy)
                    vary_len += cpy
                }
            }
        }
        hi += 1
    }

    let now_ms = io_now_ms()
    let age_ms = http_cache_clamp_sec(age_s) * 1000
    mut exp_ms = 0
    if cc[4] >= 0 {
        mut rem_ms = http_cache_clamp_sec(cc[4]) * 1000 - age_ms
        if rem_ms < 0 { rem_ms = 0 }
        exp_ms = now_ms + rem_ms
    } else if cc[3] >= 0 {
        mut rem_ms = http_cache_clamp_sec(cc[3]) * 1000 - age_ms
        if rem_ms < 0 { rem_ms = 0 }
        exp_ms = now_ms + rem_ms
    } else if exp_hdr_ms >= 0 {
        if date_hdr_ms > 0 {
            mut fresh_ms = exp_hdr_ms - date_hdr_ms - age_ms
            if fresh_ms < 0 { fresh_ms = 0 }
            exp_ms = now_ms + fresh_ms
        } else {
            exp_ms = exp_hdr_ms
        }
    } else if ttl_ms > 0 {
        exp_ms = now_ms + ttl_ms
    }

    // RFC 9111 304 Not Modified revalidation
    let rslot_1 = ctx.meta[25]
    if status == 304 && rslot_1 > 0 {
        let sl = rslot_1 - 1
        if sl >= 0 && sl < st.cap {
            let b = sl * 14
            if st.meta[b + 4] != 0 && st.meta[b] == plen && http_cache_origin_match(st, sl, host, port_tls) != 0 && u8_eq(st.paths, sl * 256, plen, p) != 0 {
                if cc[0] != 0 || vary_star != 0 {
                    st.meta[b + 4] = 0
                    return 0
                }
                st.meta[b + 3] = exp_ms
                st.meta[b + 9] = cc[2]
                st.meta[b + 10] = cc[1]
                if et_idx >= 0 {
                    mut el = ctx.ex.hdr_vlen[et_idx]
                    if el > 128 { el = 128 }
                    if el > 0 { buf_copy(st.etags, sl * 128, ctx.ex.resp_buf, ctx.ex.hdr_voff[et_idx], el) }
                    st.meta[b + 5] = el
                }
                if lm_idx >= 0 {
                    mut ll = ctx.ex.hdr_vlen[lm_idx]
                    if ll > 64 { ll = 64 }
                    if ll > 0 { buf_copy(st.last_mods, sl * 64, ctx.ex.resp_buf, ctx.ex.hdr_voff[lm_idx], ll) }
                    st.meta[b + 6] = ll
                }
                st.revalidated = st.revalidated + 1
                let blen = st.meta[b + 2]
                let _rb = ctx.replace_body_bytes(st.bodies, sl * st.max_body, blen)
                let _rs = ctx.set_status(200)
                return 0
            }
        }
        return 0
    }

    if status != 200 { return 0 }
    if cc[0] != 0 || vary_star != 0 {
        let _iv = http_cache_invalidate_locked(st, host, port_tls, p)
        return 0
    }

    let blen = ctx.body_len()
    let boff = ctx.body_off()
    if hlen > 256 || plen <= 0 || plen > 256 || blen < 0 || blen > st.max_body { return 0 }

    mut vkey = st.vkey_buf
    mut vkl = 0
    if vary_len > 0 {
        vkl = http_cache_build_vary_key(vary_buf, 0, vary_len, ctx.ex.custom_hdrs, ctx.ex.meta[5], st.scratch, vkey)
        if vkl < 0 { return 0 }
    }

    mut slot = -1
    mut i = 0
    while i < st.cap {
        let b = i * 14
        if st.meta[b + 4] != 0 && st.meta[b] == plen && http_cache_origin_match(st, i, host, port_tls) != 0 && u8_eq(st.paths, i * 256, plen, p) != 0 {
            if st.meta[b + 7] == vary_len && (vary_len == 0 || http_slice_eq(st.vary_hdrs, i * 128, vary_len, vary_buf, 0, vary_len) != 0) {
                if st.meta[b + 11] == vkl && (vkl == 0 || http_slice_eq(st.vary_vals, i * 256, vkl, vkey, 0, vkl) != 0) {
                    slot = i
                    break
                }
            }
        }
        if st.meta[b + 4] == 0 && slot < 0 { slot = i }
        i += 1
    }
    if slot < 0 {
        slot = st.next_slot
        st.next_slot = (st.next_slot + 1) % st.cap
    }
    if hlen > 0 { let _wo = u8_write_str(st.origins, slot * 256, host) }
    let _wp = u8_write_str(st.paths, slot * 256, p)
    if blen > 0 { buf_copy(st.bodies, slot * st.max_body, ctx.ex.resp_buf, boff, blen) }
    let sb = slot * 14
    st.meta[sb] = plen
    st.meta[sb + 1] = 200
    st.meta[sb + 2] = blen
    st.meta[sb + 3] = exp_ms
    st.meta[sb + 4] = 1
    st.meta[sb + 7] = vary_len
    st.meta[sb + 8] = vary_star
    st.meta[sb + 9] = cc[2]
    st.meta[sb + 10] = cc[1]
    st.meta[sb + 11] = vkl
    st.meta[sb + 12] = port_tls
    st.meta[sb + 13] = hlen
    if vary_len > 0 { buf_copy(st.vary_hdrs, slot * 128, vary_buf, 0, vary_len) }
    if vkl > 0 { buf_copy(st.vary_vals, slot * 256, vkey, 0, vkl) }

    if et_idx >= 0 {
        mut el = ctx.ex.hdr_vlen[et_idx]
        if el > 128 { el = 128 }
        if el > 0 { buf_copy(st.etags, slot * 128, ctx.ex.resp_buf, ctx.ex.hdr_voff[et_idx], el) }
        st.meta[sb + 5] = el
    } else {
        st.meta[sb + 5] = 0
    }
    if lm_idx >= 0 {
        mut ll = ctx.ex.hdr_vlen[lm_idx]
        if ll > 64 { ll = 64 }
        if ll > 0 { buf_copy(st.last_mods, slot * 64, ctx.ex.resp_buf, ctx.ex.hdr_voff[lm_idx], ll) }
        st.meta[sb + 6] = ll
    } else {
        st.meta[sb + 6] = 0
    }
    return 0
}
impl HttpHandler for HttpCacheHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        ctx.meta[25] = 0
        if ctx.method() != 1 { return 0 }
        let now_ms = io_now_ms()
        return self.state.lock(st => http_cache_req_locked(st, ctx, now_ms))
    }
    fn on_response(mut self, mut ctx: HttpContext) -> int {
        if ctx.is_short_circuit() != 0 || ctx.err() != 0 { return 0 }
        let ttl = self.ttl_ms
        return self.state.lock(st => http_cache_resp_locked(st, ctx, ttl))
    }
}
pub fn http_cache_hits(h: HttpCacheHandler) -> int { return h.state.lock(st => st.hits) }
pub fn http_cache_misses(h: HttpCacheHandler) -> int { return h.state.lock(st => st.misses) }
pub fn http_cache_revalidated(h: HttpCacheHandler) -> int { return h.state.lock(st => st.revalidated) }
pub fn http_cache_clear(h: HttpCacheHandler) -> int {
    return h.state.lock(st => {
        mut i = 0
        while i < st.cap { st.meta[i * 14 + 4] = 0; i += 1 }
        st.hits = 0
        st.misses = 0
        st.revalidated = 0
        0
    })
}
pub fn http_cache_ref(h: HttpCacheHandler) -> HttpCacheHandler {
    return HttpCacheHandler { state: h.state, ttl_ms: h.ttl_ms }
}

struct HttpStatusGuardHandler {
    min_err_status: int
}
pub fn http_status_guard_handler(min_err_status: int) -> HttpStatusGuardHandler {
    mut s = min_err_status
    if s <= 0 { s = 400 }
    return HttpStatusGuardHandler { min_err_status: s }
}
impl HttpHandler for HttpStatusGuardHandler {
    fn on_response(mut self, mut ctx: HttpContext) -> int {
        if ctx.err() == 0 && ctx.status() >= self.min_err_status {
            let _e = ctx.set_err(http_err_status())
        }
        return 0
    }
}

