#!/usr/bin/env python3
"""Instructions of the innermost loops: this compiler against clang -O3 -march=x86-64-v3.
usage: counts.py [-v] [KERNEL..]     -v shows the loops. A loop is a jump back without another one inside; "step" is what
its counter or pointer grows by. Kernels: tests/loops/kernels, and k_fib, k_search of tests/a64/kernels"""
import os, re, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from listing import ROOT, listing as ours_of

CLANG = 'clang -O3 -march=x86-64-v3 -arch x86_64 -ffp-contract=off -fno-unroll-loops -c'.split()


def objdump(o):
    r = subprocess.run(['objdump', '-d', '--x86-asm-syntax=intel', '--no-show-raw-insn', o], stdout=subprocess.PIPE, check=True).stdout.decode()
    return {p.strip().split('<')[1].split('>')[0].lstrip('_'): p.strip().split('\n')[1:] for p in r.split('\n\n') if '>:' in p}


def loops(lines):
    ins = [(int(g[1], 16), re.sub(r'\s*##.*', '', g[2]).replace('\t', ' ')) for l in lines if (g := re.match(r'\s*([0-9a-f]+):\s+(.*)', l))]
    where = {a: i for i, (a, _) in enumerate(ins)}
    back = []
    for i, (a, t) in enumerate(ins):
        g = re.match(r'j\w+ 0x([0-9a-f]+)', t)
        if g and int(g[1], 16) <= a and int(g[1], 16) in where: back.append((where[int(g[1], 16)], i))
    out = []
    for s, e in back:
        if any((s2, e2) != (s, e) and s2 >= s and e2 <= e for s2, e2 in back): continue
        body = [t for _, t in ins[s:e + 1]]
        steps = [int(g[2], 0) for t in body if (g := re.match(r'(add|sub) r\w+, (-?0x[0-9a-f]+|-?\d+)$', t))] + [1 for t in body if re.match(r'(inc|dec) r', t)]
        out.append((max([abs(x) for x in steps] or [0]), body))
    return out


def main():
    args = sys.argv[1:]
    verbose = '-v' in args
    names = [a for a in args if a != '-v']
    with tempfile.TemporaryDirectory() as d:
        subprocess.run([sys.executable, ROOT + '/tests/loops/kernels/kernels.py'], stdout=open(d + '/k.rir', 'w'), check=True)
        subprocess.run(CLANG + [ROOT + '/tests/loops/kernels/kernels.c', '-o', d + '/k.o'], check=True)
        subprocess.run(CLANG + [ROOT + '/tests/a64/kernels/kernels.c', '-o', d + '/a.o'], check=True)
        ours, clang = ours_of('1', d + '/k.rir'), {k[2:]: v for k, v in objdump(d + '/k.o').items()}
        more, theirs = ours_of('1', ROOT + '/tests/a64/kernels/kernels.rir'), objdump(d + '/a.o')
        for k in ('k_fib', 'k_search'): ours[k], clang[k] = more[k], theirs[k]
    for k in names or ours:
        a, b = loops(ours[k]), loops(clang.get(k, []))
        print(f'{k:14} ours', ' '.join(f'{len(t)}/{s}' for s, t in a) or '-', '  clang', ' '.join(f'{len(t)}/{s}' for s, t in b) or '-', f'  all {len(ours[k])} : {len(clang.get(k, []))}')
        if verbose:
            for who, l in (('ours', a), ('clang', b)):
                for s, t in l: print(f'  {who} step {s}', *t, sep='\n      ')


if __name__ == '__main__': main()
