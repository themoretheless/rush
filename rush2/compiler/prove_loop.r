// Loops. Candidates for invariants come from the author and from templates; they are proved only when a goal needs them.
//
// Every head on the way to a goal offers its candidates like facts. When a proof uses some that are not invariants yet, these
// are asked on every edge of their loop, and those that their proofs use, and so on: a group. When all of the group is
// proved, the checker makes them invariants. A candidate that fails on an edge is dead, and what used it is asked again.
// A counterexample kills all candidates that it breaks: it satisfies every candidate at the heads, so none of the broken ones
// can belong to a set that supports itself.

struct PvLoops {
    eh: Ints, en: Ints,                                        // edge: head, number inside of its loop
    entry: Ints, newest: Ints, count: Ints, auto: Ints,        // head: first edge, newest candidate, number of them, 1 = templates wanted, 2 = made
    next: Ints, dead: Ints, stamp: Ints, proof: Ints,          // candidate: the one before, edge that breaks it (0 = none known), group, newest proof
    on: Ints, by: Ints, older: Ints,                           // proof of a candidate: edge, certificate, the one before
    guess: Ints,                                               // formulas of the author: candidate, 0 = refused
    want: Ints, at: Ints, out: Ints, cert: Ints,               // goals that wait: formula, place, answer, certificate
    work: Ints, roots: int, group: int, spent: int, stale: bool,     // stale: a proof of an earlier build was refused
    step: Ints, from: Ints, known: Ints                        // templates: steps of all unknowns on all ways back, their places; directions
}

fn pvloops_new() -> PvLoops {
    return PvLoops { eh: ints_new(16), en: ints_new(16), entry: ints_new(16), newest: ints_new(16), count: ints_new(16), auto: ints_new(16),
                     next: ints_new(64), dead: ints_new(64), stamp: ints_new(64), proof: ints_new(64), on: ints_new(64), by: ints_new(64), older: ints_new(64),
                     guess: ints_new(16), want: ints_new(16), at: ints_new(16), out: ints_new(16), cert: ints_new(16),
                     work: ints_new(16), roots: 0, group: 0, spent: 0, stale: false, step: ints_new(16), from: ints_new(16), known: ints_new(16) }
}

fn pvloops_reset(mut l: PvLoops) {
    l.eh.n = 0 ; l.en.n = 0 ; l.entry.n = 0 ; l.newest.n = 0 ; l.count.n = 0 ; l.auto.n = 0
    l.next.n = 0 ; l.dead.n = 0 ; l.stamp.n = 0 ; l.proof.n = 0 ; l.on.n = 0 ; l.by.n = 0 ; l.older.n = 0
    l.guess.n = 0 ; l.want.n = 0 ; l.at.n = 0 ; l.out.n = 0 ; l.cert.n = 0 ; l.work.n = 0
    l.group = 0
    // number 0 means "none"
    ints_push(l.eh, 0)
    ints_push(l.en, 0)
    lu_head(l)
    lu_cand(l, 0)
    ints_push(l.on, 0)
    ints_push(l.by, 0)
    ints_push(l.older, 0)
}

fn lu_head(mut l: PvLoops) {
    ints_push(l.entry, 0)
    ints_push(l.newest, 0)
    ints_push(l.count, 0)
    ints_push(l.auto, 0)
}

fn lu_cand(mut l: PvLoops, before: int) -> int {
    ints_push(l.dead, 0)
    ints_push(l.stamp, 0)
    ints_push(l.proof, 0)
    return ints_push(l.next, before)
}

// ---- what the caller records -------------------------------------------------------------------------
fn pv_loop(mut p: Prover) -> int {
    let l = head_new(p.fc.hd, tm_fresh(p, X_IDX(), 0, 0, 0, 0))
    lu_head(p.lp)
    return l
}

fn pv_vars(mut p: Prover, l: int, vars: Ints) { head_vars(p.fc.hd, l, vars) }

// Unknown u is older than loop l; l = 0: older than every loop
fn pv_born(mut p: Prover, u: int, l: int) {
    while p.fc.hd.born.n <= u { ints_push(p.fc.hd.born, 0) }
    p.fc.hd.born.d[u] = if l <= 0 { 1 } else { p.fc.hd.age.d[l] }
}

fn pv_edge(mut p: Prover, l: int, next: Ints) -> int {
    let e = head_edge(p.fc.hd, l, p.fc.here, next)
    if e == 0 { return 0 - 1 }
    mut n = 0
    mut q = p.fc.hd.after.d[e]
    if q != 0 { n = p.lp.en.d[q] + 1 }
    if n == 0 { p.lp.entry.d[l] = e }
    ints_push(p.lp.eh, l)
    ints_push(p.lp.en, n)
    return n
}

fn pv_head(mut p: Prover, l: int, guard: int) { fc_push(p, 0 - l, p.fc.here, if guard == p.yes { 0 } else { guard }) }

// A candidate: its number, 0 = refused
fn lu_offer(mut p: Prover, l: int, f: int) -> int {
    if f == 0 || f == p.yes { return 0 }
    mut c = p.lp.newest.d[l]
    while c != 0 {
        if p.fc.hd.cf.d[c] == f { return c }
        c = p.lp.next.d[c]
    }
    c = head_guess(p.fc.hd, p.t, l, f)
    if c == 0 { return 0 }
    p.lp.newest.d[l] = lu_cand(p.lp, p.lp.newest.d[l])
    p.lp.count.d[l] += 1
    fa_unload(p, 0)                                               // heads that are loaded do not know it yet
    return c
}

fn pv_guess(mut p: Prover, l: int, f: int) -> int { return ints_push(p.lp.guess, lu_offer(p, l, f)) }
fn pv_templates(mut p: Prover, l: int) { p.lp.auto.d[l] = 1 }

fn pv_want(mut p: Prover, f: int) -> int {
    ints_push(p.lp.at, pv_here(p))
    ints_push(p.lp.out, 0)
    ints_push(p.lp.cert, 0)
    return ints_push(p.lp.want, f)
}

// ---- candidates among the facts ------------------------------------------------------------------------
fn lu_enter(mut p: Prover, f: int) {
    let l = 0 - p.fc.tr.f.d[f]
    let guard = p.fc.tr.guard.d[f]
    if guard == p.no { return }
    mut c = p.lp.newest.d[l]
    while c != 0 {
        if p.lp.dead.d[c] == 0 { fa_node(p, f, p.fc.hd.cf.d[c], guard, c) }
        c = p.lp.next.d[c]
    }
}

fn lu_kill(mut p: Prover, c: int, edge: int) {
    if p.lp.dead.d[c] != 0 { return }
    p.lp.dead.d[c] = edge
    mut i = 0
    while i < p.it.kind.n {
        if p.it.cand.d[i] == c { p.it.live.d[i] = 2 }
        i += 1
    }
}

// The last question was refuted on this edge: all candidates of the loop that its values break
fn lu_sweep(mut p: Prover, edge: int) {
    p.b.head = p.lp.eh.d[edge]
    mut c = p.lp.newest.d[p.b.head]
    while c != 0 {
        if p.lp.dead.d[c] == 0 && p.fc.hd.ok.d[c] == 0 {
            mv_begin(p, 2000)
            p.m.edge = edge
            let t = mv_true(p, p.fc.hd.cf.d[c])
            p.lp.spent += (2000 - p.m.fuel) >> 4
            if t == 0 && !p.m.bad && !p.w.bad { lu_kill(p, c, edge) }
        }
        c = p.lp.next.d[c]
    }
    p.m.edge = 0
}

// ---- proofs of candidates --------------------------------------------------------------------------------
// The certificate that proves candidate c on this edge and uses no dead candidate, 0 = none
fn lu_proof(p: Prover, c: int, edge: int) -> int {
    mut q = p.lp.proof.d[c]
    while q != 0 {
        if p.lp.on.d[q] == edge {
            let by = p.lp.by.d[q]
            mut i = p.ce.uat.d[by]
            let to = pc_end(p.ce.uat, by, p.ce.used.n)
            while i < to {
                if p.lp.dead.d[p.ce.cands.d[i]] != 0 { break }
                i += 1
            }
            if i == to { return by }
        }
        q = p.lp.older.d[q]
    }
    return 0
}

// Notes the candidates that a certificate uses and that are not invariants yet
fn lu_need(mut p: Prover, cert: int) {
    mut i = p.ce.uat.d[cert]
    let to = pc_end(p.ce.uat, cert, p.ce.used.n)
    while i < to {
        let c = p.ce.cands.d[i]
        if c != 0 { lu_join(p, c) }
        i += 1
    }
}

fn lu_join(mut p: Prover, c: int) {
    if p.fc.hd.ok.d[c] == 1 || p.lp.stamp.d[c] == p.lp.group { return }
    p.lp.stamp.d[c] = p.lp.group
    ints_push(p.lp.work, c)
}

// The edge that has to be proved next, the entry first; 0 = all are proved
fn lu_missing(p: Prover, c: int) -> int {
    mut e = p.fc.hd.first.d[p.fc.hd.cl.d[c]]
    mut last = 0
    while e != 0 {
        if lu_proof(p, c, e) == 0 { last = e }
        e = p.fc.hd.after.d[e]
    }
    return last
}

fn lu_try(mut p: Prover, c: int, edge: int, steps: int) -> bool {
    p.fc.here = p.fc.hd.place.d[edge]
    let r = aq_ask(p, p.fc.hd.cf.d[c], steps, edge)
    p.lp.spent += p.spent
    if r == PV_PROVED() {
        ints_push(p.lp.on, edge)
        ints_push(p.lp.older, p.lp.proof.d[c])
        p.lp.proof.d[c] = ints_push(p.lp.by, p.cert)
        return true
    }
    if r == PV_REFUTED() { lu_sweep(p, edge) }
    // When the steps are used up nothing is known about it: the next question may have more of them
    if r != PV_BUDGET() { lu_kill(p, c, edge) }
    return false
}

// Proves all candidates that a certificate needs. False: one of them is wrong, or the steps are used up
fn lu_settle(mut p: Prover, cert: int, steps: int) -> bool {
    p.lp.group += 1
    p.lp.work.n = 0
    p.lp.spent = 0
    lu_need(p, cert)
    return lu_group(p, steps)
}

fn lu_group(mut p: Prover, steps: int) -> bool {
    let roots = p.lp.work.n
    while true {
        p.lp.stale = false
        if lu_round(p, roots, steps) { return true }
        if !p.lp.stale { return false }
        // now without the proof that was refused
        lu_again(p, roots)
    }
    return false
}

// Only what was asked for is in the group
fn lu_again(mut p: Prover, roots: int) {
    p.lp.group += 1
    p.lp.work.n = roots
    mut i = 0
    while i < roots {
        p.lp.stamp.d[p.lp.work.d[i]] = p.lp.group
        i += 1
    }
}

fn lu_round(mut p: Prover, roots: int, steps: int) -> bool {
    let here = p.fc.here
    mut fine = true
    mut i = 0
    while i < p.lp.work.n && fine {
        let c = p.lp.work.d[i]
        let e = lu_missing(p, c)
        if e == 0 {
            mut q = p.fc.hd.first.d[p.fc.hd.cl.d[c]]
            while q != 0 {
                lu_need(p, lu_proof(p, c, q))
                q = p.fc.hd.after.d[q]
            }
            i += 1
        } else {
            if p.lp.spent > steps { fine = false } else {
                let proved = lu_try(p, c, e, max2(steps - p.lp.spent, 1))
                if !proved && p.lp.dead.d[c] == 0 { fine = false }
                if !proved && fine {
                    // go on without what died; when it was asked for, there is no way
                    i = 0
                    while i < roots {
                        if p.lp.dead.d[p.lp.work.d[i]] != 0 { fine = false }
                        i += 1
                    }
                    lu_again(p, roots)
                    i = 0
                }
            }
        }
    }
    p.fc.here = here
    if !fine { return false }
    return lu_accept(p)
}

// The checker goes through all proofs of the group; then they are invariants
fn lu_accept(mut p: Prover) -> bool {
    mut i = 0
    while i < p.lp.work.n {
        heads_join(p.fc.hd, p.lp.work.d[i])
        i += 1
    }
    i = 0
    while i < p.lp.work.n {
        let c = p.lp.work.d[i]
        while p.fc.hd.todo.d[c] != 0 {
            let e = p.fc.hd.todo.d[c]
            let by = lu_proof(p, c, e)
            pc_load(p, by)
            if !heads_step(p.ct, p.t, p.fc.tr, p.fc.hd, c) {
                if pa_drop(p, by) {
                    lu_drop(p, c, by)
                    p.lp.stale = true
                } else {
                    p.ce.refused += 1
                    lu_kill(p, c, e)
                }
                break
            }
        }
        i += 1
    }
    if !heads_close(p.fc.hd) { return false }
    i = 0
    while i < p.lp.work.n && p.ce.past.on {
        mut e = p.fc.hd.first.d[p.fc.hd.cl.d[p.lp.work.d[i]]]
        while e != 0 {
            pa_note(p, lu_proof(p, p.lp.work.d[i], e), e)
            e = p.fc.hd.after.d[e]
        }
        i += 1
    }
    return true
}

// Takes one proof of a candidate away
fn lu_drop(mut p: Prover, c: int, by: int) {
    mut q = p.lp.proof.d[c]
    while q != 0 {
        if p.lp.by.d[q] == by { p.lp.on.d[q] = 0 }
        q = p.lp.older.d[q]
    }
}

// ---- answers --------------------------------------------------------------------------------------------------
fn pv_solve(mut p: Prover, l: int, steps: int) {
    let here = p.fc.here
    mut left = steps
    mut i = 0
    while i < p.lp.guess.n {
        let c = p.lp.guess.d[i]
        if c != 0 { if p.fc.hd.cl.d[c] >= l && p.fc.hd.ok.d[c] == 0 && p.lp.dead.d[c] == 0 { left -= lu_guess(p, c, max2(left, 100)) } }
        i += 1
    }
    i = 0
    while i < p.lp.want.n {
        if p.lp.out.d[i] == 0 {
            p.fc.here = p.lp.at.d[i]
            lu_answer(p, i, max2(left, 100))
            left -= p.spent
        }
        i += 1
    }
    p.fc.here = here
}

// Is a formula of the author an invariant? Templates may be needed for it. Returns the steps
fn lu_guess(mut p: Prover, c: int, steps: int) -> int {
    let l = p.fc.hd.cl.d[c]
    let e = p.lp.entry.d[l]
    if e != 0 { p.fc.here = p.fc.hd.place.d[e] }
    if p.ce.past.on {
        // the proofs of an earlier build need no templates
        p.ce.past.only = true
        let fine = lu_one(p, c, steps)
        p.ce.past.only = false
        if fine { return p.lp.spent }
    }
    lu_make(p, l)
    lu_make_above(p)
    lu_one(p, c, steps)
    return p.lp.spent
}

fn lu_one(mut p: Prover, c: int, steps: int) -> bool {
    p.lp.group += 1
    p.lp.work.n = 0
    p.lp.spent = 0
    lu_join(p, c)
    return lu_group(p, steps)
}

fn lu_answer(mut p: Prover, w: int, steps: int) {
    // most goals need no invariant; templates are made when one does
    mut r = pv_ask(p, p.lp.want.d[w], min2(steps, 400))
    let spent = p.spent
    if r != PV_PROVED() {
        if lu_make_above(p) || r == PV_BUDGET() {
            r = pv_ask(p, p.lp.want.d[w], max2(steps - spent, 100))
            p.spent += spent
        }
    }
    p.lp.out.d[w] = r
    p.lp.cert.d[w] = if r == PV_PROVED() { p.cert } else { 0 }
}

fn pv_got(mut p: Prover, w: int) -> int {
    if p.lp.out.d[w] == 0 {
        let here = p.fc.here
        p.fc.here = p.lp.at.d[w]
        lu_answer(p, w, 4000)
        p.fc.here = here
    }
    return p.lp.out.d[w]
}
fn pv_got_cert(p: Prover, w: int) -> int { return p.lp.cert.d[w] }

// -1 = an invariant, otherwise the number of the edge that breaks it; 0 also when it was refused or the steps were used up
fn pv_dead(p: Prover, g: int) -> int {
    let c = p.lp.guess.d[g]
    if c == 0 { return 0 }
    if p.lp.dead.d[c] != 0 { return p.lp.en.d[p.lp.dead.d[c]] }
    return if p.fc.hd.ok.d[c] == 1 { 0 - 1 } else { 0 }
}

fn pv_alive(p: Prover, l: int, mut out: Ints) {
    mut c = p.lp.newest.d[l]
    while c != 0 {
        if p.fc.hd.ok.d[c] == 1 { ints_push(out, p.fc.hd.cf.d[c]) }
        c = p.lp.next.d[c]
    }
}

// ---- templates ------------------------------------------------------------------------------------------------
// For every number that the loop changes the step on each way back is known as a sum. Its sign gives the direction, two of them
// give an order or an equation, conditions of the loop carried over one step give the limits

fn LU_MOST() -> int { return 40 }

// Templates for all heads on the way from here to the root
fn lu_make_above(mut p: Prover) -> bool {
    let here = p.fc.here
    mut f = here
    mut any = false
    while f != 0 {
        if p.fc.tr.f.d[f] < 0 { if lu_make(p, 0 - p.fc.tr.f.d[f]) { any = true } }
        f = p.fc.tr.up.d[f]
    }
    p.fc.here = here
    return any
}

fn lu_make(mut p: Prover, l: int) -> bool {
    if p.lp.auto.d[l] != 1 || p.lp.entry.d[l] == 0 { return false }
    p.lp.auto.d[l] = 2
    lu_revive(p, l)
    let before = p.lp.count.d[l]
    let here = p.fc.here
    // steps of this loop may depend on the loops inside
    mut e = p.fc.hd.first.d[l]
    while e != p.lp.entry.d[l] {
        lu_make_inside(p, l, p.fc.hd.place.d[e])
        e = p.fc.hd.after.d[e]
    }
    lu_steps(p, l)
    lu_rows(p, l)
    lu_alone(p, l)
    lu_rests(p, l)
    lu_equal(p, l)
    lu_pairs(p, l)
    lu_sums(p, l)
    lu_keep(p)
    // and proofs on the edges need the invariants of the loops before
    e = p.fc.hd.first.d[l]
    while e != 0 {
        p.fc.here = p.fc.hd.place.d[e]
        lu_make_above(p)
        e = p.fc.hd.after.d[e]
    }
    p.fc.here = here
    return p.lp.count.d[l] > before
}

// A goal behind loops was not proved: what it says becomes a candidate of the heads above this place, and templates are made where there are
// none yet. False: there is nothing new
fn pv_hint(mut p: Prover, goal: int) -> bool {
    let here = p.fc.here
    mut any = false
    mut f = here
    while f != 0 {
        if p.fc.tr.f.d[f] < 0 {
            let l = 0 - p.fc.tr.f.d[f]
            if lu_make(p, l) { any = true }
            if p.lp.auto.d[l] == 2 {
                let before = p.lp.count.d[l]
                lu_steps(p, l)
                lu_form(p, l, p.nd.val.d[goal], 0, true)
                lu_keep(p)
                if p.lp.count.d[l] > before { any = true }
            }
        }
        f = p.fc.tr.up.d[f]
    }
    p.fc.here = here
    return any
}

// What was refuted before there were templates may hold together with them
fn lu_revive(mut p: Prover, l: int) {
    mut c = p.lp.newest.d[l]
    while c != 0 {
        p.lp.dead.d[c] = 0
        c = p.lp.next.d[c]
    }
    fa_unload(p, 0)
}

// Templates for the heads between a place and the head of loop l
fn lu_make_inside(mut p: Prover, l: int, place: int) {
    mut f = place
    while f != 0 && p.fc.tr.f.d[f] != 0 - l {
        if p.fc.tr.f.d[f] < 0 { lu_make(p, 0 - p.fc.tr.f.d[f]) }
        f = p.fc.tr.up.d[f]
    }
}

// Numbers in the sums that were made for templates stay
fn lu_keep(mut p: Prover) {
    if p.w.h.n > p.w.base { p.w.base = p.w.h.n }
    va_begin(p)
}

// Is s >= 0 at a place? Only to choose templates: the proof is not kept
fn lu_holds(mut p: Prover, s: int, place: int) -> bool {
    lu_keep(p)
    let f = lu_formula(p, s)
    lu_keep(p)
    if f == 0 { return false }
    let certs = p.ce.goal.n
    p.fc.here = place
    let r = aq_ask(p, f, 200, 0)
    p.lp.spent += p.spent
    pc_forget(p, certs)
    return r == PV_PROVED()
}

fn lu_add(mut p: Prover, l: int, f: int) {
    if p.lp.count.d[l] >= LU_MOST() || f == 0 { return }
    let v = p.nd.val.d[f]
    mut c = p.lp.newest.d[l]
    while c != 0 {
        if p.nd.val.d[p.fc.hd.cf.d[c]] == v { return }
        c = p.lp.next.d[c]
    }
    lu_offer(p, l, f)
}

fn lu_var(p: Prover, l: int, j: int) -> int { return p.fc.hd.vars.d[p.fc.hd.vat.d[l] + j] }
fn lu_start(p: Prover, l: int, j: int) -> int { return p.fc.hd.next.d[p.fc.hd.nat.d[p.lp.entry.d[l]] + j] }

// p.lp.step: for each way back and each unknown the sum "new value - old value"; 0 = not a number
fn lu_steps(mut p: Prover, l: int) {
    p.lp.step.n = 0
    p.lp.from.n = 0
    p.lp.known.n = 0
    let n = p.fc.hd.vn.d[l]
    mut e = p.fc.hd.first.d[l]
    while e != p.lp.entry.d[l] {
        mut j = 0
        while j < n {
            let x = lu_var(p, l, j)
            let v = p.nd.val.d[p.fc.hd.next.d[p.fc.hd.nat.d[e] + j]]
            mut d = 0
            va_begin(p)
            if p.t.k.d[x] == X_VAR() && v != 0 { d = lc_lin(p, v, 1, p.nd.val.d[x], 0 - 1, 0) }
            ints_push(p.lp.step, if p.w.bad { 0 } else { d })
            ints_push(p.lp.from, p.fc.hd.place.d[e])
            j += 1
        }
        e = p.fc.hd.after.d[e]
    }
    lu_keep(p)
    mut j = 0
    while j < n {
        ints_push(p.lp.known, if p.t.k.d[lu_var(p, l, j)] == X_VAR() { lu_way(p, l, j, 1, j, 0) } else { 4 })
        j += 1
    }
}

// Direction of a * x_j + b * x_k over all ways back: 1 = never falls, 2 = never rises, 3 = stays, 0 = unknown
fn lu_way(mut p: Prover, l: int, j: int, a: int, k: int, b: int) -> int {
    let n = p.fc.hd.vn.d[l]
    mut way = 3
    mut at = 0
    while at < p.lp.step.n && way != 0 {
        let x = p.lp.step.d[at + j]
        let y = p.lp.step.d[at + k]
        va_begin(p)
        let s = lc_lin(p, x, a, y, b, 0)
        way = if x == 0 || y == 0 || s == 0 { 0 } else { way & lu_sign(p, s, p.lp.from.d[at], way) }
        at += n
    }
    return way
}

// Sign of a step: from the limits of the types, else asked from the facts on this way; way = what is still of interest
fn lu_sign(mut p: Prover, s: int, place: int, way: int) -> int {
    if lc_is_const(p, s) {
        let k = nu_sign(p.w, p.s.k.d[s])
        return if k == 0 { 3 } else { if k > 0 { 1 } else { 2 } }
    }
    let lo = lu_limit(p, s, true)
    if !p.m.bad { if nu_sign(p.w, lo) >= 0 { return 1 } }
    let hi = lu_limit(p, s, false)
    if !p.m.bad { if nu_sign(p.w, hi) <= 0 { return 2 } }
    if (way & 1) == 1 { if lu_holds(p, s, place) { return 1 } }
    if (way & 2) == 2 { if lu_holds(p, lc_lin(p, s, 0 - 1, 1, 0, 0), place) { return 2 } }
    return 0
}

// Lowest or highest value of a sum; p.m.bad = none. A condition or a minimum in it is taken apart first, because its values
// share numbers with the rest: the step of `n = if c { n + 1 } else { n }` lies between 0 and 1
fn lu_limit(mut p: Prover, s: int, low: bool) -> int { return lu_limit_at(p, s, low, 0) }

fn lu_limit_at(mut p: Prover, s: int, low: bool, deep: int) -> int {
    mut j = 0
    while j < p.s.n.d[s] && deep < 5 {
        let a = p.s.atom.d[p.s.at.d[s] + j]
        let c = p.s.coef.d[p.s.at.d[s] + j]
        let k = p.a.k.d[a]
        if (k == PK_IF() || k == PK_MIN()) && p.a.env.d[a] == 0 {
            let rest = lc_lin(p, s, 1, p.nd.val.d[p.a.node.d[a]], nu_neg(p.w, c), 0)
            let one = lu_limit_at(p, lc_lin(p, rest, 1, if k == PK_IF() { p.a.y.d[a] } else { p.a.x.d[a] }, c, 0), low, deep + 1)
            let bad = p.m.bad
            let two = lu_limit_at(p, lc_lin(p, rest, 1, if k == PK_IF() { p.a.z.d[a] } else { p.a.y.d[a] }, c, 0), low, deep + 1)
            // of a minimum the smaller one counts, with a minus the greater one
            let least = k == PK_MIN() && nu_sign(p.w, c) > 0
            let most = k == PK_MIN() && !least
            if (least && !low) || (most && low) {
                if p.m.bad { p.m.bad = bad ; return one }
                if bad { return two }
            }
            p.m.bad = p.m.bad || bad
            if p.m.bad { return 0 }
            return if nu_less(p.w, one, two) == (if k == PK_IF() { low } else { least }) { one } else { two }
        }
        j += 1
    }
    return lu_limit_plain(p, s, low)
}

fn lu_limit_plain(mut p: Prover, s: int, low: bool) -> int {
    mut v = p.s.k.d[s]
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    p.m.bad = false
    while i < to {
        let a = p.s.atom.d[i]
        let c = p.s.coef.d[i]
        let side = if nu_sign(p.w, c) > 0 { low } else { !low }
        mut x = 0
        if p.a.k.d[a] == PK_MUL() {
            // a product of two numbers that are not negative
            let y = li_low(p, p.a.node.d[p.a.x.d[a]], 0)
            let one = !p.m.bad && nu_sign(p.w, y) >= 0
            let z = li_low(p, p.a.node.d[p.a.y.d[a]], 0)
            p.m.bad = p.m.bad || !one || nu_sign(p.w, z) < 0 || !side || p.a.z.d[a] != 0
        } else { x = if p.a.env.d[a] != 0 { li_none(p) } else { li_side(p, p.a.node.d[a], 0, side) } }
        if p.m.bad { return 0 }
        v = nu_add(p.w, v, nu_mul(p.w, c, x))
        i += 1
    }
    if p.w.bad { p.m.bad = true }
    return v
}

// Directions: x >= x0, x <= x0, x == x0, 0 <= x, x % g == x0 % g
fn lu_alone(mut p: Prover, l: int) {
    mut j = 0
    while j < p.fc.hd.vn.d[l] {
        let way = p.lp.known.d[j]
        if way < 4 {
            let x = lu_var(p, l, j)
            let from = lu_start(p, l, j)
            if way == 3 { lu_add(p, l, f_eq(p, x, from)) }
            if way < 2 { lu_add(p, l, f_le(p, from, x)) }
            if (way & 1) == 0 { lu_add(p, l, f_le(p, x, from)) }
            if way != 3 && !t_ge0(p, x, 0) && !t_is_int(p, from) { lu_add(p, l, f_le(p, t_int(p, 0), x)) }
            let g = lu_common(p, l, j)
            if g > 1 {
                let m = t_int(p, g)
                lu_add(p, l, f_eq(p, t_mod(p, x, m), t_mod(p, from, m)))
            }
        }
        j += 1
    }
}

// An unknown that gets the rest of a division stays below the divisor
fn lu_rests(mut p: Prover, l: int) {
    mut e = p.fc.hd.first.d[l]
    while e != p.lp.entry.d[l] {
        mut j = 0
        while j < p.fc.hd.vn.d[l] {
            let x = lu_var(p, l, j)
            if p.t.k.d[x] == X_VAR() && p.lp.known.d[j] == 0 {
                va_begin(p)
                lu_rest(p, l, x, p.nd.val.d[p.fc.hd.next.d[p.fc.hd.nat.d[e] + j]], 0)
            }
            j += 1
        }
        e = p.fc.hd.after.d[e]
    }
}

// Divisors in the sum s that do not change in the loop
fn lu_rest(mut p: Prover, l: int, x: int, s: int, deep: int) {
    if s == 0 || deep > 4 { return }
    mut i = 0
    while i < p.s.n.d[s] {
        lu_rest_atom(p, l, x, p.s.atom.d[p.s.at.d[s] + i], deep)
        i += 1
    }
}

fn lu_rest_atom(mut p: Prover, l: int, x: int, a: int, deep: int) {
    let k = p.a.k.d[a]
    if k == PK_MUL() {
        lu_rest_atom(p, l, x, p.a.x.d[a], deep)
        lu_rest_atom(p, l, x, p.a.y.d[a], deep)
    }
    if k == PK_IF() {
        lu_rest(p, l, x, p.a.y.d[a], deep + 1)
        lu_rest(p, l, x, p.a.z.d[a], deep + 1)
    }
    if k != PK_DIV() { return }
    let y = p.a.y.d[a]
    mut i = 0
    while i < p.s.n.d[y] {
        if lu_which(p, l, p.s.atom.d[p.s.at.d[y] + i]) != 1000000 { return }
        i += 1
    }
    let m = lu_term(p, y)
    lu_add(p, l, f_lt(p, x, m))
    lu_add(p, l, f_lt(p, t_neg(p, m), x))
}

// Common divisor of all steps of an unknown, 0 = none
fn lu_common(mut p: Prover, l: int, j: int) -> int {
    mut g = 0
    mut at = j
    while at < p.lp.step.n {
        let s = p.lp.step.d[at]
        if !lc_is_const(p, s) { return 0 }
        g = nu_gcd(p.w, g, p.s.k.d[s])
        at += p.fc.hd.vn.d[l]
    }
    return if nu_small(g) { g } else { 0 }
}

// Two unknowns whose difference or sum never falls, or never rises
fn lu_pairs(mut p: Prover, l: int) {
    let n = p.fc.hd.vn.d[l]
    mut j = 0
    while j < n {
        mut k = j + 1
        while k < n && p.lp.known.d[j] < 3 {
            let one = p.lp.known.d[j]
            let two = p.lp.known.d[k]
            if two < 3 {
                let x = lu_var(p, l, j)
                let y = lu_var(p, l, k)
                let a = lu_start(p, l, j)
                let b = lu_start(p, l, k)
                if one == two || one == 0 || two == 0 {
                    let d = lu_way(p, l, j, 1, k, 0 - 1)
                    if d == 1 { lu_add(p, l, lu_order(p, y, a, x, b)) }          // y - b <= x - a
                    if d == 2 { lu_add(p, l, lu_order(p, x, b, y, a)) }
                }
                if one != two || one == 0 {
                    let s = lu_way(p, l, j, 1, k, 1)
                    if s == 1 { lu_add(p, l, lu_order(p, a, b, x, y)) }          // a + b <= x + y
                    if s == 2 { lu_add(p, l, lu_order(p, x, y, a, b)) }
                }
            }
            k += 1
        }
        j += 1
    }
}

fn lu_order(mut p: Prover, a: int, b: int, c: int, d: int) -> int {
    let left = t_add(p, a, b)
    return f_le(p, left, t_add(p, c, d))
}

// Unknowns with constant steps: every relation that all ways back keep
fn lu_equal(mut p: Prover, l: int) {
    let n = p.fc.hd.vn.d[l]
    mut m = i64_buf(8 * 8)
    mut col = ints_new(8)
    mut row = 0
    mut j = 0
    while j < n && col.n < 8 {
        mut ok = p.lp.known.d[j] < 3
        mut at = j
        while at < p.lp.step.n && ok {
            if !lc_is_const(p, p.lp.step.d[at]) { ok = false } else { if nu_size(p.s.k.d[p.lp.step.d[at]]) > 65536 { ok = false } }
            at += n
        }
        if ok { ints_push(col, j) }
        j += 1
    }
    if col.n < 2 || p.lp.step.n / n > 64 { return }
    // rows of the steps, brought to the form of steps with one pivot each
    mut pivot = ints_new(8)
    mut e = 0
    while e < p.lp.step.n && row < 8 {
        j = 0
        while j < col.n {
            m[row * 8 + j] = p.s.k.d[p.lp.step.d[e + col.d[j]]]
            j += 1
        }
        row = lu_reduce(m, pivot, row, col.n)
        e += n
    }
    if row >= col.n { return }
    j = 0
    while j < col.n {
        if !lu_in(pivot, j) { lu_relation(p, l, m, col, pivot, j) }
        j += 1
    }
}

fn lu_in(v: Ints, x: int) -> bool {
    mut i = 0
    while i < v.n {
        if v.d[i] == x { return true }
        i += 1
    }
    return false
}

// Row r of the matrix without the pivots of the rows before, and these without its own pivot; returns the number of rows
fn lu_reduce(mut m: i64_buf, mut pivot: Ints, r: int, n: int) -> int {
    mut i = 0
    while i < r {
        lu_clear(m, r, i, pivot.d[i], n)
        i += 1
    }
    mut c = 0
    while c < n {
        if m[r * 8 + c] != 0 { break }
        c += 1
    }
    if c == n { return r }
    i = 0
    while i < r {
        lu_clear(m, i, r, c, n)
        i += 1
    }
    ints_push(pivot, c)
    return r + 1
}

// row r = row r * a - row q * b, so that column c becomes 0; divided by the common divisor
fn lu_clear(mut m: i64_buf, r: int, q: int, c: int, n: int) {
    let a = m[q * 8 + c]
    let b = m[r * 8 + c]
    if b == 0 { return }
    mut g = 0
    mut i = 0
    while i < n {
        let v = m[r * 8 + i] * a - m[q * 8 + i] * b
        m[r * 8 + i] = v
        g = lu_gcd(g, v)
        i += 1
    }
    i = 0
    while i < n && g > 1 {
        m[r * 8 + i] = m[r * 8 + i] / g
        i += 1
    }
}

fn lu_gcd(a: int, b: int) -> int {
    mut x = if a < 0 { 0 - a } else { a }
    mut y = if b < 0 { 0 - b } else { b }
    while y != 0 {
        let t = x % y
        x = y
        y = t
    }
    return x
}

// The relation in which the free column f has the weight w and each pivot column what follows
fn lu_relation(mut p: Prover, l: int, m: i64_buf, col: Ints, pivot: Ints, f: int) {
    mut w = 1
    mut i = 0
    while i < pivot.n {
        let a = m[i * 8 + pivot.d[i]]
        if m[i * 8 + f] != 0 { w = w / lu_gcd(w, a) * (if a < 0 { 0 - a } else { a }) }
        if w > 1048576 { return }
        i += 1
    }
    // sum of the terms with positive weights on the left, the others on the right; starts the other way round
    let zero = t_int(p, 0)
    mut left = zero
    mut right = zero
    i = 0 - 1
    while i < pivot.n {
        let c = if i < 0 { f } else { pivot.d[i] }
        let k = if i < 0 { w } else { 0 - m[i * 8 + f] * (w / m[i * 8 + c]) }
        let x = lu_var(p, l, col.d[c])
        let from = lu_start(p, l, col.d[c])
        if k > 0 {
            left = t_add(p, left, t_mul(p, t_int(p, k), x))
            right = t_add(p, right, t_mul(p, t_int(p, k), from))
        }
        if k < 0 {
            left = t_add(p, left, t_mul(p, t_int(p, 0 - k), from))
            right = t_add(p, right, t_mul(p, t_int(p, 0 - k), x))
        }
        i += 1
    }
    lu_add(p, l, f_eq(p, left, right))
}

// A total whose steps have limits, against a counter with constant steps: x - x0 <= r * (y - y0)
fn lu_sums(mut p: Prover, l: int) {
    let n = p.fc.hd.vn.d[l]
    mut j = 0
    while j < n {
        mut k = 0
        while k < n {
            if j != k && p.lp.known.d[j] < 3 && p.lp.known.d[k] == 1 {
                lu_product(p, l, j, k)
                let hi = lu_ratio(p, l, j, k, false)
                if hi != 0 { lu_add(p, l, lu_line(p, l, j, k, hi, true)) }
                let lo = lu_ratio(p, l, j, k, true)
                if lo != 0 { lu_add(p, l, lu_line(p, l, j, k, lo, false)) }
            }
            k += 1
        }
        j += 1
    }
}

// y counts in equal steps c, x in equal steps s that do not change in the loop: c * (x - x0) == s * (y - y0)
fn lu_product(mut p: Prover, l: int, j: int, k: int) {
    let s = p.lp.step.d[j]
    let c = p.lp.step.d[k]
    if s == 0 || lc_is_const(p, s) || !lc_is_const(p, c) || p.s.n.d[s] > 3 { return }
    mut at = p.fc.hd.vn.d[l]
    while at < p.lp.step.n {
        if p.lp.step.d[at + j] != s || p.lp.step.d[at + k] != c { return }
        at += p.fc.hd.vn.d[l]
    }
    at = p.s.at.d[s]
    let to = at + p.s.n.d[s]
    while at < to {
        if lu_which(p, l, p.s.atom.d[at]) != 1000000 { return }
        at += 1
    }
    let left = t_add(p, t_mul(p, t_num(p, p.s.k.d[c]), lu_var(p, l, j)), t_mul(p, lu_term(p, s), lu_start(p, l, k)))
    let right = t_add(p, t_mul(p, t_num(p, p.s.k.d[c]), lu_start(p, l, j)), t_mul(p, lu_term(p, s), lu_var(p, l, k)))
    lu_add(p, l, f_eq(p, left, right))
}

// Smallest r with step of x <= r * step of y on all ways back (low: the largest with >=); 0 = none, or not interesting
fn lu_ratio(mut p: Prover, l: int, j: int, k: int, low: bool) -> int {
    mut best = 0
    mut first = true
    mut plain = true
    mut at = 0
    while at < p.lp.step.n {
        let x = p.lp.step.d[at + j]
        let y = p.lp.step.d[at + k]
        if x == 0 { return 0 }
        mut c = p.s.k.d[y]
        va_begin(p)
        if !lc_is_const(p, x) { plain = false }
        let v = lu_limit(p, x, low)
        if p.m.bad { return 0 }
        if !lc_is_const(p, y) {
            // at least one for each round
            if low { return 0 }
            plain = false
            c = 1
            if !lu_holds(p, lc_lin(p, y, 1, 1, 0, 0 - 1), p.lp.from.d[at]) { return 0 }
        }
        if nu_sign(p.w, c) <= 0 { return 0 }
        let r = if low { nu_div(p.w, v, c) } else { nu_neg(p.w, nu_div(p.w, nu_neg(p.w, v), c)) }
        if first || (low && nu_less(p.w, r, best)) || (!low && nu_less(p.w, best, r)) { best = r }
        first = false
        at += p.fc.hd.vn.d[l]
    }
    if plain || first { return 0 }                                  // constant steps: relations and pairs say more
    lu_keep(p)
    return if nu_small(best) { best } else { if p.w.h.d[best - (1 << 62)] < 16 { best } else { 0 } }
}

fn lu_line(mut p: Prover, l: int, j: int, k: int, r: int, upper: bool) -> int {
    let way = t_mul(p, t_num(p, r), t_sub(p, lu_var(p, l, k), lu_start(p, l, k)))
    let most = t_add(p, lu_start(p, l, j), way)
    return if upper { f_le(p, lu_var(p, l, j), most) } else { f_le(p, most, lu_var(p, l, j)) }
}

// ---- conditions -------------------------------------------------------------------------------------------------
// Comparisons on the way from the head to the ways back and to the goals: what held before a step holds after it, moved by the step
fn lu_rows(mut p: Prover, l: int) {
    mut e = p.fc.hd.first.d[l]
    while e != p.lp.entry.d[l] {
        p.fc.here = p.fc.hd.place.d[e]
        lu_facts(p, l)
        e = p.fc.hd.after.d[e]
    }
    mut w = 0
    while w < p.lp.want.n {
        if lu_below(p, l, p.lp.at.d[w]) { lu_form(p, l, p.nd.val.d[p.lp.want.d[w]], 0, true) }
        w += 1
    }
}

// Is a place below the head?
fn lu_below(p: Prover, l: int, place: int) -> bool {
    mut f = place
    while f != 0 {
        if p.fc.tr.f.d[f] == 0 - l { return true }
        f = p.fc.tr.up.d[f]
    }
    return false
}

fn lu_facts(mut p: Prover, l: int) {
    mut f = p.fc.here
    while f != 0 {
        let n = p.fc.tr.f.d[f]
        if n == 0 - l { return }
        if n > 0 { lu_form(p, l, p.nd.val.d[n], 0, false) }
        f = p.fc.tr.up.d[f]
    }
}

fn lu_form(mut p: Prover, l: int, f: int, deep: int, goal: bool) {
    let a = if f < 0 { 0 - f } else { f }
    let k = p.a.k.d[a]
    if f == 0 || deep > 6 { return }
    va_begin(p)
    if k == PK_BOTH() {
        lu_form(p, l, if f < 0 { 0 - p.a.x.d[a] } else { p.a.x.d[a] }, deep + 1, goal)
        lu_form(p, l, if f < 0 { 0 - p.a.y.d[a] } else { p.a.y.d[a] }, deep + 1, goal)
    }
    if k == PK_GE() { lu_row(p, l, if f > 0 { p.a.x.d[a] } else { lc_lin(p, p.a.x.d[a], 0 - 1, 1, 0, 0 - 1) }, goal) }
    if k == PK_EQ() {
        lu_row(p, l, p.a.x.d[a], goal)
        lu_row(p, l, lc_lin(p, p.a.x.d[a], 0 - 1, 1, 0, 0), goal)
    }
}

// The unknown n belongs to the head of a loop inside of l: its value when that loop began, as a sum; 0 = it does not
fn lu_entry(mut p: Prover, l: int, n: int) -> int {
    mut b = n
    if n < p.fc.hd.born.n { if p.fc.hd.born.d[n] != 0 { b = p.fc.hd.born.d[n] } }
    // the newest head that was there before n
    mut lo = l
    mut hi = p.fc.hd.age.n - 1
    while lo < hi {
        let mid = (lo + hi + 1) / 2
        if p.fc.hd.age.d[mid] < b { lo = mid } else { hi = mid - 1 }
    }
    if lo == l || p.lp.entry.d[lo] == 0 { return 0 }
    mut j = 0
    while j < p.fc.hd.vn.d[lo] {
        if lu_var(p, lo, j) == n { return p.nd.val.d[lu_start(p, lo, j)] }
        j += 1
    }
    return 0
}

// s with the unknowns of loops inside of l as they were when these loops began: what an inner loop asks for is asked for around it, too
fn lu_around(mut p: Prover, l: int, s: int) -> int {
    mut r = s
    mut left = 8
    mut i = 0
    while r != 0 && left > 0 && i < p.s.n.d[r] {
        let a = p.s.atom.d[p.s.at.d[r] + i]
        let c = p.s.coef.d[p.s.at.d[r] + i]
        mut v = if p.a.k.d[a] == PK_VAR() { lu_entry(p, l, p.a.node.d[a]) } else { 0 }
        // x * x <= n says x <= n, which is easier to keep
        if p.a.k.d[a] == PK_MUL() && nu_sign(p.w, c) < 0 { if p.a.x.d[a] == p.a.y.d[a] && p.a.z.d[a] == 0 { v = p.nd.val.d[p.a.node.d[p.a.x.d[a]]] } }
        if v == 0 { i += 1 } else {
            r = lc_lin(p, r, 1, lc_lin(p, v, 1, p.nd.val.d[p.a.node.d[a]], 0 - 1, 0), c, 0)
            left -= 1
            i = 0
        }
    }
    return r
}

// s0 >= 0 holds somewhere in a round, or is wanted there
fn lu_row(mut p: Prover, l: int, s0: int, goal: bool) {
    if s0 == 0 || p.w.bad { return }
    let s = lu_around(p, l, s0)
    if s == 0 || p.w.bad { return }
    mut own = false
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    if p.s.n.d[s] > 6 { return }
    while i < to {
        let j = lu_which(p, l, p.s.atom.d[i])
        if j < 0 { return }
        if j < 1000000 { own = true }
        i += 1
    }
    if !own { return }
    if goal { lu_add(p, l, lu_formula(p, s)) }
    let n = p.fc.hd.vn.d[l]
    mut at = 0
    while at < p.lp.step.n {
        va_begin(p)
        mut r = s
        i = p.s.at.d[s]
        while i < to && r != 0 {
            let j = lu_which(p, l, p.s.atom.d[i])
            if j < 1000000 {
                let d = p.lp.step.d[at + j]
                r = if d == 0 || !lc_is_const(p, d) { 0 } else { lc_lin(p, r, 1, 1, 0, nu_neg(p.w, nu_mul(p.w, p.s.coef.d[i], p.s.k.d[d]))) }
            }
            i += 1
        }
        if r == 0 { r = lc_lin(p, s, 1, 1, 0, 1) } else { if nu_less(p.w, p.s.k.d[r], p.s.k.d[s]) { r = s } }
        if r != 0 && !p.w.bad { lu_add(p, l, lu_formula(p, r)) }
        at += n
    }
}

// Number of the unknown of the head that an atom is; 1000000 = it does not change in the loop, -1 = something else
fn lu_which(mut p: Prover, l: int, a: int) -> int {
    let n = p.a.node.d[a]
    if p.a.k.d[a] == PK_VAR() {
        mut j = 0
        while j < p.fc.hd.vn.d[l] {
            if lu_var(p, l, j) == n { return j }
            j += 1
        }
    }
    if p.a.k.d[a] == PK_MUL() {
        if lu_which(p, l, p.a.x.d[a]) != 1000000 || lu_which(p, l, p.a.y.d[a]) != 1000000 || p.a.z.d[a] != 0 { return 0 - 1 }
        return 1000000
    }
    return if lu_old(p, l, n, 0) { 1000000 } else { 0 - 1 }
}

// Nothing in the node changes in the loop
fn lu_old(p: Prover, l: int, n: int, deep: int) -> bool {
    let k = p.t.k.d[n]
    let more = deep + 1
    if n <= 0 || deep > 12 { return false }
    if k == X_INT() || k == X_IDX() { return true }
    if k == X_VAR() || k == X_FUN() {
        if n < p.fc.hd.born.n { if p.fc.hd.born.d[n] != 0 { return p.fc.hd.born.d[n] <= p.fc.hd.age.d[l] } }
        return n < p.fc.hd.age.d[l]
    }
    if k >= X_ALL() { return false }
    if !lu_old(p, l, p.t.a.d[n], more) { return false }
    if k != X_NOT() && p.t.b.d[n] != 0 { if !lu_old(p, l, p.t.b.d[n], more) { return false } }
    if k >= X_IF() && k <= X_SET() { return lu_old(p, l, p.t.c.d[n], more) }
    return true
}

fn lu_atom(mut p: Prover, a: int) -> int {
    return if p.a.k.d[a] == PK_MUL() { t_mul(p, p.a.node.d[p.a.x.d[a]], p.a.node.d[p.a.y.d[a]]) } else { p.a.node.d[a] }
}

// A sum as a term
fn lu_term(mut p: Prover, s: int) -> int {
    mut v = t_num(p, p.s.k.d[s])
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        v = t_add(p, v, t_mul(p, t_num(p, p.s.coef.d[i]), lu_atom(p, p.s.atom.d[i])))
        i += 1
    }
    return v
}

// The sum s >= 0 as an order of two terms, 0 = it contains something that has no name
fn lu_formula(mut p: Prover, s: int) -> int {
    let zero = t_int(p, 0)
    let k = p.s.k.d[s]
    mut left = zero
    mut right = zero
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        let a = p.s.atom.d[i]
        let c = p.s.coef.d[i]
        if p.a.env.d[a] != 0 || ao_degree(p, a) > 2 { return 0 }
        let y = t_mul(p, t_num(p, nu_abs(p.w, c)), lu_atom(p, a))
        if nu_sign(p.w, c) > 0 { right = t_add(p, right, y) } else { left = t_add(p, left, y) }
        i += 1
    }
    if nu_sign(p.w, k) > 0 { right = t_add(p, right, t_num(p, k)) } else { left = t_add(p, left, t_num(p, nu_neg(p.w, k))) }
    return f_le(p, left, right)
}

// What closes a goal: elimination
//
// Facts and the opposite of the goal become sums >= 0. Everything that is not kept is eliminated, so each row that is left
// follows from them, and its opposite closes the goal. The solver confirms every answer: a mistake here cannot make a wrong hint.

fn PH_ROWS() -> int { return 240 }

struct PvHint { row: Ints, own: Ints,         // sum >= 0, 1 = the goal takes part
                keep: Ints, cand: Ints, atoms: Ints, up: Ints, down: Ints, spent: int }

fn ph_add(mut p: Prover, mut h: PvHint, s0: int, own: int) {
    if s0 != 0 && !p.bad && !p.w.bad && h.row.n <= PH_ROWS() {
        // divide by the common factor, the constant is rounded down
        mut g = 0
        mut i = p.s.at.d[s0]
        let to = i + p.s.n.d[s0]
        while i < to {
            g = nu_gcd(p.w, g, p.s.coef.d[i])
            i += 1
        }
        mut s = s0
        if g != 0 && g != 1 {
            i = p.s.at.d[s0]
            while i < to {
                lc_put(p, p.s.atom.d[i], nu_div(p.w, p.s.coef.d[i], g))
                i += 1
            }
            p.s.sk = nu_div(p.w, p.s.k.d[s0], g)
            s = lc_seal(p)
        }
        mut known = s == 0
        if s != 0 { if p.s.n.d[s] == 0 && nu_sign(p.w, p.s.k.d[s]) >= 0 { known = true } }
        i = 0
        while i < h.row.n && !known {
            if h.row.d[i] == s { known = true }
            i += 1
        }
        h.spent += 1
        if !known {
            ints_push(h.row, s)
            ints_push(h.own, own)
        }
    }
    va_begin(p)
}

// Sums of a formula that is true. Cases are left out: without a fact the condition only gets stronger
fn ph_open(mut p: Prover, mut h: PvHint, v: int, own: int, deep: int) {
    let a = if v < 0 { 0 - v } else { v }
    if a == 0 || deep > 20 { return }
    let k = p.a.k.d[a]
    let x = p.a.x.d[a]
    if k == PK_GE() { ph_add(p, h, if v > 0 { x } else { lc_lin(p, x, 0 - 1, 1, 0, 0 - 1) }, own) }
    if v < 0 { return }
    if k == PK_EQ() {
        ph_add(p, h, x, own)
        ph_add(p, h, lc_lin(p, x, 0 - 1, 1, 0, 0), own)
    }
    if k == PK_BOTH() {
        ph_open(p, h, x, own, deep + 1)
        ph_open(p, h, p.a.y.d[a], own, deep + 1)
    }
}

fn ph_kept(p: Prover, h: PvHint, a: int) -> bool {
    if p.a.k.d[a] == PK_MUL() {
        if p.a.z.d[a] != 0 { return false }
        return ph_kept(p, h, p.a.x.d[a]) && ph_kept(p, h, p.a.y.d[a])
    }
    mut i = 0
    mut found = false
    while i < h.keep.n && !found {
        if h.keep.d[i] == a { found = true }
        i += 1
    }
    return found
}

// Atoms of the rows with the number of rows that bound them from below and above
fn ph_count(mut p: Prover, mut h: PvHint) {
    h.atoms.n = 0
    h.up.n = 0
    h.down.n = 0
    mut r = 0
    while r < h.row.n {
        let s = h.row.d[r]
        mut i = p.s.at.d[s]
        let to = i + p.s.n.d[s]
        while i < to {
            let a = p.s.atom.d[i]
            mut j = 0
            while j < h.atoms.n {
                if h.atoms.d[j] == a { break }
                j += 1
            }
            if j == h.atoms.n {
                ints_push(h.atoms, a)
                ints_push(h.up, 0)
                ints_push(h.down, 0)
            }
            if nu_sign(p.w, p.s.coef.d[i]) > 0 { h.down.d[j] = h.down.d[j] + 1 } else { h.up.d[j] = h.up.d[j] + 1 }
            i += 1
        }
        h.spent += 1
        r += 1
    }
}

// Limits of the unknowns and lengths that take part, definitions of quotients and minima
fn ph_limits(mut p: Prover, mut h: PvHint) {
    mut done = 0
    mut round = 0
    while round < 3 {
        ph_count(p, h)
        let n = h.atoms.n
        mut j = done
        while j < n {
            let a = h.atoms.d[j]
            if p.a.k.d[a] == PK_MUL() {
                // the factors have limits, too
                va_begin(p)
                ph_side(p, h, p.a.x.d[a])
                ph_side(p, h, p.a.y.d[a])
            } else { ph_side(p, h, a) }
            j += 1
        }
        done = n
        round += 1
    }
}

fn ph_side(mut p: Prover, mut h: PvHint, a: int) {
    let k = p.a.k.d[a]
    if k != PK_VAR() && k != PK_APP() && k != PK_DIV() && k != PK_MIN() { return }
    va_begin(p)
    ph_add(p, h, de_side(p, a, 0), 0)
    ph_add(p, h, de_side(p, a, 1), 0)
}

fn ph_flat(p: Prover, s: int) -> bool {
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        if p.a.k.d[p.s.atom.d[i]] == PK_MUL() { return false }
        i += 1
    }
    return true
}

// Products of two rows, when all their products of atoms stand in the rows already or consist of kept atoms
fn ph_products(mut p: Prover, mut h: PvHint) {
    let n = min2(h.row.n, 40)
    let known = h.atoms.n
    mut i = 0
    while i < n {
        mut j = i
        while j < n && ph_flat(p, h.row.d[i]) {
            if ph_flat(p, h.row.d[j]) {
                va_begin(p)
                lc_prod(p, h.row.d[i], h.row.d[j], false)
                let s = lc_seal(p)
                mut fits = s != 0 && !p.w.bad && !ph_flat(p, s)
                if fits {
                    mut q = p.s.at.d[s]
                    let to = q + p.s.n.d[s]
                    while q < to && fits {
                        let a = p.s.atom.d[q]
                        if p.a.k.d[a] == PK_MUL() { if !ph_kept(p, h, a) { fits = ph_among(h, a, known) } }
                        q += 1
                    }
                }
                if fits { ph_add(p, h, s, if h.own.d[i] + h.own.d[j] > 0 { 1 } else { 0 }) }
                va_begin(p)
                h.spent += 1
            }
            j += 1
        }
        i += 1
    }
}

// 0 <= x < w gives 1 <= w: signs of factors that two rows say together
fn ph_signs(mut p: Prover, mut h: PvHint) {
    let n = min2(h.row.n, 40)
    mut i = 0
    while i < n {
        mut j = i + 1
        while j < n {
            va_begin(p)
            if h.own.d[i] + h.own.d[j] == 0 && p.s.n.d[h.row.d[i]] + p.s.n.d[h.row.d[j]] == 3 {
                let s = lc_lin(p, h.row.d[i], 1, h.row.d[j], 1, 0)
                if s != 0 && !p.w.bad { if p.s.n.d[s] == 1 { ph_add(p, h, s, 0) } }
            }
            h.spent += 1
            j += 1
        }
        i += 1
    }
    va_begin(p)
}

fn ph_among(h: PvHint, a: int, n: int) -> bool {
    mut i = 0
    while i < n {
        if h.atoms.d[i] == a { return true }
        i += 1
    }
    return false
}

fn ph_coef(p: Prover, s: int, a: int) -> int {
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        if p.s.atom.d[i] == a { return p.s.coef.d[i] }
        i += 1
    }
    return 0
}

// Eliminates all atoms that are not kept, the cheapest first. False: too many rows
fn ph_reduce(mut p: Prover, mut h: PvHint, steps: int) -> bool {
    while true {
        ph_count(p, h)
        mut best = 0
        mut least = 1 << 60
        mut j = 0
        while j < h.atoms.n {
            let cost = h.up.d[j] * h.down.d[j]
            if cost < least { if !ph_kept(p, h, h.atoms.d[j]) {
                least = cost
                best = h.atoms.d[j]
            } }
            j += 1
        }
        if best == 0 { return true }
        // rows without it move to the front of a new list, pairs are combined
        let old = h.row
        let was = h.own
        h.row = ints_new(64)
        h.own = ints_new(64)
        mut i = 0
        while i < old.n {
            if ph_coef(p, old.d[i], best) == 0 { ph_add(p, h, old.d[i], was.d[i]) }
            i += 1
        }
        i = 0
        while i < old.n {
            let c = ph_coef(p, old.d[i], best)
            if nu_sign(p.w, c) > 0 {
                mut q = 0
                while q < old.n {
                    let d = ph_coef(p, old.d[q], best)
                    if nu_sign(p.w, d) < 0 {
                        va_begin(p)
                        let g = nu_gcd(p.w, c, d)
                        ph_add(p, h, lc_lin(p, old.d[i], nu_div(p.w, nu_neg(p.w, d), g), old.d[q], nu_div(p.w, c, g), 0), if was.d[i] + was.d[q] > 0 { 1 } else { 0 })
                    }
                    q += 1
                }
            }
            i += 1
        }
        if h.row.n > PH_ROWS() || h.spent > steps { return false }
    }
    return false
}

// Facts on the way from here to the root, only those that share an atom with a row before them
fn ph_facts(mut p: Prover, mut h: PvHint) {
    mut v = ints_new(64)
    mut inv = ints_new(16)
    mut f = p.fc.here
    while f != 0 && v.n < 200 {
        let x = p.fc.tr.f.d[f]
        if x > 0 { ints_push(v, p.nd.val.d[x]) } else {
            inv.n = 0
            if x < 0 { pv_alive(p, 0 - x, inv) }
            while inv.n > 0 { ints_push(v, p.nd.val.d[ints_pop(inv)]) }
        }
        f = p.fc.tr.up.d[f]
    }
    mut all = PvHint { row: ints_new(64), own: ints_new(64), keep: h.keep, cand: h.cand, atoms: h.atoms, up: h.up, down: h.down, spent: 0 }
    mut i = 0
    while i < v.n {
        ph_open(p, all, v.d[i], 0, 0)
        i += 1
    }
    mut round = 0
    mut more = true
    while more && round < 4 {
        more = false
        ph_count(p, h)
        i = 0
        while i < all.row.n && h.row.n < 40 {
            let s = all.row.d[i]
            if all.own.d[i] == 0 {
                mut near = p.s.n.d[s] == 0
                mut j = 0
                while j < h.atoms.n && !near {
                    let a = h.atoms.d[j]
                    if ph_coef(p, s, a) != 0 { near = true }
                    if p.a.k.d[a] == PK_MUL() { if ph_coef(p, s, p.a.x.d[a]) != 0 || ph_coef(p, s, p.a.y.d[a]) != 0 { near = true } }
                    j += 1
                }
                if near {
                    all.own.d[i] = 1
                    ph_add(p, h, s, 0)
                    more = true
                }
            }
            i += 1
        }
        round += 1
    }
    h.spent += all.spent
}

// The part of the goal that is not proved, 0 = there are several
fn ph_part(mut p: Prover, goal: int, steps: int) -> int {
    if p.t.k.d[goal] != X_BOTH() { return goal }
    let a = pv_ask(p, p.t.a.d[goal], steps) == PV_PROVED()
    let b = pv_ask(p, p.t.b.d[goal], steps) == PV_PROVED()
    if a && !b { return ph_part(p, p.t.b.d[goal], steps) }
    if b && !a { return ph_part(p, p.t.a.d[goal], steps) }
    return 0
}

fn ph_atoms(p: Prover, f: int) -> int {
    let v = p.nd.val.d[f]
    let a = if v < 0 { 0 - v } else { v }
    if p.a.k.d[a] != PK_GE() { return 100 }
    return p.s.n.d[p.a.x.d[a]]
}

// The weakest condition over some terms that closes the goal, 0 = none found. f_true: the goal holds without it.
// Of several that do not imply each other it is the one with the fewest terms
fn pv_project(mut p: Prover, goal: int, keep: Ints, steps: int) -> int {
    let on = p.ce.past.on
    p.ce.past.on = false        // questions of this search are not worth a place in the file
    let c = ph_find(p, goal, keep, steps)
    p.ce.past.on = on
    return c
}

fn ph_find(mut p: Prover, goal: int, keep: Ints, steps: int) -> int {
    if pv_ask(p, goal, steps) == PV_PROVED() { return f_true(p) }
    let part = ph_part(p, goal, steps)
    if part == 0 { return 0 }
    mut h = PvHint { row: ints_new(64), own: ints_new(64), keep: ints_new(8), cand: ints_new(16), atoms: ints_new(32), up: ints_new(32), down: ints_new(32), spent: 0 }
    mut i = 0
    while i < keep.n {
        let s = p.nd.val.d[keep.d[i]]
        if s > 0 && p.t.k.d[keep.d[i]] < X_LE() { if p.s.n.d[s] == 1 && p.s.k.d[s] == 0 { ints_push(h.keep, p.s.atom.d[p.s.at.d[s]]) } }
        i += 1
    }
    lu_keep(p)
    let v = p.nd.val.d[part]
    if v == 0 { return 0 }
    // an equation: the side that fails
    if v > 0 && p.a.k.d[v] == PK_EQ() {
        let z = t_int(p, 0)
        let less = f_le(p, lu_term(p, p.a.x.d[v]), z)
        let more = f_le(p, z, lu_term(p, p.a.x.d[v]))
        if pv_ask(p, less, steps) == PV_PROVED() { ph_open(p, h, 0 - p.nd.val.d[more], 1, 0) } else {
            if pv_ask(p, more, steps) == PV_PROVED() { ph_open(p, h, 0 - p.nd.val.d[less], 1, 0) }
        }
    } else { ph_open(p, h, 0 - v, 1, 0) }
    if h.row.n == 0 { return 0 }
    ph_facts(p, h)
    ph_limits(p, h)
    ph_count(p, h)
    mut products = false
    i = 0
    while i < h.atoms.n {
        if p.a.k.d[h.atoms.d[i]] == PK_MUL() { products = true }
        i += 1
    }
    if products {
        ph_signs(p, h)
        ph_products(p, h)
    }
    if !ph_reduce(p, h, steps) { h.row.n = 0 }
    i = 0
    while i < h.row.n && h.cand.n < 24 {
        let s = h.row.d[i]
        if h.own.d[i] == 1 && p.s.n.d[s] > 0 {
            va_begin(p)
            let f = lu_formula(p, lc_lin(p, s, 0 - 1, 1, 0, 0 - 1))
            if f != 0 && !p.bad && !p.w.bad { ints_push(h.cand, f) }
        }
        i += 1
    }
    lu_keep(p)
    let best = ph_best(p, h, goal, steps)
    if best != 0 { return best }
    // Conditions that no elimination finds, because they are multiplied with something that is not kept
    h.cand.n = 0
    i = 0
    while i < keep.n && i < 6 {
        ints_push(h.cand, f_le(p, t_int(p, 1), keep.d[i]))
        mut j = 0
        while j < keep.n && j < 6 {
            if i != j { ints_push(h.cand, f_le(p, keep.d[i], keep.d[j])) }
            j += 1
        }
        i += 1
    }
    return ph_best(p, h, goal, steps)
}

fn ph_best(mut p: Prover, h: PvHint, goal: int, steps: int) -> int {
    mut best = 0
    mut i = 0
    while i < h.cand.n {
        let c = h.cand.d[i]
        // it must close the goal, and the facts must allow it
        if pv_ask(p, f_or(p, f_not(p, c), goal), steps) == PV_PROVED() { if pv_ask(p, f_not(p, c), steps) != PV_PROVED() {
            if best == 0 { best = c } else {
                let weaker = pv_ask(p, f_or(p, f_not(p, best), c), steps) == PV_PROVED()
                let stronger = pv_ask(p, f_or(p, f_not(p, c), best), steps) == PV_PROVED()
                if weaker && !stronger { best = c }
                if weaker == stronger && ph_atoms(p, c) < ph_atoms(p, best) { best = c }
            }
        } }
        i += 1
    }
    return best
}
