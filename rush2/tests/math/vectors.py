#!/usr/bin/env python3
"""vectors.py FILE [NAME...]     writes exact values of the elementary functions for f64_all: for each function special values,
random points where most happens, random bits, and points next to the zeros of the trigonometric functions.

A line is NAME X Y HIGH LOW: the exact value is HIGH + LOW ulp(HIGH), and HIGH is the nearest f64. The values come from
tools/hp.py, which needs only the standard library.
"""
import math
import os
import random
import struct
import sys
from decimal import Decimal as D, getcontext

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import hp  # noqa: E402

INF, NAN = math.inf, math.nan
SPECIAL = [0.0, 5e-324, 1e-310, 2.2250738585072014e-308, 1e-300, 1e-60, 2.0 ** -30, 0.25, 0.5, 1 - 2.0 ** -53, 1.0, 1 + 2.0 ** -52, 1.5, 2.0, 3.0, 4.0, 5.0, 7.0, 10.0,
           20.0, 33.5, 39.0, 170.0, 171.5, 172.0, 709.0, 709.782712893384, 709.8, 710.4, 710.5, 745.13321910194, 745.2, 1023.0, 1024.0, 1074.0, 1075.0, 2.0 ** 40,
           2.0 ** 40 + 0.5, 2.0 ** 52 - 0.5, 2.0 ** 53 + 2, float.fromhex("0x1.6ac5b262ca1ffp849"), 1.7976931348623157e308, INF, NAN]


def exp(x):
    """Beyond 3000 every result is infinite or zero for f64."""
    return hp.exp(max(min(x, D(3000)), D(-3000)))


def whole(x):
    return x == math.floor(x)


def gamma(x):
    if whole(x) and x <= 0:
        return math.copysign(INF, x) if x == 0 else NAN
    if x < -190:
        return -0.0 if math.floor(x) % 2 else 0.0
    return INF if x > 180 else hp.gamma(D(x))


def rem(x, y):
    if y == 0 or math.isinf(x):
        return NAN
    return x if math.isinf(y) else math.fmod(x, y)


def power(x, y):
    try:
        r = math.pow(x, y)
    except OverflowError:
        return -INF if x < 0 and y % 2 == 1 else INF
    except ValueError:
        return NAN if x != 0 else math.copysign(INF, x) if whole(y) and y % 2 == 1 else INF
    if r == 0 or math.isinf(r) or r != r or x in (0, 1) or y == 0 or math.isinf(y):
        return r
    v = hp.power(D(abs(x)), D(y))
    return -v if r < 0 else v


def tanh(x):
    return D(1) - 2 * exp(D(-2 * x)) if x > 30 else -tanh(-x) if x < -30 else hp.tanh(D(x))


def sigmoid(x):
    return 1 / (1 + exp(-D(x)))


def normal(x):
    return hp.erfc(-D(x) * D("0.5").sqrt()) / 2


# name: function of finite numbers, values at -inf and inf, interval of the random points
LIST = {
    "exp": (lambda x: exp(D(x)), 0.0, INF, -746, 710),
    "exp2": (lambda x: exp(D(x) * hp.ln2()), 0.0, INF, -1075, 1024),
    "exp_m1": (lambda x: hp.expm1(D(x)) if abs(x) < 2000 else exp(D(x)) - 1, -1.0, INF, -2, 2),
    "ln": (lambda x: hp.ln(D(x)) if x > 0 else -INF if x == 0 else NAN, NAN, INF, 0.5, 2),
    "log2": (lambda x: hp.ln(D(x)) / hp.ln2() if x > 0 else -INF if x == 0 else NAN, NAN, INF, 0.5, 2),
    "log10": (lambda x: hp.ln(D(x)) / hp.ln(D(10)) if x > 0 else -INF if x == 0 else NAN, NAN, INF, 0.5, 2),
    "ln_1p": (lambda x: hp.log1p(D(x)) if x > -1 else -INF if x == -1 else NAN, NAN, INF, -0.75, 1.5),
    "sin": (lambda x: hp.sin(D(x)), NAN, NAN, -10, 10),
    "cos": (lambda x: hp.cos(D(x)), NAN, NAN, -10, 10),
    "tan": (lambda x: hp.tan(D(x)), NAN, NAN, -10, 10),
    "asin": (lambda x: hp.asin(D(x)) if abs(x) <= 1 else NAN, NAN, NAN, -1, 1),
    "acos": (lambda x: hp.acos(D(x)) if abs(x) <= 1 else NAN, NAN, NAN, -1, 1),
    "atan": (lambda x: hp.atan(D(x)), -math.pi / 2, math.pi / 2, -4, 4),
    "sinh": (lambda x: hp.sinh(D(max(min(x, 2000), -2000))), -INF, INF, -3, 3),
    "cosh": (lambda x: hp.cosh(D(max(min(x, 2000), -2000))), INF, INF, -3, 3),
    "tanh": (tanh, -1.0, 1.0, -3, 3),
    "sigmoid": (sigmoid, 0.0, 1.0, -40, 40),
    "silu": (lambda x: D(x) * sigmoid(x), -0.0, INF, -40, 40),
    "softplus": (lambda x: D(max(x, 0.0)) + hp.log1p(exp(-abs(D(x)))), 0.0, INF, -40, 40),
    "cbrt": (lambda x: hp.cbrt(D(x)), -INF, INF, 1, 8),
    "erf": (lambda x: hp.erf(D(x)) if abs(x) < 27 else D(1).copy_sign(D(x)), -1.0, 1.0, -6, 6),
    "gelu": (lambda x: D(x) * normal(x) if -39 < x < 39 else D(max(x, 0.0)) if x > 0 else -0.0, -0.0, INF, -10, 10),
    "gamma": (gamma, NAN, INF, -10, 20),
    "rsqrt": (lambda x: 1 / D(x).sqrt() if x > 0 else math.copysign(INF, x) if x == 0 else NAN, NAN, 0.0, 1, 4),
}
PAIRS = {
    "pow": power,
    "atan2": None,
    "hypot": lambda x, y: hp.hypot(D(x), D(y)),
    "rem": rem,
}


def atan2(y, x):
    if y != y or x != x:
        return NAN
    if y == 0 or x == 0 or math.isinf(x) or math.isinf(y):
        k = {(True, False): 0, (True, True): 0}.get((y == 0, False)) if y == 0 else None
        neg = math.copysign(1, x) < 0
        if y == 0 or math.isinf(x) and not math.isinf(y):
            r = hp.pi() if neg else math.copysign(0.0, y)
        elif math.isinf(x) and math.isinf(y):
            r = hp.pi() * (3 if neg else 1) / 4
        else:
            r = hp.pi() / 2
        return r if isinstance(r, float) else r.copy_sign(D(math.copysign(1, y)))
    a = hp.atan(abs(D(y) / D(x)))
    return (hp.pi() - a if x < 0 else a).copy_sign(D(y))


def nearest(v):
    """(high, low) of a Decimal or a float"""
    if isinstance(v, float):
        return v, 0.0
    f = float(v)                                                # rounds to nearest, also into the subnormal numbers
    if math.isinf(f) or v == 0:
        return f, 0.0
    d = v - D(f)
    e = math.frexp(abs(f))[1] - 53
    if f != 0 and abs(f) == 2.0 ** (e + 52) and d != 0 and (d < 0) == (f > 0):
        e -= 1
    return f, float(d * D(2) ** -max(e, -1074))


def bits(rng, low=0, high=2046):
    return struct.unpack("<d", struct.pack("<Q", rng.getrandbits(1) << 63 | rng.randint(low, high) << 52 | rng.getrandbits(52)))[0]


def points(name, rng):
    f, _, _, low, high = LIST[name]
    for x in SPECIAL:
        yield x
        yield -x
    for _ in range(60):
        yield rng.uniform(low, high)
    for _ in range(30):
        yield bits(rng, 1023 - 60, 1023 + 12)
    for _ in range(15):
        yield bits(rng)
    if name in ("sin", "cos", "tan"):
        for _ in range(25):
            getcontext().prec = 400
            x = float(hp.pi() / 2 * D(rng.getrandbits(53) >> rng.randrange(52)) * D(2) ** rng.choice([0, 0, 0, rng.randrange(900)]))
            yield x
            yield math.nextafter(x, INF)


def pairs(name, rng):
    for _ in range(150):
        yield rng.choice(SPECIAL) * rng.choice([1, -1]), rng.choice(SPECIAL) * rng.choice([1, -1])
    for _ in range(100):
        x = bits(rng, 1, 2046)
        if name == "pow":
            x = abs(x) if rng.random() < 0.5 else rng.uniform(0.5, 2)
            yield x, rng.uniform(-1100, 1100) / math.log2(x)
        else:
            e = math.frexp(x)[1] + 1022
            yield x, bits(rng, max(0, e - rng.choice([2, 60])), min(2046, e + rng.choice([2, 60])))


def value(name, x, y):
    getcontext().prec = 45
    if name in PAIRS:
        if x != x or y != y:
            if name == "pow" and (x == 1 or y == 0):
                return 1.0
            if name == "hypot" and (math.isinf(x) or math.isinf(y)):
                return INF
            return NAN
        if name == "hypot" and (math.isinf(x) or math.isinf(y)):
            return INF
        return (atan2 if name == "atan2" else PAIRS[name])(x, y)
    f, a, b, _, _ = LIST[name]
    if x != x:
        return x
    if math.isinf(x):
        v = a if x < 0 else b
        return v if name != "atan" else (hp.pi() / 2).copy_sign(D(x))
    if x == 0 and name in ("exp_m1", "ln_1p", "sin", "tan", "asin", "atan", "sinh", "tanh", "silu", "cbrt", "erf", "gelu"):
        return x
    if name in ("sin", "cos", "tan") and abs(x) > 1e6:
        getcontext().prec = 45 + int(math.log10(abs(x)))
    return f(x)


def main():
    names = sys.argv[2:] or list(LIST) + list(PAIRS)
    with open(sys.argv[1], "w") as o:
        for name in names:
            rng = random.Random(name)
            for p in (((x, 0.0) for x in points(name, rng)) if name in LIST else pairs(name, rng)):
                high, low = nearest(value(name, *p))
                o.write("%s %s %s %s %s\n" % (name, p[0].hex(), p[1].hex() if name in PAIRS else "0", high.hex(), "%.6g" % low if low else "0"))


if __name__ == "__main__":
    main()
