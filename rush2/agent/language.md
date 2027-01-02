# Words of the language

A chapter for each group of words; `search` finds it when the query is one of the words in front of the colon.

## prove, requires, ensures, old, result, contract, contracts, fn: contracts of a function
They stand between the signature and the `{`, one per line. `requires` is owed by the caller, `ensures` at every return; `result` is the value returned, `old(e)` the value of `e` at the entry. What is not proved is tested when it runs. `prove fn`: every obligation must be proved, nothing is left to run time. The tool `prove` shows what is open.

```rush
prove fn larger(a: int, b: int) -> int
    ensures result >= a && result >= b
    ensures result == a || result == b
{ if a > b { a } else { b } }

fn add_all(mut total: int, xs: [int])
    requires total >= 0
    ensures total == old(total) + xs.sum()
{ for x in xs { total += x } }
```

## invariant, decreases, prove: what stays true in a loop
Between the head of the loop and its `{`: true before the first and after every round. For `for i in a..b` it speaks about the round that comes next, so it holds for `i = b` behind the loop. `decreases e` is needed only where the compiler does not see that a loop ends.

```rush
prove fn count(n: int) -> int
    requires n >= 0
    ensures result == n
{
    mut k = 0
    while k < n
        invariant 0 <= k && k <= n
    { k += 1 }
    k
}
```

## forall, exists, prove: statements about all elements
In clauses and in `assert`: `forall i in a..b: P`, two ranges with a comma, `exists` in the same way. In a loop, `invariant` says what is known about the part that is done.

```rush
prove fn find(xs: [int], key: int) -> int?
    ensures match result { Some(i) => xs[i] == key, None => forall i in 0..xs.len(): xs[i] != key }
{
    for i in 0..xs.len()
        invariant forall j in 0..i: xs[j] != key
    { if xs[i] == key { return Some(i) } }
    None
}
```

## lemma, total, notrap: proofs as programs
`lemma fn` is a proof written as a function: no code is made, a call of it makes its `ensures` known at that place. Induction is a call of itself with smaller values. `notrap fn`: no check can fail; `total fn`: it also ends.

## assert, panic, attempt, trap: broken promises
`assert c, "why"` and `panic("why")` stop the task with place and values. Expected failures are results (`T ! E`), not these. `attempt { … }` catches them.

```rush
let r = attempt { let xs = [1, 2]; let i = xs.len(); xs[i] }
print(r.is_err())
```

## test, tests, bench, benchmark, property: tests
`test "name" { … }` runs with the tool `test`, in a cell at once. With inputs it is a property: 256 values are made, a failure is shown with the smallest ones. `bench "name" { work(x) }` is measured by `dev.bench()`: time, instructions, cycles, memory, and the change since the last time. `dev.why("name")` says what each loop became and what limits it.

```rush
fn twice(n: int) -> int { n * 2 }
test "twice" { assert twice(4) == 8 }
test "sorted keeps the length" for xs: [int] { assert xs.sorted().len() == xs.len() }
```

## match, pattern, patterns, enum: taking values apart
Every case must be named or covered by `_`. Patterns nest; `|` joins, `if` adds a condition.

```rush
enum Shape { Circle(r: f64), Rect(w: f64, h: f64), Empty }
fn area(s: Shape) -> f64 {
    match s { Circle(r) if r < 0.0 => 0.0, Circle(r) => PI * r * r, Rect(w, h) => w * h, Empty => 0.0 }
}
print(area(Rect(2.0, 3.0)))
```

## trait, impl, dyn, generic, generics, where: behaviour for several types
`T: Trait` in angle brackets is decided while compiling; `dyn Trait` keeps different types in one list. `==`, `<`, printing, hashing and JSON need no trait and no derive.

```rush
trait Draw { fn draw(self) -> String }
struct Dot { x: int }
struct Line { a: int, b: int }
impl Draw for Dot { fn draw(self) -> String { f"dot {self.x}" } }
impl Draw for Line { fn draw(self) -> String { f"line {self.a} {self.b}" } }
fn show<T: Draw>(x: T) -> String { x.draw() }
mut all = List<dyn Draw>()
all.push(Dot(1))
all.push(Line(2, 3))
for d in all { print(d.draw()) }
print(show(Dot(4)))
```

## nn, layer, layers, tensor, transformer, model, llm, grad, lora, qlora, gguf: trainable layers
A `struct` can implement `nn.Layer<[_, 8], [_, 8]>` with `fn call(self, x: nn.Mat<_, 8>) -> nn.Mat<_, 8>`. Store different implementations together in `nn.Stack<8>`. Use `a.then(b).then(c)` when widths differ. Append `.residual()` to add the input when the input and output shapes match. The shapes must agree at each boundary. Custom callable traits need `@differentiable` for a gradient through a generic or dynamic receiver.

```rush
mut rng = Rng(seed: 7)
mut net = nn.Decoder<4, 8>.init<16>(1, 2, mut rng)
mut top = nn.TransformerBlock<8>.init<16>(2, mut rng)
top.feed_forward = nn.Linear<8, 12>.init(mut rng).then(nn.GELU()).then(nn.Linear<12, 8>.init(mut rng))
net.blocks.push(top)
let ids = [0, 1, 2, 3, 0]
mut opt = nn.AdamW(lr: 0.01)
let (loss, grad) = nn.value_and_grad(|m| m.loss(ids), net)
opt.step(mut net, grad)
print(loss)
```

Use `a.add_branch(b)` to sum two branches or `up.gated_by(gate.then(nn.SiLU()))` for a SwiGLU gate. Both branches receive the same input and must agree on their output shape. Replace `pair.left` or `pair.right` on a sum, `pair.value` or `pair.gate` on a product.

After replacing trained layers call `opt.reset()`. Use `opt.checkpoint(net, path)?` and `opt.resume(mut net, path)?` with the same architecture. Use `gguf.detect(w)?` to inspect a file, `finetune.auto(w, config)?` for a supported graph, or `gguf.qlora<8, 12, 2>(w, name, mut rng)?` for one projection. For a custom feed-forward graph use `gguf.Network(input: width, nodes: ops).attach(w)?`. Node 0 is the input. Nodes 1 and up may reuse earlier outputs and named weights.

Build by index with `nn.Stack<8>.init(depth, |i| …)` or `try_init` and pass it to `nn.Decoder<4, 8>.from_blocks(blocks, mut rng)`. Use `nn.Encoder<4, 8>.from_blocks(blocks, context, mut rng)` for pooled features. `layer.frozen()` keeps an input gradient. `nn.parameter_count(net)` counts trainable scalars. Export only LoRA or QLoRA factors for training with `job.adapter_decoder<vocab, width, hidden, kv>()?` or `job.adapter_encoder<vocab, width, hidden>()?`.

Use `job.with_adapters(net)?.save_adapter(path)?` to export the updated factors to GGUF. It checks the original graph for decoders and encoders. For a dense GGUF, `job.adapter_layer<i, o>(index)?` includes the activation and frozen bias. For a custom network keep one `job.adapter<i, o, r>(name)?` per target or expert part. The new trainer starts with fresh moments.

## error, errors, result, try, catch, exception, throw: failures that are expected
`T ! Error` in the signature, `Err("text")` makes one, `?` hands it on, `match` or `??` handles it. An enum of your own as error type keeps the cases apart.

```rush
enum BankError { NoMoney(missing: int), Closed }
fn pay(have: int, n: int) -> int ! BankError {
    if n > have { return Err(NoMoney(n - have)) }
    have - n
}
match pay(3, 5) { Ok(rest) => print(rest), Err(NoMoney(n)) => print(f"{n} missing"), Err(Closed) => print("closed") }
print(pay(3, 5) ?? 0)
```

## option, null, none, nil, some, unwrap_or: values that may be missing
`T?` is `Some(x)` or `None`. `x ?? default`, `x ?? return Err("why")`, `if let Some(v) = x { … }`, `let Some(v) = x else { return }`.

## mut, copy, borrow, reference, ownership, clone, lifetime: values and changes
Every variable is a value of its own; there are no references. A parameter that changes the caller's value is `mut x: T`, called `f(mut x)`. For an element of a list: `let p = mut xs[i]` or `for p in mut xs`.

```rush
fn raise(mut xs: List<int>, by: int) { for x in mut xs { x += by } }
mut a: List<int> = [1, 2]
let before = a
raise(mut a, 10)
print(f"{before} {a}")
```

## uses, effect, effects, permission, permissions, sandbox: what a function does outside
Effects are found by the compiler. `uses none` in a signature forbids them. In a cell only a place that is computed is named, in the first line: `uses fs.write("out/"), net("127.0.0.1", 8080)`.

## par, spawn, parallel, thread, threads, async, await, gpu: work at the same time
`par for` gives the same result as without `par`; `par(gpu) for` runs on the GPU in a program that `rush run` starts; in a cell it runs on the cores. `spawn f(x)` gives a task, `join()` its value. There is no `async`.

```rush
let xs = [1.0, 2.0, 3.0]
mut out = [0.0; xs.len()]
par for i in 0..xs.len() { out[i] = xs[i] * xs[i] }
print(out)
fn work(n: int) -> int { n * n }
let t = spawn work(7)
print(t.join())
```

## closure, closures, lambda: functions as values
`|x| x + 1`, with types `|x: int| x + 1`. A parameter that is one: `f: fn(int) -> int`.

```rush
fn apply(f: fn(int) -> int, n: int) -> int { f(f(n)) }
let k = 3
print(apply(|x| x + k, 1))
```
