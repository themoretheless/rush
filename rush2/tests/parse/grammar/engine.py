"""Finds ALL readings of a token list under a grammar written in the notation of the specification.

Notation
  'x'        the token x                      NAME INT ...   a token of this kind
  rule       another rule                     ( ... )        a group
  x* x? x+   repeated, optional, at least one x,*  x,+       list with commas, the last comma may stand or not; ,+ at least one
  a | b      either                           ~x             x must stand on the line of the token before it
  ^x         no white space in front of x     !x             x does not follow here (nothing is read)
  h(x)       x is read in a header: a rule marked [no h] cannot be used inside; ( and [ end the header, see free(x)
  free(x)    x is read outside of a header
  longest(x) only the longest reading of x    first(a | b)  b only when a does not fit (both: friendly readings of a text that says nothing)
  END        a line end, `;`, or a closing brace or the end of the text follows (the last two are not read)
"""
import re
import sys

sys.setrecursionlimit(100000)

LIMIT = 4  # readings kept per place


class G:
    def __init__(self, text, seprule=False):
        self.rules = {}
        self.noh = set()
        cur = None
        for line in text.splitlines():
            line = line.split(" //")[0].rstrip()
            if not line.strip():
                continue
            m = re.match(r"^([a-z][a-z0-9_-]*)(\s*\[no h\])?\s*=\s+(.*)$", line)
            if m and not line[0].isspace():
                cur = m.group(1)
                if cur in self.rules:
                    raise SystemExit("rule twice: " + cur)
                self.rules[cur] = m.group(3)
                if m.group(2):
                    self.noh.add(cur)
            else:
                self.rules[cur] += " " + line.strip()
        self.seprule = seprule
        self.src = dict(self.rules)
        for k in list(self.rules):
            self.rules[k] = self.compile(self.rules[k], k)
        names = set()

        def walk(e):
            if e[0] == "rule":
                names.add(e[1])
            for x in e[1:]:
                if isinstance(x, tuple):
                    walk(x)
                elif isinstance(x, list):
                    for y in x:
                        walk(y)
        for e in self.rules.values():
            walk(e)
        self.undefined = sorted(names - set(self.rules))
        if self.undefined:
            raise SystemExit("undefined rules: %s" % self.undefined)

    def compile(self, src, name):
        toks = re.findall(r"'[^']+'|[A-Za-z_][A-Za-z0-9_-]*|,\*|,\+|[()|*?+~^!&]", src)
        if "".join(toks).replace(" ", "") != src.replace(" ", ""):
            raise SystemExit("cannot read rule %s: %s\n%s" % (name, src, toks))
        pos = [0]

        def peek():
            return toks[pos[0]] if pos[0] < len(toks) else None

        def alt():
            xs = [seq()]
            while peek() == "|":
                pos[0] += 1
                xs.append(seq())
            return xs[0] if len(xs) == 1 else ("alt", xs)

        def seq():
            xs = []
            while peek() not in (None, "|", ")"):
                xs.append(post())
            return xs[0] if len(xs) == 1 else ("seq", xs)

        def post():
            t = peek()
            if t == "&":                        # x follows: not not x
                pos[0] += 1
                return ("not", ("not", suffix(atom())))
            if t in ("~", "^", "!"):
                pos[0] += 1
                e = atom()
                e = suffix(e) if t == "!" else e
                return suffix(({"~": "same", "^": "tight", "!": "not"}[t], e))
            return suffix(atom())

        def suffix(e):
            while peek() in ("*", "?", "+", ",*", ",+"):
                t = toks[pos[0]]
                pos[0] += 1
                e = ({"*": "star", "?": "opt", "+": "plus", ",*": "list", ",+": "list1"}[t], e)
            return e

        def atom():
            t = peek()
            pos[0] += 1
            if t == "(":
                e = alt()
                assert peek() == ")", (name, src, toks[pos[0]:])
                pos[0] += 1
                return e
            if t[0] == "'":
                return ("tok", t[1:-1])
            if t in ("h", "free", "longest", "first") and peek() == "(":
                pos[0] += 1
                e = alt()
                assert peek() == ")"
                pos[0] += 1
                return (t, e)
            if t.isupper():
                return ("kind", t)
            return ("rule", t)

        e = alt()
        assert pos[0] == len(toks), (name, toks[pos[0]:])
        return e


class Parser:
    def __init__(self, g, toks, contextual=()):
        self.g, self.t = g, toks
        self.memo = {}
        self.far = 0
        self.want = set()
        self.overflow = False
        self.ids = {}
        self.nodes = []
        self.labels = {a.t for a, b, c in zip(toks, toks[1:], toks[2:]) if a.k == "NAME" and b.t == ":" and c.t in ("for", "while", "loop")}

    def mk(self, *key):
        i = self.ids.get(key)
        if i is None:
            i = self.ids[key] = len(self.nodes)
            self.nodes.append(key)
        return i

    def tree(self, i):
        """The tree with this number: str for a token, (rule, [children]) for a rule"""
        out = []
        self.collect(i, out)
        return out

    def collect(self, i, out):
        n = self.nodes[i]
        if n[0] == "leaf":
            out.append(n[1])
        elif n[0] == "rule":
            kids = []
            self.collect(n[2], kids)
            out.append((n[1], kids))
        elif n[0] == "cons":
            self.collect(n[1], out)
            self.collect(n[2], out)

    # -> dict end -> list of trees
    def p(self, e, i, h):
        op = e[0]
        if op == "tok":
            t = self.t[i]
            if t.t == e[1] and t.k in ("P", "NAME"):
                return {i + 1: [self.mk("leaf", i)]}
            self.miss(i, e[1])
            return {}
        if op == "kind":
            t = self.t[i]
            k = e[1]
            if k == "END":
                if t.k == "P" and t.t == ";":
                    return {i + 1: [self.mk("nil")]}
                if t.nl or t.t == "}" or t.k == "END":
                    return {i: [self.mk("nil")]}
                self.miss(i, "line end")
                return {}
            if k == "EOF":
                if t.k == "END":
                    return {i: [self.mk("nil")]}
                self.miss(i, "end of the text")
                return {}
            if k == "BAR":
                nx = self.t[i + 1] if i + 1 < len(self.t) else None
                if t.t == "|" and t.k == "P" and (not t.nl or (nx and nx.sp)):
                    return {i + 1: [self.mk("leaf", i)]}
                self.miss(i, "|")
                return {}
            if k == "LABEL":
                if t.k == "NAME" and t.t in self.labels:
                    return {i + 1: [self.mk("leaf", i)]}
                self.miss(i, "a label")
                return {}
            if k == "WORD" and (t.k == "NAME" or (t.k == "P" and t.t[0].isalpha())):
                return {i + 1: [self.mk("leaf", i)]}
            if t.k == k:
                return {i + 1: [self.mk("leaf", i)]}
            self.miss(i, k)
            return {}
        if op == "rule":
            key = (e[1], i, h)
            if key in self.memo:
                r = self.memo[key]
                if r is None:
                    raise SystemExit("left recursion in " + e[1])
                return r
            if h and e[1] in self.g.noh:
                return {}
            self.memo[key] = None
            r = self.p(self.g.rules[e[1]], i, h)
            r = {k: [v if self.nodes[v] == ("nil",) else self.mk("rule", e[1], v) for v in vs] for k, vs in r.items()}
            self.memo[key] = r
            return r
        if op == "alt":
            r = {}
            for x in e[1]:
                for k, vs in self.p(x, i, h).items():
                    self.join(r, k, vs)
            return r
        if op == "seq":
            r = {i: [self.mk("nil")]}
            for x in e[1]:
                n = {}
                for k, vs in r.items():
                    for k2, vs2 in self.p(x, k, h).items():
                        self.join(n, k2, [self.cat(a, b) for a in vs for b in vs2])
                r = n
                if not r:
                    break
            return r
        if op == "opt":
            r = {i: [self.mk("nil")]}
            for k, vs in self.p(e[1], i, h).items():
                self.join(r, k, vs)
            return r
        if op in ("star", "plus"):
            r = {i: [self.mk("nil")]} if op == "star" else {}
            front = {i: [self.mk("nil")]}
            while front:
                n = {}
                for k, vs in front.items():
                    for k2, vs2 in self.p(e[1], k, h).items():
                        if k2 == k:
                            continue
                        self.join(n, k2, [self.cat(a, b) for a in vs for b in vs2])
                for k, vs in n.items():
                    self.join(r, k, vs)
                front = n
            return r
        if op in ("list", "list1"):
            r = {i: [self.mk("nil")]} if op == "list" else {}
            front = {i: [self.mk("nil")]}
            sep = ("rule", "sep") if self.g.seprule else ("tok", ",")
            while front:
                n = {}
                aft = {}
                for k, vs in front.items():
                    for k2, vs2 in self.p(e[1], k, h).items():
                        if k2 == k:
                            continue
                        self.join(n, k2, [self.cat(a, b) for a in vs for b in vs2])
                for k, vs in n.items():
                    self.join(r, k, vs)
                    for k2 in self.p(sep, k, h):
                        if k2 >= k:
                            self.join(aft, k2, vs)
                            # a list outside of brackets (x,+) has no comma behind its last part, unless the old grammar is read
                            if k2 > k and (op == "list" or self.g.seprule):
                                self.join(r, k2, vs)
                front = aft
            return r
        if op == "same":
            if self.t[i].nl:
                self.miss(i, "the same line")
                return {}
            return self.p(e[1], i, h)
        if op == "tight":
            if self.t[i].sp or self.t[i].nl:
                return {}
            return self.p(e[1], i, h)
        if op == "not":
            save = (self.far, set(self.want))
            r = self.p(e[1], i, h)
            self.far, self.want = save
            return {} if r else {i: [self.mk("nil")]}
        if op == "longest":
            r = self.p(e[1], i, h)
            return {max(r): r[max(r)]} if r else r
        if op == "first":
            for x in e[1][1]:
                r = self.p(x, i, h)
                if r:
                    return r
            return {}
        if op == "h":
            return self.p(e[1], i, True)
        if op == "free":
            return self.p(e[1], i, False)
        raise SystemExit("op " + op)

    def cat(self, a, b):
        if self.nodes[a] == ("nil",):
            return b
        if self.nodes[b] == ("nil",):
            return a
        return self.mk("cons", a, b)

    def join(self, r, k, vs):
        have = r.setdefault(k, [])
        for v in vs:
            if v not in have:
                if len(have) < LIMIT:
                    have.append(v)
                else:
                    self.overflow = True

    def miss(self, i, what):
        if i > self.far:
            self.far, self.want = i, set()
        if i == self.far:
            self.want.add(what)


def readings(g, toks, rule):
    """(list of trees that read everything, message about the farthest place)"""
    p = Parser(g, toks)
    e = ("seq", [("rule", rule), ("kind", "EOF")])
    r = p.p(e, 0, False)
    trees = []
    for vs in r.values():
        trees += vs
    t = toks[p.far]
    msg = "stopped at %r (token %d), wanted %s" % (t.t, p.far, " or ".join(sorted(p.want))[:160])
    return [clean(p.tree(x)[0], toks) for x in trees], msg


def clean(t, toks):
    if isinstance(t, int):
        return toks[t]
    return (t[0], [clean(x, toks) for x in t[1]])


def show(t, keep=()):
    """Short text of a tree: rules that hold one thing only are left out"""
    if not isinstance(t, tuple):
        return t.t
    kids = [show(x, keep) for x in t[1]]
    if len(kids) == 1 and t[0] not in keep:
        return kids[0]
    return "%s[%s]" % (t[0], " ".join(kids))
