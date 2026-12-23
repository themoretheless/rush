#!/usr/bin/env python3
"""places.py PROGRAM   a compiler that comes to no end, cells that compute for ever, ten of them at once: the server has to answer, small cells
have to run, and jobs can be ended. The waits of the server are ten times shorter here (--hurry)."""
import sys
import time

from world import World

EVER = "mut n = 0\nwhile true { n += 1; if n > 1000 { n = 0 } }\nn"
HANGS = "1 + 1 // compile for ever"


def main():
    w = World(sys.argv[1], "places")
    try:
        s = w.start(real=True, args=["--hurry", "10", "--debug"], limit=60)
        s.schemas()
        keep = s.run("let mine = 41")["session"]
        # ---- the compiler
        r = s.run(HANGS, session=keep, wait_ms=60000)
        w.ok("a compiler without an end", r["status"] == "timeout" and "not of your code" in r["note"] and r["session"] == keep, r)
        r = s.run("mine + 1", session=keep)
        w.ok("the session is as before", r["status"] == "ok" and r["value"] == 42, r)
        s.close()

        # ---- three places, the last one for short work
        s = w.start(real=True, args=["--hurry", "10", "--memory", "600", "--memory-all", "1800"], limit=60)
        s.schemas()
        s.run("1")
        jobs = []
        for i in range(2):
            r = s.run(EVER, wait_ms=100)
            w.ok(f"job {i} goes on", r["status"] == "running" and "stop" in r["note"], r)
            jobs.append(r)
        for i in range(3):
            t = time.time()
            r = s.run("20 + 1")
            w.ok("a small cell beside them", r["status"] == "ok" and r["value"] == 21, [r, time.time() - t])
        # ---- one is ended by its id
        r = s.tool("run", {"stop": jobs[0]["job"]})
        w.ok("stop", r["status"] == "ok" and "Stopped" in r["note"], r)
        r = s.tool("run", {"stop": jobs[0]["job"]})
        w.ok("stop twice", "There is no job" in r.get("error", ""), r)
        r = s.run(f'dev.job_stop("{jobs[1]["job"]}")?')
        w.ok("stop from a cell", r["status"] == "ok" and "true" in str(r["value"]), r)
        w.ok("no jobs", s.run("dev.jobs()?").get("value") in ("[]", []), "")

        # ---- ten at once: all are answered, and small cells run again soon
        t = time.time()
        ids = [s.begin("tools/call", {"name": "run", "arguments": {"code": EVER, "wait_ms": 3000}}) for _ in range(10)]
        got = [s.result("run", s.end(x)["result"]) for x in ids]
        busy = [r for r in got if "busy" in r.get("error", "")]
        w.ok("ten without an end: each has an answer", all(r.get("status") in ("running", "timeout") or r in busy for r in got), got)
        w.ok("who waits is told at once, with the jobs", len(busy) >= 6 and all("`j_" in r["error"] and "stop" in r["error"] for r in busy) and time.time() - t < 30, [len(busy), time.time() - t, busy[:1]])
        t = time.time()
        r = {}
        while time.time() - t < 30:
            r = s.run("20 + 1")
            if r.get("value") == 21:
                break
        w.ok("a small cell after that", r.get("value") == 21 and time.time() - t < 20, [r, time.time() - t])
        r = s.tool("search", {"query": "sort"})
        w.ok("search after that", len(r.get("hits", [])) > 0, r)
        w.ok("the end", s.close(15)[0] == 0)
    finally:
        bad = w.end()
    return bad


if __name__ == "__main__":
    sys.exit(main())
