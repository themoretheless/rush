# Rush v1 as implemented: constructs, hazards, limits, and how well a model writes it

Tree: clone `scratchpad/v1`, commit `3515673`, ARM64 (Apple M4 Max). Nothing in the clone or in the owner's tree was changed.
Every program below was run with `build/rush file.r` (add `--io` where shown). In one-line listings `⏎` is a newline.
Sources of the runs: `scratchpad/work-v1lang/cat/*.txt` (programs), `run_cat.py` (runner), `cat/*.json` (code, exit status, stdout, stderr), `limits/l1.py` to `l6.py` (binary searches), `author/` (first model-author experiment), `cheat/first/` (second one), `perf/perf.py`.
Rerun one group: `cd scratchpad/work-v1lang/cat && python3 run_cat.py h2.txt h2.json`.

## 0. The ten facts that matter most for a second generation

1. **v1 is not memory safe, and the hole reaches code mode.** The region check looks only at the value of the block and at direct stores. A method that stores a fresh buffer in an outer object is accepted inside `region`, the memory is reused, and a struct placed there becomes the header of the buffer that the outer object still holds: `len(h.b)` became 1,099,511,627,776 and `h.b[100000000]` ended the process with SIGSEGV. The same program returns `{"ok":true,"result":1099511627776}` under `--code-mode` (2.1).
2. **Aliasing and data races get past the move checker** whenever a function stores its `mut` parameter: two tasks wrote one buffer through two holders and lost updates (2.2, 2.3).
3. **Silence is the default failure.** Out of range reads give 0, writes vanish, overflow wraps, a missing map key, an empty `pop`, a closed channel and an allocation that failed all give 0. An off-by-one sum over 10, 20, 30 prints 50 with status 0 (2.4).
4. **Two constructs return garbage registers**: a function path without `return` (`f(-7)` gives -7) and `if a < 5 { 77 }` used as a value (gives `a`) (2.5).
5. **A model that knows only README and STDLIB.md writes 0 of 15 programs correctly at the first attempt** and needs 4.9 attempts each. With the 58 line cheat sheet of section 5 the next 8 programs (54 to 107 lines) all ran correctly at the first attempt. The language is learnable; its documentation and its diagnostics are the obstacle (4).
6. **The diagnostics misname the cause.** Of 59 failed attempts 30 were E010 "undefined identifier" and 11 E000 "compilation failed"; only 4 told the author what to do. Use after move, wrong arity, `Type::new`, a missing `--io` and a ninth lambda capture are all E010. Nearly every resource limit is E000. Any error inside a std generic prints nothing, also in JSON mode (4.3).
7. **Function size is bounded by hidden slots**: 64 per function because move and declaration state are 64-bit masks (`jit/symbols.inc:62-86`). 20 loops over buffers, 31 `for` loops with different counters or 60 matches with a payload exhaust a function. A `match` takes 26 arms although an enum takes 32 variants (3).
8. **The corpus voted.** In 70,156 lines of Rush code in `packages`, `std` and `tools`: 1,093 `return -N`, 12 mentions of `Result<`, 7 uses of `?`, 20 `match`, 2 `enum` (both in std), 0 pipelines with `map` or `filter`, 1,872 `while` against 211 `for`, 313 one to nine cell `i64_buf` out-parameters. The abstractions exist but cost 5 to 17 times a raw loop (2.13), and some leak.
9. **Nothing is freed until exit** except inside `region`: 200,000 temporary buffers of 8 KB hold 1.6 GB, `Option` leaks 16 bytes per value.
10. **What is excellent**: compile speed (68,002 lines, 1.2 MB, 330 M instructions, 0.02 s; 1.37 M lines in one program), 1 M tasks spawned and joined in 0.68 s, ranges and views, fused pipelines at 2.45 cycles per element, `readonly struct`, and JIT and AOT agree on 457 of 469 programs, the other 12 being printed addresses (9), a stack trace (1) and `--code-mode` output (2).

## 1. Constructs that work

251 programs, each run; the value after `=>` is the real output. AOT (`--emit-asm`, clang, `aot_main.o`; add `--io` when the program uses it) gives the same text as JIT. The x86-64 generator (`--target=x86_64 --check`) accepts 49 of the 223 working programs tried (22%): 0 of 15 with enums, 0 of 11 with generics, 0 of 7 with traits, 0 of 12 with concurrency, 0 of 9 with strings, 2 of 11 with loops; it fails with `rush: x86_64 compilation or launch failed` and no position.

Facts about the front end that the listings do not show:
- One pass, tokens to machine words, no tree. The first error ends the compile. There are no warnings of any kind: unused variables, imports, unreachable code and ignored `Result` values are silent.
- 29 keywords: fn if in as is let mut for dyn else true enum impl type loop async await spawn while break false match scope trait return struct region readonly continue. `use pub priv test testable comptime` are words only in context (`let use = 1` compiles).
- One flat namespace for user functions, std and about 140 builtins. 16 builtin names silently win over a user function of the same name: `abs sqrt hash hash_i64 int float mutex chan atomic_i64 i64_buf f64_buf f32_buf u8_buf type_name assert dbg` (`fn abs(x: int) -> int { return 100 } ⏎ abs(-5)` gives 5). 50 more give a type error that does not mention the clash.
- A program is one file. `use` accepts only `math collections json result linq`, each on its own line at the top. More files exist only through `rush pkg`, which concatenates modules.
- Program output is the value of the last top-level statement. An empty file prints 0.

**Literals** (20)

```
1_000_000   => 1000000
0xFF + 0b1010   => 265
1.5e3   => 1500
1e3   => 1000
true + true + false   => 2
"hello"   => hello
len("a\nb")   => 4
len("a ⏎ b")   => 3
len("ёж")   => 4
"abc"[0]   => 97
1 + /* two */ 2 // three   => 3
let b = i64_buf[1, 2, 3] ⏎ b[0] + b[1] + b[2]   => 6
f64_buf[1, 2.5][1]   => 2.5
f32_buf[1.5, 2.5][1]   => 2.5
u8_buf[256, -1][1]   => 255
let r = { x: 3, y: 4 } ⏎ r.x + r.y   => 7
let t = (1, 2.5, "x") ⏎ t.0 + int(t.1) + len(t.2)   => 4
let r = 0..10 ⏎ r.end - r.start   => 10
mut b = u8_buf(3) ⏎ b[0] = 34; b[1] = 97; b[2] = 34 ⏎ str_from_u8(b, 0, 3)   => "a"
let x = 5 ⏎ "x = {x}"   => x = {x}
```

**Types and conversions** (13)

```
let x: i64 = 5 ⏎ x   => 5
let b: bool = 5 ⏎ b   => 5
let a: f64 = 1 ⏎ let b: num = 2 ⏎ let c: number = 3 ⏎ a + b + c   => 6
fn f() { 5 } ⏎ f()   => 5
int(2.9) + int(-2.9) + int(float(3))   => 3
fn half(x: float) -> float { return x / 2 } ⏎ half(5)   => 2.5
fn twice(x) { return x + x } ⏎ twice(2) + int(twice(1.5))   => 7
fn first(xs: int[]) -> int { return xs[0] } ⏎ first(array(3, 7))   => 7
fn first(xs: readonly i64_buf) -> int { return xs[0] } ⏎ first(i64_buf[9])   => 9
let f: fn(int) -> int = (x: int) => x + 1 ⏎ f(1)   => 2
fn w(t: Task<int>) -> int { return await t } ⏎ w(spawn { 5 })   => 5
fn f(r: { x: int, y: int }) -> int { return r.x * r.y } ⏎ f({ x: 3, y: 4 })   => 12
fn f(p: (int, float)) -> float { return float(p.0) + p.1 } ⏎ f((1, 0.5))   => 1.5
```

**let, mut, destructuring, assignment** (13)

```
let x = 5 ⏎ x   => 5
mut x = 5 ⏎ x += 1 ⏎ x   => 6
let mut x = 5 ⏎ x += 1 ⏎ x   => 6
let x = 1 ⏎ let x = x + 1 ⏎ x   => 2
let x = 1 ⏎ let x = "abc" ⏎ len(x)   => 3
mut x: float = 3 ⏎ x / 2   => 1.5
let (a, (b, _)) = (1, (2, 3)) ⏎ a + b   => 3
let { x, y: why } = { x: 1, y: 2 } ⏎ x + why   => 3
mut (a, b) = (1, 2) ⏎ a += 10 ⏎ a + b   => 13
let _ = 5 ⏎ 1   => 1
mut x = 1 ⏎ let y = (x = 5) + 1 ⏎ x + y   => 11
mut x = 5 ⏎ x += 3; x -= 1; x *= 4; x /= 2; x %= 9; x <<= 3; x >>= 1; x |= 1; x &= 13; x ^= 2 ⏎ x   => 7
let x = { let y = 2; y * 3 } ⏎ x   => 6
```

**Functions, defaults, pipe calls, method syntax for free functions** (17)

```
fn add(a: int, b: int) -> int { return a + b } ⏎ add(2, 3)   => 5
fn add(a: int, b: int) -> int { a + b } ⏎ add(2, 3)   => 5
fn f(a: int, b: int = 10) -> int { return a + b } ⏎ f(1) + f(1, 2)   => 14
fn fact(n: int) -> int { if n < 2 { return 1 }; return n * fact(n - 1) } ⏎ fact(20)   => 2432902008176640000
fn inc(x: int) -> int { return x + 1 } ⏎ 5.inc()   => 6
fn inc(x: int) -> int { return x + 1 } ⏎ let v = 5 ⏎ v.inc()   => 6
fn add(a: int, b: int) -> int { return a + b } ⏎ 5 | add(3) | add(1)   => 9
fn inc(x: int) -> int { return x + 1 } ⏎ 5 | inc | inc   => 7
f(2) ⏎ fn f(x: int) -> int { return g(x) + 1 } ⏎ fn g(x: int) -> int { return x * 10 }   => 21
fn set(mut b: i64_buf, v: int) -> int { b[0] = v; return 0 } ⏎ mut b = i64_buf(1) ⏎ set(b, 42) ⏎ b[0]   => 42
fn f(mut n: int) -> int { n += 1; return n } ⏎ mut n = 5 ⏎ f(n) * 10 + n   => 65
pub fn f() -> int { return 1 } ⏎ f()   => 1
fn f(a: int, b: int, c: int, d: int, e: int, g: int, h: int, i: int) -> int { return a+b+c+d+e+g+h+i } ⏎ f(1,2,3,4,5,6,7,8)   => 36
for i in 0..10 { if i == 4 { return i * 10 } } ⏎ 3   => 40
fn divmod(a: int, b: int) -> (int, int) { return (a / b, a % b) } ⏎ let (q, r) = divmod(17, 5) ⏎ q * 10 + r   => 32
fn f(a: int, b: int,) -> int { return a + b } ⏎ f(1, 2,)   => 3
fn f(a: int, b: int) -> int { return a + b } ⏎ f( ⏎   1, ⏎   2 ⏎ )   => 3
```

**Generics** (10)

```
fn id<T>(x: T) -> T { return x } ⏎ id(7) + int(id(2.0)) + len(id("ab"))   => 11
fn id<T>(x: T) -> T { return x } ⏎ id<float>(1)   => 1
struct Box<T> { v: T } ⏎ let b = Box<int> { v: 5 } ⏎ b.v   => 5
struct Pair<A, B> { a: A, b: B } ⏎ let p = Pair { a: 1, b: "xy" } ⏎ p.a + len(p.b)   => 3
struct Box<T> { v: T } ⏎ impl<T> Box<T> { fn get(self) -> T { return self.v } } ⏎ Box<int> { v: 5 }.get()   => 5
trait Area { fn area(self) -> float } ⏎ struct Sq { s: float } ⏎ impl Area for Sq { fn area(self) -> float { return self.s * self.s } } ⏎ fn total<T: Area>(x: T) -> float { return x.area() } ⏎ total(Sq { s: 3.0 })   => 9
trait A { fn a(self) -> int } ⏎ trait B { fn b(self) -> int } ⏎ struct S { n: int } ⏎ impl A for S { fn a(self) -> int { return self.n } } ⏎ impl B for S { fn b(self) -> int { return self.n * 10 } } ⏎ fn f<T: A + B>(x: T) -> int { return x.a() + x.b() } ⏎ f(S { n: 2 })   => 22
struct Box<T> { v: T } ⏎ fn f(b: Box<Box<int>>) -> int { return b.v.v } ⏎ f(Box { v: Box { v: 3 } })   => 3
struct Box<T> { v: T } ⏎ fn f(b: Box<Box<int> >, k: int) -> int { return b.v.v + k } ⏎ f(Box { v: Box { v: 3 } }, 1)   => 4
struct Box<T> { v: T } ⏎ fn zero<T>() -> Box<T> { return Box<T> { } } ⏎ zero<int>().v   => 0
```

**Traits** (6)

```
trait Speak { fn say(self) -> str } ⏎ struct Dog { n: int } ⏎ impl Speak for Dog { fn say(self) -> str { return "woof" } } ⏎ Dog { n: 1 }.say()   => woof
trait T1 { fn a(self) -> int ⏎ fn b(self) -> int { return self.a() * 2 } } ⏎ struct S { n: int } ⏎ impl T1 for S { fn a(self) -> int { return self.n } } ⏎ S { n: 4 }.b()   => 8
trait A { fn a(self) -> int } ⏎ trait B: A { fn b(self) -> int { return self.a() + 1 } } ⏎ struct S { n: int } ⏎ impl A for S { fn a(self) -> int { return self.n } } ⏎ impl B for S {} ⏎ S { n: 4 }.b()   => 5
trait P { type Item ⏎ fn get(self) -> Item } ⏎ struct S { n: float } ⏎ impl P for S { type Item = float ⏎ fn get(self) -> float { return self.n } } ⏎ fn f<X: P>(x: X) -> X::Item { return x.get() } ⏎ f(S { n: 2.5 })   => 2.5
trait From<T> { fn conv(self, x: T) -> int } ⏎ struct L { k: int } ⏎ impl From<str> for L { fn conv(self, x: str) -> int { return len(x) * self.k } } ⏎ L { k: 3 }.conv("ab")   => 6
trait Name { fn name(self) -> str } ⏎ enum E { A, B } ⏎ impl Name for E { fn name(self) -> str { return match self { E.A => "a", E.B => "b" } } } ⏎ let e = E.B ⏎ e.name()   => b
```

**dyn** (6)

```
trait Area { fn area(self) -> float } ⏎ readonly struct Sq { s: float } ⏎ impl Area for Sq { fn area(self) -> float { return self.s * self.s } } ⏎ let a: dyn Area = Sq { s: 3.0 } ⏎ a.area()   => 9
trait Area { fn area(self) -> float } ⏎ readonly struct Sq { s: float } ⏎ impl Area for Sq { fn area(self) -> float { return self.s * self.s } } ⏎ dyn Area(Sq { s: 2.0 }).area()   => 4
trait Area { fn area(self) -> float } ⏎ readonly struct Sq { s: float } ⏎ readonly struct Re { w: float, h: float } ⏎ impl Area for Sq { fn area(self) -> float { return self.s * self.s } } ⏎ impl Area for Re { fn area(self) -> float { return self.w * self.h } } ⏎ mut xs = array(2, dyn Area(Sq { s: 1.0 })) ⏎ xs[1] = Re { w: 2.0, h: 3.0 } ⏎ xs[0].area() + xs[1].area()   => 7
trait Area { fn area(self) -> float } ⏎ readonly struct Sq { s: float } ⏎ readonly struct Re { w: float } ⏎ impl Area for Sq { fn area(self) -> float { return self.s * self.s } } ⏎ impl Area for Re { fn area(self) -> float { return self.w } } ⏎ let a: dyn Area = Sq { s: 3.0 } ⏎ (a is Sq) * 10 + (a is Re) + int((a as Sq).s)   => 13
use result ⏎ trait Area { fn area(self) -> float } ⏎ readonly struct Sq { s: float } ⏎ readonly struct Re { w: float } ⏎ impl Area for Sq { fn area(self) -> float { return self.s * self.s } } ⏎ impl Area for Re { fn area(self) -> float { return self.w } } ⏎ let a: dyn Area = Sq { s: 3.0 } ⏎ match a as? Re { Option.Some(r) => 1, Option.None => 2 }   => 2
trait Area { fn area(self) -> float } ⏎ readonly struct Sq { s: float } ⏎ readonly struct Re { w: float } ⏎ impl Area for Sq { fn area(self) -> float { return self.s * self.s } } ⏎ impl Area for Re { fn area(self) -> float { return self.w } } ⏎ let a: dyn Area = Sq { s: 3.0 } ⏎ match a { is Re r => 1, is Sq q => int(q.s), _ => 0 }   => 3
```

**Enums and match** (12)

```
enum Color { Red, Green, Blue } ⏎ let c = Color.Green ⏎ match c { Color.Red => 1, Color.Green => 2, Color.Blue => 3 }   => 2
enum Color { Red, Green, Blue } ⏎ let c = Color.Green ⏎ match c { Red => 1, Green => 2, Blue => 3 }   => 2
enum Shape { Dot, Circle(float), Rect((float, float)) } ⏎ let s = Shape.Rect((2.0, 3.5)) ⏎ match s { Dot => 0.0, Circle(r) => r * r, Rect((w, h)) => w * h }   => 7
enum Shape { Dot, Rect({ w: int, h: int }) } ⏎ let s = Shape.Rect({ w: 2, h: 3 }) ⏎ match s { Dot => 0, Rect(r) => r.w * r.h }   => 6
enum E { A, B, C } ⏎ match E.C { A => 1, _ => 9 }   => 9
let n = 7 ⏎ match n { 0 => 1, 1..=5 => 2, 6 | 7 => 3, _ => 4 }   => 3
match -3 { ..0 => 1, 0.. => 2 }   => 1
enum Opt { None, Some(int) } ⏎ let o = Opt.Some(4) ⏎ if let Some(x) = o { x } else { 0 }   => 4
struct Cons { head: int, tail: List } ⏎ enum List { Nil, Node(Cons) } ⏎ fn sum(l: List) -> int { return match l { Nil => 0, Node(c) => c.head + sum(c.tail) } } ⏎ sum(List.Node(Cons { head: 1, tail: List.Node(Cons { head: 2, tail: List.Nil }) }))   => 3
enum E { A, B } ⏎ impl E { fn code(self) -> int { return match self { A => 10, B => 20 } } } ⏎ let e = E.B ⏎ e.code()   => 20
use result ⏎ fn p(x: int) -> Result<int, str> { if x < 0 { return Result.Err("neg") }; return Result.Ok(x) } ⏎ fn q(x: int) -> Result<int, str> { let v = p(x)?; return Result.Ok(v + 1) } ⏎ q(4).unwrap_or(0) * 10 + q(-1).unwrap_or(7)   => 57
enum E { A, B } ⏎ let v = match E.B { A => { let t = 1; t + 1 }, B => { let t = 5; t * 2 } } ⏎ v   => 10
```

**Structs, methods, operator methods** (16)

```
struct P { x: int, y: int } ⏎ let p = P { x: 1, y: 2 } ⏎ p.x + p.y   => 3
struct P { x: int, y: int } ⏎ mut p = P { x: 1, y: 2 } ⏎ p.x += 10 ⏎ p.x   => 11
struct P { x: int, y: int } ⏎ let x = 1; let y = 2 ⏎ let p = P { x, y } ⏎ p.y   => 2
readonly struct P { x: int, y: int } ⏎ let p = P { x: 1, y: 2 } ⏎ let q = P { ..p, y: 5 } ⏎ q.x + q.y   => 6
struct P { x: int, y: int } ⏎ P { x: 1 }.y   => 0
struct P { x: int } ⏎ impl P { fn dbl(self) -> int { return self.x * 2 } } ⏎ P { x: 4 }.dbl()   => 8
struct P { x: int } ⏎ impl P { fn inc(mut self) -> int { self.x += 1; return self.x } } ⏎ mut p = P { x: 4 } ⏎ p.inc() ⏎ p.x   => 5
struct P { x: int } ⏎ impl P { fn dbl(p: P) -> int { return p.x * 2 } } ⏎ P { x: 4 }.dbl()   => 8
struct P { pub x: int, priv_x: int } ⏎ impl P { priv fn hid(self) -> int { return 1 } fn show(self) -> int { return self.hid() } } ⏎ P { x: 1, priv_x: 2 }.show()   => 1
struct V { x: int } ⏎ impl V { fn op_add(self, o: V) -> V { return V { x: self.x + o.x } } } ⏎ (V { x: 1 } + V { x: 2 }).x   => 3
struct Node { v: int, next: Node } ⏎ let n = Node { v: 1, next: Node { v: 2 } } ⏎ n.v + n.next.v   => 3
struct A { v: int } ⏎ struct B { a: A } ⏎ mut b = B { a: A { v: 1 } } ⏎ b.a.v = 9 ⏎ b.a.v   => 9
struct B { d: i64_buf } ⏎ mut b = B { d: i64_buf(3) } ⏎ b.d[1] = 9 ⏎ b.d[1] += 1 ⏎ b.d[1]   => 10
struct G { w: int, d: i64_buf } ⏎ impl G { fn op_index(self, i: int) -> int { return self.d[i] } fn op_index_set(mut self, i: int, v: int) -> int { self.d[i] = v; return v } } ⏎ mut g = G { w: 2, d: i64_buf(4) } ⏎ g[1] = 7 ⏎ g[1]   => 7
struct V { x: int } ⏎ impl V { fn op_eq(self, o: V) -> int { return self.x == o.x } fn op_cmp(self, o: V) -> int { return self.x - o.x } } ⏎ (V { x: 1 } == V { x: 1 }) * 10 + (V { x: 1 } < V { x: 2 })   => 11
struct V { x: float } ⏎ impl V { fn op_mul(self, k: float) -> V { return V { x: self.x * k } } fn op_rmul(self, k: float) -> V { return V { x: self.x * k } } } ⏎ (2.0 * V { x: 1.5 } * 2.0).x   => 6
```

**readonly** (2)

```
readonly struct P { x: int } ⏎ mut p = P { x: 1 } ⏎ let q = p ⏎ p = P { x: 5 } ⏎ q.x * 10 + p.x   => 15
fn sum(b: readonly i64_buf) -> int { return b[0] + b[1] } ⏎ mut b = i64_buf(2) ⏎ b[0] = 3 ⏎ sum(b)   => 3
```

**Tuples and records** (2)

```
let t = (1, (2, 3)) ⏎ (t.1).1   => 3
mut r = { p: { x: 1 }, q: 2 } ⏎ r.q = 7 ⏎ r.p.x + r.q   => 8
```

**Closures and delegates** (13)

```
mut k = 10 ⏎ let f = (x: int) => x + k ⏎ k = 99 ⏎ f.call(1)   => 11
let f = (x: int) => { let y = x * 2; return y + 1 } ⏎ f.call(3)   => 7
let f = (a: int, b: int) => a * b ⏎ f.call(6, 7)   => 42
struct P { x: int } ⏎ let p = P { x: 4 } ⏎ let b = i64_buf[1, 2, 3] ⏎ let f = (i: int) => b[i] + p.x ⏎ f.call(2)   => 7
let n = atomic_i64(0) ⏎ let f = (d: int) => { n.add(d); return n.load() } ⏎ f.call(1); f.call(1); f.call(1)   => 3
fn ap(f: fn(int) -> int, x: int) -> int { return f(x) } ⏎ ap((x: int) => x * 3, 5)   => 15
use linq ⏎ fn ap<F: Fn1<int, int>>(f: F, x: int) -> int { return f.call(x) } ⏎ ap((x: int) => x * 3, 5)   => 15
let f = () => 42 ⏎ f.call()   => 42
fn inc(x: int) -> int { return x + 1 } ⏎ let f: fn(int) -> int = (x: int) => inc(x) ⏎ f(1)   => 2
fn adder(k: int) -> fn(int) -> int { return (x: int) => x + k } ⏎ adder(3)(4)   => 7
fn adder(k: int) -> fn(int) -> int { return (x: int) => x + k } ⏎ let a = adder(3) ⏎ a(4)   => 7
struct B { cb: fn(int) -> int } ⏎ let b = B { cb: (x: int) => x * 3 } ⏎ b.cb(5)   => 15
let d: fn(int) -> int = (x: int) => x ⏎ mut fs = array(2, d) ⏎ fs[1] = (x: int) => x * 10 ⏎ fs[1](5)   => 50
```

**Arrays T[]** (10)

```
mut a = array(3, 7) ⏎ a[1] = 2 ⏎ a[0] + a[1] + len(a)   => 12
mut a = array(2, "ab") ⏎ a[1] = "xyz" ⏎ len(a[0]) + len(a[1])   => 5
mut a = array(4, 0) ⏎ let b = array(4, 7) ⏎ array_copy(a, 1, b, 0, 2) ⏎ a[0] * 100 + a[1] * 10 + a[3]   => 70
mut a = array(5, 1) ⏎ a[3] = 9 ⏎ let s = a[2..5] ⏎ s[1] + len(s)   => 12
readonly struct P { x: int } ⏎ mut a = array(2, P { x: 1 }) ⏎ a[0] = P { x: 5 } ⏎ a[0].x + a[1].x   => 6
struct Row { d: i64_buf } ⏎ let r = array(2, Row { d: i64_buf(3) }) ⏎ len(r[1].d)   => 3
struct S { xs: int[] } ⏎ let s = S { xs: array(3, 1) } ⏎ s.xs[2]   => 1
enum E { A, B(int) } ⏎ mut a = array(3, E.A) ⏎ a[1] = E.B(5) ⏎ match a[1] { A => 0, B(n) => n }   => 5
mut a = array(3, (1, 2)) ⏎ a[1] = (3, 4) ⏎ a[1].0 + a[1].1   => 7
mut a = array(3, { x: 1 }) ⏎ a[2] = { x: 9 } ⏎ a[2].x   => 9
```

**Buffers and views** (8)

```
mut a = i64_buf(2); mut b = f64_buf(2); mut c = f32_buf(2); mut d = u8_buf(2) ⏎ a[0] = -5; b[0] = 1.5; c[0] = 0.1; d[0] = 300 ⏎ a[0] + int(b[0] * 2.0) + d[0] + int(c[0] > 0.1)   => 43
let b = i64_buf[1, 2, 3] ⏎ b[^1]   => 3
mut b = i64_buf[1, 2, 3, 4] ⏎ mut s = b[1..3] ⏎ s[0] = 50 ⏎ b[1] + len(s)   => 52
let b = i64_buf[1, 2, 3, 4] ⏎ len(b[2..]) + len(b[..1]) + len(b[..]) + len(b[1..^1])   => 9
let b = i64_buf[1, 2, 3] ⏎ b[(..).rev()][0]   => 3
mut a = i64_buf(3); buf_fill(a, 7) ⏎ mut b = i64_buf(3); buf_copy(b, 1, a, 0, 2) ⏎ b[0] + b[1] + b[2]   => 14
mut raw = u8_buf(16) ⏎ mut v = u8_as_i64(raw, 0, 2) ⏎ v[1] = 258 ⏎ raw[8] * 10 + raw[9]   => 21
mut raw = u8_buf(8) ⏎ u8_put_le(raw, 0, 2, 513) ⏎ u8_le(raw, 0, 2)   => 513
```

**Strings** (7)

```
("ab" + "c" == "abc") * 10 + ("a" != "b")   => 11
let s = "hello" ⏎ s[1] + len(s[1..3]) + len(s[^2..])   => 105
mut b = u8_buf(3) ⏎ b[0] = 72; b[1] = 105 ⏎ str_from_u8(b, 0, 2)   => Hi
mut b = u8_buf(24) ⏎ let n = u8_write_int(b, 0, -42) ⏎ str_from_u8(b, 0, n)   => -42
mut b = u8_buf(32) ⏎ let n = io_shortest(b, 0, 2.5) ⏎ str_from_u8(b, 0, n)   => 2.5   [--io]
mut s = "a" ⏎ s += "b" ⏎ s += s ⏎ s   => abab
str_hash("a") == str_hash("a")   => 1
```

**Loops and conditionals** (17)

```
mut i = 0 ⏎ while i < 5 { i += 1 } ⏎ i   => 5
mut i = 0 ⏎ loop { i += 1; if i == 7 { break } } ⏎ i   => 7
mut s = 0 ⏎ for i in 0..10 { if i % 2 == 0 { continue }; s += i } ⏎ s   => 25
mut s = 0 ⏎ for i in 1..=4 { s += i } ⏎ s   => 10
mut s = 0 ⏎ for i in 5..0 { s += 1 } ⏎ s   => 0
mut s = 0 ⏎ for i in (0..4).rev() { s = s * 10 + i } ⏎ s   => 3210
mut s = 0 ⏎ for i in (0..10).step(3) { s = s * 10 + i } ⏎ s   => 369
mut n = 0 ⏎ outer: for i in 0..5 { for j in 0..5 { if j == 2 { continue outer }; if i == 3 { break outer }; n += 1 } } ⏎ n   => 6
mut s = 0 ⏎ for x in i64_buf[3, 4, 5] { s += x } ⏎ s   => 12
let a = if 3 > 2 { 10 } else { 20 } ⏎ a   => 10
let n = 5 ⏎ if n < 3 { 1 } else if n < 6 { 2 } else { 3 }   => 2
mut a = array(3, 4) ⏎ mut s = 0 ⏎ for x in a { s += x } ⏎ s   => 12
struct Cnt { n: int, end: int } ⏎ impl Cnt { fn has_next(self) -> int { return self.n < self.end } fn next(mut self) -> int { self.n += 1; return self.n } } ⏎ mut s = 0 ⏎ for x in Cnt { n: 0, end: 4 } { s += x } ⏎ s   => 10
struct Cnt { n: int, end: int } ⏎ struct Bag { k: int } ⏎ impl Cnt { fn has_next(self) -> int { return self.n < self.end } fn next(mut self) -> int { self.n += 1; return self.n } } ⏎ impl Bag { fn iter(self) -> Cnt { return Cnt { n: 0, end: self.k } } } ⏎ let b = Bag { k: 3 } ⏎ mut s = 0 ⏎ for x in b { s += x } ⏎ s   => 6
use collections ⏎ mut v = vec_new(0) ⏎ v.push(3); v.push(4) ⏎ mut s = 0 ⏎ for x in v { s += x } ⏎ s   => 7
mut t = 0 ⏎ mut a = array(3, "ab") ⏎ for s in a { t += len(s) } ⏎ t   => 6
let b = i64_buf[1, 2, 3, 4] ⏎ mut s = 0 ⏎ for x in b[1..^1] { s += x } ⏎ s   => 5
```

**Ranges and pipelines** (20)

```
let r = (0..10).step(3) ⏎ r.len() * 100 + r.contains(9) * 10 + r.is_empty()   => 410
(1..=100) | sum()   => 5050
(0..10) | filter(x => x % 2 == 0) | map(x => x * x) | sum()   => 120
(1..=5) | fold(1, (a, x) => a * x)   => 120
(0..100) | skip(10) | take(3) | sum()   => 33
buf_iter(f64_buf[1, 2, 3]) | map(x => x * 2.0) | sum()   => 12
mut out = i64_buf(5) ⏎ let n = (0..5) | map(x => x * 3) | collect_into(out) ⏎ out[4] * 10 + n   => 125
(0..1000000) | par(4, 65536) | map(x => x % 7) | sum()   => 2999997
(0..10).step(5) | sum()   => 5
(0..10) | count()   => 10
((0..10) | count()) + ((3..10) | sum())   => 52
(3..10) | min()   => 3
(3..10) | max()   => 9
(0..5) | all(x => x < 5)   => 1
(4..9) | first()   => 4
buf_iter(f64_buf[1, 2]) | zip(f64_buf[10, 20]) | map((a, b) => a * b) | sum()   => 50
let a = i64_buf[1, 2, 3, 4, 5] ⏎ buf_iter(a) | batch(2) | map(b => len(b)) | sum()   => 5
use math ⏎ let t = tensor2(f64_buf[1, 2, 3, 4], 2, 2) ⏎ tensor_iter(t) | map(x => x * 2.0) | sum()   => 20
use math ⏎ let ct = cancel_token(0) ⏎ range_iter(0, 100) | cancel(ct) | sum()   => 4950
(0..1000) | par(4, 100) | filter(x => x % 3 == 0) | count()   => 334
```

**spawn, async, channels, atomics, mutex, parallel loops** (17)

```
let t = spawn { 21 * 2 } ⏎ await t   => 42
fn w(x: int) -> int { return x * 2 } ⏎ let a = spawn w(1); let b = spawn w(2) ⏎ await a + await b   => 6
async fn w(x: int) -> int { return x + 1 } ⏎ await w(4)   => 5
fn w(x: int) -> int { return x * 2 } ⏎ let t = spawn w(5) ⏎ t + 1   => 11
let c = chan(4) ⏎ c.send(5) ⏎ c.recv()   => 5
let c = atomic_i64(0) ⏎ par_for(0, 1000, i => { c.add(i) }) ⏎ c.load()   => 499500
mut b = i64_buf(1000) ⏎ par_chunks_mut(b, 100, c => { for i in 0..len(c) { c[i] = 2 } }) ⏎ buf_iter(b) | sum()   => 2000
fn w(x: int) -> int { return x * 2 } ⏎ task_all(spawn w(1), spawn w(2))   => 0
fn w(x: int) -> int { return x * 2 } ⏎ let r = task_race(spawn w(3), spawn w(3)) ⏎ r   => 6
let a = atomic_i64(5) ⏎ a.add(3); a.store(a.load() * 2); a.cas(16, 1); a.load()   => 1
let c = atomic_i64(0) ⏎ scope { spawn { c.add(1) }; spawn { c.add(2) }; 0 } ⏎ c.load()   => 3
let m = mutex(0) ⏎ scope { spawn { for i in 0..100 { m.lock(d => { d += 1 }) } }; spawn { for i in 0..100 { m.lock(d => { d += 1 }) } }; 0 } ⏎ m.lock(d => d)   => 200
let m = mutex(2.5) ⏎ m.lock(d => d)   => 2.5
fn fib(n: int) -> int { if n < 2 { return n }; if n < 12 { return fib(n - 1) + fib(n - 2) }; let a = spawn fib(n - 1); let b = fib(n - 2); return await a + b } ⏎ fib(25)   => 75025
let c = chan(4) ⏎ let t = spawn { for i in 1..6 { send(c, i) }; send(c, -1); 0 } ⏎ mut s = 0 ⏎ loop { let v = recv(c); if v < 0 { break }; s += v } ⏎ s   => 15
let t = spawn { "abc" + "d" } ⏎ len(await t)   => 4
readonly struct P { x: int } ⏎ let t = spawn { P { x: 5 } } ⏎ (await t).x   => 5
```

**Regions** (2)

```
mut total = 0 ⏎ for i in 0..1000 { region { mut b = i64_buf(1000); b[0] = i; total += b[0] } } ⏎ total   => 499500
let x = region { mut b = i64_buf(4); b[1] = 7; b[1] } ⏎ x   => 7
```

**comptime (text macros expanded before the lexer)** (4)

```
comptime fn mk(Name, T) { struct $Name { x: $T } ⏎ fn ${Name}_get(a: $Name) -> $T { return a.x } } ⏎ mk!(Vi, int) ⏎ Vi_get(Vi { x: 5 })   => 5
comptime fn sumf(T) { fn ${T}_sum(a: $T) -> int { mut s = 0; comptime for f in @fields(T) { s += a.${f.name} } ⏎ return s } } ⏎ struct P { x: int, y: int } ⏎ sumf!(P) ⏎ P_sum(P { x: 3, y: 4 })   => 7
comptime fn nm(T) { fn ${T}_nm() -> str { return @name(T) } fn ${T}_sz() -> int { return @size_of(T) } } ⏎ struct P { x: int, y: int } ⏎ nm!(P) ⏎ len(P_nm()) + P_sz()   => 17
struct P { x: int, y: int } ⏎ derive_builder!(P) ⏎ (P { x: 0, y: 0 } | P_builder() | P_with_x(7) | P_with_y(8) | P_build()).y   => 8
```

**Inline asm** (2)

```
fn f(x: int) -> int { asm("add x0, x0, #1") } ⏎ f(4)   => 5
fn lz(x: int) -> int { asm("clz x0, x0") } ⏎ lz(1)   => 63
```

**Reflection, trace, assertions** (8)

```
struct P { x: int, yy: float } ⏎ field_name<P>(1)   => yy
struct P { x: int, yy: float } ⏎ let p = P { x: 1 } ⏎ type_name(p)   => readonly P
struct P { x: int, yy: float } ⏎ size_of<P>() + field_count<P>()   => 18
let x = 5 ⏎ dbg(x + 1)   => 6
fn deep(mut p: i64_buf) -> int { return capture_pcs(p, 0, 16) } ⏎ mut p = i64_buf(16) ⏎ let n = deep(p) ⏎ mut out = u8_buf(256) ⏎ let k = symbolicate_pcs(p, 0, n, out, 0, 256) ⏎ str_from_u8(out, 0, k)   =>   at deep (line 1) ⏎   at <main> (line 1)
assert(1 == 2) ⏎ 3   => (stderr) assertion failed at line 1: 1 == 2
assert_eq(1, 2) ⏎ 3   => (stderr) assertion failed at line 1: 1, 2 / left:  1 / right: 2
panic("boom")   => (stderr) panic: boom / at <main> (line 1)
```

**Operators** (13)

```
5 & 3 == 1   => 0
mut x = 5 ⏎ x |= 2 ⏎ x   => 7
(6 ^ 3) * 100 + (1 << 4) + (-16 >> 2)   => 512
1 << 65   => 2
!0 * 10 + !5   => 10
~5   => -6
-3 % 2   => -1
(-7 / 2) * 10 + (-7 % 2)   => -31
1.0 / 0.0   => inf
let m = -9223372036854775807 - 1 ⏎ m / -1   => -9223372036854775808
1 < 2 < 3   => 1
3 > 2 > 1   => 0
9007199254740993 == 9007199254740992.0   => 1
```

**Samples of std** (8)

```
use math ⏎ let c = cross(vec3(1, 0, 0), vec3(0, 1, 0)) ⏎ c.z + dot3(c, c)   => 2
use math ⏎ let v = vec3(1, 2, 3) + vec3(1, 1, 1) * 2.0 ⏎ v.x + v.y + v.z   => 12
use json ⏎ let s = json_obj2(json_kv_int("a", 5), json_kv_str("b", "x")) ⏎ json_get_int(s, "a")   => 5
use linq ⏎ mut v = vec_new(0) ⏎ for i in 0..10 { v.push(i) } ⏎ v | where_vec((x: int) => x % 2 == 0) | select((x: int) => x * x, 0) | sum_int()   => 120
use linq ⏎ mut v = vec_new(0) ⏎ for i in 0..10 { v.push(i) } ⏎ let g = v | group_by((x: int) => x % 3, 0) ⏎ g.len()   => 3
use collections ⏎ mut s = set_new(0); s.insert(3); s.insert(3) ⏎ mut d = deque_new(0); d.push_front(1); d.push_back(2) ⏎ mut h = heap_new(0); h.push(5); h.push(2) ⏎ s.len() * 100 + d.pop_front() * 10 + h.pop()   => 112
use collections ⏎ let p = str_split("a,b,c", ",") ⏎ p.len()   => 3
use collections ⏎ mut b = i64_buf[3, 1, 2] ⏎ i64_sort(b, 3) ⏎ b[0] * 100 + b[1] * 10 + b[2]   => 123
```

**Line layout** (5)

```
let x = 1 + ⏎   2 + ⏎   3 ⏎ x   => 6
let x = 1 ⏎   + 2 ⏎   + 3 ⏎ x   => 6
let r = (0..10) ⏎   .step(3) ⏎   .len() ⏎ r   => 4
let r = (0..10) ⏎   | filter(x => x > 5) ⏎   | sum() ⏎ r   => 30
fn f() -> int { ⏎   return ⏎     5 ⏎ } ⏎ f()   => 5
```

### 1.1 What models write and v1 rejects

82 rejected programs: 32 E000, 19 E010, 15 E001, 3 E012, 3 E014, 3 E020, 1 each of E003, E022, E033, and 4 with no code. Positions are line:column.

```
1.   => E001 at 2:1
90deg   => E003 at 1:3
let a = [1, 2, 3]   => E000 at 1:9
'a'   => no code: rush-asm: compile/runtime error
let x: i32 = 1 ⏎ x   => E000 at 1:8
fn f() -> void { } ⏎ f()   => E000 at 1:11
fn f(x: int) -> int { return x } ⏎ f(2.5)   => E020 at 2:6 expected int, found float
type Id = int ⏎ 1   => E000 at 1:1
let x = 5 ⏎ x = 6   => E012 at 2:5
const N = 5 ⏎ N   => E010 at 1:1
let N = 5 ⏎ fn f() -> int { return N } ⏎ f()   => E010 at 2:24
fn f(a: int, b: int) -> int { return a - b } ⏎ f(b: 1, a: 5)   => E010 at 2:3
fn inc(x: int) -> int { return x + 1 } ⏎ let f = inc ⏎ f(1)   => E010 at 2:9
fn inc(x: int) -> int { return x + 1 } ⏎ fn ap(f: fn(int) -> int, x: int) -> int { return f(x) } ⏎ ap(inc, 1)   => E010 at 3:4
fn f() -> int { fn g() -> int { return 1 } return g() } ⏎ f()   => E010 at 1:51
fn f(x: int) -> int { return 1 } ⏎ fn f(x: float) -> int { return 2 } ⏎ f(1)   => E014 at 2:4
fn f(a: int, b: int, c: int, d: int, e: int, g: int, h: int, i: int, j: int) -> int { return a+b+c+d+e+g+h+i+j } ⏎ f(1,2,3,4,5,6,7,8,9)   => E010 at 2:19
trait A { fn a(self) -> int } ⏎ fn f<T>(x: T) -> int where T: A { return x.a() } ⏎ 1   => E010 at 2:22
struct Box<T> { v: T } ⏎ fn f(b: Box<Box<int>>, k: int) -> int { return b.v.v + k } ⏎ f(Box { v: Box { v: 3 } }, 1)   => E000 at 2:24
struct Box<T> { v: T } ⏎ struct S { b: Box<Box<int>>, k: int } ⏎ S { b: Box { v: Box { v: 3 } }, k: 1 }.k   => E000 at 2:30
trait Name { fn dbl(self) -> int } ⏎ impl Name for int { fn dbl(self) -> int { return self * 2 } } ⏎ 5.dbl()   => E000 at 2:19
struct S { n: int } ⏎ impl S { fn make(n: int) -> S { return S { n: n } } } ⏎ S.make(3).n   => E010 at 3:1
struct S { n: int } ⏎ impl S { fn make(n: int) -> S { return S { n: n } } } ⏎ S::make(3).n   => E001 at 3:3
trait Name { fn a(self) -> int } ⏎ struct S { n: int } ⏎ impl Name for S { } ⏎ 1   => E000 at 4:1
enum Color { Red, Green } ⏎ let c = Color::Green ⏎ 1   => E010 at 2:9
enum Shape { Rect(float, float) } ⏎ 1   => E000 at 1:24
enum Shape { Rect { w: float, h: float } } ⏎ 1   => E001 at 1:19
enum Code { Ok = 200, Bad = 400 } ⏎ 1   => E001 at 1:16
enum Shape { Dot, Rect({ w: int, h: int }) } ⏎ let s = Shape.Rect({ w: 2, h: 3 }) ⏎ match s { Dot => 0, Rect({ w, h }) => w * h }   => E000 at 3:26
enum E { A, B } ⏎ match E.A { A => 1 }   => E000 at 3:1
enum E { A, B, C } ⏎ match E.C { A | B => 1, C => 2 }   => E001 at 2:15
enum E { A(int), B } ⏎ match E.A(5) { A(n) if n > 3 => 1, _ => 2 }   => E001 at 2:21
match "a" { "a" => 1, _ => 2 }   => E000 at 1:11
match (1, 2) { (1, x) => x, _ => 0 }   => E000 at 1:14
enum Opt { None, Some(int) } ⏎ mut o = Opt.Some(4) ⏎ while let Some(x) = o { o = Opt.None } ⏎ 1   => E000 at 3:7
struct P { x: int, s: str } ⏎ P { x: 1 }.x   => E022 at 2:10
struct P { x: int, y: int = 5 } ⏎ 0   => E001 at 1:27
struct P { x: int } ⏎ impl P { fn inc(mut self) -> int { self.x += 1; return self.x } } ⏎ let p = P { x: 4 } ⏎ p.inc()   => E020 at 4:7 expected int, found readonly P
struct P { x: int } ⏎ impl P { fn conv<T>(self, a: T) -> T { return a } } ⏎ P { x: 1 }.conv(5)   => E000 at 2:17
readonly struct P { x: int } ⏎ mut p = P { x: 1 } ⏎ p.x = 2   => E000 at 3:5
struct P { readonly id: int, v: int } ⏎ mut p = P { id: 1, v: 2 } ⏎ p.v = 5 ⏎ p.id = 7   => E000 at 4:6
struct A { b: i64_buf } ⏎ let a = A { b: i64_buf(2) } ⏎ a.b[0] = 1   => E012 at 3:2
let t = (1, (2, 3)) ⏎ t.1.0 + t.1.1   => E001 at 2:3
mut t = (1, 2) ⏎ t.0 = 5 ⏎ t.0   => E000 at 2:5
fn f(r: { x: int, y: int }) -> int { return r.x } ⏎ f({ y: 1, x: 5 })   => E020 at 2:17 expected unknown, found unknown
let f = (a: int, b: int, c: int) => a + b + c ⏎ f(1, 2, 3)   => E010 at 1:10
let f = x => x + 1 ⏎ f(1)   => E010 at 1:9
mut n = 0 ⏎ let f = () => { n += 1; return n } ⏎ f()   => E012 at 2:22
let f: fn(int) -> int = (n: int) => { if n < 2 { return 1 }; return n * f(n - 1) } ⏎ f(5)   => E010 at 1:73
struct P { x: int } ⏎ mut a = array(2, P { x: 1 }) ⏎ a[0].x = 5 ⏎ a[0].x + a[1].x   => E000 at 3:8
let a = array(2, i64_buf(2))   => E010 at 1:27
let a = array(2, array(2, 0))   => E010 at 1:28
mut b = i64_buf(1) ⏎ b.push(1)   => E010 at 2:3
str(5)   => E010 at 1:1
mut b = u8_buf(32) ⏎ let n = io_shortest(b, 0, 2.5) ⏎ str_from_u8(b, 0, n)   => E010 at 2:9
mut t = 0 ⏎ for c in "abc" { t += c } ⏎ t   => E000 at 2:16
let v = loop { break 5 } ⏎ v   => E000 at 1:9
mut s = 0 ⏎ for i, x in i64_buf[3, 4, 5] { s += i * x } ⏎ s   => E001 at 2:6
mut s = 0 ⏎ for (i, x) in i64_buf[3, 4, 5] { s += i * x } ⏎ s   => E001 at 2:5
let c = chan(8) ⏎ send(c, 1); send(c, 2); close(c) ⏎ mut s = 0 ⏎ for x in c { s += x } ⏎ s   => E000 at 4:12
let a = if true 1 else 2 ⏎ a   => E001 at 1:17
let a = true ? 1 : 2 ⏎ a   => E000 at 1:16
mut i = 0 ⏎ while (i < 3) { i++ } ⏎ i   => E000 at 2:19
mut i = 0 ⏎ i++ ⏎ i   => E000 at 2:3
(5 in 0..10) * 10 + (15 in 0..10)   => E001 at 1:4
"ell" in "hello"   => E000 at 1:7
let c = atomic_i64(0) ⏎ scope { spawn { c.add(1) }; spawn { c.add(2) } } ⏎ c.load()   => E033 at 2:48
5 | 2   => E000 at 1:5
2 ** 3   => E000 at 1:4
use result ⏎ let o = Option<int>.None ⏎ o ?? 5   => E000 at 3:4
(0..5) | any(x => x == 3)   => E001 at 1:14
let b = i64_buf[1, 2, 3] ⏎ b | sum()   => E000 at 2:8
mut a = array(2, "a") ⏎ a[0] += "x"   => E000 at 3:1
struct Box<T> { v: T } ⏎ fn f<T>(mut x: T, n: int) -> int { if n == 0 { return 0 }; return f(Box<T> { v: x }, n - 1) } ⏎ f(1, 5)   => E000 at 2:76
let type = 5 ⏎ type   => E001 at 1:5
use collections ⏎ fn vec_new(x: int) -> int { return x } ⏎ vec_new(1)   => E014 at 2:4
use collections ⏎ struct Vec { x: int } ⏎ 1   => E014 at 2:8
let имя = 5 ⏎ имя   => no code: rush-asm: compile/runtime error
use result ⏎ let o = Option.Some(3) ⏎ let Option.Some(x) = o else { return 0 } ⏎ x   => E001 at 3:11
#[inline] ⏎ fn f() -> int { return 1 } ⏎ f()   => no code: rush-asm: compile/runtime error
unsafe { 1 }   => E010 at 1:1
use collections.{Vec} ⏎ 1   => no code: rush-asm: expected use math, collections, json, result or linq on its 
```

## 2. Semantic hazards

Each listing was run; `=>` is the output. "accepted" means exit status 0 and no message.

### 2.1 Use after region reset (memory unsafety in safe code)

The escape rule is: the last value of a `region` block must be int or float (`jit/regions.inc:54`), and a direct store into a variable of an outer region is refused (`jit/assignment.inc:796`). Calls are not analysed, so anything a callee stores survives.

```
struct H { b: i64_buf } ⏎ impl H { fn grow(mut self) -> int { self.b = i64_buf(16); self.b[0] = 42; return 0 } }
mut h = H { b: i64_buf(1) } ⏎ region { h.grow(); 0 }
region { mut z = i64_buf(256); for i in 0..256 { z[i] = -1 }; 0 } ⏎ h.b[0]            => 0      (42 without the region)

use collections ⏎ mut v = vec_new(0) ⏎ region { for i in 0..1000 { v.push(i) } } ⏎ region { mut z = i64_buf(4000); for i in 0..4000 { z[i] = -1 } }
mut s = 0 ⏎ for i in 0..1000 { s += v[i] } ⏎ s                                         => SIGSEGV   (499500 without the region)

use collections ⏎ mut m = map_new(0, 0) ⏎ region { for i in 0..1000 { m.insert(i, i) }; 0 } ⏎ region { ...fill 8000 cells with -1... }
mut s = 0 ⏎ for i in 0..1000 { s += m.get(i) } ⏎ s                                     => 0         (499500 without the region)

struct H { b: i64_buf } ⏎ impl H { fn grow(mut self, n: int) -> int { self.b = i64_buf(n); return 0 } }
struct Fake { a: int, b: int, c: int, d: int } ⏎ fn mk(a: int) -> Fake { return Fake { a: a, b: a, c: a, d: a } }
mut h = H { b: i64_buf(1) } ⏎ region { h.grow(4); 0 }
region { mut f = mk(1099511627776); len(h.b) + f.a * 0 }                               => 1099511627776   (forged length; also under --code-mode)
region { mut f = mk(1099511627776); h.b[100000000] + f.a * 0 }                         => SIGSEGV
```

`push`, `insert`, every growable container and every setter are affected. Manual regions have the same hole by design: `io_region(34)`, build `"secret" + "!"`, `io_reset(34)`, build `"PUBLIC" + "?"`, and the first string now reads `PUBLIC?` (`io_builtins.inc:52-57`). `--code-mode` refuses `asm` and `io_*`, stops endless loops with `{"ok":false,"error":"timeout"}`, but this hole is an out of bounds read and write primitive inside it, and a crash there produces no JSON at all (exit 139, empty output).

### 2.2 Aliases the move checker does not see

`let q = p` moves a struct, buffer or array. Passing an argument only lends it, but the callee may keep it. E031 compares variable names only (`jit/primary.inc:649`, `pipe.inc:565`, `jit/parallel_loops.inc:538`).

```
struct H { b: i64_buf } ⏎ fn keep(mut b: i64_buf) -> H { return H { b } } ⏎ mut b = i64_buf(1) ⏎ mut h = keep(b) ⏎ h.b[0] = 9 ⏎ b[0]     => 9
struct P { x: int } ⏎ struct H { p: P } ⏎ fn hold(mut p: P) -> H { return H { p } } ⏎ mut p = P { x: 1 } ⏎ mut h1 = hold(p) ⏎ mut h2 = hold(p) ⏎ h1.p.x = 50 ⏎ h2.p.x  => 50
struct P { x: int } ⏎ struct Q { p: P } ⏎ mut q = Q { p: P { x: 1 } } ⏎ mut r = q.p ⏎ r.x = 50 ⏎ q.p.x                  => 50   (a field is never moved out)
fn f(mut a: i64_buf, mut b: i64_buf) -> int { a[1] = 1; b[0] = 2; return a[1] } ⏎ mut b = i64_buf(4) ⏎ f(b[0..2], b[1..3])   => 2    (f(b, b) is E031)
struct H { b: i64_buf } ⏎ fn f(mut a: i64_buf, mut b: i64_buf) -> int { a[0] = 1; b[0] = 2; return a[0] } ⏎ mut h = H { b: i64_buf(1) } ⏎ f(h.b, h.b)   => 2
struct P { x: int } ⏎ mut a = array(3, P { x: 1 }) ⏎ mut p = a[0] ⏎ p.x = 9 ⏎ a[1].x                                  => 9    (array(n, struct) repeats one object)
struct P { x: int } ⏎ mut a = array(2, P { x: 7 }) ⏎ mut p = a[99] ⏎ p.x = 1000 ⏎ a[0].x                                                   => 1000 (an out of range read hands out a live, writable object)
mut b = i64_buf[1, 1, 1, 1] ⏎ mut s = 0 ⏎ for x in b { s += x; b[3] = 50 } ⏎ s                                        => 53
use collections ⏎ mut m = map_new(0, 0) ⏎ for i in 0..10 { m.insert(i, i) } ⏎ mut n = 0 ⏎ for e in m { m.insert(100 + e.key, 1); n += 1 } ⏎ n * 1000 + m.len()   => 11021  (11 steps over 10 entries)
```

### 2.3 Data races

Direct captures are safe: a `mut` buffer moves into the task, a `mut` scalar is copied, `par_for` refuses writes to captured variables (E012), and a second task using the moved name fails. Every alias of 2.2 defeats that.

```
mut b = i64_buf(1) ⏎ mut h1 = keep(b) ⏎ mut h2 = keep(b)
let t1 = spawn { for i in 0..1000000 { h1.b[0] = h1.b[0] + 1 }; 0 } ⏎ let t2 = spawn { ...same with h2... } ⏎ await t1 + await t2 ⏎ b[0] == 2000000      => 0
mut b = i64_buf(4) ⏎ mut s = b[0..4] ⏎ let t1 = spawn { for i in 0..1000000 { s[0] = s[0] + 1 }; 0 } ⏎ for i in 0..1000000 { b[0] = b[0] + 1 } ⏎ await t1 ⏎ b[0] < 2000000   => 1
two holders of one Vec, 100000 pushes in each task, v.len() == 200000                                                          => 0
let m = mutex(0) ⏎ m.lock(d => { m.lock(e => { e += 1 }); d += 1 })                                                           => hangs
let c = chan(1) ⏎ recv(c)                                                                                                     => hangs, no deadlock report
let t = spawn { panic("inside"); 1 } ⏎ 3      => 3, exit 0 (a task that is not awaited may die unseen; awaited, it ends the process)
```

### 2.4 Silent wrong values

```
let b = i64_buf[1, 2, 3] ⏎ b[3] + b[1000000] + b[-1]                                           => 0
mut b = i64_buf(3) ⏎ b[3] = 99; b[-1] = 99; b[1000000] = 99 ⏎ b[0] + b[1] + b[2]                => 0
let b = i64_buf[10, 20, 30] ⏎ mut s = 0 ⏎ for i in 1..=len(b) { s += b[i] } ⏎ s                 => 50     (off by one)
sum of f64_buf[1, 2, 3] with a caller's n = 5, divided by 5                                     => 1.2    (a wrong length parameter)
mut a = array(3, 7) ⏎ a[0] = 1; a[1] = 1; a[2] = 1 ⏎ a[5]                                       => 7      (T[] returns the creation value)
len(i64_buf(1000000000000)) , len(array(100000000, 1)) , len(i64_buf(-5))                       => 0, 0, 0 (failed allocation = empty buffer, all later writes vanish)
"abc"[10] , i64_buf[1, 2, 3][^7]                                                                => 0, 0
v.pop() on an empty Vec, v[10], m.get(missing), (0..0) | min() , (0..0) | first(), json_get_int("{}", "a")     => 0 each
let c = chan(2) ⏎ send(c, 0); close(c) ⏎ recv(c) * 10 + recv(c)                                 => 0      (a real 0 and "closed" look the same)
let c = chan(2) ⏎ send(c, -1) ⏎ try_recv(c) * 10 + try_recv(c)                                  => -11    (a real -1 and "empty" look the same)
9223372036854775807 + 1 , 4294967296 * 4294967296 , factorial(25)                               => -9223372036854775808 , 0 , 7034535277573963776
18_446_744_073_709_551_658 , 0x1_FFFF_FFFF_FFFF_FFFF                                            => 42 , -1 (literals wrap, lexer.S:390, 492)
1 << 64 , 1 << -1 , -9223372036854775808 / -1                                                   => 1 , -9223372036854775808 , -9223372036854775808
int(1e300) , int(0.0 / 0.0)                                                                     => 9223372036854775807 , 0
match 7 { 0 => 1, 1 => 2 }                                                                      => 0      (a match on int need not be exhaustive; on an enum it must be)
(0..10).step(0) , (10..0).step(-3)                                                              => empty loops
```

The asymmetry matters: integer division by zero stops the program (`runtime error: integer division by zero`, no line), an index error does not.

### 2.5 Garbage values

```
fn f(x: int) -> int { if x > 0 { return 1 } } ⏎ f(-7)                       => -7     (the argument register; no error)
let a = 10 ⏎ let x = if a < 5 { 77 } ⏎ x                                    => 10     (left operand of the comparison)
let a = 10 ⏎ let f = a < 5 ⏎ let x = if f { 77 } ⏎ x                        => 0      (same meaning, other value)
fn f(a: int) -> int { return if a > 10 { 1 } } ⏎ f(5)                       => 5
```

`jit/conditional.inc:123` still says "false condition leaves integer zero"; fusing compare and branch broke that invariant. With `-> str`, `-> P` or a float `if` the same mistake is an E020 or E000, so int, the most common type, is the unprotected one.

### 2.6 Null references

Omitting a struct, enum or delegate field compiles (omitted buffers and strings are E022); every use then kills the process with SIGSEGV and no message, also in generic code.

```
struct Node { v: int, next: Node } ⏎ let n = Node { v: 1 } ⏎ n.next.v                                        => SIGSEGV
enum E { A, B(int) } ⏎ struct P { x: int, e: E } ⏎ let p = P { x: 1 } ⏎ match p.e { A => 1, B(n) => 2 }        => SIGSEGV
struct A { z: int } ⏎ struct B<T> { v: T } ⏎ fn zero<T>() -> B<T> { return B<T> { } } ⏎ zero<A>().v.z          => SIGSEGV
```

### 2.7 Scope is flat per function

One table per function (`jit/symbols.inc:6-60`). A `let` of the same type inside a branch, loop, `match` or `if let` is an assignment to the outer variable, even when that one is immutable.

```
let x = 1 ⏎ if true { let x = 2 } ⏎ x                                                        => 2
let x = 1 ⏎ if true { mut x = 5; x += 1 } ⏎ x                                                => 6      (an immutable binding changed)
let x = 1 ⏎ if true { let x = "s" } ⏎ x                                                      => 1      (another type makes a new variable)
fn f(n: int) -> int { if n > 0 { let n = 100 }; return n } ⏎ f(5)                            => 100
let v = 1 ⏎ match O.S(9) { S(v) => 0, N => 0 } ⏎ v      (enum O { N, S(int) })               => 9      (a pattern overwrites the outer name)
mut i = 100 ⏎ for i in 0..3 { } ⏎ i                                                          => 3
if false { let q = 5 } ⏎ q                                                                   => E015   (this case is caught, and the message is good)
```

A lambda body has its own scope. A `match` arm needs new names in every arm of a function, or it reuses the same slot.

### 2.8 Types that do not hold

```
let c = chan(2) ⏎ send(c, 1.5) ⏎ recv(c)              => 4609434218613702656   (channels are untyped 64-bit cells)
let c = chan(2) ⏎ send(c, "abc") ⏎ recv(c)            => 4411085448            (an address; struct, buffer and chan are accepted too)
mut b = i64_buf(1) ⏎ b[0] = "abc" ⏎ b[0]              => 4418769544            (an address stored as a number)
let b: bool = 5 ⏎ (b == true) * 10 + (if b { 1 } else { 0 })     => 1          (true and not equal to true)
mut x = 1 ⏎ if x = 5 { x } else { -1 }                => 5                     (assignment is an expression and a condition)
if "" { 1 } else { 0 } , if i64_buf(0) { 1 } else { 0 }          => 1 , 1      (references are truthy even when empty)
let x = 6 ⏎ if x & 1 == 0 { 1 } else { 0 }            => 0                     (parsed as x & (1 == 0))
3 > 2 > 1                                             => 0
"a" < "b" , "a" == u8_buf(1) , P { x: 1 } == 5 , "a" && "b"      => 0 , 0 , 0 , 1
P { x: 1 } == P { x: 1 } , (1, 2) == (1, 2) , E.A == E.A         => 0 , 0 , 0  (identity; no warning)
P { x: 1 } , (1, 2) , i64_buf[1, 2] , int(E.B)        => 4341074752 ...        (addresses, different in every run)
5.5 % 2.0                                             => E020 "expected `float`, found `float`"
```

### 2.9 Line joining

A statement ends only where the next token cannot continue it, so a line starting with `(` or `-` joins the line above. This hit two of my own test programs by accident.

```
mut x = 10 ⏎ let y = 3 ⏎ x = 5 ⏎ -y ⏎ x                 => 2       (x = 5 - y)
let g = 7 ⏎ let r = g ⏎ (1 + 2)                          => E010 at g   (parsed as the call g(1 + 2))
```

### 2.10 Floating point

```
let a = 0.1 ⏎ mut u = -1.0 ⏎ u = u + a * 10.0           => 5.55e-17   (fused once)
let a = 0.1 ⏎ mut s = -1.0 ⏎ s += a * 10.0              => 0          (rounded twice: a refactoring changes the result)
let a = 1.1 ⏎ let c = a * a ⏎ c - a * a                 => -0         (not zero, printed with 6 decimals)
sum of 1/i over 3,000,000 values: sequential == par(4, 65536)    => 0          (different, but the same on every run and for grain 10000)
0.1 + 0.2 , 1e-7 , 1.0 / 3.0 as program results          => 0.3 , 0 , 0.333333
io_shortest of 20.0 , 100.0 , 1234567.0                  => 2e+01 , 1e+02 , 1234567
int passed where float is expected: 9007199254740993     => 9007199254740992, no message
fn avg(a: int, b: int) -> float { return (a + b) / 2 } ⏎ avg(1, 2)           => 1
```

### 2.11 Text

`\n`, `\t`, `\"` keep the backslash: `len("a\nb")` is 4 (`lexer/quoted.inc`, "Only an unescaped quote ends it"). A literal can never contain a bare quote. No char literal, no interpolation (`"x = {x}"` prints itself), no `str(5)`, no `print`. `'a'`, `` ` ``, `@`, `#`, `$` or a non-ASCII letter outside a string end the compile with `rush-asm: compile/runtime error` and no position (`lexer/punctuation.inc:41`).

### 2.12 Checks that are missing

```
fn bad<T>(x: T) -> int { return x.no_such_field + undefined_fn(x) } ⏎ 1       => 1    (generic bodies are not checked until used)
fn bad(x) { return no_such_thing(x) } ⏎ 1                                    => 1
use result ⏎ fn p(x: int) -> Result<int, str> { return Result.Err("bad") } ⏎ p(1) ⏎ 3   => 3   (ignored error, silent)
```

A position after a `comptime` macro is a position in the expanded text: an error on line 10 is reported at line 13, one on line 4 after `derive_builder!` at line 11. A panic names the line of the function, not of the statement (`panic` on line 5 of main says `at <main> (line 1)`); a division by zero names nothing; a stack overflow is SIGSEGV.

### 2.13 What an abstraction costs (instructions and cycles per iteration, 20 M iterations, minimum of 3, load 20)

| loop body | instr | cycles |
|---|---|---|
| `s += b[i & 1023]`, i64_buf or T[] or str | 8.0 | 1.1 |
| `s += v[i & 1023]`, Vec | 60.2 | 7.1 |
| call of a small function (inlined) | 5.0 | 1.2 |
| closure `g.call(i)` / delegate `g(i)` | 40.0 / 43.0 | 11.6 / 11.1 |
| `dyn` method | 33.0 | 6.5 |
| `match` on int, 4 arms / the same `if` chain | 27.8 / 13.0 | 3.5 / 4.0 |
| `match` on an enum value from an array | 34.5 | 5.3 |
| `Option` built and unwrapped, plus 16 bytes leaked | 114.4 | 20.2 |
| struct literal used locally | 4.0 | 1.0 |
| `atomic.add` | 13.0 | 7.3 |
| `filter` + `map` + `sum` over a range | 19.5 | 2.5 |

Memory: 10 M structs returned from a function hold 160 MB, 10 M `Option` values 160 MB, 20,000 string appends 202 MB, 200,000 buffers of 8 KB 1.6 GB (2 MB with `region`). A leaking program is the default program.

## 3. Hard limits

Found by binary search over generated programs (`limits/l1.py` to `l6.py`); the last value that works is given. **Only the nesting limit has its own message (E002).** "E000" is `compilation failed ... check syntax, types, and mutability around the highlighted token`, so an author who hits a limit is told to look for a mistake in a correct line.

### 3.1 No limit found

Source text 162 MB, comment 60 MB, string literal 30 MB, identifier 5 MB, 1,368,997 lines, `else if` chain 3,000, chained calls 3,000, pipes to functions 30,000, struct literal nesting 400, 2,000 spawns in one `scope`, 1,000,000 live tasks (0.68 s), 100,000 tasks blocked on one channel (0.38 s).

### 3.2 Per function

| what | last ok | next one gives | where |
|---|---|---|---|
| locals, hidden ones included | 64 | E000 at the next line | `jit/data.inc:85`; masks in `jit/symbols.inc:62` |
| sequential `for i in 0..n`, same counter / new counter each time | 62 / 31 | E000 | one hidden slot per loop, never reused |
| sequential `for x in buf` | 20 | E000 | 3 slots each |
| sequential `for x in vec` | 61 | E000 | |
| sequential `match` with a payload, `if let`, tuple destructuring (same names) | 60, 60, 61 | E000 | |
| sequential `match` on int / unit enum / `?` | 126 / 124 / 127 | E000 | 128 return patches |
| `return` statements | 128 | E000 | `defs.inc:143` |
| parameters, `self` included | 8 | E010 "undefined identifier" at the ninth argument of the call | |
| `break` / `continue` in one loop | 32 / 32 | E000 | |
| nested `for` / nested `while` | 31 / 63 | E000 | |
| arms of a `match` | 26 | E000 | `enum.inc:1041`, `enum.inc:1251` |
| elements of a buffer literal | 4,095 | E000 | `jit/primary.inc:463` |
| pipeline stages | 8 | E000 | |
| captures: `spawn` / closure / pipeline and `par_for` | 4 / 8 / 31 | E032 / E010 "did you mean `v0`?" / E010 | `jit/tasks.inc:535` |
| arguments of `spawn f(...)` | 4 | E000 | `jit/tasks.inc:269` |
| closure parameters / delegate parameters | 2 / 4 | E010 / E000 | |
| `region` nesting / `scope` nesting | 16 / 16 | **E030 "value cannot escape" / E033 "unawaited Task"**, both false | `jit/regions.inc:13` |
| nested parentheses / calls | 10,125 / 10,327 | E002 "nesting too deep", help "split the expression" | `jit/guards.inc:60` |
| terms in one sum of variables | 16,380 | E000 | main code region |

### 3.3 Per program

| what | last ok | next one gives | where |
|---|---|---|---|
| functions, methods included | 8,192 | E000 | `jit/data.inc:60` |
| structs + enums + tuples + records + closures + generic instances together | 512 | E000 (the 513th closure in a program fails) | `jit/data.inc:96` |
| generic structs; one instance each of a generic struct over n structs | 256; 256 | E000 | `jit/data.inc:240` |
| fields of a struct / tuple size / record size | 32 / 8 / 8 | E000 | `jit/data.inc:107` |
| variants of an enum | 32 | E000 | |
| type parameters | 8 | E000 | |
| traits / methods in a trait / impls | 64 / 15 / 256 | E000 | `traits.inc:3`, `:5`, `:37` |
| comptime macros | 124 + 4 built in | no message | `comptime.S:63` |
| digits of a float literal | 61 after `0.` | no message | |
| code of top-level statements | 256 KiB: 16,379 `x += 1`, 21,839 calls, 5,459 string appends, 9,359 string literals | E000 | `jit/data.inc:263` |
| code of all functions | 16 MiB: 1.37 M statements | E000 | `jit/data.inc:264` |

### 3.4 At run time

| what | last ok | next one gives |
|---|---|---|
| recursion on the main thread | 87,126 small frames (58,084 with 5 parameters) | SIGSEGV, no message |
| recursion in a task that runs on its own fiber (after a blocking `recv`, or spawned in a `scope`) | **1,362 small frames** (128 KiB stack, `defs.inc:57-59`) | SIGBUS, no message |
| `i64_buf` / `u8_buf` | 134,217,724 / 1,073,741,792 elements (1 GiB) | a buffer of length 0, silently |
| `array(n, x)` | 33,554,432 | an array of length 0, silently |
| channel capacity | 65,536 (rounded up to a power of two, at least 2) | silently clamped to 65,536 |

The three numbers that will stop a large program first are 64 slots per function, 26 match arms (a tokenizer or an instruction set does not fit in one `match`) and 512 types shared by all closures and generic instances.

## 4. Model-author experiment

### 4.1 Cold: README.md and docs/STDLIB.md only

15 programs of 57 to 87 lines (1,011 lines in all) were written before any was compiled and frozen in `author/first/`. Then each was repaired from the diagnostics alone; every attempt and its exact output is in `author/log/NAME.N.r` and `.log`. Final results were checked against Python or by hand (fib(200) = 280571172992510140037611932413038677189525, channel sum 333,833,500, matrix 20 14 / 56 41, glider back at its origin after 32 generations, ...).

First attempts that worked: **0 of 15**. Attempts needed: 74 in total, mean 4.9, worst 9. Lessons carried over from one program to the next, so a cold author does worse on each.

| program | attempts | what failed, in order (diagnostic) | did the message say what to do? |
|---|---|---|---|
| 01 JSON tokenizer | 7 | char literals `'{'` (no diagnostic); `Vec::new()` (E010 "did you mean `len`?"); `Token::LBrace` (E010 "did you mean `tokens`?"); `parse_float` (E010); `print` (E010 "did you mean `front`?"); panic because `\"` is not decoded | no, 6 times |
| 02 word count | 6 | `Map::new()` (E010 "did you mean `cap`?"); `.unwrap_or` on `Map.get`, which returns the value itself (E010); `print` (E010); `for (word, count) in counts` (E001); `Vec` of an ordinary struct (no diagnostic) | no |
| 03 matrix product | 3 | `str(x)` (E010); int where str is expected (E020 with both types) | the second one, yes |
| 04 string builder | 8 | `StringBuilder::new`, then `StringBuilder.new` (E010); write through `let` (E012); bare `return` in a function without a return type, error shown at the next method (E020); `print`; `str(buf[0..n])` (E010); `\n` printed as two characters | E012 yes |
| 05 quicksort | 3 | buffer parameter without `mut` (E012); `print` | E012 yes |
| 06 binary tree | 9 | `Node(int, Tree, Tree)` (E000); `[50, 30]` (E000); payload is readonly (E020 without types, twice; then `Tree` against `readonly Tree`); `print`; `max` (E010); `=> return false,` (E000) | no |
| 07 generic stack | 2 | `Stack::new()` (E010 "did you mean `back`?") | no |
| 08 trait shapes | 5 | `print`; `Vec::new()` ("did you mean `Vec2`?"); `push(c)` with a `let` value (E000 at the receiver, twice) | no |
| 09 closures | 5 | `x => x + n` (E010 at `x`); `print`; writing a captured `mut` (E012 "declare with `mut`", it already was); `.filter` on Vec (E010) | no |
| 10 result errors | 5 | missing trait method (E000 at the next item); `Map::new()`; `match` on a str (E000); unqualified `Ok(...)` (E010) | no |
| 11 channel pipeline | 3 | `channel(...)` (E010); hang, because `recv` on a closed channel returns 0 | no |
| 12 CSV parser | 5 | char literals (no diagnostic); `print`; `Vec<Vec<str>>,` (E000 at the next parameter); `Vec<Vec<str>>` not readable (no diagnostic) | no |
| 13 LRU cache | 3 | `LruCache::new`; `Vec` of an ordinary struct (no diagnostic) | no |
| 14 big integer addition | 7 | `const` (E010); `max` (E010); top-level `let` used in a function (E010); `y = next` in a loop (E000, three times) | no |
| 15 game of life | 3 | method that writes needs `mut self` (E012); `print` | E012 yes |

### 4.2 Failure categories

| diagnostic | failed attempts | | root cause | failed attempts |
|---|---|---|---|---|
| E010 undefined identifier | 30 | | readonly, mut and move rules | 12 |
| E000 compilation failed | 11 | | constructor and variant syntax (`T::new`, `T.new`, `T::V`, bare `Ok`) | 10 |
| none at all | 5 | | no `print` | 9 |
| E020 type mismatch | 5 | | grammar gaps (tuple in `for`, several payloads, `return` in an arm, untyped lambda, `>>,`, implicit return, `const`, top-level `let`) | 9 |
| E012 immutable | 4 | | missing std names (`str`, `max`, `parse_float`, `.filter`, `channel`) | 8 |
| E001 syntax | 1 | | literals (char, escapes, arrays) | 5 |
| run time: panic, wrong output, hang | 3 | | `Vec` of ordinary structs cannot be read | 3 |
| **total** | **59** | | zero or minus one instead of `Option` | 3 |

Only 4 of 59 messages told the author what to change. 41 of 59 failures (constructors, `print`, std names, literals, grammar gaps) are ordinary habits from Rust, Swift, Python and TypeScript that a grammar can accept or a message can name.

### 4.3 Why the diagnostics fail

- **One error per run** and no tree: the first rejected token ends the compile, so each independent cause costs a round.
- 58 reject sites carry no code (`RUSH_REJECT`), 70 carry one; everything without a code prints E000. In my 239 failing probe programs 60 were E000 and 68 were E010.
- E010 covers misspelling, use after move (`jit/primary.inc:615`), wrong number of arguments, `::`, a missing `--io`, the ninth parameter and the ninth closure capture. E011 "use of moved value" has one site and appeared only for `a += b`; E021 "wrong number of arguments" has one site, used by `op_*` methods only (`impl.inc:516`).
- "did you mean" picks the nearest name within two edits from locals, functions and types: `Vec::new` suggests `len`.
- The position is dropped when the token is not in the user's buffer (`diagnostics.inc:560`), so every error inside std generics, and every lexer error, prints only `rush-asm: compile/runtime error`. With `--error-format json` stdout and stderr are both empty and the exit status is 1: a tool sees nothing.
- `mut self` called through `let` says "expected `int`, found `readonly P`"; records and tuples print as "expected `unknown`, found `unknown`".
- JSON errors have code, line, column, bytes, message, help, token, expected, got, suggestion. They have no second position (where it was moved, declared or bounded) and no replacement text.

### 4.4 Warm: the cheat sheet of section 5

Eight new programs (54 to 107 lines, 538 in all, `cheat/first/`): expression parser with `Result` and `?`, Dijkstra with a heap, word histogram, stack machine, parallel Mandelbrot, bank with `Map` and an enum of commands, Gaussian elimination, channel pipeline with three workers. **8 of 8 compiled and ran correctly at the first attempt**; Dijkstra 221, Collatz 261 and 849,666, Mandelbrot 319 points, histogram and average 4.55 agree with Python, the others with a hand calculation. Bias: the author of the cheat sheet wrote them, so take it as an upper bound. It still shows that the distance between 0% and a working author is one page of text, which the compiler itself could print.

## 5. Cheat sheet for writing a large v1 program (61 lines; the first 58 were used in 4.4)

```text
RUN      build/rush --io f.r | --check f.r | --error-format json f.r | -e 'code'. AOT: rush --emit-asm f.r > f.s
OUTPUT   There is no print. The value of the last top-level statement is printed (floats with 6 decimals, objects as addresses).
         End a program that prints for itself with "" as the last line.
  fn out(s: str) { let n = len(s); mut b = u8_buf(n + 1); u8_write_str(b, 0, s); b[n] = 10; io_write(1, b, 0, n + 1); 0 }
  fn istr(v: int) -> str { mut b = u8_buf(24); let n = u8_write_int(b, 0, v); return str_from_u8(b, 0, n) }
  fn fstr(v: float) -> str { mut b = u8_buf(40); let n = io_shortest(b, 0, v); return str_from_u8(b, 0, n) }
FILES    io_open(path, 0 read | 5 write+create) -> fd or -errno; io_read(fd, b, off, n); io_write(fd, b, off, n); io_close(fd)
         io_arg(i), io_argc(), io_env(name), io_now_ms(). All need --io, else E010.
TYPES    int (i64, wraps), float (f64), bool = int, str (bytes, immutable), i64_buf f64_buf f32_buf u8_buf, T[], enum, struct,
         (A, B) tuples of 2..8, { x: int } records up to 8 fields, fn(A) -> R, dyn Trait, Vec<T>, Map<K, V>, Option<T>, Result<T, E>.
         No i32, char, usize, void, alias, const, static. A function sees no top-level variables: pass them or write a function.
TEXT     No escapes: "\n" is two bytes. Newline byte 10, quote 34, backslash 92 go through u8_buf + str_from_u8.
         s[i] is a byte, s[a..b] a slice, s[^1] last byte, a + b, a == b. a < b compiles and is always 0. No s.method(): str_trim(s).
         'x' is not a literal: write the number. A bad character anywhere (' ` @ # $) fails with no message at all.
NAMES    let = deep read-only, mut = writable. A same-type let in a branch or loop assigns the OUTER variable: use new names.
         Do not start a line with ( or -: it continues the line above. End the line above with ;
FUNCS    fn f(a: int, mut b: i64_buf, c: int = 1) -> int { ... }. At most 8 parameters with self. No named arguments, overloads,
         nested functions, functions as values. Always end with return: a path without it returns garbage, with no error.
         mut on a parameter is needed to write into a buffer, struct or Vec, to store it, to return it. The caller must hold mut too.
STRUCT   struct P { x: int }  is a reference: let q = p moves p (later use = E010 "undefined"). f(p) lends it.
         readonly struct P { x: int }  is a value: copies freely, no field writes, rebuild with P { ..p, x: 5 }. Prefer it.
         Give every field a value. A left out number is 0, a left out struct or enum is null and crashes with signal 11.
METHODS  impl P { fn norm(self) -> int {...} fn push(mut self, v: int) -> int {...} }. No P.new(): write fn p_new() -> P.
ENUM     enum Tok { Num(int), Pair((int, int)), Eof }: 0 or 1 payload, 32 variants, at most 26 arms in a match.
         Build with Tok.Num(1), never :: . Match: match t { Num(n) => n, Pair((a, b)) => a + b, Eof => 0 }. No guards, no str match,
         no | between variants. A match on int needs _ => (without it the value is 0). return in an arm needs braces: X => { return 1 }.
         == on structs, enums and tuples compares addresses: match or compare fields.
ERRORS   use result at the top. fn f() -> Result<int, str> { return Result.Ok(1) } ; let v = f()? ; Option.Some(x), Option<int>.None
         .unwrap_or(d) .is_ok() .is_some(); panic("text") ends the program.
FLOW     if c { } else if d { } else { }; an if used as a value needs else. while c { }, loop { }, for i in 0..n, for x in buf,
         (0..n).rev(), (0..n).step(2), break, continue, outer: for ... break outer. No ++, ternary, while let, for (i, x).
         for x in arr needs mut arr (over a let array x is readonly int and s += x fails).
OPS      && || !  & ^ ~ << >>. There is no a | b: write mut r = a; r |= b. a & 1 == 0 means a & (1 == 0): use parentheses.
         / on ints truncates, x / 0 stops the program, overflow wraps, reads out of range give 0, writes out of range vanish.
BUFFERS  i64_buf(n) zeroed, i64_buf[1, 2, 3], len(b), b[i], b[a..b] is a view, buf_fill(b, v), buf_copy(dst, d, src, s, n).
         array(n, init) for T[]; elements of ordinary structs all start as the SAME object.
VEC MAP  use collections at the top. mut v = vec_new(0); v.push(1); v[i]; v.pop(); v.len(); for x in v { }.
         mut m = map_new("", 0); m.insert(k, v); m.get(k) gives the zero value when missing: m.contains(k), m.get_or(k, d);
         for e in m { e.key e.val }. T must be int, float, str, enum or readonly struct: a Vec of ordinary structs can be filled
         but not read (compile failure with no message). v[i] += 1 fails: v[i] = v[i] + 1. Struct keys need op_hash and op_eq.
         Write Box<Box<int> > , before a comma: ">>," does not parse.
CLOSURE  let f = (x: int) => x + k; f.call(1). At most 2 parameters, captures are read-only copies.
         As an argument: fn ap(f: fn(int) -> int) -> int { return f(1) } with ap((x: int) => x + 1).
PIPES    (0..n) | filter(x => x > 1) | map(x => x * x) | sum(); buf_iter(b) | ... ; count() min() max() first() fold(0, (a, x) => a + x)
         collect_into(buf). At most 8 stages. Vec: use linq; v | where_vec((x: int) => x > 1) | sum_int()
TASKS    let t = spawn { work(x) }; await t. At most 4 captured names. mut buffers move into the task.
         scope { spawn { ... }; 0 } waits for all (the last value must not be a task). let c = chan(16); send(c, v); recv(c); close(c).
         recv on a closed empty channel is 0 and on an open one waits for ever: send the count or an end marker first.
         let a = atomic_i64(0); a.add(1); a.load(). let m = mutex(0); m.lock(d => { d += 1 }).
         par_for(0, n, i => { a.add(i) }); par_chunks_mut(buf, size, c => { c[0] = 1 }).
MEMORY   Nothing is freed until exit except in region { ... 0 } (only a number leaves it). Never call push, insert or any function
         that stores something in an outer object from inside a region: use after free, no error.
SIZE     64 variables per function, hidden ones included: for = 2, for over buffer = 3, match with payload = 1, never reused.
         32 fields, 26 match arms, 128 returns, 512 types (each lambda and generic instance counts), 256 KiB of code at top level.
MESSAGES E010 undefined = wrong name | moved value | wrong number of arguments | missing --io | :: used
         E000 = anything: read the line, look for: missing return type rule, readonly versus mut, limit reached, >>, or-pattern, method
         missing in impl. "found readonly P" = the source needs mut or P needs readonly struct. No message = quote or odd character,
         or a wrong type inside a std generic (Vec of ordinary struct, Map key without op_hash).
DEBUG    dbg(x) prints "[line 7] x = 5" to stderr and returns x. assert(c, "text"), assert_eq(a, b) name the right line; panic names the function.
         Signal 11 = null field, recursion deeper than 87,000 calls (1,300 in a task), or an object kept from a region.
TOOLS    A crash and a lexer or std error give no JSON. After a comptime macro the reported line numbers are those of the expanded text.
```

## 6. What this means for the second generation

**Keep.** Compile speed as a contract (100,000 lines in well under 0.1 s: a model can compile after every edit). Views (`b[1..^1]`), ranges, typed buffer literals, `readonly struct` as a free value type, `if` and `match` as expressions, `?`, calls through `|` and method syntax on free functions, fused pipelines, `par_for` and `par_chunks_mut` with their capture rules, cheap tasks, `scope`, `region` as the only way to free, JSON diagnostics, a code mode without ambient authority, one deterministic result for JIT and AOT.

**Drop.** Implicit program result printing. Zero as an answer for "missing", "closed", "empty", "out of range" and "no memory". Null references and silently defaulted reference fields. `bool` = `int`, truthy references, assignment as an expression. Flat function scope. Comparison of unrelated types and identity `==`. Untyped channels. Raw string escapes. Textual macros. A global namespace that std and builtins share with the user. E000. Whole-program tables of 512 types and 64-bit masks over locals.

**Change.**
1. *Signatures say what a callee keeps.* All holes of 2.1, 2.2 and 2.3 come from one missing fact: `fn keep(mut b: i64_buf)` looks the same whether it borrows or stores. Three modes are enough: read, change, take. "Take" moves at the call. A field or slice borrow blocks its owner. Allocation needs a region parameter, and a store from a shorter region into a longer one is a type error through any number of calls. That is checkable from signatures alone, so it stays one pass per function.
2. *Every index, overflow, conversion and `None` is either proved or trapped, never defined as zero.* Traps carry file, line, value and bound. Loops over `0..len(b)` and views need no check; what the compiler cannot prove is listed as a count of remaining checks (this is where contracts and proofs pay: the measured price of silence is a wrong answer with exit status 0). Offer wrapping, saturating and unchecked-by-proof forms by name.
3. *Every diagnostic has a code, both positions, the types and an edit.* No reject site without a code; a test walks all sites. Many errors per run, recovery at statement and declaration borders, errors inside generics shown at the call with the bound that is missing. Never `did you mean` by spelling alone: use kind and scope.
4. *Accept what models write*: `Vec.new()` and `Type.make()` as functions of a type, `Some(x)`, `Ok(x)` without a prefix, several payloads, `for (i, x) in`, `|` between patterns, guards, `match` on strings and tuples, `while let`, `const`, `x => x + n` where the type is known, functions as values, string interpolation, escapes, char literals, `print`, named arguments, statements ended by a newline. For each foreign habit that stays illegal: a message that names the Rush form.
5. *No fixed tables.* Grow them, or say "limit: 64 locals". Tasks need growable or statically bounded stacks; stack overflow must be a reported error.
6. *Zero cost abstractions first, or authors avoid them.* `Vec` indexing must equal `i64_buf` (7.1 against 1.1 cycles now), `Option` and `Result` must live in registers (20.2 cycles and a leak now), closures passed to functions must inline (11.6 against 1.2). The corpus shows the result of missing this: sentinels and out-parameter buffers.
7. *The manual lives in the compiler.* `rush help` prints the page of section 5, std signatures with one runnable example each come as JSON from the same source the compiler checks (v1's `docs/stdlib.json` covers 1 of 5 modules), and a cold-author test like 4.1 runs in CI: attempts per program is the metric to drive to 1.
8. *Code mode returns one JSON object for every outcome*: value (typed, not an address), compile errors, trap, timeout, out of memory.
