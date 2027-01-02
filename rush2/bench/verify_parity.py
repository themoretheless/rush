"""Run from rush2 with the directory containing paired CSVs and current/logs."""
import csv
import json
import math
import statistics
import sys
from collections import defaultdict
from pathlib import Path


def paired(root):
    ratios = defaultdict(list)
    for stem, count, sizes in [('views', 26, 2), ('aligned/matrix', 36, 1)]:
        keys = None
        for i in range(1, 6):
            suffix = '' if i == 1 and stem == 'views' else str(i)
            seen = set()
            with (root / f'{stem}{suffix}.csv').open() as f:
                for row in csv.DictReader(f):
                    name = row['kernel']
                    key = name, int(row['n']), int(row['round'])
                    t1, t2 = float(row['rush1_ns']), float(row['rush2_ns'])
                    if key in seen or not (0 < t1 < math.inf and 0 < t2 < math.inf):
                        raise ValueError((f.name, key))
                    seen.add(key)
                    ratios[name].append(t2 / t1)
            shapes = {(name, n) for name, n, _ in seen}
            if (len({name for name, n in shapes}) != count or len(shapes) != count * sizes
                    or seen != {(name, n, r) for name, n in shapes for r in range(11)}
                    or keys is not None and keys != seen):
                raise ValueError(stem)
            keys = seen
    if len(ratios) != 62:
        raise ValueError('missing kernels')
    med = {k: statistics.median(v) for k, v in ratios.items()}
    print('pairs', sum(map(len, ratios.values())), 'geomean', statistics.geometric_mean(med.values()))
    print('fastest', sorted(med.items(), key=lambda x: x[1])[:2], 'above 1.01', [k for k in med if med[k] > 1.01])


def verify(root):
    cases = json.loads((root / 'matrix/cases.json').read_text())
    expected = {'test_' + p.stem for p in (root / 'tests/lanes/run').glob('*.rush')}
    benches = {p.stem for p in (root / 'bench/v2').glob('*.rush')}
    if (len(expected) < 120 or len(benches) < 85 or expected | benches != cases.keys()
            or {name for name, row in cases.items() if row[-1] is None} != benches):
        raise ValueError('incomplete manifest')
    reference = {}
    ok = True
    for target in ['macos-arm64', 'linux-arm64', 'windows-x86_64']:
        seen = set()
        passed = [0, 0]
        for line in (root / f'logs/{target}.jsonl').read_text().splitlines():
            row = json.loads(line)
            name = row['name']
            if name in seen or row['target'] != target:
                raise ValueError(name)
            seen.add(name)
            src, _, tol, want = cases[name]
            bench = want is None
            output = row.get('out', '')
            valid = (row['status'] == (101 if want == 'TRAP' else 0)
                     and len(row['ns']) == (3 if bench else 1)
                     and min(row['ns']) > 0 and not row.get('unstable'))
            if bench:
                if target == 'macos-arm64':
                    reference[name] = output
                ref = reference[name]
                same = output == ref
                if not same and tol and output.strip():
                    try:
                        same = math.isclose(float(output), float(ref), rel_tol=tol)
                    except ValueError:
                        pass
                valid &= bool(output.strip()) and same
            elif want != 'TRAP':
                valid &= output == (root / src).with_suffix('.want').read_text()
            if valid:
                passed[int(bench)] += 1
            else:
                print(target, name, row['status'], row.get('err', '')[:60])
        print(target, 'tests, benchmarks', passed, 'missing', len(cases.keys() - seen))
        ok &= passed == [len(expected), len(benches)]
    return ok


if __name__ == '__main__':
    root = Path(sys.argv[1])
    paired(root)
    if sys.argv[2:] != ['--pairs-only']:
        sys.exit(not verify(root / (sys.argv[2] if len(sys.argv) > 2 else 'current')))
