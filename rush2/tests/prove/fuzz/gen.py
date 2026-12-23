"""Random programs for the prover: functions over numbers, truth values, bytes and runs, with loops, jumps, calls and changes in all places."""
import random
from ast2 import *

V = lambda u, t: ("var", u, t)
I = lambda n: ("int", n)


def bt(op, a, b):
    """Type of a op b."""
    x, y = ty(a), ty(b)
    if op in ("<<", ">>"): return x
    if op in ("+", "-", "*", "/", "%"): return "u64" if "u64" in (x, y) else "int"
    if a[0] == "int" and b[0] != "int": return y if RANGE[y][0] <= a[1] <= RANGE[y][1] else "int"
    if b[0] == "int" and a[0] != "int": return x if RANGE[x][0] <= b[1] <= RANGE[x][1] else "int"
    return x if x == y else "int"


def B(op, a, b): return ("bin", op, a, b, bt(op, a, b))


class Gen:
    def __init__(s, seed, **cfg):
        s.r = random.Random(seed)
        s.cfg = dict(stmts=(3, 9), depth=3, calls=0.5, jumps=0.5, reqs=0.8, u8=0.35, bools=0.25, extra=0.3)
        s.cfg.update(cfg)
        s.fns = []
        s.nf = 0

    # ---- helpers
    def p(s, x): return s.r.random() < x
    def pick(s, xs): return s.r.choice(xs)

    def wpick(s, pairs):
        t = sum(w for w, _ in pairs)
        x = s.r.random() * t
        for w, v in pairs:
            x -= w
            if x < 0: return v
        return pairs[-1][1]

    def fresh(s, base):
        s.count[base] = s.count.get(base, 0) + 1
        n = s.count[base]
        return base if n == 1 else base + str(n)

    # ---- scopes: name, type, may change, usable
    def vis(s, want=None):
        out, seen = [], set()
        for sc in reversed(s.scopes):
            for v in reversed(sc):
                n = name_of(v[0])
                if n in seen: continue
                seen.add(n)
                if v[0] not in s.locked and (want is None or want(v)): out.append(v)
        return out

    def ints(s, t=None): return s.vis(lambda v: is_int(v[1]) and v[0] != "g" and (t is None or v[1] == t))
    def runs(s): return s.vis(lambda v: is_run(v[1]))
    def add(s, u, t, m): s.scopes[-1].append((u, t, m))

    # ---- expressions
    def const(s):
        return I(s.wpick([(5, 0), (6, 1), (4, 2), (2, 3), (1, 4), (1, 5), (1, 7), (1, 8), (1, 10), (0.6, -1), (0.4, 100), (0.3, 255), (0.2, 256), (0.2, 1000)]))

    def small(s): return I(s.wpick([(6, 1), (3, 2), (1, 3), (0.5, 4), (0.5, 7), (0.5, 8)]))

    def run(s):
        """A run to read from."""
        rs = s.runs()
        if not rs: return None
        u, t, _ = s.pick(rs)
        return V(u, t)

    def ivar(s, t=None):
        vs = s.ints(t)
        if not vs: return s.const()
        # names that came last are more interesting
        k = min(int(s.r.expovariate(0.35)), len(vs) - 1)
        v = vs[k]
        return V(v[0], v[1])

    def index(s, run):
        """An index that is often right."""
        good = [i for i, r in s.known if r == run and all(n not in s.locked for n in names(i)) and s.seen(i)]
        x = s.r.random()
        if good and x < 0.62: return s.pick(good)
        if good and x < 0.75: return B(s.pick("+-"), s.pick(good), s.small())
        if x < 0.90:
            v = s.ivar("int")
            return v
        if x < 0.94: return s.const()
        if x < 0.97: return B("-", ("len", run), s.small())
        return s.int(1)

    def seen(s, e):
        vs = {v[0] for v in s.vis()}
        return names(e) <= vs

    def int(s, d):
        x = s.r.random()
        if d <= 0 or x < 0.34: return s.ivar()
        if x < 0.44: return s.const()
        if x < 0.60: return B(s.pick("+-"), s.ivar(), s.small())
        if x < 0.66:
            r = s.run()
            if r: return ("len", r) if s.p(0.6) else B("-", ("len", r), s.small())
        if x < 0.74:
            r = s.run()
            if r: return ("idx", r, s.index(r)) if s.p(0.93) else ("idxe", r, s.small())
        if x < 0.84: return B(s.wpick([(5, "+"), (4, "-"), (1.5, "*")]), s.int(d - 1), s.int(d - 1))
        if x < 0.89: return s.divide(d)
        if x < 0.92:
            m = s.pick(["min", "max", "abs", "clamp"])
            a = s.ivar("int")
            if a[0] == "int": return a
            if m == "abs": return ("meth", "abs", a, (), "int")
            if m == "clamp":
                lo = s.const()
                return ("meth", "clamp", a, (lo, I(lo[1] + s.small()[1]) if s.p(0.8) or s.cfg.get("decided") else s.int(d - 1)), "int")
            return ("meth", m, a, (s.int(d - 1),), "int")
        if x < 0.935: return ("ifx", s.cond(d - 1), s.int(d - 1), s.int(d - 1), "int")
        if x < 0.955: return s.bits(d)
        if x < 0.965:
            op = s.pick(["+%", "-%", "*%", "+|", "-|", "*|"])
            return B(op, s.ivar(), s.int(d - 1) if s.p(0.5) else s.const())
        if x < 0.985:
            r = s.run()
            if r:
                k = s.pick(["firstd", "lastd", "getd", "getd"])
                dflt = s.const() if s.p(0.7) else s.ivar(elem(ty(r)))
                if ty(dflt) != elem(ty(r)) and dflt[0] != "int": dflt = s.pick([I(0), I(1)])
                if elem(ty(r)) != "int" and dflt[0] == "int" and not 0 <= dflt[1] <= 255: dflt = I(0)
                if k == "getd": return ("getd", r, s.index(r), dflt)
                if k == "maxd": return ("maxd", r, dflt, s.pick(["max", "min"]))
                if k == "find":
                    if elem(ty(r)) != "int": return ("len", r)
                    return ("find", r, s.ivar("int"), s.pick([I(0), I(-1), ("len", r)]))
                return (k, r, dflt)
        return s.ivar()

    def divide(s, d):
        op = s.pick("/%%")
        a = s.int(d - 1)
        x = s.r.random()
        r = s.run()
        if x < 0.55: return B(op, a, s.pick([I(2), I(2), I(3), I(4), I(7), I(8), I(10), I(-2), I(-1)]))
        if x < 0.75 and r: return B(op, a, ("len", r))
        return B(op, a, s.ivar())

    def bits(s, d):
        x = s.r.random()
        a = s.ivar()
        if a[0] == "int": return a
        if x < 0.35: return B("&", a, s.pick([I(1), I(3), I(7), I(15), I(255), I(6), s.ivar()]))
        if x < 0.45: return B(s.pick("|^"), a, s.pick([I(1), I(3), I(7), s.ivar()]))
        if x < 0.70: return B(">>", a, s.pick([I(1), I(2), I(3), s.ivar()]))
        if x < 0.95: return B("<<", a, s.pick([I(1), I(2), I(3), s.ivar()]))
        return ("inv", a)

    def byte(s, d):
        """An expression of type u8, or one that is converted by itself."""
        x = s.r.random()
        vs = s.ints("u8")
        if vs and x < 0.35: return V(s.pick(vs)[0], "u8")
        if x < 0.45: return I(s.pick([0, 1, 2, 7, 100, 200, 255]))
        e = s.int(d)
        if ty(e) == "u8": return e
        if x < 0.60: return B("&", e, s.pick([I(255), I(127), I(15)]))
        if x < 0.75: return ("conv", "u8", e)
        if x < 0.85: return ("wrap", "u8", e)
        if x < 0.92: return ("satu", "u8", e)
        return e

    def cond(s, d):
        x = s.r.random()
        if d <= 0 or x < 0.50:
            a = s.ivar() if s.p(0.8) else s.int(1)
            b = s.wpick([(4, s.ivar()), (3, s.const()), (2, s.int(1))])
            if s.p(0.15):
                r = s.run()
                if r: b = ("len", r)
            if a[0] == "int" and b[0] == "int": a = s.ivar()
            return ("cmp", s.wpick([(4, "<"), (3, "<="), (2, ">"), (2, ">="), (2, "=="), (1.5, "!=")]), a, b)
        if x < 0.62:
            r = s.run()
            if r: return s.inside(s.ivar("int") if s.p(0.8) else s.int(1), r, s.p(0.15))
        if x < 0.68:
            bs = s.vis(lambda v: v[1] == "bool")
            if bs:
                b = V(s.pick(bs)[0], "bool")
                return ("not", b) if s.p(0.4) else b
        if x < 0.78: return ("and", s.cond(d - 1), s.cond(d - 1))
        if x < 0.88: return ("or", s.cond(d - 1), s.cond(d - 1))
        if x < 0.92: return ("not", s.cond(d - 1))
        if x < 0.95:
            r = s.run()
            if r: return ("empty", r) if s.p(0.6) else ("contains", r, s.ivar(elem(ty(r))) if elem(ty(r)) == "int" else I(3))
        return ("chain", (s.const() if s.p(0.7) else s.ivar(), s.pick(["<", "<="]), s.ivar(), s.pick(["<", "<="]), s.int(1)))

    def inside(s, i, r, off=False):
        """i is a position of r, or nearly."""
        op = "<=" if off else "<"
        n = ("len", r)
        x = s.r.random()
        if x < 0.45: return ("and", ("cmp", "<=", I(0), i), ("cmp", op, i, n))
        if x < 0.80: return ("chain", (I(0), "<=", i, op, n))
        if x < 0.90: return ("and", ("cmp", ">=", i, I(0)), ("cmp", op, i, n))
        return ("cmp", op, i, n)

    # ---- statements
    def block(s, n, d, fact=None):
        s.scopes.append([])
        keep = len(s.known)
        if fact: s.known += fact
        out = []
        for _ in range(n):
            q = s.stmt(d)
            for x in q:
                out.append(x)
                if x[0] in ("return", "break", "continue"): break
            if out and out[-1][0] in ("return", "break", "continue"): break
        del s.known[keep:]
        s.scopes.pop()
        return out

    def few(s, d): return s.r.randint(1, 3 if d > 1 else 2)

    def stmt(s, d):
        x = s.r.random()
        if x < 0.20: return s.let(d)
        if x < 0.46: return s.assign(d)
        if x < 0.56: return s.change(d)
        if d > 0:
            if x < 0.74: return s.branch(d)
            if x < 0.90 and s.nl < 3: return s.loop(d)
        if x < 0.94 and s.fns and s.p(s.cfg["calls"]): return s.callst(d)
        if x < 0.97: return [["assert", 0, s.cond(1)]]
        return s.assign(d)

    def let(s, d):
        x = s.r.random()
        m = s.p(0.55)
        if x < 0.08:
            r = s.run()
            if r:
                e = s.part(r)
                t = "List<%s>" % elem(ty(r)) if m else "[%s]" % elem(ty(r))
                return s.named(s.fresh("w"), t, e, m)
        if x < 0.13:
            t = s.pick(["int", "int", "u8"])
            n = s.pick([I(s.r.randint(0, 5)), s.ivar(), s.int(1)])
            return s.named(s.fresh("fs"), "List<%s>" % t if m else "[%s]" % t, ("fill", "[%s]" % t, s.const8(t), n), m, t != "int")
        if x < 0.16:
            t = "int"
            return s.named(s.fresh("ls"), "List<int>" if m else "[int]", ("list", "[int]", tuple(s.int(1) for _ in range(s.r.randint(1, 4)))), m)
        if x < 0.24: return s.named(s.fresh("q"), "bool", s.cond(1), m)
        if x < 0.36 and s.p(s.cfg["u8"] * 2): return s.named(s.fresh("u"), "u8", s.byte(1), m, True)
        e = s.int(2)
        t = ty(e)
        return s.named(s.fresh("t"), t, e, m)

    def const8(s, t): return I(s.pick([0, 0, 1, 7, 255])) if t == "u8" else s.const()

    def named(s, u, t, e, m, written=False):
        s.add(u, t, m)
        return [["let", 0, u, t, e, m, written]]

    def part(s, r):
        x = s.r.random()
        if x < 0.3: return ("part", r, None, s.index(r), False, "[%s]" % elem(ty(r)))
        if x < 0.6: return ("part", r, s.index(r), None, False, "[%s]" % elem(ty(r)))
        return ("part", r, s.index(r) if s.p(0.7) else I(s.pick([0, 1])), s.index(r) if s.p(0.6) else s.pick([("len", r), s.ivar("int")]), s.p(0.15), "[%s]" % elem(ty(r)))

    def assign(s, d):
        vs = s.vis(lambda v: v[2] and (is_int(v[1]) or v[1] == "bool"))
        ms = s.vis(lambda v: v[2] and is_run(v[1]))
        if ms and (not vs or s.p(0.3)):
            u, t, _ = s.pick(ms)
            r = V(u, t)
            p = ("idx", r, s.index(r)) if s.p(0.95) else ("idxe", r, s.small())
            if s.p(0.6): return [["set", 0, p, "=", s.byte(1) if elem(t) == "u8" else s.int(1)]]
            return [["set", 0, p, s.pick(["+=", "-="]), s.small() if s.p(0.5) else s.ivar(elem(t))]]
        if not vs: return s.let(d)
        k = min(int(s.r.expovariate(0.4)), len(vs) - 1)
        u, t, _ = vs[k]
        if t == "bool": return [["set", 0, V(u, t), "=", s.cond(1)]]
        x = s.r.random()
        if x < 0.35: return [["set", 0, V(u, t), "=", s.byte(1) if t == "u8" else s.int(2)]]
        if x < 0.70: return [["set", 0, V(u, t), s.pick(["+=", "-="]), s.small() if s.p(0.6) else s.ivar(t)]]
        if x < 0.80:
            op = s.pick(["*=", "/=", "%="])
            return [["set", 0, V(u, t), op, s.pick([I(2), I(3), I(4), I(10)]) if op != "*=" or s.p(0.8) else s.ivar(t)]]
        if x < 0.88:
            op = s.pick(["&=", "|=", "^=", "<<=", ">>=", "+%=", "-%=", "+|=", "-|="])
            if op in ("<<=", ">>="): return [["set", 0, V(u, t), op, s.pick([I(1), I(2), s.ivar(t)])]]
            return [["set", 0, V(u, t), op, s.pick([I(1), I(3), I(7), s.ivar(t)])]]
        ws = [v for v in vs if v[1] == t and v[0] != u]
        if ws:
            w = s.pick(ws)
            if s.p(0.6): return [["swap2", 0, V(u, t), V(w[0], t)]]
            return [["exch", 0, V(u, t), V(w[0], t)]]
        return [["set", 0, V(u, t), "+=", I(1)]]

    def change(s, d):
        ls = s.vis(lambda v: v[2] and v[1].startswith("List<"))
        ms = s.vis(lambda v: v[2] and is_run(v[1]))
        if not ms: return s.assign(d)
        if not ls or s.p(0.15):
            u, t, _ = s.pick(ms)
            r = V(u, t)
            x = s.r.random()
            if x < 0.6: return [["swap2", 0, ("idx", r, s.index(r)), ("idx", r, s.index(r))]]
            if x < 0.75: return [["m", 0, "swap", r, (s.index(r), s.index(r))]]
            if x < 0.85: return [["m", 0, "fill", r, (s.const8(elem(t)),)]]
            if x < 0.92: return [["m", 0, "reverse", r, ()]]
            return [["m", 0, "reverse", r, ()]]
        u, t, _ = s.pick(ls)
        r = V(u, t)
        q = elem(t)
        x = s.r.random()
        v = lambda: s.byte(1) if q == "u8" else s.int(1)
        if x < 0.30: return [["m", 0, "push", r, (v(),)]]
        if x < 0.45: return [["m", 0, "pop", r, ()]]
        if x < 0.60:
            dflt = s.const8(q) if s.p(0.7) else s.pick([I(0), I(1)])
            return s.named(s.fresh("e"), q, ("popd", r, dflt), s.p(0.4))
        if x < 0.68: return [["m", 0, "truncate", r, (s.index(r) if s.p(0.6) else s.int(1),)]]
        if x < 0.71: return [["m", 0, "clear", r, ()]]
        if x < 0.77: return [["m", 0, "insert", r, (s.index(r), v())]]
        if x < 0.83: return [["m", 0, "remove", r, (s.index(r),)]]
        if x < 0.89: return [["m", 0, "swap_remove", r, (s.index(r),)]]
        if x < 0.93: return s.named(s.fresh("e"), q, (s.pick(["remove", "swrem"]), r, s.index(r)), s.p(0.4))
        if x < 0.96:
            o = s.vis(lambda v: is_run(v[1]) and elem(v[1]) == q and v[0] != u)
            if o: return [["m", 0, "extend", r, (V(o[0][0], o[0][1]),)]]
        return [["m", 0, "resize", r, (s.pick([I(3), s.ivar("int"), B("+", ("len", r), I(1))]), s.const8(q))]]

    def leave(s):
        """A statement that leaves the present place."""
        if s.nl and s.p(0.75):
            k = s.pick(["break", "continue"]) if s.p(0.8) else "return"
            if k != "return":
                named = [l for l in s.labels if l is not None]
                return [k, 0, s.pick(named) if named and s.p(0.5) else None]
        return s.ret()

    def ret(s):
        t = s.f["ret"]
        if t is None: return ["return", 0, None]
        if t == "bool": return ["return", 0, s.cond(1)]
        if t == "u8": return ["return", 0, s.byte(1)]
        return ["return", 0, s.int(1)]

    def branch(s, d):
        x = s.r.random()
        r = s.run()
        if r and x < 0.30:
            # a test, then uses, changes and uses again
            i = s.ivar("int") if s.p(0.8) else s.int(1)
            c = s.inside(i, r, s.p(0.12))
            if s.p(0.3): c = ("and", c, s.cond(1))
            return [["if", 0, c, s.block(s.r.randint(1, 4), d - 1, [(i, r)]), s.block(s.few(d), d - 1) if s.p(0.2) else None]]
        if r and x < 0.42:
            i = s.ivar("int")
            c = ("not", s.inside(i, r, s.p(0.1))) if s.p(0.4) else ("or", ("cmp", "<", i, I(0)), ("cmp", s.wpick([(8, ">="), (1, ">")]), i, ("len", r)))
            s.known.append((i, r))
            return [["if", 0, c, [s.leave()], None]]
        c = s.cond(1)
        if x < 0.58:
            b = s.block(s.r.randint(0, 2), d - 1)
            if not b or b[-1][0] not in ("return", "break", "continue"): b.append(s.leave())
            return [["if", 0, c, b, None]]
        a = s.block(s.few(d), d - 1)
        if s.p(0.5): return [["if", 0, c, a, None]]
        if s.p(0.25): return [["if", 0, c, a, [["if", 0, s.cond(1), s.block(s.few(d), d - 1), s.block(1, d - 1) if s.p(0.5) else None]], True]]
        return [["if", 0, c, a, s.block(s.few(d), d - 1)]]

    def bound(s):
        x = s.r.random()
        r = s.run()
        if r and x < 0.45: return ("len", r), [r]
        if r and x < 0.55: return B(s.pick("--+"), ("len", r), s.small()), [r]
        if x < 0.62: return I(s.r.randint(1, 9)), []
        return s.ivar("int"), []

    def loop(s, d):
        label = s.fresh("lab") if s.p(0.3) else None
        x = s.r.random()
        s.nl += 1
        s.labels.append(label)
        out = s.wpick([(4, s.forr), (3, s.whilec), (1.3, s.each), (0.7, s.eachmut), (0.8, s.two), (0.8, s.drain), (0.6, s.loopb), (0.6, s.compact), (0.4, s.digits)])(d, label)
        s.labels.pop()
        s.nl -= 1
        return out

    def forr(s, d, label):
        lo = s.wpick([(6, I(0)), (2, I(1)), (2, s.ivar("int")), (1, s.int(1))])
        hi, rs = s.bound()
        i = s.fresh(s.pick("ijk"))
        s.scopes.append([(i, "int", False)])
        iv = V(i, "int")
        b = s.block(s.r.randint(1, 4), d - 1, [(iv, r) for r in rs] + [(iv, r) for r in ([s.run()] if s.p(0.3) and s.runs() else [])])
        s.scopes.pop()
        return [["for", 0, label, i, lo, hi, s.p(0.12), [], b]]

    def whilec(s, d, label):
        i = s.fresh(s.pick("ijk"))
        iv = V(i, "int")
        up = s.p(0.75)
        hi, rs = s.bound()
        lo = s.wpick([(6, I(0)), (2, I(1)), (2, s.ivar("int"))])
        pre = [["let", 0, i, "int", lo if up else hi, True, False]]
        s.add(i, "int", True)
        c = ("cmp", s.wpick([(8, "<"), (1.5, "<="), (1.5, "!=")]), iv, hi) if up else ("cmp", s.wpick([(8, ">"), (2, ">="), (1, "!=")]), iv, lo)
        if s.p(0.2): c = (s.pick(["and", "and", "or"]), c, s.cond(1))
        step = ["set", 0, iv, "+=" if up else "-=", s.wpick([(8, I(1)), (1.5, I(2)), (0.5, s.ivar("int"))])]
        b = s.block(s.r.randint(1, 4), d - 1, [(iv, r) for r in rs])
        x = s.r.random()
        if x < 0.55 or not b: b = b + [step] if not b or b[-1][0] not in ("return", "break", "continue") else [step] + b
        elif x < 0.80: b = [step] + b
        else:
            k = s.r.randint(0, len(b) - 1)
            b = b[:k] + [step] + b[k:]
            if s.p(0.4): b[k] = ["if", 0, s.cond(1), [step], [s.wpick([(3, ["break", 0, None]), (3, ["set", 0, iv, step[3], I(1)]), (1, ["return", 0, s.ret()[2]])])]]
        return pre + [["while", 0, label, c, [], b]]

    def each(s, d, label):
        r = s.run()
        if not r: return s.forr(d, label)
        x = s.fresh("x")
        t = elem(ty(r))
        if s.p(0.5):
            s.scopes.append([(x, t, False)])
            b = s.block(s.r.randint(1, 4), d - 1)
            s.scopes.pop()
            return [["each", 0, label, x, r, [], b]]
        i = s.fresh(s.pick("ijk"))
        s.scopes.append([(i, "int", False), (x, t, False)])
        b = s.block(s.r.randint(1, 4), d - 1, [(V(i, "int"), r)])
        s.scopes.pop()
        return [["enum", 0, label, i, x, r, [], b]]

    def eachmut(s, d, label):
        ms = s.vis(lambda v: v[2] and is_run(v[1]))
        if not ms: return s.each(d, label)
        u, t, _ = s.pick(ms)
        x = s.fresh("x")
        s.locked.add(u)
        s.scopes.append([(x, elem(t), True)])
        b = s.block(s.r.randint(1, 3), d - 1)
        s.scopes.pop()
        s.locked.discard(u)
        return [["eachmut", 0, label, x, V(u, t), [], b]]

    def two(s, d, label):
        """Two limits that come together."""
        r = s.run()
        if not r: return s.whilec(d, label)
        lo, hi = s.fresh("lo"), s.fresh("hi")
        l, h = V(lo, "int"), V(hi, "int")
        top = ("len", r) if s.p(0.6) else B("-", ("len", r), I(1))
        pre = [["let", 0, lo, "int", I(0), True, False], ["let", 0, hi, "int", top, True, False]]
        s.add(lo, "int", True)
        s.add(hi, "int", True)
        c = ("cmp", s.pick(["<", "<", "<="]), l, h)
        if s.p(0.5):
            m = s.fresh("mid")
            mv = V(m, "int")
            mid = B("/", B("+", l, h), I(2)) if s.p(0.4) else B("+", l, B("/", B("-", h, l), I(2)))
            s.scopes.append([(m, "int", False)])
            test = ("cmp", s.pick(["<", "<="]), ("idx", r, mv), s.ivar(elem(ty(r))) if elem(ty(r)) == "int" else I(3))
            a = [["set", 0, l, "=", s.wpick([(5, B("+", mv, I(1))), (1, mv)])]]
            b = [["set", 0, h, "=", s.wpick([(4, mv), (3, B("-", mv, I(1)))])]]
            extra = s.block(s.r.randint(0, 2), d - 1, [(mv, r)])
            s.scopes.pop()
            if extra and extra[-1][0] in ("return", "break", "continue"): extra = [["if", 0, s.cond(1), extra, None]]
            body = [["let", 0, m, "int", mid, False, False]] + extra + [["if", 0, test, a, b]]
        else:
            body = s.block(s.r.randint(0, 2), d - 1, [(l, r), (h, r)])
            if body and body[-1][0] in ("return", "break", "continue"): body = [["if", 0, s.cond(1), body, None]]
            a = [["set", 0, l, "+=", I(1)]]
            b = [["set", 0, h, "-=", I(1)]]
            x = s.r.random()
            if x < 0.5: body.append(["if", 0, s.cond(1), a, b])
            elif x < 0.8: body += a + b
            else: body = a + body + b
        return pre + [["while", 0, label, c, [], body]]

    def drain(s, d, label):
        ls = s.vis(lambda v: v[2] and v[1].startswith("List<"))
        if not ls: return s.whilec(d, label)
        u, t, _ = s.pick(ls)
        r = V(u, t)
        c = s.wpick([(3, ("not", ("empty", r))), (3, ("cmp", ">", ("len", r), s.const()))])
        b = s.block(s.r.randint(0, 2), d - 1)
        cut = s.wpick([(4, ["m", 0, "pop", r, ()]), (1, ["m", 0, "swap_remove", r, (I(0),)]), (1, ["m", 0, "remove", r, (I(0),)])])
        if b and b[-1][0] in ("return", "break", "continue"): b = [["if", 0, s.cond(1), b, None]]
        b = [cut] + b if s.p(0.5) else b + [cut]
        return [["while", 0, label, c, [], b]]

    def loopb(s, d, label):
        i = s.fresh(s.pick("ijk"))
        iv = V(i, "int")
        hi, rs = s.bound()
        pre = [["let", 0, i, "int", I(0), True, False]]
        s.add(i, "int", True)
        b = s.block(s.r.randint(1, 3), d - 1, [(iv, r) for r in rs])
        if b[-1][0] in ("return", "break", "continue"): b = [["if", 0, s.cond(1), b, None]]
        out = ["if", 0, ("cmp", s.pick([">=", ">=", ">", "=="]), iv, hi), [["break", 0, None]], None]
        k = s.r.randint(0, len(b))
        b = b[:k] + [out] + b[k:] + [["set", 0, iv, "+=", I(1)]]
        return pre + [["loop", 0, label, [], b]]

    def compact(s, d, label):
        ls = s.vis(lambda v: v[2] and is_run(v[1]))
        if not ls: return s.forr(d, label)
        u, t, _ = s.pick(ls)
        r = V(u, t)
        w, i = s.fresh("n"), s.fresh("i")
        wv, iv = V(w, "int"), V(i, "int")
        s.add(w, "int", True)
        s.scopes.append([(i, "int", False)])
        c = s.cond(1)
        s.scopes.pop()
        out = [["let", 0, w, "int", s.pick([I(0), I(0), I(1)]), True, False],
               ["for", 0, label, i, s.pick([I(0), I(0), I(1)]), ("len", r), False, [],
                [["if", 0, c, [["set", 0, ("idx", r, wv), "=", ("idx", r, iv)], ["set", 0, wv, "+=", I(1)]], None]]]]
        if t.startswith("List<") and s.p(0.6): out.append(["m", 0, "truncate", r, (wv,)])
        else: s.known.append((B("-", wv, I(1)), r))
        return out

    def digits(s, d, label):
        n = s.fresh("m")
        nv = V(n, "int")
        k = I(s.pick([2, 3, 10]))
        pre = [["let", 0, n, "int", s.ivar("int"), True, False]]
        s.add(n, "int", True)
        b = s.block(s.r.randint(1, 3), d - 1)
        if b[-1][0] in ("return", "break", "continue"): b = [["if", 0, s.cond(1), b, None]]
        b.append(["set", 0, nv, s.pick(["/=", "/=", ">>=", "-="]), k])
        return pre + [["while", 0, label, ("cmp", s.pick([">", ">", "!=", ">="]), nv, s.pick([I(0), I(1)])), [], b]]

    def callst(s, d):
        g = s.pick(s.fns)
        args, used = [], set()
        for n, t, m in g["params"]:
            if name_of(n) == "g": args.append(I(0)) ; continue
            if m:
                if is_run(t): vs = s.vis(lambda v: v[2] and (v[1] == t or (t[0] == "[" and is_run(v[1]) and elem(v[1]) == elem(t))) and v[0] not in used)
                else: vs = s.vis(lambda v: v[2] and v[1] == t and v[0] not in used)
                if not vs: return s.let(d)
                v = s.pick(vs)
                used.add(v[0])
                r = V(v[0], v[1])
                if t[0] == "[" and s.p(0.25):
                    q = s.part(r)
                    if v[0] in names(("cmp", "<", q[2] or I(0), q[3] or I(0))) - set(): pass
                    r = q
                args.append(("mut", r))
            elif is_run(t):
                vs = s.vis(lambda v: is_run(v[1]) and elem(v[1]) == elem(t) and v[0] not in used)
                if not vs: return s.let(d)
                v = s.pick(vs)
                r = V(v[0], v[1])
                args.append(s.part(r) if s.p(0.25) else r)
            elif t == "bool": args.append(s.cond(0))
            elif t == "u8": args.append(s.byte(0))
            else: args.append(s.int(1))
        # an exclusive place is not named in the other arguments
        for a in args:
            if a[0] != "mut" and names(a) & used: return s.let(d)
        n = [0] * 100
        ps = [x for a in args if a[0] == "mut" for x in names(a[1])]
        if len(ps) != len(set(ps)): return s.let(d)
        e = ("call", g["name"], tuple(args), g["ret"])
        if g["ret"] is None or (used and s.p(0.3)): return [["do", 0, e]]
        if g["ret"] == "int" and s.p(0.3):
            vs = s.vis(lambda v: v[2] and v[1] == "int" and v[0] not in used)
            if vs: return [["set", 0, V(s.pick(vs)[0], "int"), s.pick(["=", "+=", "-="]), e]]
        return s.named(s.fresh("c"), g["ret"], e, s.p(0.4))

    # ---- functions
    def requires(s, ps):
        """Conditions that the arguments often have to fulfil."""
        out = []
        si = [V(n, t) for n, t, m in ps if t == "int" and n != "g"]
        rs = [V(n, t) for n, t, m in ps if is_run(t)]
        for _ in range(s.wpick([(3, 0), (3, 1), (3, 2), (1.5, 3)])):
            x = s.r.random()
            if si and x < 0.25: out.append(("cmp", "<=", I(s.pick([0, 0, 0, 1])), s.pick(si)))
            elif si and rs and x < 0.45: out.append(("cmp", s.pick(["<", "<="]), s.pick(si), ("len", s.pick(rs))))
            elif len(si) > 1 and x < 0.60:
                a, b = s.r.sample(si, 2)
                out.append(("cmp", s.pick(["<", "<=", "==", "!="]), a, b))
            elif si and x < 0.78:
                k = s.pick([5, 10, 100, 1000, 1 << 20, 1 << 40])
                out.append(("chain", (I(s.pick([0, 0, 1, -k])), "<=", s.pick(si), s.pick(["<", "<="]), I(k))))
            elif si and rs and x < 0.90: out.append(s.inside(s.pick(si), s.pick(rs)))
            elif len(rs) > 1: out.append(("cmp", s.pick(["==", "<="]), ("len", rs[0]), ("len", rs[1])))
            elif rs: out.append(("cmp", s.pick([">", ">="]), ("len", s.pick(rs)), I(s.pick([0, 1, 2]))))
        return [[0, c] for c in out]

    def function(s):
        s.nf += 1
        s.count = {}
        ps = []
        for _ in range(s.wpick([(1, 1), (4, 2), (3, 3), (1, 4)])): ps.append((s.fresh(s.pick("abn")), "int", s.p(0.18)))
        for _ in range(s.wpick([(1.5, 0), (4, 1), (2, 2)])):
            t = "u8" if s.p(s.cfg["u8"] * 0.6) else "int"
            x = s.r.random()
            if x < 0.45: ps.append((s.fresh("xs"), "[%s]" % t, False))
            elif x < 0.90: ps.append((s.fresh("ms"), "List<%s>" % t, True))
            else: ps.append((s.fresh("zs"), "[%s]" % t, True))
        if s.p(s.cfg["u8"]): ps.append((s.fresh("u"), "u8", s.p(0.15)))
        if s.p(s.cfg["bools"]): ps.append((s.fresh("p"), "bool", False))
        s.r.shuffle(ps)
        # the last parameter chooses a probe
        ps = [(n, "mut [%s]" % t[1:-1] if False else t, m) for n, t, m in ps] + [("g", "int", False)]
        f = {"name": "f%d" % s.nf, "params": ps, "ret": s.wpick([(7, "int"), (1, "bool"), (1, "u8"), (2, None)]), "requires": [], "ensures": [], "body": []}
        s.f = f
        s.scopes = [[(n, t, m) for n, t, m in ps]]
        s.known, s.locked, s.labels, s.nl = [], set(), [], 0
        if s.p(s.cfg["reqs"]): f["requires"] = s.requires(ps)
        for c in f["requires"]:
            for x in walk(c[1]):
                if x[0] == "cmp" and x[3][0] == "len" and x[2][0] == "var" and x[1] == "<": s.known.append((x[2], x[3][1]))
        b = []
        s.scopes.append([])
        # some variables that change
        for _ in range(s.r.randint(0, 2)): b += s.named(s.fresh("v"), "int", s.pick([I(0), I(0), s.const(), s.ivar("int")]), True)
        for _ in range(s.r.randint(*s.cfg["stmts"])):
            b += s.stmt(s.cfg["depth"])
            if b[-1][0] in ("return", "break", "continue"): break
        if b[-1][0] != "return" and f["ret"] is not None: b.append(s.ret())
        s.scopes.pop()
        f["body"] = b
        return f

    def file(s, n):
        for _ in range(n):
            f = s.function()
            s.fns.append(f)
            if len(s.fns) > 6: s.fns = s.fns[-6:]
            yield f
