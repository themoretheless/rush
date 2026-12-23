#!/usr/bin/env python3
"""Writes runtime/arm64/kernels_math_f32_tables.inc: constants of kernels_math_f32.S.
Takes about twenty seconds."""
from functools import lru_cache
from minimax import (D, LN2, PI, emit, emit_bits, erf_over_x, erfcx, fit, parts, pieces, powers, relative,
                     report, sin)

SHIFT = D(3 * 2 ** 22)                  # adding it rounds to an integer
BIAS = 127                              # of the exponent, so that a shift by 23 makes 2^n


print("// Made by tools/kernels/math_f32_tables.py, not by hand\n.p2align 4")

# exp(r) = 1 + r + r^2 (c2 + c3 r + c4 r^2 + c5 r^3 + c6 r^4)
half = LN2 / 2 * D("1.0001")
c = report("exp", fit(lambda r: r.exp() - 1 - r, powers(2, 5), -half, half, relative(lambda r: r.exp()), 32))
hi, lo = parts(LN2, (24, 24))
emit("Lexp_f32", [1 / LN2, hi, lo, 0, c[1], c[3], c[4], 0] + [SHIFT + BIAS] * 4 + [c[0]] * 4 + [c[2]] * 4, 32,
     "1/ln2, ln2; c3, c5, c6; then whole registers: shift, c2, c4")

# log(1 + r) = r + r^2 (c2 + c3 r + ... + c10 r^8), 1 + r from 2/3 to 4/3
third = D(1) / 3
c = report("log", fit(lambda r: (1 + r).ln() - r, powers(2, 9), -third, third, relative(lambda r: (1 + r).ln()), 32))
hi, lo = parts(LN2, (24, 24))
emit("Llog_f32", [hi, lo, c[1], c[3], c[5], c[7], c[8], 0] + [c[0]] * 4 + [c[2]] * 4 + [c[4]] * 4 + [c[6]] * 4, 32,
     "ln2; c3, c5, c7, c9, c10; whole registers: c2, c4, c6, c8")

# sin(r) = r + r^3 (c0 + c1 r^2 + c2 r^4 + c3 r^6), |r| up to pi / 2
c = report("sin", fit(lambda r: sin(r) - r, powers(3, 4, 2), D("0.001"), PI / 2 * D("1.0001"), relative(sin), 32))
p = parts(PI, (24, 24, 24))
emit("Lsin_f32", [1 / PI] + p + [SHIFT] * 4 + [c[0]] * 4 + [c[1]] * 4 + [c[2]] * 4 + [c[3]] * 4, 32,
     "1/pi, pi in three parts; whole registers: shift, four coefficients")

emit_bits("Linverse_pi", 1, 8, 280, "bits of 1 / pi behind eight zeros")
emit("Lpi_scaled", [PI / 2 ** 63], 64, "for fractions of 63 bits")


# ---- eight pieces -------------------------------------------------------------------------------------
# Rows of eight numbers: the origins of the pieces, then one row for every power
def emit_pieces(name, f, edges, count, split):
    found = pieces(f, edges, count, split)
    worst = max(error for _, _, error in found)
    print(f"// {name}: largest relative error of the polynomials 2^{float(worst.ln() / LN2):.1f}")
    emit(f"L{name}_f32", [origin for origin, _, _ in found], 32)
    for k in range(count):
        emit(f"// power {k}\nL{name}_f32_{k}", [c[k] for _, c, _ in found], 32)


@lru_cache(None)
def erf(a):
    return a * erf_over_x(a)


@lru_cache(None)
def tanh(a):
    e = (2 * a).exp()
    return (e - 1) / (e + 1)


# 2 a exp(a^2 / 2) times the upper tail of the normal distribution
@lru_cache(None)
def gelu_tail(a):
    return a * erfcx(a / D(2).sqrt())


# Pieces that begin where 1 + scale * a is 1, 1.5, 2, 3, 4, 6, 8, 12, 16
def by_top_bits(scale):
    return [(D(v) - 1) / D(scale) for v in (1, "1.5", 2, 3, 4, 6, 8, 12, 16)]


emit_pieces("erf", erf, [D(i) / 2 for i in range(9)], 8, 1)
emit_pieces("tanh", tanh, by_top_bits("1.6"), 8, 0)
emit_pieces("gelu", gelu_tail, by_top_bits(1), 8, 1)
