# Rush in one page

Looks like Rust without references, lifetimes, imports, macros and `unsafe`. Everything is a value; the compiler shares or copies.

```rush
struct Item { name: str, price: f64, count: int = 1 }  // no derive: ==, <, print, hash, JSON, .copy() exist, for enums too
enum Shape { Circle(r: f64), Rect(w: f64, h: f64), Empty }

fn area(s: Shape) -> f64 {
    match s { Circle(r) => PI * r * r, Rect(w, h) => w * h, Empty => 0.0 }
}
fn total(items: [Item]) -> f64 { items.map(|i| i.price * i.count).sum() }
fn raise(mut items: List<Item>, by: f64)               // changes the caller's list
    requires by > 0.0                                  // contracts stand in front of the `{`
{ for i in mut items { i.price *= by } }
fn load(path: str) -> List<Item> ! Error {             // result or error; ? passes the error on
    let text = fs.read_text(path)?
    json.parse<List<Item>>(text)?                      // the last expression is the value; Ok(…) is optional
}
fn save(path: str, items: [Item]) ! Error {            // no value, only an error
    if items.is_empty() { return Err("nothing to save") }  // Err("text") makes an Error
    fs.write_text(path, json.stringify(items))?        // write_bytes for a [u8]
}
fn main() ! Error {
    mut items = load("items.json")?
    items.push(Item(name: "tea", price: 2.5))          // construction is a call with field names
    raise(mut items, 1.1)                              // `mut` also at the call; a receiver needs none
    mut by_name = Map<str, int>()                      // or {"tea": 1}
    for i in items { by_name.entry(i.name, 0) += i.count }  // entry(key, default) is a place
    for (name, n) in by_name { print(f"{name:<10} {n:>5}") }
    let best = items.max_by_key(|i| i.price) ?? return
    print(f"best {best.name} {best.price:.2}, total {total(items):.2}")
}
```

**Values.** `let` never changes, `mut` may. `let b = a` is an independent value (cheap: copied only if one of them changes later). No borrow errors for data: return, store, capture anything. `mut own = xs` is a list of your own, also from a `[T]`; `xs.sorted_by_key(f)` and `m.values().sorted_by_key(f)` give a new list: no loop with `push` to copy.
A parameter `mut n: int` changes the caller's number; for a copy begin the body with `mut n = n`. `mut p = xs[i]` changes a copy; to change the element write `xs[i].x = 1`, `let p = mut xs[i]`, `for p in mut xs`, `match mut n.left { Some(l) => … }`. A method without `mut self` gives a new value: `s = s.trim()`.
**Types.** `int` (64 bit) for counting and arithmetic; `u8 i8 u16 i16 u32 i32 u64` for storage; `f64`, `f32`; `bool`; `char`. `str` = text that does not change, `String` grows; `[T]` = run that does not change, `List<T>` grows; a `String` passes for a `str`, a `List` or `[T; 4]` for a `[T]`.
`Map<K, V>`, `Set<T>` (`insert contains remove`, `for x in set`; keys may be tuples), `MinHeap<T>`, `MaxHeap<T>` (`push pop`), `Deque<T>` (`push_back pop_front`), `(A, B)`, `T?` (`Some(x)`, `None`), `T ! E` (`Ok(x)`, `Err(e)`). `mut s = ""` is a `String`, `mut xs = []` and `mut xs = [0; n]` (n zeros) a `List`.
**Numbers.** `+ - *` are exact or the program stops; `+% *%` wrap, `+|` saturates. `7 / 2 == 3`; for a float write `f64(a) / b`. `f32(x)`, `int(x)`, `u8(x)` convert with a check, `u8.wrapping(x)`, `int.parse(text)?`, `int.MIN`, `int.MAX`. `x.sqrt() x.abs() x.max(y) x.pow(2)`. Logic: `&& || !`.
**Options.** `x ?? default`, `x ?? return Err(e)`, `x?`, `if let Some(v) = f() { … }`, `while let Some(v) = q.pop() { … }`, `let Some(v) = f() else { return }`. `m.get(k)`, `m.remove(k)`, `xs.pop()`, `xs.max()`, `xs.first()` give an option, `m.contains(k)`, `xs.contains(v)` a `bool`.
`m[k] = v` inserts or replaces; reading `m[k]` or `xs[i]` must find something, otherwise the program stops with a message.
**Loops.** `for i in 0..n`, `for (i, x) in xs.enumerate()`, `for (y, x) in (0..h, 0..w)`, `while c`, `loop`, `break`, `outer: for`. Chains: `map filter zip enumerate rev take skip chunks windows`, then `sum min max count any all fold find collect join`. `xs.sort()`, `xs.sort_by_key(|p| (-p.1, p.0))`, `xs.sort_by(|a, b| a.age < b.age)`: every `_by` asks "a before b?".
**Text.** `f"{x} {y:>8.3} {name:<12} {s:^{w}} {h:08x} {m["k"]}\n"` (a width counts characters); `s.len()` bytes, `s[a..b]`, `s.byte_at(i)`, `s.bytes()`, `s.chars()`, `s.split(',')`, `s.split_whitespace()`, `s.trim()`, `s.lines()`, `s.to_lowercase()`, `"-".repeat(9)`, `"""` for several lines, `s += "x"`, `s += c`. `'a'` is a `char`, or a `u8` or `str` where one is wanted; `c.is_digit() is_alphabetic() is_whitespace()`.
**As in Rust.** Not shown above, but there: patterns (nested, `(a, b)`, `'a' | 'b'`, `_`, `n if n > 9 =>`), `return` and `continue` in an arm, `if` and `match` as values, tuples as results, escapes (`'\\'`, `'"'`, `'\0'`), `s.push('c')`, `xs.extend(ys)`, `xs.retain(f)`, `[1, 2].join(", ")`, `let t: String = s.chars().rev().collect()`.
**Methods, traits.** `impl Shape { fn new() -> Shape {…} fn grow(mut self, k: f64) {…} }`, `Shape.new()`; `struct Stack<T> { items: List<T> }`, `impl<T> Stack<T> {…}` (`==`, `<`, hash, print need no bound); `trait Draw { fn draw(self) }`, `impl Draw for Shape {…}`, `fn show<T: Draw>(x: T)`.
Different types in one list: `mut all = List<dyn Draw>()`, `all.push(Circle(1.0))`. Operators: `impl Add for V { fn add(self, o: V) -> V {…} }`.
**Trees and graphs.** `enum Expr { Num(f64), Add(Expr, Expr) }` just works. Cycles: `mut pool = Pool<Node>()`, `let h = pool.insert(Node(…))`, `pool[h].next = other`.
**Failures.** Expected ones are `T ! E`, where E is `Error` (prints as its text) or a type of your own: `enum BankError { NoMoney(missing: int), Closed }`, `fn pay(n: int) ! BankError { if n > 3 { return Err(NoMoney(n - 3)) } }`, `match pay(9) { Ok(_) => print("paid"), Err(NoMoney(n)) => print(f"{n} missing"), Err(e) => print(e) }`. Bugs (`xs[10]` of 3, overflow, `assert c, "why"`, `panic("why")`) stop the task with place and values; `attempt { … }` catches.
**Contracts.** Between the signature and the `{`, one per line, as in `raise`: `requires n > 0`, `ensures result == old(self.n) + 1`; between the head of a loop and its `{`: `invariant …`; also as the last line inside of a `struct`. A clause that is not proved is tested. `prove fn` = no check may remain.
**Parallel.** `par for i in 0..n { out[i] = f(xs[i]) }`, `par(gpu) for (y, x) in (0..h, 0..w) { img[y, x] = shade(x, y) }`: same result as without `par`; no `break`, `return` or `?` out of it. `let t = spawn work(a)` (a `Task<T>`), `t.join()` gives its value, `t.join()?` when `work` can fail; many: `for t in tasks { sum += t.join() }`. `Mutex(v).lock(|mut v| v += 1)`, `Channel<T>(16)`.
**Library.** For 3D, language models, HTTP, SQL, the command line or tensors first read rush://card/library. Files: `fs.read_text read_bytes write_text write_bytes walk is_file`; `proc.run("git", ["status"])?.stdout`; `crypto.sha256(data).to_hex()`.
**Permissions.** A cell may read the project (not names with a dot in front), use time and random numbers (`par(gpu)` runs on the cores there). `fs.write net listen proc env mcp` are asked for once per cell. Only a path, host or port that is computed is named, in the first line: `uses fs.write("out/"), net("127.0.0.1", 8080)`; anything else gives `Err(Denied)`.
**Tests.** `test "name" { assert f(2) == 4 }`, with inputs: `test "p" for xs: [int], n: int requires n > 0 { … }`; `bench "b" { f(2) }`, measured by `dev.bench()`, explained by `dev.why("f")`.

| you may want to write | write |
| --- | --- |
| `xs[-1]`, `s[i]` of a text, `m[k] += 1` for a new key | `xs[^1]`, `s.byte_at(i)` or `s.chars().nth(i)`, `m.entry(k, 0) += 1` |
| `x ^ 2`, `a // b`, `1 / 2` as a float | `x.pow(2)`, `a.div_floor(b)`, `1.0 / 2.0` |
| `try/catch`, globals, `Rc`, `switch` | `T ! E` with `?`, parameters, `Pool`, `match` |

Other spellings of Rust, Python, Swift and TypeScript (`let mut x`, `&x`, `println!`, `null`, `x as f32`, `len(xs)`, `await`) are repaired and reported. A name you are not sure about: `search` it, or write `?name` and `check` lists what fits.
