# Checks tests/programs against the declarations in spec/api: every name, named argument, missing argument, `mut` mark and type.
# A small inference engine; what it cannot type it counts as "unknown" and does not report as checked.
import sys, os, re, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import rp
from rp import N, SyntaxErr
here = os.path.dirname(os.path.abspath(__file__)); root = os.environ.get('RUSH_API_ROOT') or os.path.dirname(os.path.dirname(here))
API, PROG = f'{root}/spec/api', f'{root}/tests/programs'
NUM = {'int', 'u64', 'u32', 'u16', 'u8', 'i32', 'i16', 'i8', 'f64', 'f32', 'f16', 'bf16'}
FL = {'f64', 'f32', 'f16', 'bf16'}
PRIM = NUM | {'bool', 'char', 'str', 'never'}
problems, stats, used = [], collections.Counter(), collections.Counter()
OWN = 'RUSH_API_ROOT' not in os.environ      # the programs of the repository use the declared names only
ANY = ('any',)
class V:
    n = 0
    def __init__(s): V.n += 1; s.id = V.n; s.b = None
def var(): return ('v', V())
def rs(t):
    while t[0] == 'v' and t[1].b is not None: t = t[1].b
    if t[0] == 'n' and t[1] in ('Total', 'Mean') and t[2]:       # types that the compiler computes from another one (0-core.rush)
        a = rs(t[2][0])
        if a[0] == 'lit': a = INT if a[1] == 'int' else F64
        if a[0] == 'n' and a[1] not in ('Total', 'Mean'):
            if a[1] in ('f16', 'bf16'): return F32
            if a[1] in NUM and a[1] not in FL: return F64 if t[1] == 'Mean' else a if a[1] == 'u64' else INT
        if a[0] != 'v': return a
    return t
def show(t):
    t = rs(t); k = t[0]
    if k == 'n': return t[1] + (('<' + ', '.join(show(a) for a in t[2]) + '>') if t[2] else '')
    if k == 'opt': return show(t[1]) + '?'
    if k == 'res': return show(t[1]) + ' ! ' + show(err_of(t))
    if k == 'run': return '[' + show(t[1]) + ']'
    if k == 'tup': return '(' + ', '.join(map(show, t[1])) + ')'
    if k == 'fn': return 'fn(' + ', '.join(map(show, t[1])) + ') -> ' + show(t[2])
    if k == 'dims': return '[' + ', '.join(map(str, t[1])) + ']'
    if k == 'lit': return 'constant ' + t[1]
    return k
def nm(x, *a): return ('n', x, list(a))
def err_of(t): return t[2] if t[0] == 'res' and len(t) > 2 else nm('Error')       # T ! E: ('res', T, E)
INT, F64, F32, BOOL, STR, STRING, UNIT, NEVER = nm('int'), nm('f64'), nm('f32'), nm('bool'), nm('str'), nm('String'), ('unit',), nm('never')

class Fn:
    def __init__(s, mod, owner, node, gens, consts=()): s.mod, s.owner, s.node, s.gens = mod, owner, node, gens
    @property
    def id(s): return (s.owner + '.' if s.owner else (s.mod + '.' if s.mod else '')) + s.node.name
class World: pass
W = World()
W.types, W.fns, W.methods, W.variants, W.consts, W.aliases, W.layer, W.order, W.tconsts, W.traits = {}, {}, collections.defaultdict(list), collections.defaultdict(list), {}, {}, {}, [], set(), {}

# Other names, aliases.txt: `Owner.name: a b`, `Owner.name(parameter): a b`, `Type: a b`
W.other, W.param, W.other_type = {}, {}, {}
def others():
    if not os.path.exists(f'{API}/aliases.txt'): return
    for l in open(f'{API}/aliases.txt'):
        m = re.match(r'(?:([^#:(]+)\.)?(\w+)(?:\((\w+)\))?: (.*)', l)
        if not m or l.startswith('#'): continue
        for a in m[4].split():
            if m[3]: W.param[m[1], m[2], m[3], a] = m[3]
            elif m[1]: W.other.setdefault((m[1], a), []).append(m[2])
            else: W.other_type[a] = m[2]
def other(s, owners, name, line):
    for o in owners:
        for real in W.other.get((o, name), []):
            if OWN: s.bad(line, f'{o}.{name} is another name of {real}')
            stats['other names'] += 1; return real
    return None
def spelled(v, t):       # "get" where an enum is wanted: the name of the variant (1.3)
    t = rs(t)
    return v.k == 'str' and t[0] == 'n' and t[1] in W.types and W.types[t[1]][1].k == 'enum' and any(v.v.lower() == x.lower() for x, _ in W.types[t[1]][1].variants)

def tyname(t):
    if t.k == 'ty': return t.name
    if t.k == 'run': return '[]'
    if t.k == 'opt': return 'Option'
    if t.k == 'res': return 'Result'
    return t.k
def load(path, prog=False):
    src = open(path).read(); mod = None if prog else '?'
    rp.LIB = not prog
    chunks = [(None, 0, src)] if prog else []
    if not prog:
        cur, start, buf = '', 0, []
        for i, l in enumerate(src.split('\n')):
            m = re.match(r'// module (\w+)( additions)?: layer (\d)', l)
            if m: chunks.append((cur, start, '\n'.join(buf))); cur, start, buf = m.group(1) if not m.group(2) else 'core', i, []; W.layer.setdefault(cur, int(m.group(3))); W.order.append(cur)
            buf.append(l)
        chunks.append((cur, start, '\n'.join(buf)))
    out = []
    for mod, off, text in chunks:
        ev = []
        try: items, stmts = rp.Parser(text, ev, off + 1).file()
        except SyntaxErr as e: problems.append(f'{os.path.basename(path)}: SYNTAX {e}'); continue
        except Exception as e: problems.append(f'{os.path.basename(path)}: parser failed in module {mod}: {e!r}'); continue
        if prog:
            for l, k, x in ev:
                if k in ('G-jump', 'G-assign', 'G-fquote', 'G-neg', 'G-hat', 'H-brace'): continue      # allowed since draft C
                problems.append(f'{os.path.basename(path)}:{l}: {k} {x}')
        declare(mod, items, prog, path); out += items
    return out
def declare(mod, items, prog, path):
    where = os.path.basename(path)
    for it in items:
        if it.k in ('struct', 'enum'):
            if it.name in W.types and not prog: problems.append(f'{where}: type {it.name} is declared twice ({W.types[it.name][0]} and {mod})')
            W.types[it.name] = (mod, it)
            if it.k == 'enum':
                for v, fs in it.variants: W.variants[v].append((it.name, fs, prog))
            else:
                seen, dflt = set(), False
                for f in it.fields:
                    if f.name in seen: problems.append(f'{where}: field {it.name}.{f.name} twice')
                    seen.add(f.name)
        elif it.k == 'alias': W.aliases[it.name] = it; W.types[it.name] = (mod, it)
        elif it.k in ('const', 'static'): W.consts[it.name] = (mod, it)
        elif it.k == 'fn':
            key = (mod, it.name)
            if key in W.fns: problems.append(f'{where}: function {mod}.{it.name} twice')
            W.fns[key] = Fn(mod, None, it, it.gens); order(where, it)
        elif it.k == 'trait':
            W.types[it.name] = (mod, it); W.traits[it.name] = it
            for f in it.fns: W.methods[it.name].append(Fn(mod, it.name, f, it.gens + f.gens))
        elif it.k == 'impl':
            owner = tyname(it.type)
            if dict(it.gens).get(owner):                               # impl<T: Int> T: every type of the class
                for ty in {'Num': sorted(NUM), 'Int': sorted(NUM - FL), 'Float': sorted(FL)}[dict(it.gens)[owner][0].name]:
                    for f in it.fns:
                        g = Fn(mod, ty, f, f.gens); g.selft = N('ty', it.line, name=ty, args=[]); g.trait = None; g.cls = owner; W.methods[ty].append(g)
                continue
            if owner in W.aliases and W.aliases[owner].type.k == 'ty': pass
            for f in it.fns:
                if it.trait is None:
                    st = W.types.get(owner)
                    if st and st[1].k == 'struct' and any(x.name == f.name for x in st[1].fields): problems.append(f'{where}: {owner}.{f.name} is a field and a method')
                    for o in W.methods[owner]:
                        if o.node.name == f.name and show0(o.selft) == show0(it.type): problems.append(f'{where}: method {owner}.{f.name} twice')
                g = Fn(mod, owner, f, it.gens + f.gens); g.selft = it.type; g.trait = tyname(it.trait) if it.trait else None
                W.methods[owner].append(g); order(where, f)
def show0(t):
    if t.k == 'ty': return t.name + ''.join('<' + (show0(a) if isinstance(a, N) else str(a)) + '>' for a in t.args)
    return t.k + (show0(t.a) if hasattr(t, 'a') and isinstance(t.a, N) else '')
def order(where, f):
    d = False
    for p in f.params:
        if p.name == 'self': continue
        if p.default is not None: d = True
        elif d and p.type.k != 'fnt': problems.append(f'{where}: {f.name}: {p.name} has no default but stands after one that has')
    names = [p.name for p in f.params]
    if len(set(names)) != len(names): problems.append(f'{where}: {f.name}: parameter twice')

def conv(t, env, selft=None):
    if t is None: return UNIT
    k = t.k
    if k == 'ty':
        if t.name == 'Self': return selft or ANY
        if '.' in t.name and t.name.rpartition('.')[2] in W.types: t = N('ty', t.line, name=t.name.rpartition('.')[2], args=t.args)      # llm.Event
        if t.name in env: return env[t.name]
        if t.name == 'Shape' and t.args: return ('run', INT)
        if t.name == 'Tensor':
            e = conv(t.args[0], env, selft); d = t.args[1] if len(t.args) > 1 else None
            if isinstance(d, list): return ('n', 'Tensor', [e, ('dims', d)])
            if d is not None and d.k == 'ty' and d.name in env: return ('n', 'Tensor', [e, env[d.name]])
            return ('n', 'Tensor', [e, var()])
        if t.name in W.other_type and t.name not in W.types: t = N('ty', t.line, name=W.other_type[t.name], args=t.args)
        if t.name in W.aliases:
            a = W.aliases[t.name]; e2 = dict(zip([g for g, _ in a.gens], [conv(x, env, selft) for x in t.args]))
            for g, _ in a.gens: e2.setdefault(g, var())
            return conv(a.type, e2, selft)
        if t.name not in W.types and t.name not in PRIM and t.name not in BUILTIN and t.name[:1].isupper(): problems.append(f'line {t.line}: type {t.name} is declared nowhere')
        return ('n', t.name, [conv(a, env, selft) for a in t.args if isinstance(a, N)])
    if k == 'opt': return ('opt', conv(t.a, env, selft))
    if k == 'res': return ('res', conv(t.a, env, selft), conv(t.e, env, selft)) if getattr(t, 'e', None) is not None else ('res', conv(t.a, env, selft))
    if k == 'unit': return UNIT
    if k == 'run': return ('run', conv(t.a, env, selft))
    if k == 'tupt': return ('tup', [conv(a, env, selft) for a in t.items])
    if k == 'mutt': return conv(t.a, env, selft)
    if k == 'dynt': return conv(t.a, env, selft)
    if k == 'fnt': return ('fn', [conv(a, env, selft) for a in t.params], conv(t.ret, env, selft))
    return ANY
BUILTIN = {'Total', 'Mean', 'List', 'Map', 'Set', 'Pool', 'Handle', 'String', 'Json', 'Range', 'Chain', 'Tensor', 'Secret', 'Option', 'Result', 'Iter', 'Num', 'Speaker', 'Duration', 'Rng', 'SortedMap', 'SortedSet', 'Deque', 'MinHeap', 'MaxHeap', 'simd'}

def fits(a, w):       # is a value of type a accepted where w is wanted?
    a, w = rs(a), rs(w)
    if a[0] == 'v' and w[0] == 'v' and a[1] is w[1]: return True
    if w[0] == 'v': w[1].b = nm('int') if a == ('lit', 'int') and False else a; return True
    if a[0] == 'v': a[1].b = w; return True
    if a[0] == 'any' or w[0] == 'any' or a == NEVER: return True
    if w[0] == 'opt': return a[0] == 'none' or fits(a[1], w[1]) if a[0] == 'opt' else (a[0] == 'none' or fits(a, w[1]))
    if w[0] == 'res': return fits(a[1], w[1]) if a[0] == 'res' else fits(a, w[1])
    if a[0] == 'none': return False
    if w[0] == 'unit': return True
    if w[0] == 'fn' and not w[1] and a[0] == 'lit' and a[1] in ('str', 'fstr') and rs(w[2]) == nm('Template'): return True      # computed when it is asked for (2.6)
    if w[0] == 'lit': return a == w or a[0] == 'lit' and {a[1], w[1]} <= {'int', 'float'} or a[0] == 'lit' and {a[1], w[1]} <= {'str', 'fstr'}
    if w[0] == 'n':
        wn = w[1]
        if a[0] == 'lit':
            if a[1] == 'int': return wn in NUM
            if a[1] == 'float': return wn in FL
            if a[1] == 'char': return wn in ('char', 'u8', 'str', 'String')
            if a[1] in ('str', 'fstr'): return wn in ('str', 'String', 'Template') or (wn == 'List' and False)
        if wn in NUM and a[0] == 'n' and a[1] in NUM:
            if wn in FL: return True
            return a[1] not in FL
        if wn in ('str', 'String') and a[0] == 'n' and a[1] in ('str', 'String', 'char'): return True
        if wn == 'str' and a == nm('Entry') and not OWN: stats['Entry as its path'] += 1; return True       # 9.3
        if wn == 'List':
            if a[0] == 'run': return same(a[1], w[2][0])
            if a[0] == 'n' and a[1] in ('Chain', 'List'): return same(a[2][0], w[2][0])
            if a[0] == 'n' and a[1] in ('str', 'String') or a[0] == 'lit' and a[1] in ('str', 'fstr'): return same(nm('u8'), w[2][0])
            return False
        if a[0] == 'n' and a[1] == wn:
            for x, y in zip(a[2], w[2]):
                if not same(x, y): return False
            return True
        if wn in W.traits and a[0] == 'n': return any(getattr(m, 'trait', None) == wn for m in W.methods.get(a[1], []))
        return False
    if w[0] == 'run':
        if a[0] == 'run': return same(a[1], w[1])
        if a[0] == 'n' and a[1] in ('List', 'Chain'): return same(a[2][0], w[1])
        if a[0] == 'n' and a[1] in ('str', 'String') or a[0] == 'lit' and a[1] in ('str', 'fstr'): return same(nm('u8'), w[1])
        if a[0] == 'n' and a[1] == 'Tensor': return False
        return False
    if w[0] == 'tup': return a[0] == 'tup' and len(a[1]) == len(w[1]) and all(fits(x, y) for x, y in zip(a[1], w[1]))
    if w[0] == 'fn': return a[0] == 'fn' and len(a[1]) == len(w[1])
    if w[0] == 'dims': return a[0] == 'dims' and len(a[1]) == len(w[1]) and all(x == y or '_' in (x, y) or not str(x).isdigit() or not str(y).isdigit() for x, y in zip(a[1], w[1]))
    return a[0] == w[0]
def same(x, y):
    x, y = rs(x), rs(y)
    if x[0] == 'lit' and y[0] == 'n': return fits(x, y)
    if x[0] == 'n' and y[0] == 'n' and x[1] in PRIM and y[1] in PRIM: return x[1] == y[1] or {x[1], y[1]} == {'str', 'String'}
    return fits(x, y)
def settle(t):
    t = rs(t)
    if t[0] == 'lit': return {'int': INT, 'float': F64, 'char': nm('char'), 'str': STR, 'fstr': STRING}[t[1]]
    return t

class Prog:
    def __init__(s, path): s.path, s.name, s.gens = path, os.path.basename(path), {}
    def bad(s, line, msg): problems.append(f'{s.name}:{line}: {msg}')
    def run(s, items, stmts=()):
        for it in items:
            if it.k == 'fn': s.fn(it, None, {})
            elif it.k == 'impl':
                g = {n: ('n', n, []) for n, _ in it.gens}; st = conv(it.type, g)
                g.update({n: ('dims', ['_']) for n, _ in it.gens if n[:1].islower()})
                for f in it.fns: s.fn(f, st, g)
            elif it.k == 'test':
                env = {p.name: conv(p.type, {}) for p in it.params}
                s.ret = ('res', UNIT); s.muts = set(); s.block(it.body, [env], None)
            elif it.k == 'const': pass
            elif it.k == 'struct':
                for f in it.fields:
                    t = conv(f.type, {n: ('n', n, []) for n, _ in it.gens})
                    if f.default is not None: s.want(f.default, t, [{}], f'default of {f.name}')
    def fn(s, f, st, g):
        g = dict(g); 
        for n, b in f.gens: g[n] = ('n', b[0].name if b else n, []) if b else ('n', n, [])
        env = {n: INT for n in g if n[:1].islower()}; s.muts = set(); s.gens = g       # `n` of Tensor<f32, [n]> is a number in the body
        for p in f.params:
            env[p.name] = st if p.name == 'self' else conv(p.type, g, st)
            if p.mut: s.muts.add(p.name)
            if p.default is not None: s.want(p.default, env[p.name], [{}], f'default of {p.name}')
        s.ret = conv(f.ret, g, st)
        t = s.block(f.body, [env], s.ret)
        if f.ret is not None and s.ret[:2] != ('res', UNIT) and s.ret != UNIT and not fits(t, s.ret): s.bad(f.line, f'{f.name} gives {show(t)}, declared is {show(s.ret)}')
    def want(s, e, t, env, what):
        a = s.ex(e, env, t)
        if not fits(a, t): s.bad(e.line, f'{what}: {show(a)} where {show(t)} is wanted')
        return a
    def look(s, n, env):
        for e in reversed(env):
            if n in e: return e[n]
        return None
    def block(s, b, env, exp):
        env = env + [{}]
        for x in b.stmts: s.st(x, env)
        return s.ex(b.value, env, exp) if b.value is not None else (NEVER if b.stmts and b.stmts[-1].k in ('return', 'break', 'continue') or b.stmts and b.stmts[-1].k == 'loop' else UNIT)
    def st(s, x, env):
        k = x.k
        if k == 'let':
            t = conv(x.type, s.gens) if x.type else None
            if x.value is None: v = t or var()
            else:
                v = s.ex(x.value, env, t)
                if t and not fits(v, t): s.bad(x.line, f'{show(v)} where {show(t)} is wanted')
                if t: v = t
            if x.els is not None: s.block(x.els, env, None)
            if x.mut:
                v = rs(v)
                if v == ('lit', 'str') or v == ('lit', 'fstr') or v[0] == 'n' and v[1] == 'str' and False: v = STRING
                if v[0] == 'run': v = nm('List', v[1])
            v = v if rs(v)[0] != 'lit' else settle(v)
            s.pat(x.pat, v, env, x.mut)
        elif k == 'tlet':
            e2 = {n: INT for n, _ in x.index}
            for n, r in x.index:
                if r is not None: s.ex(r, env, None)
            t = settle(s.ex(x.value, env + [e2], None))
            env[-1][x.name] = ('n', 'Tensor', [t if t[0] == 'n' and t[1] not in ('f64',) else F32, ('dims', ['_'] * len(x.index))])
        elif k == 'assign':
            root = x.place
            while root.k in ('field', 'index', 'tupat', 'call', 'paren'): root = root.a if root.k != 'call' else root.f
            if root.k == 'name' and s.look(root.v, env) is not None and root.v not in s.muts: s.bad(x.line, f'{root.v} is changed but not mut')
            p = s.ex(x.place, env, None); v = s.ex(x.value, env, p)
            if x.op == '=' and not fits(v, p): s.bad(x.line, f'{show(v)} is stored in {show(p)}')
            if x.op in ('+=', '-=', '*=') and not (fits(v, p) or rs(p)[0] == 'n' and rs(p)[1] in ('Vec3', 'Tensor')): s.bad(x.line, f'{x.op} with {show(p)} and {show(v)}')
        elif k == 'for':
            t = s.elem(s.ex(x.seq, env, None), x.line); e2 = {}
            s.pat(x.pat, t, [e2], x.seq.k == 'mutp'); s.block(x.body, env + [e2], None)
        elif k == 'while':
            e2 = {}; s.cond(x.cond, env + [e2], e2); s.block(x.body, env + [e2], None)
        elif k == 'loop': s.block(x.body, env, None)
        elif k == 'return':
            if x.value is not None:
                v = s.ex(x.value, env, s.ret)
                if not fits(v, s.ret): s.bad(x.line, f'return {show(v)} where {show(s.ret)} is wanted')
        elif k in ('break', 'continue'): pass
        elif k == 'assert':
            t = s.ex(x.cond, env, BOOL)
            if not fits(t, BOOL): s.bad(x.line, f'assert of {show(t)}')
        elif k == 'defer': s.ex(x.value, env, None)
        elif k == 'expr':
            t = rs(s.ex(x.value, env, None))
            if t[0] == 'res': s.bad(x.line, 'a result that nobody looks at')
        else: s.bad(x.line, f'statement {k}')
    def cond(s, parts, env, e2):
        for p in parts:
            if p.k == 'letc': s.pat(p.pat, s.ex(p.value, env, None), [e2], False)
            else:
                t = s.ex(p, env, BOOL)
                if not fits(t, BOOL): s.bad(p.line, f'condition is {show(t)}')
    def elem(s, t, line):
        t = settle(t)
        if t[0] == 'run': return t[1]
        if t[0] == 'tup': return ('tup', [s.elem(x, line) for x in t[1]])
        if t[0] == 'n':
            if t[1] in ('List', 'Chain', 'Set'): return t[2][0]
            if t[1] == 'Range': return INT
            if t[1] == 'Map': return ('tup', t[2])
            if t[1] == 'Lines': return STR
        if t[0] in ('any', 'v'): return ANY
        s.bad(line, f'for over {show(t)}'); return ANY
    def pat(s, p, t, env, mut):
        t = rs(t); k = p.k
        if k == 'pwild': return
        if k == 'por':
            for i in p.items: s.pat(i, t, env, mut)
            return
        if k == 'pbind':
            vs = W.variants.get(p.name)
            if vs and p.name[:1].isupper():
                base = t[1] if t[0] in ('opt', 'res') else t
                if rs(base)[0] == 'n' and not any(v[0] == rs(base)[1] for v in vs): s.bad(p.line, f'{p.name} is no variant of {show(base)}')
                return
            env[-1][p.name] = settle(t) if t[0] == 'lit' else t
            if mut or p.mut: s.muts.add(p.name)
            else: s.muts.discard(p.name)
            return
        if k == 'plit':
            if p.v.k == 'none': return
            a = s.ex(p.v, env, t)
            if not fits(a, t) and not spelled(p.v, t): s.bad(p.line, f'pattern {show(a)} for {show(t)}')
            return
        if k == 'ptuple':
            if t[0] == 'tup':
                if len(t[1]) != len(p.items): s.bad(p.line, f'{len(p.items)} names for {show(t)}')
                for a, b in zip(p.items, t[1]): s.pat(a, b, env, mut)
            elif t[0] == 'any':
                for a in p.items: s.pat(a, ANY, env, mut)
            else: s.bad(p.line, f'tuple pattern for {show(t)}')
            return
        if k == 'prun':
            el = s.elem(t, p.line)
            for a in p.items:
                if a.k != 'prest': s.pat(a, el, env, mut)
            return
        if k == 'pctor':
            c = p.path[-1]
            if c == 'Some':
                if t[0] not in ('opt', 'any'): s.bad(p.line, f'Some(…) for {show(t)}'); t = ('opt', ANY)
                return s.pat(p.items[0][1], t[1] if t[0] == 'opt' else ANY, env, mut)
            if c in ('Ok', 'Err'):
                if t[0] not in ('res', 'any'): s.bad(p.line, f'{c}(…) for {show(t)}')
                return s.pat(p.items[0][1], (t[1] if t[0] == 'res' else ANY) if c == 'Ok' else err_of(t), env, mut)
            vs = [v for v in W.variants.get(c, []) if t[0] != 'n' or v[0] == t[1]]
            if not vs:
                s.bad(p.line, f'{c} is no variant of {show(t)}'); 
                for _, a in p.items: s.pat(a, ANY, env, mut)
                return
            fs = vs[0][1]
            if len(fs) != len(p.items) and not p.rest: s.bad(p.line, f'{c} has {len(fs)} parts, the pattern {len(p.items)}')
            for (_, a), (_, ft) in zip(p.items, fs): s.pat(a, conv(ft, {}), env, mut)
            return
        s.bad(p.line, f'pattern {k}')
    # ---- calls
    def call(s, f, args, env, line, selft=None, targs=None, exp=None, gen0=None):
        gens = s.gens; node = f.node; g = {}
        for n, _ in f.gens: g[n] = var()
        if getattr(f, 'cls', None): g[f.cls] = nm(f.owner)
        if targs:
            own = [n for n, _ in node.gens] or [n for n, _ in f.gens]
            for n, t in zip(own, targs): g[n] = conv(t, gens or {}) if isinstance(t, N) else ('dims', t) if isinstance(t, list) else t
        st = None
        if getattr(f, 'selft', None) is not None:
            st = conv(f.selft, g)
            if selft is not None and not fits(selft, st): return None
        elif f.owner in W.traits: st = selft
        ps = [p for p in node.params if p.name != 'self']
        r = conv(node.ret, g, st)
        if exp is not None and rs(r)[0] != 'v' and rs(exp)[0] not in ('v', 'any'):
            try_bind(r, exp)
        got, pos = {}, 0
        for n, a in args:
            if n is None:
                if pos >= len(ps): s.bad(line, f'{f.id}: too many arguments'); break
                n = ps[pos].name; pos += 1
            p = next((q for q in ps if q.name == n), None)
            if p is None:
                o = f.id.rpartition('.')[0]; p = next((q for q in ps if (o, node.name, q.name, n) in W.param), None)
                if p is not None: n = p.name; stats['other names'] += 1
            if p is None: s.bad(line, f'{f.id} has no parameter {n}'); s.ex(a, env, None); continue
            if n in got: s.bad(line, f'{f.id}: {n} twice')
            got[n] = (p, a)
        for p in ps:
            if p.name not in got and p.default is None: s.bad(line, f'{f.id}: {p.name} is missing')
        # closures last: the other arguments say what their parameters are
        for p, a in sorted(got.values(), key=lambda q: q[1].k == 'closure'):
            ism = a.k == 'mutp'
            if ism != bool(p.mut): s.bad(line, f'{f.id}: {p.name} ' + ('needs `mut`' if p.mut else 'is not mut'))
            if ism:
                root = a.a
                while root.k in ('field', 'index'): root = root.a
                if root.k == 'name' and root.v not in s.muts and s.look(root.v, env) is not None: s.bad(line, f'mut {root.v}: it is not a mut variable')
            t = conv(p.type, g, st)
            v = s.ex(a.a if ism else a, env, t)
            if not fits(v, t): s.bad(line, f'{f.id}, {p.name}: {show(v)} where {show(t)} is wanted')
            elif rs(v)[0] in ('any', 'v'): stats['arguments of unknown type'] += 1
            else: stats['arguments checked'] += 1
        for n, d in getattr(node, 'gd', {}).items():
            if rs(g[n])[0] == 'v': fits(conv(d, g), g[n])
        used[f.id] += 1; stats['calls resolved'] += 1
        return r
    def views(s, t):
        t = settle(t); out = [t]
        if t[0] == 'n':
            if t[1] == 'String': out.append(STR)
            if t[1] in ('List', 'Chain'): out.append(('run', t[2][0]))
            if t[1] == 'Range': out.append(nm('Chain', INT))
            if t[1] in ('u32', 'u8', 'u16', 'i32', 'i16', 'i8'): out.append(INT)
        return out
    def method(s, t, name, args, env, line, targs, exp, e):
        t = settle(t)
        if t[0] in ('any', 'v'):
            stats['calls on an unknown type'] += 1
            for _, a in args: s.ex(a.a if a.k == 'mutp' else a, env, None)
            return ANY
        for v in s.views(t):
            key = {'n': v[1] if v[0] == 'n' else '', 'run': '[]', 'opt': 'Option', 'res': 'Result'}.get(v[0], v[0])
            if v[0] == 'n' and v[1] == 'Tensor': keys = ['Tensor', 'Image']
            elif v[0] == 'run': keys = ['[]', 'List']
            else: keys = [key]
            for kx in keys:
                for f in W.methods.get(kx, []):
                    if f.node.name != name or not any(p.name == 'self' for p in f.node.params): continue
                    selfp = next(p for p in f.node.params if p.name == 'self')
                    if key == 'Option':
                        f2 = f; g = {'T': v[1]}
                        return s.opt(f, v, args, env, line, exp)
                    if key == 'Result': return s.opt(f, v, args, env, line, exp)
                    before = len(problems)
                    vv = nm('List', v[1]) if kx == 'List' and v[0] == 'run' else v
                    if kx == 'List' and v[0] == 'run': continue
                    r = s.call(f, args, env, line, vv, targs, exp)
                    if r is None: del problems[before:]; continue
                    if selfp.mut and e is not None:
                        root = e
                        while root.k in ('field', 'index', 'tupat'): root = root.a
                        if root.k == 'name' and s.look(root.v, env) is not None and root.v not in s.muts: s.bad(line, f'{name} changes {root.v}, which is not mut')
                        if root.k == 'call' and not (root.f.k == 'field' and root.f.name == 'entry'): s.bad(line, f'{name} changes a value that nobody keeps')
                    return r
        if t[0] == 'n' and t[1] == 'Tensor' and rs(t[2][0])[0] == 'n':          # 6.4: functions of a number work by element
            for f in W.methods.get(rs(t[2][0])[1], []):
                if f.node.name == name and all(p.type is None or tyname(p.type) in NUM for p in f.node.params if p.name != 'self'):
                    r = s.call(f, args, env, line, t[2][0], targs, None)
                    if r is not None: return t if rs(r)[0] == 'n' and rs(r)[1] == rs(t[2][0])[1] else ('n', 'Tensor', [r, t[2][1]])
        ows = [v[1] if v[0] == 'n' else {'run': '[]', 'opt': 'Option', 'res': 'Result'}.get(v[0], '') for v in s.views(t)]
        ows += [f'[{show(v[1])}]' for v in s.views(t) if v[0] == 'run'] + ([c for c in ('Num', 'Int' if ows[0] not in FL else 'Float')] if ows[0] in NUM else []) + (['Chain'] if 'Range' in ows else []) + (['Image'] if 'Tensor' in ows else [])
        real = other(s, ows, name, line)
        if real and real != name: return s.method(t, real, args, env, line, targs, exp, e)
        s.bad(line, f'{show(t)} has no method {name}')
        for _, a in args: s.ex(a.a if a.k == 'mutp' else a, env, None)
        return ANY
    def opt(s, f, v, args, env, line, exp):
        T = v[1]; n = f.node; g = {'T': T, 'U': var(), 'E': nm('Error')}
        ps = [p for p in n.params if p.name != 'self']
        for (_, a), p in zip(args, ps): s.want(a, conv(p.type, g), env, f'{f.id}, {p.name}')
        if len(args) != len(ps): s.bad(line, f'{f.id}: {len(args)} arguments instead of {len(ps)}')
        used[f.id] += 1; stats['calls resolved'] += 1
        return conv(n.ret, g)
    def ctor(s, name, args, env, line, targs):
        mod, st = W.types[name]
        if st.k != 'struct': s.bad(line, f'{name}(…) is no structure'); return ANY
        g = {n: var() for n, _ in st.gens}
        for (n, _), t in zip(st.gens, targs or []): g[n] = conv(t, s.gens)
        got, pos = set(), 0; copy = False
        for n, a in args:
            if n == '..': copy = True; s.ex(a, env, None); continue
            if n is None:
                if pos >= len(st.fields): s.bad(line, f'{name}: too many parts'); break
                n = st.fields[pos].name; pos += 1
            f = next((q for q in st.fields if q.name == n), None)
            if f is None and (name, n) in W.other: n = other(s, [name], n, line); f = next((q for q in st.fields if q.name == n), None)
            if f is None: s.bad(line, f'{name} has no part {n}'); continue
            got.add(n); t = conv(f.type, g)
            v = s.ex(a, env, t)
            if not fits(v, t): s.bad(line, f'{name}.{n}: {show(v)} where {show(t)} is wanted')
            else: stats['arguments checked'] += 1
        miss = [f.name for f in st.fields if f.default is None and f.name not in got]
        if miss and not copy: s.bad(line, f'{name}: {", ".join(miss)} missing')
        if mod is not None: used[name] += 1
        stats['calls resolved'] += 1
        return ('n', name, [g[n] for n, _ in st.gens])
    def variant(s, c, args, env, line, exp):
        exp = rs(exp) if exp else ANY
        while exp[0] in ('opt', 'res'): exp = rs(exp[1])
        vs = W.variants.get(c, [])
        own = [v for v in vs if v[2]] or vs
        pick = [v for v in vs if exp[0] == 'n' and v[0] == exp[1]] or (own if len(own) == 1 else [])
        if not pick: s.bad(line, f'{c}: which of {[v[0] for v in vs]}?'); return ANY
        fs = pick[0][1]
        if args is not None:
            if len(args) != len(fs): s.bad(line, f'{c} has {len(fs)} parts, {len(args)} given')
            for i, (n, a) in enumerate(args):
                ft = next((t for fn_, t in fs if fn_ == n), None) if n else (fs[i][1] if i < len(fs) else None)
                if ft is None: s.bad(line, f'{c} has no part {n}'); continue
                s.want(a, conv(ft, {}), env, f'{c}, {n or i + 1}')
        return nm(pick[0][0])
    def ex(s, e, env, exp):
        k = e.k
        if k == 'int': return ('lit', 'int')
        if k == 'float': return ('lit', 'float')
        if k == 'char': return ('lit', 'char')
        if k == 'str': return ('lit', 'str')
        if k == 'bytes': return ('run', nm('u8'))
        if k == 'bool': return BOOL
        if k == 'none': return ('none',)
        if k == 'unitv': return UNIT
        if k == 'fstr':
            for p in e.v:
                if not isinstance(p, str): s.ex(p[0], env, None)
            return ('lit', 'fstr')
        if k == 'paren': return s.ex(e.a, env, exp)
        if k == 'mutp': return s.ex(e.a, env, exp)
        if k == 'name':
            t = s.look(e.v, env)
            if t is not None: return t
            if (None, e.v) in W.fns:
                f = W.fns[(None, e.v)].node; return ('fn', [conv(p.type, {}) for p in f.params], conv(f.ret, {}))
            if e.v in W.consts: return ('lit', 'float' if W.consts[e.v][1].value.k == 'float' else 'int')
            if e.v in W.variants: return s.variant(e.v, None, env, e.line, exp)
            if e.v in W.types: return ('type', e.v)
            if e.v == 'DEG' and not OWN: return ('lit', 'float')       # x * DEG is radians(x), 1.4
            s.bad(e.line, f'unknown name {e.v}'); return ANY
        if k == 'un':
            t = s.ex(e.a, env, exp); return BOOL if e.op == '!' else t
        if k == 'bin': return s.binop(e, env, exp)
        if k == 'is': s.ex(e.value, env, None); return BOOL
        if k == 'as': s.ex(e.value, env, None); return conv(e.type, {})
        if k == 'range':
            for x in (e.lo, e.hi):
                if x is not None: s.want(x, INT, env, 'end of a range')
            return nm('Range')
        if k == 'tuple':
            w = rs(exp) if exp else ANY
            while w[0] in ('opt', 'res'): w = rs(w[1])
            return ('tup', [s.ex(x, env, w[1][i] if w[0] == 'tup' and i < len(w[1]) else None) for i, x in enumerate(e.items)])
        if k == 'array':
            w = rs(exp) if exp else ANY; el = None
            while w[0] in ('opt', 'res'): w = rs(w[1])
            if w[0] == 'run': el = w[1]
            elif w[0] == 'n' and w[1] == 'List': el = w[2][0]
            ts = [s.ex(x, env, el) for x in e.items]
            if not ts: return ('run', el or var())
            t = ts[0]
            for x in ts[1:]:
                if rs(t) == ('lit', 'int') and rs(x) == ('lit', 'float'): t = x
                elif rs(t)[0] == 'lit' and rs(x)[0] == 'n': t = x
                elif not fits(x, t) : s.bad(e.line, f'list of {show(t)} and {show(x)}')
            return ('run', settle(t) if el is None else (el if all(fits(x, el) for x in ts) else t))
        if k == 'map':       # 1.1: what is wanted, otherwise a Map, and a Json when the values have different types
            w = rs(exp) if exp else ANY
            while w[0] in ('opt', 'res'): w = rs(w[1])
            if w[0] == 'n' and w[1] in ('Map', 'SortedMap') and len(w[2]) == 2:
                for a, b in e.items: s.want(a, w[2][0], env, 'key'); s.want(b, w[2][1], env, 'value')
                return w
            ts = [(settle(s.ex(a, env, None)), settle(s.ex(b, env, None))) for a, b in e.items]
            return nm('Json') if w == nm('Json') or not all(fits(b, ts[0][1]) for a, b in ts) else nm('Map', *ts[0])
        if k == 'repeat': return ('run', settle(s.ex(e.a, env, None)))
        if k == 'block': return s.block(e, env, exp)
        if k == 'if':
            e2 = {}; s.cond(e.cond, env + [e2], e2); a = s.block(e.a, env + [e2], exp)
            if e.b is None: return UNIT
            b = s.ex(e.b, env, exp); return s.join(a, b, e.line, exp)
        if k == 'match':
            t = s.ex(e.value, env, None); r = None
            for p, g, b, line in e.arms:
                e2 = {}; s.pat(p, t, [e2], False)
                if g is not None: s.want(g, BOOL, env + [e2], 'condition of an arm')
                x = s.jumpx(b, env + [e2], exp)
                r = x if r is None else s.join(r, x, line, exp)
            return r or UNIT
        if k in ('return', 'break', 'continue'): s.st(e, env); return NEVER
        if k == 'loop': s.block(e.body, env, None); return NEVER
        if k == 'try':
            t = rs(s.ex(e.a, env, ('res', exp) if exp else None))
            if t[0] in ('opt', 'res'): return t[1]
            if t[0] in ('any', 'v'): return ANY
            if not OWN: stats['repaired `?`'] += 1; return t       # 2.3
            s.bad(e.line, f'? after {show(t)}'); return t
        if k == 'closure':
            w = rs(exp) if exp else ANY; e2 = {}
            if w[0] == 'fn' and len(w[1]) != len(e.params): s.bad(e.line, f'closure with {len(e.params)} parameters where {show(w)} is wanted')
            for i, (p, ty) in enumerate(e.params):
                s.pat(p, conv(ty, {}) if ty else (w[1][i] if w[0] == 'fn' and i < len(w[1]) else ANY), [e2], False)
            keep = s.ret; s.ret = w[2] if w[0] == 'fn' else ANY
            r = s.jumpx(e.body, env + [e2], w[2] if w[0] == 'fn' else None); s.ret = keep
            if w[0] == 'fn':
                if w[2] != UNIT and not fits(r, w[2]): s.bad(e.line, f'closure gives {show(r)} where {show(w[2])} is wanted')
                return w
            return ('fn', [ANY] * len(e.params), r)
        if k == 'index': return s.index(e, env)
        if k == 'spawn': return nm('Task', s.ex(e.a, env, None))
        if k == 'fromend': s.want(e.a, INT, env, 'position from the end'); return INT
        if k == 'tupat':
            t = rs(s.ex(e.a, env, None)); return t[1][e.i] if t[0] == 'tup' else ANY
        if k == 'field': return s.field(e, env)
        if k == 'inst':
            if e.a.k == 'name': return ('typeargs', e.a.v, e.types)
        if k == 'call': return s.callx(e, env, exp)
        s.bad(e.line, f'expression {k}'); return ANY
    def jumpx(s, b, env, exp):
        if b.k in ('return', 'break', 'continue'): s.st(b, env); return NEVER
        return s.ex(b, env, exp)
    def join(s, a, b, line, exp):
        x, y = rs(a), rs(b)
        if x == NEVER: return b
        if y == NEVER: return a
        if x == UNIT or y == UNIT:
            return UNIT
        if x[0] == 'none' and y[0] != 'none': return b if y[0] == 'opt' else ('opt', b)
        if y[0] == 'none' and x[0] != 'none': return a if x[0] == 'opt' else ('opt', a)
        if fits(b, a): return a
        if fits(a, b): return b
        if exp is None or not (fits(a, exp) and fits(b, exp)): s.bad(line, f'the branches give {show(a)} and {show(b)}')
        return exp or a
    def index(s, e, env):
        t = settle(s.ex(e.a, env, None)); ix = []
        for x in e.ix: ix.append(s.ex(x, env, None))
        if t[0] == 'n' and t[1] == 'Tensor':
            d = rs(t[2][1])
            if d[0] == 'dims' and len(ix) == len(d[1]): return t[2][0]
            if d[0] == 'dims' and len(ix) > len(d[1]): s.bad(e.line, f'{len(ix)} indices for {show(t)}')
            if d[0] == 'dims' and len(ix) == 1: return t if rs(ix[0])[1:2] == ('Range',) else ('n', 'Tensor', [t[2][0], ('dims', d[1][1:])])
            return ANY
        if t[0] == 'run' or t[0] == 'n' and t[1] in ('List', 'Chain'):
            el = t[1] if t[0] == 'run' else t[2][0]
            return ('run', el) if settle(ix[0])[0] == 'n' and settle(ix[0])[1] == 'Range' else el
        if t[0] == 'n' and t[1] in ('str', 'String'): return STR
        if t[0] == 'n' and t[1] == 'Map': return t[2][1]
        if t[0] == 'n' and t[1] == 'Pool':
            if not fits(ix[0], nm('Handle', t[2][0])): s.bad(e.line, f'{show(t)} with {show(ix[0])}')
            return t[2][0]
        if t[0] == 'n' and t[1] == 'Scene':
            if not fits(ix[0], nm('Handle', nm('Node'))): s.bad(e.line, f'Scene with {show(ix[0])}')
            return nm('Node')
        if t[0] == 'n' and t[1] == 'Json': return ('opt', t)
        if t[0] in ('any', 'v'): return ANY
        s.bad(e.line, f'index on {show(t)}'); return ANY
    def isname(s, e, env): return e.k == 'name' and s.look(e.v, env) is None
    def field(s, e, env):
        if s.isname(e.a, env):
            n = e.a.v
            if n in W.types or n in PRIM:
                if W.types.get(n, (0, N('x', 0)))[1].k == 'enum' and any(v == e.name for v, _ in W.types[n][1].variants): return nm(n)
                if e.name.isupper(): return nm(n)
            if n == 'mcp': return ANY
        if e.a.k == 'field' and s.isname(e.a.a, env) and e.a.a.v == 'mcp': return ANY
        t = settle(s.ex(e.a, env, None))
        if t[0] == 'n':
            if t[1] == 'Tensor' and e.name == 'shape': return ('run', INT)
            if t[1] in W.types and W.types[t[1]][1].k == 'struct':
                st = W.types[t[1]][1]; g = dict(zip([n for n, _ in st.gens], t[2]))
                for f in st.fields:
                    if f.name == e.name: stats['fields checked'] += 1; return conv(f.type, g)
        if t[0] in ('any', 'v'): return ANY
        if t[0] == 'n' and any(m.node.name == e.name and len(m.node.params) == 1 for m in W.methods.get(t[1], [])): stats['calls without ()'] += 1; return s.method(t, e.name, [], env, e.line, None, None, e.a)       # 2.4
        s.bad(e.line, f'{show(t)} has no field {e.name}'); return ANY
    def callx(s, e, env, exp):
        f = e.f; targs = None
        if f.k == 'inst': targs, f = f.types, f.a
        if f.k == 'name' and (f.v == 'self' or s.look(f.v, env) is not None):
            t = rs(s.look(f.v, env))
            if t[0] == 'fn':
                for (n, a), p in zip(e.args, t[1]): s.want(a.a if a.k == 'mutp' else a, p, env, f'argument of {f.v}')
                return t[2]
            s.bad(e.line, f'{f.v} is called but is {show(t)}'); return ANY
        if f.k == 'name':
            n = f.v
            if n in ('sum', 'mean', 'max') and False: return ANY
            if n in ('Some', 'Ok', 'Err'):
                w = rs(exp) if exp else ANY
                x = s.ex(e.args[0][1], env, w[1] if w[0] in ('opt', 'res') and n != 'Err' else None)
                return ('opt', x) if n == 'Some' else (('res', x) if n == 'Ok' else ('res', NEVER))
            if n in PRIM or n == 'String':
                for _, a in e.args: s.ex(a, env, None)
                return nm(n)
            if (None, n) in W.fns: return s.call(W.fns[(None, n)], e.args, env, e.line, None, targs, exp)
            if n in ('List', 'Map', 'Set', 'Pool', 'SortedMap', 'SortedSet', 'Deque', 'MinHeap', 'MaxHeap'):
                k = 2 if n in ('Map', 'SortedMap') else 1
                return ('n', n, [conv(t, s.gens) for t in targs] if targs else [var() for _ in range(k)])
            w = rs(exp) if exp else ANY
            while w[0] in ('opt', 'res'): w = rs(w[1])
            if n in W.types and not (n in W.variants and w[0] == 'n' and any(v[0] == w[1] for v in W.variants[n])): return s.ctor(n, e.args, env, e.line, targs)
            if n in W.variants: return s.variant(n, e.args, env, e.line, exp)
            c = [W.fns[(m, n)] for m in ('core', 'geom', 'tools', 'regex') if (m, n) in W.fns]
            if c: return s.call(c[0], e.args, env, e.line, None, targs, exp)
            s.bad(e.line, f'unknown function {n}'); return ANY
        if f.k == 'field':
            base = f.a; bt = None
            if base.k == 'inst': bt, base = base.types, base.a
            if base.k == 'name' and (s.look(base.v, env) is None):
                n = base.v
                if n == 'mcp' and ('mcp', f.name) in W.fns: return s.call(W.fns[('mcp', f.name)], e.args, env, e.line, None, targs, exp)
                if (n, f.name) in W.fns: return s.call(W.fns[(n, f.name)], e.args, env, e.line, None, targs, exp)
                if n in W.types and W.types[n][1].k == 'struct' and (n, f.name) not in W.fns and (W.types[n][0], f.name) in W.fns and False: pass
                if n in W.types or n in PRIM or n in BUILTIN:
                    if W.types.get(n, (0, N('x', 0)))[1].k == 'enum' and any(v == f.name for v, _ in W.types[n][1].variants): return s.variant(f.name, e.args, env, e.line, nm(n))
                    keys = [n] + (['Tensor'] if n in W.aliases else [])
                    for key in keys:
                        for m in W.methods.get(key, []):
                            if m.node.name == f.name and not any(p.name == 'self' for p in m.node.params):
                                want = conv(N('ty', 0, name=n, args=bt), s.gens) if bt else None
                                r = s.call(m, e.args, env, e.line, want, targs, exp)
                                if r is not None: return r
                    s.bad(e.line, f'{n} has no function {f.name}'); return ANY
                if n in W.layer:
                    # nn.AdamW<Net>(…): a type of a module
                    if f.name in W.types: return s.ctor(f.name, e.args, env, e.line, targs)
                    real = other(s, [n], f.name, e.line)
                    if real: return s.call(W.fns[n, real], e.args, env, e.line, None, targs, exp)
                    s.bad(e.line, f'module {n} has no function {f.name}'); return ANY
                m = [m for m, x in W.fns if x == f.name and m]
                if len(m) == 1: stats['other names'] += 1; return s.call(W.fns[m[0], f.name], e.args, env, e.line, None, targs, exp)       # a wrong module of a unique name, 8.1
                s.bad(e.line, f'unknown name {n}'); return ANY
            if base.k == 'field' and base.a.k == 'name' and base.a.v == 'mcp':
                for _, a in e.args: s.ex(a, env, None)
                stats['calls of configured servers'] += 1; return ('res', ANY)
            t = s.ex(f.a, env, None)
            # a field that holds a function
            return s.method(t, f.name, e.args, env, e.line, targs, exp, f.a)
        if f.k == 'index' and f.a.k == 'name' and f.a.v in ('sum', 'min', 'max', 'mean', 'softmax', 'argmax', 'product'):       # sum[k](a[i, k] * b[k, j]), 6.4
            return s.ex(e.args[0][1], env + [{x.v: INT for x in f.ix if x.k == 'name'}], exp)
        s.bad(e.line, f'call of {f.k}'); return ANY
    def binop(s, e, env, exp):
        op = e.op
        if op == '??':
            a = rs(s.ex(e.a, env, ('opt', exp) if exp else None)); b = s.jumpx(e.b, env, exp)
            if a[0] in ('opt', 'res'): 
                if rs(b) != NEVER and not fits(b, a[1]): s.bad(e.line, f'{show(a)} ?? {show(b)}')
                return a[1]
            if a[0] not in ('any', 'v'): s.bad(e.line, f'?? after {show(a)}')
            return ANY
        if op in ('&&', '||'):
            s.want(e.a, BOOL, env, op); s.want(e.b, BOOL, env, op); return BOOL
        a = s.ex(e.a, env, exp if op not in ('==', '!=', '<', '>', '<=', '>=') else None)
        b = s.ex(e.b, env, a if op in ('==', '!=', '<', '>', '<=', '>=') else exp)
        x, y = rs(a), rs(b)
        if op in ('==', '!=', '<', '<=', '>', '>='):
            if not (fits(b, a) or fits(a, b) or spelled(e.a, b) or spelled(e.b, a)): s.bad(e.line, f'{show(a)} {op} {show(b)}')
            return BOOL
        if 'any' in (x[0], y[0]) or 'v' in (x[0], y[0]): return ANY
        if x[0] == 'lit' and y[0] == 'lit': return ('lit', 'float') if 'float' in (x[1], y[1]) else x
        X, Y = settle(x), settle(y)
        for v in ('Tensor', 'Vec3', 'Vec2', 'Color'):
            if X[0] == 'n' and X[1] == v or Y[0] == 'n' and Y[1] == v:
                other = Y if X[0] == 'n' and X[1] == v else X; me = X if other is Y else Y
                if not (other[0] == 'n' and (other[1] in NUM or other[1] == v)): s.bad(e.line, f'{show(a)} {op} {show(b)}')
                return me
        if X[0] == 'n' and Y[0] == 'n':
            if X[1] in ('str', 'String') and Y[1] in ('str', 'String') and op == '+': return STRING
            if X[1] in NUM and Y[1] in NUM:
                if x[0] == 'lit' and y[0] == 'n': return Y if not (x[1] == 'float' and Y[1] not in FL) else F64
                if y[0] == 'lit' and x[0] == 'n': return (X if X[1] in FL or y[1] == 'int' else F64) if X[1] not in ('u8', 'u16', 'u32', 'i8', 'i16', 'i32') else INT
                fl = [t for t in (X, Y) if t[1] in FL]
                return F64 if any(t[1] == 'f64' for t in fl) else (F32 if fl else INT)
        s.bad(e.line, f'{show(a)} {op} {show(b)}'); return ANY
def try_bind(r, exp):
    r, exp = rs(r), rs(exp)
    if r[0] == 'res': return try_bind(r[1], exp[1] if exp[0] == 'res' else exp)
    if r[0] == 'opt' and exp[0] == 'opt': return try_bind(r[1], exp[1])
    if r[0] == 'v' and exp[0] not in ('unit',) : pass

def main():
    files = sorted(f for f in os.listdir(API) if f.endswith('.rush')); others()
    lib = []
    for f in files: lib += load(f'{API}/{f}')
    # all types that the declarations mention must exist; defaults must fit
    chk = Prog('map'); chk.ret = ANY; chk.muts = set()
    n = 0
    for mod_items in [lib]:
        for it in mod_items:
            fs = [it] if it.k == 'fn' else (it.fns if it.k in ('impl', 'trait') else [])
            outer = {g: ('n', g, []) for g, _ in getattr(it, 'gens', [])}
            st = conv(it.type, outer) if it.k == 'impl' else None
            for f in fs:
                g = dict(outer); g.update({x: ('n', x, []) for x, _ in f.gens}); n += 1
                chk.name = f'map ({(tyname(it.type) + ".") if it.k == "impl" else ""}{f.name})'
                for p in f.params:
                    if p.name == 'self': continue
                    t = conv(p.type, g, st)
                    if p.default is not None: chk.want(p.default, t, [{}], f'default of {p.name}')
                conv(f.ret, g, st)
            if it.k == 'struct':
                chk.name = f'map ({it.name})'
                for f in it.fields:
                    t = conv(f.type, outer)
                    if f.default is not None: chk.want(f.default, t, [{}], f'default of {f.name}')
            if it.k == 'enum':
                for _, ps in it.variants:
                    for _, t in ps: conv(t, outer)
    print(f'map: {n} functions, {sum(1 for t in W.types.values() if t[1].k in ("struct", "enum", "trait", "alias"))} types, {len(set(W.order)) - 1} modules')
    used.clear(); stats.clear()
    base = {k: set(v) if isinstance(v, set) else dict(v) for k, v in vars(W).items() if isinstance(v, (dict, set))}
    per = {}
    for f in sorted(os.listdir(PROG)):
        for k, v in base.items():
            cur = getattr(W, k)
            if isinstance(cur, collections.defaultdict): cur.clear(); cur.update({a: list(b) for a, b in v.items()})
            elif isinstance(cur, set): cur.clear(); cur.update(v)
            else: cur.clear(); cur.update(v)
        before = collections.Counter(used)
        items = load(f'{PROG}/{f}', prog=True)
        Prog(f'{PROG}/{f}').run(items)
        per[f] = used - before
    print('programs:', len(per), '|', ', '.join(f'{v} {k}' for k, v in stats.items()))
    seen = []
    for p in problems:
        if p not in seen: seen.append(p)
    print(len(seen), 'problems'); [print('  ' + p) for p in seen]
    return per
if __name__ == '__main__':
    per = main()
    if '-u' in sys.argv:
        for f, c in per.items(): print(f, ' '.join(f'{k}' for k, v in sorted(c.items())))
    sys.exit(bool(problems))
