"""Expectations for std/core/decimal.rush that share nothing with it: exact fractions, and Python's own repr"""
import struct
from fractions import Fraction

FORMS = {"f64": (52, 11), "f32": (23, 8), "f16": (10, 5), "bf16": (7, 8)}

def value(bits, kind):
    """The exact value of a bit pattern: Fraction, or 'inf', '-inf', 'nan' (None for the sign of zero)"""
    d, w = FORMS[kind]
    s, e, m = bits >> (d + w), bits >> d & (1 << w) - 1, bits & (1 << d) - 1
    bias = (1 << w - 1) - 1
    if e == (1 << w) - 1:
        return "nan" if m else "-inf" if s else "inf"
    v = Fraction(m if e == 0 else m | 1 << d) * Fraction(2) ** ((e or 1) - bias - d)
    return -v if s else v

def nearest(x, kind):
    """The bits of the number next to the Fraction x >= 0, halves to even"""
    d, w = FORMS[kind]
    bias = (1 << w - 1) - 1
    least = 1 - bias - d
    if x == 0: return 0
    # exponent so that the mantissa has d + 1 bits
    n, m = x.numerator, x.denominator
    e = n.bit_length() - m.bit_length() - d - 1
    while True:
        q = Fraction(n, m) / Fraction(2) ** e
        if q >= 1 << d + 1: e += 1
        elif q < 1 << d: e -= 1
        else: break
    if e < least:
        e = least
        q = Fraction(n, m) / Fraction(2) ** e
    f = q.numerator // q.denominator
    r = q - f
    if r > Fraction(1, 2) or r == Fraction(1, 2) and f & 1: f += 1
    b = (e - least << d) + f
    return min(b, ((1 << w) - 1) << d)

def digits(x, kind, bits):
    """The shortest digits and the exponent of the first one: brute force over all decimals of n digits around x"""
    d, w = FORMS[kind]
    lo = value(bits - 1, kind)
    hi = value(bits + 1, kind)
    if hi == "inf": hi = 2 * x - lo if lo is not None else None
    a, b = (lo + x) / 2, (x + hi) / 2
    even = bits & 1 == 0
    e = 0
    # power of ten of the first digit
    e = len(str(x.numerator)) - len(str(x.denominator))
    while Fraction(10) ** e > x: e -= 1
    while Fraction(10) ** (e + 1) <= x: e += 1
    for n in range(1, 20):
        u = Fraction(10) ** (e - n + 1)
        q = x / u
        f = q.numerator // q.denominator
        best = None
        for c in (f, f + 1):
            v = c * u
            if (a < v < b) or (even and v in (a, b)):
                dist = abs(v - x)
                if best is None or dist < best[0] or dist == best[0] and c % 2 == 0: best = (dist, c)
        if best:
            c = best[1]
            s = str(c)
            return s.rstrip("0") or "0", e + len(s) - n
    raise SystemExit("no digits")

def layout(s, e):
    if e >= 16 or e < -4:
        return s[0] + ("." + s[1:] if len(s) > 1 else "") + "e%d" % e
    if e < 0: return "0." + "0" * (-e - 1) + s
    if len(s) <= e + 1: return s + "0" * (e + 1 - len(s)) + ".0"
    return s[:e + 1] + "." + s[e + 1:]

def text(bits, kind):
    d, w = FORMS[kind]
    v = value(bits, kind)
    if v == "nan": return "NaN"
    if isinstance(v, str): return v
    neg = bits >> (d + w)
    b = bits & (1 << d + w) - 1
    if b == 0: return "-0.0" if neg else "0.0"
    return ("-" if neg else "") + layout(*digits(abs(v), kind, b))

def text64(bits):
    """The same from python's repr"""
    x = struct.unpack("<d", struct.pack("<Q", bits))[0]
    if x != x: return "NaN"
    if x in (float("inf"), float("-inf")): return "inf" if x > 0 else "-inf"
    r = repr(abs(x))
    neg = "-" if bits >> 63 else ""
    if abs(x) == 0: return neg + "0.0"
    m, _, e = r.partition("e")
    e = int(e or 0)
    a, _, b = m.partition(".")
    s = (a + b)
    e += len(a) - 1
    k = len(s) - len(s.lstrip("0"))
    s = s.lstrip("0"); e -= k
    return neg + layout(s.rstrip("0") or "0", e)

def sample64(n, rnd):
    out = []
    for i in range(n):
        k = i % 8
        if k == 0: b = rnd.getrandbits(64)
        elif k == 1: b = struct.unpack("<Q", struct.pack("<d", rnd.choice([1, -1]) * round(rnd.random() * 10 ** rnd.randint(0, 9), rnd.randint(0, 9))))[0]
        elif k == 2: b = (rnd.randint(1, 2046) << 52) + rnd.choice([0, 0, 1, 2, (1 << 52) - 1, (1 << 52) - 2])
        elif k == 3: b = struct.unpack("<Q", struct.pack("<d", float("1e%d" % rnd.randint(-323, 308))))[0] + rnd.randint(-2, 2) & (1 << 64) - 1
        elif k == 4: b = rnd.getrandbits(rnd.randint(1, 52))
        elif k == 5: b = struct.unpack("<Q", struct.pack("<d", float(rnd.getrandbits(rnd.randint(1, 63)))))[0]
        elif k == 6: b = struct.unpack("<Q", struct.pack("<d", float("%de%d" % (rnd.randint(1, 99999), rnd.randint(-30, 30)))))[0]
        else: b = (rnd.randint(1000, 1100) << 52) + rnd.getrandbits(52)
        out.append(b)
    return out
