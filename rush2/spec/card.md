# Rush 2 in one page

Rush 2 uses value semantics, typed signatures and local type inference. This program prints `tea x3, total 12.00` and includes one test. It runs unchanged as an MCP cell or as `order.rush` with `rush run order.rush` and `rush test order.rush`.

```rush
struct Item { name: str, price: f64, count: int = 1 }

fn total(items: [Item]) -> f64 {
    items.map(|i| i.price * i.count).sum()  // last expression is the result
}
fn raise(mut items: List<Item>, by: f64)
    requires by > 0.0
{
    for i in mut items { i.price *= by }
}
fn load(text: str) -> List<Item> ! Error {
    json.parse<List<Item>>(text)?  // ? passes errors on, success is wrapped in Ok
}

fn main() ! Error {
    mut items = load("""
        [{"name":"tea","price":2.5,"count":2}]
        """)?
    items.push(Item(name: "tea", price: 3.0))  // count defaults to 1
    raise(mut items, 1.5)  // mut at the call changes the original list
    mut counts = Map<str, int>()
    for i in items { counts.entry(i.name, 0) += i.count }
    let best = items.max_by_key(|i| i.price) ?? return
    print(f"{best.name} x{counts[best.name]}, total {total(items):.2}")
}

test "default count" { assert total([Item(name: "tea", price: 3.0)]) == 3.0 }
```

**Values.** Use braces, one statement per line and `//` for comments. Bind locals with `let` (immutable) or `mut` (mutable). Call library functions directly, e.g. `json.parse<T>(text)?`. Structs and enums get equality, ordering, printing, hashing and JSON without a derive.
`let b = a` gives an independent value. `mut own = xs` makes a growable list even from a `[T]`. `xs.sorted_by_key(f)` and `m.values().sorted_by_key(f)` return a new list.
Call a function with a `mut n: int` parameter as `f(mut n)`. A method call needs no extra `mut`. To work on a copy, take `n: int` and start with `mut n = n`. `mut p = xs[i]` gives a copy. To change the element use `xs[i].x = 1`, `let p = mut xs[i]`, `for p in mut xs`, `match mut n.left { Some(l) => … }`. Keep the result of `s.trim()` with `s = s.trim()`.
**Types.** Use `int` (signed 64 bit) for indices and arithmetic, `u8 i8 u16 i16 u32 i32 u64` for storage, `f64` or `f32` for floats, `bool` and `char`. Growable `String` and `List<T>` pass as read-only `str` and `[T]`. A fixed array `[T; 4]` also passes as `[T]`.
`Map<K, V>` and `Set<T>` accept tuple keys. Sets support `insert`, `contains`, `remove`, `for x in set`. `MinHeap<T>`, `MaxHeap<T>` (`push pop`), `Deque<T>` (`push_back pop_front`), `(A, B)`, `T?` (`Some(x)`, `None`), `T ! E` (`Ok(x)`, `Err(e)`). `mut s = ""` is a `String`. Start an empty list with `mut xs = List<int>()` or `mut xs = []` when the type can be inferred. `mut xs = [0; n]` fills a list with n zeros.
**Numbers.** Integer overflow in `+ - *` stops the program. `+% *%` wrap, `+|` saturates. `7 / 2 == 3`. For a float write `f64(a) / b`. `f32(x)`, `int(x)`, `u8(x)` convert with a check. Also `u8.wrapping(x)`, `int.parse(text)?`, `int.MIN`, `int.MAX`, `x.sqrt()`, `x.abs()`, `x.max(y)`, `x.pow(2)`. Use `&& || !` for logic.
**Options.** `x ?? default`, `x ?? return Err(e)`, `x?`, `if let Some(v) = f() { … }`, `while let Some(v) = q.pop() { … }`, `let Some(v) = f() else { return }`. `m.get(k)`, `m.remove(k)`, `xs.pop()`, `xs.max()`, `xs.first()` give an option, `m.contains(k)`, `xs.contains(v)` a `bool`.
`m[k] = v` inserts or replaces; reading `m[k]` or `xs[i]` must find something, otherwise the program stops with a message.
**Loops.** `for i in 0..n` excludes n. Use `0..=n` to include it. `for (i, x) in xs.enumerate()`, `for (y, x) in (0..h, 0..w)`, `while c`, `loop`, `break`, `outer: for`. `xs.filter(|x| x > 0).map(|x| x*x).collect()` builds a list. Also `zip rev take skip chunks windows sum min max count any all fold find join`. `xs.sort()`, `xs.sort_by_key(|p| (-p.1, p.0))`, `xs.sort_by(|a, b| a.age < b.age)`.
**Text.** `f"{x} {y:>8.3} {name:<12} {s:^{w}} {h:08x} {m["k"]}\n"` (a width counts characters); `s.len()` bytes, `s[a..b]`, `s.byte_at(i)`, `s.bytes()`, `s.chars()`, `s.split(',')`, `s.split_whitespace()`, `s.trim()`, `s.lines()`, `s.to_lowercase()`, `"-".repeat(9)`, `"""` for several lines, `s += "x"`, `s += c`. `'a'` is a `char`, or a `u8` or `str` where one is wanted; `c.is_digit() is_alphabetic() is_whitespace()`.
**As in Rust.** `enum Shape { Circle(f64), Empty }`, `fn area(s: Shape) -> f64 { match s { Circle(r) => PI * r * r, Empty => 0.0 } }`. Patterns (nested, `(a, b)`, `'a' | 'b'`, `_`, `n if n > 9 =>`), `return` and `continue` in an arm, `if` and `match` as values, tuples as results, escapes (`'\\'`, `'"'`, `'\0'`), `s.push('c')`, `xs.extend(ys)`, `xs.retain(f)`, `[1, 2].join(", ")`, `let t: String = s.chars().rev().collect()`.
**Methods, traits.** `impl Shape { fn new() -> Shape {…} fn grow(mut self, k: f64) {…} }`, `Shape.new()`; `struct Stack<T> { items: List<T> }`, `impl<T> Stack<T> {…}` (`==`, `<`, hash, print need no bound); `trait Draw { fn draw(self) }`, `impl Draw for Shape {…}`, `fn show<T: Draw>(x: T)`.
Different types in one list: `mut all = List<dyn Draw>()`, `all.push(Circle(1.0))`. Operators: `impl Add for V { fn add(self, o: V) -> V {…} }`.
**Structures.** `struct Gain { mul, bias: int = 0 }` groups fields. `Gain(mul:, bias: 1)` uses the local `mul`. Destructure with `let { bias: offset, .. } = g`. Defining `impl Gain { fn call(self, x: int) -> int { self.mul * x + self.bias } }` enables `g(2)` and `xs.map(g)`. A mutable receiver still needs a mutable place.
**Trees and graphs.** `enum Expr { Num(f64), Add(Expr, Expr) }` just works. Cycles: `mut pool = Pool<Node>()`, `let h = pool.insert(Node(…))`, `pool[h].next = other`.
**Failures.** Return `T ! Error`, propagate with `?`, fail with `return Err("why")`. For custom errors use `enum BankError { NoMoney(missing: int), Closed }`, `fn pay(n: int) ! BankError { if n > 3 { return Err(NoMoney(n - 3)) } }`, `match pay(9) { Ok(_) => print("paid"), Err(NoMoney(n)) => print(f"{n} missing"), Err(e) => print(e) }`. Bugs (`xs[10]` of 3, overflow, `assert c, "why"`, `panic("why")`) stop the task with place and values; `attempt { … }` catches.
**Contracts.** Between the signature and the `{`, one per line, as in `raise`: `requires n > 0`, `ensures result == old(self.n) + 1`; between the head of a loop and its `{`: `invariant …`; also as the last line inside of a `struct`. A clause that is not proved is tested. `prove fn` = no check may remain.
**Parallel.** `par for i in 0..n { out[i] = f(xs[i]) }`, `par(gpu) for (y, x) in (0..h, 0..w) { img[y, x] = shade(x, y) }`: same result as without `par`; no `break`, `return` or `?` out of it. `let t = spawn work(a)` (a `Task<T>`), `t.join()` gives its value, `t.join()?` when `work` can fail; many: `for t in tasks { sum += t.join() }`. `Mutex(v).lock(|mut v| v += 1)`, `Channel<T>(16)`.
**Library.** See rush://card/library for 3D, language models, HTTP, SQL, CLI or tensors. `fs.read_text(path)?`, `fs.write_text(path, json.stringify(items))?`, `fs.read_bytes`, `fs.write_bytes`, `fs.walk`, `fs.is_file`, `proc.run("git", ["status"])?.stdout`, `crypto.sha256(data).to_hex()`.
**Permissions.** MCP cells can read project files except hidden paths. GPU loops run on CPU. `fs.write net listen proc env mcp` need permission. Declare computed destinations on line one, e.g. `uses fs.write("out/"), net("127.0.0.1", 8080)`.
**Tests.** `test "name" { assert f(2) == 4 }`, with inputs: `test "p" for xs: [int], n: int requires n > 0 { … }`; `bench "b" { f(2) }`, measured by `dev.bench()`, explained by `dev.why("f")`.

| you may want to write | write |
| --- | --- |
| `xs[-1]`, `s[i]` of a text, `m[k] += 1` for a new key | `xs[^1]`, `s.byte_at(i)` or `s.chars().nth(i)`, `m.entry(k, 0) += 1` |
| `x ^ 2`, `a // b`, `1 / 2` as a float | `x.pow(2)`, `a.div_floor(b)`, `1.0 / 2.0` |
| `let mut x = 1`, `&mut xs`, `Vec::new()` | `mut x = 1`, `mut xs`, `List<int>()` |
| `xs.len`, `if xs`, `print("{x}")` | `xs.len()`, `if !xs.is_empty()`, `print(f"{x}")` |
| `try/catch`, globals, `Rc`, `switch` | `T ! E` with `?`, parameters, `Pool`, `match` |

For an unknown API use `search`. In a draft, write `?name` where an expression belongs and use `check` to see the expected type. Some spellings from Rust, Python, Swift and TypeScript are repaired automatically. Inspect `fixed` and review each proposed fix before choosing it.
