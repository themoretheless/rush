"""The canonical grammar of Rush 2, from spec/01-syntax.md section 1.2. Part of the reference model of the tests.

Foreign spellings (1.4) are not read here: a test with `fixed` lines is checked in its canonical form.
Places where the specification is silent but a program needs an answer are collected in `asks`.
"""
from lexer import Ask, Reject, clean, lex

ASSIGN = {"=", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>=", "+%=", "-%=", "*%=", "+|=", "-|=", "*|="}
CMP = {"==", "!=", "<", "<=", ">", ">="}
LEVELS = [("??",), ("|",), ("^",), ("&",), ("<<", ">>"), ("+", "-", "+%", "-%", "+|", "-|"), ("*", "/", "%", "*%", "*|")]
# 1.1 rule 3: signs that only stand in the middle; the last four only with a blank behind them
MIDDLE = ASSIGN | CMP | {".", "??", "&&", "||", "+", "/", "%", "+%", "-%", "*%", "+|", "-|", "*|", "<<", ">>", "^", "..", "..=", "->", "=>"}
BLANKED = {"-", "*", "&", "|"}
CLAUSES = {"where", "uses", "noalloc", "notrap", "total", "requires", "ensures", "decreases"}


class N:
    """A node of the tree."""

    def __init__(self, k, t, **kw):
        self.k, self.line, self.col = k, t.line if t else 0, t.col if t else 0
        self.__dict__.update(kw)

    def __repr__(self):
        return "%s@%d(%s)" % (self.k, self.line, ", ".join("%s=%r" % (a, b) for a, b in self.__dict__.items()
                                                           if a not in ("k", "line", "col")))


class Parser:
    def __init__(self, text, line=1, col=1, toks=None):
        self.t = toks if toks is not None else lex(text, line, col)
        self.i = 0
        self.asks = []
        self.text = text

    # ---- tokens
    @property
    def tok(self):
        return self.t[self.i]

    def peek(self, n=1):
        return self.t[min(self.i + n, len(self.t) - 1)]

    def op(self, *vs):
        return self.tok.k == "op" and self.tok.v in vs

    def kw(self, *vs):
        return self.tok.k == "kw" and self.tok.v in vs

    def word(self, *vs):
        return self.tok.k == "name" and self.tok.v in vs

    def next(self):
        t = self.tok
        if t.k != "end":
            self.i += 1
        return t

    def fail(self, msg, t=None):
        t = t or self.tok
        raise Reject("E01", t.line, t.col, msg)

    def eat(self, v):
        if self.tok.k in ("op", "kw") and self.tok.v == v:
            return self.next()
        return None

    def eatw(self, v):
        return self.next() if self.word(v) else None

    def need(self, v):
        t = self.eat(v)
        if not t:
            self.fail("%r expected, found %r" % (v, self.tok.v))
        return t

    def name(self):
        if self.tok.k != "name":
            self.fail("a name is expected, found %r" % (self.tok.v,))
        return self.next().v

    def label_of(self):
        """WORD ':' in front of a field, an argument or a pattern: words of the language are names there."""
        if self.tok.k in ("name", "kw") and self.peek().k == "op" and self.peek().v == ":":
            nm = self.next().v
            self.next()
            return nm
        return None

    def ask(self, msg, t=None):
        self.asks.append(((t or self.tok).line, msg))

    def gt(self):
        """Closes a list of types; splits >> and >=."""
        t = self.tok
        if t.k == "op" and t.v in (">", ">>", ">=", ">>="):
            if t.v == ">":
                return self.next()
            t.v = t.v[1:]
            t.col += 1
            return t
        self.fail("'>' expected")

    # ---- file
    def file(self):
        items, stmts, uses = [], [], None
        if self.word("uses"):
            self.next()
            uses = self.effects()
        while self.tok.k != "end":
            if self.op(";"):
                self.next()
                continue
            it = self.item()
            if it is not None:
                items.append(it)
            else:
                stmts.append(self.stmt())
                self.end_stmt()
        return N("file", self.t[0], items=items, stmts=stmts, uses=uses)

    def end_stmt(self):
        if self.op(";"):
            while self.op(";"):
                self.next()
            return
        if self.tok.k == "end" or self.op("}") or self.tok.nl:
            return
        self.fail("the statement should end here, found %r" % (self.tok.v,))

    def is_item(self):
        t, u = self.tok, self.peek()
        if t.k == "op" and t.v == "@":
            return True
        if t.k == "kw" and t.v in ("fn", "struct", "enum", "trait", "impl", "const", "static", "pub"):
            return True
        if t.k == "name":
            if t.v in ("test", "bench") and u.k == "str":
                return True
            if t.v == "type" and u.k == "name":
                return True
            if t.v == "use" and u.k == "name" and not u.nl:
                return True
            if t.v in ("lemma", "prove", "extern", "trusted") and u.k == "kw" and u.v == "fn":
                return True
        return False

    def attrs(self):
        out = []
        while self.op("@"):
            a = self.next()
            nm = self.name()
            args = []
            if self.op("(") and not self.tok.sp:
                args = self.args()
            out.append((nm, args, a.line))
        return out

    def item(self, inside=None):
        if not self.is_item():
            return None
        doc = self.tok.doc
        d = self.item1(inside)
        d.doc = doc
        return d

    def item1(self, inside):
        attrs, flags = self.attrs(), set()
        if self.eat("pub"):
            flags.add("pub")
        while self.word("lemma", "prove", "extern", "trusted"):
            flags.add(self.next().v)
        t = self.tok
        if self.kw("fn"):
            return self.fn(attrs, flags, inside)
        if self.kw("struct"):
            return self.struct(attrs)
        if self.kw("enum"):
            return self.enum(attrs)
        if self.kw("trait"):
            return self.trait()
        if self.kw("impl"):
            return self.impl()
        if self.kw("const", "static"):
            k = self.next().v
            nm = self.name()
            ty = self.type() if self.eat(":") else None
            self.need("=")
            e = self.expr()
            self.end_stmt()
            return N(k, t, name=nm, ty=ty, value=e, attrs=attrs)
        if self.word("type"):
            self.next()
            nm = self.name()
            g = self.generics()
            self.need("=")
            ty = self.type()
            self.end_stmt()
            return N("alias", t, name=nm, gens=g, ty=ty)
        if self.word("test", "bench"):
            k = self.next().v
            nm = self.next().v
            ps = []
            if self.kw("for"):
                self.next()
                while True:
                    p = self.tok
                    pn = self.name()
                    self.need(":")
                    ps.append(N("param", p, name=pn, ty=self.type(), mut=False, default=None))
                    if not self.eat(","):
                        break
            cl, flags = self.clauses(set())
            return N(k, t, name=nm, params=ps, clauses=cl, body=self.block())
        if self.word("use"):
            self.next()
            path = [self.name()]
            while self.eat("."):
                if self.op("{"):
                    self.next()
                    names = []
                    while not self.op("}"):
                        names.append(self.name())
                        if not self.eat(","):
                            break
                    self.need("}")
                    self.end_stmt()
                    return N("use", t, path=path, names=names, alias=None)
                path.append(self.name())
            al = self.name() if self.eat("as") else None
            self.end_stmt()
            return N("use", t, path=path, names=None, alias=al)
        self.fail("a declaration is expected")

    def generics(self):
        g = []
        if self.op("<"):
            self.next()
            while not self.op(">", ">>", ">="):
                t = self.tok
                nm = self.name()
                bs = []
                if self.eat(":"):
                    bs.append(self.base())
                    while self.eat("+"):
                        bs.append(self.base())
                g.append(N("gen", t, name=nm, bounds=bs, isint=nm[0].islower(), default=self.type() if self.eat("=") else None))
                if not self.eat(","):
                    break
            self.gt()
        return g

    def fn(self, attrs, flags, inside=None):
        t = self.need("fn")
        nm = self.next().v if self.tok.k == "kw" else self.name()
        g = self.generics()
        self.need("(")
        ps, slf = [], None
        while not self.op(")"):
            p, at = self.tok, self.attrs()
            mut = bool(self.eat("mut"))
            if self.kw("self"):
                self.next()
                slf = "mut" if mut else "read"
            else:
                pn = self.name()
                self.need(":")
                ty = self.type()
                d = self.expr() if self.eat("=") else None
                ps.append(N("param", p, name=pn, ty=ty, default=d, mut=mut, attrs=at, doc=p.doc))
            if not self.eat(","):
                break
        self.need(")")
        ret = None
        if self.eat("->"):
            ret = self.type(nores=True)
        if self.op("!"):
            b = self.next()
            err = None
            if not self.op("{") and not (self.tok.k == "name" and self.tok.v in CLAUSES) and not self.tok.nl:
                err = self.type()
            ret = N("tres", b, ok=ret if ret is not None else N("ttup", b, items=[]), err=err)
        cl, flags = self.clauses(flags)
        body = None
        if self.op("{"):
            body = self.block()
        elif inside != "trait" and "extern" not in flags:
            self.fail("a function needs a body")
        else:
            self.end_stmt()
        return N("fn", t, name=nm, gens=g, params=ps, slf=slf, ret=ret, clauses=cl, body=body, flags=flags, attrs=attrs)

    def label(self):
        """(NAME ':')? in front of the condition of a clause."""
        if self.tok.k == "name" and self.peek().k == "op" and self.peek().v == ":" and self.tok.v not in ("forall", "exists"):
            nm = self.name()
            self.next()
            return nm
        return None

    def clauses(self, flags):
        cl = []
        while True:
            c = self.tok
            if self.word("noalloc", "notrap", "total"):
                self.next()
                flags = flags | {c.v}
            elif self.word("where"):
                self.next()
                while True:
                    ty = self.type()
                    self.need(":")
                    bs = [self.base()]
                    while self.eat("+"):
                        bs.append(self.base())
                    cl.append(N("where", c, ty=ty, bounds=bs))
                    if not self.eat(","):
                        break
                    if self.op("{"):
                        break
            elif self.word("uses"):
                self.next()
                cl.append(N("uses", c, effects=self.effects()))
            elif self.word("requires", "ensures"):
                self.next()
                label = self.label()
                cl.append(N(c.v, c, label=label, e=self.expr()))
            elif self.word("decreases"):
                self.next()
                es = [self.expr()]
                while self.eat(","):
                    es.append(self.expr())
                cl.append(N("decreases", c, es=es))
            else:
                return cl, flags

    def effects(self):
        """effect ,*  with effect = path ('(' expr,* ')')? | 'none'."""
        eff = []
        while True:
            path = [self.next().v]
            while self.eat("."):
                path.append(self.next().v)
            args = self.args() if self.op("(") else None
            eff.append((".".join(str(x) for x in path), args))
            if not self.eat(","):
                return eff

    def fields_paren(self):
        """(NAME ':')? type ,*  in parentheses."""
        fs = []
        self.need("(")
        while not self.op(")"):
            t = self.tok
            nm = self.label_of()
            fs.append(N("field", t, name=nm, ty=self.type(), default=None))
            if not self.eat(","):
                if not self.op(")") and not self.tok.nla:
                    self.fail("',' or ')' expected")
        self.need(")")
        return fs

    def struct(self, attrs):
        t = self.next()
        nm = self.name()
        g = self.generics()
        if self.op("("):
            fs = self.fields_paren()
            self.end_stmt()
            return N("struct", t, name=nm, gens=g, fields=fs, tuple=True, invs=[], fns=[], attrs=attrs)
        self.need("{")
        fs, invs, fns = [], [], []
        while not self.op("}"):
            if self.eat(",") or self.eat(";"):
                continue
            c = self.tok
            if self.word("invariant") and not (self.peek().k == "op" and self.peek().v == ":"):
                self.next()
                label = self.label()
                invs.append(N("invariant", c, label=label, e=self.expr()))
            elif self.is_item() and not self.op("@") and not (self.kw("pub") and self.peek().k == "name"):
                fns.append(self.item("struct"))
            else:
                at = self.attrs()
                self.eat("pub")
                fnm = self.label_of()
                if fnm is None:
                    self.name()
                    self.need(":")
                ty = self.type()
                d = self.expr() if self.eat("=") else None
                fs.append(N("field", c, name=fnm, ty=ty, default=d, attrs=at, doc=c.doc))
            if not (self.op(",", ";", "}") or self.tok.nl):
                self.fail("',' or a line end expected after a field")
        self.need("}")
        return N("struct", t, name=nm, gens=g, fields=fs, tuple=False, invs=invs, fns=fns, attrs=attrs)

    def enum(self, attrs):
        t = self.next()
        nm = self.name()
        g = self.generics()
        rep = self.type() if self.eat(":") else None
        self.need("{")
        vs, fns = [], []
        while not self.op("}"):
            if self.eat(",") or self.eat(";"):
                continue
            c = self.tok
            at = self.attrs()
            if self.is_item():
                fns.append(self.item("enum"))
                self.ask("a function inside of an enum body", c)
                continue
            vn = self.name()
            fs = self.fields_paren() if self.op("(") else []
            num = self.expr() if self.eat("=") else None
            vs.append(N("variant", c, name=vn, fields=fs, num=num, attrs=at, doc=c.doc))
            if not (self.op(",", ";", "}") or self.tok.nl):
                self.fail("',' or a line end expected after a variant")
        self.need("}")
        return N("enum", t, name=nm, gens=g, rep=rep, variants=vs, fns=fns, attrs=attrs)

    def trait(self):
        t = self.next()
        nm = self.name()
        g = self.generics()
        parents = []
        if self.eat(":"):
            parents.append(self.base())
            while self.eat("+"):
                parents.append(self.base())
        self.need("{")
        fns, types, consts = [], [], []
        while not self.op("}"):
            if self.eat(",") or self.eat(";"):
                continue
            c = self.tok
            if self.word("type"):
                self.next()
                tn = self.name()
                bs = []
                if self.eat(":"):
                    bs.append(self.base())
                types.append(N("atype", c, name=tn, bounds=bs))
                self.end_stmt()
            elif self.kw("const"):
                self.next()
                cn = self.name()
                self.need(":")
                ty = self.type()
                consts.append(N("aconst", c, name=cn, ty=ty, value=self.expr() if self.eat("=") else None))
                self.end_stmt()
            else:
                f = self.item("trait")
                if f is None or f.k != "fn":
                    self.fail("a trait holds functions, types and constants", c)
                fns.append(f)
        self.need("}")
        return N("trait", t, name=nm, gens=g, parents=parents, fns=fns, types=types, consts=consts)

    def impl(self):
        t = self.next()
        g = self.generics()
        a = self.type()
        tr = None
        if self.kw("for"):
            self.next()
            tr = a
            a = self.type()
        wh = []
        if self.word("where"):
            c = self.next()
            while True:
                ty = self.type()
                self.need(":")
                bs = [self.base()]
                while self.eat("+"):
                    bs.append(self.base())
                wh.append(N("where", c, ty=ty, bounds=bs))
                if not self.eat(","):
                    break
                if self.op("{"):
                    break
        self.need("{")
        fns, types, consts = [], {}, {}
        while not self.op("}"):
            if self.eat(",") or self.eat(";"):
                continue
            c = self.tok
            if self.word("type"):
                self.next()
                tn = self.name()
                self.need("=")
                types[tn] = self.type()
                self.end_stmt()
            else:
                f = self.item("impl")
                if f is None:
                    self.fail("an impl holds functions, types and constants", c)
                if f.k == "const":
                    consts[f.name] = f
                elif f.k == "fn":
                    fns.append(f)
                else:
                    self.fail("an impl holds functions, types and constants", c)
        self.need("}")
        return N("impl", t, gens=g, trait=tr, ty=a, where=wh, fns=fns, types=types, consts=consts)

    # ---- types
    def type(self, nores=False):
        t = self.tok
        b = self.base()
        while self.op("?", "??") and not self.tok.nl:
            if self.tok.v == "??":
                b = N("topt", t, ty=N("topt", t, ty=b))
            else:
                b = N("topt", t, ty=b)
            self.next()
        if not nores and self.op("!"):
            self.next()
            err = None
            if self.tok.k in ("name", "kw") or self.op("(", "["):
                if not self.tok.nl and not (self.tok.k == "kw" and self.tok.v not in ("Self", "fn", "mut")):
                    err = self.type()
            b = N("tres", t, ok=b, err=err)
        return b

    def base(self):
        t = self.tok
        if self.eat("("):
            items = []
            while not self.op(")"):
                items.append(self.type())
                if not self.eat(","):
                    break
            self.need(")")
            return items[0] if len(items) == 1 else N("ttup", t, items=items)
        if self.eat("["):
            el = self.type()
            if self.eat(";"):
                n = self.expr()
                self.need("]")
                return N("tarr", t, el=el, n=n)
            self.need("]")
            return N("trun", t, el=el)
        if self.eat("mut"):
            return N("tmut", t, ty=self.base())
        if self.eat("Self"):
            path = ["Self"]
            while self.op(".") and self.peek().k == "name":
                self.next()
                path.append(self.name())
            return N("tname", t, path=path, args=[])
        if self.kw("fn"):
            return self.fntype(False)
        if self.word("dyn"):
            self.next()
            if self.kw("fn"):
                return self.fntype(True)
            return N("tdyn", t, ty=self.base())
        path = [self.name()]
        while self.op(".") and self.peek().k == "name":
            self.next()
            path.append(self.name())
        args = []
        if self.op("<") and not self.tok.sp:
            self.next()
            while not self.op(">", ">>", ">="):
                if self.op("[") and (path[-1] == "Tensor" or self.dims_ahead()):
                    args.append(self.dims())
                elif self.word("_") and (path[-1] == "Tensor" and args or self.peek().v == ">"):       # Tensor<T, _>: a shape that the compiler computes (6.4)
                    args.append(N("tdims", self.next(), dims=None))
                elif self.tok.k == "int":
                    args.append(N("tnum", self.tok, v=self.next().v))
                else:
                    args.append(self.type())
                if not self.eat(","):
                    break
            self.gt()
        return N("tname", t, path=path, args=args)

    def dims(self):
        """[d, _, …]: the shape in the arguments of a type"""
        d = self.next()
        dims = []
        while not self.op("]"):
            if self.word("_"):
                dims.append(None)
                self.next()
            else:
                dims.append(self.expr())
            if not self.eat(","):
                break
        self.need("]")
        return N("tdims", d, dims=dims)

    def dims_ahead(self):
        """[1], [_, d], [n, k] in the arguments of a type other than Tensor: a shape and not the type of a run"""
        a, b = self.peek(1), self.peek(2)
        return a.k == "int" or a.v == "_" or b.v == ","

    def fntype(self, dyn):
        t = self.need("fn")
        self.need("(")
        ps = []
        while not self.op(")"):
            ps.append(self.type())
            if not self.eat(","):
                break
        self.need(")")
        r = self.type() if self.eat("->") else None
        if r is None and self.op("!"):
            b = self.next()
            err = None
            if (self.tok.k in ("name", "kw") or self.op("(", "[")) and not self.tok.nl:
                err = self.type()
            r = N("tres", b, ok=N("ttup", b, items=[]), err=err)
        return N("tfn", t, params=ps, ret=r, dyn=dyn)

    # ---- statements
    def block(self):
        old, self.head = self.head, False
        try:
            return self.block1()
        finally:
            self.head = old

    def block1(self):
        t = self.need("{")
        stmts = []
        while not self.op("}"):
            if self.tok.k == "end":
                self.fail("'}' is missing", t)
            if self.op(";"):
                self.next()
                continue
            if self.kw("fn"):                                     # a function whose name is visible in this body only
                stmts.append(self.fn([], set()))
                self.end_stmt()
                continue
            if self.kw("struct", "enum", "trait", "impl"):
                self.fail("a declaration inside of a function body")
            stmts.append(self.stmt())
            self.end_stmt()
        self.need("}")
        return N("block", t, stmts=stmts)

    def loop_clauses(self):
        inv, dec = [], []
        while True:
            c = self.tok
            if self.word("invariant"):
                self.next()
                label = self.label()
                inv.append(N("invariant", c, label=label, e=self.expr()))
            elif self.word("decreases"):
                self.next()
                dec.append(self.expr())
                while self.eat(","):
                    dec.append(self.expr())
            else:
                return inv, dec

    def par_follows(self):
        """`par` begins a parallel statement when `for`, `let` or `( ... ) for|let` follows."""
        j = self.i + 1
        if self.t[j].k == "op" and self.t[j].v == "(":
            d = 0
            while self.t[j].k != "end":
                if self.t[j].k == "op" and self.t[j].v in "([{":
                    d += 1
                if self.t[j].k == "op" and self.t[j].v in ")]}":
                    d -= 1
                    if d == 0:
                        break
                j += 1
            j += 1
        return self.t[min(j, len(self.t) - 1)].k == "kw" and self.t[j].v in ("for", "let")

    def stmt(self):
        t = self.tok
        if self.kw("let", "mut"):
            return self.let()
        if self.word("par") and self.par_follows():
            self.next()
            args = self.args() if self.op("(") else []
            if self.kw("let"):
                s = self.let()
                s.par = args
                return s
            s = self.for_()
            s.par = args
            return s
        if self.word("strict") and self.peek().k == "kw" and self.peek().v == "for":
            self.next()
            s = self.for_()
            s.strict = True
            return s
        if t.k == "name" and self.peek().k == "op" and self.peek().v == ":" and \
                (self.peek(2).k == "kw" and self.peek(2).v in ("for", "while", "loop") or self.peek(2).k == "name" and self.peek(2).v == "strict"):
            label = self.name()
            self.next()
            s = self.stmt()
            s.label = label
            return s
        if self.kw("for"):
            return self.for_()
        if self.kw("while"):
            self.next()
            c = self.in_head(self.cond)
            inv, dec = self.loop_clauses()
            return N("while", t, cond=c, inv=inv, dec=dec, body=self.block(), label=None)
        if self.kw("loop"):
            return self.binary(self.loop())
        if self.word("defer") and not self.peek().nl and (self.peek().k in ("name", "kw") or self.peek().k == "op" and self.peek().v == "{"):
            self.next()
            e = self.block() if self.op("{") else self.simple()
            if e.k == "do" and e.e.k == "call" and e.e.f.k == "field" and e.e.f.name == "close":
                raise Reject("E0fix", t.line, t.col, "resources close by themselves")
            self.fail("there is no defer; write it at the end of the block", t)
        if self.kw("const"):
            self.fail("const inside of a function is written let")
        if self.word("assert") and not (self.peek().k == "op" and self.peek().v in ASSIGN | {".", ")", ",", "}"}):
            self.next()
            c = self.expr()
            exh = False
            if self.word("by"):
                self.next()
                if self.name() != "exhaust":
                    self.fail("'exhaust' expected")
                exh = True
            m = self.expr() if self.eat(",") else None
            return N("assert", t, cond=c, msg=m, exhaust=exh)
        return self.simple()

    def simple(self):
        """An expression, or an assignment."""
        t = self.tok
        e = self.expr()
        if self.tok.k == "op" and self.tok.v in ASSIGN:
            o = self.next()
            v = self.expr()
            return N("assign", t, place=e, op=o.v, value=v, opline=o.line)
        return N("do", t, e=e) if e.k not in ("return", "break", "continue") else e

    def let(self):
        t = self.next()
        if t.v == "let" and self.tok.k == "name" and self.peek().k == "op" and self.peek().v == "[" and not self.peek().nl:
            nm = self.name()
            self.next()
            idx = []
            while not self.op("]"):
                c = self.tok
                xn = self.name()
                r = self.range() if self.eat("in") else None
                idx.append(N("tidx", c, name=xn, range=r))
                if not self.eat(","):
                    break
            self.need("]")
            self.need("=")
            return N("tlet", t, name=nm, idx=idx, value=self.expr(), par=None)
        p = self.pattern()
        if t.v == "mut":
            if p.k == "pname":
                p.mut = True
            else:
                self.all_mut(p)
        ty = self.type() if self.eat(":") else None
        v = els = None
        if self.eat("="):
            v = self.expr()
            if self.eat("else"):
                els = self.block()
        return N("let", t, pat=p, ty=ty, value=v, els=els, mut=t.v == "mut")

    def all_mut(self, p):
        if p.k == "pname":
            p.mut = True
        for x in (getattr(p, "items", []) or []) + (getattr(p, "front", []) or []) + (getattr(p, "back", []) or []):
            self.all_mut(x[1] if isinstance(x, tuple) else x)

    def for_(self):
        t = self.need("for")
        p = self.pattern()
        self.need("in")
        e = self.in_head(self.range)
        inv, dec = self.loop_clauses()
        return N("for", t, pat=p, seq=e, inv=inv, dec=dec, body=self.block(), label=None, par=None, strict=False)

    def loop(self):
        t = self.need("loop")
        inv, dec = self.loop_clauses()
        return N("loop", t, body=self.block(), label=None, inv=inv, dec=dec)

    def cond(self):
        """let conditions and ordinary ones joined by &&; a node `cond` with parts, or a plain expression."""
        t = self.tok
        parts = [self.condpart()]
        while self.op("&&"):
            self.next()
            parts.append(self.condpart())
        if self.op("||") and any(p.k == "letcond" for p in parts):
            raise Reject("E0342", self.tok.line, self.tok.col, "a condition with let is joined by && only")
        if len(parts) == 1 and parts[0].k != "letcond":
            return parts[0]
        return N("cond", t, parts=parts)

    def condpart(self):
        t = self.tok
        if self.eat("let"):
            p = self.pattern_alt()
            self.need("=")
            return N("letcond", t, pat=p, value=self.cmp())
        return self.or_(True)

    # ---- expressions, loose to tight
    def goes_on(self):
        """May an operator on a new line continue the expression?"""
        t = self.tok
        if not t.nl:
            return True
        if t.k == "op":
            return t.v in MIDDLE or t.v in BLANKED and self.peek().sp
        return t.k == "kw" and t.v in ("else", "as", "is")

    def expr(self):
        if self.op("|", "||"):
            return self.closure()
        return self.or_(False)

    def range(self):
        return self.expr()

    def or_(self, incond):
        a = self.and_(incond)
        while self.op("||") and self.goes_on():
            o = self.next()
            a = N("bin", o, op="||", a=a, b=self.and_(incond))
        return a

    def and_(self, incond):
        a = self.cmp()
        while self.op("&&") and self.goes_on():
            if incond and self.peek().k == "kw" and self.peek().v == "let":
                break
            o = self.next()
            a = N("bin", o, op="&&", a=a, b=self.cmp())
        return a

    def cmp(self):
        a = self.rng()
        ops, items = [], [a]
        while self.goes_on():
            if self.tok.k == "op" and self.tok.v in CMP:
                o = self.next()
                ops.append(o)
                items.append(self.rng())
            elif self.kw("is"):
                o = self.next()
                p = self.pattern_alt()
                if ops:
                    self.ask("`is` inside of a chain of comparisons", o)
                e = N("is", o, e=items[-1], pat=p)
                items[-1] = e
            else:
                break
        if not ops:
            return items[0]
        if len(ops) == 1:
            return N("bin", ops[0], op=ops[0].v, a=items[0], b=items[1])
        return N("chain", ops[0], items=items, ops=[o.v for o in ops], lines=[o.line for o in ops])

    def rng(self):
        if self.op("..", "..="):
            o = self.next()
            return N("range", o, a=None, b=self.level(0), incl=o.v == "..=")
        a = self.level(0)
        if self.op("..", "..="):
            o = self.next()
            b = None
            if not (self.op("]", ")", ",", "{", "}") or self.tok.nl or self.tok.k == "end"):
                b = self.level(0)
            return N("range", o, a=a, b=b, incl=o.v == "..=")
        return a

    def level(self, l):
        if l == len(LEVELS):
            return self.as_()
        a = self.level(l + 1)
        while self.tok.k == "op" and self.tok.v in LEVELS[l] and self.goes_on():
            o = self.next()
            a = N("bin", o, op=o.v, a=a, b=self.level(l + 1))
        return a

    def binary(self, first):
        """Goes on with an expression whose first operand is already read (a block-like one)."""
        return first

    def as_(self):
        a = self.prefix()
        while self.kw("as") and self.goes_on():
            o = self.next()
            a = N("as", o, e=a, ty=self.type())
        return a

    def prefix(self):
        t = self.tok
        if self.op("-", "!", "~"):
            self.next()
            return N("un", t, op=t.v, e=self.prefix())
        if self.kw("mut"):
            self.next()
            return N("mut", t, place=self.prefix())
        return self.postfix(self.primary())

    def args(self):
        old, self.head = self.head, False
        try:
            return self.args1()
        finally:
            self.head = old

    def args1(self):
        out = []
        self.need("(")
        while not self.op(")"):
            t = self.tok
            if self.op(".."):
                self.next()
                out.append(N("arg", t, name=None, e=self.expr(), spread=True))
            else:
                nm = self.label_of()
                e = self.expr()
                if self.tok.k == "op" and self.tok.v in ASSIGN:
                    self.fail("an assignment is a statement, not a value")
                out.append(N("arg", t, name=nm, e=e, spread=False))
            if not self.eat(","):
                if not self.op(")") and not self.tok.nla:
                    self.fail("',' or ')' expected")
        self.need(")")
        return out

    def try_types(self):
        """'<' type,* '>' in front of '(' or '.'; None and nothing read when it is a comparison."""
        save = self.i
        vals = [(t, t.v, t.col) for t in self.t[self.i:self.i + 200]]
        try:
            self.next()
            args = []
            while not self.op(">", ">>", ">="):
                if self.tok.k == "int":
                    args.append(N("tnum", self.tok, v=self.next().v))
                elif self.op("[") and self.t[save - 1].v == "Tensor":
                    self.i = save
                    b = Parser("", toks=self.t)
                    b.i = save - 1
                    ty = b.base()
                    self.i = b.i
                    if self.op("(", "."):
                        return ty.args
                    raise Reject("E01", 0, 0, "")
                elif self.op("[") and self.dims_ahead():                  # x.to_tensor<[_, _]>(), w.view<q4_k, [_, _]>()
                    args.append(self.dims())
                else:
                    args.append(self.type())
                if not self.eat(","):
                    break
            self.gt()
            if not self.op("(", ".") or self.tok.nl:
                raise Reject("E01", 0, 0, "")
            return args
        except Reject:
            for t, v, c in vals:
                t.v, t.col = v, c
            self.i = save
            return None

    def postfix(self, e):
        while True:
            t = self.tok
            if self.op(".") :
                self.next()
                if self.tok.k == "int":
                    e = N("tupat", t, e=e, i=self.next().v)
                elif self.tok.k in ("name", "kw"):
                    n = self.next()
                    e = N("field", n, e=e, name=n.v)
                else:
                    self.fail("a name is expected behind the point")
            elif self.op("?") and not t.nl:
                self.next()
                e = N("try", t, e=e)
            elif t.nl:
                return e
            elif self.op("("):
                e = N("call", t, f=e, args=self.args())
            elif self.op("["):
                self.next()
                idx, head, self.head = [], self.head, False
                while not self.op("]"):
                    c = self.tok
                    if c.k == "name" and self.peek().k == "kw" and self.peek().v == "in":       # sum[k in a..b](…)
                        nm = self.name()
                        self.next()
                        idx.append(N("tidx", c, name=nm, range=self.range()))
                    elif self.op("^"):
                        self.next()
                        x = N("fromend", c, e=self.level(5))
                        if self.op("..", "..="):
                            o = self.next()
                            b = None if self.op("]", ",") else self.fromend_or()
                            x = N("range", o, a=x, b=b, incl=o.v == "..=")
                        idx.append(x)
                    elif self.op("..", "..="):
                        o = self.next()
                        b = None if self.op("]", ",") else self.fromend_or()
                        idx.append(N("range", o, a=None, b=b, incl=o.v == "..="))
                    else:
                        a = self.level(0)
                        if self.op("..", "..="):
                            o = self.next()
                            b = None if self.op("]", ",") else self.fromend_or()
                            a = N("range", o, a=a, b=b, incl=o.v == "..=")
                        idx.append(a)
                    if not self.eat(","):
                        break
                self.head = head
                self.need("]")
                e = N("index", t, e=e, idx=idx)
            elif self.op("<") and not t.sp and e.k in ("name", "field"):
                ts = self.try_types()
                if ts is None:
                    return e
                e = N("inst", t, e=e, types=ts)
            else:
                return e

    def fromend_or(self):
        if self.op("^"):
            c = self.next()
            return N("fromend", c, e=self.level(5))
        return self.level(0)

    def closure(self):
        t = self.next()
        ps = []
        if t.v == "|":
            while not self.op("|"):
                p = self.pattern()
                ty = self.type() if self.eat(":") else None
                ps.append((p, ty))
                if not self.eat(","):
                    break
            self.need("|")
        if self.eat("->"):
            ty = self.type()
            return N("closure", t, params=ps, body=N("wanted", t, e=self.block(), ty=ty))
        if self.op("{") and not self.map_follows():
            body = self.block()
        else:
            body = self.simple()
            if body.k == "do":
                body = body.e
        return N("closure", t, params=ps, body=body)

    def primary(self):
        t = self.tok
        if t.k in ("int", "float", "char", "str", "bytes"):
            self.next()
            return N(t.k, t, v=t.v)
        if t.k == "fstr":
            self.next()
            parts = []
            for p in t.v:
                if p[0] == "text":
                    parts.append(p)
                else:
                    sub = Parser(p[1], p[2], p[3])
                    e = sub.expr()
                    if sub.tok.k != "end":
                        sub.fail("the expression inside of the text should end here")
                    self.asks += sub.asks
                    parts.append(("expr", e, p[1].strip(), p[4], p[5]))
            return N("fstr", t, parts=parts)
        if t.k == "kw":
            if t.v in ("true", "false"):
                self.next()
                return N("bool", t, v=t.v == "true")
            if t.v in ("self", "Self"):
                self.next()
                return N("name", t, name=t.v)
            if t.v == "if":
                return self.if_()
            if t.v == "match":
                return self.match()
            if t.v == "loop":
                return self.loop()
            if t.v in ("return", "break", "continue"):
                self.next()
                label = None
                if t.v != "return" and self.tok.k == "name" and not self.tok.nl and self.label_known(self.tok.v):
                    label = self.name()
                v = None
                if t.v != "continue" and label is None and not (self.tok.nl or self.tok.k == "end" or self.op("}", ")", "]", ",", ";") or self.kw("else")):
                    v = self.expr()
                return N(t.v, t, label=label, e=v)
            self.fail("%r does not begin an expression" % t.v)
        if t.k == "name" and t.v == "None":
            self.next()
            return N("none", t)
        if t.k == "name":
            u = self.peek()
            br = u.k == "op" and u.v == "{"
            if t.v in ("attempt", "region") and br:
                self.next()
                return N(t.v, t, body=self.block())
            if t.v == "scope" and (br or u.k == "op" and u.v == "(" and self.brace_after_paren()):
                self.next()
                a = self.args() if self.op("(") else []
                return N("scope", t, args=a, body=self.block())
            if t.v == "spawn" and not u.nl and (u.k in ("name", "int", "str", "fstr") or u.k == "op" and u.v in ("{", "(", "|", "||")
                                                or u.k == "kw" and u.v in ("self", "if", "match", "loop")):
                self.next()
                return N("spawn", t, e=self.expr())
            if t.v in ("forall", "exists") and u.k == "name":
                self.next()
                vs = []
                while True:
                    nm = self.name()
                    if self.eat("in"):
                        vs.append((nm, self.rng(), None))
                    else:
                        self.need(":")
                        vs.append((nm, None, self.type()))
                    if not self.eat(","):
                        break
                self.need(":")
                return N("quant", t, all=t.v == "forall", vars=vs, e=self.expr())
            self.next()
            return N("name", t, name=t.v)
        if self.eat("("):
            items, head, self.head = [], self.head, False
            while not self.op(")"):
                items.append(self.expr())
                if self.tok.k == "op" and self.tok.v in ASSIGN:
                    self.fail("an assignment is a statement, not a value")
                if not self.eat(","):
                    break
            self.head = head
            self.need(")")
            if not items:
                return N("unit", t)
            return N("paren", t, e=items[0]) if len(items) == 1 else N("tuple", t, items=items)
        if self.eat("["):
            items, head, self.head = [], self.head, False
            while not self.op("]"):
                items.append(self.expr())
                if len(items) == 1 and self.eat(";"):
                    n = self.expr()
                    self.head = head
                    self.need("]")
                    return N("repeat", t, e=items[0], n=n)
                if not self.eat(","):
                    if not self.op("]") and not self.tok.nla:
                        self.fail("',' or ']' expected")
            self.head = head
            self.need("]")
            return N("list", t, items=items)
        if self.op("{") and self.head:
            self.fail("in the head of if, while, for and match a { opens the body")
        if self.op("{"):
            return self.map_literal() if self.map_follows() else self.block()
        if self.op("|", "||"):
            return self.closure()
        if self.op("?"):
            self.next()
            nm = self.name() if self.tok.k == "name" and not self.tok.sp else None
            return N("hole", t, name=nm)
        self.fail("an expression is expected, found %r" % (t.v if t.k != "end" else "the end of the text",))

    head = False

    def in_head(self, f):
        """The head of if, while, for and match: a `{` opens the body (1.4)."""
        old, self.head = self.head, True
        try:
            return f()
        finally:
            self.head = old

    def map_follows(self):
        u, w = self.peek(), self.peek(2)
        if u.k == "op" and u.v == "-":
            u, w = w, self.peek(3)
        return (u.k in ("int", "float", "char", "str", "bytes", "fstr") or u.k == "kw" and u.v in ("true", "false")) and w.k == "op" and w.v == ":"

    def map_literal(self):
        t = self.need("{")
        ps = []
        while not self.op("}"):
            a = self.expr()
            self.need(":")
            ps.append((a, self.expr()))
            if not self.eat(","):
                if not self.op("}") and not self.tok.nl:
                    self.fail("',' or '}' expected")
        self.need("}")
        return N("map", t, pairs=ps)

    def brace_after_paren(self):
        j, d = self.i + 1, 0
        while self.t[j].k != "end":
            if self.t[j].k == "op" and self.t[j].v in "([{":
                d += 1
            if self.t[j].k == "op" and self.t[j].v in ")]}":
                d -= 1
                if d == 0:
                    return self.t[j + 1].k == "op" and self.t[j + 1].v == "{"
            j += 1
        return False

    def label_known(self, nm):
        """A name behind break or continue is a label when a loop with this label stands before it."""
        for j in range(self.i):
            if self.t[j].k == "name" and self.t[j].v == nm and self.t[j + 1].k == "op" and self.t[j + 1].v == ":" and \
                    (self.t[j + 2].k == "kw" and self.t[j + 2].v in ("for", "while", "loop") or self.t[j + 2].v == "strict"):
                return True
        return False

    def if_(self):
        t = self.need("if")
        const = bool(self.eat("const"))
        c = self.in_head(self.cond)
        a = self.block()
        b = None
        if self.eat("else"):
            b = self.if_() if self.kw("if") else self.block()
        return N("if", t, cond=c, a=a, b=b, const=const)

    def match(self):
        t = self.need("match")
        e = self.in_head(self.expr)
        self.need("{")
        arms = []
        while not self.op("}"):
            if self.eat(",") or self.eat(";"):
                continue
            c = self.tok
            p = self.pattern_alt()
            g = None
            if self.kw("if"):
                self.next()
                g = self.expr()
            self.need("=>")
            if self.op("{") and not self.map_follows():
                b = self.block()
            else:
                b = self.simple()
                if b.k == "do":
                    b = b.e
            arms.append(N("arm", c, pat=p, guard=g, body=b))
            if not (self.op(",", "}", ";") or self.tok.nl or b.k == "block"):
                self.fail("',' or a line end expected after an arm")
        self.need("}")
        return N("match", t, e=e, arms=arms)

    # ---- patterns
    def pattern_alt(self):
        t = self.tok
        ps = [self.pattern()]
        while self.op("|"):
            self.next()
            ps.append(self.pattern())
        return ps[0] if len(ps) == 1 else N("por", t, items=ps)

    def plit(self):
        t = self.tok
        if self.op("-"):
            self.next()
            if self.tok.k not in ("int", "float"):
                self.fail("a number is expected behind the minus")
            n = self.next()
            return N(n.k, t, v=-n.v)
        if t.k in ("int", "float", "char", "str"):
            self.next()
            return N(t.k, t, v=t.v)
        if self.kw("true", "false"):
            self.next()
            return N("bool", t, v=t.v == "true")
        if self.word("None"):
            self.next()
            return N("none", t)
        return None

    def pattern(self):
        t = self.tok
        if self.op("..", "..="):
            o = self.next()
            h = self.plit()
            if h is None:
                self.fail("a number is expected behind %s" % o.v)
            return N("prange", t, a=None, b=h, incl=o.v == "..=")
        l = self.plit()
        if l is not None:
            if self.op("..", "..="):
                o = self.next()
                h = self.plit()
                if h is None and o.v == "..=":
                    self.fail("a number is expected behind ..=")
                return N("prange", t, a=l, b=h, incl=o.v == "..=")
            return N("plit", t, e=l)
        if self.eat("mut"):
            return N("pname", t, name=self.name(), mut=True, sub=None)
        if self.eat("("):
            items = []
            while not self.op(")"):
                items.append(self.pattern_alt())
                if not self.eat(","):
                    break
            self.need(")")
            return items[0] if len(items) == 1 else N("ptup", t, items=items)
        if self.eat("["):
            front, back, rest, dots = [], [], None, False
            while not self.op("]"):
                if self.op(".."):
                    self.next()
                    dots = True
                    if self.tok.k == "name":
                        rest = self.name()
                else:
                    (back if dots else front).append(self.pattern_alt())
                if not self.eat(","):
                    break
            self.need("]")
            return N("prun", t, front=front, back=back, dots=dots, rest=rest)
        if self.word("_"):
            self.next()
            return N("pwild", t)
        if self.kw("Self"):
            self.next()
            path = ["Self"]
        else:
            path = [self.name()]
        while self.op(".") and self.peek().k == "name":
            self.next()
            path.append(self.name())
        if self.op("(") and not self.tok.nl:
            self.next()
            items, dots = [], False
            while not self.op(")"):
                if self.op("..") and self.peek().k == "op" and self.peek().v in (")", ","):
                    self.next()
                    dots = True
                else:
                    nm = self.label_of()
                    items.append((nm, self.pattern_alt()))
                if not self.eat(","):
                    break
            self.need(")")
            return N("pctor", t, path=path, items=items, dots=dots)
        if len(path) > 1:
            return N("pctor", t, path=path, items=None, dots=False)
        if self.eat("@"):
            return N("pname", t, name=path[0], mut=False, sub=self.pattern())
        return N("pname", t, name=path[0], mut=False, sub=None)


def parse(text):
    clean(text)
    p = Parser(text)
    f = p.file()
    f.asks = p.asks
    return f
