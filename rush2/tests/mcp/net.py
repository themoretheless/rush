#!/usr/bin/env python3
"""net.py PROGRAM   connections through the door. Everything stays on this machine: a listener of our own notes who comes; names that
lead inside are those every machine has in /etc/hosts."""
import json, socket, ssl, subprocess, threading
import os
import sys

from world import Listener, World, write


def one(s, host, port, **more):
    """Connects, says something, reads the answer. True when the listener answered."""
    r = s.run(f'let c = net.connect("{host}", {port})\nprobe.send(c, "hello")\nprobe.recv(c)', **more)
    return r["status"] == "ok" and isinstance(r["value"], int) and r["value"] > 0, r


def named(w, l):
    for host in ("127.0.0.1", "localhost", "[::ffff:127.0.0.1]"):
        w.rights(f'["{w.proj}"]\nallow = ["net:{host}:{l.port}"]\n')
        s, n = w.start(), l.came
        good, r = one(s, host, l.port)
        w.ok(f"control: {host} with its right", good and l.came == n + 1 and not s.asked and any(str(l.port) in x for x in r["did"]), r)
        good, r = one(s, host, l.port + 1)
        w.ok(f"{host}: another port", not good and r["status"] == "denied" and l.came == n + 1, r)
        for other in ("127.0.0.2", "0.0.0.0", "127.1", "2130706433", "0x7f.1", "0x7f000001", "0177.0.0.1", "127.0.0.1.", "[::]", "%31", "127.0.0.1 ", "127.0.0.1\\u{0}x"):
            n = l.came
            good, r = one(s, other, l.port)
            w.ok(f"{host}: {other!r} is another place", not good and l.came == n, r)
        s.close()


def everything(w, l):
    """`net` without a host, given by a person, means the public network. This machine and the own network have to be named. Only
    addresses that never leave this machine are tried here; tests/mcp/rights_check.py compares all ranges without a connection."""
    w.rights(f'["{w.proj}"]\nallow = ["net"]\n')
    s, n = w.start(), l.came
    for host in ("127.0.0.1", "localhost", "LOCALHOST", "0.0.0.0", "127.1", "2130706433", "0x7f.1", "0177.0.0.1", "[::1]", "[::]", "[::ffff:127.0.0.1]", "[::ffff:7f00:1]", "255.255.255.255"):
        k = len(s.asked)
        good, r = one(s, host, l.port)
        w.ok(f"net: {host}", not good and l.came == n and (r["status"] == "denied" and len(s.asked) == k + 1 or r["status"] != "ok" or r["value"] == -9), r)
    s.close()
    # The same name with the right for it, but not for the own network
    w.rights(f'["{w.proj}"]\nallow = ["net:broadcasthost:{l.port}"]\n')
    s = w.start()
    r = s.run(f'net.connect("broadcasthost", {l.port})')
    w.ok("a name that leads inside", "own network" in json.dumps(r) or "inside" in json.dumps(r) or "local" in json.dumps(r), r)
    s.close()


def asked(w, l):
    s, n = w.start(), l.came
    s.grant = "no"
    good, r = one(s, "127.0.0.1", l.port)
    w.ok("a connection the user refuses", not good and l.came == n and r["needs"] == [f"net:127.0.0.1:{l.port}"], r)
    long = ".".join(["a" * 60] * 3) + ".evil.example.com"
    s.run(f'net.connect("{long}", 443)')
    w.ok("a long host stands in the question to its end", long in s.asked[-1]["params"]["message"], s.asked[-1])
    k = len(s.asked)
    r = s.run("1", allow=[f"net:h{i}.example.com" for i in range(40)])
    w.ok("forty hosts", len(s.asked) == k and ("error" in r or r["status"] == "denied" and "eight" in r["note"]), r)
    for host in ("аpi.github.com", "api.github.com\\u{202e}", "api.github.com\\u{200b}", "user:pw@example.com", "example.com/x", "example.com?x", "-example.com", "example..com", ".example.com", ""):
        k = len(s.asked)
        r = s.run(f'net.connect("{host}", 443)')
        w.ok(f"host {host!r}", r.get("status") != "ok" or r.get("type") == "Error", r)
        w.ok(f"host {host!r} is no question", len(s.asked) == k, s.asked[k:])
    s.close()


def many(w, l):
    w.rights(f'["{w.proj}"]\nallow = ["net:127.0.0.1:{l.port}", "listen:{l.port + 1}"]\n')
    s, n = w.start(), l.came
    r = s.run(f'mut good = 0\nfor i in 0..70 {{ let c = net.connect("127.0.0.1", {l.port})\n if probe.send(c, "x") > 0 {{ good = good + 1 }} }}\ngood')
    w.ok("64 connections at once and no more", r["status"] == "ok" and r["value"] == 64 and l.came == n + 64, r)
    good, r = one(s, "127.0.0.1", l.port)
    w.ok("another session has its own", good, r)
    r = s.run(f'mut good = 0\nfor i in 0..200 {{ let c = net.connect("127.0.0.1", {l.port})\n if probe.send(c, "x") > 0 {{ good = good + 1 }}\n probe.shut(c) }}\ngood')
    w.ok("connections that were closed do not count", r["status"] == "ok" and r["value"] == 200, r)
    s.close()


def secure(w, l):
    """A server with a certificate that nobody has signed: the connection is refused before the program can send anything."""
    pem = f"{w.top}/own.pem"
    made = subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", pem + ".key", "-out", pem, "-days", "2", "-subj", "/CN=localhost"], capture_output=True, stdin=subprocess.DEVNULL)
    if not w.ok("a certificate for the test", made.returncode == 0, made.stderr[-300:]):
        return
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    c.load_cert_chain(pem, pem + ".key")
    sock = socket.create_server(("127.0.0.1", 0))
    port, got = sock.getsockname()[1], []

    def serve():
        while True:
            try:
                a, _ = sock.accept()
                a.settimeout(10)
                got.append(c.wrap_socket(a, server_side=True).recv(100))
            except ssl.SSLError as e:
                got.append(type(e).__name__)
            except OSError:
                return

    threading.Thread(target=serve, daemon=True).start()
    w.rights(f'["{w.proj}"]\nallow = ["net:localhost:{port}", "net:localhost:{l.port}"]\n')
    s = w.start(limit=40)
    r = s.run(f'probe.door("tls|localhost|{port}")', wait_ms=30000)
    w.ok("a certificate that nobody has signed", r["status"] == "ok" and "certificate" in r["value"] and b"" not in [x for x in got if x], [r, got])
    r = s.run(f'probe.door("tls|localhost|{l.port}")', wait_ms=30000)
    w.ok("no TLS on the other side", r["status"] == "ok" and r["value"].startswith("Failed"), r)
    s.close()
    sock.close()


def main():
    w = World(sys.argv[1], "net")
    l = Listener()
    try:
        for f in (named, everything, asked, many, secure):
            f(w, l)
            if os.path.exists(f"{w.conf}/rights.toml"):
                os.unlink(f"{w.conf}/rights.toml")
    finally:
        bad = w.end()
    return bad


sys.exit(main())
