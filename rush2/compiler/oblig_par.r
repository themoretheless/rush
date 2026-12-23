// par for: do two rounds ever use the same element? (spec 5.2, 4.3)
//
// While the body is walked, every index and every part [a..b] is written down with the position where it is evaluated (pr_note). When the loops around
// have found their invariants (ob_solve), pr_judge takes every variable from outside whose elements the body writes. Each of its places in the text has
// to be such an element. For a write of one round and any access of another one: the facts at the first position hold, the facts at the second hold
// for a copy of everything that belongs to a round (pr_twin), the counters differ, and then some index on the way to the element differs as well.
//
//     proved    apart_proved(f, loop, local) in low_about.r: the rounds may run at the same time, as far as this variable is concerned
//     E0701     two of the first rounds certainly run and certainly use the same element
//     neither   nobody knows; the loop runs in order on one thread, which is its meaning
//
// Counting, h[e] += v with no other use of h, is no meeting: each thread has its own h (spec 5.2).

struct Apart {
    node: Ints, a: Ints, b: Ints, at: Ints,          // index or part: its node, position or [a, b), node of the facts; b = 0: one element
    lp: Ints, born: Ints,                            // par loops of this body, and how many names there were before each
    old: Ints, new: Ints, names: int, fuel: int,     // pr_twin: unknowns of a round and their copies
    occ: Ints, link: Ints                            // accesses of one variable: start and count in link, 1 = write, node; link: nodes of its indices
}
fn apart_new() -> Apart {
    return Apart { node: ints_new(16), a: ints_new(16), b: ints_new(16), at: ints_new(16), lp: ints_new(16), born: ints_new(16),
                   old: ints_new(16), new: ints_new(16), names: 0, fuel: 0, occ: ints_new(16), link: ints_new(16) }
}
fn pr_reset(mut o: Ob) {
    o.lp.apt.node.n = 0 ; o.lp.apt.a.n = 0 ; o.lp.apt.b.n = 0 ; o.lp.apt.at.n = 0
    o.lp.apt.lp.n = 0 ; o.lp.apt.born.n = 0
}

// Loop q begins
fn pr_open(f: Front, mut o: Ob, q: int) {
    if o.x.quiet != 0 || o.x.cl != 0 || o.x.act != 0 || !ob_is_par(f, o.lp.rec.d[q]) { return }
    ints_push(o.lp.apt.lp, q)
    ints_push(o.lp.apt.born, o.nk.n)
}
fn pr_note(mut o: Ob, n: int, a: int, b: int) {
    if o.lp.apt.lp.n == 0 || o.x.quiet != 0 || o.x.cl != 0 || o.x.nq != 0 || o.x.dead != 0 || o.x.act != 0 { return }
    ints_push(o.lp.apt.node, n)
    ints_push(o.lp.apt.a, a)
    ints_push(o.lp.apt.b, b)
    ints_push(o.lp.apt.at, o.x.here)
}

// ---- which elements the body uses ----------------------------------------------------------------------------------------------------------------
// The variable from outside of loop n at the root of the access x, -1 = x is something else
fn pr_root(f: Front, n: int, x0: int) -> int {
    mut x = x0
    mut on = true
    while on {
        let k = f.ast.k.d[x]
        on = (k == N_INDEX() && f.ast.rf.d[x] == 0) || (k == N_FIELD() && f.ast.a.d[x] != 0 && rk(f.ast.rf.d[x]) == RK_FIELD()) || k == N_TUPAT()
        if on { x = f.ast.a.d[x] }
    }
    if f.ast.k.d[x] != N_NAME() || rk(f.ast.rf.d[x]) != RK_LOCAL() { return 0 - 1 }
    let v = rnum(f.ast.rf.d[x])
    let from = f.lo.node.d[v]
    if from != 0 && f.ast.at.d[from] >= f.ast.at.d[n] && f.ast.to.d[from] <= f.ast.to.d[n] { return 0 - 1 }
    return v
}

// Fills occ with the accesses of variable v in loop n. false = some use of it is no element of it
fn pr_uses(mut f: Front, mut o: Ob, n: int, v: int) -> bool {
    o.lp.apt.occ.n = 0
    o.lp.apt.link.n = 0
    let base = o.sm.todo.n
    mut good = true
    ints_push(o.sm.todo, 4 * f.ast.c.d[n])
    while o.sm.todo.n > base {
        o.sm.todo.n -= 1
        let w = o.sm.todo.d[o.sm.todo.n]
        let x = w >> 2
        // 1 = it is written, 2 = only counted, op=
        let how = w & 3
        let k = f.ast.k.d[x]
        if pr_root(f, n, x) == v { if !pr_access(f, o, x, how) { good = false } } else {
            let from = o.wk.n
            kids(f.ast, o.wk, x)
            for i in irange(from, o.wk.n) {
                let c = o.wk.d[i]
                mut much = 0
                if k == N_ASSIGN() && c == f.ast.a.d[x] { much = if f.ast.b.d[x] == 0 { 1 } else { 2 } }
                if k == N_MUT() { much = 1 }
                if k == N_TUPLE() { much = how }
                if (k == N_INDEX() || k == N_FIELD() || k == N_TUPAT()) && c == f.ast.a.d[x] { much = how }
                // How many elements there are no round changes: the variable is no place of a whole write, or `good` is false anyway
                let size = k == N_CALL() && c == f.ast.a.d[x] && pr_asks_size(f, o, x, n, v)
                if !size { ints_push(o.sm.todo, 4 * c + much) }
            }
            o.wk.n = from
            // A closure may run at any time, and the receiver of a method may be changed by it
            if k == N_CALL() && rk(f.ast.rf.d[x]) == RK_METHOD() {
                let r = ob_before_dot(f, x)
                if pr_root(f, n, r) == v && param_mut(f, rnum(f.ast.rf.d[x]), 0) { ints_push(o.sm.todo, 4 * r + 1) }
            }
            if k == N_CLOSURE() && pr_within(f, o, n, x, v) { good = false }
        }
    }
    return good
}
fn pr_asks_size(mut f: Front, mut o: Ob, x: int, n: int, v: int) -> bool {
    if rk(f.ast.rf.d[x]) != RK_METHOD() { return false }
    let d = rnum(f.ast.rf.d[x])
    let k = know_of(f, o, d)
    return (k == KN_LEN() || k == KN_IS_EMPTY()) && pkg_of(f, d) == 1 && pr_root(f, n, ob_before_dot(f, x)) == v && f.ast.k.d[ob_before_dot(f, x)] == N_NAME()
}
fn pr_within(mut f: Front, mut o: Ob, n: int, x: int, v: int) -> bool {
    let base = o.wk.n
    ints_push(o.wk, x)
    mut found = false
    while o.wk.n > base {
        o.wk.n -= 1
        let y = o.wk.d[o.wk.n]
        if pr_root(f, n, y) == v { found = true }
        kids(f.ast, o.wk, y)
    }
    return found
}
// Access x: the indices from the root outwards
fn pr_access(mut f: Front, mut o: Ob, x: int, how: int) -> bool {
    let from = o.lp.apt.link.n
    mut y = x
    while f.ast.k.d[y] != N_NAME() {
        if f.ast.k.d[y] == N_INDEX() {
            let list = f.ast.b.d[y]
            if list_len(f.ast, list) != 1 { return false }
            ints_push(o.lp.apt.link, y)
            // What stands in the brackets may use the variable as well
            let i = list_at(f.ast, list, 0)
            if f.ast.k.d[i] == N_RANGE() {
                if f.ast.a.d[i] != 0 { ints_push(o.sm.todo, 4 * f.ast.a.d[i]) }
                if f.ast.b.d[i] != 0 { ints_push(o.sm.todo, 4 * f.ast.b.d[i]) }
            } else { ints_push(o.sm.todo, 4 * i) }
        }
        y = f.ast.a.d[y]
    }
    let count = o.lp.apt.link.n - from
    if count == 0 { return false }
    for i in irange(0, count / 2) {
        let t = o.lp.apt.link.d[from + i]
        o.lp.apt.link.d[from + i] = o.lp.apt.link.d[from + count - 1 - i]
        o.lp.apt.link.d[from + count - 1 - i] = t
    }
    ints_push(o.lp.apt.occ, from) ; ints_push(o.lp.apt.occ, count) ; ints_push(o.lp.apt.occ, how) ; ints_push(o.lp.apt.occ, x)
    return true
}

// The only record of node n, -1 = there is none or there are several
fn pr_record(o: Ob, n: int) -> int {
    mut r = 0 - 1
    for i in irange(0, o.lp.apt.node.n) { if o.lp.apt.node.d[i] == n { if r >= 0 { return 0 - 1 } ; r = i } }
    return r
}

// ---- the copy of a round -----------------------------------------------------------------------------------------------------------------------------
// t for another round: unknowns that were born in the round get a copy, everything older is the same for both. 0 = it cannot be written
fn pr_twin(mut o: Ob, t: int) -> int {
    o.lp.apt.fuel -= 1
    if t == 0 || o.lp.apt.fuel < 0 { return 0 }
    let k = o.p.t.k.d[t]
    let a0 = o.p.t.a.d[t]
    let b0 = o.p.t.b.d[t]
    let c0 = o.p.t.c.d[t]
    if k == X_INT() || t == f_true(o.p) || t == f_false(o.p) { return t }
    if k == X_VAR() || k == X_FUN() {
        if a0 < o.lp.apt.names { return t }
        for i in irange(0, o.lp.apt.old.n) { if o.lp.apt.old.d[i] == t { return o.lp.apt.new.d[i] } }
        let lo = if b0 == 0 { 0 } else { pr_twin(o, b0) }
        let hi = if c0 == 0 { 0 } else { pr_twin(o, c0) }
        let name = ob_name(o, 0, 0, 0)
        let twin = if k == X_VAR() { t_var(o.p, name, lo, hi) } else { t_run(o.p, name, lo, hi, 0) }
        ints_push(o.lp.apt.old, t)
        ints_push(o.lp.apt.new, twin)
        return twin
    }
    if k == X_APP() {
        let g = pr_twin(o, a0)
        if g == 0 || b0 == 0 { return 0 }
        if o.p.t.b.d[b0] != 0 { return 0 }
        let i = pr_twin(o, o.p.t.a.d[b0])
        return if i == 0 { 0 } else { t_at(o.p, g, i) }
    }
    if k == X_IDX() || k == X_ALL() || k == X_ANY() || k == X_PICK() || k == X_SET() || k == X_PART() || k == X_LIST() { return 0 }
    let a = pr_twin(o, a0)
    if a == 0 { return 0 }
    if k == X_NOT() { return f_not(o.p, a) }
    let b = pr_twin(o, b0)
    if b == 0 { return 0 }
    let c = if k == X_IF() { pr_twin(o, c0) } else { 1 }
    return if c == 0 { 0 } else { pr_same_shape(o, k, a, b, c) }
}
fn pr_same_shape(mut o: Ob, k: int, a: int, b: int, c: int) -> int {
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
    if k == X_IF() { return t_if(o.p, a, b, c) }
    return 0
}

// The facts between position `at` and the head of loop q, for the other round
fn pr_copy_facts(mut o: Ob, q: int, at: int) {
    let from = o.wk.n
    mut c = at
    while c > o.lp.head.d[q] { ints_push(o.wk, c) ; c = o.fc.up.d[c] }
    let end = o.wk.n
    mut i = end - 1
    while i >= from {
        let n = o.wk.d[i]
        let g = pr_twin(o, o.fc.g.d[n])
        if g != 0 {
            if o.fc.f.d[n] > 0 { let x = pr_twin(o, o.fc.f.d[n]) ; if x != 0 { ob_fact(o, f_implies(o.p, g, x)) } } else {
                // The head of a loop inside: what every round of it keeps
                let l = o.lp.l.d[0 - 1 - o.fc.f.d[n]]
                let mark = o.wk.n
                if l > 0 { pv_alive(o.p, l, o.wk) }
                for m in irange(mark, o.wk.n) { let y = pr_twin(o, o.wk.d[m]) ; if y != 0 { ob_fact(o, f_implies(o.p, g, y)) } }
                o.wk.n = mark
            }
        }
        i -= 1
    }
    o.wk.n = from
}

// Indices r (of this round) and s (of the other one, its copy) mean different elements
fn pr_differ(mut o: Ob, r: int, s: int) -> int {
    let a = o.lp.apt.a.d[r]
    let b = o.lp.apt.b.d[r]
    let c = pr_twin(o, o.lp.apt.a.d[s])
    if c == 0 { return f_false(o.p) }
    let one = t_int(o.p, 1)
    let to = if b == 0 { t_add(o.p, a, one) } else { b }
    mut end = 0
    if o.lp.apt.b.d[s] == 0 { end = t_add(o.p, c, one) } else { end = pr_twin(o, o.lp.apt.b.d[s]) }
    if end == 0 { return f_false(o.p) }
    if b == 0 && o.lp.apt.b.d[s] == 0 { return f_ne(o.p, a, c) }
    // One of the parts may be empty
    return f_or(o.p, f_or(o.p, f_le(o.p, to, c), f_le(o.p, end, a)), f_or(o.p, f_le(o.p, to, a), f_le(o.p, end, c)))
}

// ---- answers ----------------------------------------------------------------------------------------------------------------------------------------------
// Access i writes: does it never meet access j of another round?
fn pr_pair(mut o: Ob, q: int, i: int, j: int) -> bool {
    let li = o.lp.apt.occ.d[4 * i]
    let lj = o.lp.apt.occ.d[4 * j]
    let ni = o.lp.apt.occ.d[4 * i + 1]
    let nj = o.lp.apt.occ.d[4 * j + 1]
    let ri = pr_record(o, o.lp.apt.link.d[li + ni - 1])
    let rj = pr_record(o, o.lp.apt.link.d[lj + nj - 1])
    if ri < 0 || rj < 0 || o.lp.cu.d[q] == 0 { return false }
    let here = o.x.here
    let steps = o.x.steps
    ob_goto(o, o.lp.apt.at.d[ri])
    o.lp.apt.old.n = 0
    o.lp.apt.new.n = 0
    o.lp.apt.fuel = 20000
    let u = o.lp.cu.d[q]
    let twin = pr_twin(o, u)
    ob_fact(o, f_ne(o.p, u, twin))
    pr_copy_facts(o, q, o.lp.apt.at.d[rj])
    mut x = f_false(o.p)
    for m in irange(0, min2(ni, nj)) {
        let r = pr_record(o, o.lp.apt.link.d[li + m])
        let s = pr_record(o, o.lp.apt.link.d[lj + m])
        if r >= 0 && s >= 0 { let d = pr_differ(o, r, s) ; x = f_or(o.p, x, d) }
    }
    let yes = ob_ask(o, x, ST_GOAL() * 4) == PV_PROVED()
    ob_goto(o, here)
    return yes
}

// Are all unknowns in t numbers that the caller chooses: parameters, their fields and lengths?
fn pr_given(mut o: Ob, t: int) -> bool {
    let base = o.wk.n
    ints_push(o.wk, t)
    mut good = true
    mut left = 2000
    while o.wk.n > base {
        o.wk.n -= 1
        left -= 1
        let x = o.wk.d[o.wk.n]
        let k = o.p.t.k.d[x]
        if left < 0 || k == X_FUN() || k == X_APP() || k >= X_ALL() || k == X_IDX() { good = false }
        if k == X_VAR() {
            mut r = o.p.t.a.d[x]
            for i in irange(0, 6) { if o.nk.d[r] == NK_PART() || o.nk.d[r] == NK_LEN() { r = o.na.d[r] } }
            if o.nk.d[r] != NK_LOCAL() { good = false }
        } else { if good && k != X_INT() { for i in irange(0, 3) { let y = if i == 0 { o.p.t.a.d[x] } else { if i == 1 { o.p.t.b.d[x] } else { o.p.t.c.d[x] } } ; if y != 0 { ints_push(o.wk, y) } } } }
    }
    o.wk.n = base
    return good
}

// Rounds first + k and first + m certainly run, reach both accesses and use the same element
fn pr_meet(mut o: Ob, q: int, i: int, j: int, k: int, m: int) -> bool {
    if o.lp.apt.occ.d[4 * i + 1] != 1 || o.lp.apt.occ.d[4 * j + 1] != 1 { return false }
    let r = pr_record(o, o.lp.apt.link.d[o.lp.apt.occ.d[4 * i]])
    let s = pr_record(o, o.lp.apt.link.d[o.lp.apt.occ.d[4 * j]])
    if r < 0 || s < 0 { return false }
    if o.lp.apt.b.d[r] != 0 || o.lp.apt.b.d[s] != 0 { return false }
    let u = o.lp.cu.d[q]
    let first = o.lp.cfrom.d[q]
    let a = t_add(o.p, first, t_int(o.p, k))
    let b = t_add(o.p, first, t_int(o.p, m))
    o.sm.dv.fuel = 4000
    let names = o.lp.apt.names
    let x = ob_in_place(o, o.lp.apt.a.d[r], u, a, names)
    let y = ob_in_place(o, o.lp.apt.a.d[s], u, b, names)
    if x == 0 || y == 0 { return false }
    mut all = f_eq(o.p, x, y)
    for w in irange(0, 2) {
        mut c = if w == 0 { o.lp.apt.at.d[r] } else { o.lp.apt.at.d[s] }
        while c > o.lp.head.d[q] {
            if o.fc.f.d[c] <= 0 { return false }
            let h = ob_in_place(o, f_implies(o.p, o.fc.g.d[c], o.fc.f.d[c]), u, if w == 0 { a } else { b }, names)
            if h == 0 { return false }
            all = f_and(o.p, all, h)
            c = o.fc.up.d[c]
        }
    }
    let here = o.x.here
    ob_goto(o, o.lp.e.at.d[o.lp.edge.d[q]])
    // Nobody gets to the loop at all: then the two do not meet either
    mut yes = ob_ask(o, all, ST_GOAL()) == PV_PROVED() && ob_ask(o, f_false(o.p), ST_QUICK()) != PV_PROVED()
    // Or for some values that a caller may give: then nothing else than these stands in the condition, and it can be true
    if !yes && o.lp.up.d[q] == 0 { if pr_given(o, all) { yes = ob_ask(o, f_not(o.p, all), ST_GOAL()) == PV_REFUTED() } }
    ob_goto(o, here)
    return yes
}

// All par loops of this body whose invariants are known now
fn pr_judge(mut f: Front, mut o: Ob, from: int) {
    if o.lp.apt.lp.n == 0 { return }
    for i in irange(0, o.lp.apt.lp.n) {
        let q = o.lp.apt.lp.d[i]
        if q >= from && o.lp.head.d[q] > 0 {
            o.lp.apt.names = o.lp.apt.born.d[i]
            pr_loop(f, o, q)
        }
    }
}
fn pr_loop(mut f: Front, mut o: Ob, q: int) {
    let n = o.lp.node.d[q]
    if f.ast.k.d[n] != N_FOR() || o.lp.cu.d[q] == 0 { return }
    let lo = info(f, o.x.top, I_LOCALS())
    mut found = false
    mut all = true
    for v in irange(lo, lo + info(f, o.x.top, I_NLOCALS())) {
        let good = pr_uses(f, o, n, v)
        let count = o.lp.apt.occ.n / 4
        mut writes = false
        mut counts = count > 0
        for i in irange(0, count) { if o.lp.apt.occ.d[4 * i + 2] != 0 { writes = true } ; if o.lp.apt.occ.d[4 * i + 2] != 2 { counts = false } }
        if good && writes && count <= 8 { pr_answer(f, o, q, n, v, count, counts) }
        if count > 0 && writes { found = true ; if !apart_proved(f, n, v) { all = false } }
    }
    if found { ob_answer(o, n, GO_APART(), if all { OUT_PROVED() } else { OUT_KEPT() }, 0 - 1) }
}
fn pr_answer(mut f: Front, mut o: Ob, q: int, n: int, v: int, count: int, counts: bool) {
    mut apart = true
    mut bad = 0 - 1
    for i in irange(0, count) {
        for j in irange(0, count) {
            if o.lp.apt.occ.d[4 * i + 2] != 0 && (j >= i || o.lp.apt.occ.d[4 * j + 2] == 0) && apart { if !pr_pair(o, q, i, j) { apart = false ; bad = i * 8 + j } }
        }
    }
    ints_push(f.lo.apart, n) ; ints_push(f.lo.apart, v) ; ints_push(f.lo.apart, b2i(apart))
    if apart || counts || bad < 0 || pkg_of(f, o.x.top) == 1 { return }
    let a = bad / 8
    let b = bad % 8
    for k in irange(0, 3) { for m in irange(k + 1, 4) {
        if bad >= 0 {
            if pr_meet(o, q, a, b, k, m) { pr_error(f, o, q, n, a, b, k, m) ; bad = 0 - 1 } else { if a != b { if pr_meet(o, q, a, b, m, k) { pr_error(f, o, q, n, a, b, m, k) ; bad = 0 - 1 } } }
        }
    } }
}

fn pr_error(mut f: Front, mut o: Ob, q: int, n: int, i: int, j: int, k: int, m: int) {
    let x = o.lp.apt.occ.d[4 * i + 3]
    let y = o.lp.apt.occ.d[4 * j + 3]
    let d = err_at(f, 701, x)
    say(f, "two rounds of this `par for` may use the same element: ")
    pr_round(f, o, q, n, k)
    say(f, if x == y { " and " } else { " writes " })
    if x == y { pr_round(f, o, q, n, m) ; say(f, " both write ") }
    say(f, "`")
    say_node(f, x)
    say(f, "`")
    if x != y { say(f, ", and ") ; pr_round(f, o, q, n, m) ; say(f, " uses the same element in `") ; say_node(f, y) ; say(f, "`") }
    why_node(f, d, n)
    say(f, "a round may write only elements that no other round uses; what all rounds add up belongs into a variable of its own (`sum += x`), counting is `h[e] += 1`")
    let at = f.ast.at.d[n]
    if f.src.text.d[at] == 112 {
        let r = fix(f, d, at, for_at(f, n), 0)
        fix_title(f, r)
        say(f, "run one round after the other")
    }
}
fn pr_round(mut f: Front, mut o: Ob, q: int, n: int, k: int) {
    say(f, "round ")
    let p = f.ast.a.d[n]
    let first = o.lp.cfrom.d[q]
    if f.ast.k.d[p] == P_BIND() && ob_is_num(o, first) { say_name(f, f.ast.a.d[p]) ; say(f, " = ") ; say_int(f, ob_num(o, first) + k) } else { say_int(f, k + 1) }
}
