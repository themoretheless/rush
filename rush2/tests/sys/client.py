#!/usr/bin/env python3
"""client.py RUSH   the client of std/http.rush, as machine code, against a server on this machine that answers piece by piece, falls silent,
breaks off and sends damaged heads. `http.stream` is hidden from programs, so the program is a module in a copy of the library."""
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OK = b"HTTP/1.1 200 OK\r\n"
PATHS = {                                                         # each part comes a tenth of a second after the one before
    "/pieces": [OK + b"Transfer-Encoding: chunked\r\n\r\n", b"3\r\nabc\r\n", b"2\r\nd", b"e\r\n1\r\nf\r\n", b"0\r\n\r\n"],
    "/length": [OK + b"Content-Length: 6\r\n\r\nab", b"cd", b"efXXX"],
    "/end": [OK, b"\r\n", b"ab", b"cd"],
    "/first": [b"HTTP/1.1 100 Continue\r\n\r\n", b"HTTP/1.1 103 Early Hints\r\nLink: x\r\n\r\n", OK + b"Content-Length: 2\r\n\r\nok"],
    "/wait": [b"HTTP/1.1 429 Too Many Requests\r\nRetry-After: 7\r\nContent-Length: 9\r\n\r\n", b"slow down"],
    "/cut": [OK + b"Content-Length: 6\r\n\r\nab"],
    "/cut2": [OK + b"Transfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n"],
    "/silent": [OK + b"Content-Length: 6\r\n\r\nab", 1.5, b"cdef"],
    "/twice": [OK + b"Content-Length: 1\r\nContent-Length: 2\r\n\r\nab"],
    "/endless": [OK + b"Transfer-Encoding: chunked\r\n\r\n"] + [b"5\r\nabcde\r\n"] * 100,
    "/none": [],
}
PROGRAM = '''
fn told(r: Response ! Error, got: String) -> String { match r { Ok(x) => f"{x.status} {got} {x.headers.get("retry-after") ?? "-"} {x.body.len()}", Err(e) => f"{e.kind} after {got}" } }

pub fn go(port: str) {
    for p in ["pieces", "length", "end", "first", "wait", "cut", "cut2", "silent", "twice", "endless", "none"] {
        mut got = ""
        mut count = 0
        let r = http.stream(Request(url: f"http://127.0.0.1:{port}/{p}"), Duration.from_secs(20), Duration.from_secs(1), |piece| { got += str.from_utf8_lossy(piece); count += 1; count < 4 })
        print(f"{p}: {told(r, got)}")
        if p == "endless" || p == "silent" { continue }
        print(f"  get: {match http.get(f"http://127.0.0.1:{port}/{p}", timeout: Duration.from_secs(20), check: false) { Ok(x) => f"{x.status} {str.from_utf8_lossy(x.body)}", Err(e) => f"{e.kind}" }}")
    }
}
'''
WANT = """pieces: 200 abcdef - 0
  get: 200 abcdef
length: 200 abcdef - 0
  get: 200 abcdef
end: 200 abcd - 0
  get: 200 abcd
first: 200 ok - 0
  get: 200 ok
wait: 429  7 9
  get: 429 slow down
cut: Closed after ab
  get: Closed
cut2: Closed after abc
  get: Closed
silent: Timeout after ab
twice: Format after 
  get: Format
endless: 200 abcdeabcdeabcdeabcde - 0
none: Closed after 
  get: Closed
"""


def serve(s):
    try:
        head = b""
        while b"\r\n\r\n" not in head:
            head += s.recv(65536)
        for part in PATHS[head.split(b" ")[1].decode()]:
            if isinstance(part, float):
                time.sleep(part)
                continue
            s.sendall(part)
            time.sleep(0.1)
    except OSError:
        pass
    s.close()


l = socket.create_server(("127.0.0.1", 0), backlog=64)


def loop():
    while True:
        threading.Thread(target=serve, args=(l.accept()[0],), daemon=True).start()


threading.Thread(target=loop, daemon=True).start()
top = tempfile.mkdtemp(prefix="rush-client-")
std = top + "/std"
shutil.copytree(os.path.join(ROOT, "std"), std)
open(std + "/probe.rush", "w").write(PROGRAM)
os.mkdir(top + "/app")                                            # not beside `std`, which would make it a part of the program
open(top + "/app/main.rush", "w").write("fn main() { probe.go(env.args()[0]) }\n")
how = os.environ.get("RUSH_HOW", "").split()
r = subprocess.run([os.path.abspath(sys.argv[1]), "build"] + how + ["--std", std, "-o", top + "/program", top + "/app/main.rush"], stdin=subprocess.DEVNULL, capture_output=True, timeout=120)
out = (r.stdout + r.stderr).decode()
if r.returncode == 0:
    try:
        r = subprocess.run([top + "/program", str(l.getsockname()[1])], stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
        out = (r.stdout + r.stderr).decode("utf-8", "replace")
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode() + "took more than a minute"
shutil.rmtree(top, ignore_errors=True)
if out != WANT:
    print("client: other than expected\n" + out[:3000])
    sys.exit(1)
print("client: ok")
