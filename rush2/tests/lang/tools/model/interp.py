"""Meaning of programs: a direct reading of spec 1.3 and chapters 2 to 7. Part of the reference model of the tests.

Every variable owns a deep copy of its value, so the rules about sharing, moving and regions (3.3 to 3.6) are not
needed to say what a program means: that is the first sentence of the language. What the model does not do: it finds
errors of type only where the program runs through them, and it does not know the rules S, X, M, C.
"""
import math
import re
import threading
from lexer import Ask, Reject
from parser import N, Parser, parse
from sums import add_up, fma, one
from values import *
import values as V


class Break(Exception):
    def __init__(self, label, v, n):
        self.label, self.v, self.n = label, v, n


class Continue(Exception):
    def __init__(self, label, n):
        self.label, self.n = label, n


class Return(Exception):
    def __init__(self, v):
        self.v = v


class Exit(Exception):
    """exit(status)"""

    def __init__(self, status):
        self.status = status


# ---- variables and places ------------------------------------------------------------------------------------

class Cell:
    """A variable; with `place` it is a second name (mut parameter, let p = mut x[i], for p in mut xs)."""
    __slots__ = ("name", "v", "mut", "place", "outer", "bounds", "span", "loop", "const")      # loop: bound by a for, closure or definition

    def __init__(self, name, v, mut=False, place=None):
        self.name, self.v, self.mut, self.place, self.outer, self.bounds, self.loop, self.const = name, v, mut, place, False, None, False, False

    def get(self):
        if self.place:
            return self.place.get()
        if self.v.__class__ is Open:
            self.v = real(self.v)
        return self.v

    def set(self, v):
        if self.place:
            self.place.set(v)
        else:
            self.v = v


class Place:
    line = 0

    def cell(self):
        return self.base.cell()

    def writable(self):
        c = self.cell()
        return c is None or c.mut


class VarP(Place):
    def __init__(self, c, line):
        self.c, self.line = c, line

    def cell(self):
        return self.c

    def get(self):
        return self.c.get()

    def set(self, v):
        self.c.set(v)


class TmpP(Place):
    """A temporary value: may be changed, nobody sees it."""

    def __init__(self, v):
        self.v = v

    def cell(self):
        return None

    def get(self):
        return self.v

    def set(self, v):
        self.v = v


class FieldP(Place):
    def __init__(self, base, name, line, m):
        self.base, self.name, self.line, self.m = base, name, line, m

    def get(self):
        return self.m.getfield(self.base.get(), self.name, self.line)

    def set(self, v):
        o = self.base.get()
        if isinstance(o, StructV):
            if self.name not in o.f:
                raise Reject("E02", self.line, 0, "no field %s" % self.name)
            o.f[self.name] = v
        elif isinstance(o, SimdV):
            raise Ask(self.line, "writing a lane")
        else:
            raise Reject("E02", self.line, 0, "no field %s in %s" % (self.name, say(typeof(o))))


class TupP(Place):
    def __init__(self, base, i, line):
        self.base, self.i, self.line = base, i, line

    def items(self):
        o = self.base.get()
        if isinstance(o, StructV):
            ks = list(o.f)
            return o.f, ks[self.i]
        if not isinstance(o, TupV) or self.i >= len(o.items):
            raise Reject("E02", self.line, 0, "no part .%d" % self.i)
        return o.items, self.i

    def get(self):
        c, k = self.items()
        return c[k]

    def set(self, v):
        c, k = self.items()
        c[k] = v


class IdxP(Place):
    """x[i] of a list, map, pool, tensor."""

    def __init__(self, base, idx, line, m):
        self.base, self.idx, self.line, self.m = base, idx, line, m

    def get(self):
        return self.m.index(self.base.get(), self.idx, self.line)

    def set(self, v):
        self.m.index_set(self.base.get(), self.idx, v, self.line)


class OwnP(Place):
    """x[k] of an own type (std/core/cmp.rush): index gives the value, index_mut the place behind a changing x, index_set takes a whole element."""

    def __init__(self, base, key, line, m):
        self.base, self.key, self.line, self.m, self.p = base, key, line, m, None
        self.t = typeof(base.get())

    def run(self, trait, name, args):
        for im, sub in self.m.impls_for(self.t):
            if im.trait is not None and im.trait.path[-1] == trait:
                for f in im.fns:
                    want = self.m.ty(f.params[-len(args)].ty, Frame(None, im.mod, sub, self.t)) if f.name == name else None
                    if f.name == name and not (want == "str" and isinstance(args[0], Int) or want == "int" and isinstance(args[0], Str)):
                        return True, self.m.call_fn(f, args, self.line, slf=self.base, sub=sub, selft=self.t)
        return False, None

    def there(self):
        if self.p is None and (self.cell() is None or self.cell().mut):
            _, v = self.run("IndexMut", "index_mut", [self.key])
            self.p = v.p if isinstance(v, PlaceV) else None
        return self.p

    def get(self):
        p = self.there()
        if p is not None:
            return p.get()
        ok, v = self.run("Index", "index", [self.key])
        if not ok:
            raise Reject("E03", self.line, 0, "%s has no elements: no impl Index" % say(self.t))
        return v

    def set(self, v):
        if self.p is None and self.run("IndexMut", "index_set", [self.key, v])[0]:
            return
        p = self.there()
        if p is None:
            raise Reject("E0", self.line, 0, "%s[…] is no place: no impl IndexMut" % say(self.t))
        p.set(v)


class EntryP(Place):
    def __init__(self, base, key, line):
        self.base, self.key, self.line = base, key, line

    def get(self):
        return self.base.get().d[hkey(self.key)][1]

    def set(self, v):
        self.base.get().d[hkey(self.key)][1] = v


class PartP(Place):
    """The part i of a variant, or what Some, Ok or Err holds."""

    def __init__(self, base, i):
        self.base, self.i = base, i

    def get(self):
        o = self.base.get()
        return o.p[self.i] if isinstance(o, EnumV) else o.v

    def set(self, v):
        o = self.base.get()
        if isinstance(o, EnumV):
            o.p[self.i] = v
        else:
            o.v = v


class Env:
    __slots__ = ("d", "up", "fr")

    def __init__(self, up, fr=None):
        self.d, self.up, self.fr = {}, up, fr or (up.fr if up else None)

    def find(self, name):
        e = self
        while e:
            if name in e.d:
                return e.d[name]
            e = e.up
        return None

    def bind(self, name, v, mut=False, place=None):
        c = Cell(name, v, mut, place)
        self.d[name] = c
        return c


class Frame:
    def __init__(self, fn, mod, tenv, selft=None):
        self.fn, self.mod, self.tenv, self.selft = fn, mod, tenv, selft
        self.old = {}
        self.env = None                     # where a type is read that names a variable: f.Type
        self.gives = False                  # the result is `mut T`: a place
        self.ret = None


class Acc:
    """An accumulator of a loop (6.1): it collects what each round adds. `up`: that of the loop around it."""

    def __init__(self, place, v0, kind, single, up, line):
        self.place, self.v0, self.t, self.kind, self.single, self.up, self.line = place, v0, v0.t, kind, single, up, line
        self.whole = isinstance(v0, Int)
        self.total, self.rounds, self.cur = 0, [], None

    def add(self, v, minus=False, factors=None):
        if self.whole:
            self.total += -v if minus else v
            return
        if factors is not None:
            x, y = factors
            x = -x if minus else x
            self.cur = (x, y) if self.single else fma(x, y, -0.0 if self.cur is None else self.cur, self.t)
        elif self.kind == "*":
            self.cur = v if self.cur is None else fround(self.cur * v, self.t)
        else:
            self.cur = fround((-0.0 if self.cur is None else self.cur) + (-v if minus else v), self.t)

    def round(self):
        self.rounds.append(self.cur)
        self.cur = None


class Behind:
    """What one round of `for … in mut c` gets: a place, a value or a tuple of these."""

    def __init__(self, p):
        self.p = p


class Module:
    def __init__(self, name):
        self.name, self.decls, self.uses, self.ast = name, {}, {}, None


BUILTIN_TYPES = {"List", "Map", "SortedMap", "Set", "SortedSet", "Deque", "MinHeap", "MaxHeap", "Pool", "Handle", "Mutex", "Atomic", "Channel",
                 "Once", "Task", "Tensor", "Range", "simd", "Error", "Duration", "Json", "ParseError", "FsError", "Trap", "Ordering", "Reverse", "Partial"}
EVERYWHERE = {"min", "max", "print", "eprint", "swap", "fma", "exit", "panic", "todo", "unreachable", "size_of", "align_of", "fields_of", "variants_of", "embed", "embed_text"}
PLAIN_NAMES = {"Error", "Duration", "Json", "Ordering"}
ERRORS = {"Trap"}                                                                   # 4.1: Error is the only type of errors of the library
LANG_TRAITS = {"Eq", "Ord", "Hash", "Show", "Copy", "Default", "Add", "Sub", "Mul", "Div", "Rem", "Neg", "Index", "IndexMut", "From", "Seq", "Iter",
               "Num", "Int", "Float", "Order", "Writer"}
MODULES = {"json", "math", "rand", "fs", "time", "geo", "env", "net", "proc", "cli", "log", "sync", "task"}
OPTRAIT = {"+": ("Add", "add"), "-": ("Sub", "sub"), "*": ("Mul", "mul"), "/": ("Div", "div"), "%": ("Rem", "rem")}
REDUCE = {"sum", "max", "min", "mean", "product", "any", "all", "count", "argmin", "argmax", "logsumexp", "softmax"}


def walk(n):
    """All nodes below n."""
    if isinstance(n, N):
        yield n
        for x in list(n.__dict__.values()):
            if isinstance(x, (N, list, tuple, dict)):
                yield from walk(x)
    elif isinstance(n, (list, tuple)):
        for x in n:
            if isinstance(x, (N, list, tuple, dict)):
                yield from walk(x)
    elif isinstance(n, dict):
        for x in n.values():
            yield from walk(x)


def path_of(n):
    """x.f.g as a tuple of names, or None."""
    while n.k == "paren":
        n = n.e
    if n.k == "name":
        return (n.name,)
    if n.k in ("field", "tupat"):
        p = path_of(n.e)
        return p and p + (str(n.name if n.k == "field" else n.i),)
    return None


def paths(n, skip=()):
    """The paths of all variables that n uses; the places of the statements in skip are left out."""
    if isinstance(n, N):
        if id(n) in skip:
            yield from paths(n.value, skip)
            return
        if n.k == "call" and n.f.k == "field":
            p = path_of(n.f.e)
            if p:
                yield p
            else:
                yield from paths(n.f.e, skip)
            yield from paths(n.args, skip)
            return
        p = path_of(n)
        if p:
            yield p
            return
        for x in list(n.__dict__.values()):
            if isinstance(x, (N, list, tuple, dict)):
                yield from paths(x, skip)
    elif isinstance(n, (list, tuple)):
        for x in n:
            if isinstance(x, (N, list, tuple, dict)):
                yield from paths(x, skip)


def leaves(n, labels=(), depth=0, me=None):
    """Does a break, return or ? in the body n leave the loop around it, whose label is `me`?"""
    if isinstance(n, (list, tuple)):
        return any(leaves(x, labels, depth, me) for x in n if isinstance(x, (N, list, tuple)))
    if n.k in ("return", "try"):
        return True
    if n.k in ("break", "continue"):
        if n.label is not None:
            return n.label not in labels and not (n.k == "continue" and n.label == me)
        return n.k == "break" and depth == 0
    if n.k in ("closure", "attempt", "spawn"):
        return False
    if n.k in ("for", "while", "loop"):
        own = labels + ((n.label,) if n.label else ())
        return any(leaves(x, own, depth + (a == "body"), me) for a, x in n.__dict__.items() if isinstance(x, (N, list, tuple)))
    return any(leaves(x, labels, depth, me) for x in n.__dict__.values() if isinstance(x, (N, list, tuple)))


def factors(n):
    """The node of a product, or None."""
    while n.k == "paren":
        n = n.e
    return n if n.k == "bin" and n.op == "*" else None


def inside(n, name):
    """Does the name occur in n outside of nested brackets and calls?"""
    if n.k == "name":
        return n.name == name
    if n.k in ("index", "call"):
        return False
    return any(inside(x, name) for x in n.__dict__.values() if isinstance(x, N))


def in_brackets(n):
    """The names that stand in brackets below n."""
    return {y.name for x in walk(n) if x.k == "index" for i in x.idx for y in walk(i) if y.k == "name"}


def is_chain(body, k, around):
    """6.1: does the loop over the counting variable k walk across rows once for each column? Behind k, in its bracket or in a
    later one of the same path, stands a variable of a loop, closure or definition around; or k is multiplied and such a
    variable is added. The names decide."""
    if k is None:
        return False
    later = {}
    for x in walk(body):
        if x.k == "index":
            b = x.e
            while b.k in ("field", "paren", "tupat"):
                b = b.e
            if b.k == "index":
                later[id(b)] = x

    def has(n):
        return any(y.k == "name" and y.name != k and around(y.name) for y in walk(n))

    def times(n):
        return any(y.k == "bin" and y.op == "*" and (inside(y.a, k) or inside(y.b, k)) for y in walk(n))
    for x in walk(body):
        if x.k != "index":
            continue
        for j, e in enumerate(x.idx):
            if not inside(e, k):
                continue
            if has(x.idx[j + 1:]):
                return True
            y = later.get(id(x))
            while y is not None:
                if has(y.idx):
                    return True
                y = later.get(id(y))
            if any(y.k == "bin" and y.op in ("+", "-") and (times(y.a) and has(y.b) or times(y.b) and has(y.a)) for y in walk(e)):
                return True
    return False


def is_matrix_product(e, k, around):
    """6.4: two factors with k in a bracket, each with an index from around the sum that the other one has not."""
    p = factors(e)
    if p is None:
        return False
    a, b = ({x for x in in_brackets(q) if x == k or around(x)} for q in (p.a, p.b))
    return k in a and k in b and bool(a - b) and bool(b - a)


def root(n):
    """The variable at the start of a place, or None."""
    while n.k in ("field", "index", "tupat", "paren", "mut", "try"):
        n = n.place if n.k == "mut" else n.e
    if n.k == "call":
        return root(n.f)
    return n.name if n.k == "name" else None


class Interp:
    def __init__(self, files, debug=True, strict=False, lib=None):
        """files: name of the module -> text; the first one is the root file. strict: other names than those of spec/api are
        rejected, as in a canonical text. lib: modules of the library that the program uses."""
        self.library = {"(library)"} | set(lib or {})
        self.out, self.err = Out(), Out()
        self.strict = strict
        self.asks = []
        self.debug = debug
        self.measures = {}                                        # of the functions that are running and have decreases
        self.mods, self.impls, self.names = {}, [], {}
        self.steps = 0
        self.cache = {}                     # answers about types: implementations, methods, whether a pattern covers everything
        self.does = {}                      # kind of a node -> its function
        self.active = {}                    # statement `v += e` -> the accumulator that takes its value
        self.lock = threading.Condition()
        self.threads, self.waiting = 1, 0
        self.root = None
        from lib import PRELUDE
        for name, text in [("(library)", PRELUDE)] + list(files.items()) + list((lib or {}).items()):
            m = Module(name)
            self.mods[name] = m
            m.ast = parse(text)
            if name not in self.library:
                self.asks += m.ast.asks
                if self.root is None:
                    self.root = m
            self.collect(m)
        import lib
        self.lib = lib.Lib(self)
        self.cache.clear()
        self.check_impls()

    def emit(self, err, text, end):
        """What print and eprint write."""
        o = self.err if err else self.out
        if end == "\n" and "\n" not in text:
            o.append(text)
        else:
            o.raw((text + end).encode("utf-8"))

    def repaired(self, line, col, msg):
        """A repair that the compiler writes by itself: strict stops here, otherwise the program goes on as if it were written."""
        if self.strict:
            raise Reject("E0fix", line, col, msg)

    def ask(self, line, msg):
        if (line, msg) not in self.asks:
            self.asks.append((line, msg))

    # ---- declarations
    def collect(self, m):
        for d in m.ast.items:
            d.mod = m
            if m.name not in self.library and self.strict:                          # modules of the library itself may be trusted
                for x in [d] + list(getattr(d, "fns", None) or []):        # 5.1: native code
                    if "extern" in (getattr(x, "flags", None) or ()):
                        raise Reject("E0801", x.line, x.col, "extern fn is native code")
                    for a in getattr(x, "attrs", None) or []:
                        if a[0] in ("trusted", "lang", "reads", "writes", "keeps"):
                            raise Reject("E0801", a[2], 1, "@%s is native code" % a[0])
            if d.k in ("impl",):
                self.impls.append(d)
            elif d.k == "use":
                nm = d.alias or d.path[-1]
                if d.names:
                    for x in d.names:
                        m.uses[x] = d.path + [x]
                else:
                    m.uses[nm] = d.path
            elif d.k not in ("test", "bench"):
                if d.name in m.decls:
                    raise Reject("E02", d.line, d.col, "%s is declared twice" % d.name)
                m.decls[d.name] = d
                self.names.setdefault(d.name, []).append(d)
                d.cell = None
            for f in getattr(d, "fns", []) or []:
                f.mod, f.owner = m, d
            if d.k == "enum":
                seen = set()
                for i, v in enumerate(d.variants):
                    if v.name in seen:
                        raise Reject("E02", v.line, v.col, "variant %s twice" % v.name)
                    seen.add(v.name)
                    v.i = i
                    self.names.setdefault("." + v.name, []).append((d, v))
            if d.k == "struct":
                seen = set()
                for i, f in enumerate(d.fields):
                    if f.name in seen and f.name is not None:
                        raise Reject("E02", f.line, f.col, "field %s twice" % f.name)
                    seen.add(f.name)
                    if d.tuple:
                        f.name = str(i)

    def check_impls(self):
        """Two implementations of one trait for one type are an error (2.4)."""
        seen = {}
        for im in self.impls:
            if im.mod.name == "(library)" or im.trait is None:
                continue
            fr = Frame(None, im.mod, {g.name: ("par", g.name) for g in im.gens})
            tr = self.trait_of(im.trait, fr)
            args = tuple(self.ty(a, fr) for a in im.trait.args)
            if not args and isinstance(tr, str) and im.fns and im.fns[0].params:      # 2.4: read from the functions
                fr.selft = self.ty(im.ty, fr)
                args = (self.ty(im.fns[0].params[0].ty, fr),)
            key = (tr if isinstance(tr, str) else tr.name, args, self.ty(im.ty, fr))
            if key in seen:
                raise Reject("E02", im.line, im.col, "a second implementation of %s for %s" % (key[0], say(key[2])))
            seen[key] = im
            if not isinstance(tr, str):
                have = {f.name for f in im.fns}
                for f in tr.fns:
                    if f.body is None and f.name not in have:
                        raise Reject("E03", im.line, im.col, "%s is missing in the implementation" % f.name)
                for f in im.fns:
                    if f.name not in {x.name for x in tr.fns}:
                        raise Reject("E02", f.line, f.col, "%s is not a function of the trait" % f.name)

    def decl(self, name, mod, kinds=None):
        """A declaration by a bare name: own module, `use`, then unique in the package, then the library."""
        d = mod.decls.get(name)
        if d is None and name in mod.uses:
            p = mod.uses[name]
            m = self.mods.get(".".join(p[:-1]))
            if m and p[-1] in m.decls:
                d = m.decls[p[-1]]
        if d is None:
            c = self.names.get(name, [])                       # the package, then the library, then what the model has instead of it
            c = [x for x in c if x.mod.name not in self.library] or [x for x in c if x.mod.name != "(library)"] or c
            if len(c) == 1:
                d = c[0]
            elif len(c) > 1:
                raise Reject("E02", 0, 0, "%s is not unique in the package" % name)
        if d is not None and kinds and d.k not in kinds:
            return None
        return d

    # ---- types
    def ty_in(self, n, env):
        """A type that is written inside of a body, where f.Type may name a variable (7.1)."""
        fr = env.fr
        old, fr.env = fr.env, env
        try:
            return self.ty(n, fr)
        finally:
            fr.env = old

    def ty(self, n, fr):
        k = n.k
        if k == "topt":
            return ("opt", self.ty(n.ty, fr))
        if k == "tres":
            return ("res", self.ty(n.ok, fr), self.ty(n.err, fr) if n.err else "Error")
        if k == "trun":
            return ("run", self.ty(n.el, fr))
        if k == "tarr":
            return ("arr", self.ty(n.el, fr), self.dim(n.n, fr))
        if k == "ttup":
            return ("tup", tuple(self.ty(x, fr) for x in n.items)) if n.items else "unit"
        if k == "tmut":
            t = self.ty(n.ty, fr)
            return ("mrun", t[1]) if isinstance(t, tuple) and t[0] == "run" else t
        if k == "tfn":
            return ("dfn" if n.dyn else "fn", tuple(self.ty(x, fr) for x in n.params), self.ty(n.ret, fr) if n.ret else "unit")
        if k == "tname" and len(n.path) > 1 and n.path[-1] in ("Type", "Result") and (n.path[0] in fr.tenv or fr.env is not None and fr.env.find(n.path[0])):
            return self.asked_type(n, fr)
        if k == "tname" and n.path == ["Args"] and "Args" not in self.names:
            return self.lib.args_type(self.ty(n.args[0], fr), n.line)
        if k == "tdyn":
            return ("dyn", self.trait_of(n.ty, fr), ())
        if k == "tnum":
            return ("num", n.v)
        if k == "tdims":
            return None if n.dims is None else tuple(self.dim(d, fr) if d is not None else None for d in n.dims)
        name = n.path[-1]
        if len(n.path) == 1:
            if name in fr.tenv:
                return fr.tenv[name]
            if name == "Self":
                if fr.selft is None:
                    raise Reject("E02", n.line, n.col, "Self outside of an impl")
                return fr.selft
            if name == "i64":
                raise Ask(n.line, "i64 in a canonical text")
            if name in PRIMS:
                return name
        elif n.path[0] == "Self" or n.path[0] in fr.tenv:
            b = fr.selft if n.path[0] == "Self" else fr.tenv[n.path[0]]
            return self.assoc_type(b, name, n, fr)
        args = tuple(self.ty(a, fr) for a in n.args)
        d = self.path_decl(n.path, fr.mod, n)
        if d is None and name in ERRORS:
            return "Error"
        if d is None and name == "Ptr":
            raise Reject("E0801", n.line, n.col, "Ptr is native code")
        if d is not None and d.k in ("struct", "enum"):
            if args and len(args) != len(d.gens):
                raise Reject("E03", n.line, n.col, "%s has %d parameters" % (name, len(d.gens)))
            return ("adt", d, args or tuple(None for _ in d.gens))
        if d is not None and d.k == "alias":
            return self.ty(d.ty, Frame(None, d.mod, dict(zip([g.name for g in d.gens], args))))
        if d is not None and d.k == "trait":
            raise Reject("E03", n.line, n.col, "a trait is not a type; write dyn %s" % name)
        if name in PLAIN_NAMES:
            return name
        if name == "Shape" and d is None:                         # 6.4: the type of t.shape
            s = args[0] if args else None
            return ("arr", "int", ("num", len(s))) if isinstance(s, tuple) and s[:1] != ("par",) else ("Shape", s)
        if name in BUILTIN_TYPES:
            need = {"Map": 2, "SortedMap": 2, "Tensor": 2, "simd": 2}.get(name, 1)
            if args and len(args) != need:
                raise Reject("E03", n.line, n.col, "%s has %d parameters" % (name, need))
            return (name,) + (args or (None,) * need)
        m = re.fullmatch(r"([iuf]\d+)x(\d+)", name)
        if m and m.group(1) in PRIMS:
            return ("simd", m.group(1), ("num", int(m.group(2))))
        raise Reject("E02", n.line, n.col, "unknown type %s" % ".".join(n.path))

    def asked_type(self, n, fr):
        """f.Type for a description f of a field, F.Result for the type F of a function (7.1)."""
        if n.path[0] in fr.tenv:
            b = fr.tenv[n.path[0]]
            if n.path[-1] == "Result" and isinstance(b, tuple) and b[0] == "item":
                return self.ty(b[1].ret, Frame(None, b[1].mod, {})) if b[1].ret is not None else "unit"
            return self.assoc_type(b, n.path[-1], n, fr)
        v = fr.env.find(n.path[0]).get()
        for x in n.path[1:-1]:
            v = self.getfield(v, x, n.line, n.col)
        return self.lib.field_type(v)

    def path_decl(self, path, mod, n):
        if len(path) == 1:
            try:
                return self.decl(path[0], mod)
            except Reject as e:
                e.line, e.col = n.line, n.col
                raise
        m = self.module(path[:-1], mod)
        if m is None:
            raise Reject("E02", n.line, n.col, "unknown module %s" % ".".join(path[:-1]))
        return m.decls.get(path[-1])

    def module(self, path, mod):
        p = ".".join(path)
        if len(path) == 1 and path[0] in mod.uses:
            p = ".".join(mod.uses[path[0]])
        if p in self.mods:
            return self.mods[p]
        c = [m for q, m in self.mods.items() if q.split(".")[-1] == p]
        return c[0] if len(c) == 1 else None

    def dim(self, e, fr):
        if e.k == "int":
            return ("num", e.v)
        if e.k == "name" and e.name in fr.tenv:
            return fr.tenv[e.name]
        v = self.ev(e, Env(None, fr), "int")
        return ("num", v.v)

    def assoc_type(self, b, name, n, fr):
        for im, sub in self.impls_for(b):
            if name in im.types:
                return self.ty(im.types[name], Frame(None, im.mod, sub, b))
        raise Reject("E02", n.line, n.col, "no type %s in %s" % (name, say(b)))

    def trait_of(self, n, fr):
        if n.k == "tfn":
            return "fn"
        name = n.path[-1]
        d = self.path_decl(n.path, fr.mod, n)
        if d is not None and d.k == "trait":
            return d
        if name in LANG_TRAITS:
            return name
        raise Reject("E02", n.line, n.col, "unknown trait %s" % name)

    def subst(self, t, sub):
        if t is None or isinstance(t, str) or not isinstance(t, tuple):
            return t
        if t and t[0] == "par":
            return sub.get(t[1], t)
        return tuple(self.subst(x, sub) if isinstance(x, tuple) else x for x in t)

    def match(self, p, t, sub):
        """Binds the parameters of the pattern type p so that it equals t."""
        if p is None or t is None:
            return True
        if isinstance(p, tuple) and p and p[0] == "par":
            if p[1] in sub and sub[p[1]] is not None:
                return self.same(sub[p[1]], t)
            sub[p[1]] = t
            return True
        if isinstance(p, tuple) and p[:1] == ("Shape",):            # an array of n numbers is a shape of n dimensions
            if not isinstance(t, tuple) or t[0] not in ("arr", "run", "mrun", "List", "Shape"):
                return False
            k = t[2] if t[0] == "arr" else None
            return k is None or self.match(p[1], (None,) * (k[1] if isinstance(k, tuple) else k), sub)
        if isinstance(p, tuple) and isinstance(t, tuple):
            if p and t and p[0] in ("run", "mrun") and t[0] in ("List", "arr", "run", "mrun"):
                return self.match(p[1], t[1], sub)
            if p and p[0] == "arr" and t[0] == "arr":
                n = t[2] if isinstance(t[2], tuple) else ("num", t[2])
                return self.match(p[1], t[1], sub) and self.match(p[2], n, sub)
            if len(p) != len(t):
                return False
            return all(self.match(a, b, sub) if isinstance(a, tuple) or isinstance(b, tuple) else self.same(a, b)
                       for a, b in zip(p, t))
        return self.same(p, t)

    def same(self, a, b):
        if a is None or b is None or a == b:
            return True
        if isinstance(a, tuple) and isinstance(b, tuple) and len(a) == len(b):
            return all(self.same(x, y) for x, y in zip(a, b))
        if isinstance(a, tuple) and a and a[0] == "num" and a[1] == b or isinstance(b, tuple) and b and b[0] == "num" and b[1] == a:
            return True
        return False

    # ---- methods and traits
    def impls_for(self, t):
        """Implementations whose type fits t, with the bindings of their parameters."""
        c = self.cache.get(t)
        if c is None:
            c = self.cache[t] = self.fitting(t)
        return [(im, dict(sub)) for im, sub in c]

    def fitting(self, t):
        out = []
        for im in self.impls:
            fr = Frame(None, im.mod, {g.name: ("par", g.name) for g in im.gens})
            p = self.ty(im.ty, fr)
            sub = {}
            if self.match(p, t, sub):
                for g in im.gens:
                    sub.setdefault(g.name, None)
                if self.bounds_ok(im.gens, im.where, sub, im.mod):
                    out.append((im, sub))
        # 2.4: an implementation for all types serves those without one of their own
        own = {str(im.trait.path) for im, _ in out if im.trait is not None and not self.for_all(im)}
        out = [(im, sub) for im, sub in out if im.trait is None or not self.for_all(im) or str(im.trait.path) not in own]
        if isinstance(t, tuple) and t[0] in ("List", "arr"):         # the one for List<U> or [U; n] is nearer than the one for [U]
            own = {str(im.trait.path) for im, _ in out if im.trait is not None and im.ty.k != "trun"}
            out = [(im, sub) for im, sub in out if im.trait is None or im.ty.k != "trun" or str(im.trait.path) not in own]
        return out

    def for_all(self, im):
        return im.ty.k == "tname" and len(im.ty.path) == 1 and im.ty.path[0] in [g.name for g in im.gens]

    def bounds_ok(self, gens, where, sub, mod):
        fr = Frame(None, mod, sub)
        for g in gens:
            for b in g.bounds:
                if not self.has_trait(sub.get(g.name), self.trait_of(b, fr)):
                    return False
        for w in where:
            for b in w.bounds:
                if not self.has_trait(self.ty(w.ty, fr), self.trait_of(b, fr)):
                    return False
        return True

    def has_trait(self, t, tr):
        if t is None:
            return True
        if isinstance(t, tuple) and t[0] in ("par", "dyn"):
            return True
        if isinstance(tr, str):
            if tr in ("Num", "Int", "Float"):
                return t in INTS and tr != "Float" or t in FLOATS and tr != "Int"
            if tr in ("Eq", "Ord", "Hash", "Show", "Copy", "Default"):
                return self.auto(t, tr)
            if tr in ("Add", "Sub", "Mul", "Div", "Rem", "Neg") and (t in INTS or t in FLOATS):
                return True
            if tr == "Writer" and t == "String":
                return True
            if tr == "Seq" and isinstance(t, tuple) and t[0] in ("run", "arr", "List", "mrun", "Range"):
                return True
            if tr == "Iter" and isinstance(t, tuple) and t[0] == "iter":
                return True
        for im, sub in self.impls_for(t):
            if im.trait is not None:
                x = self.trait_of(im.trait, Frame(None, im.mod, sub, t))
                if x is tr or x == tr:
                    return True
        return False

    def auto(self, t, tr):
        """`==`, `<`, hashing, print exist for every type whose parts have them (2.3)."""
        if t is None or isinstance(t, str):
            return not (tr == "Hash" and t in FLOATS)
        k = t[0]
        if k in ("fn", "dfn", "item", "Mutex", "Atomic", "Channel", "Task", "Once"):
            return False
        if k == "adt":
            for im, sub in self.impls_for(t):
                if im.trait is not None and im.trait.path[-1] == tr:
                    return True
            d = t[1]
            if getattr(d, "busy", False):
                return True
            d.busy = True
            try:
                fr = Frame(None, d.mod, dict(zip([g.name for g in d.gens], t[2])), t)
                fs = d.fields if d.k == "struct" else [f for v in d.variants for f in v.fields]
                return all(self.auto(self.ty(f.ty, fr), tr) for f in fs)
            finally:
                d.busy = False
        if k == "dyn":
            return False
        return all(self.auto(x, tr) for x in (t[1] if k == "tup" else t[1:]) if x is None or isinstance(x, str) or isinstance(x, tuple) and x[:1] != ("num",))

    def method(self, t, name, line, inherent=False):
        """2.4: first the methods of the type, then those of what it becomes by itself, then those of traits.
        Returns (fn, bindings) or None. inherent: leave the traits out."""
        k = (t, name, inherent)
        if k not in self.cache:
            self.cache[k] = self.find_method(t, name, line, inherent)
        c = self.cache[k]
        return c if c is None else (c[0], dict(c[1])) + tuple(c[2:])

    def find_method(self, t, name, line, inherent):
        found = []
        if isinstance(t, tuple) and t[0] == "adt":
            for f in t[1].fns:
                if f.name == name:
                    return f, dict(zip([g.name for g in t[1].gens], t[2]))
        ims = self.impls_for(t)
        become = "str" if t == "String" else ("run", t[1]) if isinstance(t, tuple) and t[0] in ("List", "arr", "mrun") else None
        more = self.impls_for(become) if become is not None else []
        for im, sub in ims + more:
            if im.trait is None:
                for f in im.fns:
                    if f.name == name:
                        return f, sub
        if inherent:
            return None
        have = {str(im.trait.path) for im, _ in ims if im.trait is not None}         # List<U> has its own: that of [U] is not asked
        for im, sub in ims + [x for x in more if x[0].trait is not None and str(x[0].trait.path) not in have]:
            if im.trait is None:
                continue
            tr = self.trait_of(im.trait, Frame(None, im.mod, sub, t))
            hit = [f for f in im.fns if f.name == name]
            if hit:
                found.append((tr, hit[0], sub))
            elif not isinstance(tr, str):
                for q in [tr] + self.parents(tr):
                    for f in q.fns:
                        if f.name == name and f.body is not None:
                            s = dict(sub)
                            if im.trait.args:
                                fr = Frame(None, im.mod, sub, t)
                                s.update(zip([g.name for g in q.gens], [self.ty(a, fr) for a in im.trait.args]))
                            found.append((q, f, s))
        uniq = {id(f): (tr, f, sub) for tr, f, sub in found}
        if len(uniq) > 1:
            names = sorted({(x[0] if isinstance(x[0], str) else x[0].name) for x in uniq.values()})
            raise Reject("E02", line, 0, "two traits fit: " + ", ".join("%s.%s(x)" % (a, name) for a in names))
        for tr, f, sub in uniq.values():
            return f, sub
        return None

    def bound_method(self, t, bounds, name):
        """In generic code a method comes from the bounds, whatever else the type has (2.4)."""
        for b in bounds:
            if isinstance(b, str):
                continue
            for q in [b] + self.parents(b):
                for f in q.fns:
                    if f.name == name:
                        for im, sub in self.impls_for(t):
                            if im.trait is not None and self.trait_of(im.trait, Frame(None, im.mod, sub, t)) is q:
                                return next((x for x in im.fns if x.name == name), f), sub
        return None

    def parents(self, tr):
        out = []
        for p in tr.parents:
            q = self.trait_of(p, Frame(None, tr.mod, {}))
            if not isinstance(q, str):
                out += [q] + self.parents(q)
        return out

    def is_json(self, t):
        """Json, when std/json.rush is loaded: then it is a structure of that module"""
        return isinstance(t, tuple) and t[0] == "adt" and t[1].name == "Json" and any(a[0] == "lang" for a in getattr(t[1], "attrs", None) or [])

    def library_json(self, v, d, line):
        """What the compiler calls where a Json is wanted: Json.from, or json.parse for a value that the model has made"""
        import jsonm
        if isinstance(v, JsonV):
            r = self.call_fn(d.mod.decls["parse"], [Str(jsonm.dump(v.v))], line, targs=[("adt", d, ())])
            return r.v
        f = next(f for im in self.impls if im.trait is None and im.mod is d.mod and im.ty.k == "tname" and im.ty.path[-1] == "Json" for f in im.fns if f.name == "from")
        return self.call_fn(f, [v], line)

    def library_map(self, d, ps, line):
        """{"a": 1} as such a structure"""
        import json
        text = ",".join(json.dumps(k.s, ensure_ascii=False) + ":" + self.call_fn(d.mod.decls["stringify"], [self.library_json(v, d, line) if typeof(v) != ("adt", d, ()) else v], line).s for k, v in ps)
        return self.call_fn(d.mod.decls["parse"], [Str("{" + text + "}")], line, targs=[("adt", d, ())]).v

    # ---- conversions (2.1, 2.3)
    def conv(self, v, t, line, col=0, node=None):
        """The conversion that happens by itself when a value of v's type meets the wanted type t."""
        if isinstance(v, PlaceV) or isinstance(v, Shared) and v.k == "never" or self.lib.tapes and self.lib.is_var(v):
            return v
        if v.__class__ is Open:
            v = real(v)
        if t is None or isinstance(t, tuple) and t[0] == "par":
            return self.settle(v, line)
        if isinstance(t, tuple) and t[0] == "item" and isinstance(v, FnRef):
            return v

        def no():
            raise Reject("E03", line, col, "%s expected, found %s" % (say(t), say(typeof(v))))
        if isinstance(t, tuple) and t[0] == "opt":
            if isinstance(v, OptV):
                return OptV(v.some, self.conv(v.v, t[1], line, col, node), t[1]) if v.some else OptV(False, None, t[1])
            return OptV(True, self.conv(v, t[1], line, col, node), t[1])
        if isinstance(t, tuple) and t[0] == "res":
            if isinstance(v, ResV):
                if v.ok:
                    return ResV(True, self.conv(v.v, t[1], line, col, node), (t[1], t[2]))
                return ResV(False, self.conv_err(v.v, t[2], line, col), (t[1], t[2]))
            if t[1] == "unit" and node is not None and not isinstance(v, (EnumV, StructV, ErrorV)):      # 1.3: a last value that nobody wants
                return ResV(True, UNIT, (t[1], t[2]))
            return ResV(True, self.conv(v, t[1], line, col, node), (t[1], t[2]))
        if t == "unit":
            return v if isinstance(v, TupV) and not v.items else no()
        if t in INTS:
            if isinstance(v, Char):
                if v.lit and t == "u8" and v.c < 128:
                    return Int(v.c, "u8")
                if t in ("int", "u64", "u32"):
                    return Int(v.c, t)
                return no()
            if not isinstance(v, Int):
                return no()
            if v.t == "lit":
                if not fits(v.v, t):
                    raise Reject("E03", line, col, "the constant %d does not fit into %s" % (v.v, t))
                return Int(v.v, t)
            if v.t == t:
                return v
            if self.widens(v.t, t):
                return Int(v.v, t)
            if v.t == "int" and t != "u64":
                if not fits(v.v, t):
                    raise Trap(6, line, "%d does not fit into %s" % (v.v, t))
                return Int(v.v, t)
            self.repaired(line, col, "write %s(x)" % t)
            if not fits(v.v, t):
                raise Trap(6, line, "%d does not fit into %s" % (v.v, t))
            return Int(v.v, t)
        if t in FLOATS:
            if isinstance(v, Int):
                if node is not None and self.is_quotient(node):
                    raise Reject("E03", line, col, "integer division; write f64(a) / b")
                return Flt(int_to_float(v.v, t), t)
            if not isinstance(v, Flt):
                return no()
            if v.t == "flit":
                self.meet(v, t)
                return Flt(fround(v.v, t), t)
            if v.t == t:
                return v
            if t == "f64" or t == "f32" and v.t in ("f16", "bf16"):
                return Flt(v.v, t)
            if t == "f32":
                self.repaired(line, col, "write f32(x)")
                return Flt(fround(v.v, t), t)
            return no()
        if t == "bool":
            return v if v is True or v is False else no()
        if t == "char":
            return Char(v.c) if isinstance(v, Char) else no()
        if t in ("str", "String"):
            if isinstance(v, Char):                               # 2.2: a char is accepted where a str is wanted
                return Str(chr(v.c), t)
            return Str(v.b, t) if isinstance(v, Str) else no()
        if t == "Error":
            return v if isinstance(v, ErrorV) else no()
        if t == "Json":
            return v if isinstance(v, JsonV) else self.lib.to_json(v, line, col)
        if t == "Duration":
            return v if isinstance(v, DurV) else no()
        if t in PLAIN_NAMES:
            return v
        if self.is_json(t):
            return v if isinstance(v, StructV) and v.d is t[1] else self.library_json(v, t[1], line)
        if isinstance(t, tuple):
            k = t[0]
            if k == "Shape":
                d = t[1]
                return self.conv(v, ("arr", "int", ("num", len(d))) if isinstance(d, tuple) and d[:1] != ("par",) else ("run", "int"), line, col, node)
            if k in ("run", "arr", "List", "mrun"):
                if isinstance(v, IterV) and k != "arr":
                    self.repaired(line, col, "write .collect()")
                    v = self.lib.gather(self.lib.iterate(v, line), "List", line)
                if isinstance(v, Str) and k == "run" and t[1] in ("u8", None):
                    return ListV([Int(b, "u8") for b in v.b], "u8", "run")
                if isinstance(v, TensorV) and len(v.shape) == 1:   # 2.6: a tensor of one dimension is a run
                    v = ListV(v.items, v.t, "run")
                if not isinstance(v, ListV):
                    return no()
                if k == "arr" and isinstance(t[2], tuple) and t[2][0] == "num" and t[2][1] != len(v.items):
                    if v.k == "arr" or v.lit and v.k == "arr":
                        raise Reject("E03", line, col, "%d elements expected, found %d" % (t[2][1], len(v.items)))
                    raise Trap(10, line, "%d elements expected, found %d" % (t[2][1], len(v.items)))
                have = typeof(v)[1] if not v.lit and len(v.items) and v.items[0].__class__ is not Open else None
                if have != t[1] and (have in INTS or have in FLOATS) and (t[1] in INTS or t[1] in FLOATS):
                    return no()                                   # 2.6: conversions look at the value, never at its parts
                if v.t == t[1] and not v.lit and t[1] in PRIMS:                # plain elements that have the type already
                    return ListV(list(v.items), t[1], "run" if k == "mrun" else k)
                return ListV([self.conv(x, t[1], line, col) for x in v.items], t[1], "run" if k == "mrun" else k)
            if k == "tup":
                if not isinstance(v, TupV) or len(v.items) != len(t[1]):
                    return no()
                return TupV([self.conv(x, u, line, col) for x, u in zip(v.items, t[1])])
            if k == "adt":
                if t[1].name == "Template" and t[1].mod.name == "(library)" and isinstance(v, Str):
                    raise Reject("E03", line, col, "a Template is written in place, so that no text of a user becomes SQL")
                if isinstance(v, (StructV, EnumV)) and v.d is t[1]:
                    if not self.same(tuple(v.targs), t[2]):
                        return no()
                    v2 = copyv(v)
                    v2.targs = tuple(b if a is None else a for a, b in zip(v.targs, t[2]))
                    return v2
                return no()
            if k in ("fn", "dfn"):
                if isinstance(v, (Clos, FnRef, PyFn)):
                    have = len(v.node.params) if isinstance(v, Clos) else len(v.d.params) if isinstance(v, FnRef) and v.d.slf is None else None
                    if have is not None and t[1] is not None and have != len(t[1]):
                        raise Reject("E03", line, col, "a function with %d parameters expected, found one with %d" % (len(t[1]), have))
                    if k == "dfn":
                        self.stored(v, line, col)
                    return v
                return no()
            if k == "dyn":
                if not self.has_trait(typeof(v), t[1]):
                    return no()
                return self.settle(v, line)
            if k in ("Map", "SortedMap"):
                if isinstance(v, MapV) and v.k == k:
                    return MapV({h: [self.conv(p[0], t[1], line, col), self.conv(p[1], t[2], line, col)] for h, p in v.d.items()}, t[1], t[2], k)
                return no()
            if k in ("Set", "SortedSet"):
                if isinstance(v, SetV) and v.k == k:
                    return SetV({h: self.conv(x, t[1], line, col) for h, x in v.d.items()}, t[1], k)
                return no()
            if k == "Deque":
                return DequeV([self.conv(x, t[1], line, col) for x in v.items], t[1]) if isinstance(v, DequeV) else no()
            if k in ("MinHeap", "MaxHeap"):
                return HeapV([self.conv(x, t[1], line, col) for x in v.items], t[1], k) if isinstance(v, HeapV) and v.order == k else no()
            if k == "Reverse":
                return v
            if k == "Pool":
                return PoolV([[g, None if x is None else self.conv(x, t[1], line, col)] for g, x in v.slots], t[1], v.free) if isinstance(v, PoolV) else no()
            if k == "Tensor":
                if isinstance(v, ListV):                          # 2.6: a run is a tensor of one dimension
                    v = TensorV((len(v.items),), v.items, v.t if v.t is not None else t[1])
                if not isinstance(v, TensorV):
                    return no()
                dims = t[2]
                if not isinstance(dims, tuple) or dims[:1] == ("par",):          # a shape of any rank
                    return v
                if len(dims) != len(v.shape):
                    if v.computed:
                        raise Trap(10, line, "%d dimensions expected, found %d" % (len(dims), len(v.shape)))
                    raise Reject("E03", line, col, "%d dimensions expected, found %d" % (len(dims), len(v.shape)))
                for d, s in zip(dims, v.shape):
                    if d is not None and d[0] == "num" and d[1] != s:
                        raise Trap(10, line, "shape %s expected, found %s" % (dims, list(v.shape)))
                return v
            if k == "Handle":
                return v if isinstance(v, HandleV) else no()
            if k == "simd":
                return v if isinstance(v, SimdV) else no()
            if k == "Range":
                return v if isinstance(v, RangeV) else no()
            if isinstance(v, Shared) and v.k == k:
                return v
        return no()

    def conv_err(self, v, t, line, col):
        """`?` converts E1 to E2 when impl From<E1> for E2 exists or E2 is Error (4.1)."""
        if t == "Error":
            if isinstance(v, ErrorV):
                return v
            if isinstance(v, Str):
                return ErrorV(v.s, unsure=("kind",))
            return ErrorV("an error of type %s" % say(typeof(v)), "Other", v, ("text", "kind"))
        if t is None or self.same(typeof(v), t):
            return self.conv(v, t, line, col)
        f = self.from_impl(t, v)
        if f:
            return self.call_fn(f[0], [v], line, sub=f[1], selft=t)
        return self.conv(v, t, line, col)

    def from_impl(self, t, v):
        for im, sub in self.impls_for(t):
            if im.trait is not None and im.trait.path[-1] == "From" and im.trait.args:
                a = self.ty(im.trait.args[0], Frame(None, im.mod, sub, t))
                if self.same(a, typeof(v)) or a == "str" and isinstance(v, Str):
                    for f in im.fns:
                        if f.name == "from":
                            return f, sub
        return None

    def settle(self, v, line):
        """Constants that wait for a type get int and f64."""
        if isinstance(v, Int) and v.t == "lit":
            if not fits(v.v, "int"):
                raise Reject("E03", line, 0, "the constant %d does not fit into int" % v.v)
            return Int(v.v, "int")
        if isinstance(v, Flt) and v.t == "flit":
            return real(v) if v.__class__ is Open else Flt(v.v, "f64")
        if isinstance(v, Char) and v.lit:
            return Char(v.c)
        if isinstance(v, TupV) and v.items:
            return TupV([self.settle(x, line) for x in v.items])
        if isinstance(v, OptV) and v.some:
            return OptV(True, self.settle(v.v, line), v.t)
        if isinstance(v, ResV):
            return ResV(v.ok, self.settle(v.v, line), v.t)
        if isinstance(v, ListV) and v.lit:
            items = [self.settle(x, line) for x in v.items]
            if any(isinstance(x, Flt) for x in items) and any(isinstance(x, Int) for x in items):
                items = [self.conv(x, "f64", line) for x in items]
            for x in items[1:]:
                if not self.same(typeof(items[0]), typeof(x)):
                    if isinstance(items[0], OptV) or isinstance(x, OptV):
                        raise Ask(line, "a list of plain values and options without a wanted type")
                    raise Reject("E03", line, 0, "elements of different types")
            return ListV(items, v.t or (typeof(items[0]) if items else None), v.k, v.lit)
        return v

    def undecided(self, v, old, kind=None):
        """2.6 rule 3 and 4: v is the settled value of `old`; its float constants are floats of a type that is still open."""
        if isinstance(old, Flt) and old.t == "flit":
            return v if old.__class__ is Open else Open(old.v, kind)
        if isinstance(old, ListV) and old.lit and isinstance(v, ListV) and v.items and old.t is None:
            k = kind or Kind()
            if all(isinstance(x, Flt) and x.t == "f64" for x in v.items) and not any(isinstance(y, Flt) and y.t != "flit" for y in old.items):
                return ListV([x if x.__class__ is Open else Open(x.v, k) for x in v.items], None, v.k, v.lit)
            if all(isinstance(x, ListV) for x in v.items):
                return ListV([self.undecided(x, y, k) for x, y in zip(v.items, old.items)], None, v.k, v.lit)
        if isinstance(old, TupV) and isinstance(v, TupV) and old.items:
            return TupV([self.undecided(x, y) for x, y in zip(v.items, old.items)])
        if isinstance(old, OptV) and old.some and old.t is None:
            return OptV(True, self.undecided(v.v, old.v), v.t)
        return v

    def rows(self, v):
        """2.2: rows of a literal under mut are arrays when their length is a constant, otherwise lists that can grow."""
        if isinstance(v, ListV) and v.lit:
            for x in v.items:
                if isinstance(x, ListV) and x.lit:
                    self.rows(x)
                    if x.k == "run" or not x.items:
                        x.k = "List"
            if v.items and isinstance(v.items[0], ListV) and any(x.k == "List" for x in v.items):
                for x in v.items:
                    x.k = "List"
        return v

    def meet(self, a, t):
        """An open float meets a float of type t."""
        if a.__class__ is Open and t in FLOATS and a.kind.t is None:
            a.kind.t = "f32" if t in ("f16", "bf16") else t
            if a.kind.seen and a.kind.t != "f64":
                self.ask(0, "a float was printed or compared before the model knew its type (the model decides it too late)")

    # ---- the common type (2.6)
    def kind_of(self, v):
        """The type of a value, "lit" and "flit" for constants."""
        if isinstance(v, (Int, Flt)) and v.t in ("lit", "flit") and v.__class__ is not Open:
            return v.t
        return typeof(v)

    def join(self, a, b, line=0, col=0):
        """The common type of two types, None when there is none."""
        if a is None or a == "never" or a == b:
            return b
        if b is None or b == "never":
            return a
        num = lambda t: t in INTS or t in FLOATS or t in ("lit", "flit")
        if num(a) and num(b):
            fa, fb = a in FLOATS or a == "flit", b in FLOATS or b == "flit"
            if fa and fb:
                if a == "flit" or b == "flit":
                    return b if a == "flit" else a
                return "f64" if "f64" in (a, b) else "f32"
            if fa or fb:
                f, o = (a, b) if fa else (b, a)
                return "f64" if f == "flit" and o != "lit" else f
            if a == "lit" or b == "lit":
                return b if a == "lit" else a
            if self.widens(a, b) or self.widens(b, a):
                return b if self.widens(a, b) else a
            if "u64" in (a, b):
                raise Reject("E03", line, col, "%s with %s; write int(x) or u64(y)" % (a, b))
            return "int"
        if a in ("str", "String") and b in ("str", "String"):
            return "str"
        if isinstance(a, tuple) and isinstance(b, tuple):
            if a[0] in ("run", "List", "arr", "mrun") and b[0] in ("run", "List", "arr", "mrun"):
                if self.same(a[1], b[1]):
                    t = b[1] if a[1] is None else a[1]
                    return (a[0], t) + a[2:] if a[0] == b[0] and a[2:] == b[2:] else ("run", t)
                return None
            if self.same(a, b):
                return self.filled(a, b)
        for x, y in ((a, b), (b, a)):
            if isinstance(x, tuple) and x[0] == "opt" and not (isinstance(y, tuple) and y[0] == "opt"):
                t = self.join(x[1], y, line, col) if x[1] is None or y in ("lit", "flit") or self.same(x[1], y) else None
                return t and ("opt", {"lit": "int", "flit": "f64"}.get(t, t) if isinstance(t, str) else t)
        return None

    def filled(self, a, b):
        """a with what b knows better; the two are equal otherwise."""
        if a is None or b is None:
            return b if a is None else a
        if isinstance(a, tuple) and isinstance(b, tuple) and len(a) == len(b):
            return tuple(self.filled(x, y) for x, y in zip(a, b))
        return a

    def common(self, kinds, line, col=0):
        """From left to right; a Reject when two have none."""
        t = None
        for k in kinds:
            u = self.join(t, k, line, col)
            if u is None and k is not None:
                raise Reject("E03", line, col, "no common type of %s and %s" % (say(t), say(k)))
            t = u
        return t

    def as_common(self, x, t, line, col=0):
        if t == "lit" or t is None:
            return x
        if t == "flit":
            return Flt(float(x.v), "flit") if isinstance(x, Int) else x
        return self.conv(x, t, line, col)

    def guess(self, n, env):
        """The type of an expression that does not run, as far as the text says it; None: unknown."""
        while n.k in ("paren", "do"):
            n = n.e
        k = n.k
        if k == "int":
            return "lit"
        if k == "float":
            return "flit"
        if k in ("return", "break", "continue"):
            return "never"
        if k == "none":
            return ("opt", None)
        if k == "block":
            return "unit" if not n.stmts else self.guess(n.stmts[-1], env) if n.stmts[-1].k in ("do", "return", "break", "continue") else "unit"
        if k == "if" and n.b is not None:
            return self.join(self.guess(n.a, env), self.guess(n.b, env))
        if k == "call" and n.f.k == "name" and env.find(n.f.name) is None:
            ds = [d for d in self.names.get(n.f.name, []) if not isinstance(d, tuple)]
            if n.f.name in ("panic", "todo", "unreachable", "exit") and not ds:
                return "never"
            if n.f.name == "Some" and len(n.args) == 1:
                t = self.guess(n.args[0].e, env)
                return ("opt", {"lit": "int", "flit": "f64"}.get(t, t) if isinstance(t, str) else t)
            if n.f.name in PRIMS:
                return n.f.name
            if len(ds) == 1 and ds[0].k == "fn":
                d = ds[0]
                return self.ty(d.ret, Frame(None, d.mod, {})) if d.ret is not None and not d.gens else None if d.gens else "unit"
        for x in walk(n):                                         # everything else is computed when that is cheap and changes nothing
            if x.k in ("loop", "for", "while", "closure", "attempt", "spawn", "scope", "return", "break", "continue", "try", "assign", "mut", "region") or \
                    x.k == "call" and (x.f.k == "name" and not x.f.name[:1].isupper() and x.f.name not in PRIMS and x.f.name not in ("min", "max") or x.f.k not in ("name", "field")):
                return None
        if self.noisy(n) or any(x.k == "call" and x.f.k == "field" and self.fns_named(x.f.name) for x in walk(n)):
            return None
        steps, asks = self.steps, list(self.asks)
        try:
            return self.kind_of(self.ev(n, env))
        except (Reject, Trap, Ask, KeyError, AttributeError, TypeError, ValueError):
            return None
        finally:
            self.steps, self.asks = steps, asks

    @staticmethod
    def known(want):
        """A type parameter that waits for this value wants nothing yet: the branches get their common type first."""
        return None if isinstance(want, tuple) and want[:1] == ("par",) else want

    def joined(self, n, r, others, env):
        """The value r of one branch of n in the common type of all branches (2.6)."""
        if r is UNIT or r.__class__ not in (Int, Flt, Open, OptV, Str, ListV) and not self.odd_branches(others) or n.__dict__.get("plain"):
            return r
        t = self.kind_of(r)
        ks = [self.guess(o, env) for o in others]
        if all(k in (None, "never") or k == t for k in ks):
            if not env.fr.tenv and None not in ks:
                n.plain = True                                    # nothing to do in later rounds either
            return r
        try:
            u = self.common([t] + ks, n.line, n.col)
        except Reject:
            if "unit" in ks or t == "unit":                       # a value that nobody uses (1.3)
                return r
            raise
        return self.as_common(r, u, n.line, n.col)

    def odd_branches(self, others):
        return any(o.k == "none" for o in others)

    def is_quotient(self, n):
        while n.k == "paren":
            n = n.e
        if n.k == "un":
            return self.is_quotient(n.e)
        return n.k == "bin" and n.op == "/"

    def cond(self, n, env):
        """A condition; `let` parts bind names in env."""
        if n.k == "cond":
            return all(self.cond(p, env) for p in n.parts)
        if n.k == "letcond" and n.value.k == "mut":               # second names for the parts of the place (1.5)
            p = self.place(n.value.place, env)
            self.need_mut(p, n.value)
            return self.pat_mut(n.pat, p, env)
        if n.k == "letcond":
            v = self.ev(n.value, env)
            return self.pat(n.pat, copyv(v), env)
        v = self.ev(n, env, "bool")
        if v is not True and v is not False:
            raise Reject("E03", n.line, n.col, "bool expected, found %s" % say(typeof(v)))
        return v

    # ---- running
    def run(self, tests=False):
        """Returns the status."""
        self.tenv0 = Frame(None, self.root, {})
        genv = Env(None, self.tenv0)
        self.genv = genv
        for m in self.mods.values():
            for d in m.decls.values():
                if d.k in ("const", "static"):
                    self.const(d)
        if tests:
            bad = 0
            for m in self.mods.values() if tests is True else [self.mods[tests]]:          # all modules, or the one of this name
                for d in m.ast.items:
                    if d.k == "test":
                        if d.params:
                            bad += self.property_test(d, m)
                            continue
                        d.fns, d.ret = [], None
                        try:
                            self.block(d.body, Env(None, Frame(None, m, {})))
                        except Trap as e:
                            bad += 1
                            self.err.append("test %s failed: line %d: %s" % (d.name, e.line, e.msg))
            return 1 if bad else 0
        try:
            r, plain = UNIT, True
            if self.root.ast.stmts:
                if "main" in self.root.decls:
                    self.ask(1, "statements at top level and fn main in one file")
                b = N("block", self.root.ast, stmts=self.root.ast.stmts)
                self.tenv0.ret = ("res", "unit", "Error")
                r = self.block(b, genv)
            elif "main" in self.root.decls:
                r = self.call_fn(self.root.decls["main"], [], 0)
        except Return as e:
            r = e.v
        except Exit as e:
            return e.status
        if isinstance(r, ResV) and not r.ok:
            self.err.append("error: " + (r.v.text if isinstance(r.v, ErrorV) else self.text(r.v, 0)))
            return 1
        r = r.v if isinstance(r, ResV) else r
        return r.v if isinstance(r, Int) and not self.root.ast.stmts else 0

    def property_test(self, d, mod, rounds=64):
        """7.3: the block with many inputs. Fewer than the 256 of the specification, and other ones: a failure is a failure all the same."""
        import random
        rng = random.Random(1)
        for i in range(rounds):
            fr = Frame(None, mod, {})
            e, vs = Env(None, fr), []
            for p in d.params:
                vs.append(self.lib.any_value(self.ty(p.ty, fr), rng, 1 + i // 4, d.line))
                e.bind(p.name, copyv(vs[-1]))
            try:
                self.block(d.body, e)
            except Trap as x:
                self.err.append("test %s failed: line %d: %s for %s" % (d.name, x.line, x.msg, ", ".join(self.text(v, d.line, True) for v in vs)))
                return 1
        return 0

    def const(self, d):
        if d.cell is None:
            if getattr(d, "busy", False):
                raise Reject("E02", d.line, d.col, "the constant %s needs itself" % d.name)
            d.busy = True
            fr = Frame(None, d.mod, {})
            t = self.ty(d.ty, fr) if d.ty else None
            try:
                v = self.ev(d.value, Env(None, fr), t)
                if t is not None or not (isinstance(v, (Int, Flt)) and v.t in ("lit", "flit")):
                    v = self.conv(v, t, d.line, d.col, d.value)
            except Trap as e:
                raise Reject("E0", d.line, d.col, "while computing %s: %s" % (d.name, e.msg))
            if d.k == "static" and not isinstance(v, Shared):
                raise Reject("E0", d.line, d.col, "a static holds a Mutex, Atomic, Once or Channel")
            d.cell = Cell(d.name, v)
        return d.cell

    def tick(self, line):
        self.steps += 1
        if self.steps > 20000000:
            raise Exception("the model gives up: too many steps near line %d" % line)

    # ---- statements
    def block(self, n, env, want=None):
        env = Env(env)
        defers = []
        r = UNIT
        try:
            for s in n.stmts:                                     # 1.3: a function inside of a body is known in the whole body
                if s.k == "fn":
                    if not hasattr(s, "mod"):
                        s.mod = env.fr.mod
                        s.beside = [q for q in n.stmts if q.k == "fn"] + list(getattr(env.fr.fn, "beside", ()))
                    env.bind(s.name, FnRef(s, {}))
            for i, s in enumerate(n.stmts):
                last = i == len(n.stmts) - 1
                if s.k == "fn":
                    continue
                if s.k == "defer":
                    self.ask(s.line, "when defer runs")
                    defers.append((s.e, env))
                    continue
                if last and s.k == "do":
                    if want is None and self.dropped(n, env):
                        v = self.ev(s.e, env)
                        self.unused(s.e, v, env)
                        continue
                    if env.fr.gives and n is env.fr.fn.body and s.e.k in ("name", "field", "tupat", "index", "call", "paren"):
                        p = self.place(s.e, env)                  # a function with the result `mut T` ends with a place
                        self.need_mut(p, s.e)
                        return PlaceV(p)
                    r = self.ev(s.e, env, want)
                    if want is not None:
                        r = self.conv(r, want, s.line, s.col, s.e)
                    r = copyv(r)
                elif last and s.k in ("loop", "return", "break", "continue"):
                    r = self.ev(s, env, want)
                else:
                    self.stmt(s, env)
            return r
        finally:
            for e, v in reversed(defers):
                if e.k == "block":
                    self.block(e, v)
                else:
                    self.stmt(e, v)

    def dropped(self, n, env):
        """Is n the body of a function without a result?"""
        fn = env.fr.fn
        return fn is not None and fn.k == "fn" and fn.ret is None and fn.body is n

    def stmt(self, s, env):
        self.tick(s.line)
        k = s.k
        if k == "do":
            v = self.ev(s.e, env)
            self.unused(s.e, v, env)
        elif k == "let":
            self.let(s, env)
        elif k == "assign":
            self.assign(s, env)
        elif k == "assert":
            if any(x.k == "quant" and any(v[1] is None for v in x.vars) for x in walk(s.cond)) and not s.exhaust:
                raise Reject("E0", s.line, s.col, "all values of a type only with by exhaust")
            if s.exhaust:
                if not self.cond(s.cond, env):
                    raise Reject("E06", s.line, s.col, "a case fails")
                return
            if not self.cond(s.cond, env):
                m = self.text(self.ev(s.msg, env), s.line) if s.msg else "assertion failed"
                raise Trap(7, s.line, m)
        elif k == "for":
            self.for_(s, env)
        elif k == "while":
            self.while_(s, env)
        elif k == "tlet":
            env.bind(s.name, self.lib.tensor_let(s, env))
        else:
            self.ev(s, env)

    def unused(self, e, v, env):
        """1.3: a `T ! E` nobody uses is an error, and so is the result of a call or comparison that changes nothing."""
        while e.k == "paren":
            e = e.e
        if isinstance(v, ResV):
            raise Reject("E0", e.line, e.col, "the result is not used; write ? or .ignore()")
        compared = e.k in ("chain", "is") or e.k == "bin" and e.op in ("==", "!=", "<", "<=", ">", ">=")
        if (compared or e.k == "call" and not (isinstance(v, TupV) and not v.items)) and not self.impure(e, env):
            raise Reject("E0", e.line, e.col, "the value is not used, and the expression changes nothing")
        if e.k in ("bin", "un", "name", "int", "str", "fstr", "list", "tuple", "index", "field") and v is not UNIT and not self.impure(e, env):
            self.ask(e.line, "an unused value that is neither a call nor a comparison")
        if isinstance(v, IterV):
            raise Reject("E0", e.line, e.col, "a chain that nobody reads does nothing")

    SHARED = {"with", "lock", "send", "try_send", "recv", "try_recv", "store", "fetch_add", "fetch_sub", "fetch_max", "fetch_min", "compare_exchange"}
    EFFECTS = SHARED | {"for_each", "close", "cancel", "next", "set", "swap", "ignore", "unwrap", "expect", "reset"}
    OUTER = {"fs", "time", "net", "proc", "log", "env", "term", "entropy", "sync", "task"}

    def impure(self, n, env, deep=0):
        """Does the expression change something or have an effect? By the text, not by what happens in this run."""
        for x in walk(n):
            if x.k in ("assign", "mut", "spawn", "try", "return", "break", "continue"):
                return True
            if x.k == "call" and x.f.k == "name":
                nm = x.f.name
                if nm in ("print", "eprint", "panic", "todo", "unreachable", "swap", "exit"):
                    return True
                d = None if env is not None and env.find(nm) else self.names.get(nm)
                if env is not None and env.find(nm):
                    return True
                if d and d[0].k == "fn" and self.impure_fn(d[0]):
                    return True
            if x.k == "call" and x.f.k == "field":
                if x.f.name in self.CHANGES or x.f.name in self.EFFECTS or x.f.name in ("join", "wait") and not x.args:
                    return True
                if x.f.e.k == "name" and x.f.e.name in self.OUTER:
                    return True
                for im in self.impls:
                    for f in im.fns:
                        if f.name == x.f.name and self.impure_fn(f):
                            return True
                for l in self.names.values():
                    for d in l:
                        for f in getattr(d, "fns", []) if not isinstance(d, tuple) else []:
                            if f.name == x.f.name and self.impure_fn(f):
                                return True
        return False

    def impure_fn(self, d):
        if not hasattr(d, "imp"):
            d.imp = False
            d.imp = d.slf == "mut" or any(p.mut or p.ty.k == "tmut" for p in d.params) or \
                any(x.k == "call" and x.f.k == "name" and (x.f.name in ("print", "eprint") or any(q.k == "fn" and self.impure_fn(q) for q in self.names.get(x.f.name, [])))
                    or x.k == "call" and x.f.k == "field" and (x.f.e.k == "name" and x.f.e.name in self.OUTER or x.f.name in self.SHARED
                                                               or x.f.name == "add" and root(x.f.e) and root(x.f.e)[0].isupper())
                    for x in walk(d.body))
        return d.imp

    def clause_ok(self, c, e, env=None):
        """4.2: a clause may call every function that has no effects and changes nothing."""
        for x in walk(e):
            if x.k in ("assign", "mut") or x.k == "call" and x.f.k == "name" and x.f.name in ("print", "eprint") or \
                    x.k == "call" and x.f.k == "field" and x.f.name in self.CHANGES:
                raise Reject("E06", c.line, c.col, "a clause changes nothing and has no effects")
            if x.k == "call":
                nm = x.f.name if x.f.k in ("name", "field") else None
                for d in ([q for q in self.names.get(nm, []) if not isinstance(q, tuple) and q.k == "fn"] if x.f.k == "name" else
                          [f for im in self.impls for f in im.fns if f.name == nm]):
                    if self.impure_fn(d):
                        raise Reject("E06", x.line, x.col, "%s changes something or has an effect" % nm)

    def cheap(self, e):
        """4.3: a requires without forall, exists and loops is tested in every build."""
        for x in walk(e):
            if x.k in ("quant", "for", "while", "loop"):
                return False
            if x.k == "call" and x.f.k in ("name", "field"):
                for d in [q for q in self.names.get(x.f.name, []) if not isinstance(q, tuple) and q.k == "fn"] + \
                        [f for im in self.impls for f in im.fns if f.name == x.f.name]:
                    if any(y.k in ("for", "while", "loop") for y in walk(d.body)):
                        return False
        return True

    def let(self, s, env):
        fr = env.fr
        t = self.ty_in(s.ty, env) if s.ty else None
        s.pat.typed = t is not None
        if s.value is None:
            if s.pat.k != "pname":
                raise Reject("E01", s.line, s.col, "a value is missing")
            env.bind(s.pat.name, None, True).outer = t
            return
        # a second name for a place
        if s.value.k == "mut" and s.pat.k == "pname":
            p = self.place(s.value.place, env)
            self.need_mut(p, s.value)
            env.bind(s.pat.name, None, True, p)
            return
        if s.pat.k == "pname" and s.value.k == "call" and t is None and not s.mut:       # let p = f.at(mut x): a second name
            v = self.call(s.value, env, t)
            if isinstance(v, PlaceV):
                env.bind(s.pat.name, None, True, v.p)
                return
        else:
            v = self.ev(s.value, env, t)
        if t is not None:
            v = self.conv(v, t, s.value.line, s.value.col, s.value)
        elif isinstance(v, IterV) and v.impure:
            # 2.5: the elements are stored where the chain is declared when a closure has an effect or changes a variable
            if s.mut:
                self.ask(s.line, "a chain with effects that is moved by hand")
            v = ListV(list(self.lib.iterate(v, s.line)), None, "List")
        elif isinstance(v, TupV) and any(isinstance(x, PlaceV) or isinstance(x, ListV) and x.k == "mrun" for x in v.items) and s.pat.k == "ptup":
            for p, x in zip(s.pat.items, v.items):               # let (a, b) = xs.split_at(k), xs.pair_mut(i, j): two exclusive names (3.6)
                if p.k == "pname":
                    env.bind(p.name, *((None, True, x.p) if isinstance(x, PlaceV) else (x, True)))
                elif p.k != "pwild":
                    raise Ask(p.line, "a pattern inside of the pair")
            return
        elif s.pat.k == "pname" and s.pat.sub is None and not s.mut and isinstance(v, (Int, Flt)) and v.t in ("lit", "flit") and self.constant_node(s.value, env):
            env.bind(s.pat.name, v).const = True
            return
        else:
            v = self.rows(self.undecided(self.settle(v, s.line), v)) if s.mut else self.undecided(self.settle(v, s.line), v)
        v = copyv(v)
        if not self.pat(s.pat, v, env):
            if s.els is None:
                raise Reject("E03", s.pat.line, s.pat.col, "the pattern does not cover every value; write else { … }")
            self.block(s.els, env)
            raise Reject("E0", s.els.line, s.els.col, "the block behind else must leave")
        if s.els is None and not self.irrefutable(s.pat, v):
            raise Reject("E03", s.pat.line, s.pat.col, "the pattern does not cover every value; write else { … }")

    def irrefutable(self, p, v):
        if p.k == "pwild" or p.k == "pname" and p.sub is None and v.__class__ is not EnumV:
            return True
        k = (id(p), typeof(v))
        if k not in self.cache:
            self.cache[k] = not self.lib.missing([[p]], [k[1]])
        return self.cache[k]

    def need_mut(self, p, n):
        q, fr = p, None
        while hasattr(q, "base"):
            q = q.base
        fr = getattr(q, "fr", None)
        q = p
        while fr is not None and hasattr(q, "base"):
            if isinstance(q, FieldP):
                o = q.base.get()
                if isinstance(o, StructV) and o.d.invs:
                    own = getattr(fr.fn, "owner", None)
                    if own is None or own is not o.d and own.k != "impl" or own.mod is not o.d.mod:
                        raise Reject("E04", n.line, n.col, "%s has an invariant: its fields are changed by its own functions" % o.d.name)
            q = q.base
        c = p.cell()
        if c is not None and not c.mut:
            raise Reject("E04", n.line, n.col, "%s was declared with let and never changes; write mut %s" % (c.name, c.name))

    def assign(self, s, env):
        if id(s) in self.active:
            return self.accumulate(s, self.active[id(s)], env)
        pn = s.place
        while pn.k == "paren":
            pn = pn.e
        if pn.k == "tuple" and s.op == "=":                     # the right side first, then from left to right
            v = self.settle(self.own(s.value, env), s.line)
            if not isinstance(v, TupV) or len(v.items) != len(pn.items):
                raise Reject("E03", s.value.line, s.value.col, "%d values are wanted" % len(pn.items))
            for x, y in zip(pn.items, v.items):
                p = self.place(x, env, writing=True)
                self.need_mut(p, x)
                p.set(copyv(self.conv(y, self.slot_type(p, p.get()), s.line, s.col)))
            return
        if pn.k not in ("name", "field", "index", "tupat", "call"):
            raise Reject("E01", s.line, s.col, "this is not a place that can change")
        if pn.k == "name" and s.op == "=":
            c = env.find(pn.name)
            if c is not None and c.v is None and c.place is None:       # first value of `let x: T`
                t = c.outer
                c.v = copyv(self.conv(self.ev(s.value, env, t), t, s.value.line, s.value.col, s.value))
                return
        if pn.k == "index" and s.op == "=" and len(pn.idx) == 1:
            p = self.place(pn, env, writing=True)
            if isinstance(p, IdxP) and isinstance(p.idx[0], tuple) and p.idx[0][0] == "range" and isinstance(p.base.get(), ListV):
                o = p.base.get()                                  # 2.2: a part takes a run of the same length
                self.need_mut(p, pn)
                v = self.own(s.value, env, ("run", o.t if o.t is not None else typeof(o)[1]))
                w = p.get()
                if len(v.items) != len(w.items):
                    raise Trap(10, s.line, "%d elements stored in a part of %d" % (len(v.items), len(w.items)))
                self.lib.setall(w, v.items)
                return
        else:
            p = self.place(pn, env, writing=s.op == "=")
        self.need_mut(p, pn)
        if s.op == "=":
            old = None
            try:
                old = p.get()
            except (Trap, Reject, KeyError):
                pass
            t = self.slot_type(p, old)
            if real(old).__class__ is Open:                        # the value may decide the type of the variable
                v = self.ev(s.value, env)
                if isinstance(v, Flt) and v.t == "flit" or isinstance(v, Int):
                    p.set(v if v.__class__ is Open else Open(float(v.v), old.kind))
                    return
                self.meet(old, typeof(v))
                t = typeof(old)
            else:
                v = self.ev(s.value, env, t)
            p.set(copyv(self.conv(v, t, s.value.line, s.value.col, s.value)))
            return
        old = p.get()
        t = typeof(old)
        if s.op == "+=" and isinstance(old, Str):
            v = self.ev(s.value, env, "str")
            if not isinstance(v, (Str, Char)):
                raise Reject("E03", s.value.line, s.value.col, "a text is expected; write f\"{…}\"")
            v = self.conv(v, "str", s.line)
            if old.t != "String":
                raise Reject("E03", s.line, s.col, "a str does not grow; use a String")
            p.set(Str(p.get().b + v.b, "String"))
            return
        f = factors(s.value) if s.op in ("+=", "-=") else None
        r = None
        if f is not None:
            x, y, v = self.mul_parts(f, env, None)
            r = self.fuse(s.op[0], p.get(), v, x, y, False, s.line)
        else:
            v = self.ev(s.value, env, None)
        if s.op in ("<<=", ">>="):
            self.shift_constant(p.get(), s.value, env)
        if r is None:
            r = self.binop(s.op[:-1], p.get(), v, s.line, s.col, s.value)
        if old.__class__ is Open:
            if real(r).__class__ is Open:
                p.set(r)
                return
            t = typeof(old)
        p.set(copyv(self.conv(r, t, s.line, s.col)))

    # ---- what loops add up (6.1)
    def accumulate(self, s, a, env):
        f = factors(s.value) if a.kind == "+" and not a.whole else None
        x = y = None
        if f is not None:
            x, y, v = self.mul_parts(f, env, None)
        else:
            v = self.ev(s.value, env, None)
        if a.whole:
            if not isinstance(v, Int):
                v = self.conv(self.binop(s.op[:-1], Int(0, a.t), v, s.line, s.col, s.value), a.t, s.line, s.col)
            self.mixed(Int(0, a.t), v, s.op[:-1], s.line, s.col)
            return a.add(v.v, s.op == "-=")
        if not isinstance(v, (Int, Flt)):
            self.binop(s.op[:-1], Flt(0.0, a.t), v, s.line, s.col, s.value)
        if a.t == "flit":
            v = real(v)
            if isinstance(v, Flt) and v.t != "flit":
                self.meet(a.v0, v.t)
            if a.v0.kind.t is not None:
                a.t = a.v0.kind.t
                a.v0 = real(a.v0)
                f32 = lambda q: q if q is None else tuple(fround(z, a.t) for z in q) if isinstance(q, tuple) else fround(q, a.t)
                a.rounds, a.cur = [f32(q) for q in a.rounds], f32(a.cur)
        if a.t != "flit":
            self.conv(self.binop(s.op[:-1], Flt(0.0, a.t), v, s.line, s.col, s.value), a.t, s.line, s.col)

        def num(q):
            return int_to_float(q.v, a.t) if isinstance(q, Int) else fround(q.v, a.t)
        a.add(num(v), s.op == "-=", (num(x), num(y)) if isinstance(v, Flt) and f is not None else None)

    def constant_node(self, n, env):
        while n.k in ("paren", "un"):
            n = n.e
        if n.k == "bin":
            return self.constant_node(n.a, env) and self.constant_node(n.b, env)
        if n.k == "name" and env.find(n.name) is not None:
            return env.find(n.name).const
        if n.k == "name":
            d = next((q for q in self.names.get(n.name, []) if not isinstance(q, tuple)), None)
            return d is not None and d.k == "const"
        return n.k in ("int", "float")

    def candidates(self, s):
        """What the text of the loop s says: [(path, changes, + or *, a single product)], the names it declares."""
        if hasattr(s, "found"):
            return s.found
        groups, nested, hidden = {}, set(), set()
        for x in walk(s.body):
            if x.k == "assign":
                q = path_of(x.place)
                if q:
                    groups.setdefault(q, []).append(x)
            if x.k in ("for", "while", "loop"):
                nested |= {id(y) for y in walk(x.body)}
            if x.k in ("closure", "attempt", "spawn"):
                hidden |= {id(y) for y in walk(x)}
        declared = {x.name for x in walk([s.pat, s.body] if s.k == "for" else s.body) if x.k == "pname"}
        out = []
        for q, nodes in groups.items():
            ops = {x.op for x in nodes}
            kind = "+" if ops <= {"+=", "-="} else "*" if ops == {"*="} else None
            if kind is None or q[0] in declared or any(id(x) in hidden for x in nodes):
                continue
            touch = lambda what: any(u[:len(q)] == q or q[:len(u)] == u for u in paths(what, {id(x) for x in nodes}))
            if touch([s.body] + ([s.cond] if s.k == "while" else [])):
                continue
            single = kind == "+" and len(nodes) == 1 and id(nodes[0]) not in nested and factors(nodes[0].value) is not None
            read = next((y for c in s.inv + s.dec for y in walk(c) if y.k == "name" and y.name == q[0]), None) if touch([s.inv, s.dec]) else None
            out.append((q, nodes, kind, single, read))
        s.found = out, declared
        return s.found

    def begin(self, s, env, seq=True, k=None):
        """Finds the accumulators of the loop s; k: the counting variable. Integers in every loop; floats only in a `for`
        without `strict` that no break, return or ? leaves."""
        found, declared = self.candidates(s)
        if not found:
            return []
        floats = s.k == "for" and not s.strict and not leaves(s.body, me=s.label)
        out = []
        for q, nodes, kind, single, read in found:
            if env.find(q[0]) is None:
                continue
            try:
                p = self.place(nodes[0].place, env)
                self.need_mut(p, nodes[0].place)
                v0 = p.get()
            except (Reject, Trap):
                continue                                          # the statement itself will say it
            if not (isinstance(v0, Flt) and floats or isinstance(v0, Int) and kind == "+"):
                continue
            if read is not None and isinstance(v0, Flt):
                raise Reject("E0", read.line, read.col, "the sum of floats has no value inside of the loop; write strict for")
            up = self.active.get(id(nodes[0]))
            if up is not None and up.place.cell() is not p.cell():        # the function calls itself: the variable of another call
                up = None
            a = Acc(p, v0, kind, single, up, nodes[0].line)
            a.chain = not a.whole and (seq is False or is_chain(s.body, k, lambda x: x not in declared and self.around(env, x)))
            a.nodes, a.seq, a.read = nodes, seq, read is not None
            out.append(a)
        for a in out:
            a.saved = [self.active.get(id(x)) for x in a.nodes]
            for x in a.nodes:
                self.active[id(x)] = a
        return out

    def around(self, env, name):
        """Is the name a variable of a for, a closure or a definition?"""
        c = env.find(name)
        return c is not None and c.loop

    def leave(self, accs):
        for a in accs:
            for x, old in zip(a.nodes, a.saved):
                if old is None:
                    self.active.pop(id(x), None)
                else:
                    self.active[id(x)] = old

    def store(self, accs):
        """The loop has ended: the values of its rounds are added to the variables."""
        for a in accs:
            if a.whole:
                if a.up is not None:
                    a.up.total += a.total
                    continue
                r = a.v0.v + a.total
                if not fits(r, a.t):
                    raise Trap(6 if fits(r, "int") else 2, a.line, "the total %d does not fit into %s" % (r, a.t))
                a.place.set(Int(r, a.t))
                continue
            z = a.v0.v if a.up is None else -0.0 if a.kind == "+" else 1.0
            r = add_up(z, a.rounds, a.t, a.kind, a.chain)
            if a.seq is None and add_up(z, a.rounds, a.t, a.kind, True) != r:
                self.ask(a.line, "the order of a float sum over something that may be a Seq or an Iter")
            if a.up is not None:
                a.up.add(r)
            else:
                a.place.set(Flt(r, a.t) if a.t != "flit" else Open(r, a.v0.kind))

    def term_begin(self, s, accs=()):
        """An inner loop counts as one term of the round around it."""
        seen = []
        for x in walk(s.body) if self.active else ():
            a = self.active.get(id(x)) if x.k == "assign" else None
            if a is not None and not a.whole and a not in accs and a not in [b for b, _ in seen]:
                seen.append((a, a.cur))
                a.cur = None
        return seen

    def term_end(self, seen):
        for a, cur in seen:
            t, a.cur = a.cur, cur
            if t is not None:
                a.add(t)

    # ---- one rounding (2.1 rule 5)
    def mul_parts(self, n, env, want):
        w = self.under(want)
        w = w if w in FLOATS else None
        a = copyv(self.ev(n.a, env, w if self.lib.floaty(n.a) else None))
        b = copyv(self.ev(n.b, env, w if self.lib.floaty(n.b) else None))
        return a, b, self.binop("*", a, b, n.line, n.col, n.b, n.a)

    def fuse(self, o, c, p, x, y, left, line):
        """x * y (= p) beside + or - with c on the other side; None when this is no float arithmetic."""
        if isinstance(p, (SimdV, TensorV)) and isinstance(c, (type(p), Int, Flt)):
            n = len(p.items)
            if isinstance(c, TensorV) and c.shape != p.shape:
                return None
            cs, xs, ys = ([q] * n if isinstance(q, (Int, Flt)) else q.items for q in (c, x, y))
            out = [self.fuse(o, a, b, d, e, left, line) for a, b, d, e in zip(cs, p.items, xs, ys)]
            if any(q is None for q in out):
                return None
            t = typeof(out[0]) if out else p.t
            return TensorV(p.shape, out, t) if isinstance(p, TensorV) else SimdV(out, t)
        if isinstance(p, StructV) and isinstance(c, StructV):
            return self.fuse_struct(o, c, p, x, y, left, line)
        if not (isinstance(p, Flt) and isinstance(c, (Int, Flt)) and isinstance(x, (Int, Flt)) and isinstance(y, (Int, Flt))):
            return None
        t = self.float_type(p, c)
        p, c = real(p), real(c)
        u = "f64" if t == "flit" else t

        def num(q):
            return int_to_float(q.v, u) if isinstance(q, Int) else fround(q.v, u)
        a, b, d = num(x), num(y), num(c)
        if o == "-":
            a, d = (a, -d) if left else (-a, d)
        r = fma(a, b, d, u)
        if typeof(p) != u:
            q = fround(num(p) + d if left or o == "+" else d - num(p), u)
            if q != r:
                self.ask(line, "one rounding when product and sum have different types")
        return self.like(Flt(r, t), p, c, x, y)

    def field_by_field(self, o, a, b, d):
        """The method behind a `o` b when its body is one construction of the structure d and every field one `o`:
        {field: (part, part)}, a part = (parameter 0 or 1, field or None); None when anything else stands there."""
        fit = [x for x in self.lib.operators(typeof(a), OPTRAIT[o][0]) if self.same(x[2], typeof(b))]
        if len(fit) != 1 or d.invs:
            return None
        fn = fit[0][0].fns[0]
        if [q for q in fn.clauses if q.k != "where"] or fn.body.k != "block" or len(fn.body.stmts) != 1 or len(fn.params) != 1:
            return None
        e = fn.body.stmts[0]
        e = e.e if e.k == "do" else None
        if e is None or e.k != "call" or e.f.k != "name" or e.f.name != d.name or len(e.args) != len(d.fields):
            return None

        def part(n):
            f = None
            if n.k == "field":
                f, n = n.name, n.e
            return ({"self": 0, fn.params[0].name: 1}[n.name], f) if n.k == "name" and n.name in ("self", fn.params[0].name) else None
        out = {}
        for q, f in zip(e.args, d.fields):
            parts = [part(z) for z in (q.e.a, q.e.b)] if q.e.k == "bin" and q.e.op == o else [None]
            if q.spread or None in parts:
                return None
            name = q.name or f.name
            if name in out or o != "*" and parts != [(0, name), (1, name)]:
                return None
            out[name] = parts
        return out

    def fuse_struct(self, o, c, p, x, y, left, line):
        """The same for structures, field by field, when the text of both operators says so."""
        plus = self.field_by_field(o, p, c, p.d) if left else self.field_by_field(o, c, p, p.d)
        times = self.field_by_field("*", x, y, p.d)
        if plus is None or times is None or typeof(p) != typeof(c):
            return None
        out = {}
        for name, parts in times.items():
            u, v = ((x, y)[i] if f is None else (x, y)[i].f[f] for i, f in parts)
            r = self.fuse(o, c.f[name], p.f[name], u, v, left, line)
            if r is None:
                return None
            out[name] = r
        return StructV(p.d, p.targs, {f.name: out[f.name] for f in p.d.fields})

    def shift_constant(self, a, nb, env):
        """2.1 rule 3: a constant count outside of the type is an error."""
        if self.constant_node(nb, env) and isinstance(a, Int):
            c = self.ev(nb, env)
            t = "int" if a.t == "lit" else a.t
            if isinstance(c, Int) and not 0 <= c.v < INTS[t]:
                raise Reject("E03", nb.line, nb.col, "a shift by %d in %s; widen the left side first" % (c.v, t))

    def slot_type(self, p, old):
        """The declared type of a place, as far as the model knows it."""
        if isinstance(p, FieldP):
            o = p.base.get()
            if isinstance(o, StructV):
                for f in o.d.fields:
                    if f.name == p.name:
                        return self.ty(f.ty, Frame(None, o.d.mod, dict(zip([g.name for g in o.d.gens], o.targs)), typeof(o)))
        if isinstance(p, IdxP):
            o = p.base.get()
            if isinstance(o, ListV):
                return o.t if o.t is not None else typeof(old) if old is not None else None
            if isinstance(o, MapV):
                return o.vt
            if isinstance(o, (PoolV, TensorV, DequeV)):
                return o.t
        return typeof(old) if old is not None else None

    def pat(self, p, v, env):
        """Matches v, binds names; True when it fits."""
        k = p.k
        if k == "pwild":
            return True
        if k == "pname":
            x = None
            if isinstance(v, EnumV):
                x = next((q for q in v.d.variants if q.name == p.name), None)
            if x is not None and p.sub is None and not p.mut:
                if x.fields:
                    raise Reject("E03", p.line, p.col, "%s has fields; write %s(..)" % (p.name, p.name))
                return v.i == x.i
            if p.name[0].isupper() and p.sub is None:
                raise Reject("E02", p.line, p.col, "unknown variant %s" % p.name)
            if p.sub is not None and not self.pat(p.sub, v, env):
                return False
            v = self.settle(v, p.line)
            if p.mut and not getattr(p, "typed", False):        # 2.2: a mut variable that begins with a text or a run can grow
                if isinstance(v, Str):
                    v = Str(v.b, "String")
                elif isinstance(v, ListV):
                    v = ListV(v.items, v.t, "List")
            env.bind(p.name, v, p.mut)
            return True
        if k == "plit":
            e = p.e
            if e.k == "none":
                if not isinstance(v, OptV):
                    raise Reject("E03", p.line, p.col, "None is a pattern of an option, found %s" % say(typeof(v)))
                return not v.some
            w = self.ev(e, env, typeof(v) if not isinstance(v, OptV) else None)
            return self.eq(v, self.conv(w, typeof(v), p.line, p.col), p.line, p.col)
        if k == "prange":
            a, b = (x and self.conv(self.ev(x, env), typeof(v), p.line, p.col) for x in (p.a, p.b))
            c1, c2 = compare(a, v) if a else -1, compare(v, b) if b else -1
            return c1 is not None and c2 is not None and c1 <= 0 and (c2 <= 0 if p.incl else c2 < 0)
        if k == "ptup":
            if isinstance(v, TupV) and len(v.items) == len(p.items):
                return all([self.pat(q, x, env) for q, x in zip(p.items, v.items)])
            raise Reject("E03", p.line, p.col, "a tuple of %d parts does not fit %s" % (len(p.items), say(typeof(v))))
        if k == "prun":
            if not isinstance(v, ListV):
                raise Reject("E03", p.line, p.col, "a pattern of a run does not fit %s" % say(typeof(v)))
            n, a, b = len(v.items), len(p.front), len(p.back)
            if n < a + b or not p.dots and n != a:
                return False
            ok = all([self.pat(q, x, env) for q, x in zip(p.front, v.items)])
            ok = all([self.pat(q, x, env) for q, x in zip(p.back, v.items[n - b:])]) and ok
            if ok and p.rest:
                env.bind(p.rest, copyv(ListV(list(v.items[a:n - b]), v.t, "run")))
            return ok
        if k == "por":
            for q in p.items:
                if self.pat(q, v, env):
                    return True
            return False
        if k == "pctor":
            name = p.path[-1]
            if len(p.path) == 1 and name in ("Some", "Ok", "Err"):
                if name == "Some":
                    if not isinstance(v, OptV):
                        raise Reject("E03", p.line, p.col, "Some is a pattern of an option, found %s" % say(typeof(v)))
                    ok, inner = v.some, v.v
                else:
                    if not isinstance(v, ResV):
                        raise Reject("E03", p.line, p.col, "%s is a pattern of a result, found %s" % (name, say(typeof(v))))
                    ok, inner = v.ok == (name == "Ok"), v.v
                if p.dots:
                    return ok
                if not p.items or len(p.items) != 1:
                    raise Reject("E03", p.line, p.col, "%s holds one value" % name)
                return ok and self.pat(p.items[0][1], inner, env)
            if isinstance(v, ErrorV) and name == "Error":             # 4.1: a structure with text, kind and cause
                for j, (nm, q) in enumerate(p.items or []):
                    if nm is None and j > 2 or nm is not None and nm not in ("text", "kind", "cause"):
                        raise Reject("E02", p.line, p.col, "Error has no field %s" % (nm or j))
                    if not self.pat(q, self.getfield(v, nm or ("text", "kind", "cause")[j], p.line), env):
                        return False
                return True
            if isinstance(v, StructV):
                if name not in (v.d.name, "Self"):
                    raise Reject("E03", p.line, p.col, "%s does not fit %s" % (name, v.d.name))
                fs = v.d.fields
                vals = [v.f[f.name] for f in fs]
            elif isinstance(v, EnumV):
                x = next((q for q in v.d.variants if q.name == name), None)
                if x is None or len(p.path) > 1 and p.path[-2] not in (v.d.name, "Self"):
                    raise Reject("E02", p.line, p.col, "%s has no variant %s" % (v.d.name, ".".join(p.path)))
                fs, vals = x.fields, v.p
                if p.items is None and fs:
                    raise Reject("E03", p.line, p.col, "%s has fields; write %s(..)" % (name, name))
            else:
                raise Reject("E03", p.line, p.col, "%s does not fit %s" % (name, say(typeof(v))))
            hit = not isinstance(v, EnumV) or v.i == x.i
            seen = set()
            for j, (nm, q) in enumerate(p.items or []):
                i = j
                if nm is not None:
                    i = next((a for a, f in enumerate(fs) if f.name == nm), None)
                if i is None or i >= len(fs):
                    raise Reject("E03", q.line, q.col, "%s has no such field" % name)
                seen.add(i)
                if hit and not self.pat(q, vals[i], env):
                    hit = False
            if len(seen) < len(fs) and not p.dots:
                raise Reject("E03", p.line, p.col, "the pattern leaves out fields; write ..")
            return hit
        raise Exception("pattern " + k)

    def pat_mut(self, p, place, env):
        """A pattern over a place: when it fits, its names are second names for the parts."""
        if not self.pat(p, copyv(place.get()), Env(env)):
            return False
        self.name_parts(p, place, env)
        return True

    def name_parts(self, p, place, env):
        if isinstance(place, tuple):                              # parts of an element of a chain behind mut
            if p.k == "ptup" and len(p.items) == len(place):
                for q, x in zip(p.items, place):
                    self.name_parts(q, x, env)
            elif p.k == "pname":
                raise Reject("E03", p.line, p.col, "write (i, x): the positions are values, the elements places")
            return
        if not isinstance(place, Place):                          # a position, a key: a value
            self.pat(p, copyv(place), env)
            return
        v = place.get()
        if p.k == "por":
            p = next(q for q in p.items if self.pat(q, copyv(v), Env(env)))
        if p.k == "pname":
            if not (isinstance(v, EnumV) and any(x.name == p.name for x in v.d.variants)):
                env.bind(p.name, None, True, place)
                if p.sub is not None:
                    self.name_parts(p.sub, place, env)
        elif p.k == "ptup":
            for j, q in enumerate(p.items):
                self.name_parts(q, TupP(place, j, p.line), env)
        elif p.k == "prun":
            k = len(v.items)
            for j, q in enumerate(p.front):
                self.name_parts(q, IdxP(place, [Int(j, "int")], p.line, self), env)
            for j, q in enumerate(p.back):
                self.name_parts(q, IdxP(place, [Int(k - len(p.back) + j, "int")], p.line, self), env)
            if p.rest:
                env.bind(p.rest, None, True, TmpP(ListV(SliceView(v.items, len(p.front), k - len(p.back)), v.t, "mrun")))
        elif p.k == "pctor":
            fs = v.d.fields if isinstance(v, StructV) else v.d.variants[v.i].fields if isinstance(v, EnumV) else []
            for j, (nm, q) in enumerate(p.items or []):
                if nm is not None:
                    j = next(a for a, f in enumerate(fs) if f.name == nm)
                self.name_parts(q, FieldP(place, fs[j].name, p.line, self) if isinstance(v, StructV) else PartP(place, j), env)

    # ---- loops
    def holds(self, e, env):
        """4.2: where an operation would end the task the clause is false."""
        try:
            return self.ev(e, env, "bool") is True
        except Trap:
            return False

    def invariants(self, s, env, when):
        for a in self.active.values():                            # the total so far, exact
            if a.whole and a.read:
                a.place.set(Int(a.v0.v + a.total, a.t))
        for i in s.inv:
            self.clause_ok(i, i.e)
            if (self.debug or self.cheap(i.e)) and not self.holds(i.e, env):
                raise Trap(8, i.line, "invariant broken %s" % when)

    def measure(self, s, env, old):
        if s.dec:
            m = [q for e in s.dec for x in [self.ev(e, env)] for q in (x.items if isinstance(x, TupV) else [x])]
            if old is not None:
                if any(x.v < 0 for x in old):
                    raise Trap(8, s.dec[0].line, "decreases is negative")
                if not [x.v for x in m] < [x.v for x in old]:
                    raise Trap(8, s.dec[0].line, "decreases does not shrink")
            return m
        return None

    def once(self, s, env):
        """One round of the body. False when the loop has been left."""
        try:
            self.block(s.body, env)
        except Continue as e:
            if e.label is not None and e.label != s.label:
                raise
        except Break as e:
            if e.label is not None and e.label != s.label:
                raise
            self.broke = e.v
            return False
        return True

    def summing(self, s, env, go):
        """Runs go(); the totals of integers that the loop adds up are exact and have to fit when it ends, on whatever way."""
        accs = self.begin(s, env)
        seen = self.term_begin(s, accs)
        try:
            r = go()
        except (Return, Break, Continue):
            self.leave(accs)
            self.store(accs)
            self.term_end(seen)
            raise
        except BaseException:
            self.leave(accs)
            raise
        self.leave(accs)
        self.store(accs)
        self.term_end(seen)
        return r

    def while_(self, s, env):
        self.summing(s, env, lambda: self.rounds(s, env))

    def rounds(self, s, env):
        self.invariants(s, env, "before the first round")
        m = self.measure(s, env, None)
        while True:
            self.tick(s.line)
            e = Env(env)
            if not self.cond(s.cond, e):
                return
            if not self.once(s, e):
                if self.broke is not None:
                    raise Reject("E0", s.line, s.col, "break with a value in a while loop")
                return
            self.invariants(s, env, "after a round")
            m = self.measure(s, env, m)

    def for_(self, s, env):
        q = s.seq
        inner = q.place if q.k == "mut" else q
        while inner.k == "paren":
            inner = inner.e
        k = None                                                  # the counting variable of 6.1
        after = None
        if q.k == "mut":
            seq, rounds = True, [Behind(p) for p in self.lib.places(inner, env)]
        elif inner.k == "tuple":
            vs = [self.ev(x, env) for x in inner.items]
            its = [list(self.lib.iterate(v, s.line)) for v in vs]
            import itertools
            seq, rounds = True, (TupV(list(t)) for t in itertools.product(*its))
            if s.pat.k == "ptup" and s.pat.items and s.pat.items[-1].k == "pname":
                k = s.pat.items[-1].name
        else:
            v = self.ev(inner, env)
            seq, rounds = self.lib.seq(v, s.line), self.lib.iterate(v, s.line, snapshot=True)
            if isinstance(v, RangeV):
                after = Int(max(v.a, v.b), v.t) if v.b is not None else None
                k = s.pat.name if s.pat.k == "pname" else None
            elif inner.k == "call" and inner.f.k == "field" and inner.f.name == "enumerate" and s.pat.k == "ptup" and s.pat.items[0].k == "pname":
                k = s.pat.items[0].name
        accs = self.begin(s, env, seq, k)
        seen = self.term_begin(s, accs)

        def end():
            self.leave(accs)
            self.store(accs)
            self.term_end(seen)
        try:
            for x in rounds:
                self.tick(s.line)
                e = Env(env)
                if isinstance(x, Behind):
                    if isinstance(x.p, Place) and not (self.pat(s.pat, copyv(x.p.get()), Env(env)) and self.irrefutable(s.pat, x.p.get())):
                        raise Reject("E03", s.pat.line, s.pat.col, "the pattern does not cover every element")
                    self.name_parts(s.pat, x.p, e)
                else:
                    x = copyv(x)
                    if not self.pat(s.pat, x, e) or not self.irrefutable(s.pat, x):
                        raise Reject("E03", s.pat.line, s.pat.col, "the pattern does not cover every element")
                for c in e.d.values():
                    c.loop = True
                if s.par is None:
                    self.invariants(s, e if after is not None else env, "in front of a round")
                if not self.once(s, e):
                    if self.broke is not None:
                        raise Reject("E0", s.line, s.col, "break with a value in a for loop")
                    end()
                    return
                if s.par is not None:                             # 4.2: it speaks about one round and is owed at its end
                    self.invariants(s, e, "at the end of a round")
                for a in accs:
                    a.round()
        except (Return, Break, Continue):
            end()
            raise
        except BaseException:
            self.leave(accs)
            raise
        end()
        if s.inv and s.par is None:
            e = Env(env)
            if after is not None and s.pat.k == "pname":
                e.bind(s.pat.name, after)
            self.invariants(s, e, "behind the loop")

    def e_loop(self, n, env, want):
        def go():
            self.invariants(n, env, "before the first round")
            m = self.measure(n, env, None)
            while True:
                self.tick(n.line)
                if not self.once(n, Env(env)):
                    if self.broke is None or want is not None:
                        return UNIT if self.broke is None else self.broke
                    return self.joined(n, self.broke, self.breaks(n), env)
                self.invariants(n, env, "after a round")
                m = self.measure(n, env, m)
        return self.summing(n, env, go)

    def breaks(self, n):
        """The values of the breaks that leave the loop n."""
        def go(x, deep):
            if isinstance(x, (list, tuple)):
                for y in x:
                    yield from go(y, deep)
            elif isinstance(x, N):
                if x.k == "break" and x.e is not None and (x.label == n.label if x.label is not None else not deep):
                    yield x.e
                if x.k not in ("closure", "attempt", "spawn"):
                    yield from go([y for y in x.__dict__.values() if isinstance(y, (N, list, tuple))], deep or x.k in ("for", "while", "loop"))
        return list(go(n.body, False))

    def e_return(self, n, env, want):
        fr = env.fr
        t = fr.ret
        if n.e is None:
            raise Return(UNIT)
        v = self.ev(n.e, env, t)
        raise Return(copyv(self.conv(v, t, n.e.line, n.e.col, n.e)) if t is not None else copyv(v))

    def e_break(self, n, env, want):
        raise Break(n.label, copyv(self.ev(n.e, env)) if n.e is not None else None, n)

    def e_continue(self, n, env, want):
        raise Continue(n.label, n)

    # ---- expressions
    def ev(self, n, env, want=None):
        self.tick(n.line)
        try:
            f = self.does.get(n.k)
            if f is None:
                f = self.does[n.k] = getattr(self, "e_" + n.k)
            return f(n, env, want)
        except (Ask, Reject, Trap) as e:
            if isinstance(e, Ask):
                if not e.line:
                    raise Ask(n.line, str(e).split("does not decide: ")[-1])
            elif not e.line:
                e.line = n.line
                if isinstance(e, Reject):
                    e.col = n.col
            raise
        except RecursionError:
            raise Trap(14, n.line, "stack")

    def under(self, want):
        while isinstance(want, tuple) and want[0] in ("opt", "res"):
            want = want[1]
        return want

    def e_int(self, n, env, want):
        want = self.under(want)
        if want in INTS:
            if not fits(n.v, want):
                raise Reject("E03", n.line, n.col, "the constant %d does not fit into %s" % (n.v, want))
            return Int(n.v, want)
        if want in FLOATS:
            return Flt(int_to_float(n.v, want), want)
        return Int(n.v, "lit")

    def e_float(self, n, env, want):
        want = self.under(want)
        return Flt(fround(n.v, want), want) if want in FLOATS else Flt(n.v, "flit")

    def e_char(self, n, env, want):
        return Char(n.v, True)

    def template(self, want):
        want = self.under(want)
        return want if isinstance(want, tuple) and want[0] == "adt" and want[1].name == "Template" and want[1].mod.name == "(library)" else None

    def e_str(self, n, env, want):
        late = self.late_template(n, env, want)
        if late is not None:
            return late
        t = self.template(want)
        if t is not None:
            return StructV(t[1], (), {"parts": ListV([Str(n.v)], "str", "List"), "names": ListV([], "str", "List"), "values": ListV([], self.value_type(), "List")})
        return Str(n.v)

    def value_type(self):
        return ("adt", next(d for d in self.names["Value"] if d.mod.name == "(library)"), ())

    def value_of(self, v, line):
        """A value of the enum Value: what a template carries."""
        d = self.value_type()[1]

        def mk(name, *p):
            return EnumV(d, (), next(i for i, x in enumerate(d.variants) if x.name == name), list(p))
        if isinstance(v, OptV):
            return self.value_of(v.v, line) if v.some else mk("Nothing")
        if v is True or v is False:
            return mk("Bool", v)
        if isinstance(v, Int):
            return mk("Int", self.conv(v, "int", line)) if v.t != "u64" else self.big(v, line, mk)
        if isinstance(v, Flt):
            return mk("Float", Flt(v.v, "f64"))
        if isinstance(v, (Str, Char)):
            return mk("Text", self.conv(v, "str", line))
        if isinstance(v, ListV) and typeof(v)[1] == "u8":
            return mk("Bytes", ListV(list(v.items), "u8", "List"))
        self.ask(line, "how a value of type %s stands in a template" % say(typeof(v)))
        import jsonm
        return mk("Json", Str(jsonm.write(self, v, line, 0)))

    def big(self, v, line, mk):
        self.ask(line, "a u64 in a template")
        return mk("Int", Int(int(v.v), "int"))

    def e_bytes(self, n, env, want):
        return ListV([Int(b, "u8") for b in n.v], "u8", "run")

    def e_bool(self, n, env, want):
        return n.v

    def e_wanted(self, n, env, want):
        """An expression whose type is written: the body of |x| -> T { … }"""
        t = n.ty if isinstance(n.ty, (tuple, str)) else self.ty_in(n.ty, env)
        env.fr.ret = t
        return self.conv(self.ev(n.e, env, t), t, n.line, n.col, n.e)

    def late_template(self, n, env, want):
        """A text where fn() -> Template is wanted: its values are computed when the function asks for them."""
        w = self.under(want)
        if isinstance(w, tuple) and w[0] in ("fn", "dfn") and not w[1] and self.template(w[2]) is not None:
            if self.impure(n, env):
                raise Reject("E0", n.line, n.col, "the values of a late template change nothing; compute them before")
            return self.e_closure(N("closure", n, params=[], body=N("wanted", n, e=n, ty=w[2])), env, want)
        return None

    def e_none(self, n, env, want):
        v = self.wanted_variant("None", want)
        if v is not None:
            return EnumV(v[0], v[2], v[1].i, [])
        return OptV(False)

    def e_unit(self, n, env, want):
        return UNIT

    def e_fstr(self, n, env, want):
        late = self.late_template(n, env, want)
        if late is not None:
            return late
        t = self.template(want)
        if t is not None:
            parts, names, vals = [""], [], []
            for p in n.parts:
                if p[0] == "text":
                    parts[-1] += p[1]
                    continue
                if p[4]:
                    self.ask(n.line, "a format inside of a template")
                names.append(Str(p[2]))
                vals.append(self.value_of(self.settle(self.ev(p[1], env), n.line), n.line))
                parts.append("")
            return StructV(t[1], (), {"parts": ListV([Str(x) for x in parts], "str", "List"), "names": ListV(names, "str", "List"),
                                      "values": ListV(vals, self.value_type(), "List")})
        out = []
        for p in n.parts:
            if p[0] == "text":
                out.append(p[1])
            else:
                _, e, src, echo, fmt = p
                v = self.ev(e, env)
                out.append((src + "=" if echo else "") + (self.text(v, n.line) if not fmt else self.lib.format(v, fmt, n.line, env)))
        return Str("".join(out))

    def e_value(self, n, env, want):
        return n.v

    def e_paren(self, n, env, want):
        return self.ev(n.e, env, want)

    def e_do(self, n, env, want):
        return self.ev(n.e, env, want)

    def e_tuple(self, n, env, want):
        w = self.under(want)
        ws = w[1] if isinstance(w, tuple) and w[0] == "tup" and len(w[1]) == len(n.items) else [None] * len(n.items)
        return TupV([self.own(x, env, t) for x, t in zip(n.items, ws)])

    def own(self, n, env, want=None):
        """A value to be stored: converted and copied."""
        v = self.ev(n, env, want)
        if want is not None:
            v = self.conv(v, want, n.line, n.col, n)
        return copyv(v)

    def e_list(self, n, env, want):
        w = self.under(want)
        t = w[1] if isinstance(w, tuple) and w[0] in ("run", "arr", "List") else None
        if w == "Json":
            t = "Json"
        items = [self.own(x, env, t) for x in n.items]
        if t is None and items and items[0].__class__ in (Int, Flt, Open, OptV, Str, ListV):
            ks = [self.kind_of(x) for x in items]
            if any(k != ks[0] for k in ks):
                u = self.common(ks, n.line, n.col)
                items = [self.as_common(x, u, n.line, n.col) for x in items]
                t = u if u not in ("lit", "flit") and not any(x.__class__ is Open for x in items) else None
        return ListV(items, t, "arr", True)

    def e_repeat(self, n, env, want):
        w = self.under(want)
        t = w[1] if isinstance(w, tuple) and w[0] in ("run", "arr", "List") else None
        v = self.own(n.e, env, t)
        c = self.conv(self.ev(n.n, env, "int"), "int", n.n.line, n.n.col)
        try:
            each = self.lib.lay(t or typeof(self.settle(v, n.line)))[0]
        except Ask:
            each = 1
        if c.v < 0 or c.v * each > 1 << 47:
            raise Trap(13, n.line, "a length of %d" % c.v)
        if c.v > 1 << 23:
            raise Ask(n.line, "a run of %d elements in the model" % c.v)
        w = v if isinstance(v, Flt) and v.t == "flit" and t is None else self.settle(v, n.line)
        return ListV([copyv(w) for _ in range(c.v)], t or (typeof(v) if w is not v else None), "arr" if self.constant_node(n.n, env) else "run", True)

    def e_block(self, n, env, want):
        w = self.under(want)
        if not n.stmts and (w == "Json" or self.is_json(w) or isinstance(w, tuple) and w[0] in ("Map", "SortedMap")):      # {} where a map is wanted
            return self.e_map(N("map", n, pairs=[]), env, want)
        return self.block(n, env, want)

    def e_map(self, n, env, want):
        """{"a": 1}: a Map, SortedMap or Json, whichever is wanted; otherwise a Map, and a Json when the values have different types (1.1)."""
        import jsonm
        w = self.under(want)
        if isinstance(w, tuple) and w[0] in ("Map", "SortedMap"):
            v = MapV(None, w[1], w[2], w[0])
            ps = [(self.settle(self.own(a, env, w[1]), a.line), self.settle(self.own(b, env, w[2]), b.line)) for a, b in n.pairs]
        else:
            v = MapV(None, None, None)
            ps = []
            own = w[1] if self.is_json(w) else self.mods["json"].decls.get("Json") if "json" in self.mods else None
            for a, b in n.pairs:
                k = self.settle(self.own(a, env), a.line)
                if self.is_json(w):
                    ps.append((k, self.conv(self.own(b, env, w), w, n.line, n.col)))
                    continue
                ps.append((k, self.own(b, env, "Json") if w == "Json" else self.settle(self.own(b, env), b.line)))
            ts = [typeof(b) for _, b in ps]
            if self.is_json(w) or own is not None and any(not self.same(ts[0], t) for t in ts[1:]):
                if any(not isinstance(k, Str) for k, _ in ps):
                    raise Reject("E03", n.line, n.col, "the keys of a Json are texts")
                return self.library_map(own, ps, n.line)
            if w != "Json" and any(not self.same(ts[0], t) for t in ts[1:]):
                try:
                    u = self.common(ts, n.line, n.col)
                    ps = [(k, self.conv(b, u, n.line, n.col)) for k, b in ps]
                except Reject:
                    w = "Json"
            if w == "Json":
                if any(not isinstance(k, Str) for k, _ in ps):
                    raise Reject("E03", n.line, n.col, "the keys of a Json are texts")
                if len({k.b for k, _ in ps}) != len(ps):
                    self.ask(n.line, "the same key twice in a map")
                return JsonV(jsonm.Obj([(k.s, self.conv(b, "Json", n.line, n.col).v) for k, b in ps]))
        for a, b in ps:
            h = hkey(a)
            if h in v.d:                                              # keeps its first place, gets the last value
                v.d[h][1] = b
            else:
                v.d[h] = [a, b]
        return v

    def e_if(self, n, env, want):
        want = self.known(want)
        e = Env(env)
        if self.cond(n.cond, e):
            r = self.block(n.a, e, want if n.b is not None else None)
            if n.b is None:
                return UNIT
            return r if want is not None else self.joined(n, r, [n.b], env)
        if n.b is None:
            return UNIT
        r = self.ev(n.b, env, want)
        return r if want is not None else self.joined(n, r, [n.a], env)

    def e_match(self, n, env, want):
        want = self.known(want)
        pl = None
        if n.e.k == "mut":
            pl = self.place(n.e.place, env)
            self.need_mut(pl, n.e)
            v = pl.get()
        else:
            v = self.ev(n.e, env)
        v = self.settle(copyv(v), n.line)
        miss = self.lib.missing([[a.pat] for a in n.arms if a.guard is None], [typeof(v)])
        if miss:
            raise Reject("E03", n.line, n.col, "match does not cover " + ", ".join(miss[0]))
        for a in n.arms:
            e = Env(env)
            if (self.pat(a.pat, v, e) if pl is None else self.pat_mut(a.pat, pl, e)) and (a.guard is None or self.cond(a.guard, e)):
                if a.body.k == "assign":
                    self.stmt(a.body, e)
                    return UNIT
                r = self.ev(a.body, e, want)
                return copyv(self.conv(r, want, a.body.line, a.body.col, a.body) if want is not None else self.joined(n, r, [b.body for b in n.arms if b is not a], e))
        raise Exception("no arm fits at line %d" % n.line)

    def e_name(self, n, env, want):
        c = env.find(n.name)
        if c is not None:
            v = c.get()
            if v is None:
                raise Reject("E0", n.line, n.col, "%s has no value yet" % n.name)
            return v
        fr = env.fr
        if n.name in fr.tenv:
            t = fr.tenv[n.name]
            return Int(t[1], "int") if isinstance(t, tuple) and t[0] == "num" else TypeV(t)
        if n.name == "Self" and fr.selft:
            return TypeV(fr.selft)
        v = self.wanted_variant(n.name, want)                       # 1.3: where the wanted type is known, its variants come first
        if v is not None and not v[1].fields:
            return EnumV(v[0], v[2], v[1].i, [])
        try:
            d = self.decl(n.name, fr.mod)
        except Reject as e:
            e.line, e.col = n.line, n.col
            raise
        if d is not None:
            if d.k in ("const", "static"):
                return self.const(d).get()
            if d.k == "fn":
                return FnRef(d)
            if d.k in ("struct", "enum"):
                return TypeV(("adt", d, tuple(None for _ in d.gens)))
            if d.k == "alias":
                return TypeV(self.ty(d.ty, Frame(None, d.mod, {g.name: None for g in d.gens})))
            if d.k == "trait":
                return TypeV(("trait", d))
        v = self.variant(n.name, want, n)
        if v is not None:
            d, x, targs = v
            if x.fields:
                return PyFn(lambda args, line, d=d, x=x: self.make_variant(d, x, (), [(None, a) for a in args], n))
            return EnumV(d, targs, x.i, [])
        if n.name in PRIMS or n.name in BUILTIN_TYPES:
            return TypeV(n.name if n.name in PRIMS or n.name in PLAIN_NAMES else (n.name,) + (None,) * {"Map": 2, "SortedMap": 2, "Tensor": 2, "simd": 2}.get(n.name, 1))
        if n.name in ("PI", "TAU", "E"):
            return Flt({"PI": math.pi, "TAU": math.tau, "E": math.e}[n.name], "flit")
        if n.name in ("KIB", "MIB", "GIB"):
            return Int(1024 ** ("KMG".index(n.name[0]) + 1), "lit")
        if n.name == "std" or n.name in MODULES or self.module([n.name], fr.mod) or any(q.startswith(n.name + ".") for q in self.mods):
            return ModV(n.name)
        if n.name in ("Some", "Ok", "Err", "print", "min", "max"):
            return PyFn(lambda args, line, nm=n.name: self.lib.builtin(nm, args, line, None))
        raise Reject("E02", n.line, n.col, "unknown name %s" % n.name)

    def wanted_variant(self, name, want):
        w = self.under(want) if want is not None else None
        if isinstance(w, tuple) and w[0] == "adt" and w[1].k == "enum":
            for x in w[1].variants:
                if x.name == name:
                    return w[1], x, w[2]
        return None

    def variant(self, name, want, n):
        """A variant by its bare name: of the wanted type, otherwise unique in the program (1.3)."""
        v = self.wanted_variant(name, want)
        if v is not None:
            return v
        c = self.names.get("." + name, [])
        c = [x for x in c if x[0].mod.name != "(library)"] or c             # 7.2: names of the program win
        if len(c) > 1:
            raise Reject("E02", n.line, n.col, "%s is a variant of several enums: %s" % (name, ", ".join(d.name for d, _ in c)))
        if c:
            return c[0][0], c[0][1], tuple(None for _ in c[0][0].gens)
        return None

    def e_field(self, n, env, want):
        t = self.static(n.e, env)
        if t is not None:
            return self.lib.static_field(t, n.name, n, env, want)
        return self.getfield(self.ev(n.e, env), n.name, n.line, n.col)

    def getfield(self, o, name, line, col=0):
        if isinstance(o, StructV):
            if name in o.f and not o.d.tuple:
                return o.f[name]
            if self.method(typeof(o), name, line):
                raise Reject("E0", line, col, "%s is a function; write %s()" % (name, name))
            raise Reject("E02", line, col, "%s has no field %s" % (o.d.name, name))
        return self.lib.getfield(o, name, line, col)

    def e_tupat(self, n, env, want):
        return self.place(n, env).get()

    def e_inst(self, n, env, want):
        fr = env.fr
        ts = [self.ty_in(t, env) for t in n.types]
        v = self.ev(n.e, env)
        if isinstance(v, FnRef):
            return FnRef(v.d, dict(zip([g.name for g in v.d.gens], ts)), v.slf)
        if isinstance(v, TypeV):
            b = v.t
            if isinstance(b, tuple) and b[0] == "adt":
                return TypeV(("adt", b[1], tuple(ts)))
            return TypeV((b[0] if isinstance(b, tuple) else b,) + tuple(ts))
        raise Reject("E03", n.line, n.col, "type arguments do not belong here")

    def e_index(self, n, env, want):
        return self.place(n, env).get()

    def index_values(self, idx, base, env, line):
        """Evaluates the parts between [ ]. A range becomes ("range", a, b, inclusive), ^i ("end", i)."""
        out = []
        for x in idx:
            if x.k == "range":
                a = self.index_values([x.a], base, env, line)[0] if x.a is not None else None
                b = self.index_values([x.b], base, env, line)[0] if x.b is not None else None
                out.append(("range", a, b, x.incl))
            elif x.k == "fromend":
                v = self.ev(x.e, env, "int")
                v = v if isinstance(v, Int) else self.conv(v, "int", x.line, x.col)
                out.append(("end", v.v))
            else:
                w = "int"
                if isinstance(base, MapV):
                    w = base.kt
                elif isinstance(base, (PoolV, StructV, JsonV)):
                    w = None
                if isinstance(base, ListV) and self.lib.negative(x):
                    raise Reject("E0", x.line, x.col, "an index from the end is written xs[^1]")
                v = self.ev(x, env, w)
                if isinstance(v, RangeV):
                    out.append(("range", v.a, v.b, False))
                    continue
                if w == "int" and isinstance(v, Int):              # an index may have any integer type (1.3)
                    out.append(Int(v.v, "int"))
                    continue
                out.append(copyv(self.conv(v, w, x.line, x.col) if w else v))
        return out

    def index(self, o, idx, line):
        return self.lib.index(o, idx, line)

    def index_set(self, o, idx, v, line):
        self.lib.index_set(o, idx, v, line)

    def place(self, n, env, writing=False):
        k = n.k
        if k == "paren":
            return self.place(n.e, env, writing)
        if k == "mut":
            return self.place(n.place, env, writing)
        if k == "name":
            c = env.find(n.name)
            if c is not None:
                if c.outer is True:
                    raise Reject("E0", n.line, n.col, "%s belongs to the outside of this block" % n.name)
                p = VarP(c, n.line)
                p.fr = env.fr
                return p
            d = self.decl(n.name, env.fr.mod)
            if d is not None and d.k in ("const", "static"):
                return VarP(self.const(d), n.line)
            return TmpP(self.ev(n, env))
        if k == "field":
            if self.static(n.e, env) is not None:
                return TmpP(self.ev(n, env))
            return FieldP(self.place(n.e, env), n.name, n.line, self)
        if k == "tupat":
            return TupP(self.place(n.e, env), n.i, n.line)
        if k == "index":
            b = self.place(n.e, env)
            o = b.get()
            if isinstance(o, IterV):
                if not isinstance(b, TmpP):
                    self.repaired(n.line, n.col, "write .collect() where the chain is made")
                b = TmpP(ListV(list(self.lib.iterate(o, n.line)), None))
                o = b.get()
            if isinstance(o, (StructV, EnumV)):
                if len(n.idx) != 1 or n.idx[0].k in ("range", "fromend"):
                    raise Ask(n.line, "parts of an own type with [ ]")
                return OwnP(b, self.own(n.idx[0], env), n.line, self)
            return IdxP(b, self.index_values(n.idx, o, env, n.line), n.line, self)
        if k == "call" and n.f.k == "field" and n.f.name == "entry":
            b = self.place(n.f.e, env)
            m = b.get()
            if isinstance(m, MapV):
                self.need_mut(b, n.f)
                key, dv = [a.e for a in n.args]
                kv = self.own(key, env, m.kt)
                dv = self.settle(self.own(dv, env, m.vt), n.line)
                kv = self.settle(kv, n.line)
                if hkey(kv) not in m.d:
                    m.d[hkey(kv)] = [kv, dv]
                return EntryP(b, kv, n.line)
        if k == "call":
            v = self.call(n, env, None)
            return v.p if isinstance(v, PlaceV) else TmpP(v)
        return TmpP(self.ev(n, env))

    def e_mut(self, n, env, want):
        if env.fr.gives:                                          # the last expression of a function with the result `mut T`
            p = self.place(n.place, env)
            self.need_mut(p, n)
            return PlaceV(p)
        raise Reject("E03", n.line, n.col, "mut belongs in front of an argument, a loop source or behind let p =")

    def e_un(self, n, env, want):
        v = self.ev(n.e, env, want if n.op == "-" and self.under(want) in FLOATS else None)
        if n.op == "!":
            if v is True or v is False:
                return not v
            if isinstance(v, SimdV) and v.t == "bool":
                return SimdV([not x for x in v.items], "bool")
            raise Reject("E03", n.line, n.col, "! needs a bool, found %s" % say(typeof(v)))
        if n.op == "~":
            if isinstance(v, Int):
                return Int(wrap(~v.v, "int" if v.t == "lit" else v.t), v.t)
            raise Reject("E03", n.line, n.col, "~ needs an integer")
        if isinstance(v, Int):
            if v.t == "lit":
                return Int(-v.v, "lit")
            t = v.t if v.t == "u64" else "int"
            if not fits(-v.v, t):
                raise Trap(11, n.line, "-%d does not fit into %s" % (v.v, t) if v.v >= 0 else "-(%d) does not fit into %s" % (v.v, t))
            return Int(-v.v, t)
        if isinstance(v, Flt):
            return self.like(Flt(-v.v, "f32" if v.t in ("f16", "bf16") else v.t), v)
        return self.lib.negate(v, n)

    def e_as(self, n, env, want):
        raise Ask(n.line, "`as` in a canonical text")

    def e_is(self, n, env, want):
        v = self.ev(n.e, env)
        for x in walk(n.pat):
            if x.k == "pname" and not (isinstance(v, EnumV) or self.names.get("." + x.name)) or x.k == "prun" and x.rest:
                raise Reject("E0", x.line, x.col, "a pattern behind `is` binds no names")
        return self.pat(n.pat, copyv(v), Env(env))

    def e_try(self, n, env, want):
        fr = env.fr
        if want is not None:                                        # 2.6: types flow in both directions, through ? too
            want = ("opt", want) if isinstance(fr.ret, tuple) and fr.ret[0] == "opt" else ("res", want, None)
        v = self.ev(n.e, env, want)
        if isinstance(v, OptV):
            if v.some:
                return v.v
            t = fr.ret
            if isinstance(t, tuple) and t[0] == "res":
                raise Reject("E03", n.line, n.col, '? on an option in a function that gives a result; write x ?? return Err("…")')
            if not (isinstance(t, tuple) and t[0] == "opt"):
                raise Reject("E03", n.line, n.col, "? on an option needs a function that returns an option")
            raise Return(OptV(False, None, t[1]))
        if isinstance(v, ResV):
            if v.ok:
                return v.v
            t = fr.ret
            if not (isinstance(t, tuple) and t[0] == "res"):
                raise Reject("E03", n.line, n.col, "? on a result needs a function that returns a result")
            raise Return(ResV(False, self.conv_err(v.v, t[2], n.line, n.col), (t[1], t[2])))
        raise Reject("E0fix", n.line, n.col, "? after a value that cannot fail")

    def e_range(self, n, env, want):
        a = self.ev(n.a, env) if n.a is not None else None
        b = self.ev(n.b, env) if n.b is not None else None
        t = "int"
        for x in (a, b):
            if isinstance(x, Char):
                raise Reject("E03", n.line, n.col, "a range needs integers, found char")
            if x is not None and not isinstance(x, Int):
                raise Reject("E03", n.line, n.col, "a range needs integers, found %s" % say(typeof(x)))
            if isinstance(x, Int) and x.t not in ("int", "lit"):
                t = x.t
        if t != "int":
            t = "int" if t != "u64" else t
        return RangeV(a.v if a else 0, None if b is None else b.v + (1 if n.incl else 0), t)

    def e_chain(self, n, env, want):
        a = self.ev(n.items[0], env)
        a = copyv(a)
        if len(n.ops) == 1:
            return self.binop(n.ops[0], a, copyv(self.ev(n.items[1], env)), n.lines[0], n.col)
        for o, x, l in zip(n.ops, n.items[1:], n.lines):
            b = copyv(self.ev(x, env))
            if self.binop(o, a, b, l, n.col) is not True:
                return False
            a = b
        return True

    def e_bin(self, n, env, want):
        o = n.op
        if o in ("&&", "||"):
            a = self.cond(n.a, env)
            if a is (o == "||"):
                return a
            return self.cond(n.b, env)
        if o == "??":
            want = self.known(want)
            v = self.ev(n.a, env, None)
            if isinstance(v, (OptV, ResV)):
                if v.some if isinstance(v, OptV) else v.ok:
                    return self.joined(n, v.v, [n.b], env) if want is None else v.v
            else:
                raise Reject("E03", n.line, n.col, "?? needs an option or a result, found %s" % say(typeof(v)))
            t = v.t if isinstance(v, OptV) else v.t[0]
            if want is not None and not (isinstance(want, tuple) and want[0] == "par"):
                return self.ev(n.b, env, want)
            r = self.ev(n.b, env, t if not (t in INTS or t in FLOATS) else None)
            if isinstance(r, (OptV, ResV)) or t is None or r is UNIT:
                return r
            return self.as_common(r, self.common([t, self.kind_of(r)], n.line, n.col), n.b.line, n.b.col)
        w = self.under(want)
        w = w if w in FLOATS and o in ("+", "-", "*", "/") else None
        pa, pb = (factors(n.a), factors(n.b)) if o in ("+", "-") else (None, None)
        if (pa is None) != (pb is None):
            if pa is not None:
                x, y, a = self.mul_parts(pa, env, w)
                b = copyv(self.ev(n.b, env, w if self.lib.floaty(n.b) else None))
                r = self.fuse(o, b, a, x, y, True, n.line)
            else:
                a = copyv(self.ev(n.a, env, w if self.lib.floaty(n.a) else None))
                x, y, b = self.mul_parts(pb, env, w)
                r = self.fuse(o, a, b, x, y, False, n.line)
            if r is not None:
                return r
            return self.binop(o, a, b, n.line, n.col, n.b, n.a)
        if o in ("==", "!=") and self.bare_variant(n.a) and not self.bare_variant(n.b):
            a = self.ev(n.a, env, self.other_side(n.b, env))
        else:
            a = copyv(self.ev(n.a, env, w if self.lib.floaty(n.a) else None))
        b = self.ev(n.b, env, w if self.lib.floaty(n.b) else typeof(a) if isinstance(a, (EnumV, OptV)) else None)
        if o in ("<<", ">>"):
            self.shift_constant(a, n.b, env)
        if isinstance(a, OptV) or isinstance(b, OptV):
            # an element type for constants
            pass
        return self.binop(o, a, b, n.line, n.col, n.b, n.a)

    def bare_variant(self, n):
        n = n.f if n.k == "call" else n
        return n.k == "name" and "." + n.name in self.names

    def other_side(self, n, env):
        """The type of the other side of a comparison, for a variant that is written without its enum; found without running anything."""
        if n.k == "name" and env.find(n.name) is not None:
            v = env.find(n.name).get()
            return typeof(v) if isinstance(v, (EnumV, OptV)) else None
        return None

    def eq(self, a, b, line, col):
        try:
            return equal(a, b, self.eq_hook)
        except Reject as e:
            raise Reject(e.code, line, col, e.msg)
        except Ask as e:
            raise Ask(line, str(e).split("does not decide: ")[-1])

    def eq_hook(self, a, b):
        for im, sub in self.impls_for(typeof(a)):
            if im.trait is not None and im.trait.path[-1] == "Eq":
                return self.call_fn(im.fns[0], [b], im.line, slf=a, sub=sub, selft=typeof(a))
        return None

    def cmp_hook(self, a, b):
        for im, sub in self.impls_for(typeof(a)):
            if im.trait is not None and im.trait.path[-1] == "Ord":
                r = self.call_fn(im.fns[0], [b], im.line, slf=a, sub=sub, selft=typeof(a))
                if r is True or r is False:
                    if r:
                        return -1
                    q = self.call_fn(im.fns[0], [a], im.line, slf=b, sub=sub, selft=typeof(a))
                    return 1 if q else 0
                return (r.v > 0) - (r.v < 0)
        return None

    def compare(self, a, b, line, total=False):
        if isinstance(a, OptV) != isinstance(b, OptV):
            raise Reject("E03", line, 0, "an option compared with a plain value; write x ?? …")
        try:
            return compare(a, b, self.cmp_hook, total)
        except Reject as e:
            raise Reject(e.code, line, 0, e.msg)
        except Ask as e:
            raise Ask(line, str(e).split("does not decide: ")[-1])

    def mixed(self, a, b, o, line, col):
        """The common type of two integers for + - * / % and comparisons (2.1 rule 1)."""
        ta, tb = a.t, b.t
        if ta == "lit" and tb == "lit":
            return "lit"
        if ta == "lit" or tb == "lit":
            c, t = (a, tb) if ta == "lit" else (b, ta)
            t = t if t == "u64" else "int"
            if not fits(c.v, t):
                raise Reject("E03", line, col, "the constant %d does not fit into %s" % (c.v, t))
            return t
        if ta == "u64" and tb == "u64":
            return "u64"
        if ta == "u64" or tb == "u64":
            x = tb if ta == "u64" else ta
            if not signed(x):
                return "u64"
            raise Reject("E03", line, col, "u64 with %s; write int(x) or u64(y)" % x)
        return "int"

    def binop(self, o, a, b, line, col=0, nb=None, na=None):
        if o in ("==", "!="):
            if isinstance(a, SimdV) or isinstance(b, SimdV):                  # a mask, like < and >
                return self.lib.compare_lanes(o, a, b, line, col)
            for x, y, ny in ((a, b, nb), (b, a, na)):                          # 1.3: m == "GET" is m == Get
                if isinstance(x, EnumV) and isinstance(y, Str) and ny is not None and ny.k == "str":
                    flat = lambda s: s.lower().replace("_", "").replace("-", "")
                    v = [i for i, q in enumerate(x.d.variants) if flat(q.name) == flat(y.s) and not q.fields]
                    if len(v) != 1:
                        raise Reject("E02", line, col, "%s has no variant %s" % (x.d.name, y.s))
                    self.repaired(line, col, "write %s" % x.d.variants[v[0]].name)
                    return (x.i == v[0]) == (o == "==")
            if isinstance(a, Int) and isinstance(b, Int):
                self.mixed(a, b, o, line, col)
            elif isinstance(a, (Int, Flt, Char)) and isinstance(b, (Int, Flt, Char)):
                self.numeric_pair(a, b, line, col)
                a, b = self.same_float(a, b)
            r = self.eq(a, b, line, col)
            return r if o == "==" else not r
        if o in ("<", "<=", ">", ">="):
            if isinstance(a, Int) and isinstance(b, Int):
                self.mixed(a, b, o, line, col)
            elif isinstance(a, (Int, Flt, Char)) and isinstance(b, (Int, Flt, Char)):
                self.numeric_pair(a, b, line, col)
                a, b = self.same_float(a, b)
            if isinstance(a, SimdV) or isinstance(b, SimdV):
                return self.lib.compare_lanes(o, a, b, line, col)
            c = self.compare(a, b, line)
            if c is None:
                return False
            return {"<": c < 0, "<=": c <= 0, ">": c > 0, ">=": c >= 0}[o]
        if isinstance(a, Char) and isinstance(b, (Int, Char)) or isinstance(b, Char) and isinstance(a, Int):
            if o in ("+", "-"):
                a, b = (Int(num(x), "int") if isinstance(x, Char) else x for x in (a, b))
            else:
                raise Reject("E03", line, col, "char in %s" % o)
        if isinstance(a, Int) and isinstance(b, Int):
            return self.int_op(o, a, b, line, col)
        if isinstance(a, (Int, Flt)) and isinstance(b, (Int, Flt)):
            for x, nx in ((a, na), (b, nb)):
                if isinstance(x, Int) and nx is not None and self.is_quotient(nx):
                    raise Reject("E03", line, col, "integer division; write f64(a) / b")
            return self.float_op(o, a, b, line, col)
        if isinstance(a, Str) and isinstance(b, Str) and o == "+":
            return Str(a.b + b.b, a.t)
        if isinstance(a, Str) or isinstance(b, Str):
            raise Reject("E03", line, col, "text %s %s; write an f-string" % (o, say(typeof(b if isinstance(a, Str) else a))))
        return self.lib.binop(o, a, b, line, col)

    def same_float(self, a, b):
        """A constant beside a float has its type, an integer becomes a float (2.1 rule 4)."""
        if isinstance(a, Flt) != isinstance(b, Flt) or isinstance(a, Flt) and a.t != b.t:
            if isinstance(a, (Int, Flt)) and isinstance(b, (Int, Flt)):
                t = self.float_type(a, b)
                t = "f64" if t == "flit" else t
                return tuple(Flt(int_to_float(x.v, t) if isinstance(x, Int) else fround(x.v, t), t) for x in (a, b))
        return a, b

    def numeric_pair(self, a, b, line, col):
        if isinstance(a, Char) != isinstance(b, Char):
            x, y = (a, b) if isinstance(a, Char) else (b, a)
            if isinstance(y, Flt):
                raise Reject("E03", line, col, "char compared with a float")
            if x.lit and y.t == "u8":
                if x.c > 127:
                    raise Reject("E03", line, col, "the character is no u8")
                return
            if y.t not in ("int", "lit"):
                raise Reject("E03", line, col, "char compared with %s" % y.t)
            self.ask(line, "char compared with an int")

    def int_op(self, o, a, b, line, col):
        if o in ("+", "-", "*"):
            t = self.mixed(a, b, o, line, col)
            r = {"+": a.v + b.v, "-": a.v - b.v, "*": a.v * b.v}[o]
            if t == "lit":
                return Int(r, "lit")
            if not fits(r, t):
                raise Trap({"+": 2, "-": 3, "*": 4}[o], line, "%d %s %d does not fit into %s" % (a.v, o, b.v, t))
            return Int(r, t)
        if o in ("/", "%"):
            t = self.mixed(a, b, o, line, col)
            if b.v == 0:
                raise Trap(5, line, "division by zero")
            q = abs(a.v) // abs(b.v)
            q = q if (a.v < 0) == (b.v < 0) else -q
            r = q if o == "/" else a.v - q * b.v
            if t != "lit" and not fits(q, t) and o == "/":
                raise Trap(11, line, "%d / -1 does not fit into %s" % (a.v, t))
            return Int(r, t)
        if o in ("<<", ">>"):
            t = "int" if a.t == "lit" else a.t
            if not 0 <= b.v < INTS[t]:
                raise Trap(12, line, "shift by %d in %s" % (b.v, t))
            r = wrap(a.v << b.v, t) if o == "<<" else a.v >> b.v
            if a.t == "lit" and b.t == "lit" and r == a.v << b.v:
                return Int(r, "lit")
            if a.t == "lit" and o == "<<" and r != a.v << b.v:
                raise Ask(line, "a constant shifted out of int")
            return Int(r, t)
        # + - * with % or |, and & | ^: the type of the operands
        ta, tb = a.t, b.t
        if ta == "lit" and tb == "lit":
            t = "int"
        elif ta == "lit" or tb == "lit":
            t, c = (tb, a) if ta == "lit" else (ta, b)
            if not fits(c.v, t):
                raise Reject("E03", line, col, "the constant %d does not fit into %s" % (c.v, t))
        elif ta == tb:
            t = ta
        elif self.widens(ta, tb):
            t = tb
        elif self.widens(tb, ta):
            t = ta
        else:
            raise Reject("E03", line, col, "%s with %s; write %s(x) or %s(y)" % (ta, tb, ta, tb))
        x, y = a.v, b.v
        if o in ("&", "|", "^"):
            r = {"&": x & y, "|": x | y, "^": x ^ y}[o]
            return Int(r, "lit" if ta == tb == "lit" else t)
        r = {"+": x + y, "-": x - y, "*": x * y}[o[0]]
        return Int(wrap(r, t) if o[1] == "%" else sat(r, t), t)

    def widens(self, s, d):
        """Does every value of s fit into the wider type d?"""
        return INTS[s] < INTS[d] and (signed(s) == signed(d) or not signed(s))

    def float_type(self, a, b):
        a, b = real(a), real(b)
        ts = {x.t for x in (a, b) if isinstance(x, Flt)}
        ts = {"f32" if t in ("f16", "bf16") else t for t in ts}
        if len(ts) == 2 and "flit" in ts:
            self.meet(a if a.t == "flit" else b, max(ts - {"flit"}))
        if ts == {"flit"}:
            if a.__class__ is Open and b.__class__ is Open and a.kind is not b.kind:
                b.kind = a.kind
            if a.__class__ is Open or b.__class__ is Open:
                return "flit"
            return "f64" if isinstance(a, Int) and a.t != "lit" or isinstance(b, Int) and b.t != "lit" else "flit"
        ts.discard("flit")
        return "f64" if "f64" in ts else "f32"

    def float_op(self, o, a, b, line, col):
        t = self.float_type(a, b)
        a, b = real(a), real(b)
        x, y = (int_to_float(v.v, t) if isinstance(v, Int) else fround(v.v, t if t != "flit" else "f64") for v in (a, b))
        if o == "+":
            r = x + y
        elif o == "-":
            r = x - y
        elif o == "*":
            r = x * y
        elif o == "/":
            r = fdiv(x, y)
        elif o == "%":
            r = math.fmod(x, y) if y and not math.isinf(x) and x == x else math.nan
        else:
            raise Reject("E03", line, col, "%s needs integers" % o)
        return self.like(Flt(fround(r, t) if t != "flit" else r, t), a, b)

    def like(self, r, *xs):
        """A result whose type is still open like that of an operand."""
        for x in xs:
            if x.__class__ is Open and x.kind.t is None and isinstance(r, Flt) and r.t in ("flit", "f64"):
                return Open(r.v, x.kind)
        return r

    # ---- calls
    def static(self, n, env):
        """The type or module that a path names, or None when it is a value."""
        if n.k == "paren":
            return None
        if n.k == "name":
            if env.find(n.name) is not None:
                return None
            v = None
            fr = env.fr
            if n.name in fr.tenv and not (isinstance(fr.tenv[n.name], tuple) and fr.tenv[n.name][0] == "num"):
                return TypeV(fr.tenv[n.name])
            if n.name == "Self" and fr.selft:
                return TypeV(fr.selft)
            w = re.fullmatch(r"([iuf]\d+)x(\d+)", n.name)          # f32x4 is simd<f32, 4> (6.2)
            if w and w.group(1) in PRIMS and n.name not in self.names:
                return TypeV(("simd", w.group(1), ("num", int(w.group(2)))))
            try:
                v = self.ev(n, env)
            except Reject:
                return None
            return v if isinstance(v, (TypeV, ModV)) else None
        if n.k == "inst":
            b = self.static(n.e, env)
            if isinstance(b, TypeV):
                return self.ev(n, env)
            return None
        if n.k == "field":
            if n.name == "Type" and n.e.k == "name" and env.find(n.e.name) is not None:          # f.Type of a field (7.1)
                v = self.ev(n, env)
                return v if isinstance(v, TypeV) else None
            b = self.static(n.e, env)
            if isinstance(b, ModV):
                p = b.name.split(".") + [n.name]
                m = self.module(p, env.fr.mod)
                if m:
                    return ModV(m.name)
                bm = self.module(b.name.split("."), env.fr.mod)
                if bm and n.name in bm.decls and bm.decls[n.name].k in ("struct", "enum"):
                    d = bm.decls[n.name]
                    return TypeV(("adt", d, tuple(None for _ in d.gens)))
            return None
        return None

    def e_call(self, n, env, want):
        v = self.call(n, env, want)
        return v.p.get() if isinstance(v, PlaceV) else v

    def call(self, n, env, want):
        f = n.f
        while f.k == "paren" and f.e.k in ("name",):
            f = f.e
        targs = None
        if f.k == "index" and f.e.k == "name" and f.e.name in REDUCE and env.find(f.e.name) is None:
            if any(i.k not in ("name", "tidx") for i in f.idx) or len(n.args) != 1:
                raise Reject("E01", f.line, f.col, "%s[k](e) needs names of indices" % f.e.name)
            return self.lib.reduce(f.e.name, [i if i.k == "tidx" else N("tidx", i, name=i.name, range=None) for i in f.idx], n.args[0].e, env, n)
        if f.k == "inst":
            targs, f = [self.ty_in(t, env) for t in f.types], f.e
        if f.k == "name":
            return self.call_name(n, f, targs, env, want)
        if f.k == "field":
            return self.call_field(n, f, targs, env, want)
        fv = self.ev(f, env)
        return self.call_value(fv, [self.own(a.e, env) for a in n.args], n.line, n)

    def call_name(self, n, f, targs, env, want):
        name = f.name
        c = env.find(name)
        if c is not None:
            v = c.get()
            if not isinstance(v, (Clos, FnRef, PyFn)):
                raise Reject("E03", n.line, n.col, "%s is no function" % name)
            return self.call_value(v, None, n.line, n, env)
        if name == "old" and "result" in env.fr.old:
            return env.fr.old[id(n)]
        if name in ("Self",) and env.fr.selft:
            return self.construct(env.fr.selft[1], env.fr.selft[2], n, env, want)
        v = self.wanted_variant(name, want)
        if v is not None:
            return self.make_variant(v[0], v[1], v[2], None, n, env)
        t = env.fr.tenv.get(name)
        if t is not None and t[:1] not in (("num",), ("par",)):         # T(x) where T stands for a type
            if isinstance(t, tuple) and t[0] == "adt" and t[1].k == "struct":
                return self.construct(t[1], t[2], n, env, want)
            return self.lib.construct(t, n, env, want)
        try:
            d = self.decl(name, env.fr.mod)
        except Reject as e:
            e.line, e.col = f.line, f.col
            raise
        if d is not None:
            if self.strict and name in EVERYWHERE and d.mod is not env.fr.mod and name not in env.fr.mod.uses and d.mod.name not in self.library:
                raise Reject("E02", f.line, f.col, "%s is declared in two places; write %s.%s or std.%s" % (name, d.mod.name, name, name))
            if d.k == "fn":
                return self.call_fn(d, n.args, n.line, env=env, targs=targs, want=want, node=n)
            if d.k == "struct":
                return self.construct(d, targs, n, env, want)
            if d.k == "alias":
                t = self.ty(d.ty, Frame(None, d.mod, {g.name: None for g in d.gens}))
                if isinstance(t, tuple) and t[0] == "adt" and t[1].k == "struct":
                    return self.construct(t[1], t[2], n, env, want)
                return self.lib.construct(t, n, env, want)
            raise Reject("E03", n.line, n.col, "%s cannot be called" % name)
        v = self.variant(name, want, f)
        if v is not None:
            return self.make_variant(v[0], v[1], v[2], None, n, env)
        return self.lib.call(name, targs, n, env, want)

    def call_value(self, fv, args, line, n=None, env=None):
        """Calls a closure or a function that is a value. args: values, or None: take them from the node n."""
        if isinstance(fv, FnRef):
            if args is None:
                return self.call_fn(fv.d, n.args, line, env=env, sub=fv.tenv, slf=fv.slf)
            return self.call_fn(fv.d, args, line, sub=fv.tenv, slf=fv.slf)
        if isinstance(fv, PyFn):
            if args is None:
                args = [self.own(a.e, env) for a in n.args]
            return fv.f(args, line)
        if not isinstance(fv, Clos):
            raise Reject("E03", line, 0, "%s is no function" % say(typeof(fv)))
        c = fv.node
        e = Env(fv.env, fv.frame)
        cnt = len(args) if args is not None else len(n.args)
        if cnt != len(c.params):
            raise Reject("E03", line, 0, "the closure has %d parameters, %d values given" % (len(c.params), cnt))
        fr = Frame(fv.frame.fn, fv.frame.mod, fv.frame.tenv, fv.frame.selft)
        e.fr = fr
        for i, (p, t) in enumerate(c.params):
            tt = self.ty(t, fr) if t is not None else None
            if args is None:
                a = n.args[i].e
                if a.k == "mut":
                    pl = self.place(a.place, env)
                    self.need_mut(pl, a)
                    e.bind(p.name, None, True, pl)
                    continue
                v = self.own(a, env, tt)
            else:
                v = args[i]
                if isinstance(v, Place):
                    e.bind(p.name, None, True, v)
                    continue
                v = copyv(self.conv(v, tt, line) if tt is not None else v)
            if not self.pat(p, self.settle(v, line), e):
                raise Reject("E03", p.line, p.col, "the pattern does not cover every value")
            for x in e.d.values():
                x.loop = True
        try:
            if c.body.k == "assign":
                self.stmt(c.body, e)
                return UNIT
            return self.ev(c.body, e)
        except (Break, Continue) as x:
            raise Reject("E0", x.n.line, x.n.col, "break or continue out of a closure")
        except Return as r:
            return r.v

    CHANGES = {"push", "pop", "insert", "remove", "clear", "extend", "truncate", "swap_remove", "sort", "sort_by", "sort_by_key", "reverse",
               "swap", "fill", "entry", "retain", "resize", "write", "writeln", "write_spaces", "push_front", "pop_front", "push_back", "pop_back",
               "copy_from", "rotate_left", "rotate_right", "reserve", "take_out", "next"}

    def e_closure(self, n, env, want):
        """2.4: a closure sees what it reads as it was when it was made (rule S); what it changes is the variable of the outside."""
        cap = Env(None, env.fr)
        changed = set()
        inner = {x.name for p, _ in n.params for x in walk(p) if x.k == "pname"}
        for x in walk(n.body):
            if x.k == "assign":
                changed.add(root(x.place))
            elif x.k == "mut":
                changed.add(root(x.place))
            elif x.k == "call" and x.f.k == "field":
                r = root(x.f.e)
                if x.f.name in self.CHANGES or r and self.mutates(env, r, x.f):
                    changed.add(r)
        for x in walk(n.body):
            if x.k == "name" and x.name not in cap.d and x.name not in inner:
                c = env.find(x.name)
                if c is None:
                    continue
                if x.name in changed and c.mut:
                    cap.d[x.name] = c
                else:
                    v = c.get()
                    cap.d[x.name] = Cell(x.name, copyv(v), False)
                    cap.d[x.name].loop = c.loop
        cl = Clos(n, cap, env.fr)
        cl.name = sorted(x for x in changed if x in cap.d and cap.d[x].mut)
        w = self.under(want)
        if isinstance(w, tuple) and w[0] == "dfn":
            self.stored(cl, n.line, n.col)
        return cl

    def stored(self, f, line, col):
        if isinstance(f, Clos) and f.name:
            raise Reject("E0", line, col, "a stored closure owns copies; it cannot change %s" % f.name[0])

    def mutates(self, env, r, f):
        c = env.find(r)
        if c is None:
            return False
        try:
            v = c.get()
            if f.e.k == "field":
                v = self.getfield(v, f.e.name, 0)
            m = self.method(typeof(v), f.name, 0)
        except (Reject, Trap, Ask, KeyError, AttributeError):
            return False
        return bool(m and m[0].slf == "mut")

    def make_variant(self, d, x, targs, args, n, env=None):
        fr = Frame(None, d.mod, {g.name: ("par", g.name) for g in d.gens}, None)
        sub = {g.name: t for g, t in zip(d.gens, targs or ()) if t is not None}
        if args is None:
            args = [(a.name, a) for a in n.args]
        if len(args) != len(x.fields):
            raise Reject("E03", n.line, n.col, "%s has %d fields, %d values given" % (x.name, len(x.fields), len(args)))
        p = [None] * len(x.fields)
        for i, (nm, a) in enumerate(args):
            if nm is not None:
                i = next((j for j, f in enumerate(x.fields) if f.name == nm), None)
                if i is None:
                    raise Reject("E02", a.line, a.col, "%s has no field %s" % (x.name, nm))
            t = self.ty(x.fields[i].ty, fr)
            w = self.subst(t, sub)
            if isinstance(a, N):
                e = a.e if a.k == "arg" else a
                v = self.ev(e, env, w)
                l, c, e2 = e.line, e.col, e
            else:
                v, l, c, e2 = a, n.line, n.col, None
            self.match(t, typeof(v), sub)
            p[i] = copyv(self.conv(v, self.subst(t, sub), l, c, e2))
        return EnumV(d, tuple(sub.get(g.name) for g in d.gens), x.i, p)

    def construct(self, d, targs, n, env, want):
        """S(a: 1, b: 2), positions, defaults, S(..old, a: 1)."""
        w = self.under(want)
        sub = {}
        if targs:
            sub = {g.name: t for g, t in zip(d.gens, targs) if t is not None}
        elif isinstance(w, tuple) and w[0] == "adt" and w[1] is d:
            sub = {g.name: t for g, t in zip(d.gens, w[2]) if t is not None}
        fr = Frame(None, d.mod, {g.name: ("par", g.name) for g in d.gens}, ("adt", d, tuple(("par", g.name) for g in d.gens)))
        vals, old = {}, None
        for i, a in enumerate(n.args):
            if a.spread:
                if i and i < len(n.args) - 1:
                    raise Reject("E01", a.line, a.col, "..old stands first or last")
                old = self.own(a.e, env)
                if not isinstance(old, StructV) or old.d is not d:
                    raise Reject("E03", a.line, a.col, "..old must be a %s" % d.name)
                sub.update({g.name: t for g, t in zip(d.gens, old.targs) if t is not None and sub.get(g.name) is None})
                continue
            if a.name is None:
                if i >= len(d.fields):
                    raise Reject("E03", a.line, a.col, "%s has %d fields" % (d.name, len(d.fields)))
                f = d.fields[i]
            else:
                f = next((x for x in d.fields if x.name == a.name and not d.tuple), None)
                if f is None:
                    raise Reject("E02", a.line, a.col, "%s has no field %s" % (d.name, a.name))
            if f.name in vals:
                raise Reject("E0", a.line, a.col, "field %s twice" % f.name)
            t = self.ty(f.ty, fr)
            e = a.e
            v = self.ev(e, env, self.subst(t, sub))
            self.match(t, typeof(v), sub)
            vals[f.name] = copyv(self.conv(v, self.subst(t, sub), e.line, e.col, e))
        self.defaults(d.gens, sub, d.mod)
        out = {}
        for f in d.fields:
            if f.name in vals:
                out[f.name] = vals[f.name]
            elif old is not None:
                out[f.name] = old.f[f.name]
            elif f.default is not None:
                t = self.subst(self.ty(f.ty, fr), sub)
                e2 = Env(None, Frame(None, d.mod, dict(sub)))
                out[f.name] = copyv(self.conv(self.ev(f.default, e2, t), t, f.line, f.col, f.default))
            else:
                raise Reject("E03", n.f.line, n.f.col, "field %s is missing" % f.name)
        r = StructV(d, tuple(sub.get(g.name) for g in d.gens), out)
        self.struct_invariant(r, n.line, "after creation")
        return r

    def struct_invariant(self, v, line, when):
        if isinstance(v, StructV) and v.d.invs:
            e = Env(None, Frame(None, v.d.mod, dict(zip([g.name for g in v.d.gens], v.targs)), typeof(v)))
            for k, x in v.f.items():
                e.bind(k, x)
            e.bind("self", v)
            for i in v.d.invs:
                if (self.debug or self.cheap(i.e)) and not self.holds(i.e, e):
                    raise Trap(8, i.line, "invariant of %s broken %s" % (v.d.name, when))

    # ---- arguments that a function reads where they lie. A value belongs to the function that gets it (3.1), but nobody sees
    # whether it was copied when nothing can change the original before the function ends: no other argument is `mut` and
    # belongs to the same variable, and none that is evaluated later changes anything.
    def noisy(self, n):
        """May evaluating n change a variable? By the text; remembered in the node."""
        r = n.__dict__.get("loud")
        if r is None:
            r = False
            for x in walk(n):
                if x.k in ("mut", "assign", "closure", "attempt", "spawn", "loop", "while", "for"):
                    r = True
                elif x.k == "call":
                    f = x.f.e if x.f.k == "inst" else x.f
                    if f.k == "name":
                        ds = [d for d in self.names.get(f.name, []) if not isinstance(d, tuple)]
                        r = any(d.k == "fn" and self.impure_fn(d) for d in ds) if ds else not (f.name in PRIMS or f.name[:1].isupper() or f.name in ("min", "max"))
                    elif f.k == "field":
                        r = f.name in self.CHANGES or f.name in self.EFFECTS or any(self.impure_fn(q) for q in self.fns_named(f.name))
                    else:
                        r = True
                if r:
                    break
            n.loud = r
        return r

    def fns_named(self, name):
        """All functions with this name in modules, structures and implementations."""
        k = ("fns", name)
        if k not in self.cache:
            out = [f for im in self.impls for f in im.fns if f.name == name]
            for l in self.names.values():
                for d in l:
                    if not isinstance(d, tuple):
                        out += [f for f in getattr(d, "fns", None) or [] if f.name == name]
            for m in self.mods.values():
                d = m.decls.get(name)
                if d is not None and d.k == "fn":
                    out.append(d)
            self.cache[k] = out
        return self.cache[k]

    def variable(self, c):
        """The variable behind a second name."""
        while c is not None and c.place is not None:
            c = c.place.cell()
        return c

    def shares(self, x, env, muts):
        """No variable in x is changed by the call."""
        if muts:
            ns = x.__dict__.get("vars")
            if ns is None:
                ns = x.vars = tuple({y.name for y in walk(x) if y.k == "name"})
            for nm in ns:
                c = env.find(nm)
                if c is not None and self.variable(c) in muts:
                    return False
        return True

    def final(self, t):
        """A type in which nothing waits."""
        if isinstance(t, tuple):
            k = ("final", t)
            if k not in self.cache:
                self.cache[k] = all(self.final(x) for x in t if not isinstance(x, (int, N)))
            return self.cache[k]
        return t not in (None, "lit", "flit")

    def given(self, v, t, line, col, node):
        """A value that nobody else changes, as an argument of type t."""
        if v.__class__ in (ListV, StructV, EnumV, MapV, SetV):
            tv = typeof(v)
            if tv == t:
                if self.final(t):
                    return v
            elif v.__class__ is ListV and isinstance(t, tuple) and t[0] == "run" and tv[1] == t[1] and not v.lit and type(v.items) is list and self.final(t):
                return ListV(v.items, v.t, "run")
        return self.conv(v, t, line, col, node)

    def call_fn(self, d, args, line, env=None, slf=None, sub=None, targs=None, want=None, node=None, selft=None):
        """args: nodes `arg` (evaluated in env) or values."""
        self.tick(line)
        if d.body is None and self.lib.attr_text(d, "builtin") == "record":
            return self.lib.record(args, line, env)
        if self.lib.tapes:
            r, args, slf0 = self.lib.to_twin(d, args, line, env, slf)
            if args is None:
                return r
            slf = slf0
        if d.body is None:
            raise Reject("E03", line, 0, "%s has no body" % d.name)
        sub = dict(sub or {})
        gens = {g.name for g in d.gens}
        own = d.owner if hasattr(d, "owner") else None
        if own is not None and selft is None:
            if own.k == "impl":
                selft = self.subst(self.ty(own.ty, Frame(None, d.mod, {g.name: ("par", g.name) for g in own.gens})), sub)
            elif own.k in ("struct", "enum"):
                selft = ("adt", own, tuple(sub.get(g.name) for g in own.gens))
        if slf is not None:
            v0 = slf.get() if isinstance(slf, Place) else slf
            if own is not None and own.k == "trait":
                selft = typeof(v0)
        if targs:
            if len(targs) > len(d.gens):
                raise Reject("E03", line, 0, "%s has %d type parameters" % (d.name, len(d.gens)))
            sub.update(zip([g.name for g in d.gens], targs))
        ptenv = {g: ("par", g) for g in gens}
        if own is not None:
            for g in getattr(own, "gens", []):
                if sub.get(g.name) is None:
                    ptenv[g.name] = ("par", g.name)
        pfr = Frame(d, d.mod, dict({k: v for k, v in sub.items() if v is not None}, **{k: v for k, v in ptenv.items() if sub.get(k) is None}), selft)
        if want is not None and d.ret is not None:
            self.match_soft(self.ty(d.ret, pfr), want, sub, gens)
        fr = Frame(d, d.mod, sub, selft)
        e = Env(None, fr)
        for q in getattr(d, "beside", ()):                       # a function inside of a body knows itself and those beside it (1.3)
            e.bind(q.name, FnRef(q, {}))
        loud, muts = -1, set()                                    # the last argument that may change something; the variables of `mut` arguments
        for i, a in enumerate(args):
            if isinstance(a, N):
                x = a.e if a.k == "arg" else a
                if x.k == "mut":
                    nm = root(x.place)
                    muts.add(self.variable(env.find(nm)) if nm is not None else None)
                    if any(self.noisy(y) for y in x.place.__dict__.values() if isinstance(y, N)):
                        loud = i
                elif self.noisy(x):
                    loud = i
        if d.__dict__.get("spawns") is None:
            d.spawns = any(x.k == "spawn" for x in walk(d.body))
        if d.spawns:                                              # a task may live longer
            loud = len(args)
        if d.slf:
            if slf is None:
                if not args:
                    raise Reject("E03", line, 0, "%s needs self" % d.name)
                a0, args = args[0], args[1:]
                if isinstance(a0, N) and a0.k == "arg":
                    slf = self.place(a0.e.place if a0.e.k == "mut" else a0.e, env)
                else:
                    slf = a0
            if d.slf == "mut":
                p = slf if isinstance(slf, Place) else TmpP(slf)
                e.bind("self", None, True, p)
                muts.add(self.variable(p.cell()))
            elif isinstance(slf, Place) and loud < 0 and (not muts or self.variable(slf.cell()) not in muts):
                e.bind("self", slf.get())
            else:
                e.bind("self", copyv(slf.get() if isinstance(slf, Place) else slf))
        elif slf is not None:
            raise Reject("E03", line, 0, "%s has no self; write %s.%s(…)" % (d.name, say(selft), d.name))
        muts.discard(None)
        if any(isinstance(a, N) and a.k == "arg" and a.spread for a in args):       # f(..a) with a: Args<F> (7.1)
            out = []
            for a in args:
                if isinstance(a, N) and a.k == "arg" and a.spread:
                    v = self.own(a.e, env)
                    if not isinstance(v, StructV):
                        raise Reject("E03", a.line, a.col, "f(..a) takes the arguments from an Args<F>")
                    out += [N("arg", a, name=k, e=N("value", a, v=x), spread=False) for k, x in v.f.items()]
                else:
                    out.append(a)
            args = out
        ps = {p.name: p for p in d.params}
        slot = {}
        late, alone = [], {}
        pos = 0
        for i, a in enumerate(args):
            nm = a.name if isinstance(a, N) and a.k == "arg" else None
            if nm is None:
                if pos >= len(d.params):
                    raise Reject("E03", a.line if isinstance(a, N) else line, a.col if isinstance(a, N) else 0,
                                 "%s has %d parameters, more values given" % (d.name, len(d.params)))
                p = d.params[pos]
                pos += 1
            else:
                p = ps.get(nm)
                if p is None:
                    raise Reject("E0", a.line, a.col, "%s has no parameter %s" % (d.name, nm))
            if p.name in slot:
                raise Reject("E0", a.line, a.col, "%s given twice" % p.name)
            pt = self.ty(p.ty, pfr)
            if p.mut or p.ty.k == "tmut":
                if isinstance(a, N):
                    x = a.e
                    if x.k != "mut" and pt in PRIMS and pt != "String":
                        raise Reject("E0", x.line, x.col, "%s changes the number of its caller; write %s: %s in its head and mut %s = %s as its first line, or %s(mut …)"
                                     % (d.name, p.name, say(pt), p.name, p.name, d.name))
                    if x.k != "mut":
                        raise Reject("E0fix", x.line, x.col, "write mut in front of the argument")
                    pl = self.place(x.place, env)
                    self.need_mut(pl, x)
                else:
                    pl = a if isinstance(a, Place) else TmpP(a)
                v = pl.get()
                if isinstance(v, TensorV) and len(v.shape) == 1 and p.ty.k in ("trun", "tmut"):
                    v = ListV(v.items, v.t, "mrun")
                self.adopt(v, self.subst(pt, sub))
                if not self.match(pt, typeof(v), sub):
                    raise Reject("E03", a.line if isinstance(a, N) else line, 0, "%s expected, found %s" % (say(pt), say(typeof(v))))
                if p.ty.k == "trun" or p.ty.k == "tmut":
                    v = ListV(v.items, v.t, "mrun")
                    pl = TmpP(v)
                slot[p.name] = ("place", pl)
                continue
            if isinstance(a, N):
                x = a.e if a.k == "arg" else a
                if x.k == "mut":
                    raise Reject("E0", x.line, x.col, "%s does not change this argument" % d.name)
                w = self.subst(pt, sub)
                v = self.ev(x, env, w)
                l, c = x.line, x.col
                if i < loud or v.__class__ not in FLAT and not self.shares(x, env, muts):
                    v = copyv(v)
            else:
                x, v, l, c, w = None, copyv(a), line, 0, self.subst(pt, sub)
            if isinstance(pt, tuple) and pt[0] == "par" and sub.get(pt[1]) is None and v.__class__ in (Int, Flt, Open, Str, OptV):
                alone.setdefault(pt[1], []).append((v, l, c))     # looked at together, behind the others
            else:
                self.match(pt, self.argtype(v, pt), sub)
            late.append((p, pt, v, l, c, x))
            slot[p.name] = None
        for nm, vs in alone.items():
            if sub.get(nm) is None:
                t = self.common([self.kind_of(v) for v, _, _ in vs], vs[-1][1], vs[-1][2])
                sub[nm] = {"lit": "int", "flit": "f64"}.get(t, t) if isinstance(t, str) else t
        for p, pt, v, l, c, x in late:
            slot[p.name] = ("value", self.given(v, self.subst(pt, sub), l, c, x))
        for p in d.params:
            if p.name not in slot:
                if p.default is None:
                    raise Reject("E03", node.line if node is not None else line, node.col if node is not None else 0,
                                 "the argument %s of %s is missing" % (p.name, d.name))
                pt = self.subst(self.ty(p.ty, pfr), sub)
                slot[p.name] = ("value", copyv(self.conv(self.ev(p.default, Env(None, Frame(None, d.mod, sub)), pt), pt, p.line, p.col, p.default)))
        self.defaults(d.gens, sub, d.mod)
        for p in d.params:
            k, v = slot[p.name]
            if k == "place":
                e.bind(p.name, None, True, v)
            else:
                e.bind(p.name, v)
            if p.ty.k == "tname" and p.ty.path[0] in gens:
                e.d[p.name].bounds = [self.trait_of(b, Frame(None, d.mod, sub)) for g in d.gens if g.name == p.ty.path[0] for b in g.bounds]
        for g in d.gens:
            for b in g.bounds:
                tr = self.trait_of(b, Frame(None, d.mod, sub))
                if not self.has_trait(sub.get(g.name), tr):
                    raise Reject("E03", line, 0, "%s has no %s" % (say(sub.get(g.name)), tr if isinstance(tr, str) else tr.name))
        for w in d.clauses:
            if w.k == "where":
                for b in w.bounds:
                    tr = self.trait_of(b, Frame(None, d.mod, sub))
                    if not self.has_trait(self.ty(w.ty, fr), tr):
                        raise Reject("E03", line, 0, "bound not fulfilled")
        for g in d.gens:                                          # a type that nothing here says stays open
            sub.setdefault(g.name, None)
        fr.ret = self.ty(d.ret, fr) if d.ret is not None else None
        fr.gives = d.ret is not None and d.ret.k == "tmut"
        try:
            return self.run_body(d, e, fr, line)
        except Trap as x:                         # 4.1: the message names the calls that led there
            x.calls = getattr(x, "calls", []) + [d.name]
            raise
        except Reject as x:                       # 2.4: what the body needs of a type is checked where the type is put in
            if d.gens and "cannot be" in x.msg and node is not None:
                raise Reject(x.code, node.line, node.col, x.msg)
            raise

    def defaults(self, gens, sub, mod):
        """2.4: the default of a type parameter counts when neither the arguments nor the wanted type say what it is."""
        for g in gens:
            if sub.get(g.name) is None and getattr(g, "default", None) is not None:
                sub[g.name] = self.ty(g.default, Frame(None, mod, {k: v for k, v in sub.items() if v is not None}))

    def adopt(self, v, t):
        """An empty container whose type is still open takes the wanted one (2.6)."""
        if not isinstance(t, tuple) or any(isinstance(x, tuple) and x[:1] == ("par",) for x in t):
            return
        if isinstance(v, (ListV, SetV, DequeV, HeapV)) and v.t is None and len(t) > 1:
            v.t = t[1]
        elif isinstance(v, MapV) and len(t) == 3:
            v.kt, v.vt = v.kt or t[1], v.vt or t[2]

    def match_soft(self, p, t, sub, gens):
        s = {}
        while isinstance(t, tuple) and t[0] in ("opt", "res") and not (isinstance(p, tuple) and p[0] == t[0]):
            t = t[1]
        if self.match(p, t, s):
            for k, v in s.items():
                if k in gens and sub.get(k) is None and v is not None and not (isinstance(v, tuple) and v[0] == "par"):
                    sub[k] = v

    def argtype(self, v, pt):
        if isinstance(v, FnRef) and isinstance(pt, tuple) and pt[0] == "par":
            return ("item", v.d)
        t = typeof(v)
        if isinstance(pt, tuple) and pt[0] == "opt" and not isinstance(v, OptV):
            return ("opt", t)
        return t

    def run_body(self, d, e, fr, line):
        for c in e.d.values():                                    # 4.2: owed before a value is given to another function
            self.struct_invariant(c.get(), line, "when it is given to %s" % d.name)
        dec = [c for c in d.clauses if c.k == "decreases"]
        if not dec:
            return self.run_clauses(d, e, fr, line)
        m = [q for c in dec for y in c.es for x in [self.ev(y, e)] for q in ([z.v for z in x.items] if isinstance(x, TupV) else [x.v])]
        up = self.measures.get(id(d))
        if up is not None and (any(x < 0 for x in m) or not m < up):
            raise Trap(8, dec[0].line, "decreases does not shrink or is negative")
        self.measures[id(d)] = m
        try:
            return self.run_clauses(d, e, fr, line)
        finally:
            if up is None:
                self.measures.pop(id(d))
            else:
                self.measures[id(d)] = up

    def run_clauses(self, d, e, fr, line):
        cl = d.clauses
        for c in cl:
            if c.k in ("requires", "ensures"):
                self.clause_ok(c, c.e)
        for c in cl:
            if c.k == "requires" and (self.debug or self.cheap(c.e)) and not self.holds(c.e, e):
                raise Trap(8, c.line, "requires %sof %s is not fulfilled" % ((c.label + " ") if c.label else "", d.name))
        ens = [c for c in cl if c.k == "ensures"]
        fr.old["result"] = True
        for c in ens:
            for x in walk(c.e):
                if x.k == "call" and x.f.k == "name" and x.f.name == "old":
                    fr.old[id(x)] = copyv(self.ev(x.args[0].e, e))
        if not ens:
            del fr.old["result"]
        try:
            r = self.block(d.body, e, fr.ret)
            if fr.ret is None:
                r = UNIT
        except Return as x:
            r = x.v
            if fr.ret is None and r is not UNIT:
                raise Reject("E03", line, 0, "%s has no result" % d.name)
        except (Break, Continue) as x:
            raise Reject("E0", x.n.line, x.n.col, "break or continue outside of a loop")
        if fr.ret is not None:
            r = self.conv(r, fr.ret, d.line, d.col)
            if fr.ret in ("str",):
                r = Str(r.b, "str")
        if ens:
            q = Env(e)
            q.bind("result", r)
            for c in ens:
                if (self.debug or self.cheap(c.e)) and not self.holds(c.e, q):
                    raise Trap(8, c.line, "ensures %sof %s is not fulfilled" % ((c.label + " ") if c.label else "", d.name))
        if d.slf == "mut" and e.d["self"].place is not None:
            self.struct_invariant(e.d["self"].get(), line, "after %s" % d.name)
        return r

    def call_field(self, n, f, targs, env, want):
        """x.name(…): a function of a type or module, a method, or a field that holds a function."""
        t = self.static(f.e, env)
        name = f.name
        if t is not None:
            return self.call_static(t, name, targs, n, f, env, want)
        p = self.place(f.e, env)
        v = p.get()
        tv = typeof(v)
        if isinstance(v, StructV) and name in v.f and isinstance(v.f[name], (Clos, FnRef, PyFn)) and not self.method(tv, name, f.line):
            self.ask(f.line, "call of a field that holds a function without parentheses")
            return self.call_value(v.f[name], None, n.line, n, env)
        if self.lib.tapes and self.lib.is_var(v):
            r = self.lib.recorded_method(v, name, n, env)
            if r is not None:
                return r
        if name == "reshape" and n.args and n.args[0].e.k == "list":            # reshape([_, d]): one `_` is computed (6.4)
            n = self.lib.computed_shape(n, v, env)
        if name == "reshape" and n.args and n.args[0].e.k == "list":            # reshape([_, d]): one `_` is computed (6.4)
            n = self.lib.computed_shape(n, v, env)
        m = None
        if f.e.k == "name" and env.find(f.e.name) and env.find(f.e.name).bounds:
            m = self.bound_method(tv, env.find(f.e.name).bounds, name)
        if tv is not None:                                        # the description of a field has no type and no implementations
            m = m or self.method(tv, name, f.line, self.lib.before_traits(v, name))
        if m is None and f.e.k == "name" and not self.lib.has(v, name) and (f.e.name in MODULES or self.module([f.e.name], env.fr.mod)):
            return self.call_static(ModV(f.e.name), name, targs, n, f, env, want)     # 7.2: the variable has no such member
        if m is not None:
            d, sub = m
            if d.slf is None:
                raise Reject("E03", f.line, f.col, "%s has no self; write %s.%s(…)" % (name, say(tv), name))
            if d.slf == "mut":
                self.need_mut(p, f)
            return self.call_fn(d, n.args, n.line, env=env, slf=p, sub=sub, targs=targs, want=want, node=n, selft=tv)
        return self.lib.method(p, v, name, targs, n, f, env, want)

    def call_static(self, t, name, targs, n, f, env, want):
        if isinstance(t, ModV) and t.name == "std":               # 7.2: std.NAME always means the library
            d = self.mods["(library)"].decls.get(name)
            if d is not None and d.k == "struct":
                return self.construct(d, targs, n, env, want)
            return self.lib.call(name, targs, n, env, want)
        if isinstance(t, ModV):
            m = self.module(t.name.split("."), env.fr.mod)
            if m is not None and (m.name not in MODULES or name in m.decls):
                d = m.decls.get(name)
                if d is None:
                    raise Reject("E02", f.line, f.col, "%s has no %s" % (t.name, name))
                if d.k == "fn":
                    return self.call_fn(d, n.args, n.line, env=env, targs=targs, want=want, node=n)
                if d.k == "struct":
                    return self.construct(d, targs, n, env, want)
            return self.lib.module_call(t.name, name, targs, n, f, env, want)
        ty = t.t
        if isinstance(ty, tuple) and ty[0] == "trait":
            tr = ty[1]
            fs = [x for q in [tr] + self.parents(tr) for x in q.fns if x.name == name]
            if not fs:
                raise Reject("E02", f.line, f.col, "%s has no %s" % (tr.name, name))
            a0 = n.args[0].e
            p = self.place(a0.place if a0.k == "mut" else a0, env)
            tv = typeof(p.get())
            for im, sub in self.impls_for(tv):
                if im.trait is not None and self.trait_of(im.trait, Frame(None, im.mod, sub, tv)) is tr:
                    d = next((x for x in im.fns if x.name == name), fs[0])
                    return self.call_fn(d, n.args[1:], n.line, env=env, slf=p, sub=sub, selft=tv, node=n)
            raise Reject("E03", n.line, n.col, "%s has no %s" % (say(tv), tr.name))
        if isinstance(ty, tuple) and ty[0] == "adt":
            d = ty[1]
            if d.k == "enum":
                x = next((q for q in d.variants if q.name == name), None)
                if x is not None:
                    w = self.under(want)
                    ta = w[2] if isinstance(w, tuple) and w[0] == "adt" and w[1] is d else ty[2]
                    return self.make_variant(d, x, ta, None, n, env)
        m = self.method(ty, name, f.line)
        if m is not None:
            d, sub = m
            w = self.under(want)
            if isinstance(w, tuple) and isinstance(ty, tuple) and w[0] == ty[0] == "adt" and w[1] is ty[1]:
                s2 = {}
                own = d.owner
                if own.k == "impl":
                    self.match(self.ty(own.ty, Frame(None, d.mod, {g.name: ("par", g.name) for g in own.gens})), w, s2)
                for k, v in s2.items():
                    if sub.get(k) is None:
                        sub[k] = v
            if d.slf:
                a0 = n.args[0].e
                if d.slf == "mut" and a0.k != "mut":
                    raise Ask(a0.line, "T.f(x) of a function with mut self without mut")
                p = self.place(a0.place if a0.k == "mut" else a0, env)
                return self.call_fn(d, n.args[1:], n.line, env=env, slf=p, sub=sub, targs=targs, selft=typeof(p.get()), node=n)
            return self.call_fn(d, n.args, n.line, env=env, sub=sub, targs=targs, want=want, selft=ty, node=n)
        return self.lib.static_call(ty, name, targs, n, f, env, want)

    # ---- text of values
    def text(self, v, line, inside=False):
        """print and f-strings. Only numbers, bool, char and texts have a form that the specification fixes."""
        if v is True or v is False:
            return "true" if v else "false"
        if isinstance(v, Int):
            return str(v.v)
        if isinstance(v, Flt):
            s, open_ = float_text(v.v, v.t)
            if open_:
                self.ask(line, "text of the float %s" % s)
            return s
        if isinstance(v, Str):
            return '"%s"' % self.source(v.s, '"', line) if inside else v.s
        if isinstance(v, Char):
            return "'%s'" % self.source(chr(v.c), "'", line) if inside else chr(v.c)
        im = self.show_impl(v)
        if im is not None:
            return im
        if isinstance(v, ListV):
            return "[%s]" % ", ".join(self.text(x, line, True) for x in v.items)
        if isinstance(v, TupV):
            return "(%s)" % ", ".join(self.text(x, line, True) for x in v.items)
        if isinstance(v, OptV):
            return "Some(%s)" % self.text(v.v, line, True) if v.some else "None"
        if isinstance(v, ResV):
            return ("Ok(%s)" if v.ok else "Err(%s)") % self.text(v.v, line, True)
        if isinstance(v, StructV):
            if v.d.tuple:
                return "%s(%s)" % (v.d.name, ", ".join(self.text(x, line, True) for x in v.f.values()))
            return "%s(%s)" % (v.d.name, ", ".join("%s: %s" % (k, self.text(x, line, True)) for k, x in v.f.items()))
        if isinstance(v, EnumV):
            x = v.d.variants[v.i]
            if not x.fields:
                return x.name
            return "%s(%s)" % (x.name, ", ".join((f.name + ": " if f.name else "") + self.text(a, line, True) for f, a in zip(x.fields, v.p)))
        if isinstance(v, MapV):                                       # 2.3: a map as {"a": 1}
            return "{%s}" % ", ".join("%s: %s" % (self.text(a, line, True), self.text(b, line, True)) for a, b in v.pairs())
        if isinstance(v, DurV):
            return self.lib.duration_text(v, line)
        if isinstance(v, ErrorV):
            if "text" in v.unsure:
                self.ask(line, "what print writes of an Error")
            return v.text
        if isinstance(v, SetV):
            return "{%s}" % ", ".join(self.text(a, line, True) for a in v.members())
        if isinstance(v, RangeV) and v.b is not None:
            return "%s..%s" % (v.a, v.b)
        if isinstance(v, HeapV):                                      # in the order in which pop gives the elements
            import functools
            xs = sorted(v.items, key=functools.cmp_to_key(lambda a, b: self.compare(a, b, line, True)), reverse=v.order == "MaxHeap")
            return "[%s]" % ", ".join(self.text(x, line, True) for x in xs)
        if isinstance(v, (DequeV, HeapV)):
            return "[%s]" % ", ".join(self.text(x, line, True) for x in v.items)
        if isinstance(v, OrdV):
            return {-1: "Less", 0: "Equal", 1: "Greater"}[v.v]
        if isinstance(v, JsonV):
            import jsonm
            return jsonm.write(self, v, line, 0)
        if isinstance(v, TensorV):
            return self.lib.tensor_text(v, line)
        self.ask(line, "text of a value of type %s" % say(typeof(v)))
        if isinstance(v, SimdV):
            return "[%s]" % ", ".join(self.text(x, line, True) for x in v.items)
        raise Reject("E03", line, 0, "%s cannot be printed" % say(typeof(v)))

    def source(self, s, quote, line):
        """A text as it would stand between quotes."""
        out = ""
        for c in s:
            if c in "\\" + quote:
                out += "\\" + c
            elif c in "\n\t\r\0":
                out += {"\n": "\\n", "\t": "\\t", "\r": "\\r", "\0": "\\0"}[c]
            else:
                if ord(c) < 32 or ord(c) == 127:
                    self.ask(line, "control characters in the source form of a text")
                out += c
        return out

    def show_impl(self, v):
        if isinstance(v, (StructV, EnumV)):
            for im, sub in self.impls_for(typeof(v)):
                if im.trait is not None and im.trait.path[-1] == "Show":
                    w = TmpP(Str(b"", "String"))
                    if not im.fns[0].params:                                  # an older form: fn show(self) -> String
                        self.ask(im.line, "names of the functions of Show")
                        return self.call_fn(im.fns[0], [], im.line, slf=v, sub=sub, selft=typeof(v)).s
                    self.call_fn(im.fns[0], [w], im.line, slf=v, sub=sub, selft=typeof(v))
                    return w.get().s
        return None

    # ---- the rest of the forms
    def e_attempt(self, n, env, want):
        e = Env(env)
        saved = {}
        x = env
        while x:
            for nm, c in x.d.items():
                if nm not in saved:
                    saved[nm] = c
            x = x.up
        for nm, c in saved.items():
            k = Cell(nm, None, c.mut, VarP(c, n.line))
            k.outer, k.loop = None, c.loop
            e.d[nm] = k
        inner = {y.name for y in walk(n.body) if y.k == "pname"}
        for y in walk(n.body):
            nm = root(y.place) if y.k in ("assign", "mut") else \
                root(y.f.e) if y.k == "call" and y.f.k == "field" and (y.f.name in self.CHANGES or self.mutates(env, root(y.f.e), y.f)) else None
            if nm in saved and nm not in inner:
                raise Reject("E0", y.line, y.col, "attempt changes %s, a variable of the outside" % nm)
        fr = Frame(env.fr.fn, env.fr.mod, env.fr.tenv, env.fr.selft)
        fr.ret = ("res", None, "Error")                           # return and ? end the block, like in a closure
        e.fr = fr
        try:
            r = self.block(n.body, e)
        except Return as x:
            r = x.v
        except (Break, Continue) as x:
            raise Reject("E0702", x.n.line, x.n.col, "break or continue out of attempt")
        except Trap as t:
            user = t.kind == 7 or t.kind == 16
            return ResV(False, ErrorV(t.msg, "Trap", unsure=() if user else ("text",)), (None, "Error"))
        if isinstance(r, ResV):
            return r if r.ok else ResV(False, self.conv_err(r.v, "Error", n.line, n.col), (None, "Error"))
        return ResV(True, self.settle(r, n.line), (None, "Error"))

    def e_region(self, n, env, want):
        return self.block(n.body, env, want)

    def e_scope(self, n, env, want):
        return self.lib.scope(n, env, want)

    def e_spawn(self, n, env, want):
        return self.lib.spawn(n, env)

    def e_hole(self, n, env, want):
        raise Reject("E0", n.line, n.col, "a hole cannot be run")

    def e_quant(self, n, env, want):
        def go(i, e):
            if i == len(n.vars):
                r = self.ev(n.e, e, "bool")
                if r is not True and r is not False:
                    raise Reject("E03", n.line, n.col, "bool expected")
                return r
            nm, rng, ty = n.vars[i]
            if rng is not None:
                xs = self.lib.iterate(self.ev(rng, e), n.line)
            else:
                t = self.ty(ty, env.fr)
                xs = [False, True] if t == "bool" else (Int(q, t) for q in range(lo(t), hi(t) + 1))
            for x in xs:
                e2 = Env(e)
                e2.bind(nm, x)
                if go(i + 1, e2) is not n.all:
                    return not n.all
            return n.all
        return go(0, env)

    def e_let(self, n, env, want):
        self.stmt(n, env)
        return UNIT

    e_assign = e_for = e_while = e_assert = e_tlet = e_defer = e_let
