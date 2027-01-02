"""python3 bench/compare_rust.py result.json   (after make rush)

Build with run.rush in an isolated directory. Time complete processes,
including startup, using a monotonic clock. Keep all validated samples.
Use --before <saved build/rush> for a paired comparison of two self-contained
drivers with embedded standard libraries, both compiling the same sources.
"""
import argparse
from datetime import datetime
from hashlib import sha256
import json
import math
import os
from pathlib import Path
import platform
import random
import re
import shutil
from statistics import geometric_mean, median
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parents[1]
# The ten pairs documented in results/same-algorithm.md.
SAME = "prefix_sum popcount binary_search hash_map stencil base64 collatz aos_sum nbody fib".split()


def build(work, rust_auto_inline, before=None):
    (work / "build").mkdir()
    rush = work / "build/rush"
    runner = work / "build/run"
    shutil.copy2(ROOT / "build/rush", rush)
    if before:
        shutil.copy2(before, work / "build/before")
    shutil.copytree(ROOT / "std", work / "std")
    bench = work / "bench"
    aligned = work / "aligned"
    for directory in (bench, aligned):
        directory.mkdir()
        for name in ("implementations.json", "run.rush"):
            shutil.copy2(ROOT / "bench" / name, directory)
    for name in ("rust", "v2", "same"):
        shutil.copytree(ROOT / "bench" / name, bench / name)
    (aligned / "rust").mkdir()
    (aligned / "v2").mkdir()
    for name in SAME:
        shutil.copy2(bench / "same" / (name + ".rush"), aligned / "v2")
        rs = bench / "same" / (name + ".rs")
        shutil.copy2(rs if rs.exists() else bench / "rust" / rs.name, aligned / "rust")
    if rust_auto_inline:
        for directory in (bench, aligned):
            for src in (directory / "rust").glob("*.rs"):
                src.write_bytes(src.read_bytes().replace(b"#[inline(never)]", b""))
    subprocess.run([rush, "build", "--std", "std", "-m", "bench/run.rush", "-o", runner],
                   cwd=work, check=True)
    for directory, variants in ((bench, "main,best"), (aligned, "main")):
        subprocess.run([runner, "--impl", "rust,v2m", "--variants", variants, "--build-only"],
                       cwd=directory, check=True, env=dict(os.environ, BENCH_V2=str(work)))
        if before:
            for binary in sorted((directory / "build/bin").glob("*.v2m")):
                src = directory / "v2" / (binary.stem + ".rush")
                subprocess.run([work / "build/before", "build", "-m", src, "-o",
                                binary.with_suffix(".before")], cwd=directory, check=True)


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def workloads(work):
    # Read arguments and tolerances from the same manifest as the stock runner.
    source = (work / "bench/run.rush").read_text()
    seed = re.search(r'const SEED = "(\d+)"', source)[1]
    entries = re.findall(r'Workload\("(\w+)", "(\w+)", "([^"]*)", ([\de.+-]+)\)', source)
    listing = subprocess.check_output([work / "build/run", "--list"], cwd=work, text=True)
    if [line.split() for line in listing.splitlines()[1:] if line.strip()] != [
            [name, group, *args.split()] for name, group, args, _ in entries]:
        raise ValueError("Workloads do not match run.rush --list")
    cases = {}
    for suite in ("bench", "aligned"):
        for name, group, args, tol in entries:
            if suite == "aligned" and name not in SAME:
                continue
            programs = {}
            for suffix in ("", "_best"):
                langs = [("rust", "rust", ".rs"), ("v2m", "v2", ".rush")]
                if (work / "build/before").exists():
                    langs.append(("before", "v2", ".rush"))
                for lang, directory, ext in langs:
                    src = work / suite / directory / (name + suffix + ext)
                    if suffix and not src.exists():
                        continue
                    binary = Path(suite, "build/bin", name + suffix + "." + lang)
                    programs[lang + suffix] = dict(
                        binary=str(binary), bytes=(work / binary).stat().st_size,
                        source_sha256=digest(src), ns=[])
            cases[suite + "/" + name] = dict(group=group, args=[seed, *args.split()],
                                             tolerance=float(tol), programs=programs)
    if not entries or sum(k.startswith("aligned/") for k in cases) != len(SAME):
        raise ValueError("Incomplete benchmark manifest")
    return cases


def measure(work, rounds, verify_seed=None):
    cases = workloads(work)
    env = dict(os.environ, RUSH_MEMORY_MB="2048")
    rng = random.Random(42)
    data = dict(started=datetime.now().astimezone().isoformat(), platform=platform.platform(),
                rustc=subprocess.check_output(["rustc", "-Vv"], text=True).strip(),
                rush_sha256=digest(work / "build/rush"), rounds=rounds, load=[], cases=cases)
    if (work / "build/before").exists():
        data["before_sha256"] = digest(work / "build/before")
    if verify_seed is not None:
        if any(c["args"][0] == verify_seed for c in cases.values()):
            raise ValueError("Choose a distinct validation seed")
        data["verify_seed"] = verify_seed
    for i in range(rounds + 1 + int(verify_seed is not None)):
        verifying = i > rounds
        field = "verify_stdout" if verifying else "stdout"
        data["load"].append(os.getloadavg()[0])
        step = f"Validate seed {verify_seed}" if verifying else f"Round {i}/{rounds}"
        print(f"{step}, load {data['load'][-1]:.1f}", flush=True)
        order = list(cases)
        rng.shuffle(order)
        for key in order:
            case = cases[key]
            programs = case["programs"]
            # Warmup starts with the Rust reference. Reverse each random order
            # in the next round so both sides run first equally often.
            if not verifying and i % 2:
                case.setdefault("orders", []).append(rng.sample(list(programs), len(programs)))
            labels = list(programs) if not i or verifying else case["orders"][-1]
            if not verifying and i and i % 2 == 0:
                labels = labels[::-1]
            for label in labels:
                prog = programs[label]
                cmd = [work / prog["binary"], *case["args"]]
                if verifying:
                    cmd[1] = verify_seed
                start = time.perf_counter_ns()
                result = subprocess.run(cmd, capture_output=True, timeout=30, env=env, check=True)
                elapsed = time.perf_counter_ns() - start
                out = result.stdout.decode().strip()
                if not out or out != prog.setdefault(field, out):
                    raise ValueError(f"{key} {label}: empty or unstable output {out!r}")
                ref = programs["rust"][field]
                tol = case["tolerance"]
                if out != ref and not (tol and math.isclose(float(out), float(ref), rel_tol=tol)):
                    raise ValueError(f"{key} {label}: {out!r} differs from Rust {ref!r}")
                if label.startswith("before") and out != programs[label.replace("before", "v2m")][field]:
                    raise ValueError(f"{key} {label}: output changed between Rush builds")
                if verifying:
                    continue
                if i:
                    prog["ns"].append(elapsed)
                else:
                    prog["warmup_ns"] = elapsed
    data["finished"] = datetime.now().astimezone().isoformat()
    return data


def summary(data):
    for mode in ("main", "fastest", "aligned"):
        print(f"\n{mode:<23} {'Rust ms':>10} {'Rush 2 ms':>10} {'Rust/Rush':>10}")
        ratios = []
        for key, case in data["cases"].items():
            if key == "bench/empty" or key.startswith("aligned/") != (mode == "aligned"):
                continue
            times = {label: median(p["ns"]) for label, p in case["programs"].items()
                     if mode == "fastest" or not label.endswith("_best")}
            rust, rush = [min(t for label, t in times.items() if label.startswith(lang))
                          for lang in ("rust", "v2m")]
            ratios.append(rust / rush)
            print(f"{key:<23} {rust / 1e6:10.3f} {rush / 1e6:10.3f} {ratios[-1]:9.3f}x")
        wins = sum(r > 1.05 for r in ratios)
        losses = sum(r < 1 / 1.05 for r in ratios)
        print(f"{mode}: {len(ratios)} pairs, geometric mean Rust/Rush {geometric_mean(ratios):.3f}x, "
              f"Rush 2 wins {wins}, ties {len(ratios) - wins - losses}, losses {losses} (5% margin)")
    if "before_sha256" in data:
        print(f"\n{'main':<23} {'Before ms':>10} {'After ms':>10} {'Rust ms':>10} {'Speedup':>10}")
        for key, case in data["cases"].items():
            if key.startswith("bench/"):
                old, new, rust = (median(case["programs"][k]["ns"]) / 1e6
                                  for k in ("before", "v2m", "rust"))
                print(f"{key:<23} {old:10.3f} {new:10.3f} {rust:10.3f} {old / new:9.3f}x")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--rounds", type=int, default=12)
    parser.add_argument("--before", type=Path)
    parser.add_argument("--verify-seed", help="validate a second seed outside timed rounds")
    parser.add_argument("--rust-auto-inline", action="store_true",
                        help="remove #[inline(never)] in temporary Rust copies only")
    args = parser.parse_args()
    if args.rounds < 2 or args.rounds % 2:
        parser.error("--rounds must be positive and even")
    if args.output.exists():
        parser.error("choose a new output path")
    with tempfile.TemporaryDirectory(dir=ROOT / "build") as tmp:
        build(Path(tmp), args.rust_auto_inline, args.before)
        result = measure(Path(tmp), args.rounds, args.verify_seed)
        result["rust_auto_inline"] = args.rust_auto_inline
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    summary(result)
