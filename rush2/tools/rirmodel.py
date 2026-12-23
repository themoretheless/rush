"""Development aid: what RIR operations give, computed with exact integers and fractions.

A third opinion beside compiler/interp.r and clang. Integers are Python integers in the signed range of their type,
floating point numbers are bit patterns, vectors are 128 bit integers. docs/ir.md is the authority."""
from fractions import Fraction
from math import isqrt

BITS = {'i32': 32, 'i64': 64}
LANE = {'16b': 8, '8h': 16, '4s': 32, '2d': 64}
# bits of the exponent and of the fraction
FORMAT = {'f64': (11, 52), 'f32': (8, 23), 'f16': (5, 10), 'bf16': (8, 7)}
NAN = {'f64': 0x7ff8000000000000, 'f32': 0x7fc00000, 'f16': 0x7e00, 'bf16': 0x7fc0}


def signed(x, bits):
    x &= (1 << bits) - 1
    return x - (1 << bits) if x >> (bits - 1) else x


def unsigned(x, bits): return x & ((1 << bits) - 1)


# ---- integers ---------------------------------------------------------------------------------------------------------
def integer(op, ty, a, b=0):
    w = BITS[ty]
    ua, ub, n = unsigned(a, w), unsigned(b, w), b % w
    truncated = lambda x, y: abs(x) // abs(y) * (1 if (x < 0) == (y < 0) else -1)
    r = {
        'add': lambda: a + b, 'sub': lambda: a - b, 'mul': lambda: a * b,
        'and': lambda: a & b, 'or': lambda: a | b, 'xor': lambda: a ^ b,
        'shl': lambda: a << n, 'shr': lambda: ua >> n, 'sar': lambda: a >> n, 'ror': lambda: ua >> n | ua << (w - n),
        'sdiv': lambda: truncated(a, b) if b else 0, 'srem': lambda: a - b * truncated(a, b) if b else a,
        'udiv': lambda: ua // ub if b else 0, 'urem': lambda: ua % ub if b else a,
        'smulh': lambda: a * b >> w, 'umulh': lambda: ua * ub >> w,
        'smin': lambda: min(a, b), 'smax': lambda: max(a, b),
        'umin': lambda: min(ua, ub), 'umax': lambda: max(ua, ub),
        'neg': lambda: -a, 'not': lambda: ~a, 'abs': lambda: abs(a),
        'clz': lambda: w - ua.bit_length(), 'ctz': lambda: (ua & -ua).bit_length() - 1 if ua else w,
        'popcnt': lambda: bin(ua).count('1'),
        'bswap': lambda: int.from_bytes(ua.to_bytes(w // 8, 'little'), 'big'),
        'rbit': lambda: int(format(ua, f'0{w}b')[::-1], 2),
        'sext8': lambda: signed(a, 8), 'sext16': lambda: signed(a, 16), 'zext8': lambda: a & 255, 'zext16': lambda: a & 65535,
        'sext': lambda: signed(a, 32), 'zext': lambda: unsigned(a, 32), 'trunc': lambda: a,
    }[op]()
    return signed(r, w)


def checked(op, ty, a, b):
    """The result, or None when the operation traps"""
    w = BITS[ty]
    if op[0] == 'u':
        a, b = unsigned(a, w), unsigned(b, w)
        low, high = 0, (1 << w) - 1
    else: low, high = -(1 << (w - 1)), (1 << (w - 1)) - 1
    r = {'add': a + b, 'sub': a - b, 'mul': a * b}[op[1:4]]
    return signed(r, w) if low <= r <= high else None


def icmp(cond, ty, a, b):
    if cond[0] == 'u': a, b, cond = unsigned(a, BITS[ty]), unsigned(b, BITS[ty]), cond[1:]
    return int({'eq': a == b, 'ne': a != b, 'lt': a < b, 'le': a <= b, 'gt': a > b, 'ge': a >= b}[cond])


# ---- floating point ------------------------------------------------------------------------------------------------------
def unpack(ty, x):
    """(kind, sign, value) with kind 'nan', 'inf' or 'num'"""
    e, f = FORMAT[ty]
    sign, ex, fr = x >> (e + f) & 1, x >> f & ((1 << e) - 1), x & ((1 << f) - 1)
    if ex == (1 << e) - 1: return ('nan' if fr else 'inf'), sign, None
    bias = (1 << (e - 1)) - 1
    v = Fraction(fr + (1 << f if ex else 0)) * Fraction(2) ** (max(ex, 1) - bias - f)
    return 'num', sign, -v if sign else v


def infinity(ty, sign): e, f = FORMAT[ty]; return (sign << e | (1 << e) - 1) << f
def zero(ty, sign): e, f = FORMAT[ty]; return sign << (e + f)


def pack(ty, v, sign=0):
    """Nearest number, ties to even; `sign` is the sign of a result that is exactly 0"""
    if v == 0: return zero(ty, sign)
    e, f = FORMAT[ty]
    bias, s = (1 << (e - 1)) - 1, int(v < 0)
    v = abs(v)
    ex = v.numerator.bit_length() - v.denominator.bit_length()
    if Fraction(2) ** ex > v: ex -= 1
    ex = max(ex, 1 - bias)
    scaled = v / Fraction(2) ** (ex - f)
    m = scaled.numerator // scaled.denominator
    rest = scaled - m
    if rest > Fraction(1, 2) or rest == Fraction(1, 2) and m & 1: m += 1
    # A carry into the exponent does the right thing by itself
    r = m + (ex + bias - 1 << f)
    if r >= ((1 << e) - 1) << f: return infinity(ty, s)
    return s << (e + f) | r


def convert(to, ty, x):
    k, s, v = unpack(ty, x)
    return NAN[to] if k == 'nan' else infinity(to, s) if k == 'inf' else pack(to, v, s)


def fma(ty, a, b, c):
    (ka, sa, va), (kb, sb, vb), (kc, sc, vc) = (unpack(ty, x) for x in (a, b, c))
    if 'nan' in (ka, kb, kc): return NAN[ty]
    sp = sa ^ sb
    if 'inf' in (ka, kb):
        if (ka, va) == ('num', 0) or (kb, vb) == ('num', 0) or kc == 'inf' and sc != sp: return NAN[ty]
        return infinity(ty, sp)
    if kc == 'inf': return infinity(ty, sc)
    return pack(ty, va * vb + vc, sp if sp == sc and va * vb == 0 and vc == 0 else 0)


def negate(ty, x): return x ^ zero(ty, 1)


def floating(op, ty, a, b=0, c=0):
    one = pack(ty, Fraction(1))
    (ka, sa, va), (kb, sb, vb) = unpack(ty, a), unpack(ty, b)
    if op == 'fadd': return fma(ty, a, one, b)
    if op == 'fsub': return fma(ty, a, one, negate(ty, b))
    if op == 'fmul': return fma(ty, a, b, zero(ty, sa ^ sb))
    if op == 'fma': return fma(ty, a, b, c)
    if op == 'fms': return fma(ty, a, b, negate(ty, c))
    if op == 'fnma': return fma(ty, negate(ty, a), b, c)
    if op == 'fneg': return negate(ty, a)
    if op == 'fabs': return a & ~zero(ty, 1)
    if op in ('fmin', 'fmax'):
        if ka == 'nan': return b
        if kb == 'nan': return a
        key = lambda k, s, v: (-1 if s else 1, 0) if k == 'inf' else (0, v, -s)
        x, y = key(ka, sa, va), key(kb, sb, vb)
        return (a if x <= y else b) if op == 'fmin' else (a if x >= y else b)
    if op == 'fdiv':
        if 'nan' in (ka, kb) or ka == kb == 'inf' or ka == kb == 'num' and va == vb == 0: return NAN[ty]
        if ka == 'inf' or vb == 0: return infinity(ty, sa ^ sb)
        return zero(ty, sa ^ sb) if kb == 'inf' else pack(ty, va / vb, sa ^ sb)
    if ka == 'nan': return NAN[ty]
    if op == 'fsqrt':
        if ka == 'num' and va == 0: return a
        if sa: return NAN[ty]
        if ka == 'inf': return a
        # Enough bits that the rest only decides above or below, never a tie
        n = 200 + (va.denominator.bit_length() + 1) // 2 * 2
        r = isqrt(va.numerator * (1 << 2 * n) // va.denominator)
        exact = r * r * va.denominator == va.numerator * (1 << 2 * n)
        return pack(ty, Fraction(2 * r + (not exact), 1 << n + 1))
    if ka == 'inf': return a
    low = va.numerator // va.denominator
    r = {'ffloor': low, 'fceil': -(-va.numerator // va.denominator), 'ftrunc': low if va >= 0 else -(-va.numerator // va.denominator),
         'fround': round(va)}[op]
    return pack(ty, Fraction(r), sa)


def fcmp(cond, ty, a, b):
    (ka, sa, va), (kb, sb, vb) = unpack(ty, a), unpack(ty, b)
    if 'nan' in (ka, kb): return int(cond == 'ne')
    x, y = ((-1 if s else 1, 0) if k == 'inf' else (0, v) for k, s, v in ((ka, sa, va), (kb, sb, vb)))
    return int({'eq': x == y, 'ne': x != y, 'lt': x < y, 'le': x <= y, 'gt': x > y, 'ge': x >= y}[cond])


def from_integer(op, to, bits, a): return pack(to, Fraction(unsigned(a, bits) if op[0] == 'u' else signed(a, bits)))


def to_integer(op, bits, ty, x):
    k, s, v = unpack(ty, x)
    low, high = (0, (1 << bits) - 1) if op == 'ftoui' else (-(1 << (bits - 1)), (1 << (bits - 1)) - 1)
    if k == 'nan': return 0
    if k == 'inf': return signed(low if s else high, bits)
    return signed(min(max(int(v), low), high), bits)


# ---- vectors ---------------------------------------------------------------------------------------------------------------
def lanes(x, w, sign=True): return [signed(x >> i * w, w) if sign else x >> i * w & (1 << w) - 1 for i in range(128 // w)]
def join(l, w): return sum((v & (1 << w) - 1) << i * w for i, v in enumerate(l))


def clamp(v, w, sign, full):
    low, high = (-(1 << (w - 1)), (1 << (w - 1)) - 1) if sign else (0, (1 << w) - 1)
    if not low <= v <= high: full.append(1)
    return min(max(v, low), high)


def vector(op, shape, *args, full=None):
    """args = vectors, scalars, numbers in the order of the text form, None for a missing one. `full` collects saturation.
    Operations across the lanes give the scalar; results in 32 bits are signed"""
    w = LANE[shape]; n = 128 // w; full = [] if full is None else full
    a = args[0]; b = args[1] if len(args) > 1 else None; c = args[2] if len(args) > 2 else None
    fty = {32: 'f32', 64: 'f64'}.get(w)
    S = lambda x: lanes(x, w); U = lambda x: lanes(x, w, False)
    each = lambda f, *v: join([f(*l) for l in zip(*v)], w)
    ones = lambda t: -1 if t else 0
    if op == 'vsplat': return join([a] * n, w)
    if op == 'vins': l = U(a); l[c] = b; return join(l, w)
    if op == 'vext': return U(a)[b]
    if op in ('vand', 'vor', 'vxor'): return {'vand': a & b, 'vor': a | b, 'vxor': a ^ b}[op]
    if op == 'vnot': return ~a & (1 << 128) - 1
    if op == 'vbsl': return a & b | ~a & c & (1 << 128) - 1
    simple = {
        'vadd': lambda x, y: x + y, 'vsub': lambda x, y: x - y, 'vmul': lambda x, y: x * y,
        'vsmin': min, 'vsmax': max, 'vcmeq': lambda x, y: ones(x == y), 'vcmgt': lambda x, y: ones(x > y), 'vcmge': lambda x, y: ones(x >= y),
        'vsqadd': lambda x, y: clamp(x + y, w, True, full), 'vsqsub': lambda x, y: clamp(x - y, w, True, full)}
    if op in simple: return each(simple[op], S(a), S(b))
    simple = {
        'vumin': min, 'vumax': max, 'vcmhi': lambda x, y: ones(x > y), 'vcmhs': lambda x, y: ones(x >= y),
        'vuqadd': lambda x, y: clamp(x + y, w, False, full), 'vuqsub': lambda x, y: clamp(x - y, w, False, full)}
    if op in simple: return each(simple[op], U(a), U(b))
    if op == 'vmla': return each(lambda x, y, z: x * y + z, S(a), S(b), S(c))
    if op == 'vshl': return each(lambda x: x << b, S(a))
    if op == 'vshr': return each(lambda x: x >> b, U(a))
    if op == 'vsar': return each(lambda x: x >> b, S(a))
    if op == 'vneg': return each(lambda x: -x, S(a))
    if op == 'vabs': return each(abs, S(a))
    if op == 'vcnt': return each(lambda x: bin(x).count('1'), U(a))
    if op == 'vaddv': return signed(sum(U(a)) & (1 << w) - 1, max(w, 32))
    if op in ('vsminv', 'vsmaxv'): return (min if op == 'vsminv' else max)(S(a))
    if op in ('vuminv', 'vumaxv'): return signed((min if op == 'vuminv' else max)(U(a)), 32)
    if op == 'vtbl': return join([U(a)[i] if i < 16 else 0 for i in U(b)], 8)
    both = U(a) + U(b) if b is not None and op in ('vzip1', 'vzip2', 'vuzp1', 'vuzp2', 'vaddp') else []
    if op == 'vzip1': return join([both[i // 2 + i % 2 * n] for i in range(n)], w)
    if op == 'vzip2': return join([both[n // 2 + i // 2 + i % 2 * n] for i in range(n)], w)
    if op == 'vuzp1': return join(both[0::2], w)
    if op == 'vuzp2': return join(both[1::2], w)
    if op == 'vaddp': return join([both[2 * i] + both[2 * i + 1] for i in range(n)], w)
    if op == 'vrev': g = b // w; l = U(a); return join([v for i in range(0, n, g) for v in reversed(l[i:i + g])], w)
    if op == 'vextq': return (a | b << 128) >> 8 * c & (1 << 128) - 1
    if op in ('vsxtl', 'vuxtl'): return join((S if op == 'vsxtl' else U)(a)[b * n // 2:][:n // 2], 2 * w)
    if op in ('vsmull', 'vumull'):
        T = S if op == 'vsmull' else U
        return join([x * y for x, y in zip(T(a)[c * n // 2:][:n // 2], T(b)[c * n // 2:])], 2 * w)
    if op in ('vsadalp', 'vuadalp'):
        l = (S if op == 'vsadalp' else U)(b)
        return join([x + l[2 * i] + l[2 * i + 1] for i, x in enumerate(lanes(a, 2 * w, False))], 2 * w)
    if op == 'vshrn': return join([x >> b for x in lanes(a, 2 * w, False)], w)
    if op in ('vxtn', 'vsqxtn', 'vuqxtn', 'vsqxtun'):
        source = lanes(a, 2 * w, op != 'vuqxtn') + (lanes(b, 2 * w, op != 'vuqxtn') if b is not None else [0] * (n // 2))
        return join(source if op == 'vxtn' else [clamp(x, w, op == 'vsqxtn', full) for x in source], w)
    if op in ('vsdot', 'vudot'):
        x, y = lanes(a, 8, op == 'vsdot'), lanes(b, 8, op == 'vsdot')
        return join([lanes(c, 32)[i] + sum(x[j] * y[j] for j in range(4 * i, 4 * i + 4)) for i in range(4)], 32)
    return vector_float(op, w, fty, U, a, b, c)


def vector_float(op, w, ty, U, a, b, c):
    each = lambda f, *v: join([f(*l) for l in zip(*v)], w)
    if op in ('vfcmeq', 'vfcmgt', 'vfcmge'): return each(lambda x, y: -fcmp(op[4:], ty, x, y), U(a), U(b))
    if op in ('vfaddv', 'vfminv', 'vfmaxv'):
        f = lambda x, y: floating('f' + op[2:5], ty, x, y)
        l = U(a)
        return f(l[0], l[1]) if w == 64 else f(f(l[0], l[1]), f(l[2], l[3]))
    if op in ('vsitof', 'vuitof'): return each(lambda x: from_integer(op[1:], ty, w, x), U(a))
    if op in ('vftosi', 'vftoui'): return each(lambda x: to_integer(op[1:], w, ty, x), U(a))
    if op == 'vfext': return join([convert('f64', 'f32', x) for x in lanes(a, 32, False)[2 * b:2 * b + 2]], 64)
    if op == 'vfcut': return join([convert('f32', 'f64', x) for v in (a, b or 0) for x in lanes(v, 64, False)], 32)
    count = 3 if op in ('vfma', 'vfnma') else 2 if op in ('vfadd', 'vfsub', 'vfmul', 'vfdiv', 'vfmin', 'vfmax') else 1
    return each(lambda *x: floating(op[1:], ty, *x), *[U(v) for v in (a, b, c)[:count]])
