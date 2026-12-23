"""The meaning of a generated program as Python: every check is a number, S[n] = 1 when it has succeeded, FL[n] = the input when it has failed.

Accumulators (spec 6.1): a number that a loop changes only by += and -= and uses nowhere else is exact inside of the loop, and only its total has to fit
when the loop ends, on whatever way. `Opt.while_totals` = False: only in `for`, `Opt.exit_totals`: also when `return`, `break label` or `continue label` leaves.
"""
from ast2 import *


class Trap(Exception): pass
class CF(Exception): pass          # a clause cannot be computed: it is false
class Fuel(Exception): pass


class Opt:
    while_totals = True


def piece(t):
    """The text as the prover prints it: up to the end of the line, at most 80 characters."""
    return t if len(t) <= 80 else t[:80] + "..."


class Env:
    def __init__(s, up=None):
        s.up, s.v = up, {}

    def find(s, u):
        e = s
        while e is not None:
            if u in e.v: return e.v[u]
            e = e.up
        raise Exception("unknown name " + u)

    def visible(s):
        out, seen, e = [], set(), s
        while e is not None:
            for u, v in reversed(list(e.v.items())):
                if name_of(u) not in seen:
                    seen.add(name_of(u))
                    out.append((u, v))
            e = e.up
        return out[::-1]


def changes_and_uses(body, heads):
    """For accumulators: names changed by += and -= (with the statements), names used in another way, names declared inside."""
    ch, uses, inside = {}, set(), set()
    for e in heads: uses |= names(e)
    for x in stmts(body):
        k = x[0]
        if k == "set" and x[2][0] == "var" and x[3] in ("+=", "-="):
            ch.setdefault(x[2][1], []).append(x)
            uses |= names(x[4])
            continue
        if k in ("let", "alias"): inside.add(x[2])
        if k in ("for", "each", "eachmut"): inside.add(x[3])
        if k == "enum": inside |= {x[3], x[4]}
        for e in stmt_exprs(x): uses |= names(e)
    return ch, uses, inside


class Tr:
    def __init__(s, fns, trace=False):
        s.fns = {f["name"]: f for f in fns}
        s.o, s.ind, s.nt = [], 0, 0
        s.checks = []                                     # line, kind, text, function, place (clauses: where it is owed)
        s.points = {}                                     # trace points: the expressions of the columns
        s.trace = trace
        s.clause = 0
        s.line = 0
        s.nj = 0

    # ---- output
    def w(s, x): s.o.append("    " * s.ind + x)

    def t(s):
        s.nt += 1
        return "z_%d" % s.nt

    def new(s, kind, text, place=None, line=None):
        s.checks.append((s.line if line is None else line, kind, piece(text), s.f["name"], place))
        return len(s.checks) - 1

    def ck(s, kind, text, cond):
        if s.clause:
            s.w("if not (%s): raise CF()" % cond)
            return
        i = s.new(kind, text)
        s.w("if %s: S[%d] = 1" % (cond, i))
        s.w("else: F(%d)" % i)

    def save(s, a, run=False):
        """The value of an atom now, whatever happens later."""
        if a.lstrip("(-").rstrip(")").isdigit() or a in ("True", "False") or (a[:2] == "z_" and a[2:].isdigit() and not run): return a
        t = s.t()
        s.w("%s = %s" % (t, "(%s)[:]" % a if run else a))
        return t

    def seq(s, es):
        """Several expressions from left to right; earlier values stay when a later one changes something."""
        out = []
        for i, e in enumerate(es):
            a = s.ex(e)
            if any(impure(q) for q in es[i + 1:]): a = s.save(a, is_run(ty(e)))
            out.append(a)
        return out

    # ---- expressions: code for the checks is written, the answer is a Python expression without effects
    def var(s, u):
        v = s.env.find(u)
        return v[2] if v[2] else u

    def ex(s, e):
        k = e[0]
        if k == "int": return str(e[1]) if e[1] >= 0 else "(%d)" % e[1]
        if k == "bool": return str(bool(e[1]))
        if k == "var": return s.var(e[1])
        if k == "res": return "res_"
        if k == "bin": return s.binop(e, *s.seq([e[2], e[3]]))
        if k == "cmp":
            a, b = s.seq([e[2], e[3]])
            return "(%s %s %s)" % (a, e[1], b)
        if k == "chain": return s.chain(e)
        if k in ("and", "or"):
            a = s.ex(e[1])
            mark, nt = len(s.o), s.nt
            t = s.t()
            s.w("%s = %s" % (t, a))
            s.w("if %s%s:" % ("" if k == "and" else "not ", t))
            s.ind += 1
            at = len(s.o)
            b = s.ex(e[2])
            if len(s.o) == at:
                del s.o[mark:]
                s.nt = nt
                s.ind -= 1
                return "(%s %s %s)" % (a, k, b)
            s.w("%s = %s" % (t, b))
            s.ind -= 1
            return t
        if k == "not": return "(not %s)" % s.ex(e[1])
        if k == "neg":
            a = s.ex(e[1])
            if e[1][0] == "int": return "(-%s)" % a
            t = s.t()
            s.w("%s = -%s" % (t, a))
            s.fits(e, t, ty(e))
            return t
        if k == "inv":
            a = s.ex(e[1])
            q = ty(e[1])
            return "(~%s)" % a if RANGE[q][0] < 0 else "(%d - %s)" % (RANGE[q][1], a)
        if k == "idx":
            r, i = s.seq([e[1], e[2]])
            i = s.save(i)
            s.ck("index", tx(e), "0 <= %s < len(%s)" % (i, r))
            t = s.t()
            s.w("%s = %s[%s]" % (t, r, i))
            return t
        if k == "idxe":
            r, i = s.seq([e[1], e[2]])
            i = s.save("len(%s) - %s" % (r, i))
            s.ck("index", tx(e), "0 <= %s < len(%s)" % (i, r))
            t = s.t()
            s.w("%s = %s[%s]" % (t, r, i))
            return t
        if k == "len": return "len(%s)" % s.ex(e[1])
        if k == "empty": return "(len(%s) == 0)" % s.ex(e[1])
        if k == "sorted":
            r = s.ex(e[1])
            return "all(%s[q_] <= %s[q_ + 1] for q_ in range(len(%s) - 1))" % (r, r, r)
        if k == "contains":
            r, a = s.seq([e[1], e[2]])
            return "(%s in %s)" % (a, r)
        if k == "sum":
            r = s.ex(e[1])
            t = s.t()
            s.w("%s = sum(%s)" % (t, r))
            s.w("if not (%d <= %s <= %d): raise Trap(-1)" % (MIN, t, MAX))
            return t
        if k == "maxd":
            r = s.ex(e[1])
            t = s.t()
            s.w("if len(%s): %s = %s(%s)" % (r, t, e[3], r))
            s.other(t, e[2], elem(ty(e[1])))
            return t
        if k == "find":
            r, a = s.seq([e[1], e[2]])
            t = s.t()
            s.w("if %s in %s: %s = %s.index(%s)" % (a, r, t, r, a))
            s.other(t, e[3], "int")
            return t
        if k == "part": return s.part(e)[0]
        if k == "meth":
            q = [e[2]] + list(e[3])
            a = [s.to(x, e[4], y) for x, y in zip(q, s.seq(q))]
            if e[1] in ("min", "max"): return "%s(%s, %s)" % (e[1], a[0], a[1])
            if e[1] == "clamp": return "max(%s, min(%s, %s))" % (a[1], a[2], a[0])
            if e[1] == "abs":
                s.w("if %s == %d: raise %s" % (a[0], RANGE[e[4]][0], "CF()" if s.clause else "Trap(-1)"))
                return "abs(%s)" % a[0]
            raise Exception("method " + e[1])
        if k == "call": return s.call(e)
        if k == "ifx":
            c = s.ex(e[1])
            t = s.t()
            s.w("if %s:" % c)
            for i, x in enumerate(e[2:4]):
                if i == 1: s.w("else:")
                s.ind += 1
                s.w("%s = %s" % (t, s.to(x, e[4], s.ex(x))))
                s.ind -= 1
            return t
        if k == "match": return s.match(e)
        if k in ("popd", "firstd", "lastd", "getd"):
            r = s.ex(e[1])
            t = s.t()
            if k == "getd":
                i = s.save(s.ex(e[2]))
                s.w("if 0 <= %s < len(%s): %s = %s[%s]" % (i, r, t, r, i))
            else: s.w("if len(%s): %s = %s" % (r, t, {"popd": r + ".pop()", "firstd": r + "[0]", "lastd": r + "[-1]"}[k]))
            s.other(t, e[-1], elem(ty(e[1])))
            return t
        if k in ("remove", "swrem"):
            r, i = s.seq([e[1], e[2]])
            i = s.save(i)
            t = s.t()
            s.w("if not (0 <= %s < len(%s)): raise Trap(-1)" % (i, r))
            if k == "remove": s.w("%s = %s.pop(%s)" % (t, r, i))
            else: s.w("%s = %s[%s]; %s[%s] = %s[-1]; %s.pop()" % (t, r, i, r, i, r, r))
            return t
        if k == "conv":
            a = s.save(s.ex(e[2]))
            s.fits(e, a, e[1], "convert")
            return a
        if k == "wrap": return s.wrapped(s.ex(e[2]), e[1])
        if k == "satu": return "max(%d, min(%d, %s))" % (RANGE[e[1]] + (s.ex(e[2]),))
        if k == "old": return s.old(e[1])
        if k == "field": return "%s.%s" % (s.ex(e[1]), e[2])
        if k == "list":
            q = elem(e[1])
            return "[%s]" % ", ".join(s.to(x, q, y) for x, y in zip(e[2], s.seq(e[2])))
        if k == "fill":
            a, n = s.seq([e[2], e[3]])
            a = s.save(s.to(e[2], elem(e[1]), a))
            n = s.save(n)
            # The proof says that a count is not negative; its size is tested by every program
            s.ck("count", tx(e), "0 <= %s" % n)
            s.ck("size", tx(e), "%s <= %d" % (n, 1 << 47))
            s.w("if %s > 5000: raise Fuel()" % n)
            return "[%s] * %s" % (a, n)
        if k == "quant": return s.quant(e)
        raise Exception("meaning of %r" % (e,))

    def other(s, t, e, want):
        s.w("else:")
        s.ind += 1
        s.w("%s = %s" % (t, s.to(e, want, s.ex(e))))
        s.ind -= 1

    def old(s, e):
        """A variable, its length or an element, with the values at the entry."""
        keep = s.env
        s.env = s.olds
        a = s.ex(e)
        s.env = keep
        return a

    def quant(s, e):
        _, how, u, lo, hi, body = e
        a, b = s.seq([lo, hi])
        t = s.t()
        s.w("%s = %s" % (t, how == "forall"))
        env = Env(s.env)
        env.v[u] = ("int", False, None)
        s.w("for %s in range(%s, %s):" % (u, a, b))
        keep, s.env = s.env, env
        s.ind += 1
        c = s.ex(body)
        s.w("if %s%s: %s = %s; break" % ("not " if how == "forall" else "", c, t, how != "forall"))
        s.ind -= 1
        s.env = keep
        return t

    def match(s, e):
        v = s.save(s.ex(e[1]))
        t = s.t()
        for i, (p, x) in enumerate(e[2]):
            if p[0] == "lit": c = "%s in (%s,)" % (v, ", ".join(map(str, p[1])))
            elif p[0] == "rng": c = "%d <= %s <= %d" % (p[1], v, p[2])
            else: c = "True"
            s.w("%s %s:" % ("elif" if i else "if", c))
            s.ind += 1
            s.w("%s = %s" % (t, s.to(x, e[3], s.ex(x))))
            s.ind -= 1
        return t

    def part(s, e):
        """The part and its limits."""
        q = [x for x in e[1:4] if x is not None]
        a = s.seq(q)
        r = a.pop(0)
        lo = s.save(a.pop(0)) if e[2] is not None else "0"
        hi = s.save(a.pop(0)) if e[3] is not None else "len(%s)" % r
        if e[4]: hi = s.save("%s + 1" % hi)
        s.ck("slice", tx(e), "0 <= %s <= %s <= len(%s)" % (lo, hi, r))
        t = s.t()
        s.w("%s = %s[%s:%s]" % (t, r, lo, hi))
        return t, r, lo, hi

    def chain(s, e):
        xs = e[1]
        a = s.save(s.ex(xs[0]))
        t = s.t()
        depth = 0
        for i in range(1, len(xs), 2):
            b = s.save(s.ex(xs[i + 1]))
            s.w("%s = %s %s %s" % (t, a, xs[i], b))
            a = b
            if i + 2 < len(xs):
                s.w("if %s:" % t)
                s.ind += 1
                depth += 1
        s.ind -= depth
        return t

    def fits(s, e, t, q, kind="overflow", text=None):
        s.ck(kind, text or tx(e), "%d <= %s <= %d" % (RANGE[q][0], t, RANGE[q][1]))

    def wrapped(s, a, q):
        lo, hi = RANGE[q]
        n = hi - lo + 1
        if lo == 0: return "((%s) & %d)" % (a, hi)
        return "((((%s) + %d) & %d) - %d)" % (a, -lo, n - 1, -lo)

    def to(s, e, want, a):
        """The value a of e where the type `want` is wanted."""
        have = ty(e)
        if have == want or not is_int(want) or not is_int(have): return a
        if e[0] == "int" and RANGE[want][0] <= e[1] <= RANGE[want][1]: return a
        if RANGE[want][0] <= RANGE[have][0] and RANGE[have][1] <= RANGE[want][1]: return a
        a = s.save(a)
        s.fits(e, a, want, "convert")
        return a

    def binop(s, e, a, b, text=None, res=None):
        """e = (bin, op, a, b, type of the result)"""
        op, q = e[1], e[4]
        text = text or tx(e)
        if op in ("+", "-", "*"):
            t = s.t()
            s.w("%s = %s %s %s" % (t, a, op, b))
            s.fits(e, t, q, text=text)
            return t
        if op in ("/", "%"):
            a, b = s.save(a), s.save(b)
            s.ck("division", text, "%s != 0" % b)
            t = s.t()
            if op == "/":
                s.w("%s = %s // %s if (%s >= 0) == (%s > 0) else -((-%s) // %s)" % (t, a, b, a, b, a, b))
                if q == "int": s.fits(e, t, q, text=text)
            else: s.w("%s = %s %% abs(%s) if %s >= 0 else -((-%s) %% abs(%s))" % (t, a, b, a, a, b))
            return t
        if op in ("<<", ">>"):
            a, b = s.save(a), s.save(b)
            s.ck("shift", text, "0 <= %s < %d" % (b, BITS[q]))
            t = s.t()
            s.w("%s = %s" % (t, s.wrapped("%s << %s" % (a, b), q) if op == "<<" else "%s >> %s" % (a, b)))
            return t
        if op in ("&", "|", "^"): return "(%s %s %s)" % (a, op, b)
        if op in ("+%", "-%", "*%"): return s.wrapped("%s %s %s" % (a, op[0], b), q)
        if op in ("+|", "-|", "*|"): return "max(%d, min(%d, %s %s %s))" % (RANGE[q] + (a, op[0], b))
        raise Exception("operator " + op)

    # ---- calls
    def call(s, e):
        g = s.fns[e[1]]
        args = e[2]
        later = [any(impure(q[1] if q[0] == "mut" else q) for q in args[i + 1:]) for i in range(len(args))]
        py, back = [], []
        for i, (a, (pn, pt, pm)) in enumerate(zip(args, g["params"])):
            if a[0] != "mut":
                x = s.to(a, pt, s.ex(a))
                py.append(s.save(x, is_run(pt)) if later[i] else x)
                continue
            p = a[1]
            if is_run(pt):
                if p[0] == "part":
                    t, r, lo, hi = s.part(p)
                    py.append(t)
                    back.append("%s[%s:%s] = %s" % (r, lo, hi, t))
                elif p[0] == "idx":
                    r, i2 = s.seq([p[1], p[2]])
                    i2 = s.save(i2)
                    s.ck("index", tx(p), "0 <= %s < len(%s)" % (i2, r))
                    py.append("%s[%s]" % (r, i2))
                else: py.append(s.ex(p))
            else:
                get, put = s.place(p)
                py.append(get)
                back.append(("s", put))
        if g["requires"]:
            c = "r_%s(%s)" % (g["name"], ", ".join(py))
            if s.clause: s.w("if not %s: raise CF()" % c)
            else:
                i = s.new("requires", tx(e))
                s.w("if %s: S[%d] = 1" % (c, i))
                s.w("else: F(%d)" % i)
        res = s.t()
        outs = [res]
        for b in back:
            if b[0] == "s": outs.append(s.t())
        s.w("%s = f_%s(%s)" % (", ".join(outs), g["name"], ", ".join(py)))
        j = 1
        for b in back:
            if b[0] == "s":
                s.w(b[1] % outs[j])
                j += 1
            else: s.w(b)
        return res

    def place(s, p):
        """(Python text that reads the place, statement with %s that stores into it); indices are computed and checked here."""
        if p[0] == "var": return s.var(p[1]), s.var(p[1]) + " = %s"
        if p[0] in ("idx", "idxe"):
            i = s.save(s.ex(p[2]))
            r = s.ex(p[1])
            if p[0] == "idxe": i = s.save("len(%s) - %s" % (r, i))
            s.ck("index", tx(p), "0 <= %s < len(%s)" % (i, r))
            q = "%s[%s]" % (r, i)
            return q, q.replace("%", "%%") + " = %s"
        if p[0] == "field":
            a, _ = s.place(p[1])
            return a + "." + p[2], a + "." + p[2] + " = %s"
        raise Exception("place %r" % (p,))

    # ---- functions
    def fn(s, f):
        s.f = f
        s.env = Env()
        s.olds = Env()
        s.loops = []                                      # open loops: [number, label, totals opened here]
        s.tot = {}                                        # open totals: name -> list of checks
        ps = [n for n, _, _ in f["params"]]
        for n, t, m in f["params"]:
            s.env.v[n] = (t, m, None)
            s.olds.v[n] = (t, False, "o_" + n if m else None)
        if f["requires"]:
            s.w("def r_%s(%s):" % (f["name"], ", ".join(ps)))
            s.ind += 1
            s.clause += 1
            s.w("try:")
            s.ind += 1
            for c in f["requires"]:
                s.line = c[0]
                s.w("if not %s: return False" % s.ex(c[1]))
            s.w("return True")
            s.ind -= 1
            s.w("except CF: return False")
            s.clause -= 1
            s.ind -= 1
        s.w("def f_%s(%s):" % (f["name"], ", ".join(ps)))
        s.ind += 1
        for n, t, m in f["params"]:
            if m: s.w("o_%s = %s%s" % (n, n, "[:]" if is_run(t) else ""))
        s.w("j_ = 0")
        s.exits = 0
        if not s.block(f["body"]): s.leave(None, "end")
        s.ind -= 1

    def leave(s, e, place):
        """return e, or the end of the body"""
        r = "None"
        if e is not None:
            r = s.to(e, s.f["ret"], s.ex(e))
            if s.f["ensures"] or s.trace or any(l[2] for l in s.loops):
                s.w("res_ = " + ("(%s)[:]" % r if is_run(s.f["ret"]) else r))
                r = "res_"
        for l in reversed(s.loops): s.close(l)
        s.exits += 1
        if s.trace:
            cols = [("res", s.f["ret"])] if s.f["ret"] and is_int(s.f["ret"]) else []
            for n, t, m in s.f["params"]:
                v = ("var", n, t)
                if is_run(t):
                    cols.append(("len", v))
                    if m: cols.append(("old", ("len", v)))
                elif is_int(t):
                    cols.append(v)
                    if m: cols.append(("old", v))
            env, s.env = s.env, s.fenv()
            s.point("ret_" + s.f["name"], cols)
            s.env = env
        env, s.env = s.env, s.fenv()
        for c in s.f["ensures"]: s.clause_check(c, "ensures", place)
        s.env = env
        muts = [n for n, t, m in s.f["params"] if m and not is_run(t)]
        s.w("return " + ", ".join([r] + muts) if muts else "return " + r)

    def fenv(s):
        """The names of the parameters alone, for clauses of the function."""
        e = Env()
        for n, t, m in s.f["params"]: e.v[n] = (t, m, None)
        return e

    def clause_check(s, c, kind, place):
        keep = s.line
        s.line = c[0]
        i = s.new(kind, tx(c[1]), place)
        s.clause += 1
        q = s.t()
        s.w("try:")
        s.ind += 1
        s.w("%s = %s" % (q, s.ex(c[1])))
        s.ind -= 1
        s.w("except CF: %s = False" % q)
        s.clause -= 1
        s.w("if %s: S[%d] = 1" % (q, i))
        s.w("else: F(%d)" % i)
        s.line = keep

    # ---- statements; the answer: nothing behind it is reached
    def block(s, b, names_=()):
        s.env = Env(s.env)
        for u, v in names_: s.env.v[u] = v
        out = False
        for x in b:
            if out: break
            out = s.st(x)
        if not b: s.w("pass")
        s.env = s.env.up
        return out

    def st(s, x):
        k = x[0]
        s.line = x[1]
        if k == "trace":
            s.point(x[2], None)
            return False
        if k == "let":
            q = x[3]
            a = s.to(x[4], q, s.ex(x[4]))
            s.w("%s = %s" % (x[2], "(%s)[:]" % a if is_run(q) else a))
            s.env.v[x[2]] = (q, x[5], None)
            return False
        if k == "set": s.set(x) ; return False
        if k in ("swap2", "exch"):
            if k == "swap2":
                idx = []
                for p in (x[2], x[3]): idx.append(s.save(s.ex(p[2])) if p[0] == "idx" else None)
                vals = []
                for p, i in ((x[3], idx[1]), (x[2], idx[0])):
                    if p[0] == "idx":
                        i = s.save(s.ex(p[2]))
                        r = s.ex(p[1])
                        s.ck("index", tx(p), "0 <= %s < len(%s)" % (i, r))
                        vals.append(s.save("%s[%s]" % (r, i)))
                    else: vals.append(s.save(s.ex(p)))
                for p, i, v in zip((x[2], x[3]), idx, vals):
                    if p[0] == "idx":
                        r = s.ex(p[1])
                        s.ck("index", tx(p), "0 <= %s < len(%s)" % (i, r))
                        s.w("%s[%s] = %s" % (r, i, v))
                    else: s.w("%s = %s" % (s.var(p[1]), v))
            else:
                a, pa = s.place(x[2])
                b, pb = s.place(x[3])
                u, v = s.save(a), s.save(b)
                s.w(pa % v)
                s.w(pb % u)
            return False
        if k == "par":
            idx = [s.save(s.ex(p[2])) if p[0] == "idx" else None for p in x[2]]
            vals = [s.save(s.to(v, ty(p), a)) for p, v, a in zip(x[2], x[3], s.seq(x[3]))]
            for p, i, v in zip(x[2], idx, vals):
                if p[0] == "idx":
                    r = s.ex(p[1])
                    s.ck("index", tx(p), "0 <= %s < len(%s)" % (i, r))
                    s.w("%s[%s] = %s" % (r, i, v))
                else: s.w("%s = %s" % (s.var(p[1]), v))
            return False
        if k == "alias":
            p = x[3]
            i = s.save(s.ex(p[2]))
            r = s.ex(p[1])
            if p[0] == "idxe": i = s.save("len(%s) - %s" % (r, i))
            s.ck("index", tx(p), "0 <= %s < len(%s)" % (i, r))
            j = s.t()
            s.w("%s = %s" % (j, i))
            s.env.v[x[2]] = (elem(ty(p[1])), True, "%s[%s]" % (r, j))
            return False
        if k == "do":
            a = s.ex(x[2])
            return False
        if k == "m": s.method(x) ; return False
        if k == "return": s.leave(x[2], x[1]) ; return True
        if k in ("break", "continue"): s.jump(x) ; return True
        if k == "assert":
            c = s.ex(x[2])
            i = s.new("assert", stext(x))
            s.w("if %s: S[%d] = 1" % (c, i))
            s.w("else: F(%d)" % i)
            return False
        if k == "probe":
            s.w("if not D[%d]:" % x[2])
            s.ind += 1
            s.w("try:")
            s.ind += 1
            c = s.ex(x[3])
            i = s.new("assert", "assert " + tx(x[3]))
            s.w("if %s: S[%d] = 1" % (c, i))
            s.w("else: F(%d)" % i)
            s.ind -= 1
            s.w("except Trap: D[%d] = 1" % x[2])
            s.ind -= 1
            return False
        if k == "if":
            s.w("if %s:" % s.ex(x[2]))
            s.ind += 1
            a = s.block(x[3])
            s.ind -= 1
            b = False
            if x[4] is not None:
                s.w("else:")
                s.ind += 1
                b = s.block(x[4])
                s.ind -= 1
            return a and b
        if k in ("while", "loop", "for", "each", "enum", "eachmut"): return s.loop(x)
        raise Exception("statement %r" % (x,))

    def method(s, x):
        _, _, m, p, args = x
        q = elem(ty(p))
        a = []
        for i, e in enumerate(args):
            v = s.ex(e)
            if m == "push" or i == 1 and m in ("insert", "resize") or m == "fill": v = s.to(e, q, v)
            a.append(s.save(v) if i + 1 < len(args) else v)
        r = s.ex(p)
        if m == "push": s.w("%s.append(%s)" % (r, a[0]))
        elif m == "pop": s.w("if len(%s): %s.pop()" % (r, r))
        elif m == "clear": s.w("%s.clear()" % r)
        elif m == "reverse": s.w("%s.reverse()" % r)
        elif m == "sort": s.w("%s.sort()" % r)
        elif m == "fill": s.w("%s[:] = [%s] * len(%s)" % (r, a[0], r))
        elif m == "truncate":
            n = s.save(a[0])
            i = s.new("requires", stext(x))
            s.w("if %s >= 0: S[%d] = 1" % (n, i))
            s.w("else: F(%d)" % i)
            s.w("del %s[%s:]" % (r, n))
        elif m == "swap":
            i, j = s.save(a[0]), s.save(a[1])
            s.w("if not (0 <= %s < len(%s) and 0 <= %s < len(%s)): raise Trap(-1)" % (i, r, j, r))
            s.w("%s[%s], %s[%s] = %s[%s], %s[%s]" % (r, i, r, j, r, j, r, i))
        elif m == "insert":
            i = s.save(a[0])
            s.w("if not (0 <= %s <= len(%s)): raise Trap(-1)" % (i, r))
            s.w("%s.insert(%s, %s)" % (r, i, a[1]))
        elif m in ("remove", "swap_remove"):
            i = s.save(a[0])
            s.w("if not (0 <= %s < len(%s)): raise Trap(-1)" % (i, r))
            if m == "swap_remove": s.w("%s[%s] = %s[-1]; %s.pop()" % (r, i, r, r))
            else: s.w("%s.pop(%s)" % (r, i))
        elif m == "extend": s.w("%s.extend(%s)" % (r, a[0]))
        elif m == "resize":
            n = s.save(a[0])
            s.w("if %s < 0: raise Trap(-1)" % n)
            s.w("if %s > 5000: raise Fuel()" % n)
            s.w("%s[%s:] = [%s] * (%s - len(%s))" % (r, n, a[1], n, r))
        else: raise Exception("method " + m)

    def set(s, x):
        _, _, p, op, e = x
        q = ty(p)
        if p[0] == "var" and p[1] in s.tot and op in ("+=", "-="):
            a = s.ex(e)
            i = s.new("overflow", stext(x))
            s.tot[p[1]].append(i)
            v = s.var(p[1])
            s.w("%s %s %s; x_%s |= %d" % (v, op, a, p[1], 1 << (len(s.tot[p[1]]) - 1)))
            return
        idx = None
        if p[0] in ("idx", "idxe"): idx = s.save(s.ex(p[2]))
        v = s.ex(e)
        if op == "=": v = s.save(s.to(e, q, v), is_run(q)) if idx is not None else s.to(e, q, v)
        elif not (p[0] == "var"): v = s.save(v)
        if idx is not None:
            r = s.ex(p[1])
            if p[0] == "idxe": idx = s.save("len(%s) - %s" % (r, idx))
            s.ck("index", tx(p), "0 <= %s < len(%s)" % (idx, r))
            get, put = "%s[%s]" % (r, idx), "%s[%s] = " % (r, idx)
        else:
            get = s.place(p)[0]
            put = get + " = "
        if op == "=":
            s.w(put + ("(%s)[:]" % v if is_run(q) else v))
            return
        o = op[:-1]
        both = q if o in ("<<", ">>") else wide(q, e, o)
        t = s.binop(("bin", o, p, e, both), get, v, text=stext(x))
        if RANGE[both][0] < RANGE[q][0] or RANGE[both][1] > RANGE[q][1]:
            t = s.save(t)
            s.fits(None, t, q, "convert", stext(x))
        s.w(put + t)

    # ---- loops
    def jump(s, x):
        k, _, label = x
        n = len(s.loops) - 1
        while label is not None and s.loops[n][1] != label: n -= 1
        if n == len(s.loops) - 1: s.w(k) ; return
        s.nj += 1
        for l in s.loops[n + 1:]: l[3].append((s.nj, s.loops[n][0], k))
        s.w("j_ = %d" % s.nj)
        s.w("break")

    def close(s, l):
        """The loop l ends: its totals have to fit."""
        for u in l[2]:
            q = s.env.find(u)[0] if u not in s.total_types else s.total_types[u]
            v = l[4][u]
            s.w("if x_%s: TOT(%d <= %s <= %d, x_%s, T%d_%s)" % (u, RANGE[q][0], v, RANGE[q][1], u, l[0], u))

    total_types = {}

    def loop(s, x):
        k, _, label = x[:3]
        invs, body = x[-2], x[-1]
        heads = [c[1] for c in invs] + ([x[3]] if k == "while" else [])
        # what is computed once before the loop
        names_ = []
        if k == "for":
            lo, hi = s.seq([x[4], x[5]])
            c = s.t()
            s.w("%s = %s" % (c, lo))
            h = s.t()
            s.w("%s = %s%s" % (h, hi, " + 1" if x[6] else ""))
            names_ = [(x[3], ("int", False, None))]
        if k in ("each", "enum"):
            r = s.ex(x[4] if k == "each" else x[5])
            run = s.t()
            s.w("%s = (%s)[:]" % (run, r))
            q = elem(ty(x[4] if k == "each" else x[5]))
            c = s.t()
            s.w("%s = 0" % c)
            names_ = [(x[3], (q, False, None))] if k == "each" else [(x[3], ("int", False, None)), (x[4], (q, False, None))]
        if k == "eachmut":
            r = s.ex(x[4])
            c = s.t()
            s.w("%s = 0" % c)
            i = s.t()
            names_ = [(x[3], (elem(ty(x[4])), True, "%s[%s]" % (r, i)))]
        # totals
        s.nj += 1
        me = [s.nj, label, [], [], {}]
        if k == "for" or Opt.while_totals:
            ch, uses, inside = changes_and_uses(body, heads)
            inside |= {u for u, _ in names_}
            for u in ch:
                if u not in uses and u not in inside and u not in s.tot:
                    me[2].append(u)
                    me[4][u] = s.var(u)
                    s.total_types = dict(s.total_types)
                    s.total_types[u] = s.env.find(u)[0]
                    s.tot[u] = []
                    s.w("x_%s = 0" % u)
        s.loops.append(me)
        s.w("while True:")
        s.ind += 1
        s.w("U[0] -= 1")
        s.w("if U[0] < 0: raise Fuel()")
        if k == "for": s.w("%s = %s" % (x[3], c))
        env = s.env
        if k == "for":
            s.env = Env(env)
            s.env.v[x[3]] = names_[0][1]
        if s.trace: s.point("head_%d" % id(x), None, x)
        for q_ in invs:
            if not q_[2:]: s.clause_check(q_, "invariant", "head")
        s.env = env
        s.line = x[1]
        if k == "while":
            s.w("if not %s: break" % s.ex(x[3]))
        if k == "for":
            s.w("if not (%s < %s): break" % (c, h))
            s.w("%s += 1" % c)
        if k in ("each", "enum"):
            s.w("if %s >= len(%s): break" % (c, run))
            if k == "enum": s.w("%s = %s" % (x[3], c))
            s.w("%s = %s[%s]" % (x[3] if k == "each" else x[4], run, c))
            s.w("%s += 1" % c)
        if k == "eachmut":
            s.w("if %s >= len(%s): break" % (c, r))
            s.w("%s = %s" % (i, c))
            s.w("%s += 1" % c)
        s.block(body, names_)
        s.ind -= 1
        s.loops.pop()
        s.line = x[1]
        s.close(me)
        for u in me[2]:
            s.tables.append("T%d_%s = %r" % (me[0], u, tuple(s.tot.pop(u))))
        for j, target, how in me[3]:
            if s.loops and s.loops[-1][0] == target: s.w("if j_ == %d: j_ = 0; %s" % (j, how))
            else: s.w("if j_ == %d: break" % j)
        return False

    tables = []

    # ---- trace points
    def point(s, pid, cols, loop=None):
        if cols is None:
            cols = []
            for u, v in s.env.visible():
                if name_of(u) == "g": continue
                e = ("var", u, v[0])
                if is_int(v[0]) or v[0] == "bool":
                    if u not in s.tot: cols.append(e)
                elif is_run(v[0]): cols.append(("len", e))
        s.points[pid] = cols
        if not cols: return
        keep, s.clause = s.clause, 1
        a = [s.ex(c) for c in cols]
        s.clause = keep
        s.w("P(%r, (%s,))" % (pid, ", ".join(a)))

    def program(s):
        s.tables = []
        for f in s.fns.values(): s.fn(f)
        return "\n".join(s.o + s.tables) + "\n"


def wide(q, e, op):
    """The type in which `place op= e` is computed."""
    h = ty(e)
    if op in ("+", "-", "*", "/", "%"): return "u64" if "u64" in (q, h) else "int"
    if e[0] == "int": return q if RANGE[q][0] <= e[1] <= RANGE[q][1] else "int"
    if q == h: return q
    return "int"


ZERO = bytes(1000)


class Prog:
    """A program that can run: functions f_NAME, r_NAME, the checks and what happened to them."""

    def __init__(s, fns, trace=False):
        tr = Tr(fns, trace)
        s.src = tr.program()
        s.checks, s.points = tr.checks, tr.points
        s.S, s.FL, s.D, s.U, s.samples = bytearray(len(s.checks) + 1), {}, bytearray(1000), [0], {}
        s.cur = None
        S, FL, me = s.S, s.FL, s

        def F(i):
            if i not in FL: FL[i] = me.cur
            raise Trap(i)

        def TOT(ok, mask, ids):
            first = None
            for b, i in enumerate(ids):
                if mask >> b & 1:
                    if ok: S[i] = 1
                    elif i not in FL: FL[i] = me.cur
                    if first is None: first = i
            if not ok: raise Trap(first)

        def P(pid, row):
            l = s.samples.setdefault(pid, [])
            if len(l) < 400: l.append(row)
        s.g = {"S": S, "F": F, "TOT": TOT, "D": s.D, "U": s.U, "P": P, "Trap": Trap, "CF": CF, "Fuel": Fuel}
        exec(compile(s.src, "generated", "exec"), s.g)

    def run(s, f, args, fuel=400):
        """Runs f with copies of args. The answer: ('ok', result), ('trap', number of the check), ('fuel',) or None = the `requires` are false."""
        a = [x[:] if isinstance(x, list) else x for x in args]
        s.cur = (f["name"], args)
        s.U[0] = fuel
        s.D[:] = ZERO
        if f["requires"]:
            if not s.g["r_" + f["name"]](*a): return None
        try:
            r = s.g["f_" + f["name"]](*a)
            s.after = a
            return ("ok", r)
        except Trap as e: return ("trap", e.args[0])
        except Fuel: return ("fuel",)
