"""Small lockstep model for the six emitted PTX programs, independent of the emitter.
Run from rush2 after tc-emit. Models data movement and mathematical collectives,
not instruction timing, denormals, or NVIDIA's approximate rounding.
"""

import math
import operator
import re
import struct
import sys
from pathlib import Path

if not __debug__:
    raise RuntimeError("run with assertions enabled")
ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else "build/tc")
LANES = range(32)
OPS = {
    "add": operator.add,
    "sub": operator.sub,
    "mul": operator.mul,
    "div": operator.truediv,
    "shl": operator.lshift,
    "shr": operator.rshift,
    "and": operator.and_,
    "or": operator.or_,
    "xor": operator.xor,
    "max": max,
    "not": operator.not_,
    "selp": lambda a, b, p: a if p else b,
    "mad": lambda a, b, c: a * b + c,
    "fma": lambda a, b, c: a * b + c,
    "ex2": lambda x: 2.0**x,
    "lg2": math.log2,
    "mov": lambda x: x,
    "cvta": lambda x: x,
}
SIZE = {"f16": 2, "bf16": 2, "tf32": 4, "fp8": 1}


def fp32(x):
    return struct.unpack("<f", struct.pack("<I", x))[0]


def decode(x, fmt):
    if fmt == "f16":
        return struct.unpack("<e", x.to_bytes(2, "little"))[0]
    if fmt == "bf16":
        return fp32(x << 16)
    if fmt == "tf32":
        return fp32(x)
    exp = (x >> 3) & 15
    return (
        (-1 if x & 128 else 1)
        * ((x & 7) + (8 if exp else 0))
        * 2.0 ** (max(1, exp) - 10)
    )


def inputs(n, salt, fmt):
    # Exactly representable, nonuniform signed data. Distinct rows and columns.
    data = [((i * i * 3 + i * salt + i // 7 + salt) % 17 - 8) / 8 for i in range(n)]
    if fmt == "fp8":
        enc = {decode(i, fmt): i for i in range(256)}
        bits = [enc[x] for x in data]
    elif fmt == "f16":
        bits = [int.from_bytes(struct.pack("<e", x), "little") for x in data]
    else:
        bits = [
            int.from_bytes(struct.pack("<f", x), "little")
            >> (16 if fmt == "bf16" else 0)
            for x in data
        ]
    return data, bits


class Grid:
    def __init__(self, kernel, fmt, **params):
        self.fmt = fmt
        self.params = {"p_" + k: v for k, v in params.items()}
        self.code, self.labels, self.read, self.want, self.got = [], {}, {}, {}, {}
        self.tiles = {}
        for line in (ROOT / (kernel + ".ptx")).read_text().splitlines():
            line = line.strip()
            if line.startswith(".shared"):
                name, size = re.search(r"(\w+)\[(\d+)\]", line).groups()
                self.tiles[name] = (len(self.tiles) + 1) * 4096, int(size)
            if line.endswith(":"):
                self.labels[line[:-1]] = len(self.code)
            if not line.endswith(";") or line.startswith("."):
                continue
            pred = None
            if line.startswith("@"):
                pred, line = line[1:].split(None, 1)
            parts = re.split(r"[ ,{}\[\];]+", line.strip(";"))
            self.code.append((pred, parts[0], [x for x in parts[1:] if x]))

    def source(self, name, n, salt):
        data, bits = inputs(n, salt, self.fmt)
        self.put(name, bits)
        return data

    def put(self, name, bits):
        addr = self.params["p_" + name] = (len(self.params) + 1) << 40
        size = SIZE[self.fmt]
        self.read.update({addr + i * size: (size, x) for i, x in enumerate(bits)})

    def output(self, name, values):
        addr = self.params["p_" + name] = (len(self.params) + 1) << 40
        self.want.update({addr + i * 4: x for i, x in enumerate(values)})

    def check(self, nx, ny, nz=1):
        for z in range(nz):
            for y in range(ny):
                for x in range(nx):
                    self.warp(x, y, z)
        assert self.got.keys() == self.want.keys(), "missing stores"
        errors = [abs(v - self.got[a]) for a, v in self.want.items()]
        assert all(e < 2e-5 for e in errors), max(errors)
        return max(errors)

    def warp(self, x, y, z):
        regs = [
            {
                "%tid.x": i,
                "%ctaid.x": x,
                "%ctaid.y": y,
                "%ctaid.z": z,
                **{k: v[0] for k, v in self.tiles.items()},
            }
            for i in LANES
        ]
        shared, written = {}, set()

        def value(i, arg):
            if arg.startswith("0f"):
                return fp32(int(arg.removeprefix("0f"), 16))
            if arg[0].isdigit():
                return int(arg, 0)
            a, _, off = arg.partition("+")
            return regs[i][a] + int(off or 0)

        def store(a, v, n):
            base = a // 4096 * 4096
            assert any(b == base and a + n <= b + s for b, s in self.tiles.values()), a
            assert a % n == 0 and a not in written, ("shared collision", a)
            written.add(a)
            if n == 4 and isinstance(v, float):
                shared[a] = v
            else:
                for j in range(n):
                    shared[a + j] = (v >> (8 * j)) & 255

        def word(a):
            assert a % 4 == 0
            return sum(shared[a + j] << (8 * j) for j in range(4))

        pc = 0
        for _ in range(100000):
            pred, op, args = self.code[pc]
            pc += 1
            active = (
                LANES
                if not pred
                else [
                    i
                    for i in LANES
                    if bool(regs[i][pred.lstrip("!")]) != pred.startswith("!")
                ]
            )
            if not active:
                continue
            tag = op.split(".")[0]
            if tag in ("bra", "ret", "bar", "wmma", "mma", "ldmatrix", "shfl"):
                assert len(active) == 32, ("divergence", op)
            if tag == "ret":
                return
            if tag == "bra":
                pc = self.labels[args[0]]
                continue
            if tag == "bar":
                written.clear()
                continue
            dst, *src = args
            if tag == "ldmatrix":
                for j, d in enumerate(args[:-1]):
                    for i in LANES:
                        a = value(j * 8 + i // 4, args[-1])
                        assert a % 16 == 0
                        regs[i][d] = word(a + i % 4 * 4)
                continue
            if tag == "mma":
                # Decode the per-lane A/B registers using PTX's m16n8k{8,16,32} layout.
                width = int(re.search(r"m16n8k(\d+)", op)[1])
                count = 4 // SIZE[self.fmt]
                assert width == 8 * count

                def element(reg, row, k, count=count):
                    lane = row % 8 * 4 + (k // count) % 4
                    bits = regs[lane][reg] >> (k % count * 32 // count)
                    return decode(bits & ((1 << (32 // count)) - 1), self.fmt)

                for i in LANES:
                    for j in range(4):
                        row, col = i // 4 + j // 2 * 8, i % 4 * 2 + j % 2
                        total = regs[i][args[10 + j]]
                        for k in range(width):
                            part = k // (width // 2)
                            total += element(
                                args[4 + 2 * part + row // 8], row, k
                            ) * element(args[8 + part], col, k)
                        regs[i][args[j]] = total
                continue
            if tag == "wmma":
                # WMMA register ordering is opaque. Model fragments as 16x16 matrices.
                if op.startswith("wmma.load"):
                    base, stride = [value(0, s) for s in args[-2:]]
                    assert all(value(i, args[-2]) == base for i in LANES)

                    def half(a):
                        return decode(shared[a] + 256 * shared[a + 1], "f16")

                    tile = [
                        [half(base + 2 * (r * stride + c)) for c in range(16)]
                        for r in range(16)
                    ]
                    if ".a." in op:
                        wa = tile
                    else:
                        wb = tile
                elif op.startswith("wmma.mma"):
                    for i in LANES:
                        for j in range(8):
                            r, c = divmod(i * 8 + j, 16)
                            regs[i][args[j]] = regs[i][args[24 + j]] + sum(
                                a * b for a, b in zip(wa[r], wb[c])
                            )
                else:
                    assert op.startswith("wmma.store")
                    for i in LANES:
                        for j in range(8):
                            r, c = divmod(i * 8 + j, 16)
                            store(
                                value(i, dst) + 4 * (r * value(i, args[-1]) + c),
                                float(regs[i][args[j + 1]]),
                                4,
                            )
                continue
            if tag == "shfl":
                assert src[1:] == ["1", "31", "0xffffffff"]
                copy = [regs[i ^ 1][src[0]] for i in LANES]
                for i in LANES:
                    regs[i][dst] = copy[i]
                continue
            for i in active:
                if tag == "st":
                    a = value(i, dst)
                    if ".global." in op:
                        assert a in self.want and a not in self.got, (
                            "invalid output",
                            a,
                        )
                        self.got[a] = value(i, src[0])
                    else:
                        n = int(op[-2:]) // 8 if not op.endswith("u8") else 1
                        for j, s in enumerate(src):
                            store(a + n * j, value(i, s), n)
                    continue
                if op.startswith("ld.param"):
                    v = self.params[src[0]]
                else:
                    vals = [value(i, s) for s in src]
                    if op.startswith("ld.global"):
                        size, v = self.read[vals[0]]
                        assert size * 8 == int(op.split(".")[-1][1:])
                    elif op == "ld.shared.f32":
                        v = shared[vals[0]]
                    elif tag == "setp":
                        v = getattr(operator, op.split(".")[1])(*vals)
                    elif op == "cvt.f32.f16":
                        v = decode(vals[0], "f16")
                    elif op == "cvt.rna.tf32.f32":
                        v = (vals[0] + 4096) & 0xFFFFE000
                    elif op == "cvt.u64.u32":
                        v = vals[0]
                    else:
                        v = OPS[tag](*vals)
                if op.endswith(".f32") and not op.startswith(("cvt.rna", "ld.global")):
                    v = struct.unpack("<f", struct.pack("<f", v))[0]
                regs[i][dst] = v
        raise AssertionError("nonterminating warp")


def gemm(kernel, m, n, k):
    g = Grid(kernel, kernel.split("_")[-1], M=m, N=n, K=k)
    a = g.source("A", m * k, 3)
    b = g.source("B", k * n, 5)
    g.output(
        "C",
        [
            sum(a[i * k + r] * b[r * n + j] for r in range(k))
            for i in range(m)
            for j in range(n)
        ],
    )
    w = 16 if kernel.startswith("wmma") else 8
    return g.check((n + w - 1) // w, (m + 15) // 16)


def tf32_boundaries():
    # In [1, 2) a TF32 step is 2^-10, an f32 step 2^-23. Test a tie
    # with either parity of the low retained bit on each side of zero.
    # RNA chooses the larger magnitude at a tie. No bit mask in this oracle.
    raw, rounded = [1.0], [1.0]
    for sign in (1, -1):
        for low in (1.0, 1.0 + 2**-10):
            middle = low + 2**-11
            for delta in (-1, 0, 1):
                raw.append(sign * (middle + delta * 2**-23))
                rounded.append(sign * (low if delta < 0 else low + 2**-10))
    bits = [int.from_bytes(struct.pack("<f", x), "little") for x in raw]
    n = len(raw)
    for bypass in (False, True):
        # A single product, with a unit row and column to inspect A and B
        # separately. The control replaces only the conversions by raw moves.
        grid = Grid("mma_tf32", "tf32", M=n, N=n, K=1)
        grid.put("A", bits)
        grid.put("B", bits)
        if bypass:
            grid.code = [
                (pred, "mov.b32" if op == "cvt.rna.tf32.f32" else op, args)
                for pred, op, args in grid.code
            ]
        ref = raw if bypass else rounded
        grid.output("C", [a * b for a in ref for b in ref])
        error = grid.check((n + 7) // 8, (n + 15) // 16)
        base = grid.params["p_C"]
        for stride in (1, n):
            values = [grid.got[base + 4 * i * stride] for i in range(n)]
            assert values == ref
            if bypass:
                assert all(abs(x - y) > 2e-5 for x, y in zip(values[1:], rounded[1:]))
        print("mma_tf32", "bypass control" if bypass else "RNA ties", "max error", error)


def attention(t, h, d, causal):
    scale = 1 / math.sqrt(d)
    g = Grid("flash_attn_f16", "f16", T=t, H=h, D=d, scale=scale, causal=int(causal))
    q, k, v = [g.source(name, t * h * d, s) for name, s in zip("QKV", (3, 7, 11))]
    out, lse = [], []
    for i in range(t):
        for head in range(h):
            base = (i * h + head) * d
            keys = [(j * h + head) * d for j in range(i + 1 if causal else t)]
            scores = [
                sum(q[base + r] * k[b + r] for r in range(d)) * scale for b in keys
            ]
            weights = [math.exp(s - max(scores)) for s in scores]
            out.extend(
                sum(w * v[b + r] for w, b in zip(weights, keys)) / sum(weights)
                for r in range(d)
            )
            lse.append(max(scores) + math.log(sum(weights)))
    g.output("O", out)
    g.output("LSE", lse)
    return g.check((d + 1) // 2, (t + 15) // 16, h)


for name in ("mma_f16", "mma_bf16", "mma_fp8", "mma_tf32", "wmma_f16"):
    errors = [
        gemm(name, *shape)
        for shape in [(1, 1, 1), (16, 16, 32), (17, 19, 65), (3, 7, 0)]
    ]
    print(name, "max error", max(errors), flush=True)
tf32_boundaries()
for causal in (False, True):
    errors = [
        attention(*shape, causal) for shape in [(1, 1, 1), (17, 2, 3), (3, 1, 17)]
    ]
    print(
        "attention + LSE",
        "causal" if causal else "full",
        "max error",
        max(errors),
        flush=True,
    )
