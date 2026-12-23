#!/usr/bin/env python3
"""minimax.py f32|f64 [NAME...]     prints the constants and polynomials of std/math.rush for this type
minimax.py --check FILE            are the generated parts of FILE what this program prints?

Remez exchange with decimal arithmetic; the coefficients are rounded one after the other to f32 or f64, from the
most important one on, and the rest is fitted again after each rounding. The comment behind each polynomial is the
largest error of the approximation, relative to the result of the function that uses it.
"""
import math
import struct
import sys
from decimal import Decimal as D, getcontext

import hp

getcontext().prec = 60


def f32(x):
    """The nearest f32 as a float (rounded once)."""
    x = D(x)
    y = struct.unpack("f", struct.pack("f", float(x)))[0]
    best = min((abs(D(struct.unpack("f", struct.pack("I", b))[0]) - x), struct.unpack("f", struct.pack("I", b))[0])
               for b in (lambda i: (max(i - 1, 0) if i & 0x7fffffff else i, i, i + 1))(struct.unpack("I", struct.pack("f", y))[0]))
    return best[1]


def f64(x):
    return float(D(x))


def show(x, bits):
    """The shortest decimal text that reads back as this number."""
    if bits == 64:
        s = repr(float(x))
    else:
        for n in range(1, 10):
            s = "%.*g" % (n, x)
            if f32(D(s)) == x:
                break
    if "e" in s:
        m, e = s.split("e")
        s = m + "e" + str(int(e))
    elif "." not in s:
        s += ".0"
    return s


def solve(a, b):
    n = len(b)
    a = [r[:] + [v] for r, v in zip(a, b)]
    for i in range(n):
        p = max(range(i, n), key=lambda r: abs(a[r][i]))
        a[i], a[p] = a[p], a[i]
        q = 1 / a[i][i]
        a[i] = [x * q for x in a[i]]
        for r in range(n):
            if r != i and a[r][i]:
                k = a[r][i]
                a[r] = [x - k * y for x, y in zip(a[r], a[i])]
    return [r[n] for r in a]


class Fit:
    """Approximates f by a sum of c[i] * x^e[i] on [a, b]; w(x) weighs the error."""

    def __init__(self, f, w, a, b, exps, points=None):
        self.a, self.b, self.exps = D(a), D(b), list(exps)
        m = points or 24 * (len(self.exps) + 2)
        mid, half = (self.a + self.b) / 2, (self.b - self.a) / 2
        self.x = [mid + half * D(math.cos(math.pi * (m - i - 0.5) / m)) for i in range(m)]
        self.x[0], self.x[-1] = self.a, self.b
        if self.x[0] == 0:
            self.x[0] = self.x[1] / 64
        self.f = [f(x) for x in self.x]
        self.w = [w(x) for x in self.x]
        self.pw = [[x ** e if e else D(1) for e in self.exps] for x in self.x]

    def remez(self, fixed):
        """Best coefficients when some are given: fixed = {index: value}"""
        free = [i for i in range(len(self.exps)) if i not in fixed]
        rest = [f - sum((fixed[i] * p[i] for i in fixed), D(0)) for f, p in zip(self.f, self.pw)]
        n, m = len(free), len(self.x)
        if n == 0:
            return dict(fixed), max(abs(w * r) for w, r in zip(self.w, rest))
        ref = [min(m - 1, int((1 - math.cos(math.pi * k / n)) / 2 * (m - 1) + 0.5)) for k in range(n + 1)]
        for i in range(1, n + 1):
            if ref[i] <= ref[i - 1]:
                ref[i] = ref[i - 1] + 1
        last = None
        for _ in range(60):
            rows = [[self.pw[r][j] for j in free] + [(-1) ** k / self.w[r]] for k, r in enumerate(ref)]
            sol = solve(rows, [rest[r] for r in ref])
            c, lev = sol[:n], abs(sol[n])
            err = [self.w[i] * (rest[i] - sum(ci * self.pw[i][j] for ci, j in zip(c, free))) for i in range(m)]
            worst = max(abs(e) for e in err)
            if worst <= lev * D("1.0005") or last == ref:
                break
            last = ref
            # extrema of alternating sign
            ext = []
            for i, e in enumerate(err):
                if ext and (err[ext[-1]] > 0) == (e > 0):
                    if abs(e) > abs(err[ext[-1]]):
                        ext[-1] = i
                else:
                    ext.append(i)
            while len(ext) > n + 1:
                if len(ext) == n + 2:
                    ext.pop(0 if abs(err[ext[0]]) < abs(err[ext[-1]]) else -1)
                else:
                    k = min(range(len(ext)), key=lambda q: abs(err[ext[q]]))
                    if 0 < k < len(ext) - 1:
                        j = k - 1 if abs(err[ext[k - 1]]) < abs(err[ext[k + 1]]) else k + 1
                        ext = [e for q, e in enumerate(ext) if q not in (k, j)]
                    else:
                        ext.pop(k)
            if len(ext) < n + 1:
                break
            ref = ext
        out = dict(fixed)
        out.update(zip(free, c))
        return out, worst

    def error(self, c):
        return max(abs(w * (f - sum(D(a) * p for a, p in zip(c, pw)))) for w, f, pw in zip(self.w, self.f, self.pw))

    def rounded(self, bits, keep=None):
        """Coefficients as f32 or f64 (a number, or one for each)."""
        n = len(self.exps)
        bits = [bits] * n if isinstance(bits, int) else bits
        fixed = {i: D(v) for i, v in (keep or {}).items()}
        for i in range(n):
            if i in fixed:
                continue
            c, _ = self.remez(fixed)
            fixed[i] = D(f32(c[i]) if bits[i] == 32 else f64(c[i]))
        c = [float(fixed[i]) for i in range(n)]
        return c, self.error(c)


def log2(x):
    return math.log2(x) if x > 0 else float("-inf")


def log2(x):
    return math.log2(x) if x > 0 else float("-inf")


LN2 = hp.ln2()
PI = hp.pi()
SQ2 = D(2).sqrt()
HALF = D("0.5")


# ---- the functions that are approximated -------------------------------------------------------------------
def exp_tail(r):
    return (hp.expm1(r) - r) / (r * r)


def _atanh(z):
    """(ln((1 + s) / (1 - s)) - 2 s) / s^3, z = s^2"""
    s = z.sqrt()
    return (hp.log1p(2 * s / (1 - s)) - 2 * s) / (s * z)


def log2_tail(z):
    return (_atanh(z) - D(2) / 3) / LN2 / z


def _root(f):
    """(f(r) / r - 1) / r^2 as a function of z = r^2"""
    def g(z):
        r = z.sqrt()
        return (f(r) / r - 1) / z
    return g


def _root_weight(f):
    def g(z):
        r = z.sqrt()
        return z * r / f(r)
    return g


def cos_tail(z):
    return (hp.cos(z.sqrt()) - 1 + z / 2) / (z * z)


def _atan_tail(third):
    """third: 1/3 as the library has it, rounded; the polynomial makes up for the difference"""
    def g(z):
        r = z.sqrt()
        return ((hp.atan(r) / r - 1) / z + third) / z
    return g


def _normal(k):
    """Phi(-a) exp(a^2 / 2) / t for t = 1 / (1 + k a)"""
    def g(t):
        a = (1 / t - 1) / k
        return hp.erfc(a * HALF.sqrt()) / 2 * hp.exp(a * a / 2) / t
    return g


def gamma_tail(w):
    """The rest of Stirling's series for log2 gamma(y), times y; w = 1 / y^2"""
    y = 1 / w.sqrt()
    return (hp.lgamma(y) - (y - HALF) * hp.ln(y) + y - hp.ln(2 * PI) / 2) * y / LN2


B_EXP = LN2 / 2 + D("0.0005")
B_LN = ((SQ2 - 1) / (SQ2 + 1)) ** 2 * D("1.0001")
B_LOG2 = D("0.0595") ** 2
B_QUARTER = D("0.7864") ** 2


def table(bits):
    """name, variable, text of the documentation, function, weight, interval, number of coefficients, points"""
    big = bits == 64
    k = D("0.2") if big else D(f32("0.3"))
    normal = _normal(D(float(k)))
    top = 39 if big else 15
    third = D(1 / 3 if big else f32(D(1) / 3))
    b_erf = D("0.875")
    return [
        # the weight of expm1, which needs more than exp
        ("exp_tail", "r", exp_tail, lambda r: r * r / abs(hp.expm1(r)), -B_EXP, B_EXP, 11 if big else 6, None),
        ("ln_tail", "z", _atanh, lambda z: z / 2, 0, B_LN, 7 if big else 3, None),
        ("log2_tail", "z", log2_tail, lambda z: z * z / 2, 0, B_LOG2, 5 if big else 2, None),
        ("sin_tail", "z", _root(hp.sin), _root_weight(hp.sin), 0, B_QUARTER, 6 if big else 3, None),
        ("cos_tail", "z", cos_tail, lambda z: z * z / hp.cos(z.sqrt()), 0, B_QUARTER, 6 if big else 3, None),
        ("tan_tail", "z", _root(hp.tan), _root_weight(hp.tan), 0, B_QUARTER, 15 if big else 7, None),
        ("asin_tail", "z", _root(hp.asin), _root_weight(hp.asin), 0, D("0.25"), 13 if big else 5, None),
        ("atan_tail", "z", _atan_tail(third), lambda z: z * z * z.sqrt() / hp.atan(z.sqrt()), 0, 1, 19 if big else 8, None),
        ("sinh_tail", "z", _root(hp.sinh), _root_weight(hp.sinh), 0, 1, 7 if big else 4, None),
        ("erf_tail", "z", lambda z: hp.erf(z.sqrt()) / z.sqrt() - 1, lambda z: z.sqrt() / hp.erf(z.sqrt()), 0, b_erf ** 2, 12 if big else 7, None),
        ("erfc_log", "x", lambda x: -hp.ln(hp.erfc(x)) / x, lambda x: x * hp.erfc(x) / hp.erf(x), b_erf, 6 if big else 4, 18 if big else 6, None),
        ("normal_tail", "t", normal, lambda t: 1 / normal(t), 1 / (1 + k * top), 1, 23 if big else 10, 300 if big else 120),
        ("gamma_tail", "w", gamma_tail, lambda w: w.sqrt(), D(1) / (175 if big else 41) ** 2, 1 / D("3.5") ** 2, 10 if big else 4, None),
    ]


def text(name, v, c, bits, err):
    """The function as Rush code: Horner for up to five coefficients, otherwise groups of four (neighbours first,
    because their signs often differ), Horner over the groups, and the first two coefficients at the end."""
    t = "f%d" % bits
    s = [show(x, bits) for x in c]

    def plus(a, b):
        return "%s - %s" % (a, b[1:]) if b[0] == "-" else "%s + %s" % (a, b)

    def horner(xs, x):
        return xs[0] if len(xs) == 1 else plus("%s * %s" % (xs[-1] if len(xs) == 2 else "(" + horner(xs[1:], x) + ")", x), xs[0])

    def group(xs):
        low = horner(xs[:2], v)
        if len(xs) <= 2:
            return low
        return "%s * %s2 + (%s)" % (xs[2] if len(xs) == 3 else "(" + horner(xs[2:], v) + ")", v, low)
    note = "        // error 2^%.1f" % log2(float(err))
    out = ["    fn %s(%s: %s) -> %s {%s" % (name, v, t, t, note)]
    if len(s) <= 5:
        out.append("        " + horner(s, v))
    else:
        groups = [s[i:i + 4] for i in range(2, len(s), 4)]
        out.append("        let %s2 = %s * %s" % (v, v, v))
        names = [g[0] if len(g) == 1 else "p%d" % i for i, g in enumerate(groups)]
        for m, g in zip(names, groups):
            if len(g) > 1:
                out.append("        let %s = %s" % (m, group(g)))
        if len(groups) > 1:
            out.append("        let %s4 = %s2 * %s2" % (v, v, v))
        e = horner(names, v + "4")
        e = plus("%s * %s" % ("(%s)" % e if " " in e else e, v), s[1])
        out.append("        " + plus("(%s) * %s" % (e, v), s[0]))
    out.append("    }")
    return out


def parts(x, bits, n, first=None):
    """A constant as a sum of n floats; the first one may have fewer bits."""
    rest, r = D(x), []
    for i in range(n):
        if i == 0 and first is not None:
            e = math.floor(math.log2(abs(float(rest))))
            q = D(2) ** (first - 1 - e)
            v = float((rest * q).to_integral_value() / q)
        else:
            v = f32(rest) if bits == 32 else f64(rest)
        r.append(v)
        rest -= D(v)
    return r


def constants(bits):
    """(name, value) of the numbers that need more digits than the type has"""
    big = bits == 64
    out = []
    for names, x, first in (
            (("LN2", "LN2_LO"), LN2, None),
            (("LN2_SHORT", "LN2_REST"), LN2, 42 if big else 16),
            (("INV_LN2", "INV_LN2_LO"), 1 / LN2, None),
            (("INV_LN10", "INV_LN10_LO"), 1 / D(10).ln(), None),
            (("HALF_PI", "HALF_PI_LO", "HALF_PI_LO2"), PI / 2, None),
            (("INV_HALF_PI",), 2 / PI, None),
            (("ATANH", "ATANH_LO"), 2 / LN2, None),
            (("ATANH3", "ATANH3_LO"), 2 / LN2 / 3, None),
            (("LOG2_LOW", "LOG2_LOW_LO"), hp.ln(D("0.796875")) / LN2, 40 if big else 14),
            (("LOG2_HIGH", "LOG2_HIGH_LO"), hp.ln(D("1.25")) / LN2, 40 if big else 14),
            (("LOG2_ROOT", "LOG2_ROOT_LO"), hp.ln(2 * PI) / 2 / LN2, None)):
        out += zip(names, parts(x, bits, len(names), first))
    return out


def generate(bits, names=None):
    t = "f%d" % bits
    out = []
    if not names:
        for n, v in constants(bits):
            out.append("    const %s: %s = %s" % (n, t, show(v, bits)))
    for name, v, f, w, a, b, n, points in table(bits):
        if names and name not in names:
            continue
        getcontext().prec = 90 if bits == 64 and n > 14 else 60
        c, e = Fit(f, w, a, b, range(n), points=points).rounded(bits)
        out += [""] + text(name, v, c, bits, e)
    return out


BEGIN, END = "    // made by tools/minimax.py %s", "    // end of the part made by tools/minimax.py"


def between(lines, bits):
    a = lines.index(BEGIN % ("f%d" % bits))
    return a + 1, lines.index(END, a)


def main():
    args = sys.argv[1:]
    if len(args) == 2 and args[0] in ("--check", "--write"):
        lines = open(args[1]).read().split("\n")
        bad = 0
        for bits in (32, 64):
            a, b = between(lines, bits)
            new = generate(bits)
            if args[0] == "--write":
                lines[a:b] = new
            elif lines[a:b] != new:
                bad = 1
                print("the generated part for f%d differs" % bits)
        if args[0] == "--write":
            open(args[1], "w").write("\n".join(lines))
        elif not bad:
            print("constants and polynomials are as generated")
        return bad
    if not args or args[0] not in ("f32", "f64"):
        print(__doc__)
        return 2
    print("\n".join(generate(int(args[0][1:]), args[1:])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
