"""The library as far as the tests use it (spec 2.1 to 2.5, 5.3, 6, 9.3), plus exhaustiveness and formats.

Where the specification is silent the model records it with `ask` and goes on with the reading that is recommended in
the list of questions, so that a test never depends on such a place without saying so.
"""
import functools
import itertools
import math
import os
import re
import struct
import threading
from fractions import Fraction
import api
from lexer import Ask, Reject
from parser import N
from sums import add_up, fma, in_order, round_to
from tens import Tensors
from values import *
import values as V

PRELUDE = """
enum ErrorKind {
    Other, NotFound, Denied, Exists, Timeout, Cancelled, Closed, Format, TooBig, Unsupported, NotAFile, NotAFolder, NotEmpty, BadName, NoSpace
    Refused, Unreachable, NotTrusted, Status(int), Trap
}
enum Value { Nothing, Bool(bool), Int(int), Float(f64), Text(str), Bytes(List<u8>), Json(str), Html(str) }
struct Template { parts: List<str>, names: List<str>, values: List<Value> }
trait Packed {
    fn block() -> int
    fn pack(xs: [f32]) -> Self
    fn get(self, i: int) -> f32
}
struct Vec2 { x: f32, y: f32 }
struct Vec3 { x: f32, y: f32, z: f32 }
struct Vec4 { x: f32, y: f32, z: f32, w: f32 }
impl Vec2 { fn dot(self, o: Vec2) -> f32 { self.x * o.x + self.y * o.y } }
impl Vec3 {
    fn dot(self, o: Vec3) -> f32 { self.x * o.x + self.y * o.y + self.z * o.z }
    fn cross(self, o: Vec3) -> Vec3 {
        Vec3(self.y * o.z - self.z * o.y, self.z * o.x - self.x * o.z, self.x * o.y - self.y * o.x)
    }
}
impl Add for Vec2 { fn add(self, o: Vec2) -> Vec2 { Vec2(self.x + o.x, self.y + o.y) } }
impl Sub for Vec2 { fn sub(self, o: Vec2) -> Vec2 { Vec2(self.x - o.x, self.y - o.y) } }
impl Mul for Vec2 { fn mul(self, k: f32) -> Vec2 { Vec2(self.x * k, self.y * k) } }
impl Neg for Vec2 { fn neg(self) -> Vec2 { Vec2(-self.x, -self.y) } }
impl Add for Vec3 { fn add(self, o: Vec3) -> Vec3 { Vec3(self.x + o.x, self.y + o.y, self.z + o.z) } }
impl Sub for Vec3 { fn sub(self, o: Vec3) -> Vec3 { Vec3(self.x - o.x, self.y - o.y, self.z - o.z) } }
impl Mul for Vec3 { fn mul(self, k: f32) -> Vec3 { Vec3(self.x * k, self.y * k, self.z * k) } }
impl Neg for Vec3 { fn neg(self) -> Vec3 { Vec3(-self.x, -self.y, -self.z) } }
"""

CHAIN = {"map", "filter", "filter_map", "flat_map", "zip", "enumerate", "rev", "step", "skip", "take", "skip_while", "take_while",
         "windows", "chunks", "array_chunks", "inspect", "scan", "chain", "dedup"}
ENDS = {"sum", "product", "min", "max", "min_by", "max_by", "min_by_key", "max_by_key", "mean", "count", "any", "all", "find", "position",
        "fold", "reduce", "last", "nth", "first", "collect", "join", "for_each", "group_by", "partition", "to_map", "sorted", "sorted_by",
        "sorted_by_key", "unzip", "sum_strict", "sum_exact", "dot", "norm2"}
INTM = {"abs", "min", "max", "clamp", "pow", "sign", "ilog2", "count_ones", "leading_zeros", "trailing_zeros", "rotl", "rotr", "swap_bytes",
        "abs_diff", "is_power_of_two", "next_power_of_two", "div_floor", "div_ceil", "mod", "rem_euclid", "gcd", "to_le_bytes", "to_be_bytes"}
FLTM = {"abs", "min", "max", "clamp", "pow", "sign", "round_even"} | api.FLOAT_ONLY - {"round_ties_even"}
CHARM = {"is_digit", "is_alphabetic", "is_alphanumeric", "is_whitespace", "is_punctuation", "is_upper", "is_lower", "upper", "lower",
         "digit"}
STRM = {"len", "trim", "trim_start", "trim_end", "split", "split_once", "rsplit_once", "lines", "words", "chars", "bytes", "find", "rfind", "contains",
        "starts_with", "ends_with", "strip_prefix", "strip_suffix", "replace", "repeat", "upper", "lower", "is_empty", "cut", "byte"}
RUNM = {"len", "is_empty", "first", "last", "get", "contains", "find", "position", "binary_search", "split", "chunks", "windows", "reverse",
        "rotate", "fill", "copy_from", "swap", "sort", "sort_by", "sort_by_key", "starts_with", "join", "concat", "get_two",
        "lower_bound", "upper_bound", "partition_point", "remainder", "is_sorted"}
LISTM = {"push", "pop", "insert", "remove", "swap_remove", "truncate", "clear", "extend", "retain", "reserve", "resize"}
OPTM = {"is_some", "is_none", "unwrap", "expect", "map", "and_then", "filter", "ok_or", "take"}
RESM = {"is_ok", "is_err", "unwrap", "expect", "map", "map_err", "ok", "ignore", "err", "context", "and_then"}
MAPM = {"get", "entry", "insert", "remove", "contains", "keys", "values", "len", "is_empty", "clear"}
DEQM = {"push_back", "push_front", "pop_back", "pop_front", "front", "back", "len", "is_empty", "clear", "get", "contains"}
HEAPM = {"push", "pop", "peek", "len", "is_empty", "clear"}


class FieldD:
    """What fields_of<T>() and variants_of<T>() give (7.1). k: field (of a structure), item (of a tuple), part (of a variant), variant."""

    def __init__(self, k, d, i, t):
        self.k, self.d, self.i, self.t = k, d, i, t


class Stop(Exception):
    """Ends the threads of the model after the program has ended."""


PACK = {"f32": "<f", "f64": "<d", "f16": "<e"}


def float_bits(x, t):
    """The bits of a float; a bf16 is the upper half of an f32"""
    if t == "bf16":
        return int.from_bytes(struct.pack("<f", x), "little") >> 16
    return int.from_bytes(struct.pack(PACK[t], x), "little")


def bits_float(b, t):
    if t == "bf16":
        return struct.unpack("<f", (b << 16).to_bytes(4, "little"))[0]
    return struct.unpack(PACK[t], b.to_bytes({"f32": 4, "f64": 8, "f16": 2}[t], "little"))[0]


class Lib(Tensors):
    def __init__(self, m):
        self.m = m
        self.tasks = [None]         # all tasks that have not ended, the first one is the program itself
        self.me = threading.local()
        self.main = Shared("Task", go=threading.Event(), cond=None, done=False, v=None, exc=None, line=0, seen=False, poison=None)
        self.cur = self.main
        self.tasks = [self.main]
        self.dead = False

    # ---- which types have which methods
    def has(self, v, name):
        if name in ("copy", "to_string", "cmp"):
            return True
        if isinstance(v, (StructV, EnumV)):
            return False
        a = self.declared(v)
        if a is None:
            return isinstance(v, (OrdV, FieldD))
        return name in a or not self.m.strict and self.known(v, name) in a

    def before_traits(self, v, name):
        """2.4: the functions of the type and of its view come before those of traits, those of the chain over a container and
        the other names behind them."""
        o = [x for x in self.owners(v) if x != "Chain" or isinstance(v, (IterV, RangeV))]
        a = api.declared(o) if o and all(x in api.API or x in ("Num", "Int", "Float", "[]") for x in o) else None
        return self.has(v, name) and (a is None or name in a or name in api.EVERY)

    odds = []

    def odd(self, line, what):
        """A use that spec/api does not declare although chapter 2.5 speaks of it."""
        if (line, what) not in self.odds:
            self.odds.append((line, what))

    def owners(self, v):
        """The owners of functions in spec/api that a value has."""
        if isinstance(v, Int):
            return ["Num", "Int"] + (["u8"] if v.t == "u8" else ["u64"] if v.t == "u64" else [])
        if isinstance(v, Flt):
            return ["Num", "Float"]
        if isinstance(v, Char):
            return ["char"]
        if isinstance(v, Str):
            return ["str", "String", "Writer"] if v.t == "String" else ["str"]
        if isinstance(v, ListV):
            return (["List"] if v.k == "List" else []) + ["[]", "Chain"]
        if isinstance(v, (OptV, ResV)):
            return ["Option" if isinstance(v, OptV) else "Result"]
        if isinstance(v, MapV):
            return ["Map", "Chain"] if v.k == "Map" else ["SortedMap", "Map", "Chain"]
        if isinstance(v, SetV):
            return ["Set", "Chain"] if v.k == "Set" else ["SortedSet", "Set", "Chain"]
        if isinstance(v, DequeV):
            return ["Deque", "Chain"]
        if isinstance(v, HeapV):
            return [v.order]
        if isinstance(v, PoolV):
            return ["Pool"]
        if isinstance(v, (IterV, RangeV)):
            return ["Chain"]
        if isinstance(v, ErrorV):
            return ["Error"]
        if isinstance(v, SimdV):
            return ["Mask"] if v.t == "bool" else ["simd", "Num", "Float" if v.t in FLOATS else "Int"]
        if isinstance(v, DurV):
            return ["Duration"]
        if isinstance(v, OrdV):
            return ["Ordering"]
        if isinstance(v, Shared):
            return [v.k]
        return []

    def declared(self, v):
        """The names of the functions that spec/api/0-core.rush declares for a value; the chain functions stand for every
        sequence (2.5). None: another type."""
        if isinstance(v, TensorV):
            return api.TENSOR | self.number_methods(v.items[0]) if v.items else api.TENSOR
        k = (v.__class__, getattr(v, "t", None) if v.__class__ in (Int, Str, SimdV) else getattr(v, "k", None) if v.__class__ is not HeapV else v.order)
        if k not in self.names_of:
            self.names_of[k] = self.names_declared(v)
        return self.names_of[k]

    names_of = {}

    def names_declared(self, v):
        o = self.owners(v)
        if not o or isinstance(v, Shared) and v.k not in api.API or isinstance(v, SimdV):
            return None
        a = api.declared(o)
        if isinstance(v, (MapV, SetV, DequeV, HeapV, PoolV)):
            a = a | api.EVERY
        if isinstance(v, IterV):
            a = a | {"next", "peek", "len"}
        if isinstance(v, RangeV):
            a = a | {"contains", "len", "is_empty"}
        return a

    def known(self, v, name):
        """The declared name behind one of the other names of spec/api/aliases.txt, or an older name of the model."""
        if isinstance(v, Char) and name == "len":
            return "len_utf8"
        return api.canonical(self.owners(v) + (["Tensor"] if isinstance(v, TensorV) else []), name) or api.OLDER.get(name) or name

    def inner(self, v, name):
        """The name under which the model knows the function."""
        t = api.INT if isinstance(v, Int) else api.FLT if isinstance(v, Flt) else api.CHAR if isinstance(v, Char) else api.STR if isinstance(v, Str) else \
            api.RUN if isinstance(v, ListV) else api.CHAIN if isinstance(v, (IterV, RangeV, MapV, SetV, DequeV)) else api.POOL if isinstance(v, PoolV) else \
            api.TENS if isinstance(v, TensorV) else {"Task": api.TASK, "Mutex": api.MUTEX, "Atomic": api.ATOMIC}.get(v.k, {}) if isinstance(v, Shared) else {}
        if isinstance(v, Int) and v.t == "u8" and name in api.CHAR:
            t = api.CHAR
        return t.get(name, name)

    # ---- exhaustiveness: usefulness by columns (Maranget)
    def alts(self, p):
        return [y for x in p.items for y in self.alts(x)] if p.k == "por" else [p]

    def norm(self, p, t):
        """("_",) | ("c", constructor, parts) | ("r", low, high) | ("l", key) | ("s", front, back, open)"""
        k = p.k
        if k == "pwild":
            return ("_",)
        if k == "pname":
            if p.sub is not None:
                return self.norm(p.sub, t)
            if isinstance(t, tuple) and t[0] == "adt" and t[1].k == "enum" and not p.mut and any(x.name == p.name for x in t[1].variants):
                return ("c", p.name, [])
            return ("_",)
        if k == "por":
            return ("or", [self.norm(x, t) for x in p.items])
        if k == "plit":
            if p.e.k == "none":
                return ("c", "None", [])
            v = self.constant(p.e)
            if v is True or v is False:
                return ("c", v, [])
            if isinstance(v, (Int, Char)):
                return ("r", num(v), num(v))
            return ("l", v.b if isinstance(v, Str) else v.v)
        if k == "prange":
            a, b = (num(self.constant(x)) if x is not None else None for x in (p.a, p.b))
            a, b = a if a is not None else -1 << 70, b if b is not None else 1 << 70
            return ("r", a, b if p.incl else b - 1)
        if k == "ptup":
            return ("c", "()", list(p.items))
        if k == "prun":
            return ("s", list(p.front), list(p.back), p.dots)
        if k == "pctor":
            name = p.path[-1]
            if name in ("Some", "Ok", "Err") and len(p.path) == 1:
                return ("c", name, [p.items[0][1]] if p.items else [N("pwild", None)])
            fs = []
            if isinstance(t, tuple) and t[0] == "adt":
                fs = t[1].fields if t[1].k == "struct" else next((x.fields for x in t[1].variants if x.name == name), [])
            out = [N("pwild", None) for _ in fs]
            for i, (nm, q) in enumerate(p.items or []):
                if nm is not None:
                    i = next((j for j, f in enumerate(fs) if f.name == nm), None)
                if i is not None and i < len(out):
                    out[i] = q
            return ("c", name if t is None or t[1].k == "enum" else "struct", out)
        raise Exception("pattern " + k)

    def vector(self, v, name, n, env):
        """Functions of vectors (6.2), with the names of spec/api."""
        m, line = self.m, n.line
        if name == "narrow_saturating":
            return self.narrow_sat(v, m.ev(n.args[0].e, env), line)
        if name == "dot4":                                         # a + the products of b and c, four bytes to a lane
            b, c = (m.ev(x.e, env) for x in n.args)
            if v.t not in ("i32", "u32") or b.t != c.t or b.t not in ("i8", "u8") or (v.t == "u32") != (b.t == "u8") or len(b.items) != 4 * len(v.items):
                raise Reject("E03", line, n.col, "dot4 needs i32 with i8 or u32 with u8, four bytes to a lane")
            out = [x.v + sum(b.items[4 * i + j].v * c.items[4 * i + j].v for j in range(4)) for i, x in enumerate(v.items)]
            if any(not fits(x, v.t) for x in out):
                m.ask(line, "dot4 that does not fit")
            return SimdV([Int(((x + 2 ** 31) % 2 ** 32 - 2 ** 31) if v.t == "i32" else x % 2 ** 32, v.t) for x in out], v.t)
        if name == "table" and v.t != "u8":
            raise Reject("E03", line, n.col, "table_lookup is for bytes")
        return self.simd_method(v, name, n, env)

    def constant(self, e):
        from interp import Env, Frame
        return self.m.ev(e, Env(None, Frame(None, self.m.root, {})))

    def ctors(self, t, heads):
        """The constructors of a type, with the types of their parts; heads: the normalised patterns of the column."""
        if all(h[0] == "_" for h in heads):
            return [("_", [])]
        m = self.m
        kinds = {h[0] for h in heads}
        if isinstance(t, tuple) and t[0] == "opt" or t is None and any(h[0] == "c" and h[1] in ("Some", "None") for h in heads):
            return [("Some", [t[1] if t else None]), ("None", [])]
        if isinstance(t, tuple) and t[0] == "res":
            return [("Ok", [t[1]]), ("Err", [t[2]])]
        if t == "bool":
            return [(True, []), (False, [])]
        if isinstance(t, tuple) and t[0] == "tup":
            return [("()", list(t[1]))]
        if isinstance(t, tuple) and t[0] == "adt":
            from interp import Frame
            d = t[1]
            fr = Frame(None, d.mod, dict(zip([g.name for g in d.gens], t[2])), t)
            if d.k == "struct":
                return [("struct", [m.ty(f.ty, fr) for f in d.fields])]
            return [(x.name, [m.ty(f.ty, fr) for f in x.fields]) for x in d.variants]
        if "r" in kinds:
            a, b = (lo(t), hi(t)) if t in INTS else (0, 0x10FFFF) if t == "char" else (lo("int"), hi("int"))
            cut = {a, b + 1}
            for h in heads:
                if h[0] == "r":
                    cut |= {max(a, min(b + 1, h[1])), max(a, min(b + 1, h[2] + 1))}
            cs = sorted(cut)
            return [(("r", x, y - 1), []) for x, y in zip(cs, cs[1:])]
        if "l" in kinds:
            return [(("l", h[1]), []) for h in heads if h[0] == "l"] + [("other", [])]
        if "s" in kinds:
            el = t[1] if isinstance(t, tuple) else None
            k = t[2] if isinstance(t, tuple) and t[0] == "arr" else None
            k = k[1] if isinstance(k, tuple) and k[0] == "num" else k
            if isinstance(k, int):
                return [(("s", k, False), [el] * k)]                               # [T; N] has one length
            n = max(len(h[1]) + len(h[2]) for h in heads if h[0] == "s") + 1
            return [(("s", i, i == n), [el] * i) for i in range(n + 1)]
        raise Exception("no constructors for %s" % (t,))

    def spec(self, h, c, n):
        """The parts of the pattern h under the constructor c, or None when it does not fit."""
        wild = [N("pwild", None) for _ in range(n)]
        if h[0] == "_":
            return wild
        if h[0] == "c":
            return h[2] if h[1] == c else None
        if h[0] == "r":
            return [] if isinstance(c, tuple) and h[1] <= c[1] and c[2] <= h[2] else None
        if h[0] == "l":
            return [] if c == h else None
        if h[0] == "s":
            a, b = len(h[1]), len(h[2])
            i, more = c[1], c[2]
            if h[3]:
                return h[1] + [N("pwild", None) for _ in range(i - a - b)] + h[2] if i >= a + b else None
            return h[1] if i == a and not more else None
        return None

    def missing(self, rows, types):
        """[] when the rows of patterns cover every value of the types, otherwise witnesses as lists of texts."""
        if not types:
            return [] if rows else [[]]
        t = types[0]
        rs = []
        for r in rows:
            for q in self.alts(r[0]):
                h = self.norm(q, t)
                for h2 in (h[1] if h[0] == "or" else [h]):
                    rs.append((h2, r[1:]))
        out = []
        for c, parts in self.ctors(t, [h for h, _ in rs]):
            sub = []
            for h, rest in rs:
                s = self.spec(h, c, len(parts))
                if s is not None:
                    sub.append(s + rest)
            for w in self.missing(sub, parts + types[1:]):
                a, b = w[:len(parts)], w[len(parts):]
                out.append([self.shape(c, a)] + b)
                if len(out) >= 6:
                    return out
        return out

    def shape(self, c, a):
        if c is True or c is False:
            return "true" if c else "false"
        if isinstance(c, tuple):
            if c[0] == "r":
                return str(c[1]) if c[1] == c[2] else "%d..=%d" % (c[1], c[2])
            if c[0] == "s":
                return "[" + ", ".join(a) + (", .." if c[2] else "") + "]"
            return "_"
        if c in ("_", "other"):
            return "_"
        if c == "()":
            return "(" + ", ".join(a) + ")"
        return c + ("(" + ", ".join(a) + ")" if a else "")

    # ---- walking over things
    def places(self, n, env):
        """The elements of `for p in mut X` as places."""
        from interp import EntryP, IdxP, Place, TmpP
        m = self.m
        if n.k == "call" and n.f.k in ("field", "inst"):
            f = n.f.e if n.f.k == "inst" else n.f
            name = {"step": "step_by"}.get(f.name, f.name) if f.k == "field" else None
            if name in ("enumerate", "rev", "skip", "take", "step_by", "filter", "zip"):
                xs = self.places(f.e, env)
                if name == "enumerate":
                    return [(Int(i, "int"), x) for i, x in enumerate(xs)]
                if name == "rev":
                    return xs[::-1]
                if name == "zip":
                    ys = self.iterate(copyv(m.settle(m.ev(n.args[0].e, env), n.line)), n.line)
                    return list(zip(xs, ys))
                if name == "filter":
                    g = self.fun(n, 0, env)
                    see = lambda x: TupV([see(y) for y in x]) if isinstance(x, tuple) else copyv(x.get()) if isinstance(x, Place) else x
                    return [x for x in xs if self.test(g, see(x))]
                k = self.num_arg(n, 0, env)
                if k < (1 if name == "step_by" else 0):
                    raise Trap(8 if name == "step_by" else 13, n.line, "%s(%d)" % (name, k))
                return xs[k:] if name == "skip" else xs[:k] if name == "take" else xs[::k]
            if name == "array_chunks" and n.f.k == "inst":
                p = m.place(f.e, env)
                m.need_mut(p, f)
                v, k = p.get(), m.ty_in(n.f.types[0], env)[1]
                return [TmpP(ListV(SliceView(v.items, i, i + k), v.t, "mrun")) for i in range(0, len(v.items) - k + 1, k)]
        if n.k == "call" and n.f.k == "field" and n.f.name in ("chunks",):
            p = m.place(n.f.e, env)
            m.need_mut(p, n.f)
            v = p.get()
            k = self.num_arg(n, 0, env)
            if k < 1:
                raise Trap(8, n.line, "chunks(%d)" % k)
            return [TmpP(ListV(SliceView(v.items, i, min(i + k, len(v.items))), v.t, "mrun")) for i in range(0, len(v.items), k)]
        p = m.place(n, env)
        m.need_mut(p, n)
        v = p.get()
        if isinstance(v, (ListV, DequeV)):
            return [IdxP(p, [Int(i, "int")], n.line, m) for i in range(len(v.items))]
        if isinstance(v, MapV):
            return [(copyv(k), EntryP(p, k, n.line)) for k, _ in v.pairs()]
        raise Reject("E0", n.line, n.col, "the elements of %s do not change in place" % say(typeof(v)))

    def as_run(self, v):
        """A tensor of one dimension is a run (2.6)."""
        return ListV(v.items, v.t, "mrun") if isinstance(v, TensorV) and len(v.shape) == 1 else v

    def iterate(self, v, line, snapshot=False):
        m = self.m
        v = self.as_run(v)
        if isinstance(v, RangeV):
            if v.b is None:
                return (Int(i, v.t) for i in itertools.count(v.a))
            return (Int(i, v.t) for i in range(v.a, v.b))
        if isinstance(v, (ListV, DequeV)):
            return iter(list(v.items))
        if isinstance(v, IterV):
            it = v.make()
            for _ in range(v.pos):
                next(it, None)
            return it
        if isinstance(v, MapV):
            return iter([TupV([copyv(a), copyv(b)]) for a, b in v.pairs()])
        if isinstance(v, SetV):
            return iter(v.members())
        if isinstance(v, Shared) and v.k == "Channel":
            return self.drain(v, line)
        if isinstance(v, (StructV, EnumV)):
            for tr in ("Iter", "Seq"):
                if m.has_trait(typeof(v), tr):
                    return self.own_iter(copyv(v), tr, line)
        if isinstance(v, Str):
            raise Reject("E03", line, 0, "a text is no sequence; write .chars() or .bytes()")
        raise Reject("E03", line, 0, "%s is no sequence" % say(typeof(v)))

    def own_iter(self, v, tr, line):
        from interp import TmpP
        m = self.m
        if tr == "Iter":
            p = TmpP(v)
            f, sub = m.method(typeof(v), "next", line)
            while True:
                r = m.call_fn(f, [], line, slf=p, sub=dict(sub), selft=typeof(v))
                if not r.some:
                    return
                yield r.v
        f, sub = m.method(typeof(v), "len", line)
        g, sub2 = m.method(typeof(v), "at", line)
        n = m.call_fn(f, [], line, slf=v, sub=dict(sub), selft=typeof(v)).v
        for i in range(n):
            yield m.call_fn(g, [Int(i, "int")], line, slf=v, sub=dict(sub2), selft=typeof(v))

    def seq(self, v, line):
        """Has the source known positions (Seq)? True for runs, ranges and maps over them, None where the text does not say it."""
        if isinstance(v, (ListV, RangeV)):
            return True
        if isinstance(v, IterV):
            return getattr(v.make, "seq", False) and v.pos == 0
        if isinstance(v, (StructV, EnumV)):
            return self.m.has_trait(typeof(v), "Seq")
        return None if isinstance(v, (MapV, SetV, DequeV)) else False

    def rounds_of(self, v, line):
        """The elements for a reduction, with a HOLE where a filter leaves one out; and whether they have positions (6.1)."""
        v = self.as_run(v)
        if isinstance(v, IterV) and v.pos == 0 and getattr(v.make, "holes", None):
            return v.make.holes(), True
        return self.iterate(v, line), self.seq(v, line)

    # ---- arguments
    def args(self, n, env, names):
        """The arguments of a library function by position or name: a list of nodes, None where one is missing."""
        out = [None] * len(names)
        for i, a in enumerate(n.args):
            if a.name is not None:
                if a.name not in names:
                    raise Ask(a.line, "a library function with an argument named %s" % a.name)
                i = names.index(a.name)
            if i >= len(names):
                raise Reject("E03", a.line, a.col, "too many arguments")
            out[i] = a.e
        return out

    def num_arg(self, n, i, env, t="int"):
        if i >= len(n.args):
            raise Reject("E03", n.line, n.col, "an argument is missing")
        e = n.args[i].e
        return self.m.conv(self.m.ev(e, env, t), t, e.line, e.col, e).v

    def arg(self, n, i, env, want=None):
        if i >= len(n.args):
            raise Reject("E03", n.line, n.col, "an argument is missing")
        e = n.args[i].e
        v = self.m.own(e, env, want)
        return self.m.settle(v, e.line)

    def fun(self, n, i, env):
        """The argument i as a Python function; results that are constants get their type."""
        m = self.m
        if i >= len(n.args):
            raise Reject("E03", n.line, n.col, "an argument is missing")
        fv = m.ev(n.args[i].e, env)
        if not isinstance(fv, (Clos, FnRef, PyFn)):
            raise Reject("E03", n.args[i].e.line, n.args[i].e.col, "a closure or function is wanted, found %s" % say(typeof(fv)))
        line = n.args[i].e.line

        def call(*xs):
            return copyv(m.settle(m.call_value(fv, [copyv(x) for x in xs], line), line))
        return call

    def test(self, f, *xs):
        r = f(*xs)
        if r is not True and r is not False:
            raise Reject("E03", 0, 0, "the closure must give a bool, found %s" % say(typeof(r)))
        return r

    def before(self, r, line):
        """What the closure of a `_by` answered: does a come before b (2.5)?"""
        if r is True or r is False:
            return r
        if isinstance(r, OrdV):
            return r.v < 0
        if isinstance(r, (Int, Flt)):
            return r.v < 0
        raise Reject("E03", line, 0, "the closure answers with a bool, an Ordering or a number, found %s" % say(typeof(r)))

    # ---- formats
    FMT = re.compile(r"^(?:(.)?([<>^]))?(\+)?(#)?(0)?(\d+|\{\w+\})?(?:\.(\d+|\{\w+\}))?([xXboe?])?([fds])?$", re.S)

    def format(self, v, fmt, line, env):
        m = self.m
        g = self.FMT.match(fmt)
        if not g:
            raise Reject("E01", line, 0, "the format %s is not known" % fmt)
        fill, side, plus, alt, zero, width, digits, kind, tail = g.groups()

        def size(x):
            if x is None or x.isdigit():
                return x and int(x)
            c = env.find(x[1:-1])
            if c is None:
                raise Reject("E02", line, 0, "unknown name %s" % x[1:-1])
            return c.get().v
        width, digits = size(width), size(digits)
        v = m.settle(v, line)
        number = isinstance(v, (Int, Flt))
        sign, pre = "", ""
        if kind == "?":
            s = m.text(v, line, True)
        elif kind in ("x", "X", "b", "o"):
            if not isinstance(v, Int):
                raise Reject("E03", line, 0, "the format %s needs an integer" % kind)
            s = format(abs(v.v), kind)
            sign = "-" if v.v < 0 else ""
            pre = {"x": "0x", "X": "0x", "b": "0b", "o": "0o"}[kind] if alt else ""
        elif kind == "e":
            if not number:
                raise Reject("E03", line, 0, "the format e needs a number")
            if digits is None and v.v and math.isfinite(v.v):         # the fewest digits that read back
                q = float_text(abs(float(v.v)), typeof(v) if isinstance(v, Flt) else "f64")[0]
                k = len(q.split("e")[0].replace(".", "").strip("0")) or 1
                s = format(float(q), ".%de" % (k - 1))
            else:
                s = format(abs(v.v), ".%de" % (digits or 0))
            if "e" in s:                                                # 1.5e3
                a, b = s.split("e")
                s = "%se%d" % (a, int(b))
            sign = "-" if math.copysign(1, v.v) < 0 else ""
        elif digits is not None:
            if isinstance(v, Int):
                s, sign = str(abs(v.v)) + ("." + "0" * digits if digits else ""), "-" if v.v < 0 else ""
            elif isinstance(v, Flt):
                if v.v != v.v or math.isinf(v.v):
                    s = "NaN" if v.v != v.v else "inf"
                else:
                    s = "%.*f" % (digits, abs(v.v))
                sign = "-" if math.copysign(1, v.v) < 0 else ""
                if sign and not s.strip("0."):
                    m.ask(line, "the sign of a negative number that is rounded to zero")
            elif isinstance(v, Str):
                s = v.s[:digits]
            else:
                raise Reject("E03", line, 0, "digits need a number")
        else:
            s = m.text(v, line)
            if number and s.startswith("-"):
                sign, s = "-", s[1:]
        if plus and not sign:
            if not number:
                raise Reject("E03", line, 0, "+ needs a number")
            sign = "+"
        if zero and width is not None and not side:
            if not number:
                m.ask(line, "zeros in front of a text")
            return sign + pre + "0" * (width - len(sign + pre + s)) + s
        s = sign + pre + s
        if width is not None:
            pad = max(0, width - len(s))
            fill = fill or " "
            side = side or (">" if number else "<")
            if side == "^":
                return fill * (pad // 2) + s + fill * (pad - pad // 2)
            return fill * pad + s if side == ">" else s + fill * pad
        return s

    # ---- [ ]
    def bound(self, x, n):
        return n - x[1] if isinstance(x, tuple) and x[0] == "end" else x.v

    def cut(self, r, n, line):
        a = 0 if r[1] is None else self.bound(r[1], n)
        b = n if r[2] is None else self.bound(r[2], n) if not isinstance(r[2], int) else r[2]
        if r[3]:
            b += 1
        if not 0 <= a <= b <= n:
            raise Trap(10, line, "%d..%d is outside 0..%d" % (a, b, n))
        return a, b

    def one(self, x, n, line):
        i = self.bound(x, n)
        if not 0 <= i < n:
            raise Trap(1, line, "index %d is outside 0..%d" % (i, n))
        return i

    def index(self, o, idx, line):
        m = self.m
        idx = [("range", None if x[1] is None else Int(x[1], "int") if isinstance(x[1], int) else x[1],
                None if x[2] is None else Int(x[2], "int") if isinstance(x[2], int) else x[2], x[3])
               if isinstance(x, tuple) and x[0] == "range" else x for x in idx]
        x = idx[0]
        rng = isinstance(x, tuple) and x[0] == "range"
        if isinstance(o, (ListV, DequeV)):
            if len(idx) != 1:
                raise Reject("E03", line, 0, "a run has one index")
            if rng:
                a, b = self.cut(x, len(o.items), line)
                return ListV(SliceView(o.items, a, b), o.t, "run")
            return o.items[self.one(x, len(o.items), line)]
        if isinstance(o, Str):
            if not rng:
                raise Reject("E0", line, 0, "write s.byte(i) or s.chars().nth(i)")
            a, b = self.cut(x, len(o.b), line)
            for i in (a, b):
                if i < len(o.b) and o.b[i] & 0xC0 == 0x80:
                    raise Trap(10, line, "%d is inside of a character" % i)
            return Str(o.b[a:b])
        if isinstance(o, MapV):
            if hkey(x) not in o.d:
                k = len(m.asks)
                t = m.text(x, line, True)
                del m.asks[k:]                                   # the text of a message is no question
                raise Trap(15, line, "the key %s is missing" % t)
            return o.d[hkey(x)][1]
        if isinstance(o, PoolV):
            return self.slot(o, x, line)[1]
        if isinstance(o, TensorV):
            return self.tindex(o, idx, line)
        if isinstance(o, SimdV):
            return o.items[self.one(x, len(o.items), line)]
        if isinstance(o, JsonV):
            import jsonm
            return JsonV(jsonm.member(o.v, x.s if isinstance(x, Str) else x.v))
        if isinstance(o, OptV):
            raise Reject("E03", line, 0, "an option has no elements; write ? or unwrap")
        raise Reject("E03", line, 0, "%s has no elements" % say(typeof(o)))

    def slot(self, o, h, line):
        if not isinstance(h, HandleV):
            raise Reject("E03", line, 0, "a pool is indexed with a handle")
        s = o.slots[h.i] if h.i < len(o.slots) else [-1, None]
        if s[0] != h.g or s[1] is None:
            raise Trap(15, line, "stale handle")
        return s

    def index_set(self, o, idx, v, line):
        x = idx[0]
        if isinstance(x, tuple) and x[0] == "range":
            raise Ask(line, "assignment to a part")
        if isinstance(o, (ListV, DequeV)):
            o.items[self.one(x, len(o.items), line)] = v
        elif isinstance(o, MapV):
            k = hkey(x)
            if k in o.d:
                o.d[k][1] = v
            else:
                x = self.m.settle(x, line)
                o.kt, o.vt = o.kt or typeof(x), o.vt or typeof(v)
                o.d[k] = [copyv(x), v]
        elif isinstance(o, PoolV):
            self.slot(o, x, line)[1] = v
        elif isinstance(o, TensorV):
            o.items[self.tpos(o, idx, line)] = v
        elif isinstance(o, Str):
            raise Reject("E0", line, 0, "the bytes of a text cannot be changed")
        else:
            raise Reject("E03", line, 0, "%s has no elements to change" % say(typeof(o)))

    def negative(self, n):
        while n.k == "paren":
            n = n.e
        return n.k == "un" and n.op == "-" and n.e.k == "int"

    def floaty(self, n):
        """A float constant or arithmetic of such: the wanted type reaches it."""
        while n.k in ("paren", "un"):
            n = n.e
        return n.k == "float" or n.k == "bin" and self.floaty(n.a) and self.floaty(n.b)

    # ---- types and modules in front of a point
    CONSTS = {"PI": math.pi, "TAU": math.tau, "E": math.e}

    def static_field(self, t, name, n, env, want):
        m = self.m
        if isinstance(t, ModV):
            mod = m.module(t.name.split("."), env.fr.mod)
            if mod is not None and name in mod.decls:
                d = mod.decls[name]
                return m.const(d).get() if d.k in ("const", "static") else FnRef(d) if d.k == "fn" else TypeV(("adt", d, tuple(None for _ in d.gens)))
            if t.name == "math" and name in self.CONSTS:
                return Flt(self.CONSTS[name], "flit")
            raise Reject("E02", n.line, n.col, "%s has no %s" % (t.name, name))
        ty = t.t
        if isinstance(ty, str) and ty in INTS:
            if name in ("MAX", "MIN"):
                return Int(hi(ty) if name == "MAX" else lo(ty), ty)
            if name == "BITS":
                return Int(INTS[ty], "int")
        if isinstance(ty, str) and ty in FLOATS:
            d, e = {"f64": (52, 1023), "f32": (23, 127), "f16": (10, 15), "bf16": (7, 127)}[ty]
            big = (2.0 - 2.0 ** -d) * 2.0 ** e
            tab = {"INFINITY": math.inf, "EPSILON": 2.0 ** -d, "NAN": math.nan, "MAX": big, "MIN": -big, "MIN_POSITIVE": 2.0 ** (1 - e)}
            if name in tab:
                return Flt(tab[name], ty)
        if isinstance(ty, tuple) and ty[0] == "adt" and ty[1].k == "enum":
            d = ty[1]
            x = next((q for q in d.variants if q.name == name), None)
            if x is not None:
                w = m.under(want)
                ta = w[2] if isinstance(w, tuple) and w[0] == "adt" and w[1] is d else ty[2]
                if x.fields:
                    return PyFn(lambda args, line: m.make_variant(d, x, (), [(None, a) for a in args], n))
                return EnumV(d, ta, x.i, [])
        if isinstance(ty, tuple) and ty[0] == "item" and name in ("name", "doc", "Result"):       # F.name F.doc F.Result
            d = ty[1]
            if name == "Result":
                from interp import Frame
                return TypeV(m.ty(d.ret, Frame(None, d.mod, {})) if d.ret is not None else "unit")
            return Str(d.name if name == "name" else getattr(d, "doc", None) or "")
        if name == "name":
            return Str(say(ty))
        if name in ("is_struct", "is_enum", "is_tuple"):
            return isinstance(ty, tuple) and ty[0] == "adt" and ty[1].k == name[3:] or name == "is_tuple" and isinstance(ty, tuple) and ty[0] == "tup"
        if name in ("is_number", "is_int", "is_float", "is_bool", "is_text"):
            return {"is_number": ty in INTS or ty in FLOATS, "is_int": ty in INTS, "is_float": ty in FLOATS, "is_bool": ty == "bool",
                    "is_text": ty in ("str", "String")}[name] if isinstance(ty, str) else False
        for im, sub in m.impls_for(ty):
            for c in im.consts.values() if isinstance(im.consts, dict) else im.consts:
                if c.name == name:
                    from interp import Env, Frame
                    fr = Frame(None, im.mod, sub, ty)
                    w = m.ty(c.ty, fr) if c.ty is not None else None
                    return m.conv(m.ev(c.value, Env(None, fr), w), w, c.line, c.col, c.value)
        f = m.method(ty, name, n.line)
        if f is not None:
            return FnRef(f[0], f[1])
        raise Reject("E02", n.line, n.col, "%s has no %s" % (say(ty), name))

    def getfield(self, o, name, line, col):
        m = self.m
        if isinstance(o, TensorV) and name == "shape":
            return ListV([Int(d, "int") for d in o.shape], "int", "arr")
        if isinstance(o, TensorV) and name == "items":            # std/core/tensor.rush: the elements where they lie
            return ListV(o.items, o.t, "List")
        if isinstance(o, FieldD):
            d = o.d
            if name == "name":
                return Str(str(o.i) if d.name is None else d.name)
            if name == "index":
                return Int(o.i, "int")
            if name == "doc":
                s = getattr(d, "doc", None) or ""
                if "\n" in s:
                    self.m.ask(line, "a documentation of several lines")
                return Str(s)
            if name == "has_default" and o.k != "variant":
                return d.default is not None
            if name == "fields" and o.k == "variant":
                return ListV([FieldD("part", f, i, (o.t, o.i)) for i, f in enumerate(d.fields)], None)
            if name == "Type" and o.k != "variant":
                return TypeV(self.field_type(o))
        if isinstance(o, ErrorV):
            if name in o.unsure:
                self.m.ask(line, "the %s of an error of the library" % name)
            if name == "text":
                return Str(o.text)
            if name == "kind":
                if isinstance(o.kind, EnumV):
                    return o.kind
                d, x = next(q for q in self.m.names["." + o.kind] if q[0].name == "ErrorKind")
                return EnumV(d, (), x.i, [])
            if name == "cause":
                return OptV(o.cause is not None, o.cause, "Error")
        if self.has(o, name):
            raise Reject("E0fix", line, col, "write .%s()" % name)
        raise Reject("E02", line, col, "%s has no field %s" % (say(typeof(o)), name))

    def field_type(self, o):
        from interp import Frame
        if o.k == "item":
            return o.t[1][o.i]
        t = o.t if o.k == "field" else o.t[0]
        d = t[1]
        return self.m.ty(o.d.ty, Frame(None, d.mod, dict(zip([g.name for g in d.gens], t[2])), t))

    # ---- functions known without a module
    def say_line(self, v, line, err=False):
        (self.m.err if err else self.m.out).append(self.m.text(v, line))

    def builtin(self, name, args, line, want):
        """A function of the library or a constructor called with values."""
        m = self.m
        if name == "print":
            if len(args) != 1:
                raise Ask(line, "print as a value with %d arguments" % len(args))
            m.out.append(m.text(m.settle(args[0], line), line))
            return UNIT
        if name == "Some":
            return OptV(True, args[0])
        if name == "Ok":
            return ResV(True, args[0] if args else UNIT)
        if name == "Err":
            return ResV(False, args[0])
        if name in ("min", "max"):
            a, b = args
            r = self.minmax(name, a, b, line)
            return r
        raise Ask(line, "%s as a value" % name)

    def minmax(self, name, a, b, line):
        m = self.m
        if isinstance(a, Int) and isinstance(b, Int):
            t = m.join(a.t, b.t, line)
            if not fits(a.v if a.t == "lit" else b.v, t if t != "lit" else "int") and "lit" in (a.t, b.t):
                raise Reject("E03", line, 0, "the constant does not fit into %s" % t)
            return Int((min if name == "min" else max)(a.v, b.v), t)
        if isinstance(a, (Int, Flt)) and isinstance(b, (Int, Flt)):
            t = m.float_type(a, b)
            a, b = (int_to_float(x.v, t) if isinstance(x, Int) else x for x in (real(a), real(b)))
            return m.like(Flt(least(name, *(x if isinstance(x, float) else fround(x.v, t) for x in (a, b))), t), a, b)
        c = m.compare(a, b, line)
        return (a if c <= 0 else b) if name == "min" else (b if c <= 0 else a)

    def call(self, name, targs, n, env, want):
        m = self.m
        line = n.line
        w = m.under(want)
        if name in ("print", "eprint"):
            many = [q for q in n.args if q.name is None]
            if len(many) > 1:                                    # print(a, b) is print(f"{a} {b}"): `end` needs its name (0-core.rush)
                m.repaired(line, n.col, "write one f-string with the values")
                t = " ".join(m.text(m.settle(m.ev(q.e, env), line), line) for q in many)
                n = N("call", n, f=n.f, args=[N("arg", many[0], name=None, e=N("value", many[0].e, v=Str(t)), spread=False)] + [q for q in n.args if q.name is not None])
            a = self.args(n, env, ["x", "end"])
            if a[0] is None:
                raise Reject("E03", line, n.col, "%s prints one value; write %s(\"\")" % (name, name))
            v = m.settle(m.ev(a[0], env), line)
            end = "\n"
            if a[1] is not None:
                e = m.settle(m.ev(a[1], env), line)
                if not isinstance(e, (Str, Char)):
                    raise Reject("E03", a[1].line, a[1].col, "the second argument of %s is its end, a text" % name)
                end = m.text(e, line)
            m.emit(name == "eprint", m.text(v, line), end)
            return UNIT
        if name == "exit":
            from interp import Exit
            raise Exit(m.ev(n.args[0].e, env).v)
        if name == "panic":
            v = m.ev(n.args[0].e, env)
            raise Trap(16, line, m.text(v, line))
        if name in ("todo", "unreachable"):
            raise Trap(16 if name == "todo" else 9, line, name)
        if name in ("min", "max"):
            a, b = (m.own(x.e, env, w if w in INTS or w in FLOATS else None) for x in n.args)
            return self.minmax(name, a, b, line)
        if name == "swap":
            ps = []
            for a in n.args:
                if a.e.k != "mut":
                    raise Reject("E0fix", a.line, a.col, "write mut in front of the argument")
                p = m.place(a.e.place, env)
                m.need_mut(p, a.e)
                ps.append(p)
            a, b = copyv(ps[0].get()), copyv(ps[1].get())
            ps[0].set(b)
            ps[1].set(a)
            return UNIT
        if name == "Some":
            t = want[1] if isinstance(want, tuple) and want[0] == "opt" else None
            return OptV(True, m.own(n.args[0].e, env, t), t)
        if name in ("Ok", "Err"):
            ts = (want[1], want[2]) if isinstance(want, tuple) and want[0] == "res" else (None, None)
            if name == "Ok":
                return ResV(True, m.own(n.args[0].e, env, ts[0]) if n.args else UNIT, ts)
            e = n.args[0].e
            v = copyv(m.ev(e, env, ts[1]))
            if ts[1] is None:
                return ResV(False, m.settle(v, line), ts)
            return ResV(False, m.conv_err(v, ts[1], e.line, e.col), ts)
        if name == "Error":
            a = self.args(n, env, ["text", "kind", "cause"])
            v = m.conv(m.ev(a[0], env, "str"), "str", line, n.col)
            kind = "Other"
            if a[1] is not None:
                t = ("adt", m.names["ErrorKind"][0], ())
                kind = m.conv(m.ev(a[1], env, t), t, a[1].line, a[1].col)
            return ErrorV(v.s, kind, m.own(a[2], env, ("opt", "Error")).v if a[2] is not None else None)
        if name == "Tensor":
            return self.tensor_make(("Tensor",) + tuple(targs or (None, None)), n, env, want)
        if name == "Reverse":
            return RevV(self.arg(n, 0, env))
        if name in PRIMS:
            return self.convert(name, n, env)
        if name in ("List", "Map", "SortedMap", "Set", "SortedSet", "Deque", "MinHeap", "MaxHeap", "Pool"):
            if targs is None and isinstance(w, tuple) and w[0] == name:
                targs = w[1:]
            if n.args:
                raise Reject("E0fix", line, n.col, "write %s.from(…)" % name)
            return self.empty(name, targs)
        if name in ("Mutex", "Atomic", "Channel", "Once"):
            return self.shared(name, targs, n, env)
        if name == "Partial":
            if not targs or n.args:
                raise Reject("E03", line, n.col, "write Partial<T>()")
            return PartV(targs[0], {})
        if name in ("size_of", "align_of"):
            if not targs and n.args and not m.strict:
                targs = [self.type_arg(n.args[0].e, env)]
            elif not targs or n.args:
                raise Reject("E0fix", line, n.col, "write %s<T>()" % name)
            return Int(self.lay(targs[0])[name == "align_of"], "int")
        if name in ("fields_of", "variants_of") or not m.strict and name in ("fields", "variants"):
            if targs and not n.args:
                t = TypeV(targs[0])
            elif m.strict or targs or len(n.args) != 1:
                raise Reject("E0fix", line, n.col, "write %s<T>()" % name)
            else:
                t = m.static(n.args[0].e, env)
            name = name.removesuffix("_of")
            if t is not None and isinstance(t.t, tuple) and t.t[0] == "tup" and name == "fields":
                return ListV([FieldD("item", N("field", n, name=str(i), ty=None, default=None, attrs=[], doc=None), i, t.t) for i in range(len(t.t[1]))], None)
            d = t.t[1] if t is not None and isinstance(t.t, tuple) and t.t[0] == "adt" else None
            if d is None or d.k != ("struct" if name == "fields" else "enum"):
                raise Reject("E03", line, n.col, "%s needs a %s" % (name, "structure" if name == "fields" else "enum"))
            xs = d.fields if name == "fields" else d.variants
            return ListV([FieldD(name[:-1], x, i, t.t) for i, x in enumerate(xs)], None)
        if name == "fma":
            t = w if w in FLOATS else None
            vs = [m.own(a.e, env, t) for a in n.args]
            if any(isinstance(v, SimdV) for v in vs):
                q = next(v for v in vs if isinstance(v, SimdV))
                cols = [v.items if isinstance(v, SimdV) else [m.conv(v, q.t, line)] * len(q.items) for v in vs]
                return SimdV([Flt(fma(a.v, b.v, c.v, q.t), q.t) for a, b, c in zip(*cols)], q.t)
            t = "f32" if all(v.t in ("f32", "flit", "lit") for v in vs) and any(v.t == "f32" for v in vs) else "f64"
            a, b, c = (fround(float(v.v), t) for v in vs)
            return Flt(fma(a, b, c, t), t)
        if name == "join":
            raise Ask(line, "join without a module")
        if name == "softmax":
            return self.softmax(n, env)
        if name in ("Heap", "PriorityQueue"):
            raise Reject("E02", n.f.line, n.f.col, "MinHeap (smallest first) or MaxHeap (greatest first)")
        raise Reject("E02", n.f.line, n.f.col, "unknown name %s" % name)

    def type_arg(self, e, env):
        """A type that stands where an argument stands: size_of(int?)."""
        if e.k == "try":
            return ("opt", self.type_arg(e.e, env))
        if e.k == "list" and len(e.items) == 1:
            return ("run", self.type_arg(e.items[0], env))
        if e.k == "repeat":
            return ("arr", self.type_arg(e.e, env), ("num", self.m.ev(e.n, env).v))
        if e.k == "tuple":
            return ("tup", tuple(self.type_arg(x, env) for x in e.items))
        t = self.m.static(e, env)
        if not isinstance(t, TypeV):
            raise Reject("E03", e.line, e.col, "a type is wanted")
        return t.t

    def empty(self, name, targs):
        a = (tuple(targs) if targs else ()) + (None, None)
        return {"List": lambda: ListV([], a[0], "List"), "Map": lambda: MapV(None, a[0], a[1]), "SortedMap": lambda: MapV(None, a[0], a[1], "SortedMap"),
                "Set": lambda: SetV(None, a[0]), "SortedSet": lambda: SetV(None, a[0], "SortedSet"), "Deque": lambda: DequeV([], a[0]),
                "MinHeap": lambda: HeapV([], a[0], "MinHeap"), "MaxHeap": lambda: HeapV([], a[0], "MaxHeap"), "Pool": lambda: PoolV([], a[0])}[name]()

    def construct(self, t, n, env, want):
        if isinstance(t, tuple) and t[0] == "Tensor":
            return self.tensor_make(t, n, env, want)
        if isinstance(t, tuple) and not n.args:
            return self.empty(t[0], t[1:])
        if isinstance(t, str) and t in PRIMS:
            return self.convert(t, n, env)
        raise Ask(n.line, "construction of %s" % say(t))

    # ---- conversions that are written (2.1)
    def convert(self, t, n, env):
        m = self.m
        line = n.line
        if t == "String" and not n.args:
            return Str(b"", "String")
        if len(n.args) != 1:
            raise Reject("E03", line, n.col, "%s(x) takes one value" % t)
        e = n.args[0].e
        v = m.ev(e, env, t if t in FLOATS and e.k in ("int", "float") else None)
        if t in INTS:
            if isinstance(v, Int):
                if not fits(v.v, t):
                    if v.t == "lit":
                        raise Reject("E03", e.line, e.col, "the constant %d does not fit into %s" % (v.v, t))
                    raise Trap(6, line, "%d does not fit into %s" % (v.v, t))
                return Int(v.v, t)
            if isinstance(v, Char):
                if not fits(v.c, t):
                    raise Trap(6, line, "%d does not fit into %s" % (v.c, t))
                return Int(v.c, t)
            if isinstance(v, Flt):
                if v.v != v.v or math.isinf(v.v) or not fits(int(v.v), t):
                    if v.t == "flit":
                        raise Reject("E0", e.line, e.col, "the constant does not fit into %s" % t)
                    raise Trap(6, line, "%s does not fit into %s" % (V.float_text(v.v, v.t)[0], t))
                return Int(int(v.v), t)
            if isinstance(v, EnumV):
                return Int(self.enum_nums(v.d)[v.i], t)
            if isinstance(v, bool):
                return Int(int(v), t)
            raise Reject("E03", line, n.col, "%s(x) of %s" % (t, say(typeof(v))))
        if t in FLOATS:
            if isinstance(v, Int):
                return Flt(int_to_float(v.v, t), t)
            if isinstance(v, Flt):
                return Flt(fround(v.v, t), t)
            raise Reject("E03", line, n.col, "%s(x) of %s" % (t, say(typeof(v))))
        if t == "char":
            if isinstance(v, Char):
                return Char(v.c)
            if isinstance(v, Int):
                if not 0 <= v.v <= 0x10FFFF or 0xD800 <= v.v < 0xE000:
                    raise Trap(6, line, "%d is no character" % v.v)
                return Char(v.v)
        if t == "String" and isinstance(v, Str):
            m.ask(line, "String(x)")
            return Str(v.b, "String")
        raise Ask(line, "%s(x) of %s" % (t, say(typeof(v))))

    def enum_nums(self, d):
        out, k = [], 0
        for v in d.variants:
            if v.num is not None:
                k = self.constant(v.num).v
            out.append(k)
            k += 1
        return out

    def parse_num(self, t, s, line):
        """T.parse(text): the plain decimal form; everything the text of 2.1 does not mention is asked."""
        m = self.m
        bad = ResV(False, ErrorV("%r is no %s" % (s, t), "Format", unsure=("text", "kind")), (t, "Error"))
        if t in INTS:
            if re.fullmatch(r"[+-]?([0-9]+(_[0-9]+)*|0x[0-9a-fA-F]+(_[0-9a-fA-F]+)*|0b[01]+(_[01]+)*|0o[0-7]+(_[0-7]+)*)", s):
                q = s.replace("_", "").lstrip("+-")
                v = int(q, {"0x": 16, "0b": 2, "0o": 8}.get(q[:2], 10)) * (-1 if s[0] == "-" else 1)
                return ResV(True, Int(v, t), (t, "Error")) if fits(v, t) else bad
            if re.fullmatch(r"[+-]?(0x[0-9a-fA-F_]+|0b[01_]+|0o[0-7_]+|[0-9_]+)", s):
                m.ask(line, "%s.parse of %r: which places a _ may have in a constant" % (t, s))
            return bad
        if t in FLOATS:
            if re.fullmatch(r"[+-]?[0-9]+(_[0-9]+)*(\.[0-9]+(_[0-9]+)*)?([eE][+-]?[0-9]+)?", s):
                s = s.replace("_", "")
                if s[0] == "-" and Fraction(s) == 0:
                    return ResV(True, Flt(-0.0, t), (t, "Error"))
                return ResV(True, Flt(round_to(Fraction(s), t), t), (t, "Error"))
            if re.fullmatch(r"[+-]?([0-9_]*\.?[0-9_]*([eE][+-]?[0-9_]+)?|inf|nan|infinity)", s, re.I) and s:
                m.ask(line, "%s.parse of %r" % (t, s))
            return bad
        if t == "bool":
            return ResV(True, s == "true", (t, "Error")) if s in ("true", "false") else bad
        raise Ask(line, "%s.parse" % t)

    def static_call(self, ty, name, targs, n, f, env, want):
        m = self.m
        line = n.line
        k = ty[0] if isinstance(ty, tuple) else ty
        if k in PRIMS and name not in api.STATIC:
            q = api.OLDER.get(name) or api.canonical([k, "Num", "Int" if k in INTS else "Float"] if k not in ("str", "char", "String") else [k], name)
            if q and m.strict:
                raise Reject("E0fix", f.line, f.col, "write %s" % q)
            name = q or name
        name = api.STATIC.get(name, name)
        if name == "default" and (k in PRIMS or k in ("opt", "List", "Map", "Set")):
            return Flt(0.0, k) if k in FLOATS else Int(0, k) if k in INTS else False if k == "bool" else Str(b"", k) if k in ("str", "String") else \
                OptV(False, None, ty[1]) if k == "opt" else self.empty(k, ty[1:])
        if k in PRIMS and k != "String":
            if name == "parse":
                v = m.ev(n.args[0].e, env)
                if not isinstance(v, Str):
                    raise Reject("E03", line, n.col, "a text is parsed")
                return self.parse_num(k, v.s, line)
            if name in ("wrap", "sat") and k in INTS:
                v = m.ev(n.args[0].e, env)
                if isinstance(v, Flt) and name == "sat":                       # saturating<U: Num>
                    if v.v != v.v:
                        return Int(0, k)
                    return Int(sat((hi if v.v > 0 else lo)(k) if math.isinf(v.v) else int(v.v), k), k)
                if not isinstance(v, Int):
                    raise Reject("E03", line, n.col, "%s.%s of %s" % (k, name, say(typeof(v))))
                return Int(wrap(v.v, k) if name == "wrap" else sat(v.v, k), k)
            if name == "bits":
                return self.bits(k, m.ev(n.args[0].e, env), line)
            if k == "str" and name == "from_utf8":
                b = bytes(x.v for x in m.own(n.args[0].e, env, ("run", "u8")).items)
                try:
                    b.decode("utf-8")
                except UnicodeDecodeError:
                    return ResV(False, ErrorV("no valid UTF-8", "Format", unsure=("text", "kind")), ("str", "Error"))
                return ResV(True, Str(b), ("str", "Error"))
            if k == "str" and name == "from_utf8_lossy":
                b = bytes(x.v for x in m.own(n.args[0].e, env, ("run", "u8")).items)
                return Str(b.decode("utf-8", "replace"))             # one U+FFFD for each longest correct beginning
            if k in INTS and name in ("from_le_bytes", "from_be_bytes"):
                b = m.own(n.args[0].e, env, ("arr", "u8", ("num", INTS[k] // 8)))
                return Int(wrap(int.from_bytes(bytes(x.v for x in b.items), "little" if "le" in name else "big"), k), k)
            if k == "u64" and name == "mul_wide":
                a, b = (self.num_arg(n, i, env, "u64") for i in (0, 1))
                return TupV([Int(a * b & (1 << 64) - 1, "u64"), Int(a * b >> 64, "u64")])         # (low, high)
            if k == "u64" and name in ("add_carry", "borrowing_sub"):
                a, b, c = (self.num_arg(n, i, env, "u64") for i in (0, 1, 2))
                s = a + b + c if name == "add_carry" else a - b - c
                return TupV([Int(s & (1 << 64) - 1, "u64"), Int(s >> 64 & 1, "u64")])
            fm = INTM if k in INTS else FLTM if k in FLOATS else CHARM if k == "char" else STRM if k == "str" else set()
            if n.args and (name in fm or name in api.NUMBERS | api.API["char"] | api.API["str"]):       # T.f(x) calls a function of a type
                v = m.own(n.args[0].e, env, k)
                rest = N("call", n, f=f, args=n.args[1:])
                from interp import TmpP
                return self.method(TmpP(v), v, name, targs, rest, f, env, want)
            raise Reject("E02", f.line, f.col, "%s has no %s" % (k, name))
        if k == "String" and name in ("new", "with_capacity"):
            return Str(b"", "String")
        if k in ("List", "Map", "SortedMap", "Set", "SortedSet", "Deque", "MinHeap", "MaxHeap", "Pool"):
            w = m.under(want)
            ta = ty[1:] if any(x is not None for x in ty[1:]) else w[1:] if isinstance(w, tuple) and w[0] == k else None
            if name in ("new", "with_capacity"):
                if name == "with_capacity" and not 0 <= self.num_arg(n, 0, env) <= 1 << 47:
                    raise Trap(13, line, "a capacity of %d" % self.num_arg(n, 0, env))
                return self.empty(k, ta)
            if name == "from":
                return self.gather(self.iterate(m.ev(n.args[0].e, env), line), (k,) + tuple(ta or (None, None)), line)
        if k == "Tensor":
            return self.tensor_new(ty, name, n, env, want)
        if k == "simd":
            return self.simd_static(ty, name, n, env)
        if k == "Duration" and name.startswith("from_") and name[5:] in DurV.UNITS:
            v = m.settle(m.ev(n.args[0].e, env), line)
            if name == "from_nanos" and not isinstance(v, Int) or not isinstance(v, (Int, Flt)):
                raise Reject("E03", line, n.col, "a number is wanted")
            q = Fraction(v.v) * DurV.UNITS[name[5:]]
            if q.denominator != 1:
                m.ask(line, "a duration that is no whole number of nanoseconds")
            return DurV(int(q))
        if k == "Error" and name == "of":
            return m.conv_err(m.settle(m.own(n.args[0].e, env), line), "Error", line, n.col)
        if k == "Json" and name == "from":
            return m.conv(m.settle(m.ev(n.args[0].e, env), line), "Json", line, n.col)
        if isinstance(ty, tuple) and k == "adt" and ty[1].k == "enum" and name in ("from_int",) + (() if m.strict else ("from",)) and ty[1].rep is not None:
            v = self.num_arg(n, 0, env)
            nums = self.enum_nums(ty[1])
            return OptV(True, EnumV(ty[1], (), nums.index(v), []), ty) if v in nums else OptV(False, None, ty)
        if name == "attr" and isinstance(ty, tuple) and k == "adt":
            return self.attribute(ty[1], m.conv(m.ev(n.args[0].e, env), "str", line).s, line)
        if name == "default" and isinstance(ty, tuple) and k == "adt":
            raise Ask(line, "T.default()")
        raise Reject("E02", f.line, f.col, "%s has no function %s" % (say(ty), name))

    def bits(self, k, v, line):
        size = {"f32": 32, "f64": 64, "f16": 16, "bf16": 16}
        if isinstance(v, Flt) or isinstance(v, Int) and v.t == "lit" and k in FLOATS:
            if k in FLOATS and isinstance(v, Int):
                return Flt(bits_float(wrap(v.v, "u%d" % size[k]), k), k)
            t = v.t if v.t != "flit" else {32: "f32", 64: "f64", 16: "f16"}[INTS[k]]
            if size[t] != INTS[k]:
                raise Reject("E03", line, 0, "%s and %s have different sizes" % (t, k))
            return Int(wrap(float_bits(fround(v.v, t), t), k), k)
        if isinstance(v, Int):
            n = size[k] if k in FLOATS else INTS[k]
            t = v.t if v.t != "lit" else k
            if INTS[t] != n:
                raise Reject("E03", line, 0, "%s and %s have different sizes" % (t, k))
            if k in FLOATS:
                return Flt(bits_float(v.v & (1 << n) - 1, k), k)
            return Int(wrap(v.v, k), k)
        raise Reject("E03", line, 0, "%s.bits of %s" % (k, say(typeof(v))))

    # ---- sizes (2.3)
    def lay(self, t):
        """(size, alignment) of a type."""
        if isinstance(t, str):
            s = {"bool": 1, "char": 4, "str": 16, "unit": 0}.get(t)
            if s is None:
                s = INTS[t] // 8 if t in INTS else {"f16": 2, "bf16": 2, "f32": 4, "f64": 8}.get(t)
            if s is None:
                raise Ask(0, "size of %s" % t)
            return s, {"str": 8, "unit": 1}.get(t, s)
        k = t[0]
        if k == "Handle":
            return 8, 4
        if k == "arr":
            s, a = self.lay(t[1])
            return s * (t[2][1] if isinstance(t[2], tuple) else t[2]), a
        if k in ("tup", "adt"):
            from interp import Frame
            if k == "tup":
                ps, kept = [self.lay(x) for x in t[1]], False
            else:
                d = t[1]
                fr = Frame(None, d.mod, dict(zip([g.name for g in d.gens], t[2])), t)
                if d.k == "enum":
                    if any(v.fields for v in d.variants):
                        raise Ask(0, "the size of an enum with fields")
                    n = len(d.variants)
                    s = INTS[self.m.ty(d.rep, fr)] // 8 if d.rep is not None else 1 if n <= 256 else 2
                    return s, s
                ps, kept = [self.lay(self.m.ty(f.ty, fr)) for f in d.fields], any(a.path[-1] == "layout" if hasattr(a, "path") else "layout" in str(a) for a in d.attrs or [])
            if not kept:
                ps.sort(key=lambda p: -p[1])
            off, al = 0, 1
            for s, a in ps:
                off = (off + a - 1) // a * a + s
                al = max(al, a)
            return (off + al - 1) // al * al, al
        if k == "opt":
            i = t[1]
            s, a = self.lay(i)
            if i in ("bool", "char", "str") or isinstance(i, tuple) and (i[0] == "run" or i[0] == "adt" and i[1].k == "enum" and not any(v.fields for v in i[1].variants)):
                return s, a
            raise Ask(0, "the size of an option with a tag")
        if k == "run":
            return 16, 8
        raise Ask(0, "size of %s" % say(t))

    # ---- methods
    def method(self, p, v, name, targs, n, f, env, want):
        m = self.m
        line = n.line
        if name == "copy" and not n.args:
            return copyv(v)
        if isinstance(v, ListV) and name == "simd_chunks" and targs:
            k = targs[0][1] if isinstance(targs[0], tuple) else targs[0]
            t = typeof(v)[1]
            return ListV([SimdV(v.items[i:i + k], t) for i in range(0, len(v.items) - k + 1, k)], None)
        if isinstance(v, HandleV) and name == "index" and not n.args:
            return Int(v.i, "int")
        if isinstance(v, TensorV) and len(v.shape) == 1 and self.m.method(typeof(v), name, line) is None and self.known(v, name) not in api.TENSOR:
            v = self.as_run(v)                                     # 2.6: a function of runs
            from interp import TmpP
            p = TmpP(v)
        a = self.declared(v)
        if a is not None and name not in a and name not in ("to_string", "cmp"):
            k = self.known(v, name)
            if k not in a and k != "to_string":
                raise Reject("E02", f.line, f.col, "%s has no function %s" % (say(typeof(v)), name))
            if m.strict:
                raise Reject("E0fix", f.line, f.col, "write %s" % k)
            name = k
        if isinstance(v, ListV) and name not in api.API["[T]"] and not (v.k == "List" and name in api.API["List"]) and name in api.API["Chain"]:
            self.odd(line, "%s on a run" % name)
        if isinstance(v, (RangeV, MapV, SetV, DequeV)) and name in api.API["Chain"] and name not in api.API.get(typeof(v)[0], ()):
            self.odd(line, "%s on a %s" % (name, typeof(v)[0]))
        name = self.inner(v, name)
        if name == "to_string" and not n.args:
            return Str(m.text(m.settle(v, line), line), "String")
        if name == "cmp" and len(n.args) == 1:
            b = m.own(n.args[0].e, env, typeof(v))
            c = m.compare(v, b, line, total=True)
            return OrdV(c)
        if isinstance(v, Int):
            if v.t == "u8" and name in CHARM:
                return self.char_method(v, name, n, env)
            if name in INTM:
                return self.int_method(m.settle(v, line), name, n, env)
        elif isinstance(v, Flt) and v.t == "flit" and name in FLTM:
            args = [m.own(a.e, env) for a in n.args]
            t = next((typeof(real(x)) for x in args if isinstance(x, Flt) and real(x).t != "flit"), None)
            if t is not None:
                m.meet(v, t)
                v = Flt(fround(v.v, t), t) if v.__class__ is not Open else real(v)
            q = N("call", n, f=n.f, args=[N("arg", a, name=None, e=N("value", a.e, v=x), spread=False) for a, x in zip(n.args, args)])
            r = self.float_method(v if v.t != "flit" else Flt(v.v, "f64"), name, q, env)
            return m.like(r, v, *args) if t is None else r
        elif isinstance(v, Flt) and name in FLTM:
            return self.float_method(m.settle(v, line), name, n, env)
        elif isinstance(v, Char) and (name in CHARM or name == "len"):
            if name == "len":
                return Int(len(chr(v.c).encode("utf-8")), "int")
            return self.char_method(v, name, n, env)
        elif isinstance(v, Str):
            r = self.str_method(p, v, name, n, f, env)
            if r is not None:
                return r
        elif isinstance(v, OptV) and name in OPTM:
            return self.opt_method(p, v, name, n, f, env)
        elif isinstance(v, ResV) and name in RESM:
            return self.res_method(v, name, n, env)
        elif isinstance(v, ListV) and (name in RUNM or name in LISTM or name in ("sorted", "sorted_by", "sorted_by_key")):
            r = self.run_method(p, v, name, n, f, env, want)
            if r is not None:
                return r
        elif isinstance(v, (MapV, SetV)) and v.k in ("SortedMap", "SortedSet") and name in ("first", "last", "range"):
            return self.ends_of(v, name, n, env)
        elif isinstance(v, MapV) and name in MAPM | {"retain"}:
            return self.map_method(p, v, name, n, f, env)
        elif isinstance(v, SetV) and name in ("insert", "remove", "contains", "len", "is_empty", "clear", "union", "intersection", "difference", "is_subset"):
            return self.set_method(p, v, name, n, f, env)
        elif isinstance(v, DequeV) and name in DEQM | {"push", "pop"}:
            return self.deque_method(p, v, name, n, f, env)
        elif isinstance(v, HeapV) and name in HEAPM:
            return self.heap_method(p, v, name, n, f, env)
        elif isinstance(v, PoolV) and name in ("add", "get", "remove", "iter", "len", "contains", "is_empty", "clear"):
            return self.pool_method(p, v, name, n, f, env)
        elif isinstance(v, RangeV) and name in ("contains", "len", "is_empty"):
            if name == "contains":
                x = self.num_arg(n, 0, env)
                return v.a <= x < v.b
            c = max(0, v.b - v.a)
            return Int(c, "int") if name == "len" else c == 0
        elif isinstance(v, OrdV) and name in ("then", "then_with", "reverse"):
            if name == "reverse":
                return OrdV(-v.v)
            if name == "then_with":                                   # the closure is called only when it matters
                return v if v.v != 0 else self.fun(n, 0, env)()
            o = m.ev(n.args[0].e, env)
            return v if v.v != 0 else o
        elif isinstance(v, ErrorV) and name in ("context", "place"):
            if name == "place":
                raise Ask(line, "the place where an error was made")
            return self.in_front(v, m.conv(m.ev(n.args[0].e, env), "str", line).s)
        elif isinstance(v, DurV) and name.startswith("as_") and name[3:] in DurV.UNITS:
            return Int(v.ns, "int") if name == "as_nanos" else Flt(float(Fraction(v.ns, DurV.UNITS[name[3:]])), "f64")
        elif isinstance(v, Shared):
            return self.shared_method(v, name, n, f, env)
        elif isinstance(v, TensorV):
            r = self.tensor_method(v, name, n, env)
            if r is not None:
                return r
        elif isinstance(v, SimdV):
            r = self.vector(v, api.SIMD.get(name, name), n, env)
            if r is not None:
                return r
        elif isinstance(v, JsonV):
            import jsonm
            return jsonm.method(self, v, name, n, f, env)
        elif isinstance(v, FieldD):
            return self.field_method(v, name, n, env)
        elif isinstance(v, PartV) and name in ("set", "has", "finish"):
            return self.partial(p, v, name, n, f, env)
        elif isinstance(v, IterV) and name in ("next", "peek"):
            if isinstance(p, type(None)) or p.cell() is None:
                raise Ask(line, "%s() on a chain that no variable holds" % name)
            it = self.iterate(v, line)
            x = next(it, None)
            if name == "next":
                m.need_mut(p, f)
                v.pos += 1
            return OptV(False) if x is None else OptV(True, copyv(x))
        elif isinstance(v, IterV) and name == "len":
            m.repaired(f.line, f.col, "write .collect() where the chain is made")
            return Int(sum(1 for _ in self.iterate(v, line)), "int")
        if name in CHAIN or name in ENDS:
            if not isinstance(v, (Str, OptV, ResV, Int, Flt, Char, bool)):
                return self.chain(v, name, n, env, want)
        raise Reject("E02", f.line, f.col, "%s has no method %s" % (say(typeof(v)), name))

    # integers
    def int_method(self, v, name, n, env):
        m = self.m
        line, x, t = n.line, v.v, v.t
        if name in ("abs", "pow", "clamp", "abs_diff", "next_power_of_two", "div_floor", "mod") and t not in ("int", "u64"):
            m.ask(line, "%s of %s: the type of the result" % (name, t))
        if name == "abs":
            if not fits(abs(x), t):
                raise Trap(11, line, "the absolute value of %d does not fit into %s" % (x, t))
            return Int(abs(x), t)
        if name in ("min", "max"):
            b = m.settle(m.own(n.args[0].e, env, t if n.args[0].e.k == "int" else None), line)
            return self.minmax(name, v, b, line)
        if name == "clamp":
            a, b = self.num_arg(n, 0, env, t), self.num_arg(n, 1, env, t)
            if a > b:
                raise Trap(8, line, "clamp with a lower bound above the upper one")
            return Int(max(a, min(b, x)), t)
        if name == "pow":
            e = self.num_arg(n, 0, env)
            if e < 0:
                raise Trap(8, line, "pow with a negative exponent")
            if e > 4096 and abs(x) > 1:
                raise Trap(4, line, "power")
            r = x ** min(e, 4096) if abs(x) > 1 else x ** (e % 2 + 2 if e > 2 else e)
            if not fits(r, t):
                raise Trap(4, line, "%d.pow(%d) does not fit into %s" % (x, e, t))
            return Int(r, t)
        u = x & (1 << INTS[t]) - 1
        w = INTS[t]
        if name == "ilog2":
            if x <= 0:
                raise Trap(16, line, "ilog2 of %d" % x)
            return Int(x.bit_length() - 1, "int")
        if name == "count_ones":
            return Int(bin(u).count("1"), "int")
        if name == "leading_zeros":
            return Int(w - u.bit_length(), "int")
        if name == "trailing_zeros":
            return Int(w if u == 0 else (u & -u).bit_length() - 1, "int")
        if name in ("rotl", "rotr"):
            k = self.num_arg(n, 0, env)
            k %= w
            k = k if name == "rotl" else (w - k) % w
            return Int(wrap(u << k | u >> (w - k) if k else u, t), t)
        if name == "swap_bytes":
            return Int(wrap(int.from_bytes(u.to_bytes(w // 8, "little"), "big"), t), t)
        if name == "is_power_of_two":
            if x <= 0:
                m.ask(line, "is_power_of_two of a number that is not positive") if x < 0 else None
                return False
            return x & (x - 1) == 0
        if name == "next_power_of_two":
            if x < 1:
                raise Ask(line, "next_power_of_two of %d" % x)
            return Int(1 << (x - 1).bit_length(), t)
        if name == "abs_diff":
            return Int(abs(x - self.num_arg(n, 0, env, t)), t)
        if name == "gcd":
            b = self.num_arg(n, 0, env, t)
            if not fits(math.gcd(x, b), t):
                raise Trap(2, line, "gcd(%d, %d) does not fit into %s" % (x, b, t))
            return Int(math.gcd(x, b), t)
        if name in ("to_le_bytes", "to_be_bytes"):
            return ListV([Int(b, "u8") for b in u.to_bytes(w // 8, "little" if "le" in name else "big")], "u8", "arr")
        if name == "sign":
            return Int((x > 0) - (x < 0), t)
        if name in ("div_floor", "mod", "div_ceil", "rem_euclid"):
            b = self.num_arg(n, 0, env, t)
            if b == 0:
                raise Trap(5, line, "division by zero")
            r = {"div_floor": x // b, "div_ceil": -(-x // b), "mod": x % b, "rem_euclid": x % abs(b)}[name]     # mod_floor has the sign of the divisor
            if not fits(r, t):
                raise Trap(5, line, "%d divided by %d does not fit into %s" % (x, b, t))
            return Int(r, t)
        raise Exception(name)

    # floats
    def float_method(self, v, name, n, env):
        m = self.m
        line, x, t = n.line, v.v, v.t
        r = "f32" if t in ("f16", "bf16") else t

        def out(y):
            return Flt(fround(y, r), r)

        def a(i):
            e = n.args[i].e
            w = m.conv(m.ev(e, env, r), r, e.line, e.col, e) if e.k in ("int", "float", "un", "paren") else m.settle(m.own(e, env), line)
            if isinstance(w, Int):
                w = Flt(int_to_float(w.v, r), r)
            nonlocal_t.append(w.t)
            return w.v
        nonlocal_t = [r]

        def out2(y):
            q = "f64" if "f64" in nonlocal_t else r
            return Flt(fround(y, q), q)
        if name == "abs":
            return out(abs(x))
        if name in ("min", "max"):
            return out2(least(name, x, a(0)))
        if name == "clamp":
            p, q = a(0), a(1)
            if not p <= q:
                raise Trap(8, line, "clamp with a lower bound above the upper one")
            y = least("min", q, least("max", p, x))                       # of NaN the lower limit
            return out2(y)
        if name in ("is_nan", "is_finite", "is_infinite"):
            return x != x if name == "is_nan" else math.isinf(x) if name == "is_infinite" else x == x and not math.isinf(x)
        if name == "signum":
            return v if x != x else out(math.copysign(1.0, x))
        if name == "copysign":
            return out2(math.copysign(x, a(0)))
        if x != x:
            return out(x)
        if name == "sqrt":
            return out(math.sqrt(x) if x >= 0 else math.nan)
        if name == "rsqrt":                                             # 1 / x.sqrt(), both rounded
            return out(fdiv(1.0, fround(math.sqrt(x), r))) if x >= 0 else out(math.nan)
        if name == "fract":
            return out(x - math.copysign(float(math.trunc(x)), x) if math.isfinite(x) else math.nan)      # x - x.trunc()
        if math.isinf(x):
            m.ask(line, "%s of an infinite number" % name)
            return out(x)
        if name in ("exp", "sin", "cos", "tan", "tanh", "sinh", "cosh", "asin", "acos", "atan", "erf", "gamma"):
            try:
                return out(getattr(math, name)(x))
            except ValueError:
                return out(math.nan)
            except OverflowError:
                return out(math.inf if name != "sinh" or x > 0 else -math.inf)
        if name in ("cbrt", "exp2", "exp_m1", "ln_1p", "log10"):
            try:
                return out({"cbrt": lambda q: math.copysign(root3(abs(q)), q), "exp2": lambda q: 2.0 ** q, "exp_m1": math.expm1, "ln_1p": math.log1p,
                            "log10": math.log10}[name](x))
            except (ValueError, OverflowError):
                return out(math.inf if x > 0 else -math.inf if name != "log10" and x == -1 or x == 0 else math.nan)
        if name == "sin_cos":
            return TupV([out(math.sin(x)), out(math.cos(x))])
        if name == "hypot":
            return out2(math.hypot(x, a(0)))
        if name in ("sigmoid", "silu", "gelu", "softplus"):
            e = math.exp(-x) if x > -700 else math.inf
            return out({"sigmoid": 1 / (1 + e), "silu": x / (1 + e), "gelu": x * 0.5 * math.erfc(-x / math.sqrt(2)), "softplus": max(x, 0) + math.log1p(math.exp(-abs(x)))}[name])
        if name in ("ln", "log2"):
            if x <= 0:
                return out(-math.inf if x == 0 else math.nan)
            return out(math.log(x) if name == "ln" else math.log2(x))
        if name == "atan2":
            return out2(math.atan2(x, a(0)))
        if name == "pow":
            y = a(0)
            return out2(math.pow(x, y))
        if name in ("floor", "ceil", "trunc"):
            return out(math.copysign(float(getattr(math, name)(x)), x))
        if name == "round":
            return out(math.copysign(float(math.floor(Fraction(abs(x)) + Fraction(1, 2))), x))
        if name == "round_even":
            return out(math.copysign(float(round(Fraction(x))), x))
        if name == "sign":                                              # 2.1: 0.0 for 0.0, unlike signum
            if x == 0 and math.copysign(1, x) < 0:
                m.ask(line, "sign of -0.0")
            return out(math.copysign(1.0, x) if x else 0.0)
        if name == "lerp":
            b, k = a(0), a(1)
            q = "f64" if "f64" in nonlocal_t else r
            e = Fraction(x) + (Fraction(b) - Fraction(x)) * Fraction(k)
            y = fround(x + fround(fround(b - x, q) * k, q), q)
            if Fraction(y) != e:
                m.ask(line, "the last bits of lerp")
            return Flt(y, q)
        if name == "to_radians":
            return out(math.radians(x))
        if name == "to_degrees":
            return out(math.degrees(x))
        raise Exception(name)

    # characters: char of Unicode, u8 looks at ASCII (2.2)
    def char_method(self, v, name, n, env):
        m = self.m
        byte = isinstance(v, Int)
        c = chr(v.v if byte else v.c)
        asc = ord(c) < 128
        if byte and not asc:
            if name in ("upper", "lower"):
                return v
            return OptV(False, None, "int") if name == "digit" else False
        if name == "is_digit":
            return "0" <= c <= "9"
        if name == "is_alphabetic":
            return c.isalpha()
        if name == "is_alphanumeric":
            if not asc and c.isnumeric():
                m.ask(n.line, "is_alphanumeric of digits outside of ASCII")
            return c.isalnum()
        if name == "is_whitespace":
            return c.isspace()
        if name == "is_punctuation":
            if not asc or c in "$+<=>^`|~":
                m.ask(n.line, "is_punctuation of %r" % c)
            return asc and not c.isalnum() and " " < c <= "~"
        if name == "is_upper":
            return c.isupper()
        if name == "is_lower":
            return c.islower()
        if name in ("upper", "lower"):
            d = getattr(c, name)()
            if len(d) != 1:
                m.ask(n.line, "%s of %r has several characters" % (name, c))
                d = c
            return Int(ord(d), "u8") if byte else Char(ord(d))
        if name == "digit":
            b = 10
            if n.args:
                if n.args[0].name not in (None, "radix"):
                    raise Reject("E0", n.line, n.col, "to_digit(radix: …)")
                b = self.num_arg(n, 0, env)
            d = "0123456789abcdefghijklmnopqrstuvwxyz".find(c.lower())
            return OptV(True, Int(d, "int"), "int") if asc and 0 <= d < b else OptV(False, None, "int")
        raise Exception(name)

    # text
    WS = " \t\n\r\x0b\x0c"

    def str_method(self, p, v, name, n, f, env):
        m = self.m
        line, b = n.line, v.b

        def T(i=0):
            x = m.ev(n.args[i].e, env)
            if isinstance(x, Char):
                return chr(x.c).encode("utf-8")
            if not isinstance(x, Str):
                raise Reject("E03", n.args[i].e.line, n.args[i].e.col, "a text is wanted, found %s" % say(typeof(x)))
            return x.b

        def S(x):
            return Str(x, "str")

        def L(xs):
            it = IterV(lambda: iter([S(x) for x in xs]))
            return it
        if name == "len":
            return Int(len(b), "int")
        if name == "is_empty":
            return not b
        if name in ("trim", "trim_start", "trim_end"):
            s = v.s
            return S({"trim": s.strip, "trim_start": s.lstrip, "trim_end": s.rstrip}[name]())
        if name == "split":
            if not n.args:
                raise Reject("E03", line, f.col, "split needs its separator; write split_whitespace()")
            q = T()
            if not q:
                raise Trap(8, line, "split at the empty text")
            return L(b.split(q))
        if name in ("split_once", "rsplit_once"):
            q = T()
            i = b.find(q) if name == "split_once" else b.rfind(q)
            return OptV(False) if i < 0 else OptV(True, TupV([S(b[:i]), S(b[i + len(q):])]))
        if name == "lines":
            xs = b.replace(b"\r\n", b"\n").split(b"\n")
            return L(xs[:-1] if xs[-1] == b"" else xs)
        if name == "words":
            return L(v.s.split())
        if name == "chars":
            return IterV(lambda: iter([Char(ord(c)) for c in v.s]))
        if name == "bytes":
            return ListV([Int(x, "u8") for x in b], "u8", "run")
        if name in ("find", "rfind"):
            q = T()
            i = b.find(q) if name == "find" else b.rfind(q)
            return OptV(True, Int(i, "int"), "int") if i >= 0 else OptV(False, None, "int")
        if name == "contains":
            return T() in b
        if name == "starts_with":
            return b.startswith(T())
        if name == "ends_with":
            return b.endswith(T())
        if name in ("strip_prefix", "strip_suffix"):
            q = T()
            if name == "strip_prefix":
                return OptV(True, S(b[len(q):])) if b.startswith(q) else OptV(False, None, "str")
            return OptV(True, S(b[:len(b) - len(q)])) if b.endswith(q) else OptV(False, None, "str")
        if name == "replace":
            q, r = T(0), T(1)
            if not q:
                raise Trap(8, line, "replace of the empty text")
            return S(b.replace(q, r))
        if name == "repeat":
            k = self.num_arg(n, 0, env)
            if k < 0 or k * len(b) > 1 << 47:
                raise Trap(13, line, "a text of %d bytes" % (k * len(b)))
            return S(b * k)
        if name in ("upper", "lower"):
            return S(getattr(v.s, name)())
        if name == "cut":                                         # slice: positions move to the next smaller valid one, it never fails
            q = self.args(n, env, ["from", "to"])
            a, e = m.settle(m.ev(q[0], env), line).v, m.settle(m.ev(q[1], env), line).v if q[1] is not None else len(b)

            def valid(i):
                i = max(0, min(i, len(b)))
                while 0 < i < len(b) and b[i] & 0xC0 == 0x80:
                    i -= 1
                return i
            a, e = valid(a), valid(e)
            return S(b[a:max(a, e)])
        if name == "byte":
            i = self.num_arg(n, 0, env)
            if not 0 <= i < len(b):
                raise Trap(1, line, "index %d is outside 0..%d" % (i, len(b)))
            return Int(b[i], "u8")
        if v.t == "String" and name in ("write", "line", "pad", "clear", "push", "pop", "insert", "truncate", "reserve"):
            m.need_mut(p, f)
            if name == "clear":
                p.set(Str(b"", "String"))
                return UNIT
            if name == "pad":
                p.set(Str(b + b" " * max(0, self.num_arg(n, 0, env)), "String"))
                return UNIT
            if name == "push":
                c = m.ev(n.args[0].e, env)
                if not isinstance(c, Char):
                    raise Reject("E03", line, n.col, "push takes a char; write s += …")
                p.set(Str(p.get().b + chr(c.c).encode("utf-8"), "String"))
                return UNIT
            if name == "pop":
                s = v.s
                p.set(Str(s[:-1], "String"))
                return OptV(True, Char(ord(s[-1])), "char") if s else OptV(False, None, "char")
            if name == "reserve":
                self.num_arg(n, 0, env)
                return UNIT
            if name in ("insert", "truncate"):
                i = self.num_arg(n, 0, env)
                if name == "truncate" and i >= len(b):
                    return UNIT
                if not 0 <= i <= len(b) or 0 < i < len(b) and b[i] & 0xC0 == 0x80:
                    raise Trap(10, line, "%d is no position between two characters of a text of %d bytes" % (i, len(b)))
                x = T(1) if name == "insert" else b""
                p.set(Str(b[:i] + x + b[i:] if name == "insert" else b[:i], "String"))
                return UNIT
            x = m.settle(m.ev(n.args[0].e, env, "str"), line) if n.args else Str(b"")
            if not isinstance(x, (Str, Char)):
                raise Reject("E03", n.args[0].line, n.args[0].col, "%s takes a text; write f\"{…}\"" % name)
            x = m.text(x, line)
            p.set(Str(p.get().b + x.encode("utf-8") + (b"\n" if name == "line" else b""), "String"))
            return UNIT
        return None

    # options and results (2.3)
    def opt_method(self, p, v, name, n, f, env):
        m = self.m
        line = n.line
        if name == "is_some":
            return v.some
        if name == "is_none":
            return not v.some
        if name in ("unwrap", "expect"):
            if not v.some:
                raise Trap(15, line, m.text(m.ev(n.args[0].e, env), line) if name == "expect" else "None")
            return v.v
        if name == "map":
            g = self.fun(n, 0, env)
            return OptV(True, g(v.v)) if v.some else OptV(False)
        if name == "and_then":
            g = self.fun(n, 0, env)
            r = g(v.v) if v.some else OptV(False)
            if not isinstance(r, OptV):
                raise Reject("E03", line, n.col, "the closure of and_then gives an option")
            return r
        if name == "filter":
            g = self.fun(n, 0, env)
            return v if v.some and self.test(g, v.v) else OptV(False, None, v.t)
        if name == "ok_or":
            e = m.settle(m.own(n.args[0].e, env), line)
            return ResV(True, v.v, (v.t, None)) if v.some else ResV(False, e, (v.t, None))
        if name == "take":
            m.need_mut(p, f)
            p.set(OptV(False, None, v.t))
            return copyv(v)
        raise Exception(name)

    def res_method(self, v, name, n, env):
        m = self.m
        line = n.line
        if name == "is_ok":
            return v.ok
        if name == "is_err":
            return not v.ok
        if name in ("unwrap", "expect"):
            if not v.ok:
                raise Trap(15, line, m.text(m.ev(n.args[0].e, env), line) if name == "expect" else m.text(v.v, line))
            return v.v
        if name == "map":
            return ResV(True, self.fun(n, 0, env)(v.v), (None, v.t[1])) if v.ok else ResV(False, v.v, (None, v.t[1]))
        if name == "map_err":
            return v if v.ok else ResV(False, self.fun(n, 0, env)(v.v), (v.t[0], None))
        if name == "ok":
            return OptV(True, v.v, v.t[0]) if v.ok else OptV(False, None, v.t[0])
        if name == "ignore":
            return UNIT
        if name == "err":
            return OptV(False, None, v.t[1]) if v.ok else OptV(True, v.v, v.t[1])
        if name == "and_then":
            if not v.ok:
                return ResV(False, v.v, (None, v.t[1]))
            r = self.fun(n, 0, env)(v.v)
            if not isinstance(r, ResV):
                raise Reject("E03", line, n.col, "the closure of and_then gives a result")
            return r
        if name == "context":
            t = m.conv(m.ev(n.args[0].e, env), "str", line).s
            return v if v.ok else ResV(False, self.in_front(m.conv_err(v.v, "Error", line, n.col), t), (v.t[0], "Error"))
        raise Exception(name)

    def in_front(self, e, t):
        """x.context(t): the same error with a text in front of its text."""
        return ErrorV("%s: %s" % (t, e.text), e.kind, e.cause, tuple(set(e.unsure) | {"text"}))

    def duration_text(self, v, line):
        """2.3: one unit: h or min when their number is whole, otherwise the largest of s ms us ns in which it is at least 1 and has at most three places."""
        x = v.ns
        if x == 0:
            return "0s"
        for u, k in (("h", "hours"), ("min", "mins")):
            if x % DurV.UNITS[k] == 0:
                return "%d%s" % (x // DurV.UNITS[k], u)
        for u, k in (("s", "secs"), ("ms", "millis"), ("us", "micros"), ("ns", "nanos")):
            q = Fraction(abs(x), DurV.UNITS[k])
            if q >= 1 and (q * 1000).denominator == 1:
                a, b = divmod(int(q * 1000), 1000)
                return "%s%d%s%s" % ("-" if x < 0 else "", a, (".%03d" % b).rstrip("0") if b else "", u)

    def to_json(self, v, line, col=0):
        """2.6: a number, text, bool, None, list, map with text keys and structure become a Json where one is wanted."""
        import jsonm
        return JsonV(jsonm.of(self.m, self.m.settle(v, line), line, col))

    # runs and lists
    def setall(self, v, new):
        for i, x in enumerate(new):
            v.items[i] = x

    def sort(self, xs, less):
        """Stable; less(a, b): does a come before b?"""
        def c(a, b):
            return -1 if less(a, b) else 1 if less(b, a) else 0
        return sorted(xs, key=functools.cmp_to_key(c))

    def order(self, name, n, env, line):
        """The function `does a come before b` of sort, sort_by, sort_by_key and their relatives."""
        m = self.m
        if name.endswith("_by_key"):
            g = self.fun(n, 0, env)
            return lambda a, b: m.compare(g(a), g(b), line, total=True) < 0
        if name.endswith("_by"):
            g = self.fun(n, 0, env)
            return lambda a, b: self.before(g(a, b), line)
        return lambda a, b: m.compare(a, b, line, total=True) < 0

    def run_method(self, p, v, name, n, f, env, want):
        m = self.m
        line, xs = n.line, v.items
        N0 = len(xs)
        t = v.t if v.t is not None else typeof(xs[0]) if N0 else None

        def I(x):
            return Int(x, "int")

        def grow(new, ty=None):
            """The list gets other elements: always through the place, so that nobody else sees it."""
            q = p.get()
            q.items = new
            if q.t is None and ty is not None:
                q.t = ty
            if q.t is None and new:
                q.t = typeof(new[0])
        if name == "len":
            return I(N0)
        if name == "is_empty":
            return N0 == 0
        if name in ("first", "last"):
            return OptV(True, xs[0 if name == "first" else N0 - 1], t) if N0 else OptV(False, None, t)
        if name == "get":
            i = self.num_arg(n, 0, env)
            return OptV(True, xs[i], t) if 0 <= i < N0 else OptV(False, None, t)
        if name == "contains":
            x = m.own(n.args[0].e, env, t)
            return any(m.eq(y, x, line, n.col) for y in xs)
        if name == "find" or name == "position":
            return None                               # as in chains
        if name == "binary_search":
            x = m.own(n.args[0].e, env, t)
            lo_, hi_ = 0, N0
            while lo_ < hi_:
                mid = (lo_ + hi_) // 2
                if m.compare(xs[mid], x, line, True) < 0:
                    lo_ = mid + 1
                else:
                    hi_ = mid
            hit = lo_ < N0 and m.compare(xs[lo_], x, line, True) == 0
            return OptV(True, I(lo_), "int") if hit else OptV(False, None, "int")
        if name in ("lower_bound", "upper_bound"):
            x = m.own(n.args[0].e, env, t)
            c = [m.compare(y, x, line, True) for y in xs]
            if c != sorted(c):
                raise Ask(line, "%s in a run that is not sorted" % name)
            return I(sum(1 for y in c if y < 0 or y == 0 and name == "upper_bound"))
        if name == "partition_point":
            g = self.fun(n, 0, env)
            c = [self.test(g, y) for y in xs]
            if c != sorted(c, reverse=True):
                raise Ask(line, "partition_point in a run that is not partitioned")
            return I(sum(c))
        if name == "is_sorted":
            c = [m.compare(a, b, line) for a, b in zip(xs, xs[1:])]
            return all(y is not None and y <= 0 for y in c)
        if name == "remainder":
            k = self.num_arg(n, 0, env)
            if k < 1:
                raise Trap(8, line, "remainder(%d)" % k)
            return ListV(SliceView(xs, N0 - N0 % k, N0), t, "run")
        if name == "split":
            k = self.num_arg(n, 0, env)
            if not 0 <= k <= N0:
                raise Trap(10, line, "split at %d of %d" % (k, N0))
            return TupV([ListV(SliceView(xs, 0, k), t, "mrun"), ListV(SliceView(xs, k, N0), t, "mrun")])
        if name in ("chunks", "windows"):
            return None
        if name == "starts_with":
            o = m.ev(n.args[0].e, env, ("run", t))
            return len(o.items) <= N0 and all(m.eq(a, b, line, n.col) for a, b in zip(xs, o.items))
        if name == "join":
            return None
        if name == "concat":
            return ListV([copyv(x) for y in xs for x in y.items], t[1] if isinstance(t, tuple) else None, "List")
        if name in ("sorted", "sorted_by", "sorted_by_key"):
            return ListV(self.sort([copyv(x) for x in xs], self.order(name, n, env, line)), t, "List")
        # everything below changes the run
        m.need_mut(p, f)
        if v.k == "run" and not isinstance(p.cell(), type(None)) and p.cell().place is None and p.cell().v is v:
            raise Reject("E0", f.line, f.col, "a [T] does not change")
        if name == "reverse":
            self.setall(v, list(xs)[::-1])
        elif name == "rotate":
            k = self.num_arg(n, 0, env)
            k = (k if f.name != "rotate_right" else -k) % max(1, N0)
            ys = list(xs)
            self.setall(v, ys[k:] + ys[:k])
        elif name == "fill":
            x = m.own(n.args[0].e, env, t)
            self.setall(v, [copyv(x) for _ in range(N0)])
        elif name == "copy_from":
            o = m.own(n.args[0].e, env, ("run", t))
            if len(o.items) != N0:
                raise Trap(10, line, "copy_from of %d elements into %d" % (len(o.items), N0))
            self.setall(v, [copyv(x) for x in o.items])
        elif name == "swap":
            i, j = self.num_arg(n, 0, env), self.num_arg(n, 1, env)
            for k in (i, j):
                if not 0 <= k < N0:
                    raise Trap(1, line, "index %d is outside 0..%d" % (k, N0))
            xs[i], xs[j] = xs[j], xs[i]
        elif name in ("sort", "sort_by", "sort_by_key"):
            self.setall(v, self.sort([copyv(x) for x in xs], self.order(name, n, env, line)))
        elif name == "get_two":
            i, j = self.num_arg(n, 0, env), self.num_arg(n, 1, env)
            for k in (i, j):
                if not 0 <= k < N0:
                    raise Trap(1, line, "index %d is outside 0..%d" % (k, N0))
            if i == j:
                raise Trap(8, line, "pair_mut of the same element %d" % i)
            from interp import IdxP
            return TupV([PlaceV(IdxP(p, [Int(k, "int")], line, m)) for k in (i, j)])
        elif v.k != "List":
            raise Reject("E02", f.line, f.col, "%s has no method %s; only a List grows" % (say(typeof(v)), name))
        elif name == "push":
            x = m.own(n.args[0].e, env, v.t if v.t is not None else t)
            x = m.settle(x, line)
            q = p.get()
            if q.t is None:
                q.t = typeof(x)
            q.items = list(q.items) + [m.conv(x, q.t, line)] if isinstance(q.items, SliceView) else q.items
            if not isinstance(q.items, SliceView):
                q.items.append(x)
        elif name == "pop":
            if not N0:
                return OptV(False, None, t)
            return OptV(True, xs.pop(), t)
        elif name == "insert":
            i = self.num_arg(n, 0, env)
            x = m.settle(m.own(n.args[1].e, env, t), line)
            if not 0 <= i <= N0:
                raise Trap(1, line, "insert at %d of %d" % (i, N0))
            grow(xs[:i] + [x] + xs[i:])
        elif name in ("remove", "swap_remove"):
            i = self.num_arg(n, 0, env)
            if not 0 <= i < N0:
                raise Trap(1, line, "index %d is outside 0..%d" % (i, N0))
            x = xs[i]
            if name == "remove":
                del xs[i]
            else:
                xs[i] = xs[-1]
                xs.pop()
            return x
        elif name == "truncate":
            k = self.num_arg(n, 0, env)
            if k < 0:
                raise Trap(13, line, "truncate with a negative length")
            grow(xs[:k])
        elif name == "clear":
            grow([])
        elif name == "extend":
            e = n.args[0].e
            o = m.ev(e, env, ("List", t) if t is not None else None)
            if isinstance(o, Str) and t in ("u8", None):
                o = ListV([Int(b, "u8") for b in o.b], "u8")
            if isinstance(o, (IterV, RangeV, SetV, DequeV)):
                m.ask(line, "extend with something that is no run") if not isinstance(o, IterV) else None
            new = [m.settle(copyv(m.conv(x, t, line) if t is not None else x), line) for x in self.iterate(o, line)]
            grow(list(p.get().items) + new, typeof(o)[1] if isinstance(o, ListV) else None)
        elif name == "retain":
            g = self.fun(n, 0, env)
            grow([x for x in xs if self.test(g, x)])
        elif name == "reserve":
            self.num_arg(n, 0, env)
        elif name == "resize":
            k = self.num_arg(n, 0, env)
            x = m.own(n.args[1].e, env, t)
            if k < 0:
                raise Trap(13, line, "resize with a negative length")
            grow((xs + [copyv(m.settle(x, line)) for _ in range(k - N0)])[:k], typeof(x))
        else:
            raise Exception(name)
        return UNIT

    # maps, sets, queues, heaps, pools
    def map_method(self, p, v, name, n, f, env):
        m = self.m
        line = n.line
        ty = typeof(v)

        def key():
            return m.settle(m.own(n.args[0].e, env, v.kt), line)
        if name == "len":
            return Int(len(v.d), "int")
        if name == "is_empty":
            return not v.d
        if name == "get":
            k = hkey(key())
            return OptV(True, v.d[k][1], ty[2]) if k in v.d else OptV(False, None, ty[2])
        if name == "contains":
            return hkey(key()) in v.d
        if name in ("keys", "values"):
            i = 0 if name == "keys" else 1
            ps = [copyv(x[i]) for x in v.pairs()]
            return IterV(lambda: iter(ps))
        m.need_mut(p, f)
        if name == "clear":
            v.d.clear()
            return UNIT
        if name == "insert":
            k, x = key(), m.settle(m.own(n.args[1].e, env, v.vt), line)
            h = hkey(k)
            old = v.d.get(h)
            r = OptV(True, old[1], ty[2]) if old else OptV(False, None, ty[2])
            if old:
                v.d[h] = [old[0], x]
            else:
                v.d[h] = [k, x]
            return r
        if name == "remove":
            old = v.d.pop(hkey(key()), None)
            return OptV(True, old[1], ty[2]) if old else OptV(False, None, ty[2])
        if name == "retain":
            g = self.fun(n, 0, env)
            for h in [h for h, q in v.d.items() if not self.test(g, copyv(q[0]), copyv(q[1]))]:
                del v.d[h]
            return UNIT
        raise Ask(line, "entry as a value")

    def ends_of(self, v, name, n, env):
        """first, last and range of a SortedMap or SortedSet."""
        m = self.m
        ps = [TupV([copyv(a), copyv(b)]) for a, b in v.pairs()] if isinstance(v, MapV) else [copyv(x) for x in v.members()]
        if name in ("first", "last"):
            return OptV(True, ps[0 if name == "first" else -1]) if ps else OptV(False)
        t = typeof(v)[1]
        a, b = (m.settle(m.own(x.e, env, t), n.line) for x in n.args)
        k = (lambda q: q.items[0]) if isinstance(v, MapV) else lambda q: q
        r = [q for q in ps if m.compare(a, k(q), n.line) <= 0 and m.compare(k(q), b, n.line) < 0]
        return IterV(lambda: iter(r))

    def set_method(self, p, v, name, n, f, env):
        m = self.m
        if name in ("union", "intersection", "difference", "is_subset"):
            o = m.ev(n.args[0].e, env)
            if not isinstance(o, SetV):
                raise Reject("E03", n.args[0].line, n.args[0].col, "a set is wanted")
            if name == "is_subset":
                return set(v.d) <= set(o.d)
            r = {h: copyv(x) for h, x in v.d.items() if name == "union" or (h in o.d) is (name == "intersection")}
            if name == "union":
                for h, x in o.d.items():
                    r.setdefault(h, copyv(x))
            return SetV(r, v.t or o.t, v.k)
        if name == "len":
            return Int(len(v.d), "int")
        if name == "is_empty":
            return not v.d
        if name != "contains":
            m.need_mut(p, f)
        if name == "clear":
            v.d.clear()
            return UNIT
        x = m.settle(m.own(n.args[0].e, env, v.t), n.line)
        h = hkey(x)
        if name == "contains":
            return h in v.d
        if name == "insert":
            new = h not in v.d
            v.d.setdefault(h, x)
            return new
        return v.d.pop(h, None) is not None

    def deque_method(self, p, v, name, n, f, env):
        m = self.m
        t = typeof(v)[1]
        xs = v.items
        if name in ("push", "pop"):
            raise Reject("E0fix" if name == "push" else "E02", f.line, f.col, "push_back, push_front, pop_back, pop_front")
        if name == "len":
            return Int(len(xs), "int")
        if name == "is_empty":
            return not xs
        if name in ("front", "back"):
            return OptV(True, xs[0 if name == "front" else -1], t) if xs else OptV(False, None, t)
        if name == "get":
            i = self.num_arg(n, 0, env)
            return OptV(True, xs[i], t) if 0 <= i < len(xs) else OptV(False, None, t)
        if name == "contains":
            x = m.own(n.args[0].e, env, t)
            return any(m.eq(x, y, n.line, 0) for y in xs)
        m.need_mut(p, f)
        if name == "clear":
            xs.clear()
            return UNIT
        if name in ("push_back", "push_front"):
            x = m.settle(m.own(n.args[0].e, env, t), n.line)
            if v.t is None:
                v.t = typeof(x)
            xs.insert(len(xs) if name == "push_back" else 0, x)
            return UNIT
        return OptV(True, xs.pop(0 if name == "pop_front" else -1), t) if xs else OptV(False, None, t)

    def heap_method(self, p, v, name, n, f, env):
        m = self.m
        t = typeof(v)[1]
        xs = v.items
        if name == "len":
            return Int(len(xs), "int")
        if name == "is_empty":
            return not xs
        if name == "push":
            m.need_mut(p, f)
            x = m.settle(m.own(n.args[0].e, env, t), n.line)
            if v.t is None:
                v.t = typeof(x)
            xs.append(x)
            return UNIT
        if name == "clear":
            m.need_mut(p, f)
            xs.clear()
            return UNIT
        if not xs:
            return OptV(False, None, t)
        b = 0
        for i in range(1, len(xs)):
            c = m.compare(xs[i], xs[b], n.line, True)
            if c < 0 and v.order == "MinHeap" or c > 0 and v.order == "MaxHeap":
                b = i
        if name == "peek":
            return OptV(True, xs[b], t)
        m.need_mut(p, f)
        return OptV(True, xs.pop(b), t)

    def pool_method(self, p, v, name, n, f, env):
        m = self.m
        if name == "add":
            m.need_mut(p, f)
            x = m.settle(m.own(n.args[0].e, env, v.t), n.line)
            v = p.get()
            if v.free:
                i = v.free.pop()
                v.slots[i][1] = x
            else:
                i = len(v.slots)
                v.slots.append([1, x])
            return HandleV(i, v.slots[i][0], v.t)
        if name == "len":
            return Int(sum(1 for s in v.slots if s[1] is not None), "int")
        if name == "clear":
            m.need_mut(p, f)
            v.free = [i for i, s in enumerate(v.slots)]
            v.slots[:] = [[g + (x is not None), None] for g, x in v.slots]
            return UNIT
        if name == "is_empty":
            return all(s[1] is None for s in v.slots)
        if name == "iter":
            ps = [TupV([HandleV(i, g, v.t), copyv(x)]) for i, (g, x) in enumerate(v.slots) if x is not None]
            return IterV(lambda: iter(ps))
        h = m.ev(n.args[0].e, env)
        ok = isinstance(h, HandleV) and h.i < len(v.slots) and v.slots[h.i][0] == h.g and v.slots[h.i][1] is not None
        if name == "contains":
            return ok
        if name == "get":
            return OptV(True, v.slots[h.i][1], v.t) if ok else OptV(False, None, v.t)
        m.need_mut(p, f)
        if not ok:
            return OptV(False, None, v.t)
        x = v.slots[h.i][1]
        v.slots[h.i] = [h.g + 1, None]
        v.free.append(h.i)
        return OptV(True, x, v.t)

    def field_method(self, o, name, n, env):
        from interp import FieldP, TupP
        m = self.m
        if name == "attr":                                         # the text of an attribute @name("…") in front of it
            return self.attribute(o.d, m.conv(m.ev(n.args[0].e, env), "str", n.line).s, n.line)
        if o.k in ("field", "part", "item"):
            if name == "get":
                x = m.ev(n.args[0].e, env)
                if o.k == "part" and (not isinstance(x, EnumV) or x.i != o.t[1]):
                    raise Trap(16, n.line, "the value is another variant than the one of this description")
                return x.f[o.d.name] if o.k == "field" else x.p[o.i] if o.k == "part" else x.items[o.i]
            if name == "at" and o.k in ("field", "item"):
                a = n.args[0].e
                if a.k != "mut":
                    raise Reject("E0fix", a.line, a.col, "write mut in front of the argument")
                p = m.place(a.place, env)
                m.need_mut(p, a)
                return PlaceV(FieldP(p, o.d.name, n.line, m) if o.k == "field" else TupP(p, o.i, n.line))
            if name == "default":
                from interp import Env, Frame
                t = self.field_type(o)
                return m.conv(m.ev(o.d.default, Env(None, Frame(None, o.t[1].mod, {})), t), t, n.line, 0, o.d.default)
        if o.k == "variant" and name == "is":
            return m.ev(n.args[0].e, env).i == o.i
        if o.k == "variant" and name == "partial" and not n.args:
            return PartV(("adt",) + tuple(o.t[1:]), {}, o.i)
        raise Ask(n.line, "%s of a description" % name)

    def attribute(self, d, name, line):
        for a in getattr(d, "attrs", None) or []:
            if a[0] == name:
                if not a[1]:
                    return OptV(True, Str(""), "str")
                e = a[1][0].e
                return OptV(True, Str(e.name if e.k == "name" else self.m.text(self.m.settle(self.constant(e), line), line)), "str")
        return OptV(False, None, "str")

    def partial(self, p, v, name, n, f, env):
        """Partial<T> of 7.1: set, has, finish. finish takes defaults and names the field that is missing."""
        from interp import Env, Frame
        m, d = self.m, v.t[1] if isinstance(v.t, tuple) and v.t[0] == "adt" else None
        if name == "finish" and v.i is not None:
            x = d.variants[v.i]
            fr = Frame(None, d.mod, dict(zip([g.name for g in d.gens], v.t[2])), v.t)
            out = []
            for i, q in enumerate(x.fields):
                k = q.name or str(i)
                if k in v.f:
                    out.append(copyv(v.f[k]))
                elif q.default is not None:
                    t = m.ty(q.ty, fr)
                    out.append(m.conv(m.ev(q.default, Env(None, fr), t), t, n.line))
                else:
                    return ResV(False, ErrorV("%s is missing" % k, "Format", unsure=("text", "kind")), (v.t, "Error"))
            return ResV(True, EnumV(d, v.t[2], v.i, out), (v.t, "Error"))
        if name == "finish":
            if d is None:
                items = [v.f.get(str(i)) for i in range(len(v.t[1]))]
                if None in items:
                    return ResV(False, ErrorV("the part %d is missing" % items.index(None), "Format", unsure=("text", "kind")), (v.t, "Error"))
                return ResV(True, TupV(items), (v.t, "Error"))
            fr = Frame(None, d.mod, dict(zip([g.name for g in d.gens], v.t[2])), v.t)
            out = {}
            for q in d.fields:
                if q.name in v.f:
                    out[q.name] = copyv(v.f[q.name])
                elif q.default is not None:
                    t = m.ty(q.ty, fr)
                    out[q.name] = m.conv(m.ev(q.default, Env(None, fr), t), t, n.line)
                else:
                    return ResV(False, ErrorV("%s is missing" % q.name, "Format", unsure=("text", "kind")), (v.t, "Error"))
            r = StructV(d, v.t[2], out)
            try:
                m.struct_invariant(r, n.line, "in finish")
            except Trap as e:
                return ResV(False, ErrorV(e.msg, "Format", unsure=("text", "kind")), (v.t, "Error"))
            return ResV(True, r, (v.t, "Error"))
        q = m.ev(n.args[0].e, env)
        if not isinstance(q, FieldD):
            raise Reject("E03", n.args[0].line, n.args[0].col, "the description of a field is wanted")
        k = q.d.name or str(q.i)
        if name == "has":
            return k in v.f
        m.need_mut(p, f)
        t = self.field_type(q)
        e = n.args[1].e
        v.f[k] = copyv(m.conv(m.ev(e, env, t), t, e.line, e.col, e))
        return UNIT

    # ---- functions that are asked for their parameters (7.1)
    def args_type(self, t, line):
        """Args<F>: the structure made of the parameters of a function."""
        if not (isinstance(t, tuple) and t[0] == "item"):
            raise Reject("E03", line, 0, "Args<F> needs the type of a function that has a name")
        d = t[1]
        if getattr(d, "as_struct", None) is None:
            fs = [N("field", p, name=p.name, ty=p.ty, default=p.default, attrs=getattr(p, "attrs", []), doc=getattr(p, "doc", None)) for p in d.params]
            s = N("struct", d, name="Args<%s>" % d.name, gens=[], fields=fs, tuple=False, invs=[], fns=[], attrs=[])
            s.mod, s.cell, s.of = d.mod, None, d
            d.as_struct = s
        return ("adt", d.as_struct, ())

    # ---- chains (2.5)
    def chain(self, v, name, n, env, want):
        m = self.m
        line = n.line
        if name in CHAIN:
            src = v if isinstance(v, (IterV, RangeV)) else copyv(v)

            def it():
                return self.iterate(src, line)
            sq = self.seq(v, line)
            mk = self.adaptor(name, it, n, env, line, src)
            if name == "zip" and sq and not self.seq(m.ev(n.args[0].e, env), line):
                sq = False
            if sq and name in ("map", "zip", "enumerate", "rev", "step", "skip", "take", "windows", "chunks", "array_chunks"):
                mk.seq = True
            holes = getattr(src.make, "holes", None) if isinstance(src, IterV) and src.pos == 0 else None
            if (sq or holes) and name in ("filter", "filter_map") or holes and name == "map":
                base = holes or it
                again = self.adaptor(name, lambda: iter(()), n, env, line, src)
                mk.holes = lambda: again.each(base())
            bad = any(self.effect_in(a.e, env) for a in n.args)
            return IterV(mk, 0, bad or isinstance(src, IterV) and src.impure)
        return self.end(name, v, n, env, want, line)

    def effect_in(self, e, env):
        """Has the closure or function e an effect, or does it change a variable (2.5)?"""
        m = self.m
        if e.k == "closure":
            return m.impure(e.body, env)
        if e.k == "name":
            if e.name == "print":
                return True
            c = env.find(e.name)
            if c is not None:
                return isinstance(c.get(), Clos) and m.impure(c.get().node.body, c.get().env)
            return any(d.k == "fn" and m.impure_fn(d) for d in m.names.get(e.name, []) if not isinstance(d, tuple))
        return False

    def adaptor(self, name, it, n, env, line, src):
        m = self.m
        if name in ("map", "filter", "filter_map"):
            g = self.fun(n, 0, env)

            def each(xs):
                """With holes: an element that fails is a round that adds nothing."""
                for x in xs:
                    if x is HOLE:
                        yield x
                    elif name == "map":
                        yield g(x)
                    elif name == "filter":
                        yield x if self.test(g, x) else HOLE
                    else:
                        r = g(x)
                        if not isinstance(r, OptV):
                            raise Reject("E03", line, 0, "the closure of filter_map gives an option")
                        yield r.v if r.some else HOLE

            def mk():
                return (x for x in each(it()) if x is not HOLE)
            mk.each = each
            return mk
        if name in ("flat_map", "skip_while", "take_while", "inspect"):
            g = self.fun(n, 0, env)

            def mk():
                state = name == "skip_while"
                for x in it():
                    if name == "flat_map":
                        yield from self.iterate(g(x), line)
                    elif name == "skip_while":
                        state = state and self.test(g, x)
                        if not state:
                            yield x
                    elif name == "take_while":
                        if not self.test(g, x):
                            return
                        yield x
                    else:
                        g(x)
                        yield x
            return mk
        if name in ("skip", "take", "step", "windows", "chunks", "array_chunks"):
            if name == "array_chunks":
                if n.f.k != "inst" or len(n.f.types) != 1:
                    raise Ask(line, "array_chunks without its number")
                k = m.ty(n.f.types[0], env.fr)[1]
            else:
                k = self.num_arg(n, 0, env)
            if k < (0 if name in ("skip", "take") else 1):
                raise Trap(13 if name in ("skip", "take") else 8, line, "%s(%d)" % (name, k))
            t = src.t if isinstance(src, ListV) else None

            def mk():
                if name == "take":
                    if k == 0:
                        return
                    for i, x in enumerate(it()):
                        yield x
                        if i + 1 == k:
                            return
                    return
                if name == "skip":
                    for i, x in enumerate(it()):
                        if i >= k:
                            yield x
                    return
                if name == "step":
                    for i, x in enumerate(it()):
                        if i % k == 0:
                            yield x
                    return
                xs = list(it())
                if name == "array_chunks":
                    for i in range(0, len(xs) - k + 1, k):
                        yield ListV(xs[i:i + k], t, "arr")
                    return
                if name == "windows":
                    for i in range(len(xs) - k + 1):
                        yield ListV(xs[i:i + k], t, "run")
                else:
                    for i in range(0, len(xs), k):
                        yield ListV(xs[i:i + k], t, "run")
            return mk
        if name in ("zip", "chain"):
            o = m.ev(n.args[0].e, env)
            o = o if isinstance(o, (IterV, RangeV)) else copyv(m.settle(o, line))
            if name == "zip":
                def mk():
                    a, b = it(), self.iterate(o, line)
                    while True:
                        try:
                            x = next(a)
                            y = next(b)
                        except StopIteration:
                            return
                        yield TupV([copyv(x), copyv(y)])
            else:
                def mk():
                    yield from it()
                    yield from self.iterate(o, line)
            return mk
        if name == "scan":
            a0 = self.arg(n, 0, env)
            g = self.fun(n, 1, env)

            def mk():
                a = a0
                for x in it():
                    a = g(a, x)
                    yield a
            return mk

        def mk():
            if name == "enumerate":
                for i, x in enumerate(it()):
                    yield TupV([Int(i, "int"), x])
            elif name == "rev":
                yield from list(it())[::-1]
            else:                                     # dedup
                last = None
                for x in it():
                    if last is None or not m.eq(last, x, line, 0):
                        yield x
                    last = x
        return mk

    def gather(self, it, w, line):
        """collect() into the wanted container."""
        m = self.m
        k = w[0] if isinstance(w, tuple) else w
        if k == "String":
            s = b""
            for x in it:
                s += chr(x.c).encode("utf-8") if isinstance(x, Char) else x.b
            return Str(s, "String")
        xs = [m.settle(copyv(x), line) for x in it]
        if k in ("Map", "SortedMap"):
            v = MapV(None, w[1], w[2], k)
            for x in xs:
                if not isinstance(x, TupV) or len(x.items) != 2:
                    raise Reject("E03", line, 0, "a map is made of pairs")
                a, b = (m.conv(y, t, line) if t is not None else y for y, t in zip(x.items, w[1:3]))
                h = hkey(a)
                if h in v.d:
                    v.d[h][1] = b
                else:
                    v.d[h] = [a, b]
            return v
        if k in ("Set", "SortedSet"):
            v = SetV(None, w[1], k)
            for x in xs:
                x = m.conv(x, w[1], line) if w[1] is not None else x
                v.d.setdefault(hkey(x), x)
            return v
        if k == "Deque":
            return DequeV([m.conv(x, w[1], line) if w[1] is not None else x for x in xs], w[1])
        if k in ("MinHeap", "MaxHeap"):
            return HeapV([m.conv(x, w[1], line) if w[1] is not None else x for x in xs], w[1], k)
        t = w[1] if isinstance(w, tuple) and k in ("List", "run") else None
        if t is not None:
            xs = [m.conv(x, t, line) for x in xs]
        return ListV(xs, t if t is not None else typeof(xs[0]) if xs else None, "List")

    def end(self, name, v, n, env, want, line):
        m = self.m
        it = self.iterate(v, line)
        w = m.under(want)
        I = lambda x: Int(x, "int")
        if name == "collect":
            if n.args:
                raise Reject("E03", line, n.col, "collect() has no arguments")
            k = w[0] if isinstance(w, tuple) else w
            return self.gather(it, w if k in ("Map", "SortedMap", "Set", "SortedSet", "Deque", "MinHeap", "MaxHeap", "String", "List", "run") else "List", line)
        if name == "count":
            if n.args:
                raise Reject("E03", line, n.col, "count() has no arguments; write .filter(…).count()")
            return I(sum(1 for _ in it))
        if name in ("any", "all"):
            g = self.fun(n, 0, env) if n.args else lambda x: x
            for x in it:
                if self.test(g, x) is (name == "any"):
                    return name == "any"
            return name == "all"
        if name in ("find", "position"):
            g = self.fun(n, 0, env)
            for i, x in enumerate(it):
                if self.test(g, x):
                    return OptV(True, x if name == "find" else I(i))
            return OptV(False, None, None if name == "find" else "int")
        if name == "for_each":
            g = self.fun(n, 0, env)
            for x in it:
                g(x)
            return UNIT
        if name == "fold":
            e = n.args[0].e
            a = m.own(e, env, w if want is not None and (w in INTS or w in FLOATS) else None)
            g = self.fun(n, 1, env)
            lit = isinstance(a, (Int, Flt)) and a.t in ("lit", "flit")
            for x in it:
                r = g(a, x)
                if lit and isinstance(r, (Int, Flt)):
                    a = r if isinstance(a, Int) and isinstance(r, Int) else r if isinstance(r, Flt) and isinstance(a, Flt) else r
                else:
                    a = m.conv(r, typeof(a), line) if not isinstance(r, (OptV, ResV)) else r
            return m.settle(a, line)
        if name == "reduce":
            g = self.fun(n, 0, env)
            a = next(it, None)
            if a is None:
                return OptV(False)
            for x in it:
                a = g(a, x)
            return OptV(True, a)
        if name == "first":
            x = next(it, None)
            return OptV(True, x) if x is not None else OptV(False)
        if name == "last":
            a = None
            for a in it:
                pass
            return OptV(True, a) if a is not None else OptV(False)
        if name == "nth":
            k = self.num_arg(n, 0, env)
            if k < 0:
                raise Trap(13, line, "nth with a negative number")
            for i, x in enumerate(it):
                if i == k:
                    return OptV(True, x)
            return OptV(False)
        if name in ("min", "max", "min_by", "max_by", "min_by_key", "max_by_key"):
            # of equal elements the first; a number wins over NaN (2.5)
            less = self.order(name, n, env, line)
            best = None
            for x in it:
                x = m.settle(x, line)
                if best is None:
                    best = x
                    continue
                if name in ("min", "max") and isinstance(x, Flt) and isinstance(best, Flt):
                    if x.v != x.v:
                        continue
                    if best.v != best.v:
                        best = x
                        continue
                a, b = less(x, best), less(best, x)
                if a if name.startswith("min") else b:
                    best = x
            return OptV(True, best) if best is not None else OptV(False, None, None)
        if name == "join":
            sep = m.ev(n.args[0].e, env) if n.args else Str("")
            out = []
            for x in it:
                if not isinstance(x, Str):
                    m.ask(line, "join of elements that are no text")
                    x = Str(m.text(x, line))
                out.append(x.b)
            return Str(sep.b.join(out))
        if name == "partition":
            g = self.fun(n, 0, env)
            a, b = [], []
            for x in it:
                (a if self.test(g, x) else b).append(x)
            t = v.t if isinstance(v, ListV) else None
            return TupV([ListV(a, t, "List"), ListV(b, t, "List")])
        if name == "unzip":
            xs = list(it)
            return TupV([ListV([x.items[i] for x in xs], None, "List") for i in (0, 1)])
        if name == "to_map":
            if n.args:
                raise Reject("E03", line, n.col, "to_map() has no arguments")
            w = w if isinstance(w, tuple) and w[0] in ("Map", "SortedMap") else ("Map", None, None)
            return self.gather(it, w, line)
        if name == "group_by":
            g = self.fun(n, 0, env)
            r = MapV(None, None, None)
            for x in it:
                k = g(x)
                r.d.setdefault(hkey(k), [k, ListV([], None, "List")])[1].items.append(x)
            return r
        if name in ("sorted", "sorted_by", "sorted_by_key"):
            return ListV(self.sort([m.settle(copyv(x), line) for x in it], self.order(name, n, env, line)), None, "List")
        return self.numbers(name, v, it, n, env, w, line)

    def numbers(self, name, v, it, n, env, w, line):
        """sum product mean dot norm2: the loops of 6.1."""
        m = self.m
        elt = v.t if isinstance(v, (ListV, DequeV)) else None
        if name in ("dot", "norm2"):
            xs = [m.settle(x, line) for x in it]
            ys = xs if name == "norm2" else [m.settle(x, line) for x in self.iterate(m.ev(n.args[0].e, env), line)]
            if len(xs) != len(ys):
                raise Trap(8, line, "dot of %d and %d elements" % (len(xs), len(ys)))
            ps = [m.binop("*", x, y, line) for x, y in zip(xs, ys)]
            if all(isinstance(p, Int) for p in ps) and elt not in FLOATS:
                r = Int(self.total(ps, typeof(ps[0]) if ps else "int", line), "u64" if ps and ps[0].t == "u64" else "int")
                if name == "norm2":
                    raise Ask(line, "norm2 of integers")
                return r
            t = "f64" if any(p.t == "f64" for p in ps) or elt == "f64" else "f32"
            num = lambda q: int_to_float(q.v, t) if isinstance(q, Int) else fround(q.v, t)
            r = Flt(add_up(0.0, [(num(x), num(y)) for x, y in zip(xs, ys)], t), t)
            return self.float_method(r, "sqrt", n, env) if name == "norm2" else r
        rounds, seq = self.rounds_of(v, line)
        if isinstance(v, ListV) and elt in ("f32", "f64") and name != "sum_exact":       # the short way for long runs
            r = add_up(1.0 if name == "product" else 0.0, [x.v for x in v.items], elt, "*" if name == "product" else "+", name == "sum_strict")
            return Flt(fround(fdiv(r, float(len(v.items))), elt) if name == "mean" else r, elt)
        rounds = list(rounds)
        known = {x.t for x in rounds if isinstance(x, Int)} - {"lit"}
        rounds = [x if x is HOLE else m.settle(x, line) for x in rounds]
        xs = [x for x in rounds if x is not HOLE]
        fl = [x for x in xs if isinstance(x, Flt)]
        t = elt if elt in FLOATS else fl[0].t if fl else None
        if t is None and not xs and w in FLOATS:
            t = w
        if t is None:
            if any(not isinstance(x, Int) for x in xs):
                if xs and isinstance(xs[0], (StructV, TensorV, SimdV)):
                    raise Ask(line, "%s of structures" % name)
                raise Reject("E03", line, 0, "%s needs numbers" % name)
            u = "u64" if elt == "u64" or known == {"u64"} else "int"
            if name == "product":
                r = 1
                for x in xs:
                    r = r * x.v
                    if not fits(r, u):
                        raise Trap(4, line, "the product does not fit into %s" % u)
                return Int(r, u)
            if name == "mean":
                if not xs:
                    return Flt(math.nan, "f64")
                return Flt(sum(x.v for x in xs) / len(xs), "f64")
            return Int(self.total(xs, u, line), u)
        t = "f32" if t in ("f16", "bf16") else t
        ys = [None if x is HOLE else fround(float(x.v), t) for x in rounds]
        if name == "sum_strict":
            return Flt(in_order(0.0, ys, t), t)
        if name == "sum_exact":
            ys = [y for y in ys if y is not None]
            if not all(map(math.isfinite, ys)):
                raise Ask(line, "sum_exact of nan and infinity")
            s = sum((Fraction(y) for y in ys), Fraction(0))
            if not s:
                m.ask(line, "the sign of an exact sum that is zero")
            return Flt(round_to(s, t), t)
        z, kind = (1.0, "*") if name == "product" else (0.0, "+")
        r = add_up(z, ys, t, kind, seq is False)
        if seq is None and add_up(z, ys, t, kind, True) != r:
            m.ask(line, "the order of a float sum over something that may be a Seq or an Iter")
        if name == "mean":
            r = fdiv(r, float(len(xs)))                      # sum() / n (6.1)
        return Flt(fround(r, t), t)

    def total(self, xs, u, line):
        """The total of integers is exact; only at the end it has to fit (2.1 rule 1)."""
        r = sum(x.v for x in xs)
        if not fits(r, u):
            raise Trap(2, line, "the total %d does not fit into %s" % (r, u))
        return r

    # ---- operators of structures, tensors, vectors
    def negate(self, v, n):
        m = self.m
        if self.tapes and self.is_var(v):
            return self.twin("neg", [v], n.line)
        if isinstance(v, (StructV, EnumV)):
            for im, sub in m.impls_for(typeof(v)):
                if im.trait is not None and im.trait.path[-1] == "Neg":
                    if im.fns[0].name != "neg":
                        m.ask(n.line, "the function of Neg")
                    return m.call_fn(im.fns[0], [], n.line, slf=v, sub=sub, selft=typeof(v))
        if isinstance(v, (TensorV, SimdV)):
            return self.elementwise(lambda x: m.binop("-", Flt(-0.0, x.t), x, n.line) if isinstance(x, Flt) else Int(-x.v, x.t), v)
        raise Reject("E03", n.line, n.col, "- needs a number, found %s" % say(typeof(v)))

    def elementwise(self, g, a, b=None):
        if b is None:
            xs = [g(x) for x in a.items]
        elif isinstance(b, type(a)):
            xs = [g(x, y) for x, y in zip(a.items, b.items)]
        else:
            xs = [g(x, b) for x in a.items]
        t = typeof(xs[0]) if xs else a.t
        return TensorV(a.shape, xs, t) if isinstance(a, TensorV) else SimdV(xs, t)

    def operators(self, t, tr):
        """The implementations of an operator for the type t: (impl, bindings, type of the right side)."""
        from interp import Frame
        m = self.m
        k = ("operators", t, tr)
        if k not in m.cache:
            out = []
            for im, sub in m.impls_for(t):
                if im.trait is not None and im.trait.path[-1] == tr:
                    fr = Frame(None, im.mod, sub, t)
                    out.append((im, sub, m.ty(im.trait.args[0] if im.trait.args else im.fns[0].params[0].ty, fr)))
            m.cache[k] = out
        return m.cache[k]

    def binop(self, o, a, b, line, col):
        m = self.m
        from interp import OPTRAIT, Frame
        if self.tapes and (self.is_var(a) or self.is_var(b)):
            return self.recorded_op(o, a, b, line)
        if isinstance(a, TensorV) or isinstance(b, TensorV):
            if isinstance(a, TensorV) and isinstance(b, TensorV) and a.shape != b.shape:
                raise Trap(10, line, "shapes %s and %s" % (list(a.shape), list(b.shape)))
            if isinstance(a, TensorV):
                return self.elementwise(lambda x, y: m.conv(m.binop(o, x, y, line, col), a.t, line), a, b)
            return self.elementwise(lambda x, y: m.conv(m.binop(o, y, x, line, col), b.t, line), b, a)
        if isinstance(a, SimdV) or isinstance(b, SimdV):
            return self.simd_binop(o, a, b, line, col)
        if o in OPTRAIT and (isinstance(a, (StructV, EnumV)) or isinstance(b, (StructV, EnumV))):
            tr, fn = OPTRAIT[o]
            if isinstance(a, (Int, Flt)) and a.t in ("lit", "flit"):                 # 2 * v: a constant takes the type whose operator fits
                for t in ("f32", "f64") if a.t == "flit" else ("f32", "f64", "int"):
                    if any(m.same(w, typeof(b)) for _, _, w in self.operators(t, tr)):
                        a = m.conv(a, t, line, col)
                        break
            ta, have = typeof(a), self.operators(typeof(a), tr)
            constant = isinstance(b, (Int, Flt)) and b.t in ("lit", "flit")
            fit = [x for x in have if (x[2] in INTS or x[2] in FLOATS if constant else m.same(x[2], typeof(b)))]
            if not fit and not constant:                          # otherwise the only one to whose argument b can be converted
                for x in have:
                    try:
                        m.conv(b, x[2], line, col)
                    except Trap:
                        pass
                    except Reject as e:
                        if e.code != "E0fix":
                            continue
                    fit.append(x)
            if len(fit) == 1:
                im, sub, w = fit[0]
                return m.call_fn(im.fns[0], [m.conv(b, w, line, col)], line, slf=a, sub=sub, selft=ta)
            if len(fit) > 1:
                raise Reject("E03", line, col, "%s %s %s: %s fit" % (say(ta), o, say(typeof(b)), " and ".join(say(x[2]) for x in fit)))
        raise Reject("E03", line, col, "%s has no meaning for %s and %s" % (o, say(typeof(a)), say(typeof(b))))

    # ---- tasks, mutexes, channels (5.3): threads that hand one permission to run around
    def shared(self, name, targs, n, env):
        m = self.m
        if name == "Channel":
            c = self.num_arg(n, 0, env) if n.args else None
            if c is None or c < 1:
                m.ask(n.line, "a channel without places")
            return Shared("Channel", cap=c or 0, q=[], closed=False, t=targs[0] if targs else None)
        if name == "Mutex":
            return Shared("Mutex", v=m.settle(m.own(n.args[0].e, env, targs[0] if targs else None), n.line), owner=None, failed=False)
        if name == "Atomic":
            return Shared("Atomic", v=m.settle(m.own(n.args[0].e, env, targs[0] if targs else None), n.line))
        return Shared("Once", f=self.fun(n, 0, env), v=None, done=False)

    def any_value(self, t, rng, size, line):
        """A value of the type t for a property test: small ones first, the limits of numbers among them."""
        m = self.m
        if t in INTS:
            lo, hi = (-(1 << INTS[t] - 1), (1 << INTS[t] - 1) - 1) if signed(t) else (0, (1 << INTS[t]) - 1)
            x = rng.choice([0, 1, lo, hi]) if rng.random() < 0.1 else rng.randint(-size, size)
            return Int(min(max(x, lo), hi), t)
        if t in FLOATS:
            return Flt(fround(rng.choice([0.0, -0.0, 1.0, math.inf, -math.inf, math.nan]) if rng.random() < 0.1 else rng.uniform(-size, size), t), t)
        if t == "bool":
            return rng.random() < 0.5
        if t == "char":
            return Char(ord(rng.choice("ab z09_\n\u00e4\u20ac\U0001f600")))
        if t in ("str", "String"):
            return Str("".join(rng.choice("ab z09_\n\u00e4\u20ac\U0001f600") for _ in range(rng.randint(0, size))), t)
        if isinstance(t, tuple):
            if t[0] in ("run", "List"):
                return ListV([self.any_value(t[1], rng, size, line) for _ in range(rng.randint(0, size))], t[1], t[0])
            if t[0] == "opt":
                return OptV(False, None, t[1]) if rng.random() < 0.3 else OptV(True, self.any_value(t[1], rng, size, line), t[1])
            if t[0] == "tup":
                return TupV([self.any_value(x, rng, size, line) for x in (t[1] if isinstance(t[1], (list, tuple)) and t[1] and len(t) == 2 else t[1:])])
        raise Ask(line, "values of the type %s for a property test" % say(t))

    def shared_method(self, v, name, n, f, env):
        from interp import TmpP, VarP, Cell
        m = self.m
        line = n.line
        if v.k == "Mutex" and name == "with":
            if v.owner is self.cur:
                raise Trap(16, line, "the mutex is taken twice by one task")
            self.until(lambda: v.owner is None, line, "a mutex")
            if v.failed:
                raise Trap(16, line, "a task failed while it changed this value")
            v.owner = self.cur
            try:
                c = Cell("(mutex)", v.v, True)
                fv = m.ev(n.args[0].e, env)
                ro = isinstance(fv, Clos) and fv.node.params and not getattr(fv.node.params[0][0], "mut", False)
                r = m.call_value(fv, [copyv(c.v) if ro else VarP(c, line)], line)
                v.v = c.v
                return copyv(m.settle(r, line)) if r is not UNIT else UNIT
            except Trap:
                v.failed = True
                raise
            finally:
                v.owner = None
        if v.k == "Mutex" and name == "reset":
            v.v, v.failed = m.settle(m.own(n.args[0].e, env, typeof(v.v)), line), False
            return UNIT
        if v.k == "Atomic":
            if name == "load":
                return copyv(v.v)
            x = m.own(n.args[0].e, env, typeof(v.v)) if n.args else None
            old = v.v
            if name == "store":
                v.v = x
                return UNIT
            if name == "swap":
                v.v = x
                return old
            if name in ("add", "sub", "min", "max"):
                if isinstance(old, Int) and name in ("add", "sub"):
                    r = old.v + x.v if name == "add" else old.v - x.v
                    v.v = Int(wrap(r, old.t), old.t)
                else:
                    v.v = self.minmax(name, old, x, line) if name in ("min", "max") else m.binop("+" if name == "add" else "-", old, x, line)
                return old
            if name == "cas":                                              # true: the value was `old` and is new now
                y = m.own(n.args[1].e, env, typeof(v.v))
                if equal(old, x):
                    v.v = y
                    return True
                return False
            raise Ask(line, "Atomic.%s" % name)
        if v.k == "Once" and name == "get":
            if not v.done:
                v.done = True
                try:
                    v.v = v.f()
                except Trap as e:
                    v.exc = e
            if getattr(v, "exc", None) is not None:
                raise v.exc
            return copyv(v.v)
        if v.k == "Once":
            raise Ask(line, "Once.%s" % name)
        if v.k == "Channel":
            if name == "send":
                x = m.settle(m.own(n.args[0].e, env, v.t), line)
                if v.closed:
                    raise Trap(8, line, "send into a closed channel")
                self.until(lambda: len(v.q) < max(1, v.cap) or v.closed, line, "a full channel")
                if v.closed:
                    raise Trap(8, line, "send into a closed channel")
                v.q.append(x)
                return UNIT
            if name == "recv":
                return self.recv(v, line)
            if name == "try_send":
                x = m.settle(m.own(n.args[0].e, env, v.t), line)
                if v.closed or len(v.q) >= max(1, v.cap):
                    return False
                v.q.append(x)
                return True
            if name == "try_recv":
                return OptV(True, v.q.pop(0), v.t) if v.q else OptV(False, None, v.t)
            if name == "len":
                return Int(len(v.q), "int")
            if name == "close":
                v.closed = True
                return UNIT
        if v.k == "Task":
            if name == "wait":
                self.until(lambda: v.done, line, "a task")
                return self.result(v)
            if name == "done":
                m.ask(line, "done() depends on time")
                return v.done
            if name == "cancel":
                raise Ask(line, "cancel()")
        raise Reject("E02", f.line, f.col, "%s has no method %s" % (v.k, name))

    def recv(self, v, line):
        self.until(lambda: v.q or v.closed, line, "an empty channel")
        return OptV(True, v.q.pop(0), v.t) if v.q else OptV(False, None, v.t)

    def drain(self, v, line):
        while True:
            r = self.recv(v, line)
            if not r.some:
                return
            yield r.v

    def result(self, t):
        t.seen = True
        if t.exc is not None:
            raise t.exc
        return copyv(t.v)

    def until(self, cond, line, what):
        """The running task waits until cond() holds; the others run meanwhile, in the order in which they were made."""
        me = self.cur
        if cond():
            return
        me.cond = cond
        while not cond():
            nxt = self.pick(me)
            if nxt is None:
                me.cond = None
                raise Trap(16, line, "every task waits")
            self.switch(me, nxt)
            if self.dead:
                raise Stop()
            if me.poison is not None:
                e, me.poison = me.poison, None
                me.cond = None
                raise e
        me.cond = None

    def pick(self, me=None):
        k = self.tasks.index(me) if me in self.tasks else 0
        for t in self.tasks[k + 1:] + self.tasks[:k + 1]:
            if t is not me and (t.cond is None or t.cond()):
                return t
        return None

    def switch(self, me, nxt):
        self.cur = nxt
        nxt.go.set()
        me.go.wait()
        me.go.clear()

    def spawn(self, n, env):
        from interp import Clos
        m = self.m
        fake = N("closure", n, params=[], body=n.e)
        cl = m.e_closure(fake, env, None)                     # a snapshot of what it uses (rule S)
        for nm, c in list(cl.env.d.items()):
            if c.mut and not isinstance(c.v, Shared):
                raise Reject("E04", n.line, n.col, "the task changes %s, which belongs to its maker" % nm)
        t = Shared("Task", go=threading.Event(), cond=None, done=False, v=None, exc=None, line=n.line, seen=False, poison=None)
        self.tasks.append(t)
        self.mine().append(t)

        def body():
            t.go.wait()
            t.go.clear()
            self.groups_of[t] = [[]]
            try:
                if not self.dead:
                    try:
                        t.v = copyv(m.settle(m.call_value(cl, [], n.line), n.line))
                        self.finish(t, 0)
                    except Stop:
                        return
                    except Exception as e:
                        t.exc = e
            finally:
                t.done = True
                self.tasks.remove(t)
                if not self.dead:
                    nxt = self.pick(None)
                    if nxt is None:                            # everybody waits: the program itself hears it
                        nxt = self.main
                        nxt.poison = Trap(16, nxt.line, "every task waits")
                    self.cur = nxt
                    nxt.go.set()
        th = threading.Thread(target=body, daemon=True)
        t.th = th
        th.start()
        return t

    groups_of = {}

    def mine(self):
        return self.groups_of.setdefault(self.cur, [[]])[-1]

    def finish(self, task, line):
        """The end of a scope: waits for what was started in it, passes on a trap nobody has seen."""
        for t in self.groups_of.setdefault(self.cur, [[]])[-1]:
            self.until(lambda t=t: t.done, line, "a task")
            if t.exc is not None and not t.seen:
                t.seen = True
                raise t.exc

    def scope(self, n, env, want):
        if n.args:
            raise Ask(n.line, "scope with a time limit")
        g = self.groups_of.setdefault(self.cur, [[]])
        g.append([])
        try:
            r = self.m.block(n.body, env, want)
            self.finish(self.cur, n.line)
            return r
        finally:
            g.pop()

    def shut(self):
        self.dead = True
        for t in list(self.tasks):
            if t is not self.main:
                t.go.set()

    # ---- modules
    def module_call(self, mod, name, targs, n, f, env, want):
        m = self.m
        line = n.line
        if mod == "math":
            if name in FLTM:
                v = m.settle(m.ev(n.args[0].e, env, "f64" if n.args[0].e.k in ("int", "float") else None), line)
                if isinstance(v, Int):
                    v = Flt(int_to_float(v.v, "f64"), "f64")
                return self.float_method(v, name, N("call", n, f=f, args=n.args[1:]), env)
        if mod == "task" and name == "join" and len(n.args) == 2:
            return TupV([copyv(m.settle(self.fun(n, i, env)(), line)) for i in (0, 1)])
        if mod == "sync" and name == "lock_both" and len(n.args) == 3:
            from interp import Cell, VarP
            ms = [m.ev(a.e, env) for a in n.args[:2]]
            if ms[0] is ms[1] or any(x.owner is self.cur for x in ms):
                raise Trap(16, line, "the mutex is taken twice by one task")
            self.until(lambda: all(x.owner is None for x in ms), line, "two mutexes")
            if any(x.failed for x in ms):
                raise Trap(16, line, "a task failed while it changed this value")
            cs = [Cell("(mutex)", x.v, True) for x in ms]
            for x in ms:
                x.owner = self.cur
            try:
                fv = m.ev(n.args[2].e, env)
                r = m.call_value(fv, [VarP(c, line) if getattr(p[0], "mut", False) else copyv(c.v) for c, p in zip(cs, fv.node.params)], line)
                for x, c in zip(ms, cs):
                    x.v = c.v
                return copyv(m.settle(r, line)) if r is not UNIT else UNIT
            except Trap:
                for x in ms:
                    x.failed = True
                raise
            finally:
                for x in ms:
                    x.owner = None
        if mod == "json":
            return self.json_call(name, targs, n, env, want)
        if mod == "rand" and name == "Rng":
            raise Ask(line, "the numbers of rand")
        if mod == "fs" and name == "read_text":
            p = m.ev(n.args[0].e, env)
            bounds = [a for c in getattr(env.fr.fn, "clauses", None) or [] if c.k == "uses" for e, a in c.effects if e == "fs.read"]
            if bounds and None not in bounds:                      # 5.1: compared with the bound when it is opened
                allowed = [m.ev(x.e, env).s for a in bounds for x in a]
                q = os.path.normpath(p.s)
                if not any(q == os.path.normpath(b) or q.startswith(os.path.normpath(b) + "/") for b in allowed):
                    return ResV(False, ErrorV("%s: no right to read it" % p.s, "Denied", unsure=("text",)), ("String", "Error"))
            if os.path.exists(p.s):
                raise Ask(line, "a file that exists")
            return ResV(False, ErrorV("%s: no such file" % p.s, "NotFound", unsure=("text",)), ("String", "Error"))
        if mod == "simd" and name == "load":
            raise Ask(line, "simd.load without a type")
        raise Reject("E02", f.line, f.col, "%s has no %s in the model" % (mod, name))

    def json_call(self, name, targs, n, env, want):
        import jsonm
        m = self.m
        line = n.line
        if name in ("stringify", "write"):
            a = self.args(n, env, (["w"] if name == "write" else []) + ["x", "indent"])
            w = a.pop(0) if name == "write" else None
            if a[0] is None:
                raise Reject("E03", line, n.col, "the value is missing; json.stringify(x) gives a text" + (", json.write(mut w, x) appends to a writer" if name == "write" else ""))
            v = m.settle(m.ev(a[0], env), line)
            s = Str(jsonm.write(m, v, line, m.settle(m.ev(a[1], env), line).v if a[1] is not None else 0), "String")
            if w is None:
                return s
            if w.k != "mut":
                raise Reject("E0fix", w.line, w.col, "write mut in front of the argument")
            p = m.place(w.place, env)
            m.need_mut(p, w)
            p.set(Str(p.get().b + s.b, "String"))
            return UNIT
        if name == "parse":
            a = self.args(n, env, ["text", "strict", "depth"])
            if a[0] is None:
                raise Reject("E03", line, n.col, "the text is missing: json.parse<T>(text)")
            t = targs[0] if targs else None
            if t is None:
                w = want
                while isinstance(w, tuple) and w[0] == "res":
                    w = w[1]
                t = w if w is not None else "Json"                       # fn parse<T = Json>
            s = m.conv(m.ev(a[0], env), "str", line).s
            strict = a[1] is not None and m.ev(a[1], env) is True
            depth = m.settle(m.ev(a[2], env), line).v if a[2] is not None else 128
            try:
                return ResV(True, jsonm.read(m, jsonm.parse(s, depth), t, line, strict), (t, "Error"))
            except (ValueError, RecursionError) as e:
                return ResV(False, ErrorV(str(e), "Format", unsure=("text", "kind")), (t, "Error"))
        raise Ask(line, "json.%s" % name)


def root3(x):
    y = round(x ** (1 / 3))
    return float(y) if y ** 3 == x else x ** (1 / 3)


def least(name, x, y):
    """min or max of two floats (2.1): the number when the other one is NaN, -0.0 is below 0.0."""
    if x != x or y != y:
        return y if x != x else x
    k = (lambda q: (q, math.copysign(1, q))) if x == y == 0 else (lambda q: q)
    return (min if name == "min" else max)(x, y, key=k)
