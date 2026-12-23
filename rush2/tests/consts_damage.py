#!/usr/bin/env python3
# consts_damage.py COMPILER N SEED LIB... -- FILES   compiles damaged versions of the programs in FILES. The compiler may refuse them,
# but it must end by itself with status 0 or 1 in time
import random, subprocess, sys, re, os, tempfile
from concurrent.futures import ThreadPoolExecutor

cc, n, seed = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
cut = sys.argv.index("--")
lib, files = sys.argv[4:cut], sys.argv[cut + 1:]
R = random.Random(seed)
texts = [open(f, encoding="utf-8").read() for f in files]
words = [re.findall(r'\w+|"[^"\n]*"|[^\w\s]|\s+', t) for t in texts]
pool = [w for ws in words for w in ws if not w.isspace()]
BIG = ["0", "-1", "9223372036854775807", "-9223372036854775808", "255", "65536", "1000000000000"]

def damaged():
    w = list(R.choice(words))
    for _ in range(R.choice([1, 1, 1, 2, 3])):
        i = R.randrange(len(w))
        k = R.randrange(5)
        if k == 0: del w[i]
        elif k == 1: w[i] = R.choice(pool)
        elif k == 2: w.insert(i, R.choice(pool))
        elif k == 3:
            nums = [j for j, x in enumerate(w) if x.isdigit()]
            if nums: w[R.choice(nums)] = R.choice(BIG)
        else:
            j = R.randrange(len(w))
            w[i], w[j] = w[j], w[i]
        if not w: w = ["fn"]
    return "".join(w)

tmp = tempfile.mkdtemp(dir=os.environ.get("TMPDIR"))
def one(job):
    i, text = job
    p = f"{tmp}/d{i}.rush"
    open(p, "w", encoding="utf-8").write(text)
    try:
        r = subprocess.run([cc, *lib, p], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    except subprocess.TimeoutExpired: return "late", p
    if r.returncode in (0, 1): os.remove(p); return ("taken" if r.returncode == 0 else "refused"), p
    line = next((l for l in r.stdout.decode("utf-8", "replace").splitlines() if "E0900" in l or "ERROR" in l or "runtime error" in l), "")
    return f"status {r.returncode} {line[:150]}", p
count = {}
with ThreadPoolExecutor(2) as pool2:
    for what, p in pool2.map(one, [(i, damaged()) for i in range(n)]):
        if what not in count: count[what] = [0, p]
        count[what][0] += 1
bad = 0
for what, (k, p) in sorted(count.items()):
    ok = what in ("taken", "refused")
    print(f"{k:5} {what}" + ("" if ok else f"   {p}"))
    if not ok: bad += k
sys.exit(1 if bad else 0)
