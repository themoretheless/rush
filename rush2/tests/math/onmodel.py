#!/usr/bin/env python3
"""onmodel.py examples [MODULE...]     runs the examples in the comments of std/MODULE.rush on the reference model
onmodel.py compare FILE             computes the lines of FILE (made by dump.c) again with std/math.rush, bit by bit
onmodel.py run FILE [MODULE...]     runs a program with these modules
onmodel.py numbers FILE             prints the numbers that the function `numbers` of FILE gives, in hexadecimal digits

The reference model of the language (tests/lang/tools/model) reads the real source, so this is the second machine for
the numeric library as long as the compiler does not run it.
"""
import math
import os
import re
import struct
import sys
import threading
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.environ.get("RUSH_MODEL") or os.path.join(ROOT, "tests/lang/tools/model"))
import interp  # noqa: E402
import lib  # noqa: E402
import parser  # noqa: E402
from lexer import Ask, Reject  # noqa: E402
from parser import N  # noqa: E402
from values import FLOATS, INTS, Flt, Int, RangeV, Trap, TupV  # noqa: E402

OURS = ["math", "rand", "stats", "linalg", "fft", "interp", "integrate", "optim"]


# the methods of floats that std/math.rush defines itself
OWN = set(re.findall(r"^    (?:@.*\) )?fn (\w+)\(self", open(os.path.join(ROOT, "std/math.rush")).read(), re.M))
# names of the library that the model may not know yet, with the older ones
OLD = {"from_bits": "bits", "wrapping": "wrap", "saturating": "sat", "round_ties_even": "round_even", "rotate_left": "rotl", "rotate_right": "rotr", "widening_mul": "mul_wide"}


class Lib(lib.Lib):
    """T.saturating of floats: the nearest value of the type, 0 for NaN (std/core/num.rush); the model leaves it open.
    The elementary functions as methods come from std/math.rush and not from the model."""

    def has(self, v, name):
        if isinstance(v, Flt):
            return name not in OWN and (name in ("copysign", "signum", "round_ties_even") or super().has(v, name))
        if isinstance(v, RangeV) and name == "at":
            return True
        return super().has(v, OLD.get(name, name)) or super().has(v, name)

    def static_field(self, t, name, n, env, want):
        ty = getattr(t, "t", None)
        big = {"f32": (2.0 ** -126, (2 - 2.0 ** -23) * 2.0 ** 127), "f64": (2.0 ** -1022, sys.float_info.max)}
        if isinstance(ty, str) and ty in big and name in ("MIN_POSITIVE", "MAX", "MIN", "NAN"):
            return Flt({"MIN_POSITIVE": big[ty][0], "MAX": big[ty][1], "MIN": -big[ty][1], "NAN": math.nan}[name], ty)
        return super().static_field(t, name, n, env, want)

    def static_call(self, ty, name, targs, n, f, env, want):
        if name == "saturating" and ty in INTS:
            v = self.m.ev(n.args[0].e, env)
            if isinstance(v, Flt):
                top = (1 << INTS[ty] - (ty[0] == "i")) - 1
                low = -top - 1 if ty[0] == "i" else 0
                x = v.v
                return Int(0 if x != x else top if x > top else low if x < low else int(x), ty)
        if name == "from_bits" and (ty in FLOATS or ty in INTS):
            return self.bits(ty, self.m.ev(n.args[0].e, env), n.line)
        if name == "widening_mul" and ty == "u64":
            a, b = (self.num_arg(n, i, env, "u64") for i in (0, 1))
            return TupV([Int(a * b & (1 << 64) - 1, "u64"), Int(a * b >> 64, "u64")])
        if name in ("wrapping", "saturating") and ty in INTS:
            name = OLD[name]
        return super().static_call(ty, name, targs, n, f, env, want)

    def method(self, p, v, name, targs, n, f, env, want):
        if isinstance(v, RangeV) and name == "at":
            return Int(v.a + self.num_arg(n, 0, env, "int"), v.t)
        if isinstance(v, Flt) and name in ("copysign", "signum"):
            s = self.m.ev(n.args[0].e, env) if n.args else v
            s = float(s.v)
            if name == "signum" and s != s:
                return v
            return Flt(math.copysign(v.v if name == "copysign" else 1.0, s), v.t)
        if isinstance(v, Flt) and name == "round_ties_even" and name not in lib.FLTM or isinstance(v, Int) and name in OLD and name not in lib.INTM:
            name = OLD[name]
        return super().method(p, v, name, targs, n, f, env, want)


def modules(names):
    out = {}
    for n in names:
        p = os.path.join(ROOT, "std", n + ".rush")
        if os.path.exists(p):
            out[n] = open(p, encoding="utf-8").read()
    return out


class Machine(interp.Interp):
    """What the model does not know yet: T(x) for a parameter that stands for a number, the type Range"""

    def call_name(self, n, f, targs, env, want):
        t = env.fr.tenv.get(f.name)
        if t in FLOATS or t in INTS:
            f = N("name", f, name=t)
        return super().call_name(n, f, targs, env, want)

    def ty(self, n, fr):
        if n.k == "tname" and n.path == ["Range"] and "Range" not in self.names:
            return ("Range", "int")
        return super().ty(n, fr)


def fields(self, *a):
    """`pub` in front of a field"""
    t, u = self.tok, self.peek()
    return is_item(self, *a) and not (t.v == "pub" and u.k == "name" and self.peek(2).v == ":")


is_item, parser.Parser.is_item = parser.Parser.is_item, fields
if not hasattr(lib, "TmpP"):
    lib.TmpP = interp.TmpP


def machine(text, names):
    mods = modules(names)
    interp.MODULES = set(interp.MODULES) - set(mods)
    lib.Lib, keep = Lib, lib.Lib
    try:
        return Machine(dict({"main": text}, **mods))
    finally:
        lib.Lib = keep


def attempt(text, names, functions=()):
    """What went wrong with the program, None when it ended well; with functions: {name of a function that failed: why}"""
    m = None
    try:
        m = machine(text, names)
        s = m.run()
        failed = {f: trouble(lambda: m.call_fn(m.names[f][0], [], 0)) for f in functions}
        m.lib.finish(None, 0)
        bad = {f: b for f, b in failed.items() if b} if functions else None if s == 0 else "status %d" % s
    except Exception:
        def again():
            raise
        bad = trouble(again)
    if m is not None:
        for x in m.out + m.err:
            print(x)
        m.lib.shut()
    return bad


def trouble(f):
    bad = None
    try:
        f()
    except Reject as e:
        bad = "%d:%d: %s: %s" % (e.line, e.col, e.code, e.msg)
    except Trap as e:
        bad = "line %d: %s" % (e.line, e.msg)
    except Ask as e:
        bad = str(e)
    except Exception:
        bad = traceback.format_exc()[-300:]
    return bad


def examples(path):
    """(line, program) of the examples in the comments: ```expression``` within a line, or lines between ``` and ```;
    and the names of public functions without one"""
    out, bare, block, start, had = [], [], None, 0, False
    for i, l in enumerate(open(path, encoding="utf-8"), 1):
        s = l.strip()
        if s.startswith("///"):
            t = s[3:].removeprefix(" ")
            if t.strip() == "```":
                if block is None:
                    block, start = [], i
                else:
                    out.append((start, "\n".join(block)))
                    block, had = None, True
            elif block is not None:
                block.append(t)
            for x in re.findall(r"```(.+?)```", t):
                *first, last = x.split("; ")
                out.append((i, "\n".join(first + ["assert " + last])))
                had = True
            continue
        g = re.match(r"\s*pub (?:extern )?fn (\w+)", l)
        if g and not had:
            bare.append(g.group(1))
        if s and not s.startswith("@"):
            had = False
    return out, bare


def main():
    what, args = sys.argv[1], sys.argv[2:]
    failed = 0
    if what == "run":
        bad = attempt(open(args[0], encoding="utf-8").read(), args[1:] or OURS)
        if bad:
            print(bad)
        return bad is not None
    if what == "numbers":
        bad = attempt(open(args[0], encoding="utf-8").read() + '\nfor x in numbers() { print(f"{x:x}") }\n', OURS)
        if bad:
            print(bad)
        return bad is not None
    if what == "examples":
        count = 0
        for n in args or OURS:
            p = os.path.join(ROOT, "std", n + ".rush")
            if not os.path.exists(p):
                continue
            ex, bare = examples(p)
            count += len(ex)
            at = {"example_%d" % i: x for i, x in enumerate(ex)}
            bad = attempt("\n".join("fn %s() {\n%s\n}" % (f, x[1]) for f, x in at.items()), OURS, list(at)) if ex else {}
            for f, why in bad.items() if isinstance(bad, dict) else [("example_0", bad)]:
                failed += 1
                print("std/%s.rush:%d: %s" % (n, at[f][0], why))
            if bare:
                print("std/%s.rush: without an example: %s" % (n, ", ".join(bare)))
        print("examples: %d ran, %d failed" % (count, failed))
        return failed > 0 or count == 0
    if what == "compare":
        m = machine("", ["math"])
        m.run()
        count = 0
        for l in open(args[0]):
            name, t, x, y, want = l.split()
            k = {"f32": ("<I", "<f"), "f64": ("<Q", "<d")}[t]

            def number(h):
                return Flt(struct.unpack(k[1], struct.pack(k[0], int(h, 16)))[0], t)
            d = m.mods["math"].decls[name]
            a = [number(x)] + ([number(y)] if len(d.params) == 2 else [])
            count += 1
            try:
                got = m.call_fn(d, a, 0).v
            except (Reject, Trap, Ask) as e:
                failed += 1
                if failed <= 20:
                    print("%s<%s>(%s, %s): line %d: %s" % (name, t, x, y, e.line, e.msg))
                continue
            b = struct.unpack(k[0], struct.pack(k[1], got))[0]
            w = int(want, 16)
            if b != w and not (got != got and number(want).v != number(want).v):
                failed += 1
                if failed <= 20:
                    print("%s<%s>(%s, %s): %x on the model, %s in C" % (name, t, x, y, b, want))
        print("compare: %d results, %d differ" % (count, failed))
        return failed > 0 or count == 0
    print(__doc__)
    return 2


def go():
    try:
        s = int(main())
    except Exception:
        print(traceback.format_exc()[-300:])
        s = 70
    sys.stdout.flush()
    os._exit(s)


if __name__ == "__main__":
    sys.setrecursionlimit(20000)
    threading.stack_size(256 << 20)
    t = threading.Thread(target=go)
    t.start()
    t.join()
