#!/usr/bin/env python3
"""Writes runtime/arm64/kernels_math_f64_tables.inc: constants of kernels_math_f64.S.
Takes a few seconds."""
from minimax import D, LN2, PI, emit, emit_bits, fit, parts, powers, relative, report, sin, to_bits

SHIFT = D(3 * 2 ** 51)                  # adding it rounds to an integer
BIAS = 1023                             # of the exponent, so that a shift by 52 makes 2^n
POINTS = 160


def f64_fit(name, target, basis, lo, hi, weight):
    return report(name, fit(target, basis, lo, hi, weight, 64, POINTS))


print("// Made by tools/kernels/math_f64_tables.py, not by hand\n.p2align 4")

# exp(r) = 1 + r + r^2 (c2 + c3 r + ... + c11 r^9)
half = LN2 / 2 * D("1.0001")
c = f64_fit("exp", lambda r: r.exp() - 1 - r, powers(2, 10), -half, half, relative(lambda r: r.exp()))
hi, lo = parts(LN2, (53, 53))
emit("Lexp_f64", [1 / LN2, hi, lo, c[1], c[3], c[5], c[7], c[9]] + [SHIFT + BIAS] * 2
     + [v for k in (0, 2, 4, 6, 8) for v in [c[k]] * 2], 64,
     "1/ln2, ln2; c3, c5, c7, c9, c11; whole registers: shift, c2, c4, c6, c8, c10")

# log(1 + f) = 2 s + s^3 (c0 + c1 s^2 + ...) with s = f / (2 + f), 1 + f from sqrt(1/2) to sqrt(2)
root = D(2).sqrt()
largest = (root - 1) / (root + 1) * D("1.0001")
log = lambda s: ((1 + s) / (1 - s)).ln()
c = f64_fit("log", lambda s: log(s) - 2 * s, powers(3, 7, 2), D("0.002"), largest, relative(log))
emit("Llog_f64", [hi, lo, c[1], c[3], c[5], c[6]] + [v for k in (0, 2, 4) for v in [c[k]] * 2]
     + [to_bits(1 / root, 64)] * 2, 64, "ln2; c1, c3, c5, c6; whole registers: c0, c2, c4, bits of sqrt(1/2)")

# sin(r) = r + r^3 (c0 + c1 r^2 + ... + c5 r^10), |r| up to pi / 4
c = f64_fit("sin", lambda r: sin(r) - r, powers(3, 6, 2), D("0.005"), PI / 4 * D("1.0001"), relative(sin))
# the second part times a number below 2^20 is exact
emit("Lsin_f64", [2 / PI] + parts(PI / 2, (53, 33, 53)) + [c[1], c[3], c[5], 0] + [SHIFT] * 2
     + [v for k in (0, 2, 4) for v in [c[k]] * 2], 64,
     "2/pi, pi/2 in three parts; c1, c3, c5; whole registers: shift, c0, c2, c4")

# x = m 2^e: 192 bits from bit e + 62 on, times m, are x 2 / pi modulo 4
emit_bits("Ltwo_over_pi", 2, 64, 1280, "bits of 2 / pi behind 64 zeros")
emit("Lhalf_pi", parts(PI / 2, (53, 53)), 64)

# ---- the logarithm of pow --------------------------------------------------------------------------------
# m from START to 2 START falls into 128 pieces, equal in the bits of m. For each: q near 1 / m
# with 8 bits, so that r = m q - 1 is exact, and -ln q = first + second. The first part ends
# at bit -42, so that k ln2 + first is exact for all exponents k.
START = 0x3fe6955500000000
PIECES = 128


def value_of(bits):
    exponent, mantissa = bits >> 52, bits & (1 << 52) - 1
    return D(2 ** 52 + mantissa) * D(2) ** (exponent - 1075)


rows, widest = [], D(0)
for i in range(PIECES):
    ends = [value_of(START + (i + k << 45)) for k in (0, 1)]
    unit = 128 if ends[1] < 1 else 256
    middle = int(unit * 2 / (ends[0] + ends[1]))
    reach = lambda j: max(abs(e * j / unit - 1) for e in ends)
    j = min((middle - 1, middle, middle + 1), key=reach)
    if ends[0] < 1 < ends[1]:
        j = unit                        # the logarithm goes through 0 and must stay exact
    widest = max(widest, reach(j))
    q = D(j) / unit
    first = (-q.ln() * 2 ** 42).to_integral_value() / 2 ** 42
    rows += [q, first, -q.ln() - first, 0]
assert widest < D(1) / 128
print(f"// pow: |r| up to 1 / {float(1 / widest):.1f}")

c = f64_fit("log(1 + r) of pow", lambda r: (1 + r).ln() - r + r * r / 2, powers(3, 6), -widest, widest, relative(lambda r: r))
ln2_first = D(int(LN2 * 2 ** 42)) / 2 ** 42
# the code has r^2 / -2 instead of r^2, in the factor r^3 too
c = [c[0] * -2, c[1] * -2, c[2] * 4, c[3] * 4, c[4] * -8, c[5] * -8]
emit("Lpow_f64", [ln2_first, LN2 - ln2_first, c[1], c[3], c[5], D("-0.5")] + [v for k in (0, 2, 4) for v in [c[k]] * 2]
     + [START] * 2 + [0xfff << 52] * 2 + [D(-1)] * 2, 64,
     "ln2; c1, c3, c5, -1/2; whole registers: c0, c2, c4, first bits, mask of the exponent, -1")
emit("Lpow_log_f64", rows, 64, "1 / m, its negative logarithm in two parts, 0")
