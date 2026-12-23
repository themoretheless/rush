#!/usr/bin/env python3
"""checked.py RUSH.dbg [-j N] [--part K/N] [--lang COUNT] [FILE.rush...]   programs through the checked build of the compiler

Every program goes through build/rush and through the build with bounds checks and sanitizers, with and without -m, and runs. Told are: a report
of a sanitizer, an index out of range, a status or an output that differs between the builds, and one that differs between the modes. Without
files: tests/core, tests/lower/run, tests/consts and COUNT of tests/lang (300), spread evenly. A line for each finding, a summary at the end."""
import os, re, shutil, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); os.chdir(here)
args = sys.argv[1:]; dbg = args.pop(0); jobs = 2; count = 300; part = (1, 1); files = []
while args:
    a = args.pop(0)
    if a == '-j': jobs = int(args.pop(0))
    elif a == '--lang': count = int(args.pop(0))
    elif a == '--part': part = tuple(map(int, args.pop(0).split('/')))
    else: files.append(a)
def under(d): return sorted(os.path.join(p, f) for p, _, fs in os.walk(d) for f in fs if f.endswith('.rush'))
if not files:
    lang = [f for f in under('tests/lang') if '//! mode' not in open(f, encoding='utf-8', errors='replace').read()]
    files = [f for f in under('tests/core') + under('tests/lower/run') + [f for f in under('tests/consts') if '/data/' not in f] if '// waits:' not in open(f).readline()]
    files += [lang[i * len(lang) // count] for i in range(min(count, len(lang)))]
files = files[part[0] - 1::part[1]]
# `out` of the tests of the lowering prints here like any other function, so that these programs run as machine code too
std = tempfile.mkdtemp(prefix='checked'); shutil.copytree('std', std + '/std')
os.makedirs(std + '/std/lab'); open(std + '/std/lab/out.rush', 'w').write('@prelude pub fn out<T: Show>(x: T) { print(x) }\n@prelude pub fn outf(x: f64) { print(x) }\n')
env = dict(os.environ, RUSH_MEMORY_MB='1024', ASAN_OPTIONS='detect_leaks=0:abort_on_error=0:halt_on_error=1:handle_segv=1', UBSAN_OPTIONS='print_stacktrace=1:halt_on_error=1')
BAD = re.compile(r'AddressSanitizer|runtime error:|index out of range \(|UndefinedBehavior')
def run(prog, mode, f, limit):
    try: r = subprocess.run([prog, 'run', *mode, '--std', std + '/std', f], stdin=subprocess.DEVNULL, capture_output=True, timeout=limit, env=env, cwd=here)
    except subprocess.TimeoutExpired: return None, b'', ''
    return r.returncode, r.stdout, r.stderr.decode('utf-8', 'replace')
def first(e):
    L = e.split('\n'); k = next((i for i, l in enumerate(L) if BAD.search(l)), 0)
    at = [l.strip() for l in L[k:k + 14] if re.search(r'#\d+ .* in f_', l)]
    return (L[k].strip()[:170] + ' ' + ' < '.join(re.sub(r'.* in (f_\S+) (?:.*/)?', r'\1 ', x) for x in at[:3])).strip()
def one(f):
    said = []; outs = {}
    uses = 'lab' in f or f.startswith(('tests/lower', 'tests/consts'))
    for mode in ([], ['-m']):
        m = 'with -m' if mode else 'without'
        a = run('build/rush', mode, f, 60); b = run(dbg, mode, f, 200)
        if BAD.search(b[2]): said.append(f'{f} {m}: {first(b[2])}'); continue
        if b[0] is None: said.append(f'{f} {m}: the checked build takes more than 200 seconds'); continue
        if a[0] is None: said.append(f'{f} {m}: the program takes more than 60 seconds'); continue
        if a[0] != b[0]: said.append(f'{f} {m}: status {a[0]}, checked {b[0]}: {(b[2] or a[2]).strip()[:160]!r}'); continue
        if a[1] != b[1]: said.append(f'{f} {m}: the builds print different things')
        outs[m] = a
    if len(outs) == 2:
        x, y = outs['without'], outs['with -m']
        if x[0] != y[0]: said.append(f'{f}: status {x[0]} without -m, {y[0]} with it: {(y[2] if y[0] else x[2]).strip()[:200]!r}')
        elif x[1] != y[1]: said.append(f'{f}: -m prints something else')
    return said
began = time.time(); bad = 0
with ThreadPoolExecutor(jobs) as pool:
    for n, said in enumerate(pool.map(one, files), 1):
        for s in said: print(s, flush=True)
        bad += bool(said)
        if n % 50 == 0: print(f'... {n} of {len(files)}, {int(time.time() - began)} s', file=sys.stderr, flush=True)
shutil.rmtree(std)
print(f'checked: {len(files) - bad} passed, {bad} failed, {int(time.time() - began)} s')
sys.exit(1 if bad else 0)
