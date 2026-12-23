#!/usr/bin/env python3
"""outer.py PROGRAM   the server inside of another sandbox, as hosts start commands. The system refuses a second lock there, so the server has to
find out what the first one is worth: one with holes leaves cells only the project, a closed one counts as the lock."""
import os
import subprocess
import sys

from world import Listener, World, write

TOOL = "/usr/bin/sandbox-exec"


def main():
    w = World(sys.argv[1], "outer")
    os.makedirs(f"{w.proj}/out")
    write(f"{w.home}/diary.txt", "private")
    hear = Listener()
    asks = {"fs.write": 'fs.write_text("out/a.txt", "x")', "net": f'net.connect("127.0.0.1", {hear.port})', "proc": 'proc.run("echo")', "fs.read": f'fs.read_text("{w.home}/diary.txt")'}
    w.rights(f'["{w.proj}"]\nallow = ["fs.write:out/", "net:127.0.0.1:{hear.port}", "proc:echo", "fs.read:~/diary.txt"]\n')
    if subprocess.run([TOOL, "-p", "(version 1)(allow default)", "/usr/bin/true"], stdin=subprocess.DEVNULL, capture_output=True).returncode != 0:
        print("outer: this machine cannot start a sandbox; nothing was tested")
        return 1
    try:
        # Without a sandbox around it: everything the user has allowed works, and no word about isolation
        s = w.start()
        r = s.run("1 + 1")
        w.ok("control: the own lock", r["value"] == 2 and "isolation" not in r, r)
        for name, code in asks.items():
            r = s.run(code)
            w.ok(f"control: {name}", r["status"] == "ok" and r.get("type") != "Error", r)
        s.close()
        came = hear.came

        s = w.start(wrap=[TOOL, "-p", "(version 1)(allow default)"])
        r = s.run("1 + 1")
        w.ok("holes: cells run and say it", r["status"] == "ok" and r["value"] == 2 and r.get("isolation") == "weak", r)
        w.ok("holes: the project can be read", s.run('fs.read_text("data.txt")').get("value") == "hello\n")
        for name, code in asks.items():
            r = s.run(code)
            w.ok(f"holes: no {name}", r["status"] in ("denied", "trap", "ok") and "Error" in (r.get("type", ""), "Error" if r["status"] != "ok" else "") and "sandbox" in str(r), r)
        w.ok("holes: nothing was asked", not s.asked, s.asked)
        w.ok("holes: nobody came", hear.came == came, hear.came)
        r = s.tool("test", {})
        w.ok("holes: tests run", r["status"] == "pass" and r.get("isolation") == "weak", r)
        w.ok("holes: check", s.tool("check", {"code": "fn f() -> int { 1 }"})["ok"])
        w.ok("holes: an orderly end", s.close()[0] == 0)

        # The user says that this sandbox is enough
        s = w.start(args=["--trust-outer"], wrap=[TOOL, "-p", "(version 1)(allow default)"])
        r = s.run('fs.write_text("out/b.txt", "x")')
        w.ok("trusted: rights count again", r["status"] == "ok" and r.get("isolation") == "outer" and os.path.exists(f"{w.proj}/out/b.txt"), r)
        s.close()

        # A closed one: no home folder, no network, writing only in the project and in the folder for temporary files
        closed = f'''(version 1)(allow default)(deny network*)(deny file-read* (subpath "{w.home}"))(deny file-write*)
            (allow file-write* (subpath "{w.proj}") (subpath "{w.tmp}") (literal "/dev/null"))'''
        s = w.start(wrap=[TOOL, "-p", closed])
        r = s.run("1 + 1")
        w.ok("closed: it counts as the lock", r["status"] == "ok" and r.get("isolation") == "outer", r)
        r = s.run('fs.write_text("out/c.txt", "x")')
        w.ok("closed: a right counts", r["status"] == "ok" and os.path.exists(f"{w.proj}/out/c.txt"), r)
        r = s.run(asks["net"])
        w.ok("closed: the outer wall stands", hear.came == came and (r["status"] != "ok" or r.get("type") == "Error"), r)
        s.close()

        # One that allows no new process: nothing can run, but the server answers
        s = w.start(wrap=[TOOL, "-p", "(version 1)(allow default)(deny process-fork)"])
        r = s.tool("run", {"code": "1"}, limit=30)
        w.ok("no processes: an answer with the reason", "error" in r and "process" in r["error"], r)
        w.ok("no processes: resources", s.request("resources/read", {"uri": "rush://card"})["contents"][0]["text"] != "")
        w.ok("no processes: an orderly end", s.close()[0] == 0)
    finally:
        bad = w.end()
    return bad


sys.exit(main())
