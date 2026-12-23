#!/usr/bin/env python3
"""Development aid: writes the fixed test cases for GPU kernels next to itself.   usage: cases.py [DIRECTORY [all]]
The files say how to launch each kernel; what it has to do says the interpreter of RIR (tool_gpuref)."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build import Kernel, V

OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
CASES = []


def case(nx, ny=1, nz=1):
    def deco(f):
        k = Kernel(f.__name__, nx, ny, nz, (f.__doc__ or '').strip())
        f(k); CASES.append((f.__name__, k.text())); return f
    return deco


INT2 = 'add sub mul and or xor shl shr sar ror sdiv udiv srem urem smulh umulh smin smax umin umax'.split()
INT1 = 'neg not clz ctz popcnt bswap rbit abs sext8 sext16 zext8 zext16'.split()
CMP = 'eq ne lt le gt ge ult ule ugt uge'.split()


# ---- one operation after the other, on numbers at the limits of the formats --------------------------------------------------
# ---- functions of the library in 32 bits ------------------------------------------------------------------------------------
def poly(k, z, *c):
    r = c[0]
    for d in c[1:]: r = k.fma(r, z, d)
    return r


def cast(k, x): return k.ins('bits.i32.f32', 'i32', x) if x.ty == 'f32' else k.ins('bits.f32.i32', 'f32', x)


def pow2(k, n): return cast(k, cast(k, n + 12583039.0) << 23)


def exp32(k, x):
    a = k.select(x > 89.0, 89.0, x); a = k.select(a < -104.0, -104.0, a)
    n = k.un('fround', a * 1.442695); r = k.fma(n, -0.69314575, a) - n * 1.4286068e-6
    y = r + r * r * poly(k, r, 0.00015041577, 0.0013930546, 0.008341514, 0.04166651, 0.16666636, 0.5) + 1.0
    h = k.un('ffloor', n * 0.5)
    return y * pow2(k, h) * pow2(k, n - h)


def ln32(k, x):
    tiny = x < 1.1754944e-38; i = cast(k, k.select(tiny, x * 281474976710656.0, x)) - 0x3f3504f3
    e = (i >> 23).f32() - k.select(tiny, k.val(48.0, 'f32'), 0.0); f = cast(k, (i & 0x7fffff) + 0x3f3504f3) - 1.0
    s = f / (2.0 + f); z = s * s; h = 0.5 * f * f
    y = e * 0.69314575 + (f - (h - (s * k.fma(poly(k, z, 0.29870927, 0.3997758, 0.66666776), z, h) + e * 1.4286068e-6)))
    low = k.select(x.eq(0.0), k.val(float('-inf'), 'f32'), float('nan'))
    return k.select(x > 0.0, k.select(x < float('inf'), y, x), low)


def sincos32(k, x):
    a = k.un('fabs', x); n = k.un('fround', a * 0.63661975); r = k.fma(n, 4.371139e-8, k.fma(n, -1.5707964, a))
    z = r * r; h = z * 0.5; w = 1.0 - h
    s = k.fma(poly(k, z, -0.00019517893, 0.008332187, -0.16666655), r * z, r)
    c = k.fma(poly(k, z, 2.4432327e-5, -0.001388731, 0.041666646), z * z, w)
    q = n.i32(); odd = (q & 1).ne(0)
    y = cast(k, k.select(odd, c, s)) ^ ((q & 2) << 30); t = cast(k, k.select(odd, s, c)) ^ (((q + 1) & 2) << 30)
    return cast(k, y ^ (cast(k, x) & -0x80000000)), cast(k, t)


@case(1500)
def i32_two(k):
    """Every i32 operation with two operands"""
    a, b, o = k.buf('a', 'i32', 1500, 'edge 1'), k.buf('b', 'i32', 1500, 'edge 2'), k.buf('o', 'i32', 30000)
    x, y = a.load(k.x, 'i32'), b.load(k.x, 'i32')
    for j, f in enumerate(INT2): o.store(k.x * 20 + j, k.op(f, 'i32', x, y))
    k.emit(f'extent {o.address()}, {o.length()}, 4')


@case(1500)
def i64_two(k):
    """Every i64 operation with two operands"""
    a, b, o = k.buf('a', 'i64', 1500, 'edge 3'), k.buf('b', 'i64', 1500, 'edge 4'), k.buf('o', 'i64', 30000)
    x, y = a.load(k.x), b.load(k.x)
    for j, f in enumerate(INT2): o.store(k.x * 20 + j, k.op(f, 'i64', x, y))


@case(1000)
def int_one(k):
    """Operations with one operand, i32 and i64"""
    a, b = k.buf('a', 'i32', 1000, 'edge 5'), k.buf('b', 'i64', 1000, 'edge 6')
    o, p = k.buf('o', 'i32', 12000), k.buf('p', 'i64', 12000)
    x, y = a.load(k.x, 'i32'), b.load(k.x)
    for j, f in enumerate(INT1):
        o.store(k.x * 12 + j, k.op(f, 'i32', x)); p.store(k.x * 12 + j, k.op(f, 'i64', y))


@case(1000)
def compare(k):
    """Comparisons of i32 and i64, as numbers and as conditions of a selection"""
    a, b = k.buf('a', 'i32', 1000, 'edge 7'), k.buf('b', 'i32', 1000, 'edge 8')
    c, d = k.buf('c', 'i64', 1000, 'edge 9'), k.buf('d', 'i64', 1000, 'edge 10')
    o, p = k.buf('o', 'i32', 10000), k.buf('p', 'i64', 10000)
    x, y, u, v = a.load(k.x, 'i32'), b.load(k.x, 'i32'), c.load(k.x), d.load(k.x)
    for j, cc in enumerate(CMP):
        o.store(k.x * 10 + j, x.cmp(cc, y) + (u.cmp(cc, v) << 1))
        p.store(k.x * 10 + j, k.select(u.cmp(cc, v), u, v) ^ k.select(x.cmp(cc, y), u, v))


@case(256)
def shifts(k):
    """Shifts by constants, also beyond the width"""
    a, b = k.buf('a', 'i32', 256, 'edge 11'), k.buf('b', 'i64', 256, 'edge 12')
    o, p = k.buf('o', 'i32', 256 * 32), k.buf('p', 'i64', 256 * 32)
    x, y = a.load(k.x, 'i32'), b.load(k.x)
    j = 0
    for f in ('shl', 'shr', 'sar', 'ror'):
        for n in (0, 1, 7, 31, 32, 33, 63, 65):
            o.store(k.x * 32 + j, k.bi(f, x, n)); p.store(k.x * 32 + j, k.bi(f, y, n)); j += 1


@case(700)
def widths(k):
    """Loads and stores of narrow integers, conversions between the widths"""
    n = 700
    src = [(f, k.buf('s' + f, f, n, f'edge {20 + i}')) for i, f in enumerate(('u8', 'i8', 'u16', 'i16', 'u32', 'i32'))]
    o = k.buf('o', 'i64', n * 12)
    dst = [(f, k.buf('d' + f, f, n)) for f in ('u8', 'i8', 'u16', 'i16', 'u32', 'i32')]
    for j, (f, b) in enumerate(src):
        o.store(k.x * 12 + j, b.load(k.x)); w = b.load(k.x, 'i32')
        o.store(k.x * 12 + 6 + j, k.ins('zext.i64', 'i64', w))
        dst[(j * 5 + 1) % 6][1].store(k.x, w)


@case(1200)
def divide_by_numbers(k):
    """Division by constants, which compilers turn into multiplications"""
    a, b = k.buf('a', 'i32', 1200, 'edge 30'), k.buf('b', 'i64', 1200, 'edge 31')
    o, p = k.buf('o', 'i32', 1200 * 28), k.buf('p', 'i64', 1200 * 28)
    x, y = a.load(k.x, 'i32'), b.load(k.x)
    j = 0
    for f in ('sdiv', 'udiv', 'srem', 'urem'):
        for n in (0, 1, -1, 3, 7, 10, 1 << 20):
            o.store(k.x * 28 + j, k.bi(f, x, n)); p.store(k.x * 28 + j, k.bi(f, y, n)); j += 1


@case(100)
def divide_by_nothing(k):
    """Divisors that are 0 in some rounds of a loop. The compiler of Metal moves such divisions in front of the test for 0"""
    o, n = k.buf('o', 'i32', 300), k.num(30, 'i32')
    s = k.var((k.x % 3).i32() * 50, 'i32')
    with k.loop(0, 3) as i:
        d = k.bi('udiv', k.const(32, 'i32'), s.get())
        s.set(k.bi('srem', n, d))
        o.store(k.x * 3 + i, s.get())


def narrow(k, ty):
    """Numbers of 32 or 64 bits that compilers know to be narrower, made in different ways"""
    n = 300
    a = {f: k.buf('a' + f, f, n, f'edge {50 + i}') for i, f in enumerate(('i8', 'u8', 'i16', 'u16', 'i32'))}
    r = [a[f].load(k.x, ty) for f in ('i8', 'u8', 'i16', 'u16')]
    w = a['i32'].load(k.x, ty); top = 16 if ty == 'i32' else 48
    r += [k.un('sext16', w), k.bi('sar', k.bi('shl', w, top), top), k.un('zext8', w), w & 0xfff, k.bi('sar', w, 17), k.bi('shr', w, top)]
    return r + [w] if ty == 'i64' else r


@case(600)
def divide_numbers(k):
    """Constants divided by something. The compiler of Metal makes mistakes with those above 0xffffff80"""
    n = (-1, -7, -127, -128, -129, 2**31, 2**31 - 1, 1000000007, 2**24 + 1)
    a, o, p = k.buf('a', 'u32', 600, 'edge 61'), k.buf('o', 'i32', 600 * 72), k.buf('p', 'i64', 600 * 36)
    d = a.load(k.x, 'i32'); j = 0
    for c in n:
        c = (c + 2**31) % 2**32 - 2**31
        for f in ('sdiv', 'udiv', 'srem', 'urem'):
            o.store(k.x * 72 + j, k.bi(f, k.const(c, 'i32'), d))
            o.store(k.x * 72 + j + 36, k.bi(f, k.const(c, 'i32'), k.x.i32()))
            p.store(k.x * 36 + j, k.bi(f, k.const(c, 'i64'), a.load(k.x))); j += 1


@case(300)
def narrow_one(k):
    """Operations with one operand on numbers that need fewer bits than they have. Metal counts bits of negative ones wrong"""
    p, q = narrow(k, 'i32'), narrow(k, 'i64')
    o, u, f = k.buf('o', 'i32', 300 * 120), k.buf('u', 'i64', 300 * 132), k.buf('f', 'f32', 300 * 42)
    j = 0
    for v in p:
        for g in INT1: o.store(k.x * 120 + j, k.op(g, 'i32', v)); j += 1
    j = 0
    for v in q:
        for g in INT1: u.store(k.x * 132 + j, k.op(g, 'i64', v)); j += 1
    j = 0
    for v in p + q:
        for g in ('sitof', 'uitof'): f.store(k.x * 42 + j, k.ins(f'{g}.f32.{v.ty}', 'f32', v)); j += 1


@case(300)
def narrow_two(k):
    """Operations with two operands on numbers that need fewer bits than they have"""
    o = k.buf('o', 'i32', 300 * 20 * 7)
    p = narrow(k, 'i32')
    for i, (a, b) in enumerate(((2, 2), (2, 3), (4, 0), (3, 1), (5, 8), (7, 2), (9, 4))):
        for j, f in enumerate(INT2): o.store(k.x * 140 + i * 20 + j, k.op(f, 'i32', p[a], p[b] + (1 if a == b else 0)))


@case(300)
def narrow_wide(k):
    """The same with 64 bits"""
    o = k.buf('o', 'i64', 300 * 20 * 7)
    p = narrow(k, 'i64')
    for i, (a, b) in enumerate(((2, 2), (2, 3), (4, 0), (10, 10), (10, 8), (7, 10), (9, 4))):
        for j, f in enumerate(INT2): o.store(k.x * 140 + i * 20 + j, k.op(f, 'i64', p[a], p[b] + (1 if a == b else 0)))


@case(300)
def narrow_compare(k):
    """Comparisons of numbers that need fewer bits than they have"""
    p, q = narrow(k, 'i32'), narrow(k, 'i64')
    o = k.buf('o', 'i32', 300 * 80)
    n = 0
    for v in (p, q):
        for a, b in ((2, 3), (4, 0), (9, 5), (7, 8)):
            for cc in CMP: o.store(k.x * 80 + n, v[a].cmp(cc, v[b])); n += 1


@case(2000)
def f32_two(k):
    """Float operations with two operands; subnormal numbers are left out"""
    a, b, o = k.buf('a', 'f32', 2000, 'edge 40'), k.buf('b', 'f32', 2000, 'edge 41'), k.buf('o', 'f32', 12000)
    x, y = a.load(k.x), b.load(k.x)
    for j, f in enumerate('fadd fsub fmul fdiv fmin fmax'.split()): o.store(k.x * 6 + j, k.op(f, 'f32', x, y))


@case(2000)
def f32_one(k):
    """Float operations with one operand"""
    a, o = k.buf('a', 'f32', 2000, 'edge 42'), k.buf('o', 'f32', 14000)
    x = a.load(k.x)
    for j, f in enumerate('fneg fabs fsqrt ffloor fceil ftrunc fround'.split()): o.store(k.x * 7 + j, k.op(f, 'f32', x))


@case(2000)
def f32_three(k):
    """Fused operations; a product and a sum that must not be fused"""
    a, b, c = (k.buf(n, 'f32', 2000, f'edge {43 + i}') for i, n in enumerate('abc'))
    o = k.buf('o', 'f32', 10000)
    x, y, z = a.load(k.x), b.load(k.x), c.load(k.x)
    for j, f in enumerate(('fma', 'fms', 'fnma')): o.store(k.x * 5 + j, k.op(f, 'f32', x, y, z))
    o.store(k.x * 5 + 3, x * y + z); o.store(k.x * 5 + 4, z - x * y)


@case(1500)
def f32_compare(k):
    """Comparisons of floats, NaN and both zeros among them"""
    a, b, o = k.buf('a', 'f32', 1500, 'edge 46'), k.buf('b', 'f32', 1500, 'edge 47'), k.buf('o', 'i32', 1500)
    x, y = a.load(k.x), b.load(k.x)
    r = k.const(0, 'i32')
    for j, cc in enumerate('eq ne lt le gt ge'.split()): r = r | (x.cmp(cc, y) << j) | (x.cmp(cc, x) << (j + 8)) | (y.cmp(cc, 0.0) << (j + 16))
    o.store(k.x, r)


@case(2000)
def to_int(k):
    """Floats to integers: rounding, the ends of the range, NaN"""
    a = k.buf('a', 'f32', 2000, 'edge 48')
    b = k.buf('b', 'f32', 2000, 'rand 49 -3000000000 3000000000')
    o, p = k.buf('o', 'i32', 8000), k.buf('p', 'i64', 8000)
    for h, x in enumerate((a.load(k.x), b.load(k.x))):
        for j, f in enumerate(('ftosi', 'ftoui')):
            o.store(k.x * 4 + 2 * h + j, k.ins(f'{f}.i32.f32', 'i32', x)); p.store(k.x * 4 + 2 * h + j, k.ins(f'{f}.i64.f32', 'i64', x))


@case(2000)
def to_float(k):
    """Integers to floats: rounding to the nearest even"""
    a, b, o = k.buf('a', 'i32', 2000, 'edge 50'), k.buf('b', 'i64', 2000, 'edge 51'), k.buf('o', 'f32', 8000)
    x, y = a.load(k.x, 'i32'), b.load(k.x)
    for j, (f, v, t) in enumerate((('sitof', x, 'i32'), ('uitof', x, 'i32'), ('sitof', y, 'i64'), ('uitof', y, 'i64'))):
        o.store(k.x * 4 + j, k.ins(f'{f}.f32.{t}', 'f32', v))


@case(4096, 16)
def halves(k):
    """All 65536 numbers of f16 and of bf16 to f32 and back"""
    a, b = k.buf('a', 'u16', 65536, 'seq 0 1'), k.buf('b', 'u16', 65536, 'seq 0 1')
    o, p = k.buf('o', 'f32', 65536), k.buf('p', 'f32', 65536)
    q, r = k.buf('q', 'f16', 65536), k.buf('r', 'bf16', 65536)
    i = k.y * 4096 + k.x
    x, y = k.load('f16', a.address(), i, 2), k.load('bf16', b.address(), i, 2)
    o.store(i, x); p.store(i, y)                # nothing says which bits a NaN has
    q.store(i, x); r.store(i, y)


@case(3000)
def halve(k):
    """f32 rounded to f16 and bf16"""
    a, b = k.buf('a', 'f32', 3000, 'edge 52'), k.buf('b', 'f32', 3000, 'rand 53 -70000 70000')
    q, r = k.buf('q', 'f16', 9000), k.buf('r', 'bf16', 9000)
    for j, x in enumerate((a.load(k.x), b.load(k.x), b.load(k.x) * (1.0 / 1048576))): q.store(k.x * 3 + j, x); r.store(k.x * 3 + j, x)


@case(1000)
def bits(k):
    """The same bits as another type"""
    a, b = k.buf('a', 'f32', 1000, 'edge 54'), k.buf('b', 'i32', 1000, 'rand 55 -2000000000 2000000000')
    o, p = k.buf('o', 'i32', 1000), k.buf('p', 'f32', 1000)
    o.store(k.x, k.ins('bits.i32.f32', 'i32', a.load(k.x)) ^ 1)
    p.store(k.x, k.ins('bits.f32.i32', 'f32', (b.load(k.x, 'i32') & 0x7fffff) | 0x3f800000))


# ---- control flow ----------------------------------------------------------------------------------------------------------------
@case(64)
def two_levels(k):
    """Searches a pair in two loops and leaves both at once"""
    a, o = k.buf('a', 'i32', 200, 'rand 60 0 400'), k.buf('o', 'i64', 128)
    found, steps = k.var(-1), k.var(0)
    with k.loop(0, 200) as i:
        with k.loop(i + 1, 200) as j:
            steps.set(steps.get() + 1)
            with k.when((a[i] + a[j]).eq(k.x * 13)):
                found.set(i * 1000 + j); k.brk(2)
    o[k.x * 2] = found.get(); o[k.x * 2 + 1] = steps.get()


@case(50)
def three_levels(k):
    """Three loops with ways out to every level, continue among them"""
    o = k.buf('o', 'i64', 50)
    s = k.var(0)
    with k.loop(0, 9) as i:
        with k.loop(0, 9) as j:
            with k.when((i * j + k.x).eq(40)): k.cont(2)
            with k.loop(j, 9) as l:
                with k.when((l * 7 % 5).eq(k.x % 5)): k.cont()
                with k.when((s.get() % 97).eq(96)): k.brk(3)
                with k.when((l + i).eq(12)): k.brk(2)
                with k.when((l - j) > 5): k.brk()
                s.set(s.get() + l * i + j)
            s.set(s.get() ^ 3)
        s.set(s.get() + 1)
    o[k.x] = s.get()


@case(300)
def returns(k):
    """Early returns from branches and from loops"""
    a, o = k.buf('a', 'i32', 300, 'rand 61 -50 50'), k.buf('o', 'i32', 300, 'seq 1000 1')
    v = a[k.x]
    with k.when(v < 0):
        with k.when((v % 2).eq(0)): k.ret()
        with k.otherwise(): o[k.x] = v * 2
    with k.otherwise():
        with k.loop(0, v) as i:
            with k.when(a[i] > 40): k.ret()
            o[k.x] = i
    with k.when(k.x > 250): k.ret()
    with k.loop(0, 3): o[k.x] = o.load(k.x) + 100


@case(200)
def switches(k):
    """Dense and thin switches, two numbers with the same place"""
    a, o = k.buf('a', 'i32', 200, 'rand 62 -3 12'), k.buf('o', 'i64', 400)
    r = k.var(0); v = a[k.x]
    k.pick(v, {n: (lambda n=n: r.set(v * n + 1)) for n in range(8)}, lambda: r.set(-v))
    o[k.x * 2] = r.get()
    k.pick(k.x * 7, {0: lambda: r.set(5), 700: lambda: r.set(6), 1 << 33: lambda: r.set(7), -7: lambda: r.set(8)}, lambda: r.set(r.get() + 1))
    o[k.x * 2 + 1] = r.get()


@case(100)
def at_the_end(k):
    """Loops that are tested at their end, up and down"""
    a, o = k.buf('a', 'i32', 100, 'rand 63 -100 100'), k.buf('o', 'i64', 200)
    s, t = k.var(0), k.var(0)
    with k.loop(0, k.x, end=True) as i: s.set(s.get() + a[i])
    with k.loop(k.x, k.const(-1, 'i64'), -1) as i: t.set(t.get() * 3 + a[i])
    o[k.x * 2] = s.get(); o[k.x * 2 + 1] = t.get()


@case(80)
def endless_inside(k):
    """Loops without a head: the way out stands in the middle"""
    o = k.buf('o', 'i64', 160)
    n, c = k.var(k.x + 1), k.var(0)
    with k.forever():
        with k.when(n.get().eq(1)): k.brk()
        n.set(k.select((n.get() & 1).eq(0), n.get() // 2, n.get() * 3 + 1)); c.set(c.get() + 1)
    m = k.var(k.x)
    with k.forever():
        m.set(m.get() + 7)
        with k.when((m.get() % 11).eq(0)): k.brk()
        with k.when(m.get() > 500): k.ret()
    o[k.x * 2] = c.get(); o[k.x * 2 + 1] = m.get()


@case(64)
def swap_loop(k):
    """Phis that exchange their values in every round"""
    o = k.buf('o', 'i64', 192)
    a, b, c = k.var(k.x), k.var(k.x * 3 + 1), k.var(7)
    with k.loop(0, k.x % 9):
        t = a.get(); a.set(b.get()); b.set(c.get()); c.set(t)
    for j, v in enumerate((a, b, c)): o[k.x * 3 + j] = v.get()


@case(90)
def gcd(k):
    """Euclid; the number of rounds depends on the data"""
    a, b = k.buf('a', 'i32', 90, 'rand 64 1 100000'), k.buf('b', 'i32', 90, 'rand 65 0 100000')
    o = k.buf('o', 'i32', 90)
    x, y = k.var(a[k.x]), k.var(b[k.x])
    with k.forever():
        with k.when(y.get().eq(0)): k.brk()
        t = x.get() % y.get(); x.set(y.get()); y.set(t)
    o[k.x] = x.get()


@case(40, 5, 3)
def grid(k):
    """Three axes, the order of the rounds"""
    o = k.buf('o', 'i64', 600)
    o[(k.z * 5 + k.y) * 40 + k.x] = k.x + k.y * 1000 + k.z * 1000000


# ---- failed checks: the lowest round is reported, what the others wrote stays ---------------------------------------------------------
@case(500)
def trap_index(k):
    """Index above the length in several rounds"""
    a, b, o = k.buf('a', 'i32', 500, 'rand 70 0 102'), k.buf('b', 'i32', 101, 'seq 5 3'), k.buf('o', 'i32', 500)
    o[k.x] = 1; o[k.x] = b[a[k.x]]


@case(500)
def trap_negative(k):
    """Index below zero"""
    a, b, o = k.buf('a', 'i32', 500, 'rand 71 -1 90'), k.buf('b', 'i32', 101, 'seq 5 3'), k.buf('o', 'i32', 500)
    o[k.x] = b[a[k.x]]


def trap_sum(k, op, ty, fill):
    a, b, o = k.buf('a', ty, 400, f'{fill[0]}'), k.buf('b', ty, 400, f'{fill[1]}'), k.buf('o', ty, 400)
    x, y = a.load(k.x, ty), b.load(k.x, ty)
    o.store(k.x, y); o.store(k.x, k.sure(op, x, y))


for op, ty, f1, f2 in (('saddt', 'i32', 'rand 72 0 1200000000', 'rand 73 0 1200000000'), ('ssubt', 'i32', 'rand 74 -1100000000 0', 'rand 75 0 1100000000'),
                       ('smult', 'i32', 'rand 76 -60000 60000', 'rand 77 -60000 60000'), ('uaddt', 'i32', 'rand 78 0 2147483647', 'edge 79'),
                       ('usubt', 'i32', 'rand 80 1000 2000', 'rand 81 0 1100'), ('umult', 'i32', 'rand 82 0 66000', 'rand 83 0 66000'),
                       ('saddt', 'i64', 'edge 84', 'edge 85'), ('ssubt', 'i64', 'edge 86', 'edge 87'), ('smult', 'i64', 'rand 88 -3100000000 3100000000', 'rand 89 -3100000000 3100000000'),
                       ('uaddt', 'i64', 'edge 90', 'edge 91'), ('usubt', 'i64', 'rand 92 1000 2000', 'rand 93 0 1100'), ('umult', 'i64', 'rand 94 0 4400000000', 'rand 95 0 4400000000')):
    def f(k, op=op, ty=ty, fs=(f1, f2)): trap_sum(k, op, ty, fs)
    f.__name__ = f'trap_{op}_{ty}'; f.__doc__ = f'{op}.{ty} in rounds where the result does not fit'
    case(400)(f)


@case(500)
def trap_chk(k):
    """Assertions: a comparison gives its operands to the message, other conditions do not"""
    a, o = k.buf('a', 'i32', 500, 'rand 96 0 60'), k.buf('o', 'i32', 500)
    v = a.load(k.x, 'i32')
    k.chk(v < 60); k.chk((v ^ 1).cmp('ule', 100))
    with k.when(k.x > 300): k.chk((v & 32) ^ 32)
    o[k.x] = v


@case(300)
def trap_named(k):
    """Unreachable code that is reached, in a branch"""
    a, o = k.buf('a', 'i32', 300, 'rand 97 0 40'), k.buf('o', 'i32', 300)
    v = a[k.x]
    with k.when(v.eq(11)):
        with k.when(k.x > 100): k.trap()
    o[k.x] = v


@case(60, 7)
def trap_deep(k):
    """A check that fails inside of two loops, after stores that stay"""
    a, o = k.buf('a', 'i32', 64, 'rand 98 0 64'), k.buf('o', 'i32', 420)
    i = k.y * 60 + k.x
    with k.loop(0, 5) as r:
        s = k.var(0, 'i32')
        with k.loop(0, k.x + 1) as j: s.set(s.get() + a.load((j * 7 + r) % 64, 'i32') * a.load(a[(j + k.y * 9 + r) % 64].i64(), 'i32') if False else s.get() + a[a[(j + k.y * 9 + r * 11) % 64]].i32())
        o[i] = s.get()


@case(64, 64)
def trap_every(k):
    """Every round fails; the first one is reported"""
    o = k.buf('o', 'i32', 4096)
    o[k.y * 64 + k.x] = 9
    k.chk((k.x + k.y) < 0)


@case(100, 4, 3)
def trap_axes(k):
    """The order of the rounds counts, not that of one axis"""
    a = k.buf('a', 'i32', 1200, 'rand 99 0 200')
    i = (k.z * 4 + k.y) * 100 + k.x
    k.check(a[i], 200)


# ---- algorithms ----------------------------------------------------------------------------------------------------------------------------
@case(23, 17)
def matmul(k):
    """Matrix product, the inner loop over the common index"""
    n, p, m = 17, 19, 23
    a, b, c = k.buf('a', 'f32', n * p, 'rand 101 -8 8'), k.buf('b', 'f32', p * m, 'rand 102 -8 8'), k.buf('c', 'f32', n * m)
    P, M = k.num(p), k.num(m); s = k.var(0.0, 'f32')
    with k.loop(0, P) as i: s.set(k.fma(a[k.y * P + i], b[i * M + k.x], s.get()))
    c[k.y * M + k.x] = s.get()


@case(17)
def matmul_rows(k):
    """Matrix product, one round for a row of the result"""
    n, p, m = 17, 19, 23
    a, b, c = k.buf('a', 'f32', n * p, 'rand 103 -8 8'), k.buf('b', 'f32', p * m, 'rand 104 -8 8'), k.buf('c', 'f32', n * m)
    P, M = k.num(p), k.num(m)
    with k.loop(0, P) as i:
        x = a[k.x * P + i]
        with k.loop(0, M) as j: c[k.x * M + j] = c[k.x * M + j] + x * b[i * M + j]


@case(62, 30)
def stencil(k):
    """Five points inside of a border"""
    a, b = k.buf('a', 'f32', 2048, 'rand 105 -100 100'), k.buf('b', 'f32', 2048)
    w = k.num(64); i = (k.y + 1) * w + k.x + 1
    b[i] = (a[i - 1] + a[i + 1] + a[i - w] + a[i + w]) * 0.25 - a[i]


@case(64, 32)
def stencil_edges(k):
    """Nine points, indices clamped at the borders"""
    a, b = k.buf('a', 'f32', 2048, 'rand 106 -100 100'), k.buf('b', 'f32', 2048)
    w, h = k.num(64), k.num(32); s = k.var(0.0, 'f32')
    with k.loop(-1, 2) as dy:
        with k.loop(-1, 2) as dx:
            y = k.bi('smax', k.bi('smin', k.y + dy, h - 1), 0); x = k.bi('smax', k.bi('smin', k.x + dx, w - 1), 0)
            s.set(s.get() + a[y * w + x])
    b[k.y * w + k.x] = s.get() * (1.0 / 9)


@case(80, 50)
def mandelbrot(k):
    """Escape time, the condition is made of two"""
    o = k.buf('o', 'i32', 4000); w, n = k.num(80), k.num(200)
    cx, cy = k.x.f32() * (3.0 / 80) - 2.25, k.y.f32() * (2.5 / 50) - 1.25
    x, y, i = k.var(0.0, 'f32'), k.var(0.0, 'f32'), k.var(0)
    with k.forever():
        a, b = x.get(), y.get(); aa, bb = a * a, b * b
        with k.when((((i.get() < n) & ((aa + bb) <= 4.0))).eq(0)): k.brk()
        y.set((a + a) * b + cy); x.set(aa - bb + cx); i.set(i.get() + 1)
    o[k.y * w + k.x] = i.get()


@case(96, 64)
def triangle(k):
    """Pixels covered by triangles: edge functions in integers, the nearest one wins"""
    v, o = k.buf('v', 'i32', 7 * 20, 'rand 107 0 95'), k.buf('o', 'i32', 6144)
    n = k.num(20); best, who = k.var(1000), k.var(-1)
    with k.loop(0, n) as t:
        p = [v[t * 7 + j] for j in range(7)]
        def side(i, j): return (p[2 * j] - p[2 * i]) * (k.y - p[2 * i + 1]) - (p[2 * j + 1] - p[2 * i + 1]) * (k.x - p[2 * i])
        a, b, c = side(0, 1), side(1, 2), side(2, 0)
        inside = (((a >= 0) & (b >= 0)) & (c >= 0)) | (((a <= 0) & (b <= 0)) & (c <= 0))
        with k.when(inside):
            with k.when(p[6] < best.get()): best.set(p[6]); who.set(t)
    o[k.y * 96 + k.x] = who.get()


@case(12)
def softmax(k):
    """Rows of a matrix: maximum, exponential function, sum"""
    a, o = k.buf('a', 'f32', 12 * 40, 'rand 108 -20 20'), k.buf('o', 'f32', 12 * 40)
    n = k.num(40); top, s = k.var(a[k.x * n]), k.var(0.0, 'f32')
    with k.loop(1, n) as i: top.set(k.bi('fmax', top.get(), a[k.x * n + i]))
    with k.loop(0, n) as i:
        e = exp32(k, a[k.x * n + i] - top.get()); o[k.x * n + i] = e; s.set(s.get() + e)
    with k.loop(0, n) as i: o[k.x * n + i] = o[k.x * n + i] / s.get()


@case(24)
def dot_q4(k):
    """Quantised product: blocks of 32 numbers of 4 bits with a scale in f16"""
    blocks = 6
    d, q = k.buf('d', 'f16', 24 * blocks, 'rand 109 1 4'), k.buf('q', 'u8', 24 * blocks * 16, 'rand 110 0 255')
    x, o = k.buf('x', 'i8', blocks * 32, 'rand 111 -127 127'), k.buf('o', 'f32', 24)
    n = k.num(blocks); s = k.var(0.0, 'f32')
    with k.loop(0, n) as b:
        t = k.var(0, 'i32'); row = k.x * n + b
        with k.loop(0, 16) as i:
            y = q.load(row * 16 + i, 'i32')
            t.set(t.get() + ((y & 15) - 8) * x.load(b * 32 + i, 'i32') + (k.bi('shr', y, 4) - 8) * x.load(b * 32 + i + 16, 'i32'))
        s.set(k.fma(t.get().f32(), d[row], s.get()))
    o[k.x] = s.get()


@case(24)
def dot_q8(k):
    """Quantised product of bytes, 32-bit sums"""
    q, x, o = k.buf('q', 'i8', 24 * 128, 'rand 112 -127 127'), k.buf('x', 'i8', 128, 'rand 113 -127 127'), k.buf('o', 'i32', 24)
    n = k.num(128); s = k.var(0, 'i32')
    with k.loop(0, n) as i: s.set(s.get() + (q[k.x * n + i] * x[i]).i32())
    o[k.x] = s.get()


@case(16)
def dot_ternary(k):
    """Weights -1, 0, 1 packed by five into a byte (base 3)"""
    q, x, o = k.buf('q', 'u8', 16 * 20, 'rand 114 0 242'), k.buf('x', 'i8', 100, 'rand 115 -127 127'), k.buf('o', 'i32', 16)
    s = k.var(0, 'i32')
    with k.loop(0, 20) as b:
        w = k.var(q[k.x * 20 + b])
        with k.loop(0, 5) as i:
            s.set(s.get() + ((w.get() % 3 - 1) * x[b * 5 + i]).i32()); w.set(w.get() // 3)
    o[k.x] = s.get()


@case(5000)
def histogram(k):
    """Atomic counters"""
    a, h = k.buf('a', 'u8', 5000, 'rand 116 0 255'), k.buf('h', 'i32', 64)
    i = a[k.x] // 4; k.check(i, 64)
    k.ins('aadd.i32', 'i32', i * 4 + h.address(), k.const(1, 'i32'))


@case(2000)
def atomics(k):
    """Every atomic operation whose result does not depend on the order"""
    a, h = k.buf('a', 'i32', 2000, 'rand 117 -2000000000 2000000000'), k.buf('h', 'i32', 40, 'seq 1 0')
    v = a[k.x].i32(); p = h.address()
    for j, (f, w) in enumerate((('aadd', v), ('aand', v | 0x0f0f0f0f), ('aor', v & 0x00ff00ff), ('axor', v), ('aadd', k.const(1, 'i32')))):
        k.ins(f'{f}.i32', 'i32', p + j * 4, w)
    # The largest number, by exchange as long as somebody else was faster
    q = p + 80; old = k.var(k.ins('aload.i32', 'i32', q))
    with k.forever():
        with k.when(old.get() >= v): k.brk()
        got = k.ins('acas.i32', 'i32', q, old.get(), v)
        with k.when(got.eq(old.get())): k.brk()
        old.set(got)
    with k.when(k.x.eq(1234)): k.emit(f'astore {p + 84}, {k.const(77, "i32")}'); k.ins('aswap.i32', 'i32', p + 88, k.const(78, 'i32')); k.emit('fence')


@case(1000)
def atomic_wide(k):
    """64-bit counters whose old value nobody reads"""
    a, h = k.buf('a', 'i64', 1000, 'edge 118'), k.buf('h', 'i64', 4, 'seq -1 0')
    v = a[k.x]; p = h.address()
    for j, (f, w) in enumerate((('aadd', v), ('aand', v | 0x0f0f0f0f0f0f0f0f), ('aor', v & 0x00ff00ff00ff00ff), ('axor', v))): k.ins(f'{f}.i64', 'i64', p + j * 8, w)


@case(50)
def slots(k):
    """Memory of the thread: an insertion sort"""
    a, o = k.buf('a', 'i32', 50 * 16, 'rand 119 -999 999'), k.buf('o', 'i32', 50 * 16)
    s = k.slot(64, 4)
    with k.loop(0, 16) as i:
        v = a.load(k.x * 16 + i, 'i32'); j = k.var(i)
        with k.forever():
            with k.when(j.get().eq(0)): k.brk()
            w = k.load('i32', s, j.get(), 4, -4, 'i32')
            with k.when(w <= v): k.brk()
            k.save('i32', w, s, j.get(), 4); j.set(j.get() - 1)
        k.save('i32', v, s, j.get(), 4)
    with k.loop(0, 16) as i: o[k.x * 16 + i] = k.load('i32', s, i, 4, 0, 'i32')


@case(40)
def slots_mixed(k):
    """Two slots, one address that points into either; fields of several widths"""
    o = k.buf('o', 'i64', 120)
    s, t = k.slot(32), k.slot(32)
    k.save('i64', k.const(0, 'i64'), s, off=8); k.save('i64', k.const(5, 'i64'), t, off=8); k.save('i64', k.const(0, 'i64'), t, off=16)
    p = k.select((k.x % 3).eq(0), s, t)
    k.save('i32', k.x.i32(), p, off=8); k.save('u8', k.const(200, 'i32'), p, off=13); k.save('f32', k.x.f32(), t, off=16)
    o[k.x * 3] = k.load('i64', s, off=8); o[k.x * 3 + 1] = k.load('i64', t, off=8); o[k.x * 3 + 2] = k.load('i64', t, off=16)


@case(30)
def levenshtein(k):
    """Distance of texts, a row of the table in a slot"""
    a, b, o = k.buf('a', 'u8', 30 * 12, 'rand 120 97 100'), k.buf('b', 'u8', 12, 'rand 121 97 100'), k.buf('o', 'i32', 30)
    r = k.slot(52, 4)
    with k.loop(0, 13) as j: k.save('i32', j.i32(), r, j, 4)
    with k.loop(0, 12) as i:
        up = k.var(k.load('i32', r, ty='i32')); k.save('i32', (i + 1).i32(), r)
        with k.loop(0, 12) as j:
            old = k.load('i32', r, j, 4, 4, 'i32'); left = k.load('i32', r, j, 4, 0, 'i32')
            c = up.get() + a[k.x * 12 + i].ne(b[j])
            k.save('i32', k.bi('smin', c, k.bi('smin', old, left) + 1), r, j, 4, 4); up.set(old)
    o[k.x] = k.load('i32', r, off=48, ty='i32')


@case(100)
def sparse(k):
    """Rows of a sparse matrix; the index of the column comes from memory"""
    p, c = k.buf('p', 'i32', 101, 'seq 0 7'), k.buf('c', 'i32', 700, 'rand 122 0 99')
    v, x, o = k.buf('v', 'f32', 700, 'rand 123 -9 9'), k.buf('x', 'f32', 100, 'rand 124 -9 9'), k.buf('o', 'f32', 100)
    s = k.var(0.0, 'f32')
    with k.loop(p[k.x], p[k.x + 1]) as i: s.set(k.fma(v[i], x[c[i]], s.get()))
    o[k.x] = s.get()


@case(500)
def tokens(k):
    """Indices of 32 bits without a sign"""
    t, e, o = k.buf('t', 'u32', 500, 'rand 125 0 63'), k.buf('e', 'f32', 64 * 4, 'rand 126 -9 9'), k.buf('o', 'f32', 2000)
    with k.loop(0, 4) as j: o[k.x * 4 + j] = e[t[k.x] * 4 + j]


@case(30, 20)
def convolution(k):
    """Two-dimensional convolution with a 3 x 3 kernel, channels summed"""
    a, w, o = k.buf('a', 'f32', 3 * 22 * 32, 'rand 127 -4 4'), k.buf('w', 'f32', 27, 'rand 128 -4 4'), k.buf('o', 'f32', 600)
    s = k.var(0.0, 'f32'); W, H = k.num(32), k.num(22)
    with k.loop(0, 3) as c:
        with k.loop(0, 3) as j:
            with k.loop(0, 3) as i: s.set(k.fma(a[(c * H + k.y + j) * W + k.x + i], w[(c * 3 + j) * 3 + i], s.get()))
    o[k.y * 30 + k.x] = s.get()


@case(48)
def bodies(k):
    """Forces between bodies"""
    p, o = k.buf('p', 'f32', 48 * 4, 'rand 129 -50 50'), k.buf('o', 'f32', 144, ulp=0)
    n = k.num(48); f = [k.var(0.0, 'f32') for _ in range(3)]; q = [p[k.x * 4 + j] for j in range(3)]
    with k.loop(0, n) as i:
        d = [p[i * 4 + j] - q[j] for j in range(3)]
        r = d[0] * d[0] + d[1] * d[1] + d[2] * d[2] + 0.01
        s = p[i * 4 + 3] / (r * k.un('fsqrt', r))
        for j in range(3): f[j].set(k.fma(d[j], s, f[j].get()))
    for j in range(3): o[k.x * 3 + j] = f[j].get()


@case(40, 30)
def life(k):
    """Game of life on a torus"""
    a, o = k.buf('a', 'u8', 1200, 'rand 130 0 1'), k.buf('o', 'u8', 1200)
    s = k.var(0)
    with k.loop(0, 9) as i:
        with k.when(i.ne(4)): s.set(s.get() + a[(k.y + i // 3 + 29) % 30 * 40 + (k.x + i % 3 + 39) % 40])
    n = s.get(); o[k.y * 40 + k.x] = n.eq(3) | (n.eq(2) & a[k.y * 40 + k.x].i32())


@case(64)
def crc32(k):
    """Table in constant memory, bytes of a buffer"""
    a, o = k.buf('a', 'u8', 64 * 9, 'rand 131 0 255'), k.buf('o', 'u32', 64)
    t = []
    for n in range(256):
        for _ in range(8): n = (n >> 1) ^ (0xedb88320 if n & 1 else 0)
        t.append(n.to_bytes(4, 'little').hex())
    k.extra = [f'data @table align 4 x"{"".join(t)}"']
    p = k.ins('addr.i64', 'i64', None, text='@table'); c = k.var(-1, 'i32')
    with k.loop(0, 9) as i:
        j = (c.get() ^ a[k.x * 9 + i].i32()) & 255
        c.set(k.load('i32', p, k.ins('zext.i64', 'i64', j), 4, 0, 'i32') ^ k.bi('shr', c.get(), 8))
    o[k.x] = c.get() ^ -1


@case(400)
def random_numbers(k):
    """xorshift and a multiplication that wraps, in 32 and 64 bits"""
    o, p = k.buf('o', 'i32', 400), k.buf('p', 'i64', 400)
    a, b = k.var((k.x * 7919 + 1).i32()), k.var(k.x * 0x9E3779B97F4A7C15 % 2**63 + 1 if False else k.x + 0x1234567)
    with k.loop(0, 20):
        x = a.get(); x = x ^ (x << 13); x = x ^ k.bi('shr', x, 17); a.set(x ^ (x << 5))
        y = b.get(); y = y ^ k.bi('shr', y, 12); y = y ^ (y << 25); b.set((y ^ k.bi('shr', y, 27)) * 0x2545F4914F6CDD1D)
    o[k.x] = a.get(); p[k.x] = b.get()


@case(33, 25)
def bilinear(k):
    """An image scaled up; bytes, fractions, clamped indices"""
    a, o = k.buf('a', 'u8', 20 * 15, 'rand 132 0 255'), k.buf('o', 'u8', 33 * 25)
    w, h = k.num(20), k.num(15)
    fx, fy = (k.x.f32() + 0.5) * (20.0 / 33) - 0.5, (k.y.f32() + 0.5) * (15.0 / 25) - 0.5
    x0, y0 = k.un('ffloor', fx), k.un('ffloor', fy); tx, ty = fx - x0, fy - y0
    def at(dx, dy):
        x = k.bi('smax', k.bi('smin', x0.i64() + dx, w - 1), 0); y = k.bi('smax', k.bi('smin', y0.i64() + dy, h - 1), 0)
        return a[y * w + x].f32()
    top = k.fma(at(1, 0) - at(0, 0), tx, at(0, 0)); low = k.fma(at(1, 1) - at(0, 1), tx, at(0, 1))
    o[k.y * 33 + k.x] = (k.fma(low - top, ty, top) + 0.5).i32()


@case(300)
def blend(k):
    """Colours over colours in bytes, division by 255 without a division"""
    a, b, o = k.buf('a', 'u8', 1200, 'rand 133 0 255'), k.buf('b', 'u8', 1200, 'rand 134 0 255'), k.buf('o', 'u8', 1200)
    al = a[k.x * 4 + 3]
    with k.loop(0, 4) as i:
        t = a[k.x * 4 + i] * al + b[k.x * 4 + i] * (255 - al) + 128
        o[k.x * 4 + i] = k.bi('shr', t + k.bi('shr', t, 8), 8)


@case(200)
def nearest(k):
    """The nearest of several centres"""
    p, c, o = k.buf('p', 'f32', 600, 'rand 135 -99 99'), k.buf('c', 'f32', 24, 'rand 136 -99 99'), k.buf('o', 'i32', 200)
    best, who = k.var(1e30, 'f32'), k.var(0)
    with k.loop(0, 8) as i:
        d = k.var(0.0, 'f32')
        with k.loop(0, 3) as j: t = p[k.x * 3 + j] - c[i * 3 + j]; d.set(k.fma(t, t, d.get()))
        with k.when(d.get() < best.get()): best.set(d.get()); who.set(i)
    o[k.x] = who.get()


@case(128)
def butterfly(k):
    """One step of a Fourier transform, order of the bits reversed"""
    r, i, o = k.buf('r', 'f32', 256, 'rand 137 -9 9'), k.buf('i', 'f32', 256, 'rand 138 -9 9'), k.buf('o', 'f32', 512, ulp=0)
    w = k.buf('w', 'f32', 256, 'rand 139 -1 1')
    a = k.bi('shr', k.op('rbit', 'i32', k.x.i32()), 25).i64(); b = a + 128
    c, s = w[k.x * 2], w[k.x * 2 + 1]
    x, y = r[b] * c - i[b] * s, r[b] * s + i[b] * c
    for j, v in enumerate((r[a] + x, i[a] + y, r[a] - x, i[a] - y)): o[k.x * 4 + j] = v


@case(400)
def functions(k):
    """Functions as the library computes them"""
    a, b, o = k.buf('a', 'f32', 400, 'rand 140 -60 60'), k.buf('b', 'f32', 400, 'edge 141'), k.buf('o', 'f32', 400 * 8)
    x, y = a.load(k.x) * 0.7371, b.load(k.x)
    sin, cos = sincos32(k, x)
    fs = [exp32(k, x * 2.5), ln32(k, k.un('fabs', x)), sin, cos, exp32(k, y), ln32(k, y), 1.0 / k.un('fsqrt', k.un('fabs', x)), k.un('fround', y)]
    for j, f in enumerate(fs): o.store(k.x * 8 + j, f)


@case(400)
def exact_calls(k):
    """The functions of C that may be called, because every machine computes them exactly"""
    a, b, o = k.buf('a', 'f32', 400, 'edge 143'), k.buf('b', 'f32', 400, 'edge 144'), k.buf('o', 'f32', 400 * 8)
    x, y = a.load(k.x), b.load(k.x)
    fs = [k.callx('sqrtf', x), k.callx('floorf', x), k.callx('ceilf', x), k.callx('truncf', x), k.callx('roundf', x), k.callx('roundf', y * 0.5),
          k.callx('fminf', x, y), k.callx('fmaxf', x, y)]
    for j, f in enumerate(fs): o.store(k.x * 8 + j, f)


@case(60)
def layer_norm(k):
    """Mean and variance of a row"""
    a, o = k.buf('a', 'f32', 60 * 32, 'rand 142 -9 9'), k.buf('o', 'f32', 60 * 32)
    n = k.num(32); s, v = k.var(0.0, 'f32'), k.var(0.0, 'f32')
    with k.loop(0, n) as i: s.set(s.get() + a[k.x * n + i])
    m = s.get() / n.f32()
    with k.loop(0, n) as i: d = a[k.x * n + i] - m; v.set(k.fma(d, d, v.get()))
    q = 1.0 / k.un('fsqrt', v.get() / n.f32() + 1e-5)
    with k.loop(0, n) as i: o[k.x * n + i] = (a[k.x * n + i] - m) * q


@case(40)
def block_copy(k):
    """mcopy and mfill"""
    a, o = k.buf('a', 'u8', 40 * 32, 'rand 143 0 255'), k.buf('o', 'u8', 40 * 32, 'rand 144 0 255')
    p, q = a.address(), o.address()
    k.emit(f'mcopy {q + k.x * 32 + 3}, {p + k.x * 32 + 1}, {k.x % 20}')
    k.emit(f'mfill {q + k.x * 32 + 24}, {k.x + 250}, {k.const(5, "i64")}')


@case(200)
def bf16_dot(k):
    """Numbers of 16 bits with the range of f32"""
    a, b, o = k.buf('a', 'bf16', 800, 'rand 145 -50 50'), k.buf('b', 'f16', 800, 'rand 146 -50 50'), k.buf('o', 'f32', 200)
    s = k.var(0.0, 'f32')
    with k.loop(0, 4) as i: s.set(k.fma(a[k.x * 4 + i], b[k.x * 4 + i], s.get()))
    o[k.x] = s.get()


@case(50)
def calls(k):
    """Functions of the module: several results, a check inside, a call in a loop, one that never returns"""
    a, o = k.buf('a', 'i32', 50, 'rand 147 -20 20'), k.buf('o', 'i64', 100)
    k.extra = '''func @split(i64, i64) -> (i64, i64) {
b0:
  %0 = param.i64 0
  %1 = param.i64 1
  %2 = icmp.lt.i64 %0, 0
  br %2, b1, b2
b1:
  %3 = neg.i64 %0
  %4 = call.i64 @twice(%3)
  ret %4, %1
b2:
  chkidx %0, %1, site 900
  %5 = srem.i64 %0, %1
  %6 = sdiv.i64 %0, %1
  ret %5, %6
}
func @twice(i64) -> (i64) pure {
b0:
  %0 = param.i64 0
  %1 = add.i64 %0, %0
  ret %1
}
func @wrong(i64) -> (i64) noret {
b0:
  trap site 901
}'''.split('\n')
    s = k.var(0); v = a[k.x]
    with k.loop(0, 4) as i:
        q = k.ins('call.i64', 'i64', None, text=f'@split({v + i}, {k.const(100, "i64")})'); r = k.ins('proj.i64', 'i64', None, text=f'{q}, 1')
        with k.when(q.eq(12345)): s.set(k.ins('call.i64', 'i64', None, text=f'@wrong({q})'))
        s.set(s.get() * 3 + q - r)
    o[k.x * 2] = s.get(); o[k.x * 2 + 1] = k.ins('call.i64', 'i64', None, text=f'@twice({s.get()})')


for name, text in CASES:
    with open(os.path.join(OUT, name + '.rir'), 'w') as f: f.write(text)
print(len(CASES), 'cases')
