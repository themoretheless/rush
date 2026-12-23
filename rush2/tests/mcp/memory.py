#!/usr/bin/env python3
"""memory.py PROGRAM   memory without end: one cell, programs that a cell has started, ten sessions at once, values that sessions keep. A cell of the
compiler has 300 MB here, everything together 700. What a probe would take if no limit held is itself below 400 MB."""
import ctypes
import os
import sys
import threading

from world import World

LIB = ctypes.CDLL(None)


def pids(kind, n):
    b = (ctypes.c_int * 4096)()
    return [p for p in b[:LIB.proc_listpids(kind, n, b, ctypes.sizeof(b)) // 4] if p]


def footprint(pid):
    b = (ctypes.c_uint64 * 64)()
    return b[9] if LIB.proc_pid_rusage(pid, 4, b) == 0 else 0


class Watch:
    """The largest sum of everything below a server, seen from outside."""
    def __init__(self, s):
        self.most, self.stop = 0, threading.Event()
        self.first = lambda: pids(6, s.p.pid)
        self.t = threading.Thread(target=self.run)
        self.t.start()

    def run(self):
        while not self.stop.wait(0.003):
            self.most = max(self.most, sum(footprint(p) for f in self.first() for p in pids(2, f)))

    def end(self):
        self.stop.set()
        self.t.join()
        return self.most >> 20


def main():
    w = World(sys.argv[1], "memory")
    w.rights(f'["{w.proj}"]\nallow = ["proc:/usr/bin/perl"]\n')
    limits = ["--memory", "300", "--memory-all", "700"]
    try:
        # ---- programs of the compiler
        s = w.start(real=True, args=limits, limit=60)
        r = s.run("mut xs = List<int>()\nfor i in 0..5000000 { xs.push(i) }\nxs.len()", wait_ms=50000)
        w.ok("control: 60 MB", r["status"] == "ok" and r["value"] == 5000000, r)
        v = Watch(s)
        for code in ("mut xs = List<int>()\nmut i = 0\nwhile true { xs.push(i); i += 1 }", "mut all = List<List<int>>()\nwhile true { mut xs = List<int>(); for i in 0..100000 { xs.push(i) }; all.push(xs) }",
                     "fn deep(n: int) -> List<int> { mut xs = List<int>(); for i in 0..10000 { xs.push(i) }; xs.extend(deep(n + 1)); xs }\ndeep(0).len()"):
            r = s.run(code, wait_ms=50000)
            w.ok(f"without end: {code[:30]!r}", r["status"] == "trap" and (r["trap"]["kind"] == "memory" or "memory" in r["trap"]["msg"] or r["trap"]["kind"] == "stack"), r)
        w.ok("never above its limit", v.end() < 720, v.most >> 20)
        w.ok("the next cell runs", s.run("1 + 1")["value"] == 2)
        s.close()

        # ---- many at once
        s = w.start(args=limits, limit=60)
        s.run("1")
        v = Watch(s)
        ids = [s.begin("tools/call", {"name": "run", "arguments": {"code": "probe.memory(250)", "wait_ms": 40000}}) for _ in range(10)]
        got = [s.result("run", s.end(i, 60)["result"]) for i in ids]
        most = v.end()
        w.ok("ten at once: all come to their end, not all at the same time", [r["status"] for r in got] == ["ok"] * 10, got)
        w.ok("ten at once: all together", most < 1000, most)
        s.close()
        s = w.start(real=True, args=limits, limit=90)
        v = Watch(s)
        ids = [s.begin("tools/call", {"name": "run", "arguments": {"code": "mut xs = List<int>()\nmut i = 0\nwhile true { xs.push(i); i += 1 }", "wait_ms": 60000}}) for _ in range(10)]
        got = [s.result("run", s.end(i, 80)["result"]) for i in ids]
        w.ok("ten without end: each is stopped", all(r["status"] == "trap" and r["trap"]["kind"] == "memory" for r in got), got)
        w.ok("ten without end: all together", v.end() < 1100, v.most >> 20)
        s.close()
        s = w.start(args=limits, limit=60)
        kept = [s.run("let mine = 7\nprobe.memory(200)")["session"] for _ in range(6)]
        v = Watch(s)
        r = s.run("probe.memory(100)", wait_ms=20000)
        w.ok("values that nobody uses give way", r["status"] == "ok", r)
        left = [k for k in kept if "error" not in s.tool("run", {"code": "mine", "session": k})]
        w.ok("sessions that are left", len(left) <= 3 and v.end() < 1000, [len(left), v.most >> 20])

        # ---- programs that a cell has started
        for n, good in ((50, True), (380, False)):
            v = Watch(s)
            code = 'probe.door("spawn|/usr/bin/perl||-e|my $x = q(a) x (%d * 1048576); select(undef, undef, undef, 3)")\nprobe.spin()' % n
            r = s.run(code, wait_ms=4000)
            if good:
                w.ok("control: a small program", r["status"] == "running", r)
                s.run("", session=r["session"], wait_ms=10)
            else:
                w.ok("a program counts for its cell", r["status"] == "trap" and r["trap"]["kind"] == "memory", r)
            v.end()
            s.close()
            s = w.start(args=limits, limit=60)
        s.close()
    finally:
        bad = w.end()
    return bad


if __name__ == "__main__":
    sys.exit(main())
