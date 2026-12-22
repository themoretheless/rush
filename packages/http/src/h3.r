// ---------------------------------------------------------------------------
// 18. `Http3Conn` — RFC 9114 HTTP/3 + QPACK RFC 9204 + OpenSSL 3.5 QUIC (RFC 9000)
// ---------------------------------------------------------------------------

pub fn http_proto_h1() -> int { return 1 }
pub fn http_proto_h2() -> int { return 2 }
pub fn http_proto_h3() -> int { return 3 }

// RFC 9000 §16 QUIC variable-length integer codec
pub fn h3_varint_len(v: int) -> int {
    if v < 64 { return 1 }
    if v < 16384 { return 2 }
    if v < 1073741824 { return 4 }
    return 8
}

pub fn h3_write_varint(mut buf: u8_buf, off: int, v: int) -> int {
    if v < 64 {
        buf[off] = v & 63
        return off + 1
    }
    if v < 16384 {
        buf[off] = ((v >> 8) & 63) + 64
        buf[off + 1] = v & 255
        return off + 2
    }
    if v < 1073741824 {
        buf[off] = ((v >> 24) & 63) + 128
        buf[off + 1] = (v >> 16) & 255
        buf[off + 2] = (v >> 8) & 255
        buf[off + 3] = v & 255
        return off + 4
    }
    buf[off] = ((v >> 56) & 63) + 192
    buf[off + 1] = (v >> 48) & 255
    buf[off + 2] = (v >> 40) & 255
    buf[off + 3] = (v >> 32) & 255
    buf[off + 4] = (v >> 24) & 255
    buf[off + 5] = (v >> 16) & 255
    buf[off + 6] = (v >> 8) & 255
    buf[off + 7] = v & 255
    return off + 8
}

pub fn h3_read_varint(buf: u8_buf, off: int, end: int, mut out: i64_buf) -> int {
    if off >= end { return -1 }
    let first = buf[off] & 255
    let tag = (first >> 6) & 3
    let nbytes = 1 << tag
    if off + nbytes > end { return -1 }
    mut v = first & 63
    mut i = 1
    while i < nbytes {
        v = (v << 8) + (buf[off + i] & 255)
        i += 1
    }
    out[0] = v
    return off + nbytes
}

// RFC 9204 Appendix A QPACK Static Table (indices 0..98)
fn h3_qpack_static_name(idx: int) -> str {
    if idx == 0 { return ":authority" }
    if idx == 1 { return ":path" }
    if idx == 2 { return "age" }
    if idx == 3 { return "content-disposition" }
    if idx == 4 { return "content-length" }
    if idx == 5 { return "cookie" }
    if idx == 6 { return "date" }
    if idx == 7 { return "etag" }
    if idx == 8 { return "if-modified-since" }
    if idx == 9 { return "if-none-match" }
    if idx == 10 { return "last-modified" }
    if idx == 11 { return "link" }
    if idx == 12 { return "location" }
    if idx == 13 { return "referer" }
    if idx == 14 { return "set-cookie" }
    if idx >= 15 && idx <= 21 { return ":method" }
    if idx == 22 || idx == 23 { return ":scheme" }
    if idx >= 24 && idx <= 28 { return ":status" }
    if idx == 29 || idx == 30 { return "accept" }
    if idx == 31 { return "accept-encoding" }
    if idx == 32 { return "accept-ranges" }
    if idx == 33 || idx == 34 || idx == 75 { return "access-control-allow-headers" }
    if idx == 35 { return "access-control-allow-origin" }
    if idx >= 36 && idx <= 41 { return "cache-control" }
    if idx == 42 || idx == 43 { return "content-encoding" }
    if idx >= 44 && idx <= 54 { return "content-type" }
    if idx == 55 { return "range" }
    if idx >= 56 && idx <= 58 { return "strict-transport-security" }
    if idx == 59 || idx == 60 { return "vary" }
    if idx == 61 { return "x-content-type-options" }
    if idx == 62 { return "x-xss-protection" }
    if idx >= 63 && idx <= 71 { return ":status" }
    if idx == 72 { return "accept-language" }
    if idx == 73 || idx == 74 { return "access-control-allow-credentials" }
    if idx >= 76 && idx <= 78 { return "access-control-allow-methods" }
    if idx == 79 { return "access-control-expose-headers" }
    if idx == 80 { return "access-control-request-headers" }
    if idx == 81 || idx == 82 { return "access-control-request-method" }
    if idx == 83 { return "alt-svc" }
    if idx == 84 { return "authorization" }
    if idx == 85 { return "content-security-policy" }
    if idx == 86 { return "early-data" }
    if idx == 87 { return "expect-ct" }
    if idx == 88 { return "forwarded" }
    if idx == 89 { return "if-range" }
    if idx == 90 { return "origin" }
    if idx == 91 { return "purpose" }
    if idx == 92 { return "server" }
    if idx == 93 { return "timing-allow-origin" }
    if idx == 94 { return "upgrade-insecure-requests" }
    if idx == 95 { return "user-agent" }
    if idx == 96 { return "x-forwarded-for" }
    if idx == 97 || idx == 98 { return "x-frame-options" }
    return ""
}

fn h3_qpack_static_val(idx: int) -> str {
    if idx == 1 { return "/" }
    if idx == 2 || idx == 4 { return "0" }
    if idx == 15 { return "CONNECT" }
    if idx == 16 { return "DELETE" }
    if idx == 17 { return "GET" }
    if idx == 18 { return "HEAD" }
    if idx == 19 { return "OPTIONS" }
    if idx == 20 { return "POST" }
    if idx == 21 { return "PUT" }
    if idx == 22 { return "http" }
    if idx == 23 { return "https" }
    if idx == 24 { return "103" }
    if idx == 25 { return "200" }
    if idx == 26 { return "304" }
    if idx == 27 { return "404" }
    if idx == 28 { return "503" }
    if idx == 29 { return "*/*" }
    if idx == 30 || idx == 44 { return "application/dns-message" }
    if idx == 31 { return "gzip, deflate, br" }
    if idx == 32 { return "bytes" }
    if idx == 33 { return "cache-control" }
    if idx == 34 || idx == 80 { return "content-type" }
    if idx == 35 || idx == 75 || idx == 93 { return "*" }
    if idx == 36 { return "max-age=0" }
    if idx == 37 { return "max-age=2592000" }
    if idx == 38 { return "max-age=604800" }
    if idx == 39 { return "no-cache" }
    if idx == 40 { return "no-store" }
    if idx == 41 { return "public, max-age=31536000" }
    if idx == 42 { return "br" }
    if idx == 43 { return "gzip" }
    if idx == 45 { return "application/javascript" }
    if idx == 46 { return "application/json" }
    if idx == 47 { return "application/x-www-form-urlencoded" }
    if idx == 48 { return "image/gif" }
    if idx == 49 { return "image/jpeg" }
    if idx == 50 { return "image/png" }
    if idx == 51 { return "text/css" }
    if idx == 52 { return "text/html; charset=utf-8" }
    if idx == 53 { return "text/plain" }
    if idx == 54 { return "text/plain;charset=utf-8" }
    if idx == 55 { return "bytes=0-" }
    if idx == 56 { return "max-age=31536000" }
    if idx == 57 { return "max-age=31536000; includesubdomains" }
    if idx == 58 { return "max-age=31536000; includesubdomains; preload" }
    if idx == 59 { return "accept-encoding" }
    if idx == 60 { return "origin" }
    if idx == 61 { return "nosniff" }
    if idx == 62 { return "1; mode=block" }
    if idx == 63 { return "100" }
    if idx == 64 { return "204" }
    if idx == 65 { return "206" }
    if idx == 66 { return "302" }
    if idx == 67 { return "400" }
    if idx == 68 { return "403" }
    if idx == 69 { return "421" }
    if idx == 70 { return "425" }
    if idx == 71 { return "500" }
    if idx == 73 { return "FALSE" }
    if idx == 74 { return "TRUE" }
    if idx == 76 || idx == 81 { return "get" }
    if idx == 77 { return "get, post, options" }
    if idx == 78 { return "options" }
    if idx == 79 { return "content-length" }
    if idx == 82 { return "post" }
    if idx == 83 { return "clear" }
    if idx == 85 { return "script-src 'none'; object-src 'none'; base-uri 'none'" }
    if idx == 86 || idx == 94 { return "1" }
    if idx == 91 { return "prefetch" }
    if idx == 97 { return "deny" }
    if idx == 98 { return "sameorigin" }
    return ""
}

fn h3_qpack_encode_req(
    host: str,
    port: int,
    method: int,
    path: str,
    mut dst: u8_buf,
    off: int
) -> int {
    mut p = off
    dst[p] = 0
    dst[p + 1] = 0
    p += 2

    // :method
    if method == 1 { dst[p] = 209; p += 1 }
    else if method == 2 { dst[p] = 212; p += 1 }
    else if method == 3 { dst[p] = 213; p += 1 }
    else if method == 4 { dst[p] = 208; p += 1 }
    else if method == 5 { dst[p] = 210; p += 1 }
    else if method == 7 { dst[p] = 211; p += 1 }
    else if method == 8 {
        dst[p] = 95; dst[p + 1] = 0; p += 2
        p = h2_hpack_write_str(dst, p, "TRACE")
    } else if method == 9 {
        dst[p] = 207; p += 1
    } else {
        dst[p] = 95; dst[p + 1] = 0; p += 2
        p = h2_hpack_write_str(dst, p, "PATCH")
    }

    // :scheme https (idx 23 -> 0xC0 + 23 = 215)
    dst[p] = 215
    p += 1

    // :path (idx 1 -> 0xC0 + 1 = 193 when "/", else 0x50 + 1 = 81 + string)
    if path == "/" || len(path) == 0 {
        dst[p] = 193
        p += 1
    } else {
        dst[p] = 81
        p += 1
        p = h2_hpack_write_str(dst, p, path)
    }

    // :authority (idx 0 -> 0x50 + 0 = 80 + string)
    dst[p] = 80
    p += 1
    if port == 443 || port <= 0 {
        p = h2_hpack_write_str(dst, p, host)
    } else {
        let ap = len(host)
        mut plen = 1
        mut pv = port
        if pv >= 10 {
            plen = 0
            while pv > 0 { plen += 1; pv = pv / 10 }
        }
        let w = ap + 1 + plen
        if p + 4 + w > len(dst) { return http_err_cap() }
        p = h2_hpack_write_int(dst, p, 0, 7, w)
        if ap > 0 { p += u8_write_str(dst, p, host) }
        dst[p] = 58
        p += 1
        p += u8_write_int(dst, p, port)
    }
    return p - off
}

fn h3_qpack_read_pref_str(
    trie: i64_buf,
    pbits: int,
    hshift: int,
    src: u8_buf,
    pos: int,
    end: int,
    mut dst: u8_buf,
    mut out_meta: i64_buf
) -> int {
    // out_meta[0]=dst_off, out_meta[1]=dst_cap -> writes [2]=out_len, [3]=next_pos
    if pos >= end { return -1 }
    let is_huff = (src[pos] >> hshift) & 1
    let doff = out_meta[0]
    let dcap = out_meta[1]
    if h2_hpack_read_int(src, pos, end, pbits, out_meta) != 0 { return -1 }
    let slen = out_meta[0]
    let dpos = out_meta[1]
    if slen < 0 || dpos + slen > end { return -1 }
    mut olen = slen
    if is_huff != 0 {
        olen = h2_huffman_decode(trie, src, dpos, slen, dst, doff, dcap)
        if olen < 0 { return -1 }
    } else {
        if slen > dcap { return http_err_cap() }
        if slen > 0 { buf_copy(dst, doff, src, dpos, slen) }
    }
    out_meta[2] = olen
    out_meta[3] = dpos + slen
    return 0
}

fn h3_qpack_record_hdr(mut ex: HttpExchange, noff: int, nlen: int, vlen: int) -> int {
    let voff = noff + nlen
    if nlen == 7 && u8_eq(ex.resp_buf, noff, 7, ":status") != 0 {
        let code = http_parse_uint(ex.resp_buf, voff, vlen)
        if code > 0 { ex.meta[0] = code }
    }
    let hc = ex.meta[4]
    if hc < ex.max_hdrs {
        ex.hdr_noff[hc] = noff
        ex.hdr_nlen[hc] = nlen
        ex.hdr_voff[hc] = voff
        ex.hdr_vlen[hc] = vlen
        ex.meta[4] = hc + 1
    }
    return voff + vlen
}

fn h3_qpack_decode_block(
    trie: i64_buf,
    src: u8_buf,
    off: int,
    flen: int,
    mut ex: HttpExchange,
    hdr_wp_in: int
) -> int {
    let end = off + flen
    if flen < 2 { return http_err_proto() }
    mut pr = ex.rel_tmp
    if h2_hpack_read_int(src, off, end, 8, pr) != 0 { return http_err_proto() }
    if pr[0] != 0 { return http_err_proto() }
    mut p = pr[1]
    if h2_hpack_read_int(src, p, end, 7, pr) != 0 { return http_err_proto() }
    p = pr[1]

    mut wp = hdr_wp_in
    mut sm = ex.q_tmp

    while p < end {
        let b = src[p] & 255
        if (b & 128) != 0 {
            if (b & 64) == 0 { return http_err_proto() }
            if h2_hpack_read_int(src, p, end, 6, pr) != 0 { return http_err_proto() }
            let idx = pr[0]
            p = pr[1]
            let sn = h3_qpack_static_name(idx)
            let sv = h3_qpack_static_val(idx)
            let nl = len(sn)
            let vl = len(sv)
            if wp + nl + vl > ex.resp_cap { return http_err_cap() }
            if nl > 0 { let _wn = u8_write_str(ex.resp_buf, wp, sn) }
            if vl > 0 { let _wv = u8_write_str(ex.resp_buf, wp + nl, sv) }
            wp = h3_qpack_record_hdr(ex, wp, nl, vl)
        } else if (b & 192) == 64 {
            if (b & 16) == 0 { return http_err_proto() }
            if h2_hpack_read_int(src, p, end, 4, pr) != 0 { return http_err_proto() }
            let nidx = pr[0]
            p = pr[1]
            let sn = h3_qpack_static_name(nidx)
            let nl = len(sn)
            if wp + nl > ex.resp_cap { return http_err_cap() }
            if nl > 0 { let _wn = u8_write_str(ex.resp_buf, wp, sn) }
            sm[0] = wp + nl
            sm[1] = ex.resp_cap - (wp + nl)
            if h3_qpack_read_pref_str(trie, 7, 7, src, p, end, ex.resp_buf, sm) != 0 { return http_err_proto() }
            let vl = sm[2]
            p = sm[3]
            wp = h3_qpack_record_hdr(ex, wp, nl, vl)
        } else if (b & 224) == 32 {
            sm[0] = wp
            sm[1] = ex.resp_cap - wp
            if h3_qpack_read_pref_str(trie, 3, 3, src, p, end, ex.resp_buf, sm) != 0 { return http_err_proto() }
            let nl = sm[2]
            p = sm[3]
            sm[0] = wp + nl
            sm[1] = ex.resp_cap - (wp + nl)
            if h3_qpack_read_pref_str(trie, 7, 7, src, p, end, ex.resp_buf, sm) != 0 { return http_err_proto() }
            let vl = sm[2]
            p = sm[3]
            wp = h3_qpack_record_hdr(ex, wp, nl, vl)
        } else {
            return http_err_proto()
        }
    }
    return wp
}

// RFC 9204 §3.2 QPACK Dynamic Table + Encoder Stream + Field Section Decoder
struct H3QpackDyn {
    cap: int,
    max_cap: int,
    size: int,
    inserted: int,
    dropped: int,
    ring_cap: int,
    names: u8_buf,
    n_len: i64_buf,
    vals: u8_buf,
    v_len: i64_buf,
    huff_trie: i64_buf,
    pr_tmp: i64_buf,
    sm_tmp: i64_buf,
    ntmp: u8_buf,
    vtmp: u8_buf
}

pub fn h3_qpack_dyn_new(max_cap: int) -> H3QpackDyn {
    mut mc = max_cap
    if mc < 0 { mc = 0 }
    let rc = 128
    return H3QpackDyn {
        cap: mc,
        max_cap: mc,
        size: 0,
        inserted: 0,
        dropped: 0,
        ring_cap: rc,
        names: u8_buf(rc * 128),
        n_len: i64_buf(rc),
        vals: u8_buf(rc * 256),
        v_len: i64_buf(rc),
        huff_trie: h2_huff_init_trie(),
        pr_tmp: i64_buf(4),
        sm_tmp: i64_buf(4),
        ntmp: u8_buf(128),
        vtmp: u8_buf(256)
    }
}

pub fn h3_qpack_dyn_inserted(d: H3QpackDyn) -> int { return d.inserted }
pub fn h3_qpack_dyn_size(d: H3QpackDyn) -> int { return d.size }
pub fn h3_qpack_dyn_dropped(d: H3QpackDyn) -> int { return d.dropped }

fn h3_qpack_dyn_evict_to(mut d: H3QpackDyn, target: int) -> int {
    while d.size > target && d.dropped < d.inserted {
        let sl = d.dropped % d.ring_cap
        let esz = d.n_len[sl] + d.v_len[sl] + 32
        d.size = d.size - esz
        d.dropped = d.dropped + 1
    }
    return 0
}

fn h3_qpack_dyn_insert(
    mut d: H3QpackDyn,
    nb: u8_buf,
    noff: int,
    nl: int,
    vb: u8_buf,
    voff: int,
    vl: int
) -> int {
    if nl < 0 || vl < 0 || nl > 128 || vl > 256 { return http_err_cap() }
    let esz = nl + vl + 32
    if esz > d.cap { return http_err_proto() }
    let _ev = h3_qpack_dyn_evict_to(d, d.cap - esz)
    if d.inserted - d.dropped >= d.ring_cap {
        let oldest = d.dropped % d.ring_cap
        d.size = d.size - (d.n_len[oldest] + d.v_len[oldest] + 32)
        d.dropped = d.dropped + 1
    }
    let sl = d.inserted % d.ring_cap
    if nl > 0 { buf_copy(d.names, sl * 128, nb, noff, nl) }
    d.n_len[sl] = nl
    if vl > 0 { buf_copy(d.vals, sl * 256, vb, voff, vl) }
    d.v_len[sl] = vl
    d.inserted = d.inserted + 1
    d.size = d.size + esz
    return 0
}

pub fn h3_qpack_feed_encoder(mut d: H3QpackDyn, src: u8_buf, off: int, n: int) -> int {
    if n <= 0 || off < 0 || off + n > len(src) { return 0 }
    mut p = off
    let end = off + n
    mut pr = d.pr_tmp
    mut sm = d.sm_tmp
    mut ntmp = d.ntmp
    mut vtmp = d.vtmp
    while p < end {
        let b = src[p] & 255
        if (b & 128) != 0 {
            // Insert With Name Reference (1Txxxxxx, 6-bit prefix)
            let is_stat = (b & 64) != 0
            if h2_hpack_read_int(src, p, end, 6, pr) != 0 { return http_err_proto() }
            let idx = pr[0]
            p = pr[1]
            sm[0] = 0; sm[1] = 256
            if h3_qpack_read_pref_str(d.huff_trie, 7, 7, src, p, end, vtmp, sm) != 0 { return http_err_proto() }
            let vl = sm[2]
            p = sm[3]
            mut nl = 0
            if is_stat {
                let sn = h3_qpack_static_name(idx)
                nl = len(sn)
                if nl > 128 { return http_err_cap() }
                if nl > 0 { let _wn = u8_write_str(ntmp, 0, sn) }
            } else {
                let abs = d.inserted - 1 - idx
                if abs < d.dropped || abs >= d.inserted { return http_err_proto() }
                let sl = abs % d.ring_cap
                nl = d.n_len[sl]
                if nl > 0 { buf_copy(ntmp, 0, d.names, sl * 128, nl) }
            }
            let rc = h3_qpack_dyn_insert(d, ntmp, 0, nl, vtmp, 0, vl)
            if rc != 0 { return rc }
        } else if (b & 192) == 64 {
            // Insert With Literal Name (01Hxxxxx, 5-bit prefix name + 7-bit prefix val)
            sm[0] = 0; sm[1] = 128
            if h3_qpack_read_pref_str(d.huff_trie, 5, 5, src, p, end, ntmp, sm) != 0 { return http_err_proto() }
            let nl = sm[2]
            p = sm[3]
            sm[0] = 0; sm[1] = 256
            if h3_qpack_read_pref_str(d.huff_trie, 7, 7, src, p, end, vtmp, sm) != 0 { return http_err_proto() }
            let vl = sm[2]
            p = sm[3]
            let rc = h3_qpack_dyn_insert(d, ntmp, 0, nl, vtmp, 0, vl)
            if rc != 0 { return rc }
        } else if (b & 224) == 32 {
            // Set Dynamic Table Capacity (001xxxxx, 5-bit prefix)
            if h2_hpack_read_int(src, p, end, 5, pr) != 0 { return http_err_proto() }
            let ncap = pr[0]
            p = pr[1]
            if ncap < 0 || ncap > d.max_cap { return http_err_proto() }
            let _ev = h3_qpack_dyn_evict_to(d, ncap)
            d.cap = ncap
        } else {
            // Duplicate (000xxxxx, 5-bit prefix)
            if h2_hpack_read_int(src, p, end, 5, pr) != 0 { return http_err_proto() }
            let abs = d.inserted - 1 - pr[0]
            p = pr[1]
            if abs < d.dropped || abs >= d.inserted { return http_err_proto() }
            let sl = abs % d.ring_cap
            let nl = d.n_len[sl]
            let vl = d.v_len[sl]
            if nl > 0 { buf_copy(ntmp, 0, d.names, sl * 128, nl) }
            if vl > 0 { buf_copy(vtmp, 0, d.vals, sl * 256, vl) }
            let rc = h3_qpack_dyn_insert(d, ntmp, 0, nl, vtmp, 0, vl)
            if rc != 0 { return rc }
        }
    }
    return d.inserted
}

pub fn h3_qpack_decode_block_dyn(
    d: H3QpackDyn,
    src: u8_buf,
    off: int,
    flen: int,
    mut ex: HttpExchange
) -> int {
    let end = off + flen
    if flen < 2 || off < 0 || end > len(src) { return http_err_proto() }
    mut pr = ex.rel_tmp
    if h2_hpack_read_int(src, off, end, 8, pr) != 0 { return http_err_proto() }
    let eic = pr[0]
    mut p = pr[1]
    mut ric = 0
    if eic != 0 {
        mut max_e = d.max_cap / 32
        if max_e <= 0 { max_e = 1 }
        let full_r = 2 * max_e
        if eic > full_r { return http_err_proto() }
        let max_v = d.inserted + max_e
        let max_w = (max_v / full_r) * full_r
        ric = max_w + eic - 1
        if ric > max_v {
            if ric <= full_r { return http_err_proto() }
            ric -= full_r
        }
        if ric <= 0 || ric > d.inserted { return http_err_proto() }
    }
    if p >= end { return http_err_proto() }
    let sign = (src[p] & 128) != 0
    if h2_hpack_read_int(src, p, end, 7, pr) != 0 { return http_err_proto() }
    let delta = pr[0]
    p = pr[1]
    mut base = ric + delta
    if sign {
        if delta >= ric { return http_err_proto() }
        base = ric - delta - 1
    }

    http_exchange_reset(ex)
    mut wp = 0
    mut sm = ex.q_tmp
    while p < end {
        let b = src[p] & 255
        if (b & 128) != 0 {
            // Indexed Field Line: 1Txxxxxx (6-bit prefix)
            let is_stat = (b & 64) != 0
            if h2_hpack_read_int(src, p, end, 6, pr) != 0 { return http_err_proto() }
            let idx = pr[0]
            p = pr[1]
            if is_stat {
                if idx < 0 || idx > 98 { return http_err_proto() }
                let sn = h3_qpack_static_name(idx)
                let sv = h3_qpack_static_val(idx)
                let nl = len(sn); let vl = len(sv)
                if wp + nl + vl > ex.resp_cap { return http_err_cap() }
                if nl > 0 { let _wn = u8_write_str(ex.resp_buf, wp, sn) }
                if vl > 0 { let _wv = u8_write_str(ex.resp_buf, wp + nl, sv) }
                wp = h3_qpack_record_hdr(ex, wp, nl, vl)
            } else {
                let abs = base - 1 - idx
                if ric == 0 || abs < d.dropped || abs >= ric || abs >= d.inserted { return http_err_proto() }
                let sl = abs % d.ring_cap
                let nl = d.n_len[sl]; let vl = d.v_len[sl]
                if wp + nl + vl > ex.resp_cap { return http_err_cap() }
                if nl > 0 { buf_copy(ex.resp_buf, wp, d.names, sl * 128, nl) }
                if vl > 0 { buf_copy(ex.resp_buf, wp + nl, d.vals, sl * 256, vl) }
                wp = h3_qpack_record_hdr(ex, wp, nl, vl)
            }
        } else if (b & 240) == 16 {
            // Indexed With Post-Base Index: 0001xxxx (4-bit prefix)
            if h2_hpack_read_int(src, p, end, 4, pr) != 0 { return http_err_proto() }
            let abs = base + pr[0]
            p = pr[1]
            if ric == 0 || abs < d.dropped || abs >= ric || abs >= d.inserted { return http_err_proto() }
            let sl = abs % d.ring_cap
            let nl = d.n_len[sl]; let vl = d.v_len[sl]
            if wp + nl + vl > ex.resp_cap { return http_err_cap() }
            if nl > 0 { buf_copy(ex.resp_buf, wp, d.names, sl * 128, nl) }
            if vl > 0 { buf_copy(ex.resp_buf, wp + nl, d.vals, sl * 256, vl) }
            wp = h3_qpack_record_hdr(ex, wp, nl, vl)
        } else if (b & 192) == 64 {
            // Literal With Name Reference: 01NTxxxx (4-bit prefix)
            let is_stat = (b & 16) != 0
            if h2_hpack_read_int(src, p, end, 4, pr) != 0 { return http_err_proto() }
            let idx = pr[0]
            p = pr[1]
            mut nl = 0
            if is_stat {
                let sn = h3_qpack_static_name(idx)
                nl = len(sn)
                if wp + nl > ex.resp_cap { return http_err_cap() }
                if nl > 0 { let _wn = u8_write_str(ex.resp_buf, wp, sn) }
            } else {
                let abs = base - 1 - idx
                if abs < d.dropped || abs >= d.inserted { return http_err_proto() }
                let sl = abs % d.ring_cap
                nl = d.n_len[sl]
                if wp + nl > ex.resp_cap { return http_err_cap() }
                if nl > 0 { buf_copy(ex.resp_buf, wp, d.names, sl * 128, nl) }
            }
            sm[0] = wp + nl; sm[1] = ex.resp_cap - (wp + nl)
            if h3_qpack_read_pref_str(d.huff_trie, 7, 7, src, p, end, ex.resp_buf, sm) != 0 { return http_err_proto() }
            p = sm[3]
            wp = h3_qpack_record_hdr(ex, wp, nl, sm[2])
        } else if (b & 240) == 0 {
            // Literal With Post-Base Name Reference: 0000Nxxx (3-bit prefix)
            if h2_hpack_read_int(src, p, end, 3, pr) != 0 { return http_err_proto() }
            let abs = base + pr[0]
            p = pr[1]
            if abs < d.dropped || abs >= d.inserted { return http_err_proto() }
            let sl = abs % d.ring_cap
            let nl = d.n_len[sl]
            if wp + nl > ex.resp_cap { return http_err_cap() }
            if nl > 0 { buf_copy(ex.resp_buf, wp, d.names, sl * 128, nl) }
            sm[0] = wp + nl; sm[1] = ex.resp_cap - (wp + nl)
            if h3_qpack_read_pref_str(d.huff_trie, 7, 7, src, p, end, ex.resp_buf, sm) != 0 { return http_err_proto() }
            p = sm[3]
            wp = h3_qpack_record_hdr(ex, wp, nl, sm[2])
        } else {
            // Literal With Literal Name: 001NHxxx (3-bit prefix)
            sm[0] = wp; sm[1] = ex.resp_cap - wp
            if h3_qpack_read_pref_str(d.huff_trie, 3, 3, src, p, end, ex.resp_buf, sm) != 0 { return http_err_proto() }
            let nl = sm[2]; p = sm[3]
            sm[0] = wp + nl; sm[1] = ex.resp_cap - (wp + nl)
            if h3_qpack_read_pref_str(d.huff_trie, 7, 7, src, p, end, ex.resp_buf, sm) != 0 { return http_err_proto() }
            p = sm[3]
            wp = h3_qpack_record_hdr(ex, wp, nl, sm[2])
        }
    }
    ex.meta[2] = wp
    ex.meta[3] = 0
    return wp
}

struct Http3Conn {
    host: str,
    port: int,
    qconn: int,
    ctrl_strm: int,
    timeout_ms: int,
    huff_trie: i64_buf,
    open_flag: atomic_i64,
    streams_served: atomic_i64,
    goaway_id: atomic_i64
}

pub fn http3_goaway_id(conn: Http3Conn) -> int {
    return atomic_load(conn.goaway_id)
}

pub fn http3_ctx_new(mode: int, cert_or_ca: str, key: str) -> int {
    return io_quic_ctx(mode, cert_or_ca, key, "h3")
}

pub fn http3_ctx_close(ctx: int) -> int {
    if ctx <= 0 { return 0 }
    return io_quic_close(ctx)
}

pub fn http3_connect(host: str, port: int, quic_ctx: int, timeout_ms: int) -> Http3Conn {
    mut tmo = timeout_ms
    if tmo <= 0 { tmo = 5000 }
    let qconn = io_quic_dial(quic_ctx, host, port, tmo)
    if qconn < 0 {
        mut t0 = i64_buf(4)
        return Http3Conn {
            host: host, port: port, qconn: -1, ctrl_strm: -1, timeout_ms: tmo,
            huff_trie: t0, open_flag: atomic_i64(0), streams_served: atomic_i64(0),
            goaway_id: atomic_i64(-1)
        }
    }
    mut trie = h2_huff_init_trie()

    // Open RFC 9114 §6.2.1 unidirectional control stream + SETTINGS frame
    let cs = io_quic_stream(qconn, 1)
    mut ctrl = -1
    if cs >= 0 {
        mut sb = u8_buf(24)
        mut p = 0
        sb[p] = 0; p += 1
        sb[p] = 4; p += 1
        sb[p] = 9; p += 1
        p = h3_write_varint(sb, p, 1)
        p = h3_write_varint(sb, p, 0)
        p = h3_write_varint(sb, p, 6)
        p = h3_write_varint(sb, p, 65536)
        p = h3_write_varint(sb, p, 7)
        p = h3_write_varint(sb, p, 0)
        // Update actual SETTINGS payload length at sb[2]
        sb[2] = (p - 3) & 255
        if io_quic_write(cs, sb, 0, p, 0, tmo) == p {
            ctrl = cs
        } else {
            io_quic_close(cs)
        }
    }

    return Http3Conn {
        host: host, port: port, qconn: qconn, ctrl_strm: ctrl, timeout_ms: tmo,
        huff_trie: trie, open_flag: atomic_i64(1), streams_served: atomic_i64(0),
        goaway_id: atomic_i64(-1)
    }
}

pub fn http3_is_open(conn: Http3Conn) -> int {
    return atomic_load(conn.open_flag)
}

pub fn http3_streams_served(conn: Http3Conn) -> int {
    return atomic_load(conn.streams_served)
}

fn h3_quic_read_ct(
    strm: int,
    mut buf: u8_buf,
    off: int,
    max_len: int,
    dl_ns: int,
    cts: HttpCts,
    mut ex: HttpExchange
) -> int {
    if max_len <= 0 { return http_err_cap() }
    while 1 {
        let cr = http_cts_reason(cts)
        if cr != 0 { ex.meta[19] = cr; return http_err_cancelled() }
        mut slice = 20
        if dl_ns > 0 {
            let rem_ns = dl_ns - clock_ns()
            if rem_ns <= 0 { return http_err_timeout() }
            let rem_ms = (rem_ns + 999999) / 1000000
            if rem_ms < slice { slice = rem_ms }
            if slice <= 0 { slice = 1 }
        }
        let nr = io_quic_read(strm, buf, off, max_len, slice)
        if nr > 0 {
            let bcr = http_cts_charge_bytes_depth(cts, nr, 0)
            if bcr != 0 { ex.meta[19] = bcr; return http_err_cancelled() }
            return nr
        }
        if nr == 0 { return 0 }
        if nr != -60 { return http_err_read() }
    }
    return http_err_read()
}

fn h3_ensure_bytes(
    strm: int,
    mut rx: u8_buf,
    cap: int,
    mut state: i64_buf,
    need: int,
    cts: HttpCts,
    mut ex: HttpExchange
) -> int {
    // state[0]=rx_pos, state[1]=rx_avail, state[2]=dl_ns, state[3]=eof
    while state[1] - state[0] < need {
        if state[3] != 0 { return http_err_proto() }
        let rp = state[0]
        let ra = state[1]
        if rp > 0 {
            let rem = ra - rp
            if rem > 0 { buf_copy(rx, 0, rx, rp, rem) }
            state[0] = 0
            state[1] = rem
        }
        if cap - state[1] <= 0 { return http_err_cap() }
        let nr = h3_quic_read_ct(strm, rx, state[1], cap - state[1], state[2], cts, ex)
        if nr < 0 { return nr }
        if nr == 0 { state[3] = 1 }
        else { state[1] = state[1] + nr }
    }
    return 0
}

fn h3_read_stream_varint(
    strm: int,
    mut rx: u8_buf,
    cap: int,
    mut state: i64_buf,
    mut out_v: i64_buf,
    cts: HttpCts,
    mut ex: HttpExchange
) -> int {
    if state[1] - state[0] < 1 {
        if state[3] != 0 { return 1 }
        if state[0] > 0 { state[0] = 0; state[1] = 0 }
        let nr = h3_quic_read_ct(strm, rx, state[1], cap - state[1], state[2], cts, ex)
        if nr < 0 { return nr }
        if nr == 0 { state[3] = 1; return 1 }
        state[1] = state[1] + nr
    }
    let first = rx[state[0]] & 255
    let nbytes = 1 << ((first >> 6) & 3)
    let er = h3_ensure_bytes(strm, rx, cap, state, nbytes, cts, ex)
    if er != 0 { return er }
    let nextp = h3_read_varint(rx, state[0], state[1], out_v)
    if nextp < 0 { return http_err_proto() }
    state[0] = nextp
    return 0
}

fn h3_write_req_frames(
    conn: Http3Conn,
    strm: int,
    method: int,
    path: str,
    body: u8_buf,
    packed_ob: int,
    mut ex: HttpExchange
) -> int {
    let body_off = packed_ob >> 24
    let body_len = packed_ob & 16777215
    mut qlen = h3_qpack_encode_req(conn.host, conn.port, method, path, ex.req_buf, 16)
    if qlen < 0 { return qlen }
    if ex.meta[5] > 0 {
        let qend = http_append_custom_hdrs_wire(ex.custom_hdrs, ex.meta[5], ex.req_buf, 16 + qlen, ex.req_cap, 1)
        if qend < 0 { return qend }
        qlen = qend - 16
    }
    let flen_bytes = h3_varint_len(qlen)
    let hdr_start = 16 - 1 - flen_bytes
    ex.req_buf[hdr_start] = 1
    let _wv = h3_write_varint(ex.req_buf, hdr_start + 1, qlen)
    let hdr_frame_len = 1 + flen_bytes + qlen

    if body_len <= 0 {
        if io_quic_write(strm, ex.req_buf, hdr_start, hdr_frame_len, 1, conn.timeout_ms) != hdr_frame_len {
            return http_err_write()
        }
        return 0
    }

    let dl_bytes = h3_varint_len(body_len)
    if hdr_start + hdr_frame_len + 1 + dl_bytes + body_len <= ex.req_cap {
        mut dp = hdr_start + hdr_frame_len
        ex.req_buf[dp] = 0
        dp = h3_write_varint(ex.req_buf, dp + 1, body_len)
        buf_copy(ex.req_buf, dp, body, body_off, body_len)
        let tot_w = (dp + body_len) - hdr_start
        if io_quic_write(strm, ex.req_buf, hdr_start, tot_w, 1, conn.timeout_ms) != tot_w {
            return http_err_write()
        }
        return 0
    }

    if io_quic_write(strm, ex.req_buf, hdr_start, hdr_frame_len, 0, conn.timeout_ms) != hdr_frame_len {
        return http_err_write()
    }
    ex.req_buf[0] = 0
    let df_len = h3_write_varint(ex.req_buf, 1, body_len)
    if io_quic_write(strm, ex.req_buf, 0, df_len, 0, conn.timeout_ms) != df_len { return http_err_write() }
    if io_quic_write(strm, body, body_off, body_len, 1, conn.timeout_ms) != body_len { return http_err_write() }
    return 0
}

fn h3_write_data_chunk(
    strm: int,
    mut ex: HttpExchange,
    src: u8_buf,
    n: int,
    fin: int,
    timeout_ms: int
) -> int {
    ex.req_buf[0] = 0
    let df_len = h3_write_varint(ex.req_buf, 1, n)
    mut df_fin = 0
    if n == 0 && fin != 0 { df_fin = 1 }
    if io_quic_write(strm, ex.req_buf, 0, df_len, df_fin, timeout_ms) != df_len { return http_err_write() }
    if n > 0 {
        if io_quic_write(strm, src, 0, n, fin, timeout_ms) != n { return http_err_write() }
    }
    return 0
}

fn h3_upload_stream_core(
    conn: Http3Conn,
    mut ex: HttpExchange,
    cts: HttpCts,
    spec: HttpUploadStreamSpec,
    timeout_ms: int
) -> int {
    if atomic_load(conn.open_flag) == 0 { return http_err_read() }
    let f_fd = io_open(spec.file_path, 0)
    if f_fd < 0 { return http_err_io() }
    if len(spec.ct) > 0 {
        let _hct = http_req_add_header(ex, "Content-Type", spec.ct)
    }
    let strm = io_quic_stream(conn.qconn, 0)
    if strm < 0 {
        io_close(f_fd)
        ex.meta[1] = http_err_write()
        return http_err_write()
    }

    mut qlen = h3_qpack_encode_req(conn.host, conn.port, spec.method, spec.path, ex.req_buf, 16)
    if qlen >= 0 && ex.meta[5] > 0 {
        let qend = http_append_custom_hdrs_wire(ex.custom_hdrs, ex.meta[5], ex.req_buf, 16 + qlen, ex.req_cap, 1)
        if qend < 0 { qlen = qend } else { qlen = qend - 16 }
    }
    if qlen < 0 {
        io_close(f_fd)
        io_quic_close(strm)
        ex.meta[1] = qlen
        return qlen
    }
    let flen_bytes = h3_varint_len(qlen)
    let hdr_start = 16 - 1 - flen_bytes
    ex.req_buf[hdr_start] = 1
    let _wv = h3_write_varint(ex.req_buf, hdr_start + 1, qlen)
    let hdr_frame_len = 1 + flen_bytes + qlen
    if io_quic_write(strm, ex.req_buf, hdr_start, hdr_frame_len, 0, conn.timeout_ms) != hdr_frame_len {
        io_close(f_fd)
        io_quic_close(strm)
        ex.meta[1] = http_err_write()
        return http_err_write()
    }

    mut err = 0
    if spec.pre_len > 0 {
        err = h3_write_data_chunk(strm, ex, spec.pre, spec.pre_len, 0, conn.timeout_ms)
    }
    mut rbuf = u8_buf(16384)
    if err == 0 {
        while 1 {
            let nr = io_read(f_fd, rbuf, 0, 16384)
            if nr < 0 { err = http_err_io(); break }
            if nr == 0 { break }
            err = h3_write_data_chunk(strm, ex, rbuf, nr, 0, conn.timeout_ms)
            if err != 0 { break }
        }
    }
    io_close(f_fd)
    if err == 0 {
        if spec.post_len > 0 {
            err = h3_write_data_chunk(strm, ex, spec.post, spec.post_len, 1, conn.timeout_ms)
        } else {
            err = h3_write_data_chunk(strm, ex, rbuf, 0, 1, conn.timeout_ms)
        }
    }
    if err != 0 {
        io_quic_close(strm)
        ex.meta[1] = err
        return err
    }

    http_exchange_reset(ex)
    return h3_read_resp_frames(conn, strm, clock_ns() + timeout_ms * 1000000, cts, ex)
}

fn h3_drain_unknown_frame(
    strm: int,
    mut ex: HttpExchange,
    mut state: i64_buf,
    flen: int,
    cts: HttpCts
) -> int {
    mut rem = flen
    while rem > 0 {
        let have = state[1] - state[0]
        if have > 0 {
            mut sk = rem
            if have < sk { sk = have }
            state[0] = state[0] + sk
            rem -= sk
        } else {
            mut chunk = rem
            if chunk > ex.req_cap { chunk = ex.req_cap }
            state[0] = 0
            state[1] = 0
            let nr = h3_quic_read_ct(strm, ex.req_buf, 0, chunk, state[2], cts, ex)
            if nr < 0 { return nr }
            if nr == 0 { return http_err_proto() }
            rem -= nr
        }
    }
    return 0
}

fn h3_conn_invalid(host: str, port: int) -> Http3Conn {
    mut t0 = i64_buf(4)
    return Http3Conn {
        host: host,
        port: port,
        qconn: -1,
        ctrl_strm: -1,
        timeout_ms: 5000,
        huff_trie: t0,
        open_flag: atomic_i64(0),
        streams_served: atomic_i64(0),
        goaway_id: atomic_i64(-1)
    }
}

fn h3_read_resp_frames(
    conn: Http3Conn,
    strm: int,
    dl_ns: int,
    cts: HttpCts,
    mut ex: HttpExchange
) -> int {
    let t0 = clock_ns()
    mut state = ex.exec_tmp
    state[0] = 0
    state[1] = 0
    state[2] = dl_ns
    state[3] = 0
    mut iv = ex.lease_tmp
    mut hdr_wp = 0
    mut body_off_out = 0
    mut body_wp = 0
    mut body_started = 0
    mut err = 0

    while 1 {
        let rt = h3_read_stream_varint(strm, ex.req_buf, ex.req_cap, state, iv, cts, ex)
        if rt == 1 { break }
        if rt < 0 { err = rt; break }
        let ftype = iv[0]

        let rl = h3_read_stream_varint(strm, ex.req_buf, ex.req_cap, state, iv, cts, ex)
        if rl != 0 {
            if rl > 0 { err = http_err_proto() } else { err = rl }
            break
        }
        let flen = iv[0]

        if ftype == 1 {
            if flen > ex.req_cap { err = http_err_cap(); break }
            let eh = h3_ensure_bytes(strm, ex.req_buf, ex.req_cap, state, flen, cts, ex)
            if eh != 0 { err = eh; break }
            if body_started != 0 {
                // RFC 9114 §4.1: trailing HEADERS must not overwrite received body or status
                state[0] = state[0] + flen
            } else {
                if ex.meta[0] >= 100 && ex.meta[0] < 200 {
                    hdr_wp = 0
                    ex.meta[4] = 0
                }
                let nw = h3_qpack_decode_block(conn.huff_trie, ex.req_buf, state[0], flen, ex, hdr_wp)
                if nw < 0 { err = nw; break }
                hdr_wp = nw
                state[0] = state[0] + flen
            }
        } else if ftype == 0 {
            if body_started == 0 {
                body_off_out = hdr_wp
                body_wp = hdr_wp
                body_started = 1
            }
            mut rem = flen
            let have = state[1] - state[0]
            if have > 0 && rem > 0 {
                mut take = rem
                if have < take { take = have }
                if body_wp + take > ex.resp_cap { err = http_err_cap(); break }
                buf_copy(ex.resp_buf, body_wp, ex.req_buf, state[0], take)
                state[0] = state[0] + take
                body_wp += take
                rem -= take
            }
            while rem > 0 {
                let space = ex.resp_cap - body_wp
                if space <= 0 { err = http_err_cap(); break }
                mut want = rem
                if want > space { want = space }
                let nr = h3_quic_read_ct(strm, ex.resp_buf, body_wp, want, state[2], cts, ex)
                if nr < 0 { err = nr; break }
                if nr == 0 { err = http_err_proto(); break }
                body_wp += nr
                rem -= nr
            }
            if err != 0 { break }
        } else if ftype == 7 {
            if flen > 0 && flen <= ex.req_cap {
                let eg = h3_ensure_bytes(strm, ex.req_buf, ex.req_cap, state, flen, cts, ex)
                if eg != 0 { err = eg; break }
                mut gv = ex.rel_tmp
                if h3_read_varint(ex.req_buf, state[0], state[0] + flen, gv) > 0 {
                    atomic_store(conn.goaway_id, gv[0])
                }
                state[0] = state[0] + flen
            } else {
                let de = h3_drain_unknown_frame(strm, ex, state, flen, cts)
                if de != 0 { err = de; break }
            }
        } else {
            let de = h3_drain_unknown_frame(strm, ex, state, flen, cts)
            if de != 0 { err = de; break }
        }
    }

    io_quic_close(strm)
    if body_started == 0 {
        body_off_out = hdr_wp
        body_wp = hdr_wp
    }
    ex.meta[1] = err
    ex.meta[2] = body_off_out
    ex.meta[3] = body_wp - body_off_out
    ex.meta[7] = 1
    ex.meta[8] = clock_ns() - t0
    if err == 0 {
        let _inc = atomic_add(conn.streams_served, 1)
    }
    return err
}

fn h3_open_async_stream(
    conn: Http3Conn,
    method: int,
    path: str,
    body: u8_buf,
    packed_ob: int,
    mut ex: HttpExchange,
    cts: HttpCts
) -> int {
    if atomic_load(conn.open_flag) == 0 || conn.qconn < 0 || atomic_load(conn.goaway_id) >= 0 { return http_err_read() }
    let cr0 = http_cts_reason(cts)
    if cr0 != 0 { return http_err_cancelled() }
    if http_cts_charge_attempt_depth(cts, 0) != 0 { return http_err_cancelled() }
    let strm = io_quic_stream(conn.qconn, 0)
    if strm < 0 { return http_err_write() }
    let wrc = h3_write_req_frames(conn, strm, method, path, body, packed_ob, ex)
    if wrc != 0 {
        io_quic_close(strm)
        return wrc
    }
    return strm
}

fn h3_stream_open_core(
    conn: Http3Conn,
    method: int,
    path: str,
    body: u8_buf,
    packed_ob: int,
    mut ex: HttpExchange,
    cts: HttpCts,
    mut st: i64_buf
) -> int {
    http_exchange_reset(ex)
    st[0] = 0
    st[1] = -1
    let strm = h3_open_async_stream(conn, method, path, body, packed_ob, ex, cts)
    if strm < 0 {
        ex.meta[1] = strm
        st[7] = strm
        return strm
    }

    let dl_ns = clock_ns() + conn.timeout_ms * 1000000
    mut state = ex.exec_tmp
    state[0] = 0
    state[1] = 0
    state[2] = dl_ns
    state[3] = 0
    mut iv = ex.lease_tmp
    mut hdr_wp = 0
    mut got_final = 0
    mut err = 0

    while got_final == 0 {
        let rt = h3_read_stream_varint(strm, ex.req_buf, ex.req_cap, state, iv, cts, ex)
        if rt == 1 { break }
        if rt < 0 { err = rt; break }
        let ftype = iv[0]

        let rl = h3_read_stream_varint(strm, ex.req_buf, ex.req_cap, state, iv, cts, ex)
        if rl != 0 {
            if rl > 0 { err = http_err_proto() } else { err = rl }
            break
        }
        let flen = iv[0]

        if ftype == 1 {
            if flen > ex.req_cap { err = http_err_cap(); break }
            let eh = h3_ensure_bytes(strm, ex.req_buf, ex.req_cap, state, flen, cts, ex)
            if eh != 0 { err = eh; break }
            if ex.meta[0] >= 100 && ex.meta[0] < 200 {
                hdr_wp = 0
                ex.meta[4] = 0
            }
            let nw = h3_qpack_decode_block(conn.huff_trie, ex.req_buf, state[0], flen, ex, hdr_wp)
            if nw < 0 { err = nw; break }
            hdr_wp = nw
            state[0] = state[0] + flen
            if ex.meta[0] == 0 || ex.meta[0] >= 200 { got_final = 1 }
        } else if ftype == 0 {
            // Reached DATA unexpectedly before final headers; treat malformed
            err = http_err_proto()
            break
        } else if ftype == 7 {
            if flen > 0 && flen <= ex.req_cap {
                let eg = h3_ensure_bytes(strm, ex.req_buf, ex.req_cap, state, flen, cts, ex)
                if eg != 0 { err = eg; break }
                mut gv = ex.rel_tmp
                if h3_read_varint(ex.req_buf, state[0], state[0] + flen, gv) > 0 {
                    atomic_store(conn.goaway_id, gv[0])
                }
                state[0] = state[0] + flen
            } else {
                let de = h3_drain_unknown_frame(strm, ex, state, flen, cts)
                if de != 0 { err = de; break }
            }
        } else {
            let de = h3_drain_unknown_frame(strm, ex, state, flen, cts)
            if de != 0 { err = de; break }
        }
    }

    if err != 0 {
        io_quic_close(strm)
        ex.meta[1] = err
        st[7] = err
        return err
    }

    st[0] = 3
    st[1] = strm
    st[2] = state[0]
    st[3] = state[1]
    st[4] = 0
    st[5] = state[3]
    st[7] = 0
    st[8] = dl_ns
    st[12] = 0
    st[14] = 3
    return 0
}

fn h3_stream_read_core(
    mut ex: HttpExchange,
    cts: HttpCts,
    mut st: i64_buf,
    mut dst: u8_buf,
    off: int,
    max_len: int
) -> int {
    if st[0] != 3 { return http_err_proto() }
    if st[7] != 0 { return st[7] }
    if st[5] != 0 { return 0 }
    if max_len <= 0 { return 0 }

    let strm = st[1]
    mut state = ex.exec_tmp
    state[0] = st[2]
    state[1] = st[3]
    state[2] = st[8]
    state[3] = st[5]
    mut iv = ex.lease_tmp
    mut written = 0

    while written < max_len && state[3] == 0 {
        if st[4] > 0 {
            let have = state[1] - state[0]
            if have > 0 {
                mut take = max_len - written
                if take > have { take = have }
                if take > st[4] { take = st[4] }
                buf_copy(dst, off + written, ex.req_buf, state[0], take)
                state[0] = state[0] + take
                st[4] = st[4] - take
                st[12] = st[12] + take
                written += take
            } else {
                mut want = max_len - written
                if want > st[4] { want = st[4] }
                let nr = h3_quic_read_ct(strm, dst, off + written, want, state[2], cts, ex)
                if nr < 0 { st[7] = nr; ex.meta[1] = nr; return nr }
                if nr == 0 { st[7] = http_err_proto(); ex.meta[1] = http_err_proto(); return http_err_proto() }
                st[4] = st[4] - nr
                st[12] = st[12] + nr
                written += nr
            }
        } else {
            let rt = h3_read_stream_varint(strm, ex.req_buf, ex.req_cap, state, iv, cts, ex)
            if rt == 1 {
                state[3] = 1
                break
            }
            if rt < 0 { st[7] = rt; ex.meta[1] = rt; return rt }
            let ftype = iv[0]

            let rl = h3_read_stream_varint(strm, ex.req_buf, ex.req_cap, state, iv, cts, ex)
            if rl != 0 {
                mut err = http_err_proto()
                if rl < 0 { err = rl }
                st[7] = err
                ex.meta[1] = err
                return err
            }
            let flen = iv[0]

            if ftype == 0 {
                st[4] = flen
            } else {
                let de = h3_drain_unknown_frame(strm, ex, state, flen, cts)
                if de != 0 { st[7] = de; ex.meta[1] = de; return de }
            }
        }
    }

    st[2] = state[0]
    st[3] = state[1]
    st[5] = state[3]
    return written
}

fn h3_stream_close_core(conn: Http3Conn, mut st: i64_buf) -> int {
    if st[14] != 3 && st[0] != 3 { return 0 }
    st[0] = 0
    st[14] = 0
    if st[1] >= 0 {
        io_quic_close(st[1])
        st[1] = -1
    }
    if st[7] == 0 {
        let _inc = atomic_add(conn.streams_served, 1)
    }
    return 0
}

pub fn http3_send_tok(
    conn: Http3Conn,
    method: int,
    path: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange,
    tok: HttpToken
) -> int {
    let t0 = clock_ns()
    http_exchange_reset(ex)
    if atomic_load(conn.open_flag) == 0 || conn.qconn < 0 || atomic_load(conn.goaway_id) >= 0 {
        ex.meta[1] = http_err_read()
        return http_err_read()
    }
    let cts = tok.cts
    let cr0 = http_cts_reason(cts)
    if cr0 != 0 {
        ex.meta[1] = http_err_cancelled()
        ex.meta[19] = cr0
        return http_err_cancelled()
    }
    let acr = http_cts_charge_attempt_depth(cts, 0)
    if acr != 0 {
        ex.meta[1] = http_err_cancelled()
        ex.meta[19] = acr
        return http_err_cancelled()
    }
    let strm = io_quic_stream(conn.qconn, 0)
    if strm < 0 {
        ex.meta[1] = http_err_write()
        return http_err_write()
    }
    let packed = (body_off << 24) + (body_len & 16777215)
    let wrc = h3_write_req_frames(conn, strm, method, path, body, packed, ex)
    if wrc != 0 {
        io_quic_close(strm)
        ex.meta[1] = wrc
        return wrc
    }
    let rc = h3_read_resp_frames(conn, strm, t0 + conn.timeout_ms * 1000000, cts, ex)
    ex.meta[8] = clock_ns() - t0
    return rc
}

pub fn http3_get_tok(conn: Http3Conn, path: str, mut ex: HttpExchange, tok: HttpToken) -> int {
    return http3_send_tok(conn, 1, path, ex.req_buf, 0, 0, ex, tok)
}

pub fn http3_get(conn: Http3Conn, path: str, mut ex: HttpExchange) -> int {
    mut ncts = ex.no_cts
    let tok = http_cts_token(ncts)
    return http3_send_tok(conn, 1, path, ex.req_buf, 0, 0, ex, tok)
}

pub fn http3_post_bytes_tok(
    conn: Http3Conn,
    path: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange,
    tok: HttpToken
) -> int {
    return http3_send_tok(conn, 2, path, body, body_off, body_len, ex, tok)
}

struct H3BatchCtx {
    paths_buf: u8_buf,
    path_offs: i64_buf,
    path_lens: i64_buf,
    out_meta: i64_buf,
    out_bodies: u8_buf,
    state: i64_buf
}

fn h3_batch_get_path_locked(st: H3BatchCtx, idx: int, mut dst: u8_buf) -> int {
    let count = st.state[0]
    if idx < 0 || idx >= count { return -1 }
    let poff = st.path_offs[idx]
    let plen = st.path_lens[idx]
    if plen > len(dst) { return -2 }
    if plen > 0 { buf_copy(dst, 0, st.paths_buf, poff, plen) }
    return plen
}

fn h3_batch_store_locked(mut st: H3BatchCtx, idx: int, ex: HttpExchange) -> int {
    let rc = ex.meta[1]
    let code = ex.meta[0]
    let boff = ex.meta[2]
    let blen = ex.meta[3]
    let hc = ex.meta[4]
    let lat = ex.meta[8]
    let cr = ex.meta[19]

    let wp = st.state[1]
    let cap = len(st.out_bodies) - wp
    mut cpy = blen
    if cpy > cap { cpy = cap }
    if cpy < 0 { cpy = 0 }
    if cpy > 0 {
        buf_copy(st.out_bodies, wp, ex.resp_buf, boff, cpy)
    }
    st.state[1] = wp + cpy

    let mo = idx * 8
    st.out_meta[mo] = rc
    st.out_meta[mo + 1] = code
    st.out_meta[mo + 2] = wp
    st.out_meta[mo + 3] = cpy
    st.out_meta[mo + 4] = hc
    st.out_meta[mo + 5] = cr
    st.out_meta[mo + 6] = 1
    st.out_meta[mo + 7] = lat
    if rc == 0 && code < 500 {
        st.state[2] = st.state[2] + 1
    }
    return 0
}

fn h3_batch_worker(
    conn: Http3Conn,
    next_idx: atomic_i64,
    sync_mu: Mutex<H3BatchCtx>,
    tok: HttpToken
) -> int {
    mut w_ex = http_exchange_new(2048, 8192, 32)
    while 1 {
        let idx = atomic_add(next_idx, 1)
        let plen = sync_mu.lock(st => h3_batch_get_path_locked(st, idx, w_ex.req_buf))
        if plen == -1 { break }
        if plen >= 0 {
            let path = str_from_u8(w_ex.req_buf, 0, plen)
            let _rc = http3_get_tok(conn, path, w_ex, tok)
            sync_mu.lock(st => h3_batch_store_locked(st, idx, w_ex))
        }
    }
    sync_mu.lock(st => { st.state[3] = st.state[3] + 1; 0 })
    return 0
}

pub fn http3_batch_get_tok(
    conn: Http3Conn,
    mut paths_buf: u8_buf,
    mut path_offs: i64_buf,
    mut path_lens: i64_buf,
    count_conc: int,
    tok: HttpToken,
    mut out_meta: i64_buf,
    mut out_bodies: u8_buf
) -> int {
    let count = count_conc & 16777215
    if count <= 0 { return 0 }
    mut conc = (count_conc >> 24) & 255
    if conc <= 0 { conc = 8 }
    if conc > count { conc = count }

    mut st_arr = i64_buf(4)
    st_arr[0] = count
    mut ctx = H3BatchCtx {
        paths_buf: paths_buf,
        path_offs: path_offs,
        path_lens: path_lens,
        out_meta: out_meta[..],
        out_bodies: out_bodies[..],
        state: st_arr
    }
    let sync_mu = mutex(ctx)
    let next_idx = atomic_i64(0)

    mut w = 0
    while w < conc {
        let _t = spawn h3_batch_worker(conn, next_idx, sync_mu, tok)
        w += 1
    }

    mut spins = 0
    while 1 {
        let done = sync_mu.lock(st => st.state[3])
        if done >= conc { break }
        spins = http_idle_step(spins)
    }
    // A mutex may keep a private snapshot. Publish only the completed
    // rows and body bytes while all workers are finished and the lock is held.
    return sync_mu.lock(st => {
        mut n = count * 8
        if n > len(out_meta) { n = len(out_meta) }
        buf_copy(out_meta, 0, st.out_meta, 0, n)
        buf_copy(out_bodies, 0, st.out_bodies, 0, st.state[1])
        st.state[2]
    })
}

pub fn http3_close(conn: Http3Conn) -> int {
    atomic_store(conn.open_flag, 0)
    if conn.ctrl_strm >= 0 { io_quic_close(conn.ctrl_strm) }
    if conn.qconn >= 0 { io_quic_close(conn.qconn) }
    return 0
}

