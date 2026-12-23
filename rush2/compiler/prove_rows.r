// Rows of the solver: inequalities and equations over atoms, elimination, choice of values.
//
// A column stands for an atom that takes part in the present question. An equation removes one atom from all other rows, if
// possible one with the coefficient 1: then nothing about divisibility is lost. Every inequality is linked at its newest atom
// (highest rank) and has been combined with all rows that bound this atom from the other side. So for every choice of values
// for the older atoms that satisfies the older rows there is a rational value for the newer one, and values can be chosen from
// the oldest to the newest without going back. Integers may still be missing between two bounds: a gap.
// Everything is undone in reverse order: rows, then columns.

fn PV_ROWS() -> int { return 4000 }
fn PV_COLS() -> int { return 128 }
fn NU_27() -> int { return 134217728 }

struct PvRows {
    n: int, cell: i64_buf, k: i64_buf,                      // coefficients (128 places for each row), constant
    mag: i64_buf,                                           // largest coefficient or constant; 2^62 when one is above 2^30
    eq: i64_buf,                                            // 1 = the row is an equation
    top: i64_buf, link: i64_buf, next: i64_buf,             // newest column; 0 = not linked, 1 = lower bound, 2 = upper bound, 3 = equation
    ha: i64_buf, hb: i64_buf, ka: i64_buf, kb: i64_buf,     // origin: (ka * row ha + kb * row hb) / d
    d: i64_buf, lossy: i64_buf,                             // lossy: the constant was rounded down
    ref: i64_buf, sum: i64_buf,                             // origin of a row that was not derived: place in the proof, -1 = it explains a name; its sum
    mask: i64_buf, hash: i64_buf, ent: i64_buf, mul: i64_buf,
    log: Ints,                                              // what was linked: row * 2; what was taken out: the row before it, row * 2 + 1
    eqs: Ints,                                              // equations in the order in which they were linked; top = the atom that they remove
    todo: Ints, clash: int, odd: int,                       // contradiction: row + 1; divisor of an equation that has no integer solution
    g: int, t: int, m: int, h: int                          // result of ro_scan
}

struct PvCols {
    n: int, atom: i64_buf, rank: i64_buf, lo: i64_buf, hi: i64_buf, eq: i64_buf, ord: i64_buf, val: i64_buf,
    pos: i64_buf,                                           // place in ord; for an atom that an equation removes the place after which its value is known
    big: bool,                                              // some value is above 2^27
    gap: int, gapat: int                                    // column + 1 without an integer value, the integer below the gap
}

fn pvrows_new() -> PvRows {
    let n = PV_ROWS() + 1
    return PvRows { n: 0, cell: i64_buf(n * PV_COLS()), k: i64_buf(n), mag: i64_buf(n), eq: i64_buf(n), top: i64_buf(n), link: i64_buf(n), next: i64_buf(n),
                    ha: i64_buf(n), hb: i64_buf(n), ka: i64_buf(n), kb: i64_buf(n), d: i64_buf(n), lossy: i64_buf(n), ref: i64_buf(n), sum: i64_buf(n),
                    mask: i64_buf(n), hash: i64_buf(n), ent: i64_buf(n), mul: i64_buf(n), log: ints_new(64), eqs: ints_new(16), todo: ints_new(64), clash: 0, odd: 0, g: 0, t: 0, m: 0, h: 0 }
}

fn pvcols_new() -> PvCols {
    let n = PV_COLS() + 1
    return PvCols { n: 0, atom: i64_buf(n), rank: i64_buf(n), lo: i64_buf(n), hi: i64_buf(n), eq: i64_buf(n), ord: i64_buf(n), val: i64_buf(n), pos: i64_buf(n),
                    big: false, gap: 0, gapat: 0 }
}

// ---- columns ---------------------------------------------------------------------------
fn ro_clear(mut c: i64_buf, at: int, n: int, step: int) {
    mut i = 0
    while i < n {
        c[at + i * step] = 0
        i += 1
    }
}

// The column of an atom, a new one if it had none
fn co_need(mut p: Prover, atom: int) -> int {
    if p.a.col.d[atom] != 0 { return p.a.col.d[atom] - 1 }
    if p.c.n >= PV_COLS() - 1 {
        p.wide = true
        p.spent = p.limit + 1
        return PV_COLS()
    }
    let c = p.c.n
    mut rank = atom + (if p.keep.n > 0 { co_rank(p, atom) } else { 0 })
    // a name takes the place of the atom that it removes
    if p.a.k.d[atom] == PK_NAME() { rank = p.c.rank[p.a.col.d[p.a.y.d[atom]] - 1] }
    p.c.n = c + 1
    p.a.col.d[atom] = c + 1
    p.c.atom[c] = atom
    p.c.rank[c] = rank
    p.c.lo[c] = 0
    p.c.hi[c] = 0
    p.c.eq[c] = 0
    p.c.val[c] = 0
    ro_clear(p.r.cell, c, p.r.n, PV_COLS())
    mut i = c
    while i > 0 {
        if p.c.rank[p.c.ord[i - 1]] < rank { break }
        p.c.ord[i] = p.c.ord[i - 1]
        i -= 1
    }
    p.c.ord[i] = c
    return c
}

// When a condition over some atoms is wanted, all others are newer: they are eliminated first
fn co_rank(p: Prover, atom: int) -> int {
    mut i = 0
    while i < p.keep.n {
        if p.keep.d[i] == atom { return 0 }
        i += 1
    }
    return 1 << 40
}

fn co_back(mut p: Prover, n: int) {
    if p.c.n == n { return }
    mut c = n
    while c < p.c.n {
        p.a.col.d[p.c.atom[c]] = 0
        c += 1
    }
    mut i = 0
    mut to = 0
    while i < p.c.n {
        let at = p.c.ord[i]
        if at < n {
            p.c.ord[to] = at
            to += 1
        }
        i += 1
    }
    p.c.n = n
}

// ---- rows --------------------------------------------------------------------------------
fn ro_new(mut p: Prover, eq: int, mask: int) -> int {
    mut r = p.r.n
    if r >= PV_ROWS() {
        p.spent = p.limit + 1
        r = PV_ROWS() - 1
    }
    p.r.n = r + 1
    p.r.eq[r] = eq
    p.r.mask[r] = mask
    p.r.link[r] = 0
    p.r.ref[r] = 0
    p.r.sum[r] = 0
    p.r.ent[r] = 0
    p.r.d[r] = 1
    p.r.lossy[r] = 0
    p.r.hb[r] = 0 - 1
    p.r.kb[r] = 0
    return r
}

// Size of a number; 2^62 when it is not below 2^30
fn nu_size(a: int) -> int {
    if a >= 0 && a < NU_30() { return a }
    if a < 0 && a > 0 - NU_30() { return 0 - a }
    return NU_LIMB()
}

// A row that was not derived: sum s >= 0 (or == 0); ref tells the proof where it comes from
fn ro_base(mut p: Prover, s: int, eq: int, ref: int, mask: int) {
    if s == 0 { return }
    // the checker stops at the first false number, that one comes before an equation without integer solution
    if p.r.clash != 0 && (p.s.n.d[s] != 0 || p.r.odd == 0) { return }
    let from = p.s.at.d[s]
    let to = from + p.s.n.d[s]
    mut i = from
    while i < to {
        if co_need(p, p.s.atom.d[i]) == PV_COLS() { return }
        i += 1
    }
    let r = ro_new(p, eq, mask)
    p.r.ref[r] = ref
    p.r.sum[r] = s
    ro_clear(p.r.cell, r * PV_COLS(), p.c.n, 1)
    mut m = nu_size(p.s.k.d[s])
    p.r.k[r] = p.s.k.d[s]
    i = from
    while i < to {
        let v = p.s.coef.d[i]
        p.r.cell[r * PV_COLS() + p.a.col.d[p.s.atom.d[i]] - 1] = v
        m = max2(m, nu_size(v))
        i += 1
    }
    p.r.mag[r] = m
    ro_finish(p, r)
}

// One pass over a row with small numbers: common divisor, newest column, hash, largest coefficient
fn ro_scan(mut r: PvRows, rank: i64_buf, at: int, n: int) {
    mut i = 0
    mut best = 0 - 1
    mut top = 0 - 1
    mut h = 0
    mut g = 0
    mut m = 0
    while i < n {
        let v = r.cell[at + i]
        if v != 0 {
            if rank[i] > best {
                best = rank[i]
                top = i
            }
            h = (h * 31 + v * (i * 7919 + 13)) & NU_LOW31()
            mut a = v
            if a < 0 { a = 0 - a }
            if a > m { m = a }
            while a != 0 && g != 1 {
                let t = g % a
                g = a
                a = t
            }
        }
        i += 1
    }
    r.g = g
    r.t = top
    r.h = h
    r.m = m
}

fn ro_scan_big(mut p: Prover, at: int, n: int) {
    mut i = 0
    mut best = 0 - 1
    mut top = 0 - 1
    mut h = 0
    mut g = 0
    mut m = 0
    while i < n {
        let v = p.r.cell[at + i]
        if v != 0 {
            if p.c.rank[i] > best {
                best = p.c.rank[i]
                top = i
            }
            h = nu_hash(nu_hash(h, v), i)
            m = max2(m, nu_size(v))
            if g != 1 { g = nu_gcd(p.w, g, v) }
        }
        i += 1
    }
    p.r.g = g
    p.r.t = top
    p.r.h = h
    p.r.m = m
}

// Row r is written: divides it, finds its newest atom, puts it on the list of rows to be linked
fn ro_finish(mut p: Prover, r: int) {
    let n = p.c.n
    if p.r.mag[r] < NU_LIMB() { ro_scan(p.r, p.c.rank, r * PV_COLS(), n) } else { ro_scan_big(p, r * PV_COLS(), n) }
    let g = p.r.g
    if p.r.t < 0 {
        let sign = nu_sign(p.w, p.r.k[r])
        if sign < 0 || (sign > 0 && p.r.eq[r] == 1) {
            p.r.clash = r + 1
            p.r.odd = 0
        } else { if r == p.r.n - 1 { p.r.n = r } }
        return
    }
    mut to = r
    p.r.hash[r] = p.r.h
    p.r.top[r] = p.r.t
    if g > 1 {
        let q = nu_div(p.w, p.r.k[r], g)
        let exact = nu_mul(p.w, q, g) == p.r.k[r]
        if p.r.eq[r] == 1 && !exact {
            p.r.clash = r + 1
            p.r.odd = g
            return
        }
        if p.r.ref[r] != 0 {
            to = ro_new(p, p.r.eq[r], p.r.mask[r])
            p.r.ha[to] = r
            p.r.ka[to] = 1
            p.r.top[to] = p.r.t
        }
        ro_divide(p, r, to, n, g)
        p.r.k[to] = q
        p.r.d[to] = nu_mul(p.w, p.r.d[to], g)
        p.r.lossy[to] = b2i(!exact)
        p.r.hash[to] = nu_hash(p.r.h, g)
        p.r.mag[to] = max2(if p.r.m < NU_LIMB() { p.r.m / g } else { NU_LIMB() }, nu_size(q))
    }
    ints_push(p.r.todo, to)
}

fn ro_divide(mut p: Prover, r: int, to: int, n: int, g: int) {
    let small = p.r.m < NU_LIMB()
    mut i = 0
    while i < n {
        let v = p.r.cell[r * PV_COLS() + i]
        p.r.cell[to * PV_COLS() + i] = if v == 0 { 0 } else { if small { v / g } else { nu_div(p.w, v, g) } }
        i += 1
    }
}

// cell[to ..] = kx * cell[x ..] + ky * cell[y ..], returns the largest one
fn ro_add(mut c: i64_buf, to: int, x: int, y: int, n: int, kx: int, ky: int) -> int {
    mut i = 0
    mut m = 0
    while i < n {
        let v = c[x + i] * kx + c[y + i] * ky
        c[to + i] = v
        if v > m { m = v }
        if 0 - v > m { m = 0 - v }
        i += 1
    }
    return m
}

fn ro_add_big(mut p: Prover, to: int, x: int, y: int, kx: int, ky: int) -> int {
    mut i = 0
    mut m = 0
    while i < p.c.n {
        let v = nu_add(p.w, nu_mul(p.w, p.r.cell[x + i], kx), nu_mul(p.w, p.r.cell[y + i], ky))
        p.r.cell[to + i] = v
        m = max2(m, nu_size(v))
        i += 1
    }
    return m
}

// A combination of rows x and y in which column t disappears. y is an equation, or both are inequalities with different signs there
fn ro_mix(mut p: Prover, x: int, y: int, t: int) {
    if p.r.clash != 0 { return }
    let a = p.r.cell[x * PV_COLS() + t]
    let b = p.r.cell[y * PV_COLS() + t]
    let g = nu_gcd(p.w, a, b)
    let kx = nu_div(p.w, nu_abs(p.w, b), g)
    mut ky = nu_div(p.w, nu_abs(p.w, a), g)
    if nu_sign(p.w, a) == nu_sign(p.w, b) { ky = nu_neg(p.w, ky) }
    let r = ro_new(p, p.r.eq[x] & p.r.eq[y], bor(p.r.mask[x], p.r.mask[y]))
    p.r.ha[r] = x
    p.r.hb[r] = y
    p.r.ka[r] = kx
    p.r.kb[r] = ky
    p.spent += 1 + (p.c.n >> 4)
    let to = r * PV_COLS()
    if p.r.mag[x] < NU_30() && p.r.mag[y] < NU_30() && nu_size(kx) < NU_30() && nu_size(ky) < NU_30() {
        let m = ro_add(p.r.cell, to, x * PV_COLS(), y * PV_COLS(), p.c.n, kx, ky)
        p.r.k[r] = p.r.k[x] * kx + p.r.k[y] * ky
        p.r.mag[r] = max2(if m < NU_30() { m } else { NU_LIMB() }, nu_size(p.r.k[r]))
        // cells between 2^30 and 2^61 stand for themselves, only the slow path may touch them again
    } else {
        p.w.bad = false
        let big = ro_add_big(p, to, x * PV_COLS(), y * PV_COLS(), kx, ky)
        p.r.k[r] = nu_add(p.w, nu_mul(p.w, p.r.k[x], kx), nu_mul(p.w, p.r.k[y], ky))
        p.r.mag[r] = max2(big, nu_size(p.r.k[r]))
        p.spent += 4
        if p.w.bad {
            // too wide: this row is not used
            p.w.bad = false
            p.wide = true
            p.r.n = r
            return
        }
    }
    ro_finish(p, r)
}

fn ro_twin(p: Prover, r: int, q: int) -> bool {
    if p.r.hash[r] != p.r.hash[q] { return false }
    mut i = 0
    while i < p.c.n {
        if p.r.cell[r * PV_COLS() + i] != p.r.cell[q * PV_COLS() + i] { return false }
        i += 1
    }
    return true
}

// The atom that an equation removes: the newest with the coefficient 1. A wanted condition fixes the order: always the newest
fn ro_pivot(p: Prover, r: int) -> int {
    mut best = 0 - 1
    mut at = p.r.top[r]
    mut i = 0
    if p.keep.n > 0 { return at }
    while i < p.c.n {
        let v = p.r.cell[r * PV_COLS() + i]
        if v == 1 || v == 0 - 1 {
            if p.c.rank[i] > best {
                best = p.c.rank[i]
                at = i
            }
        }
        i += 1
    }
    return at
}

// An equation like 3 * x == 4 * y, where no atom has the coefficient 1: k = x - y gets a name, x is removed everywhere, and the
// equation becomes 3 * k == y. The coefficients get smaller each time as in the algorithm of Euclid
fn ro_rename(mut p: Prover, r: int) -> bool {
    let at = r * PV_COLS()
    let n = p.c.n
    if p.r.mag[r] >= NU_30() || p.keep.n > 0 { return false }
    mut m = 0 - 1
    mut least = NU_30()
    mut i = 0
    while i < n {
        let v = p.r.cell[at + i]
        let a = if v < 0 { 0 - v } else { v }
        if a != 0 && a < least {
            least = a
            m = i
        }
        if a != 0 { if p.a.k.d[p.c.atom[i]] != PK_NAME() { ao_sum(p, p.c.atom[i]) } }
        i += 1
    }
    if least == 1 { return false }
    let d = p.r.cell[at + m]
    i = 0
    while i < n {
        let a = p.c.atom[i]
        lc_add(p, if p.a.k.d[a] == PK_NAME() { p.a.x.d[a] } else { p.a.sum.d[a] }, p.r.cell[at + i] / d)
        i += 1
    }
    p.s.sk = nu_add(p.w, p.s.sk, p.r.k[r] / d)
    let s = lc_seal(p)
    if s == 0 { return false }
    let c = co_need(p, ao_make(p, PK_NAME(), s, p.c.atom[m], 0, 0))
    if c != n { return false }
    let e = ro_new(p, 1, 0)
    let to = e * PV_COLS()
    p.r.ref[e] = 0 - 1
    i = 0
    while i < n {
        p.r.cell[to + i] = p.r.cell[at + i] / d
        i += 1
    }
    p.r.cell[to + c] = 0 - 1
    p.r.k[e] = p.r.k[r] / d
    p.r.mag[e] = p.r.mag[r]
    ints_push(p.r.todo, r)
    ro_remove(p, e, m)
    return true
}

fn ro_equation(mut p: Prover, r: int) {
    let t = ro_pivot(p, r)
    let v = p.r.cell[r * PV_COLS() + t]
    if v != 1 && v != 0 - 1 { if ro_rename(p, r) { return } }
    ro_remove(p, r, t)
}

// Equation r removes atom t from all other rows
fn ro_remove(mut p: Prover, r: int, t: int) {
    p.r.top[r] = t
    p.c.eq[t] = r + 1
    p.r.link[r] = 3
    ints_push(p.r.eqs, r)
    ints_push(p.r.log, r * 2)
    let all = p.r.n
    p.spent += all >> 5
    mut q = 0
    while q < all {
        if p.r.cell[q * PV_COLS() + t] != 0 && p.r.link[q] != 0 && p.r.link[q] != 3 {
            ro_cut(p, q)
            ro_mix(p, q, r, t)
        }
        q += 1
    }
}

// Takes a row out of its list
fn ro_cut(mut p: Prover, r: int) {
    let t = p.r.top[r]
    let low = p.r.link[r] == 1
    mut q = if low { p.c.lo[t] } else { p.c.hi[t] }
    mut before = 0
    while q != r + 1 {
        before = q
        q = p.r.next[q - 1]
    }
    ro_chain(p, t, low, before, p.r.next[r])
    p.r.link[r] = 0
    ints_push(p.r.log, before)
    ints_push(p.r.log, r * 2 + 1)
}

// What follows "before" (0 = the head) in the list of lower or upper bounds of a column
fn ro_chain(mut p: Prover, t: int, low: bool, before: int, x: int) {
    if before != 0 {
        p.r.next[before - 1] = x
        return
    }
    if low { p.c.lo[t] = x } else { p.c.hi[t] = x }
}

fn ro_link(mut p: Prover, r: int) {
    mut i = 0
    while i < p.r.eqs.n {
        let e = p.r.eqs.d[i]
        if p.r.cell[r * PV_COLS() + p.r.top[e]] != 0 {
            ro_mix(p, r, e, p.r.top[e])
            return
        }
        i += 1
    }
    if p.r.eq[r] == 1 {
        ro_equation(p, r)
        return
    }
    let t = p.r.top[r]
    let low = nu_sign(p.w, p.r.cell[r * PV_COLS() + t]) > 0
    mut q = if low { p.c.lo[t] } else { p.c.hi[t] }
    while q != 0 {
        if ro_twin(p, r, q - 1) { if !nu_less(p.w, p.r.k[r], p.r.k[q - 1]) { return } }
        q = p.r.next[q - 1]
    }
    ints_push(p.r.log, r * 2)
    p.r.next[r] = if low { p.c.lo[t] } else { p.c.hi[t] }
    p.r.link[r] = if low { 1 } else { 2 }
    ro_chain(p, t, low, 0, r + 1)
    q = if low { p.c.hi[t] } else { p.c.lo[t] }
    while q != 0 {
        ro_mix(p, r, q - 1, t)
        q = p.r.next[q - 1]
    }
}

// Links all new rows; false = they contradict each other
fn ro_settle(mut p: Prover) -> bool {
    while p.r.todo.n > 0 && p.r.clash == 0 && p.spent <= p.limit { ro_link(p, ints_pop(p.r.todo)) }
    p.r.todo.n = 0
    return p.r.clash == 0
}

// Takes back the newest links, then the newest rows
fn ro_back(mut p: Prover, n: int, links: int) {
    while p.r.log.n > links {
        let what = ints_pop(p.r.log)
        let r = what / 2
        let t = p.r.top[r]
        if (what & 1) == 1 {
            let low = nu_sign(p.w, p.r.cell[r * PV_COLS() + t]) > 0
            ro_chain(p, t, low, ints_pop(p.r.log), r + 1)
            p.r.link[r] = if low { 1 } else { 2 }
        } else {
            if p.r.link[r] == 3 {
                p.c.eq[t] = 0
                p.r.eqs.n -= 1
            } else { ro_chain(p, t, p.r.link[r] == 1, 0, p.r.next[r]) }
            p.r.link[r] = 0
        }
    }
    p.r.n = n
    p.r.clash = 0
    p.r.odd = 0
    p.r.todo.n = 0
}

// ---- values ---------------------------------------------------------------------------------
fn ro_dot(c: i64_buf, v: i64_buf, at: int, n: int) -> int {
    mut i = 0
    mut s = 0
    while i < n {
        s += c[at + i] * v[i]
        i += 1
    }
    return s
}

// Value of row r without the column that has no value yet
fn mo_row(mut p: Prover, r: int) -> int {
    if !p.c.big && p.r.mag[r] < NU_27() { return p.r.k[r] + ro_dot(p.r.cell, p.c.val, r * PV_COLS(), p.c.n) }
    mut s = p.r.k[r]
    mut i = 0
    while i < p.c.n {
        let v = p.r.cell[r * PV_COLS() + i]
        if v != 0 && p.c.val[i] != 0 { s = nu_add(p.w, s, nu_mul(p.w, v, p.c.val[i])) }
        i += 1
    }
    return s
}

// When is the value of an atom known that an equation removes? The newest equations first: older ones may contain what they remove
fn mo_order(mut p: Prover) {
    mut i = 0
    while i < p.c.n {
        p.c.pos[p.c.ord[i]] = i
        i += 1
    }
    i = p.r.eqs.n - 1
    while i >= 0 {
        let e = p.r.eqs.d[i]
        let t = p.r.top[e]
        mut last = 0 - 1
        mut c = 0
        while c < p.c.n {
            if p.r.cell[e * PV_COLS() + c] != 0 && c != t { last = max2(last, p.c.pos[c]) }
            c += 1
        }
        p.c.pos[t] = last
        i -= 1
    }
}

fn mo_set(mut p: Prover, c: int, v: int) {
    p.c.val[c] = v
    p.a.now.d[p.c.atom[c]] = v
    p.a.stamp.d[p.c.atom[c]] = p.stamp
    if v >= NU_27() || v <= 0 - NU_27() { p.c.big = true }
}

// No integer lies between the bounds of this column: the lower one is taken so that all atoms have values
fn mo_gap(mut p: Prover, c: int, v: int) {
    if p.c.gap != 0 { return }
    p.c.gap = c + 1
    p.c.gapat = v
}

// Values that follow from equations after place at
fn mo_equations(mut p: Prover, at: int) {
    mut i = p.r.eqs.n - 1
    while i >= 0 {
        let e = p.r.eqs.d[i]
        let c = p.r.top[e]
        if p.c.pos[c] == at {
            let a = p.r.cell[e * PV_COLS() + c]
            mut v = mo_row(p, e)
            if nu_sign(p.w, a) > 0 { v = nu_neg(p.w, v) }
            if a != 1 && a != 0 - 1 {
                let k = nu_abs(p.w, a)
                let q = nu_div(p.w, v, k)
                if nu_mul(p.w, q, k) != v { mo_gap(p, c, q) }
                v = q
            }
            mo_set(p, c, v)
        }
        i -= 1
    }
}

// Chooses integers for all columns, the oldest first. False: between the bounds of column gap - 1 there is none
fn mo_solve(mut p: Prover) -> bool {
    p.stamp += 1
    p.c.big = false
    p.c.gap = 0
    ro_clear(p.c.val, 0, p.c.n, 1)
    if p.r.eqs.n > 0 {
        mo_order(p)
        mo_equations(p, 0 - 1)
    }
    mut i = 0
    while i < p.c.n {
        let c = p.c.ord[i]
        if p.c.eq[c] == 0 {
            mut has_lo = false
            mut has_hi = false
            mut lo = 0
            mut hi = 0
            mut q = p.c.lo[c]
            while q != 0 {
                let b = nu_neg(p.w, nu_div(p.w, mo_row(p, q - 1), p.r.cell[(q - 1) * PV_COLS() + c]))
                if !has_lo || nu_less(p.w, lo, b) { lo = b }
                has_lo = true
                q = p.r.next[q - 1]
            }
            q = p.c.hi[c]
            while q != 0 {
                let t = nu_div(p.w, mo_row(p, q - 1), nu_neg(p.w, p.r.cell[(q - 1) * PV_COLS() + c]))
                if !has_hi || nu_less(p.w, t, hi) { hi = t }
                has_hi = true
                q = p.r.next[q - 1]
            }
            if has_lo && has_hi && nu_less(p.w, hi, lo) { mo_gap(p, c, hi) }
            mut w = mo_wish(p, p.c.atom[c])
            if has_lo && nu_less(p.w, w, lo) { w = lo }
            if has_hi && nu_less(p.w, hi, w) { w = hi }
            mo_set(p, c, w)
            if p.r.eqs.n > 0 { mo_equations(p, i) }
        }
        i += 1
    }
    // other atoms may have been looked at before all values were chosen: only the columns are known
    p.stamp += 1
    i = 0
    while i < p.c.n {
        p.a.stamp.d[p.c.atom[i]] = p.stamp
        i += 1
    }
    p.spent += 1 + (p.c.n >> 3)
    return p.c.gap == 0
}

// Value of an atom in the present model; atoms without a column get what follows from their content
fn mo_atom(mut p: Prover, a: int) -> int {
    if p.a.stamp.d[a] == p.stamp { return p.a.now.d[a] }
    // an application that is asked for while its own arguments are compared has the value 0
    let was = p.a.now.d[a]
    let old = p.a.stamp.d[a]
    if p.a.k.d[a] == PK_APP() {
        p.a.now.d[a] = 0
        p.a.stamp.d[a] = p.stamp
    }
    let v = mo_wish(p, a)
    if p.a.k.d[a] == PK_APP() {
        p.a.now.d[a] = was
        p.a.stamp.d[a] = old
    }
    if p.a.mask.d[a] < PK_OPEN() {
        p.a.now.d[a] = v
        p.a.stamp.d[a] = p.stamp
    }
    return v
}

// The value an atom should have when nothing else is known about it than its content
fn mo_wish(mut p: Prover, a: int) -> int {
    let k = p.a.k.d[a]
    let x = p.a.x.d[a]
    if k == PK_VAR() { return mo_free(p, a, x) }
    if k == PK_NEW() { return if p.a.stamp.d[a] > p.start { p.a.now.d[a] } else { 0 } }
    if k == PK_NAME() { return mo_sum(p, x) }
    if k == PK_MUL() {
        mut v = nu_mul(p.w, mo_atom(p, x), mo_atom(p, p.a.y.d[a]))
        if p.a.z.d[a] != 0 { v = nu_mul(p.w, v, mo_atom(p, p.a.z.d[a])) }
        if p.a.w.d[a] != 0 { v = nu_mul(p.w, v, mo_atom(p, p.a.w.d[a])) }
        if p.w.bad {
            // A product that is too wide has no value here, but the rest of the facts may still contradict each other
            p.w.bad = false
            p.wide = true
            return 0
        }
        return v
    }
    if k == PK_APP() { return mo_app(p, x, p.a.y.d[a]) }
    if k == PK_IF() { return mo_sum(p, if mo_true(p, x) == 1 { p.a.y.d[a] } else { p.a.z.d[a] }) }
    let left = mo_sum(p, x)
    let right = mo_sum(p, p.a.y.d[a])
    if k == PK_MIN() { return if nu_less(p.w, left, right) { left } else { right } }
    if k == PK_DIV() && nu_sign(p.w, right) > 0 { return nu_div(p.w, left, right) }
    return 0
}

// An unknown keeps the value it had in this question, else 0; moved into its limits
fn mo_free(mut p: Prover, a: int, n: int) -> int {
    let lo = p.t.b.d[n]
    let hi = p.t.c.d[n]
    mut v = if p.a.stamp.d[a] > p.start { p.a.now.d[a] } else { 0 }
    if hi != 0 {
        let h = mo_sum(p, p.nd.val.d[hi])
        if nu_less(p.w, h, v) { v = h }
    }
    if lo != 0 {
        let l = mo_sum(p, p.nd.val.d[lo])
        if nu_less(p.w, v, l) { v = l }
    }
    return v
}

fn mo_sum(mut p: Prover, s: int) -> int {
    mut v = p.s.k.d[s]
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        let x = mo_atom(p, p.s.atom.d[i])
        if x != 0 {
            let c = p.s.coef.d[i]
            if c == 1 { v = nu_add(p.w, v, x) } else { v = nu_add(p.w, v, nu_mul(p.w, c, x)) }
        }
        i += 1
    }
    return v
}

// 1 = true in the model, 0 = false, 2 = cannot be told ("for all")
fn mo_true(mut p: Prover, f: int) -> int {
    let a = if f < 0 { 0 - f } else { f }
    let k = p.a.k.d[a]
    mut v = 2
    if k == PK_GE() { v = b2i(nu_sign(p.w, mo_sum(p, p.a.x.d[a])) >= 0) }
    if k == PK_EQ() { v = b2i(mo_sum(p, p.a.x.d[a]) == 0) }
    if k == PK_ALL() { v = iv_look(p, a) }
    if k == PK_BOTH() {
        v = mo_true(p, p.a.x.d[a])
        if v != 0 {
            let w = mo_true(p, p.a.y.d[a])
            if w != 1 { v = w }
        }
    }
    if f < 0 && v != 2 { return 1 - v }
    return v
}

// Value of function f for one number. Where nothing is known a function has the value of the nearest known place before
fn mo_run(mut p: Prover, f: int, x: int) -> int {
    let k = p.a.k.d[f]
    if k == PK_SET() {
        if mo_sum(p, p.a.y.d[f]) == x { return mo_sum(p, p.a.z.d[f]) }
        return mo_run(p, p.a.x.d[f], x)
    }
    if k == PK_PICK() { return mo_run(p, if mo_true(p, p.a.x.d[f]) == 1 { p.a.y.d[f] } else { p.a.z.d[f] }, x) }
    if k == PK_PART() { return mo_run(p, p.a.x.d[f], nu_add(p.w, x, mo_sum(p, p.a.y.d[f]))) }
    mut below = 0
    mut above = 0
    mut nb = 0
    mut na = 0
    mut c = 0
    while c < p.c.n {
        let a = p.c.atom[c]
        if p.a.k.d[a] == PK_APP() && p.a.x.d[a] == f && p.a.stamp.d[a] == p.stamp {
            let list = p.a.y.d[a]
            if p.a.y.d[list] == 0 && p.a.z.d[list] == 0 {
                let y = mo_sum(p, p.a.x.d[list])
                if y == x { return p.a.now.d[a] }
                if nu_less(p.w, y, x) {
                    if below == 0 || nu_less(p.w, nb, y) {
                        below = a
                        nb = y
                    }
                } else {
                    if above == 0 || nu_less(p.w, y, na) {
                        above = a
                        na = y
                    }
                }
            }
        }
        c += 1
    }
    if below != 0 { return p.a.now.d[below] }
    if above != 0 { return p.a.now.d[above] }
    return mo_range(p, f)
}

fn mo_range(mut p: Prover, f: int) -> int {
    let n = p.a.x.d[f]
    if n == 0 { return 0 }
    mut v = 0
    if p.t.c.d[n] != 0 {
        let h = mo_sum(p, p.nd.val.d[p.t.c.d[n]])
        if nu_less(p.w, h, v) { v = h }
    }
    if p.t.b.d[n] != 0 {
        let l = mo_sum(p, p.nd.val.d[p.t.b.d[n]])
        if nu_less(p.w, v, l) { v = l }
    }
    return v
}

fn mo_app(mut p: Prover, f: int, args: int) -> int {
    if p.a.y.d[args] == 0 && p.a.z.d[args] == 0 { return mo_run(p, f, mo_sum(p, p.a.x.d[args])) }
    if p.a.k.d[f] != PK_FUN() { return 0 }
    if p.a.x.d[f] == 0 {
        // bits of both
        let x = mo_sum(p, p.a.x.d[args])
        let y = mo_sum(p, p.a.x.d[p.a.y.d[args]])
        if nu_small(x) && nu_small(y) { return x & y }
        return 0
    }
    mut c = 0
    while c < p.c.n {
        let a = p.c.atom[c]
        if p.a.k.d[a] == PK_APP() && p.a.x.d[a] == f && p.a.stamp.d[a] == p.stamp { if mo_same(p, p.a.y.d[a], args) { return p.a.now.d[a] } }
        c += 1
    }
    return mo_range(p, f)
}

// Do two lists of arguments have the same values?
fn mo_same(mut p: Prover, a: int, b: int) -> bool {
    mut x = a
    mut y = b
    while x != 0 && y != 0 {
        if x == y { return true }
        if p.a.z.d[x] != p.a.z.d[y] { return false }
        if p.a.x.d[x] != p.a.x.d[y] {
            if p.a.z.d[x] == 1 { return false }
            if mo_sum(p, p.a.x.d[x]) != mo_sum(p, p.a.x.d[y]) { return false }
        }
        x = p.a.y.d[x]
        y = p.a.y.d[y]
    }
    return x == y
}
