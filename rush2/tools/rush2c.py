#!/usr/bin/env python3
"""rush2c.py OUT.c [--root NAME[<types>]]... FILE.rush...   translates library code of Rush 2 into C.

It exists to test and to measure the numeric library before the compiler can run it, and to compare the
compiler with an independent translation afterwards: the same operations in the same order, bit by bit.
Functions are made for the types they are used with. Three forms of one source:

    NAME        scalar C
    NAME_v      the vector mode: 4 lanes of f32 i32 u32 or 2 lanes of f64 int u64, `if` becomes a select;
                a function that uses something else is refused, as the lowering would refuse it
    --metal     text of the Metal shading language, scalar

    --kernel NAME   the function is not translated: it calls kernel_NAME…, written in C by hand, as the runtime will
    --fast      without the checks of indices and overflow, as when all of them are proved

Only what the library uses is understood; everything else stops with a message and a line. The parser is
the one of the reference model of the tests (tests/lang/tools/model).
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
for d in (os.environ.get("RUSH_MODEL", ""), os.path.join(HERE, "../tests/lang/tools/model")):
    if d and os.path.exists(os.path.join(d, "parser.py")):
        sys.path.insert(0, d)
        break
from parser import N, Parser, parse  # noqa: E402


def fields(self, *a):
    """`pub` in front of a field, which the model does not know yet"""
    return is_item(self, *a) and not (self.tok.v == "pub" and self.peek().k == "name" and self.peek(2).v == ":")


is_item, Parser.is_item = Parser.is_item, fields

INTS = {"i8": 8, "i16": 16, "i32": 32, "int": 64, "u8": 8, "u16": 16, "u32": 32, "u64": 64}
FLOATS = {"f32": 32, "f64": 64}
CNAME = {"i8": "int8_t", "i16": "int16_t", "i32": "int32_t", "int": "int64_t", "u8": "uint8_t", "u16": "uint16_t",
         "u32": "uint32_t", "u64": "uint64_t", "f32": "float", "f64": "double", "bool": "bool", "unit": "void", "str": "const char *", "char": "uint32_t", "range": "Range"}
SHORT = {"f32": "f32", "f64": "f64", "i32": "s32", "u32": "u32", "int": "s64", "u64": "u64"}
WRAP = {"+%": "+", "-%": "-", "*%": "*"}


class No(Exception):
    pass


def signed(t):
    return t in ("i8", "i16", "i32", "int")


def is_num(t):
    return t in INTS or t in FLOATS


def say(t):
    if isinstance(t, str):
        return t
    if not t:
        return ""
    if t[0] == "nom":
        return t[1] + ("<%s>" % ", ".join(say(x) for x in t[2]) if t[2] else "")
    return "%s<%s>" % (t[0], ", ".join(say(x) if isinstance(x, (str, tuple)) else str(x) for x in t[1:]))


class Inst:
    """A function for concrete types."""

    def __init__(self, fn, sub, selft, mode, name):
        self.fn, self.sub, self.selft, self.mode, self.name = fn, sub, selft, mode, name
        self.ptypes = self.ret = None


class Var:
    """term: the variable stands for what one round of a loop around adds up"""
    def __init__(self, t, c, mut=False, term=False):
        self.t, self.c, self.mut, self.term = t, c, mut, term


class Fns(dict):
    """Functions by name; one of the module that asks goes before one of another module with the same name."""
    asks = None

    def __getitem__(self, name):
        d = dict.__getitem__(self, name)
        return d.get(self.asks) or next(iter(d.values()))


class Tr:
    def __init__(self, files, metal=False, checks=True, kernels=()):
        self.metal, self.checks, self.kernels = metal, checks, kernels
        self.fns, self.types, self.traits, self.consts, self.impls = Fns(), {}, {}, {}, []
        self.mods = set()
        for path in files:
            mod = os.path.splitext(os.path.basename(path))[0]
            self.mods.add(mod)
            self.file = path
            for it in parse(open(path).read()).items:
                it.mod, it.file = mod, path
                if it.k == "fn":
                    self.put(self.fns.setdefault(it.name, {}), mod, it)
                elif it.k in ("struct", "enum"):
                    self.put(self.types, it.name, it)
                    if it.fns:
                        self.impls.append(N("impl", N("x", it), gens=it.gens, trait=None, where=[], fns=it.fns, types={}, consts={}, mod=mod, file=path,
                                            ty=N("tname", N("x", it), path=[it.name], args=[N("tname", N("x", it), path=[g.name], args=[]) for g in it.gens])))
                elif it.k == "alias":
                    self.put(self.types, it.name, it)
                elif it.k == "trait":
                    self.put(self.traits, it.name, it)
                elif it.k == "const":
                    self.put(self.consts, it.name, it)
                elif it.k == "impl":
                    self.impls.append(it)
                    for f in it.fns:
                        f.mod, f.file, f.impl = mod, path, it
        self.insts, self.queue, self.names = {}, [], {}
        self.typedefs, self.tnames, self.protos, self.bodies, self.data, self.after = [], {}, [], [], [], []
        self.tmp = self.tcount = 0
        self.line = 0
        self.cur = None
        self.around = []                    # names of the loops around the current place

    def put(self, table, name, it):
        if name in table:
            raise No("%s:%d: %s is declared twice" % (it.file, it.line, name))
        table[name] = it

    def no(self, msg, n=None):
        f = self.cur.fn if self.cur else None
        raise No("%s:%d: %s%s" % (getattr(f, "file", "?"), n.line if n is not None else self.line, msg,
                                  " (in %s)" % self.cur.name if self.cur else ""))

    # ---- types ---------------------------------------------------------------------------------
    def ty(self, n, sub):
        k = n.k
        if k == "tname":
            nm = n.path[-1]
            if len(n.path) == 1 and nm in sub:
                return sub[nm]
            if nm == "Self":
                return sub["Self"]
            if nm == "i64":
                return "int"
            if nm in CNAME and nm not in ("range", "unit"):
                return nm
            args = tuple(self.ty(a, sub) for a in n.args)
            if nm == "Range":
                return "range"
            if nm == "List":
                return ("list",) + args
            if nm == "Tensor":
                return ("tensor", args[0], args[1])
            if nm in self.types:
                d = self.types[nm]
                if d.k == "alias":
                    return self.ty(d.ty, dict(zip((g.name for g in d.gens), args)))
                return ("enum", nm) if d.k == "enum" else ("nom", nm, args)
            self.no("unknown type %s" % nm, n)
        if k == "trun":
            return ("run", self.ty(n.el, sub))
        if k == "tarr":
            return ("arr", self.ty(n.el, sub), self.number(n.n, sub))
        if k == "tmut":
            t = self.ty(n.ty, sub)
            return ("mrun", t[1]) if t[0] == "run" else ("mut", t)
        if k == "ttup":
            return ("tup", tuple(self.ty(x, sub) for x in n.items)) if n.items else "unit"
        if k == "topt":
            return ("opt", self.ty(n.ty, sub))
        if k == "tres":
            return ("res", self.ty(n.ok, sub))
        if k == "tfn":
            return ("fn", tuple(self.ty(p, sub) for p in n.params), self.ty(n.ret, sub) if n.ret else "unit")
        if k == "tnum":
            return ("num", n.v)
        if k == "tdims":
            return ("dims", len(n.dims))
        self.no("type %s" % k, n)

    def number(self, e, sub):
        if e.k == "int":
            return e.v
        if e.k == "name" and e.name in sub and sub[e.name][0] == "num":
            return sub[e.name][1]
        if e.k == "name" and e.name in self.consts:
            return self.number(self.consts[e.name].value, sub)
        if e.k == "bin" and e.op in "+-*":
            a, b = self.number(e.a, sub), self.number(e.b, sub)
            return a + b if e.op == "+" else a - b if e.op == "-" else a * b
        self.no("the size of an array must be a number", e)

    def match(self, n, t, sub, gens):
        """Binds the generic names in the type node n so that it equals t."""
        if n.k == "tname":
            nm = n.path[-1]
            if nm in gens:
                if nm in sub:
                    return sub[nm] == t or (is_num(sub[nm]) and is_num(t))
                sub[nm] = t
                return True
            if nm in ("List",):
                return isinstance(t, tuple) and t[0] == "list" and self.match(n.args[0], t[1], sub, gens)
            if nm == "Tensor":
                dims = n.args[1].dims if n.args[1].k == "tdims" else None
                if t[0] in ("run", "mrun", "list") and dims is not None and len(dims) == 1:
                    t = ("tensor", t[1], ("dims", 1))
                return t[0] == "tensor" and (dims is None or len(dims) == t[2][1]) and self.match(n.args[0], t[1], sub, gens)
            if nm in self.types and self.types[nm].k != "alias":
                return isinstance(t, tuple) and t[0] == "nom" and t[1] == nm and all(self.match(a, x, sub, gens) for a, x in zip(n.args, t[2]))
            return self.ty(n, sub) == t
        if n.k in ("trun", "tarr"):
            if not isinstance(t, tuple) or t[0] not in ("run", "mrun", "list", "arr"):
                return False
            if n.k == "tarr" and t[0] == "arr" and n.n.k == "name" and n.n.name in gens:
                sub[n.n.name] = ("num", t[2])
            return self.match(n.el, t[1], sub, gens)
        if n.k == "tmut":
            return self.match(n.ty, t, sub, gens)
        if n.k == "topt":
            return isinstance(t, tuple) and t[0] == "opt" and self.match(n.ty, t[1], sub, gens)
        if n.k == "tres":
            return isinstance(t, tuple) and t[0] == "res" and self.match(n.ok, t[1], sub, gens)
        if n.k == "ttup":
            return isinstance(t, tuple) and t[0] == "tup" and len(t[1]) == len(n.items) and all(self.match(a, x, sub, gens) for a, x in zip(n.items, t[1]))
        if n.k == "tfn":
            if not isinstance(t, tuple) or t[0] != "fn":
                return False
            ok = all(self.match(a, x, sub, gens) for a, x in zip(n.params, t[1]))
            return ok and (n.ret is None or self.match(n.ret, t[2], sub, gens))
        return False

    def ct(self, t):
        """The name of a type in C."""
        if isinstance(t, str):
            if self.cur is not None and self.cur.mode == "v" and t != "unit":
                return self.vt(t)
            if self.metal:
                return {"float": "float", "int32_t": "int", "uint32_t": "uint", "bool": "bool", "int64_t": "long", "uint64_t": "ulong",
                        "void": "void"}.get(CNAME[t], CNAME[t])
            return CNAME[t]
        vec = self.cur is not None and self.cur.mode == "v"
        key = (t, vec and self.cur.lanes)
        if key in self.tnames:
            return self.tnames[key]
        k = t[0]
        if k == "enum":
            return "int"
        self.tcount += 1
        nm = "T%d" % self.tcount
        if k == "tensor" and not vec:
            nm = "tensor%d_%s" % (t[2][1], t[1])
        if k == "res" and t[1][0] == "tensor":
            nm = "res_" + self.ct(t[1])
        if k in ("run", "list", "opt") and isinstance(t[1], str) and not vec:
            nm = "%s_%s" % (k, t[1])                    # tests write these names
        if k in ("run", "mrun"):
            if ("run", t[1]) != t:
                self.tnames[key] = self.ct(("run", t[1]))
                return self.tnames[key]
            text = "typedef struct { %s *p; int64_t n; } %s;" % (self.ct(t[1]), nm)
        elif k == "list":
            text = "typedef struct { %s *p; int64_t n, cap; } %s;" % (self.ct(t[1]), nm)
        elif k == "arr":
            text = "typedef struct { %s a[%d]; } %s;" % (self.ct(t[1]), t[2], nm)
        elif k == "opt":
            text = "typedef struct { bool some; %s v; } %s;" % (self.ct(t[1]), nm)
        elif k == "res":
            text = "typedef struct { bool ok; const char *text; %s v; } %s;" % (self.ct(t[1]), nm)
        elif k == "tup":
            text = "typedef struct { %s } %s;" % (" ".join("%s f%d;" % (self.ct(x), i) for i, x in enumerate(t[1])), nm)
        elif k == "tensor":
            text = "typedef struct { %s *p; %s d; } %s;" % (self.ct(t[1]), self.ct(("arr", "int", t[2][1])), nm)
        elif k == "nom":
            nm = t[1] + ("_%d" % self.tcount if t[2] or vec else "")
            text = "typedef struct %s { %s } %s;" % (nm, " ".join("%s %s;" % (self.ct(ft), fn) for fn, ft, _ in self.fields(t)), nm)
        elif k == "fn":
            text = "typedef %s (^%s)(%s);" % (self.ct(t[2]), nm, ", ".join(self.param_ct(x) for x in t[1]) or "void")
        else:
            self.no("type %s in C" % say(t))
        self.tnames[key] = nm
        self.typedefs.append(text)
        return nm

    def param_ct(self, t):
        return self.ct(t[1]) + " *" if t[0] == "mut" else self.ct(t)

    def vt(self, t):
        lanes = self.cur.lanes
        if t == "bool":
            return "uint32x4_t" if lanes == 4 else "uint64x2_t"
        bits = INTS.get(t) or FLOATS.get(t)
        if bits != 128 // lanes:
            self.no("%s does not fit into %d lanes" % (t, lanes))
        return {"f32": "float32x4_t", "i32": "int32x4_t", "u32": "uint32x4_t", "f64": "float64x2_t", "int": "int64x2_t", "u64": "uint64x2_t"}[t]

    def fields(self, t):
        d = self.types[t[1]]
        sub = dict(zip((g.name for g in d.gens), t[2]))
        sub["Self"] = t
        return [(f.name or "f%d" % i, self.ty(f.ty, sub), f.default) for i, f in enumerate(d.fields)]

    # ---- functions -----------------------------------------------------------------------------
    def instance(self, fn, sub, selft=None, mode="s", lanes=0):
        key = (id(fn), tuple(sorted((k, v) for k, v in sub.items())), selft, mode, lanes)
        if key in self.insts:
            return self.insts[key]
        base = fn.name
        tag = [selft[1] if selft[0] == "tensor" else say(selft)] if selft is not None else []
        tag += [say(sub[g.name]) for g in fn.gens if sub[g.name] != ("dim",)]
        nm = re.sub(r"\W+", "_", "_".join([base] + tag)).strip("_")
        if mode == "v":
            nm += "_v"
        c = nm
        i = 2
        while c in self.names:
            c = "%s_%d" % (nm, i)
            i += 1
        self.names[c] = key
        s = dict(sub)
        if selft is not None:
            s["Self"] = selft
        it = Inst(fn, s, selft, mode, c)
        it.lanes = lanes
        self.insts[key] = it
        it.ptypes = []
        if fn.slf:
            it.ptypes.append(("mut", selft) if fn.slf == "mut" else selft)
        for p in fn.params:
            t = self.ty(p.ty, s)
            if p.mut and t[0] == "run":
                t = ("mrun", t[1])
            elif p.mut and t[0] != "mrun":
                t = ("mut", t)
            it.ptypes.append(t)
        it.ret = self.ty(fn.ret, s) if fn.ret is not None else "unit"
        self.queue.append(it)
        return it

    def run(self):
        while self.queue:
            it = self.queue.pop()
            self.function(it)

    def function(self, it):
        self.cur, fn = it, it.fn
        self.fns.asks = getattr(fn, "mod", None)
        self.env = [{}]
        self.around = []
        names = (["self"] if fn.slf else []) + [p.name for p in fn.params]
        ps = []
        for nm, t in zip(names, it.ptypes):
            c = self.fresh(nm)
            if t[0] == "mut":
                ps.append("%s *%s" % (self.ct(t[1]), c))
                self.env[-1][nm] = Var(t[1], "(*%s)" % c, True)
            elif self.by_address(t):
                ps.append("const %s *%s" % (self.ct(t), c))
                self.env[-1][nm] = Var(t, "(*%s)" % c)
            else:
                ps.append("%s %s" % (self.ct(t), c))
                self.env[-1][nm] = Var(t, c, t[0] == "mrun")
        head = "%s %s(%s)" % (self.ct(it.ret), it.name, ", ".join(ps) or "void")
        if fn.body is None:
            self.no("%s has no body" % it.name, fn)
        owed = []
        im = getattr(fn, "impl", None)
        gens = {g.name for g in list(fn.gens) + (list(im.gens) if im else [])}
        for nm, tn in ([("self", im.ty)] if fn.slf and im else []) + [(p.name, p.ty) for p in fn.params]:
            if tn.k == "tname" and tn.path[-1] == "Tensor" and tn.args[1].k == "tdims":
                for i, d in enumerate(tn.args[1].dims):
                    if d is not None and d.k == "name" and d.name in gens:
                        c = "%s.d.a[%d]" % (self.env[-1][nm].c, i)
                        if d.name in self.env[-1]:
                            owed.append("  CHECK(%s == %s, %d);" % (self.env[-1][d.name].c, c, fn.line))
                        else:
                            v = self.fresh(d.name)
                            owed.append("  const int64_t %s = %s;" % (v, c))
                            self.env[-1][d.name] = Var("int", v)
        if fn.name in self.kernels and it.mode == "s":
            body = ["  kernel_%s(%s);" % (it.name, ", ".join(re.search(r"(\w+)$", x).group(1) for x in ps))]
            self.protos.append("static %s;" % head)
            self.bodies.append("\n".join(["", "static %s {" % head] + body + ["}"]))
            self.cur = None
            return
        if self.checks and it.mode == "s":
            for c in fn.clauses:
                if c.k == "requires":
                    owed.append("  CHECK(%s, %d);" % (self.cond(c.e), c.line))
        t, body = self.block(fn.body, it.ret)
        body = owed + body
        inl = "" if self.metal else "static " if it.mode == "s" else "static inline "
        if any(a[0] == "cold" for a in fn.attrs or ()) and not self.metal:
            inl += "__attribute__((noinline, cold)) "
        self.protos.append(inl + head + ";")
        out = ["", "%s%s {" % (inl, head)] + body
        out.append("}")
        self.bodies.append("\n".join(out))
        self.cur = None

    @staticmethod
    def by_address(t):
        return isinstance(t, tuple) and t[0] == "arr" and t[2] > 8

    def fresh(self, nm):
        self.tmp += 1
        return "%s_%d" % (re.sub(r"\W", "_", nm), self.tmp)

    def find(self, nm):
        for e in reversed(self.env):
            if nm in e:
                return e[nm]
        return None

    # ---- blocks and statements -----------------------------------------------------------------
    def block(self, b, want):
        """Statements of the body of a function; the value is returned."""
        self.env.append({})
        out, t = self.stmts(b.stmts, want, "return")
        self.env.pop()
        return t, ["  " + x for x in out]

    def stmts(self, stmts, want, result):
        """result: None = the value is dropped, "return", or the name of a variable that takes it."""
        out, t = [], "unit"
        for i, s in enumerate(stmts):
            self.line = s.line
            last = i == len(stmts) - 1
            if last and s.k == "do" and want != "unit" and result is not None:
                t, c = self.ex(s.e, want)
                if t == "never":
                    out.append(c + ";")
                    continue
                if want is not None:
                    c = self.conv(t, want, c, s)
                    t = want
                if result == "return":
                    out.append("return %s;" % c)
                else:
                    out.append((result, c))
                continue
            t2 = self.stmt(s, out)
            if last:
                t = t2
        return out, t

    def stmt(self, s, out):
        k = s.k
        if k == "let":
            return self.let(s, out)
        if k == "tlet":
            return self.tlet(s, out)
        if k == "do":
            t, c = self.ex(s.e, None, drop=True)
            out.append(c + ";" if c else "")
            return t
        if k == "assign":
            return self.assign(s, out)
        if k == "return":
            if s.e is None:
                out.append("return;")
            else:
                t, c = self.ex(s.e, self.cur.ret)
                out.append("return %s;" % self.conv(t, self.cur.ret, c, s))
            return "never"
        if k in ("break", "continue"):
            if s.label:
                out.append("goto %s_%s;" % (k, s.label))
            else:
                out.append(k + ";")
            return "never"
        if k == "while":
            return self.while_(s, out, lambda: "while (%s) {" % self.cond(s.cond))
        if k == "loop":
            return self.while_(s, out, lambda: "for (;;) {")
        if k == "for":
            return self.for_(s, out)
        if k == "assert":
            c = self.cond(s.cond)
            out.append("CHECK(%s, %d);" % (c, s.line))
            return "unit"
        self.no("statement %s" % k, s)

    def loop_body(self, s, out, close=True):
        self.env.append({})
        body, _ = self.stmts(s.body.stmts, None, None)
        self.env.pop()
        out.extend("  " + x for x in body)
        if s.label:
            out.append("  continue_%s:;" % s.label)
        if close:
            out.append("}")
            if s.label:
                out.append("break_%s:;" % s.label)

    def while_(self, s, out, head):
        self.env.append({})
        own = self.plain_loop(s, out)
        out.extend("%s %s = %s;" % (self.ct(v.t), t, "-0.0f" if v.t == "f32" else "-0.0") for v, t in own)
        out.append(head())
        self.loop_body(s, out)
        out.extend("%s = %s + %s;" % (v.c, v.c, t) for v, t in own)
        self.env.pop()
        return "unit"

    def let(self, s, out):
        want = self.ty(s.ty, self.cur.sub) if s.ty is not None else None
        p = s.pat
        if s.value is not None and s.value.k == "mut":
            t, c = self.place(s.value.place)
            v = self.fresh(p.name)
            if t[0] in ("mrun", "run"):
                out.append("%s %s = %s;" % (self.ct(t), v, c))
                self.env[-1][p.name] = Var(("mrun", t[1]), v, True)
            else:
                out.append("%s *%s = &%s;" % (self.ct(t), v, c))
                self.env[-1][p.name] = Var(t, "(*%s)" % v, True)
            return "unit"
        if s.value is None:
            v = self.fresh(p.name)
            out.append("%s %s;" % (self.ct(want), v))
            self.env[-1][p.name] = Var(want, v, True)
            return "unit"
        if want is None and s.mut and s.value.k in ("list", "repeat"):
            want = ("list", None)
        t, c = self.ex(s.value, want)
        if t in ("ilit", "flit"):
            want = "int" if t == "ilit" else "f64"
        if want is not None and want != ("list", None):
            if s.els is not None:
                pass
            else:
                c = self.conv(t, want, c, s)
                t = want
        if s.els is not None:
            v = self.fresh("o")
            out.append("%s %s = %s;" % (self.ct(t), v, c))
            if p.k != "pctor" or p.path != ["Some"] or t[0] != "opt":
                self.no("let ... else for this pattern", s)
            self.env.append({})
            body, bt = self.stmts(s.els.stmts, None, None)
            self.env.pop()
            out.append("if (!%s.some) {" % v)
            out.extend("  " + x for x in body)
            out.append("}")
            self.bind(p.items[0][1], t[1], v + ".v", out)
            return "unit"
        self.bind(p, t, c, out, s.mut)
        return "unit"

    def tlet(self, s, out):
        """let c[i, j in 0..n] = e, without sums"""
        env, ns, vs = {}, [], []
        for i in s.idx:
            if i.range is not None:
                if i.range.k != "range" or i.range.a.k != "int" or i.range.a.v != 0:
                    self.no("an index that does not begin at 0", s)
                n = self.exw(i.range.b, "int") + (" + 1" if i.range.incl else "")
            else:
                found = []

                def f(x, _):
                    if x.k == "index":
                        for j, y in enumerate(x.idx):
                            if y.k == "name" and y.name == i.name:
                                found.append((x.e, j))
                self.walk(s.value, f)
                if not found:
                    self.no("the range of %s is unknown" % i.name, s)
                t, c = self.place(found[0][0]) if self.is_place(found[0][0]) else self.ex(found[0][0], None)
                n = "%s.d.a[%d]" % (c, found[0][1]) if t[0] == "tensor" else str(t[2]) if t[0] == "arr" else c + ".n"
            ns.append(self.fresh("n"))
            vs.append(self.fresh(i.name))
            out.append("int64_t %s = %s; if (%s < 0) %s = 0;" % (ns[-1], n, ns[-1], ns[-1]))
            env[i.name] = Var("int", vs[-1])
        self.env.append(env)
        t, _ = self.silent(lambda: self.ex(s.value, None))
        t = {"ilit": "int", "flit": "f64"}.get(t, t)
        value = self.exw(s.value, t)
        self.env.pop()
        c, tt = self.fresh(s.name), ("tensor", t, ("dims", len(ns)))
        out.append("%s %s = { ALLOC(%s, %s), { %s } };" % (self.ct(tt), c, self.ct(t), " * ".join(ns), ", ".join(ns)))
        at = vs[0]
        for n, v in list(zip(ns, vs))[1:]:
            at = "(%s) * %s + %s" % (at, n, v)
        for n, v in zip(ns, vs):
            out.append("for (int64_t %s = 0; %s < %s; %s++)" % (v, v, n, v))
        out.append("  %s.p[%s] = %s;" % (c, at, value))
        self.env[-1][s.name] = Var(tt, c)
        return "unit"

    def bind(self, p, t, c, out, mut=False):
        if p.k == "pwild":
            out.append("(void)(%s);" % c)
            return
        if p.k == "pname":
            v = self.fresh(p.name)
            out.append("%s %s = %s;" % (self.ct(t), v, c))
            self.env[-1][p.name] = Var(t, v, mut or p.mut)
            return
        if p.k == "ptup" and t[0] == "tup":
            v = self.fresh("t")
            out.append("%s %s = %s;" % (self.ct(t), v, c))
            for i, q in enumerate(p.items):
                self.bind(q, t[1][i], "%s.f%d" % (v, i), out, mut)
            return
        self.no("pattern %s" % p.k, p)

    def assign(self, s, out):
        if s.place.k == "tuple":
            t, c = self.ex(s.value, ("tup", tuple(self.place(x)[0] for x in s.place.items)))
            v = self.fresh("t")
            out.append("%s %s = %s;" % (self.ct(t), v, c))
            for i, x in enumerate(s.place.items):
                out.append("%s = %s.f%d;" % (self.place(x)[1], v, i))
            return "unit"
        if s.place.k == "name" and s.place.name == "_":
            t, c = self.ex(s.value, None)
            out.append("(void)(%s);" % c)
            return "unit"
        pt, pc = self.place(s.place)
        if s.op == "=":
            t, c = self.ex(s.value, pt)
            out.append("%s = %s;" % (pc, self.conv(t, pt, c, s)))
            return "unit"
        op = s.op[:-1]
        if pt[0] == "nom" or (isinstance(pt, tuple)):
            t, c = self.trait_op(op, pt, pc, s.value, s)
            out.append("%s = %s;" % (pc, self.conv(t, pt, c, s)))
            return "unit"
        want = "int" if op in ("<<", ">>") else pt
        if op in ("+", "-") and pt in FLOATS and self.product(s.value)[0] is not None:
            p, kp = self.product(s.value)
            if kp:
                self.no("a product in parentheses beside += or -=: remove them or give it a name", s)
            out.append("%s = %s;" % (pc, self.fma(op, pt, self.exw(p.a, pt), self.exw(p.b, pt), pc, False)))
            return "unit"
        t, c = self.ex(s.value, want)
        c = self.conv(t, want, c, s)
        out.append("%s = %s;" % (pc, self.arith(op, pt, pc, c, s, store=True)))
        return "unit"

    # ---- what a loop adds up (spec 6.1) ----------------------------------------------------------
    def walk(self, n, f, inner=False):
        """f(node, inside of an inner loop?) for all nodes; f answers False to go no deeper."""
        if isinstance(n, (list, tuple)):
            for x in n:
                self.walk(x, f, inner)
        elif isinstance(n, N):
            if f(n, inner) is False:
                return
            deeper = inner or n.k in ("for", "while", "loop")
            for k, v in n.__dict__.items():
                if k not in ("k", "line", "col"):
                    self.walk(v, f, deeper)

    def left(self, s):
        """Does break, return or ? leave this loop?"""
        found = []

        def f(n, inner):
            if n.k == "closure":
                return False
            if n.k in ("return", "try") or n.k == "break" and (not inner or n.label):
                found.append(n)
        self.walk(s.body, f)
        return bool(found)

    def adds(self, body, name):
        """(terms in the body itself, terms in inner loops), or None when the variable is used in another way"""
        direct, deep, bad = [], [], []

        def f(n, inner):
            if n.k == "assign" and n.place.k == "name" and n.place.name == name and n.op in ("+=", "-="):
                (deep if inner else direct).append(n)
                self.walk(n.value, f, inner)
                return False
            if n.k == "name" and n.name == name or n.k == "pname" and n.name == name:
                bad.append(n)
        self.walk(body, f)
        return None if bad or not direct and not deep else (len(direct), len(deep))

    def accumulators(self, s):
        """{name: number of terms, inner loops count as many}: the floats that the loop only adds up"""
        if s.strict or self.left(s):
            return {}
        r = {}
        for e in self.env:
            for nm, v in e.items():
                if v.mut and v.t in FLOATS and self.find(nm) is v:
                    k = self.adds(s.body, nm)
                    if k is not None:
                        r[nm] = k[0] + 2 * k[1]
        return r

    def chain(self, s, counter):
        """Does the loop walk across rows, once for each column? b[k, j], rows[k][j], b[k * n + j] with j from around."""
        if counter is None:
            return False
        around = set().union(*self.around) if self.around else set()
        found = []

        def names(n):
            r = set()
            self.walk(n, lambda x, _: r.add(x.name) if x.k == "name" else None)
            return r

        def f(n, inner):
            if n.k != "index":
                return
            path, q = [], n
            while q.k == "index":
                path.insert(0, q.idx)
                q = q.e
            at = [i for i, b in enumerate(path) if counter in names(b)]
            if not at:
                return
            b = path[at[-1]]
            j = [i for i, x in enumerate(b) if counter in names(x)][-1]
            behind = names(b[j + 1:]) | names(path[at[-1] + 1:])

            def g(m, _):
                if m.k == "bin" and m.op == "+":
                    for x, y in ((m.a, m.b), (m.b, m.a)):
                        while x.k == "paren":
                            x = x.e
                        if x.k == "bin" and x.op == "*" and counter in names(x) and names(y) & around:
                            found.append(m)
            self.walk(b[j], g)
            if behind & around:
                found.append(n)
        self.walk(s.body, f)
        return bool(found)

    def plain_loop(self, s, out):
        """The body of while, loop and strict for: a sum of the loop around gets their total as one term."""
        own = []
        for nm in {nm for e in self.env for nm in e}:
            v = self.find(nm)
            if v.term and self.adds(s.body, nm):
                t = self.fresh("s")
                own.append((v, t))
                self.env[-1][nm] = Var(v.t, t, True)
        return own

    def for_(self, s, out):
        q, p = s.seq, s.pat
        rev = False
        step = None
        while True:
            if q.k == "paren":
                q = q.e
            elif q.k == "call" and q.f.k == "field" and q.f.name == "rev" and not q.args:
                q, rev = q.f.e, True
            elif q.k == "call" and q.f.k == "field" and q.f.name in ("step", "step_by") and len(q.args) == 1:
                step = self.exw(q.args[0].e, "int")
                q = q.f.e
            else:
                break
        if rev and step:
            self.no("rev with step", s)
        pair = q.k == "call" and q.f.k == "field" and q.f.name == "zip"
        sums = self.accumulators(s)
        # rounds: how many; at(r): what the pattern gets in round r
        out.append("{")
        rounds = self.fresh("n")
        t0 = q
        self.env.append({})
        if q.k == "range":
            a, b = self.exw(q.a, "int"), self.exw(q.b, "int")
            if q.incl:
                b = "(%s) + 1" % b
            first = self.fresh("a")
            out.append("int64_t %s = %s, %s = (%s) - %s; if (%s < 0) %s = 0;" % (first, a, rounds, b, first, rounds, rounds))
            src = None
        elif pair:
            en = mut = False
            src, ts = self.fresh("r"), []
            for i, x in enumerate((q.f.e, q.args[0].e)):
                t, c = self.ex(x, None)
                ts.append(t[1])
                out.append("%s %s%d = %s;" % (self.ct(("run", t[1])), src, i, self.conv(t, ("run", t[1]), c, s)))
            out.append("int64_t %s = MIN_INT(%s0.n, %s1.n);" % (rounds, src, src))
            t = ("run", ("tup", tuple(ts)))
        else:
            en = q.k == "call" and q.f.k == "field" and q.f.name == "enumerate"
            if en:
                q = q.f.e
            mut = q.k == "mut"
            t, c = self.place(q.place) if mut else self.ex(q, None)
            if t == "range":
                self.no("a range with a name as the source of a loop", s)
            src = self.fresh("r")
            t2 = ("mrun", t[1]) if mut else ("run", t[1])
            out.append("%s %s = %s; int64_t %s = %s.n;" % (self.ct(t2), src, self.conv(t, t2, c, s), rounds, src))
        if step:
            st = self.fresh("step")
            out.append("int64_t %s = %s; CHECK(%s >= 1, %d); %s = (%s + %s - 1) / %s;" % (st, step, st, s.line, rounds, rounds, st, st))

        def at(r):
            if rev:
                return "%s - 1 - (%s)" % (rounds, r)
            return "(%s) * %s" % (r, st) if step else r

        def body(r, places, out):
            """One round; places: where the values of the round are added"""
            i = self.fresh(p.name if p.k == "pname" and src is None else "i")
            out.append("  const int64_t %s = %s%s;" % (i, first + " + " if src is None else "", at(r)))
            self.env.append({})
            counter = None
            names = set()
            self.walk(p, lambda n, _: names.add(n.name) if n.k == "pname" else None)
            if src is None:
                if p.k == "pname":
                    self.env[-1][p.name] = Var("int", i)
                    counter = p.name
            else:
                pp = p
                if en:
                    if p.k != "ptup":
                        self.no("enumerate needs a pair", s)
                    if p.items[0].k == "pname":
                        self.env[-1][p.items[0].name] = Var("int", i)
                        counter = p.items[0].name
                    pp = p.items[1]
                if mut:
                    self.env[-1][pp.name] = Var(t[1], "%s.p[%s]" % (src, i), True)
                elif pair:
                    pre = []
                    for j, x in enumerate(pp.items):
                        self.bind(x, t[1][1][j], "%s%d.p[%s]" % (src, j, i), pre)
                    out.extend("  " + x for x in pre)
                else:
                    pre = []
                    self.bind(pp, t[1], "%s.p[%s]" % (src, i), pre)
                    out.extend("  " + x for x in pre)
            many = []
            for nm, place in places.items():
                v = self.find(nm)
                if sums[nm] == 1:
                    self.env[-1][nm] = Var(v.t, place, True)
                else:
                    tt = self.fresh("t")
                    out.append("  %s %s = %s;" % (self.ct(v.t), tt, "-0.0f" if v.t == "f32" else "-0.0"))
                    self.env[-1][nm] = Var(v.t, tt, True, True)
                    many.append((place, tt))
            if many and self.has_continue(s):
                self.no("continue in a loop with several terms", s)
            self.around.append(names)
            self.loop_body(s, out, close=False)
            self.around.pop()
            out.extend("  %s = %s + %s;" % (place, place, tt) for place, tt in many)
            self.env.pop()
            return counter

        r = self.fresh("r")
        if not sums:
            own = self.plain_loop(s, out)
            out.extend("%s %s = %s;" % (self.ct(v.t), t1, "-0.0f" if v.t == "f32" else "-0.0") for v, t1 in own)
            out.append("for (int64_t %s = 0; %s < %s; %s++) {" % (r, r, rounds, r))
            body(r, {}, out)
            out.append("}")
            out.extend("%s = %s + %s;" % (v.c, v.c, t1) for v, t1 in own)
        else:
            vs = {nm: self.find(nm) for nm in sums}
            zero = {nm: "-0.0f" if v.t == "f32" else "-0.0" for nm, v in vs.items()}
            counter = p.name if p.k == "pname" and src is None else p.items[0].name if src is not None and en and p.items[0].k == "pname" else None
            chain = self.chain(s, counter)
            if not chain:
                k, blocks, ls = self.fresh("q"), {}, {}
                nb, end, lane = self.fresh("nb"), self.fresh("e"), self.fresh("k")
                out.append("if (%s >= 16) { int64_t %s = (%s + 16383) / 16384;" % (rounds, nb, rounds))
                for nm, v in vs.items():
                    blocks[nm], ls[nm] = self.fresh("b"), self.fresh("l")
                    out.append("%s %s_few[8], *%s = %s <= 8 ? %s_few : ALLOC(%s, %s);" % (self.ct(v.t), blocks[nm], blocks[nm], nb, blocks[nm], self.ct(v.t), nb))
                out.append("for (int64_t %s = 0; %s < %s; %s++) { int64_t %s = %s * 16384, %s = MIN_INT(%s, %s + 16384);" % (k, k, nb, k, r, k, end, rounds, r))
                for nm, v in vs.items():
                    out.append("%s %s[32]; for (int j_ = 0; j_ < 32; j_++) %s[j_] = %s;" % (self.ct(v.t), ls[nm], ls[nm], zero[nm]))
                deep = []
                self.walk(s.body, lambda n, _: deep.append(n) if n.k in ("for", "while", "loop", "continue") else None)
                if not deep:
                    # nothing but the sums changes: clang may take the 32 rounds as lanes
                    stores = []
                    self.walk(s.body, lambda n, _: stores.append(n) if n.k == "assign" and n.place.k != "name" or n.k == "mut" else None)
                    lanes_ = '_Pragma("clang loop vectorize(assume_safety) interleave_count(8) unroll(disable)") ' if not stores else ""
                    out.append("for (; %s + 32 <= %s; %s += 32) %sfor (int %s = 0; %s < 32; %s++) {" % (r, end, r, lanes_, lane, lane, lane))
                    body("%s + %s" % (r, lane), {nm: "%s[%s]" % (ls[nm], lane) for nm in vs}, out)
                    out.append("}")
                out.append("for (; %s < %s; %s++) {" % (r, end, r))
                body(r, {nm: "%s[%s & 31]" % (ls[nm], r) for nm in vs}, out)
                out.append("}")
                for nm, v in vs.items():
                    out.append("%s[%s] = fold_%s(%s);" % (blocks[nm], k, v.t, ls[nm]))
                out.append("}")
                for nm, v in vs.items():
                    out.append("%s = %s + add_up_%s(%s, %s, %s);" % (v.c, v.c, v.t, zero[nm], blocks[nm], nb))
                out.append("} else {")
            else:
                out.append("{")
            ss = {}
            for nm, v in vs.items():
                ss[nm] = self.fresh("s")
                out.append("%s %s = %s;" % (self.ct(v.t), ss[nm], zero[nm] if v.term else v.c))
            out.append("for (int64_t %s = 0; %s < %s; %s++) {" % (r, r, rounds, r))
            body(r, ss, out)
            out.append("}")
            for nm, v in vs.items():
                out.append("%s = %s;" % (v.c, "%s + %s" % (v.c, ss[nm]) if v.term else ss[nm]))
            out.append("}")
        self.env.pop()
        out.append("}")
        if s.label:
            out.append("break_%s:;" % s.label)
        return "unit"

    def has_continue(self, s):
        found = []
        self.walk(s.body, lambda n, inner: found.append(n) if n.k == "continue" and (not inner or n.label) else None)
        return bool(found)

    # ---- places --------------------------------------------------------------------------------
    def place(self, n):
        if n.k == "paren":
            return self.place(n.e)
        if n.k == "mut":
            return self.place(n.place)
        if n.k == "name":
            v = self.find(n.name)
            if v is None:
                self.no("unknown name %s" % n.name, n)
            return v.t, v.c
        if n.k in ("field", "tupat"):
            t, c = self.place(n.e)
            return self.member(n, t, c)
        if n.k == "index":
            t, c = self.place(n.e)
            return self.index(n, t, c)
        if n.k == "call":
            t, c = self.ex(n)
            return t, c
        return self.ex(n)

    def member(self, n, t, c):
        if n.k == "tupat":
            if t[0] == "tup":
                return t[1][n.i], "%s.f%d" % (c, n.i)
            if t[0] == "nom":
                f = self.fields(t)[n.i]
                return f[1], "%s.%s" % (c, f[0])
        elif t[0] == "nom":
            for f in self.fields(t):
                if f[0] == n.name:
                    return f[1], "%s.%s" % (c, f[0])
        elif t[0] == "tensor" and n.name == "shape":
            return ("arr", "int", t[2][1]), c + ".d"
        self.no("%s has no field %s" % (say(t), getattr(n, "name", getattr(n, "i", "?"))), n)

    def index(self, n, t, c):
        if t[0] == "tensor":
            if len(n.idx) == 1 and (t[2][1] == 2 or n.idx[0].k == "range"):
                x, rank, el = n.idx[0], t[2][1], self.ct(t[1])
                run = self.ct(("run", t[1]))
                if x.k != "range":
                    return ("run", t[1]), "({ %s *t_ = &(%s); int64_t i_ = %s; IDX(i_, t_->d.a[0], %d); (%s){ t_->p + i_ * t_->d.a[1], t_->d.a[1] }; })" % (
                        self.ct(t), c, self.exw(x, "int"), n.line, run) if self.lvalue(c) else "({ %s t_ = %s; int64_t i_ = %s; IDX(i_, t_.d.a[0], %d); (%s){ t_.p + i_ * t_.d.a[1], t_.d.a[1] }; })" % (
                        self.ct(t), c, self.exw(x, "int"), n.line, run)
                a = "0" if x.a is None else self.exw(x.a, "int")
                b = "t_.d.a[0]" if x.b is None else self.exw(x.b, "int")
                w = " * t_.d.a[1]" if rank == 2 else ""
                return t, "({ %s t_ = %s; int64_t a_ = %s, b_ = %s; SLICE(a_, b_, t_.d.a[0], %d); (%s){ t_.p + a_%s, { b_ - a_%s } }; })" % (
                    self.ct(t), c, a, b, n.line, self.ct(t), w, ", t_.d.a[1]" if rank == 2 else "")
            if len(n.idx) != t[2][1]:
                self.no("a tensor needs all its indices here", n)
            at = None
            for i, x in enumerate(n.idx):
                j = self.exw(x, "int")
                if self.checks:
                    j = "IDX(%s, %s.d.a[%d], %d)" % (j, c, i, n.line)
                at = j if at is None else "(%s) * %s.d.a[%d] + %s" % (at, c, i, j)
            return t[1], "%s.p[%s]" % (c, at)
        x = n.idx[0]
        ln = str(t[2]) if t[0] == "arr" else c + ".n"
        base = c + (".a" if t[0] == "arr" else ".p")

        def bound(b, default):
            if b is None:
                return default
            if b.k == "fromend":
                return "(%s - %s)" % (ln, self.exw(b.e, "int"))
            return self.exw(b, "int")
        if x.k == "range":
            a, b = bound(x.a, "0"), bound(x.b, ln)
            if x.incl:
                b = "(%s + 1)" % b
            el = t[1]
            rt = ("mrun", el) if t[0] == "mrun" else ("run", el)
            return rt, "({ int64_t a_ = %s, b_ = %s; SLICE(a_, b_, %s, %d); (%s){ (%s *)%s + a_, b_ - a_ }; })" % (a, b, ln, n.line, self.ct(rt), self.ct(el), base)
        i = bound(x, None)
        if self.checks and not (t[0] == "arr" and x.k == "int"):
            i = "IDX(%s, %s, %d)" % (i, ln, n.line)
        return t[1], "%s[%s]" % (base, i)

    @staticmethod
    def lvalue(c):
        return re.fullmatch(r"\(*\*?[A-Za-z_]\w*\)*", c) is not None

    # ---- expressions ---------------------------------------------------------------------------
    def exw(self, n, want):
        t, c = self.ex(n, want)
        return self.conv(t, want, c, n)

    def cond(self, n):
        if n.k == "cond":
            self.no("let inside of a condition", n)
        t, c = self.ex(n, "bool")
        if t != "bool":
            self.no("a condition is wanted, found %s" % say(t), n)
        return c

    def conv(self, t, want, c, n):
        if t == want or want is None or t == "never":
            return c
        if want == "unit":
            return c
        if t in ("ilit", "flit") and is_num(want):
            return self.lit(want, c, n)
        if t == "ilit" and want == "flit":
            return c
        v = self.cur is not None and self.cur.mode == "v"
        if is_num(t) and is_num(want):
            if t in INTS and want in FLOATS:
                return self.convert(t, want, c)
            if t == "f32" and want == "f64":
                return "(double)(%s)" % c
            if t in INTS and want in INTS and not v:
                wide = INTS[want] > INTS[t] and (signed(want) or not signed(t))
                if wide:
                    return "(%s)(%s)" % (CNAME[want], c)
                if t == "int":
                    return "NARROW(%s, %s, %d)" % (CNAME[want], c, n.line)
        if want[0] == "res" and t[0] != "res":
            return "(%s){ .ok = 1, .v = %s }" % (self.ct(want), self.conv(t, want[1], c, n))
        if isinstance(want, tuple) and isinstance(t, tuple):
            if want[0] == "tensor" and want[2][1] == 1 and t[0] in ("run", "mrun", "list", "arr"):
                r = ("run", t[1])
                return "({ %s r_ = %s; (%s){ r_.p, { r_.n } }; })" % (self.ct(r), self.conv(t, r, c, n), self.ct(want))
            if t[0] == "tensor" and t[2][1] == 1 and want[0] in ("run", "mrun"):
                return "({ %s t_ = %s; (%s){ t_.p, t_.d.a[0] }; })" % (self.ct(t), c, self.ct(want))
            if want[0] in ("run", "mrun") and t[0] in ("list", "arr", "mrun", "run") and t[1] == want[1]:
                if t[0] in ("mrun", "run"):
                    return c
                if t[0] == "arr":
                    return "(%s){ (%s *)(%s).a, %d }" % (self.ct(want), self.ct(t[1]), c, t[2])
                return "({ %s l_ = %s; (%s){ l_.p, l_.n }; })" % (self.ct(t), c, self.ct(want))
            if want[0] == "arr" and t[0] in ("run", "mrun", "list") and t[1] == want[1]:
                return "({ %s r_ = %s; CHECK(r_.n == %d, %d); %s o_; memcpy(o_.a, r_.p, sizeof o_); o_; })" % (self.ct(t), c, want[2], n.line, self.ct(want))
            if want[0] == "list" and t[0] in ("run", "mrun", "arr") and t[1] == want[1]:
                r = self.conv(t, ("run", t[1]), c, n)
                return "({ %s r_ = %s; %s l_ = { ALLOC(%s, r_.n), r_.n, r_.n }; memcpy(l_.p, r_.p, r_.n * sizeof *r_.p); l_; })" % (
                    self.ct(("run", t[1])), r, self.ct(want), self.ct(t[1]))
        if isinstance(want, tuple) and want[0] == "opt" and t != ("none",):
            return "(%s){ 1, %s }" % (self.ct(want), self.conv(t, want[1], c, n))
        self.no("%s where %s is wanted" % (say(t), say(want)), n)

    def lit(self, t, v, n):
        """A constant. v: a Python number."""
        if t in INTS:
            if not isinstance(v, int):
                self.no("a float constant where %s is wanted" % t, n)
            c = ("%d%s" % (v, "ull" if t == "u64" else "u" if t == "u32" else "ll" if t == "int" and abs(v) > 2147483647 else "")) if v > -(1 << 63) else "INT64_MIN"
            if self.metal:
                c = c.replace("ull", "ul").replace("ll", "l")
            if t == "i32" and v == -(1 << 31):
                c = "(-2147483647 - 1)"
        elif t == "f32":
            import struct
            f = struct.unpack("f", struct.pack("f", v))[0]
            c = "%sf" % f.hex() if not self.metal else "%sf" % ("%.9g" % f if "." in "%.9g" % f or "e" in "%.9g" % f else "%.9g.0" % f)
        else:
            c = float(v).hex()
        if self.cur.mode == "v":
            return "vdupq_n_%s(%s)" % (SHORT[t], c)
        if isinstance(v, (int, float)) and (v < 0 or (v == 0 and str(v)[0] == "-")):
            return "(%s)" % c
        return c

    def ex(self, n, want=None, drop=False):
        self.line = n.line
        m = getattr(self, "e_" + n.k, None)
        if m is None:
            self.no("expression %s" % n.k, n)
        if n.k in ("if", "block", "match"):
            return m(n, want, drop)
        return m(n, want)

    def e_int(self, n, want):
        if want is not None and is_num(want):
            return want, self.lit(want, n.v, n)
        return "ilit", n.v

    def e_float(self, n, want):
        if want in FLOATS:
            return want, self.lit(want, n.v, n)
        return "flit", n.v

    def e_bool(self, n, want):
        if self.cur.mode == "v":
            return "bool", ("vdupq_n_%s(%s)" % ("u32" if self.cur.lanes == 4 else "u64", "-1" if n.v else "0"))
        return "bool", "true" if n.v else "false"

    def e_none(self, n, want):
        if want is None or want[0] != "opt":
            self.no("None of which type", n)
        return want, "(%s){ 0 }" % self.ct(want)

    def e_unit(self, n, want):
        return "unit", ""

    def e_str(self, n, want):
        return "str", '"%s"' % n.v.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")

    def e_fstr(self, n, want):
        return "str", '"%s"' % "".join(x if isinstance(x, str) else "{}" for x in n.parts).replace('"', '\\"')

    def e_paren(self, n, want):
        t, c = self.ex(n.e, want)
        if t in ("ilit", "flit"):
            return t, c
        return t, "(%s)" % c

    def e_name(self, n, want):
        v = self.find(n.name)
        if v is not None:
            return v.t, v.c
        if n.name in self.cur.sub and self.cur.sub[n.name][0] == "num":
            k = self.cur.sub[n.name][1]
            return ("ilit", k) if want is None or not is_num(want) else (want, self.lit(want, k, n))
        if n.name in self.consts:
            return self.const(self.consts[n.name], want, n)
        std = {"PI": 3.141592653589793, "TAU": 6.283185307179586, "E": 2.718281828459045}
        if n.name in std:
            return ("flit", std[n.name]) if want not in FLOATS else (want, self.lit(want, std[n.name], n))
        for d in self.types.values():
            if d.k == "enum":
                for i, v in enumerate(d.variants):
                    if v.name == n.name:
                        return ("enum", d.name), str(i)
        if n.name in self.fns and want is not None and want[0] == "fn":
            f = self.fns[n.name]
            sub = {}
            for p, t in zip(f.params, want[1]):
                self.match(p.ty, t, sub, {g.name for g in f.gens})
            it = self.instance(f, sub, None, self.cur.mode, self.cur.lanes)
            ps = ["a%d_" % i for i in range(len(want[1]))]
            return want, "^%s(%s) { return %s(%s); }" % (self.ct(want[2]), ", ".join("%s %s" % (self.param_ct(t), p) for t, p in zip(want[1], ps)), it.name, ", ".join(ps))
        self.no("unknown name %s" % n.name, n)

    def const(self, d, want, n):
        t = self.ty(d.ty, {}) if d.ty is not None else want
        if isinstance(t, tuple):
            if d.name not in self.names:
                self.names[d.name] = d
                if d.value.k == "list":
                    self.data.append("static const %s %s = %s;" % (self.ct(t), d.name, self.flat(d.value, t)))
                else:                                   # computed before main begins
                    keep, self.env = self.env, [{}]
                    c = self.exw(d.value, t)
                    self.env = keep
                    self.data.append("static %s %s;" % (self.ct(t), d.name))
                    self.after.append("__attribute__((constructor(%d))) static void init_%s(void) { %s = %s; }" % (101 + len(self.after), d.name, d.name, c))
            return t, d.name
        if t is None or d.ty is None and not is_num(t):
            return self.ex(d.value, None)
        return t, self.exw(d.value, t)

    def flat(self, e, t):
        if t[0] == "arr" and e.k == "list":
            return "{{ %s }}" % ", ".join(self.flat(x, t[1]) for x in e.items)
        return self.exw(e, t)

    def e_un(self, n, want):
        if n.op == "-":
            t, c = self.ex(n.e, want)
            if t in ("ilit", "flit"):
                return (t, -c) if not (t == "flit" and c == 0) else (t, -0.0)
            if t in FLOATS and n.e.k in ("int", "float"):
                return t, self.lit(t, -n.e.v if n.e.v else -0.0, n)
            if t in INTS and n.e.k == "int":
                return t, self.lit(t, -n.e.v, n)
            if self.cur.mode == "v":
                return t, "vnegq_%s(%s)" % (SHORT[t], c)
            if t in FLOATS or t in INTS:
                return t, "(-%s)" % c
            return self.trait_un("Neg", "neg", t, c, n)
        if n.op == "!":
            c = self.cond(n.e)
            if self.cur.mode == "v":
                return "bool", "vmvnq_u32(%s)" % c if self.cur.lanes == 4 else "veorq_u64(%s, vdupq_n_u64(-1))" % c
            return "bool", "(!%s)" % c
        t, c = self.ex(n.e, want)
        if self.cur.mode == "v":
            return t, "vmvnq_%s(%s)" % (SHORT[t], c) if self.cur.lanes == 4 else "veorq_%s(%s, vdupq_n_%s(-1))" % (SHORT[t], c, SHORT[t])
        return t, "(%s)(~%s)" % (self.ct(t), c)

    def operands(self, n, want):
        """Both sides in one type."""
        w = want if want is not None and is_num(want) else None
        ta, a = self.ex(n.a, None)
        tb, b = self.ex(n.b, ta if ta not in ("ilit", "flit") and is_num(ta) else None)
        lits = ("ilit", "flit")
        if ta in lits and tb in lits:
            return ("flit" if "flit" in (ta, tb) else "ilit"), a, b
        if ta in lits and is_num(tb):
            t = tb if tb in FLOATS or ta == "ilit" else None
            if t is None:
                self.no("a float constant with %s" % tb, n)
            if n.op in ("+", "-", "*", "/", "%") and t in INTS and t != "u64":
                return "int", self.lit("int", a, n), self.conv(t, "int", b, n)
            return t, self.lit(t, a, n), b
        if tb in lits and is_num(ta):
            if tb == "flit" and ta in INTS:
                self.no("a float constant with %s" % ta, n)
            if n.op in ("+", "-", "*", "/", "%") and ta in INTS and ta != "u64":
                return "int", self.conv(ta, "int", a, n), self.lit("int", b, n)
            return ta, a, self.lit(ta, b, n)
        if is_num(ta) and is_num(tb):
            if ta in FLOATS or tb in FLOATS:
                t = "f64" if "f64" in (ta, tb) else "f32"
                return t, self.conv(ta, t, a, n), self.conv(tb, t, b, n)
            if n.op in ("+", "-", "*", "/", "%", "<", ">", "<=", ">=", "==", "!=") and ta != tb:
                if "u64" in (ta, tb):
                    if signed(ta) or signed(tb):
                        self.no("u64 with a signed integer", n)
                    return "u64", self.conv(ta, "u64", a, n), self.conv(tb, "u64", b, n)
                return "int", self.conv(ta, "int", a, n), self.conv(tb, "int", b, n)
            if n.op in ("+", "-", "*", "/", "%") and ta != "u64" and ta != "int":
                return "int", self.conv(ta, "int", a, n), self.conv(tb, "int", b, n)
            if ta != tb:
                if signed(ta) == signed(tb) or not signed(tb):
                    t = ta if INTS[ta] >= INTS[tb] else tb
                    return t, self.conv(ta, t, a, n), self.conv(tb, t, b, n)
                self.no("%s of %s and %s" % (n.op, ta, tb), n)
            return ta, a, b
        if ta == "bool" and tb == "bool":
            return "bool", a, b
        return None, (ta, a), (tb, b)

    def e_bin(self, n, want):
        o = n.op
        v = self.cur.mode == "v"
        if o in ("&&", "||"):
            a, b = self.cond(n.a), self.cond(n.b)
            if v:
                return "bool", "%s_%s(%s, %s)" % ("vandq" if o == "&&" else "vorrq", "u32" if self.cur.lanes == 4 else "u64", a, b)
            return "bool", "(%s %s %s)" % (a, o, b)
        if o == "??":
            t, c = self.ex(n.a, None)
            if t[0] != "opt":
                self.no("?? needs an option", n)
            tb, b = self.ex(n.b, t[1])
            if tb == "never":
                return t[1], "({ %s o_ = %s; if (!o_.some) %s; o_.v; })" % (self.ct(t), c, b)
            return t[1], "({ %s o_ = %s; o_.some ? o_.v : %s; })" % (self.ct(t), c, self.conv(tb, t[1], b, n))
        if o in ("<<", ">>"):
            t, a = self.ex(n.a, want if want in INTS else None)
            if t == "ilit":
                t, a = "int", self.lit("int", a, n)
            if v:
                if n.b.k != "int":
                    self.no("the vector mode shifts by a constant only", n)
                return t, "%s_n_%s(%s, %d)" % ("vshlq" if o == "<<" else "vshrq", SHORT[t], a, n.b.v)
            b = self.exw(n.b, "int")
            if self.checks and n.b.k != "int":
                b = "SHIFT(%s, %d, %d)" % (b, INTS[t], n.line)
            if o == "<<" and signed(t):
                return t, "(%s)((u%s)%s << %s)" % (self.ct(t), CNAME[t] if not self.metal else self.ct(t), a, b)
            return t, "(%s)(%s %s %s)" % (self.ct(t), a, o, b)
        r = self.fused(n, want)
        if r is not None:
            return r
        t, a, b = self.operands(n, want)
        if o in ("==", "!=", "<", "<=", ">", ">="):
            if t is None:
                return self.compare(n, a, b)
            if t in ("ilit", "flit"):
                return "bool", "true" if eval("%r %s %r" % (a, o, b)) else "false"
            if v:
                sh = SHORT.get(t, "u32" if self.cur.lanes == 4 else "u64")
                f = {"==": "vceqq", "<": "vcltq", "<=": "vcleq", ">": "vcgtq", ">=": "vcgeq", "!=": "vceqq"}[o]
                c = "%s_%s(%s, %s)" % (f, sh, a, b)
                if o == "!=":
                    c = "vmvnq_u32(%s)" % c if self.cur.lanes == 4 else "veorq_u64(%s, vdupq_n_u64(-1))" % c
                return "bool", c
            return "bool", "(%s %s %s)" % (a, o, b)
        if t is None:
            return self.trait_op(o, a[0], a[1], n.b, n)
        if t in ("ilit", "flit"):
            if o == "/" and t == "ilit":
                return t, int(a / b)
            r = {"+": lambda: a + b, "-": lambda: a - b, "*": lambda: a * b, "/": lambda: a / b, "%": lambda: a % b,
                 "&": lambda: a & b, "|": lambda: a | b, "^": lambda: a ^ b}[o]()
            if want in FLOATS or (want in INTS and t == "ilit"):
                return want, self.lit(want, r, n)
            return t, r
        return t, self.arith(o, t, a, b, n)

    @staticmethod
    def product(n):
        """(node of a product or None, stands in parentheses)"""
        q = n
        while q.k == "paren":
            q = q.e
        return (q if q.k == "bin" and q.op == "*" else None), q is not n

    def fused(self, n, want):
        """`+` and `-` of floats with exactly one side written as a product round once (spec 2.1 rule 5)."""
        if n.op not in ("+", "-"):
            return None
        (pa, ka), (pb, kb) = self.product(n.a), self.product(n.b)
        if (pa is None) == (pb is None):
            return None
        t = self.silent(lambda: self.operands(n, want))[0]
        if t not in FLOATS:
            return None
        if pa is not None and ka or pb is not None and kb:
            self.no("a product in parentheses beside + or -: remove them or give it a name", n)
        p = pa if pa is not None else pb
        x, y = self.exw(p.a, t), self.exw(p.b, t)
        return t, self.fma(n.op, t, x, y, self.exw(n.b if pa is not None else n.a, t), pa is not None)

    def fma(self, o, t, x, y, c, left):
        """x * y + c, x * y - c (left) or c - x * y"""
        if self.cur.mode == "v":
            s = SHORT[t]
            if o == "+":
                return "vfmaq_%s(%s, %s, %s)" % (s, c, x, y)
            if left:
                return "vfmaq_%s(vnegq_%s(%s), %s, %s)" % (s, s, c, x, y)
            return "vfmsq_%s(%s, %s, %s)" % (s, c, x, y)
        f = "fmaf" if t == "f32" and not self.metal else "fma"
        if o == "+":
            return "%s(%s, %s, %s)" % (f, x, y, c)
        if left:
            return "%s(%s, %s, -(%s))" % (f, x, y, c)
        return "%s(-(%s), %s, %s)" % (f, x, y, c)

    def arith(self, o, t, a, b, n, store=False):
        v = self.cur.mode == "v"
        if v:
            f = {"+": "vaddq", "-": "vsubq", "*": "vmulq", "/": "vdivq", "+%": "vaddq", "-%": "vsubq", "*%": "vmulq", "&": "vandq", "|": "vorrq", "^": "veorq"}.get(o)
            if f is None or t in INTS and o in "+-*/" or t in ("int", "u64") and o == "*%":
                self.no("%s on %s in the vector mode" % (o, t), n)
            return "%s_%s(%s, %s)" % (f, SHORT.get(t, "u32" if self.cur.lanes == 4 else "u64"), a, b)
        if t in FLOATS:
            if o == "%":
                self.no("% of floats", n)
            return "(%s %s %s)" % (a, o, b)
        if t == "bool":
            return "((bool)(%s %s %s))" % (a, o, b)
        if o in WRAP:
            u = ("u" + CNAME[t] if signed(t) else CNAME[t]) if not self.metal else ("uint" if INTS[t] == 32 else "ulong")
            return "(%s)((%s)%s %s (%s)%s)" % (self.ct(t), u, a, WRAP[o], u, b)
        if o in ("+", "-", "*"):
            if store and t not in ("int", "u64"):
                return self.conv("int", t, "(int64_t)%s %s (int64_t)%s" % (a, o, b), n)
            if self.checks:
                return "%s_%s(%s, %s, %d)" % ({"+": "ADD", "-": "SUB", "*": "MUL"}[o], "U" if t == "u64" else "I", a, b, n.line)
            return "(%s %s %s)" % (a, o, b)
        if o in ("/", "%"):
            if self.checks and n.k == "bin" and n.b.k != "int":
                return "%s_%s(%s, %s, %d)" % ("DIV" if o == "/" else "REM", "U" if t == "u64" else "I", a, b, n.line)
            return "(%s %s %s)" % (a, o, b)
        if o in ("<<", ">>"):
            return "(%s)(%s %s %s)" % (self.ct(t), a, o, b)
        return "(%s)(%s %s %s)" % (self.ct(t), a, o, b)

    def compare(self, n, a, b):
        (ta, x), (tb, y) = a, b
        if ta[0] == "enum" and ta == tb and n.op in ("==", "!="):
            return "bool", "(%s %s %s)" % (x, n.op, y)
        if ta[0] == "opt" and n.b.k == "none":
            return "bool", "(%s(%s).some)" % ("!" if n.op == "==" else "", x)
        if ta[0] == "tup" and ta == tb:
            va, vb = self.fresh("a"), self.fresh("b")
            if n.op in ("==", "!="):
                e = " && ".join("%s.f%d == %s.f%d" % (va, i, vb, i) for i in range(len(ta[1])))
                return "bool", "({ %s %s = %s, %s = %s; %s(%s); })" % (self.ct(ta), va, x, vb, y, "" if n.op == "==" else "!", e)
        im = self.method_find(ta, "lt")
        if im and n.op in ("<", ">"):
            if n.op == ">":
                x, y = y, x
            f, sub, st = im
            return "bool", "%s(%s, %s)" % (self.instance(f, sub, st, "s").name, x, y)
        self.no("comparison of %s and %s" % (say(ta), say(tb)), n)

    def trait_op(self, o, ta, a, bn, n):
        name = {"+": "add", "-": "sub", "*": "mul", "/": "div", "%": "rem"}.get(o)
        im = name and self.method_find(ta, name)
        if not im:
            self.no("%s on %s" % (o, say(ta)), n)
        f, sub, st = im
        it = self.instance(f, sub, st, self.cur.mode, self.cur.lanes)
        return it.ret, "%s(%s, %s)" % (it.name, a, self.exw(bn, it.ptypes[1]))

    def trait_un(self, trait, name, t, c, n):
        im = self.method_find(t, name)
        if not im:
            self.no("%s on %s" % (name, say(t)), n)
        f, sub, st = im
        it = self.instance(f, sub, st, self.cur.mode, self.cur.lanes)
        return it.ret, "%s(%s)" % (it.name, c)

    def e_chain(self, n, want):
        t = None
        vals = []
        for x in n.items:
            tx, c = self.ex(x, t)
            if tx in ("ilit", "flit"):
                vals.append((tx, c))
                continue
            t = tx
            vals.append((tx, c))
        cs = [self.conv(tx, t, c, n) for tx, c in vals]
        return "bool", "(%s)" % " && ".join("%s %s %s" % (cs[i], o, cs[i + 1]) for i, o in enumerate(n.ops))

    def both(self, ta, a, tb, b, n):
        """One type for the two values of a condition."""
        if ta == "never" or ta == tb:
            return tb, a, b
        if tb == "never":
            return ta, a, b
        if ta in ("ilit", "flit") and tb in ("ilit", "flit"):
            t = "f64" if "flit" in (ta, tb) else "int"
            return t, self.lit(t, a, n), self.lit(t, b, n)
        if ta in ("ilit", "flit"):
            return tb, self.conv(ta, tb, a, n), b
        if tb in ("ilit", "flit"):
            return ta, a, self.conv(tb, ta, b, n)
        if is_num(ta) and is_num(tb):
            t = "f64" if "f64" in (ta, tb) else ta if INTS.get(ta, 99) >= INTS.get(tb, 0) else tb
            return t, self.conv(ta, t, a, n), self.conv(tb, t, b, n)
        self.no("branches of %s and %s" % (say(ta), say(tb)), n)

    def branch(self, b, want, drop):
        """(type, statements, value or None)"""
        self.env.append({})
        if b.k == "if":
            t, c = self.e_if(b, want, drop)
            self.env.pop()
            if t == "unit" or drop:
                return t, [c + ";"], None
            return t, [], c
        name = object()
        out, t = self.stmts(b.stmts, None if drop else want, None if drop else name)
        self.env.pop()
        if out and isinstance(out[-1], tuple):
            r = out.pop()
            if want is not None and is_num(want):
                t = want
            return t, out, r[1]
        return t, out, None

    def pure(self, n):
        """Only constants without a type?"""
        if n is None:
            return False
        if n.k == "block":
            return len(n.stmts) == 1 and self.pure(n.stmts[0])
        if n.k == "if":
            return self.pure(n.a) and self.pure(n.b)
        if n.k in ("do", "paren"):
            return self.pure(n.e)
        if n.k == "un":
            return self.pure(n.e)
        return n.k in ("float", "int", "num")

    def e_if(self, n, want, drop=False):
        c = self.cond(n.cond)
        if want == "unit":
            drop = True
        if want is None and not drop and n.b is not None and self.pure(n.a) != self.pure(n.b):
            # constants take the type of the other side
            t = self.branch(n.b if self.pure(n.a) else n.a, None, False)[0]
            if is_num(t):
                want = t
        if self.cur.mode == "v" and n.b is not None and n.cond.k == "call" and n.cond.f.k == "name" and n.cond.f.name == "rare":
            return self.e_rare(n, c, want)
        ta, sa, a = self.branch(n.a, want, drop)
        if n.b is None:
            if self.cur.mode == "v":
                self.no("if without else in the vector mode", n)
            return "unit", "if (%s) { %s }" % (c, " ".join(sa))
        tb, sb, b = self.branch(n.b, want, drop)
        if drop or a is None and b is None:
            if self.cur.mode == "v":
                self.no("if without a value in the vector mode", n)
            t = "never" if ta == "never" and tb == "never" else "unit"
            return t, "if (%s) { %s } else { %s }" % (c, " ".join(sa), " ".join(sb))
        t, a, b = self.both(ta, a, tb, b, n)
        if self.cur.mode == "v":
            if sa or sb:
                # both sides are evaluated
                r = self.fresh("r")
                return t, "({ %s %s_a, %s_b; { %s %s_a = %s; } { %s %s_b = %s; } %s; })" % (
                    self.ct(t), r, r, " ".join(sa), r, a, " ".join(sb), r, b, self.select(t, c, r + "_a", r + "_b"))
            return t, self.select(t, c, a, b)
        if not sa and not sb and a is not None and b is not None:
            return t, "(%s ? %s : %s)" % (c, a, b)
        r = self.fresh("r")
        fa = "%s = %s;" % (r, a) if ta != "never" else (a + ";" if a else "")
        fb = "%s = %s;" % (r, b) if tb != "never" else (b + ";" if b else "")
        return t, "({ %s %s; if (%s) { %s %s } else { %s %s } %s; })" % (self.ct(t), r, c, " ".join(sa), fa, " ".join(sb), fb, r)

    def loops(self, n, seen):
        """Is there a loop, a return, a table or a wide product below this node, also in the functions that it calls?"""
        if isinstance(n, (list, tuple)):
            return any(self.loops(x, seen) for x in n)
        if not isinstance(n, N):
            return False
        if n.k in ("while", "loop", "for", "return", "index"):
            return True
        if n.k == "call":
            f = None
            if n.f.k == "name" and n.f.name in self.fns:
                f = self.fns[n.f.name]
            elif n.f.k == "field":
                if n.f.name == "widening_mul":
                    return True
                st = self.static(n.f.e)
                im = self.method_find(st[1], n.f.name) if st is not None and st[0] == "type" else None
                f = im[0] if im is not None else None
            if f is not None and id(f) not in seen:
                seen.add(id(f))
                if self.loops(f.body, seen):
                    return True
        return any(self.loops(v, seen) for k, v in n.__dict__.items() if k not in ("k", "line"))

    def e_raw(self, n, want):
        return n.type, n.text

    def e_rare(self, n, c, want):
        """The proposal for `if rare(c)`: the first side is computed only when a lane needs it, and lane by lane when the
        vector mode cannot do it."""
        tb, sb, b = self.branch(n.b, want, False)
        lanes, m, r = self.cur.lanes, self.fresh("m"), self.fresh("r")
        bt, any_ = self.ct("bool"), "vmaxvq_u32(%s)" % m if lanes == 4 else "vmaxvq_u32(vreinterpretq_u32_u64(%s))" % m
        if not self.loops(n.a, set()):
            ta, sa, a = self.branch(n.a, tb, False)
            t, a, b = self.both(ta, a, tb, b, n)
            return t, "({ %s %s = %s; %s %s; { %s %s = %s; } if (%s) { %s %s = %s; } %s; })" % (
                bt, m, c, self.ct(t), r, " ".join(sb), r, b, any_, " ".join(sa), r, self.select(t, m, a, r), r)
        e = n.a.stmts[0].e if len(n.a.stmts) == 1 and n.a.stmts[0].k == "do" else None
        if e is None or e.k != "call":
            self.no("a rare side that is done lane by lane has to be one call", n)
        arrays, args = "", []
        for i, x in enumerate(e.args):
            x = x.e if x.k == "arg" else x
            t, cx = self.ex(x, None)
            if t not in FLOATS and t not in INTS:
                self.no("argument %s of a rare side" % say(t), n)
            arrays += "%s a%d_[%d]; vst1q_%s(a%d_, %s); " % (CNAME[t], i, lanes, SHORT[t], i, cx)
            args.append(N("arg", N("x", x), name=None, e=N("raw", N("x", x), type=t, text="a%d_[i_]" % i)))
        rt = self.ct(tb)
        save = self.cur
        self.cur = Inst(save.fn, save.sub, save.selft, "s", save.name)
        self.cur.lanes, self.cur.ret = 0, save.ret
        ts, cs = self.ex(N("call", N("x", e), f=e.f, args=args), tb)
        if isinstance(tb, tuple):
            put = "%s s_ = %s; %s" % (self.ct(tb), cs, " ".join("%s.f%d[i_] = s_.f%d;" % (r, i, i) for i in range(len(tb[1]))))
        else:
            put = "%s[i_] = %s;" % (r, self.conv(ts, tb, cs, n))
        self.cur = save
        return tb, "({ %s %s = %s; %s %s; { %s %s = %s; } if (%s) { %sfor (int i_ = 0; i_ < %d; i_++) if (%s[i_]) { %s } } %s; })" % (
            bt, m, c, rt, r, " ".join(sb), r, b, any_, arrays, lanes, m, put, r)

    def select(self, t, c, a, b):
        if isinstance(t, tuple):
            if t[0] != "tup":
                self.no("select of %s" % say(t))
            va, vb, vc = self.fresh("a"), self.fresh("b"), self.fresh("c")
            return "({ %s %s = %s, %s = %s; %s %s = %s; (%s){ %s }; })" % (
                self.ct(t), va, a, vb, b, self.ct("bool"), vc, c, self.ct(t),
                ", ".join(self.select(x, vc, "%s.f%d" % (va, i), "%s.f%d" % (vb, i)) for i, x in enumerate(t[1])))
        return "vbslq_%s(%s, %s, %s)" % (SHORT.get(t, "u32" if self.cur.lanes == 4 else "u64"), c, a, b)

    def e_block(self, n, want, drop=False):
        t, s, v = self.branch(n, want, drop)
        if v is None:
            return t, "{ %s }" % " ".join(s)
        if not s:
            return t, v
        return t, "({ %s %s; })" % (" ".join(s), v)

    def e_match(self, n, want, drop=False):
        t, c = self.ex(n.e, None)
        v = self.fresh("m")
        arms, rt = [], None
        res = self.fresh("r")
        for a in n.arms:
            self.env.append({})
            pre = []
            test = self.pat(a.pat, t, v, pre)
            if a.guard is not None:
                self.no("guard", a)
            body = a.body if a.body.k == "block" else N("block", N("x", a.body), stmts=[N("do", N("x", a.body), e=a.body) if a.body.k not in ("assign", "return", "break", "continue") else a.body])
            bt, bs, bv = self.branch(body, want, drop)
            self.env.pop()
            arms.append((test, pre + bs, bt, bv))
            if bt not in ("never", "unit") and bv is not None:
                rt = bt if rt is None or rt in ("ilit", "flit") else rt
        if want is not None and not drop and rt is not None and want != "unit":
            rt = want
        out = "%s %s = %s; " % (self.ct(t), v, c)
        if rt is not None and not drop:
            out += "%s %s; " % (self.ct(rt), res)
        for i, (test, bs, bt, bv) in enumerate(arms):
            s = " ".join(bs)
            if bv is not None and rt is not None and not drop and bt != "never":
                s += " %s = %s;" % (res, self.conv(bt, rt, bv, n))
            elif bv is not None:
                s += " %s;" % bv
            out += "%s%s { %s } " % ("else " if i else "", "if (%s)" % test if test != "true" else "if (1)" if i == 0 else "", s)
        if rt is not None and not drop:
            return rt, "({ %s%s; })" % (out, res)
        return "unit", "{ %s}" % out

    def pat(self, p, t, v, pre):
        if p.k == "pwild":
            return "true"
        if p.k == "pname":
            if p.name == "None":
                return "!%s.some" % v
            self.bind(p, t, v, pre)
            return "true"
        if p.k == "plit":
            if p.e.k == "none":
                return "!%s.some" % v
            return "%s == %s" % (v, self.exw(p.e, t))
        if p.k == "pctor" and t[0] == "opt" and p.path == ["Some"]:
            q = p.items[0][1]
            inner = self.pat(q, t[1], v + ".v", pre)
            return "%s.some" % v if inner == "true" else "%s.some && %s" % (v, inner)
        if p.k == "pctor" and t[0] == "res" and p.path == ["Ok"]:
            inner = self.pat(p.items[0][1], t[1], v + ".v", pre)
            return "%s.ok" % v if inner == "true" else "%s.ok && %s" % (v, inner)
        if p.k == "pctor" and t[0] == "res" and p.path == ["Err"] and p.items[0][1].k == "pwild":
            return "!%s.ok" % v
        if p.k == "ptup" and t[0] == "tup":
            ts = [self.pat(q, t[1][i], "%s.f%d" % (v, i), pre) for i, q in enumerate(p.items)]
            ts = [x for x in ts if x != "true"]
            return " && ".join(ts) or "true"
        self.no("pattern %s of %s" % (p.k, say(t)), p)

    def e_tuple(self, n, want):
        w = want[1] if want is not None and want[0] == "tup" else [None] * len(n.items)
        ts, cs = [], []
        for x, y in zip(n.items, w):
            t, c = self.ex(x, y)
            if t in ("ilit", "flit"):
                y = y or ("int" if t == "ilit" else "f64")
            if y is not None:
                c = self.conv(t, y, c, n)
                t = y
            ts.append(t)
            cs.append(c)
        t = ("tup", tuple(ts))
        return t, "(%s){ %s }" % (self.ct(t), ", ".join(cs))

    def e_list(self, n, want):
        el = want[1] if want is not None and want[0] in ("list", "arr", "run") else None
        items = []
        for x in n.items:
            t, c = self.ex(x, el)
            if t in ("ilit", "flit") and el is None:
                el = "int" if t == "ilit" else "f64"
            el = el or t
            items.append(self.conv(t, el, c, n))
        if el is None:
            self.no("the element type of an empty list", n)
        k = len(items)
        if want is not None and want[0] == "list":
            t = ("list", el)
            return t, "({ %s l_ = { ALLOC(%s, %d), %d, %d }; %s l_; })" % (self.ct(t), self.ct(el), max(k, 1), k, k, " ".join("l_.p[%d] = %s;" % (i, c) for i, c in enumerate(items)))
        t = ("arr", el, k)
        return t, "(%s){{ %s }}" % (self.ct(t), ", ".join(items))

    def e_repeat(self, n, want):
        el = want[1] if want is not None and want[0] in ("list", "arr", "run") else None
        t, c = self.ex(n.e, el)
        if t in ("ilit", "flit"):
            el = el or ("int" if t == "ilit" else "f64")
        el = el or t
        c = self.conv(t, el, c, n)
        if want is not None and want[0] == "arr":
            return want, "({ %s a_; for (int64_t k_ = 0; k_ < %d; k_++) a_.a[k_] = %s; a_; })" % (self.ct(want), want[2], c)
        t = ("list", el)
        return t, "({ int64_t n_ = %s; %s v_ = %s; %s l_ = { ALLOC(%s, n_), n_, n_ }; for (int64_t k_ = 0; k_ < n_; k_++) l_.p[k_] = v_; l_; })" % (
            self.exw(n.n, "int"), self.ct(el), c, self.ct(t), self.ct(el))

    def e_field(self, n, want):
        s = self.static(n.e)
        if s is not None:
            kind, x = s
            if kind == "type" and x[0] == "enum":
                names = [v.name for v in self.types[x[1]].variants]
                return ("enum", x[1]), str(names.index(n.name))
            if kind == "type":
                return self.type_const(x, n.name, want, n)
            if n.name in self.consts:
                return self.const(self.consts[n.name], want, n)
        t, c = self.ex(n.e, None)
        return self.member(n, t, c)

    def type_const(self, t, name, want, n):
        if is_num(t):
            big = {"f32": (3.4028234663852886e38, 1.1754943508222875e-38, 1.1920928955078125e-07),
                   "f64": (1.7976931348623157e308, 2.2250738585072014e-308, 2.220446049250313e-16)}
            if t in FLOATS:
                if name == "INFINITY":
                    c = "INFINITY"
                    return t, "vdupq_n_%s(%s)" % (SHORT[t], c) if self.cur.mode == "v" else c
                if name == "NAN":
                    c = "NAN"
                    return t, "vdupq_n_%s(%s)" % (SHORT[t], c) if self.cur.mode == "v" else c
                if name in ("MAX", "MIN_POSITIVE", "EPSILON"):
                    return t, self.lit(t, big[t][("MAX", "MIN_POSITIVE", "EPSILON").index(name)], n)
                if name == "MIN":
                    return t, self.lit(t, -big[t][0], n)
            else:
                b = INTS[t]
                if name == "MAX":
                    return t, self.lit(t, (1 << (b - 1)) - 1 if signed(t) else (1 << b) - 1, n)
                if name == "MIN":
                    return t, self.lit(t, -(1 << (b - 1)) if signed(t) else 0, n)
        for im, sub in self.impls_of(t):
            if name in im.consts:
                d = im.consts[name]
                ct = self.ty(d.ty, dict(sub, Self=t)) if d.ty is not None else t
                return ct, self.exw(d.value, ct)
        self.no("%s has no constant %s" % (say(t), name), n)

    def static(self, e):
        """("type", t) or ("mod", name) when the expression names one of them."""
        if e.k == "name" and self.find(e.name) is None:
            nm = e.name
            if nm in self.cur.sub and self.cur.sub[nm][0] != "num":
                return "type", self.cur.sub[nm]
            if nm in CNAME and nm not in ("range", "unit"):
                return "type", nm
            if nm == "i64":
                return "type", "int"
            if nm in self.types and not self.types[nm].gens:
                return "type", ("enum" if self.types[nm].k == "enum" else "nom", nm, ())
            if nm in self.types or nm in ("List", "Tensor"):
                return "gen", nm
            if nm in self.mods or nm in ("math", "rand", "stats", "linalg", "fft", "sort"):
                return "mod", nm
        if e.k == "inst" and e.e.k == "name":
            nm = e.e.name
            if nm in self.types or nm in ("List", "Tensor"):
                return "type", self.ty(N("tname", N("x", e), path=[nm], args=e.types), self.cur.sub)
        return None

    def e_range(self, n, want):
        if n.a is None or n.b is None:
            self.no("a range without an end as a value", n)
        return "range", "(Range){ %s, %s%s }" % (self.exw(n.a, "int"), self.exw(n.b, "int"), " + 1" if n.incl else "")

    def e_index(self, n, want):
        t, c = self.place(n.e) if self.is_place(n.e) else self.ex(n.e, None)
        return self.index(n, t, c)

    def e_tupat(self, n, want):
        t, c = self.ex(n.e, None)
        return self.member(n, t, c)

    def e_mut(self, n, want):
        return self.place(n.place)

    def e_try(self, n, want):
        t, c = self.ex(n.e, None)
        if t[0] == "res":
            return t[1], "({ %s o_ = %s; if (!o_.ok) return (%s){ .text = o_.text }; o_.v; })" % (self.ct(t), c, self.ct(self.cur.ret))
        if t[0] != "opt":
            self.no("? needs an option", n)
        return t[1], "({ %s o_ = %s; if (!o_.some) return (%s){ 0 }; o_.v; })" % (self.ct(t), c, self.ct(self.cur.ret))

    def e_is(self, n, want):
        t, c = self.ex(n.e, None)
        v = self.fresh("m")
        pre = []
        return "bool", "({ %s %s = %s; %s; })" % (self.ct(t), v, c, self.pat(n.pat, t, v, pre))

    def e_return(self, n, want):
        out = []
        self.stmt(n, out)
        return "never", out[0].rstrip(";")

    def e_break(self, n, want):
        return "never", "break"

    def e_continue(self, n, want):
        return "never", "continue"

    def e_closure(self, n, want):
        if want is None or want[0] != "fn":
            self.no("a closure whose type is not known", n)
        self.env.append({})
        ps = []
        for (p, ty), t in zip(n.params, want[1]):
            c = self.fresh(p.name if p.k == "pname" else "p")
            if t[0] == "mut":
                self.env[-1][p.name] = Var(t[1], "(*%s)" % c, True)
            elif p.k == "pname":
                self.env[-1][p.name] = Var(t, c)
            else:
                pre = []
                for i, q in enumerate(p.items):
                    self.env[-1][q.name] = Var(t[1][i], "%s.f%d" % (c, i))
            ps.append("%s %s" % (self.param_ct(t), c))
        save = self.cur
        inner = Inst(save.fn, save.sub, save.selft, save.mode, save.name)
        inner.lanes, inner.ret = save.lanes, want[2]
        self.cur = inner
        body = n.body if n.body.k == "block" else N("block", N("x", n.body), stmts=[N("do", N("x", n.body), e=n.body) if n.body.k != "assign" else n.body])
        t, out = self.block(body, want[2])
        self.cur = save
        self.env.pop()
        rt = want[2]
        if rt is None:
            rt = {"ilit": "int", "flit": "f64"}.get(t, t)
        return ("fn", want[1], rt), "^%s(%s) { %s }" % (self.ct(rt), ", ".join(ps) or "void", " ".join(out))

    # ---- calls ---------------------------------------------------------------------------------
    def impls_of(self, t):
        for im in self.impls:
            sub = {}
            if self.match(im.ty, t, sub, {g.name for g in im.gens}):
                yield im, sub

    def method_find(self, t, name):
        for want_trait in (False, True):
            for im, sub in self.impls_of(t):
                if (im.trait is not None) != want_trait:
                    continue
                for f in im.fns:
                    if f.name == name:
                        return f, sub, t
                if im.trait is not None:
                    tr = self.traits.get(im.trait.path[-1])
                    for f in tr.fns if tr else ():
                        if f.name == name and f.body is not None:
                            return f, dict(sub), t
        return None

    def e_call(self, n, want):
        f = n.f
        if f.k == "paren":
            f = f.e
        targs = None
        if f.k == "inst":
            s = self.static(f)
            if s is not None and s[0] == "type":
                return self.construct(s[1], n, want)
            targs, f = [self.ty(x, self.cur.sub) for x in f.types], f.e
        if f.k == "name":
            nm = f.name
            v = self.find(nm)
            if v is not None:
                if v.t[0] != "fn":
                    self.no("%s is no function" % nm, n)
                args = [self.arg(a, t) for a, t in zip(n.args, v.t[1])]
                return v.t[2], "%s(%s)" % (v.c, ", ".join(args))
            s = self.static(f)
            if s is not None and s[0] == "type":
                return self.construct(s[1], n, want)
            if s is not None and s[0] == "gen":
                return self.construct_infer(s[1], n, want)
            if nm in self.fns:
                return self.call(self.fns[nm], n, want, targs)
            return self.builtin(nm, n, want, targs)
        if f.k == "field":
            s = self.static(f.e)
            if s is not None:
                if s[0] == "mod":
                    if f.name in self.fns:
                        named = dict.__getitem__(self.fns, f.name).get(getattr(f.e, "name", None))
                        return self.call(named or self.fns[f.name], n, want, targs)
                    if f.name in self.types:
                        return self.construct(("nom", f.name, ()), n, want)
                    self.no("no function %s.%s" % (s[1], f.name), n)
                if s[0] == "type":
                    return self.static_call(s[1], f.name, n, want, targs)
                if s == ("gen", "List") and f.name == "from":
                    return self.list_from(n.args[0].e, n)
                if s[0] == "gen" and want is not None:
                    return self.static_call(want, f.name, n, want, targs)
            e = f.e
            while e.k == "paren":
                e = e.e
            if f.name == "collect" and e.k == "call" and e.f.k == "field" and e.f.name == "map":
                o = e.f.e
                while o.k == "paren":
                    o = o.e
                if o.k == "range":
                    return self.list_from(e, n)
            return self.method(f, n, want, targs)
        if f.k == "index" or f.k == "tupat":
            t, c = self.place(f)
            return t[2], "%s(%s)" % (c, ", ".join(self.arg(a, x) for a, x in zip(n.args, t[1])))
        self.no("call of %s" % f.k, n)

    def list_from(self, e, n):
        """List.from(0..n), List.from((0..n).map(f))"""
        f = None
        if e.k == "call" and e.f.k == "field" and e.f.name == "map":
            e, f = e.f.e, e.args[0].e
        t, c = self.ex(e, None)
        if t != "range":
            self.no("List.from of %s" % say(t), n)
        el, make = "int", "r_.a + k_"
        if f is not None:
            ft, fc = self.ex(f, ("fn", ("int",), None))
            el, make = ft[2], "f_(r_.a + k_)"
        t = ("list", el)
        return t, "({ Range r_ = %s; %sint64_t n_ = r_.b > r_.a ? r_.b - r_.a : 0; %s l_ = { ALLOC(%s, n_), n_, n_ }; for (int64_t k_ = 0; k_ < n_; k_++) l_.p[k_] = %s; l_; })" % (
            c, "%s f_ = %s; " % (self.ct(ft), fc) if f is not None else "", self.ct(t), self.ct(el), make)

    def arg(self, a, t):
        e = a.e if a.k == "arg" else a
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
            return self.conv(pt, t, pc, e)
        if self.by_address(t):
            tx, c = self.ex(e, t)
            lvalue = tx == t and re.fullmatch(r"\(*\*?[A-Za-z_]\w*\)*", c)
            return "&" + c if lvalue else "(%s[1]){ %s }" % (self.ct(t), self.conv(tx, t, c, e))
        return self.exw(e, t)

    def call(self, fn, n, want, targs=None, recv=None, sub0=None, selft=None):
        gens = {g.name for g in fn.gens}
        sub = dict(sub0 or {})
        if targs:
            sub.update({g.name: t for g, t in zip(fn.gens, targs)})
        args = self.order(fn, n)
        # types of the arguments that decide the generic parameters: closures last, constants after all others
        if any(g not in sub for g in gens):
            late = []
            for p, a in zip(fn.params, args):
                if a is None:
                    continue
                e = a.place if a.k == "mut" else a
                if e.k == "closure" or (e.k == "name" and self.find(e.name) is None and e.name in self.fns):
                    late.append((2, p, e))
                    continue
                t = self.typeof(e)
                if t in ("ilit", "flit"):
                    late.append((1, p, e))
                    continue
                self.match(p.ty, t, sub, gens)
            for order, p, e in sorted(late, key=lambda x: x[0]):
                if order == 1:
                    if p.ty.k == "tname" and p.ty.path[-1] in gens and p.ty.path[-1] not in sub:
                        sub[p.ty.path[-1]] = want if want in FLOATS else "f64" if self.typeof(e) == "flit" else "int"
                elif e.k == "closure":
                    ft = p.ty
                    known = {g for g in gens if g in sub}
                    if ft.k == "tfn" and ft.ret is not None and not self.closed(ft.ret, sub, gens):
                        pt = ("fn", tuple(self.ty(x, dict(self.cur.sub, **sub)) for x in ft.params), None)
                        t, _ = self.silent(lambda: self.e_closure(e, pt))
                        self.match(ft, t, sub, gens)
            if want is not None and fn.ret is not None and any(g not in sub for g in gens):
                self.match(fn.ret, want, sub, gens)
        for g in fn.gens:
            if g.name not in sub:
                if g.name[0].islower():
                    sub[g.name] = ("dim",)
                    continue
                self.no("the type %s of %s is not known" % (g.name, fn.name), n)
        it = self.instance(fn, sub, selft, self.cur.mode, self.cur.lanes)
        cs = [] if recv is None else [recv]
        pts = it.ptypes[1:] if fn.slf else it.ptypes
        for p, a, t in zip(fn.params, args, pts):
            if a is None:
                if p.default is None:
                    self.no("argument %s of %s is missing" % (p.name, fn.name), n)
                a = p.default
            cs.append(self.arg(a, t))
        return it.ret, "%s(%s)" % (it.name, ", ".join(cs))

    def closed(self, n, sub, gens):
        if n.k == "tname":
            return (n.path[-1] not in gens or n.path[-1] in sub) and all(self.closed(a, sub, gens) for a in n.args)
        return all(self.closed(x, sub, gens) for x in ([n.el] if n.k in ("trun", "tarr") else [n.ty] if n.k in ("topt", "tmut") else n.items if n.k == "ttup" else []))

    def silent(self, f):
        """Runs f only for the types."""
        marks = (len(self.typedefs), self.tmp)
        r = f()
        return r

    def typeof(self, e):
        return self.silent(lambda: self.ex(e, None))[0]

    def order(self, fn, n):
        args = [None] * len(fn.params)
        names = [p.name for p in fn.params]
        i = 0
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

    def construct_infer(self, nm, n, want):
        if want is not None and want[0] in ("nom", "list") and (want[0] == "list" or want[1] == nm):
            return self.construct(want, n, want)
        d = self.types.get(nm)
        sub = {}
        gens = {g.name for g in d.gens}
        for f, a in self.pair(d, n):
            if a is not None:
                self.match(f.ty, self.typeof(a), sub, gens)
        return self.construct(("nom", nm, tuple(sub[g.name] for g in d.gens)), n, want)

    def pair(self, d, n):
        names = [f.name for f in d.fields]
        args = [None] * len(names)
        i = 0
        for a in n.args:
            if a.spread:
                continue
            if a.name:
                args[names.index(a.name)] = a.e
            else:
                args[i] = a.e
                i += 1
        return list(zip(d.fields, args))

    def construct(self, t, n, want):
        """T(x): a conversion of numbers, or a new structure."""
        if is_num(t):
            a = n.args[0].e
            ta, c = self.ex(a, None)
            if ta in ("ilit", "flit"):
                if t in INTS and ta == "flit":
                    c = int(c)
                return t, self.lit(t, c, n)
            if ta == t:
                return t, c
            if ta in INTS and t in INTS and INTS[t] <= INTS[ta] or ta in FLOATS and t in INTS or ta in INTS and t in INTS and signed(ta) and not signed(t):
                if self.cur.mode == "v":
                    self.no("a checked conversion in the vector mode; use sat or wrap", n)
                return t, "TO_%s(%s, %d)" % (t.upper(), c, n.line)
            if ta == "bool":
                return t, "(%s)(%s)" % (self.ct(t), c)
            return t, self.convert(ta, t, c)
        if t[0] == "list":
            return t, "(%s){ 0 }" % self.ct(t)
        if t[0] == "nom":
            d = self.types[t[1]]
            old = [a.e for a in n.args if a.spread]
            cs = []
            fs = self.fields(t)
            pre = ""
            if old:
                pre = "%s s_ = %s; " % (self.ct(t), self.exw(old[0], t))
            for (f, a), (fname, ft, default) in zip(self.pair(d, n), fs):
                if a is None and old:
                    cs.append("s_.%s" % fname)
                    continue
                if a is None:
                    if default is None:
                        self.no("field %s is missing" % fname, n)
                    a = default
                cs.append(self.exw(a, ft))
            r = "(%s){ %s }" % (self.ct(t), ", ".join(cs))
            return t, "({ %s%s; })" % (pre, r) if pre else r
        self.no("construction of %s" % say(t), n)

    def convert(self, a, b, c):
        """A conversion that rounds or loses nothing."""
        if self.cur.mode == "v":
            if (INTS.get(a) or FLOATS.get(a)) != (INTS.get(b) or FLOATS.get(b)):
                self.no("%s to %s changes the number of lanes" % (a, b))
            return "vcvtq_%s_%s(%s)" % (SHORT[b], SHORT[a], c)
        return "(%s)(%s)" % (self.ct(b), c)

    def static_call(self, t, name, n, want, targs=None):
        v = self.cur.mode == "v"
        if is_num(t):
            name = {"from_bits": "bits", "wrapping": "wrap", "saturating": "sat"}.get(name, name)
            if name in ("bits", "wrap", "sat") and len(n.args) == 1:
                ta, c = self.ex(n.args[0].e, None)
                if ta in ("ilit", "flit"):
                    ta = "int" if ta == "ilit" else "f64" if t in ("u64", "int") else "f32"
                    c = self.lit(ta, c, n)
                if name == "bits":
                    if v:
                        return t, "vreinterpretq_%s_%s(%s)" % (SHORT[t], SHORT[ta], c)
                    if self.metal:
                        return t, "as_type<%s>(%s)" % (self.ct(t), c)
                    if ta in INTS and t in INTS:
                        return t, "(%s)(%s)" % (self.ct(t), c)
                    if (INTS.get(t) or FLOATS.get(t)) != (INTS.get(ta) or FLOATS.get(ta)):
                        self.no("bits of %s as %s" % (ta, t), n)
                    return t, "bits_%s_%s(%s)" % (t, ta, c)
                if name == "wrap":
                    if ta not in INTS:
                        self.no("wrap of %s" % ta, n)
                    if v:
                        return t, "vreinterpretq_%s_%s(%s)" % (SHORT[t], SHORT[ta], c)
                    return t, "(%s)(%s)" % (self.ct(t), c)
                if ta in FLOATS:
                    if v:
                        return t, "vcvtq_%s_%s(%s)" % (SHORT[t], SHORT[ta], c)
                    if self.metal:
                        return t, "%s(%s)" % (self.ct(t), c)
                    return t, "sat_%s_%s(%s)" % (t, ta, c)
                return t, "SAT_%s(%s)" % (t.upper(), c)
            if name == "widening_mul":
                a, b = (self.exw(x.e, "u64") for x in n.args)
                r = ("tup", ("u64", "u64"))
                return r, "({ unsigned __int128 w_ = (unsigned __int128)(%s) * (%s); (%s){ (uint64_t)w_, (uint64_t)(w_ >> 64) }; })" % (a, b, self.ct(r))
        if t[0] == "tensor" and name == "zeros":
            sh = self.exw(n.args[0].e, ("arr", "int", t[2][1]))
            count = " * ".join("s_.a[%d]" % i for i in range(t[2][1]))
            return t, "({ %s s_ = %s; %s t_ = { ALLOC(%s, %s), { %s } }; memset(t_.p, 0, (size_t)(%s) * sizeof *t_.p); t_; })" % (
                self.ct(("arr", "int", t[2][1])), sh, self.ct(t), self.ct(t[1]), count, ", ".join("s_.a[%d]" % i for i in range(t[2][1])), count)
        im = self.method_find(t, name)
        if im is None and t[0] == "list":
            if name == "new":
                return t, "(%s){ 0 }" % self.ct(t)
            if name == "from":
                r = ("run", t[1])
                return t, "({ %s r_ = %s; %s l_ = { ALLOC(%s, r_.n), r_.n, r_.n }; if (r_.n) memcpy(l_.p, r_.p, (size_t)r_.n * sizeof *l_.p); l_; })" % (
                    self.ct(r), self.exw(n.args[0].e, r), self.ct(t), self.ct(t[1]))
            if name == "with_capacity":
                return t, "({ int64_t n_ = %s; (%s){ ALLOC(%s, n_), 0, n_ }; })" % (self.exw(n.args[0].e, "int"), self.ct(t), self.ct(t[1]))
        if im is None:
            self.no("%s has no function %s" % (say(t), name), n)
        f, sub, st = im
        if f.slf:
            a = n.args[0].e
            rest = N("call", N("x", n), f=n.f, args=n.args[1:])
            pc = "&" + self.place(a.place)[1] if f.slf == "mut" else self.exw(a, t)
            return self.call(f, rest, want, targs, recv=pc, sub0=sub, selft=st)
        return self.call(f, n, want, targs, sub0=sub, selft=st)

    def builtin(self, nm, n, want, targs=None):
        a = [x.e for x in n.args]
        v = self.cur.mode == "v"
        if nm == "Err":
            if want is None or want[0] != "res":
                self.no("Err of which type", n)
            return want, "(%s){ .text = %s }" % (self.ct(want), self.exw(a[0], "str"))
        if nm == "Some":
            t, c = self.ex(a[0], want[1] if want is not None and want[0] == "opt" else None)
            if want is not None and want[0] == "opt":
                return want, "(%s){ 1, %s }" % (self.ct(want), self.conv(t, want[1], c, n))
            return ("opt", t), "(%s){ 1, %s }" % (self.ct(("opt", t)), c)
        if nm == "fma":
            t = None
            for x in a:
                tx = self.typeof(x)
                if tx in FLOATS:
                    t = tx
            t = t or want
            x, y, z = (self.exw(e, t) for e in a)
            if v:
                return t, "vfmaq_%s(%s, %s, %s)" % (SHORT[t], z, x, y)
            return t, "%s(%s, %s, %s)" % ("fma" if t == "f64" or self.metal else "fmaf", x, y, z)
        if nm in ("min", "max"):
            fake = N("bin", N("x", n), op="<", a=a[0], b=a[1])
            t, x, y = self.operands(fake, want)
            if t in ("ilit", "flit"):
                return t, (min if nm == "min" else max)(x, y)
            return self.minmax(nm, t, x, y, n)
        if nm == "swap":
            t, x = self.place(a[0].place)
            _, y = self.place(a[1].place)
            return "unit", "{ %s s_ = %s; %s = %s; %s = s_; }" % (self.ct(t), x, x, y, y)
        if nm in ("panic", "unreachable", "todo"):
            return "never", "CHECK(0, %d); __builtin_unreachable()" % n.line
        if nm == "print":
            return "unit", ""
        if nm == "size_of":
            return ("ilit", INTS.get(targs[0], FLOATS.get(targs[0])) // 8) if is_num(targs[0]) else ("int", "(int64_t)sizeof(%s)" % self.ct(targs[0]))
        self.no("unknown function %s" % nm, n)

    def minmax(self, nm, t, x, y, n):
        if self.cur.mode == "v":
            if t in FLOATS:
                return t, "v%snmq_%s(%s, %s)" % (nm, SHORT[t], x, y)
            if self.cur.lanes == 4:
                return t, "v%sq_%s(%s, %s)" % (nm, SHORT[t], x, y)
            self.no("%s of 64 bit integers in the vector mode" % nm, n)
        if t in FLOATS:
            if self.metal:
                return t, "%s(%s, %s)" % ("f" + nm, x, y)
            return t, "f%s%s(%s, %s)" % (nm, "f" if t == "f32" else "", x, y)
        return t, "%s_%s(%s, %s)" % (nm.upper(), t.upper(), x, y)

    def method(self, f, n, want, targs):
        name = f.name
        if name == "collect" and f.e.k == "call" and f.e.f.k == "field" and f.e.f.name == "map":
            return self.ex(f.e, want)
        mut_place = f.e.k in ("name", "field", "index", "tupat", "mut")
        w = want if name in ("abs", "sqrt", "min", "max", "floor", "ceil", "trunc", "round", "round_ties_even", "copysign", "signum") else None
        t, c = self.place(f.e) if mut_place and self.is_place(f.e) else self.ex(f.e, w)
        a = [x.e for x in n.args]
        if t in ("ilit", "flit"):
            t2 = want if want in FLOATS else "f64" if t == "flit" else "int"
            c = self.lit(t2, c, n)
            t = t2
        v = self.cur.mode == "v"
        im = self.method_find(t, name)
        if im is not None:
            fn, sub, st = im
            recv = "&" + c if fn.slf == "mut" else c
            return self.call(fn, n, want, targs, recv=recv, sub0=sub, selft=st)
        if t in FLOATS:
            one = {"abs": ("fabs", "vabsq"), "sqrt": ("sqrt", "vsqrtq"), "floor": ("floor", "vrndmq"), "ceil": ("ceil", "vrndpq"),
                   "trunc": ("trunc", "vrndq"), "round": ("round", "vrndaq"), "round_ties_even": ("roundeven", "vrndnq")}
            if name == "fract" and not v and not self.metal:
                return t, "({ %s x_ = %s; x_ - %s(x_); })" % (self.ct(t), c, "truncf" if t == "f32" else "trunc")
            if name in one:
                if v:
                    return t, "%s_%s(%s)" % (one[name][1], SHORT[t], c)
                if self.metal:
                    return t, "%s(%s)" % ({"roundeven": "rint"}.get(one[name][0], one[name][0]), c)
                if name == "round_ties_even":
                    return t, "__builtin_roundeven%s(%s)" % ("f" if t == "f32" else "", c)
                return t, "%s%s(%s)" % (one[name][0], "f" if t == "f32" else "", c)
            if name in ("min", "max"):
                return self.minmax(name, t, c, self.exw(a[0], t), n)
            if name in ("copysign", "signum"):
                y = self.exw(a[0], t) if a else c
                x = c if a else "%s(1)" % ("vdupq_n_" + SHORT[t]) if v else c if a else "(%s)1" % self.ct(t)
                if v:
                    u = "u32" if self.cur.lanes == 4 else "u64"
                    r = "vbslq_%s(vdupq_n_%s(%s), %s, %s)" % (SHORT[t], u, "0x80000000u" if u == "u32" else "1ull << 63", y, x)
                    if name == "signum":                                # NaN stays
                        r = "vbslq_%s(vceqq_%s(%s, %s), %s, %s)" % (SHORT[t], SHORT[t], c, c, r, c)
                    return t, r
                r = "%s(%s, %s)" % ("copysignf" if t == "f32" and not self.metal else "copysign", x, y)
                return t, "(%s == %s ? %s : %s)" % (c, c, r, c) if name == "signum" else r
            if name == "is_nan":
                x = self.fresh("x")
                if v:
                    return self.e_un(N("un", N("x", n), op="!", e=N("bin", N("x", n), op="==", a=f.e, b=f.e)), None)
                return "bool", "(%s != %s)" % (c, c)
            if name in ("is_finite", "is_infinite") and not v:
                return "bool", "(fabs(%s) %s INFINITY)" % (c, "<" if name == "is_finite" else "==")
            if name == "clamp":
                _, x = self.minmax("max", t, c, self.exw(a[0], t), n)
                return self.minmax("min", t, x, self.exw(a[1], t), n)
        if t in INTS:
            if name in ("min", "max"):
                return self.minmax(name, t, c, self.exw(a[0], t), n)
            if name == "clamp":
                _, x = self.minmax("max", t, c, self.exw(a[0], t), n)
                return self.minmax("min", t, x, self.exw(a[1], t), n)
            if not v:
                b = INTS[t]
                big = "ll" if b == 64 else ""
                if name == "abs":
                    return t, "ABS_I(%s, %d)" % (c, n.line)
                if name == "leading_zeros":
                    return "int", "(int64_t)CLZ%d(%s)" % (b, c)
                if name == "trailing_zeros":
                    return "int", "(int64_t)CTZ%d(%s)" % (b, c)
                if name == "count_ones":
                    return "int", "(int64_t)__builtin_popcount%s(%s)" % (big, c)
                if name == "ilog2":
                    return "int", "(int64_t)(%d - CLZ%d(%s))" % (b - 1, b, c)
                if name in ("rotate_left", "rotate_right") and b in (32, 64):
                    return t, "%s%d(%s, %s)" % ("ROTL" if name == "rotate_left" else "ROTR", b, c, self.exw(a[0], "int"))
        if t == "range":
            if name == "len":
                return "int", "({ Range r_ = %s; r_.b > r_.a ? r_.b - r_.a : 0; })" % c
            if name == "is_empty":
                return "bool", "({ Range r_ = %s; r_.b <= r_.a; })" % c
            if name == "at":
                return "int", "((%s).a + %s)" % (c, self.exw(a[0], "int"))
        if isinstance(t, tuple) and t[0] in ("run", "mrun", "list", "arr"):
            return self.run_method(t, c, name, a, n, want)
        if t == "range" and name in ("sorted_by_key", "collect"):
            l = ("list", "int")
            c = "({ Range r_ = %s; int64_t n_ = r_.b > r_.a ? r_.b - r_.a : 0; %s l_ = { ALLOC(int64_t, n_), n_, n_ }; for (int64_t k_ = 0; k_ < n_; k_++) l_.p[k_] = r_.a + k_; l_; })" % (c, self.ct(l))
            if name == "collect":
                return l, c
            return self.run_method(l, c, name, a, n, want)
        if isinstance(t, tuple) and t[0] == "res" and name == "unwrap":
            return t[1], "({ %s o_ = %s; CHECK(o_.ok, %d); o_.v; })" % (self.ct(t), c, n.line)
        if isinstance(t, tuple) and t[0] == "tensor":
            r = self.ct(t)
            count = " * ".join("t_.d.a[%d]" % i for i in range(t[2][1]))
            if name == "flatten":
                return ("run", t[1]), "({ %s t_ = %s; (%s){ t_.p, %s }; })" % (r, c, self.ct(("run", t[1])), count)
            if name == "len":
                return "int", "({ %s t_ = %s; %s; })" % (r, c, count)
            if name == "copy":
                return t, "({ %s t_ = %s; %s *q_ = ALLOC(%s, %s); memcpy(q_, t_.p, (size_t)(%s) * sizeof *q_); t_.p = q_; t_; })" % (r, c, self.ct(t[1]), self.ct(t[1]), count, count)
            if t[2][1] == 1:
                return self.run_method(("run", t[1]), self.conv(t, ("run", t[1]), c, n), name, a, n, want)
        if isinstance(t, tuple) and t[0] == "opt":
            if name == "unwrap":
                return t[1], "({ %s o_ = %s; CHECK(o_.some, %d); o_.v; })" % (self.ct(t), c, n.line)
            if name in ("is_some", "is_none"):
                return "bool", "(%s(%s).some)" % ("" if name == "is_some" else "!", c)
        if isinstance(t, tuple) and t[0] == "nom":
            for fn, ft, _ in self.fields(t):
                if fn == name and ft[0] == "fn":
                    return ft[2], "%s.%s(%s)" % (c, fn, ", ".join(self.arg(x, y) for x, y in zip(n.args, ft[1])))
        self.no("%s has no method %s" % (say(t), name), n)

    def is_place(self, e):
        while e.k in ("field", "index", "tupat", "mut", "paren"):
            if e.k == "field" and self.static(e.e) is not None:
                return False
            e = e.place if e.k == "mut" else e.e
        return e.k == "name" and self.find(e.name) is not None

    def run_method(self, t, c, name, a, n, want):
        el = t[1]
        ln = str(t[2]) if t[0] == "arr" else c + ".n"
        p = c + (".a" if t[0] == "arr" else ".p")
        if name == "len":
            return "int", "((int64_t)%s)" % ln
        if name == "is_empty":
            return "bool", "(%s == 0)" % ln
        if name == "swap":
            i, j = self.exw(a[0], "int"), self.exw(a[1], "int")
            return "unit", "({ int64_t i_ = %s, j_ = %s; IDX(i_, %s, %d); IDX(j_, %s, %d); %s s_ = %s[i_]; %s[i_] = %s[j_]; %s[j_] = s_; })" % (
                i, j, ln, n.line, ln, n.line, self.ct(el), p, p, p, p)
        if name == "fill":
            return "unit", "({ %s v_ = %s; for (int64_t k_ = 0; k_ < %s; k_++) %s[k_] = v_; })" % (self.ct(el), self.exw(a[0], el), ln, p)
        if name == "copy_from":
            r = ("run", el)
            return "unit", "({ %s r_ = %s; CHECK(r_.n == %s, %d); memmove(%s, r_.p, r_.n * sizeof *r_.p); })" % (self.ct(r), self.exw(a[0], r), ln, n.line, p)
        if name == "split":
            r = ("tup", (("mrun", el), ("mrun", el))) if t[0] != "run" else ("tup", (t, t))
            rt = self.ct(("run", el))
            return r, "({ int64_t k_ = %s; SLICE(0, k_, %s, %d); (%s){ (%s){ %s, k_ }, (%s){ %s + k_, %s - k_ } }; })" % (self.exw(a[0], "int"), ln, n.line, self.ct(r), rt, p, rt, p, ln)
        if name == "copy":
            r = ("list", el)
            return r, self.conv(t, r, c, n) if t[0] != "list" else self.conv(("run", el), r, self.conv(t, ("run", el), c, n), n)
        if name in ("first", "last"):
            r = ("opt", el)
            return r, "({ %s o_ = { 0 }; if (%s) { o_.some = 1; o_.v = %s[%s]; } o_; })" % (self.ct(r), ln, p, "0" if name == "first" else ln + " - 1")
        if t[0] == "list":
            if name == "push":
                return "unit", "({ %s v_ = %s; GROW(%s, 1); %s.p[%s.n++] = v_; })" % (self.ct(el), self.exw(a[0], el), c, c, c)
            if name == "pop":
                r = ("opt", el)
                return r, "({ %s o_ = { 0 }; if (%s.n) { o_.some = 1; o_.v = %s.p[--%s.n]; } o_; })" % (self.ct(r), c, c, c)
            if name == "clear":
                return "unit", "(void)(%s.n = 0)" % c
            if name == "truncate":
                return "unit", "({ int64_t k_ = %s; if (k_ < %s.n) %s.n = k_; })" % (self.exw(a[0], "int"), c, c)
            if name == "reserve":
                return "unit", "({ int64_t k_ = %s; GROW(%s, k_); })" % (self.exw(a[0], "int"), c)
            if name == "extend":
                r = ("run", el)
                return "unit", "({ %s r_ = %s; GROW(%s, r_.n); memcpy(%s.p + %s.n, r_.p, r_.n * sizeof *r_.p); %s.n += r_.n; })" % (self.ct(r), self.exw(a[0], r), c, c, c, c)
            if name == "resize":
                return "unit", "({ int64_t k_ = %s; %s v_ = %s; if (k_ > %s.n) GROW(%s, k_ - %s.n); for (int64_t j_ = %s.n; j_ < k_; j_++) %s.p[j_] = v_; %s.n = k_; })" % (
                    self.exw(a[0], "int"), self.ct(el), self.exw(a[1], el), c, c, c, c, c, c)
        if name == "map" and want is not None and want[0] in ("arr", "list"):
            r = ("fn", (el,), want[1])
            _, f = self.ex(a[0], r)
            pre = "({ %s f_ = %s; " % (self.ct(r), f)
            if want[0] == "arr":
                return want, pre + "%s o_; CHECK(%s == %d, %d); for (int64_t k_ = 0; k_ < %d; k_++) o_.a[k_] = f_(%s[k_]); o_; })" % (self.ct(want), ln, want[2], n.line, want[2], p)
            return want, pre + "%s o_ = { ALLOC(%s, %s), %s, %s }; for (int64_t k_ = 0; k_ < %s; k_++) o_.p[k_] = f_(%s[k_]); o_; })" % (self.ct(want), self.ct(want[1]), ln, ln, ln, ln, p)
        if name in ("all", "any"):
            _, f = self.ex(a[0], ("fn", (el,), "bool"))
            return "bool", "({ %s x_ = %s; %s f_ = %s; bool r_ = %d; for (int64_t k_ = 0; k_ < x_.n; k_++) if (f_(x_.p[k_]) != r_) { r_ = !r_; break; } r_; })" % (
                self.ct(("run", el)), self.conv(t, ("run", el), c, n), self.ct(("fn", (el,), "bool")), f, name == "all")
        if name == "sorted_by_key":
            ft, f = self.ex(a[0], ("fn", (el,), None))
            r, k = ("list", el), ft[2]
            return r, "({ %s l_ = %s; %s f_ = %s; %s *k_ = ALLOC(%s, l_.n); for (int64_t i_ = 0; i_ < l_.n; i_++) k_[i_] = f_(l_.p[i_]); " \
                "for (int64_t i_ = 1; i_ < l_.n; i_++) { %s x_ = l_.p[i_]; %s y_ = k_[i_]; int64_t j_ = i_; for (; j_ > 0 && before_%s(&y_, &k_[j_ - 1]) < 0; j_--) { l_.p[j_] = l_.p[j_ - 1]; k_[j_] = k_[j_ - 1]; } l_.p[j_] = x_; k_[j_] = y_; } l_; })" % (
                    self.ct(r), c if t[0] == "list" else self.conv(t, r, c, n), self.ct(ft), f, self.ct(k), self.ct(k), self.ct(el), self.ct(k), k)
        if name == "sorted" and is_num(el):
            r = ("list", el)
            return r, "({ %s l_ = %s; qsort(l_.p, l_.n, sizeof *l_.p, before_%s); l_; })" % (self.ct(r), self.conv(t if t[0] != "list" else ("run", el), r, c if t[0] != "list" else self.conv(t, ("run", el), c, n), n), el)
        if name in ("sum", "mean", "dot", "norm") and el in FLOATS:
            r = ("run", el)
            x = self.conv(t, r, c, n)
            pre = "({ %s x_ = %s; " % (self.ct(r), x)
            if name in ("sum", "mean"):
                return el, pre + "add_up_%s(0, x_.p, x_.n)%s; })" % (el, "" if name == "sum" else " / (%s)x_.n" % self.ct(el))
            if name == "norm":
                return el, pre + "%s(dot_%s(x_.p, x_.p, x_.n)); })" % ("sqrtf" if el == "f32" else "sqrt", el)
            return el, pre + "%s y_ = %s; CHECK(x_.n == y_.n, %d); dot_%s(x_.p, y_.p, x_.n); })" % (self.ct(r), self.exw(a[0], r), n.line, el)
        self.no("%s has no method %s" % (say(t), name), n)

    # ---- output --------------------------------------------------------------------------------
    def text(self, roots):
        for mode, lanes, fn, sub, st in roots:
            self.instance(fn, sub, st, mode, lanes)
        self.run()
        if self.metal:
            return "#include <metal_stdlib>\nusing namespace metal;\n" + "\n".join(self.typedefs + self.data + self.protos + self.bodies) + "\n"
        return '#include "rush2c.h"\n' + "\n".join(self.typedefs + self.data + self.protos + self.bodies + self.after) + "\n"

    def root(self, spec):
        """NAME, NAME<f32>, NAME_v<f32>, TYPE.NAME"""
        m = re.match(r"(?:(\w+)\.)?(\w+?)(_v)?(?:<([\w, ]*)>)?$", spec)
        own, name, vec, args = m.groups()
        ts = [x.strip() for x in args.split(",")] if args else []
        if own is not None:
            k = len(self.types[own].gens) if own in self.types else 0
            if own == "Tensor":                                 # Tensor.NAME<f64>: a method of matrices
                k, im = 1, self.method_find(("tensor", ts[0], ("dims", 2)), name)
            else:
                im = self.method_find(own if own in CNAME else ("nom", own, tuple(ts[:k])), name)
            if im is None:
                raise No("no function %s" % spec)
            f, sub, st = im
            sub = dict(sub, **{g.name: t for g, t in zip(f.gens, ts[k:])})
            sub.update({g.name: ("dim",) for g in f.gens if g.name not in sub and g.name[0].islower()})
            t = own
        else:
            if name not in self.fns:
                raise No("no function %s" % spec)
            f, st = self.fns[name], None
            sub = {g.name: t for g, t in zip(f.gens, ts)}
            t = ts[0] if ts else "f32"
        if not vec:
            return "s", 0, f, sub, st
        return "v", 4 if t in ("f32", "u32", "i32") else 2, f, sub, st


def main():
    a = sys.argv[1:]
    out = a.pop(0)
    roots, files, metal, checks, kernels = [], [], False, True, []
    while a:
        x = a.pop(0)
        if x == "--root":
            roots.append(a.pop(0))
        elif x == "--metal":
            metal = True
        elif x == "--fast":
            checks = False
        elif x == "--kernel":
            kernels.append(a.pop(0))
        else:
            files.append(x)
    try:
        t = Tr(files, metal, checks, kernels)
        text = t.text([t.root(r) for r in roots])
    except No as e:
        sys.exit("rush2c: %s" % e)
    with open(out, "w") as f:
        f.write(text)


if __name__ == "__main__":
    main()
