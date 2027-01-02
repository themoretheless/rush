// Tests whether a number belongs to a class, as text needs them: c == 32 || c == 9 || c - 48 < 10.
// Several tests of the same number become one: an interval, a set of bits, or either of them after
// one bit is cleared (upper and lower case). Asked by the rules for "or" and "and" in opt_simp.r

// x is lo + i for some i < n whose bit in set is 1, modulo the size of its type
struct ClassTest {
    x: int, lo: int, n: int,
    set: int,                           // -1 = all, which it is when n > 64
    cost: int                           // instructions of the test
}

struct Classes {
    one: ClassTest, two: ClassTest,
    leaf: Ints                          // conditions that "or" or "and" joins; a rule asked by a rule puts its own on top
}

fn classes_new() -> Classes {
    return Classes {
        one: ClassTest { x: 0 - 1, lo: 0, n: 0, set: 0, cost: 0 },
        two: ClassTest { x: 0 - 1, lo: 0, n: 0, set: 0, cost: 0 },
        leaf: ints_new(64)
    }
}

// Is every i < n in the set?
fn cl_whole(t: ClassTest) -> bool { return t.n > 64 || (t.set & low_mask(t.n)) == low_mask(t.n) }

// Numbers that cannot be added and compared without care
fn cl_far(x: int) -> bool { return x > (1 << 61) || x < 0 - (1 << 61) }

// d < n in front of a test: d = x - lo. A number that was extended from 32 bits is looked at there.
fn cl_base(m: Ir, mut t: ClassTest, d: int) -> bool {
    t.x = d
    t.lo = 0
    if is_opc(m, d, O_ADD()) {
        t.x = m.ins.a[d]
        t.lo = 0 - right_num(m, d)
        t.cost += 1
    }
    if t.n <= 0 || t.n > 4294967295 || cl_far(t.lo) { return false }
    if m.ins.op[t.x] == O_ZEXT() {
        if t.lo < 0 || t.lo > 4294967296 - t.n { return false }
        t.x = m.ins.a[t.x]
    }
    t.lo = norm(m.ins.ty[t.x], t.lo)
    return true
}

// Is v (or its opposite) such a test?
fn cl_read(m: Ir, mut t: ClassTest, v: int, opposite: bool) -> bool {
    let op = m.ins.op[v]
    if op == O_ICMP() && is_constant(m, m.ins.b[v]) {
        let cc = m.ins.k[v] & 255
        let c = right_num(m, v)
        t.set = 0 - 1
        t.cost = 1
        if cc == (if opposite { C_NE() } else { C_EQ() }) {
            t.n = 1
            if !cl_base(m, t, m.ins.a[v]) || cl_far(t.lo + c) { return false }
            t.lo = norm(m.ins.ty[t.x], t.lo + c)
            return m.ins.ty[t.x] == m.ins.k[v] >> 8 || zx32(c) == c
        }
        if cc != (if opposite { C_UGT() } else { C_ULT() }) { return false }
        t.n = (if m.ins.k[v] >> 8 == T_I32() { zx32(c) } else { c }) + b2i(opposite)
        return cl_base(m, t, m.ins.a[v])
    }
    if opposite { return is_opc(m, v, O_XOR()) && right_num(m, max2(v, 0)) == 1 && cl_bits(m, t, m.ins.a[v]) }
    return cl_bits(m, t, v)
}

// d < n && (set >> d) & 1
fn cl_bits(m: Ir, mut t: ClassTest, v: int) -> bool {
    if m.ins.op[v] != O_AND() { return false }
    let first = m.ins.op[m.ins.a[v]] == O_ICMP()
    let within = if first { m.ins.a[v] } else { m.ins.b[v] }
    let bit = if first { m.ins.b[v] } else { m.ins.a[v] }
    if m.ins.op[within] != O_ICMP() || m.ins.op[bit] != O_TRUNC() { return false }
    let shifted = m.ins.a[bit]
    if (m.ins.k[within] & 255) != C_ULT() || !is_constant(m, m.ins.b[within]) || m.ins.op[shifted] != O_SHR() { return false }
    let d = m.ins.a[within]
    let by = m.ins.b[shifted]
    if by != d { if m.ins.op[by] != O_ZEXT() || m.ins.a[by] != d { return false } }
    if !is_constant(m, m.ins.a[shifted]) || m.ins.ty[shifted] != T_I64() { return false }
    t.n = right_num(m, within)
    if t.n > 64 || t.n <= 0 { return false }
    t.set = m.ins.x[m.ins.a[shifted]] & low_mask(t.n)
    t.cost = 3
    return cl_base(m, t, d)
}

// The test that t stands for
fn cl_make(mut m: Ir, mut o: Opt, t: ClassTest, opposite: bool) -> int {
    let ty = m.ins.ty[t.x]
    let n = t.n
    let set = t.set
    let whole = cl_whole(t)
    let d = if t.lo == 0 { t.x } else { mk2(m, o, O_ADD(), ty, t.x, mk_const(m, o, ty, 0 - t.lo)) }
    if whole {
        if opposite { return mk_cmp(m, o, C_UGT(), ty, d, mk_const(m, o, ty, n - 1)) }
        return mk_cmp(m, o, C_ULT(), ty, d, mk_const(m, o, ty, n))
    }
    // The set is a number of 64 bits, so the count is one as well
    let wide = if ty == T_I64() { d } else { mk1(m, o, O_ZEXT(), T_I64(), d) }
    let within = mk_cmp(m, o, C_ULT(), T_I64(), wide, mk_const(m, o, T_I64(), n))
    let bit = mk1(m, o, O_TRUNC(), T_I32(), mk2(m, o, O_SHR(), T_I64(), mk_const(m, o, T_I64(), set), wide))
    let r = mk2(m, o, O_AND(), T_I32(), within, bit)
    if !opposite { return r }
    return mk2(m, o, O_XOR(), T_I32(), r, mk_const(m, o, T_I32(), 1))
}

// Puts q into p, false = no test of the forms above can do it. p.cost is what both take now
fn cl_unite(mut p: ClassTest, q: ClassTest) -> bool {
    let lo = min2(p.lo, q.lo)
    let n = max2(p.lo + p.n, q.lo + q.n) - lo
    let whole = cl_whole(p) && cl_whole(q) && n <= p.n + q.n
    if p.x != q.x || n > (if whole { 4294967295 } else { 64 }) { return false }
    p.set = if whole { 0 - 1 } else { bor((p.set & low_mask(p.n)) << (p.lo - lo), (q.set & low_mask(q.n)) << (q.lo - lo)) }
    p.lo = lo
    p.n = n
    p.cost += q.cost + 1
    return true
}

// Is the test better than what it was made of? A set needs one more constant
fn cl_gains(t: ClassTest) -> bool {
    let cost = b2i(t.lo != 0) + (if cl_whole(t) { 1 } else { 4 })
    return cost < t.cost
}

// Are p and q the same class but for one bit, which is 1 in one of them? Then x without the bit is
// tested once
fn cl_case(mut m: Ir, mut o: Opt) -> bool {
    let p = o.cl.one
    let q = o.cl.two
    let bit = max2(p.lo, q.lo) - min2(p.lo, q.lo)
    let lo = min2(p.lo, q.lo)
    if p.x != q.x || p.n != q.n || p.set != q.set || !is_pow2(bit) || p.n > bit { return false }
    if (lo & bit) != 0 || ((lo + p.n - 1) & bit) != 0 { return false }
    let ty = m.ins.ty[p.x]
    o.cl.one.lo = lo
    let x = mk2(m, o, O_AND(), ty, p.x, mk_const(m, o, ty, bit ^ (0 - 1)))
    o.cl.one.x = x
    return true
}

fn cl_leaves(m: Ir, mut o: Opt, op: int, v: int, deep: int) {
    if m.ins.op[v] == op && one_use(o, v) && deep > 0 {
        cl_leaves(m, o, op, m.ins.a[v], deep - 1)
        cl_leaves(m, o, op, m.ins.b[v], deep - 1)
    } else {
        ints_push(o.cl.leaf, v)
    }
}

// v = test joined with all leaves from `first` on that are not in the set `used`
fn cl_join(mut m: Ir, mut o: Opt, v: int, first: int, used: int, test: int) -> int {
    let op = m.ins.op[v]
    mut r = test
    mut last = 0 - 1
    mut i = first
    while i < o.cl.leaf.n {
        if ((used >> (i - first)) & 1) == 0 {
            if last >= 0 { r = mk2(m, o, op, T_I32(), r, last) }
            last = o.cl.leaf.d[i]
        }
        i += 1
    }
    o.cl.leaf.n = first
    if last < 0 { return r }
    return sm_set(m, o, v, op, r, last)
}

fn cl_leaf(m: Ir, o: Opt, mut t: ClassTest, i: int, opposite: bool) -> bool {
    let v = o.cl.leaf.d[i]
    return one_use(o, v) && cl_read(m, t, v, opposite)
}

// v = x or y: tests in x and y that can be one. With "and" everything is about the opposite
fn sm_class(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let opposite = op == O_AND()
    let first = o.cl.leaf.n
    if m.ins.ty[v] != T_I32() { return NO() }
    cl_leaves(m, o, op, m.ins.a[v], 3)
    let middle = o.cl.leaf.n
    cl_leaves(m, o, op, m.ins.b[v], 3)
    let end = o.cl.leaf.n
    // One from each side: the others of a side have met already
    mut i = first
    while i < middle {
        mut j = middle
        while j < end && cl_leaf(m, o, o.cl.one, i, opposite) {
            if cl_leaf(m, o, o.cl.two, j, opposite) {
                if cl_case(m, o) || (cl_unite(o.cl.one, o.cl.two) && cl_gains(o.cl.one)) {
                    return cl_join(m, o, v, first, (1 << (i - first)) + (1 << (j - first)), cl_make(m, o, o.cl.one, opposite))
                }
            }
            j += 1
        }
        i += 1
    }
    let r = cl_together(m, o, v, first, opposite)
    o.cl.leaf.n = first
    return r
}

// All that test the same number as the first one of them
fn cl_together(mut m: Ir, mut o: Opt, v: int, first: int, opposite: bool) -> int {
    mut i = first
    while i < o.cl.leaf.n && !cl_leaf(m, o, o.cl.one, min2(i, o.cl.leaf.n - 1), opposite) { i += 1 }
    if o.cl.leaf.n - i < 3 { return NO() }
    mut used = 1 << (i - first)
    i += 1
    while i < o.cl.leaf.n {
        if cl_leaf(m, o, o.cl.two, i, opposite) { if cl_unite(o.cl.one, o.cl.two) { used += 1 << (i - first) } }
        i += 1
    }
    if !cl_gains(o.cl.one) { return NO() }
    return cl_join(m, o, v, first, used, cl_make(m, o, o.cl.one, opposite))
}
