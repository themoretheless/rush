#!/usr/bin/env python3
"""Cycles per unit of work, from files written by run.py --json.

  tools/per_unit.py results/v1-*.json

One line a workload: what a unit is, then the cycles a unit takes in every program, with the cost of
an empty program taken off.
"""

import json
import sys
from pathlib import Path

# what one unit is and how many of them the arguments in run.py ask for
UNITS = {
    "fib": ("call", 126_491_971),
    "collatz": ("start value", 700_000),
    "gcd": ("pair", 1_200_000),
    "mandelbrot": ("iteration", None),
    "nbody": ("step", 3_000_000),
    "spectral_norm": ("division", 2000 * 2000 * 4 * 7),
    "popcount": ("word", 16_384 * 25_000),
    "sum_i64": ("element", 10_000 * 70_000),
    "sum_f64": ("element", 10_000 * 12_000),
    "dot_f64": ("element", 10_000 * 12_000),
    "dot_f32": ("element", 10_000 * 15_000),
    "saxpy": ("element", 10_000 * 100_000),
    "prefix_sum": ("element", 10_000 * 25_000),
    "stencil": ("cell", 254 * 254 * 5_000),
    "minmax": ("element", 10_000 * 35_000),
    "histogram": ("byte", 65_536 * 2_500),
    "filter_count": ("element", 10_000 * 40_000),
    "particles": ("particle", 2_000 * 25_000),
    "vec3_transform": ("point", 4_096 * 20_000),
    "aos_sum": ("record", 1_500 * 180_000),
    "ray_sphere": ("test", 1_300 * 1_300 * 32),
    "binary_trees": ("node", (32_767 + 16_383) // 2 * 300),
    "vec_growth": ("value", 50_000 * 600),
    "linked_list": ("node", 10_000 * 500),
    "small_strings": ("string", 10_000 * 220),
    "byte_count": ("byte", 100_000 * 5_000),
    "word_count": ("word", 50_000 * 75),
    "parse_int": ("number", 20_000 * 350),
    "format_int": ("number", 20_000 * 500),
    "format_float": ("number", 10_000 * 30),
    "utf8_validate": ("byte", 186_358 * 700),
    "json_scan": ("byte", 256_414 * 400),
    "base64": ("byte", 50_000 * 2_900),
    "sort_i64": ("key", 4_000_000),
    "sort_f64": ("key", 4_000_000),
    "hash_map": ("operation", 190_000 * 3 * 22),
    "binary_search": ("query", 3_500_000),
    "matmul_f32": ("product", 256**3 * 45),
    "matmul_f64": ("product", 256**3 * 25),
    "matvec_f32": ("product", 512 * 512 * 700),
    "softmax": ("value", 4_096 * 9_000),
    "sha256": ("byte", 65_536 * 300),
    "par_sum": ("element", 4_000_000 * 200),
    "par_map": ("round", 1_000_000 * 70 * 8),
    "chan_ping": ("round trip", 30_000),
    "chan_stream": ("message", 9_000_000),
}
COLUMNS = ("rust", "rust best", "v1", "v1 best", "v1 lib", "v2", "v2 best", "v2 lib")


def main():
    workloads = {}
    for file in sys.argv[1:]:
        workloads.update(json.loads(Path(file).read_text())["workloads"])
    least = {(name, label): min(s["cycles"] for s in p["samples"])
             for name, w in workloads.items() for label, p in w["programs"].items()}
    shown = [c for c in COLUMNS if any(label == c for _, label in least)]
    print("| workload | unit | " + " | ".join(shown) + " |")
    print("| --- " * (len(shown) + 2) + "|")
    for name, (unit, count) in UNITS.items():
        if name not in workloads:
            continue
        count = count or int(workloads[name]["checksum"])
        cells = []
        for label in shown:
            cycles = least.get((name, label))
            value = None if cycles is None else (cycles - least["empty", label.split()[0]]) / count
            cells.append("" if value is None else f"{value:.0f}" if value >= 100 else f"{value:.3g}")
        print(f"| {name} | {unit} | " + " | ".join(cells) + " |")


if __name__ == "__main__":
    main()
