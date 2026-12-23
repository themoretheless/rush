# Parser for Rush 2, written from spec/01-syntax.md (sections 1.1 and 1.2).
# Where a program leaves the literal grammar, the parser records an event and goes on, so one run lists everything.
# Events: (line, key, text). Keys starting with G are places where the grammar of 1.2 has no rule for what was written.
import re

HARD = set("fn let mut const static struct enum trait impl if else match for in while loop break continue "
           "return true false None self Self pub as is defer".split())

OPS3 = ['..=', '<<=', '>>=', '===', '!==']
OPS2 = ['->', '=>', '==', '!=', '<=', '>=', '&&', '||', '??', '..', '+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=',
        '<<', '>>', '+%', '-%', '*%', '+|', '-|', '*|', '::']
OPS1 = list('+-*/%<>=!~&|^.,:;?@(){}[]')

# rule (c) of 1.1: a line that begins with one of these continues the line above
CONT = {'.', '?', 'else', '&&', '||', '??', '|', '+', '/', '%', '==', '!=', '<', '>', '=', 'as', 'is', '->',
        'requires', 'ensures', 'uses', 'invariant', 'decreases', 'where'}
CLAUSES = {'where', 'uses', 'noalloc', 'notrap', 'total', 'requires', 'ensures', 'decreases'}


class Tok:
    __slots__ = ('k', 't', 'v', 'line', 'col', 'nl')

    def __init__(self, k, t, v, line, col, nl):
        self.k, self.t, self.v, self.line, self.col, self.nl = k, t, v, line, col, nl

    def __repr__(self):
        return f'{self.k}:{self.t!r}@{self.line}:{self.col}'


LIB = False


class SyntaxErr(Exception):
    def __init__(self, line, col, msg):
        super().__init__(f'{line}:{col}: {msg}')
        self.line = line


ESC = {'n': '\n', 't': '\t', 'r': '\r', '0': '\0', '\\': '\\', '"': '"', "'": "'"}


class Lexer:
    def __init__(self, src, events, line0=1):
        self.s, self.ev, self.line0 = src, events, line0

    def esc(self, i):
        s = self.s
        c = s[i]
        if c in ESC:
            return ESC[c], i + 1
        if c == 'x':
            return chr(int(s[i + 1:i + 3], 16)), i + 3
        if c == 'u':
            j = s.index('}', i)
            return chr(int(s[i + 2:j], 16)), j + 1
        raise SyntaxErr(self.line0, 0, f'unknown escape \\{c}')

    def run(self):
        s, n = self.s, len(self.s)
        i, line, ls = 0, self.line0, 0
        out, stack = [], []
        nl = True
        while i < n:
            c = s[i]
            if c == '\n':
                # rule (a): no line end inside ( ) and [ ]; read as "the innermost open bracket"
                if not (stack and stack[-1] in '(['):
                    nl = True
                i += 1
                line += 1
                ls = i
                continue
            if c in ' \t\r':
                i += 1
                continue
            if s.startswith('//', i):
                while i < n and s[i] != '\n':
                    i += 1
                continue
            if s.startswith('/*', i):
                d = 1
                i += 2
                while d:
                    if s.startswith('/*', i):
                        d += 1
                        i += 2
                    elif s.startswith('*/', i):
                        d -= 1
                        i += 2
                    else:
                        if s[i] == '\n':
                            line += 1
                            ls = i + 1
                        i += 1
                continue
            col = i - ls + 1
            start = i
            if s.startswith('f"""', i) or s.startswith('"""', i):
                isf = c == 'f'
                j = s.index('"""', i + (4 if isf else 3))
                body = s[i + (4 if isf else 3):j]
                if isf:
                    parts = []
                    for ln in body.split('\n'):
                        ps, _ = self.fstring(0, line) if False else Lexer(ln.replace('"', '\\"') + '"', self.ev, line).fstring(0, line)
                        parts += ps + ['\n']
                    out.append(Tok('fstr', 'f3', parts, line, col, nl))
                else:
                    out.append(Tok('str', 's3', body, line, col, nl))
                line += body.count('\n')
                i = j + 3
                nl = False
                continue
            if s.startswith('f"', i):
                parts, i = self.fstring(i + 2, line)
                out.append(Tok('fstr', s[start:i], parts, line, col, nl))
                nl = False
                continue
            if s.startswith('b"', i) or s.startswith('r"', i):
                raw = c == 'r'
                j = i + 2
                buf = ''
                while s[j] != '"':
                    if s[j] == '\\' and not raw:
                        x, j = self.esc(j + 1)
                        buf += x
                    else:
                        buf += s[j]
                        j += 1
                out.append(Tok('bytes' if c == 'b' else 'str', s[start:j + 1], buf, line, col, nl))
                i = j + 1
                nl = False
                continue
            if c.isalpha() or c == '_':
                j = i
                while j < n and (s[j].isalnum() or s[j] == '_'):
                    j += 1
                w = s[i:j]
                out.append(Tok('kw' if w in HARD else 'name', w, w, line, col, nl))
                i = j
                nl = False
                continue
            if c.isdigit():
                after_dot = out and out[-1].t == '.' and out[-1].k == 'op'
                m = re.compile(r'0x[0-9a-fA-F_]+|0b[01_]+|0o[0-7_]+').match(s, i)
                if m:
                    out.append(Tok('int', m.group(), int(m.group().replace('_', ''), 0), line, col, nl))
                elif after_dot:
                    m = re.compile(r'[0-9]+').match(s, i)
                    out.append(Tok('int', m.group(), int(m.group()), line, col, nl))
                else:
                    m = re.compile(r'[0-9][0-9_]*(\.[0-9][0-9_]*)?([eE][+-]?[0-9]+)?').match(s, i)
                    t = m.group().replace('_', '')
                    if m.group(1) or m.group(2):
                        out.append(Tok('float', m.group(), float(t), line, col, nl))
                    else:
                        out.append(Tok('int', m.group(), int(t), line, col, nl))
                i = m.end()
                nl = False
                continue
            if c == '"':
                j = i + 1
                buf = ''
                while True:
                    if j >= n or s[j] == '\n':
                        raise SyntaxErr(line, col, 'string without end')
                    if s[j] == '"':
                        break
                    if s[j] == '\\':
                        x, j = self.esc(j + 1)
                        buf += x
                    else:
                        buf += s[j]
                        j += 1
                out.append(Tok('str', s[start:j + 1], buf, line, col, nl))
                i = j + 1
                nl = False
                continue
            if c == "'":
                if s[i + 1] == '\\':
                    x, j = self.esc(i + 2)
                else:
                    x, j = s[i + 1], i + 2
                if s[j] != "'":
                    raise SyntaxErr(line, col, 'char literal without end')
                out.append(Tok('char', s[start:j + 1], x, line, col, nl))
                i = j + 1
                nl = False
                continue
            for lst, w in ((OPS3, 3), (OPS2, 2), (OPS1, 1)):
                if s[i:i + w] in lst:
                    t = s[i:i + w]
                    break
            else:
                raise SyntaxErr(line, col, f'unknown character {c!r}')
            if t in '([{' and len(t) == 1:
                stack.append(t)
            elif t in ')]}' and len(t) == 1:
                if stack:
                    stack.pop()
            out.append(Tok('op', t, t, line, col, nl))
            i += len(t)
            nl = False
        out.append(Tok('eof', '<end>', None, line, 0, True))
        return out

    def fstring(self, i, line):
        """Reads after f\" and returns (parts, index after the closing quote). A quote inside { } opens a nested text."""
        s, n = self.s, len(self.s)
        parts, buf = [], ''
        while True:
            if i >= n or s[i] == '\n':
                raise SyntaxErr(line, 0, 'f-string without end')
            c = s[i]
            if c == '"':
                break
            if c == '\\':
                x, i = self.esc(i + 1)
                buf += x
                continue
            if s.startswith('{{', i) or s.startswith('}}', i):
                buf += c
                i += 2
                continue
            if c == '{':
                if buf:
                    parts.append(buf)
                    buf = ''
                j, depth, colon, nested = i + 1, 0, -1, False
                while True:
                    d = s[j]
                    if d == '"':
                        nested = True
                        j += 1
                        while s[j] != '"':
                            j += 2 if s[j] == '\\' else 1
                    elif d == "'" and s[j + 2:j + 3] == "'":
                        j += 2
                    elif d in '([{':
                        depth += 1
                    elif d in ')]':
                        depth -= 1
                    elif d == '}':
                        if depth == 0:
                            break
                        depth -= 1
                    elif d == ':' and depth == 0 and colon < 0:
                        colon = j
                    j += 1
                if nested:
                    self.ev.append((line, 'G-fquote', 'quotes inside { } of an f-string: 1.1 does not say whether they nest'))
                text = s[i + 1:colon if colon >= 0 else j]
                spec = s[colon + 1:j] if colon >= 0 else ''
                echo = False
                if text.endswith('=') and not text.endswith('=='):
                    echo, text = True, text[:-1]
                p = Parser(text, self.ev, line)
                e = p.expr()
                if p.t.k != 'eof':
                    raise SyntaxErr(line, 0, f'after the value in f-string: {p.t.t!r}')
                parts.append((e, spec, text if echo else None))
                i = j + 1
                continue
            buf += c
            i += 1
        if buf:
            parts.append(buf)
        return parts, i + 1


class N:
    """Node: kind, line, and named parts"""

    def __init__(self, k, line, **kw):
        self.k, self.line = k, line
        self.__dict__.update(kw)

    def __repr__(self):
        return f"{self.k}({', '.join(f'{a}={b!r}' for a, b in self.__dict__.items() if a not in ('k', 'line'))})"


BIN = [
    {'||'}, {'&&'}, {'==', '!=', '<', '<=', '>', '>=', 'is'}, {'..', '..='}, {'??'}, {'|'}, {'^'}, {'&'}, {'<<', '>>'},
    {'+', '-', '+%', '-%', '+|', '-|'}, {'*', '/', '%', '*%', '*|'}, {'as'},
]
ASSIGN = {'=', '+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=', '<<=', '>>='}


class Parser:
    def __init__(self, src, events=None, line0=1):
        self.ev = events if events is not None else []
        self.toks = Lexer(src, self.ev, line0).run()
        self.i = 0
        self.head = 0       # inside the head of if, while, for, match

    @property
    def t(self):
        return self.toks[self.i]

    def peek(self, d=1):
        return self.toks[min(self.i + d, len(self.toks) - 1)]

    def note(self, key, text, line=None):
        self.ev.append((line or self.t.line, key, text))

    def err(self, msg):
        raise SyntaxErr(self.t.line, self.t.col, f'{msg}, found {self.t.t!r}')

    def at(self, *ts):
        return self.t.t in ts and self.t.k in ('op', 'kw', 'name')

    def take(self, t):
        if self.at(t):
            self.i += 1
            return True
        return False

    def need(self, t):
        if not self.take(t):
            if t == '>' and self.t.t in ('>>', '>=', '>>='):      # split a closing >> of two generic lists
                tk = self.t
                self.toks[self.i] = Tok('op', tk.t[1:], tk.t[1:], tk.line, tk.col + 1, False)
                return
            self.err(f'expected {t!r}')

    def name(self):
        if self.t.k != 'name':
            self.err('expected a name')
        self.i += 1
        return self.toks[self.i - 1].t

    # ---- declarations
    def file(self):
        items, stmts = [], []
        if self.t.t == 'uses' and self.t.k == 'name' and self.peek().k == 'name':       # the places of a file or cell, 5.1
            self.clauses()
            self.end_of_stmt()
        while self.t.k != 'eof':
            if self.take(';'):
                continue
            it = self.item()
            if it is not None:
                items.append(it)
            else:
                stmts.append(self.stmt())
                self.end_of_stmt()
        return items, stmts

    def item(self):
        save = self.i
        attrs = []
        while self.at('@'):
            self.i += 1
            a = self.name()
            args = self.args() if self.at('(') and not self.t.nl else []
            attrs.append((a, args))
        pub = self.take('pub')
        t = self.t
        nx = self.peek()
        if t.t == 'prove' and nx.t == 'fn':
            self.i += 1
        if t.t == 'lemma' and nx.t == 'fn':
            self.i += 1
        if self.at('fn'):
            return self.fn()
        if t.t == 'struct':
            return self.struct()
        if t.t == 'enum':
            return self.enum()
        if t.t == 'trait':
            return self.trait()
        if t.t == 'impl':
            return self.impl()
        if t.t in ('const', 'static'):
            self.i += 1
            nm = self.name()
            ty = self.type() if self.take(':') else None
            if ty is not None and not self.take('='): return N(t.t, t.line, name=nm, type=ty, value=None)      # a declaration of the library without its value
            if ty is None: self.need('=')
            return N(t.t, t.line, name=nm, type=ty, value=self.expr())
        if t.t == 'type' and nx.k == 'name':
            self.i += 1
            nm = self.name()
            g = self.generics()
            self.need('=')
            return N('alias', t.line, name=nm, gens=g, type=self.type())
        if t.t in ('test', 'bench') and nx.k == 'str':
            self.i += 2
            ps = []
            if self.take('for'):
                while not self.at('{'):
                    ps.append(self.param())
                    if not self.take(','):
                        break
            return N(t.t, t.line, name=nx.v, params=ps, body=self.block())
        if t.t == 'use' and nx.k == 'name':
            self.i += 1
            p = [self.name()]
            while self.take('.'):
                if self.take('{'):
                    while not self.take('}'):
                        self.name()
                        self.take(',')
                    break
                p.append(self.name())
            if self.take('as'):
                self.name()
            return N('use', t.line, path=p)
        self.i = save
        if attrs or pub:
            self.err('expected a declaration')
        return None

    def generics(self):
        g = []; self.gd = {}
        if self.at('<') and not self.t.nl:
            self.i += 1
            while not self.at('>'):
                nm = self.name()
                b = []
                if self.take(':'):
                    b.append(self.type_base())
                    while self.take('+'):
                        b.append(self.type_base())
                if self.take('='):
                    self.gd[nm] = self.type()
                g.append((nm, b))
                if not self.take(','):
                    break
            self.need('>')
        return g

    def param(self):
        t = self.t
        mut = self.take('mut')
        if self.take('self'):
            return N('param', t.line, name='self', mut=mut, type=None, default=None)
        nm = self.name()
        self.need(':')
        ty = self.type()
        d = self.expr() if self.take('=') else None
        return N('param', t.line, name=nm, mut=mut, type=ty, default=d)

    def fn(self, trait=False):
        t = self.t
        self.need('fn')
        nm = self.name()
        g = self.generics()
        gd = self.gd
        self.need('(')
        ps = []
        while not self.at(')'):
            ps.append(self.param())
            if not self.take(','):
                break
        self.need(')')
        ret = None
        if self.take('->'):
            ret = self.type()
        elif self.take('!'):
            e = self.type() if self.type_start() and self.t.t not in CLAUSES else None
            ret = N('res', t.line, a=N('unit', t.line), e=e)
        cl = self.clauses()
        body = None
        if self.at('{'):
            body = self.block()
        elif not trait and not LIB:
            self.err('expected a body')
        return N('fn', t.line, name=nm, gens=g, gd=gd, params=ps, ret=ret, clauses=cl, body=body)

    def clauses(self):
        cl = []
        while self.t.t in CLAUSES and self.t.k == 'name':
            t = self.t
            self.i += 1
            if t.t in ('noalloc', 'notrap', 'total'):
                cl.append((t.t, None))
            elif t.t == 'uses':
                es = [self.expr()]
                while self.take(','):
                    es.append(self.expr())
                cl.append((t.t, es))
            elif t.t == 'where':
                while True:
                    a = self.type()
                    self.need(':')
                    cl.append((t.t, (a, self.type())))
                    if not self.take(','):
                        break
            else:
                if self.t.k == 'name' and self.peek().t == ':':
                    self.i += 2
                self.head += 1
                e = self.expr()
                self.head -= 1
                cl.append((t.t, e))
        return cl

    def fields(self, close):
        fs = []
        while not self.at(close):
            if self.at('fn') or self.at('invariant'):
                if self.at('fn'):
                    fs.append(self.fn())
                else:
                    self.i += 1
                    fs.append(N('inv', self.t.line, value=self.expr()))
                self.take(',')
                continue
            line = self.t.line
            self.take('pub')
            nm = self.name()
            self.need(':')
            ty = self.type()
            d = self.expr() if self.take('=') else None
            fs.append(N('field', line, name=nm, type=ty, default=d))
            if not self.take(',') and not self.t.nl and not self.at(close):
                self.err('expected , or a line end between fields')
        self.need(close)
        return fs

    def struct(self):
        t = self.t
        self.i += 1
        nm = self.name()
        g = self.generics()
        if LIB and not self.at('(', '{'):
            fs = []
        elif self.take('('):
            fs = []
            while not self.at(')'):
                fs.append(N('field', t.line, name=str(len(fs)), type=self.type(), default=None))
                if not self.take(','):
                    break
            self.need(')')
        else:
            self.need('{')
            fs = self.fields('}')
        return N('struct', t.line, name=nm, gens=g, fields=[f for f in fs if f.k == 'field'],
                 fns=[f for f in fs if f.k == 'fn'])

    def enum(self):
        t = self.t
        self.i += 1
        nm = self.name()
        g = self.generics()
        if self.take(':'):
            self.type()
        self.need('{')
        vs = []
        while not self.at('}'):
            v = self.name()
            fs = []
            if self.take('('):
                while not self.at(')'):
                    fn = None
                    if self.t.k == 'name' and self.peek().t == ':':
                        fn = self.name()
                        self.i += 1
                    fs.append((fn, self.type()))
                    if not self.take(','):
                        break
                self.need(')')
            if self.take('='):
                self.expr()
            vs.append((v, fs))
            if not self.take(',') and not self.t.nl and not self.at('}'):
                self.err('expected , or a line end between variants')
        self.need('}')
        return N('enum', t.line, name=nm, gens=g, variants=vs)

    def trait(self):
        t = self.t
        self.i += 1
        nm = self.name()
        g = self.generics()
        if self.take(':'):
            self.type_base()
        self.need('{')
        fs = []
        while not self.at('}'):
            if self.at('type', 'const'):
                self.i += 1
                self.name()
                if self.take(':'):
                    self.type()
            else:
                fs.append(self.fn(trait=True))
            self.take(';')
        self.need('}')
        return N('trait', t.line, name=nm, gens=g, fns=fs)

    def impl(self):
        t = self.t
        self.i += 1
        g = self.generics()
        ty = self.type()
        tr = None
        if self.take('for'):
            tr, ty = ty, self.type()
        if self.at('where'):
            self.clauses()
        self.need('{')
        fs = []
        while not self.at('}'):
            if self.at('type', 'const'):
                self.i += 1
                self.name()
                if self.take(':'):
                    self.type()
                self.need('=')
                self.expr()
            else:
                fs.append(self.fn())
            self.take(';')
        self.need('}')
        return N('impl', t.line, gens=g, trait=tr, type=ty, fns=fs)

    # ---- types
    def type_start(self):
        return (self.t.k == 'name' or self.at('[', '(', 'fn', 'mut', 'Self')) and not self.t.nl

    def type(self):
        t = self.t
        ty = self.type_base()
        while self.at('?') and not self.t.nl:
            self.i += 1
            ty = N('opt', t.line, a=ty)
        if self.at('!') and not self.t.nl:
            self.i += 1
            e = self.type() if self.type_start() and self.t.t not in CLAUSES else None
            ty = N('res', t.line, a=ty, e=e)
        return ty

    def type_base(self):
        t = self.t
        if self.take('mut'):
            return N('mutt', t.line, a=self.type_base())
        if self.take('Self'):
            return N('ty', t.line, name='Self', args=[])
        if self.take('['):
            a = self.type()
            n = None
            if self.take(';'):
                n = self.expr()
            self.need(']')
            return N('run', t.line, a=a, n=n)
        if self.take('('):
            ts = []
            while not self.at(')'):
                ts.append(self.type())
                if not self.take(','):
                    break
            self.need(')')
            return N('unit', t.line) if not ts else N('tupt', t.line, items=ts)
        if self.take('fn'):
            self.need('(')
            ts = []
            while not self.at(')'):
                ts.append(self.type())
                if not self.take(','):
                    break
            self.need(')')
            r = self.type() if self.take('->') else None
            return N('fnt', t.line, params=ts, ret=r)
        if self.at('dyn'):
            self.i += 1
            return N('dynt', t.line, a=self.type_base())
        nm = self.name()
        while self.at('.') and self.peek().k == 'name':
            self.i += 1
            nm += '.' + self.name()
        args = []
        if self.at('<') and not self.t.nl:
            self.i += 1
            while not self.at('>') and not self.t.t.startswith('>'):
                if self.t.k in ('int',):
                    args.append(self.expr())
                elif nm == 'Tensor' and self.at('['):
                    self.i += 1
                    dims = []
                    while not self.at(']'):
                        if self.at('_'):
                            dims.append('_')
                            self.i += 1
                        else:
                            d0 = self.expr()
                            dims.append(getattr(d0, 'v', '_'))
                        if not self.take(','):
                            break
                    self.need(']')
                    args.append(dims)
                else:
                    args.append(self.type())
                if not self.take(','):
                    break
            self.need('>')
        return N('ty', t.line, name=nm, args=args)

    # ---- statements
    def block(self):
        t = self.t
        self.need('{')
        h, self.head = self.head, 0
        st, last = [], None
        while self.at('requires', 'ensures', 'decreases', 'invariant') and self.peek().t not in ('.', '=', '(', '['):      # 1.4: moved in front of the brace
            self.clauses()
        while not self.at('}'):
            if self.t.k == 'eof':
                self.err('expected }')
            if self.take(';'):
                continue
            s = self.stmt()
            st.append(s)
            if not self.at('}'):
                self.end_of_stmt()
        self.need('}')
        self.head = h
        if st and st[-1].k == 'expr':
            last = st.pop().value
        return N('block', t.line, stmts=st, value=last)

    def end_of_stmt(self):
        if self.at(';'):
            self.i += 1
            return
        if self.t.nl or self.t.k == 'eof' or self.at('}'):
            return
        # a statement that ends with } may be followed on the same line
        if self.toks[self.i - 1].t == '}':
            return
        self.err('expected the end of the statement')

    def stmt(self):
        t = self.t
        if self.at('let', 'mut'):
            if t.t == 'let' and self.peek().k == 'name' and self.peek(2).t == '[':
                self.i += 1
                nm = self.name()
                self.i += 1
                ix = []
                while not self.at(']'):
                    nmx = self.name()
                    ix.append((nmx, self.expr() if self.take('in') else None))
                    if not self.take(','):
                        break
                self.need(']')
                self.need('=')
                return N('tlet', t.line, name=nm, index=ix, value=self.expr())
            self.i += 1
            p = self.pattern()
            ty = self.type() if self.take(':') else None
            v = els = None
            if self.take('='):
                v = self.expr()
                if self.take('else'):
                    els = self.block()
            return N('let', t.line, mut=t.t == 'mut', pat=p, type=ty, value=v, els=els)
        if t.k == 'name' and self.peek().t == ':' and self.peek(2).t in ('for', 'while', 'loop'):
            self.i += 2
            s = self.stmt()
            s.label = t.t
            return s
        if t.t == 'par' and self.peek().t in ('for', '(', 'let'):
            self.i += 1
            if self.at('('):
                self.args()
            s = self.stmt()
            s.par = True
            return s
        if self.at('for'):
            self.i += 1
            p = self.pattern()
            self.need('in')
            self.head += 1
            e = self.expr()
            self.head -= 1
            self.loop_clauses()
            return N('for', t.line, pat=p, seq=e, body=self.block(), label=None)
        if self.at('while'):
            self.i += 1
            c = self.cond()
            self.loop_clauses()
            return N('while', t.line, cond=c, body=self.block(), label=None)
        if self.at('break', 'continue', 'return'):
            return self.jump()
        if self.at('defer'):
            self.i += 1
            return N('defer', t.line, value=self.expr())
        if t.t == 'assert' and not (self.peek().t in ('=', '.', '+=')):
            self.i += 1
            c = self.expr()
            m = self.expr() if self.take(',') else None
            if self.at('by') and self.peek().t == 'exhaust':
                self.i += 2
            return N('assert', t.line, cond=c, msg=m)
        e = self.expr()
        if self.t.t in ASSIGN and self.t.k == 'op':
            op = self.t.t
            self.i += 1
            v = self.expr()
            return N('assign', t.line, place=e, op=op, value=v)
        return N('expr', t.line, value=e)

    def jump(self):
        t = self.t
        self.i += 1
        if t.t == 'return':
            v = None if self.stop() else self.expr()
            return N('return', t.line, value=v)
        lab = v = None
        if not self.stop():
            if self.t.k == 'name' and (self.peek().nl or self.peek().t in ('}', ',', ')')):
                lab = self.name()       # 'break x': label or value, the grammar does not separate them
            elif t.t == 'break':
                v = self.expr()
        return N(t.t, t.line, label=lab, value=v)

    def stop(self):
        return self.t.nl or self.t.k == 'eof' or self.at('}', ')', ']', ',', ';', 'else')

    def loop_clauses(self):
        while self.at('invariant', 'decreases'):
            self.i += 1
            self.head += 1
            if self.t.k == 'name' and self.peek().t == ':':
                self.i += 2
            self.expr()
            while self.take(','):
                self.expr()
            self.head -= 1

    def cond(self):
        self.head += 1
        parts = []
        while True:
            t = self.t
            if self.take('let'):
                p = self.pattern()
                self.need('=')
                parts.append(N('letc', t.line, pat=p, value=self.binary(2)))
            else:
                parts.append(self.binary(2) if self.has_let_after() else self.expr())
            if not self.take('&&'):
                break
        self.head -= 1
        return parts

    def has_let_after(self):
        d, j = 0, self.i
        while True:
            t = self.toks[j]
            if t.k == 'eof':
                return False
            if t.t in ('(', '[') and t.k == 'op':
                d += 1
            elif t.t in (')', ']') and t.k == 'op':
                d -= 1
            elif t.t == '{' and d == 0 and t.k == 'op':
                return False
            elif t.t == '&&' and d == 0 and self.toks[j + 1].t == 'let':
                return True
            j += 1

    # ---- expressions
    def expr(self):
        if self.at('|', '||'):
            return self.closure()
        return self.binary(0)

    def closure(self):
        t = self.t
        ps = []
        if not self.take('||'):
            self.need('|')
            while not self.at('|'):
                p = self.pattern(noalt=True)
                ty = self.type() if self.take(':') else None
                ps.append((p, ty))
                if not self.take(','):
                    break
            self.need('|')
        if self.at('{'):
            b = self.block()
        else:
            b = self.expr()
            if self.t.t in ASSIGN and self.t.k == 'op':
                self.note('G-assign', 'an assignment as the body of a closure: 1.2 allows expr or block', t.line)
                op = self.t.t
                self.i += 1
                b = N('block', t.line, stmts=[N('assign', t.line, place=b, op=op, value=self.expr())], value=None)
        return N('closure', t.line, params=ps, body=b)

    def binop_here(self, level):
        t = self.t
        if t.t not in BIN[level] or t.k not in ('op', 'kw'):
            return False
        if t.nl and t.t not in CONT:        # a new line begins with - * & ..: not a continuation
            return False
        return True

    def binary(self, level):
        if level == len(BIN):
            return self.prefix()
        if level == 3:      # range, one operator, open ends
            if self.at('..', '..='):
                t = self.t
                self.i += 1
                hi = None if self.stop() or self.at('{') else self.binary(4)
                return N('range', t.line, lo=None, hi=hi, incl=t.t == '..=')
            a = self.binary(4)
            if self.at('..', '..=') and not self.t.nl:
                t = self.t
                self.i += 1
                hi = None if self.stop() or self.at('{') else self.binary(4)
                return N('range', t.line, lo=a, hi=hi, incl=t.t == '..=')
            return a
        a = self.binary(level + 1)
        while self.binop_here(level):
            t = self.t
            self.i += 1
            if t.t == 'as':
                a = N('as', t.line, value=a, type=self.type())
                continue
            if t.t == 'is':
                a = N('is', t.line, value=a, pat=self.pattern())
                continue
            b = self.operand_right(level + 1, t)
            a = N('bin', t.line, op=t.t, a=a, b=b)
        return a

    def operand_right(self, level, op):
        if self.at('return', 'break', 'continue'):
            self.note('G-jump', f"`{self.t.t}` as a value after `{op.t}`: 1.2 has it only as a statement")
            return self.jump()
        if self.at('|') and op.t != '|':
            return self.closure()
        return self.binary(level)

    def prefix(self):
        t = self.t
        if self.at('-', '!', '~'):
            self.i += 1
            return N('un', t.line, op=t.t, a=self.prefix())
        if self.at('mut'):
            self.i += 1
            return N('mutp', t.line, a=self.prefix())
        if self.at('^') and self.toks[self.i - 1].t in ('[', '..', ','):
            self.i += 1
            self.note('G-hat', '`^n` inside an index has no rule in 1.2', t.line)
            return N('fromend', t.line, a=self.prefix())
        return self.postfix(self.primary())

    def primary(self):
        t = self.t
        if t.k in ('int', 'float', 'str', 'char', 'bytes', 'fstr'):
            self.i += 1
            return N(t.k, t.line, v=t.v)
        if self.at('true', 'false'):
            self.i += 1
            return N('bool', t.line, v=t.t == 'true')
        if self.take('None'):
            return N('none', t.line)
        if self.take('self'):
            return N('name', t.line, v='self')
        if self.take('Self'):
            return N('name', t.line, v='Self')
        if self.at('('):
            self.i += 1
            es, comma = [], False
            while not self.at(')'):
                es.append(self.expr())
                comma = self.take(',')
                if not comma:
                    break
            self.need(')')
            if not es:
                return N('unitv', t.line)
            if len(es) == 1 and not comma:
                return N('paren', t.line, a=es[0])
            return N('tuple', t.line, items=es)
        if self.at('['):
            self.i += 1
            if self.take(']'):
                return N('array', t.line, items=[])
            a = self.expr()
            if self.take(';'):
                n = self.expr()
                self.need(']')
                return N('repeat', t.line, a=a, n=n)
            es = [a]
            while self.take(','):
                if self.at(']'):
                    break
                es.append(self.expr())
            self.need(']')
            return N('array', t.line, items=es)
        if self.at('{') and (self.peek().k in ('str', 'fstr', 'int', 'float', 'char') or self.peek().t in ('true', 'false')) and self.peek(2).t == ':':
            self.i += 1
            es = []
            while not self.at('}'):
                a = self.expr()
                self.need(':')
                es.append((a, self.expr()))
                if not self.take(',') and not self.t.nl:
                    break
            self.need('}')
            return N('map', t.line, items=es)
        if self.at('{'):
            return self.block()
        if self.at('if'):
            self.i += 1
            c = self.cond()
            a = self.block()
            b = None
            if self.take('else'):
                b = self.primary() if self.at('if') else self.block()
            return N('if', t.line, cond=c, a=a, b=b)
        if self.at('match'):
            return self.match()
        if self.at('loop'):
            self.i += 1
            self.loop_clauses()
            return N('loop', t.line, body=self.block(), label=None)
        if t.t in ('attempt', 'region', 'scope') and self.peek().t in ('{', '('):
            self.i += 1
            if self.at('('):
                self.args()
            return N(t.t, t.line, body=self.block())
        if t.t == 'spawn' and self.peek().k in ('name', 'op') and self.peek().t not in ('.', '=', ')', ','):
            self.i += 1
            return N('spawn', t.line, a=self.expr())
        if self.at('?'):
            self.i += 1
            if self.t.k == 'name' and not self.t.nl:
                self.i += 1
            return N('hole', t.line)
        if self.at('return', 'break', 'continue'):
            self.note('G-jump', f'`{t.t}` where a value is expected: 1.2 has it only as a statement')
            return self.jump()
        if t.k == 'name':
            if t.t in ('forall', 'exists') and self.peek().k == 'name':
                self.i += 1
                nm = self.name()
                self.need('in')
                r = self.expr()
                self.need(':')
                return N('quant', t.line, name=nm, range=r, body=self.expr())
            self.i += 1
            return N('name', t.line, v=t.t)
        self.err('expected a value')

    def match(self):
        t = self.t
        self.i += 1
        self.head += 1
        v = self.expr()
        self.head -= 1
        self.need('{')
        h, self.head = self.head, 0
        arms = []
        while not self.at('}'):
            line = self.t.line
            p = self.pattern()
            g = self.expr() if self.take('if') else None
            self.need('=>')
            if self.at('return', 'break', 'continue'):
                self.note('G-jump', f'`{self.t.t}` as the body of a match arm: 1.2 allows expr or block', line)
                b = self.jump()
            elif self.at('{'):
                b = self.block()
            elif self.at('for', 'while'):       # 1.4: gets its braces
                b = N('block', line, stmts=[self.stmt()], value=None)
            else:
                b = self.expr()
                if self.t.t in ASSIGN and self.t.k == 'op':
                    self.note('G-assign', 'an assignment as the body of a match arm: 1.2 allows expr or block', line)
                    op = self.t.t
                    self.i += 1
                    b = N('block', line, stmts=[N('assign', line, place=b, op=op, value=self.expr())], value=None)
            arms.append((p, g, b, line))
            if not self.take(',') and not self.t.nl and not self.at('}') and self.toks[self.i - 1].t != '}':
                self.err('expected , or a line end between arms')
        self.need('}')
        self.head = h
        return N('match', t.line, value=v, arms=arms)

    def args(self):
        self.need('(')
        h, self.head = self.head, 0
        a = []
        while not self.at(')'):
            t = self.t
            if self.take('..'):
                a.append(('..', self.expr()))
            elif self.t.k == 'name' and self.peek().t == ':' and self.peek().k == 'op':
                nm = self.name()
                self.i += 1
                a.append((nm, self.expr()))
            else:
                a.append((None, self.expr()))
            if not self.take(','):
                break
        self.need(')')
        self.head = h
        return a

    def generic_call(self):
        """'<' type,* '>' before '(' or '.'  Returns the types and moves on, or None and stays."""
        save, toks, nev = self.i, list(self.toks), len(self.ev)
        try:
            self.need('<')
            ts = []
            while not self.at('>'):
                if self.at('['):          # dimensions of a tensor: targs of draft C
                    k0 = self.i
                    try:
                        ts.append(self.type())
                    except SyntaxErr:
                        self.i = k0 + 1
                        dims = []
                        while not self.at(']'):
                            dims.append('_' if self.take('_') else getattr(self.expr(), 'v', '_'))
                            if not self.take(','):
                                break
                        self.need(']')
                        ts.append(dims)
                else:
                    ts.append(self.type())
                if not self.take(','):
                    break
            self.need('>')
            if self.at('(', '.') and not self.t.nl:
                return ts
        except SyntaxErr:
            pass
        self.i, self.toks = save, toks
        del self.ev[nev:]
        return None

    def postfix(self, e):
        while True:
            t = self.t
            if self.at('.'):
                self.i += 1
                if self.t.k == 'int':
                    e = N('tupat', t.line, a=e, i=self.t.v)
                    self.i += 1
                elif self.t.k in ('name', 'kw'):
                    e = N('field', t.line, a=e, name=self.t.t)
                    self.i += 1
                else:
                    self.err('expected a name after .')
                continue
            if self.at('?'):
                self.i += 1
                e = N('try', t.line, a=e)
                continue
            if t.nl:
                return e
            if self.at('('):
                e = N('call', t.line, f=e, args=self.args())
                continue
            if self.at('['):
                self.i += 1
                ix = []
                while not self.at(']'):
                    ix.append(self.expr())
                    if not self.take(','):
                        break
                self.need(']')
                e = N('index', t.line, a=e, ix=ix)
                continue
            if self.at('<') and e.k in ('name', 'field'):
                ts = self.generic_call()
                if ts is not None:
                    e = N('inst', t.line, a=e, types=ts)
                    continue
            if self.at('{') and e.k in ('name', 'field'):
                nm = e.v if e.k == 'name' else e.name
                if nm[:1].isupper() and self.head:
                    n1, n2 = self.peek(1), self.peek(2)
                    looks = n1.t in ('}', '..') or (n1.k == 'name' and n2.t in (':', ',', '}'))
                    self.note('H-brace', f'`{nm} {{` in the head of a condition: with the foreign form `S {{ a: 1 }}` accepted, '
                              f'the brace could open a structure ({"it even looks like one" if looks else "the next token decides"})')
                    return e
                if nm[:1].isupper() and not self.head:
                    n1, n2 = self.peek(1), self.peek(2)
                    if n1.t in ('}', '..') or (n1.k == 'name' and n2.t in (':', ',', '}')):
                        self.note('A-struct', '`S { a: 1 }` rewritten to `S(a: 1)`')
                        self.i += 1
                        a = []
                        while not self.at('}'):
                            if self.take('..'):
                                a.append(('..', self.expr()))
                            else:
                                k = self.name()
                                a.append((k, self.expr() if self.take(':') else N('name', t.line, v=k)))
                            if not self.take(','):
                                break
                        self.need('}')
                        e = N('call', t.line, f=e, args=a)
                        continue
            return e

    # ---- patterns
    def pattern(self, noalt=False):
        a = [self.pattern1()]
        while not noalt and self.at('|'):
            self.i += 1
            a.append(self.pattern1())
        return a[0] if len(a) == 1 else N('por', a[0].line, items=a)

    def pattern1(self):
        t = self.t
        if self.at('_'):
            self.i += 1
            return N('pwild', t.line)
        if self.at('mut'):
            self.i += 1
            return N('pbind', t.line, name=self.name(), sub=None, mut=True)
        if self.at('('):
            self.i += 1
            ps = []
            while not self.at(')'):
                ps.append(self.pattern())
                if not self.take(','):
                    break
            self.need(')')
            return N('ptuple', t.line, items=ps)
        if self.at('['):
            self.i += 1
            ps = []
            while not self.at(']'):
                if self.take('..'):
                    ps.append(N('prest', t.line, name=self.name() if self.t.k == 'name' else None))
                else:
                    ps.append(self.pattern())
                if not self.take(','):
                    break
            self.need(']')
            return N('prun', t.line, items=ps)
        if t.k in ('int', 'float', 'char', 'str') or self.at('-', 'true', 'false', 'None'):
            if self.at('-'):
                self.note('G-neg', 'a negative number in a pattern: `literal` has no sign in 1.1', t.line)
            v = self.prefix_lit()
            if self.at('..', '..='):
                op = self.t.t
                self.i += 1
                return N('prange', t.line, lo=v, hi=self.prefix_lit(), incl=op == '..=')
            return N('plit', t.line, v=v)
        if t.k == 'name' or self.at('Self'):
            self.i += 1
            path = [t.t]
            while self.at('.', '::') and self.peek().k == 'name':
                self.i += 1
                path.append(self.name())
            if self.at('(') and not self.t.nl:
                self.i += 1
                ps, rest = [], False
                while not self.at(')'):
                    if self.take('..'):
                        rest = True
                        break
                    fn = None
                    if self.t.k == 'name' and self.peek().t == ':':
                        fn = self.name()
                        self.i += 1
                    ps.append((fn, self.pattern()))
                    if not self.take(','):
                        break
                self.need(')')
                return N('pctor', t.line, path=path, items=ps, rest=rest)
            if len(path) > 1:
                return N('pctor', t.line, path=path, items=[], rest=False)
            if self.take('@'):
                return N('pbind', t.line, name=t.t, sub=self.pattern(), mut=False)
            return N('pbind', t.line, name=t.t, sub=None, mut=False)
        self.err('expected a pattern')

    def prefix_lit(self):
        t = self.t
        neg = self.take('-')
        t2 = self.t
        self.i += 1
        if t2.k in ('int', 'float', 'char', 'str'):
            n = N(t2.k, t.line, v=t2.v)
        elif t2.t in ('true', 'false'):
            n = N('bool', t.line, v=t2.t == 'true')
        elif t2.t == 'None':
            n = N('none', t.line)
        else:
            self.i -= 1
            self.err('expected a constant')
        return N('un', t.line, op='-', a=n) if neg else n


def parse(src):
    ev = []
    p = Parser(src, ev)
    items, stmts = p.file()
    return items, stmts, ev


if __name__ == '__main__':
    import sys
    for f in sys.argv[1:]:
        src = open(f).read()
        try:
            items, stmts, ev = parse(src)
            print(f'{f}: {len(items)} declarations, {len(stmts)} statements, {len(ev)} events')
            for e in ev:
                print('   line %d  %-9s %s' % e)
        except SyntaxErr as e:
            print(f'{f}: SYNTAX {e}')
