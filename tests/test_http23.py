"""Tests for HTTP/2 (TLS+ALPN h2 + HPACK) and HTTP/3 (OpenSSL QUIC + QPACK)."""
from pathlib import Path
import socket
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time

build = Path(sys.argv[1]).resolve()
compiler = build / "rush-asm"
root_dir = Path(__file__).resolve().parent.parent
h2_example = root_dir / "examples" / "http2_client.r"
h3_example = root_dir / "examples" / "http3_client.r"


def recv_exact(sock, n):
    out = bytearray()
    while len(out) < n:
        chunk = sock.recv(n - len(out))
        if not chunk:
            raise EOFError(f"wanted {n}, got {len(out)}")
        out.extend(chunk)
    return bytes(out)


def h2_frame(ftype, flags, sid, payload):
    ln = len(payload)
    hdr = bytes([(ln >> 16) & 255, (ln >> 8) & 255, ln & 255, ftype, flags]) + struct.pack("!I", sid & 0x7FFFFFFF)
    return hdr + payload


def decode_hpack_path(block):
    idx = block.find(b"/")
    assert idx >= 0, block
    end = idx + 1
    while end < len(block) and 48 <= block[end] <= 57:
        end += 1
    return int(block[idx + 1:end])


def compile_aot(work_dir, name, src_path):
    asm = work_dir / f"{name}.s"
    exe = work_dir / name
    emit = subprocess.run([compiler, "--io", "--threads", "2", "--emit-asm", src_path],
                          capture_output=True, timeout=15)
    assert emit.returncode == 0, emit.stderr
    asm.write_bytes(emit.stdout)
    subprocess.run(
        ["clang", "-arch", "arm64", "-Wl,-dead_strip", asm,
         build / "obj/aot_main.o", build / "librush_asm.a", "-o", exe],
        check=True, timeout=15,
    )
    return exe


with tempfile.TemporaryDirectory() as temp:
    tmp = Path(temp)
    cert = tmp / "cert.pem"
    key = tmp / "key.pem"
    subprocess.run([
        "openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1",
        "-keyout", key, "-out", cert, "-days", "1", "-nodes", "-subj", "/CN=localhost",
        "-addext", "subjectAltName=DNS:localhost,IP:127.0.0.1",
    ], check=True, capture_output=True)

    # 1. HTTP/2 interoperability test against Python TLS + ALPN 'h2' server (JIT + AOT)
    sctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    sctx.load_cert_chain(certfile=cert, keyfile=key)
    sctx.set_alpn_protocols(["h2"])

    raw_srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    raw_srv.bind(("127.0.0.1", 0))
    raw_srv.listen(8)
    h2_port = raw_srv.getsockname()[1]

    srv_notes = {"acks": 0, "pings": 0, "alpn": None, "errs": []}

    def h2_server():
        for _ in range(2):  # 1 JIT run + 1 AOT run
            try:
                conn_raw, _ = raw_srv.accept()
                conn = sctx.wrap_socket(conn_raw, server_side=True)
                srv_notes["alpn"] = conn.selected_alpn_protocol()
                assert srv_notes["alpn"] == "h2", srv_notes["alpn"]

                preface = recv_exact(conn, 24)
                assert preface == b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n", preface

                # Send server SETTINGS (MAX_CONCURRENT_STREAMS = 100) + PING
                conn.sendall(h2_frame(0x4, 0, 0, struct.pack("!HI", 3, 100)))
                conn.sendall(h2_frame(0x6, 0, 0, b"12345678"))

                streams = {}
                got_settings_ack = False
                got_ping_ack = False
                while len(streams) < 8 or not got_settings_ack or not got_ping_ack:
                    hdr = recv_exact(conn, 9)
                    ln = (hdr[0] << 16) | (hdr[1] << 8) | hdr[2]
                    ft, fl = hdr[3], hdr[4]
                    sid = struct.unpack("!I", hdr[5:9])[0] & 0x7FFFFFFF
                    pl = recv_exact(conn, ln) if ln else b""
                    if ft == 0x4:
                        if fl & 1:
                            got_settings_ack = True
                        else:
                            conn.sendall(h2_frame(0x4, 1, 0, b""))
                    elif ft == 0x6:
                        if (fl & 1) and pl == b"12345678":
                            got_ping_ack = True
                    elif ft == 0x1:
                        streams[sid] = decode_hpack_path(pl)

                if got_settings_ack:
                    srv_notes["acks"] += 1
                if got_ping_ack:
                    srv_notes["pings"] += 1

                # Reply out-of-order with interleaved multi-chunk DATA frames, mixing indexed & literal :status 200
                sids = sorted(streams.keys(), reverse=True)
                for i, sid in enumerate(sids):
                    hblock = bytes([0x88]) if (i % 2 == 0) else bytes([0x08, 0x03]) + b"200"
                    conn.sendall(h2_frame(0x1, 0x4, sid, hblock))
                for sid in sids:
                    txt = str(streams[sid] * 10).encode()
                    conn.sendall(h2_frame(0x0, 0x0, sid, txt[:1]))
                for sid in reversed(sids):
                    txt = str(streams[sid] * 10).encode()
                    conn.sendall(h2_frame(0x0, 0x1, sid, txt[1:]))
                conn.close()
            except Exception as e:
                srv_notes["errs"].append(repr(e))

    sthr = threading.Thread(target=h2_server, daemon=True)
    sthr.start()
    try:
        h2_exe = compile_aot(tmp, "h2_aot", h2_example)
        expected_h2 = str(sum(i * 10 for i in range(1, 9))).encode() + b"\n"  # 360
        for cmd in ([compiler, "--io", "--threads", "2", h2_example, "--"], [h2_exe]):
            p = subprocess.run([*cmd, "127.0.0.1", str(h2_port), "8"], capture_output=True, timeout=15)
            assert p.returncode == 0 and p.stdout == expected_h2, (cmd, p, srv_notes)
    finally:
        sthr.join(timeout=5)
        raw_srv.close()

    assert not srv_notes["errs"], srv_notes
    assert srv_notes["alpn"] == "h2" and srv_notes["acks"] == 2 and srv_notes["pings"] == 2, srv_notes

    # 2. In-process Rush HTTP/2 server + client over TLS ALPN 'h2' (--threads 2)
    h2_self = tmp / "h2_self.r"
    h2_self.write_text(h2_example.read_text().split("if io_argc()")[0] + """
fn rush_h2_srv(srv: int, cert: str, key: str) -> int {
  let c = io_net_accept(srv, 3000)
  if c < 0 { return c }
  let ctx = io_tls_make(0, cert, key)
  io_tls_alpn(ctx, "h2")
  let tls = io_tls_start(ctx, c, "")
  let dummy = u8_buf(8)
  if io_tls_net(tls, 0, dummy, 0, 0, 3000) != 1 { return -10 }
  if str_hash(io_tls_proto(tls)) != str_hash("h2") { return -11 }

  let pbuf = u8_buf(33)
  if h2_read_exact(tls, pbuf, 0, 24, 3000) != 24 { return -12 }
  // Read client SETTINGS + 2 HEADERS frames
  let hdr = u8_buf(9)
  let pay = u8_buf(1024)
  let vals = i64_buf(2)
  mut got = 0
  while got < 2 {
    if h2_read_exact(tls, hdr, 0, 9, 3000) != 9 { return -13 }
    let ln = (hdr[0] << 16) + (hdr[1] << 8) + hdr[2]
    let ft = hdr[3]
    let fl = hdr[4]
    let sid = ((hdr[5] & 127) << 24) + (hdr[6] << 16) + (hdr[7] << 8) + hdr[8]
    if ln > 0 { h2_read_exact(tls, pay, 0, ln, 3000) }
    if ft == 4 && (fl & 1) == 0 { h2_send_ack(tls, 4, pay, 0, 3000) }
    if ft == 1 {
      vals[got] = sid
      got += 1
    }
  }
  let w = u8_buf(64)
  for k in irange(0, 2) {
    let sid = vals[k]
    w[9] = 136                  // HPACK static :status 200
    h2_write_frame_hdr(w, 0, 1, 1, 4, sid)
    io_tls_net(tls, 2, w, 0, 10, 3000)
    let bl = u8_write_int(w, 9, sid * 100)
    h2_write_frame_hdr(w, 0, bl, 0, 1, sid)
    io_tls_net(tls, 2, w, 0, 9 + bl, 3000)
  }
  io_tls_net(tls, 4, dummy, 0, 0, 3000)
  io_tls_free(tls); io_tls_free(ctx); io_close(c)
  return 0
}

let srv = io_listen("127.0.0.1", 0, 8)
let port = io_socket(srv, 1)
let st = spawn rush_h2_srv(srv, io_arg(0), io_arg(1))
let res = h2_batch_sum("127.0.0.1", port, 2, 1, io_arg(0), 3000)
let sr: int = st
io_close(srv)
if sr == 0 && res == 400 { 1337 } else { -1 }
""")
    h2_self_exe = compile_aot(tmp, "h2_self_aot", h2_self)
    for cmd in ([compiler, "--io", "--threads", "2", h2_self, "--"], [h2_self_exe]):
        p = subprocess.run([*cmd, str(cert), str(key)], capture_output=True, timeout=15)
        assert p.returncode == 0 and p.stdout == b"1337\n", (cmd, p)

    # 3. HTTP/3 (OpenSSL 3.5 QUIC + QPACK + ALPN 'h3', 8 multiplexed streams) in JIT + AOT
    h3_exe = compile_aot(tmp, "h3_aot", h3_example)
    for cmd in ([compiler, "--io", "--threads", "2", h3_example, "--"], [h3_exe]):
        t0 = time.monotonic()
        p = subprocess.run([*cmd, str(cert), str(key)], capture_output=True, timeout=15)
        dt_ms = (time.monotonic() - t0) * 1000.0
        assert p.returncode == 0 and p.stdout == b"1337\n", (cmd, p)
        assert dt_ms < 800, f"HTTP/3 8x40ms multiplexed run took {dt_ms:.1f}ms"

    # 4. --io gate and invalid handle diagnostics
    for expr in ('io_tls_alpn(0, "h2")', 'io_quic_ctx(2, "", "", "h3")'):
        p = subprocess.run([compiler, "-e", expr], capture_output=True, timeout=10)
        assert p.returncode != 0, (expr, p)
    for expr, exp in [
        ('io_tls_alpn(-1, "h2")', b"-22\n"),
        ('io_quic_ctx(5, "", "", "h3")', b"-22\n"),
        ('io_quic_port(-1)', b"-22\n"),
        ('io_quic_close(-1)', b"-22\n"),
        ('io_quic_read(-1, u8_buf(4), 0, 4, 10)', b"-22\n"),
    ]:
        p = subprocess.run([compiler, "--io", "-e", expr], capture_output=True, timeout=10)
        assert p.returncode == 0 and p.stdout == exp, (expr, p)

print("HTTP/2 (TLS+ALPN+HPACK) and HTTP/3 (QUIC+QPACK) JIT & AOT tests passed")
