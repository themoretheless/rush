# make.py DIR   programs that exchange elements: every way to do it, for elements of every shape, in every container. Each program compares the
# text of the container with the text that a model gives, and prints one line for each difference and the number of comparisons
import sys, os
out = sys.argv[1]
# name, type, declaration, four values as (code, text)
SHAPES = [
 ('num', 'int', '', [('1', '1'), ('2', '2'), ('3', '3'), ('4', '4')]),
 ('small', 'u8', '', [('1', '1'), ('2', '2'), ('3', '3'), ('4', '4')]),
 ('pair', '(int, f64)', '', [(f'({i}, {i}.5)', f'({i}, {i}.5)') for i in (1, 2, 3, 4)]),
 ('arr2', '[u32; 2]', '', [(f'[{i}, {i}]', f'[{i}, {i}]') for i in (1, 2, 3, 4)]),
 ('arr3', '[int; 3]', '', [(f'[{i}, 0, {i}]', f'[{i}, 0, {i}]') for i in (1, 2, 3, 4)]),
 ('arr8', '[int; 8]', '', [(f'[{i}; 8]', '[' + ', '.join([str(i)] * 8) + ']') for i in (1, 2, 3, 4)]),
 ('arrs', '[str; 2]', '', [(f'["{c}", "x"]', f'["{c}", "x"]') for c in 'abcd']),
 ('arrl', '[List<int>; 2]', '', [(f'[[{i}], [0, {i}]]', f'[[{i}], [0, {i}]]') for i in (1, 2, 3, 4)]),
 ('text', 'str', '', [(f'"t{c}"', f'"t{c}"') for c in 'abcd']),
 ('string', 'String', '', [(f'f"s{{{i}}}"', f'"s{i}"') for i in (1, 2, 3, 4)]),
 ('st', 'St', 'struct St { n: int, t: String }\n', [(f'St({i}, f"t{{{i}}}")', f'St(n: {i}, t: "t{i}")') for i in (1, 2, 3, 4)]),
 ('big', 'Big', 'struct Big { a: int, b: int, c: int, d: int, e: int, f: int, g: int, h: int, i: int, j: List<int> }\n',
   [(f'Big({i}, 0, 0, 0, 0, 0, 0, 0, {i}, [{i}])', f'Big(a: {i}, b: 0, c: 0, d: 0, e: 0, f: 0, g: 0, h: 0, i: {i}, j: [{i}])') for i in (1, 2, 3, 4)]),
 ('list', 'List<int>', '', [(f'[{i}, {i}, 0]', f'[{i}, {i}, 0]') for i in (1, 2, 3, 4)]),
 ('opt', 'int?', '', [('Some(1)', 'Some(1)'), ('None', 'None'), ('Some(3)', 'Some(3)'), ('Some(4)', 'Some(4)')]),
 ('opl', 'List<int>?', '', [('Some([1])', 'Some([1])'), ('None', 'None'), ('Some([3, 3])', 'Some([3, 3])'), ('Some([])', 'Some([])')]),
 ('en', 'En', 'enum En { No, Num(int), Txt(String), Two(int, List<int>) }\n', [('En.No', 'No'), ('En.Num(2)', 'Num(2)'), ('En.Txt(f"x{3}")', 'Txt("x3")'), ('En.Two(4, [4])', 'Two(4, [4])')]),
]
def show(vals): return '[' + ', '.join(vals) + ']'
def swap(v, i, j): v = list(v); v[i], v[j] = v[j], v[i]; return v
n = 0
for name, ty, decl, vals in SHAPES:
    codes, texts = [c for c, _ in vals], [t for _, t in vals]
    lit = '[' + ', '.join(codes) + ']'
    P = ['// made by tests/lower/swaps/make.py\n' + decl, f'struct Box {{ xs: List<{ty}>, k: int }}\n', 'fn same(what: str, got: str, want: str) -> int { if got != want { print(f"{what}: {got} instead of {want}") } 1 }\n']
    body = []
    holders = [
      ('list', f'mut c: List<{ty}> = {lit}', 'c', 'c'), ('array', f'mut c: [{ty}; 4] = {lit}', 'c', 'c'),
      ('field', f'mut b = Box({lit}, 0)', 'b.xs', 'b.xs'), ('inner', f'mut o: List<List<{ty}>> = [[], {lit}]', 'o[1]', 'o[1]'),
      ('map', f'mut m = Map<str, List<{ty}>>(); m["k"] = {lit}', 'm["k"]', 'm["k"]'),
    ]
    for hn, mk, c, seen in holders:
        for wn, code, res in [
            ('hand', f'let t = {c}[0]; {c}[0] = {c}[2]; {c}[2] = t', swap(texts, 0, 2)),
            ('hand_mut', f'mut t = {c}[3]; {c}[3] = {c}[1]; {c}[1] = t', swap(texts, 1, 3)),
            ('pair', f'({c}[0], {c}[1]) = ({c}[1], {c}[0])', swap(texts, 0, 1)),
            ('swap', f'{c}.swap(1, 2)', swap(texts, 1, 2)),
            ('rotate', f'let t = {c}[0]; {c}[0] = {c}[1]; {c}[1] = {c}[2]; {c}[2] = t', [texts[1], texts[2], texts[0], texts[3]]),
            ('reverse', f'{c}.reverse()', texts[::-1]),
            ('keep', f'let t = {c}[0]; {c}[0] = {c}[1]; {c}[3] = t; {c}[1] = t', [texts[1], texts[0], texts[2], texts[0]]),
            ('loop', f'for i in 0..3 {{ let t = {c}[i]; {c}[i] = {c}[i + 1]; {c}[i + 1] = t }}', texts[1:] + texts[:1]),
        ]:
            f = f'f{n}'; n += 1
            P.append(f'fn {f}() -> int {{ {mk}; {code}; same("{name} {hn} {wn}", f"{{{seen}:?}}", WANT[{len(body)}]) }}\n')
            body.append((f, show(res)))
    run = [(f'r{k}', c, r) for k, (c, r) in enumerate([
        ('let t = xs[0]; xs[0] = xs[2]; xs[2] = t', swap(texts, 0, 2)), ('(xs[0], xs[3]) = (xs[3], xs[0])', swap(texts, 0, 3)), ('xs.swap(1, 2)', swap(texts, 1, 2))])]
    for rn, c, r in run:
        P.append(f'fn {name}_{rn}(mut xs: [{ty}]) {{ {c} }}\n')
        f = f'f{n}'; n += 1
        P.append(f'fn {f}() -> int {{ mut c: List<{ty}> = {lit}; {name}_{rn}(mut c[..]); same("{name} run {rn}", f"{{c:?}}", WANT[{len(body)}]) }}\n')
        body.append((f, show(r)))
    # What the library does through bare addresses
    by = sorted(texts)
    for wn, code, res in [
        ('sort', 'c.sort_by_key(|x| f"{x:?}")', by),
        ('sort_back', 'c.reverse(); c.sort_by_key(|x| f"{x:?}")', by),
        ('sorted', 'c = c.sorted_by_key(|x| f"{x:?}")', by),
        ('insert', 'let t = c[3]; c.insert(1, t)', [texts[0], texts[3], texts[1], texts[2], texts[3]]),
        ('remove', 'let t = c.remove(0); c.push(t)', texts[1:] + texts[:1]),
        ('swap_remove', 'let t = c.swap_remove(0); c.push(t)', [texts[3], texts[1], texts[2], texts[0]]),
        ('pop', 'let t = c.pop(); let u = c.pop(); if let Some(x) = t { c.push(x) }; if let Some(x) = u { c.push(x) }', [texts[0], texts[1], texts[3], texts[2]]),
        ('rotate_left', 'c.rotate_left(1)', texts[1:] + texts[:1]),
        ('deque', 'mut d = Deque<%s>(); for x in c { d.push_front(x) }; c = d.iter().collect()' % ty, texts[::-1]),
    ]:
        f = f'f{n}'; n += 1
        P.append(f'fn {f}() -> int {{ mut c: List<{ty}> = {lit}; {code}; same("{name} {wn}", f"{{c:?}}", WANT[{len(body)}]) }}\n')
        body.append((f, show(res)))
    esc = lambda s: s.replace('\\', '\\\\').replace('"', '\\"')
    P.append('const WANT: [str] = [' + ', '.join(f'"{esc(w)}"' for _, w in body) + ']\n')
    P.append('fn main() {\n    mut n = 0\n' + ''.join(f'    n += {f}()\n' for f, _ in body) + '    print(n)\n}\n')
    open(os.path.join(out, f'swap_{name}.rush'), 'w').write(''.join(P))
