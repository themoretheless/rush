// Random tests of the solver and the checker. Every statement is about unknowns with few possible values, so its truth is known
// by trying all of them.
//     fuzz truth SEED COUNT     proved must be true, refuted must be false; a second question must give the same answer
//     fuzz wide SEED COUNT      the same with every comparison multiplied by a number of up to 2^118
//     fuzz cert SEED COUNT      damaged certificates and certificates of other statements must never prove something false
//     fuzz big SEED COUNT       the same with wide numbers
//     fuzz ops SEED COUNT       the constructors of terms must mean what they say
//     fuzz arith SEED COUNT     both arithmetics near their limits, compared by remainders of prime numbers
//     fuzz loops SEED COUNT     invariants of random loops must hold in all states that a run can reach (attack.r)

struct Rng { s: int }
fn rnd(mut g: Rng, n: int) -> int {
    g.s = (g.s * 6364136223846793005 + 1442695040888963407)
    let x = ((g.s >> 33) & 1073741823)
    return x % n
}

struct World {
    v: Ints, lo: Ints, hi: Ints,          // unknown numbers and their limits
    f: Ints,                              // unknown runs: values 0..2 at the places 0..3
    now: i64_buf, tab: i64_buf,           // value of each node of an unknown; values of runs, 4 places for each
    en: Ints, ev: Ints,
    facts: Ints, goal: int, bad: bool, runs: bool, hard: int,
    tree: FactTree, heads: LoopHeads, names: Ints, used: Ints, text: Bytes,     // for the attacks: facts as a tree; a copy of a certificate
    wide: bool, small: Ints                                                     // comparisons with wide numbers: the same without them
}

fn world_new() -> World {
    return World { v: ints_new(8), lo: ints_new(8), hi: ints_new(8), f: ints_new(8), now: i64_buf(20000), tab: i64_buf(64), en: ints_new(8), ev: ints_new(8),
                   facts: ints_new(16), goal: 0, bad: false, runs: false, hard: 0,
                   tree: FactTree { f: ints_new(16), up: ints_new(16), guard: ints_new(16) }, heads: heads_new(), names: ints_new(16), used: ints_new(16), text: bytes_new(64),
                   wide: false, small: ints_new(256) }
}

// ---- meaning of nodes, independent of the solver --------------------------------------------------
fn floor_div(a: int, b: int) -> int {
    let q = a / b
    if q * b > a { return q - 1 }
    return q
}

fn bf_run(mut w: World, t: Terms, n: int, i: int) -> int {
    let k = t.k.d[n]
    if k == X_SET() { if bf_num(w, t, t.b.d[n]) == i { return bf_num(w, t, t.c.d[n]) } ; return bf_run(w, t, t.a.d[n], i) }
    if k == X_PICK() { return bf_run(w, t, if bf_true(w, t, t.a.d[n]) { t.b.d[n] } else { t.c.d[n] }, i) }
    if k == X_PART() { return bf_run(w, t, t.a.d[n], i + bf_num(w, t, t.b.d[n])) }
    if i < 0 || i > 3 || k != X_FUN() {
        w.bad = true
        return 0
    }
    return w.tab[w.now[n] * 4 + i]
}

fn bf_num(mut w: World, t: Terms, n: int) -> int {
    let k = t.k.d[n]
    let a = t.a.d[n]
    let b = t.b.d[n]
    if k == X_INT() {
        if a != 0 && a != 0 - 1 { w.bad = true }
        return (a << 62) + b
    }
    if k == X_VAR() { return w.now[n] }
    if k == X_IDX() {
        mut i = w.en.n - 1
        while i >= 0 {
            if w.en.d[i] == n { return w.ev.d[i] }
            i -= 1
        }
        w.bad = true
        return 0
    }
    if k == X_APP() { return bf_run(w, t, a, bf_num(w, t, t.a.d[b])) }
    if k == X_IF() { return if bf_true(w, t, a) { bf_num(w, t, b) } else { bf_num(w, t, t.c.d[n]) } }
    let x = bf_num(w, t, a)
    let y = bf_num(w, t, b)
    if k == X_ADD() { return x + y }
    if k == X_SUB() { return x - y }
    if k == X_MUL() { return x * y }
    if k == X_MIN() { return min2(x, y) }
    if k == X_MAX() { return max2(x, y) }
    if k == X_AND() { return x & y }
    if (k == X_DIV() || k == X_MOD()) && y > 0 { return if k == X_DIV() { floor_div(x, y) } else { x - y * floor_div(x, y) } }
    w.bad = true
    return 0
}

fn bf_true(mut w: World, t: Terms, n: int) -> bool {
    if n < w.small.n { if w.small.d[n] != 0 { return bf_true(w, t, w.small.d[n]) } }
    let k = t.k.d[n]
    let a = t.a.d[n]
    let b = t.b.d[n]
    if k == X_NOT() { return !bf_true(w, t, a) }
    if k == X_BOTH() { if !bf_true(w, t, a) { return false } ; return bf_true(w, t, b) }
    if k == X_EITHER() { if bf_true(w, t, a) { return true } ; return bf_true(w, t, b) }
    if k == X_ALL() || k == X_ANY() {
        mut x = bf_num(w, t, b)
        let end = bf_num(w, t, t.c.d[n])
        mut r = k == X_ALL()
        while x < end {
            ints_push(w.en, a)
            ints_push(w.ev, x)
            let one = bf_true(w, t, t.d.d[n])
            w.en.n -= 1
            w.ev.n -= 1
            if one != (k == X_ALL()) {
                r = one
                break
            }
            x += 1
        }
        return r
    }
    let l = bf_num(w, t, a)
    let m = bf_num(w, t, b)
    if k == X_LE() { return l <= m }
    if k == X_LT() { return l < m }
    return l == m
}

// Does the goal hold for all values that satisfy the facts? skip: index of a fact that is left out, -1 = none
fn bf_valid(mut w: World, t: Terms, goal: int, skip: int) -> bool {
    mut i = 0
    while i < w.v.n {
        w.now[w.v.d[i]] = w.lo.d[i]
        i += 1
    }
    i = 0
    while i < w.f.n {
        w.now[w.f.d[i]] = i
        i += 1
    }
    mut places = w.f.n * 4
    i = 0
    while i < places {
        w.tab[i] = 0
        i += 1
    }
    while true {
        mut ok = true
        i = 0
        while i < w.facts.n && ok {
            if i != skip { ok = bf_true(w, t, w.facts.d[i]) }
            i += 1
        }
        if ok { if !bf_true(w, t, goal) { return false } }
        // the next combination
        i = 0
        while i < w.v.n {
            let n = w.v.d[i]
            if w.now[n] < w.hi.d[i] {
                w.now[n] += 1
                break
            }
            w.now[n] = w.lo.d[i]
            i += 1
        }
        if i == w.v.n {
            i = 0
            while i < places {
                if w.tab[i] < 2 {
                    w.tab[i] += 1
                    break
                }
                w.tab[i] = 0
                i += 1
            }
            if i == places { return true }
        }
    }
    return true
}

// ---- random statements ---------------------------------------------------------------------------------
fn make_index(mut w: World, mut p: Prover, mut g: Rng, x: int) -> int {
    let k = rnd(g, 6)
    if k < 2 && x != 0 { return x }
    if k < 5 { return w.v.d[rnd(g, 2)] }                // the first two unknowns lie in 0..3
    return t_int(p, rnd(g, 4))
}

fn make_run(mut w: World, mut p: Prover, mut g: Rng, x: int) -> int {
    mut r = w.f.d[rnd(g, w.f.n)]
    if rnd(g, 4) == 0 {
        let i = make_index(w, p, g, x)
        r = t_store(p, r, i, t_int(p, rnd(g, 3)))
    }
    if rnd(g, 12) == 0 {
        let c = f_le(p, make_index(w, p, g, x), make_index(w, p, g, x))
        r = t_pick(p, c, r, w.f.d[rnd(g, w.f.n)])
    }
    return r
}

fn make_num(mut w: World, mut p: Prover, mut g: Rng, deep: int, x: int) -> int {
    let k = rnd(g, if deep <= 0 { 8 } else { 24 })
    if k < 5 { if x != 0 && rnd(g, 3) == 0 { return x } ; return w.v.d[rnd(g, w.v.n)] }
    if k < 7 && w.runs {
        let r = make_run(w, p, g, x)
        return t_at(p, r, make_index(w, p, g, x))
    }
    if k < 8 { return t_int(p, rnd(g, 9) - 3) }
    let a = make_num(w, p, g, deep - 1, x)
    if k < 11 { return t_mul(p, a, t_int(p, rnd(g, 7) - 3)) }
    if k == 17 && w.hard > 0 { return t_div(p, a, t_int(p, rnd(g, 3) + 2)) }
    if k == 18 && w.hard > 0 { return t_mod(p, a, t_int(p, rnd(g, 3) + 2)) }
    if k == 19 && w.hard > 0 { return t_band(p, a, t_int(p, rnd(g, 16))) }
    let b = make_num(w, p, g, deep - 1, x)
    if k < 14 { return t_add(p, a, b) }
    if k < 16 { return t_sub(p, a, b) }
    if k == 20 && w.hard > 0 { return t_min(p, a, b) }
    if k == 21 && w.hard > 0 { return t_max(p, a, b) }
    if k == 22 && w.hard > 0 { return t_mul(p, a, b) }
    if k == 23 && w.hard > 0 { return t_if(p, f_le(p, a, b), b, w.v.d[rnd(g, w.v.n)]) }
    return t_add(p, a, t_int(p, rnd(g, 5) - 2))
}

// A comparison multiplied by m, with a rest below m on one side: it means the same
fn make_wide(mut w: World, mut p: Prover, mut g: Rng, k: int, a: int, b: int) -> int {
    let m = t_mul(p, t_pow2(p, rnd(g, 110)), t_int(p, rnd(g, 255) + 1))
    let r = if rnd(g, 3) == 0 { t_int(p, 0) } else { t_sub(p, m, t_int(p, 1)) }
    let x = t_mul(p, m, a)
    let y = t_mul(p, m, b)
    let plain = if k < 5 { f_le(p, a, b) } else { if k < 9 { f_lt(p, a, b) } else { f_eq(p, a, b) } }
    if plain == p.yes || plain == p.no { return plain }
    let f = if k < 5 { f_le(p, x, t_add(p, y, r)) } else { if k < 9 { f_lt(p, t_add(p, x, r), y) } else { f_eq(p, x, y) } }
    if f != plain {
        while w.small.n <= f { ints_push(w.small, 0) }
        w.small.d[f] = plain
    }
    return if k < 11 { f } else { f_not(p, f) }
}

fn make_form(mut w: World, mut p: Prover, mut g: Rng, deep: int, x: int) -> int {
    let k = rnd(g, if deep <= 0 { 10 } else { 20 })
    if k < 13 {
        let a = make_num(w, p, g, 2, x)
        let b = make_num(w, p, g, 1, x)
        if w.wide && rnd(g, 3) > 0 { return make_wide(w, p, g, k, a, b) }
        if k < 5 { return f_le(p, a, b) }
        if k < 9 { return f_lt(p, a, b) }
        if k < 11 { return f_eq(p, a, b) }
        return f_ne(p, a, b)
    }
    if k == 13 { return f_not(p, make_form(w, p, g, deep - 1, x)) }
    if k > 16 && w.runs && x == 0 {
        // the range lies inside of 0..4
        let i = t_idx(p, 5)
        let from = if rnd(g, 2) == 0 { t_int(p, 0) } else { w.v.d[rnd(g, 2)] }
        let to = if rnd(g, 2) == 0 { t_int(p, 4) } else { t_add(p, w.v.d[rnd(g, 2)], t_int(p, 1)) }
        let body = make_form(w, p, g, 0, i)
        return if k < 19 { f_all(p, i, from, to, body) } else { f_any(p, i, from, to, body) }
    }
    let f = make_form(w, p, g, deep - 1, x)
    let h = make_form(w, p, g, deep - 1, x)
    if k == 14 { return f_and(p, f, h) }
    if k == 15 { return f_or(p, f, h) }
    return f_implies(p, f, h)
}

fn make_world(mut w: World, mut p: Prover, mut g: Rng) {
    prover_reset(p)
    w.v.n = 0
    w.lo.n = 0
    w.hi.n = 0
    w.f.n = 0
    w.facts.n = 0
    w.small.n = 0
    w.bad = false
    w.hard = rnd(g, 3)
    w.runs = rnd(g, 3) == 0
    let n = 2 + rnd(g, 3)
    mut i = 0
    while i < n {
        let lo = if i < 2 { rnd(g, 2) } else { rnd(g, 6) - 3 }
        let hi = if i < 2 { 3 } else { lo + rnd(g, 5) }
        ints_push(w.lo, lo)
        ints_push(w.hi, hi)
        let low = t_int(p, lo)
        ints_push(w.v, t_var(p, i + 1, low, t_int(p, hi)))
        i += 1
    }
    if w.runs {
        i = 0
        while i < 1 + b2i(rnd(g, 5) == 0) {
            let zero = t_int(p, 0)
            let two = t_int(p, 2)
            ints_push(w.f, t_run(p, 10 + i, zero, two, t_int(p, 4)))
            i += 1
        }
    }
    let m = rnd(g, 6)
    i = 0
    while i < m {
        ints_push(w.facts, make_form(w, p, g, 1, 0))
        i += 1
    }
    w.goal = make_form(w, p, g, 2, 0)
}

fn show(mut o: Bytes, mut p: Prover, w: World, what: str, seed: int) {
    mut nm = names_new()
    name_of_str(nm, "a")
    name_of_str(nm, "b")
    name_of_str(nm, "c")
    name_of_str(nm, "d")
    name_of_str(nm, "i")
    name_of_str(nm, "u")
    name_of_str(nm, "v")
    name_of_str(nm, "w")
    name_of_str(nm, "x")
    name_of_str(nm, "xs")
    name_of_str(nm, "ys")
    put_str(o, what)
    put_str(o, " in statement ")
    put_int(o, seed)
    put_str(o, ": ")
    mut i = 0
    while i < w.v.n {
        put_str(o, "var ")
        pv_put_term(o, p, w.v.d[i], nm)
        put(o, 32)
        put_int(o, w.lo.d[i])
        put_str(o, "..")
        put_int(o, w.hi.d[i])
        put_str(o, "; ")
        i += 1
    }
    i = 0
    while i < w.facts.n {
        pv_put_term(o, p, w.facts.d[i], nm)
        put_str(o, "; ")
        i += 1
    }
    put_str(o, " |- ")
    pv_put_term(o, p, w.goal, nm)
    put(o, 10)
}

fn truth(mut o: Bytes, seed: int, count: int, steps: int, loud: bool, wide: bool) -> int {
    mut p = prover_new()
    mut w = world_new()
    w.wide = wide
    mut g = Rng { s: 0 }
    mut proved = 0
    mut refuted = 0
    mut open_true = 0
    mut open_false = 0
    mut refused = 0
    mut wrong = 0
    mut i = seed
    while i < seed + count {
        g.s = i * 7919 + 17
        make_world(w, p, g)
        let half = rnd(g, w.facts.n + 1)
        mut j = 0
        while j < w.facts.n {
            pv_assume(p, w.facts.d[j])
            if j == half { fa_load(p) }
            j += 1
        }
        let here = pv_here(p)
        fa_load(p)
        let atoms = p.a.k.n
        let sums = p.s.at.n
        let r = pv_ask(p, w.goal, steps)
        let spent = p.spent
        let valid = bf_valid(w, p.t, w.goal, 0 - 1)
        if w.bad { show(o, p, w, "MISTAKE OF THE TEST", i) }
        if (r == PV_PROVED() && !valid) || (r == PV_REFUTED() && valid) {
            wrong += 1
            show(o, p, w, if valid { "TRUE, BUT REFUTED" } else { "FALSE, BUT PROVED" }, i)
        }
        if p.why == UN_REFUSED() {
            // the sums of the checker may be wider than those of the solver
            if w.wide { refused += 1 } else {
                wrong += 1
                show(o, p, w, "REFUSED", i)
            }
        }
        if r == PV_REFUTED() {
            // the values must break the goal
            if mv_true(p, w.goal) != 0 && !p.m.bad {
                wrong += 1
                show(o, p, w, "BAD VALUES", i)
            }
        }
        if p.a.k.n != atoms || p.s.at.n != sums || p.r.n != 0 || p.c.n != 0 {
            wrong += 1
            show(o, p, w, "LEFTOVERS", i)
        }
        // the same question from another side of the tree of facts
        pv_goto(p, 0)
        pv_assume(p, w.goal)
        if rnd(g, 2) == 0 { fa_load(p) }
        pv_goto(p, here)
        if pv_ask(p, w.goal, steps) != r || p.spent != spent {
            wrong += 1
            show(o, p, w, "DIFFERENT THE SECOND TIME", i)
        }
        if r == PV_PROVED() { proved += 1 }
        if r == PV_REFUTED() { refuted += 1 }
        if r != PV_PROVED() && r != PV_REFUTED() {
            if valid { open_true += 1 } else { open_false += 1 }
            if loud {
                put_int(o, spent)
                put_str(o, " steps, reason ")
                put_int(o, p.why)
                put(o, 32)
                show(o, p, w, if valid { "TRUE, NOT PROVED" } else { "FALSE, NOT REFUTED" }, i)
            }
        }
        i += 1
    }
    put_int(o, count)
    put_str(o, " statements: ")
    put_int(o, proved)
    put_str(o, " proved, ")
    put_int(o, refuted)
    put_str(o, " refuted, not decided ")
    put_int(o, open_true)
    put_str(o, " true and ")
    put_int(o, open_false)
    put_str(o, " false ones, too wide for the checker ")
    put_int(o, refused)
    put_str(o, ", mistakes ")
    put_int(o, wrong)
    put(o, 10)
    return wrong
}

// ---- attacks on the checker ---------------------------------------------------------------------------------
// Changes the steps, the list of nodes or the list of facts
fn damage(mut c: Cert, mut g: Rng, nodes: int) {
    let k = rnd(g, 12)
    if k == 11 {
        // a weight of 50 to 130 bits, or one that is longer than allowed
        let place = rnd(g, c.text.n + 1)
        let more = 7 + rnd(g, 12)
        mut j = 0
        while j < more {
            put(c.text, 0)
            j += 1
        }
        j = c.text.n - 1
        while j >= place + more {
            c.text.d[j] = c.text.d[j - more]
            j -= 1
        }
        while j >= place {
            c.text.d[j] = 128 + (if rnd(g, 3) == 0 { rnd(g, 128) } else { 0 })
            j -= 1
        }
        c.text.d[place] = 128 + (1 << rnd(g, 7))
    }
    if k == 8 && c.names.n > 0 { c.names.d[rnd(g, c.names.n)] = rnd(g, nodes + 2) - 1 }
    if k == 9 && c.used.n > 0 { c.used.d[rnd(g, c.used.n)] = rnd(g, 9) - 1 }
    if k == 10 && c.used.n > 0 { c.cands.d[rnd(g, c.used.n)] = rnd(g, 3) - 1 }
    if c.text.n == 0 || k > 7 { return }
    let at = rnd(g, c.text.n)
    if k == 0 { c.text.d[at] = rnd(g, 256) }
    if k == 1 { c.text.d[at] = rnd(g, 14) }
    if k == 2 { c.text.d[at] = c.text.d[at] + 1 }
    if k == 3 { c.text.d[at] = max2(c.text.d[at] - 1, 0) }
    if k == 4 { c.text.d[at] = rnd(g, 4) }
    if k == 5 {
        mut i = at
        while i + 1 < c.text.n {
            c.text.d[i] = c.text.d[i + 1]
            i += 1
        }
        c.text.n -= 1
    }
    if k == 6 {
        put(c.text, 0)
        mut j = c.text.n - 1
        while j > at {
            c.text.d[j] = c.text.d[j - 1]
            j -= 1
        }
        c.text.d[at] = rnd(g, 20)
    }
    if k == 7 {
        let b = rnd(g, c.text.n)
        let t = c.text.d[at]
        c.text.d[at] = c.text.d[b]
        c.text.d[b] = t
    }
}

// The certificate as it was, with node "old" replaced by "fresh"
fn restore(mut w: World, mut c: Cert, old: int, fresh: int) {
    c.text.n = 0
    put_slice(c.text, w.text.d, 0, w.text.n)
    c.names.n = 0
    c.used.n = 0
    c.cands.n = 0
    mut i = 0
    while i < w.names.n {
        ints_push(c.names, if w.names.d[i] == old { fresh } else { w.names.d[i] })
        i += 1
    }
    i = 0
    while i < w.used.n {
        ints_push(c.used, w.used.d[i])
        ints_push(c.cands, 0)
        i += 1
    }
}

fn holds(mut w: World, mut p: Prover) -> bool {
    w.tree.f.n = 0
    w.tree.up.n = 0
    w.tree.guard.n = 0
    mut i = 0 - 1
    while i < w.facts.n {
        ints_push(w.tree.f, if i < 0 { 0 } else { w.facts.d[i] })
        ints_push(w.tree.up, max2(i, 0))
        ints_push(w.tree.guard, 0)
        i += 1
    }
    return cert_ok(p.ct, p.t, w.tree, w.heads, w.facts.n, w.goal)
}

// The same statement with other numbers in it: facts and goal become new nodes
fn disturb(mut w: World, mut p: Prover, mut g: Rng, n: int) -> int {
    let k = p.t.k.d[n]
    let a = p.t.a.d[n]
    let b = p.t.b.d[n]
    if k == X_LE() || k == X_LT() || k == X_EQ() {
        let q = rnd(g, 6)
        if n < w.small.n {
            if w.small.d[n] != 0 {
                // a wide one: another comparison of the same two sides
                let one = p.t.a.d[w.small.d[n]]
                let two = p.t.b.d[w.small.d[n]]
                return make_wide(w, p, g, rnd(g, 11), if q < 3 { one } else { two }, if q < 3 { two } else { one })
            }
        }
        if q < 3 { return tm_make(p, k, a, t_add(p, b, t_int(p, rnd(g, 5) - 2)), 0, 0) }
        if q == 3 { return tm_make(p, k, b, a, 0, 0) }
        if q == 4 { return tm_make(p, X_LE(), a, b, 0, 0) }
        return tm_make(p, X_LT(), a, b, 0, 0)
    }
    if k == X_NOT() { return f_not(p, disturb(w, p, g, a)) }
    if k == X_BOTH() || k == X_EITHER() {
        if rnd(g, 5) == 0 { return tm_make(p, X_BOTH() + X_EITHER() - k, a, b, 0, 0) }
        if rnd(g, 2) == 0 { return tm_make(p, k, disturb(w, p, g, a), b, 0, 0) }
        return tm_make(p, k, a, disturb(w, p, g, b), 0, 0)
    }
    if k == X_ALL() || k == X_ANY() { return tm_make(p, k, a, b, p.t.c.d[n], disturb(w, p, g, p.t.d.d[n])) }
    return n
}

fn attack(mut o: Bytes, seed: int, count: int, each: int, wide: bool) -> int {
    mut p = prover_new()
    mut w = world_new()
    w.wide = wide
    mut g = Rng { s: 0 }
    mut tried = 0
    mut taken = 0
    mut wrong = 0
    mut false_ones = 0
    mut i = seed
    while i < seed + count {
        g.s = i * 7919 + 17
        make_world(w, p, g)
        mut j = 0
        while j < w.facts.n {
            pv_assume(p, w.facts.d[j])
            j += 1
        }
        if pv_ask(p, w.goal, 3000) == PV_PROVED() {
            pc_load(p, p.cert)
            w.text.n = 0
            put_slice(w.text, p.ct.text.d, 0, p.ct.text.n)
            w.names.n = 0
            w.used.n = 0
            j = 0
            while j < p.ct.names.n {
                ints_push(w.names, p.ct.names.d[j])
                j += 1
            }
            j = 0
            while j < p.ct.used.n {
                ints_push(w.used, p.ct.used.d[j])
                j += 1
            }
            restore(w, p.ct, 0, 0)
            if !holds(w, p) {
                wrong += 1
                show(o, p, w, "REFUSED A GOOD ONE", i)
            }
            // damaged certificates of a true statement
            j = 0
            while j < each {
                restore(w, p.ct, 0, 0)
                damage(p.ct, g, p.t.k.n)
                if rnd(g, 3) == 0 { damage(p.ct, g, p.t.k.n) }
                tried += 1
                if holds(w, p) { taken += 1 }
                j += 1
            }
            // the certificate and damaged ones for statements that are false
            j = 0
            while j < 12 {
                let which = rnd(g, w.facts.n + 1)
                let old_goal = w.goal
                let old_fact = if which < w.facts.n { w.facts.d[which] } else { 0 }
                let fresh = disturb(w, p, g, if which < w.facts.n { old_fact } else { old_goal })
                if which < w.facts.n { w.facts.d[which] = fresh } else { w.goal = fresh }
                if !bf_valid(w, p.t, w.goal, 0 - 1) {
                    false_ones += 1
                    mut q = 0
                    while q < each {
                        restore(w, p.ct, if which < w.facts.n { old_fact } else { old_goal }, fresh)
                        if q > 0 { damage(p.ct, g, p.t.k.n) }
                        if q > each / 2 { damage(p.ct, g, p.t.k.n) }
                        tried += 1
                        if holds(w, p) {
                            wrong += 1
                            show(o, p, w, "ACCEPTED A PROOF OF SOMETHING FALSE", i)
                        }
                        q += 1
                    }
                }
                w.goal = old_goal
                if which < w.facts.n { w.facts.d[which] = old_fact }
                j += 1
            }
        }
        i += 1
    }
    put_int(o, tried)
    put_str(o, " certificates tried, ")
    put_int(o, taken)
    put_str(o, " changed ones still prove their true statement, ")
    put_int(o, false_ones)
    put_str(o, " false statements, accepted for them ")
    put_int(o, wrong)
    put(o, 10)
    return wrong
}

// ---- constructors --------------------------------------------------------------------------------------------
fn quot0(a: int, b: int) -> int {
    let q = max2(a, 0 - a) / max2(b, 0 - b)
    return if (a < 0) != (b < 0) { 0 - q } else { q }
}

fn ops(mut o: Bytes, seed: int, count: int) -> int {
    mut p = prover_new()
    mut w = world_new()
    mut g = Rng { s: seed * 7919 + 5 }
    mut wrong = 0
    mut i = 0
    while i < count {
        prover_reset(p)
        w.bad = false
        w.en.n = 0
        w.ev.n = 0
        let a = rnd(g, 4001) - 2000
        mut b = rnd(g, 401) - 200
        if rnd(g, 2) == 0 { b = rnd(g, 21) - 10 }
        let k = rnd(g, 8)
        let x = t_var(p, 1, 0, 0)
        w.now[x] = a
        mut y = t_var(p, 2, 0, 0)
        w.now[y] = b
        if rnd(g, 2) == 0 { y = t_int(p, b) }
        mut r = 0
        mut e = 0
        let op = rnd(g, 13)
        if op == 0 && b != 0 { r = t_quot(p, x, y) ; e = quot0(a, b) }
        if op == 1 && b != 0 { r = t_rem(p, x, y) ; e = a - b * quot0(a, b) }
        if op == 2 { r = t_shl(p, x, k) ; e = a << k }
        if op == 3 { r = t_shr(p, x, k) ; e = a >> k }
        if op == 4 { r = t_band(p, x, t_int(p, b)) ; e = a & b }
        if op == 5 { r = t_bor(p, x, t_int(p, b)) ; e = bor(a, b) }
        if op == 6 { r = t_bxor(p, x, t_int(p, b)) ; e = a ^ b }
        if op == 7 { r = t_abs(p, x) ; e = max2(a, 0 - a) }
        if op == 8 && b > 0 { r = t_mod(p, x, y) ; e = a - b * floor_div(a, b) }
        if op == 9 { r = t_max(p, t_min(p, x, y), t_int(p, 3)) ; e = max2(min2(a, b), 3) }
        if op == 10 { r = t_truth(p, f_iff(p, f_le(p, x, y), f_nonzero(p, y))) ; e = b2i((a <= b) == (b != 0)) }
        if op == 11 { r = t_band(p, x, y) ; e = a & b }
        if op == 12 { r = t_bxor(p, t_int(p, a), t_int(p, b)) ; e = a ^ b }
        if r != 0 {
            let v = bf_num(w, p.t, r)
            if v != e || w.bad {
                wrong += 1
                put_str(o, "WRONG OPERATION ")
                put_int(o, op)
                put(o, 32)
                put_int(o, a)
                put(o, 32)
                put_int(o, b)
                put(o, 32)
                put_int(o, k)
                put_str(o, " gives ")
                put_int(o, v)
                put_str(o, " and not ")
                put_int(o, e)
                put(o, 10)
            }
        }
        i += 1
    }
    put_int(o, count)
    put_str(o, " operations, mistakes ")
    put_int(o, wrong)
    put(o, 10)
    return wrong
}

fn number(s: str) -> int {
    mut v = 0
    mut i = 0
    while i < len(s) {
        v = v * 10 + s[i] - 48
        i += 1
    }
    return v
}

// ---- arithmetic ------------------------------------------------------------------------------------------------
// h * 2^62 + l modulo a prime below 2^31
fn rest(h: int, l: int, m: int) -> int {
    let r = ((h % m) * (NU_LIMB() % m) + l % m) % m
    return if r < 0 { r + m } else { r }
}

fn prime(i: int) -> int {
    if i == 0 { return 2147483647 }
    if i == 1 { return 2147483629 }
    if i == 2 { return 2147483587 }
    return 2147483579
}

// Four remainders and the range decide which number it is
fn same(ah: int, al: int, want: int, m: int) -> bool { return rest(ah, al, m) == ((want % m) + m) % m }

fn bits(h: int, l: int) -> int {
    mut x = if h < 0 { 0 - h } else { if h > 0 { h } else { l } }
    mut n = if h != 0 { 62 } else { 0 }
    while x > 0 {
        x = x >> 1
        n += 1
    }
    return n
}

// Numbers next to a power of two, or with random digits
fn wide_h(mut g: Rng, e: int) -> int {
    if e < 62 { return 0 }
    if rnd(g, 3) == 0 { return ((rnd(g, 1 << 30) << 30) + rnd(g, 1 << 30)) & ((1 << (e - 62)) - 1) }
    return max2((1 << (e - 62)) - b2i(rnd(g, 2) == 0), 0)
}
fn wide_l(mut g: Rng, e: int) -> int {
    let k = rnd(g, 4)
    let any = (rnd(g, 1 << 30) << 32) + (rnd(g, 1 << 30) << 2) + rnd(g, 4)
    if e < 62 { return if k == 0 { any & ((1 << e) - 1) } else { max2((1 << e) + rnd(g, 5) - 2, 0) } }
    return if k == 0 { any } else { if k == 1 { rnd(g, 3) } else { if k == 2 { NU_LIMB() - 1 - rnd(g, 3) } else { 1 << rnd(g, 62) } } }
}

fn arith_wrong(mut o: Bytes, what: str, ah: int, al: int, bh: int, bl: int, h: int, l: int) -> int {
    put_str(o, what)
    mut v = ints_new(6)
    ints_push(v, ah)
    ints_push(v, al)
    ints_push(v, bh)
    ints_push(v, bl)
    ints_push(v, h)
    ints_push(v, l)
    mut i = 0
    while i < 6 {
        put(o, 32)
        put_int(o, v.d[i])
        i += 1
    }
    put(o, 10)
    return 1
}

fn arith(mut o: Bytes, seed: int, count: int) -> int {
    mut p = prover_new()
    mut c = cert_new()
    mut g = Rng { s: seed * 7919 + 3 }
    mut wrong = 0
    mut wide = 0
    mut i = 0
    while i < count {
        // the checker: product, sum, division of a sum
        let ea = rnd(g, 122)
        let eb = if rnd(g, 2) == 0 { max2(119 - ea + rnd(g, 6), 0) % 122 } else { rnd(g, 122) }
        mut ah = wide_h(g, ea)
        mut al = wide_l(g, ea)
        mut bh = wide_h(g, eb)
        mut bl = wide_l(g, eb)
        if rnd(g, 2) == 0 {
            cr_neg(c, ah, al)
            ah = c.h
            al = c.l
        }
        if rnd(g, 2) == 0 {
            cr_neg(c, bh, bl)
            bh = c.h
            bl = c.l
        }
        c.bad = false
        cr_mul(c, ah, al, bh, bl)
        let sure = bits(ah, al) + bits(bh, bl)
        if c.bad { wide += 1 }
        mut ok = c.bad == false || sure >= 122
        if !c.bad && (c.h < 0 - NU_MOST() || c.h >= NU_MOST() || c.l < 0 || c.l >= NU_LIMB()) { ok = false }
        mut j = 0
        while j < 4 {
            if !c.bad { if !same(c.h, c.l, rest(ah, al, prime(j)) * rest(bh, bl, prime(j)), prime(j)) { ok = false } }
            j += 1
        }
        if !ok { wrong += arith_wrong(o, "WRONG PRODUCT", ah, al, bh, bl, c.h, c.l) }
        c.bad = false
        c.am.n = 0 ; c.ah.n = 0 ; c.al.n = 0
        cr_put(c, 0, ah, al)
        cr_put(c, 0, bh, bl)
        let sh = c.ah.d[0]
        let sl = c.al.d[0]
        ok = c.bad == false || max2(bits(ah, al), bits(bh, bl)) >= 121
        if !c.bad && (sh < 0 - NU_MOST() || sh >= NU_MOST() || sl < 0 || sl >= NU_LIMB()) { ok = false }
        j = 0
        while j < 4 {
            if !c.bad { if !same(sh, sl, rest(ah, al, prime(j)) + rest(bh, bl, prime(j)), prime(j)) { ok = false } }
            j += 1
        }
        if !ok { wrong += arith_wrong(o, "WRONG SUM", ah, al, bh, bl, sh, sl) }
        // d * quotient + rest is the number again, 0 <= rest < d
        let d = 1 + rnd(g, if rnd(g, 2) == 0 { 20 } else { 1 << 30 })
        c.bad = false
        c.am.n = 0 ; c.ah.n = 0 ; c.al.n = 0
        cr_put(c, 0, ah, al)
        cr_divide(c, d)
        j = 0
        mut left = 0 - 1
        while j < 4 {
            let r = (rest(ah, al, prime(j)) + prime(j) - rest(c.ah.d[0], c.al.d[0], prime(j)) * (d % prime(j)) % prime(j)) % prime(j)
            if left >= 0 && r != left { ok = false }
            left = r
            j += 1
        }
        if left >= d || !ok || c.bad || c.al.d[0] < 0 || c.al.d[0] >= NU_LIMB() { wrong += arith_wrong(o, "WRONG QUOTIENT", ah, al, d, 0, c.ah.d[0], c.al.d[0]) }
        // the solver: the same operations on packed numbers
        p.w.bad = false
        nu_back(p.w, p.w.base)
        let a = nu_pack(p.w, ah, al)
        let b = nu_pack(p.w, bh, bl)
        wrong += arith_pack(o, p, a, b)
        i += 1
    }
    put_int(o, count)
    put_str(o, " pairs of numbers, ")
    put_int(o, wide)
    put_str(o, " products too wide, mistakes ")
    put_int(o, wrong)
    put(o, 10)
    return wrong
}

fn pack_rest(mut p: Prover, a: int, m: int) -> int {
    nu_get(p.w, a)
    return rest(p.w.rh, p.w.rl, m)
}

fn arith_pack(mut o: Bytes, mut p: Prover, a: int, b: int) -> int {
    let s = nu_add(p.w, a, b)
    let bad1 = p.w.bad
    p.w.bad = false
    let m = nu_mul(p.w, a, b)
    let bad2 = p.w.bad
    p.w.bad = false
    let n = nu_neg(p.w, a)
    let bad3 = p.w.bad
    p.w.bad = false
    // the solver divides by positive numbers only
    let by = nu_sign(p.w, b) > 0
    let q = if by { nu_div(p.w, a, b) } else { 0 }
    let r = if by { nu_mod(p.w, a, b) } else { 0 }
    let bad4 = p.w.bad
    p.w.bad = false
    mut ok = true
    mut j = 0
    while j < 4 {
        let z = prime(j)
        let x = pack_rest(p, a, z)
        let y = pack_rest(p, b, z)
        if !bad1 && pack_rest(p, s, z) != (x + y) % z { ok = false }
        if !bad2 && pack_rest(p, m, z) != x * y % z { ok = false }
        if !bad3 && pack_rest(p, n, z) != (z - x) % z { ok = false }
        if !bad4 && by { if (pack_rest(p, q, z) * y + pack_rest(p, r, z)) % z != x { ok = false } }
        j += 1
    }
    if !bad4 && by { if nu_sign(p.w, r) < 0 || !nu_less(p.w, r, b) { ok = false } }
    if ok { return 0 }
    nu_get(p.w, a)
    let ah = p.w.rh
    let al = p.w.rl
    nu_get(p.w, b)
    return arith_wrong(o, "WRONG IN THE SOLVER", ah, al, p.w.rh, p.w.rl, 0, 0)
}

fn word_is(a: str, b: str) -> bool {
    if len(a) != len(b) { return false }
    mut i = 0
    while i < len(a) {
        if a[i] != b[i] { return false }
        i += 1
    }
    return true
}

fn main() -> int {
    mut o = bytes_new(4096)
    if io_argc() < 3 {
        put_str(o, "usage: fuzz truth|wide|cert|big|ops|arith|loops SEED COUNT")
        put(o, 10)
        write_out(1, o)
        return 2
    }
    let seed = number(io_arg(1))
    let count = number(io_arg(2))
    let what = io_arg(0)
    let loud = io_argc() > 3
    mut bad = 0
    if word_is(what, "truth") { bad = truth(o, seed, count, 3000, loud, false) }
    if word_is(what, "wide") { bad = truth(o, seed, count, 3000, loud, true) }
    if word_is(what, "cert") { bad = attack(o, seed, count, 40, false) }
    if word_is(what, "big") { bad = attack(o, seed, count, 40, true) }
    if word_is(what, "ops") { bad = ops(o, seed, count) }
    if word_is(what, "arith") { bad = arith(o, seed, count) }
    if word_is(what, "loops") { bad = loops(o, seed, count, 30) }
    if word_is(what, "planted") { bad = planted(o) }
    if word_is(what, "stores") { bad = stores(o, seed, count, 20) }
    write_out(1, o)
    return if bad == 0 { 0 } else { 1 }
}
