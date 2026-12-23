// Statements about many elements (oblig.r): taken apart as far as possible, so that the prover sees few quantifiers.
//
// `forall i in a..b: 0 <= i && i < n && P(i)` says three things. A limit is linear in i, so its worst case is the first or the last i: what is left
// is `b <= a || b <= n`, and only P(i) needs instances.

fn NOT_LINEAR() -> int { return 1 << 40 }

// a && b without saying the same thing twice
fn ob_and(mut o: Ob, a: int, b: int) -> int {
    if ob_has(o, a, b, 0) { return a }
    if ob_has(o, b, a, 0) { return b }
    if o.p.t.k.d[b] == X_BOTH() { return ob_and(o, ob_and(o, a, o.p.t.a.d[b]), o.p.t.b.d[b]) }
    // a && (a || c) is a
    if o.p.t.k.d[b] == X_EITHER() { if ob_has(o, a, o.p.t.a.d[b], 0) || ob_has(o, a, o.p.t.b.d[b], 0) { return a } }
    return f_and(o.p, a, b)
}

// Is one of a and b always true? Only the plain case: u <= v and v < u
fn ob_covers(o: Ob, a: int, b: int) -> bool {
    let k = o.p.t.k.d[a]
    let m = o.p.t.k.d[b]
    if k == X_NOT() { if o.p.t.a.d[a] == b { return true } }
    if m == X_NOT() { if o.p.t.a.d[b] == a { return true } }
    return ((k == X_LE() && m == X_LT()) || (k == X_LT() && m == X_LE())) && o.p.t.a.d[a] == o.p.t.b.d[b] && o.p.t.b.d[a] == o.p.t.a.d[b]
}

// Is b one of the statements that a consists of?
fn ob_has(o: Ob, a: int, b: int, deep: int) -> bool {
    if a == b || b == o.p.yes { return true }
    if o.p.t.k.d[a] != X_BOTH() || deep > 24 { return false }
    return o.p.t.b.d[a] == b || ob_has(o, o.p.t.a.d[a], b, deep + 1) || ob_has(o, o.p.t.b.d[a], b, deep + 1)
}

// g ==> x, without what g says itself
fn ob_implies(mut o: Ob, g: int, x: int) -> int {
    if ob_has(o, g, x, 0) { return f_true(o.p) }
    if o.p.t.k.d[x] == X_BOTH() { return ob_and(o, ob_implies(o, g, o.p.t.a.d[x]), ob_implies(o, g, o.p.t.b.d[x])) }
    return f_implies(o.p, g, x)
}

// Does x occur in t? Terms are made after their parts, so what is older than x cannot contain it
fn ob_mentions(mut o: Ob, t: int, x: int) -> bool {
    if t < x { return false }
    o.k.round += 1
    let base = o.k.stack.n
    mut found = false
    ints_push(o.k.stack, t)
    while o.k.seen.n <= o.p.t.k.n { ints_push(o.k.seen, 0) }
    while o.k.stack.n > base {
        o.k.stack.n -= 1
        let n = o.k.stack.d[o.k.stack.n]
        if n == x { found = true ; o.k.stack.n = base } else {
            let k = o.p.t.k.d[n]
            if n > x && o.k.seen.d[n] != o.k.round && k != X_INT() && k != X_VAR() && k != X_FUN() && k != X_IDX() {
                o.k.seen.d[n] = o.k.round
                ints_push(o.k.stack, o.p.t.a.d[n])
                ints_push(o.k.stack, o.p.t.b.d[n])
                ints_push(o.k.stack, o.p.t.c.d[n])
                ints_push(o.k.stack, o.p.t.d.d[n])
            }
        }
    }
    return found
}

// How much t grows when x grows by 1, NOT_LINEAR when that is no constant
fn ob_slope(mut o: Ob, t: int, x: int, deep: int) -> int {
    if t == x { return 1 }
    if t < x { return 0 }
    if deep > 20 { return NOT_LINEAR() }
    let k = o.p.t.k.d[t]
    if k == X_ADD() || k == X_SUB() {
        let a = ob_slope(o, o.p.t.a.d[t], x, deep + 1)
        let b = ob_slope(o, o.p.t.b.d[t], x, deep + 1)
        if a == NOT_LINEAR() || b == NOT_LINEAR() { return NOT_LINEAR() }
        return if k == X_ADD() { a + b } else { a - b }
    }
    if k == X_MUL() {
        let c = if ob_is_num(o, o.p.t.a.d[t]) { o.p.t.a.d[t] } else { o.p.t.b.d[t] }
        let e = if c == o.p.t.a.d[t] { o.p.t.b.d[t] } else { o.p.t.a.d[t] }
        if ob_is_num(o, c) {
            let n = ob_num(o, c)
            let s = ob_slope(o, e, x, deep + 1)
            if s != NOT_LINEAR() && n < 1048576 && n > 0 - 1048576 && s < 1048576 && s > 0 - 1048576 { return n * s }
        }
    }
    if ob_mentions(o, t, x) { return NOT_LINEAR() }
    return 0
}

// t with v for x, where t is linear in x
fn ob_with_x(mut o: Ob, t: int, x: int, v: int) -> int {
    if t == x { return v }
    if t < x { return t }
    let k = o.p.t.k.d[t]
    if k != X_ADD() && k != X_SUB() && k != X_MUL() { return t }
    let a = ob_with_x(o, o.p.t.a.d[t], x, v)
    let b = ob_with_x(o, o.p.t.b.d[t], x, v)
    if a == o.p.t.a.d[t] && b == o.p.t.b.d[t] { return t }
    if k == X_ADD() { return t_add(o.p, a, b) }
    if k == X_SUB() { return t_sub(o.p, a, b) }
    return t_mul(o.p, a, b)
}

// k * t goes into the sum o.k.la, o.k.lc, o.k.lk
// The term or formula t with v in place of the unknown x. 0 = it cannot be written: too large, a quantifier or a changed run that depends on x is
// inside, or an unknown whose name is not older than `names`, which may be another one for every x
fn ob_in_place(mut o: Ob, t: int, x: int, v: int, names: int) -> int {
    if t == x { return v }
    o.sm.dv.fuel -= 1
    if o.sm.dv.fuel < 0 || t == 0 { return 0 }
    let k = o.p.t.k.d[t]
    if k == X_INT() || t == f_true(o.p) || t == f_false(o.p) { return t }
    if k == X_VAR() || k == X_FUN() { return if o.p.t.a.d[t] < names { t } else { 0 } }
    if k == X_IDX() || k == X_ALL() || k == X_ANY() || k == X_PICK() || k == X_SET() || k == X_PART() { return 0 }
    if k == X_APP() {
        let g = ob_in_place(o, o.p.t.a.d[t], x, v, names)
        let l = o.p.t.b.d[t]
        if g == 0 || g != o.p.t.a.d[t] || o.p.t.b.d[l] != 0 { return 0 }
        let i = ob_in_place(o, o.p.t.a.d[l], x, v, names)
        return if i == 0 { 0 } else { t_at(o.p, g, i) }
    }
    let a = ob_in_place(o, o.p.t.a.d[t], x, v, names)
    if a == 0 { return 0 }
    if k == X_NOT() { return f_not(o.p, a) }
    let b = ob_in_place(o, o.p.t.b.d[t], x, v, names)
    if b == 0 { return 0 }
    if k == X_ADD() { return t_add(o.p, a, b) }
    if k == X_SUB() { return t_sub(o.p, a, b) }
    if k == X_MUL() { return t_mul(o.p, a, b) }
    if k == X_DIV() { return t_div(o.p, a, b) }
    if k == X_MOD() { return t_mod(o.p, a, b) }
    if k == X_MIN() { return t_min(o.p, a, b) }
    if k == X_MAX() { return t_max(o.p, a, b) }
    if k == X_AND() { return t_band(o.p, a, b) }
    if k == X_LE() { return f_le(o.p, a, b) }
    if k == X_LT() { return f_lt(o.p, a, b) }
    if k == X_EQ() { return f_eq(o.p, a, b) }
    if k == X_BOTH() { return f_and(o.p, a, b) }
    if k == X_EITHER() { return f_or(o.p, a, b) }
    if k != X_IF() { return 0 }
    let c = ob_in_place(o, o.p.t.c.d[t], x, v, names)
    return if c == 0 { 0 } else { t_if(o.p, a, b, c) }
}

fn ob_lin(mut o: Ob, t: int, k: int, deep: int) {
    let kind = o.p.t.k.d[t]
    o.k.lf -= 1
    if o.k.lf < 0 { return }
    if ob_is_num(o, t) {
        let n = ob_num(o, t)
        if n < NOT_LINEAR() && n > 0 - NOT_LINEAR() && k < 4096 && k > 0 - 4096 { o.k.lk += k * n ; return }
    }
    if deep < 20 && (kind == X_ADD() || kind == X_SUB()) {
        ob_lin(o, o.p.t.a.d[t], k, deep + 1)
        ob_lin(o, o.p.t.b.d[t], if kind == X_ADD() { k } else { 0 - k }, deep + 1)
        return
    }
    if deep < 20 && kind == X_MUL() {
        let c = if ob_is_num(o, o.p.t.a.d[t]) { o.p.t.a.d[t] } else { o.p.t.b.d[t] }
        if ob_is_num(o, c) {
            let m = ob_num(o, c)
            if m < 1024 && m > 0 - 1024 && k < 1024 && k > 0 - 1024 { ob_lin(o, if c == o.p.t.a.d[t] { o.p.t.b.d[t] } else { o.p.t.a.d[t] }, k * m, deep + 1) ; return }
        }
    }
    for i in irange(0, o.k.la.n) { if o.k.la.d[i] == t { o.k.lc.d[i] += k ; return } }
    ints_push(o.k.la, t)
    ints_push(o.k.lc, k)
}

// Does a <= b, or a < b, hold because of what the two terms are, or because of the limits of the unknowns alone?
fn ob_plainly(mut o: Ob, a: int, b: int, strict: bool) -> bool {
    let x = if strict { f_lt(o.p, a, b) } else { f_le(o.p, a, b) }
    if x == f_true(o.p) { return true }
    o.k.la.n = 0
    o.k.lc.n = 0
    o.k.lk = 0
    o.k.lf = 100
    ob_lin(o, a, 1, 0)
    ob_lin(o, b, 0 - 1, 0)
    if o.k.lf < 0 { return false }
    mut left = 0
    for i in irange(0, o.k.la.n) { if o.k.lc.d[i] != 0 { left += 1 } }
    if left == 0 { return if strict { o.k.lk < 0 } else { o.k.lk <= 0 } }
    if left > 2 { return false }
    // At most two unknowns: a - b is as large as their limits allow
    mut most = o.k.lk
    for j in irange(0, o.k.la.n) {
        let k = o.k.lc.d[j]
        if k != 0 {
            let t = o.k.la.d[j]
            if o.p.t.k.d[t] == X_IDX() { return false }
            let e = if k > 0 { pv_high(o.p, t) } else { pv_low(o.p, t) }
            if e == 0 { return false }
            if !ob_is_num(o, e) { return false }
            let n = ob_num(o, e)
            if n >= FAR() / 8 || n <= 0 - FAR() / 8 || k > 4 || k < 0 - 4 { return false }
            most += k * n
        }
    }
    return if strict { most < 0 } else { most <= 0 }
}

// Is the comparison c false for every x with from <= x < to?
fn ob_never_in(mut o: Ob, x: int, from: int, to: int, c: int) -> bool {
    mut k = o.p.t.k.d[c]
    mut a = o.p.t.a.d[c]
    mut b = o.p.t.b.d[c]
    if k == X_NOT() {
        let e = a
        k = if o.p.t.k.d[e] == X_LE() { X_LT() } else { if o.p.t.k.d[e] == X_LT() { X_LE() } else { 0 } }
        a = o.p.t.b.d[e]
        b = o.p.t.a.d[e]
    }
    if k != X_LE() && k != X_LT() { return false }
    let p = ob_slope(o, a, x, 0)
    let q = ob_slope(o, b, x, 0)
    if p == NOT_LINEAR() || q == NOT_LINEAR() || p == q { return false }
    let best = if p > q { from } else { t_sub(o.p, to, t_int(o.p, 1)) }
    let l = ob_with_x(o, a, x, best)
    let r = ob_with_x(o, b, x, best)
    // not (l <= r) is r < l
    return ob_plainly(o, r, l, k == X_LE())
}

// For all x with from <= x < to: body
fn ob_all(mut o: Ob, x: int, from: int, to: int, body: int, deep: int) -> int {
    let yes = f_true(o.p)
    if body == yes { return yes }
    let none = f_le(o.p, to, from)
    if none == yes { return yes }
    if deep > 40 { return f_all(o.p, x, from, to, body) }
    let k = o.p.t.k.d[body]
    let a = o.p.t.a.d[body]
    let b = o.p.t.b.d[body]
    if k == X_BOTH() { return ob_and(o, ob_all(o, x, from, to, a, deep + 1), ob_all(o, x, from, to, b, deep + 1)) }
    if !ob_mentions(o, body, x) { return f_or(o.p, none, body) }
    if k == X_LE() { return ob_all_limit(o, x, from, to, a, b, false, body) }
    if k == X_LT() { return ob_all_limit(o, x, from, to, a, b, true, body) }
    if k == X_NOT() {
        let c = o.p.t.k.d[a]
        // not (p <= q) is q < p
        if c == X_LE() { return ob_all_limit(o, x, from, to, o.p.t.b.d[a], o.p.t.a.d[a], true, body) }
        if c == X_LT() { return ob_all_limit(o, x, from, to, o.p.t.b.d[a], o.p.t.a.d[a], false, body) }
    }
    if k == X_EITHER() { return ob_all_either(o, x, from, to, a, b, body, deep) }
    return f_all(o.p, x, from, to, body)
}

// For all x: a <= b, or a < b. The worst x is the first one or the last one
fn ob_all_limit(mut o: Ob, x: int, from: int, to: int, a: int, b: int, strict: bool, body: int) -> int {
    let p = ob_slope(o, a, x, 0)
    let q = ob_slope(o, b, x, 0)
    if p == NOT_LINEAR() || q == NOT_LINEAR() { return f_all(o.p, x, from, to, body) }
    let one = t_int(o.p, 1)
    let last = t_sub(o.p, to, one)
    let worst = if q >= p { from } else { last }
    let l = ob_with_x(o, a, x, worst)
    let r = ob_with_x(o, b, x, worst)
    if ob_plainly(o, l, r, strict) { return f_true(o.p) }
    mut c = if strict { f_lt(o.p, l, r) } else { f_le(o.p, l, r) }
    // n - 1 < r reads better as n <= r
    if strict && o.p.t.k.d[l] == X_SUB() { if o.p.t.b.d[l] == one { c = f_le(o.p, o.p.t.a.d[l], r) } }
    // Without any x the worst one lies outside, beyond a place where the limit may hold anyway
    let edge = if q >= p { to } else { t_sub(o.p, from, one) }
    if ob_plainly(o, ob_with_x(o, a, x, edge), ob_with_x(o, b, x, edge), strict) { return c }
    return f_or(o.p, f_le(o.p, to, from), c)
}

// For all x: a or b
fn ob_all_either(mut o: Ob, x: int, from: int, to: int, a: int, b: int, body: int, deep: int) -> int {
    if !ob_mentions(o, a, x) { return f_or(o.p, a, ob_all(o, x, from, to, b, deep + 1)) }
    if !ob_mentions(o, b, x) { return f_or(o.p, b, ob_all(o, x, from, to, a, deep + 1)) }
    if ob_never_in(o, x, from, to, a) { return ob_all(o, x, from, to, b, deep + 1) }
    if ob_never_in(o, x, from, to, b) { return ob_all(o, x, from, to, a, deep + 1) }
    let yes = f_true(o.p)
    if ob_covers(o, a, b) { return yes }
    if ob_all(o, x, from, to, a, deep + 1) == yes { return yes }
    if ob_all(o, x, from, to, b, deep + 1) == yes { return yes }
    if deep < 12 {
        // P || (A && B) is (P || A) && (P || B)
        if o.p.t.k.d[b] == X_BOTH() {
            let b1 = ob_all(o, x, from, to, f_or(o.p, a, o.p.t.a.d[b]), deep + 6)
            return ob_and(o, b1, ob_all(o, x, from, to, f_or(o.p, a, o.p.t.b.d[b]), deep + 6))
        }
        if o.p.t.k.d[a] == X_BOTH() {
            let a1 = ob_all(o, x, from, to, f_or(o.p, o.p.t.a.d[a], b), deep + 6)
            return ob_and(o, a1, ob_all(o, x, from, to, f_or(o.p, o.p.t.b.d[a], b), deep + 6))
        }
    }
    return f_all(o.p, x, from, to, body)
}

// For some x with from <= x < to: body
fn ob_any(mut o: Ob, x: int, from: int, to: int, body: int) -> int {
    if body == f_false(o.p) { return body }
    if !ob_mentions(o, body, x) { return f_and(o.p, f_lt(o.p, from, to), body) }
    return f_any(o.p, x, from, to, body)
}
