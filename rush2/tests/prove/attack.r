// Random loops. The states that a run can reach are found by running the loop from every start; every invariant that the
// engine has found and every goal that it has proved must hold in all of them. Then somebody plants certificates: damaged
// ones must never make a false candidate an invariant. main is in fuzz.r

// Two heads with two unknowns each, one behind or inside of the other
struct Loops {
    x: Ints,                                             // unknowns: two of head 0, two of head 1
    ef: Ints, eh: Ints, ec: Ints, en: Ints,              // edges: from (0 = before the loops, 1, 2 = behind a head), target, first condition, first new value
    ce: Ints, cond: Ints, next: Ints,                    // where the conditions of an edge end; conditions; new values, two for each edge
    wf: Ints, wl: Ints, wc: Ints, we: Ints, wn: Ints,    // goals: formula, place, conditions from .. to, number in the engine
    gf: Ints, gl: Ints, gn: Ints,                        // formulas of the author: formula, head, number
    start: int,                                          // condition on the numbers before the loops
    seen: i64_buf, work: Ints, states: Ints,             // states: visited, still to do, all: place and four numbers in one
    heads: int, l0: int, l1: int
}

fn loops_make() -> Loops {
    return Loops { x: ints_new(4), ef: ints_new(8), eh: ints_new(8), ec: ints_new(8), en: ints_new(8), ce: ints_new(8), cond: ints_new(16), next: ints_new(16),
                   wf: ints_new(8), wl: ints_new(8), wc: ints_new(8), we: ints_new(8), wn: ints_new(8), gf: ints_new(8), gl: ints_new(8), gn: ints_new(8),
                   start: 0, seen: i64_buf(8192), work: ints_new(256), states: ints_new(256), heads: 0, l0: 0, l1: 0 }
}

// ---- running -------------------------------------------------------------------------------------------------
fn pack_state(place: int, v: Ints) -> int {
    mut s = place
    mut i = 0
    while i < 4 {
        if v.d[i] < 0 - 30 || v.d[i] > 30 { return 0 - 1 }
        s = s * 64 + v.d[i] + 31
        i += 1
    }
    return s
}

fn set_state(mut w: World, l: Loops, s: int) {
    mut i = 3
    mut r = s
    while i >= 0 {
        w.now[l.x.d[i]] = (r & 63) - 31
        r = r >> 6
        i -= 1
    }
}

fn add_state(mut l: Loops, s: int) {
    if l.states.n > 3000 { return }
    let mask = len(l.seen) - 1
    mut q = (s * 40503 ^ (s >> 9)) & mask
    while l.seen[q] != 0 {
        if l.seen[q] == s + 1 { return }
        q = (q + 1) & mask
    }
    l.seen[q] = s + 1
    ints_push(l.states, s)
    ints_push(l.work, s)
}

fn all_true(mut w: World, t: Terms, l: Loops, from: int, to: int) -> bool {
    mut i = from
    while i < to {
        if !bf_true(w, t, l.cond.d[i]) { return false }
        i += 1
    }
    return true
}

// All states for the present values of the numbers before the loops
fn run_loops(mut w: World, t: Terms, mut l: Loops) {
    mut i = 0
    while i < len(l.seen) {
        l.seen[i] = 0
        i += 1
    }
    l.states.n = 0
    l.work.n = 0
    mut v = ints_new(4)
    i = 0
    while i < 4 {
        ints_push(v, 0)
        i += 1
    }
    add_state(l, pack_state(0, v))
    while l.work.n > 0 {
        let s = ints_pop(l.work)
        let place = s >> 24
        mut e = 0
        while e < l.ef.n {
            set_state(w, l, s)
            if l.ef.d[e] == place && all_true(w, t, l, l.ec.d[e], l.ce.d[e]) {
                i = 0
                while i < 4 {
                    v.d[i] = w.now[l.x.d[i]]
                    i += 1
                }
                let h = l.eh.d[e]
                v.d[h * 2] = bf_num(w, t, l.next.d[l.en.d[e]])
                v.d[h * 2 + 1] = bf_num(w, t, l.next.d[l.en.d[e] + 1])
                let to = pack_state(h + 1, v)
                if to >= 0 { add_state(l, to) }
            }
            e += 1
        }
    }
}

// ---- making -----------------------------------------------------------------------------------------------------
// Unknowns that are visible at a place: 0 = before, 1 = behind head 0, 2 = behind head 1
fn some_number(w: World, l: Loops, mut g: Rng, place: int) -> int {
    let k = rnd(g, 2 + place * 3)
    if k < 2 { return w.v.d[k] }
    return if k < 5 || place < 2 { l.x.d[rnd(g, 2)] } else { l.x.d[2 + rnd(g, 2)] }
}

fn some_term(w: World, mut p: Prover, l: Loops, mut g: Rng, place: int) -> int {
    let a = some_number(w, l, g, place)
    let k = rnd(g, 16)
    if k < 4 { return a }
    if k < 6 { return t_int(p, rnd(g, 6) - 1) }
    if k < 9 { return t_add(p, a, t_int(p, rnd(g, 5) - 2)) }
    let b = some_number(w, l, g, place)
    if k < 11 { return t_add(p, a, b) }
    if k < 12 { return t_sub(p, a, b) }
    if k == 12 { return t_div(p, t_add(p, a, b), t_int(p, 2)) }
    if k == 13 { return t_min(p, a, b) }
    if k == 14 { return t_mul(p, a, t_int(p, rnd(g, 3) + 2)) }
    return t_mod(p, a, t_int(p, rnd(g, 3) + 2))
}

fn some_form(w: World, mut p: Prover, l: Loops, mut g: Rng, place: int) -> int {
    let a = some_number(w, l, g, place)
    let b = some_term(w, p, l, g, place)
    let k = rnd(g, 10)
    if k < 3 { return f_le(p, a, b) }
    if k < 6 { return f_lt(p, a, b) }
    if k < 7 { return f_le(p, b, a) }
    if k < 8 { return f_eq(p, a, b) }
    if k < 9 { return f_ne(p, a, b) }
    return f_or(p, f_le(p, a, b), f_lt(p, some_number(w, l, g, place), t_int(p, rnd(g, 4))))
}

// The new value of unknown i of head h
fn some_step(w: World, mut p: Prover, l: Loops, mut g: Rng, place: int, i: int) -> int {
    let x = l.x.d[i]
    let k = rnd(g, 12)
    if k < 4 { return t_add(p, x, t_int(p, 1 + (rnd(g, 4) >> 1))) }
    if k < 6 { return t_sub(p, x, t_int(p, 1)) }
    if k < 7 { return x }
    if k < 9 { return t_add(p, x, some_number(w, l, g, place)) }
    return some_term(w, p, l, g, place)
}

// One edge from the present place of the engine: conditions, then new values
fn add_edge(w: World, mut p: Prover, mut l: Loops, mut g: Rng, from: int, h: int, conds: Ints, first: int) {
    mut next = ints_new(2)
    let same = first == 0
    mut i = 0
    while i < 2 {
        ints_push(next, if same { some_step(w, p, l, g, from, h * 2 + i) } else { some_term(w, p, l, g, from) })
        i += 1
    }
    ints_push(l.ef, from)
    ints_push(l.eh, h)
    ints_push(l.ec, l.cond.n)
    i = 0
    while i < conds.n {
        ints_push(l.cond, conds.d[i])
        i += 1
    }
    ints_push(l.ce, l.cond.n)
    ints_push(l.en, l.next.n)
    ints_push(l.next, next.d[0])
    ints_push(l.next, next.d[1])
    pv_edge(p, if h == 0 { l.l0 } else { l.l1 }, next)
}

fn add_goal(w: World, mut p: Prover, mut l: Loops, mut g: Rng, place: int, conds: Ints) {
    let f = some_form(w, p, l, g, place)
    ints_push(l.wf, f)
    ints_push(l.wl, place)
    ints_push(l.wc, l.cond.n)
    mut i = 0
    while i < conds.n {
        ints_push(l.cond, conds.d[i])
        i += 1
    }
    ints_push(l.we, l.cond.n)
    ints_push(l.wn, pv_want(p, f))
}

fn assume(mut p: Prover, mut conds: Ints, f: int) {
    pv_assume(p, f)
    ints_push(conds, f)
}

// Rounds at one head: one or two ways back
fn add_rounds(w: World, mut p: Prover, mut l: Loops, mut g: Rng, h: int, guard: int) {
    let here = pv_here(p)
    mut conds = ints_new(4)
    assume(p, conds, guard)
    add_goal(w, p, l, g, h + 1, conds)
    if rnd(g, 2) == 0 {
        add_edge(w, p, l, g, h + 1, h, conds, 0)
    } else {
        let c = some_form(w, p, l, g, h + 1)
        let half = pv_here(p)
        assume(p, conds, c)
        add_edge(w, p, l, g, h + 1, h, conds, 0)
        pv_goto(p, half)
        conds.n = 1
        assume(p, conds, f_not(p, c))
        add_edge(w, p, l, g, h + 1, h, conds, 0)
    }
    pv_goto(p, here)
}

fn make_loops(mut w: World, mut p: Prover, mut l: Loops, mut g: Rng) {
    prover_reset(p)
    w.v.n = 0
    w.small.n = 0
    w.bad = false
    l.x.n = 0 ; l.ef.n = 0 ; l.eh.n = 0 ; l.ec.n = 0 ; l.en.n = 0 ; l.ce.n = 0 ; l.cond.n = 0 ; l.next.n = 0
    l.wf.n = 0 ; l.wl.n = 0 ; l.wc.n = 0 ; l.we.n = 0 ; l.wn.n = 0 ; l.gf.n = 0 ; l.gl.n = 0 ; l.gn.n = 0
    mut i = 0
    while i < 2 {
        let zero = t_int(p, 0)
        ints_push(w.v, t_var(p, 1 + i, zero, t_int(p, 3)))
        i += 1
    }
    mut conds = ints_new(4)
    l.start = some_form(w, p, l, g, 0)
    pv_assume(p, l.start)
    let shape = rnd(g, 3)                                    // 0: one loop, 1: one inside of the other, 2: one behind the other
    l.heads = if shape == 0 { 1 } else { 2 }
    l.l0 = pv_loop(p)
    i = 0
    while i < 2 {
        ints_push(l.x, t_var(p, 11 + i, 0, 0))
        i += 1
    }
    // the unknowns of the second head exist from the start for the test, the engine sees them when it comes there
    mut v0 = ints_new(2)
    ints_push(v0, l.x.d[0])
    ints_push(v0, l.x.d[1])
    pv_vars(p, l.l0, v0)
    let at = pv_here(p)
    add_edge(w, p, l, g, 0, 0, conds, 1)
    pv_goto(p, at)
    pv_head(p, l.l0, p.yes)
    let guard = some_form(w, p, l, g, 1)
    if shape != 1 { add_rounds(w, p, l, g, 0, guard) }
    if shape == 2 { assume(p, conds, f_not(p, guard)) }
    if shape == 1 { assume(p, conds, guard) }
    if shape != 0 { add_second(w, p, l, g, shape, conds) } else {
        ints_push(l.x, l.x.d[0])
        ints_push(l.x, l.x.d[1])
        assume(p, conds, f_not(p, guard))
        add_goal(w, p, l, g, 1, conds)
    }
}

fn add_second(w: World, mut p: Prover, mut l: Loops, mut g: Rng, shape: int, mut conds: Ints) {
    l.l1 = pv_loop(p)
    mut i = 0
    mut v1 = ints_new(2)
    while i < 2 {
        ints_push(v1, t_var(p, 13 + i, 0, 0))
        ints_push(l.x, v1.d[i])
        i += 1
    }
    pv_vars(p, l.l1, v1)
    add_edge(w, p, l, g, 1, 1, conds, 1)
    pv_head(p, l.l1, p.yes)
    let guard = some_form(w, p, l, g, 2)
    add_rounds(w, p, l, g, 1, guard)
    conds.n = 0
    assume(p, conds, f_not(p, guard))
    add_goal(w, p, l, g, 2, conds)
    if shape == 1 { add_edge(w, p, l, g, 2, 0, conds, 0) }
}

// ---- checking ----------------------------------------------------------------------------------------------------
fn show_loops(mut o: Bytes, mut p: Prover, l: Loops, what: str, f: int, seed: int) {
    mut nm = names_new()
    mut i = 0
    while i < 16 {
        let s = "abcdefghijxyuvst"
        mut one = bytes_new(2)
        put(one, s[i])
        name_of(nm, one.d, 0, 1)
        i += 1
    }
    put_str(o, what)
    put_str(o, " in loops ")
    put_int(o, seed)
    put_str(o, ": ")
    pv_put_term(o, p, f, nm)
    put_str(o, "   start ")
    pv_put_term(o, p, l.start, nm)
    mut e = 0
    while e < l.ef.n {
        put_str(o, "; edge ")
        put_int(o, l.ef.d[e])
        put_str(o, " to ")
        put_int(o, l.eh.d[e] + 1)
        put_str(o, " if")
        i = l.ec.d[e]
        while i < l.ce.d[e] {
            put(o, 32)
            pv_put_term(o, p, l.cond.d[i], nm)
            put_str(o, ",")
            i += 1
        }
        put_str(o, " then ")
        pv_put_term(o, p, l.next.d[l.en.d[e]], nm)
        put_str(o, " and ")
        pv_put_term(o, p, l.next.d[l.en.d[e] + 1], nm)
        e += 1
    }
    put(o, 10)
}

// Runs the loops from every start. mark: formulas that are false in some state behind their head get 1
fn check_all(mut w: World, mut p: Prover, mut l: Loops, forms: Ints, places: Ints, mut mark: Ints) {
    mut a = 0
    while a < 16 {
        w.now[w.v.d[0]] = a & 3
        w.now[w.v.d[1]] = a >> 2
        if bf_true(w, p.t, l.start) {
            run_loops(w, p.t, l)
            mut s = 0
            while s < l.states.n {
                set_state(w, l, l.states.d[s])
                mut i = 0
                while i < forms.n {
                    if places.d[i] == l.states.d[s] >> 24 && mark.d[i] == 0 { if !bf_true(w, p.t, forms.d[i]) { mark.d[i] = 1 } }
                    i += 1
                }
                i = 0
                while i < l.wf.n {
                    if l.wl.d[i] == l.states.d[s] >> 24 && mark.d[forms.n + i] == 0 {
                        if all_true(w, p.t, l, l.wc.d[i], l.we.d[i]) { if !bf_true(w, p.t, l.wf.d[i]) { mark.d[forms.n + i] = 1 } }
                    }
                    i += 1
                }
                s += 1
            }
        }
        a += 1
    }
}

fn some_guesses(w: World, mut p: Prover, mut l: Loops, mut g: Rng) {
    mut i = 0
    while i < 5 {
        let h = rnd(g, l.heads)
        let f = some_form(w, p, l, g, h + 1)
        ints_push(l.gf, f)
        ints_push(l.gl, h + 1)
        ints_push(l.gn, pv_guess(p, if h == 0 { l.l0 } else { l.l1 }, f))
        i += 1
    }
}

// Damaged certificates for a false candidate: the number of times that it became an invariant
fn plant(mut p: Prover, mut g: Rng, c: int, tries: int) -> int {
    let certs = p.ce.goal.n
    if certs < 2 { return 0 }
    heads_join(p.fc.hd, c)
    // sometimes others are in the group, too
    if rnd(g, 3) == 0 { heads_join(p.fc.hd, 1 + rnd(g, p.fc.hd.cf.n - 1)) }
    mut k = 0
    while k < tries {
        let i = p.fc.hd.group.d[rnd(g, p.fc.hd.group.n)]
        if p.fc.hd.todo.d[i] != 0 {
            pc_load(p, 1 + rnd(g, certs - 1))
            if rnd(g, 4) > 0 { damage(p.ct, g, p.t.k.n) }
            if p.ct.used.n > 0 && rnd(g, 2) == 0 {
                // another place or another candidate
                let q = rnd(g, p.ct.used.n)
                p.ct.used.d[q] = rnd(g, p.fc.tr.f.n)
                p.ct.cands.d[q] = rnd(g, p.fc.hd.cf.n)
            }
            heads_step(p.ct, p.t, p.fc.tr, p.fc.hd, i)
        }
        k += 1
    }
    heads_close(p.fc.hd)
    return b2i(p.fc.hd.ok.d[c] == 1)
}

fn loops(mut o: Bytes, seed: int, count: int, tries: int) -> int {
    mut p = prover_new()
    mut w = world_new()
    mut l = loops_make()
    mut g = Rng { s: 0 }
    mut found = 0
    mut proved = 0
    mut wrong = 0
    mut planted = 0
    mut useful = 0
    mut i = seed
    while i < seed + count {
        g.s = i * 104729 + 71
        make_loops(w, p, l, g)
        some_guesses(w, p, l, g)
        pv_templates(p, l.l0)
        if l.heads == 2 { pv_templates(p, l.l1) }
        pv_solve(p, l.l0, 20000)
        // all candidates, accepted or not
        mut forms = ints_new(64)
        mut places = ints_new(64)
        mut mark = ints_new(64)
        mut j = 1
        while j < p.fc.hd.cf.n {
            ints_push(forms, p.fc.hd.cf.d[j])
            ints_push(places, if p.fc.hd.cl.d[j] == l.l0 { 1 } else { 2 })
            ints_push(mark, 0)
            j += 1
        }
        j = 0
        while j < l.wf.n {
            ints_push(mark, 0)
            j += 1
        }
        check_all(w, p, l, forms, places, mark)
        if w.bad { show_loops(o, p, l, "MISTAKE OF THE TEST", p.yes, i) }
        j = 1
        while j < p.fc.hd.cf.n {
            if p.fc.hd.ok.d[j] == 1 {
                found += 1
                if mark.d[j - 1] == 1 {
                    wrong += 1
                    show_loops(o, p, l, "FALSE INVARIANT", p.fc.hd.cf.d[j], i)
                }
            } else {
                if mark.d[j - 1] == 1 && planted < tries * 1000000 {
                    planted += tries
                    if plant(p, g, j, tries) != 0 {
                        wrong += 1
                        show_loops(o, p, l, "PLANTED", p.fc.hd.cf.d[j], i)
                    }
                }
            }
            j += 1
        }
        j = 0
        while j < l.wf.n {
            if pv_got(p, l.wn.d[j]) == PV_PROVED() {
                proved += 1
                if mark.d[forms.n + j] == 1 {
                    wrong += 1
                    show_loops(o, p, l, "FALSE GOAL PROVED", l.wf.d[j], i)
                }
            } else { if mark.d[forms.n + j] == 0 { useful += 1 } }
            j += 1
        }
        i += 1
    }
    put_int(o, count)
    put_str(o, " loops: ")
    put_int(o, found)
    put_str(o, " invariants, ")
    put_int(o, proved)
    put_str(o, " goals proved, ")
    put_int(o, useful)
    put_str(o, " perhaps true and not proved, ")
    put_int(o, planted)
    put_str(o, " planted certificates, mistakes ")
    put_int(o, wrong)
    put(o, 10)
    return wrong
}
