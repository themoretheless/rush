"""What a loop adds up (spec 2.1 rule 5 and 6.1): fused multiply-add, chains, 32 lanes in blocks of 16384."""
import math
import struct
from fractions import Fraction
from values import fround


def round_to(q, t):
    """The float of type t nearest to the rational q, ties to even."""
    q = Fraction(q)
    if q == 0:
        return 0.0
    if t == "flit":
        t = "f64"
    bits, emin, emax = {"f64": (53, -1074, 1024), "f32": (24, -149, 128), "f16": (11, -24, 16)}[t]
    s, a = (-1 if q < 0 else 1), abs(q)
    e = a.numerator.bit_length() - a.denominator.bit_length()
    if Fraction(2) ** e > a:
        e -= 1
    u = max(e - bits + 1, emin)
    x = a / Fraction(2) ** u
    k = math.floor(x)
    r = x - k
    if r > Fraction(1, 2) or r == Fraction(1, 2) and k & 1:
        k += 1
    y = Fraction(k) * Fraction(2) ** u
    if y >= Fraction(2) ** emax:
        return s * math.inf
    if y == 0:
        return s * 0.0
    return s * float(y)


def fma(a, b, c, t):
    """a * b + c with one rounding."""
    if a - a or b - b or c - c or a == 0 or b == 0 or a != a or b != b or c != c:        # infinite, NaN or a product of zero
        return fround(a * b + c, t)
    if t in ("f32", "f16"):                                  # the product is exact in f64; the sum is rounded to odd, then once to t
        p = a * b
        s = p + c
        q = s - p
        e = (p - (s - q)) + (c - q)
        if e and not struct.unpack("<Q", struct.pack("<d", s))[0] & 1:
            s = math.nextafter(s, math.inf if e > 0 else -math.inf)
        return fround(s, t)
    if FMA is not None:
        try:
            return FMA(a, b, c)
        except (OverflowError, ValueError):
            pass
    e = Fraction(a) * Fraction(b) + Fraction(c)
    return round_to(e, t) if e else 0.0


FMA = getattr(math, "fma", None)                             # since Python 3.13


def one(acc, r, t, kind):
    """Adds the value of one round: a number, a product (x, y), or None for a round that adds nothing."""
    if r is None:
        return acc
    if kind == "*":
        return fround(acc * r, t)
    if isinstance(r, tuple):
        return fma(r[0], r[1], acc, t)
    return fround(acc + r, t)


def in_order(v, rounds, t, kind="+"):
    for r in rounds:
        v = one(v, r, t, kind)
    return v


def in_lanes(c, t, kind):
    z = -0.0 if kind == "+" else 1.0
    l = [z] * 32
    for i, r in enumerate(c):
        l[i % 32] = one(l[i % 32], r, t, kind)
    for w in (16, 8, 4, 2, 1):
        for j in range(w):
            l[j] = one(l[j], l[j + w], t, kind)
    return l[0]


def add_up(v, rounds, t, kind="+", chain=False):
    """`v` behind a loop whose rounds had these values."""
    if chain or len(rounds) < 16:
        return in_order(v, rounds, t, kind)
    blocks = [in_lanes(rounds[i:i + 16384], t, kind) for i in range(0, len(rounds), 16384)]
    return one(v, add_up(-0.0 if kind == "+" else 1.0, blocks, t, kind), t, kind)
