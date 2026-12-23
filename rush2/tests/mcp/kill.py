#!/usr/bin/env python3
"""kill.py PROGRAM   processes of the server that end in the middle of their work. Only processes that a server of this test started are ended, by
their numbers: the server itself, its children, and cells that have told their number."""
import ctypes
import os
import random
import signal
import sys
import threading
import time

from world import Listener, World, gone

LIB = ctypes.CDLL(None)


PID = 'fs.write_text("out/pid", f"{probe.pid()}")\nprobe.spin()'


def pids(kind, n):
    """Numbers of processes: kind 6 = children of n, 2 = the group n. The system answers in microseconds, `ps` does not."""
    b = (ctypes.c_int * 4096)()
    return [p for p in b[:LIB.proc_listpids(kind, n, b, ctypes.sizeof(b)) // 4] if p]


def children(s):
    """The processes that the server has started, and all that came from them."""
    first = pids(6, s.p.pid)
    return first, [p for f in first for p in pids(2, f) if p != s.p.pid]


def end(s, pid, sig=signal.SIGKILL):
    """Ends a process, if it belongs to this server."""
    first, family = children(s)
    try:
        if pid in first or pid in family:
            os.kill(pid, sig)
            return True
    except ProcessLookupError:
        pass
    return False


def main():
    w = World(sys.argv[1], "kill")
    os.makedirs(f"{w.proj}/out")
    hear = Listener()
    w.rights(f'["{w.proj}"]\nallow = ["fs.write:out/", "net:127.0.0.1:{hear.port}"]\n')
    random.seed(4)
    try:
        s = w.start()

        def works(name):
            r = s.run("20 + 1")
            w.ok(f"{name}: the next cell works", r["status"] == "ok" and r["value"] == 21, r)

        # A cell in the middle of its work: it prints its number, so that the test knows whom to end
        keep = s.run("let mine = 41")["session"]
        for sig in (signal.SIGKILL, signal.SIGSEGV, signal.SIGTERM):
            rid = s.begin("tools/call", {"name": "run", "arguments": {"code": PID, "session": keep, "wait_ms": 60000}})
            path = f"{w.proj}/out/pid"
            stop = time.time() + 20
            while not (os.path.exists(path) and open(path).read()) and time.time() < stop:
                s.pump(0.02)
            w.ok("the cell tells its number", end(s, int(open(path).read()), sig))
            os.unlink(path)
            r = s.result("run", s.end(rid)["result"])
            w.ok(f"a cell ended by {sig.name}", r["status"] == "trap" and r["trap"]["kind"] == "crash" and r["session"] == keep, r)
            r = s.run("mine + 1", session=keep)
            w.ok("its session is as before", r["status"] == "ok" and r["value"] == 42, r)

        # The process that holds the values of a session, and the one that was forked from it for the next cell. If a fork was being made
        # at that moment, it has the values and goes on with them
        for i in range(8):
            pid = s.run("probe.pid()", session=keep)["value"]
            first, family = children(s)
            w.ok("the process with the values", pid in family, [pid, family])
            # Also those that are forked while we look: with their parents gone there are no new ones
            while left := [p for p in children(s)[1] if p not in first]:
                for p in left:
                    end(s, p)
                    gone(p)
            r = s.tool("run", {"code": "mine", "session": keep})
            if r.get("value") != 41:
                break
        w.ok("a session without its process", "has gone" in r.get("error", "") and f"rush://session/{keep}" in r["error"], r)
        text = s.request("resources/read", {"uri": f"rush://session/{keep}"})["contents"][0]["text"]
        w.ok("its cells can be read", "let mine = 41" in text, text)
        works("a session")

        # The process from which all cells come
        first, _ = children(s)
        w.ok("the server has children", len(first) >= 1, first)
        held = s.run("let mine = 5")["session"]
        for p in first:
            end(s, p)
        works("the first process")
        r = s.tool("run", {"code": "mine + 1", "session": held})
        w.ok("a session after it", r.get("value") == 6 or "has gone" in r.get("error", ""), r)
        w.ok("check", s.tool("check", {"code": "fn f() -> int { 1 }"})["ok"])

        # Again and again, at moments nobody has chosen, while calls run
        stop = threading.Event()
        ended = [0]

        def ender():
            while not stop.wait(0.01):
                first, family = children(s)
                some = [p for p in family if p not in first or random.random() < 0.02]
                if some:
                    try:
                        os.kill(random.choice(some), signal.SIGKILL)
                        ended[0] += 1
                    except ProcessLookupError:
                        pass

        t = threading.Thread(target=ender)
        t.start()
        got, sessions = {}, set()
        try:
            ids = [s.begin("tools/call", {"name": "run", "arguments": {"code": f"mut x = {i}\nfor j in 0..200 {{ x = x + 1 }}\nx"}}) for i in range(200)]
            for i, rid in enumerate(ids):
                m = s.end(rid, 60)
                r = s.result("run", m["result"])
                k = r.get("status", "error")
                got[k] = got.get(k, 0) + 1
                w.ok("an answer is right or an error", k in ("trap", "error") or r.get("value") == i + 200, r)
                if k != "error":
                    w.ok("every call has its own session", r["session"].startswith("s_") and r["session"] not in sessions, r)
                    sessions.add(r["session"])
        finally:
            stop.set()
            t.join()
        w.ok("processes were ended", ended[0] > 5, ended)
        for i in range(5):
            r = s.tool("run", {"code": "20 + 1"})
            if r.get("value") == 21:
                break
        works(f"{ended[0]} ended processes, answers {got}")

        # A question is open and the client goes
        first, family = children(s)
        s.grant = None
        r = s.run('fs.write_text("elsewhere.txt", "x")')
        w.ok("a question is open", "question" in r, r)
        w.ok("the end with an open question", s.close()[0] == 0)
        w.ok("nobody is left", all(gone(p) for p in first + family), first + family)

        # The end of the input while a cell runs, and signals that ask for the end
        for how in ("input", signal.SIGTERM, signal.SIGINT, signal.SIGHUP, signal.SIGKILL):
            s = w.start()
            s.begin("tools/call", {"name": "run", "arguments": {"code": f'net.connect("127.0.0.1", {hear.port})\nprint("on")\nprobe.spin()', "wait_ms": 60000}})
            s.run("1")
            first, family = children(s)
            t0 = time.time()
            if how == "input":
                status, _ = s.close()
                w.ok("the end of the input stops a cell", status == 0 and time.time() - t0 < 4, [status, time.time() - t0])
            else:
                s.p.send_signal(how)
                s.p.wait(10)
                w.ok(f"{how.name} ends the server", time.time() - t0 < 4, time.time() - t0)
            w.ok(f"{how}: nobody is left", len(family) >= 2 and all(gone(p) for p in first + family), [first, family])
    finally:
        bad = w.end()
    return bad


sys.exit(main())
