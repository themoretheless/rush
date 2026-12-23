#!/usr/bin/env python3
"""Development aid: random programs of tools/rirgen.py through several tools, compared with the reference interpreter.

usage: rirfuzz.py FIRST COUNT [-j N] [--clang] [--tool 'COMMAND [OPTIONS]']... [options of rirgen.py]

The programs FIRST .. FIRST + COUNT - 1 run in `build/interp run FILE --strict`, which must accept them, and in every tool as
"COMMAND run FILE [OPTIONS]"; --clang runs them as C made by tools/rir2c.py. The number behind "trap site" may differ for a tool, because
checks may be moved and merged, but not for clang. What differs stays in build/fuzz with the output of each side, the rest is deleted;
tools/rirgen.py with the same number and options makes any of the programs again.
Exit code 1 when anything differs."""
import os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
CLANG = 'clang -std=gnu2x -O0 -ffp-contract=off -mcpu=apple-m4 -Wno-everything'.split()
BATCH = 20          # programs in one C file


def run(command, seconds=20):
    try: r = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=seconds)
    except subprocess.TimeoutExpired: return f'no end after {seconds} seconds\n'
    return r.stdout.decode(errors='replace') + (f'exit {r.returncode}\n' if r.returncode else '')


def same(a, b): return re.sub('trap site .*', 'trap', a) == re.sub('trap site .*', 'trap', b)


def batch(seeds, folder, options, tools, clang):
    """[(seed, what is wrong)] and the number of programs that trap"""
    subprocess.run([sys.executable, HERE + '/rirgen.py', str(seeds[0]), '--count', str(len(seeds)), '--dir', folder] + options, check=True)
    files = [f'{folder}/{n}.rir' for n in seeds]
    if clang:
        base = f'{folder}/batch{seeds[0]}'
        with open(base + '.c', 'w') as f: subprocess.run([sys.executable, HERE + '/rir2c.py'] + files, stdout=f, check=True)
        subprocess.run(CLANG + [base + '.c', '-o', base, '-lm'], check=True)
    wrong, traps = [], 0
    for k, (n, file) in enumerate(zip(seeds, files)):
        want = run([ROOT + '/build/interp', 'run', file, '--strict'])
        traps += 'trap site' in want
        results = [('interp', want)] + [(t, run([t.split()[0], 'run', file] + t.split()[1:])) for t in tools] + ([('clang', run([base, str(k)]))] if clang else [])
        bad = ['interp'] if re.search('^exit |^no end', want, re.M) else [t for t, r in results if r != want and (t == 'clang' or not same(r, want))]
        if not bad: os.unlink(file); continue
        wrong.append((n, bad))
        for t, r in results:
            with open(f'{file}.{os.path.basename(t.split()[0])}{"".join(t.split()[1:])}', 'w') as f: f.write(r)
    if clang: os.unlink(base); os.unlink(base + '.c')
    return wrong, traps


def main():
    a = sys.argv[1:]
    if len(a) < 2 or not (a[0] + a[1]).isdigit(): sys.exit(__doc__)
    first, count, jobs, clang, tools, options = int(a[0]), int(a[1]), 4, False, [], []
    a = a[2:]
    while a:
        x = a.pop(0)
        if x == '-j': jobs = int(a.pop(0))
        elif x == '--clang': clang = True
        elif x == '--tool': tools.append(a.pop(0))
        else: options.append(x)
    for t in [ROOT + '/build/interp'] + tools:
        if not os.access(t.split()[0], os.X_OK): sys.exit(f'there is no tool {t.split()[0]}')
    folder = ROOT + '/build/fuzz/' + (''.join(options).strip('-') or 'plain')     # the same number is another program with other options
    os.makedirs(folder, exist_ok=True)
    seeds = range(first, first + count)
    with ThreadPoolExecutor(jobs) as pool:
        results = list(pool.map(lambda k: batch(seeds[k:k + BATCH], folder, options, tools, clang), range(0, count, BATCH)))
    wrong = [w for l, _ in results for w in l]
    for n, bad in wrong[:40]: print(f'{folder}/{n}.rir: {", ".join(bad)}')
    print(f'{count} programs, {sum(t for _, t in results)} of them trap, {len(wrong)} differ')
    return 1 if wrong else 0


if __name__ == '__main__': sys.exit(main())
