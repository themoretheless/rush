"""Inputs, and statements about the variables that hold in all runs or in nearly all of them."""
from gen import *
from sem import *

SMALL = [0, 1, -1, 2, 3, 4, 5, 6, 7, 8]
FAR = [MAX, MIN, MAX - 1, MIN + 1, MAX // 2, MAX // 2 + 1, MIN // 2, 1 << 32, -(1 << 32), 1 << 62, 255, 256, 1000, -1000, 1 << 31]


def constants(f):
    out = set()
    es = [c[1] for c in f["requires"]]
    for x in stmts(f["body"]): es += stmt_exprs(x)
    for e in es:
        for y in walk(e):
            if y[0] == "int" and -(1 << 62) < y[1] < 1 << 62: out |= {y[1], y[1] + 1, y[1] - 1}
    return sorted(out) or [0]


def one_input(f, r, cs, mode):
    vals, pool = {}, []
    ps = f["params"]

    def num():
        x = r.random()
        if mode == 2 and x < 0.45: return r.choice(FAR)
        if mode == 1 and x < 0.05: return r.choice(FAR)
        if pool and x < 0.62: return r.choice(pool) + r.choice([0, 0, 0, 1, -1, 2])
        if x < 0.75: return r.choice(cs)
        if mode == 0: return r.choice([0, 1, 2, 3, -1])
        return r.choice(SMALL) if r.random() < 0.8 else r.randint(-12, 40)

    def fit(x, t):
        lo, hi = RANGE[t]
        return x if lo <= x <= hi else (r.choice([0, 1, 2, 255, 128, 7]) if t == "u8" else max(lo, min(hi, x)))
    for n, t, m in ps:
        if is_run(t):
            k = r.choice([0, 1, 1, 2, 2, 3, 4, 5, 8] if mode else [0, 1, 2, 3])
            y = r.random()
            if y < 0.2:
                c = fit(num(), elem(t))
                xs = [c] * k
            elif y < 0.35: xs = [fit(i, elem(t)) for i in range(k)]
            else: xs = [fit(num(), elem(t)) for _ in range(k)]
            vals[n] = xs
            pool.append(k)
            pool.append(k)
            pool += xs[:2]
    for n, t, m in ps:
        if n == "g": vals[n] = 0
        elif t == "bool": vals[n] = r.random() < 0.5
        elif is_int(t):
            vals[n] = fit(num(), t)
            pool.append(vals[n])
    return tuple(vals[n] for n, _, _ in ps)


def inputs(prog, f, r, n):
    """n inputs that fulfil the `requires`, fewer when they are rare."""
    cs = constants(f)
    out, tries = [], 0
    check = prog.g.get("r_" + f["name"]) if f["requires"] else None
    while len(out) < n and tries < n * 12:
        tries += 1
        x = one_input(f, r, cs, r.choice([0, 0, 1, 1, 1, 2]))
        if check is None or check(*x): out.append(x)
    return out


# ---- statements from samples ---------------------------------------------------------------------------------------------------
def near(xs, r, up):
    """A limit c for the numbers xs (x <= c if up) that holds for all of them or for nearly all."""
    s = sorted(set(xs), reverse=up)
    s = [x for x in s if abs(x) < 1 << 61]
    if not s: return None
    k = min(int(r.expovariate(0.7)), len(s) - 1) if r.random() < 0.72 else 0
    return s[k]


def shift(e, c):
    """e + c"""
    if c == 0: return e
    if e[0] == "int": return I(e[1] + c)
    return B("+", e, I(c)) if c > 0 else B("-", e, I(-c))


def statement(cols, rows, r):
    """One guess about the columns, or None."""
    num = [i for i, c in enumerate(cols) if ty(c) != "bool"]
    bol = [i for i, c in enumerate(cols) if ty(c) == "bool"]
    if not rows: return None
    x = r.random()
    if bol and x < 0.06:
        i = r.choice(bol)
        return cols[i] if r.random() < 0.5 else ("not", cols[i])
    if not num: return None
    i = r.choice(num)
    a = [w[i] for w in rows]
    if x < 0.22 or len(num) == 1:
        up = r.random() < 0.5
        c = near(a, r, up)
        if c is None: return None
        if r.random() < 0.15: return ("cmp", r.choice(["!=", "=="]), cols[i], I(r.choice(a) if abs(a[0]) < 1 << 61 else c))
        return ("cmp", "<=" if up else ">=", cols[i], I(c))
    j = r.choice([q for q in num if q != i])
    b = [w[j] for w in rows]
    d = [p - q for p, q in zip(a, b)]
    if x < 0.66:
        up = r.random() < 0.6
        c = near(d, r, up)
        if c is None or abs(c) > 1 << 40: return None
        return ("cmp", "<=" if up else ">=", cols[i], shift(cols[j], c)) if r.random() < 0.7 else ("cmp", "<" if up else ">", cols[i], shift(cols[j], c + (1 if up else -1)))
    if x < 0.74:
        c = max(set(d), key=d.count)
        if abs(c) > 1 << 40: return None
        return ("cmp", "==", cols[i], shift(cols[j], c))
    if x < 0.80:
        m = r.choice([2, 2, 3, 4, 8])
        q = [((p % m) if p >= 0 else -((-p) % m)) for p in a]
        c = max(set(q), key=q.count)
        return ("cmp", "==", B("%", cols[i], I(m)), I(c))
    if x < 0.92 and len(num) > 2:
        k = r.choice([q for q in num if q not in (i, j)])
        z = [w[k] for w in rows]
        plus = r.random() < 0.7
        d = [(p + q if plus else p - q) - v for p, q, v in zip(a, b, z)]
        e = B("+" if plus else "-", cols[i], cols[j])
        if r.random() < 0.3:
            c = max(set(d), key=d.count)
            if abs(c) > 1 << 40: return None
            return ("cmp", "==", e, shift(cols[k], c))
        up = r.random() < 0.6
        c = near(d, r, up)
        if c is None or abs(c) > 1 << 40: return None
        return ("cmp", "<=" if up else ">=", e, shift(cols[k], c))
    # one condition or another
    p, q = statement(cols, rows, r), statement(cols, rows, r)
    if p is None or q is None: return p or q
    return ("or", ("not", p) if p[0] == "cmp" and r.random() < 0.6 else p, q)
