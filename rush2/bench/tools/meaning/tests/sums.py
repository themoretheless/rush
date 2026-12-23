#!/usr/bin/env python3
"""Runs sums.rush for f32 and f64 and many lengths: every way to write a sum has the bits of the definition."""
import re
import shutil
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SPEC = next(p / "spec/06-parallel-data.md" for p in HERE.parents if (p / "spec/06-parallel-data.md").exists())
sys.path.insert(0, str(HERE.parent))
LENGTHS = [*range(0, 71), 95, 96, 97, 111, 112, 113, 447, 448, 449, 1000, 16383, 16384, 16385, 16420, 40000]


def definition():
    """The text of the two functions in the specification, and the number of rounds below which a loop adds in order."""
    text = SPEC.read_text()
    text = text[text.index("fn add_up("):]
    text = text[:text.index("```")]
    return text, re.search(r"x\.len\(\) < (\d+)", text)[1]


def check(job):
    import run
    name, n = job
    file = Path(FOLDER) / f"sums_{name}_{n}.rush"
    text, short = definition()
    source = (HERE / "sums.rush").read_text().replace("\nDEFINITION\n", "\n" + text.replace("f32", "Num") + "\n").replace("SHORT", short)
    file.write_text(source.replace("Num", name).replace("Bits", {"f32": "u32", "f64": "u64"}[name]))
    out = run.in_thread(str(file), [str(n)])
    return name, n, run.explain(str(file), out) if isinstance(out, Exception) else out


def late(job, why): return *job, why


if __name__ == "__main__":
    import workers
    lengths = [int(x) for x in sys.argv[1:]] or LENGTHS
    bad = 0
    FOLDER = tempfile.mkdtemp(prefix="sums")            # the workers are copies of this process and see it
    try:
        for name, n, text in workers.run(check, [(k, n) for k in ("f32", "f64") for n in lengths], late, limit=300):
            if text != "done":
                bad += 1
                if bad <= 5:
                    print(f"{name}, {n} elements: {text}", flush=True)
    finally:
        shutil.rmtree(FOLDER, ignore_errors=True)
    print(f"{2 * len(lengths)} runs, {bad} with differences")
