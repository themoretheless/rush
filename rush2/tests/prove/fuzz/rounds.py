#!/usr/bin/env python3
"""rounds.py SEED [COUNT]   random par loops: which are proved to be apart, which are refused with E0701, against all pairs of rounds counted here"""
import limit  # first: it watches the memory
import os
import random
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
TOOL = os.environ.get("PROVE_BIN", os.path.join(ROOT, "build", "tool_prove"))
TMP = os.environ.get("PROVE_TMP", os.path.join(ROOT, "build", "prove-fuzz"))


def index(r, inner):
    a, b = r.choice([1, 1, 2, 3, 4]), r.randint(0, 4)
    forms = ["i", "i + %d" % b, "%d * i + %d" % (a, b), "n - 1 - i", "i / %d" % a, "i %% %d" % (a + 1), "(i + %d) %% n" % b, "i ^ %d" % b, "i >> %d" % (b % 3), "%d" % b, "max(i, %d)" % b, "min(i, %d)" % b,
             "i * i", "p", "i * w", "(i + %d) * w" % (b % 2)]
    if inner: forms += ["i * w + j", "i * w + j", "j * n + i", "i + j", "i * %d + j" % a, "(i + 1) * w + j", "i * w + w - 1 - j", "j"] * 2
    return r.choice(forms)


def test(r, inner):
    return r.choice(["i % 2 == 0", "i > 2", "i == 3", "i < p", "i != p", "i >= n / 2"] + (["j > 0", "j == p"] if inner else []))


def value(e, env):
    e = re.sub(r"(?<!/)/(?!/)", "//", e)
    return eval(e, {"max": max, "min": min}, env)  # only texts from this file


def main():
    seed, count = int(sys.argv[1]) if len(sys.argv) > 1 else 1, int(sys.argv[2]) if len(sys.argv) > 2 else 400
    os.makedirs(TMP, exist_ok=True)
    r = random.Random(seed)
    text, facts = [], []
    for k in range(count):
        inner = r.random() < .45
        uses = [(index(r, inner), True)] + [(index(r, inner), r.random() < .3) for _ in range(r.choice([0, 0, 1, 1, 2]))]
        parts = r.random() < .2
        lines = []
        out = []
        for e, w in uses:
            c = test(r, inner) if r.random() < .3 else None
            size = r.choice(["w", "2", "1"]) if parts else None
            place = "xs[(%s)..(%s) + %s]" % (e, e, size) if size else "xs[%s]" % e
            s = ("%s.fill(1)" % place if w else "t = t +%% %s.len() +%% %s.first() ?? 0" % (place, place)) if size else ("%s = i" % place if w else "t = t +%% %s" % place)
            if size and not w: s = "for z in %s { t = t +%% z }" % place
            lines.append("if %s { %s }" % (c, s) if c else s)
            out.append((e, w, c, size))
        body = "mut t = 0; " + "; ".join(lines)
        if inner: body = "for j in 0..w { %s }" % body
        n = r.choice([None, r.randint(2, 7)])
        head = "fn f%d(mut xs: List<int>, n0: int, w: int, p: int) { let n = %s; if n < 0 || n > 9 || w < 0 || w > 4 || p < 0 || p > 9 || xs.len() < 200 { return }; " % (k, n or "n0")
        text.append(head + "par for i in 0..n { %s } }" % body)
        facts.append((inner, out, n))
    path = os.path.join(TMP, "rounds_%d.rush" % os.getpid())
    open(path, "w").write("\n".join(text) + "\n")
    lib = ["std/core/" + x for x in sorted(os.listdir(os.path.join(ROOT, "std", "core"))) if x.endswith(".rush")]
    st, out, err = limit.run(["nice", "-n", "15", TOOL, "-v", *lib, path], 120, cwd=ROOT)
    said = {int(a): b for a, b in re.findall(r"^  (\d+) (\w+) apart ", out, re.M)}
    refused = {int(x) for x in re.findall(r"error\[E0701\][^\n]*\n\s*--> [^\n]*:(\d+):\d+", out)}
    other = re.findall(r"error\[(?!E0701)[^\n]*\n[^\n]*", out)
    stat = {"apart": 0, "proved": 0, "meet": 0, "refused": 0}
    bad = 0
    for k, (inner, uses, n0) in enumerate(facts):
        meets = False
        for n in [n0] if n0 else range(0, 10):
            for w in range(0, 5):
                for p in (0, 1, 3, 5, 9):
                    at = []
                    for i in range(n):
                        for j in range(w) if inner else [0]:
                            env = {"i": i, "j": j, "n": n, "w": w, "p": p}
                            for e, wr, c, size in uses:
                                if c and not value(c, env): continue
                                x = value(e, env)
                                for z in range(int(value(size, env))) if size else [0]: at.append((x + z, i, wr))
                    own = {}
                    for x, i, wr in at: own.setdefault(x, []).append((i, wr))
                    if any(len({i for i, _ in v}) > 1 and any(wr for _, wr in v) for v in own.values()): meets = True
        stat["meet" if meets else "apart"] += 1
        if said.get(k + 1) == "proved":
            stat["proved"] += 1
            if meets: bad += 1; print("HOLE proved apart, but rounds meet:", text[k])
        if k + 1 in refused:
            stat["refused"] += 1
            if not meets: bad += 1; print("HOLE refused, but no rounds meet:", text[k])
    print(stat, "status", st, "| other errors:", len(other), other[0][:200] if other else "")
    return 1 if bad else 0


if __name__ == "__main__": sys.exit(main())
