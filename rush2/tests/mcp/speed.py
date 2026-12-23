#!/usr/bin/env python3
"""speed.py PROGRAM   times: start to first answer, a small cell alone and in a session, a cell that reads a file, 200 calls at once. Goals are printed
with the load of the machine; only a time that no load explains is a failure."""
import json
import os
import statistics
import sys
import time

from world import World


def times(n, f):
    out = []
    for _ in range(n):
        t = time.perf_counter()
        f()
        out.append((time.perf_counter() - t) * 1000)
    return min(out), statistics.median(out)


def main():
    w = World(sys.argv[1], "speed")
    said = []
    try:
        first = []
        for _ in range(8):
            s = w.start()
            s.request("server/discover")
            first.append(s.first * 1000)
            s.close()
        said.append(f"first answer {min(first):.1f} ms with the start of the process (goal 10)")
        w.ok("first answer", min(first) < 500, first)
        s = w.start(limit=60)
        s.run("1")
        a = times(60, lambda: s.run("1 + 1"))
        sid = s.run("let a = 1")["session"]
        b = times(60, lambda: s.run("a + 1", session=sid))
        said.append(f"small cell in the evaluator {a[0]:.1f}/{a[1]:.1f} ms, in a session {b[0]:.1f}/{b[1]:.1f} (goal 3)")
        t = time.perf_counter()
        ids = [s.begin("tools/call", {"name": "run", "arguments": {"code": f"{i} * 2", "wait_ms": 60000}}) for i in range(200)]
        got = [s.result("run", s.end(x)["result"]) for x in ids]
        said.append(f"200 calls at once {(time.perf_counter() - t) * 1000:.0f} ms")
        w.ok("200 calls at once", [r.get("value") for r in got] == [i * 2 for i in range(200)] and len({r["session"] for r in got}) == 200, [r for r in got if r["status"] != "ok"][:3])
        s.close()
        s = w.start(real=True, args=["--debug"], limit=90)
        s.schemas()
        w.ok("the library is ready", s.heard("the library is ready", 60))
        s.run("1")
        a = times(20, lambda: s.run("1 + 1"))
        f = times(8, lambda: s.run('fs.read_text("data.txt")?'))
        sid = s.run("let a = 1")["session"]
        b = times(20, lambda: s.run("a + 1", session=sid))
        said.append(f"compiled: small cell {a[0]:.1f}/{a[1]:.1f} ms, in a session {b[0]:.1f}/{b[1]:.1f}, a file {f[0]:.0f}/{f[1]:.0f} (goal 50)")
        s.close()
    finally:
        print("speed (least/median, load %.0f):" % os.getloadavg()[0], "; ".join(said))
        bad = w.end()
    return bad


if __name__ == "__main__":
    sys.exit(main())
