#!/usr/bin/env python3
"""The packed formats of model files (std/tensor.rush) against exact arithmetic.

read    random blocks, some with extreme scales, are read element by element; the expected number is the formula of the format in fractions,
        rounded once. The layouts are written down here from their descriptions (docs of ggml and OCP MX), not from the Rush source
write   what quantize writes, byte by byte, for the formats with one obvious rule (f16 bf16 i8 q8_0 q4_0 mxfp4); for q4_k q5_k q6_k the
        error against the numbers, which has to stay below the one of the plain rule (scale from the range of each group)
"""
import math
import random
import struct
from fractions import Fraction as F
from common import Bad, bits, f16, hex_of, main, nearest, rush, same

SIZES = {"f16": (1, 2), "bf16": (1, 2), "i8": (1, 1), "q8_0": (32, 34), "q4_0": (32, 18), "mxfp4": (32, 17), "q4_k": (256, 144), "q5_k": (256, 176), "q6_k": (256, 210)}

KIND = {"i8": "I8", "f16": "F16", "bf16": "BF16", "q8_0": "Q8_0", "q6_k": "Q6_K", "q5_k": "Q5_K", "q4_k": "Q4_K", "q4_0": "Q4_0", "mxfp4": "MXFP4"}


def signed(x):
    return x - 256 if x > 127 else x


def halves(qs, n):
    """4 bits each: in groups of 2n numbers the first n are the low halves of n bytes, the next n the high ones"""
    out = []
    for i in range(0, len(qs), n):
        out += [x & 15 for x in qs[i:i + n]] + [x >> 4 for x in qs[i:i + n]]
    return out


def groups(s):
    """(scale, least) of the 8 groups out of 12 bytes"""
    out = [(s[g] & 63, s[g + 4] & 63) for g in range(4)]
    return out + [((s[g + 8] & 15) | (s[g] >> 6) << 4, (s[g + 8] >> 4) | (s[g + 4] >> 6) << 4) for g in range(4)]


def exact(kind, b):
    """The numbers of one block as fractions, None for NaN"""
    if kind == "f16":
        return [F(f16(b))]
    if kind == "bf16":
        return [F(struct.unpack("<f", b"\0\0" + b)[0])]
    if kind == "i8":
        return [F(signed(b[0]))]
    if kind == "q8_0":
        return [F(f16(b[:2])) * signed(q) for q in b[2:]]
    if kind == "q4_0":
        return [F(f16(b[:2])) * (q - 8) for q in halves(b[2:], 16)]
    if kind == "mxfp4":
        v = [F(0), F(1, 2), F(1), F(3, 2), F(2), F(3), F(4), F(6)]
        return [None if b[0] == 255 else F(2) ** (b[0] - 127) * (v[q & 7] if q < 8 else -v[q & 7]) for q in halves(b[1:], 16)]
    if kind in ("q4_k", "q5_k"):
        d, low, g = F(f16(b[:2])), F(f16(b[2:4])), groups(b[4:16])
        q = halves(b[16 if kind == "q4_k" else 48:], 32)
        if kind == "q5_k":
            q = [x | (b[16 + i % 32] >> (i // 32) & 1) << 4 for i, x in enumerate(q)]
        return [d * g[i // 32][0] * x - low * g[i // 32][1] for i, x in enumerate(q)]
    if kind == "q6_k":
        low, d = halves(b[:128], 64), F(f16(b[208:]))
        q = [x | (b[128 + i // 128 * 32 + i % 32] >> (i // 32 % 4 * 2) & 3) << 4 for i, x in enumerate(low)]
        return [d * signed(b[192 + i // 16]) * (x - 32) for i, x in enumerate(q)]


def half(r):
    """An f16 that is a number: usual scales, sometimes the smallest and greatest ones"""
    x = r.choice([r.uniform(-1, 1) * 10.0 ** r.randint(-6, 1), 0.0, 65504.0, 2.0 ** -24, -65504.0])
    return struct.pack("<e", x)


def block(kind, r):
    n = SIZES[kind][1]
    if kind in ("f16", "bf16"):
        return half(r) if kind == "f16" else struct.pack("<f", r.uniform(-2, 2) * 2.0 ** r.randint(-120, 120))[2:]
    if kind == "i8":
        return r.randbytes(1)
    if kind in ("q8_0", "q4_0"):
        return half(r) + r.randbytes(n - 2)
    if kind == "mxfp4":
        return bytes([r.choice([0, 1, 60, 127, 128, 200, 254, 255])]) + r.randbytes(16)
    if kind == "q6_k":
        return r.randbytes(208) + half(r)
    return half(r) + half(r) + r.randbytes(n - 4)


def read():
    r = random.Random(1)
    program, want = ["fn main() {"], []
    for kind, (n, size) in SIZES.items():
        k = {1: 40, 32: 9, 256: 2}[n]
        data = b"".join(block(kind, r) for _ in range(k))
        program.append('    let %s = weights.Weight(name: "x", kind: weights.Kind.%s, shape: [%d, %d], data: hex.decode("%s").unwrap()).view<%s, [_, _]>().unwrap().dequantize()' % ("t_" + kind, KIND[kind], 1, n * k, hex_of(data), kind))
        program.append('    print(%s.flatten().map(|x| if x.is_nan() { "nan" } else { f"{u32.from_bits(x):x}" }).join(" "))' % ("t_" + kind))
        # -0.0 as a product of a negative number and 0 is no matter of the formula: 0 has one text here
        row = []
        for i in range(k):
            for x in exact(kind, data[i * size:(i + 1) * size]):
                row.append("nan" if x is None else "%x" % bits(nearest(x)))
        want.append(" ".join(row))
    got = [" ".join("0" if x == "80000000" else x for x in l.split(" ")) for l in rush("\n".join(program + ["}"]))]
    same("read", got, want)
    return "%d numbers in %d formats" % (sum(l.count(" ") + 1 for l in want), len(want))


def packed(kind, xs):
    """The bytes of quantize after the rule in its documentation; xs are f32"""
    def f(x):
        return nearest(F(x)) if math.isfinite(x) and x else x                 # -0.0 stays
    far = max(xs, key=abs)
    if kind == "f16":
        return struct.pack("<e", nearest(F(xs[0]), 11, -24, 16))
    if kind == "bf16":
        return struct.pack("<f", nearest(F(xs[0]), 8, -133, 128))[2:]
    if kind == "i8":
        return bytes([max(-128, min(127, round(xs[0]))) & 255])
    if kind == "q8_0":
        d = f(abs(far) / 127)
        per = f(1 / d) if d else 0.0
        q = [math.copysign(math.floor(abs(f(x * per)) + 0.5), x) for x in xs]
        return struct.pack("<e", nearest(F(d), 11, -24, 16)) + bytes(int(max(-128, min(127, x))) & 255 for x in q)
    if kind == "q4_0":
        d = f(far / -8)
        per = f(1 / d) if d else 0.0
        q = [min(15, max(0, math.floor(f(f(x * per) + 8.5)))) for x in xs]
        return struct.pack("<e", nearest(F(d), 11, -24, 16) if d else d) + bytes(q[i] | q[i + 16] << 4 for i in range(16))
    v = [F(0), F(1, 2), F(1), F(3, 2), F(2), F(3), F(4), F(6)]
    top = (bits(abs(far)) >> 23 & 255) - 2
    best = None
    for e in (top, top + 1):
        e = max(0, min(254, e))
        one = F(2) ** (e - 127)
        q = [min(range(8), key=lambda i: (abs(abs(F(x)) / one - v[i]), i & 1)) for x in xs]
        error = sum((abs(F(x)) - one * v[i]) ** 2 for x, i in zip(xs, q))
        if best is None or error < best[0]:
            best = error, bytes([e]) + bytes((q[i] | (8 if xs[i] < 0 else 0)) | (q[i + 16] | (8 if xs[i + 16] < 0 else 0)) << 4 for i in range(16))
    return best[1]


def plain(kind, xs):
    """The squared error of the plain rule: the range of a group cut into equal steps, scales rounded to the bits that the format has"""
    n, levels = {"q4_k": (32, 15), "q5_k": (32, 31), "q6_k": (16, 63)}[kind]
    gs = [xs[i:i + n] for i in range(0, 256, n)]
    if kind == "q6_k":
        lines = [(max(map(abs, g)) / 31, 0.0) for g in gs]
        most, first = 127, -32
    else:
        lines = [((max(max(g), 0) - min(min(g), 0)) / levels, -min(min(g), 0)) for g in gs]
        most, first = 63, 0
    d, low = (max(l[k] for l in lines) / most for k in (0, 1))
    e = 0.0
    for g, (s, m) in zip(gs, lines):
        s, m = d * round(s / d), low * round(m / low) if low else 0.0
        e += sum((s * max(first, min(first + levels, round((x + m) / s))) - m - x) ** 2 for x in g)
    return e


def write():
    r = random.Random(2)
    program, want, open_ = ["fn main() {\n    mut w = weights.Weights()"], [], []
    for kind, (n, size) in SIZES.items():
        k = {1: 40, 32: 8, 256: 1}[n]
        xs = []
        for i in range(k):
            scale = 10.0 ** r.randint(-3, 1) if n > 1 else 10.0 ** r.randint(-6, 3)
            xs += [nearest(F(r.gauss(0, 1) * scale)) for _ in range(n)]
        if n == 32:
            xs[32:64] = [0.0] * 32                                 # nothing but zeros
        program.append('    let x_%s = weights.Weight(name: "x", kind: weights.Kind.F32, shape: [1, %d], data: hex.decode("%s").unwrap()).view<f32, [_, _]>().unwrap()' % (kind, len(xs), hex_of(struct.pack("<%df" % len(xs), *xs))))
        program.append('    w.add("%s", x_%s.quantize<%s>())\n    print(hex.encode(w.get("%s").unwrap().data))' % (kind, kind, kind, kind))
        if n < 256:
            want.append(hex_of(b"".join(packed(kind, xs[i:i + n]) for i in range(0, len(xs), n))))
        else:
            open_.append((kind, xs))
    got = rush("\n".join(program + ["}"]))
    same("write", got[:len(want)], want)
    said = []
    for l, (kind, xs) in zip(got[len(want):], open_):
        b, size = bytes.fromhex(l), SIZES[kind][1]
        for i in range(0, len(b) // size):
            ys = [float(y) for y in exact(kind, b[i * size:(i + 1) * size])]
            part = xs[i * 256:(i + 1) * 256]
            e, p = sum((x - y) ** 2 for x, y in zip(part, ys)), plain(kind, part)
            if e > p:
                raise Bad("%s: squared error %g, the plain rule has %g" % (kind, e, p))
        said.append("%s %.2f" % (kind, math.sqrt(e / p)))
    return "%d formats equal byte by byte, error against the plain rule: %s" % (len(want), ", ".join(said))


if __name__ == "__main__":
    main({"read": read, "write": write})
