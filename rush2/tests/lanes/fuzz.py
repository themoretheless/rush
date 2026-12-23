#!/usr/bin/env python3
"""Random loops that add something up: the compiler with the interpreter of RIR against the reference model (tests/lang/tools/model).

  python3 tests/lanes/fuzz.py COUNT [SEED] [--keep DIR]      COUNT programs of about 12 functions each, the seeds from SEED on
  python3 tests/lanes/fuzz.py --show SEED                    the program of one seed

RUSHI = how a program is run, default tests/lanes/rushi.sh. A difference ends with status 1; the program is kept in DIR (build/lanes)."""
import os
import random
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.dirname(os.path.dirname(HERE))
RUSHI = os.environ.get("RUSHI", os.path.join(HERE, "rushi.sh"))
MODEL = [sys.executable, os.path.join(TOP, "tests", "lang", "tools", "model")]

COUNTS = [0, 1, 2, 3, 5, 8, 14, 15, 16, 17, 18, 31, 32, 33, 40, 63, 64, 65, 100]


class Gen:
    def __init__(self, seed):
        self.r = random.Random(seed)
        self.big = seed % 7 == 3                       # integers near the limits of 64 bits
        self.odd = seed % 5 == 2                       # NaN, infinities, denormals among the floats
        self.long = seed % 41 == 5                     # more than one block

    def pick(self, *xs):
        return self.r.choice(xs)

    def chance(self, p):
        return self.r.random() < p

    # ---- values
    def flt(self, t):
        r = self.r
        if self.odd and self.chance(0.06):
            return r.choice([f"{t}.INFINITY", f"-{t}.INFINITY", f"{t}.NAN", "-0.0", "0.0", "1e-45" if t == "f32" else "5e-324", "3e38" if t == "f32" else "1.5e308"])
        x = r.choice([1.0, -1.0]) * r.random() * 10.0 ** r.randint(-6, 9)
        return repr(round(x, 9)) if abs(x) > 1e-3 else "%.12f" % x

    def num(self, t):
        r = self.r
        lim = {"int": (-2**63, 2**63 - 1), "u64": (0, 2**64 - 1), "i32": (-2**31, 2**31 - 1), "u32": (0, 2**32 - 1), "i16": (-2**15, 2**15 - 1), "u8": (0, 255), "i8": (-128, 127), "u16": (0, 65535)}[t]
        if t in ("int", "u64") and not self.big:
            lim = (max(lim[0], -10**12), 10**12)
        k = r.randint(0, 5) if not self.big or t not in ("int", "u64") else r.choice([0, 0, 0, 0, 1, 1, 1, 3, 5])
        x = r.randint(max(lim[0], -9), 9) if k < 2 else r.randint(*lim) if k < 5 else r.choice(lim)
        if x == -2**63:
            x += 1
        return str(x)

    def data(self):
        """The runs of a program: name, type of the elements, text of the declarations."""
        out = []
        self.n = self.r.choice(COUNTS) if self.chance(0.8) else self.r.randint(0, 130)
        for name, t in (("xs", "f64"), ("ys", "f64"), ("us", "f32"), ("vs", "f32"), ("ns", "int"), ("ms", "int"), ("bs", "u8"), ("ws", "i32"), ("hs", "i16"), ("qs", "u64")):
            f = t[0] == "f"
            items = ", ".join((self.flt if f else self.num)(t) for _ in range(131))
            out.append(f"    let {name}_: [{t}] = [{items}]")
            out.append(f"    let {name} = {name}_[..{self.n}]")
        return out

    # ---- expressions of the type t; idx = names of numbers from 0 to n - 1
    def fexp(self, t, idx, deep=0):
        r = self.r
        k = r.randint(0, 11 if deep < 2 else 4)
        runs = ("xs", "ys") if t == "f64" else ("us", "vs")
        if k <= 4:
            if idx and self.chance(0.85):
                return f"{r.choice(runs)}[{r.choice(idx)}]"
            return self.pick("0.5", "1.0", "-2.0", "3.25", "0.1") if self.chance(0.7) or not idx else f"{t}({r.choice(idx)})"
        a, b = self.fexp(t, idx, deep + 1), self.fexp(t, idx, deep + 1)
        if k <= 7:
            return f"{self.par(a)} * {self.par(b)}"
        if k == 8:
            return f"({a} {self.pick('+', '-')} {b})"
        if k == 9:
            return f"{self.par(a)} * {self.par(b)} {self.pick('+', '-')} {self.par(self.fexp(t, idx, deep + 1))}"
        if k == 10:
            return f"-{self.par(a)}"
        return f"(if {self.cond(idx)} {{ {a} }} else {{ {b} }})"

    @staticmethod
    def par(x):
        return x if x.replace("_", "a").replace(".", "a").isalnum() or x.endswith("]") and " " not in x and x[0] != "-" else f"({x})"

    def iexp(self, t, idx, deep=0):
        r = self.r
        k = r.randint(0, 7 if deep < 2 else 3)
        if t == "u64":
            if k < 5 and idx:
                return self.pick(f"qs[{r.choice(idx)}]", f"u64(bs[{r.choice(idx)}])", "3")
            return self.pick("1", "7", "250")
        if t in ("i32", "u8", "i16"):
            run = {"i32": "ws", "u8": "bs", "i16": "hs"}[t]
            if idx and self.chance(0.6):
                return f"{run}[{r.choice(idx)}]" if t == "u8" else f"{run}[{r.choice(idx)}] % 1000" if t == "i32" else f"{run}[{r.choice(idx)}] % 100"
            return self.pick("1", "2", "3")
        if k <= 3:
            if idx and self.chance(0.8):
                i = r.choice(idx)
                if self.big:
                    return self.pick(f"ns[{i}]", f"ms[{i}]", f"ns[{i}]", i, f"int(ws[{i}])", f"int(bs[{i}])")
                return self.pick(f"ns[{i}]", f"ms[{i}]", i, f"int(ws[{i}])", f"int(bs[{i}])", f"int(hs[{i}])", f"int(bs[{i}]) * int(bs[{i}])", f"int(ws[{i}]) * int(hs[{i}])")
            return self.pick("1", "2", "100", "-3", "4096")
        if self.big:
            return f"(ns[{r.choice(idx)}] & 255)" if idx else "5"
        a, b = self.iexp(t, idx, deep + 1), self.iexp(t, idx, deep + 1)
        if k == 4:
            return f"({self.par(a)} % 1000) * ({self.par(b)} % 1000)"
        if k == 5:
            return f"({self.par(a)} - {self.par(b)})"
        if k == 6:
            return f"({self.par(a)} & 1023)"
        return f"(if {self.cond(idx)} {{ {a} }} else {{ {b} }})"

    def cond(self, idx):
        r = self.r
        if not idx:
            return "n > 20"
        i = r.choice(idx)
        return self.pick(f"xs[{i}] > 0.0", f"us[{i}] < 1.0", f"ns[{i}] % 3 == 0", f"{i} % 4 == 1", f"bs[{i}] > 100", f"{i} > 7", f"{i} < 20", f"ws[{i}] % 2 == 0")

    # ---- statements
    def change(self, idx, ind):
        name, t = self.r.choice(self.acc)
        if t[0] == "f":
            op = self.pick("+=", "+=", "+=", "-=", "*=" if name in self.prod else "+=")
            if name in self.prod:
                op = "*="
            e = self.fexp(t, idx)
            if op == "*=":
                e = self.pick("1.0000001", "0.999999", "-1.0", "1.5", "0.75") if self.chance(0.6) or not idx else f"(1.0 + {t}({self.r.choice(idx)}) * 0.001)"
            return [f"{ind}{name} {op} {e}"]
        op = self.pick("+=", "+=", "+=", "-=") if t not in ("u64", "u8") else "+="
        return [f"{ind}{name} {op} {self.iexp(t, idx)}"]

    def body(self, idx, ind, deep, budget, labels, left):
        """left: `break` and its relatives are allowed."""
        r = self.r
        out = []
        for _ in range(r.randint(1, 3)):
            k = r.randint(0, 19)
            if k < 10 or budget <= 0:
                out += self.change(idx, ind)
            elif k < 13:
                out.append(f"{ind}if {self.cond(idx)} {{")
                out += self.body(idx, ind + "    ", deep, budget - 1, labels, left)
                if self.chance(0.5):
                    out.append(f"{ind}}} else {{")
                    out += self.body(idx, ind + "    ", deep, budget - 1, labels, left)
                out.append(f"{ind}}}")
            elif k < 16 and deep < 3:
                out += self.loop(idx, ind, deep + 1, budget - 1, labels, left)
            elif k == 16 and labels:
                out.append(f"{ind}if {self.cond(idx)} {{ continue }}")
            elif k == 17 and labels and left:
                out.append(f"{ind}if {self.cond(idx)} {{ {self.pick('break', 'continue')} {self.r.choice(labels)} }}" if labels[-1] and None not in labels else f"{ind}if {self.cond(idx)} {{ break }}")
            elif k == 18 and left and deep > 0:
                out.append(f"{ind}if {self.cond(idx)} && {self.cond(idx)} {{ {self.leave} }}")
            elif k == 19 and self.chance(0.2):
                name, t = r.choice(self.acc)
                out.append(f"{ind}if {name} > {'10.0' if t[0] == 'f' else '10'} {{ seen += 1 }}")
            else:
                out += self.change(idx, ind)
        return out

    def loop(self, idx, ind, deep, budget, labels, left):
        r = self.r
        self.k += 1
        i = f"i{self.k}"
        small = deep > 1
        k = r.randint(0, 13)
        lab = f"'l{self.k}" if False else None
        name = f"l{self.k}"
        head = f"{name}: " if left and self.chance(0.5) else ""
        labs = labels + [name if head else None]
        inner = idx + [i]
        if k <= 3:
            hi = "n" if not small else str(min(self.n, r.choice([0, 1, 2, 3, 5, 16, 20])))
            out = [f"{ind}{head}for {i} in 0..{hi} {{"]
        elif k == 4:
            out = [f"{ind}{head}for ({i}, e{self.k}) in xs.enumerate() {{"] if not small else [f"{ind}{head}for {i} in 0..{min(self.n, 4)} {{"]
        elif k == 5:
            out = [f"{ind}{head}for {i}_ in ns {{", f"{ind}    let {i} = if n > 0 {{ ({i}_ & 1023) % n }} else {{ 0 }}"] if not small else [f"{ind}{head}for {i} in 0..{min(self.n, 2)} {{"]
        elif k == 6:
            out = [f"{ind}{head}strict for {i} in 0..{'n' if not small else min(self.n, 18)} {{"]
        elif k == 7:
            out = [f"{ind}{head}for {i} in 0..{'n' if not small else min(self.n, 18)} {{"]
        elif k == 8:
            j = f"j{self.k}"
            out = [f"{ind}{head}for ({i}, {j}) in (0..{min(self.n, 5)}, 0..{min(self.n, 7)}) {{"]
            inner = idx + [i, j]
        elif k == 9:
            out = [f"{ind}mut {i} = 0", f"{ind}{head}while {i} < {'n' if not small else min(self.n, 9)} {{"]
            return out + self.body(inner, ind + "    ", deep, budget, [], False) + [f"{ind}    {i} += 1", f"{ind}}}"]
        elif k == 10:
            out = [f"{ind}mut {i} = 0", f"{ind}{head}loop {{", f"{ind}    if {i} >= {'n' if not small else min(self.n, 9)} {{ break }}"]
            return out + self.body(inner, ind + "    ", deep, budget, [], False) + [f"{ind}    {i} += 1", f"{ind}}}"]
        elif k == 11 and self.long and not small:
            out = [f"{ind}{head}for {i}_ in 0..{r.choice([16383, 16384, 16385, 16400, 16415, 32769])} {{", f"{ind}    let {i} = if n > 0 {{ {i}_ % n }} else {{ 0 }}"]
            budget = 0
            if self.n == 0:
                inner = idx
        else:
            out = [f"{ind}{head}for {i} in 0..{'n' if not small else min(self.n, r.choice([4, 17]))} {{"]
        return out + self.body(inner, ind + "    ", deep, budget, labs, left) + [f"{ind}}}"]

    def function(self, no):
        r = self.r
        self.k = 0
        names = [("a", "f64"), ("b", "f64"), ("c", "f32"), ("p", "f64"), ("k", "int"), ("m", "int"), ("w", "i32"), ("z", "u64"), ("t.x", "f64"), ("t.i", "int"), ("t.y", "f32"), ("h", "u8")]
        self.acc = r.sample(names, r.randint(1, 4))
        if "h" in [x[0] for x in self.acc] and self.n > 0:
            self.acc = [x for x in self.acc if x[0] != "h"] or [("a", "f64")]
        self.prod = {"p"}
        self.leave = "return 1"
        out = [f"fn f{no}(xs: [f64], ys: [f64], us: [f32], vs: [f32], ns: [int], ms: [int], bs: [u8], ws: [i32], hs: [i16], qs: [u64]) -> int {{", "    let n = xs.len()"]
        out += [f"    mut a = {self.flt('f64')}", f"    mut b = {self.pick('0.0', '-0.0', '1.0')}", f"    mut c: f32 = {self.flt('f32')}", "    mut p = 1.0"]
        out += [f"    mut k = {self.num('int') if self.chance(0.3) else 0}", "    mut m = 0", f"    mut w: i32 = {self.pick(0, 1000, -5)}", "    mut z: u64 = 0", "    mut h: u8 = 0", "    mut seen = 0"]
        out += [f"    mut t = Rec(x: {self.pick('0.0', '1e16')}, i: {self.pick(0, 77)}, y: 0.0)"]
        for _ in range(r.randint(1, 2)):
            out += self.loop([], "    ", 1, 3, [], self.chance(0.3))
        out.append('    print(f"{bits(a)} {bits(b)} {bits32(c)} {bits(p)} {k} {m} {w} {z} {h} {bits(t.x)} {t.i} {bits32(t.y)} {seen}")')
        out += ["    0", "}"]
        return out

    def program(self):
        data = self.data()
        out = ["struct Rec { x: f64, i: int, y: f32 }",                    # the bits of NaN are not defined
               "fn bits(x: f64) -> u64 { if x != x { 1 } else { u64.from_bits(x) } }", "fn bits32(x: f32) -> u32 { if x != x { 1 } else { u32.from_bits(x) } }"]
        calls = []
        for no in range(2 if self.big else 12):
            out += self.function(no)
            calls.append(f"    print(f{no}(xs, ys, us, vs, ns, ms, bs, ws, hs, qs))")
        return "\n".join(out + ["fn main() {"] + data + calls + ["}"]) + "\n"


def run(cmd):
    p = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr


def main(argv):
    if argv[:1] == ["--show"]:
        print(Gen(int(argv[1])).program())
        return 0
    keep = os.path.join(TOP, "build", "lanes")
    if "--keep" in argv:
        at = argv.index("--keep")
        keep = argv[at + 1]
        argv = argv[:at] + argv[at + 2:]
    count, seed = int(argv[0]), int(argv[1]) if len(argv) > 1 else 1
    os.makedirs(keep, exist_ok=True)
    good = traps = skipped = 0
    for s in range(seed, seed + count):
        path = os.path.join(keep, f"fuzz{s}.rush")
        open(path, "w").write(Gen(s).program())
        a = run(MODEL + [path])
        if a[0] not in (0, 101):
            skipped += 1
            print(f"seed {s}: the model says {a[0]}: {a[2].strip().splitlines()[-1:]}")
            continue
        b = run([RUSHI, path])
        same = a[0] == b[0] and a[1] == b[1]
        if a[0] == 101:
            traps += 1
        if not same:
            print(f"seed {s}: DIFFERENT, status {b[0]} for {a[0]}: {path}")
            for i, (x, y) in enumerate(zip(a[1].splitlines() + ["(end)"], b[1].splitlines() + ["(end)"])):
                if x != y:
                    print(f"  line {i + 1}\n  model    {x}\n  compiler {y}")
                    break
            print("  " + "\n  ".join(b[2].strip().splitlines()[:6]))
            return 1
        good += 1
        os.unlink(path)
    print(f"fuzz: {good} programs alike ({traps} end with a trap), {skipped} skipped")
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
