"""JSON for the model: the table of 9.3. Numbers keep their digits, names keep their order."""
import base64
import json
import re
from fractions import Fraction
from lexer import Ask, Reject
from values import *


class Num:
    def __init__(self, s):
        self.s = s


class Obj:
    def __init__(self, ps):
        self.ps = ps
        self.d = {k: x for k, x in reversed(ps)}


class Bad(ValueError):
    """The text does not fit: path and reason."""

    def __init__(self, why, path=""):
        super().__init__("%s: %s" % (path, why) if path else why)


def parse(s, depth=128):
    """The value of a text; ValueError when it is no JSON, is deeper than `depth` or has a name twice in an object."""
    def bad(c):
        raise Bad("%s is no JSON" % c)

    def obj(ps):
        ks = [k for k, _ in ps]
        if len(set(ks)) != len(ks):
            raise Bad("the name %s stands twice" % next(json.dumps(k, ensure_ascii=False) for k in ks if ks.count(k) > 1))
        return Obj(ps)
    lev = top = 0
    text = False
    i = 0
    while i < len(s):                                         # the depth is counted before anything is built
        c = s[i]
        if text:
            i += c == "\\"
            text = c != '"'
        elif c == '"':
            text = True
        elif c in "[{":
            lev += 1
            top = max(top, lev)
        elif c in "]}":
            lev -= 1
        i += 1
    if top > depth:
        raise Bad("deeper than %d" % depth)
    v = json.loads(s, object_pairs_hook=obj, parse_int=Num, parse_float=Num, parse_constant=bad)
    if re.search(r"\\u[dD][89a-fA-F]", s) and any(0xD800 <= ord(c) < 0xE000 for c in texts(v)):
        raise Bad("half of a character")
    return v


def texts(v):
    if isinstance(v, str):
        return v
    if isinstance(v, list):
        return "".join(texts(x) for x in v)
    if isinstance(v, Obj):
        return "".join(k + texts(x) for k, x in v.ps)
    return ""


def show(v, n=40):
    """A piece of JSON for a message."""
    s = dump(v)
    return s if len(s) <= n else s[:n] + "…"


def dump(v):
    if isinstance(v, Num):
        return v.s
    if isinstance(v, list):
        return "[" + ",".join(dump(x) for x in v) + "]"
    if isinstance(v, Obj):
        return "{" + ",".join(json.dumps(k, ensure_ascii=False) + ":" + dump(x) for k, x in v.ps) + "}"
    return json.dumps(v, ensure_ascii=False)


def layout(v, n, at=0):
    """The form with an indent of n blanks."""
    gap, end = "\n" + " " * (at + n), "\n" + " " * at
    if isinstance(v, list) and v:
        return "[" + ",".join(gap + layout(x, n, at + n) for x in v) + end + "]"
    if isinstance(v, Obj) and v.ps:
        return "{" + ",".join(gap + json.dumps(k, ensure_ascii=False) + ": " + layout(x, n, at + n) for k, x in v.ps) + end + "}"
    return dump(v)


def write(m, v, line, indent):
    """json.stringify: without blanks unless an indent is wanted (9.3); how the form with an indent looks is not said."""
    j = of(m, v, line)
    if indent:
        m.ask(line, "the form of json.stringify with an indent")
        return layout(j, indent)
    return dump(j)


# ---- names of fields and variants
def renamed(d, x):
    """@name("…") in front of a field or variant, @names(camel) in front of its type."""
    for a in getattr(x, "attrs", None) or []:
        if a[0] == "name":
            return a[1][0].e.v
    for a in getattr(d, "attrs", None) or []:
        if a[0] == "names":
            w = [p.lower() for p in re.findall(r"[A-Z]+(?![a-z])|[A-Z]?[a-z0-9]+", x.name)]
            how = a[1][0].e.name
            return {"camel": w[0] + "".join(p.capitalize() for p in w[1:]), "snake": "_".join(w), "kebab": "-".join(w), "upper": "_".join(w).upper()}[how]
    return x.name


def tag(d):
    for a in getattr(d, "attrs", None) or []:
        if a[0] == "tag":
            return a[1][0].e.v
    return None


# ---- a value as JSON
def of(m, v, line, col=0):
    if isinstance(v, JsonV):
        return v.v
    if v is True or v is False:
        return v
    if isinstance(v, Int):
        return Num(str(v.v))
    if isinstance(v, Flt):
        if v.v != v.v or v.v in (float("inf"), float("-inf")):
            return None
        return Num(float_text(v.v, v.t)[0])
    if isinstance(v, (Str, Char)):
        return v.s if isinstance(v, Str) else chr(v.c)
    if isinstance(v, OptV):
        return of(m, v.v, line, col) if v.some else None
    if isinstance(v, (ListV, DequeV)):
        if typeof(v)[1] == "u8":
            return base64.b64encode(bytes(x.v for x in v.items)).decode()
        return [of(m, x, line, col) for x in v.items]
    if isinstance(v, SetV):
        return [of(m, x, line, col) for x in v.members()]
    if isinstance(v, TupV) and v.items:
        return [of(m, x, line, col) for x in v.items]
    if isinstance(v, MapV):
        ps = v.pairs()
        if all(isinstance(a, Str) for a, _ in ps):
            return Obj([(a.s, of(m, b, line, col)) for a, b in ps])
        return [[of(m, a, line, col), of(m, b, line, col)] for a, b in ps]
    if isinstance(v, StructV):
        if v.d.tuple:
            m.ask(line, "a structure without names in JSON")
            return [of(m, x, line, col) for x in v.f.values()]
        ps = [(renamed(v.d, f), of(m, v.f[f.name], line, col)) for f in v.d.fields if not (isinstance(v.f[f.name], OptV) and not v.f[f.name].some)]
        return Obj(ps)
    if isinstance(v, EnumV):
        x = v.d.variants[v.i]
        nm = renamed(v.d, x)
        if not x.fields:
            return Obj([(tag(v.d), nm)]) if tag(v.d) else nm
        ps = [(renamed(v.d, f) if f.name else None, of(m, y, line, col)) for f, y in zip(x.fields, v.p)]
        body = [y for _, y in ps] if x.fields[0].name is None else Obj(ps)
        if tag(v.d):
            if not isinstance(body, Obj):
                m.ask(line, "parts without names together with @tag")
                body = Obj([("value", body)])
            return Obj([(tag(v.d), nm)] + body.ps)
        return Obj([(nm, body)])
    raise Reject("E03", line, col, "%s cannot become a Json" % say(typeof(v)))


def same(a, b):
    if isinstance(a, Num) and isinstance(b, Num):
        return Fraction(a.s) == Fraction(b.s)
    if isinstance(a, list) and isinstance(b, list):
        return len(a) == len(b) and all(same(x, y) for x, y in zip(a, b))
    if isinstance(a, Obj) and isinstance(b, Obj):
        return set(a.d) == set(b.d) and all(same(a.d[k], b.d[k]) for k in a.d)
    return type(a) is type(b) and a == b


# ---- JSON as a value of a type
def read(m, j, t, line, strict=False, path=""):
    """A value of the type t; Bad when the text does not fit, with the path of the place."""
    from interp import Env, Frame

    def bad(what):
        return Bad("expected %s, got %s" % (what, show(j)), path)

    def at(k):
        return "%s.%s" % (path, k) if path else k
    if t == "Json" or t is None:
        return JsonV(j)
    if t in INTS:
        if not isinstance(j, Num):
            raise bad("a number")
        if not re.fullmatch(r"-?\d+", j.s):
            if Fraction(j.s).denominator != 1:
                raise bad("a whole number")
            j = Num(str(int(Fraction(j.s))))
        if not fits(int(j.s), t):
            raise bad("a number that fits into %s" % t)
        return Int(int(j.s), t)
    if t in FLOATS:
        if not isinstance(j, Num):
            raise bad("a number")
        from lib import round_to
        return Flt(round_to(Fraction(j.s), t), t)
    if t == "bool":
        if j is not True and j is not False:
            raise bad("true or false")
        return j
    if t in ("str", "String"):
        if not isinstance(j, str):
            raise bad("a text")
        return Str(j, t)
    if t == "char":
        if not isinstance(j, str) or len(j) != 1:
            raise bad("one character")
        return Char(ord(j))
    if isinstance(t, tuple):
        k = t[0]
        if k == "opt":
            return OptV(False, None, t[1]) if j is None else OptV(True, read(m, j, t[1], line, strict, path), t[1])
        if k in ("List", "run", "arr", "Deque", "Set", "SortedSet"):
            if t[1] == "u8" and k != "Set":
                try:
                    return ListV([Int(b, "u8") for b in base64.b64decode(j, validate=True)], "u8", k)
                except (ValueError, TypeError):
                    raise bad("bytes as base64")
            if not isinstance(j, list):
                raise bad("a list")
            xs = [read(m, x, t[1], line, strict, "%s[%d]" % (path, i)) for i, x in enumerate(j)]
            if k == "arr" and t[2][1] != len(xs):
                raise bad("%d elements" % t[2][1])
            if k == "Deque":
                return DequeV(xs, t[1])
            if k in ("Set", "SortedSet"):
                return SetV({hkey(x): x for x in xs}, t[1], k)
            return ListV(xs, t[1], k)
        if k in ("Map", "SortedMap"):
            v = MapV(None, t[1], t[2], k)
            if t[1] in ("str", "String"):
                if not isinstance(j, Obj):
                    raise bad("an object")
                for a, b in j.ps:
                    v.d[hkey(Str(a))] = [Str(a, t[1]), read(m, b, t[2], line, strict, at(a))]
                return v
            if not isinstance(j, list) or any(not isinstance(q, list) or len(q) != 2 for q in j):
                raise bad("a list of pairs")
            for i, (a, b) in enumerate(j):
                x = read(m, a, t[1], line, strict, "%s[%d][0]" % (path, i))
                v.d[hkey(x)] = [x, read(m, b, t[2], line, strict, "%s[%d][1]" % (path, i))]
            return v
        if k == "tup":
            if not isinstance(j, list) or len(j) != len(t[1]):
                raise bad("a list of %d elements" % len(t[1]))
            return TupV([read(m, x, u, line, strict, "%s[%d]" % (path, i)) for i, (x, u) in enumerate(zip(j, t[1]))])
        if k == "adt" and t[1].k == "struct" and not t[1].tuple:
            d = t[1]
            fr = Frame(None, d.mod, dict(zip([g.name for g in d.gens], t[2])), t)
            v = StructV(d, t[2], fields(m, j, d, d.fields, fr, line, strict, path, bad, at, None))
            try:
                m.struct_invariant(v, line, "in JSON")            # 4.2: what makes values from data tests the invariants
            except Trap as e:
                raise Bad(e.msg, path)
            return v
        if k == "adt" and t[1].k == "enum":
            return variant(m, j, t, line, strict, path, bad, at)
    raise Ask(line, "%s from JSON" % say(t))


def fields(m, j, d, fs, fr, line, strict, path, bad, at, tagname):
    from interp import Env
    if not isinstance(j, Obj):
        raise bad("an object")
    out, have = {}, dict(j.d)
    have.pop(tagname, None)
    for f in fs:
        u, nm = m.ty(f.ty, fr), renamed(d, f)
        if nm in have:
            out[f.name] = read(m, have.pop(nm), u, line, strict, at(nm))
        elif f.default is not None:
            out[f.name] = m.conv(m.ev(f.default, Env(None, fr), u), u, line)
        elif isinstance(u, tuple) and u[0] == "opt":
            out[f.name] = OptV(False, None, u[1])
        else:
            raise Bad("is missing", at(nm))
    if have and strict:
        raise Bad("unknown name", at(next(iter(have))))
    return out


def variant(m, j, t, line, strict, path, bad, at):
    from interp import Frame
    d, tg = t[1], tag(t[1])
    fr = Frame(None, d.mod, dict(zip([g.name for g in d.gens], t[2])), t)
    names = {renamed(d, x): (i, x) for i, x in enumerate(d.variants)}
    if tg:
        if not isinstance(j, Obj) or not isinstance(j.d.get(tg), str) or j.d[tg] not in names:
            raise bad("an object with %s: %s" % (tg, " ".join(names)))
        i, x = names[j.d[tg]]
        return EnumV(d, t[2], i, list(fields(m, j, d, x.fields, fr, line, strict, path, bad, at, tg).values()))
    if isinstance(j, str):
        i, x = names.get(j, (0, None))
        if x is None or x.fields:
            raise bad("one of %s" % " ".join(names))
        return EnumV(d, t[2], i, [])
    if not isinstance(j, Obj) or len(j.ps) != 1 or j.ps[0][0] not in names:
        raise bad("one of %s" % " ".join(names))
    nm, body = j.ps[0]
    i, x = names[nm]
    if not x.fields:
        raise bad("one of %s" % " ".join(names))
    if x.fields[0].name is None:
        if not isinstance(body, list) or len(body) != len(x.fields):
            raise Bad("expected a list of %d elements, got %s" % (len(x.fields), show(body)), at(nm))
        return EnumV(d, t[2], i, [read(m, y, m.ty(f.ty, fr), line, strict, "%s[%d]" % (at(nm), q)) for q, (y, f) in enumerate(zip(body, x.fields))])
    p = at(nm)
    return EnumV(d, t[2], i, list(fields(m, body, d, x.fields, fr, line, strict, p, lambda w: Bad("expected %s, got %s" % (w, show(body)), p),
                                         lambda k: "%s.%s" % (p, k), None).values()))


# ---- the functions of a Json
def member(o, k):
    """j["a"][0] never fails: what is missing is null."""
    if isinstance(k, str):
        return o.d.get(k) if isinstance(o, Obj) else None
    return o[k] if isinstance(o, list) and 0 <= k < len(o) else None


def method(lib, j, name, n, f, env):
    v, m, line = j.v, lib.m, n.line
    if name == "get":
        k = m.conv(m.ev(n.args[0].e, env), "str", line).s
        return OptV(True, JsonV(v.d[k]), "Json") if isinstance(v, Obj) and k in v.d else OptV(False, None, "Json")
    if name == "is_null":
        return v is None
    if name == "len":
        if not isinstance(v, (list, Obj)):
            m.ask(line, "len of a Json that is no array and no object")
            return Int(0)
        return Int(len(v) if isinstance(v, list) else len(v.ps))
    if name == "items":
        ps = v.ps if isinstance(v, Obj) else []
        return IterV(lambda: iter([TupV([Str(k), JsonV(x)]) for k, x in ps]))
    if name == "as_int":
        if isinstance(v, Num) and not re.fullmatch(r"-?\d+", v.s) and Fraction(v.s).denominator == 1:
            v = Num(str(int(Fraction(v.s))))
        ok = isinstance(v, Num) and re.fullmatch(r"-?\d+", v.s) and fits(int(v.s), "int")
        return OptV(True, Int(int(v.s)), "int") if ok else OptV(False, None, "int")
    if name == "as_f64":
        from lib import round_to
        return OptV(True, Flt(round_to(Fraction(v.s), "f64"), "f64"), "f64") if isinstance(v, Num) else OptV(False, None, "f64")
    if name == "as_str":
        return OptV(True, Str(v), "str") if isinstance(v, str) else OptV(False, None, "str")
    if name == "as_bool":
        return OptV(True, v, "bool") if isinstance(v, bool) else OptV(False, None, "bool")
    if name == "as_array":
        return OptV(True, ListV([JsonV(x) for x in v], "Json", "List"), ("List", "Json")) if isinstance(v, list) else OptV(False, None, ("List", "Json"))
    raise Reject("E02", f.line, f.col, "Json has no function %s" % name)
