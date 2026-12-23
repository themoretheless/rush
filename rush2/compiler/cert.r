// Statements about integers and the checker of their proofs.
//
// This file is trusted; the solver (prove.r) is not. A statement is "the facts that hold at this place imply this goal",
// facts and goal are nodes of one table. A certificate is a text of steps that derives a contradiction from the facts and
// the negated goal. The checker reads statement and steps with its own arithmetic and refuses whatever it does not
// understand: an unknown step, a number outside its range, a fact that holds elsewhere, text left over. Its answer true
// means: the goal follows. So a certificate may come from anywhere, a wrong one never proves anything.
//
// How it works. Every node is turned into a value. A numeric value is a sum of products of atoms with coefficients;
// atoms are unknowns and results of operations that are not linear. Atoms with equal content are the same atom, so
// x[i + 1] and x[1 + i] are one thing. What is known on a path is a list of formulas; formulas without alternatives are
// taken apart into inequalities at once. A step adds what follows, or opens one path for each of the cases that together
// cover everything. A path ends when an inequality with a negative constant and no atoms becomes known.

// ---- the table of statements ---------------------------------------------------------
// Children stand before their parents; 0 = nothing. Numbers are integers without limits
struct Terms { k: Ints, a: Ints, b: Ints, c: Ints, d: Ints }

fn X_INT() -> int { return 1 }        // a * 2^62 + b, 0 <= b < 2^62
fn X_VAR() -> int { return 2 }        // unknown number: a = name, b and c = lowest and highest value (terms, 0 = no limit)
fn X_FUN() -> int { return 3 }        // unknown function; a run is a function of the index. a = name, b and c = limits of results (constants or 0), d = length
fn X_IDX() -> int { return 4 }        // variable of a quantifier: a = name
fn X_ADD() -> int { return 5 }
fn X_SUB() -> int { return 6 }
fn X_MUL() -> int { return 7 }
fn X_DIV() -> int { return 8 }        // a / b rounded down for b > 0; for other b something unknown
fn X_MOD() -> int { return 9 }        // a - b * (a / b)
fn X_MIN() -> int { return 10 }
fn X_MAX() -> int { return 11 }
fn X_AND() -> int { return 12 }       // bits of both, two's complement without end
fn X_IF() -> int { return 13 }        // if a { b } else { c }: numbers
fn X_PICK() -> int { return 14 }      // if a { b } else { c }: functions; d = length
fn X_SET() -> int { return 15 }       // function a, but at b its value is c; d = length
fn X_PART() -> int { return 16 }      // the function i -> a(b + i); d = length
fn X_APP() -> int { return 17 }       // function a, list of arguments b
fn X_LIST() -> int { return 18 }      // first argument a, the others b
fn X_LE() -> int { return 20 }
fn X_LT() -> int { return 21 }
fn X_EQ() -> int { return 22 }
fn X_NOT() -> int { return 23 }
fn X_BOTH() -> int { return 24 }
fn X_EITHER() -> int { return 25 }
fn X_ALL() -> int { return 26 }       // for all a with b <= a < c: d
fn X_ANY() -> int { return 27 }       // for some a with b <= a < c: d

fn terms_new() -> Terms {
    mut t = Terms { k: ints_new(1024), a: ints_new(1024), b: ints_new(1024), c: ints_new(1024), d: ints_new(1024) }
    term_new(t, 0, 0, 0, 0, 0)
    return t
}

fn term_new(mut t: Terms, k: int, a: int, b: int, c: int, d: int) -> int {
    ints_push(t.a, a)
    ints_push(t.b, b)
    ints_push(t.c, c)
    ints_push(t.d, d)
    return ints_push(t.k, k)
}

// ---- where facts hold ------------------------------------------------------------------
// The facts of a function are a tree: a fact holds at every place below it. f = its node, up = the place above it, which has a
// smaller number; 0 = the root, no fact. f = -l is the head of loop l: when the formula "guard" (0 = always) holds there, all
// invariants of l hold there
struct FactTree { f: Ints, up: Ints, guard: Ints }

// A head of a loop has unknowns that stand for the values of some variables whenever control arrives there. An edge is a
// place from which control goes to the head, with the values that the variables have then. A candidate is a formula about
// the unknowns of the head and about older ones, which do not change in the loop. A group of candidates becomes invariants
// together: every one is proved on every edge, and these proofs may use the group at the heads that they have passed
struct LoopHeads {
    age: Ints, vat: Ints, vn: Ints, vars: Ints, first: Ints,   // head: a node made just before its unknowns, unknowns, first edge
    place: Ints, nat: Ints, next: Ints, after: Ints,           // edge: place, new values of the unknowns, next edge of this head
    cl: Ints, cf: Ints, ok: Ints, todo: Ints,                  // candidate: head, formula, 1 = invariant, 2 = in the group; edge to prove next
    group: Ints,
    born: Ints,                                                // unknowns that are older than their number: their real age, else 0
    fuel: int
}

fn heads_new() -> LoopHeads {
    mut h = LoopHeads { age: ints_new(16), vat: ints_new(16), vn: ints_new(16), vars: ints_new(64), first: ints_new(16),
                        place: ints_new(32), nat: ints_new(32), next: ints_new(128), after: ints_new(32),
                        cl: ints_new(64), cf: ints_new(64), ok: ints_new(64), todo: ints_new(64), group: ints_new(16), born: ints_new(64), fuel: 0 }
    heads_reset(h)
    return h
}

// Number 0 of heads, edges and candidates means "none"
fn heads_reset(mut h: LoopHeads) {
    h.age.n = 0 ; h.vat.n = 0 ; h.vn.n = 0 ; h.vars.n = 0 ; h.first.n = 0
    h.place.n = 0 ; h.nat.n = 0 ; h.next.n = 0 ; h.after.n = 0
    h.cl.n = 0 ; h.cf.n = 0 ; h.ok.n = 0 ; h.todo.n = 0 ; h.group.n = 0 ; h.born.n = 0
    head_new(h, 0)
    ints_push(h.place, 0)
    ints_push(h.nat, 0)
    ints_push(h.after, 0)
    ints_push(h.cl, 0)
    ints_push(h.cf, 0)
    ints_push(h.ok, 0)
    ints_push(h.todo, 0)
}

// age: a node that was made for this head alone; what has a smaller number is older than the loop
fn head_new(mut h: LoopHeads, age: int) -> int {
    ints_push(h.vat, h.vars.n)
    ints_push(h.vn, 0)
    ints_push(h.first, 0)
    return ints_push(h.age, age)
}

// The unknowns of a head, once and before its edges
fn head_vars(mut h: LoopHeads, l: int, vars: Ints) -> bool {
    if h.vn.d[l] != 0 || h.first.d[l] != 0 { return false }
    h.vat.d[l] = h.vars.n
    h.vn.d[l] = vars.n
    mut i = 0
    while i < vars.n {
        ints_push(h.vars, vars.d[i])
        i += 1
    }
    return true
}

// An edge that comes late takes all invariants back and ends the group: nothing was proved for this edge
fn head_edge(mut h: LoopHeads, l: int, place: int, next: Ints) -> int {
    if next.n != h.vn.d[l] { return 0 }
    mut i = 1
    while i < h.ok.n {
        h.ok.d[i] = 0
        i += 1
    }
    h.group.n = 0
    ints_push(h.nat, h.next.n)
    ints_push(h.after, h.first.d[l])
    i = 0
    while i < next.n {
        ints_push(h.next, next.d[i])
        i += 1
    }
    h.first.d[l] = ints_push(h.place, place)
    return h.first.d[l]
}

// Does a node speak only about unknowns of head l and about older ones?
fn head_fits(mut h: LoopHeads, t: Terms, l: int, n: int) -> bool {
    h.fuel -= 1
    if n <= 0 || n >= t.k.n || h.fuel < 0 { return false }
    let k = t.k.d[n]
    if k == X_INT() || k == X_IDX() { return true }
    if k == X_VAR() || k == X_FUN() {
        mut i = h.vat.d[l]
        while i < h.vat.d[l] + h.vn.d[l] {
            if h.vars.d[i] == n { return true }
            i += 1
        }
        if n < h.born.n { if h.born.d[n] != 0 { return h.born.d[n] <= h.age.d[l] } }
        return n < h.age.d[l]
    }
    if k < X_ALL() { if !head_fits(h, t, l, t.a.d[n]) { return false } }
    if k != X_NOT() && t.b.d[n] != 0 { if !head_fits(h, t, l, t.b.d[n]) { return false } }
    if (k >= X_IF() && k <= X_SET()) || k >= X_ALL() { if !head_fits(h, t, l, t.c.d[n]) { return false } }
    if k >= X_ALL() { return head_fits(h, t, l, t.d.d[n]) }
    return true
}

// A formula that may become an invariant, 0 = it speaks about something that belongs to one round
fn head_guess(mut h: LoopHeads, t: Terms, l: int, f: int) -> int {
    h.fuel = 4000
    if l <= 0 || l >= h.age.n { return 0 }
    if !head_fits(h, t, l, f) { return 0 }
    ints_push(h.cl, l)
    ints_push(h.ok, 0)
    ints_push(h.todo, 0)
    return ints_push(h.cf, f)
}

fn heads_join(mut h: LoopHeads, i: int) {
    if h.ok.d[i] != 0 { return }
    h.ok.d[i] = 2
    h.todo.d[i] = h.first.d[h.cl.d[i]]
    ints_push(h.group, i)
}

// Is candidate i proved on the edge h.todo[i] by the certificate in c? Then the next edge comes
fn heads_step(mut c: Cert, t: Terms, tree: FactTree, mut h: LoopHeads, i: int) -> bool {
    let e = h.todo.d[i]
    let l = h.cl.d[i]
    if e == 0 || !cr_begin(c, tree, h, h.place.d[e], true) { return false }
    mut names = 0
    mut j = 0
    while j < h.vn.d[l] {
        let v = cr_val(c, t, h.next.d[h.nat.d[e] + j], 0)
        names = cr_bind(c, h.vars.d[h.vat.d[l] + j], v, names)
        j += 1
    }
    if !cr_proves(c, t, h.cf.d[i], names) { return false }
    h.todo.d[i] = h.after.d[e]
    return true
}

// Ends the group: invariants, if everything is proved, otherwise candidates as before
fn heads_close(mut h: LoopHeads) -> bool {
    mut fine = true
    mut i = 0
    while i < h.group.n {
        let g = h.group.d[i]
        if h.todo.d[g] != 0 || h.first.d[h.cl.d[g]] == 0 { fine = false }
        i += 1
    }
    i = 0
    while i < h.group.n {
        h.ok.d[h.group.d[i]] = b2i(fine)
        i += 1
    }
    h.group.n = 0
    return fine
}

// ---- steps of a certificate ------------------------------------------------------------
// Numbers are written with 7 bits in a byte, the highest first, 128 added to all bytes but the last. A slot is the place
// of a formula in the list of what is known; the first slots hold the negated goal. Facts and nodes are numbers of places
// in the lists "used" and "names", so the text does not change when the table changes elsewhere
fn CR_FACT() -> int { return 1 }      // fact
fn CR_SUM() -> int { return 2 }       // count, (weight, slot)*: sum of inequalities
fn CR_CUT() -> int { return 3 }       // divisor, count, (weight, slot)*: the same divided, the constant is rounded down
fn CR_PROD() -> int { return 4 }      // slot, slot: product of two inequalities
fn CR_DEF() -> int { return 5 }       // value: what always holds for this atom (limits, quotient, minimum)
fn CR_NEW() -> int { return 6 }       // slot of "not for all", order: names an example; 1 = the least one, 2 = the greatest one
fn CR_CASE() -> int { return 7 }      // slot of "not both" or "not equal": two paths
fn CR_SIGN() -> int { return 8 }      // value v: v >= 0, or -v - 1 >= 0
fn CR_KIND() -> int { return 9 }      // value, side: the cases that define an atom (if, minimum, write, quotient, bits)
fn CR_SAME() -> int { return 10 }     // two applications of one function: some argument is less, is greater, or the results are equal
fn CR_USE() -> int { return 11 }      // slot of "for all", value: it lies below the range, above it, or the body holds for it

// Values inside steps
fn CR_NODE() -> int { return 0 }      // node
fn CR_NAMED() -> int { return 1 }     // number of a constant introduced by CR_NEW on this path
fn CR_LIN() -> int { return 2 }       // constant, count, (coefficient, value)*; signed numbers: 2 * |x|, + 1 if x < 0
fn CR_WITH() -> int { return 3 }      // node, count, (variable of a quantifier, value)*
fn CR_TIMES() -> int { return 4 }     // value, value
fn CR_CALL() -> int { return 5 }      // function, count, arguments
fn CR_NEXT() -> int { return 6 }      // like CR_WITH, but unknowns of a head mean what they mean in the goal

// ---- values ----------------------------------------------------------------------------
// Kind and up to four contents. Formulas are signed: -v is "not v"
fn VAL_SUM() -> int { return 1 }      // first term, number of terms
fn VAL_VAR() -> int { return 2 }      // node
fn VAL_NEW() -> int { return 3 }      // number
fn VAL_FUN() -> int { return 4 }      // node; 0 = the operation "bits of both"
fn VAL_DIV() -> int { return 5 }      // sum, sum
fn VAL_MIN() -> int { return 6 }      // sum, sum
fn VAL_IF() -> int { return 7 }       // formula, sum, sum
fn VAL_APP() -> int { return 8 }      // function, list
fn VAL_LIST() -> int { return 9 }     // sum or function, list or 0
fn VAL_SET() -> int { return 10 }     // function, sum, sum
fn VAL_PICK() -> int { return 11 }    // formula, function, function
fn VAL_PART() -> int { return 12 }    // function, sum
fn VAL_GE() -> int { return 13 }      // sum >= 0
fn VAL_EQ() -> int { return 14 }      // sum == 0
fn VAL_BOTH() -> int { return 15 }    // formula, formula
fn VAL_ALL() -> int { return 16 }     // node, meaning of the names in it, first, end

struct Cert {
    text: Bytes, names: Ints, used: Ints, cands: Ints,     // the certificate: steps; nodes; facts as places in the tree; at heads: candidates
    vk: Ints, vx: Ints, vy: Ints, vz: Ints, vw: Ints,      // values
    pm: Ints, ph: Ints, pl: Ints,                          // terms of sums: product of atoms, coefficient
    am: Ints, ah: Ints, al: Ints,                          // the sum that is being made
    en: Ints, ev: Ints, eo: Ints,                          // meaning of names: name, value, older ones
    known: Ints, news: Ints,                               // what holds on this path; constants introduced on it
    facts: Ints, guards: Ints, start: int,                 // nodes of the facts and conditions for them; names that the goal began with
    at: int,                                               // text not read yet
    h: int, l: int,                                        // result of the arithmetic
    serial: int, fuel: int, deep: int,
    bad: bool,                                             // something was not understood: the certificate is refused
    shut: bool                                             // this path ended in a contradiction
}

fn cert_new() -> Cert {
    return Cert { text: bytes_new(256), names: ints_new(16), used: ints_new(16), cands: ints_new(16),
                  vk: ints_new(256), vx: ints_new(256), vy: ints_new(256), vz: ints_new(256), vw: ints_new(256),
                  pm: ints_new(256), ph: ints_new(256), pl: ints_new(256), am: ints_new(64), ah: ints_new(64), al: ints_new(64),
                  en: ints_new(64), ev: ints_new(64), eo: ints_new(64), known: ints_new(64), news: ints_new(16), facts: ints_new(16), guards: ints_new(16),
                  start: 0, at: 0, h: 0, l: 0, serial: 0, fuel: 0, deep: 0, bad: false, shut: false }
}

// Does the goal follow from the facts at this place? The caller has put a certificate into c.text, c.names, c.used and c.cands
fn cert_ok(mut c: Cert, t: Terms, tree: FactTree, h: LoopHeads, here: int, goal: int) -> bool {
    if !cr_begin(c, tree, h, here, false) { return false }
    return cr_proves(c, t, goal, 0)
}

// Clears everything and looks up the facts: each lies on the way from here to the root
fn cr_begin(mut c: Cert, tree: FactTree, h: LoopHeads, here: int, group: bool) -> bool {
    c.vk.n = 0 ; c.vx.n = 0 ; c.vy.n = 0 ; c.vz.n = 0 ; c.vw.n = 0
    c.pm.n = 0 ; c.ph.n = 0 ; c.pl.n = 0 ; c.am.n = 0 ; c.ah.n = 0 ; c.al.n = 0
    c.en.n = 0 ; c.ev.n = 0 ; c.eo.n = 0 ; c.known.n = 0 ; c.news.n = 0 ; c.facts.n = 0 ; c.guards.n = 0
    c.at = 0
    c.serial = 0
    c.fuel = 1000000
    c.deep = 0
    c.bad = false
    cr_value(c, VAL_SUM(), 0, 0, 0, 0)          // value 0: the number zero
    cr_bind(c, 0, 0, 0)                         // meaning 0: no names
    if c.used.n > 1000 || c.cands.n != c.used.n || here < 0 || here >= tree.f.n { return false }
    mut i = 0
    while i < c.used.n {
        let q = c.used.d[i]
        let g = c.cands.d[i]
        mut at = here
        while at > q && at > 0 { at = min2(tree.up.d[at], at - 1) }
        if q <= 0 || at != q || g < 0 || g >= h.cf.n { return false }
        if g > 0 { if tree.f.d[q] != 0 - h.cl.d[g] || h.ok.d[g] == 0 || (h.ok.d[g] == 2 && !group) { return false } }
        ints_push(c.facts, if g > 0 { h.cf.d[g] } else { tree.f.d[q] })
        ints_push(c.guards, if g > 0 { tree.guard.d[q] } else { 0 })
        i += 1
    }
    return true
}

// The steps in c.text against the negated goal, names = the meaning of unknowns in it
fn cr_proves(mut c: Cert, t: Terms, goal: int, names: int) -> bool {
    c.start = names
    let g = cr_val(c, t, goal, names)
    if !cr_path(c, t, 0 - g, 0, 0) { return false }
    return !c.bad && c.at == c.text.n
}

// ---- arithmetic --------------------------------------------------------------------------
// A number is h * 2^62 + l with 0 <= l < 2^62 and -2^60 <= h < 2^60
fn NU_LIMB() -> int { return 4611686018427387904 }
fn NU_LOW62() -> int { return 4611686018427387903 }
fn NU_LOW31() -> int { return 2147483647 }
fn NU_MOST() -> int { return 1152921504606846976 }

fn cr_neg(mut c: Cert, h: int, l: int) {
    if l == 0 {
        c.h = 0 - h
        c.l = 0
    } else {
        c.h = 0 - h - 1
        c.l = NU_LIMB() - l
    }
}

fn cr_mul(mut c: Cert, h: int, l: int, g: int, m: int) {
    if h < 0 {
        cr_neg(c, h, l)
        cr_mul(c, c.h, c.l, g, m)
        cr_neg(c, c.h, c.l)
        return
    }
    if g < 0 || (g > 0 && h == 0) {
        cr_mul(c, g, m, h, l)
        return
    }
    // both are positive, and the second one is below 2^62 or the product is too big
    let mid = (l & NU_LOW31()) * (m >> 31) + (l >> 31) * (m & NU_LOW31())
    let low = (l & NU_LOW31()) * (m & NU_LOW31()) + ((mid & NU_LOW31()) << 31)
    if g > 0 || (h > 0 && m > 0 && h >= NU_MOST() / m) {
        c.bad = true
        c.h = 0
        c.l = 0
        return
    }
    c.h = (l >> 31) * (m >> 31) + (mid >> 31) + (low >> 62) + h * m
    c.l = low & NU_LOW62()
    if c.h >= NU_MOST() {
        c.bad = true
        c.h = 0
    }
}

// Adds a number times a product of atoms to the sum that is being made
fn cr_put(mut c: Cert, m: int, h: int, l: int) {
    mut i = 0
    while i < c.am.n {
        if c.am.d[i] == m { break }
        i += 1
    }
    c.fuel -= i >> 4
    if i == c.am.n {
        if i > 300 { c.bad = true }
        if c.bad { return }
        ints_push(c.am, m)
        ints_push(c.ah, h)
        ints_push(c.al, l)
        return
    }
    let low = c.al.d[i] + l
    let high = c.ah.d[i] + h + (low >> 62)
    if high >= NU_MOST() || high < 0 - NU_MOST() { c.bad = true }
    c.al.d[i] = low & NU_LOW62()
    c.ah.d[i] = high
}

// Divides the sum by d; only the constant may leave a rest
fn cr_divide(mut c: Cert, d: int) {
    if d < 1 || d > NU_LOW31() {
        c.bad = true
        return
    }
    mut i = 0
    while i < c.am.n {
        mut q = c.ah.d[i] / d
        if q * d > c.ah.d[i] { q -= 1 }
        let one = ((c.ah.d[i] - q * d) << 31) + (c.al.d[i] >> 31)
        let two = ((one % d) << 31) + (c.al.d[i] & NU_LOW31())
        if two % d != 0 && c.am.d[i] != 0 { c.bad = true }
        c.ah.d[i] = q
        c.al.d[i] = ((one / d) << 31) + two / d
        i += 1
    }
}

// ---- values --------------------------------------------------------------------------------
fn cr_value(mut c: Cert, k: int, x: int, y: int, z: int, w: int) -> int {
    if c.vk.n > 60000 { c.bad = true }
    ints_push(c.vx, x)
    ints_push(c.vy, y)
    ints_push(c.vz, z)
    ints_push(c.vw, w)
    return ints_push(c.vk, k)
}

fn cr_bind(mut c: Cert, name: int, value: int, older: int) -> int {
    ints_push(c.en, name)
    ints_push(c.ev, value)
    return ints_push(c.eo, older)
}

fn cr_is(mut c: Cert, v: int, k: int) -> bool {
    if v >= 0 && c.vk.d[v] == k { return true }
    c.bad = true
    return false
}

// The sum that is being made becomes a value
fn cr_seal(mut c: Cert) -> int {
    let from = c.pm.n
    mut i = 0
    while i < c.am.n {
        if c.ah.d[i] != 0 || c.al.d[i] != 0 {
            ints_push(c.pm, c.am.d[i])
            ints_push(c.ph, c.ah.d[i])
            ints_push(c.pl, c.al.d[i])
        }
        i += 1
    }
    c.am.n = 0 ; c.ah.n = 0 ; c.al.n = 0
    return cr_value(c, VAL_SUM(), from, c.pm.n - from, 0, 0)
}

// sum += v * (h, l)
fn cr_sum(mut c: Cert, v: int, h: int, l: int) {
    if !cr_is(c, v, VAL_SUM()) { return }
    let from = c.vx.d[v]
    c.fuel -= c.vy.d[v] + 1
    if c.fuel < 0 { c.bad = true }
    mut i = 0
    while i < c.vy.d[v] && !c.bad {
        cr_mul(c, c.ph.d[from + i], c.pl.d[from + i], h, l)
        cr_put(c, c.pm.d[from + i], c.h, c.l)
        i += 1
    }
}

fn cr_sum1(mut c: Cert, v: int, k: int) { cr_sum(c, v, k >> 62, k & NU_LOW62()) }

// k * v + n * w + rest for small numbers k n rest
fn cr_lin(mut c: Cert, v: int, k: int, w: int, n: int, rest: int) -> int {
    cr_sum1(c, v, k)
    cr_sum1(c, w, n)
    cr_put(c, 0, rest >> 62, rest & NU_LOW62())
    return cr_seal(c)
}

fn cr_ge(mut c: Cert, v: int, k: int, w: int, n: int, rest: int) -> int {
    let s = cr_lin(c, v, k, w, n, rest)
    return cr_value(c, VAL_GE(), s, 0, 0, 0)
}

fn cr_eq(mut c: Cert, v: int, w: int) -> int {
    let s = cr_lin(c, v, 1, w, 0 - 1, 0)
    return cr_value(c, VAL_EQ(), s, 0, 0, 0)
}

// Product of two products: at most four atoms, 15 bits each, the largest in the lowest place
fn cr_mono(mut c: Cert, a: int, b: int) -> int {
    mut x = a
    mut y = b
    mut r = 0
    mut n = 0
    while x > 0 || y > 0 {
        if n == 60 {
            c.bad = true
            return 0
        }
        if (x & 32767) >= (y & 32767) {
            r += (x & 32767) << n
            x = x >> 15
        } else {
            r += (y & 32767) << n
            y = y >> 15
        }
        n += 15
    }
    return r
}

// sum += v * w, or minus that
fn cr_prod(mut c: Cert, v: int, w: int, minus: bool) {
    if !cr_is(c, v, VAL_SUM()) || !cr_is(c, w, VAL_SUM()) { return }
    let p = c.vx.d[v]
    let q = c.vx.d[w]
    mut i = 0
    while i < c.vy.d[v] {
        mut j = 0
        while j < c.vy.d[w] {
            c.fuel -= 1
            if c.fuel < 0 {
                c.bad = true
                return
            }
            let m = cr_mono(c, c.pm.d[p + i], c.pm.d[q + j])
            cr_mul(c, c.ph.d[p + i], c.pl.d[p + i], c.ph.d[q + j], c.pl.d[q + j])
            if minus { cr_neg(c, c.h, c.l) }
            cr_put(c, m, c.h, c.l)
            j += 1
        }
        i += 1
    }
}

// Is v a number? Then it stands in c.h, c.l
fn cr_const(mut c: Cert, v: int) -> bool {
    if !cr_is(c, v, VAL_SUM()) { return false }
    c.h = 0
    c.l = 0
    if c.vy.d[v] == 0 { return true }
    if c.vy.d[v] > 1 || c.pm.d[c.vx.d[v]] != 0 { return false }
    c.h = c.ph.d[c.vx.d[v]]
    c.l = c.pl.d[c.vx.d[v]]
    return true
}

fn cr_same_sum(c: Cert, a: int, b: int) -> bool {
    let n = c.vy.d[a]
    if n != c.vy.d[b] { return false }
    mut i = c.vx.d[a]
    while i < c.vx.d[a] + n {
        mut j = c.vx.d[b]
        while j < c.vx.d[b] + n {
            if c.pm.d[i] == c.pm.d[j] { break }
            j += 1
        }
        if j == c.vx.d[b] + n { return false }
        if c.ph.d[i] != c.ph.d[j] || c.pl.d[i] != c.pl.d[j] { return false }
        i += 1
    }
    return true
}

// Equal content. "No" may also mean "not seen": then a proof is refused, never accepted
fn cr_same(mut c: Cert, a: int, b: int) -> bool {
    if a == b { return true }
    if a < 0 && b < 0 { return cr_same(c, 0 - a, 0 - b) }
    if a <= 0 || b <= 0 { return false }
    c.fuel -= 1
    let k = c.vk.d[a]
    if k != c.vk.d[b] || c.fuel < 0 { return false }
    if k == VAL_SUM() { return cr_same_sum(c, a, b) }
    if k == VAL_VAR() || k == VAL_NEW() || k == VAL_FUN() { return c.vx.d[a] == c.vx.d[b] }
    if k == VAL_ALL() {
        if c.vx.d[a] != c.vx.d[b] || c.vy.d[a] != c.vy.d[b] { return false }
    } else {
        if !cr_same(c, c.vx.d[a], c.vx.d[b]) { return false }
        if !cr_same(c, c.vy.d[a], c.vy.d[b]) { return false }
    }
    if !cr_same(c, c.vz.d[a], c.vz.d[b]) { return false }
    return cr_same(c, c.vw.d[a], c.vw.d[b])
}

// The sum that consists of this atom; an atom with the same content is found again
fn cr_atom(mut c: Cert, k: int, x: int, y: int, z: int) -> int {
    let fresh = cr_value(c, k, x, y, z, 0)
    c.fuel -= fresh >> 4
    mut i = 1
    while i < fresh {
        if c.vk.d[i] == k { if cr_same(c, i, fresh) { break } }
        i += 1
    }
    if i > 32767 { c.bad = true }
    cr_put(c, i, 0, 1)
    return cr_seal(c)
}

// The atom of a sum that consists of one atom
fn cr_atom_of(mut c: Cert, v: int) -> int {
    if !cr_is(c, v, VAL_SUM()) { return 0 }
    let at = c.vx.d[v]
    if c.vy.d[v] == 1 { if c.ph.d[at] == 0 && c.pl.d[at] == 1 && c.pm.d[at] <= 32767 { return c.pm.d[at] } }
    c.bad = true
    return 0
}

// Value of a function for arguments
fn cr_apply(mut c: Cert, f: int, args: int) -> int {
    if !cr_is(c, args, VAL_LIST()) || f <= 0 {
        c.bad = true
        return 0
    }
    if c.vk.d[f] == VAL_PART() {
        let i = cr_lin(c, c.vy.d[f], 1, c.vx.d[args], 1, 0)
        let moved = cr_value(c, VAL_LIST(), i, c.vy.d[args], 0, 0)
        return cr_apply(c, c.vx.d[f], moved)
    }
    return cr_atom(c, VAL_APP(), f, args, 0)
}

// ---- from nodes to values --------------------------------------------------------------------
fn cr_val(mut c: Cert, t: Terms, n: int, e: int) -> int {
    c.deep += 1
    c.fuel -= 1
    if n <= 0 || n >= t.k.n || c.deep > 400 || c.fuel < 0 { c.bad = true }
    mut v = 0
    if !c.bad { v = cr_leaf(c, t, n, e) }
    c.deep -= 1
    return v
}

fn cr_leaf(mut c: Cert, t: Terms, n: int, e: int) -> int {
    let k = t.k.d[n]
    let a = t.a.d[n]
    let b = t.b.d[n]
    if k == X_INT() {
        if b < 0 || b >= NU_LIMB() || a >= NU_MOST() || a < 0 - NU_MOST() {
            c.bad = true
            return 0
        }
        cr_put(c, 0, a, b)
        return cr_seal(c)
    }
    if k == X_VAR() || k == X_FUN() || k == X_IDX() {
        mut at = e
        while at != 0 {
            if c.en.d[at] == n { return c.ev.d[at] }
            at = c.eo.d[at]
        }
        if k == X_VAR() { return cr_atom(c, VAL_VAR(), n, 0, 0) }
        if k == X_FUN() { return cr_value(c, VAL_FUN(), n, 0, 0, 0) }
        c.bad = true
        return 0
    }
    if k == X_ALL() || k == X_ANY() {
        let first = cr_val(c, t, b, e)
        let last = cr_val(c, t, t.c.d[n], e)
        let v = cr_value(c, VAL_ALL(), n, e, first, last)
        if k == X_ANY() { return 0 - v }         // some = not all not
        return v
    }
    let x = cr_val(c, t, a, e)
    if k == X_NOT() { return 0 - x }
    if k == X_LIST() && b == 0 { return cr_value(c, VAL_LIST(), x, 0, 0, 0) }
    let y = cr_val(c, t, b, e)
    if k >= X_IF() && k <= X_SET() { return cr_three(c, k, x, y, cr_val(c, t, t.c.d[n], e)) }
    return cr_two(c, k, x, y)
}

fn cr_three(mut c: Cert, k: int, x: int, y: int, z: int) -> int {
    if k == X_IF() { return cr_atom(c, VAL_IF(), x, y, z) }
    if k == X_PICK() { return cr_value(c, VAL_PICK(), x, y, z, 0) }
    return cr_value(c, VAL_SET(), x, y, z, 0)
}

fn cr_two(mut c: Cert, k: int, x: int, y: int) -> int {
    if k == X_ADD() { return cr_lin(c, x, 1, y, 1, 0) }
    if k == X_SUB() { return cr_lin(c, x, 1, y, 0 - 1, 0) }
    if k == X_LE() { return cr_ge(c, y, 1, x, 0 - 1, 0) }
    if k == X_LT() { return cr_ge(c, y, 1, x, 0 - 1, 0 - 1) }
    if k == X_EQ() { return cr_eq(c, x, y) }
    if k == X_BOTH() { return cr_value(c, VAL_BOTH(), x, y, 0, 0) }
    if k == X_EITHER() { return 0 - cr_value(c, VAL_BOTH(), 0 - x, 0 - y, 0, 0) }
    if k == X_MUL() {
        cr_prod(c, x, y, false)
        return cr_seal(c)
    }
    if k == X_DIV() { return cr_atom(c, VAL_DIV(), x, y, 0) }
    if k == X_MOD() {
        let q = cr_atom(c, VAL_DIV(), x, y, 0)
        cr_sum1(c, x, 1)
        cr_prod(c, y, q, true)
        return cr_seal(c)
    }
    if k == X_MIN() { return cr_atom(c, VAL_MIN(), x, y, 0) }
    if k == X_MAX() {
        let m = cr_atom(c, VAL_MIN(), x, y, 0)
        cr_sum1(c, x, 1)
        return cr_lin(c, y, 1, m, 0 - 1, 0)
    }
    if k == X_AND() {
        let last = cr_value(c, VAL_LIST(), y, 0, 0, 0)
        let args = cr_value(c, VAL_LIST(), x, last, 0, 0)
        return cr_atom(c, VAL_APP(), cr_value(c, VAL_FUN(), 0, 0, 0, 0), args, 0)
    }
    if k == X_LIST() { return cr_value(c, VAL_LIST(), x, y, 0, 0) }
    if k == X_PART() { return cr_value(c, VAL_PART(), x, y, 0, 0) }
    if k == X_APP() { return cr_apply(c, x, y) }
    c.bad = true
    return 0
}

// ---- reading the text --------------------------------------------------------------------------
fn cr_num(mut c: Cert) {
    c.h = 0
    c.l = 0
    while !c.bad {
        if c.at >= c.text.n || c.h >= 9007199254740992 {
            c.bad = true
            c.h = 0
            c.l = 0
            return
        }
        let b = c.text.d[c.at]
        c.at += 1
        c.h = c.h * 128 + (c.l >> 55)
        c.l = ((c.l & 36028797018963967) << 7) + (b & 127)
        if b < 128 { return }
    }
}

fn cr_int(mut c: Cert) -> int {
    cr_num(c)
    if c.h != 0 { c.bad = true }
    return c.l
}

fn cr_signed(mut c: Cert) {
    cr_num(c)
    let minus = (c.l & 1) == 1
    c.l = (c.l >> 1) + ((c.h & 1) << 61)
    c.h = c.h >> 1
    if minus { cr_neg(c, c.h, c.l) }
}

// A number that stands for an entry of a list: 0 = nodes, 2 = formulas known on this path, 3 = constants of this path
fn cr_entry(mut c: Cert, list: int) -> int {
    let i = cr_int(c)
    if !c.bad {
        if list == 0 && i < c.names.n { return c.names.d[i] }
        if list == 2 && i < c.known.n { return c.known.d[i] }
        if list == 3 && i < c.news.n { return c.news.d[i] }
    }
    c.bad = true
    return 0
}

// The sum of an inequality in a slot
fn cr_row(mut c: Cert) -> int {
    let f = cr_entry(c, 2)
    if cr_is(c, f, VAL_GE()) { return c.vx.d[f] }
    return 0
}

fn cr_arg(mut c: Cert, t: Terms) -> int {
    c.deep += 1
    if c.deep > 400 { c.bad = true }
    mut v = 0
    let k = cr_int(c)
    if !c.bad { v = cr_arg_of(c, t, k) }
    c.deep -= 1
    return v
}

fn cr_arg_of(mut c: Cert, t: Terms, k: int) -> int {
    if k == CR_NODE() { return cr_val(c, t, cr_entry(c, 0), 0) }
    if k == CR_NAMED() { return cr_entry(c, 3) }
    if k == CR_LIN() {
        cr_signed(c)
        cr_put(c, 0, c.h, c.l)
        mut v = cr_seal(c)
        mut left = cr_int(c)
        while left > 0 && !c.bad {
            cr_signed(c)
            let h = c.h
            let l = c.l
            let w = cr_arg(c, t)
            cr_sum1(c, v, 1)
            cr_sum(c, w, h, l)
            v = cr_seal(c)
            left -= 1
        }
        return v
    }
    if k == CR_WITH() || k == CR_NEXT() {
        let n = cr_entry(c, 0)
        mut e = if k == CR_NEXT() { c.start } else { 0 }
        mut left = cr_int(c)
        if left > 16 { c.bad = true }
        while left > 0 && !c.bad {
            let name = cr_entry(c, 0)
            let v = cr_arg(c, t)
            e = cr_bind(c, name, v, e)
            left -= 1
        }
        return cr_val(c, t, n, e)
    }
    if k == CR_TIMES() {
        let x = cr_arg(c, t)
        let y = cr_arg(c, t)
        cr_prod(c, x, y, false)
        return cr_seal(c)
    }
    if k == CR_CALL() {
        let f = cr_arg(c, t)
        return cr_apply(c, f, cr_args(c, t, cr_int(c)))
    }
    c.bad = true
    return 0
}

fn cr_args(mut c: Cert, t: Terms, n: int) -> int {
    if n > 64 { c.bad = true }
    if n <= 0 || c.bad { return 0 }
    let v = cr_arg(c, t)
    return cr_value(c, VAL_LIST(), v, cr_args(c, t, n - 1), 0, 0)
}

// ---- what is known -------------------------------------------------------------------------------
fn cr_know(mut c: Cert, f: int) {
    let v = if f < 0 { 0 - f } else { f }
    let k = c.vk.d[v]
    let x = c.vx.d[v]
    if k == VAL_GE() && f < 0 {
        cr_know(c, cr_ge(c, x, 0 - 1, 0, 0, 0 - 1))
        return
    }
    if k == VAL_EQ() && f > 0 {
        cr_know(c, cr_ge(c, x, 1, 0, 0, 0))
        cr_know(c, cr_ge(c, x, 0 - 1, 0, 0, 0))
        return
    }
    if k == VAL_BOTH() && f > 0 {
        cr_know(c, x)
        cr_know(c, c.vy.d[v])
        return
    }
    if k < VAL_GE() { c.bad = true }
    ints_push(c.known, f)
    if k == VAL_GE() { if cr_const(c, x) { if c.h < 0 { c.shut = true } } }
}

// One more path: up to three formulas are assumed (0 = none), the text must derive a contradiction
fn cr_path(mut c: Cert, t: Terms, f: int, g: int, h: int) -> bool {
    let known = c.known.n
    let news = c.news.n
    c.deep += 1
    if c.deep > 400 { c.bad = true }
    c.shut = false
    if f != 0 { cr_know(c, f) }
    if g != 0 { cr_know(c, g) }
    if h != 0 { cr_know(c, h) }
    mut done = false
    while !c.shut && !c.bad && !done {
        let op = cr_int(c)
        if op >= CR_CASE() {
            if !cr_cases(c, t, op) { c.bad = true }
            done = true
        } else { cr_step(c, t, op) }
    }
    c.shut = false
    c.known.n = known
    c.news.n = news
    c.deep -= 1
    return !c.bad
}

// ---- steps without cases ----------------------------------------------------------------------------
fn cr_step(mut c: Cert, t: Terms, op: int) {
    if op == CR_FACT() {
        let i = cr_int(c)
        if i >= c.facts.n || c.bad { c.bad = true } else {
            let f = cr_val(c, t, c.facts.d[i], 0)
            if c.guards.d[i] == 0 { cr_know(c, f) } else { cr_know(c, 0 - cr_value(c, VAL_BOTH(), cr_val(c, t, c.guards.d[i], 0), 0 - f, 0, 0)) }
        }
        return
    }
    if op == CR_SUM() || op == CR_CUT() {
        let d = if op == CR_CUT() { cr_int(c) } else { 1 }
        mut left = cr_int(c)
        while left > 0 && !c.bad {
            cr_num(c)
            let h = c.h
            let l = c.l
            cr_sum(c, cr_row(c), h, l)
            left -= 1
        }
        if d != 1 { cr_divide(c, d) }
        cr_know(c, cr_value(c, VAL_GE(), cr_seal(c), 0, 0, 0))
        return
    }
    if op == CR_PROD() {
        let x = cr_row(c)
        cr_prod(c, x, cr_row(c), false)
        cr_know(c, cr_value(c, VAL_GE(), cr_seal(c), 0, 0, 0))
        return
    }
    if op == CR_DEF() {
        cr_def(c, t, cr_arg(c, t))
        return
    }
    if op == CR_NEW() {
        cr_new(c, t)
        return
    }
    c.bad = true
}

// What holds for an atom without looking at cases
fn cr_def(mut c: Cert, t: Terms, v: int) {
    let a = cr_atom_of(c, v)
    let k = c.vk.d[a]
    let x = c.vx.d[a]
    let y = c.vy.d[a]
    if k == VAL_MIN() {
        cr_know(c, cr_ge(c, x, 1, v, 0 - 1, 0))
        cr_know(c, cr_ge(c, y, 1, v, 0 - 1, 0))
        return
    }
    if k == VAL_DIV() {
        if !cr_const(c, y) || c.h < 0 || (c.h == 0 && c.l == 0) { c.bad = true }
        cr_know(c, cr_quotient(c, x, y, v, false))
        cr_know(c, cr_quotient(c, x, y, v, true))
        return
    }
    mut n = 0
    if k == VAL_VAR() { n = x }
    if k == VAL_APP() { if c.vk.d[x] == VAL_FUN() { n = c.vx.d[x] } }
    if n == 0 {
        c.bad = true
        return
    }
    let least = if t.b.d[n] == 0 { 0 } else { cr_val(c, t, t.b.d[n], 0) }
    let most = if t.c.d[n] == 0 { 0 } else { cr_val(c, t, t.c.d[n], 0) }
    // Limits hold everywhere, so there must be a number between them
    if least != 0 && most != 0 { if !cr_const(c, cr_lin(c, most, 1, least, 0 - 1, 0)) || c.h < 0 { c.bad = true } }
    if least != 0 { cr_know(c, cr_ge(c, v, 1, least, 0 - 1, 0)) }
    if most != 0 { cr_know(c, cr_ge(c, most, 1, v, 0 - 1, 0)) }
}

// x - y * v >= 0, or y * v + y - 1 - x >= 0
fn cr_quotient(mut c: Cert, x: int, y: int, v: int, upper: bool) -> int {
    cr_prod(c, y, v, !upper)
    if upper { return cr_ge(c, y, 1, x, 0 - 1, 0 - 1) }
    return cr_ge(c, x, 1, 0, 0, 0)
}

// The body of a "for all" for the value v. A node "for some" stands for "not all not"
fn cr_body(mut c: Cert, t: Terms, all: int, v: int) -> int {
    let n = c.vx.d[all]
    let f = cr_val(c, t, t.d.d[n], cr_bind(c, t.a.d[n], v, c.vy.d[all]))
    if t.k.d[n] == X_ANY() { return 0 - f }
    return f
}

// "Not for all": there is an x in the range for which the body is false. It may be chosen as the least or the greatest one,
// then the body holds for all smaller or for all greater ones
fn cr_new(mut c: Cert, t: Terms) {
    let all = 0 - cr_entry(c, 2)
    let order = cr_int(c)
    if !cr_is(c, all, VAL_ALL()) { return }
    c.serial += 1
    let x = cr_atom(c, VAL_NEW(), c.serial, 0, 0)
    ints_push(c.news, x)
    cr_know(c, cr_ge(c, x, 1, c.vz.d[all], 0 - 1, 0))
    cr_know(c, cr_ge(c, c.vw.d[all], 1, x, 0 - 1, 0 - 1))
    if order == 1 { cr_know(c, cr_value(c, VAL_ALL(), c.vx.d[all], c.vy.d[all], c.vz.d[all], x)) }
    if order == 2 { cr_know(c, cr_value(c, VAL_ALL(), c.vx.d[all], c.vy.d[all], cr_lin(c, x, 1, 0, 0, 1), c.vw.d[all])) }
    cr_know(c, 0 - cr_body(c, t, all, x))
}

// ---- steps with cases ---------------------------------------------------------------------------------
fn cr_cases(mut c: Cert, t: Terms, op: int) -> bool {
    if op == CR_CASE() {
        let f = 0 - cr_entry(c, 2)
        if f <= 0 { return false }
        let x = c.vx.d[f]
        if c.vk.d[f] == VAL_BOTH() {
            if !cr_path(c, t, 0 - x, 0, 0) { return false }
            return cr_path(c, t, 0 - c.vy.d[f], 0, 0)
        }
        if c.vk.d[f] != VAL_EQ() { return false }
        if !cr_path(c, t, cr_ge(c, x, 1, 0, 0, 0 - 1), 0, 0) { return false }
        return cr_path(c, t, cr_ge(c, x, 0 - 1, 0, 0, 0 - 1), 0, 0)
    }
    if op == CR_SIGN() {
        let v = cr_arg(c, t)
        if !cr_path(c, t, cr_ge(c, v, 1, 0, 0, 0), 0, 0) { return false }
        return cr_path(c, t, cr_ge(c, v, 0 - 1, 0, 0, 0 - 1), 0, 0)
    }
    if op == CR_KIND() { return cr_kind(c, t) }
    if op == CR_SAME() {
        let v = cr_arg(c, t)
        let w = cr_arg(c, t)
        let a = cr_atom_of(c, v)
        let b = cr_atom_of(c, w)
        if c.vk.d[a] != VAL_APP() || c.vk.d[b] != VAL_APP() { return false }
        if !cr_same(c, c.vx.d[a], c.vx.d[b]) { return false }
        if !cr_equal_args(c, t, c.vy.d[a], c.vy.d[b]) { return false }
        return cr_path(c, t, cr_eq(c, v, w), 0, 0)
    }
    if op == CR_USE() {
        let all = cr_entry(c, 2)
        let v = cr_arg(c, t)
        if !cr_is(c, all, VAL_ALL()) { return false }
        if !cr_path(c, t, cr_ge(c, c.vz.d[all], 1, v, 0 - 1, 0 - 1), 0, 0) { return false }
        if !cr_path(c, t, cr_ge(c, v, 1, c.vw.d[all], 0 - 1, 0), 0, 0) { return false }
        return cr_path(c, t, cr_body(c, t, all, v), 0, 0)
    }
    return false
}

// Paths on which two lists of arguments differ somewhere
fn cr_equal_args(mut c: Cert, t: Terms, p: int, q: int) -> bool {
    if p == 0 && q == 0 { return true }
    if p == 0 || q == 0 { return false }
    let x = c.vx.d[p]
    let y = c.vx.d[q]
    if !cr_same(c, x, y) {
        if c.vk.d[x] != VAL_SUM() || c.vk.d[y] != VAL_SUM() { return false }
        if !cr_path(c, t, cr_ge(c, x, 1, y, 0 - 1, 0 - 1), 0, 0) { return false }
        if !cr_path(c, t, cr_ge(c, y, 1, x, 0 - 1, 0 - 1), 0, 0) { return false }
    }
    return cr_equal_args(c, t, c.vy.d[p], c.vy.d[q])
}

fn cr_kind(mut c: Cert, t: Terms) -> bool {
    let v = cr_arg(c, t)
    let side = cr_int(c)
    let a = cr_atom_of(c, v)
    let k = c.vk.d[a]
    let x = c.vx.d[a]
    let y = c.vy.d[a]
    if k == VAL_MIN() {
        if !cr_path(c, t, cr_ge(c, v, 1, x, 0 - 1, 0), 0, 0) { return false }
        return cr_path(c, t, cr_ge(c, v, 1, y, 0 - 1, 0), 0, 0)
    }
    if k == VAL_IF() {
        if !cr_path(c, t, x, cr_eq(c, v, y), 0) { return false }
        return cr_path(c, t, 0 - x, cr_eq(c, v, c.vz.d[a]), 0)
    }
    if k == VAL_DIV() {
        if !cr_path(c, t, cr_ge(c, y, 0 - 1, 0, 0, 0), 0, 0) { return false }
        let low = cr_quotient(c, x, y, v, false)
        let high = cr_quotient(c, x, y, v, true)
        return cr_path(c, t, cr_ge(c, y, 1, 0, 0, 0 - 1), low, high)
    }
    if k != VAL_APP() { return false }
    let f = c.vk.d[x]
    if f == VAL_SET() && c.vy.d[y] == 0 {
        // a write: the same place and the new value, or another place and the old value
        let here = cr_eq(c, c.vx.d[y], c.vy.d[x])
        if !cr_path(c, t, here, cr_eq(c, v, c.vz.d[x]), 0) { return false }
        return cr_path(c, t, 0 - here, cr_eq(c, v, cr_apply(c, c.vx.d[x], y)), 0)
    }
    if f == VAL_PICK() {
        let g = c.vx.d[x]
        if !cr_path(c, t, g, cr_eq(c, v, cr_apply(c, c.vy.d[x], y)), 0) { return false }
        return cr_path(c, t, 0 - g, cr_eq(c, v, cr_apply(c, c.vz.d[x], y)), 0)
    }
    if f == VAL_FUN() && c.vx.d[x] == 0 {
        // bits of both: at most the side that is not negative
        let m = if side == 0 { c.vx.d[y] } else { c.vx.d[c.vy.d[y]] }
        if !cr_path(c, t, cr_ge(c, m, 0 - 1, 0, 0, 0 - 1), 0, 0) { return false }
        return cr_path(c, t, cr_ge(c, m, 1, 0, 0, 0), cr_ge(c, v, 1, 0, 0, 0), cr_ge(c, m, 1, v, 0 - 1, 0))
    }
    return false
}
