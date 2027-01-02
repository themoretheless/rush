"""Build from rush2, then run from matrix/ on the target host."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import re
import shlex
import subprocess
import time

TARGETS = ('macos-arm64', 'linux-arm64', 'windows-x86_64')


def manifest():
    work = {n: (a, float(t)) for n, a, t in re.findall(
        r'Workload\("(\w+)", "[^"]+", "([^"]*)", ([^)]*)\)', Path('bench/run.rush').read_text())}
    cases = {}
    for src in sorted(Path('bench/v2').glob('*.rush')):
        n = src.stem
        key = n if n in work else n.removesuffix('_best').split('.')[0].removesuffix('_lib')
        args, tol = work[key]
        cases[n] = [str(src), '20261222 ' + args, tol, None]
    for src in sorted(Path('tests/lanes/run').glob('*.rush')):
        expected = src.with_suffix('.want')
        if expected.exists():
            want = expected.read_text()
        elif src.with_suffix('.trap').exists():
            want = 'TRAP'
        else:
            raise ValueError(f'No expectation for {src}')
        cases['test_' + src.stem] = [str(src), '', 0, want]
    return cases


def build(target, jobs):
    cases = manifest()
    out = Path('matrix', target)
    out.mkdir(parents=True, exist_ok=True)

    def compile_case(name):
        binary = out / (name + '.exe')
        opts = [] if target == 'macos-arm64' else ['--target', target]
        subprocess.run(['build/rush', 'build', '--verify', *opts, cases[name][0], '-o', binary],
                       check=True, timeout=180, stdout=subprocess.DEVNULL)
    with ThreadPoolExecutor(jobs) as pool:
        list(pool.map(compile_case, cases))
    Path('matrix/cases.json').write_text(json.dumps(cases))
    print(target, len(cases), 'built')


def run(target, wine):
    cases = json.loads(Path('cases.json').read_text())
    for name, (_, args, _, want) in cases.items():
        cmd = ([wine] if wine else []) + [str(Path(target, name + '.exe')), *shlex.split(args)]
        row = dict(target=target, name=name, status=-1, ns=[])
        for i in range(3 if want is None else 1):
            start = time.perf_counter_ns()
            try:
                proc = subprocess.run(cmd, capture_output=True, timeout=60)
            except subprocess.TimeoutExpired:
                row.update(status=-1, err='timeout')
                break
            row['ns'].append(time.perf_counter_ns() - start)
            output = proc.stdout.decode().replace('\r\n', '\n')
            if i and output != row['out']:
                row['unstable'] = True
            row.update(status=proc.returncode, out=output)
            if proc.returncode:
                row['err'] = proc.stderr[:400].decode(errors='replace')
                break
        print(json.dumps(row), flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['build', 'run'])
    parser.add_argument('target', choices=TARGETS)
    parser.add_argument('--wine')
    parser.add_argument('-j', type=int, default=3)
    args = parser.parse_args()
    if args.mode == 'build':
        build(args.target, args.j)
    else:
        run(args.target, args.wine)
