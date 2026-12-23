#!/usr/bin/env python3
"""mklib.py OUT: writes the library as spec/api declares it, for tests of the checker: every function has a body that ends the task, the names of
aliases.txt stand at the functions, effects and the marks of the language are added. What the language is made of (traits, sequences, options)
stands in tests/check/lib/std/core and is not generated."""
import os, re, sys
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
API = ROOT + '/spec/api'
OUT = sys.argv[1]

# Written by hand in tests/check/lib/std/core, because the checker needs their inside
HAND = {'print', 'eprint', 'panic', 'min', 'max', 'swap', 'size_of', 'align_of', 'fields_of', 'variants_of', 'embed', 'embed_text',
        'Eq', 'Ord', 'Hash', 'Show', 'Copy', 'Default', 'From', 'Add', 'Neg', 'Index', 'Seq', 'Iter', 'Order', 'Ordering', 'Reverse', 'Hasher',
        'Option', 'Result', 'Error', 'ErrorKind', 'Field', 'Variant', 'Partial', 'PI', 'TAU', 'E', 'Chain', '[T]'}
LANG = {'Task': 'task', 'Channel': 'channel', 'Mutex': 'mutex', 'Atomic': 'atomic', 'Once': 'once', 'Tensor': 'tensor', 'Json': 'json', 'Template': 'template', 'Value': 'value'}
# Containers: what they are for the language, their parts, the traits that the syntax asks for
CORE = {
    'List': ('list', 'pub struct List<T> { data: Ptr<T> = Ptr.empty<T>(), n: int = 0 }', 'Seq<T>'),
    'Map': ('map', 'pub struct Map<K, V> { keys: List<K> = [], values: List<V> = [] }', 'Seq<(K, V)> Index<K, V>'),
    'Set': ('set', 'pub struct Set<T> { keys: List<T> = [] }', 'Seq<T>'),
    'String': ('string', 'pub struct String { data: List<u8> = [] }', ''),
    'SortedMap': ('', 'pub struct SortedMap<K, V> { keys: List<K> = [], values: List<V> = [] }', 'Seq<(K, V)> Index<K, V>'),
    'SortedSet': ('', 'pub struct SortedSet<T> { keys: List<T> = [] }', 'Seq<T>'),
    'Deque': ('', 'pub struct Deque<T> { items: List<T> = [] }', 'Seq<T> Index<int, T>'),
    'MinHeap': ('', 'pub struct MinHeap<T> { items: List<T> = [] }', ''),
    'MaxHeap': ('', 'pub struct MaxHeap<T> { items: List<T> = [] }', ''),
    'Pool': ('', 'pub struct Pool<T> { items: List<T> = [] }\npub struct Handle<T> { n: int }', 'Index<Handle<T>, T>'),
}
PARS = {'Map': 'K, V', 'SortedMap': 'K, V'}
# What the declarations say only in a comment
MORE = {'Vec2': 'ZERO ONE X Y', 'Vec3': 'ZERO ONE X Y Z', 'Vec4': 'ZERO ONE X Y Z W', 'Color': 'WHITE BLACK GRAY RED GREEN BLUE'}
WAITS = {'Task.join', 'Channel.send', 'Channel.recv', 'Mutex.lock', 'sync.lock_both', 'task.join', 'proc.run', 'Child.wait'}
SHARED = {'Channel', 'Mutex', 'Atomic', 'Once'}


def strip(line):
    """Without its comment; // inside of a text stays"""
    out, i, q = '', 0, ''
    while i < len(line):
        c = line[i]
        if q:
            out += c
            if c == '\\' and q == '"': out += line[i + 1]; i += 1
            elif c == q: q = ''
        elif c == '"': q = c; out += c
        elif c == "'" and re.match(r"'(\\.|[^\\])'", line[i:]): m = re.match(r"'(\\.|[^\\])'", line[i:]); out += m.group(0); i += len(m.group(0)) - 1
        elif line.startswith('//', i): break
        else: out += c
        i += 1
    return out.rstrip()


def close(s, i):
    """Behind the bracket that closes the one at i"""
    pairs, stack, q = {')': '(', ']': '[', '}': '{'}, [], ''
    while i < len(s):
        c = s[i]
        if q:
            if c == '\\': i += 1
            elif c == q: q = ''
        elif c == '"': q = c
        elif c == "'" and re.match(r"'(\\.|[^\\])'", s[i:]): i += len(re.match(r"'(\\.|[^\\])'", s[i:]).group(0)) - 1
        elif c in '([{': stack.append(c)
        elif c in ')]}':
            stack.pop()
            if not stack: return i + 1
        i += 1
    raise SystemExit('a bracket stays open: ' + s[:80])


def split(s, sep=','):
    out, i, last = [], 0, 0
    while i < len(s):
        if s[i] in '([{': i = close(s, i); continue
        if s[i] == '"': i = s.index('"', i + 1) + 1; continue
        if s[i] == '<' : # type arguments
            depth, j = 1, i + 1
            while j < len(s) and depth:
                if s[j] == '<': depth += 1
                elif s[j] == '>' and s[j - 1] != '-': depth -= 1
                j += 1
            i = j; continue
        if s[i] == sep: out.append(s[last:i].strip()); last = i + 1
        i += 1
    if s[last:].strip(): out.append(s[last:].strip())
    return out


def functions(s):
    """The declarations of functions in s, each to the beginning of the next one"""
    at = [m.start() for m in re.finditer(r'\bfn [a-z_]\w*', s)]
    out, depth_end = [], 0
    for m in at:
        if m < depth_end: continue
        p = s.index('(', s.index('fn', m) + 3)
        depth_end = close(s, p)
        out.append(m)
    return [s[a:b].strip() for a, b in zip(out, out[1:] + [len(s)])]


aliases = {}
for l in open(API + '/aliases.txt'):
    l = l.strip()
    if not l or l[0] == '#' or ':' not in l: continue
    k, _, rest = l.partition(':')
    aliases[k] = rest.split()


def effects(module, owner, name, sig):
    """`uses …` of a function; the comments of the modules say it for people"""
    who = (owner or module) + '.' + name
    pars = re.findall(r'(\w+):', sig[sig.index('('):close(sig, sig.index('('))])
    if module == 'time': return 'time' if name in ('now', 'sleep', 'zone', 'local_zone') or name == 'elapsed' else ''
    if module == 'fs' and not owner:
        if name in ('copy', 'rename'): return 'fs.read(from), fs.write(to)'
        if name in ('write_text', 'write_bytes', 'append_text', 'append_bytes', 'remove', 'create_dir', 'create'): return 'fs.write(path)'
        if name == 'temp_dir': return 'fs.write'
        return 'fs.read(path)'
    if module == 'sql' and name == 'open' and not owner: return 'fs.read(path), fs.write(path)'
    if module == 'env' and name in ('get', 'secret'): return 'env(name)'
    if module == 'term' and not owner: return 'term'
    if module == 'log': return 'term'
    if module == 'proc' and not owner: return 'proc(program)' + (', waits' if name == 'run' else '')
    if module == 'entropy': return 'entropy'
    if module == 'net' and name == 'connect': return 'net(host, port)'
    if module == 'net' and name == 'listen': return 'listen(addr)'
    if module == 'http' and not owner:
        if name in ('get', 'post'): return 'net(url)'
        if name == 'send': return 'net'
        if name == 'serve': return 'listen(addr), term, waits'
    if module == 'gpu' and name != 'keep': return 'gpu'
    if module == 'window' and not owner: return 'term'
    out = []
    if owner in SHARED or module == 'sync': out.append('shared')
    if who in WAITS or module == 'task' and name == 'yield_now': out.append('waits')
    return ', '.join(out)


def write_fn(s, module, owner, pub=True, body=True, eff=True):
    s = re.sub(r'\s+', ' ', s).strip()
    s = re.sub(r'<(\w+) = \w+>', r'<\1>', s)          # the parser does not read defaults of type parameters yet
    name = re.match(r'fn (\w+)', s).group(1)
    after = s[close(s, s.index('(', 3 + len(name))):]
    quiet = '->' not in after and '!' not in after
    e = effects(module, owner, name, s) if eff else ''
    keys = [(owner or module) + '.' + name]
    al = [a for k in keys for a in aliases.get(k, [])]
    mark = '@alias(' + ', '.join(f'"{a}"' for a in al) + ') ' if al and pub else ''
    if name in ('lock', 'lock_both'): mark += '@no_wait '
    words = s
    if e:
        m = re.search(r' (noalloc|notrap|total)$', s)
        words = f'{s} uses {e}'
    if not body: return words
    return mark + ('pub ' if pub else '') + words + (' { }' if quiet else ' { panic("") }')


def fields(s):
    return ', '.join('pub ' + x if re.match(r'\w+:', x) else x for x in split(s))


def items(text):
    i = 0
    while True:
        m = re.compile(r'\s*(const|type|struct|enum|trait|impl|fn)\b').match(text, i)
        if not m:
            if text[i:].strip(): raise SystemExit('what is this: ' + text[i:i + 100])
            return
        k, a = m.group(1), m.start(1)
        if k in ('const', 'type'): b = text.index('\n', a)
        elif k == 'fn':
            b = text.index('\n', close(text, text.index('(', a)))
            two = text.find('  fn ', a, b)
            if two >= 0: b = two
        else:
            b = text.index('\n', a)
            brace = text.find('{', a, b)
            paren = text.find('(', a, b) if k == 'struct' else -1
            if brace >= 0: b = close(text, brace)
            elif paren >= 0: b = close(text, paren)
        yield k, text[a:b].strip()
        i = b


modules, now = {}, None
for n in sorted(os.listdir(API)):
    if not n.endswith('.rush'): continue
    for l in open(f'{API}/{n}'):
        m = re.match(r'// module ([\w.]+): layer', l)
        if m: now = m.group(1); modules.setdefault(now, ''); continue
        if now: modules[now] += strip(l) + '\n'


def head(s):
    """impl<T> List<T> -> List"""
    s = re.sub(r'^impl\s*(<[^{]*?>\s+)?', '', s) if s.startswith('impl') else s
    return s


def write_module(module, text):
    out = [f'//! Module {module} of the library, written by tests/check/mklib.py from spec/api']
    if module == 'core': out.append('@lang("tensor") pub struct Tensor<T, s> { items: List<T>, pub shape: Shape<s> }')
    for k, s in items(text):
        if k == 'fn':
            name = re.match(r'fn (\w+)', s).group(1)
            if module == 'core' and name in HAND: continue
            out.append(write_fn(s, module, None)); continue
        if k in ('const', 'type'):
            name = re.match(r'\w+ (\w+)', s).group(1)
            if module == 'core' and name in HAND: continue
            out.append('pub ' + s); continue
        name = re.match(r'\w+\s*(?:<[^{]*?>\s+)?(\[T\]|\w+)', s).group(1)
        if k in ('struct', 'enum', 'trait'):
            if name in HAND: continue
            lang = f'@lang("{LANG[name]}") ' if name in LANG else ''
            if k == 'trait':
                b = s.index('{')
                out.append(f'pub {s[:b]}{{ ' + '\n'.join(write_fn(f, module, name, False, False, False) for f in functions(s[b + 1:-1])) + ' }'); continue
            if k == 'enum':
                out.append(f'{lang}pub {s}'); continue
            if '{' in s:
                b = s.index('{')
                hidden = name in SHARED
                inner = s[b + 1:-1].strip() if hidden else fields(s[b + 1:-1])
                out.append(f'{lang}pub {s[:b]}{{ {inner} }}')
                if hidden and name != 'Channel':
                    par = re.search(r'<.*>', s[:b]).group(0)
                    arg = split(s[b + 1:-1])[0]
                    out.append(f'impl{par} {name}{par} {{ pub fn new({arg}) -> {name}{par} uses shared {{ panic("") }} }}')
                if name in MORE: out.append(f'impl {name} {{\n' + '\n'.join(f'    pub const {c}: {name} = {name}(' + ', '.join('0' for x in split(s[b + 1:-1])) + ')' for c in MORE[name].split()) + '\n}')
            elif '(' in s:
                b = s.index('(')
                out.append(f'pub {s[:b]}(' + ', '.join('pub ' + x for x in split(s[b + 1:-1])) + ')')
            else:
                par = re.search(r'<(.*)>', s)
                field = 'hidden: int = 0' if not par or par.group(1)[0].islower() else f'hidden: {split(par.group(1))[0]}? = None'
                out.append(f'{lang}pub {s} {{ {field} }}')
            continue
        # impl
        b = s.index('{')
        fs = functions(s[b + 1:-1])
        of = re.match(r'impl\s*(<(?:[^<>]|<[^<>]*>)*>\s+)?(.*)', s[:b].strip()).group(2)
        if ' for ' in of:
            if module == 'core' and of.startswith('Writer'): pass
            out.append(s[:b] + '{\n' + '\n'.join('    ' + write_fn(f, module, None, False, True, False) for f in fs) + '\n}'); continue
        owner = re.match(r'(\[T\]|\w+)', of).group(1)
        if module == 'core' and owner in HAND: continue
        real = owner
        if owner == 'T': real = {'Num': 'Num', 'Int': 'Int', 'Float': 'Float'}[re.search(r'T: (\w+)', s[:b]).group(1)]
        if module == 'core' and owner in CORE:
            lang, decl, traits = CORE.pop(owner)
            out.append((f'@lang("{lang}") ' if lang else '') + decl)
            p = PARS.get(owner, 'T')
            for t in split(traits.replace('> ', '>|').replace('|', ','), ',') if traits else []:
                if t.startswith('Seq'): out.append(f'impl<{p}> {t} for {owner}<{p}> {{ fn len(self) -> int {{ 0 }} fn at(self, i: int) -> {t[4:-1]} {{ panic("") }} }}')
                else:
                    key, val = split(t[6:-1])
                    out.append(f'impl<{p}> {t} for {owner}<{p}> {{ fn index(self, k: {key}) -> {val} {{ panic("") }} }}')
                    out.append(f'impl<{p}> IndexMut<{key}, {val}> for {owner}<{p}> {{ fn index_mut(mut self, k: {key}) -> mut {val} {{ panic("") }} }}')
        out.append(s[:b] + '{\n' + '\n'.join('    ' + write_fn(f, module, real) for f in fs) + '\n}')
    return '\n'.join(out) + '\n'


for m, t in modules.items():
    t = write_module(m, t)
    path = f'{OUT}/std/{m.replace(".", "/")}.rush' if m != 'core' else f'{OUT}/std/core/api.rush'
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, 'w').write(t)
