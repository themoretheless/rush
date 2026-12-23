#!/usr/bin/env python3
"""Compare implementations of the same small programs.

A workload is a name with fixed arguments (WORKLOADS). An implementation (implementations.json) has
a directory with <name>.<ext> and, where they make sense,
  <name>_best.<ext>  the fastest well known form: blocked loops, SIMD lanes, a kernel of the library
  <name>_lib.<ext>   the same work through the library of the language: the price of its abstractions
  <name>.naive.<ext> the same work written without a thought about speed: `while` with an index, results pushed or sent

A program takes its sizes and the seed of its data from the command line, where no compiler can see
them, works, and prints one number. Every program of a workload must print the same number in every
repetition. Repetitions are interleaved. Instructions and cycles come from /usr/bin/time -l and hardly
depend on the load of the machine; user time is the same kernel counter with more digits. Ratios
compare the least cycles after the cost of an empty program has been taken off: below 1 the first
one is faster. A star stands for the fastest variant of an implementation; the naive form is no such variant,
it is compared with the main program of the other implementation: it should be faster than that, too.
A program that does not build, does not end or prints another number is listed at the end, the others are
measured all the same. The folder of the compiler of v2 is the repository around this one, the first
generation is looked for beside it; the variables BENCH_V1 and BENCH_V2 name other folders.

  run.py                         everything, about two minutes
  run.py sort_i64 arrays         workloads and groups by name
  run.py --impl rust,v2          only these implementations
  run.py --variants main         without _best, _lib and .naive
  run.py --record                the table of the day: results/DATE-TIME-COMMIT.md; with --show from saved samples
  run.py --gate v2               list where v2 loses to rust or v1, fail if losses.json has no reason
                                 (NAME, or NAME.naive for the naive form)
  run.py --json r.json           save the samples; run.py --show r.json [more.json] prints them again
  run.py --set v2.ext=rs2 --set 'v2.build=mycc {src} -o {out}' --set 'v2.run={out} {args}'
"""

import argparse
import concurrent.futures
import ctypes
import datetime
import fcntl
import hashlib
import json
import math
import os
import re
import resource
import shlex
import signal
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
BIN = ROOT / "build" / "bin"

SEED = "20261222"
THREADS = "4"

# name: (group, arguments after the seed, relative tolerance of the printed number)
WORKLOADS = {
    "empty": ("start", "", 0),
    "fib": ("scalar", "38", 0),
    "collatz": ("scalar", "700000", 0),
    "gcd": ("scalar", "1200000", 0),
    "mandelbrot": ("scalar", "1280 100", 0),
    "nbody": ("scalar", "3000000", 1e-9),
    "spectral_norm": ("scalar", "2000 7", 1e-9),
    "popcount": ("scalar", "16384 25000", 0),
    "sum_i64": ("arrays", "10000 70000", 0),
    "sum_f64": ("arrays", "10000 12000", 0),
    "dot_f64": ("arrays", "10000 12000", 0),
    "dot_f32": ("arrays", "10000 15000", 0),
    "saxpy": ("arrays", "10000 100000", 0),
    "prefix_sum": ("arrays", "10000 25000", 0),
    "stencil": ("arrays", "256 5000", 0),
    "minmax": ("arrays", "10000 35000", 0),
    "histogram": ("arrays", "65536 2500", 0),
    "filter_count": ("arrays", "10000 40000", 0),
    "particles": ("structs", "2000 25000", 0),
    "vec3_transform": ("structs", "4096 20000", 1e-4),
    "aos_sum": ("structs", "1500 180000", 0),
    "ray_sphere": ("structs", "32 1300", 1e-9),
    "binary_trees": ("memory", "14 300", 0),
    "vec_growth": ("memory", "50000 600", 0),
    "linked_list": ("memory", "10000 500", 0),
    "small_strings": ("memory", "10000 220", 0),
    "byte_count": ("text", "100000 5000", 0),
    "word_count": ("text", "50000 75", 0),
    "parse_int": ("text", "20000 350", 0),
    "format_int": ("text", "20000 500", 0),
    "format_float": ("text", "10000 30", 0),
    "utf8_validate": ("text", "100000 700", 0),
    "json_scan": ("text", "2000 400", 0),
    "base64": ("text", "50000 2900", 0),
    "sort_i64": ("algorithms", "1000000 4", 0),
    "sort_f64": ("algorithms", "1000000 4", 0),
    "hash_map": ("algorithms", "190000 22", 0),
    "binary_search": ("algorithms", "100000 3500000", 0),
    "matmul_f32": ("algorithms", "256 45", 0),
    "matmul_f64": ("algorithms", "256 25", 0),
    "matvec_f32": ("algorithms", "512 700", 0),
    "softmax": ("algorithms", "4096 9000", 2e-5),
    "sha256": ("algorithms", "65536 300", 0),
    "par_sum": ("parallel", f"4000000 200 {THREADS}", 0),
    "par_map": ("parallel", f"1000000 70 {THREADS}", 0),
    "chan_ping": ("parallel", "30000", 0),
    "chan_stream": ("parallel", "9000000", 0),
}
GROUPS = list(dict.fromkeys(group for group, _, _ in WORKLOADS.values()))
VARIANTS = ("main", "best", "lib")
NAIVE = "naive"

LEAST_RUNS, MOST_RUNS = 3, 9
SLOW_RUN = 0.35  # seconds; longer programs get the least number of runs, twice as long ones two
SLOW_CORE = 3.0  # GHz; a lower clock means an efficiency core, such runs do not count
TIMEOUT = 20  # seconds for one run
MEMORY = 3 << 30  # bytes for one run: a program that copies without end would take the whole machine
BUILD_TIMEOUT = 120  # seconds for one program
WORKERS = 1  # builds at the same time
RECORDED = ("rust", "v1", "v2", "v2m", "v2p")
OURS = {"v2": "--copies", "v2m": "-m", "v2p": "-m -p"}
COUNTED = ("v2m",)    # the best of three modes would be the best of three times as many runs
MARGIN = 1.03  # ratios below this are a tie


# The runtime of v2 stops a program itself; this only sets less than its own limit
os.environ.setdefault("RUSH_MEMORY_MB", "2048")


class Failure(Exception):
    """One program that does not build, does not end or prints something else. The others go on."""


class Program:
    """One source file of one implementation for one workload."""

    def __init__(self, impl, spec, name, variant):
        self.impl, self.spec, self.name, self.variant = impl, spec, name, variant
        stem = {"main": name, NAIVE: f"{name}.{NAIVE}"}.get(variant, f"{name}_{variant}")
        self.label = impl if variant == "main" else f"{impl} {variant}"
        self.source = ROOT / spec["dir"] / f"{stem}.{spec['ext']}"
        self.binary = BIN / f"{stem}.{impl}"
        self.samples = []
        self.slow_cores = 0
        self.failure = None

    def fill(self, template, variables):
        own = {
            "src": shlex.quote(str(self.source)),
            "out": shlex.quote(str(self.binary)),
            "args": f"{SEED} {WORKLOADS[self.name][1]}".strip(),
        }
        for key, value in {**variables, **own}.items():
            template = template.replace("{" + key + "}", str(value))
        return template

    def build(self, variables):
        """Runs the build commands unless the source and the commands are those of the last build."""
        commands = [self.fill(c, variables) for c in self.spec["build"]]
        if not commands:
            return
        stamp = self.binary.with_name(self.binary.name + ".stamp")
        tool = Path(shlex.split(commands[0])[0])    # a new compiler builds everything again
        version = f"{tool.stat().st_mtime_ns}" if tool.is_absolute() and tool.exists() else ""
        key = hashlib.sha256(self.source.read_bytes() + "\n".join([*commands, version]).encode()).hexdigest()
        if self.binary.exists() and stamp.exists() and stamp.read_text() == key:
            return
        self.binary.unlink(missing_ok=True)
        for command in commands:
            p = subprocess.Popen(command, shell=True, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True, errors="replace", start_new_session=True)
            try:
                out = p.communicate(timeout=BUILD_TIMEOUT)[0]
            except subprocess.TimeoutExpired:
                os.killpg(p.pid, signal.SIGKILL)
                p.communicate()
                raise Failure(f"the build did not end after {BUILD_TIMEOUT} s") from None
            if p.returncode or command == commands[-1] and not self.binary.exists():
                lines = [line for line in out.splitlines() if line.strip()] or [f"status {p.returncode}"]
                raise Failure("does not build: " + next((x for x in lines if "error" in x), lines[0]).strip()[:200])
        stamp.write_text(key)

    def try_build(self, variables):
        try:
            self.build(variables)
        except Failure as problem:
            self.failure = str(problem)

    def least_runs(self):
        return 2 if self.samples and self.samples[0]["wall"] > 2 * SLOW_RUN else LEAST_RUNS

    def least(self, metric):
        return min(s[metric] for s in self.samples)

    def median(self, metric):
        return statistics.median(s[metric] for s in self.samples)


LIBC = ctypes.CDLL(None)


def footprint(pid):
    """Memory of the only child of a process in bytes: /usr/bin/time stands between us and the program."""
    children, usage = (ctypes.c_int * 4)(), (ctypes.c_uint64 * 40)()
    if LIBC.proc_listchildpids(pid, children, ctypes.sizeof(children)) < 1:
        return 0
    # RUSAGE_INFO_V0: 16 bytes of an identifier, then eight counters, the last of them is ri_phys_footprint
    return usage[9] if LIBC.proc_pid_rusage(children[0], 0, usage) == 0 else 0


def finish(p):
    """Waits for the end; time and memory are looked at every few milliseconds."""
    end, step = time.monotonic() + TIMEOUT, 0.002
    while p.poll() is None:
        reason = f"no end after {TIMEOUT} s" if time.monotonic() > end else \
            f"more than {MEMORY >> 30} GB of memory" if footprint(p.pid) > MEMORY else None
        if reason:
            os.killpg(p.pid, signal.SIGKILL)
            p.wait()
            raise Failure(reason)
        try:
            p.wait(step)
        except subprocess.TimeoutExpired:
            step = min(step * 1.5, 0.02)


def measure(command, environment):
    """One run under /usr/bin/time -l; returns what it printed and its counters."""
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    start = time.perf_counter()
    with tempfile.TemporaryFile("w+", errors="replace") as printed, tempfile.TemporaryFile("w+", errors="replace") as said:
        p = subprocess.Popen(["/usr/bin/time", "-l", *command], stdin=subprocess.DEVNULL, stdout=printed, stderr=said,
                             start_new_session=True, env={**os.environ, **environment})
        try:
            finish(p)
        finally:
            if p.poll() is None:
                os.killpg(p.pid, signal.SIGKILL)
        printed.seek(0)
        said.seek(0)
        out, err = printed.read(), said.read()
    wall = time.perf_counter() - start
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    if p.returncode:
        said = next((line for line in (err + out).splitlines() if line.strip()), "")
        raise Failure(f"exit code {p.returncode}: {said.strip()[:200]}")
    user = after.ru_utime - before.ru_utime
    system = after.ru_stime - before.ru_stime
    counters = {
        key: int(re.search(rf"(\d+)\s+{text}", err)[1])
        for key, text in (("instructions", "instructions retired"), ("cycles", "cycles elapsed"),
                          ("memory", "peak memory footprint"))
    }
    return out.strip(), {
        "user": user, "system": system, "wall": wall, **counters,
        # The clock is still rising during the first milliseconds, so short runs tell nothing
        "slow_core": user + system > 0.02 and counters["cycles"] < SLOW_CORE * 1e9 * (user + system),
    }


def same(a, b, tolerance):
    if a == b or not tolerance:
        return a == b
    try:
        return math.isclose(float(a), float(b), rel_tol=tolerance)
    except ValueError:
        return False


def run_workload(name, programs, variables, budget):
    """Fills the samples of the programs of one workload, one run each in turn."""
    tolerance = WORKLOADS[name][2]
    commands = {p: shlex.split(p.fill(p.spec["run"], variables)) for p in programs}
    slow_cores = {p: [] for p in programs}
    expected = None
    start = time.perf_counter()
    for turn in range(2 * MOST_RUNS):
        spent = time.perf_counter() - start
        programs = [p for p in programs if not p.failure]
        pending = [p for p in programs if len(p.samples) < p.least_runs() and turn < 3 * LEAST_RUNS]
        if spent + spent / max(turn, 1) < budget:
            pending += [p for p in programs if p not in pending and len(p.samples) < MOST_RUNS
                        and p.samples and p.median("wall") < SLOW_RUN]
        if not pending:
            break
        shift = turn % len(pending)
        for p in pending[shift:] + pending[:shift]:
            try:
                printed, sample = measure(commands[p], p.spec.get("env", {}))
                if expected is None:
                    expected = (p, printed)
                elif not same(printed, expected[1], tolerance):
                    raise Failure(f"prints {printed[:60]}, {expected[0].label} prints {expected[1][:60]}")
            except Failure as problem:
                p.failure = str(problem)
                continue
            (slow_cores[p] if sample.pop("slow_core") else p.samples).append(sample)
    for p in programs:
        p.slow_cores = len(slow_cores[p])
        p.samples = p.samples or slow_cores[p]
    return expected[1] if expected else ""


class Results:
    """Ratios between programs, with the start of a process taken off."""

    def __init__(self, workloads, startup):
        self.workloads, self.startup = workloads, startup

    def cycles(self, program):
        if program.name == "empty":
            return program.least("cycles")
        return max(program.least("cycles") - self.startup.get(program.impl, 0), 1)

    def fastest(self, name, impl, variants=VARIANTS):
        found = [p for p in self.workloads[name] if p.impl == impl and p.variant in variants]
        return min(found, key=self.cycles, default=None)

    def comparisons(self, impl):
        """What is compared for an implementation: a mark, its own variants and those of the other implementation."""
        found = [("", ("main",), ("main",)), ("*", VARIANTS, VARIANTS)]
        if any(p.impl == impl and p.variant == NAIVE for programs in self.workloads.values() for p in programs):
            found.append((f" {NAIVE}", (NAIVE,), ("main",)))
        return found

    def ratio(self, name, impl, base, own=VARIANTS, other=VARIANTS):
        a, b = self.fastest(name, impl, own), self.fastest(name, base, other)
        return self.cycles(a) / self.cycles(b) if a and b else None


def geometric_mean(values):
    return math.exp(statistics.fmean(map(math.log, values)))


def show(value):
    return "" if value is None else f"{value:.2f}"


def detail_rows(results, names):
    for name in names:
        base = results.fastest(name, "rust", ("main",)) or results.workloads[name][0]
        for p in results.workloads[name]:
            yield [
                name, p.label, str(len(p.samples)),
                f"{p.least('user') * 1e3:.1f}", f"{p.median('user') * 1e3:.1f}",
                f"{p.least('wall') * 1e3:.1f}",
                f"{p.least('instructions') / 1e6:.1f}", f"{p.median('instructions') / 1e6:.1f}",
                f"{p.least('cycles') / 1e6:.1f}", f"{p.median('cycles') / 1e6:.1f}",
                f"{p.least('instructions') / p.least('cycles'):.2f}",
                f"{p.least('memory') / 2**20:.1f}",
                show(results.cycles(p) / results.cycles(base)),
            ]


DETAIL = ["workload", "program", "runs", "user ms", "median", "wall ms", "instr M", "median", "cycles M", "median",
          "IPC", "peak MB", "/ rust"]


def summary_rows(results, names, pairs, losses):
    """The ratios of each pair, main programs, fastest variants and naive forms, and why the first one loses."""
    for name in names:
        ratios, notes = [], []
        for impl, base in pairs:
            main, best, *naive = found = [results.ratio(name, impl, base, a, b) for _, a, b in results.comparisons(impl)]
            ratios += found
            reasons = losses.get(impl, {})
            if (note := reasons.get(name)) and max(main or 0, best or 0) > MARGIN:
                notes.append(note)
            elif main and main > MARGIN:
                notes.append(f"no reason given for {impl}")
            if naive and (naive[0] or 0) > MARGIN:
                notes.append(f"{NAIVE}: {reasons.get(f'{name}.{NAIVE}', 'no reason given')}")
        yield [name, *map(show, ratios), "; ".join(dict.fromkeys(notes))]


def mean_rows(results, names, pairs):
    """Geometric means of the groups, of all workloads and of those that have a naive form."""
    names = [n for n in names if n != "empty"]
    naive = [n for n in names if any(p.variant == NAIVE for p in results.workloads[n])]
    groups = [(g, [n for n in names if WORKLOADS[n][0] == g]) for g in GROUPS[1:]] + [("all", names)]
    if naive:
        groups.append((f"the {len(naive)} with a {NAIVE} form", naive))
    for text, inside in groups:
        cells = []
        for impl, base in pairs:
            for _, own, other in results.comparisons(impl):
                found = [r for n in inside if (r := results.ratio(n, impl, base, own, other))]
                cells.append(show(geometric_mean(found)) if found else "")
        if any(cells):
            yield [f"mean of {text}", *cells, ""]


def print_table(head, rows, out=sys.stdout):
    rows = [head, *rows]
    widths = [max(len(r[i]) for r in rows) for i in range(len(head))]
    for r in rows:
        left = 2 if head is DETAIL else 1
        cells = [c.ljust(w) if i < left or i == len(head) - 1 and head is not DETAIL else c.rjust(w)
                 for i, (c, w) in enumerate(zip(r, widths))]
        print("  ".join(cells).rstrip(), file=out)


def gate(results, names, impl, reasons):
    """Lists every loss of an implementation; the exit code is 1 when one of them has no reason."""
    silent = False
    for name in names:
        for base in ("rust", "v1"):
            for mark, own, other in results.comparisons(impl):
                ratio = results.ratio(name, impl, base, own, other) if base != impl else None
                if ratio and ratio > MARGIN:
                    key = f"{name}.{NAIVE}" if own == (NAIVE,) else name
                    silent |= key not in reasons
                    print(f"{name}: {impl}{mark} takes {ratio:.2f} times as long as {base}{mark if own == other else ''}, "
                          f"{reasons.get(key, 'NO REASON GIVEN')}")
    return 1 if silent else 0


def markdown_table(head, rows):
    return "\n".join("| " + " | ".join(r) + " |" for r in [head, ["---"] * len(head), *rows]) + "\n"


def choose(words):
    if not words:
        return list(WORKLOADS)
    unknown = [w for w in words if w not in WORKLOADS and w not in GROUPS]
    if unknown:
        raise SystemExit(f"no such workload or group: {', '.join(unknown)}")
    return [n for n, (group, _, _) in WORKLOADS.items() if n in words or group in words]


def configuration(settings):
    config = json.loads((ROOT / "implementations.json").read_text())
    for setting in settings:
        path, _, value = setting.partition("=")
        impl, _, key = path.partition(".")
        config.setdefault(impl, {"dir": impl})[key] = value.split(" && ") if key == "build" else value
    return config, config.pop("vars")


def compiler_folder(name, places):
    """The folder with build/rush of one generation: BENCH_V1 or BENCH_V2, or the first of the places that has one."""
    if named := os.environ.get(f"BENCH_{name.upper()}"):
        return str(Path(named).resolve())
    found = [folder for place in places if ((folder := (ROOT / place).resolve()) / "build/rush").exists()]
    return str(found[0] if found else (ROOT / places[0]).resolve())


def build(programs, variables):
    BIN.mkdir(parents=True, exist_ok=True)
    start = time.perf_counter()
    with concurrent.futures.ThreadPoolExecutor(WORKERS) as pool:
        jobs = [pool.submit(p.try_build, variables) for found in programs.values() for p in found]
        try:
            for job in jobs:
                job.result()
        except BaseException:       # ended from outside: not first all the others
            pool.shutdown(wait=False, cancel_futures=True)
            raise
    print(f"built in {time.perf_counter() - start:.1f} s, load {os.getloadavg()[0]:.0f}", file=sys.stderr)


def run(programs, variables, budget):
    """Measures everything and returns what --json saves."""
    start = time.perf_counter()
    checksums = {}
    for name, found in programs.items():
        print(f"\r{name:<20}", end="", file=sys.stderr, flush=True)
        checksums[name] = run_workload(name, [p for p in found if not p.failure], variables, budget)
    took, load = time.perf_counter() - start, os.getloadavg()[0]
    print(f"\rmeasured in {took:.0f} s, load {load:.0f}", file=sys.stderr)
    return {
        "load": load, "seconds": took, "seed": SEED,
        "workloads": {
            name: {
                "group": WORKLOADS[name][0], "arguments": WORKLOADS[name][1], "checksum": checksums[name],
                "programs": {p.label: {"slow_core_runs": p.slow_cores, "samples": [] if p.failure else p.samples,
                                       "failure": p.failure} for p in found},
            } for name, found in programs.items()
        },
    }


def saved(files, config):
    """The programs with their samples from files written by --json; later files win, but all starts count."""
    programs, starts = {}, {}
    for file in files:
        for name, workload in json.loads(Path(file).read_text())["workloads"].items():
            programs[name] = []
            for label, data in workload["programs"].items():
                impl, _, variant = label.partition(" ")
                program = Program(impl, config[impl], name, variant or "main")
                program.samples, program.failure = data["samples"], data.get("failure")
                if name == "empty":
                    starts.setdefault(label, []).extend(data["samples"])
                    program.samples = starts[label]
                programs[name].append(program)
    return programs


def report(programs, names, impls, losses, markdown):
    """Prints the table of all programs and the table of ratios; returns the ratios."""
    startup = {p.impl: p.least("cycles") for p in programs.get("empty", []) if p.variant == "main"}
    results = Results(programs, startup)
    present = [i for i in impls if any(p.impl == i for found in programs.values() for p in found)]
    pairs = [(i, base) for i in present for base in ("rust", "v1") if base in present and i not in ("rust", base)]
    tables = [(DETAIL, list(detail_rows(results, names)))]
    if pairs:
        head = ["workload", *(f"{i}{mark}/{b}{mark if own == other else ''}"
                              for i, b in pairs for mark, own, other in results.comparisons(i)), "reason"]
        tables.append((head, [*summary_rows(results, names, pairs, losses), *mean_rows(results, names, pairs)]))
    for head, rows in tables:
        print_table(head, rows)
        print()
    if markdown:
        markdown.write_text("\n".join(markdown_table(head, rows) for head, rows in tables))
    return results


def alone():
    """Only one measurement on the machine: programs side by side disturb each other and can fill its memory."""
    lock = open(Path(tempfile.gettempdir()) / "rush-bench.lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        raise SystemExit("another measurement runs") from None
    return lock


def outcome(ratio):
    """0 wins, 1 ties, 2 loses, 3 no result."""
    return 3 if ratio is None else 0 if ratio < 1 / MARGIN else 2 if ratio > MARGIN else 1


def record(programs, startup, commit, causes, wins):
    """One row for every program of v2 in its three modes against rust and v1, and the counts for the groups.
    rust* is the fastest form in Rust: it may add in lanes by hand, what v2 does by its definition of a sum."""
    now = datetime.datetime.now()
    head = ["program", "v2", "-m", "-m -p", "rust", "rust*", "v1", "best/rust", "best/rust*", "best/v1", "state",
            "why it wins, or the cause (part: what)"]
    rows, counts, fair, groups, modes = [], [0, 0, 0, 0], 0, {}, {mode: [] for mode in OURS}

    def cycles(p):
        return None if p is None or p.failure or not p.samples else max(p.least("cycles") - startup.get(p.impl, 0), 1)

    def least(found, impls, variants):
        return min((c for p in found if p.impl in impls and p.variant in variants and (c := cycles(p))), default=None)

    def over(a, b):
        return a / b if a and b else None

    for name, found in programs.items():
        if name == "empty":
            continue
        by = {(p.impl, p.variant): p for p in found}
        fastest = least(found, ("rust",), VARIANTS)
        every = (*VARIANTS, NAIVE)
        groups.setdefault(WORKLOADS[name][0], []).append((
            over(least(found, COUNTED, ("main",)), least(found, ("rust",), ("main",))),
            over(least(found, COUNTED, every), fastest),
            over(least(found, COUNTED, ("main",)), least(found, ("v1",), ("main",))),
        ))
        for mode in OURS:
            modes[mode].append((over(least(found, (mode,), ("main",)), least(found, ("rust",), ("main",))),
                                over(least(found, (mode,), every), fastest)))
        for variant in ("main", "best", NAIVE):
            own = [by.get((i, variant)) for i in OURS]
            if not any(own):
                continue
            # a naive form is compared with the plain one, a best form with the fastest
            against = [least(found, (i,), VARIANTS if variant == "best" else ("main",)) for i in ("rust", "v1")]
            best = least([p for p in own if p], COUNTED, (variant,))
            ratios = [over(best, a) for a in against]
            results = [outcome(r) for r, a in zip(ratios, against) if a]
            worst = 3 if best is None else 2 if 2 in results else 1 if 1 in results else 0
            counts[worst] += 1
            state = ("wins", "ties", "loses to " + " and ".join(i for i, r in zip(("rust", "v1"), ratios) if outcome(r) == 2),
                     "FAILS")[worst]
            fair += outcome(over(best, fastest)) == 0
            texts = [f"{OURS[p.impl]}: {p.failure}" for p in own if p and p.failure]
            title = {"main": name, NAIVE: f"{name}.{NAIVE}"}.get(variant, f"{name}_{variant}")
            cells = ["" if (c := cycles(p)) is None else f"{c / 1e6:.0f}" for p in own]
            if cycles(own[1]) and cycles(own[2]) and abs(own[2].least("instructions") / own[1].least("instructions") - 1) < 0.01:
                cells[2] = "="
            rows.append([title, *cells,
                         *("" if c is None else f"{c / 1e6:.0f}" for c in (against[0], fastest, against[1])),
                         show(ratios[0]), show(over(best, fastest)), show(ratios[1]),
                         "; ".join([state, *texts]).replace("|", "/"),
                         (wins if state == "wins" else causes).get(title, "not looked at").replace("|", "\\|")])

    def tallies(found):
        cells = [str(len(found))]
        for column in zip(*found):
            known = [r for r in column if r]
            cells += [" / ".join(str(sum(outcome(r) == k for r in column)) for k in range(4)),
                      show(geometric_mean(known)) if known else ""]
        return cells

    group_rows = [[group, *tallies(found)]
                  for group, found in [*groups.items(), ("all", [r for g in groups.values() for r in g])]]
    mode_rows = [[OURS[mode], *tallies(found)] for mode, found in modes.items()]
    group_head = ["group", "workloads", "plain form against plain Rust", "mean", "fastest form against fastest Rust", "mean",
                  "plain form against plain v1", "mean"]
    text = f"# {now:%Y-%m-%d %H:%M}, commit {commit}\n\nMillions of cycles, least of several runs, the start of a process taken off. " \
           f"-m: with the answers of the memory analysis, the mode that is counted; -m -p: with proofs as well, `=` where the " \
           f"instructions differ by less than 1 percent. Load of the machine {os.getloadavg()[0]:.0f}.\n\n" \
           f"{counts[0]} programs beat plain Rust and v1, {counts[1]} tie (within 3 percent), {counts[2]} lose to one of them, " \
           f"{counts[3]} give no result. Against the fastest form in Rust (rust*, lanes written by hand included) {fair} of " \
           f"{len(rows)} programs are faster. The causes stand in losses.json; where a win is no better code for the same work, " \
           f"the last column says so (wins.json).\n\n## By group\n\nWorkloads that win / tie / lose / give no result, and the " \
           f"geometric mean of the ratios (below 1: v2 is faster).\n\n" + markdown_table(group_head, group_rows) + \
           "\n## By mode\n\n" + markdown_table(["mode", *group_head[1:6]], mode_rows) + \
           "\n## Programs\n\n" + markdown_table(head, rows)
    file = ROOT / "results" / f"{now:%Y-%m-%d-%H%M}-{commit.split()[0]}.md"
    file.parent.mkdir(exist_ok=True)
    file.write_text(text)
    print(text)
    print(file, file=sys.stderr)


def built_from(folder):
    """The commit of which build/rush was made; a table with a commit needs a compiler that is as new as the sources."""
    folder = Path(folder)
    made = (folder / "build/rush").stat().st_mtime if (folder / "build/rush").exists() else 0
    for part in ("compiler", "runtime", "std"):
        for file in (folder / part).rglob("*"):
            if file.is_file() and file.stat().st_mtime > made:
                raise SystemExit(f"{file} is newer than build/rush: tools/build_rush.sh first")
    p = subprocess.run(["git", "-C", folder, "rev-parse", "--short", "HEAD"], capture_output=True, text=True)
    return p.stdout.strip() or "unknown"


def leave(number, _):
    raise SystemExit(128 + number)


def main():
    signal.signal(signal.SIGTERM, leave)        # a run that is ended takes its program with it
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("names", nargs="*", help="workloads or groups: " + ", ".join(GROUPS))
    parser.add_argument("--impl", help="implementations, separated by commas; all that have sources by default")
    parser.add_argument("--variants", default=",".join((*VARIANTS, NAIVE)))
    parser.add_argument("--budget", type=float, default=2.0, help="seconds for the repetitions of one workload")
    parser.add_argument("--set", action="append", default=[], metavar="IMPL.KEY=VALUE")
    parser.add_argument("--json", type=Path, help="save every sample")
    parser.add_argument("--markdown", type=Path, help="save the tables")
    parser.add_argument("--show", nargs="+", metavar="JSON", help="print saved samples instead of running")
    parser.add_argument("--gate", metavar="IMPL")
    parser.add_argument("--record", action="store_true", help="v2 with and without --copies against rust and v1, into results/")
    parser.add_argument("--commit", help="for --record with --show: what was measured")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--build-only", action="store_true")
    options = parser.parse_args()

    names = choose(options.names)
    if options.list:
        print_table(["workload", "group", "arguments after the seed", ""], [[n, *WORKLOADS[n][:2], ""] for n in names])
        return 0
    config, variables = configuration(options.set)
    variables = {k: compiler_folder(k, places) for k, places in variables.items()}
    impls = options.impl.split(",") if options.impl else list(RECORDED) if options.record else [i for i, spec in config.items() if not spec.get("optional")]
    variants = options.variants.split(",")
    if options.show:
        programs = saved(options.show, config)
        programs = {n: [p for p in found if p.impl in impls and p.variant in variants]
                    for n, found in programs.items() if n in names or n == "empty"}
    else:
        measured = names if "empty" in names else ["empty", *names]
        programs = {n: [p for i in impls for v in variants if (p := Program(i, config[i], n, v)).source.exists()]
                    for n in measured}
    programs = {name: found for name, found in programs.items() if found}
    names = [n for n in names if n in programs]

    if not options.show:
        lock = alone()  # noqa: F841: held until the end of the program
        commit = built_from(variables["v2"]) if options.record else ""
        build(programs, variables)
        if options.build_only:
            failed = [p for found in programs.values() for p in found if p.failure]
            for p in failed:
                print(f"{p.binary.name}: {p.failure}")
            return int(bool(failed))
        samples = run(programs, variables, options.budget)
        if options.json:
            options.json.write_text(json.dumps(samples, indent=1))
    losses_file = ROOT / "losses.json"
    losses = json.loads(losses_file.read_text()) if losses_file.exists() else {}
    if options.record:
        starts = {p.impl: p.least("cycles") for p in programs.get("empty", []) if p.variant == "main" and p.samples}
        causes = json.loads((ROOT / "losses.json").read_text()).get("v2", {})
        record(programs, starts, options.commit if options.show else commit, causes, json.loads((ROOT / "wins.json").read_text()))
        return 0
    failed = [p for found in programs.values() for p in found if p.failure]
    programs = {n: working for n, found in programs.items() if (working := [p for p in found if not p.failure and p.samples])}
    names = [n for n in names if n in programs]
    results = report(programs, names, impls, losses, options.markdown)
    if failed:
        print(f"{len(failed)} programs without a result:")
        for p in failed:
            print(f"  {p.binary.name}: {p.failure}")
    if options.gate:
        lost = gate(results, names, options.gate, losses.get(options.gate, {}))
        return 1 if any(p.impl == options.gate for p in failed) else lost
    return 0


if __name__ == "__main__":
    sys.exit(main())
