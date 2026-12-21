// Pure Rush replacement for tests/py/test_async_net.py.
// Runs live HTTP/1.1 delayed server & silent TCP server as in-process Rush fibers.
//
// Usage:
//   build/rush --io --threads 4 tests/rush/test_async_net.r -- <build_dir> [x86_64 [clang_path]]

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

fn run_jit_aot(build: str, tmp: str, name: str, prog: str, arg0: str, want: str, check_ms: int) -> int {
    let rush = join_path(build, "rush")
    let src_p = join_path(tmp, str_cat2(name, ".r"))
    let asm_p = join_path(tmp, str_cat2(name, ".s"))
    let exe_p = join_path(tmp, str_cat2(name, "_aot"))
    let out_p = join_path(tmp, str_cat2(name, ".out"))
    let err_p = join_path(tmp, str_cat2(name, ".err"))

    mut sb = buf_new(len(prog) + 16); buf_str(sb, prog)
    write_all(src_p, sb.data, sb.len)

    mut cj = buf_new(256)
    buf_cstr(cj, rush); buf_cstr(cj, "--io"); buf_cstr(cj, "--threads"); buf_cstr(cj, "2"); buf_cstr(cj, src_p)
    if len(arg0) > 0 { buf_cstr(cj, "--"); buf_cstr(cj, arg0) }
    let t0 = io_now_ms()
    let rc_j = run_cap(cj, out_p, err_p)
    let dt = io_now_ms() - t0
    let oj = str_trim_buf(read_all(out_p))
    assert(rc_j == 0 && str_eq(oj, want) != 0, str_cat2(name, str_cat2(" JIT failed: ", oj)))
    if check_ms > 0 { assert(dt < check_ms, str_cat2(name, " JIT exceeded timing budget")) }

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

    mut ca = buf_new(256)
    buf_cstr(ca, exe_p)
    if len(arg0) > 0 { buf_cstr(ca, arg0) }
    let rc_a = run_cap(ca, out_p, err_p)
    let oa = str_trim_buf(read_all(out_p))
    assert(rc_a == 0 && str_eq(oa, want) != 0, str_cat2(name, str_cat2(" AOT failed: ", oa)))
    return dt
}

fn handle_delayed_http(fd: int) -> int {
    mut req = u8_buf(1024)
    let n = io_net_read(fd, req, 0, 1024, 2000)
    if n <= 0 { io_close(fd); return 0 }
    // Parse "GET /<num> "
    mut num_s = "0"
    let sp1 = u8_find_byte(req, 0, n, 47) // '/'
    if sp1 >= 0 {
        mut e = sp1 + 1
        while e < n && req[e] >= 48 && req[e] <= 57 { e = e + 1 }
        if e > sp1 + 1 { num_s = io_string(req, sp1 + 1, e - (sp1 + 1)) }
    }
    io_sleep(50)
    mut resp = buf_new(128)
    buf_str(resp, "HTTP/1.1 200 OK"); buf_byte(resp, 13); buf_byte(resp, 10)
    buf_str(resp, "Content-Length: "); buf_int(resp, len(num_s)); buf_byte(resp, 13); buf_byte(resp, 10)
    buf_str(resp, "Connection: close"); buf_byte(resp, 13); buf_byte(resp, 10)
    buf_byte(resp, 13); buf_byte(resp, 10)
    buf_str(resp, num_s)
    io_net_write(fd, resp.data, 0, resp.len, 2000)
    io_close(fd)
    return 0
}

fn delayed_http_serve(srv: int, stop: atomic_i64) -> int {
    while stop.load() == 0 {
        let c = io_net_accept(srv, 500)
        if c >= 0 {
            spawn handle_delayed_http(c)
        }
    }
    return 0
}

fn silent_tcp_serve(srv: int) -> int {
    let c = io_net_accept(srv, 5000)
    if c >= 0 {
        io_sleep(400)
        io_close(c)
    }
    return 0
}

fn int_to_str(v: int) -> str {
    mut b = buf_new(32); buf_int(b, v); return buf_to_str(b)
}

mut build_arg = "build"
if io_argc() >= 1 { build_arg = io_arg(0) }
let src_real = io_realpath(io_source())
let root = dirname(dirname(dirname(src_real)))
let build = io_realpath(build_arg)
let rush = join_path(build, "rush")
let http_ex = join_path(root, "examples/http_client.r")

mut tmp_b = buf_new(128)
buf_str(tmp_b, "/tmp/rush_async_net_"); buf_int(tmp_b, io_now_ms()); buf_byte(tmp_b, 95); buf_int(tmp_b, io_serial())
let tmp = buf_to_str(tmp_b)
assert(io_mkdir(tmp) == 0, "mkdir tmp failed")
let out_p = join_path(tmp, "out.txt")
let err_p = join_path(tmp, "err.txt")

// 1. examples/http_client.r JIT
mut c1 = buf_new(256)
buf_cstr(c1, rush); buf_cstr(c1, "--io"); buf_cstr(c1, "--threads"); buf_cstr(c1, "2"); buf_cstr(c1, http_ex)
assert(run_cap(c1, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "1337") != 0, "http_client example failed")

// 2. 100 concurrent io_sleep(60) fibers on 2 OS threads
mut sleep_p = buf_new(256)
buf_line(sleep_p, "fn sleep_tree(n: int, ms: int) -> int {")
buf_line(sleep_p, "  if n <= 1 { io_sleep(ms); return 1 }")
buf_line(sleep_p, "  let half = n / 2")
buf_line(sleep_p, "  let a = spawn sleep_tree(half, ms)")
buf_line(sleep_p, "  let b = spawn sleep_tree(n - half, ms)")
buf_line(sleep_p, "  return a + b")
buf_line(sleep_p, "}")
buf_line(sleep_p, "sleep_tree(100, 60)")
run_jit_aot(build, tmp, "sleep", buf_to_str(sleep_p), "", "100", 800)

// 3. 32 concurrent HTTP/1.1 GETs to in-process delayed fiber server (50ms per request)
let ex_buf = read_all(http_ex)
let cut = u8_find(ex_buf.data, 0, ex_buf.len, "fn handle_conn")
assert(cut > 0, "could not find fn handle_conn in examples/http_client.r")
mut http_p = buf_new(cut + 1024)
buf_slice(http_p, ex_buf.data, 0, cut)
buf_line(http_p, "fn http_batch(port: int, start: int, count: int) -> int {")
buf_line(http_p, "  if count <= 1 {")
buf_line(http_p, "    mut pb = u8_buf(32)")
buf_line(http_p, "    pb[0] = 47")
buf_line(http_p, "    let plen = 1 + u8_write_int(pb, 1, start)")
buf_line(http_p, "    let path = io_string(pb, 0, plen)")
buf_str(http_p, "    let r = http_get("); buf_byte(http_p, 34); buf_str(http_p, "127.0.0.1"); buf_byte(http_p, 34); buf_line(http_p, ", port, path, 3000)")
buf_line(http_p, "    if r.err != 0 || r.status != 200 { return -100000 }")
buf_line(http_p, "    return int(io_parse(r.body))")
buf_line(http_p, "  }")
buf_line(http_p, "  let mid = count / 2")
buf_line(http_p, "  let a = spawn http_batch(port, start, mid)")
buf_line(http_p, "  let b = spawn http_batch(port, start + mid, count - mid)")
buf_line(http_p, "  return a + b")
buf_line(http_p, "}")
buf_line(http_p, "http_batch(int(io_parse(io_arg(0))), 1, 32)")

let hsrv = io_listen("127.0.0.1", 0, 128)
assert(hsrv >= 0, "http server listen failed")
let hport = io_socket(hsrv, 1)
let stop_h = atomic_i64(0)
let h_task = spawn delayed_http_serve(hsrv, stop_h)
run_jit_aot(build, tmp, "http", buf_to_str(http_p), int_to_str(hport), "528", 800)
stop_h.store(1)
let wake = io_net_dial("127.0.0.1", hport, 200)
if wake >= 0 { io_close(wake) }
await h_task
io_close(hsrv)

// 4. Timeout check: silent TCP server triggers -60 (-ETIMEDOUT)
let ssrv = io_listen("127.0.0.1", 0, 4)
assert(ssrv >= 0, "silent server listen failed")
let sport = io_socket(ssrv, 1)
let s_task = spawn silent_tcp_serve(ssrv)

mut tmo_p = buf_new(256)
buf_line(tmo_p, "fn run_tmo(port: int) -> int {")
buf_str(tmo_p, "  let fd = io_net_dial("); buf_byte(tmo_p, 34); buf_str(tmo_p, "127.0.0.1"); buf_byte(tmo_p, 34); buf_line(tmo_p, ", port, 1000)")
buf_line(tmo_p, "  if fd < 0 { return fd }")
buf_line(tmo_p, "  mut buf = u8_buf(16)")
buf_line(tmo_p, "  let r = io_net_read(fd, buf, 0, 16, 60)")
buf_line(tmo_p, "  io_close(fd)")
buf_line(tmo_p, "  return r")
buf_line(tmo_p, "}")
buf_line(tmo_p, "let r: int = spawn run_tmo(int(io_parse(io_arg(0))))")
buf_line(tmo_p, "r")
mut c4 = buf_new(256)
buf_cstr(c4, rush); buf_cstr(c4, "--io"); buf_cstr(c4, "--threads"); buf_cstr(c4, "2")
buf_cstr(c4, "-e"); buf_cstr(c4, buf_to_str(tmo_p)); buf_cstr(c4, "--"); buf_cstr(c4, int_to_str(sport))
assert(run_cap(c4, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "-60") != 0, "silent TCP timeout failed")
await s_task
io_close(ssrv)

// 5. In-process Rush TCP echo server + 8 client fibers
mut echo_p = buf_new(1024)
buf_line(echo_p, "fn accept_loop(srv: int, left: int) -> int {")
buf_line(echo_p, "  if left <= 0 { return 0 }")
buf_line(echo_p, "  let c = io_net_accept(srv, 3000)")
buf_line(echo_p, "  if c < 0 { return -1000 }")
buf_line(echo_p, "  let rest = spawn accept_loop(srv, left - 1)")
buf_line(echo_p, "  mut buf = u8_buf(16)")
buf_line(echo_p, "  let rn = io_net_read(c, buf, 0, 16, 3000)")
buf_line(echo_p, "  if rn != 4 { io_close(c); return -2000 }")
buf_line(echo_p, "  io_sleep(10)")
buf_line(echo_p, "  let wn = io_net_write(c, buf, 0, 4, 3000)")
buf_line(echo_p, "  io_close(c)")
buf_line(echo_p, "  if wn != 4 { return -3000 }")
buf_line(echo_p, "  return 1 + rest")
buf_line(echo_p, "}")
buf_line(echo_p, "fn client_one(port: int) -> int {")
buf_str(echo_p, "  let fd = io_net_dial("); buf_byte(echo_p, 34); buf_str(echo_p, "127.0.0.1"); buf_byte(echo_p, 34); buf_line(echo_p, ", port, 3000)")
buf_line(echo_p, "  if fd < 0 { return -100 }")
buf_line(echo_p, "  mut buf = u8_buf(16)")
buf_str(echo_p, "  u8_write_str(buf, 0, "); buf_byte(echo_p, 34); buf_str(echo_p, "ping"); buf_byte(echo_p, 34); buf_line(echo_p, ")")
buf_line(echo_p, "  let wn = io_net_write(fd, buf, 0, 4, 3000)")
buf_line(echo_p, "  let rn = io_net_read(fd, buf, 4, 4, 3000)")
buf_line(echo_p, "  io_close(fd)")
buf_str(echo_p, "  if wn == 4 && rn == 4 && u8_eq(buf, 4, 4, "); buf_byte(echo_p, 34); buf_str(echo_p, "ping"); buf_byte(echo_p, 34); buf_line(echo_p, ") { return 10 }")
buf_line(echo_p, "  return -200")
buf_line(echo_p, "}")
buf_line(echo_p, "fn client_batch(port: int, n: int) -> int {")
buf_line(echo_p, "  if n <= 1 { return client_one(port) }")
buf_line(echo_p, "  let m = n / 2")
buf_line(echo_p, "  let a = spawn client_batch(port, m)")
buf_line(echo_p, "  let b = spawn client_batch(port, n - m)")
buf_line(echo_p, "  return a + b")
buf_line(echo_p, "}")
buf_str(echo_p, "let srv = io_listen("); buf_byte(echo_p, 34); buf_str(echo_p, "127.0.0.1"); buf_byte(echo_p, 34); buf_line(echo_p, ", 0, 16)")
buf_line(echo_p, "let port = io_socket(srv, 1)")
buf_line(echo_p, "let s = spawn accept_loop(srv, 8)")
buf_line(echo_p, "let c = spawn client_batch(port, 8)")
buf_line(echo_p, "let res = s * 100 + c")
buf_line(echo_p, "io_close(srv)")
buf_line(echo_p, "res")
run_jit_aot(build, tmp, "echo", buf_to_str(echo_p), "", "880", 0)

// 6. 64-deep nested spawn/await chain
mut deep_p = buf_new(256)
buf_line(deep_p, "fn nest(d: int) -> int {")
buf_line(deep_p, "  if d <= 0 { io_sleep(20); return 1 }")
buf_line(deep_p, "  let t = spawn nest(d - 1)")
buf_line(deep_p, "  return 1 + t")
buf_line(deep_p, "}")
buf_line(deep_p, "nest(64)")
run_jit_aot(build, tmp, "deep", buf_to_str(deep_p), "", "65", 0)

// 7. Main-thread fallback & --io rejection
mut c7a = buf_new(128)
buf_cstr(c7a, rush); buf_cstr(c7a, "--io"); buf_cstr(c7a, "--threads"); buf_cstr(c7a, "2")
buf_cstr(c7a, "-e"); buf_cstr(c7a, "io_sleep(10); 1337")
assert(run_cap(c7a, out_p, err_p) == 0 && str_eq(str_trim_buf(read_all(out_p)), "1337") != 0, "main-thread sleep failed")

mut c7b = buf_new(128)
buf_cstr(c7b, rush); buf_cstr(c7b, "--threads"); buf_cstr(c7b, "2")
buf_cstr(c7b, "-e"); buf_cstr(c7b, "io_sleep(10)")
assert(run_cap(c7b, out_p, err_p) != 0, "io_sleep without --io should fail")

mut rm_cmd = buf_new(256)
buf_cstr(rm_cmd, "/bin/rm"); buf_cstr(rm_cmd, "-rf"); buf_cstr(rm_cmd, tmp)
io_run(rm_cmd.data, rm_cmd.len, -1, -1)

mut ok = buf_new(128)
buf_line(ok, "Non-blocking M:N fibers, kqueue reactor, HTTP/1.1 client, and TCP tests passed (pure Rush)")
io_write(1, ok.data, 0, ok.len)
0
