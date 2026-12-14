"""Concurrency, kqueue reactor, and non-blocking HTTP/1.1 client tests."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import socket
import subprocess
import sys
import threading
import time
import tempfile

build = Path(sys.argv[1]).resolve()
compiler = build / "rush-asm"
http_example = Path(__file__).resolve().parent.parent / "examples" / "http_client.r"


def run_prog(program, *args, threads=2, io=True, aot_dir=None):
    cmd = [compiler]
    if io:
        cmd.append("--io")
    if threads:
        cmd.extend(["--threads", str(threads)])
    t0 = time.monotonic()
    p = subprocess.run([*cmd, "-e", program, "--", *args], capture_output=True, timeout=15)
    dt_ms = (time.monotonic() - t0) * 1000.0
    if aot_dir is not None:
        aot_dir.mkdir(parents=True, exist_ok=True)
        src = aot_dir / "prog.r"
        asm = aot_dir / "prog.s"
        exe = aot_dir / "prog"
        src.write_text(program)
        flags = (["--io"] if io else []) + (["--threads", str(threads)] if threads else [])
        emit = subprocess.run([compiler, *flags, "--emit-asm", src], capture_output=True, timeout=15)
        assert emit.returncode == 0, emit.stderr
        asm.write_bytes(emit.stdout)
        subprocess.run(
            ["clang", "-arch", "arm64", "-Wl,-dead_strip", asm,
             build / "obj/aot_main.o", build / "librush_asm.a", "-o", exe],
            check=True, timeout=15,
        )
        ap = subprocess.run([exe, *args], capture_output=True, timeout=15)
        assert ap.returncode == p.returncode and ap.stdout == p.stdout, (ap, p)
    return p, dt_ms


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)

    # 1. Self-contained HTTP/1.1 example runs cleanly in JIT and AOT
    p_ex = subprocess.run([compiler, "--io", "--threads", "2", http_example], capture_output=True, timeout=15)
    assert p_ex.returncode == 0 and p_ex.stdout == b"1337\n", p_ex

    # 2. 100 concurrent io_sleep(60) fibers on 2 OS threads complete far faster than sequential 3000ms
    sleep_prog = """
fn sleep_tree(n: int, ms: int) -> int {
  if n <= 1 {
    io_sleep(ms)
    return 1
  }
  let half = n / 2
  let a = spawn sleep_tree(half, ms)
  let b = spawn sleep_tree(n - half, ms)
  return a + b
}
sleep_tree(100, 60)
"""
    p, dt_ms = run_prog(sleep_prog, threads=2, aot_dir=root / "sleep")
    assert p.returncode == 0 and p.stdout == b"100\n", p
    assert dt_ms < 800, f"Expected non-blocking 100x60ms sleep on 2 threads, took {dt_ms:.1f}ms"

    # 3. 32 concurrent HTTP/1.1 GET requests with 50ms server delay on 2 OS threads
    class DelayedHandler(BaseHTTPRequestHandler):
        def do_GET(self):
            time.sleep(0.05)
            idx = int(self.path.strip("/") or "0")
            body = str(idx).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, fmt, *args):
            pass

    srv = ThreadingHTTPServer(("127.0.0.1", 0), DelayedHandler)
    port = srv.server_address[1]
    srv_thr = threading.Thread(target=srv.serve_forever, daemon=True)
    srv_thr.start()
    try:
        http_prefix = http_example.read_text().split("fn handle_conn")[0]
        http_bench = http_prefix + """
fn http_batch(port: int, start: int, count: int) -> int {
  if count <= 1 {
    let pb = u8_buf(32)
    pb[0] = 47
    let plen = 1 + u8_write_int(pb, 1, start)
    let path = io_string(pb, 0, plen)
    let r = http_get("127.0.0.1", port, path, 3000)
    if r.err != 0 || r.status != 200 { return -100000 }
    return int(io_parse(r.body))
  }
  let mid = count / 2
  let a = spawn http_batch(port, start, mid)
  let b = spawn http_batch(port, start + mid, count - mid)
  return a + b
}
http_batch(int(io_parse(io_arg(0))), 1, 32)
"""
        (root / "http").mkdir(exist_ok=True)
        (root / "sleep").mkdir(exist_ok=True)
        (root / "echo").mkdir(exist_ok=True)
        (root / "deep").mkdir(exist_ok=True)
        p, dt_ms = run_prog(http_bench, str(port), threads=2, aot_dir=root / "http")
        expected_sum = sum(range(1, 33))  # 528
        assert p.returncode == 0 and p.stdout == f"{expected_sum}\n".encode(), (p, dt_ms)
        assert dt_ms < 800, f"Expected non-blocking 32x50ms HTTP on 2 threads, took {dt_ms:.1f}ms"
    finally:
        srv.shutdown()
        srv.server_close()

    # 4. Timeout check: silent server triggers -60 (-ETIMEDOUT) on io_net_read
    silent = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    silent.bind(("127.0.0.1", 0))
    silent.listen(4)
    silent_port = silent.getsockname()[1]
    accepted = []

    def accept_silent():
        try:
            conn, _ = silent.accept()
            accepted.append(conn)
        except OSError:
            pass

    athr = threading.Thread(target=accept_silent, daemon=True)
    athr.start()
    try:
        tmo_prog = """
fn run_tmo(port: int) -> int {
  let fd = io_net_dial("127.0.0.1", port, 1000)
  if fd < 0 { return fd }
  let buf = u8_buf(16)
  let r = io_net_read(fd, buf, 0, 16, 60)
  io_close(fd)
  return r
}
let r: int = spawn run_tmo(int(io_parse(io_arg(0))))
r
"""
        p, _ = run_prog(tmo_prog, str(silent_port), threads=2)
        assert p.returncode == 0 and p.stdout == b"-60\n", p
    finally:
        silent.close()
        athr.join(timeout=2)
        for c in accepted:
            c.close()

    # 5. In-process Rush TCP server + 8 client fibers on 2 threads + io_net_accept
    tcp_prog = """
fn accept_loop(srv: int, left: int) -> int {
  if left <= 0 { return 0 }
  let c = io_net_accept(srv, 3000)
  if c < 0 { return -1000 }
  let rest = spawn accept_loop(srv, left - 1)
  let buf = u8_buf(16)
  let rn = io_net_read(c, buf, 0, 16, 3000)
  if rn != 4 { io_close(c); return -2000 }
  io_sleep(10)
  let wn = io_net_write(c, buf, 0, 4, 3000)
  io_close(c)
  if wn != 4 { return -3000 }
  return 1 + rest
}

fn client_one(port: int) -> int {
  let fd = io_net_dial("127.0.0.1", port, 3000)
  if fd < 0 { return -100 }
  let buf = u8_buf(16)
  u8_write_str(buf, 0, "ping")
  let wn = io_net_write(fd, buf, 0, 4, 3000)
  let rn = io_net_read(fd, buf, 4, 4, 3000)
  io_close(fd)
  if wn == 4 && rn == 4 && u8_eq(buf, 4, 4, "ping") { return 10 }
  return -200
}

fn client_batch(port: int, n: int) -> int {
  if n <= 1 { return client_one(port) }
  let m = n / 2
  let a = spawn client_batch(port, m)
  let b = spawn client_batch(port, n - m)
  return a + b
}

let srv = io_listen("127.0.0.1", 0, 16)
let port = io_socket(srv, 1)
let s = spawn accept_loop(srv, 8)
let c = spawn client_batch(port, 8)
let res = s * 100 + c
io_close(srv)
res
"""
    p, _ = run_prog(tcp_prog, threads=2, aot_dir=root / "echo")
    assert p.returncode == 0 and p.stdout == b"880\n", p

    # 6. 64-deep nested spawn/await fiber chain on 2 OS threads with leaf io_sleep
    deep_prog = """
fn nest(d: int) -> int {
  if d <= 0 {
    io_sleep(20)
    return 1
  }
  let t = spawn nest(d - 1)
  return 1 + t
}
nest(64)
"""
    p, _ = run_prog(deep_prog, threads=2, aot_dir=root / "deep")
    assert p.returncode == 0 and p.stdout == b"65\n", p

    # 7. Main-thread fallback (no spawn) & --io rejection check
    p_main, _ = run_prog("io_sleep(10); 1337", threads=2)
    assert p_main.returncode == 0 and p_main.stdout == b"1337\n", p_main
    p_rej, _ = run_prog("io_sleep(10)", threads=2, io=False)
    assert p_rej.returncode != 0, p_rej

print("Non-blocking M:N fibers, kqueue reactor, HTTP/1.1 client, and TCP tests passed")
