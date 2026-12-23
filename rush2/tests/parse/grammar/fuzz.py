"""Random programs from the corrected grammar; each must have exactly one reading."""
import random, sys
import os; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from run_new import g, read, show, ALL
from lexer import LexError

NAMES = ["a", "b", "f", "x", "outer", "S", "T", "region", "total", "result", "uses", "par", "test", "type", "scope", "int"]
KIND = {
    "NAME": lambda r: r.choice(NAMES), "INT": lambda r: r.choice(["0", "1", "42"]), "FLOAT": lambda r: "1.5",
    "CHAR": lambda r: "'c'", "STRING": lambda r: '"s"', "FSTRING": lambda r: 'f"{a}"', "BYTES": lambda r: 'b"x"',
    "WORD": lambda r: r.choice(NAMES + ["in", "match"]), "BAR": lambda r: "|", "LABEL": lambda r: "outer",
}
INF = 10 ** 6


def mindepth():
    d = {k: INF for k in g.rules}

    def m(e):
        o = e[0]
        if o in ("tok", "kind", "not"): return 1
        if o == "rule": return d[e[1]] + 1
        if o == "alt": return min(m(x) for x in e[1])
        if o == "seq": return max([m(x) for x in e[1]] or [0])
        if o in ("star", "opt", "list"): return 0
        if o == "list1": return m(e[1])
        return m(e[1])
    ch = True
    while ch:
        ch = False
        for k, e in g.rules.items():
            v = m(e)
            if v < d[k]:
                d[k] = v; ch = True
    return d, m


D, M = mindepth()


def gen(e, r, depth, out, same=False, tight=False):
    o = e[0]
    if o == "tok" or o == "kind":
        if o == "kind" and e[1] == "END":
            out.append(("END", False, False)); return
        t = e[1] if o == "tok" else KIND[e[1]](r)
        out.append((t, same, tight)); return
    if o == "rule":
        return gen(g.rules[e[1]], r, depth - 1, out, same, tight)
    if o == "alt":
        xs = [x for x in e[1] if M(x) <= depth] or [min(e[1], key=M)]
        return gen(r.choice(xs), r, depth, out, same, tight)
    if o == "seq":
        first = True
        for x in e[1]:
            n = len(out)
            gen(x, r, depth, out, same and first, tight and first)
            if len(out) > n: first = False
        return
    if o in ("star", "opt", "plus", "list", "list1"):
        k = {"opt": r.random() < 0.35, "star": r.choice([0, 0, 1, 2]), "plus": r.choice([1, 1, 2]), "list": r.choice([0, 1, 1, 2]), "list1": r.choice([1, 1, 2])}[o]
        if depth <= 0 or M(e[1]) > depth: k = 1 if o in ("plus", "list1") else 0
        for i in range(int(k)):
            if i and o in ("list", "list1"): out.append((",", False, False))
            gen(e[1], r, depth, out, same and i == 0, tight and i == 0)
        return
    if o == "same": return gen(e[1], r, depth, out, True, tight)
    if o == "tight": return gen(e[1], r, depth, out, same, True)
    if o == "not": return
    if o in ("h", "free"): return gen(e[1], r, depth, out, same, tight)
    raise SystemExit(o)


def text(out, r, lines):
    s, first = "", True
    for t, same, tight in out:
        if t == "END":
            s += r.choice(["\n", "\n", ";"]); first = True; continue
        if tight: pass
        elif not first and not same and r.random() < lines: s += "\n"
        elif not first: s += " "
        s += t; first = False
    return s


def main(n, depth, lines, seed, rule):
    r = random.Random(seed)
    one = none = several = 0
    shown = 0
    nones = []
    for i in range(n):
        out = []
        gen(("rule", rule), r, depth, out)
        if len(out) > 60 or len(out) < 2: continue
        s = text(out, r, lines)
        try:
            trees, msg = read(s, rule)
        except LexError as e:
            continue
        if not trees:
            none += 1
            if len(nones) < 400: nones.append((s, msg))
        elif len(trees) == 1: one += 1
        else:
            several += 1
            if shown < 12:
                shown += 1
                print("---- several:", repr(s))
                for t in trees[:2]: print("     ", show(t)[:300])
    print("rule %s depth %d lines %.2f: one %d, several %d, none %d" % (rule, depth, lines, one, several, none))
    return nones


if __name__ == "__main__":
    n = int(sys.argv[1]); depth = int(sys.argv[2]); lines = float(sys.argv[3]); seed = int(sys.argv[4]); rule = sys.argv[5]
    nones = main(n, depth, lines, seed, rule)
    if len(sys.argv) > 6:
        for s, m in nones[:int(sys.argv[6])]: print("none:", repr(s), "|", m)
