#!/usr/bin/env python3
"""Development aid: writes tests/rir/combine_*.rir, short chains of operations that optimisers and back ends like to join
into one instruction or to simplify, also where that would be wrong, and tests/rir/div_*.rir, divisions by constants.
The expected output comes from tools/rirmodel.py.   usage: rirpatterns.py DIRECTORY

A chain is a nested tuple (operation, type, operands...). Operands are chains, 'a' 'b' 'c' for the parameters, integers
for constants, floats for floating point constants. The type of a comparison is the type of its operands."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rirmodel as M
from rircorpus import Test, VECTORS, FVECTORS, F, f32, f64

MIN = {'i32': -2**31, 'i64': -2**63}
MAX = {'i32': 2**31 - 1, 'i64': 2**63 - 1}
TRIPLES = {
    'i64': [(0x123456789abcdef0, -0x0fedcba987654321, 77), (MAX['i64'], 1, MIN['i64']), (MIN['i64'], -1, 3), (0, 0, 0), (-9, 5, -1), (2**33 + 7, 2**33 + 7, 2**31), (3, MIN['i64'], 64)],
    'i32': [(0x12345678, -0x0fedcba9, 77), (MAX['i32'], 1, MIN['i32']), (MIN['i32'], -1, 3), (0, 0, 0), (-9, 5, -1), (65543, 65543, 40000), (3, MIN['i32'], 32)]}
BINARY = 'add sub mul and or xor shl shr sar ror sdiv udiv srem urem smulh umulh smin smax umin umax'.split()
UNARY = 'neg not clz ctz popcnt bswap rbit abs sext8 sext16 zext8 zext16 sext zext trunc'.split()
FLOATS = 'fadd fsub fmul fdiv fmin fmax fma fms fnma fneg fabs fsqrt ffloor fceil ftrunc fround'.split()


class Table(Test):
    """Every function is called through its address with all rows of a table, which keeps the files small"""
    def each(s, name, params, ret, rows, wants, note, total=False):
        """Prints the result for every row, or one number made of all of them"""
        size = lambda ty: 16 if ty == 'v' else 8
        raw = b''.join((x & (1 << 8 * size(ty)) - 1).to_bytes(size(ty), 'little') for row in rows for ty, x in zip(params, row)).hex()
        table = next((d.split()[1] for d in s.data if d.endswith(f'x"{raw}"')), None)
        if not table: table = f'@t{len(s.data)}'; s.data.append(f'data {table} align 16 x"{raw}"')
        helper = '@each_' + '_'.join(params) + '_to_' + ret
        if not any(helper + '(' in f for f in s.funs):
            out = [f'func {helper}(i64, i64, i64) -> () noinline {{', 'b0:', '  %0 = param.i64 0', '  %1 = param.i64 1', '  %2 = param.i64 2', '  jmp b1', 'b1:', '  %3 = phi.i64 [b0 0] [b1 %5]', '  %4 = phi.i64 [b0 %1] [b1 %6]', '  %7 = phi.i64 [b0 0] [b1 %8]']
            at = 0
            for k, ty in enumerate(params): out.append(f'  %{20 + k} = load.{ty}{".i32" if ty == "i32" else ""} %4[{at}] ro'); at += size(ty)
            s.n = max(s.n, 100)
            out.append(f'  %9 = callp.{ret}(%0, ' + ', '.join(f'%{20 + k}' for k in range(len(params))) + ')')
            if total: out += ['  %10 = sext.i64 %9' if ret == 'i32' else '  %10 = add.i64 %9, 0', '  %11 = mul.i64 %7, 31', '  %8 = add.i64 %11, %10']
            else: out += s.printing(ret, '%9') + ['  %8 = add.i64 %7, 1']
            out += [f'  %5 = add.i64 %3, 1', f'  %6 = add.i64 %4, {at}', '  %12 = icmp.lt.i64 %5, %2', '  br %12, b1, b2', 'b2:'] + ['  callx @rt_test_print(%8)'] * total + ['  ret', '}']
            s.funs.append('\n'.join(out))
        f, t = s.new(), s.new()
        s.main += [f'  {f} = addr.i64 @{name}', f'  {t} = addr.i64 {table}', f'  call {helper}({f}, {t}, {len(rows)})']
        s.notes[len(s.out)] = f'{name}: {note}'
        if total:
            h = 0
            for x in wants: h = M.signed(h * 31 + x, 64)
            wants = [h]
        for x in wants: s.expect('i64' if total else ret, x)


class Chain:
    """Writes one function for a chain and computes what it gives"""
    def __init__(s, types): s.types, s.lines, s.n = types, [], 9

    def new(s): s.n += 1; return f'%{s.n}'

    def emit(s, e, ty):
        if isinstance(e, str): return f'%{"abc".index(e)}'
        if isinstance(e, float) or isinstance(e, int) and ty[0] == 'f':
            r = s.new(); s.lines.append(f'  {r} = const.{ty} {(f32 if ty == "f32" else f64)(e) if isinstance(e, float) else e:#x}'); return r
        if isinstance(e, int): return str(M.signed(e, M.BITS[ty]))
        op, t, *rest = e
        types, suffix = operand_types(op, t)
        args = [str(x) if k is None else s.emit(x, k) for x, k in zip(rest, types)]
        r = s.new(); s.lines.append(f'  {r} = {op}{suffix} ' + ', '.join(args)); return r


def operand_types(op, t):
    """(types of the operands, None for a plain number; what stands behind the operation in the text)"""
    name = op.split('.')[0]
    if name in ('icmp', 'fcmp'): return [t, t], '.' + t
    if name == 'select': return ['i32', t, t], '.' + t
    if name in ('sext', 'zext'): return ['i32'], '.' + t
    if name == 'trunc': return ['i64'], '.' + t
    if name == 'fext': return ['f32'], '.' + t
    if name == 'fcut': return ['f64'], '.' + t
    if name in ('sitof', 'uitof', 'ftosi', 'ftoui', 'bits'): to, ty = t.split('.'); return [ty], '.' + t
    if name[0] == 'v':
        ty, shape = t.split('.')
        kinds = {'vsplat': [LANE_TYPE[shape]], 'vext': ['v', None], 'vins': ['v', LANE_TYPE[shape], None], 'vextq': ['v', 'v', None]}.get(name)
        return kinds or (['v', None] if name in ('vshl', 'vshr', 'vsar', 'vrev', 'vsxtl', 'vuxtl', 'vshrn', 'vfext') else ['v'] * 3), '.' + t
    return [t] * 3, '.' + t


LANE_TYPE = {'16b': 'i64', '8h': 'i64', '4s': 'i64', '2d': 'i64'}


def result_type(e):
    op, t = e[0].split('.')[0], e[1]
    return 'i32' if op in ('icmp', 'fcmp') else t.split('.')[0]


def value(e, args, ty):
    if isinstance(e, str): return args['abc'.index(e)]
    if isinstance(e, float): return (f32 if ty == 'f32' else f64)(e)
    if isinstance(e, int): return e if ty[0] == 'f' else M.signed(e, M.BITS[ty])
    op, t, *rest = e
    v = [x if k is None else value(x, args, k) for x, k in zip(rest, operand_types(op, t)[0])]
    name, _, cond = op.partition('.')
    if name == 'icmp': return M.icmp(cond, t, *v)
    if name == 'fcmp': return M.fcmp(cond, t, *v)
    if name == 'select': return v[1] if v[0] else v[2]
    if name in BINARY + UNARY: return M.integer(name, t, *v)
    if name in FLOATS: return M.floating(name, t, *v)
    if name == 'fext': return M.convert('f64', 'f32', *v)
    if name == 'fcut': return M.convert('f32', 'f64', *v)
    to, ty = t.split('.')
    if name in ('sitof', 'uitof'): return M.from_integer(name, to, M.BITS[ty], *v)
    if name in ('ftosi', 'ftoui'): return M.to_integer(name, M.BITS[to], ty, *v)
    if name == 'bits': return M.signed(v[0], M.BITS[to]) if to[0] == 'i' else v[0] & (1 << (32 if to == 'f32' else 64)) - 1
    r = M.vector(name, ty, *v)
    return M.signed(r, M.BITS[to]) if name == 'vext' and to[0] == 'i' else r


def write(files, name, about, params, chains, cases):
    """chains = list of chains that all take `params`; cases = list of arguments"""
    t = files['combine_' + name] = Table(about)
    for e in chains:
        used = 1 + max(['abc'.index(x) for x in letters(e)], default=0)
        types = params[:used]
        c = Chain(types); ret = result_type(e)
        last = c.emit(e, ret)
        k = len(t.funs)
        c.lines[-1] = c.lines[-1].replace(f'  {last} =', '  %9 =', 1)
        t.fun(f'f{k}', types, ret, '\n'.join(c.lines))
        rows = list(dict.fromkeys(args[:used] for args in cases))
        t.each(f'f{k}', types, ret, rows, [value(e, args, ret) for args in rows], shown(e))


def shown(e): return f'{e[0]}.{e[1]}(' + ', '.join(shown(x) for x in e[2:]) + ')' if isinstance(e, tuple) else hex(e) if isinstance(e, int) and e > 99 else str(e)
def letters(e): return [e] if isinstance(e, str) else [l for x in e[2:] for l in letters(x)] if isinstance(e, tuple) else []


def integers(files):
    for ty in ('i32', 'i64'):
        w = M.BITS[ty]; T = [ty] * 3; cases = TRIPLES[ty]
        op = lambda o, *x: (o, ty) + x
        shifted = [op(o, 'a', op(s, 'b', n)) for o in ('add', 'sub', 'and', 'or', 'xor') for s, n in (('shl', 3), ('shr', w - 1), ('sar', 7), ('ror', 9))]
        shifted += [op('sub', op('shl', 'a', 2), 'b'), op('add', op('shl', 'a', w - 1), 'b'), op('neg', op('shl', 'a', 5)), op('neg', op('sar', 'a', 5)), op('add', op('shl', 'a', 1), op('shl', 'b', 2)), op('add', op('shl', 'a', 3), 'a')]
        write(files, f'shifted_{ty}', f'{ty}: the second operand is shifted by a constant', T, shifted, cases[:5])
        write(files, f'bits_{ty}', f'{ty}: fields of bits, masks, complements, rotations', T, [
            op('and', op('shr', 'a', 5), 255), op('and', op('sar', 'a', 5), 7), op('shr', op('shl', 'a', 10), 20), op('sar', op('shl', 'a', 10), 20), op('shl', op('and', 'a', 255), 8), op('and', op('shl', 'a', 8), 0xff00),
            op('shl', op('sext8', 'a'), 4), op('or', op('and', 'a', ~0xff00), op('shl', op('and', 'b', 255), 8)), op('or', op('and', 'a', ~255), op('and', 'b', 255)), op('or', op('and', 'a', 0xf0), op('and', 'b', 0x0f)),
            op('or', op('shl', 'a', 10), op('shr', 'b', w - 10)), op('or', op('shl', 'a', 7), op('shr', 'a', w - 7)), op('or', op('shr', 'a', 7), op('shl', 'a', w - 7)), op('or', op('shl', 'a', 7), op('shr', 'a', w - 8)),
            op('or', op('shl', 'a', 'b'), op('shr', 'a', op('sub', w, 'b'))), op('ror', 'a', op('neg', 'b')), op('shl', 'a', op('neg', 'b')), op('shr', 'a', op('sub', w, 'b')), op('shl', 'a', op('and', 'b', w - 1)), op('sar', 'a', op('xor', 'b', w - 1)),
            op('and', 'a', op('not', 'b')), op('or', 'a', op('not', 'b')), op('xor', 'a', op('not', 'b')), op('and', op('not', 'a'), op('not', 'b')), op('and', 'a', op('not', op('shl', 'b', 3))), op('not', op('xor', 'a', 'b')),
            op('and', 'a', op('neg', 'a')), op('and', 'a', op('sub', 'a', 1)), op('xor', 'a', op('sub', 'a', 1)), op('zext8', op('shr', 'a', 24)), op('sext16', op('sar', 'a', 16)), op('shr', op('bswap', 'a'), w - 16), op('and', op('and', 'a', 0xff0), 0x1ff)], cases[:6])
        write(files, f'mul_{ty}', f'{ty}: products inside sums, products that wrap in front of a division', T, [
            op('add', 'c', op('mul', 'a', 'b')), op('sub', 'c', op('mul', 'a', 'b')), op('sub', op('mul', 'a', 'b'), 'c'), op('neg', op('mul', 'a', 'b')), op('mul', op('neg', 'a'), 'b'), op('add', op('mul', 'a', 'b'), op('mul', 'b', 'c')),
            op('add', op('mul', 'a', 12), 'b'), op('mul', op('add', 'a', 1), 'b'), op('sub', op('mul', 'a', 'b'), 'a'), op('mul', op('mul', 'a', 6), 7), op('mul', op('shl', 'a', 3), 5),
            op('sdiv', op('mul', 'a', 8), 8), op('udiv', op('mul', 'a', 4), 4), op('sdiv', op('shl', 'a', 3), 8), op('sdiv', op('mul', 'a', 'b'), 'b'), op('mul', op('sdiv', 'a', 'b'), 'b'), op('mul', op('sdiv', 'a', 8), 8),
            op('sub', 'a', op('mul', op('sdiv', 'a', 'b'), 'b')), op('srem', 'a', 'b'), op('add', op('sdiv', 'a', 'b'), op('srem', 'a', 'b')), op('sdiv', op('sdiv', 'a', 3), 5), op('udiv', op('udiv', 'a', 3), 5), op('srem', op('srem', 'a', 12), 4),
            op('sdiv', op('neg', 'a'), 3), op('sdiv', 'a', op('neg', 'b')), op('srem', 'a', op('neg', 'b'))], cases)
        near = [(MAX[ty], 1, 0), (MIN[ty], 1, 0), (MAX[ty], -1, 0), (MIN[ty], MAX[ty], 0), (0, MIN[ty], 0), (5, 9, 0), (9, 5, 0), (-3, -3, 0), (MAX[ty] - 5, 0, 0), (0, 0, 0)]
        cmp = lambda c, *x: ('icmp.' + c, ty) + x
        write(files, f'compare_{ty}', f'{ty}: comparisons of sums, differences and masks; a sum that wraps must not become another comparison', T, [
            cmp('lt', op('sub', 'a', 'b'), 0), cmp('gt', op('sub', 'a', 'b'), 0), cmp('ge', op('sub', 'a', 'b'), 0), cmp('eq', op('sub', 'a', 'b'), 0), cmp('lt', op('add', 'a', 'b'), 0), cmp('le', op('add', 'a', 'b'), 0), cmp('ugt', op('sub', 'a', 'b'), 0),
            cmp('lt', op('add', 'a', 1), op('add', 'b', 1)), cmp('lt', op('add', 'a', 10), 20), cmp('eq', op('add', 'a', 10), 20), cmp('gt', op('add', 'a', 1), 'a'), cmp('ugt', op('add', 'a', 'b'), 'a'), cmp('ult', op('add', 'a', 'b'), 'b'), cmp('ult', op('sub', 'a', 5), 10), cmp('ule', op('add', 'a', 5), 10),
            cmp('eq', op('neg', 'a'), 'b'), cmp('lt', 'a', op('neg', 'b')), cmp('ult', 'a', op('neg', 'b')), cmp('uge', 'a', op('neg', 'b')), cmp('lt', op('neg', 'a'), op('neg', 'b')), cmp('lt', op('not', 'a'), op('not', 'b')), cmp('lt', op('neg', 'a'), 7),
            cmp('eq', op('and', 'a', 4), 0), cmp('ne', op('and', 'a', 'b'), 0), cmp('ne', op('and', 'a', 0x8000), 0), cmp('eq', op('and', 'a', 12), 12), cmp('lt', op('and', 'a', 'b'), 0), cmp('gt', op('and', 'a', 'b'), 0), cmp('eq', op('mul', 'a', 2), 4), cmp('lt', op('shl', 'a', 1), 10), cmp('eq', op('shr', 'a', 3), 1),
            cmp('lt', 'a', op('shl', 'b', 2)), cmp('ge', 'a', op('sar', 'b', 1)), cmp('le', 'a', MAX[ty]), cmp('gt', 'a', MAX[ty]), cmp('ult', 'a', 1), cmp('uge', 'a', 1), cmp('ult', 'a', 0), cmp('uge', 'a', MIN[ty]), cmp('lt', 'a', MIN[ty] + 1), cmp('gt', 'a', 4096), cmp('le', 'a', 4095), cmp('le', 'a', -4096), cmp('ult', 'a', -4096)],
            near + [(2, 1, 0), (MIN[ty] + 2, 0, 0), (4, 12, 0), (0x8000, 4096, 0)])
        both = lambda o, x, y: (o, 'i32', x, y)
        write(files, f'logic_{ty}', f'{ty}: comparisons joined by and, or, xor, chosen by select', T, [
            both('and', cmp('gt', 'a', 0), cmp('lt', 'a', 'b')), both('or', cmp('lt', 'a', 0), cmp('ge', 'a', 'b')), both('and', cmp('eq', 'a', 'b'), cmp('ne', 'b', 'c')), both('or', cmp('eq', 'a', 1), cmp('eq', 'a', 3)), both('and', both('and', cmp('ge', 'a', 'b'), cmp('ugt', 'a', 'c')), cmp('ne', 'a', 7)),
            both('or', both('or', cmp('lt', 'a', 'b'), cmp('lt', 'b', 'c')), cmp('eq', 'c', 0)), both('and', both('or', cmp('lt', 'a', 'b'), cmp('lt', 'b', 'c')), cmp('ne', 'c', 0)), both('xor', cmp('lt', 'a', 'b'), cmp('lt', 'b', 'c')), both('xor', cmp('lt', 'a', 'b'), 1), both('add', cmp('lt', 'a', 'b'), cmp('le', 'a', 'b')),
            ('select', 'i32', cmp('lt', 'a', 'b'), cmp('lt', 'b', 'c'), 0), ('select', 'i32', cmp('lt', 'a', 'b'), 1, cmp('eq', 'b', 'c')), both('and', cmp('uge', 'a', 5), cmp('ule', 'a', 90)), both('and', cmp('ge', 'a', -5), cmp('le', 'a', 9))], cases)
        choose = lambda c, x, y: ('select', ty, c, x, y)
        less = cmp('lt', 'a', 'b')
        write(files, f'select_{ty}', f'{ty}: a choice between a value and a small change of another one', T, [
            choose(less, op('add', 'a', 1), 'b'), choose(less, 'a', op('add', 'b', 1)), choose(less, op('neg', 'a'), 'b'), choose(less, 'c', op('neg', 'b')), choose(less, op('not', 'a'), 'b'), choose(less, op('sub', 'c', 1), 'c'), choose(less, op('add', 'c', 1), 'c'), choose(less, 1, 0), choose(less, 0, 1), choose(less, -1, 0),
            choose(less, 'a', 0), choose(less, 0, 'b'), choose(less, 5, 6), choose(less, 1000, 1), choose(less, 'a', 'b'), choose(less, 'b', 'a'), choose(cmp('gt', 'a', 'b'), 'a', 'b'), choose(cmp('ult', 'a', 'b'), 'a', 'b'), choose(cmp('lt', 'a', 0), op('neg', 'a'), 'a'), choose(cmp('eq', 'a', 0), 1, 'a'), choose(cmp('ne', 'a', 0), 'a', 5),
            choose(cmp('eq', 'a', 'b'), 'a', 'b'), choose(cmp('eq', 'a', 0), 0, op('sdiv', 'b', 'a')), choose(('icmp.ne', 'i32', cmp('lt', 'a', 'b'), 0), 'a', 'c'), choose(('icmp.eq', 'i32', cmp('lt', 'a', 'b'), 0), 'a', 'c'), choose(op('and', 'a', 1) if ty == 'i32' else ('trunc', 'i32', op('and', 'a', 1)), 'b', 'c')], cases)
        write(files, f'again_{ty}', f'{ty}: two operations with constants one behind the other', T, [
            op('add', op('add', 'a', 5), -5), op('add', op('add', 'a', MAX[ty]), MAX[ty]), op('sub', op('add', 'a', 100), 4200), op('sub', 5000, op('sub', 'a', 7)), op('sub', op('sub', 1, 'a'), 'b'), op('shl', op('shl', 'a', 20), w - 14), op('shl', op('shl', 'a', 3), 4), op('sar', op('sar', 'a', w - 24), 40 % w), op('shr', op('shr', 'a', w - 20), w - 20),
            op('shl', op('shr', 'a', 4), 4), op('shr', op('shl', 'a', 4), 4), op('sar', op('shl', 'a', w - 8), w - 8), op('and', op('and', 'a', 0xff00), 0x0ff0), op('or', op('or', 'a', 0xf0), 15), op('xor', op('xor', 'a', 255), 255), op('and', op('or', 'a', 0xff), 0xf0), op('or', op('and', 'a', 0xf0), 0xf0), op('not', op('not', 'a')), op('neg', op('neg', 'a')), op('not', op('neg', 'a')), op('neg', op('not', 'a')),
            op('add', op('not', 'a'), 1), op('sub', -1, 'a'), op('sub', 0, op('sub', 'a', 'b')), op('add', op('sub', 'a', 'b'), 'b'), op('sub', op('add', 'a', 'b'), 'a'), op('smin', op('smin', 'a', 10), 20), op('smax', op('smin', 'a', 100), -100), op('umin', op('umax', 'a', 3), 9), op('abs', op('neg', 'a')), op('abs', op('abs', 'a')), op('bswap', op('bswap', 'a')), op('rbit', op('rbit', 'a'))], cases[:6])


def widths(files):
    P = ['i64', 'i32', 'i32']
    cases = [(0x123456789abcdef0, -5, 7), (-1, -2**31, 2**31 - 1), (2**32, 2**31 - 1, -1), (0, 0, 0), (-0x100000001, 65535, -65536), (2**63 - 1, 1, 200)]
    sx = lambda x: ('sext', 'i64', x)
    zx = lambda x: ('zext', 'i64', x)
    tr = lambda x: ('trunc', 'i32', x)
    q = lambda o, *x: (o, 'i64') + x
    d = lambda o, *x: (o, 'i32') + x
    write(files, 'widen', 'i32 operands that are widened first', P, [
        q('add', 'a', sx('b')), q('add', 'a', zx('b')), q('sub', 'a', sx('b')), q('add', 'a', q('shl', sx('b'), 3)), q('add', 'a', q('shl', zx('b'), 2)), q('add', 'a', q('shl', sx('b'), 5)), q('mul', sx('b'), sx('c')), q('mul', zx('b'), zx('c')), q('mul', sx('b'), zx('c')), q('add', 'a', q('mul', sx('b'), sx('c'))), q('sub', 'a', q('mul', zx('b'), zx('c'))),
        q('mul', sx('b'), 1000), q('mul', zx('b'), 3), q('add', 'a', q('and', 'a', 255)), q('add', 'a', q('and', 'a', 65535)), q('add', 'a', q('and', 'a', 0xffffffff)), q('add', 'a', q('sext8', 'a')), q('add', 'a', q('shl', q('sext16', 'a'), 2)), q('and', sx('b'), 0xffffffff), q('or', zx('b'), q('shl', zx('c'), 32)), q('or', sx('b'), q('shl', sx('c'), 32)),
        q('shl', sx('b'), 32), q('shr', zx('b'), 4), q('sar', sx('b'), 4), q('sar', q('shl', zx('b'), 32), 32), q('sdiv', sx('b'), sx('c')), q('srem', sx('b'), sx('c')), q('udiv', zx('b'), zx('c')), q('smin', sx('b'), sx('c')), q('umax', zx('b'), zx('c'))], cases)
    write(files, 'narrow', 'i64 values that are cut, and cut values that are widened again', P, [
        tr('a'), sx(tr('a')), zx(tr('a')), tr(q('shr', 'a', 32)), tr(q('sar', 'a', 40)), sx(tr(q('shr', 'a', 16))), tr(q('add', 'a', sx('b'))), d('add', tr('a'), 'b'), zx(d('add', tr('a'), 'b')), sx(d('add', 'b', 'c')), sx(d('sub', 'b', 'c')), zx(d('mul', 'b', 'c')), zx(d('shl', 'b', 4)), sx(d('shr', 'b', 4)), zx(d('neg', 'b')), zx(d('not', 'b')),
        tr(q('mul', 'a', sx('b'))), tr(q('mul', sx('b'), sx('c'))), sx(d('sext8', tr('a'))), zx(d('zext8', 'b')), zx(d('sext16', 'b')), q('sext8', sx('b')), tr(q('zext16', 'a')), d('and', tr('a'), 255), zx(d('and', tr('a'), -256)), d('shr', tr('a'), 8), d('sar', tr('a'), 8), d('udiv', tr('a'), 10), d('smulh', tr('a'), 'b'), zx(d('smax', tr('a'), 'c'))], cases)
    write(files, 'compare_widths', 'comparisons of widened and cut values', P, [
        ('icmp.lt', 'i64', sx('b'), 2**40), ('icmp.gt', 'i64', sx('b'), -2**40), ('icmp.eq', 'i64', zx('b'), -1), ('icmp.lt', 'i64', zx('b'), 0), ('icmp.ult', 'i64', zx('b'), 2**33), ('icmp.eq', 'i64', sx('b'), -1), ('icmp.ult', 'i64', sx('b'), 2**32), ('icmp.lt', 'i64', sx('b'), sx('c')), ('icmp.lt', 'i64', zx('b'), zx('c')), ('icmp.ult', 'i64', sx('b'), sx('c')), ('icmp.lt', 'i64', sx('b'), zx('c')),
        ('icmp.eq', 'i32', tr('a'), 'b'), ('icmp.lt', 'i32', tr('a'), 0), ('icmp.eq', 'i32', tr('a'), 0), ('icmp.ult', 'i32', tr('a'), 'c'), ('icmp.eq', 'i64', 'a', sx('b')), ('icmp.gt', 'i64', 'a', zx('b')), ('icmp.eq', 'i64', sx(tr('a')), 'a'), ('icmp.eq', 'i64', zx(tr('a')), 'a'), ('icmp.ne', 'i32', tr(q('and', 'a', 2**32 + 1)), 0), ('icmp.ne', 'i64', q('and', 'a', 2**32), 0)], cases)


def divisions(files):
    """Division by a constant is done with a product: every sort of divisor, dividends around its multiples"""
    numbers = [1, -1, 2, 3, 5, 6, 7, 9, 10, 11, 12, 13, 25, 60, 100, 125, 127, 128, 255, 641, 1000, 10007, 65535, 65536, 2**30, 10**9 + 7, 2**31 - 1, -2, -3, -7, -10, -128, -1000]
    more = {'i32': [-2**31, -2**31 + 1, 0x55555555, -0x55555555], 'i64': [2**31, 2**32 - 1, 2**32 + 1, 10**18, 2**62, 2**63 - 1, -2**63, -2**63 + 1, 0x5555555555555555, -6700417 * 641]}
    for ty in ('i32', 'i64'):
        w = M.BITS[ty]
        divisors = numbers + more[ty]
        near = [q * d + r for d in divisors for q in (1, 2, 2**w // abs(d), 2**(w - 1) // abs(d)) for r in (-1, 0, 1)]
        rows = [(x,) for x in dict.fromkeys(M.signed(x, w) for x in [0, 1, -1, 7, MIN[ty], MIN[ty] + 1, MAX[ty], 0x12345678] + near)]
        for op in ('sdiv', 'udiv', 'srem', 'urem'):
            t = files[f'div_{op}_{ty}'] = Table(f'{op}.{ty} by constants, one number made of all results for each divisor')
            for k, d in enumerate(divisors):
                t.fun(f'f{k}', [ty], ty, f'  %9 = {op}.{ty} %0, {d}')
                t.each(f'f{k}', [ty], ty, rows, [M.integer(op, ty, x, d) for x, in rows], f'{op} by {d}', total=True)


def floats(files):
    for ty in ('f32', 'f64'):
        P = [ty] * 3
        f = lambda o, *x: (o, ty) + x
        i = 'i32' if ty == 'f32' else 'i64'
        sign = 1 << (31 if ty == 'f32' else 63)
        l = F[ty]
        cases = [(l[4], l[19], l[3]), (l[0], l[1], l[1]), (l[1], l[1], l[0]), (l[1], l[0], l[0]), (l[11], l[2], l[2]), (l[2], l[11], l[3]), (l[9], l[10], l[2]), (l[15], l[5], l[15]), (l[12], l[13], l[14]), (l[3], l[3], l[6])]
        write(files, f'float_{ty}', f'{ty}: chains that look like one instruction; each operation rounds by itself', P, [
            f('fneg', f('fmul', 'a', 'b')), f('fmul', f('fneg', 'a'), 'b'), f('fadd', f('fmul', 'a', 'b'), 'c'), f('fadd', 'c', f('fmul', 'a', 'b')), f('fsub', f('fmul', 'a', 'b'), 'c'), f('fsub', 'c', f('fmul', 'a', 'b')), f('fneg', f('fma', 'a', 'b', 'c')), f('fma', f('fneg', 'a'), 'b', 'c'), f('fma', 'a', 'b', f('fneg', 'c')), f('fms', f('fneg', 'a'), 'b', 'c'), f('fnma', 'a', 'b', f('fneg', 'c')),
            f('fabs', f('fsub', 'a', 'b')), f('fadd', 'a', f('fneg', 'b')), f('fsub', 'a', f('fneg', 'b')), f('fneg', f('fsub', 'a', 'b')), f('fneg', f('fneg', 'a')), f('fabs', f('fneg', 'a')), f('fneg', f('fabs', 'a')), f('fmin', 'a', f('fneg', 'b')), f('fneg', f('fmax', 'a', 'b')), f('fsqrt', f('fmul', 'a', 'a')), f('fmul', f('fneg', 'a'), f('fneg', 'b')), f('fdiv', f('fneg', 'a'), 'b')], cases)
        write(files, f'float_const_{ty}', f'{ty}: constants that look like neutral ones', P, [
            f('fadd', 'a', 0.0), f('fadd', 'a', -0.0), f('fsub', 'a', 0.0), f('fsub', 'a', -0.0), f('fsub', 0.0, 'a'), f('fsub', -0.0, 'a'), f('fmul', 'a', 0.0), f('fmul', 'a', 1.0), f('fmul', 'a', -1.0), f('fmul', 'a', 2.0), f('fdiv', 'a', 2.0), f('fdiv', 'a', 3.0), f('fdiv', 'a', 1.0), f('fdiv', 1.0, 'a'), f('fdiv', 0.0, 'a'), f('fdiv', 'a', 'a'), f('fsub', 'a', 'a'), f('fmin', 'a', 'a'), f('fmax', 'a', 0.0), f('fmin', 0.0, 'a'),
            f('fadd', f('fadd', 'a', 0.1), 0.2), f('fmul', f('fmul', 'a', 3.0), 0.1), f('fma', 'a', 1.0, 'b'), f('fma', 'a', 'b', 0.0), f('fma', 'a', 'b', -0.0), f('fma', 'a', 0.0, 'b')], cases)
        c = lambda k, x, y: ('fcmp.' + k, ty, x, y)
        both = lambda o, x, y: (o, 'i32', x, y)
        write(files, f'float_compare_{ty}', f'{ty}: comparisons that are turned round, joined or used by select; NaN makes the difference', P, [
            both('xor', c('lt', 'a', 'b'), 1), both('xor', c('ge', 'a', 'b'), 1), both('xor', c('eq', 'a', 'b'), 1), both('or', c('lt', 'a', 'b'), c('gt', 'a', 'b')), both('or', c('lt', 'a', 'b'), c('eq', 'a', 'b')), both('and', c('le', 'a', 'b'), c('ge', 'a', 'b')), both('and', c('eq', 'a', 'a'), c('eq', 'b', 'b')), both('or', c('ne', 'a', 'a'), c('ne', 'b', 'b')),
            c('lt', 'a', 0.0), c('ge', 'a', 0.0), c('eq', 'a', -0.0), c('gt', 0.0, 'a'), c('lt', f('fabs', 'a'), 2.0), c('gt', f('fneg', 'a'), f('fneg', 'b')), c('eq', f('fsub', 'a', 'b'), 0.0), c('ne', 'a', 'b'), ('icmp.eq', 'i32', c('le', 'a', 'b'), 0), ('zext', 'i64', c('gt', 'a', 'b')),
            ('select', ty, c('lt', 'a', 'b'), 'a', 'b'), ('select', ty, c('gt', 'a', 'b'), 'a', 'b'), ('select', ty, c('le', 'b', 'a'), 'b', 'a'), ('select', ty, c('lt', 'a', 0.0), f('fneg', 'a'), 'a'), ('select', ty, c('eq', 'a', 'b'), 'a', 'b'), ('select', ty, c('ne', 'a', 'a'), 0.0, 'a'), ('select', 'i64', c('ge', 'a', 'b'), 5, -5), ('select', ty, both('and', c('lt', 'a', 'b'), c('lt', 'b', 'c')), 'a', 'c')], cases)
        r = lambda o, x: (o, 'i64.' + ty, x)
        write(files, f'float_round_{ty}', f'{ty}: rounding and conversions one behind the other', P, [
            r('ftosi', f('ffloor', 'a')), r('ftosi', f('fceil', 'a')), r('ftosi', f('fround', 'a')), r('ftosi', f('ftrunc', 'a')), r('ftoui', f('ffloor', 'a')), ('ftosi', 'i32.' + ty, f('fround', 'a')), ('ftoui', 'i32.' + ty, f('fceil', 'a')), ('sitof', ty + '.i64', r('ftosi', 'a')), ('uitof', ty + '.i64', r('ftoui', 'a')), ('sitof', ty + '.i32', ('ftosi', 'i32.' + ty, 'a')), ('sext', 'i64', ('ftosi', 'i32.' + ty, 'a')), ('trunc', 'i32', r('ftosi', 'a')),
            ('sext8', 'i64', r('ftosi', 'a')), f('ffloor', f('ffloor', 'a')), f('ftrunc', f('fadd', 'a', 0.5)), f('fsub', 'a', f('ffloor', 'a')), ('bits', f'{i}.{ty}', f('fneg', 'a')), ('bits', f'{ty}.{i}', ('xor', i, ('bits', f'{i}.{ty}', 'a'), sign)), ('bits', f'{ty}.{i}', ('and', i, ('bits', f'{i}.{ty}', 'a'), sign - 1)), ('shr', i, ('bits', f'{i}.{ty}', 'a'), M.BITS[i] - 1), ('icmp.lt', i, ('bits', f'{i}.{ty}', 'a'), 0)],
            [(l[k],) for k in (0, 1, 2, 3, 5, 6, 7, 9, 10, 12, 14, 17, 18)] + [((f32 if ty == 'f32' else f64)(x),) for x in (0.49999997, -0.5, 2147483647.0, -2147483649.0, 127.5, 4294967295.5, -1e19)])
    e = lambda x: ('fext', 'f64', x)
    c = lambda x: ('fcut', 'f32', x)
    l = F['f32']
    write(files, 'float_widths', 'f32 computed through f64 and back', ['f32'] * 3, [
        c(('fadd', 'f64', e('a'), e('b'))), c(('fmul', 'f64', e('a'), e('b'))), c(('fdiv', 'f64', e('a'), e('b'))), c(('fsqrt', 'f64', e('a'))), c(e('a')), ('fadd', 'f64', e('a'), e('b')), c(('fadd', 'f64', ('fmul', 'f64', e('a'), e('b')), e('c'))), c(('fma', 'f64', e('a'), e('b'), e('c'))), e(('fadd', 'f32', 'a', 'b')), ('fcmp.lt', 'f64', e('a'), e('b')), c(('ffloor', 'f64', e('a'))), ('ftosi', 'i64.f64', e('a')), c(('fmul', 'f64', e('a'), 0.1))],
        [(l[4], l[19], l[3]), (l[12], l[13], l[14]), (l[15], l[15], l[5]), (l[16], l[2], l[17]), (l[1], l[1], l[0]), (l[9], l[2], l[3])])
    write(files, 'integer_float', 'integers through floating point numbers', ['i64', 'i32'], [
        ('ftosi', 'i64.f64', ('sitof', 'f64.i64', 'a')), ('ftoui', 'i64.f64', ('uitof', 'f64.i64', 'a')), ('ftosi', 'i64.f32', ('sitof', 'f32.i64', 'a')), c(('sitof', 'f64.i64', 'a')), ('sitof', 'f32.i64', 'a'), ('sitof', 'f64.i64', ('sext', 'i64', ('trunc', 'i32', 'a'))), ('sitof', 'f32.i64', ('zext', 'i64', ('trunc', 'i32', 'a'))), ('uitof', 'f64.i32', ('trunc', 'i32', 'a')), ('sitof', 'f64.i64', ('and', 'i64', 'a', 255)), ('fdiv', 'f64', ('sitof', 'f64.i64', 'a'), 8.0), ('fmul', 'f64', ('sitof', 'f64.i64', 'a'), 0.0)],
        [(0,), (1,), (-1,), (2**53 + 1,), (2**63 - 1,), (-2**63,), (0x4000004000000001,), (0x123456789abcdef0,), (2**32 - 1,), (-2**31,)])


def vectors(files):
    shapes = {'16b': 8, '8h': 16, '4s': 32}
    cases = [(VECTORS[a], VECTORS[b], VECTORS[c]) for a, b, c in ((0, 1, 4), (1, 4, 2), (2, 3, 1), (4, 6, 0))]
    P = ['v'] * 3
    for s, w in shapes.items():
        v = lambda o, *x: (o, 'v.' + s) + x
        b = lambda o, *x: (o, 'v.16b') + x
        wide = {'16b': '8h', '8h': '4s', '4s': '2d'}[s]
        W = lambda o, *x: (o, 'v.' + wide) + x
        chains = [
            v('vadd', 'c', v('vmul', 'a', 'b')), v('vadd', v('vmul', 'a', 'b'), 'c'), v('vsub', 'c', v('vmul', 'a', 'b')), v('vsub', v('vmul', 'a', 'b'), 'c'), v('vabs', v('vsub', 'a', 'b')), v('vsub', v('vsmax', 'a', 'b'), v('vsmin', 'a', 'b')), v('vadd', 'a', v('vshr', 'b', 3)), v('vadd', 'a', v('vsar', 'b', w - 1)), b('vor', v('vshl', 'a', 3), v('vshr', 'a', w - 3)), b('vor', v('vshl', 'a', 3), v('vshr', 'b', w - 3)),
            b('vand', 'a', b('vnot', 'b')), b('vor', 'a', b('vnot', 'b')), b('vnot', b('vor', 'a', 'b')), b('vnot', v('vcmeq', 'a', 'b')), b('vnot', v('vcmgt', 'a', 'b')), b('vnot', v('vcmeq', b('vand', 'a', 'b'), v('vsplat', 0))), b('vbsl', v('vcmgt', 'a', 'b'), 'a', 'b'), b('vbsl', v('vcmhi', 'a', 'b'), 'b', 'a'), b('vbsl', b('vnot', 'a'), 'b', 'c'), b('vor', b('vand', 'a', 'b'), b('vand', b('vnot', 'a'), 'c')),
            v('vcmgt', 'a', v('vsplat', 0)), v('vcmgt', v('vsplat', 0), 'a'), v('vcmge', 'a', v('vsplat', 0)), v('vcmhs', 'a', v('vsplat', 1)), v('vneg', v('vneg', 'a')), v('vsub', v('vsplat', 0), 'a'), v('vmul', 'a', v('vsplat', 2)), v('vmul', 'a', v('vsplat', -1)), v('vmul', 'a', v('vsplat', 10)), v('vsar', v('vshl', 'a', w // 2), w // 2),
            v('vuzp1', v('vzip1', 'a', 'b'), v('vzip2', 'a', 'b')), v('vzip1', v('vuzp1', 'a', 'b'), v('vuzp2', 'a', 'b')), v('vaddp', 'a', 'a'), v('vzip1', 'a', 'a'),
            W('vadd', (f'vsxtl', 'v.' + s, 'a', 0), ('vsxtl', 'v.' + s, 'b', 0)), W('vadd', 'c', ('vuxtl', 'v.' + s, 'a', 1)), ('vxtn', 'v.' + s, W('vadd', 'a', 'b'), W('vadd', 'b', 'c')), ('vshrn', 'v.' + s, W('vadd', 'a', 'b'), w), ('vxtn', 'v.' + s, W('vshr', 'a', w), W('vshr', 'b', w))]
        if s != '4s': chains += [W('vmul', ('vsxtl', 'v.' + s, 'a', 0), ('vsxtl', 'v.' + s, 'b', 0)), W('vmul', ('vuxtl', 'v.' + s, 'a', 1), ('vuxtl', 'v.' + s, 'b', 1)), ('vaddv', 'i32.' + wide, W('vadd', ('vuxtl', 'v.' + s, 'a', 0), ('vuxtl', 'v.' + s, 'a', 1)))]
        write(files, f'vector_{s}', f'{s}: chains of integer operations that look like one instruction', P, chains, cases)
    # Constants with and without a short encoding, the same number in every lane and different ones
    v = lambda s, x: ('vsplat', 'v.' + s, x)
    numbers = [('16b', x) for x in (0, 1, 255, 128, 0x55)] + [('8h', x) for x in (1, 255, 256, 0xff00, 0xfffe, 0x1234, 0x8000)] + \
              [('4s', x) for x in (1, 0xff, 0xff00, 0xff0000, 0xff000000, 0xffff, 0x1ff, 0x12ff, 0xffffff00, 0x3f800000, 0x40490fdb, 0x80000000, 0x7fffffff)] + \
              [('2d', x) for x in (0, 1, -1, 0xff00ff00ff00ff00, 0x3ff0000000000000, 0x400921fb54442d18, 0x8000000000000000, 0xffffffff, 0x0123456789abcdef)]
    write(files, 'vector_const', 'the same constant in all lanes: every kind of encoding', P, [('vxor', 'v.16b', 'a', v(s, x)) for s, x in numbers], [(0,), (VECTORS[4],)])
    write(files, 'vector_lanes', 'lanes that are taken out, put in and spread', P, [
        ('vsplat', 'v.4s', ('vext', 'i64.4s', 'a', 2)), ('vsplat', 'v.2d', ('vext', 'i64.2d', 'a', 1)), ('vsplat', 'v.16b', ('vext', 'i64.16b', 'a', 9)), ('vins', 'v.4s', 'a', ('vext', 'i64.4s', 'b', 3), 0), ('vins', 'v.2d', 'a', ('vext', 'i64.2d', 'a', 0), 1), ('vins', 'v.8h', 'a', ('vext', 'i64.8h', 'b', 5), 5), ('vins', 'v.16b', 'a', 0, 15), ('vins', 'v.2d', ('vsplat', 'v.2d', 7), 9, 1),
        ('add', 'i64', ('vext', 'i64.2d', 'a', 0), ('vext', 'i64.2d', 'a', 1)), ('sext8', 'i64', ('vext', 'i64.16b', 'a', 3)), ('sext16', 'i64', ('vext', 'i64.8h', 'a', 4)), ('sext', 'i64', ('vext', 'i32.4s', 'a', 1)), ('zext', 'i64', ('vext', 'i32.4s', 'a', 3)), ('and', 'i64', ('vext', 'i64.8h', 'a', 7), 255), ('vextq', 'v.16b', 'a', 'a', 8), ('vextq', 'v.16b', 'a', 'b', 4),
        ('vrev', 'v.4s', ('vextq', 'v.16b', 'a', 'a', 8), 64), ('vtbl', 'v.16b', 'a', ('vsplat', 'v.16b', 3)), ('vtbl', 'v.16b', 'a', ('vsplat', 'v.16b', 200)), ('vmul', 'v.4s', 'a', ('vsplat', 'v.4s', ('vext', 'i64.4s', 'b', 1)))], cases)
    for s, ty in (('4s', 'f32'), ('2d', 'f64')):
        f = lambda o, *x: (o, 'v.' + s) + x
        l = FVECTORS[s]
        # A lane that may be NaN has no fixed bits, so these chains and numbers cannot make one
        write(files, f'vector_float_{s}', f'{s}: floating point chains, two roundings stay two', P, [
            f('vfadd', f('vfmul', 'a', 'b'), 'c'), f('vfsub', 'c', f('vfmul', 'a', 'b')), f('vfsub', f('vfmul', 'a', 'b'), 'c'), f('vfneg', f('vfmul', 'a', 'b')), f('vfabs', f('vfsub', 'a', 'b')), f('vfma', f('vfneg', 'a'), 'b', 'c'), f('vfma', 'a', 'b', f('vfneg', 'c')), f('vfnma', 'a', f('vfneg', 'b'), 'c'), f('vfneg', f('vfma', 'a', 'b', 'c')),
            f('vfcmgt', 'a', f('vsplat', 0)), f('vfcmgt', f('vsplat', 0), 'a'), f('vfcmge', 'a', f('vsplat', 0)), ('vnot', 'v.16b', f('vfcmgt', 'a', 'b')), ('vbsl', 'v.16b', f('vfcmgt', 'a', 'b'), 'a', 'b'), f('vfmax', 'a', f('vsplat', 0)), f('vftosi', f('vfround', 'a')), f('vftosi', f('vffloor', 'a')), f('vsitof', f('vftosi', 'a')), f('vfneg', f('vfabs', 'a')), f('vfsqrt', f('vfmul', 'a', 'a'))],
            [(l[0], l[2], l[3]), (l[2], l[0], l[3]), (l[3], l[3], l[0])])


def main():
    files = {}
    for part in (integers, widths, divisions, floats, vectors): part(files)
    for name, t in files.items():
        with open(os.path.join(sys.argv[1], name + '.rir'), 'w') as f: f.write(t.text())
    print(len(files), 'files')


if __name__ == '__main__': main()
