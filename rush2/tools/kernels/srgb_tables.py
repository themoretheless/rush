#!/usr/bin/env python3
"""Writes runtime/arm64/kernels_srgb_tables.inc: what kernels_convert.S needs for sRGB.

  Lsrgb_to_linear   the linear value of each of the 256 codes, rounded to f32
  Lsrgb_limits      limits[c] = the smallest f32 whose nearest code is c or more; 257 entries,
                    the last one is infinity
  Lsrgb_guess       coefficients of a polynomial in sqrt(x) that says 255 * encode(x) with an
                    error below half a code; the limits then decide

The two tables come from exact decimal arithmetic, so they do not depend on a C library.
"""
import struct
from decimal import Decimal, getcontext

getcontext().prec = 60

JOIN = 0.0031308                       # below it the curve is a line of slope 12.92
DEGREE = 4
MARGIN = 0.45                          # largest error of the guess, in codes


def bits(x):
    return struct.unpack("<I", struct.pack("<f", x))[0]


def value(b):
    return struct.unpack("<f", struct.pack("<I", b))[0]


def nearest_f32(d):
    """Bits of the f32 nearest to a decimal that is not negative, ties to even."""
    near = bits(float(d))
    return min((max(near, 1) - 1, near, near + 1), key=lambda b: (abs(Decimal(value(b)) - d), b & 1))


def to_linear(code):
    """Exact linear value of a code that may be a fraction."""
    s = Decimal(code) / 255
    if s <= Decimal("0.04045"):
        return s / Decimal("12.92")
    return ((s + Decimal("0.055")) / Decimal("1.055")) ** Decimal("2.4")


def smallest_not_below(d):
    b = nearest_f32(d)
    while Decimal(value(b)) >= d:
        b -= 1
    while Decimal(value(b)) < d:
        b += 1
    return b


def limits():
    inner = [smallest_not_below(to_linear(Decimal(c) - Decimal("0.5"))) for c in range(1, 256)]
    return [0] + inner + [bits(float("inf"))]


def solve(rows, right):
    """Gauss with pivots, for the few unknowns of the exchange step."""
    n = len(rows)
    m = [list(r) + [b] for r, b in zip(rows, right)]
    for i in range(n):
        p = max(range(i, n), key=lambda r: abs(m[r][i]))
        m[i], m[p] = m[p], m[i]
        for r in range(n):
            if r != i:
                f = m[r][i] / m[i][i]
                m[r] = [a - f * b for a, b in zip(m[r], m[i])]
    return [m[i][n] / m[i][i] for i in range(n)]


def minimax(f, lo, hi, degree, points=4000):
    """Polynomial with the smallest largest error on a grid (exchange method)."""
    grid = [lo + (hi - lo) * i / points for i in range(points + 1)]
    values = [f(x) for x in grid]
    count = degree + 2
    chosen = [round(points * i / (count - 1)) for i in range(count)]
    for _ in range(50):
        rows = [[grid[i] ** d for d in range(degree + 1)] + [(-1) ** k] for k, i in enumerate(chosen)]
        *poly, level = solve(rows, [values[i] for i in chosen])
        errors = [values[i] - sum(c * x ** d for d, c in enumerate(poly)) for i, x in enumerate(grid)]
        peaks = []
        for i, e in enumerate(errors):
            if peaks and (errors[peaks[-1]] > 0) == (e > 0):
                if abs(e) > abs(errors[peaks[-1]]):
                    peaks[-1] = i
            else:
                peaks.append(i)
        while len(peaks) > count:
            peaks.pop(0 if abs(errors[peaks[0]]) < abs(errors[peaks[-1]]) else -1)
        if len(peaks) < count or peaks == chosen:
            break
        chosen = peaks
    return poly, max(map(abs, errors))


def guess():
    curve = lambda y: 255 * (1.055 * y ** (5 / 6) - 0.055)
    poly, error = minimax(curve, JOIN ** 0.5, 1.0, DEGREE)
    assert error < MARGIN, error
    # truncated afterwards: at most one code too low, never too high
    poly[0] += 0.5 - MARGIN
    return [bits(c) for c in [255 * 12.92, 0.5 - MARGIN, JOIN] + poly]


def emit(name, words):
    print(f"{name}:")
    for i in range(0, len(words), 8):
        print("    .long " + ", ".join(f"0x{w:08x}" for w in words[i:i + 8]))


print("// Made by tools/kernels/srgb_tables.py, not by hand")
print(".p2align 4")
emit("Lsrgb_guess", guess())
emit("Lsrgb_to_linear", [nearest_f32(to_linear(c)) for c in range(256)])
emit("Lsrgb_limits", limits())
