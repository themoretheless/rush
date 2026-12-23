// The solver: does a goal follow from facts about integers? Interface: docs/prove.md, short example:
//
//     mut p = prover_new()
//     let xs = t_run(p, name_xs, 0, 0, t_var(p, name_len, t_int(p, 0), t_pow2(p, 56)))
//     let i = t_var(p, name_i, 0, 0)
//     let here = pv_here(p)
//     pv_assume(p, f_le(p, t_int(p, 0), i))
//     pv_assume(p, f_lt(p, i, t_len(p, xs)))
//     if pv_ask(p, f_lt(p, i, t_len(p, xs)), 4000) == PV_PROVED() { ... p.cert, p.used ... }
//     pv_goto(p, here)
//
// Nothing here is trusted: "proved" is said only after the checker (cert.r) accepted the certificate, "refuted" only
// after the values were tried on the goal and on every fact.
//
// Method. The negated goal and the facts must contradict each other. Rows are inequalities and equations over atoms
// (unknowns and results of operations that are not linear). Each row is stored at its newest atom; a new row is combined
// with the rows that bound the same atom from the other side, which gives rows without it (Fourier-Motzkin, with
// division by the common divisor and rounding). Rows without atoms are true or the contradiction. When no contradiction
// appears, values are chosen from the oldest atom to the newest. Facts that these values break are added, and it starts
// again: so only facts that matter are ever looked at. Broken statements with cases (disjunctions, writes, instances of
// "for all", equal arguments with different results) are split; a case that closes without its assumption closes the
// whole split. All budgets are counted in steps, so an answer never depends on the speed of the machine.

fn PV_PROVED() -> int { return 1 }
fn PV_REFUTED() -> int { return 2 }
fn PV_UNKNOWN() -> int { return 3 }
fn PV_BUDGET() -> int { return 4 }

// Reasons for PV_UNKNOWN
fn UN_NONE() -> int { return 0 }
fn UN_LINEAR() -> int { return 1 }    // products beyond the fragment
fn UN_QUANT() -> int { return 2 }     // a quantified statement could not be used or tried
fn UN_DEEP() -> int { return 3 }      // too many cases
fn UN_WIDE() -> int { return 4 }      // numbers above 122 bits, or too many atoms
fn UN_REFUSED() -> int { return 5 }   // the checker refused the certificate: a mistake of the solver

// Contents of atoms, functions, lists and formulas: the values of nodes
fn PK_VAR() -> int { return 1 }       // node
fn PK_NEW() -> int { return 2 }       // number: a constant that names an example
fn PK_MUL() -> int { return 3 }       // two to four atoms, the newest first
fn PK_DIV() -> int { return 4 }       // sum, sum
fn PK_MIN() -> int { return 5 }       // sum, sum
fn PK_IF() -> int { return 6 }        // formula, sum, sum
fn PK_APP() -> int { return 7 }       // function, list
fn PK_NAME() -> int { return 8 }       // sum: a name for a combination of atoms inside of the rows; proofs do not know it
fn PK_FUN() -> int { return 10 }      // node; 0 = bits of both
fn PK_SET() -> int { return 11 }      // function, sum, sum
fn PK_PICK() -> int { return 12 }     // formula, function, function
fn PK_PART() -> int { return 13 }     // function, sum
fn PK_LIST() -> int { return 14 }     // sum or function, list or 0, 1 = function
fn PK_ENV() -> int { return 15 }      // name (node), its value: a sum, older names, 1 = unknowns of a head are among them, + 2 = the value is a function
fn PK_GE() -> int { return 20 }       // sum >= 0
fn PK_EQ() -> int { return 21 }       // sum == 0
fn PK_BOTH() -> int { return 22 }     // formula, formula
fn PK_ALL() -> int { return 23 }      // node, names, first, end

struct PvNums { h: Ints, l: Ints, slots: i64_buf, base: int, top: int, rh: int, rl: int, qh: int, ql: int, bad: bool,
                count: int }                                     // base: numbers of terms, the others belong to the last question; top: behind the last one
                                                                 // that was used since it was set to 0; count: results in this question
// Sums: 0 = undefined, 1 = zero. Terms stand in the order of their atoms
struct PvSums { at: Ints, n: Ints, k: Ints, slot: Ints, atom: Ints, coef: Ints, slots: i64_buf,
                sa: Ints, sc: Ints, sk: int }                    // the sum that is being made
struct PvAtoms { k: Ints, x: Ints, y: Ints, z: Ints, w: Ints,
                 node: Ints, env: Ints,                          // how a certificate names it
                 sum: Ints, slot: Ints, slots: i64_buf,
                 mask: Ints,                                     // assumptions on which the constants in it depend
                 occ: Ints,                                      // newest use among the loaded facts + 1
                 col: Ints,                                      // column + 1
                 now: Ints, stamp: Ints,                         // value in the model with this number
                 def: Ints, grp: Ints }                          // its definition is in use on this path; step of the proof that says it
struct PvNodes { val: Ints, free: Ints, slots: i64_buf, serial: int }    // value of nodes without open variables; bits of the open ones
struct PvFacts { tr: FactTree, hd: LoopHeads, deep: Ints, here: int }                // tree of facts with their depth, present place

// Facts that are loaded: the path from the root to the present position, taken apart
struct PvItems {
    kind: Ints, v: Ints,                                         // 0: sum >= 0, 1: sum == 0, 2: formula with cases
    fact: Ints, node: Ints, head: Ints, j: Ints,                 // place in the tree, its formula, first item of the formula, slot
    cand: Ints,                                                  // candidate for an invariant + 1, else 0
    live: Ints, mark: Ints, grp: Ints, grpat: Ints,              // in use on this path; stamp of the last look; step of the proof, and in which question
    use_item: Ints, use_next: Ints,                              // items that mention an atom
    path: Ints, first: Ints, way: Ints,                          // fact and first item for each depth
    pend: Ints, trail: Ints, wrong: int, stamp: int              // formulas with cases near the question; what is in use; item + 1 that is false
}
struct PvKnown { f: Ints, ref: Ints }                            // formulas with cases that hold on this path
// "For all": body with a placeholder for the variable, reads in it
struct PvTrigs { all: Ints, at: Ints, n: Ints, body: Ints, xb: Ints, f: Ints, rest: Ints, sign: Ints, done: Ints }
struct PvCase { score: int, k: int, a: int, b: int, c: int, d: int, order: int, found: bool, quick: bool, nonlin: bool, quant: bool, deepest: bool,
                sum: int, from: int, fresh: int, minus: bool, off: int, odd: int, wrong: int, goal: int, sg: Ints,
                sub: int, young: int, edge: int, head: int, loose: bool }  // what the unknowns of a head mean in the goal (0 = themselves), the first of them; edge    // what the search looks at
// Steps that make something known (g..), sums of them (l..), tree of cases (q..)
struct PvProof { gk: Ints, gx: Ints, gy: Ints, gz: Ints, gn: Ints, gm: Ints, gs: Ints, gi: Ints, lw: Ints, lr: Ints,
                 qk: Ints, qa: Ints, qb: Ints, qc: Ints, qd: Ints, qm: Ints, qw: Ints, kid: Ints, kidg: Ints, st: Ints, todo: Ints,
                 known: int, news: int, open: Ints }
// Certificates, one behind the other: steps, nodes, facts with candidates; where those of the next one begin; goal and place
struct PvCerts { text: Bytes, names: Ints, used: Ints, cands: Ints, at: Ints, nat: Ints, uat: Ints, goal: Ints, place: Ints, refused: int,
                 from: Ints, past: PvPast }                      // entry of an earlier build + 1, 0 = found now; those entries
// Values of the unknowns in a counterexample
struct PvModel { node: Ints, val: Ints, f: Ints, x: Ints, y: Ints, two: Ints, v: Ints, en: Ints, ev: Ints, fuel: int, bad: bool, now: Ints, at: Ints, round: int, all: int, witness: int, edge: int }

struct Prover {
    t: Terms, nd: PvNodes, w: PvNums, s: PvSums, a: PvAtoms, fc: PvFacts, it: PvItems, r: PvRows, c: PvCols,
    g: PvProof, kn: PvKnown, tg: PvTrigs, b: PvCase, m: PvModel, lp: PvLoops, ct: Cert, ce: PvCerts,
    f4: Ints, keep: Ints,
    used: Ints,                                                  // numbers of the facts that the last proof needs
    cert: int, why: int, spent: int,                             // number of the certificate, reason of "unknown", steps of the last question
    yes: int, no: int, limit: int, start: int, stamp: int, news: int, deep: int, bad: bool, wide: bool
}

fn prover_new() -> Prover {
    mut p = Prover {
        t: terms_new(), nd: PvNodes { val: ints_new(1024), free: ints_new(1024), slots: i64_buf(4096), serial: 0 },
        w: nu_new(), s: lcs_new(), a: atoms_new(),
        fc: PvFacts { tr: FactTree { f: ints_new(256), up: ints_new(256), guard: ints_new(256) }, hd: heads_new(), deep: ints_new(256), here: 0 },
        it: PvItems { kind: ints_new(256), v: ints_new(256), fact: ints_new(256), node: ints_new(256), head: ints_new(256), j: ints_new(256), cand: ints_new(256),
                      live: ints_new(256), mark: ints_new(256), grp: ints_new(256), grpat: ints_new(256), use_item: ints_new(1024), use_next: ints_new(1024),
                      path: ints_new(64), first: ints_new(64), way: ints_new(64), pend: ints_new(64), trail: ints_new(64), wrong: 0, stamp: 0 },
        r: pvrows_new(), c: pvcols_new(),
        g: PvProof { gk: ints_new(256), gx: ints_new(256), gy: ints_new(256), gz: ints_new(256), gn: ints_new(256), gm: ints_new(256), gs: ints_new(256), gi: ints_new(256),
                     lw: ints_new(256), lr: ints_new(256), qk: ints_new(64), qa: ints_new(64), qb: ints_new(64), qc: ints_new(64), qd: ints_new(64), qm: ints_new(64), qw: ints_new(64),
                     kid: ints_new(64), kidg: ints_new(64), st: ints_new(64), todo: ints_new(64), known: 0, news: 0, open: ints_new(64) },
        kn: PvKnown { f: ints_new(64), ref: ints_new(64) },
        tg: PvTrigs { all: ints_new(16), at: ints_new(16), n: ints_new(16), body: ints_new(16), xb: ints_new(16), f: ints_new(16), rest: ints_new(16), sign: ints_new(16), done: ints_new(16) },
        b: PvCase { score: 0, k: 0, a: 0, b: 0, c: 0, d: 0, order: 1, found: false, quick: false, nonlin: false, quant: false, deepest: false, sum: 0, from: 0, fresh: 0, minus: false, off: 0, odd: 0, wrong: 0, goal: 0, sg: ints_new(16), sub: 0, young: 0, edge: 0, head: 0, loose: false },
        m: PvModel { node: ints_new(64), val: ints_new(64), f: ints_new(64), x: ints_new(64), y: ints_new(64), two: ints_new(64), v: ints_new(64),
                     en: ints_new(16), ev: ints_new(16), fuel: 0, bad: false, now: ints_new(1024), at: ints_new(1024), round: 0, all: 0, witness: 0, edge: 0 },
        lp: pvloops_new(), ct: cert_new(), ce: PvCerts { text: bytes_new(4096), names: ints_new(256), used: ints_new(256), cands: ints_new(256), at: ints_new(64), nat: ints_new(64), uat: ints_new(64), goal: ints_new(64), place: ints_new(64), refused: 0, from: ints_new(64), past: pa_new() },
        f4: ints_new(16), keep: ints_new(16), used: ints_new(64),
        cert: 0, why: 0, spent: 0, yes: 0, no: 0, limit: 0, start: 0, stamp: 1, news: 0, deep: 0, bad: false, wide: false }
    prover_reset(p)
    return p
}

// Forgets everything and keeps the memory
fn prover_reset(mut p: Prover) {
    fa_unload(p, 0)
    lcs_back(p.s, 1)
    atoms_back(p.a, 1)
    nodes_clear(p)
    p.t.k.n = 0
    p.t.a.n = 0
    p.t.b.n = 0
    p.t.c.n = 0
    p.t.d.n = 0
    p.nd.val.n = 0
    p.nd.free.n = 0
    p.nd.serial = 0
    p.m.now.n = 0
    p.m.at.n = 0
    nu_back(p.w, 0)
    p.w.base = 0
    if p.s.at.n == 0 {
        // place 0 of all tables means "none"
        ints_push(p.s.at, 0)
        ints_push(p.s.n, 0)
        ints_push(p.s.k, 0)
        ints_push(p.s.slot, 0)
        ao_blank(p.a)
    }
    p.stamp = 1
    p.start = 0
    p.news = 0
    p.fc.tr.f.n = 0
    p.fc.tr.up.n = 0
    p.fc.deep.n = 0
    p.fc.tr.guard.n = 0
    p.fc.here = 0
    fc_push(p, 0, 0, 0)
    p.fc.here = 0
    p.it.path.n = 0
    p.it.first.n = 0
    ints_push(p.it.path, 0)
    ints_push(p.it.first, 0)
    heads_reset(p.fc.hd)
    p.ce.text.n = 0
    p.ce.names.n = 0
    p.ce.used.n = 0
    p.ce.cands.n = 0
    p.ce.at.n = 0
    p.ce.nat.n = 0
    p.ce.uat.n = 0
    p.ce.goal.n = 0
    p.ce.place.n = 0
    p.ce.from.n = 0
    pa_reset(p.ce.past)
    // certificate 0 means "none"
    ints_push(p.ce.at, 0)
    ints_push(p.ce.nat, 0)
    ints_push(p.ce.uat, 0)
    ints_push(p.ce.goal, 0)
    ints_push(p.ce.place, 0)
    ints_push(p.ce.from, 0)
    p.keep.n = 0
    pvloops_reset(p.lp)
    term_new(p.t, 0, 0, 0, 0, 0)
    tm_enter(p, 0, 1)
    p.nd.free.d[0] = 0
    lc_seal(p)                                                    // sum 1 = zero
    let zero = t_int(p, 0)
    p.yes = tm_make(p, X_LE(), zero, zero, 0, 0)
    p.no = tm_make(p, X_LT(), zero, zero, 0, 0)
}

// Empties the index of the nodes: a big function must not make all others behind it slow
fn nodes_clear(mut p: Prover) {
    if p.t.k.n * 4 > len(p.nd.slots) {
        ro_clear(p.nd.slots, 0, len(p.nd.slots), 1)
        return
    }
    // the newest first, so that nobody misses an older one
    mut n = p.t.k.n - 1
    while n > 0 {
        let k = p.t.k.d[n]
        if k != X_VAR() && k != X_FUN() && k != X_IDX() { p.nd.slots[tm_slot(p, k, p.t.a.d[n], p.t.b.d[n], p.t.c.d[n], p.t.d.d[n])] = 0 }
        n -= 1
    }
}

// ---- numbers ---------------------------------------------------------------------------
// A number below 2^61 in size stands for itself. A bigger one is 2^62 + its place in a table, there it is h * 2^62 + l
fn NU_SMALL() -> int { return 2305843009213693952 }
fn NU_30() -> int { return 1073741824 }
fn nu_small(a: int) -> bool { return ((a + NU_SMALL()) >> 62) == 0 }

fn nu_new() -> PvNums { return PvNums { h: ints_new(64), l: ints_new(64), slots: i64_buf(1024), base: 0, top: 0, rh: 0, rl: 0, qh: 0, ql: 0, bad: false, count: 0 } }

fn nu_get(mut w: PvNums, a: int) {
    if nu_small(a) {
        w.rh = a >> 62
        w.rl = a & NU_LOW62()
    } else {
        w.rh = w.h.d[a - NU_LIMB()]
        w.rl = w.l.d[a - NU_LIMB()]
    }
}

// Place of a number in the index of the table
fn nu_slot(w: PvNums, h: int, l: int) -> int {
    let x = nu_hash(nu_hash(nu_hash(nu_hash(7, h & NU_LOW31()), h >> 31), l & NU_LOW31()), l >> 31)
    return (x ^ (x >> 15)) & (len(w.slots) - 1)
}

fn nu_pack(mut w: PvNums, h: int, l: int) -> int {
    if h == 0 && l < NU_SMALL() { return l }
    if h == 0 - 1 && l >= NU_SMALL() { return l - NU_LIMB() }
    w.count += 1
    if h >= NU_MOST() || h < 0 - NU_MOST() || w.count > 50000 {
        w.bad = true
        return 0
    }
    if w.h.n * 2 >= len(w.slots) { nu_grow(w) }
    mut q = nu_slot(w, h, l)
    while w.slots[q] != 0 {
        let i = w.slots[q] - 1
        if w.h.d[i] == h && w.l.d[i] == l {
            if i >= w.top { w.top = i + 1 }
            return NU_LIMB() + i
        }
        q = (q + 1) & (len(w.slots) - 1)
    }
    ints_push(w.h, h)
    w.top = w.h.n
    w.slots[q] = w.h.n
    return NU_LIMB() + ints_push(w.l, l)
}

fn nu_grow(mut w: PvNums) {
    w.slots = i64_buf(len(w.slots) * 2)
    mut i = 0
    while i < w.h.n {
        mut q = nu_slot(w, w.h.d[i], w.l.d[i])
        while w.slots[q] != 0 { q = (q + 1) & (len(w.slots) - 1) }
        w.slots[q] = i + 1
        i += 1
    }
}

// Forgets the newest numbers
fn nu_back(mut w: PvNums, n: int) {
    while w.h.n > n {
        let l = ints_pop(w.l)
        mut q = nu_slot(w, ints_pop(w.h), l)
        while w.slots[q] != w.h.n + 1 { q = (q + 1) & (len(w.slots) - 1) }
        w.slots[q] = 0
    }
}

fn nu_add(mut w: PvNums, a: int, b: int) -> int {
    if nu_small(a) && nu_small(b) {
        let s = a + b
        if nu_small(s) { return s }
        return nu_pack(w, s >> 62, s & NU_LOW62())
    }
    nu_get(w, a)
    let h = w.rh
    let l = w.rl
    nu_get(w, b)
    let low = l + w.rl
    return nu_pack(w, h + w.rh + (low >> 62), low & NU_LOW62())
}

fn nu_neg(mut w: PvNums, a: int) -> int {
    if nu_small(a) && nu_small(0 - a) { return 0 - a }
    nu_get(w, a)
    if w.rl == 0 { return nu_pack(w, 0 - w.rh, 0) }
    return nu_pack(w, 0 - w.rh - 1, NU_LIMB() - w.rl)
}

fn nu_sign(w: PvNums, a: int) -> int {
    if nu_small(a) { return if a < 0 { 0 - 1 } else { if a > 0 { 1 } else { 0 } } }
    if w.h.d[a - NU_LIMB()] < 0 { return 0 - 1 }
    return 1
}

fn nu_abs(mut w: PvNums, a: int) -> int { if nu_sign(w, a) < 0 { return nu_neg(w, a) } ; return a }

fn nu_less(mut w: PvNums, a: int, b: int) -> bool {
    if nu_small(a) && nu_small(b) { return a < b }
    nu_get(w, a)
    let h = w.rh
    let l = w.rl
    nu_get(w, b)
    return h < w.rh || (h == w.rh && l < w.rl)
}

fn nu_mul(mut w: PvNums, a: int, b: int) -> int {
    if a < NU_30() && b < NU_30() && a > 0 - NU_30() && b > 0 - NU_30() { return a * b }
    if a == 0 || b == 0 { return 0 }
    if a == 1 { return b }
    if b == 1 { return a }
    if nu_sign(w, a) < 0 { return nu_neg(w, nu_mul(w, nu_neg(w, a), b)) }
    if nu_sign(w, b) < 0 { return nu_neg(w, nu_mul(w, a, nu_neg(w, b))) }
    nu_get(w, a)
    mut h = w.rh
    mut l = w.rl
    nu_get(w, b)
    mut g = w.rh
    mut m = w.rl
    if g > 0 {
        let th = h
        let tl = l
        h = g
        l = m
        g = th
        m = tl
    }
    if g > 0 || (h > 0 && h >= NU_MOST() / m) {
        w.bad = true
        return 0
    }
    let mid = (l & NU_LOW31()) * (m >> 31) + (l >> 31) * (m & NU_LOW31())
    let low = (l & NU_LOW31()) * (m & NU_LOW31()) + ((mid & NU_LOW31()) << 31)
    return nu_pack(w, (l >> 31) * (m >> 31) + (mid >> 31) + (low >> 62) + h * m, low & NU_LOW62())
}

// Quotient and rest of two numbers >= 0 (bh, bl > 0): quotient in rh rl, rest in qh ql
fn nu_long(mut w: PvNums, ah: int, al: int, bh: int, bl: int) {
    if bh == 0 && bl <= NU_LOW31() {
        let one = ((ah % bl) << 31) + (al >> 31)
        let two = ((one % bl) << 31) + (al & NU_LOW31())
        w.rh = ah / bl
        w.rl = ((one / bl) << 31) + two / bl
        w.qh = 0
        w.ql = two % bl
        return
    }
    mut rh = 0
    mut rl = 0
    mut qh = 0
    mut ql = 0
    mut i = 121
    while i >= 0 {
        let bit = if i >= 62 { (ah >> (i - 62)) & 1 } else { (al >> i) & 1 }
        rh = rh * 2 + (rl >> 61)
        rl = ((rl * 2) & NU_LOW62()) + bit
        qh = qh * 2 + (ql >> 61)
        ql = (ql * 2) & NU_LOW62()
        if rh > bh || (rh == bh && rl >= bl) {
            rl = rl - bl
            rh = rh - bh
            if rl < 0 {
                rl += NU_LIMB()
                rh -= 1
            }
            ql += 1
        }
        i -= 1
    }
    w.rh = qh
    w.rl = ql
    w.qh = rh
    w.ql = rl
}

// Rounded down; b > 0
fn nu_div(mut w: PvNums, a: int, b: int) -> int {
    if b == 0 {
        // something before was too wide
        w.bad = true
        return 0
    }
    if nu_small(a) && nu_small(b) {
        let q = a / b
        if q * b > a { return q - 1 }
        return q
    }
    let minus = nu_sign(w, a) < 0
    let up = if minus { nu_add(w, nu_neg(w, a), nu_add(w, b, 0 - 1)) } else { a }      // -(-a / b rounded up)
    nu_get(w, b)
    let h = w.rh
    let l = w.rl
    nu_get(w, up)
    nu_long(w, w.rh, w.rl, h, l)
    let r = nu_pack(w, w.rh, w.rl)
    if minus { return nu_neg(w, r) }
    return r
}

fn nu_mod(mut w: PvNums, a: int, b: int) -> int { return nu_add(w, a, nu_neg(w, nu_mul(w, nu_div(w, a, b), b))) }

fn nu_gcd(mut w: PvNums, a: int, b: int) -> int {
    mut x = nu_abs(w, a)
    mut y = nu_abs(w, b)
    while y != 0 {
        let t = if nu_small(x) && nu_small(y) { x % y } else { nu_mod(w, x, y) }
        x = y
        y = t
    }
    return x
}

fn nu_put(mut o: Bytes, mut w: PvNums, a: int) {
    if nu_small(a) {
        put_int(o, a)
        return
    }
    if nu_sign(w, a) < 0 {
        put(o, 45)
        nu_put(o, w, nu_neg(w, a))
        return
    }
    let q = nu_div(w, a, 1000000000)
    let r = nu_mod(w, a, 1000000000)
    nu_put(o, w, q)
    mut d = 100000000
    while d > 0 {
        put(o, 48 + (r / d) % 10)
        d = d / 10
    }
}

fn nu_hash(h: int, x: int) -> int { return (((h ^ (x & 4294967295)) * 16777619) & 4294967295) ^ ((x >> 32) & 1048575) }

// ---- sums ------------------------------------------------------------------------------
fn lcs_new() -> PvSums {
    return PvSums { at: ints_new(1024), n: ints_new(1024), k: ints_new(1024), slot: ints_new(1024), atom: ints_new(4096), coef: ints_new(4096),
                    slots: i64_buf(4096), sa: ints_new(128), sc: ints_new(128), sk: 0 }
}

fn lc_put(mut p: Prover, atom: int, coef: int) {
    mut i = 0
    while i < p.s.sa.n {
        if p.s.sa.d[i] == atom { break }
        i += 1
    }
    if i == p.s.sa.n {
        ints_push(p.s.sa, atom)
        ints_push(p.s.sc, coef)
        return
    }
    p.s.sc.d[i] = nu_add(p.w, p.s.sc.d[i], coef)
}

// sum += k * s
fn lc_add(mut p: Prover, s: int, k: int) {
    if s == 0 { p.bad = true }
    if k == 0 { return }
    p.s.sk = nu_add(p.w, p.s.sk, nu_mul(p.w, p.s.k.d[s], k))
    let from = p.s.at.d[s]
    let to = from + p.s.n.d[s]
    mut i = from
    while i < to {
        lc_put(p, p.s.atom.d[i], nu_mul(p.w, p.s.coef.d[i], k))
        i += 1
    }
}

fn lc_same(s: PvSums, a: int, from: int, n: int, k: int) -> bool {
    if s.n.d[a] != n || s.k.d[a] != k { return false }
    let at = s.at.d[a]
    mut i = 0
    while i < n {
        if s.atom.d[at + i] != s.atom.d[from + i] || s.coef.d[at + i] != s.coef.d[from + i] { return false }
        i += 1
    }
    return true
}

// Writes the terms in the order of their atoms behind the last sum; returns their number
fn lc_sort(mut s: PvSums) -> int {
    let from = s.atom.n
    mut i = 0
    while i < s.sa.n {
        let a = s.sa.d[i]
        let c = s.sc.d[i]
        if c != 0 {
            mut j = ints_push(s.atom, a)
            ints_push(s.coef, c)
            while j > from {
                if s.atom.d[j - 1] < a { break }
                s.atom.d[j] = s.atom.d[j - 1]
                s.coef.d[j] = s.coef.d[j - 1]
                j -= 1
            }
            s.atom.d[j] = a
            s.coef.d[j] = c
        }
        i += 1
    }
    return s.atom.n - from
}

// The sum that is being made becomes a value; equal sums are one value
fn lc_seal(mut p: Prover) -> int {
    let from = p.s.atom.n
    let k = p.s.sk
    let n = lc_sort(p.s)
    p.s.sa.n = 0
    p.s.sc.n = 0
    p.s.sk = 0
    if p.bad || p.w.bad || n > 100 {
        p.s.atom.n = from
        p.s.coef.n = from
        p.bad = true
        return 0
    }
    if p.s.at.n * 2 > len(p.s.slots) { lcs_grow(p.s) }
    let mask = len(p.s.slots) - 1
    mut h = nu_hash(77, k)
    mut i = from
    while i < from + n {
        h = nu_hash(nu_hash(h, p.s.atom.d[i]), p.s.coef.d[i])
        i += 1
    }
    mut q = h & mask
    while p.s.slots[q] != 0 {
        if lc_same(p.s, p.s.slots[q], from, n, k) {
            p.s.atom.n = from
            p.s.coef.n = from
            return p.s.slots[q]
        }
        q = (q + 1) & mask
    }
    ints_push(p.s.at, from)
    ints_push(p.s.n, n)
    ints_push(p.s.k, k)
    ints_push(p.s.slot, q)
    p.s.slots[q] = p.s.at.n - 1
    return p.s.at.n - 1
}

fn lcs_grow(mut s: PvSums) {
    let size = len(s.slots) * 2
    mut fresh = i64_buf(size)
    mut a = 1
    while a < s.at.n {
        mut h = nu_hash(77, s.k.d[a])
        mut i = s.at.d[a]
        while i < s.at.d[a] + s.n.d[a] {
            h = nu_hash(nu_hash(h, s.atom.d[i]), s.coef.d[i])
            i += 1
        }
        mut q = h & (size - 1)
        while fresh[q] != 0 { q = (q + 1) & (size - 1) }
        fresh[q] = a
        s.slot.d[a] = q
        a += 1
    }
    s.slots = fresh
}

// Forgets the newest sums
fn lcs_back(mut s: PvSums, n: int) {
    while s.at.n > n {
        let a = s.at.n - 1
        s.slots[s.slot.d[a]] = 0
        s.atom.n = s.at.d[a]
        s.coef.n = s.at.d[a]
        s.at.n = a
        s.n.n = a
        s.k.n = a
        s.slot.n = a
    }
}

// k * v + n * w + rest
fn lc_lin(mut p: Prover, v: int, k: int, w: int, n: int, rest: int) -> int {
    lc_add(p, v, k)
    lc_add(p, w, n)
    p.s.sk = nu_add(p.w, p.s.sk, rest)
    return lc_seal(p)
}

fn lc_const(mut p: Prover, k: int) -> int {
    p.s.sk = k
    return lc_seal(p)
}

fn lc_is_const(p: Prover, s: int) -> bool { if s == 0 { return false } ; return p.s.n.d[s] == 0 }

// ---- atoms -------------------------------------------------------------------------------
fn atoms_new() -> PvAtoms {
    return PvAtoms { k: ints_new(1024), x: ints_new(1024), y: ints_new(1024), z: ints_new(1024), w: ints_new(1024),
                     node: ints_new(1024), env: ints_new(1024), sum: ints_new(1024), slot: ints_new(1024), slots: i64_buf(4096), mask: ints_new(1024),
                     occ: ints_new(1024), col: ints_new(1024), now: ints_new(1024), stamp: ints_new(1024), def: ints_new(1024), grp: ints_new(1024) }
}

fn ao_blank(mut a: PvAtoms) {
    ints_push(a.k, 0)
    ints_push(a.x, 0)
    ints_push(a.y, 0)
    ints_push(a.z, 0)
    ints_push(a.w, 0)
    ints_push(a.node, 0)
    ints_push(a.env, 0)
    ints_push(a.sum, 0)
    ints_push(a.slot, 0)
    ints_push(a.mask, 0)
    ints_push(a.occ, 0)
    ints_push(a.col, 0)
    ints_push(a.now, 0)
    ints_push(a.stamp, 0)
    ints_push(a.def, 0)
    ints_push(a.grp, 0)
}

// Bit of atoms that contain the placeholder of a quantifier
fn PK_OPEN() -> int { return 2305843009213693952 }

fn ao_hash(k: int, x: int, y: int, z: int, w: int) -> int { return nu_hash(nu_hash(nu_hash(nu_hash(k * 7919, x), y), z), w) }

// The atom with this content
fn ao_make(mut p: Prover, k: int, x: int, y: int, z: int, w: int) -> int {
    if p.a.k.n * 2 > len(p.a.slots) { atoms_grow(p.a) }
    let mask = len(p.a.slots) - 1
    mut q = ao_hash(k, x, y, z, w) & mask
    while p.a.slots[q] != 0 {
        let a = p.a.slots[q]
        if p.a.x.d[a] == x && p.a.k.d[a] == k {
            if p.a.y.d[a] == y && p.a.z.d[a] == z && p.a.w.d[a] == w { return a }
        }
        q = (q + 1) & mask
    }
    ints_push(p.a.x, x)
    ints_push(p.a.y, y)
    ints_push(p.a.z, z)
    ints_push(p.a.w, w)
    ints_push(p.a.node, 0)
    ints_push(p.a.env, 0)
    ints_push(p.a.sum, 0)
    ints_push(p.a.slot, q)
    ints_push(p.a.mask, if p.news == 0 { 0 } else { ao_mask(p, k, x, y, z, w) })
    ints_push(p.a.occ, 0)
    ints_push(p.a.col, 0)
    ints_push(p.a.now, 0)
    ints_push(p.a.stamp, 0)
    ints_push(p.a.def, 0)
    ints_push(p.a.grp, 0)
    let fresh = ints_push(p.a.k, k)
    p.a.slots[q] = fresh
    return fresh
}

// The atom with this content if it exists, else 0
fn ao_find(p: Prover, k: int, x: int, y: int, z: int, w: int) -> int {
    let mask = len(p.a.slots) - 1
    mut q = ao_hash(k, x, y, z, w) & mask
    while p.a.slots[q] != 0 {
        let a = p.a.slots[q]
        if p.a.x.d[a] == x && p.a.k.d[a] == k {
            if p.a.y.d[a] == y && p.a.z.d[a] == z && p.a.w.d[a] == w { return a }
        }
        q = (q + 1) & mask
    }
    return 0
}

fn atoms_grow(mut a: PvAtoms) {
    let size = len(a.slots) * 2
    mut fresh = i64_buf(size)
    mut i = 1
    while i < a.k.n {
        mut q = ao_hash(a.k.d[i], a.x.d[i], a.y.d[i], a.z.d[i], a.w.d[i]) & (size - 1)
        while fresh[q] != 0 { q = (q + 1) & (size - 1) }
        fresh[q] = i
        a.slot.d[i] = q
        i += 1
    }
    a.slots = fresh
}

// Forgets the newest atoms
fn atoms_back(mut a: PvAtoms, n: int) {
    mut i = a.k.n - 1
    while i >= n {
        a.slots[a.slot.d[i]] = 0
        i -= 1
    }
    a.k.n = n
    a.x.n = n
    a.y.n = n
    a.z.n = n
    a.w.n = n
    a.node.n = n
    a.env.n = n
    a.sum.n = n
    a.slot.n = n
    a.mask.n = n
    a.occ.n = n
    a.col.n = n
    a.now.n = n
    a.stamp.n = n
    a.def.n = n
    a.grp.n = n
}

fn lc_mask(p: Prover, s: int) -> int {
    mut m = 0
    mut i = p.s.at.d[s]
    let to = i + p.s.n.d[s]
    while i < to {
        m = bor(m, p.a.mask.d[p.s.atom.d[i]])
        i += 1
    }
    return m
}

fn fo_mask(p: Prover, f: int) -> int { return p.a.mask.d[if f < 0 { 0 - f } else { f }] }

fn ao_mask(p: Prover, k: int, x: int, y: int, z: int, w: int) -> int {
    if k == PK_VAR() || k == PK_FUN() || k == PK_NEW() { return 0 }
    if k == PK_MUL() { return bor(bor(p.a.mask.d[x], p.a.mask.d[y]), bor(p.a.mask.d[z], p.a.mask.d[w])) }
    if k == PK_DIV() || k == PK_MIN() { return bor(lc_mask(p, x), lc_mask(p, y)) }
    if k == PK_IF() { return bor(fo_mask(p, x), bor(lc_mask(p, y), lc_mask(p, z))) }
    if k == PK_APP() { return bor(p.a.mask.d[x], p.a.mask.d[y]) }
    if k == PK_SET() { return bor(p.a.mask.d[x], bor(lc_mask(p, y), lc_mask(p, z))) }
    if k == PK_PICK() { return bor(fo_mask(p, x), bor(p.a.mask.d[y], p.a.mask.d[z])) }
    if k == PK_PART() { return bor(p.a.mask.d[x], lc_mask(p, y)) }
    if k == PK_LIST() { return bor(if z == 1 { p.a.mask.d[x] } else { lc_mask(p, x) }, p.a.mask.d[y]) }
    if k == PK_ENV() { return if w > 1 { p.a.mask.d[z] } else { bor(lc_mask(p, y), p.a.mask.d[z]) } }
    if k == PK_GE() || k == PK_EQ() { return lc_mask(p, x) }
    if k == PK_BOTH() { return bor(fo_mask(p, x), fo_mask(p, y)) }
    return bor(p.a.mask.d[y], bor(lc_mask(p, z), lc_mask(p, w)))
}

// The sum that consists of this atom
fn ao_sum(mut p: Prover, a: int) -> int {
    if p.a.sum.d[a] == 0 {
        ints_push(p.s.sa, a)
        ints_push(p.s.sc, 1)
        p.a.sum.d[a] = lc_seal(p)
    }
    return p.a.sum.d[a]
}

// Product of two products of atoms (0 = one); -1 when it has more than four factors
fn ao_times(mut p: Prover, a: int, b: int) -> int {
    if a == 0 { return b }
    if b == 0 { return a }
    let left = p.a.k.d[a] == PK_MUL()
    let right = p.a.k.d[b] == PK_MUL()
    if !left && !right { return ao_make(p, PK_MUL(), max2(a, b), min2(a, b), 0, 0) }
    p.f4.n = 0
    if left { ao_factors(p, a) } else { ints_push(p.f4, a) }
    if right { ao_factors(p, b) } else { ints_push(p.f4, b) }
    if p.f4.n > 4 { return 0 - 1 }
    ao_order(p)
    return ao_make(p, PK_MUL(), p.f4.d[0], p.f4.d[1], p.f4.d[2], p.f4.d[3])
}

// The factors in p.f4 from the newest to the oldest, 0 for missing ones
fn ao_order(mut p: Prover) {
    mut i = 1
    while i < p.f4.n {
        mut j = i
        while j > 0 {
            if p.f4.d[j - 1] >= p.f4.d[j] { break }
            let t = p.f4.d[j]
            p.f4.d[j] = p.f4.d[j - 1]
            p.f4.d[j - 1] = t
            j -= 1
        }
        i += 1
    }
    while p.f4.n < 4 { ints_push(p.f4, 0) }
}

fn ao_factors(mut p: Prover, a: int) {
    ints_push(p.f4, p.a.x.d[a])
    ints_push(p.f4, p.a.y.d[a])
    if p.a.z.d[a] != 0 { ints_push(p.f4, p.a.z.d[a]) }
    if p.a.w.d[a] != 0 { ints_push(p.f4, p.a.w.d[a]) }
}

// sum += sign * v * w
fn lc_prod(mut p: Prover, v: int, w: int, minus: bool) {
    if v == 0 || w == 0 {
        p.bad = true
        return
    }
    let kv = p.s.k.d[v]
    let kw = p.s.k.d[w]
    let nv = p.s.n.d[v]
    let nw = p.s.n.d[w]
    if nv * nw > 400 { p.bad = true }
    mut i = 0 - 1
    while i < nv && !p.bad {
        let a = if i < 0 { 0 } else { p.s.atom.d[p.s.at.d[v] + i] }
        mut ca = if i < 0 { kv } else { p.s.coef.d[p.s.at.d[v] + i] }
        if minus { ca = nu_neg(p.w, ca) }
        mut j = 0 - 1
        while j < nw && ca != 0 {
            let b = if j < 0 { 0 } else { p.s.atom.d[p.s.at.d[w] + j] }
            let cb = if j < 0 { kw } else { p.s.coef.d[p.s.at.d[w] + j] }
            if cb != 0 {
                let c = nu_mul(p.w, ca, cb)
                let m = ao_times(p, a, b)
                if m < 0 { p.bad = true }
                if m == 0 { p.s.sk = nu_add(p.w, p.s.sk, c) } else { lc_put(p, m, c) }
            }
            j += 1
        }
        i += 1
    }
}

// ---- values of nodes -----------------------------------------------------------------------
// The value of node n when its open variables mean what e says: a sum, an atom (function, list) or a formula (-f = not f). 0 = undefined
fn va_node(mut p: Prover, n: int, e: int) -> int {
    if e == 0 { return p.nd.val.d[n] }
    if p.nd.free.d[n] == 0 && (p.a.w.d[e] == 0 || n < p.b.young) { return p.nd.val.d[n] }
    p.deep += 1
    mut v = 0
    if p.deep < 300 { v = va_make(p, n, e) }
    p.deep -= 1
    if v == 0 { p.bad = true }
    return v
}

fn va_make(mut p: Prover, n: int, e: int) -> int {
    let k = p.t.k.d[n]
    let a = p.t.a.d[n]
    let b = p.t.b.d[n]
    if k == X_INT() { return lc_const(p, nu_pack(p.w, a, b)) }
    if k == X_VAR() || k == X_FUN() || k == X_IDX() {
        mut q = e
        while q != 0 {
            if p.a.x.d[q] == n { return p.a.y.d[q] }
            q = p.a.z.d[q]
        }
        if k == X_VAR() { return va_atom(p, PK_VAR(), n, 0, 0, n, 0) }
        if k == X_FUN() { return va_from(p, ao_make(p, PK_FUN(), n, 0, 0, 0), n, 0) }
        return 0
    }
    if k == X_ALL() || k == X_ANY() {
        let first = va_node(p, b, e)
        let end = va_node(p, p.t.c.d[n], e)
        if first == 0 || end == 0 { return 0 }
        let all = va_from(p, ao_make(p, PK_ALL(), n, e, first, end), n, e)
        return if k == X_ANY() { 0 - all } else { all }
    }
    let x = va_node(p, a, e)
    if x == 0 { return 0 }
    if k == X_NOT() { return 0 - x }
    if k == X_LIST() {
        let g = if p.t.k.d[a] == X_FUN() || (p.t.k.d[a] >= X_PICK() && p.t.k.d[a] <= X_PART()) { 1 } else { 0 }
        if b == 0 { return ao_make(p, PK_LIST(), x, 0, g, 0) }
        let rest = va_node(p, b, e)
        if rest == 0 { return 0 }
        return ao_make(p, PK_LIST(), x, rest, g, 0)
    }
    let y = va_node(p, b, e)
    if y == 0 { return 0 }
    if k >= X_IF() && k <= X_SET() {
        let z = va_node(p, p.t.c.d[n], e)
        if z == 0 { return 0 }
        if k == X_IF() { return va_atom(p, PK_IF(), x, y, z, n, e) }
        return va_from(p, ao_make(p, if k == X_SET() { PK_SET() } else { PK_PICK() }, x, y, z, 0), n, e)
    }
    return va_two(p, k, x, y, n, e)
}

// Remembers how to name the atom in a certificate; names without open variables are better
fn va_from(mut p: Prover, a: int, n: int, e: int) -> int {
    if p.a.node.d[a] == 0 || (e == 0 && p.a.env.d[a] != 0) {
        p.a.node.d[a] = n
        p.a.env.d[a] = if e == 0 { 0 } else { if p.nd.free.d[n] == 0 && (p.a.w.d[e] == 0 || n < p.b.young) { 0 } else { e } }
    }
    return a
}

fn va_atom(mut p: Prover, k: int, x: int, y: int, z: int, n: int, e: int) -> int { return ao_sum(p, va_from(p, ao_make(p, k, x, y, z, 0), n, e)) }

fn va_two(mut p: Prover, k: int, x: int, y: int, n: int, e: int) -> int {
    if k == X_ADD() { return lc_lin(p, x, 1, y, 1, 0) }
    if k == X_SUB() { return lc_lin(p, x, 1, y, 0 - 1, 0) }
    if k == X_LE() { return va_form(p, PK_GE(), lc_lin(p, y, 1, x, 0 - 1, 0)) }
    if k == X_LT() { return va_form(p, PK_GE(), lc_lin(p, y, 1, x, 0 - 1, 0 - 1)) }
    if k == X_EQ() { return va_form(p, PK_EQ(), lc_lin(p, x, 1, y, 0 - 1, 0)) }
    if k == X_BOTH() { return ao_make(p, PK_BOTH(), x, y, 0, 0) }
    if k == X_EITHER() { return 0 - ao_make(p, PK_BOTH(), 0 - x, 0 - y, 0, 0) }
    if k == X_MUL() {
        lc_prod(p, x, y, false)
        return lc_seal(p)
    }
    if k == X_DIV() { return va_atom(p, PK_DIV(), x, y, 0, n, e) }
    if k == X_MIN() { return va_atom(p, PK_MIN(), x, y, 0, n, e) }
    if k == X_MOD() {
        let q = va_atom(p, PK_DIV(), x, y, 0, tm_find(p, X_DIV(), p.t.a.d[n], p.t.b.d[n], 0, 0), e)
        lc_prod(p, y, q, true)
        lc_add(p, x, 1)
        return lc_seal(p)
    }
    if k == X_MAX() {
        let m = va_atom(p, PK_MIN(), x, y, 0, tm_find(p, X_MIN(), p.t.a.d[n], p.t.b.d[n], 0, 0), e)
        lc_add(p, x, 1)
        return lc_lin(p, y, 1, m, 0 - 1, 0)
    }
    if k == X_AND() {
        let args = ao_make(p, PK_LIST(), x, ao_make(p, PK_LIST(), y, 0, 0, 0), 0, 0)
        return va_atom(p, PK_APP(), ao_make(p, PK_FUN(), 0, 0, 0, 0), args, 0, n, e)
    }
    if k == X_PART() { return va_from(p, ao_make(p, PK_PART(), x, y, 0, 0), n, e) }
    if k == X_APP() { return va_call(p, x, y, n, e) }
    return 0
}

fn va_form(mut p: Prover, k: int, s: int) -> int {
    if s == 0 { return 0 }
    return ao_make(p, k, s, 0, 0, 0)
}

// Value of function f for a list of arguments; n = 0: no node says this
fn va_call(mut p: Prover, f: int, args: int, n: int, e: int) -> int {
    if p.a.k.d[f] == PK_PART() {
        if p.a.z.d[args] == 1 { return 0 }
        let i = lc_lin(p, p.a.y.d[f], 1, p.a.x.d[args], 1, 0)
        if i == 0 { return 0 }
        return va_call(p, p.a.x.d[f], ao_make(p, PK_LIST(), i, p.a.y.d[args], 0, 0), n, e)
    }
    let a = ao_make(p, PK_APP(), f, args, 0, 0)
    if n != 0 { va_from(p, a, n, e) }
    return ao_sum(p, a)
}

// One more name: a variable of a quantifier with a sum, or an unknown of a head with a sum or a function
fn va_name(mut p: Prover, name: int, value: int, older: int) -> int {
    let k = p.t.k.d[name]
    let sub = b2i(k != X_IDX())
    return ao_make(p, PK_ENV(), name, value, older, bor(bor(sub, p.a.w.d[older] & 1), 2 * b2i(k == X_FUN())))
}

// ---- nodes: equal nodes are one ----------------------------------------------------------------
fn tm_hash(k: int, a: int, b: int, c: int, d: int) -> int { return ao_hash(k + 40, a, b, c, d) }

fn tm_slot(p: Prover, k: int, a: int, b: int, c: int, d: int) -> int {
    let mask = len(p.nd.slots) - 1
    mut q = tm_hash(k, a, b, c, d) & mask
    while p.nd.slots[q] != 0 {
        let n = p.nd.slots[q]
        if p.t.a.d[n] == a && p.t.k.d[n] == k {
            if p.t.b.d[n] == b && p.t.c.d[n] == c && p.t.d.d[n] == d { return q }
        }
        q = (q + 1) & mask
    }
    return q
}

fn tm_find(p: Prover, k: int, a: int, b: int, c: int, d: int) -> int { return p.nd.slots[tm_slot(p, k, a, b, c, d)] }

fn tm_make(mut p: Prover, k: int, a: int, b: int, c: int, d: int) -> int {
    if p.t.k.n * 2 > len(p.nd.slots) { nodes_grow(p) }
    let q = tm_slot(p, k, a, b, c, d)
    if p.nd.slots[q] != 0 { return p.nd.slots[q] }
    mut open = 0
    if k != X_INT() {
        open = bor(p.nd.free.d[b], p.nd.free.d[c])
        if k >= X_ALL() {
            open = bor(open, p.nd.free.d[d] - (p.nd.free.d[d] & p.nd.free.d[a]))
        } else { open = bor(open, bor(p.nd.free.d[a], p.nd.free.d[d])) }
    }
    let n = term_new(p.t, k, a, b, c, d)
    p.nd.slots[q] = n
    tm_enter(p, n, open)
    return n
}

// Unknowns and variables of quantifiers are new ones each time
fn tm_fresh(mut p: Prover, k: int, name: int, b: int, c: int, d: int) -> int {
    let n = term_new(p.t, k, name, b, c, d)
    if k == X_IDX() {
        tm_enter(p, n, 1 << (p.nd.serial % 60))
        p.nd.serial += 1
    } else { tm_enter(p, n, 0) }
    return n
}

fn tm_enter(mut p: Prover, n: int, open: int) {
    ints_push(p.nd.free, open)
    ints_push(p.nd.val, 0)
    ints_push(p.m.now, 0)
    ints_push(p.m.at, 0)
    if open == 0 {
        va_begin(p)
        // a number of the last question may be one of this term, too
        p.w.top = 0
        p.w.count = 0
        let v = va_make(p, n, 0)
        if !p.bad && !p.w.bad { p.nd.val.d[n] = v }
        if p.w.top > p.w.base { p.w.base = p.w.top }
        va_begin(p)
    }
}

fn va_begin(mut p: Prover) {
    p.bad = false
    p.w.bad = false
    p.deep = 0
}

fn nodes_grow(mut p: Prover) {
    let size = len(p.nd.slots) * 2
    p.nd.slots = i64_buf(size)
    mut n = 1
    while n < p.t.k.n {
        let k = p.t.k.d[n]
        if k != X_VAR() && k != X_FUN() && k != X_IDX() {
            let q = tm_slot(p, k, p.t.a.d[n], p.t.b.d[n], p.t.c.d[n], p.t.d.d[n])
            p.nd.slots[q] = n
        }
        n += 1
    }
}

// ---- terms --------------------------------------------------------------------------------------
fn t_big(mut p: Prover, h: int, l: int) -> int { return tm_make(p, X_INT(), h, l, 0, 0) }      // h * 2^62 + l
fn t_int(mut p: Prover, v: int) -> int { return t_big(p, v >> 62, v & NU_LOW62()) }
fn t_pow2(mut p: Prover, k: int) -> int {
    if k < 0 || k > 120 { return 0 }
    if k < 62 { return t_big(p, 0, 1 << k) }
    return t_big(p, 1 << (k - 62), 0)
}
fn t_num(mut p: Prover, a: int) -> int {
    nu_get(p.w, a)
    return t_big(p, p.w.rh, p.w.rl)
}

fn t_is_int(p: Prover, a: int) -> bool { return p.t.k.d[a] == X_INT() && p.nd.val.d[a] != 0 }
fn t_number(p: Prover, a: int) -> int { return p.s.k.d[p.nd.val.d[a]] }
fn t_is(p: Prover, a: int, v: int) -> bool { if t_is_int(p, a) { return t_number(p, a) == v } ; return false }

// The limits of an unknown hold everywhere, so there must always be a number between them: they differ by a constant, or there is
// only one. 0 = the upper one cannot be used
fn t_upper(mut p: Prover, lo: int, hi: int) -> int {
    if lo == 0 || hi == 0 { return hi }
    va_begin(p)
    let way = lc_lin(p, p.nd.val.d[hi], 1, p.nd.val.d[lo], 0 - 1, 0)
    if !lc_is_const(p, way) { return 0 }
    return if nu_sign(p.w, p.s.k.d[way]) < 0 { 0 } else { hi }
}
fn t_closed(p: Prover, a: int) -> int { return if p.nd.val.d[a] == 0 { 0 } else { a } }

// An upper limit that is not a constant above the lower one is a fact at the present place
fn t_var(mut p: Prover, name: int, lo: int, hi: int) -> int {
    let l = t_closed(p, lo)
    let h = t_closed(p, hi)
    let most = t_upper(p, l, h)
    let x = tm_fresh(p, X_VAR(), name, l, most, 0)
    if most != h { pv_assume(p, f_le(p, x, h)) }
    return x
}
fn t_idx(mut p: Prover, name: int) -> int { return tm_fresh(p, X_IDX(), name, 0, 0, 0) }
fn t_fun(mut p: Prover, name: int, lo: int, hi: int) -> int { return t_run(p, name, lo, hi, 0) }
fn t_run(mut p: Prover, name: int, lo: int, hi: int, size: int) -> int {
    let l = t_closed(p, lo)
    return tm_fresh(p, X_FUN(), name, l, t_upper(p, l, t_closed(p, hi)), t_closed(p, size))
}

// Is it surely at least zero, by the ranges alone?
fn t_ge0(p: Prover, n: int, deep: int) -> bool {
    let k = p.t.k.d[n]
    let a = p.t.a.d[n]
    let b = p.t.b.d[n]
    let more = deep + 1
    if deep > 8 || n == 0 { return false }
    if k == X_INT() { return a >= 0 }
    if k == X_VAR() || k == X_FUN() { return t_ge0(p, b, more) }
    if k == X_APP() { if p.t.k.d[a] == X_FUN() { return t_ge0(p, a, more) } }
    if k == X_MOD() || k == X_DIV() {
        if !t_is_int(p, b) || t_is(p, b, 0) { return false }
        if p.t.a.d[b] < 0 { return false }
        return if k == X_MOD() { true } else { t_ge0(p, a, more) }
    }
    if k == X_IF() { if t_ge0(p, b, more) { return t_ge0(p, p.t.c.d[n], more) } }
    if k == X_MAX() || k == X_AND() { if t_ge0(p, a, more) { return true } ; return t_ge0(p, b, more) }
    if k == X_ADD() || k == X_MUL() || k == X_MIN() { if t_ge0(p, a, more) { return t_ge0(p, b, more) } }
    return false
}

fn t_add(mut p: Prover, a: int, b: int) -> int {
    if t_is(p, a, 0) { return b }
    if t_is(p, b, 0) { return a }
    if t_is_int(p, a) && t_is_int(p, b) { return t_num(p, nu_add(p.w, t_number(p, a), t_number(p, b))) }
    return tm_make(p, X_ADD(), a, b, 0, 0)
}
fn t_sub(mut p: Prover, a: int, b: int) -> int {
    if t_is(p, b, 0) { return a }
    if t_is_int(p, a) && t_is_int(p, b) { return t_num(p, nu_add(p.w, t_number(p, a), nu_neg(p.w, t_number(p, b)))) }
    return tm_make(p, X_SUB(), a, b, 0, 0)
}
fn t_neg(mut p: Prover, a: int) -> int { return t_sub(p, t_int(p, 0), a) }
fn t_mul(mut p: Prover, a: int, b: int) -> int {
    if t_is(p, a, 1) { return b }
    if t_is(p, b, 1) { return a }
    if t_is(p, a, 0) || t_is(p, b, 0) { return t_int(p, 0) }
    if t_is_int(p, a) && t_is_int(p, b) {
        va_begin(p)
        let v = nu_mul(p.w, t_number(p, a), t_number(p, b))
        if !p.w.bad { return t_num(p, v) }
    }
    return tm_make(p, X_MUL(), a, b, 0, 0)
}

// Rounded down, for b > 0
fn t_div(mut p: Prover, a: int, b: int) -> int {
    if t_is(p, b, 1) { return a }
    if t_is_int(p, a) && t_is_int(p, b) && p.t.a.d[b] >= 0 && !t_is(p, b, 0) { return t_num(p, nu_div(p.w, t_number(p, a), t_number(p, b))) }
    return tm_make(p, X_DIV(), a, b, 0, 0)
}
fn t_mod(mut p: Prover, a: int, b: int) -> int {
    if t_is(p, b, 1) { return t_int(p, 0) }
    let q = t_div(p, a, b)
    if t_is_int(p, q) && t_is_int(p, a) { return t_sub(p, a, t_mul(p, b, q)) }
    return tm_make(p, X_MOD(), a, b, 0, 0)
}

// Rounded to zero, as the operators / and % of the language
fn t_quot(mut p: Prover, a: int, b: int) -> int {
    let zero = t_int(p, 0)
    if t_is_int(p, b) {
        if p.t.a.d[b] < 0 { return t_neg(p, t_quot(p, a, t_neg(p, b))) }
        if t_ge0(p, a, 0) { return t_div(p, a, b) }
        if t_is_int(p, a) { return t_neg(p, t_div(p, t_neg(p, a), b)) }
        return t_if(p, f_le(p, zero, a), t_div(p, a, b), t_neg(p, t_div(p, t_neg(p, a), b)))
    }
    let minus = t_neg(p, b)
    if t_ge0(p, b, 0) {
        if t_ge0(p, a, 0) { return t_div(p, a, b) }
        return t_if(p, f_le(p, zero, a), t_div(p, a, b), t_neg(p, t_div(p, t_neg(p, a), b)))
    }
    let up = t_if(p, f_le(p, zero, a), t_div(p, a, b), t_neg(p, t_div(p, t_neg(p, a), b)))
    let down = t_if(p, f_le(p, zero, a), t_neg(p, t_div(p, a, minus)), t_div(p, t_neg(p, a), minus))
    return t_if(p, f_lt(p, zero, b), up, down)
}
fn t_rem(mut p: Prover, a: int, b: int) -> int {
    if t_ge0(p, a, 0) && t_ge0(p, b, 0) { return t_mod(p, a, b) }
    return t_sub(p, a, t_mul(p, b, t_quot(p, a, b)))
}

fn t_shl(mut p: Prover, a: int, k: int) -> int { return t_mul(p, a, t_pow2(p, k)) }
fn t_shr(mut p: Prover, a: int, k: int) -> int { return t_div(p, a, t_pow2(p, k)) }

// The bits lo .. hi of a, at their places
fn t_field(mut p: Prover, a: int, lo: int, hi: int) -> int {
    return t_mul(p, t_mod(p, t_div(p, a, t_pow2(p, lo)), t_pow2(p, hi - lo)), t_pow2(p, lo))
}

// Bits of both. A constant mask is a sum of fields of bits; a mask with many fields stays an operation about which only limits are known
fn t_band(mut p: Prover, a: int, b: int) -> int {
    if t_is_int(p, a) && !t_is_int(p, b) { return t_band(p, b, a) }
    if a == b { return a }
    if !t_is_int(p, b) { return tm_make(p, X_AND(), a, b, 0, 0) }
    if p.t.a.d[b] < 0 { return t_sub(p, a, t_band(p, a, t_sub(p, t_int(p, 0 - 1), b))) }      // the other bits are taken away
    let h = p.t.a.d[b]
    let l = p.t.b.d[b]
    mut r = t_int(p, 0)
    mut lo = 0
    mut fields = 0
    while lo < 122 {
        while lo < 122 && t_bit(h, l, lo) == 0 { lo += 1 }
        mut hi = lo
        while hi < 122 && t_bit(h, l, hi) == 1 { hi += 1 }
        if hi > lo {
            r = t_add(p, r, t_field(p, a, lo, hi))
            fields += 1
        }
        if fields > 8 { return tm_make(p, X_AND(), a, b, 0, 0) }
        lo = hi
    }
    return r
}
fn t_bit(h: int, l: int, i: int) -> int { if i < 62 { return (l >> i) & 1 } ; return (h >> (i - 62)) & 1 }
fn t_bor(mut p: Prover, a: int, b: int) -> int { return t_sub(p, t_add(p, a, b), t_band(p, a, b)) }
fn t_bxor(mut p: Prover, a: int, b: int) -> int { return t_sub(p, t_add(p, a, b), t_mul(p, t_int(p, 2), t_band(p, a, b))) }

fn t_min(mut p: Prover, a: int, b: int) -> int {
    if a == b { return a }
    if t_is_int(p, a) && t_is_int(p, b) { return if nu_less(p.w, t_number(p, a), t_number(p, b)) { a } else { b } }
    return tm_make(p, X_MIN(), a, b, 0, 0)
}
fn t_max(mut p: Prover, a: int, b: int) -> int {
    let m = t_min(p, a, b)
    if m == a { return b }
    if m == b { return a }
    return tm_make(p, X_MAX(), a, b, 0, 0)
}
fn t_abs(mut p: Prover, a: int) -> int {
    if t_ge0(p, a, 0) { return a }
    return t_max(p, a, t_neg(p, a))
}
fn t_if(mut p: Prover, c: int, a: int, b: int) -> int {
    if a == b || c == p.yes { return a }
    if c == p.no { return b }
    return tm_make(p, X_IF(), c, a, b, 0)
}
fn t_truth(mut p: Prover, f: int) -> int { return t_if(p, f, t_int(p, 1), t_int(p, 0)) }

fn t_list(mut p: Prover, a: int, rest: int) -> int { return tm_make(p, X_LIST(), a, rest, 0, 0) }
fn t_app(mut p: Prover, g: int, args: Ints) -> int {
    mut list = 0
    mut i = args.n - 1
    while i >= 0 {
        list = t_list(p, args.d[i], list)
        i -= 1
    }
    return tm_make(p, X_APP(), g, list, 0, 0)
}
fn t_app1(mut p: Prover, g: int, a: int) -> int { return tm_make(p, X_APP(), g, t_list(p, a, 0), 0, 0) }
fn t_app2(mut p: Prover, g: int, a: int, b: int) -> int {
    let rest = t_list(p, b, 0)
    return tm_make(p, X_APP(), g, t_list(p, a, rest), 0, 0)
}

// ---- runs --------------------------------------------------------------------------------------------
fn t_len(p: Prover, r: int) -> int { return p.t.d.d[r] }

// 1 = the terms are equal whatever the unknowns are, 0 = they differ by a constant, 2 = who knows
fn t_equal(p: Prover, a: int, b: int) -> int {
    if a == b { return 1 }
    let v = p.nd.val.d[a]
    let w = p.nd.val.d[b]
    if v == 0 || w == 0 { return 2 }
    if v == w { return 1 }
    if lc_same(p.s, v, p.s.at.d[w], p.s.n.d[w], p.s.k.d[v]) { return 0 }
    return 2
}

fn t_at(mut p: Prover, r: int, i: int) -> int {
    mut run = r
    while p.t.k.d[run] == X_SET() {
        let same = t_equal(p, p.t.b.d[run], i)
        if same == 1 { return p.t.c.d[run] }
        if same == 2 { break }
        run = p.t.a.d[run]
    }
    if p.t.k.d[run] == X_PART() { return t_at(p, p.t.a.d[run], t_add(p, p.t.b.d[run], i)) }
    return t_app1(p, run, i)
}
fn t_store(mut p: Prover, r: int, i: int, v: int) -> int {
    mut run = r
    if p.t.k.d[r] == X_SET() { if t_equal(p, p.t.b.d[r], i) == 1 { run = p.t.a.d[r] } }
    return tm_make(p, X_SET(), run, i, v, p.t.d.d[r])
}
fn t_push(mut p: Prover, r: int, v: int) -> int { return tm_make(p, X_SET(), r, t_len(p, r), v, t_add(p, t_len(p, r), t_int(p, 1))) }
fn t_part(mut p: Prover, r: int, from: int, size: int) -> int {
    if p.t.k.d[r] == X_PART() { return t_part(p, p.t.a.d[r], t_add(p, p.t.b.d[r], from), size) }
    return tm_make(p, X_PART(), r, from, 0, size)
}
fn t_pick(mut p: Prover, c: int, r: int, s: int) -> int {
    if r == s || c == p.yes { return r }
    if c == p.no { return s }
    let size = t_if(p, c, t_len(p, r), t_len(p, s))
    return tm_make(p, X_PICK(), c, r, s, size)
}

// ---- formulas -------------------------------------------------------------------------------------------
fn f_true(p: Prover) -> int { return p.yes }
fn f_false(p: Prover) -> int { return p.no }
fn f_bool(p: Prover, c: bool) -> int { if c { return p.yes } ; return p.no }

fn f_le(mut p: Prover, a: int, b: int) -> int {
    if a == b && a != 0 { return p.yes }
    if t_is_int(p, a) && t_is_int(p, b) { return f_bool(p, !nu_less(p.w, t_number(p, b), t_number(p, a))) }
    return tm_make(p, X_LE(), a, b, 0, 0)
}
fn f_lt(mut p: Prover, a: int, b: int) -> int {
    if a == b && a != 0 { return p.no }
    if t_is_int(p, a) && t_is_int(p, b) { return f_bool(p, nu_less(p.w, t_number(p, a), t_number(p, b))) }
    return tm_make(p, X_LT(), a, b, 0, 0)
}
fn f_ge(mut p: Prover, a: int, b: int) -> int { return f_le(p, b, a) }
fn f_gt(mut p: Prover, a: int, b: int) -> int { return f_lt(p, b, a) }
fn f_eq(mut p: Prover, a: int, b: int) -> int {
    if a == b && a != 0 { return p.yes }
    if t_is_int(p, a) && t_is_int(p, b) { return f_bool(p, t_number(p, a) == t_number(p, b)) }
    return tm_make(p, X_EQ(), a, b, 0, 0)
}
// An unknown that differs from its lowest (highest) value is above (below) it: no cases needed
fn f_ne(mut p: Prover, a: int, b: int) -> int {
    if p.t.k.d[a] == X_VAR() {
        if t_is_int(p, b) && p.t.b.d[a] == b { return f_lt(p, b, a) }
        if t_is_int(p, b) && p.t.c.d[a] == b { return f_lt(p, a, b) }
    }
    return f_not(p, f_eq(p, a, b))
}
fn f_nonzero(mut p: Prover, a: int) -> int {
    let zero = t_int(p, 0)
    if p.t.k.d[a] == X_IF() { if t_is(p, p.t.b.d[a], 1) && t_is(p, p.t.c.d[a], 0) { return p.t.a.d[a] } }
    if t_ge0(p, a, 0) { return f_lt(p, zero, a) }
    return f_ne(p, a, zero)
}
fn f_not(mut p: Prover, f: int) -> int {
    if f == p.yes { return p.no }
    if f == p.no { return p.yes }
    if p.t.k.d[f] == X_NOT() { return p.t.a.d[f] }
    return tm_make(p, X_NOT(), f, 0, 0, 0)
}
fn f_and(mut p: Prover, f: int, g: int) -> int {
    if f == p.yes || f == g || g == p.no { return g }
    if g == p.yes || f == p.no { return f }
    return tm_make(p, X_BOTH(), f, g, 0, 0)
}
fn f_or(mut p: Prover, f: int, g: int) -> int {
    if f == p.no || f == g || g == p.yes { return g }
    if g == p.no || f == p.yes { return f }
    return tm_make(p, X_EITHER(), f, g, 0, 0)
}
fn f_implies(mut p: Prover, f: int, g: int) -> int { return f_or(p, f_not(p, f), g) }
fn f_iff(mut p: Prover, f: int, g: int) -> int {
    let there = f_implies(p, f, g)
    return f_and(p, there, f_implies(p, g, f))
}
fn f_all(mut p: Prover, x: int, from: int, to: int, body: int) -> int {
    if body == p.yes { return body }
    return tm_make(p, X_ALL(), x, from, to, body)
}
fn f_any(mut p: Prover, x: int, from: int, to: int, body: int) -> int {
    if body == p.no { return body }
    return tm_make(p, X_ANY(), x, from, to, body)
}

// ---- facts ------------------------------------------------------------------------------------------------
fn fc_push(mut p: Prover, f: int, up: int, guard: int) -> int {
    ints_push(p.fc.tr.up, up)
    ints_push(p.fc.tr.guard, guard)
    ints_push(p.fc.deep, if p.fc.deep.n == 0 { 0 } else { p.fc.deep.d[up] + 1 })
    p.fc.here = ints_push(p.fc.tr.f, f)
    return p.fc.here
}

fn pv_here(p: Prover) -> int { return p.fc.here }
fn pv_mark(p: Prover) -> int { return p.fc.here }
fn pv_goto(mut p: Prover, pos: int) { if pos >= 0 && pos < p.fc.tr.f.n { p.fc.here = pos } }
fn pv_back(mut p: Prover, pos: int) { pv_goto(p, pos) }
fn pv_assume(mut p: Prover, f: int) -> int { return fc_push(p, f, p.fc.here, 0) }

// Loads the facts of the present position; what it shares with the last one stays
fn fa_load(mut p: Prover) {
    p.it.way.n = 0
    mut f = p.fc.here
    while f != 0 {
        let d = p.fc.deep.d[f]
        if d < p.it.path.n { if p.it.path.d[d] == f { break } }
        ints_push(p.it.way, f)
        f = p.fc.tr.up.d[f]
    }
    fa_unload(p, p.fc.deep.d[f])
    if p.it.way.n == 0 { return }
    p.w.top = 0
    mut i = p.it.way.n - 1
    while i >= 0 {
        fa_enter(p, p.it.way.d[i])
        i -= 1
    }
    // what is loaded stays for the next questions, so the wide numbers in it stay, too
    if p.w.top > p.w.base { p.w.base = p.w.top }
}

fn fa_unload(mut p: Prover, deep: int) {
    if p.it.path.n <= deep + 1 { return }
    let n = p.it.first.d[deep + 1]
    mut i = p.it.use_item.n - 1
    while i >= 0 {
        if p.it.use_item.d[i] < n { break }
        i -= 1
    }
    // uses stand in the order of their items; each one is the newest of its atom when it goes
    mut u = p.it.use_item.n - 1
    while u > i {
        let a = p.it.use_next.d[u] >> 32
        p.a.occ.d[a] = p.it.use_next.d[u] & 4294967295
        u -= 1
    }
    p.it.use_item.n = i + 1
    p.it.use_next.n = i + 1
    p.it.kind.n = n
    p.it.v.n = n
    p.it.fact.n = n
    p.it.node.n = n
    p.it.head.n = n
    p.it.j.n = n
    p.it.cand.n = n
    p.it.live.n = n
    p.it.mark.n = n
    p.it.grp.n = n
    p.it.grpat.n = n
    p.it.path.n = deep + 1
    p.it.first.n = deep + 1
    if p.it.wrong > n { p.it.wrong = 0 }
}

fn fa_enter(mut p: Prover, f: int) {
    ints_push(p.it.path, f)
    ints_push(p.it.first, p.it.kind.n)
    let n = p.fc.tr.f.d[f]
    if n < 0 { lu_enter(p, f) } else { fa_node(p, f, n, 0, 0) }
}

// guard: node of a condition for the formula, 0 = none
fn fa_node(mut p: Prover, f: int, n: int, guard: int, cand: int) {
    mut v = p.nd.val.d[n]
    if v == 0 { return }
    if guard != 0 {
        if p.nd.val.d[guard] == 0 { return }
        v = 0 - ao_make(p, PK_BOTH(), p.nd.val.d[guard], 0 - v, 0, 0)
    }
    fa_flat(p, v, f, n, p.it.kind.n, 0, cand)
}

// Takes a formula apart, in the same order as the checker; returns the next slot
fn fa_flat(mut p: Prover, v: int, f: int, n: int, head: int, j: int, cand: int) -> int {
    let a = if v < 0 { 0 - v } else { v }
    let k = p.a.k.d[a]
    if k == PK_GE() {
        fa_item(p, 0, if v > 0 { p.a.x.d[a] } else { lc_lin(p, p.a.x.d[a], 0 - 1, 1, 0, 0 - 1) }, f, n, head, j, cand)
        return j + 1
    }
    if k == PK_EQ() && v > 0 {
        fa_item(p, 1, p.a.x.d[a], f, n, head, j, cand)
        return j + 2
    }
    if k == PK_BOTH() && v > 0 {
        let next = fa_flat(p, p.a.x.d[a], f, n, head, j, cand)
        return fa_flat(p, p.a.y.d[a], f, n, head, next, cand)
    }
    fa_item(p, 2, v, f, n, head, j, cand)
    return j + 1
}

fn fa_item(mut p: Prover, kind: int, v: int, f: int, n: int, head: int, j: int, cand: int) {
    if v == 0 { return }
    let i = ints_push(p.it.kind, kind)
    ints_push(p.it.v, v)
    ints_push(p.it.fact, f)
    ints_push(p.it.node, n)
    ints_push(p.it.head, head)
    ints_push(p.it.j, j)
    ints_push(p.it.cand, cand)
    ints_push(p.it.live, 0)
    ints_push(p.it.mark, 0)
    ints_push(p.it.grp, 0)
    ints_push(p.it.grpat, 0)
    if kind == 2 {
        oc_form(p, v, i)
        return
    }
    if lc_is_const(p, v) {
        let sign = nu_sign(p.w, p.s.k.d[v])
        if (sign < 0 || (sign > 0 && kind == 1)) && p.it.wrong == 0 && cand == 0 { p.it.wrong = i + 1 }
    }
    oc_sum(p, v, i)
}

// Notes that item i mentions these atoms, also those inside of others
fn oc_sum(mut p: Prover, s: int, i: int) {
    mut q = p.s.at.d[s]
    let to = q + p.s.n.d[s]
    while q < to {
        oc_atom(p, p.s.atom.d[q], i)
        q += 1
    }
}

fn oc_form(mut p: Prover, f: int, i: int) { oc_atom(p, if f < 0 { 0 - f } else { f }, i) }

fn oc_atom(mut p: Prover, a: int, i: int) {
    if a == 0 { return }
    let u = p.a.occ.d[a]
    if u != 0 { if p.it.use_item.d[u - 1] == i { return } }
    ints_push(p.it.use_item, i)
    p.a.occ.d[a] = ints_push(p.it.use_next, (a << 32) + u) + 1
    let k = p.a.k.d[a]
    let x = p.a.x.d[a]
    let y = p.a.y.d[a]
    let z = p.a.z.d[a]
    if k == PK_VAR() || k == PK_FUN() || k == PK_NEW() { return }
    if k == PK_MUL() {
        oc_atom(p, x, i)
        oc_atom(p, y, i)
        oc_atom(p, z, i)
        oc_atom(p, p.a.w.d[a], i)
        return
    }
    if k == PK_DIV() || k == PK_MIN() {
        oc_sum(p, x, i)
        oc_sum(p, y, i)
        return
    }
    if k == PK_GE() || k == PK_EQ() {
        oc_sum(p, x, i)
        return
    }
    if k == PK_BOTH() || k == PK_IF() || k == PK_PICK() { oc_form(p, x, i) }
    if k == PK_BOTH() { oc_form(p, y, i) }
    if k == PK_APP() || k == PK_SET() || k == PK_PART() || (k == PK_LIST() && z == 1) { oc_atom(p, x, i) }
    if k == PK_LIST() && z == 0 { oc_sum(p, x, i) }
    if k == PK_APP() || k == PK_LIST() || k == PK_PICK() { oc_atom(p, y, i) }
    if k == PK_IF() || k == PK_SET() || k == PK_PART() { oc_sum(p, y, i) }
    if k == PK_IF() || k == PK_SET() { oc_sum(p, z, i) }
    if k == PK_PICK() { oc_atom(p, z, i) }
    if k == PK_ALL() {
        oc_sum(p, z, i)
        oc_sum(p, p.a.w.d[a], i)
        oc_node(p, p.t.d.d[x], i, 0)
    }
}

// Closed parts of the body of a quantifier
fn oc_node(mut p: Prover, n: int, i: int, deep: int) {
    if n == 0 || deep > 200 { return }
    let k = p.t.k.d[n]
    if p.nd.free.d[n] == 0 {
        let v = p.nd.val.d[n]
        if v == 0 { return }
        if k >= X_LE() { oc_form(p, v, i) } else {
            if k == X_FUN() || (k >= X_PICK() && k <= X_PART()) || k == X_LIST() { oc_atom(p, v, i) } else { oc_sum(p, v, i) }
        }
        return
    }
    if k == X_IDX() { return }
    if k < X_ALL() { oc_node(p, p.t.a.d[n], i, deep + 1) }
    oc_node(p, p.t.b.d[n], i, deep + 1)
    oc_node(p, p.t.c.d[n], i, deep + 1)
    if k >= X_ALL() { oc_node(p, p.t.d.d[n], i, deep + 1) }
}
