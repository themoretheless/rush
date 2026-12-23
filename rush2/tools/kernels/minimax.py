"""Best polynomials for the kernels of elementary functions, in exact decimal arithmetic.

fit() finds coefficients c so that the largest value of |weight * (target - sum c[i] * basis[i])|
over an interval is as small as possible (exchange method on a grid), and rounds them to f32 or
f64 one after the other: after each rounding the rest is fitted again, so later coefficients
make up for most of the error of the earlier ones.
"""
import struct
from decimal import Decimal, getcontext

getcontext().prec = 50
D = Decimal


def pi():
    # Machin
    def arctan_inverse(n):
        total = term = D(1) / n
        k, square = 1, n * n
        while abs(term) > D(10) ** -(getcontext().prec + 3):
            term /= -square
            k += 2
            total += term / k
        return total
    return 4 * (4 * arctan_inverse(5) - arctan_inverse(239))


PI = pi()
LN2 = D(2).ln()


def sin(x):
    total = term = D(x)
    k, square = 1, x * x
    while term and abs(term) > D(10) ** -(getcontext().prec + 2):
        term *= -square / ((k + 1) * (k + 2))
        k += 2
        total += term
    return total


def cos(x):
    total = term = D(1)
    k, square = 0, x * x
    while term and abs(term) > D(10) ** -(getcontext().prec + 2):
        term *= -square / ((k + 1) * (k + 2))
        k += 2
        total += term
    return total


def erf_over_x(x):
    """erf(x) / x, by a series without cancellation."""
    square = 2 * x * x
    total = term = D(1)
    k = 1
    while term > total * D(10) ** -(getcontext().prec + 2):
        k += 2
        term *= square / k
        total += term
    return 2 / PI.sqrt() * (-x * x).exp() * total


def erfcx(x):
    """exp(x^2) * erfc(x) for x >= 0."""
    if x < 2:
        saved = getcontext().prec
        getcontext().prec = saved + 20
        value = (x * x).exp() * (1 - x * erf_over_x(x))
        getcontext().prec = saved
        return +value
    # continued fraction, from the inside
    value = D(0)
    for k in range(int(4000 / float(x) ** 2) + 60, 0, -1):
        value = D(k) / 2 / (x + value)
    return 1 / PI.sqrt() / (x + value)


# ---- rounding ------------------------------------------------------------------------------
def to_bits(d, size):
    if size == 32:
        return struct.unpack("<I", struct.pack("<f", float(d)))[0]
    return struct.unpack("<Q", struct.pack("<d", float(d)))[0]


def rounded(d, size):
    """The nearest f32 (ties do not occur) or f64 as an exact decimal."""
    if size == 64:
        return D(float(d))
    b = to_bits(d, 32)
    near = [struct.unpack("<f", struct.pack("<I", c))[0] for c in (b - 1 if b & 0x7fffffff else b, b, b + 1)]
    return min((D(v) for v in near), key=lambda v: abs(v - d))


# ---- fitting ----------------------------------------------------------------------------------
def solve(rows, right):
    n = len(rows)
    m = [list(r) + [b] for r, b in zip(rows, right)]
    for i in range(n):
        p = max(range(i, n), key=lambda r: abs(m[r][i]))
        m[i], m[p] = m[p], m[i]
        head = m[i][i]
        m[i] = [v / head for v in m[i]]
        for r in range(n):
            f = m[r][i]
            if r != i and f:
                m[r] = [a - f * b for a, b in zip(m[r], m[i])]
    return [row[n] for row in m]


def exchange(table, values, weights):
    """table[i][j] = basis j at point i. Returns coefficients and the largest weighted error."""
    count = len(table[0]) + 1
    last = len(values) - 1
    chosen = [round(last * k / (count - 1)) for k in range(count)]      # the grid is denser at the ends
    best = None
    for _ in range(40):
        rows = [table[i] + [(-1) ** k / weights[i]] for k, i in enumerate(chosen)]
        *poly, _ = solve(rows, [values[i] for i in chosen])
        errors = [w * (v - sum(c * b for c, b in zip(poly, row))) for row, v, w in zip(table, values, weights)]
        worst = max(abs(e) for e in errors)
        if best is None or worst < best[1]:
            best = (poly, worst)
        peaks = []
        for i, e in enumerate(errors):
            if peaks and (errors[peaks[-1]] > 0) == (e > 0):
                if abs(e) > abs(errors[peaks[-1]]):
                    peaks[-1] = i
            else:
                peaks.append(i)
        while len(peaks) > count:
            sizes = [abs(errors[i]) for i in peaks]
            if len(peaks) == count + 1:
                peaks.pop(0 if sizes[0] < sizes[-1] else -1)
            else:                       # the lowest pair: the signs of the others still alternate
                low = min(range(len(peaks) - 1), key=lambda i: max(sizes[i], sizes[i + 1]))
                del peaks[low:low + 2]
        if len(peaks) < count or peaks == chosen:
            break
        chosen = peaks
    return best


def fit(target, basis, lo, hi, weight, size, points=500):
    lo, hi = D(lo), D(hi)
    grid = [lo + (hi - lo) * (1 - cos(PI * k / points)) / 2 for k in range(points + 1)]
    grid = [x for x in grid if abs(x) > (hi - lo) / 10 ** 9]     # 0 itself has no relative error
    values = [target(x) for x in grid]
    weights = [weight(x, v) for x, v in zip(grid, values)]
    table = [[b(x) for b in basis] for x in grid]
    # The leading function is divided out at every stage: without that the functions that are
    # left all vanish at 0, and errors on the two sides of it do not alternate as they should
    done = []
    while True:
        lead = [row[0] for row in table]
        values = [v / d for v, d in zip(values, lead)]
        weights = [w * abs(d) for w, d in zip(weights, lead)]
        table = [[b / row[0] for b in row] for row in table]
        poly, _ = exchange(table, values, weights)
        done.append(rounded(poly[0], size))
        values = [v - done[-1] for v in values]
        if len(done) == len(basis):
            return done, max(abs(w * v) for v, w in zip(values, weights))
        table = [row[1:] for row in table]


def powers(first, count, step=1):
    return [lambda x, p=first + step * i: x ** p for i in range(count)]


# ---- output --------------------------------------------------------------------------------------
def emit(name, constants, size, comment=""):
    """A row of constants, padded to whole registers."""
    word, per_line, width = (".long", 4, 8) if size == 32 else (".quad", 2, 16)
    words = [c if isinstance(c, int) else to_bits(c, size) for c in constants]
    words += [0] * (-len(words) % per_line)
    print(f"{name}:" + (f"    // {comment}" if comment else ""))
    for i in range(0, len(words), per_line):
        print(f"    {word} " + ", ".join(f"0x{w:0{width}x}" for w in words[i:i + per_line]))


def report(name, result):
    coefficients, error = result
    print(f"// {name}: largest relative error of the polynomial 2^{float(error.ln() / LN2):.1f}")
    return coefficients


def relative(f):
    return lambda x, v: 1 / abs(f(x))


def parts(value, sizes):
    """value = first + second + ..., each part cut to the given number of bits. All have the
    same sign, so -0 stays -0 when multiples of them are subtracted."""
    out = []
    for bits in sizes:
        scale = D(1)
        while value * scale < 2 ** (bits - 1):
            scale *= 2
        part = D(int(value * scale)) / scale
        out.append(part)
        value -= part
    return out


def emit_bits(name, numerator, zeros, count, comment):
    """count bits of numerator / pi behind some zero bits, the bytes from the top down."""
    saved = getcontext().prec
    getcontext().prec = count // 3 + 20
    row = bytes(zeros // 8) + int(numerator / pi() * D(2) ** count).to_bytes(count // 8, "big")
    getcontext().prec = saved
    row += bytes(-len(row) % 8)
    print(f"{name}:    // {comment}")
    for i in range(0, len(row), 8):
        print("    .byte " + ", ".join(f"0x{b:02x}" for b in row[i:i + 8]))


# ---- polynomials in pieces ---------------------------------------------------------------------------
def neat_origin(f, lo, hi):
    """An f32 near the middle of [lo, hi] at which f is almost exactly an f32, so that the
    constant term of a polynomial around it has no rounding error."""
    middle = rounded((lo + hi) / 2, 32)
    step = D(2) ** (int(middle.log10() / D(2).log10()) - 20)
    best = None
    for i in range(400):
        x = middle + step * (i // 2 if i % 2 else -(i // 2))
        v = f(x)
        error = abs(rounded(v, 32) - v) / v
        if best is None or error < best[0]:
            best = (error, x)
        if error < D(2) ** -31:
            break
    return best[1]


def pieces(f, edges, count, split, points=160):
    """For every interval between edges: origin, coefficients, relative error. An interval that
    begins at 0 has origin 0 and no constant term: f(0) = 0 there, and small results stay exact
    relative to their size. With split = 1 its polynomial stands for f(t) - t: the term t is
    added apart, so its coefficient has no rounding error."""
    out = []
    for lo, hi in zip(edges, edges[1:]):
        if lo == 0:
            c, error = fit(lambda t: f(t) - split * t, powers(1, count - 1), lo, hi, lambda x, v: 1 / (v + split * x), 32, points)
            out.append((D(0), [D(0)] + c, error))
        else:
            o = neat_origin(f, lo, hi)
            c, error = fit(lambda t: f(o + t), powers(0, count), lo - o, hi - o, lambda x, v: 1 / v, 32, points)
            out.append((o, c, error))
    return out
