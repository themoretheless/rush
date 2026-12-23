#!/usr/bin/env python3
"""Makes a program smaller whose x86-64 code and interpretation differ: many candidates in one pack, since every start under
Rosetta is slow. Definitions become constants, statements disappear.   usage: shrink.py [LEVEL] FILE.rir SMALLER.rir"""
import os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from corpus import ROOT, pack

args = sys.argv[1:]
level = args.pop(0) if args[0] in ('raw', '0', '1') else 'raw'
source, target = args
folder = f'{ROOT}/build/x64shrink{os.getpid()}'
os.makedirs(folder, exist_ok=True)
DEF = re.compile(r'  %(\d+) = (\w+)\.(\S+)')


def kind(op, ty):
    if op in ('icmp', 'fcmp'): return 'i32'
    if op == 'load':
        p = ty.split('.')
        return p[1] if len(p) > 1 else 'i64' if p[0][0] in 'iu' else p[0] if p[0] in ('f64', 'v') else 'f32'
    return ty.split('.')[0]


def without(l):
    """the line with nothing left to do, or None when it has to stay"""
    g = DEF.match(l)
    if not g: return '' if re.match(r'  (store|callx?|chk|chkidx|qcclr|chkqc|prefetch|mfill|mcopy|astore|fence|extent)\b', l) else None
    if g[2] in ('const', 'phi', 'proj', 'param', 'slot', 'addr'): return None
    ty = kind(g[2], g[3])
    if ty == 'v': return f'  %9{int(g[1]):05} = const.i64 0\n  %{g[1]} = vsplat.v.2d %9{int(g[1]):05}'
    return f'  %{g[1]} = const.{ty} 0'


def clean(text):
    """drops constants nobody reads"""
    parts = re.split(r'^(?=func )', text, flags=re.M)
    for i, part in enumerate(parts):
        while True:
            used = set(re.findall(r'%(\d+)', re.sub(r'^  %\d+ =', '', part, flags=re.M)))
            less = ''.join(l + '\n' for l in part.split('\n') if l and not ((g := DEF.match(l)) and g[1] not in used and g[2] in ('const', 'phi', 'proj', 'vsplat', 'slot', 'addr', 'param')))
            if less == part: break
            part = less
        parts[i] = part
    return ''.join(parts).strip('\n')


def reference(f):
    try: r = subprocess.run([ROOT + '/build/interp', 'run', f, '--strict'], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=5)
    except subprocess.TimeoutExpired: return None
    return None if r.returncode else re.sub('trap site .*', 'trap', r.stdout.decode(errors='replace') + 'exit 0')


def failing(texts):
    files = [f'{folder}/{i}.rir' for i in range(len(texts))]
    for f, t in zip(files, texts):
        with open(f, 'w') as o: o.write(t + '\n')
    with ThreadPoolExecutor(2) as p: want = dict(zip(files, p.map(reference, files)))
    files = [f for f in files if want[f] is not None]
    got = pack(files, level) if files else {}
    return [f in got and ('signal' in got[f]) == dies and re.sub('trap site .*', 'trap', got[f]) != want[f] for f in (f'{folder}/{i}.rir' for i in range(len(texts)))]


text = open(source).read().strip('\n')
dies = 'signal' in pack([source], level)[source]          # a program that is wrong does not become one that dies
if not failing([text])[0]: sys.exit('both agree')
size = 64
while size:
    lines = text.split('\n')
    can = [i for i, l in enumerate(lines) if without(l) is not None]
    chunks = [can[i:i + size] for i in range(0, len(can), size)]

    def drop(sets):
        gone = {i for s in sets for i in s}
        return clean('\n'.join(without(l) if i in gone else l for i, l in enumerate(lines)))
    good = []
    for k in range(0, len(chunks), 60): good += [c for c, bad in zip(chunks[k:k + 60], failing([drop([c]) for c in chunks[k:k + 60]])) if bad]
    # As many of the good ones together as still fail
    while good:
        tries = [good, good[:len(good) // 2], good[len(good) // 2:], good[:1]]
        r = failing([drop(t) for t in tries])
        if any(r): text = drop(tries[r.index(True)]); break
        good = good[1:]
    print(f'{size}: {len(can)} operations, {len(good)} of {len(chunks)} parts', flush=True)
    with open(target, 'w') as o: o.write(text + '\n')
    if not good: size //= 2
