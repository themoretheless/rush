# Programs from tables instead of chance: every way to make a view or a second name of something x every way to change, move, clear or
# end its owner x every surrounding. Written in the language of the test bench; the machine knows the expected values, since it also runs
# each program with values that nobody shares.
#   tables.py [PART/PARTS] > programs.txt ; model table programs.txt
import sys

# source: type, first value, a second value, a part that can be changed
SRC = {
  'text':   ('String', '"abcd"', '"ab"'),
  'texts':  ('List<String>', '["ab", "abc"]', '["abcd"]'),
  'ints':   ('List<int>', '[1, 2, 3]', '[4]'),
  'pair':   ('P', 'P { a: "abcd", b: ["ab", "abc"] }', 'P { a: "a", b: ["ab"] }'),
  'nested': ('List<List<String>>', '[["ab"], ["abc", "abcd"]]', '[["a"]]'),
  'pairs':  ('List<P>', '[P { a: "ab", b: ["abc"] }, P { a: "abc", b: [] }]', '[P { a: "a", b: ["a"] }]'),
}
STRUCTS = 'struct P { a: String, b: List<String> }\nstruct V { v: str, n: int }\nstruct R { v: [String], n: int }\nstruct O { t: String, v: str }\n'
EMPTY = {'str': '""', 'String': '""', '[String]': '[]', '[int]': '[]', 'List<String>': '[]', 'List<int>': '[]', 'P': 'P { a: "", b: [] }', '[P]': '[]', 'List<P>': '[]',
         'List<List<String>>': '[]', '[List<String>]': '[]', 'V': 'V { v: "", n: 0 }', 'R': 'R { v: [], n: 0 }', 'O': 'O { t: "a", v: "" }', 'List<str>': '[]'}
# views: name, type, expression, functions it needs
def head(t, path): return 'fn head(x: %s) -> str {\n    return x%s[..]\n}\n' % (t, path)
def same(t): return 'fn same(x: %s) -> %s {\n    return x\n}\n' % (t, t)
VIEW = {
  'text': [('view', 'str', 'o[..]', ''), ('value', 'String', 'o', ''), ('held', 'V', 'V { v: o[..], n: 1 }', ''), ('both', 'O', 'O { t: o, v: o[..] }', ''), ('list', 'List<str>', '[o[..]]', ''),
           ('called', 'str', 'head(o)', head('String', '')), ('through', 'String', 'same(o)', same('String')), ('dyn', 'str', 'head(o)', 'closed ' + head('String', ''))],
  'texts': [('run', '[String]', 'o[..]', ''), ('value', 'List<String>', 'o', ''), ('element', 'String', 'o[0]', ''), ('text', 'str', 'o[0][..]', ''), ('held', 'R', 'R { v: o[..], n: 1 }', ''),
            ('list', 'List<str>', '[o[0][..], o[?][..]]', ''), ('some', 'List<String>', '[o[0], o[0]]', ''), ('called', 'str', 'head(o)', head('List<String>', '[0]')), ('dyn', 'str', 'head(o)', 'closed ' + head('List<String>', '[0]')), ('through', 'List<String>', 'same(o)', same('List<String>'))],
  'ints': [('run', '[int]', 'o[..]', ''), ('value', 'List<int>', 'o', ''), ('through', 'List<int>', 'same(o)', same('List<int>'))],
  'pair': [('field', 'String', 'o.a', ''), ('text', 'str', 'o.a[..]', ''), ('run', '[String]', 'o.b[..]', ''), ('value', 'P', 'o', ''), ('deep', 'str', 'o.b[0][..]', ''), ('mixed', 'P', 'P { a: o.b[0], b: o.b }', ''),
           ('called', 'str', 'head(o)', head('P', '.b[0]')), ('dyn', 'str', 'head(o)', 'closed ' + head('P', '.a'))],
  'nested': [('run', '[List<String>]', 'o[..]', ''), ('value', 'List<List<String>>', 'o', ''), ('element', 'List<String>', 'o[0]', ''), ('inner', '[String]', 'o[0][..]', ''), ('text', 'str', 'o[1][0][..]', ''), ('called', 'str', 'head(o)', head('List<List<String>>', '[?][0]'))],
  'pairs': [('run', '[P]', 'o[..]', ''), ('value', 'List<P>', 'o', ''), ('element', 'P', 'o[0]', ''), ('field', 'String', 'o[0].a', ''), ('text', 'str', 'o[0].a[..]', ''), ('inner', '[String]', 'o[0].b[..]', '')],
}
# changes of o: name, lines, functions
def fn(name, t, body): return 'fn %s(mut o: %s) {\n%s}\n' % (name, t, ''.join('    %s\n' % l for l in body))
CHANGE = {
  'text': [('append', ['o += "abc"']), ('set', ['o = "ab"', 'o += "abcd"']), ('move', ['mut m: String = o', 'm += "abc"', 'print(m)', 'o = "abc"']), ('away', ['mut ms: List<String> = [o]', 'ms[0] += "ab"', 'print(ms)', 'ms.clear()', 'o = "a"']),
           ('alias', ['let p = mut o', 'p += "abc"', 'p = "ab"', 'p += "abc"'])],
  'texts': [('append', ['o.push("abcd")', 'o.push("a")']), ('element', ['o[0] += "abc"']), ('put', ['o[0] = "abcd"', 'o[0] += "ab"']), ('clear', ['o.clear()', 'o.push("abcd")']), ('set', ['o = ["a", "abcd"]', 'o[0] += "abc"']),
            ('pop', ['mut m: String = o.pop()', 'm += "abc"', 'print(m)', 'o.push("abcd")']), ('move', ['mut m: List<String> = o', 'm[0] += "abc"', 'm.push("a")', 'print(m)', 'o = ["ab", "ab"]']),
            ('each', ['for e in mut o {', '    e += "abc"', '}']), ('alias', ['let p = mut o[0]', 'p += "abc"', 'p = "abcd"']), ('swap', ['mut m: String = o[0]', 'o[0] = o[?]', 'o[?] = m', 'o[0] += "ab"'])],
  'ints': [('append', ['o.push(7)', 'o.push(8)']), ('element', ['o[0] += 1']), ('clear', ['o.clear()', 'o.push(9)']), ('set', ['o = [5, 6]', 'o[0] += 1']), ('move', ['mut m: List<int> = o', 'm[0] += 1', 'm.push(3)', 'print(m)', 'o = [1, 1]']), ('each', ['for e in mut o {', '    e += 1', '}'])],
  'pair': [('append', ['o.a += "abc"', 'o.b.push("ab")']), ('element', ['o.b[0] += "abc"']), ('put', ['o.a = "ab"', 'o.a += "abc"', 'o.b = ["abc"]']), ('set', ['o = P { a: "ab", b: ["abcd"] }', 'o.a += "abc"']), ('clear', ['o.b.clear()', 'o.b.push("abcd")']),
           ('move', ['mut m: P = o', 'm.a += "abc"', 'm.b.push("a")', 'print(m)', 'o = P { a: "a", b: ["a"] }']), ('part', ['mut m: List<String> = o.b', 'm[0] += "abc"', 'print(m)', 'o.b = ["ab"]']), ('alias', ['let p = mut o.b', 'p.push("abcd")', 'p[0] += "ab"'])],
  'nested': [('append', ['o.push(["abcd"])']), ('inner', ['o[0].push("abcd")', 'o[1][0] += "ab"']), ('clear', ['o.clear()', 'o.push(["ab"])', 'o.push(["ab"])']), ('pop', ['mut m: List<String> = o.pop()', 'm.push("abc")', 'print(m)', 'o.push(["a"])']),
             ('move', ['mut m: List<List<String>> = o', 'm[0].push("abc")', 'print(m)', 'o = [["a"], ["ab"]]']), ('each', ['for e in mut o {', '    e.push("abc")', '    e[0] += "ab"', '}'])],
  'pairs': [('append', ['o.push(P { a: "abc", b: [] })']), ('field', ['o[0].a += "abc"', 'o[0].b.push("ab")']), ('put', ['o[0] = P { a: "ab", b: [] }', 'o[0].a += "abc"']), ('pop', ['mut m: P = o.pop()', 'm.a += "abc"', 'print(m)', 'o.push(P { a: "ab", b: ["ab"] })']),
            ('each', ['for e in mut o {', '    e.a += "abc"', '}']), ('clear', ['o.clear()', 'o.push(P { a: "abcd", b: ["a"] })'])],
}
for k in SRC:
    t = SRC[k][0]
    CHANGE[k] = [(n, c, '') for n, c in CHANGE[k]]
    first = CHANGE[k][0][1]
    CHANGE[k].append(('call', ['alter(mut o)'], fn('alter', t, first)))
    CHANGE[k].append(('dyncall', ['alter(mut o)'], 'closed ' + fn('alter', t, first)))
    CHANGE[k].append(('renew', ['alter(mut o)'], fn('alter', t, ['o = ' + SRC[k][2]] + first)))
    CHANGE[k].append(('taken', ['eat(o)', 'o = ' + SRC[k][2]], 'fn eat(x: %s) {\n    mut o: %s = x\n%s    print(o)\n}\n' % (t, t, ''.join('    %s\n' % l for l in first))))
def ind(lines, n=1): return ['    ' * n + l for l in lines]
# surroundings: t type of o, i its first value, vt type of the view, mk makes it, ch changes o. Gives (functions, lines of main)
def around(t, i, vt, mk, ch):
    o, e = 'mut o: %s = %s' % (t, i), EMPTY[vt]
    let, mut, put, show = 'let v: %s = %s' % (vt, mk), 'mut v: %s = %s' % (vt, e), 'v = ' + mk, 'print(v)'
    rd = 'fn look(v: %s) {\n    print(v)\n}\n' % vt
    chf = 'fn work(mut o: %s) {\n%s\n}\n' % (t, '\n'.join(ind(ch)))
    ws = 'mut ws: List<String> = ["ab", "abc", "abcd"]'
    return {
      'straight': ('', [o, let] + ch + [show, 'print(o)']),
      'before': ('', [o, let, show] + ch + ['print(o)']),
      'branch': ('', [o, let, 'if ? {'] + ind(ch) + ['}', show, 'print(o)']),
      'one path': ('', [o, mut, 'if ? {', '    ' + put, '}'] + ch + [show, 'print(o)']),
      'rounds': ('', [o, mut, 'while ? {', '    ' + show, '    ' + put] + ind(ch) + ['}', show, 'print(o)']),
      'around': ('', [o, let, 'while ? {'] + ind(ch) + ['    ' + show, '}', show, 'print(o)']),
      'exits': ('', [o, mut, 'while ? {', '    ' + put, '    if ? {'] + ind(ch, 2) + ['        break', '    }', '    ' + show, '    if ? {', '        continue', '    }'] + ind(ch) + ['}', show, 'print(o)']),
      'returns': ('fn go(mut o: %s) -> %s {\n    %s\n%s\n    if ? {\n        return v\n    }\n%s\n    return v\n}\n' % (t, vt, let, '\n'.join(ind(ch)), '\n'.join(ind(ch))), [o, 'let v: %s = go(mut o)' % vt] + ch + [show, 'print(o)']),
      'leaves': ('fn go() -> %s {\n    %s\n    %s\n%s\n    return v\n}\n' % (vt, o, let, '\n'.join(ind(ch))), ['mut l: List<%s> = []' % vt, 'while ? {', '    l.push(go())', '}', 'print(l)']),
      'inside': ('fn go(mut o: %s, v: %s) {\n%s\n    print(v)\n}\n' % (t, vt, '\n'.join(ind(ch))), [o, let, 'go(mut o, v)', show, 'go(mut o, %s)' % mk, show, 'print(o)']),
      'dyn': ('closed fn go(mut o: %s, v: %s) {\n%s\n    print(v)\n}\n' % (t, vt, '\n'.join(ind(ch))), [o, let, 'go(mut o, v)', show, 'print(o)']),
      'closure': ('struct C { v: %s, n: int }\nclosed fn go(c: C) {\n    print(c.v)\n}\n' % vt, [o, 'let c: C = C { v: %s, n: 1 }' % mk] + ch + ['go(c)'] + ch + ['go(c)', 'print(o)']),
      'stored': ('', [o, 'mut l: List<%s> = []' % vt, 'while ? {', '    l.push(%s)' % mk] + ind(ch) + ['}', 'print(l)', 'print(o)']),
      'ends': ('', [mut, 'while ? {', '    ' + o, '    ' + put] + ind(ch) + ['}', show]),
      'region': ('', [mut, 'region {', '    ' + o, '    ' + put] + ind(ch) + ['}', show]),
      'task reads': (rd, [o, let, 'task t = look(v)'] + ch + [show, 'join t', 'print(o)']),
      'task changes': (chf, [o, let, 'task t = work(mut o)', show, 'join t', show, 'print(o)']),
      'two tasks': (rd + chf, [o, let, 'task a = look(v)', 'task b = work(mut o)', 'join a', 'join b', show, 'print(o)']),
      'two tasks 2': (rd + chf, [o, let, 'scope {', '    spawn work(mut o)', '    spawn look(v)', '}', show, 'print(o)']),
      'tasks of rounds': (rd, [o, 'scope {', '    while ? {', '        ' + let, '        spawn look(v)'] + ind(ch, 2) + ['    }', '}', 'print(o)']),
      'result of a task': ('fn go(o: %s) -> %s {\n    return %s\n}\n' % (t, vt, mk) , [o, 'mut v: %s = %s' % (vt, e), 'task t = go(o)'] + ch + ['v = join t'] + ch + [show, 'print(o)']),
      'par reads': ('', [o, let] + ch + [ws, 'par for w in mut ws {', '    print(v)', '    w += "ab"', '}'] + ch + [show, 'print(ws)']),
      'par between': ('', [o, let, ws, 'par for w in mut ws {', '    print(v)', '    w = "abc"', '    w += "ab"', '}'] + ch + [show, 'print(ws)']),
      'par inside': ('', [ws, 'par for w in mut ws {', '    ' + o, '    ' + let] + ind(ch) + ['    print(v)', '    print(o)', '    w += "ab"', '}', 'print(ws)']),
    }
# The rounds of a parallel loop change the owner while others read the view that was made before
ROUND = {'texts': [['e += "abcd"'], ['e = "abc"', 'e += "ab"']], 'nested': [['e.push("ab")'], ['e[0] += "abc"'], ['e = ["a"]']], 'pairs': [['e.a += "abc"'], ['e.b.push("abc")'], ['e = P { a: "a", b: [] }', 'e.a += "ab"']], 'ints': [['e += 1']]}
out = []
def add(title, funcs, main):
    text = '\n'.join(ind(main)); f = ''.join(funcs)
    s = ''.join(l + '\n' for l in STRUCTS.split('\n') if l and (l.split()[1] + ' ') in (text + f).replace('[', ' ').replace(']', ' ').replace('<', ' ').replace('>', ' ').replace(',', ' ').replace(')', ' ').replace('=', ' = ') + ' ')
    # structures stand in front of functions
    own = [l for l in f.split('\n') if l.startswith('struct ')]
    f = '\n'.join(l for l in f.split('\n') if not l.startswith('struct '))
    out.append('# %s\n%s%s%sfn main() {\n%s\n}\n' % (title, s, ''.join(l + '\n' for l in own), f, text))
def everything():
    for k, (t, i, _) in SRC.items():
        for vn, vt, mk, vf in VIEW[k]:
            for cn, ch, cf in CHANGE[k]:
                for x, (f, main) in around(t, i, vt, mk, ch).items(): add('%s, %s, %s, %s' % (k, vn, cn, x), [vf, cf, f], main)
            for j, r in enumerate(ROUND.get(k, [])):
                o, let = 'mut o: %s = %s' % (t, i), 'let v: %s = %s' % (vt, mk)
                for m in ('par for', 'for'): add('%s, %s, round %d, %s' % (k, vn, j, m), [vf], [o, let, m + ' e in mut o {', '    print(v)'] + ind(r) + ['    print(v)', '}', 'print(v)', 'print(o)'])
if __name__ == '__main__':
    everything()
    part, parts = (int(x) for x in sys.argv[1].split('/')) if len(sys.argv) > 1 else (0, 1)
    print('\n'.join(out[part::parts]))
