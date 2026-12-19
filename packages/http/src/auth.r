struct HttpBasicAuthHandler {
    auth_header: str
}

pub fn http_basic_auth_handler(user: str, pass: str) -> HttpBasicAuthHandler {
    let ul = len(user)
    let pl = len(pass)
    mut raw = u8_buf(ul + 1 + pl + 4)
    mut wp = 0
    if ul > 0 { wp += u8_write_str(raw, wp, user) }
    raw[wp] = 58
    wp += 1
    if pl > 0 { wp += u8_write_str(raw, wp, pass) }
    mut dst = u8_buf(((wp + 2) / 3) * 4 + 12)
    let p0 = u8_write_str(dst, 0, "Basic ")
    let bl = http_base64_encode_into(raw, 0, wp, dst, p0)
    buf_fill(raw, 0)
    return HttpBasicAuthHandler { auth_header: str_from_u8(dst, 0, p0 + bl) }
}

impl HttpHandler for HttpBasicAuthHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        if ctx.meta[21] != 0 { return 0 }
        let _h = ctx.set_header("Authorization", self.auth_header)
        return 0
    }
}

// --- RFC 7616 HTTP Digest Authentication (SHA-256, MD5, -sess, qop=auth, qop=auth-int, rspauth) ---

struct HttpDigestState {
    realm: u8_buf,
    nonce: u8_buf,
    opaque: u8_buf,
    cnonce: u8_buf,
    scratch: u8_buf,
    meta: i64_buf, // [0]=valid,[1]=realm_l,[2]=nonce_l,[3]=opaque_l,[4]=alg,[5]=qop(0=none,1=auth,2=auth-int),[6]=nc,[7]=cnonce_l,[8]=prefer_auth_int
    tb: i64_buf,
    out_buf: u8_buf,
    rsp_buf: u8_buf,
    next_buf: u8_buf,
    hex_buf: u8_buf,
    nc_buf: u8_buf
}

struct HttpDigestAuthHandler {
    user: str,
    pass: str,
    state: Mutex<HttpDigestState>
}

fn http_digest_auth_handler_mode(user: str, pass: str, prefer_int: int) -> HttpDigestAuthHandler {
    mut m = i64_buf(16)
    m[8] = prefer_int
    mut hb = u8_buf(20)
    let _wh = u8_write_str(hb, 0, "0123456789abcdef")
    return HttpDigestAuthHandler {
        user: user,
        pass: pass,
        state: mutex(HttpDigestState {
            realm: u8_buf(256),
            nonce: u8_buf(256),
            opaque: u8_buf(256),
            cnonce: u8_buf(64),
            scratch: u8_buf(512),
            meta: m,
            tb: i64_buf(4),
            out_buf: u8_buf(1536),
            rsp_buf: u8_buf(128),
            next_buf: u8_buf(256),
            hex_buf: hb,
            nc_buf: u8_buf(12)
        })
    }
}

pub fn http_digest_auth_handler(user: str, pass: str) -> HttpDigestAuthHandler {
    return http_digest_auth_handler_mode(user, pass, 0)
}

pub fn http_digest_auth_int_handler(user: str, pass: str) -> HttpDigestAuthHandler {
    return http_digest_auth_handler_mode(user, pass, 1)
}

fn http_digest_hash(alg: int, s: str) -> str {
    if alg == 1 || alg == 3 { return http_sha256_str(s) }
    return http_md5_str(s)
}

fn http_digest_hash_bytes(alg: int, src: u8_buf, off: int, n: int) -> str {
    if n <= 0 { return http_digest_hash(alg, "") }
    if alg == 1 || alg == 3 { return http_sha256_hex(src, off, n) }
    return http_md5_hex(src, off, n)
}

fn http_digest_method_name(m: int) -> str {
    if m == 1 { return "GET" }
    if m == 2 { return "POST" }
    if m == 3 { return "PUT" }
    if m == 4 { return "DELETE" }
    if m == 5 { return "HEAD" }
    if m == 6 { return "PATCH" }
    if m == 7 { return "OPTIONS" }
    if m == 8 { return "TRACE" }
    return "GET"
}

fn http_digest_parse_qop_mask(src: u8_buf, vs: int, ve: int, mut scratch: u8_buf, mut tb: i64_buf) -> int {
    mut mask = 0
    mut p = vs
    while p < ve {
        mut com = u8_find_byte(src, p, ve, 44)
        if com < 0 { com = ve }
        let tl = http_trim_bounds(src, p, com, tb)
        if tl == 4 && http_ascii_eq_ci_buf(src, tb[0], 4, scratch, "auth") != 0 {
            if (mask & 1) == 0 { mask += 1 }
        } else if tl == 8 && http_ascii_eq_ci_buf(src, tb[0], 8, scratch, "auth-int") != 0 {
            if (mask & 2) == 0 { mask += 2 }
        }
        p = com + 1
    }
    return mask
}

fn http_digest_parse_challenge_locked(mut st: HttpDigestState, resp_buf: u8_buf, voff: int, vlen: int) -> int {
    if vlen < 7 { return 0 }
    if http_ascii_eq_ci_buf(resp_buf, voff, 6, st.scratch, "digest") == 0 { return 0 }
    if resp_buf[voff + 6] != 32 && resp_buf[voff + 6] != 9 { return 0 }

    st.meta[1] = 0
    st.meta[2] = 0
    st.meta[3] = 0
    st.meta[4] = 0
    st.meta[5] = 0
    st.meta[6] = 0

    let vend = voff + vlen
    mut p = voff + 7
    mut tb = st.tb
    mut qop_mask = 0
    while p < vend {
        while p < vend && (resp_buf[p] == 32 || resp_buf[p] == 9 || resp_buf[p] == 44) { p += 1 }
        if p >= vend { break }
        let ks = p
        while p < vend && resp_buf[p] != 61 && resp_buf[p] != 44 { p += 1 }
        if p >= vend || resp_buf[p] != 61 { p += 1; continue }
        let _kt = http_trim_bounds(resp_buf, ks, p, tb)
        let k_s = tb[0]
        let k_l = tb[1] - tb[0]
        p += 1
        while p < vend && (resp_buf[p] == 32 || resp_buf[p] == 9) { p += 1 }
        mut vs = p
        mut ve = p
        if p < vend && resp_buf[p] == 34 {
            vs = p + 1
            let qc = u8_find_byte(resp_buf, vs, vend, 34)
            if qc >= 0 { ve = qc; p = qc + 1 }
            else { ve = vend; p = vend }
        } else {
            while p < vend && resp_buf[p] != 44 && resp_buf[p] != 32 && resp_buf[p] != 9 { p += 1 }
            ve = p
        }
        let vl = ve - vs
        if http_ascii_eq_ci_buf(resp_buf, k_s, k_l, st.scratch, "realm") != 0 {
            mut cpy = vl
            if cpy > 256 { cpy = 256 }
            if cpy > 0 { buf_copy(st.realm, 0, resp_buf, vs, cpy) }
            st.meta[1] = cpy
        } else if http_ascii_eq_ci_buf(resp_buf, k_s, k_l, st.scratch, "nonce") != 0 {
            mut cpy = vl
            if cpy > 256 { cpy = 256 }
            if cpy > 0 { buf_copy(st.nonce, 0, resp_buf, vs, cpy) }
            st.meta[2] = cpy
        } else if http_ascii_eq_ci_buf(resp_buf, k_s, k_l, st.scratch, "opaque") != 0 {
            mut cpy = vl
            if cpy > 256 { cpy = 256 }
            if cpy > 0 { buf_copy(st.opaque, 0, resp_buf, vs, cpy) }
            st.meta[3] = cpy
        } else if http_ascii_eq_ci_buf(resp_buf, k_s, k_l, st.scratch, "algorithm") != 0 {
            if http_ascii_eq_ci_buf(resp_buf, vs, vl, st.scratch, "sha-256") != 0 { st.meta[4] = 1 }
            else if http_ascii_eq_ci_buf(resp_buf, vs, vl, st.scratch, "md5-sess") != 0 { st.meta[4] = 2 }
            else if http_ascii_eq_ci_buf(resp_buf, vs, vl, st.scratch, "sha-256-sess") != 0 { st.meta[4] = 3 }
            else { st.meta[4] = 0 }
        } else if http_ascii_eq_ci_buf(resp_buf, k_s, k_l, st.scratch, "qop") != 0 {
            qop_mask = http_digest_parse_qop_mask(resp_buf, vs, ve, st.scratch, st.tb)
        }
    }

    if (qop_mask & 2) != 0 && (st.meta[8] != 0 || (qop_mask & 1) == 0) {
        st.meta[5] = 2
    } else if (qop_mask & 1) != 0 {
        st.meta[5] = 1
    } else {
        st.meta[5] = 0
    }

    if st.meta[2] <= 0 { return 0 }
    if http_has_ctl_buf(st.realm, 0, st.meta[1]) != 0 || http_has_ctl_buf(st.nonce, 0, st.meta[2]) != 0 || http_has_ctl_buf(st.opaque, 0, st.meta[3]) != 0 {
        return 0
    }
    let hex = st.hex_buf
    mut rng_ok = 0
    region {
        mut rb = u8_buf(16)
        if io_random(rb, 0, 16) == 0 {
            mut ri = 0
            while ri < 16 {
                let bv = rb[ri] & 255
                st.cnonce[ri * 2] = hex[(bv >> 4) & 15]
                st.cnonce[ri * 2 + 1] = hex[bv & 15]
                ri += 1
            }
            rng_ok = 1
        }
        buf_fill(rb, 0)
    }
    if rng_ok == 0 { return 0 }
    st.meta[7] = 32
    st.meta[0] = 1
    return 1
}

fn http_digest_write_quoted(mut dst: u8_buf, off: int, k: str, val: str) -> int {
    mut p = off + u8_write_str(dst, off, k)
    dst[p] = 61; dst[p + 1] = 34; p += 2
    if len(val) > 0 { p += u8_write_str(dst, p, val) }
    dst[p] = 34; p += 1
    return p - off
}

fn http_digest_format_nc(nc: int, hex: u8_buf, mut nc_buf: u8_buf) -> str {
    mut ni = 0
    while ni < 8 {
        nc_buf[ni] = hex[(nc >> ((7 - ni) * 4)) & 15]
        ni += 1
    }
    return str_from_u8(nc_buf, 0, 8)
}

fn http_digest_apply_locked(mut st: HttpDigestState, user: str, pass: str, mut ctx: HttpContext) -> int {
    if st.meta[0] == 0 { return 0 }
    let nc = st.meta[6] + 1
    st.meta[6] = nc
    let realm = str_from_u8(st.realm, 0, st.meta[1])
    let nonce = str_from_u8(st.nonce, 0, st.meta[2])
    mut cnonce = ""
    if st.meta[7] > 0 { cnonce = str_from_u8(st.cnonce, 0, st.meta[7]) }
    let alg = st.meta[4]
    let qop_mode = st.meta[5]

    mut uri = ctx.path()
    if len(uri) == 0 { uri = "/" }
    let mstr = http_digest_method_name(ctx.method())

    let a1_h = http_digest_hash(alg, user + ":" + realm + ":" + pass)
    mut ha1 = a1_h
    if alg == 2 || alg == 3 {
        ha1 = http_digest_hash(alg, a1_h + ":" + nonce + ":" + cnonce)
    }

    mut ha2 = ""
    if qop_mode == 2 {
        let h_body = http_digest_hash_bytes(alg, ctx.ex.req_buf, 0, ctx.req_body_len())
        ha2 = http_digest_hash(alg, mstr + ":" + uri + ":" + h_body)
    } else {
        ha2 = http_digest_hash(alg, mstr + ":" + uri)
    }

    let nc_str = http_digest_format_nc(nc, st.hex_buf, st.nc_buf)

    mut resp = ""
    if qop_mode == 2 {
        resp = http_digest_hash(alg, ha1 + ":" + nonce + ":" + nc_str + ":" + cnonce + ":auth-int:" + ha2)
    } else if qop_mode == 1 {
        resp = http_digest_hash(alg, ha1 + ":" + nonce + ":" + nc_str + ":" + cnonce + ":auth:" + ha2)
    } else {
        resp = http_digest_hash(alg, ha1 + ":" + nonce + ":" + ha2)
    }

    mut out = st.out_buf
    mut p = u8_write_str(out, 0, "Digest ")
    p += http_digest_write_quoted(out, p, "username", user)
    p += u8_write_str(out, p, ", ")
    p += http_digest_write_quoted(out, p, "realm", realm)
    p += u8_write_str(out, p, ", ")
    p += http_digest_write_quoted(out, p, "nonce", nonce)
    p += u8_write_str(out, p, ", ")
    p += http_digest_write_quoted(out, p, "uri", uri)
    p += u8_write_str(out, p, ", algorithm=")
    if alg == 1 { p += u8_write_str(out, p, "SHA-256") }
    else if alg == 2 { p += u8_write_str(out, p, "MD5-sess") }
    else if alg == 3 { p += u8_write_str(out, p, "SHA-256-sess") }
    else { p += u8_write_str(out, p, "MD5") }
    if qop_mode == 2 {
        p += u8_write_str(out, p, ", qop=auth-int, nc=")
        p += u8_write_str(out, p, nc_str)
        p += u8_write_str(out, p, ", ")
        p += http_digest_write_quoted(out, p, "cnonce", cnonce)
    } else if qop_mode == 1 {
        p += u8_write_str(out, p, ", qop=auth, nc=")
        p += u8_write_str(out, p, nc_str)
        p += u8_write_str(out, p, ", ")
        p += http_digest_write_quoted(out, p, "cnonce", cnonce)
    }
    p += u8_write_str(out, p, ", ")
    p += http_digest_write_quoted(out, p, "response", resp)
    if st.meta[3] > 0 {
        let opq = str_from_u8(st.opaque, 0, st.meta[3])
        p += u8_write_str(out, p, ", ")
        p += http_digest_write_quoted(out, p, "opaque", opq)
    }
    return ctx.set_header_bytes("Authorization", "", out, 0, p)
}

fn http_digest_verify_auth_info_locked(
    mut st: HttpDigestState,
    user: str,
    pass: str,
    mut ctx: HttpContext,
    hdr_idx: int
) -> int {
    let voff = ctx.ex.hdr_voff[hdr_idx]
    let vend = voff + ctx.ex.hdr_vlen[hdr_idx]
    mut rspauth_b = st.rsp_buf
    mut rspauth_l = 0
    mut next_b = st.next_buf
    mut next_l = 0
    mut qop_ovr = st.meta[5]
    mut tb = st.tb

    mut p = voff
    while p < vend {
        while p < vend && (ctx.ex.resp_buf[p] == 32 || ctx.ex.resp_buf[p] == 9 || ctx.ex.resp_buf[p] == 44) { p += 1 }
        if p >= vend { break }
        let ks = p
        while p < vend && ctx.ex.resp_buf[p] != 61 && ctx.ex.resp_buf[p] != 44 { p += 1 }
        if p >= vend || ctx.ex.resp_buf[p] != 61 { p += 1; continue }
        let _kt = http_trim_bounds(ctx.ex.resp_buf, ks, p, tb)
        let k_s = tb[0]
        let k_l = tb[1] - tb[0]
        p += 1
        while p < vend && (ctx.ex.resp_buf[p] == 32 || ctx.ex.resp_buf[p] == 9) { p += 1 }
        mut vs = p
        mut ve = p
        if p < vend && ctx.ex.resp_buf[p] == 34 {
            vs = p + 1
            let qc = u8_find_byte(ctx.ex.resp_buf, vs, vend, 34)
            if qc >= 0 { ve = qc; p = qc + 1 }
            else { ve = vend; p = vend }
        } else {
            while p < vend && ctx.ex.resp_buf[p] != 44 && ctx.ex.resp_buf[p] != 32 && ctx.ex.resp_buf[p] != 9 { p += 1 }
            ve = p
        }
        let vl = ve - vs
        if http_ascii_eq_ci_buf(ctx.ex.resp_buf, k_s, k_l, st.scratch, "rspauth") != 0 {
            mut cpy = vl
            if cpy > 128 { cpy = 128 }
            if cpy > 0 { buf_copy(rspauth_b, 0, ctx.ex.resp_buf, vs, cpy) }
            rspauth_l = cpy
        } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, k_s, k_l, st.scratch, "nextnonce") != 0 {
            mut cpy = vl
            if cpy > 256 { cpy = 256 }
            if cpy > 0 { buf_copy(next_b, 0, ctx.ex.resp_buf, vs, cpy) }
            next_l = cpy
        } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, k_s, k_l, st.scratch, "qop") != 0 {
            if http_ascii_eq_ci_buf(ctx.ex.resp_buf, vs, vl, st.scratch, "auth-int") != 0 { qop_ovr = 2 }
            else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, vs, vl, st.scratch, "auth") != 0 { qop_ovr = 1 }
        }
    }

    if rspauth_l > 0 && st.meta[0] != 0 {
        let alg = st.meta[4]
        let realm = str_from_u8(st.realm, 0, st.meta[1])
        let nonce = str_from_u8(st.nonce, 0, st.meta[2])
        mut cnonce = ""
        if st.meta[7] > 0 { cnonce = str_from_u8(st.cnonce, 0, st.meta[7]) }
        let nc_str = http_digest_format_nc(st.meta[6], st.hex_buf, st.nc_buf)
        mut uri = ctx.path()
        if len(uri) == 0 { uri = "/" }

        let a1_h = http_digest_hash(alg, user + ":" + realm + ":" + pass)
        mut ha1 = a1_h
        if alg == 2 || alg == 3 {
            ha1 = http_digest_hash(alg, a1_h + ":" + nonce + ":" + cnonce)
        }
        mut ha2 = ""
        mut qstr = "auth"
        if qop_ovr == 2 {
            let h_rbody = http_digest_hash_bytes(alg, ctx.ex.resp_buf, ctx.body_off(), ctx.body_len())
            ha2 = http_digest_hash(alg, ":" + uri + ":" + h_rbody)
            qstr = "auth-int"
        } else {
            ha2 = http_digest_hash(alg, ":" + uri)
        }
        let exp_rsp = http_digest_hash(alg, ha1 + ":" + nonce + ":" + nc_str + ":" + cnonce + ":" + qstr + ":" + ha2)
        let got_rsp = str_from_u8(rspauth_b, 0, rspauth_l)
        if ct_eq_str(exp_rsp, got_rsp) == 0 {
            return -1
        }
    }

    if next_l > 0 {
        buf_copy(st.nonce, 0, next_b, 0, next_l)
        st.meta[2] = next_l
        st.meta[6] = 0
    }
    return 0
}

fn http_digest_on_resp_locked(mut st: HttpDigestState, user: str, pass: str, mut ctx: HttpContext) -> int {
    let status = ctx.status()
    let hcnt = ctx.ex.meta[4]
    mut i = 0
    if status == 401 && ctx.attempt() == 0 {
        while i < hcnt {
            if http_ascii_eq_ci_buf(ctx.ex.resp_buf, ctx.ex.hdr_noff[i], ctx.ex.hdr_nlen[i], st.scratch, "www-authenticate") != 0 {
                if http_digest_parse_challenge_locked(st, ctx.ex.resp_buf, ctx.ex.hdr_voff[i], ctx.ex.hdr_vlen[i]) != 0 {
                    return 1
                }
            }
            i += 1
        }
    } else if status >= 200 && status < 300 {
        while i < hcnt {
            if http_ascii_eq_ci_buf(ctx.ex.resp_buf, ctx.ex.hdr_noff[i], ctx.ex.hdr_nlen[i], st.scratch, "authentication-info") != 0 {
                if http_digest_verify_auth_info_locked(st, user, pass, ctx, i) != 0 {
                    return -1
                }
            }
            i += 1
        }
    }
    return 0
}

impl HttpHandler for HttpDigestAuthHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        if ctx.meta[21] != 0 { return 0 }
        let u = self.user
        let p = self.pass
        let _r = self.state.lock(st => http_digest_apply_locked(st, u, p, ctx))
        return 0
    }

    fn on_response(mut self, mut ctx: HttpContext) -> int {
        if ctx.meta[21] != 0 || ctx.err() != 0 || ctx.is_short_circuit() != 0 { return 0 }
        let u = self.user
        let p = self.pass
        let rc = self.state.lock(st => http_digest_on_resp_locked(st, u, p, ctx))
        if rc == 1 {
            let _rt = ctx.retry(0)
        } else if rc < 0 {
            let _e = ctx.set_err(http_err_proto())
        }
        return 0
    }
}

