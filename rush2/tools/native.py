#!/usr/bin/env python3
"""native.py [-v] NAME...   the `test` blocks and the examples of std/NAME.rush as machine code, by build/rush (RUSH = another compiler)

The compiler does not run the tests of a module of the library, so they become functions of the module in a copy of std/, and the examples
in the comments become functions of a program. One executable for each module; every test is a run of its own, a trap ends only that one."""
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
RUSH = os.environ.get("RUSH", os.path.join(ROOT, "build/rush"))
sys.argv, ARGS = sys.argv[:1], sys.argv[1:]
from onmodel import examples  # noqa: E402

ENV = dict(os.environ, RUSH_MEMORY_MB=os.environ.get("RUSH_MEMORY_MB", "1024"))


def run(cmd, limit=60):
    try:
        r = subprocess.run(["nice", "-n", "15"] + cmd, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=limit, env=ENV, errors="replace")
        return r.returncode, r.stdout + r.stderr
    except subprocess.TimeoutExpired:
        return 124, "no end after %d seconds" % limit


def split(example):
    """Declarations to the top of the program, the rest is the body"""
    top, body, deep = [], [], 0
    for l in example.split("\n"):
        if deep or re.match(r"(@\w+(\([^)]*\))? )*(pub )?(struct|enum|impl|trait|fn|const|use)\b", l):
            top.append(l)
            s = re.sub(r"\"(\\.|[^\"\\])*\"|'(\\.|[^'\\])'|//.*", "", l)
            deep += sum(s.count(c) for c in "{([") - sum(s.count(c) for c in "})]")
        else:
            body.append(l)
    return "\n".join(top), "\n        ".join(body)


def module(name, verbose):
    path = os.path.join(ROOT, "std", name + ".rush")
    if not os.path.exists(path):
        path = os.path.join(ROOT, "std/core", name + ".rush")
    text = open(path, encoding="utf-8").read()
    names = []

    def function(m):
        names.append('test "%s"' % m[1])
        return "pub fn test_block_%d() -> () ! Error {" % (len(names) - 1)
    text = re.sub(r'^test "((?:\\.|[^"\\])*)" \{', function, text, flags=re.M)
    bad = 0
    with tempfile.TemporaryDirectory() as d:
        std = os.path.join(d, "std")
        subprocess.run(["cp", "-R", os.path.join(ROOT, "std"), std], check=True)
        with open(os.path.join(std, os.path.relpath(path, os.path.join(ROOT, "std"))), "w") as f:
            f.write(text)

        def go(what, program, titles):
            nonlocal bad
            p, exe = os.path.join(d, what + ".rush"), os.path.join(d, what)
            open(p, "w").write(program)
            st, out = run([RUSH, "build", p, "--std", std, "-o", exe])
            if st:
                bad += 1
                print("%s: %s do not compile\n%s" % (name, what, "\n".join(out.split("\n")[:60 if verbose else 14])[:4000]))
                return
            for i, t in enumerate(titles):
                st, out = run([exe, str(i)])
                if st:
                    bad += 1
                    print("%s: %s: status %d: %s" % (name, t, st, out.strip()[-600:]))
        call = "fn main() -> () ! Error {\n    let k = int.parse(env.args()[0])?\n    match k {\n%s\n        _ => {}\n    }\n}\n"
        last = name.split("/")[-1]
        if names:
            go("tests", call % "\n".join("        %d => %s.test_block_%d()?" % (i, last, i) for i in range(len(names))), names)
        shown, _ = examples(path)
        # Each example is a program: they declare types of the same name
        for line, e in shown:
            top, body = split(e)
            go("example", "%s\nfn main() -> () ! Error {\n        %s\n}\n" % (top, body), ["example in line %d" % line])
    print("%s: %d tests, %d examples, %d failed" % (name, len(names), len(shown), bad))
    return bad


if __name__ == "__main__":
    if not ARGS or ARGS[0] in ("-h", "--help"):
        print(__doc__)
        sys.exit(2)
    v = "-v" in ARGS
    sys.exit(sum(module(n.removeprefix("std/").removesuffix(".rush"), v) for n in ARGS if n != "-v") > 0)
