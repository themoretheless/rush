#!/usr/bin/env python3
"""bytes2c.py OUT.c PROGRAM.rush [FILE.rush...]   translates a program and the modules of std/ that it uses into one C file.
bytes2c.py OUT.c --tests NAME...              the `test` blocks of std/NAME.rush are the program
bytes2c.py OUT.c --examples NAME...           the examples in the comments of std/NAME.rush are the program

It exists to test the libraries that work on bytes (compression, pictures, cryptography) with large inputs and to measure
their loops before the compiler can run them, and as a second opinion afterwards. rush2c.py does the same for numeric code,
bit by bit; this one knows lists, runs, text, structures, enums, options, results, `match`, constants made by functions
and simple chains. Checks stay in (a failed one ends the `attempt` around it, or the program); -DFAST for the C compiler
leaves them out, as if all were proved. What it does not know stops with a message and a line: it never guesses.
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "tests/lang/tools/model"))
from lexer import Reject  # noqa: E402
from parser import N, parse  # noqa: E402

INTS = {"i8": 8, "i16": 16, "i32": 32, "int": 64, "u8": 8, "u16": 16, "u32": 32, "u64": 64}
FLOATS = {"f32": 32, "f64": 64}
CNAME = {"i8": "int8_t", "i16": "int16_t", "i32": "int32_t", "int": "int64_t", "u8": "uint8_t", "u16": "uint16_t", "u32": "uint32_t",
         "u64": "uint64_t", "f32": "float", "f64": "double", "bool": "bool", "unit": "void", "str": "Str", "string": "Text", "err": "Err",
         "kind": "int64_t", "char": "uint32_t"}
KINDS = ["Other", "NotFound", "Denied", "Exists", "Timeout", "Cancelled", "Closed", "Format", "TooBig", "Unsupported", "NotAFile", "NotAFolder",
         "NotEmpty", "BadName", "NoSpace", "Refused", "Unreachable", "NotTrusted", "Status", "Trap"]
WRAP = {"+%": "+", "-%": "-", "*%": "*"}
SATS = {"+|": "+", "-|": "-", "*|": "*"}
LITS = ("ilit", "flit")
RUNS = ("run", "mrun", "list", "arr")
BUILTIN = {"KIB": 1024, "MIB": 1 << 20, "GIB": 1 << 30}
OUTSIDE = ("fs", "env", "term", "door", "sys", "reader", "rights", "time", "mem")


class No(Exception):
    pass


def signed(t):
    return t in ("i8", "i16", "i32", "int")


def is_num(t):
    return isinstance(t, str) and (t in INTS or t in FLOATS)


def bits(t):
    return INTS.get(t) or FLOATS[t]


def say(t):
    if isinstance(t, tuple):
        if t == ():
            return "-"
        return "%s<%s>" % (t[0], ", ".join(say(x) if isinstance(x, (str, tuple)) else getattr(x, "name", str(x)) for x in t[1:]))
    return str(t)


class Var:
    def __init__(self, t, c, mut=False, given=False):
        self.t, self.c, self.mut, self.given = t, c, mut, given


class Seq:
    """Elements with positions that exist only while translating: statements in front, their number, element i."""

    def __init__(self, setup, n, at):
        self.setup, self.n, self.at = setup, n, at


class Inst:
    def __init__(self, fn, sub, selft, name, mod):
        self.fn, self.sub, self.selft, self.name, self.mod = fn, sub, selft, name, mod
        self.consts, self.calls = [], []
        self.ptypes, self.ret = [], None


class Tr:
    def __init__(self, files):
        """files: [(module, path, text)]"""
        self.fns, self.consts, self.types, self.impls, self.tests, self.paths = {}, {}, {}, [], {}, {}
        self.mods = [m for m, _, _ in files]
        self.queue, self.insts, self.used, self.closures, self.captured = [], {}, set(), {}, {}
        self.arch = os.environ.get("PACK_ARCH", "arm64")                                   # x86_64: the plain definitions
        self.typedefs, self.tnames, self.protos, self.bodies, self.data, self.cdone, self.eqs, self.dups, self.own = [], {}, [], [], [], {}, {}, {}, {}
        self.tmp, self.line, self.cur, self.env, self.attempts, self.regions = 0, 0, None, [{}], [], []
        for mod, path, text in files:
            self.mod, self.file, self.paths[mod] = mod, path, path
            try:
                tree = parse(text)
            except Reject as e:
                raise No("%s:%d: %s" % (path, e.line, e.msg))
            fs, cs, ts = self.fns.setdefault(mod, {}), self.consts.setdefault(mod, {}), self.tests.setdefault(mod, [])
            for it in tree.items:
                it.mod, it.file = mod, path
                if it.k == "fn":
                    fs[it.name] = it
                elif it.k in ("struct", "enum", "alias"):
                    self.types.setdefault(it.name, []).append(it)
                    if getattr(it, "fns", None):
                        self.own_impl(it)
                elif it.k == "impl":
                    self.impls.append(it)
                    for f in it.fns:
                        f.mod, f.file = mod, path
                    for c in it.consts.values():
                        c.mod, c.file = mod, path
                elif it.k == "const":
                    cs[it.name] = it
                elif it.k == "test":
                    ts.append(it)
            if tree.stmts:
                fs["main"] = N("fn", tree, name="main", gens=[], params=[], slf=None, ret=None, clauses=[], body=N("block", tree, stmts=tree.stmts), flags=set(),
                               attrs=[], mod=mod, file=path)

    def own_impl(self, it):
        x = N("x", it)
        for f in it.fns:
            f.mod, f.file = it.mod, it.file
        self.impls.append(N("impl", x, gens=it.gens, trait=None, where=[], fns=it.fns, types={}, consts={}, mod=it.mod, file=it.file,
                            ty=N("tname", x, path=[it.name], args=[N("tname", x, path=[g.name], args=[]) for g in it.gens])))

    def no(self, msg, n=None):
        f = self.cur.fn if self.cur else None
        raise No("%s:%d: %s%s" % (getattr(f, "file", self.file), n.line if n is not None else self.line, msg, " (in %s)" % self.cur.name if self.cur else ""))

    def fresh(self, nm="t"):
        self.tmp += 1
        return "%s_%d" % (re.sub(r"\W", "_", nm), self.tmp)

    # ---- types -----------------------------------------------------------------------------------------------
    def type_decl(self, nm):
        ds = self.types.get(nm)
        if not ds:
            return None
        for d in ds:
            if d.mod == (self.cur.mod if self.cur else self.mod):
                return d
        return ds[0]

    def ty(self, n, sub=None):
        sub = self.cur.sub if sub is None and self.cur else sub or {}
        k = n.k
        if k == "tname":
            nm = n.path[-1]
            if nm in sub:
                return sub[nm]
            if nm in INTS or nm in ("f32", "f64", "f16", "bf16", "bool", "str", "char"):
                return nm
            fixed = {"i64": "int", "String": "string", "Error": "err", "ErrorKind": "kind"}.get(nm)
            if fixed:
                return fixed
            args = tuple(self.ty(a, sub) for a in n.args)
            if nm in ("List", "Ptr"):
                return (nm.lower(),) + args
            if nm == "simd":
                return ("simd", args[0], args[1][1])
            g = re.match(r"([iu]8|[iu]16|[iu]32|[iu]64|f32|f64)x(\d+)$", nm)
            if g:
                return ("simd", "int" if g.group(1) == "i64" else g.group(1), int(g.group(2)))
            if nm == "Tensor":
                return ("tensor", args[0], args[1][1])
            d = self.type_decl(nm)
            if d is None and nm == "Image":
                return ("tensor", args[0], 2)
            if d is None:
                self.no("unknown type %s" % nm, n)
            if d.k == "alias":
                return self.ty(d.ty, dict(zip((g.name for g in d.gens), args)))
            return ("nom", d, args)
        if k == "trun":
            return ("run", self.ty(n.el, sub))
        if k == "tarr":
            v = self.number(n.n, sub)
            if v is None:
                self.no("the length of an array is not known", n)
            return ("arr", self.ty(n.el, sub), v)
        if k == "tmut":
            t = self.ty(n.ty, sub)
            return ("mrun", t[1]) if t[0] == "run" else ("mut", t)
        if k == "ttup":
            return ("tup", tuple(self.ty(x, sub) for x in n.items)) if n.items else "unit"
        if k == "topt":
            return ("opt", self.ty(n.ty, sub))
        if k == "tres":
            return ("res", self.ty(n.ok, sub) if n.ok is not None else "unit")
        if k == "tnum":
            return ("num", n.v)
        if k == "tdims":
            return ("dims", len(n.dims))
        if k == "tfn":
            return ("fn", tuple(self.ty(x, sub) for x in n.params), self.ty(n.ret, sub) if n.ret is not None else "unit")
        self.no("type %s" % k, n)

    def number(self, e, sub=None):
        """A constant whole number while translating, or None."""
        if e.k == "int":
            return e.v
        if e.k == "paren":
            return self.number(e.e, sub)
        if e.k == "call" and e.f.k == "inst" and e.f.e.k == "name" and e.f.e.name == "size_of":
            t = self.ty(e.f.types[0], sub)
            return bits(t) // 8 if is_num(t) else None
        if e.k == "name":
            sub = sub if sub is not None else self.cur.sub if self.cur else {}
            if e.name in sub and sub[e.name][0] == "num":
                return sub[e.name][1]
            if self.find(e.name) is not None:
                return None
            c = self.const_find(e.name)
            if c is not None:
                return self.number(c.value, sub)
            return BUILTIN.get(e.name)
        if e.k == "field" and e.e.k == "name" and e.e.name in self.mods and self.find(e.e.name) is None:
            c = self.const_find(e.name, e.e.name)
            return self.number(c.value, sub) if c is not None else None
        if e.k == "un" and e.op == "-":
            v = self.number(e.e, sub)
            return None if v is None else -v
        if e.k == "bin" and e.op in ("+", "-", "*", "<<", "/"):
            a, b = self.number(e.a, sub), self.number(e.b, sub)
            if a is None or b is None:
                return None
            return a + b if e.op == "+" else a - b if e.op == "-" else a * b if e.op == "*" else a << b if e.op == "<<" else a // b
        return None

    def match(self, n, t, sub, gens):
        """Binds the generic names in the type node n so that it equals t."""
        if n.k == "tname":
            nm = n.path[-1]
            if nm in gens:
                if nm in sub:
                    return sub[nm] == t
                sub[nm] = t
                return True
            if nm in ("List", "simd", "Tensor"):
                return t[0] == {"List": "list", "simd": "simd", "Tensor": "tensor"}[nm] and self.match(n.args[0], t[1], sub, gens)
            d = self.type_decl(nm)
            if d is not None and d.k == "alias" and d.gens:                                    # as the type it stands for
                inner, names = {}, [g.name for g in d.gens]
                return self.match(d.ty, t, inner, set(names)) and all(self.match(a, inner[x], sub, gens) for a, x in zip(n.args, names))
            if d is not None and d.k != "alias":
                return t[0] == "nom" and t[1] is d and all(self.match(a, x, sub, gens) for a, x in zip(n.args, t[2]))
            if d is None and n.args:                                                           # a container that is not known here
                return False
            try:
                return self.ty(n, sub) == t
            except No:                                                                     # a type that is not known here
                return False
        if n.k in ("trun", "tarr"):
            if t[0] in RUNS:
                if n.k == "tarr" and t[0] == "arr" and n.n.k == "name" and n.n.name in gens:
                    sub[n.n.name] = ("num", t[2])
                return self.match(n.el, t[1], sub, gens)
            return n.k == "trun" and t in ("str", "string") and self.match(n.el, "u8", sub, gens)
        if n.k == "tmut":
            return self.match(n.ty, t, sub, gens)
        if n.k == "topt":
            return t[0] == "opt" and self.match(n.ty, t[1], sub, gens)
        if n.k == "tres":
            return t[0] == "res" and (n.ok is None or self.match(n.ok, t[1], sub, gens))
        if n.k == "ttup":
            return t == "unit" if not n.items else t[0] == "tup" and len(t[1]) == len(n.items) and all(self.match(a, x, sub, gens) for a, x in zip(n.items, t[1]))
        return False

    def fields(self, t):
        d = t[1]
        sub = dict(zip((g.name for g in d.gens), t[2]))
        sub["Self"] = t
        save, self.cur, mod, self.mod = self.cur, None, self.mod, d.mod
        r = [(f.name or "f%d" % i, self.ty(f.ty, sub), f.default) for i, f in enumerate(d.fields)]
        self.cur, self.mod = save, mod
        return r

    def variants(self, t):
        d = t[1]
        sub = dict(zip((g.name for g in d.gens), t[2]))
        save, self.cur, mod, self.mod = self.cur, None, self.mod, d.mod
        r = [(v.name, [(f.name or "f%d" % i, self.ty(f.ty, sub)) for i, f in enumerate(v.fields)], v) for v in d.variants]
        self.cur, self.mod = save, mod
        return r

    def ct(self, t):
        if isinstance(t, str):
            return CNAME[t] if t in CNAME else self.no("no C type for %s" % t)
        if t[0] == "mrun":
            t = ("run", t[1])
        if t[0] in ("mut", "ptr"):
            return self.ct(t[1]) + " *"
        if t in self.tnames:
            return self.tnames[t]
        k, nm = t[0], "T%d" % (len(self.tnames) + 1)
        self.tnames[t] = nm
        if k == "run":
            text = "typedef struct { %s *p; int64_t n; } %s;" % (self.ct(t[1]), nm)
        elif k == "list":
            text = "typedef struct { %s *p; int64_t n, cap; } %s;" % (self.ct(t[1]), nm)
        elif k == "arr":
            text = "typedef struct { %s a[%d]; } %s;" % (self.ct(t[1]), max(t[2], 1), nm)
        elif k == "opt":
            text = "typedef struct { bool some; %s v; } %s;" % (self.ct(t[1]), nm)
        elif k == "res":
            text = "typedef struct { bool ok; %sErr e; } %s;" % ("" if t[1] == "unit" else self.ct(t[1]) + " v; ", nm)
        elif k == "tup":
            text = "typedef struct { %s } %s;" % (" ".join("%s f%d;" % (self.ct(x), i) for i, x in enumerate(t[1])), nm)
        elif k == "tensor":
            text = "typedef struct { %s *p; int64_t d[%d]; } %s;" % (self.ct(t[1]), t[2], nm)
        elif k == "simd":
            text = "typedef %s %s __attribute__((vector_size(%d)));" % (self.ct(t[1]), nm, t[2] * bits(t[1]) // 8)
        elif k == "mask":
            text = "typedef int%d_t %s __attribute__((vector_size(%d)));" % (bits(t[1][1]), nm, t[1][2] * bits(t[1][1]) // 8)
        elif k == "nom":
            nm = self.tnames[t] = t[1].name + "_" + nm
            if t[1].k == "enum":
                vs = self.variants(t)
                u = "".join("struct { %s } v%d; " % (" ".join("%s %s;" % (self.ct(ft), fn) for fn, ft in fs), i) for i, (_, fs, _) in enumerate(vs) if fs)
                text = "typedef struct { int32_t tag; %s} %s;" % ("union { %s};" % u if u else "", nm)
            else:
                text = "typedef struct { %s } %s;" % (" ".join("%s %s;" % (self.ct(ft), fn) for fn, ft, _ in self.fields(t)) or "char none;", nm)
        else:
            self.no("type %s in C" % say(t))
        self.typedefs.append(text)
        return nm

    def big(self, t):
        """Is it passed by address?"""
        if t[0] == "arr":
            return t[2] * (INTS.get(t[1], 64) // 8) > 16
        if t[0] == "nom" and t[1].k == "struct":
            fs = self.fields(t)
            return len(fs) > 2 or any(self.big(f[1]) for f in fs)
        return t[0] == "tup" and any(self.big(x) for x in t[1])

    # ---- values that own memory: a place gives a copy as soon as one of the two may change --------------------
    def owns(self, t):
        if isinstance(t, str):
            return t == "string"
        if t not in self.own:
            self.own[t] = False
            k = t[0]
            self.own[t] = k in ("list", "tensor") or k in ("opt", "res", "arr") and self.owns(t[1]) or k == "tup" and any(self.owns(x) for x in t[1]) or \
                k == "nom" and (any(self.owns(f[1]) for f in self.fields(t)) if t[1].k == "struct" else any(self.owns(f[1]) for v in self.variants(t) for f in v[1]))
        return self.own[t]

    def dup(self, t, c):
        if t not in self.dups:
            nm = "dup_%d" % (len(self.dups) + 1)
            self.dups[t] = nm
            ct = self.ct(t)
            k = t if isinstance(t, str) else t[0]
            each = lambda p: "%s = %s; " % (p[0], self.dup(p[1], p[0])) if self.owns(p[1]) else ""
            if k == "string":
                s = "Text t = { 0 }; text_add(&t, a.p, a.n); return t;"
            elif k in ("list", "tensor"):
                n = "a.n" if k == "list" else " * ".join("a.d[%d]" % i for i in range(t[2]))
                el = self.ct(t[1])
                s = "int64_t n = %s; %s *p = ALLOC(%s, n, 0); if (n) memcpy(p, a.p, (size_t)n * sizeof *p); " % (n, el, el)
                s += "for (int64_t i = 0; i < n; i++) { %s} " % each(("p[i]", t[1])) if self.owns(t[1]) else ""
                s += "a.p = p; %sreturn a;" % ("a.cap = n; " if k == "list" else "")
            elif k == "opt":
                s = "if (a.some) { %s} return a;" % each(("a.v", t[1]))
            elif k == "res":
                s = "if (a.ok) { %s} return a;" % each(("a.v", t[1]))
            elif k == "arr":
                s = "for (int i = 0; i < %d; i++) { %s} return a;" % (t[2], each(("a.a[i]", t[1])))
            elif k == "tup":
                s = "".join(each(("a.f%d" % i, x)) for i, x in enumerate(t[1])) + "return a;"
            elif t[1].k == "struct":
                s = "".join(each(("a." + f[0], f[1])) for f in self.fields(t)) + "return a;"
            else:
                s = "switch (a.tag) { %s} return a;" % "".join("case %d: %sbreak; " % (i, "".join(each(("a.v%d.%s" % (i, fn), ft)) for fn, ft in v[1])) for i, v in enumerate(self.variants(t)) if v[1])
            self.protos.append("static %s %s(%s a);" % (ct, nm, ct))
            self.bodies.append("\nstatic %s %s(%s a) { %s }" % (ct, nm, ct, s))
        return "%s(%s)" % (self.dups[t], c)

    def root(self, e):
        while e.k in ("field", "index", "tupat", "mut", "paren"):
            e = e.place if e.k == "mut" else e.e
        return self.find(e.name) if e.k == "name" else None

    def taken(self, e, t, c, mut=True):
        """The value of e for somebody who keeps it."""
        if e is None or not self.owns(t) or not self.is_place(e):
            return c
        v = self.root(e)
        return self.dup(t, c) if mut or v is None or v.mut else c

    # ---- functions -------------------------------------------------------------------------------------------
    def instance(self, fn, sub, selft=None):
        key = (id(fn), tuple(sorted(sub.items(), key=lambda x: x[0])), selft)
        if key not in self.insts:
            base = "%s_%s%s" % (fn.mod.replace(".", "_"), (selft[1].name if selft[0] == "nom" else re.sub(r"\W+", "_", say(selft)).strip("_")) + "_" if selft else "", fn.name)
            nm, i = base, 2
            while nm in self.used:
                nm, i = "%s_%d" % (base, i), i + 1
            self.used.add(nm)
            s = dict(sub)
            if selft is not None:
                s["Self"] = selft
            it = Inst(fn, s, selft, nm, fn.mod)
            self.insts[key] = it
            save, self.cur, env, self.env = self.cur, it, self.env, [{}]
            if fn.slf:
                it.ptypes.append(("mut", selft) if fn.slf == "mut" and selft[0] != "mrun" else selft)
            for p in fn.params:
                t = self.ty(p.ty)
                if p.mut and t[0] == "run":
                    t = ("mrun", t[1])
                elif p.mut and t[0] not in ("mrun", "mut"):
                    t = ("mut", t)
                it.ptypes.append(t)
            it.ret = self.ty(fn.ret) if fn.ret is not None else "unit"
            self.cur, self.env = save, env
            self.queue.append(it)
        it = self.insts[key]
        if self.cur is not None and it not in self.cur.calls:
            self.cur.calls.append(it)
        return it

    def run(self):
        while self.queue:
            self.function(self.queue.pop())

    def param(self, t, c):
        """(text of the parameter, how the body names it)"""
        if t[0] == "mut":                                                                  # nobody else has this place while the call runs
            return "%s *restrict %s" % (self.ct(t[1]), c), Var(t[1], "(*%s)" % c, True, True)
        if self.big(t):
            return "const %s *%s" % (self.ct(t), c), Var(t, "(*(%s *)%s)" % (self.ct(t), c), False, True)
        return "%s %s" % (self.ct(t), c), Var(t, c, t[0] == "mrun", True)

    def function(self, it):
        save = self.cur, self.env, self.file, self.attempts, self.regions
        self.cur, fn = it, it.fn
        self.env, self.file, self.attempts, self.regions = [{}], fn.file, [], []
        ps = []
        for nm, t in zip((["self"] if fn.slf else []) + [p.name for p in fn.params], it.ptypes):
            if t[0] == "fn":
                self.env[-1][nm] = Var(("given", self.closures[it.sub["fn " + nm][1]], t), None)
                self.env[0].update(self.captured.get(it.sub["fn " + nm][1], {}))
                continue
            c = self.fresh(nm)
            text, v = self.param(t, c)
            ps.append(text)
            self.env[-1][nm] = v
        names = [a[0] for a in fn.attrs]
        head = "static %s%s %s(%s)" % ("inline __attribute__((always_inline)) " if "inline" in names else "__attribute__((noinline, cold)) " if "cold" in names else "",
                                       self.ct(it.ret), it.name, ", ".join(ps) or "void")
        if fn.body is None:
            if fn.name.startswith("rk_"):                                                  # a kernel of runtime/arm64, linked by who builds
                self.protos.append("%s %s(%s);" % (self.ct(it.ret), fn.name, ", ".join("int64_t" if t[0] == "ptr" else self.ct(t) for t in it.ptypes)))
            if fn.name in ("rt_secret_new", "rt_secret_close", "rt_wipe") or fn.name.startswith("rk_"):
                self.cur, self.env, self.file, self.attempts, self.regions = save
                return
            self.no("%s has no body" % it.name, fn)
        body = []
        if "noalloc" in fn.flags:
            body.append("NOALLOC(%d)" % fn.line)
        for cl in fn.clauses:
            if cl.k == "requires":
                body.append("CHECK(15, %s, %d);" % (self.cond(cl.e), cl.line))
        self.env.append({})
        body += self.body(fn.body.stmts, it.ret)
        self.protos.append(head + ";")
        self.bodies.append("\n%s {\n%s\n}" % (head, "\n".join("  " + x for x in body)))
        self.cur, self.env, self.file, self.attempts, self.regions = save

    def body(self, stmts, ret):
        """The statements of a function; its value is returned."""
        out, t, c = self.stmts(stmts, ret if ret != "unit" else None, ret == "unit", True)
        if ret == "unit" or t == "never":
            return out
        if c is None and ret == ("res", "unit"):
            return out + ["return (%s){ .ok = 1 };" % self.ct(ret)]
        if c is None:
            self.no("the function has no value at its end")
        return out + ["return %s;" % self.conv(t, ret, c, stmts[-1])]

    def find(self, nm):
        for e in reversed(self.env):
            if nm in e:
                return e[nm]
        return None

    # ---- statements ------------------------------------------------------------------------------------------
    def stmts(self, stmts, want, drop, last=False):
        """(C statements, type, value or None). last: the value leaves the function, its own variables end here."""
        out, t = [], "unit"
        for i, s in enumerate(stmts):
            self.line = s.line
            if i == len(stmts) - 1 and s.k == "do" and not drop:
                t, c = self.ex(s.e, want)
                if t == "never" or t == "unit":
                    out.append(c + ";")
                    return out, t, None
                if self.owns(t) and self.is_place(s.e):
                    v = self.root(s.e)
                    if not last or v is None or v.given:
                        c = self.taken(s.e, t, c)
                return out, t, c
            t = self.stmt(s, out)
        return out, t, None

    def block(self, b, want, drop):
        self.env.append({})
        r = self.stmts(b.stmts if b.k == "block" else [b if b.k in ("assign", "return", "break", "continue") else N("do", b, e=b)], want, drop)
        self.env.pop()
        return r

    def stmt(self, s, out):
        k = s.k
        if k == "let":
            return self.let(s, out)
        if k == "do":
            t, c = self.ex(s.e, None, True)
            if c:
                out.append("%s;" % (c if t not in LITS else "(void)0"))
            return t
        if k == "tlet":                                                                    # a table by its definition, ranges written
            self.env.append({})
            ns, vs = [], []
            for x in s.idx:
                if x.range is None or x.range.a is None or x.range.b is None:
                    self.no("a definition without written ranges", s)
                ns.append(self.exw(x.range.b, "int"))
            for x in s.idx:
                v = self.fresh(x.name)
                self.env[-1][x.name] = Var("int", v)
                vs.append(v)
            t, c = self.ex(s.value)
            self.env.pop()
            tt = ("tensor", t, len(ns))
            r, ds = self.fresh(s.name), [self.fresh("d") for _ in ns]
            at = vs[0]
            for v, d in zip(vs[1:], ds[1:]):
                at = "(%s) * %s + %s" % (at, d, v)
            size = " * ".join(ds)
            out += ["int64_t %s = %s;" % (d, n) for d, n in zip(ds, ns)]
            out.append("%s %s = { ALLOC(%s, %s, %d), { %s } };" % (self.ct(tt), r, self.ct(t), size, s.line, ", ".join(ds)))
            out.append(" ".join("for (int64_t %s = 0; %s < %s; %s++)" % (v, v, d, v) for v, d in zip(vs, ds)) + " %s.p[%s] = %s;" % (r, at, c))
            self.env[-1][s.name] = Var(tt, r, False)
            return "unit"
        if k == "assign":
            return self.assign(s, out)
        if k == "return":
            if self.attempts:                                                              # it ends the attempt; only errors are needed so far
                t, c = self.ex(s.e, None) if s.e is not None else ("unit", None)
                if t != "bad":
                    self.no("return of a value inside of attempt", s)
                out.append("%s = (@%s@){ .e = %s }; goto %s_end;" % (self.attempts[-1], self.attempts[-1], c, self.attempts[-1]))
                return "never"
            r = self.cur.ret
            if s.e is None:
                out.append("return;" if r == "unit" else "return (%s){ .ok = 1 };" % self.ct(r))
                return "never"
            t, c = self.ex(s.e, r)
            if t == "never":
                out.append(c + ";")
            elif t == "unit":
                out.append("%s; return%s;" % (c, "" if r == "unit" else " (%s){ .ok = 1 }" % self.ct(r)))
            else:
                v = self.root(s.e) if self.owns(t) and self.is_place(s.e) else None
                out.append("return %s;" % self.conv(t, r, self.dup(t, c) if v is not None and v.given else c, s))
            return "never"
        if k in ("break", "continue"):
            if k == "break" and s.e is not None:
                self.no("break with a value", s)
            out.append("goto %s_%s;" % (k, s.label) if s.label else k + ";")
            return "never"
        if k == "while":
            if s.cond.k == "cond":
                self.env.append({})
                pre, c = self.test(s.cond)
                out.append("for (;;) {")
                out += ["  " + x for x in pre]
                out.append("  if (!(%s)) break;" % c)
                self.loop(s, out)
                self.env.pop()
            else:
                out.append("while (%s) {" % self.cond(s.cond))
                self.loop(s, out)
            return "unit"
        if k == "loop":
            out.append("for (;;) {")
            self.loop(s, out)
            return "unit" if self.leaves(s.body.stmts, s.label) else "never"
        if k == "for":
            return self.for_(s, out)
        if k == "assert":
            if s.cond.k == "bin" and s.cond.op == "==":
                s.cond.want = None
                (ta, a), (tb, b) = self.pair(s.cond)
                if ta in INTS:
                    va, vb = self.fresh("a"), self.fresh("b")
                    out.append("{ %s %s = %s, %s = %s; if (%s != %s) { fprintf(stderr, \"line %d: %%lld is not %%lld\\n\", (long long)%s, (long long)%s); trap(16, %d); } }" % (
                        self.ct(ta), va, a, vb, b, va, vb, s.line, va, vb, s.line))
                    return "unit"
            self.env.append({})
            pre, c = self.test(s.cond)
            self.env.pop()
            out.append("{ %s ASSERT(%s, %d); }" % (" ".join(pre), c, s.line))
            return "unit"
        self.no("statement %s" % k, s)

    def leaves(self, stmts, label):
        """Does a break end this loop?"""
        def walk(n, depth):
            if isinstance(n, (list, tuple)):
                return any(walk(x, depth) for x in n)
            if not isinstance(n, N):
                return False
            if n.k == "break":
                return depth == 0 if n.label is None else n.label == label
            d = depth + (n.k in ("for", "while", "loop"))
            return any(walk(v, d) for a, v in n.__dict__.items() if a not in ("k", "line", "col"))
        return walk(stmts, 0)

    def loop(self, s, out):
        self.env.append({})
        for i in s.inv:
            out.append("  CHECK(17, %s, %d);" % (self.cond(i.e if hasattr(i, "e") else i), i.line))
        body, _, _ = self.stmts(s.body.stmts, None, True)
        self.env.pop()
        out.extend("  " + x for x in body)
        if s.label:
            out.append("  continue_%s:;" % s.label)
        out.append("}")
        if s.label:
            out.append("break_%s:;" % s.label)

    def declare(self, nm, t, c, out, mut=False):
        if t in LITS:
            t, c = ("int", self.lit("int", c, None)) if t == "ilit" else ("f64", self.lit("f64", c, None))
        v = self.fresh(nm)
        out.append("%s %s = %s;" % (self.ct(t), v, c))
        self.env[-1][nm] = Var(t, v, mut)

    def let(self, s, out):
        want = self.ty(s.ty) if s.ty is not None else None
        p, e = s.pat, s.value
        if e is not None and e.k == "closure" and p.k == "pname":                      # used where it is called
            self.env[-1][p.name] = Var(("given", e, None), None)
            return "unit"
        if e is not None and e.k == "mut" and p.k == "pname":                          # a second name for a place
            t, c = self.place(e.place)
            v = self.fresh(p.name)
            if t[0] in ("mrun", "run"):
                out.append("%s %s = %s;" % (self.ct(t), v, c))
                self.env[-1][p.name] = Var(("mrun", t[1]), v, True)
            else:
                out.append("%s *%s = &%s;" % (self.ct(t), v, c))
                self.env[-1][p.name] = Var(t, "(*%s)" % v, True)
            return "unit"
        if e is None:
            v = self.fresh(p.name)
            out.append("%s %s;" % (self.ct(want), v))
            self.env[-1][p.name] = Var(want, v, True)
            return "unit"
        if want is None and s.mut and p.k == "pname" and e.k in ("list", "repeat", "str", "fstr"):
            want = ("list", None) if e.k in ("list", "repeat") else "string"
        t, c = self.ex(e, want)
        if t == "never":
            out.append(c + ";")
            return "never"
        if s.els is not None:
            v = self.fresh("o")
            out.append("%s %s = %s;" % (self.ct(t), v, c))
            pre = []
            test = self.pat(p, t, v, pre)
            out += pre
            body, bt, _ = self.block(s.els, None, True)
            out.append("if (!(%s)) { %s }" % (test, " ".join(body)))
            return "unit"
        if want is not None and want != ("list", None):
            if t != want:
                c, t = self.conv(t, want, c, e), want
            elif self.owns(t):
                c = self.taken(e, t, c, s.mut)
        elif t[0] == "seq":
            c, t = self.collect(t[1], None, out)
        elif self.owns(t):
            c = self.taken(e, t, c, s.mut)
        if p.k == "pname" and p.sub is None:
            if t == "unit":
                self.no("a name for nothing", s)
            self.declare(p.name, t, c, out, s.mut)
            return "unit"
        if t == "unit":
            out.append(c + ";")
            return "unit"
        v = self.fresh("t")
        out.append("%s %s = %s;" % (self.ct(t), v, c))
        self.bind(p, t, v, out, s.mut)
        return "unit"

    def bind(self, p, t, c, out, mut=False):
        """A pattern that always fits."""
        if p.k == "pwild":
            out.append("(void)(%s);" % c if t != "unit" and c is not None else "")
        elif p.k == "pname" and p.sub is None:
            if t[0] == "pair":
                self.no("a name for a pair of a chain", p)
            self.declare(p.name, t, c, out, mut or p.mut)
        elif p.k == "ptup" and t[0] == "pair":
            for q, (x, y) in zip(p.items, t[1]):
                self.bind(q, x, y, out, mut)
        elif p.k == "ptup" and t[0] == "tup":
            v = self.fresh("t")
            out.append("%s %s = %s;" % (self.ct(t), v, c))
            for i, q in enumerate(p.items):
                self.bind(q, t[1][i], "%s.f%d" % (v, i), out, mut)
        else:
            pre = []
            v = self.fresh("t")
            test = self.pat(p, t, v, pre)
            out.append("%s %s = %s;" % (self.ct(t), v, c))
            out += pre
            out.append("if (!(%s)) trap(16, %d);" % (test, p.line))

    def assign(self, s, out):
        p, op = s.place, s.op
        while p.k == "paren":
            p = p.e
        if p.k == "tuple":
            ts = [self.place(x)[0] for x in p.items]
            t, c = self.ex(s.value, ("tup", tuple(ts)))
            v = self.fresh("t")
            out.append("%s %s = %s;" % (self.ct(t), v, c))
            for i, x in enumerate(p.items):
                out.append("%s = %s;" % (self.place(x)[1], self.conv(t[1][i], ts[i], "%s.f%d" % (v, i), s)))
            return "unit"
        if p.k == "name" and p.name == "_":
            t, c = self.ex(s.value, None)
            out.append("(void)(%s);" % c)
            return "unit"
        if p.k == "index" and len(p.idx) == 1 and p.idx[0].k == "range":                   # a part of a run
            t, c = self.place(p)
            if op != "=":
                self.no("%s on a part of a run" % op, s)
            el = t[1]
            tv, v = self.ex(s.value, ("run", el))
            a, b = self.fresh("a"), self.fresh("b")
            if tv[0] == "arr":                                                             # x[i..i + 8] = v.to_le_bytes()
                out.append("{ %s %s = %s; %s %s = %s; CHECK(10, %s.n == %d, %d); memcpy(%s.p, %s.a, sizeof %s.a); }" % (
                    self.ct(tv), b, v, self.ct(("run", el)), a, c, a, tv[2], s.line, a, b, b))
                return "unit"
            out.append("{ %s %s = %s, %s = %s; CHECK(10, %s.n == %s.n, %d); memmove(%s.p, %s.p, (size_t)%s.n * sizeof *%s.p); }" % (
                self.ct(("run", el)), b, self.conv(tv, ("run", el), v, s.value), a, c, a, b, s.line, a, b, a, a))
            return "unit"
        t, c = self.place(p)
        if op == "=":
            v = self.root(p)
            if self.regions and self.owns(t) and not any(v is x for e in self.env[self.regions[-1]:] for x in e.values()):
                self.no("a new value for a variable outside of the region", s)
            tv, v = self.ex(s.value, t)
            if tv == "never":
                out.append(v + ";")
                return "never"
            out.append("%s = %s;" % (c, self.conv(tv, t, self.taken(s.value, tv, v), s.value)))
            return "unit"
        o, q, e = op[:-1], self.fresh("q"), self.fresh("e")
        if t == "string":
            tv, v = self.ex(s.value, None)
            if tv == "char" or tv == "u8":
                out.append("{ uint8_t %s = (uint8_t)(%s); text_add(&%s, &%s, 1); }" % (e, v, c, e))
            else:
                out.append("{ Str %s = %s; text_add(&%s, %s.p, %s.n); }" % (e, self.conv(tv, "str", v, s), c, e, e))
            return "unit"
        fake = N("bin", s, op=o, a=N("raw", s, ty=t, c="(*%s)" % q), b=N("raw", s, ty=None, c=e))
        tv, v = self.ex(s.value, t if o not in ("<<", ">>") and (is_num(t) or t[0] == "simd") else None)
        if tv in LITS:
            fake.b = N("int" if tv == "ilit" else "float", s, v=v)
            out.append("{ %s *%s = &%s; *%s = %s; }" % (self.ct(t), q, c, q, self.exw(fake, t)))
            return "unit"
        fake.b.ty = tv
        out.append("{ %s %s = %s; %s *%s = &%s; *%s = %s; }" % (self.ct(tv), e, v, self.ct(t), q, c, q, self.exw(fake, t)))
        return "unit"

    def for_(self, s, out):
        self.env.append({})
        sq = self.seq(s.seq)
        out.append("{")
        out += sq.setup
        i, n = self.fresh("i"), self.fresh("n")
        out.append("for (int64_t %s = 0, %s = %s; %s < %s; %s++) {" % (i, n, sq.n, i, n, i))
        t, c = sq.at(i)
        pre = []
        if t[0] == "place":                                                                # for x in mut xs
            self.env[-1][s.pat.name] = Var(t[1], c, True)
        elif t[0] == "pair" and t[1][1][0][0] == "place" and s.pat.k == "ptup":            # for (i, x) in mut xs.enumerate()
            self.bind(s.pat.items[0], *t[1][0], pre)
            self.env[-1][s.pat.items[1].name] = Var(t[1][1][0][1], t[1][1][1], True)
        else:
            self.bind(s.pat, t, c, pre)
        out += ["  " + x for x in pre]
        self.loop(s, out)
        out.append("}")
        self.env.pop()
        return "unit"

    # ---- sequences -------------------------------------------------------------------------------------------
    def seq(self, n):
        """What `for` runs over, and chains."""
        while n.k == "paren":
            n = n.e
        if n.k == "range":
            a = self.exw(n.a, "int") if n.a is not None else "0"
            va, vb = self.fresh("a"), self.fresh("b")
            if n.b is None:
                return Seq(["int64_t %s = %s;" % (va, a)], "INT64_MAX - %s" % va, lambda i: ("int", "(%s + %s)" % (va, i)))
            b = self.exw(n.b, "int")
            return Seq(["int64_t %s = %s, %s = %s%s;" % (va, a, vb, b, " + 1" if n.incl else "")], "(%s > %s ? %s - %s : 0)" % (vb, va, vb, va), lambda i: ("int", "(%s + %s)" % (va, i)))
        if n.k == "mut":
            e = n.place
            if e.k == "call" and e.f.k == "field" and e.f.name in ("chunks", "enumerate"):
                t, c = self.place(e.f.e)
                r = self.fresh("r")
                setup = ["%s %s = %s;" % (self.ct(("run", t[1])), r, self.conv(t, ("mrun", t[1]), c, e.f.e))]
                if e.f.name == "enumerate":
                    return Seq(setup, r + ".n", lambda i: (("pair", [("int", i), (("place", t[1]), "%s.p[%s]" % (r, i))]), None))
                k = self.fresh("k")
                setup.append("int64_t %s = %s; CHECK(15, %s >= 1, %d);" % (k, self.exw(e.args[0].e, "int"), k, n.line))
                rt = ("mrun", t[1])
                return Seq(setup, "((%s.n + %s - 1) / %s)" % (r, k, k), lambda i: (rt, "((%s){ %s.p + %s * %s, MINOF(%s, %s.n - %s * %s) })" % (self.ct(rt), r, i, k, k, r, i, k)))
            t, c = self.place(e)
            r = self.fresh("r")
            return Seq(["%s %s = %s;" % (self.ct(("run", t[1])), r, self.conv(t, ("mrun", t[1]), c, e))], r + ".n", lambda i: (("place", t[1]), "%s.p[%s]" % (r, i)))
        t, c = self.ex(n)
        return self.as_seq(t, c, n)

    def as_seq(self, t, c, n):
        if t[0] == "seq":
            return t[1]
        if t in ("str", "string"):
            self.no("a loop over text: take its bytes", n)
        if t[0] not in RUNS:
            self.no("a loop over %s" % say(t), n)
        r = self.fresh("r")
        if t[0] == "arr" and not self.is_place(n):
            return Seq(["%s %s = %s;" % (self.ct(t), r, c)], str(t[2]), lambda i: (t[1], "%s.a[%s]" % (r, i)))
        return Seq(["%s %s = %s;" % (self.ct(("run", t[1])), r, self.conv(t, ("run", t[1]), c, n))], r + ".n", lambda i: (t[1], "%s.p[%s]" % (r, i)))

    def apply(self, f, args, want=None, drop=False):
        """A closure called with values, in place: (statements, type, value)"""
        if f.k != "closure":
            if f.k == "name" and len(args) == 1:
                g = self.fn_find(f.name)
                if g is not None:
                    it = self.instance(g, {})
                    return [], it.ret, "%s(%s)" % (it.name, self.conv(args[0][0], it.ptypes[0], args[0][1], f))
            self.no("a closure is wanted here", f)
        self.env.append({})
        out = []
        for (p, ty), (t, c) in zip(f.params, args):
            self.bind(p, t, c, out)
        b, t, v = self.block(f.body, want, drop)
        self.env.pop()
        return out + b, t, v

    def chain(self, sq, name, n):
        """Lazy steps: a new sequence, or None"""
        a = [x.e for x in n.args]
        if name == "map":
            def at(i):
                s, t, v = self.apply(a[0], [sq.at(i)])
                if t in LITS:
                    t, v = ("int", self.lit("int", v, n)) if t == "ilit" else ("f64", self.lit("f64", v, n))
                return t, "({ %s %s; })" % (" ".join(s), v) if s else v
            return Seq(sq.setup, sq.n, at)
        if name == "enumerate":
            return Seq(sq.setup, sq.n, lambda i: (("pair", [("int", i), sq.at(i)]), None))
        if name == "rev":
            v = self.fresh("n")
            return Seq(sq.setup + ["int64_t %s = %s;" % (v, sq.n)], v, lambda i: sq.at("(%s - 1 - %s)" % (v, i)))
        if name in ("step_by", "skip", "take"):
            k, v = self.fresh("k"), self.fresh("n")
            s = sq.setup + ["int64_t %s = %s, %s = %s;" % (k, self.exw(a[0], "int"), v, sq.n)]
            if name == "step_by":
                return Seq(s, "((%s + %s - 1) / %s)" % (v, k, k), lambda i: sq.at("(%s * %s)" % (i, k)))
            if name == "take":
                return Seq(s, "MINOF(%s, %s)" % (k, v), sq.at)
            return Seq(s, "MAXOF(%s - %s, (int64_t)0)" % (v, k), lambda i: sq.at("(%s + %s)" % (i, k)))
        if name == "zip":
            o = self.seq(a[0])
            return Seq(sq.setup + o.setup, "MINOF((int64_t)(%s), (int64_t)(%s))" % (sq.n, o.n), lambda i: (("pair", [sq.at(i), o.at(i)]), None))
        return None

    def end(self, sq, name, n, want):
        """What ends a chain: (type, value) or None"""
        a = [x.e for x in n.args]
        i, r, m = self.fresh("i"), self.fresh("r"), self.fresh("n")
        head = "%s int64_t %s = %s; " % (" ".join(sq.setup), m, sq.n)
        walk = "for (int64_t %s = 0; %s < %s; %s++) " % (i, i, m, i)
        t, c = sq.at(i)
        if name in ("collect", "to_list"):
            out = []
            c, t = self.collect(sq, want[1] if want is not None and want[0] == "list" else None, out)
            return t, "({ %s %s; })" % (" ".join(out), c)
        if name in ("sum", "count", "product"):
            rt = t if t in FLOATS or t == "u64" else "int"
            if name == "count":
                return "int", "({ %s %s; })" % (head, m)
            fake = N("bin", n, op="+" if name == "sum" else "*", a=N("raw", n, ty=rt, c=r), b=N("raw", n, ty=t, c=c))
            return rt, "({ %s%s %s = %d; %s%s = %s; %s; })" % (head, self.ct(rt), r, name != "sum", walk, r, self.exw(fake, rt), r)
        if name in ("max", "min"):
            rt = ("opt", t)
            return rt, "({ %s%s %s = { 0 }; %s{ %s x_ = %s; if (!%s.some || x_ %s %s.v) { %s.some = 1; %s.v = x_; } } %s; })" % (
                head, self.ct(rt), r, walk, self.ct(t), c, r, ">" if name == "max" else "<", r, r, r, r)
        if name in ("any", "all", "position"):
            s, _, v = self.apply(a[0], [(t, c)], "bool")
            if name == "position":
                rt = ("opt", "int")
                return rt, "({ %s%s %s = { 0 }; %s{ %s if (%s) { %s = (%s){ 1, %s }; break; } } %s; })" % (head, self.ct(rt), r, walk, " ".join(s), v, r, self.ct(rt), i, r)
            return "bool", "({ %sbool %s = %d; %s{ %s if (%s(%s)) { %s = %d; break; } } %s; })" % (head, r, name == "all", walk, " ".join(s), "!" if name == "all" else "", v, r, name == "any", r)
        if name == "fold":
            ta, va = self.ex(a[0], want)
            if ta in LITS:
                ta = want if want is not None and is_num(want) else "int" if ta == "ilit" else "f64"
                va = self.lit(ta, va, n)
            s, tv, v = self.apply(a[1], [(ta, r), (t, c)], ta)
            return ta, "({ %s%s %s = %s; %s{ %s %s = %s; } %s; })" % (head, self.ct(ta), r, va, walk, " ".join(s), r, self.conv(tv, ta, v, n), r)
        if name == "last":
            rt = ("opt", t)
            return rt, "({ %s%s %s = { 0 }; if (%s) { %s.some = 1; %s.v = %s; } %s; })" % (head, self.ct(rt), r, m, r, r, sq.at("(%s - 1)" % m)[1], r)
        return None

    def collect(self, sq, el, out):
        i, m, l = self.fresh("i"), self.fresh("n"), self.fresh("l")
        t, c = sq.at(i)
        if t[0] == "pair":
            ts = tuple(x[0] for x in t[1])
            c, t = "((%s){ %s })" % (self.ct(("tup", ts)), ", ".join(x[1] for x in t[1])), ("tup", ts)
        el = el or t
        lt = ("list", el)
        out += sq.setup
        out.append("int64_t %s = %s; %s %s = { ALLOC(%s, %s, %d), %s, %s };" % (m, sq.n, self.ct(lt), l, self.ct(el), m, self.line, m, m))
        out.append("for (int64_t %s = 0; %s < %s; %s++) %s.p[%s] = %s;" % (i, i, m, i, l, i, self.conv(t, el, self.dup(t, c) if self.owns(t) else c, None)))
        return l, lt

    # ---- places ----------------------------------------------------------------------------------------------
    def is_place(self, e):
        while e.k in ("field", "index", "tupat", "mut", "paren"):
            if e.k == "index" and e.idx and e.idx[0].k == "range":
                return False
            if e.k == "field" and self.static(e.e) is not None:
                return False
            e = e.place if e.k == "mut" else e.e
        return e.k == "name" and (self.find(e.name) is not None or self.const_find(e.name) is not None and self.number(self.const_find(e.name).value) is None)

    def place(self, n):
        if n.k in ("paren", "mut"):
            return self.place(n.e if n.k == "paren" else n.place)
        if n.k == "name":
            v = self.find(n.name)
            if v is None:
                return self.ex(n)
            return v.t, v.c
        if n.k in ("field", "tupat") and self.static(n.e) is None:
            t, c = self.place(n.e)
            return self.member(n, t, c)
        if n.k == "index":
            t, c = self.place(n.e)
            return self.index(n, t, c)
        return self.ex(n)

    def member(self, n, t, c):
        nm = n.name if n.k == "field" else n.i
        if t[0] == "tup" and n.k == "tupat":
            return t[1][nm], "%s.f%d" % (c, nm)
        if t[0] == "nom" and t[1].k == "struct":
            fs = self.fields(t)
            if n.k == "tupat":
                return fs[nm][1], "%s.%s" % (c, fs[nm][0])
            for f in fs:
                if f[0] == nm:
                    return f[1], "%s.%s" % (c, nm)
        if t == "err" and nm in ("text", "kind"):
            return {"text": ("str", c + ".text"), "kind": ("kind", c + ".kind")}[nm]
        if t[0] == "tensor" and nm == "items":
            return self.tensor_method(t, c, "flatten", [], n)
        if t[0] == "tensor" and nm == "shape":
            return ("arr", "int", t[2]), "(*(%s *)%s.d)" % (self.ct(("arr", "int", t[2])), c)
        self.no("%s has no field %s" % (say(t), nm), n)

    def index(self, n, t, c):
        if t[0] == "tensor":
            if len(n.idx) == 1 and t[2] == 2 and n.idx[0].k != "range":                    # one row
                return ("mrun", t[1]), "((%s){ %s.p + IDX(%s, %s.d[0], %d) * %s.d[1], %s.d[1] })" % (self.ct(("run", t[1])), c, self.exw(n.idx[0], "int"), c, n.line, c, c)
            at = None
            for i, x in enumerate(n.idx):
                j = "IDX(%s, %s.d[%d], %d)" % (self.exw(x, "int"), c, i, n.line)
                at = j if at is None else "(%s) * %s.d[%d] + %s" % (at, c, i, j)
            return t[1], "%s.p[%s]" % (c, at)
        if t[0] == "simd":
            return t[1], "%s[IDX(%s, %d, %d)]" % (c, self.exw(n.idx[0], "int"), t[2], n.line)
        if t not in ("str", "string") and t[0] not in RUNS:
            self.no("an index on %s" % say(t), n)
        x = n.idx[0]
        ln = str(t[2]) if t[0] == "arr" else c + ".n"
        base = c + (".a" if t[0] == "arr" else ".p")
        el = "u8" if t in ("str", "string") else t[1]

        def bound(b, default):
            if b is None:
                return default
            if b.k == "fromend":
                return "(%s - %s)" % (ln, self.exw(b.e, "int"))
            tb, cb = self.ex(b, "int")
            return "(int64_t)(%s)" % cb if tb == "u64" else self.conv(tb, "int", cb, b)              # an index may be a u64
        if x.k == "range":
            a, b = bound(x.a, "0"), bound(x.b, ln)
            rt = "str" if t in ("str", "string") else ("mrun" if t[0] != "run" else "run", el)
            va, vb = self.fresh("a"), self.fresh("b")
            return rt, "({ int64_t %s = %s, %s = %s%s; PART(%s, %s, %s, %d); (%s){ (%s *)%s + %s, %s - %s }; })" % (
                va, a, vb, b, " + 1" if x.incl else "", va, vb, ln, n.line, self.ct(rt), self.ct(el), base, va, vb, va)
        if t in ("str", "string"):
            self.no("s[i] of a text", n)
        if t[0] == "arr" and x.k == "int" and x.v < t[2]:
            return el, "%s[%d]" % (base, x.v)
        return el, "%s[IDX(%s, %s, %d)]" % (base, bound(x, None), ln, n.line)

    # ---- expressions -----------------------------------------------------------------------------------------
    def ex(self, n, want=None, drop=False):
        self.line = n.line
        m = getattr(self, "e_" + n.k, None)
        if m is None:
            self.no("expression %s" % n.k, n)
        if n.k in ("if", "block", "match"):
            return m(n, want, drop)
        return m(n, want)

    def exw(self, n, want):
        """The value in a wanted type, for somebody who keeps it."""
        t, c = self.ex(n, want)
        return self.conv(t, want, self.taken(n, t, c, False) if want is None or self.owns(want) else c, n)

    def cond(self, n):
        t, c = self.ex(n, "bool")
        if t != "bool":
            self.no("a condition is wanted, found %s" % say(t), n)
        return c

    def test(self, n):
        """(declarations, condition) of a condition that may bind names in the scope that is open."""
        if n.k != "cond":
            return [], self.cond(n)
        pre, cs = [], []
        for p in n.parts:
            if p.k != "letcond":
                cs.append(self.cond(p))
                continue
            t, c = self.ex(p.value)
            v = self.fresh("o")
            pre.append("%s %s;" % (self.ct(t), v))
            cs.append("(%s = %s, %s)" % (v, c, self.pat(p.pat, t, v, pre)))
        return pre, " && ".join(cs)

    def conv(self, t, want, c, n):
        if t == want or want is None or t == "never":
            return c
        if t in LITS and is_num(want):
            return self.lit(want, c, n)
        if t == "ilit" and want == "char":
            return str(c)
        if is_num(t) and is_num(want):
            if t in INTS and want in FLOATS:
                return "(%s)(%s)" % (CNAME[want], c)
            if t == "f32" and want == "f64":
                return "(double)(%s)" % c
            if t in INTS and want in INTS:
                if INTS[want] > INTS[t] and (signed(want) or not signed(t)):
                    return "(%s)(%s)" % (CNAME[want], c)
                if t == "int" and want != "u64":
                    return "NARROW(%s, %s, %d)" % (CNAME[want], c, n.line if n is not None else self.line)
            self.no("%s where %s is wanted: write %s(x)" % (t, want, want), n)
        if t == "char" and want == "int":
            return "(int64_t)(%s)" % c
        if t == "char" and want == "u8" or t == "u8" and want == "char":
            return "(%s)(%s)" % (CNAME[want], c)
        if want == "str" and t == "string":
            return "text_str(%s)" % c
        if want == "string" and t == "str":
            v = self.fresh("s")
            return "({ Str %s = %s; Text t_ = { 0 }; text_add(&t_, %s.p, %s.n); t_; })" % (v, c, v, v)
        if want == "str" and t in ("char", "u8"):
            return "((Str){ (uint8_t[1]){ (uint8_t)(%s) }, 1 })" % c
        line = n.line if n is not None else self.line
        if isinstance(want, tuple):
            k = want[0]
            el = "u8" if t in ("str", "string") else t[1] if isinstance(t, tuple) and t[0] in RUNS else None
            if k in ("run", "mrun") and el is not None:
                if el != want[1]:
                    self.no("%s where %s is wanted" % (say(t), say(want)), n)
                rt = self.ct(want)
                if t[0] in ("run", "mrun"):
                    return c
                if t[0] == "arr":
                    if n is not None and self.is_place(n):
                        return "((%s){ %s.a, %d })" % (rt, c, t[2])
                    return "((%s){ (%s[1]){ %s }[0].a, %d })" % (rt, self.ct(t), c, t[2])
                v = self.fresh("l")
                return "({ %s %s = %s; (%s){ (%s *)%s.p, %s.n }; })" % (self.ct(t), v, c, rt, self.ct(el), v, v)
            if k == "run" and t[0] == "tensor":
                return "((%s){ %s.p, %s })" % (self.ct(want), c, " * ".join("%s.d[%d]" % (c, i) for i in range(t[2])))
            if k == "list" and el is not None and (want[1] is None or el == want[1]):
                r, l = self.fresh("r"), self.fresh("l")
                rt, lt = ("run", el), ("list", el)
                return "({ %s %s = %s; %s %s = { ALLOC(%s, %s.n, %d), %s.n, %s.n }; if (%s.n) memcpy(%s.p, %s.p, (size_t)%s.n * sizeof *%s.p); %s; })" % (
                    self.ct(rt), r, self.conv(t, rt, c, n), self.ct(lt), l, self.ct(el), r, line, r, r, r, l, r, r, r, l)
            if k == "arr" and el is not None and el == want[1]:
                r, l = self.fresh("r"), self.fresh("a")
                rt = ("run", el)
                return "({ %s %s = %s; CHECK(10, %s.n == %d, %d); %s %s; memcpy(%s.a, %s.p, sizeof %s.a); %s; })" % (
                    self.ct(rt), r, self.conv(t, rt, c, n), r, want[2], line, self.ct(want), l, l, r, l, l)
            if k == "opt":
                if t == "none":
                    return "((%s){ 0 })" % self.ct(want)
                return "((%s){ 1, %s })" % (self.ct(want), self.conv(t, want[1], c, n))
            if k == "res":
                if t == "bad":
                    return "((%s){ .e = %s })" % (self.ct(want), c)
                if want[1] == "unit":
                    return "({ %s; (%s){ .ok = 1 }; })" % (c, self.ct(want))
                return "((%s){ .ok = 1, .v = %s })" % (self.ct(want), self.conv(t, want[1], c, n))
            if k == "tup" and t[0] == "tup" and len(t[1]) == len(want[1]):
                v = self.fresh("t")
                return "({ %s %s = %s; (%s){ %s }; })" % (self.ct(t), v, c, self.ct(want), ", ".join(self.conv(x, y, "%s.f%d" % (v, i), n) for i, (x, y) in enumerate(zip(t[1], want[1]))))
            if k == "simd" and t in LITS:
                return "((%s){ 0 } + %s)" % (self.ct(want), self.lit(want[1], c, n))
        self.no("%s where %s is wanted" % (say(t), say(want)), n)

    def lit(self, t, v, n):
        if t in INTS:
            if not isinstance(v, int):
                self.no("a float constant where %s is wanted" % t, n)
            lo, hi = (-(1 << (INTS[t] - 1)), (1 << (INTS[t] - 1)) - 1) if signed(t) else (0, (1 << INTS[t]) - 1)
            if not lo <= v <= hi:
                self.no("the constant %d does not fit into %s" % (v, t), n)
            if t == "int" and v == lo:
                return "INT64_MIN"
            s = "%d%s" % (v, "ull" if t == "u64" else "u" if t == "u32" else "ll" if t == "int" else "")
            return "((%s)%s)" % (CNAME[t], s)
        return "((%s)%s)" % (CNAME[t], float(v).hex())

    def e_raw(self, n, want):
        return n.ty, n.c

    def e_int(self, n, want):
        return "ilit", n.v

    def e_float(self, n, want):
        return "flit", n.v

    def e_bool(self, n, want):
        return "bool", "true" if n.v else "false"

    def e_char(self, n, want):
        v = n.v if isinstance(n.v, int) else ord(n.v)
        if want == "str":
            return "str", "STR(%s)" % self.quote(chr(v).encode())
        return ("u8", "((uint8_t)%d)" % v) if want == "u8" or want is None and v < 128 else ("char", str(v))

    def e_none(self, n, want):
        if want is not None and want[0] == "opt":
            return want, "((%s){ 0 })" % self.ct(want)
        return "none", "0"

    def e_unit(self, n, want):
        return "unit", "(void)0"

    @staticmethod
    def quote(b):
        return '"%s"' % "".join(chr(x) if 32 <= x < 127 and x not in (34, 92, 63) else "\\%03o" % x for x in b)

    def e_str(self, n, want):
        b = n.v.encode() if isinstance(n.v, str) else bytes(n.v)
        c = "STR(%s)" % self.quote(b)
        return ("string", self.conv("str", "string", c, n)) if want == "string" else ("str", c)

    def e_bytes(self, n, want):
        b = bytes(n.v)
        t = ("arr", "u8", len(b))
        return t, "(*(%s *)%s)" % (self.ct(t), self.quote(b or b"\0"))

    def e_fstr(self, n, want):
        v = self.fresh("s")
        out = ["Text %s = { 0 };" % v]
        for p in n.parts:
            if p[0] == "text":
                b = p[1].encode()
                out.append("text_add(&%s, %s, %d);" % (v, self.quote(b), len(b)))
                continue
            _, e, src, echo, fmt = p
            if echo:
                out.append("text_add(&%s, %s, %d);" % (v, self.quote(src.encode() + b"="), len(src.encode()) + 1))
            t, c = self.ex(e)
            if t in LITS:
                t, c = "int", self.lit("int", c, n)
            out.append(self.show(t, c, "&" + v, self.format(fmt, n), False))
        return ("string", "({ %s %s; })" % (" ".join(out), v)) if want == "string" else ("str", "({ %s text_str(%s); })" % (" ".join(out), v))

    def format(self, f, n):
        if not f:
            return None
        m = re.match(r"(?:(.)?([<>^]))?(#?)(0?)(\d*)([xXbo]?)$", f if isinstance(f, str) else str(f))
        if not m:
            self.no("the format %r" % (f,), n)
        return m

    def show(self, t, c, to, m, inner=True):
        """A statement that appends a value to a text."""
        fill, al, width, zero, kind = "' '", "0", "0", "0", "0"
        if m is not None:
            fill, al = "'%s'" % (m.group(1) or " "), "'%s'" % m.group(2) if m.group(2) else "0"
            width, zero, kind = m.group(5) or "0", "1" if m.group(4) else "0", "'%s'" % m.group(6) if m.group(6) else "0"
        v = self.fresh("v")
        if t in INTS:
            if signed(t):
                return "{ int64_t %s = %s; text_num(%s, %s < 0 ? -(uint64_t)%s : (uint64_t)%s, %s < 0, %s, %s, %s, %s, %s); }" % (v, c, to, v, v, v, v, fill, al, width, zero, kind)
            return "text_num(%s, %s, false, %s, %s, %s, %s, %s);" % (to, c, fill, al, width, zero, kind)
        if t in ("str", "string"):
            q = 'text_add(%s, "\\"", 1); ' % to if inner else ""
            return "{ Str %s = %s; %stext_place(%s, (const char *)%s.p, %s.n, %s, %s, %s, false); %s}" % (v, self.conv(t, "str", c, None), q, to, v, v, fill, al, width, q)
        if t == "bool":
            return "{ bool %s = %s; text_add(%s, %s ? \"true\" : \"false\", %s ? 4 : 5); }" % (v, c, to, v, v)
        if t == "kind":
            return "{ static const char *const names_[] = { %s }; const char *%s = names_[%s]; text_add(%s, %s, (int64_t)strlen(%s)); }" % (", ".join('"%s"' % x for x in KINDS), v, c, to, v, v)
        if t == "err":
            return "{ Str %s = (%s).text; text_add(%s, %s.p, %s.n); }" % (v, c, to, v, v)
        if t[0] in RUNS:
            i = self.fresh("i")
            r = ("run", t[1])
            return "{ %s %s = %s; text_add(%s, \"[\", 1); for (int64_t %s = 0; %s < %s.n; %s++) { if (%s) text_add(%s, \", \", 2); %s } text_add(%s, \"]\", 1); }" % (
                self.ct(r), v, self.conv(t, r, c, None), to, i, i, v, i, i, to, self.show(t[1], "%s.p[%s]" % (v, i), to, None), to)
        if t[0] == "tup":
            return "{ %s %s = %s; text_add(%s, \"(\", 1); %s text_add(%s, \")\", 1); }" % (
                self.ct(t), v, c, to, " ".join(('text_add(%s, ", ", 2); ' % to if i else "") + self.show(x, "%s.f%d" % (v, i), to, None) for i, x in enumerate(t[1])), to)
        if t[0] == "opt":
            return "{ %s %s = %s; if (%s.some) { text_add(%s, \"Some(\", 5); %s text_add(%s, \")\", 1); } else text_add(%s, \"None\", 4); }" % (
                self.ct(t), v, c, v, to, self.show(t[1], v + ".v", to, None), to, to)
        im = self.method_find(t, "show") if t[0] == "nom" else None
        if im is not None:
            it = self.instance(im[0], im[1], t)
            a = "(%s[1]){ %s }" % (self.ct(t), c) if self.big(t) else c
            return "%s(%s, %s);" % (it.name, a, to)
        if t[0] == "nom" and t[1].k == "struct":
            fs = self.fields(t)
            return "{ %s %s = %s; text_add(%s, \"%s(\", %d); %s text_add(%s, \")\", 1); }" % (self.ct(t), v, c, to, t[1].name, len(t[1].name) + 1, " ".join(
                'text_add(%s, "%s%s: ", %d); %s' % (to, ", " if i else "", f[0], len(f[0]) + 2 + 2 * (i > 0), self.show(f[1], "%s.%s" % (v, f[0]), to, None)) for i, f in enumerate(fs)), to)
        self.no("print of %s" % say(t))

    def e_paren(self, n, want):
        return self.ex(n.e, want)

    def fn_find(self, nm, mod=None):
        m = mod or (self.cur.mod if self.cur else self.mod)
        return self.fns.get(m, {}).get(nm)

    def const_find(self, nm, mod=None):
        m = mod or (self.cur.mod if self.cur else self.mod)
        return self.consts.get(m, {}).get(nm)

    def e_name(self, n, want):
        nm = n.name
        v = self.find(nm)
        if v is not None:
            return v.t, v.c
        if self.cur and nm in self.cur.sub and self.cur.sub[nm][0] == "num":
            return "ilit", self.cur.sub[nm][1]
        d = self.const_find(nm)
        if d is not None:
            return self.const(d, want, n)
        if nm in BUILTIN:
            return "ilit", BUILTIN[nm]
        if nm in ("PI", "TAU", "E"):
            return "flit", {"PI": 3.141592653589793, "TAU": 6.283185307179586, "E": 2.718281828459045}[nm]
        vs = self.variant(nm, want)
        if vs is not None:
            return self.make(vs, [], n)
        if nm in KINDS:
            return "kind", str(KINDS.index(nm))
        self.no("unknown name %s" % nm, n)

    def variant(self, nm, want):
        """(type of the enum, index, fields)"""
        while want is not None and want[0] in ("opt", "res") and isinstance(want[1], tuple):
            want = want[1]
        if want is not None and want[0] == "nom" and want[1].k == "enum":
            for i, (vn, fs, _) in enumerate(self.variants(want)):
                if vn == nm:
                    return want, i, fs
        hits = [(d, i) for ds in self.types.values() for d in ds if d.k == "enum" and not d.gens for i, v in enumerate(d.variants) if v.name == nm]
        own = [h for h in hits if h[0].mod == (self.cur.mod if self.cur else self.mod)]
        if own or hits:
            d, i = (own or hits)[0]
            t = ("nom", d, ())
            return t, i, self.variants(t)[i][1]
        return None

    def make(self, vs, args, n):
        t, i, fs = vs
        if not fs:
            return t, "((%s){ .tag = %d })" % (self.ct(t), i)
        cs = [".%s = %s" % (fn, self.exw(a.e, ft)) for (fn, ft), a in zip(fs, args)]
        return t, "((%s){ .tag = %d, .v%d = { %s } })" % (self.ct(t), i, i, ", ".join(cs))

    def const(self, d, want, n):
        if id(d) not in self.cdone:
            save = self.cur, self.env, self.file, self.mod
            self.env, self.file, self.mod = [{}], d.file, d.mod
            nm = "%s_%s" % (d.mod.replace(".", "_"), d.name)
            it = self.cur = Inst(d, {}, None, nm + "_make", d.mod)
            v = self.number(d.value)
            t = self.ty(d.ty, {}) if d.ty is not None else None
            if v is not None and (t is None or t in INTS):
                self.cdone[id(d)] = (t, v, None)
            else:
                it.ret = t
                tv, c = self.ex(d.value, t)
                if t is None and tv in LITS:
                    self.cdone[id(d)] = (None, c, tv)
                else:
                    if tv[0] == "seq":
                        out = []
                        c, tv = self.collect(tv[1], None, out)
                        c = "({ %s %s; })" % (" ".join(out), c)
                    t = t or tv
                    c = self.conv(tv, t, c, d.value)
                    self.data.append("static %s %s;" % (self.ct(t), nm))
                    self.protos.append("static void %s_make(void);" % nm)
                    self.bodies.append("\nstatic void %s_make(void) { %s = %s; }" % (nm, nm, c))
                    self.cdone[id(d)] = (t, nm, it)
            self.cur, self.env, self.file, self.mod = save
        t, c, it = self.cdone[id(d)]
        if isinstance(it, Inst):
            if self.cur is not None and it not in self.cur.consts:
                self.cur.consts.append(it)
            return t, c
        if it == "flit":
            return "flit", c
        return ("ilit", c) if t is None else (t, self.lit(t, c, n))

    def e_un(self, n, want):
        if n.op == "!":
            t, c = self.ex(n.e)
            if t[0] in ("simd", "mask"):
                return t, "(~%s)" % c
            if t != "bool":
                self.no("! on %s" % say(t), n)
            return "bool", "(!%s)" % c
        t, c = self.ex(n.e, want)
        if n.op == "-":
            if t in LITS:
                return t, -c
            if t in FLOATS or t[0] == "simd":
                return t, "(-%s)" % c
            if t in INTS and t != "u64":
                return "int", "SUB_I(0, %s, %d)" % (c, n.line)
            self.no("- on %s" % say(t), n)
        if t == "ilit":
            t = want if want in INTS else "int"
            c = self.lit(t, c, n)
        return t, "(~%s)" % c if t[0] == "simd" else "((%s)~%s)" % (CNAME[t], c)

    def pair(self, n):
        """Both sides of an operator on numbers in one type: ((type, a), (type, b)), or (None, …) when they are no numbers."""
        want = getattr(n, "want", None)
        ta, a = self.ex(n.a, want)
        tb, b = self.ex(n.b, ta if ta not in LITS and (is_num(ta) or not isinstance(ta, str) or ta in ("str", "kind", "char")) else want)
        if ta in LITS and tb in LITS:
            return (ta if ta == tb else "flit", a), (ta if ta == tb else "flit", b)
        if ta in LITS and tb[0] == "simd":
            return (tb, self.conv(ta, tb, a, n)), (tb, b)
        plain = n.op in ("+", "-", "*", "/", "%")
        if ta in LITS and is_num(tb):
            t = "int" if plain and tb in INTS and tb != "u64" else "int" if n.op in ("==", "!=", "<", "<=", ">", ">=") and tb in INTS and tb != "u64" else tb
            return (t, self.lit(t, a, n)), (t, self.conv(tb, t, b, n))
        if tb in LITS and is_num(ta):
            t = "int" if plain and ta in INTS and ta != "u64" else "int" if n.op in ("==", "!=", "<", "<=", ">", ">=") and ta in INTS and ta != "u64" else ta
            return (t, self.conv(ta, t, a, n)), (t, self.lit(t, b, n))
        if ta == "char" and tb in ("u8", "ilit") or tb == "char" and ta in ("u8", "ilit") or ta == tb == "char":
            return ("char", str(a)), ("char", str(b))
        if is_num(ta) and is_num(tb):
            if ta in FLOATS or tb in FLOATS:
                t = "f64" if "f64" in (ta, tb) else "f32"
            elif ta == tb and (not plain or ta in ("int", "u64")):
                t = ta
            elif plain or n.op in ("==", "!=", "<", "<=", ">", ">="):
                if "u64" in (ta, tb) and (signed(ta) or signed(tb)):
                    self.no("u64 with a signed integer", n)
                t = "u64" if "u64" in (ta, tb) else "int"
            else:
                w, o = (ta, tb) if INTS[ta] >= INTS[tb] else (tb, ta)
                if not (INTS[w] > INTS[o] and (signed(w) or not signed(o))):
                    self.no("%s of %s and %s" % (n.op, ta, tb), n)
                t = w
            return (t, self.conv(ta, t, a, n)), (t, self.conv(tb, t, b, n))
        if ta == tb and (ta in ("bool", "kind") or ta[0] == "mask"):
            return (ta, a), (tb, b)
        if ta[0] == "simd" and (tb == ta or tb in LITS):
            return (ta, a), (ta, self.conv(tb, ta, b, n))
        return (None, (ta, a)), (None, (tb, b))

    def e_bin(self, n, want):
        o = n.op
        if o in ("&&", "||"):
            return "bool", "(%s %s %s)" % (self.cond(n.a), o, self.cond(n.b))
        if o == "??":
            t, c = self.ex(n.a, None)
            v = self.fresh("o")
            if t[0] not in ("opt", "res"):
                self.no("?? needs an option or a result", n)
            tb, b = self.ex(n.b, t[1])
            ok = "some" if t[0] == "opt" else "ok"
            if tb == "never":
                return t[1], "({ %s %s = %s; if (!%s.%s) { %s; } %s.v; })" % (self.ct(t), v, c, v, ok, b, v)
            if tb == t:
                return t, "({ %s %s = %s; %s.%s ? %s : %s; })" % (self.ct(t), v, c, v, ok, v, b)
            return t[1], "({ %s %s = %s; %s.%s ? %s.v : %s; })" % (self.ct(t), v, c, v, ok, v, self.conv(tb, t[1], b, n))
        if o in ("<<", ">>"):
            t, a = self.ex(n.a, want if want in INTS else None)
            if t[0] == "simd":
                return t, "(%s %s %s)" % (a, o, self.exw(n.b, "int"))
            k = self.number(n.b)
            if t == "ilit" and k is not None:
                return "ilit", a << k if o == "<<" else a >> k
            if t == "ilit":
                t = want if want in INTS else "int"
                a = self.lit(t, a, n)
            tb, b = self.ex(n.b, "int")
            if tb in LITS:
                if not 0 <= b < INTS[t]:
                    self.no("a shift by %d" % b, n)
                b = str(b)
            else:
                b = "SHIFT(%s, %d, %d)" % (b, INTS[t], n.line)
            if o == "<<":
                return t, "((%s)((uint64_t)%s << %s))" % (CNAME[t], a, b)
            return t, "((%s)(%s >> %s))" % (CNAME[t], a, b)
        n.want = want if o not in ("==", "!=", "<", "<=", ">", ">=") and is_num(want) else None
        (t, a), (_, b) = self.pair(n)
        if o in ("==", "!=", "<", "<=", ">", ">="):
            if t is None:
                return self.compare(n, a, b)
            if t in LITS:
                return "bool", "true" if {"==": a == b, "!=": a != b, "<": a < b, "<=": a <= b, ">": a > b, ">=": a >= b}[o] else "false"
            if t[0] == "simd":
                return ("mask", t), "(%s %s %s)" % (a, o, b)
            return "bool", "(%s %s %s)" % (a, o, b)
        if t is None:
            (ta, a), (tb, b) = a, b
            if o == "+" and ta in ("str", "string"):
                v, x, y = self.fresh("s"), self.fresh("a"), self.fresh("b")
                return "string", "({ Str %s = %s, %s = %s; Text %s = { 0 }; text_add(&%s, %s.p, %s.n); text_add(&%s, %s.p, %s.n); %s; })" % (
                    x, self.conv(ta, "str", a, n), y, self.conv(tb, "str", b, n), v, v, x, x, v, y, y, v)
            self.no("%s on %s and %s" % (o, say(ta), say(tb)), n)
        if t in LITS:
            if o in ("/", "%") and b == 0:
                self.no("division by 0", n)
            return t, {"+": lambda: a + b, "-": lambda: a - b, "*": lambda: a * b, "/": lambda: a / b if t == "flit" else int(a / b), "%": lambda: a - b * int(a / b),
                       "&": lambda: a & b, "|": lambda: a | b, "^": lambda: a ^ b}[o]()
        return t, self.arith(o, t, a, b, n)

    def arith(self, o, t, a, b, n):
        if t[0] in ("simd", "mask"):
            return "(%s %s %s)" % (a, WRAP.get(o, o), b)
        if t in FLOATS:
            return "(%s %s %s)" % (a, o, b)
        if t == "bool":
            return "((bool)(%s %s %s))" % (a, o, b)
        c = CNAME[t]
        if o in WRAP:
            u = "uint64_t" if INTS[t] == 64 else "uint32_t"
            return "((%s)((%s)%s %s (%s)%s))" % (c, u, a, WRAP[o], u, b)
        if o in SATS:
            return "SAT(%s, %s, (__int128)%s %s (__int128)%s)" % (c, self.limits(t), a, SATS[o], b)
        if o in ("+", "-", "*"):
            return "%s_%s(%s, %s, %d)" % ({"+": "ADD", "-": "SUB", "*": "MUL"}[o], "U" if t == "u64" else "I", a, b, n.line)
        if o in ("/", "%"):
            if self.number(n.b):
                return "(%s %s %s)" % (a, o, b)
            return "%s(%s, %s, %s, %d)" % ("DIV" if o == "/" else "REM", c, a, b, n.line)
        return "((%s)(%s %s %s))" % (c, a, o, b)

    @staticmethod
    def limits(t):
        return "-((__int128)1 << %d), ((__int128)1 << %d) - 1" % (INTS[t] - 1, INTS[t] - 1) if signed(t) else "0, ((__int128)1 << %d) - 1" % INTS[t]

    def compare(self, n, a, b):
        (ta, x), (tb, y) = a, b
        if n.op not in ("==", "!="):
            self.no("%s on %s" % (n.op, say(ta)), n)
        neg = "!" if n.op == "!=" else ""
        if tb == "none" and ta[0] == "opt":
            return "bool", "(%s(!(%s).some))" % (neg, x)
        text = ("str", "string")
        if ta in text and tb in text:
            t = "str"
        elif (ta[0] in RUNS or ta in text) and (tb[0] in RUNS or tb in text):
            t = ("run", ta[1] if ta[0] in RUNS else "u8")
        else:
            t = ta
        return "bool", "(%s%s)" % (neg, self.eq(t, self.conv(ta, t, x, n.a), self.conv(tb, t, y, n.b)))

    def eq(self, t, x, y):
        if isinstance(t, str):
            return "str_eq(%s, %s)" % (x, y) if t == "str" else "str_eq(text_str(%s), text_str(%s))" % (x, y) if t == "string" else "(%s == %s)" % (x, y)
        if t not in self.eqs:
            nm = "eq_%d" % (len(self.eqs) + 1)
            self.eqs[t] = nm
            c = self.ct(t)
            if t[0] in ("run", "mrun", "list"):
                s = "if (a.n != b.n) return false; for (int64_t i = 0; i < a.n; i++) if (!%s) return false; return true;" % self.eq(t[1], "a.p[i]", "b.p[i]")
            elif t[0] == "arr":
                s = "for (int64_t i = 0; i < %d; i++) if (!%s) return false; return true;" % (t[2], self.eq(t[1], "a.a[i]", "b.a[i]"))
            elif t[0] == "opt":
                s = "return a.some == b.some && (!a.some || %s);" % self.eq(t[1], "a.v", "b.v")
            elif t[0] == "res":
                s = "return a.ok == b.ok && (!a.ok || %s);" % ("true" if t[1] == "unit" else self.eq(t[1], "a.v", "b.v"))
            elif t[0] == "tup":
                s = "return %s;" % " && ".join(self.eq(x, "a.f%d" % i, "b.f%d" % i) for i, x in enumerate(t[1]))
            elif t[0] == "tensor":
                s = "int64_t n = 1; for (int i = 0; i < %d; i++) { if (a.d[i] != b.d[i]) return false; n *= a.d[i]; } for (int64_t i = 0; i < n; i++) if (!%s) return false; return true;" % (
                    t[2], self.eq(t[1], "a.p[i]", "b.p[i]"))
            elif t[0] == "nom" and t[1].k == "struct":
                s = "return %s;" % (" && ".join(self.eq(f[1], "a." + f[0], "b." + f[0]) for f in self.fields(t)) or "true")
            elif t[0] == "nom":
                s = "if (a.tag != b.tag) return false; switch (a.tag) { %s} return true;" % "".join(
                    "case %d: return %s; " % (i, " && ".join(self.eq(ft, "a.v%d.%s" % (i, fn), "b.v%d.%s" % (i, fn)) for fn, ft in fs)) for i, (_, fs, _) in enumerate(self.variants(t)) if fs)
            else:
                self.no("== on %s" % say(t))
            self.protos.append("static bool %s(%s a, %s b);" % (nm, c, c))
            self.bodies.append("\nstatic bool %s(%s a, %s b) { %s }" % (nm, c, c, s))
        return "%s(%s, %s)" % (self.eqs[t], x, y)

    def e_chain(self, n, want):
        t, vals = None, []
        for x in n.items:
            tx, c = self.ex(x, t)
            t = tx if tx not in LITS and (t is None or INTS.get(tx, 64) > INTS.get(t, 0)) else t
            vals.append((tx, c))
        t = t or "int"
        out, cs = [], []
        for tx, c in vals:
            if tx in LITS:
                cs.append(self.lit(t, c, n))
                continue
            v = self.fresh("c")
            out.append("%s %s = %s;" % (self.ct(t), v, self.conv(tx, t, c, n)))
            cs.append(v)
        return "bool", "({ %s %s; })" % (" ".join(out), " && ".join("%s %s %s" % (cs[i], o, cs[i + 1]) for i, o in enumerate(n.ops)))

    # ---- branches --------------------------------------------------------------------------------------------
    def join(self, ts, n):
        """The type of a value that comes out of several branches."""
        r = None
        for t in ts:
            if t in ("never", None) or t == r:
                continue
            if r is None:
                r = t
            elif r in LITS and (is_num(t) or t in LITS):
                r = t if t != "ilit" or r != "flit" else r
            elif t in LITS and is_num(r):
                pass
            elif is_num(r) and is_num(t):
                r = r if INTS.get(r, 99) >= INTS.get(t, 0) else t
            elif r == "none":
                r = ("opt", t) if t[0] != "opt" else t
            elif t == "none":
                r = ("opt", r) if r[0] != "opt" else r
            elif t[0] in RUNS and r[0] in RUNS and t[1] == r[1]:
                r = ("run", t[1])
            elif {t, r} == {"str", "string"}:
                r = "str"
            else:
                self.no("branches of %s and %s" % (say(r), say(t)), n)
        return "never" if r is None else "int" if r == "ilit" else "f64" if r == "flit" else r

    def branches(self, arms, want, drop, n):
        """arms: (declarations, condition or None, body node, names). A chain of if and else."""
        if want is None and not drop:
            ts = []
            for pre, c, b, env in arms:
                save, self.env = self.env, self.env + [env]
                ts.append(self.block(b, None, False)[1])
                self.env = save
            if any(t == "unit" for t in ts) or all(t == "never" for t in ts):
                drop = True
            else:
                want = self.join(ts, n)
        r = self.fresh("r")
        text, never, done = "", True, []
        for pre, c, b, env in arms:
            save, self.env = self.env, self.env + [env]
            s, bt, v = self.block(b, want if not drop else None, drop)
            self.env = save
            never = never and bt == "never"
            if not drop and bt != "never":
                if v is None:
                    if want != ("res", "unit"):
                        self.no("a branch without a value", b)
                    v, bt = "((%s){ .ok = 1 })" % self.ct(want), want
                s.append("%s = %s;" % (r, self.conv(bt, want, v, b)))
            elif v is not None:
                s.append("%s;" % v)
            done.append((pre, c, " ".join(s)))
        for pre, c, s in reversed(done):
            text = "%s%s" % (" ".join(pre) + " " if pre else "", "if (%s) { %s }%s" % (c, s, " else { %s }" % text if text else "") if c is not None else s)
        if drop:
            return "never" if never and arms[-1][1] is None else "unit", "{ %s }" % text
        return want, "({ %s %s; %s %s; })" % (self.ct(want), r, text, r)

    def e_if(self, n, want, drop=False):
        if n.const:
            x = n.cond
            while x.k == "paren":
                x = x.e
            v = None
            if x.k == "bin" and x.op == "==" and x.a.k == "field" and x.a.e.k == "name" and x.a.e.name == "target":
                v = x.b.k == "str" and self.arch == getattr(x.b, "v", None) if x.a.name == "ARCH" else None
            if x.k == "bin" and x.op in ("==", "!=", "<", "<=", ">", ">="):
                a, b = self.number(x.a), self.number(x.b)
                if a is not None and b is not None:
                    v = {"==": a == b, "!=": a != b, "<": a < b, "<=": a <= b, ">": a > b, ">=": a >= b}[x.op]
            if v is None:
                v = self.cond(n.cond) == "true"
            if not v and n.b is None:
                return "unit", "(void)0"
            return self.ex(n.a if v else n.b, want, drop)
        if want == "unit" or n.b is None:
            drop = True
        arms, x = [], n
        while x is not None and x.k == "if":
            self.env.append({})
            pre, c = self.test(x.cond)
            env = self.env.pop()
            arms.append((pre, c, x.a, env))
            x = x.b
        if x is not None:
            arms.append(([], None, x, {}))
        if not drop and len(arms) == 2 and not arms[0][0]:                                  # two numbers: c ? a : b
            sa, ta, a = self.block(arms[0][2], want, False)
            sb, tb, b = self.block(arms[1][2], want, False)
            if not sa and not sb and a is not None and b is not None and (is_num(ta) or ta in LITS) and (is_num(tb) or tb in LITS):
                t = ("int" if ta == tb == "ilit" else "f64") if ta in LITS and tb in LITS and not is_num(want) else want if is_num(want) else self.join([ta, tb], n)
                return t, "(%s ? %s : %s)" % (arms[0][1], self.conv(ta, t, a, n), self.conv(tb, t, b, n))
        return self.branches(arms, want, drop, n)

    def e_block(self, n, want, drop=False):
        s, t, v = self.block(n, want, drop)
        if v is None:
            return t, "{ %s }" % " ".join(s)
        return t, "({ %s %s; })" % (" ".join(s), v) if s else v

    def e_match(self, n, want, drop=False):
        if want == "unit":
            drop = True
        t, c = self.ex(n.e)
        if t in LITS:
            t, c = "int", self.lit("int", c, n)
        v = self.fresh("m")
        arms = []
        for a in n.arms:
            self.env.append({})
            pre = []
            test = self.pat(a.pat, t, v, pre)
            if a.guard is not None:
                g = self.cond(a.guard)
                test = "%s && %s" % (test, g) if test != "true" else g
            arms.append((pre, None if test == "true" else test, a.body, self.env.pop()))
            if test == "true":
                break
        if arms[-1][1] is not None:                                                        # all cases are covered
            arms.append(([], None, N("raw", n, ty="never", c="__builtin_unreachable()"), {}))
        rt, text = self.branches(arms, want, drop, n)
        if rt in ("unit", "never"):
            return rt, "{ %s %s = %s; %s }" % (self.ct(t), v, c, text)
        return rt, "({ %s %s = %s; %s; })" % (self.ct(t), v, c, text)

    def pat(self, p, t, v, pre):
        """A condition that also stores the names; their declarations go to pre."""
        if p.k == "pwild":
            return "true"
        if p.k == "pname":
            vs = self.variant(p.name, t) if t[0] == "nom" and t[1].k == "enum" else None
            if vs is not None and vs[0] == t:
                return "%s.tag == %d" % (v, vs[1])
            if t == "kind" and p.name in KINDS:
                return "%s == %d" % (v, KINDS.index(p.name))
            if p.name[0].isupper() and self.const_find(p.name) is not None:
                return "%s == %s" % (v, self.exw(N("name", p, name=p.name), t))
            if t == "unit":
                return "true"
            c = self.fresh(p.name)
            pre.append("%s %s;" % (self.ct(t), c))
            self.env[-1][p.name] = Var(t, c, p.mut)
            s = "(%s = %s, true)" % (c, v)
            return s if p.sub is None else "%s && %s" % (self.pat(p.sub, t, v, pre), s)
        if p.k == "plit":
            if p.e.k == "none":
                return "!%s.some" % v
            if t in ("str", "string"):
                return "str_eq(%s, %s)" % (self.conv(t, "str", v, p), self.ex(p.e)[1])
            if t[0] == "opt":
                return "%s.some && %s.v == %s" % (v, v, self.exw(p.e, t[1]))
            return "%s == %s" % (v, self.exw(p.e, t))
        if p.k == "prange":
            return "(%s >= %s && %s %s %s)" % (v, self.exw(p.a, t), v, "<=" if p.incl else "<", self.exw(p.b, t))
        if p.k == "por":
            if any(self.binds(q) for q in p.items):
                self.no("names in a pattern with |", p)
            return "(%s)" % " || ".join(self.pat(q, t, v, pre) for q in p.items)
        if p.k == "ptup" and t[0] == "tup":
            return self.both(self.pat(q, t[1][i], "%s.f%d" % (v, i), pre) for i, q in enumerate(p.items))
        if p.k == "pctor":
            nm, items = p.path[-1], p.items or []
            if t[0] == "opt" and nm == "Some":
                return self.both(["%s.some" % v, self.pat(items[0][1], t[1], v + ".v", pre)])
            if t[0] == "res" and nm in ("Ok", "Err"):
                s = self.pat(items[0][1], t[1] if nm == "Ok" else "err", v + (".v" if nm == "Ok" else ".e"), pre) if items and not (nm == "Ok" and t[1] == "unit") else "true"
                return self.both(["%s%s.ok" % ("" if nm == "Ok" else "!", v), s])
            if t == "err" and nm == "Error":
                fs = [("text", "str"), ("kind", "kind")]
                return self.both(self.pat(q, dict(fs)[fn or fs[i][0]], "%s.%s" % (v, fn or fs[i][0]), pre) for i, (fn, q) in enumerate(items))
            if t[0] == "nom" and t[1].k == "enum":
                vs = self.variant(nm, t)
                if vs is None or vs[0] != t:
                    self.no("no variant %s" % nm, p)
                ts = ["%s.tag == %d" % (v, vs[1])]
                for i, (fn, q) in enumerate(items):
                    f = next(x for x in vs[2] if x[0] == fn) if fn else vs[2][i]
                    ts.append(self.pat(q, f[1], "%s.v%d.%s" % (v, vs[1], f[0]), pre))
                return self.both(ts)
            if t[0] == "nom":
                fs = self.fields(t)
                return self.both(self.pat(q, next(x for x in fs if x[0] == fn)[1] if fn else fs[i][1], "%s.%s" % (v, fn or fs[i][0]), pre) for i, (fn, q) in enumerate(items))
        if p.k == "prun":
            r = self.fresh("r")
            el = "u8" if t in ("str", "string") else t[1]
            pre.append("%s %s;" % (self.ct(("run", el)), r))
            k = len(p.front) + len(p.back)
            ts = ["(%s = %s, true)" % (r, "((%s){ %s.a, %d })" % (self.ct(("run", el)), v, t[2]) if t[0] == "arr" else self.conv(t, ("run", el), v, None)), "%s.n %s %d" % (r, ">=" if p.dots else "==", k)]
            ts += [self.pat(q, el, "%s.p[%d]" % (r, i), pre) for i, q in enumerate(p.front)]
            if p.rest:
                c = self.fresh(p.rest)
                pre.append("%s %s;" % (self.ct(("run", el)), c))
                self.env[-1][p.rest] = Var(("run", el), c)
                ts.append("(%s = (%s){ %s.p + %d, %s.n - %d }, true)" % (c, self.ct(("run", el)), r, len(p.front), r, k))
            ts += [self.pat(q, el, "%s.p[%s.n - %d]" % (r, r, len(p.back) - i), pre) for i, q in enumerate(p.back)]
            return self.both(ts)
        self.no("pattern %s of %s" % (p.k, say(t)), p)

    @staticmethod
    def both(ts):
        return " && ".join(x for x in ts if x != "true") or "true"

    def binds(self, p):
        if p.k == "pname":
            return not (self.variant(p.name, None) or p.name in KINDS or p.name[0].isupper())
        return any(self.binds(x[1] if isinstance(x, tuple) else x) for x in (getattr(p, "items", None) or []))

    def e_is(self, n, want):
        t, c = self.ex(n.e)
        v = self.fresh("m")
        pre = []
        self.env.append({})
        test = self.pat(n.pat, t, v, pre)
        self.env.pop()
        return "bool", "({ %s %s = %s; %s %s; })" % (self.ct(t), v, c, " ".join(pre), test)

    # ---- making values ---------------------------------------------------------------------------------------
    @staticmethod
    def inside(want):
        return want[1] if want is not None and want[0] in ("opt", "res") else want

    def e_tuple(self, n, want):
        w = self.inside(want)
        w = w[1] if w is not None and w[0] == "tup" else [None] * len(n.items)
        ts, cs = [], []
        for x, y in zip(n.items, w):
            t, c = self.ex(x, y)
            y = y or ({"ilit": "int", "flit": "f64"}.get(t, t))
            cs.append(self.conv(t, y, self.taken(x, t, c), x))
            ts.append(y)
        t = ("tup", tuple(ts))
        return t, "((%s){ %s })" % (self.ct(t), ", ".join(cs))

    def e_list(self, n, want):
        w = self.inside(want)
        el = w[1] if w is not None and w[0] in RUNS else None
        items = [self.ex(x, el) for x in n.items]
        if el is None:
            el = self.join([t for t, _ in items], n) if items else None
        if el is None:
            self.no("the element type of an empty list", n)
        cs = [self.conv(t, el, self.taken(x, t, c), x) for (t, c), x in zip(items, n.items)]
        k = len(cs)
        if w is not None and w[0] == "list":
            t, l = ("list", el), self.fresh("l")
            return t, "({ %s %s = { ALLOC(%s, %d, %d), %d, %d }; %s %s; })" % (self.ct(t), l, self.ct(el), k, n.line, k, k, " ".join("%s.p[%d] = %s;" % (l, i, c) for i, c in enumerate(cs)), l)
        t = ("arr", el, k)
        return t, "((%s){{ %s }})" % (self.ct(t), ", ".join(cs) or "0")

    def e_repeat(self, n, want):
        w = self.inside(want)
        el = w[1] if w is not None and w[0] in RUNS else None
        t, c = self.ex(n.e, el)
        zero = t == "ilit" and c == 0
        el = el or {"ilit": "int", "flit": "f64"}.get(t, t)
        c = self.conv(t, el, c, n.e)
        a, k, v = self.fresh("a"), self.fresh("k"), self.fresh("v")
        if w is not None and w[0] == "arr":
            return w, "({ %s %s; %s %s; })" % (self.ct(w), a, "memset(&%s, 0, sizeof %s);" % (a, a) if zero else "{ %s %s = %s; for (int64_t %s = 0; %s < %d; %s++) %s.a[%s] = %s; }" % (
                self.ct(el), v, c, k, k, w[2], k, a, k, self.dup(el, v) if self.owns(el) else v), a)
        t = ("list", el)
        m = self.fresh("n")
        return t, "({ int64_t %s = %s; %s %s = %s; %s %s = { ALLOC(%s, %s, %d), %s, %s }; for (int64_t %s = 0; %s < %s; %s++) %s.p[%s] = %s; %s; })" % (
            m, self.exw(n.n, "int"), self.ct(el), v, c, self.ct(t), a, self.ct(el), m, n.line, m, m, k, k, m, k, a, k, self.dup(el, v) if self.owns(el) else v, a)

    def e_range(self, n, want):
        return ("seq", self.seq(n)), ""

    def e_field(self, n, want):
        s = self.static(n.e)
        if s is not None:
            kind, x = s
            if kind == "mod":
                d = self.const_find(n.name, x)
                if d is not None:
                    return self.const(d, want, n)
                self.no("no constant %s.%s" % (x, n.name), n)
            if kind == "type":
                if is_num(x) and n.name in ("MAX", "MIN", "BITS") and x in INTS:
                    b = INTS[x]
                    v = b if n.name == "BITS" else ((1 << (b - 1)) - 1 if signed(x) else (1 << b) - 1) if n.name == "MAX" else (-(1 << (b - 1)) if signed(x) else 0)
                    return ("ilit", v) if n.name == "BITS" else (x, self.lit(x, v, n))
                for im, sub in self.impls_of(x):
                    if n.name in im.consts:
                        return self.const(im.consts[n.name], want, n)
                vs = self.variant(n.name, x) if x[0] == "nom" and x[1].k == "enum" else None
                if vs is not None:
                    return self.make(vs, [], n)
                self.no("%s has no constant %s" % (say(x), n.name), n)
        t, c = self.place(n.e) if self.is_place(n.e) else self.ex(n.e)
        return self.member(n, t, c)

    e_tupat = e_field

    def static(self, e):
        """("type", t) or ("mod", name) when the expression names one of them."""
        if e.k == "name" and self.find(e.name) is None:
            nm = e.name
            if self.cur and nm in self.cur.sub and self.cur.sub[nm][0] != "num":
                return "type", self.cur.sub[nm]
            if nm in self.mods or nm in OUTSIDE:
                return "mod", nm
            if nm in INTS or nm in FLOATS or nm in ("str", "i64", "String", "Error", "char") or re.match(r"[iuf]\d+x\d+$", nm):
                return "type", self.ty(N("tname", e, path=[nm], args=[]))
            d = self.type_decl(nm)
            if d is not None and not d.gens:
                return "type", self.ty(N("tname", e, path=[nm], args=[]))
            if d is not None or nm in ("List", "Tensor", "Option", "Result", "Ptr", "Image"):
                return "gen", nm
        if e.k == "inst" and e.e.k == "name" and (e.e.name in ("List", "Tensor", "simd") or self.type_decl(e.e.name) is not None):
            return "type", self.ty(N("tname", e, path=[e.e.name], args=e.types))
        return None

    def e_index(self, n, want):
        if self.is_place(n.e):
            return self.index(n, *self.place(n.e))
        t, c = self.ex(n.e, want if n.idx[0].k == "range" else None)
        v = self.fresh("x")
        if t[0] == "arr" and n.idx[0].k == "range":                                        # a view of a value without a name: it lives as long as the call
            rt, r = self.index(n, ("run", t[1]), v)
            ct, cr = self.ct(t), self.ct(("run", t[1]))
            return rt, "({ %s *%s_ = __builtin_alloca(sizeof(%s)); *%s_ = %s; %s %s = { %s_->a, %d }; %s; })" % (ct, v, ct, v, c, cr, v, v, t[2], r)
        rt, r = self.index(n, t, v)
        return rt, "({ %s %s = %s; %s; })" % (self.ct(t), v, c, r)

    def e_mut(self, n, want):
        return self.place(n.place)

    def e_try(self, n, want):
        t, c = self.ex(n.e, ("res", want) if want is not None else None)
        r, v = self.cur.ret, self.fresh("o")
        if self.attempts:
            leave = lambda e: "%s = (@%s@){ .e = %s }; goto %s_end" % (self.attempts[-1], self.attempts[-1], e, self.attempts[-1])
        else:
            leave = lambda e: "return (%s){ .e = %s }" % (self.ct(r), e)
        if t[0] == "opt":
            if self.attempts or r[0] != "opt":
                self.no("? on an option", n)
            return t[1], "({ %s %s = %s; if (!%s.some) return (%s){ 0 }; %s.v; })" % (self.ct(t), v, c, v, self.ct(r), v)
        if t == "bad":
            return "never", leave(c)
        if t[0] != "res":
            self.no("? on %s" % say(t), n)
        if r[0] != "res" and not self.attempts:
            self.no("? in a function without a result type", n)
        s = "%s %s = %s; if (__builtin_expect(!%s.ok, 0)) { %s; }" % (self.ct(t), v, c, v, leave(v + ".e"))
        return t[1], "({ %s%s })" % (s, " %s.v;" % v if t[1] != "unit" else "")

    def e_return(self, n, want):
        out = []
        self.stmt(n, out)
        return "never", "({ %s })" % " ".join(out)

    e_break = e_continue = e_return

    def e_loop(self, n, want):
        out = []
        t = self.stmt(n, out)
        return t, "{ %s }" % " ".join(out)

    def e_attempt(self, n, want):
        r, f = self.fresh("r"), self.fresh("f")
        self.attempts.append(r)
        s, t, v = self.block(n.body, want if want is not None and want[0] == "res" else None, False)
        self.attempts.pop()
        if t in LITS:
            t, v = ("int", self.lit("int", v, n)) if t == "ilit" else ("f64", self.lit("f64", v, n))
        rt = t if t[0] == "res" else ("res", t if v is not None else "unit")
        ct = self.ct(rt)
        put = "%s %s = (%s){ .ok = 1 };" % (" ".join(s), r, ct) if v is None else "%s %s = %s;" % (" ".join(s), r, v if t[0] == "res" else self.conv(t, rt, v, n))
        text = ("({ static %s %s; Frame %s = { .up = frame_top, .cur = mem_cur, .mark = mem_mark }; memset(&%s, 0, sizeof %s); if (setjmp(%s.buf) == 0) { frame_top = &%s; %s }"
                " else { trap_count++; mem_mark = %s.mark; %s = (%s){ .e = { STR(\"trap\"), %d } }; } %s_end: frame_top = %s.up; %s; })") % (ct, r, f, r, r, f, f, put, f, r, ct, KINDS.index("Trap"), r, f, r)
        return rt, text.replace("@%s@" % r, ct)

    def e_region(self, n, want):
        self.regions.append(len(self.env))
        s, t, v = self.block(n.body, want, want == "unit")
        self.regions.pop()
        m = self.fresh("mem")
        if v is None:
            return t, "{ char *%s = mem_cur, *%s_up = mem_mark; mem_mark = mem_cur; %s mem_cur = %s, mem_mark = %s_up; }" % (m, m, " ".join(s), m, m)
        r = self.fresh("r")
        if t in LITS:
            t, v = "int", self.lit("int", v, n)
        if not is_num(t) and t != "bool":                                                   # it may point into the memory of the block
            return t, "({ %s %s; })" % (" ".join(s), v)
        return t, "({ char *%s = mem_cur, *%s_up = mem_mark; mem_mark = mem_cur; %s %s %s = %s; mem_cur = %s, mem_mark = %s_up; %s; })" % (m, m, " ".join(s), self.ct(t), r, v, m, m, r)

    # ---- calls -----------------------------------------------------------------------------------------------
    def impls_of(self, t):
        for im in self.impls:
            sub = {}
            save, self.mod = self.mod, im.mod
            cur, self.cur = self.cur, None
            ok = self.match(im.ty, t, sub, {g.name for g in im.gens})
            self.mod, self.cur = save, cur
            if ok:
                yield im, sub

    def method_find(self, t, name):
        for want_trait in (False, True):
            for im, sub in self.impls_of(t):
                if (im.trait is not None) == want_trait:
                    for f in im.fns:
                        if f.name == name:
                            return f, sub
        return None

    def e_call(self, n, want):
        f, targs = n.f, None
        if f.k == "field" and f.name == "count" and f.e.k == "call" and f.e.f.k == "field" and f.e.f.name == "filter":
            g = f.e.args[0].e                                                              # how many: a sum of 1 and 0
            one = N("closure", g, params=g.params, body=N("if", g, cond=g.body, a=N("int", g, v=1), b=N("int", g, v=0), const=False))
            m = N("call", n, f=N("field", n, e=f.e.f.e, name="map"), args=[N("arg", n, name=None, e=one)])
            return self.ex(N("call", n, f=N("field", n, e=m, name="sum"), args=[]), want)
        while f.k == "paren":
            f = f.e
        if f.k == "inst":
            s = self.static(f)
            if s is not None and s[0] == "type":
                return self.construct(s[1], n, want)
            targs, f = [self.ty(x) for x in f.types], f.e
        if f.k == "name" and self.find(f.name) is not None and self.find(f.name).t[0] == "given":
            _, g, ft = self.find(f.name).t
            args = []
            if ft is None:
                ts = [self.ty(ty) if ty is not None else None for _, ty in g.params]
                ts = [t or {"ilit": "int", "flit": "f64"}.get(self.ex(x.e)[0], self.ex(x.e)[0]) for t, x in zip(ts, n.args)]
                ft = ("fn", ts, None)
            for x, t in zip(n.args, ft[1]):
                v, c = self.fresh("g"), self.exw(x.e, t)
                args.append((t, v, "%s %s = %s;" % (self.ct(t), v, c)))
            if g.k == "name":
                it = self.instance(self.fn_find(g.name), {})
                return it.ret, "({ %s %s(%s); })" % (" ".join(a[2] for a in args), it.name, ", ".join(a[1] for a in args))
            ss, t, c = self.apply(g, [(a[0], a[1]) for a in args], ft[2] or want)
            if c is None:
                return t, "({ %s %s (void)0; })" % (" ".join(a[2] for a in args), " ".join(ss))
            if ft[2] is None:
                t, c = {"ilit": ("int", None), "flit": ("f64", None)}.get(t, (t, c))[0], self.lit({"ilit": "int", "flit": "f64"}[t], c, n) if t in LITS else c
            return ft[2] or t, "({ %s %s %s; })" % (" ".join(a[2] for a in args), " ".join(ss), self.conv(t, ft[2] or t, c, n))
        if f.k == "name":
            nm = f.name
            s = self.static(f)
            if s is not None and s[0] == "type":
                return self.construct(s[1], n, want)
            if s is not None and s[0] == "gen":
                return self.construct_gen(s[1], n, want)
            if nm in ("Some", "Ok"):
                k = "opt" if nm == "Some" else "res"
                w = want[1] if want is not None and want[0] == k else None
                if nm == "Ok" and (not n.args or n.args[0].e.k == "unit"):
                    return ("res", "unit"), "((%s){ .ok = 1 })" % self.ct(("res", "unit"))
                e = n.args[0].e
                t, c = self.ex(e, w)
                w = w or {"ilit": "int", "flit": "f64"}.get(t, t)
                return (k, w), self.conv(t, (k, w), self.taken(e, t, c), e)
            if nm == "Err":
                t, c = self.ex(n.args[0].e, "err")
                if t in ("str", "string"):
                    c = "((Err){ %s, 0 })" % self.conv(t, "str", c, n)
                return ("bad", c) if want is None or want[0] != "res" else (want, "((%s){ .e = %s })" % (self.ct(want), c))
            g = self.fn_find(nm)
            if g is not None:
                return self.call(g, n, want, targs)
            vs = self.variant(nm, want) if nm[0].isupper() else None
            if vs is not None:
                return self.make(vs, n.args, n)
            return self.builtin(nm, n, want, targs)
        if f.k == "field":
            s = self.static(f.e)
            if s is not None:
                if s[0] == "mod":
                    g = self.fn_find(f.name, s[1])
                    if g is None:
                        if s[1] in self.mods and self.type_decl(f.name) is not None:
                            return self.construct(self.ty(N("tname", n, path=[f.name], args=[])), n, want)
                        return self.world(s[1], f.name, n, want)
                    return self.call(g, n, want, targs)
                if s[0] == "type":
                    return self.static_call(s[1], f.name, n, want, targs)
                if s[1] == "Ptr" and f.name == "of":
                    t, c = self.place(n.args[0].e.place)
                    return ("ptr", t), "(&%s)" % c
                if s[1] == "List" and f.name == "from":
                    t, c = self.ex(n.args[0].e)
                    lt = ("list", t[1])
                    return lt, self.conv(t, lt, c, n.args[0].e)
                w = self.inside(want)
                if w is not None and (w[0] == "nom" and w[1].name == s[1] or w[0] == s[1].lower()):
                    return self.static_call(w, f.name, n, want, targs)
                if s[1] == "Tensor":
                    return self.tensor_from(None, n, f.name)
                if s[1] == "Image" and f.name == "new":
                    el = self.ex(n.args[2].e)[0]
                    dims = N("list", n, items=[n.args[1].e, n.args[0].e])
                    return self.tensor_from(("tensor", el, 2), N("call", n, f=n.f, args=[N("arg", n, name=None, e=dims), n.args[2]]), "full")
                for im in self.impls:                                                       # Pair.of(x): the arguments say what T is
                    if im.ty.k == "tname" and im.ty.path[-1] == s[1]:
                        for g in im.fns:
                            if g.name == f.name:
                                sub = {}
                                for p, a in zip(g.params, self.order(g, n)):
                                    if a is not None:
                                        self.match(p.ty, self.ex(a.place if a.k == "mut" else a)[0], sub, {x.name for x in im.gens})
                                return self.call(g, n, want, targs, sub0=sub, selft=self.ty(im.ty, sub))
                self.no("%s has no function %s" % (s[1], f.name), n)
            return self.method(f, n, want, targs)
        self.no("call of %s" % f.k, n)

    def arg(self, e, t):
        if t[0] == "mut":
            if e.k != "mut":
                self.no("mut is missing at the call", e)
            pt, pc = self.place(e.place)
            if pt != t[1]:
                self.no("%s where mut %s is wanted" % (say(pt), say(t[1])), e)
            return "&" + pc
        if t[0] == "mrun":
            if e.k != "mut":
                self.no("mut is missing at the call", e)
            pt, pc = self.place(e.place)
            return self.conv(pt, t, pc, e.place)
        et, c = self.ex(e, t)
        c = self.conv(et, t, c, e)
        if not self.big(t):
            return c
        return "&" + c if self.is_place(e) and et == t else "(%s[1]){ %s }" % (self.ct(t), c)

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
        gens = {g.name for g in fn.gens}
        sub = dict(sub0 or {})
        sets = []
        for p, a in zip(fn.params, self.order(fn, n)):                                      # a function as argument: an instance of its own
            if p.ty is not None and p.ty.k == "tfn" and a is not None:
                v = self.find(a.name) if a.k == "name" else None
                a = v.t[1] if v is not None and v.t[0] == "given" else a
                if id(a) not in self.closures:
                    self.closures[id(a)] = a
                    self.captured[id(a)] = {}
                sub["fn " + p.name] = ("given", id(a))
                for nm in self.names_in(a) if a.k == "closure" else ():                     # what it uses of the function around it, by address
                    v = self.find(nm)
                    if v is not None and v.t[0] != "given":
                        if nm not in self.captured[id(a)]:
                            g = self.fresh("cap")
                            self.protos.append("static %s *%s;" % (self.ct(v.t), g))
                            self.captured[id(a)][nm] = Var(v.t, "(*%s)" % g, v.mut)
                        sets.append("%s = (void *)&%s;" % (self.captured[id(a)][nm].c[2:-1], v.c))
        if targs:
            sub.update({g.name: t for g, t in zip(fn.gens, targs)})
        args = self.order(fn, n)
        for p, a in zip(fn.params, args):
            if a is not None and p.ty.k != "tfn" and any(g not in sub for g in gens):
                t = self.ex(a.place if a.k == "mut" else a)[0]
                if t not in LITS:
                    self.match(p.ty, t, sub, gens)
        if want is not None and fn.ret is not None and any(g not in sub for g in gens):
            self.match(fn.ret, want if fn.ret.k in ("tres", "topt") else self.inside(want), sub, gens)
        for g in fn.gens:
            if g.name not in sub:
                self.no("the type %s of %s is not known" % (g.name, fn.name), n)
        it = self.instance(fn, sub, selft)
        cs = [] if recv is None else [recv]
        for p, a, t in zip(fn.params, args, it.ptypes[1:] if fn.slf else it.ptypes):
            if t[0] == "fn":
                continue
            if a is not None:
                cs.append(self.arg(a, t))
                continue
            if p.default is None:
                self.no("argument %s of %s is missing" % (p.name, fn.name), n)
            save = self.cur, self.env, self.mod
            self.cur, self.env = it, [{}]
            cs.append(self.arg(p.default, t))
            self.cur, self.env, self.mod = save
        if fn.body is None:                                                                # a routine of the runtime: addresses are numbers there
            return it.ret, "%s(%s)" % (fn.name, ", ".join("(int64_t)%s" % c if t[0] == "ptr" else c for c, t in zip(cs, it.ptypes)))
        if sets:
            return it.ret, "({ %s %s(%s); })" % (" ".join(sets), it.name, ", ".join(cs))
        return it.ret, "%s(%s)" % (it.name, ", ".join(cs))

    @staticmethod
    def names_in(a):
        out, todo, seen = [], [a], set()
        while todo:
            x = todo.pop()
            if isinstance(x, (list, tuple)):
                todo += x
            elif isinstance(x, N) and id(x) not in seen:
                seen.add(id(x))
                if x.k == "name" and x.name not in out:
                    out.append(x.name)
                todo += [v for k, v in vars(x).items() if k not in ("line", "col")]
        return out

    def construct_gen(self, nm, n, want):
        w = self.inside(want)
        if nm == "List":
            if w is None or w[0] != "list":
                self.no("the element type of List()", n)
            return self.construct(w, n, want)
        d = self.type_decl(nm)
        if w is not None and w[0] == "nom" and w[1] is d:
            return self.construct(w, n, want)
        sub, gens = {}, {g.name for g in d.gens}
        for f, a in self.fit(d, n):
            if a is not None:
                self.match(f.ty, self.ex(a)[0], sub, gens)
        return self.construct(("nom", d, tuple(sub[g.name] for g in d.gens)), n, want)

    def fit(self, d, n):
        names, args, i = [f.name for f in d.fields], [None] * len(d.fields), 0
        for a in n.args:
            if a.spread:
                continue
            if a.name:
                if a.name not in names:
                    self.no("%s has no field %s" % (d.name, a.name), n)
                args[names.index(a.name)] = a.e
            else:
                args[i] = a.e
                i += 1
        return list(zip(d.fields, args))

    def construct(self, t, n, want):
        """T(x): a conversion of numbers, or a new structure."""
        if is_num(t):
            a = n.args[0].e
            ta, c = self.ex(a, t if a.k in ("bin", "if", "match") else None)
            return t, self.convert(ta, t, c, n)
        if t == "string":
            return t, "((Text){ 0 })" if not n.args else self.exw(n.args[0].e, t)
        if t == "err":
            a = n.args
            return t, "((Err){ %s, %s })" % (self.exw(a[0].e, "str"), self.exw(a[1].e, "kind") if len(a) > 1 else "0")
        if t[0] == "list":
            return t, "((%s){ 0 })" % self.ct(t)
        if t[0] == "simd":
            tv, c = self.ex(n.args[0].e, t[1])
            return t, self.conv(tv, t, c, n) if tv in LITS else "((%s){ 0 } + (%s)(%s))" % (self.ct(t), self.ct(t[1]), self.conv(tv, t[1], c, n))
        if t[0] == "nom" and t[1].k == "struct":
            d = t[1]
            old = [a.e for a in n.args if a.spread]
            v = self.fresh("s")
            pre = "%s %s = %s; " % (self.ct(t), v, self.exw(old[0], t)) if old else ""
            cs = []
            for (f, a), (fname, ft, default) in zip(self.fit(d, n), self.fields(t)):
                if a is not None:
                    ta, c = self.ex(a, ft)
                    cs.append(".%s = %s" % (fname, self.conv(ta, ft, self.taken(a, ta, c), a)))
                elif old:
                    cs.append(".%s = %s.%s" % (fname, v, fname))
                elif default is None:
                    self.no("field %s of %s is missing" % (fname, d.name), n)
                else:
                    save = self.cur, self.env
                    if self.cur is None or self.cur.mod != d.mod:
                        self.cur, self.env = Inst(d, dict(zip((g.name for g in d.gens), t[2])), None, d.name, d.mod), [{}]
                    cs.append(".%s = %s" % (fname, self.exw(default, ft)))
                    if save[0] is not None and self.cur is not save[0]:
                        save[0].consts += [x for x in self.cur.consts if x not in save[0].consts]
                    self.cur, self.env = save
            r = "((%s){ %s })" % (self.ct(t), ", ".join(cs) or "0")
            return t, "({ %s%s; })" % (pre, r) if pre else r
        self.no("construction of %s" % say(t), n)

    def convert(self, a, b, c, n):
        if a in LITS:
            return self.lit(b, int(c) if b in INTS else float(c), n)
        if a == b:
            return c
        if a == "bool":
            return "((%s)(%s))" % (CNAME[b], c)
        if a == "char":
            a, c = "int", "(int64_t)(%s)" % c
        if a[0] == "nom" and a[1].k == "enum" and b in INTS:
            nums, k = [], 0
            for v in a[1].variants:
                k = self.number(v.num) if v.num is not None else k
                nums.append(k)
                k += 1
            return "((%s)((int64_t[]){ %s })[(%s).tag])" % (CNAME[b], ", ".join(map(str, nums)), c)
        if a in INTS and b in INTS:
            if INTS[b] > INTS[a] and (signed(b) or not signed(a)):
                return "((%s)(%s))" % (CNAME[b], c)
            if a == "u64":
                return "TO_INT_U(%s, %d)" % (c, n.line) if b == "int" else "NARROW(%s, TO_INT_U(%s, %d), %d)" % (CNAME[b], c, n.line, n.line)
            if b == "u64":
                return "TO_U64_I(%s, %d)" % (c, n.line)
            return "NARROW(%s, %s, %d)" % (CNAME[b], c, n.line)
        if a in INTS and b in FLOATS or a in FLOATS and b in FLOATS:
            return "((%s)(%s))" % (CNAME[b], c)
        if a in FLOATS and b in INTS:
            return "({ double x_ = %s; CHECK(6, x_ > -9.2e18 && x_ < 9.2e18, %d); NARROW(%s, (int64_t)x_, %d); })" % (c, n.line, CNAME[b], n.line)
        self.no("%s(…) of %s" % (b, say(a)), n)

    def static_call(self, t, name, n, want, targs=None):
        a = [x.e for x in n.args]
        im = self.method_find(t, name) if t[0] != "tensor" else None
        if im is not None:
            f, sub = im
            if f.slf:
                rest = N("call", n, f=n.f, args=n.args[1:])
                return self.call(f, rest, want, targs, recv=self.arg(a[0], ("mut", t) if f.slf == "mut" else t), sub0=sub, selft=t)
            return self.call(f, n, want, targs, sub0=sub, selft=t)
        if is_num(t):
            r = self.num_static(t, name, a, n)
            if r is not None:
                return r
        if t[0] == "list":
            if name == "new":
                return t, "((%s){ 0 })" % self.ct(t)
            if name == "with_capacity":
                m = self.fresh("n")
                return t, "({ int64_t %s = %s; (%s){ ALLOC(%s, %s, %d), 0, %s }; })" % (m, self.exw(a[0], "int"), self.ct(t), self.ct(t[1]), m, n.line, m)
            if name == "from":
                return t, self.exw(a[0], t)
        if t == "string" and name in ("new", "with_capacity"):
            return t, "((Text){ 0 })"
        if t == "str" and name == "from_utf8":
            r = self.fresh("r")
            rt = ("res", "str")
            return rt, "({ %s %s = %s; utf8_ok(%s.p, %s.n) ? (%s){ .ok = 1, .v = { %s.p, %s.n } } : (%s){ .e = { STR(\"no UTF-8\"), %d } }; })" % (
                self.ct(("run", "u8")), r, self.exw(a[0], ("run", "u8")), r, r, self.ct(rt), r, r, self.ct(rt), KINDS.index("Format"))
        if t[0] == "nom" and t[1].k == "enum" and name == "from_int":
            rt = ("opt", t)
            v, k, arms = self.fresh("v"), 0, []
            for i, x in enumerate(t[1].variants):
                k = self.number(x.num) if x.num is not None else k
                arms.append("%s == %d ? (%s){ 1, { .tag = %d } } : " % (v, k, self.ct(rt), i))
                k += 1
            return rt, "({ int64_t %s = %s; %s(%s){ 0 }; })" % (v, self.exw(a[0], "int"), "".join(arms), self.ct(rt))
        if t[0] == "tensor" and name in ("full", "zeros", "from"):
            return self.tensor_from(t, n, name)
        if t[0] == "simd":
            if name == "splat":
                return t, "((%s){ 0 } + (%s)(%s))" % (self.ct(t), self.ct(t[1]), self.exw(a[0], t[1]))
            if name == "from":
                at = ("arr", t[1], t[2])
                v = self.fresh("v")
                return t, "({ %s x_ = %s; %s %s; memcpy(&%s, &x_, sizeof %s); %s; })" % (self.ct(at), self.exw(a[0], at), self.ct(t), v, v, v, v)
            if name == "load":
                rt, r, i, v = ("run", t[1]), self.fresh("r"), self.fresh("i"), self.fresh("v")
                return t, "({ %s %s = %s; int64_t %s = %s; CHECK(1, 0 <= %s && %s <= %s.n - %d, %d); %s %s; memcpy(&%s, %s.p + %s, sizeof %s); %s; })" % (
                    self.ct(rt), r, self.exw(a[0], rt), i, self.exw(a[1], "int"), i, i, r, t[2], n.line, self.ct(t), v, v, r, i, v, v)
            if name == "from_bits":
                return t, "((%s)(%s))" % (self.ct(t), self.ex(a[0])[1])
        self.no("%s has no function %s" % (say(t), name), n)

    def num_static(self, t, name, a, n):
        if name in ("wrapping", "from_bits"):
            ta, c = self.ex(a[0])
            if ta in LITS:
                k = c & ((1 << bits(t)) - 1)
                return t, self.lit(t, k - (1 << bits(t)) if signed(t) and k >> (bits(t) - 1) else k, n)
            if name == "from_bits" and bits(ta) != bits(t):
                self.no("the bits of %s as %s" % (ta, t), n)
            if ta in FLOATS or t in FLOATS:
                v = self.fresh("x")
                return t, "({ %s %s = %s; %s r_; memcpy(&r_, &%s, sizeof r_); r_; })" % (self.ct(ta), v, c, self.ct(t), v)
            return t, "((%s)(%s))" % (CNAME[t], c)
        if name == "saturating":
            return t, "SAT(%s, %s, %s)" % (CNAME[t], self.limits(t), self.ex(a[0])[1])
        if name in ("from_le_bytes", "from_be_bytes"):
            k = INTS[t] // 8
            ta, c = self.ex(a[0], ("run", "u8"))
            r, v = self.fresh("r"), self.fresh("v")
            swap = "__builtin_bswap%d" % INTS[t] if name == "from_be_bytes" and k > 1 else ""
            if ta[0] == "arr" and ta[2] == k:
                return t, "({ %s %s = %s; u%s %s; memcpy(&%s, %s.a, %d); (%s)%s(%s); })" % (self.ct(ta), r, c, "int%d_t" % INTS[t], v, v, r, k, CNAME[t], swap, v)
            return t, "({ %s %s = %s; CHECK(10, %s.n == %d, %d); u%s %s; memcpy(&%s, %s.p, %d); (%s)%s(%s); })" % (
                self.ct(("run", "u8")), r, self.conv(ta, ("run", "u8"), c, a[0]), r, k, n.line, "int%d_t" % INTS[t], v, v, r, k, CNAME[t], swap, v)
        if name == "widening_mul":
            r = ("tup", (t, t)) if t == "u64" else self.no("widening_mul of %s" % t, n)
            v = self.fresh("w")
            return r, "({ unsigned __int128 %s = (unsigned __int128)(%s) * (%s); (%s){ (uint64_t)%s, (uint64_t)(%s >> 64) }; })" % (v, self.exw(a[0], "u64"), self.exw(a[1], "u64"), self.ct(r), v, v)
        if name in ("carrying_add", "borrowing_sub"):
            r = ("tup", ("u64", "u64"))
            v = self.fresh("w")
            o = "+" if name == "carrying_add" else "-"
            return r, "({ unsigned __int128 %s = (unsigned __int128)(%s) %s (%s) %s (%s); (%s){ (uint64_t)%s, (uint64_t)(%s >> 64) & 1 }; })" % (
                v, self.exw(a[0], "u64"), o, self.exw(a[1], "u64"), o, self.exw(a[2], "u64"), self.ct(r), v, v)
        return None

    def tensor_from(self, t, n, name="from"):
        a = [x.e for x in n.args]
        if name == "from":
            tx, c = self.ex(a[0], ("list", t[1]) if t else None)
            t = t or ("tensor", tx[1], 2)
            c = self.conv(tx, ("list", t[1]), self.taken(a[0], tx, c), a[0])
            l, d = self.fresh("l"), self.fresh("d")
            dt = ("arr", "int", t[2])
            return t, "({ %s %s = %s; %s %s = %s; CHECK(9, %s.n == %s, %d); (%s){ %s.p, { %s } }; })" % (
                self.ct(("list", t[1])), l, c, self.ct(dt), d, self.exw(a[1], dt), l, " * ".join("%s.a[%d]" % (d, i) for i in range(t[2])), n.line, self.ct(t), l, ", ".join("%s.a[%d]" % (d, i) for i in range(t[2])))
        dt = ("arr", "int", t[2])
        d, k, v, p = self.fresh("d"), self.fresh("n"), self.fresh("v"), self.fresh("p")
        val = self.exw(a[1], t[1]) if name == "full" else "0" if is_num(t[1]) else "((%s){ 0 })" % self.ct(t[1])
        return t, "({ %s %s = %s; %s %s = %s; int64_t %s = %s; %s *%s = ALLOC(%s, %s, %d); for (int64_t i_ = 0; i_ < %s; i_++) %s[i_] = %s; (%s){ %s, { %s } }; })" % (
            self.ct(dt), d, self.exw(a[0], dt), self.ct(t[1]), v, val, k, " * ".join("%s.a[%d]" % (d, i) for i in range(t[2])), self.ct(t[1]), p, self.ct(t[1]), k, n.line, k, p, v, self.ct(t), p,
            ", ".join("%s.a[%d]" % (d, i) for i in range(t[2])))

    def world(self, mod, name, n, want):
        a = [x.e for x in n.args]
        if mod == "fs" and name == "read_bytes":
            rt = ("res", ("list", "u8"))
            return rt, "({ Text t_ = { 0 }; bool ok_ = file_read(%s, &t_); ok_ ? (%s){ .ok = 1, .v = { t_.p, t_.n, t_.cap } } : (%s){ .e = { STR(\"no such file\"), 1 } }; })" % (self.exw(a[0], "str"), self.ct(rt), self.ct(rt))
        if mod == "fs" and name == "write_bytes":
            rt, r = ("res", "unit"), self.fresh("r")
            return rt, "({ %s %s = %s; (%s){ .ok = file_write(%s, %s.p, %s.n), .e = { STR(\"cannot write\"), 0 } }; })" % (
                self.ct(("run", "u8")), r, self.conv(*self.typed(a[1], ("run", "u8")), a[1]), self.ct(rt), self.exw(a[0], "str"), r, r)
        if mod == "mem" and name == "computing":
            return "bool", "false"
        if mod == "mem":
            r = self.memory(name, a, n)
            if r is not None:
                return r
        if mod == "env" and name == "args":
            return ("run", "str"), "((%s){ arg_texts(), arg_count - 1 })" % self.ct(("run", "str"))
        self.no("no function %s.%s" % (mod, name), n)

    def memory(self, name, a, n):
        """The few functions of `mem` that a library beside the core needs"""
        if name in ("ptr", "text_ptr"):
            t, c = self.ex(a[0])
            el = "u8" if t in ("str", "string") else t[1]
            return ("ptr", el), "((%s *)%s.p)" % (self.ct(el), self.conv(t, "str" if name == "text_ptr" else ("run", el), c, a[0]))
        if name in ("run", "mrun", "text"):
            t, c = self.ex(a[0])
            rt = "str" if name == "text" else (name, t[1])
            return rt, "((%s){ %s, %s })" % (self.ct(rt), c, self.exw(a[1], "int"))
        return None

    def typed(self, e, want):
        t, c = self.ex(e, want)
        return t, want, c

    def builtin(self, nm, n, want, targs=None):
        a = [x.e for x in n.args]
        if nm == "swap":
            t, x = self.place(a[0].place)
            _, y = self.place(a[1].place)
            return "unit", "{ %s s_ = %s; %s = %s; %s = s_; }" % (self.ct(t), x, x, y, y)
        if nm in ("panic", "unreachable", "todo"):
            return "never", "({ fprintf(stderr, \"%s in line %d\\n\"); trap(16, %d); })" % (nm, n.line, n.line)
        if nm in ("print", "eprint"):
            t, c = self.ex(a[0])
            if t in LITS:
                t, c = ("int", self.lit("int", c, n)) if t == "ilit" else ("f64", self.lit("f64", c, n))
            end = '"\\n"'
            for x in n.args:
                if x.name == "end":
                    end = self.quote(x.e.v.encode())
            f = "stdout" if nm == "print" else "stderr"
            return "unit", "{ Text o_ = { 0 }; %s fwrite(o_.p, 1, (size_t)o_.n, %s); fputs(%s, %s); }" % (self.show(t, c, "&o_", None, False), f, end, f)
        if nm == "size_of" and targs:
            return "int", "(int64_t)sizeof(%s)" % self.ct(targs[0])
        self.no("unknown function %s" % nm, n)

    def method(self, f, n, want, targs):
        name, e = f.name, f.e
        place = self.is_place(e) or e.k == "mut"
        t, c = self.place(e) if place else self.ex(e, None)
        a = [x.e for x in n.args]
        if t in LITS:
            t = want if is_num(want) else "int" if t == "ilit" else "f64"
            c = self.lit(t, c, n)
        if t[0] == "tensor":                                                               # pictures are built in
            r = self.tensor_method(t, c, name, a, n)
            if r is not None:
                return r
        im, st = self.method_find(t, name), t
        if im is None and t[0] in ("list", "arr", "mrun"):
            im, st = self.method_find(("run", t[1]), name), ("run", t[1])
        if im is not None:
            fn, sub = im
            recv = c if st == t else self.conv(t, st, c, e)
            if fn.slf == "mut" and st[0] != "mrun":
                if not place or st != t:
                    self.no("a mut method on a value without a name", n)
                recv = "&" + c
            elif self.big(st):
                recv = "&" + c if place else "(%s[1]){ %s }" % (self.ct(st), c)
            return self.call(fn, n, want, targs, recv=recv, sub0=sub, selft=st)
        r = None
        if t in INTS:
            r = self.int_method(t, c, name, a, n)
        elif t in FLOATS:
            r = self.float_method(t, c, name, a, n)
        elif t[0] == "seq":
            r = self.steps(t[1], name, n, want)
        elif t in ("str", "string"):
            r = self.text_method(t, c, name, a, n, targs)
        elif t[0] in RUNS:
            r = self.run_method(t, c, name, a, n, want, targs) or self.steps(self.as_seq(t, c, e), name, n, want)
        elif t[0] in ("opt", "res"):
            r = self.option_method(t, c, name, a, n)
        elif t[0] == "tensor":
            r = self.tensor_method(t, c, name, a, n)
        elif t[0] == "simd":
            r = self.simd_method(t, c, name, a, n)
        elif t[0] == "mask":
            r = self.mask_method(t, c, name, a, n)
        elif t[0] == "ptr" and name == "cast":
            r = ("ptr", targs[0]), "((%s *)%s)" % (self.ct(targs[0]), c)
        elif t[0] == "ptr" and name == "load":
            r = t[1], "%s[%s]" % (c, self.exw(a[0], "int"))
        elif t[0] == "ptr" and name == "add":
            r = t, "(%s + %s)" % (c, self.exw(a[0], "int"))
        if r is None and name == "to_string":
            v = self.fresh("s")
            return "string", "({ Text %s = { 0 }; %s %s; })" % (v, self.show(t, c, "&" + v, None, False), v)
        return r or self.no("%s has no method %s" % (say(t), name), n)

    def steps(self, sq, name, n, want):
        s = self.chain(sq, name, n)
        return (("seq", s), "") if s is not None else self.end(sq, name, n, want)

    def option_method(self, t, c, name, a, n):
        ok = "some" if t[0] == "opt" else "ok"
        v = self.fresh("o")
        if name in ("unwrap", "expect"):
            return t[1], "({ %s %s = %s; if (!%s.%s) trap(7, %d);%s })" % (self.ct(t), v, c, v, ok, n.line, " %s.v;" % v if t[1] != "unit" else "")
        if name in ("is_some", "is_none", "is_ok", "is_err"):
            return "bool", "(%s(%s).%s)" % ("" if name in ("is_some", "is_ok") else "!", c, ok)
        if name == "ok" and t[0] == "res":
            rt = ("opt", t[1])
            return rt, "({ %s %s = %s; (%s){ %s.ok, %s.v }; })" % (self.ct(t), v, c, self.ct(rt), v, v)
        if name == "err" and t[0] == "res":
            rt = ("opt", "err")
            return rt, "({ %s %s = %s; (%s){ !%s.ok, %s.e }; })" % (self.ct(t), v, c, self.ct(rt), v, v)
        if name == "ignore":
            return "unit", "(void)(%s)" % c
        if name == "context" and t[0] == "res":
            w = self.fresh("t")
            return t, "({ %s %s = %s; if (!%s.ok) { Text %s = { 0 }; Str c_ = %s; text_add(&%s, c_.p, c_.n); text_add(&%s, \": \", 2); text_add(&%s, %s.e.text.p, %s.e.text.n); %s.e.text = text_str(%s); } %s; })" % (
                self.ct(t), v, c, v, w, self.exw(a[0], "str"), w, w, w, v, v, v, w, v)
        if name == "ok_or":
            rt = ("res", t[1])
            return rt, "({ %s %s = %s; %s.some ? (%s){ .ok = 1, .v = %s.v } : (%s){ .e = %s }; })" % (self.ct(t), v, c, v, self.ct(rt), v, self.ct(rt), self.exw(a[0], "err"))
        return None

    def float_method(self, t, c, name, a, n):
        s = "f" if t == "f32" else ""
        if name in ("abs", "sqrt", "floor", "ceil", "round"):
            return t, "__builtin_%s%s(%s)" % ("fabs" if name == "abs" else name, s, c)
        if name in ("min", "max"):
            return t, "__builtin_f%s%s(%s, %s)" % (name, s, c, self.exw(a[0], t))
        return None

    def int_method(self, t, c, name, a, n):
        b = INTS[t]
        ct = CNAME[t]
        u = "uint%d_t" % b
        if name in ("min", "max"):
            tb, y = self.ex(a[0], t)
            if tb not in LITS and tb != t and not (t != "u64" and tb != "u64"):
                self.no("%s of %s and %s" % (name, t, tb), n)
            w = t if tb in LITS or tb == t else "int"
            return w, "%s(%s, %s)" % ("MINOF" if name == "min" else "MAXOF", self.conv(t, w, c, n), self.conv(tb, w, y, n))
        if name == "clamp":
            return t, "MINOF(MAXOF(%s, %s), %s)" % (c, self.exw(a[0], t), self.exw(a[1], t))
        if name == "abs":
            return t, "({ %s x_ = %s; x_ < 0 ? (%s)SUB_I(0, x_, %d) : x_; })" % (ct, c, ct, n.line)
        if name == "abs_diff":
            return t, "({ %s x_ = %s, y_ = %s; (%s)(x_ < y_ ? y_ - x_ : x_ - y_); })" % (ct, c, self.exw(a[0], t), ct)
        if name == "leading_zeros":
            return "int", "(CLZ64((%s)(%s)) - %d)" % (u, c, 64 - b)
        if name == "trailing_zeros":
            return "int", "MINOF(CTZ64((%s)(%s)), (int64_t)%d)" % (u, c, b)
        if name == "count_ones":
            return "int", "((int64_t)__builtin_popcountll((%s)(%s)))" % (u, c)
        if name == "ilog2":
            return "int", "({ %s x_ = %s; if (x_ <= 0) trap(16, %d); 63 - CLZ64(x_); })" % (ct, c, n.line)
        if name == "is_power_of_two":
            return "bool", "({ %s x_ = %s; x_ > 0 && (x_ & (x_ - 1)) == 0; })" % (ct, c)
        if name in ("rotate_left", "rotate_right"):
            return t, "((%s)%s(%s, %d, %s, %s))" % (ct, "ROTL" if name == "rotate_left" else "ROTR", u, b, c, self.exw(a[0], "int"))
        if name == "swap_bytes":
            return t, "((%s)__builtin_bswap%d(%s))" % (ct, b, c) if b > 8 else c
        if name == "reverse_bits":
            return t, "((%s)__builtin_bitreverse%d(%s))" % (ct, b, c)
        if name in ("to_le_bytes", "to_be_bytes"):
            rt, v = ("arr", "u8", b // 8), self.fresh("b")
            return rt, "({ %s x_ = %s; %s %s; memcpy(%s.a, &x_, %d); %s; })" % (u, "__builtin_bswap%d((%s)%s)" % (b, u, c) if name == "to_be_bytes" and b > 8 else c, self.ct(rt), v, v, b // 8, v)
        two = "%s x_ = %s, y_ = %s; CHECK(5, y_ != 0, %d); " % (ct, c, self.exw(a[0], t), n.line) if name in ("div_ceil", "div_floor", "rem_euclid", "mod_floor") else ""
        if name == "div_ceil":
            return t, "({ %sx_ / y_ + (x_ %% y_ != 0 && (x_ > 0) == (y_ > 0)); })" % two
        if name == "div_floor":
            return t, "({ %sx_ / y_ - (x_ %% y_ != 0 && (x_ < 0) != (y_ < 0)); })" % two
        if name in ("rem_euclid", "mod_floor"):
            return t, "({ %s%s r_ = x_ %% y_; r_ < 0 ? r_ + y_ : r_; })" % (two, ct)
        if name == "sign":
            return t, "({ %s x_ = %s; (%s)((x_ > 0) - (x_ < 0)); })" % (ct, c, ct)
        if name == "pow":
            return t, "({ int64_t r_ = 1, x_ = %s; for (int64_t k_ = %s; k_ > 0; k_--) r_ = MUL_I(r_, x_, %d); (%s)r_; })" % (c, self.exw(a[0], "int"), n.line, ct)
        if t == "u8" and name == "to_digit":
            o = self.ct(("opt", "int"))
            return ("opt", "int"), "({ int64_t x_ = %s, d_ = x_ >= 48 && x_ <= 57 ? x_ - 48 : (x_ | 32) >= 97 && (x_ | 32) <= 122 ? (x_ | 32) - 87 : 99; d_ < %s ? (%s){ 1, d_ } : (%s){ 0 }; })" % (
                c, self.exw(a[0], "int") if a else "10", o, o)
        if t == "u8" and name in ("is_digit", "is_alphabetic", "is_whitespace"):
            return "bool", {"is_digit": "({ uint8_t x_ = %s; x_ >= 48 && x_ <= 57; })", "is_alphabetic": "({ uint8_t x_ = %s | 32; x_ >= 97 && x_ <= 122; })", "is_whitespace": "({ uint8_t x_ = %s; x_ == 32 || (x_ >= 9 && x_ <= 13); })"}[name] % c
        return None

    def text_method(self, t, c, name, a, n, targs):
        s = self.conv(t, "str", c, n)
        if name == "len":
            return "int", "(%s).n" % c
        if name == "is_empty":
            return "bool", "((%s).n == 0)" % c
        if name in ("bytes", "as_bytes"):
            return ("run", "u8"), "({ Str s_ = %s; (%s){ (uint8_t *)s_.p, s_.n }; })" % (s, self.ct(("run", "u8")))
        if name == "byte_at":
            return "u8", "({ Str s_ = %s; s_.p[IDX(%s, s_.n, %d)]; })" % (s, self.exw(a[0], "int"), n.line)
        if name in ("starts_with", "ends_with"):
            return "bool", "({ Str s_ = %s, x_ = %s; x_.n <= s_.n && memcmp(s_.p%s, x_.p, (size_t)x_.n) == 0; })" % (s, self.exw(a[0], "str"), " + s_.n - x_.n" if name == "ends_with" else "")
        if name == "contains":
            return "bool", "({ Str s_ = %s, x_ = %s; x_.n == 0 || memmem(s_.p, (size_t)s_.n, x_.p, (size_t)x_.n) != 0; })" % (s, self.exw(a[0], "str"))
        if name == "repeat":
            v = self.fresh("s")
            return "string", "({ Str s_ = %s; Text %s = { 0 }; for (int64_t k_ = %s; k_ > 0; k_--) text_add(&%s, s_.p, s_.n); %s; })" % (s, v, self.exw(a[0], "int"), v, v)
        if t == "string" and name == "clear":
            return "unit", "(void)(%s.n = 0)" % c
        return None

    def run_method(self, t, c, name, a, n, want, targs):
        el = t[1]
        ln = str(t[2]) if t[0] == "arr" else c + ".n"
        r, e = ("run", el), n.f.e if n.f.k == "field" else n.f.e.e
        cr = self.ct(r)
        if name == "len":
            return "int", "((int64_t)%s)" % ln if t[0] == "arr" else "(%s).n" % c
        if name == "is_empty":
            return "bool", "((%s).n == 0)" % c if t[0] != "arr" else ("false" if t[2] else "true")
        if name in ("to_vec", "copy", "to_list"):
            return ("list", el), self.dup(t, c) if t[0] == "list" else self.conv(t, ("list", el), c, e)
        v, k = self.fresh("r"), self.fresh("k")
        whole = lambda: "%s %s = %s;" % (cr, v, self.conv(t, r if t[0] == "run" else ("mrun", el), c, e))
        if name in ("chunks", "array_chunks", "windows"):
            setup = [whole()]
            if name == "array_chunks":
                w = targs[0][1]
                at = ("arr", el, w)
                return ("seq", Seq(setup, "(%s.n / %d)" % (v, w), lambda i: (at, "(*(%s *)(%s.p + %s * %d))" % (self.ct(at), v, i, w)))), ""
            setup.append("int64_t %s = %s; CHECK(15, %s >= 1, %d);" % (k, self.exw(a[0], "int"), k, n.line))
            if name == "windows":
                return ("seq", Seq(setup, "MAXOF(%s.n - %s + 1, (int64_t)0)" % (v, k), lambda i: (r, "((%s){ %s.p + %s, %s })" % (cr, v, i, k)))), ""
            return ("seq", Seq(setup, "((%s.n + %s - 1) / %s)" % (v, k, k), lambda i: (r, "((%s){ %s.p + %s * %s, MINOF(%s, %s.n - %s * %s) })" % (cr, v, i, k, k, v, i, k)))), ""
        if name == "remainder":
            return r, "({ %s int64_t %s = %s; %s = %s.n %% %s; (%s){ %s.p + %s.n - %s, %s }; })" % (whole(), k, self.exw(a[0], "int"), k, v, k, cr, v, v, k, k)
        if name in ("starts_with", "ends_with"):
            w = self.fresh("s")
            return "bool", "({ %s %s %s = %s; %s.n <= %s.n && %s; })" % (whole(), cr, w, self.exr(a[0], r), w, v,
                                                                        self.eq(r, "((%s){ %s.p%s, %s.n })" % (cr, v, " + %s.n - %s.n" % (v, w) if name == "ends_with" else "", w), w))
        if name in ("first", "last"):
            o = self.ct(("opt", el))
            return ("opt", el), "({ %s %s.n ? (%s){ 1, %s.p[%s] } : (%s){ 0 }; })" % (whole(), v, o, v, "0" if name == "first" else v + ".n - 1", o)
        if name == "get":
            o = self.ct(("opt", el))
            return ("opt", el), "({ %s int64_t %s = %s; (uint64_t)%s < (uint64_t)%s.n ? (%s){ 1, %s.p[%s] } : (%s){ 0 }; })" % (whole(), k, self.exw(a[0], "int"), k, v, o, v, k, o)
        if name == "contains":
            x = self.fresh("x")
            return "bool", "({ %s %s %s = %s; bool b_ = false; for (int64_t i_ = 0; i_ < %s.n; i_++) if (%s) { b_ = true; break; } b_; })" % (
                whole(), self.ct(el), x, self.exw(a[0], el), v, self.eq(el, "%s.p[i_]" % v, x))
        if name == "split_at":
            q = t if t[0] in ("run", "mrun") else ("mrun", el)
            rt = ("tup", (q, q))
            return rt, "({ %s int64_t %s = %s; PART((int64_t)0, %s, %s.n, %d); (%s){ { %s.p, %s }, { %s.p + %s, %s.n - %s } }; })" % (whole(), k, self.exw(a[0], "int"), k, v, n.line, self.ct(rt), v, k, v, k, v, k)
        if name == "fill":
            x = self.fresh("x")
            return "unit", "({ %s %s %s = %s; for (int64_t i_ = 0; i_ < %s.n; i_++) %s.p[i_] = %s; })" % (whole(), self.ct(el), x, self.exw(a[0], el), v, v, x)
        if name == "copy_from":
            x = self.fresh("x")
            return "unit", "({ %s %s %s = %s; CHECK(15, %s.n == %s.n, %d); memmove(%s.p, %s.p, (size_t)%s.n * sizeof *%s.p); })" % (whole(), cr, x, self.exr(a[0], r), v, x, n.line, v, x, v, v)
        if name == "swap":
            i, j = self.fresh("i"), self.fresh("j")
            return "unit", "({ %s int64_t %s = %s, %s = %s; %s s_ = %s.p[IDX(%s, %s.n, %d)]; %s.p[%s] = %s.p[IDX(%s, %s.n, %d)]; %s.p[%s] = s_; })" % (
                whole(), i, self.exw(a[0], "int"), j, self.exw(a[1], "int"), self.ct(el), v, i, v, n.line, v, i, v, j, v, n.line, v, j)
        if name == "reverse":
            return "unit", "({ %s for (int64_t i_ = 0, j_ = %s.n - 1; i_ < j_; i_++, j_--) { %s s_ = %s.p[i_]; %s.p[i_] = %s.p[j_]; %s.p[j_] = s_; } })" % (whole(), v, self.ct(el), v, v, v, v)
        if name == "sort" and is_num(el) and not a:
            i = self.fresh("i")
            return "unit", "({ %s for (int64_t %s = %s.n / 2; %s > 0; %s = %s == 2 ? 1 : %s * 5 / 11) for (int64_t i_ = %s; i_ < %s.n; i_++) { %s x_ = %s.p[i_]; int64_t j_ = i_; for (; j_ >= %s && %s.p[j_ - %s] > x_; j_ -= %s) %s.p[j_] = %s.p[j_ - %s]; %s.p[j_] = x_; } })" % (
                whole(), i, v, i, i, i, i, i, v, self.ct(el), v, i, v, i, i, v, v, i, v)
        if t[0] == "list":
            if name == "push":
                x = self.fresh("v")
                tv, cv = self.ex(a[0], el)
                return "unit", "({ %s %s = %s; ROOM(%s, 1, %d); %s.p[%s.n++] = %s; })" % (self.ct(el), x, self.conv(tv, el, self.taken(a[0], tv, cv), a[0]), c, n.line, c, c, x)
            if name == "pop":
                o = self.ct(("opt", el))
                return ("opt", el), "(%s.n ? (%s){ 1, %s.p[--%s.n] } : (%s){ 0 })" % (c, o, c, c, o)
            if name == "clear":
                return "unit", "(void)(%s.n = 0)" % c
            if name == "truncate":
                return "unit", "({ int64_t %s = %s; CHECK(15, %s >= 0, %d); if (%s < %s.n) %s.n = %s; })" % (k, self.exw(a[0], "int"), k, n.line, k, c, c, k)
            if name == "reserve":
                return "unit", "({ int64_t %s = %s; ROOM(%s, %s, %d); })" % (k, self.exw(a[0], "int"), c, k, n.line)
            if name == "extend":
                return "unit", "({ %s %s = %s; ROOM(%s, %s.n, %d); if (%s.n) memmove(%s.p + %s.n, %s.p, (size_t)%s.n * sizeof *%s.p); %s.n += %s.n; })" % (cr, v, self.exr(a[0], r), c, v, n.line, v, c, c, v, v, v, c, v)
            if name == "resize":
                x = self.fresh("v")
                return "unit", "({ int64_t %s = %s; %s %s = %s; if (%s > %s.n) ROOM(%s, %s - %s.n, %d); else if (%s < 0) trap(13, %d); { %s *p_ = %s.p; for (int64_t j_ = %s.n; j_ < %s; j_++) p_[j_] = %s; } %s.n = %s; })" % (
                    k, self.exw(a[0], "int"), self.ct(el), x, self.exw(a[1], el), k, c, c, k, c, n.line, k, n.line, self.ct(el), c, c, k, x, c, k)
        return None

    def exr(self, e, want):
        """A value that is only looked at."""
        t, c = self.ex(e, want)
        return self.conv(t, want, c, e)

    def tensor_method(self, t, c, name, a, n):
        size = " * ".join("%s.d[%d]" % (c, i) for i in range(t[2]))
        if name in ("flatten", "data"):
            return ("mrun", t[1]), "((%s){ %s.p, %s })" % (self.ct(("run", t[1])), c, size)
        if name == "len":
            return "int", "(%s)" % size
        if name in ("width", "height"):
            return "int", "%s.d[%d]" % (c, name == "width")
        return None

    def simd_method(self, t, c, name, a, n):
        el, k, ct = t[1], t[2], self.ct(t)
        v, w = self.fresh("v"), self.fresh("w")
        if name == "store":
            r, i = self.fresh("r"), self.fresh("i")
            return "unit", "({ %s %s = %s; %s %s = %s; int64_t %s = %s; CHECK(1, 0 <= %s && %s <= %s.n - %d, %d); memcpy(%s.p + %s, &%s, sizeof %s); })" % (
                ct, v, c, self.ct(("run", el)), r, self.arg(a[0], ("mrun", el)), i, self.exw(a[1], "int"), i, i, r, k, n.line, r, i, v, v)
        if name == "table_lookup" and k == 64:
            x = self.fresh("t")
            return t, "({ %s %s = %s, %s = %s; uint8x16x4_t %s; memcpy(&%s, &%s, 64); uint8x16_t i_[4]; memcpy(i_, &%s, 64); for (int j_ = 0; j_ < 4; j_++) i_[j_] = vqtbl4q_u8(%s, i_[j_]); memcpy(&%s, i_, 64); %s; })" % (
                ct, v, c, w, self.exw(a[0], t), x, x, v, w, x, w, w)
        if name == "table_lookup" and k == 16:
            return t, "((%s)vqtbl1q_u8((uint8x16_t)%s, (uint8x16_t)%s))" % (ct, c, self.exw(a[0], t))
        if name == "sum":
            rt = el if el in FLOATS else "int"
            return rt, "({ %s %s = %s; %s s_ = 0; for (int i_ = 0; i_ < %d; i_++) s_ += %s[i_]; s_; })" % (ct, v, c, CNAME[rt], k, v)
        if name in ("min", "max", "abs_diff"):
            pick = "m_ = %s %s %s" % (v, "<" if name == "min" else ">", w)
            x, y = (v, w) if name != "abs_diff" else ("(%s - %s)" % (v, w), "(%s - %s)" % (w, v))
            return t, "({ %s %s = %s, %s = %s; __typeof__(%s > %s) %s; (%s)(((__typeof__(m_))%s & m_) | ((__typeof__(m_))%s & ~m_)); })" % (ct, v, c, w, self.exw(a[0], t), v, w, pick, ct, x, y)
        if name == "to_array":
            rt = ("arr", el, k)
            return rt, "({ %s %s = %s; %s r_; memcpy(&r_, &%s, sizeof r_); r_; })" % (ct, v, c, self.ct(rt), v)
        return None

    def mask_method(self, t, c, name, a, n):
        v = t[1]
        m, x, y = self.fresh("m"), self.fresh("x"), self.fresh("y")
        cm = self.ct(t)
        if name == "select":
            return v, "({ %s %s = (%s)(%s); %s %s = %s, %s = %s; (%s)((%s & (%s)%s) | (~%s & (%s)%s)); })" % (cm, m, cm, c, self.ct(v), x, self.exw(a[0], v), y, self.exw(a[1], v), self.ct(v), m, cm, x, m, cm, y)
        if name in ("any", "all"):
            return "bool", "({ %s %s = (%s)(%s); bool r_ = %d; for (int i_ = 0; i_ < %d; i_++) r_ = r_ %s %s[i_] != 0; r_; })" % (cm, m, cm, c, name == "all", v[2], "|" if name == "any" else "&", m)
        return None

    # ---- the program -----------------------------------------------------------------------------------------
    def order_consts(self):
        """Constants in an order in which each finds the others that it needs."""
        done, out, open_ = set(), [], set()

        def needs(it):
            """All constants that a function reaches"""
            r, todo, seen = [], [it], set()
            while todo:
                x = todo.pop()
                if id(x) not in seen:
                    seen.add(id(x))
                    r += x.consts
                    todo += x.calls
            return r

        def visit(c):
            if id(c) in done:
                return
            if id(c) in open_:
                self.no("the constant %s needs itself" % c.name)
            open_.add(id(c))
            for d in needs(c):
                if d is not c:
                    visit(d)
            open_.discard(id(c))
            done.add(id(c))
            out.append(c)
        for _, _, it in list(self.cdone.values()):
            if isinstance(it, Inst):
                visit(it)
        return out

    def text(self, calls):
        self.run()
        order = self.order_consts()
        return '#include "bytes2c.h"\n' + "\n".join(self.typedefs + self.data + self.protos + self.bodies) + """
static void traps(void) { if (trap_count) fprintf(stderr, "%%d failed checks were caught, the last of kind %%d in line %%d\\n", trap_count, trap_kind, trap_line); }
int main(int n, char **v) {
  arg_count = n, arg_list = v;
  mem_begin();
  atexit(traps);
  %s
  %s
  return 0;
}
""" % ("\n  ".join("%s();" % c.name for c in order), "\n  ".join(calls))

    def program(self, mod):
        it = self.instance(self.fns[mod]["main"], {})
        if it.ret == "unit":
            return self.text(["%s();" % it.name])
        s = "%s r = %s();" % (self.ct(it.ret), it.name)
        if it.ret[0] == "res":
            return self.text([s, 'if (!r.ok) { fflush(stdout); fprintf(stderr, "error: %%.*s\\n", (int)r.e.text.n, r.e.text.p); return 1; }%s' % (" return (int)r.v;" if it.ret[1] == "int" else "")])
        return self.text([s, "return (int)r;"])

    def test_program(self, mods):
        """Every test as a function that gives `() ! Error`, inside of a frame of its own."""
        calls = ["int bad = 0, count = 0;"]
        for mod in mods:
            for i, t in enumerate(self.tests[mod]):
                if t.params:
                    self.no("a test with inputs", t)
                x = N("x", t)
                f = N("fn", t, name="test_%d" % i, gens=[], params=[], slf=None, ret=N("tres", x, ok=N("ttup", x, items=[]), err=None), clauses=[], body=t.body, flags=set(), attrs=[], mod=mod, file=self.paths[mod])
                it = self.instance(f, {})
                q = self.quote(("%s: %s" % (mod, t.name)).encode())
                calls.append("{ count++; Frame f = { .up = 0 }; if (setjmp(f.buf) == 0) { frame_top = &f; %s r = %s(); if (!r.ok) { bad++; printf(\"%%s: error %%.*s\\n\", %s, (int)r.e.text.n, r.e.text.p); } }"
                             " else { bad++; printf(\"%%s: kind %%d in line %%d\\n\", %s, trap_kind, trap_line); } frame_top = 0; }" % (self.ct(it.ret), it.name, q, q))
        calls.append('printf("%d tests, %d failed\\n", count, bad); return bad != 0;')
        return self.text(calls)


STD = {}
for _d, _, _fs in os.walk(os.path.join(ROOT, "std")):
    for _f in _fs:
        if _f.endswith(".rush") and not _d.endswith("core"):
            STD[_f[:-5]] = os.path.join(_d, _f)                                             # crypto/sha2.rush is known as sha2


def read(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def needed(files):
    """The modules of std/ whose names stand in front of a point, or that declare a type that is used."""
    types = {}
    for m, p in STD.items():
        for t in re.findall(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:pub )?(?:struct|enum|trait|type) ([A-Z]\w*)", read(p), re.M):
            types.setdefault(t, m)
    have, todo = {m for m, _, _ in files}, [t for _, _, t in files]
    while todo:
        s = re.sub(r"//[^\n]*", "", todo.pop())
        s = re.sub(r'\b[bf]?"(?:[^"\\\n]|\\.)*"', '""', s)
        for w in set(re.findall(r"\b([a-z][a-z0-9_]*)\s*\.\s*[A-Za-z_]", s)) | {types[t] for t in set(re.findall(r"\b([A-Z][A-Za-z0-9]*)\b", s)) if t in types}:
            if w in STD and w not in have and w not in OUTSIDE:
                have.add(w)
                files.append((w, STD[w], read(STD[w])))
                todo.append(files[-1][2])
    return files


def example_file(name):
    """The examples of a module as tests of a module of their own"""
    sys.path.insert(0, HERE)
    from onmodel import examples
    ex, bare = examples(STD[name])
    if bare:
        print("std/%s.rush: without an example: %s" % (name, ", ".join(bare)))
    return ("examples_of_" + name, STD[name], "\n".join('test "example in line %d" {\n%s\n}' % (l, t) for l, t in ex) + "\n")


def main():
    a = sys.argv[1:]
    if len(a) < 2:
        sys.exit(__doc__)
    out, t = a[0], None
    try:
        if a[1] in ("--tests", "--examples"):
            files = [example_file(m) if a[1] == "--examples" else (m, STD[m], read(STD[m])) for m in a[2:]]
            mods = [m for m, _, _ in files]
            t = Tr(needed(files))
            text = t.test_program(mods)
        else:
            t = Tr(needed([("main" if i == 0 else os.path.basename(p)[:-5], p, read(p)) for i, p in enumerate(a[1:])]))
            text = t.program("main")
    except No as e:
        sys.exit("bytes2c: %s" % e)
    with open(out, "w") as f:
        f.write(text)


if __name__ == "__main__":
    sys.setrecursionlimit(10000)
    main()
