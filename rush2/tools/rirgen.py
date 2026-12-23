#!/usr/bin/env python3
"""Development aid: random RIR programs that are well typed, always end, and print what they compute.

usage: rirgen.py SEED [options] > FILE.rir          one program; the same seed and options give the same program
       rirgen.py SEED --count N --dir DIR [options]  DIR/SEED.rir and the N - 1 that follow
  --no-float --no-vector --no-trap     leave these operations out; --no-trap leaves out all checks
  --calls --loops --pressure           more functions and calls, more loops, more live values than there are registers
  --again                              operations with operands that an operation of the block has had, the same one or its counterpart
  --regions                            memory from regions, and resources; the tool needs these routines of docs/runtime.md
  --statements N --nesting N --functions N    size: statements of a function, depth of loops and branches, functions
  --c                                  C for clang instead of RIR (tools/rir2c.py)

A program never reads memory it did not write, never leaves an object, prints no address and shows no bits of NaN. It keeps
its promises (`pure`, `reads`, `total`, `ro`, `nt`, `tag`), so optimisers may believe them. A check fails in about one
program of fifteen; which one of several failing checks is reported may differ, everything else is exact."""
import argparse, os, random, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rir2c
from rirbuild import Program, Value

SIZE = {'u8': 1, 'i8': 1, 'u16': 2, 'i16': 2, 'u32': 4, 'i32': 4, 'i64': 8, 'f16': 2, 'bf16': 2, 'f32': 4, 'f64': 8, 'v': 16}
TYPE = {'v4': 'v', 'v2': 'v', 'ptr': 'i64'}         # v4 and v2 are vectors of f32 and f64 whose NaN lanes have unknown bits
NAN = {'f32': 0x7fc00000, 'f64': 0x7ff8000000000000}
SHAPES = ('16b', '8h', '4s', '2d')
BINARY = 'add add add sub sub mul mul and or xor xor shl shr sar ror sdiv udiv srem urem smulh umulh smin smax umin umax'.split()
SHIFTS, DIVISIONS = ('shl', 'shr', 'sar', 'ror'), ('sdiv', 'udiv', 'srem', 'urem')
UNARY = 'neg not clz ctz popcnt bswap rbit abs sext8 sext16 zext8 zext16'.split()
FLOAT_BINARY = 'fadd fadd fsub fsub fmul fmul fdiv fmin fmax'.split()
VECTOR_BINARY = ('vadd vsub vmul vand vor vxor vcmeq vcmgt vcmge vcmhi vcmhs vsmin vsmax vumin vumax vzip1 vzip2 vuzp1 vuzp2 vaddp '
                 'vtbl vextq vsqadd vsqsub vuqadd vuqsub').split()
LOADED = {'i64': 'i64 i64 i64 u8 i8 u16 i16 u32 i32'.split(), 'i32': 'i32 i32 u32 u8 i8 u16 i16'.split(), 'f32': 'f32 f32 f32 f16 bf16'.split()}
STORED = {'i64': 'i64 i64 u8 i8 u16 i16 u32 i32'.split(), 'i32': 'i32 u8 u16'.split(), 'f32': LOADED['f32']}
NUMBERS = [0, 1, -1, 2, 3, 5, 7, 8, 10, 12, 16, 31, 63, 64, 100, 127, 128, 255, 256, 1000, 4095, 4096, 4097, 65535, 65536, 0x5555,
           0xff00, 0x12345678, 2**31 - 1, -2**31, 2**31, 2**32 - 1, 2**32, 0x0101010101010101, 0x5555555555555555, 0x123456789abcdef0, 2**63 - 1, -2**63, -10, -100, -4096, -65537]
FLOATS = [0.0, -0.0, 1.0, -1.0, 0.5, 2.0, 3.0, 0.1, -2.75, 1e10, 1e-10, 100.0, 31.0, 1.9375, 1e30, 65504.0, 3.141592653589793]


class Area:
    """Memory with known contents: value of its address, bytes, tag, may it be written, whose it is ('' = of this function,
    'caller' = behind a parameter, 'state' = data that everybody writes), may its address be odd"""
    region = scope = None

    def __init__(s, base, size, tag=0, writable=True, outside='', odd=False):
        s.base, s.size, s.tag, s.writable, s.outside, s.odd = base, size, tag, writable, outside, odd
        s.written = False


class Piece(Area):
    """Memory from a region; bytes = what was asked for, scope = the block it was made in"""
    def __init__(s, base, size, bytes, region, scope): Area.__init__(s, base, size, 99); s.bytes, s.region, s.scope = bytes, region, scope


class Region:
    """A region of the function: address of its record, may it have resources, does it begin with memory of the frame"""
    def __init__(s, at, closes, borrowed): s.at, s.closes, s.borrowed = at, closes, borrowed; s.free = '' if closes else 'keeps'


class Resource:
    """Address of its entry, the function that closes it, its region, the block it was made in"""
    def __init__(s, at, closer, region, scope): s.at, s.closer, s.region, s.scope = at, closer, region, scope


class Body:
    """Statements of one function. pool = variables by kind; cost = operations done at most, weight = rounds of the loops around;
    unused = variables whose value nobody has used yet: it goes into `sum` before it is lost, so that a mistake shows"""
    def __init__(s, gen, f, kinds, rets, allowed):
        s.g, s.r, s.f, s.rets, s.allowed = gen, gen.r, f, rets, set(allowed)
        s.pool, s.areas, s.effects, s.cost, s.weight, s.open, s.small_values = [], [], set(), 0, 1, [], []
        s.sum, s.unused, s.regions, s.resources = f.var(f.const('i64', 7)), set(), [], []
        s.made = []                             # operations of --again: block, kind, name, operands
        for v, k in zip(f.p, kinds):
            if k == 'ptr': s.areas.append(Area(v, 64, outside='caller'))
            else: s.pool.append((f.var(v), k))

    def chance(s, p): return s.r.random() < p
    def pick(s, *l): return s.r.choice(l)
    def kinds(s): return s.g.kinds

    # ---- values
    def number(s, ty):
        x = s.r.choice(NUMBERS) if s.chance(0.7) else s.r.getrandbits(64) >> s.r.randrange(64)
        bits = 32 if ty == 'i32' else 64
        x &= (1 << bits) - 1
        return x - (1 << bits) if x >> bits - 1 else x

    def constant(s, k):
        f = s.f
        if k in ('i32', 'i64'): return f.const(k, s.number(k))
        if k in ('f32', 'f64'): return f.of(s.r.choice(FLOATS) if s.chance(0.8) else s.r.uniform(-1000, 1000), k)
        shape = s.pick(*SHAPES)
        if k == 'v': return f.vec('vsplat', shape, s.number('i64'))
        return f.vec('vsplat', '4s' if k == 'v4' else '2d', s.constant('f32' if k == 'v4' else 'f64'))

    def variables(s, k): return [v for v, kind in s.pool if kind == k and v in s.f.env]

    def leaf(s, k):
        l = s.variables(k)
        if l and s.chance(0.85): v = s.r.choice(l); s.unused.discard(v); return s.f.of(v.v, TYPE.get(k, k))
        return s.constant(k)

    def value(s, k, depth):
        """A new or an old value of kind k"""
        s.cost += s.weight
        if depth <= 0 or s.chance(0.12): return s.leaf(k)
        return {'i64': s.integer, 'i32': s.integer, 'f64': s.floating, 'f32': s.floating, 'v': s.vector, 'v4': s.lanes, 'v2': s.lanes}[k](k, depth - 1)

    def own(s, x, k):
        """An operand that has a type, not just a number"""
        return x if isinstance(x, Value) else s.f.const(TYPE.get(k, k), x)

    def known(s, x, k):
        """A floating point value whose NaN has one pattern: before its bits are seen, or after bits became a number"""
        f = s.f
        if k in ('f32', 'f64'): return f.select(x.eq(x), x, f.const(k, NAN[k]))
        shape, ty = ('4s', 'f32') if k == 'v4' else ('2d', 'f64')
        return f.vec('vbsl', '16b', f.vec('vfcmeq', shape, x, x), x, f.vec('vsplat', shape, f.const(ty, NAN[ty])))

    def digest(s, x, k):
        """An i64 that depends on every bit of x"""
        f = s.f; x = s.own(x, k)
        if k in ('f32', 'f64', 'v4', 'v2'): x = s.known(x, k)
        if TYPE.get(k, k) == 'v': return f.vec('vext', '2d', x, 0, ty='i64') + f.op('ror', f.vec('vext', '2d', x, 1, ty='i64'), 7)
        if k[0] == 'f': x = f.conv('bits', 'i64' if k == 'f64' else 'i32', x)
        return f.sext(x) if x.ty == 'i32' else x

    def integer(s, k, d):
        f, r = s.f, s.r
        ways = [(46, 'two'), (9, 'one'), (6, 'select'), (7, 'width'), (7, 'load'), (3, 'compare'), (2, 'undef'), (4, 'small')]
        if s.g.float: ways += [(5, 'float')]
        if s.g.vector: ways += [(6, 'lane')]
        way = pick_weighted(r, ways)
        if way == 'two':
            if s.g.o.again and s.chance(0.6):
                old = [x for x in s.made if x[0] is f.cur and x[1] == k][-6:]
                if old: _, _, op, a, b = r.choice(old); return s.twice(k, op, a, b)
            op = r.choice(BINARY); a = s.value(k, d)
            if s.chance(0.35): b = f.const(k, r.randrange(32 if k == 'i32' else 64) if op in SHIFTS else s.number(k))
            else: b = s.value(k, d)
            if s.chance(0.6) and op in SHIFTS + DIVISIONS: b = f.op('and', b, 15) if op in SHIFTS else f.op('or', f.op('and', b, 63), 1)
            if s.g.o.again: return s.twice(k, op, a, b)
            return f.op(op, b, a) if s.chance(0.05) else f.op(op, a, b)
        if way == 'one': return f.op(r.choice(UNARY), s.value(k, d))
        if way == 'select': return f.select(s.condition(d), s.value(k, d), s.value(k, d))
        if way == 'width': return f.trunc(s.value('i64', d)) if k == 'i32' else f.conv(s.pick('sext', 'zext'), 'i64', s.value('i32', d))
        if way == 'load': return s.load(k)
        if way == 'compare': c = s.compare(d); return c if k == 'i32' else f.zext(c)
        if way == 'undef': u = f.ins(k, f'undef.{k}'); return f.op('xor', u, u) if s.chance(0.5) else f.op('and', u, f.const(k, 0))
        if way == 'small': x = s.small(d); return x if k == 'i64' else f.trunc(x)
        if way == 'float':
            if s.chance(0.6): return f.conv(s.pick('ftosi', 'ftoui'), k, s.value(s.pick('f32', 'f64'), d))
            ty = 'f64' if k == 'i64' else 'f32'
            return f.conv('bits', k, s.known(s.value(ty, d), ty))
        v = s.value('v', d); shape = r.choice(SHAPES[:3]) if k == 'i32' else r.choice(SHAPES)
        if s.chance(0.6): return f.vec('vext', shape, v, r.randrange({'16b': 16, '8h': 8, '4s': 4, '2d': 2}[shape]), ty=k)
        if k == 'i64': return f.vec('vaddv', '2d', v, ty='i64')
        return f.vec(s.pick('vaddv', 'vsminv', 'vsmaxv', 'vuminv', 'vumaxv'), shape, v, ty='i32')

    def twice(s, k, op, a, b):
        """The operation or its counterpart, remembered for more of the kind"""
        other = {'sdiv': 'srem', 'srem': 'sdiv', 'udiv': 'urem', 'urem': 'udiv', 'add': 'sub', 'sub': 'add', 'mul': 'smulh', 'smulh': 'mul', 'umulh': 'mul', 'smin': 'smax', 'smax': 'smin',
                 'umin': 'umax', 'umax': 'umin', 'shr': 'sar', 'sar': 'shr'}.get(op, op)
        s.made.append((s.f.cur, k, op, a, b))
        return s.f.op(other if s.chance(0.5) and not (k == 'i32' and other in ('smulh', 'umulh')) else op, a, b)

    def small(s, d):
        """An i64 from -65536 to 65535, so that a few checked operations always fit"""
        f = s.f
        l = [v for v, seen in s.small_values if seen in s.open]
        if l and s.chance(0.5): return s.r.choice(l)
        way = s.r.randrange(4)
        if way == 0: return s.value('i64', d) & s.pick(1, 7, 15, 255, 1023, 65535)
        if way == 1: return f.op('sext16', s.value('i64', d))
        if way == 2: return f.zext(s.compare(d))
        return f.op('smin', f.op('smax', s.value('i64', d), -s.r.randrange(1, 60000)), s.r.randrange(1, 60000))

    def compare(s, d):
        """0 or 1"""
        f = s.f; k = s.pick('i64', 'i64', 'i32', *(['f64', 'f32'] if s.g.float else []))
        a = s.own(s.value(k, d), k); b = s.value(k, d) if s.chance(0.6) else s.constant(k)
        c = a.cmp(s.pick('eq', 'ne', 'lt', 'le', 'gt', 'ge') if k[0] == 'f' else s.pick('eq', 'ne', 'lt', 'le', 'gt', 'ge', 'ult', 'ule', 'ugt', 'uge'), b)
        if s.chance(0.15): c = f.op(s.pick('and', 'or', 'xor'), c, s.compare(d - 1) if d > 0 else f.const('i32', 1))
        return c

    def condition(s, d):
        """Any i32 will do"""
        way = s.r.random()
        if way < 0.6: return s.compare(d)
        if way < 0.75: return s.f.trunc(s.sum.v & (1 << s.r.randrange(8)))
        if way < 0.9: return s.f.trunc(s.value('i64', d) & (1 << s.r.randrange(32)))
        return s.value('i32', d)

    def floating(s, k, d):
        f, r = s.f, s.r
        ways = [(50, 'two'), (14, 'one'), (12, 'three'), (6, 'select'), (8, 'integer'), (6, 'width'), (5, 'load'), (3, 'bits'), (1, 'function')]
        if s.g.vector: ways += [(6, 'lane')]
        way = pick_weighted(r, ways)
        if way == 'two': return f.op(r.choice(FLOAT_BINARY), s.value(k, d), s.value(k, d) if s.chance(0.7) else s.constant(k))
        if way == 'one': return f.op(s.pick('fneg', 'fabs', 'fsqrt', 'ffloor', 'fceil', 'ftrunc', 'fround'), s.value(k, d))
        if way == 'three': return f.op(s.pick('fma', 'fms', 'fnma'), s.value(k, d), s.value(k, d), s.value(k, d))
        if way == 'select': return f.select(s.condition(d), s.value(k, d), s.value(k, d))
        if way == 'integer': return f.conv(s.pick('sitof', 'uitof'), k, s.own(s.value(s.pick('i32', 'i64'), d), 'i64'))
        if way == 'width': return f.conv('fext', 'f64', s.value('f32', d)) if k == 'f64' else f.conv('fcut', 'f32', s.value('f64', d))
        if way == 'load': return s.load(k)
        if way == 'function':
            a, b = s.own(s.value(k, d), k), s.own(s.value(k, d), k)
            return f.callx(k, 'fmod' if k == 'f64' else 'fmodf', a, b, attrs=s.pick('', 'pure', 'pure total'))
        if way == 'bits': ty = 'i64' if k == 'f64' else 'i32'; return s.known(f.conv('bits', k, s.own(s.value(ty, d), ty)), k)
        kind, shape, n = ('v4', '4s', 4) if k == 'f32' else ('v2', '2d', 2)
        v = s.value(kind, d)
        if s.chance(0.6): return f.vec('vext', shape, v, r.randrange(n), ty=k)
        return f.vec(s.pick('vfaddv', 'vfminv', 'vfmaxv'), shape, v, ty=k)

    def vector(s, k, d):
        f, r = s.f, s.r
        ways = [(46, 'two'), (5, 'wide'), (18, 'one'), (8, 'three'), (9, 'splat'), (6, 'insert'), (8, 'narrow'), (6, 'load'), (3, 'select')] + ([(8, 'float')] if s.g.float else [])
        way = pick_weighted(r, ways); v = lambda: s.value('v', d); shape = r.choice(SHAPES); w = {'16b': 8, '8h': 16, '4s': 32, '2d': 64}[shape]
        if way == 'two':
            op = r.choice(VECTOR_BINARY)
            if op in ('vand', 'vor', 'vxor', 'vtbl', 'vextq'): shape = '16b'
            if op in ('vmul', 'vsmin', 'vsmax', 'vumin', 'vumax') and shape == '2d': shape = '4s'
            return f.vec(op, shape, v(), v(), *([r.randrange(16)] if op == 'vextq' else []))
        if way == 'one':
            op = s.pick('vnot', 'vneg', 'vabs', 'vcnt', 'vrev', 'vshl', 'vshr', 'vsar', 'vsxtl', 'vuxtl')
            if op in ('vnot', 'vcnt'): shape = '16b'
            if op in ('vrev', 'vsxtl', 'vuxtl') and shape == '2d': shape, w = '8h', 16
            if op == 'vrev': return f.vec(op, shape, v(), r.choice([g for g in (16, 32, 64) if g > w]))
            if op in ('vsxtl', 'vuxtl'): return f.vec(op, shape, v(), r.randrange(2))
            if op in ('vshl', 'vshr', 'vsar'): return f.vec(op, shape, v(), r.randrange(w))
            return f.vec(op, shape, v())
        if way == 'wide':
            op = s.pick('vsmull', 'vumull', 'vsadalp', 'vuadalp'); shape = r.choice(SHAPES[:3])
            return f.vec(op, shape, v(), v(), *([r.randrange(2)] if op.endswith('mull') else []))
        if way == 'three':
            op = s.pick('vmla', 'vbsl', 'vsdot', 'vudot')
            return f.vec(op, '16b' if op == 'vbsl' else '4s' if op != 'vmla' or shape == '2d' else shape, v(), v(), v())
        if way == 'splat': return f.vec('vsplat', shape, s.own(s.value('i64' if shape == '2d' else s.pick('i32', 'i64'), d), 'i64'))
        if way == 'insert': return f.vec('vins', shape, v(), s.own(s.value('i64' if shape == '2d' else s.pick('i32', 'i64'), d), 'i64'), r.randrange(128 // w))
        if way == 'narrow':
            op = s.pick('vxtn', 'vsqxtn', 'vuqxtn', 'vsqxtun', 'vshrn'); shape = r.choice(SHAPES[:3]); w = {'16b': 8, '8h': 16, '4s': 32}[shape]
            return f.vec(op, shape, v(), r.randrange(1, w + 1) if op == 'vshrn' else 'none' if s.chance(0.3) else v())
        if way == 'load': return s.load(k)
        if way == 'select': return f.select(s.condition(d), v(), v())
        kind = s.pick('v4', 'v2'); shape = '4s' if kind == 'v4' else '2d'
        x = s.value(kind, d)
        if s.chance(0.4): return s.known(x, kind)
        if s.chance(0.5): return f.vec(s.pick('vftosi', 'vftoui'), shape, x)
        return f.vec(s.pick('vfcmeq', 'vfcmgt', 'vfcmge'), shape, x, s.value(kind, d))

    def lanes(s, k, d):
        """Vectors of floating point numbers"""
        f = s.f; shape, ty = ('4s', 'f32') if k == 'v4' else ('2d', 'f64')
        way = pick_weighted(s.r, [(50, 'two'), (14, 'one'), (12, 'three'), (8, 'splat'), (6, 'width'), (8, 'integer'), (5, 'bits'), (4, 'insert')])
        v = lambda: s.value(k, d)
        if way == 'two': return f.vec(s.pick('vfadd', 'vfsub', 'vfmul', 'vfdiv', 'vfmin', 'vfmax'), shape, v(), v())
        if way == 'one': return f.vec(s.pick('vfneg', 'vfabs', 'vfsqrt', 'vffloor', 'vfceil', 'vftrunc', 'vfround'), shape, v())
        if way == 'three': return f.vec(s.pick('vfma', 'vfnma'), shape, v(), v(), v())
        if way == 'splat': return f.vec('vsplat', shape, s.value(ty, d))
        if way == 'insert': return f.vec('vins', shape, v(), s.value(ty, d), s.r.randrange(4 if k == 'v4' else 2))
        if way == 'width':
            if k == 'v2': return f.vec('vfext', '4s', s.value('v4', d), s.r.randrange(2))
            return f.vec('vfcut', '4s', s.value('v2', d), 'none' if s.chance(0.3) else s.value('v2', d))
        if way == 'integer': return f.vec(s.pick('vsitof', 'vuitof'), shape, s.value('v', d))
        return s.known(s.value('v', d), k)

    # ---- memory
    def place(s, area, size, d=1):
        """(address, index, scale, offset) of `size` bytes inside the area"""
        f, r = s.f, s.r
        base, room, at = area.base, area.size - size, 0
        if s.chance(0.2): at = -r.choice([1, 8, 16, area.size // 2, r.randrange(area.size)]); base = base + -at if s.chance(0.7) else f.op('sub', base, at)
        if s.chance(0.45): o = r.randrange(room + 1); return base, None, 1, at + (o if s.chance(0.2) else o // size * size)
        scale = r.choice([1, 2, 4, 8, 16, size, size]); n = 1
        while n * 2 * scale - scale <= room and n < 4096: n *= 2
        if n == 1: return base, None, 1, at
        o = r.randrange(room - (n - 1) * scale + 1)
        if s.chance(0.25): i = f.conv(s.pick('sext', 'zext'), 'i64', s.own(s.value('i32', d), 'i32') & (n - 1))
        else: i = s.own(s.value('i64', d), 'i64') & (n - 1)
        return base, i, scale, at + (o if s.chance(0.2) else o // size * size)

    def flags(s, area, load, early=True):
        """early: the address is valid as soon as it is known, which is not so for the counter of a loop behind its last round"""
        l = []
        if load and not area.writable and s.chance(0.6): l.append('ro')
        if early and s.chance(0.3): l.append('nt')
        if area.tag and s.chance(0.7): l.append(f'tag {area.tag}')
        return ' '.join(l)

    def area(s, writable=False, size=1):
        """Some memory with at least `size` bytes, or None"""
        l = [a for a in s.areas if (a.writable or not writable) and a.size >= size]
        a = s.r.choice(l) if l else None
        if a: s.touch(a, 'writes' if writable else 'reads')
        return a

    def touch(s, a, how):
        if how == 'writes': a.written = True
        if a.outside: s.effects.add(how)
        if a.outside == 'state': s.effects.add('state')

    def load(s, k):
        fmt = s.r.choice(LOADED.get(k, [k]))
        a = s.area(False, SIZE[fmt])
        if not a: return s.leaf(k)
        base, i, scale, at = s.place(a, SIZE[fmt])
        x = s.f.load(fmt, base, i, scale, at, 'i32' if k == 'i32' else None, s.flags(a, True))
        return s.known(x, k) if k[0] == 'f' else x

    def store(s, d):
        k = s.r.choice([k for k in s.kinds() if k not in ('v4', 'v2')])
        fmt = s.r.choice(STORED.get(k, [k]))
        a = s.area(True, SIZE[fmt])
        if not a: return
        x = s.own(s.value(k, d), k)
        if k[0] == 'f': x = s.known(x, k) if fmt in ('f32', 'f64') else s.f.select(x.eq(x), x, s.f.of(1.5, k))
        base, i, scale, at = s.place(a, SIZE[fmt])
        s.f.store(fmt, x, base, i, scale, at, s.flags(a, False))

    def block(s, d):
        """mcopy, mfill, records of vectors, or an atomic operation"""
        f, r = s.f, s.r
        if s.g.vector and s.chance(0.4): s.records(d); return
        a = s.area(True)
        if not a: return
        if s.chance(0.3) and not a.odd: s.atomic(a); return
        n = min(a.size, r.choice([1, 2, 3, 7, 8, 15, 16, 17, 31, 32, 33, 48, 64, 100, 128])); to = f.op('add', a.base, r.randrange(a.size - n + 1))
        many = n if s.chance(0.6) else f.op('urem', s.own(s.value('i64', 1), 'i64'), n + 1)
        if s.chance(0.3): f.ins(None, 'mfill {}, {}, {}', to, s.value('i64', 1), many); return
        b = a if s.chance(0.5) else s.area()
        s.touch(b, 'reads')
        if b.size >= n: f.ins(None, 'mcopy {}, {}, {}', to, f.op('add', b.base, r.randrange(b.size - n + 1)), many)

    def records(s, d):
        f, r = s.f, s.r; n = r.choice([2, 3, 4]); shape = r.choice(SHAPES); writes = s.chance(0.5)
        values = [s.value('v', d) for _ in range(n)] if writes else []
        a = s.area(writes, 16 * n)
        if not a: return
        at = f.op('add', a.base, r.randrange(a.size - 16 * n + 1))
        if writes: f.ins(None, f'storen.{shape} ' + ', '.join(['{}'] * (n + 1)), at, *values); return
        x = f.ins('v', f'loadn.v.{shape} {{}}, {n}', at)
        if x is None: return
        for v in [x] + [f.ins('v', f'proj.v {{}}, {k}', x) for k in range(1, n)]:
            if s.chance(0.8): s.keep(v, 'v')

    def atomic(s, a):
        f = s.f; size = s.pick(4, 8); ty = 'i32' if size == 4 else 'i64'
        op = s.pick('aload', 'astore', 'aadd', 'aand', 'aor', 'axor', 'aswap', 'acas', 'fence'); s.touch(a, 'reads')
        args = [f.op('add', a.base, s.r.randrange(a.size // size) * size)] + [s.own(s.value(ty, 1), ty) for _ in range({'aload': 0, 'fence': 0, 'acas': 2}.get(op, 1))]
        if op == 'fence': f.ins(None, 'fence')
        elif op == 'astore': f.ins(None, 'astore {}, {}', *args)
        else: s.keep(f.ins(ty, f'{op}.{ty} ' + ', '.join('{}' for _ in args), *args), ty)

    # ---- statements
    def keep(s, x, k):
        """The value goes into an old or a new variable"""
        l = s.variables(k)
        if l and s.chance(0.75): v = s.r.choice(l); s.save(v, k); v.v = x
        else: v = s.add(x, k)
        if v: s.unused.add(v)

    def add(s, x, k):
        if s.f.cur is None: return None
        v = s.f.var(s.own(x, k)); s.pool.append((v, k))
        return v

    def save(s, v, k):
        if v in s.unused and s.chance(0.8): s.sum.v = s.sum.v * 31 + s.digest(v.v, k)
        s.unused.discard(v)

    def inside(s, rounds, body, last=None):
        """Runs `body` with variables of its own; last: what ends the block"""
        before = list(s.pool), list(s.areas), list(s.resources), s.weight
        s.weight *= rounds; mark = object(); s.open.append(mark)
        body(mark)
        if s.f.cur:
            for v, k in s.pool[len(before[0]):]: s.save(v, k)
            for a in s.areas:
                if a.region and a.scope is mark and s.chance(0.5): s.read(a)
            if last: last()
        s.open.pop(); s.pool, s.areas, s.resources, s.weight = before

    def statements(s, n, depth):
        for _ in range(n):
            if s.f.cur is None or s.g.lines(s.f) > s.g.limit: return
            s.statement(depth)

    def statement(s, depth):
        g = s.g; d = s.r.choice([1, 2, 2, 3])
        ways = [(30, 'assign'), (9, 'store'), (3, 'block'), (5, 'permute'), (5 if 'prints' in s.allowed else 0, 'print')]
        if g.checks: ways += [(5, 'check')]
        if g.checks and g.vector: ways += [(1.5, 'sticky')]
        if g.funs: ways += [(18 if g.o.calls else 6, 'call')]
        if s.regions: ways += [(40, 'region')]
        inner = [(8, 'rounds')] * bool(s.regions) + [(8, 'branch'), (4, 'when'), (4, 'cases'), (22 if g.o.loops else 8, 'loop'), (6 if g.o.loops else 2, 'array'), (1.5, 'tangle'), (0.7, 'leave')]
        way = pick_weighted(s.r, ways + inner * (depth > 0))
        if way == 'assign': k = s.r.choice(s.kinds()); s.keep(s.value(k, d), k)
        elif way == 'permute': s.permute()
        elif way == 'print': s.show(s.r.choice(s.kinds()), d)
        else: getattr(s, way)(depth if way in [name for _, name in inner] else d)

    def permute(s):
        """Several variables change places at once"""
        k = s.r.choice(s.kinds()); l = s.variables(k)
        l = s.r.sample(l, min(len(l), s.r.choice([2, 2, 3, 4, 8])))
        for v, x in zip(l, [v.v for v in l[1:] + l[:1]]): v.v = x

    def show(s, k, d):
        x = s.own(s.value(k, d), k); s.effects.add('prints')
        s.f.show(s.known(x, k) if k in ('f32', 'f64', 'v4', 'v2') else x)

    def check(s, d):
        f = s.f; s.effects.add('traps')
        risky = s.chance(s.g.risk); way = s.r.randrange(4)
        if way == 0:
            n = s.r.choice([1, 5, 16, 100, 65536]); i = s.own(s.value('i64', d), 'i64')
            f.chkidx(i if risky else f.op('urem', i, n), n if s.chance(0.7) else f.op('add', f.const('i64', n - 1), 1))
        elif way == 1:
            c = s.condition(d)
            f.chk(c if risky else f.op('or', c, f.const('i32', s.r.choice([1, 2, 256]))))
        else:
            k = s.pick('i64', 'i64', 'i32'); a, b = [s.own(s.value(k, d), k) if risky else s.own(s.small(d), 'i64') for _ in range(2)]
            if not risky and k == 'i32': a, b = f.trunc(a), f.trunc(b)
            op = s.pick('saddt', 'ssubt', 'smult', 'uaddt', 'usubt', 'umult')
            if not risky and op[0] == 'u': a, b = f.op('and', a, 0xffff), f.op('and', b, 0xffff)
            if not risky and op == 'smult' and k == 'i32': a = f.op('sar', a, 2)
            if not risky and op == 'usubt': a = f.op('or', a, 0x10000)
            s.keep(f.checked(op, a, b), k)

    def sticky(s, d):
        """Saturating operations on small lanes that fit, or on any lanes, and the check of the flag"""
        f = s.f; s.effects.add('traps')
        op = s.pick('vsqadd', 'vuqadd', 'vsqsub', 'vuqsub', 'vsqxtn', 'vuqxtn', 'vsqxtun'); narrow = 'xt' in op
        shape = s.pick('16b', '8h', '4s'); w = {'16b': 8, '8h': 16, '4s': 32}[shape]
        a = [s.value('v', d) for _ in range(3)]
        if not s.chance(s.g.risk):
            wide = {'16b': '8h', '8h': '4s', '4s': '2d'}[shape] if narrow else shape
            m = f.vec('vsplat', wide, f.const('i64', (1 << w - 1) - 1 if narrow else (1 << w - 3) - 1))
            a = [f.vec('vand', '16b', x, m) for x in a]
            if op == 'vuqsub': a[0] = f.vec('vor', '16b', a[0], f.vec('vsplat', shape, f.const('i64', 1 << w - 2)))
        f.ins(None, 'qcclr')
        x = f.vec(op, shape, a[0], a[1])
        if s.chance(0.6) and not narrow: x = f.vec('vsqadd' if op in ('vsqsub', 'vuqsub') else op, shape, x, a[2])
        if s.chance(0.4): s.keep(f.ins('i32', 'qcget.i32'), 'i32')
        else: f.ins(None, f'chkqc site {s.g.p.new_site()}')
        s.keep(x, 'v')

    def pointers(s): return [a for a in s.areas if a.size >= 64 and a.writable and not a.odd]

    def callees(s): return [c for c in s.g.funs if s.weight * c.cost < s.g.work and c.effects <= s.allowed and ('ptr' not in c.kinds or s.pointers())]

    def call(s, d):
        l = s.callees()
        if l: s.apply(s.r.choice(l))

    def apply(s, c):
        f = s.f; s.cost += s.weight * c.cost; args = []
        for k in c.kinds:
            if k == 'ptr':
                a = s.r.choice(s.pointers())
                for how in ('reads', 'writes'):
                    if how in c.effects: s.touch(a, how)
                args.append(f.op('add', a.base, s.r.randrange((a.size - 64) // 8 + 1) * 8) if a.size > 64 else a.base)
            else: args.append(s.own(s.value(k, s.r.choice([0, 1])), k))
        if c.fuel is not None: args[c.fuel] = args[c.fuel] & 7
        s.suffer(c)
        through = None
        if c.table is not None: table, at, n = c.table; through = f.load('i64', f.addr(table), s.own(s.value('i64', 1), 'i64') & (n - 1), 8, 8 * at, flags='ro')
        elif s.chance(0.12): through = f.addr(c.f.name)
        r = f.call(c.f, *args, attrs=c.attrs if s.chance(0.3) else '', through=through)
        if len(c.rets) == 1: r = [r]
        for x, k in zip(r or [], c.rets): s.keep(x, k)

    def suffer(s, c):
        """What c does happens in this function"""
        s.effects |= c.effects & ({'prints', 'traps', 'reads', 'writes', 'state'} if 'state' in c.effects else {'prints', 'traps'})

    # ---- regions. Only the block that made a piece or a resource gives it back or hands it over: other paths do not know of that
    def scope(s): return s.open[-1] if s.open else None

    def mine(s, l): return [x for x in l if x.region and x.scope is s.scope()]

    def idle(s): return [g for g in s.regions if all(x.region is not g for x in s.areas + s.resources)]

    def region(s, d):
        f = s.f; s.effects.add('traps'); s.cost += s.weight * 20
        pieces, own, closing = s.mine(s.areas), s.mine(s.resources), [g for g in s.regions if g.closes]
        ways = [(10, 'take'), (2, 'join')] + [(5, 'give'), (6, 'grow')] * bool(pieces) + [(2, 'restart')] * bool(s.idle())
        ways += [(8, 'open')] * bool(closing) + [(6, 'close'), (3, 'look')] * bool(s.resources) + [(4, 'end'), (4, 'move')] * bool(own)
        way = pick_weighted(s.r, ways)
        if way == 'take': s.take(s.r.choice(s.regions))
        elif way == 'join': s.join()
        elif way == 'give': a = s.r.choice(pieces); s.areas.remove(a); f.callx(None, 'rt_region_give', a.region.at, a.base, a.bytes)
        elif way == 'grow': s.grow(s.r.choice(pieces))
        elif way == 'restart':
            g = s.r.choice(s.idle()); free = s.chance(0.5)
            f.callx(None, 'rt_region_free' if free else 'rt_region_reset', g.at, attrs=g.free if free else '')
        elif way == 'open': s.resource(s.r.choice(closing), d)
        elif way == 'close':
            e = s.r.choice(s.resources); x = f.callx('i64' if e.closer.rets else None, 'rt_entry_close', e.at)
            if e.closer.rets: s.keep(x, 'i64')
        elif way == 'look': s.keep(f.load('i64', s.r.choice(s.resources).at, at=0, flags=s.pick('', 'nt')), 'i64')
        elif way == 'end': e = s.r.choice(own); s.resources.remove(e); f.callx(None, 'rt_entry_end', e.at)
        else: e = s.r.choice(own); e.region = s.r.choice(closing); f.callx(None, 'rt_entry_move', e.at, e.region.at)

    def take(s, g):
        """What compiled code does in line: the next bytes of the chunk, or a call"""
        f = s.f; size = s.r.choice([16, 16, 32, 48, 64, 64, 128, 256, 1024, 4096, 5008, 40000]); size = size if s.weight * size < 1 << 21 else 64
        n = size if s.chance(0.7) else (s.own(s.value('i64', 1), 'i64') & 7) * 16 + size; p = f.var(0); s.cost += s.weight * (size // 64)
        cur, end = f.load('i64', g.at, at=0), f.load('i64', g.at, at=8)
        for room in f.branch((cur + n).cmp('ule', end)):
            if room: f.store('i64', cur + n, g.at, at=0); p.v = cur
            else: p.v = f.callx('i64', 'rt_region_more', g.at, n, 16, attrs='keeps')
        f.ins(None, 'mfill {}, {}, {}', p.v, s.r.randrange(256), n)
        s.areas.append(Piece(p.v, size, n, g, s.scope()))

    def grow(s, a):
        """The piece gets more room, or gives some back; the new bytes are filled"""
        f = s.f; size = a.size + s.r.choice([8, 16, 100, 1000, 6000]) if s.chance(0.8) else max(8, a.size // 2)
        s.areas.remove(a); s.cost += s.weight * (size // 64)
        p = f.callx('i64', 'rt_region_grow', a.region.at, a.base, a.bytes, size)
        if size > a.size: f.ins(None, 'mfill {}, {}, {}', p + a.size, s.r.randrange(256), size - a.size)
        s.areas.append(Piece(p, size, size, a.region, a.scope))

    def join(s):
        """All that a region has goes to another one"""
        made = lambda g: [x for x in s.areas + s.resources if x.region is g]
        l = [(p, c) for p in s.regions for c in s.regions if p is not c and not c.borrowed and p.closes >= c.closes and all(x.scope is s.scope() for x in made(c))]
        if not l: return
        parent, child = s.r.choice(l); s.f.callx(None, 'rt_region_join', parent.at, child.at)
        for x in made(child): x.region = parent

    def resource(s, g, d):
        l = [c for c in s.g.closers if c.effects <= s.allowed and s.weight * c.cost < s.g.work]
        if not l: return
        c = s.r.choice(l); s.suffer(c); s.cost += s.weight * c.cost
        s.resources.append(Resource(s.f.callx('i64', 'rt_region_close', g.at, s.f.addr(c.f.name), s.own(s.value('i64', d), 'i64')), c, g, s.scope()))

    def rounds(s, depth):
        """A loop that begins every round with an empty region"""
        l = s.idle(); n = s.r.randrange(1, 9)
        if not l or s.weight * 60 * n > s.g.work: return
        g = s.r.choice(l); s.effects.add('traps')
        for i in s.f.count(0, n):
            def run(m): s.small_values.append((i, m)); s.take(g); s.statements(s.r.randrange(1, 4), depth - 1)
            s.inside(n, run, lambda: s.f.callx(None, 'rt_region_reset', g.at))

    # ---- structure
    def branch(s, depth):
        for _ in s.f.branch(s.condition(2)): s.inside(1, lambda m: s.statements(s.r.randrange(0, 4), depth - 1))

    def when(s, depth):
        for _ in s.f.when(s.condition(2)): s.inside(1, lambda m: s.statements(s.r.randrange(1, 4), depth - 1))

    def cases(s, depth):
        n = s.r.choice([2, 3, 5, 8, 12]); x = s.value('i64', 1)
        if s.chance(0.6): first = s.r.choice([0, 0, -3, 100]); keys = [k + first for k in range(n)]; x = (s.own(x, 'i64') & (3 if n < 4 else 7 if n < 8 else 15)) + first
        else:
            keys = list(dict.fromkeys(s.r.choice([k * k, k * 1000 - 5, s.number('i64')]) for k in range(n)))
            x = s.f.select(s.condition(1), s.f.const('i64', s.r.choice(keys)), s.own(x, 'i64') % 50)
        groups = {}
        for k in dict.fromkeys(keys): groups.setdefault(s.r.randrange(max(2, n * 2 // 3)), []).append(k)
        for _ in s.f.cases(x, list(groups.values()), skip=s.chance(0.3)): s.inside(1, lambda m: s.statements(s.r.randrange(0, 3), depth - 1))

    def loop(s, depth):
        f, r = s.f, s.r
        most = max(1, min(12, s.g.work // max(1, s.weight * 200))); rounds = r.randrange(1, most + 1)
        if s.weight * 60 > s.g.work: return
        body = lambda m: s.statements(r.randrange(1, 5), depth - 1)
        way = r.random()
        if way < 0.55:
            step = r.choice([1, 1, 1, 2, 3, -1, -2]); first = r.choice([0, 0, 1, -5, 100]); last = first + step * rounds
            end = last if s.chance(0.5) else first + (s.own(s.value('i64', 1), 'i64') & (2 ** rounds.bit_length() - 1)) * step
            for i in f.count(first, end, step, bottom=s.chance(0.3)):
                def run(m): s.small_values.append((i, m)); body(m)
                s.inside(rounds * 2, run)
            return
        n = f.var(0)
        for l in f.loop():
            def run(m):
                s.statements(r.randrange(0, 2), depth - 1)
                if s.chance(0.5): l.stop(n.v >= rounds)
                n.v += 1
                body(m)
                if f.cur and s.chance(0.4): l.stop(s.condition(1))
                if f.cur and s.chance(0.3):
                    l.stop(n.v > rounds); l.again(s.condition(1))
                    s.statements(1, depth - 1)
            s.inside(rounds + 1, run, lambda: l.last(n.v > rounds))

    def tangle(s, depth):
        """A loop with two entries"""
        if s.weight * 100 > s.g.work: return
        n = s.f.var(0); most = s.r.randrange(1, 6)
        for _, turn in s.f.tangle(s.condition(1)):
            def run(m): n.v += 1; s.statements(s.r.randrange(1, 3), 0)
            s.inside(most + 2, run, lambda: turn(n.v > most))

    def array(s, depth):
        """A loop over an array, the kind that becomes a vector loop: a sum or a new array"""
        f, r = s.f, s.r; a = s.area()
        if not a or s.weight * 300 > s.g.work: return
        fmt = s.pick('i64', 'i32', 'u8', 'i16', *(['f32', 'f64'] if s.g.float else [])); size = SIZE[fmt]; ty = fmt if fmt[0] == 'f' else 'i64'
        most = min(a.size, 256) // size
        if most < 1: return
        n = most if s.chance(0.4) else f.op('urem', s.own(s.value('i64', 1), 'i64'), most + 1)
        inner = s.own(s.value(ty, 1), ty); s.cost += s.weight * most * 8
        if s.chance(0.5):
            t = f.var(s.own(s.value(ty, 0), ty))
            op = s.pick('fadd', 'fmin', 'fmax') if ty[0] == 'f' else s.pick('add', 'add', 'xor', 'smin', 'smax', 'umax', 'and', 'or')
            for i in f.count(0, n):
                x = f.load(fmt, a.base, i, size, flags=s.flags(a, True, False)); x = s.known(x, ty) if ty[0] == 'f' else x
                t.v = f.op(op, t.v, x if s.chance(0.5) else f.op('fmul' if ty[0] == 'f' else 'mul', x, inner))
            s.keep(t.v, ty); return
        b = s.area(True)
        if not b or b.size < most * size: return
        fact = 'independent' if b is a or not (a.outside and b.outside) and a.tag != b.tag and a.tag and b.tag else ''
        for i in f.count(0, n, fact=fact):
            x = f.load(fmt, a.base, i, size, flags=s.flags(a, True, False)); x = s.known(x, ty) if ty[0] == 'f' else x
            y = f.op(s.pick('fadd', 'fmul', 'fsub') if ty[0] == 'f' else s.pick('add', 'mul', 'sub', 'xor', 'smax'), x, inner)
            f.store(fmt, s.known(y, ty) if ty[0] == 'f' else y, b.base, i, size, flags=s.flags(b, False, False))

    def leave(s, depth):
        """An early return, or a way that ends in a trap"""
        f = s.f
        for _ in f.when(s.own(s.value('i64', 1), 'i64').eq(s.number('i64')) if s.chance(0.7) else s.condition(1)):
            if s.g.checks and 'traps' in s.allowed and s.chance(0.2 * s.g.risk ** 0.5): s.effects.add('traps'); f.trap()
            else: s.finish()

    def finish(s, everything=False):
        """Returns; the sum is in one of the results or is printed. everything: with all variables that are still there and the
        bytes of the objects"""
        f = s.f
        if everything:
            for v, k in s.pool: s.sum.v = s.sum.v * 31 + s.digest(v.v, k)
            for a in s.areas: s.read(a)
        l = [s.own(s.value(k, 1), k) for k in s.rets]
        if l: n = s.rets.index('i64') if 'i64' in s.rets else s.r.randrange(len(l)); l[n] = s.disguise(s.sum.v, s.rets[n])
        elif 'prints' in s.allowed: s.effects.add('prints'); f.show(s.sum.v)
        for g in s.regions: f.callx(None, 'rt_region_free', g.at, attrs=g.free)
        f.ret(*l)

    def disguise(s, x, k):
        """The number x as a value of kind k"""
        f = s.f; lane = 'f32' if k in ('f32', 'v4') else 'f64'
        if k == 'i64': return x
        if k == 'v': return f.vec('vsplat', '2d', x)
        x = x ^ f.op('shr', x, 32)
        if k == 'i32': return f.trunc(x)
        x = f.conv('sitof', lane, x & 0xffffff)
        return x if k == lane else f.vec('vsplat', '4s' if k == 'v4' else '2d', x)

    def read(s, a):
        """The bytes of an object that was written go into the sum, for a large one only some of them outside of main"""
        f = s.f; words = a.size // 8
        if not a.written or f.cur is None or a.outside and 'reads' not in s.allowed: return
        if s.weight * words * 6 > s.g.work // 4 or words > 128 and f.name != 'main': words = min(words, 32)
        s.touch(a, 'reads'); s.cost += words * 6; first = s.r.randrange(a.size // 8 - words + 1) * 8
        for i in f.count(0, words): s.sum.v = s.sum.v * 31 + f.load('i64', a.base, i, 8, first)


class Callee:
    """What a caller has to know: kinds of parameters and results, work at most, effects, position of the argument that ends the
    recursion, (table, first place, number of functions) when it is called through a table"""
    def __init__(s, f, kinds, rets, cost, effects, attrs, fuel=None, table=None):
        s.f, s.kinds, s.rets, s.cost, s.effects, s.attrs, s.fuel, s.table = f, kinds, rets, cost, effects, attrs, fuel, table


def pick_weighted(r, ways):
    x = r.random() * sum(w for w, _ in ways)
    for w, name in ways:
        x -= w
        if x < 0: return name
    return ways[0][1]


class Generator:
    def __init__(s, seed, o):
        s.r, s.o, s.p = random.Random(seed), o, Program(f'made by tools/rirgen.py {seed} {o.text}'.rstrip())
        s.float, s.vector, s.checks = not o.no_float, not o.no_vector, not o.no_trap
        s.kinds = ['i64'] * 5 + ['i32'] * 3 + (['f64'] * 3 + ['f32'] * 2) * s.float + ['v'] * 3 * s.vector + ['v4', 'v2'] * (s.float and s.vector)
        s.funs, s.closers, s.work, s.risk, s.limit = [], [], 60000, 0.08, 1200

    def lines(s, f): return sum(len(b.lines) for b in f.blocks)

    def signature(s):
        r = s.r
        n = r.choice([0, 1, 2, 2, 3, 3, 4, 5, 7, 9, 12] + [18, 24] * s.o.calls)
        kinds = [r.choice(s.kinds + ['ptr'] * 2) for _ in range(n)]
        rets = [r.choice(s.kinds) for _ in range(r.choice([0, 1, 1, 1, 1, 2, 2, 3, 4] + ([12] if r.random() < 0.3 else [])))]
        ints = sum(k in ('i64', 'i32') for k in rets)
        return kinds, rets if ints <= 8 and len(rets) - ints <= 8 else rets[:8]

    def function(s, name, kinds, rets, statements, fuel=None, allowed=('reads', 'writes', 'state', 'prints', 'traps')):
        r = s.r
        f = s.p.fun(name, [TYPE.get(k, k) for k in kinds], [TYPE.get(k, k) for k in rets])
        b = Body(s, f, kinds, rets, allowed)
        if name == 'main': b.areas.append(s.memory(b, 1, 64))
        for k in range(r.choice([0, 0, 1, 1, 2, 3])): b.areas.append(s.memory(b, len(b.areas) + 1))
        if r.random() < 0.6: b.areas.append(Area(f.addr('table'), 256, 100, writable=False))
        if r.random() < 0.3 and 'writes' in allowed: b.areas.append(Area(f.addr('state'), 512, 101 if 'ptr' not in kinds else 0, outside='state'))
        if s.o.regions: b.regions = [s.region(f) for _ in range(r.choice([0, 1, 2, 2, 3]))]
        for k in s.kinds:
            if r.random() < 0.4: b.keep(b.value(k, 0), k)
        if fuel is not None: s.recursion(b, name, kinds, rets, fuel)
        if s.o.pressure: s.crowd(b)
        b.statements(statements, s.o.nesting)
        if name == 'main':
            for c in [c for c in s.funs for _ in range(r.choice([1, 2, 3, 4]))]:
                if f.cur and c in b.callees(): b.apply(c)
        b.finish(True)
        f.attrs = s.attributes(b)
        return Callee(f, kinds, rets, b.cost * (8 if fuel is not None else 1), b.effects, ' '.join(a for a in f.attrs.split() if a in ('pure', 'reads', 'total')), fuel)

    def memory(s, b, tag, size=0):
        """A new object on the stack, rarely on the heap, with bytes in it"""
        f = b.f; size = size or s.r.choice([8, 16, 24, 64, 64, 64, 128, 256, 1000, 4096, 40000])
        align = s.r.choice([1, 8, 8, 16, 16, 64]) if size >= 64 else 8
        if s.r.random() < 0.1 and {'writes', 'state'} <= b.allowed:
            b.effects |= {'writes', 'state'}; align = 16
            p = f.callx('i64', 'rt_test_alloc', f.const('i64', size))
        else: p = f.slot(size, align)
        f.ins(None, 'mfill {}, {}, {}', p, s.r.choice([0, 255, 1, 170, 85]), size)
        return Area(p, size, tag, odd=align < 8)

    def region(s, f):
        """The record of a region that is empty or has some memory of the frame"""
        at = f.slot(48, 16); f.ins(None, 'mfill {}, 0, 48', at); borrowed = s.r.random() < 0.3
        if borrowed:
            size = s.r.choice([64, 128, 256, 1024]); first = f.slot(size, 16)
            for k, x in ((0, first), (8, first + size), (40, first)): f.store('i64', x, at, at=k)
        return Region(at, bool(s.closers) and s.r.random() < 0.5, borrowed)

    def crowd(s, b):
        """A loop in which every one of many variables changes and depends on its neighbour"""
        f = b.f; rounds = s.r.randrange(2, 7)
        for k in dict.fromkeys(s.kinds):
            if s.r.random() < 0.6:
                for _ in range(s.r.randrange(8, 36)): b.add(b.value(k, 1), k)
        crowd = {k: b.variables(k) for k in dict.fromkeys(s.kinds)}
        def turn(mark):
            if s.r.random() < 0.3: b.call(1)
            old = {k: [b.own(v.v, k) for v in l] for k, l in crowd.items()}
            for k, l in crowd.items():
                for v, x, y in zip(l, old[k], old[k][1:] + old[k][:1]): v.v = s.mixed(f, k, x, y)
        for i in f.count(0, rounds): b.inside(rounds, turn)
        b.cost += rounds * len(b.pool) * 2

    def mixed(s, f, k, x, y):
        if k == 'v': return f.vec('vadd', '4s', x, y)
        if k in ('v4', 'v2'): return f.vec('vfadd', '4s' if k == 'v4' else '2d', x, y)
        return f.op(s.r.choice(('fadd', 'fsub', 'fmax') if k[0] == 'f' else ('add', 'sub', 'mul')), x, y)

    def attributes(s, b):
        e, l = b.effects, []
        if 'prints' not in e and 'writes' not in e and s.r.random() < 0.7: l.append('reads' if 'reads' in e else 'pure')
        if 'traps' not in e and s.r.random() < 0.7: l.append('total')
        if s.r.random() < 0.6: l.append(s.r.choice(['noinline', 'noinline', 'noinline', 'inline', 'cold', 'export']))
        return ' '.join(l)

    def recursion(s, b, name, kinds, rets, fuel):
        """The function calls itself with a smaller number first, then goes on with what comes back"""
        f = b.f; n = f.p[fuel]
        def deeper(mark):
            args = [x if k == 'ptr' else b.own(b.value(k, 1), k) for x, k in zip(f.p, kinds)]; args[fuel] = n - 1
            r = f.call(f, *args); r = [r] if len(rets) == 1 else r or []
            for x, k in zip(r, rets): b.keep(x, k)
        for _ in f.when(n > 0): b.inside(1, deeper)

    def family(s, k):
        """Small functions with the same parameters, called through a table"""
        r = s.r; kinds, rets = s.signature(); kinds = [k for k in kinds if k != 'ptr'][:6]; n = r.choice([2, 4])
        l = [s.function(f'member{k}_{i}', kinds, rets, 2, allowed=('traps',)) for i in range(n)]
        s.p.data.append(f'data @family{k} align 8 x"{"00" * 8 * n}"' + ''.join(f' ptr {8 * i} @{c.f.name}' for i, c in enumerate(l)))
        s.funs.append(Callee(l[0].f, kinds, rets, max(c.cost for c in l), set().union(*[c.effects for c in l]), '', None, (f'family{k}', 0, n)))

    def program(s):
        r, o = s.r, s.o
        s.p.bytes('table', bytes(r.randrange(256) for _ in range(256)), 16); s.p.bytes('state', bytes(r.randrange(256) for _ in range(512)), 16, 'rw')
        for k in range(r.randrange(1, 4) if o.regions else 0): s.closers.append(s.function(f'shut{k}', ['i64'], r.choice([[], ['i64']]), 2))
        n = r.randrange(1, o.functions + 1) if o.functions else 0
        for k in range(n):
            way = r.random()
            if way < 0.15: s.family(k); continue
            kinds, rets = s.signature()
            fuel = None
            if way < 0.3: kinds = ['i64'] + kinds; fuel = 0
            quiet = ('reads', 'state', 'traps') if r.random() < 0.3 else ('traps',) if r.random() < 0.3 else ('reads', 'writes', 'state', 'prints', 'traps')
            if 'prints' not in quiet: rets = rets or ['i64']
            c = s.function(f'f{k}', kinds, rets, r.randrange(1, o.statements + 1), fuel, quiet)
            if c.cost < s.work: s.funs.append(c)
        main = s.function('main', [], ['i64'], o.statements)
        return s.p.text(s.shuffled if r.random() < 0.2 else None)

    def shuffled(s, blocks): rest = blocks[1:]; s.r.shuffle(rest); return blocks[:1] + rest


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument('seed', type=int); a.add_argument('--count', type=int, default=1); a.add_argument('--dir')
    for x in ('--no-float', '--no-vector', '--no-trap', '--calls', '--loops', '--pressure', '--regions', '--again', '--c'): a.add_argument(x, action='store_true')
    for x in ('--statements', '--nesting', '--functions'): a.add_argument(x, type=int)
    o = a.parse_args()
    given = {k: v for k, v in vars(o).items() if v is not None and v is not False and k not in ('seed', 'count', 'dir', 'c')}
    o.text = ' '.join(f'--{k.replace("_", "-")}' + ('' if v is True else f' {v}') for k, v in given.items())
    for k, usual in (('statements', 8), ('nesting', 3), ('functions', 8 if o.calls else 1 if o.pressure else 3)):
        if getattr(o, k) is None: setattr(o, k, usual)
    sys.setrecursionlimit(10000)
    for seed in range(o.seed, o.seed + o.count):
        text = Generator(seed, o).program()
        if o.c: text = rir2c.translate([text])
        if not o.dir: sys.stdout.write(text); continue
        with open(os.path.join(o.dir, f'{seed}.{"c" if o.c else "rir"}'), 'w') as f: f.write(text)


if __name__ == '__main__': main()
