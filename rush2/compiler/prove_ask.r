// Questions to the solver: the text of a certificate, counterexamples, and the calls that docs/prove.md describes.

// ---- certificates -------------------------------------------------------------------------
// A step of the proof is written where it is needed first; in the next case it is written again if it is needed there

fn pc_num(mut p: Prover, a: int) {
    if a >= 0 && a < 128 {
        put(p.ct.text, a)
        return
    }
    nu_get(p.w, a)
    let h = p.w.rh
    let l = p.w.rl
    mut seen = false
    mut i = 17
    while i >= 0 {
        let at = i * 7
        mut v = 0
        if at < 62 {
            v = (l >> at) & 127
            if at > 55 { v += (h << (62 - at)) & 127 }
        } else { v = (h >> (at - 62)) & 127 }
        if v != 0 || i == 0 { seen = true }
        if seen { put(p.ct.text, v + b2i(i > 0) * 128) }
        i -= 1
    }
}

fn pc_signed(mut p: Prover, a: int) { pc_num(p, nu_add(p.w, nu_mul(p.w, nu_abs(p.w, a), 2), b2i(nu_sign(p.w, a) < 0))) }

// An atom is named by the node and the values of names it was made from first. A value with a constant that the atom itself
// does not contain (i in min(i - i, x)) does not matter: the constant may be unknown in the present case
fn pc_foreign(p: Prover, a: int, s: int) -> bool {
    let m = lc_mask(p, s)
    return (m & p.a.mask.d[a]) != m
}

// Steps that give names to the constants in an atom
fn pc_need(mut p: Prover, a: int) {
    if a == 0 || p.a.mask.d[a] == 0 { return }
    let k = p.a.k.d[a]
    let x = p.a.x.d[a]
    let y = p.a.y.d[a]
    let z = p.a.z.d[a]
    if k == PK_NEW() {
        pc_step(p, y)
        return
    }
    mut e = p.a.env.d[a]
    while e != 0 && e != p.b.sub {
        if !pc_foreign(p, a, p.a.y.d[e]) { pc_need_sum(p, p.a.y.d[e]) }
        e = p.a.z.d[e]
    }
    if k == PK_MUL() {
        pc_need(p, x)
        pc_need(p, y)
        pc_need(p, z)
        pc_need(p, p.a.w.d[a])
        return
    }
    if k == PK_ENV() {
        pc_need_sum(p, y)
        pc_need(p, z)
        return
    }
    if k == PK_DIV() || k == PK_MIN() || k == PK_GE() || k == PK_EQ() || (k == PK_LIST() && z == 0) { pc_need_sum(p, x) }
    if k == PK_IF() || k == PK_BOTH() || k == PK_PICK() { pc_need(p, if x < 0 { 0 - x } else { x }) }
    if k == PK_APP() || k == PK_SET() || k == PK_PART() || (k == PK_LIST() && z == 1) { pc_need(p, x) }
    if k == PK_DIV() || k == PK_MIN() || k == PK_IF() || k == PK_SET() || k == PK_PART() { pc_need_sum(p, y) }
    if k == PK_BOTH() { pc_need(p, if y < 0 { 0 - y } else { y }) }
    if k == PK_APP() || k == PK_LIST() || k == PK_PICK() || k == PK_ALL() { pc_need(p, y) }
    if k == PK_IF() || k == PK_SET() || k == PK_ALL() { pc_need_sum(p, z) }
    if k == PK_PICK() { pc_need(p, z) }
    if k == PK_ALL() { pc_need_sum(p, p.a.w.d[a]) }
}

fn pc_need_sum(mut p: Prover, s: int) {
    if lc_mask(p, s) == 0 { return }
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        pc_need(p, p.s.atom.d[i])
        i += 1
    }
}

fn pc_sum(mut p: Prover, s: int) {
    let at = p.s.at.d[s]
    let n = p.s.n.d[s]
    if n == 1 && p.s.k.d[s] == 0 {
        if p.s.coef.d[at] == 1 {
            pc_atom(p, p.s.atom.d[at])
            return
        }
    }
    put(p.ct.text, CR_LIN())
    pc_signed(p, p.s.k.d[s])
    pc_num(p, n)
    mut i = 0
    while i < n {
        pc_signed(p, p.s.coef.d[at + i])
        pc_atom(p, p.s.atom.d[at + i])
        i += 1
    }
}

// Number of a node in the list of this certificate
fn pc_name(mut p: Prover, n: int) {
    mut i = 0
    while i < p.ct.names.n {
        if p.ct.names.d[i] == n { break }
        i += 1
    }
    if i == p.ct.names.n { ints_push(p.ct.names, n) }
    pc_num(p, i)
}

fn pc_node(mut p: Prover, a: int) {
    let n = p.a.node.d[a]
    let e = p.a.env.d[a]
    if n == 0 { p.bad = true }
    if e == 0 {
        put(p.ct.text, CR_NODE())
        pc_name(p, n)
        return
    }
    put(p.ct.text, if (p.a.w.d[e] & 1) == 1 { CR_NEXT() } else { CR_WITH() })
    pc_name(p, n)
    mut count = 0
    mut q = e
    while q != 0 && q != p.b.sub {
        count += 1
        q = p.a.z.d[q]
    }
    pc_num(p, count)
    pc_names(p, a, e)
}

fn pc_names(mut p: Prover, a: int, e: int) {
    if e == 0 || e == p.b.sub { return }
    pc_names(p, a, p.a.z.d[e])
    pc_name(p, p.a.x.d[e])
    pc_sum(p, if pc_foreign(p, a, p.a.y.d[e]) { 1 } else { p.a.y.d[e] })
}

fn pc_atom(mut p: Prover, a: int) {
    let k = p.a.k.d[a]
    let x = p.a.x.d[a]
    let y = p.a.y.d[a]
    if k == PK_NEW() {
        put(p.ct.text, CR_NAMED())
        pc_num(p, p.g.gi.d[y])
        return
    }
    if k == PK_MUL() {
        put(p.ct.text, CR_TIMES())
        pc_atom(p, x)
        if p.a.z.d[a] != 0 { put(p.ct.text, CR_TIMES()) }
        pc_atom(p, y)
        if p.a.w.d[a] != 0 { put(p.ct.text, CR_TIMES()) }
        if p.a.z.d[a] != 0 { pc_atom(p, p.a.z.d[a]) }
        if p.a.w.d[a] != 0 { pc_atom(p, p.a.w.d[a]) }
        return
    }
    if k != PK_APP() || p.a.node.d[a] != 0 {
        pc_node(p, a)
        return
    }
    put(p.ct.text, CR_CALL())
    pc_node(p, x)
    mut n = 0
    mut q = y
    while q != 0 {
        n += 1
        q = p.a.y.d[q]
    }
    pc_num(p, n)
    q = y
    while q != 0 {
        if p.a.z.d[q] == 1 { pc_node(p, p.a.x.d[q]) } else { pc_sum(p, p.a.x.d[q]) }
        q = p.a.y.d[q]
    }
}

fn pc_slot(p: Prover, place: int) -> int { return p.g.gs.d[place / PV_PLACE()] - 1 + place % PV_PLACE() }

fn pc_op(mut p: Prover, op: int, place: int) {
    put(p.ct.text, op)
    pc_num(p, pc_slot(p, place))
}

fn pc_step(mut p: Prover, g: int) {
    if p.g.gs.d[g] != 0 || p.bad { return }
    let k = p.g.gk.d[g]
    let x = p.g.gx.d[g]
    let y = p.g.gy.d[g]
    mut slots = p.g.gn.d[g]
    if k == GK_FACT() {
        put(p.ct.text, CR_FACT())
        pc_fact(p, x)
        slots = if p.it.cand.d[x] != 0 && p.fc.tr.guard.d[p.it.fact.d[x]] != 0 { 1 } else { pc_slots(p, p.nd.val.d[p.it.node.d[x]]) }
    }
    if k == GK_DEF() {
        pc_need(p, x)
        put(p.ct.text, CR_DEF())
        pc_atom(p, x)
    }
    if k == GK_PROD() {
        pc_step(p, x / PV_PLACE())
        pc_step(p, y / PV_PLACE())
        pc_op(p, CR_PROD(), x)
        pc_num(p, pc_slot(p, y))
    }
    if k == GK_CUT() { pc_weights(p, x, y, p.g.gz.d[g]) }
    if k == GK_NEW() {
        pc_step(p, x / PV_PLACE())
        pc_op(p, CR_NEW(), x)
        pc_num(p, y)
        p.g.gi.d[g] = p.g.news
        p.g.news += 1
    }
    if k == GK_GOAL() || k == GK_ALT() { p.bad = true }
    p.g.gs.d[g] = p.g.known + 1
    p.g.known += slots
    ints_push(p.g.open, g)
}

fn pc_slots(p: Prover, v: int) -> int {
    let k = p.a.k.d[if v < 0 { 0 - v } else { v }]
    if v > 0 && k == PK_EQ() { return 2 }
    if v > 0 && k == PK_BOTH() { return pc_slots(p, p.a.x.d[v]) + pc_slots(p, p.a.y.d[v]) }
    return 1
}

// Number of the fact of an item in the list of this certificate
fn pc_fact(mut p: Prover, item: int) {
    let f = p.it.fact.d[item]
    let c = p.it.cand.d[item]
    mut i = 0
    while i < p.ct.used.n {
        if p.ct.used.d[i] == f && p.ct.cands.d[i] == c { break }
        i += 1
    }
    if i == p.ct.used.n {
        ints_push(p.ct.used, f)
        ints_push(p.ct.cands, c)
    }
    pc_num(p, i)
}

fn pc_weights(mut p: Prover, from: int, n: int, d: int) {
    mut i = from
    while i < from + n {
        pc_step(p, p.g.lr.d[i] / PV_PLACE())
        i += 1
    }
    if d != 1 {
        put(p.ct.text, CR_CUT())
        pc_num(p, d)
    } else { put(p.ct.text, CR_SUM()) }
    pc_num(p, n)
    i = from
    while i < from + n {
        pc_num(p, p.g.lw.d[i])
        pc_num(p, pc_slot(p, p.g.lr.d[i]))
        i += 1
    }
}

fn pc_proof(mut p: Prover, q: int) {
    let k = p.g.qk.d[q]
    let a = p.g.qa.d[q]
    let b = p.g.qb.d[q]
    let c = p.g.qc.d[q]
    if p.bad { return }
    if k == 0 {
        // one row with weight 1 that is false: the path ended when it became known
        if b == 1 && p.g.lw.d[a] == 1 { pc_step(p, p.g.lr.d[a] / PV_PLACE()) } else { pc_weights(p, a, b, 1) }
        return
    }
    if k == CA_SIGN() { pc_need_sum(p, a) }
    if k == CA_KIND() || k == CA_SAME() { pc_need(p, a) }
    if k == CA_SAME() { pc_need(p, b) }
    if k == CA_CASE() || k == CA_USE() { pc_step(p, b / PV_PLACE()) }
    if k == CA_USE() { pc_need_sum(p, c) }
    put(p.ct.text, k)
    if k == CA_CASE() || k == CA_USE() { pc_num(p, pc_slot(p, b)) }
    if k == CA_SIGN() { pc_sum(p, a) }
    if k == CA_KIND() || k == CA_SAME() { pc_atom(p, a) }
    if k == CA_KIND() { pc_num(p, b) }
    if k == CA_SAME() { pc_atom(p, b) }
    if k == CA_USE() { pc_sum(p, c) }
    let kids = p.g.qw.d[q]
    mut i = 0
    while i < kids % 256 && !p.bad {
        let g = p.g.kidg.d[kids / 256 + i]
        let known = p.g.known
        let news = p.g.news
        let open = p.g.open.n
        p.g.gs.d[g] = known + 1
        p.g.known = known + p.g.gn.d[g]
        pc_proof(p, p.g.kid.d[kids / 256 + i])
        while p.g.open.n > open { p.g.gs.d[ints_pop(p.g.open)] = 0 }
        p.g.gs.d[g] = 0
        p.g.known = known
        p.g.news = news
        i += 1
    }
}

// Writes the certificate where the checker expects it; false = it cannot be written
fn pc_text(mut p: Prover, q: int) -> bool {
    p.ct.text.n = 0
    p.ct.names.n = 0
    p.ct.used.n = 0
    p.ct.cands.n = 0
    p.g.open.n = 0
    p.g.news = 0
    p.g.gs.d[1] = 1
    p.g.known = p.g.gn.d[1]
    p.bad = false
    pc_proof(p, q)
    return !p.bad
}

// Stores the certificate that the checker has now; p.used = the facts it needs
fn pc_keep(mut p: Prover, goal: int) -> int {
    ints_push(p.ce.goal, goal)
    ints_push(p.ce.place, p.fc.here)
    ints_push(p.ce.from, 0)
    ints_push(p.ce.nat, p.ce.names.n)
    ints_push(p.ce.uat, p.ce.used.n)
    let c = ints_push(p.ce.at, p.ce.text.n)
    put_slice(p.ce.text, p.ct.text.d, 0, p.ct.text.n)
    mut i = 0
    while i < p.ct.names.n {
        ints_push(p.ce.names, p.ct.names.d[i])
        i += 1
    }
    p.used.n = 0
    i = 0
    while i < p.ct.used.n {
        ints_push(p.ce.used, p.ct.used.d[i])
        ints_push(p.ce.cands, p.ct.cands.d[i])
        if p.ct.cands.d[i] == 0 { ints_push(p.used, p.ct.used.d[i]) }
        i += 1
    }
    return c
}

// Drops all certificates from number n on
fn pc_forget(mut p: Prover, n: int) {
    if p.ce.goal.n <= n { return }
    p.ce.text.n = p.ce.at.d[n]
    p.ce.names.n = p.ce.nat.d[n]
    p.ce.used.n = p.ce.uat.d[n]
    p.ce.cands.n = p.ce.uat.d[n]
    p.ce.at.n = n
    p.ce.nat.n = n
    p.ce.uat.n = n
    p.ce.goal.n = n
    p.ce.place.n = n
    p.ce.from.n = n
}

fn pc_used(mut p: Prover, c: int) {
    p.cert = c
    p.used.n = 0
    mut i = p.ce.uat.d[c]
    let to = pc_end(p.ce.uat, c, p.ce.used.n)
    while i < to {
        if p.ce.cands.d[i] == 0 { ints_push(p.used, p.ce.used.d[i]) }
        i += 1
    }
}

fn pc_end(starts: Ints, c: int, all: int) -> int { return if c + 1 < starts.n { starts.d[c + 1] } else { all } }

// Gives a stored certificate to the checker
fn pc_load(mut p: Prover, c: int) {
    p.ct.text.n = 0
    p.ct.names.n = 0
    p.ct.used.n = 0
    p.ct.cands.n = 0
    put_slice(p.ct.text, p.ce.text.d, p.ce.at.d[c], pc_end(p.ce.at, c, p.ce.text.n) - p.ce.at.d[c])
    mut i = p.ce.nat.d[c]
    let names = pc_end(p.ce.nat, c, p.ce.names.n)
    while i < names {
        ints_push(p.ct.names, p.ce.names.d[i])
        i += 1
    }
    i = p.ce.uat.d[c]
    let used = pc_end(p.ce.uat, c, p.ce.used.n)
    while i < used {
        ints_push(p.ct.used, p.ce.used.d[i])
        ints_push(p.ct.cands, p.ce.cands.d[i])
        i += 1
    }
}

// Checks a stored certificate once more
fn pv_check(mut p: Prover, c: int) -> bool {
    if c <= 0 || c >= p.ce.at.n { return false }
    pc_load(p, c)
    return cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.ce.place.d[c], p.ce.goal.d[c])
}

// Bytes of its text
fn pv_size(p: Prover, c: int) -> int {
    if c <= 0 || c >= p.ce.at.n { return 0 }
    return pc_end(p.ce.at, c, p.ce.text.n) - p.ce.at.d[c]
}

// ---- counterexamples ---------------------------------------------------------------------------
// Nodes are evaluated with numbers for the unknowns, independent of rows and sums

// Keeps the values of the model
fn mv_keep(mut p: Prover) {
    p.m.round += 1
    p.m.f.n = 0
    p.m.x.n = 0
    p.m.y.n = 0
    p.m.two.n = 0
    p.m.v.n = 0
    mut c = 0
    while c < p.c.n {
        let a = p.c.atom[c]
        let x = p.a.x.d[a]
        if p.a.k.d[a] == PK_VAR() {
            p.m.now.d[x] = p.c.val[c]
            p.m.at.d[x] = p.m.round
        }
        if p.a.k.d[a] == PK_APP() {
            let list = p.a.y.d[a]
            let rest = p.a.y.d[list]
            if p.a.k.d[x] == PK_FUN() && p.a.x.d[x] != 0 && p.a.z.d[list] == 0 {
                mut ok = true
                if rest != 0 { if p.a.y.d[rest] != 0 || p.a.z.d[rest] == 1 { ok = false } }
                if ok {
                    ints_push(p.m.f, p.a.x.d[x])
                    ints_push(p.m.x, mo_sum(p, p.a.x.d[list]))
                    ints_push(p.m.y, if rest == 0 { 0 } else { mo_sum(p, p.a.x.d[rest]) })
                    ints_push(p.m.two, b2i(rest != 0))
                    ints_push(p.m.v, p.c.val[c])
                }
            }
        }
        c += 1
    }
}

// In the goal of an edge the unknowns of the head mean the new values: the term, 0 = n is none of them
fn mv_next(p: Prover, n: int) -> int {
    if p.m.edge == 0 { return 0 }
    let at = p.fc.hd.vat.d[p.b.head]
    mut i = 0
    while i < p.fc.hd.vn.d[p.b.head] {
        if p.fc.hd.vars.d[at + i] == n { return p.fc.hd.next.d[p.fc.hd.nat.d[p.m.edge] + i] }
        i += 1
    }
    return 0
}

fn mv_var(mut p: Prover, n: int) -> int {
    let q = mv_next(p, n)
    if q != 0 {
        let edge = p.m.edge
        p.m.edge = 0
        let now = mv_num(p, q)
        p.m.edge = edge
        return now
    }
    if p.m.at.d[n] == p.m.round { return p.m.now.d[n] }
    // without a column: the value that the search supposed, too
    let s = p.nd.val.d[n]
    let v = if s != 0 { mo_atom(p, p.s.atom.d[p.s.at.d[s]]) } else { mv_range(p, n) }
    p.m.now.d[n] = v
    p.m.at.d[n] = p.m.round
    return v
}

fn mv_run(mut p: Prover, n: int, x: int) -> int {
    let k = p.t.k.d[n]
    if k == X_SET() {
        if mv_num(p, p.t.b.d[n]) == x { return mv_num(p, p.t.c.d[n]) }
        return mv_run(p, p.t.a.d[n], x)
    }
    if k == X_PICK() { return mv_run(p, if mv_true(p, p.t.a.d[n]) == 1 { p.t.b.d[n] } else { p.t.c.d[n] }, x) }
    if k == X_PART() { return mv_run(p, p.t.a.d[n], nu_add(p.w, x, mv_num(p, p.t.b.d[n]))) }
    if k != X_FUN() {
        p.m.bad = true
        return 0
    }
    let q = mv_next(p, n)
    if q != 0 {
        let edge = p.m.edge
        p.m.edge = 0
        let now = mv_run(p, q, x)
        p.m.edge = edge
        return now
    }
    mut below = 0 - 1
    mut above = 0 - 1
    mut i = 0
    while i < p.m.f.n {
        if p.m.f.d[i] == n && p.m.two.d[i] == 0 {
            let y = p.m.x.d[i]
            if y == x { return p.m.v.d[i] }
            if nu_less(p.w, y, x) {
                if below < 0 { below = i } else { if nu_less(p.w, p.m.x.d[below], y) { below = i } }
            } else {
                if above < 0 { above = i } else { if nu_less(p.w, y, p.m.x.d[above]) { above = i } }
            }
        }
        i += 1
    }
    p.m.fuel -= p.m.f.n >> 3
    if below >= 0 { return p.m.v.d[below] }
    if above >= 0 { return p.m.v.d[above] }
    return mv_range(p, n)
}

fn mv_range(mut p: Prover, n: int) -> int {
    mut v = 0
    if p.t.c.d[n] != 0 {
        let hi = mv_num(p, p.t.c.d[n])
        if nu_less(p.w, hi, v) { v = hi }
    }
    if p.t.b.d[n] != 0 {
        let lo = mv_num(p, p.t.b.d[n])
        if nu_less(p.w, v, lo) { v = lo }
    }
    return v
}

fn mv_app(mut p: Prover, n: int) -> int {
    let f = p.t.a.d[n]
    let list = p.t.b.d[n]
    let rest = p.t.b.d[list]
    let k = p.t.k.d[p.t.a.d[list]]
    if k == X_FUN() || (k >= X_PICK() && k <= X_PART()) {
        p.m.bad = true
        return 0
    }
    let x = mv_num(p, p.t.a.d[list])
    if rest == 0 { return mv_run(p, f, x) }
    let l = p.t.k.d[p.t.a.d[rest]]
    if p.t.b.d[rest] != 0 || p.t.k.d[f] != X_FUN() || mv_next(p, f) != 0 || l == X_FUN() || (l >= X_PICK() && l <= X_PART()) {
        p.m.bad = true
        return 0
    }
    let y = mv_num(p, p.t.a.d[rest])
    mut i = 0
    while i < p.m.f.n {
        if p.m.f.d[i] == f && p.m.two.d[i] == 1 && p.m.x.d[i] == x && p.m.y.d[i] == y { return p.m.v.d[i] }
        i += 1
    }
    return mv_range(p, f)
}

fn mv_num(mut p: Prover, n: int) -> int {
    let k = p.t.k.d[n]
    let a = p.t.a.d[n]
    let b = p.t.b.d[n]
    p.m.fuel -= 1
    if p.m.fuel < 0 || n == 0 { p.m.bad = true }
    if p.m.bad { return 0 }
    if k == X_INT() { return nu_pack(p.w, a, b) }
    if k == X_VAR() { return mv_var(p, n) }
    if k == X_IDX() {
        mut i = p.m.en.n - 1
        while i >= 0 {
            if p.m.en.d[i] == n { return p.m.ev.d[i] }
            i -= 1
        }
        p.m.bad = true
        return 0
    }
    if k == X_APP() { return mv_app(p, n) }
    if k == X_IF() {
        let t = mv_true(p, a)
        if t == 2 { p.m.bad = true }
        return mv_num(p, if t == 1 { b } else { p.t.c.d[n] })
    }
    let x = mv_num(p, a)
    let y = mv_num(p, b)
    if k == X_ADD() { return nu_add(p.w, x, y) }
    if k == X_SUB() { return nu_add(p.w, x, nu_neg(p.w, y)) }
    if k == X_MUL() { return nu_mul(p.w, x, y) }
    if k == X_MIN() { return if nu_less(p.w, x, y) { x } else { y } }
    if k == X_MAX() { return if nu_less(p.w, x, y) { y } else { x } }
    if k == X_AND() {
        if !nu_small(x) || !nu_small(y) { p.m.bad = true }
        return x & y
    }
    if k == X_DIV() || k == X_MOD() {
        if nu_sign(p.w, y) <= 0 {
            p.m.bad = true
            return 0
        }
        return if k == X_DIV() { nu_div(p.w, x, y) } else { nu_mod(p.w, x, y) }
    }
    p.m.bad = true
    return 0
}

// 0 = false, 1 = true, 2 = too much work
fn mv_true(mut p: Prover, n: int) -> int {
    let k = p.t.k.d[n]
    let a = p.t.a.d[n]
    let b = p.t.b.d[n]
    p.m.fuel -= 1
    if p.m.fuel < 0 { p.m.bad = true }
    if p.m.bad { return 2 }
    if k == X_NOT() {
        let t = mv_true(p, a)
        return if t == 2 { 2 } else { 1 - t }
    }
    if k == X_BOTH() || k == X_EITHER() {
        let stop = b2i(k == X_EITHER())
        let left = mv_true(p, a)
        if left == stop { return left }
        let right = mv_true(p, b)
        if right == stop || left != 2 { return right }
        return 2
    }
    if k == X_ALL() || k == X_ANY() { return mv_all(p, n) }
    let x = mv_num(p, a)
    let y = mv_num(p, b)
    if p.m.bad { return 2 }
    if k == X_LE() { return b2i(!nu_less(p.w, y, x)) }
    if k == X_LT() { return b2i(nu_less(p.w, x, y)) }
    if k == X_EQ() { return b2i(x == y) }
    p.m.bad = true
    return 2
}

fn mv_all(mut p: Prover, n: int) -> int {
    let all = p.t.k.d[n] == X_ALL()
    mut x = mv_num(p, p.t.b.d[n])
    let end = mv_num(p, p.t.c.d[n])
    ints_push(p.m.en, p.t.a.d[n])
    ints_push(p.m.ev, 0)
    let at = p.m.ev.n - 1
    mut r = b2i(all)
    while nu_less(p.w, x, end) && !p.m.bad {
        p.m.ev.d[at] = x
        let t = mv_true(p, p.t.d.d[n])
        if t == 2 { p.m.bad = true }
        if t == b2i(!all) {
            r = t
            if all && p.m.all == 0 {
                p.m.all = n
                p.m.witness = x
            }
            break
        }
        x = nu_add(p.w, x, 1)
    }
    p.m.en.n = at
    p.m.ev.n = at
    if p.m.bad { return 2 }
    return r
}

fn mv_begin(mut p: Prover, fuel: int) {
    p.m.fuel = fuel
    p.m.edge = 0
    p.m.bad = false
    p.m.all = 0
    p.m.en.n = 0
    p.m.ev.n = 0
    p.w.bad = false
}

// The model breaks nothing that the search looks at. Is it a counterexample? True: no, but there is a case that may help
fn mv_try(mut p: Prover) -> bool {
    p.b.score = 1000
    if p.b.quick { return false }
    mv_keep(p)
    mv_begin(p, 20000)
    p.m.edge = p.b.edge
    let g = mv_true(p, p.b.goal)
    p.m.edge = 0
    if p.m.bad || p.w.bad { p.b.quant = true }
    if g == 1 { p.b.nonlin = true }
    if g != 0 { return false }
    mut i = 0
    while i < p.it.kind.n {
        if p.it.head.d[i] == i && p.it.live.d[i] != 2 {
            mv_begin(p, 20000)
            mut t = 1
            let guard = if p.it.cand.d[i] == 0 { 0 } else { p.fc.tr.guard.d[p.it.fact.d[i]] }
            if guard != 0 { t = mv_true(p, guard) }
            t = if t == 1 { mv_true(p, p.it.node.d[i]) } else { if t == 0 { 1 } else { 2 } }
            p.spent += (20000 - p.m.fuel) >> 4
            if t == 0 && p.m.all != 0 { if mv_witness(p) { return true } }
            if t != 1 || p.w.bad {
                if t == 0 { p.b.nonlin = true } else { p.b.quant = true }
                return false
            }
        }
        i += 1
    }
    p.b.found = true
    return false
}

// A "for all" is false for one number: an instance for an atom with this value, else for the number
fn mv_witness(mut p: Prover) -> bool {
    mut x = 0
    mut c = 0
    while c < p.c.n && x == 0 {
        if p.c.val[c] == p.m.witness && p.a.k.d[p.c.atom[c]] != PK_APP() { x = ao_sum(p, p.c.atom[c]) }
        c += 1
    }
    if x == 0 { x = lc_const(p, p.m.witness) }
    mut i = 0
    while i < p.kn.f.n {
        let f = p.kn.f.d[i]
        if f > 0 {
            if p.a.k.d[f] == PK_ALL() && p.a.x.d[f] == p.m.all && !tg_done(p, f, x, 0) {
                ca_offer(p, 70, CA_USE(), f, p.kn.ref.d[i], x, 0)
                return true
            }
        }
        i += 1
    }
    i = 0
    while i < p.it.kind.n {
        let v = p.it.v.d[i]
        if p.it.kind.d[i] == 2 && v > 0 && p.it.live.d[i] == 0 {
            if p.a.k.d[v] == PK_ALL() && p.a.x.d[v] == p.m.all && !tg_done(p, v, x, 0) {
                ca_offer(p, 70, CA_USE(), v, 0 - 1 - i, x, 0)
                return true
            }
        }
        i += 1
    }
    return false
}

// ---- questions --------------------------------------------------------------------------------------
fn aq_begin(mut p: Prover, steps: int, order: int) {
    p.stamp += 1
    p.start = p.stamp
    nu_back(p.w, p.w.base)
    p.w.count = 0
    p.spent = 0
    p.limit = steps
    p.wide = false
    p.b.order = order
    p.b.found = false
    p.b.nonlin = false
    p.b.quant = false
    p.b.deepest = false
    p.b.quick = false
    p.b.loose = false
    p.b.sub = 0
    p.b.young = 0
    p.b.edge = 0
    p.g.gk.n = 0
    p.g.gx.n = 0
    p.g.gy.n = 0
    p.g.gz.n = 0
    p.g.gn.n = 0
    p.g.gm.n = 0
    p.g.gs.n = 0
    p.g.gi.n = 0
    p.g.lw.n = 0
    p.g.lr.n = 0
    p.g.qk.n = 0
    p.g.qa.n = 0
    p.g.qb.n = 0
    p.g.qc.n = 0
    p.g.qd.n = 0
    p.g.qm.n = 0
    p.g.qw.n = 0
    p.g.kid.n = 0
    p.g.kidg.n = 0
    p.g.st.n = 0
    p.g.todo.n = 0
    pg_new(p, 0, 0, 0, 0, 0)
    pf_new(p, 0, 0, 0, 0, 0, 0, 0)
}

fn aq_end(mut p: Prover, atoms: int, sums: int) {
    hs_undo(p, 0, 0, 0, 0, 0, 0)
    p.tg.all.n = 0
    p.tg.at.n = 0
    p.tg.n.n = 0
    p.tg.body.n = 0
    p.tg.xb.n = 0
    p.tg.f.n = 0
    p.tg.rest.n = 0
    p.tg.sign.n = 0
    p.news = 0
    aq_sums(p, sums)
    lcs_back(p.s, sums)
    atoms_back(p.a, atoms)
    va_begin(p)
}

// Atoms that stay must not remember sums that go
fn aq_sums(mut p: Prover, sums: int) {
    mut i = sums
    while i < p.s.at.n {
        if p.s.n.d[i] == 1 {
            let a = p.s.atom.d[p.s.at.d[i]]
            if p.a.sum.d[a] == i { p.a.sum.d[a] = 0 }
        }
        i += 1
    }
}

// In the goal of an edge the unknowns of its head mean the values that go along it
fn aq_names(mut p: Prover, edge: int) -> bool {
    let l = p.lp.eh.d[edge]
    let at = p.fc.hd.vat.d[l]
    p.b.edge = edge
    p.b.head = l
    p.b.young = p.t.k.n
    mut i = 0
    mut names = 0
    while i < p.fc.hd.vn.d[l] {
        let x = p.fc.hd.vars.d[at + i]
        let v = p.nd.val.d[p.fc.hd.next.d[p.fc.hd.nat.d[edge] + i]]
        if v == 0 { return false }
        p.b.young = min2(p.b.young, x)
        names = va_name(p, x, v, names)
        i += 1
    }
    p.b.sub = names
    return true
}

// One question at the present place. edge != 0: the goal is a candidate, asked for this edge
fn aq_once(mut p: Prover, goal: int, steps: int, order: int, edge: int) -> int {
    let atoms = p.a.k.n
    let sums = p.s.at.n
    aq_begin(p, steps, order)
    p.b.goal = goal
    mut v = 0
    if edge == 0 { v = p.nd.val.d[goal] } else { if aq_names(p, edge) { v = va_node(p, goal, p.b.sub) } }
    if p.bad || p.w.bad { v = 0 }
    va_begin(p)
    mut q = 0
    let g = pg_new(p, GK_GOAL(), 0, 0, 0, 0)
    if v == 0 { p.b.nonlin = true } else {
        am_form(p, 0 - v, g)
        if p.it.wrong != 0 && p.r.clash == 0 {
            // this place cannot be reached: a fact is false
            ints_push(p.g.lw, 1)
            ints_push(p.g.lr, fa_place(p, p.it.wrong - 1) + b2i(p.it.kind.d[p.it.wrong - 1] == 1 && nu_sign(p.w, p.s.k.d[p.it.v.d[p.it.wrong - 1]]) > 0))
            q = pf_new(p, 0, 0, 1, 0, 0, 0, 0)
        } else { q = hs_search(p, 0) }
    }
    mut r = PV_UNKNOWN()
    p.why = UN_NONE()
    if q != 0 {
        mut fine = pc_text(p, q)
        p.b.loose = edge != 0 || aq_loose(p)
        if fine && !p.b.loose { fine = cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.fc.here, goal) }
        if fine {
            p.cert = pc_keep(p, goal)
            r = PV_PROVED()
        } else {
            p.ce.refused += 1
            p.why = UN_REFUSED()
        }
    } else {
        if p.b.found { r = PV_REFUTED() } else {
            if p.spent > p.limit && !p.wide { r = PV_BUDGET() } else {
                p.why = if p.wide { UN_WIDE() } else { if p.b.deepest { UN_DEEP() } else { if p.b.nonlin { UN_LINEAR() } else { UN_QUANT() } } }
            }
        }
    }
    aq_end(p, atoms, sums)
    return r
}

// Does the certificate use candidates that are not invariants yet? Then the checker cannot accept it now
fn aq_loose(p: Prover) -> bool {
    mut i = 0
    while i < p.ct.cands.n {
        if p.ct.cands.d[i] != 0 { if p.fc.hd.ok.d[p.ct.cands.d[i]] != 1 { return true } }
        i += 1
    }
    return false
}

fn aq_ask(mut p: Prover, goal: int, steps: int, edge: int) -> int {
    if pa_find(p, goal, edge) { return PV_PROVED() }
    if p.ce.past.only {
        p.spent = 1
        return PV_BUDGET()
    }
    fa_load(p)
    let r = aq_once(p, goal, steps, 1, edge)
    if r == PV_PROVED() || r == PV_REFUTED() || !aq_all(p, goal, 0) { return r }
    let spent = p.spent
    if spent >= steps { return r }
    let again = aq_once(p, goal, steps - spent, 2, edge)              // the greatest example instead of the least one
    p.spent += spent
    return again
}

// Does the goal follow from the facts at the present position?
fn pv_ask(mut p: Prover, goal: int, steps: int) -> int {
    mut spent = 0
    mut r = PV_BUDGET()
    mut open = true
    while open && spent <= steps {
        r = aq_ask(p, goal, steps - spent, 0)
        spent += p.spent
        open = r == PV_PROVED() && p.b.loose
        if open {
            // candidates were used: they have to be proved now. When one of them is wrong, the question is asked again without it
            let c = p.cert
            let fine = lu_settle(p, c, steps - spent)
            spent += p.lp.spent
            if fine {
                open = false
                if pv_check(p, c) { pc_used(p, c) } else {
                    if pa_drop(p, c) {
                        open = true
                        r = PV_BUDGET()
                    } else {
                        p.ce.refused += 1
                        p.why = UN_REFUSED()
                        r = PV_UNKNOWN()
                    }
                }
            } else { r = PV_BUDGET() }
        }
    }
    p.spent = spent
    if r == PV_PROVED() { pa_note(p, p.cert, 0) }
    return r
}

fn aq_all(p: Prover, n: int, deep: int) -> bool {
    let k = p.t.k.d[n]
    if k == X_ALL() || k == X_ANY() { return true }
    if k == X_NOT() { return aq_all(p, p.t.a.d[n], deep) }
    if (k == X_BOTH() || k == X_EITHER()) && deep < 30 {
        if aq_all(p, p.t.a.d[n], deep + 1) { return true }
        return aq_all(p, p.t.b.d[n], deep + 1)
    }
    return false
}

// Value of a term in the last counterexample, as a number of the table p.w
fn pv_value(mut p: Prover, t: int) -> int {
    mv_begin(p, 100000)
    return mv_num(p, t)
}

// ---- limits without facts ------------------------------------------------------------------------------
// Smallest and largest value of a term, from the limits of its unknowns alone: terms, 0 = no limit
fn pv_low(mut p: Prover, t: int) -> int {
    va_begin(p)
    let v = li_low(p, t, 0)
    if p.m.bad || p.w.bad { return 0 }
    return t_num(p, v)
}
fn pv_high(mut p: Prover, t: int) -> int {
    va_begin(p)
    let v = li_high(p, t, 0)
    if p.m.bad || p.w.bad { return 0 }
    return t_num(p, v)
}

// The limit; p.m.bad = there is none
fn li_low(mut p: Prover, n: int, deep: int) -> int { return li_side(p, n, deep, true) }
fn li_high(mut p: Prover, n: int, deep: int) -> int { return li_side(p, n, deep, false) }

fn li_none(mut p: Prover) -> int {
    p.m.bad = true
    return 0
}

fn li_side(mut p: Prover, n: int, deep: int, low: bool) -> int {
    let k = p.t.k.d[n]
    let a = p.t.a.d[n]
    let b = p.t.b.d[n]
    let more = deep + 1
    p.m.bad = false
    if deep > 12 || n == 0 { return li_none(p) }
    if k == X_INT() { return nu_pack(p.w, a, b) }
    if k == X_VAR() || k == X_FUN() {
        let limit = if low { b } else { p.t.c.d[n] }
        if limit == 0 { return li_none(p) }
        return li_side(p, limit, more, low)
    }
    if k == X_APP() { return if p.t.k.d[a] == X_FUN() { li_side(p, a, more, low) } else { li_none(p) } }
    if k == X_ADD() || k == X_SUB() {
        let x = li_side(p, a, more, low)
        if p.m.bad { return 0 }
        let y = li_side(p, b, more, if k == X_ADD() { low } else { !low })
        if p.m.bad { return 0 }
        return nu_add(p.w, x, if k == X_ADD() { y } else { nu_neg(p.w, y) })
    }
    if k == X_MIN() || k == X_MAX() || k == X_IF() { return li_choice(p, k, if k == X_IF() { b } else { a }, if k == X_IF() { p.t.c.d[n] } else { b }, more, low) }
    if k == X_MUL() { return li_product(p, a, b, more, low) }
    if (k == X_DIV() || k == X_MOD()) && t_is_int(p, b) {
        if nu_sign(p.w, t_number(p, b)) > 0 {
            if k == X_MOD() { return if low { 0 } else { nu_add(p.w, t_number(p, b), 0 - 1) } }
            let q = li_side(p, a, more, low)
            if p.m.bad { return 0 }
            return nu_div(p.w, q, t_number(p, b))
        }
    }
    if k == X_AND() {
        // bits of both: between zero and the side that is not negative
        let one = li_low(p, a, more)
        let first = !p.m.bad && nu_sign(p.w, one) >= 0
        let two = li_low(p, b, more)
        let second = !p.m.bad && nu_sign(p.w, two) >= 0
        if !first && !second { return li_none(p) }
        p.m.bad = false
        if low { return 0 }
        return li_high(p, if first { a } else { b }, more)
    }
    return li_none(p)
}

// One of two values; for a minimum one low limit is not enough, one high limit is
fn li_choice(mut p: Prover, k: int, a: int, b: int, deep: int, low: bool) -> int {
    let x = li_side(p, a, deep, low)
    let no_x = p.m.bad
    let y = li_side(p, b, deep, low)
    let no_y = p.m.bad
    let enough = (k == X_MIN() && !low) || (k == X_MAX() && low)
    p.m.bad = false
    if no_x && no_y { return li_none(p) }
    if no_x || no_y {
        if !enough { return li_none(p) }
        return if no_x { y } else { x }
    }
    let smaller = if nu_less(p.w, x, y) { x } else { y }
    let bigger = if nu_less(p.w, x, y) { y } else { x }
    if k == X_MIN() { return smaller }
    if k == X_MAX() { return bigger }
    return if low { smaller } else { bigger }
}

fn li_product(mut p: Prover, a: int, b: int, deep: int, low: bool) -> int {
    let al = li_low(p, a, deep)
    if p.m.bad { return 0 }
    let bl = li_low(p, b, deep)
    if p.m.bad { return 0 }
    if low && nu_sign(p.w, al) >= 0 && nu_sign(p.w, bl) >= 0 { return nu_mul(p.w, al, bl) }
    let ah = li_high(p, a, deep)
    if p.m.bad { return 0 }
    let bh = li_high(p, b, deep)
    if p.m.bad { return 0 }
    mut best = nu_mul(p.w, al, bl)
    mut i = 1
    while i < 4 {
        let v = nu_mul(p.w, if i == 2 { al } else { ah }, if i == 1 { bl } else { bh })
        if (low && nu_less(p.w, v, best)) || (!low && nu_less(p.w, best, v)) { best = v }
        i += 1
    }
    return best
}

// ---- text -------------------------------------------------------------------------------------------------
// A term or formula as the author would write it. level: 0 anything, 1 inside || and &&, 2 comparisons, 3 inside +, 4 inside *
fn pv_put_term(mut o: Bytes, mut p: Prover, n: int, names: Names) { tx_node(o, p, n, names, 0) }

fn tx_pair(mut o: Bytes, mut p: Prover, a: int, sign: str, b: int, names: Names, left: int, right: int) {
    tx_node(o, p, a, names, left)
    put_str(o, sign)
    tx_node(o, p, b, names, right)
}

fn tx_name(mut o: Bytes, names: Names, name: int) { if name >= 0 && name < names.start.n { put_name(o, names, name) } else { put_str(o, "?") } }

fn tx_node(mut o: Bytes, mut p: Prover, n: int, names: Names, level: int) {
    let k = p.t.k.d[n]
    let a = p.t.a.d[n]
    let b = p.t.b.d[n]
    if n == 0 {
        put_str(o, "?")
        return
    }
    if k == X_INT() {
        nu_put(o, p.w, nu_pack(p.w, a, b))
        return
    }
    if k == X_VAR() || k == X_FUN() || k == X_IDX() {
        tx_name(o, names, a)
        return
    }
    if k == X_NOT() {
        tx_not(o, p, a, names, level)
        return
    }
    if k == X_APP() || k == X_SET() || k == X_PART() || k == X_LIST() || k == X_MIN() || k == X_MAX() {
        tx_call(o, p, n, names)
        return
    }
    let own = if k == X_MUL() || k == X_DIV() || k == X_MOD() { 4 } else { if k == X_ADD() || k == X_SUB() || k == X_AND() { 3 } else { if k == X_LE() || k == X_LT() || k == X_EQ() { 2 } else { 1 } } }
    let open = own < level || (own == 1 && level == 1)
    if open { put(o, 40) }
    if k == X_ADD() { tx_pair(o, p, a, " + ", b, names, 3, 4) }
    if k == X_SUB() {
        if t_is(p, a, 0) {
            put(o, 45)
            tx_node(o, p, b, names, 5)
        } else { tx_pair(o, p, a, " - ", b, names, 3, 4) }
    }
    if k == X_MUL() { tx_pair(o, p, a, " * ", b, names, 4, 5) }
    if k == X_DIV() { tx_pair(o, p, a, " / ", b, names, 4, 5) }
    if k == X_MOD() { tx_pair(o, p, a, " % ", b, names, 4, 5) }
    if k == X_AND() { tx_pair(o, p, a, " & ", b, names, 5, 5) }
    if k == X_LE() { tx_pair(o, p, a, " <= ", b, names, 3, 3) }
    if k == X_LT() { tx_pair(o, p, a, " < ", b, names, 3, 3) }
    if k == X_EQ() { tx_pair(o, p, a, " == ", b, names, 3, 3) }
    if k == X_BOTH() { tx_pair(o, p, a, " && ", b, names, 1, 1) }
    if k == X_EITHER() {
        if p.t.k.d[a] == X_NOT() { tx_pair(o, p, p.t.a.d[a], " ==> ", b, names, 1, 1) } else { tx_pair(o, p, a, " || ", b, names, 1, 1) }
    }
    if k == X_IF() || k == X_PICK() {
        put_str(o, "if ")
        tx_node(o, p, a, names, 0)
        put_str(o, " { ")
        tx_node(o, p, b, names, 0)
        put_str(o, " } else { ")
        tx_node(o, p, p.t.c.d[n], names, 0)
        put_str(o, " }")
    }
    if k == X_ALL() || k == X_ANY() {
        put_str(o, if k == X_ALL() { "forall " } else { "exists " })
        tx_name(o, names, p.t.a.d[a])
        put_str(o, " in ")
        tx_pair(o, p, b, "..", p.t.c.d[n], names, 3, 3)
        put_str(o, ": ")
        tx_node(o, p, p.t.d.d[n], names, 0)
    }
    if open { put(o, 41) }
}

fn tx_not(mut o: Bytes, mut p: Prover, a: int, names: Names, level: int) {
    let k = p.t.k.d[a]
    if k == X_EQ() || k == X_LE() || k == X_LT() {
        if level > 2 { put(o, 40) }
        tx_pair(o, p, p.t.a.d[a], if k == X_EQ() { " != " } else { if k == X_LE() { " > " } else { " >= " } }, p.t.b.d[a], names, 3, 3)
        if level > 2 { put(o, 41) }
        return
    }
    put(o, 33)
    tx_node(o, p, a, names, 5)
}

fn tx_call(mut o: Bytes, mut p: Prover, n: int, names: Names) {
    let k = p.t.k.d[n]
    let a = p.t.a.d[n]
    let b = p.t.b.d[n]
    if k == X_MIN() || k == X_MAX() {
        put_str(o, if k == X_MIN() { "min(" } else { "max(" })
        tx_pair(o, p, a, ", ", b, names, 0, 0)
        put(o, 41)
        return
    }
    tx_node(o, p, a, names, 5)
    if k == X_LIST() {
        if b != 0 {
            put_str(o, ", ")
            tx_node(o, p, b, names, 0)
        }
        return
    }
    // the content of a run has a length, other functions have none
    let run = k != X_APP() || t_len(p, a) != 0
    put(o, if run { 91 } else { 40 })
    tx_node(o, p, b, names, 0)
    if k == X_SET() {
        put_str(o, " := ")
        tx_node(o, p, p.t.c.d[n], names, 0)
    }
    if k == X_PART() { put_str(o, "..") }
    put(o, if run { 93 } else { 41 })
}

// The values of the unknowns with a name in the last counterexample: i = 0, n = 1
fn pv_put_model(mut o: Bytes, mut p: Prover, names: Names) {
    mut n = 1
    mut first = true
    while n < p.t.k.n {
        if p.t.k.d[n] == X_VAR() && p.m.at.d[n] == p.m.round && p.t.a.d[n] > 0 {
            if !first { put_str(o, ", ") }
            first = false
            tx_name(o, names, p.t.a.d[n])
            put_str(o, " = ")
            nu_put(o, p.w, p.m.now.d[n])
        }
        n += 1
    }
    mut i = 0
    while i < p.m.f.n {
        if p.t.a.d[p.m.f.d[i]] > 0 && p.m.two.d[i] == 0 {
            if !first { put_str(o, ", ") }
            first = false
            tx_name(o, names, p.t.a.d[p.m.f.d[i]])
            let run = t_len(p, p.m.f.d[i]) != 0
            put(o, if run { 91 } else { 40 })
            nu_put(o, p.w, p.m.x.d[i])
            put_str(o, if run { "] = " } else { ") = " })
            nu_put(o, p.w, p.m.v.d[i])
        }
        i += 1
    }
}
