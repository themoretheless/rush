#!/usr/bin/env python3
"""Development aid: turns an object file of clang into the text form of an object of this compiler
(compiler/objtext.r), so that the image writer can be tested without a back end.

usage: objof.py FILE.o ENTRY [EXPORT...] > FILE.obj

A label T$SITE$LEFT$RIGHT$LEAF in front of a call of rt_trapped describes a row of the trap table.
Every call gets a row in the table of lines: file demo.rush, line = its offset / 4."""
import struct, sys

path, entry, exports = sys.argv[1], sys.argv[2], sys.argv[3:]
f = open(path, 'rb').read()
magic, cpu, sub, kind, ncmds, size, flags, _ = struct.unpack_from('<8I', f)
assert magic == 0xfeedfacf and cpu == 0x0100000c and kind == 1
sects, syms, at = [], [], 32
for _ in range(ncmds):
    cmd, n = struct.unpack_from('<2I', f, at)
    if cmd == 0x19:
        for i in range(struct.unpack_from('<I', f, at + 64)[0]):
            s = struct.unpack_from('<16s16s2Q8I', f, at + 72 + 80 * i)
            name = lambda b: b.rstrip(b'\0').decode()
            sects.append(dict(name=name(s[0]), seg=name(s[1]), addr=s[2], size=s[3], off=s[4], align=1 << s[5], rel=s[6], nrel=s[7], type=s[8] & 255))
    if cmd == 2:
        so, ns, st, _ = struct.unpack_from('<4I', f, at + 8)
        for i in range(ns):
            x, t, sect, desc, value = struct.unpack_from('<IBBHQ', f, so + 16 * i)
            text = f[st + x:f.index(b'\0', st + x)].decode()
            syms.append(dict(name=text[1:] if text.startswith('_') else '$' + text, type=t, sect=sect, value=value, desc=desc))
    at += n
body = {1: bytearray(), 2: bytearray(), 3: bytearray()}
zero, out = 0, []
for s in sects:
    if s['seg'] in ('__DWARF', '__LD') or s['name'] == '__eh_frame': s['to'] = 0; continue
    s['to'] = 1 if s['name'] == '__text' else 4 if s['type'] == 1 else 2 if s['seg'] == '__TEXT' or s['name'] == '__const' else 3
    if s['to'] == 4:
        zero = -(-zero // s['align']) * s['align']; s['base'] = zero; zero += s['size']; continue
    b = body[s['to']]
    while len(b) % s['align']: b += b'\0'
    s['base'] = len(b); b += f[s['off']:s['off'] + s['size']]
defined = [y for y in syms if (y['type'] & 0xe0) == 0 and (y['type'] & 0xe) == 0xe and sects[y['sect'] - 1]['to']]
for y in defined: y['to'] = sects[y['sect'] - 1]['to']; y['at'] = sects[y['sect'] - 1]['base'] + y['value'] - sects[y['sect'] - 1]['addr']
common = [y for y in syms if (y['type'] & 0xe) == 0 and y['value']]
for y in common:
    a = 1 << (y['desc'] >> 8 & 15); zero = -(-zero // a) * a; y['to'] = 4; y['at'] = zero; zero += y['value']
notes = {y['at']: y['name'] for y in defined if y['name'].startswith('$T$')}
defined = [y for y in defined if not y['name'].startswith('$T$')]
# clang puts a label of its own in front of every section
named = {(y['to'], y['at']) for y in defined if not y['name'].startswith('$ltmp')}
defined = [y for y in defined if not y['name'].startswith('$ltmp') or (y['to'], y['at']) not in named]
code = sorted((y for y in defined if y['to'] == 1), key=lambda y: (y['at'], y['name'].startswith('$')))
def near(sect, addr):
    s = sects[sect - 1]; p = s['base'] + addr - s['addr']
    best = max((y for y in defined if y['to'] == s['to'] and y['at'] <= p), key=lambda y: y['at'])
    return best['name'], p - best['at']
seen = set()
for i, y in enumerate(code):
    if y['at'] in seen: out.append(f"fun {y['name']} {y['at']} 0 0"); continue
    seen.add(y['at'])
    end = min([z['at'] for z in code if z['at'] > y['at']] + [len(body[1])])
    out.append(f"fun {y['name']} {y['at']} {end - y['at']} {64 if y['name'] in exports else 0}")
for y in defined + common:
    if y['to'] != 1:
        a = sects[y['sect'] - 1]['align'] if y in defined else 1 << (y['desc'] >> 8 & 15)
        out.append(f"sym {y['name']} {y['to']} {y['at']} 0 {a}")
traps, lines, rels, sites = [], [], [], 0
for s in sects:
    if not s['to']: continue
    add = 0
    for i in range(s['nrel']):
        a, w = struct.unpack_from('<iI', f, s['rel'] + 8 * i)
        num, ext, t, ln = w & 0xffffff, w >> 27 & 1, w >> 28, w >> 25 & 3
        p = s['base'] + a
        if t == 10: add = num - (1 << 24) if num >> 23 else num; continue
        if ext: name = syms[num]['name']
        if s['to'] == 1:
            assert ext, 'a reference to a section'
            k = {2: 1, 3: 2, 4: 3, 5: 4, 6: 5}[t]
            rels.append((1, p, f'rel 1 {p} {k} {name} {add}'))
            if t == 2: lines.append((p, f'line {p + 4} demo.rush {p // 4} {p // 4 % 100 + 1}'))
            if name == 'rt_trapped':
                _, _, site, left, right, leaf = notes[p].split('$')[:6]
                traps.append((p, f'trap {p + 4} {site} {left} {right} {leaf}')); sites = max(sites, int(site) + 1)
        else:
            assert t == 0 and ln == 3, 'only addresses are allowed in data'
            value = struct.unpack_from('<q', f, s['off'] + a)[0]
            body[s['to']][p:p + 8] = bytes(8)
            if not ext: name, value = near(num, value)
            rels.append((s['to'], p, f"rel {s['to']} {p} 6 {name} {value}"))
        add = 0
# A back end writes its rows in the order of the code, an object file the other way round
out += [f'site {i % 16 + 1} demo.rush {100 + i} {i + 1} text{i} left{i} right{i}' for i in range(sites)]
out += [x[-1] for x in sorted(rels) + sorted(traps) + sorted(lines)] + [f'entry {entry}']
for k, w in ((1, 'text'), (2, 'ro'), (3, 'data')):
    if body[k]: print(w, body[k].hex())
print('zero', zero)
print('\n'.join(out))
