"""Tensors in index notation (spec 6.4) and explicit vectors (6.2)."""
import itertools
import math
import struct
from lexer import Ask, Reject
from parser import N
from sums import add_up, fma, in_order
from values import *


def size(sh):
    k = 1
    for d in sh:
        k *= d
    return k


class Tensors:
    # ---- whole tensors
    def tensor_new(self, ty, name, n, env, want):
        m = self.m
        line = n.line
        w = m.under(want)
        el = ty[1] if ty[1] is not None else w[1] if isinstance(w, tuple) and w[0] == "Tensor" else None
        if name == "zeros":
            sh = [x.v for x in m.own(n.args[0].e, env, ("run", "int")).items]
            if any(d < 0 for d in sh):
                raise Trap(13, line, "a tensor with a negative size")
            el = el or "f32"
            z = Flt(0.0, el) if el in FLOATS else Int(0, el) if el in INTS else False
            return TensorV(sh, [z] * size(sh), el)
        if name == "over":                                          # std/core/tensor.rush: sees the elements where they lie
            v = self.as_run(m.ev(n.args[0].e, env, ("run", el)))
            v = m.conv(v, ("run", el), line) if v.lit else v
            return self.shaped(self.tensor_of(v, [x.v for x in m.own(n.args[1].e, env, ("run", "int")).items], el, line), ty, line)
        if name == "of_bytes":
            d = m.own(n.args[0].e, env, ("run", "u8"))
            sh = [x.v for x in m.own(n.args[1].e, env, ("run", "int")).items]
            b, k = bytes(x.v for x in d.items), self.lay(el)[0]
            if len(b) % k:
                return OptV(False, None, None)
            xs = [self.from_bytes(el, b[i:i + k], line) for i in range(0, len(b), k)]
            return OptV(True, self.shaped(self.tensor_of(ListV(xs, el), sh, el, line), ty, line))
        if name == "from":
            v = m.ev(n.args[0].e, env)
            if len(n.args) == 2:
                sh = [x.v for x in m.own(n.args[1].e, env, ("run", "int")).items]
                xs = [copyv(x) for x in v.items]
                if size(sh) != len(xs):
                    raise Trap(10, line, "%d elements for the shape %s" % (len(xs), sh))
            else:
                sh, xs, lev = [], None, [v]
                while lev and isinstance(lev[0], ListV):
                    ls = {len(x.items) for x in lev}
                    if len(ls) != 1:
                        raise Ask(line, "rows of different length in Tensor.from")
                    sh.append(ls.pop())
                    lev = [y for x in lev for y in x.items]
                xs = lev
            if el is None:
                xs = [m.settle(x, line) for x in xs]
                if xs and typeof(xs[0]) == "f64" and isinstance(v, ListV) and v.lit:
                    m.ask(line, "the type of the elements of Tensor.from with float constants")
                el = typeof(xs[0]) if xs else "f32"
            return TensorV(sh, [m.conv(x, el, line) for x in xs], el)
        raise Reject("E02", n.f.line, n.f.col, "Tensor has no %s" % name)

    def tensor_make(self, ty, n, env, want):
        """Tensor(items: xs, shape: sh), the structure of std/core/tensor.rush."""
        m = self.m
        line = n.line
        w = m.under(want)
        el = ty[1] if ty[1] is not None else w[1] if isinstance(w, tuple) and w[0] == "Tensor" else None
        a = self.args(n, env, ["items", "shape"])
        if a[0] is None or a[1] is None:
            raise Reject("E03", line, n.col, "Tensor(items: xs, shape: sh)")
        xs = m.own(a[0], env, ("run", el))
        sh = [x.v for x in m.own(a[1], env, ("run", "int")).items]
        return self.shaped(self.tensor_of(xs, sh, el, line), ty, line)

    def shaped(self, t, ty, line):
        """t, when its shape fits the dimensions that the type names"""
        return self.m.conv(t, ("Tensor", t.t, ty[2]), line) if len(ty) > 2 and ty[2] is not None else t

    def from_bytes(self, t, b, line):
        """A number, an array or a structure with @layout(c) out of its bytes, the lowest byte of a number first."""
        from interp import Frame
        if t in INTS:
            return Int(int.from_bytes(b, "little", signed=signed(t)), t)
        if t in FLOATS:
            if t == "bf16":
                return Flt(struct.unpack("<f", b"\0\0" + b)[0], t)
            return Flt(struct.unpack({"f16": "<e", "f32": "<f", "f64": "<d"}[t], b)[0], t)
        if t[0] == "arr":
            k = self.lay(t[1])[0]
            return ListV([self.from_bytes(t[1], b[i:i + k], line) for i in range(0, len(b), k)], t[1], "arr")
        if t[0] == "adt" and any(a[0] == "layout" for a in t[1].attrs or []):
            fr, at, out = Frame(None, t[1].mod, dict(zip([g.name for g in t[1].gens], t[2])), t), 0, {}
            for f in t[1].fields:
                u = self.m.ty(f.ty, fr)
                k, al = self.lay(u)
                at = -(-at // al) * al
                out[f.name] = self.from_bytes(u, b[at:at + k], line)
                at += k
            return StructV(t[1], t[2], out)
        raise Reject("E03", line, 0, "%s cannot be read from bytes" % say(t))

    def to_bytes(self, x, line):
        """The way back of from_bytes."""
        if isinstance(x, Int):
            return x.v.to_bytes(INTS[x.t] // 8, "little", signed=signed(x.t))
        if isinstance(x, Flt):
            return struct.pack("<f", x.v)[2:] if x.t == "bf16" else struct.pack({"f16": "<e", "f32": "<f", "f64": "<d"}[x.t], x.v)
        if isinstance(x, ListV):
            return b"".join(self.to_bytes(q, line) for q in x.items)
        if isinstance(x, StructV):
            from interp import Frame
            b, fr = b"", Frame(None, x.d.mod, dict(zip([g.name for g in x.d.gens], x.targs)), typeof(x))
            for f in x.d.fields:
                b += bytes(-len(b) % self.lay(self.m.ty(f.ty, fr))[1]) + self.to_bytes(x.f[f.name], line)
            return b + bytes(-len(b) % self.lay(typeof(x))[1])
        raise Reject("E03", line, 0, "%s has no bytes" % say(typeof(x)))

    def tensor_of(self, xs, sh, el, line):
        el = el or xs.t or (typeof(xs.items[0]) if xs.items else "f32")
        k = size(sh)
        if any(d < 0 for d in sh) or len(xs.items) * self.format_of(el)[1] != k:
            raise Trap(10, line, "%d elements for the shape %s" % (len(xs.items), sh))
        return TensorV(sh, xs.items, el, True)

    def block_of(self, t):
        """How many elements one value of the element type stands for: 1, or the number that the packed format says."""
        f = self.m.method(t, "block", 0) if t is not None and self.is_packed(t) else None
        return self.m.call_fn(f[0], [], 0, sub=f[1], selft=t).v if f else 1

    def is_packed(self, t):
        return any(im.trait is not None and im.trait.path[-1] == "Packed" for im, _ in self.m.impls_for(t))

    formats = {}

    def format_of(self, t):
        """Is the element type a packed format, and how many elements has a block?"""
        if t in self.formats:
            return self.formats[t]
        r = t in ("f16", "bf16") or t is not None and self.is_packed(t), self.block_of(t)
        if t is not None:
            self.formats[t] = r
        return r

    def element_of(self, o, b, i, line):
        """6.4: an element of a packed format is read as f32 by the function of the format."""
        x = o.items[b]
        if not isinstance(o.t, tuple):
            return Flt(float(x.v), "f32")
        f, sub = self.m.method(o.t, "get", line)
        return self.m.call_fn(f, [Int(i, "int")], line, slf=x, sub=sub, selft=o.t)

    def tpos(self, o, idx, line):
        p = 0
        for x, d in zip(idx, o.shape):
            p = p * d + self.one(x, d, line)
        return p

    def tindex(self, o, idx, line):
        """t[i, j] is an element, t[i] the part with the first index fixed, t[a..b] a range of rows."""
        packed, block = self.format_of(o.t)
        if len(idx) == len(o.shape) and not any(isinstance(x, tuple) and x[0] == "range" for x in idx):
            p = self.tpos(o, idx, line)
            if not packed:
                return o.items[p]
            return self.element_of(o, p // block, p % block, line)
        if len(idx) != 1:
            raise Ask(line, "a part of a tensor with several indices")
        rest = size(o.shape[1:]) // block
        if isinstance(idx[0], tuple) and idx[0][0] == "range":
            a, b = self.cut(idx[0], o.shape[0], line)
            return TensorV((b - a,) + o.shape[1:], SliceView(o.items, a * rest, b * rest), o.t)
        i = self.one(idx[0], o.shape[0], line)
        return TensorV(o.shape[1:], SliceView(o.items, i * rest, (i + 1) * rest), o.t)

    def tensor_method(self, v, name, n, env):
        m = self.m
        line = n.line
        if name == "matmul":
            b = m.ev(n.args[0].e, env)
            if len(v.shape) != 2 or len(b.shape) != 2 or v.shape[1] != b.shape[0]:
                raise Trap(10, line, "shapes %s and %s" % (list(v.shape), list(b.shape)))
            r, k, c = v.shape[0], v.shape[1], b.shape[1]
            out = [self.dot([(v.items[i * k + q], b.items[q * c + j]) for q in range(k)], v.t, True, line) for i in range(r) for j in range(c)]
            return TensorV((r, c), out, v.t)
        if name == "reshape":
            sh = [x.v for x in m.own(n.args[0].e, env, ("run", "int")).items]
            if size(sh) != len(v.items):
                raise Trap(10, line, "%s cannot become %s" % (list(v.shape), sh))
            return TensorV(sh, list(v.items), v.t, n.args[0].e.k != "list")
        if name == "permute":
            ax = [x.v for x in m.own(n.args[0].e, env, ("run", "int")).items]
            if sorted(ax) != list(range(len(v.shape))):
                raise Trap(8, line, "%s is no order of the dimensions" % ax)
            sh = [v.shape[a] for a in ax]
            out = []
            for ix in itertools.product(*[range(d) for d in sh]):
                src = [0] * len(ax)
                for a, i in zip(ax, ix):
                    src[a] = i
                out.append(v.items[self.tpos(v, [Int(i, "int") for i in src], line)])
            return TensorV(sh, out, v.t)
        if name == "bytes":
            return ListV([Int(q, "u8") for x in v.items for q in self.to_bytes(x, line)], "u8", "run")
        if name == "flat":
            return ListV(list(v.items), v.t, "run")
        if name in ("sum", "max", "min", "mean", "product", "dot", "norm2"):
            m.ask(line, "%s of a whole tensor" % name)
            return self.end(name, ListV(list(v.items), v.t, "run"), n, env, None, line)
        if v.items and name in self.number_methods(v.items[0]):
            return self.lanes(v, name, n, env)
        return None

    # ---- recording for nn.value_and_grad (docs/grad.md): tensors that depend on the parameters are nn.Var, every operation
    # on them goes to the twin that std/nn.rush names with @twin, with the tape of the innermost recording
    tapes = []
    twins = None
    UNARY = ["exp", "ln", "sqrt", "rsqrt", "tanh", "sigmoid", "silu", "gelu", "relu", "softplus", "sin", "cos", "abs"]

    def nn_decl(self, name):
        mod = self.m.mods.get("nn")
        return mod.decls.get(name) if mod is not None else None

    def is_var(self, v):
        return isinstance(v, StructV) and v.d is self.nn_decl("Var")

    def attr_text(self, d, name):
        for nm, args, _ in getattr(d, "attrs", None) or []:
            if nm == name and args and args[0].e.k == "str":
                return args[0].e.v
        return None

    def twin_table(self):
        if self.twins is None:
            mod = self.m.mods.get("nn")
            self.twins = {}
            for d in (mod.decls.values() if mod is not None else []):
                t = self.attr_text(d, "twin") if getattr(d, "k", None) == "fn" else None
                if t is not None:
                    self.twins[t] = d
        return self.twins

    def name_of(self, d):
        """The name under which a twin stands for d: nn.f or Tensor.f."""
        own = getattr(d, "owner", None)
        if own is not None and own.k == "impl" and own.ty.k == "tname" and own.ty.path[-1] == "Tensor":
            return "Tensor." + d.name
        mod = getattr(d, "mod", None)
        if own is None and mod is not None and getattr(mod, "name", None) == "nn":
            return "nn." + d.name
        return None

    def variant(self, enum, name):
        d = self.nn_decl(enum)
        return EnumV(d, (), next(i for i, x in enumerate(d.variants) if x.name == name), [])

    def entered(self, v, line):
        """A tensor that f only sees becomes a constant of the tape."""
        if isinstance(v, TensorV) and v.t == "f32":
            return self.tape_call("constant", [v], line)
        return v

    def tape_call(self, name, args, line):
        m, tp = self.m, self.tapes[-1]
        tv = typeof(tp.get())
        d, sub = m.method(tv, name, line)
        return m.call_fn(d, args, line, slf=tp, sub=sub, selft=tv)

    def twin(self, key, args, line):
        """args: values or arg nodes, without the tape."""
        return self.m.call_fn(self.twin_table()[key], [self.tapes[-1]] + args, line)

    def record(self, args, line, env):
        """nn.record(mut t, f, at): f runs with every f32 tensor of `at` as a leaf, in the order of the walk of std/nn.rush."""
        m = self.m
        tp = m.place(args[0].e.place, env)
        f, at = m.ev(args[1].e, env), m.ev(args[2].e, env)
        self.tapes.append(tp)
        try:
            r = m.call_value(f, [self.leaves(at, line)], line)
            if not self.is_var(r):
                r = self.tape_call("constant", [TensorV((1,), [m.conv(r, "f32", line)], "f32")], line)
            return r
        finally:
            self.tapes.pop()

    def leaves(self, v, line):
        if isinstance(v, TensorV) and v.t == "f32":
            return self.tape_call("leaf", [v], line)
        if isinstance(v, ListV) and v.k == "List":
            return ListV([self.leaves(x, line) for x in v.items], v.t, v.k)
        if isinstance(v, OptV) and v.some:
            return OptV(True, self.leaves(v.v, line), v.t)
        if isinstance(v, StructV) and not self.is_var(v):
            return StructV(v.d, v.targs, {k: self.leaves(x, line) for k, x in v.f.items()})
        return v

    def recorded_op(self, o, a, b, line):
        if o not in ("+", "-", "*", "/"):
            raise Reject("E03", line, 0, "%s of a recorded tensor (value_and_grad knows + - * /)" % o)
        op = self.variant("Arith", {"+": "Plus", "-": "Minus", "*": "Times", "/": "Divide"}[o])
        if isinstance(a, (Int, Flt)) or isinstance(b, (Int, Flt)):
            first = isinstance(a, (Int, Flt))
            k, x = (a, b) if first else (b, a)
            return self.twin("number", [x, op, self.m.conv(k, "f32", line), first], line)
        return self.twin("pair", [self.entered(a, line), self.entered(b, line), op], line)

    def recorded_method(self, v, name, n, env):
        if name in self.UNARY:
            return self.twin("map", [v, self.variant("Unary", name.capitalize())], n.line)
        if "Tensor." + name in self.twin_table():
            vals = [N("arg", a, name=a.name, e=N("value", a, v=self.entered(self.m.ev(a.e, env), n.line)), spread=False) for a in n.args]
            return self.twin("Tensor." + name, [v] + vals, n.line)
        return None

    def to_twin(self, d, args, line, env, slf):
        """A call of a function that has a twin: with a recorded argument the twin runs, otherwise d with the values."""
        key = self.name_of(d)
        if key is None or key not in self.twin_table():
            return None, args, slf
        m = self.m
        vals = []
        for a in args:
            if isinstance(a, N) and a.k == "arg" and a.e.k != "mut":
                vals.append((a, a.name, m.ev(a.e, env)))
            else:
                return None, args, slf
        sv = slf.get() if hasattr(slf, "get") and not isinstance(slf, (MapV, dict)) else slf
        if not any(self.is_var(v) for _, _, v in vals) and not self.is_var(sv):
            return None, [N("arg", a, name=nm, e=N("value", a, v=v), spread=False) for a, nm, v in vals], slf
        out = [N("arg", a, name=nm, e=N("value", a, v=self.entered(v, line)), spread=False) for a, nm, v in vals]
        if sv is not None:
            out = [self.entered(sv, line)] + out
        return self.twin(key, out, line), None, None

    def computed_shape(self, n, v, env):
        """The call with the shape written out: `_` is the number of elements divided by the others."""
        items = n.args[0].e.items
        holes = [i for i, x in enumerate(items) if x.k == "name" and x.name == "_"]
        if not holes:
            return n
        if len(holes) > 1:
            raise Reject("E03", n.line, n.col, "only one _ in a shape")
        if isinstance(v, TensorV):
            total = len(v.items) * self.format_of(v.t)[1]
        else:
            total = size([x.v for x in v.f["shape"].items])
        dims = [None if i in holes else self.m.own(x, env, "int").v for i, x in enumerate(items)]
        rest = size([d for d in dims if d is not None])
        if rest == 0 or total % rest:
            raise Trap(10, n.line, "%d elements cannot have the shape %s" % (total, ["_" if d is None else d for d in dims]))
        dims[holes[0]] = total // rest
        lst = ListV([Int(d, "int") for d in dims], "int", "run")
        a0 = n.args[0]
        n2 = N(n.k, n, **{k: v2 for k, v2 in n.__dict__.items() if k not in ("k", "line", "col")})
        n2.args = [N("arg", a0, name=a0.name, e=N("value", a0, v=lst), spread=False)] + list(n.args[1:])
        return n2

    def computed_shape(self, n, v, env):
        """The call with the shape written out: `_` is the number of elements divided by the others."""
        items = n.args[0].e.items
        holes = [i for i, x in enumerate(items) if x.k == "name" and x.name == "_"]
        if not holes:
            return n
        if len(holes) > 1:
            raise Reject("E03", n.line, n.col, "only one _ in a shape")
        if isinstance(v, TensorV):
            total = len(v.items) * self.format_of(v.t)[1]
        else:
            total = size([x.v for x in v.f["shape"].items])
        dims = [None if i in holes else self.m.own(x, env, "int").v for i, x in enumerate(items)]
        rest = size([d for d in dims if d is not None])
        if rest == 0 or total % rest:
            raise Trap(10, n.line, "%d elements cannot have the shape %s" % (total, ["_" if d is None else d for d in dims]))
        dims[holes[0]] = total // rest
        lst = ListV([Int(d, "int") for d in dims], "int", "run")
        a0 = n.args[0]
        n2 = N(n.k, n, **{k: v2 for k, v2 in n.__dict__.items() if k not in ("k", "line", "col")})
        n2.args = [N("arg", a0, name=a0.name, e=N("value", a0, v=lst), spread=False)] + list(n.args[1:])
        return n2

    def tensor_text(self, v, line):
        def go(sh, xs):
            if not sh:
                return self.m.text(xs[0], line, True)
            k = len(xs) // sh[0] if sh[0] else 0
            shown = [0, 1, 2, None, sh[0] - 3, sh[0] - 2, sh[0] - 1] if long and sh[0] > 8 else range(sh[0])        # 2.3
            return "[" + ", ".join("…" if i is None else go(sh[1:], xs[i * k:(i + 1) * k]) for i in shown) + "]"
        long = len(v.items) > 100
        return go(v.shape, v.items)

    # ---- index notation
    def fresh(self, i, env):
        """The name of an index is new; one that is visible already is an error (E0202)."""
        m = self.m
        if env.find(i.name) is not None or [d for d in m.names.get(i.name, []) if not isinstance(d, tuple)]:
            raise Reject("E0202", i.line, i.col, "%s is already a name here" % i.name)

    def ranges(self, idx, body, env, line, col):
        """An index runs over the dimension where it stands alone in a bracket; if it does so in several places the
        sizes must be equal; one that stands alone nowhere needs a written range."""
        from interp import walk
        m = self.m
        out = {}
        for i in idx:
            self.fresh(i, env)
            if i.range is not None:
                r = m.ev(i.range, env)
                if not isinstance(r, RangeV) or r.b is None:
                    raise Reject("E03", i.range.line, i.range.col, "the range of an index")
                out[i.name] = range(r.a, max(r.a, r.b))
        names = {i.name for i in idx if i.range is None}
        for x in walk(body):
            if x.k != "index":
                continue
            if x.e.k == "index" and any(i.k == "name" and i.name in names for i in x.idx):
                sh = self.inner_length(x, env, line)
            else:
                try:
                    o = m.place(x.e, env).get()
                except (Reject, Trap):
                    continue
                sh = o.shape if isinstance(o, TensorV) else [len(o.items)] if isinstance(o, ListV) else None
            if sh is None:
                continue
            for i, d in zip(x.idx, sh):
                if i.k == "name" and i.name in names:
                    if out.get(i.name, range(d)) != range(d):
                        raise Trap(10, x.line, "the index %s runs over %d and %d" % (i.name, len(out[i.name]), d))
                    out[i.name] = range(d)
        for i in idx:
            if i.name not in out:
                raise Reject("E0", line, col, "the range of %s is unknown; write %s in 0..n" % (i.name, i.name))
        return [out[i.name] for i in idx]

    def inner_length(self, x, env, line):
        """The length of rows[i] in rows[i][k]: it must not depend on an index of the definition."""
        m = self.m
        e = x.e
        while e.k == "index":
            e = e.e
        try:
            o = m.place(e, env).get()
        except (Reject, Trap):
            return None
        d, e = 0, x.e
        while e.k == "index":
            d, e = d + 1, e.e
        lev = [o]
        for _ in range(d):
            lev = [y for q in lev if isinstance(q, ListV) for y in q.items]
        ls = {len(q.items) for q in lev if isinstance(q, ListV)}
        if len(ls) > 1:
            raise Ask(line, "an index over rows of different length")
        return list(ls) or None

    def rounds(self, idx, rs, env):
        """One environment for each combination, the last index fastest."""
        from interp import Env
        for ix in itertools.product(*rs):
            e = Env(env)
            for i, k, r in zip(idx, ix, rs):
                e.bind(i.name, Int(k, "int"))
                e.d[i.name].span = r
                e.d[i.name].loop = True
            yield e

    def tensor_let(self, s, env):
        m = self.m
        rs = self.ranges(s.idx, s.value, env, s.line, s.col)
        if any(r.start != 0 for r in rs):
            raise Reject("E03", s.line, s.col, "a written range begins at 0; move the index into the expression")
        out = []
        for e in self.rounds(s.idx, rs, env):
            m.tick(s.line)
            out.append(m.settle(copyv(m.ev(s.value, e)), s.line))
        ts = {typeof(x) for x in out}
        t = ts.pop() if len(ts) == 1 else "f64" if "f64" in ts else "f32" if ts <= set(FLOATS) | set(INTS) and "f32" in ts else self.element(s.value, env) if not ts else None
        if t is None:
            raise Ask(s.line, "elements of several types")
        return TensorV([len(r) for r in rs], [m.conv(x, t, s.line) for x in out], t)

    def element(self, body, env):
        """The type of the elements when there are none: that of the first tensor or run in the text."""
        from interp import walk
        for x in walk(body):
            c = env.find(x.name) if x.k == "name" else None
            v = c.get() if c is not None else None
            if isinstance(v, (TensorV, ListV)) and v.t is not None:
                return v.t
        return "f64"

    def reduce(self, kind, idx, body, env, n):
        """sum[k](e) and its family (6.4). A sum is a chain when the text shows that the last index walks across rows, or
        when the added product is one of two matrices; otherwise it goes into lanes."""
        def around(x):
            return x not in own and m.around(env, x)
        from interp import factors, is_chain, is_matrix_product
        m = self.m
        line = n.line
        if kind == "softmax":
            return self.softmax_row(idx, body, env, n)
        rs = self.ranges(idx, body, env, n.line, n.col)
        envs = list(self.rounds(idx, rs, env))
        last = idx[-1].name
        own = {i.name for i in idx}
        chain = is_chain(body, last, around) or is_matrix_product(body, last, around)
        f = factors(body) if kind in ("sum", "mean") else None
        ps = xs = None
        if f is not None:
            ps = [m.mul_parts(f, e, None) for e in envs]
            xs = [p[2] for p in ps]
        else:
            xs = [m.settle(copyv(m.ev(body, e)), line) for e in envs]
        if kind in ("any", "all", "count"):
            if any(x is not True and x is not False for x in xs):
                raise Reject("E03", n.line, n.col, "%s needs a bool" % kind)
            return any(xs) if kind == "any" else all(xs) if kind == "all" else Int(sum(xs), "int")
        el = typeof(xs[0]) if xs else self.element(body, env)
        if kind in ("min", "max", "argmin", "argmax"):
            if not xs:
                raise Trap(15, line, "%s over nothing" % kind)
            best = 0
            for i, x in enumerate(xs):
                if i and (m.compare(x, xs[best], line) or 0) * (1 if kind.endswith("max") else -1) > 0 or i and isinstance(x, Flt) and xs[best].v != xs[best].v:
                    best = i
            if kind.startswith("arg"):
                if len(idx) > 1:                               # the indices of the best element, as a tuple
                    at = list(itertools.product(*rs))[best]
                    return TupV([Int(i, "int") for i in at])
                return Int(rs[0][best], "int")
            return xs[best]
        if xs and all(isinstance(x, Int) for x in xs) or not xs and el in INTS:
            if kind == "product":
                r = Int(1, "int")
                for x in xs:
                    r = m.binop("*", r, x, line)
                return r
            u = "u64" if el == "u64" else "int"
            t = Int(self.total(xs, u, line), u)
            if kind == "mean":                                 # sum / n in f64
                return Flt(fdiv(int_to_float(t.v, "f64"), float(len(xs))), "f64")
            return t
        t = "f64" if any(typeof(x) == "f64" for x in xs) or not xs and el == "f64" else "f32"

        def num(q):
            return int_to_float(q.v, t) if isinstance(q, Int) else fround(q.v, t)
        if kind == "logsumexp":
            top = max(num(x) for x in xs)
            es = [fround(math.exp(fround(num(x) - top, t)), t) for x in xs]
            return Flt(fround(top + fround(math.log(add_up(0.0, es, t, "+", chain)), t), t), t)
        rounds = [(num(p[0]), num(p[1])) for p in ps] if ps is not None and all(isinstance(x, Flt) for x in xs) else [num(x) for x in xs]
        r = add_up(1.0 if kind == "product" else 0.0, rounds, t, "*" if kind == "product" else "+", chain)
        if kind == "mean":
            r = fround(fdiv(r, float(len(xs))), t)
        return Flt(r, t)

    def dot(self, ps, t, chain, line):
        """The sum of the products ps of numbers of type t."""
        if t in INTS:
            u = "u64" if t == "u64" else "int"
            r = self.m.conv(Int(self.total([self.m.binop("*", a, b, line) for a, b in ps], u, line), u), t, line)
            if t not in ("int", "u64"):
                self.m.ask(line, "the element type of a product of narrow integers")
            return r
        ps = [(a.v, b.v) for a, b in ps]
        return Flt(in_order(0.0, ps, t) if chain else add_up(0.0, ps, t), t)

    def softmax_of(self, xs, t, chain=False):
        """m = max, w = exp(e - m), w * (1 / sum(w)); the last bits of exp are not known to the model."""
        top = max(xs)
        ws = [fround(math.exp(fround(x - top, t)), t) for x in xs]
        k = fround(fdiv(1.0, add_up(0.0, ws, t, "+", chain)), t)
        return [fround(w * k, t) for w in ws]

    def softmax_row(self, idx, body, env, n):
        """softmax[j](e) keeps its index: j also stands on the left of the definition, the value of the round is one element."""
        from interp import Env, is_chain
        m = self.m
        i = idx[0]
        here = env.find(i.name)
        if here is None or len(idx) != 1 or getattr(here, "span", None) is None:
            raise Reject("E0", n.line, n.col, "softmax[%s] needs the index %s on the left" % (i.name, i.name))
        xs = []
        for k in here.span:
            e = Env(env)
            e.bind(i.name, Int(k, "int"))
            xs.append(m.settle(copyv(m.ev(body, e)), n.line))
        t = "f64" if any(x.t == "f64" for x in xs) else "f32"
        chain = is_chain(body, i.name, lambda x: x != i.name and m.around(env, x))
        return Flt(self.softmax_of([float(x.v) for x in xs], t, chain)[here.get().v - here.span.start], t)

    def softmax(self, n, env):
        if any(a.name == "axis" for a in n.args):                    # 6.4: no axis numbers
            raise Reject("E03", n.line, 0, "softmax has no axis; name the index instead: let p[i, j] = softmax[j](c[i, j])")
        if any(a.name == "axis" for a in n.args):                    # 6.4: no axis numbers
            raise Reject("E03", n.line, 0, "softmax has no axis; name the index instead: let p[i, j] = softmax[j](c[i, j])")
        x = self.m.ev(n.args[0].e, env)
        if len(n.args) != 1 or not isinstance(x, (ListV, TensorV)) or isinstance(x, TensorV) and len(x.shape) != 1:
            raise Ask(n.line, "softmax(xs) takes a run")
        xs = [self.m.settle(q, n.line) for q in x.items]
        t = "f64" if any(q.t == "f64" for q in xs) else "f32"
        out = [Flt(q, t) for q in self.softmax_of([float(q.v) for q in xs], t)]
        return ListV(out, t, "List") if isinstance(x, ListV) else TensorV(x.shape, out, t)

    # ---- vectors
    def number_methods(self, x):
        from lib import FLTM, INTM
        return FLTM if isinstance(x, Flt) else INTM if isinstance(x, Int) else set()

    def lanes(self, v, name, n, env):
        """A function of numbers, lane by lane; an argument is a vector of the same width or a number for all lanes."""
        from interp import TmpP
        m = self.m
        args = [m.ev(a.e, env, v.t) for a in n.args]
        out = []
        for i, x in enumerate(v.items):
            ps = [a.items[i] if isinstance(a, type(v)) else a for a in args]
            q = N("call", n, f=n.f, args=[N("arg", n, name=None, e=N("value", n, v=p), spread=False) for p in ps])
            r = self.method(TmpP(x), x, name, None, q, n.f, env, None)
            out.append(r if r is True or r is False else m.conv(r, v.t, n.line))
        if out and (out[0] is True or out[0] is False):
            return SimdV(out, "bool") if isinstance(v, SimdV) else TensorV(v.shape, out, "bool")
        return SimdV(out, v.t) if isinstance(v, SimdV) else TensorV(v.shape, out, v.t)

    def simd_type(self, ty):
        return ty[1], ty[2][1]

    def simd_static(self, ty, name, n, env):
        m = self.m
        line = n.line
        t, w = self.simd_type(ty)
        if name == "splat":
            return SimdV([m.conv(m.ev(n.args[0].e, env, t), t, line)] * w, t)
        if name == "from":
            xs = m.own(n.args[0].e, env, ("arr", t, ("num", w))).items
            return SimdV([m.conv(x, t, line) for x in xs], t)
        if name == "load":
            xs = m.ev(n.args[0].e, env)
            i = self.num_arg(n, 1, env)
            if i < 0 or i + w > len(xs.items):
                raise Trap(10, line, "%d..%d is outside 0..%d" % (i, i + w, len(xs.items)))
            return SimdV([m.conv(x, t, line) for x in xs.items[i:i + w]], t)
        if name == "bits":
            v = m.ev(n.args[0].e, env)
            size_of = lambda q: INTS[q] if q in INTS else {"f32": 32, "f64": 64, "f16": 16}[q]
            if size_of(v.t) * len(v.items) != size_of(t) * w:
                raise Reject("E03", line, 0, "vectors of different size")
            if size_of(v.t) != size_of(t):
                raise Ask(line, "bits of lanes with another width")
            return SimdV([self.bits(t, x, line) for x in v.items], t)
        raise Reject("E02", n.f.line, n.f.col, "a vector has no %s" % name)

    def compare_lanes(self, o, a, b, line, col):
        m = self.m
        v = a if isinstance(a, SimdV) else b
        k = len(v.items)
        xs = a.items if isinstance(a, SimdV) else [m.conv(a, v.t, line, col)] * k
        ys = b.items if isinstance(b, SimdV) else [m.conv(b, v.t, line, col)] * k
        if len(xs) != len(ys):
            raise Reject("E03", line, col, "vectors of different width")
        return SimdV([m.binop(o, x, y, line, col) for x, y in zip(xs, ys)], "bool")

    def simd_binop(self, o, a, b, line, col):
        """Lane by lane, in the type of the lanes; + - * on integers are exact or the task ends."""
        m = self.m
        v = a if isinstance(a, SimdV) else b
        k = len(v.items)
        if isinstance(a, SimdV) and isinstance(b, SimdV) and (len(a.items) != len(b.items) or a.t != b.t):
            raise Reject("E03", line, col, "%s and %s" % (say(typeof(a)), say(typeof(b))))
        shift = o in ("<<", ">>")
        xs = a.items if isinstance(a, SimdV) else [m.conv(a, v.t, line, col)] * k
        ys = b.items if isinstance(b, SimdV) else [b if shift else m.conv(b, v.t, line, col)] * k
        if v.t == "bool":
            if o not in ("&", "|", "^"):
                raise Reject("E03", line, col, "%s of masks" % o)
            f = {"&": lambda x, y: x and y, "|": lambda x, y: x or y, "^": lambda x, y: x != y}[o]
            return SimdV([f(x, y) for x, y in zip(xs, ys)], "bool")
        out = []
        for x, y in zip(xs, ys):
            r = m.binop(o, x, y, line, col)
            if isinstance(r, Int):
                if not fits(r.v, v.t):
                    raise Trap({"+": 2, "-": 3, "*": 4}.get(o, 6), line, "%d does not fit into a lane of %s" % (r.v, v.t))
                r = Int(r.v, v.t)
            out.append(r)
        return SimdV(out, v.t)

    def simd_method(self, v, name, n, env):
        m = self.m
        line = n.line
        k = len(v.items)
        if v.t == "bool":
            if name in ("any", "all"):
                return (any if name == "any" else all)(v.items)
            if name == "count":
                return Int(sum(v.items), "int")
            if name == "first":
                return OptV(True, Int(v.items.index(True), "int")) if True in v.items else OptV(False, None, "int")
            if name == "select":
                a, b = (m.ev(x.e, env) for x in n.args)
                w = a if isinstance(a, SimdV) else b
                if not isinstance(w, SimdV):
                    raise Ask(line, "select of two numbers")
                xs, ys = (q.items if isinstance(q, SimdV) else [m.conv(q, w.t, line)] * k for q in (a, b))
                return SimdV([x if c else y for c, x, y in zip(v.items, xs, ys)], w.t)
            return None
        if name == "sum":                                         # the tree of 6.1
            if v.t in INTS:
                return Int(self.total(v.items, "u64" if v.t == "u64" else "int", line), "u64" if v.t == "u64" else "int")
            l, w = [x.v for x in v.items], k // 2
            while w:
                l = [fround(l[j] + l[j + w], v.t) for j in range(w)]
                w //= 2
            return Flt(l[0], v.t)
        if name in ("reduce_min", "reduce_max"):
            r = v.items[0]
            for x in v.items[1:]:
                r = self.minmax(name[7:], r, x, line)
            return m.conv(r, v.t, line)
        if name == "store":
            a = n.args[0].e
            if a.k != "mut":
                raise Reject("E0fix", a.line, a.col, "write mut in front of the argument")
            p = m.place(a.place, env)
            m.need_mut(p, a)
            xs = p.get()
            i = self.num_arg(n, 1, env)
            if i < 0 or i + k > len(xs.items):
                raise Trap(10, line, "%d..%d is outside 0..%d" % (i, i + k, len(xs.items)))
            for j, x in enumerate(v.items):
                self.index_set(xs, [Int(i + j, "int")], x, line)
            return UNIT
        if name == "shuffle":
            b = m.ev(n.args[0].e, env)
            ix = [x.v for x in m.own(n.args[1].e, env, ("run", "int")).items]
            both = v.items + b.items
            if any(not 0 <= i < len(both) for i in ix):
                raise Reject("E0", line, n.col, "a lane outside of both vectors")
            return SimdV([both[i] for i in ix], v.t)
        if name == "table":
            ix = m.ev(n.args[0].e, env)
            return SimdV([v.items[i.v] if i.v < k else Int(0, "u8") for i in ix.items], "u8")
        if name == "widen":
            t = {"u8": "u16", "i8": "i16", "u16": "u32", "i16": "i32", "u32": "u64", "i32": "int", "f32": "f64", "f16": "f32"}.get(v.t)
            if t is None:
                raise Ask(line, "widen of %s" % v.t)
            xs = [m.conv(x, t, line) if t in FLOATS else Int(x.v, t) for x in v.items]
            return TupV([SimdV(xs[:k // 2], t), SimdV(xs[k // 2:], t)])
        if v.items and name in self.number_methods(v.items[0]):
            return self.lanes(v, name, n, env)
        return None

    def narrow_sat(self, a, b, line):
        t = {"i16": "i8", "u16": "u8", "i32": "i16", "u32": "u16", "int": "i32", "u64": "u32"}.get(a.t)
        if t is None:
            raise Ask(line, "narrow_sat of %s" % a.t)
        return SimdV([Int(sat(x.v, t), t) for x in a.items + b.items], t)
