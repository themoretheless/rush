"""Runs the prover (tool_prove) on a program and reads its answers."""
import os
import re
import limit

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.environ.get("PROVE_SRC", os.path.join(HERE, "..", "..", ".."))
BIN = os.environ.get("PROVE_BIN", os.path.join(SRC, "build", "tool_prove"))
TMP = os.environ.get("PROVE_TMP", os.path.join(SRC, "build", "prove-fuzz"))
FIRST = 4000                                              # the program begins behind all lines of the library
WORDS = ("proved", "proved_if", "hoisted", "kept", "refuted", "trusted", "open", "none")
LINE = re.compile(r"^  (\d+) (%s) (\w+) (.*)$" % "|".join(WORDS))
PLACE = re.compile(r"^  --> .*?:(\d+):(\d+)")


class Answers:
    def __init__(s, out, err, status):
        s.out, s.err, s.status = out, err, status
        s.at = {}                                         # (line, kind, text) -> answers in the order of the walk
        s.errors = []                                     # (line, message)
        for l in out.split("\n"):
            m = LINE.match(l)
            if m and int(m[1]) >= FIRST: s.at.setdefault((int(m[1]), m[3], m[4]), []).append(m[2])
        msg = None
        for l in err.split("\n"):
            if l.startswith("error"): msg = l
            m = PLACE.match(l)
            if m and msg: s.errors.append((int(m[1]), msg)) ; msg = None
        if msg: s.errors.append((0, msg))


def prove(text, name="p", flags=("-v",), binary=None, src=None, limit_s=60):
    src = src or SRC
    d = os.path.abspath(TMP)
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, "%s_%d.rush" % (name, os.getpid()))
    with open(path, "w") as f: f.write(text)
    lib = sorted(x for x in os.listdir(os.path.join(src, "std", "core")) if x.endswith(".rush"))
    cmd = [os.path.abspath(binary or BIN), *flags, *("std/core/" + x for x in lib), path]
    status, out, err = limit.run(cmd, limit_s, cwd=src)
    return Answers(out, err, status)
