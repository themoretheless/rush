#!/usr/bin/env python3
"""Check that no program does less work than it is asked for and that none keeps what it allocates.

  tools/linear.py          every program built by run.py
  tools/linear.py v2       only those of one implementation

Each program runs with 0, k and 2k repetitions. The step from k to 2k must cost as many instructions
as the step from 0 to k: a compiler that folds or hoists the work shows a ratio near 0. The peak
memory of 2k repetitions must be that of k. Prints every ratio outside 0.9 to 1.1 and every growth of
more than 1 MB. Threads that wait by spinning (channels) make the ratio meaningless, they are left
out, and so are the workloads whose arguments are only sizes.
"""

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
import run  # noqa: E402

# The number of repetitions is the last argument, for these the one before the number of threads
THREADED = {"par_sum", "par_map"}
SIZES_ONLY = {"empty", "fib", "collatz", "gcd", "mandelbrot", "ray_sphere"}
SPINNING = {"chan_ping", "chan_stream"}


def counters(binary, arguments):
    """Instructions and peak memory in MB of one run."""
    p = subprocess.run(["/usr/bin/time", "-l", str(binary), run.SEED, *map(str, arguments)],
                       capture_output=True, text=True, timeout=30)
    if p.returncode:
        raise SystemExit(f"{binary.name} {arguments}: exit code {p.returncode}\n{p.stderr}")
    return (int(re.search(r"(\d+)\s+instructions retired", p.stderr)[1]),
            int(re.search(r"(\d+)\s+peak memory footprint", p.stderr)[1]) / 2**20)


def main():
    wanted = sys.argv[1:]
    checked = odd = growing = 0
    for name, (_, words, _) in run.WORKLOADS.items():
        if name in SIZES_ONLY | SPINNING:
            continue
        place = -2 if name in THREADED else -1
        for binary in sorted(run.BIN.glob(f"{name}.*")) + sorted(run.BIN.glob(f"{name}_*.*")):
            if binary.suffix in (".stamp", ".s") or wanted and binary.suffix[1:] not in wanted:
                continue
            arguments = words.split()
            k = int(arguments[place]) // 4
            found = []
            for repetitions in (0, k, 2 * k):
                arguments[place] = repetitions
                found.append(counters(binary, arguments))
            (none, _), (once, memory), (twice, more) = found
            ratio = (twice - once) / max(once - none, 1)
            checked += 1
            if not 0.9 < ratio < 1.1:
                odd += 1
                print(f"{binary.name}: {none}, {once}, {twice} instructions, ratio {ratio:.2f}")
            if more > memory + 1:
                growing += 1
                print(f"{binary.name}: memory grows with the repetitions, {memory:.1f} to {more:.1f} MB")
    print(f"{checked} programs, {odd} with a ratio outside 0.9 to 1.1, {growing} with growing memory")


if __name__ == "__main__":
    main()
