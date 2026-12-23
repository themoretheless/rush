"""Elementary functions with as many digits as the decimal context has. Only the standard library.

Used by minimax.py (coefficients) and by tests/math/vectors.py (exact values for the tests). Slow and simple:
every function is a series after an argument reduction, with guard digits.
"""
from decimal import Decimal as D, getcontext, localcontext

getcontext().prec = 70
getcontext().Emax = 10 ** 9
getcontext().Emin = -10 ** 9

_cache = {}


def _digits():
    return getcontext().prec


def guarded(extra=12):
    """Runs a function with more digits and rounds its result."""
    def wrap(f):
        def g(*a):
            p = _digits()
            with localcontext() as c:
                c.prec = p + extra
                r = f(*[x if isinstance(x, D) else D(x) for x in a])
            return +r
        g.__name__, g.__doc__ = f.__name__, f.__doc__
        return g
    return wrap


def pi():
    p = _digits()
    if ("pi", p) not in _cache:
        with localcontext() as c:
            c.prec = p + 12

            def inv_atan(n):                                   # atan(1/n)
                t = D(1) / n
                s, k, n2 = t, 1, n * n
                while True:
                    t /= -n2
                    k += 2
                    u = t / k
                    if abs(u) < D(10) ** -(p + 12):
                        return s
                    s += u
            v = 4 * (12 * inv_atan(49) + 32 * inv_atan(57) - 5 * inv_atan(239) + 12 * inv_atan(110443))
        _cache["pi", p] = +v
    return _cache["pi", p]


def ln2():
    p = _digits()
    if ("ln2", p) not in _cache:
        _cache["ln2", p] = D(2).ln()
    return _cache["ln2", p]


def exp(x):
    return D(x).exp()


@guarded(20)
def expm1(x):
    if abs(x) > D("0.1"):
        return x.exp() - 1
    s = t = x
    k = 1
    while t and abs(t) > abs(s) * D(10) ** -_digits():
        k += 1
        t = t * x / k
        s += t
    return s


def ln(x):
    return D(x).ln()


@guarded(20)
def log1p(x):
    if abs(x) > D("0.01"):
        return (1 + x).ln()
    y = x / (2 + x)                                            # ln(1+x) = 2 atanh(x / (2 + x))
    s = t = y
    k, y2 = 1, y * y
    while t and abs(t) > abs(s) * D(10) ** -_digits():
        k += 2
        t *= y2
        s += t / k
    return 2 * s


def _sin_series(x):
    s = t = x
    k, x2 = 1, x * x
    while t and abs(t) > abs(s) * D(10) ** -_digits():
        k += 2
        t = -t * x2 / (k * (k - 1))
        s += t
    return s


def _cos_series(x):
    s = t = D(1)
    k, x2 = 0, x * x
    while t and abs(t) > D(10) ** -_digits():
        k += 2
        t = -t * x2 / (k * (k - 1))
        s += t
    return s


def _reduce(x):
    """(quadrant, rest) with x = quadrant * pi/2 + rest"""
    with localcontext() as c:
        c.prec = _digits() + max(0, x.adjusted()) + 40
        half = pi() / 2
        n = (x / half).to_integral_value()
        r = x - n * half
    return int(n % 4), +r


@guarded(12)
def sin(x):
    q, r = _reduce(x)
    v = _sin_series(r) if q % 2 == 0 else _cos_series(r)
    return -v if q % 4 >= 2 else v


@guarded(12)
def cos(x):
    q, r = _reduce(x)
    v = _cos_series(r) if q % 2 == 0 else _sin_series(r)
    return -v if (q + 1) % 4 >= 2 else v


@guarded(12)
def tan(x):
    q, r = _reduce(x)
    s, c = _sin_series(r), _cos_series(r)
    return s / c if q % 2 == 0 else -c / s


@guarded(16)
def atan(x):
    if x < 0:
        return -atan(-x)
    if x > 1:
        return pi() / 2 - atan(1 / x)
    k = 0
    while x > D("0.05"):                                       # atan x = 2 atan(x / (1 + sqrt(1 + x^2)))
        x = x / (1 + (1 + x * x).sqrt())
        k += 1
    s = t = x
    n, x2 = 1, x * x
    while t and abs(t) > abs(s) * D(10) ** -_digits():
        n += 2
        t = -t * x2
        s += t / n
    return s * 2 ** k


@guarded(16)
def asin(x):
    if abs(x) == 1:
        return pi() / 2 * x
    return atan(x / ((1 - x) * (1 + x)).sqrt())


@guarded(16)
def acos(x):
    if x == 1:
        return D(0)
    if x == -1:
        return pi()
    return 2 * atan(((1 - x) / (1 + x)).sqrt())


@guarded(20)
def sinh(x):
    if abs(x) < D("0.5"):
        s = t = x
        k, x2 = 1, x * x
        while t and abs(t) > abs(s) * D(10) ** -_digits():
            k += 2
            t = t * x2 / (k * (k - 1))
            s += t
        return s
    e = x.exp()
    return (e - 1 / e) / 2


@guarded(8)
def cosh(x):
    e = x.exp()
    return (e + 1 / e) / 2


@guarded(8)
def tanh(x):
    return sinh(x) / cosh(x)


@guarded(8)
def cbrt(x):
    if x == 0:
        return x
    a = abs(x)
    y = (a.ln() / 3).exp()
    for _ in range(3):
        y = y - (y * y * y - a) / (3 * y * y)
    return y.copy_sign(x)


@guarded(8)
def power(x, y):
    if x > 0:
        return (y * x.ln()).exp()
    if y == y.to_integral_value():
        r = (y * (-x).ln()).exp()
        return -r if int(y) % 2 else r
    raise ValueError("power of a negative number")


@guarded(8)
def hypot(x, y):
    return (x * x + y * y).sqrt()


@guarded(12)
def erf(x):
    if x < 0:
        return -erf(-x)
    if x > 40:
        return D(1)
    s = t = x                                                  # 2/sqrt(pi) e^(-x^2) sum 2^n x^(2n+1) / (2n+1)!!
    k, x2 = 1, 2 * x * x
    while t and t > s * D(10) ** -_digits():
        k += 2
        t = t * x2 / k
        s += t
    return 2 * s * (-x * x).exp() / pi().sqrt()


def erfc(x):
    x = D(x)
    p = _digits()
    if x < D("0.5"):
        return 1 - erf(x)
    if x > 100:
        return D(0)
    if x < 4:
        with localcontext() as c:
            c.prec = p + 12 + int(x * x * D("0.4343")) + 4
            r = 1 - erf(x)
        return +r
    with localcontext() as c:                                  # continued fraction, evaluated from the end
        c.prec = p + 12
        n = int(400 / float(x)) + 60 + p
        f = x
        for k in range(n, 0, -1):
            f = x + D(k) / 2 / f
        r = (-x * x).exp() / (f * pi().sqrt())
    return +r


def _bernoulli(n):
    if ("b", n) not in _cache:
        from fractions import Fraction as F
        a = [F(0)] * (n + 1)
        b = []
        for m in range(n + 1):
            a[m] = F(1, m + 1)
            for j in range(m, 0, -1):
                a[j - 1] = j * (a[j - 1] - a[j])
            b.append(a[0])
        _cache["b", n] = b
    return _cache["b", n]


def lgamma(x):
    """ln of gamma(x) for x > 0"""
    x = D(x)
    p = _digits()
    with localcontext() as c:
        c.prec = p + 25
        q = D(1)
        lim = p // 2 + 25
        while x < lim:
            q *= x
            x += 1
        b = _bernoulli(120)
        s = (x - D("0.5")) * x.ln() - x + (2 * pi()).ln() / 2
        t = x
        for k in range(1, 60):
            u = D(b[2 * k].numerator) / D(b[2 * k].denominator) / (2 * k * (2 * k - 1)) / t
            s += u
            t *= x * x
            if abs(u) < D(10) ** -(p + 22):
                break
        r = s - q.ln()
    return +r


def gamma(x):
    x = D(x)
    p = _digits()
    with localcontext() as c:
        c.prec = p + 25
        if x > 0:
            r = lgamma(x).exp()
        else:
            if x == x.to_integral_value():
                raise ValueError("pole")
            r = pi() / (sin(pi() * x) * lgamma(1 - x).exp())
    return +r
