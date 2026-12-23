"""Values and types of the reference model: numbers (spec 2.1), text (2.2), structures (2.3), copying (3.1)."""
import math
import re
import struct
from lexer import Ask, Reject

INTS = {"i8": 8, "i16": 16, "i32": 32, "int": 64, "u8": 8, "u16": 16, "u32": 32, "u64": 64}
FLOATS = ("f16", "bf16", "f32", "f64")
PRIMS = set(INTS) | set(FLOATS) | {"bool", "char", "str", "String", "unit", "never"}
KINDS = {1: "index", 2: "addition", 3: "subtraction", 4: "multiplication", 5: "division", 6: "conversion", 7: "assertion",
         8: "contract", 9: "unreachable", 10: "slice", 11: "negation", 12: "shift", 13: "memory", 14: "stack", 15: "missing", 16: "other"}


class Trap(Exception):
    """A broken promise: kind (docs/ir.md section 3), line, text."""

    def __init__(self, kind, line, msg):
        super().__init__(msg)
        self.kind, self.line, self.msg = kind, line, msg


def signed(t):
    return t[0] == "i"


def lo(t):
    return -(1 << (INTS[t] - 1)) if signed(t) else 0


def hi(t):
    return (1 << (INTS[t] - 1)) - 1 if signed(t) else (1 << INTS[t]) - 1


def fits(v, t):
    return lo(t) <= v <= hi(t)


def wrap(v, t):
    v &= (1 << INTS[t]) - 1
    return v - (1 << INTS[t]) if signed(t) and v >> (INTS[t] - 1) else v


def sat(v, t):
    return max(lo(t), min(hi(t), v))


class Int:
    __slots__ = ("v", "t")          # t = "lit" for a constant that still waits for its type

    def __init__(self, v, t="int"):
        self.v, self.t = v, t

    def __repr__(self):
        return "%d:%s" % (self.v, self.t)


class Flt:
    __slots__ = ("v", "t")          # t = "flit" for a constant

    def __init__(self, v, t="f64"):
        self.v, self.t = v, t

    def __repr__(self):
        return "%r:%s" % (self.v, self.t)


class Kind:
    """The type of floats that are still open (2.6 rule 3): t is None until the first typed float meets one of them."""
    __slots__ = ("t", "seen")

    def __init__(self):
        self.t, self.seen = None, False


class Open(Flt):
    """A float of an open type. t = "flit", so it computes like a constant."""
    __slots__ = ("kind",)

    def __init__(self, v, kind=None):
        self.v, self.t, self.kind = v, "flit", kind or Kind()


def real(v):
    """An open float whose type has been decided meanwhile becomes a float of this type."""
    if v.__class__ is Open and v.kind.t is not None:
        return Flt(fround(v.v, v.kind.t), v.kind.t)
    return v


class Char:
    __slots__ = ("c", "lit")

    def __init__(self, c, lit=False):
        self.c, self.lit = c, lit


class Str:
    """str and String: the bytes of valid UTF-8."""
    __slots__ = ("b", "t")

    def __init__(self, b, t="str"):
        self.b, self.t = b if isinstance(b, bytes) else b.encode("utf-8"), t

    @property
    def s(self):
        return self.b.decode("utf-8")


class SliceView:
    """The elements lo..hi of another list, changes go through."""

    def __init__(self, base, a, b):
        self.base, self.a, self.b = base, a, b

    def __len__(self):
        return self.b - self.a

    def __getitem__(self, i):
        if isinstance(i, slice):
            return [self[j] for j in range(*i.indices(len(self)))]
        return self.base[self.a + i]

    def __setitem__(self, i, v):
        self.base[self.a + i] = v

    def __iter__(self):
        for i in range(self.a, self.b):
            yield self.base[i]


class ListV:
    __slots__ = ("items", "t", "k", "lit")      # k: List, run, arr, mrun; lit: a [...] that still waits for its type

    def __init__(self, items, t=None, k="run", lit=False):
        self.items, self.t, self.k, self.lit = items, t, k, lit


class TupV:
    __slots__ = ("items",)

    def __init__(self, items):
        self.items = items


class OptV:
    __slots__ = ("some", "v", "t")

    def __init__(self, some, v=None, t=None):
        self.some, self.v, self.t = some, v, t


class ResV:
    __slots__ = ("ok", "v", "t")               # t = (T, E)

    def __init__(self, ok, v, t=(None, None)):
        self.ok, self.v, self.t = ok, v, t


class StructV:
    __slots__ = ("d", "targs", "f")

    def __init__(self, d, targs, f):
        self.d, self.targs, self.f = d, targs, f


class EnumV:
    __slots__ = ("d", "targs", "i", "p")

    def __init__(self, d, targs, i, p):
        self.d, self.targs, self.i, self.p = d, targs, i, p


class MapV:
    """Map keeps the order of insertion, SortedMap the order of the keys. d: key of hashing -> [key, value]."""
    __slots__ = ("d", "kt", "vt", "k")

    def __init__(self, d=None, kt=None, vt=None, k="Map"):
        self.d, self.kt, self.vt, self.k = d if d is not None else {}, kt, vt, k

    def pairs(self):
        ps = list(self.d.values())
        if self.k == "SortedMap":
            import functools
            ps.sort(key=functools.cmp_to_key(lambda a, b: compare(a[0], b[0])))
        return ps


class SetV:
    __slots__ = ("d", "t", "k")

    def __init__(self, d=None, t=None, k="Set"):
        self.d, self.t, self.k = d if d is not None else {}, t, k

    def members(self):
        xs = list(self.d.values())
        if self.k == "SortedSet":
            import functools
            xs.sort(key=functools.cmp_to_key(lambda a, b: compare(a, b)))
        return xs


class DequeV:
    __slots__ = ("items", "t")

    def __init__(self, items, t=None):
        self.items, self.t = items, t


class HeapV:
    __slots__ = ("items", "t", "order")

    def __init__(self, items, t=None, order=None):
        self.items, self.t, self.order = items, t, order


class PoolV:
    """slots: [generation, value or None]."""
    __slots__ = ("slots", "t", "free")

    def __init__(self, slots, t=None, free=None):
        self.slots, self.t, self.free = slots, t, free or []


class HandleV:
    __slots__ = ("i", "g", "t")

    def __init__(self, i, g, t=None):
        self.i, self.g, self.t = i, g, t


class RangeV:
    __slots__ = ("a", "b", "t")                 # half open; a, b Python integers or None

    def __init__(self, a, b, t="int"):
        self.a, self.b, self.t = a, b, t


class TensorV:
    __slots__ = ("shape", "items", "t", "computed")

    def __init__(self, shape, items, t, computed=False):    # computed: the shape is a value, so its length is checked while running
        self.shape, self.items, self.t, self.computed = tuple(shape), items, t, computed


class SimdV:
    __slots__ = ("items", "t")

    def __init__(self, items, t):
        self.items, self.t = items, t


HOLE = object()                                 # a round that adds nothing: an element that `filter` leaves out (6.1)


class IterV:
    """A lazy chain: make() gives a fresh Python iterator; pos elements have been taken by next().
    make.seq: the positions are known (Seq); make.holes(): the elements with a HOLE for each that a filter leaves out."""
    __slots__ = ("make", "pos", "impure")

    def __init__(self, make, pos=0, impure=False):
        self.make, self.pos, self.impure = make, pos, impure


class OrdV:
    """Ordering: -1, 0, 1."""
    __slots__ = ("v",)

    def __init__(self, v):
        self.v = v


class RevV:
    """Reverse(x): the opposite order."""
    __slots__ = ("v",)

    def __init__(self, v):
        self.v = v


class Clos:
    __slots__ = ("node", "env", "frame", "name")

    def __init__(self, node, env, frame):
        self.node, self.env, self.frame = node, env, frame


class FnRef:
    __slots__ = ("d", "tenv", "slf")

    def __init__(self, d, tenv=None, slf=None):
        self.d, self.tenv, self.slf = d, tenv or {}, slf


class PyFn:
    """A function of the library or a constructor used as a value."""
    __slots__ = ("f",)

    def __init__(self, f):
        self.f = f


class TypeV:
    __slots__ = ("t",)

    def __init__(self, t):
        self.t = t


class ModV:
    __slots__ = ("name",)

    def __init__(self, name):
        self.name = name


class ErrorV:
    """The error type of the library (4.1): kind (the name of a variant), text, cause. unsure: "text", "kind" when the
    specification does not say what stands there."""
    __slots__ = ("text", "kind", "cause", "unsure")

    def __init__(self, text, kind="Other", cause=None, unsure=()):
        self.text, self.kind, self.cause, self.unsure = text, kind, cause, unsure


class DurV:
    """A Duration: whole nanoseconds."""
    __slots__ = ("ns",)
    UNITS = {"nanos": 1, "micros": 10 ** 3, "millis": 10 ** 6, "secs": 10 ** 9, "mins": 60 * 10 ** 9, "hours": 3600 * 10 ** 9, "days": 86400 * 10 ** 9}

    def __init__(self, ns):
        self.ns = ns


class JsonV:
    """A Json: Num and Obj of jsonm, a list, a text, True, False or None."""
    __slots__ = ("v",)

    def __init__(self, v):
        self.v = v


class PartV:
    """A Partial<T>: a value that is filled field by field (7.1). i: the variant, where T is an enum."""
    __slots__ = ("t", "f", "i")

    def __init__(self, t, f, i=None):
        self.t, self.f, self.i = t, f, i


class PlaceV:
    """A second name for a place that a function gives: pair_mut (3.6)."""
    __slots__ = ("p",)

    def __init__(self, p):
        self.p = p


class Out(list):
    """The lines of an output. raw() adds a piece of text, so the last line may still be open."""
    open = False

    def append(self, line):
        self.raw((line + "\n").encode("utf-8"))

    def raw(self, b):
        xs = b.decode("utf-8", "replace").split("\n")
        if self.open:
            self[-1] += xs.pop(0)
            if not xs:
                return
            self.open = False
        for x in xs[:-1]:
            super().append(x)
        if xs[-1]:
            super().append(xs[-1])
            self.open = True

    def text(self):
        return "\n".join(self) + ("\n" if len(self) and not self.open else "")


class Shared:
    """Mutex, Atomic, Channel, Once, Task: exist once, never copied."""

    def __init__(self, k, **kw):
        self.k = k
        self.__dict__.update(kw)


UNIT = TupV([])


# ---- types ---------------------------------------------------------------------------------------------------

def typeof(v):
    if v is True or v is False:
        return "bool"
    if isinstance(v, Int):
        return "int" if v.t == "lit" else v.t
    if isinstance(v, Flt):
        return (v.__class__ is Open and v.kind.t or "f64") if v.t == "flit" else v.t
    if isinstance(v, Char):
        return "char"
    if isinstance(v, Str):
        return v.t
    if isinstance(v, ListV):
        t = v.t
        if t is None and len(v.items):
            t = typeof(v.items[0])
        if v.k == "arr":
            return ("arr", t, len(v.items))
        return ("List", t) if v.k == "List" else ("run", t)
    if isinstance(v, TupV):
        return ("tup", tuple(typeof(x) for x in v.items)) if v.items else "unit"
    if isinstance(v, OptV):
        return ("opt", v.t if v.t is not None else typeof(v.v) if v.some else None)
    if isinstance(v, ResV):
        a, b = v.t
        if v.ok and a is None:
            a = typeof(v.v)
        if not v.ok and b is None:
            b = typeof(v.v)
        return ("res", a, b)
    if isinstance(v, (StructV, EnumV)):
        return ("adt", v.d, tuple(v.targs))
    if isinstance(v, MapV):
        p = next(iter(v.d.values()), None)
        return (v.k, v.kt if v.kt is not None else p and typeof(p[0]), v.vt if v.vt is not None else p and typeof(p[1]))
    if isinstance(v, SetV):
        p = next(iter(v.d.values()), None)
        return (v.k, v.t if v.t is not None else p is not None and typeof(p) or None)
    if isinstance(v, DequeV):
        return ("Deque", v.t if v.t is not None else typeof(v.items[0]) if v.items else None)
    if isinstance(v, HeapV):
        return (v.order, v.t if v.t is not None else typeof(v.items[0]) if v.items else None)
    if isinstance(v, PoolV):
        return ("Pool", v.t)
    if isinstance(v, HandleV):
        return ("Handle", v.t)
    if isinstance(v, RangeV):
        return ("Range", v.t)
    if isinstance(v, TensorV):
        return ("Tensor", v.t, tuple(("num", d) for d in v.shape))
    if isinstance(v, SimdV):
        return ("simd", v.t, len(v.items))
    if isinstance(v, ErrorV):
        return "Error"
    if isinstance(v, DurV):
        return "Duration"
    if isinstance(v, JsonV):
        return "Json"
    if isinstance(v, PlaceV):
        return typeof(v.p.get())
    if isinstance(v, PartV):
        return ("Partial", v.t)
    if isinstance(v, OrdV):
        return "Ordering"
    if isinstance(v, RevV):
        return ("Reverse", typeof(v.v))
    if isinstance(v, (Clos, FnRef, PyFn)):
        return ("fn", None, None)
    if isinstance(v, IterV):
        return ("iter",)
    if isinstance(v, Shared):
        return (v.k, None)
    return None


def say(t):
    """A type as text."""
    if t is None:
        return "_"
    if isinstance(t, str):
        return {"unit": "()"}.get(t, t)
    k = t[0]
    if k == "opt":
        return say(t[1]) + "?"
    if k == "res":
        return "%s ! %s" % (say(t[1]), say(t[2]))
    if k == "run":
        return "[%s]" % say(t[1])
    if k == "mrun":
        return "mut [%s]" % say(t[1])
    if k == "arr":
        return "[%s; %s]" % (say(t[1]), t[2])
    if k == "tup":
        return "(%s)" % ", ".join(say(x) for x in t[1])
    if k == "adt":
        return t[1].name + ("<%s>" % ", ".join(say(x) for x in t[2]) if t[2] else "")
    if k == "par":
        return t[1]
    if k == "item":
        return "fn " + t[1].name
    if k == "dyn":
        return "dyn " + (t[1].name if hasattr(t[1], "name") else str(t[1]))
    if k in ("fn", "dfn"):
        return ("dyn " if k == "dfn" else "") + "fn"
    if k == "num":
        return str(t[1])
    return "%s<%s>" % (k, ", ".join(say(x) if x is None or isinstance(x, (str, tuple)) else str(x) for x in t[1:]))


# ---- copying -------------------------------------------------------------------------------------------------

FLAT = {Int, Flt, Char, bool, Str, DurV, OrdV, HandleV, FnRef, type(None)}       # nothing can happen inside of these


def items_of(xs):
    """The elements of a run or list as values of their own. All have the same type, so the first one tells whether they are plain."""
    if type(xs) is not list:
        xs = list(xs)
    return list(xs) if not xs or xs[0].__class__ in FLAT else [copyv(x) for x in xs]


def copyv(v):
    """A value of its own (3.1): nothing that happens to the original is visible in the copy."""
    if v.__class__ in FLAT:
        return v
    if v.__class__ is Open:
        return real(v)
    if isinstance(v, ListV):
        return ListV(items_of(v.items), v.t, "run" if v.k == "mrun" else v.k, v.lit)
    if isinstance(v, TupV):
        return TupV([copyv(x) for x in v.items]) if v.items else v
    if isinstance(v, OptV):
        return OptV(v.some, copyv(v.v), v.t)
    if isinstance(v, ResV):
        return ResV(v.ok, copyv(v.v), v.t)
    if isinstance(v, StructV):
        return StructV(v.d, v.targs, {k: copyv(x) for k, x in v.f.items()})
    if isinstance(v, PartV):
        return PartV(v.t, {k: copyv(x) for k, x in v.f.items()}, v.i)
    if isinstance(v, EnumV):
        return EnumV(v.d, v.targs, v.i, [copyv(x) for x in v.p])
    if isinstance(v, MapV):
        return MapV({k: [copyv(p[0]), copyv(p[1])] for k, p in v.d.items()}, v.kt, v.vt, v.k)
    if isinstance(v, SetV):
        return SetV({k: copyv(x) for k, x in v.d.items()}, v.t, v.k)
    if isinstance(v, DequeV):
        return DequeV([copyv(x) for x in v.items], v.t)
    if isinstance(v, HeapV):
        return HeapV([copyv(x) for x in v.items], v.t, v.order)
    if isinstance(v, PoolV):
        return PoolV([[g, copyv(x)] for g, x in v.slots], v.t, list(v.free))
    if isinstance(v, TensorV):
        return TensorV(v.shape, list(v.items), v.t, v.computed)
    if isinstance(v, SimdV):
        return SimdV(list(v.items), v.t)
    if isinstance(v, IterV):
        return IterV(v.make, v.pos, v.impure)
    return v


# ---- floats --------------------------------------------------------------------------------------------------

def to_f32(x):
    if x != x or math.isinf(x):
        return x
    try:
        return struct.unpack("<f", struct.pack("<f", x))[0]
    except OverflowError:
        return math.copysign(math.inf, x)


def to_f16(x):
    if x != x or math.isinf(x):
        return x
    try:
        return struct.unpack("<e", struct.pack("<e", x))[0]
    except OverflowError:
        return math.copysign(math.inf, x)


def to_bf16(x):
    """8 bits of precision, the exponents of f32; ties to even."""
    if x != x or math.isinf(x) or x == 0:
        return x
    u = max(math.frexp(x)[1] - 8, -133)
    r = math.ldexp(round(math.ldexp(x, -u)), u)
    return math.copysign(math.inf if abs(r) >= 2.0 ** 128 else r, x)


def fround(x, t):
    """The nearest value of the float type t. x is exact or a correctly rounded f64 (53 >= 2 * 24 + 2 bits)."""
    if t == "f32":
        return to_f32(x)
    if t == "f16":
        return to_f16(x)
    if t == "bf16":
        return to_bf16(x)
    return x


def fdiv(a, b):
    if b == 0:
        if a == 0 or a != a:
            return math.nan
        return math.copysign(math.inf, math.copysign(1, a) * math.copysign(1, b))
    if math.isinf(a) and math.isinf(b):
        return math.nan
    return a / b


def int_to_float(i, t):
    """Nearest float, ties to even; Python's float(int) rounds correctly for f64."""
    if t == "f64" or t == "flit":
        return float(i)
    if t == "f32":
        # round the integer to 24 bits directly, never twice
        n = abs(i)
        s = max(0, n.bit_length() - 24)
        if s:
            r, m = n & ((1 << s) - 1), n >> s
            half = 1 << (s - 1)
            if r > half or r == half and m & 1:
                m += 1
            n = m << s
        return math.copysign(float(n), i) if i else 0.0
    return fround(float(i), t)


def float_text(x, t):
    """The fewest digits that read back as the same value, always with a point or an exponent (spec 2.3); the form is that of
    std/core/decimal.rush: 1e16, 1.5e-7, inf, NaN. Returns text, and False: nothing about it is open."""
    if x != x:
        return "NaN", False
    if math.isinf(x):
        return "inf" if x > 0 else "-inf", False
    if t in ("f64", "flit"):
        r = repr(x)
    else:
        r = None
        for p in range(1, 12):
            s = "%.*g" % (p, x)
            if fround(float(s), t) == x:
                r = repr(float(s))
                break
    return re.sub(r"e(-?)\+?0*", r"e\1", r), False


# ---- comparing -----------------------------------------------------------------------------------------------

def num(v):
    return v.c if isinstance(v, Char) else v.v


def equal(a, b, hook=None):
    if isinstance(a, OptV) != isinstance(b, OptV):
        a, b = (a, OptV(True, b)) if isinstance(a, OptV) else (OptV(True, a), b)
    if a is True or a is False or b is True or b is False:
        return a is b
    if isinstance(a, (Int, Flt, Char)) and isinstance(b, (Int, Flt, Char)):
        return num(a) == num(b)
    if isinstance(a, Str) and isinstance(b, Str):
        return a.b == b.b
    if isinstance(a, (ListV, DequeV)) and isinstance(b, (ListV, DequeV)):
        return len(a.items) == len(b.items) and all(equal(x, y, hook) for x, y in zip(a.items, b.items))
    if type(a) is not type(b):
        raise Reject("E03", 0, 0, "values of different types compared: %s, %s" % (say(typeof(a)), say(typeof(b))))
    if isinstance(a, TupV):
        return len(a.items) == len(b.items) and all(equal(x, y, hook) for x, y in zip(a.items, b.items))
    if isinstance(a, OptV):
        return a.some == b.some and (not a.some or equal(a.v, b.v, hook))
    if isinstance(a, ResV):
        return a.ok == b.ok and equal(a.v, b.v, hook)
    if isinstance(a, (StructV, EnumV)) and a.d is b.d and hook:
        r = hook(a, b)
        if r is not None:
            return r
    if isinstance(a, StructV):
        if a.d is not b.d:
            raise Reject("E03", 0, 0, "values of different types compared")
        return all(equal(a.f[k], b.f[k], hook) for k in a.f)
    if isinstance(a, EnumV):
        if a.d is not b.d:
            raise Reject("E03", 0, 0, "values of different types compared")
        return a.i == b.i and all(equal(x, y, hook) for x, y in zip(a.p, b.p))
    if isinstance(a, MapV):
        if set(a.d) != set(b.d):
            return False
        return all(equal(a.d[k][1], b.d[k][1], hook) for k in a.d)
    if isinstance(a, SetV):
        return set(a.d) == set(b.d)
    if isinstance(a, RangeV):
        return (a.a, a.b) == (b.a, b.b)
    if isinstance(a, HandleV):
        return (a.i, a.g) == (b.i, b.g)
    if isinstance(a, DurV):
        return a.ns == b.ns
    if isinstance(a, JsonV):
        import jsonm
        return jsonm.same(a.v, b.v)
    if isinstance(a, OrdV):
        return a.v == b.v
    if isinstance(a, RevV):
        return equal(a.v, b.v, hook)
    if isinstance(a, TensorV):
        return a.shape == b.shape and all(equal(x, y) for x, y in zip(a.items, b.items))
    if isinstance(a, ErrorV):
        return a.text == b.text
    raise Reject("E03", 0, 0, "values of type %s cannot be compared" % say(typeof(a)))


def compare(a, b, hook=None, total=False):
    """-1, 0, 1, or None for unordered floats. total: the total order of 2.5, NaN last."""
    if isinstance(a, (Int, Flt, Char)) and isinstance(b, (Int, Flt, Char)):
        x, y = num(a), num(b)
        if isinstance(x, float) or isinstance(y, float):
            if x != x or y != y:
                if not total:
                    return None
                return (x != x) - (y != y)
            if total and x == y == 0:
                sx, sy = math.copysign(1, x), math.copysign(1, y)
                return (sx > sy) - (sx < sy)
        return (x > y) - (x < y)
    if isinstance(a, bool) and isinstance(b, bool):
        return a - b
    if isinstance(a, DurV) and isinstance(b, DurV):
        return (a.ns > b.ns) - (a.ns < b.ns)
    if isinstance(a, Str) and isinstance(b, Str):
        return (a.b > b.b) - (a.b < b.b)
    if isinstance(a, (StructV, EnumV)) and isinstance(b, (StructV, EnumV)) and hook:
        r = hook(a, b)
        if r is not None:
            return r
    if isinstance(a, ListV) and isinstance(b, ListV):
        xs, ys = a.items, b.items
    elif isinstance(a, TupV) and isinstance(b, TupV):
        xs, ys = a.items, b.items
    elif isinstance(a, StructV) and isinstance(b, StructV) and a.d is b.d:
        xs, ys = list(a.f.values()), list(b.f.values())
    elif isinstance(a, EnumV) and isinstance(b, EnumV) and a.d is b.d:
        if a.i != b.i:
            return (a.i > b.i) - (a.i < b.i)
        xs, ys = a.p, b.p
    elif isinstance(a, OptV) and isinstance(b, OptV):
        if a.some and b.some:
            return compare(a.v, b.v, hook, total)
        return a.some - b.some                      # 2.3: None is below Some(x)
    elif isinstance(a, RevV) and isinstance(b, RevV):
        c = compare(a.v, b.v, hook, total)
        return None if c is None else -c
    elif isinstance(a, OrdV) and isinstance(b, OrdV):
        return (a.v > b.v) - (a.v < b.v)
    else:
        raise Reject("E03", 0, 0, "values of type %s and %s have no order" % (say(typeof(a)), say(typeof(b))))
    for x, y in zip(xs, ys):
        c = compare(x, y, hook, total)
        if c != 0:
            return c
    return (len(xs) > len(ys)) - (len(xs) < len(ys))


def hkey(v):
    """A Python key that is equal exactly when the values are equal."""
    if v is True or v is False:
        return ("b", v)
    if isinstance(v, (Int, Char)):
        return num(v)
    if isinstance(v, Flt):                      # keys compare floats by their bits (9.3)
        return ("f", struct.pack("<d", v.v))
    if isinstance(v, Str):
        return v.b
    if isinstance(v, (ListV, TupV)):
        return tuple(hkey(x) for x in v.items)
    if isinstance(v, StructV):
        return (id(v.d),) + tuple(hkey(x) for x in v.f.values())
    if isinstance(v, EnumV):
        return (id(v.d), v.i) + tuple(hkey(x) for x in v.p)
    if isinstance(v, OptV):
        return ("o", v.some, hkey(v.v) if v.some else 0)
    if isinstance(v, HandleV):
        return ("h", v.i, v.g)
    raise Reject("E03", 0, 0, "%s cannot be a key" % say(typeof(v)))
