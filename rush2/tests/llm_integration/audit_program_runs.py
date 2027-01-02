"""Check the published execution records offline. This never runs or builds programs."""

import argparse
from collections import Counter
import csv
import math
from pathlib import Path
import re

import verify_programs as verify


def table(path):
    with path.open(newline="") as source:
        return list(csv.reader(source))


def stamp(line, name):
    label = f"{name} sha256 "
    assert line.startswith(label) and re.fullmatch("[0-9a-f]{64}", line[len(label):]), line
    return line[len(label):]


def execution(folder, label, expected, binary):
    prefix = folder / "14-programs"
    suffix = "-fast" if label == "rush-fast" else ""
    lines = Path(f"{prefix}-transcript{suffix}.txt").read_text().splitlines()
    compiler = stamp(lines[0], "rush")
    weights = stamp(lines[1], "gguf")
    if binary is not None:
        assert verify.file_digest(binary) == compiler, binary
    start = 2
    results, times, checkpoint = [], [], None
    for paranoid in (False, True):
        end = lines.index(verify.WHOLE, start) + 1
        section = lines[start:end]
        for line in section:
            assert (line.startswith(("note[", "and ", "whole:", "models:", "passed ")) or
                    verify.RUN.fullmatch(line)), line
        results.append(verify.audit("\n".join(section), expected, paranoid))
        start = end
        for copies in (False, True):
            end = lines.index(verify.EXTRA, start) + 1
            assert lines[start] == verify.ENTRY, lines[start]
            report = "\n".join(lines[start:end])
            times.append(verify.audit_extra(report, copies, paranoid))
            checkpoint = verify.audit_checkpoint(report, checkpoint)
            start = end
    assert lines[start:] == [verify.COMPLETED], lines[start:]
    runs = table(Path(f"{prefix}-runs{suffix}.csv"))
    assert len(runs) == 61
    assert runs[0] == ["program", "expected_exit", *(
        f"{mode}_{field}" for mode in verify.MODES for field in ("exit", "ms"))]
    codes = Counter()
    for row, (program, expected_code) in zip(runs[1:], expected.items()):
        values = [item for batch in results for copies in (False, True)
                  for item in batch[program, copies]]
        assert row == [program + ".rush", str(expected_code), *map(str, values)], row
        codes.update(values[::2])
    assert codes == {0: 236, 101: 4}, codes
    extra = table(Path(f"{prefix}-extra{suffix}.csv"))
    assert len(extra) == 10
    assert extra[0] == ["program", *(f"{mode}_ms" for mode in verify.MODES)]
    for row, name in zip(extra[1:], verify.extra.PROGRAMS):
        assert row == [name + ".rush", *(str(batch[name]) for batch in times)], row
    print(f"{label} {compiler}: 4 × (9/9 + 60/60), 236 exit 0 and 4 expected assertions")
    return compiler, weights, checkpoint


def comparison(path, expected):
    rows = table(path)
    assert rows[0] == ["program", "entry", "sha256", "seed_cpu_ms", "fast_cpu_ms",
                       "seed_million_instructions", "fast_million_instructions"]
    assert len(rows) == 71
    cases = {(p + ".rush", "main") for p in (*expected, *verify.extra.PROGRAMS)}
    cases.add(("2-game.rush", "film"))
    products = {}
    for row in rows[1:]:
        program, entry, digest, *stats = row
        assert (program, entry) not in products, row
        assert re.fullmatch("[0-9a-f]{64}", digest), row
        assert len(stats) == 4 and all(math.isfinite(float(s)) and float(s) > 0 for s in stats), row
        products[program, entry] = digest
    assert set(products) == cases
    return products


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=verify.ROOT / "ru")
    parser.add_argument("--rush", type=Path, help="also compare the local compiler digest")
    parser.add_argument("--fast", type=Path, help="also compare the local rush-fast digest")
    parser.add_argument("--gguf", type=Path, help="also compare the local weights digest")
    args = parser.parse_args()
    expected = verify.originals()
    a, weights, checkpoint = execution(args.folder, "rush", expected, args.rush)
    b, other_weights, other_checkpoint = execution(args.folder, "rush-fast", expected, args.fast)
    assert a != b and weights == other_weights and checkpoint == other_checkpoint
    if args.gguf is not None:
        assert verify.file_digest(args.gguf) == weights
    assert comparison(args.folder / "14-programs-compilers.csv", expected) == comparison(
        args.folder / "14-programs-compilers-clean.csv", expected)
    print(f"552 recorded results, 70 matching executable hashes, GGUF {weights}, checkpoint {checkpoint}")
