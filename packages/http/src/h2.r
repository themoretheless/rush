// ---------------------------------------------------------------------------
// 17. `Http2Conn` — RFC 9113 HTTP/2 Multiplexing + HPACK RFC 7541 + Huffman + TLS ALPN "h2"
// ---------------------------------------------------------------------------
//
// `Http2State.meta` i64_buf(16):
//   [0]=open(1/0), [1]=alpn_h2(1/0), [2]=next_sid(1,3,5..),
//   [3]=conn_send_win(65535), [4]=peer_init_win(65535), [5]=peer_max_frame(16384),
//   [6]=last_goaway_id, [7]=conn_err
//
// `Http2State.stream_meta` (max_streams * 8):
//   [0]=state(0=free, 1=open, 2=done, 3=error, 4=awaited), [1]=stream_id,
//   [2]=status, [3]=err, [4]=body_len, [5]=hdr_count, [6]=hdr_bytes_used, [7]=resp_cap

struct Http2State {
    meta: i64_buf,
    stream_meta: i64_buf,
    sid_map: i64_buf,
    sid_mask: int,
    body_arena: u8_buf,
    hdr_arena: u8_buf,
    hdr_spans: i64_buf,
    done_q: i64_buf
}

struct H2SubmitScratch {
    hdr_b: u8_buf,
    out_ids: i64_buf
}

struct Http2Conn {
    host: str,
    port: int,
    is_tls: int,
    max_streams: int,
    resp_cap: int,
    max_hdrs: int,
    fd: int,
    tls: int,
    write_mu: Mutex<u8_buf>,
    tls_io_mu: Mutex<i64_buf>,
    submit_mu: Mutex<H2SubmitScratch>,
    state: Mutex<Http2State>,
    peer_max_frame: atomic_i64,
    done_cnt: atomic_i64,
    reader_done: atomic_i64,
    reader_started: atomic_i64,
    stop_flag: atomic_i64
}

struct H2ReaderCtx {
    rx_buf: u8_buf,
    hpack_dyn_buf: u8_buf,
    hpack_dyn_meta: i64_buf,
    huff_trie: i64_buf,
    pfd: u8_buf,
    unacked: i64_buf,
    args: i64_buf,
    pr_tmp: i64_buf,
    sr_tmp: i64_buf,
    wu_pl: u8_buf,
    hdr_buf: u8_buf    // header block sent in pieces, made for the first one
}

fn h2_write_u24_be(mut b: u8_buf, p: int, v: int) -> int {
    b[p] = (v >> 16) & 255
    b[p + 1] = (v >> 8) & 255
    b[p + 2] = v & 255
    return p + 3
}

fn h2_write_u32_be(mut b: u8_buf, p: int, v: int) -> int {
    b[p] = (v >> 24) & 255
    b[p + 1] = (v >> 16) & 255
    b[p + 2] = (v >> 8) & 255
    b[p + 3] = v & 255
    return p + 4
}

fn h2_read_u24_be(b: u8_buf, p: int) -> int {
    return ((b[p] & 255) << 16) + ((b[p + 1] & 255) << 8) + (b[p + 2] & 255)
}

fn h2_read_u32_be(b: u8_buf, p: int) -> int {
    return ((b[p] & 255) << 24) + ((b[p + 1] & 255) << 16) + ((b[p + 2] & 255) << 8) + (b[p + 3] & 255)
}

fn h2_huff_init_trie() -> i64_buf {
    // Verified RFC 7541 Appendix B bit lengths (257 symbols, bl = byte - 48, Kraft sum = 2^30)
    let enc = "=GLLLLLLLHNLLNLLLLLLLLNLLLLLLLLL6::<=68;::8;8666555666666678?6<:=67777777777777777777777878=C=>6?56565666577666567655677777?;>=LDFDDFFFGFGGGGGHGHHFGHGGGGEFGFGGHFEDFFGGEGFFHEFGGEEFEGFGGDFFFGFFGJJDCFGFIJJJKKJHICEJKKJKHEEJJLKKKDHDEFEEGFFIIHHJGJKJJKKKKKLKKKKKJN"
    mut lens_b = u8_buf(260)
    let _w = u8_write_str(lens_b, 0, enc)

    mut trie = i64_buf(1600)
    mut i = 0
    while i < 1600 {
        trie[i] = -1
        i += 1
    }

    mut next_node = 1
    mut code = 0
    mut bl = 1
    while bl <= 30 {
        mut sym = 0
        while sym < 257 {
            let slen = (lens_b[sym] & 255) - 48
            if slen == bl {
                mut cur = 0
                mut k = 0
                while k < bl {
                    let bit = (code >> (bl - 1 - k)) & 1
                    let child = trie[cur * 3 + bit]
                    if child < 0 {
                        trie[cur * 3 + bit] = next_node
                        cur = next_node
                        next_node += 1
                    } else {
                        cur = child
                    }
                    k += 1
                }
                trie[cur * 3 + 2] = sym
                code += 1
            }
            sym += 1
        }
        code = code << 1
        bl += 1
    }
    return trie
}

pub fn h2_huffman_decode(
    trie: i64_buf,
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int,
    dst_cap: int
) -> int {
    mut cur = 0
    mut cur_bits = 0
    mut cur_ones = 1
    mut out_n = 0
    mut i = 0
    while i < n {
        let bv = src[off + i] & 255
        mut bpos = 7
        while bpos >= 0 {
            let bit = (bv >> bpos) & 1
            if bit == 0 { cur_ones = 0 }
            cur_bits += 1
            let nxt = trie[cur * 3 + bit]
            if nxt < 0 { return -1 }
            cur = nxt
            let sym = trie[cur * 3 + 2]
            if sym >= 0 {
                if sym == 256 { return -1 }
                if out_n >= dst_cap { return http_err_cap() }
                dst[dst_off + out_n] = sym
                out_n += 1
                cur = 0
                cur_bits = 0
                cur_ones = 1
            }
            bpos -= 1
        }
        i += 1
    }
    if cur_bits > 0 {
        if cur_bits > 7 || cur_ones == 0 { return -1 }
    }
    return out_n
}

fn h2_static_name(idx: int) -> str {
    if idx == 1 { return ":authority" }
    if idx == 2 || idx == 3 { return ":method" }
    if idx == 4 || idx == 5 { return ":path" }
    if idx == 6 || idx == 7 { return ":scheme" }
    if idx >= 8 && idx <= 14 { return ":status" }
    if idx == 15 { return "accept-charset" }
    if idx == 16 { return "accept-encoding" }
    if idx == 17 { return "accept-language" }
    if idx == 18 { return "accept-ranges" }
    if idx == 19 { return "accept" }
    if idx == 20 { return "access-control-allow-origin" }
    if idx == 21 { return "age" }
    if idx == 22 { return "allow" }
    if idx == 23 { return "authorization" }
    if idx == 24 { return "cache-control" }
    if idx == 25 { return "content-disposition" }
    if idx == 26 { return "content-encoding" }
    if idx == 27 { return "content-language" }
    if idx == 28 { return "content-length" }
    if idx == 29 { return "content-location" }
    if idx == 30 { return "content-range" }
    if idx == 31 { return "content-type" }
    if idx == 32 { return "cookie" }
    if idx == 33 { return "date" }
    if idx == 34 { return "etag" }
    if idx == 35 { return "expect" }
    if idx == 36 { return "expires" }
    if idx == 37 { return "from" }
    if idx == 38 { return "host" }
    if idx == 39 { return "if-match" }
    if idx == 40 { return "if-modified-since" }
    if idx == 41 { return "if-none-match" }
    if idx == 42 { return "if-range" }
    if idx == 43 { return "if-unmodified-since" }
    if idx == 44 { return "last-modified" }
    if idx == 45 { return "link" }
    if idx == 46 { return "location" }
    if idx == 47 { return "max-forwards" }
    if idx == 48 { return "proxy-authenticate" }
    if idx == 49 { return "proxy-authorization" }
    if idx == 50 { return "range" }
    if idx == 51 { return "referer" }
    if idx == 52 { return "refresh" }
    if idx == 53 { return "retry-after" }
    if idx == 54 { return "server" }
    if idx == 55 { return "set-cookie" }
    if idx == 56 { return "strict-transport-security" }
    if idx == 57 { return "transfer-encoding" }
    if idx == 58 { return "user-agent" }
    if idx == 59 { return "vary" }
    if idx == 60 { return "via" }
    if idx == 61 { return "www-authenticate" }
    return ""
}

fn h2_static_val(idx: int) -> str {
    if idx == 2 { return "GET" }
    if idx == 3 { return "POST" }
    if idx == 4 { return "/" }
    if idx == 5 { return "/index.html" }
    if idx == 6 { return "http" }
    if idx == 7 { return "https" }
    if idx == 8 { return "200" }
    if idx == 9 { return "204" }
    if idx == 10 { return "206" }
    if idx == 11 { return "304" }
    if idx == 12 { return "400" }
    if idx == 13 { return "404" }
    if idx == 14 { return "500" }
    if idx == 16 { return "gzip, deflate" }
    return ""
}

// `hpack_dyn_meta` layout (exclusively owned by H2ReaderCtx):
//   [0]=max_size(4096), [1]=cur_size, [2]=head_idx, [3]=tail_idx, [4]=buf_used,
//   [8 + k*4 .. +3] = noff, nlen, voff, vlen for logical entry k mod 128
fn h2_dyn_evict_to(mut rctx: H2ReaderCtx, target_max: int) -> int {
    mut head = rctx.hpack_dyn_meta[2]
    let tail = rctx.hpack_dyn_meta[3]
    while head < tail && rctx.hpack_dyn_meta[1] > target_max {
        let slot = (head & 127) * 4 + 8
        let esz = rctx.hpack_dyn_meta[slot + 1] + rctx.hpack_dyn_meta[slot + 3] + 32
        rctx.hpack_dyn_meta[1] = rctx.hpack_dyn_meta[1] - esz
        head += 1
    }
    rctx.hpack_dyn_meta[2] = head
    return 0
}

fn h2_dyn_compact(mut rctx: H2ReaderCtx) -> int {
    let head = rctx.hpack_dyn_meta[2]
    let tail = rctx.hpack_dyn_meta[3]
    mut wp = 0
    mut i = head
    while i < tail {
        let slot = (i & 127) * 4 + 8
        let noff = rctx.hpack_dyn_meta[slot]
        let nlen = rctx.hpack_dyn_meta[slot + 1]
        let voff = rctx.hpack_dyn_meta[slot + 2]
        let vlen = rctx.hpack_dyn_meta[slot + 3]
        if nlen > 0 && noff != wp {
            buf_copy(rctx.hpack_dyn_buf, wp, rctx.hpack_dyn_buf, noff, nlen)
        }
        rctx.hpack_dyn_meta[slot] = wp
        wp += nlen
        if vlen > 0 && voff != wp {
            buf_copy(rctx.hpack_dyn_buf, wp, rctx.hpack_dyn_buf, voff, vlen)
        }
        rctx.hpack_dyn_meta[slot + 2] = wp
        wp += vlen
        i += 1
    }
    rctx.hpack_dyn_meta[4] = wp
    return 0
}

fn h2_dyn_insert(mut rctx: H2ReaderCtx, nbuf: u8_buf, noff: int, nlen: int, vlen: int) -> int {
    let esz = nlen + vlen + 32
    let max_sz = rctx.hpack_dyn_meta[0]
    if esz > max_sz {
        h2_dyn_evict_to(rctx, 0)
        return 0
    }
    h2_dyn_evict_to(rctx, max_sz - esz)
    if rctx.hpack_dyn_meta[3] - rctx.hpack_dyn_meta[2] >= 120 {
        let head = rctx.hpack_dyn_meta[2]
        let slot = (head & 127) * 4 + 8
        let osz = rctx.hpack_dyn_meta[slot + 1] + rctx.hpack_dyn_meta[slot + 3] + 32
        rctx.hpack_dyn_meta[1] = rctx.hpack_dyn_meta[1] - osz
        rctx.hpack_dyn_meta[2] = head + 1
    }
    if rctx.hpack_dyn_meta[4] + nlen + vlen > 4096 {
        h2_dyn_compact(rctx)
        if rctx.hpack_dyn_meta[4] + nlen + vlen > 4096 { return 0 }
    }
    let bu = rctx.hpack_dyn_meta[4]
    if nlen > 0 { buf_copy(rctx.hpack_dyn_buf, bu, nbuf, noff, nlen) }
    if vlen > 0 { buf_copy(rctx.hpack_dyn_buf, bu + nlen, nbuf, noff + nlen, vlen) }
    let tail = rctx.hpack_dyn_meta[3]
    let slot = (tail & 127) * 4 + 8
    rctx.hpack_dyn_meta[slot] = bu
    rctx.hpack_dyn_meta[slot + 1] = nlen
    rctx.hpack_dyn_meta[slot + 2] = bu + nlen
    rctx.hpack_dyn_meta[slot + 3] = vlen
    rctx.hpack_dyn_meta[3] = tail + 1
    rctx.hpack_dyn_meta[4] = bu + nlen + vlen
    rctx.hpack_dyn_meta[1] = rctx.hpack_dyn_meta[1] + esz
    return 0
}

fn h2_hpack_read_int(src: u8_buf, pos: int, end: int, prefix_bits: int, mut out_pair: i64_buf) -> int {
    if pos >= end { return -1 }
    let mask = (1 << prefix_bits) - 1
    mut val = src[pos] & mask
    mut p = pos + 1
    if val < mask {
        out_pair[0] = val
        out_pair[1] = p
        return 0
    }
    mut m = 0
    while p < end {
        let b = src[p] & 255
        p += 1
        val += (b & 127) << m
        m += 7
        if (b & 128) == 0 {
            out_pair[0] = val
            out_pair[1] = p
            return 0
        }
        if m > 28 { return -1 }
    }
    return -1
}

fn h2_hpack_write_int(mut dst: u8_buf, p: int, prefix_mask: int, prefix_bits: int, val: int) -> int {
    let max_p = (1 << prefix_bits) - 1
    if val < max_p {
        dst[p] = prefix_mask + val
        return p + 1
    }
    dst[p] = prefix_mask + max_p
    mut rem = val - max_p
    mut q = p + 1
    while rem >= 128 {
        dst[q] = (rem & 127) + 128
        rem = rem >> 7
        q += 1
    }
    dst[q] = rem
    return q + 1
}

fn h2_hpack_write_str(mut dst: u8_buf, p: int, s: str) -> int {
    let sl = len(s)
    mut q = h2_hpack_write_int(dst, p, 0, 7, sl)
    if sl > 0 { q += u8_write_str(dst, q, s) }
    return q
}

fn h2_hpack_read_str(
    rctx: H2ReaderCtx,
    src: u8_buf,
    pos: int,
    end: int,
    mut dst: u8_buf,
    dst_off: int,
    dst_cap: int,
    mut out_pair: i64_buf
) -> int {
    if pos >= end { return -1 }
    let is_huff = (src[pos] >> 7) & 1
    if h2_hpack_read_int(src, pos, end, 7, out_pair) != 0 { return -1 }
    let slen = out_pair[0]
    let dpos = out_pair[1]
    if slen < 0 || dpos + slen > end { return -1 }
    mut out_len = slen
    if is_huff != 0 {
        out_len = h2_huffman_decode(rctx.huff_trie, src, dpos, slen, dst, dst_off, dst_cap)
        if out_len < 0 { return -1 }
    } else {
        if slen > dst_cap { return http_err_cap() }
        if slen > 0 { buf_copy(dst, dst_off, src, dpos, slen) }
    }
    out_pair[0] = out_len
    out_pair[1] = dpos + slen
    return 0
}

fn h2_hpack_encode_req(
    conn: Http2Conn,
    method: int,
    path: str,
    mut dst: u8_buf,
    off: int
) -> int {
    mut p = off
    if method == 1 {
        dst[p] = 130; p += 1
    } else if method == 2 {
        dst[p] = 131; p += 1
    } else {
        dst[p] = 2; p += 1
        if method == 3 { p = h2_hpack_write_str(dst, p, "PUT") }
        else if method == 4 { p = h2_hpack_write_str(dst, p, "DELETE") }
        else if method == 5 { p = h2_hpack_write_str(dst, p, "HEAD") }
        else if method == 7 { p = h2_hpack_write_str(dst, p, "OPTIONS") }
        else if method == 8 { p = h2_hpack_write_str(dst, p, "TRACE") }
        else if method == 9 { p = h2_hpack_write_str(dst, p, "CONNECT") }
        else { p = h2_hpack_write_str(dst, p, "PATCH") }
    }
    if conn.is_tls != 0 { dst[p] = 135 } else { dst[p] = 134 }
    p += 1
    if http_has_ctl_or_sp(path) != 0 || http_has_ctl_or_sp(conn.host) != 0 { return http_err_proto() }
    if path == "/" || len(path) == 0 {
        dst[p] = 132; p += 1
    } else {
        if p + 8 + len(path) > len(dst) { return http_err_cap() }
        dst[p] = 4; p += 1
        p = h2_hpack_write_str(dst, p, path)
    }
    if p + 8 + len(conn.host) > len(dst) { return http_err_cap() }
    dst[p] = 1; p += 1
    if (conn.is_tls == 0 && conn.port == 80) || (conn.is_tls != 0 && conn.port == 443) {
        p = h2_hpack_write_str(dst, p, conn.host)
    } else {
        let ap = len(conn.host)
        mut plen = 1
        mut pv = conn.port
        if pv >= 10 {
            plen = 0
            while pv > 0 { plen += 1; pv = pv / 10 }
        }
        let w = ap + 1 + plen
        if p + 4 + w > len(dst) { return http_err_cap() }
        p = h2_hpack_write_int(dst, p, 0, 7, w)
        if ap > 0 { p += u8_write_str(dst, p, conn.host) }
        dst[p] = 58
        p += 1
        p += u8_write_int(dst, p, conn.port)
    }
    return p - off
}

fn http_append_custom_hdrs_wire(
    custom: u8_buf,
    clen: int,
    mut dst: u8_buf,
    pos: int,
    cap: int,
    is_qpack: int
) -> int {
    if clen <= 0 { return pos }
    mut p = pos
    mut ls = 0
    while ls < clen {
        mut le = ls
        while le < clen && custom[le] != 10 { le += 1 }
        mut lend = le
        if lend > ls && custom[lend - 1] == 13 { lend -= 1 }
        mut colon = ls
        while colon < lend && custom[colon] != 58 { colon += 1 }
        if colon > ls && colon < lend {
            let nlen = colon - ls
            mut vs = colon + 1
            while vs < lend && (custom[vs] == 32 || custom[vs] == 9) { vs += 1 }
            let vlen = lend - vs
            if p + nlen + vlen + 16 > cap { return http_err_cap() }
            if is_qpack != 0 {
                p = h2_hpack_write_int(dst, p, 32, 3, nlen)
            } else {
                dst[p] = 0
                p += 1
                p = h2_hpack_write_int(dst, p, 0, 7, nlen)
            }
            mut k = 0
            while k < nlen {
                mut b = custom[ls + k] & 255
                if b >= 65 && b <= 90 { b += 32 }
                dst[p + k] = b
                k += 1
            }
            p += nlen
            p = h2_hpack_write_int(dst, p, 0, 7, vlen)
            if vlen > 0 { buf_copy(dst, p, custom, vs, vlen) }
            p += vlen
        }
        ls = le + 1
    }
    return p
}

fn h2_decode_slot_hdr_entry(
    mut st: Http2State,
    slot: int,
    ha_base: int,
    max_hdrs: int,
    cur_used: int,
    nlen: int,
    vlen: int
) -> int {
    let sm = slot * 8
    let noff = ha_base + cur_used
    let voff = noff + nlen
    if nlen == 7 && u8_eq(st.hdr_arena, noff, 7, ":status") != 0 {
        let code = http_parse_uint(st.hdr_arena, voff, vlen)
        if code > 0 { st.stream_meta[sm + 2] = code }
    }
    let hc = st.stream_meta[sm + 5]
    if hc < max_hdrs {
        let hs = (slot * max_hdrs + hc) * 4
        st.hdr_spans[hs] = noff
        st.hdr_spans[hs + 1] = nlen
        st.hdr_spans[hs + 2] = voff
        st.hdr_spans[hs + 3] = vlen
        st.stream_meta[sm + 5] = hc + 1
    }
    st.stream_meta[sm + 6] = cur_used + nlen + vlen
    return 0
}

// args: [0]=sid, [1]=hstart, [2]=htot, [3]=max_hdrs, [4]=end_stream
fn h2_decode_headers_locked(mut st: Http2State, mut rctx: H2ReaderCtx, src: u8_buf, max_streams: int) -> int {
    let sid = rctx.args[0]
    mut slot = -1
    mut si = 0
    while si < max_streams {
        if st.stream_meta[si * 8] == 1 && st.stream_meta[si * 8 + 1] == sid {
            slot = si
            break
        }
        si += 1
    }
    if slot < 0 { return 0 }

    let sm = slot * 8
    let max_hdrs = rctx.args[3]
    let ha_cap = max_hdrs * 128
    let ha_base = slot * ha_cap
    mut p = rctx.args[1]
    let end = p + rctx.args[2]
    mut pr = rctx.pr_tmp
    mut sr = rctx.sr_tmp

    mut err = 0
    while p < end {
        let b = src[p] & 255
        if (b & 128) != 0 {
            if h2_hpack_read_int(src, p, end, 7, pr) != 0 { err = http_err_proto(); break }
            let idx = pr[0]
            p = pr[1]
            if idx <= 0 { err = http_err_proto(); break }
            let cur_used = st.stream_meta[sm + 6]
            mut nlen = 0
            mut vlen = 0
            if idx <= 61 {
                let sn = h2_static_name(idx)
                let sv = h2_static_val(idx)
                nlen = len(sn)
                vlen = len(sv)
                if cur_used + nlen + vlen > ha_cap { err = http_err_cap(); break }
                if nlen > 0 { let _wn = u8_write_str(st.hdr_arena, ha_base + cur_used, sn) }
                if vlen > 0 { let _wv = u8_write_str(st.hdr_arena, ha_base + cur_used + nlen, sv) }
            } else {
                let di = idx - 62
                let dcnt = rctx.hpack_dyn_meta[3] - rctx.hpack_dyn_meta[2]
                if di >= dcnt { err = http_err_proto(); break }
                let dslot = ((rctx.hpack_dyn_meta[3] - 1 - di) & 127) * 4 + 8
                nlen = rctx.hpack_dyn_meta[dslot + 1]
                vlen = rctx.hpack_dyn_meta[dslot + 3]
                if cur_used + nlen + vlen > ha_cap { err = http_err_cap(); break }
                if nlen > 0 { buf_copy(st.hdr_arena, ha_base + cur_used, rctx.hpack_dyn_buf, rctx.hpack_dyn_meta[dslot], nlen) }
                if vlen > 0 { buf_copy(st.hdr_arena, ha_base + cur_used + nlen, rctx.hpack_dyn_buf, rctx.hpack_dyn_meta[dslot + 2], vlen) }
            }
            h2_decode_slot_hdr_entry(st, slot, ha_base, max_hdrs, cur_used, nlen, vlen)
        } else if (b & 224) == 32 {
            if h2_hpack_read_int(src, p, end, 5, pr) != 0 { err = http_err_proto(); break }
            let nsz = pr[0]
            if nsz < 0 || nsz > 4096 || st.stream_meta[sm + 2] > 0 { err = http_err_proto(); break }
            rctx.hpack_dyn_meta[0] = nsz
            h2_dyn_evict_to(rctx, nsz)
            p = pr[1]
        } else {
            let inc_idx = (b & 64) != 0
            mut pbits = 4
            if inc_idx { pbits = 6 }
            if h2_hpack_read_int(src, p, end, pbits, pr) != 0 { err = http_err_proto(); break }
            let nidx = pr[0]
            p = pr[1]
            let cur_used = st.stream_meta[sm + 6]
            mut nlen = 0
            if nidx == 0 {
                if h2_hpack_read_str(rctx, src, p, end, st.hdr_arena, ha_base + cur_used, ha_cap - cur_used, sr) != 0 { err = http_err_proto(); break }
                nlen = sr[0]
                p = sr[1]
            } else if nidx <= 61 {
                let sn = h2_static_name(nidx)
                nlen = len(sn)
                if cur_used + nlen > ha_cap { err = http_err_cap(); break }
                if nlen > 0 { let _wn = u8_write_str(st.hdr_arena, ha_base + cur_used, sn) }
            } else {
                let di = nidx - 62
                let dcnt = rctx.hpack_dyn_meta[3] - rctx.hpack_dyn_meta[2]
                if di >= dcnt { err = http_err_proto(); break }
                let dslot = ((rctx.hpack_dyn_meta[3] - 1 - di) & 127) * 4 + 8
                nlen = rctx.hpack_dyn_meta[dslot + 1]
                if cur_used + nlen > ha_cap { err = http_err_cap(); break }
                if nlen > 0 { buf_copy(st.hdr_arena, ha_base + cur_used, rctx.hpack_dyn_buf, rctx.hpack_dyn_meta[dslot], nlen) }
            }
            if h2_hpack_read_str(rctx, src, p, end, st.hdr_arena, ha_base + cur_used + nlen, ha_cap - cur_used - nlen, sr) != 0 { err = http_err_proto(); break }
            let vlen = sr[0]
            p = sr[1]
            if inc_idx {
                h2_dyn_insert(rctx, st.hdr_arena, ha_base + cur_used, nlen, vlen)
            }
            h2_decode_slot_hdr_entry(st, slot, ha_base, max_hdrs, cur_used, nlen, vlen)
        }
    }

    if err != 0 {
        st.stream_meta[sm] = 3
        st.stream_meta[sm + 3] = err
        http_ring_push(st.done_q, slot)
        return 1
    }
    if rctx.args[4] == 0 && st.stream_meta[sm + 2] >= 100 && st.stream_meta[sm + 2] < 200 && st.stream_meta[sm + 2] != 101 {
        // Ignore RFC 9113 1xx informational headers (100 Continue, 103 Early Hints); keep stream open for final headers
        st.stream_meta[sm + 2] = 0
        st.stream_meta[sm + 5] = 0
        st.stream_meta[sm + 6] = 0
        return 0
    }
    if rctx.args[4] != 0 {
        st.stream_meta[sm] = 2
        http_ring_push(st.done_q, slot)
        return 1
    }
    return 0
}

fn h2_wire_write_raw(conn: Http2Conn, mut buf: u8_buf, off: int, n: int) -> int {
    mut sent = 0
    while sent < n {
        if atomic_load(conn.stop_flag) != 0 { return http_err_cancelled() }
        mut wn = 0
        if conn.tls > 0 {
            wn = conn.tls_io_mu.lock(m => io_tls_net(conn.tls, 2, buf, off + sent, n - sent, 2000))
        } else {
            wn = io_net_write(conn.fd, buf, off + sent, n - sent, 2000)
        }
        if wn > 0 { sent += wn }
        else if wn != -60 { return http_err_write() }
    }
    return sent
}

fn h2_wire_write_frame(
    conn: Http2Conn,
    ftype: int,
    flags: int,
    sid: int,
    payload: u8_buf,
    poff: int,
    plen: int
) -> int {
    if plen < 0 || plen > 16777215 || poff < 0 { return http_err_cap() }
    let meta_a = (plen << 16) + ((flags & 255) << 8) + (ftype & 255)
    let meta_b = (poff << 32) + (sid & 2147483647)
    return conn.write_mu.lock(tx_buf => {
        let len_p = meta_a >> 16
        mut rc = http_err_cap()
        if 9 + len_p <= len(tx_buf) {
            h2_write_u24_be(tx_buf, 0, len_p)
            tx_buf[3] = meta_a & 255
            tx_buf[4] = (meta_a >> 8) & 255
            h2_write_u32_be(tx_buf, 5, meta_b & 2147483647)
            if len_p > 0 {
                buf_copy(tx_buf, 9, payload, meta_b >> 32, len_p)
            }
            rc = h2_wire_write_raw(conn, tx_buf, 0, 9 + len_p)
        }
        rc
    })
}

fn h2_wire_write_u32_frame(conn: Http2Conn, ftype: int, flags: int, sid: int, val: int) -> int {
    let meta_a = ((flags & 255) << 8) + (ftype & 255)
    return conn.write_mu.lock(tx_buf => {
        mut rc = http_err_cap()
        if 13 <= len(tx_buf) {
            h2_write_u24_be(tx_buf, 0, 4)
            tx_buf[3] = meta_a & 255
            tx_buf[4] = (meta_a >> 8) & 255
            h2_write_u32_be(tx_buf, 5, sid)
            h2_write_u32_be(tx_buf, 9, val)
            rc = h2_wire_write_raw(conn, tx_buf, 0, 13)
        }
        rc
    })
}

fn h2_wire_read_exact(conn: Http2Conn, mut buf: u8_buf, off: int, need: int, mut pfd: u8_buf) -> int {
    mut got = 0
    while got < need {
        if atomic_load(conn.stop_flag) != 0 { return http_err_cancelled() }
        mut nr = 0
        if conn.tls > 0 {
            nr = conn.tls_io_mu.lock(m => io_tls_net(conn.tls, 1, buf, off + got, need - got, 1))
            if nr == -60 {
                let _pr = io_poll(pfd, 1, 5)
            }
        } else {
            nr = io_net_read(conn.fd, buf, off + got, need - got, 10)
        }
        if nr > 0 {
            got += nr
        } else if nr == 0 {
            return 0
        } else if nr != -60 {
            return http_err_read()
        }
    }
    return got
}

// An entry is free once its slot is closed or serves another stream.
fn h2_sid_map_put_locked(mut st: Http2State, max_streams: int, sid: int, slot: int) -> int {
    let cap = st.sid_mask + 1
    mut idx = (sid >> 1) & st.sid_mask
    mut steps = 0
    while steps < cap {
        let k = st.sid_map[idx * 2]
        let old_slot = st.sid_map[idx * 2 + 1]
        if k == 0 || k == sid || old_slot < 0 || old_slot >= max_streams || st.stream_meta[old_slot * 8] != 1 || st.stream_meta[old_slot * 8 + 1] != k {
            st.sid_map[idx * 2] = sid
            st.sid_map[idx * 2 + 1] = slot
            return 0
        }
        idx = (idx + 1) & st.sid_mask
        steps += 1
    }
    return -1
}

fn h2_find_slot_by_sid_locked(st: Http2State, max_streams: int, sid: int) -> int {
    if sid <= 0 { return -1 }
    let cap = st.sid_mask + 1
    mut idx = (sid >> 1) & st.sid_mask
    mut steps = 0
    while steps < cap {
        let k = st.sid_map[idx * 2]
        if k == 0 { return -1 }
        if k == sid {
            let slot = st.sid_map[idx * 2 + 1]
            if slot >= 0 && slot < max_streams && st.stream_meta[slot * 8] == 1 && st.stream_meta[slot * 8 + 1] == sid {
                return slot
            }
            return -1
        }
        idx = (idx + 1) & st.sid_mask
        steps += 1
    }
    return -1
}

fn h2_fail_all_open_locked(mut st: Http2State, max_streams: int, err: int) -> int {
    st.meta[0] = 0
    st.meta[7] = err
    mut woken = 0
    mut i = 0
    while i < max_streams {
        let sm = i * 8
        if st.stream_meta[sm] == 1 {
            st.stream_meta[sm] = 3
            st.stream_meta[sm + 3] = err
            http_ring_push(st.done_q, i)
            woken += 1
        }
        i += 1
    }
    return woken
}

fn h2_send_window_update(conn: Http2Conn, sid: int, inc: int) -> int {
    return h2_wire_write_u32_frame(conn, 8, 0, sid, inc)
}

fn h2_handle_headers_payload(conn: Http2Conn, mut rctx: H2ReaderCtx, sid: int, flags: int, hlen: int) -> int {
    mut poff = 0
    mut pad = 0
    if (flags & 8) != 0 {
        if hlen < 1 { return http_err_proto() }
        pad = rctx.rx_buf[0] & 255
        poff += 1
    }
    if (flags & 32) != 0 {
        poff += 5
    }
    mut frag_len = hlen - poff - pad
    if frag_len < 0 { return http_err_proto() }
    mut hbuf = rctx.rx_buf
    mut htot = frag_len
    mut hstart = poff

    if (flags & 4) == 0 {
        // One for the connection: a peer can send any number of split blocks
        if len(rctx.hdr_buf) == 0 { rctx.hdr_buf = u8_buf(65536) }
        mut big = rctx.hdr_buf
        if frag_len > 0 { buf_copy(big, 0, rctx.rx_buf, poff, frag_len) }
        mut done_hdr = 0
        mut cont_cnt = 0
        while done_hdr == 0 {
            cont_cnt += 1
            if cont_cnt > 16 { return http_err_proto() }
            if h2_wire_read_exact(conn, rctx.rx_buf, 0, 9, rctx.pfd) <= 0 { return http_err_read() }
            let clen = h2_read_u24_be(rctx.rx_buf, 0)
            let ctype = rctx.rx_buf[3] & 255
            let cflags = rctx.rx_buf[4] & 255
            let csid = h2_read_u32_be(rctx.rx_buf, 5) & 2147483647
            if ctype != 9 || csid != sid || clen > len(rctx.rx_buf) { return http_err_proto() }
            if clen == 0 && (cflags & 4) == 0 { return http_err_proto() }
            if clen > 0 {
                if h2_wire_read_exact(conn, rctx.rx_buf, 0, clen, rctx.pfd) <= 0 { return http_err_read() }
                if htot + clen > len(big) { return http_err_cap() }
                buf_copy(big, htot, rctx.rx_buf, 0, clen)
                htot += clen
            }
            if (cflags & 4) != 0 { done_hdr = 1 }
        }
        hbuf = big
        hstart = 0
    }

    rctx.args[0] = sid
    rctx.args[1] = hstart
    rctx.args[2] = htot
    rctx.args[3] = conn.max_hdrs
    rctx.args[4] = flags & 1
    let ms = conn.max_streams
    let notify = conn.state.lock(st => h2_decode_headers_locked(st, rctx, hbuf, ms))
    if notify > 0 {
        let _inc = atomic_add(conn.done_cnt, 1)
    }
    return 0
}

fn h2_append_data_locked(
    mut st: Http2State,
    max_streams: int,
    resp_cap: int,
    mut rctx: H2ReaderCtx
) -> int {
    let sid = rctx.args[0]
    let poff = rctx.args[1]
    let plen = rctx.args[2]
    let end_stream = rctx.args[3]
    let slot = h2_find_slot_by_sid_locked(st, max_streams, sid)
    if slot < 0 {
        rctx.args[4] = 0
        return -1
    }

    let sm = slot * 8
    let cur_bl = st.stream_meta[sm + 4]
    let is_strm = st.stream_meta[sm + 7]
    if is_strm != 0 {
        let space = resp_cap - cur_bl
        if space <= 0 && plen > 0 {
            rctx.args[4] = -2
            return slot
        }
        mut take = plen
        if take > space { take = space }
        if take > 0 {
            buf_copy(st.body_arena, slot * resp_cap + cur_bl, rctx.rx_buf, poff, take)
            st.stream_meta[sm + 4] = cur_bl + take
            rctx.args[1] = poff + take
            rctx.args[2] = plen - take
        }
        if take < plen {
            rctx.args[4] = -2
            return slot
        }
        if end_stream != 0 {
            st.stream_meta[sm] = 2
            http_ring_push(st.done_q, slot)
            rctx.args[4] = 1
        } else {
            rctx.args[4] = 0
        }
        return slot
    }

    if cur_bl + plen > resp_cap {
        st.stream_meta[sm] = 3
        st.stream_meta[sm + 3] = http_err_cap()
        http_ring_push(st.done_q, slot)
        rctx.args[4] = 1
        return slot
    }
    if plen > 0 {
        buf_copy(st.body_arena, slot * resp_cap + cur_bl, rctx.rx_buf, poff, plen)
        st.stream_meta[sm + 4] = cur_bl + plen
    }
    if end_stream != 0 {
        st.stream_meta[sm] = 2
        http_ring_push(st.done_q, slot)
        rctx.args[4] = 1
    } else {
        rctx.args[4] = 0
    }
    return slot
}

fn h2_handle_data_payload(conn: Http2Conn, mut rctx: H2ReaderCtx, sid: int, flags: int, dlen: int) -> int {
    mut poff = 0
    mut pad = 0
    if (flags & 8) != 0 {
        if dlen < 1 { return http_err_proto() }
        pad = rctx.rx_buf[0] & 255
        poff += 1
    }
    let plen = dlen - poff - pad
    if plen < 0 { return http_err_proto() }

    rctx.args[0] = sid
    rctx.args[1] = poff
    rctx.args[2] = plen
    rctx.args[3] = flags & 1
    rctx.args[4] = 0
    let ms = conn.max_streams
    let rcap = conn.resp_cap
    mut slot = -1
    while 1 {
        slot = conn.state.lock(st => h2_append_data_locked(st, ms, rcap, rctx))
        if rctx.args[4] == -2 {
            if atomic_load(conn.stop_flag) != 0 { return http_err_cancelled() }
            io_sleep(1)
        } else {
            if rctx.args[4] > 0 {
                let _inc = atomic_add(conn.done_cnt, 1)
            }
            break
        }
    }

    if dlen > 0 {
        rctx.unacked[0] = rctx.unacked[0] + dlen
        if rctx.unacked[0] >= 32768 {
            let inc0 = rctx.unacked[0]
            rctx.unacked[0] = 0
            let _wc = h2_send_window_update(conn, 0, inc0)
        }
        if slot >= 0 {
            if (flags & 1) != 0 {
                rctx.unacked[1 + slot] = 0
            } else {
                rctx.unacked[1 + slot] = rctx.unacked[1 + slot] + dlen
                if rctx.unacked[1 + slot] >= 32768 {
                    let incs = rctx.unacked[1 + slot]
                    rctx.unacked[1 + slot] = 0
                    let _ws = h2_send_window_update(conn, sid, incs)
                }
            }
        }
    }
    return 0
}

fn h2_apply_settings_locked(mut st: Http2State, rx_buf: u8_buf, flen: int) -> int {
    mut sp = 0
    while sp + 6 <= flen {
        let id = ((rx_buf[sp] & 255) << 8) + (rx_buf[sp + 1] & 255)
        let val = h2_read_u32_be(rx_buf, sp + 2)
        if id == 4 { st.meta[4] = val }
        else if id == 5 && val >= 16384 && val <= 65536 { st.meta[5] = val }
        sp += 6
    }
    return st.meta[5]
}

fn h2_goaway_locked(mut st: Http2State, max_streams: int, last_id: int) -> int {
    st.meta[6] = last_id
    st.meta[0] = 0
    mut woken = 0
    mut i = 0
    while i < max_streams {
        let sm = i * 8
        if st.stream_meta[sm] == 1 && st.stream_meta[sm + 1] > last_id {
            st.stream_meta[sm] = 3
            st.stream_meta[sm + 3] = http_err_read()
            http_ring_push(st.done_q, i)
            woken += 1
        }
        i += 1
    }
    return woken
}

fn h2_reader_loop(conn: Http2Conn) -> int {
    mut pfd = u8_buf(8)
    pfd[0] = conn.fd & 255
    pfd[1] = (conn.fd >> 8) & 255
    pfd[2] = (conn.fd >> 16) & 255
    pfd[3] = (conn.fd >> 24) & 255
    pfd[4] = 1
    mut hdm = i64_buf(520)
    hdm[0] = 4096
    mut rctx = H2ReaderCtx {
        rx_buf: u8_buf(65536),
        hpack_dyn_buf: u8_buf(4096),
        hpack_dyn_meta: hdm,
        huff_trie: h2_huff_init_trie(),
        pfd: pfd,
        unacked: i64_buf(conn.max_streams + 2),
        args: i64_buf(8),
        pr_tmp: i64_buf(4),
        sr_tmp: i64_buf(4),
        wu_pl: u8_buf(8),
        hdr_buf: u8_buf(0)
    }

    mut dummy = u8_buf(8)
    let ms = conn.max_streams
    while atomic_load(conn.stop_flag) == 0 {
        let hr = h2_wire_read_exact(conn, rctx.rx_buf, 0, 9, rctx.pfd)
        if hr <= 0 { break }
        let flen = h2_read_u24_be(rctx.rx_buf, 0)
        let ftype = rctx.rx_buf[3] & 255
        let fflags = rctx.rx_buf[4] & 255
        let sid = h2_read_u32_be(rctx.rx_buf, 5) & 2147483647
        if flen > len(rctx.rx_buf) { break }
        if flen > 0 {
            let pr = h2_wire_read_exact(conn, rctx.rx_buf, 0, flen, rctx.pfd)
            if pr <= 0 { break }
        }

        if ftype == 4 {
            if (fflags & 1) == 0 {
                let rxb = rctx.rx_buf
                let pmf = conn.state.lock(st => h2_apply_settings_locked(st, rxb, flen))
                if pmf >= 16384 { atomic_store(conn.peer_max_frame, pmf) }
                let _ack = h2_wire_write_frame(conn, 4, 1, 0, dummy, 0, 0)
            }
        } else if ftype == 5 {
            mut poff = 0
            if (fflags & 8) != 0 && flen > 0 { poff = 1 }
            if flen < poff + 4 { break }
            let psid = h2_read_u32_be(rctx.rx_buf, poff) & 2147483647
            if (fflags & 4) == 0 {
                mut p_done = 0
                mut p_cont = 0
                while p_done == 0 {
                    p_cont += 1
                    if p_cont > 16 { break }
                    if h2_wire_read_exact(conn, rctx.rx_buf, 0, 9, rctx.pfd) <= 0 { break }
                    let clen = h2_read_u24_be(rctx.rx_buf, 0)
                    let ctype = rctx.rx_buf[3] & 255
                    let cflags = rctx.rx_buf[4] & 255
                    let csid = h2_read_u32_be(rctx.rx_buf, 5) & 2147483647
                    if ctype != 9 || csid != sid || clen > len(rctx.rx_buf) { break }
                    if clen == 0 && (cflags & 4) == 0 { break }
                    if clen > 0 {
                        if h2_wire_read_exact(conn, rctx.rx_buf, 0, clen, rctx.pfd) <= 0 { break }
                    }
                    if (cflags & 4) != 0 { p_done = 1 }
                }
                if p_done == 0 { break }
            }
            let _sr = h2_wire_write_u32_frame(conn, 3, 0, psid, 8)
        } else if ftype == 6 {
            if (fflags & 1) == 0 && flen == 8 {
                let _pa = h2_wire_write_frame(conn, 6, 1, 0, rctx.rx_buf, 0, 8)
            }
        } else if ftype == 1 {
            if h2_handle_headers_payload(conn, rctx, sid, fflags, flen) != 0 { break }
        } else if ftype == 0 {
            if h2_handle_data_payload(conn, rctx, sid, fflags, flen) != 0 { break }
        } else if ftype == 3 {
            let nw = conn.state.lock(st => {
                let s = h2_find_slot_by_sid_locked(st, ms, sid)
                mut woke = 0
                if s >= 0 {
                    st.stream_meta[s * 8] = 3
                    st.stream_meta[s * 8 + 3] = http_err_proto()
                    http_ring_push(st.done_q, s)
                    woke = 1
                }
                woke
            })
            if nw > 0 { let _inc = atomic_add(conn.done_cnt, nw) }
        } else if ftype == 7 {
            if flen >= 8 {
                let last_id = h2_read_u32_be(rctx.rx_buf, 0) & 2147483647
                let nw = conn.state.lock(st => h2_goaway_locked(st, ms, last_id))
                if nw > 0 { let _inc = atomic_add(conn.done_cnt, nw) }
            }
        } else if ftype == 8 {
            if flen >= 4 {
                let inc = h2_read_u32_be(rctx.rx_buf, 0) & 2147483647
                if sid == 0 {
                    conn.state.lock(st => { st.meta[3] = st.meta[3] + inc; 0 })
                }
            }
        }
    }

    let nw = conn.state.lock(st => h2_fail_all_open_locked(st, ms, http_err_read()))
    if nw > 0 {
        let _inc = atomic_add(conn.done_cnt, nw)
    }
    atomic_store(conn.reader_done, 1)
    return 0
}

fn h2_conn_invalid(host: str, port: int, is_tls: int) -> Http2Conn {
    mut dq = i64_buf(8)
    dq[2] = 4
    mut st = Http2State {
        meta: i64_buf(16),
        stream_meta: i64_buf(8),
        sid_map: i64_buf(8),
        sid_mask: 3,
        body_arena: u8_buf(1),
        hdr_arena: u8_buf(1),
        hdr_spans: i64_buf(4),
        done_q: dq
    }
    return Http2Conn {
        host: host, port: port, is_tls: is_tls, max_streams: 1, resp_cap: 1, max_hdrs: 1,
        fd: -1, tls: 0,
        write_mu: mutex(u8_buf(1)),
        tls_io_mu: mutex(i64_buf(4)),
        submit_mu: mutex(H2SubmitScratch { hdr_b: u8_buf(1), out_ids: i64_buf(4) }),
        state: mutex(st),
        peer_max_frame: atomic_i64(16384),
        done_cnt: atomic_i64(0),
        reader_done: atomic_i64(1),
        reader_started: atomic_i64(1),
        stop_flag: atomic_i64(1)
    }
}

fn h2_init_wire_write(fd: int, tls: int, mut buf: u8_buf, n: int) -> int {
    mut sent = 0
    while sent < n {
        mut wn = 0
        if tls > 0 { wn = io_tls_net(tls, 2, buf, sent, n - sent, 2000) }
        else { wn = io_net_write(fd, buf, sent, n - sent, 2000) }
        if wn > 0 { sent += wn }
        else if wn != -60 { return http_err_write() }
    }
    return sent
}

fn h2_ensure_reader(conn: Http2Conn) -> int {
    if atomic_cas(conn.reader_started, 0, 1) == 1 {
        let _rf = spawn h2_reader_loop(conn)
    }
    return 0
}

fn http2_finish_handshake_conn(
    host: str,
    port: int,
    is_tls: int,
    fd: int,
    tls: int,
    alpn_h2: int,
    ms: int,
    rc: int
) -> Http2Conn {
    let mh = 32
    // Send 24B preface + 27B client SETTINGS + 13B conn WINDOW_UPDATE atomically before spawning reader
    mut init_b = u8_buf(96)
    mut p = u8_write_str(init_b, 0, "PRI * HTTP/2.0")
    p = http_write_crlf(init_b, p)
    p = http_write_crlf(init_b, p)
    p += u8_write_str(init_b, p, "SM")
    p = http_write_crlf(init_b, p)
    p = http_write_crlf(init_b, p)
    // SETTINGS frame (9 + 18 = 27B)
    h2_write_u24_be(init_b, p, 18); init_b[p + 3] = 4; init_b[p + 4] = 0; h2_write_u32_be(init_b, p + 5, 0)
    p += 9
    init_b[p] = 0; init_b[p + 1] = 2; h2_write_u32_be(init_b, p + 2, 0)
    init_b[p + 6] = 0; init_b[p + 7] = 4; h2_write_u32_be(init_b, p + 8, 1048576)
    init_b[p + 12] = 0; init_b[p + 13] = 6; h2_write_u32_be(init_b, p + 14, 65536)
    p += 18
    // WINDOW_UPDATE sid=0 inc=983040 (9 + 4 = 13B)
    h2_write_u24_be(init_b, p, 4); init_b[p + 3] = 8; init_b[p + 4] = 0; h2_write_u32_be(init_b, p + 5, 0)
    h2_write_u32_be(init_b, p + 9, 983040)
    p += 13
    if h2_init_wire_write(fd, tls, init_b, p) < 0 {
        http_close_conn(fd, tls)
        return h2_conn_invalid(host, port, is_tls)
    }

    mut m = i64_buf(16)
    m[0] = 1
    m[1] = alpn_h2
    m[2] = 1
    m[3] = 65535
    m[4] = 65535
    m[5] = 16384
    m[6] = 2147483647
    let qcap = ms * 2 + 4
    mut dq = i64_buf(qcap + 4)
    dq[2] = qcap
    mut scap = 4
    while scap < ms * 2 { scap = scap * 2 }
    mut st = Http2State {
        meta: m,
        stream_meta: i64_buf(ms * 8),
        sid_map: i64_buf(scap * 2),
        sid_mask: scap - 1,
        body_arena: u8_buf(ms * rc),
        hdr_arena: u8_buf(ms * mh * 128),
        hdr_spans: i64_buf(ms * mh * 4),
        done_q: dq
    }

    return Http2Conn {
        host: host, port: port, is_tls: is_tls, max_streams: ms, resp_cap: rc, max_hdrs: mh,
        fd: fd, tls: tls,
        write_mu: mutex(u8_buf(32768)),
        tls_io_mu: mutex(i64_buf(4)),
        submit_mu: mutex(H2SubmitScratch { hdr_b: u8_buf(2048), out_ids: i64_buf(4) }),
        state: mutex(st),
        peer_max_frame: atomic_i64(16384),
        done_cnt: atomic_i64(0),
        reader_done: atomic_i64(0),
        reader_started: atomic_i64(0),
        stop_flag: atomic_i64(0)
    }
}

pub fn http2_connect(
    host: str,
    port: int,
    is_tls: int,
    tls_ctx: int,
    max_streams: int,
    resp_cap: int
) -> Http2Conn {
    mut ms = max_streams
    if ms < 4 { ms = 4 }
    mut rc = resp_cap
    if rc < 1024 { rc = 1024 }

    let fd = io_net_dial(host, port, 5000)
    if fd < 0 { return h2_conn_invalid(host, port, is_tls) }

    mut tls = 0
    mut alpn_h2 = 0
    if is_tls != 0 {
        if tls_ctx <= 0 { io_close(fd); return h2_conn_invalid(host, port, is_tls) }
        tls = io_tls_start(tls_ctx, fd, host)
        if tls <= 0 { io_close(fd); return h2_conn_invalid(host, port, is_tls) }
        let _ar = io_tls_alpn(tls, "h2")
        mut dummy = u8_buf(8)
        if io_tls_net(tls, 0, dummy, 0, 0, 5000) != 1 {
            io_tls_free(tls); io_close(fd); return h2_conn_invalid(host, port, is_tls)
        }
        if io_tls_proto(tls) == "h2" { alpn_h2 = 1 }
    }

    return http2_finish_handshake_conn(host, port, is_tls, fd, tls, alpn_h2, ms, rc)
}

pub fn http2_connect_alpn_probe(
    host: str,
    port: int,
    tls_ctx: int,
    max_streams: int,
    resp_cap: int,
    timeout_ms: int,
    mut probe_out: i64_buf
) -> Http2Conn {
    probe_out[0] = 0
    probe_out[1] = -1
    probe_out[2] = 0

    mut ms = max_streams
    if ms < 4 { ms = 4 }
    mut rc = resp_cap
    if rc < 1024 { rc = 1024 }
    mut tmo = timeout_ms
    if tmo <= 0 { tmo = 5000 }

    let fd = io_net_dial(host, port, tmo)
    if fd < 0 { return h2_conn_invalid(host, port, 1) }
    probe_out[0] = 1

    if tls_ctx <= 0 { io_close(fd); return h2_conn_invalid(host, port, 1) }
    let tls = io_tls_start(tls_ctx, fd, host)
    if tls <= 0 { io_close(fd); return h2_conn_invalid(host, port, 1) }
    let _ar = io_tls_alpn(tls, "h2")
    mut dummy = u8_buf(8)
    if io_tls_net(tls, 0, dummy, 0, 0, tmo) != 1 {
        io_tls_free(tls)
        io_close(fd)
        return h2_conn_invalid(host, port, 1)
    }
    if io_tls_proto(tls) != "h2" {
        probe_out[0] = 2
        probe_out[1] = fd
        probe_out[2] = tls
        return h2_conn_invalid(host, port, 1)
    }

    return http2_finish_handshake_conn(host, port, 1, fd, tls, 1, ms, rc)
}

fn http2_connect_proxy(
    host: str,
    port: int,
    tls_ctx: int,
    max_streams: int,
    resp_cap: int,
    proxy: HttpProxyConfig
) -> Http2Conn {
    mut ms = max_streams
    if ms < 4 { ms = 4 }
    mut rc = resp_cap
    if rc < 1024 { rc = 1024 }
    if tls_ctx <= 0 { return h2_conn_invalid(host, port, 1) }

    let fd = http_proxy_connect_tunnel(proxy, host, port, 5000)
    if fd < 0 { return h2_conn_invalid(host, port, 1) }

    let tls = io_tls_start(tls_ctx, fd, host)
    if tls <= 0 { io_close(fd); return h2_conn_invalid(host, port, 1) }
    let _ar = io_tls_alpn(tls, "h2")
    mut dummy = u8_buf(8)
    if io_tls_net(tls, 0, dummy, 0, 0, 5000) != 1 {
        io_tls_free(tls); io_close(fd); return h2_conn_invalid(host, port, 1)
    }
    mut alpn_h2 = 0
    if io_tls_proto(tls) == "h2" { alpn_h2 = 1 }
    return http2_finish_handshake_conn(host, port, 1, fd, tls, alpn_h2, ms, rc)
}

fn http2_connect_alpn_probe_proxy(
    host: str,
    port: int,
    tls_ctx: int,
    max_streams: int,
    resp_cap: int,
    proxy: HttpProxyConfig,
    mut probe_out: i64_buf
) -> Http2Conn {
    probe_out[0] = 0
    probe_out[1] = -1
    probe_out[2] = 0
    mut ms = max_streams
    if ms < 4 { ms = 4 }
    mut rc = resp_cap
    if rc < 1024 { rc = 1024 }
    if tls_ctx <= 0 { return h2_conn_invalid(host, port, 1) }

    let fd = http_proxy_connect_tunnel(proxy, host, port, 5000)
    if fd < 0 { return h2_conn_invalid(host, port, 1) }
    probe_out[0] = 1

    let tls = io_tls_start(tls_ctx, fd, host)
    if tls <= 0 { io_close(fd); return h2_conn_invalid(host, port, 1) }
    let _ar = io_tls_alpn(tls, "h2")
    mut dummy = u8_buf(8)
    if io_tls_net(tls, 0, dummy, 0, 0, 5000) != 1 {
        io_tls_free(tls); io_close(fd); return h2_conn_invalid(host, port, 1)
    }
    if io_tls_proto(tls) != "h2" {
        probe_out[0] = 2
        probe_out[1] = fd
        probe_out[2] = tls
        return h2_conn_invalid(host, port, 1)
    }
    return http2_finish_handshake_conn(host, port, 1, fd, tls, 1, ms, rc)
}

pub fn http2_is_open(conn: Http2Conn) -> int {
    return conn.state.lock(st => st.meta[0])
}
pub fn http2_is_alpn_h2(conn: Http2Conn) -> int {
    return conn.state.lock(st => st.meta[1])
}

fn h2_submit_headers_locked(
    conn: Http2Conn,
    path: str,
    custom_hdrs: u8_buf,
    mfc: int,
    mut sub: H2SubmitScratch
) -> int {
    let method = mfc & 255
    let hflags = (mfc >> 8) & 255
    let custom_len = mfc >> 20
    let ms = conn.max_streams
    let rcap = conn.resp_cap
    mut out_ids = sub.out_ids
    let alloc_rc = conn.state.lock(st => {
        mut res = http_err_pool_busy()
        if st.meta[0] == 0 {
            res = http_err_read()
        } else {
            mut i = 0
            while i < ms {
                let sm = i * 8
                if st.stream_meta[sm] == 0 {
                    let sid = st.meta[2]
                    st.meta[2] = sid + 2
                    st.stream_meta[sm] = 1
                    st.stream_meta[sm + 1] = sid
                    h2_sid_map_put_locked(st, ms, sid, i)
                    st.stream_meta[sm + 2] = 0
                    st.stream_meta[sm + 3] = 0
                    st.stream_meta[sm + 4] = 0
                    st.stream_meta[sm + 5] = 0
                    st.stream_meta[sm + 6] = 0
                    st.stream_meta[sm + 7] = (mfc >> 16) & 1
                    out_ids[0] = sid
                    out_ids[1] = i
                    res = i
                    break
                }
                i += 1
            }
        }
        res
    })
    if alloc_rc < 0 { return alloc_rc }

    let slot = alloc_rc
    let sid = out_ids[0]

    mut hlen = h2_hpack_encode_req(conn, method, path, sub.hdr_b, 0)
    if custom_len > 0 && hlen >= 0 {
        hlen = http_append_custom_hdrs_wire(custom_hdrs, custom_len, sub.hdr_b, hlen, len(sub.hdr_b), 0)
    }
    if hlen < 0 {
        conn.state.lock(st => { st.stream_meta[slot * 8] = 0; 0 })
        return hlen
    }
    if h2_wire_write_frame(conn, 1, hflags, sid, sub.hdr_b, 0, hlen) < 0 {
        conn.state.lock(st => { st.stream_meta[slot * 8] = 0; 0 })
        return http_err_write()
    }
    return (sid << 16) + slot
}

fn http2_submit_core(
    conn: Http2Conn,
    method: int,
    path: str,
    body: u8_buf,
    packed_ob: int,
    custom_hdrs: u8_buf,
    custom_len: int,
    is_stream: int
) -> int {
    let body_off = packed_ob >> 24
    let body_len = packed_ob & 16777215
    let _er = h2_ensure_reader(conn)
    mut hflags = 4
    if body_len <= 0 { hflags = 5 }
    let mfc = (custom_len << 20) + ((is_stream & 1) << 16) + ((hflags & 255) << 8) + (method & 255)
    let ss = conn.submit_mu.lock(sub => h2_submit_headers_locked(conn, path, custom_hdrs, mfc, sub))
    if ss < 0 { return ss }
    let slot = ss & 65535
    let sid = ss >> 16
    if body_len > 0 {
        mut maxf = atomic_load(conn.peer_max_frame)
        if maxf < 1024 { maxf = 16384 }
        if maxf > 32750 { maxf = 32750 }
        mut sent = 0
        while sent < body_len {
            mut chunk = body_len - sent
            if chunk > maxf { chunk = maxf }
            mut dflags = 0
            if sent + chunk >= body_len { dflags = 1 }
            if h2_wire_write_frame(conn, 0, dflags, sid, body, body_off + sent, chunk) < 0 {
                conn.state.lock(st => { st.stream_meta[slot * 8] = 0; 0 })
                return http_err_write()
            }
            sent += chunk
        }
    }
    return slot
}

pub fn http2_submit(
    conn: Http2Conn,
    method: int,
    path: str,
    body: u8_buf,
    body_off: int,
    body_len: int
) -> int {
    let packed = (body_off << 24) + (body_len & 16777215)
    return http2_submit_core(conn, method, path, body, packed, body, 0, 0)
}

fn http2_submit_with_hdrs(
    conn: Http2Conn,
    method: int,
    path: str,
    body: u8_buf,
    packed_ob: int,
    ex: HttpExchange
) -> int {
    return http2_submit_core(conn, method, path, body, packed_ob, ex.custom_hdrs, ex.meta[5], 0)
}

fn http2_submit_stream_with_hdrs(
    conn: Http2Conn,
    method: int,
    path: str,
    body: u8_buf,
    packed_ob: int,
    ex: HttpExchange
) -> int {
    return http2_submit_core(conn, method, path, body, packed_ob, ex.custom_hdrs, ex.meta[5], 1)
}

pub fn http2_submit_get(conn: Http2Conn, path: str) -> int {
    mut dummy = u8_buf(1)
    return http2_submit(conn, 1, path, dummy, 0, 0)
}

pub fn http2_cancel_stream(conn: Http2Conn, slot: int) -> int {
    if slot < 0 || slot >= conn.max_streams { return -1 }
    let sid = conn.state.lock(st => {
        let sm = slot * 8
        mut out = -1
        if st.stream_meta[sm] == 1 {
            st.stream_meta[sm] = 3
            st.stream_meta[sm + 3] = http_err_cancelled()
            http_ring_push(st.done_q, slot)
            out = st.stream_meta[sm + 1]
        }
        out
    })
    if sid < 0 { return 0 }
    let _inc = atomic_add(conn.done_cnt, 1)
    let _ws = h2_wire_write_u32_frame(conn, 3, 0, sid, 8)
    return 0
}

pub fn http2_await(conn: Http2Conn, slot: int, timeout_ms: int) -> int {
    if slot < 0 || slot >= conn.max_streams { return http_err_proto() }
    let dl = clock_ns() + timeout_ms * 1000000
    mut spins = 0
    while 1 {
        let hit = conn.state.lock(st => {
            mut h = 0
            if http_ring_pop_target(st.done_q, slot) != 0 {
                st.stream_meta[slot * 8] = 4
                h = 2
            } else if st.stream_meta[slot * 8] == 4 {
                h = 1
            }
            h
        })
        if hit != 0 {
            if hit == 2 { let _dec = atomic_add(conn.done_cnt, -1) }
            return conn.state.lock(st => st.stream_meta[slot * 8 + 3])
        }
        if timeout_ms > 0 && clock_ns() >= dl { return http_err_timeout() }
        spins = http_idle_step(spins)
    }
    return http_err_proto()
}

pub fn http2_await_any(conn: Http2Conn, timeout_ms: int) -> int {
    let dl = clock_ns() + timeout_ms * 1000000
    mut spins = 0
    while 1 {
        if atomic_load(conn.done_cnt) > 0 {
            let s = conn.state.lock(st => {
                let d = http_ring_pop(st.done_q)
                if d >= 0 { st.stream_meta[d * 8] = 4 }
                d
            })
            if s >= 0 {
                let _dec = atomic_add(conn.done_cnt, -1)
                return s
            }
        }
        if atomic_load(conn.reader_done) != 0 {
            let s2 = conn.state.lock(st => {
                let d = http_ring_pop(st.done_q)
                if d >= 0 { st.stream_meta[d * 8] = 4 }
                d
            })
            if s2 >= 0 { return s2 }
            return -1
        }
        if timeout_ms > 0 && clock_ns() >= dl { return http_err_timeout() }
        spins = http_idle_step(spins)
    }
    return -1
}

pub fn http2_get(conn: Http2Conn, path: str, timeout_ms: int) -> int {
    let slot = http2_submit_get(conn, path)
    if slot < 0 { return slot }
    let _rc = http2_await(conn, slot, timeout_ms)
    return slot
}

pub fn http2_slot_status(conn: Http2Conn, slot: int) -> int {
    if slot < 0 || slot >= conn.max_streams { return -1 }
    return conn.state.lock(st => st.stream_meta[slot * 8 + 2])
}
pub fn http2_slot_err(conn: Http2Conn, slot: int) -> int {
    if slot < 0 || slot >= conn.max_streams { return http_err_proto() }
    return conn.state.lock(st => st.stream_meta[slot * 8 + 3])
}
pub fn http2_slot_body_len(conn: Http2Conn, slot: int) -> int {
    if slot < 0 || slot >= conn.max_streams { return 0 }
    return conn.state.lock(st => st.stream_meta[slot * 8 + 4])
}

pub fn http2_slot_body_eq(conn: Http2Conn, slot: int, target: str) -> int {
    if slot < 0 || slot >= conn.max_streams { return 0 }
    let rcap = conn.resp_cap
    return conn.state.lock(st => {
        let bl = st.stream_meta[slot * 8 + 4]
        mut eq = 0
        if bl == len(target) { eq = u8_eq(st.body_arena, slot * rcap, bl, target) }
        eq
    })
}

pub fn http2_slot_body_copy(conn: Http2Conn, slot: int, mut dst: u8_buf, off: int) -> int {
    if slot < 0 || slot >= conn.max_streams { return 0 }
    let rcap = conn.resp_cap
    return conn.state.lock(st => {
        let bl = st.stream_meta[slot * 8 + 4]
        if bl > 0 { buf_copy(dst, off, st.body_arena, slot * rcap, bl) }
        bl
    })
}

pub fn http2_slot_header_find(conn: Http2Conn, slot: int, lower_name: str) -> int {
    if slot < 0 || slot >= conn.max_streams { return -1 }
    let mh = conn.max_hdrs
    mut scratch = u8_buf(64)
    return conn.state.lock(st => {
        let hc = st.stream_meta[slot * 8 + 5]
        mut found = -1
        mut i = 0
        while i < hc {
            let hs = (slot * mh + i) * 4
            if http_ascii_eq_ci_buf(st.hdr_arena, st.hdr_spans[hs], st.hdr_spans[hs + 1], scratch, lower_name) != 0 {
                found = i
                break
            }
            i += 1
        }
        found
    })
}

pub fn http2_slot_header_copy(conn: Http2Conn, slot: int, hidx: int, mut dst: u8_buf, off: int) -> int {
    if slot < 0 || slot >= conn.max_streams { return -1 }
    let mh = conn.max_hdrs
    return conn.state.lock(st => {
        mut out = -1
        if hidx >= 0 && hidx < st.stream_meta[slot * 8 + 5] {
            let hs = (slot * mh + hidx) * 4
            let vlen = st.hdr_spans[hs + 3]
            if vlen > 0 { buf_copy(dst, off, st.hdr_arena, st.hdr_spans[hs + 2], vlen) }
            out = vlen
        }
        out
    })
}

pub fn http2_slot_release(conn: Http2Conn, slot: int) -> int {
    if slot < 0 || slot >= conn.max_streams { return -1 }
    let popped = conn.state.lock(st => {
        let hit = http_ring_pop_target(st.done_q, slot)
        st.stream_meta[slot * 8] = 0
        hit
    })
    if popped != 0 {
        let _dec = atomic_add(conn.done_cnt, -1)
    }
    return 0
}

fn http2_copy_slot_to_ex_locked(
    st: Http2State,
    slot: int,
    rcap: int,
    mh: int,
    mut out_ex: HttpExchange
) -> int {
    let sm = slot * 8
    let ha_cap = mh * 128
    let ha_base = slot * ha_cap
    let hbytes = st.stream_meta[sm + 6]
    let blen = st.stream_meta[sm + 4]
    let err = st.stream_meta[sm + 3]
    let code = st.stream_meta[sm + 2]
    mut hc = st.stream_meta[sm + 5]

    http_exchange_reset(out_ex)
    mut boff = 0
    mut bcpy = blen
    if hbytes + blen <= out_ex.resp_cap {
        if hbytes > 0 {
            buf_copy(out_ex.resp_buf, 0, st.hdr_arena, ha_base, hbytes)
        }
        if blen > 0 {
            buf_copy(out_ex.resp_buf, hbytes, st.body_arena, slot * rcap, blen)
        }
        boff = hbytes
        if hc > out_ex.max_hdrs { hc = out_ex.max_hdrs }
        mut h = 0
        while h < hc {
            let hs = (slot * mh + h) * 4
            out_ex.hdr_noff[h] = st.hdr_spans[hs] - ha_base
            out_ex.hdr_nlen[h] = st.hdr_spans[hs + 1]
            out_ex.hdr_voff[h] = st.hdr_spans[hs + 2] - ha_base
            out_ex.hdr_vlen[h] = st.hdr_spans[hs + 3]
            h += 1
        }
    } else {
        if bcpy > out_ex.resp_cap { bcpy = out_ex.resp_cap }
        if bcpy > 0 {
            buf_copy(out_ex.resp_buf, 0, st.body_arena, slot * rcap, bcpy)
        }
        hc = 0
    }

    out_ex.meta[0] = code
    out_ex.meta[1] = err
    out_ex.meta[2] = boff
    out_ex.meta[3] = bcpy
    out_ex.meta[4] = hc
    out_ex.meta[7] = 1
    if err == http_err_cancelled() { out_ex.meta[19] = 1 }
    return err
}

pub fn http2_slot_to_exchange(conn: Http2Conn, slot: int, mut out_ex: HttpExchange) -> int {
    if slot < 0 || slot >= conn.max_streams { return http_err_proto() }
    let rcap = conn.resp_cap
    let mh = conn.max_hdrs
    return conn.state.lock(st => http2_copy_slot_to_ex_locked(st, slot, rcap, mh, out_ex))
}

fn http2_copy_hdrs_to_ex_locked(
    st: Http2State,
    slot: int,
    mh: int,
    mut out_ex: HttpExchange
) -> int {
    let sm = slot * 8
    let ha_cap = mh * 128
    let ha_base = slot * ha_cap
    let hbytes = st.stream_meta[sm + 6]
    let err = st.stream_meta[sm + 3]
    let code = st.stream_meta[sm + 2]
    mut hc = st.stream_meta[sm + 5]
    http_exchange_reset(out_ex)
    mut boff = 0
    if hbytes <= out_ex.resp_cap {
        if hbytes > 0 { buf_copy(out_ex.resp_buf, 0, st.hdr_arena, ha_base, hbytes) }
        boff = hbytes
        if hc > out_ex.max_hdrs { hc = out_ex.max_hdrs }
        mut h = 0
        while h < hc {
            let hs = (slot * mh + h) * 4
            out_ex.hdr_noff[h] = st.hdr_spans[hs] - ha_base
            out_ex.hdr_nlen[h] = st.hdr_spans[hs + 1]
            out_ex.hdr_voff[h] = st.hdr_spans[hs + 2] - ha_base
            out_ex.hdr_vlen[h] = st.hdr_spans[hs + 3]
            h += 1
        }
    } else {
        hc = 0
    }
    out_ex.meta[0] = code
    out_ex.meta[1] = err
    out_ex.meta[2] = boff
    out_ex.meta[3] = 0
    out_ex.meta[4] = hc
    out_ex.meta[7] = 1
    if err == http_err_cancelled() { out_ex.meta[19] = 1 }
    return err
}

fn http2_copy_hdrs_to_ex(conn: Http2Conn, slot: int, mut out_ex: HttpExchange) -> int {
    if slot < 0 || slot >= conn.max_streams { return http_err_proto() }
    let mh = conn.max_hdrs
    return conn.state.lock(st => http2_copy_hdrs_to_ex_locked(st, slot, mh, out_ex))
}

fn http2_stream_read_step_locked(
    mut st: Http2State,
    slot: int,
    mut dst: u8_buf,
    mut meta: i64_buf
) -> int {
    let sm = slot * 8
    let sstate = st.stream_meta[sm]
    let cur_bl = st.stream_meta[sm + 4]
    meta[3] = 0
    meta[4] = st.stream_meta[sm + 2]
    meta[5] = sstate
    meta[6] = st.stream_meta[sm + 3]
    meta[7] = 0
    if sstate == 0 {
        meta[6] = http_err_proto()
        return -1
    }
    let off = meta[0]
    let max_len = meta[1]
    let rcap = meta[2]
    if cur_bl > 0 && max_len > 0 {
        mut take = cur_bl
        if take > max_len { take = max_len }
        buf_copy(dst, off, st.body_arena, slot * rcap, take)
        let rem = cur_bl - take
        if rem > 0 {
            buf_copy(st.body_arena, slot * rcap, st.body_arena, slot * rcap + take, rem)
        }
        st.stream_meta[sm + 4] = rem
        meta[3] = take
        return 1
    }
    if sstate == 1 { return 0 }
    if http_ring_pop_target(st.done_q, slot) != 0 { meta[7] = 1 }
    st.stream_meta[sm] = 4
    if sstate == 3 { return -1 }
    return 2
}

fn http2_stream_read_core(
    conn: Http2Conn,
    mut ex: HttpExchange,
    mut cts: HttpCts,
    mut st_arr: i64_buf,
    mut dst: u8_buf,
    off: int,
    max_len: int
) -> int {
    if st_arr[14] != 2 { return http_err_proto() }
    if st_arr[7] != 0 { return st_arr[7] }
    if st_arr[5] != 0 { return 0 }
    if max_len <= 0 { return 0 }
    let slot = st_arr[1]
    if slot < 0 || slot >= conn.max_streams { return http_err_proto() }
    let dl = st_arr[8]
    let tok = http_cts_token(cts)
    mut meta = ex.q_tmp
    mut spins = 0
    while 1 {
        meta[0] = off
        meta[1] = max_len
        meta[2] = conn.resp_cap
        let step = conn.state.lock(s => http2_stream_read_step_locked(s, slot, dst, meta))
        if meta[7] != 0 {
            let _dec = atomic_add(conn.done_cnt, -1)
        }
        if st_arr[2] == 0 && (meta[4] > 0 || step != 0) {
            let _ch = http2_copy_hdrs_to_ex(conn, slot, ex)
            st_arr[2] = 1
        }
        if step == 1 {
            let take = meta[3]
            st_arr[12] = st_arr[12] + take
            return take
        }
        if step == 2 {
            st_arr[5] = 1
            st_arr[7] = 0
            http2_slot_release(conn, slot)
            st_arr[1] = -1
            return 0
        }
        if step < 0 {
            mut rerr = meta[6]
            if rerr == 0 { rerr = http_err_proto() }
            st_arr[5] = 1
            st_arr[7] = rerr
            http2_slot_release(conn, slot)
            st_arr[1] = -1
            return rerr
        }
        if http_tok_reason(tok) != 0 {
            let _cs = http2_cancel_stream(conn, slot)
            http2_slot_release(conn, slot)
            st_arr[5] = 1
            st_arr[7] = http_err_cancelled()
            st_arr[1] = -1
            return http_err_cancelled()
        }
        if dl > 0 && clock_ns() >= dl {
            let _cs = http2_cancel_stream(conn, slot)
            http2_slot_release(conn, slot)
            st_arr[5] = 1
            st_arr[7] = http_err_timeout()
            st_arr[1] = -1
            return http_err_timeout()
        }
        spins = http_idle_step(spins)
    }
    return http_err_proto()
}

fn http2_write_data_chunked(conn: Http2Conn, sid: int, src: u8_buf, len_in: int, fin: int, maxf: int) -> int {
    if len_in <= 0 {
        if fin != 0 {
            return h2_wire_write_frame(conn, 0, 1, sid, src, 0, 0)
        }
        return 0
    }
    mut sent = 0
    while sent < len_in {
        mut ch = len_in - sent
        if ch > maxf { ch = maxf }
        mut fl = 0
        if fin != 0 && sent + ch >= len_in { fl = 1 }
        if h2_wire_write_frame(conn, 0, fl, sid, src, sent, ch) < 0 { return http_err_write() }
        sent += ch
    }
    return 0
}

fn http2_upload_stream_core(
    conn: Http2Conn,
    mut ex: HttpExchange,
    mut cts: HttpCts,
    spec: HttpUploadStreamSpec,
    timeout_ms: int
) -> int {
    let f_fd = io_open(spec.file_path, 0)
    if f_fd < 0 { return http_err_io() }
    if len(spec.ct) > 0 {
        let _hct = http_req_add_header(ex, "Content-Type", spec.ct)
    }
    let _er = h2_ensure_reader(conn)
    let mfc = (ex.meta[5] << 20) + (4 << 8) + (spec.method & 255)
    let ss = conn.submit_mu.lock(sub => h2_submit_headers_locked(conn, spec.path, ex.custom_hdrs, mfc, sub))
    if ss < 0 {
        io_close(f_fd)
        ex.meta[1] = ss
        return ss
    }
    let slot = ss & 65535
    let sid = ss >> 16
    mut maxf = atomic_load(conn.peer_max_frame)
    if maxf < 1024 { maxf = 16384 }
    if maxf > 32750 { maxf = 32750 }

    mut err = 0
    if spec.pre_len > 0 {
        err = http2_write_data_chunked(conn, sid, spec.pre, spec.pre_len, 0, maxf)
    }
    mut rbuf = u8_buf(16384)
    if err == 0 {
        while 1 {
            let nr = io_read(f_fd, rbuf, 0, 16384)
            if nr < 0 { err = http_err_io(); break }
            if nr == 0 { break }
            if http2_write_data_chunked(conn, sid, rbuf, nr, 0, maxf) < 0 { err = http_err_write(); break }
        }
    }
    io_close(f_fd)
    if err == 0 {
        if spec.post_len > 0 {
            err = http2_write_data_chunked(conn, sid, spec.post, spec.post_len, 1, maxf)
        } else {
            if h2_wire_write_frame(conn, 0, 1, sid, rbuf, 0, 0) < 0 { err = http_err_write() }
        }
    }
    if err != 0 {
        let _cs = http2_cancel_stream(conn, slot)
        http2_slot_release(conn, slot)
        ex.meta[1] = err
        return err
    }

    let tok = http_cts_token(cts)
    let rc = http2_await_tok(conn, slot, timeout_ms, tok)
    if rc == http_err_cancelled() || rc == http_err_timeout() {
        http_exchange_reset(ex)
        ex.meta[1] = rc
        if rc == http_err_timeout() { let _cs = http2_cancel_stream(conn, slot) }
        http2_slot_release(conn, slot)
        return rc
    }
    let _cp = http2_slot_to_exchange(conn, slot, ex)
    http2_slot_release(conn, slot)
    return ex.meta[1]
}

pub fn http2_await_tok(conn: Http2Conn, slot: int, timeout_ms: int, tok: HttpToken) -> int {
    if slot < 0 || slot >= conn.max_streams { return http_err_proto() }
    let dl = clock_ns() + timeout_ms * 1000000
    mut spins = 0
    while 1 {
        let hit = conn.state.lock(st => {
            mut h = 0
            if http_ring_pop_target(st.done_q, slot) != 0 {
                st.stream_meta[slot * 8] = 4
                h = 2
            } else if st.stream_meta[slot * 8] == 4 {
                h = 1
            }
            h
        })
        if hit != 0 {
            if hit == 2 { let _dec = atomic_add(conn.done_cnt, -1) }
            return conn.state.lock(st => st.stream_meta[slot * 8 + 3])
        }
        if http_tok_reason(tok) != 0 {
            let _cs = http2_cancel_stream(conn, slot)
            return http_err_cancelled()
        }
        if timeout_ms > 0 && clock_ns() >= dl { return http_err_timeout() }
        spins = http_idle_step(spins)
    }
    return http_err_proto()
}

fn http2_await_into_locked(
    mut st: Http2State,
    slot: int,
    rcap: int,
    mh: int,
    mut out_ex: HttpExchange
) -> int {
    if http_ring_pop_target(st.done_q, slot) != 0 {
        let _rc = http2_copy_slot_to_ex_locked(st, slot, rcap, mh, out_ex)
        st.stream_meta[slot * 8] = 0
        return 2
    }
    if st.stream_meta[slot * 8] == 4 {
        let _rc = http2_copy_slot_to_ex_locked(st, slot, rcap, mh, out_ex)
        st.stream_meta[slot * 8] = 0
        return 1
    }
    return 0
}

pub fn http2_await_into(conn: Http2Conn, slot: int, timeout_ms: int, mut out_ex: HttpExchange) -> int {
    if slot < 0 || slot >= conn.max_streams { return http_err_proto() }
    let rcap = conn.resp_cap
    let mh = conn.max_hdrs
    let dl = clock_ns() + timeout_ms * 1000000
    mut spins = 0
    while 1 {
        let hit = conn.state.lock(st => http2_await_into_locked(st, slot, rcap, mh, out_ex))
        if hit != 0 {
            if hit == 2 { let _dec = atomic_add(conn.done_cnt, -1) }
            return out_ex.meta[1]
        }
        if timeout_ms > 0 && clock_ns() >= dl { return http_err_timeout() }
        spins = http_idle_step(spins)
    }
    return http_err_proto()
}

fn http2_await_any_into_locked(
    mut st: Http2State,
    rcap: int,
    mh: int,
    mut out_ex: HttpExchange
) -> int {
    let d = http_ring_pop(st.done_q)
    if d >= 0 {
        let _rc = http2_copy_slot_to_ex_locked(st, d, rcap, mh, out_ex)
        st.stream_meta[d * 8] = 0
    }
    return d
}

pub fn http2_await_any_into(conn: Http2Conn, timeout_ms: int, mut out_ex: HttpExchange) -> int {
    let rcap = conn.resp_cap
    let mh = conn.max_hdrs
    let dl = clock_ns() + timeout_ms * 1000000
    mut spins = 0
    while 1 {
        if atomic_load(conn.done_cnt) > 0 {
            let s = conn.state.lock(st => http2_await_any_into_locked(st, rcap, mh, out_ex))
            if s >= 0 {
                let _dec = atomic_add(conn.done_cnt, -1)
                return s
            }
        }
        if atomic_load(conn.reader_done) != 0 {
            let s2 = conn.state.lock(st => http2_await_any_into_locked(st, rcap, mh, out_ex))
            if s2 >= 0 { return s2 }
            return -1
        }
        if timeout_ms > 0 && clock_ns() >= dl { return http_err_timeout() }
        spins = http_idle_step(spins)
    }
    return -1
}

pub fn http2_batch_get_tok(
    conn: Http2Conn,
    paths_buf: u8_buf,
    path_offs: i64_buf,
    path_lens: i64_buf,
    count_ff: int,
    tok: HttpToken,
    mut out_meta: i64_buf,
    mut out_bodies: u8_buf
) -> int {
    mut fail_fast = 0
    mut count = count_ff
    if count_ff < 0 {
        fail_fast = 1
        count = 0 - count_ff
    }
    if count <= 0 { return 0 }
    if http_tok_reason(tok) != 0 { return 0 }

    mut slot_to_idx = i64_buf(conn.max_streams)
    mut si = 0
    while si < conn.max_streams { slot_to_idx[si] = -1; si += 1 }

    mut tmp_ex = http_exchange_new(256, conn.resp_cap + conn.max_hdrs * 128, conn.max_hdrs)
    mut next_idx = 0
    mut inflight = 0
    mut ok_count = 0
    mut body_wp = 0
    mut aborted = 0

    while next_idx < count && inflight < conn.max_streams {
        if http_tok_reason(tok) != 0 { aborted = 1; break }
        let p = str_from_u8(paths_buf, path_offs[next_idx], path_lens[next_idx])
        let sl = http2_submit_get(conn, p)
        if sl < 0 { break }
        slot_to_idx[sl] = next_idx
        next_idx += 1
        inflight += 1
    }

    while inflight > 0 {
        if aborted == 0 && http_tok_reason(tok) != 0 {
            aborted = 1
            mut k = 0
            while k < conn.max_streams {
                if slot_to_idx[k] >= 0 { let _cs = http2_cancel_stream(conn, k) }
                k += 1
            }
        }
        let sl = http2_await_any_into(conn, 50, tmp_ex)
        if sl >= 0 {
            let orig = slot_to_idx[sl]
            slot_to_idx[sl] = -1
            let rc = tmp_ex.meta[1]
            let code = tmp_ex.meta[0]
            let boff = tmp_ex.meta[2]
            let blen = tmp_ex.meta[3]
            let hc = tmp_ex.meta[4]
            let cr = tmp_ex.meta[19]

            mut cpy = blen
            let cap = len(out_bodies) - body_wp
            if cpy > cap { cpy = cap }
            if cpy < 0 { cpy = 0 }
            if cpy > 0 { buf_copy(out_bodies, body_wp, tmp_ex.resp_buf, boff, cpy) }

            let mo = orig * 8
            out_meta[mo] = rc
            out_meta[mo + 1] = code
            out_meta[mo + 2] = body_wp
            out_meta[mo + 3] = cpy
            out_meta[mo + 4] = hc
            out_meta[mo + 5] = cr
            out_meta[mo + 6] = 1
            out_meta[mo + 7] = 0
            body_wp += cpy

            if rc == 0 && code < 500 {
                ok_count += 1
            } else if fail_fast != 0 && aborted == 0 {
                aborted = 1
                mut k = 0
                while k < conn.max_streams {
                    if slot_to_idx[k] >= 0 { let _cs = http2_cancel_stream(conn, k) }
                    k += 1
                }
            }
            inflight -= 1

            if aborted == 0 && next_idx < count {
                let p = str_from_u8(paths_buf, path_offs[next_idx], path_lens[next_idx])
                let nsl = http2_submit_get(conn, p)
                if nsl >= 0 {
                    slot_to_idx[nsl] = next_idx
                    next_idx += 1
                    inflight += 1
                }
            }
        } else if sl != http_err_timeout() {
            break
        }
    }
    return ok_count
}

pub fn http2_close(conn: Http2Conn) -> int {
    if atomic_load(conn.stop_flag) == 0 {
        mut pl = u8_buf(8)
        let _w1 = h2_write_u32_be(pl, 0, 0)
        let _w2 = h2_write_u32_be(pl, 4, 0)
        let _ga = h2_wire_write_frame(conn, 7, 0, 0, pl, 0, 8)
    }
    atomic_store(conn.stop_flag, 1)
    conn.state.lock(st => { st.meta[0] = 0; 0 })
    if conn.fd >= 0 {
        io_shutdown(conn.fd, 2)
    }
    if atomic_load(conn.reader_started) != 0 {
        while atomic_load(conn.reader_done) == 0 {
            io_sleep(1)
        }
    }
    if conn.tls > 0 { io_tls_free(conn.tls) }
    if conn.fd >= 0 { io_close(conn.fd) }
    return 0
}

