"""Values of Rush 2 and their arithmetic by the letter of spec/02-types.md, for slow runs of small inputs.

int is a Python int, f64 a Python float; every other number carries its type. Lit and LitF are constants whose type
is still open. Aggregates are shared until somebody changes them (`shared`), which is the meaning of "a value is a value".
"""
import ctypes
import math
import struct
import threading

INT_MIN, INT_MAX = -(1 << 63), (1 << 63) - 1
BITS = {"u8": 8, "u16": 16, "u32": 32, "u64": 64, "i8": 8, "i16": 16, "i32": 32, "int": 64, "lit": 64}
LIMITS = {k: ((0, (1 << b) - 1) if k[0] == "u" else (-(1 << b - 1), (1 << b - 1) - 1)) for k, b in BITS.items()}
MASK64 = (1 << 64) - 1


class Trap(Exception):
    def __init__(self, text, line=None):
        super().__init__(text)
        self.text, self.line = text, line


class Mistake(Trap):
    """The checker would refuse this program."""


NOTES = {}


def note(text):
    NOTES[text] = NOTES.get(text, 0) + 1


class Lit(int):
    __slots__ = ()


class Open(Lit):
    """The value of a `fold` that began with a constant and whose type no use has decided yet: beside a narrow type in
    `+%` or `&` it is an int, while the constant itself takes the narrow type."""
    __slots__ = ()


class LitF(float):
    __slots__ = ()


class W:
    """An integer that is not an int."""
    __slots__ = ("k", "v")

    def __init__(self, k, v):
        self.k, self.v = k, v

    def __eq__(self, o):
        return type(o) is W and o.v == self.v

    def __hash__(self):
        return hash(self.v)

    def __repr__(self):
        return f"{self.k}({self.v})"


class F32:
    __slots__ = ("v",)

    def __init__(self, v):
        self.v = v

    def __repr__(self):
        return f"f32({self.v})"


class Ch:
    """A char; `lit` = a constant that may still become a u8."""
    __slots__ = ("c", "lit")

    def __init__(self, c, lit=False):
        self.c, self.lit = c, lit

    def __eq__(self, o):
        return type(o) is Ch and o.c == self.c

    def __hash__(self):
        return hash(self.c)

    def __repr__(self):
        return f"char({self.c})"


class Text:
    __slots__ = ("b", "shared")

    def __init__(self, b):
        self.b, self.shared = b, False

    def copy(self):
        return Text(bytearray(self.b))

    def __eq__(self, o):
        return type(o) is Text and self.b == o.b

    def __hash__(self):
        return hash(bytes(self.b))

    def __repr__(self):
        return f"Text({bytes(self.b)!r})"


class Lst:
    """[T], [T; N], List<T>. `t` is the type of the elements when it is known."""
    __slots__ = ("d", "t", "shared")

    def __init__(self, d, t=None):
        self.d, self.t, self.shared = d, t, False

    def copy(self):
        share_all(self.d)
        return Lst(list(self.d), self.t)

    def __repr__(self):
        return f"Lst({self.d!r})"


class Obj:
    __slots__ = ("s", "f", "shared")

    def __init__(self, s, f):
        self.s, self.f, self.shared = s, f, False

    def copy(self):
        share_all(self.f)
        return Obj(self.s, list(self.f))

    def __repr__(self):
        return f"{self.s.name}({self.f!r})"


class SomeV:
    __slots__ = ("f", "shared")

    def __init__(self, v):
        self.f, self.shared = [v], False

    def copy(self):
        share_all(self.f)
        return SomeV(self.f[0])

    def __repr__(self):
        return f"Some({self.f[0]!r})"


class NoneV:
    __slots__ = ()

    def __repr__(self):
        return "None"


NONE = NoneV()


class Res:
    __slots__ = ("ok", "v")

    def __init__(self, ok, v):
        self.ok, self.v = ok, v

    def __repr__(self):
        return f"{'Ok' if self.ok else 'Err'}({self.v!r})"


class MapV:
    __slots__ = ("d", "k", "v", "shared")

    def __init__(self, k=None, v=None):
        self.d, self.k, self.v, self.shared = {}, k, v, False

    def copy(self):
        share_all(self.d.values())
        m = MapV(self.k, self.v)
        m.d = dict(self.d)
        return m


class Ten:
    __slots__ = ("n", "d", "t", "shared")

    def __init__(self, n, d, t=None):
        self.n, self.d, self.t, self.shared = n, d, t, False

    def copy(self):
        return Ten(self.n, list(self.d), self.t)


class SoaV:
    __slots__ = ("s", "f", "shared")

    def __init__(self, s, columns):
        self.s, self.f, self.shared = s, columns, False

    def copy(self):
        share_all(self.f)
        return SoaV(self.s, list(self.f))


class V:
    """simd<k, len(d)>; the lanes are bare Python numbers."""
    __slots__ = ("k", "d")

    def __init__(self, k, d):
        self.k, self.d = k, d

    def __repr__(self):
        return f"{self.k}x{len(self.d)}{self.d}"


class M:
    """Mask."""
    __slots__ = ("d",)

    def __init__(self, d):
        self.d = d


class Load:
    """A vector whose type comes from the place it goes to: simd.load(run, at), or run None and at = (mask, a, b) of select."""
    __slots__ = ("run", "at")

    def __init__(self, run, at):
        self.run, self.at = run, at


class Hole:
    """An element that a filter took out: a round of a sum that adds nothing (6.1)."""
    __slots__ = ()


HOLE = Hole()


class It:
    """A chain that is under way; `seq` = the position of each element is known (2.5); `holes` = behind a filter, the
    positions are those in front of it and `all()` gives HOLE for elements that failed."""
    __slots__ = ("i", "seq", "holes")

    def __init__(self, i, seq=False, holes=False):
        self.i, self.seq, self.holes = i, seq, holes

    def all(self):
        """The elements, once: this interpreter does not begin a chain with a name a second time, as 2.5 says."""
        i, self.i = self.i, None
        if i is None:
            raise Mistake("a chain that is used twice is not supported here")
        return i


class Fun:
    """A closure; `c` takes the arguments by position."""
    __slots__ = ("c",)

    def __init__(self, c):
        self.c = c


class Ref:
    """A place: cell k of a list or dictionary o."""
    __slots__ = ("o", "k")

    def __init__(self, o, k):
        self.o, self.k = o, k


class Chan:
    def __init__(self, capacity):
        self.q, self.capacity, self.closed, self.c = [], capacity, False, threading.Condition()

    def send(self, x):
        with self.c:
            self.c.wait_for(lambda: len(self.q) < self.capacity or self.closed)
            if self.closed:
                raise Trap("send into a closed channel")
            self.q.append(x)
            self.c.notify_all()

    def recv(self):
        with self.c:
            self.c.wait_for(lambda: self.q or self.closed)
            if not self.q:
                return NONE
            x = self.q.pop(0)
            self.c.notify_all()
            return SomeV(x)

    def close(self):
        with self.c:
            self.closed = True
            self.c.notify_all()


class AtomicV:
    def __init__(self, v):
        self.v = v


AGG = (Lst, Obj, SomeV, MapV, Ten, SoaV, Text)
AGGSET = frozenset(AGG)


def share_all(xs):
    for x in xs:
        if type(x) in AGGSET:
            x.shared = True


def share(x):
    if type(x) in AGGSET:
        x.shared = True
    elif type(x) is tuple:
        for y in x:
            share(y)
    return x


U8 = [W("u8", i) for i in range(256)]


def round32(x):
    return ctypes.c_float(x).value


def integer(k, x):
    """The value x with type k; x is known to fit."""
    return x if k == "int" else U8[x] if k == "u8" else Lit(x) if k == "lit" else W(k, x)


def fit(k, x, what="conversion"):
    lo, hi = LIMITS[k]
    if not lo <= x <= hi:
        raise Trap(f"{what}: {x} does not fit in {k}")
    return integer(k, x)


def wrap(k, x):
    b = BITS[k]
    x &= (1 << b) - 1
    if k[0] != "u" and x >> b - 1:
        x -= 1 << b
    return integer(k, x)


def real(k, x):
    return x if k == "f64" else F32(round32(x)) if k == "f32" else LitF(x)


def kind(v):
    t = type(v)
    if t is int:
        return "int"
    if t is W:
        return v.k
    if t is float:
        return "f64"
    if t is Lit or t is Open:
        return "lit"
    if t is LitF:
        return "litf"
    if t is F32:
        return "f32"
    if t is Ch:
        return "litc" if v.lit else "char"
    if t is bool:
        return "bool"
    return t.__name__


FLOATS = {"f64", "f32", "litf"}
INTS = set(BITS) | {"char", "litc"}


def raw(v):
    """The bare Python number."""
    t = type(v)
    if t is W or t is F32:
        return v.v
    if t is Ch:
        return v.c
    if t is Lit or t is Open:
        return int(v)
    if t is LitF:
        return float(v)
    return v


def common_exact(ka, kb):
    """Type in which + - * / % and comparisons of two numbers are done."""
    if ka in FLOATS or kb in FLOATS:
        if ka not in FLOATS | INTS or kb not in FLOATS | INTS:
            raise Mistake(f"no arithmetic between {ka} and {kb}")
        if "f64" in (ka, kb):
            return "f64"
        if "f32" in (ka, kb):
            return "f32"
        return "litf" if {ka, kb} <= {"litf", "lit"} else "f64"
    if ka not in INTS or kb not in INTS:
        raise Mistake(f"no arithmetic between {ka} and {kb}")
    if "u64" in (ka, kb):
        other = kb if ka == "u64" else ka
        if other in ("u64", "lit", "litc"):
            return "u64"
        if other[0] == "u":
            note(f"u64 meets {other} in + - * / % or a comparison")
            return "u64"
        raise Mistake(f"u64 with {other}: int(x) or u64(y)")
    if ka == kb == "lit":
        return "lit"
    return "int"


def common_bits(ka, kb, op):
    """Type in which +% & | ^ and the like are done: the one that holds both, constants adapt (2.1, rule 4)."""
    if ka not in BITS or kb not in BITS:
        raise Mistake(f"no {op} between {ka} and {kb}")
    if ka == kb or kb == "lit":
        return ka
    if ka == "lit":
        return kb
    for wide, narrow in ((ka, kb), (kb, ka)):
        if LIMITS[wide][0] <= LIMITS[narrow][0] and LIMITS[narrow][1] <= LIMITS[wide][1]:
            return wide
    raise Mistake(f"{ka} {op} {kb}: one of them would lose something")


def tdiv(x, y):
    q = abs(x) // abs(y)
    return q if (x < 0) == (y < 0) else -q


def fdiv(x, y):
    try:
        return x / y
    except ZeroDivisionError:
        if x != x or x == 0:
            return math.nan
        return math.copysign(math.inf, x) * math.copysign(1.0, y)


def exact(op, k, x, y):
    """+ - * / % of bare numbers in type k, result bare; None = does not fit."""
    if op == "+":
        return x + y
    if op == "-":
        return x - y
    if op == "*":
        return x * y
    if k in FLOATS:
        return fdiv(x, y) if op == "/" else math.fmod(x, y)
    if y == 0:
        raise Trap(f"division by zero: {x} {op} 0")
    return tdiv(x, y) if op == "/" else x - y * tdiv(x, y)


def bits(op, x, y):
    return x & y if op == "&" else x | y if op == "|" else x ^ y


OPERATORS = {"+": "add", "-": "sub", "*": "mul", "/": "div", "%": "rem"}
USER = {}          # (name of a structure, method) -> list of functions, filled by run.py


def lanes(v, k, n):
    if type(v) is V:
        if v.k != k or len(v.d) != n:
            raise Mistake(f"lanes {v.k}x{len(v.d)} with {k}x{n}")
        return v.d
    x = raw(v)
    if k in ("f64", "f32"):
        x = float(x)
        return [x if k == "f64" else round32(x)] * n
    lo, hi = LIMITS[k]
    if not lo <= x <= hi:
        raise Mistake(f"{x} is not a {k}")
    return [x] * n


def by_lanes(op, a, b):
    v = a if type(a) is V else b
    k, n = v.k, len(v.d)
    a, b = (load(x, k, n) if type(x) is Load else x for x in (a, b))
    if op in ("<<", ">>"):
        count = raw(b)
        if not 0 <= count < BITS[k]:
            raise Trap(f"shift by {count}")
        return V(k, [raw(wrap(k, x << count if op == "<<" else x >> count)) for x in a.d])
    xs, ys = lanes(a, k, n), lanes(b, k, n)
    if op in "&|^":
        return V(k, [raw(wrap(k, bits(op, x, y))) for x, y in zip(xs, ys)])
    if op[-1] == "%" and len(op) == 2:
        return V(k, [raw(wrap(k, exact(op[0], k, x, y))) for x, y in zip(xs, ys)])
    out = [exact(op, k, x, y) for x, y in zip(xs, ys)]
    if k == "f32":
        out = [round32(x) for x in out]
    elif k != "f64":
        out = [raw(fit(k, x, f"lane of {op}")) for x in out]
    return V(k, out)


def call_operator(op, a, b):
    name = OPERATORS.get(op)
    for f in USER.get((a.s.name, name), ()):
        if f.accepts(1, b):
            return f.call([a, b])
    raise Mistake(f"{a.s.name} has no {op} for {kind(b)}")


def binary(op, a, b):
    ta, tb = type(a), type(b)
    if ta is Open or tb is Open:
        r = arithmetic(op, a, b, True)
        return Open(r) if type(r) is Lit else r
    return arithmetic(op, a, b)


def arithmetic(op, a, b, is_open=False):
    ta, tb = type(a), type(b)
    if ta is int and tb is int and op in "+-*":
        r = a + b if op == "+" else a - b if op == "-" else a * b
        if INT_MIN <= r <= INT_MAX:
            return r
        raise Trap(f"overflow: {a} {op} {b}")
    if ta is V or tb is V:
        return by_lanes(op, a, b)
    if ta is M and tb is M:
        return M([bits(op, x, y) for x, y in zip(a.d, b.d)])
    if ta is Obj:
        return call_operator(op, a, b)
    if ta is Text or tb is Text:
        if op != "+":
            raise Mistake(f"{op} on text")
        return Text(bytearray(bytes(as_bytes(a)) + bytes(as_bytes(b))))
    ka, kb = kind(a), kind(b)
    if op in ("+", "-", "*", "/", "%"):
        k = common_exact(ka, kb)
        x, y = raw(a), raw(b)
        if k in FLOATS:
            return real(k, exact(op, k, float(x), float(y)))
        return fit(k, exact(op, k, x, y), f"overflow of {x} {op} {y}")
    for k in (ka, kb):
        if k in ("char", "litc"):
            raise Mistake(f"a char counts as its number for + - * / % only, not for {op}: u8('0')")
    if op in ("<<", ">>"):
        count = raw(b)
        if ka not in BITS or kb not in BITS:
            raise Mistake(f"{ka} {op} {kb}")
        if not 0 <= count < BITS[ka]:
            raise Trap(f"shift of {ka} by {count}")
        return wrap(ka, raw(a) << count if op == "<<" else raw(a) >> count)
    if is_open and not ka == kb == "lit":
        k = "u64" if "u64" in (ka, kb) else "int"
    else:
        k = common_bits(ka, kb, op)
    x, y = raw(a), raw(b)
    if k != "lit":
        for v, side in ((x, ka), (y, kb)):
            lo, hi = LIMITS[k]
            if side == "lit" and not lo <= v <= hi:
                if k == "int" and v <= MASK64 and op in "&|^":
                    continue
                raise Mistake(f"the constant {v} does not fit in {k}")
    if op in "&|^":
        return wrap(k, bits(op, x, y))
    if op[1] == "%":
        return wrap(k, exact(op[0], k, x, y))
    lo, hi = LIMITS[k]
    return integer(k, min(max(exact(op[0], k, x, y), lo), hi))


def as_bytes(v):
    if type(v) is Text:
        return v.b
    if type(v) is Ch:
        return chr(v.c).encode()
    raise Mistake(f"{kind(v)} joined with text")


def order(a, b):
    """-1, 0, 1, or None for a comparison with NaN."""
    ta, tb = type(a), type(b)
    if ta is int and tb is int:
        return (a > b) - (a < b)
    if ta is Text and tb is Text:
        return (a.b > b.b) - (a.b < b.b)
    if ta is Lst and tb is Lst:
        return order_runs(a.d, b.d)
    if ta is tuple and tb is tuple:
        return order_runs(a, b)
    if ta is Obj and tb is Obj:
        return order_runs(a.f, b.f)
    if ta in (SomeV, NoneV) or tb in (SomeV, NoneV):
        if ta not in (SomeV, NoneV):
            a, ta = SomeV(a), SomeV
        if tb not in (SomeV, NoneV):
            b, tb = SomeV(b), SomeV
        if ta is NoneV or tb is NoneV:
            return (ta is SomeV) - (tb is SomeV)
        return order(a.f[0], b.f[0])
    if ta is bool and tb is bool:
        return a - b
    ka, kb = kind(a), kind(b)
    if ka == kb == "char" or {ka, kb} == {"char", "litc"}:
        return (a.c > b.c) - (a.c < b.c)
    common_exact(ka, kb)
    x, y = raw(a), raw(b)
    if x != x or y != y:
        return None
    return (x > y) - (x < y)


def order_runs(a, b):
    for x, y in zip(a, b):
        o = order(x, y)
        if o != 0:
            return o
    return (len(a) > len(b)) - (len(a) < len(b))


def compare(op, a, b):
    if type(a) is V or type(b) is V:
        v = a if type(a) is V else b
        k, n = v.k, len(v.d)
        return M([one(op, x, y) for x, y in zip(lanes(a, k, n), lanes(b, k, n))])
    o = order(a, b)
    if o is None:
        return op == "!="
    return o == 0 if op == "==" else o != 0 if op == "!=" else o < 0 if op == "<" else o <= 0 if op == "<=" \
        else o > 0 if op == ">" else o >= 0


def one(op, x, y):
    return x == y if op == "==" else x != y if op == "!=" else x < y if op == "<" else x <= y if op == "<=" \
        else x > y if op == ">" else x >= y


def part(v):
    """A constant inside of a value where nothing else is wanted is an int, and so is the first value of a `mut` (2.6)."""
    return int(v) if type(v) is Lit or type(v) is Open else v


def back(old, new):
    """What `place op= e` stores: the type of the place, with a check where that is the narrower one (2.1, rule 4)."""
    if kind(new) in BITS and kind(old) in BITS and type(new) is not Lit and type(old) is not Open:
        return fit(kind(old), raw(new))
    return like(old, new)


def like(old, new):
    """What an assignment stores in a place that held `old`: the place keeps its type."""
    to, tn = type(old), type(new)
    if to is tn and to is not W:
        return new
    if tn is Load:
        return load(new, old.k, len(old.d))
    if to in (SomeV, NoneV):
        return new if tn in (SomeV, NoneV) else SomeV(new)
    if to is Lit or to is Open:
        return Open(new) if tn is Lit else new
    if to is int:
        return to_int(new)
    if to is W:
        return convert(old.k, new)
    if to is float:
        return convert("f64", new)
    if to is F32:
        return convert("f32", new)
    if to is LitF:
        return new if kind(new) in FLOATS else convert("f64", new)
    if to is V and tn is not V:
        raise Mistake("a number stored in a vector: splat")
    return new


def to_int(v):
    k = kind(v)
    if k == "int":
        return v
    if k in INTS and k != "u64":
        return raw(v)
    raise Mistake(f"{k} where an int is wanted")


def holds(k, kv):
    """Does every value of the integer type kv fit in k?"""
    return LIMITS[k][0] <= LIMITS[kv][0] and LIMITS[kv][1] <= LIMITS[k][1]


def convert(k, v):
    """What a value becomes by itself where k is wanted: the table of 2.6. Where the compiler would write `k(x)` into the
    text, this is a mistake of the program: its text is not the final one."""
    kv = kind(v)
    if k == kv:
        return v
    if kv not in INTS | FLOATS:
        raise Mistake(f"{kv} where {k} is wanted")
    if k in ("f64", "f32"):
        if k == "f32" and kv == "f64":
            raise Mistake("f64 where f32 is wanted: f32(x) has to be written")
        return real(k, float(raw(v)))
    if kv in FLOATS:
        raise Mistake(f"{kv} where {k} is wanted")
    if k == "char":
        if kv != "litc":
            raise Mistake(f"{kv} where a char is wanted")
        return Ch(v.c)
    x = raw(v)
    if kv == "litc" and k == "u8" and x > 127 or kv == "char" and k not in ("int", "u64", "u32"):
        raise Mistake(f"a char where {k} is wanted")
    if kv in ("litc", "char"):
        return integer(k, x)
    if type(v) is Lit and not LIMITS[k][0] <= x <= LIMITS[k][1]:
        raise Mistake(f"the constant {x} does not fit in {k}")
    if kv in ("int", "lit"):
        return fit(k, x)            # kind 6
    if not holds(k, kv):
        raise Mistake(f"{kv} where {k} is wanted: {k}(x) has to be written")
    return integer(k, x)


def load(l, k, n):
    if l.run is None:   # mask.select(constant, constant)
        m, a, b = l.at
        return V(k, [x if c else y for c, x, y in zip(m.d, lanes(a, k, n), lanes(b, k, n))])
    d = l.run.d
    if not 0 <= l.at <= len(d) - n:
        raise Trap(f"simd.load of {n} at {l.at} of {len(d)}")
    out = []
    for x in d[l.at:l.at + n]:
        x = raw(convert(k, x))
        out.append(x)
    return V(k, out)


def fma64(a, b, c):
    """a * b + c with one rounding, without the exceptions of Python."""
    try:
        return math.fma(a, b, c)
    except ValueError:
        return math.nan
    except OverflowError:
        return math.copysign(math.inf, a * b)


def to_odd(s, up):
    """s is rounded from a number above (up) or below it: the neighbour with an odd last bit, so that a second rounding cannot go wrong."""
    n = struct.unpack("<q", struct.pack("<d", s))[0]
    return s if n & 1 else struct.unpack("<d", struct.pack("<q", n + (1 if up == (s > 0) else -1)))[0]


def fma32(a, b, c):
    """The same for numbers of 32 bits. The product is exact in f64; the sum is rounded to an odd last bit."""
    p = a * b
    s = p + c
    if s - s != 0:
        return round32(s)
    back = s - p
    rest = (p - (s - back)) + (c - back)
    return round32(to_odd(s, rest > 0) if rest else s)


FMA = {"f64": fma64, "litf": fma64, "f32": fma32}


def contract(op, a, b, c, first):
    """a * b op c, or c op a * b when `first` is false: rounded once when the product is a float (2.1, rule 5)."""
    ta, tb, tc = type(a), type(b), type(c)
    if V in (ta, tb, tc) and Load not in (ta, tb, tc):
        v = a if ta is V else b if tb is V else c
        k, n = v.k, len(v.d)
        if k in FMA:
            xs, ys, zs = lanes(a, k, n), lanes(b, k, n), lanes(c, k, n)
            return V(k, [signed(FMA[k], op, x, y, z, first) for x, y, z in zip(xs, ys, zs)])
    elif not (ta is int and tb is int):
        ka, kb, kc = kind(a), kind(b), kind(c)
        if {ka, kb, kc} <= FLOATS | INTS and (ka in FLOATS or kb in FLOATS):
            kp = common_exact(ka, kb)
            k = common_exact(kp, kc)
            if kp in (k, "litf"):
                return real(k, signed(FMA[k], op, float(raw(a)), float(raw(b)), float(raw(c)), first))
            note(f"a product of {kp} in a sum of {k}: rounded to {kp} first")
    p = binary("*", a, b)
    return binary(op, p, c) if first else binary(op, c, p)


def signed(fma, op, a, b, c, first):
    return fma(a, b, c) if op == "+" else fma(a, b, -c) if first else fma(-a, b, c)


SHORT = 16      # a loop with fewer rounds adds in order


def add_up(v, xs, k, order=False, op="+"):
    """Section 6.1, word for word: v and the values of the rounds, in order or in lanes. A value is a number, None (a
    round that adds nothing), or a pair: a product that is added with one rounding."""
    cut, fma = round32 if k == "f32" else float, FMA[k]
    zero = -0.0 if op == "+" else 1.0

    def put(s, x):
        return s if x is None else fma(x[0], x[1], s) if type(x) is tuple else cut(s + x if op == "+" else s * x)
    if order or len(xs) < SHORT:
        for x in xs:
            v = put(v, x)
        return v
    blocks = []
    for at in range(0, len(xs), 16384):
        l = [zero] * 32
        for i, x in enumerate(xs[at:at + 16384]):
            l[i % 32] = put(l[i % 32], x)
        blocks.append(lane_tree(l, put))
    return put(v, add_up(zero, blocks, k, False, op))


def lane_tree(l, put):
    l, w = list(l), len(l) // 2
    while w:
        for j in range(w):
            l[j] = put(l[j], l[j + w])
        w //= 2
    return l[0]


class Sum:
    """What a loop does to one variable that it only adds to (or only multiplies): the terms of every round. A term is
    (sign, x) or (sign, a, b), a product as it is written. `one`: the loop has a single statement for it and that adds
    a product. `plain`: a loop without rounds in the sense of 6.1 (`while`, `strict for`, one that is left early)
    inside of another one: its statements run one after the other and their result is one term. An integer has an exact
    total in every loop."""
    __slots__ = ("k", "op", "rounds", "nested", "order", "one", "plain")

    def __init__(self, k, op, nested, order, one, plain):
        self.k, self.op, self.nested, self.order, self.one, self.plain = k, op, nested, order, one, plain
        self.rounds = [[]] if plain else []

    def round(self):
        if not self.plain:
            self.rounds.append([])

    def put(self, *term):
        self.rounds[-1].append(term)

    def kind(self):
        kinds = {kind(t[1]) if len(t) == 2 else common_exact(kind(t[1]), kind(t[2])) for r in self.rounds for t in r}
        k = self.k
        if k == "litf" or k == "lit" and kinds & FLOATS:
            return "f64" if "f64" in kinds else "f32" if "f32" in kinds else "f64"
        if k in FLOATS:
            return k
        if kinds & FLOATS:
            raise Mistake(f"a float added to an {k}")
        return "u64" if "u64" in kinds | {k} else "int"

    def total(self, old=None):
        """(type, bare number). `old`: the value in front of the loop; without it the loop is one term of another one."""
        k = self.kind()
        if k not in FLOATS:
            return k, (0 if old is None else raw(old)) + sum(t[0] * raw(t[1] if len(t) == 2 else binary("*", t[1], t[2])) for r in self.rounds for t in r)
        cut, fma, zero = round32 if k == "f32" else float, FMA[k], -0.0 if self.op == "+" else 1.0

        def pair(t):
            """The factors of a product that is rounded once together with the sum, or None."""
            if len(t) == 3 and common_exact(kind(t[1]), kind(t[2])) in (k, "litf"):
                return t[0] * float(raw(t[1])), float(raw(t[2]))
            return None

        def number(t):
            x = t[1] if len(t) == 2 else binary("*", t[1], t[2])
            return t[0] * float(raw(convert(k, x) if kind(x) != "litf" else x))

        def value(terms):
            """The statements of one round, one after the other, begun with -0.0."""
            if self.one and terms and pair(terms[0]):
                return pair(terms[0])
            s = zero
            for t in terms:
                p = pair(t)
                s = cut(s * number(t)) if self.op == "*" else fma(*p, s) if p else cut(s + number(t))
            return s if terms else None
        v = zero if old is None else float(raw(old))
        return k, add_up(v, [value(r) for r in self.rounds], k, self.order or self.plain, self.op)

    def store(self, old):
        if not any(self.rounds):
            return old
        k, r = self.total(old)
        if k in FLOATS:
            return real(k, r) if type(old) in (LitF, Lit, Open) else like(old, real(k, r))
        return like(old, fit(k, r, "overflow of a total"))


def total(xs, order=False):
    """sum() of a sequence of values, which is the loop `mut s = 0` with `s += x`; HOLE = a round without a value."""
    xs = list(xs)
    kinds = {kind(x) for x in xs if x is not HOLE}
    if not kinds:
        return Lit(0)
    if kinds & FLOATS:
        k = "f64" if "f64" in kinds else "f32" if "f32" in kinds else "f64"
        return real(k, add_up(0.0, [None if x is HOLE else float(raw(x)) for x in xs], k, order))
    if not kinds <= INTS:       # structures with `+`: they are no numbers, from left to right
        found = [x for x in xs if x is not HOLE]
        out = found[0]
        for x in found[1:]:
            out = binary("+", out, x)
        return out
    k = "u64" if "u64" in kinds else "int"
    if "u64" in kinds and kinds - {"u64", "lit"}:
        raise Mistake("sum of u64 and other integers")
    return fit(k, sum(raw(x) for x in xs if x is not HOLE), "overflow of a sum")


def dot(a, b):
    """The loop `mut s = 0` with `s += a[i] * b[i]`."""
    if len(a.d) != len(b.d):
        raise Trap("dot of different lengths")
    if not a.d:
        return Lit(0)
    k = common_exact(kind(a.d[0]), kind(b.d[0]))
    if k not in FLOATS:
        return total(binary("*", x, y) for x, y in zip(a.d, b.d))
    return real(k, add_up(0.0, [(float(raw(x)), float(raw(y))) for x, y in zip(a.d, b.d)], k))


def bits_of(k, v):
    """T.bits(x): the same bits as type k."""
    if type(v) is V:
        code = {"u8": "B", "u16": "H", "u32": "I", "u64": "Q", "i8": "b", "i16": "h", "i32": "i", "int": "q", "f32": "f", "f64": "d"}
        name, lanes_ = k
        data = struct.pack(f"<{len(v.d)}{code[v.k]}", *v.d)
        return V(name, list(struct.unpack(f"<{lanes_}{code[name]}", data)))
    size = {"f32": 4, "f64": 8, "litf": 8}.get(kind(v)) or BITS[kind(v)] // 8
    if type(v) in (float, LitF):
        data = struct.pack("<d", v)
    elif type(v) is F32:
        data = struct.pack("<f", v.v)
    else:
        data = (raw(v) & (1 << 8 * size) - 1).to_bytes(size, "little")
    if k == "f64":
        return struct.unpack("<d", data)[0]
    if k == "f32":
        return F32(struct.unpack("<f", data)[0])
    if len(data) * 8 != BITS[k]:
        raise Mistake(f"{k}.bits of a value with {len(data)} bytes")
    return wrap(k, int.from_bytes(data, "little"))


def show(v, inner=False):
    """What print writes."""
    t = type(v)
    if t is bool:
        return "true" if v else "false"
    if t in (int, Lit, Open, W):
        return str(int(raw(v)))
    if t in (float, LitF, F32):
        x = raw(v)
        if x != x:
            return "NaN"
        if x in (math.inf, -math.inf):
            return "inf" if x > 0 else "-inf"
        text = repr(x) if t is not F32 else shortest32(x)
        return text if any(c in text for c in ".e") else text + ".0"
    if t is Ch:
        return repr(chr(v.c)) if inner else chr(v.c)
    if t is Text:
        s = bytes(v.b).decode()
        return '"' + s + '"' if inner else s
    if t is Lst:
        return "[" + ", ".join(show(x, True) for x in v.d) + "]"
    if t is tuple:
        return "(" + ", ".join(show(x, True) for x in v) + ")"
    if t is SomeV:
        return f"Some({show(v.f[0], True)})"
    if t is NoneV:
        return "None"
    if t is Obj:
        return f"{v.s.name}(" + ", ".join(f"{n}: {show(x, True)}" for n, x in zip(v.s.names, v.f)) + ")"
    raise Mistake(f"print of {kind(v)}")


def shortest32(x):
    for digits in range(1, 10):
        text = f"{x:.{digits}g}"
        if round32(float(text)) == x:
            return repr(float(text))
    return repr(x)
