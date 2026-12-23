#!/usr/bin/env python3
"""Constants of runtime/arm64/kernels_checksum.S.

Checksums see the first bit of the data as the highest power of x, so all numbers stand
reversed: bit 31 of a word is x^0. The product of two reversed numbers of 64 bits is one place
short, which the constants for folding make up for by standing one place higher.
"""

POLYNOMIALS = {"crc32": 0x104C11DB7, "crc32c": 0x11EDC6F41}


def power(exponent, polynomial):
    """x^exponent modulo the polynomial; negative exponents as well."""
    value = 1
    for _ in range(abs(exponent)):
        if exponent > 0:
            value <<= 1
            if value >> 32:
                value ^= polynomial
        else:
            if value & 1:
                value ^= polynomial
            value >>= 1
    return value


def reverse(value):
    return int(f"{value:032b}"[::-1], 2)


for name, polynomial in POLYNOMIALS.items():
    print(f"Lfold_{name}:")
    for distance in (1536, 512, 384, 256, 128):
        low, high = (reverse(power(distance + d, polynomial)) << 1 for d in (32, -32))
        print(f"    .quad 0x{low:09x}, 0x{high:09x}    // {distance} bits")
    # crc32x(0, a * b) is a b x^33: x^-25 stands for a shift by one byte
    print(f"    .quad 0x{reverse(power(-25, polynomial)):08x}                 // one byte, for combining")
