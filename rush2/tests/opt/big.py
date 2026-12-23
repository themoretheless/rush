#!/usr/bin/env python3
"""Development aid: large modules of random code, to measure how the time of the optimiser grows.

usage: big.py SHAPE INSTRUCTIONS > FILE.rir
       big.py copies NUMBER FILE.rir.. > ALL.rir       all programs in one module, NUMBER times under other names
SHAPE: many = functions of about 100 instructions, half of them called; one = a single function;
       straight = a single block; ladder = blocks that join in a row; nest = many small loops with accesses in rows and columns"""
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rirgen import Func, Gen

shape, want = sys.argv[1], int(sys.argv[2])
if shape == 'copies':
    for i in range(want):
        for k, file in enumerate(sys.argv[3:]):
            text = open(file).read()
            own = set(re.findall(r'^(?:data|func) @([\w.]+)', text, re.M))
            text = re.sub(r'@([\w.]+)', lambda n: f'@{n[1]}_{k}_{i}' if n[1] in own else n[0], text)
            # Nothing calls the main functions
            print(re.sub(r'^(func @main_\d+_\d+\(\) -> \(.*?\))', r'\1 export', text, flags=re.M))
    sys.exit()
gen = Gen(7)
r = gen.r
gen.floats, gen.vectors = True, False


def size(f): return len(f.lines)


def check(f):
    """Checks as a front end writes them. None fails always: what stands behind one like that would go"""
    site = r.randrange(1, 90)
    x, y = f.value('i64'), f.value('i64')
    if r.random() < 0.5: f.line(f'chkidx {x}, {gen.big(f, 64)}, site {site}')
    else: f.define('i64', f'{r.choice(["saddt", "ssubt", "smult"])}.i64 {x}, {y if r.random() < 0.5 else r.randrange(1, 100)}, site {site}')


def filled(name, limit, step):
    """A function that takes numbers, with at least `limit` instructions"""
    f = Func(gen, name, ['i64', 'i64', 'i32', 'i32'], ['i64'], 'any')
    f.budget = 1 << 60
    f.early = f.panic = lambda: None        # the end must be reached
    f.total, f.weight, f.check = False, 1, lambda: check(f)
    f.head()
    f.make_slots()
    for i in range(4):
        ty = r.choice(['i64', 'i32'])
        f.cells[f'c{i}'] = (ty, f.value(ty))
    while size(f) < limit:
        f.budget = 1 << 60
        step(f)
        del f.scope[:-60]
    f.results()
    return f


def simple(f):
    for _ in range(20): f.simple()


def join(f): f.branch(1)


def loops(f): f.loop(2)


def mixed(f): f.body(4, 3)


steps = {'one': mixed, 'straight': simple, 'ladder': join, 'nest': loops}
gen.r.seed(want)
if shape == 'many':
    left = want
    while left > 0:
        f = filled(f'f{len(gen.funcs)}', 100, mixed)
        left -= size(f)
        if len(gen.funcs) < 8 or r.random() < 0.1: gen.funcs.append(f)
        gen.out.append(f.text())
else:
    gen.out.append(filled('f', want, steps[shape]).text())
print('\n'.join(gen.out))
