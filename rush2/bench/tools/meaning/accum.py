"""What a loop adds up (06, 6.1): which places are accumulators, and whether the values of the rounds are added in lanes, in
order, or where they stand. The same questions as compiler/accum.r, asked of the tree of syntax.py."""
from syntax import Node

GROUP = {"+=": "+", "-=": "+", "*=": "*", "&=": "&", "|=": "|", "^=": "^"}
LOOPS = ("for", "while", "loop")
CLOSED = ("closure", "spawn", "attempt")
LANES, CHAIN, PLACE = 0, 1, 2       # PLACE: floats are no accumulators, every change happens where it stands
MIRROR = {">": "<", ">=": "<=", "<": ">", "<=": ">="}
CONSTANTS = ("int", "float", "char", "bool", "str", "none")


def children(n):
    if isinstance(n, Node):
        n = (n.a, n.b, n.c, n.d)
    elif isinstance(n, dict):
        n = n.values()
    return [x for x in n if isinstance(x, (Node, list, tuple, dict))]


def path_of(n):
    """("s", "count") for s.count, None for anything that is no variable or field of one."""
    names = []
    while isinstance(n, Node) and n.kind == "field":
        names.append(n.b)
        n = n.a
    return (n.a, *reversed(names)) if isinstance(n, Node) and n.kind == "name" else None


def meet(p, q):
    """One of the two places contains the other, or they are the same."""
    return p[:len(q)] == q[:len(p)]


def is_product(n):
    """Written as a product; parentheses around it are not in the tree."""
    return isinstance(n, Node) and n.kind == "binary" and n.a == "*"


def leaves(n, label, inside=()):
    """Is there a way out of the loop but its end?"""
    if isinstance(n, Node):
        if n.kind in ("return", "try"):
            return True
        if n.kind == "break":
            return n.a not in inside if n.a is not None else not inside
        if n.kind == "continue":
            return n.a is not None and n.a not in inside and n.a != label
        if n.kind in CLOSED:
            return False
        if n.kind in LOOPS:
            inside = (*inside, (n.d or {}).get("label") or "")
    return any(leaves(x, label, inside) for x in children(n))


class Change:
    """A place that a loop changes with one group of operators. `one` = the only statement that does it, when that
    stands outside of inner loops; for the greatest and what goes with it (op "if >", "with") the `if`."""
    __slots__ = ("path", "place", "op", "one", "alone")

    def __init__(self, path, place, op, one):
        self.path, self.place, self.op, self.one, self.alone = path, place, op, one, True


class Scan:
    """What a loop changes and uses. `rows` holds the changes; `accumulators` those that 6.1 means; `order` what happens
    to floats (integers have an exact total in all three cases)."""

    def __init__(self, loop, around=lambda name: False):
        self.rows, self.uses, self.inside = [], [], set()
        details = dict(loop.d or {})
        # The names of the loop itself, its condition and its clauses: reading there is a use
        self.walk([loop.a, details.get("invariants"), details.get("par")], 2)
        self.walk(loop.c, 0)
        self.order = PLACE
        if loop.kind == "for" and not details.get("strict") and not leaves(loop.c, details.get("label")):
            v = counting(loop.a, loop.b)
            free = self.free(around)
            self.order = CHAIN if v is not None and across_rows(loop.c, v, free) else LANES
        dead = [c.one for c in self.rows if c.op.startswith(("if", "with")) and not self.alone(c)]
        self.accumulators = [c for c in self.rows if self.alone(c) and not (c.op.startswith(("if", "with")) and c.one in dead)]

    def free(self, around):
        """Does a name belong to a `for`, a closure or a definition around this loop?"""
        return lambda name: name not in self.inside and around(name)

    def alone(self, c):
        others = [o.path for o in self.rows if o is not c]
        return c.alone and c.path[0] not in self.inside and not any(meet(c.path, p) for p in self.uses + others)

    def change(self, node, path, op, deep):
        for c in self.rows:
            if c.path == path:
                c.one, c.alone = None, c.alone and c.op == op
                return
        self.rows.append(Change(path, node.a, op, node if deep == 0 else None))

    def walk(self, n, deep):
        """deep: 0 = in the rounds themselves, 1 = in a loop inside, 2 = in a closure, a task or a clause."""
        if n is None:
            return
        if isinstance(n, Node):
            self.inside |= bound_here(n)
            if n.kind == "if" and deep < 2 and self.greatest(n):
                return
            if n.kind == "assign" and deep < 2 and path_of(n.a):
                path = path_of(n.a)
                if n.b in GROUP:
                    self.change(n, path, GROUP[n.b], deep)
                    self.walk([n.c], deep)
                    return
                name, rest = extreme(path, n.c) if n.b == "=" else (None, None)
                if name:
                    self.change(n, path, name, deep)
                    self.walk([rest], deep)
                    return
            if path_of(n):
                self.uses.append(path_of(n))
                return
            if n.kind == "call" and n.a.kind == "field":      # the name of a method is no field
                self.walk([n.a.a, n.b], deep)
                return
            if n.kind in CLOSED:
                deep = 2
            elif n.kind in LOOPS and deep == 0:
                deep = 1
        for x in children(n):
            self.walk(x, deep)

    def greatest(self, n):
        """if e > v { v = e; at = i }, also (v, at) = (e, i) and v < e: v keeps the greatest value, the others go with it."""
        test = n.a
        if n.c is not None or test.kind != "compare" or len(test.a) != 3 or test.a[1] not in MIRROR:
            return False
        pairs = settings(n.b)
        if not pairs:
            return False
        e, op, v = test.a
        head = next((p for p in pairs if path_of(v) and path_of(p[0]) == path_of(v) and same(e, p[1])), None)
        if head is None:
            e, op, v = v, MIRROR[op], e
            head = next((p for p in pairs if path_of(v) and path_of(p[0]) == path_of(v) and same(e, p[1])), None)
        if head is None:
            return False
        self.rows.append(Change(path_of(head[0]), head[0], "if " + op, n))
        self.rows += [Change(path_of(p[0]), p[0], "with", n) for p in pairs if p is not head]
        self.walk([e, *(p[1] for p in pairs if p is not head)], 2)
        return True


def settings(block):
    """[(place, value)] of a block that does nothing but set places, otherwise None."""
    out = []

    def pair(place, value):
        if place.kind == value.kind == "tuple" and len(place.a) == len(value.a):
            return all(pair(p, v) for p, v in zip(place.a, value.a))
        out.append((place, value))
        return path_of(place) is not None
    if block.kind != "block" or block.b is not None:
        return None
    return out if all(s.kind == "assign" and s.b == "=" and pair(s.a, s.c) for s in block.a) else None


PURE = ("abs", "min", "max", "sqrt", "floor", "ceil", "clamp", "exp", "ln")


def same(x, y):
    """The same expression without effects: names, fields, elements, constants, arithmetic, functions of numbers."""
    if not isinstance(x, Node) or not isinstance(y, Node) or x.kind != y.kind:
        return False
    if x.kind == "name" or x.kind in CONSTANTS:
        return x.a == y.a
    if x.kind == "field":
        return x.b == y.b and same(x.a, y.a)
    if x.kind == "index":
        return same(x.a, y.a) and len(x.b) == len(y.b) and all(map(same, x.b, y.b))
    if x.kind == "unary":
        return x.a == y.a and same(x.b, y.b)
    if x.kind == "binary":
        return x.a == y.a and same(x.b, y.b) and same(x.c, y.c)
    if x.kind == "call" and x.a.kind == y.a.kind == "field":
        return x.a.b == y.a.b and x.a.b in PURE and same(x.a.a, y.a.a) and len(x.b) == len(y.b) and all(same(p[1], q[1]) for p, q in zip(x.b, y.b))
    return False


def extreme(path, value):
    """(name, other operand) of v = v.min(e), v = min(v, e), v = min(e, v)."""
    if value.kind == "call" and value.a.kind == "field" and value.a.b in ("min", "max") and len(value.b) == 1 and path_of(value.a.a) == path:
        return value.a.b, value.b[0][1]
    if value.kind == "call" and value.a.kind == "name" and value.a.a in ("min", "max") and len(value.b) == 2:
        x, y = value.b[0][1], value.b[1][1]
        if path_of(x) == path:
            return value.a.a, y
        if path_of(y) == path:
            return value.a.a, x
    return None, None


# ---- names that are introduced ----------------------------------------------------------------------------------------
def bound_here(n):
    if n.kind == "pbind":
        return {n.a}
    if n.kind == "prun" and isinstance(n.c, str):
        return {n.c}
    if n.kind == "forall":
        return {n.b}
    if n.kind == "tlet":
        return {name for name, _ in n.b}
    if n.kind == "call" and n.a.kind == "index" and n.a.a.kind == "name":       # sum[k](…)
        return {x.a for x in n.a.b if x.kind in ("name", "ranged")}
    return set()


def bound_below(n):
    out = bound_here(n) if isinstance(n, Node) else set()
    for x in children(n):
        out |= bound_below(x)
    return out


# ---- in order or in lanes ---------------------------------------------------------------------------------------------
def counting(pattern, source):
    """Name of the variable that counts, of several the last one."""
    while isinstance(source, Node) and source.kind == "call" and source.a.kind == "field":
        if source.a.b == "enumerate":
            return bound(pattern.a[0]) if pattern.kind == "ptuple" and len(pattern.a) == 2 else None
        if source.a.b not in ("rev", "step_by", "skip", "take"):
            return None
        source = source.a.a
    if source.kind == "range":
        return bound(pattern)
    if source.kind == "tuple" and pattern.kind == "ptuple" and pattern.a:
        return bound(pattern.a[-1])
    return None


def bound(p):
    return p.a if p.kind == "pbind" else None


def parts_of(e):
    """The operands of an index expression, without what stands in brackets or calls."""
    parts = {"binary": lambda: (e.b, e.c), "unary": lambda: (e.b,), "range": lambda: (e.a, e.b), "fromend": lambda: (e.a,)}
    return [x for x in parts.get(e.kind, tuple)() if isinstance(x, Node)]


def stands_in(e, v):
    return e.kind == "name" and e.a == v or any(stands_in(x, v) for x in parts_of(e))


def multiplies(e, v):
    return e.kind == "binary" and e.a in ("*", "*%", "<<") and stands_in(e, v)


def around_in(e, free, v=None):
    """A variable from around the loop stands in the index e itself; with v: outside of the products that contain v."""
    if v is not None and multiplies(e, v):
        return False
    return e.kind == "name" and free(e.a) or any(around_in(x, free, v) for x in parts_of(e))


def scaled(e, v):
    return multiplies(e, v) or any(scaled(x, v) for x in parts_of(e))


def across_rows(n, v, free):
    """Somewhere in n the variable v walks across rows once for each value of a variable from around the loop: that one
    stands behind v, in the same bracket or a later one of the same path, or is added to a product with v."""
    if isinstance(n, Node) and n.kind == "index":
        seen, x = False, n.a
        while isinstance(x, Node) and x.kind in ("field", "index"):
            seen = seen or x.kind == "index" and any(stands_in(e, v) for e in x.b)
            x = x.a
        for e in n.b:
            if seen and around_in(e, free):
                return True
            seen = seen or stands_in(e, v)
            if scaled(e, v) and around_in(e, free, v):
                return True
    return any(across_rows(x, v, free) for x in children(n))


def reduce_in_order(e, names, around):
    """sum[k](e): the loop, and a product of matrices always."""
    v, inside = names[-1], set(names) | bound_below(e)

    def free(name):
        return name not in inside and around(name)
    if across_rows(e, v, free):
        return True
    found = [index_names(f, v, free) for f in factors(e)]
    found = [others for seen, others in found if seen]
    return any(a - b and b - a for i, a in enumerate(found) for b in found[i + 1:])


def factors(e):
    return factors(e.b) + factors(e.c) if is_product(e) else [e]


def index_names(n, v, free):
    """Does v stand in a bracket below n, and which variables from around do?"""
    seen, others = False, set()

    def names(e):
        if e.kind == "name" and free(e.a):
            others.add(e.a)
        for x in parts_of(e):
            names(x)

    def walk(x):
        nonlocal seen
        if isinstance(x, Node) and x.kind == "index":
            for e in x.b:
                seen = seen or stands_in(e, v)
                names(e)
        for y in children(x):
            walk(y)
    walk(n)
    return seen, others
