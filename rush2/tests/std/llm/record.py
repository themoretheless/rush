#!/usr/bin/env python3
"""The recorded copies of compiler/record.r: a network written with structures, methods, lists, options, tuples, branches, loops, parts and numbers that add up. Its
derivative is compared with differences by nn.check_grad and the value with the plain function. Then programs that have to be refused, with the
expression that is named. Only the compiler has these rules, so this needs RUSH_RUN with a compiler."""
import re

from common import ONMODEL, Bad, main, rush

NET = """
const SCALE: f32 = 0.5
struct Layer { w: Tensor<f32, [_, _]>, bias: Tensor<f32, [_, _]>?, name: str, gain: f32 = 1.5 }
struct Net { layers: List<Layer>, pair: (Tensor<f32, [_, _]>, Tensor<f32, [_, _]>), size: int }
impl Layer {
    fn run(self, x: Tensor<f32, [_, _]>, last: bool = false) -> Tensor<f32, [_, _]> {
        let y = x.matmul(self.w) * self.gain
        let y = match self.bias { Some(b) => y + b, None => y }
        if last { return y }
        nn.layer_norm(y).tanh()
    }
}
fn size_of_weights(x: Tensor<f32, [_, _]>, share: f32) -> f32 { (x * x).sum() * share }
fn both(a: Tensor<f32, [_, _]>, b: Tensor<f32, [_, _]>) -> (Tensor<f32, [_, _]>, f32) { (a - b, (a * b).mean()) }
fn twice(x: f32, k: int) -> f32 { x * 2 + f32(k) }
fn loss(net: Net, x: Tensor<f32, [_, _]>, targets: [int]) -> f32 {
    mut h = x
    mut extra: f32 = 0
    for (i, l) in net.layers.enumerate() {
        h = l.run(h, last: i == net.layers.len() - 1)
        extra += size_of_weights(l.w, 0.01)
    }
    let (d, m) = both(net.pair.0, net.pair.1)
    let part = d[0..1]
    assert part.shape[0] == 1 && h.shape == [x.shape[0], net.size]
    extra -= m * SCALE
    nn.cross_entropy(h, targets) + twice(extra, 0) + part.exp().sum() / 7.0 - (-d[1..]).mean()
}
fn main() {
    mut rng = Rng(seed: 4)
    let x = Tensor<f32, [_, _]>.randn([5, 3], mut rng)
    let layers = [Layer(w: Tensor<f32, [_, _]>.randn([3, 4], mut rng), bias: Some(Tensor<f32, [_, _]>.randn([5, 4], mut rng)), name: "a"), Layer(w: Tensor<f32, [_, _]>.randn([4, 3], mut rng), bias: None, name: "b", gain: 1)]
    let net = Net(layers: layers, pair: (Tensor<f32, [_, _]>.randn([2, 2], mut rng), Tensor<f32, [_, _]>.randn([2, 2], mut rng)), size: 3)
    let targets = [0, 1, 2, 1, 0]
    let (l, g) = nn.value_and_grad(|n| loss(n, x, targets), net)
    assert (l - loss(net, x, targets)).abs() < 1e-5, f"{l} {loss(net, x, targets)}"
    assert g.layers.len() == 2 && g.layers[0].name == "a" && g.layers[1].bias is None && g.size == 3
    print(nn.check_grad(|n| loss(n, x, targets), net, 1e-2))
    print(nn.grad(sum_of, x.reshape([15])).flatten().all(|v| v == 3.0))
    let (z, gz) = nn.value_and_grad(|_p: Tensor<f32, [_]>| 2.5, Tensor<f32, [_]>.full([2], 1.0))
    print(f"{z} {gz}")
}
fn sum_of(x: Tensor<f32, [_]>) -> f32 { let three = Tensor<f32, [_]>.full([x.shape[0]], 3.0); (three * x).sum() }
"""

REFUSED = {                                                                        # body of f(x): the expression that the message has to name
    "if x.sum() > 0 { x.sum() } else { 0 }": "x.sum() > 0",
    "let y[i, j] = x[i, j] * 2.0; y.sum()": "let y[i, j] = x[i, j] * 2.0",
    "x[0, 0]": "x[0, 0]",
    "x.max()": "x.max()",
    "(x * x.sum()).sum()": "x * x.sum()",
    "print(f\"{x.sum()}\"); x.sum()": "{x.sum()}",
    "x.flatten().sum()": "x.flatten()"}


def programs():
    if ONMODEL:
        return "left out: the reference model records without copies"
    got = rush(NET, "record")
    if float(got[0]) > 0.02 or got[1:] != ["true", "2.5 [0.0, 0.0]"]:
        raise Bad("%s" % got)
    for body, name in REFUSED.items():
        try:
            rush("fn f(x: Tensor<f32, [_, _]>) -> f32 { %s }\nfn main() { print(nn.grad(f, Tensor<f32, [_, _]>.full([2, 2], 1.0))) }\n" % body, "refused")
        except Bad as e:
            m = re.search(r"error\[E0350\]: `(.*?)` cannot be recorded: (.*)", str(e))
            if not m or m[1] != name:
                raise Bad("%s: %s" % (body, str(e)[:600]))
            continue
        raise Bad("%s was not refused" % body)
    return "one network of everything (check_grad %.1e), %d programs refused" % (float(got[0]), len(REFUSED))


if __name__ == "__main__":
    main({"programs": programs})
