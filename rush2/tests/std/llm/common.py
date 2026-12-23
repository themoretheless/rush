"""What the tests of tensors, model files and language models share: running a program, exact rounding, readable differences."""
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from fractions import Fraction

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
RUN = os.environ.get("RUSH_RUN") or "%s %s/tools/onmodel.py run {} --time %s" % (sys.executable, TOP, os.environ.get("RUSH_TIME", "300"))

ONMODEL = "onmodel" in RUN                               # the reference model is slow: fewer repetitions


class Bad(Exception):
    pass


def rush(text, name="t", files={}, allow=()):
    """The output of a program, line by line. RUSH_RUN is the command, {} stands for the file. files: names and bytes of files in the folder of
    the program, which it may read without a question (5.1); allow: what else this one program may reach, as on the command line."""
    d = tempfile.mkdtemp(prefix="rush-llm-")
    p = os.path.join(d, name + ".rush")
    with open(p, "w", encoding="utf-8") as f:
        f.write(text)
    for n, b in files.items():
        with open(os.path.join(d, n), "wb") as f:
            f.write(b)
    r = subprocess.run(RUN.replace("{}", " ".join(["--allow " + a for a in allow] + [p])).split(), stdin=subprocess.DEVNULL, capture_output=True, text=True, cwd=d)
    if r.returncode != 0:
        raise Bad("%s: status %d\n%s%s" % (p, r.returncode, r.stdout[-1500:], r.stderr[-1500:]))
    shutil.rmtree(d)
    return r.stdout.split("\n")[:-1]


def nearest(q, bits=24, least=-149, most=128):
    """The float with `bits` bits of precision nearest to the rational q, ties to even; the default is f32."""
    q = Fraction(q)
    if q == 0:
        return 0.0
    a, e = abs(q), 0
    e = a.numerator.bit_length() - a.denominator.bit_length()
    if Fraction(2) ** e > a:
        e -= 1
    u = max(e - bits + 1, least)
    x = a / Fraction(2) ** u
    k = x.numerator // x.denominator
    r = x - k
    if r > Fraction(1, 2) or r == Fraction(1, 2) and k & 1:
        k += 1
    y = Fraction(k) * Fraction(2) ** u
    y = float("inf") if y >= Fraction(2) ** most else float(y)
    return y if q > 0 else -y


def f16(b):
    return struct.unpack("<e", b)[0]


def hex_of(b):
    return "".join("%02x" % x for x in b)


def bits(x):
    return struct.unpack("<I", struct.pack("<f", x))[0]


def same(what, got, want):
    """Two lists of texts that have to be equal."""
    if len(got) != len(want):
        raise Bad("%s: %d lines, %d expected; the last one is %r" % (what, len(got), len(want), got[-1][:200] if got else ""))
    for i, (a, b) in enumerate(zip(got, want)):
        if a != b:
            raise Bad("%s: line %d is %s, expected %s" % (what, i + 1, a[:200], b[:200]))


def main(parts):
    """Runs the parts named on the command line, or all; one line for each failure and one at the end."""
    names = [a for a in sys.argv[1:] if not a.startswith("-")] or list(parts)
    bad, said = 0, []
    for n in names:
        try:
            said.append("%s %s" % (n, parts[n]()))
        except Bad as e:
            bad += 1
            print("%s: %s" % (n, e))
    print("%s: %s" % (re.sub(r"\.py$", "", os.path.basename(sys.argv[0])), "; ".join(said) if not bad else "%d of %d parts failed" % (bad, len(names))))
    sys.exit(bad > 0)
