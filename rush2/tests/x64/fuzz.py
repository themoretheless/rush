#!/usr/bin/env python3
"""Random programs of tools/rirgen.py as x86-64 code against the interpreter.
usage: fuzz.py FIRST COUNT [--dbg] [--levels raw,0,1] [options of rirgen.py]    what differs stays in build/x64fuzz"""
import os, re, shutil, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from corpus import ROOT, SIZE, TOOL, pack


def main():
    args = sys.argv[1:]
    first, count = int(args.pop(0)), int(args.pop(0))
    tool, levels = TOOL, ['raw', '0', '1']
    if '--dbg' in args: args.remove('--dbg'); tool += '.dbg'
    if '--levels' in args: i = args.index('--levels'); levels = args[i + 1].split(','); del args[i:i + 2]
    folder = ROOT + '/build/x64fuzz'
    os.makedirs(folder, exist_ok=True)
    wrong = traps = lines = 0
    for at in range(first, first + count, SIZE):
        n = min(SIZE, first + count - at)
        subprocess.run([sys.executable, ROOT + '/tools/rirgen.py', str(at), '--count', str(n), '--dir', folder] + args, check=True)
        files = [f'{folder}/{k}.rir' for k in range(at, at + n)]
        want = {}
        for f in files:
            r = subprocess.run([ROOT + '/build/interp', 'run', f, '--strict'], stdin=subprocess.DEVNULL, timeout=100, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            want[f] = re.sub('trap site .*', 'trap', r.stdout.decode(errors='replace') + f'exit {r.returncode}')
            traps += 'trap\n' in want[f]; lines += want[f].count('\n')
        bad = set()
        for level in levels:
            for f, t in pack(files, level, tool).items():
                t = re.sub('trap site .*', 'trap', t)
                if t == want[f]: continue
                bad.add(f); wrong += 1
                a, b = t.split('\n'), want[f].split('\n')
                k = next((k for k in range(min(len(a), len(b))) if a[k] != b[k]), min(len(a), len(b)))
                if wrong <= 12: print(f'DIFFERS {level} {os.path.basename(f)} line {k + 1}: got {a[k:k + 2]}, want {b[k:k + 2]}'[:400])
        for f in files:
            if f not in bad: os.remove(f)
    print(f'x64 random programs from {first}: {count * len(levels) - wrong} passed, {wrong} failed; {traps} trap, {lines} lines of output')
    return wrong != 0


if __name__ == '__main__': sys.exit(main())
