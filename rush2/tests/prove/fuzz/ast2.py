"""Programs of the test generator: a small typed tree, its text in Rush, its meaning in Python.

Expressions are tuples, statements are lists [kind, line, ...]; the printer writes the line of each statement into it.
The meaning is exact: 64-bit integers that fail on overflow, every check has a number, (line, kind, text) as the prover prints it.
"""
MIN, MAX = -(1 << 63), (1 << 63) - 1
RANGE = {"int": (MIN, MAX), "u8": (0, 255), "i8": (-128, 127), "u16": (0, 65535), "i32": (-(1 << 31), (1 << 31) - 1), "u32": (0, (1 << 32) - 1),
         "i16": (-32768, 32767), "u64": (0, (1 << 64) - 1)}
BITS = {"int": 64, "u8": 8, "i8": 8, "u16": 16, "i16": 16, "i32": 32, "u32": 32, "u64": 64}
NARROW = ("u8", "i8", "u16", "i16", "i32", "u32")
INTS = tuple(RANGE)


def is_run(t): return t[0] == "[" or t.startswith("List<")
def elem(t): return t[1:-1] if t[0] == "[" else t[5:-1]
def is_int(t): return t in RANGE


# ---- types ---------------------------------------------------------------------------------------------------------------
STRUCTS = {}                                              # name -> [(field, type)]


def ty(e):
    k = e[0]
    if k == "int": return "int"
    if k in ("bool", "cmp", "chain", "and", "or", "not", "empty", "contains", "sorted", "quant", "is"): return "bool"
    if k in ("var", "part"): return e[-1]
    if k == "bin": return e[4]
    if k == "neg": return "u64" if ty(e[1]) == "u64" else "int"
    if k == "inv": return ty(e[1])
    if k in ("idx", "idxe"): return elem(ty(e[1]))
    if k in ("len", "find"): return "int"
    if k == "meth": return e[4]
    if k == "call": return e[3]
    if k == "ifx": return e[4]
    if k in ("popd", "firstd", "lastd", "getd"): return elem(ty(e[1]))
    if k in ("conv", "wrap", "satu"): return e[1]
    if k in ("remove", "swrem"): return elem(ty(e[1]))
    if k == "old": return ty(e[1])
    if k == "res": return e[1]
    if k == "field": return e[3]
    if k == "new": return e[1]
    if k in ("list", "fill"): return e[1]
    if k in ("sum", "maxd", "count"): return "int"
    if k == "match": return e[3]
    if k == "blk": return e[3]
    if k == "tup": return "tuple"
    raise Exception("type of %r" % (e,))


# ---- text ----------------------------------------------------------------------------------------------------------------
PREC = {"*": 80, "/": 80, "%": 80, "*%": 80, "*|": 80, "+": 70, "-": 70, "+%": 70, "-%": 70, "+|": 70, "-|": 70, "<<": 60, ">>": 60,
        "&": 55, "^": 50, "|": 45}


def name_of(u):
    return u.split("__")[0]


def tx(e, need=0):
    s, p = tx2(e)
    return "(" + s + ")" if p < need else s


def tx2(e):
    k = e[0]
    if k == "int": return str(e[1]), 100 if e[1] >= 0 else 90
    if k == "bool": return ("true" if e[1] else "false"), 100
    if k == "var": return name_of(e[1]), 100
    if k == "res": return "result", 100
    if k == "bin":
        p = PREC[e[1]]
        return "%s %s %s" % (tx(e[2], p), e[1], tx(e[3], p + 1)), p
    if k == "cmp": return "%s %s %s" % (tx(e[2], 31), e[1], tx(e[3], 31)), 30
    if k == "chain":
        out = tx(e[1][0], 31)
        for i in range(1, len(e[1]), 2): out += " %s %s" % (e[1][i], tx(e[1][i + 1], 31))
        return out, 30
    if k == "and": return "%s && %s" % (tx(e[1], 20), tx(e[2], 21)), 20
    if k == "or": return "%s || %s" % (tx(e[1], 10), tx(e[2], 11)), 10
    if k == "not": return "!" + tx(e[1], 90), 90
    if k == "neg": return "-" + tx(e[1], 95), 90
    if k == "inv": return "~" + tx(e[1], 90), 90
    if k == "idx": return "%s[%s]" % (tx(e[1], 100), tx(e[2])), 100
    if k == "idxe": return "%s[^%s]" % (tx(e[1], 100), tx(e[2], 100)), 100
    if k == "len": return tx(e[1], 100) + ".len()", 100
    if k == "empty": return tx(e[1], 100) + ".is_empty()", 100
    if k == "part":
        a = "" if e[2] is None else tx(e[2], 31)
        b = "" if e[3] is None else tx(e[3], 31)
        return "%s[%s%s%s]" % (tx(e[1], 100), a, "..=" if e[4] else "..", b), 100
    if k == "meth": return "%s.%s(%s)" % (tx(e[2], 100), e[1], ", ".join(tx(a) for a in e[3])), 100
    if k == "contains": return "%s.contains(%s)" % (tx(e[1], 100), tx(e[2])), 100
    if k == "sorted": return "%s.is_sorted()" % tx(e[1], 100), 100
    if k == "find": return "%s.find(%s) ?? %s" % (tx(e[1], 100), tx(e[2]), tx(e[3], 41)), 40
    if k == "sum": return "%s.sum()" % tx(e[1], 100), 100
    if k == "maxd": return "%s.%s() ?? %s" % (tx(e[1], 100), e[3], tx(e[2], 41)), 40
    if k == "call": return "%s(%s)" % (e[1], ", ".join(("mut " + tx(a[1])) if a[0] == "mut" else tx(a) for a in e[2])), 100
    if k == "ifx": return "if %s { %s } else { %s }" % (tx(e[1]), tx(e[2]), tx(e[3])), 5
    if k == "popd": return "%s.pop() ?? %s" % (tx(e[1], 100), tx(e[2], 41)), 40
    if k in ("firstd", "lastd"): return "%s.%s() ?? %s" % (tx(e[1], 100), k[:-1], tx(e[2], 41)), 40
    if k == "getd": return "%s.get(%s) ?? %s" % (tx(e[1], 100), tx(e[2]), tx(e[3], 41)), 40
    if k == "conv": return "%s(%s)" % (e[1], tx(e[2])), 100
    if k == "wrap": return "%s.wrapping(%s)" % (e[1], tx(e[2])), 100
    if k == "satu": return "%s.saturating(%s)" % (e[1], tx(e[2])), 100
    if k == "remove": return "%s.remove(%s)" % (tx(e[1], 100), tx(e[2])), 100
    if k == "swrem": return "%s.swap_remove(%s)" % (tx(e[1], 100), tx(e[2])), 100
    if k == "old": return "old(%s)" % tx(e[1]), 100
    if k == "field": return "%s.%s" % (tx(e[1], 100), e[2]), 100
    if k == "new": return "%s(%s)" % (e[1], ", ".join("%s: %s" % (f, tx(a)) for (f, _), a in zip(STRUCTS[e[1]], e[2]))), 100
    if k == "list": return "[%s]" % ", ".join(tx(a) for a in e[2]), 100
    if k == "fill": return "[%s; %s]" % (tx(e[2]), tx(e[3])), 100
    if k == "match":
        arms = ["%s => %s" % (p if isinstance(p, str) else pat(p), tx(a)) for p, a in e[2]]
        return "match %s { %s }" % (tx(e[1]), ", ".join(arms)), 5
    if k == "quant":
        # (quant, forall|exists, name, lo, hi, body)
        return "%s %s in %s..%s: %s" % (e[1], name_of(e[2]), tx(e[3], 31), tx(e[4], 31), tx(e[5])), 1
    if k == "tup": return "(%s)" % ", ".join(tx(a) for a in e[1]), 100
    raise Exception("text of %r" % (e,))


def pat(p):
    if p[0] == "lit": return " | ".join(str(x) for x in p[1])
    if p[0] == "rng": return "%s..=%s" % (p[1], p[2])
    return "_"


# ---- statements ----------------------------------------------------------------------------------------------------------
class Printer:
    def __init__(s, first=1):
        s.out, s.line, s.ind = [], first, 0

    def w(s, x):
        s.out.append("    " * s.ind + x)
        s.line += 1
        return s.line - 1

    def fn(s, f):
        ps = ", ".join(("mut " if m else "") + "%s: %s" % (name_of(n), t) for n, t, m in f["params"])
        s.ind = 0
        f["line"] = s.line
        head = "%sfn %s(%s)%s" % (f.get("kind", ""), f["name"], ps, "" if f["ret"] is None else " -> " + f["ret"])
        if f["requires"] or f["ensures"]:
            s.w(head)
            s.ind = 1
            for c in f["requires"]: c[0] = s.w("requires " + tx(c[1]))
            for c in f["ensures"]: c[0] = s.w("ensures " + tx(c[1]))
            s.ind = 0
            s.w("{")
        else:
            s.w(head + " {")
        s.ind = 1
        s.block(f["body"])
        s.ind = 0
        f["last"] = s.w("}")

    def block(s, b):
        for x in b: s.stmt(x)

    def stmt(s, x):
        k = x[0]
        if k == "if": s.iff(x, "") ; return
        if k in ("while", "loop", "for", "each", "enum", "eachmut"):
            head = (name_of(x[2]) + ": ") if x[2] else ""
            if k == "while": head += "while " + tx(x[3])
            elif k == "loop": head += "loop"
            elif k == "for": head += "for %s in %s%s%s" % (name_of(x[3]), tx(x[4], 31), "..=" if x[6] else "..", tx(x[5], 31))
            elif k == "each": head += "for %s in %s" % (name_of(x[3]), tx(x[4]))
            elif k == "enum": head += "for (%s, %s) in %s.enumerate()" % (name_of(x[3]), name_of(x[4]), tx(x[5], 100))
            elif k == "eachmut": head += "for %s in mut %s" % (name_of(x[3]), tx(x[4]))
            invs, body = x[-2], x[-1]
            if invs:
                x[1] = s.w(head)
                s.ind += 1
                for c in invs: c[0] = s.w(("decreases " if c[2:] else "invariant ") + tx(c[1]))
                s.ind -= 1
                s.w("{")
            else:
                x[1] = s.w(head + " {")
            s.ind += 1
            s.block(body)
            s.ind -= 1
            s.w("}")
            return
        if k == "trace": return
        x[1] = s.line
        s.w(stext(x))

    def iff(s, x, pre):
        x[1] = s.w(pre + "if " + tx(x[2]) + " {")
        s.ind += 1
        s.block(x[3])
        s.ind -= 1
        e = x[4]
        if e is None: s.w("}") ; return
        if len(e) == 1 and e[0][0] == "if" and x[5:]:
            s.iff(e[0], "} else ")
            return
        s.w("} else {")
        s.ind += 1
        s.block(e)
        s.ind -= 1
        s.w("}")


def stext(x):
    k = x[0]
    if k == "let":
        # name, type, value, mut, written type
        return "%s %s%s = %s" % ("mut" if x[5] else "let", name_of(x[2]), ": " + x[3] if x[6] else "", tx(x[4]))
    if k == "set": return "%s %s %s" % (tx(x[2]), x[3], tx(x[4]))
    if k == "swap2": return "(%s, %s) = (%s, %s)" % (tx(x[2]), tx(x[3]), tx(x[3]), tx(x[2]))
    if k == "par": return "(%s) = (%s)" % (", ".join(tx(p) for p in x[2]), ", ".join(tx(p) for p in x[3]))
    if k == "exch": return "swap(mut %s, mut %s)" % (tx(x[2]), tx(x[3]))
    if k == "alias": return "let %s = mut %s" % (name_of(x[2]), tx(x[3]))
    if k == "do": return tx(x[2])
    if k == "m":
        # method that changes: name, place, arguments
        return "%s.%s(%s)" % (tx(x[3], 100), x[2], ", ".join(tx(a) for a in x[4]))
    if k == "return": return "return" if x[2] is None else "return " + tx(x[2])
    if k == "break": return "break" + (" " + name_of(x[2]) if x[2] else "")
    if k == "continue": return "continue" + (" " + name_of(x[2]) if x[2] else "")
    if k == "assert": return "assert " + tx(x[2])
    if k == "probe": return "if g == %d { assert %s }" % (x[2], tx(x[3]))
    if k == "letelse": return "let Some(%s) = %s else { %s }" % (name_of(x[2]), x[5], stext(x[4]))
    raise Exception("statement %r" % (x,))


def text_of(fns, first=1):
    p = Printer(first)
    for f in fns: p.fn(f)
    p.w("fn main() { print(1) }")
    return "\n" * (first - 1) + "\n".join(p.out) + "\n"


# ---- walking -------------------------------------------------------------------------------------------------------------
def subs(e):
    """The expressions directly inside of the expression e."""
    k = e[0]
    if k in ("int", "bool", "var", "res"): return []
    if k in ("bin", "cmp"): return [e[2], e[3]]
    if k == "chain": return list(e[1][::2])
    if k in ("and", "or"): return [e[1], e[2]]
    if k in ("not", "neg", "inv", "len", "empty", "old", "sorted", "sum"): return [e[1]]
    if k in ("idx", "idxe", "contains", "popd", "firstd", "lastd", "remove", "swrem", "maxd"): return [e[1], e[2]]
    if k in ("find", "getd"): return [e[1], e[2], e[3]]
    if k == "part": return [x for x in e[1:4] if x is not None]
    if k == "meth": return [e[2]] + list(e[3])
    if k == "call": return [a[1] if a[0] == "mut" else a for a in e[2]]
    if k == "ifx": return [e[1], e[2], e[3]]
    if k in ("conv", "wrap", "satu"): return [e[2]]
    if k == "field": return [e[1]]
    if k in ("new", "list"): return list(e[2])
    if k == "fill": return [e[2], e[3]]
    if k == "match": return [e[1]] + [a for _, a in e[2]]
    if k == "quant": return [e[3], e[4], e[5]]
    if k == "tup": return list(e[1])
    raise Exception("parts of %r" % (e,))


def walk(e):
    yield e
    for x in subs(e): yield from walk(x)


def names(e):
    return {x[1] for x in walk(e) if x[0] == "var"}


def impure(e):
    for x in walk(e):
        if x[0] in ("popd", "remove", "swrem"): return True
        if x[0] == "call" and any(a[0] == "mut" for a in x[2]): return True
    return False


def stmt_exprs(x):
    """The expressions of a statement itself, without those of its blocks."""
    k = x[0]
    if k == "let": return [x[4]]
    if k == "set": return [x[2], x[4]]
    if k in ("swap2", "exch"): return [x[2], x[3]]
    if k == "par": return list(x[2]) + list(x[3])
    if k == "alias": return [x[3]]
    if k in ("do", "assert"): return [x[2]]
    if k == "m": return [x[3]] + list(x[4])
    if k == "return": return [] if x[2] is None else [x[2]]
    if k in ("break", "continue", "trace"): return []
    if k == "probe": return [x[3]]
    if k == "if": return [x[2]]
    if k == "while": return [x[3]] + [c[1] for c in x[4]]
    if k == "loop": return [c[1] for c in x[3]]
    if k == "for": return [x[4], x[5]] + [c[1] for c in x[7]]
    if k == "each": return [x[4]] + [c[1] for c in x[5]]
    if k == "enum": return [x[5]] + [c[1] for c in x[6]]
    if k == "eachmut": return [x[4]] + [c[1] for c in x[5]]
    if k == "letelse": return [x[3]]
    raise Exception("expressions of %r" % (x,))


def blocks(x):
    k = x[0]
    if k == "if": return [x[3]] if x[4] is None else [x[3], x[4]]
    if k in ("while", "loop", "for", "each", "enum", "eachmut"): return [x[-1]]
    if k == "letelse": return [[x[4]]]
    return []


def stmts(b):
    for x in b:
        yield x
        for c in blocks(x): yield from stmts(c)
