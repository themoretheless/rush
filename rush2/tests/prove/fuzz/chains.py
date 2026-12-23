#!/usr/bin/env python3
"""chains.py SEED [ROUNDS]   random programs with chains, closures and functions of the library against the proofs

fuzz.py knows the meaning of its programs in Python; here the library is too large for that, so a run tells the truth. Every program is written twice:
for the prover with `if g == 7 { assert C }`, for a run with `print("7 ", C)`. Proved and false in a run, or refuted and true: a mistake.
"""
import limit  # first: it watches the memory
import os
import random
import re
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
TOOL = os.environ.get("PROVE_BIN", os.path.join(ROOT, "build", "tool_prove"))
RUSH = os.environ.get("RUSH_BIN", os.path.join(ROOT, "build", "rush"))
TMP = os.environ.get("PROVE_TMP", os.path.join(ROOT, "build", "prove-fuzz"))
INPUTS = [([], [], 0), ([1], [2], 1), ([3, -1], [0, 5, 2], 2), ([2, 2, 7], [1], -1), ([5, 0, 1, 4], [4, 4, 4, 4], 3), ([0, 0], [9, -3], 5), ([-2, 6, 6, 1, 8, 3], [1, 2], 1)]


HEAD = """struct Bag { n: int, xs: List<int>
    fn add(mut self, x: int) { self.n = self.n +% x; self.xs.push(x) }
    fn drop1(mut self) -> int { self.n = self.n -% 1; self.xs.pop() ?? 0 }
    fn all(mut self, ys: List<int>) { for y in ys { self.add(y) } }
    fn size(self) -> int { self.xs.len() }
    fn count_if(self, f: fn(int) -> bool) -> int { self.xs.iter().filter(f).count() }
    fn each1(mut self, f: fn(mut int)) { for x in mut self.xs { f(mut x) } }
    fn clean(mut self) { self.xs.clear(); self.n = 0 }
}
enum Way { Left(n: int), Right(n: int, m: int), Stop }
fn way(x: int) -> Way { if x % 3 == 0 { Left(x) } else if x % 3 == 1 { Right(x, x +% 1) } else { Stop } }
fn weigh(w: Way) -> int { match w { Left(n) => n, Right(n, m) => n +% m, Stop => -1 } }
fn twice(f: fn(int) -> int, x: int) -> int { f(f(x)) }
trait Sized2 { fn weight(self) -> int ; fn grow(mut self, by: int) }
struct Box1 { w: int }
struct Pile { ws: List<int> }
impl Sized2 for Box1 { fn weight(self) -> int { self.w } fn grow(mut self, by: int) { self.w = self.w +% by } }
impl Sized2 for Pile { fn weight(self) -> int { self.ws.len() } fn grow(mut self, by: int) { self.ws.push(by) } }
fn heavier<T: Sized2>(mut t: T, by: int) -> int { let old = t.weight(); t.grow(by); t.weight() -% old }
fn bump(mut x: int, by: int) -> int { x = x +% by; x }
fn both(mut x: int, mut y: int) { let t = x; x = y; y = t +% 1 }
fn wipe(mut xs: [int], v: int) { for x in mut xs { x = v } }
fn cut1(mut xs: List<int>) -> bool { if xs.len() > 1 { xs.pop(); true } else { false } }
fn down(n: int, mut c: int) { if n > 0 { c = c +% 1; down(n - 1, mut c) } }
fn small(x: int) -> int ! str { if x > 3 { return Err("large") }; x }
fn sums(xs: List<int>) -> int ! str { mut t = 0; for x in xs { t = t +% small(x)? }; t }
fn adder(k: int) -> fn(int) -> int { |x| x +% k }
fn upto(n: int, f: fn(int) -> bool) -> int { for i in 0..n { if !f(i) { return i } }; n }
"""


class Gen:
    def __init__(s, r): s.r, s.n, s.id = r, 0, 0

    def fresh(s, p):
        s.n += 1
        return "%s%d" % (p, s.n)

    def num(s, d=1):
        r = s.r
        a = r.choice(s.ints + ["k", "xs.len()", "ys.len()", str(r.choice([0, 1, 1, 2, 3, 7]))])
        if d == 0 or r.random() < .5: return a
        return "(%s %s %s)" % (a, r.choice(["+%", "-%", "+%", "*%"]), s.num(d - 1))

    def test(s, x):
        r = s.r
        return r.choice(["%s > %d" % (x, r.randint(-1, 4)), "%s %% 2 == %d" % (x, r.randint(0, 1)), "%s != k" % x, "%s < xs.len()" % x])

    def fun(s, change=True):
        """int -> int, sometimes with a change of an outer variable"""
        x = s.fresh("x")
        e = s.r.choice(["%s +%% %d", "%s *%% %d", "%s -%% %d"]) % (x, s.r.randint(0, 3))
        if change and s.r.random() < .3: return "|%s| { %s; %s }" % (x, s.bump(), e)
        return "|%s| %s" % (x, e)

    def pred(s, change=True):
        x = s.fresh("x")
        if change and s.r.random() < .3: return "|%s| { %s; %s }" % (x, s.bump(), s.test(x))
        return "|%s| %s" % (x, s.test(x))

    def bump(s):
        v = s.r.choice(s.ints)
        return "%s = %s +%% %s" % (v, v, s.r.choice(["1", "1", "2", "k"]))

    def chain(s, change=True):
        r = s.r
        e = r.choice(["xs", "ys", "xs", "zs", "(0..k)", "(0..xs.len())", "xs[..xs.len() / 2]"])
        for _ in range(r.choice([0, 1, 1, 2, 3])):
            e += r.choice([lambda: ".map(%s)" % s.fun(change), lambda: ".filter(%s)" % s.pred(change), lambda: ".take(%d)" % r.randint(0, 3), lambda: ".skip(%d)" % r.randint(0, 2),
                           lambda: ".step_by(%d)" % r.randint(1, 3), lambda: ".take_while(%s)" % s.pred(change)])()
        return e

    def stmt(s, d):
        r = s.r
        if r.random() < .4: return s.thing()
        k = r.randint(0, 13)
        pad = "    " * (3 - d)
        if k <= 2:
            x = s.fresh("x")
            body = [s.bump()] + ([s.stmt(d - 1)] if d > 0 and r.random() < .3 else [])
            if r.random() < .3: body.append("zs.push(%s)" % x)
            if r.random() < .2: body.append("if %s { break }" % s.test(x))
            r.shuffle(body)
            body = [b for b in body if not b.startswith("if") or "break" not in b] + [b for b in body if b.startswith("if") and "break" in b]
            if any("break" in b for b in body) or len(body) > 0: return "for %s in %s { %s }" % (x, s.chain(), "; ".join(body))
        if k == 3: return s.let("%s.count()" % s.chain())
        if k == 4: return s.let("%s.fold(%s, |a, x| a +%% %s)" % (s.chain(), s.num(0), r.choice(["1", "x", "k"])))
        if k == 5: return s.let("(%s.position(%s) ?? %d)" % (s.chain(), s.pred(), r.choice([0, -1, 5])))
        if k == 6: return s.let("(if %s.%s(%s) { 1 } else { 0 })" % (s.chain(), r.choice(["any", "all"]), s.pred()))
        if k == 7: return s.let("(%s.%s() ?? %d)" % (s.chain(), r.choice(["max", "min"]), r.randint(-1, 3)))
        if k == 8: return s.let("%s.map(|x| \"a\").join(\"%s\").len()" % (s.chain(), r.choice(["", " "])))
        if k == 9: return "zs = %s.collect()" % s.chain()
        if k == 10: return r.choice(["zs.push(%s)" % s.num(0), "zs.clear()", "zs.reverse()", "zs.sort()", "if zs.len() > 0 { zs.pop() }", "zs.truncate(2)", "zs = xs.collect()", "zs.insert(0, k)"])
        if k == 11: return s.bump()
        if k == 12 and d > 0: return "if %s { %s } else { %s }" % (s.test(r.choice(s.ints)), s.stmt(0), s.stmt(0))
        x = s.fresh("x")
        return "%s.for_each(|%s| { %s })" % (s.chain(False), x, s.bump())

    def thing(s):
        """Structures, maps, texts, enums, closures"""
        r = s.r
        v, x = r.choice(s.ints), s.fresh("x")
        return r.choice([
            lambda: "b.add(%s)" % s.num(1), lambda: "%s = b.drop1()" % v, lambda: "b.all(%s)" % r.choice(["xs", "ys"]), lambda: "%s = b.count_if(%s)" % (v, s.pred()),
            lambda: "b.each1(|mut e| { e = e +% 1 })", lambda: "b.clean()", lambda: "{ let c = b; b.add(1); %s = c.size() }" % v,
            lambda: "for %s in b.xs { %s }" % (x, s.bump()), lambda: "for %s in mut b.xs { %s = %s +%% %s }" % (x, x, x, v),
            lambda: "q[%s] = %s" % (s.num(0), s.num(0)), lambda: "for %s in xs { q[%s] = %s }" % (x, x, v), lambda: "%s = q.get(%s) ?? %d" % (v, s.num(0), r.randint(-1, 2)),
            lambda: "for (%s, w) in q { %s }" % (x, s.bump()), lambda: "q.clear()", lambda: "%s = b2(q.contains(%s))" % (v, s.num(0)),
            lambda: "s += \"%s\"" % r.choice(["", "a", "bc"]), lambda: "s.clear()", lambda: "for %s in xs { s += \"a\" }" % x, lambda: "for %s in s.chars() { %s }" % (x, s.bump()),
            lambda: "%s = weigh(way(%s))" % (v, s.num(0)), lambda: "if let Right(e, f) = way(%s) { %s = e -%% f }" % (s.num(0), v),
            lambda: "match way(%s) { Left(e) => { %s = e }, Right(e, f) => { %s }, Stop => {} }" % (s.num(0), v, s.bump()),
            lambda: "%s = twice(%s, %s)" % (v, s.fun(), s.num(0)), lambda: "%s = upto(%s, %s)" % (v, r.choice(["3", "xs.len()"]), s.pred()),
            lambda: "{ mut c = 0; let up = |x: int| { c = c +%% x }; up(1); up(%s); %s = c }" % (s.num(0), v),
            lambda: "{ let c = %s; let f = |x: int| x +%% c; %s = 5; %s = f(1) }" % (v, v, r.choice(s.ints)),
            lambda: "for (i, %s) in xs.enumerate() { %s = %s +%% i }" % (x, v, v), lambda: "for (%s, w) in xs.zip(ys) { %s }" % (x, s.bump()),
            lambda: "for %s in xs.chunks(2) { %s = %s +%% %s.len() }" % (x, v, v, x), lambda: "for %s in xs.windows(2) { %s = %s +%% %s[1] }" % (x, v, v, x),
            lambda: "for %s in mut zs.chunks(2) { %s[0] = %s }" % (x, x, v), lambda: "for (i, %s) in mut zs.enumerate() { %s = i }" % (x, x),
            lambda: "%s = heavier(mut p, %s)" % (v, s.num(0)), lambda: "%s = heavier(mut u, %s)" % (v, s.num(0)), lambda: "%s = p.weight()" % v, lambda: "{ let d: [dyn Sized2] = [p, u]; for e in d { %s = %s +%% e.weight() } }" % (v, v),
            lambda: "%s = bump(mut n, %s)" % (v, s.num(0)), lambda: "both(mut n, mut m)", lambda: "wipe(mut zs, %s)" % s.num(0), lambda: "wipe(mut zs[zs.len() / 2..], %s)" % v,
            lambda: "while cut1(mut zs) { %s }" % s.bump(), lambda: "down(min(k, 5), mut %s)" % v,
            lambda: "%s = sums(%s) ?? %d" % (v, r.choice(["xs", "ys", "zs"]), r.randint(-1, 1)), lambda: "match small(%s) { Ok(e) => { %s = e }, Err(e) => { %s } }" % (s.num(0), v, s.bump()),
            lambda: "%s = adder(%s)(%s)" % (v, v, s.num(0)), lambda: "{ let f = adder(%s); %s = f(f(1)) }" % (s.num(0), v),
            lambda: "zs = xs.sorted()", lambda: "zs.retain(%s)" % s.pred(), lambda: "zs.extend(%s)" % s.chain(), lambda: "zs = [%s; 3]" % s.num(0),
            lambda: "{ let (e, f) = (%s, %s); %s = e -%% f }" % (s.num(0), s.num(0), v), lambda: "%s = xs.iter().rev().map(%s).last() ?? 0" % (v, s.fun()),
            lambda: "outer: for %s in xs { for w in ys { if w == %s { break outer }; %s } }" % (x, x, s.bump()),
            lambda: "while %s < %d { %s = %s +%% 1; %s }" % (v, r.randint(0, 4), v, v, s.bump().replace("= %s +" % v, "= %s +" % v)),
        ])()

    def let(s, e):
        if s.r.random() < .5: return "%s = %s" % (s.r.choice(s.ints), e)
        # Only at the top level a new name lives long enough
        s.late.append(e)
        return "%s = %s" % (s.r.choice(s.ints), e)

    def claim(s):
        r = s.r
        a, b = r.choice(s.ints), r.choice(s.ints + ["k", "xs.len()", "zs.len()", "0", "1", "b.n", "b.size()", "q.len()", "s.len()", "p.w", "u.ws.len()"])
        return r.choice(["%s == %s", "%s >= %s", "%s <= %s", "%s != %s", "%s > %s"]) % (r.choice([a, a, "zs.len()", "b.xs.len()", "b.n", "q.len()", "s.len()"]), b)

    def function(s, name):
        s.ints, s.late = ["n", "m"], []
        lines = ["mut n = 0", "mut m = %s" % s.r.choice(["0", "1", "k", "xs.len()"]), "mut zs: List<int> = []", "mut b = Bag(n: 0, xs: [])", "mut q = Map<int, int>()", "mut s = String()", "mut p = Box1(w: 0)", "mut u = Pile(ws: [])"]
        for _ in range(s.r.randint(1, 4)):
            lines.append(s.stmt(2))
            for _ in range(s.r.choice([1, 1, 2])):
                lines.append("@" + r_index(s.r) if s.r.random() < .15 else "@" + s.claim())
        return name, lines


def r_index(r): return r.choice(["#ys %s", "#xs %s", "#zs %s", "#b.xs %s"]) % r.choice(["n", "m", "n -% 1", "m +% 1"])


def write(fns, run):
    out, at, i = (HEAD + "fn b2(x: bool) -> int { if x { 1 } else { 0 } }").split("\n"), {}, 0
    for name, lines in fns:
        out.append("fn %s(xs: List<int>, ys: List<int>, k: int, g: int) {" % name)
        for l in lines:
            if l[0] != "@":
                out.append("    " + l)
                continue
            c = l[1:]
            i += 1
            if c[0] == "#":
                v, e = c[1:].split(" ", 1)
                out.append("    { let c = 0 <= %s && %s < %s.len(); print(f\"@%d {c}\") }" % (e, e, v, i) if run else "    if g == %d { print(%s[%s]) }" % (i, v, e))
                at[len(out)] = (i, "index", c)
            else:
                out.append("    { let c = %s; print(f\"@%d {c}\") }" % (c, i) if run else "    if g == %d { assert %s }" % (i, c))
                at[len(out)] = (i, "assert", c)
        out.append("}")
    out.append("fn main() {")
    if run:
        for name, _ in fns:
            for a, b, k in INPUTS: out.append("    %s(%s, %s, %d, 0)" % (name, a, b, k))
    out.append("}")
    return "\n".join(out) + "\n", at


def prove(text, name):
    p = os.path.join(TMP, "%s_%d.rush" % (name, os.getpid()))
    open(p, "w").write(text)
    lib = ["std/core/" + x for x in sorted(os.listdir(os.path.join(ROOT, "std", "core"))) if x.endswith(".rush")]
    return p, limit.run(["nice", "-n", "15", TOOL, "-v", *lib, p], 40, cwd=ROOT)


def main():
    seed, rounds = int(sys.argv[1]) if len(sys.argv) > 1 else 1, int(sys.argv[2]) if len(sys.argv) > 2 else 20
    os.makedirs(TMP, exist_ok=True)
    most, t0 = float(os.environ.get("SECONDS", "100")), time.time()
    n = {"functions": 0, "refused": 0, "proved": 0, "refuted": 0, "kept": 0, "reached": 0, "not run": 0, "slow": 0}
    holes = []
    for k in range(rounds):
        if time.time() - t0 > most: break
        r = random.Random(seed * 1000 + k)
        g = Gen(r)
        fns = [g.function("f%d" % i) for i in range(12)]
        # Functions that the checker refuses are left out
        for _ in range(12):
            text, at = write(fns, True)
            p = os.path.join(TMP, "run_%d.rush" % os.getpid())
            open(p, "w").write(text)
            st, out, err = limit.run(["nice", "-n", "15", RUSH, "--interp", p], 40, cwd=ROOT)
            bad = [int(x) for x in re.findall(r"error\[[^\n]*\n\s*--> [^\n]*run_\d+\.rush:(\d+):", out + err)] if "error[" in out + err else []
            if not bad: break
            starts = [i + 1 for i, l in enumerate(text.split("\n")) if re.match(r"fn f\d+\(", l)]
            gone = {max(x for x in range(len(starts)) if starts[x] <= b) for b in bad if b >= starts[0]}
            fns = [f for i, f in enumerate(fns) if i not in gone]
            n["refused"] += len(gone)
            if "SHOW" in os.environ:
                for b in bad: print("refused", text.split("\n")[b - 1].strip()[:150])
            if not fns: break
        if not fns: continue
        truth = {}
        for i, v in re.findall(r"@(\d+) (true|false)", out): truth.setdefault(int(i), set()).add(v)
        if not truth:
            n["not run"] += 1
            continue
        text, at = write(fns, False)
        p, (st, out, err) = prove(text, "chain")
        if st not in (0, 1):
            n["slow"] += 1
            holes.append((seed, k, "the tool ends with %s" % st, ""))
            continue
        n["functions"] += len(fns)
        for m in re.finditer(r"^  (\d+) (proved|refuted|kept|open) (assert|index) ", out, re.M):
            q = at.get(int(m[1]))
            if not q or q[1] != m[3]: continue
            n[m[2]] = n.get(m[2], 0) + 1
            t = truth.get(q[0], set())
            if m[2] != "kept" and t: n["reached"] += 1
            if m[2] == "proved" and "false" in t: holes.append((seed, k, "proved but false in a run", "line %s: %s" % (m[1], q[2])))
            if m[2] == "refuted" and "true" in t: holes.append((seed, k, "refuted but true in a run", "line %s: %s" % (m[1], q[2])))
        if holes and holes[-1][1] == k:
            open(os.path.join(TMP, "hole_%d_%d.rush" % (seed, k)), "w").write(text)
    print(n, "%.1f s" % (time.time() - t0))
    print("HOLES", len(holes))
    for h in holes[:20]: print("  seed %d round %d: %s %s" % h)
    return 1 if holes else 0


if __name__ == "__main__": sys.exit(main())
