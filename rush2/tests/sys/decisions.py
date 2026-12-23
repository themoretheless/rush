#!/usr/bin/env python3
"""decisions.py SERVER LIBRARY [N]   puts the same questions about rights to the program of the server (tests/mcp/rightstest.r) and to the
translation in the library (tests/sys/decisions.rush): the table of tests/mcp/rights_check.py and N damaged rights. Every answer has to be equal."""
import os
import random
import stat
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
PIECES = ["fs.read:", "fs.write:", "net:", "listen:", "proc:", "env:", "mcp:", "edit", "deps", "/", "~", "~/", "..", ".", "//", "a", "Library", "library", ".git", ".GIT", "hooks", "rush.toml",
          "rush.lock", "x.rush", ".rush", "dev", "/dev/", "Users", "ann", "shop", "/Users/ann/shop/", "/Users/ann/", ".config", "rush", "*", "*.", "example.com", "EXAMPLE.com", "localhost", "127.0.0.1",
          "[::1]", "::ffff:10.0.0.1", ":", ":80", ":443", ":0", ":70000", "0x7f", "1", "255", "-", "_", " ", "\u00fc", "ru\u017fh.toml", "\u202e", "\u200b", ".env", ".github/", "github.list_issues", "\x01"]


def questions(n):
    d = tempfile.mkdtemp(prefix="rush-decisions-")
    keep, out = os.path.join(d, "keep"), os.path.join(d, "lines")
    open(keep, "w").write('#!/bin/sh\ncp "$1" %s\n' % out)
    os.chmod(keep, stat.S_IRWXU)
    subprocess.run([sys.executable, os.path.join(HERE, "../mcp/rights_check.py"), keep], capture_output=True, stdin=subprocess.DEVNULL)
    lines = open(out, encoding="utf-8").read().split("\n")[:-1]
    fixed = [x for x in lines if not x.startswith("i\t")]
    ips = [x for x in lines if x.startswith("i\t")]
    rnd = random.Random(11)
    lines = fixed + ips[:60] + ips[-20:] + rnd.sample(ips, min(300, len(ips)))
    kinds = PIECES[:7]
    for i in range(n):
        def one():
            return rnd.choice(kinds) + "".join(rnd.choice(PIECES) for _ in range(rnd.randint(0, 5)))
        a = one()
        if i % 3 == 2:
            b = a + rnd.choice(["", "/", "a", "/.x", ":443"]) if rnd.random() < 0.7 else one()
            lines.append("c\t%s\t%s" % (a, b))
        else:
            lines.append("%s\t%s\t" % ("nN"[i % 2], a))
    return d, lines


def main():
    server, library = sys.argv[1:3]
    d, lines = questions(int(sys.argv[3]) if len(sys.argv) > 3 else 600)
    size = (len(lines) + 3) // 4
    parts = [lines[i:i + size] for i in range(0, len(lines), size)]
    runs = []
    for i, p in enumerate(parts):
        f = os.path.join(d, "part%d" % i)
        open(f, "w", encoding="utf-8").write("\n".join(p) + "\n")
        runs.append([subprocess.Popen([x, f], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE) for x in (server, library)])
    bad = 0
    for p, (a, b) in zip(parts, runs):
        (x, _), (y, e) = a.communicate(), b.communicate()
        x, y = x.decode("utf-8", "replace").split("\n")[:-1], y.decode("utf-8", "replace").split("\n")[:-1]
        if len(x) != len(p) or len(y) != len(p):
            print("decisions: %d questions, %d answers of the server, %d of the library %s" % (len(p), len(x), len(y), e.decode()[-300:]))
            bad += 1
        for q, s, t in zip(p, x, y):
            if s != t:
                bad += 1
                if bad < 12:
                    print("DIFFERENT %r\n   server  %s\n   library %s" % (q, s, t))
    subprocess.run(["rm", "-rf", d])
    print("decisions: %d questions to server and library, %d differences" % (len(lines), bad))
    return 1 if bad else 0


sys.exit(main())
