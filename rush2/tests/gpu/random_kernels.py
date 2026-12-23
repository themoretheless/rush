#!/usr/bin/env python3
"""Development aid: random kernels as test cases.   usage: random_kernels.py DIRECTORY FIRST NUMBER any|floats|tight
Every round writes only cells of its own, so the order of the rounds does not matter. Checks fail now and then.
tight: small loops over sizes from the environment; the buffers are just long enough, or one element too short."""
import os, random, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build import Kernel, V

I2 = 'add add add sub sub mul mul and or xor shl shr sar ror sdiv udiv srem urem smulh umulh smin smax umin umax'.split()
I1 = 'neg not clz ctz popcnt bswap rbit abs sext8 sext16 zext8 zext16'.split()
CC = 'eq ne lt lt le le gt ge ult ule ugt uge'.split()
F2 = 'fadd fsub fmul fdiv fmin fmax'.split()
F1 = 'fneg fabs fsqrt ffloor fceil ftrunc fround'.split()
NUM = [0, 1, 2, 3, 4, 5, 7, 8, 10, 16, 31, 32, 63, 64, 100, 255, 256, 1000, 65535, -1, -2, -3, -7, 2**31 - 1, -2**31, 2**31, 2**32 - 1, 2**32, 2**40, 2**62, -2**62, 2**63 - 1, -2**63]
FNUM = [0.0, 1.0, -1.0, 0.5, 2.0, 3.0, -2.5, 0.1, 100.0, 1e10, -1e-10]


class Gen:
    def __init__(s, seed, floats):
        s.r = r = random.Random(seed); s.floats = floats; s.slot = None; s.idx = []; s.vars = []
        s.k = k = Kernel(f'r{seed}', r.randint(1, 24), r.choice((1, 1, 2, 3)), r.choice((1, 1, 1, 2)))
        nx, ny, nz = map(int, k.head[0].split()[3:])
        s.outs = r.randint(2, 5); cells = nx * ny * nz * s.outs
        s.ins = [k.buf(f'a{j}', f, r.randint(1, 40), f'{r.choice(("edge", "edge", "bits"))} {r.randint(1, 10**6)}' if f not in ('f16', 'bf16', 'f32') or r.random() < .3 and f != 'f32' else f'rand {r.randint(1, 10**6)} -100 100')
                 for j, f in enumerate(r.sample(['u8', 'i8', 'u16', 'i16', 'u32', 'i32', 'i64', 'i64', 'i32', 'u8'] + ['f32', 'f16', 'bf16'] * floats, r.randint(1, 3)))]
        s.small = [k.buf('sm', r.choice(('u8', 'i32', 'i64')), r.randint(1, 30), f'rand {r.randint(1, 10**6)} 0 {r.randint(1, 30)}')]
        s.oi = k.buf('oi', 'i64', cells); s.oj = k.buf('oj', 'i32', cells)
        s.of = k.buf('of', 'f32', cells) if floats else None
        s.nums = [k.num(r.choice((r.randint(0, 40), r.randint(0, 40), r.choice(NUM)))) for _ in range(r.randint(1, 3))] + [k.num(r.randint(-50, 50), 'i32')]
        i = k.z * ny + k.y; s.cell = (i * nx + k.x) * s.outs
        s.vars = [k.var(s.exp('i64', 1)) for _ in range(r.randint(1, 3))] + [k.var(s.exp('i32', 1)) for _ in range(r.randint(1, 2))]
        if floats: s.vars += [k.var(s.exp('f32', 1)) for _ in range(r.randint(1, 2))]
        if r.random() < .25:
            s.slot = k.slot(64)
            for j in range(8): k.save('i64', s.atom('i64'), s.slot, off=8 * j)
        s.fuel = r.randint(6, 40); s.body(0)
        for j in range(s.outs):
            for v in s.vars:
                if r.random() < .5: s.put(j, v.get())

    def put(s, j, v):
        b = {'i64': s.oi, 'i32': s.oj, 'f32': s.of}[v.ty]
        if s.r.random() < .5: b[s.cell + j] = v
        else: b.store(s.cell + j, v)

    def atom(s, ty):
        r, k = s.r, s.k
        c = [v.get() for v in getattr(s, 'vars', []) if v.ty == ty] + [v for v in s.nums if v.ty == ty]
        if ty == 'i64': c += [k.x, k.y, k.z] + getattr(s, 'idx', []) * 2
        if ty == 'f32': c += [k.x.f32()]
        if not c or r.random() < .25: return k.const(r.choice(FNUM) if ty == 'f32' else r.choice(NUM[:18]) if ty == 'i64' or r.random() < .7 else r.choice(NUM[:25]), ty)
        return r.choice(c)

    def index(s, b, d):
        """An index for buffer b: checked, or made to fit"""
        r, k = s.r, s.k
        i = s.exp('i64', d - 1)
        if r.random() < .12: k.check(i, b.length()); return i
        n = b.length()
        if r.random() < .5: return k.bi('urem', i, n)
        if r.random() < .5: return k.bi('smax', k.bi('smin', i, n - 1), 0)
        i = i % n; return k.select(i < 0, i + n, i)

    def exp(s, ty, d):
        r, k = s.r, s.k
        if d <= 0 or r.random() < .15: return s.atom(ty)
        p = r.random()
        if ty == 'f32':
            if p < .5: return k.op(r.choice(F2), 'f32', s.exp('f32', d - 1), s.exp('f32', d - 1))
            if p < .6: return k.op(r.choice(F1), 'f32', s.exp('f32', d - 1))
            if p < .7: return k.op(r.choice(('fma', 'fms', 'fnma')), 'f32', *(s.exp('f32', d - 1) for _ in range(3)))
            if p < .8: t = r.choice(('i32', 'i64')); return k.ins(f'{r.choice(("sitof", "uitof"))}.f32.{t}', 'f32', s.exp(t, d - 1))
            if p < .9: return k.select(s.cond(d - 1), s.exp('f32', d - 1), s.exp('f32', d - 1))
            b = [b for b in s.ins if b.fmt in ('f16', 'bf16', 'f32')]
            if not b: return s.atom(ty)
            b = r.choice(b); return b.load(s.index(b, d))
        if p < .5:
            f = r.choice(I2); a = s.exp(ty, d - 1)
            b = k.const(r.choice(NUM[1:18]), ty) if r.random() < .3 else s.exp(ty, d - 1)
            return k.op(f, ty, a, b)
        if p < .58: return k.op(r.choice(I1), ty, s.exp(ty, d - 1))
        if p < .66: return k.select(s.cond(d - 1), s.exp(ty, d - 1), s.exp(ty, d - 1))
        if p < .69 and d > 1:
            f = r.choice('saddt ssubt smult uaddt usubt umult'.split()); a, b = s.exp(ty, d - 1), s.exp(ty, d - 1)
            return k.sure(f, k.op('sar', ty, a, k.const(r.choice((0, 8, 34, 40)) if ty == 'i64' else r.choice((0, 4, 17)), ty)), k.op('and', ty, b, k.const(255, ty)))
        if p < .74: return s.cond(d - 1) if ty == 'i32' else s.cond(d - 1).i64()
        if p < .82:
            if ty == 'i32': return s.exp('i64', d - 1).i32()
            v = s.exp('i32', d - 1); return k.ins(r.choice(('sext.i64', 'zext.i64')), 'i64', v)
        if p < .85 and s.floats: return k.ins(f'{r.choice(("ftosi", "ftoui"))}.{ty}.f32', ty, s.exp('f32', d - 1))
        if p < .88 and s.slot: return k.load('i64', s.slot, s.exp('i64', d - 1) & 7, 8, ty='i64') if ty == 'i64' else k.load('u8', s.slot, s.exp('i64', d - 1) & 63, 1, ty='i32')
        b = [b for b in s.ins + s.small if b.fmt not in ('f16', 'bf16', 'f32')]
        b = r.choice(b); i = s.index(b, d)
        return b.load(i, ty if b.fmt != 'i64' else None) if ty == 'i64' or b.fmt != 'i64' else b.load(i).i32()

    def cond(s, d):
        r, k = s.r, s.k
        if d > 0 and r.random() < .2: return k.op(r.choice(('and', 'or', 'xor')), 'i32', s.cond(d - 1), s.cond(d - 1))
        t = r.choice(('i64', 'i64', 'i32', 'f32') if s.floats else ('i64', 'i64', 'i32'))
        a, b = s.exp(t, d - 1), s.exp(t, d - 1)
        return a.cmp(r.choice(CC[:4] + CC[4:8] if t == 'f32' else CC), b)

    def body(s, depth):
        for _ in range(s.r.randint(1, 5)): s.statement(depth)

    def statement(s, depth):
        r, k = s.r, s.k
        s.fuel -= 1
        p = r.random()
        if s.fuel < 0 or depth > 4 or p < .4: v = r.choice(s.vars); v.set(s.exp(v.ty, r.randint(1, 4)))
        elif p < .5: s.put(r.randrange(s.outs), r.choice(s.vars).get())
        elif p < .66:
            with k.when(s.cond(2)): s.body(depth + 1)
            if r.random() < .5:
                with k.otherwise(): s.body(depth + 1)
        elif p < .84: s.loop(depth)
        elif p < .87 and k.loops:
            with k.when(s.cond(1)): (k.brk if r.random() < .6 else k.cont)(r.randint(1, len(k.loops)))
        elif p < .885:
            with k.when(s.cond(1)): k.ret()
        elif p < .90:
            with k.when(s.exp('i64', 1).eq(r.choice(NUM))): k.chk(s.cond(1))
        elif p < .93 and s.slot: k.save('i64', s.exp('i64', 2), s.slot, s.exp('i64', 1) & 7, 8)
        elif p < .97:
            fs = {n: (lambda: s.body(depth + 1)) for n in r.sample(range(-2, 9), r.randint(1, 4))}
            k.pick(s.exp('i64', 2), fs, lambda: s.body(depth + 1))
        else: v = r.choice(s.vars); w = r.choice([w for w in s.vars if w.ty == v.ty]); a, b = v.get(), w.get(); v.set(b); w.set(a)

    def loop(s, depth):
        r, k = s.r, s.k
        q = r.random()
        if q < .2:
            n = k.var(0)
            with k.forever():
                n.set(n.get() + 1)
                with k.when(n.get() > r.randint(1, 9)): k.brk()
                s.idx.append(n.get()); s.body(depth + 1); s.idx.pop()
            return
        few = r.choice((lambda: s.exp('i64', 1) & 7, lambda: s.small[0].load(k.bi('umin', k.x, s.small[0].length() - 1)) & 15, lambda: k.const(r.randint(0, 9), 'i64'), lambda: k.bi('smin', s.nums[0], 12), lambda: k.x if r.random() < .5 else k.y))
        lo = k.const(r.choice((0, 0, 0, 1, -3)), 'i64') if r.random() < .8 else s.exp('i64', 1) & 3
        hi = few(); step = r.choice((1, 1, 1, 2, 3))
        if r.random() < .2: lo, hi, step = hi, lo + -1, -step
        with k.loop(lo, hi, step, end=r.random() < .3) as i:
            s.idx.append(i); s.body(depth + 1); s.idx.pop()


class Tight:
    """Indices, sizes and lengths that nearly meet"""
    def __init__(s, seed):
        s.r = r = random.Random(seed)
        s.k = k = Kernel(f't{seed}', r.randint(1, 5), r.randint(1, 4))
        s.dims = [r.randint(1, 5) for _ in range(3)]
        prods = s.dims + [a * b for a in s.dims for b in s.dims] + [s.dims[0] * s.dims[1] * s.dims[2]]
        nx, ny = map(int, k.head[0].split()[3:5])
        s.bufs = [k.buf(f'b{j}', r.choice(('i32', 'u8', 'i64')), max(1, r.choice(prods + [nx, ny, nx * ny]) + r.choice((-1, 0, 0, 0, 0, 1))), f'rand {seed + j} 0 5') for j in range(r.randint(1, 3))]
        s.out = k.buf('out', 'i64', nx * ny)
        s.num = [k.num(d) for d in s.dims]; s.wide = r.random() < .8
        s.idx = [k.x, k.y]; s.sum = k.var(1)
        s.block(0); s.out[k.y * nx + k.x] = s.sum.get()

    def size(s):
        """A limit of a loop or a factor"""
        r, k = s.r, s.k; q = r.random(); n = r.choice(s.num)
        if q < .55: return n
        if q < .65: return n + r.choice((-1, 1))
        if q < .72: return n * r.choice(s.num)
        if q < .8: return r.choice(s.idx) + r.choice((0, 1))
        if q < .87: return k.bi(r.choice(('sdiv', 'sar')), n + r.choice((0, 1)), r.choice((1, 2)))
        if q < .94: return k.bi('smin', n, r.choice(s.num))
        return k.const(r.randint(0, 4), 'i64')

    def index(s):
        r, k = s.r, s.k; q = r.random(); i, j = r.choice(s.idx), r.choice(s.idx)
        if q < .3: return i
        if q < .55: return i * r.choice(s.num) + j
        if q < .65: return i + r.choice((-1, 1, 2))
        if q < .72: return (i * r.choice(s.num) + j) * r.choice(s.num) + r.choice(s.idx)
        if q < .78: return r.choice(s.num) - 1 - i
        if q < .84: return k.bi('smin', i + 1, r.choice(s.num) - 1)
        if q < .88: return k.bi('smax', i - 1, 0)
        if q < .92: return i % r.choice(s.num)
        if q < .95: return i // r.choice((2, 3))
        if q < .97: return k.bi('sub', i, j)
        return k.select(i < r.choice(s.num), i, j)

    def access(s):
        k = s.k; b = s.r.choice(s.bufs); i = s.index()
        if s.r.random() < .3: i = k.sure(s.r.choice(('saddt', 'ssubt')), i, s.r.choice((0, 1, 2)))
        s.sum.set(s.sum.get() * 3 + b[i])

    def block(s, depth):
        r, k = s.r, s.k
        for _ in range(r.randint(1, 3)):
            q = r.random()
            if q < .45 or depth > 2: s.access()
            elif q < .85:
                lo, hi, step = r.choice((k.const(0, 'i64'), k.const(0, 'i64'), k.const(1, 'i64'), r.choice(s.idx))), s.size(), r.choice((1, 1, 1, 2, 3))
                if r.random() < .25: lo, hi, step = hi - 1, lo - 1, -step
                with k.loop(lo, hi, step, end=r.random() < .4) as i:
                    s.idx.append(i); s.block(depth + 1); s.idx.pop()
            else:
                i, n = r.choice(s.idx), r.choice(s.num + s.idx)
                with k.when(r.choice((lambda: i < n, lambda: i > 0, lambda: i.ne(n - 1), lambda: i >= 1, lambda: i.eq(n), lambda: i.cmp('ult', n), lambda: (i > 0) & (i < n - 1)))()): s.block(depth + 1)
                if r.random() < .3:
                    with k.otherwise(): s.block(depth + 1)


if __name__ == '__main__':
    out, first, n, kind = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
    for seed in range(first, first + n):
        k = Tight(seed).k if kind == 'tight' else Gen(seed, kind == 'floats').k
        with open(os.path.join(out, f'{kind[0]}{seed}.rir'), 'w') as f: f.write(k.text())
