// Pure Rush replacement for tests/py/test_http23.py.
// Tests HTTP/2 (TLS+ALPN h2 + HPACK, in-process peer fiber + self test) and
// HTTP/3 (OpenSSL QUIC + QPACK + ALPN h3) in JIT and AOT.
//
// Usage:
//   build/rush --io --threads 4 tests/rush/test_http23.r -- <build_dir> [x86_64 [clang_path]]

struct Buf { data: u8_buf, len: int, cap: int }

fn buf_new(cap0: int) -> Buf {
    mut cap = cap0
    if cap < 64 { cap = 64 }
    return Buf { data: u8_buf(cap), len: 0, cap: cap }
}

fn buf_grow(mut b: Buf, need: int) {
    let want = b.len + need
    if want <= b.cap { return 0 }
    mut nc = b.cap
    if nc < 64 { nc = 64 }
    while nc < want { nc = nc * 2 }
    mut nd = u8_buf(nc)
    if b.len > 0 { buf_copy(nd, 0, b.data, 0, b.len) }
    b.data = nd; b.cap = nc
    return 0
}

fn buf_byte(mut b: Buf, ch: int) {
    buf_grow(b, 1); b.data[b.len] = ch; b.len = b.len + 1; return 0
}

fn buf_str(mut b: Buf, s: str) {
    let n = len(s)
    if n <= 0 { return 0 }
    buf_grow(b, n); u8_write_str(b.data, b.len, s); b.len = b.len + n; return 0
}

fn buf_line(mut b: Buf, s: str) { buf_str(b, s); buf_byte(b, 10); return 0 }
fn buf_cstr(mut b: Buf, s: str) { buf_str(b, s); buf_byte(b, 0); return 0 }
fn buf_qstr(mut b: Buf, s: str) { buf_byte(b, 34); buf_str(b, s); buf_byte(b, 34); return 0 }

fn buf_slice(mut b: Buf, src: u8_buf, off: int, n: int) {
    if n <= 0 { return 0 }
    buf_grow(b, n); buf_copy(b.data, b.len, src, off, n); b.len = b.len + n; return 0
}

fn buf_int(mut b: Buf, val0: int) {
    if val0 == 0 { buf_byte(b, 48); return 0 }
    mut v = val0
    if v < 0 { buf_byte(b, 45); v = 0 - v }
    mut tmp = u8_buf(32); mut k = 0
    while v > 0 { tmp[k] = 48 + (v % 10); v = v / 10; k = k + 1 }
    while k > 0 { k = k - 1; buf_byte(b, tmp[k]) }
    return 0
}

fn buf_to_str(b: Buf) -> str {
    if b.len <= 0 { return "" }
    return io_string(b.data, 0, b.len)
}

fn str_eq(a: str, b: str) -> int {
    let n = len(a)
    if n != len(b) { return 0 }
    if n == 0 { return 1 }
    mut ba = u8_buf(n); u8_write_str(ba, 0, a)
    return u8_eq(ba, 0, n, b)
}

fn str_cat2(a: str, b: str) -> str {
    mut out = buf_new(len(a) + len(b) + 1); buf_str(out, a); buf_str(out, b); return buf_to_str(out)
}

fn str_trim_buf(b: Buf) -> str {
    mut lo = 0
    while lo < b.len && (b.data[lo] == 32 || b.data[lo] == 9 || b.data[lo] == 10 || b.data[lo] == 13) { lo = lo + 1 }
    mut hi = b.len
    while hi > lo && (b.data[hi - 1] == 32 || b.data[hi - 1] == 9 || b.data[hi - 1] == 10 || b.data[hi - 1] == 13) { hi = hi - 1 }
    if hi <= lo { return "" }
    return io_string(b.data, lo, hi - lo)
}

fn join_path(a: str, b: str) -> str {
    mut out = buf_new(len(a) + len(b) + 2)
    buf_str(out, a); buf_byte(out, 47); buf_str(out, b)
    return buf_to_str(out)
}

fn dirname(p: str) -> str {
    let n = len(p)
    mut b = u8_buf(n); u8_write_str(b, 0, p)
    mut last = -1
    for i in irange(0, n) { if b[i] == 47 { last = i } }
    if last <= 0 { return "/" }
    return io_string(b, 0, last)
}

fn int_to_str(v: int) -> str { mut b = buf_new(32); buf_int(b, v); return buf_to_str(b) }

fn read_all(path: str) -> Buf {
    let st = io_stat(path, 0)
    assert(st >= 0, str_cat2("stat failed: ", path))
    mut out = buf_new(st + 64)
    if st == 0 { return out }
    let fd = io_open(path, 0)
    assert(fd >= 0, str_cat2("open failed: ", path))
    mut pos = 0
    while pos < st {
        let g = io_read(fd, out.data, pos, st - pos)
        assert(g > 0, "short read")
        pos = pos + g
    }
    io_close(fd)
    out.len = st
    return out
}

fn write_all(path: str, data: u8_buf, n: int) {
    let fd = io_open(path, 5)
    assert(fd >= 0, str_cat2("open write failed: ", path))
    assert(io_truncate(fd, 0) == 0, "trunc failed")
    mut pos = 0
    while pos < n {
        let w = io_write(fd, data, pos, n - pos)
        assert(w > 0, "short write")
        pos = pos + w
    }
    assert(io_close(fd) == 0, "close failed")
    return 0
}

fn run_cap(cmd: Buf, out_p: str, err_p: str) -> int {
    let ofd = io_open(out_p, 5); assert(ofd >= 0, "open out"); assert(io_truncate(ofd, 0) == 0, "trunc out")
    let efd = io_open(err_p, 5); assert(efd >= 0, "open err"); assert(io_truncate(efd, 0) == 0, "trunc err")
    let rc = io_run(cmd.data, cmd.len, ofd, efd)
    io_close(ofd); io_close(efd)
    return rc
}

fn find_openssl() -> str {
    if io_stat("/opt/homebrew/bin/openssl", 1) >= 0 { return "/opt/homebrew/bin/openssl" }
    let path_env = io_env("PATH")
    if len(path_env) > 0 {
        mut pb = u8_buf(len(path_env)); u8_write_str(pb, 0, path_env)
        mut pos = 0
        while pos < len(path_env) {
            mut end = u8_find_byte(pb, pos, len(path_env), 58)
            if end < 0 { end = len(path_env) }
            if end > pos {
                let cand = join_path(io_string(pb, pos, end - pos), "openssl")
                if io_stat(cand, 1) >= 0 { return cand }
            }
            pos = end + 1
        }
    }
    return "/usr/bin/openssl"
}

fn compile_aot(build: str, tmp: str, name: str, src_p: str) -> str {
    let rush = join_path(build, "rush")
    let asm_p = join_path(tmp, str_cat2(name, ".s"))
    let exe_p = join_path(tmp, name)
    let err_p = join_path(tmp, str_cat2(name, ".err"))
    let out_p = join_path(tmp, str_cat2(name, ".out"))
    mut ce = buf_new(256)
    buf_cstr(ce, rush); buf_cstr(ce, "--io"); buf_cstr(ce, "--threads"); buf_cstr(ce, "2")
    buf_cstr(ce, "--emit-asm"); buf_cstr(ce, src_p)
    assert(run_cap(ce, asm_p, err_p) == 0, str_cat2(name, " emit-asm failed"))
    let x64 = io_argc() > 1 && str_eq(io_arg(1), "x86_64") != 0
    let arch = if x64 { "x86_64" } else { "arm64" }
    let entry = if x64 { "aot_main.o" } else { "obj/aot_main.o" }
    // Rosetta can run the universal xcrun wrapper as x86_64 even if its
    // backing tools require arm64. Accept a resolved toolchain path.
    let compiler = if io_argc() > 2 { io_arg(2) } else { "/usr/bin/clang" }
    mut cl = buf_new(256)
    buf_cstr(cl, compiler); buf_cstr(cl, "-arch"); buf_cstr(cl, arch); buf_cstr(cl, "-Wl,-dead_strip")
    buf_cstr(cl, asm_p); buf_cstr(cl, join_path(build, entry)); buf_cstr(cl, join_path(build, "librush_asm.a"))
    buf_cstr(cl, "-o"); buf_cstr(cl, exe_p)
    assert(run_cap(cl, out_p, err_p) == 0, str_cat2(name, " clang failed"))
    return exe_p
}

// --- Raw HTTP/2 + TLS ALPN 'h2' peer server ---
fn tls_read_exact(tls: int, mut dst: u8_buf, off: int, n: int) -> int {
    mut got = 0
    while got < n {
        let r = io_tls_net(tls, 1, dst, off + got, n - got, 5000)
        if r <= 0 { return -1 }
        got = got + r
    }
    return got
}

fn h2_put_hdr(mut buf: u8_buf, plen: int, ftype: int, flags: int, sid: int) -> int {
    buf[0] = (plen >> 16) & 255
    buf[1] = (plen >> 8) & 255
    buf[2] = plen & 255
    buf[3] = ftype
    buf[4] = flags
    buf[5] = (sid >> 24) & 127
    buf[6] = (sid >> 16) & 255
    buf[7] = (sid >> 8) & 255
    buf[8] = sid & 255
    return 0
}

fn h2_send(tls: int, mut buf: u8_buf, n: int) -> int {
    mut sent = 0
    while sent < n {
        let w = io_tls_net(tls, 2, buf, sent, n - sent, 5000)
        if w <= 0 { return -1 }
        sent = sent + w
    }
    return sent
}

fn h2_decode_path(pay: u8_buf, n: int) -> int {
    let idx = u8_find_byte(pay, 0, n, 47)
    if idx < 0 { return -1 }
    mut v = 0
    mut p = idx + 1
    while p < n && pay[p] >= 48 && pay[p] <= 57 {
        v = v * 10 + (pay[p] - 48)
        p = p + 1
    }
    return v
}

struct H2Peer {
    srv: int,
    cert: str,
    key: str,
    acks: atomic_i64,
    pings: atomic_i64,
    errs: atomic_i64
}

fn h2_peer_one(peer: H2Peer) -> int {
    let c = io_net_accept(peer.srv, 10000)
    if c < 0 { peer.errs.add(1); return -1 }
    let ctx = io_tls_make(0, peer.cert, peer.key)
    io_tls_alpn(ctx, "h2")
    let tls = io_tls_start(ctx, c, "")
    mut dummy = u8_buf(8)
    if io_tls_net(tls, 0, dummy, 0, 0, 5000) != 1 {
        peer.errs.add(1); io_tls_free(tls); io_tls_free(ctx); io_close(c); return -2
    }
    if str_eq(io_tls_proto(tls), "h2") == 0 {
        peer.errs.add(1); io_tls_free(tls); io_tls_free(ctx); io_close(c); return -3
    }

    // Verify 24-byte HTTP/2 client preface: "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
    mut pref = u8_buf(32)
    if tls_read_exact(tls, pref, 0, 24) != 24 {
        peer.errs.add(1); io_tls_free(tls); io_tls_free(ctx); io_close(c); return -4
    }
    mut want_p = buf_new(32)
    buf_str(want_p, "PRI * HTTP/2.0"); buf_byte(want_p, 13); buf_byte(want_p, 10); buf_byte(want_p, 13); buf_byte(want_p, 10)
    buf_str(want_p, "SM"); buf_byte(want_p, 13); buf_byte(want_p, 10); buf_byte(want_p, 13); buf_byte(want_p, 10)
    if io_compare(pref, 0, want_p.data, 0, 24) != 0 {
        peer.errs.add(1); io_tls_free(tls); io_tls_free(ctx); io_close(c); return -5
    }

    // Send server SETTINGS (MAX_CONCURRENT_STREAMS = 100) + PING "12345678"
    mut frame = u8_buf(64)
    h2_put_hdr(frame, 6, 4, 0, 0)
    frame[9] = 0; frame[10] = 3
    frame[11] = 0; frame[12] = 0; frame[13] = 0; frame[14] = 100
    h2_send(tls, frame, 15)
    h2_put_hdr(frame, 8, 6, 0, 0)
    u8_write_str(frame, 9, "12345678")
    h2_send(tls, frame, 17)

    mut hdr = u8_buf(9)
    mut pay = u8_buf(2048)
    mut sids = i64_buf(16)
    mut svals = i64_buf(16)
    mut n_streams = 0
    mut got_ack = 0
    mut got_ping = 0
    while n_streams < 8 || got_ack == 0 || got_ping == 0 {
        if tls_read_exact(tls, hdr, 0, 9) != 9 {
            peer.errs.add(1); io_tls_free(tls); io_tls_free(ctx); io_close(c); return -6
        }
        let ln = (hdr[0] << 16) + (hdr[1] << 8) + hdr[2]
        let ft = hdr[3]
        let fl = hdr[4]
        let sid = ((hdr[5] & 127) << 24) + (hdr[6] << 16) + (hdr[7] << 8) + hdr[8]
        if ln > 0 { tls_read_exact(tls, pay, 0, ln) }
        if ft == 4 {
            if (fl & 1) != 0 { got_ack = 1 } else {
                h2_put_hdr(frame, 0, 4, 1, 0)
                h2_send(tls, frame, 9)
            }
        } else if ft == 6 {
            if (fl & 1) != 0 && ln == 8 && u8_eq(pay, 0, 8, "12345678") != 0 {
                got_ping = 1
            }
        } else if ft == 1 {
            sids[n_streams] = sid
            svals[n_streams] = h2_decode_path(pay, ln)
            n_streams = n_streams + 1
        }
    }
    if got_ack != 0 { peer.acks.add(1) }
    if got_ping != 0 { peer.pings.add(1) }

    // Sort descending by sid (simple selection sort)
    for i in irange(0, n_streams) {
        for j in irange(i + 1, n_streams) {
            if sids[j] > sids[i] {
                let ts = sids[i]; sids[i] = sids[j]; sids[j] = ts
                let tv = svals[i]; svals[i] = svals[j]; svals[j] = tv
            }
        }
    }

    // Send HEADERS out-of-order mixing indexed (0x88) and literal (0x08 0x03 "200")
    for i in irange(0, n_streams) {
        if (i % 2) == 0 {
            h2_put_hdr(frame, 1, 1, 4, sids[i])
            frame[9] = 136
            h2_send(tls, frame, 10)
        } else {
            h2_put_hdr(frame, 5, 1, 4, sids[i])
            frame[9] = 8; frame[10] = 3
            u8_write_str(frame, 11, "200")
            h2_send(tls, frame, 14)
        }
    }
    // Interleaved DATA chunk 1 (first byte)
    mut txt = u8_buf(16)
    for i in irange(0, n_streams) {
        let _tl = u8_write_int(txt, 0, svals[i] * 10)
        h2_put_hdr(frame, 1, 0, 0, sids[i])
        frame[9] = txt[0]
        h2_send(tls, frame, 10)
    }
    // Interleaved DATA chunk 2 (remaining bytes + END_STREAM) in reverse order
    mut i = n_streams - 1
    while i >= 0 {
        let tl = u8_write_int(txt, 0, svals[i] * 10)
        let rem = tl - 1
        h2_put_hdr(frame, rem, 0, 1, sids[i])
        if rem > 0 { buf_copy(frame, 9, txt, 1, rem) }
        h2_send(tls, frame, 9 + rem)
        i = i - 1
    }

    io_tls_net(tls, 4, dummy, 0, 0, 2000)
    io_tls_free(tls); io_tls_free(ctx); io_close(c)
    return 0
}

fn h2_peer_serve(peer: H2Peer) -> int {
    h2_peer_one(peer)
    h2_peer_one(peer)
    return 0
}

fn build_h2_self_src(h2_ex_path: str) -> str {
    let ex_buf = read_all(h2_ex_path)
    let cut = u8_find(ex_buf.data, 0, ex_buf.len, "if io_argc()")
    assert(cut > 0, "could not find if io_argc() in http2_client.r")
    mut s = buf_new(cut + 2048)
    buf_slice(s, ex_buf.data, 0, cut)
    buf_line(s, "fn rush_h2_srv(srv: int, cert: str, key: str) -> int {")
    buf_line(s, "  let c = io_net_accept(srv, 3000)")
    buf_line(s, "  if c < 0 { return c }")
    buf_line(s, "  let ctx = io_tls_make(0, cert, key)")
    buf_str(s, "  io_tls_alpn(ctx, "); buf_qstr(s, "h2"); buf_line(s, ")")
    buf_str(s, "  let tls = io_tls_start(ctx, c, "); buf_qstr(s, ""); buf_line(s, ")")
    buf_line(s, "  mut dummy = u8_buf(8)")
    buf_line(s, "  if io_tls_net(tls, 0, dummy, 0, 0, 3000) != 1 { return -10 }")
    buf_str(s, "  if str_hash(io_tls_proto(tls)) != str_hash("); buf_qstr(s, "h2"); buf_line(s, ") { return -11 }")
    buf_line(s, "  mut pbuf = u8_buf(33)")
    buf_line(s, "  if h2_read_exact(tls, pbuf, 0, 24, 3000) != 24 { return -12 }")
    buf_line(s, "  mut hdr = u8_buf(9)")
    buf_line(s, "  mut pay = u8_buf(1024)")
    buf_line(s, "  mut vals = i64_buf(2)")
    buf_line(s, "  mut got = 0")
    buf_line(s, "  while got < 2 {")
    buf_line(s, "    if h2_read_exact(tls, hdr, 0, 9, 3000) != 9 { return -13 }")
    buf_line(s, "    let ln = (hdr[0] << 16) + (hdr[1] << 8) + hdr[2]")
    buf_line(s, "    let ft = hdr[3]")
    buf_line(s, "    let fl = hdr[4]")
    buf_line(s, "    let sid = ((hdr[5] & 127) << 24) + (hdr[6] << 16) + (hdr[7] << 8) + hdr[8]")
    buf_line(s, "    if ln > 0 { h2_read_exact(tls, pay, 0, ln, 3000) }")
    buf_line(s, "    if ft == 4 && (fl & 1) == 0 { h2_send_ack(tls, 4, pay, 0, 3000) }")
    buf_line(s, "    if ft == 1 { vals[got] = sid; got += 1 }")
    buf_line(s, "  }")
    buf_line(s, "  mut w = u8_buf(64)")
    buf_line(s, "  for k in irange(0, 2) {")
    buf_line(s, "    let sid = vals[k]")
    buf_line(s, "    w[9] = 136")
    buf_line(s, "    h2_write_frame_hdr(w, 0, 1, 1, 4, sid)")
    buf_line(s, "    io_tls_net(tls, 2, w, 0, 10, 3000)")
    buf_line(s, "    let bl = u8_write_int(w, 9, sid * 100)")
    buf_line(s, "    h2_write_frame_hdr(w, 0, bl, 0, 1, sid)")
    buf_line(s, "    io_tls_net(tls, 2, w, 0, 9 + bl, 3000)")
    buf_line(s, "  }")
    buf_line(s, "  io_tls_net(tls, 4, dummy, 0, 0, 3000)")
    buf_line(s, "  io_tls_free(tls); io_tls_free(ctx); io_close(c)")
    buf_line(s, "  return 0")
    buf_line(s, "}")
    buf_str(s, "let srv = io_listen("); buf_qstr(s, "127.0.0.1"); buf_line(s, ", 0, 8)")
    buf_line(s, "let port = io_socket(srv, 1)")
    buf_line(s, "let st = spawn rush_h2_srv(srv, io_arg(0), io_arg(1))")
    buf_str(s, "let res = h2_batch_sum("); buf_qstr(s, "127.0.0.1"); buf_line(s, ", port, 2, 1, io_arg(0), 3000)")
    buf_line(s, "let sr: int = st")
    buf_line(s, "io_close(srv)")
    buf_line(s, "if sr == 0 && res == 400 { 1337 } else { -1 }")
    return buf_to_str(s)
}

mut build_arg = "build"
if io_argc() >= 1 { build_arg = io_arg(0) }
let src_real = io_realpath(io_source())
let root = dirname(dirname(dirname(src_real)))
let build = io_realpath(build_arg)
let rush = join_path(build, "rush")
let h2_ex = join_path(root, "examples/http2_client.r")
let h3_ex = join_path(root, "examples/http3_client.r")

mut tmp_b = buf_new(128)
buf_str(tmp_b, "/tmp/rush_http23_"); buf_int(tmp_b, io_now_ms()); buf_byte(tmp_b, 95); buf_int(tmp_b, io_serial())
let tmp = buf_to_str(tmp_b)
assert(io_mkdir(tmp) == 0, "mkdir tmp failed")
let cert = join_path(tmp, "cert.pem")
let key = join_path(tmp, "key.pem")
let out_p = join_path(tmp, "out.txt")
let err_p = join_path(tmp, "err.txt")

mut co = buf_new(512)
buf_cstr(co, find_openssl())
buf_cstr(co, "req"); buf_cstr(co, "-x509"); buf_cstr(co, "-newkey"); buf_cstr(co, "ec")
buf_cstr(co, "-pkeyopt"); buf_cstr(co, "ec_paramgen_curve:prime256v1")
buf_cstr(co, "-keyout"); buf_cstr(co, key); buf_cstr(co, "-out"); buf_cstr(co, cert)
buf_cstr(co, "-days"); buf_cstr(co, "1"); buf_cstr(co, "-nodes"); buf_cstr(co, "-subj"); buf_cstr(co, "/CN=localhost")
buf_cstr(co, "-addext"); buf_cstr(co, "subjectAltName=DNS:localhost,IP:127.0.0.1")
assert(run_cap(co, out_p, err_p) == 0, "openssl cert gen failed")

// 1. HTTP/2 interop vs in-process TLS ALPN h2 fiber server (JIT + AOT)
let h2_exe = compile_aot(build, tmp, "h2_aot", h2_ex)
let srv = io_listen("127.0.0.1", 0, 8)
assert(srv >= 0, "h2 peer listen failed")
let h2_port = io_socket(srv, 1)
let peer = H2Peer { srv: srv, cert: cert, key: key, acks: atomic_i64(0), pings: atomic_i64(0), errs: atomic_i64(0) }
let ptask = spawn h2_peer_serve(peer)

mut ch2_j = buf_new(256)
buf_cstr(ch2_j, rush); buf_cstr(ch2_j, "--io"); buf_cstr(ch2_j, "--threads"); buf_cstr(ch2_j, "2")
buf_cstr(ch2_j, h2_ex); buf_cstr(ch2_j, "--"); buf_cstr(ch2_j, "127.0.0.1")
buf_cstr(ch2_j, int_to_str(h2_port)); buf_cstr(ch2_j, "8")
assert(run_cap(ch2_j, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "360") != 0, "h2 peer JIT failed")

mut ch2_a = buf_new(256)
buf_cstr(ch2_a, h2_exe); buf_cstr(ch2_a, "127.0.0.1")
buf_cstr(ch2_a, int_to_str(h2_port)); buf_cstr(ch2_a, "8")
assert(run_cap(ch2_a, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "360") != 0, "h2 peer AOT failed")

await ptask
io_close(srv)
assert(peer.errs.load() == 0, "h2 peer server reported errors")
assert(peer.acks.load() == 2 && peer.pings.load() == 2, "h2 peer missing SETTINGS/PING ACKs")

// 2. In-process Rush HTTP/2 self test (JIT + AOT)
let h2_self_p = join_path(tmp, "h2_self.r")
let h2_self_src = build_h2_self_src(h2_ex)
mut h2sb = buf_new(len(h2_self_src) + 8); buf_str(h2sb, h2_self_src)
write_all(h2_self_p, h2sb.data, h2sb.len)
let h2_self_exe = compile_aot(build, tmp, "h2_self_aot", h2_self_p)

mut cs_j = buf_new(256)
buf_cstr(cs_j, rush); buf_cstr(cs_j, "--io"); buf_cstr(cs_j, "--threads"); buf_cstr(cs_j, "2")
buf_cstr(cs_j, h2_self_p); buf_cstr(cs_j, "--"); buf_cstr(cs_j, cert); buf_cstr(cs_j, key)
assert(run_cap(cs_j, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "1337") != 0, "h2_self JIT failed")

mut cs_a = buf_new(256)
buf_cstr(cs_a, h2_self_exe); buf_cstr(cs_a, cert); buf_cstr(cs_a, key)
assert(run_cap(cs_a, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "1337") != 0, "h2_self AOT failed")

// 3. HTTP/3 (QUIC + QPACK + ALPN h3) JIT + AOT (<800ms)
let h3_exe = compile_aot(build, tmp, "h3_aot", h3_ex)
mut c3_j = buf_new(256)
buf_cstr(c3_j, rush); buf_cstr(c3_j, "--io"); buf_cstr(c3_j, "--threads"); buf_cstr(c3_j, "2")
buf_cstr(c3_j, h3_ex); buf_cstr(c3_j, "--"); buf_cstr(c3_j, cert); buf_cstr(c3_j, key)
let t0j = io_now_ms()
assert(run_cap(c3_j, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "1337") != 0, "h3 JIT failed")
assert(io_now_ms() - t0j < 800, "h3 JIT exceeded 800ms")

mut c3_a = buf_new(256)
buf_cstr(c3_a, h3_exe); buf_cstr(c3_a, cert); buf_cstr(c3_a, key)
let t0a = io_now_ms()
assert(run_cap(c3_a, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "1337") != 0, "h3 AOT failed")
assert(io_now_ms() - t0a < 800, "h3 AOT exceeded 800ms")

// 4. --io gate rejections & invalid handle checks
mut e_gate1 = buf_new(64); buf_str(e_gate1, "io_tls_alpn(0, "); buf_qstr(e_gate1, "h2"); buf_str(e_gate1, ")")
mut e_gate2 = buf_new(64); buf_str(e_gate2, "io_quic_ctx(2, "); buf_qstr(e_gate2, ""); buf_str(e_gate2, ", "); buf_qstr(e_gate2, ""); buf_str(e_gate2, ", "); buf_qstr(e_gate2, "h3"); buf_str(e_gate2, ")")
mut cg1 = buf_new(128); buf_cstr(cg1, rush); buf_cstr(cg1, "-e"); buf_cstr(cg1, buf_to_str(e_gate1))
assert(run_cap(cg1, out_p, err_p) != 0, "io_tls_alpn gate should fail")
mut cg2 = buf_new(128); buf_cstr(cg2, rush); buf_cstr(cg2, "-e"); buf_cstr(cg2, buf_to_str(e_gate2))
assert(run_cap(cg2, out_p, err_p) != 0, "io_quic_ctx gate should fail")

mut e_inv1 = buf_new(64); buf_str(e_inv1, "io_tls_alpn(-1, "); buf_qstr(e_inv1, "h2"); buf_str(e_inv1, ")")
mut e_inv2 = buf_new(64); buf_str(e_inv2, "io_quic_ctx(5, "); buf_qstr(e_inv2, ""); buf_str(e_inv2, ", "); buf_qstr(e_inv2, ""); buf_str(e_inv2, ", "); buf_qstr(e_inv2, "h3"); buf_str(e_inv2, ")")
mut ci1 = buf_new(128); buf_cstr(ci1, rush); buf_cstr(ci1, "--io"); buf_cstr(ci1, "-e"); buf_cstr(ci1, buf_to_str(e_inv1))
assert(run_cap(ci1, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "-22") != 0, "inv tls_alpn")
mut ci2 = buf_new(128); buf_cstr(ci2, rush); buf_cstr(ci2, "--io"); buf_cstr(ci2, "-e"); buf_cstr(ci2, buf_to_str(e_inv2))
assert(run_cap(ci2, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "-22") != 0, "inv quic_ctx")
mut ci3 = buf_new(128); buf_cstr(ci3, rush); buf_cstr(ci3, "--io"); buf_cstr(ci3, "-e"); buf_cstr(ci3, "io_quic_port(-1)")
assert(run_cap(ci3, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "-22") != 0, "inv quic_port")
mut ci4 = buf_new(128); buf_cstr(ci4, rush); buf_cstr(ci4, "--io"); buf_cstr(ci4, "-e"); buf_cstr(ci4, "io_quic_close(-1)")
assert(run_cap(ci4, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "-22") != 0, "inv quic_close")
mut ci5 = buf_new(128); buf_cstr(ci5, rush); buf_cstr(ci5, "--io"); buf_cstr(ci5, "-e"); buf_cstr(ci5, "io_quic_read(-1, u8_buf(4), 0, 4, 10)")
assert(run_cap(ci5, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "-22") != 0, "inv quic_read")

mut rm_cmd = buf_new(256)
buf_cstr(rm_cmd, "/bin/rm"); buf_cstr(rm_cmd, "-rf"); buf_cstr(rm_cmd, tmp)
io_run(rm_cmd.data, rm_cmd.len, -1, -1)

mut ok = buf_new(128)
buf_line(ok, "HTTP/2 (TLS+ALPN+HPACK) and HTTP/3 (QUIC+QPACK) JIT & AOT tests passed (pure Rush)")
io_write(1, ok.data, 0, ok.len)
0
