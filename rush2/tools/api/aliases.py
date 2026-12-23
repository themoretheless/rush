# Tests spec/api/aliases.txt against the declarations.
import os, re, sys, io, contextlib, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check
with contextlib.redirect_stdout(io.StringIO()): check.main()
W = check.W
own = collections.defaultdict(dict)
for (m, n), f in W.fns.items():
    if m: own[m][n] = f.node
for o, fs in W.methods.items():
    for f in fs: own[o][f.node.name] = f.node
CLASS = {'Num': 'int', 'Int': 'int', 'Float': 'f64', '[u8]': '[]'}
for n, (m, t) in W.types.items():
    for f in getattr(t, 'fields', []): own[n].setdefault(f.name, f)
TWICE = {('fs', 'write'), ('fs', 'append')}
bad = n = 0
seen = {}
for i, l in enumerate(open(f'{check.API}/aliases.txt'), 1):
    l = l.strip()
    if not l or l.startswith('#'): continue
    k, _, rest = l.partition(':'); n += 1 if '.' not in k else 0
    if '.' not in k:                                     # a type
        if k not in W.types: bad += 1; print(f'{i}: type {k} is not declared')
        for a in rest.split():
            if a in W.types: bad += 1; print(f'{i}: {k}: {a} is a type of its own')
        continue
    p = re.fullmatch(r'(.*)\((\w+)\)', k)
    if p:                                                # a parameter
        o, _, name = p[1].rpartition('.'); f = own.get(o, {}).get(name); ps = [x.name for x in f.params] if f else []
        n += len(rest.split())
        if p[2] not in ps or set(ps) & set(rest.split()): bad += 1; print(f'{i}: {k}: no such parameter, or the other name is one too')
        continue
    o, _, name = k.rpartition('.'); real = CLASS.get(o, o)
    if name not in own.get(real, {}): bad += 1; print(f'{i}: {k} is not declared'); continue
    for a in rest.split():
        n += 1
        if a in own[real]: bad += 1; print(f'{i}: {k}: {a} is a function of its own')
        if (real, a) in seen and (o, a) not in TWICE: bad += 1; print(f'{i}: {k}: {a} also stands at {seen[real, a]}')
        seen[real, a] = k
total = sum(len(v) for v in own.values())
print(f'{n} other names for {len(set(seen.values()))} of {total} functions, {bad} problems')
sys.exit(bad > 0)
