#!/usr/bin/env python3
"""Where a program built by run.py spends its time: the functions with their share and the loop around the hottest place.

  tools/hot.py popcount.v2m [popcount.rust ...]

The program runs until the second of sampling is over (its last argument, the repetitions, times 200) under /usr/bin/sample of macOS.
"""

import os
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
import loops  # noqa: E402
import run  # noqa: E402


def sampled(binary, words):
    p = subprocess.Popen([binary, *words], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        out = subprocess.run(["/usr/bin/sample", str(p.pid), "1", "1", "-mayDie", "-file", "/dev/stdout"],
                             capture_output=True, text=True, timeout=60).stdout
    finally:
        p.kill()
        p.wait()
    return out


def show(program):
    binary = run.BIN / program
    stem = program.rsplit(".", 1)[0]
    name = stem.removesuffix(".naive").removesuffix("_best").removesuffix("_lib")
    words = [run.SEED, *run.WORKLOADS[name][1].split()]
    if name == "fib":
        words[1] = "45"
    elif len(words) > 1:
        at = 2 if run.WORKLOADS[name][0] == "parallel" and len(words) > 2 else len(words) - 1
        words[at] = str(int(words[at]) * 200)
    text = sampled(binary, words)
    base = re.search(r"Load Address:\s+0x([0-9a-f]+)", text)
    tops = re.findall(r"^\s+(\S+)  \(in (\S+)\)\s+(\d+)$", text.partition("Sort by top of stack")[2], re.M)
    total = sum(int(n) for *_, n in tops) or 1
    print(f"\n######## {program}: " + ", ".join(f"{f} {100 * int(n) // total}%" for f, _, n in tops[:4]))
    if not base or not tops:
        print("no samples")
        return
    hottest = tops[0][0]
    # the deepest line of the call graph with the most samples of this function
    lines = [(int(m[1]), m[2]) for m in re.finditer(rf"(\d+) {re.escape(hottest)}  \(in .*\[(0x[0-9a-f]+)", text)]
    if not lines:
        return
    address = int(max(lines)[1], 16) - int(base[1], 16) + 0x100000000
    for function, body in loops.functions(binary):
        index = {a: i for i, (a, _) in enumerate(body)}
        if address not in index:
            continue
        at = index[address]
        around = [(b - a, a, b) for a, b in loops.loops(body, 400) if a <= at <= b]
        a, b = min(around)[1:] if around else (max(at - 12, 0), min(at + 12, len(body) - 1))
        print(f"{function}: {b - a + 1} instructions" + ("" if around else ", no loop"))
        for place, line in body[a:b + 1][:90]:
            print(f"{'>' if place == address else ' '} {place & 0xffffff:6x}  {line}")


if __name__ == "__main__":
    os.environ.setdefault("RUSH_MEMORY_MB", "2048")
    lock = run.alone()
    for word in sys.argv[1:]:
        show(word)
