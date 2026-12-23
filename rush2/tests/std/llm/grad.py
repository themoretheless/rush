#!/usr/bin/env python3
"""Derivatives of std/nn.rush: nn.value_and_grad of L(x) = sum(w * f(x)) for every kernel and operator, compared with central
differences of the same functions written here in f64 (step 1e-6). The value of L is compared too. Expected numbers: this file only."""
import math
import random
import struct

from common import Bad, main, rush


def f32(x):
    return struct.unpack("<f", struct.pack("<f", x))[0]


def numbers(rng, n, lo=-1.5, hi=1.5):
    return [f32(rng.uniform(lo, hi)) for _ in range(n)]


def lit(xs):
    return "[" + ", ".join(repr(x) for x in xs) + "]"


# ---- the kernels in f64, on flat lists
def rows(x, d):
    return [x[i:i + d] for i in range(0, len(x), d)]


def softmax(x, d):
    out = []
    for r in rows(x, d):
        m = max(r)
        e = [math.exp(v - m) for v in r]
        s = sum(e)
        out += [v / s for v in e]
    return out


def log_softmax(x, d):
    out = []
    for r in rows(x, d):
        m = max(r)
        l = m + math.log(sum(math.exp(v - m) for v in r))
        out += [v - l for v in r]
    return out


def rms_norm(x, d, eps):
    out = []
    for r in rows(x, d):
        s = 1 / math.sqrt(sum(v * v for v in r) / d + eps)
        out += [v * s for v in r]
    return out


def layer_norm(x, d, eps):
    out = []
    for r in rows(x, d):
        m = sum(r) / d
        s = 1 / math.sqrt(sum((v - m) ** 2 for v in r) / d + eps)
        out += [(v - m) * s for v in r]
    return out


def matmul(a, b, n, k, m):
    return [sum(a[i * k + l] * b[l * m + j] for l in range(k)) for i in range(n) for j in range(m)]


def rope(x, t, h, d, offset, base):
    out, half = list(x), d // 2
    for p in range(t):
        for a in range(h):
            o = (p * h + a) * d
            for i in range(half):
                ang = (offset + p) * base ** (-2 * i / d)
                c, s = math.cos(ang), math.sin(ang)
                x1, x2 = x[o + i], x[o + i + half]
                out[o + i], out[o + i + half] = x1 * c - x2 * s, x1 * s + x2 * c
    return out


def attention(q, k, v, t, h, d, causal):
    out = [0.0] * (t * h * d)
    for a in range(h):
        for i in range(t):
            sc = []
            for j in range(t):
                if causal and j > i:
                    sc.append(-math.inf)
                else:
                    sc.append(sum(q[(i * h + a) * d + c] * k[(j * h + a) * d + c] for c in range(d)) / math.sqrt(d))
            m = max(sc)
            e = [math.exp(s - m) for s in sc]
            z = sum(e)
            for c in range(d):
                out[(i * h + a) * d + c] = sum(e[j] / z * v[(j * h + a) * d + c] for j in range(t))
    return out


def cross_entropy(x, v, targets):
    rs = rows(x, v)
    total = 0.0
    for r, tg in zip(rs, targets):
        m = max(r)
        total += m + math.log(sum(math.exp(u - m) for u in r)) - r[tg]
    return total / len(rs)


def gelu(x):
    return 0.5 * x * (1 + math.erf(x / math.sqrt(2)))


UNARY = {"exp": math.exp, "ln": math.log, "sqrt": math.sqrt, "rsqrt": lambda x: 1 / math.sqrt(x), "tanh": math.tanh,
         "sigmoid": lambda x: 1 / (1 + math.exp(-x)), "silu": lambda x: x / (1 + math.exp(-x)), "gelu": gelu,
         "relu": lambda x: max(x, 0.0), "softplus": lambda x: math.log1p(math.exp(x)), "sin": math.sin, "cos": math.cos, "abs": abs}


def cases():
    """(name, Rush tensors of the parameters, Rush expression of L with p[0], p[1]…, f64 L of a list of flat lists, inputs)"""
    rng = random.Random(7)
    out = []

    def tensor(xs, shape):
        return "Tensor<f32, [%s]>.from(%s, %s)" % (", ".join("_" for _ in shape), lit(xs), list(shape))

    def case(name, shapes, rush_f, py_f, positive=False, w_shape=None):
        xs = [numbers(rng, math.prod(s), 0.2 if positive else -1.5, 2.0 if positive else 1.5) for s in shapes]
        out.append((name, [tensor(x, s) for x, s in zip(xs, shapes)], rush_f, py_f, xs))

    def weighted(name, shapes, rush_f, py_f, out_len, positive=False):
        w = numbers(rng, out_len)
        ws = "Tensor<f32, [_]>.from(%s, [%d])" % (lit(w), out_len)
        case(name, shapes, "(%s.reshape([%d]) * %s).sum()" % (rush_f, out_len, ws),
             lambda ps, f=py_f, w=w: sum(a * b for a, b in zip(f(ps), w)), positive)

    for f in UNARY:
        pos = f in ("ln", "sqrt", "rsqrt")
        weighted(f, [[2, 3]], "p[0].%s()" % f, lambda ps, g=UNARY[f]: [g(x) for x in ps[0]], 6, pos)
    weighted("plus", [[2, 3], [2, 3]], "(p[0] + p[1])", lambda ps: [a + b for a, b in zip(*ps)], 6)
    weighted("minus", [[2, 3], [2, 3]], "(p[0] - p[1])", lambda ps: [a - b for a, b in zip(*ps)], 6)
    weighted("times", [[2, 3], [2, 3]], "(p[0] * p[1])", lambda ps: [a * b for a, b in zip(*ps)], 6)
    weighted("divide", [[2, 3], [2, 3]], "(p[0] / (p[1] * p[1] + 1.0))", lambda ps: [a / (b * b + 1) for a, b in zip(*ps)], 6)
    weighted("numbers", [[2, 3]], "(2.5 - p[0] * 3.0 + 1.5 / (p[0] * p[0] + 1.0) - p[0] / 4.0)",
             lambda ps: [2.5 - x * 3 + 1.5 / (x * x + 1) - x / 4 for x in ps[0]], 6)
    weighted("negate", [[2, 3]], "(-p[0])", lambda ps: [-x for x in ps[0]], 6)
    case("mean", [[2, 3]], "p[0].mean() * 3.0", lambda ps: sum(ps[0]) / 6 * 3)
    weighted("matmul", [[2, 3], [3, 4]], "p[0].matmul(p[1])", lambda ps: matmul(ps[0], ps[1], 2, 3, 4), 8)
    weighted("transpose", [[2, 3]], "p[0].transpose()", lambda ps: [ps[0][i * 3 + j] for j in range(3) for i in range(2)], 6)
    ids = [2, 0, 2, 1]
    weighted("embedding", [[3, 2]], "nn.embedding(p[0], %s)" % ids, lambda ps: [ps[0][i * 2 + j] for i in ids for j in range(2)], 8)
    weighted("rms_norm", [[2, 4]], "nn.rms_norm(p[0])", lambda ps: rms_norm(ps[0], 4, 1e-6), 8)
    weighted("layer_norm", [[2, 4]], "nn.layer_norm(p[0])", lambda ps: layer_norm(ps[0], 4, 1e-5), 8)
    weighted("softmax", [[2, 4]], "nn.softmax(p[0])", lambda ps: softmax(ps[0], 4), 8)
    weighted("log_softmax", [[2, 4]], "nn.log_softmax(p[0])", lambda ps: log_softmax(ps[0], 4), 8)
    weighted("rope", [[3, 2, 4]], "nn.rope(p[0], offset: 5, base: 100)", lambda ps: rope(ps[0], 3, 2, 4, 5, 100.0), 24)
    weighted("attention", [[3, 2, 4]] * 3, "nn.attention(p[0], p[1], p[2])", lambda ps: attention(*ps, 3, 2, 4, True), 24)
    weighted("attention_all", [[3, 2, 4]] * 3, "nn.attention(p[0], p[1], p[2], causal: false)", lambda ps: attention(*ps, 3, 2, 4, False), 24)
    for stride, pad in ((1, 0), (2, 1)):
        n = (4 + 2 * pad - 2) // stride + 1, (3 + 2 * pad - 3) // stride + 1
        out.append(conv_case(rng, tensor, stride, pad, n))
    tg = [1, 3, 0]
    case("cross_entropy", [[3, 4]], "nn.cross_entropy(p[0], %s)" % tg, lambda ps: cross_entropy(ps[0], 4, tg))
    case("chain", [[4, 3], [3, 3]], "nn.cross_entropy(nn.rms_norm(nn.embedding(p[0], [1, 3])).matmul(p[1]).silu(), [2, 0])",
         lambda ps: cross_entropy([UNARY["silu"](v) for v in matmul([x for i in (1, 3) for x in rms_norm(ps[0][i * 3:i * 3 + 3], 3, 1e-6)], ps[1], 2, 3, 3)], 3, [2, 0]))
    return out


def conv2d(x, k, stride, pad, n):
    """x: 4 x 3 places with 2 numbers, k: 2 x 3 places, 2 numbers, 2 filters."""
    y = []
    for i in range(n[0]):
        for j in range(n[1]):
            for o in range(2):
                s = 0.0
                for u in range(2):
                    for v in range(3):
                        r, q = i * stride + u - pad, j * stride + v - pad
                        if 0 <= r < 4 and 0 <= q < 3:
                            s += sum(x[(r * 3 + q) * 2 + m] * k[((u * 3 + v) * 2 + m) * 2 + o] for m in range(2))
                y.append(s)
    return y


def conv_case(rng, tensor, stride, pad, n):
    xs = [numbers(rng, 24), numbers(rng, 24)]
    w = numbers(rng, n[0] * n[1] * 2)
    return ("conv2d_%d_%d" % (stride, pad), [tensor(xs[0], [4, 3, 2]), tensor(xs[1], [4, 3, 2])],
            "(nn.conv2d(p[0], p[1].reshape([2, 3, 2, 2]), stride: %d, pad: %d).reshape([%d]) * Tensor<f32, [_]>.from(%s, [%d])).sum()" % (stride, pad, len(w), lit(w), len(w)),
            lambda ps: sum(a * b for a, b in zip(conv2d(ps[0], ps[1], stride, pad, n), w)), xs)


def derivatives(f, xs, step=1e-6):
    out = []
    for k, x in enumerate(xs):
        d = []
        for i in range(len(x)):
            up = [list(y) for y in xs]
            down = [list(y) for y in xs]
            up[k][i] += step
            down[k][i] -= step
            d.append((f(up) - f(down)) / (2 * step))
        out.append(d)
    return out


def grads():
    cs = cases()
    text = "fn main() {\n"
    for name, ts, rf, _, _ in cs:
        rank = ts[0].split("[", 1)[1].split("]", 1)[0].count("_")
        text += "    let (v, g) = nn.value_and_grad(|p| %s, List<Tensor<f32, [%s]>>.from([%s]))\n" % (rf, ", ".join(["_"] * rank), ", ".join(ts))
        text += '    print(f"%s {v}")\n    for t in g { print(t.flatten()) }\n' % name
    text += "}\n"
    lines = rush(text, "grad")
    worst, at = 0.0, 0
    for name, ts, _, pf, xs in cs:
        head = lines[at].split()
        if head[0] != name:
            raise Bad("%s: the output says %r" % (name, lines[at]))
        v = float(head[1])
        got = [[float(u) for u in lines[at + 1 + k].strip("[]").split(", ")] for k in range(len(xs))]
        at += 1 + len(xs)
        want_v = pf(xs)
        if abs(v - want_v) > 2e-5 * max(1.0, abs(want_v)):
            raise Bad("%s: the value is %r, expected %r" % (name, v, want_v))
        want = derivatives(pf, xs)
        scale = max(1.0, max(abs(u) for d in want for u in d))
        for k, (a, b) in enumerate(zip(got, want)):
            for i, (p, q) in enumerate(zip(a, b)):
                e = abs(p - q) / scale
                worst = max(worst, e)
                if e > 1e-4:
                    raise Bad("%s: derivative by element %d of parameter %d is %r, the differences give %r" % (name, i, k, p, q))
    return "of %d functions within %.1e of differences in f64" % (len(cs), worst)


if __name__ == "__main__":
    main({"grad": grads})
