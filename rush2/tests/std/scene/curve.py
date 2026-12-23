#!/usr/bin/env python3
"""The curve of sRGB with 60 digits, from the definition in IEC 61966-2-1 and nothing else. Prints a line for each code c:
the light of c as bits of the nearest f32, and the bits of the smallest f32 whose nearest code is above c. curve.rush prints
the same lines from std/color.rush."""
import struct
from decimal import Decimal, getcontext
from fractions import Fraction

getcontext().prec = 60


def light(code):
    u = Decimal(code.numerator) / Decimal(code.denominator) / 255
    if u <= Decimal("0.04045"):
        return u / Decimal("12.92")
    return ((u + Decimal("0.055")) / Decimal("1.055")) ** Decimal("2.4")


def number(b):
    return Fraction(struct.unpack("<f", struct.pack("<I", b))[0])


def bits(x):
    """(the nearest f32, the smallest f32 that is not below x), found by halving"""
    lo, hi = 0, 0x3F800000
    x = Fraction(x)
    while hi - lo > 1:
        m = (lo + hi) // 2
        lo, hi = (m, hi) if number(m) <= x else (lo, m)
    if number(lo) == x:
        return lo, lo
    a, b = x - number(lo), number(hi) - x
    return (lo if a < b or a == b and lo % 2 == 0 else hi), hi


for c in range(256):
    near = bits(light(Fraction(c)))[0]
    step = bits(light(Fraction(2 * c + 1, 2)))[1] if c < 255 else 0x7F800000
    print(near, step)
