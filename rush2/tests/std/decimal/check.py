#!/usr/bin/env python3
"""check.py write|fixed|parse COUNT SEED [--run COMMAND]   compares std/core/decimal.rush with exact arithmetic

write   the shortest text of f64, f32, f16 and bf16: for each number the shortest decimal is searched among fractions (oracle.py);
        for f64 this was compared with Python's repr
fixed   a given number of digits, whole numbers and other bases: Python's % formatting, which rounds the exact value half to even
parse   texts as floats of all types: Python's float() and exact fractions; many texts lie exactly in the middle of two floats or
        differ from it in the last of a hundred digits. Whole numbers: the grammar as a regular expression
COMMAND runs a program; without it the reference model does (tools/onmodel.py run).
"""
import os
import random
import re
import struct
import subprocess
import sys
import tempfile
from fractions import Fraction

import oracle

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../.."))
UNSIGNED = {"f64": "u64", "f32": "u32", "f16": "u16", "bf16": "u16"}


def bits(x):
    return struct.unpack("<Q", struct.pack("<d", x))[0]


def real(b):
    return struct.unpack("<d", struct.pack("<Q", b))[0]


def run(program, command):
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "digits.rush")
        open(p, "w").write(program)
        cmd = command.split() + [p] if command else [sys.executable, os.path.join(ROOT, "tools/onmodel.py"), "run", p, "--time", "300"]
        r = subprocess.run(cmd, capture_output=True, text=True, stdin=subprocess.DEVNULL)
        return [l for l in r.stdout.split("\n") if l and not l.startswith("= ")], r.stderr


# ---- the shortest text ------------------------------------------------------------------------------------------------
def write_cases(n, rnd):
    cases = [("f64", b) for b in oracle.sample64(n, rnd)] + [("bf16", 1), ("f16", 1), ("f32", 1), ("f64", 1)]
    for kind in ("f32", "f16", "bf16"):
        d, w = oracle.FORMS[kind]
        for i in range(n // 2):
            k = i % 4
            if k < 2:
                b = rnd.getrandbits(d + w + 1)
            elif k == 2:
                b = (rnd.randint(0, (1 << w) - 1) << d) + rnd.choice([0, 1, (1 << d) - 1])
            else:
                b = oracle.nearest(Fraction(rnd.randint(1, 9999)) * Fraction(10) ** rnd.randint(-8, 4), kind)
            cases.append((kind, b))
    src = """fn show<T: Float>(x: T) { mut out: [u8; 32] = [0; 32]; let n = decimal.write_float(x, mut out); print(str.from_utf8(out[..n]) ?? "?") }
"""
    main, want, names = "fn main() {\n", [], []
    for kind, u in UNSIGNED.items():
        bs = [b for k, b in cases if k == kind]
        src += "const %s_BITS: [%s; %d] = [%s]\n" % (kind.upper(), u, len(bs), ", ".join("0x%x" % b for b in bs))
        main += "    for b in %s_BITS { show(%s.from_bits(b)) }\n" % (kind.upper(), kind)
        want += [oracle.text(b, kind) for b in bs]
        names += ["%s with the bits 0x%x" % (kind, b) for b in bs]
    return src + main + "}\n", names, want


# ---- a given number of digits -----------------------------------------------------------------------------------------
def scientific(x, p):
    m, e = ("%.*e" % (p, x)).split("e")
    return m + "e%d" % int(e)


def in_base(v, r):
    s = ""
    while True:
        s = "0123456789abcdefghijklmnopqrstuvwxyz"[v % r] + s
        v //= r
        if not v:
            return s


def fixed_cases(n, rnd):
    lines, want = [], []

    def both(b, p):
        x = real(b)
        lines.append("fixed(f64.from_bits(u64(0x%x)), %d)" % (b, p))
        want.append("%.*f" % (p, x))
        lines.append("scientific(f64.from_bits(u64(0x%x)), %d)" % (b, p))
        want.append(scientific(x, p))
    for b in oracle.sample64(n, rnd):
        if real(b) - real(b) == 0:
            both(b, rnd.choice([0, 0, 1, 2, 2, 3, 6, 10, 17, 19, 20, 25, 40, 60]))
    for i in range(n // 4):                                                      # halves of the last place, and one place less
        p = rnd.randint(0, 12)
        b = bits((2 * rnd.randint(0, 10 ** 4) + 1) / 2 ** (p + 1))
        both(b, p)
        both(b, max(p - 1, 0))
    for i in range(n // 4):
        v = rnd.getrandbits(rnd.randint(1, 63)) * rnd.choice([1, -1])
        lines.append("whole(%d)" % v)
        want.append(str(v))
        v, r = rnd.getrandbits(rnd.randint(1, 64)), rnd.choice([2, 3, 8, 10, 16, 36])
        lines.append("base(0x%x, %d)" % (v, r))
        want.append(in_base(v, r))
    lines += ["whole(int.MIN)", "base(u64.MAX, 10)", "base(0, 7)"]
    want += [str(-2 ** 63), str(2 ** 64 - 1), "0"]
    src = """fn say(b: [u8]) { print(str.from_utf8(b) ?? "?") }
fn fixed(x: f64, p: int) { mut out: List<u8> = [0; decimal.fixed_room(x, p)]; let n = decimal.write_fixed(x, p, mut out); say(out[..n]) }
fn scientific(x: f64, p: int) { mut out: List<u8> = [0; 32 + p]; let n = decimal.write_scientific(x, p, mut out); say(out[..n]) }
fn whole(x: int) { mut out: [u8; 32] = [0; 32]; let n = decimal.write_int(x, mut out); say(out[..n]) }
fn base(x: u64, r: int) { mut out: [u8; 64] = [0; 64]; let n = decimal.write_u64(x, mut out, r); say(out[..n]) }
"""
    return src + "fn main() {\n    " + "\n    ".join(lines) + "\n}\n", lines, want


# ---- reading ----------------------------------------------------------------------------------------------------------
def exact_text(x):
    """All digits of a fraction whose denominator is a power of two"""
    k = x.denominator.bit_length() - 1
    s = str(x.numerator * 5 ** k)
    return s if k == 0 else s.rjust(k + 1, "0")[:-k] + "." + s.rjust(k + 1, "0")[-k:]


KNOWN = ["0", "0.0", "00012", ".5", "5.", "1e400", "1e-400", "0e999999999999999999999", "1e-99999999999999999999", "1" + "0" * 400, "0." + "0" * 400 + "1e400",
         "1_000.5", "1e1_0", "9007199254740993", "9007199254740992.5", "2.2250738585072011e-308", "4.9406564584124654e-324", "2.4703282292062327e-324",
         "2.4703282292062328e-324", "1.7976931348623158e308", "1.7976931348623159e308", str(2 ** 1024 - 2 ** 970), str(2 ** 1024 - 2 ** 970 - 1),
         "3.4028235677973366e38", "16777217", "33554435", "7.006492321624085e-46", "7.006492321624086e-46"]


def number_text(kind, rnd):
    d, w = oracle.FORMS[kind]
    k = rnd.randrange(9)
    if k == 0:
        return repr(real(rnd.getrandbits(63))).replace("nan", "1").replace("inf", "2")
    if k == 1:
        return "%d.%d" % (rnd.randrange(10 ** rnd.randint(1, 6)), rnd.randrange(10 ** rnd.randint(1, 12)))
    if k == 2:
        return "%de%d" % (rnd.randrange(10 ** rnd.randint(1, 25)), rnd.randint(-60, 60))
    if k in (3, 4, 5):                                                           # the middle of two floats, a little more, a little less
        top = ((1 << w) - 1 << d) - 1
        near = (max(rnd.randrange(1, 60) + (1 << w - 1) - 30, 1) << d) + rnd.getrandbits(d) if w > 5 else rnd.randrange(top)
        b = min(near if rnd.random() < .5 else rnd.randrange(top), top)
        lo, hi = oracle.value(b, kind), oracle.value(b + 1, kind)
        if hi == "inf":
            hi = 2 * lo - oracle.value(b - 1, kind)
        t = exact_text((lo + hi) / 2)
        if len(t) > 500 and rnd.random() < .7:
            t = "%d.%d" % (rnd.randrange(99), rnd.randrange(10 ** 9))
        if k == 4:
            t += ("" if "." in t else ".") + "0" * rnd.randint(0, 30) + "1"
        if k == 5:
            i = len(t.rstrip("0.")) - 1
            if i > 0 and t[i] != ".":
                t = t[:i] + str(int(t[i]) - 1) + t[i + 1:] + ("9" * rnd.randint(1, 20) if "." in t else "")
        return t
    if k == 6:
        return "0." + "0" * rnd.randint(0, 40) + str(rnd.getrandbits(rnd.randint(1, 90))) + "e%d" % rnd.randint(-10, 50)
    if k == 7:
        return str(rnd.getrandbits(rnd.randint(1, 200))) + "0" * rnd.randint(0, 30) + rnd.choice(["", ".", ".5", "e-20"])
    return rnd.choice(KNOWN)


def read_float(t, kind):
    """The bits of the number in a text without a sign"""
    m, _, e = t.replace("_", "").lower().partition("e")
    e = int(e or 0)
    d, w = oracle.FORMS[kind]
    if abs(e) > 5000:
        return 0 if e < 0 or not m.strip("0.") else (1 << w) - 1 << d
    if kind == "f64":
        return bits(float(t.replace("_", "")))
    return oracle.nearest(Fraction("0" + m if m[0] == "." else m) * Fraction(10) ** e, kind)


WHOLE = re.compile(r"([+-]?)(?:0[xX]([0-9a-fA-F]+(?:_[0-9a-fA-F]+)*)|0[bB]([01]+(?:_[01]+)*)|0[oO]([0-7]+(?:_[0-7]+)*)|([0-9]+(?:_[0-9]+)*))", re.ASCII)


def read_whole(t, least, most):
    m = WHOLE.fullmatch(t)
    if not m:
        return "no"
    v = next(int(g.replace("_", ""), r) for g, r in zip(m.groups()[1:], (16, 2, 8, 10)) if g)
    v = -v if m[1] == "-" else v
    return str(v) if least <= v <= most else "no"


def parse_cases(n, rnd):
    lines, want = [], []
    for i in range(n):
        kind = ("f64", "f64", "f32", "f16", "bf16")[i % 5]
        t, minus = number_text(kind, rnd), rnd.random() < .2
        b = read_float(t, kind) | minus << sum(oracle.FORMS[kind])
        lines.append('float_%s("%s")' % (kind, ("-" if minus else rnd.choice(["", "", "+"])) + t))
        want.append(str(b))
    for t in ["", "-", "+", ".", "-.", "e5", ".e5", "1e", "1e+", "1e-", "1 ", " 1", "1.2.3", "--1", "+-1", "1_", "_1", "1__0", "1_.5", "1._5", "1e_5", "1e5_", "0x10", "1f",
              "in", "infinit", "infinityy", "na", "nann", "\uff11", "1,5", "1e5.", "0b1", "\\0", "1\\0", "- 1", "1e 5"]:
        lines.append('float_f64("%s")' % t)
        want.append("no")
    for t, b in [("inf", 0x7ff << 52), ("-inf", 0xfff << 52), ("+Infinity", 0x7ff << 52), ("NaN", 0x7ff8 << 48), ("nan", 0x7ff8 << 48), ("-NAN", 0x7ff8 << 48)]:
        lines.append('float_f64("%s")' % t)
        want.append(str(b))
    ranges = [(-2 ** 63, 2 ** 63 - 1), (-128, 127), (0, 255), (0, 2 ** 32 - 1)]
    for i in range(n):
        least, most = rnd.choice(ranges)
        v = rnd.choice([rnd.getrandbits(rnd.randint(1, 66)), rnd.randrange(300), most + rnd.randint(-1, 1), -least + rnd.randint(-1, 1)])
        a = abs(v)
        t = rnd.choice(["", "", "", "-", "+"]) + rnd.choice([str(v), str(v), "0x%x" % a, "0b" + bin(a)[2:], "0o%o" % a, "{:_}".format(v), "000%d" % a, "%X" % a])
        if rnd.random() < .15:
            j = rnd.randrange(len(t) + 1)
            t = t[:j] + rnd.choice("_ x-0g.") + t[j:]
        lines.append('whole("%s", %s, %d)' % (t, "int.MIN" if least < -200 else least, most))
        want.append(read_whole(t, least, most))
        if t[0] != "-":
            lines.append('unsigned("%s")' % t)
            want.append(read_whole(t, 0, 2 ** 64 - 1))
    src = ""
    for kind, u in UNSIGNED.items():
        src += 'fn float_%s(t: str) { print(match decimal.parse_float<%s>(t) { Ok(x) => f"{%s.from_bits(x)}", Err(_) => "no" }) }\n' % (kind, kind, u)
    src += '''fn whole(t: str, least: int, most: int) { print(match decimal.parse_int(t, least, most) { Ok(x) => f"{x}", Err(_) => "no" }) }
fn unsigned(t: str) { print(match decimal.parse_u64(t, u64.MAX) { Ok(x) => f"{x}", Err(_) => "no" }) }
'''
    return src + "fn main() {\n    " + "\n    ".join(lines) + "\n}\n", lines, want


def main():
    args = sys.argv[1:]
    command = ""
    if "--run" in args:
        i = args.index("--run")
        command = args[i + 1]
        del args[i:i + 2]
    what, n, seed = args[0], int(args[1]), int(args[2])
    program, names, want = {"write": write_cases, "fixed": fixed_cases, "parse": parse_cases}[what](n, random.Random(seed))
    got, err = run(program, command)
    wrong = [(a, g, w) for a, g, w in zip(names, got, want) if g != w]
    for a, g, w in wrong[:20]:
        print("%s: %s, not %s" % (a[:200], g[:200], w[:200]))
    if len(got) != len(want):
        print("%d answers of %d: %s %s" % (len(got), len(want), got[-1:], err[-500:]))
    print("%s: %d texts, %d wrong" % (what, len(want), len(wrong) + abs(len(want) - len(got))))
    return bool(wrong) or len(got) != len(want)


if __name__ == "__main__":
    sys.exit(main())
