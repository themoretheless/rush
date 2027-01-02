"""Run all 69 programs with and without --copies, with and without --paranoid.

Usage: python3 -B tests/llm_integration/verify_programs.py --gguf FILE [--csv NEW.csv] [--extra-csv EXTRA.csv]
See extra_programs.py for host requirements. The official suite also listens on
127.0.0.1:8087 and :8088. It checks its own reference data and HTTP transcripts.
"""

import argparse
import csv
from hashlib import sha256
import math
import os
from pathlib import Path
import re
import subprocess
import sys

import extra_programs as extra


ROOT = extra.ROOT
MODES = ("run", "copies", "paranoid", "paranoid_copies")
RUN = re.compile(r"(1-cad|[a-d][0-9]+) run( --copies)?: ([0-9]+) ms, status (-?[0-9]+)")
PASSED = re.compile(r"passed (\w+)\s+run \+ --copies, status (-?[0-9]+)")
VERIFIED = re.compile(r"verified ([\w-]+) copies=([01]) paranoid=([01]) in ([0-9]+) ms")
PARANOID = "whole: --paranoid for all checks, runs and tests"
WHOLE = "whole: 69 programs, 69 passed, 0 wait for the compiler, 0 FAILED"
MODELS = ("models: 60/60 executed twice, 59 exit 0, 1 expected assertion, "
          "sources and original outputs unchanged")
ENTRY = "entry selection and invalid launch options verified"
EXTRA = "9 programs executed and verified, all source digests unchanged"
COMPLETED = "9/9 and 60/60 executed in all four modes (60-program corpus: 236 exit 0, 4 expected d2)"

# Audit the sub-runs too. A timing line for the game cannot stand in for
# both entry points, or one for the agent for both permission decisions.
HTTP = [("GET", "/notes", 200), ("POST", "/notes", 201), ("POST", "/notes", 201),
        ("GET", "/notes/1", 200), ("GET", "/notes/2", 200), ("GET", "/notes/7", 404),
        ("DELETE", "/notes/1", 404), ("GET", "/notes", 200)]
EVIDENCE = {
    "1-cad": (r"CAD: [1-9]\d* STL triangles, GLB and \(1536, [1-9]\d*\) PNG",),
    "2-game": ("film: 120 distinct 960x540 frames",
               "main: native hidden window, six matching frames, Space changes frames 3-6, "
               "three invalid traces rejected"),
    "3a-chat": (r"chat: [1-9]\d* bytes", "chat: four exact records, including two identical rows"),
    "3b-train": (r"training: .+", r"checkpoint: .+"),  # values checked by audit_checkpoint
    "4-images": ("images: PNG, JPEG, exposure, two rows and malformed input",),
    "5-api": (re.escape(f"API: verified SQLite and {HTTP}"),),
    "6-search": ("search: stdin, nested files, per-file limits, exits 0/1/2",),
    "7-compiler": ("compiler: generated ARM64 executable, five results and missing variable",),
    "8-agent": ("agent allow: 3 model turns, 20 MCP POST, 5 DELETE, exit 0",
                "agent deny: 3 model turns, 16 MCP POST, 4 DELETE, exit 1"),
}


def originals():
    extra.verify_originals()
    data = ROOT / "tests/model_runtime/original.sha256"
    names = set()
    for line in data.read_text().splitlines():
        digest, name = line.split("  ", 1)
        file = ROOT / name
        assert file.parent == ROOT / "tests/models" and file not in names
        assert sha256(file.read_bytes()).hexdigest() == digest, name
        names.add(file)
    models = {f.stem for f in names if f.suffix == ".rush"}
    assert len(names) == 104 and len(models) == 60 and "d2" in models
    assert all(f.stem in models and f.suffix in (".rush", ".out") for f in names)
    assert models == {p.stem for p in (ROOT / "tests/models").glob("*.rush")}
    assert not any(line.strip() and not line.lstrip().startswith("#")
                   for line in (ROOT / "tests/whole.waits").read_text().splitlines())
    return {name: 101 if name == "d2" else 0
            for name in sorted(models, key=lambda n: (n[0], int(n[1:])))}


def file_digest(path):
    digest = sha256()
    with path.open("rb") as reader:
        for block in iter(lambda: reader.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def audit(text, expected, paranoid):
    lines = text.splitlines()
    summaries = [line for line in lines if line.startswith(("whole:", "models:"))]
    assert summaries == [PARANOID] * int(paranoid) + [MODELS, WHOLE], summaries
    seen = set()
    results = {}
    for line in lines:
        if m := PASSED.fullmatch(line):
            name, status = m.groups()
            assert name in expected and name not in seen and expected[name] == int(status), line
            seen.add(name)
        elif m := RUN.fullmatch(line):
            name, copies, ms, status = m.groups()
            if name == "1-cad":  # the only extra main run by whole.rush
                assert int(status) == 0
            else:
                assert name in expected and expected[name] == int(status), line
            key = (name, bool(copies))
            assert key not in results and 0 < int(ms) < 60_000, line
            results[key] = (int(status), int(ms))
        else:
            assert not line.startswith(("FAILED ", "waits ", "error[", "passed ")), line
            assert not re.match(r"^[\w-]+ run( |:)", line), line
    assert seen == set(expected)
    assert set(results) == {(p, flag) for p in (*expected, "1-cad") for flag in (False, True)}
    return results


def audit_extra(text, copies, paranoid):
    lines = text.splitlines()
    if lines[:1] == [WHOLE]:  # a slice starting at the preceding summary
        lines = lines[1:]
    assert lines[:1] == [ENTRY] and lines[-1:] == [EXTRA], lines[:1] + lines[-1:]
    assert tuple(EVIDENCE) == extra.PROGRAMS
    times = {}
    pos = 1
    for program, patterns in EVIDENCE.items():
        assert pos < len(lines) and lines[pos] == program, (program, lines[pos:pos + 1])
        pos += 1
        for pattern in patterns:
            assert pos < len(lines) and re.fullmatch(pattern, lines[pos]), (program, lines[pos:pos + 1])
            pos += 1
        assert pos < len(lines), program
        line = lines[pos]
        match = VERIFIED.fullmatch(line)
        assert match, line
        name, c, p, ms = match.groups()
        assert name == program, line
        assert name not in times and (int(c), int(p)) == (copies, paranoid) and int(ms) > 0, line
        times[name] = int(ms)
        pos += 1
    assert pos == len(lines) - 1, lines[pos:]
    assert tuple(times) == extra.PROGRAMS, times
    audit_checkpoint(text, None)
    return times


def audit_checkpoint(text, reference):
    lines = [line for line in text.splitlines() if line.startswith(("training:", "checkpoint:"))]
    assert len(lines) == 2, lines
    report = re.fullmatch(r"training: (\S+) -> (\S+), 12 tensors, sha256=([0-9a-f]{64})", lines[0])
    decoded = re.fullmatch(r"checkpoint: 252 correct next characters, worst mean loss (\S+)", lines[1])
    assert report and decoded, lines
    start, end, digest = report.groups()
    assert math.isfinite(float(start)) and 0 <= float(end) < min(0.02, float(start) / 10)
    assert 0 <= float(decoded[1]) < 0.02, lines[1]
    assert reference is None or reference == digest, "3b-train weights differ between modes"
    return digest


def capture(command, env=None):
    with subprocess.Popen(command, cwd=ROOT, env=env, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as p:
        lines = []
        for line in p.stdout:
            print(line, end="", flush=True)
            lines.append(line)
        if p.wait():
            raise subprocess.CalledProcessError(p.returncode, command)
    return "".join(lines)


def run(args):
    expected = originals()
    tool = args.rush.resolve(strict=True)
    gguf = args.gguf.resolve(strict=True)
    digest = file_digest(tool)
    weights = file_digest(gguf)
    print("rush sha256", digest, flush=True)
    print("gguf sha256", weights, flush=True)
    results = []
    timings = []
    checkpoint = None
    for paranoid in (False, True):
        env = dict(os.environ, RUSH=str(tool), RUSH_TEST_GGUF=str(gguf),
                   RUSH_TEST_PROGRESS="1", RUSH_TEST_PARANOID=str(int(paranoid)))
        env.setdefault("RUSH_THREADS", "8")
        command = [tool, "--no-proof-cache", "--allow", "fs.read", "--allow", "fs.write",
                   "--allow", "env", "--allow", "proc", "tests/whole.rush"]
        results.append(audit(capture(command, env), expected, paranoid))
        assert originals() == expected and file_digest(tool) == digest and file_digest(gguf) == weights
        for copies in (False, True):
            command = [sys.executable, "-Bu", Path(extra.__file__).resolve(),
                       "--rush", tool, "--gguf", gguf]
            if paranoid:
                command.append("--paranoid")
            if copies:
                command.append("--copies")
            transcript = capture(command)
            timings.append(audit_extra(transcript, copies, paranoid))
            checkpoint = audit_checkpoint(transcript, checkpoint)
            assert originals() == expected and file_digest(tool) == digest and file_digest(gguf) == weights
    if args.csv:
        with args.csv.open("x", newline="") as out:
            rows = csv.writer(out, lineterminator="\n")
            rows.writerow(["program", "expected_exit"] +
                          [f"{mode}_{field}" for mode in MODES for field in ("exit", "ms")])
            for name, code in expected.items():
                rows.writerow([name + ".rush", code] +
                              [v for res in results for c in (False, True) for v in res[name, c]])
    if args.extra_csv:
        with args.extra_csv.open("x", newline="") as out:
            rows = csv.writer(out, lineterminator="\n")
            rows.writerow(["program"] + [f"{mode}_ms" for mode in MODES])
            for name in extra.PROGRAMS:
                rows.writerow([name + ".rush"] + [batch[name] for batch in timings])
    print(COMPLETED)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rush", type=Path, default=ROOT / "build/rush")
    parser.add_argument("--gguf", type=Path, required=True)
    parser.add_argument("--csv", type=Path)
    parser.add_argument("--extra-csv", type=Path)
    args = parser.parse_args()
    outputs = [p.resolve() for p in (args.csv, args.extra_csv) if p]
    if len(set(outputs)) != len(outputs) or any(p.exists() for p in outputs):
        parser.error("CSV outputs need distinct new files")
    run(args)
