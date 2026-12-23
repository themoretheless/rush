#!/usr/bin/env python3
"""Development aid: writes the tests of single operations: tests/rir/op_*, imm_*, br_*, sticky_*, mem_*. The expected
output comes from tools/rirmodel.py, never from a tool that is tested.   usage: rircorpus.py DIRECTORY"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rirmodel as M

I = {'i32': [0, 1, -1, 2, 7, -128, 255, 32767, 65536, 0x12345678, -0x21524111, 2**31 - 1, -2**31, -2**31 + 1],
     'i64': [0, 1, -1, 2, 7, -128, 65535, 2**31, -2**31 - 1, 2**32, 0x123456789abcdef0, -0x0123456789abcdef, 2**63 - 1, -2**63, -2**63 + 1]}
PAIRS = {ty: [(l[i], l[j]) for i, j in ((1, 1), (2, 1), (4, 3), (1, 4), (5, 4), (4, 5), (9, 10), (10, 9), (10, 10), (11, 1), (12, 2), (12, 1), (-3, -1), (-2, -3), (9, 0), (0, 0), (-3, -3), (-2, -2), (7, 8), (3, 11))]
         for ty, l in I.items()}
COUNTS = [0, 1, 5, 31, 32, 33, 63, 64, 65, -1]


def f64(x): import struct; return struct.unpack('<Q', struct.pack('<d', x))[0]
def f32(x): return M.convert('f32', 'f64', f64(x))


INF = float('inf')
VALUES = [0.0, -0.0, 1.0, -1.5, 0.1, 2.5, 3.5, -2.5, 1e30, INF, -INF]
F = {'f64': [f64(x) for x in VALUES] + [M.NAN['f64'], 1, 0x000fffffffffffff, 0x0010000000000000, 0x7fefffffffffffff, f64(2.0**53 + 2), f64(4503599627370497.5), f64(-1e308), f64(1 / 3)],
     'f32': [f32(x) for x in VALUES] + [M.NAN['f32'], 1, 0x007fffff, 0x00800000, 0x7f7fffff, f32(2.0**24 + 2), f32(8388609.0), f32(-1e38), f32(1 / 3)]}
FPAIRS = [(2, 4), (4, 19), (0, 1), (1, 0), (1, 1), (3, 5), (8, 3), (9, 2), (9, 10), (9, 9), (9, 0), (11, 2), (2, 11), (11, 11), (12, 12), (13, 12), (14, 7), (15, 15), (18, 18), (16, 2), (2, 0), (0, 0), (14, 13), (19, 5)]
FTRIPLES = [(4, 4, 3), (19, 19, 1), (2, 1, 1), (3, 0, 0), (9, 0, 2), (9, 2, 10), (11, 2, 2), (2, 2, 11), (15, 15, 10), (15, 2, 15), (14, 4, 12), (17, 17, 18), (5, 6, 7), (12, 19, 0)]

VECTORS = [0x0f0e0d0c0b0a09080706050403020100, 0xff80017f7f8000ff8001fffe7fff8000, 0x7fffffff80000000ffffffff00000001, 0x80000000000000007fffffffffffffff,
           0xdeadbeef0123456789abcdeff00dcafe, 0xffffffffffffffffffffffffffffffff, 0x0102030405060708f1f2f3f4f5f6f7f8, 0]
VPAIRS = [(0, 1), (1, 0), (2, 3), (3, 3), (4, 1), (1, 4), (5, 0), (5, 5), (6, 4), (2, 5), (7, 3), (4, 4)]


def pack32(*l): return sum(f32(x) << 32 * i for i, x in enumerate(l))
def pack64(*l): return sum(f64(x) << 64 * i for i, x in enumerate(l))


FVECTORS = {'4s': [pack32(1.5, -2.25, 0.1, 1e30), pack32(0.0, -0.0, INF, -3.5), pack32(2.5, -0.5, 1e-40, 1e38), pack32(-0.0, 0.0, 7.0, 2.5), sum(x << 32 * i for i, x in enumerate([M.NAN['f32'], f32(4.0), f32(-1.0), 0x7f7fffff]))],
            '2d': [pack64(1.5, -2.25), pack64(0.0, INF), pack64(-0.0, 1e308), pack64(0.1, -3.5), M.NAN['f64'] | f64(9.0) << 64, pack64(4503599627370497.5, -2.5)]}


class Test:
    """One file: functions, the body of main, expected lines"""
    def __init__(s, about): s.about, s.data, s.funs, s.main, s.out, s.notes, s.n, s.trap = about, [], [], [], [], {}, 0, None

    def new(s): s.n += 1; return f'%{s.n}'
    def line(s, text): s.main.append('  ' + text)

    def fun(s, name, params, ret, body):
        """A function that stays a call; %0, %1.. are the parameters, the body defines %r"""
        head = ''.join(f'  %{i} = param.{t} {i}\n' for i, t in enumerate(params))
        s.funs.append(f'func @{name}({", ".join(params)}) -> ({ret}) noinline {{\nb0:\n{head}{body}\n  ret %9\n}}')

    def show(s, ty, value, want):
        """Prints a value; `want` is what the model says: an integer, bits, or 128 bits"""
        s.main += s.printing(ty, value)
        s.expect(ty, want)

    def expect(s, ty, want):
        if ty in ('i32', 'i64'): s.out.append(str(want))
        elif ty == 'v': s.out += [str(M.signed(want >> 64 * lane, 64)) for lane in (0, 1)]
        else:
            want = M.convert('f64', ty, want) if ty == 'f32' else want
            s.out.append(f'{M.NAN["f64"] if M.unpack("f64", want)[0] == "nan" else want:016x}')

    def printing(s, ty, value):
        """The lines that print a value"""
        out = []
        if ty == 'i32': n = s.new(); out.append(f'  {n} = sext.i64 {value}'); value = n
        if ty in ('i32', 'i64'): return out + [f'  callx @rt_test_print({value})']
        if ty == 'v':
            for lane in (0, 1): n = s.new(); out += [f'  {n} = vext.i64.2d {value}, {lane}', f'  callx @rt_test_print({n})']
            return out
        # NaN has no fixed bits, so it is printed as one pattern
        if ty == 'f32': n = s.new(); out.append(f'  {n} = fext.f64 {value}'); value = n
        number = 'func @number(f64) -> (f64) {\nb0:\n  %0 = param.f64 0\n  %1 = fcmp.eq.f64 %0, %0\n  %2 = const.f64 0x7ff8000000000000\n  %3 = select.f64 %1, %0, %2\n  ret %3\n}'
        if number not in s.funs: s.funs.append(number)
        n = s.new(); return out + [f'  {n} = call.f64 @number({value})', f'  callx @rt_test_print_f64({n})']

    def arg(s, ty, x):
        if ty == 'i64': return str(x)
        if ty == 'v':
            name = f'@v{x:032x}'
            line = f'data {name} align 16 x"{x.to_bytes(16, "little").hex()}"'
            if line not in s.data: s.data.append(line)
            a, n = s.new(), s.new(); s.line(f'{a} = addr.i64 {name}'); s.line(f'{n} = load.v {a}[0]'); return n
        n = s.new(); s.line(f'{n} = const.{ty} {x if ty == "i32" else hex(x)}'); return n

    def call(s, name, params, ret, values, want):
        args = ', '.join(s.arg(t, x) for t, x in zip(params, values))
        n = s.new(); s.line(f'{n} = call.{ret} @{name}({args})'); s.show(ret, n, want)

    def text(s):
        head = [f'; {s.about}']
        for i, l in enumerate(s.out): head += ([f'; {s.notes[i]}'] if i in s.notes else []) + [f'; out: {l}']
        head.append(f'; trap: {s.trap}' if s.trap is not None else f'; expect: {len(s.out)}')
        end = [f'  ret {len(s.out)}'] if s.trap is None else ['  ret 0']
        return '\n'.join(head + s.data + s.funs + ['func @main() -> (i64) {', 'b0:'] + s.main + end + ['}']) + '\n'


def integers(files):
    binary = 'add sub mul and or xor sdiv udiv srem urem smulh umulh smin smax umin umax'.split()
    for op in binary + ['shl', 'shr', 'sar', 'ror']:
        t = files[f'op_{op}'] = Test(f'{op} in i32 and i64')
        for ty in ('i32', 'i64'):
            t.fun(f'f_{ty}', [ty, ty], ty, f'  %9 = {op}.{ty} %0, %1')
            pairs = PAIRS[ty] if op in binary else [(x, n) for n in COUNTS for x in (I[ty][10], 1)]
            for a, b in pairs: t.call(f'f_{ty}', [ty, ty], ty, (a, b), M.integer(op, ty, a, b))
    for op in 'neg not clz ctz popcnt bswap rbit abs sext8 sext16 zext8 zext16'.split():
        t = files[f'op_{op}'] = Test(f'{op} in i32 and i64')
        for ty in ('i32', 'i64'):
            t.fun(f'f_{ty}', [ty], ty, f'  %9 = {op}.{ty} %0')
            for a in I[ty]: t.call(f'f_{ty}', [ty], ty, (a,), M.integer(op, ty, a))
    t = files['op_sext_zext_trunc'] = Test('between i32 and i64')
    for op, a, r in (('sext', 'i32', 'i64'), ('zext', 'i32', 'i64'), ('trunc', 'i64', 'i32')):
        t.fun(op, [a], r, f'  %9 = {op}.{r} %0')
        for x in I[a]: t.call(op, [a], r, (x,), M.integer(op, r, x))
    # The second operand is a constant: numbers with and without a short encoding
    numbers = [1, -1, 4095, 4096, -4096, 0xfff000, 0x1001, 255, 0x5555555555555555, 0x00ff00ff00ff00ff, 0x7ffffffffffffff0, 0x123456789abcdef0, -0x7fff0001, 3, 10, 64, -8]
    for op in 'add sub mul and or xor sdiv udiv srem urem smin umax'.split():
        t = files[f'imm_{op}'] = Test(f'{op} with constants of all sorts')
        for ty in ('i32', 'i64'):
            for k, c in enumerate(numbers):
                c = M.signed(c, M.BITS[ty])
                t.fun(f'f{k}_{ty}', [ty], ty, f'  %9 = {op}.{ty} %0, {c}')
                for a in (I[ty][10], -3): t.call(f'f{k}_{ty}', [ty], ty, (a,), M.integer(op, ty, a, c))
    t = files['imm_first'] = Test('the constant is the first operand')
    for op in 'sub shl sdiv srem udiv sar'.split():
        for ty in ('i32', 'i64'):
            t.fun(f'{op}_{ty}', [ty], ty, f'  %9 = {op}.{ty} -1000, %0')
            for a in (7, 0, -1, 33): t.call(f'{op}_{ty}', [ty], ty, (a,), M.integer(op, ty, -1000, a))


def checks(files):
    big = {'i32': 31, 'i64': 63}
    for op in 'saddt ssubt smult uaddt usubt umult'.split():
        for ty in ('i32', 'i64'):
            top, low, all1 = (1 << big[ty]) - 1, -(1 << big[ty]), -1
            good, bad = {
                'saddt': ([(top - 1, 1), (low + 1, -1), (top, low), (5, 6)], [(top, 1), (low, -1)]),
                'ssubt': ([(low + 1, 1), (top - 1, -1), (-1, low), (low, low), (5, 6)], [(low, 1), (0, low)]),
                'smult': ([(top, -1), (low, 1), (1 << big[ty] // 2, -(1 << big[ty] - big[ty] // 2)), (0, low), (-3, 7)], [(low, -1), (1 << big[ty] // 2, 1 << big[ty] - big[ty] // 2)]),
                'uaddt': ([(all1 - 1, 1), (top, top), (low, top), (5, 6)], [(all1, 1), (low, low)]),
                'usubt': ([(low, top), (all1, all1), (6, 5), (all1, 0)], [(0, 1), (top, low)]),
                'umult': ([(top, 2), (all1, 1), (0, all1), (3, 7)], [(low, 2), (all1, all1)])}[op]
            for k, (a, b) in enumerate(bad):
                t = files[f'op_{op}_{ty}_{k + 1}'] = Test(f'{op}.{ty}: results that just fit, then one that does not')
                t.fun('f', [ty, ty], ty, f'  %9 = {op}.{ty} %0, %1, site {k + 3}')
                for x, y in good: t.call('f', [ty, ty], ty, (x, y), M.checked(op, ty, x, y))
                assert M.checked(op, ty, a, b) is None and None not in [M.checked(op, ty, x, y) for x, y in good]
                t.trap = k + 3
                t.line(f'%900 = call.{ty} @f({t.arg(ty, a)}, {t.arg(ty, b)})')


def floats(files):
    for op in 'fadd fsub fmul fdiv fmin fmax'.split():
        t = files[f'op_{op}'] = Test(f'{op} in f32 and f64')
        for ty in ('f32', 'f64'):
            t.fun(f'f_{ty}', [ty, ty], ty, f'  %9 = {op}.{ty} %0, %1')
            for i, j in FPAIRS: a, b = F[ty][i], F[ty][j]; t.call(f'f_{ty}', [ty, ty], ty, (a, b), M.floating(op, ty, a, b))
    for op in 'fneg fabs fsqrt ffloor fceil ftrunc fround'.split():
        t = files[f'op_{op}'] = Test(f'{op} in f32 and f64')
        for ty in ('f32', 'f64'):
            t.fun(f'f_{ty}', [ty], ty, f'  %9 = {op}.{ty} %0')
            for a in F[ty]: t.call(f'f_{ty}', [ty], ty, (a,), M.floating(op, ty, a))
    for op in 'fma fms fnma'.split():
        t = files[f'op_{op}'] = Test(f'{op} in f32 and f64, one rounding')
        for ty in ('f32', 'f64'):
            t.fun(f'f_{ty}', [ty] * 3, ty, f'  %9 = {op}.{ty} %0, %1, %2')
            for l in FTRIPLES: a = [F[ty][i] for i in l]; t.call(f'f_{ty}', [ty] * 3, ty, a, M.floating(op, ty, *a))
    for op in ('sitof', 'uitof'):
        t = files[f'op_{op}'] = Test(f'{op}: rounded once to the nearest, ties to even')
        for to in ('f32', 'f64'):
            for ty in ('i32', 'i64'):
                t.fun(f'f_{to}_{ty}', [ty], to, f'  %9 = {op}.{to}.{ty} %0')
                # The last ones lie between two numbers of f32 or f64, or would be rounded twice on the way through f64
                more = [2**24 + 1, 2**24 + 3, 2**31 - 65] if ty == 'i32' else [2**53 + 1, 2**53 + 3, 2**63 - 513, 0x4000004000000001, 0x7fffffbfffffffff]
                for a in I[ty] + more: t.call(f'f_{to}_{ty}', [ty], to, (a,), M.from_integer(op, to, M.BITS[ty], a))
    for op in ('ftosi', 'ftoui'):
        t = files[f'op_{op}'] = Test(f'{op}: towards zero, saturating, NaN gives 0')
        for ty in ('f32', 'f64'):
            for to in ('i32', 'i64'):
                t.fun(f'f_{to}_{ty}', [ty], to, f'  %9 = {op}.{to}.{ty} %0')
                edges = [2.0**31, 2.0**32, 2.0**63, 2.0**64, -2.0**31, -2.0**63, -0.99, 2147483520.0, 4294967040.0, 1e19, 12345.75, -12345.75]
                if ty == 'f64': edges += [2147483647.5, 4294967295.5, -2147483648.5, -2147483649.0, 2.0**63 - 1024]
                for a in F[ty] + [f32(x) if ty == 'f32' else f64(x) for x in edges]: t.call(f'f_{to}_{ty}', [ty], to, (a,), M.to_integer(op, M.BITS[to], ty, a))
    t = files['op_fext_fcut'] = Test('between f32 and f64')
    t.fun('ext', ['f32'], 'f64', '  %9 = fext.f64 %0'); t.fun('cut', ['f64'], 'f32', '  %9 = fcut.f32 %0')
    for a in F['f32']: t.call('ext', ['f32'], 'f64', (a,), M.convert('f64', 'f32', a))
    # Halfway cases and the edges of f32: overflow, denormals, zero
    halves = [0x3ff0000010000000, 0x3ff0000030000000, 0x3ff0000010000001, 0x47efffffefffffff, 0x47effffff0000000, 0x36a0000000000000, 0x3690000000000000, 0x3690000000000001, 0x380fffffffffffff, 0xb6a8000000000000]
    for a in F['f64'] + halves: t.call('cut', ['f64'], 'f32', (a,), M.convert('f32', 'f64', a))
    t = files['op_bits'] = Test('the same bits in another type')
    for to, ty in (('i32', 'f32'), ('i64', 'f64'), ('f32', 'i32'), ('f64', 'i64')):
        t.fun(f'f_{to}', [ty], to, f'  %9 = bits.{to}.{ty} %0')
        for a in ([x for x in F[ty] if M.unpack(ty, x)[0] != 'nan'] if ty[0] == 'f' else [0, 1, 0x3fc00000, -0x40000000, 0x7f800000]):
            t.call(f'f_{to}', [ty], to, (a,), M.signed(a, M.BITS[to]) if to[0] == 'i' else a & (1 << M.BITS[ty]) - 1)


def comparisons(files):
    for ty in ('i32', 'i64'):
        t = files[f'op_icmp_{ty}'] = Test(f'all comparisons of {ty}, one bit for each')
        conds = 'eq ne lt le gt ge ult ule ugt uge'.split()
        body = [f'  %{10 + k} = icmp.{c}.{ty} %0, %1' for k, c in enumerate(conds)]
        t.fun('f', [ty, ty], 'i32', '\n'.join(body + bits_of(10, len(conds))))
        for a, b in PAIRS[ty] + [(b, a) for a, b in PAIRS[ty]]: t.call('f', [ty, ty], 'i32', (a, b), sum(M.icmp(c, ty, a, b) << k for k, c in enumerate(conds)))
    for ty in ('f32', 'f64'):
        t = files[f'op_fcmp_{ty}'] = Test(f'all comparisons of {ty}, one bit for each')
        conds = 'eq ne lt le gt ge'.split()
        body = [f'  %{10 + k} = fcmp.{c}.{ty} %0, %1' for k, c in enumerate(conds)]
        t.fun('f', [ty, ty], 'i32', '\n'.join(body + bits_of(10, len(conds))))
        for i, j in FPAIRS + [(j, i) for i, j in FPAIRS]: a, b = F[ty][i], F[ty][j]; t.call('f', [ty, ty], 'i32', (a, b), sum(M.fcmp(c, ty, a, b) << k for k, c in enumerate(conds)))
    # A comparison that is only used by a branch
    for ty, conds, values in (('i32', 'eq ne lt le gt ge ult ule ugt uge', PAIRS['i32']), ('i64', 'eq ne lt le gt ge ult ule ugt uge', PAIRS['i64']),
                              ('f32', 'eq ne lt le gt ge', [(F['f32'][i], F['f32'][j]) for i, j in FPAIRS]), ('f64', 'eq ne lt le gt ge', [(F['f64'][i], F['f64'][j]) for i, j in FPAIRS])):
        t = files[f'br_cmp_{ty}'] = Test(f'comparisons of {ty} that decide a branch, and their opposite')
        for c in conds.split():
            op = 'fcmp' if ty[0] == 'f' else 'icmp'
            for swap in (0, 1):
                t.funs.append(f'func @{c}{swap}({ty}, {ty}) -> (i32) noinline {{\nb0:\n  %0 = param.{ty} 0\n  %1 = param.{ty} 1\n  %2 = {op}.{c}.{ty} %0, %1\n  br %2, {"b2, b1" if swap else "b1, b2"}\nb1:\n  %3 = const.i32 10\n  ret %3\nb2:\n  %4 = const.i32 20\n  ret %4\n}}')
            for k, (a, b) in enumerate(values[:16]):
                yes = (M.fcmp if ty[0] == 'f' else M.icmp)(c, ty, a, b)
                t.call(f'{c}{k & 1}', [ty, ty], 'i32', (a, b), 10 if yes != (k & 1) else 20)
    t = files['op_select'] = Test('select in every type; any condition but 0 is true')
    for ty in ('i32', 'i64', 'f32', 'f64', 'v'):
        t.fun(f'f_{ty}', ['i32', ty, ty], ty, f'  %9 = select.{ty} %0, %1, %2')
        a, b = {'i32': (-5, 6), 'i64': (2**40, -9), 'f32': (F['f32'][3], F['f32'][4]), 'f64': (F['f64'][3], F['f64'][4]), 'v': (VECTORS[0], VECTORS[1])}[ty]
        for c in (1, 0, 2, -1, 256, -2**31): t.call(f'f_{ty}', ['i32', ty, ty], ty, (c, a, b), a if c else b)


def bits_of(first, n):
    """Packs n results of comparisons into %9"""
    out, last = [], f'%{first}'
    for k in range(1, n):
        out += [f'  %{100 + k} = shl.i32 %{first + k}, {k}', f'  %{200 + k if k < n - 1 else 9} = or.i32 {last}, %{100 + k}']; last = f'%{200 + k}'
    return out


def vectors(files):
    shapes = {**{o: '16b 8h 4s 2d' for o in 'vadd vsub vshl vshr vsar vcmeq vcmgt vcmge vcmhi vcmhs vneg vabs vaddv vzip1 vzip2 vuzp1 vuzp2 vaddp vsqadd vsqsub vuqadd vuqsub'.split()},
              **{o: '16b 8h 4s' for o in 'vmul vmla vsmin vsmax vumin vumax vsminv vsmaxv vuminv vumaxv vrev vsxtl vuxtl vxtn vshrn vsqxtn vuqxtn vsqxtun vsmull vumull vsadalp vuadalp'.split()},
              **{o: '16b' for o in 'vand vor vxor vnot vbsl vtbl vcnt vextq'.split()}, 'vsdot': '4s', 'vudot': '4s'}
    one = 'vnot vneg vabs vcnt vaddv vsminv vsmaxv vuminv vumaxv'.split()
    three = 'vmla vbsl vsdot vudot'.split()
    for op, l in shapes.items():
        t = files[f'op_{op}'] = Test(f'{op} in {l}')
        for shape in l.split():
            w = M.LANE[shape]
            numbers = {'vshl': [0, 1, w - 1], 'vshr': [0, 1, w - 1], 'vsar': [0, 1, w - 1], 'vshrn': [1, w // 2, w], 'vextq': [0, 1, 8, 15], 'vsxtl': [0, 1], 'vuxtl': [0, 1], 'vsmull': [0, 1], 'vumull': [0, 1],
                       'vrev': [g for g in (16, 32, 64) if g > w]}.get(op)
            count = 3 if op in three else 1 if op in one or numbers and op not in ('vextq', 'vsmull', 'vumull') else 2
            ret = 'v' if op not in ('vaddv', 'vsminv', 'vsmaxv', 'vuminv', 'vumaxv') else 'i64' if shape == '2d' else 'i32'
            for x in numbers or [None]:
                name = f'f_{shape}' + (f'_{x}' if numbers else '')
                t.fun(name, ['v'] * count, ret, f'  %9 = {op}.{ret}.{shape} ' + ', '.join(f'%{i}' for i in range(count)) + (f', {x}' if numbers else ''))
                for k, (i, j) in enumerate(VPAIRS[:4 if numbers else 8] if count > 1 else [(i, 0) for i in range(5 if numbers else 8)]):
                    a = [VECTORS[i], VECTORS[j], VECTORS[(i + j + k) % 8]][:count]
                    t.call(name, ['v'] * count, ret, a, M.vector(op, shape, *a, *([x] if numbers else [])))
            if op in ('vxtn', 'vsqxtn', 'vuqxtn', 'vsqxtun'):
                t.fun(f'h_{shape}', ['v'], 'v', f'  %9 = {op}.v.{shape} %0, none')
                for i in range(6): t.call(f'h_{shape}', ['v'], 'v', (VECTORS[i],), M.vector(op, shape, VECTORS[i], None))
    t = files['op_vsplat'] = Test('the same scalar in every lane')
    u = files['op_vext'] = Test('single lanes')
    v = files['op_vins'] = Test('a scalar becomes one lane')
    for shape, types in (('16b', 'i32 i64'), ('8h', 'i32 i64'), ('4s', 'i32 i64 f32'), ('2d', 'i64 f64')):
        n = 128 // M.LANE[shape]
        for ty in types.split():
            values = F[ty][2:5] if ty[0] == 'f' else [I[ty][k] for k in (1, 2, 10)]
            t.fun(f'f_{ty}_{shape}', [ty], 'v', f'  %9 = vsplat.v.{shape} %0')
            for x in values: t.call(f'f_{ty}_{shape}', [ty], 'v', (x,), M.vector('vsplat', shape, x))
            for lane in sorted({0, 1, n // 2, n - 1}):
                u.fun(f'f_{ty}_{shape}_{lane}', ['v'], ty, f'  %9 = vext.{ty}.{shape} %0, {lane}')
                v.fun(f'f_{ty}_{shape}_{lane}', ['v', ty], 'v', f'  %9 = vins.v.{shape} %0, %1, {lane}')
                for x in ((FVECTORS[shape][:2] if ty[0] == 'f' else VECTORS[1:3])):
                    r = M.vector('vext', shape, x, lane)
                    u.call(f'f_{ty}_{shape}_{lane}', ['v'], ty, (x,), r if ty[0] == 'f' else M.signed(r, M.BITS[ty]))
                x = values[lane % len(values)]
                v.call(f'f_{ty}_{shape}_{lane}', ['v', ty], 'v', (VECTORS[4], x), M.vector('vins', shape, VECTORS[4], x, lane))


def float_vectors(files):
    one = 'vfneg vfabs vfsqrt vffloor vfceil vftrunc vfround'.split()
    across = 'vfaddv vfminv vfmaxv'.split()
    convert = 'vsitof vuitof vftosi vftoui'.split()
    compare = 'vfcmeq vfcmgt vfcmge'.split()
    three = 'vfma vfnma'.split()
    for op in 'vfadd vfsub vfmul vfdiv vfmin vfmax'.split() + three + one + across + convert + compare:
        t = files[f'op_{op}'] = Test(f'{op} in 4s and 2d')
        for shape in ('4s', '2d'):
            fty = 'f32' if shape == '4s' else 'f64'
            count = 3 if op in three else 1 if op in one + across + convert else 2
            ret = fty if op in across else 'v'
            body = f'  %8 = {op}.{ret}.{shape} ' + ', '.join(f'%{i}' for i in range(count))
            # A vector is shown as bits, so NaN gets one pattern first
            if ret == 'v' and op not in compare + ['vftosi', 'vftoui']:
                body += f'\n  %10 = vfcmeq.v.{shape} %8, %8\n  %11 = const.{fty} {hex(M.NAN[fty])}\n  %12 = vsplat.v.{shape} %11\n  %9 = vbsl.v.16b %10, %8, %12'
            else: body = body.replace('%8', '%9')
            t.fun(f'f_{shape}', ['v'] * count, ret, body)
            source = VECTORS if op in ('vsitof', 'vuitof') else FVECTORS[shape]
            for i in range(len(source)):
                a = [source[i], source[(i * 2 + 1) % len(source)], source[(i + 3) % len(source)]][:count]
                r = M.vector(op, shape, *a)
                if ret == 'v' and op not in compare + ['vftosi', 'vftoui']: r = M.join([M.NAN[fty] if M.unpack(fty, x)[0] == 'nan' else x for x in M.lanes(r, M.LANE[shape], False)], M.LANE[shape])
                t.call(f'f_{shape}', ['v'] * count, ret, a, r)
    t = files['op_vfext_vfcut'] = Test('between lanes of f32 and f64')
    for x in (0, 1):
        t.fun(f'ext{x}', ['v'], 'v', f'  %9 = vfext.v.4s %0, {x}')
        for a in FVECTORS['4s'][:4]: t.call(f'ext{x}', ['v'], 'v', (a,), M.vector('vfext', '4s', a, x))
    t.fun('cut', ['v', 'v'], 'v', '  %9 = vfcut.v.4s %0, %1'); t.fun('half', ['v'], 'v', '  %9 = vfcut.v.4s %0, none')
    d = [x for x in FVECTORS['2d'] if M.NAN['f64'] != x & (1 << 64) - 1]
    for k, a in enumerate(d):
        b = d[(k + 1) % len(d)]
        t.call('cut', ['v', 'v'], 'v', (a, b), M.vector('vfcut', '4s', a, b)); t.call('half', ['v'], 'v', (a,), M.vector('vfcut', '4s', a, None))


def sticky(files):
    """Saturation is noticed by chkqc and only by it"""
    for op in 'vsqadd vsqsub vuqadd vuqsub vsqxtn vuqxtn vsqxtun'.split():
        shape = '8h'
        good = [(VECTORS[0], VECTORS[0])]; bad = [(a, b) for a in VECTORS for b in VECTORS]
        for want in (0, 1):
            for a, b in good if not want else bad:
                full = []; r = M.vector(op, shape, a, b, full=full)
                if bool(full) == bool(want): break
            else: continue
            t = files[f'sticky_{op}' + ('_trap' if want else '')] = Test(f'{op}, then chkqc: ' + ('it traps' if want else 'nothing was cut'))
            t.fun('f', ['v', 'v'], 'v', f'  qcclr\n  %9 = {op}.v.{shape} %0, %1\n  chkqc site 5')
            if want: t.line(f'%900 = call.v @f({t.arg("v", a)}, {t.arg("v", b)})'); t.trap = 5
            else: t.call('f', ['v', 'v'], 'v', (a, b), r)
    t = files['sticky_get'] = Test('the flag as a value: 0 behind qcclr, 1 once something was cut, reading it changes nothing')
    t.fun('f', ['v', 'v'], 'i32', '  qcclr\n  %2 = qcget.i32\n  %3 = vsqadd.v.2d %0, %1\n  %4 = qcget.i32\n  %5 = vsqadd.v.2d %0, %0\n  %6 = qcget.i32\n'
          '  qcclr\n  %7 = qcget.i32\n  %10 = shl.i32 %4, 1\n  %11 = shl.i32 %6, 2\n  %12 = shl.i32 %7, 3\n  %13 = or.i32 %2, %10\n  %14 = or.i32 %11, %12\n  %9 = or.i32 %13, %14')
    top, one, least = (1 << 63) - 1, 1, 1 << 63
    two = lambda x, y: x | y << 64
    for a, b, want in ((two(5, 7), two(one, one), 0), (two(top, 0), two(one, 0), 6), (two(0, top), two(0, 0), 4), (two(1, least), two(1, 0), 4), (two(top, top), two(0, 0), 4)):
        t.call('f', ['v', 'v'], 'i32', (a, b), want)


SIZE = {'u8': 1, 'i8': 1, 'u16': 2, 'i16': 2, 'u32': 4, 'i32': 4, 'i64': 8, 'f16': 2, 'bf16': 2, 'f32': 4, 'f64': 8, 'v': 16}
PATTERN = bytes((i * 73 + 129) & 255 for i in range(64))


def loaded(f, raw):
    """(type of the value, value) that a load gives for these bytes"""
    x = int.from_bytes(raw[:SIZE[f]], 'little')
    if f in ('f16', 'bf16'): return 'f32', M.convert('f32', f, x)
    if f in ('f32', 'f64', 'v'): return f, x
    return 'i64', M.signed(x, 8 * SIZE[f]) if f[0] == 'i' else x


def records(files):
    """Records of 2 to 4 lanes in a row: read into one vector for each lane, written back in another order; memory behind them stays"""
    for n in (2, 3, 4):
        t = files[f'mem_loadn_{n}'] = Test(f'records of {n} numbers of every width, read and written')
        t.data.append(f'data @from align 16 x"{PATTERN.hex()}"'); t.data.append('data @to align 16 rw zero 80')
        for shape, w in M.LANE.items():
            size = w // 8; lanes = 16 // size
            t.funs.append(f'func @f_{shape}(i64, i64) -> () noinline {{\nb0:\n  %0 = param.i64 0\n  %1 = param.i64 1\n  %2 = loadn.v.{shape} %0, {n}\n' + ''.join(f'  %{2 + k} = proj.v %2, {k}\n' for k in range(1, n))
                  + f'  %20 = vadd.v.{shape} %2, %{1 + n}\n  storen.{shape} %1, ' + ', '.join(['%20'] + [f'%{2 + (k + 1) % n}' for k in range(1, n)]) + '\n  ret\n}')
            rows = [[int.from_bytes(PATTERN[(i * n + k) * size:][:size], 'little') for k in range(n)] for i in range(lanes)]
            out = b''.join(int(x).to_bytes(size, 'little') for q in rows for x in [(q[0] + q[n - 1]) % (1 << w)] + [q[(k + 1) % n] for k in range(1, n)])
            p, q = t.new(), t.new(); t.line(f'{p} = addr.i64 @from'); t.line(f'{q} = addr.i64 @to'); t.line(f'call @f_{shape}({p}, {q})')
            for at in range(0, 16 * n, 8): r = t.new(); t.line(f'{r} = load.i64 {q}[{at}]'); t.show('i64', r, M.signed(int.from_bytes(out[at:at + 8], 'little'), 64))
            r = t.new(); t.line(f'{r} = load.i64 {q}[{16 * n}]'); t.show('i64', r, 0)


def memory(files):
    t = files['mem_load_formats'] = Test('loads of every format, narrow ones into i64 and i32')
    t.data.append(f'data @bytes align 16 x"{PATTERN.hex()}"')
    for f in SIZE:
        ty = loaded(f, PATTERN)[0]
        t.fun(f'f_{f}', ['i64'], ty, f'  %9 = load.{f} %0[0]')
        if SIZE[f] <= 4 and ty == 'i64': t.fun(f'g_{f}', ['i64'], 'i32', f'  %9 = load.{f}.i32 %0[0]')
        for at in (0, SIZE[f], 48 if f == 'v' else 5 * SIZE[f]):
            a, p, n = t.new(), t.new(), t.new()
            t.line(f'{a} = addr.i64 @bytes'); t.line(f'{p} = add.i64 {a}, {at}'); t.line(f'{n} = call.{ty} @f_{f}({p})')
            want = loaded(f, PATTERN[at:])[1]
            t.show(ty, n, want)
            if SIZE[f] <= 4 and ty == 'i64': n = t.new(); t.line(f'{n} = call.i32 @g_{f}({p})'); t.show('i32', n, M.signed(want, 32))
    t = files['mem_store_formats'] = Test('stores of every format from every type; the bytes around stay as they are')
    for f in SIZE:
        for ty in {'f16': ['f32'], 'bf16': ['f32'], 'f32': ['f32'], 'f64': ['f64'], 'v': ['v'], 'i64': ['i64']}.get(f, ['i64', 'i32']):
            t.fun(f'f_{f}_{ty}', [ty, 'i64'], 'i64', f'  store.{f} %0, %1[16]\n  %9 = const.i64 0')
            value = {'f32': f32(-1.1), 'f64': f64(-1.1), 'v': VECTORS[4], 'i64': -0x123456789abcdef, 'i32': 0x7654321f}[ty]
            raw = bytearray(b'\xaa' * 48)
            bits = M.convert(f, 'f32', value) if f in ('f16', 'bf16') else value & (1 << 8 * SIZE[f]) - 1
            raw[16:16 + SIZE[f]] = bits.to_bytes(SIZE[f], 'little')
            x, p, n = t.arg(ty, value), t.new(), t.new()
            t.line(f'{p} = slot.i64 48 align 16'); t.line(f'mfill {p}, 170, 48'); t.line(f'{n} = call.i64 @f_{f}_{ty}({x}, {p})')
            for at in (8, 16, 24, 32): n = t.new(); t.line(f'{n} = load.i64 {p}[{at}]'); t.show('i64', n, M.signed(int.from_bytes(raw[at:at + 8], 'little'), 64))
    # Half precision: ties, the edges of the range, denormals, infinities; NaN is only asked whether it stayed one
    edges = {'f16': [0x33800000, 0x33000000, 0x33000001, 0x33c00000, 0x387fc000, 0x387fe000, 0x38800000, 0x477fe000, 0x477fefff, 0x477ff000, 0x47800000, 0x3f801000, 0x3f803000, 0x3f801001, 0xc49a6333],
             'bf16': [0x00000001, 0x00008000, 0x00008001, 0x00018000, 0x007fffff, 0x3f808000, 0x3f818000, 0x3f808001, 0x7f7fffff, 0x7f7f7fff, 0x7f7f8000, 0xc0490fdb]}
    for f in ('f16', 'bf16'):
        t = files[f'mem_{f}'] = Test(f'{f}: a store rounds to the nearest, ties to even; a load is exact')
        t.fun('put', ['f32', 'i64'], 'i64', f'  store.{f} %0, %1[0]\n  %9 = load.u16 %1[0]'); t.fun('get', ['i64', 'i64'], 'f32', f'  store.u16 %0, %1[0]\n  %9 = load.{f} %1[0]')
        p = t.new(); t.line(f'{p} = slot.i64 2 align 2')
        for x in [v for v in F['f32'] if M.unpack('f32', v)[0] != 'nan'] + edges[f]:
            a, n = t.arg('f32', x), t.new(); t.line(f'{n} = call.i64 @put({a}, {p})'); t.show('i64', n, M.convert(f, 'f32', x))
        for x in (0, 0x8000, 1, 0x3ff, 0x400, 0x3c00, 0x3c01, 0xc248, 0x7bff, 0x7c00, 0xfc00, 0x7e00, 0x7f80, 0x7f7f, 0x0080, 0xffff):
            n = t.new(); t.line(f'{n} = call.f32 @get({x}, {p})'); t.show('f32', n, M.convert('f32', f, x))


def addresses(files):
    """Every form of an address, near and far offsets, negative indexes. A table of i64 holds its own offsets"""
    size = 70000
    for f, scales in (('u8', (1, 2, 8)), ('i16', (1, 2, 4)), ('i32', (1, 4, 8)), ('i64', (1, 8, 16, 64)), ('f32', (1, 4)), ('f64', (1, 8)), ('v', (1, 8, 16))):
        t = files[f'mem_address_{f}'] = Test(f'addresses of {f}: offsets that fit into an instruction and others, indexes with every scale')
        n = SIZE[f]; ty = loaded(f, PATTERN)[0]
        offsets = [0, n, -n, 1, -1, 255, 256, -256, -257, 4095 * n, 4096 * n, 4095, 4097, 32760, 32768, 65520, -4096, 16 * 1024 + 3]
        calls = [(f'  %9 = load.{f} %0[{o}]', f'store.{f} %8, %0[{o}]', 0, o) for o in offsets]
        calls += [(f'  %9 = load.{f} %0[%1*{s}+{o}]', f'store.{f} %8, %0[%1*{s}+{o}]', i * s, o) for s in scales for i, o in ((3, 0), (-3, 0), (5, n), (-5, 40), (7, 40000))]
        t.data.append(f'data @area align 16 rw zero {size + 8192}')
        base = 4096
        t.funs.append('func @byte(i64) -> (i64) noinline {\nb0:\n  %0 = param.i64 0\n  %1 = mul.i64 %0, 37\n  %2 = shr.i64 %0, 8\n  %3 = add.i64 %1, %2\n  %4 = and.i64 %3, 255\n  ret %4\n}')
        t.funs.append(f'func @fill(i64) -> () noinline {{\nb0:\n  %0 = param.i64 0\n  jmp b1\nb1:\n  %1 = phi.i64 [b0 0] [b1 %3]\n  %2 = call.i64 @byte(%1)\n  store.u8 %2, %0[%1*1]\n  %3 = add.i64 %1, 1\n  %4 = icmp.lt.i64 %3, {size + 8192}\n  br %4, b1, b2\nb2:\n  ret\n}}')
        content = bytes((i * 37 + (i >> 8)) & 255 for i in range(size + 8192))
        a, p = t.new(), t.new()
        t.line(f'{a} = addr.i64 @area'); t.line(f'call @fill({a})'); t.line(f'{p} = add.i64 {a}, {base}')
        for k, (load, store, i, o) in enumerate(calls):
            at = base + i + o
            scale = int(load.split('*')[1].split('+')[0]) if '*' in load else 1
            t.fun(f'l{k}', ['i64', 'i64'], ty, load)
            r = t.new(); t.line(f'{r} = call.{ty} @l{k}({p}, {i // scale})')
            kind, want = loaded(f, content[at:])
            t.show(kind, r, want)
            # The store writes the same number back one place further, a load of the neighbour shows that nothing else changed
            t.funs.append(f'func @s{k}({ty}, i64, i64) -> () noinline {{\nb0:\n  %8 = param.{ty} 0\n  %0 = param.i64 1\n  %1 = param.i64 2\n  {store}\n  ret\n}}')
            q = t.new(); t.line(f'{q} = add.i64 {p}, {n}'); t.line(f'call @s{k}({r}, {q}, {i // scale})')
            content = content[:at + n] + content[at:at + n] + content[at + 2 * n:]
        c = t.new()
        t.funs.append(f'func @sum(i64) -> (i64) noinline {{\nb0:\n  %0 = param.i64 0\n  jmp b1\nb1:\n  %1 = phi.i64 [b0 0] [b1 %6]\n  %2 = phi.i64 [b0 7] [b1 %5]\n  %3 = load.u8 %0[%1*1]\n  %4 = mul.i64 %2, 31\n  %5 = add.i64 %4, %3\n  %6 = add.i64 %1, 1\n  %7 = icmp.lt.i64 %6, {size + 8192}\n  br %7, b1, b2\nb2:\n  ret %5\n}}')
        h = 7
        for x in content: h = M.signed(h * 31 + x, 64)
        t.line(f'{c} = call.i64 @sum({a})'); t.show('i64', c, h)


def main():
    files = {}
    for part in (integers, checks, floats, comparisons, vectors, float_vectors, sticky, records, memory, addresses): part(files)
    for name, t in files.items():
        with open(os.path.join(sys.argv[1], name + '.rir'), 'w') as o: o.write(t.text())
    print(len(files), 'files')


if __name__ == '__main__': main()
