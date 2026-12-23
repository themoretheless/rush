# Layers and stages of the map: a module may mention only types of lower layers or of modules listed before it in its own layer;
# something of stage 1 may not need a type of stage 2 or 3. Also prints the stage that each program needs.
import re, os, sys, collections
here = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, here)
import check
from check import W, API, PROG
mods, order = {}, []
decl = collections.defaultdict(list)      # name -> (module, stage)
lines = []
for f in sorted(os.listdir(API)):
    if not f.endswith('.rush'): continue
    mod, layer, stage = None, 0, 1
    for i, l in enumerate(open(f'{API}/{f}').read().split('\n'), 1):
        m = re.match(r'// module (\w+)( additions)?: layer (\d)(.*)', l)
        if m:
            mod = m.group(1); layer = int(m.group(3)); stage = 3 if '[3]' in m.group(4) else 2 if '[2]' in m.group(4) else 1
            if mod not in mods: mods[mod] = layer; order.append(mod)
            block = stage; continue
        if not l.strip() or mod is None: continue
        code, _, com = l.partition('//')
        s = 3 if '[3]' in com else 2 if '[2]' in com else stage
        if re.match(r'impl', code): block = s
        if code.startswith('    '): s = max(s, block)
        elif not code.startswith('impl'): block = stage if not code.rstrip().endswith('{') else s
        m = re.match(r'\s*(struct|enum|trait|type)\s+(\w+)', code)
        if m: decl[m.group(2)].append((mod, s))
        lines.append((f, i, mod, layer, s, code))
where = {k: v[0] for k, v in decl.items()}; where['Tensor'] = ('tensor', 1); where['Rng'] = ('rand', 1)
bad = 0
for f, i, mod, layer, s, code in lines:
    if re.match(r'\s*enum', code): code = ' '.join(re.findall(r'\(([^()]*)\)', code))        # names of variants are no types
    for t in set(re.findall(r'\b([A-Z]\w+)\b', re.sub(r'"[^"]*"|\'[^\']*\'', '', code))):
        if t not in where: continue
        m2, s2 = where[t]
        if m2 == mod: pass
        elif mods[m2] > layer or mods[m2] == layer and order.index(m2) > order.index(mod):
            bad += 1; print(f'{f}:{i}: {mod} (layer {layer}) uses {t} of {m2} (layer {mods[m2]})')
        if s2 > s: bad += 1; print(f'{f}:{i}: stage {s} uses {t} of stage {s2}')
print('modules by layer:')
for k in range(6): print(f'  {k}:', ' '.join(m for m in order if mods[m] == k))
n = collections.Counter(s for *_, s, code in lines if re.match(r'\s*(fn|struct|enum|trait|type)', code))
print('declared lines by stage:', dict(n), '|', bad, 'violations')
# stage of every function
st = {}
owner = None
for f, i, mod, layer, s, code in lines:
    m = re.match(r'impl(<[^>]*>)?\s+(?:\w+(?:<\w+>)? for )?(?:([\w]+)|\[)', code)
    if m: owner = m.group(2)
    if not code.startswith('    ') and not code.startswith('impl') and not code.startswith('}'): owner = None
    for g in re.finditer(r'\bfn (\w+)', re.sub(r'fn\(', 'FN(', code)):
        st[(owner or mod) + '.' + g.group(1)] = s
print('functions by stage:', dict(collections.Counter(st.values())), 'of', len(st))
if __name__ == '__main__':
    import io, contextlib
    b = io.StringIO()
    with contextlib.redirect_stdout(b): per = check.main()
    for p, c in per.items():
        later = sorted(k for k in c if st.get(k, 1) > 1 or k in where and where[k][1] > 1)
        print(f'{p:16} {sum(1 for k in c if k):3} library names;', 'stage 1' if not later else f'stage 2 because of: {" ".join(later)}')
    sys.exit(bad > 0)
