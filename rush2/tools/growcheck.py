#!/usr/bin/env python3
"""growcheck.py FILE.r...   places where a table may grow while its old buffer is in use.

The seed compiler takes the address of `x.d` before it computes an index or the value to store. When a call in between makes the table grow, a
read gives 0 and a write is lost, without a word. Found are, for a buffer P = root.field.field and a call that may replace P:
  read    P[ .. call .. ]              write   P[i] = .. call ..      P[i] += .. call ..
  given   f(P, .. call ..)             kept    let b = P, a call, then b[i]
A comment `// growcheck: why` just above says that the old buffer is meant. For every function the buffers of its parameters that it may replace are computed first, through all calls. Ends with 1 when there is a place."""
import sys, collections
import importlib.util, os
spec = importlib.util.spec_from_file_location('sub2c', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'sub2c.py'))
sub2c = importlib.util.module_from_spec(spec); spec.loader.exec_module(sub2c)

files = sys.argv[1:]
toks = sub2c.lex(files)
N = len(toks)
match = [0] * N
stack = []
for i, t in enumerate(toks):
    if t.k == 'op' and t.v in '([{': stack.append(i)
    elif t.k == 'op' and t.v in ')]}' and stack: j = stack.pop(); match[i] = j; match[j] = i
def op(i, v): return i < N and toks[i].k == 'op' and toks[i].v == v

# Fields that are buffers, functions with their parameters and bodies
buffers = set(); funs = {}
i = 0; depth = 0
while i < N:
    t = toks[i]
    if t.k == 'id' and t.v == 'struct' and op(i + 2, '{'):
        j = i + 3
        while j < match[i + 2]:
            if toks[j].k == 'id' and op(j + 1, ':'):
                if toks[j + 2].v.endswith('_buf'): buffers.add(toks[j].v)
                j += 3
            else: j += 1
        i = match[i + 2] + 1; continue
    if t.k == 'id' and t.v == 'fn' and op(i + 2, '('):
        a, b = i + 2, match[i + 2]
        ps = []; j = a + 1
        while j < b:
            if toks[j].v == 'mut': j += 1
            ps.append(toks[j].v)
            while j < b and not op(j, ','): j += 1
            j += 1
        k = b + 1
        while not op(k, '{'): k += 1
        funs[toks[i + 1].v] = (ps, k, match[k], toks[i + 1])
        i = match[k] + 1; continue
    i += 1

def path_at(i):
    """root.a.b beginning at token i: the names, and the token behind"""
    if toks[i].k != 'id': return None, i
    names = [toks[i].v]; j = i + 1
    while op(j, '.') and toks[j + 1].k == 'id' and not op(j + 2, '('): names.append(toks[j + 1].v); j += 2
    return names, j
def args_of(i):
    """Ranges of the arguments of the call whose ( is token i"""
    out = []; j = i + 1; s = j; e = match[i]
    while j < e:
        if toks[j].k == 'op' and toks[j].v in '([{': j = match[j] + 1; continue
        if op(j, ','): out.append((s, j)); s = j + 1
        j += 1
    if s < e: out.append((s, e))
    return out
KEYS = {'if', 'while', 'for', 'return', 'else', 'let', 'mut', 'in', 'fn', 'struct', 'break', 'continue'}

# grown[f]: pairs (parameter, path of the buffer below it, '*' behind = everything below)
grown = {f: set() for f in funs}
calls = {f: [] for f in funs}
users = collections.defaultdict(set)
for f, (ps, a, b, _) in funs.items():
    for j in range(a, b):
        if toks[j].k != 'id' or op(j - 1, '.'): continue
        names, e = path_at(j)
        if op(j + 1, '(') and toks[j].v in funs:
            al = []
            for s, x in args_of(j + 1):
                p, z = path_at(s); al.append(p if z == x else None)
            calls[f].append((toks[j].v, al)); users[toks[j].v].add(f)
        elif len(names) > 1 and op(e, '=') and names[0] in ps:
            grown[f].add((ps.index(names[0]), tuple(names[1:]) + (() if names[-1] in buffers else ('*',))))
work = collections.deque(funs); queued = set(funs)
while work:
    f = work.popleft(); queued.discard(f); ps = funs[f][0]; where = {p: k for k, p in enumerate(ps)}; mine = grown[f]; before = len(mine)
    for g, al in calls[f]:
        for i, p in list(grown[g]):
            if i < len(al) and al[i] and al[i][0] in where and len(al[i]) + len(p) < 9: mine.add((where[al[i][0]], tuple(al[i][1:]) + p))
    if len(mine) > before:
        for u in users[f]:
            if u not in queued: queued.add(u); work.append(u)

# token of a call -> function, paths of its arguments
at_call = {}
for f, (ps, a, b, _) in funs.items():
    for j in range(a, b):
        if toks[j].k == 'id' and op(j + 1, '(') and toks[j].v in funs and grown[toks[j].v] and not op(j - 1, '.'):
            al = []
            for x, y in args_of(j + 1):
                p, z = path_at(x); al.append(tuple(p) if p and z == y else None)
            at_call[j] = (toks[j].v, al)
def replaces(j, path):
    g, al = at_call[j]
    for i, a in enumerate(al):
        if a and path[:len(a)] == a:
            rest = path[len(a):]
            if (i, rest) in grown[g]: return True
            for n in range(len(rest)):
                if (i, rest[:n] + ('*',)) in grown[g]: return True
    return False
def hits(path, s, e):
    """A call between the tokens s and e that may replace the buffer path"""
    for j in range(s, e):
        if j in at_call and replaces(j, path): return toks[j].v
    return None
def statement_end(i, e):
    """The end of the expression that begins at i"""
    j = i
    while j < e:
        if toks[j].k == 'op' and toks[j].v in '([{': j = match[j] + 1; continue
        if op(j, ';') or op(j, '}'): return j
        if j > i and toks[j].nl and not (toks[j - 1].k == 'op' and toks[j - 1].v not in ')]}') and toks[j].v != 'else': return j
        j += 1
    return e

found = []
lines = {f: open(f).read().split('\n') for f in files}
def tell(kind, i, path, g):
    # A comment with the name of this tool in one of the four lines above says that the old buffer is meant
    if any('growcheck:' in x for x in lines[toks[i].f][max(0, toks[i].l - 5):toks[i].l]): return
    found.append((toks[i].f, toks[i].l, kind, '.'.join(path), g))
for f, (ps, a, b, _) in funs.items():
    for j in range(a, b):
        if toks[j].k != 'id' or op(j - 1, '.') or toks[j].v in KEYS: continue
        names, e = path_at(j)
        path = tuple(names)
        if len(names) > 1 and op(e, '['):
            g = hits(path, e + 1, match[e])
            if g: tell('read', j, path, g)
            q = match[e] + 1
            if toks[q].k == 'op' and toks[q].v in ('=', '+=', '-=', '*=', '/=', '%=', '&=', '^=', '<<=', '>>='):
                g = hits(path, q + 1, statement_end(q + 1, b))
                if g: tell('write', j, path, g)
        if op(j + 1, '(') and toks[j].v in funs:
            al = args_of(j + 1)
            for n, (s, x) in enumerate(al):
                p, z = path_at(s)
                if z == x and p and len(p) > 1 and p[-1] in buffers:
                    for s2, x2 in al[n + 1:]:
                        g = hits(tuple(p), s2, x2)
                        if g: tell('given', j, tuple(p), g)
        if toks[j - 1].v in ('let', 'mut') and op(j + 1, '='):
            p, z = path_at(j + 2)
            if p and len(p) > 1 and p[-1] in buffers and not op(z, '[') and (toks[z].nl or op(z, ';') or op(z, '}')):
                # Between the first call that replaces it and the end of the block it is used
                level = 0; end = z
                while end < b:
                    if toks[end].k == 'op' and toks[end].v == '{': end = match[end] + 1; continue
                    if op(end, '}'): break
                    end += 1
                k = z
                while k < end:
                    if toks[k].k == 'id' and op(k + 1, '(') and toks[k].v in funs:
                        if hits(tuple(p), k, k + 1):
                            for u in range(k, end):
                                if toks[u].k == 'id' and toks[u].v == toks[j].v and op(u + 1, '[') and not op(u - 1, '.'):
                                    tell('kept', u, tuple(p), toks[k].v); break
                            break
                    k += 1
for x in sorted(set(found)): print('%s:%d: %s %s, replaced by %s' % x)
kinds = collections.Counter(x[2] for x in set(found))
print('growcheck:', ', '.join(f'{v} {k}' for k, v in kinds.items()) or 'nothing', f'in {len(funs)} functions')
sys.exit(1 if found else 0)
