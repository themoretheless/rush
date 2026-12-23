#!/usr/bin/env python3
"""Development aid: every scalar operation, alone and in pairs, over the numbers at the edges.

usage: foldgen.py DIR [PART PARTS]     writes programs; "tool compare DIR/*.rir" runs them as they are and optimised

A program is a list of functions; each works through a table of numbers the optimiser cannot see and mixes all
results into one number, which main prints. The comment above a function says what it computes: the line that
differs is the number of the function. Constants are of the same kind as the numbers in the table, so folding,
the rules of algebra and their conditions meet every edge.

With PART and PARTS only a share of the pairs is written, another one for each part."""
import os, struct, sys

MIN, MAX = -(1 << 63), (1 << 63) - 1
VALUES = [0, 1, -1, 2, -2, 3, 5, 7, 8, 10, 31, 32, 33, 63, 64, 100, 127, 128, 255, 256, 1000, -32768, 32767, 65535, 65536, (1 << 31) - 1, -(1 << 31),
          (1 << 32) - 1, 1 << 32, MAX, MIN, MIN + 1, MAX - 1, 0x0123456789ABCDEF, -0x0123456789ABCDEF, 0x5555555555555555]
CONSTANTS = [0, 1, -1, 2, 3, 8, 10, 31, 255, 0xFF00, 'min', 'max']
BINARY = 'add sub mul and or xor shl shr sar ror sdiv udiv srem urem smulh umulh smin smax umin umax'.split()
SIDED = {'sub', 'shl', 'shr', 'sar', 'ror', 'sdiv', 'udiv', 'srem', 'urem'}
UNARY = 'neg not clz ctz popcnt bswap rbit abs sext8 sext16 zext8 zext16'.split()
COMPARE = 'eq ne lt le gt ge ult ule ugt uge'.split()
FBINARY = 'fadd fsub fmul fdiv fmin fmax'.split()
FUNARY = 'fneg fabs fsqrt ffloor fceil ftrunc fround'.split()
FCOMPARE = 'eq ne lt le gt ge'.split()
FVALUES = [0.0, -0.0, 1.0, -1.0, 2.0, 0.5, -0.5, 1.5, 2.5, 3.0, 1e10, -7.25, 1e-3, float('inf'), float('-inf'), float('nan'),
           'tiny', 'huge', 4294967296.0, 2147483648.0, 9.3e18, 0.1, 1.9e19, -2.5]
FCONSTANTS = [0.0, -0.0, 1.0, -1.0, 2.0, 0.5, 3.0, float('inf'), float('nan'), 'tiny']


def number(ty, c):
    if c == 'min': return str(MIN if ty == 'i64' else -(1 << 31))
    if c == 'max': return str(MAX if ty == 'i64' else (1 << 31) - 1)
    return str(c)


def fbits(ty, x):
    if x == 'tiny': return 1
    if x == 'huge': return 0x7FEFFFFFFFFFFFFF if ty == 'f64' else 0x7F7FFFFF
    if ty == 'f64': return struct.unpack('<q', struct.pack('<d', x))[0]
    try: return struct.unpack('<i', struct.pack('<f', x))[0]
    except OverflowError: return 0x7F800000


class Program:
    def __init__(s, name): s.name, s.text, s.count, s.funcs = name, [], 0, 0

    def data(s, name, bits):
        s.text.append(f'data @{name} align 8 rw x"' + b''.join(struct.pack('<Q', b & (1 << 64) - 1) for b in bits).hex() + '"')

    def new(s):
        s.n += 1
        return f'%{s.n - 1}'

    def op(s, text):
        v = s.new()
        s.lines.append(f'  {v} = {text}')
        return v

    def function(s, about, table, count, body, second=None):
        """body(x) or body(x, y) gives a list of (type, value); it stands in a loop over the table, or in two"""
        s.n, s.lines = 0, []
        two = second is not None
        a = s.op('param.i64 0')
        b = s.op('param.i64 1')
        s.lines += ['  jmp b1', 'b1:']
        i, h, i2 = s.new(), s.new(), s.new()
        if two:
            j, g, j2 = s.new(), s.new(), s.new()
            outer = s.op(f'phi.i64 [b0 0] [b3 {i2}]')
            before = s.op(f'phi.i64 [b0 0] [b3 {i}]')
            s.lines.append(f'  {h} = load.i64 {a}[{outer}*8]')
            s.lines += ['  jmp b2', 'b2:', f'  {j} = phi.i64 [b1 0] [b2 {j2}]', f'  {g} = phi.i64 [b1 {before}] [b2 {i}]']
            y = s.op(f'load.i64 {b}[{j}*8]')
            out, now = body(h, y), g
        else:
            s.lines += [f'  {i} = phi.i64 [b0 0] [b1 {i2}]', f'  {h} = phi.i64 [b0 0] [b1 %99999]']
            out, now = body(s.op(f'load.i64 {a}[{i}*8]')), h
        for ty, v in out:
            if ty == 'i32': v = s.op(f'zext.i64 {v}')
            elif ty in ('f32', 'f64'):
                same = s.op(f'fcmp.eq.{ty} {v}, {v}')
                raw = s.op(f'bits.{"i64" if ty == "f64" else "i32"}.{ty} {v}')
                if ty == 'f32': raw = s.op(f'zext.i64 {raw}')
                v = s.op(f'select.i64 {same}, {raw}, 77')
            now = s.op(f'add.i64 {s.op(f"mul.i64 {now}, 31")}, {v}')
        if two:
            s.lines += [f'  {i} = add.i64 {now}, 0', f'  {j2} = add.i64 {j}, 1']
            s.lines += [f'  br {s.op(f"icmp.lt.i64 {j2}, {second}")}, b2, b3', 'b3:', f'  {i2} = add.i64 {outer}, 1']
            c = s.op(f'icmp.lt.i64 {i2}, {count}')
            s.lines += [f'  br {c}, b1, b4', 'b4:', f'  ret {i}']
        else:
            s.lines += [f'  {i2} = add.i64 {i}, 1']
            c = s.op(f'icmp.lt.i64 {i2}, {count}')
            s.lines += [f'  br {c}, b1, b2', 'b2:', f'  ret {now}']
        text = '\n'.join(s.lines).replace('%99999', now)
        s.text.append(f'; {s.funcs}: {about}\nfunc @t{s.funcs}(i64, i64) -> (i64) noinline {{\nb0:\n{text}\n}}')
        s.funcs += 1
        s.count += len(s.lines)
        if two: return
        return

    def write(s, where, tables=('ints', 'ints')):
        s.data('ints', VALUES)
        s.data('doubles', [fbits('f64', x) for x in FVALUES])
        s.data('floats', [fbits('f32', x) for x in FVALUES])
        out = ['func @main() -> () {', 'b0:']
        for k, name in enumerate(tables): out.append(f'  %{k} = addr.i64 @{name}')
        for f in range(s.funcs): out += [f'  %{f + 2} = call.i64 @t{f}(%0, %1)', f'  callx @rt_test_print(%{f + 2})']
        with open(os.path.join(where, s.name + '.rir'), 'w') as f: f.write('\n'.join(s.text + out + ['  ret', '}']) + '\n')


def int_forms(ty):
    """Texts with X for a value: one operation with constants"""
    l = [f'{u}.{ty} X' for u in UNARY]
    for b in BINARY:
        for c in CONSTANTS:
            l.append(f'{b}.{ty} X, {number(ty, c)}')
            if b in SIDED: l.append(f'{b}.{ty} {number(ty, c)}, X')
    return l


def float_forms(ty):
    l = [f'{u}.{ty} X' for u in FUNARY]
    for b in FBINARY:
        for c in FCONSTANTS:
            l.append(f'{b}.{ty} X, {fbits(ty, c)}')
            l.append(f'{b}.{ty} {fbits(ty, c)}, X')
    return l


def compares(ty):
    if ty[0] == 'i': return [f'icmp.{c}.{ty} X, {number(ty, k)}' for c in COMPARE for k in CONSTANTS]
    return [f'fcmp.{c}.{ty} X, {fbits(ty, k)}' for c in FCOMPARE for k in FCONSTANTS]


def constants(where):
    """Nothing but constants: folding itself, without a loop"""
    for ty in ('i32', 'i64'):
        p = Program(f'const_{ty}')
        for op in BINARY + UNARY + ['icmp.' + c for c in COMPARE] + ['fold']:
            p.n, p.lines, now = 0, [], '0'
            low = [x if ty == 'i64' else (x + (1 << 31)) % (1 << 32) - (1 << 31) for x in VALUES]
            for x in low:
                for y in ([0] if op in UNARY or op == 'fold' else low):
                    if op == 'fold':
                        for text in ([f'sext.i64 {x}', f'zext.i64 {x}'] if ty == 'i32' else [f'trunc.i32 {x}']):
                            v = p.op(text)
                            if ty == 'i64': v = p.op(f'sext.i64 {v}')
                            now = p.op(f'add.i64 {p.op(f"mul.i64 {now}, 31")}, {v}')
                        continue
                    v = p.op(f'{op}.{ty} {x}' + ('' if op in UNARY else f', {y}'))
                    if ty == 'i32' or op[:4] == 'icmp': v = p.op(f'zext.i64 {v}')
                    now = p.op(f'add.i64 {p.op(f"mul.i64 {now}, 31")}, {v}')
            p.text.append(f'; {p.funcs}: {op}.{ty} of two constants\nfunc @t{p.funcs}(i64, i64) -> (i64) noinline {{\nb0:\n' + '\n'.join(p.lines) + f'\n  ret {now}\n}}')
            p.funcs += 1
        p.write(where)
    p = Program('const_float')
    for ty in ('f32', 'f64'):
        wide, other = ('i64', 'f32') if ty == 'f64' else ('i32', 'f64')
        kinds = [(op, 2) for op in FBINARY + ['fcmp.' + c for c in FCOMPARE]] + [(op, 1) for op in FUNARY + ['convert']] + [(op, 3) for op in ('fma', 'fms', 'fnma')]
        for op, n in kinds:
            p.n, p.lines, now = 0, [], '0'
            few = FVALUES if n < 3 else FVALUES[:3] + FVALUES[13:18] + FVALUES[21:22]
            for x in few:
                for y in (few if n > 1 else [0]):
                    for z in (few if n > 2 else [0]):
                        args = ', '.join(str(fbits(ty, k)) for k in (x, y, z)[:n])
                        if op == 'convert':
                            made = [('i64', f'ftosi.i64.{ty} {args}'), ('i64', f'ftoui.i64.{ty} {args}'), ('i32', f'ftosi.i32.{ty} {args}'), ('i32', f'ftoui.i32.{ty} {args}'),
                                    (other, f'{"fcut" if ty == "f64" else "fext"}.{other} {args}')]
                        else: made = [('i32' if op[:4] == 'fcmp' else ty, f'{op}.{ty} {args}')]
                        for t, text in made:
                            v = p.op(text)
                            if t == 'i32': v = p.op(f'zext.i64 {v}')
                            elif t[0] == 'f':
                                same, raw = p.op(f'fcmp.eq.{t} {v}, {v}'), p.op(f'bits.{"i64" if t == "f64" else "i32"}.{t} {v}')
                                if t == 'f32': raw = p.op(f'zext.i64 {raw}')
                                v = p.op(f'select.i64 {same}, {raw}, 77')
                            now = p.op(f'add.i64 {p.op(f"mul.i64 {now}, 31")}, {v}')
            p.text.append(f'; {p.funcs}: {op}.{ty} of constants\nfunc @t{p.funcs}(i64, i64) -> (i64) noinline {{\nb0:\n' + '\n'.join(p.lines) + f'\n  ret {now}\n}}')
            p.funcs += 1
        for op in ('sitof', 'uitof'):
            for src in ('i32', 'i64'):
                p.n, p.lines, now = 0, [], '0'
                for x in VALUES:
                    v = p.op(f'{op}.{ty}.{src} {x if src == "i64" else (x + (1 << 31)) % (1 << 32) - (1 << 31)}')
                    raw = p.op(f'bits.{wide}.{ty} {v}')
                    if ty == 'f32': raw = p.op(f'zext.i64 {raw}')
                    now = p.op(f'add.i64 {p.op(f"mul.i64 {now}, 31")}, {raw}')
                p.text.append(f'; {p.funcs}: {op}.{ty}.{src} of constants\nfunc @t{p.funcs}(i64, i64) -> (i64) noinline {{\nb0:\n' + '\n'.join(p.lines) + f'\n  ret {now}\n}}')
                p.funcs += 1
    p.write(where)


def pairs(where, ty, inner, outer, table, part, parts):
    """outer(inner(x)): each function has all inner forms under one outer form, so an inner value has one user"""
    k = 0
    p = Program(f'pair_{ty}_{part}')
    for i, o in enumerate(outer):
        if i % parts != part: continue
        kind = 'i32' if 'cmp' in o else ty

        def body(x):
            if ty != 'i64': x = p.op(f'trunc.i32 {x}') if ty == 'i32' else p.op(f'bits.f64.i64 {x}') if ty == 'f64' else p.op(f'bits.f32.i32 {p.op(f"trunc.i32 {x}")}')
            l = [(kind, p.op(o.replace('X', x)))]
            for f in inner: l.append((kind, p.op(o.replace('X', p.op(f.replace('X', x))))))
            return l
        p.function(f'{o} of one operation', table, len(VALUES) if table == 'ints' else len(FVALUES), body)
        if p.count > 60000:
            p.write(where, (table, table))
            k += 1
            p = Program(f'pair_{ty}_{part}_{k}')
    if p.funcs: p.write(where, (table, table))


def twice(where, ty, part, parts):
    """Two unknown numbers: op2(op1(x, y), x) and its relatives, selections by comparisons, complements"""
    p = Program(f'two_{ty}_{part}')
    ops = BINARY + ['neg_', 'not_'] if ty[0] == 'i' else FBINARY
    table, n = ('ints', len(VALUES)) if ty[0] == 'i' else ('doubles', len(FVALUES)) if ty == 'f64' else ('floats', len(FVALUES))
    if ty[0] == 'i': n = 24 if parts > 1 else n

    def bring(x):
        if ty == 'i32': return p.op(f'trunc.i32 {x}')
        if ty == 'f64': return p.op(f'bits.f64.i64 {x}')
        if ty == 'f32': return p.op(f'bits.f32.i32 {p.op(f"trunc.i32 {x}")}')
        return x

    def apply(op, a, b): return p.op(f'{op[:-1]}.{ty} {a}') if op[-1] == '_' else p.op(f'{op}.{ty} {a}, {b}')
    for i, op2 in enumerate(ops):
        if i % parts != part: continue

        def body(x, y):
            x, y = bring(x), bring(y)
            l = []
            for op1 in ops:
                l.append((ty, apply(op2, apply(op1, x, y), x)))
                l.append((ty, apply(op2, apply(op1, x, y), y)))
                l.append((ty, apply(op2, x, apply(op1, x, y))))
                l.append((ty, apply(op2, y, apply(op1, x, y))))
                if op1 in ('and', 'or', 'xor', 'add', 'sub', 'smin', 'umax'):
                    for op3 in ('and', 'or', 'xor', 'add', 'sub'): l.append((ty, apply(op2, apply(op1, x, y), apply(op3, x, y))))
            return l
        p.function(f'{op2}.{ty} of an operation on two numbers and one of them', table, n, body, n)
    for i, c in enumerate(COMPARE if ty[0] == 'i' else FCOMPARE):
        if i % parts != part: continue

        def body(x, y):
            x, y = bring(x), bring(y)
            zero, one = ('0', '1') if ty[0] == 'i' else (str(fbits(ty, 0.0)), str(fbits(ty, 1.0)))
            neg = 'neg' if ty[0] == 'i' else 'fneg'
            l = []
            arms = lambda: [x, y, zero, one, p.op(f'{neg}.{ty} {x}'), p.op(f'{"sub" if ty[0] == "i" else "fsub"}.{ty} {x}, {y}')]
            for right in (y, zero, one):
                for a in range(6):
                    for b in range(6):
                        t = arms()
                        l.append((ty, p.op(f'select.{ty} {p.op(f"{"i" if ty[0] == "i" else "f"}cmp.{c}.{ty} {x}, {right}")}, {t[a]}, {t[b]}')))
            for c2 in (COMPARE if ty[0] == 'i' else FCOMPARE):
                for both in ('and', 'or', 'xor'):
                    kind = 'icmp' if ty[0] == 'i' else 'fcmp'
                    for left, right in ((x, y), (y, x), (x, one)):
                        l.append(('i32', p.op(f'{both}.i32 {p.op(f"{kind}.{c}.{ty} {x}, {y}")}, {p.op(f"{kind}.{c2}.{ty} {left}, {right}")}')))
            return l
        p.function(f'selections and pairs of tests with {c}.{ty}', table, n, body, n)
    if p.funcs: p.write(where, (table, table))


def convert(where):
    """Chains of conversions and masks between the widths"""
    p = Program('convert')
    small = ['sext8', 'sext16', 'zext8', 'zext16']
    first = [(t, f'{u}.{t} X') for t in ('i32', 'i64') for u in small + ['neg', 'not']] + [(t, f'{b}.{t} X, {c}') for t in ('i32', 'i64') for b in ('and', 'shl', 'shr', 'sar', 'add', 'or') for c in (1, 8, 16, 24, 31, 255, 65535)]
    for t1, f in first:
        def body(x):
            l = []
            y = x if t1 == 'i64' else p.op(f'trunc.i32 {x}')
            for t2, g in first:
                v = p.op(f.replace('X', y))
                if t1 != t2: v = p.op(f'trunc.i32 {v}') if t2 == 'i32' else p.op(f'{"sext" if len(l) % 2 else "zext"}.i64 {v}')
                l.append((t2, p.op(g.replace('X', v))))
            return l
        p.function(f'{f}, converted, then another one', 'ints', len(VALUES), body)
    for t in ('f32', 'f64'):
        for op in FUNARY:
            def body(x):
                v = p.op(f'bits.f64.i64 {x}') if t == 'f64' else p.op(f'bits.f32.i32 {p.op(f"trunc.i32 {x}")}')
                w = p.op(f'{op}.{t} {v}')
                l = [(k, p.op(f'{c}.{k}.{t} {w}')) for c in ('ftosi', 'ftoui') for k in ('i32', 'i64')]
                l += [(t, p.op(f'{b}.{t} {p.op(f"{s}.{t}.{k} {i}")}, {w}')) for b in FBINARY for s in ('sitof', 'uitof') for k, i in (('i64', x), ('i32', p.op(f'trunc.i32 {x}')))]
                return l
            p.function(f'{op}.{t} with conversions', 'ints', len(VALUES), body)
    p.write(where)


def main():
    where = sys.argv[1]
    part, parts = (int(sys.argv[2]), int(sys.argv[3])) if len(sys.argv) > 3 else (0, 1)
    os.makedirs(where, exist_ok=True)
    if part == 0:
        constants(where)
        convert(where)
    for ty in ('i32', 'i64'):
        f = int_forms(ty)
        pairs(where, ty, f, compares(ty) + f, 'ints', part, parts)
        twice(where, ty, part, parts)
    for ty, table in (('f32', 'floats'), ('f64', 'doubles')):
        f = float_forms(ty)
        pairs(where, ty, f, compares(ty) + f, table, part, parts)
        twice(where, ty, part, parts)


if __name__ == '__main__': main()
