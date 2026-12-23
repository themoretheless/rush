#!/usr/bin/env python3
"""Optimisers and training of std/nn.rush. AdamW, SGD and clip_grad_norm over a structure with a list inside, three steps, compared bit for
bit with the formulas of their documentation computed here in exact fractions, rounded to f32 where Rush rounds (one rounding for a
product beside a sum, spec 2.1). Then a small network learns sums of digits: the loss has to fall."""
import math
import random
import struct
from fractions import Fraction as F

from common import Bad, main, nearest, rush


def r(x):
    """Round an exact value to f32."""
    return nearest(F(x))


def f32(x):
    return struct.unpack("<f", struct.pack("<f", x))[0]


def lit(xs):
    return "[" + ", ".join(repr(x) for x in xs) + "]"


def setup():
    rng = random.Random(11)
    w = [f32(rng.uniform(-1, 1)) for _ in range(7)]
    gs = [[f32(rng.uniform(-2, 2)) for _ in range(7)] for _ in range(3)]
    return w, gs


def net(xs):
    return "Net(a: Tensor<f32, [_, _]>.from(%s, [2, 2]), b: [Tensor<f32, [_]>.from(%s, [3])], n: 4)" % (lit(xs[:4]), lit(xs[4:]))


HEAD = """struct Net { a: Tensor<f32, [_, _]>, b: List<Tensor<f32, [_]>>, n: int }
fn show(x: Net) { print(f"{x.a.flatten()} {x.b[0].flatten()}") }
fn main() {
"""


def numbers(line):
    return [float(u) for u in line.replace("[", " ").replace("]", " ").replace(",", " ").split()]


def adamw(w, gs, lr, wd, b1, b2, eps):
    m, v, out = [0.0] * len(w), [0.0] * len(w), []
    for t, g in enumerate(gs, 1):
        c1, c2 = 1 - float(b1) ** t, 1 - float(b2) ** t
        size, root, decay = f32(lr / c1), f32(math.sqrt(c2)), r(1 - F(lr) * F(wd))
        nb1, nb2 = r(1 - F(b1)), r(1 - F(b2))
        for i in range(len(w)):
            m[i] = r(r(F(b1) * F(m[i])) + r(F(nb1) * F(g[i])))
            v[i] = r(r(F(b2) * F(v[i])) + r(F(r(F(nb2) * F(g[i]))) * F(g[i])))
            kept = r(F(w[i]) * F(decay))
            den = r(F(r(F(r(math.sqrt(F(v[i]))) if v[i] else 0) / F(root))) + F(eps))
            w[i] = r(F(kept) - F(r(F(r(F(size) * F(m[i]))) / F(den))))
        out.append(list(w))
    return out


def sgd(w, gs, lr, momentum, wd):
    v, out = [0.0] * len(w), []
    for t, g in enumerate(gs):
        for i in range(len(w)):
            d = r(F(g[i]) + F(wd) * F(w[i]))
            if momentum:
                v[i] = d if t == 0 else r(F(momentum) * F(v[i]) + F(d))
                d = v[i]
            w[i] = r(F(w[i]) - F(lr) * F(d))
        out.append(list(w))
    return out


def sqrt32(x):
    """The f32 square root of an f32, correctly rounded."""
    return nearest(F(math.sqrt(x))) if x else 0.0


def optimisers():
    w, gs = setup()
    lr, wd, b1, b2, eps = f32(0.01), f32(0.1), f32(0.9), f32(0.999), f32(1e-8)
    text = HEAD + "    mut x = %s\n    mut o = nn.AdamW<Net>(lr: %r, weight_decay: %r)\n" % (net(w), lr, wd)
    for g in gs:
        text += "    o.step(mut x, %s)\n    show(x)\n" % net(g)
    text += "    mut y = %s\n    mut s = nn.SGD<Net>(lr: 0.25, momentum: 0.75, weight_decay: 0.125)\n" % net(w)
    for g in gs:
        text += "    s.step(mut y, %s)\n    show(y)\n" % net(g)
    text += "    mut c = %s\n    print(nn.clip_grad_norm(mut c, 0.5))\n    show(c)\n" % net(gs[0])
    text += "    mut names = List<String>()\n    nn.named_parameters(mut c, |p, xs| names.push(f\"{p}:{xs.len()}\"))\n    print(names)\n}\n"
    lines = rush(text, "optim")
    want = adamw(list(w), gs, lr, wd, b1, b2, eps) + sgd(list(w), gs, 0.25, 0.75, 0.125)
    for k, (line, ws) in enumerate(zip(lines, want)):
        got = [f32(x) for x in numbers(line)]
        if got != ws:
            raise Bad("%s step %d: %s, expected %s" % ("AdamW" if k < 3 else "SGD", k % 3 + 1, got, ws))
    g = gs[0]
    squares = 0.0
    # the lane rule of 6.1 for a sum below 16 numbers is the order from the start; one dot per tensor, then the totals in order
    for part in (g[:4], g[4:]):
        s = 0.0
        for x in part:
            s = r(F(s) + F(x) * F(x))
        squares = r(F(squares) + F(s))
    norm = sqrt32(squares)
    if f32(float(lines[6])) != norm:
        raise Bad("clip_grad_norm gives %s, expected %r" % (lines[6], norm))
    k = r(F(f32(0.5)) / F(norm))
    if [f32(x) for x in numbers(lines[7])] != [r(F(x) * F(k)) for x in g]:
        raise Bad("clipped: %s" % lines[7])
    if lines[8] != '["a:4", "b.0:3"]':
        raise Bad("named_parameters: %s" % lines[8])
    return "AdamW and SGD equal bit for bit over 3 steps, clipping and names"


PROGRAM = """struct Small { table: Tensor<f32, [_, _]>, out: Tensor<f32, [_, _]> }
fn loss(n: Small, x: [int], y: [int]) -> f32 { nn.cross_entropy(nn.rms_norm(nn.embedding(n.table, x)).matmul(n.out), y) }
fn main() {
    let text = "%s"
    let ids = text.bytes().map(|b| int(b) - 48).collect()
    mut rng = Rng(seed: 5)
    mut net = Small(table: Tensor<f32, [_, _]>.randn([11, 8], mut rng, scale: 0.5), out: Tensor<f32, [_, _]>.randn([8, 11], mut rng, scale: 0.5))
    mut opt = nn.AdamW<Small>(lr: 0.05)
    let (x, y) = (ids[0..ids.len() - 1], ids[1..])
    print(nn.check_grad(|n| loss(n, x, y), net))
    for step in 0..%d {
        let (l, mut g) = nn.value_and_grad(|n| loss(n, x, y), net)
        nn.clip_grad_norm(mut g, 1)
        opt.step(mut net, g)
        if step %% 5 == 0 { print(l) }
    }
    print(loss(net, x, y))
}
"""


def training():
    rng = random.Random(3)
    text = ""
    while len(text) < 24:
        a, b = rng.randrange(10), rng.randrange(10)
        text += "%d%d%d:" % (a, b, (a + b) % 10)
    text = text.replace(":", "")[:24]
    steps = 20
    lines = rush(PROGRAM % (text, steps), "train")
    worst = float(lines[0])
    losses = [float(x) for x in lines[1:]]
    if worst > 0.01:
        raise Bad("check_grad gives %r" % worst)
    if not losses[-1] < 0.7 * losses[0]:
        raise Bad("the loss does not fall: %s" % losses)
    return "check_grad %.1e; the loss falls from %.3f to %.3f in %d steps" % (worst, losses[0], losses[-1], steps)


if __name__ == "__main__":
    main({"optimisers": optimisers, "training": training})
