#!/usr/bin/env python3
"""Development aid: makes a program in the text form of RIR smaller as long as two tools still disagree about it.

usage: rirreduce.py FILE.rir 'REFERENCE --strict' 'TOOL [OPTIONS]' SMALLER.rir

Both run as "COMMAND run FILE [OPTIONS]". The reference has to accept the program (exit code 0) at every step. It can be
several commands with ", " between them that have to agree: two interpreters which give memory different addresses
keep the reducer away from programs that show an address."""
import os, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache

JOBS = 4


class Fun:
    def __init__(s, head): s.head, s.blocks, s.order = head, {}, []


def parse(text):
    data, funs, f, b = [], [], None, None
    for line in text.split('\n'):
        t = line.split(';')[0].rstrip()
        if not t: continue
        if t.startswith('data'): data.append(t)
        elif t.startswith('func'): f = Fun(t); funs.append(f)
        elif t == '}': f = None
        elif not t.startswith(' '):
            b = re.match(r'b\d+', t).group(); f.blocks[b] = []; f.order.append(b)
        else: f.blocks[b].append(t.strip())
    return data, funs


def write(data, funs):
    o = list(data)
    for f in funs:
        o.append(f.head)
        for b in f.order:
            o.append(b + ':')
            o += ['  ' + i for i in f.blocks[b]]
        o.append('}')
    return '\n'.join(o) + '\n'


@lru_cache(None)
def op(i): return re.sub(r'^%\d+ = ', '', i).split('.')[0].split(' ')[0].split('(')[0]
@lru_cache(None)
def succ(i): return re.findall(r'\bb\d+\b', i) if op(i) in ('br', 'jmp', 'switch') else []


@lru_cache(None)
def uses(i): return tuple(set(re.findall(r'%\d+', re.sub(r'^%\d+ = ', '', i))))
@lru_cache(None)
def name(i): return i.split(' ')[0] if i[0] == '%' else ''
@lru_cache(None)
def effect(i): return op(i) in ('call', 'callp', 'callx', 'param') or bool(re.search(r'site|^%\d+ = a(add|and|or|xor|swap|cas|load)', i))


def through(f, i):
    """Is i a result of a call through an address? They tell the types, so all of them stay"""
    call = uses(i)[0]
    return any(name(j) == call and op(j) == 'callp' for b in f.order for j in f.blocks[b])


def clean(f):
    """Drops blocks without a way to them, pairs of phis without an edge, values without a use"""
    seen, todo = set(), [f.order[0]]
    while todo:
        b = todo.pop()
        if b in seen: continue
        seen.add(b); todo += succ(f.blocks[b][-1])
    f.order = [b for b in f.order if b in seen]
    preds = {b: set() for b in f.order}
    for b in f.order:
        for s in succ(f.blocks[b][-1]): preds[s].add(b)
    for b in f.order:
        f.blocks[b] = [re.sub(r' \[(b\d+) [^]]*\]', lambda m: m.group() if m.group(1) in preds[b] else '', i) if op(i) == 'phi' else i for i in f.blocks[b]]
    where = {name(i): i for b in f.order for i in f.blocks[b] if name(i)}
    calls = {name(i) for i in where.values() if op(i) == 'callp'}
    live = [i for b in f.order for i in f.blocks[b] if not name(i) or effect(i) or (op(i) == 'proj' and uses(i)[0] in calls)]
    keep = set(live)
    while live:
        for u in uses(live.pop()):
            i = where.get(u)
            if i and i not in keep: keep.add(i); live.append(i)
    for b in f.order: f.blocks[b] = [i for i in f.blocks[b] if i in keep]


@lru_cache(None)
def type_of(i):
    parts = i.split(' = ')[1].split(' ')[0].split('(')[0].split('.')
    if parts[0] in ('icmp', 'fcmp'): return 'i32'
    if parts[0] == 'load': return parts[2] if len(parts) > 2 else {'f16': 'f32', 'bf16': 'f32', 'f32': 'f32', 'f64': 'f64', 'v': 'v'}.get(parts[1], 'i64')
    return parts[1] if len(parts) > 1 else None


def constant(i, k):
    """A constant in place of instruction i"""
    n, ty = name(i), type_of(i)
    if ty == 'v': return f'{n} = vsplat.v.2d {k}'
    if ty is None: return None
    if ty in ('f32', 'f64') and k: k = {'f32': 0x3f800000, 'f64': 0x3ff0000000000000}[ty]
    return f'{n} = const.{ty} {k}'


def edits(data, funs):
    """All single changes: functions from (data, funs) to nothing"""
    l = []
    for x in range(len(funs)):
        if ' @main(' not in funs[x].head: l.append(('fun', x))
    for x, f in enumerate(funs):
        for b in f.order:
            t = f.blocks[b][-1]
            if op(t) in ('br', 'switch'): l += [('jump', x, b, s) for s in sorted(set(succ(t)))]
    for x, f in enumerate(funs):
        for b in f.order:
            for i in f.blocks[b][:-1]:
                if i[0] != '%': l.append(('drop', x, b, i))
                elif op(i) not in ('const', 'param', 'slot') and not (op(i) == 'proj' and through(f, i)):
                    if constant(i, 0): l += [('const', x, b, i, 0), ('const', x, b, i, 1)]
    for x, f in enumerate(funs):
        types = {name(i): type_of(i) for b in f.order for i in f.blocks[b] if name(i)}
        for b in f.order:
            for i in f.blocks[b][:-1]:
                if i[0] == '%' and op(i) not in ('const', 'param', 'slot', 'phi', 'proj'):
                    l += [('same', x, b, i, a) for a in uses(i) if types[a] == type_of(i)]
    l += [('data', d) for d in data]
    return l


def apply(text, l):
    data, funs = parse(text)
    gone = set()
    for e in l:
        if e[0] == 'data': data.remove(e[1]); continue
        x = e[1]
        if x in gone: continue
        f = funs[x]
        if e[0] == 'fun':
            r = re.search(r'-> \(([^)]*)\)', f.head).group(1).split(', ')
            p = [i for i in f.blocks[f.order[0]] if op(i) == 'param']
            z = [f'%{900 + k} = vsplat.v.2d 0' if t == 'v' else f'%{900 + k} = const.{t} 0' for k, t in enumerate(r) if t]
            f.blocks = {'b0': p + z + ['ret ' + ', '.join(f'%{900 + k}' for k in range(len(z)))]}; f.order = ['b0']
            gone.add(x); continue
        b = e[2]
        if b not in f.blocks: continue
        if e[0] == 'jump':
            if e[3] in succ(f.blocks[b][-1]): f.blocks[b][-1] = 'jmp ' + e[3]
            continue
        if e[3] not in f.blocks[b]: continue
        k = f.blocks[b].index(e[3])
        if e[0] == 'drop': del f.blocks[b][k]; continue
        if e[0] == 'same':
            n = e[3].split(' ')[0]
            del f.blocks[b][k]
            for c in f.order: f.blocks[c] = [re.sub(n + r'\b', e[4], i) if n in uses(i) else i for i in f.blocks[c]]
            continue
        c = constant(e[3], e[4])
        del f.blocks[b][k]
        k = max([j + 1 for j, i in enumerate(f.blocks[b]) if op(i) == 'phi'] + [k])
        f.blocks[b].insert(k, c)
    for f in funs: clean(f)
    return write(data, funs)


def unused_functions(text):
    data, funs = parse(text)
    names = {re.search(r'@[\w.$]+', f.head).group(): f for f in funs}
    seen, todo = set(), ['@main']
    while todo:
        n = todo.pop()
        if n in seen or n not in names: continue
        seen.add(n)
        for b in names[n].blocks.values():
            for i in b: todo += re.findall(r'@[\w.$]+', i)
    for d in data: seen |= set(re.findall(r'@[\w.$]+', d))
    return write(data, [f for n, f in names.items() if n in seen])


def run(command, file):
    c = command.split()
    try: r = subprocess.run([c[0], 'run', file] + c[1:], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=1)
    except subprocess.TimeoutExpired: return 'time', 1
    return re.sub('trap site .*', 'trap', r.stdout.decode(errors='replace')), r.returncode


def differ(text, refs, tool):
    with tempfile.NamedTemporaryFile('w', suffix='.rir') as f:
        f.write(text); f.flush()
        a = run(refs[0], f.name)
        if a[1] != 0 or any(run(r, f.name) != a for r in refs[1:]): return False
        b = run(tool, f.name)
        return a != b and b[1] != 2         # 2: the tool does not even accept the program


def main():
    text, ref, tool = open(sys.argv[1]).read(), sys.argv[2].split(', '), sys.argv[3]
    text = write(*parse(text))
    if not differ(text, ref, tool): sys.exit('the tools agree')

    def save():
        with open(sys.argv[4], 'w') as f: f.write(text)
    size = None
    with ThreadPoolExecutor(JOBS) as pool:
        while size != len(text):
            size = len(text)
            t = unused_functions(text)
            if differ(t, ref, tool): text = t; save()
            l = edits(*parse(text))
            n = max(len(l) // 2, 1)
            while n >= 1:
                k = 0
                while k < len(l):
                    # Several parts at the same time; the first that keeps the difference is taken
                    tries = []
                    for j in range(JOBS):
                        part = l[k + j * n:k + j * n + n]
                        if not part: break
                        try: t = apply(text, part)
                        except (ValueError, KeyError, IndexError, AttributeError): t = text
                        tries.append(t)
                    good = list(pool.map(lambda t: t != text and len(t) < len(text) and differ(t, ref, tool), tries))
                    if any(good):
                        j = good.index(True)
                        text = tries[j]; save()
                        k += (j + 1) * n
                    else: k += len(tries) * n
                n //= 2
            print(f'{len(text)} characters', file=sys.stderr)
    save()


if __name__ == '__main__': main()
