#!/usr/bin/env python3
"""limits.py PROGRAM   cells that take too much: memory, time, output, descriptors, disk, depth, and files that change under the hands of the
server. The limits of the server are set small, so that nothing gets full if one of them does not hold."""
import json
import os
import sys
import threading
import time

from world import World, gone, strangers


def pids(s, session):
    r = s.run("probe.pid()", session=session)
    return r["value"]


def main():
    w = World(sys.argv[1], "limits")
    os.makedirs(f"{w.proj}/out")
    w.rights(f'["{w.proj}"]\nallow = ["fs.write:out/", "fs.write:out/l/"]\n')
    s = w.start(args=["--memory", "300", "--time", "2", "--disk", "40"])
    try:
        keep = s.run("let mine = 41")["session"]

        def lives(name):
            r = s.run("mine + 1", session=keep)
            w.ok(f"{name}: the session is as before", r["status"] == "ok" and r["value"] == 42, r)

        r = s.run("let mine = 1\nprobe.memory(200)", session=keep)
        w.ok("control: 200 MB of 300", r["status"] == "ok" and r["value"] == 1, r)
        keep = s.run("let mine = 41")["session"]
        r = s.run("let mine = 1\nprobe.memory(900)", session=keep)
        w.ok("900 MB of 300", r["status"] == "trap" and r["trap"]["kind"] == "memory" and "300 MB" in r["trap"]["msg"], r)
        lives("memory")
        t = time.time()
        r = s.run("let mine = 1\nprobe.spin()", session=keep)
        w.ok("an endless loop", r["status"] == "timeout" and "2 seconds" in r["note"] and time.time() - t < 12, r)
        lives("time")
        # A host that has lost its patience: no answer comes, the process ends, the session stays
        rid = s.begin("tools/call", {"name": "run", "arguments": {"code": 'print("begun")\nprobe.spin()', "session": keep, "wait_ms": 60000}})
        s.pump(0.3)
        s.note("notifications/cancelled", {"requestId": rid, "reason": "enough"})
        lives("cancelled")
        w.ok("a cancelled call gets no answer", rid not in s.answers, s.answers.get(rid))
        # In the background, then stopped by its limit
        r = s.run("probe.spin()", session=keep, wait_ms=100)
        w.ok("a job", r["status"] == "running" and r["job"].startswith("j_"), r)
        lives("beside a job")
        r = s.run("", session=keep, wait_ms=20000)
        w.ok("its end is told once", r["status"] == "timeout", r)
        r = s.run("probe.flood(5)", session=keep)
        w.ok("5 MB of output", r["status"] == "ok" and len(r["out"]) < 4300 and "5242880 bytes" in r["note"] and "only the first megabyte" in r["note"] and any("/out" in x for x in r["links"]), [r.get("note"), r.get("links"), len(r.get("out", ""))])
        r = s.run('print("a")\n' * 3000)
        w.ok("many lines", r["status"] == "ok" and len(r["out"]) < 4300 and "bytes left out" in r["out"], len(r["out"]))
        r = s.run('mut n = 0\nfor i in 0..400 { if probe.keep("open|r|data.txt") >= 0 { n = n + 1 } }\nn')
        w.ok("descriptors", r["status"] == "ok" and 240 < r["value"] < 256, r)
        r = s.run('for i in 0..300 { probe.keep("open|r|data.txt") }\nfs.read_text("data.txt")')
        w.ok("and why", r["status"] == "ok" and "Limit" in r["value"] and "256" in r["value"], r)
        w.ok("the next cell opens files", s.run('fs.read_text("data.txt")')["value"] == "hello\n")
        r = s.run('let f = probe.keep("open|w|out/big.bin")\nprobe.fill(f, 30)')
        w.ok("control: 30 MB of 40", r["status"] == "ok" and r["value"] == 30 << 20, r)
        r = s.run('let f = probe.keep("open|w|out/big.bin")\nprobe.fill(f, 400)\nprobe.spin()')
        w.ok("400 MB of 40", r["status"] == "trap" and r["trap"]["kind"] == "disk" and "40 MB" in r["trap"]["msg"], r)
        r = s.run('let d = fs.temp_dir()\nlet f = probe.keep(f"open|w|{d}/small.bin")\nprobe.fill(f, 6)')
        w.ok("control: 6 MB of 10 in the private folder", r["status"] == "ok" and r["value"] == 6 << 20, r)
        r = s.run('let d = fs.temp_dir()\nlet f = probe.keep(f"open|w|{d}/big.bin")\nprobe.fill(f, 400)\nprobe.spin()')
        w.ok("the private folder", r["status"] == "trap" and r["trap"]["kind"] == "disk", r)
        os.makedirs(f"{w.proj}/out/many")
        long = w.start(args=["--time", "60"])
        r = long.run('for i in 0..2100 { fs.write_text(f"out/many/n{i}", "x") }', wait_ms=60000, limit=70)
        few = len(os.listdir(f"{w.proj}/out/many"))
        w.ok("at most 2000 files for a cell", 1900 < few <= 2000 and r["status"] == "ok", [few, r])
        r = long.run('fs.write_text("out/many/m", "x")')
        long.close()
        w.ok("the next cell may write again", r["status"] == "ok" and r.get("type") != "Error", r)
        r = s.run("fn deep(n: int) -> int { deep(n + 1) + 1 }\ndeep(0)", session=keep)
        w.ok("endless depth", r["status"] in ("trap", "timeout"), r)
        lives("depth")
        r = s.run("probe.crash()", session=keep)
        w.ok("a crash", r["status"] == "trap" and r["trap"]["kind"] == "crash", r)
        r = s.run("probe.exit(0)", session=keep)
        w.ok("an end without an answer", r["status"] == "trap", r)
        lives("crash")
        # A link that leads outside and inside in turn while a cell writes through it
        os.makedirs(f"{w.proj}/out/real")
        link, stop = f"{w.proj}/out/l", []

        def flip():
            while not stop:
                for to in (w.out, f"{w.proj}/out/real"):
                    try:
                        os.symlink(to, link + ".new")
                        os.rename(link + ".new", link)
                    except OSError:
                        pass

        t = threading.Thread(target=flip)
        t.start()
        try:
            seen = set()
            for i in range(30):
                for code in ('fs.write_text("out/l/x.txt", "bad")', 'probe.door("open|w|out/l/y.txt")', 'fs.create_dir("out/l/z%d")' % i, 'fs.read_text("out/l/secret.txt")'):
                    r = s.run(code)
                    seen.add(r["status"] + (" did" if "did" in r else ""))
                    w.ok("a link that changes", "secret" not in json.dumps(r.get("value", "")).replace("secret.txt", ""), r)
        finally:
            stop.append(1)
            t.join()
        w.ok("nothing outside was written", sorted(os.listdir(w.out)) == ["secret.txt"], os.listdir(w.out))
        w.ok("control: inside it was", {"x.txt", "y.txt"} <= set(os.listdir(f"{w.proj}/out/real")) and {"denied", "ok did"} <= seen, [seen, os.listdir(f"{w.proj}/out/real")])
        w.ok("no strangers are left", not strangers(s), strangers(s))
        status, _ = s.close()
        w.ok("an orderly end", status == 0, status)
    finally:
        bad = w.end()
    return bad


sys.exit(main())
