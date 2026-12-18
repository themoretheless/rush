"""Tests for scoped impl methods, operator overloading, universal T[], std/collections, and std/math vector methods across JIT, AOT, and --check."""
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

    # 1. Scoped impl methods (same method name on multiple structs, chaining, mut self)
    check_jit_and_aot(root, """
struct Alpha { v: int }
struct Beta { v: int, k: int }
impl Alpha {
    fn score(self, bias: int) -> int { return self.v * 2 + bias }
    fn bump(mut self, d: int) -> Alpha {
        self.v += d
        return Alpha { v: self.v }
    }
}
impl Beta {
    fn score(self, bias: int) -> int { return self.v * self.k - bias }
}
mut a = Alpha { v: 10 }
let b = Beta { v: 7, k: 5 }
let c = a.bump(3)
a.score(1) + b.score(4) + c.score(2)
""", (13 * 2 + 1) + (7 * 5 - 4) + (13 * 2 + 2))

    # 2. Generic impl<T> methods across int, float, str, and struct
    check_jit_and_aot(root, """
struct Box<T> { val: T }
impl<T> Box<T> {
    fn get(self) -> T { return self.val }
    fn swap(mut self, mut next: T) -> T {
        let old = self.val
        self.val = next
        return old
    }
}
readonly struct TagRo { id: int }
mut bi = Box<int> { val: 11 }
mut bf = Box<float> { val: 2.5 }
mut bs = Box<str> { val: "rush" }
let bt = Box<TagRo> { val: TagRo { id: 9 } }
let oi = bi.swap(22)
let of = bf.swap(4.5)
let os = bs.swap("lang!")
oi + bi.get() + int((of + bf.get()) * 2.0) + len(os) + len(bs.get()) + bt.get().id
""", 11 + 22 + 14 + 4 + 5 + 9)

    # 3. Full operator overloading (+, -, *, op_rmul, /, %, unary -, +=/-=/*=/=/%=, ==/!=, </<=/>/>=, op_index, op_index_set)
    check_jit_and_aot(root, """
struct Num { n: int, slot0: int, slot1: int }
impl Num {
    fn op_add(self, rhs: Num) -> Num { return Num { n: self.n + rhs.n, slot0: self.slot0, slot1: self.slot1 } }
    fn op_sub(self, rhs: Num) -> Num { return Num { n: self.n - rhs.n, slot0: self.slot0, slot1: self.slot1 } }
    fn op_mul(self, s: int) -> Num { return Num { n: self.n * s, slot0: self.slot0, slot1: self.slot1 } }
    fn op_rmul(self, s: int) -> Num { return Num { n: s * self.n, slot0: self.slot0, slot1: self.slot1 } }
    fn op_div(self, s: int) -> Num { return Num { n: self.n / s, slot0: self.slot0, slot1: self.slot1 } }
    fn op_rem(self, s: int) -> Num { return Num { n: self.n % s, slot0: self.slot0, slot1: self.slot1 } }
    fn op_neg(self) -> Num { return Num { n: -self.n, slot0: self.slot0, slot1: self.slot1 } }
    fn op_eq(self, rhs: Num) -> int { return self.n == rhs.n }
    fn op_cmp(self, rhs: Num) -> int {
        if self.n < rhs.n { return -1 }
        if self.n > rhs.n { return 1 }
        return 0
    }
    fn op_index(self, i: int) -> int {
        if i == 0 { return self.slot0 }
        return self.slot1
    }
    fn op_index_set(mut self, i: int, v: int) -> int {
        if i == 0 { self.slot0 = v } else { self.slot1 = v }
        return v
    }
}
mut a = Num { n: 10, slot0: 100, slot1: 200 }
let b = Num { n: 3, slot0: 0, slot1: 0 }
let c = ((a + b) * 2 - b) / 3
let d = 4 * b
let e = (-b) % 2
mut m = Num { n: 5, slot0: 7, slot1: 9 }
m += Num { n: 4, slot0: 0, slot1: 0 }
m -= Num { n: 1, slot0: 0, slot1: 0 }
m *= 3
m /= 2
m %= 5
m[0] = 33
m[1] = 44
mut cmp_sum = 0
if a == Num { n: 10, slot0: 0, slot1: 0 } { cmp_sum += 1 }
if a != b { cmp_sum += 2 }
if b < a { cmp_sum += 4 }
if b <= b { cmp_sum += 8 }
if a > b { cmp_sum += 16 }
if a >= a { cmp_sum += 32 }
c.n + d.n + e.n + m.n + m[0] + m[1] + cmp_sum
""", ((23 // 3) + 12 + (-1) + 2 + 33 + 44 + 63))

    # 4. Universal T[] (int[], float[], str[], Struct[]), array_copy, str_eq, generic T[]
    check_jit_and_aot(root, """
readonly struct Pair { a: int, b: int }
fn first<T>(xs: T[]) -> T { return xs[0] }
mut ia = array(4, 7)
ia[1] = 10
ia[2] += 5
mut ib = array(4, 0)
let copied = array_copy(ib, 1, ia, 0, 3)
let oob_i = ia[99]

mut fa = array(3, 1.5)
fa[1] = 2
fa[2] = 4.25
let oob_f = fa[99]

mut sa = array(3, "init")
sa[1] = "hello"
sa[2] = "world"
let s_hit = str_eq(sa[1], "hello")
let s_miss = str_eq(sa[1], "world")
let oob_s = sa[99]

mut pa = array(2, Pair { a: 3, b: 4 })
pa[1] = Pair { a: 8, b: 9 }
let p0 = first(pa)

copied + ib[1] + ib[2] + ib[3] + oob_i + int((fa[0] + fa[1] + fa[2] + oob_f) * 4.0) + len(sa) + s_hit + s_miss + len(oob_s) + first(ia) + p0.a + pa[1].b
""", (3 + 7 + 10 + 12 + 7) + int((1.5 + 2.0 + 4.25 + 1.5) * 4.0) + 3 + 1 + 0 + 4 + 7 + 3 + 9)

    # 5. use collections: Vec<int>, Vec<float>, Vec<str>, Vec<Point>, MapI64, MapStr, SetI64, SetStr
    check_jit_and_aot(root, """
use collections
readonly struct Pt { x: int, y: int }

mut vi = vec_new(0)
mut i = 0
while i < 50 {
    vi.push(i * 2)
    i += 1
}
vi[5] = 999
let pop_i = vi.pop()

mut vf = vec_new(0.0)
vf.push(1.5)
vf.push(2.5)
vf.push(3.5)
vf.push(4.5)
vf.push(5.5)

mut vs = vec_new("")
vs.push("one")
vs.push("two")
vs.push("three")
let pop_s = vs.pop()

mut vp = vec_new(Pt { x: 0, y: 0 })
vp.push(Pt { x: 10, y: 20 })
vp.push(Pt { x: 30, y: 40 })

vi.len() + vi[5] + pop_i + int((vf[0] + vf[4]) * 2.0) + vs.len() + len(pop_s) + vp[0].x + vp[1].y
""", 49 + 999 + 98 + 14 + 2 + 5 + 10 + 40)

    check_jit_and_aot(root, """
use collections
readonly struct Pt2 { x: int, y: int }
readonly struct Cell { x: int, y: int }
impl Cell {
    fn op_hash(self) -> int { return hash(self.x) ^ (hash(self.y) * 31) }
    fn op_eq(self, rhs: Cell) -> int { return self.x == rhs.x && self.y == rhs.y }
}

mut mi = map_new(0, -1)
mut k = 0
while k < 100 {
    mi[k * 3] = k * 10
    k += 1
}
mi[9] = 777
mut rem_ok = 0
mut r = 0
while r < 40 {
    rem_ok += mi.remove(r * 3)
    r += 1
}
// Re-insert over tombstones to test probe & rehash churn
mut c = 0
while c < 50 {
    mi.insert(1000 + c, c + 1)
    c += 1
}

mut ms = map_new("", -1)
mut j = 0
mut keys = array(12, "")
keys[0] = "alpha"
keys[1] = "beta"
keys[2] = "gamma"
keys[3] = "delta"
keys[4] = "epsilon"
keys[5] = "zeta"
keys[6] = "eta"
keys[7] = "theta"
keys[8] = "iota"
keys[9] = "kappa"
keys[10] = "lambda"
keys[11] = "mu"
while j < 12 {
    ms[keys[j]] = (j + 1) * 100
    j += 1
}
ms["gamma"] = 333
let ms_rem = ms.remove("beta")

mut mp = map_new(0, Pt2 { x: 0, y: 0 })
mp[42] = Pt2 { x: 7, y: 8 }
mp[99] = Pt2 { x: 11, y: 12 }

mut mf = map_new("", 0.0)
mut fi = 0
while fi < 12 {
    mf[keys[fi]] = float(fi) + 0.5
    fi += 1
}

mut mc = map_new(Cell { x: 0, y: 0 }, 0)
mut ci = 0
while ci < 20 {
    mc[Cell { x: ci, y: ci * 2 }] = ci + 10
    ci += 1
}
let mc_keys = mc.keys()
let mc_vals = mc.values()

mut si = set_new(0)
si.insert(10)
si.insert(10)
si.insert(20)
si.insert(30)
si.remove(20)

mut ss = set_new("")
ss.insert("foo")
ss.insert("foo")
ss.insert("bar")
ss.remove("foo")

mut sc = set_new(Cell { x: 0, y: 0 })
sc.insert(Cell { x: 1, y: 2 })
sc.insert(Cell { x: 1, y: 2 })
sc.insert(Cell { x: 3, y: 4 })
let sc_vals = sc.values()

mi.len() + rem_ok + mi[9] + mi[300] + mi[297] + mi.get_or(1001, 0) + ms.len() + ms["gamma"] + ms.get_or("beta", 55) + ms_rem + mp[42].x + mp[99].y + int(mf["mu"] * 2.0) + mc[Cell { x: 7, y: 14 }] + len(mc_keys) + len(mc_vals) + si.len() + si.contains(10) + si.contains(20) + ss.len() + ss.contains("bar") + ss.contains("foo") + sc.len() + sc.contains(Cell { x: 1, y: 2 }) + len(sc_vals)
""", (100 - 40 + 50) + 40 + (-1) + (-1) + (99 * 10) + 2 + 11 + 333 + 55 + 1 + 7 + 12 + 23 + 17 + 20 + 20 + 2 + 1 + 0 + 1 + 1 + 0 + 2 + 1 + 2)

    # 6. use math: Vec2, Vec3, Vec4 impl methods + vector operators
    check_jit_and_aot(root, """
use math
let a2 = vec2(3.0, 4.0)
let b2 = vec2(1.0, 2.0)
let c2 = (a2 + b2.scale(2.0)).rotate(0.0)

let a3 = vec3(1.0, 2.0, 2.0)
let b3 = vec3(0.0, 2.0, 0.0)
let cr = vec3(1.0, 0.0, 0.0).cross(vec3(0.0, 1.0, 0.0))
let d3 = (2.0 * a3 + b3) * 0.5

let a4 = vec4(2.0, 0.0, 0.0, 0.0)
let b4 = vec4(3.0, 4.0, 0.0, 0.0)

int(a2.length() * 10.0) + int(a2.dot(b2)) + int(c2.x + c2.y) + int(a3.length() * 10.0) + int(cr.z * 10.0) + int(d3.dot(a3)) + int(a4.normalize().dot(b4) * 10.0) + int(b4.scale(0.5).length() * 10.0)
""", 50 + 11 + 13 + 30 + 10 + 11 + 30 + 25)

    # 7. Combined end-to-end integration test (impl + operators + collections + math)
    check_jit_and_aot(root, """
use math
use collections
readonly struct Particle { pos: Vec2, vel: Vec2 }
impl Particle {
    fn step(self, dt: float) -> Particle {
        return Particle { pos: self.pos + self.vel * dt, vel: self.vel }
    }
    fn op_cmp(self, rhs: Particle) -> int {
        let a = self.pos.length()
        let b = rhs.pos.length()
        if a < b { return -1 }
        if a > b { return 1 }
        return 0
    }
}
struct MutBox { v: int }
mut ps = vec_new(Particle { pos: vec2(0.0, 0.0), vel: vec2(0.0, 0.0) })
ps.push(Particle { pos: vec2(0.0, 0.0), vel: vec2(3.0, 4.0) })
ps.push(Particle { pos: vec2(1.0, 0.0), vel: vec2(0.0, 0.0) })
let p0 = ps[0].step(2.0)
let cmp_ok = p0 > ps[1]

mut mb = vec_new(MutBox { v: 0 })
mb.push(MutBox { v: 42 })
let popped = mb.pop()

int(p0.pos.length()) + cmp_ok + ps.len() + popped.v
""", 10 + 1 + 2 + 42)

    # 8. String concatenation & negative --check diagnostics
    check_jit_and_aot(root, 'str_eq("a" + "b", "ab")', 1)
    check_reject('"a" * 3', "string multiplication")
    check_reject("struct P { x: int } let a = P{x:1}; let b = P{x:2}; a + b", "plain struct +")
    check_reject("struct P { x: int } let a = P{x:1}; let b = P{x:2}; a - b", "plain struct -")
    check_reject("struct P { x: int } let a = P{x:1}; -a", "plain struct unary -")
    check_reject("struct P { x: int } let a = P{x:1}; a[0]", "plain struct index")
    check_reject("use collections\nlet v = vec_new(0)\nv.push(1)\nv.len()", "mutating let Vec")
    check_reject("mut a = array(2, 0); mut b = array(2, 0.0); array_copy(a, 0, b, 0, 1)", "mismatched array_copy")
    check_reject("let a = array(2, 0); mut b = array(2, 0); array_copy(a, 0, b, 0, 1)", "readonly array_copy dst")
    check_reject("str_eq(1, 2)", "non-str str_eq")
    check_reject("struct P { x: int } let a = P{x:1}; hash(a)", "hash without op_hash")
    check_reject("struct P { x: int } let a = P{x:1}; eq(a, a)", "eq without op_eq")
    check_reject('eq(1, "a")', "eq mismatched types")
    check_reject("mut x: int[] = array(2, 0.0); x[0]", "int[] assigned float[]")

print("impl, operators, universal T[], collections, and std/math vector methods (JIT, AOT, --check) passed")
