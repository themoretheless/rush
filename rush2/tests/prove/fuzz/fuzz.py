#!/usr/bin/env python3
"""fuzz.py SEED [FUNCTIONS]   random programs against the prover: a proved check must not fail, a refuted one must not succeed

A file of functions is made, run on many inputs while the variables are written down, given statements about them that hold in all or nearly all of
these runs, proved by the tool, and run again with a record for every check.
"""
import collections
import copy
import os
import random
import sys
import time
import warnings

warnings.simplefilter("ignore")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import limit  # first: it watches the memory
import tool
from probe import *

CLAUSES = ("ensures", "invariant", "decreases")


def calls(f):
    es = [c[1] for c in f["requires"] + f["ensures"]]
    for x in stmts(f["body"]): es += stmt_exprs(x)
    return {y[1] for e in es for y in walk(e) if y[0] == "call"}


def drop(fns, bad):
    """Without the functions in bad and those that call them."""
    bad = set(bad)
    while True:
        more = {f["name"] for f in fns if f["name"] not in bad and calls(f) & bad}
        if not more: return [f for f in fns if f["name"] not in bad]
        bad |= more


def accepted(fns, stat, name="p", flags=("-v",)):
    """The functions the checker accepts, with the answers of the prover."""
    for _ in range(8):
        text = text_of(fns, tool.FIRST)
        a = tool.prove(text, name, flags)
        if a.status not in (0, 1):
            stat["crash"] += 1
            path = os.path.join(tool.TMP, "crash_%s_%d.rush" % (a.status, stat["crash"]))
            with open(path, "w") as f: f.write(text)
            print("the tool ended with", a.status, path)
            return None, None, None
        if not a.errors: return fns, a, text
        bad = set()
        for line, msg in a.errors:
            stat["errors"][msg[:60]] += 1
            for f in fns:
                if f["line"] <= line <= f["last"]: bad.add(f["name"])
        if not bad: raise Exception("an error outside of all functions: %r" % a.errors[:3])
        fns = drop(fns, bad)
        if not fns: return None, None, None
    return None, None, None


def all_blocks(f):
    out = [f["body"]]
    for x in stmts(f["body"]): out += blocks(x)
    return out


def add_points(f, r, n):
    """Trace points at some places."""
    places = [(b, i) for b in all_blocks(f) for i in range(len(b) + 1) if i == 0 or b[i - 1][0] not in ("return", "break", "continue")]
    r.shuffle(places)
    pid = 0
    for b, i in sorted(places[:n], key=lambda p: -p[1]):
        b.insert(i, ["trace", 0, "%s_%d" % (f["name"], pid)])
        pid += 1


def fill_points(f, prog, r, soft, nprobe):
    """Guesses in place of the trace points. soft: the share of those that a run meets only when `g` asks for them"""
    g = nprobe
    for b in all_blocks(f):
        for i in range(len(b) - 1, -1, -1):
            x = b[i]
            if x[0] == "loop" or x[0] in ("while", "for"):
                rows = prog.samples.get("head_%d" % id(x))
                cols = prog.points.get("head_%d" % id(x))
                if rows and r.random() < 0.45:
                    for _ in range(r.choice([1, 1, 2])):
                        c = statement(cols, rows, r)
                        if c is not None: x[-2].append([0, c])
            if x[0] != "trace": continue
            rows, cols = prog.samples.get(x[2]), prog.points.get(x[2])
            new = []
            if rows:
                for _ in range(r.choice([1, 1, 2, 3])):
                    c = statement(cols, rows, r)
                    if c is None: continue
                    if r.random() < soft:
                        g += 1
                        new.append(["probe", 0, g, c])
                    else: new.append(["assert", 0, c])
            b[i:i + 1] = new
    rows, cols = prog.samples.get("ret_" + f["name"]), prog.points.get("ret_" + f["name"])
    if rows and r.random() < 0.5:
        for _ in range(r.choice([1, 1, 2])):
            c = statement(cols, rows, r)
            if c is not None: f["ensures"].append([0, c])
    return g


def compare(prog, a, stat, found, text, fns, tag):
    """Answers of the prover beside what happened."""
    ids = collections.OrderedDict()
    for i, (line, kind, t, fn, place) in enumerate(prog.checks): ids.setdefault((line, kind, t), []).append(i)
    seen = set()
    for key, l in ids.items():
        out = a.at.get(key)
        line, kind, t = key
        if out is None:
            stat["silent"][kind] += 1
            for i in l:
                if i in prog.FL: stat["silent fails"][kind] += 1
            continue
        seen.add(key)
        if kind in CLAUSES: pairs = [(l, out[0])]
        elif len(l) == len(out): pairs = [([i], o) for i, o in zip(l, out)]
        elif len(set(out)) == 1: pairs = [(l, out[0])]
        else:
            stat["unclear"][kind] += 1
            continue
        for group, o in pairs:
            fails = [i for i in group if i in prog.FL]
            good = [i for i in group if prog.S[i]]
            stat["answers"][kind, o] += 1
            if fails and o != "proved": stat["fails"][kind] += 1
            if o == "proved":
                stat["proved reached" if good or fails else "proved not reached"] += 1
                if fails: found.append((tag, "proved but fails", key, prog.FL[fails[0]], text, fns))
            if o == "refuted":
                stat["refuted reached" if good or fails else "refuted not reached"] += 1
                # a clause is refuted when one place where it is owed always fails
                hit = len(good) == len(group) if kind in CLAUSES else bool(good)
                # `t - 1` where a u8 is wanted: the prover names the operation, a run the conversion of its result
                if hit and kind == "overflow": hit = not any(c[0] == line and c[1] == "convert" and i in prog.FL for i, c in enumerate(prog.checks))
                if hit and kind != "invariant": found.append((tag, "refuted but succeeds", key, None, text, fns))
    for key, out in a.at.items():
        if key not in seen: stat["unknown"][key[1]] += len(out)


def new_stat():
    s = collections.Counter()
    for k in ("silent", "silent fails", "unclear", "answers", "fails", "unknown", "errors"): dict.__setitem__(s, k, collections.Counter())
    return s


def round_(seed, count, stat, found, cfg):
    r = random.Random(seed)
    fns = list(Gen(seed, **cfg.get("gen", {})).file(count))
    fns, a, _ = accepted(fns, stat)
    if not fns: return
    for f in fns: add_points(f, r, r.choice([3, 5, 8]))
    p = Prog(fns, True)
    ins = {}
    for f in fns:
        ins[f["name"]] = inputs(p, f, r, cfg.get("inputs", 120))
        for x in ins[f["name"]][:80]: p.run(f, x)
    g = 0
    for f in fns: g = fill_points(f, p, r, 0.75, 0)
    fns, a, text = accepted(fns, stat, flags=cfg.get("flags", ("-v",)))
    if not fns: return
    stat["functions"] += len(fns)
    p = Prog(fns)
    for f in fns:
        for x in ins[f["name"]]:
            q = p.run(f, x)
            stat["runs"] += 1
            if q: stat["run " + q[0]] += 1
        # the clauses may have made the inputs rare: some new ones
        for x in inputs(p, f, r, 40): p.run(f, x)
    compare(p, a, stat, found, text, fns, seed)


def show(stat):
    ans = stat["answers"]
    kinds = sorted({k for k, _ in ans})
    outs = sorted({o for _, o in ans})
    print("%-10s" % "" + "".join("%10s" % o for o in outs) + "     fails")
    for k in kinds: print("%-10s" % k + "".join("%10d" % ans[k, o] for o in outs) + "%10d" % stat["fails"][k])
    for k in ("functions", "runs", "run ok", "run trap", "run fuel", "proved reached", "proved not reached", "refuted reached", "refuted not reached", "crash"): print(k, stat[k], end="; ")
    print()
    for k in ("silent", "silent fails", "unclear", "unknown"): print(k, dict(stat[k]))
    print("errors", stat["errors"].most_common(8))


def main():
    seed = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    total = int(sys.argv[2]) if len(sys.argv) > 2 else 300
    first = int(sys.argv[3]) if len(sys.argv) > 3 else 0
    most = float(os.environ.get("SECONDS", "100"))
    size = 30
    stat, found = new_stat(), []
    t = time.time()
    for k in range(first, first + (total + size - 1) // size):
        round_(seed * 100000 + k, size, stat, found, {})
        if time.time() - t > most:
            print("time is up after round", k)
            break
    show(stat)
    print("%.1f s" % (time.time() - t))
    kinds = collections.Counter((w, key[1]) for _, w, key, _, _, _ in found)
    print("HOLES", len(found), dict(kinds))
    for tag, what, key, inp, text, fns in found[:12]:
        print("  seed %d: %s: line %d %s %s   input %r" % (tag, what, key[0] - tool.FIRST + 1, key[1], key[2], inp))
    return 1 if found or stat["crash"] else 0


if __name__ == "__main__":
    sys.exit(main())
