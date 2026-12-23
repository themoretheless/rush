#!/usr/bin/env python3
"""Runs a program of the suite by the letter of the specification, far too slowly to be timed: a check of the programs
that needs no compiler. Types are found while running, not before, so it accepts more than a checker would.

    run.py [--notes] FILE.rush arguments...
"""
import hashlib
import itertools
import math
import re
import sys
import threading
from fractions import Fraction
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import accum
import values as va
from accum import is_product, path_of
from syntax import Node, SyntaxProblem, parse
from values import (AGGSET, FLOATS, INTS, NONE, Open, AtomicV, Ch, Chan, F32, Fun, It, Lit, LitF, Load, Lst, M, MapV, Mistake, NoneV,
                    Obj, Ref, Res, SoaV, SomeV, Ten, Text, Trap, U8, V, W, binary, compare, convert, fit, integer, kind, back, like,
                    load, note, part, order, raw, real, round32, share, share_all, show, total, wrap, contract, dot, HOLE, Sum, add_up, common_exact, to_odd)

NUMBERS = {"int", "u64", "i8", "i16", "i32", "u8", "u16", "u32", "f64", "f32", "char"}
SIMD = re.compile(r"^([fiu])(\d+)x(\d+)$")
UNIT = ()


class Leave(Exception):
    def __init__(self, value):
        self.value = value


class Jump(Exception):
    def __init__(self, label, again):
        self.label, self.again = label, again


def contains(n, kinds, stop=("closure", "spawn")):
    if isinstance(n, Node):
        if n.kind in kinds:
            return True
        return n.kind not in stop and any(contains(x, kinds, stop) for x in (n.a, n.b, n.c, n.d))
    if isinstance(n, (list, tuple)):
        return any(contains(x, kinds, stop) for x in n)
    return isinstance(n, dict) and any(contains(x, kinds, stop) for x in n.values())


def names_of(n, used, changed):
    """The variables that n uses and those that it changes: assigned, lent with `mut`, or the object of a method that changes it."""
    if isinstance(n, Node):
        place = None
        if n.kind == "name":
            used.add(n.a)
        elif n.kind in ("assign", "mut"):
            place = n.a
        elif n.kind == "call" and n.a.kind == "field":
            m = n.a.b
            if any(m in table for table in CHANGE.values()) or any(f.self_mut for (_, name), fns in va.USER.items() if name == m for f in fns):
                place = n.a.a
        for x in place.a if place is not None and place.kind == "tuple" else [place]:
            while isinstance(x, Node) and x.kind in ("field", "index"):
                x = x.a
            if isinstance(x, Node) and x.kind == "name":
                changed.add(x.a)
    for x in accum.children(n):
        names_of(x, used, changed)


def is_grid(v):
    """(0..h, 0..w): all combinations, the last one fastest."""
    return type(v) is tuple and len(v) > 0 and all(type(x) is range for x in v)


def is_seq(v):
    return type(v) in (Lst, range, SoaV) or type(v) is It and v.seq or is_grid(v) or type(v) is Obj and (v.s.name, "at") in va.USER


def has_positions(v):
    """What a sum counts as its rounds is known: a Seq, also behind a filter (6.1)."""
    return is_seq(v) or type(v) is It and v.holes


class Struct:
    def __init__(self, name, fields, is_tuple):
        self.name, self.names, self.nodes, self.is_tuple = name, [f[0] for f in fields], fields, is_tuple
        self.types = self.defaults = None
        self.invariants, self.checks, self.count = [], None, [0]


class Scope:
    """Names -> their cells. `runs`: names bound by a `for`, a closure or a definition in index notation (6.1)."""

    def __init__(self, count, parent=None):
        self.count, self.parent, self.names, self.runs = count, parent, {}, set()

    def add(self, name):
        self.count[0] += 1
        self.names[name] = self.count[0] - 1
        self.runs.discard(name)
        return self.names[name]

    def around(self, name):
        s = self
        while s and name not in s.names:
            s = s.parent
        return s is not None and name in s.runs

    def find(self, name):
        s = self
        while s:
            if name in s.names:
                return s.names[name]
            s = s.parent
        return None

    def inner(self):
        return Scope(self.count, self)


class Fn:
    """A function of the program; compiled at the first call."""

    def __init__(self, world, node, owner=None):
        self.world, self.node, self.owner, self.ready = world, node, owner, False
        self.name = (owner + "." if owner else "") + node.a
        self.self_mut = bool(node.b) and node.b[0][0] == "self" and node.b[0][2]
        self.names = [p[0] for p in node.b]
        self.muts = [p[2] or (p[1] is not None and p[1].kind == "ymut") for p in node.b]

    def compile(self):
        w, n = self.world, self.node
        gens = {g[0] for g in n.d["gens"]}
        self.types = [("any",) if p[1] is None else w.type_(p[1], gens, self.owner) for p in n.b]
        self.result = w.type_(n.c, gens, self.owner) if n.c else ("unit",)
        count = [0]
        scope = Scope(count)
        for name in self.names:
            scope.add(name)
        self.gens = [(scope.add(g[0]), g[0]) for g in n.d["gens"] if g[0][0].islower()]
        self.dims = []
        for i, t in enumerate(self.types):
            if t[0] == "tensor":
                for k, d in enumerate(t[2] or []):
                    if d is not None and d.kind == "name":
                        self.dims += [(slot, i, k) for slot, g in self.gens if g == d.a]
        c = Code(w, self.owner, gens)
        self.requires = [c.expr(e, scope) for word, _, e in n.d["clauses"] if word == "requires"]
        self.body = c.block(n.d["body"], scope, self.result)
        self.leaves = contains(n.d["body"], ("return", "try", "closure"))
        self.defaults = [c.expr(p[3], Scope([0])) if p[3] is not None else None for p in n.b]
        self.count, self.ready = count, True

    def accepts(self, i, v):
        if not self.ready:
            self.compile()
        t = self.types[i]
        if t[0] == "struct":
            return type(v) is Obj and v.s.name == t[1]
        return type(v) is not Obj if t[0] in NUMBERS else True

    def call(self, args):
        if not self.ready:
            self.compile()
        env = [None] * self.count[0]
        for i, t in enumerate(self.types):
            v = args[i] if i < len(args) else None
            if v is None:
                v = self.defaults[i]([None])
            if self.muts[i]:
                if type(v) is not Ref:
                    raise Mistake(f"{self.name}: the argument {self.names[i]} needs `mut`")
                old = v.o[v.k]
                new = coerce(old, t)
                if new is not old:
                    v.o[v.k] = new
            else:
                if type(v) is Ref:
                    raise Mistake(f"{self.name}: `mut` for {self.names[i]}, which is only read")
                v = coerce(v, t)
            env[i] = v
        for slot, i, k in self.dims:
            v = env[i]
            v = v.o[v.k] if type(v) is Ref else v
            if env[slot] is not None and env[slot] != v.n[k]:
                raise Trap(f"{self.name}: shapes do not agree")
            env[slot] = v.n[k]
        for c in self.requires:
            if not c(env):
                raise Trap(f"requires of {self.name} violated")
        try:
            v = self.body(env)
        except Leave as e:
            v = e.value
        return coerce(v, self.result)


def hold(v):
    """The invariants of a structure, after it was made and after a method with `mut self`."""
    for check in v.s.checks or ():
        if not check(v.f + [None] * v.s.count[0]):
            raise Trap(f"invariant of {v.s.name} violated")
    return v


def materialise(v, why):
    if type(v) in (It, range):
        note(f"a chain is used as a run ({why}): .collect() is added")
        return Lst(list(seq(v)))
    return v


def coerce(v, t):
    k = t[0]
    if k == "any" or k == "fn":
        return v
    if k == "int":
        return v if type(v) is int else convert("int", v)
    if k in NUMBERS:
        return convert(k, v)
    tv = type(v)
    if k == "unit":
        return UNIT
    if k == "bool":
        if tv is not bool:
            raise Mistake(f"{kind(v)} where a bool is wanted")
        return v
    if k == "text":
        if tv is not Text:
            raise Mistake(f"{kind(v)} where text is wanted")
        return v
    if k == "run":
        if tv is Text and t[1][0] == "u8":
            return Lst([U8[b] for b in v.b], t[1])
        v = materialise(v, "argument")
        if type(v) is not Lst:
            raise Mistake(f"{kind(v)} where a run is wanted")
        if v.t is None or v.t != t[1]:
            if v.t is not None and v.t[0] in NUMBERS and t[1][0] in NUMBERS:
                raise Mistake(f"a run of {v.t[0]} where a run of {t[1][0]} is wanted")
            if t[1][0] != "any":
                for i, x in enumerate(v.d):
                    v.d[i] = coerce(x, t[1])
                v.t = t[1]
        if t[2] is not None and len(v.d) != t[2]():
            raise Trap(f"an array of {t[2]()} elements is wanted, this one has {len(v.d)}")
        return v
    if k == "opt":
        if tv is NoneV:
            return v
        if tv is SomeV:
            v.f[0] = coerce(v.f[0], t[1])
            return v
        return SomeV(coerce(v, t[1]))
    if k == "res":
        if tv is Res:
            return Res(True, coerce(v.v, t[1])) if v.ok else v
        return Res(True, coerce(v, t[1]))
    if k == "struct":
        if tv is not Obj or v.s.name != t[1]:
            raise Mistake(f"{v.s.name if tv is Obj else kind(v)} where {t[1]} is wanted")
        return v
    if k == "tuple":
        if tv is not tuple or len(v) != len(t[1]):
            raise Mistake(f"{kind(v)} where a tuple of {len(t[1])} is wanted")
        return tuple(coerce(x, y) for x, y in zip(v, t[1]))
    if k == "simd":
        if tv is Load:
            return load(v, t[1], t[2])
        if tv is not V or v.k != t[1] or len(v.d) != t[2]:
            raise Mistake(f"{v!r} where {t[1]}x{t[2]} is wanted")
        return v
    if k == "tensor":
        if tv is not Ten:
            raise Mistake(f"{kind(v)} where a tensor is wanted")
        if v.t != t[1]:
            v.d[:] = [coerce(x, t[1]) for x in v.d]
            v.t = t[1]
        return v
    if k == "map":
        v.k, v.v = t[1], t[2]
        return v
    return v


# ---- sequences ---------------------------------------------------------------------------------------------------

def seq(v):
    t = type(v)
    if t is Lst:
        if v.d and type(v.d[0]) in AGGSET:
            share_all(v.d)
        return iter(v.d)
    if t is range:
        return iter(v)
    if t is It:
        return (x for x in v.all() if x is not HOLE) if v.holes else v.all()
    if t is MapV:
        for x in v.d.values():
            share(x)
        return iter(list(v.d.items()))
    if t is SoaV:
        return (Obj(v.s, [c.d[i] for c in v.f]) for i in range(len(v.f[0].d)))
    if t is Chan:
        return iter_channel(v)
    if is_grid(v):
        return itertools.product(*v)
    if t is Obj:
        return own_sequence(v)
    raise Mistake(f"{kind(v)} is no sequence")


def own_sequence(v):
    """A structure of the program with the functions of Seq (len, at) or Iter (next)."""
    def of(name):
        return va.USER.get((v.s.name, name), [None])[0]
    if of("at"):
        for i in range(raw(of("len").call([share(v)]))):
            yield of("at").call([share(v), i])
        return
    if not of("next"):
        raise Mistake(f"{v.s.name} is no sequence")
    state = Ref([v.copy()], 0)
    while (x := of("next").call([state])) is not NONE:
        yield x.f[0]


def rounds_of(v):
    """The elements with the holes that a filter left."""
    return v.all() if type(v) is It and v.holes else seq(v)


def mapped(v, f):
    if type(v) is It and v.holes:
        return It((x if x is HOLE else f.c(x) for x in v.all()), False, True)
    return It((f.c(x) for x in seq(v)), is_seq(v))


def filtered(v, f):
    if has_positions(v):
        return It((x if x is HOLE or f.c(x) else HOLE for x in rounds_of(v)), False, True)
    return It(x for x in seq(v) if f.c(x))


def filter_mapped(v, f):
    if has_positions(v):
        results = (x if x is HOLE else f.c(x) for x in rounds_of(v))
        return It((HOLE if y is HOLE or y is NONE else y.f[0] for y in results), False, True)
    return It(y.f[0] for y in (f.c(x) for x in seq(v)) if y is not NONE)


def iter_channel(c):
    while True:
        x = c.recv()
        if x is NONE:
            return
        yield x.f[0]


def pick(cmp_):
    """by-closures: a bool, or a number below zero, says that a comes first."""
    def before(a, b):
        r = cmp_(a, b)
        return r if type(r) is bool else raw(r) < 0
    return before


def matmul(a, b):
    """let c[i, j] = sum[k](a[i, k] * b[k, j]): one chain for each element."""
    (m, n), (n_, w) = a.n, b.n
    if n != n_:
        raise Trap("matmul: shapes do not agree")
    k = common_exact(kind(a.d[0]), kind(b.d[0]))
    if k not in FLOATS:
        return Ten([m, w], [total(binary("*", a.d[i * n + s], b.d[s * w + j]) for s in range(n)) for i in range(m) for j in range(w)])
    x, y = [float(raw(v)) for v in a.d], [float(raw(v)) for v in b.d]
    return Ten([m, w], [real(k, add_up(0.0, [(x[i * n + s], y[s * w + j]) for s in range(n)], k, True)) for i in range(m) for j in range(w)])


def mean(xs, order_):
    return binary("/", total(xs, order_), float(sum(x is not HOLE for x in xs)))


def exact_sum(xs):
    k = kind(xs[0]) if xs else "f64"
    s = math.fsum(map(raw, xs))
    rest = sum(map(Fraction, map(raw, xs))) - Fraction(s)
    return real(k, to_odd(s, rest > 0) if rest and k == "f32" else s)


def wins(a, b, want):
    """a before b for min (want = -1) or max (1): the first of equals stays, a number wins over NaN."""
    o = order(a, b)
    if o is None:
        return raw(a) == raw(a)
    if o == 0 and kind(a) in FLOATS and raw(a) == 0:
        return math.copysign(1.0, raw(a)) * want > math.copysign(1.0, raw(b)) * want
    return o == want


def best(xs, better):
    out = None
    for x in xs:
        if out is None or better(x, out[0]):
            out = (x,)
    return NONE if out is None else SomeV(out[0])


def fold(v, init, f):
    acc = Open(init) if type(init) is Lit else init
    for x in seq(v):
        acc = like(acc, f.c(acc, x))
    return acc


def step(v, n):
    if type(v) is range:
        return v[::raw(n)]
    if type(v) is Lst:
        return It(iter(v.d[::raw(n)]), True)
    return It((x for i, x in enumerate(seq(v)) if i % raw(n) == 0), is_seq(v))


def windows(v, n):
    d = v.d
    return It((Lst(d[i:i + n], v.t) for i in range(len(d) - n + 1)), True)


def chunks(v, n):
    d = v.d
    return It((Lst(d[i:i + n], v.t) for i in range(0, len(d), n)), True)


def array_chunks(v, n):
    d = v.d
    return It((Lst(d[i:i + n], v.t) for i in range(0, len(d) - n + 1, n)), True)


def vectors(v, n):
    d = v.d
    k = v.t[0] if v.t else kind(d[0]) if d else "int"
    return It((V("int" if k == "lit" else k, [raw(x) for x in d[i:i + n]]) for i in range(0, len(d) - n + 1, n)), True)


def is_sorted(v):
    return all(order(a, b) != 1 for a, b in zip(v.d, v.d[1:]))


def partition(v, holds):
    """The first position where the condition fails."""
    lo, hi = 0, len(v.d)
    while lo < hi:
        mid = (lo + hi) // 2
        if holds(v.d[mid]):
            lo = mid + 1
        else:
            hi = mid
    return lo


def join(v, by):
    return Text(bytearray(bytes(by.b).join(bytes(va.as_bytes(x)) if type(x) in (Text, Ch) else show(x).encode() for x in seq(v))))


SEQ = {
    "map": mapped, "filter": filtered, "filter_map": filter_mapped,
    "enumerate": lambda v: It(((i, x) for i, x in enumerate(seq(v))), is_seq(v)),
    "zip": lambda v, o: It(zip(seq(v), seq(o)), is_seq(v) and is_seq(o)),
    "rev": lambda v: It(iter(list(seq(v))[::-1]), is_seq(v)),
    "take": lambda v, n: It((x for _, x in zip(range(n), seq(v))), is_seq(v)),
    "skip": lambda v, n: It(iter(list(seq(v))[n:]), is_seq(v)),
    "step_by": step,
    "fold": fold,
    "sum": lambda v: real(v.t[0], 0.0) if type(v) is Lst and not v.d and v.t and v.t[0] in FLOATS else total(rounds_of(v), not has_positions(v)),
    "sum_strict": lambda v: total(seq(v), True),
    "sum_exact": lambda v: exact_sum(list(seq(v))),
    "mean": lambda v: mean(list(rounds_of(v)), not has_positions(v)),
    "count": lambda v, f=None: sum(1 for x in seq(v) if f is None or f.c(x)),
    "any": lambda v, f: any(f.c(x) for x in seq(v)),
    "all": lambda v, f: all(f.c(x) for x in seq(v)),
    "min": lambda v: best(seq(v), lambda a, b: wins(a, b, -1)),
    "max": lambda v: best(seq(v), lambda a, b: wins(a, b, 1)),
    "min_by": lambda v, f: best(seq(v), pick(f.c)),
    "max_by": lambda v, f: best(seq(v), lambda a, b: pick(f.c)(b, a)),
    "find": lambda v, f: next((SomeV(x) for x in seq(v) if f.c(x)), NONE),
    "position": lambda v, f: next((SomeV(i) for i, x in enumerate(seq(v)) if f.c(x)), NONE),
    "collect": lambda v: Lst(list(seq(v)), v.t if type(v) is Lst else None),
    "join": join,
    "len": lambda v: length(v),
}


def length(v):
    t = type(v)
    if t in (Lst, MapV, V):
        return len(v.d)
    if t is range:
        return len(v)
    if t is Text:
        return len(v.b)
    if t is SoaV:
        return len(v.f[0].d)
    raise Mistake(f"len of {kind(v)}")


def get(v, i):
    i = raw(i)
    if 0 <= i < len(v.d):
        return SomeV(share(v.d[i]))
    return NONE


RUN = {
    "get": get,
    "windows": lambda v, n: windows(v, raw(n)),
    "chunks": lambda v, n: chunks(v, raw(n)),
    "contains": lambda v, x: any(order(y, x) == 0 for y in v.d),
    "starts_with": lambda v, o: va.order_runs(v.d[:len(o.d)], o.d) == 0,
    "is_sorted": is_sorted,
    "is_empty": lambda v: not v.d,
    "lower_bound": lambda v, key: partition(v, lambda x: order(x, key) == -1),
    "upper_bound": lambda v, key: partition(v, lambda x: order(x, key) != 1),
    "partition_point": lambda v, f: partition(v, f.c),
    "first": lambda v: get(v, 0), "last": lambda v: get(v, len(v.d) - 1),
    "array_chunks": array_chunks, "simd_chunks": vectors,
    "remainder": lambda v, n: Lst(v.d[len(v.d) - len(v.d) % raw(n):], v.t),
    "dot": dot, "norm": lambda v: NUMBER["sqrt"](dot(v, v)),
}


def push(v, x):
    v.d.append(coerce(x, v.t) if v.t else like(v.d[-1], x) if v.d else x)


def extend(v, xs):
    xs = xs.d if type(xs) is Lst else list(seq(xs))
    v.d.extend([coerce(x, v.t) for x in xs] if v.t else xs)


def resize(v, n, x):
    x = coerce(x, v.t) if v.t else x
    del v.d[n:]
    v.d.extend([x] * (n - len(v.d)))


def copy_from(v, o):
    if len(v.d) != len(o.d):
        raise Trap(f"copy_from: {len(o.d)} elements into {len(v.d)}")
    v.d[:] = [like(a, b) for a, b in zip(v.d, o.d)]


def sort(v):
    if v.d and kind(v.d[0]) in FLOATS:
        v.d.sort(key=lambda x: va.raw(va.bits_of("int", float(raw(x)))) if x >= 0 and str(raw(x))[0] != "-" else
                 -1 - (va.raw(va.bits_of("u64", float(raw(x)))) - (1 << 63)))
    else:
        import functools
        v.d.sort(key=functools.cmp_to_key(order))


def exchange(v, i, j):
    v.d[raw(i)], v.d[raw(j)] = v.d[raw(j)], v.d[raw(i)]


CHANGE_RUN = {
    "swap": exchange,
    "push": push, "extend": extend, "resize": resize, "copy_from": copy_from, "sort": sort,
    "clear": lambda v: v.d.clear(),
    "reserve": lambda v, n: None,
    "pop": lambda v: SomeV(v.d.pop()) if v.d else NONE,
    "reverse": lambda v: v.d.reverse(),
}

def byte_at(v, i):
    if not 0 <= raw(i) < len(v.b):
        raise Trap(f"byte {raw(i)} of a text of {len(v.b)}")
    return U8[v.b[raw(i)]]


TEXT = {
    "len": length,
    "bytes": lambda v: Lst([U8[b] for b in v.b], ("u8",)),
    "split_whitespace": lambda v: It(Text(w) for w in bytes(v.b).split()),
    "split": lambda v, sep: It(Text(w) for w in bytes(v.b).split(show(sep).encode())),
    "is_empty": lambda v: not v.b,
    "byte_at": byte_at,
    "to_string": lambda v: Text(bytes(v.b)),
    "lines": lambda v: It(Text(w) for w in bytes(v.b).splitlines()),
    "trim": lambda v: Text(bytes(v.b).strip()),
    "repeat": lambda v, n: Text(bytes(v.b) * raw(n)),
}


def line(v, x):
    v.b += (show(x) + "\n").encode()


CHANGE_TEXT = {"clear": lambda v: v.b.clear(), "line": line, "write": lambda v, x: v.b.extend(show(x).encode())}


def entry(m, key, default):
    key = coerce(key, m.k) if m.k else key
    if key not in m.d:
        m.d[key] = coerce(default, m.v) if m.v else default
    return Ref(m.d, key)


def map_get(m, key):
    key = coerce(key, m.k) if m.k else key
    return SomeV(share(m.d[key])) if key in m.d else NONE


MAP = {"get": map_get, "len": length, "contains": lambda m, key: key in m.d, "keys": lambda m: It(iter(m.d)), "values": lambda m: It(iter(m.d.values()))}
CHANGE_MAP = {"entry": entry, "clear": lambda m: m.d.clear()}

SOA = {"len": length}


def soa_push(v, x):
    for c, y in zip(v.f, x.f):
        c.d.append(y)


CHANGE_SOA = {"push": soa_push}


def reshape(v, dims):
    n = tuple(raw(x) for x in dims.d)
    if math.prod(n) != len(v.d):
        raise Trap("reshape")
    return Ten(n, list(v.d), v.t)


def zeros(k, x, trailing):
    b = va.BITS[k]
    x &= (1 << b) - 1
    if trailing:
        return b if x == 0 else (x & -x).bit_length() - 1
    return b - x.bit_length()


def rotate(v, n, right):
    k, b, n = v.k, va.BITS[v.k], raw(n)
    if not 0 <= n < b:
        raise Trap(f"rotation by {n}")
    x = v.v
    return integer(k, ((x >> n | x << b - n) if right else (x << n | x >> b - n)) & (1 << b) - 1)


def float_fn(f):
    def run(v):
        k = kind(v)
        if k in ("int", "lit"):
            v, k = float(raw(v)), "f64"
        return real(k, f(raw(v)))
    return run


def root(x):
    return math.sqrt(x) if x >= 0 else -0.0 if x == 0 else math.nan


def smaller(a, b, want):
    k = va.common_exact(kind(a), kind(b))
    x, y = raw(a), raw(b)
    if k in FLOATS:
        x, y = float(x), float(y)
        if x == y == 0:
            out = -0.0 if want < 0 and "-" in f"{x}{y}" or f"{x}{y}" == "-0.0-0.0" else 0.0
        else:
            out = y if x != x else x if y != y else min(x, y) if want < 0 else max(x, y)
        return real(k, out)
    return integer(k, min(x, y) if want < 0 else max(x, y))


NUMBER = {
    "abs": lambda v: fit("int" if kind(v) not in ("lit",) else "lit", abs(raw(v)), "abs") if kind(v) in INTS else real(kind(v), abs(raw(v))),
    "min": lambda a, b: smaller(a, b, -1),
    "max": lambda a, b: smaller(a, b, 1),
    "to_string": lambda v: Text(show(v).encode()),
    "is_finite": lambda v: math.isfinite(raw(v)), "is_nan": lambda v: raw(v) != raw(v),
    "gcd": lambda a, b: integer("int", math.gcd(raw(a), raw(b))),
    "count_ones": lambda v: (raw(v) & va.MASK64 if kind(v) in ("int", "lit") else raw(v)).bit_count(),
    "trailing_zeros": lambda v: zeros(kind(v), raw(v), True),
    "leading_zeros": lambda v: zeros(kind(v), raw(v), False),
    "rotate_right": lambda v, n: rotate(v, n, True),
    "rotate_left": lambda v, n: rotate(v, n, False),
    "next_power_of_two": lambda v: integer(kind(v), 1 << (raw(v) - 1).bit_length() if raw(v) > 1 else 1),
    "sqrt": float_fn(root), "sin": float_fn(math.sin), "cos": float_fn(math.cos), "exp": float_fn(math.exp),
    "to_be_bytes": lambda v: Lst([U8[b] for b in raw(v).to_bytes(va.BITS[kind(v)] // 8, "big")], ("u8",)),
    "to_le_bytes": lambda v: Lst([U8[b] for b in raw(v).to_bytes(va.BITS[kind(v)] // 8, "little")], ("u8",)),
}


def lane_reduce(v, better):
    x = v.d[0]
    for y in v.d[1:]:
        x = better(x, y)
    return real(v.k, x) if v.k in FLOATS else integer(v.k, x)


def table(t, index):
    n = len(t.d)
    if t.k != "u8" or index.k != "u8":
        raise Mistake("table of something else than bytes")
    return V("u8", [t.d[i] if i < n else 0 for i in index.d])


def shuffle(a, b, index):
    both = a.d + b.d
    return V(a.k, [both[raw(i)] for i in index.d])


def lane_sum(v):
    if v.k not in FLOATS:
        return fit(v.k, sum(v.d))
    return real(v.k, va.lane_tree(v.d, lambda s, x: raw(real(v.k, s + x))))


def lane_by_lane(f):
    """A function of one or two numbers for every lane."""
    def run(v, *others):
        bare = lambda x: real(v.k, x) if v.k in FLOATS else integer(v.k, x)
        rows = zip(v.d, *(va.lanes(o, v.k, len(v.d)) for o in others))
        return V(v.k, [raw(f(*map(bare, row))) for row in rows])
    return run


def lane_store(v, run, at):
    d, at = run.o[run.k].d, raw(at)
    if not 0 <= at <= len(d) - len(v.d):
        raise Trap(f"store of {len(v.d)} at {at} of {len(d)}")
    d[at:at + len(v.d)] = [real(v.k, x) if v.k in FLOATS else integer(v.k, x) for x in v.d]


LANES = {
    "sum": lane_sum, "reduce_min": lambda v: lane_reduce(v, min), "reduce_max": lambda v: lane_reduce(v, max),
    "min": lane_by_lane(lambda a, b: smaller(a, b, -1)), "max": lane_by_lane(lambda a, b: smaller(a, b, 1)),
    "sqrt": lane_by_lane(float_fn(root)), "abs": lane_by_lane(lambda a: NUMBER["abs"](a)),
    "table_lookup": table, "shuffle": shuffle, "store": lane_store,
}


def select(m, a, b):
    for v in (a, b):
        if type(v) is V:
            n = len(v.d)
            return V(v.k, [x if c else y for c, x, y in zip(m.d, va.lanes(a, v.k, n), va.lanes(b, v.k, n))])
    return Load(None, (m, a, b))


MASK = {
    "any": lambda m: any(m.d), "all": lambda m: all(m.d), "count": lambda m: sum(m.d), "select": select,
    "first_true": lambda m: SomeV(m.d.index(True)) if True in m.d else NONE,
}


def unwrap(v):
    if type(v) is SomeV:
        return v.f[0]
    if type(v) is Res and v.ok:
        return v.v
    raise Trap(f"unwrap of {v!r}")


CHOICE = {
    "unwrap": unwrap, "expect": lambda v, text: unwrap(v),
    "is_some": lambda v: v is not NONE, "is_none": lambda v: v is NONE,
    "map": lambda v, f: SomeV(f.c(v.f[0])) if v is not NONE else v,
    "is_ok": lambda v: v.ok, "is_err": lambda v: not v.ok,
}

CHANNEL = {"send": lambda c, x: c.send(x), "recv": lambda c: c.recv(), "close": lambda c: c.close()}
ATOMIC = {"load": lambda a: a.v, "store": lambda a, x: setattr(a, "v", like(a.v, x))}

READ = {Lst: {**SEQ, **RUN}, It: SEQ, range: SEQ, MapV: {**SEQ, **MAP}, SoaV: {**SEQ, **SOA}, Text: TEXT, V: LANES, M: MASK,
        SomeV: CHOICE, NoneV: CHOICE, Res: CHOICE, Chan: CHANNEL, AtomicV: ATOMIC,
        Ten: {"flatten": lambda v: Lst(v.d, v.t), "reshape": reshape, "matmul": matmul}}
READ.update({t: NUMBER for t in (int, Lit, Open, W, float, LitF, F32)})
CHANGE = {Lst: CHANGE_RUN, Text: CHANGE_TEXT, MapV: CHANGE_MAP, SoaV: CHANGE_SOA}


# ---- functions known by name -------------------------------------------------------------------------------------

def number_of(k):
    def run(v):
        kv = kind(v)
        if k == "int" and kv == "bool":
            return 1 if v else 0
        if k == "char":
            if kv in FLOATS or not 0 <= raw(v) < 0x110000 or 0xD800 <= raw(v) < 0xE000:
                raise Trap(f"char({raw(v)})")
            return Ch(raw(v))
        if kv not in FLOATS | INTS:
            raise Mistake(f"{k}({kv})")
        if k in FLOATS:
            return real(k, float(raw(v)))
        x = raw(v)
        if kv in FLOATS:
            if x != x or abs(x) == math.inf:
                raise Trap(f"{k}({x})")
            x = math.trunc(x)
        return fit(k, x)
    return run


def parse_number(k):
    def run(text):
        s = bytes(text.b).decode()
        if k in FLOATS:
            return Res(True, real(k, float(s)))
        if not re.fullmatch(r"[-+]?[0-9]+", s):
            return Res(False, Text(f"no number: {s!r}".encode()))
        lo, hi = va.LIMITS[k]
        return Res(True, integer(k, int(s))) if lo <= int(s) <= hi else Res(False, Text(b"number out of range"))
    return run


def from_bytes(k, order_):
    def run(xs):
        size = va.BITS[k] // 8
        if type(xs) is not Lst or len(xs.d) != size:
            raise Trap(f"{k} from {len(xs.d)} bytes")
        return integer(k, int.from_bytes(bytes(raw(x) for x in xs.d), order_))
    return run


def from_utf8(xs):
    data = bytes(raw(x) for x in xs.d)
    try:
        data.decode()
    except UnicodeDecodeError:
        return Res(False, Text(b"not UTF-8"))
    return Res(True, Text(data))


def swap(a, b):
    a.o[a.k], b.o[b.k] = b.o[b.k], a.o[a.k]


def fma(a, b, c):
    for v in (a, b, c):
        if type(v) is V:
            k, n = v.k, len(v.d)
            return V(k, [va.FMA[k](x, y, z) for x, y, z in zip(*(va.lanes(u, k, n) for u in (a, b, c)))])
    k = va.common_exact(va.common_exact(kind(a), kind(b)), kind(c))
    return real(k, va.FMA[k](float(raw(a)), float(raw(b)), float(raw(c))))


def negate(v):
    t = type(v)
    if t is int:
        return fit("int", -v, "negation")
    if t is V:
        return V(v.k, [-x for x in v.d])
    if t is Obj:
        return va.USER[(v.s.name, "neg")][0].call([v])
    k = kind(v)
    if k in FLOATS:
        return real(k, -raw(v))
    if k == "u64":
        raise Mistake("minus of a u64")
    return fit("lit" if k == "lit" else "int", -raw(v), "negation")


def invert(v):
    t = type(v)
    if t is bool:
        return not v
    if t is M:
        return M([not x for x in v.d])
    if t is V:
        return V(v.k, [raw(wrap(v.k, ~x)) for x in v.d])
    return wrap(kind(v), ~raw(v))


OUT = []


def print_(v):
    OUT.append(show(v))


def zeros_of(t, n):
    return Ten(tuple(n), [convert(t[0], 0)] * math.prod(n), t)


def tensor_from(xs, dims=None):
    n = tuple(raw(x) for x in dims.d) if dims else (len(xs.d),)
    if math.prod(n) != len(xs.d):
        raise Trap(f"Tensor.from: {len(xs.d)} elements for {n}")
    return Ten(n, list(xs.d), xs.t)


def bad(text):
    def run(*_):
        raise Trap(text)
    return run


FREE = {
    "print": print_, "swap": swap, "fma": fma, "min": lambda a, b: smaller(a, b, -1), "max": lambda a, b: smaller(a, b, 1), "Some": lambda v: SomeV(part(v)), "Ok": lambda v: Res(True, v), "Err": lambda v: Res(False, v),
    "Atomic": AtomicV, "panic": lambda t: bad(show(t))(), "size_of": bad("size_of"),
}
FREE.update({k: number_of(k) for k in NUMBERS})
STATIC = {("str", "from_utf8"): from_utf8, ("sync", "spin_loop"): lambda: None, ("Tensor", "from"): tensor_from,
          ("crypto", "sha256"): lambda xs: Lst([U8[b] for b in hashlib.sha256(bytes(raw(x) for x in xs.d)).digest()], ("u8",)),
          ("u64", "widening_mul"): lambda a, b: (W("u64", raw(a) * raw(b) & va.MASK64), W("u64", raw(a) * raw(b) >> 64))}
for k_ in NUMBERS - {"char"}:
    STATIC[(k_, "parse")] = parse_number(k_)
    STATIC[(k_, "from_bits")] = lambda v, k=k_: va.bits_of(k, v)
    if k_ not in FLOATS:
        STATIC[(k_, "wrapping")] = lambda v, k=k_: wrap(k, raw(v))
        STATIC[(k_, "from_le_bytes")] = from_bytes(k_, "little")
        STATIC[(k_, "from_be_bytes")] = from_bytes(k_, "big")
CONSTANTS = {"PI": LitF(math.pi), "TAU": LitF(math.tau), "E": LitF(math.e)}
MEMBERS = {("f64", "INFINITY"): math.inf, ("f32", "INFINITY"): F32(math.inf), ("int", "MAX"): va.INT_MAX, ("int", "MIN"): va.INT_MIN,
           ("u32", "MAX"): W("u32", 0xffffffff), ("u64", "MAX"): W("u64", va.MASK64)}
TYPES = NUMBERS | {"str", "String", "List", "Map", "Soa", "Tensor", "Channel", "Atomic"}
MODULES = {"env", "crypto", "sync", "task"}


class World:
    """Everything a program declares."""

    def __init__(self):
        self.structs, self.fns, self.consts, self.tasks, self.args = {}, {}, {}, [], []

    def add(self, items):
        for n in items:
            if n.kind == "struct":
                self.structs[n.a] = Struct(n.a, n.c, n.d["tuple"])
                self.structs[n.a].invariants = n.d["invariants"]
                for f in n.d["members"]:
                    va.USER.setdefault((n.a, f.a), []).append(Fn(self, f, n.a))
            elif n.kind == "impl":
                for f in n.c:
                    va.USER.setdefault((n.b.a, f.a), []).append(Fn(self, f, n.b.a))
            elif n.kind == "fn":
                self.fns[n.a] = Fn(self, n)
            elif n.kind == "const":
                self.consts[n.a] = n
            else:
                raise Mistake(f"{n.kind} is not supported here")

    def constant(self, name):
        v = self.consts[name]
        if isinstance(v, Node):
            count = [0]
            f = Code(self, None, set()).expr(v.c, Scope(count), self.type_(v.b) if v.b else None)
            v = f([None] * count[0])
            if self.consts[name].b:
                v = coerce(v, self.type_(self.consts[name].b))
            self.consts[name] = share(v)
        return self.consts[name]

    def struct(self, name):
        s = self.structs[name]
        if s.types is None:
            s.types = [self.type_(f[1]) for f in s.nodes]
            c = Code(self, None, set())
            s.defaults = [c.expr(f[2], Scope([0])) if f[2] is not None else None for f in s.nodes]
            scope = Scope(s.count)
            for name_ in s.names:
                scope.add(name_)
            s.checks = [c.condition(x, scope) for x in s.invariants]
        return s

    def type_(self, n, gens=(), owner=None):
        k = n.kind
        if k == "yname":
            name = {"i64": "int", "Self": owner}.get(n.a, n.a)
            if name in NUMBERS or name == "bool":
                return (name,)
            if name in ("str", "String"):
                return ("text",)
            if name in self.structs and name not in gens:
                return ("struct", name)
            m = SIMD.match(name)
            if m:
                return ("simd", {"i64": "int"}.get(m[1] + m[2], m[1] + m[2]), int(m[3]))
            if name == "List":
                return ("run", self.type_(n.b[0], gens, owner), None)
            if name == "Map":
                return ("map", self.type_(n.b[0], gens, owner), self.type_(n.b[1], gens, owner))
            if name == "Tensor":
                return ("tensor", self.type_(n.b[0], gens, owner), n.b[1].a if len(n.b) > 1 else None)
            return ("any",)
        if k == "yrun":
            return ("run", self.type_(n.a, gens, owner), None)
        if k == "yarr":
            size = Code(self, None, set()).expr(n.b, Scope([0]))
            return ("run", self.type_(n.a, gens, owner), lambda: raw(size([None])))
        if k == "yopt":
            return ("opt", self.type_(n.a, gens, owner))
        if k == "yres":
            return ("res", self.type_(n.a, gens, owner), None)
        if k == "ytuple":
            return ("tuple", [self.type_(x, gens, owner) for x in n.a]) if n.a else ("unit",)
        if k == "ymut":
            return self.type_(n.a, gens, owner)
        return ("any",)


class Place:
    """peek: the value without marking it as shared; ref: the cell; own: the aggregate, copied before when somebody shares it."""
    __slots__ = ("peek", "ref")

    def __init__(self, peek, ref):
        self.peek, self.ref = peek, ref

    def own(self, env):
        r = self.ref(env)
        v = r.o[r.k]
        if type(v) in AGGSET and v.shared or type(v) is Text and type(v.b) is bytes:
            v = v.copy()
            r.o[r.k] = v
        return v


class Code:
    """Turns the tree of one declaration into Python closures that take the variables."""

    def __init__(self, world, owner, gens):
        self.w, self.owner, self.gens = world, owner, gens
        self.sums = {}      # what the loops around this place only add to -> cell of its Sum

    # ---- statements ------------------------------------------------------------------------------------------
    def block(self, n, scope, want=None):
        scope = scope.inner()
        body = [self.at(s, self.statement(s, scope)) for s in n.b_list] if hasattr(n, "b_list") else \
            [self.at(s, self.statement(s, scope)) for s in n.a]
        if n.b is None:
            def run(env):
                for s in body:
                    s(env)
                return UNIT
            return run
        last = self.at(n.b, self.expr(n.b, scope, want))
        if not body:
            return last

        def run_value(env):
            for s in body:
                s(env)
            return last(env)
        return run_value

    @staticmethod
    def at(n, f):
        def run(env):
            try:
                return f(env)
            except Trap as e:
                if e.line is None:
                    e.line = n.line
                raise
            except (TypeError, AttributeError, KeyError, IndexError, ValueError) as e:
                if not hasattr(e, "place"):
                    e.place = n.line
                raise
        return run

    def statement(self, n, scope):
        return getattr(self, "s_" + n.kind)(n, scope)

    def s_do(self, n, scope):
        return self.expr(n.a, scope)

    def s_block(self, n, scope):
        return self.block(n, scope)

    def s_loop(self, n, scope):
        return self.e_loop(n, scope)

    def s_return(self, n, scope):
        return self.expr(n, scope)
    s_break = s_continue = s_return

    def s_assert(self, n, scope):
        f = self.expr(n.a, scope)

        def run(env):
            if not f(env):
                raise Trap("assert failed")
        return run

    def s_let(self, n, scope):
        mut, orelse = n.d
        want = self.w.type_(n.b, self.gens, self.owner) if n.b else None
        if n.c.kind == "mut":
            ref = self.place(n.c.a, scope).ref
            slot = scope.add(n.a.a)

            def run_ref(env):
                env[slot] = ref(env)
            return run_ref
        f = self.expr(n.c, scope, want)
        other = self.block(orelse, scope) if orelse else None
        if n.a.kind == "pbind" and n.a.b is None and not other:
            slot = scope.add(n.a.a)

            def run(env):
                v = f(env)
                if want:
                    v = coerce(v, want)
                elif type(v) is Lit or type(v) is Open:     # 2.6: a `let` is a name for the number, the first line of a `mut` makes it an int
                    v = part(v) if mut else Lit(v)
                env[slot] = v
            return run
        match = self.pattern(n.a, scope)

        def run_pattern(env):
            v = f(env)
            if not match(env, coerce(v, want) if want else v):
                if other is None:
                    raise Mistake("this pattern does not always match")
                other(env)
                raise Mistake("the block after else must leave")
        return run_pattern

    def s_assign(self, n, scope):
        op = n.b[:-1]
        if n.a.kind == "tuple":
            places = [self.place(x, scope) for x in n.a.a]
            f = self.expr(n.c, scope)

            def run_tuple(env):
                vs = f(env)
                refs = [p.ref(env) for p in places]
                for r, v in zip(refs, vs):
                    r.o[r.k] = like(r.o[r.k], v)
            return run_tuple
        p = self.place(n.a, scope)
        factors = [self.expr(n.c.b, scope), self.expr(n.c.c, scope)] if op in ("+", "-") and is_product(n.c) else None
        f = None if factors else self.expr(n.c, scope)
        if not op and id(p) in PARTS:
            cells = PARTS[id(p)]

            def run_part(env):
                v = materialise(f(env), "stored in a part")
                whole, a, b = cells(env)
                if not 0 <= a <= b <= len(whole.d) or len(v.d) != b - a:
                    raise Trap(f"{len(v.d)} elements stored in {a}..{b} of {len(whole.d)}")
                share_all(v.d)
                whole.d[a:b] = [like(x, y) for x, y in zip(whole.d[a:b], v.d)]
            return run_part
        if not op:
            def run(env):
                v = f(env)
                r = p.ref(env)
                old = r.o.get(r.k) if type(r.o) is dict else r.o[r.k]
                r.o[r.k] = v if old is None else like(old, v)
            return run

        slot = self.sums.get(path_of(n.a)) if op in ("+", "-", "*") else None

        def run_op(env):
            if factors:
                a, b = factors[0](env), factors[1](env)
                if slot is not None and env[slot]:
                    env[slot].put(-1 if op == "-" else 1, a, b)
                    return
                r = p.ref(env)
                r.o[r.k] = back(r.o[r.k], contract(op, a, b, r.o[r.k], False))
                return
            v = f(env)
            if slot is not None and env[slot]:
                env[slot].put(-1 if op == "-" else 1, v)
                return
            r = p.ref(env)
            old = r.o[r.k]
            if type(old) is Text:
                p.own(env).b += va.as_bytes(v)
            else:
                r.o[r.k] = back(old, binary(op, old, v))
        return run_op

    def s_while(self, n, scope):
        scope = scope.inner()
        test = self.condition(n.a, scope)
        holds = [self.condition(x, scope) for x in n.d.get("invariants", ())]

        def go_on(env):
            for h in holds:
                if not h(env):
                    raise Trap("invariant of a loop violated")
            return test(env)
        body, bind, whole = self.summing(n, scope, scope, None)
        return whole(self.rounds(n, lambda env: iter(lambda: go_on(env), False), bind, body))

    def summing(self, n, outside, inner, bind):
        """Compiles the body of a loop that adds to variables (6.1): the body, the start of a round, and a function that
        puts the totals around the loop."""
        scan, entries = accum.Scan(n, outside.around), []
        for c in scan.rows:
            free = c in scan.accumulators and outside.find(c.path[0]) is not None
            if c.op in ("+", "*") and (free or c.path in self.sums):
                one = c.op == "+" and c.one is not None and is_product(c.one.c)
                entries.append((c.path, c.op, one, free, self.sums.get(c.path), inner.add(""), self.place(c.place, outside)))
        plain, chain = scan.order == accum.PLACE, scan.order == accum.CHAIN
        if not entries:
            return self.block(n.c, inner), bind, lambda loop: loop
        saved, self.sums = self.sums, {**self.sums, **{e[0]: e[5] for e in entries}}
        body = self.block(n.c, inner)
        self.sums = saved
        slots = [e[5] for e in entries]

        def start(env, x):
            for slot in slots:
                if env[slot]:
                    env[slot].round()
            if bind and x is not HOLE:
                bind(env, x)

        def whole(loop):
            def run(env):
                for _, op, one, free, outer, slot, p in entries:
                    above = env[outer] if outer is not None else None
                    env[slot] = None
                    if above:
                        env[slot] = Sum(above.k, op, True, chain, one, plain)
                    elif free:
                        k = kind(p.peek(env))
                        if k in FLOATS and not plain or k in INTS and op == "+":    # integers: exact in every loop
                            env[slot] = Sum(k, op, False, chain, one, plain)
                try:
                    loop(env)
                except (Jump, Leave):
                    finish(env)
                    raise
                finish(env)
            run.slots = slots
            return run

        def finish(env):
            for _, _, _, _, outer, slot, p in entries:
                s, env[slot] = env[slot], None
                if s and s.nested:
                    if any(s.rounds):
                        k, x = s.total()
                        env[outer].put(1, real(k, x) if k in FLOATS else x if k == "int" else W(k, x))
                elif s:
                    r = p.ref(env)
                    r.o[r.k] = s.store(r.o[r.k])
        return body, start if n.kind == "for" else bind, whole

    def rounds(self, n, source, bind, body):
        label = (n.d or {}).get("label")
        if not contains(n.c, ("break", "continue")):
            if bind is None:
                def plain_while(env):
                    for _ in source(env):
                        body(env)
                return plain_while

            def plain(env):
                for x in source(env):
                    bind(env, x)
                    if x is not HOLE:
                        body(env)
            return plain

        def run(env):
            for x in source(env):
                if bind:
                    bind(env, x)
                if x is HOLE:
                    continue
                try:
                    body(env)
                except Jump as j:
                    if j.label is not None and j.label != label:
                        raise
                    if not j.again:
                        break
        return run

    def s_for(self, n, scope):
        inner, sums = scope.inner(), []
        if n.b.kind == "mut":
            p = self.place(n.b.a, scope)

            def cells(env):
                v = p.own(env)
                if type(v) is not Lst:
                    raise Mistake("for x in mut: not a run")
                return (Ref(v.d, i) for i in range(len(v.d)))
            source = cells
        else:
            f = self.expr(n.b, scope)

            def values_(env):
                v = f(env)
                if not any(env[slot] for slot in sums):
                    return seq(v)
                if not has_positions(v):            # over an Iter the values are added in order
                    for slot in sums:
                        if env[slot]:
                            env[slot].order = True
                return rounds_of(v)
            source = values_
        if n.a.kind == "pbind" and n.a.b is None:
            slot = inner.add(n.a.a)
            inner.runs.add(n.a.a)

            def bind(env, x):
                env[slot] = x
        elif n.a.kind == "pwild":
            def bind(env, x):
                pass
        else:
            match = self.pattern(n.a, inner)
            inner.runs |= set(inner.names)

            def bind(env, x):
                if not match(env, x):
                    raise Mistake("the pattern of a loop must always match")
        body, start, whole = self.summing(n, scope, inner, bind)
        loop = whole(self.rounds(n, source, start, body))
        sums.extend(getattr(loop, "slots", ()))
        return loop

    def s_tlet(self, n, scope):
        inner = scope.inner()
        slots = [(name, inner.add(name)) for name, _ in n.b]
        inner.runs |= set(inner.names)
        sizes = self.sizes(n.c, scope, dict(n.b))
        f = self.expr(n.c, inner)
        slot = scope.add(n.a)

        def run(env):
            dims = sizes(env)
            n_ = tuple(len(dims[name]) for name, _ in slots)
            out = []

            def go(k):
                if k == len(slots):
                    out.append(f(env))
                    return
                for i in dims[slots[k][0]]:
                    env[slots[k][1]] = i
                    go(k + 1)
            go(0)
            env[slot] = Ten(n_, out)
        return run

    def sizes(self, e, scope, names):
        """Ranges of the index names, from the tensors that they index. names: name -> the range that is written, or None."""
        found, written = [], {name: self.expr(x, scope) for name, x in names.items() if x is not None}

        def walk(x):
            if isinstance(x, Node):
                if x.kind == "index" and x.a.kind in ("name", "field"):
                    for i, k in enumerate(x.b):
                        if isinstance(k, Node) and k.kind == "name" and k.a in names and not (x.a.kind == "name" and x.a.a in REDUCE):
                            found.append((k.a, self.place(x.a, scope).peek, i))
                for y in (x.a, x.b, x.c, x.d):
                    walk(y)
            elif isinstance(x, (list, tuple)):
                for y in x:
                    walk(y)
        walk(e)

        def run(env):
            out = {name: f(env) for name, f in written.items()}
            for name, peek, i in found:
                if name not in written:
                    v = peek(env)
                    size = range(v.n[i] if type(v) is Ten else len(v.d))
                    if out.setdefault(name, size) != size:
                        raise Trap(f"ranges of {name} do not agree")
            return out
        return run

    def reduce(self, n, scope):
        """sum[k](e) and the others of 6.4."""
        op, names = n.a.a.a, [x.a for x in n.a.b]
        inner = scope.inner()
        slots = [inner.add(x) for x in names]
        inner.runs |= set(inner.names)
        sizes = self.sizes(n.b[0][1], scope, {x.a: x.b if x.kind == "ranged" else None for x in n.a.b})
        e = n.b[0][1]
        pair = is_product(e)
        parts = [self.expr(e.b, inner), self.expr(e.c, inner)] if pair else [self.expr(e, inner)]
        chain = op in ("sum", "mean") and accum.reduce_in_order(e, names, scope.around)

        def run(env):
            dims = sizes(env)
            out = []

            def go(k):
                if k == len(slots):
                    out.append([f(env) for f in parts])
                    return
                for i in dims[names[k]]:
                    env[slots[k]] = i
                    go(k + 1)
            go(0)
            if op not in ("sum", "mean") or not out:
                return REDUCE[op]([x[0] if len(x) == 1 else binary("*", *x) for x in out])
            kinds = [kind(x) for x in out[0]]
            k = va.common_exact(*kinds) if pair else kinds[0]
            if k in FLOATS:
                rounds = [tuple(float(raw(y)) for y in x) if pair else float(raw(x[0])) for x in out]
                s = real(k, va.add_up(0.0, rounds, k, chain))
            else:
                s = total(x[0] if len(x) == 1 else binary("*", *x) for x in out)
            return s if op == "sum" else binary("/", s, float(len(out)))
        return run

    def place(self, n, scope):
        k = n.kind
        if k == "mut":
            return self.place(n.a, scope)
        if k == "name":
            slot = scope.find(n.a)
            if slot is not None:
                def peek(env):
                    v = env[slot]
                    return v.o[v.k] if type(v) is Ref else v

                def ref(env):
                    v = env[slot]
                    return v if type(v) is Ref else Ref(env, slot)
                return Place(peek, ref)
            if n.a in self.w.consts:
                w, name = self.w, n.a
                return Place(lambda env: w.constant(name), bad(f"{n.a} is a constant"))
        if k == "field" and not self.static_path(n, scope):
            return self.field_place(n, scope)
        if k == "index":
            return self.index_place(n, scope)
        if k == "call" and n.a.kind == "field":
            f = self.call(n, scope, as_place=True)

            def peek_call(env):
                v = f(env)
                return v.o[v.k] if type(v) is Ref else v

            def ref_call(env):
                v = f(env)
                return v if type(v) is Ref else Ref([v], 0)
            return Place(peek_call, ref_call)
        f = self.expr(n, scope)
        return Place(f, lambda env: Ref([f(env)], 0))

    def field_place(self, n, scope):
        base, name = self.place(n.a, scope), n.b

        def number(v):
            if type(v) not in (Obj, SoaV) or name not in v.s.names:
                raise Mistake(f"{kind(v)} has no field {name}")
            return v.s.names.index(name)

        def peek(env):
            v = base.peek(env)
            if type(v) is Obj:
                return v.f[v.s.names.index(name)] if name in v.s.names else number(v)
            if type(v) is tuple:
                return v[int(name)]
            if type(v) is Ten and name == "shape":
                return Lst(list(v.n), ("int",))
            return v.f[number(v)]

        def ref(env):
            v = base.own(env)
            return Ref(v.f, number(v))
        return Place(peek, ref)

    def index_place(self, n, scope):
        base = self.place(n.a, scope)
        if len(n.b) == 1 and n.b[0].kind == "range":
            first, last, closed = n.b[0].a, n.b[0].b, n.b[0].c
            lo = self.bound(first, scope) if first else lambda env, size: 0
            hi = self.bound(last, scope) if last else lambda env, size: size

            def part(env):
                v = base.peek(env)
                if type(v) is Ten:
                    raise Mistake("part of a tensor is not supported here")
                size = length(v)
                a, b = lo(env, size), hi(env, size) + closed
                if not 0 <= a <= b <= size:
                    raise Trap(f"part {a}..{b} of {size}")
                if type(v) is Text:
                    return Text(bytes(v.b[a:b]))
                share_all(v.d[a:b])
                return Lst(v.d[a:b], v.t or (kind(v.d[0]),) if v.d and type(v.d[0]) is not Obj else v.t)

            def cells(env):
                v = base.own(env)
                size = len(v.d)
                return v, lo(env, size), hi(env, size) + closed
            p = Place(part, bad("a part as a place is supported only for methods"))
            PARTS[id(p)] = cells
            KEEP.append(p)
            return p
        if len(n.b) > 1:
            parts = [self.expr(x, scope) for x in n.b]

            def flat(v, env):
                if type(v) is not Ten:
                    raise Mistake("several indices for something that is no tensor")
                at = 0
                for f, size in zip(parts, v.n):
                    i = raw(f(env))
                    if not 0 <= i < size:
                        raise Trap(f"index {i} of a dimension of {size}")
                    at = at * size + i
                return at

            def peek_tensor(env):
                v = base.peek(env)
                return v.d[flat(v, env)]

            def ref_tensor(env):
                v = base.own(env)
                return Ref(v.d, flat(v, env))
            return Place(peek_tensor, ref_tensor)
        at = self.bound(n.b[0], scope)

        def key(v, env):
            if type(v) is MapV:
                k = at(env, None)
                return coerce(k, v.k) if v.k else k
            if type(v) not in (Lst, V, M, Ten):
                raise Mistake(f"index into {kind(v)}")
            size = v.n[0] if type(v) is Ten else len(v.d)
            i = at(env, size)
            if type(i) is not int:
                if kind(i) not in INTS:
                    raise Mistake(f"index with {kind(i)}")
                i = int(raw(i))
            if not 0 <= i < size:
                raise Trap(f"index {i} of {size}")
            return i

        def peek(env):
            v = base.peek(env)
            i = key(v, env)
            if type(v) is Ten and len(v.n) > 1:         # the part with the first index fixed
                size = math.prod(v.n[1:])
                return Ten(v.n[1:], v.d[i * size:(i + 1) * size], v.t)
            x = v.d[i]
            if type(v) is V:
                return real(v.k, x) if v.k in FLOATS else integer(v.k, x)
            return x

        def ref(env):
            v = base.own(env)
            return Ref(v.d, key(v, env))
        return Place(peek, ref)

    def bound(self, n, scope):
        if n.kind == "fromend":
            f = self.expr(n.a, scope)
            return lambda env, size: size - raw(f(env))
        if n.kind == "int":
            i = n.a
            return lambda env, size: i if size is not None else Lit(i)
        f = self.expr(n, scope)
        return lambda env, size: f(env)

    # ---- patterns --------------------------------------------------------------------------------------------
    def pattern(self, n, scope):
        k = n.kind
        if k == "pwild":
            return lambda env, v: True
        if k == "pbind":
            sub = self.pattern(n.b, scope) if n.b else None
            slot = scope.add(n.a)

            def bind(env, v):
                if sub and not sub(env, v):
                    return False
                env[slot] = share(part(v))
                return True
            return bind
        if k == "plit":
            f = self.expr(n.a, scope)
            return lambda env, v: order(v, f(env)) == 0
        if k == "prange":
            lo, hi, closed = self.expr(n.a, scope), self.expr(n.b, scope), n.c

            def between(env, v):
                x = raw(v)
                return raw(lo(env)) <= x and (x <= raw(hi(env)) if closed else x < raw(hi(env)))
            return between
        if k == "por":
            parts = [self.pattern(x, scope) for x in n.a]
            return lambda env, v: any(p(env, v) for p in parts)
        if k == "ptuple":
            parts = [self.pattern(x, scope) for x in n.a]
            return lambda env, v: type(v) is tuple and len(v) == len(parts) and all(p(env, x) for p, x in zip(parts, v))
        if k == "prun":
            front, back = [self.pattern(x, scope) for x in n.a], [self.pattern(x, scope) for x in n.b]
            rest = scope.add(n.c) if isinstance(n.c, str) else None

            def run(env, v):
                d = v.d
                if len(d) < len(front) + len(back) or not n.c and len(d) != len(front):
                    return False
                if rest is not None:
                    env[rest] = Lst(d[len(front):len(d) - len(back)], v.t)
                return all(p(env, x) for p, x in zip(front, d)) and all(p(env, x) for p, x in zip(back, d[len(d) - len(back):]))
            return run
        if k == "pctor":
            name, parts = n.a[-1], [self.pattern(x, scope) for _, x in n.b]
            if name == "Some":
                return lambda env, v: v is not NONE and parts[0](env, v.f[0] if type(v) is SomeV else v)
            if name in ("Ok", "Err"):
                return lambda env, v: v.ok == (name == "Ok") and parts[0](env, v.v)
            names = [x for x, _ in n.b]

            def fields(env, v):
                return v.s.name == name and all(p(env, v.f[i if x is None else v.s.names.index(x)]) for i, (x, p) in enumerate(zip(names, parts)))
            return fields
        raise Mistake(f"pattern {k}")

    def condition(self, n, scope):
        if n.kind == "letcond":
            f, match = self.expr(n.b, scope), self.pattern(n.a, scope)
            return lambda env: match(env, f(env))
        if n.kind == "allof":
            parts = [self.condition(x, scope) for x in n.a]
            return lambda env: all(p(env) for p in parts)
        f = self.expr(n, scope)

        def test(env):
            v = f(env)
            if type(v) is not bool:
                raise Mistake(f"condition of type {kind(v)}")
            return v
        return test

    # ---- expressions -----------------------------------------------------------------------------------------
    def expr(self, n, scope, want=None):
        return getattr(self, "e_" + n.kind)(n, scope, want)

    def e_int(self, n, scope, want=None):
        v = Lit(n.a)
        if n.a > va.MASK64:
            raise Mistake(f"the constant {n.a} does not fit")
        if want and want[0] in NUMBERS:
            v = coerce(v, want)
        return lambda env: v

    def e_float(self, n, scope, want=None):
        v = LitF(n.a)
        return lambda env: v

    def e_char(self, n, scope, want=None):
        v = Ch(n.a, n.a < 128)
        return lambda env: v

    def e_str(self, n, scope, want=None):
        v = n.a
        return lambda env: Text(v)

    def e_bytes(self, n, scope, want=None):
        v = [U8[b] for b in n.a]
        return lambda env: Lst(list(v), ("u8",))

    def e_bool(self, n, scope, want=None):
        v = n.a
        return lambda env: v

    def e_none(self, n, scope, want=None):
        return lambda env: NONE

    def e_ftext(self, n, scope, want=None):
        parts = [p if isinstance(p, bytes) else (self.expr(p[0], scope), p[1]) for p in n.a]

        def run(env):
            out = bytearray()
            for p in parts:
                if type(p) is bytes:
                    out += p
                else:
                    v = p[0](env)
                    out += (show(v) if not p[1] else format(raw(v) if type(v) is not Text else show(v), p[1])).encode()
            return Text(out)
        return run

    def e_name(self, n, scope, want=None):
        name = n.a
        if scope.find(name) is not None or name in self.w.consts:
            peek = self.place(n, scope).peek
            return lambda env: share(peek(env))
        if name in self.w.fns:
            fn = self.w.fns[name]
            v = Fun(lambda *args: fn.call(list(args)))
            return lambda env: v
        if name in CONSTANTS:
            v = CONSTANTS[name]
            return lambda env: v
        raise Mistake(f"unknown name {name}", n.line)

    def e_tuple(self, n, scope, want=None):
        wants = want[1] if want and want[0] == "tuple" and len(want[1]) == len(n.a) else [None] * len(n.a)
        parts = [self.expr(x, scope, y) for x, y in zip(n.a, wants)]
        return lambda env: tuple([f(env) if t else part(f(env)) for f, t in zip(parts, wants)])

    def e_list(self, n, scope, want=None):
        t = want[1] if want and want[0] == "run" else None
        parts = [self.expr(x, scope, t) for x in n.a]

        def run(env):
            d = [f(env) for f in parts]
            if t:
                return Lst([coerce(x, t) for x in d], t)
            kinds = {kind(x) for x in d}
            if len(kinds) > 1 and kinds <= FLOATS | INTS:   # one type for all elements
                k = "f64" if "f64" in kinds else "f32" if "f32" in kinds else "f64" if kinds & FLOATS else None
                typed = kinds - {"lit", "litc", "litf"}
                k = k or (typed.pop() if len(typed) == 1 else "int")
                d = [convert(k, x) for x in d]
            return Lst([part(x) for x in d])
        return run

    def e_repeat(self, n, scope, want=None):
        t = want[1] if want and want[0] == "run" else None
        f, count = self.expr(n.a, scope, t), self.expr(n.b, scope)

        def run(env):
            x, m = f(env), raw(count(env))
            if m < 0:
                raise Trap(f"[x; {m}]")
            x = coerce(x, t) if t else part(x)
            share(x)
            return Lst([x] * m, t)
        return run

    def e_block(self, n, scope, want=None):
        return self.block(n, scope, want)

    def e_if(self, n, scope, want=None):
        inner = scope.inner()
        test = self.condition(n.a, inner)
        then = self.block(n.b, inner, want)
        other = self.expr(n.c, scope, want) if n.c else lambda env: UNIT
        return lambda env: then(env) if test(env) else other(env)

    def e_match(self, n, scope, want=None):
        f = self.expr(n.a, scope)
        arms = []
        for pattern, guard, body in n.b:
            inner = scope.inner()
            arms.append((self.pattern(pattern, inner), self.condition(guard, inner) if guard else None,
                         self.at(body, self.expr(body, inner, want))))

        def run(env):
            v = f(env)
            for match, guard, body in arms:
                if match(env, v) and (guard is None or guard(env)):
                    return body(env)
            raise Mistake(f"no arm for {v!r}")
        return run

    def e_loop(self, n, scope, want=None):
        body, _, whole = self.summing(n, scope, scope.inner(), None)
        return whole(self.rounds(n, lambda env: iter(int, 1), None, body))

    def e_while(self, n, scope, want=None):
        return self.s_while(n, scope)

    def e_for(self, n, scope, want=None):
        return self.s_for(n, scope)

    def e_closure(self, n, scope, want=None):
        inner = scope.inner()
        binds = []
        for pattern, y, mut in n.a:
            if mut and pattern.kind == "pbind":   # |mut s|: the argument is a place
                slot = inner.add(pattern.a)
                binds.append((lambda env, v, slot=slot: env.__setitem__(slot, v), None))
            elif pattern.kind == "pbind" and pattern.b is None:
                slot = inner.add(pattern.a)
                binds.append((lambda env, v, slot=slot: env.__setitem__(slot, v), self.w.type_(y, self.gens, self.owner) if y else None))
            else:
                match = self.pattern(pattern, inner)
                binds.append((match, None))
        inner.runs |= set(inner.names)
        body = self.expr(n.b, inner)
        leaves = contains(n.b, ("return", "try"))
        used, changed = set(), set()
        names_of(n.b, used, changed)
        bound = {x for p in n.a for x in accum.bound_below(p[0])} | accum.bound_below(n.b)
        reads = [scope.find(x) for x in used - changed - bound if scope.find(x) is not None]

        def make(env):
            # What the closure only reads it sees as it was when it was made (2.4)
            seen = [(slot, Ref([share(env[slot].o[env[slot].k])], 0) if type(env[slot]) is Ref else share(env[slot])) for slot in reads]

            def call(*args):
                if len(args) != len(binds):
                    raise Mistake(f"a closure with {len(binds)} parameters gets {len(args)}", n.line)
                now = [env[slot] for slot, _ in seen]
                for slot, v in seen:
                    env[slot] = v
                try:
                    for (bind, t), v in zip(binds, args):
                        bind(env, coerce(v, t) if t else v)
                    return body(env)
                except Leave as e:
                    if not leaves:
                        raise
                    return e.value
                finally:
                    for (slot, _), v in zip(seen, now):
                        env[slot] = v
            return Fun(call)
        return make

    def e_spawn(self, n, scope, want=None):
        body, w = self.expr(n.a, scope), self.w

        def run(env):
            own = list(env)   # a snapshot
            errors = []

            def go():
                try:
                    body(own)
                except Exception as e:
                    errors.append(e)
            t = threading.Thread(target=go)
            w.tasks.append((t, errors))
            t.start()
            return UNIT
        return run

    def e_scope(self, n, scope, want=None):
        return self.block(n.a, scope, want)
    e_region = e_scope

    def e_unary(self, n, scope, want=None):
        f = self.expr(n.b, scope, want if n.a == "-" else None)
        g = negate if n.a == "-" else invert
        if n.a == "!":
            def no(env):
                v = f(env)
                if type(v) not in (bool, M):
                    raise Mistake(f"! of {kind(v)}")
                return invert(v)
            return no
        return lambda env: g(f(env))

    def e_binary(self, n, scope, want=None):
        op, left, right = n.a, is_product(n.b), is_product(n.c)
        if op in ("+", "-") and left != right:
            p, o = (n.b, n.c) if left else (n.c, n.b)
            a, b, c = self.expr(p.b, scope), self.expr(p.c, scope), self.expr(o, scope)
            if left:
                return lambda env: contract(op, a(env), b(env), c(env), True)

            def product_last(env):
                z = c(env)
                return contract(op, a(env), b(env), z, False)
            return product_last
        f, g = self.expr(n.b, scope), self.expr(n.c, scope)
        return lambda env: binary(op, f(env), g(env))

    def e_compare(self, n, scope, want=None):
        chain = n.a
        parts = [self.expr(x, scope) for x in chain[::2]]
        ops = chain[1::2]
        if len(ops) == 1:
            op, f, g = ops[0], parts[0], parts[1]
            return lambda env: compare(op, f(env), g(env))

        def run(env):
            left = parts[0](env)
            for op, f in zip(ops, parts[1:]):
                right = f(env)
                if not compare(op, left, right):
                    return False
                left = right
            return True
        return run

    def e_and(self, n, scope, want=None):
        f, g = self.condition(n.a, scope), self.condition(n.b, scope)
        return lambda env: f(env) and g(env)

    def e_or(self, n, scope, want=None):
        f, g = self.condition(n.a, scope), self.condition(n.b, scope)
        return lambda env: f(env) or g(env)

    def e_is(self, n, scope, want=None):
        f, match = self.expr(n.a, scope), self.pattern(n.b, scope.inner())
        return lambda env: match(env, f(env))

    def e_else(self, n, scope, want=None):
        f, g = self.expr(n.a, scope), self.expr(n.b, scope, want)

        def run(env):
            v = f(env)
            if type(v) is SomeV:
                return v.f[0]
            if v is NONE or type(v) is Res and not v.ok:
                w = g(env)
                return w
            if type(v) is Res:
                return v.v
            raise Mistake(f"?? after {kind(v)}")
        return run

    def e_forall(self, n, scope, want=None):
        inner = scope.inner()
        slot = inner.add(n.b)
        source, f = self.expr(n.c, scope), self.condition(n.d, inner)

        def each(env):
            for x in seq(source(env)):
                env[slot] = x
                yield f(env)
        return (lambda env: all(each(env))) if n.a == "forall" else (lambda env: any(each(env)))

    def e_range(self, n, scope, want=None):
        f, g, closed = self.expr(n.a, scope), self.expr(n.b, scope), n.c
        return lambda env: range(raw(f(env)), raw(g(env)) + closed)

    def e_try(self, n, scope, want=None):
        f = self.expr(n.a, scope)

        def run(env):
            v = f(env)
            if type(v) is Res:
                if v.ok:
                    return v.v
                raise Leave(v)
            if v is NONE:
                raise Leave(v)
            if type(v) is SomeV:
                return v.f[0]
            raise Mistake(f"? after {kind(v)}, which cannot fail")
        return run

    def e_return(self, n, scope, want=None):
        f = self.expr(n.a, scope) if n.a else lambda env: UNIT

        def run(env):
            raise Leave(f(env))
        return run

    def e_break(self, n, scope, want=None):
        label = n.a

        def run(env):
            raise Jump(label, False)
        return run

    def e_continue(self, n, scope, want=None):
        label = n.a

        def run(env):
            raise Jump(label, True)
        return run

    def static_path(self, n, scope):
        """(type or module, name) of a.b when a is no variable."""
        a = n.a
        if a.kind == "inst":
            a = a.a
        if a.kind == "name" and scope.find(a.a) is None and a.a not in self.w.consts:
            name = self.owner if a.a == "Self" else a.a
            if name in TYPES or name in MODULES or name in self.w.structs or SIMD.match(name):
                return name, n.b
        return None

    def e_field(self, n, scope, want=None):
        path = self.static_path(n, scope)
        if path:
            if path not in MEMBERS:
                raise Mistake(f"unknown name {'.'.join(path)}", n.line)
            v = MEMBERS[path]
            return lambda env: v
        peek = self.place(n, scope).peek
        return lambda env: share(peek(env))

    def e_index(self, n, scope, want=None):
        peek = self.place(n, scope).peek
        return lambda env: share(peek(env))

    def e_mut(self, n, scope, want=None):
        p = self.place(n.a, scope)
        return lambda env: p.ref(env)

    # ---- calls -----------------------------------------------------------------------------------------------
    def e_call(self, n, scope, want=None):
        f = self.call(n, scope, want=want)

        def run(env):
            v = f(env)
            return share(v.o[v.k]) if type(v) is Ref else v
        return run

    def call(self, n, scope, want=None, as_place=False):
        a = n.a
        if a.kind == "index" and a.a.kind == "name" and a.a.a in REDUCE and scope.find(a.a.a) is None:
            return self.reduce(n, scope)
        if a.kind == "inst" and a.a.kind == "field":
            size = a.b[0].a if a.b[0].kind == "int" else None
            const = self.w.constant(a.b[0].a) if size is None else size
            return self.method(Node("call", n.line, a.a, n.b), scope, want, [lambda env: raw(const)])
        if a.kind == "inst":
            return self.make(a.a.a, a.b, n, scope)
        if a.kind == "name" and scope.find(a.a) is None:
            if a.a in self.w.fns:
                return self.call_fn(self.w.fns[a.a], n, scope, None)
            if a.a in self.w.structs:
                return self.construct(a.a, n, scope)
            if a.a in FREE:
                f = FREE[a.a]
                args = [self.expr(x, scope) for _, x in n.b]
                return lambda env: f(*[g(env) for g in args])
            raise Mistake(f"unknown function {a.a}", n.line)
        if a.kind == "field":
            path = self.static_path(a, scope)
            if path:
                return self.static(path, a, n, scope)
            return self.method(n, scope, want)
        f = self.expr(a, scope)
        args = [self.expr(x, scope) for _, x in n.b]
        return lambda env: f(env).c(*[g(env) for g in args])

    def call_fn(self, fn, n, scope, receiver):
        """Arguments by position or name."""
        shift = 1 if receiver else 0
        order_ = {}
        for i, (name, x) in enumerate(n.b):
            at = i + shift if name is None else fn.names.index(name)
            gens = ()
            y = fn.node.b[at][1]
            order_[at] = self.expr(x, scope, self.w.type_(y, {g[0] for g in fn.node.d["gens"]}, fn.owner) if y else None)
        slots = [order_.get(i) for i in range(shift, len(fn.names))]
        needs = [fn.names[i + shift] for i, s in enumerate(slots) if s is None and fn.node.b[i + shift][3] is None]
        if needs:
            raise Mistake(f"{fn.name}: missing {needs}", n.line)
        if receiver is None:
            return lambda env: fn.call([s(env) if s else None for s in slots])
        return lambda env, r: fn.call([r] + [s(env) if s else None for s in slots])

    def construct(self, name, n, scope):
        s = self.w.struct(name)
        parts = [None] * len(s.names)
        for i, (field, x) in enumerate(n.b):
            at = i if field is None else s.names.index(field)
            parts[at] = self.expr(x, scope, s.types[at])
        missing = [s.names[i] for i, p in enumerate(parts) if p is None and s.defaults[i] is None]
        if missing:
            raise Mistake(f"{name}: missing {missing}", n.line)
        parts = [p or s.defaults[i] for i, p in enumerate(parts)]
        types = s.types
        return lambda env: hold(Obj(s, [coerce(f(env), t) for f, t in zip(parts, types)]))

    def make(self, name, args, n, scope):
        """List<T>(), Map<K, V>(), Channel<T>(n), Soa<T>()."""
        parts = [self.expr(x, scope) for _, x in n.b]
        types = [self.w.type_(x, self.gens, self.owner) for x in args]
        if name == "List":
            return lambda env: Lst([], types[0])
        if name == "Map":
            return lambda env: MapV(types[0], types[1])
        if name == "Channel":
            return lambda env: Chan(raw(parts[0](env)))
        if name == "Atomic":
            return lambda env: AtomicV(coerce(parts[0](env), types[0]))
        if name == "Soa":
            s = self.w.struct(types[0][1])
            return lambda env: SoaV(s, [Lst([], t) for t in s.types])
        raise Mistake(f"{name}<…>()", n.line)

    def static(self, path, a, n, scope):
        name, member = path
        if (name, member) in va.USER:
            return self.call_fn(va.USER[path][0], n, scope, None)
        args = [self.expr(x, scope) for _, x in n.b]
        if path == ("env", "args"):
            w = self.w
            return lambda env: Lst([Text(x.encode()) for x in w.args])
        if member == "with_capacity":
            if name == "String":
                return lambda env: Text(bytearray())
            if a.a.kind == "inst":
                return self.make(name, a.a.b, Node("call", n.line, None, []), scope)
        if path == ("Tensor", "zeros") and a.a.kind == "inst":
            t = self.w.type_(a.a.b[0], self.gens, self.owner)
            return lambda env: zeros_of(t, [raw(x) for x in args[0](env).d])
        if path == ("task", "yield_now"):
            import time
            return lambda env: time.sleep(0)
        m = SIMD.match(name)
        if m:
            k, size = {"i64": "int"}.get(m[1] + m[2], m[1] + m[2]), int(m[3])
            if member == "splat":
                return lambda env: V(k, va.lanes(convert(k, args[0](env)), k, size))
            if member == "from":
                return lambda env: from_run(k, size, args[0](env))
            if member == "load":
                return lambda env: load(Load(args[0](env), raw(args[1](env))), k, size)
            if member == "from_bits":
                return lambda env: va.bits_of((k, size), args[0](env))
        if path in STATIC:
            f = STATIC[path]
            return lambda env: f(*[g(env) for g in args])
        raise Mistake(f"unknown function {name}.{member}", n.line)

    def method(self, n, scope, want, first=()):
        name = n.a.b
        p = self.place(n.a.a, scope)
        parts = PARTS.get(id(p))
        user = {}   # everything is compiled now: a closure among the arguments needs its variables in the frame
        for (_, member), fns in va.USER.items():
            if member == name:
                for fn in fns:
                    try:
                        user[fn] = self.call_fn(fn, n, scope, True)
                    except (Mistake, IndexError, ValueError):
                        pass   # another function with the same name
        wants = [want] + [None] * len(n.b) if name == "fold" and want and want[0] in NUMBERS else [None] * len(n.b)
        args = [*first, *(self.expr(x, scope, t) for (_, x), t in zip(n.b, wants))]

        def run(env):
            v = p.peek(env)
            t = type(v)
            if t is Obj and (v.s.name, name) in va.USER:
                fn = va.USER[(v.s.name, name)][0]
                if fn not in user:
                    raise Mistake(f"the arguments do not fit {fn.name}")
                if not fn.self_mut:
                    return user[fn](env, share(v))
                place = p.ref(env)
                out = user[fn](env, place)
                hold(place.o[place.k])
                return out
            if t is Obj and name in v.s.names:   # a field that holds a function
                return v.f[v.s.names.index(name)].c(*[g(env) for g in args])
            change = CHANGE.get(t, {}).get(name)
            if change:
                if parts:
                    whole, a, b = parts(env)
                    part = Lst(whole.d[a:b], whole.t)
                    out = change(part, *[g(env) for g in args])
                    if len(part.d) != b - a:
                        raise Mistake(f"{name} changes the length of a part")
                    whole.d[a:b] = part.d
                    return out
                values_ = [g(env) for g in args]
                return change(p.own(env), *values_)
            read = READ.get(t, {}).get(name)
            if read is None:
                raise Mistake(f"{v.s.name if t is Obj else kind(v)} has no {name}")
            return read(v, *[g(env) for g in args])
        return run


def from_run(k, size, xs):
    if len(xs.d) != size:
        raise Mistake(f"{k}x{size} from {len(xs.d)} elements")
    return V(k, [raw(convert(k, x)) for x in xs.d])


PARTS, KEEP = {}, []
REDUCE = {"sum": total, "mean": total, "max": lambda xs: best(xs, lambda a, b: wins(a, b, 1)).f[0],
          "min": lambda xs: best(xs, lambda a, b: wins(a, b, -1)).f[0]}
PRELUDE = Path(__file__).resolve().parent / "prelude.rush"


def run_program(path, args):
    """Text that the program prints; raises Trap."""
    world = World()
    world.args = args
    va.USER.clear()
    OUT.clear()
    source = Path(path).read_text()
    if "Vec3" in source:
        world.add(parse(PRELUDE.read_text(), "prelude")[0])
    world.add(parse(source, Path(path).name)[0])
    result = world.fns["main"].call([])
    for task, errors in world.tasks:
        task.join()
        if errors:
            raise errors[0]
    if type(result) is Res and not result.ok:
        raise Trap(f"main gives an error: {result.v!r}")
    return "\n".join(OUT)


def in_thread(path, args):
    out = []

    def go():
        try:
            out.append(run_program(path, args))
        except Exception as e:
            out.append(e)
    sys.setrecursionlimit(1_000_000)
    threading.stack_size(512 << 20)
    t = threading.Thread(target=go)
    threading.stack_size(0)
    t.start()
    t.join()
    return out[0]


def explain(path, e):
    name = Path(path).name
    if isinstance(e, Trap):
        return f"{name}:{e.line}: {type(e).__name__.lower()}: {e.text}"
    if isinstance(e, SyntaxProblem):
        return str(e)
    return f"{name}:{getattr(e, 'place', '?')}: {type(e).__name__}: {e}"


if __name__ == "__main__":
    words = sys.argv[1:]
    notes = "--notes" in words
    words = [w for w in words if w != "--notes"]
    import workers
    workers.processor_time(600, 610)        # a program without end does not run for ever
    result = in_thread(words[0], words[1:])
    if isinstance(result, Exception):
        print(explain(words[0], result), file=sys.stderr)
        if not isinstance(result, (Trap, SyntaxProblem)):
            import traceback
            traceback.print_exception(result)
        sys.exit(1)
    print(result)
    if notes:
        for text, count in va.NOTES.items():
            print(f"  note: {text} ({count} times)", file=sys.stderr)
