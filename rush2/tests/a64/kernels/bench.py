#!/usr/bin/env python3
"""Compares the code of the ARM64 back end with clang -O3 without vectors: cycles and instructions of each kernel.

usage: bench.py [--translate] [-n RUNS] [KERNEL...]     needs build/tool_a64

kernels.c is what both sides get: clang compiles it, and kernels.rir is the same program after clang's own passes and
the optimiser of this repository without vectors. --translate makes it again; that needs C2RIR = tests/opt/c2rir.py and
OPT = the tool of the optimiser. hand.rir holds what cannot be translated.

Where the code happens to lie in memory changes the speed of some kernels by up to 40 percent. So every run has the code
of both sides at another place, and the best run of each counts."""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
BUILD = ROOT + '/build'
CLANG = 'clang -O3 -fno-vectorize -fno-slp-vectorize -ffp-contract=off -mcpu=apple-m4 -Wall'.split()


def sh(*command, **more): return subprocess.run(command, check=True, stdin=subprocess.DEVNULL, **more)
def text(*command): return sh(*command, stdout=subprocess.PIPE).stdout.decode()


def link(name, objects, shift):
    with open(f'{BUILD}/shift{shift}.s', 'w') as f: f.write(f'.text\n.p2align 4\n.space {shift}\n')
    sh('clang', '-c', f'{BUILD}/shift{shift}.s', '-o', f'{BUILD}/shift{shift}.o')
    sh('clang', f'{BUILD}/shift{shift}.o', *objects, '-o', f'{BUILD}/{name}{shift}')
    return f'{BUILD}/{name}{shift}'


def measure(programs, names):
    best = {}
    for p in programs:
        for n in names or ['']:
            for line in text(p, *([n] if n else [])).splitlines():
                k, c, i, r = line.split()
                old = best.get(k, (1 << 62, 1 << 62, r))
                best[k] = (min(int(c), old[0]), min(int(i), old[1]), r)
    return best


def main():
    args, names, runs = sys.argv[1:], [], 3
    while args:
        a = args.pop(0)
        if a == '--translate':
            with open(BUILD + '/kernels.rir', 'w') as f: sh(sys.executable, os.environ['C2RIR'], '--clang', HERE + '/kernels.c', stdout=f)
            with open(HERE + '/kernels.rir', 'w') as f: sh(os.environ['OPT'], 'print', BUILD + '/kernels.rir', stdout=f)
        elif a == '-n': runs = int(args.pop(0))
        else: names.append(a)
    sh(*CLANG, '-c', HERE + '/bench.c', '-o', BUILD + '/bench.o')
    sh(*CLANG, '-c', HERE + '/kernels.c', '-o', BUILD + '/kernels_c.o')
    ours = []
    for n in ('kernels', 'hand'):
        with open(f'{BUILD}/{n}.s', 'w') as f: sh(BUILD + '/tool_a64', 'asm', f'{HERE}/{n}.rir', stdout=f)
        sh('clang', '-c', f'{BUILD}/{n}.s', '-o', f'{BUILD}/{n}_r.o')
        ours.append(f'{BUILD}/{n}_r.o')
    shifts = [16 * i for i in range(runs)]
    c = measure([link('bench_c', [BUILD + '/bench.o', BUILD + '/kernels_c.o'], s) for s in shifts], names)
    r = measure([link('bench_r', [BUILD + '/bench.o', *ours], s) for s in shifts], names)
    print(f'{"kernel":10} {"clang cycles":>13} {"ours":>13} {"ratio":>7} {"clang instr":>13} {"ours":>13} {"ratio":>7}')
    for k in c:
        a, b = c[k], r[k]
        print(f'{k:10} {a[0]:13,} {b[0]:13,} {b[0] / a[0]:7.3f} {a[1]:13,} {b[1]:13,} {b[1] / a[1]:7.3f}{"" if a[2] == b[2] else "   WRONG RESULT"}{"  <--" if b[0] > 1.03 * a[0] else ""}')


main()
