#!/usr/bin/env python3
# consts_random.py SEED N   a program with N random expressions, each computed as a constant and by the running program from arguments.
# It prints the number of every expression whose two values differ, then `done`
import random, sys

R = random.Random(int(sys.argv[1]))
N = int(sys.argv[2])
INTS = ["int", "u8", "i16", "i32", "u32", "u64"]
RANGE = {"int": (-2**63, 2**63 - 1), "u8": (0, 255), "i16": (-2**15, 2**15 - 1), "i32": (-2**31, 2**31 - 1), "u32": (0, 2**32 - 1), "u64": (0, 2**64 - 1)}

def number(t):
    lo, hi = RANGE[t]
    v = R.choice([0, 1, 2, 3, 7, lo, hi, hi - 1, R.randint(lo, hi), R.randint(max(lo, -100), min(hi, 100))])
    v = max(v, lo + 1) if lo < 0 else v
    return f"{t}({v})" if t != "int" else (f"({v})" if v < 0 else str(v))

def value(t):
    if t in RANGE: return number(t)
    if t == "bool": return R.choice(["true", "false"])
    if t == "f64": return R.choice(["0.0", "1.5", "-2.25", "1e300", "0.1", str(R.randint(-1000, 1000) / 8)]).replace("-", "0.0 - ").join("()")
    if t == "str": return '"' + "".join(R.choice("abcxyz 09é") for _ in range(R.randint(0, 9))) + '"'
    if t == "[int]": return "list3(" + ", ".join(number("int") for _ in range(3)) + ")"
    if t == "P": return f"P(a: {number('int')}, b: {number('u8')}, c: {value('str')})"
    if t == "E": return R.choice(["E.A", f"E.B({number('i32')})", f"E.C({value('str')}, {value('f64')})", f"E.D({value('P')})"])
    if t == "int?": return R.choice(["none()", f"some({number('int')})"])

TYPES = INTS + ["bool", "f64", "str", "[int]", "P", "E", "int?"]

class Gen:
    def __init__(self): self.args = []
    def leaf(self, t):
        self.args.append((t, value(t)))
        return f"x{len(self.args) - 1}"
    def e(self, t, d):
        if d == 0 or R.random() < 0.15: return self.leaf(t)
        s = lambda u: self.e(u, d - 1)
        forms = [lambda: f"(if {s('bool')} {{ {s(t)} }} else {{ {s(t)} }})"]
        if t in RANGE:
            forms += [lambda: f"({s(t)} {R.choice(['+%', '-%', '*%'])} {s(t)})", lambda: f"({s(t)} {R.choice(['&', '|', '^'])} {s(t)})",
                      lambda: f"({s(t)} >> {R.randint(0, 7)})", lambda: f"over_{t}({s(t)}, {s(t)})"]
        if t == "int":
            forms += [lambda: f"{s('str')}.len()", lambda: f"at({s('[int]')}, {s('int')})", lambda: f"{s('P')}.a", lambda: f"int({s('P')}.b)", lambda: f"weigh({s('E')})",
                      lambda: f"({s('int?')} ?? {s('int')})", lambda: f"int({s(R.choice(['u8', 'i16', 'i32', 'u32']))})"]
        if t == "bool":
            u = R.choice(INTS + ["f64", "str", "bool", "[int]"])
            forms += [lambda: f"({s(u)} == {s(u)})", lambda: f"({s('int')} < {s('int')})", lambda: f"({s('bool')} && {s('bool')})", lambda: f"!{s('bool')}", lambda: f"({s('E')} is B(_))"]
        if t == "f64": forms += [lambda: f"({s(t)} {R.choice(['+', '-', '*', '/'])} {s(t)})", lambda: f"f64({s('i32')})", lambda: f"{s(t)}.abs()"]
        if t == "str": forms += [lambda: f"({s(t)} + {s(t)})", lambda: f"{s('P')}.c", lambda: f'f"{{{s("int")}}}"']
        if t == "[int]": forms += [lambda: f"list3({s('int')}, {s('int')}, {s('int')})", lambda: f"grown({s(t)}, {s('int')})"]
        if t == "P": forms += [lambda: f"P(a: {s('int')}, b: {s('u8')}, c: {s('str')})"]
        if t == "E": forms += [lambda: f"E.B({s('i32')})", lambda: f"E.C({s('str')}, {s('f64')})", lambda: f"E.D({s('P')})"]
        if t == "int?": forms += [lambda: f"some({s('int')})"]
        return R.choice(forms)()

print("struct P { a: int, b: u8, c: str }")
print("enum E { A, B(i32), C(str, f64), D(P) }")
print("fn list3(a: int, b: int, c: int) -> [int] { mut l = List<int>(); l.push(a); l.push(b); l.push(c); l }")
print("fn grown(xs: [int], x: int) -> [int] { mut l = List<int>(); for y in xs { l.push(y) }; l.push(x); l }")
print("fn at(xs: [int], i: int) -> int { xs[(i & 255) % xs.len()] }")
print("fn some(x: int) -> int? { Some(x) }\nfn none() -> int? { None }")
print("fn weigh(e: E) -> int { match e { A => 1, B(n) => int(n), C(s, f) => s.len() + if f < 1.0 { 7 } else { 9 }, D(p) => p.a ^ p.c.len() } }")
for t in INTS: print(f"fn over_{t}(a: {t}, b: {t}) -> {t} {{ if b < 2 {{ a }} else {{ a / b }} }}")
print("fn same_P(a: P, b: P) -> bool { a.a == b.a && a.b == b.b && a.c == b.c }")
print("fn bits(x: f64) -> bool { x == x }")
print("fn same_f(a: f64, b: f64) -> bool { if bits(a) { a == b } else { !bits(b) } }")
print("fn same_E(a: E, b: E) -> bool { match a { A => b is A, B(n) => match b { B(m) => n == m, _ => false }, C(s, f) => match b { C(t, g) => s == t && same_f(f, g), _ => false }, D(p) => match b { D(q) => same_P(p, q), _ => false } } }")
print("fn same_runs(a: [int], b: [int]) -> bool { if a.len() != b.len() { return false }; for i in 0..a.len() { if a[i] != b[i] { return false } }; true }")
calls = []
for i in range(N):
    t = R.choice(TYPES)
    g = Gen()
    x = g.e(t, R.randint(1, 4))
    params = ", ".join(f"x{k}: {u}" for k, (u, _) in enumerate(g.args))
    args = ", ".join(v for _, v in g.args)
    print(f"fn f{i}({params}) -> {t} {{ {x} }}\nconst C{i}: {t} = f{i}({args})")
    same = {"P": "same_P({}, {})", "E": "same_E({}, {})", "f64": "same_f({}, {})", "[int]": "same_runs({}, {})", "int?": "({} ?? 77) == ({} ?? 77)"}.get(t, "{} == {}")
    print(f"fn t{i}() {{ let r = f{i}({args}); if !({same.format(f'C{i}', 'r')}) {{ out({i}) }} }}")
print("fn main() -> int {")
for i in range(N): print(f"    t{i}()")
print("    out(-1)\n    0\n}")
