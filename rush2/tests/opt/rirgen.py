#!/usr/bin/env python3
"""Development aid: random programs in RIR that never misuse memory and always end, for "tool_opt compare".
usage: rirgen.py DIRECTORY FIRST_SEED COUNT
Two shapes: functions of nested statements as a front end makes them, and functions over an arbitrary graph of blocks."""
import os, random, sys

INT = {'i32': 32, 'i64': 64}
FORMATS = {'u8': 1, 'i8': 1, 'u16': 2, 'i16': 2, 'u32': 4, 'i32': 4, 'i64': 8, 'f16': 2, 'f32': 4, 'f64': 8, 'v': 16}
BIN = 'add sub mul and or xor shl shr sar ror sdiv udiv srem urem smulh umulh smin smax umin umax'.split()
UN = 'neg not clz ctz popcnt bswap rbit abs sext8 sext16 zext8 zext16'.split()
CC = 'eq ne lt le gt ge ult ule ugt uge'.split()
FBIN = 'fadd fsub fmul fdiv fmin fmax'.split()
FUN = 'fneg fabs fsqrt ffloor fceil ftrunc fround'.split()


def wrap(x, ty):
    n = INT[ty]
    x &= (1 << n) - 1
    return x - (1 << n) if x >> (n - 1) else x


class Func:
    """Text of one function while it is written"""

    def __init__(s, gen, name, params, rets, kind, attr=''):
        s.gen, s.r, s.name, s.params, s.rets, s.kind, s.attr = gen, gen.r, name, params, rets, kind, attr
        s.lines, s.label, s.scope, s.cells, s.slots, s.loops, s.budget = [], None, [], {}, [], [], 0
        s.dead, s.rounds, s.found = False, False, []
        s.fixed = {i: s.r.choice([0, 1, 7, -5]) for i, t in enumerate(params) if t == 'i64' and s.r.random() < 0.15}

    def line(s, text): s.lines.append('  ' + text)

    def new(s):
        s.gen.n += 1
        return f'%{s.gen.n}'

    def block(s, label=None):
        s.label = label or s.fresh()
        s.lines.append(s.label + ':')
        return s.label

    def fresh(s):
        s.gen.b += 1
        return f'b{s.gen.b}'

    def define(s, ty, text):
        v = s.new()
        s.line(f'{v} = {text}')
        s.scope.append((ty, v))
        return v

    # ---- operands
    def number(s, ty):
        r = s.r
        k = r.randrange(10)
        n = INT[ty]
        if k < 5: x = r.choice([0, 1, 2, 3, 4, 5, 7, 8, 10, 15, 16, 24, 31, 32, 63, 100, 255, 256, 1000, -1, -2, -3, -8, -16, -100])
        elif k < 7: x = 1 << r.randrange(n)
        elif k < 8: x = (1 << r.randrange(n)) - 1
        elif k < 9: x = r.choice([1 << (n - 1), (1 << (n - 1)) - 1, -(1 << r.randrange(n)), 0xff00, 0xffff0000, 0x7f7f7f7f, 65535])
        else: x = r.getrandbits(n)
        return str(wrap(x, ty))

    def value(s, ty, near=True):
        """Some value of the type that reaches this place"""
        l = [v for t, v in s.scope if t == ty] + [v for t, v in s.cells.values() if t == ty]
        if not l: return s.make(ty)
        if near and s.r.random() < 0.5: return l[-1 - min(int(s.r.expovariate(0.6)), len(l) - 1)]
        return s.r.choice(l)

    def operand(s, ty, numbers=0.3):
        if ty in INT and s.r.random() < numbers: return s.number(ty)
        return s.value(ty)

    def make(s, ty):
        """A value out of nothing"""
        if ty in INT: return s.define(ty, f'const.{ty} {s.number(ty)}')
        if ty == 'v':
            return s.define('v', f'vsplat.v.{s.r.choice(["16b", "8h", "4s"])} {s.value("i32")}')
        x = s.r.choice([0.0, -0.0, 1.0, -1.0, 2.0, 0.5, 0.25, 3.0, -2.5, 1e10, 1e-10, 0.1, float('inf'), 7.0, 100.0])
        return s.define(ty, f'const.{ty} {bits(ty, x)}')

    # ---- expressions
    def expr(s, ty, depth=0):
        r = s.r
        if ty in INT:
            k = r.randrange(100)
            if k < 45: return s.define(ty, f'{r.choice(BIN if r.random() < 0.6 else BIN[:10])}.{ty} {s.operand(ty, 0.1)}, {s.operand(ty, 0.5)}')
            if k < 55: return s.define(ty, f'{r.choice(UN)}.{ty} {s.value(ty)}')
            if k < 62: return s.define(ty, f'select.{ty} {s.cond()}, {s.operand(ty)}, {s.operand(ty)}')
            if k < 80: return s.idiom(ty)
            if k < 88:
                if ty == 'i32': return s.define(ty, f'trunc.i32 {s.value("i64")}')
                return s.define(ty, f'{r.choice(["sext", "zext"])}.i64 {s.value("i32")}')
            if k < 91 and s.gen.floats:
                f = r.choice(['f32', 'f64'])
                return s.define(ty, f'{r.choice(["ftosi", "ftoui"])}.{ty}.{f} {s.value(f)}')
            if k < 93 and s.gen.floats:
                f = 'f32' if ty == 'i32' else 'f64'
                return s.define(ty, f'bits.{ty}.{f} {s.tame(f, s.value(f))}')
            if k < 95 and s.gen.vectors:
                lane = r.choice(['16b', '8h', '4s'] + (['2d'] if ty == 'i64' else []))
                return s.define(ty, f'vext.{ty}.{lane} {s.value("v")}, {r.randrange({"16b": 16, "8h": 8, "4s": 4, "2d": 2}[lane])}')
            if ty == 'i32': return s.cond()
            return s.define(ty, f'add.{ty} {s.value(ty)}, {s.number(ty)}')
        if ty == 'v':
            k = r.randrange(6)
            if k < 2:
                lane = r.choice(['16b', '8h', '4s', '2d'])
                t = 'i64' if lane == '2d' else r.choice(['i32', 'i64'])
                return s.define(ty, f'vins.v.{lane} {s.value("v")}, {s.value(t)}, {r.randrange({"16b": 16, "8h": 8, "4s": 4, "2d": 2}[lane])}')
            if k < 3: return s.make(ty)
            op = r.choice(['vadd', 'vsub', 'vand', 'vor', 'vxor', 'vcmeq', 'vcmgt'])
            return s.define(ty, f'{op}.v.{r.choice(["16b", "8h", "4s"])} {s.value("v")}, {s.value("v")}')
        k = r.randrange(100)
        if k < 45: return s.define(ty, f'{r.choice(FBIN)}.{ty} {s.value(ty)}, {s.fvalue(ty)}')
        if k < 60: return s.define(ty, f'{r.choice(FUN)}.{ty} {s.value(ty)}')
        if k < 70: return s.define(ty, f'{r.choice(["fma", "fms", "fnma"])}.{ty} {s.value(ty)}, {s.fvalue(ty)}, {s.value(ty)}')
        if k < 80: return s.define(ty, f'select.{ty} {s.cond()}, {s.value(ty)}, {s.fvalue(ty)}')
        if k < 90:
            i = r.choice(['i32', 'i64'])
            return s.define(ty, f'{r.choice(["sitof", "uitof"])}.{ty}.{i} {s.value(i)}')
        if k < 95:
            if ty == 'f64': return s.define(ty, f'fext.f64 {s.value("f32")}')
            return s.define(ty, f'fcut.f32 {s.value("f64")}')
        i = 'i32' if ty == 'f32' else 'i64'
        return s.tame(ty, s.define(ty, f'bits.{ty}.{i} {s.value(i)}'))

    def fvalue(s, ty): return s.make(ty) if s.r.random() < 0.3 else s.value(ty)

    def tame(s, ty, v):
        """The same number; NaN becomes the one with the usual bits, because its payload is not specified"""
        c = s.define('i32', f'fcmp.eq.{ty} {v}, {v}')
        n = s.define(ty, f'const.{ty} {bits(ty, float("nan"))}')
        return s.define(ty, f'select.{ty} {c}, {v}, {n}')

    def cond(s):
        r = s.r
        k = r.randrange(10)
        if k < 7:
            ty = r.choice(['i32', 'i64'])
            return s.define('i32', f'icmp.{r.choice(CC)}.{ty} {s.value(ty)}, {s.operand(ty, 0.6)}')
        if k < 8 and s.gen.floats:
            ty = r.choice(['f32', 'f64'])
            return s.define('i32', f'fcmp.{r.choice(CC[:6])}.{ty} {s.value(ty)}, {s.fvalue(ty)}')
        if k < 9:
            a, b = s.cond(), s.cond()
            return s.define('i32', f'{r.choice(["and", "or", "xor"])}.i32 {a}, {b}')
        return s.define('i32', f'xor.i32 {s.cond()}, 1')

    def idiom(s, ty):
        """Shapes the simplifier looks for, with small mistakes in them"""
        r, n = s.r, INT[ty]
        x, y = s.value(ty), s.value(ty)
        d = lambda text: s.define(ty, text)
        k = r.randrange(27)
        a, b = r.randrange(n), r.randrange(n)
        if k == 0: return d(f'{r.choice(["shr", "sar", "shl"])}.{ty} {d(f"shl.{ty} {x}, {a}")}, {r.choice([a, b])}')
        if k == 1: return d(f'{r.choice(["shl", "and"])}.{ty} {d(f"shr.{ty} {x}, {a}")}, {r.choice([a, b, 255])}')
        if k == 2: return d(f'{r.choice(["or", "add", "xor"])}.{ty} {d(f"shl.{ty} {x}, {a}")}, {d(f"shr.{ty} {r.choice([x, x, y])}, {n - a if a else 0}")}')
        if k == 3:
            c = s.number(ty)
            q = d(f'{r.choice(["sdiv", "udiv"])}.{ty} {x}, {c}')
            return d(f'sub.{ty} {x}, {d(f"mul.{ty} {q}, {c}")}')
        if k == 4: return d(f'{r.choice(["sdiv", "udiv", "srem", "urem"])}.{ty} {x}, {s.number(ty)}')
        if k == 5: return d(f'{r.choice(["add", "sub"])}.{ty} {d(f"mul.{ty} {x}, {s.number(ty)}")}, {d(f"mul.{ty} {r.choice([x, y])}, {s.number(ty)}")}')
        if k == 6:
            c = s.define('i32', f'icmp.{r.choice(CC)}.{ty} {x}, {y}')
            return d(f'select.{ty} {c}, {r.choice([x, y])}, {r.choice([x, y])}')
        if k == 7:
            c = s.define('i32', f'icmp.{r.choice(CC)}.{ty} {x}, {r.choice([0, 0, -1, 1])}')
            m = d(f'neg.{ty} {x}')
            return d(f'select.{ty} {c}, {r.choice([m, x])}, {r.choice([m, x])}')
        if k == 8:
            m = d(f'sar.{ty} {x}, {n - 1}')
            return d(f'{r.choice(["sub", "xor"])}.{ty} {d(f"xor.{ty} {x}, {m}")}, {m}')
        if k == 9: return d(f'{r.choice(["and", "or", "xor"])}.{ty} {d(f"and.{ty} {x}, {s.number(ty)}")}, {d(f"and.{ty} {r.choice([x, y])}, {s.number(ty)}")}')
        if k == 10: return d(f'{r.choice(BIN[:3])}.{ty} {d(f"{r.choice(BIN[:3])}.{ty} {x}, {s.number(ty)}")}, {s.number(ty)}')
        if k == 11: return d(f'{r.choice(["and", "or", "xor"])}.{ty} {d(f"xor.{ty} {x}, -1")}, {r.choice([x, y])}')
        if k == 12:
            c = s.define('i32', f'icmp.{r.choice(CC)}.{ty} {x}, {s.number(ty)}')
            e = s.define('i32', f'icmp.{r.choice(CC)}.{ty} {x}, {s.number(ty)}')
            c = s.define('i32', f'{r.choice(["and", "or", "xor"])}.i32 {c}, {e}')
            return c if ty == 'i32' else s.define(ty, f'zext.i64 {c}')
        if k == 13:
            c = s.define('i32', f'icmp.{r.choice(CC)}.{ty} {d(f"add.{ty} {x}, {s.number(ty)}")}, {s.number(ty)}')
            return c if ty == 'i32' else s.define(ty, f'sext.i64 {c}')
        if k == 14:
            c = s.define('i32', f'icmp.{r.choice(CC)}.{ty} {d(f"{r.choice(["and", "shl", "shr", "mul", "sub"])}.{ty} {x}, {s.number(ty)}")}, {s.number(ty)}')
            return c if ty == 'i32' else s.define(ty, f'zext.i64 {c}')
        if k == 15:
            t = 'i64' if ty == 'i32' else 'i32'
            z = s.define(t, f'trunc.i32 {x}' if ty == 'i64' else f'{r.choice(["sext", "zext"])}.i64 {x}')
            z = s.define(t, f'{r.choice(BIN[:10])}.{t} {z}, {s.operand(t, 0.7)}')
            return d(f'trunc.i32 {z}' if ty == 'i32' else f'{r.choice(["sext", "zext"])}.i64 {z}')
        if k == 16: return d(f'{r.choice(["smin", "smax", "umin", "umax"])}.{ty} {d(f"{r.choice(["smin", "smax", "umin", "umax"])}.{ty} {x}, {s.number(ty)}")}, {s.number(ty)}')
        if k == 17: return d(f'{r.choice(UN)}.{ty} {d(f"{r.choice(UN)}.{ty} {x}")}')
        if k == 18: return d(f'{r.choice(["sub", "add"])}.{ty} {x}, {d(f"{r.choice(["and", "sub", "or", "add"])}.{ty} {x}, {y}")}')
        if k == 19:
            z = d(f'or.{ty} {d(f"shl.{ty} {d(f"and.{ty} {x}, 255")}, {8 * r.randrange(n // 8)}")}, {d(f"and.{ty} {d(f"shr.{ty} {x}, 8")}, 255")}')
            return z
        if k == 20:
            c = s.cond()
            return d(f'{r.choice(BIN[:10])}.{ty} {d(f"select.{ty} {c}, {s.number(ty)}, {s.number(ty)}")}, {s.number(ty)}')
        if k == 21:
            # Bytes in the other order
            z = None
            for i in range(n // 8):
                t = d(f'shr.{ty} {x}, {8 * i}')
                t = d(f'and.{ty} {t}, 255')
                t = d(f'shl.{ty} {t}, {n - 8 - 8 * i}')
                z = d(f'or.{ty} {z}, {t}') if z else t
            return z
        if k == 22: return d(f'{r.choice(["add", "sub"])}.{ty} {d(f"neg.{ty} {x}")}, {y}')
        if k == 23:
            c = s.belongs(ty)
            return c if ty == 'i32' else s.define(ty, f'zext.i64 {c}')
        if k in (24, 25):
            # Several values and numbers in any order
            l = [s.operand(ty, 0.3) for _ in range(r.randrange(3, 7))]
            while len(l) > 1:
                i = r.randrange(len(l) - 1)
                p, q = l.pop(i), l.pop(i)
                if p[0] != '%': p, q = q, p
                if p[0] != '%': p = d(f'const.{ty} {p}')
                l.insert(i, d(f'{r.choice(["add", "add", "sub"])}.{ty} {p}, {q}'))
            return l[0]
        return d(f'mul.{ty} {d(f"{r.choice(["add", "shl"])}.{ty} {x}, {a}")}, {s.number(ty)}')

    def belongs(s, ty):
        """Is a number one of a few, or in one of a few intervals?"""
        r = s.r
        x = s.value(ty)
        if r.random() < 0.6: x = s.define(ty, f'and.{ty} {x}, {r.choice([15, 63, 127, 255])}')
        if ty == 'i32' and r.random() < 0.3: ty, x = 'i64', s.define('i64', f'zext.i64 {x}')
        start = r.choice([0, 1, 9, 32, 48, 65, 97, r.randrange(200), -3])
        opposite = r.random() < 0.4
        tests = []
        for _ in range(r.randrange(2, 7)):
            lo = start + r.choice([0, 1, 2, 3, 4, 8, 16, 32, 64, r.randrange(80)])
            if r.random() < 0.6:
                tests.append(s.define('i32', f'icmp.{"ne" if opposite else "eq"}.{ty} {x}, {lo}'))
            else:
                n = r.choice([1, 2, 3, 10, 26, r.randrange(1, 70)])
                y = s.define(ty, f'add.{ty} {x}, {-lo}') if lo else x
                tests.append(s.define('i32', f'icmp.{"ugt" if opposite else "ult"}.{ty} {y}, {n - 1 if opposite else n}'))
        while len(tests) > 1:
            i = r.randrange(len(tests) - 1)
            p, q = tests.pop(i), tests.pop(i)
            tests.insert(i, s.define('i32', f'{"and" if opposite else "or"}.i32 {p}, {q}'))
        return tests[0]

    # ---- memory
    def make_slots(s):
        for _ in range(s.r.choice([0, 1, 1, 2, 3])):
            size = s.r.choice([4, 8, 8, 16, 16, 24, 32, 64])
            v = s.new()
            s.line(f'{v} = slot.i64 {size} align {s.r.choice([8, 16])}')
            s.slots.append((v, size, 'slot'))
            if s.r.random() < 0.2: s.line(f'extent {v}, {size // 4}, 4')
            if s.r.random() < 0.5: s.line(f'mfill {v}, {s.r.randrange(256)}, {size}')
            else:
                at = 0
                while at < size:
                    n = 8 if size - at >= 8 and s.r.random() < 0.7 else 4
                    s.line(f'store.{"i64" if n == 8 else "i32"} {s.operand("i64" if n == 8 else "i32")}, {v}[{at}]')
                    at += n

    def place(s, size, write):
        """An address with room for `size` bytes: text in brackets, flags"""
        r = s.r
        areas = [a for a in s.slots if a[1] >= size]
        if s.kind == 'any' or (s.kind == 'reads' and not write):
            areas += [('@' + n, k, m) for n, k, m in s.gen.data if k >= size and not (write and m == 'ro')]
        if not areas: return None
        base, room, mode = r.choice(areas)
        if base[0] == '@':
            a = s.new()
            s.line(f'{a} = addr.i64 {base}')
        else: a = base
        flags = ''
        if mode == 'ro' and r.random() < 0.5: flags += ' ro'
        if r.random() < 0.2: flags += ' nt'
        if base[0] == '@' and mode != 'ro' and r.random() < 0.5: flags += f' tag {1 + [n for n, _, _ in s.gen.data].index(base[1:])}'
        step = size if r.random() < 0.8 else 1
        if r.random() < 0.25 and room >= 2 * size:
            # A masked index, scaled or not
            count = room // size
            mask = (1 << (count.bit_length() - 1)) - 1
            i = s.define('i64', f'and.i64 {s.value("i64")}, {mask}')
            rest = room - (mask + 1) * size
            at = r.randrange(rest // size + 1) * size if rest else 0
            if r.random() < 0.3 and base[0] != '@':
                p = s.define('i64', f'shl.i64 {i}, {size.bit_length() - 1}')
                q = s.new()
                s.line(f'{q} = add.i64 {a}, {p}')
                return f'{q}[{at}]{flags}'
            return f'{a}[{i}*{size}+{at}]{flags}'
        at = r.randrange((room - size) // step + 1) * step
        if r.random() < 0.2:
            shift = r.randrange(room + 1)
            q = s.new()
            s.line(f'{q} = add.i64 {a}, {shift}')
            return f'{q}[{at - shift}]{flags}'
        return f'{a}[{at}]{flags}'

    def grid(s, write):
        """An access whose address is a sum of small multiples, as rows and columns make them; None = no place for it"""
        r = s.r
        areas = [d for d in s.gen.data if d[1] >= 24 and not (write and d[2] == 'ro')]
        if not areas or s.kind == 'pure' or (write and s.kind != 'any'): return None
        name, room, mode = r.choice(areas)
        size = r.choice([1, 2, 4, 8])
        left = (room - size) // size
        a = s.new()
        s.line(f'{a} = addr.i64 @{name}')
        index, bytes_ = [], [a]
        for _ in range(r.randrange(2, 5)):
            times = r.choice([1, 1, 2, 3, 4, 5, 8])
            most = r.choice([1, 1, 3])
            if times * most > left: continue
            left -= times * most
            v = s.value('i64')
            if r.random() < 0.3: v = s.define('i64', f'zext.i64 {s.value("i32")}')
            v = s.define('i64', f'and.i64 {v}, {most}')
            if r.random() < 0.3:
                k = s.define('i64', f'mul.i64 {v}, {times * size}')
                bytes_.append(k)
            else:
                index.append(s.define('i64', f'shl.i64 {v}, {times.bit_length() - 1}' if times & (times - 1) == 0 and r.random() < 0.5 else f'mul.i64 {v}, {times}') if times > 1 else v)
        def add(l):
            # Addresses are no numbers: nothing else may read these sums
            while len(l) > 1:
                i = r.randrange(len(l) - 1)
                p, q, t = l.pop(i), l.pop(i), s.new()
                s.line(f'{t} = add.i64 {p}, {q}')
                l.insert(i, t)
            return l[0]
        rest = r.randrange(left + 1) if r.random() < 0.5 else 0
        if index:
            if rest and r.random() < 0.5:
                index.insert(r.randrange(len(index) + 1), s.define('i64', f'const.i64 {rest}'))
                rest = 0
            i = add(index)
            if r.random() < 0.7: return f'{add(bytes_)}[{i}*{size}+{rest * size}]', size
            bytes_.append(s.define('i64', f'mul.i64 {i}, {size}'))
        return f'{add(bytes_)}[{rest * size}]', size

    def grids(s):
        """A few accesses like that, next to each other"""
        r = s.r
        for _ in range(r.randrange(1, 4)):
            write = r.random() < 0.4
            g = s.grid(write)
            if not g: return
            place, size = g
            ty = 'i64' if size == 8 or r.random() < 0.5 else 'i32'
            form = r.choice({1: ['u8', 'i8'], 2: ['u16', 'i16'], 4: ['u32', 'i32'], 8: ['i64']}[size])
            if write: s.line(f'store.{form} {s.value(ty)}, {place}')
            else: s.define(ty, f'load.{form}.{ty} {place}')

    def load(s):
        f = s.format()
        p = s.place(FORMATS[f], False)
        if not p: return
        if f in ('f16', 'f32', 'f64'):
            ty = 'f64' if f == 'f64' else 'f32'
            s.tame(ty, s.define(ty, f'load.{f} {p}'))
        elif f == 'v': s.define('v', f'load.v {p}')
        elif FORMATS[f] <= 4 and s.r.random() < 0.4: s.define('i32', f'load.{f}.i32 {p}')
        else: s.define('i64', f'load.{f} {p}')

    def format(s):
        l = ['u8', 'i8', 'u16', 'i16', 'u32', 'i32', 'i32', 'i64', 'i64', 'i64']
        if s.gen.floats: l += ['f16', 'f32', 'f32', 'f64', 'f64']
        if s.gen.vectors: l += ['v', 'v']
        return s.r.choice(l)

    def store(s):
        f = s.format()
        if f in ('f16', 'f32', 'f64'): v = s.tame('f64' if f == 'f64' else 'f32', s.value('f64' if f == 'f64' else 'f32'))
        elif f == 'v': v = s.value('v')
        elif f == 'i64': v = s.operand('i64', 0.2)
        else: v = s.value(s.r.choice(['i32', 'i64']))
        p = s.place(FORMATS[f], True)
        if p: s.line(f'store.{f} {v}, {p}')

    def bulk(s):
        """mcopy and mfill"""
        r = s.r
        n = r.choice([1, 2, 3, 4, 5, 7, 8, 8, 12, 16, 16, 24, 32])
        to = s.area(n, True)
        if not to: return
        count = str(n)
        if r.random() < 0.15: count = s.define('i64', f'and.i64 {s.value("i64")}, {(1 << (n.bit_length() - 1)) - 1}')
        if r.random() < 0.4:
            s.line(f'mfill {to}, {s.operand("i64", 0.7)}, {count}')
            return
        source = s.area(n, False)
        if source: s.line(f'mcopy {to}, {source}, {count}')

    def area(s, n, write):
        areas = [a for a in s.slots if a[1] >= n]
        if s.kind == 'any' or (s.kind == 'reads' and not write): areas += [('@' + d, k, m) for d, k, m in s.gen.data if k >= n and not (write and m == 'ro')]
        if not areas: return None
        base, room, _ = s.r.choice(areas)
        if base[0] == '@':
            a = s.new()
            s.line(f'{a} = addr.i64 {base}')
            base = a
        at = s.r.randrange(room - n + 1)
        if at == 0: return base
        q = s.new()
        s.line(f'{q} = add.i64 {base}, {at}')
        return q

    def atomic(s):
        r = s.r
        l = [d for d in s.gen.data if d[2] == 'rw' and d[1] >= 8]
        if s.kind != 'any' or not l: return
        d = r.choice(l)
        a = s.new()
        s.line(f'{a} = addr.i64 @{d[0]}')
        at = 8 * r.randrange(d[1] // 8)
        if at:
            b = s.new()
            s.line(f'{b} = add.i64 {a}, {at}')
            a = b
        k = r.randrange(6)
        if k == 0: s.define('i64', f'aload.i64 {a}')
        elif k == 1: s.line(f'astore {a}, {s.value("i64")}')
        elif k == 2: s.line('fence')
        elif k == 3: s.define('i64', f'acas.i64 {a}, {s.value("i64")}, {s.value("i64")}')
        else: s.define('i64', f'{r.choice(["aadd", "aand", "aor", "axor", "aswap"])}.i64 {a}, {s.value("i64")}')

    # ---- checks and calls
    def check(s):
        r = s.r
        if s.gen.total: return
        k = r.randrange(10)
        site = r.randrange(1, 90)
        ty = r.choice(['i32', 'i64'])
        safe = r.random() < 0.8
        if k < 3:
            n = 1 << r.randrange(1, 12)
            x = s.value('i64')
            if safe: x = s.define('i64', f'and.i64 {x}, {n - 1}')
            s.line(f'chkidx {x}, {r.choice([n, n, n + 1, s.gen.big(s, n)])}, site {site}')
        elif k < 8:
            op = r.choice(['saddt', 'ssubt', 'smult', 'uaddt', 'usubt', 'umult'])
            a, b = s.value(ty), s.operand(ty, 0.6)
            if safe:
                m = r.choice([255, 4095, 32767])
                a = s.define(ty, f'and.{ty} {a}, {m}')
                if b[0] == '%': b = s.define(ty, f'and.{ty} {b}, {m}')
                elif op[0] == 'u' or op == 'smult': b = str(abs(int(b)) & 1023)
                elif ty == 'i32' and abs(int(b)) > 1 << 30: b = '77'
                elif abs(int(b)) > 1 << 62: b = '99'
                if op == 'usubt': a = s.define(ty, f'or.{ty} {a}, 65536')
            s.define(ty, f'{op}.{ty} {a}, {b}, site {site}')
        else:
            c = s.cond()
            if safe:
                x = s.define('i64', f'and.i64 {s.value("i64")}, 1023')
                c = s.define('i32', f'icmp.{r.choice(["lt", "le", "ult"])}.i64 {x}, {r.choice([1024, 2000])}')
            s.line(f'chk {c}, site {site}')

    def call(s, leaf=False):
        r = s.r
        rank = {'pure': 0, 'reads': 1, 'any': 2}
        l = [f for f in s.gen.funcs if rank[f.kind] <= rank[s.kind] and (f.total or not s.gen.total)]
        if not l or s.budget <= 0: return
        f = r.choice(l)
        s.budget -= f.weight
        args = ', '.join(s.arguments(f))
        attr = ''
        if f.kind != 'any' and r.random() < 0.7: attr = ' ' + f.kind
        if f.total and r.random() < 0.7: attr += ' total'
        v = s.new()
        if not f.rets:
            s.line(f'call @{f.name}({args}){attr}')
            return
        if r.random() < 0.1:
            p = s.new()
            s.line(f'{p} = addr.i64 @{f.name}')
            s.line(f'{v} = callp.{f.rets[0]}({p}{", " if args else ""}{args}){attr}')
        else: s.line(f'{v} = call.{f.rets[0]} @{f.name}({args}){attr}')
        s.scope.append((f.rets[0], v))
        for i, t in enumerate(f.rets[1:], 1):
            if r.random() < 0.7:
                p = s.new()
                s.line(f'{p} = proj.{t} {v}, {i}')
                s.scope.append((t, p))
        for t, x in s.scope[-len(f.rets):]:
            if t in ('f32', 'f64') and r.random() < 0.3: s.tame(t, x)

    def arguments(s, f):
        l = []
        for i, t in enumerate(f.params):
            if i in f.fixed: l.append(str(f.fixed[i]))
            elif t == 'i64': l.append(s.operand(t, 0.4))
            else: l.append(s.make(t) if s.r.random() < 0.3 else s.value(t))
        # A function that calls itself takes the number of rounds first
        if f.rounds and f is not s: l[0] = str(s.r.randrange(0, 5)) if s.r.random() < 0.5 else s.define('i64', f'and.i64 {s.value("i64")}, 3')
        return l

    def recursive(s, others):
        """Ends when the first parameter reaches 0; calls itself or a function of `others`, at the end or in the middle"""
        r = s.r
        s.head()
        if r.random() < 0.3: s.make_slots()
        n = s.scope[0][1]
        c = s.define('i32', f'icmp.{r.choice(["le", "lt"])}.i64 {n}, {r.choice([0, 0, 1])}')
        out, go = s.fresh(), s.fresh()
        s.line(f'br {c}, {out}, {go}')
        s.block(out)
        keep = len(s.scope)
        for _ in range(r.randrange(0, 3)): s.simple()
        s.results()
        del s.scope[keep:]
        s.block(go)
        for _ in range(r.randrange(0, 5)): s.simple()
        if r.random() < 0.3: s.branch(1)
        for k in range(r.choice([1, 1, 2])):
            f = r.choice(others)
            m = s.define('i64', f'sub.i64 {n}, 1')
            args = s.arguments(f)
            args[0] = m
            # Some parameters are handed on as they came
            for i in range(1, len(args)):
                if i < len(s.params) and f.params[i] == s.params[i] and i not in f.fixed and r.random() < 0.5: args[i] = [v for _, v in s.scope][i]
            v = s.new()
            s.line(f'{v} = call.{f.rets[0]} @{f.name}({", ".join(args)})' if f.rets else f'call @{f.name}({", ".join(args)})')
            mine = [(f.rets[0], v)] if f.rets else []
            for i, t in enumerate(f.rets[1:], 1):
                p = s.new()
                s.line(f'{p} = proj.{t} {v}, {i}')
                mine.append((t, p))
            if r.random() < 0.5 and f.rets == s.rets:
                s.line('ret ' + ', '.join(p for _, p in mine) if mine else 'ret')
                return
            s.scope += mine
            for _ in range(r.randrange(0, 3)): s.simple()
        s.results()

    def show(s):
        if s.kind != 'any': return
        ty = s.r.choice(['i64', 'i64', 'i32'] + (['f64', 'f32'] if s.gen.floats else []))
        s.show_value(ty, s.value(ty))

    def show_value(s, ty, v):
        if ty == 'i32': v = s.define('i64', f'sext.i64 {v}')
        if ty == 'f32': v, ty = s.define('f64', f'fext.f64 {v}'), 'f64'
        if ty == 'v':
            for i in (0, 1): s.show_value('i64', s.define('i64', f'vext.i64.2d {v}, {i}'))
            return
        if ty == 'f64': s.line(f'callx @rt_test_print_f64({s.tame("f64", v)})')
        else: s.line(f'callx @rt_test_print({v})')

    # ---- relations between integers
    def related(s, depth):
        """Nested conditions over a few numbers; inside, more comparisons of the same numbers are added up"""
        r = s.r
        ty = r.choice(['i64', 'i64', 'i32'])
        pool = [s.value(ty, False) for _ in range(3)]
        if r.random() < 0.7: pool = [s.define(ty, f'and.{ty} {x}, {r.choice([3, 7, 15, 1023])}') for x in pool]
        for _ in range(r.randrange(0, 3)):
            x, y = r.choice(pool), r.choice(pool)
            c = str(r.choice([0, 1, 1, 2, -1, -1, -2, 5]))
            pool.append(s.define(ty, r.choice([f'add.{ty} {x}, {c}', f'sub.{ty} {x}, {c}', f'sub.{ty} {x}, {y}', f'add.{ty} {x}, {y}', f'smin.{ty} {x}, {y}', f'smax.{ty} {x}, {y}',
                                               f'and.{ty} {x}, {y}', f'shr.{ty} {x}, 1', f'sar.{ty} {x}, 1', f'urem.{ty} {x}, {y}', f'or.{ty} {x}, {y}', f'abs.{ty} {x}', f'sdiv.{ty} {x}, 2'])))
        total = s.define('i64', 'const.i64 0')
        ends = []
        end = s.fresh()
        keep = len(s.scope)
        for _ in range(r.randrange(1, 5)):
            c = s.define('i32', f'icmp.{r.choice(CC)}.{ty} {r.choice(pool)}, {r.choice(pool + [str(r.choice([0, 1, 5, 10, -1]))])}')
            if r.random() < 0.2:
                e = s.define('i32', f'icmp.{r.choice(CC)}.{ty} {r.choice(pool)}, {r.choice(pool)}')
                c = s.define('i32', f'{r.choice(["and", "or"])}.i32 {c}, {e}')
            inside = s.fresh()
            ends.append((s.label, total))
            way = [inside, end]
            if r.random() < 0.5: way.reverse()
            s.line(f'br {c}, {way[0]}, {way[1]}')
            s.block(inside)
            if r.random() < 0.4:
                x, y = r.choice(pool), r.choice(pool)
                pool.append(s.define(ty, r.choice([f'add.{ty} {x}, 1', f'sub.{ty} {x}, 1', f'sub.{ty} {x}, {y}', f'smax.{ty} {x}, {y}'])))
            for _ in range(r.randrange(1, 4)):
                x, y = r.choice(pool), r.choice(pool)
                if r.random() < 0.5: x = s.define(ty, f'add.{ty} {x}, {r.choice([1, 2, -1, -2])}')
                k = s.define('i32', f'icmp.{r.choice(CC)}.{ty} {x}, {r.choice([y, y, y, "0", "7"])}')
                z = s.define('i64', f'zext.i64 {k}')
                total = s.define('i64', f'mul.i64 {total}, 3')
                total = s.define('i64', f'add.i64 {total}, {z}')
            if r.random() < 0.3 and not s.gen.total:
                m = s.define(ty, f'smax.{ty} {r.choice(pool)}, {r.choice(pool)}')
                t = s.define(ty, f'{r.choice(["saddt", "ssubt", "smult"])}.{ty} {m}, {r.choice([1, 2])}, site {r.randrange(1, 90)}')
                pool.append(t)
        ends.append((s.label, total))
        s.line(f'jmp {end}')
        s.block(end)
        del s.scope[keep:]
        v = s.new()
        s.line(f'{v} = phi.i64 ' + ' '.join(f'[{b} {x}]' for b, x in ends))
        s.scope.append(('i64', v))

    def table(s):
        """An area of numbers and its length, which only memory knows"""
        d = s.r.choice([d for d in s.gen.data if d[1] >= 16])
        a = s.new()
        s.line(f'{a} = addr.i64 @{d[0]}')
        q = s.new()
        s.line(f'{q} = addr.i64 @lens')
        n = s.define('i64', f'load.i64 {q}[{8 * [x[0] for x in s.gen.data].index(d[0])}]')
        return a, n, d[2] != 'ro'

    def access(s, a, n, i, write, value):
        s.line(f'chkidx {i}, {n}, site {s.r.randrange(1, 90)}')
        if write and s.r.random() < 0.3:
            s.line(f'store.i64 {value}, {a}[{i}*8]')
            return value
        x = s.define('i64', f'load.i64 {a}[{i}*8]')
        y = s.define('i64', f'mul.i64 {value}, 31')
        return s.define('i64', f'add.i64 {y}, {x}')

    def scan(s):
        """A loop over an area with index checks; the limits are right most of the time"""
        r = s.r
        if s.kind == 'pure' or s.gen.total or not [d for d in s.gen.data if d[1] >= 16]: return
        a, n, w = s.table()
        w = w and s.kind == 'any'
        head, body, end = s.fresh(), s.fresh(), s.fresh()
        i, j, acc, i2, j2, acc2 = (s.new() for _ in range(6))
        near = r.choice([0, 0, 0, 1, 1, -1])
        shape = r.randrange(6)
        def step(x, c):
            op = r.choice(['add', 'saddt', 'ssubt'])
            if op == 'add': return s.define('i64', f'add.i64 {x}, {c}')
            if op == 'saddt': return s.define('i64', f'saddt.i64 {x}, {c}, site {r.randrange(1, 90)}')
            return s.define('i64', f'ssubt.i64 {x}, {-c}, site {r.randrange(1, 90)}')
        entry = s.label
        zero = s.define('i64', 'const.i64 0')
        wild = r.random() < 0.15
        lo0, hi0 = '0', n
        if shape == 1: lo0 = str(max(near, 0)) if not wild else '-1'
        if shape in (2, 3): hi0 = step(n, -1)
        if shape == 4: lo0 = str(r.choice([0, 1, 2]))
        entry = s.label
        s.line(f'jmp {head}')
        s.block(head)
        spot = len(s.lines)
        s.lines += ['', '', '']
        keep = len(s.scope)
        i2 = j2 = None
        latch = []
        if shape == 0:
            # for i in 0..n
            c = s.define('i32', f'icmp.{r.choice(["lt", "lt", "ne", "le"] if wild else ["lt", "lt", "ult"])}.i64 {i}, {n}')
            s.line(f'br {c}, {body}, {end}')
            s.block(body)
            t = s.access(a, n, i, w, acc)
            if r.random() < 0.5: t = s.access(a, n, i, w, t)
            latch.append((s.label, step(i, r.choice([1, 1, 2, 3])), j, t))
        elif shape == 1:
            # neighbours
            limit = step(n, -abs(near)) if near else n
            c = s.define('i32', f'icmp.lt.i64 {i}, {limit}')
            s.line(f'br {c}, {body}, {end}')
            s.block(body)
            t = acc
            for k in r.sample([-1, 0, 1, 2] if wild else ([-1, 0, 1] if near > 0 else [0, 1] if near < 0 else [0]), 1 if near == 0 and not wild else 2):
                t = s.access(a, n, step(i, k) if k else i, w, t)
            latch.append((s.label, step(i, 1), j, t))
        elif shape == 2:
            # from both ends
            c = s.define('i32', f'icmp.{"le" if wild else "lt"}.i64 {i}, {j}')
            s.line(f'br {c}, {body}, {end}')
            s.block(body)
            t = s.access(a, n, i, w, acc)
            t = s.access(a, n, j, w, t)
            latch.append((s.label, step(i, 1), step(j, -1), t))
        elif shape == 3:
            # downwards
            c = s.define('i32', f'icmp.{r.choice(["ge", "ge", "gt"])}.i64 {j}, {"-1" if wild else "0"}')
            s.line(f'br {c}, {body}, {end}')
            s.block(body)
            t = s.access(a, n, j, w, acc)
            latch.append((s.label, i, step(j, -r.choice([1, 1, 2])), t))
        elif shape == 4:
            # groups of a few
            c = s.define('i32', f'icmp.{"le" if not wild else "lt"}.i64 {step(i, r.choice([2, 2, 1]))}, {n}')
            s.line(f'br {c}, {body}, {end}')
            s.block(body)
            t = acc
            for k in range(2): t = s.access(a, n, step(i, k) if k else i, w, t)
            latch.append((s.label, step(i, 2), j, t))
        else:
            # halving
            c = s.define('i32', f'icmp.{"le" if wild else "lt"}.i64 {i}, {j}')
            s.line(f'br {c}, {body}, {end}')
            s.block(body)
            if r.random() < 0.6:
                d = s.define('i64', f'ssubt.i64 {j}, {i}, site {r.randrange(1, 90)}')
                h = s.define('i64', r.choice([f'sdiv.i64 {d}, 2', f'shr.i64 {d}, 1', f'sar.i64 {d}, 1', f'sdiv.i64 {d}, 3']))
                m = s.define('i64', r.choice([f'add.i64 {i}, {h}', f'saddt.i64 {i}, {h}, site 7']))
            else:
                d = s.define('i64', f'saddt.i64 {i}, {j}, site {r.randrange(1, 90)}')
                m = s.define('i64', r.choice([f'sdiv.i64 {d}, 2', f'shr.i64 {d}, 1']))
            s.line(f'chkidx {m}, {n}, site {r.randrange(1, 90)}')
            x = s.define('i64', f'load.i64 {a}[{m}*8]')
            c = s.define('i32', f'icmp.lt.i64 {x}, {s.value("i64")}')
            up, down = s.fresh(), s.fresh()
            s.line(f'br {c}, {up}, {down}')
            s.block(up)
            latch.append((up, step(m, 1), j, acc))
            s.line(f'jmp {head}')
            s.block(down)
            latch.append((down, i, m if not wild else step(m, -1), s.define('i64', f'add.i64 {acc}, {m}')))
        s.line(f'jmp {head}')
        s.lines[spot] = f'  {i} = phi.i64 [{entry} {lo0}] ' + ' '.join(f'[{b} {x}]' for b, x, _, _ in latch)
        s.lines[spot + 1] = f'  {j} = phi.i64 [{entry} {hi0}] ' + ' '.join(f'[{b} {x}]' for b, _, x, _ in latch)
        s.lines[spot + 2] = f'  {acc} = phi.i64 [{entry} {zero}] ' + ' '.join(f'[{b} {x}]' for b, _, _, x in latch)
        s.block(end)
        del s.scope[keep:]
        s.scope += [('i64', i), ('i64', acc)]

    def runs(s):
        """A run of elements in one of two places, with a statement how far it goes; then loops that are left early or
        skip elements. In one arm the length fits the small place, elsewhere it does not"""
        r = s.r
        size = r.choice([1, 1, 2, 4, 8])
        areas = [d for d in s.gen.data if d[1] >= 16]
        if s.kind == 'pure' or not areas: return
        small, large = r.choice(areas), r.choice(areas)
        def address(d):
            a = s.new()
            s.line(f'{a} = addr.i64 @{d[0]}')
            return a
        def told(a, n):
            if r.random() < 0.7: s.line(f'extent {a}, {n}, {size}')
        a, b = address(small), address(large)
        k, k2 = small[1] // size, large[1] // size
        keep = len(s.scope)
        n = s.define('i64', f'and.i64 {s.value("i64")}, {r.choice([15, 63, 255])}')
        if r.random() < 0.2: n = s.define('i64', f'const.i64 {r.randrange(2 * k + 1)}')
        yes, no, end = s.fresh(), s.fresh(), s.fresh()
        c = s.define('i32', f'icmp.{r.choice(["le", "ule"])}.i64 {n}, {k}')
        s.line(f'br {c}, {yes}, {no}')
        inner = len(s.scope)
        s.block(yes)
        told(a, n)
        if r.random() < 0.3: s.walk(a, n, None, size, small[2] != 'ro')
        one = s.label
        s.line(f'jmp {end}')
        del s.scope[inner:]
        s.block(no)
        if r.random() < 0.4: s.walk(a, n, k, size, small[2] != 'ro')
        m = s.define('i64', f'smin.i64 {n}, {k2}')
        told(b, m)
        two = s.label
        s.line(f'jmp {end}')
        del s.scope[inner:]
        s.found = []
        s.block(end)
        p, l = s.new(), s.new()
        s.line(f'{p} = phi.i64 [{one} {a}] [{two} {b}]')
        s.line(f'{l} = phi.i64 [{one} {n}] [{two} {m}]')
        told(p, l)
        may = small[2] != 'ro' and large[2] != 'ro'
        for _ in range(r.randrange(1, 3)):
            way = r.randrange(4)
            if way < 2: s.walk(p, l, None, size, may)
            elif way == 2: s.walk(a, n, k, size, small[2] != 'ro')
            else: s.walk(b, n, k2, size, large[2] != 'ro')
        del s.scope[keep:]
        s.scope += s.found
        s.found = []

    def walk(s, p, n, guard, size, write):
        """A loop over n elements from p on; with a guard only elements below it exist"""
        r = s.r
        write = write and s.kind == 'any' and r.random() < 0.4
        head, body, end, skip, latch = (s.fresh() for _ in range(5))
        i, i2, acc, acc2 = (s.new() for _ in range(4))
        form = {1: r.choice(['u8', 'i8']), 2: r.choice(['u16', 'i16']), 4: 'i32', 8: 'i64'}[size]
        t = s.value('i64')
        zero = s.define('i64', 'const.i64 0')
        if form[0] == 'u': t = s.define('i64', f'and.i64 {t}, {(1 << 8 * size) - 1}')
        entry = s.label
        s.line(f'jmp {head}')
        s.block(head)
        spot = len(s.lines)
        s.lines += ['', '']
        keep = len(s.scope)
        c = s.define('i32', f'icmp.lt.i64 {i}, {n}')
        s.line(f'br {c}, {body}, {end}')
        s.block(body)
        find = r.random() < 0.5
        into, now = latch, acc
        ways = []
        if guard is not None:
            inside = s.fresh()
            c = s.define('i32', f'icmp.lt.i64 {i}, {guard}')
            s.line(f'br {c}, {inside}, {latch}')
            ways.append((s.label, acc))
            s.block(inside)
        x = s.define('i64', f'load.{form} {p}[{i}*{size}]')
        if find:
            out = s.fresh()
            c = s.define('i32', f'icmp.eq.i64 {x}, {t}')
            s.line(f'br {c}, {end}, {out}')
            left = s.label
            s.block(out)
        y = s.define('i64', f'{r.choice(["add", "add", "xor", "smax"])}.i64 {acc}, {x}')
        if write:
            c = s.define('i32', f'icmp.{r.choice(["gt", "ne", "lt"])}.i64 {x}, {r.choice([0, 1, 100])}')
            if r.random() < 0.5:
                there, on = s.fresh(), s.fresh()
                s.line(f'br {c}, {there}, {on}')
                s.block(there)
                s.line(f'store.{form} {t}, {p}[{i}*{size}]')
                s.line(f'jmp {on}')
                s.block(on)
            else: s.line(f'store.{form} {y}, {p}[{i}*{size}]')
        s.line(f'jmp {latch}')
        ways.append((s.label, y))
        s.block(latch)
        s.line(f'{acc2} = phi.i64 ' + ' '.join(f'[{b} {v}]' for b, v in ways))
        s.line(f'{i2} = add.i64 {i}, 1')
        s.line(f'jmp {head}')
        s.lines[spot] = f'  {i} = phi.i64 [{entry} 0] [{latch} {i2}]'
        s.lines[spot + 1] = f'  {acc} = phi.i64 [{entry} {zero}] [{latch} {acc2}]'
        s.block(end)
        del s.scope[keep:]
        at, sum_ = s.new(), s.new()
        others = f' [{left} {i}]' if find else ''
        s.line(f'{at} = phi.i64 [{head} {i}]{others}')
        others = f' [{left} {acc}]' if find else ''
        s.line(f'{sum_} = phi.i64 [{head} {acc}]{others}')
        s.found += [('i64', at), ('i64', sum_)]

    def nearby(s):
        """Checks of neighbours in one block, some of them out of order"""
        r = s.r
        if s.kind == 'pure' or s.gen.total or not [d for d in s.gen.data if d[1] >= 16]: return
        a, n, w = s.table()
        w = w and s.kind == 'any'
        if r.random() < 0.4: base = None
        else: base = s.define('i64', f'and.i64 {s.value("i64")}, {r.choice([1, 1, 3])}')
        t = s.value('i64')
        for k in r.choice([[0, 1], [1, 0], [0, 1, 2], [2, 0, 1], [0, 1, 2, 3], [0, 3]]):
            i = str(k) if base is None else s.define('i64', f'add.i64 {base}, {k}') if k else base
            if base is None: i = s.define('i64', f'const.i64 {k}')
            t = s.access(a, n, i, w, t)
            if r.random() < 0.15: s.show()

    # ---- statements
    def pick_type(s):
        l = ['i64'] * 5 + ['i32'] * 4
        if s.gen.floats: l += ['f64', 'f64', 'f32']
        if s.gen.vectors: l += ['v']
        return s.r.choice(l)

    def simple(s):
        k = s.r.randrange(100)
        if k < 50: s.expr(s.pick_type())
        elif k < 64 and s.cells:
            name = s.r.choice(list(s.cells))
            ty = s.cells[name][0]
            s.cells[name] = (ty, s.expr(ty))
        elif k < 67: s.grids()
        elif k < 74: s.load()
        elif k < 84: s.store()
        elif k < 87: s.bulk()
        elif k < 93: s.check()
        elif k < 96: s.call()
        elif k < 97: s.atomic()
        else: s.show()

    def body(s, n, depth):
        """n statements; s.dead tells whether the end is reached"""
        keep = len(s.scope)
        for _ in range(n):
            if s.dead: break
            k = s.r.randrange(100)
            if depth <= 0 or k < 72: s.simple()
            elif k < 84: s.branch(depth)
            elif k < 92: s.loop(depth)
            elif k < 95: s.switch(depth)
            elif k < 97 and s.loops: s.leave()
            elif k < 98: s.early()
            elif k < 99: s.panic()
            else: s.simple()
        del s.scope[keep:]

    def merge(s, ways, label):
        """Starts block `label`, reached from every (block, cells) of ways"""
        s.block(label)
        s.dead = not ways
        if s.dead: return
        for name in list(s.cells):
            ty = s.cells[name][0]
            l = [(b, c[name][1]) for b, c in ways]
            if len(set(v for _, v in l)) == 1 and s.r.random() < 0.8:
                s.cells[name] = (ty, l[0][1])
                continue
            v = s.new()
            s.line(f'{v} = phi.{ty} ' + ' '.join(f'[{b} {x}]' for b, x in l))
            s.cells[name] = (ty, v)

    def branch(s, depth):
        r = s.r
        c = s.cond()
        yes, no, end = s.fresh(), s.fresh(), s.fresh()
        other = r.random() < 0.6
        ways = []
        before = dict(s.cells)
        if not other:
            ways.append((s.label, before))
            if r.random() < 0.5: s.line(f'br {c}, {yes}, {end}')
            else: s.line(f'br {c}, {end}, {yes}')
        else: s.line(f'br {c}, {yes}, {no}')
        for label in ([yes, no] if other else [yes]):
            s.block(label)
            s.cells = dict(before)
            s.body(r.randrange(0, 5), depth - 1)
            if not s.dead:
                ways.append((s.label, dict(s.cells)))
                s.line(f'jmp {end}')
            s.dead = False
        s.finish(ways, end)

    def finish(s, ways, end):
        if ways: s.merge(ways, end)
        else: s.dead = True

    def loop(s, depth):
        r = s.r
        if len(s.loops) >= 3: return
        head, inner, end = s.fresh(), s.fresh(), s.fresh()
        rounds = r.choice([1, 2, 3, 5, 8])
        entry = s.label
        s.line(f'jmp {head}')
        s.block(head)
        before = dict(s.cells)
        step = r.choice([1, 1, 1, 2, 3])
        i, nxt = s.new(), s.new()
        start = s.number('i64') if r.random() < 0.2 else str(r.choice([0, 0, 1, -3]))
        limit = wrap(int(start) + rounds * step, 'i64')
        if limit < int(start): start, limit = '0', rounds * step
        # Phis for all cells and for the counter, their last pairs come at the end
        spots = {'%i': (len(s.lines), i, 'i64', start)}
        s.lines.append('')
        for name, (ty, v) in before.items():
            p = s.new()
            spots[name] = (len(s.lines), p, ty, v)
            s.lines.append('')
            s.cells[name] = (ty, p)
        s.scope.append(('i64', i))
        keep = len(s.scope)
        ctx = dict(latch=s.fresh(), end=end, back=[], out=[])
        shape = r.randrange(3)
        s.budget, saved = s.budget // max(rounds, 1), s.budget
        if shape < 2:
            c = s.new()
            s.line(f'{c} = icmp.{r.choice(["lt", "ne"] if step == 1 else ["lt"])}.i64 {i}, {limit}')
            s.line(f'br {c}, {inner}, {end}')
            ctx['out'].append((s.label, dict(s.cells)))
            s.block(inner)
        s.loops.append(ctx)
        s.body(r.randrange(1, 6), depth - 1)
        if not s.dead:
            ctx['back'].append((s.label, dict(s.cells)))
            s.line(f'jmp {ctx["latch"]}')
        s.loops.pop()
        if ctx['back']:
            s.merge(ctx['back'], ctx['latch'])
            s.line(f'{nxt} = add.i64 {i}, {step}')
            back = [s.label]
            if shape == 2:
                c = s.new()
                s.line(f'{c} = icmp.lt.i64 {nxt}, {limit}')
                s.line(f'br {c}, {head}, {end}')
                ctx['out'].append((s.label, dict(s.cells)))
            else: s.line(f'jmp {head}')
        else: back = []
        last = dict(s.cells)
        for name, (at, p, ty, v) in spots.items():
            now = nxt if name == '%i' else last[name][1]
            s.lines[at] = f'  {p} = phi.{ty} [{entry} {v}]' + ''.join(f' [{b} {now}]' for b in back)
        s.budget = saved // 2
        s.dead = False
        del s.scope[keep:]
        s.finish(ctx['out'], end)
        # The counter does not reach the end when the loop was left from inside its first round
        if shape == 2 and not s.dead: s.scope = [x for x in s.scope if x[1] != i or True]

    def leave(s):
        ctx = s.r.choice(s.loops)
        way = s.r.random() < 0.5
        c = s.cond()
        out, stay = s.fresh(), s.fresh()
        s.line(f'br {c}, {out}, {stay}')
        s.block(out)
        ctx['out' if way else 'back'].append((out, dict(s.cells)))
        s.line(f'jmp {ctx["end"] if way else ctx["latch"]}')
        s.block(stay)

    def early(s):
        c = s.cond()
        out, stay = s.fresh(), s.fresh()
        s.line(f'br {c}, {out}, {stay}')
        s.block(out)
        keep = len(s.scope)
        s.results()
        del s.scope[keep:]
        s.block(stay)

    def panic(s):
        """A rare way out: a trap or a function that does not return"""
        if s.gen.total: return
        c = s.define('i32', f'icmp.eq.i64 {s.value("i64")}, {s.r.getrandbits(40)}')
        out, stay = s.fresh(), s.fresh()
        s.line(f'br {c}, {out}, {stay}')
        s.block(out)
        if s.kind == 'any' and s.r.random() < 0.5:
            s.line(f'call @panic({s.value("i64")}) noret cold')
            s.line('unreachable')
        else: s.line(f'trap site {s.r.randrange(1, 90)}')
        s.block(stay)

    def switch(s, depth):
        r = s.r
        x = s.define('i64', f'{r.choice(["and", "urem"])}.i64 {s.value("i64")}, {r.choice([3, 7, 5, 15])}')
        ways, before, end = [], dict(s.cells), s.fresh()
        labels = [s.fresh() for _ in range(r.randrange(1, 5))]
        cases = r.sample(range(-1, 12), r.randrange(1, 8))
        other = r.choice(labels + [end])
        if other == end: ways.append((s.label, before))
        pairs = [(k, r.choice(labels + [end])) for k in cases]
        ways += [(s.label, before) for _, t in pairs if t == end]
        s.line(f'switch {x}, {other} ' + ' '.join(f'[{k} {b}]' for k, b in pairs))
        for b in labels:
            if b != other and b not in [t for _, t in pairs]: continue
            s.block(b)
            s.cells = dict(before)
            s.body(r.randrange(0, 3), depth - 1)
            if not s.dead:
                ways.append((s.label, dict(s.cells)))
                s.line(f'jmp {end}')
            s.dead = False
        s.finish(ways, end)

    def results(s):
        l = []
        for t in s.rets:
            v = s.value(t)
            if t in ('f32', 'f64'): v = s.tame(t, v)
            l.append(v)
        s.line('ret ' + ', '.join(l) if l else 'ret')

    def head(s):
        s.block()
        for i, t in enumerate(s.params):
            v = s.new()
            s.line(f'{v} = param.{t} {i}')
            s.scope.append((t, v))

    def structured(s, size):
        s.head()
        s.make_slots()
        for i in range(s.r.randrange(1, 6)):
            t = s.pick_type()
            s.cells[f'c{i}'] = (t, s.value(t))
        for _ in range(size):
            if not s.dead: s.top()
        if not s.dead: s.results()

    def top(s):
        """Statements of the outermost level; their values stay visible"""
        k = s.r.randrange(100)
        if s.r.random() < s.gen.facts:
            if k < 60: s.related(3)
            elif k < 90: s.scan()
            else: s.nearby()
        elif k < 6: s.runs()
        elif k < 55: s.simple()
        elif k < 72: s.branch(3)
        elif k < 88: s.loop(3)
        elif k < 93: s.switch(2)
        elif k < 96: s.early()
        else: s.panic()

    # ---- any graph
    def graph(s, count):
        """Blocks that lead anywhere; a counter in every block ends the program"""
        r = s.r
        s.head()
        s.make_slots()
        for _ in range(4): s.expr(s.pick_type())
        entry = s.label
        names = [s.fresh() for _ in range(count)]
        stop = s.fresh()
        fuel = s.r.choice([6, 12, 20])
        ends = {}
        for b in names:
            k = r.randrange(100)
            t = [r.choice(names) for _ in range(5)]
            if k < 60: ends[b] = t[:2]
            elif k < 85: ends[b] = t[:1]
            elif k < 93: ends[b] = t[:r.randrange(3, 6)]
            else: ends[b] = []
        ends[entry] = [names[0]]
        # A block of its own on every edge that may go back takes one unit of fuel
        order, seen, state = [], set(), {}
        def walk(b):
            seen.add(b)
            state[b] = 1
            for t in ends[b]:
                if t not in seen: walk(t)
            state[b] = 2
            order.append(b)
        sys.setrecursionlimit(10000)
        walk(entry)
        order.reverse()
        num = {b: i for i, b in enumerate(order)}
        gates = {}
        for b in order:
            l = []
            for t in ends[b]:
                if num[t] <= num[b]:
                    g = s.fresh()
                    gates[g] = (b, t)
                    l.append(g)
                else: l.append(t)
            ends[b] = l
        for g, (b, t) in gates.items(): ends[g] = [t, stop]
        ends[stop] = []
        preds = {}
        todo, reach = [entry], [entry]
        while todo:
            b = todo.pop()
            for t in ends[b]:
                preds.setdefault(t, []).append(b)
                if t not in reach:
                    reach.append(t)
                    todo.append(t)
        dom = dominators(entry, reach, preds)
        kids = {}
        for b in reach:
            if b != entry: kids.setdefault(dom[b], []).append(b)
        texts, avail, fuels, phis = {}, {}, {}, []
        texts[entry] = s.lines
        base = s.scope
        def fill(b, scope, have):
            s.scope, s.label = list(scope), b
            if b != entry:
                s.lines = [b + ':']
                texts[b] = s.lines
                p = preds.get(b, [])
                if len(p) > 1:
                    have = s.new()
                    phis.append((b, len(s.lines), have, 'i64', True))
                    s.lines.append('')
                    for _ in range(r.randrange(0, 4)):
                        ty, v = s.pick_type(), s.new()
                        phis.append((b, len(s.lines), v, ty, False))
                        s.lines.append('')
                        s.scope.append((ty, v))
                if b == stop:
                    s.results()
                elif b in gates:
                    n, c = s.new(), s.new()
                    s.line(f'{n} = sub.i64 {have}, 1')
                    s.line(f'{c} = icmp.gt.i64 {n}, 0')
                    s.line(f'br {c}, {gates[b][1]}, {stop}')
                    have = n
                else:
                    for _ in range(r.randrange(0, 5)): s.simple()
                    s.finish_block(ends[b])
            else:
                have = s.new()
                s.line(f'{have} = const.i64 {fuel}')
                s.line(f'jmp {ends[b][0]}')
            avail[b], fuels[b] = list(s.scope), have
            for k in kids.get(b, []): fill(k, avail[b], have)
        fill(entry, base, None)
        for b, at, v, ty, is_fuel in phis:
            l, known = [], {}
            for p in preds[b]:
                if is_fuel: x = fuels[p]
                elif p in known: x = known[p]
                else:
                    c = [w for t, w in avail[p] if t == ty]
                    x = r.choice(c) if c else None
                    if x is None:
                        x = s.new()
                        if ty == 'v':
                            y = s.new()
                            texts[entry][1:1] = [f'  {y} = const.i64 0', f'  {x} = vsplat.v.16b {y}']
                        else: texts[entry].insert(1, f'  {x} = const.{ty} 0')
                        avail[entry].append((ty, x))
                        for q in avail: avail[q].append((ty, x))
                known[p] = x
                l.append((p, x))
            texts[b][at] = f'  {v} = phi.{ty} ' + ' '.join(f'[{p} {x}]' for p, x in l)
        s.lines = []
        for b in [entry] + [x for x in reach if x != entry]: s.lines += texts[b]

    def finish_block(s, to):
        if not to: s.results()
        elif len(to) == 1: s.line(f'jmp {to[0]}')
        elif len(to) == 2: s.line(f'br {s.value("i32") if s.r.random() < 0.2 else s.cond()}, {to[0]}, {to[1]}')
        else:
            x = s.define('i64', f'and.i64 {s.value("i64")}, 7')
            l = zip(s.r.sample(range(9), len(to) - 1), to[1:])
            s.line(f'switch {x}, {to[0]} ' + ' '.join(f'[{k} {b}]' for k, b in l))

    def text(s):
        return f'func @{s.name}({", ".join(s.params)}) -> ({", ".join(s.rets)}){s.attr} {{\n' + '\n'.join(s.lines) + '\n}'


def dominators(entry, blocks, preds):
    order = []
    all_of = set(blocks)
    dom = {b: set(blocks) for b in blocks}
    dom[entry] = {entry}
    again = True
    while again:
        again = False
        for b in blocks:
            if b == entry: continue
            new = set.intersection(*(dom[p] for p in preds[b] if p in all_of)) | {b}
            if new != dom[b]: dom[b], again = new, True
    return {b: max(dom[b] - {b}, key=lambda d: len(dom[d])) for b in blocks if b != entry}


def bits(ty, x):
    import struct
    return hex(struct.unpack('<Q', struct.pack('<d', x))[0]) if ty == 'f64' else hex(struct.unpack('<I', struct.pack('<f', x))[0])


class Gen:
    def __init__(s, seed):
        s.r = r = random.Random(seed)
        s.n, s.b, s.funcs, s.data, s.out = 0, 0, [], [], []
        s.floats, s.vectors, s.total = r.random() < 0.5, r.random() < 0.2, False
        s.facts = r.choice([0, 0.1, 0.1, 0.5])
        for i in range(r.randrange(1, 4)):
            size = r.choice([8, 16, 24, 32, 64, 200])
            mode = r.choice(['ro', 'rw', 'rw', 'zero'])
            raw = bytes(r.choice([0, 1, 2, 255, r.randrange(256)]) for _ in range(size)).hex()
            s.out.append(f'data @d{i} align 16 ' + {'ro': f'x"{raw}"', 'rw': f'rw x"{raw}"', 'zero': f'rw zero {size}'}[mode])
            s.data.append((f'd{i}', size, 'ro' if mode == 'ro' else 'rw'))
        s.out.append('data @lens align 8 rw x"' + ''.join((k // 8).to_bytes(8, 'little').hex() for _, k, _ in s.data) + '"')
        s.out.append('func @panic(i64) -> () noret cold {\nb0:\n  %0 = param.i64 0\n  callx @rt_test_print(%0)\n  trap site 99\n}')
        s.b = s.n = 1

    def big(s, f, n):
        """A length that the optimiser cannot see"""
        v = f.define('i64', f'and.i64 {f.value("i64")}, 65535')
        return f.define('i64', f'or.i64 {v}, {n}')

    def program(s):
        r = s.r
        for i in range(r.randrange(0, 5)):
            kind = r.choice(['pure', 'pure', 'reads', 'any', 'any'])
            s.total = kind != 'any' and r.random() < 0.6
            types = ['i64', 'i64', 'i32'] + (['f64', 'f32'] if s.floats else []) + (['v'] if s.vectors else [])
            params = [r.choice(types) for _ in range(r.randrange(0, 5))]
            rets = [r.choice(types) for _ in range(r.choice([1, 1, 1, 2, 3, 0]))]
            if kind != 'any' and not rets: rets = ['i64']
            attr = ''
            if kind != 'any' and r.random() < 0.7: attr += ' ' + kind
            if s.total and r.random() < 0.7: attr += ' total'
            attr += r.choice(['', '', ' inline', ' noinline'])
            if r.random() < 0.2: attr += ' export'
            f = Func(s, f'f{i}', params, rets, kind, attr)
            f.total, f.weight, f.budget = s.total, 1 + 3 * i, 12
            k = r.random()
            if k < 0.3: f.graph(r.randrange(2, 9))
            elif k < 0.55:
                f.params[:0] = ['i64']
                f.fixed = {i + 1: x for i, x in f.fixed.items()}
                f.rounds, f.weight, f.total = True, f.weight * 8, False
                f.attr = f.attr.replace(' total', '')
                s.total = False
                pair = [f]
                if r.random() < 0.3:
                    g = Func(s, f'g{i}', list(f.params), list(f.rets), kind, f.attr)
                    g.total, g.weight, g.budget, g.rounds, g.fixed = False, f.weight, 6, True, f.fixed
                    pair.append(g)
                for h in pair: h.recursive(pair)
                if len(pair) > 1:
                    s.funcs.append(g)
                    s.out.append(g.text())
            else: f.structured(r.randrange(1, 9))
            s.total = False
            s.funcs.append(f)
            s.out.append(f.text())
        m = Func(s, 'main', [], [r.choice(['i64', 'i32']) for _ in range(r.randrange(1, 4))], 'any')
        m.budget = 60
        # Numbers that nothing is known about come from memory that may be written
        s.out.insert(0, 'data @seed align 8 rw x"' + bytes(r.choice([0, 255, r.randrange(256), r.randrange(8)]) for _ in range(64)).hex() + '"')
        if r.random() < 0.3:
            m.structured(3)
        else:
            m.block()
            a = m.new()
            m.line(f'{a} = addr.i64 @seed')
            for i in range(4):
                m.define('i64', f'load.{r.choice(["i64", "u8", "i16", "i32"])} {a}[{8 * i}]')
                m.define('i32', f'load.{r.choice(["i32", "u8", "i16"])}.i32 {a}[{8 * i + 4}]')
            m.make_slots()
            for i in range(r.randrange(1, 6)):
                t = m.pick_type()
                m.cells[f'c{i}'] = (t, m.value(t))
            for _ in range(r.randrange(2, 12)):
                if not m.dead: m.top()
            for f in s.funcs:
                if not m.dead and m.budget > 0: m.call()
            if not m.dead:
                for ty, v in list(m.cells.values()): m.show_value(ty, v)
                for d, k, _ in s.data:
                    a = m.new()
                    m.line(f'{a} = addr.i64 @{d}')
                    for at in range(0, k, 8): m.show_value('i64', m.define('i64', f'load.i64 {a}[{at}]'))
                m.results()
        s.out.append(m.text())
        return '\n'.join(s.out) + '\n'


def main():
    where, first, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    os.makedirs(where, exist_ok=True)
    for seed in range(first, first + count):
        with open(os.path.join(where, f'r{seed}.rir'), 'w') as f: f.write(Gen(seed).program())


if __name__ == '__main__': main()
