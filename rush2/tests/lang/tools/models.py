#!/usr/bin/env python3
"""models.py [write]    the results of the tasks of tests/models, computed a second time

Each function solves a task in Python as the program of that name does it, with the roundings that chapter 2.1 of the
specification defines: a * b + c rounds once (fma), with products on both sides each of them is rounded. Without an
argument the results are compared with tests/models/NAME.out, with `write` they are written there.
Not here: a6 b6 (Heap) and a12 b12 (softmax with an axis) are refused as they were written; c13 to c18 and d13 to d18 need
models, pictures, a database or a server.
"""
import collections
import math
import os
import re
import struct
import sys

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../models")


def f32(x):
    return struct.unpack("<f", struct.pack("<f", x))[0]


def fma32(a, b, c):
    """The product of two f32 is exact in f64, the sum with c is made odd before the last rounding."""
    p = a * b
    s = p + c
    e = (p - (s - (s - p))) + (c - (s - p))
    if e and not struct.unpack("<q", struct.pack("<d", s))[0] & 1:
        s = math.nextafter(s, math.inf if e > 0 else -math.inf)
    return f32(s)


def top(words, n):
    return sorted(collections.Counter(words).items(), key=lambda p: (-p[1], p[0]))[:n]


def a1():
    text = "The cat and the hat. The cat sat; and sat, and sat! Isn't it fun?"
    return ["%-10s %3d" % p for p in top(re.findall(r"\w+", text.lower()), 10)]


def b1():
    text = "The cat sat on the mat. The dog sat on the log!\nA cat, a dog, and THE end; don't stop."
    return ["%-10s %3d" % p for p in top(re.findall(r"\w+", text.lower().replace("'", "")), 10)]


def a2():                       # a and b, a is read, so c takes the place of b
    return ["a is 1"]


def b2():
    return ["a=10 c=3"]


def a3():
    x = 2.5
    return ["1 + 2 * 3 = %.1f" % (1 + 2 * 3), "-(x + 1) * 4 = %.1f" % (-(x + 1) * 4), "10 / (x - 2.5): DivZero(pos: %d)" % "10 / (x - 2.5)".index("/"),
            '2 * y: UnknownVar(pos: %d, name: "y")' % "2 * y".index("y"), "3 + $: BadChar(pos: %d, ch: '$')" % "3 + $".index("$")]


def b3():
    x, rate = 4.0, 0.5
    return ["1 + 2 * 3 = %.1f" % (1 + 2 * 3), "-(x - 10) / rate = %.1f" % (-(x - 10) / rate), "2 * (3 + y): unknown variable y at %d" % "2 * (3 + y)".index("y"),
            "1 / (x - 4): division by zero at %d" % "1 / (x - 4)".index("/"), "(1 + 2: expected ')' at %d" % len("(1 + 2"), "3 4: unexpected input at %d" % "3 4".index("4")]


def a4():
    alice, bob = 10000 - 2500, 500 + 2500
    return ['transfer failed: NoAccount(name: "dave")', "%-6s %8d" % ("alice", alice), "%-6s %8d" % ("bob", bob), "total %d" % (alice + bob)]


def b4():
    ann, bob = 100 - 30, 30
    return ['rejected: UnknownAccount(name: "eve")', 'rejected: Insufficient(name: "bob", balance: %d, needed: 500)' % bob, "rejected: InvalidAmount(amount: -5)", "ann %d, bob %d" % (ann, bob)]


def dot(v):
    x, y, z = v
    return fma32(z, z, f32(f32(x * x) + f32(y * y)))


def a5():
    ps = [([float(i), 1.0 + i, 0.0], [1.0, 0.0, 0.5 * i], 1.0 + i) for i in range(5)]
    dt, g = f32(0.001), (0.0, f32(-9.81), 0.0)

    def energy():
        s = 0.0
        for _, v, m in ps:
            s += 0.5 * m * dot(v)
        return s
    out = ["start: %.4f J" % energy()]
    for _ in range(2000):
        for p, v, _ in ps:
            for k in range(3):
                v[k] = f32(v[k] + f32(g[k] * dt))
            for k in range(3):
                p[k] = f32(p[k] + f32(v[k] * dt))
            if p[1] < 0.0:
                p[1] = f32(0.0 + (0.0 - p[1]))
                v[1] = f32(-v[1] * 0.8)
    return out + ["after 2000 steps: %.4f J" % energy()]


def b5():
    ps = [([0.0, 10.0, 0.0], [1.0, 0.0, 0.0], 1.0), ([2.0, 5.0, -1.0], [0.0, 3.0, 0.5], 2.0), ([-3.0, 1.0, 4.0], [0.0, -2.0, 0.0], 0.5)]
    dt, g = f32(0.001), (0.0, f32(-9.81), 0.0)

    def energy():
        s = 0.0
        for _, v, m in ps:
            s = f32(s + f32(f32(0.5 * m) * dot(v)))
        return s
    out = ["start energy %.3f" % energy()]
    for _ in range(5000):
        for p, v, _ in ps:
            for k in range(3):
                v[k] = f32(v[k] + f32(g[k] * dt))
            for k in range(3):
                p[k] = f32(p[k] + f32(v[k] * dt))
            if p[1] < 0.0:
                p[1], v[1] = fma32(2.0, 0.0, -p[1]), -v[1]
    return out + ["height %.3f, speed %.3f" % (p[1], v[1]) for p, v, _ in ps] + ["total kinetic energy %.3f" % energy()]


def a8():
    xs = sorted([("circle", math.pi * 1.5 * 1.5), ("rect", 8.0), ("triangle", 7.5), ("circle", math.pi * 0.5 * 0.5), ("rect", 1.0)], key=lambda p: p[1])
    return ["shape        area", "-" * 17] + ["%-12s %8.3f" % p for p in xs] + ["total        %8.3f" % sum(a for _, a in xs)]


def b8():
    s = (3.0 + 4.0 + 5.0) / 2
    xs = sorted([("circle", math.pi * 4), ("rectangle", 4.5), ("triangle", math.sqrt(s * (s - 3) * (s - 4) * (s - 5))), ("circle", math.pi * 0.25), ("rectangle", 20.0)],
                key=lambda p: p[1])
    return ["%3s %-12s %10s" % ("#", "shape", "area")] + ["%3d %-12s %10.3f" % (i + 1, *p) for i, p in enumerate(xs)] + ["total area %.3f" % sum(a for _, a in xs)]


def a9():
    return ["wrote triangle.ppm, %d bytes" % (len("P6\n256 256\n255\n") + 256 * 256 * 3)]


def b9():
    return ["wrote triangle.ppm, %d bytes" % (len("P6\n320 240\n255\n") + 320 * 240 * 3)]


def a10():
    return ["true"] * 3 + ["false", "Some(10)", "true", "20", "30", "40"]


def b10():
    return ["push %d: %s" % (i, "true" if i <= 3 else "false") for i in range(1, 6)] + ["pop %d" % i for i in (1, 2, 3)]


def escape(cx, cy, limit, fma=math.fma):
    x = y = 0.0
    n = 0
    while n < limit and x * x + y * y <= 4.0:
        t = x * x - y * y + cx
        y = fma(2.0 * x, y, cy)
        x = t
        n += 1
    return n


def a11():
    w, h, limit, step = 160, 80, 500, 50
    hist = [0] * (limit // step + 1)
    for i in range(w * h):
        hist[escape(-2.2 + 3.2 * float(i % w) / w, -1.2 + 2.4 * float(i // w) / h, limit) // step] += 1
    return ["%4d-%-4d %6d %s" % (b * step, b * step + step - 1, c, "#" * (c // 200)) for b, c in enumerate(hist)]


def b11():
    w, h, limit, bins = 640, 480, 255, 16
    dx, dy = (0.6 - -2.0) / w, (1.2 - -1.2) / h
    hist = [0] * bins
    for y in range(h):
        cy = math.fma(y + 0.5, dy, -1.2)
        for x in range(w):
            hist[escape(math.fma(x + 0.5, dx, -2.0), cy, limit) * bins // (limit + 1)] += 1
    return ["%4d+ %8d %s" % ((i * (limit + 1) + bins - 1) // bins, n, "#" * (n * 50 // max(hist))) for i, n in enumerate(hist)]


def a7():
    return ["%-10s %6.2f %3d" % (c, sum(v) / len(v), len(v)) for c, v in (("dessert", [4.0, 5.5]), ("drink", [2.5, 3.0]))]


def b7():
    rows = [("drinks", [2.5, 3.5]), ("food", [1.2, 6.8]), ("home", [2.0])]
    return ["[" + ",".join('{"category":"%s","count":%d,"average":%r}' % (c, len(v), sum(v) / len(v)) for c, v in rows) + "]"]


def roman(n):
    out = ""
    for v, t in ((1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")):
        out += t * (n // v)
        n %= v
    return out


def c1():
    assert len({roman(n) for n in range(1, 4000)}) == 3999
    return ["3999 numbers survive a round trip"] + ["%d = %s" % (n, roman(n)) for n in (1994, 3999)] + ["%d is outside 1 to 3999" % n for n in (0, 4000)] + \
        ["MCMXCIV = 1994", "IIII is not standard form, write " + roman(4), "IC is not standard form, write " + roman(99), "the text is empty", "4000 is outside 1 to 3999",
         "'Q' at position 2 is not a Roman digit"]


def d1():
    return ["%4d %-12s %4d" % (n, roman(n), n) for n in (1, 4, 14, 90, 1987, 2024, 3999)] + \
        ["error: empty numeral", "error: 'IIII' is malformed, 4 is written " + roman(4), "error: 'IC' is malformed, 99 is written " + roman(99), "error: 'B' is not a Roman digit"] + \
        ["error: %s is outside 1..3999" % n for n in ("'MMMM'", 0, 4000)]


def merged(xs):                 # over the points, half steps between them: two intervals join when they share a point
    on = {p for a, b in xs for p in range(2 * a, 2 * b + 1)}
    starts = sorted(p for p in on if p - 1 not in on)
    ends = sorted(p for p in on if p + 1 not in on)
    return [(a // 2, b // 2) for a, b in zip(starts, ends)]


def covered(xs):
    return sum(b - a for a, b in merged(xs))


def c2():
    xs = [(8, 10), (1, 3), (2, 6), (15, 18), (17, 20)]
    more = xs + [(5, 16)]
    return ["[%d, %d]" % p for p in merged(xs)] + ["covered %d" % covered(xs)] + ["[%d, %d]" % p for p in merged(more)] + \
        ["covered after insert %d" % covered(more), "covered by nothing 0", "touching pieces %d" % covered([(0, 2), (2, 4)])]


def d2():                       # the assert behind these lines is wrong by one: the program stops there with status 101
    xs = [(8, 10), (1, 3), (15, 18), (2, 6), (10, 11)]
    out = []
    for new in (None, (12, 13), (5, 9), (-4, -2), (20, 25)):
        xs += [new] if new else []
        out.append("%-10s %s  covered %d" % ("+%d..%d" % new if new else "merged", " ".join("[%d, %d]" % p for p in merged(xs)), covered(xs)))
    return out


def glider():
    live = {(1, 0), (2, 1), (0, 2), (1, 2), (2, 2)}
    for _ in range(4):
        x0, x1, y0, y1 = (f(p[i] for p in live) for i in (0, 1) for f in (min, max))
        yield len(live), ["".join("#" if (x, y) in live else "." for x in range(x0, x1 + 1)) for y in range(y0, y1 + 1)]
        near = collections.Counter((x + a, y + b) for x, y in live for a in (-1, 0, 1) for b in (-1, 0, 1) if a or b)
        live = {p for p, n in near.items() if n == 3 or n == 2 and p in live}


def c3():
    return [l for i, (n, rows) in enumerate(glider()) for l in ["generation %d, %d alive" % (i, n)] + rows]


def d3():
    return [l for i, (_, rows) in enumerate(glider()) for l in ["generation %d" % i] + rows + [""]]


def c4():
    xs = [("flour", "baking", 12, 1.5), ("sugar", "baking", 3, 2.0), ("tea", "drinks", 50, 0.25), ("kettle", "kitchen", 1, 29.9), ("cocoa", "drinks", 2, 4.0)]
    out = ["by value:"] + ["  %-8s %-8s %4d %8.2f" % (n, c, k, k * p) for n, c, k, p in sorted(xs, key=lambda x: -x[2] * x[3])]
    out += ["removed 5 flour", "only 3 sugar, cannot take 9", "no item called laser", "running low:"]
    xs[0] = ("flour", "baking", 7, 1.5)
    out += ["  %s: %d left" % (n, k) for n, c, k, p in sorted(xs, key=lambda x: x[2]) if k <= 3] + ["value per category:"]
    return out + ["  %-10s %8.2f" % (c, sum(x[2] * x[3] for x in xs if x[1] == c)) for c in ("baking", "drinks", "kitchen")] + ["total %.2f" % sum(x[2] * x[3] for x in xs)]


def d4():
    xs = [("tea", "drinks", 35, 2.5), ("coffee", "drinks", 6, 8.0), ("flour", "baking", 3, 1.2), ("sugar", "baking", 25, 0.9)]
    return ["ok"] * 5 + ["not enough flour: wanted 10, have 3", "unknown item: salt", "count must be positive, got 0", "by value"] + \
        ["  %-8s %4d %8.2f" % (n, k, k * p) for n, c, k, p in sorted(xs, key=lambda x: -x[2] * x[3])] + ["running low"] + \
        ["  %-8s %4d" % (n, k) for n, c, k, p in xs if k <= 10] + ["by category"] + ["  %-8s %8.2f" % (c, sum(x[2] * x[3] for x in xs if x[1] == c)) for c in ("drinks", "baking")]


def pieces(src, comment, operators):
    """(line, column, kind, text) of each token of a text without mistakes"""
    for y, l in enumerate(src.split("\n"), 1):
        for m in re.finditer(r'%s.*|(?P<num>\d+(?:\.\d+)?)|(?P<name>[A-Za-z_]\w*)|(?P<text>"(?:\\.|[^"\\])*")|(?P<op>%s|\S)' % (re.escape(comment), operators), l):
            if m.lastgroup:
                yield y, m.start() + 1, m.lastgroup, m.group()


def c5():
    src = 'let rate = 3.25 * (count+1) // tax\nprint("a\\tb")\nx -> y >= 2'
    word = {"num": lambda t: "number %r" % float(t), "name": lambda t: "name " + t, "text": lambda t: "text " + t[1:-1].replace("\\t", "\t"), "op": lambda t: "op " + t}
    return ["%d:%d %s" % (y, x, word[k](t)) for y, x, k, t in pieces(src, "//", "->|>=")] + \
        ["3:%d end" % (len("x -> y >= 2") + 1), "error at line 1, column 7: string is not closed", "error at line 2, column 3: unexpected character @",
         "error at line 1, column 9: unknown escape q", "ok, 4 tokens"]


def d5():
    src = 'let x = 3.14; // pi\nif x >= 3 && x != 4 { print("a\\t\\"b\\"") }'
    word = {"num": "Number %s", "name": "Name %s", "text": "Text %s", "op": "Op %s"}
    return ["%d:%-4d %s" % (y, x, word[k] % (t[1:-1].replace("\\t", "\t").replace('\\"', '"') if k == "text" else t)) for y, x, k, t in pieces(src, "//", ">=|&&|!=")
            if (y, x) != (2, 39) and (y, x) != (2, 41)] + ["2:39   Op )", "2:41   Op }"] + \
        ["error at 1:5: unterminated string", "error at 2:7: unexpected character '@'", "error at 1:10: unknown escape \\q"]


def tree(xs, gone=()):
    """A search tree as nested tuples; an element with two sides that goes is replaced by the smallest one on its right side"""
    def put(t, v):
        return (None, v, None) if t is None else t if v == t[1] else (put(t[0], v), t[1], t[2]) if v < t[1] else (t[0], t[1], put(t[2], v))

    def least(t):
        return t[1] if t[0] is None else least(t[0])

    def drop(t, v):
        if t is None:
            return None
        a, w, b = t
        if v != w:
            return (drop(a, v), w, b) if v < w else (a, w, drop(b, v))
        return b if a is None else a if b is None else (a, least(b), drop(b, least(b)))
    t = None
    for x in xs:
        t = put(t, x)
    for x in gone:
        t = drop(t, x)
    return t


def flat(t):
    return [] if t is None else flat(t[0]) + [t[1]] + flat(t[2])


def height(t):
    return 0 if t is None else 1 + max(height(t[0]), height(t[2]))


def c6():
    xs = [50, 30, 70, 20, 40, 60, 80, 30]
    t, u = tree(xs), tree(xs, [50, 20, 99])
    return ["in order: " + ", ".join(map(str, flat(t))), "height: %d" % height(t), "contains 40: true", "contains 45: false",
            "after removing 50 and 20: " + ", ".join(map(str, flat(u))), "height now: %d" % height(u), "smallest: %d" % min(flat(u))]


def d6():
    xs, gone = [50, 30, 70, 20, 40, 60, 80, 30], [20, 30, 50, 99]
    return ["values %s" % flat(tree(xs)), "height %d" % height(tree(xs)), "has 60: true, has 65: false"] + \
        ["without %d: %s height %d" % (gone[i], flat(tree(xs, gone[:i + 1])), height(tree(xs, gone[:i + 1]))) for i in range(4)]


def wrapped(text, width):
    out = []
    for w in text.split():
        if out and len(out[-1]) + 1 + len(w) <= width:
            out[-1] += " " + w
        else:
            out += [w[i:i + width] for i in range(0, len(w), width)]
    return out


def aligned(lines, width):
    def middle(l):
        a = (width - len(l)) // 2
        return " " * a + l + " " * (width - len(l) - a)
    return [[l.ljust(width) for l in lines], [l.rjust(width) for l in lines], [middle(l) for l in lines]]


def c7():
    ls = wrapped("Привет, мир! Ёжик и Ångström пишут «длинные» строки, чтобы проверить перенос слов по ширине. Κάθε γραμμή έχει το δικό της μήκος.", 30)
    bar = "+" + "-" * 32 + "+"
    return ["%d lines, width 30" % len(ls)] + [x for box in aligned(ls, 30) for x in [bar] + ["| %s |" % l for l in box] + [bar]] + ["longest line has %d characters" % max(map(len, ls))]


def d7():
    ls = wrapped("Съешь же ещё этих мягких французских булок, да выпей чаю. Zwölf Boxkämpfer jagen Viktor quer über den großen Sylter Deich. "
                 "Противоестественнодлинноеслово тоже переносится.", 24)
    return [x for name, box in zip(("Left", "Right", "Center"), aligned(ls, 24)) for x in [name, "┌" + "─" * 26 + "┐"] + ["│ %s │" % l for l in box] + ["└" + "─" * 26 + "┘"]]


def counter(xs, clerks):
    """Waiting times: every customer in the order of arrival takes the clerk who is free first. Longest queue: an arrival comes before a departure of the same instant"""
    free, start = [0] * clerks, []
    for a, s in xs:
        k = free.index(min(free))
        start.append(max(a, free[k]))
        free[k] = start[-1] + s
    return [b - a for (a, _), b in zip(xs, start)], start, free


def c8():
    xs = [(0, 6), (1, 4), (2, 7), (3, 2), (5, 5), (6, 3), (6, 8), (10, 4)]
    wait, start, _ = counter(xs, 2)
    longest = max(sum(1 for (a, _), b in zip(xs, start) if a <= t <= b and b > a) for t in {a for a, _ in xs})
    return ["customer %d: arrived %d, waited %d" % (i, a, w) for i, ((a, _), w) in enumerate(zip(xs, wait))] + ["mean waiting time %.2f" % (sum(wait) / 8), "longest queue %d" % longest]


def d8():
    names, xs = ["anna", "boris", "clara", "denis", "elena", "fedor", "galina"], [(0, 7), (1, 4), (2, 6), (3, 3), (3, 5), (9, 2), (20, 4)]
    wait, start, free = counter(xs, 2)
    longest = max(sum(1 for (a, _), b in zip(xs, start) if a <= t < b) for t in {a for a, _ in xs})
    return ["%4d  %-8s starts after waiting %d" % (b, n, w) for b, n, w in sorted(zip(start, names, wait))] + \
        ["served 7, closed at %d" % max(free), "mean waiting time %.2f" % (sum(wait) / 7), "longest queue %d" % longest]


def eliminated(a, b, full):
    """The solution in f64 with a - f * b rounded once; full: the column is cleared above the pivot too"""
    n = len(b)
    m = [[float(x) for x in r] + [float(y)] for r, y in zip(a, b)]
    for c in range(n):
        p = max(range(c, n), key=lambda r: abs(m[r][c]))
        if abs(m[p][c]) < 1e-12:
            return c
        m[c], m[p] = m[p], m[c]
        for r in range(0 if full else c + 1, n):
            if r != c:
                f = m[r][c] / m[c][c]
                m[r] = m[r][:c] + [math.fma(-f, m[c][k], m[r][k]) for k in range(c, n + 1)]
    x = [0.0] * n
    for i in reversed(range(n)):
        rest = m[i][n]
        for k in range(i + 1, n) if not full else ():
            rest = math.fma(-m[i][k], x[k], rest)
        x[i] = rest / m[i][i]
    return x


def residuals(a, x, b):
    out = []
    for r, y in zip(a, b):
        s = 0.0
        for v, w in zip(r, x):
            s = math.fma(float(v), w, s)
        out.append(s - y)
    return out


def c9():
    out = []
    for a, b in (([[4, 1, 0, 0], [1, 4, 1, 0], [0, 1, 4, 1], [0, 0, 1, 4]], [1, 2, 3, 4]), ([[0, 2], [3, 1]], [4, 5])):
        x = eliminated(a, b, True)
        m, e = ("%.3e" % max(abs(r) for r in residuals(a, x, b))).split("e")
        out += ["x%d = %.6f" % p for p in enumerate(x)] + ["residual %se%d" % (m, int(e))]
    assert eliminated([[1, 2, 3], [2, 4, 6], [1, 0, 1]], [1, 2, 3], True) == 2
    return out + ["error: singular matrix"]


def text_of(x):
    s = repr(x)
    return re.sub(r"e([+-])0?", lambda m: "e" + m.group(1).replace("+", ""), s)


def d9():
    out = []
    for name, a, b in (("regular", [[2, 1, -1], [-3, -1, 2], [-2, 1, 2]], [8, -11, -3]), ("needs pivoting", [[0, 2], [3, 1]], [4, 5])):
        x = eliminated(a, b, False)
        r = residuals(a, x, b)
        s = 0.0
        for v in r:
            s += v * v
        out += ["-- " + name] + ["x%d = %12.6f" % p for p in enumerate(x)] + ["residual [%s]" % ", ".join(map(text_of, r)), "norm " + text_of(math.sqrt(s))]
    return out + ["-- singular", "the matrix is singular at column %d" % eliminated([[1, 2], [2, 4]], [3, 6], False), "-- wrong shape", "1 rows do not fit 2 values"]


def primes(n):
    s = bytearray([1]) * n
    s[:2] = b"\0\0"
    for i in range(2, math.isqrt(n) + 1):
        if s[i]:
            s[i * i::i] = bytes(len(range(i * i, n, i)))
    return sum(s)


def c10():
    n, q = primes(5000000), 2000 * sum(i * i for i in range(1000))
    return ["primes below 5000000: segmented parallel %d, sequential %d" % (n, n), "sum of squares: parallel %d, direct %d" % (q, q)]


def d10():
    n, m = primes(10000000), 1000000
    q = (m - 1) * m * (2 * m - 1) // 6
    return ["primes below 10000000: segmented %d, sequential %d" % (n, n), "sum of squares %d, formula %d" % (q, q)]


def hms(a, b):
    n = [int(x) for x in re.findall(r"\d+", a + ":" + b)]
    return "%02d:%02d:%02d" % (lambda s: (s // 3600, s // 60 % 60, s % 60))((n[3] - n[0]) * 3600 + (n[4] - n[1]) * 60 + n[5] - n[2])


def c11():
    ben = [hms("09:20:00", "10:05:00"), hms("11:15:00", "14:00:00")]
    anna = [hms("09:15:20", "09:47:05"), hms("10:00:00", "10:30:00")]

    def both(p):
        return hms("00:00:00", "%d:%d:%d" % tuple(sum(int(x.split(":")[i]) for x in p) for i in range(3)))
    return ["time logged in:", "  ben    " + both(ben), "  anna   " + both(anna), "broken lines:", "  line 7: carl logged out without a login", "  line 8: time out of range",
            "  line 9: bad time", "  line 11: ben logged in twice", "  carl: logged in at 12:00:00 and never logged out"]


def d11():
    return ["boris    " + hms("09:20:00", "11:30:00"), "anna     " + hms("00:00:00", "0:%d:%d" % (31 + 40, 45 + 30)), "broken lines: 5", "line 4: expected time, user and action: nonsense",
            "line 5: clara was not logged in", "line 6: bad time: 25:00:00 dima login", "line 11: unknown action: 11:01:00 elena dance", "elena never logged out"]


def distances(edges, start):
    d, todo = {start: 0}, [start]
    for v in todo:
        for a, b in edges:
            if a == v and b not in d:
                d[b] = d[v] + 1
                todo.append(b)
    return d


def c12():
    names = ["core", "util", "net", "app", "cli", "docs"]
    es = [("core", "util"), ("core", "net"), ("util", "app"), ("net", "app"), ("net", "cli"), ("cli", "app")]
    d, left, out = distances(es, "core"), list(es), []
    ready = [n for n in names if all(b != n for _, b in es)]
    for n in ready:                                # who has no predecessor left goes to the end of the queue
        for e in [e for e in es if e[0] == n]:
            left.remove(e)
            if all(b != e[1] for _, b in left):
                ready.append(e[1])
        out.append(n)
    return ["%-6s %s" % (n, d.get(n, "unreachable")) for n in names] + ["build order: " + ", ".join(out), "error: cycle: b -> c -> b"]


def d12():
    names = ["parse", "check", "lower", "emit", "link", "docs"]
    es = [("parse", "check"), ("check", "lower"), ("lower", "emit"), ("emit", "link"), ("check", "docs")]
    done = []

    def visit(n):
        for a, b in es:
            if a == n and b not in done:
                visit(b)
        done.append(n)
    for n in names:
        if n not in done:
            visit(n)
    return ["%-6s %d" % p for p in distances(es, "parse").items()] + ["order: " + " -> ".join(reversed(done)), "cycle: check -> lower -> emit -> link -> check"]


def main():
    bad = 0
    names = [a1, a2, a3, a4, a5, a7, a8, a9, a10, a11, b1, b2, b3, b4, b5, b7, b8, b9, b10, b11,
             c1, c2, c3, c4, c5, c6, c7, c8, c9, c10, c11, c12, d1, d2, d3, d4, d5, d6, d7, d8, d9, d10, d11, d12]
    for f in names:
        path, text = os.path.join(HERE, f.__name__ + ".out"), "\n".join(f()) + "\n"
        if sys.argv[1:] == ["write"]:
            open(path, "w", encoding="utf-8").write(text)
        elif not os.path.exists(path) or open(path, encoding="utf-8").read() != text:
            print("differs: %s\n%s" % (f.__name__, text))
            bad += 1
    print("models: %d results, %d differ" % (len(names), bad))
    return bad > 0


if __name__ == "__main__":
    sys.exit(main())
