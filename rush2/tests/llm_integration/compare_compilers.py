"""Compare every emitted byte from two builds of the same Rush 2 sources.

Run after 'make rush' and 'make rush-fast' on Apple Silicon. Use one build
directory for the two compilers so both link the same runtime archives.
No test program is executed here. See verify_programs.py for execution.
"""

import argparse
import csv
from hashlib import sha256
import os
from pathlib import Path
import re
import subprocess
import tempfile

from verify_programs import ROOT, extra, originals


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def build(tool, src, entry, out):
    args = [tool, "build", "--copies", "--paranoid", "--no-proof-cache", "--time"]
    if entry != "main":
        args.extend(["--entry", entry])
    args.extend(["-o", out, src])
    env = dict(os.environ, NO_COLOR="1", RUSH_THREADS="8", RUSH_MEMORY_MB="1024")
    p = subprocess.run(args, cwd=ROOT, env=env, capture_output=True, text=True)
    if p.returncode:
        raise RuntimeError(f"{tool} failed on {src} ({entry})\n{p.stdout}\n{p.stderr}")
    timing = re.findall(r"^all\s+([0-9.]+) ms\s+([0-9.]+) M instructions", p.stderr, re.M)
    assert len(timing) == 1 and out.stat().st_size > 0, (src, p.stderr)
    return digest(out), *map(float, timing[0])


def compare(args):
    models = originals()
    cases = [(Path("tests/models") / f"{n}.rush", "main") for n in models]
    cases += [(Path("tests/programs") / f"{n}.rush", "main") for n in extra.PROGRAMS]
    cases.append((Path("tests/programs/2-game.rush"), "film"))
    assert len(set(cases)) == len(cases) == 70
    before = (digest(args.seed), digest(args.fast))
    assert before[0] != before[1], "the same compiler was supplied twice"
    print("seed", before[0], "\nfast", before[1], flush=True)
    rows = []
    with tempfile.TemporaryDirectory(dir=ROOT / "build") as tmp:
        # Both links have the same output name, including the signing identifier.
        out = Path(tmp).resolve() / "program"
        for src, entry in cases:
            a, ms_a, ins_a = build(args.seed, src, entry, out)
            out.unlink()
            b, ms_b, ins_b = build(args.fast, src, entry, out)
            out.unlink()
            assert a == b, (src, entry, a, b)
            rows.append([src.name, entry, a, ms_a, ms_b, ins_a, ins_b])
            print(len(rows), *rows[-1], flush=True)
    assert before == (digest(args.seed), digest(args.fast))
    assert originals() == models
    if args.csv:
        with args.csv.open("x", newline="") as stream:
            writer = csv.writer(stream, lineterminator="\n")
            writer.writerow(["program", "entry", "sha256", "seed_cpu_ms", "fast_cpu_ms",
                             "seed_million_instructions", "fast_million_instructions"])
            writer.writerows(rows)
    print("70/70 byte-equal, including both entry points of 2-game")
    for name, col in (("seed", 3), ("fast", 4)):
        print(name, "total CPU ms", round(sum(row[col] for row in rows), 2),
              "million instructions", round(sum(row[col + 2] for row in rows), 1))


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed", type=Path, default=ROOT / "build/rush")
    parser.add_argument("--fast", type=Path, default=ROOT / "build/rush-fast")
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args()
    args.seed = args.seed.resolve(strict=True)
    args.fast = args.fast.resolve(strict=True)
    if args.csv and args.csv.exists():
        parser.error("--csv needs a new file")
    compare(args)
