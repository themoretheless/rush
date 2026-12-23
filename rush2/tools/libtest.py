#!/usr/bin/env python3
"""libtest.py NAME...    the `test` blocks and the examples of std/NAME.rush, compiled and run by build/rush (RUSH = another compiler)

tools/onmodel.py does the same on the reference model. The compiler collects only the tests of a program, so a copy of the
library is made in which every test is a public function; the program calls them, and the examples are functions of the program.
When the program of all examples is refused, each one is tried alone, to name the bad ones. Options go to the compiler.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from onmodel import STD, examples  # noqa: E402

RUSH = os.environ.get("RUSH", os.path.join(ROOT, "build/rush"))
os.environ.setdefault("RUSH_MEMORY_MB", "1024")


def run(text, std, options, seconds=60):
    """With the memory analysis, which gives memory back; without it when the analysis does not know a part of the program yet."""
    status, out = run_once(text, std, ["-m"] + options, seconds)
    return run_once(text, std, options, seconds) if status == 70 and "without -m" in out else (status, out)


def run_once(text, std, options, seconds):
    p = os.path.join(std, "..", "program.rush")
    with open(p, "w", encoding="utf-8") as f:
        f.write(text)
    try:
        r = subprocess.run([RUSH, "run"] + options + ["--std", std, p], stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace", timeout=seconds)
    except subprocess.TimeoutExpired:
        return 124, "no end after %d seconds" % seconds
    return r.returncode, (r.stdout + r.stderr).strip()


def tests_of(text):
    """The text with its tests as public functions, and their names"""
    names = []

    def one(m):
        names.append(m.group(1))
        return "pub fn libtest_%d() -> () ! Error {" % len(names)
    out, inside = [], False
    for l in text.split("\n"):
        new = re.sub(r'^test "((?:[^"\\]|\\.)*)" \{', one, l)
        if new != l:
            inside = not new.endswith("}")
            new = new if inside else new[:-1] + "\n    Ok(())\n}"
        elif inside and l == "}":
            new, inside = "    Ok(())\n}", False
        out.append(new)
    return "\n".join(out), names


def caller(calls):
    """calls: (title, body of a function that may fail)"""
    t = "".join("fn part_%d() -> () ! Error {\n%s\n    Ok(())\n}\n" % (i, body) for i, (_, body) in enumerate(calls))
    t += "fn main() {\n    mut bad = 0\n"
    for i, (title, _) in enumerate(calls):
        title = re.sub(r'[\\"{}]', "'", title)
        t += "    let r%d = attempt { part_%d()? }\n    if let Err(e) = r%d { print(f\"FAILED %s: {e}\"); bad += 1 }\n" % (i, i, i, title)
    return t + "    if bad > 0 { exit(1) }\n}\n"


def main():
    options = [a for a in sys.argv[1:] if a.startswith("-")]
    names = [a for a in sys.argv[1:] if not a.startswith("-")]
    if not names:
        print(__doc__)
        return 2
    d = tempfile.mkdtemp(prefix="rush-libtest-")
    std, failed = os.path.join(d, "std"), 0
    try:
        shutil.copytree(os.path.join(ROOT, "std"), std)
        for n in names:
            p = os.path.join(std, os.path.relpath(STD[n], os.path.join(ROOT, "std")))
            text, tests = tests_of(open(p, encoding="utf-8").read())
            open(p, "w", encoding="utf-8").write(text)
            said = []
            for what, calls in (("tests", [(t, "    %s.libtest_%d()?" % (n, i + 1)) for i, t in enumerate(tests)]),
                                ("examples", [("line %d" % l, "    " + x.replace("\n", "\n    ")) for l, x in examples(STD[n])[0]])):
                if not calls:
                    continue
                status, out = run(caller(calls), std, options)
                bad = 0
                if status:
                    if status == 1 and "FAILED" in out and "error[" not in out:
                        print(out)
                        bad = out.count("FAILED")
                    else:                                                        # refused as a whole, or a trap that nobody catches
                        for c in calls:
                            status, out = run(caller([c]), std, options)
                            if status:
                                bad += 1
                                print("%s, %s: status %d\n%s" % (n, c[0], status, "\n".join(out.split("\n")[:8])))
                failed += bad
                said.append("%d %s, %d failed" % (len(calls), what, bad))
            print("%s: %s" % (n, "; ".join(said)))
    finally:
        shutil.rmtree(d)
    return failed > 0


if __name__ == "__main__":
    sys.exit(main())
