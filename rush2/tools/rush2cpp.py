#!/usr/bin/env python3
"""rush2cpp.py run FILE.rush [ARGS]     translates a program and the modules of std/ that it names into C++, compiles and runs it
rush2cpp.py test FILE.rush...        runs the `test` blocks of files (a file std/NAME.rush too)
rush2cpp.py examples NAME...         runs the examples in the comments of std/NAME.rush
rush2cpp.py cpp OUT.cpp FILE.rush    only the translation of a program

For the libraries as long as the compiler does not run them, and as a second opinion afterwards: types are found here
independently of the compiler, every operation is written out with its checks, clang makes the machine code. Options:
--fast (without checks), -O0 -O1 -O2 -O3, --san (address sanitizer), --keep (say where the C++ text is), --time,
--backwards (loops with `par` run from the end). Only what the libraries use is understood; everything else stops with a
message and a line. Knows structures, enums, options, results, closures, generics, traits, lists, texts, chains, maps, pools,
tensors with index notation. Does not know: sums of floats in 32 lanes (loops add in order), structures that contain
themselves, `spawn`, `dyn`, invariants and `ensures`. Of fs only write_bytes, read_bytes and mmap, with functions of C;
jpeg.decode always fails.
"""
import hashlib
import os
import re
import struct
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "tests/lang/tools/model"))
from parser import N, parse  # noqa: E402
from lexer import Reject  # noqa: E402

INTS = {"i8": 8, "i16": 16, "i32": 32, "int": 64, "u8": 8, "u16": 16, "u32": 32, "u64": 64}
FLOATS = {"f32": 32, "f64": 64, "f16": 16}
CNAME = {"i8": "int8_t", "i16": "int16_t", "i32": "int32_t", "int": "int64_t", "u8": "uint8_t", "u16": "uint16_t", "u32": "uint32_t",
         "u64": "uint64_t", "f32": "float", "f64": "double", "f16": "_Float16", "bool": "bool", "char": "char32_t", "str": "Str",
         "String": "String", "unit": "Unit", "Error": "Error", "ErrorKind": "int32_t", "range": "ItRange"}
KINDS = ["Other", "NotFound", "Denied", "Exists", "Timeout", "Cancelled", "Closed", "Format", "TooBig", "Unsupported", "NotAFile", "NotAFolder", "NotEmpty",
         "BadName", "NoSpace", "Refused", "Unreachable", "NotTrusted", "Status", "Trap"]
WRAP = {"+%": "+", "-%": "-", "*%": "*"}
OPNAME = {"+": "add", "-": "sub", "*": "mul", "/": "div", "%": "rem"}
MUTATORS = set("""push pop extend insert remove swap_remove truncate clear retain reserve resize sort sort_by sort_by_key reverse swap rotate_left
rotate_right fill copy_from push_back push_front pop_front pop_back entry write writeln write_spaces next""".split())
CPPWORDS = set("""alignas alignof and asm auto bool break case catch char class const constexpr continue default delete do double else enum explicit
export extern false float for friend goto if inline int long mutable namespace new noexcept not nullptr operator or private protected public register
return short signed sizeof static struct switch template this throw true try typedef typeid typename union unsigned using virtual void volatile while xor
run iter str part push pop fold trap show put main min max abs exp log sin cos tan pow sqrt floor ceil round free alloc deep grow insert remove split lines
chars replace slice collect index y0 y1 j0 j1 yn jn gamma signgam time read write open close link exit abort stdin stdout stderr log2 log10 exp2 cbrt hypot atan
atan2 asin acos sinh cosh tanh erf fmod fmin fmax fma rint trunc clock rand random select send signal div rename raise truncate access unix
""".split())
REDUCTIONS = ("sum", "mean", "min", "max", "argmin", "argmax", "count", "any", "all", "product", "logsumexp", "softmax")
GENERIC = ("List", "Tensor", "Map", "Set", "Pool", "Deque", "SortedMap", "simd", "Handle")
LITS = {"ilit": "int", "flit": "f64", "charlit": "char"}

PRELUDE = r'''
pub enum Ordering { Less, Equal, Greater }
impl Ordering {
    fn then(self, other: Ordering) -> Ordering { if self == Ordering.Equal { other } else { self } }
    fn reverse(self) -> Ordering { match self { Less => Ordering.Greater, Equal => Ordering.Equal, Greater => Ordering.Less } }
}
pub struct Reverse<T>(T)
pub const PI = 3.141592653589793
pub const TAU = 6.283185307179586
pub const E = 2.718281828459045
pub const KIB = 1024
pub const MIB = 1048576
pub const GIB = 1073741824
'''


class No(Exception):
    pass


def signed(t):
    return t in ("i8", "i16", "i32", "int")


def is_num(t):
    return isinstance(t, str) and (t in INTS or t in FLOATS)


def is_lit(t):
    return t in ("ilit", "flit")


def hard(t):
    """The type of a constant whose place says nothing"""
    return LITS.get(t, t) if isinstance(t, str) else t


def tk(t):
    return t[0] if isinstance(t, tuple) else t


def say(t):
    if t is None:
        return "?"
    if isinstance(t, str):
        return t
    if t[0] == "nom":
        return t[1] + ("<%s>" % ", ".join(say(x) for x in t[2]) if t[2] else "")
    if t[0] == "tup":
        return "(%s)" % ", ".join(say(x) for x in t[1])
    if t[0] in ("run", "mrun"):
        return ("mut " if t[0] == "mrun" else "") + "[%s]" % say(t[1])
    if t[0] == "opt":
        return say(t[1]) + "?"
    if t[0] == "res":
        return say(t[1]) + " ! Error"
    if t[0] == "fn":
        return "fn(%s) -> %s" % (", ".join(say(x) for x in t[1]), say(t[2]))
    return "%s<%s>" % (t[0], ", ".join(say(x) if not isinstance(x, int) else str(x) for x in t[1:]))


def walk(n):
    """All nodes below n, in the order of the text"""
    if isinstance(n, N):
        yield n
        for k, v in list(n.__dict__.items()):
            if k not in ("k", "line", "col", "doc"):
                yield from walk(v)
    elif isinstance(n, (list, tuple)):
        for x in n:
            yield from walk(x)


class V:
    """A translated expression: type, C++ text, whether it is a place, whether nobody else sees its memory, the number of a constant"""
    __slots__ = ("t", "c", "place", "fresh", "lit", "root")

    def __init__(self, t, c, place=False, fresh=True, lit=None, root=None):
        self.t, self.c, self.place, self.fresh, self.lit, self.root = t, c, place, fresh and not place, lit, root


class Var:
    param = False

    def __init__(self, t, c, mut=False, owner=True, node=None, loose=False):
        self.t, self.c, self.mut, self.owner, self.node, self.loose = t, c, mut, owner, node, loose


class Scope(dict):
    count = 0

    def __init__(self, *a):
        super().__init__(*a)
        Scope.count += 1
        self.serial = Scope.count


class Inst:
    def __init__(self, fn, sub, name, mod):
        self.fn, self.sub, self.name, self.mod = fn, sub, name, mod
        self.ptypes = self.ret = None


class Again(Exception):
    """The type of a variable became known by its use: the function is translated once more"""


class Tr:
    def __init__(self, mods, opts=()):
        self.checks, self.backwards = "--fast" not in opts, "--backwards" in opts
        self.fns, self.byname, self.types, self.traits, self.consts, self.constname, self.impls = {}, {}, {}, {}, {}, {}, []
        self.by_method, self.variants_by, self.tests, self.main = {}, {}, [], None
        self.mutfns = set()
        self.mods = set(mods)
        self.files = {}
        self.insts, self.queue, self.names = {}, [], set()
        self.defs, self.fwd, self.tnames, self.tdone, self.protos, self.bodies, self.globals, self.inits, self.shows = [], [], {}, set(), [], [], [], [], []
        self.showdone, self.lessdone, self.hashdone, self.later, self.texts = set(), set(), set(), [], []
        self.tmp, self.line, self.cur, self.env, self.gl, self.stack, self.cache = 0, 0, None, [Scope()], {}, [], {}
        self.at, self.loops, self.changes, self.uses, self.decide = {}, [], [], {}, {}
        self.load("core", PRELUDE)
        for m, text in mods.items():
            self.load(m, text)
        for im in self.impls:
            for f in im.fns:
                for a in [f.name] + f.other:
                    self.by_method.setdefault(a, []).append((im, f))
        for im in self.impls:
            tr = self.traits.get(im.trait.path[-1]) if im.trait is not None else None
            if tr is not None:
                own = {f.name for f in im.fns}
                for f in tr.fns:
                    if f.body is not None and f.name not in own:
                        self.by_method.setdefault(f.name, []).append((im, f))

    # ---- declarations
    def load(self, mod, text):
        self.files[mod] = text
        try:
            tree = parse(text)
        except Reject as e:
            raise No("%s:%d:%d: %s" % (mod, e.line, e.col, e.msg))
        if tree.stmts:
            self.main = N("fn", tree, name="main", gens=[], params=[], slf=None, ret=None, clauses=[], body=N("block", tree, stmts=tree.stmts), flags=set(), attrs=[], mod=mod, other=[])
        for it in tree.items:
            it.mod = mod
            if it.k == "fn":
                self.fn_decl(it, mod)
                for a in [it.name] + it.other:
                    if a == it.name or (mod, a) not in self.fns:
                        self.fns[(mod, a)] = it
                    self.byname.setdefault(a, []).append(it)
                if it.name == "main" and mod == "main":
                    self.main = it
            elif it.k in ("struct", "enum"):
                if it.name in self.types:
                    raise No("%s:%d: the type %s is declared twice" % (mod, it.line, it.name))
                self.types[it.name] = it
                if it.k == "enum":
                    for i, v in enumerate(it.variants):
                        v.i = i
                        self.variants_by.setdefault(v.name, []).append((it, v))
                if it.fns:
                    x = N("x", it)
                    self.add_impl(N("impl", x, gens=it.gens, trait=None, where=[], fns=it.fns, types={}, consts={}, mod=mod,
                                    ty=N("tname", x, path=[it.name], args=[N("tname", x, path=[g.name], args=[]) for g in it.gens])), mod)
            elif it.k == "alias":
                self.types[it.name] = it
            elif it.k == "trait":
                self.traits[it.name] = it
                for f in it.fns:
                    self.fn_decl(f, mod)
            elif it.k in ("const", "static"):
                self.consts[(mod, it.name)] = it
                self.constname.setdefault(it.name, []).append(it)
            elif it.k == "impl":
                self.add_impl(it, mod)
            elif it.k == "test":
                self.tests.append(it)

    def fn_decl(self, f, mod):
        f.mod = mod
        f.other = [a.e.v for nm, args, _ in f.attrs if nm == "alias" for a in args if a.e.k == "str"]
        if f.slf == "mut":
            self.mutfns.add(f.name)
            self.mutfns.update(f.other)

    def add_impl(self, im, mod):
        im.mod = mod
        self.impls.append(im)
        for f in im.fns:
            self.fn_decl(f, mod)
            f.impl = im
        for c in im.consts.values():
            c.mod = mod

    def no(self, msg, n=None):
        f = self.cur.fn if self.cur else None
        raise No("%s:%d: %s%s" % (f.mod if f is not None else "?", n.line if n is not None and n.line else self.line, msg, " (in %s)" % self.cur.name if self.cur else ""))

    # ---- types
    def alias(self, n):
        """The node of a type with aliases of the program replaced"""
        while n.k == "tname" and n.path[-1] in self.types and self.types[n.path[-1]].k == "alias":
            d = self.types[n.path[-1]]
            n = self.put_types(d.ty, {g.name: a for g, a in zip(d.gens, n.args)})
        return n

    def put_types(self, n, m):
        if isinstance(n, list):
            return [self.put_types(x, m) for x in n]
        if not isinstance(n, N):
            return n
        if n.k == "tname" and len(n.path) == 1 and n.path[0] in m:
            return m[n.path[0]]
        r = N(n.k, None)
        r.__dict__.update({k: v if k in ("k", "line", "col") else self.put_types(v, m) for k, v in n.__dict__.items()})
        return r

    def ty(self, n, sub):
        n = self.alias(n)
        k = n.k
        if k == "tname":
            nm = n.path[-1]
            if len(n.path) == 1 and nm in sub:
                return sub[nm]
            if len(n.path) == 2 and n.path[0] in ("Self",) + tuple(sub):
                r = self.assoc(sub.get(n.path[0]), nm)
                if r is not None:
                    return r
            if nm == "i64":
                return "int"
            if nm == "bf16":                                          # nobody here computes with it
                return ("nom", "bf16", ())
            if nm in CNAME and nm not in ("range", "unit"):
                return nm
            if nm == "Range":
                return "range"
            args = tuple(self.ty(a, sub) for a in n.args)
            own = nm in self.types
            if nm == "Tensor":
                return ("tensor", args[0], args[1][1])
            if nm == "Shape" and not own:
                return ("arr", "int", args[0][1])
            low = {"List": "list", "Map": "map", "SortedMap": "smap", "Set": "set", "Pool": "pool", "Handle": "handle", "Deque": "list", "Chain": "chain", "simd": "simd"}
            if nm in low and not own:
                return (low[nm],) + args
            m = re.match(r"([fiu]\d+)x(\d+)$", nm)
            if m:
                return ("simd", m.group(1), ("num", int(m.group(2))))
            if nm in self.types:
                d = self.types[nm]
                if len(args) < len(d.gens):
                    if not args and "Self" in sub and tk(sub["Self"]) == "nom" and sub["Self"][1] == nm:
                        return sub["Self"]
                    self.no("%s needs %d types" % (nm, len(d.gens)), n)
                return ("nom", nm, args)
            self.no("unknown type %s" % nm, n)
        if k == "trun":
            return ("run", self.ty(n.el, sub))
        if k == "tarr":
            return ("arr", self.ty(n.el, sub), self.number(n.n, sub))
        if k == "tmut":
            t = self.ty(n.ty, sub)
            return ("mrun", t[1]) if tk(t) == "run" else ("mut", t)
        if k == "ttup":
            return ("tup", tuple(self.ty(x, sub) for x in n.items)) if n.items else "unit"
        if k == "topt":
            return ("opt", self.ty(n.ty, sub))
        if k == "tres":
            return ("res", self.ty(n.ok, sub))
        if k == "tfn":
            return ("dynfn" if n.dyn else "fn", tuple(self.ty(p, sub) for p in n.params), self.ty(n.ret, sub) if n.ret else "unit")
        if k == "tnum":
            return ("num", n.v)
        if k == "tdims":
            return ("shape", len(n.dims))
        self.no("type %s" % k, n)

    def assoc(self, t, name):
        for im in self.impls:
            if name in im.types:
                sub = {}
                if self.match(im.ty, t, sub, {g.name for g in im.gens}):
                    return self.ty(im.types[name], dict(sub, Self=t))
        return None

    def number(self, e, sub):
        if e.k == "int":
            return e.v
        if e.k == "name" and e.name in sub and tk(sub[e.name]) == "num":
            return sub[e.name][1]
        if e.k == "name":
            d = self.consts.get((self.cur.mod if self.cur else "main", e.name)) or (self.constname.get(e.name) or [None])[0]
            if d is not None:
                return self.number(d.value, sub)
        if e.k == "paren":
            return self.number(e.e, sub)
        if e.k == "bin" and e.op in ("+", "-", "*", "/", "<<"):
            a, b = self.number(e.a, sub), self.number(e.b, sub)
            return a + b if e.op == "+" else a - b if e.op == "-" else a * b if e.op == "*" else a // b if e.op == "/" else a << b
        self.no("the size of an array must be a number", e)

    def match(self, n, t, sub, gens):
        """Binds the generic names in the type node n so that it equals t"""
        n = self.alias(n)
        if t is None:
            return True
        k = tk(t)
        if n.k == "tname":
            nm = n.path[-1]
            if nm in gens and len(n.path) == 1:
                if nm in sub:
                    a, b = sub[nm], t
                    return a == b or is_num(a) and is_num(b) or (a, b) in (("str", "String"), ("String", "str"))
                sub[nm] = hard(t)
                return True
            low = {"List": "list", "Deque": "list", "Map": "map", "SortedMap": "smap", "Set": "set", "Pool": "pool", "Handle": "handle", "Chain": "chain", "simd": "simd"}
            if nm in low:
                return k == low[nm] and all(self.match(a, x, sub, gens) for a, x in zip(n.args, t[1:]))
            if nm == "Tensor":
                if k != "tensor" or not self.match(n.args[0], t[1], sub, gens):
                    return False
                a = n.args[1]
                if a.k == "tdims":
                    return len(a.dims) == t[2]
                if a.k == "tname" and a.path[-1] in gens:
                    return sub.setdefault(a.path[-1], ("shape", t[2])) == ("shape", t[2])
                return True
            if nm in self.types:
                return k == "nom" and t[1] == nm and all(self.match(a, x, sub, gens) for a, x in zip(n.args, t[2]))
            if nm == "Self":
                return "Self" not in sub or sub["Self"] == t
            return self.ty(n, sub) == t
        if n.k in ("trun", "tarr"):
            if n.k == "trun" and t in ("str", "String"):
                return self.match(n.el, "u8", sub, gens)
            if k == "tensor" and t[2] == 1 and n.k == "trun":
                return self.match(n.el, t[1], sub, gens)
            if k not in ("run", "mrun", "list", "arr"):
                return False
            if n.k == "tarr":
                if k == "arr" and n.n.k == "name" and n.n.name in gens:
                    sub[n.n.name] = ("num", t[2])
                elif k == "arr" and self.number(n.n, sub) != t[2]:
                    return False
            return self.match(n.el, t[1], sub, gens)
        if n.k == "tmut":
            return self.match(n.ty, t[1] if k == "mut" else t, sub, gens)
        if n.k == "topt":
            return self.match(n.ty, t[1] if k == "opt" else t, sub, gens)
        if n.k == "tres":
            return self.match(n.ok, t[1] if k == "res" else t, sub, gens)
        if n.k == "ttup":
            if not n.items:
                return t == "unit"
            return k == "tup" and len(t[1]) == len(n.items) and all(self.match(a, x, sub, gens) for a, x in zip(n.items, t[1]))
        if n.k == "tfn":
            if k not in ("fn", "dynfn"):
                return False
            return all(self.match(a, x, sub, gens) for a, x in zip(n.params, t[1])) and (n.ret is None or self.match(n.ret, t[2], sub, gens))
        if n.k == "tnum":
            return t == ("num", n.v)
        return False

    def cpp(self, t):
        """The name of a type in C++"""
        if isinstance(t, str):
            if t in LITS:
                return CNAME[LITS[t]]
            if t == "never":
                return "Unit"
            return CNAME[t]
        k = t[0]
        one = {"run": "Run", "mrun": "Run", "list": "List", "opt": "Opt", "res": "Res", "pool": "Pool", "handle": "Handle"}
        if k in one:
            if t[1] is None:
                self.no("%s of an unknown type" % k)
            return "%s<%s>" % (one[k], self.cpp(t[1]))
        if k == "arr":
            return "Arr<%s, %d>" % (self.cpp(t[1]), t[2])
        if k == "tensor":
            return "Tensor<%s, %d>" % (self.cpp(t[1]), t[2])
        if k == "tup":
            return "std::tuple<%s>" % ", ".join(self.cpp(x) for x in t[1])
        if k in ("map", "smap"):
            return "Map<%s, %s>" % (self.cpp(t[1]), self.cpp(t[2]))
        if k == "set":
            return "Map<%s, bool>" % self.cpp(t[1])
        if k in ("fn", "dynfn"):
            return "std::function<%s(%s)>" % ("void" if t[2] == "unit" else self.cpp(t[2]), ", ".join(self.param_cpp(x) for x in t[1]))
        if k == "simd":
            return "Simd<%s, %d>" % (self.cpp(t[1]), t[2][1])
        if k == "mut":
            return self.cpp(t[1]) + " &"
        if k == "nom":
            if t not in self.tnames:
                self.tnames[t] = "R_" + re.sub(r"\W+", "_", say(t)).strip("_")
                self.fwd.append("struct %s;" % self.tnames[t])
                self.later.append(t)
            return self.tnames[t]
        if k == "chain":
            return "auto"
        self.no("type %s in C++" % say(t))

    def direct(self, t):
        """Structures that lie inside of a value of type t"""
        k = tk(t)
        if k == "nom":
            yield t
        elif k in ("opt", "arr", "res"):
            yield from self.direct(t[1])
        elif k == "tup":
            for x in t[1]:
                yield from self.direct(x)

    def parts(self, t):
        """The parts of a structure or enum: [(name in C++, type)]"""
        d = self.types[t[1]]
        if d.k == "struct":
            return [(self.fname(fn), ft) for fn, ft, _ in self.fields(t)]
        return [("v%d_%d" % (v.i, i), ft) for v, fs in self.variants(t) for i, (_, ft) in enumerate(fs)]

    def define(self, t):
        if t in self.tdone:
            return
        self.tdone.add(t)
        nm = self.cpp(t)
        ps = self.parts(t)
        enum = self.types[t[1]].k == "enum"
        for _, ft in ps:
            for x in self.direct(ft):
                self.define(x)
        self.defs.append("struct %s { %s%s };" % (nm, "int32_t tag = 0; " if enum else "", " ".join("%s %s{};" % (self.cpp(ft), fn) for fn, ft in ps)))
        if self.comparable(t):
            self.defs.append("static inline bool operator==(const %s &a, const %s &b) { return %s; }" % (nm, nm, " && ".join(["a.tag == b.tag"] * enum + ["a.%s == b.%s" % (n, n) for n, _ in ps]) or "true"))
        if self.owned(t):
            self.defs.append("static %s deep(const %s &a) { %s r = a; %s return r; }" % (nm, nm, nm, " ".join("r.%s = deep(a.%s);" % (n, n) for n, x in ps if self.owned(x))))

    def every(self, name, t, leaf, join):
        """join of leaf over the types inside of t, with types that contain themselves"""
        k = tk(t)
        r = leaf(k, t)
        if r is not None:
            return r
        if k in ("opt", "res", "arr", "list", "run", "mrun", "tensor", "pool", "set"):
            return self.every(name, t[1], leaf, join)
        if k in ("map", "smap"):
            return join(self.every(name, x, leaf, join) for x in t[1:])
        if k == "tup":
            return join(self.every(name, x, leaf, join) for x in t[1])
        if k == "nom":
            busy = self.__dict__.setdefault("busy_" + name, set())
            if t in busy:
                return join is all
            busy.add(t)
            try:
                return join(self.every(name, x, leaf, join) for _, x in self.parts(t))
            finally:
                busy.discard(t)
        return join is all

    def comparable(self, t):
        return self.every("same", t, lambda k, t: False if k in ("fn", "dynfn", "chain", "map", "smap", "set", "pool") else None, all)

    def owned(self, t):
        """Does a value of this type own memory that can change?"""
        return self.every("owned", t, lambda k, t: True if k in ("list", "tensor", "map", "smap", "set", "pool", "String") else False if k in ("run", "mrun", "str") else None, any)

    def sees(self, t):
        """Does a value of this type refer to memory at all?"""
        return self.every("sees", t, lambda k, t: True if k in ("list", "tensor", "map", "smap", "set", "pool", "String", "run", "mrun", "str") else None, any)

    def views(self, t):
        return self.every("views", t, lambda k, t: True if k in ("run", "mrun", "str") else False if k in ("list", "tensor", "map", "smap", "set", "pool", "String") else None, any)

    @staticmethod
    def fname(s):
        return "f" + s if s[0].isdigit() else s + "_" if s in CPPWORDS or s == "tag" else s

    def fields(self, t):
        d = self.types[t[1]]
        if d.k != "struct":
            return []
        sub = dict(zip((g.name for g in d.gens), t[2]))
        sub["Self"] = t
        return [(f.name if f.name is not None else str(i), self.ty(f.ty, sub), f.default) for i, f in enumerate(d.fields)]

    def variants(self, t):
        d = self.types[t[1]]
        sub = dict(zip((g.name for g in d.gens), t[2]))
        return [(v, [(f.name if f.name is not None else str(i), self.ty(f.ty, sub)) for i, f in enumerate(v.fields)]) for v in d.variants]

    def enum_numbers(self, t):
        """What int(x) gives for each variant"""
        out = []
        for v in self.types[t[1]].variants:
            num = getattr(v, "num", None)
            out.append(self.number(num, {}) if isinstance(num, N) else num if num is not None else out[-1] + 1 if out else 0)
        return out

    # ---- instances of functions
    def instance(self, fn, sub, selft=None):
        key = (id(fn), tuple(sorted(((k, v) for k, v in sub.items() if k != "Self"), key=lambda x: x[0])), selft)
        if key in self.insts:
            return self.insts[key]
        tag = [say(selft)] if selft is not None else [fn.mod] if fn.mod not in ("main", "core") else []
        base = re.sub(r"\W+", "_", "_".join(tag + [fn.name] + [say(sub[g.name]) for g in fn.gens if g.name in sub])).strip("_")
        nm, i = base + "_" if base in CPPWORDS or not tag else base, 2
        while nm in self.names:
            nm = "%s_%d" % (base, i)
            i += 1
        self.names.add(nm)
        s = dict(sub)
        if selft is not None:
            s["Self"] = selft
        it = Inst(fn, s, nm, fn.mod)
        self.insts[key] = it
        save, self.cur = self.cur, it
        it.ptypes = []
        if fn.slf:
            it.ptypes.append(("mut", selft) if fn.slf == "mut" else selft)
        for p in fn.params:
            t = self.ty(p.ty, s)
            if p.mut and tk(t) == "run":
                t = ("mrun", t[1])
            elif p.mut and tk(t) not in ("mrun", "mut"):
                t = ("mut", t)
            it.ptypes.append(t)
        it.ret = self.ty(fn.ret, s) if fn.ret is not None else "unit"
        self.cur = save
        self.queue.append(it)
        return it

    def param_cpp(self, t):
        if tk(t) == "mut":
            return self.cpp(t[1]) + " &"
        if tk(t) in ("nom", "arr", "tup", "opt", "tensor", "pool", "map", "smap", "set", "res", "dynfn"):
            return "const %s &" % self.cpp(t)
        return self.cpp(t)

    def ret_cpp(self, t):
        if t in ("unit", "never"):
            return "void"
        if tk(t) == "mut":
            return self.cpp(t[1]) + " &"
        return self.cpp(t)

    def function(self, it):
        fn = it.fn
        self.cur = it
        if fn.body is None:
            self.no("%s has no body" % it.name, fn)
        self.scan(fn.body)
        self.decide = {}
        for _ in range(80):
            self.stack, self.cache = [], {}
            try:
                head, body, tmpl = self.function1(it)
                break
            except Again:
                continue
        else:
            self.no("the types do not settle", fn)
        self.protos.append(tmpl + "static " + head + ";")
        self.texts.append((it, "\n".join(body)))
        self.bodies.append("\n// %s:%d\n%sstatic %s {\n%s\n}" % (fn.mod, fn.line, tmpl, head, "\n".join("    " + x for x in body)))
        self.cur = None

    def scan(self, body):
        """Positions of all nodes, of loops and of changes, for the question who sees whose memory"""
        self.loops, self.changes, self.uses = [], [], {}
        for k, n in enumerate(walk(body)):
            n.pos = n.last = k
        for n in walk(body):
            if n.k in ("for", "while", "loop", "closure", "tlet"):
                n.last = max(x.pos for x in walk(n))
                self.loops.append((n.pos, n.last))
            if n.k == "name":
                self.uses.setdefault(n.name, []).append(n.pos)
            r = None
            if n.k == "assign":
                for p in (n.place.items if n.place.k == "tuple" else [n.place]):
                    r = self.root(p)
                    if r:
                        self.changes.append((n.pos, r))
                r = None
            elif n.k == "mut":
                r = self.root(n.place)
            elif n.k == "call" and n.f.k == "field" and (n.f.name in MUTATORS or n.f.name in self.mutfns):
                r = self.root(n.f.e)
            if r:
                self.changes.append((n.pos, r))

    @staticmethod
    def root(n):
        while n.k in ("field", "index", "tupat", "paren", "mut", "call", "inst", "try"):
            n = n.f if n.k == "call" else n.place if n.k == "mut" else n.e
        return n.name if n.k == "name" else None

    def born(self, var):
        return getattr(var.node, "pos", -1) if var is not None and var.node is not None else -1

    def changed_later(self, names, pos):
        """May one of these variables change behind pos, further rounds of loops included?"""
        for p, nm in self.changes:
            if nm in names:
                if p > pos:
                    return True
                d = self.born(self.find(nm))
                if any(a <= pos <= b and a <= p <= b and not a <= d <= b for a, b in self.loops):
                    return True
        return False

    def last_use(self, name, pos, var):
        if any(p > pos for p in self.uses.get(name, ())):
            return False
        d = self.born(var)
        return not any(a <= pos <= b and not a <= d <= b for a, b in self.loops)

    def push(self, *a):
        self.env.append(Scope(*a))

    def function1(self, it):
        self.cur, fn = it, it.fn
        self.env = [Scope()]
        names = (["self"] if fn.slf else []) + [p.name for p in fn.params]
        ps, tmpl = [], []
        for nm, t in zip(names, it.ptypes):
            c = self.fresh(nm)
            if tk(t) == "fn":
                tmpl.append("F%d" % len(tmpl))
                ps.append("%s %s" % (tmpl[-1], c))
                self.env[-1][nm] = Var(t, c, False, False)
                continue
            ps.append("%s %s" % (self.param_cpp(t), c))
            if tk(t) == "mut":
                self.env[-1][nm] = Var(t[1], c, True, True, None)
                self.env[-1][nm].param = True
            else:
                self.env[-1][nm] = Var(t, c, tk(t) == "mrun", False)
        if fn.name == "main" and fn.mod == "main" and tk(it.ret) != "res":
            it.ret = "unit"
        head = "%s %s(%s)" % (self.ret_cpp(it.ret), it.name, ", ".join(ps))
        pre = []
        for c in fn.clauses:
            if c.k == "requires" and not any(x.k == "quant" for x in walk(c.e)):
                self.line = c.line
                v = self.silent(lambda: self.ex(c.e, "bool"))
                if v is not None:
                    pre.append("CHECK(%s, %d, \"requires\");" % (v.c, c.line))
        body = self.body(fn.body, it.ret)
        return head, pre + body, "template <%s> " % ", ".join("class " + x for x in tmpl) if tmpl else ""

    def silent(self, f):
        env, stack = list(self.env), list(self.stack)
        try:
            return f()
        except No:
            self.env, self.stack = env, stack
            return None

    def fresh(self, nm):
        self.tmp += 1
        return "%s_%d" % (re.sub(r"\W", "_", nm), self.tmp)

    def find(self, nm):
        for e in reversed(self.env):
            if nm in e:
                return e[nm]
        return None

    # ---- blocks and statements
    def body(self, b, ret):
        """The statements of the body of a function with its result"""
        self.push()
        out = []
        t = self.stmts(b.stmts, ret, "return", out)
        self.env.pop()
        if tk(ret) == "res" and ret[1] == "unit" and t not in ("done", "never"):
            out.append("return %s{true};" % self.cpp(ret))
        return out

    def give(self, v, ret, out, n):
        """return v"""
        if ret == "unit":
            if v is not None and v.c:
                out.append(v.c + ";")
            out.append("return;")
        elif tk(ret) == "mut":
            if v.t not in (ret, ret[1]) or not v.place:
                self.no("a place is wanted for %s" % say(ret), n)
            out.append("return %s;" % v.c)
        else:
            out.append("return %s;" % self.own(v, ret, n).c)

    def stmts(self, stmts, want, result, out):
        """Statements of a block. result: None = the value is dropped, "return", or the name of a variable that takes it, then the
        last entry of out is (name, value, node). Gives the type"""
        t = "unit"
        for i, s in enumerate(stmts):
            self.line = s.line or self.line
            if i < len(stmts) - 1 or s.k != "do" or result is None or want == "unit":
                t = self.stmt(s, out)
                continue
            e = s.e
            while e.k == "paren":
                e = e.e
            if tk(want) == "mut" and result == "return" and e.k in ("field", "index", "tupat", "mut", "name"):
                self.give(self.place(e, True), want, out, e)
                return "done"
            if tk(want) == "res" and want[1] == "unit" and result == "return":
                v = self.ex(e, want, drop=e.k in ("if", "match", "block"))
                if tk(v.t) in ("res", "err", "ok"):
                    self.give(v, want, out, e)
                    return "done"
                if v.c:
                    out.append(v.c + ";")
                return v.t
            v = self.ex(e, want)
            if v.t == "never":
                out.append(v.c + ";")
                return "never"
            if v.t == "unit" and want is None:
                if v.c:
                    out.append(v.c + ";")
                return "unit"
            if result == "return":
                self.give(v, want, out, e)
                return "done"
            if want is not None:
                v = self.own(v, want, e)
            out.append((result, v, e))
            return v.t
        return t

    def stmt(self, s, out):
        k = s.k
        if k == "let":
            return self.let(s, out)
        if k == "tlet":
            return self.tlet(s, out)
        if k == "do":
            v = self.ex(s.e, None, drop=True)
            if v.c:
                out.append(v.c + ";")
            return "never" if v.t == "never" else "unit"
        if k == "assign":
            return self.assign(s, out)
        if k == "return":
            if s.e is None:
                out.append("return %s{true};" % self.cpp(self.cur.ret) if tk(self.cur.ret) == "res" else "return;")
            else:
                v = self.place(s.e, True) if tk(self.cur.ret) == "mut" else self.ex(s.e, self.cur.ret)
                if v.t == "unit" and self.cur.ret != "unit":
                    out.append(v.c + ";")
                    out.append("return %s{true};" % self.cpp(self.cur.ret))
                else:
                    self.give(v, self.cur.ret, out, s.e)
            return "never"
        if k in ("break", "continue"):
            out.append(self.leave(s) + ";")
            return "never"
        if k == "while":
            out.append("for (;;) {")
            self.push()
            self.enter(s)
            pre = []
            self.conditions(s.cond, pre, "break")
            out.extend("  " + x for x in pre)
            self.loop_body(s, out)
            self.env.pop()
            return "unit"
        if k == "loop":
            out.append("for (;;) {")
            self.enter(s)
            self.loop_body(s, out)
            return "unit" if self.has_break(s.body) else "never"
        if k == "for":
            return self.for_(s, out)
        if k == "assert":
            return self.assert_(s, out)
        if k == "defer":
            self.no("defer", s)
        self.no("statement %s" % k, s)

    def assert_(self, s, out):
        text = self.source(s.cond)
        if s.msg is not None:
            c, m = self.ex(s.cond, "bool"), self.conv(self.ex(s.msg, "str"), "str", s.msg)
            out.append("if (!(%s)) { Str m_ = %s; trap(7, %d, __func__, \"%%.*s\", (int)m_.n, m_.p); }" % (c.c, m.c, s.line))
            return "unit"
        if s.cond.k == "bin" and s.cond.op in ("==", "!=", "<", "<=", ">", ">="):
            w = self.silent(lambda: self.operand_types(s.cond))
            if w is not None:
                a, b = self.fresh("a"), self.fresh("b")
                t, va, vb = w[0], self.own_view(w[1], s.cond.a), self.own_view(w[2], s.cond.b)
                self.show_need(t)
                out.append("{ %s %s = %s; %s %s = %s;" % (self.cpp(t), a, va.c, self.cpp(t), b, vb.c))
                c = self.compare(s.cond.op, V(t, a, True), V(t, b, True), s.cond)
                out.append('if (!(%s)) { String w_; show(w_, %s, true, Fmt{}); put(w_, S_("  %s  ", %d)); show(w_, %s, true, Fmt{}); push(w_, (uint8_t)0); trap(7, %d, __func__, "%%s: %%.200s", %s, (char *)w_.p); } }' % (
                    c, a, s.cond.op, len(s.cond.op) + 4, b, s.line, self.cstr(text)))
                return "unit"
        out.append("if (!(%s)) trap(7, %d, __func__, \"%%s\", %s);" % (self.conv(self.ex(s.cond, "bool"), "bool", s).c, s.line, self.cstr(text)))
        return "unit"

    @staticmethod
    def cstr(s):
        return '"%s"' % "".join(chr(b) if 32 <= b < 127 and b not in b'"\\?' else "\\%03o" % b for b in s.encode())

    def source(self, n):
        lines = self.files.get(self.cur.mod, "").split("\n")
        return lines[n.line - 1].strip()[:160] if 0 < n.line <= len(lines) else "?"

    def operand_types(self, n):
        a = self.ex(n.a, None)
        b = self.ex(n.b, a.t if a.t not in LITS and tk(a.t) != "none" else None)
        if a.t in LITS or tk(a.t) == "none":
            a = self.ex(n.a, b.t if b.t not in LITS else None)
        t = self.common(a, b, n)
        if t is None or tk(t) in ("chain", "fn", "dynfn") or t == "never":
            self.no("no assertion with two values", n)
        return t, self.conv(a, t, n), self.conv(b, t, n)

    # loops: every entry has the node, the label in C++, whether `break` has to jump, and which jumps were used
    def enter(self, s, jump=False):
        self.tmp += 1
        self.stack.append((s, "L%d" % self.tmp, jump, set()))

    def leave(self, s):
        if s.label:
            for n, l, jump, used in reversed(self.stack):
                if n is None:
                    break
                if n.label == s.label:
                    used.add(s.k)
                    return "goto %s_%s" % (l, s.k)
            self.no("no loop %s" % s.label, s)
        n, l, jump, used = self.stack[-1] if self.stack else (None,) * 4
        if n is None:
            self.no("%s outside of a loop" % s.k, s)
        if s.k == "break" and jump:
            used.add("break")
            return "goto %s_break" % l
        if s.k == "break" and getattr(s, "e", None) is not None:
            self.no("break with a value", s)
        return s.k

    def has_break(self, b):
        def go(n, depth):
            if isinstance(n, (list, tuple)):
                return any(go(x, depth) for x in n)
            if not isinstance(n, N) or n.k == "closure":
                return False
            if n.k == "break":
                return depth == 0 or n.label is not None
            d = depth + (n.k in ("for", "while", "loop"))
            return any(go(v, d) for k, v in n.__dict__.items() if k not in ("k", "line", "col"))
        return go(b, 0)

    def loop_body(self, s, out, close=1):
        self.push()
        body = []
        self.stmts(s.body.stmts, None, None, body)
        self.env.pop()
        out.extend("  " + x for x in body)
        n, l, jump, used = self.stack.pop()
        if "continue" in used:
            out.append("  %s_continue:;" % l)
        out.append("}" * close)
        if "break" in used:
            out.append("%s_break:;" % l)

    def conditions(self, c, out, fail):
        """Tests the parts of a condition in order; names of patterns are declared in the present scope"""
        for p in c.parts if c.k == "cond" else [c]:
            if p.k == "letcond":
                v = self.ex(p.value, None)
                m = self.fresh("m")
                out.append("%s %s = %s;" % (self.local(v.t), m, v.c))
                pre = []
                test = self.pat(p.pat, v.t, m, pre, v)
                if test != "true":
                    out.append("if (!(%s)) %s;" % (test, fail))
                out.extend(pre)
            else:
                out.append("if (!(%s)) %s;" % (self.conv(self.ex(p, "bool"), "bool", p).c, fail))

    def local(self, t):
        return "auto" if tk(t) in ("chain", "fn", "none") else self.cpp(t)

    def let(self, s, out):
        want = self.ty(s.ty, self.cur.sub) if s.ty is not None else self.decide.get(id(s))
        p, value = s.pat, s.value
        if value is not None and value.k == "mut":
            v = self.place(value.place, True)
            c = self.fresh(p.name)
            if tk(v.t) in ("mrun", "run"):
                out.append("%s %s = %s;" % (self.cpp(v.t), c, v.c))
                self.env[-1][p.name] = Var(("mrun", v.t[1]), c, True, True, s)
            else:
                out.append("%s &%s = %s;" % (self.cpp(v.t), c, v.c))
                self.env[-1][p.name] = Var(v.t, c, True, True, s)
            return "unit"
        if value is None:
            if want is None:
                want = self.first_value(s)
            c = self.fresh(p.name)
            out.append("%s %s{};" % (self.cpp(want), c))
            self.env[-1][p.name] = Var(want, c, True, True, s)
            return "unit"
        loose = False
        if want is None and s.mut and value.k in ("list", "repeat") and p.k == "pname":
            if value.k == "list" and not value.items:
                c = self.fresh(p.name)
                self.env[-1][p.name] = Var(("list", None), c, True, True, s, True)
                out.append("List<int64_t> %s{};" % c)
                return "unit"
            el = self.element(value)
            loose = is_lit(el)
            want = ("list", hard(el))
        v = self.ex(value, want)
        if v.t == "never":
            out.append(v.c + ";")
            return "never"
        if want is None:
            grows = s.mut and p.k == "pname" and any(q > s.pos and nm == p.name for q, nm in self.changes)
            if is_lit(v.t):
                want, loose = hard(v.t), True
            elif tk(v.t) == "none":
                self.no("None of which type", s)
            elif s.mut and (v.t == "str" and (value.k in ("str", "fstr") or grows)):
                want = "String"
            elif s.mut and p.k == "pname" and (tk(v.t) == "run" or tk(v.t) == "arr" and self.longer(p.name)):
                want = ("list", v.t[1])
            else:
                want = hard(v.t)
        if s.els is not None:
            m = self.fresh("m")
            out.append("%s %s = %s;" % (self.local(v.t), m, v.c))
            pre = []
            test = self.pat(p, v.t, m, pre, v)
            self.push()
            body = []
            self.stmts(s.els.stmts, None, None, body)
            self.env.pop()
            out.append("if (!(%s)) {" % test)
            out.extend("  " + x for x in body)
            out.append("}")
            out.extend(pre)
            return "unit"
        if s.mut or any(getattr(x, "mut", False) for x in walk(p) if x.k == "pname"):
            v = self.own(v, want, value)
        else:
            v = self.own_view(self.conv(v, want, value), value)
        if value.k == "closure":
            v = V(v.t, "[=]" + v.c[3:])
        self.bind(p, want, v, out, s.mut, s, loose)
        return "unit"

    def longer(self, name):
        """Is there a call that makes the list `name` longer or shorter?"""
        return any(n.k == "call" and n.f.k == "field" and n.f.e.k == "name" and n.f.e.name == name and n.f.name in
                   ("push", "extend", "insert", "pop", "remove", "truncate", "clear", "resize", "swap_remove", "retain") for n in walk(self.cur.fn.body))

    def first_value(self, s):
        """The type of `let x` without a value: that of the first assignment"""
        for n in walk(self.cur.fn.body):
            if n.k == "assign" and n.place.k == "name" and n.place.name == s.pat.name and n.op == "=":
                v = self.silent(lambda: self.ex(n.value, None))
                if v is not None:
                    return hard(v.t)
        self.no("the type of %s" % s.pat.name, s)

    def element(self, n):
        """The type of the elements of a list that is written down"""
        t = None
        for x in n.items if n.k == "list" else [n.e]:
            u = self.ex(x, None).t
            if t is None or is_lit(t) and not is_lit(u) or t == "ilit" and u == "flit":
                t = u
            elif tk(t) == "none":
                t = u if tk(u) == "opt" else ("opt", hard(u))
            elif tk(u) == "none" and tk(t) != "opt":
                t = ("opt", hard(t))
        return t

    def settle(self, name, t):
        """The use says what a constant or an empty list is made of"""
        v = self.find(name)
        if v is not None and v.loose and v.node is not None and self.decide.get(id(v.node)) != t:
            if id(v.node) in self.decide:
                return
            self.decide[id(v.node)] = t
            raise Again()

    def bind(self, p, t, v, out, mut=False, node=None, loose=False):
        c = v.c
        if p.k == "pwild":
            out.append("(void)(%s);" % c)
            return
        if p.k == "pname":
            if p.sub is not None:
                self.no("@ in a let", p)
            x = self.fresh(p.name)
            out.append("%s %s = %s;" % (self.local(t), x, c))
            self.env[-1][p.name] = Var(t, x, mut or p.mut, v.fresh, node if node is not None else p, loose)
            return
        x = self.fresh("t")
        out.append("%s %s = %s;" % (self.local(t), x, c))
        if p.k == "ptup" and tk(t) == "tup":
            if len(p.items) != len(t[1]):
                self.no("%d names for %s" % (len(p.items), say(t)), p)
            for i, q in enumerate(p.items):
                self.bind(q, t[1][i], V(t[1][i], "std::get<%d>(%s)" % (i, x), False, v.fresh), out, mut, node)
            return
        pre = []
        self.pat(p, t, x, pre, v)
        out.extend(pre)

    def assign(self, s, out):
        if s.place.k == "tuple":
            ps = [self.place(x, True) for x in s.place.items]
            t = ("tup", tuple(p.t for p in ps))
            v = self.conv(self.ex(s.value, t), t, s)
            x = self.fresh("t")
            out.append("%s %s = %s;" % (self.cpp(t), x, v.c))
            for i, p in enumerate(ps):
                out.append("%s = std::get<%d>(%s);" % (p.c, i, x))
            return "unit"
        if s.place.k == "name" and s.place.name == "_":
            out.append("(void)(%s);" % self.ex(s.value, None).c)
            return "unit"
        if s.place.k == "index" and s.op == "=" and self.index_set(s, out):
            return "unit"
        w = self.find(s.place.name) if s.place.k == "name" else None
        p = self.place(s.place, True)
        op = s.op[:-1]
        if s.op == "=":
            if w is not None and w.loose:
                t = self.ex(s.value, None).t
                if t == "flit" and p.t == "int":
                    self.settle(s.place.name, "f64")
                if not is_lit(t) and t != p.t and t != "never" and tk(t) != "none":
                    self.settle(s.place.name, t)
            el = ("run", p.t[1]) if tk(p.t) in ("tensor", "mrun", "run") else None
            if s.place.k == "index" and el is not None:
                v = self.ex(s.value, p.t if tk(p.t) == "tensor" else el)
                if tk(p.t) == "tensor":
                    out.append("copy_run(run(%s), run(%s), %d);" % (p.c, self.conv(v, p.t, s).c, s.line))
                else:
                    out.append("copy_run(%s, %s, %d);" % (p.c, self.conv(v, el, s).c, s.line))
                return "unit"
            v = self.own(self.ex(s.value, p.t), p.t, s.value)
            out.append("%s = %s;" % (p.c, v.c))
            return "unit"
        if p.t == "String" and op == "+":
            v = self.ex(s.value, "str")
            out.append("put_char(%s, %s);" % (p.c, v.c) if v.t == "char" else "put(%s, %s);" % (p.c, self.conv(v, "str", s).c))
            return "unit"
        if tk(p.t) == "list" and op == "+":
            out.append("extend(%s, %s);" % (p.c, self.conv(self.ex(s.value, ("run", p.t[1])), ("run", p.t[1]), s).c))
            return "unit"
        if not is_num(p.t) and p.t != "bool":
            v = self.operator(op, V(p.t, p.c, True), s.value, s)
            out.append("%s = %s;" % (p.c, self.conv(v, p.t, s).c))
            return "unit"
        if w is not None and w.loose and op not in ("<<", ">>"):
            t = self.ex(s.value, None).t
            if is_num(t) and t != p.t and (t in FLOATS or t == "u64"):
                self.settle(s.place.name, t)
            if t == "flit" and p.t == "int":
                self.settle(s.place.name, "f64")
        q = self.product(s.value)
        if op in ("+", "-") and p.t in FLOATS and q is not None:
            a, b = self.ex(q.a, None), self.ex(q.b, None)
            if a.t in FLOATS or b.t in FLOATS or "flit" in (a.t, b.t):
                a, b = self.conv(self.ex(q.a, p.t), p.t, s), self.conv(self.ex(q.b, p.t), p.t, s)
                out.append("%s = %s;" % (p.c, self.fma(op, a.c, b.c, p.c, False)))
                return "unit"
        want = "int" if op in ("<<", ">>") else p.t
        v = self.ex(s.value, want)
        if op in ("<<", ">>"):
            r = self.fresh("r")
            out.append("{ %s &%s = %s; %s = %s; }" % (self.cpp(p.t), r, p.c, r, self.shift(op, V(p.t, r, True), self.conv(v, "int", s), s).c))
            return "unit"
        if not (p.t in INTS and is_num(v.t) and v.t != p.t and op in ("+", "-", "*")):
            v = self.conv(v, want, s)
        if self.pure_place(s.place):
            out.append("%s = %s;" % (p.c, self.conv(self.arith(op, V(p.t, p.c, True), v, s), p.t, s).c))
        else:
            r = self.fresh("r")
            out.append("{ %s &%s = %s; %s = %s; }" % (self.cpp(p.t), r, p.c, r, self.conv(self.arith(op, V(p.t, r, True), v, s), p.t, s).c))
        return "unit"

    def shift(self, o, a, b, n):
        s = b.c if b.lit is not None else "SHIFT(%s, %d, %d)" % (b.c, INTS[a.t], n.line)
        return V(a.t, "((%s)((uint64_t)%s << %s))" % (self.cpp(a.t), a.c, s) if o == "<<" else "((%s)(%s >> %s))" % (self.cpp(a.t), a.c, s))

    @staticmethod
    def pure_place(n):
        while n.k in ("field", "tupat", "paren"):
            n = n.e
        return n.k == "name"

    def index_set(self, s, out):
        """m[k] = v of a map"""
        o = self.place(s.place.e, True)
        if tk(o.t) not in ("map", "smap"):
            return False
        k = self.own(self.ex(s.place.idx[0], o.t[1]), o.t[1], s.place.idx[0])
        v = self.own(self.ex(s.value, o.t[2]), o.t[2], s.value)
        self.hash_need(o.t[1])
        out.append("map_put<%s, %s>(%s, %s, %s, true);" % (self.cpp(o.t[1]), self.cpp(o.t[2]), o.c, k.c, v.c))
        return True

    def for_(self, s, out):
        q, p = s.seq, s.pat
        while q.k == "paren":
            q = q.e
        self.push()
        back = self.backwards and s.par
        if q.k == "range" and q.b is not None or q.k == "tuple":
            rs = q.items if q.k == "tuple" else [q]
            ps = p.items if q.k == "tuple" and p.k == "ptup" else [p]
            rs = [r.e if r.k == "paren" else r for r in rs]
            if len(rs) != len(ps) or any(r.k != "range" for r in rs):
                self.no("a tuple of ranges needs as many names", s)
            names = []
            for r, x in zip(rs, ps):
                a, b = self.conv(self.ex(r.a, "int"), "int", r).c, self.conv(self.ex(r.b, "int"), "int", r).c
                v, e = self.fresh(x.name if x.k == "pname" else "i"), self.fresh("e")
                names.append((v, e))
                out.append("{ int64_t %s_a = %s, %s = %s;" % (v, a, e, "(%s) + 1" % b if r.incl else b))
            for (v, e), x in zip(names, ps):
                if back:
                    out.append("for (int64_t %s_i = %s - 1; %s_i >= %s_a; %s_i--) { int64_t %s = %s_i;" % (v, e, v, v, v, v, v))
                else:
                    out.append("for (int64_t %s_i = %s_a; %s_i < %s; %s_i++) { int64_t %s = %s_i;" % (v, v, v, e, v, v, v))
                if x.k == "pname":
                    self.env[-1][x.name] = Var("int", v, x.mut, True, x)
            self.enter(s, len(rs) > 1)
            self.loop_body(s, out, len(rs))
            out.append("}" * len(rs))
            self.env.pop()
            return "unit"
        mut, en = q.k == "mut", False
        if mut:
            q = q.place
            if q.k == "call" and q.f.k == "field" and q.f.name == "enumerate":
                en, q = True, q.f.e
            if q.k == "call" and q.f.k == "field" and q.f.name == "chunks":
                return self.for_chunks(s, q, p, en, out)
            v = self.place(q, True)
        else:
            if q.k == "call" and q.f.k == "field" and q.f.name == "enumerate" and not q.args and tk(self.ex(q.f.e, None).t) in ("run", "mrun", "list", "arr"):
                en, q = True, q.f.e
            v = self.ex(q, None)
        t = v.t
        if tk(t) in ("list", "run", "mrun", "arr") or tk(t) == "tensor" and t[2] == 1:
            el = t[1]
            if el is None or el in LITS:
                self.no("the type of the elements", s)
            changed = not mut and v.root is not None and any(nm == v.root and s.pos <= pos <= s.last for pos, nm in self.changes)
            r, i = self.fresh("r"), self.fresh("i")
            if tk(t) == "arr" and not v.place:
                out.append("{ auto %s_v = %s; auto %s = run(%s_v);" % (r, v.c, r, r))
            else:
                out.append("{ auto %s = %s;" % (r, "run(deep(%s))" % ("list_of(%s)" % v.c if tk(t) in ("run", "mrun") else v.c) if changed else "run(%s)" % v.c))
            if back:
                out.append("for (int64_t %s = %s.n - 1; %s >= 0; %s--) {" % (i, r, i, i))
            else:
                out.append("for (int64_t %s = 0; %s < %s.n; %s++) {" % (i, i, r, i))
            if en:
                if p.k != "ptup":
                    self.no("enumerate needs a pair", s)
                if p.items[0].k == "pname":
                    self.env[-1][p.items[0].name] = Var("int", i, False, True, p)
                p = p.items[1]
            if p.k == "pname":
                x = self.fresh(p.name)
                if mut:
                    out.append("  %s &%s = %s.p[%s];" % (self.cpp(el), x, r, i))
                elif p.mut:
                    out.append("  %s %s = deep(%s.p[%s]);" % (self.cpp(el), x, r, i))
                else:
                    out.append("  const %s &%s = %s.p[%s]; (void)%s;" % (self.cpp(el), x, r, i, x))
                self.env[-1][p.name] = Var(el, x, mut or p.mut, mut or p.mut, p)
            elif mut and p.k == "ptup":
                for j, z in enumerate(p.items):
                    if z.k == "pname":
                        self.env[-1][z.name] = Var(el[1][j], "std::get<%d>(%s.p[%s])" % (j, r, i), True, True, z)
            else:
                pre = []
                self.bind(p, el, V(el, "%s.p[%s]" % (r, i), True), pre, False, p)
                out.extend("  " + x for x in pre)
            self.enter(s)
            self.loop_body(s, out)
            out.append("}")
            self.env.pop()
            return "unit"
        it = self.chain(v, s)
        i, o = self.fresh("it"), self.fresh("o")
        out.append("{ auto %s = %s;" % (i, it.c))
        out.append("for (;;) { auto %s = %s.next(); if (!%s.some) break;" % (o, i, o))
        pre = []
        self.bind(p, it.t[1], V(it.t[1], o + ".v", False, False), pre, False, p)
        out.extend("  " + x for x in pre)
        self.enter(s)
        self.loop_body(s, out)
        out.append("}")
        self.env.pop()
        return "unit"

    def for_chunks(self, s, q, p, en, out):
        """for x in mut xs.chunks(n)"""
        o = self.place(q.f.e, True)
        size = self.conv(self.ex(q.args[0].e, "int"), "int", s)
        c, i, z = self.fresh("r"), self.fresh("i"), self.fresh("z")
        out.append("{ auto %s = run(%s); int64_t %s = %s; int64_t %s_k = 0;" % (c, o.c, z, size.c, i))
        out.append("for (int64_t %s = 0; %s < %s.n; %s += %s, %s_k++) {" % (i, i, c, i, z, i))
        if en:
            self.env[-1][p.items[0].name] = Var("int", i + "_k", False, True, p)
            p = p.items[1]
        x = self.fresh(p.name)
        out.append("  Run<%s> %s{%s.p + %s, std::min(%s, %s.n - %s)};" % (self.cpp(o.t[1]), x, c, i, z, c, i))
        self.env[-1][p.name] = Var(("mrun", o.t[1]), x, True, True, p)
        self.enter(s)
        self.loop_body(s, out)
        out.append("}")
        self.env.pop()
        return "unit"

    # ---- places
    def place(self, n, mut=False):
        """The place that n names; what is no place becomes a value"""
        while n.k in ("paren", "mut"):
            n = n.e if n.k == "paren" else n.place
        if n.k == "name":
            v = self.find(n.name)
            return self.ex(n, None) if v is None else V(v.t, v.c, True, root=n.name)
        if n.k in ("field", "tupat"):
            if n.k == "field" and self.static(n.e) is not None:
                return self.ex(n, None)
            return self.member(n, self.place(n.e, mut))
        if n.k == "index":
            return self.index(n, self.place(n.e, mut), mut)
        return self.ex(n, None)

    def member(self, n, o):
        t, c = o.t, o.c
        if n.k == "tupat":
            if tk(t) == "tup":
                return V(t[1][n.i], "std::get<%d>(%s)" % (n.i, c), o.place, o.fresh, root=o.root)
            if tk(t) == "nom":
                f = self.fields(t)[n.i]
                return V(f[1], "%s.%s" % (c, self.fname(f[0])), o.place, o.fresh, root=o.root)
        elif tk(t) == "nom":
            for f in self.fields(t):
                if f[0] == n.name:
                    return V(f[1], "%s.%s" % (c, self.fname(f[0])), o.place, o.fresh, root=o.root)
        elif tk(t) == "tensor" and n.name == "items":
            return V(("mrun" if o.place else "run", t[1]), "run(%s)" % c, False, False, root=o.root)
        elif tk(t) == "tensor" and n.name == "shape":
            return V(("arr", "int", t[2]), c + ".d")
        elif t == "range" and n.name in ("from", "to"):
            return V("int", "%s.%s" % (c, "a" if n.name == "from" else "b"))
        elif t == "Error" and n.name in ("text", "kind"):
            return V("str" if n.name == "text" else "ErrorKind", "%s.%s" % (c, n.name))
        elif tk(t) == "handle" and n.name in ("index", "generation"):
            return V("u32", "%s.%s" % (c, n.name))
        self.no("%s has no field %s" % (say(t), getattr(n, "name", getattr(n, "i", "?"))), n)

    def index(self, n, o, mut=False):
        t, c = o.t, o.c
        k = tk(t)
        x = n.idx[0]
        run = ("mrun" if mut or k == "mrun" else "run", t[1]) if isinstance(t, tuple) else None
        if k == "tensor":
            R = t[2]
            if len(n.idx) == R and not any(y.k == "range" for y in n.idx):
                at = None
                for i, y in enumerate(n.idx):
                    j = self.position(y, "%s.d.a[%d]" % (c, i), n)
                    at = j if at is None else "(%s) * %s.d.a[%d] + %s" % (at, c, i, j)
                return V(t[1], "%s.p[%s]" % (c, at), o.place, o.fresh, root=o.root)
            if len(n.idx) == 1 and x.k == "range":
                a, b = self.bounds(x, c + ".d.a[0]")
                if R == 1:
                    return V(run, "part(run(%s), %s, %s, %d, __func__)" % (c, a, b, n.line), False, False, root=o.root)
                return V(t, "tensor_rows(%s, %s, %s, %d, __func__)" % (c, a, b, n.line), False, False, root=o.root)
            if len(n.idx) == 1:
                row = "tensor_row(%s, %s, %d, __func__)" % (c, self.conv(self.ex(x, "int"), "int", n).c, n.line)
                return V(run, "run(%s)" % row, False, False, root=o.root) if R == 2 else V(("tensor", t[1], R - 1), row, False, False, root=o.root)
            if R == 2 and x.k != "range" and n.idx[1].k == "range":                       # img[y, a..b]
                r = self.fresh("r")
                a, b = self.bounds(n.idx[1], r + ".n")
                return V(run, "({ auto %s = run(tensor_row(%s, %s, %d, __func__)); part(%s, %s, %s, %d, __func__); })" % (r, c, self.conv(self.ex(x, "int"), "int", n).c, n.line, r, a, b, n.line), False, False, root=o.root)
            self.no("these indices of a tensor", n)
        if k in ("list", "run", "mrun", "arr"):
            ln = str(t[2]) if k == "arr" else c + ".n"
            w = self.find(x.name) if x.k == "name" else None
            if x.k == "range" or w is not None and w.t == "range":
                a, b = self.bounds(x, ln) if x.k == "range" else (w.c + ".a", w.c + ".b")
                return V(run, "part(run(%s), %s, %s, %d, __func__)" % (c, a, b, n.line), False, False, root=o.root)
            if k != "arr" and not re.match(r"^[\w.]+$", c):
                r = self.fresh("r")
                if o.place or k in ("run", "mrun"):
                    return V(t[1], "(*({ auto %s = run(%s); &%s.p[%s]; }))" % (r, c, r, self.position(x, r + ".n", n)), True, False, root=o.root)
                return V(t[1], "({ auto %s = %s; %s.p[%s]; })" % (r, c, r, self.position(x, r + ".n", n)), False, o.fresh, root=o.root)
            return V(t[1], "%s%s[%s]" % (c, ".a" if k == "arr" else ".p", self.position(x, ln, n)), o.place or k != "arr", o.fresh, root=o.root)
        if t in ("str", "String"):
            if x.k != "range":
                self.no("s[i] of a text", n)
            r = self.fresh("s")
            a, b = self.bounds(x, r + ".n")
            return V("str", "({ Str %s = %s; part(%s, %s, %s, %d, __func__); })" % (r, self.conv(o, "str", n).c, r, a, b, n.line), False, False, root=o.root)
        if k == "pool":
            h = self.conv(self.ex(x, ("handle", t[1])), ("handle", t[1]), n)
            return V(t[1], "pool_at(%s, %s, %d, __func__)" % (c, h.c, n.line), True, False, root=o.root)
        if k in ("map", "smap"):
            self.hash_need(t[1])
            return V(t[2], "map_at<%s, %s>(%s, %s, %d, __func__)" % (self.cpp(t[1]), self.cpp(t[2]), c, self.conv(self.ex(x, t[1]), t[1], n).c, n.line), True, False, root=o.root)
        if k == "chain":
            return V(t[1], "({ auto r_ = collect(%s); r_.p[%s]; })" % (c, self.position(x, "r_.n", n)))
        for name in ("index_mut", "index") if mut else ("index", "index_mut"):
            kt = self.silent(lambda: self.ex(x, None).t)
            im = self.method_find(t, name, "int" if kt == "ilit" else kt) or self.method_find(t, name)
            if im is not None:
                fn, sub, st = im
                v = self.call(fn, N("call", N("x", n), f=n, args=[N("arg", N("x", n), name=None, e=x, spread=False)]), None, None, recv=c, sub0=sub, selft=st)
                m = tk(v.t) == "mut"
                return V(v.t[1] if m else v.t, v.c, m, not m, root=o.root)
        self.no("%s has no index" % say(t), n)

    def position(self, x, ln, n):
        if x.k == "fromend":
            i = "(%s - %s)" % (ln, self.conv(self.ex(x.e, "int"), "int", n).c)
        else:
            v = self.ex(x, None)
            if v.t == "charlit":
                v = self.conv(v, "int", n)
            if v.t not in INTS and v.t != "ilit":
                self.no("an index must be an integer, found %s" % say(v.t), x)
            i = str(v.lit) if v.t == "ilit" else v.c
        return "IDX(%s, %s, %d)" % (i, ln, n.line) if self.checks else "(int64_t)(%s)" % i

    def bounds(self, x, ln):
        def one(b, default):
            if b is None:
                return default
            if b.k == "fromend":
                return "(%s - %s)" % (ln, self.conv(self.ex(b.e, "int"), "int", x).c)
            return self.conv(self.ex(b, "int"), "int", x).c
        a, b = one(x.a, "(int64_t)0"), one(x.b, "(int64_t)(%s)" % ln)
        return a, "(%s) + 1" % b if x.incl else b

    # ---- who owns what
    def own(self, v, want, n):
        """v for a place that keeps it: moved when nobody uses it afterwards, otherwise copied"""
        v = self.conv(v, want, n)
        if want is not None and self.owned(want) and not v.fresh:
            e = n
            while e is not None and e.k == "paren":
                e = e.e
            if e is not None and e.k == "name":
                x = self.find(e.name)
                if x is not None and x.owner and not x.param and hasattr(e, "pos") and self.last_use(e.name, e.pos, x):
                    return V(v.t, v.c, False, True)
            return V(v.t, "deep(%s)" % v.c, False, True)
        return self.own_view(v, n)

    def own_view(self, v, n):
        """A view or second name of something that changes later becomes a copy"""
        if n is None or not self.sees(v.t) or v.fresh and not self.views(v.t):
            return v
        names = {x.name for x in walk(n) if x.k == "name" and self.find(x.name) is not None and self.find(x.name).mut and self.sees(self.find(x.name).t)}
        pos = max((x.pos for x in walk(n) if hasattr(x, "pos")), default=-1)
        if names and pos >= 0 and self.changed_later(names, pos):
            if v.t == "str":
                return V("str", "str(string_of(%s))" % v.c)
            if tk(v.t) in ("run", "mrun"):
                return V(v.t, "run(list_of(%s))" % v.c)
            if self.owned(v.t) and not v.fresh:
                return V(v.t, "deep(%s)" % v.c)
        return v

    # ---- conversions
    def lit(self, t, v, n):
        if t in INTS:
            if not isinstance(v, int):
                self.no("a float constant where %s is wanted" % t, n)
            lo, hi = (-(1 << INTS[t] - 1), (1 << INTS[t] - 1) - 1) if signed(t) else (0, (1 << INTS[t]) - 1)
            if not lo <= v <= hi:
                self.no("%d does not fit into %s" % (v, t), n)
            if t == "int":
                return "INT64_MIN" if v == lo else "(int64_t)%dll" % v if abs(v) > 0x7fffffff else "(int64_t)%d" % v
            return "(%s)%d%s" % (CNAME[t], v, "ull" if t == "u64" else "u" if t == "u32" else "")
        if t in ("f64", "f16"):
            return "((%s)%s)" % (CNAME[t], float(v).hex())
        if t == "f32":
            return "(%sf)" % struct.unpack("f", struct.pack("f", v))[0].hex()
        self.no("a number where %s is wanted" % say(t), n)

    @staticmethod
    def fits(a, b):
        """Does a value of the integer type a always fit into b?"""
        return INTS[b] > INTS[a] and (signed(b) or not signed(a)) or a == b

    def pick(self, v, x, want, some):
        """({ auto x = v; ... }) with the value of `some` converted: (text, fresh)"""
        i = self.conv(some, want, None)
        return i.c, i.fresh

    def conv(self, v, want, n):
        t = v.t
        if t == want or want is None or t == "never" or want == "unit":
            return v
        if is_lit(t):
            if is_num(want):
                return V(want, self.lit(want, v.lit, n), lit=v.lit)
            if want == "flit":
                return v
        if t == "char" and want in ("str", "String"):
            return V("str", "char_str(%s)" % v.c) if want == "str" else V("String", "string_of(char_str(%s))" % v.c)
        if t == "charlit":
            c = v.lit
            if want == "u8" and c < 128:
                return V("u8", "(uint8_t)%d" % c)
            if want in ("char", "int", "u32"):
                return V(want, "(%s)%d" % (CNAME[want], c))
            return self.conv(V("char", "(char32_t)%d" % c), want, n)
        if t == "char" and want in ("int", "u32"):
            return V(want, "(%s)%s" % (CNAME[want], v.c))
        if is_num(t) and is_num(want):
            if want in FLOATS or t in INTS and self.fits(t, want):
                return V(want, "(%s)(%s)" % (CNAME[want], v.c))
            if t == "int":
                return V(want, "TO(%s, %s, %d)" % (CNAME[want], v.c, n.line))
        k, w = tk(t), tk(want)
        if t == "String" and want == "str":
            return V("str", "str(%s)" % v.c, False, False, root=v.root)
        if t == "str" and want == "String":
            return V("String", "string_of(%s)" % v.c)
        if t in ("str", "String") and w == "run" and want[1] == "u8":
            return V(want, "run(%s)" % v.c, False, False, root=v.root)
        if w in ("run", "mrun"):
            if k == "list" and t[1] is None:
                return V(want, "%s{}" % self.cpp(want))
            if k in ("run", "mrun") and t[1] == want[1]:
                return V(want, v.c, False, v.fresh, root=v.root)
            if (k in ("list", "arr") or k == "tensor" and t[2] == 1) and t[1] == want[1]:
                if k == "arr" and not v.place:
                    x = self.fresh("l")
                    return V(want, "({ auto %s = %s; run(list_of(run(%s))); })" % (x, v.c, x))
                return V(want, "run(%s)" % v.c, False, v.fresh, root=v.root)
            if k == "chain" and t[1] == want[1]:
                return V(want, "run(collect(%s))" % v.c)
        if w == "list":
            if k == "list" and t[1] is None:
                return V(want, "%s{}" % self.cpp(want))
            if k == "chain" and t[1] == want[1]:
                return V(want, "collect(%s)" % v.c)
            if k in ("run", "mrun", "arr") and t[1] == want[1]:
                return V(want, "list_of(%s)" % self.conv(v, ("run", t[1]), n).c)
        if w == "arr" and k in ("list", "run", "mrun", "chain"):
            return V(want, "arr_of<%s, %d>(%s, %d)" % (self.cpp(want[1]), want[2], self.conv(v, ("run", want[1]), n).c, n.line))
        if w == "chain" and k != "chain":
            return self.chain(v, n)
        x = self.fresh("o")
        W = self.cpp(want) if w not in ("chain", "fn") and want not in LITS else "?"
        if w == "opt":
            if k == "none":
                return V(want, "%s{}" % W)
            if k == "opt":
                if t[1] in LITS:
                    self.no("an option of a constant", n)
                i = self.conv(V(t[1], x + ".v", False, v.fresh), want[1], n)
                return V(want, "({ auto %s = %s; %s.some ? %s{true, %s} : %s{}; })" % (x, v.c, x, W, i.c, W), False, v.fresh, root=v.root)
            i = self.conv(v, want[1], n)
            return V(want, "%s{true, %s}" % (W, i.c), False, i.fresh, root=v.root)
        if w == "res":
            if k == "err":
                return V(want, "%s{false, {}, %s}" % (W, v.c))
            if k == "ok":
                return V(want, "%s{true, %s}" % (W, self.conv(V(t[1], v.c, lit=v.lit), want[1], n).c or "Unit{}"), False, v.fresh)
            if k == "res":
                ok = "%s{true}" % W if want[1] == "unit" else "%s{true, %s}" % (W, self.conv(V(t[1], x + ".v", False, v.fresh), want[1], n).c)
                return V(want, "({ auto %s = %s; %s.ok ? %s : %s{false, {}, %s.e}; })" % (x, v.c, x, ok, W, x), False, v.fresh, root=v.root)
            if t == "unit" and want[1] == "unit":
                return V(want, "({ %s; %s{true}; })" % (v.c, W))
            i = self.conv(v, want[1], n)
            return V(want, "%s{true, %s}" % (W, i.c), False, i.fresh, root=v.root)
        if want == "Error" and t in ("str", "String"):
            return V("Error", "Error{%s}" % self.conv(v, "str", n).c)
        if w == "tup" and k == "tup" and len(t[1]) == len(want[1]):
            cs = [self.conv(V(a, "std::get<%d>(%s)" % (i, x), False, v.fresh), b, n).c for i, (a, b) in enumerate(zip(t[1], want[1]))]
            return V(want, "({ auto %s = %s; %s{%s}; })" % (x, v.c, W, ", ".join(cs)), False, v.fresh)
        if w == "arr" and k == "arr" and t[2] == want[2]:
            return V(want, "({ auto %s = %s; %s{{%s}}; })" % (x, v.c, W, ", ".join(self.conv(V(t[1], "%s.a[%d]" % (x, i)), want[1], n).c for i in range(t[2]))))
        if w == "nom" and k in ("tup", "arr") and self.types[want[1]].k == "struct":
            fs = self.fields(want)
            xs = t[1] if k == "tup" else [t[1]] * t[2]
            if len(fs) == len(xs):
                form = "std::get<%d>(" + x + ")" if k == "tup" else x + ".a[%d]"
                return V(want, "({ auto %s = %s; %s{%s}; })" % (x, v.c, W, ", ".join(self.conv(V(a, form % i), f[1], n).c for i, (a, f) in enumerate(zip(xs, fs)))))
        if w in ("fn", "dynfn") and k in ("fn", "dynfn"):
            return V(want, v.c)
        self.no("%s where %s is wanted" % (say(t), say(want)), n)

    def common(self, a, b, n):
        """One type for two values, None when there is none"""
        ta, tb = a.t, b.t
        if ta == tb:
            return hard(ta)
        if "never" in (ta, tb):
            return tb if ta == "never" else ta
        if is_lit(ta) and is_lit(tb):
            return "f64"
        both = ((ta, tb), (tb, ta))
        for x, y in both:
            if is_lit(x) and is_num(y):
                return y if y in FLOATS or x == "ilit" else None
            if x == "charlit" and y in ("char", "u8", "str", "String"):
                return y
            if tk(x) == "none":
                return y if tk(y) == "opt" else ("opt", hard(y))
        if is_num(ta) and is_num(tb):
            if ta in FLOATS or tb in FLOATS:
                return "f64" if "f64" in (ta, tb) else "f32"
            if "u64" in (ta, tb):
                return "u64" if not (signed(ta) or signed(tb)) else None
            return "int"
        if {str(ta), str(tb)} <= {"str", "String", "char"}:
            return "str"
        ka, kb = tk(ta), tk(tb)
        runs = ("list", "run", "mrun", "arr", "chain")
        if ka == "tensor" and ta[2] == 1 and kb in runs:
            ta, ka = ("run", ta[1]), "run"
        if kb == "tensor" and tb[2] == 1 and ka in runs:
            tb, kb = ("run", tb[1]), "run"
        if ka in runs and kb in runs:
            if ta[1] is None or tb[1] is None:
                return tb if ta[1] is None else ta
            if ta[1] == tb[1]:
                return ("run", ta[1])
            u = self.common(V(ta[1], ""), V(tb[1], ""), n)
            return ("arr", u, ta[2]) if u and ka == kb == "arr" and ta[2] == tb[2] else None
        for x, y in both:
            if tk(x) == "opt":
                u = self.common(V(x[1], ""), V(y[1] if tk(y) == "opt" else y, ""), n)
                return ("opt", u) if u is not None else None
            if tk(x) == "ok" and tk(y) == "err":
                return ("res", x[1])
            if tk(x) == "res" and tk(y) != "res":
                return x
            if tk(x) == "nom" and tk(y) == "tup" and self.types[x[1]].k == "struct":
                return x
        if ka == kb == "tup" and len(ta[1]) == len(tb[1]):
            us = tuple(self.common(V(x, ""), V(y, ""), n) for x, y in zip(ta[1], tb[1]))
            return ("tup", us) if None not in us else None
        return None

    # ---- expressions
    def ex(self, n, want=None, drop=False):
        if n.line:
            self.line = n.line
        e = self.env[-1]
        key = (id(n), want, drop, e.serial, len(e))
        if key in self.cache:
            return self.cache[key]
        m = getattr(self, "e_" + n.k, None)
        if m is None:
            self.no("expression %s" % n.k, n)
        r = m(n, want, drop) if n.k in ("if", "block", "match", "region", "scope") else m(n, want)
        if n.k not in ("int", "float", "bool", "none", "name", "return", "break", "continue"):
            self.cache[key] = r
            self.keep = getattr(self, "keep", [])
            self.keep.append(n)                                          # ids of nodes made here stay unique
        return r

    def e_int(self, n, want):
        return V("ilit", str(n.v), lit=n.v)

    def e_float(self, n, want):
        return V("flit", str(n.v), lit=n.v)

    def e_bool(self, n, want):
        return V("bool", "true" if n.v else "false")

    def e_none(self, n, want):
        return V(want, "%s{}" % self.cpp(want)) if want is not None and tk(want) == "opt" else V(("none",), "")

    def e_unit(self, n, want):
        return V("unit", "")

    def bytes_lit(self, b):
        return "S_(%s, %d)" % ('"%s"' % "".join(chr(c) if 32 <= c < 127 and c not in (34, 92, 63) else "\\%03o" % c for c in b), len(b))

    def e_str(self, n, want):
        return V("str", self.bytes_lit(n.v.encode() if isinstance(n.v, str) else n.v))

    def e_bytes(self, n, want):
        return V(("run", "u8"), "run(%s)" % self.bytes_lit(bytes(n.v)))

    def e_char(self, n, want):
        c = ord(n.v) if isinstance(n.v, str) else n.v
        return V("charlit", "(char32_t)%d" % c, lit=c)

    def shown(self, v, n):
        """A value in the form that show() takes"""
        if v.t in LITS:
            v = self.conv(v, hard(v.t), n)
        if tk(v.t) == "chain":
            v = V(("list", v.t[1]), "collect(%s)" % v.c)
        if v.t == ("list", None):
            v = V(("list", "int"), "List<int64_t>{}")
        if tk(v.t) == "none":
            v = V("str", 'S_("None", 4)')
        self.show_need(v.t)
        return v

    def e_fstr(self, n, want):
        w = self.fresh("w")
        out = ["String %s{};" % w]
        for p in n.parts:
            if p[0] == "text":
                if p[1]:
                    out.append("put(%s, %s);" % (w, self.bytes_lit(p[1].encode())))
                continue
            _, e, src, eq, spec = p
            if eq:
                out.append("put(%s, %s);" % (w, self.bytes_lit((src + "=").encode())))
            out.append("show_padded(%s, %s, %s);" % (w, self.shown(self.ex(e, None), n).c, self.fmt(spec, n)))
        return V("String", "({ %s %s; })" % (" ".join(out), w))

    def fmt(self, spec, n):
        if not spec:
            return "Fmt{}"
        text, subs = "", []
        if isinstance(spec, (tuple, list)):
            for x in spec:
                if isinstance(x, str):
                    text += x
                elif x[0] == "text":
                    text += x[1]
                else:
                    subs.append(x[1])
                    text += "{}"
        else:
            text = re.sub(r"\{([^}]*)\}", lambda m: (subs.append(parse_expr(m.group(1))), "{}")[1], spec)
        m = re.match(r"^(?:(.)?([<>^]))?(\+)?(#)?(0)?(\d+|\{\})?(?:\.(\d+|\{\}))?([xXbo?efds])?$", text, re.S)
        if not m:
            self.no("the format %r" % (spec,), n)
        fill, al, plus, alt, zero, width, digits, kind = m.groups()
        num = lambda x: x if x != "{}" else self.conv(self.ex(subs.pop(0), "int"), "int", n).c  # noqa: E731
        f = []
        if fill:
            f.append(".fill = %d" % ord(fill))
        if al:
            f.append(".align = '%s'" % al)
        f += [".%s = true" % nm for nm, x in (("plus", plus), ("alt", alt), ("zero", zero)) if x]
        if width:
            f.append(".width = %s" % num(width))
        if digits:
            f.append(".digits = %s" % num(digits))
        if kind and kind not in "fds":
            f.append(".kind = '%s'" % ("\\?" if kind == "?" else kind))
        return "Fmt{%s}" % ", ".join(f)

    def show_need(self, t):
        """Functions that write values of the types of a program"""
        if t in self.showdone:
            return
        self.showdone.add(t)
        k = tk(t)
        if k in ("list", "run", "mrun", "arr", "opt", "tensor", "res"):
            self.show_need(t[1])
        elif k == "tup":
            for x in t[1]:
                self.show_need(x)
        elif k in ("map", "smap", "set"):
            for x in t[1:]:
                self.show_need(x)
            value = '' if k == "set" else 'put(w, S_(": ", 2)); show(w, m.v.p[i], true, Fmt{}); '
            self.shows.append("static void show_nom(String &w, const %s &m) { put_char(w, '{'); for (int64_t i = 0; i < m.k.n; i++) { if (i) put(w, S_(\", \", 2)); show(w, m.k.p[i], true, Fmt{}); %s} put_char(w, '}'); }" % (self.cpp(t), value))
        elif k == "handle":
            self.shows.append("static void show_nom(String &w, const %s &h) { put(w, S_(\"Handle(\", 7)); show(w, (int64_t)h.index, true, Fmt{}); put_char(w, ')'); }" % self.cpp(t))
        elif k == "nom":
            self.show_nominal(t)

    def show_nominal(self, t):
        c = self.cpp(t)
        im = self.method_find(t, "show")
        if im is not None:
            it = self.instance(*im)
            self.bodies.append("static void show_nom(String &w, const %s &x) { %s(x, w); }" % (c, it.name))
            return
        d = self.types[t[1]]

        def put(vs):
            out = []
            for i, (lead, ft, c) in enumerate(vs):
                self.show_need(ft)
                out.append("put(w, %s); show(w, x.%s, true, Fmt{});" % (self.bytes_lit(((", " if i else "") + lead).encode()), c))
            return " ".join(out)
        if d.k == "struct":
            vs = [("" if d.tuple else fn + ": ", ft, self.fname(fn)) for fn, ft, _ in self.fields(t)]
            self.shows.append("static void show_nom(String &w, const %s &x) { put(w, %s); %s put_char(w, ')'); }" % (c, self.bytes_lit((t[1] + "(").encode()), put(vs)))
            return
        arms = []
        for v, fs in self.variants(t):
            vs = [("" if fn.isdigit() else fn + ": ", ft, "v%d_%d" % (v.i, i)) for i, (fn, ft) in enumerate(fs)]
            arms.append("case %d: put(w, %s); %s %s break;" % (v.i, self.bytes_lit((v.name + "(" * bool(fs)).encode()), put(vs), "put_char(w, ')');" if fs else ""))
        self.shows.append("static void show_nom(String &w, const %s &x) { switch (x.tag) { %s } }" % (c, " ".join(arms)))

    def e_paren(self, n, want):
        v = self.ex(n.e, want)
        return v if v.t in LITS or not v.c else V(v.t, "(%s)" % v.c, v.place, v.fresh, v.lit, v.root)

    def e_name(self, n, want):
        v = self.find(n.name)
        if v is not None:
            if v.loose and want is not None and v.t != want:
                if v.t == "f64" and want == "f32" or v.t == "int" and want == "u64":
                    self.settle(n.name, want)
                elif tk(v.t) == "list" and tk(want) in ("list", "run", "mrun") and want[1] is not None and v.t[1] != want[1]:
                    self.settle(n.name, ("list", want[1]))
            return V(v.t, v.c, True, root=n.name)
        s = self.cur.sub.get(n.name) if self.cur else None
        if s is not None and tk(s) == "num":
            return V("ilit", str(s[1]), lit=s[1])
        vs = self.variant_of(n.name, want)
        w = want
        while tk(w) in ("opt", "res"):
            w = w[1]
        if vs is not None and tk(w) == "nom" and w[1] == vs[0].name:
            return self.variant(vs, [], n, want)
        d = self.consts.get((self.cur.mod, n.name)) or (self.constname.get(n.name) or [None])[0]
        if d is not None:
            return self.const(d, want, n)
        if vs is not None:
            return self.variant(vs, [], n, want)
        f = self.fns.get((self.cur.mod, n.name)) or (self.byname.get(n.name) or [None])[0]
        if f is not None:
            return self.fn_value(f, want, n)
        if n.name in KINDS:
            return V("ErrorKind", str(KINDS.index(n.name)))
        self.no("unknown name %s" % n.name, n)

    def fn_value(self, f, want, n):
        sub = {}
        if want is not None and tk(want) in ("fn", "dynfn"):
            for p, t in zip(f.params, want[1]):
                self.match(p.ty, t, sub, {g.name for g in f.gens})
        for g in f.gens:
            if g.name not in sub:
                self.no("the type %s of %s" % (g.name, f.name), n)
        it = self.instance(f, sub)
        ps = ["a%d_" % i for i in range(len(it.ptypes))]
        return V(("fn", tuple(it.ptypes), it.ret), "[](%s) -> %s { return %s(%s); }" % (", ".join("%s %s" % (self.param_cpp(t), p) for t, p in zip(it.ptypes, ps)), self.ret_cpp(it.ret), it.name, ", ".join(ps)))

    def const(self, d, want, n):
        key = id(d)
        if d.ty is None and key not in self.gl and d.value.k in ("int", "float", "un", "bin", "paren", "name"):
            v = self.outside(d, lambda: self.silent(lambda: self.ex(d.value, None)))
            if v is not None and is_lit(v.t):
                return v
        if key in self.gl:
            if self.gl[key] is None:
                self.no("the constant %s needs itself" % d.name, n)
            return V(*self.gl[key], True, False)
        self.gl[key] = None
        name = self.fresh("K_" + d.name)

        def make():
            t = self.ty(d.ty, self.cur.sub) if d.ty is not None else None
            v = self.ex(d.value, t)
            t = t or hard(v.t)
            if tk(t) == "chain":
                self.no("a chain as a constant", d)
            return t, self.conv(v, t, d)
        t, v = self.outside(d, make)
        self.globals.append("static %s %s;" % (self.cpp(t), name))
        self.inits.append((name, v.c))
        self.gl[key] = (t, name)
        return V(t, name, True, False)

    def outside(self, d, f):
        """Translates something that stands outside of the present function"""
        keep = ("cur", "env", "loops", "changes", "uses", "decide", "stack", "line", "cache")
        save = {k: getattr(self, k) for k in keep}
        places = {}
        for x in walk(d.value):
            places[id(x)] = (x, getattr(x, "pos", None), getattr(x, "last", None))
        self.cur = Inst(N("fn", None, name="const", mod=d.mod), dict(getattr(d, "sub", {})), "const " + getattr(d, "name", ""), d.mod)
        self.env, self.decide, self.stack, self.cache = [Scope()], {}, [], {}
        self.scan(d.value)
        try:
            for _ in range(20):
                try:
                    return f()
                except Again:
                    self.env, self.stack, self.cache = [Scope()], [], {}
            self.no("the types do not settle", d)
        finally:
            for k in keep:
                setattr(self, k, save[k])
            for x, a, b in places.values():
                if a is not None:
                    x.pos, x.last = a, b

    def e_un(self, n, want):
        if n.op == "-":
            v = self.ex(n.e, want)
            if is_lit(v.t):
                x = -v.lit if v.t == "ilit" or v.lit != 0 else -0.0
                return V(v.t, str(x), lit=x)
            if v.t in FLOATS:
                return V(v.t, "(-%s)" % v.c)
            if v.t in INTS:
                return V("int", "SUB_I(0, %s, %d)" % (v.c, n.line))
            im = self.method_find(v.t, "neg")
            if im is None:
                self.no("- of %s" % say(v.t), n)
            it = self.instance(*im)
            return V(it.ret, "%s(%s)" % (it.name, v.c))
        if n.op == "!":
            return V("bool", "(!%s)" % self.conv(self.ex(n.e, "bool"), "bool", n).c)
        v = self.ex(n.e, want)
        if v.t == "ilit":
            return V("ilit", str(~v.lit), lit=~v.lit)
        return V(v.t, "((%s)(~%s))" % (self.cpp(v.t), v.c))

    @staticmethod
    def product(n):
        while n.k == "paren":
            n = n.e
        return n if n.k == "bin" and n.op == "*" else None

    @staticmethod
    def fma(o, x, y, c, left):
        """x * y + c, x * y - c (left), c - x * y, rounded once"""
        if o == "+":
            return "std::fma(%s, %s, %s)" % (x, y, c)
        return "std::fma(%s, %s, -(%s))" % (x, y, c) if left else "std::fma(-(%s), %s, %s)" % (x, y, c)

    def e_bin(self, n, want):
        o = n.op
        if o in ("&&", "||"):
            return V("bool", "(%s %s %s)" % (self.conv(self.ex(n.a, "bool"), "bool", n).c, o, self.conv(self.ex(n.b, "bool"), "bool", n).c))
        if o == "??":
            return self.other(n, want)
        if o in ("<<", ">>"):
            a, b = self.ex(n.a, want if want in INTS else None), self.conv(self.ex(n.b, "int"), "int", n)
            if a.t == "ilit" and b.lit is not None:
                r = a.lit << b.lit if o == "<<" else a.lit >> b.lit
                return V("ilit", str(r), lit=r)
            if a.t == "ilit":
                a = self.conv(a, want if want in INTS else "int", n)
            if a.t not in INTS:
                self.no("%s of %s" % (o, say(a.t)), n)
            return self.shift(o, a, b, n)
        if o in ("==", "!=", "<", "<=", ">", ">="):
            a = self.ex(n.a, None)
            b = self.ex(n.b, a.t if a.t not in LITS and tk(a.t) != "none" else None)
            if a.t in LITS and b.t not in LITS or tk(a.t) == "none":
                a = self.ex(n.a, b.t)
            for x, y, e in ((a, b, n.a), (b, a, n.b)):
                if x.t == "f64" and y.t == "f32" and self.is_loose(e):
                    self.settle(e.name, "f32")
            return V("bool", self.compare(o, a, b, n))
        # + - * / % and the operations on bits
        pa, pb = (self.product(n.a), self.product(n.b)) if o in ("+", "-") else (None, None)
        if (pa is None) != (pb is None):
            p, e = (pa, n.b) if pa is not None else (pb, n.a)
            vs = [self.ex(p.a, None), self.ex(p.b, None), self.ex(e, None)]
            ts = [v.t for v in vs]
            if all(is_num(t) or is_lit(t) for t in ts) and any(t in FLOATS for t in ts) and (ts[0] in FLOATS or ts[1] in FLOATS or "flit" in ts[:2]):
                self.loosen(*zip((p.a, p.b, e), vs))
                t = "f64" if "f64" in ts else "f32"
                x, y, c = (self.conv(v, t, n) for v in vs)
                return V(t, self.fma(o, x.c, y.c, c.c, pa is not None))
        w = want if want in FLOATS else None
        a, b = self.ex(n.a, w), self.ex(n.b, w)
        for v in (a, b):
            if not (is_num(v.t) or v.t in LITS or v.t in ("bool", "char")):
                return self.operator(o, a, n.b, n)
        self.loosen((n.a, a), (n.b, b))
        return self.arith(o, a, b, n, want)

    def is_loose(self, e):
        return e.k == "name" and self.find(e.name) is not None and self.find(e.name).loose

    def loosen(self, *vs):
        """A variable that began with a float constant takes the type of its partner"""
        if any(v.t == "f32" for _, v in vs) and any(v.t == "f64" for _, v in vs) and all(self.is_loose(e) for e, v in vs if v.t == "f64"):
            self.settle(next(e.name for e, v in vs if v.t == "f64"), "f32")

    def operator(self, o, a, bn, n):
        """An operator of the program, or `+` of texts and runs"""
        name = OPNAME.get(o)
        if is_lit(a.t):
            tb = self.ex(bn, None).t
            found = [t for t in ("f32", "f64", "int") if self.method_find(t, name, tb) is not None]
            if not found:
                self.no("%s of %s and %s" % (o, a.t, say(tb)), n)
            a = self.conv(a, found[0], n)
        if a.t in ("str", "String", "char", "charlit") and o == "+":
            b, a, w = self.conv(self.ex(bn, "str"), "str", n), self.conv(a, "str", n), self.fresh("w")
            return V("String", "({ String %s{}; put(%s, %s); put(%s, %s); %s; })" % (w, w, a.c, w, b.c, w))
        if tk(a.t) in ("list", "run", "arr", "mrun") and o == "+":
            r, w = ("run", a.t[1]), self.fresh("w")
            return V(("list", a.t[1]), "({ auto %s = list_of(%s); extend(%s, %s); %s; })" % (w, self.conv(a, r, n).c, w, self.conv(self.ex(bn, r), r, n).c, w))
        b = self.ex(bn, None)
        im = self.method_find(a.t, name, b.t) if name and b.t not in LITS else None
        if im is None and name and (is_num(b.t) or is_lit(b.t)):
            for t in ("f32", "f64", "int"):
                im = im or self.method_find(a.t, name, t)
        if im is None and name:
            im = self.method_find(a.t, name)
        if im is None:
            self.no("%s of %s and %s" % (o, say(a.t), say(b.t)), n)
        it = self.instance(*im)
        t = it.ptypes[1]
        return V(it.ret, "%s(%s, %s)" % (it.name, a.c, self.conv(b if b.t == t else self.ex(bn, t), t, n).c))

    def arith(self, o, a, b, n, want=None):
        ta, tb = a.t, b.t
        if ta in ("char", "charlit"):
            a = self.conv(a, "u8" if tb == "u8" and o in ("&", "|", "^") else "int", n)
        if tb in ("char", "charlit"):
            b = self.conv(b, "u8" if ta == "u8" and o in ("&", "|", "^") else "int", n)
        ta, tb = a.t, b.t
        if ta == "bool" or tb == "bool":
            if ta != tb or o not in ("&", "|", "^"):
                self.no("%s of %s and %s" % (o, ta, tb), n)
            return V("bool", "((bool)(%s %s %s))" % (a.c, o, b.c))
        plain = o in ("+", "-", "*", "/", "%")
        if is_lit(ta) and is_lit(tb):
            x, y = a.lit, b.lit
            whole = ta == tb == "ilit"
            if o in ("/", "%") and whole:
                if want in FLOATS or y == 0:
                    self.no("integer division; write f64(a) / b" if y else "a division by 0", n)
                q = abs(x) // abs(y) * (1 if (x < 0) == (y < 0) else -1)
                r = q if o == "/" else x - q * y
            else:
                r = {"+": lambda: x + y, "-": lambda: x - y, "*": lambda: x * y, "/": lambda: x / y, "&": lambda: x & y, "|": lambda: x | y, "^": lambda: x ^ y}[o]()
            return V("ilit" if whole else "flit", str(r), lit=r)
        if is_lit(ta) or is_lit(tb):
            l, y = (a, b) if is_lit(ta) else (b, a)
            if l.t == "flit" and y.t in INTS:
                l, y = self.conv(l, "f64", n), self.conv(y, "f64", n)
            elif y.t in FLOATS or not plain or y.t == "u64":
                l = self.conv(l, y.t, n)
            else:
                l, y = self.conv(l, "int", n), self.conv(y, "int", n)
            a, b = (l, y) if is_lit(ta) else (y, l)
        ta, tb = a.t, b.t
        if ta in FLOATS or tb in FLOATS:
            t = "f64" if "f64" in (ta, tb) else "f32"
            x, y = self.conv(a, t, n), self.conv(b, t, n)
            if not plain:
                self.no("%s of floats" % o, n)
            return V(t, "std::fmod(%s, %s)" % (x.c, y.c) if o == "%" else "(%s %s %s)" % (x.c, o, y.c))
        if plain:
            if "u64" in (ta, tb):
                if signed(ta) or signed(tb):
                    self.no("u64 with a signed integer", n)
                t, s = "u64", "U"
            else:
                t, s = "int", "I"
            x, y = self.conv(a, t, n), self.conv(b, t, n)
            if o in ("/", "%"):
                if b.lit is not None and b.lit not in (0, -1):
                    return V(t, "(%s %s %s)" % (x.c, o, y.c))
                return V(t, "%s(%s, %s, %s, %d)" % ("DIV" if o == "/" else "REM", CNAME[t], x.c, y.c, n.line))
            if not self.checks:
                return V(t, "(%s %s %s)" % (x.c, o, y.c))
            return V(t, "%s_%s(%s, %s, %d)" % ({"+": "ADD", "-": "SUB", "*": "MUL"}[o], s, x.c, y.c, n.line))
        if ta != tb:
            if self.fits(ta, tb):
                a = self.conv(a, tb, n)
            elif self.fits(tb, ta):
                b = self.conv(b, ta, n)
            else:
                self.no("%s of %s and %s" % (o, ta, tb), n)
        t = a.t
        c = CNAME[t]
        if o in WRAP:
            wide = "uint32_t" if INTS[t] < 32 else c.lstrip("u") if False else "u" + c.lstrip("u")
            return V(t, "((%s)((%s)%s %s (%s)%s))" % (c, wide, a.c, WRAP[o], wide, b.c))
        if o in ("+|", "-|", "*|"):
            return V(t, "saturating<%s>((__int128)%s %s (__int128)%s)" % (c, a.c, o[0], b.c))
        if o in ("&", "|", "^"):
            return V(t, "((%s)(%s %s %s))" % (c, a.c, o, b.c))
        self.no("%s of %s" % (o, t), n)

    def compare(self, o, a, b, n):
        if a.lit is not None and b.lit is not None and is_lit(a.t) and is_lit(b.t):
            return "true" if eval("%r %s %r" % (a.lit, o, b.lit)) else "false"
        if a.t == ("list", None) or b.t == ("list", None):
            x = b if a.t == ("list", None) else a
            if x.t[1] is None:
                return "true" if o == "==" else "false"
        t = self.common(a, b, n)
        if t is None:
            self.no("comparison of %s and %s" % (say(a.t), say(b.t)), n)
        x, y = self.conv(a, t, n), self.conv(b, t, n)
        if o in ("==", "!="):
            im = self.method_find(t, "eq") if tk(t) == "nom" else None
            c = "%s(%s, %s)" % (self.instance(*im).name, x.c, y.c) if im is not None else "(%s == %s)" % (x.c, y.c)
            return c if o == "==" else "(!%s)" % c
        if is_num(t) or t in ("bool", "char"):
            return "(%s %s %s)" % (x.c, o, y.c)
        self.less_need(t)
        return {"<": "(%s < %s)" % (x.c, y.c), ">": "(%s < %s)" % (y.c, x.c), ">=": "(!(%s < %s))" % (x.c, y.c), "<=": "(!(%s < %s))" % (y.c, x.c)}[o]

    def less_need(self, t):
        """operator< for structures: from left to right"""
        if t in self.lessdone:
            return
        self.lessdone.add(t)
        k = tk(t)
        if k in ("list", "run", "mrun", "arr", "opt"):
            self.less_need(t[1])
        elif k == "tup":
            for x in t[1]:
                self.less_need(x)
        elif k == "nom":
            c = self.cpp(t)
            if t[1] == "Reverse":
                self.less_need(t[2][0])
                self.shows.append("static bool operator<(const %s &a, const %s &b) { return total_less(b.f0, a.f0); }" % (c, c))
                return
            im = self.method_find(t, "cmp")
            if im is not None:
                self.shows.append("static bool operator<(const %s &a, const %s &b);" % (c, c))
                self.bodies.append("static bool operator<(const %s &a, const %s &b) { return %s(a, b).tag == 0; }" % (c, c, self.instance(*im).name))
                return
            ps = self.parts(t)
            for _, x in ps:
                self.less_need(x)
            fs = (["tag"] if self.types[t[1]].k == "enum" else []) + [f for f, _ in ps]
            self.shows.append("static bool operator<(const %s &a, const %s &b) { %s return false; }" % (c, c, " ".join("if (total_less(a.%s, b.%s)) return true; if (total_less(b.%s, a.%s)) return false;" % (f, f, f, f) for f in fs)))

    def hash_need(self, t):
        if t in self.hashdone:
            return
        self.hashdone.add(t)
        k = tk(t)
        if k in ("list", "run", "mrun", "arr", "opt"):
            self.hash_need(t[1])
        elif k == "tup":
            for x in t[1]:
                self.hash_need(x)
        elif k == "nom":
            ps = self.parts(t)
            for _, x in ps:
                self.hash_need(x)
            fs = (["tag"] if self.types[t[1]].k == "enum" else []) + [f for f, _ in ps]
            self.shows.append("static uint64_t hash_nom(const %s &a) { uint64_t h = 9; %s return h; }" % (self.cpp(t), " ".join("h = mix64(h * 31 + hash_(a.%s));" % f for f in fs)))

    def other(self, n, want):
        """a ?? b"""
        a = self.ex(n.a, None)
        k = tk(a.t)
        if k not in ("opt", "res"):
            self.no("?? needs an option or a result, found %s" % say(a.t), n)
        t = a.t[1]
        b = self.ex(n.b, t)
        o = self.fresh("o")
        flag = "some" if k == "opt" else "ok"
        if b.t == "never":
            return V(t, "({ auto %s = %s; if (!%s.%s) { %s; } %s.v; })" % (o, a.c, o, flag, b.c, o), False, a.fresh, root=a.root)
        if tk(b.t) == "opt" and tk(t) != "opt":
            t = b.t
        elif {t if isinstance(t, str) else "", b.t if isinstance(b.t, str) else ""} == {"str", "String"}:
            t = "str"
        b = self.conv(b, t, n)
        return V(t, "({ auto %s = %s; %s.%s ? %s : %s; })" % (o, a.c, o, flag, self.conv(V(a.t[1], o + ".v", False, a.fresh), t, n).c, b.c), False, a.fresh and b.fresh, root=a.root or b.root)

    def e_chain(self, n, want):
        vs = [self.ex(x, None) for x in n.items]
        real = [v.t for v in vs if v.t not in LITS]
        vs = [self.ex(x, real[0]) if v.t in LITS and real else v for x, v in zip(n.items, vs)]
        return V("bool", "(%s)" % " && ".join(self.compare(o, vs[i], vs[i + 1], n) for i, o in enumerate(n.ops)))

    # blocks, if, match: a value goes into a variable
    def branch(self, b, want, drop, res):
        """Statements of a branch whose value goes into `res`: (type, statements, value, node of the value)"""
        self.push()
        out = []
        if b.k in ("assign", "return", "break", "continue"):
            t = self.stmt(b, out)
        else:
            stmts = b.stmts if b.k == "block" else [N("do", N("x", b), e=b, pos=getattr(b, "pos", 0))]
            t = self.stmts(stmts, None if drop else want, None if drop else res, out)
        self.env.pop()
        v = e = None
        if out and isinstance(out[-1], tuple):
            _, v, e = out.pop()
        return t, out, v, e

    def join(self, bs, want, n):
        """One type for the values of several branches"""
        if want is not None:
            return want
        t = None
        for _, _, v, _ in bs:
            if v is None:
                continue
            if t is None:
                t = V(v.t, "", lit=v.lit)
            elif is_lit(t.t) and is_lit(v.t):
                t = V("ilit" if t.t == v.t == "ilit" else "flit", "")
            else:
                c = self.common(t, V(v.t, "", lit=v.lit), n)
                if c is None:
                    self.no("branches of %s and %s" % (say(t.t), say(v.t)), n)
                t = V(c, "")
        return None if t is None else hard(t.t)

    def finish(self, b, res, t, n):
        """The statements of a branch that stores its value"""
        _, out, v, e = b
        if v is None:
            return " ".join(out)
        if t is None or t == "unit":
            return " ".join(out + ([v.c + ";"] if v.c else []))
        return " ".join(out + ["%s = %s;" % (res, self.conv(v, t, n).c)])

    def bare(self, n):
        """Whether all values of a branch are constants without a type"""
        if n.k == "block":
            return len(n.stmts) == 1 and n.stmts[0].k == "do" and self.bare(n.stmts[0].e)
        if n.k == "if":
            return n.b is not None and self.bare(n.a) and self.bare(n.b)
        return n.k in ("int", "float")

    def e_if(self, n, want, drop=False):
        drop = drop or want == "unit"
        parts = n.cond.parts if n.cond.k == "cond" else [n.cond]
        simple = not any(p.k == "letcond" for p in parts)
        res, label, end = self.fresh("r"), self.fresh("else"), self.fresh("end")
        self.push()
        pre = []
        if simple:
            c = " && ".join(self.conv(self.ex(p, "bool"), "bool", p).c for p in parts)
        else:
            self.conditions(n.cond, pre, "goto %s" % label)
        a = self.branch(n.a, want, drop or n.b is None, res)
        self.env.pop()
        if n.b is None:
            if simple:
                return V("unit", "if (%s) { %s }" % (c, " ".join(a[1])))
            return V("unit", "{ { %s %s } %s:; }" % (" ".join(pre), " ".join(a[1]), label))
        # numbers without a type in the other branches take the type of the first one
        first = a[2].t if want is None and not drop and a[2] is not None and is_num(a[2].t) and not is_lit(a[2].t) and self.bare(n.b) else want
        b = self.branch(n.b, first, drop, res)
        never = a[0] == "never" and b[0] == "never"
        t = None if drop or never else self.join([a, b], want, n)
        fr = all(x[2] is None or x[2].fresh for x in (a, b))
        root = next((x[2].root for x in (a, b) if x[2] is not None and x[2].root), None)
        if simple and t is not None and t != "unit" and not a[1] and not b[1] and a[2] is not None and b[2] is not None:
            return V(t, "(%s ? %s : %s)" % (c, self.conv(a[2], t, n).c, self.conv(b[2], t, n).c), False, fr, root=root)
        sa, sb = self.finish(a, res, t, n), self.finish(b, res, t, n)
        text = "if (%s) { %s } else { %s }" % (c, sa, sb) if simple else "{ { %s %s goto %s; } %s: { %s } %s:; }" % (" ".join(pre), sa, end, label, sb, end)
        if t is None or t == "unit":
            return V("never" if never else "unit", text)
        return V(t, "({ %s %s{}; %s %s; })" % (self.cpp(t), res, text, res), False, fr, root=root)

    def e_block(self, n, want, drop=False):
        b = self.branch(n, want, drop, self.fresh("r"))
        if b[2] is None:
            return V("never" if b[0] == "never" else "unit", "{ %s }" % " ".join(b[1]))
        if not b[1]:
            return b[2]
        return V(b[2].t, "({ %s %s; })" % (" ".join(b[1]), b[2].c), False, b[2].fresh, b[2].lit, b[2].root)

    def e_region(self, n, want, drop=False):
        return self.e_block(n.body, want, drop)

    e_scope = e_region

    def e_attempt(self, n, want):
        """A block whose broken promises become an error"""
        save, ret = self.cur, want if tk(want) == "res" else None
        inner = Inst(save.fn, save.sub, save.name, save.mod)
        self.cur = inner
        self.push()
        self.stack.append((None,) * 4)
        if ret is None:
            inner.ret = ("res", None)
            res = self.branch(n.body, None, False, "r_")
            t = res[2].t if res[2] is not None else "unit"
            ret = t if tk(t) == "res" else ("res", hard(t))
        inner.ret = ret
        out = self.body(n.body, ret)
        self.stack.pop()
        self.env.pop()
        self.cur = save
        c = self.cpp(ret)
        return V(ret, "[&]() -> %s { try { %s } catch (Trap &t_) { return %s{false, {}, Error{str(string_of(S_(t_.text, (int64_t)strlen(t_.text)))), %d}}; } }()" % (c, " ".join(out), c, KINDS.index("Trap")))

    def e_match(self, n, want, drop=False):
        drop = drop or want == "unit"
        v = self.ex(n.e, None)
        if v.t in LITS:
            v = self.conv(v, hard(v.t), n)
        m, res, end = self.fresh("m"), self.fresh("r"), self.fresh("end")
        arms = []
        for a in n.arms:
            self.push()
            pre = []
            test = self.pat(a.pat, v.t, m, pre, v)
            g = self.conv(self.ex(a.guard, "bool"), "bool", a).c if a.guard is not None else None
            b = self.branch(a.body, want, drop, res)
            self.env.pop()
            arms.append((test, pre, g, b, a))
        never = all(a[3][0] == "never" for a in arms)
        t = None if drop or never else self.join([a[3] for a in arms], want, n)
        out = []
        for test, pre, g, b, a in arms:
            s = "%s goto %s;" % (self.finish(b, res, t, a), end)
            s = "%s %s" % (" ".join(pre), "if (%s) { %s }" % (g, s) if g is not None else s)
            out.append("if (%s) { %s }" % (test, s) if test != "true" else "{ %s }" % s)
        out = "{ %s %s = %s; %s trap(8, %d, __func__, \"no arm fits\"); } %s:;" % (self.local(v.t), m, v.c, " ".join(out), n.line, end)
        if t is None or t == "unit":
            return V("never" if never else "unit", "{ %s }" % out)
        vs = [a[3][2] for a in arms if a[3][2] is not None]
        return V(t, "({ %s %s{}; %s %s; })" % (self.cpp(t), res, out, res), False, all(x.fresh for x in vs), root=next((x.root for x in vs if x.root), None))

    def pat(self, p, t, m, pre, v=None):
        """The test for a pattern; its names are declared in `pre`"""
        fresh, k = v.fresh if v is not None else False, tk(t)

        def every(ts):
            ts = [x for x in ts if x != "true"]
            return "(%s)" % " && ".join(ts) if ts else "true"
        if p.k == "pwild":
            return "true"
        if p.k == "pname":
            if p.name == "None" and k == "opt":
                return "!%s.some" % m
            vs = self.variant_of(p.name, t) if k == "nom" else None
            if vs is not None and vs[0].name == t[1]:
                return "%s.tag == %d" % (m, vs[1].i)
            if t == "ErrorKind" and p.name in KINDS:
                return "%s == %d" % (m, KINDS.index(p.name))
            if p.name[0].isupper():                                    # a constant (1.8), and an error when there is none
                return self.compare("==", V(t, m, True), self.ex(N("name", p, name=p.name), t), p)
            x = self.fresh(p.name)
            pre.append("%s %s = %s; (void)%s;" % (self.local(t), x, m, x))
            self.env[-1][p.name] = Var(t, x, p.mut, fresh, p)
            return self.pat(p.sub, t, m, pre, v) if p.sub is not None else "true"
        if p.k == "none" or p.k == "plit" and p.e.k == "none":
            return "!%s.some" % m
        if p.k == "bool":
            return m if p.v else "!" + m
        if p.k == "plit":
            return self.compare("==", V(t, m, True), self.ex(p.e, t), p)
        if p.k == "prange":
            return "(%s && %s)" % (self.compare(">=", V(t, m, True), self.ex(p.a, t), p) if p.a is not None else "true",
                                   self.compare("<=" if p.incl else "<", V(t, m, True), self.ex(p.b, t), p) if p.b is not None else "true")
        if p.k == "por":
            return "(%s)" % " || ".join([self.pat(q, t, m, pre, v) for q in p.items])
        if p.k == "ptup" and k == "tup":
            return every([self.pat(q, t[1][i], "std::get<%d>(%s)" % (i, m), pre, v) for i, q in enumerate(p.items)])
        if p.k == "prun" and k in ("list", "run", "mrun", "arr"):
            ln, ptr = str(t[2]) if k == "arr" else m + ".n", m + (".a" if k == "arr" else ".p")
            need = len(p.front) + len(p.back)
            ts = ["%s %s %d" % (ln, ">=" if p.dots else "==", need)]
            ts += [self.pat(q, t[1], "%s[%d]" % (ptr, i), pre, v) for i, q in enumerate(p.front)]
            ts += [self.pat(q, t[1], "%s[%s - %d]" % (ptr, ln, len(p.back) - i), pre, v) for i, q in enumerate(p.back)]
            if p.rest:
                x = self.fresh(p.rest)
                pre.append("Run<%s> %s{(%s *)%s + %d, %s - %d};" % (self.cpp(t[1]), x, self.cpp(t[1]), ptr, len(p.front), ln, need))
                self.env[-1][p.rest] = Var(("run", t[1]), x, False, False, p)
            return every(ts)
        if p.k == "pctor":
            nm, items = p.path[-1], p.items or []
            if k == "opt" and nm == "Some":
                return every(["%s.some" % m, self.pat(items[0][1], t[1], m + ".v", pre, v)])
            if k == "opt":                                              # a variant inside of an option
                return every(["%s.some" % m, self.pat(p, t[1], m + ".v", pre, v)])
            if k == "res" and nm in ("Ok", "Err"):
                ok = nm == "Ok"
                return every([("" if ok else "!") + m + ".ok"] + ([self.pat(items[0][1], t[1] if ok else "Error", m + (".v" if ok else ".e"), pre, v)] if items else []))
            if k == "nom" and self.types[t[1]].k == "struct":
                fs, ts = self.fields(t), []
                for i, (fn, q) in enumerate(items):
                    f = fs[i] if fn is None else next((x for x in fs if x[0] == fn), None)
                    if f is None:
                        self.no("%s has no field %s" % (say(t), fn), p)
                    ts.append(self.pat(q, f[1], "%s.%s" % (m, self.fname(f[0])), pre, v))
                return every(ts)
            for w, fs in self.variants(t) if k == "nom" else []:
                if w.name == nm:
                    ts = ["%s.tag == %d" % (m, w.i)]
                    for i, (fn, q) in enumerate(items):
                        j = i if fn is None else next((x for x, f in enumerate(fs) if f[0] == fn), None)
                        if j is None or j >= len(fs):
                            self.no("%s has no part %s" % (nm, fn or i), p)
                        ts.append(self.pat(q, fs[j][1], "%s.v%d_%d" % (m, w.i, j), pre, v))
                    return every(ts)
        self.no("pattern %s of %s" % (p.k, say(t)), p)

    def variant_of(self, name, want):
        """(enum, variant) for a bare name, None when it is no variant"""
        vs = self.variants_by.get(name)
        if not vs:
            return None
        w = want
        while tk(w) in ("opt", "res"):
            w = w[1]
        if tk(w) == "nom":
            for d, v in vs:
                if d.name == w[1]:
                    return d, v
        if len(vs) == 1:
            return vs[0]
        mine = [x for x in vs if x[0].mod == self.cur.mod]
        return mine[0] if len(mine) == 1 else None

    def variant(self, dv, args, n, want):
        d, v = dv
        w = want
        while tk(w) in ("opt", "res"):
            w = w[1]
        if tk(w) == "nom" and w[1] == d.name:
            t = w
        else:
            sub = {}
            for f, a in zip(v.fields, args):
                self.match(f.ty, self.ex(a.e, None).t, sub, {g.name for g in d.gens})
            t = ("nom", d.name, tuple(sub.get(g.name, "int") for g in d.gens))
        fs = next(x for y, x in self.variants(t) if y.name == v.name)
        names, vals = [f[0] for f in fs], [None] * len(fs)
        for i, a in enumerate(args):
            j = names.index(a.name) if a.name else i
            if j >= len(fs):
                self.no("%s has %d parts" % (v.name, len(fs)), n)
            vals[j] = self.own(self.ex(a.e, fs[j][1]), fs[j][1], a.e).c
        if None in vals:
            self.no("a part of %s is missing" % v.name, n)
        c = self.cpp(t)
        if not vals:
            return V(t, "%s{%d}" % (c, v.i))
        x = self.fresh("e")
        return V(t, "({ %s %s{%d}; %s %s; })" % (c, x, v.i, " ".join("%s.v%d_%d = %s;" % (x, v.i, i, y) for i, y in enumerate(vals)), x))

    def e_tuple(self, n, want):
        w = want[1] if tk(want) == "tup" and len(want[1]) == len(n.items) else None
        if tk(want) == "nom" and self.types[want[1]].k == "struct" and len(self.fields(want)) == len(n.items):
            w = [f[1] for f in self.fields(want)]
        vs = []
        for i, x in enumerate(n.items):
            v = self.ex(x, w[i] if w else None)
            t = w[i] if w else hard(v.t)
            if tk(t) == "none":
                self.no("None of which type", x)
            vs.append(self.own(v, t, x))
        t = want if w and tk(want) == "nom" else ("tup", tuple(v.t for v in vs))
        return V(t, "%s{%s}" % (self.cpp(t), ", ".join(v.c for v in vs)))

    def e_list(self, n, want):
        if tk(want) == "nom" and self.types[want[1]].k == "struct" and len(self.fields(want)) == len(n.items):
            return self.e_tuple(n, want)
        el = want[1] if tk(want) in ("list", "arr", "run", "mrun") else None
        if not n.items:
            return V(want, "%s{}" % self.cpp(want)) if el is not None else V(("list", None), "")
        if el is None:
            el = hard(self.element(n))
        t = ("arr", el, len(n.items))
        c = "%s{{%s}}" % (self.cpp(t), ", ".join(self.own(self.ex(x, el), el, x).c for x in n.items))
        if tk(want) in ("list", "run", "mrun"):
            x = self.fresh("l")
            return V(("list", el), "({ %s %s = %s; list_of(run(%s)); })" % (self.cpp(t), x, c, x))
        return V(t, c)

    def e_repeat(self, n, want):
        el = want[1] if tk(want) in ("list", "arr", "run", "mrun") else None
        v = self.ex(n.e, el)
        el = el or hard(v.t)
        v = self.own(v, el, n.e)
        c = self.conv(self.ex(n.n, "int"), "int", n)
        size = want[2] if tk(want) == "arr" else c.lit if want is None else None
        if size is not None:
            t, x = ("arr", el, size), self.fresh("a")
            return V(t, "({ %s %s; for (int64_t k_ = 0; k_ < %d; k_++) %s.a[k_] = %s; %s; })" % (self.cpp(t), x, size, x, v.c, x))
        return V(("list", el), "repeat_<%s>(%s, %s, %d)" % (self.cpp(el), c.c, v.c, n.line))

    def e_map(self, n, want):
        if tk(want) not in ("map", "smap"):
            a, b = self.ex(n.pairs[0][0], None).t, self.ex(n.pairs[0][1], None).t
            want = ("map", "str" if a in ("str", "String") else hard(a), hard(b))
        self.hash_need(want[1])
        x, c = self.fresh("m"), self.cpp(want)
        put = "map_put<%s, %s>(%s, %%s, %%s, true);" % (self.cpp(want[1]), self.cpp(want[2]), x)
        return V(want, "({ %s %s{}; %s %s; })" % (c, x, " ".join(put % (self.own(self.ex(a, want[1]), want[1], a).c, self.own(self.ex(b, want[2]), want[2], b).c) for a, b in n.pairs), x))

    def e_range(self, n, want):
        a = self.conv(self.ex(n.a, "int"), "int", n).c if n.a is not None else "(int64_t)0"
        b = self.conv(self.ex(n.b, "int"), "int", n).c if n.b is not None else "INT64_MAX"
        return V("range", "ItRange{%s, %s}" % (a, "(%s) + 1" % b if n.incl else b))

    def e_field(self, n, want):
        s = self.static(n.e)
        if s is None:
            return self.member(n, self.place(n.e))
        kind, x = s
        if kind == "mod":
            d, f = self.consts.get((x, n.name)), self.fns.get((x, n.name))
            if d is not None:
                return self.const(d, want, n)
            if f is not None:
                return self.fn_value(f, want, n)
            self.no("no name %s.%s" % (x, n.name), n)
        if kind == "gen":
            d = self.types.get(x)
            for v in d.variants if d is not None and d.k == "enum" else ():
                if v.name == n.name:
                    return self.variant((d, v), [], n, want)
            x = want
        return self.type_const(x, n.name, want, n)

    def type_const(self, t, name, want, n):
        if tk(t) == "nom" and self.types[t[1]].k == "enum":
            for v in self.types[t[1]].variants:
                if v.name == name:
                    return self.variant((self.types[t[1]], v), [], n, t)
        if is_num(t):
            c = "std::numeric_limits<%s>::" % CNAME[t]
            f = {"INFINITY": "infinity()", "NAN": "quiet_NaN()", "MAX": "max()", "MIN": "lowest()", "EPSILON": "epsilon()", "MIN_POSITIVE": "min()"}
            if t in FLOATS and name in f:
                return V(t, c + f[name])
            if t in INTS and name in ("MAX", "MIN"):
                v = ((1 << INTS[t] - 1) - 1 if signed(t) else (1 << INTS[t]) - 1) if name == "MAX" else (-(1 << INTS[t] - 1) if signed(t) else 0)
                return V(t, self.lit(t, v, n), lit=v)
            if name == "BITS":
                b = INTS.get(t) or FLOATS.get(t)
                return V("ilit", str(b), lit=b)
        for im in self.impls:
            sub = {}
            if name in im.consts and self.match(im.ty, t, sub, {g.name for g in im.gens}):
                d = im.consts[name]
                if im.gens:
                    key = ("d", id(d), t)
                    if key not in self.gl:
                        d2 = N("const", None, name=d.name, ty=d.ty, value=d.value, mod=d.mod, sub=dict(sub, Self=t))
                        d2.line = d.line
                        self.gl[key] = d2
                    d = self.gl[key]
                else:
                    d.sub = {"Self": t}
                return self.const(d, want, n)
        self.no("%s has no constant %s" % (say(t), name), n)

    def static(self, e):
        """("type", t), ("gen", name) or ("mod", name) when the expression names one of them"""
        if e.k == "name" and self.find(e.name) is None:
            nm = e.name
            s = self.cur.sub.get(nm)
            if s is not None and tk(s) != "num":
                return "type", s
            if nm in CNAME and nm not in ("range", "unit"):
                return "type", nm
            if nm == "i64":
                return "type", "int"
            if nm in self.types:
                d = self.types[nm]
                if d.k == "alias" and not d.gens or d.k != "alias" and not d.gens:
                    return "type", self.ty(N("tname", N("x", e), path=[nm], args=[]), {})
                return "gen", nm
            if nm in GENERIC:
                return "gen", nm
            if re.match(r"([fiu]\d+)x(\d+)$", nm):
                return "type", self.ty(N("tname", N("x", e), path=[nm], args=[]), {})
            if nm in self.mods or nm in BUILT:
                return "mod", nm
        if e.k == "inst" and e.e.k == "name" and (e.e.name in self.types or e.e.name in GENERIC):
            return "type", self.ty(N("tname", N("x", e), path=[e.e.name], args=e.types), self.cur.sub)
        if e.k == "field" and e.e.k == "name" and self.find(e.e.name) is None and e.e.name in self.mods and e.name in self.types:
            return self.static(N("name", N("x", e), name=e.name))
        return None

    def e_index(self, n, want):
        return self.index(n, self.place(n.e))

    def e_tupat(self, n, want):
        return self.member(n, self.place(n.e))

    def e_mut(self, n, want):
        return self.place(n.place, True)

    def e_try(self, n, want):
        v = self.ex(n.e, None)
        o, ret, k = self.fresh("o"), self.cur.ret, tk(v.t)
        if k == "opt":
            if tk(ret) == "res":
                r = self.cpp(ret) if ret[1] is not None else "Res<Unit>"
                return V(v.t[1], "({ auto %s = %s; if (!%s.some) return %s{false, {}, Error{S_(\"there is no value\", 17), 1}}; %s.v; })" % (o, v.c, o, r, o), False, v.fresh, root=v.root)
            if tk(ret) != "opt":
                self.no("? of an option needs a function that gives an option", n)
            return V(v.t[1], "({ auto %s = %s; if (!%s.some) return %s{}; %s.v; })" % (o, v.c, o, self.cpp(ret), o), False, v.fresh, root=v.root)
        if k == "res":
            if tk(ret) != "res":
                self.no("? needs a function that gives a result", n)
            r = self.cpp(ret) if ret[1] is not None else "Res<Unit>"
            return V(v.t[1], "({ auto %s = %s; if (!%s.ok) return %s{false, {}, %s.e}; %s.v; })" % (o, v.c, o, r, o, o), False, v.fresh, root=v.root)
        return v

    def e_is(self, n, want):
        v = self.ex(n.e, None)
        m = self.fresh("m")
        self.push()
        t = self.pat(n.pat, v.t, m, [], v)
        self.env.pop()
        return V("bool", "({ %s %s = %s; %s; })" % (self.local(v.t), m, v.c, t))

    def e_return(self, n, want):
        out = []
        self.stmt(n, out)
        return V("never", " ".join(out).rstrip(";"))

    def e_break(self, n, want):
        return V("never", self.leave(n))

    e_continue = e_break

    def e_as(self, n, want):
        return self.construct(self.ty(n.ty, self.cur.sub), N("call", N("x", n), f=n, args=[N("arg", N("x", n), name=None, e=n.e, spread=False)]), want)

    def e_loop(self, n, want):
        out = []
        t = self.stmt(n, out)
        return V(t, "{ %s }" % " ".join(out))

    def e_closure(self, n, want):
        if want is not None and tk(want) not in ("fn", "dynfn"):
            self.no("a closure where %s is wanted" % say(want), n)
        self.push()
        ps, pre, pts = [], [], []
        for i, (p, ty) in enumerate(n.params):
            t = self.ty(ty, self.cur.sub) if ty is not None else want[1][i] if want is not None and i < len(want[1]) else None
            if t is None:
                self.no("the type of a parameter of the closure", n)
            pts.append(t)
            c = self.fresh(p.name if p.k == "pname" else "p")
            if tk(t) == "mut":
                self.env[-1][p.name] = Var(t[1], c, True, True, p)
                ps.append("%s &%s" % (self.cpp(t[1]), c))
            else:
                if p.k == "pname":
                    self.env[-1][p.name] = Var(t, c, False, False, p)
                else:
                    self.bind(p, t, V(t, c, True), pre, False, p)
                ps.append("%s %s" % (self.param_cpp(t), c))
        save = self.cur
        inner = Inst(save.fn, save.sub, save.name, save.mod)
        ret = want[2] if want is not None else None
        inner.ret = ret
        self.cur = inner
        self.stack.append((None,) * 4)
        if n.body.k == "block":
            stmts = n.body.stmts
        else:
            stmts = [n.body if n.body.k in ("assign", "return") else N("do", N("x", n.body), e=n.body, pos=getattr(n.body, "pos", 0))]
        if ret is None:
            for x in walk(n.body):
                if x.k == "return" and x.e is not None and inner.ret is None:
                    v = self.silent(lambda: self.ex(x.e, None))
                    inner.ret = hard(v.t) if v is not None else None
            if any(x.k == "try" for x in walk(n.body)) and inner.ret is None:
                inner.ret = ("res", None)
            self.push()
            o = []
            t = self.stmts(stmts, None, "r_", o)
            self.env.pop()
            t = hard(o[-1][1].t) if o and isinstance(o[-1], tuple) else "unit"
            ret = inner.ret if inner.ret not in (None, ("res", None)) else t if t != "never" else "unit"
            if tk(ret) in ("ok", "err"):
                ret = ("res", ret[1] if len(ret) > 1 else "unit")
            inner.ret = ret
        out = pre + self.body(N("block", N("x", n.body), stmts=stmts), ret)
        self.stack.pop()
        self.cur = save
        self.env.pop()
        return V(("fn", tuple(pts), ret), "[&](%s) -> %s { %s }" % (", ".join(ps), self.ret_cpp(ret), " ".join(out)))

    # ---- calls
    def method_find(self, t, name, second=None):
        """(function, types, Self) for x.name(...). second: the type of the first argument, where operators have several forms"""
        best = None
        for im, f in self.by_method.get(name, ()):
            sub = {}
            if not self.match(im.ty, t, sub, {g.name for g in im.gens}):
                continue
            if second is not None and (not f.params or self.silent(lambda: self.ty(f.params[0].ty, dict(sub, Self=t))) != second):
                continue
            if im.trait is None or f in im.fns:
                return f, sub, t
            best = best or (f, sub, t)
        return best

    def e_inst(self, n, want):
        self.no("types without a call", n)

    def e_call(self, n, want):
        f = n.f
        while f.k == "paren":
            f = f.e
        targs = None
        if f.k == "inst":
            s = self.static(f)
            if s is not None and s[0] == "type":
                return self.construct(s[1], n, want)
            targs, f = [self.ty(x, self.cur.sub) for x in f.types], f.e
            if f.k == "field" and f.name == "array_chunks":
                o = self.chain(self.place(f.e) if self.is_place(f.e) else self.ex(f.e, None), n)
                r = "run(%s)" % o.c[5:-1] if o.c.startswith("iter(") else "run(collect(%s))" % o.c
                return V(("chain", ("arr", o.t[1], targs[0][1])), "ItArrays<%s, %d>{%s}" % (self.cpp(o.t[1]), targs[0][1], r), False, o.fresh, root=o.root)
        if f.k == "index" and f.e.k == "name" and self.find(f.e.name) is None and f.e.name in REDUCTIONS:
            return self.reduction(f, n, want)
        if f.k == "name":
            return self.call_name(f, n, want, targs)
        if f.k == "field":
            s = self.static(f.e)
            if s is None:
                return self.method(f, n, want, targs)
            if s[0] == "type":
                return self.static_call(s[1], f.name, n, want, targs)
            if s[0] == "gen":
                return self.static_gen(s[1], f.name, n, want, targs)
            fn = self.fns.get((s[1], f.name))
            if fn is not None:
                return self.call(fn, n, want, targs)
            if f.name in self.types:
                return self.construct(("nom", f.name, ()), n, want)
            if s[1] == "math" and n.args:
                return self.method(N("field", N("x", f), e=n.args[0].e, name=f.name), N("call", N("x", n), f=f, args=n.args[1:]), want, targs)
            if s[1] == "fs" and f.name == "write_bytes":
                b = ("run", "u8")
                return V(("res", "unit"), "write_file(%s, %s)" % (self.conv(self.ex(n.args[0].e, "str"), "str", n).c, self.conv(self.ex(n.args[1].e, b), b, n).c), False, True)
            if s[1] == "jpeg" and f.name == "decode":                 # its vectors are not known here
                r = ("res", ("tensor", ("nom", "Rgba8", ()), 2))
                return V(r, "%s{false, {}, Error{S_(\"the translator reads no JPEG\", 28), 9}}" % self.cpp(r), False, True)
            if s[1] == "fs" and f.name in ("read_bytes", "mmap"):
                return V(("res", ("list", "u8")), "read_file(%s)" % self.conv(self.ex(n.args[0].e, "str"), "str", n).c, False, True)
            self.no("no function %s.%s" % (s[1], f.name), n)
        v = self.ex(f, None)
        if tk(v.t) in ("fn", "dynfn"):
            return V(v.t[2], "%s(%s)" % (v.c, ", ".join(self.arg(a.e, t) for a, t in zip(n.args, v.t[1]))))
        self.no("call of %s" % f.k, n)

    def call_name(self, f, n, want, targs):
        nm = f.name
        v = self.find(nm)
        if v is not None:
            if tk(v.t) not in ("fn", "dynfn"):
                self.no("%s is no function" % nm, n)
            return V(v.t[2], "%s(%s)" % (v.c, ", ".join(self.arg(a.e, t) for a, t in zip(n.args, v.t[1]))))
        s = self.static(f)
        if s is not None and s[0] == "type":
            return self.construct(s[1], n, want)
        if s is not None and s[0] == "gen":
            return self.construct_infer(s[1], n, want)
        fn = self.fns.get((self.cur.mod, nm))
        if fn is not None:
            return self.call(fn, n, want, targs)
        if nm in ("Some", "Ok", "Err", "print", "eprint", "panic", "todo", "unreachable", "min", "max", "swap", "fma", "size_of", "exit"):
            return self.builtin(nm, n, want, targs)
        vs = self.variant_of(nm, want)
        if vs is not None:
            return self.variant(vs, n.args, n, want)
        if nm in self.byname:
            return self.call(self.byname[nm][0], n, want, targs)
        self.no("unknown function %s" % nm, n)

    def arg(self, e, t):
        """An argument for a parameter of type t"""
        if tk(t) == "mut":
            e = e.place if e.k == "mut" else e
            p = self.place(e, True)
            if p.t != t[1]:
                if self.is_loose(e):
                    self.settle(e.name, t[1])
                self.no("%s where mut %s is wanted" % (say(p.t), say(t[1])), e)
            return p.c
        if tk(t) == "mrun":
            p = self.place(e.place if e.k == "mut" else e, True)
            return "run(%s)" % p.c if tk(p.t) == "tensor" else self.conv(p, t, e).c
        return self.conv(self.ex(e, t), t, e).c

    def order(self, fn, n):
        args, names, i = [None] * len(fn.params), [p.name for p in fn.params], 0
        for a in n.args:
            if a.name:
                if a.name not in names:
                    self.no("%s has no parameter %s" % (fn.name, a.name), n)
                args[names.index(a.name)] = a.e
            else:
                if i >= len(args):
                    self.no("too many arguments for %s" % fn.name, n)
                args[i] = a.e
                i += 1
        return args

    def call(self, fn, n, want, targs=None, recv=None, sub0=None, selft=None):
        gens, ig = {g.name for g in fn.gens}, getattr(fn, "impl", None)
        if ig is not None and sub0 is not None:
            gens |= {g.name for g in ig.gens if g.name not in sub0}
        sub = dict(sub0 or {})
        if targs:
            sub.update({g.name: t for g, t in zip(fn.gens, targs)})
        args = self.order(fn, n)
        if any(g not in sub for g in gens):
            late = []
            for p, a in zip(fn.params, args):
                if a is None:
                    continue
                e = a.place if a.k == "mut" else a
                if e.k == "closure" or e.k == "name" and self.find(e.name) is None and e.name in self.byname and e.name not in self.constname:
                    late.append((2, len(late), p, e))
                    continue
                t = (self.place(e) if a.k == "mut" else self.ex(e, None)).t
                if is_lit(t) or tk(t) == "none":
                    late.append((1, len(late), p, e))
                    continue
                self.match(p.ty, hard(t), sub, gens)
            for order, _, p, e in sorted(late, key=lambda x: x[:2]):
                if order == 1:
                    q = p.ty
                    while q.k in ("topt", "tmut"):
                        q = q.ty
                    if q.k == "tname" and q.path[-1] in gens and q.path[-1] not in sub:
                        t = self.ex(e, None).t
                        if is_lit(t):
                            sub[q.path[-1]] = want if is_num(want) and (want in FLOATS or t == "ilit") else hard(t)
                else:
                    ft, s2 = p.ty, dict(self.cur.sub, **sub)
                    if ft.k == "tfn" and (ft.ret is not None and not self.closed(ft.ret, sub, gens) or not all(self.closed(x, sub, gens) for x in ft.params)):
                        pt = ("fn", tuple(self.ty(x, s2) if self.closed(x, sub, gens) else None for x in ft.params), None)
                        self.match(ft, self.ex(e, pt).t, sub, gens)
            if want is not None and fn.ret is not None and any(g not in sub for g in gens):
                # a value where a result or an option is wanted is packed later
                inner = want[1] if tk(want) in ("res", "opt") and fn.ret.k == "tname" and fn.ret.path[-1] in gens else want
                self.match(fn.ret, inner, sub, gens)
        for g in gens:
            if g not in sub:
                self.no("the type %s of %s is not known" % (g, fn.name), n)
        if selft is None and ig is not None:
            selft = self.ty(ig.ty, sub)
        it = self.instance(fn, sub, selft)
        cs = [] if recv is None else [recv]
        for p, a, t in zip(fn.params, args, it.ptypes[1:] if fn.slf else it.ptypes):
            if a is None:
                if p.default is None:
                    self.no("argument %s of %s is missing" % (p.name, fn.name), n)
                d = N("const", None, name=p.name, mod=fn.mod, value=p.default, sub=dict(it.sub))
                cs.append(self.outside(d, lambda: self.arg(p.default, t)))
                continue
            cs.append(self.arg(a, t))
        return V(it.ret, "%s(%s)" % (it.name, ", ".join(cs)), tk(it.ret) == "mut", True)

    def closed(self, n, sub, gens):
        if n.k == "tname":
            return (n.path[-1] not in gens or n.path[-1] in sub) and all(self.closed(a, sub, gens) for a in n.args)
        return all(self.closed(x, sub, gens) for x in ([n.el] if n.k in ("trun", "tarr") else [n.ty] if n.k in ("topt", "tmut") else n.items if n.k == "ttup" else [n.ok] if n.k == "tres" else []))

    def construct_infer(self, nm, n, want):
        w = want
        while tk(w) in ("opt", "res"):
            w = w[1]
        low = {"List": "list", "Deque": "list", "Map": "map", "SortedMap": "smap", "Set": "set", "Pool": "pool"}
        if nm in low:
            if tk(w) == low[nm]:
                return self.construct(w, n, want)
            self.no("the types of %s()" % nm, n)
        if tk(w) == "nom" and w[1] == nm:
            return self.construct(w, n, want)
        d, sub = self.types[nm], {}
        gens = {g.name for g in d.gens}
        for f, a in self.pair(d, n):
            if a is not None:
                self.match(f.ty, self.ex(a, None).t, sub, gens)
        for g in d.gens:
            if g.name not in sub:
                self.no("the type %s of %s" % (g.name, nm), n)
        return self.construct(("nom", nm, tuple(sub[g.name] for g in d.gens)), n, want)

    def pair(self, d, n):
        names, i = [f.name for f in d.fields], 0
        args = [None] * len(names)
        for a in n.args:
            if a.spread:
                continue
            if a.name:
                if a.name not in names:
                    self.no("%s has no field %s" % (d.name, a.name), n)
                args[names.index(a.name)] = a.e
            else:
                if i >= len(args):
                    self.no("%s has %d fields" % (d.name, len(args)), n)
                args[i] = a.e
                i += 1
        return list(zip(d.fields, args))

    def construct(self, t, n, want):
        """T(x): a conversion of numbers, or a new structure"""
        if is_num(t):
            v = self.ex(n.args[0].e, None)
            if v.t == "charlit":
                v = V("int", str(v.lit), lit=v.lit)
            if is_lit(v.t) or v.lit is not None and v.t in INTS:
                x = int(v.lit) if t in INTS else v.lit
                return V(t, self.lit(t, x, n), lit=x)
            if v.t == t:
                return V(t, v.c)
            if v.t == "bool":
                return V(t, "(%s)(%s)" % (CNAME[t], v.c))
            if v.t == "char":
                v = V("u32", "(uint32_t)%s" % v.c)
            if tk(v.t) == "nom":
                nums = self.enum_numbers(v.t)
                if nums == list(range(len(nums))):
                    return V(t, "(%s)%s.tag" % (CNAME[t], v.c))
                return V(t, "(%s)((const int64_t[]){%s})[%s.tag]" % (CNAME[t], ", ".join("%dll" % x for x in nums), v.c))
            if not is_num(v.t):
                self.no("%s of %s" % (t, say(v.t)), n)
            if t in FLOATS or v.t in INTS and self.fits(v.t, t):
                return V(t, "(%s)(%s)" % (CNAME[t], v.c))
            return V(t, "TO(%s, %s, %d)" % (CNAME[t], v.c, n.line))
        if t == "char":
            return V("char", "char_from(%s, %d, __func__)" % (self.conv(self.ex(n.args[0].e, "int"), "int", n).c, n.line))
        if t in ("String", "str"):
            return V("String", "String{}") if not n.args else self.conv(self.ex(n.args[0].e, t), t, n)
        if t == "Error":
            v = self.conv(self.ex(n.args[0].e, "str"), "str", n)
            return V("Error", "Error{%s, %s}" % (v.c, self.ex(n.args[1].e, "ErrorKind").c if len(n.args) > 1 else "0"))
        k = tk(t)
        if k in ("list", "map", "smap", "set", "pool"):
            if k in ("map", "smap", "set"):
                self.hash_need(t[1])
            if n.args:
                self.no("%s with arguments" % say(t), n)
            return V(t, "%s{}" % self.cpp(t))
        if k != "nom" or self.types[t[1]].k != "struct":
            self.no("construction of %s" % say(t), n)
        d = self.types[t[1]]
        old = [a.e for a in n.args if a.spread]
        c, x, cs = self.cpp(t), self.fresh("s"), []
        for (f, a), (fname, ft, default) in zip(self.pair(d, n), self.fields(t)):
            if a is None and old:
                continue
            if a is None:
                if default is None:
                    self.no("field %s of %s is missing" % (fname, d.name), n)
                dd = N("const", None, name=fname, mod=d.mod, value=default, sub=dict(zip((g.name for g in d.gens), t[2]), Self=t))
                v = self.outside(dd, lambda: self.conv(self.ex(default, ft), ft, default))
                if self.owned(ft) and not v.fresh:
                    v = V(ft, "deep(%s)" % v.c)
            else:
                v = self.own(self.ex(a, ft), ft, a)
            cs.append((fname, v.c))
        if old:
            return V(t, "({ %s %s = %s; %s %s; })" % (c, x, self.own(self.ex(old[0], t), t, old[0]).c, " ".join("%s.%s = %s;" % (x, self.fname(f), v) for f, v in cs), x))
        return V(t, "%s{%s}" % (c, ", ".join(v for _, v in cs)))

    def static_gen(self, nm, name, n, want, targs):
        """Type.f(...) where the types of a generic type are not written"""
        w = want
        while tk(w) in ("opt", "res"):
            w = w[1]
        d = self.types.get(nm)
        if d is not None and d.k == "enum":
            for v in d.variants:
                if v.name == name:
                    return self.variant((d, v), n.args, n, want)
        for im, f in self.by_method.get(name, ()):
            if im.ty.k == "tname" and self.alias(im.ty).path[-1] == (self.alias(N("tname", None, path=[nm], args=[])).path[-1]) and not f.slf:
                return self.call(f, n, want, targs, sub0={}, selft=None)
        if nm == "Tensor" and name in ("zeros", "full", "from"):
            return self.tensor_static(w if tk(w) == "tensor" else None, name, n)
        if d is not None and d.k == "alias" and self.alias(N("tname", None, path=[nm], args=[N("tnum", None, v=0)] * len(d.gens))).path[-1] == "Tensor":
            return self.tensor_static(w if tk(w) == "tensor" else None, name, n)
        if w is not None:
            return self.static_call(w, name, n, want, targs)
        self.no("%s.%s: the types are not known" % (nm, name), n)

    def static_call(self, t, name, n, want, targs=None):
        a = [x.e for x in n.args]
        if is_num(t):
            r = self.num_static(t, name, a, n)
            if r is not None:
                return r
        if t == "str" and name in ("from_utf8", "from_utf8_lossy"):
            v, x = self.conv(self.ex(a[0], ("run", "u8")), ("run", "u8"), n), self.fresh("r")
            if name == "from_utf8":
                return V(("res", "str"), "({ auto %s = %s; utf8_valid(%s) ? Res<Str>{true, {%s.p, %s.n}} : Res<Str>{false, {}, {S_(\"no UTF-8\", 8), 7}}; })" % (x, v.c, x, x, x), False, False)
            return V("str", "({ auto %s = %s; Str{%s.p, %s.n}; })" % (x, v.c, x, x), False, False)
        k = tk(t)
        im = self.method_find(t, name)
        if im is None:
            if t == "String" and name in ("new", "with_capacity", "from"):
                return self.conv(self.ex(a[0], "String"), "String", n) if name == "from" else V("String", "String{}")
            if k in ("list", "map", "smap", "set", "pool") and name == "new":
                return V(t, "%s{}" % self.cpp(t))
            if k == "list" and name == "with_capacity":
                return V(t, "with_capacity<%s>(%s, %d)" % (self.cpp(t[1]), self.conv(self.ex(a[0], "int"), "int", n).c, n.line))
            if k == "list" and name == "from":
                return self.own(self.ex(a[0], t), t, a[0])
            if k == "set" and name == "from":
                self.hash_need(t[1])
                x, v = self.fresh("m"), self.conv(self.ex(a[0], ("run", t[1])), ("run", t[1]), n)
                return V(t, "({ %s %s{}; for (auto &x_ : %s) map_put<%s, bool>(%s, x_, true, true); %s; })" % (self.cpp(t), x, v.c, self.cpp(t[1]), x, x))
            if k == "tensor" and name in ("zeros", "full", "from"):
                return self.tensor_static(t, name, n)
            if k == "simd" and name == "load":
                r = ("run", t[1])
                return V(t, "simd_load<%s>(%s, %s, %d)" % (self.cpp(t), self.conv(self.ex(a[0], r), r, n).c, self.conv(self.ex(a[1], "int"), "int", n).c, n.line))
            if k == "nom" and self.types[t[1]].k == "enum":
                d = self.types[t[1]]
                for v in d.variants:
                    if v.name == name:
                        return self.variant((d, v), n.args, n, t)
                if name in ("from_int", "from"):
                    v, o = self.conv(self.ex(a[0], "int"), "int", n), ("opt", t)
                    return V(o, "({ int64_t v_ = %s; %s r_{}; %s r_; })" % (v.c, self.cpp(o), " ".join("if (v_ == %dll) r_ = {true, %s{%d}};" % (x, self.cpp(t), i) for i, x in enumerate(self.enum_numbers(t)))))
            self.no("%s has no function %s" % (say(t), name), n)
        f, sub, st = im
        if not f.slf:
            return self.call(f, n, want, targs, sub0=sub, selft=st)
        e, rest = n.args[0].e, N("call", N("x", n), f=n.f, args=n.args[1:])
        return self.call(f, rest, want, targs, recv=self.place(e, True).c if f.slf == "mut" else self.conv(self.ex(e, t), t, n).c, sub0=sub, selft=st)

    def num_static(self, t, name, a, n):
        c, size = CNAME[t], INTS.get(t) or FLOATS.get(t)
        if name in ("from_bits", "bits"):
            v = self.ex(a[0], None)
            if is_lit(v.t):
                v = self.conv(v, {("ilit", 64): "int", ("ilit", 32): "u32", ("flit", 64): "f64", ("flit", 32): "f32"}[(v.t, size)], n)
            if v.t == "int" and size == 32:
                v = self.conv(v, "u32", n)
            return V(t, "from_bits<%s>(%s)" % (c, v.c))
        if name in ("wrapping", "wrap", "saturating", "sat"):
            v = self.ex(a[0], None)
            v = self.conv(v, hard(v.t), n)
            return V(t, "(%s)(%s)" % (c, v.c) if name[0] == "w" else "saturating<%s>(%s)" % (c, v.c))
        if name == "parse":
            s = self.conv(self.ex(a[0], "str"), "str", n)
            if t in FLOATS:
                r = V(("res", "f64"), "parse_float(%s)" % s.c)
                return r if t == "f64" else self.conv(r, ("res", t), n)
            r = V(("res", "int"), "parse_int(%s)" % s.c)
            if t == "int":
                return r
            lo, hi, x = (-(1 << size - 1) if signed(t) else 0), (1 << min(size, 63) - signed(t)) - 1, self.fresh("o")
            return V(("res", t), "({ auto %s = %s; if (%s.ok && (%s.v < %dll || %s.v > %dll)) { %s.ok = false; %s.e = Error{S_(\"too large\", 9), 7}; } %s; })" % (x, r.c, x, x, lo, x, hi, x, x, self.conv(V(("res", "int"), x), ("res", t), n).c))
        if name in ("from_le_bytes", "from_be_bytes"):
            r = "le_bytes<%s>(%s, %d)" % (c, self.conv(self.ex(a[0], ("run", "u8")), ("run", "u8"), n).c, n.line)
            return V(t, r if name == "from_le_bytes" else "bswap_(%s)" % r)
        if name in ("carrying_add", "borrowing_sub"):
            x, y, z = (self.conv(self.ex(e, "u64"), "u64", n).c for e in a)
            r, sign = ("tup", ("u64", "u64")), "+" if name[0] == "c" else "-"
            return V(r, "({ unsigned __int128 w_ = (unsigned __int128)(%s) %s (%s) %s (%s); %s{(uint64_t)w_, (uint64_t)(w_ >> 64) & 1}; })" % (x, sign, y, sign, z, self.cpp(r)))
        if name == "widening_mul":
            x, y = (self.conv(self.ex(e, "u64"), "u64", n).c for e in a)
            r = ("tup", ("u64", "u64"))
            return V(r, "({ unsigned __int128 w_ = (unsigned __int128)(%s) * (%s); %s{(uint64_t)w_, (uint64_t)(w_ >> 64)}; })" % (x, y, self.cpp(r)))
        return None

    def tensor_static(self, t, name, n):
        a = {x.name or i: x.e for i, x in enumerate(n.args)}
        want = ("arr", "int", t[2]) if t else None
        if name in ("zeros", "full"):
            sh = self.ex(a.get(0, a.get("shape")), want)
            if tk(sh.t) != "arr":
                sh = self.conv(sh, want, n) if t else self.no("the rank of the tensor", n)
            R = sh.t[2]
            if name == "zeros":
                el = t[1] if t else "f32"
                return V(("tensor", el, R), "tensor_full<%s, %d>(%s, %s{}, %d)" % (self.cpp(el), R, sh.c, self.cpp(el), n.line))
            v = self.ex(a.get(1, a.get("value", a.get("v"))), t[1] if t else None)
            el = t[1] if t else hard(v.t)
            return V(("tensor", el, R), "tensor_full<%s, %d>(%s, %s, %d)" % (self.cpp(el), R, sh.c, self.conv(v, el, n).c, n.line))
        shape = a.get(1, a.get("shape"))
        if shape is not None:
            xs = self.ex(a[0], ("list", t[1]) if t else None)
            el = t[1] if t else hard(xs.t[1])
            r, sh, x = self.conv(xs, ("run", el), n), self.ex(shape, want), self.fresh("t")
            return V(("tensor", el, sh.t[2]), "({ auto %s_r = %s; auto %s = tensor_make<%s, %d>(%s, %d); copy_run(run(%s), %s_r, %d); %s; })" % (x, r.c, x, self.cpp(el), sh.t[2], sh.c, n.line, x, x, n.line, x))
        e = a[0]
        dims, lev, flat = [], e, [e]
        while lev.k == "list":
            dims.append(len(lev.items))
            lev = lev.items[0]
            flat = [y for z in flat for y in z.items]
        if not dims:
            self.no("Tensor.from needs a list or a shape", n)
        el = t[1] if t else hard(self.element(N("list", N("x", n), items=flat)))
        x = self.fresh("t")
        return V(("tensor", el, len(dims)), "({ auto %s = tensor_make<%s, %d>({{%s}}, %d); %s %s; })" % (x, self.cpp(el), len(dims), ", ".join(map(str, dims)), n.line, " ".join("%s.p[%d] = %s;" % (x, i, self.conv(self.ex(y, el), el, n).c) for i, y in enumerate(flat)), x))

    def builtin(self, nm, n, want, targs):
        a = [x.e for x in n.args]
        if nm == "Some":
            w = want[1] if tk(want) == "opt" else None
            v = self.ex(a[0], w)
            w = w or hard(v.t)
            v = self.own(v, w, a[0])
            return V(("opt", w), "%s{true, %s}" % (self.cpp(("opt", w)), v.c), False, v.fresh)
        if nm == "Ok":
            if tk(want) == "res" and want[1] is not None:
                if not a or a[0].k == "unit":
                    return V(want, "%s{true}" % self.cpp(want))
                return V(want, "%s{true, %s}" % (self.cpp(want), self.own(self.ex(a[0], want[1]), want[1], a[0]).c))
            v = self.ex(a[0], None) if a else V("unit", "")
            v = self.conv(v, hard(v.t), n)
            return V(("ok", v.t), v.c)
        if nm == "Err":
            v = self.conv(self.ex(a[0], None), "Error", n)
            return V(want, "%s{false, {}, %s}" % (self.cpp(want), v.c)) if tk(want) == "res" and want[1] is not None else V(("err",), v.c)
        if nm in ("print", "eprint"):
            end = next((self.conv(self.ex(x.e, "str"), "str", n).c for x in n.args if x.name == "end"), 'S_("\\n", 1)')
            v = self.shown(self.ex(a[0], None), n) if n.args and n.args[0].name != "end" else V("str", 'S_("", 0)')
            return V("unit", "({ String w_{}; show(w_, %s, false, Fmt{}); put(w_, %s); out_text(str(w_), %s); })" % (v.c, end, "stdout" if nm == "print" else "stderr"))
        if nm in ("panic", "todo", "unreachable"):
            s = self.conv(self.ex(a[0], "str"), "str", n).c if a else 'S_("%s", %d)' % (nm, len(nm))
            return V("never", "({ Str m_ = %s; trap(8, %d, __func__, \"%%.*s\", (int)m_.n, m_.p); })" % (s, n.line))
        if nm == "exit":
            return V("never", "({ fflush(stdout); ::_Exit((int)%s); })" % self.conv(self.ex(a[0], "int"), "int", n).c)
        if nm == "fma":
            vs = [self.ex(e, want if want in FLOATS else None) for e in a]
            t = "f64" if any(v.t == "f64" for v in vs) or not any(v.t == "f32" for v in vs) else "f32"
            return V(t, "std::fma(%s)" % ", ".join(self.conv(v, t, n).c for v in vs))
        if nm in ("min", "max"):
            w = want if is_num(want) else None
            x, y = self.ex(a[0], w), self.ex(a[1], w)
            self.loosen((a[0], x), (a[1], y))
            if is_lit(x.t) and is_lit(y.t):
                r = (min if nm == "min" else max)(x.lit, y.lit)
                return V("ilit" if isinstance(r, int) else "flit", str(r), lit=r)
            t = self.common(x, y, n)
            if t is None:
                self.no("%s of %s and %s" % (nm, say(x.t), say(y.t)), n)
            return V(t, "%s_<%s>(%s, %s)" % (nm, self.cpp(t), self.conv(x, t, n).c, self.conv(y, t, n).c))
        if nm == "swap":
            return V("unit", "std::swap(%s, %s)" % (self.place(a[0], True).c, self.place(a[1], True).c))
        if nm == "size_of":
            return V("int", "(int64_t)sizeof(%s)" % self.cpp(targs[0]))
        self.no("unknown function %s" % nm, n)

    # ---- methods of the types of the language
    def is_place(self, e):
        while e.k in ("field", "index", "tupat", "mut", "paren"):
            if e.k == "field" and self.static(e.e) is not None or e.k == "index" and e.e.k == "name" and self.find(e.e.name) is None:
                return False
            e = e.place if e.k == "mut" else e.e
        return e.k == "name" and self.find(e.name) is not None

    def method(self, f, n, want, targs):
        name = f.name
        w = want if name in ("abs", "sqrt", "min", "max", "floor", "ceil", "trunc", "round", "round_ties_even", "clamp", "pow") and is_num(want) else None
        o = self.place(f.e, name in MUTATORS or name in self.mutfns) if self.is_place(f.e) else self.ex(f.e, w)
        a = [x.e for x in n.args]
        if o.t == "charlit":
            o = V("char", o.c)
        if is_lit(o.t):
            t = want if want in FLOATS else "f64" if o.t == "flit" or name in ("sqrt", "sin", "cos", "exp", "ln") else "int"
            o = self.conv(o, t, n)
        if self.is_loose(f.e) and tk(o.t) == "list" and name in ("push", "insert", "extend", "contains", "resize", "push_back", "push_front", "fill"):
            t = self.ex(a[1] if name in ("insert", "resize") else a[0], None).t
            t = t[1] if name == "extend" and isinstance(t, tuple) else "u8" if name == "extend" else t
            old = o.t[1]
            if old is None or not is_lit(t) and t != old and (not is_num(t) or t in FLOATS or t == "u64") or t == "flit" and old == "int":
                self.settle(f.e.name, ("list", hard(t)))
        im = self.method_find(o.t, name)
        if im is None and tk(o.t) in ("list", "arr") and name not in MUTATORS:
            im = self.method_find(("run", o.t[1]), name)
        if im is not None and im[0].slf:
            fn, sub, st = im
            return self.call(fn, n, want, targs, recv=o.c if st == o.t else self.conv(o, st, n).c, sub0=sub, selft=st)
        t, k = o.t, tk(o.t)
        if t == ("list", None):
            if name in ("len", "is_empty"):
                return V("int", "(int64_t)0", lit=0) if name == "len" else V("bool", "true")
            if name in ("clear", "reserve"):
                return V("unit", "")
            self.no("the type of the elements", n)
        if k == "simd" and name == "store":
            r = ("mrun", t[1])
            x = self.place(a[0].place if a[0].k == "mut" else a[0], True)
            return V("unit", "simd_store(%s, %s, %s, %d)" % (o.c, self.conv(x, r, n).c, self.conv(self.ex(a[1], "int"), "int", n).c, n.line))
        if k == "simd" and name == "table_lookup":
            return V(t, "simd_lookup(%s, %s)" % (o.c, self.ex(a[0], t).c))
        if name == "to_string":
            return V("String", "({ String w_{}; show(w_, %s, false, Fmt{}); w_; })" % self.shown(o, n).c)
        if name in ("copy", "clone", "to_list", "to_owned"):
            return V(("list", t[1]), "list_of(%s)" % self.conv(o, ("run", t[1]), n).c) if k in ("run", "mrun", "arr") and name != "copy" or k in ("run", "mrun") else V(t, "deep(%s)" % o.c)
        if name == "cmp":
            b = self.conv(self.ex(a[0], t), t, n)
            self.less_need(t)
            od = ("nom", "Ordering", ())
            return V(od, "({ auto a_ = %s; auto b_ = %s; %s{total_less(a_, b_) ? 0 : total_less(b_, a_) ? 2 : 1}; })" % (o.c, b.c, self.cpp(od)))
        if t in FLOATS:
            return self.float_method(o, name, a, n)
        if t in INTS:
            return self.int_method(o, name, a, n)
        if t == "char":
            return self.char_method(o, name, a, n)
        if t in ("str", "String"):
            return self.text_method(o, name, a, n, want)
        if k in ("run", "mrun", "list", "arr"):
            return self.run_method(o, name, a, n, want)
        if k == "opt":
            return self.opt_method(o, name, a, n, want)
        if k == "res":
            return self.res_method(o, name, a, n, want)
        if k == "tensor":
            return self.tensor_method(o, name, a, n, want)
        if k == "pool":
            return self.pool_method(o, name, a, n, want)
        if k in ("map", "smap", "set"):
            return self.map_method(o, name, a, n, want)
        if tk(t) == "handle" and name == "index":
            return V("int", "(int64_t)%s.index" % o.c)
        if t == "range" and name == "contains":
            return V("bool", "({ auto r_ = %s; int64_t x_ = %s; r_.a <= x_ && x_ < r_.b; })" % (o.c, self.conv(self.ex(a[0], "int"), "int", n).c))
        if t == "range" and name in ("len", "is_empty"):
            return V("int", "%s.size()" % o.c) if name == "len" else V("bool", "(%s.size() == 0)" % o.c)
        if t == "range" and name == "at":
            return V("int", "({ auto r_ = %s; r_.a + IDX(%s, r_.size(), %d); })" % (o.c, self.conv(self.ex(a[0], "int"), "int", n).c, n.line))
        if k == "chain" or t == "range":
            return self.chain_method(self.chain(o, n), name, a, n, want)
        if k == "nom":
            for fn, ft, _ in self.fields(t):
                if fn == name and tk(ft) in ("fn", "dynfn"):
                    return V(ft[2], "%s.%s(%s)" % (o.c, self.fname(fn), ", ".join(self.arg(x, y) for x, y in zip(a, ft[1]))))
        if t == "Error" and name == "context":
            return V("Error", "({ Error e_ = %s; String w_{}; put(w_, %s); put(w_, S_(\": \", 2)); put(w_, e_.text); e_.text = str(w_); e_; })" % (o.c, self.conv(self.ex(a[0], "str"), "str", n).c))
        self.no("%s has no method %s" % (say(t), name), n)

    def pool_method(self, o, name, a, n, want):
        t = o.t
        h = ("handle", t[1])
        if name in ("insert", "add"):
            return V(h, "pool_insert<%s>(%s, %s)" % (self.cpp(t[1]), o.c, self.own(self.ex(a[0], t[1]), t[1], a[0]).c))
        if name == "get":
            return V(("opt", t[1]), "pool_get(%s, %s)" % (o.c, self.conv(self.ex(a[0], h), h, n).c), False, False, root=o.root)
        if name == "contains":
            return V("bool", "pool_has(%s, %s)" % (o.c, self.conv(self.ex(a[0], h), h, n).c))
        if name == "remove":
            return V(("opt", t[1]), "pool_remove(%s, %s)" % (o.c, self.conv(self.ex(a[0], h), h, n).c))
        if name == "len":
            return V("int", "%s.used" % o.c)
        if name == "is_empty":
            return V("bool", "(%s.used == 0)" % o.c)
        return self.chain_method(self.chain(o, n), name, a, n, want)

    def float_method(self, o, name, a, n):
        t, c = o.t, o.c
        ct = CNAME[t]
        if name in ("to_le_bytes", "to_be_bytes"):
            u = {"f16": "u16", "f32": "u32", "f64": "u64"}[t]
            return self.int_method(V(u, "std::bit_cast<%s>(%s)" % (CNAME[u], c)), name, a, n)
        if name in ("abs", "sqrt", "floor", "ceil", "trunc", "round"):
            return V(t, "std::%s(%s)" % ("fabs" if name == "abs" else name, c))
        if name == "round_ties_even":
            return V(t, "__builtin_roundeven%s(%s)" % ("f" if t == "f32" else "", c))
        lib = {"ln": "log", "ln_1p": "log1p", "exp_m1": "expm1", "gamma": "tgamma"}
        if name in ("sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "exp", "exp2", "log2", "log10", "cbrt", "erf") or name in lib:
            return V(t, "(%s)std::%s((double)(%s))" % (ct, lib.get(name, name), c))
        if name == "rsqrt":
            return V(t, "((%s)1 / std::sqrt(%s))" % (ct, c))
        if name == "sin_cos":
            r = ("tup", (t, t))
            return V(r, "({ double x_ = %s; %s{(%s)std::sin(x_), (%s)std::cos(x_)}; })" % (c, self.cpp(r), ct, ct))
        if name == "pow":
            return V(t, "(%s)std::pow((double)(%s), (double)(%s))" % (ct, c, self.conv(self.ex(a[0], None), t, n).c))
        if name in ("atan2", "hypot", "copysign", "min", "max", "rem", "lerp", "clamp"):
            vs = [self.conv(self.ex(x, t), t, n).c for x in a]
            if name in ("min", "max"):
                return V(t, "%s_<%s>(%s, %s)" % (name, ct, c, vs[0]))
            if name == "clamp":
                return V(t, "min_<%s>(max_<%s>(%s, %s), %s)" % (ct, ct, c, vs[0], vs[1]))
            if name == "lerp":
                x, y = self.fresh("x"), self.fresh("y")
                return V(t, "({ %s %s = %s, %s = %s; std::fma(%s - %s, %s, %s); })" % (ct, x, c, y, vs[0], y, x, vs[1], x))
            if name == "copysign":
                return V(t, "std::copysign(%s, %s)" % (c, vs[0]))
            return V(t, "(%s)std::%s((double)(%s), (double)(%s))" % (ct, "fmod" if name == "rem" else name, c, vs[0]))
        if name in ("is_nan", "is_finite", "is_infinite"):
            return V("bool", "std::%s(%s)" % ({"is_nan": "isnan", "is_finite": "isfinite", "is_infinite": "isinf"}[name], c))
        x = {"sign": "x_ > 0 ? (%s)1 : x_ < 0 ? (%s)-1 : x_" % (ct, ct), "signum": "x_ != x_ ? x_ : std::copysign((%s)1, x_)" % ct, "fract": "x_ - std::trunc(x_)"}.get(name)
        if x:
            return V(t, "({ %s x_ = %s; %s; })" % (ct, c, x))
        if name in ("to_radians", "to_degrees"):
            return V(t, "(%s)((double)(%s) * %s)" % (ct, c, "0.017453292519943295" if name == "to_radians" else "57.29577951308232"))
        self.no("%s has no method %s" % (t, name), n)

    def int_method(self, o, name, a, n):
        t, c = o.t, o.c
        if name in ("to_be_bytes", "to_le_bytes"):
            size = {"8": 1, "6": 2, "2": 4, "4": 8, "t": 8}[o.t[-1]]
            r, at = ("arr", "u8", size), range(size) if name[3] == "l" else range(size - 1, -1, -1)
            return V(r, "({ uint64_t v_ = (uint64_t)%s; %s{{%s}}; })" % (o.c, self.cpp(r), ", ".join("(uint8_t)(v_ >> %d)" % (8 * i) for i in at)))
        ct = CNAME[t]
        if name == "abs":
            return V(t, "abs_<%s>(%s, %d)" % (ct, c, n.line))
        if name in ("min", "max", "clamp"):
            vs = [self.ex(x, t) for x in a]
            u = t
            for v in vs:
                u = self.common(V(u, ""), v, n) or self.no("%s of %s and %s" % (name, t, say(v.t)), n)
            vs, c, ct = [self.conv(v, u, n).c for v in vs], self.conv(o, u, n).c, CNAME[u]
            return V(u, "min_<%s>(max_<%s>(%s, %s), %s)" % (ct, ct, c, vs[0], vs[1]) if name == "clamp" else "%s_<%s>(%s, %s)" % (name, ct, c, vs[0]))
        if name == "sign":
            return V(t, "({ auto x_ = %s; (%s)((x_ > 0) - (x_ < 0)); })" % (c, ct))
        one = {"leading_zeros": "clz(%s)", "trailing_zeros": "ctz(%s)", "count_ones": "popcount(%s)", "ilog2": "(%d - clz(%%s))" % (INTS[t] - 1)}
        if name in one:
            return V("int", one[name] % c)
        if name in ("rotate_left", "rotate_right"):
            return V(t, "rotl<%s>(%s, %s(%s))" % (ct, c, "" if name == "rotate_left" else "-", self.conv(self.ex(a[0], "int"), "int", n).c))
        if name in ("div_floor", "div_ceil", "rem_euclid", "mod_floor"):
            return V("int", "%s(%s, %s, %d)" % (name, self.conv(o, "int", n).c, self.conv(self.ex(a[0], "int"), "int", n).c, n.line))
        if name == "pow":
            return V(t, "ipow<%s>(%s, %s, %d)" % (ct, c, self.conv(self.ex(a[0], "int"), "int", n).c, n.line))
        if name == "abs_diff":
            return V(t, "({ auto x_ = %s; auto y_ = %s; (%s)(x_ > y_ ? x_ - y_ : y_ - x_); })" % (c, self.conv(self.ex(a[0], t), t, n).c, ct))
        if name == "gcd":
            return V(t, "gcd_<%s>(%s, %s)" % (ct, c, self.conv(self.ex(a[0], t), t, n).c))
        if name == "is_power_of_two":
            return V("bool", "(popcount(%s) == 1)" % c)
        if name == "next_power_of_two":
            return V(t, "({ auto x_ = %s; %s p_ = 1; while (p_ < x_) p_ *= 2; p_; })" % (c, ct))
        if name == "to_le_bytes":
            return V(("arr", "u8", INTS[t] // 8), "to_le<%s>(%s)" % (ct, c))
        if name == "swap_bytes":
            return V(t, "bswap_(%s)" % c)
        if t == "u8":
            r = self.char_method(V("char", "(char32_t)%s" % c), name, a, n)
            return V("u8", "(uint8_t)(%s)" % r.c) if r.t == "char" else r
        self.no("%s has no method %s" % (t, name), n)

    def char_method(self, o, name, a, n):
        c = o.c
        alpha = "(x_ >= 'a' && x_ <= 'z') || (x_ >= 'A' && x_ <= 'Z') || (x_ >= 0xc0 && x_ < 0x530 && x_ != 0xd7 && x_ != 0xf7)"
        tests = {"is_digit": "x_ >= '0' && x_ <= '9'", "is_whitespace": "x_ == ' ' || (x_ >= 9 && x_ <= 13) || x_ == 0xa0 || x_ == 0x2003",
                 "is_alphabetic": alpha, "is_alphanumeric": "(x_ >= '0' && x_ <= '9') || " + alpha, "is_uppercase": "x_ >= 'A' && x_ <= 'Z'", "is_lowercase": "x_ >= 'a' && x_ <= 'z'",
                 "is_punctuation": "(x_ > 32 && x_ < 48) || (x_ > 57 && x_ < 65) || (x_ > 90 && x_ < 97) || (x_ > 122 && x_ < 127)"}
        if name in tests:
            return V("bool", "({ uint32_t x_ = (uint32_t)%s; %s; })" % (c, tests[name]))
        if name in ("to_uppercase", "to_lowercase"):
            lo, hi, d = ("a", "z", "-") if name == "to_uppercase" else ("A", "Z", "+")
            return V("char", "({ char32_t x_ = %s; x_ >= '%s' && x_ <= '%s' ? x_ %s 32 : x_; })" % (c, lo, hi, d))
        if name == "to_digit":
            return V(("opt", "int"), "to_digit(%s, %s)" % (c, self.conv(self.ex(a[0], "int"), "int", n).c if a else "10"))
        if name == "len_utf8":
            return V("int", "({ uint32_t x_ = (uint32_t)%s; (int64_t)(x_ < 0x80 ? 1 : x_ < 0x800 ? 2 : x_ < 0x10000 ? 3 : 4); })" % c)
        self.no("char has no method %s" % name, n)

    def text_method(self, o, name, a, n, want):
        num = lambda i: self.conv(self.ex(a[i], "int"), "int", n).c  # noqa: E731
        text = lambda i: self.conv(self.ex(a[i], None), "str", n).c  # noqa: E731
        c = o.c
        if o.t == "String":
            if name == "push":
                v = self.ex(a[0], "char")
                return V("unit", "put(%s, %s)" % (c, self.conv(v, "str", n).c) if v.t in ("str", "String") else "put_char(%s, %s)" % (c, self.conv(v, "char", n).c))
            if name in ("write", "writeln", "extend"):
                return V("unit", "({ put(%s, %s); %s })" % (c, text(0) if a else 'S_("", 0)', "put_char(%s, 10);" % c if name == "writeln" else ""))
            if name == "write_spaces":
                return V("unit", "({ for (int64_t i_ = %s; i_ > 0; i_--) put_char(%s, ' '); })" % (num(0), c))
            if name == "clear":
                return V("unit", "(void)(%s.n = 0)" % c)
            if name in ("truncate", "reserve"):
                return V("unit", "%s(%s, %s)" % (name, c, num(0)))
            if name == "pop":
                return V(("opt", "char"), "({ auto &w_ = %s; Opt<char32_t> r_{}; if (w_.n) { int64_t i_ = w_.n - 1; while ((w_.p[i_] & 0xc0) == 0x80) i_--; r_ = {true, utf8_at(str(w_), i_)}; w_.n = i_; } r_; })" % c)
        s = self.conv(o, "str", n).c
        view = dict(place=False, fresh=False, root=o.root)
        x, y, i = self.fresh("s"), self.fresh("t"), self.fresh("i")
        if name == "len":
            return V("int", "%s.n" % c)
        if name == "is_empty":
            return V("bool", "(%s.n == 0)" % c)
        if name == "byte_at":
            return V("u8", "({ Str %s = %s; %s.p[%s]; })" % (x, s, x, self.position(a[0], x + ".n", n)))
        if name == "bytes":
            return V(("run", "u8"), "run(%s)" % s, **view)
        if name == "chars":
            return V(("chain", "char"), "iter(chars(%s))" % s)
        if name in ("trim", "trim_start", "trim_end"):
            return V("str", {"trim": "trim_end(trim_start(%s))", "trim_start": "trim_start(%s)", "trim_end": "trim_end(%s)"}[name] % s, **view)
        if name in ("contains", "starts_with", "ends_with"):
            return V("bool", {"contains": "str_find(%s, %s).some", "starts_with": "starts_with(%s, %s)", "ends_with": "ends_with(%s, %s)"}[name] % (s, text(0)))
        if name in ("find", "rfind"):
            return V(("opt", "int"), "str_%s(%s, %s)" % (name, s, text(0)))
        if name in ("strip_prefix", "strip_suffix"):
            pre = name == "strip_prefix"
            return V(("opt", "str"), "({ Str %s = %s, %s = %s; %s(%s, %s) ? Opt<Str>{true, {%s.p%s, %s.n - %s.n}} : Opt<Str>{}; })" % (x, s, y, text(0), "starts_with" if pre else "ends_with", x, y, x, " + %s.n" % y if pre else "", x, y), **view)
        if name in ("split_once", "rsplit_once"):
            r = ("opt", ("tup", ("str", "str")))
            return V(r, "({ Str %s = %s, %s = %s; auto %s = %s(%s, %s); %s.some ? %s{true, std::tuple<Str, Str>{Str{%s.p, %s.v}, Str{%s.p + %s.v + %s.n, %s.n - %s.v - %s.n}}} : %s{}; })" % (
                x, s, y, text(0), i, "str_find" if name == "split_once" else "str_rfind", x, y, i, self.cpp(r), x, i, x, i, y, x, i, y, self.cpp(r)), **view)
        if name == "split":
            return V(("chain", "str"), "iter(split(%s, %s))" % (s, text(0)), **view)
        if name in ("split_whitespace", "lines"):
            return V(("chain", "str"), "iter(%s(%s))" % (name, s), **view)
        if name == "replace":
            return V("String", "replace(%s, %s, %s)" % (s, text(0), text(1)))
        if name == "repeat":
            return V("String", "({ Str s_ = %s; String w_{}; for (int64_t i_ = %s; i_ > 0; i_--) put(w_, s_); w_; })" % (s, num(0)))
        if name in ("to_lowercase", "to_uppercase"):
            return V("String", "%s(%s)" % ("lower_ascii" if name == "to_lowercase" else "upper_ascii", s))
        if name == "slice":
            return V("str", "slice(%s, %s, %s)" % (s, num(0), num(1) if len(a) > 1 else "INT64_MAX"), **view)
        return self.run_method(V(("run", "u8"), "run(%s)" % s, **view), name, a, n, want)

    def closure_for(self, e, params, ret=None):
        return self.ex(e, ("fn", tuple(params), ret))

    def run_method(self, o, name, a, n, want):
        t, c = o.t, o.c
        el, k = t[1], tk(t)
        E, ln = self.cpp(el), str(t[2]) if k == "arr" else c + ".n"
        num = lambda i: self.conv(self.ex(a[i], "int"), "int", n).c  # noqa: E731
        r = lambda mut=False: self.conv(o, ("mrun" if mut else "run", el), n).c  # noqa: E731
        other = lambda i: self.conv(self.ex(a[i], ("run", el)), ("run", el), n).c  # noqa: E731
        item = lambda i: self.conv(self.ex(a[i], el), el, n).c  # noqa: E731
        view = dict(place=False, fresh=False, root=o.root)
        if name == "len":
            return V("int", "((int64_t)%s)" % ln)
        if name == "is_empty":
            return V("bool", "(%s == 0)" % ln)
        x, i, O = self.fresh("r"), self.fresh("i"), "Opt<%s>" % E
        if name in ("first", "last"):
            return V(("opt", el), "({ auto %s = %s; %s.n ? %s{true, %s.p[%s]} : %s{}; })" % (x, r(), x, O, x, "0" if name == "first" else x + ".n - 1", O), **view)
        if name == "get":
            return V(("opt", el), "({ auto %s = %s; int64_t %s = %s; (uint64_t)%s < (uint64_t)%s.n ? %s{true, %s.p[%s]} : %s{}; })" % (x, r(), i, num(0), i, x, O, x, i, O), **view)
        if k == "list":
            if name in ("push", "push_back"):
                return V("unit", "push<%s>(%s, %s)" % (E, c, self.own(self.ex(a[0], el), el, a[0]).c))
            if name in ("pop", "pop_back"):
                return V(("opt", el), "pop(%s)" % c)
            if name == "pop_front":
                return V(("opt", el), "({ auto &l_ = %s; l_.n ? %s{true, remove(l_, 0, %d)} : %s{}; })" % (c, O, n.line, O))
            if name == "push_front":
                return V("unit", "insert<%s>(%s, 0, %s, %d)" % (E, c, self.own(self.ex(a[0], el), el, a[0]).c, n.line))
            if name == "insert":
                return V("unit", "insert<%s>(%s, %s, %s, %d)" % (E, c, num(0), self.own(self.ex(a[1], el), el, a[1]).c, n.line))
            if name in ("remove", "swap_remove"):
                return V(el, "%s(%s, %s, %d)" % (name, c, num(0), n.line))
            if name == "extend":
                return V("unit", "extend(%s, %s)" % (c, other(0)))
            if name == "clear":
                return V("unit", "(void)(%s.n = 0)" % c)
            if name in ("truncate", "reserve"):
                return V("unit", "%s(%s, %s)" % (name, c, num(0)))
            if name == "resize":
                return V("unit", "resize<%s>(%s, %s, %s, %d)" % (E, c, num(0), item(1), n.line))
            if name == "retain":
                return V("unit", "retain(%s, %s)" % (c, self.closure_for(a[0], [el], "bool").c))
        if name == "swap":
            return V("unit", "({ auto %s = %s; std::swap(%s.p[IDX(%s, %s.n, %d)], %s.p[IDX(%s, %s.n, %d)]); })" % (x, r(True), x, num(0), x, n.line, x, num(1), x, n.line))
        if name == "fill":
            return V("unit", "fill_run<%s>(%s, %s)" % (E, r(True), item(0)))
        if name == "copy_from":
            return V("unit", "copy_run(%s, %s, %d)" % (r(True), other(0), n.line))
        if name == "reverse":
            return V("unit", "({ auto r_ = %s; std::reverse(r_.p, r_.p + r_.n); })" % r(True))
        if name in ("rotate_left", "rotate_right"):
            return V("unit", "({ auto r_ = %s; int64_t k_ = %s; std::rotate(r_.p, r_.p + %s, r_.p + r_.n); })" % (r(True), num(0), "k_" if name == "rotate_left" else "(r_.n - k_)"))
        if name in ("sort", "sort_by", "sort_by_key", "sorted", "sorted_by", "sorted_by_key"):
            self.less_need(el)
            g = self.closure_for(a[0], [el] if name.endswith("_key") else [el, el]) if a else None
            if name.endswith("_key"):
                self.less_need(g.t[2])
            body = "total_less(a_, b_)" if g is None else "total_less(f_(a_), f_(b_))" if name.endswith("_key") else "order_less(f_(a_, b_))"
            less = "[%s](const %s &a_, const %s &b_) { return %s; }" % ("" if g is None else "f_ = %s" % g.c, E, E, body)
            if name.startswith("sorted"):
                return V(("list", el), "({ auto l_ = list_of(%s); sort_(run(l_), %s); l_; })" % (r(), less))
            return V("unit", "sort_(%s, %s)" % (r(True), less))
        if name == "contains":
            return V("bool", "any_(iter(%s), [&](const %s &x_) { return x_ == %s; })" % (r(), E, item(0)))
        if name in ("starts_with", "ends_with"):
            return V("bool", "({ auto a_ = %s; auto b_ = %s; a_.n >= b_.n && Run<%s>{a_.p + %s, b_.n} == b_; })" % (r(), other(0), E, "0" if name == "starts_with" else "a_.n - b_.n"))
        if name in ("lower_bound", "upper_bound"):
            self.less_need(el)
            return V("int", "%s_<%s>(%s, %s)" % (name, E, r(), item(0)))
        if name == "partition_point":
            return V("int", "partition_point_(%s, %s)" % (r(), self.closure_for(a[0], [el], "bool").c))
        if name == "binary_search":
            self.less_need(el)
            return V(("opt", "int"), "({ auto r_ = %s; %s v_ = %s; int64_t i_ = lower_bound_<%s>(r_, v_); i_ < r_.n && r_.p[i_] == v_ ? Opt<int64_t>{true, i_} : Opt<int64_t>{}; })" % (r(), E, item(0), E))
        if name == "is_sorted":
            self.less_need(el)
            return V("bool", "({ auto r_ = %s; bool ok_ = true; for (int64_t i_ = 1; i_ < r_.n; i_++) if (total_less(r_.p[i_], r_.p[i_ - 1])) ok_ = false; ok_; })" % r())
        if name == "split_at":
            m = "mrun" if k == "mrun" else "run"
            rt = ("tup", ((m, el), (m, el)))
            return V(rt, "({ auto %s = %s; int64_t %s = %s; %s{part(%s, 0, %s, %d, __func__), part(%s, %s, %s.n, %d, __func__)}; })" % (x, r(), i, num(0), self.cpp(rt), x, i, n.line, x, i, x, n.line), **view)
        if name == "remainder":
            return V(("run", el), "({ auto r_ = %s; int64_t k_ = %s; part(r_, r_.n - r_.n %% k_, r_.n, %d, __func__); })" % (r(), num(0), n.line), **view)
        if name in ("dot", "norm"):
            y = self.fresh("y")
            e = "sum_float<%s>(ItMap{ItRange{0, %s.n}, [&](int64_t i_) -> %s { return %s.p[i_] * %s.p[i_]; }})" % (E, x, E, x, y)
            return V(el, "({ auto %s = %s; auto %s = %s; %s; })" % (x, r(), y, other(0) if name == "dot" else x, e if name == "dot" else "std::sqrt(%s)" % e))
        return self.chain_method(self.chain(o, n), name, a, n, want)

    # chains
    def chain(self, v, n):
        t, k = v.t, tk(v.t)
        if k == "chain":
            return v
        if t == "range":
            return V(("chain", "int"), v.c)
        view = dict(place=False, fresh=False, root=v.root)
        if k in ("list", "run", "mrun") or k == "tensor" and t[2] == 1 or k == "arr" and v.place:
            return V(("chain", t[1]), "iter(%s)" % v.c, False, v.fresh, root=v.root)
        if k == "arr":
            return V(("chain", t[1]), "iter(%s)" % self.conv(v, ("run", t[1]), n).c)
        if k == "pool":
            return V(("chain", ("tup", (("handle", t[1]), t[1]))), "ItPool<%s>{&%s}" % (self.cpp(t[1]), v.c), **view)
        if k in ("map", "smap"):
            return V(("chain", ("tup", (t[1], t[2]))), "ItMapPairs<%s, %s>{&%s}" % (self.cpp(t[1]), self.cpp(t[2]), v.c), **view)
        if k == "set":
            return V(("chain", t[1]), "iter(%s.k)" % v.c, **view)
        self.no("%s is no sequence" % say(t), n)

    def chain_method(self, o, name, a, n, want):
        el, c = o.t[1], o.c
        E = self.cpp(el) if tk(el) != "none" else "?"
        num = lambda i: self.conv(self.ex(a[i], "int"), "int", n).c  # noqa: E731
        test = lambda: self.closure_for(a[0], [el], "bool").c  # noqa: E731
        ch = lambda t, code, fresh=None: V(("chain", t), code, False, o.fresh if fresh is None else fresh, root=o.root)  # noqa: E731
        opt = lambda code: V(("opt", el), code, False, o.fresh, root=o.root)  # noqa: E731
        if name in ("iter", "values"):
            return o
        if name == "map":
            g = self.closure_for(a[0], [el])
            return ch(g.t[2], "ItMap{%s, %s}" % (c, g.c), True)
        if name in ("filter", "take_while", "skip_while"):
            return ch(el, "%s{%s, %s}" % ({"filter": "ItFilter", "take_while": "ItTakeWhile", "skip_while": "ItSkipWhile"}[name], c, test()))
        if name == "inspect":
            return ch(el, "ItInspect{%s, %s}" % (c, self.closure_for(a[0], [el], "unit").c))
        if name == "filter_map":
            g = self.closure_for(a[0], [el])
            if tk(g.t[2]) != "opt":
                self.no("filter_map needs an option", n)
            return ch(g.t[2][1], "ItFilterMap{%s, %s}" % (c, g.c), True)
        if name == "flatten":
            return ch(self.chain(V(el, "x_", True), n).t[1], "iter(flat(%s, [](const auto &x_) { return x_; }))" % c)
        if name == "flat_map":
            g = self.closure_for(a[0], [el])
            return ch(self.chain(V(g.t[2], "x_", True), n).t[1], "iter(flat(%s, %s))" % (c, g.c))
        if name == "enumerate":
            return ch(("tup", ("int", el)), "ItEnum{%s}" % c)
        if name in ("zip", "chain"):
            b = self.chain(self.ex(a[0], None if name == "zip" else ("run", el)), n)
            return ch(("tup", (el, b.t[1])) if name == "zip" else el, "%s{%s, %s}" % ("ItZip" if name == "zip" else "ItChain", c, b.c), o.fresh and b.fresh)
        if name == "rev":
            return ch(el, "ItRev{%s}" % c)
        if name in ("take", "skip", "step_by"):
            return ch(el, "%s{%s, %s}" % ({"take": "ItTake", "skip": "ItSkip", "step_by": "ItStep"}[name], c, num(0)))
        if name in ("windows", "chunks"):
            r = "run(%s)" % c[5:-1] if c.startswith("iter(") else "run(collect(%s))" % c
            return ch(("run", el), "%s<%s>{%s, %s}" % ("ItWindows" if name == "windows" else "ItChunks", E, r, num(0)))
        if name == "scan":
            z = self.ex(a[0], None)
            t = hard(z.t)
            return ch(t, "ItScan{%s, %s, %s}" % (c, self.conv(z, t, n).c, self.closure_for(a[1], [t, el], t).c), True)
        if name == "dedup":
            return ch(el, "ItDedup{%s}" % c)
        # ends
        if name == "collect":
            if tk(want) == "set":
                self.hash_need(el)
                x = self.fresh("m")
                return V(("set", el), "({ %s %s{}; for_each_(%s, [&](const %s &x_) { map_put<%s, bool>(%s, x_, true, true); }); %s; })" % (self.cpp(("set", el)), x, c, E, E, x, x))
            if want == "String":
                self.show_need(el)
                return V("String", 'join_(%s, S_("", 0))' % c)
            if tk(want) in ("map", "smap") and tk(el) == "tup":
                self.hash_need(el[1][0])
                return V(want, "to_map_(%s)" % c)
            return V(("list", el), "collect(%s)" % c)
        if name == "sum":
            if el in INTS:
                t = "u64" if el == "u64" else "int"
                return V(t, "sum_int<%s>(%s, %d)" % (CNAME[t], c, n.line))
            if el in FLOATS:
                return V(el, "sum_float<%s>(%s)" % (CNAME[el], c))
            im = self.method_find(el, "add", el)
            if im is None:
                self.no("the sum of %s" % say(el), n)
            return V(el, "fold_(%s, %s{}, [](const %s &a_, const %s &b_) { return %s(a_, b_); })" % (c, E, E, E, self.instance(*im).name))
        if name == "mean":
            t = el if el in FLOATS else "f64"
            return V(t, "({ auto l_ = collect(%s); sum_float<%s>(iter(l_)) / (%s)l_.n; })" % (c, CNAME[t], CNAME[t]))
        if name == "product":
            t = el if el in FLOATS or el == "u64" else "int"
            return V(t, "product_<%s>(%s)" % (CNAME[t], c))
        if name in ("min", "max"):
            self.less_need(el)
            return opt("%s_of(%s)" % (name, c))
        if name in ("min_by", "max_by"):
            return opt("%s_(%s, %s)" % (name, c, self.closure_for(a[0], [el, el]).c))
        if name in ("min_by_key", "max_by_key"):
            g = self.closure_for(a[0], [el])
            self.less_need(g.t[2])
            return opt("%s_(%s, %s)" % (name, c, g.c))
        if name in ("count", "len"):
            return V("int", "count_(%s)" % c)
        if name in ("any", "all"):
            return V("bool", "%s_(%s, %s)" % (name, c, test()))
        if name == "find":
            return opt("find_(%s, %s)" % (c, test()))
        if name == "position":
            return V(("opt", "int"), "position_(%s, %s)" % (c, test()))
        if name == "contains":
            return V("bool", "any_(%s, [&](const %s &x_) { return x_ == %s; })" % (c, E, self.conv(self.ex(a[0], el), el, n).c))
        if name == "fold":
            z = self.ex(a[0], want)
            t = want if is_lit(z.t) and is_num(want) else "f32" if z.t == "flit" and el == "f32" else hard(z.t)
            return V(t, "fold_(%s, %s, %s)" % (c, self.own(z, t, a[0]).c, self.closure_for(a[1], [t, el], t).c))
        if name == "reduce":
            return opt("reduce_(%s, %s)" % (c, self.closure_for(a[0], [el, el], el).c))
        if name == "last":
            return opt("last_(%s)" % c)
        if name in ("first", "peek", "nth"):
            return opt("nth_(%s, %s)" % (c, num(0) if name == "nth" else "0"))
        if name == "next":
            return opt("%s.next()" % c)
        if name == "for_each":
            return V("unit", "for_each_(%s, %s)" % (c, self.closure_for(a[0], [el], "unit").c))
        if name == "join":
            self.show_need(el)
            return V("String", "join_(%s, %s)" % (c, self.conv(self.ex(a[0], "str"), "str", n).c))
        if name in ("sorted", "sorted_by_key", "sorted_by"):
            return self.run_method(V(("list", el), "collect(%s)" % c), name, a, n, want)
        if name == "partition":
            return V(("tup", (("list", el), ("list", el))), "partition_(%s, %s)" % (c, test()))
        if name == "unzip" and tk(el) == "tup":
            return V(("tup", (("list", el[1][0]), ("list", el[1][1]))), "unzip_(%s)" % c)
        if name == "group_by":
            g = self.closure_for(a[0], [el])
            self.hash_need(g.t[2])
            return V(("map", g.t[2], ("list", el)), "group_by_(%s, %s)" % (c, g.c))
        if name == "to_map" and tk(el) == "tup":
            self.hash_need(el[1][0])
            return V(("map", el[1][0], el[1][1]), "to_map_(%s)" % c)
        if name == "is_empty":
            return V("bool", "(!nth_(%s, 0).some)" % c)
        self.no("a chain has no method %s" % name, n)

    def opt_method(self, o, name, a, n, want):
        t, c, x = o.t, o.c, self.fresh("o")
        view = dict(place=False, fresh=o.fresh, root=o.root)
        if name in ("is_some", "is_none"):
            return V("bool", "(%s(%s).some)" % ("" if name == "is_some" else "!", c))
        if name == "unwrap":
            return V(t[1], "({ auto %s = %s; if (!%s.some) trap(8, %d, __func__, \"unwrap of None\"); %s.v; })" % (x, c, x, n.line, x), **view)
        if name == "expect":
            return V(t[1], "({ auto %s = %s; if (!%s.some) { Str m_ = %s; trap(8, %d, __func__, \"%%.*s\", (int)m_.n, m_.p); } %s.v; })" % (x, c, x, self.conv(self.ex(a[0], "str"), "str", n).c, n.line, x), **view)
        if name in ("map", "and_then"):
            g = self.closure_for(a[0], [t[1]])
            r = ("opt", g.t[2]) if name == "map" else g.t[2]
            ct = self.cpp(r)
            return V(r, "({ auto %s = %s; %s.some ? %s : %s{}; })" % (x, c, x, "%s{true, (%s)(%s.v)}" % (ct, g.c, x) if name == "map" else "(%s)(%s.v)" % (g.c, x), ct))
        if name == "filter":
            return V(t, "({ auto %s = %s; %s.some && (%s)(%s.v) ? %s : %s{}; })" % (x, c, x, self.closure_for(a[0], [t[1]], "bool").c, x, x, self.cpp(t)), **view)
        if name == "ok_or":
            r = ("res", t[1])
            return V(r, "({ auto %s = %s; %s.some ? %s{true, %s.v} : %s{false, {}, %s}; })" % (x, c, x, self.cpp(r), x, self.cpp(r), self.conv(self.ex(a[0], None), "Error", n).c), **view)
        if name == "take":
            return V(t, "({ auto &%s = %s; auto %s_r = %s; %s = {}; %s_r; })" % (x, c, x, x, x, x))
        self.no("an option has no method %s" % name, n)

    def res_method(self, o, name, a, n, want):
        t, c, x = o.t, o.c, self.fresh("o")
        view = dict(place=False, fresh=o.fresh, root=o.root)
        if name in ("is_ok", "is_err"):
            return V("bool", "(%s(%s).ok)" % ("" if name == "is_ok" else "!", c))
        if name in ("unwrap", "expect"):
            return V(t[1], "({ auto %s = %s; if (!%s.ok) trap(8, %d, __func__, \"unwrap of an error: %%.*s\", (int)%s.e.text.n, %s.e.text.p); %s.v; })" % (x, c, x, n.line, x, x, x), **view)
        if name == "ok":
            r = self.cpp(("opt", t[1]))
            return V(("opt", t[1]), "({ auto %s = %s; %s.ok ? %s{true, %s.v} : %s{}; })" % (x, c, x, r, x, r), **view)
        if name == "err":
            return V(("opt", "Error"), "({ auto %s = %s; %s.ok ? Opt<Error>{} : Opt<Error>{true, %s.e}; })" % (x, c, x, x))
        if name == "ignore":
            return V("unit", "(void)(%s)" % c)
        if name == "context":
            return V(t, "({ auto %s = %s; if (!%s.ok) { String w_{}; put(w_, %s); put(w_, S_(\": \", 2)); put(w_, %s.e.text); %s.e.text = str(w_); } %s; })" % (x, c, x, self.conv(self.ex(a[0], "str"), "str", n).c, x, x, x), **view)
        if name in ("map", "and_then"):
            g = self.closure_for(a[0], [t[1]])
            r = ("res", g.t[2]) if name == "map" else g.t[2]
            ct = self.cpp(r)
            return V(r, "({ auto %s = %s; %s.ok ? %s : %s{false, {}, %s.e}; })" % (x, c, x, "%s{true, (%s)(%s.v)}" % (ct, g.c, x) if name == "map" else "(%s)(%s.v)" % (g.c, x), ct, x))
        if name == "map_err":
            return V(t, "({ auto %s = %s; if (!%s.ok) %s.e = (%s)(%s.e); %s; })" % (x, c, x, x, self.closure_for(a[0], ["Error"], "Error").c, x, x), **view)
        self.no("a result has no method %s" % name, n)

    def map_method(self, o, name, a, n, want):
        t, c = o.t, o.c
        K, val = t[1], t[2] if tk(t) != "set" else "bool"
        self.hash_need(K)
        kv = "<%s, %s>" % (self.cpp(K), self.cpp(val))

        def key(own=False):
            v = self.ex(a[0], K)
            return (self.own(v, K, a[0]) if own else self.conv(v, K, n)).c
        if name == "len":
            return V("int", "%s.k.n" % c)
        if name == "is_empty":
            return V("bool", "(%s.k.n == 0)" % c)
        if name == "contains":
            return V("bool", "(map_find%s(%s, %s) >= 0)" % (kv, c, key()))
        if name == "clear":
            return V("unit", "(void)(%s = {})" % c)
        if tk(t) == "set":
            if name == "insert":
                return V("bool", "({ auto &m_ = %s; %s k_ = %s; bool new_ = map_find%s(m_, k_) < 0; map_put%s(m_, k_, true, true); new_; })" % (c, self.cpp(K), key(True), kv, kv))
            if name == "remove":
                return V("bool", "map_remove%s(%s, %s).some" % (kv, c, key()))
            return self.chain_method(self.chain(o, n), name, a, n, want)
        if name == "get":
            return V(("opt", val), "map_get%s(%s, %s)" % (kv, c, key()), False, False, root=o.root)
        if name == "entry":
            return V(val, "map_put%s(%s, %s, %s, false)" % (kv, c, key(True), self.own(self.ex(a[1], val), val, a[1]).c), True, False, root=o.root)
        if name == "insert":
            return V(("opt", val), "({ auto &m_ = %s; %s k_ = %s; auto o_ = map_get%s(m_, k_); map_put%s(m_, k_, %s, true); o_; })" % (c, self.cpp(K), key(True), kv, kv, self.own(self.ex(a[1], val), val, a[1]).c))
        if name == "remove":
            return V(("opt", val), "map_remove%s(%s, %s)" % (kv, c, key()))
        if name in ("keys", "values"):
            return self.chain(V(("list", K if name == "keys" else val), "%s.%s" % (c, name[0]), True, False, root=o.root), n)
        return self.chain_method(self.chain(o, n), name, a, n, want)

    # ---- tensors
    def tensor_method(self, o, name, a, n, want):
        t, c = o.t, o.c
        el, R = t[1], t[2]
        x, y = self.fresh("t"), self.fresh("u")
        if name == "len":
            return V("int", "%s.len()" % c)
        if name in ("flatten", "flat"):
            return V(("run", el), "run(%s)" % c, False, False, root=o.root)
        if name == "map":
            g = self.closure_for(a[0], [el])
            G = self.cpp(g.t[2])
            return V(("tensor", g.t[2], R), "({ const auto &%s = %s; auto %s = tensor_make<%s, %d>(%s.d, %d); auto f_ = %s; for (int64_t i_ = 0; i_ < %s.len(); i_++) %s.p[i_] = f_(%s.p[i_]); %s; })" % (x, c, y, G, R, x, n.line, g.c, x, y, x, y))
        if name == "reshape":
            sh = self.ex(a[0], None)
            r = ("tensor", el, sh.t[2])
            return V(r, "({ %s %s; %s.p = %s.p; %s.d = %s; if (%s.len() != %s.len()) trap(9, %d, __func__, \"reshape\"); %s; })" % (self.cpp(r), x, x, c, x, self.conv(sh, ("arr", "int", sh.t[2]), n).c, x, c, n.line, x), False, False, root=o.root)
        if name == "fill":
            return V("unit", "fill_run<%s>(run(%s), %s)" % (self.cpp(el), c, self.conv(self.ex(a[0], el), el, n).c))
        flat = V(("run", el), "run(%s)" % c, False, False, root=o.root)
        if R == 1:
            return self.run_method(flat, name, a, n, want)
        if name in ("sum", "mean", "min", "max") and el in FLOATS:
            r = self.run_method(flat, name, a, n, want)
            return V(el, "%s.v" % r.c) if name in ("min", "max") else r
        self.no("a tensor has no method %s" % name, n)

    def index_range(self, i, body, n):
        """The range of an index in index notation"""
        if i.range is not None:
            r = i.range
            while r.k == "paren":
                r = r.e
            if r.k != "range":
                self.no("the range of %s" % i.name, n)
            a = self.conv(self.ex(r.a, "int"), "int", n).c if r.a is not None else "0"
            b = self.conv(self.ex(r.b, "int"), "int", n).c
            return a, "(%s) + 1" % b if r.incl else b
        for x in walk(body):
            for k, q in enumerate(x.idx) if x.k == "index" else ():
                if q.k == "name" and q.name == i.name:
                    o = self.silent(lambda: self.place(x.e))
                    if o is not None and tk(o.t) == "tensor":
                        return "0", "%s.d.a[%d]" % (o.c, k)
                    if o is not None and tk(o.t) in ("run", "list", "mrun"):
                        return "0", "%s.n" % o.c
                    if o is not None and tk(o.t) == "arr":
                        return "0", str(o.t[2])
        self.no("the range of %s is not known; write %s in 0..n" % (i.name, i.name), n)

    def indices(self, ix, body, n):
        """Loops over indices: names in C++ and ranges; opens a scope"""
        rs = [self.index_range(i, body, n) for i in ix]
        self.push()
        vs = []
        for i in ix:
            vs.append(self.fresh(i.name))
            self.env[-1][i.name] = Var("int", vs[-1], False, True, i)
        return vs, rs

    def tlet(self, s, out):
        vs, rs = self.indices(s.idx, s.value, s)
        v = self.ex(s.value, None)
        el = hard(v.t)
        v = self.own(v, el, s.value)
        self.env.pop()
        x, R, E = self.fresh(s.name), len(rs), self.cpp(el)
        dims = ", ".join("max_<int64_t>(0, (%s) - (%s))" % (b, a) for a, b in rs)
        out.append("Tensor<%s, %d> %s = tensor_make<%s, %d>({{%s}}, %d); {" % (E, R, x, E, R, dims, s.line))
        out.append("  int64_t k_ = 0;")
        for vn, (a, b) in zip(vs, rs):
            out.append("  for (int64_t %s = %s, %s_e = %s; %s < %s_e; %s++) {" % (vn, a, vn, b, vn, vn, vn))
        out.append("    %s.p[k_++] = %s;" % (x, v.c))
        out.append("  " + "}" * R + " }")
        self.env[-1][s.name] = Var(("tensor", el, R), x, False, True, s)
        return "unit"

    def reduction(self, f, n, want):
        kind, body = f.e.name, n.args[0].e
        ix = [N("tidx", N("x", i), name=i.name, range=None) if i.k == "name" else i for i in f.idx]
        vs, rs = self.indices(ix, body, n)
        v = self.ex(body, "bool" if kind in ("any", "all", "count") else None)
        t = hard(v.t)
        v = self.conv(v, t, n)
        self.env.pop()
        loops = " ".join("for (int64_t %s = %s, %s_e = %s; %s < %s_e; %s++)" % (x, a, x, b, x, x, x) for x, (a, b) in zip(vs, rs))
        r, T = self.fresh("r"), self.cpp(t)
        if kind in ("any", "all"):
            yes = kind == "any"
            return V("bool", "({ bool %s = %s; %s if (%s%s) %s = %s; %s; })" % (r, "false" if yes else "true", loops, "" if yes else "!", v.c, r, "true" if yes else "false", r))
        if kind == "count":
            return V("int", "({ int64_t %s = 0; %s if (%s) %s++; %s; })" % (r, loops, v.c, r, r))
        if kind in ("sum", "mean"):
            if t in FLOATS:
                return V(t, "({ List<%s> %s; %s push(%s, %s); add_up<%s>(0, %s.p, %s.n)%s; })" % (T, r, loops, r, v.c, T, r, r, " / (%s)%s.n" % (T, r) if kind == "mean" else ""))
            if t not in INTS:
                im = self.method_find(t, "add", t) or self.no("the sum of %s" % say(t), n)
                return V(t, "({ %s %s{}; %s %s = %s(%s, %s); %s; })" % (T, r, loops, r, self.instance(*im).name, r, v.c, r))
            u = "u64" if t == "u64" else "int"
            return V(u, "({ __int128 %s = 0; %s %s += %s; to_int<%s>((int64_t)%s, %d, __func__); })" % (r, loops, r, v.c, CNAME[u], r, n.line))
        if kind == "product":
            return V(t, "({ %s %s = 1; %s %s *= %s; %s; })" % (T, r, loops, r, v.c, r))
        if kind in ("min", "max", "argmin", "argmax"):
            test = "v_ < %s" % r if kind.endswith("min") else "%s < v_" % r
            return V("int" if kind[0] == "a" else t, "({ bool %s_f = true; %s %s{}; int64_t %s_i = 0; %s { %s v_ = %s; if (%s_f || (%s)) { %s = v_; %s_i = %s; %s_f = false; } } %s; })" % (
                r, T, r, r, loops, T, v.c, r, test, r, r, vs[0], r, r + "_i" if kind[0] == "a" else r))
        self.no("the reduction %s" % kind, n)

    def in_need(self):
        """The constants in an order where each comes behind those that it needs, the functions that it calls included"""
        texts = dict(self.inits)
        texts.update({it.name: b for it, b in self.texts})
        words = {k: [w for w in re.findall(r"\w+", t) if w in texts and w != k] for k, t in texts.items()}
        out, seen = [], set()

        def visit(k):
            if k not in seen:
                seen.add(k)
                for w in words[k]:
                    visit(w)
                out.append(k)
        for k, _ in self.inits:
            visit(k)
        own = dict(self.inits)
        return [(k, own[k]) for k in out if k in own]

    # ---- the whole program
    def program(self, tests=False, only=None):
        entry = []
        if tests:
            for i, t in enumerate(x for x in self.tests if x.mod in only and not x.params):
                fn = N("fn", None, name="test%d" % i, gens=[], params=[], slf=None, ret=N("tres", None, ok=N("ttup", None, items=[]), err=None), clauses=[], body=t.body, flags=set(), attrs=[], mod=t.mod, other=[])
                fn.line = t.line
                entry.append((self.instance(fn, {}), t))
        else:
            if self.main is None:
                raise No("no main")
            entry.append((self.instance(self.main, {}), None))
        while self.queue:
            self.function(self.queue.pop())
        i = 0
        while i < len(self.later):
            self.define(self.later[i])
            i += 1
        out = ['#include "rush2cpp.hpp"', "template <class T> static T bswap_(T x) { T r; uint8_t *p = (uint8_t *)&x, *q = (uint8_t *)&r; for (size_t i = 0; i < sizeof x; i++) q[i] = p[sizeof x - 1 - i]; return r; }"]
        out += self.fwd + self.defs + ["static void show_nom(String &w, const %s &x);" % self.cpp(t) for t in self.showdone if tk(t) in ("nom", "map", "smap", "set", "handle")]
        out += self.protos + self.globals + self.shows + self.bodies
        out.append("static void init_constants() {\n%s\n}" % "\n".join("    %s = %s;" % x for x in self.in_need()))
        if tests:
            out.append("int main(int argc, char **argv) { int bad = 0, n = 0; try { init_constants(); } catch (Trap &t) { printf(\"FAILED: constants: line %d (%s): %s\\n\", t.line, t.fn, t.text); return 1; }")
            for it, t in entry:
                out.append("  test_name = %s; if (argc < 2 || strstr(test_name, argv[1])) { n++; try { auto r = %s(); if (!r.ok) { bad++; printf(\"FAILED: %%s: Err(%%.*s)\\n\", test_name, (int)r.e.text.n, r.e.text.p); } } catch (Trap &t) { bad++; printf(\"FAILED: %%s: line %%d (%%s): %%s\\n\", test_name, t.line, t.fn, t.text); } }" % (self.cstr(t.name), it.name))
            out.append("  printf(\"tests: %d ran, %d failed\\n\", n, bad); return bad ? 1 : 0; }")
        else:
            it = entry[0][0]
            call = "auto r = %s(); if (!r.ok) { fflush(stdout); fprintf(stderr, \"Error: %%.*s\\n\", (int)r.e.text.n, r.e.text.p); return 1; }" % it.name if tk(it.ret) == "res" else "%s();" % it.name
            out.append("int main(int argc, char **argv) { args_count = argc; args_text = argv; try { init_constants(); %s } catch (Trap &t) { fflush(stdout); fprintf(stderr, \"line %%d (%%s): %%s\\n\", t.line, t.fn, t.text); return 101; } return 0; }" % call)
        return "\n".join(out) + "\n"


def parse_expr(s):
    from parser import Parser
    return Parser(s).expr()


# ---- modules

STD = {}
for _d, _, _fs in os.walk(os.path.join(ROOT, "std")):
    for _f in _fs if not _d.endswith("core") else ():
        if _f.endswith(".rush"):
            STD[os.path.relpath(os.path.join(_d, _f), os.path.join(ROOT, "std"))[:-5].replace(os.sep, ".")] = os.path.join(_d, _f)
STD["decimal"] = os.path.join(ROOT, "std", "core", "decimal.rush")                       # json reads its numbers with it
TYPES = {}
for _m, _p in STD.items():
    for _t in re.findall(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*pub (?:struct|enum|trait|type) ([A-Z]\w*)", open(_p, encoding="utf-8").read(), re.M):
        TYPES.setdefault(_t, _m)
BARE = {"radians": "geom", "MM": "geom", "CM": "geom"}
BUILT = {"math", "fs", "jpeg"}


OWN = re.compile(r"^(?:@\w+(?:\([^)]*\))?\s+)*(pub )?(?:enum|struct|trait|type) (\w+)", re.M)


# Kernels in assembly and the definitions in the same module that say what they compute
KERNELS = {"checksum": [("rk_crc32(before, mem.ptr(data), data.len())", "crc(data, before, ZIP)"), ("rk_crc32c(before, mem.ptr(data), data.len())", "crc(data, before, CASTAGNOLI)"),
                        ("rk_adler32(before, mem.ptr(data), data.len())", "plain_adler32(data, before)")]}


def apart(mods):
    """A type that is not pub and has the name of another one gets the name of its module behind it (7.2: the own one is found first)"""
    for m, pairs in KERNELS.items():
        for a, b in pairs if m in mods else ():
            mods[m] = mods[m].replace(a, b)
        if m in mods:
            mods[m] = re.sub(r"(?m)^@trusted.*extern fn.*$", "", mods[m])
    seen = {}
    for m, text in mods.items():
        for x in OWN.finditer(text):
            seen.setdefault(x[2], []).append((m, x[1]))
    for name, at in seen.items():
        for m, pub in at if len(at) > 1 else ():
            if not pub and (m != "main" or any(p for _, p in at)):
                mods[m] = re.sub(r"\b%s\b" % name, "%s_%s" % (name, re.sub(r"\W", "_", m)), mods[m])
    return mods


def needed(text, have=()):
    out, todo = dict(have), [text]
    while todo:
        s = re.sub(r"//[^\n]*", "", todo.pop())
        words = set(re.findall(r"\b([a-z][a-z0-9_]*)\s*\.\s*[A-Za-z_]", s)) & set(STD)
        own = {x[2] for x in OWN.finditer(s)}
        words |= {TYPES.get(t) or BARE.get(t) for t in re.findall(r"\b([A-Z][A-Za-z0-9]*|radians)\b", s) if t not in own}
        for w in sorted(x for x in words if x):
            if w in STD and w not in out and w not in BUILT:
                out[w] = open(STD[w], encoding="utf-8").read()
                todo.append(out[w])
    return out


def build(text, opts, name):
    out = os.path.join(ROOT, "build", "rush2cpp")
    os.makedirs(out, exist_ok=True)
    flags = [o for o in opts if o.startswith("-O")] or ["-O1"]
    if "--fast" in opts:
        flags.append("-DFAST")
    if "--san" in opts:
        flags += ["-fsanitize=address,undefined", "-fno-sanitize-recover=undefined", "-g"]
    head = open(os.path.join(HERE, "rush2cpp.hpp"), encoding="utf-8").read()
    exe = os.path.join(out, "%s-%s" % (name, hashlib.sha1((text + head + " ".join(flags)).encode()).hexdigest()[:16]))
    if "--keep" in opts:
        print(exe + ".cpp")
    if not os.path.exists(exe):
        with open(exe + ".cpp", "w", encoding="utf-8") as f:
            f.write(text)
        r = subprocess.run(["nice", "-n", "15", "clang++", "-std=c++20", "-w", "-fno-math-errno", "-ffp-contract=off", "-mcpu=apple-m1", "-I" + HERE, exe + ".cpp", "-o", exe] + flags, capture_output=True, text=True, stdin=subprocess.DEVNULL)
        if r.returncode:
            print("\n".join(l[:600] for l in r.stderr.split("\n")[:24]))
            raise No("the C++ text does not compile: %s.cpp" % exe)
    return exe


def examples(text):
    """[(line, statements)] of the examples in the comments of a module, and the functions without one"""
    out, bare, block, start, had = [], [], None, 0, False
    for i, l in enumerate(text.split("\n"), 1):
        s = l.strip()
        if s.startswith("///"):
            t = s[3:].removeprefix(" ")
            if t.strip() == "```":
                if block is None:
                    block, start = [], i
                else:
                    out.append((start, "\n".join(block)))
                    block, had = None, True
            elif block is not None:
                block.append(t)
            for x in re.findall(r"```(.+?)```", t):
                *first, last = x.split("; ")
                out.append((i, "\n".join(first + ["assert " + last])))
                had = True
            continue
        g = re.match(r"\s*pub fn (\w+)", re.sub(r"@\w+(\([^)]*\))?\s*", "", l))
        if g and not had:
            bare.append(g.group(1))
        if s and not s.startswith("@"):
            had = False
    return out, bare


def go(argv):
    opts = [a for a in argv if a.startswith("-O") or a in ("--fast", "--san", "--keep", "--time", "--backwards")]
    argv = [a for a in argv if a not in opts]
    if not argv:
        print(__doc__)
        return 2
    what, args = argv[0], argv[1:]
    t0 = time.time()
    if what in ("run", "cpp"):
        path = args[1] if what == "cpp" else args[0]
        text = open(path, encoding="utf-8").read()
        c = Tr(apart(dict(needed(text), main=text)), opts).program()
        if what == "cpp":
            open(args[0], "w").write(c)
            return 0
        t1 = time.time()
        exe = build(c, opts, os.path.basename(path)[:-5])
        t2 = time.time()
        r = subprocess.run([exe] + args[1:], stdin=subprocess.DEVNULL)
        if "--time" in opts:
            print("translated in %.1f s, compiled in %.1f s, ran %.2f s" % (t1 - t0, t2 - t1, time.time() - t2))
        return r.returncode
    bad = 0
    if what == "test":
        only = [a for a in args if not a.endswith(".rush")]
        for path in args:
            if not path.endswith(".rush"):
                continue
            text = open(path, encoding="utf-8").read()
            p, std = os.path.abspath(path), os.path.join(os.path.abspath(ROOT), "std") + os.sep
            name = p[len(std):-5].replace(os.sep, ".") if p.startswith(std) else "main"
            mods = needed(text)
            mods[name] = text
            exe = build(Tr(apart(mods), opts).program(True, {name}), opts, "test_" + os.path.basename(path)[:-5])
            bad += subprocess.run([exe] + only, stdin=subprocess.DEVNULL).returncode != 0
        return bad
    if what == "examples":
        for name in args:
            own = open(STD[name], encoding="utf-8").read()
            ex, bare = examples(own)
            text = "".join("test \"line %d\" {\n%s\n}\n" % (l, t) for l, t in ex)
            mods = needed(text + "\n" + own, {name: own})
            mods["main"] = text
            exe = build(Tr(apart(mods), opts).program(True, {"main"}), opts, "examples_" + name)
            bad += subprocess.run([exe], stdin=subprocess.DEVNULL).returncode != 0
            if bare:
                print("std/%s.rush: without an example: %s" % (name, ", ".join(bare)))
        return bad
    print(__doc__)
    return 2


def main():
    try:
        s = go(sys.argv[1:])
    except No as e:
        print("rush2cpp: %s" % e)
        s = 3
    except Exception:
        import traceback
        traceback.print_exc()
        s = 4
    sys.stdout.flush()
    sys.stderr.flush()
    os._exit(int(s))


if __name__ == "__main__":
    sys.setrecursionlimit(20000)
    threading.stack_size(256 << 20)
    t = threading.Thread(target=main)
    t.start()
    t.join()
