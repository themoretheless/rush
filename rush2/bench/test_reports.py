"""Run with python3 bench/test_reports.py PATH_TO_COMPILED_BENCH_RUNNER."""
import json
from pathlib import Path
from statistics import median
import subprocess
import sys
import tempfile

runner = Path(sys.argv[1]).resolve()
bench = Path(__file__).resolve().parent


def run(*args, ok=True, message=""):
    r = subprocess.run([runner, *args], cwd=bench, capture_output=True, text=True)
    assert (r.returncode == 0) == ok and message in r.stdout + r.stderr, r
    return r.stdout


def sample(cycles, slow=False):
    s = dict(cycles=cycles, instructions=12_000_000, user=0.01,
             system=0.0, wall=0.02, memory=120_000)
    if slow:
        s["reason"] = "slow_core"
    return s


def program(*values, slow=()):
    return dict(samples=[sample(c) for c in values] or [sample(c, True) for c in slow],
                slow_core_runs=len(slow), slow_core_fallback=not values and bool(slow),
                excluded=[sample(c, True) for c in slow] if values else [], failure=None)


def report(path, progs, seed="42", arguments="38", checksum="1"):
    ws = dict(fib=dict(group="scalar", programs=progs, arguments=arguments, checksum=checksum),
              empty=dict(group="start", programs={"rust": program(1), "v2m": program(1)},
                         arguments="", checksum=seed))
    path.write_text(json.dumps(dict(seed=seed, workloads=ws, load=12.5, seconds=3.5)))


def check_samples(doc, expected, rejected):
    p = doc["workloads"]["fib"]["programs"]["v2m"]
    used = [s["cycles"] for s in p["samples"]]
    assert used == expected and median(used) == median(expected)
    assert max(used) - min(used) == max(expected) - min(expected)
    assert [s["cycles"] for s in p["excluded"]] == rejected
    assert all(s["reason"] == "slow_core" for s in p["excluded"])
    assert p["slow_core_runs"] == len(rejected) + (len(used) if p["slow_core_fallback"] else 0)


with tempfile.TemporaryDirectory() as tmp:
    a, b, out = (Path(tmp, n + ".json") for n in "abo")
    opts = ["--show"]
    run(*opts, ok=False, message="requires a report")
    gate = ["--gate", "v2m"]
    report(a, {"v2m": dict(samples=[{}]), "rust": program(10)})
    run(*opts, a, *gate, ok=False, message="no comparable pairs")
    report(a, {"v2m": program(12, 15, slow=(80, 90))})
    saved = a.read_bytes()
    run(*opts, a, "--json", a, ok=False, message="new output path")
    assert a.read_bytes() == saved
    run(*opts, a, *gate, ok=False, message="no comparable pairs")
    run(*opts, a, "--gate", "typo", ok=False, message="unknown implementation")
    run(*opts, a, "--gate", ok=False, message="requires an implementation")
    run("--build-only", *gate, ok=False, message="requires measurements")
    report(b, {"rust": program(30), "v2m": program(slow=(60, 70))})
    run(*opts, b, *gate, ok=False, message="NO REASON GIVEN")
    run(*opts, b, "--json", out)
    slow = json.loads(out.read_text())
    check_samples(slow, [60, 70], [])
    assert slow["workloads"]["fib"]["programs"]["v2m"]["slow_core_fallback"]
    assert slow["seconds"] == 3.5 and slow["load"] == 12.5
    out = a.with_name("ab.json")
    run(*opts, a, b, *gate, "--json", out)
    merged = json.loads(out.read_text())
    check_samples(merged, [12, 15], [80, 90, 60, 70])
    assert len(merged["workloads"]["empty"]["programs"]["rust"]["samples"]) == 2
    assert merged["seed"] == "42"
    assert merged["seconds"] == 7 and merged["load"] == 12.5
    out = a.with_name("ba.json")
    run(*opts, b, a, *gate, "--json", out)
    assert merged == json.loads(out.read_text())
    # Legacy JSON has no excluded list or fallback flag. Retain its published samples.
    report(b, {"v2m": dict(samples=[dict(sample(95), user=0.1)], slow_core_runs=1)})
    out = a.with_name("old-fallback.json")
    run(*opts, a, b, "--json", out)
    check_samples(json.loads(out.read_text()), [12, 15], [80, 90, 95])
    out = a.with_name("old.json")
    report(b, {"v2m": dict(samples=[sample(17)], slow_core_runs=1, failure=None)})
    run(*opts, a, b, "--json", out)
    v = json.loads(out.read_text())["workloads"]["fib"]["programs"]["v2m"]
    assert [s["cycles"] for s in v["samples"]] == [12, 15, 17] and v["slow_core_runs"] == 3
    for field in ("seed", "arguments", "checksum"):
        report(b, {"rust": program(30)}, **{field: "99"})
        run(*opts, a, b, ok=False, message=field)
print("bench gate, merge, exclusions, fallback, legacy, conflicts passed")
