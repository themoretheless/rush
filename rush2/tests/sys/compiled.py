#!/usr/bin/env python3
"""compiled.py RUSH [tests|examples] [MODULE...]   the tests inside of the modules and the examples of their documentation as machine code.

`rush test` runs the tests of a program, and what is not `pub` in the library is hidden from it. So the tests of a module become functions of a
copy of the library, and a small program calls them. Each program has a time limit, 1 GB of memory and a folder of its own."""
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import examples  # noqa: E402

MINE = ["path", "civil", "time", "fs", "term", "env", "proc", "entropy", "log", "net", "wire", "http", "sql", "door"]


def run(rush, std, text):
    d = tempfile.mkdtemp(prefix="rush-run-")
    f = os.path.join(d, "example.rush")
    open(f, "w", encoding="utf-8").write(text)
    # An executable may do what its user may; `rush run` asks for each port
    argv = ["sh", "-c", 'nice -n 10 "$0" build $RUSH_HOW --std "$1" -o program "$2" && exec ./program', rush, std, f]
    try:
        p = subprocess.run(argv, cwd=d, env=dict(os.environ, RUSH_MEMORY_MB="1024"), stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
        said, ok = (p.stdout + p.stderr).decode("utf-8", "replace"), p.returncode == 0
    except subprocess.TimeoutExpired as e:
        said, ok = (e.stdout or b"").decode("utf-8", "replace") + "took more than a minute", False
    shutil.rmtree(d, ignore_errors=True)
    lines = [x for x in said.split("\n") if x.strip() and not x.startswith("note[")]
    return ok, "\n    ".join(lines[:int(os.environ.get("LINES_MOST", "6"))])


def tests_of(rush, m):
    """(name, does it pass, what it said) for each test of the module"""
    top = tempfile.mkdtemp(prefix="rush-std-")
    std = os.path.join(top, "std")
    shutil.copytree(os.path.join(ROOT, "std"), std)
    f = os.path.join(std, examples.FILES.get(m, m) + ".rush")
    text, names, out, inside = open(f, encoding="utf-8").read(), [], [], False
    for l in text.split("\n"):
        g = re.match(r'test "(.*)" \{', l)
        if g:
            names.append(g.group(1))
            l, inside = "pub fn sys_test_%d() ! Error {" % len(names), True
        elif inside and l == "}":
            l, inside = "    Ok(())\n}", False
        out.append(l)
    open(f, "w", encoding="utf-8").write("\n".join(out))
    module = {"wire": "http.wire"}.get(m, m)
    for i, n in enumerate(names, 1):
        ok, said = run(rush, std, "fn main() ! Error { %s.sys_test_%d()? }\n" % (module, i))
        yield n, ok, said
    shutil.rmtree(top, ignore_errors=True)


def main():
    rush, what = os.path.abspath(sys.argv[1]), sys.argv[2:3] or ["tests"]
    count = bad = 0
    for m in sys.argv[3:] or MINE:
        if what[0] == "tests":
            rows = tests_of(rush, m)
        else:
            std = os.path.join(ROOT, "std")
            rows = ((n, *run(rush, std, t + "\n")) for n, line, t in examples.read(examples.file_of(m)) if t is not None)
        for n, ok, said in rows:
            count += 1
            if not ok:
                bad += 1
                print("%s: %s\n    %s" % (m, n, said), flush=True)
    print("%s as machine code: %d ran, %d failed" % (what[0], count, bad))
    return bad > 0


sys.exit(main())
