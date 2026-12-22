// ---------------------------------------------------------------------------
// 19c. Cookies (RFC 6265), Redirects (RFC 9110), Compression (gzip/zstd), Basic Auth, Query Builder
// ---------------------------------------------------------------------------

struct HttpCookieState {
    cap: int,
    used: i64_buf,
    host_only: i64_buf,
    secure: i64_buf,
    http_only: i64_buf,
    has_exp: i64_buf,
    exp_ms: i64_buf,
    samesite: i64_buf,
    d_off: i64_buf,
    d_len: i64_buf,
    p_off: i64_buf,
    p_len: i64_buf,
    n_off: i64_buf,
    n_len: i64_buf,
    v_off: i64_buf,
    v_len: i64_buf,
    arena: u8_buf,
    arena_pos: int,
    hdr_buf: u8_buf,
    tmp_buf: u8_buf,
    match_idx: i64_buf,
    tb: i64_buf,
    pack: i64_buf
}

struct HttpCookieJar {
    max_entries: int,
    st: Mutex<HttpCookieState>
}

pub fn http_cookie_jar(max_entries: int) -> HttpCookieJar {
    mut cap = max_entries
    if cap <= 0 { cap = 64 }
    mut arena_cap = cap * 512
    if arena_cap < 8192 { arena_cap = 8192 }
    return HttpCookieJar {
        max_entries: cap,
        st: mutex(HttpCookieState {
            cap: cap,
            used: i64_buf(cap),
            host_only: i64_buf(cap),
            secure: i64_buf(cap),
            http_only: i64_buf(cap),
            has_exp: i64_buf(cap),
            exp_ms: i64_buf(cap),
            samesite: i64_buf(cap),
            d_off: i64_buf(cap),
            d_len: i64_buf(cap),
            p_off: i64_buf(cap),
            p_len: i64_buf(cap),
            n_off: i64_buf(cap),
            n_len: i64_buf(cap),
            v_off: i64_buf(cap),
            v_len: i64_buf(cap),
            arena: u8_buf(arena_cap),
            arena_pos: 0,
            hdr_buf: u8_buf(4096),
            tmp_buf: u8_buf(4096),
            match_idx: i64_buf(cap),
            tb: i64_buf(4),
            pack: i64_buf(16)
        })
    }
}

pub fn http_cookie_jar_ref(j: HttpCookieJar) -> HttpCookieJar {
    return HttpCookieJar { max_entries: j.max_entries, st: j.st }
}


fn http_cookie_domain_matches(
    h_buf: u8_buf,
    h_off: int,
    hlen: int,
    arena: u8_buf,
    d_off: int,
    d_len: int,
    host_only: int
) -> int {
    if d_len <= 0 || hlen <= 0 { return 0 }
    if http_slice_eq(h_buf, h_off, hlen, arena, d_off, d_len) != 0 { return 1 }
    if host_only != 0 { return 0 }
    if hlen <= d_len { return 0 }
    let dot_pos = h_off + hlen - d_len - 1
    if h_buf[dot_pos] != 46 { return 0 }
    return http_slice_eq(h_buf, h_off + hlen - d_len, d_len, arena, d_off, d_len)
}

fn http_cookie_is_valid_attr_domain(b: u8_buf, off: int, n: int) -> int {
    if n < 3 || n >= 500 { return 0 }
    mut has_dot = 0
    mut all_ip = 1
    mut i = 0
    while i < n {
        let c = b[off + i] & 255
        if c == 0 || c == 13 || c == 10 || c <= 32 || c == 59 { return 0 }
        if c == 46 {
            has_dot = 1
        } else if !((c >= 48 && c <= 57) || c == 58) {
            all_ip = 0
        }
        i += 1
    }
    if has_dot == 0 || all_ip != 0 { return 0 }
    if b[off + n - 1] == 46 { return 0 }
    return 1
}

fn http_cookie_default_path(raw_path: str, mut dst: u8_buf, off: int) -> int {
    let n = len(raw_path)
    if n <= 0 || off + n + 4 > len(dst) {
        dst[off] = 47
        return 1
    }
    let _w = u8_write_str(dst, off, raw_path)
    if dst[off] != 47 {
        dst[off] = 47
        return 1
    }
    let q = u8_find_byte(dst, off, off + n, 63)
    mut pend = off + n
    if q >= 0 { pend = q }
    mut last_sl = -1
    mut i = off
    while i < pend {
        if dst[i] == 47 { last_sl = i }
        i += 1
    }
    if last_sl <= off {
        dst[off] = 47
        return 1
    }
    return last_sl - off
}

fn http_cookie_compact_locked(mut st: HttpCookieState) -> int {
    let acap = len(st.arena)
    mut tmp = u8_buf(acap)
    mut wp = 0
    mut i = 0
    while i < st.cap {
        if st.used[i] != 0 {
            let dl = st.d_len[i]
            let pl = st.p_len[i]
            let nl = st.n_len[i]
            let vl = st.v_len[i]
            if wp + dl + pl + nl + vl <= acap {
                if dl > 0 { buf_copy(tmp, wp, st.arena, st.d_off[i], dl) }
                st.d_off[i] = wp
                wp += dl
                if pl > 0 { buf_copy(tmp, wp, st.arena, st.p_off[i], pl) }
                st.p_off[i] = wp
                wp += pl
                if nl > 0 { buf_copy(tmp, wp, st.arena, st.n_off[i], nl) }
                st.n_off[i] = wp
                wp += nl
                if vl > 0 { buf_copy(tmp, wp, st.arena, st.v_off[i], vl) }
                st.v_off[i] = wp
                wp += vl
            } else {
                st.used[i] = 0
            }
        }
        i += 1
    }
    if wp > 0 { buf_copy(st.arena, 0, tmp, 0, wp) }
    st.arena_pos = wp
    return wp
}

fn http_cookie_upsert_locked(
    mut st: HttpCookieState,
    src: u8_buf,
    meta: i64_buf
) -> int {
    // meta: [0]=d_off, [1]=d_len, [2]=p_off, [3]=p_len, [4]=n_off, [5]=n_len, [6]=v_off, [7]=v_len,
    //       [8]=host_only, [9]=secure, [10]=http_only, [11]=has_exp, [12]=exp_ms, [13]=do_delete, [14]=samesite
    let d_off = meta[0]
    let d_len = meta[1]
    let p_off = meta[2]
    let p_len = meta[3]
    let n_off = meta[4]
    let n_len = meta[5]
    let v_off = meta[6]
    let v_len = meta[7]
    if n_len <= 0 || d_len <= 0 || p_len <= 0 { return -1 }

    let now_ms = io_now_ms()
    mut match_slot = -1
    mut free_slot = -1
    mut i = 0
    while i < st.cap {
        if st.used[i] != 0 && st.has_exp[i] != 0 && now_ms >= st.exp_ms[i] {
            st.used[i] = 0
        }
        if st.used[i] != 0 {
            if http_slice_eq(st.arena, st.n_off[i], st.n_len[i], src, n_off, n_len) != 0 &&
               http_slice_eq(st.arena, st.d_off[i], st.d_len[i], src, d_off, d_len) != 0 &&
               http_slice_eq(st.arena, st.p_off[i], st.p_len[i], src, p_off, p_len) != 0 {
                match_slot = i
            }
        } else if free_slot < 0 {
            free_slot = i
        }
        i += 1
    }

    if meta[13] != 0 {
        if match_slot >= 0 { st.used[match_slot] = 0 }
        return 0
    }

    mut slot = match_slot
    if slot < 0 { slot = free_slot }
    if slot < 0 { slot = 0; st.used[0] = 0 }

    let need = d_len + p_len + n_len + v_len
    if st.arena_pos + need > len(st.arena) {
        if match_slot >= 0 { st.used[match_slot] = 0 }
        let _cp = http_cookie_compact_locked(st)
        if st.arena_pos + need > len(st.arena) { return http_err_cap() }
    }

    mut wp = st.arena_pos
    buf_copy(st.arena, wp, src, d_off, d_len)
    st.d_off[slot] = wp
    st.d_len[slot] = d_len
    wp += d_len

    buf_copy(st.arena, wp, src, p_off, p_len)
    st.p_off[slot] = wp
    st.p_len[slot] = p_len
    wp += p_len

    buf_copy(st.arena, wp, src, n_off, n_len)
    st.n_off[slot] = wp
    st.n_len[slot] = n_len
    wp += n_len

    if v_len > 0 { buf_copy(st.arena, wp, src, v_off, v_len) }
    st.v_off[slot] = wp
    st.v_len[slot] = v_len
    wp += v_len

    st.arena_pos = wp
    st.used[slot] = 1
    st.host_only[slot] = meta[8]
    st.secure[slot] = meta[9]
    st.http_only[slot] = meta[10]
    st.has_exp[slot] = meta[11]
    st.exp_ms[slot] = meta[12]
    st.samesite[slot] = meta[14]
    return 0
}

fn http_cookie_parse_int_signed(b: u8_buf, s: int, e: int, mut out_ok: i64_buf) -> int {
    out_ok[0] = 0
    if s >= e { return 0 }
    mut p = s
    mut neg = 0
    if b[p] == 45 {
        neg = 1
        p += 1
    } else if b[p] == 43 {
        p += 1
    }
    if p >= e { return 0 }
    mut acc = 0
    while p < e {
        let d = b[p] - 48
        if d < 0 || d > 9 { return 0 }
        acc = acc * 10 + d
        p += 1
    }
    out_ok[0] = 1
    if neg != 0 { return 0 - acc }
    return acc
}

fn http_cookie_parse_set_locked(
    mut st: HttpCookieState,
    src: u8_buf,
    voff: int,
    vlen: int,
    req_host: str,
    req_path: str,
    is_tls: int
) -> int {
    if vlen <= 0 { return 0 }
    let vend = voff + vlen
    mut semi = u8_find_byte(src, voff, vend, 59)
    if semi < 0 { semi = vend }

    let eq = u8_find_byte(src, voff, semi, 61)
    if eq < 0 { return 0 }

    mut tb = st.tb
    if http_trim_bounds(src, voff, eq, tb) <= 0 { return 0 }
    let n_s = tb[0]
    let n_l = tb[1] - tb[0]
    let _vl = http_trim_bounds(src, eq + 1, semi, tb)
    let v_s = tb[0]
    let v_l = tb[1] - tb[0]
    if http_has_ctl_buf(src, n_s, n_l) != 0 || http_has_ctl_buf(src, v_s, v_l) != 0 { return 0 }

    // Layout inside st.tmp_buf:
    // [0..512): normalized domain, [512..1024): req_host lowercase, [1024..2048): path, [2048..2560): attr scratch
    mut host_only = 1
    mut d_len = http_lower_write_str(req_host, st.tmp_buf, 0)
    let h_len = http_lower_write_str(req_host, st.tmp_buf, 512)
    mut p_len = http_cookie_default_path(req_path, st.tmp_buf, 1024)
    mut secure = 0
    mut http_only = 0
    mut has_max_age = 0
    mut max_age_del = 0
    mut max_age_exp_ms = 0
    mut has_expires = 0
    mut exp_date_del = 0
    mut exp_date_ms = 0
    mut samesite = 0
    let now_ms = io_now_ms()

    mut cur = semi + 1
    while cur < vend {
        mut nxt = u8_find_byte(src, cur, vend, 59)
        if nxt < 0 { nxt = vend }
        if http_trim_bounds(src, cur, nxt, tb) > 0 {
            let as_ = tb[0]
            let ae_ = tb[1]
            let aeq = u8_find_byte(src, as_, ae_, 61)
            if aeq < 0 {
                if http_ascii_eq_ci_buf(src, as_, ae_ - as_, st.hdr_buf, "secure") != 0 {
                    secure = 1
                } else if http_ascii_eq_ci_buf(src, as_, ae_ - as_, st.hdr_buf, "httponly") != 0 {
                    http_only = 1
                }
            } else {
                let _an = http_trim_bounds(src, as_, aeq, tb)
                let an_s = tb[0]
                let an_l = tb[1] - tb[0]
                let _av = http_trim_bounds(src, aeq + 1, ae_, tb)
                let av_s = tb[0]
                let av_e = tb[1]
                let av_l = av_e - av_s
                if http_ascii_eq_ci_buf(src, an_s, an_l, st.hdr_buf, "domain") != 0 {
                    mut ds = av_s
                    mut dl = av_l
                    if dl > 0 && src[ds] == 46 { ds += 1; dl -= 1 }
                    if http_cookie_is_valid_attr_domain(src, ds, dl) != 0 {
                        d_len = http_lower_bytes(src, ds, dl, st.tmp_buf, 0)
                        host_only = 0
                    } else {
                        return 0
                    }
                } else if http_ascii_eq_ci_buf(src, an_s, an_l, st.hdr_buf, "path") != 0 {
                    if av_l > 0 && av_l < 1000 && src[av_s] == 47 {
                        buf_copy(st.tmp_buf, 1024, src, av_s, av_l)
                        p_len = av_l
                    }
                } else if http_ascii_eq_ci_buf(src, an_s, an_l, st.hdr_buf, "max-age") != 0 {
                    let sec = http_cookie_parse_int_signed(src, av_s, av_e, tb)
                    if tb[0] != 0 {
                        has_max_age = 1
                        if sec <= 0 {
                            max_age_del = 1
                            max_age_exp_ms = 0
                        } else {
                            max_age_exp_ms = now_ms + sec * 1000
                        }
                    }
                } else if http_ascii_eq_ci_buf(src, an_s, an_l, st.hdr_buf, "expires") != 0 {
                    let dt = http_parse_date_ms(src, av_s, av_l)
                    if dt >= 0 {
                        has_expires = 1
                        if dt <= now_ms {
                            exp_date_del = 1
                            exp_date_ms = 0
                        } else {
                            exp_date_ms = dt
                        }
                    }
                } else if http_ascii_eq_ci_buf(src, an_s, an_l, st.hdr_buf, "samesite") != 0 {
                    if http_ascii_eq_ci_buf(src, av_s, av_l, st.hdr_buf, "strict") != 0 { samesite = 1 }
                    else if http_ascii_eq_ci_buf(src, av_s, av_l, st.hdr_buf, "lax") != 0 { samesite = 0 }
                    else if http_ascii_eq_ci_buf(src, av_s, av_l, st.hdr_buf, "none") != 0 { samesite = 2 }
                }
            }
        }
        cur = nxt + 1
    }

    // RFC 6265bis: SameSite=None requires Secure
    if samesite == 2 && secure == 0 { return 0 }

    // RFC 6265bis §4.1.3 Cookie Prefixes: __Secure- and __Host-
    if n_l >= 9 && u8_eq(src, n_s, 9, "__Secure-") != 0 {
        if secure == 0 || is_tls == 0 { return 0 }
    }
    if n_l >= 7 && u8_eq(src, n_s, 7, "__Host-") != 0 {
        if secure == 0 || is_tls == 0 || host_only == 0 || p_len != 1 || st.tmp_buf[1024] != 47 {
            return 0
        }
    }

    if host_only == 0 {
        if h_len <= 0 || http_cookie_domain_matches(st.tmp_buf, 512, h_len, st.tmp_buf, 0, d_len, 0) == 0 {
            return 0
        }
    }

    mut has_exp = 0
    mut exp_ms = 0
    mut do_del = 0
    if has_max_age != 0 {
        has_exp = 1
        exp_ms = max_age_exp_ms
        do_del = max_age_del
    } else if has_expires != 0 {
        has_exp = 1
        exp_ms = exp_date_ms
        do_del = exp_date_del
    }

    // Copy domain(0..d_len), path(1024..), name(src), val(src) into tmp_buf[2048..]
    mut pack = st.pack
    mut cp = 2048
    if cp + d_len + p_len + n_l + v_l > len(st.tmp_buf) { return http_err_cap() }
    buf_copy(st.tmp_buf, cp, st.tmp_buf, 0, d_len)
    pack[0] = cp
    pack[1] = d_len
    cp += d_len

    buf_copy(st.tmp_buf, cp, st.tmp_buf, 1024, p_len)
    pack[2] = cp
    pack[3] = p_len
    cp += p_len

    buf_copy(st.tmp_buf, cp, src, n_s, n_l)
    pack[4] = cp
    pack[5] = n_l
    cp += n_l

    if v_l > 0 { buf_copy(st.tmp_buf, cp, src, v_s, v_l) }
    pack[6] = cp
    pack[7] = v_l

    pack[8] = host_only
    pack[9] = secure
    pack[10] = http_only
    pack[11] = has_exp
    pack[12] = exp_ms
    pack[13] = do_del
    pack[14] = samesite
    return http_cookie_upsert_locked(st, st.tmp_buf, pack)
}

fn http_cookie_collect_resp_locked(mut st: HttpCookieState, mut ctx: HttpContext) -> int {
    let hcnt = ctx.ex.meta[4]
    mut rhost = ctx.host()
    mut rpath = ctx.path()
    mut is_tls = ctx.is_tls()
    // A cookie is scoped to the request that received it. If a redirect handler already
    // switched the context to the redirect target, use the identity it kept aside.
    let kept = ctx.meta[26]
    if kept < 0 { return 0 }
    if kept > 0 {
        rhost = str_from_u8(ctx.path_buf, 1536, ctx.meta[27])
        rpath = ""
        if ctx.meta[28] > 0 { rpath = str_from_u8(ctx.path_buf, 2048, ctx.meta[28]) }
        is_tls = kept - 1
    }
    mut i = 0
    while i < hcnt {
        if http_ascii_eq_ci_buf(ctx.ex.resp_buf, ctx.ex.hdr_noff[i], ctx.ex.hdr_nlen[i], st.hdr_buf, "set-cookie") != 0 {
            let _rc = http_cookie_parse_set_locked(st, ctx.ex.resp_buf, ctx.ex.hdr_voff[i], ctx.ex.hdr_vlen[i], rhost, rpath, is_tls)
        }
        i += 1
    }
    return 0
}

fn http_cookie_apply_req_locked(mut st: HttpCookieState, mut ctx: HttpContext) -> int {
    let rhost = ctx.host()
    let rpath = ctx.path()
    let is_tls = ctx.is_tls()
    let is_cross = ctx.meta[21]
    let hlen = http_lower_write_str(rhost, st.tmp_buf, 0)
    mut plen = len(rpath)
    if plen <= 0 || 1024 + plen > len(st.tmp_buf) {
        st.tmp_buf[1024] = 47
        plen = 1
    } else {
        let _w = u8_write_str(st.tmp_buf, 1024, rpath)
        let qp = u8_find_byte(st.tmp_buf, 1024, 1024 + plen, 63)
        if qp >= 0 { plen = qp - 1024 }
    }

    let now_ms = io_now_ms()
    mut mcnt = 0
    mut i = 0
    while i < st.cap {
        if st.used[i] != 0 && st.has_exp[i] != 0 && now_ms >= st.exp_ms[i] {
            st.used[i] = 0
        }
        if st.used[i] != 0 {
            let ss = st.samesite[i]
            let ss_ok = if is_cross == 0 || ss == 2 { 1 } else if ss == 0 && (ctx.method() == 1 || ctx.method() == 5) { 1 } else { 0 }
            if (st.secure[i] == 0 || is_tls != 0) && ss_ok != 0 {
                if http_cookie_domain_matches(st.tmp_buf, 0, hlen, st.arena, st.d_off[i], st.d_len[i], st.host_only[i]) != 0 {
                    // Check path against st.tmp_buf[1024..1024+plen]
                    let cpo = st.p_off[i]
                    let cpl = st.p_len[i]
                    mut pok = 0
                    if cpl <= plen && http_slice_eq(st.tmp_buf, 1024, cpl, st.arena, cpo, cpl) != 0 {
                        if plen == cpl || st.arena[cpo + cpl - 1] == 47 || st.tmp_buf[1024 + cpl] == 47 {
                            pok = 1
                        }
                    }
                    if pok != 0 {
                        st.match_idx[mcnt] = i
                        mcnt += 1
                    }
                }
            }
        }
        i += 1
    }
    if mcnt == 0 { return 0 }

    // Order longest path first
    mut a = 0
    while a < mcnt {
        mut best = a
        mut b = a + 1
        while b < mcnt {
            if st.p_len[st.match_idx[b]] > st.p_len[st.match_idx[best]] { best = b }
            b += 1
        }
        if best != a {
            let t = st.match_idx[a]
            st.match_idx[a] = st.match_idx[best]
            st.match_idx[best] = t
        }
        a += 1
    }

    mut wp = 0
    let hcap = len(st.hdr_buf)
    mut k = 0
    while k < mcnt {
        let idx = st.match_idx[k]
        let nl = st.n_len[idx]
        let vl = st.v_len[idx]
        let sep = if wp > 0 { 2 } else { 0 }
        if wp + sep + nl + 1 + vl <= hcap {
            if wp > 0 {
                st.hdr_buf[wp] = 59
                st.hdr_buf[wp + 1] = 32
                wp += 2
            }
            buf_copy(st.hdr_buf, wp, st.arena, st.n_off[idx], nl)
            wp += nl
            st.hdr_buf[wp] = 61
            wp += 1
            if vl > 0 {
                buf_copy(st.hdr_buf, wp, st.arena, st.v_off[idx], vl)
                wp += vl
            }
        }
        k += 1
    }
    if wp > 0 {
        let _sh = ctx.set_header_bytes("Cookie", "", st.hdr_buf, 0, wp)
    }
    return 0
}

fn http_cookie_set_manual_locked(
    mut st: HttpCookieState,
    dom: str,
    path: str,
    name: str,
    val: str,
    opts: i64_buf
) -> int {
    mut wp = 0
    let dl = http_lower_write_str(dom, st.tmp_buf, wp)
    let d_off = wp
    wp += dl

    mut pstr = path
    if len(pstr) == 0 { pstr = "/" }
    if http_has_ctl(dom) != 0 || http_has_ctl(pstr) != 0 || http_has_ctl(name) != 0 || http_has_ctl(val) != 0 {
        return http_err_proto()
    }
    let pl = len(pstr)
    let p_off = wp
    if wp + pl + len(name) + len(val) > len(st.tmp_buf) { return http_err_cap() }
    let _wp = u8_write_str(st.tmp_buf, p_off, pstr)
    wp += pl

    let nl = len(name)
    let n_off = wp
    if nl > 0 { let _wn = u8_write_str(st.tmp_buf, n_off, name) }
    wp += nl

    let vl = len(val)
    let v_off = wp
    if vl > 0 { let _wv = u8_write_str(st.tmp_buf, v_off, val) }
    wp += vl

    mut pack = i64_buf(16)
    pack[0] = d_off
    pack[1] = dl
    pack[2] = p_off
    pack[3] = pl
    pack[4] = n_off
    pack[5] = nl
    pack[6] = v_off
    pack[7] = vl
    pack[8] = opts[0]
    pack[9] = opts[1]
    pack[10] = opts[2]
    pack[11] = opts[3]
    pack[12] = opts[4]
    pack[13] = opts[5]
    pack[14] = 0
    return http_cookie_upsert_locked(st, st.tmp_buf, pack)
}

fn http_cookie_count_locked(mut st: HttpCookieState) -> int {
    let now_ms = io_now_ms()
    mut cnt = 0
    mut i = 0
    while i < st.cap {
        if st.used[i] != 0 {
            if st.has_exp[i] != 0 && now_ms >= st.exp_ms[i] {
                st.used[i] = 0
            } else {
                cnt += 1
            }
        }
        i += 1
    }
    return cnt
}

fn http_cookie_get_locked(
    mut st: HttpCookieState,
    dom: str,
    path: str,
    name: str,
    mut out_buf: u8_buf
) -> int {
    let dl = http_lower_write_str(dom, st.tmp_buf, 0)
    mut pstr = path
    if len(pstr) == 0 { pstr = "/" }
    if http_has_ctl(dom) != 0 || http_has_ctl(pstr) != 0 || http_has_ctl(name) != 0 {
        return http_err_proto()
    }
    let pl = len(pstr)
    let nl = len(name)
    if pl + nl + 64 > len(st.tmp_buf) { return -1 }
    let _wp = u8_write_str(st.tmp_buf, 512, pstr)
    if nl > 0 { let _wn = u8_write_str(st.tmp_buf, 1024, name) }
    let now_ms = io_now_ms()
    mut i = 0
    while i < st.cap {
        if st.used[i] != 0 && st.has_exp[i] != 0 && now_ms >= st.exp_ms[i] {
            st.used[i] = 0
        }
        if st.used[i] != 0 {
            if http_slice_eq(st.arena, st.n_off[i], st.n_len[i], st.tmp_buf, 1024, nl) != 0 &&
               http_slice_eq(st.arena, st.d_off[i], st.d_len[i], st.tmp_buf, 0, dl) != 0 &&
               http_slice_eq(st.arena, st.p_off[i], st.p_len[i], st.tmp_buf, 512, pl) != 0 {
                let vl = st.v_len[i]
                if vl > 0 && vl <= len(out_buf) {
                    buf_copy(out_buf, 0, st.arena, st.v_off[i], vl)
                    return vl
                }
                return 0
            }
        }
        i += 1
    }
    return -1
}

fn http_cookie_clear_locked(mut st: HttpCookieState) -> int {
    mut i = 0
    while i < st.cap {
        st.used[i] = 0
        i += 1
    }
    st.arena_pos = 0
    return 0
}

pub fn http_cookie_set_opts(
    jar: HttpCookieJar,
    domain: str,
    path: str,
    name: str,
    value: str,
    max_age_sec: int,
    secure: int,
    http_only: int
) -> int {
    mut opts = i64_buf(8)
    opts[0] = 1
    if secure != 0 { opts[1] = 1 } else { opts[1] = 0 }
    if http_only != 0 { opts[2] = 1 } else { opts[2] = 0 }
    if max_age_sec > 0 {
        opts[3] = 1
        opts[4] = io_now_ms() + max_age_sec * 1000
        opts[5] = 0
    } else if max_age_sec == 0 {
        opts[3] = 1
        opts[4] = 0
        opts[5] = 1
    } else {
        opts[3] = 0
        opts[4] = 0
        opts[5] = 0
    }
    return jar.st.lock(st => http_cookie_set_manual_locked(st, domain, path, name, value, opts))
}

pub fn http_cookie_set(jar: HttpCookieJar, domain: str, path: str, name: str, value: str) -> int {
    return http_cookie_set_opts(jar, domain, path, name, value, -1, 0, 0)
}

pub fn http_cookie_count(jar: HttpCookieJar) -> int {
    return jar.st.lock(st => http_cookie_count_locked(st))
}

pub fn http_cookie_get(jar: HttpCookieJar, domain: str, path: str, name: str) -> str {
    mut out_buf = u8_buf(4096)
    let vl = jar.st.lock(st => http_cookie_get_locked(st, domain, path, name, out_buf))
    if vl <= 0 { return "" }
    return str_from_u8(out_buf, 0, vl)
}

pub fn http_cookie_clear(jar: HttpCookieJar) -> int {
    return jar.st.lock(st => http_cookie_clear_locked(st))
}

impl HttpCookieJar {
    pub fn set(self, domain: str, path: str, name: str, value: str) -> int {
        return http_cookie_set(self, domain, path, name, value)
    }
    pub fn set_opts(self, domain: str, path: str, name: str, value: str, max_age_sec: int, secure: int, http_only: int) -> int {
        return http_cookie_set_opts(self, domain, path, name, value, max_age_sec, secure, http_only)
    }
    pub fn count(self) -> int { return http_cookie_count(self) }
    pub fn get(self, domain: str, path: str, name: str) -> str { return http_cookie_get(self, domain, path, name) }
    pub fn clear(self) -> int { return http_cookie_clear(self) }
}

struct HttpCookieHandler {
    jar: HttpCookieJar
}

pub fn http_cookie_handler(jar: HttpCookieJar) -> HttpCookieHandler {
    return HttpCookieHandler { jar: http_cookie_jar_ref(jar) }
}

impl HttpHandler for HttpCookieHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        let _rc = self.jar.st.lock(st => http_cookie_apply_req_locked(st, ctx))
        return 0
    }

    fn on_response(mut self, mut ctx: HttpContext) -> int {
        if ctx.is_short_circuit() == 0 && ctx.err() == 0 {
            let _rc = self.jar.st.lock(st => http_cookie_collect_resp_locked(st, ctx))
        }
        return 0
    }
}

// --- Automatic Redirects (RFC 9110) ---

fn http_strip_sensitive_hdrs(mut ex: HttpExchange) -> int {
    let n = ex.meta[5]
    if n <= 0 { return 0 }
    mut src = ex.custom_hdrs
    mut dst = u8_buf(n + 4)
    mut scratch = u8_buf(64)
    mut wp = 0
    mut p = 0
    while p < n {
        mut nl = http_find_crlf(src, p, n)
        mut nxt = n
        if nl >= 0 { nxt = nl + 2 } else { nl = n }
        let col = u8_find_byte(src, p, nl, 58)
        mut drop = 0
        if col > p {
            let nlen = col - p
            if http_ascii_eq_ci_buf(src, p, nlen, scratch, "authorization") != 0 ||
               http_ascii_eq_ci_buf(src, p, nlen, scratch, "proxy-authorization") != 0 ||
               http_ascii_eq_ci_buf(src, p, nlen, scratch, "cookie") != 0 {
                drop = 1
            }
        }
        if drop == 0 && nxt > p {
            buf_copy(dst, wp, src, p, nxt - p)
            wp += nxt - p
        }
        p = nxt
    }
    if wp > 0 { buf_copy(src, 0, dst, 0, wp) }
    ex.meta[5] = wp
    return 0
}

fn http_parse_redirect_target(
    loc: str,
    cur_host: str,
    cur_port: int,
    cur_tls: int,
    mut path_buf: u8_buf,
    mut out_meta: i64_buf
) -> int {
    let n = len(loc)
    if n <= 0 || http_has_ctl(loc) != 0 { return -1 }
    mut buf = u8_buf(n + 16)
    let _w = u8_write_str(buf, 0, loc)
    if buf[0] == 47 {
        if n > 1024 { return -1 }
        buf_copy(path_buf, 0, buf, 0, n)
        out_meta[0] = n
        return 0
    }

    mut off = -1
    mut t_tls = cur_tls
    mut def_port = cur_port
    if n >= 7 && u8_eq(buf, 0, 7, "http://") != 0 {
        off = 7; t_tls = 0; def_port = 80
    } else if n >= 8 && u8_eq(buf, 0, 8, "https://") != 0 {
        off = 8; t_tls = 1; def_port = 443
    }
    // A request made over TLS is never moved to cleartext by a redirect.
    if cur_tls != 0 && t_tls == 0 { return -1 }
    if off >= 0 {
        mut sl = u8_find_byte(buf, off, n, 47)
        if sl < 0 { sl = n }
        let col = u8_find_byte(buf, off, sl, 58)
        mut ah_end = sl
        mut t_port = def_port
        if col >= 0 && col < sl {
            ah_end = col
            let parsed_p = http_parse_uint(buf, col + 1, sl - (col + 1))
            if parsed_p > 0 { t_port = parsed_p }
        }
        let lh_len = ah_end - off
        if lh_len <= 0 || lh_len > 500 { return -1 }
        mut tmp = u8_buf(len(cur_host) + 8)
        let ch_len = http_lower_write_str(cur_host, tmp, 0)
        mut loc_h = u8_buf(lh_len + 8)
        let _ll = http_lower_bytes(buf, off, lh_len, loc_h, 0)

        mut plen = 1
        if sl >= n {
            path_buf[0] = 47
        } else {
            plen = n - sl
            if plen > 1024 { return -1 }
            buf_copy(path_buf, 0, buf, sl, plen)
        }
        out_meta[0] = plen

        if t_tls == cur_tls && t_port == cur_port && http_slice_eq(tmp, 0, ch_len, loc_h, 0, lh_len) != 0 {
            return 0
        }
        buf_copy(path_buf, 1024, loc_h, 0, lh_len)
        out_meta[1] = lh_len
        out_meta[2] = t_port
        out_meta[3] = t_tls
        return 1
    }

    if n + 1 > 1024 { return -1 }
    path_buf[0] = 47
    buf_copy(path_buf, 1, buf, 0, n)
    out_meta[0] = n + 1
    return 0
}

struct HttpRedirectHandler {
    max_redirects: int
}

pub fn http_redirect_handler(max_redirects: int) -> HttpRedirectHandler {
    mut m = max_redirects
    if m <= 0 { m = 10 }
    return HttpRedirectHandler { max_redirects: m }
}

impl HttpHandler for HttpRedirectHandler {
    fn on_response(mut self, mut ctx: HttpContext) -> int {
        if ctx.err() != 0 || ctx.is_short_circuit() != 0 { return 0 }
        let st = ctx.status()
        if st != 301 && st != 302 && st != 303 && st != 307 && st != 308 { return 0 }
        let loc = ctx.header("location")
        if len(loc) == 0 { return 0 }

        if ctx.redirect_count() >= self.max_redirects {
            let _e = ctx.set_err(http_err_too_many_redirects())
            ctx.meta[5] = 0
            return 0
        }

        mut rm = i64_buf(8)
        let sent_host = ctx.host()
        let sent_path = ctx.path()
        let sent_tls = ctx.is_tls()
        let kind = http_parse_redirect_target(loc, sent_host, ctx.port(), sent_tls, ctx.path_buf, rm)
        if kind < 0 { return 0 }
        // The context now describes the redirect target. Handlers that run after this one
        // still process the response of the request that was sent, so keep its identity.
        if ctx.meta[26] == 0 {
            let shl = len(sent_host)
            let spl = len(sent_path)
            if shl > 0 && shl <= 512 && spl <= 1024 && len(ctx.path_buf) >= 3072 {
                let _wh = u8_write_str(ctx.path_buf, 1536, sent_host)
                if spl > 0 { let _wp = u8_write_str(ctx.path_buf, 2048, sent_path) }
                ctx.meta[27] = shl
                ctx.meta[28] = spl
                ctx.meta[26] = 1 + sent_tls
            } else {
                ctx.meta[26] = -1
            }
        }

        if st == 301 || st == 302 || st == 303 {
            let m = ctx.method()
            if m != 1 && m != 5 {
                let _sm = ctx.set_method(1)
                let _cb = ctx.clear_body()
            }
        }
        ctx.meta[10] = 1
        ctx.meta[11] = rm[0]
        if kind == 1 {
            let _ss = http_strip_sensitive_hdrs(ctx.ex)
            ctx.meta[21] = 1
            ctx.meta[24] = rm[1]
            ctx.meta[23] = rm[2]
            ctx.meta[22] = rm[3]
        }
        let _ir = ctx.inc_redirect_count()
        let _mx = ctx.set_max_retries(ctx.attempt() + self.max_redirects)
        let _rt = ctx.retry(0)
        return 0
    }
}

