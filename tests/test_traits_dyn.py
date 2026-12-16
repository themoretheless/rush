"""Tests for traits, static trait bounds (<T: Trait>), and dynamic dispatch (dyn Trait) across JIT, AOT, --check, and diagnostics."""
from pathlib import Path
import subprocess
import sys
import tempfile

build = Path(sys.argv[1]).resolve()
compiler = build / "rush"


def invoke(args):
    return subprocess.run(args, capture_output=True, timeout=20)


def check_jit_and_aot(root, program, expected, io=False):
    src, asm, exe = root / "script.r", root / "out.s", root / "application"
    src.write_text(program)
    base_flags = ["--io"] if io else []

    chk = invoke([compiler, *base_flags, "--check", src])
    assert chk.returncode == 0, f"--check failed: {chk.stderr.decode()}"

    emit = invoke([compiler, *base_flags, "--emit-asm", src])
    assert emit.returncode == 0 and emit.stdout.startswith(b".text"), emit.stderr.decode()
    assert emit.stdout == invoke([compiler, *base_flags, "--emit-asm", src]).stdout
    asm.write_bytes(emit.stdout)
    subprocess.run(
        ["clang", "-arch", "arm64", "-Wl,-dead_strip", asm,
         build / "obj/aot_main.o", build / "librush_asm.a", "-o", exe],
        check=True, timeout=20,
    )

    for cmd in ([compiler, *base_flags, src], [exe]):
        p = invoke(cmd)
        assert p.returncode == 0, f"{cmd} exited {p.returncode}: {p.stderr.decode()}"
        assert p.stdout == (str(expected) + "\n").encode(), (cmd, p.stdout, expected)


def check_reject(program, label):
    for flag in ("--check", "--emit-asm"):
        p = invoke([compiler, flag, "-e", program])
        assert p.returncode != 0, f"{label} ({flag}) unexpectedly succeeded: {p.stdout}"


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)

    # 1. Static traits, impl Trait for Type, multiple bounds (<T: A + B>), bounded generic struct
    check_jit_and_aot(root, """
trait Area {
    fn area(self) -> float
}
trait Scale {
    fn scaled(self, k: float, bias: int) -> float
}
readonly struct Circle { r: float }
readonly struct Rect { w: float, h: float }
impl Area for Circle {
    fn area(self) -> float { return 3.0 * self.r * self.r }
}
impl Scale for Circle {
    fn scaled(self, k: float, bias: int) -> float { return self.area() * k + float(bias) }
}
impl Area for Rect {
    fn area(self) -> float { return self.w * self.h }
}
impl Scale for Rect {
    fn scaled(self, k: float, bias: int) -> float { return self.area() * k + float(bias) }
}

struct Wrapper<S: Area> { item: S }
impl<S: Area> Wrapper<S> {
    fn item_area(self) -> float { return self.item.area() }
}

fn total_static<T: Area + Scale>(x: T, k: float) -> float {
    return x.area() + x.scaled(k, 5)
}

let c = Wrapper<Circle> { item: Circle { r: 2.0 } }
let r = Wrapper<Rect> { item: Rect { w: 3.0, h: 4.0 } }
int(c.item_area() + r.item_area() + total_static(Circle { r: 2.0 }, 2.0) + total_static(Rect { w: 3.0, h: 4.0 }, 0.5))
""", 12 + 12 + (12 + 29) + (12 + 11))

    # 2. dyn Trait: let/mut coercion, reassign, function arg, return, dyn Trait[], Vec<dyn Trait>
    check_jit_and_aot(root, """
use collections
trait Shape {
    fn area(self) -> float
    fn scaled(self, factor: float) -> float
}
readonly struct Circle { r: float }
readonly struct Rect { w: float, h: float }
impl Shape for Circle {
    fn area(self) -> float { return 3.0 * self.r * self.r }
    fn scaled(self, factor: float) -> float { return 3.0 * self.r * self.r * factor }
}
impl Shape for Rect {
    fn area(self) -> float { return self.w * self.h }
    fn scaled(self, factor: float) -> float { return self.w * self.h * factor }
}

fn measure(s: dyn Shape) -> float {
    return s.area() + s.scaled(2.0)
}

fn make_shape(flag: int) -> dyn Shape {
    if flag != 0 { return Circle { r: 2.0 } }
    return Rect { w: 3.0, h: 5.0 }
}

let s0: dyn Shape = Circle { r: 2.0 }
mut s1: dyn Shape = make_shape(0)
s1 = Circle { r: 3.0 }

mut arr: dyn Shape[] = array(2, dyn Shape(Circle { r: 0.0 }))
arr[0] = Circle { r: 1.0 }
arr[1] = Rect { w: 2.0, h: 4.0 }

mut vec = vec_new(dyn Shape(Circle { r: 0.0 }))
vec.push(Circle { r: 2.0 })
vec.push(Rect { w: 3.0, h: 4.0 })
vec.push(make_shape(1))

mut vec_sum = 0.0
for i in irange(0, vec.len()) {
    vec_sum += vec[i].scaled(1.0)
}

int(s0.area() + s1.area() + measure(Rect { w: 2.0, h: 5.0 }) + arr[0].area() + arr[1].area() + vec_sum)
""", 12 + 27 + 30 + 3 + 8 + (12 + 12 + 12))

    # 3. mut self on dyn Trait & DI (static Service<S: Store> + dynamic ServiceDyn)
    check_jit_and_aot(root, """
trait Counter {
    fn inc(mut self, delta: int) -> int
    fn get(self) -> int
}
struct MemCounter { val: int }
impl Counter for MemCounter {
    fn inc(mut self, delta: int) -> int {
        self.val += delta
        return self.val
    }
    fn get(self) -> int { return self.val }
}

trait Store {
    fn load(self, key: int) -> int
}
readonly struct RealStore { base: int }
readonly struct MockStore { fixed: int }
impl Store for RealStore {
    fn load(self, key: int) -> int { return self.base + key }
}
impl Store for MockStore {
    fn load(self, key: int) -> int { return self.fixed }
}

struct Service<S: Store> { store: S }
impl<S: Store> Service<S> {
    fn compute(self, id: int) -> int { return self.store.load(id) * 2 }
}
struct DynService { store: dyn Store }
impl DynService {
    fn compute(self, id: int) -> int { return self.store.load(id) * 3 }
}

mut dc: dyn Counter = MemCounter { val: 5 }
dc.inc(7)

let s_real = Service<RealStore> { store: RealStore { base: 10 } }
let s_mock = Service<MockStore> { store: MockStore { fixed: 4 } }
mut d_svc = DynService { store: RealStore { base: 1 } }
let d1 = d_svc.compute(9)
d_svc.store = MockStore { fixed: 6 }
let d2 = d_svc.compute(9)

dc.get() + s_real.compute(5) + s_mock.compute(5) + d1 + d2
""", 12 + 30 + 8 + 30 + 18)

    # 4. Negative diagnostics (--check / --emit-asm must reject)
    check_reject("""
trait Shape { fn area(self) -> float }
struct Bad { x: int }
impl Shape for Bad { fn other(self) -> float { return 1.0 } }
0
""", "missing required trait method")

    check_reject("""
trait Shape { fn area(self) -> float }
struct Plain { x: int }
fn need_shape<S: Shape>(s: S) -> float { return s.area() }
need_shape(Plain { x: 1 })
""", "static trait bound violated on fn")

    check_reject("""
trait Shape { fn area(self) -> float }
struct Plain { x: int }
struct Box<S: Shape> { v: S }
let b = Box<Plain> { v: Plain { x: 1 } }
0
""", "static trait bound violated on generic struct")

    check_reject("""
trait Shape { fn area(self) -> float }
struct Plain { x: int }
let s: dyn Shape = Plain { x: 1 }
0
""", "coercing non-implementer to dyn Trait")

    check_reject("""
trait Counter {
    fn inc(mut self, d: int) -> int
    fn get(self) -> int
}
struct Mem { v: int }
impl Counter for Mem {
    fn inc(mut self, d: int) -> int { self.v += d; return self.v }
    fn get(self) -> int { return self.v }
}
let c: dyn Counter = Mem { v: 1 }
c.inc(2)
""", "calling mut self method on immutable let dyn Trait")

    check_reject("""
trait Shape { fn area(self) -> float }
struct Circle { r: float }
impl Shape for Circle { fn area(self) -> float { return self.r } }
let s: dyn Shape = Circle { r: 1.0 }
s.missing()
""", "calling unknown method on dyn Trait")

    # 5. Default methods inside trait (direct, static bound, and Vec<dyn Greeter>)
    check_jit_and_aot(root, """
use collections
trait Greeter {
    fn base(self) -> int
    fn doubled(self) -> int { return self.base() * 2 }
}
readonly struct A { v: int }
readonly struct B { v: int }
impl Greeter for A {
    fn base(self) -> int { return self.v }
}
impl Greeter for B {
    fn base(self) -> int { return self.v }
    fn doubled(self) -> int { return self.v * 10 }
}
fn run_static<G: Greeter>(g: G) -> int { return g.doubled() }
mut gs = vec_new(dyn Greeter(A { v: 0 }))
gs.push(A { v: 4 })
gs.push(B { v: 4 })
A { v: 5 }.doubled() + B { v: 5 }.doubled() + run_static(A { v: 6 }) + gs[0].doubled() + gs[1].doubled()
""", 10 + 50 + 12 + 8 + 40)

    # 6. Associated types (`type Item`, `type Item = ...`, `P::Item` and `P::Item[]`)
    check_jit_and_aot(root, """
trait Producer {
    type Item
    fn produce(self) -> int
    fn make_arr(self, n: int) -> int[] { return array(n, self.produce()) }
}
readonly struct IntP { x: int }
readonly struct ScaleP { x: int }
impl Producer for IntP {
    type Item = int
    fn produce(self) -> int { return self.x }
}
impl Producer for ScaleP {
    type Item = float
    fn produce(self) -> int { return self.x }
}
fn read_p<P: Producer>(p: P) -> P::Item { return p.produce() }
let vi: int = read_p(IntP { x: 7 })
let vf: float = read_p(ScaleP { x: 3 })
let xs = IntP { x: 9 }.make_arr(2)
vi + int(vf * 2.0) + xs[0] + len(xs)
""", 7 + 6 + 9 + 2)

    # 7. Generic traits (`trait From<T>`, `impl From<int> for Type`, `<U: From<int>>`)
    check_jit_and_aot(root, """
trait From<T> {
    fn conv(self, x: T) -> int
}
readonly struct IntParser { bias: int }
readonly struct StrParser { mult: int }
impl From<int> for IntParser {
    fn conv(self, x: int) -> int { return self.bias + x }
}
impl From<str> for StrParser {
    fn conv(self, x: str) -> int { return len(x) * self.mult }
}
fn parse_int<U: From<int>>(u: U, x: int) -> int { return u.conv(x) }
fn parse_str<U: From<str>>(u: U, s: str) -> int { return u.conv(s) }
parse_int(IntParser { bias: 100 }, 23) + parse_str(StrParser { mult: 5 }, "rush")
""", 123 + 20)

    # 8. Negative diagnostics for default methods, assoc types, and generic traits
    check_reject("""
trait Producer { type Item\n fn produce(self) -> int }
struct Bad { x: int }
impl Producer for Bad { fn produce(self) -> int { return self.x } }
0
""", "missing associated type in impl")

    check_reject("""
trait From<T> { fn conv(self, x: T) -> int }
struct StrParser { m: int }
impl From<str> for StrParser { fn conv(self, x: str) -> int { return len(x) * self.m } }
fn parse_int<U: From<int>>(u: U, x: int) -> int { return u.conv(x) }
parse_int(StrParser { m: 2 }, 10)
""", "generic trait bound arg mismatch")

    check_reject("""
trait From<T> { fn conv(self, x: T) -> int }
struct S { v: dyn From }
0
""", "dyn on generic trait rejected")

    check_reject("""
trait Producer { type Item\n fn produce(self) -> int }
struct IntP { x: int }
impl Producer for IntP { type Item = int\n fn produce(self) -> int { return self.x } }
fn bad<P: Producer>(p: P) -> P::Missing { return p.produce() }
bad(IntP { x: 1 })
""", "unknown associated type name")

print("traits, default methods, assoc types, generic traits, dyn vtables, DI, and 10 diagnostics (JIT, AOT, --check) passed")
