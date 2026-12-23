#!/usr/bin/env python3
"""Damaged programs about sums and tensors: the compiler may refuse them or run them, but must not end with a mistake of its own, crash or hang.
usage: damage.py COUNT [SEED] [RUSH]   Prints each kind of failure once. Exit code 1 when there is any."""
import glob, os, random, re, subprocess, sys
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
count, seed = int(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 1
rush = sys.argv[3] if len(sys.argv) > 3 else os.path.join(ROOT, 'build/rush')
texts = [open(p).read() for p in sorted(glob.glob(os.path.join(ROOT, 'tests/lanes/run/*.rush'))) if os.path.getsize(p) < 4000]
path = os.path.join(ROOT, 'build/damage.rush'); seen = {}; bad = 0
env = dict(os.environ, RUSH_MEMORY_MB='256')
for s in range(seed, seed + count):
    r = random.Random(s); t = r.choice(texts); w = re.findall(r'\w+|[^\w\s]|\s+', t)
    for _ in range(r.choice([1, 1, 2, 3])):
        i = r.randrange(len(w)); k = r.randrange(5)
        if k == 0: del w[i]
        elif k == 1: w.insert(i, r.choice(w))
        elif k == 2: w[i] = r.choice(w)
        elif k == 3: j = r.randrange(len(w)); w[i], w[j] = w[j], w[i]
        else: w[i] = r.choice(['0', '-1', '9223372036854775807', 'softmax', 'logsumexp', 'argmax', 'f32', 'u8', '[', ']', 'mut', '..', '1.5', 'true'])
    open(path, 'w').write(''.join(w))
    try: p = subprocess.run([rush, path], stdin=subprocess.DEVNULL, capture_output=True, timeout=20, env=env); st, err = p.returncode, p.stderr.decode(errors='replace')
    except subprocess.TimeoutExpired: st, err = 'hangs', ''
    m = re.search(r'E0900\]: ([^\n]*)|(a mistake of the compiler)[^\n]*?(: [^:]*)$|memory fault', err, re.M)
    if st == 'hangs' or m or (isinstance(st, int) and (st < 0 or st == 70)):
        what = m.group(0) if m else f'status {st}'; what = re.sub(r'%\d+|\$\d+', '%', what); bad += 1
        if what not in seen: seen[what] = s; open(os.path.join(ROOT, f'build/damage{s}.rush'), 'w').write(''.join(w)); print(f'{s}: {what[:150]}')
print(f'damage: {count} programs, {bad} with a mistake of the compiler, {len(seen)} kinds')
sys.exit(1 if bad else 0)
