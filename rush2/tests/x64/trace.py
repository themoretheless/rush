#!/usr/bin/env python3
"""Finds the first integer that x86-64 code computes differently: prints them behind their definitions, fewer and fewer until the failure shows.
usage: trace.py [LEVEL] FILE.rir [FUNCTION: prints only there]     the program with its prints stays where the first line says"""
import os, random, re, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from corpus import ROOT, pack

args = sys.argv[1:]
level = args.pop(0) if args[0] in ('raw', '0', '1') else 'raw'
source = open(args[0]).read().split('\n')


def printing(share, seed):
    """the program with prints behind this share of its definitions: too many of them can hide a mistake"""
    pick = random.Random(seed)
    lines, late, n = [], [], 2000000
    inside = True
    for l in source:
        if l.startswith('func') and len(args) > 1: inside = f'@{args[1]}(' in l
        if l.startswith('func'): l = re.sub(r'\b(pure|reads|total)\b ?', '', l)
        l = re.sub(r'(call[px]?\.?\S*\([^)]*\).*?)\b(pure|reads|total)\b', r'\1', l)
        phi = '= phi.' in l
        if late and not phi: lines += late; late = []
        lines.append(l)
        g = re.match(r'  %(\d+) = (\w+)\.(\S+)', l)
        if not g or g[2] in ('slot', 'addr', 'const', 'proj', 'undef', 'select', 'loadn') or g[2].startswith('call') or pick.random() > share or not inside: continue
        ty = 'i32' if g[2] in ('icmp', 'fcmp') else g[3].split('.')[0]
        if g[2] == 'load': ty = g[3].split('.')[1] if '.' in g[3] else 'i64' if g[3][0] in 'iu' else {'f64': 'f64', 'v': 'v'}.get(g[3], 'f32')
        if g[2][:2] == 'vf' and g[2][:4] != 'vfcm' or ty not in ('i32', 'i64', 'f32', 'f64', 'v'): continue
        if ty == 'v' and g[2] in ('phi', 'load', 'param', 'vbsl', 'vsplat', 'vins'): continue     # may hold a NaN, whose bits are free
        out, v = [], '%' + g[1]

        def new(text):
            nonlocal n
            n += 1; out.append(f'  %{n} = {text}')
            return f'%{n}'
        if ty == 'v':
            lo = new(f'vext.i64.2d {v}, 0')
            v = new(f'xor.i64 {lo}, ' + new('mul.i64 ' + new(f'vext.i64.2d {v}, 1') + ', 3'))
        if ty[0] == 'f':
            i = 'i' + ty[1:]
            v = new(f'select.{i} ' + new(f'fcmp.eq.{ty} {v}, {v}') + ', ' + new(f'bits.{i}.{ty} {v}') + ', 0'); ty = i
        if ty == 'i32': v = new(f'sext.i64 {v}')
        out += [f'  callx @rt_test_print({770000000 + int(g[1])})', f'  callx @rt_test_print({v})']
        if phi: late += out
        else: lines += out
    return '\n'.join(lines)


def address(x): return x.lstrip('-').isdigit() and abs(int(x)) >> 28 and abs(int(x)) < 1 << 48


def difference(want, got):
    for k in range(min(len(got), len(want))):
        if got[k] != want[k] and not (address(got[k]) and address(want[k])): return k


folder = f'{ROOT}/build/x64trace{os.getpid()}'
os.makedirs(folder, exist_ok=True)
found = None
for share in (1, 0.5, 0.25, 0.12, 0.06, 0.03, 0.015):
    files = [f'{folder}/{share}_{i}.rir' for i in range(1 if share == 1 else 20)]
    for i, f in enumerate(files):
        with open(f, 'w') as o: o.write(printing(share, i))
    results = pack(files, level)
    for f in files:
        r = subprocess.run([ROOT + '/build/interp', 'run', f], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
        if r.returncode: continue                       # a print stands where none may
        want, got = (r.stdout.decode() + 'exit 0').split('\n'), results[f].split('\n')
        k = difference(want, got)
        if k is not None: found = f; break
    if found: break
else: sys.exit('no difference with any choice of prints')
print(found)
names = [i for i in range(k + 1) if re.fullmatch(r'77\d{7}', want[i])]
v = str(int(want[names[-1]]) - 770000000) if names else '-'
print(f'line {k} of {len(want)}, behind %{v}: {got[k]}, want {want[k]}')
text = open(args[0]).read()
seen = set()


def show(v, deep):
    """the definition of a value and of what it reads"""
    if v in seen or deep == 0: return
    seen.add(v)
    g = re.search(rf'^  %{v} = .*$', text, re.M)
    if not g: return
    for u in re.findall(r'%(\d+)', g[0].split('=', 1)[1]): show(u, deep - 1)
    print(g[0])


show(v, 4)
