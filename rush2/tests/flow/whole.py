# Whole programs: the tables (tables.py) and random programs of the model machine in Rush, with containers made of raw memory besides List.
# Each is lowered as every get makes a copy (no option) and with moves and shared memory (-m) and runs in the interpreter; both have to print the same.
#   whole.py tables PART/PARTS | containers PART/PARTS | random SEED N    [-k keeps failing programs in build/whole]
# whole.py files LIST: programs whose names stand in a file
# With RUSH = the complete compiler every program also runs as machine code, built with --copies and with -m: all have to print what the
# interpreter prints for the plain form. RUSHC, INTERP, MODEL: the programs, otherwise those in build/. The library is std/core
import sys, re, os, subprocess, tempfile, shutil, glob, collections, concurrent.futures as cf
here = os.path.dirname(os.path.abspath(__file__)); top = os.path.dirname(os.path.dirname(here))
RUSHC = os.path.abspath(os.environ.get('RUSHC', top + '/build/rushc')); INTERP = os.path.abspath(os.environ.get('INTERP', top + '/build/interp')); MODEL = os.path.abspath(os.environ.get('MODEL', top + '/build/flowmodel'))
RUSH = os.environ.get('RUSH') and os.path.abspath(os.environ['RUSH'])
CHANCE = '''fn coin(mut k: int) -> bool { k = (k * 1103515245 + 12345) % 2147483648; (k / 65536) % 16 < 9 }
fn pick(mut k: int, n: int) -> int { k = (k * 1103515245 + 12345) % 2147483648; (k / 65536) % n }
'''
sys.path.insert(0, here); sys.dont_write_bytecode = True

# ---- the language of the bench in Rush ----
TOK = re.compile(r'\s+|"[^"]*"|[A-Za-z_]\w*|\d+|\.\.|->|\+=|.')
def words(s): return [t for t in TOK.findall(s) if not t.isspace()]
class Tr:
    def __init__(self, text, guard):
        self.guard, self.structs, self.fns, self.n = guard, {}, {}, 0
        self.lines = [re.sub(r'\s*//.*$', '', l) for l in text.split('\n')]
        for l in self.lines:
            m = re.match(r'struct (\w+) \{ (.*) \}$', l)
            if m: self.structs[m[1]] = [f.split(': ') for f in self.commas(m[2])]
            m = re.match(r'(?:closed )?fn (\w+)\((.*)\)(?: -> (.*?))? \{', l)
            if m: self.fns[m[1]] = ([p.split(': ') for p in self.commas(m[2])], m[3])
    def commas(self, s):
        out, d, b = [], 0, ''
        for c in s:
            if c in '<[(': d += 1
            if c in '>])': d -= 1
            if c == ',' and d == 0: out.append(b.strip()); b = ''
            else: b += c
        if b.strip(): out.append(b.strip())
        return out
    def empty(self, t):
        if t in ('str', 'String'): return '""'
        if t == 'int': return '0'
        if t[0] == '[' or t.startswith('List'): return '[]'
        return '%s(%s)' % (t, ', '.join('%s: %s' % (f, self.empty(x)) for f, x in self.structs[t]))
    # expression: tokens from i on; gives (text, i). pre: statements in front, need: lists that must not be empty
    def place(self, w, i, pre, need):
        s = w[i]; i += 1
        while i < len(w) and w[i] in ('.', '['):
            if w[i] == '.':
                if w[i + 1] == 'pop':
                    need.append(s); return s + '.pop().unwrap()', i + 4
                if w[i + 1] in ('push', 'clear'): return s, i
                s += '.' + w[i + 1]; i += 2
            elif w[i + 1] == '..': s += '[..]'; i += 3
            else:
                need.append(s)
                if w[i + 1] == '?':
                    self.n += 1; pre.append(('let i%d = pick(mut k, %s.len())' % (self.n, s), s)); s += '[i%d]' % self.n
                else: s += '[%s]' % w[i + 1]
                i += 3
        return s, i
    def expr(self, w, i, pre, need):
        t = w[i]
        if t == 'mut': s, i = self.place(w, i + 1, pre, need); return 'mut ' + s, i
        if t[0] == '"' or t.isdigit(): return t, i + 1
        if t == '[':
            parts, i = [], i + 1
            while w[i] != ']':
                if w[i] == ',': i += 1
                s, i = self.expr(w, i, pre, need); parts.append(s)
            return '[' + ', '.join(parts) + ']', i + 1
        if t == 'fmt': s, i = self.place(w, i + 2, pre, need); return 'f"{' + s + '}"', i + 1
        if i + 1 < len(w) and w[i + 1] == '{' and t in self.structs:
            parts, i = [], i + 2
            while w[i] != '}':
                if w[i] == ',': i += 1
                f = w[i]; s, i = self.expr(w, i + 2, pre, need); parts.append(f + ': ' + s)
            return t + '(' + ', '.join(parts) + ')', i + 1
        if i + 1 < len(w) and w[i + 1] == '(' and t in self.fns:
            parts, i = ['mut k', 'd + 1'], i + 2
            while w[i] != ')':
                if w[i] == ',': i += 1
                s, i = self.expr(w, i, pre, need); parts.append(s)
            return self.name(t) + '(' + ', '.join(parts) + ')', i + 1
        return self.place(w, i, pre, need)
    def name(self, f): return f if f != 'main' else 'start'
    def one(self, l):
        ind = l[:len(l) - len(l.lstrip())]; s = l.strip(); pre, need = [], []
        s = s.replace(' by address', '')
        if not s: return []
        if s in ('}', '} else {', 'break', 'continue', 'return', 'region {'): return [l]
        if s == 'while ? {': return [ind + 'while coin(mut k) {']
        if s == 'if ? {': return [ind + 'if coin(mut k) {']
        m = re.match(r'(let|mut) (\w+): (.*?) = (.*)$', s)
        if m:
            e, _ = self.expr(words(m[4]), 0, pre, need); head = '%s %s: %s = ' % (m[1], m[2], m[3])
            if self.guard and need: return self.guarded(ind, pre, need, '%s = %s' % (m[2], e), ['mut %s: %s = %s' % (m[2], m[3], self.empty(m[3]))])
            return [ind + p for p, _ in pre] + [ind + head + e]
        m = re.match(r'let (\w+) = mut (.*)$', s)
        if m:
            e, _ = self.place(words(m[2]), 0, pre, need)
            return [ind + p for p, _ in pre] + [ind + 'let %s = mut %s' % (m[1], e)]
        m = re.match(r'for (\w+) in (mut )?(.*) \{$', s)
        if m:
            e, _ = self.place(words(m[3]), 0, pre, need)
            return [ind + p for p, _ in pre] + [ind + 'for %s in %s%s {' % (m[1], m[2] or '', e)]
        w = words(s)
        if w[0] == 'return': e, _ = self.expr(w, 1, pre, need); body = 'return ' + e
        elif w[0] == 'print': e, _ = self.place(w, 2, pre, need); body = 'print(%s)' % e
        elif w[0] in self.fns: body, _ = self.expr(w, 0, pre, need)
        else:
            p, i = self.place(w, 0, pre, need)
            if w[i] == '.' and w[i + 1] == 'push': e, _ = self.expr(w, i + 3, pre, need); body = '%s.push(%s)' % (p, e)
            elif w[i] == '.': body = p + '.clear()'
            else: e, _ = self.expr(w, i + 1, pre, need); body = '%s %s %s' % (p, w[i], e)
        if w[0] in self.fns and self.fns[w[0]][1]: body = 'let _ = ' + body
        if self.guard and need: return self.guarded(ind, pre, need, body, [])
        return [ind + p for p, _ in pre] + [ind + body]
    # Random programs: a statement whose lists are empty is left out
    def guarded(self, ind, pre, need, body, first):
        out = [ind + f for f in first]; d = 0; done = set(); left = list(pre)
        for q in need:
            if q in done: continue
            done.add(q)
            out.append(ind + '    ' * d + 'if %s.len() > 0 {' % q); d += 1
            while left and left[0][1] == q: out.append(ind + '    ' * d + left.pop(0)[0])
        out += [ind + '    ' * d + p for p, _ in left] + [ind + '    ' * d + body]
        return out + [ind + '    ' * x + '}' for x in range(d - 1, -1, -1)]
    def program(self):
        out = []; ret = None
        for l in self.lines:
            if l.startswith('struct '): out.append(l); continue
            m = re.match(r'(?:closed )?fn (\w+)\((.*)\)(?: -> (.*?))? \{', l)
            if m:
                ret = m[3]
                out.append('fn %s(%s)%s {' % (self.name(m[1]), ', '.join(['mut k: int', 'd: int'] + ([m[2]] if m[2] else [])), ' -> ' + ret if ret else ''))
                # Programs of the bench call themselves without end
                out.append('    if d > 6 { return %s }' % (self.empty(ret) if ret else '')); continue
            if l == '}':
                if ret and not out[-1].startswith('    return'): out.append('    return ' + self.empty(ret))
                out.append('}'); continue
            out += self.one(l)
        return CHANCE + '\n'.join(out) + '\nfn main() { for i in 1..5 { mut k = i * 7919; start(mut k, 0) } }\n'

# ---- containers with raw memory: the same surroundings, sources only Rush has ----
NODE = 'struct Node { m: Map<str, List<String>>, d: Deque<String> }\nfn node() -> Node { mut n = Node(m: Map(), d: Deque()); n.m["a"] = ["ab", "abc"]; n.m["b"] = []; n.d.push_back("abcd"); n }\n'
def fresh(t, body): return 'fn fresh() -> %s { mut c: %s = %s(); %s; c }\n' % (t, t, t.split('<')[0], body)
SRC = {
  'map': ('Map<str, List<String>>', fresh('Map<str, List<String>>', 'c["a"] = ["ab", "abc"]; c["b"] = ["abcd"]; c["c"] = []'),
     [('value', 'Map<str, List<String>>', 'o'), ('element', 'List<String>', 'o["a"]'), ('run', '[String]', 'o["a"][..]'), ('text', 'str', 'o["b"][0][..]'), ('got', 'List<String>', 'o.get("a").unwrap()'), ('entries', 'List<(str, List<String>)>', 'o.iter().to_list()')],
     [('append', ['o["a"].push("x")', 'o["a"].push("y")', 'o["d"] = ["z"]']), ('element', ['o["a"][0] += "xy"', 'o["b"][0] += "zzz"']), ('put', ['o["a"] = ["q"]', 'o["a"][0] += "abc"']), ('clear', ['o.clear()', 'o["a"] = ["abcd", "a"]', 'o["b"] = ["w"]']),
      ('remove', ['mut m = o.remove("a").unwrap()', 'm.push("x")', 'print(m)', 'o["a"] = ["u", "v"]']), ('move', ['mut m = o', 'm["a"].push("x")', 'm["b"][0] += "abc"', 'print(m)', 'o = fresh()']),
      ('each', ['for (q, e) in mut o { e.push(q); e[0] += "ab" }']), ('grow', ['for i in 0..30 { o.insert(f"{i}", [f"{i}{i}"]) }', 'for i in 0..29 { o.remove(f"{i}") }']), ('entry', ['o.entry("a", []).push("x")', 'o.entry("n", ["new"]).push("y")']), ('call', ['alter(mut o)'])], 'o["a"].push("x"); o["b"][0] += "abc"; o["k"] = ["l"]'),
  'deque': ('Deque<List<String>>', fresh('Deque<List<String>>', 'c.push_back(["ab"]); c.push_back(["abc", "abcd"]); c.push_front(["a"])'),
     [('value', 'Deque<List<String>>', 'o'), ('element', 'List<String>', 'o[1]'), ('run', '[String]', 'o[2][..]'), ('text', 'str', 'o[1][0][..]'), ('front', 'List<String>', 'o.front().unwrap()')],
     [('append', ['o.push_back(["x"])', 'o.push_front(["y", "z"])', 'o.push_back(["w"])']), ('element', ['o[1].push("xy")', 'o[1][0] += "abc"']), ('put', ['o[1] = ["q"]', 'o[1][0] += "abc"']), ('clear', ['o.clear()', 'for i in 0..4 { o.push_back([f"{i}", "a"]) }']),
      ('pop', ['mut m = o.pop_front().unwrap()', 'm.push("x")', 'print(m)', 'o.push_back(["new"])']), ('move', ['mut m = o', 'm[1].push("x")', 'print(m)', 'o = fresh()']), ('each', ['for e in mut o { e.push("x"); e[0] += "ab" }']), ('round', ['for i in 0..20 { o.push_back([f"{i}"]); o.pop_front() }']), ('call', ['alter(mut o)'])], 'o[1].push("x"); o.push_back(["y"]); o[0][0] += "abc"'),
  'pool': ('Pool<List<String>>', fresh('Pool<List<String>>', 'c.insert(["ab", "abc"]); c.insert(["abcd"])') + 'fn at(o: Pool<List<String>>, n: int) -> Handle<List<String>> { mut i = n; for (h, _) in o { if i == 0 { return h }; i -= 1 }; panic("no element") }\n',
     [('value', 'Pool<List<String>>', 'o'), ('element', 'List<String>', 'o[at(o, 0)]'), ('run', '[String]', 'o[at(o, 0)][..]'), ('text', 'str', 'o[at(o, 1)][0][..]')],
     [('append', ['o.insert(["x"])', 'o.insert(["y", "z"])', 'o.insert(["w"])']), ('element', ['let h = at(o, 0)', 'o[h].push("xy")', 'o[h][0] += "abc"']), ('put', ['let h = at(o, 1)', 'o[h] = ["q"]', 'o[h][0] += "abc"']), ('remove', ['let h = at(o, 0)', 'mut m = o.remove(h).unwrap()', 'm.push("x")', 'print(m)', 'o.insert(["new", "n"])']),
      ('move', ['mut m = o', 'let h = at(m, 0)', 'm[h].push("x")', 'print(m)', 'o = fresh()']), ('each', ['for (_, e) in mut o { e.push("x"); e[0] += "ab" }']), ('call', ['alter(mut o)'])], 'let h = at(o, 0); o[h].push("x"); o.insert(["y"]); o[h][0] += "abc"'),
  'node': ('Node', NODE + 'fn fresh() -> Node { node() }\n',
     [('value', 'Node', 'o'), ('map', 'Map<str, List<String>>', 'o.m'), ('deque', 'Deque<String>', 'o.d'), ('element', 'List<String>', 'o.m["a"]'), ('text', 'str', 'o.d[0][..]')],
     [('append', ['o.m["a"].push("x")', 'o.d.push_back("y")', 'o.d.push_back("z")']), ('element', ['o.m["a"][0] += "xy"', 'o.d[0] += "abc"']), ('put', ['o.m = Map()', 'o.m["a"] = ["q", "r"]', 'o.d = Deque()', 'o.d.push_back("s")']), ('move', ['mut m = o', 'm.m["a"].push("x")', 'm.d[0] += "abc"', 'print(m)', 'o = fresh()']),
      ('part', ['mut m = o.m', 'm["a"].push("x")', 'print(m)', 'o.m = Map()', 'o.m["a"] = ["t"]']), ('call', ['alter(mut o)'])], 'o.m["a"].push("x"); o.d[0] += "abc"; o.m["k"] = ["l"]'),
  'nodes': ('List<Node>', NODE + 'fn fresh() -> List<Node> { [node(), node()] }\n',
     [('value', 'List<Node>', 'o'), ('element', 'Node', 'o[0]'), ('map', 'Map<str, List<String>>', 'o[0].m'), ('inner', 'List<String>', 'o[1].m["a"]'), ('run', '[Node]', 'o[..]')],
     [('append', ['o.push(node())', 'o[0].m["a"].push("x")']), ('element', ['o[0].m["a"][0] += "xy"', 'o[1].d[0] += "abc"']), ('put', ['o[0] = node()', 'o[0].d.push_back("s")']), ('pop', ['mut m = o.pop().unwrap()', 'm.m["a"].push("x")', 'print(m)', 'o.push(node())']), ('move', ['mut m = o', 'm[0].m["a"].push("x")', 'print(m)', 'o = fresh()']),
      ('each', ['for e in mut o { e.m["a"].push("x"); e.d[0] += "ab" }']), ('call', ['alter(mut o)'])], 'o[0].m["a"].push("x"); o[1].d[0] += "abc"; o.push(node())'),
}
def containers():
    import tables
    for k, (t, f, views, changes, alter) in SRC.items():
        for vn, vt, mk in views:
            tables.EMPTY[vt] = {'str': '""', 'Node': 'node()', 'Map<str, List<String>>': 'Map()', 'Deque<String>': 'Deque()'}.get(vt, '[]' if vt[0] == '[' or vt.startswith('List') else vt.split('<')[0] + '()')
            for cn, ch in changes:
                for x, (g, main) in tables.around(t, 'fresh()', vt, mk, ch).items():
                    s = f + ('fn alter(mut o: %s) { %s }\n' % (t, alter) if cn == 'call' else '') + g + 'fn main() {\n' + '\n'.join('    ' + l for l in main) + '\n}\n'
                    if re.search(r'\b(task|spawn|scope|join|par)\b', s): continue
                    # What Rush writes in another way
                    s = re.sub(r'C \{ v: (.*?), n: 1 \}', r'C(v: \1, n: 1)', s).replace('closed fn', 'fn').replace('List<str> = []\n', 'List<str> = []\n')
                    # Decisions: the functions of the surroundings get the state too
                    names = re.findall(r'^fn (go|look|work)\(', s, re.M)
                    for n in set(names): s = re.sub(r'\bfn %s\(\)' % n, 'fn %s(mut k: int)' % n, s); s = re.sub(r'\bfn %s\((?!mut k)' % n, 'fn %s(mut k: int, ' % n, s); s = re.sub(r'(?<!fn )\b%s\(\)' % n, '%s(mut k)' % n, s); s = re.sub(r'(?<!fn )\b%s\((?!mut k)' % n, '%s(mut k, ' % n, s)
                    s = s.replace('while ? {', 'while coin(mut k) {').replace('if ? {', 'if coin(mut k) {').replace('fn main() {', 'fn start(mut k: int) {')
                    yield '%s, %s, %s, %s' % (k, vn, cn, x), CHANCE + s + 'fn main() { for i in 1..5 { mut k = i * 7919; start(mut k) } }\n'

def blocks(text):
    for b in re.split(r'^# ', text, flags=re.M)[1:]:
        t, _, p = b.partition('\n'); yield t, p.strip('\n')
def programs(a):
    if a[0] == 'files':
        for l in open(a[1]): yield l.strip().replace(top + '/', ''), open(l.strip()).read()
        return
    if a[0] == 'containers':
        i, n = (int(x) for x in a[1].split('/')); yield from list(containers())[i::n]; return
    if a[0] == 'tables':
        text = subprocess.run([sys.executable, here + '/tables.py', a[1]], capture_output=True, text=True).stdout; got = blocks(text)
    else:
        got = ((str(s), subprocess.run([MODEL, 'show', str(s)], capture_output=True, text=True).stdout.rstrip('\n')) for s in range(int(a[1]), int(a[1]) + int(a[2])))
    for t, p in got:
        if re.search(r'\b(task|spawn|scope|join|par)\b', p): continue
        try: yield t, Tr(p, a[0] == 'random').program()
        except (IndexError, KeyError) as e: yield t, 'not translated: %r' % e

def main():
    a = [x for x in sys.argv[1:] if x != '-k']; keep = '-k' in sys.argv
    t = tempfile.mkdtemp(); os.mkdir(t + '/std'); shutil.copytree(top + '/std/core', t + '/std/core')
    lib = sorted('std/core/' + os.path.basename(f) for f in glob.glob(t + '/std/core/*.rush'))
    if keep: shutil.rmtree(top + '/build/whole', True); os.makedirs(top + '/build/whole')
    def run(c):
        try: r = subprocess.run(c, cwd=t, stdin=subprocess.DEVNULL, capture_output=True, timeout=60); return r.returncode, r.stdout + r.stderr
        except subprocess.TimeoutExpired: return -1, b'too slow'
    def one(x):
        i, (title, src) = x; f = '%s/p%d' % (t, i); open(f + '.rush', 'w').write(src); outs = []
        for m in ('-c', '-m'):
            r = subprocess.run([RUSHC] + [m] * (m == '-m') + lib + [f + '.rush'], cwd=t, stdin=subprocess.DEVNULL, capture_output=True)
            if r.returncode: outs.append(('no', r.stderr)); continue
            open(f + '.rir', 'wb').write(r.stdout); st, o = run([INTERP, 'run', f + '.rir', '--strict']); outs.append((b'= 0' in o[-8:], o))
        if RUSH and (outs[0][0] != 'no' or a[0] == 'files'):
            env = dict(os.environ, RUSH_MEMORY_MB='512')
            for m in ('--copies', '-m'):
                r = subprocess.run(['perl', '-e', 'alarm 60; exec @ARGV', RUSH, 'build', m, f + '.rush', '-o', f + '.bin'], cwd=t, stdin=subprocess.DEVNULL, capture_output=True)
                if r.returncode: outs.append(('no', r.stderr)); continue
                q = subprocess.run(['perl', '-e', 'alarm 20; exec @ARGV', f + '.bin'], cwd=t, stdin=subprocess.DEVNULL, capture_output=True, env=env); outs.append((q.returncode == 0, q.stdout + b'status %d' % q.returncode))
        for e in ('.rush', '.rir', '.bin'):
            if os.path.exists(f + e): os.remove(f + e)
        return title, src, outs
    c = collections.Counter(); why = collections.Counter(); shown = 0
    with cf.ThreadPoolExecutor(2) as ex:
        for title, src, outs in ex.map(one, enumerate(programs(a))):
            x, y = outs[:2]
            if len(outs) == 4:
                p, q = outs[2:]
                plain = x[1].decode(errors='replace').rsplit('\n= 0', 1)[0].strip() if x[0] is True else None
                clean = lambda o: o[1].decode(errors='replace').rsplit('status', 1)[0].strip()
                if p[0] == 'no' or q[0] == 'no': n = 'not built' if p[0] == q[0] else 'BUILT DIFFERENTLY'
                elif p[1] != q[1]: n = 'NATIVE DIFFERENT'
                elif plain is not None and clean(q) != plain: n = 'NATIVE NOT AS INTERPRETED'
                else: n = 'native same'
                c[n] += 1
                if n == 'not built': why[p[1].decode(errors='replace').split('\n')[0][:110]] += 1
                elif n != 'native same':
                    shown += 1
                    if shown <= 12: print('%s: %s\n   interpreted ...%r\n   copies ...%r\n   -m ...%r' % (title, n, (plain or '')[-90:], p[1][-110:], q[1][-110:]), flush=True)
                    if keep: open('%s/build/whole/%s.rush' % (top, re.sub(r'\W+', '_', title)), 'w').write('// ' + title + '\n' + src)
            if x[0] == 'no' and y[0] == 'no': c['not compiled'] += 1; why[x[1].decode(errors='replace').split('\n')[0][:110]] += 1; continue
            if x[0] == 'no' or y[0] == 'no' or x[1] != y[1]: k = 'DIFFERENT'
            else: k = 'same' if x[0] else 'same, ends early'
            c[k] += 1
            if k == 'DIFFERENT':
                shown += 1
                if shown <= 12: print('%s: %s' % (title, k)); print('   -c ' + x[1].decode(errors='replace')[-160:].replace('\n', '\n      ')); print('   -m ' + y[1].decode(errors='replace')[:200].replace('\n', '\n      '), flush=True)
                if keep: open('%s/build/whole/%s.rush' % (top, re.sub(r'\W+', '_', title)), 'w').write('// ' + title + '\n' + src)
    shutil.rmtree(t)
    for w, n in why.most_common(6): print('   %d times: %s' % (n, w))
    print('whole programs: ' + ', '.join('%d %s' % (n, k) for k, n in sorted(c.items())))
    sys.exit(1 if [k for k in c if k.isupper()] or not c['same'] else 0)
main()
