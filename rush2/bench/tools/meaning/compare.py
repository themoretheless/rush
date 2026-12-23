#!/usr/bin/env python3
"""Compares the programs in v2/ with the Rust binaries at small sizes: every program is run by run.py, by the letter of
the specification, and must print what build/bin/NAME.rust prints.

    compare.py [--notes] [NAME ...]        all programs when no name is given
"""
import math
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SUITE = HERE.parent.parent
sys.path[:0] = [str(HERE), str(SUITE)]

SMALL = {
    "empty": [""], "fib": ["1", "2", "14"], "collatz": ["1", "60"], "gcd": ["1", "80"], "mandelbrot": ["16 30", "24 12"],
    "nbody": ["0", "25"], "spectral_norm": ["8 2", "20 3"], "popcount": ["7 9", "40 50"], "sum_i64": ["50 70"],
    "sum_f64": ["100 40", "33 10"], "dot_f64": ["100 40"], "dot_f32": ["100 40"], "saxpy": ["40 90"], "prefix_sum": ["41 60", "8 9"],
    "stencil": ["10 21", "33 6"], "minmax": ["50 60"], "histogram": ["203 30", "64 9"], "filter_count": ["70 60"],
    "particles": ["20 130"], "vec3_transform": ["20 30"], "aos_sum": ["30 50"], "ray_sphere": ["9 8", "16 7"],
    "binary_trees": ["3 5", "6 3"], "vec_growth": ["90 9"], "linked_list": ["30 5", "1 3"], "small_strings": ["60 4"],
    "byte_count": ["500 9"], "word_count": ["900 3", "40 9"], "parse_int": ["60 9"], "format_int": ["70 9"],
    "format_float": ["50 6"], "utf8_validate": ["400 5", "90 9"], "json_scan": ["7 8"], "base64": ["60 9", "61 9", "62 9"],
    "sort_i64": ["1500 2"], "sort_f64": ["1500 2"], "hash_map": ["300 3"], "binary_search": ["500 300", "7 60"],
    "matmul_f32": ["9 4"], "matmul_f64": ["9 4"], "matvec_f32": ["21 5"], "softmax": ["70 9"],
    "sha256": ["130 3", "55 3", "56 3", "64 3"], "par_sum": ["400 9 4"], "par_map": ["90 3 4"], "chan_ping": ["60"],
    "chan_stream": ["3000"],
}
ZERO = {"empty", "fib", "collatz", "gcd", "mandelbrot", "ray_sphere", "par_sum", "par_map",
        "spectral_norm"}   # no number of repetitions at the end, or 0/0 in Rust
SEEDS = ["20261222", "7", "1234567", "99"]


def check(job):
    program, workload, arguments, tolerance = job
    import run as meaning
    import values
    values.NOTES.clear()
    words = arguments.split()
    want = subprocess.run([SUITE / "build/bin" / f"{workload}.rust", *words], capture_output=True, text=True,
                          stdin=subprocess.DEVNULL).stdout.strip()
    got = meaning.in_thread(str(SUITE / "v2" / f"{program}.rush"), words)
    if isinstance(got, Exception):
        return program, arguments, "FAILS", meaning.explain(program + ".rush", got), dict(values.NOTES)
    good = got == want or tolerance and math.isclose(float(got), float(want), rel_tol=tolerance)
    return program, arguments, "same" if good else "DIFFERS", f"{got} instead of {want}", dict(values.NOTES)


def tolerances():
    """The table WORKLOADS of the runner, without running it."""
    import ast
    tree = ast.parse((SUITE / "run.py").read_text())
    space = {"THREADS": 4}
    for node in tree.body:
        if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "WORKLOADS":
            exec(compile(ast.Module([node], []), "WORKLOADS", "exec"), space)
    return {name: entry[2] for name, entry in space["WORKLOADS"].items()}


def late(job, why):
    return job[0], job[2], "FAILS", why, {}


if __name__ == "__main__":
    import run      # noqa: F401: once here and not in every worker
    import workers
    words = sys.argv[1:]
    with_notes = "--notes" in words
    words = [w for w in words if not w.startswith("--")]
    limits = tolerances()
    jobs = []
    for path in sorted((SUITE / "v2").glob("*.rush")):
        program = path.stem
        workload = program.removesuffix(".naive").removesuffix("_best")
        if words and program not in words and workload not in words:
            continue
        none = [] if workload in ZERO else [" ".join(SMALL[workload][0].split()[:-1] + ["0"])]
        for seed in SEEDS:
            for sizes in SMALL[workload] + none:
                jobs.append((program, workload, f"{seed} {sizes}".strip(), limits[workload]))
    good, bad, notes = {}, {}, {}
    for program, arguments, state, text, found in workers.run(check, jobs, late):
        (good if state == "same" else bad).setdefault(program, []).append((arguments, state, text))
        for note, count in found.items():
            notes.setdefault(note, {}).setdefault(program, 0)
            notes[note][program] += count
    for program, entries in bad.items():
        for arguments, state, text in entries[:2]:
            print(f"{program} {arguments}: {state}: {text}")
    if with_notes:
        for note, where in sorted(notes.items()):
            print(f"note: {note}: {' '.join(sorted(where))}")
    clean = [p for p in good if p not in bad]
    print(f"{len(clean)} of {len(set(good) | set(bad))} programs print what Rust prints ({len(jobs)} runs)")
