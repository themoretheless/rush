"""Programs of the specification itself (where, rule, text) and ordinary programs."""

FROM_SPEC = [
("1.3 mut place", "stmt", "let p = mut ps[i]"),
("1.3 for mut", "stmt", "for p in mut ps { p.x += 1.0 }"),
("1.3 let else", "stmt", "let Some(x) = e else { return }"),
("1.3 is", "expr", "e is Some(_)"),
("1.3 struct update", "expr", "S(..old, a: 1)"),
("1.3 from the end", "expr", "xs[^1]"),
("1.3 part", "expr", "xs[a..b]"),
("1.3 part", "expr", "xs[..n]"),
("1.3 part", "expr", "xs[n..]"),
("1.4 generic call", "expr", "f<int>(x)"),
("1.4 generic call", "expr", "List<int>()"),
("2.3 structures", "file", """
struct Particle { pos: Vec3, vel: Vec3, mass: f32 = 1.0 }
struct UserId(int)                                   // a new type; .0 reads the value
struct Ring<T> {
    items: List<T?>
    head: int = 0
    count: int = 0
    invariant 0 <= head && head < items.len() && count <= items.len()
}
enum Shape { Circle(r: f32), Box(half: Vec3), Named(str, int), Empty }
enum Level: u8 { Low = 1, High = 5 }                 // int(level), Level.from(5) -> Level?
"""),
("2.4 traits", "file", """
trait Area {
    fn area(self) -> f32
    fn label(self) -> str { f"{self.area():.1} m2" }
}
impl Area for Shape { fn area(self) -> f32 { … } }
fn largest<T: Ord>(xs: [T]) -> T? { … }
fn total(shapes: [dyn Area]) -> f32 { shapes.map(|s| s.area()).sum() }
impl<T: Show> Show for Ring<T> { }
"""),
("2.4 integers", "file", "fn dot<n>(a: [f32; n], b: [f32; n]) -> f32 { 0.0 }"),
("2.5 traits", "file", """
trait Seq<T>  { fn len(self) -> int; fn at(self, i: int) -> T }     // position known: loops over it become vector code
trait Iter<T> { fn next(mut self) -> T? }                           // one after the other
"""),
("3.6 chunks", "stmt", "for c in mut xs.chunks(n) { f(c) }"),
("3.9 pool", "stmt", "let a = pool.add(Node(…))"),
("3.9 mutex", "expr", "m.with(|mut v| v += 1)"),
("4.2 find", "file", """
fn find(xs: [int], key: int) -> int?
    requires sorted: forall i in 1..xs.len(): xs[i - 1] <= xs[i]
    ensures  match result { Some(i) => xs[i] == key, None => forall i in 0..xs.len(): xs[i] != key }
{
    mut lo = 0
    mut hi = xs.len()
    while lo < hi
        invariant 0 <= lo && lo <= hi && hi <= xs.len()
        invariant forall i in 0..lo: xs[i] < key
        invariant forall i in hi..xs.len(): key <= xs[i]
        decreases hi - lo
    {
        let mid = lo + (hi - lo) / 2
        if xs[mid] < key { lo = mid + 1 } else { hi = mid }
    }
    if lo < xs.len() && xs[lo] == key { Some(lo) } else { None }
}
"""),
("4.2 lemma", "file", "lemma fn sum_up(n: int) requires n >= 0 ensures n * n >= n { }"),
("4.2 prove", "file", "prove fn f(x: int) -> int { x }"),
("4.2 trusted", "file", "@trusted(\"reason\") fn f(x: int) -> int { x }"),
("4.5 exhaust", "stmt", "assert forall x: u8, y: u8: sat(x, y) <= 255 by exhaust"),
("5.3 tasks", "stmts", """
let a = spawn load(p1)          // Task<T>; runs on the pool
let b = spawn load(p2)
let both = join(a.wait()?, b.wait()?)
"""),
("5.3 scope", "stmt", "scope(timeout: Duration.s(5)) { f() }"),
("5.3 mutex", "expr", "Mutex(value).with(|mut v| v += 1)"),
("5.3 once", "expr", "Once(|| make())"),
("5.2 par", "stmt", "par(grain: 64, threads: 8) for x in xs { f(x) }"),
("6.2 simd", "stmt", "for (v, tail) in xs.simd<8>() { f(v, tail) }"),
("6.4 attention", "file", """
fn attention<b, n, h, d>(q: Tensor<f32, [b, h, n, d]>, k: Tensor<f32, [b, h, n, d]>, v: Tensor<f32, [b, h, n, d]>, mask: Tensor<bool, [n, n]>) -> Tensor<f32, [b, h, n, d]> {
    let score[b, h, i, j] = sum[d](q[b, h, i, d] * k[b, h, j, d]) * rsqrt(f32(d.len))
    let masked[b, h, i, j] = if mask[i, j] { score[b, h, i, j] } else { -f32.INFINITY }
    let weight = softmax(masked, axis: 3)
    let out[b, h, i, d] = sum[j](weight[b, h, i, j] * v[b, h, j, d])
    out
}
"""),
("6.4 ranges", "stmt", "let t[i in 0..n, j in 0..m] = i * j"),
("6.4 par let", "stmt", "par let c[i, j] = a[i] * b[j]"),
("6.4 par(gpu) let", "stmt", "par(gpu) let c[i, j] = a[i] * b[j]"),
("6.4 quantised", "type", "Tensor<q4_k, [out, in]>"),
("6.5 gpu", "stmt", """par(gpu) for (y, x) in (0..h, 0..w) {
    let ray = camera.ray(x, y)
    image[y, x] = shade(ray, scene)
}"""),
("6.5 move_to", "expr", "t.move_to(Gpu)"),
("7.1 size_of", "expr", "size_of(T)"),
("7.1 if const", "stmt", "if const cond { f() }"),
("7.1 fields", "stmt", "for f in fields(T) { f.set(mut x, v) }"),
("7.2 use", "file", "use geo.mesh as gm"),
("7.3 tests", "file", """
test "area of a unit circle" { assert (area(Circle(1.0)) - PI).abs() < 1e-6 }
test "sorting twice changes nothing" for xs: [int] { assert xs.sorted().sorted() == xs.sorted() }
bench "matmul 512" { matmul(A, B) }
"""),
("9.3 entry", "stmt", "m.entry(k, 0) += 1"),
("9.3 json", "expr", "j[\"a\"][0].int()?"),
("9.3 zeros", "expr", "Tensor<f32, [_, _]>.zeros([n, m])"),
("card program", "file", '''
struct Item { name: str, price: f64, count: int = 1 }        // no derive: ==, print, hash, JSON, .copy() exist
enum Shape { Circle(r: f64), Rect(w: f64, h: f64), Empty }

fn area(s: Shape) -> f64 {
    match s { Circle(r) => PI * r * r, Rect(w, h) => w * h, Empty => 0.0 }
}
fn total(items: [Item]) -> f64 { items.map(|i| i.price * i.count).sum() }
fn raise(mut items: List<Item>, by: f64) { for i in mut items { i.price *= by } }     // changes the caller's list
fn load(path: str) -> List<Item> ! Error {                  // result or error; ? passes the error on
    let text = fs.read_text(path)?
    json.read<List<Item>>(text)?                            // the last expression is the value; Ok(…) is optional
}
fn main() ! Error {
    mut items = load("items.json")?
    items.push(Item(name: "tea", price: 2.5))               // construction is a call with field names
    raise(mut items, 1.1)                                   // `mut` also at the call
    mut by_name = Map<str, int>()
    for i in items { by_name.entry(i.name, 0) += i.count }  // entry(key, default) is a place
    for (name, n) in by_name { print(f"{name:<10} {n:>5}") }
    let best = items.max_by(|a, b| a.price < b.price) ?? return
    print(f"best {best.name} {best.price:.2}, total {total(items):.2}")
}
'''),
("card if let", "stmt", "if let Some(v) = f() { g(v) }"),
("card label", "stmt", "outer: for x in xs { break outer }"),
("card operators", "file", "impl Add for V { fn add(self, o: V) -> V {…} }"),
("card impl", "file", "impl Shape { fn new() -> Shape {…} fn grow(mut self, k: f64) {…} }"),
("card pool", "stmt", "mut pool = Pool<Node>()"),
("card test", "file", "test \"p\" for xs: [int] { … }"),
("card par gpu", "stmt", "par(gpu) for (y, x) in (0..h, 0..w) { img[y, x] = shade(x, y) }"),
("card tensor", "stmt", "let c[i, j] = sum[k](a[i, k] * b[k, j])"),
("7.4 extern", "file", """
@trusted("wrappers of the runtime, runtime/arm64/sys.S")
extern fn rt_open(path: Ptr<u8>, bytes: int, flags: int, mode: int) -> int uses fs.read, fs.write
"""),
("5.1 rights of a file", "file", """
uses net("api.github.com"), fs.write("out/")
let r = http.get(url)?
fs.write_text("out/r.json", r.text())?
"""),
("5.1 rights of a file, one line", "file", "uses net(\"api.github.com\")\nprint(http.get(url)?)"),
("5.1 tool with rights", "file", "@tool fn read_file(path: str) -> str ! FsError uses fs.read(\"docs/\") { … }"),
("7.3 test with rights", "file", "test \"x\" uses net(\"localhost\", 8080) { … }"),
("10.2 curve", "expr", "image.tone_map(img, exposure: 0.0, curve: Neutral)"),
("10.6 scene", "file", """
mut s = Scene()
let cup = s.add("cup", mesh, material: Material(base: Color.hex("#d9482b"), roughness: 0.4))             // -> NodeId
s.add("lid", lid, parent: cup, at: Affine3.move(Vec3(0, 0.1, 0)))
s.light(Light.sun(Vec3(-0.4, -1, -0.5), power: 3.0))
s[cup].at = Affine3.rotate(q)                            // fields of a node are places
"""),
("11.4 sampler", "file", "struct Sampler { temperature: f32 = 0.0, top_k: int = 0, bias: Map<int, f32> = {}, form: Form? = None }"),
("11.5 chat", "file", """
@tool fn read_file(path: str) -> str ! FsError { … }        // name, description (first doc line), schema and effects come from the compiler

let chat = llm.remote(Messages, model: "…", key: env.secret("API_KEY")?)?     // or Chat, Responses; or model.chat(tokenizer) for a local file
for e in chat.reply(messages, tools: [read_file], limits: Limits(tokens: 2000, time: 30.seconds)) {
    match e {
        Text(t) => print(t), Tool(call) => messages.push(call.run()?), Done(m) => messages.push(m),
        Stop(why) => break, Failed(err) => return Err(err), _ => {}
    }
}
"""),
("8.1 hole at the start of a line", "stmts", "let y = x + 1\n?body"),
]

ORDINARY = [
    ("attempt in a head", "stmts", "if let Err(e) = (attempt { f(); 1 }) { print(e) }\nmatch (scope(timeout: t) { x }) { _ => 1 }"),
    ("maps, defaults of types", "file", "@names(camel) struct S { @name(\"$schema\") pub a: int, b: int = 3 }\nenum E { @name(\"x\") A, B(int) }\nfn parse<T = Json>(@doc(\"t\") text: str) -> T ! Error { x }\nfn main() {\n    let m = {\"a\": 1, \"b\": {\"c\": [1, 2]}}\n    let k = {\n        \"a\": 1,\n        \"b\": x + 1\n        \"c\": |x| x + 1\n    }\n    f({}, {\"a\": 1}, {1: \"a\", -2: \"b\",}, {'c': true})\n    if m == n { }\n    let e: Map<str, int> = {}\n    f(..a)\n}"),
    ("map in an arm and a closure", "stmts", "match x { A => {\"a\": 1}, B => { f() } _ => {} }\nxs.map(|x| {\"id\": x})\nlet t = if c { {\"a\": 1} } else { {} }"),
    ("declaration without a value", "stmts", "let x: int\nif c { x = 1 } else { x = 2 }\nmut y\ny = 3"),
    ("ranges without an end", "stmts", "let a = (0..).map(f).take(3)\nfor i in 0.. { if i > 3 { break } }\nf(0.., xs[2..], xs[..2], xs[..])"),

    ("sums with ranges", "stmts", "let y[i in 0..n - m + 1] = sum[s in 0..m](x[i + s] * w[s])\nh +|= 3\nh *%= 31\nlet m = max[k](t[k])"),
    ("trait with a type", "file", "trait U {\n    type Num\n    const NAME: str\n    fn get(self) -> Num\n}\nimpl U for M {\n    type Num = int\n    const NAME = \"m\"\n    fn get(self) -> int { self.v }\n}"),
    ("use with names", "file", "use geo.mesh.{area, volume}\nuse geo.mesh as gm\nfn main() { }"),
    ("function type with an error", "file", "fn run(f: fn(int) ! Error, g: dyn fn(int) -> int ! Error) { }"),
    ("strict for", "stmts", "strict for x in xs { s += x }"),
    ("operators at the start of lines", "stmts", "let total = subtotal\n    + tax\n    - discount\nlet area = width\n    * height\nlet low = flags\n    & mask\n    | other"),

# arms, closures, jumps
("arm returns", "expr", "match f() { Some(v) => v, None => return }"),
("arm returns error", "expr", "match f() { Ok(v) => v, Err(e) => return Err(e) }"),
("arm continue", "expr", "match f() { Some(v) => g(v), None => continue }"),
("arm assigns", "expr", "match op { Add => acc += n, Sub => acc -= n, Neg => { acc = -acc } }"),
("arms by line ends", "expr", "match n {\n  0 => a\n  -1 => b\n  'x' => c\n  (1, y) => d\n  [p, ..] => e\n  _ => f\n}"),
("arm with range patterns", "expr", "match n { 0..=9 => 1, 10..100 => 2, 100.. => 3, ..=-1 => 4, _ => 5 }"),
("nested alternatives", "expr", "match t { Some('a' | 'b') => 1, A(x) | B(x) => x, n @ 1..=5 => n, _ => 0 }"),
("alternatives over lines", "expr", "match t {\n  Plus\n  | Minus\n  | Star => 1\n  _ => 0\n}"),
("guard", "expr", "match t { Some(v) if v > 3 && ok => v, _ => 0 }"),
("guard with a name", "expr", "match t { Some(v) if ready => v, _ => 0 }"),
("arm block then arm", "expr", "match t { A => { f() } B => { g() } }"),
("named fields in patterns", "expr", "match s { Rect(h: a, w: b) => a * b, S(in: x) => x, _ => 0 }"),
("else jump", "stmt", "let v = m.get(k) ?? continue"),
("else return value", "stmt", "let v = m.get(k) ?? return Err(\"none\")"),
("else panic", "stmt", "let v = a ?? b ?? panic(\"no\")"),
("closure without parameters", "expr", "f(|| x + 1)"),
("closure with bar in the body", "expr", "f(|a, b| a | b)"),
("closure types", "expr", "xs.map(|x: int| -> int { x + 1 })"),
("closure over lines", "expr", "xs.for_each(|x| {\n  let y = x + 1\n  print(y)\n  -y\n})"),
("closure assigns", "expr", "xs.for_each(|x| total += x)"),
("closure in the middle", "expr", "xs.fold(0, |a, x| a + x) + 1"),
("sort closure", "expr", "xs.sort_by(|a, b| b.1 < a.1)"),
# comparison and generic arguments
("comparisons as arguments", "expr", "f(a < b, c > (d + 1))"),
("comparisons or", "expr", "x < lo || x > (hi - 1)"),
("comparison chain", "expr", "0 <= i < n"),
("chain and group", "expr", "a < b && c > (d)"),
("tight comparison", "expr", "i<n && n>0"),
("generic function", "expr", "json.read<List<Item>>(text)?"),
("generic with list", "expr", "Map<str, List<(int, int)>>()"),
("generic number", "expr", "xs.simd<8>()"),
("generic dims", "expr", "Tensor<f32, [_, 4]>.zeros([n, 4])"),
("shift", "expr", "x >> 3 << 2"),
("shift right and compare", "expr", "x >> 3 >= y"),
("cast then less", "expr", "x as int < y"),
("type then shift assign", "stmt", "x >>= 2"),
("wrapping assign", "stmt", "h *%= 31"),
("less then negative", "expr", "a < -b"),
# line rule
("closure as the last line", "file", "fn adder(n: int) -> dyn fn(int) -> int {\n  let k = n * 2\n  |x| x + k\n}"),
("hole at the start of a line", "file", "fn f(x: int) -> int {\n  let y = x + 1\n  ?body\n}"),
("minus starts a statement", "stmts", "let y = 3\n-y"),
("group starts a statement", "stmts", "let r = g\n(1 + 2).abs()"),
("list starts a statement", "stmts", "let r = g\n[1, 2].sum()"),
("chain of calls over lines", "stmts", "let r = xs\n  .map(|x| x + 1)\n  // comment\n  .filter(|x| x > 2)\n  .sum()"),
("operators at the start of lines", "stmts", "let c = a\n  && b\n  || d\n  == e\nlet z = p\n  + q\n  | r"),
("operator at the end", "stmts", "let c = a +\n  b\nlet d =\n  5"),
("else on the next line", "stmts", "if a { b }\nelse { c }\nd()"),
("struct with lines", "file", "struct R<T> {\n  items: List<T>\n  next: Node?\n  map: Map<str, List<int>>\n  invariant items.len() > 0\n}"),
("trait with lines", "file", "trait K {\n  fn keys(self) -> List<int>\n  fn values(self) -> List<str>\n  fn size(self) -> int { 1 }\n}"),
("words as names", "stmts", "mut uses = 0\nuses += 1\nlet where = uses\nlet result = total\nresult"),
("region as a name", "stmts", "if region { f() }\nmatch scope { A => 1, _ => 2 }\nfor x in region { g(x) }"),
("brace on the next line", "file", "fn f()\n{\n  while a\n  {\n    b()\n  }\n}"),
("arguments over lines", "expr", "f(a\n  - b,\n  c\n)"),
("return ends at the line end", "file", "fn f() {\n  return\n  g()\n}"),
("empty lines", "stmts", "\n\nlet a = 1\n\n\nlet b = 2\n\n"),
("semicolons", "stmts", "let a = 1; let b = 2;\nf(a); g(b)"),
# headers
("header with closure", "stmt", "for x in xs.filter(|x| { x > 0 }) { f(x) }"),
("header with constant", "stmt", "if x == MAX { f() }"),
("header with match", "stmt", "if (match x { A => true, _ => false }) { f() }"),
("while let", "stmt", "while let Some(x) = stack.pop() { f(x) }"),
("if let chain", "stmt", "if let Some(x) = a && let Some(y) = b && x < y { f() } else if c { g() } else { h() }"),
("if let or pattern", "stmt", "if let A(x) | B(x) = e { f(x) }"),
("contract compares with a constant", "file", "fn f(x: int) -> int requires x > MIN && x < MAX ensures result == x { x }"),
("contract with struct", "file", "fn f() -> S ensures result == S(a: 1) { S(a: 1) }"),
("contracts on lines", "file", "fn f(x: int) -> int ! Error\n  uses fs.read, net\n  requires x > 0\n  noalloc\n{\n  x\n}"),
("general error", "file", "fn main() ! { f()? }\nfn g() -> int ! { 1 }\nfn h() ! Error { }\nfn k() ! requires a { }"),
# values
("tuple of tuple", "expr", "t.0.1.x"),
("numbers", "expr", "1.max(2) + 1.5e-3 + 0xff"),
("range of calls", "stmt", "for i in 0..n.len() - 1 { }"),
("parts", "expr", "s[a..] + s[..b] + s[^1] + s[1..^1] + s[^3..] + s[..=b] + s[..]"),
("part behind a question mark", "expr", "s[s.find(\":\")?..]"),
("swap", "stmt", "(a, b) = (b, a)"),
("array of arrays", "stmt", "mut grid = [[0; w]; h]"),
("place", "stmt", "grid[y][x].count += f(x)?"),
("place through a call", "stmt", "m.entry(k, 0) += 1"),
("struct update over lines", "expr", "S(\n  ..old,\n  a: 1,\n  b: 2,\n)"),
("keyword as a name of an argument", "expr", "list_issues(in: \"open\", match: x, type: 3)"),
("f-string", "expr", "f\"{m[\"key\"]:>8} {x:.2} {y=} {{}} {if c { \"a\" } else { \"b\" }} {xs.map(|v: int| v + 1).sum()}\""),
("if value", "stmt", "let x = if a { 1 } else if b { 2 } else { 3 }"),
("let else with if", "stmt", "let Some(x) = if a { f() } else { None } else { return }"),
("loop value", "stmt", "let v = loop { if a { break 5 } }"),
("break value minus", "stmts", "loop { break n - 1 }"),
("labels", "stmts", "outer: for x in xs { for y in ys { if a { continue outer }\n break outer } }"),
("option chain", "expr", "a?.b?.c()? ?? d"),
("negation", "expr", "-x.abs() + !a.b() as int"),
("mut arguments", "expr", "f(mut a, mut b.c[1], k: mut d)"),
("spawn", "stmts", "let t = spawn load(p)\nlet u = spawn { f(); 5 }\nt.wait()?"),
("scope and attempt", "stmts", "let r = attempt { f() }\nscope(timeout: d) { spawn g() }\nlet v = region { h() }"),
("tensor product", "stmts", "let c[i, j] = sum[k](a[i, k] * b[k, j])\npar(gpu) let d[i in 0..n] = c[i, i]\nlet s = sum[i](d[i])"),
("quantifier", "stmt", "assert forall i in 0..n, x: u8: xs[i] + x >= 0"),
("assert with a group", "stmts", "assert (a - b).abs() < 1e-6, \"far\"\nassert [1, 2] == xs"),
("types", "stmts", "let a: (dyn fn(int) -> int)? = None\nlet b: List<dyn Area> = []\nlet c: [f32; 4 * 4] = m\nlet d: int?? = None\nlet e: fn(mut T) -> U ! E = f"),
("generic integers", "file", "fn dot<n>(a: [f32; n], b: [f32; n]) -> f32 { 0.0 }\nstruct Layer<a, b> { w: Tensor<f32, [a, b + 1]> }"),
("impl of a trait with arguments", "file", "impl<T: Show + Ord> Seq<T> for Ring<T> where T: Eq { fn len(self) -> int { 1 } }\nimpl From<ParseError> for Error { }"),
("top level mixed", "file", "let xs = [1, 2]\nfn f(x: int) -> int { x }\nprint(f(1))\nstruct S { a: int }\nprint(S(a: 1))"),
("attributes", "file", "@tool(\"x\") @inline\nfn f() { }\n@layout(c)\nstruct S { a: u8 }"),
("raw text", "expr", "r\"a\\b\" + \"\"\"\n  x\n  \"\"\""),
("nested generic call in header", "stmt", "for i in json.read<List<int>>(t)? { f(i) }"),
("bits", "expr", "a & 1 == 0 && b | c == d"),
("else precedence", "expr", "m.get(k) ?? 0 == 3"),
("is", "stmt", "if x is Some(_) && y is None || z is (A | B) { f() }"),
("not is", "expr", "!(x is None)"),
("contextual par", "stmts", "par(gpu)\nfor x in xs { f(x) }"),
("block statement", "stmts", "{\n  let a = 1\n  f(a)\n}\ng()"),
("if as an operand", "expr", "1 + if a { 2 } else { 3 } * 4"),
("variants with a dot", "stmts", "f(on: .gpu, .last)\nlet a = .x\nif a == .y { f([.a, .b]) }\nlet b = c ?? .z"),
("trailing commas", "file", "fn f(a: int, b: int,) { g(a, b,) }\nenum E { A, B(int), }"),
("enum on lines", "file", "enum E {\n  A\n  B(int)\n  C(x: int, y: str)\n  D = 4\n}"),
("const and static", "file", "const N = 5\nconst T: [int; 3] = [1, 2, 3]\nstatic HITS = Atomic(0)\ntype Id = int\nuse geo.mesh as gm"),
("if const", "stmt", "if const size_of<T>() == 8 { f() } else { g() }"),
]

# must have no reading: the error is found where it stands
MUST_FAIL = [
("two statements on a line", "stmts", "f() g()"),
("dangling operator", "stmts", "let a = b +\nlet c = 1"),
("no wildcard range", "expr", "f(..)  "),
("tuple type args as compare", "expr", "a < b > "),
("statement cannot begin with an operator", "stmts", "+ 1"),
("else without if", "stmts", "f()\nelse { }"),
("propagation with a space", "stmts", "x ? y : z"),
("two arms on a line without a comma", "expr", "match x { A => 1 B => 2 }"),
]
