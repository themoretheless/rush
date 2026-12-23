"""What the comparisons of the text modules share: run a program of many cases, compare line by line"""
import os
import random
import subprocess
import sys
import tempfile

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../.."))


def quote(s):
    """A text as a literal of the language"""
    out = []
    for c in s:
        if c in "\"\\":
            out.append("\\" + c)
        elif " " <= c <= "~":
            out.append(c)
        else:
            out.append("\\u{%x}" % ord(c))
    return '"' + "".join(out) + '"'


def bytes_of(b):
    return 'b"' + "".join("\\x%02x" % c for c in b) + '"'


def run(program):
    """The lines that the program prints. RUSH=COMMAND runs it with a compiler, otherwise the reference model does"""
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "cases.rush")
        with open(p, "w") as f:
            f.write(program)
        command = os.environ.get("RUSH", "").split()
        cmd = command + [p] if command else [sys.executable, os.path.join(ROOT, "tools/onmodel.py"), "run", p, "--time", "300"]
        r = subprocess.run(cmd, capture_output=True, stdin=subprocess.DEVNULL)
        r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")     # text=True would make lines of \r
        return [l for l in r.stdout.split("\n") if l and not l.startswith("= ")], r.stderr


def compare(name, head, cases):
    """cases: (statement that prints one line that is not empty, that line). Gives the number of mistakes"""
    program = head + "\nfn main() {\n    " + "\n    ".join(c[0] for c in cases) + "\n}\n"
    got, err = run(program)
    wrong = [(c, g) for c, g in zip(cases, got) if c[1] != g]
    for c, g in wrong[:12]:
        print("%s\n   gave %s\n   not  %s" % (c[0][:300], g[:300], c[1][:300]))
    if len(got) != len(cases):
        print("%s: %d answers of %d; the last: %s; %s" % (name, len(got), len(cases), got[-1:], err[-600:]))
    n = len(wrong) + abs(len(cases) - len(got))
    print("%s: %d cases, %d wrong" % (name, len(cases), n))
    return n


def arguments(count):
    """COUNT and SEED from the command line"""
    n = int(sys.argv[1]) if len(sys.argv) > 1 else count
    return n, random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 1)


def damaged(b, rnd):
    """The same bytes cut, with others put in, changed, or twice"""
    b = bytearray(b)
    for _ in range(rnd.choice([1, 1, 1, 2, 4])):
        i = rnd.randrange(len(b) + 1)
        k = rnd.randrange(5)
        if k == 0:
            del b[i:]
        elif k == 1:
            b[i:i] = bytes([rnd.randrange(256)])
        elif k == 2 and i < len(b):
            b[i] = rnd.randrange(256)
        elif k == 3:
            del b[i:i + rnd.randint(1, 4)]
        else:
            j = rnd.randrange(len(b) + 1)
            b[i:i] = b[min(i, j):max(i, j)][:20]
    return bytes(b)
