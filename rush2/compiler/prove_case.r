// Search of the solver: which facts, definitions, products and cases to use, and the proof that comes out of it.

// Steps of a proof that make formulas known
fn GK_GOAL() -> int { return 1 }      // the negated goal
fn GK_ALT() -> int { return 2 }       // assumption of one case
fn GK_FACT() -> int { return 3 }      // item
fn GK_DEF() -> int { return 4 }       // atom
fn GK_PROD() -> int { return 5 }      // place, place
fn GK_CUT() -> int { return 6 }       // first weight, number of weights, divisor
fn GK_NEW() -> int { return 7 }       // place, order, atom

// Kinds of cases; the numbers are those of the checker
fn CA_CASE() -> int { return 7 }      // formula, place
fn CA_SIGN() -> int { return 8 }      // sum
fn CA_KIND() -> int { return 9 }      // atom, side
fn CA_SAME() -> int { return 10 }     // atom, atom
fn CA_USE() -> int { return 11 }      // "for all", place, sum
fn CA_ITEM() -> int { return 20 }     // item that becomes known without cases

fn PV_PLACE() -> int { return 1048576 }  // place = step * 2^20 + slot

// ---- what is known on this path -----------------------------------------------------------
fn pg_new(mut p: Prover, k: int, x: int, y: int, z: int, m: int) -> int {
    ints_push(p.g.gx, x)
    ints_push(p.g.gy, y)
    ints_push(p.g.gz, z)
    ints_push(p.g.gn, 0)
    ints_push(p.g.gm, m)
    ints_push(p.g.gs, 0)
    ints_push(p.g.gi, 0)
    return ints_push(p.g.gk, k)
}

fn am_row(mut p: Prover, s: int, eq: int, g: int) {
    let j = p.g.gn.d[g]
    p.g.gn.d[g] = j + 1 + eq
    if s == 0 { p.wide = true }
    ro_base(p, s, eq, g * PV_PLACE() + j, p.g.gm.d[g])
}

// k * v + n * w + rest >= 0
fn am_ge(mut p: Prover, v: int, k: int, w: int, n: int, rest: int, g: int) { am_row(p, lc_lin(p, v, k, w, n, rest), 0, g) }

// A formula becomes known; taken apart in the same order as the checker does it
fn am_form(mut p: Prover, f: int, g: int) {
    let a = if f < 0 { 0 - f } else { f }
    let k = p.a.k.d[a]
    if f == 0 {
        p.wide = true
        return
    }
    if k == PK_GE() {
        if f > 0 { am_row(p, p.a.x.d[a], 0, g) } else { am_ge(p, p.a.x.d[a], 0 - 1, 1, 0, 0 - 1, g) }
        return
    }
    if k == PK_EQ() && f > 0 {
        am_row(p, p.a.x.d[a], 1, g)
        return
    }
    if k == PK_BOTH() && f > 0 {
        am_form(p, p.a.x.d[a], g)
        am_form(p, p.a.y.d[a], g)
        return
    }
    let j = p.g.gn.d[g]
    p.g.gn.d[g] = j + 1
    am_later(p, f, g * PV_PLACE() + j)
}

// A formula with cases: its atoms take part from now on
fn am_later(mut p: Prover, f: int, ref: int) {
    ints_push(p.kn.f, f)
    ints_push(p.kn.ref, ref)
    let a = if f < 0 { 0 - f } else { f }
    co_form(p, a)
    if f < 0 && p.a.k.d[a] == PK_ALL() { am_new(p, a, ref) }
}

fn co_form(mut p: Prover, a: int) {
    let k = p.a.k.d[a]
    if k == PK_GE() || k == PK_EQ() { co_sum(p, p.a.x.d[a]) }
    if k == PK_BOTH() {
        let x = p.a.x.d[a]
        let y = p.a.y.d[a]
        co_form(p, if x < 0 { 0 - x } else { x })
        co_form(p, if y < 0 { 0 - y } else { y })
    }
    if k == PK_ALL() {
        co_sum(p, p.a.z.d[a])
        co_sum(p, p.a.w.d[a])
    }
}

fn co_sum(mut p: Prover, s: int) {
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        co_need(p, p.s.atom.d[i])
        i += 1
    }
}

// Atoms inside of an atom take part too, facts about them may matter
fn co_inside(mut p: Prover, a: int) {
    let k = p.a.k.d[a]
    let x = p.a.x.d[a]
    let y = p.a.y.d[a]
    if k == PK_VAR() || k == PK_NEW() || k == PK_FUN() { return }
    if k == PK_MUL() {
        co_need(p, x)
        co_need(p, y)
        if p.a.z.d[a] != 0 { co_need(p, p.a.z.d[a]) }
        if p.a.w.d[a] != 0 { co_need(p, p.a.w.d[a]) }
        return
    }
    if k == PK_DIV() || k == PK_MIN() {
        co_sum(p, x)
        co_sum(p, y)
        return
    }
    if k == PK_IF() || k == PK_PICK() { co_form(p, if x < 0 { 0 - x } else { x }) }
    if k == PK_APP() || k == PK_SET() || k == PK_PART() || (k == PK_LIST() && p.a.z.d[a] == 1) { co_inside(p, x) }
    if k == PK_LIST() && p.a.z.d[a] == 0 { co_sum(p, x) }
    if k == PK_APP() || k == PK_LIST() { co_inside(p, y) }
    if k == PK_SET() || k == PK_PART() { co_sum(p, y) }
    if k == PK_PICK() {
        co_inside(p, y)
        co_inside(p, p.a.z.d[a])
    }
}

// "Not for all": gives the example a name. It is the least one (order 1) or the greatest one (order 2)
fn am_new(mut p: Prover, all: int, ref: int) {
    p.news += 1
    let mask = p.g.gm.d[ref / PV_PLACE()]
    let g = pg_new(p, GK_NEW(), ref, p.b.order, 0, mask)
    let atom = ao_make(p, PK_NEW(), p.news, g, 0, 0)
    p.a.mask.d[atom] = bor(mask, 1)                               // bit 0: contains a constant that must have a name first
    p.g.gz.d[g] = atom
    let x = ao_sum(p, atom)
    let n = p.a.x.d[all]
    let env = p.a.y.d[all]
    am_ge(p, x, 1, p.a.z.d[all], 0 - 1, 0, g)
    am_ge(p, p.a.w.d[all], 1, x, 0 - 1, 0 - 1, g)
    let j = p.g.gn.d[g]
    p.g.gn.d[g] = j + 1
    if p.b.order == 1 { am_later(p, ao_make(p, PK_ALL(), n, env, p.a.z.d[all], x), g * PV_PLACE() + j) }
    if p.b.order == 2 { am_later(p, ao_make(p, PK_ALL(), n, env, lc_lin(p, x, 1, 1, 0, 1), p.a.w.d[all]), g * PV_PLACE() + j) }
    am_form(p, 0 - iv_body(p, all, x), g)
}

// Body of a "for all" for the value x
fn iv_body(mut p: Prover, all: int, x: int) -> int {
    let n = p.a.x.d[all]
    p.deep = 0
    let v = va_node(p, p.t.d.d[n], va_name(p, p.t.a.d[n], x, p.a.y.d[all]))
    if p.t.k.d[n] == X_ANY() { return 0 - v }
    return v
}

// ---- facts ----------------------------------------------------------------------------------
fn fa_group(mut p: Prover, item: int) -> int {
    let head = p.it.head.d[item]
    if p.it.grpat.d[head] != p.start {
        p.it.grpat.d[head] = p.start
        p.it.grp.d[head] = pg_new(p, GK_FACT(), head, 0, 0, 0)
    }
    return p.it.grp.d[head]
}

fn fa_place(mut p: Prover, item: int) -> int { return fa_group(p, item) * PV_PLACE() + p.it.j.d[item] }

fn fa_use(mut p: Prover, item: int) {
    p.it.live.d[item] = 1
    ints_push(p.it.trail, item + 1)
    let place = fa_place(p, item)
    if p.it.kind.d[item] == 2 { am_later(p, p.it.v.d[item], place) } else { ro_base(p, p.it.v.d[item], p.it.kind.d[item], place, 0) }
}

// How many atoms of a sum are new for this question
fn fa_strange(p: Prover, s: int) -> int {
    mut n = 0
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        if p.a.col.d[p.s.atom.d[i]] == 0 { n += 1 }
        i += 1
    }
    return n
}

fn fa_broken(mut p: Prover, item: int) -> bool {
    let v = mo_sum(p, p.it.v.d[item])
    if p.it.kind.d[item] == 1 { return v != 0 }
    return nu_sign(p.w, v) < 0
}

// Uses one fact that mentions atoms of the question and is broken by the model; the one with the fewest new atoms, the latest of them
fn fa_pick(mut p: Prover) -> bool {
    p.it.stamp += 1
    p.it.pend.n = 0
    mut best = 0 - 1
    mut least = 1000
    mut c = 0
    mut seen = 0
    while c < p.c.n {
        mut u = p.a.occ.d[p.c.atom[c]]
        while u != 0 {
            let i = p.it.use_item.d[u - 1]
            u = p.it.use_next.d[u - 1] & 4294967295
            if p.it.mark.d[i] != p.it.stamp {
                p.it.mark.d[i] = p.it.stamp
                seen += 1
                if p.it.live.d[i] == 0 {
                    if p.it.kind.d[i] == 2 { ints_push(p.it.pend, i) } else {
                        if fa_broken(p, i) {
                            // a candidate that is not proved yet costs more than a fact
                            let n = fa_strange(p, p.it.v.d[i]) * 2 + b2i(p.it.cand.d[i] != 0)
                            if n < least || (n == least && i > best) {
                                least = n
                                best = i
                            }
                        }
                    }
                }
            }
        }
        c += 1
    }
    p.spent += seen >> 2
    if best < 0 { return false }
    fa_use(p, best)
    return true
}

// The same for all facts, also those that share nothing with the question: they may contradict each other
fn fa_pick_any(mut p: Prover) -> bool {
    mut i = 0
    while i < p.it.kind.n {
        if p.it.mark.d[i] != p.it.stamp && p.it.live.d[i] == 0 && p.it.kind.d[i] != 2 {
            if fa_broken(p, i) {
                fa_use(p, i)
                return true
            }
        }
        i += 1
    }
    p.spent += p.it.kind.n >> 2
    return false
}

// ---- definitions -------------------------------------------------------------------------------
// The step of the proof that says the definition of an atom; one for each question
fn de_group(mut p: Prover, a: int) -> int {
    if p.a.grp.d[a] >> 24 == p.start { return p.a.grp.d[a] & 16777215 }
    let g = pg_new(p, GK_DEF(), a, 0, 0, p.a.mask.d[a])
    p.a.grp.d[a] = (p.start << 24) + g
    let n = de_node(p, a)
    p.g.gn.d[g] = if n == 0 { 2 } else { b2i(p.t.b.d[n] != 0) + b2i(p.t.c.d[n] != 0) }
    return g
}

fn de_use(mut p: Prover, a: int) {
    p.a.def.d[a] = 1
    ints_push(p.it.trail, 0 - a)
    let g = de_group(p, a)
    p.g.gn.d[g] = 0
    let k = p.a.k.d[a]
    let v = ao_sum(p, a)
    let x = p.a.x.d[a]
    let y = p.a.y.d[a]
    if k == PK_MIN() {
        am_ge(p, x, 1, v, 0 - 1, 0, g)
        am_ge(p, y, 1, v, 0 - 1, 0, g)
        return
    }
    if k == PK_DIV() {
        de_div(p, x, y, v, g)
        return
    }
    let n = if k == PK_VAR() { x } else { p.a.x.d[x] }
    if p.t.b.d[n] != 0 { am_ge(p, v, 1, p.nd.val.d[p.t.b.d[n]], 0 - 1, 0, g) }
    if p.t.c.d[n] != 0 { am_ge(p, p.nd.val.d[p.t.c.d[n]], 1, v, 0 - 1, 0, g) }
}

// Row 0 or 1 of the definition of an atom without adding it: the sum that is >= 0; 0 = there is none
fn de_side(mut p: Prover, a: int, i: int) -> int {
    let k = p.a.k.d[a]
    let v = ao_sum(p, a)
    let x = p.a.x.d[a]
    let y = p.a.y.d[a]
    if k == PK_MIN() { return lc_lin(p, if i == 0 { x } else { y }, 1, v, 0 - 1, 0) }
    if k == PK_DIV() && lc_is_const(p, y) {
        let d = p.s.k.d[y]
        if nu_sign(p.w, d) <= 0 { return 0 }
        if i == 0 { return lc_lin(p, x, 1, v, nu_neg(p.w, d), 0) }
        return lc_lin(p, v, d, x, 0 - 1, nu_add(p.w, d, 0 - 1))
    }
    let n = de_node(p, a)
    if n == 0 { return 0 }
    let limit = if i == 0 { p.t.b.d[n] } else { p.t.c.d[n] }
    if limit == 0 { return 0 }
    if i == 0 { return lc_lin(p, v, 1, p.nd.val.d[limit], 0 - 1, 0) }
    return lc_lin(p, p.nd.val.d[limit], 1, v, 0 - 1, 0)
}

// x - y * v >= 0 and y * v + y - 1 - x >= 0
fn de_div(mut p: Prover, x: int, y: int, v: int, g: int) {
    lc_prod(p, y, v, true)
    lc_add(p, x, 1)
    am_row(p, lc_seal(p), 0, g)
    lc_prod(p, y, v, false)
    lc_add(p, y, 1)
    lc_add(p, x, 0 - 1)
    p.s.sk = nu_add(p.w, p.s.sk, 0 - 1)
    am_row(p, lc_seal(p), 0, g)
}

// Limits of an unknown or of a function: the node that says them, 0 = none
fn de_node(p: Prover, a: int) -> int {
    mut n = 0
    if p.a.k.d[a] == PK_VAR() { n = p.a.x.d[a] }
    if p.a.k.d[a] == PK_APP() { if p.a.k.d[p.a.x.d[a]] == PK_FUN() { n = p.a.x.d[p.a.x.d[a]] } }
    if n != 0 { if p.t.b.d[n] == 0 && p.t.c.d[n] == 0 { return 0 } }
    return n
}

// Uses the definitions that the model breaks
fn de_pick(mut p: Prover) -> bool {
    mut found = false
    mut c = 0
    let all = p.c.n
    while c < all {
        let a = p.c.atom[c]
        if p.a.def.d[a] == 0 {
            let v = p.c.val[c]
            let k = p.a.k.d[a]
            mut broken = false
            if k == PK_MIN() { broken = nu_less(p.w, mo_sum(p, p.a.x.d[a]), v) || nu_less(p.w, mo_sum(p, p.a.y.d[a]), v) }
            if k == PK_DIV() && lc_is_const(p, p.a.y.d[a]) { if nu_sign(p.w, p.s.k.d[p.a.y.d[a]]) > 0 { broken = v != mo_wish(p, a) } }
            let n = de_node(p, a)
            if n != 0 {
                if p.t.b.d[n] != 0 { broken = nu_less(p.w, v, mo_sum(p, p.nd.val.d[p.t.b.d[n]])) }
                if p.t.c.d[n] != 0 && !broken { broken = nu_less(p.w, mo_sum(p, p.nd.val.d[p.t.c.d[n]]), v) }
            }
            if broken {
                de_use(p, a)
                found = true
            }
        }
        c += 1
    }
    return found
}

// ---- products -----------------------------------------------------------------------------------
// A product has a wrong value in the model. A row r >= 0 that contains one part of it, times the other factors, whose signs
// are known, is a true row, too. One that the model breaks is added

// Value of atom a times product b: the one in the model if it takes part, else the product of the values
fn mu_value(mut p: Prover, a: int, b: int) -> int {
    let m = mu_find(p, a, b)
    if m > 0 { if p.a.col.d[m] != 0 { return p.a.now.d[m] } }
    p.b.fresh += 1
    return nu_mul(p.w, mo_atom(p, a), mo_atom(p, b))
}

fn mu_find(mut p: Prover, a: int, b: int) -> int {
    p.f4.n = 0
    if p.a.k.d[a] == PK_MUL() { ao_factors(p, a) } else { ints_push(p.f4, a) }
    if p.a.k.d[b] == PK_MUL() { ao_factors(p, b) } else { ints_push(p.f4, b) }
    if p.f4.n > 4 { return 0 - 1 }
    ao_order(p)
    return ao_find(p, PK_MUL(), p.f4.d[0], p.f4.d[1], p.f4.d[2], p.f4.d[3])
}

// Number of factors of an atom
fn ao_degree(p: Prover, a: int) -> int {
    if p.a.k.d[a] != PK_MUL() { return 1 }
    if p.a.z.d[a] == 0 { return 2 }
    return if p.a.w.d[a] == 0 { 3 } else { 4 }
}

// Value of s * c in the model; p.b.fresh counts the products that are new, a high degree is worse than any number of them
fn mu_test(mut p: Prover, s: int, c: int) -> int {
    let own = ao_degree(p, c)
    mut degree = own
    p.b.fresh = 0
    mut v = nu_mul(p.w, p.s.k.d[s], mo_atom(p, c))
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        v = nu_add(p.w, v, nu_mul(p.w, p.s.coef.d[i], mu_value(p, p.s.atom.d[i], c)))
        degree = max2(degree, own + ao_degree(p, p.s.atom.d[i]))
        i += 1
    }
    p.b.fresh = min2(p.b.fresh, 15) + degree * 16
    return v
}

// Looks for a row that says a >= k or a <= -k with k >= 0. Result: p.b.sum = a - k or -a - k (0 = none), p.b.from = where it stands
fn mu_sign(mut p: Prover, a: int) {
    p.b.sum = 0
    p.b.from = 0
    mu_better(p, a, de_side(p, a, 0), 0, 0 - 1)
    mu_better(p, a, de_side(p, a, 1), 0, 0 - 2)
    mut u = p.a.occ.d[a]
    while u != 0 {
        let i = p.it.use_item.d[u - 1]
        u = p.it.use_next.d[u - 1] & 4294967295
        if p.it.kind.d[i] != 2 && p.it.live.d[i] != 2 { mu_better(p, a, p.it.v.d[i], p.it.kind.d[i], 0 - 3 - i * 2) }
    }
    mut r = 0
    while r < p.r.n {
        if p.r.ref[r] > 0 { mu_better(p, a, p.r.sum[r], p.r.eq[r], p.r.ref[r]) }
        r += 1
    }
    if p.b.sum == 0 && p.a.col.d[a] != 0 { mu_derived(p, a) }
}

fn mu_better(mut p: Prover, a: int, s: int, eq: int, from: int) {
    if s == 0 { return }
    if p.s.n.d[s] != 1 { return }
    let at = p.s.at.d[s]
    let k = p.s.k.d[s]
    let c = p.s.coef.d[at]
    if p.s.atom.d[at] != a || (c != 1 && c != 0 - 1) { return }
    if nu_sign(p.w, k) > 0 {
        if eq == 0 { return }
        p.b.sum = lc_lin(p, s, 0 - 1, 1, 0, 0)          // a == number: the other half of the equation
        p.b.from = if from < 0 { from - 1 } else { from + 1 }
        return
    }
    if p.b.sum != 0 { if !nu_less(p.w, k, p.s.k.d[p.b.sum]) { return } }
    p.b.sum = s
    p.b.from = from
}

// A derived row in which a stands alone
fn mu_derived(mut p: Prover, a: int) {
    let c = p.a.col.d[a] - 1
    mut side = 0
    while side < 2 {
        mut q = if side == 0 { p.c.lo[c] } else { p.c.hi[c] }
        while q != 0 && p.b.sum == 0 {
            let r = q - 1
            q = p.r.next[r]
            if nu_sign(p.w, p.r.k[r]) <= 0 {
                mut i = 0
                while i < p.c.n {
                    if p.r.cell[r * PV_COLS() + i] != 0 && i != c { break }
                    i += 1
                }
                if i == p.c.n {
                    p.b.sum = lc_lin(p, ao_sum(p, a), p.r.cell[r * PV_COLS() + c], 1, 0, p.r.k[r])
                    p.b.from = pf_entry(p, r)
                }
            }
        }
        side += 1
    }
}

// The place that mu_sign found, with its step in the proof
fn mu_place(mut p: Prover, a: int, from: int) -> int {
    if from >= 0 { return from }
    if from <= 0 - 3 { return fa_place(p, (0 - 3 - from) / 2) + (0 - 3 - from) % 2 }
    let g = de_group(p, a)
    let n = de_node(p, a)
    // a limit from above is the first row when there is none from below
    if n != 0 { if p.t.b.d[n] == 0 { return g * PV_PLACE() } }
    return g * PV_PLACE() + (if from == 0 - 2 { 1 } else { 0 })
}

// Tries row s (from) times the atoms c, whose sign is that of sum sg
fn mu_offer(mut p: Prover, s: int, eq: int, from: int, a: int, c: int) {
    if s == 0 { return }
    // "it fits into the type" times something says nothing useful
    if !nu_small(p.s.k.d[s]) { return }
    mut v = mu_test(p, s, c)
    p.spent += 1
    if p.b.minus { v = nu_neg(p.w, v) }
    if p.b.off != 0 { v = nu_add(p.w, v, nu_mul(p.w, p.b.off, mo_sum(p, s))) }
    let sign = nu_sign(p.w, v)
    if sign == 0 || (sign > 0 && eq == 0) { return }
    if p.b.fresh >= p.b.score { return }
    let half = b2i(sign > 0)
    if tg_done(p, s, c * 2 + half, 0 - 1) { return }
    p.b.score = p.b.fresh
    p.b.a = s
    p.b.b = from
    p.b.c = c
    p.b.d = half
    p.b.k = a
}

// Rows with atom a, times c
fn mu_rows(mut p: Prover, a: int, c: int) {
    mu_offer(p, de_side(p, a, 0), 0, 0 - 1, a, c)
    mu_offer(p, de_side(p, a, 1), 0, 0 - 2, a, c)
    mut u = p.a.occ.d[a]
    while u != 0 {
        let i = p.it.use_item.d[u - 1]
        u = p.it.use_next.d[u - 1] & 4294967295
        if p.it.kind.d[i] != 2 && p.it.live.d[i] != 2 { if lc_has(p.s, p.it.v.d[i], a) { mu_offer(p, p.it.v.d[i], p.it.kind.d[i], 0 - 3 - i * 2, a, c) } }
    }
    mut r = 0
    while r < p.r.n {
        if p.r.ref[r] > 0 {
            // facts and the definition of a were offered above
            let g = p.r.ref[r] / PV_PLACE()
            let k = p.g.gk.d[g]
            if k != GK_FACT() && (k != GK_DEF() || p.g.gx.d[g] != a) {
                if lc_has(p.s, p.r.sum[r], a) { mu_offer(p, p.r.sum[r], p.r.eq[r], p.r.ref[r], a, c) }
            }
        }
        r += 1
    }
}

fn lc_has(s: PvSums, v: int, a: int) -> bool {
    mut i = s.at.d[v]
    let to = i + s.n.d[v]
    while i < to {
        if s.atom.d[i] == a { return true }
        i += 1
    }
    return false
}

// Adds one row that corrects a product. When there is none, p.b.odd = a factor whose sign is not known, or p.b.wrong = the product
fn mu_pick(mut p: Prover) -> bool {
    p.b.score = 100
    p.b.odd = 0
    p.b.wrong = 0
    mut i = 0
    let all = p.c.n
    while i < all {
        let m = p.c.atom[i]
        if p.a.k.d[m] == PK_MUL() { if p.c.val[i] != mo_wish(p, m) { mu_atom(p, m) } }
        i += 1
    }
    if p.b.score == 100 { return false }
    mu_add(p)
    return true
}

fn mu_atom(mut p: Prover, m: int) {
    p.f4.n = 0
    ao_factors(p, m)
    let n = p.f4.n
    p.b.sg.n = 0
    mut i = 0
    while i < n {
        ints_push(p.b.sg, p.f4.d[i])
        i += 1
    }
    i = 0
    while i < n {
        mu_sign(p, p.b.sg.d[i])
        ints_push(p.b.sg, p.b.sum)
        if p.b.sum == 0 { p.b.odd = p.b.sg.d[i] }
        i += 1
    }
    p.b.wrong = m
    mut set = 1
    while set < (1 << n) - 1 {
        mut part = 0
        mut c = 0
        mut ok = true
        p.b.minus = false
        p.b.off = 0
        i = 0
        while i < n {
            let f = p.b.sg.d[i]
            if ((set >> i) & 1) == 1 { part = if part > 0 { mu_find(p, part, f) } else { if part == 0 { f } else { part } } } else {
                let s = p.b.sg.d[n + i]
                if s == 0 { ok = false } else {
                    if nu_sign(p.w, p.s.coef.d[p.s.at.d[s]]) < 0 { p.b.minus = !p.b.minus }
                    p.b.off = if c == 0 { p.s.k.d[s] } else { 0 }
                    c = ao_times(p, c, f)
                }
            }
            if part == 0 && ((set >> i) & 1) == 1 { ok = false }
            i += 1
        }
        if ok && part > 0 && c > 0 { mu_rows(p, part, c) }
        set += 1
    }
}

fn pg_mask(p: Prover, place: int) -> int { return p.g.gm.d[place / PV_PLACE()] }

// The row that was chosen, multiplied with one factor after the other
fn mu_add(mut p: Prover) {
    let c = p.b.c
    let half = p.b.d
    mut s = p.b.a
    mut place = mu_place(p, p.b.k, p.b.b) + half
    tg_mark(p, s, c * 2 + half, 0 - 1)
    if half == 1 { s = lc_lin(p, s, 0 - 1, 1, 0, 0) }
    p.f4.n = 0
    if p.a.k.d[c] == PK_MUL() { ao_factors(p, c) } else { ints_push(p.f4, c) }
    p.b.sg.n = 0
    mut i = 0
    while i < p.f4.n {
        ints_push(p.b.sg, p.f4.d[i])
        i += 1
    }
    i = 0
    while i < p.b.sg.n {
        mu_sign(p, p.b.sg.d[i])
        let other = mu_place(p, p.b.sg.d[i], p.b.from)
        lc_prod(p, s, p.b.sum, false)
        s = lc_seal(p)
        if s == 0 {
            p.b.nonlin = true
            p.bad = false
            return
        }
        let g = pg_new(p, GK_PROD(), place, other, 0, bor(pg_mask(p, place), pg_mask(p, other)))
        p.g.gn.d[g] = 1
        place = g * PV_PLACE()
        i += 1
    }
    ro_base(p, s, 0, place, pg_mask(p, place))
}

// ---- "for all" ------------------------------------------------------------------------------------
// The body is evaluated once with a placeholder for the variable. Its reads f(x + c) tell which x are worth a look: those for
// which the question already has a read f(t)

fn tg_find(mut p: Prover, all: int) -> int {
    mut i = 0
    while i < p.tg.all.n {
        if p.tg.all.d[i] == all { return i }
        i += 1
    }
    let xb = tg_open(p, all)
    let x = ao_sum(p, xb)
    let k = ints_push(p.tg.all, all)
    ints_push(p.tg.xb, xb)
    ints_push(p.tg.at, p.tg.f.n)
    va_begin(p)
    let body = iv_body(p, all, x)
    ints_push(p.tg.body, if p.bad || p.w.bad { 0 } else { body })
    va_begin(p)
    if p.tg.body.d[k] != 0 { tg_form(p, body, xb) }
    ints_push(p.tg.n, p.tg.f.n - p.tg.at.d[k])
    return k
}

// The placeholder for the variable of a "for all"
fn tg_open(mut p: Prover, all: int) -> int {
    p.news += 1
    let xb = ao_make(p, PK_NEW(), 0 - p.t.a.d[p.a.x.d[all]], 0, 0, 0)
    p.a.mask.d[xb] = PK_OPEN()
    return xb
}

fn tg_form(mut p: Prover, f: int, xb: int) { tg_atom(p, if f < 0 { 0 - f } else { f }, xb) }

fn tg_sum(mut p: Prover, s: int, xb: int) {
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        tg_atom(p, p.s.atom.d[i], xb)
        i += 1
    }
}

fn tg_atom(mut p: Prover, a: int, xb: int) {
    if a == 0 || p.a.mask.d[a] < PK_OPEN() || p.tg.f.n > 4000 { return }
    let k = p.a.k.d[a]
    let x = p.a.x.d[a]
    let y = p.a.y.d[a]
    let z = p.a.z.d[a]
    if k == PK_APP() {
        if p.a.mask.d[x] < PK_OPEN() { tg_args(p, x, y, xb) }
        tg_atom(p, x, xb)
        tg_atom(p, y, xb)
        return
    }
    if k == PK_MUL() {
        tg_atom(p, x, xb)
        tg_atom(p, y, xb)
        tg_atom(p, z, xb)
        tg_atom(p, p.a.w.d[a], xb)
        return
    }
    if k == PK_DIV() || k == PK_MIN() || k == PK_GE() || k == PK_EQ() || (k == PK_LIST() && z == 0) { tg_sum(p, x, xb) }
    if k == PK_DIV() || k == PK_MIN() || k == PK_IF() || k == PK_SET() || k == PK_PART() { tg_sum(p, y, xb) }
    if k == PK_IF() || k == PK_BOTH() || k == PK_PICK() { tg_form(p, x, xb) }
    if k == PK_BOTH() { tg_form(p, y, xb) }
    if k == PK_IF() || k == PK_SET() { tg_sum(p, z, xb) }
    if k == PK_SET() || k == PK_PART() || (k == PK_LIST() && z == 1) { tg_atom(p, x, xb) }
    if k == PK_LIST() || k == PK_PICK() { tg_atom(p, y, xb) }
    if k == PK_PICK() { tg_atom(p, z, xb) }
    if k == PK_ALL() {
        tg_sum(p, z, xb)
        tg_sum(p, p.a.w.d[a], xb)
        // reads inside that use this variable and not the inner one
        let inner = ao_sum(p, tg_open(p, a))
        let body = iv_body(p, a, inner)
        if p.bad || p.w.bad { va_begin(p) } else { if body != 0 { tg_form(p, body, xb) } }
    }
}

// An argument that is x + c or c - x
fn tg_args(mut p: Prover, f: int, list: int, xb: int) {
    mut l = list
    mut at = 0
    while l != 0 {
        if p.a.z.d[l] == 0 {
            let s = p.a.x.d[l]
            mut i = p.s.at.d[s]
            let to = i + p.s.n.d[s]
            mut c = 0
            mut others = false
            while i < to {
                if p.s.atom.d[i] == xb { c = p.s.coef.d[i] } else { if p.a.mask.d[p.s.atom.d[i]] >= PK_OPEN() { others = true } }
                i += 1
            }
            if !others && (c == 1 || c == 0 - 1) {
                ints_push(p.tg.f, f * 16 + at)
                ints_push(p.tg.rest, lc_lin(p, s, 1, ao_sum(p, xb), 0 - c, 0))
                ints_push(p.tg.sign, c)
            }
        }
        l = p.a.y.d[l]
        at += 1
    }
}

fn tg_done(p: Prover, a: int, b: int, c: int) -> bool {
    mut i = 0
    while i < p.tg.done.n {
        if p.tg.done.d[i] == a && p.tg.done.d[i + 1] == b && p.tg.done.d[i + 2] == c { return true }
        i += 3
    }
    return false
}

fn tg_mark(mut p: Prover, a: int, b: int, c: int) {
    ints_push(p.tg.done, a)
    ints_push(p.tg.done, b)
    ints_push(p.tg.done, c)
}

// Do two functions lead to the same unknown function (versions of one run)?
fn fam_meet(p: Prover, f: int, g: int) -> bool {
    if f == g { return true }
    let k = p.a.k.d[f]
    if k == PK_SET() || k == PK_PART() { return fam_meet(p, p.a.x.d[f], g) }
    if k == PK_PICK() {
        if fam_meet(p, p.a.y.d[f], g) { return true }
        return fam_meet(p, p.a.z.d[f], g)
    }
    let l = p.a.k.d[g]
    if l == PK_SET() || l == PK_PART() { return fam_meet(p, f, p.a.x.d[g]) }
    if l == PK_PICK() {
        if fam_meet(p, f, p.a.y.d[g]) { return true }
        return fam_meet(p, f, p.a.z.d[g])
    }
    return false
}

// Is the body true for x (a number) in the model?
fn iv_true(mut p: Prover, k: int, x: int) -> int {
    let xb = p.tg.xb.d[k]
    p.a.now.d[xb] = x
    p.a.stamp.d[xb] = p.stamp
    p.spent += 1
    return mo_true(p, p.tg.body.d[k])
}

// A "for all" inside of another one, in the model: 1 = its range is empty, 0 = the body is false at a place that is read in the
// question, 2 = cannot be told
fn iv_look(mut p: Prover, all: int) -> int {
    let lo = mo_sum(p, p.a.z.d[all])
    let hi = mo_sum(p, p.a.w.d[all])
    if !nu_less(p.w, lo, hi) { return 1 }
    let k = tg_find(p, all)
    if p.tg.body.d[k] == 0 { return 2 }
    let columns = p.c.n
    mut t = p.tg.at.d[k]
    let to = t + p.tg.n.d[k]
    while t < to {
        let f = p.tg.f.d[t] / 16
        mut c = 0
        while c < columns {
            let a = p.c.atom[c]
            if p.a.k.d[a] == PK_APP() {
                if fam_meet(p, f, p.a.x.d[a]) {
                    let arg = iv_arg(p, p.a.y.d[a], p.tg.f.d[t] % 16)
                    if arg != 0 {
                        let way = nu_add(p.w, mo_sum(p, arg), nu_neg(p.w, mo_sum(p, p.tg.rest.d[t])))
                        let x = if p.tg.sign.d[t] < 0 { nu_neg(p.w, way) } else { way }
                        if !nu_less(p.w, x, lo) && nu_less(p.w, x, hi) { if iv_true(p, k, x) == 0 { return 0 } }
                    }
                }
            }
            c += 1
        }
        t += 1
    }
    return 2
}

// Offers instances of "for all" that the model breaks
fn iv_try(mut p: Prover, all: int, place: int) {
    let k = tg_find(p, all)
    if p.tg.body.d[k] == 0 {
        p.b.quant = true
        return
    }
    let lo = mo_sum(p, p.a.z.d[all])
    let hi = mo_sum(p, p.a.w.d[all])
    if !nu_less(p.w, lo, hi) { return }
    let columns = p.c.n
    mut t = p.tg.at.d[k]
    let to = t + p.tg.n.d[k]
    while t < to {
        let f = p.tg.f.d[t] / 16
        mut c = 0
        while c < columns {
            let a = p.c.atom[c]
            if p.a.k.d[a] == PK_APP() {
                if fam_meet(p, f, p.a.x.d[a]) {
                    let arg = iv_arg(p, p.a.y.d[a], p.tg.f.d[t] % 16)
                    if arg != 0 { iv_at(p, k, all, place, lc_lin(p, arg, p.tg.sign.d[t], p.tg.rest.d[t], 0 - p.tg.sign.d[t], 0), lo, hi, 30) }
                }
            }
            c += 1
        }
        t += 1
    }
    if p.b.score > 50 {
        iv_at(p, k, all, place, p.a.z.d[all], lo, hi, 50)
        iv_at(p, k, all, place, lc_lin(p, p.a.w.d[all], 1, 1, 0, 0 - 1), lo, hi, 50)
    }
}

fn iv_arg(p: Prover, list: int, at: int) -> int {
    mut l = list
    mut i = 0
    while l != 0 && i < at {
        l = p.a.y.d[l]
        i += 1
    }
    if l == 0 { return 0 }
    if p.a.z.d[l] == 1 { return 0 }
    return p.a.x.d[l]
}

// How often was this "for all" used on this path at a place that differs from x only by a number? xs[k - 1] <= xs[k] leads from
// each place to the next one without end, so after the first step all other cases come first
fn iv_chain(mut p: Prover, all: int, x: int) -> bool {
    mut i = p.tg.done.n - 3
    while i >= 0 {
        if p.tg.done.d[i] == all && p.tg.done.d[i + 2] == 0 {
            let y = p.tg.done.d[i + 1]
            if y != x && p.s.n.d[y] == p.s.n.d[x] && p.s.n.d[x] > 0 { if lc_is_const(p, lc_lin(p, x, 1, y, 0 - 1, 0)) { return true } }
        }
        i -= 3
    }
    return false
}

fn iv_at(mut p: Prover, k: int, all: int, place: int, x: int, lo: int, hi: int, score: int) {
    if x == 0 { return }
    let v = mo_sum(p, x)
    if nu_less(p.w, v, lo) || !nu_less(p.w, v, hi) { return }
    let t = iv_true(p, k, v)
    if t == 0 && score < p.b.score { ca_offer(p, score + (if iv_chain(p, all, x) { 18 } else { 0 }), CA_USE(), all, place, x, 0) }
    // with another "for all" inside only places that show something are worth it
    if t == 2 && p.a.k.d[max2(p.tg.body.d[k], 0)] != PK_ALL() { if !tg_done(p, all, x, 0) { ca_offer(p, score + 15, CA_USE(), all, place, x, 0) } }
}

// ---- cases --------------------------------------------------------------------------------------------
fn ca_offer(mut p: Prover, score: int, k: int, a: int, b: int, c: int, d: int) {
    if score >= p.b.score { return }
    p.b.score = score
    p.b.k = k
    p.b.a = a
    p.b.b = b
    p.b.c = c
    p.b.d = d
}

// A formula with cases that holds here; place < 0: item -place - 1, not in use yet
fn ca_form(mut p: Prover, f: int, place: int) {
    let a = if f < 0 { 0 - f } else { f }
    let k = p.a.k.d[a]
    if k == PK_ALL() {
        if f > 0 { iv_try(p, a, place) } else { if place < 0 { ca_offer(p, 42, CA_ITEM(), 0 - place - 1, 0, 0, 0) } }
        return
    }
    let t = mo_true(p, f)
    p.spent += 1
    // A formula that was split on this path has one of its parts among the formulas: the model may break it as long as that part is not used
    if t == 1 || tg_done(p, f, 1, 2) { return }
    if t == 0 { ca_offer(p, if place < 0 { 8 } else { 5 }, CA_CASE(), f, place, 0, 0) }
    if t == 2 { ca_offer(p, if ca_hidden(p, f, a) { 29 } else { if place < 0 { 44 } else { 40 } }, CA_CASE(), f, place, 0, 0) }
}

// One side of the disjunction f is false in the model and the other one is a "for all": it is wanted before others are used at many places
fn ca_hidden(mut p: Prover, f: int, a: int) -> bool {
    if f > 0 || p.a.k.d[a] != PK_BOTH() { return false }
    let x = p.a.x.d[a]
    let y = p.a.y.d[a]
    if x < 0 { if p.a.k.d[0 - x] == PK_ALL() { return mo_true(p, 0 - y) == 0 } }
    if y < 0 { if p.a.k.d[0 - y] == PK_ALL() { return mo_true(p, 0 - x) == 0 } }
    return false
}

// Atoms whose value in the model is not what their definition says
fn ca_atom(mut p: Prover, a: int, v: int) {
    let k = p.a.k.d[a]
    if k == PK_MIN() || k == PK_IF() || k == PK_DIV() {
        if v == mo_wish(p, a) { return }
        if k == PK_DIV() {
            let y = p.a.y.d[a]
            if lc_is_const(p, y) || nu_sign(p.w, mo_sum(p, y)) <= 0 { return }
        }
        if !tg_done(p, a, 0, 4) { ca_offer(p, 10, CA_KIND(), a, 0, 0, 0) }
        return
    }
    if k != PK_APP() { return }
    let f = p.a.x.d[a]
    let g = p.a.k.d[f]
    if g == PK_SET() || g == PK_PICK() {
        if v != mo_wish(p, a) { if !tg_done(p, a, 0, 4) { ca_offer(p, 10, CA_KIND(), a, 0, 0, 0) } }
        return
    }
    if p.a.x.d[f] != 0 { return }
    mut side = 0
    while side < 2 {
        let m = mo_sum(p, iv_arg(p, p.a.y.d[a], side))
        if nu_sign(p.w, m) >= 0 && (nu_sign(p.w, v) < 0 || nu_less(p.w, m, v)) { if !tg_done(p, a, side, 4) { ca_offer(p, 11, CA_KIND(), a, side, 0, 0) } }
        side += 1
    }
}

// Two reads of one function at the same place with different values
fn ca_twins(mut p: Prover) {
    mut c = 1
    while c < p.c.n {
        let a = p.c.atom[c]
        if p.a.k.d[a] == PK_APP() {
            mut e = 0
            while e < c {
                let b = p.c.atom[e]
                if p.a.k.d[b] == PK_APP() && p.a.x.d[b] == p.a.x.d[a] && p.c.val[c] != p.c.val[e] {
                    if mo_same(p, p.a.y.d[a], p.a.y.d[b]) { ca_offer(p, 20, CA_SAME(), max2(a, b), min2(a, b), 0, 0) }
                }
                e += 1
            }
        }
        c += 1
    }
}

// Chooses what to split; false = the model breaks nothing that is known near the question
fn ca_choose(mut p: Prover) -> bool {
    let odd = p.b.odd
    let wrong = p.b.wrong
    p.b.score = 1000
    // the newest first: a part of a formula that was split is smaller than the formula, so this comes to an end
    mut i = p.kn.f.n - 1
    while i >= 0 {
        ca_form(p, p.kn.f.d[i], p.kn.ref.d[i])
        i -= 1
    }
    i = 0
    while i < p.it.pend.n {
        ca_form(p, p.it.v.d[p.it.pend.d[i]], 0 - 1 - p.it.pend.d[i])
        i += 1
    }
    i = 0
    let columns = p.c.n
    while i < columns {
        ca_atom(p, p.c.atom[i], p.c.val[i])
        i += 1
    }
    ca_twins(p)
    if odd != 0 { ca_offer(p, 35, CA_SIGN(), ao_sum(p, odd), 0, 0, 0) }
    if wrong != 0 && p.b.score == 1000 { ca_value(p, wrong) }
    return p.b.score < 1000
}

// A product is wrong and no row corrects it: one of its factors gets its present value or not
fn ca_value(mut p: Prover, m: int) {
    p.b.nonlin = true
    p.f4.n = 0
    ao_factors(p, m)
    let n = p.f4.n
    mut i = 0
    while i < n && p.b.score == 1000 {
        let f = p.f4.d[n - 1 - i]
        let v = mo_atom(p, f)
        if !tg_done(p, f, v, 5) { ca_offer(p, 60, CA_SIGN(), lc_lin(p, ao_sum(p, f), 1, 1, 0, nu_neg(p.w, v)), f, v, 5) } else {
            if !tg_done(p, f, v, 6) { ca_offer(p, 60, CA_SIGN(), lc_lin(p, ao_sum(p, f), 0 - 1, 1, 0, v), f, v, 6) }
        }
        i += 1
    }
}

fn ca_count(p: Prover, k: int, a: int, b: int) -> int {
    if k == CA_USE() { return 3 }
    if k != CA_SAME() { return 2 }
    mut n = 1
    mut x = p.a.y.d[a]
    mut y = p.a.y.d[b]
    while x != 0 && y != 0 {
        if p.a.x.d[x] != p.a.x.d[y] { n += 2 }
        x = p.a.y.d[x]
        y = p.a.y.d[y]
    }
    return n
}

fn ca_mask(p: Prover, k: int, a: int, b: int, c: int) -> int {
    if k == CA_CASE() { return pg_mask(p, b) }
    if k == CA_SIGN() { return lc_mask(p, a) }
    if k == CA_KIND() { return p.a.mask.d[a] }
    if k == CA_SAME() { return bor(p.a.mask.d[a], p.a.mask.d[b]) }
    return bor(bor(pg_mask(p, b), p.a.mask.d[a]), lc_mask(p, c))
}

fn am_equal(mut p: Prover, v: int, w: int, g: int) { am_form(p, va_form(p, PK_EQ(), lc_lin(p, v, 1, w, 0 - 1, 0)), g) }

// Assumes case i; the same formulas in the same order as in the checker
fn ca_assume(mut p: Prover, k: int, a: int, b: int, c: int, i: int, g: int) {
    if k == CA_CASE() {
        let x = p.a.x.d[0 - a]
        if p.a.k.d[0 - a] == PK_BOTH() { am_form(p, 0 - (if i == 0 { x } else { p.a.y.d[0 - a] }), g) } else { am_ge(p, x, if i == 0 { 1 } else { 0 - 1 }, 1, 0, 0 - 1, g) }
        return
    }
    if k == CA_SIGN() {
        if i == 0 { am_ge(p, a, 1, 1, 0, 0, g) } else { am_ge(p, a, 0 - 1, 1, 0, 0 - 1, g) }
        return
    }
    if k == CA_KIND() {
        ca_kind(p, a, b, i, g)
        return
    }
    if k == CA_SAME() {
        ca_same(p, a, b, i, g)
        return
    }
    // CA_USE
    if i == 0 { am_ge(p, p.a.z.d[a], 1, c, 0 - 1, 0 - 1, g) }
    if i == 1 { am_ge(p, c, 1, p.a.w.d[a], 0 - 1, 0, g) }
    if i == 2 { am_form(p, iv_body(p, a, c), g) }
}

fn ca_same(mut p: Prover, a: int, b: int, i: int, g: int) {
    mut x = p.a.y.d[a]
    mut y = p.a.y.d[b]
    mut n = 0
    while x != 0 && y != 0 {
        let v = p.a.x.d[x]
        let w = p.a.x.d[y]
        if v != w {
            if i == n { am_ge(p, v, 1, w, 0 - 1, 0 - 1, g) }
            if i == n + 1 { am_ge(p, w, 1, v, 0 - 1, 0 - 1, g) }
            n += 2
        }
        x = p.a.y.d[x]
        y = p.a.y.d[y]
    }
    if i == n { am_equal(p, ao_sum(p, a), ao_sum(p, b), g) }
}

fn ca_kind(mut p: Prover, a: int, side: int, i: int, g: int) {
    let k = p.a.k.d[a]
    let v = ao_sum(p, a)
    let x = p.a.x.d[a]
    let y = p.a.y.d[a]
    if k == PK_MIN() {
        am_ge(p, v, 1, if i == 0 { x } else { y }, 0 - 1, 0, g)
        return
    }
    if k == PK_IF() {
        am_form(p, if i == 0 { x } else { 0 - x }, g)
        am_equal(p, v, if i == 0 { y } else { p.a.z.d[a] }, g)
        return
    }
    if k == PK_DIV() {
        if i == 0 { am_ge(p, y, 0 - 1, 1, 0, 0, g) } else {
            am_ge(p, y, 1, 1, 0, 0 - 1, g)
            de_div(p, x, y, v, g)
        }
        return
    }
    let f = p.a.k.d[x]
    if f == PK_SET() {
        let here = va_form(p, PK_EQ(), lc_lin(p, p.a.x.d[y], 1, p.a.y.d[x], 0 - 1, 0))
        am_form(p, if i == 0 { here } else { 0 - here }, g)
        am_equal(p, v, if i == 0 { p.a.z.d[x] } else { va_call(p, p.a.x.d[x], y, 0, 0) }, g)
        return
    }
    if f == PK_PICK() {
        am_form(p, if i == 0 { p.a.x.d[x] } else { 0 - p.a.x.d[x] }, g)
        am_equal(p, v, va_call(p, if i == 0 { p.a.y.d[x] } else { p.a.z.d[x] }, y, 0, 0), g)
        return
    }
    let m = iv_arg(p, y, side)
    if i == 0 { am_ge(p, m, 0 - 1, 1, 0, 0 - 1, g) } else {
        am_ge(p, m, 1, 1, 0, 0, g)
        am_ge(p, v, 1, 1, 0, 0, g)
        am_ge(p, m, 1, v, 0 - 1, 0, g)
    }
}

// ---- search ----------------------------------------------------------------------------------------------
fn hs_undo(mut p: Prover, rows: int, links: int, columns: int, known: int, trail: int, done: int) {
    ro_back(p, rows, links)
    co_back(p, columns)
    p.kn.f.n = known
    p.kn.ref.n = known
    while p.it.trail.n > trail {
        let x = ints_pop(p.it.trail)
        if x > 0 { p.it.live.d[x - 1] = 0 } else { p.a.def.d[0 - x] = 0 }
    }
    p.tg.done.n = done
}

// Is there a division by an unknown number that the model makes positive, without its definition? The two cases of its sign come before products
// are made exact: `r * b % m < m` needs nothing about r * b
fn dv_open(mut p: Prover) -> bool {
    mut c = 0
    while c < p.c.n {
        let a = p.c.atom[c]
        if p.a.k.d[a] == PK_DIV() {
            let y = p.a.y.d[a]
            if !lc_is_const(p, y) { if nu_sign(p.w, mo_sum(p, y)) > 0 && p.c.val[c] != mo_wish(p, a) { if !tg_done(p, a, 0, 4) { return true } } }
        }
        c += 1
    }
    return false
}

// Adds rows until the model breaks none: 0 = done, 1 = contradiction, 2 = no integer in a gap, 3 = out of steps
fn hs_calm(mut p: Prover) -> int {
    while true {
        let fine = ro_settle(p)
        if p.spent > p.limit { return 3 }
        if !fine { return 1 }
        let whole = mo_solve(p)
        if p.w.bad {
            // values that are too wide say nothing
            p.w.bad = false
            p.wide = true
            p.spent = p.limit + 1
            return 3
        }
        if !whole {
            // Facts that these values break may close the gap. Without them the cases could go on for ever: 2 * a <= b < 2 * a + 1, ..
            if !fa_pick(p) { if !de_pick(p) { return 2 } }
        }
        if whole && !fa_pick(p) {
            if !de_pick(p) {
                if dv_open(p) {
                    p.b.odd = 0
                    p.b.wrong = 0
                    return 0
                }
                if !mu_pick(p) { return 0 }
            }
        }
        if p.r.clash != 0 { return 1 }
    }
    return 0
}

// Derives a contradiction from what is known: the number of its proof, 0 = none was found
fn hs_search(mut p: Prover, deep: int) -> int {
    while true {
        let how = hs_calm(p)
        if how == 1 { return pf_leaf(p) }
        if how == 3 { return 0 }
        if deep > 55 {
            p.b.deepest = true
            return 0
        }
        if how == 2 {
            p.b.score = 1000
            let a = p.c.atom[p.c.gap - 1]
            ca_offer(p, 0, CA_SIGN(), lc_lin(p, if p.a.k.d[a] == PK_NAME() { p.a.x.d[a] } else { ao_sum(p, a) }, 1, 1, 0, nu_neg(p.w, nu_add(p.w, p.c.gapat, 1))), 0, 0, 0)
            return hs_split(p, deep)
        }
        if ca_choose(p) {
            if p.b.k != CA_ITEM() { return hs_split(p, deep) }
            fa_use(p, p.b.a)
        } else {
            if !fa_pick_any(p) {
                if !hs_far(p) { if !mv_try(p) { return 0 } }
                if p.b.k != CA_ITEM() { return hs_split(p, deep) }
                fa_use(p, p.b.a)
            }
        }
    }
    return 0
}

// Formulas with cases that share nothing with the question
fn hs_far(mut p: Prover) -> bool {
    p.b.score = 1000
    if p.b.quick { return false }
    mut i = 0
    while i < p.it.kind.n {
        if p.it.kind.d[i] == 2 && p.it.live.d[i] == 0 && p.it.mark.d[i] != p.it.stamp {
            let f = p.it.v.d[i]
            if p.a.k.d[if f < 0 { 0 - f } else { f }] != PK_ALL() { if mo_true(p, f) == 0 { ca_offer(p, 9, CA_CASE(), f, 0 - 1 - i, 0, 0) } } else {
                if f > 0 { iv_try(p, f, 0 - 1 - i) } else { ca_offer(p, 60, CA_ITEM(), i, 0, 0, 0) }
            }
            p.spent += 1
        }
        i += 1
    }
    return p.b.score < 1000
}

fn hs_split(mut p: Prover, deep: int) -> int {
    let k = p.b.k
    let a = p.b.a
    mut b = p.b.b
    let c = p.b.c
    let d = p.b.d
    if k == CA_SIGN() && d > 4 { tg_mark(p, b, c, d) }
    if k == CA_CASE() { tg_mark(p, a, 1, 2) }
    if k == CA_KIND() { tg_mark(p, a, b, 4) }
    if k == CA_USE() { tg_mark(p, a, c, 0) }
    if k != CA_KIND() && k != CA_SAME() && k != CA_SIGN() && b < 0 {
        let item = 0 - 1 - b
        if p.it.live.d[item] == 0 { fa_use(p, item) }
        b = fa_place(p, item)
        if !ro_settle(p) { return pf_leaf(p) }
    }
    let n = ca_count(p, k, a, b)
    let stack = p.g.st.n
    let bit = deep + 1
    mut mask = ca_mask(p, k, a, b, c)
    mut i = 0
    while i < n {
        let rows = p.r.n
        let links = p.r.log.n
        let columns = p.c.n
        let known = p.kn.f.n
        let trail = p.it.trail.n
        let done = p.tg.done.n
        let g = pg_new(p, GK_ALT(), 0, 0, 0, 1 << bit)
        va_begin(p)
        ca_assume(p, k, a, b, c, i, g)
        let q = hs_search(p, bit)
        hs_undo(p, rows, links, columns, known, trail, done)
        if q == 0 {
            p.g.st.n = stack
            return 0
        }
        if ((p.g.qm.d[q] >> bit) & 1) == 0 {
            // this case was closed without its assumption
            p.g.st.n = stack
            return q
        }
        mask = bor(mask, p.g.qm.d[q] - (1 << bit))
        ints_push(p.g.st, g)
        ints_push(p.g.st, q)
        i += 1
    }
    let at = p.g.kid.n
    i = 0
    while i < n {
        ints_push(p.g.kidg, p.g.st.d[stack + 2 * i])
        ints_push(p.g.kid, p.g.st.d[stack + 2 * i + 1])
        i += 1
    }
    p.g.st.n = stack
    return pf_new(p, k, a, b, c, d, at * 256 + n, mask)
}

// ---- proofs -------------------------------------------------------------------------------------------------
fn pf_new(mut p: Prover, k: int, a: int, b: int, c: int, d: int, kids: int, mask: int) -> int {
    ints_push(p.g.qa, a)
    ints_push(p.g.qb, b)
    ints_push(p.g.qc, c)
    ints_push(p.g.qd, d)
    ints_push(p.g.qm, mask)
    ints_push(p.g.qw, kids)
    return ints_push(p.g.qk, k)
}

// The contradiction as a sum of rows that were not derived. qa = first weight, qb = number of weights
fn pf_leaf(mut p: Prover) -> int {
    let r = p.r.clash - 1
    let mask = p.r.mask[r]
    let g = p.r.odd
    p.r.clash = 0
    p.r.odd = 0
    p.w.bad = false
    if g != 0 {
        // d * x + k = 0 where d does not divide k: both halves divided by d contradict each other
        let one = pf_cut(p, r, 1, g, mask)
        let two = pf_cut(p, r, 0 - 1, g, mask)
        let from = p.g.lw.n
        ints_push(p.g.lw, 1)
        ints_push(p.g.lr, one * PV_PLACE())
        ints_push(p.g.lw, 1)
        ints_push(p.g.lr, two * PV_PLACE())
        if !pf_rest(p) { return 0 }
        return pf_new(p, 0, from, 2, 0, 0, 0, mask)
    }
    let at = p.g.lw.n
    // an equation k == 0 with k > 0 is false because of its other half
    p.r.mul[r] = if p.r.eq[r] == 1 && nu_sign(p.w, p.r.k[r]) > 0 { 0 - 1 } else { 1 }
    pf_spread(p, r)
    let n = p.g.lw.n - at
    if !pf_rest(p) { return 0 }
    return pf_new(p, 0, at, n, 0, 0, 0, mask)
}

fn pf_cut(mut p: Prover, r: int, sign: int, d: int, mask: int) -> int {
    let g = pg_new(p, GK_CUT(), p.g.lw.n, 0, 0, mask)
    p.g.gn.d[g] = 1
    p.r.mul[r] = sign
    let scale = pf_spread(p, r)
    p.g.gy.d[g] = p.g.lw.n - p.g.gx.d[g]
    pf_divide(p, g, nu_mul(p.w, d, scale))
    return g
}

// The checker divides by numbers below 2^31 only: a division by a greater one becomes several, for each a step of its own
fn pf_divide(mut p: Prover, g: int, d: int) {
    mut left = d
    while !p.w.bad && (!nu_small(left) || left > NU_LOW31()) {
        mut f = 1
        mut q = 2
        while q < 1000 && f * q <= NU_LOW31() && left != 1 {
            if nu_mod(p.w, left, q) == 0 {
                f = f * q
                left = nu_div(p.w, left, q)
            } else { q += 1 }
        }
        if f == 1 { p.w.bad = true }
        let one = pg_new(p, GK_CUT(), p.g.gx.d[g], p.g.gy.d[g], f, p.g.gm.d[g])
        p.g.gn.d[one] = 1
        p.g.gx.d[g] = p.g.lw.n
        p.g.gy.d[g] = 1
        ints_push(p.g.lw, 1)
        ints_push(p.g.lr, one * PV_PLACE())
    }
    p.g.gz.d[g] = left
}

// Rows that were rounded and are needed: each becomes a step of its own
fn pf_rest(mut p: Prover) -> bool {
    while p.g.todo.n > 0 {
        let r = ints_pop(p.g.todo)
        let g = p.r.ent[r]
        p.g.gx.d[g] = p.g.lw.n
        p.r.mul[p.r.ha[r]] = p.r.ka[r]
        if p.r.hb[r] >= 0 { p.r.mul[p.r.hb[r]] = nu_add(p.w, p.r.mul[p.r.hb[r]], p.r.kb[r]) }
        let scale = pf_spread(p, max2(p.r.ha[r], p.r.hb[r]))
        p.g.gy.d[g] = p.g.lw.n - p.g.gx.d[g]
        pf_divide(p, g, nu_mul(p.w, p.r.d[r], scale))
    }
    if p.w.bad {
        p.w.bad = false
        p.wide = true
        return false
    }
    return true
}

// Replaces rows by their origins, from the newest (top) to the oldest. p.r.mul holds the weights. Returns the number by which all
// weights had to be multiplied to stay integers
fn pf_spread(mut p: Prover, top: int) -> int {
    let from = p.g.lw.n
    mut scale = 1
    mut i = top
    while i >= 0 {
        let m = p.r.mul[i]
        if m != 0 {
            p.r.mul[i] = 0
            if p.r.ref[i] < 0 {
                i -= 1
                continue
            }
            if p.r.ref[i] != 0 {
                let minus = nu_sign(p.w, m) < 0
                ints_push(p.g.lw, nu_abs(p.w, m))
                ints_push(p.g.lr, p.r.ref[i] + b2i(minus))
            } else {
                if p.r.lossy[i] == 1 {
                    if p.r.ent[i] == 0 {
                        p.r.ent[i] = pg_new(p, GK_CUT(), 0, 0, 0, p.r.mask[i])
                        p.g.gn.d[p.r.ent[i]] = 1
                        ints_push(p.g.todo, i)
                    }
                    ints_push(p.g.lw, m)
                    ints_push(p.g.lr, p.r.ent[i] * PV_PLACE())
                } else {
                    let d = p.r.d[i]
                    let g = nu_gcd(p.w, m, d)
                    if g != d {
                        let f = nu_div(p.w, d, g)
                        scale = nu_mul(p.w, scale, f)
                        mut j = from
                        while j < p.g.lw.n {
                            p.g.lw.d[j] = nu_mul(p.w, p.g.lw.d[j], f)
                            j += 1
                        }
                        j = 0
                        while j < i {
                            if p.r.mul[j] != 0 { p.r.mul[j] = nu_mul(p.w, p.r.mul[j], f) }
                            j += 1
                        }
                    }
                    let u = nu_div(p.w, m, g)
                    let x = p.r.ha[i]
                    let y = p.r.hb[i]
                    p.r.mul[x] = nu_add(p.w, p.r.mul[x], nu_mul(p.w, u, p.r.ka[i]))
                    if y >= 0 { p.r.mul[y] = nu_add(p.w, p.r.mul[y], nu_mul(p.w, u, p.r.kb[i])) }
                }
            }
        }
        i -= 1
    }
    return scale
}

// A derived row becomes a step of the proof; returns its place
fn pf_entry(mut p: Prover, r: int) -> int {
    if p.r.ref[r] != 0 { return p.r.ref[r] }
    if p.r.ent[r] == 0 {
        p.r.ent[r] = pg_new(p, GK_CUT(), 0, 0, 0, p.r.mask[r])
        p.g.gn.d[p.r.ent[r]] = 1
        ints_push(p.g.todo, r)
        p.w.bad = false
        pf_rest(p)
    }
    return p.r.ent[r] * PV_PLACE()
}
