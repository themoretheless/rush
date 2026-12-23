#!/usr/bin/env python3
"""check_diff.py [COUNT] [SEED]   std/diff.rush: what it prints is applied to the first text by /usr/bin/patch and must give the second one; for short
texts the number of changed lines is the smallest there is, by the table of all prefixes; the last cases are long texts without anything in common"""
import json
import os
import subprocess
import sys
import tempfile

from common import arguments, quote, run


def least(x, y):
    row = [0] * (len(y) + 1)
    for a in x:
        new = [0]
        for j, b in enumerate(y):
            new.append(row[j] + 1 if a == b else max(row[j + 1], new[j]))
        row = new
    return len(x) + len(y) - 2 * row[-1]


def main():
    n, rnd = arguments(100)
    cases = []
    for i in range(n):
        x = [rnd.choice("abcd e") for _ in range(rnd.randrange(30))]
        if i % 2:
            y = list(x)
            for _ in range(rnd.randrange(5)):
                k = rnd.randrange(len(y) + 1)
                y[k:k + rnd.randrange(3)] = [rnd.choice("abcxyz")] * rnd.randrange(3)
        else:
            y = [rnd.choice("abcd e") for _ in range(rnd.randrange(30))]
        cases.append(("".join(c + "\n" for c in x)[:None if rnd.random() < .8 else -1], "".join(c + "\n" for c in y)[:None if rnd.random() < .8 else -1], rnd.choice([0, 1, 3, 5])))
    calls = ["out(%s, %s, %d)" % (quote(a), quote(b), c) for a, b, c in cases]
    got, err = run("fn out(a: str, b: str, n: int) { print(json.stringify(diff.lines(a, b, context: n))) }\nfn main() {\n    " + "\n    ".join(calls) + """
    let x = (0..6000).map(|i| f"{i * i % 5003}\\n").collect().join("")
    let y = (0..6000).map(|i| f"{(i * i + 77) % 5009}\\n").collect().join("")
    let d = diff.lines(x, y)
    print(d.len() > 0)
}
""")
    wrong = int(len(got) != n + 1)
    if wrong:
        print(len(got), err[-600:])
    with tempfile.TemporaryDirectory() as t:
        f = os.path.join(t, "f")
        for (a, b, c), g in zip(cases, got):
            d = json.loads(g)
            open(f, "w").write(a)
            r = subprocess.run(["patch", "-s", f], input=d, capture_output=True, text=True) if d else None
            ls = [l for l in d.split("\n")[:-1] if l[0] in "+-"]
            back = open(f).read() if os.path.exists(f) else ""
            ok = (back == b) and (a != b or not d) and len(ls) == least(a.splitlines(True), b.splitlines(True))
            if not ok:
                wrong += 1
                if wrong < 4:
                    print("%r\n%r\n%s%s\nleast %d, here %d" % (a, b, d, r and r.stdout + r.stderr, least(a.splitlines(True), b.splitlines(True)), len(ls)))
            if not os.path.exists(f):
                open(f, "w")
    print("diff: %d cases, %d wrong" % (n, wrong))
    return bool(wrong)


sys.exit(main())
