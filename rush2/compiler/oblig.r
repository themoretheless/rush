// From programs to obligations: what the walk over a checked body keeps in mind. Design: docs/oblig.md, the prover: docs/prove.md.
//
//   mut o = ob_new(f)
//   prove_body(f, o, d)                  walks over the body of declaration d and decides every obligation in it
//   outcome(o, n, kind) -> OUT_*         afterwards: the answer for a node of the tree; what nobody looked at is OUT_KEPT
//
// Files: oblig.r (state: facts, joins, places, goals), oblig_val.r (values), oblig_num.r (arithmetic, conversions), oblig_expr.r (expressions,
// patterns), oblig_stmt.r (statements, clauses), oblig_call.r (calls, contracts, closures), oblig_know.r (methods known by name),
// oblig_loop.r (loops), oblig_say.r (order of the functions, reports).
//
// The rule that everything here obeys: in every run of the program that reaches a point, the terms of the values at this point have the
// values of the program, and the facts at this point are true. What the walk does not understand becomes an unknown, never a guess.
//
// A clause without a loop is tested where nobody has proved it, in every build: it is a fact behind its place. A clause with a loop inside that is
// not proved is tested by nobody. It is written as "S ==> fact" with an unknown S between 0 and 1. A question about safety is asked as it is: the
// prover may always choose S = 0. A question about a clause is asked a second time as "S ==> goal". So one tree of facts serves both.

// ---- kinds of obligations and their outcomes ------------------------------------------------------------------------
// Clauses without a loop inside that are not proved are facts behind their place only when the build tests them there; so is any `assert`.
// `requires` and an assert without a quantifier always are
fn BT_ENSURES() -> int { return 1 }
fn BT_LOOP() -> int { return 2 }        // invariant of a loop
fn BT_STRUCT() -> int { return 4 }      // invariant of a structure
fn BT_ASSERT() -> int { return 8 }      // assert with a quantifier

fn GO_INDEX() -> int { return 1 }
fn GO_SLICE() -> int { return 2 }
fn GO_CUT() -> int { return 3 }        // the part of a text begins and ends between characters
fn GO_OVER() -> int { return 4 }       // + - * and negation stay in their type
fn GO_DIV0() -> int { return 5 }
fn GO_SHIFT() -> int { return 6 }
fn GO_UNWRAP() -> int { return 7 }     // unwrap, expect
fn GO_CONVERT() -> int { return 8 }    // conversion to a narrower type
fn GO_REQUIRES() -> int { return 9 }   // node of the call: the clauses that are tested in every build
fn GO_OWED() -> int { return 10 }      // node of the call: the other clauses of `requires`
fn GO_ENSURES() -> int { return 11 }   // node of the clause: all returns together
fn GO_INV() -> int { return 12 }       // node of the clause: entry and all rounds together
fn GO_DEC() -> int { return 13 }
fn GO_ASSERT() -> int { return 14 }
fn GO_APART() -> int { return 15 }     // rounds of a parallel loop write different places
fn GO_REACH() -> int { return 16 }     // unreachable(): nobody comes here
fn GO_COUNT() -> int { return 17 }     // number of elements asked for: not negative, not too many
fn GO_MUST() -> int { return 18 }      // node of the call: `requires` of a prove fn, which has no test of its own
fn GO_LAST() -> int { return 18 }

fn GO_CALM() -> int { return 19 }      // node of a call in a `notrap` function: what is called never fails
fn GO_WORD() -> int { return 20 }      // an impl keeps the word of its trait: node of its `requires`, or of the function for `ensures`

fn OUT_NONE() -> int { return 0 }
fn OUT_PROVED() -> int { return 1 }
fn OUT_IF() -> int { return 2 }        // a clause: follows from clauses that nobody tests
fn OUT_HOIST() -> int { return 3 }
fn OUT_KEPT() -> int { return 4 }      // tested where it stands, in every build
fn OUT_REFUTED() -> int { return 5 }
fn OUT_TRUSTED() -> int { return 6 }
fn OUT_OPEN() -> int { return 7 }      // a clause with a loop inside that is not proved: tested by `rush test` only, a fact for nobody

// ---- state -------------------------------------------------------------------------------------------------------------
struct ObNow {
    d: int, act: int, base: int,          // declaration and activation whose names count now, its first slot
    here: int, dead: int,                 // last fact; 1 = no run comes here
    quiet: int,                           // 1 = body of another function: its checks are facts, not goals
    cl: int, nq: int, def: int, bad: int, // inside a clause: nothing is assumed; open quantifiers; what must exist; 1 = not understood
    olds: int,                            // 1 = names mean their values at the entry
    diff: int, deep: int,                 // answer of ob_apart; depth of ob_part
    lp: int, nloop: int,                  // innermost loop of this body, number of open ones
    stamp: int, nodes: int, calls: int,   // nodes left for bodies of other functions, depth of calls
    steps: int,                           // steps of the prover left for this body
    soft: int, softs: int,                // the formula S; 1 = there are facts that depend on it
    own: int,                             // formula: the clauses of `requires` of this function that nobody tests are true
    strict: int,                          // 1 = prove fn or lemma
    res: int, ret: int, rt: int,          // value that `result` means; join of the returns or -1, type of the result
    top: int, self: int,                  // the declaration that is proved; value whose invariant is looked at
    fix: int,                             // 1 = what is made now is as old as the program (constants)
    lo: int, hi: int,                     // answers of ob_span, ob_bounds, ob_resolve
    tag: int                              // answer of ob_match: the pattern fits exactly when the number of the value is this one
}
fn NO_TAG() -> int { return 0 - 4611686018427387904 }

// Unknown functions of the prover: float constants, operations, comparisons.
// qd: what must exist so that the quantifiers of the present clause are computed to their end; it is owed, but a test that stopped early has not
// shown it. qs: the same of clauses around. owe: 1 = the present clause is claimed. For oblig_quant.r: number of the present search, marks of terms,
// stack; a sum: parts, factors, constant, steps that are left
struct ObFuns { flit: int, fop: int, same: int, num: int, rank: int, bits: int, qd: int, qs: Ints, owe: int, round: int, seen: Ints, stack: Ints,
                la: Ints, lc: Ints, lk: int, lf: int }

// Facts form a tree: the fact before, condition, formula (or -1 - loop: its invariants hold here), position in the prover, number there
struct ObFacts { up: Ints, g: Ints, f: Ints, pos: Ints, no: Ints, deep: Ints }

// Joins: fact and length of the journal at the opening, number of slots, dead, exits; exits: last fact, condition, changed slots, value
struct ObJoins { node: Ints, jn: Ints, top: Ints, dead: Ints, first: Ints, last: Ints, count: Ints,
                 xnode: Ints, xg: Ints, xat: Ints, xn: Ints, xval: Ints, xnext: Ints, pool: Ints }

struct ObActs { d: Ints, base: Ints, up: Ints, args: Ints, par: Ints }

struct ObPlaces { k: Ints, up: Ints, a: Ints, b: Ints, ty: Ints }

// Goals: node, kind, formula, fact where it stands, numbers in the prover (loops), outcome, position in the text, clause or -1 = never an error,
// 1 = its test is a loop; pairs of a goal and another node with the same answer
struct ObGoals { n: Ints, k: Ints, f: Ints, at: Ints, first: Ints, count: Ints, parts: Ints, out: Ints, pos: Ints, cl: Ints, cost: Ints, dear: Ints, also: Ints,
                 vs: Ints, va: Ints, vn: Ints, done: int, vact: int,     // values a message shows (oblig_err.r): word, node, term; where those of a goal begin, their number;
                                                                         // end of those that belong to goals; the activation whose names a clause means, -1 = the present one
                
                 key: Ints, val: Ints, who: Ints, slots: i64_buf }

// Totals of open loops (spec 6.1): lost = 1: no number of its own at the head, so its additions stay tested; node of the place, activation, loop node, first goal node
struct ObTotals { lost: Ints, place: Ints, act: Ints, lp: Ints, nodes: Ints, from: Ints, goals: Ints, gfrom: Ints, acc: Accum }

// What is remembered from one body to the next: state of each declaration; 1 = the body used its own promise; first answer of the present body;
// stacks for the search of functions that are called; by name: which method the walk knows (oblig_know.r); what functions tell (oblig_tell.r); the
// what is known about functions (low_about.r). tries: nodes of `attempt`. given: 1 = parameters of a `prove fn` are received, whose callers prove all. meas: the parameter that shrinks at every call of a lemma by itself, -1 = none so far (oblig_end.r). calm: by declaration, 1 = every check of its body
// is proved (oblig_impl.r); every: 1 = a `notrap` function waits for the proofs of all functions it calls.
// full: 1 = somebody uses the outcomes of all checks; lean: 1 = the present body gets only the quick walk; force: 1 = a body that needs proofs waits for
// this one; said: loops with a clause and calls of functions whose `requires` nobody tests, counted in blocks of 256 bytes of the text, sums from the beginning; begun: 1 = the bodies that need proofs are done (oblig_say.r: prove_body) tests: which clauses the build tests where they are not proved (BT_*)
struct ObSums { st: Ints, own: int, from: int, nest: int, todo: Ints, found: Ints, nw: Ints, dv: ObTells, ab: About, tests: int, tries: Ints, given: int, meas: int, calm: Ints, every: int, text: Bytes, full: int, lean: int, force: int, begun: int, said: Ints, olds: int }

struct Ob {
    p: Prover, v: Vals, sh: Shapes, k: ObFuns, x: ObNow,
    cur: Ints, ent: Ints, vol: Ints, seen: Ints,   // by slot: value, value at the entry, 1 = changes behind our back, stamp
    jn: Ints,                                      // journal: slot, value before
    fc: ObFacts, j: ObJoins, ac: ObActs, pl: ObPlaces, go: ObGoals, lp: ObLoops, tt: ObTotals, sm: ObSums,
    nk: Ints, na: Ints, nb: Ints,                  // names of unknowns
    wk: Ints, ar: Ints, tmp: Ints, tmp2: Ints, poison: Ints,
    pre: Ints,                                     // indices of places that were computed early: node, value
    av: Ints, run: Ints, freed: Ints, fq: Ints,    // arguments of open calls; closures that are running, that somebody else holds; quiet or not, by closure
    good: Ints                                     // values whose invariant is known: value, fact where it became known
}

fn ob_new(mut f: Front) -> Ob {
    // Answers of an earlier version of the text say nothing about this one
    f.lo.apart.n = 0
    mut o = Ob {
        p: prover_new(), v: vals_new(), sh: shapes_new(),
        k: ObFuns { flit: 0, fop: 0, same: 0, num: 0, rank: 0, bits: 0, qd: 0, qs: ints_new(16), owe: 0, round: 0, seen: ints_new(4096), stack: ints_new(64),
                     la: ints_new(16), lc: ints_new(16), lk: 0, lf: 0 },
        x: ob_now(),
        cur: ints_new(256), ent: ints_new(256), vol: ints_new(256), seen: ints_new(256), jn: ints_new(1024),
        fc: ObFacts { up: ints_new(1024), g: ints_new(1024), f: ints_new(1024), pos: ints_new(1024), no: ints_new(1024), deep: ints_new(1024) },
        j: ObJoins { node: ints_new(256), jn: ints_new(256), top: ints_new(256), dead: ints_new(256), first: ints_new(256), last: ints_new(256), count: ints_new(256),
                     xnode: ints_new(256), xg: ints_new(256), xat: ints_new(256), xn: ints_new(256), xval: ints_new(256), xnext: ints_new(256), pool: ints_new(1024) },
        ac: ObActs { d: ints_new(64), base: ints_new(64), up: ints_new(64), args: ints_new(64), par: ints_new(64) },
        pl: ObPlaces { k: ints_new(256), up: ints_new(256), a: ints_new(256), b: ints_new(256), ty: ints_new(256) },
        go: goals_new(), lp: ob_loops_new(),
        tt: ObTotals { lost: ints_new(16), place: ints_new(16), act: ints_new(16), lp: ints_new(16), nodes: ints_new(16), from: ints_new(16), goals: ints_new(16), gfrom: ints_new(16),
                         acc: accum_new() },
        sm: ObSums { st: ints_new(1024), own: 0, from: 0, nest: 0, todo: ints_new(256), found: ints_new(64), nw: ints_new(1024), dv: tells_new(), ab: about_new(f), tests: 15, tries: ints_new(16), given: 0, meas: 0 - 1, calm: ints_new(64), every: 0, text: bytes_new(256), full: 1, lean: 0, force: 0, begun: 0, said: ints_new(64), olds: 0 },
        nk: ints_new(1024), na: ints_new(1024), nb: ints_new(1024),
        wk: ints_new(256), ar: ints_new(16), tmp: ints_new(64), tmp2: ints_new(16), poison: ints_new(16), pre: ints_new(32),
        av: ints_new(64), run: ints_new(16), freed: ints_new(16), fq: ints_new(64), good: ints_new(32) }
    // Position 0 of the table of shapes means none
    ints_push(o.sh.pool, 0)
    ob_reset(o)
    return o
}

fn ob_now() -> ObNow {
    return ObNow { d: 0, act: 0, base: 0, here: 0, dead: 0, quiet: 0, cl: 0, nq: 0, def: 0, bad: 0, olds: 0, diff: 0, deep: 0, lp: 0, nloop: 0,
                   stamp: 0, nodes: 0, calls: 0, steps: 0, soft: 0, softs: 0, own: 0, strict: 0, res: 0, ret: 0 - 1, rt: 0, top: 0, self: 0, fix: 0,
                   lo: 0, hi: 0, tag: 0 }
}

fn goals_new() -> ObGoals {
    return ObGoals { n: ints_new(256), k: ints_new(256), f: ints_new(256), at: ints_new(256), first: ints_new(256), count: ints_new(256), parts: ints_new(1024),
                     out: ints_new(256), pos: ints_new(256), cl: ints_new(256), cost: ints_new(256), dear: ints_new(256), also: ints_new(32),
                     vs: ints_new(256), va: ints_new(256), vn: ints_new(256), done: 0, vact: 0 - 1,
                     key: ints_new(1024), val: ints_new(1024), who: ints_new(1024), slots: i64_buf(4096) }
}

// Forgets the body before; types, outcomes and summaries stay
fn ob_reset(mut o: Ob) {
    prover_reset(o.p)
    vals_reset(o.v)
    let stamp = o.x.stamp
    o.x = ob_now()
    o.x.stamp = stamp
    o.cur.n = 0 ; o.ent.n = 0 ; o.vol.n = 0 ; o.seen.n = 0 ; o.jn.n = 0
    o.fc.up.n = 0 ; o.fc.g.n = 0 ; o.fc.f.n = 0 ; o.fc.pos.n = 0 ; o.fc.no.n = 0 ; o.fc.deep.n = 0
    o.j.node.n = 0 ; o.j.jn.n = 0 ; o.j.top.n = 0 ; o.j.dead.n = 0 ; o.j.first.n = 0 ; o.j.last.n = 0 ; o.j.count.n = 0
    o.j.xnode.n = 0 ; o.j.xg.n = 0 ; o.j.xat.n = 0 ; o.j.xn.n = 0 ; o.j.xval.n = 0 ; o.j.xnext.n = 0 ; o.j.pool.n = 0
    o.ac.d.n = 0 ; o.ac.base.n = 0 ; o.ac.up.n = 0 ; o.ac.args.n = 0 ; o.ac.par.n = 0
    o.pl.k.n = 0 ; o.pl.up.n = 0 ; o.pl.a.n = 0 ; o.pl.b.n = 0 ; o.pl.ty.n = 0
    o.go.vs.n = 0 ; o.go.va.n = 0 ; o.go.vn.n = 0 ; o.go.done = 0
    o.go.n.n = 0 ; o.go.k.n = 0 ; o.go.f.n = 0 ; o.go.at.n = 0 ; o.go.first.n = 0 ; o.go.count.n = 0 ; o.go.parts.n = 0
    o.go.out.n = 0 ; o.go.pos.n = 0 ; o.go.cl.n = 0 ; o.go.cost.n = 0 ; o.go.dear.n = 0 ; o.go.also.n = 0
    ob_loops_reset(o.lp)
    pr_reset(o)
    o.tt.place.n = 0 ; o.tt.lost.n = 0 ; o.tt.act.n = 0 ; o.tt.lp.n = 0 ; o.tt.nodes.n = 0 ; o.tt.from.n = 0 ; o.tt.goals.n = 0 ; o.tt.gfrom.n = 0
    tl_reset(o)
    o.av.n = 0 ; o.run.n = 0 ; o.freed.n = 0 ; o.fq.n = 0 ; o.good.n = 0 ; o.tmp2.n = 0
    o.nk.n = 0 ; o.na.n = 0 ; o.nb.n = 0 ; o.wk.n = 0 ; o.ar.n = 0 ; o.tmp.n = 0 ; o.poison.n = 0 ; o.pre.n = 0
    ob_name(o, 0, 0, 0)
    ob_place(o, 0, 0, 0, 0, 0)
    // The root of the facts
    ints_push(o.fc.up, 0)
    ints_push(o.fc.g, 0)
    ints_push(o.fc.f, 0)
    ints_push(o.fc.pos, pv_here(o.p))
    ints_push(o.fc.no, 0 - 1)
    ints_push(o.fc.deep, 0)
    let zero = t_int(o.p, 0)
    let one = t_int(o.p, 1)
    for i in irange(0, o.k.seen.n) { o.k.seen.d[i] = 0 }
    o.k.flit = t_fun(o.p, ob_name(o, NK_FUN(), 1, 0), 0, 0)
    o.k.fop = t_fun(o.p, ob_name(o, NK_FUN(), 2, 0), 0, 0)
    o.k.same = t_fun(o.p, ob_name(o, NK_FUN(), 3, 0), zero, one)
    o.k.num = t_fun(o.p, ob_name(o, NK_FUN(), 4, 0), zero, one)
    o.k.rank = t_fun(o.p, ob_name(o, NK_FUN(), 5, 0), 0, 0)
    o.k.bits = t_fun(o.p, ob_name(o, NK_FUN(), 6, 0), 0, 0)
    o.x.soft = ob_eq(o, t_var(o.p, ob_name(o, 0, 0, 0), zero, one), one)
    o.x.own = f_true(o.p)
    o.x.def = f_true(o.p)
    o.k.qd = f_true(o.p)
    o.k.qs.n = 0
}

// ---- names of unknowns, for messages ---------------------------------------------------------------------------------------
fn NK_LOCAL() -> int { return 1 }      // a = local
fn NK_PART() -> int { return 2 }       // part of a; b = 4096 * type of a + number of the part
fn NK_LEN() -> int { return 3 }        // length of a
fn NK_RESULT() -> int { return 4 }     // value of the call a
fn NK_ROUND() -> int { return 5 }      // counter of the loop a
fn NK_WAY() -> int { return 6 }        // which way led to the join
fn NK_SLOT() -> int { return 7 }       // what the variable at slot a became
fn NK_FUN() -> int { return 8 }        // function: a = 1 from a number, 2 operation, 3 same thing, 4 is a number, 5 rank, 6 bits, 7 declaration b, 8 operation b

fn ob_name(mut o: Ob, k: int, a: int, b: int) -> int {
    ints_push(o.na, a)
    ints_push(o.nb, b)
    return ints_push(o.nk, k)
}

// ---- facts -------------------------------------------------------------------------------------------------------------------
fn ob_yes(mut o: Ob) -> int { return f_true(o.p) }

fn ob_fact(mut o: Ob, x: int) { ob_fact_if(o, f_true(o.p), x) }

// x holds here if g holds; x < 0: the invariants of loop -1 - x
fn ob_fact_if(mut o: Ob, g: int, x: int) {
    if o.x.dead != 0 || x == f_true(o.p) || g == f_false(o.p) || x == g { return }
    if o.x.nq > 0 { o.x.bad = 1 ; return }
    if x > 0 && g == f_true(o.p) {
        mut c = o.x.here
        for i in irange(0, 12) { if o.fc.f.d[c] == x && o.fc.g.d[c] == g { return } ; if c > 0 { c = o.fc.up.d[c] } }
    }
    mut no = 0 - 1
    if x < 0 { pv_head(o.p, o.lp.l.d[0 - 1 - x], g) } else {
        if g == f_true(o.p) { no = pv_assume(o.p, x) } else { no = pv_assume(o.p, f_implies(o.p, g, x)) }
    }
    ints_push(o.fc.up, o.x.here)
    ints_push(o.fc.g, g)
    ints_push(o.fc.f, x)
    ints_push(o.fc.pos, pv_here(o.p))
    ints_push(o.fc.no, no)
    let deep = o.fc.deep.d[o.x.here] + 1
    o.x.here = ints_push(o.fc.deep, deep)
}

// A fact that no release build tests
fn ob_soft(mut o: Ob, x: int) {
    if x == f_true(o.p) { return }
    o.x.softs = 1
    ob_fact(o, f_implies(o.p, o.x.soft, x))
}

fn ob_goto(mut o: Ob, node: int) {
    o.x.here = node
    pv_goto(o.p, o.fc.pos.d[node])
}

// ---- variables ------------------------------------------------------------------------------------------------------------------
fn ob_set(mut o: Ob, slot: int, v: int) {
    if o.cur.d[slot] == v { return }
    ints_push(o.jn, slot)
    ints_push(o.jn, o.cur.d[slot])
    o.cur.d[slot] = v
}

fn ob_undo(mut o: Ob, to: int) {
    while o.jn.n > to {
        o.jn.n -= 2
        o.cur.d[o.jn.d[o.jn.n]] = o.jn.d[o.jn.n + 1]
    }
}

fn ob_slot(f: Front, o: Ob, local: int) -> int { return o.x.base + local - info(f, o.x.d, I_LOCALS()) }

// ---- joins: several ways that come together --------------------------------------------------------------------------------------
fn ob_open(mut o: Ob) -> int {
    ints_push(o.j.node, o.x.here)
    ints_push(o.j.jn, o.jn.n)
    ints_push(o.j.top, o.cur.n)
    ints_push(o.j.dead, o.x.dead)
    ints_push(o.j.first, 0 - 1)
    ints_push(o.j.last, 0 - 1)
    return ints_push(o.j.count, 0)
}

// Back to the opening, then the way on which c holds
fn ob_way(mut o: Ob, j: int, c: int) {
    ob_undo(o, o.j.jn.d[j])
    ob_goto(o, o.j.node.d[j])
    o.x.dead = o.j.dead.d[j]
    if c == f_false(o.p) { o.x.dead = 1 }
    if o.x.cl == 0 { ob_fact(o, c) }
}

// The present state is one way to the end of join j; g: the condition under which it is taken, seen from the opening, 0 = unknown
fn ob_exit(mut o: Ob, j: int, g: int, value: int) {
    if o.x.dead != 0 { return }
    o.x.stamp += 1
    let at = o.j.pool.n
    let top = o.j.top.d[j]
    mut i = o.j.jn.d[j]
    while i < o.jn.n {
        let s = o.jn.d[i]
        if s < top && o.seen.d[s] != o.x.stamp {
            o.seen.d[s] = o.x.stamp
            ints_push(o.j.pool, s)
            ints_push(o.j.pool, o.cur.d[s])
        }
        i += 2
    }
    ints_push(o.j.xnode, o.x.here)
    ints_push(o.j.xg, g)
    ints_push(o.j.xat, at)
    ints_push(o.j.xn, (o.j.pool.n - at) / 2)
    ints_push(o.j.xval, value)
    let e = ints_push(o.j.xnext, 0 - 1)
    if o.j.first.d[j] < 0 { o.j.first.d[j] = e } else { o.j.xnext.d[o.j.last.d[j]] = e }
    o.j.last.d[j] = e
    o.j.count.d[j] += 1
}

fn ob_leave(mut o: Ob, j: int, g: int, value: int) {
    ob_exit(o, j, g, value)
    o.x.dead = 1
}

// The last fact that both places have in common
fn ob_meet(o: Ob, a: int, b: int) -> int {
    mut x = a
    mut y = b
    while x != y { if o.fc.deep.d[x] >= o.fc.deep.d[y] { x = o.fc.up.d[x] } else { y = o.fc.up.d[y] } }
    return x
}

// All ways come together. The answer is the value they bring
fn ob_close(mut f: Front, mut o: Ob, j: int) -> int {
    ob_way(o, j, f_true(o.p))
    let n = o.j.count.d[j]
    let first = o.j.first.d[j]
    if n == 0 || o.x.dead != 0 {
        o.x.dead = 1
        return 0
    }
    if n == 1 {
        // One way only: everything that is known at its end stays known
        for i in irange(0, o.j.xn.d[first]) { ob_set(o, o.j.pool.d[o.j.xat.d[first] + 2 * i], o.j.pool.d[o.j.xat.d[first] + 2 * i + 1]) }
        ob_goto(o, o.j.xnode.d[first])
        return o.j.xval.d[first]
    }
    // What all ways have in common stays as it is, for example what the condition of an `if` has shown
    mut low = o.j.xnode.d[first]
    mut e = o.j.xnext.d[first]
    while e >= 0 {
        low = ob_meet(o, low, o.j.xnode.d[e])
        e = o.j.xnext.d[e]
    }
    ob_goto(o, low)
    ob_guards(o, j, n, first)
    e = first
    while e >= 0 {
        ob_learned(o, o.j.xnode.d[e], low, o.j.xg.d[e])
        e = o.j.xnext.d[e]
    }
    ob_merge(f, o, j, first)
    return ob_joined(f, o, j, first)
}

// Every way needs a condition; where one is missing an unknown number says which way was taken
fn ob_guards(mut o: Ob, j: int, n: int, first: int) {
    mut known = true
    mut e = first
    while e >= 0 {
        if o.j.xg.d[e] == 0 { known = false }
        e = o.j.xnext.d[e]
    }
    if known {
        // One of them holds: worth a fact when some way has ended elsewhere
        if n == 2 { if o.j.xg.d[o.j.last.d[j]] == f_not(o.p, o.j.xg.d[first]) { return } }
        mut one = f_false(o.p)
        e = first
        while e >= 0 {
            one = f_or(o.p, one, o.j.xg.d[e])
            e = o.j.xnext.d[e]
        }
        if o.x.cl == 0 { ob_fact(o, one) }
        return
    }
    if o.x.nq > 0 { o.x.bad = 1 }
    let way = t_var(o.p, ob_name(o, NK_WAY(), 0, 0), t_int(o.p, 0), t_int(o.p, n - 1))
    mut i = 0
    e = first
    while e >= 0 {
        o.j.xg.d[e] = ob_eq(o, way, t_int(o.p, i))
        i += 1
        e = o.j.xnext.d[e]
    }
}

// What was learned between `below` and `node` holds from now on whenever g holds
fn ob_learned(mut o: Ob, node: int, below: int, g: int) {
    let base = o.wk.n
    mut x = node
    while x != below && x != 0 && o.wk.n - base < 300 {
        ints_push(o.wk, x)
        x = o.fc.up.d[x]
    }
    while o.wk.n > base {
        o.wk.n -= 1
        let y = o.wk.d[o.wk.n]
        ob_fact_if(o, f_and(o.p, g, o.fc.g.d[y]), o.fc.f.d[y])
    }
}

fn ob_merge(mut f: Front, mut o: Ob, j: int, first: int) {
    // The slots that some way has changed
    o.x.stamp += 1
    let base = o.wk.n
    mut e = first
    while e >= 0 {
        for i in irange(0, o.j.xn.d[e]) {
            let s = o.j.pool.d[o.j.xat.d[e] + 2 * i]
            if o.seen.d[s] != o.x.stamp {
                o.seen.d[s] = o.x.stamp
                ints_push(o.wk, s)
            }
        }
        e = o.j.xnext.d[e]
    }
    while o.wk.n > base {
        o.wk.n -= 1
        let slot = o.wk.d[o.wk.n]
        let v = ob_merge_slot(f, o, first, slot)
        ob_set(o, slot, v)
    }
}

fn ob_way_value(o: Ob, e: int, slot: int) -> int {
    for i in irange(0, o.j.xn.d[e]) { if o.j.pool.d[o.j.xat.d[e] + 2 * i] == slot { return o.j.pool.d[o.j.xat.d[e] + 2 * i + 1] } }
    return o.cur.d[slot]
}

fn ob_merge_slot(mut f: Front, mut o: Ob, first: int, slot: int) -> int {
    // From the last way to the first: if g1 { v1 } else { if g2 { v2 } else { v3 } }
    let base = o.tmp.n
    mut e = first
    while e >= 0 {
        ints_push(o.tmp, e)
        e = o.j.xnext.d[e]
    }
    mut v = ob_way_value(o, o.tmp.d[o.tmp.n - 1], slot)
    o.tmp.n -= 1
    while o.tmp.n > base {
        o.tmp.n -= 1
        let x = o.tmp.d[o.tmp.n]
        v = ob_pick(f, o, o.j.xg.d[x], ob_way_value(o, x, slot), v)
    }
    return v
}

fn ob_joined(mut f: Front, mut o: Ob, j: int, first: int) -> int {
    let base = o.tmp.n
    mut e = first
    while e >= 0 {
        ints_push(o.tmp, e)
        e = o.j.xnext.d[e]
    }
    mut v = o.j.xval.d[o.tmp.d[o.tmp.n - 1]]
    o.tmp.n -= 1
    while o.tmp.n > base {
        o.tmp.n -= 1
        let x = o.tmp.d[o.tmp.n]
        v = ob_pick(f, o, o.j.xg.d[x], o.j.xval.d[x], v)
    }
    return v
}

// ---- places: something that can be changed --------------------------------------------------------------------------------------
fn PL_VAR() -> int { return 1 }        // a = slot
fn PL_PART() -> int { return 2 }       // part a of the place up
fn PL_AT() -> int { return 3 }         // element a (term)
fn PL_CUT() -> int { return 4 }        // b (term) elements from a (term) on
fn PL_TEMP() -> int { return 5 }       // a = value without a home
fn PL_LEN() -> int { return 6 }        // length of the run up
fn PL_BEHIND() -> int { return 7 }     // somewhere inside of the place up, nobody knows where

fn ob_place(mut o: Ob, k: int, up: int, a: int, b: int, ty: int) -> int {
    ints_push(o.pl.up, up)
    ints_push(o.pl.a, a)
    ints_push(o.pl.b, b)
    ints_push(o.pl.ty, ty)
    return ints_push(o.pl.k, k)
}

fn ob_alias(mut o: Ob, pl: int) -> int { return ob_val(o, VK_ALIAS(), pl, 0, 0, o.pl.ty.d[pl]) }

// A variable that is another name of a place stands for this place
fn ob_var_place(mut o: Ob, slot: int, ty: int) -> int {
    let v = o.cur.d[slot]
    if v != 0 { if o.v.k.d[v] == VK_ALIAS() { return o.v.a.d[v] } }
    return ob_place(o, PL_VAR(), 0, slot, 0, ty)
}

// The value of a variable, read through other names
fn ob_get(mut f: Front, mut o: Ob, slot: int) -> int {
    let v = o.cur.d[slot]
    if v == 0 { return 0 }
    if o.v.k.d[v] == VK_ALIAS() { return ob_load(f, o, o.v.a.d[v]) }
    if o.vol.d[slot] != 0 { return ob_fresh(o, o.v.ty.d[v], 0) }
    return v
}

fn ob_load(mut f: Front, mut o: Ob, pl: int) -> int {
    let k = o.pl.k.d[pl]
    if k == PL_VAR() { return ob_get(f, o, o.pl.a.d[pl]) }
    if k == PL_TEMP() { return o.pl.a.d[pl] }
    let whole = ob_load(f, o, o.pl.up.d[pl])
    if k == PL_PART() { return ob_part(f, o, whole, o.pl.a.d[pl]) }
    if k == PL_AT() { return ob_at(f, o, whole, o.pl.a.d[pl]) }
    if k == PL_LEN() { return ob_int(o, ob_len(f, o, whole), TY_INT()) }
    if k == PL_CUT() { return ob_cut(f, o, whole, o.pl.a.d[pl], o.pl.b.d[pl], o.pl.ty.d[pl]) }
    return ob_fresh(o, o.pl.ty.d[pl], 0)
}

fn ob_save(mut f: Front, mut o: Ob, pl: int, v: int) {
    if o.x.dead != 0 { return }
    let k = o.pl.k.d[pl]
    if k == PL_VAR() {
        ob_set(o, o.pl.a.d[pl], v)
        return
    }
    if k == PL_TEMP() || k == 0 { return }
    let up = o.pl.up.d[pl]
    let whole = ob_load(f, o, up)
    if whole == 0 { return }
    if k == PL_BEHIND() { ob_escape(f, o, whole) ; ob_save(f, o, up, ob_fresh(o, o.v.ty.d[whole], 0)) ; return }
    if k == PL_PART() { ob_save(f, o, up, ob_with(f, o, whole, o.pl.a.d[pl], v)) ; return }
    if k == PL_AT() { ob_save(f, o, up, ob_store(f, o, whole, o.pl.a.d[pl], v)) ; return }
    if k == PL_LEN() { ob_save(f, o, up, ob_cut(f, o, whole, t_int(o.p, 0), ob_term(f, o, v), 0)) ; return }
    ob_save(f, o, up, ob_splice(f, o, whole, o.pl.a.d[pl], o.pl.b.d[pl], v))
}

// The run r after its elements from `from` on (n of them) became those of v
fn ob_splice(mut f: Front, mut o: Ob, r: int, from: int, n: int, v: int) -> int {
    // Writes on top of the old part are writes to the run itself
    let base = o.wk.n
    mut x = v
    while x != 0 && o.v.k.d[x] == VK_STORE() && o.wk.n - base < 60 {
        ints_push(o.wk, x)
        x = o.v.a.d[x]
    }
    mut plain = false
    if x != 0 { if o.v.k.d[x] == VK_PART() { plain = o.v.a.d[x] == r && o.v.b.d[x] == from && o.v.c.d[x] == n } }
    if plain || x == r {
        mut out = r
        while o.wk.n > base {
            o.wk.n -= 1
            let s = o.wk.d[o.wk.n]
            out = ob_store(f, o, out, t_add(o.p, from, o.v.b.d[s]), o.v.c.d[s])
        }
        return out
    }
    o.wk.n = base
    let fresh = ob_fresh(o, o.v.ty.d[r], 0)
    let grown = ob_len(f, o, r)
    o.v.ln.d[fresh] = grown
    ob_spliced(f, o, r, from, n, v, fresh)
    return fresh
}

// What is known of the new run: the elements beside the part are the old ones, those in it come from v
fn ob_spliced(mut f: Front, mut o: Ob, r: int, from: int, n: int, v: int, fresh: int) {
    let ty = o.v.ty.d[r]
    if !ob_is_leaf_run(f, o, ty) || o.x.cl != 0 { return }
    let zero = t_int(o.p, 0)
    let whole = ob_len(f, o, r)
    let i = t_idx(o.p, 0)
    let new1 = ob_term(f, o, ob_at(f, o, fresh, i))
    ob_fact(o, f_all(o.p, i, zero, from, ob_eq(o, new1, ob_term(f, o, ob_at(f, o, r, i)))))
    let j = t_idx(o.p, 0)
    let new2 = ob_term(f, o, ob_at(f, o, fresh, j))
    ob_fact(o, f_all(o.p, j, t_add(o.p, from, n), whole, ob_eq(o, new2, ob_term(f, o, ob_at(f, o, r, j)))))
    let m = t_idx(o.p, 0)
    let new3 = ob_term(f, o, ob_at(f, o, fresh, m))
    ob_fact(o, f_all(o.p, m, from, t_add(o.p, from, n), ob_eq(o, new3, ob_term(f, o, ob_at(f, o, v, t_sub(o.p, m, from))))))
}

// ---- goals -------------------------------------------------------------------------------------------------------------------------
// Steps of the prover for one question
fn ST_QUICK() -> int { return 300 }
fn ST_LEAN() -> int { return 60 }        // a question in a body whose checks nobody asks about: what the conditions around it say at once
fn ST_GOAL() -> int { return 6000 }

fn ob_ask(mut o: Ob, x: int, steps: int) -> int {
    if x == f_true(o.p) { return PV_PROVED() }
    if x == f_false(o.p) && o.x.here == 0 { return PV_REFUTED() }
    if o.x.steps <= 0 { return PV_BUDGET() }
    let most = if o.sm.lean != 0 { min2(steps, ST_LEAN()) } else { steps }
    let r = pv_ask(o.p, x, min2(most, o.x.steps))
    o.x.steps -= o.p.spent
    return r
}

// Is x certain here, without much effort? Used by the walk itself, never for an outcome
fn ob_sure(mut o: Ob, x: int) -> bool {
    if x == f_true(o.p) { return true }
    if x == f_false(o.p) || o.x.dead != 0 || o.x.nq > 0 { return false }
    return ob_ask(o, x, ST_QUICK()) == PV_PROVED()
}

// A check that stays in every build unless it is proved: x is known behind it
// A value that the message of the next goal shows: word (VW_*), node of its name or 0, term
fn VW_NAME() -> int { return 0 }
fn VW_LEN() -> int { return 1 }        // of the run at the node
fn VW_INDEX() -> int { return 2 }
fn VW_LENGTH() -> int { return 3 }
fn VW_VALUE() -> int { return 4 }
fn VW_FROM() -> int { return 5 }
fn VW_TO() -> int { return 6 }
fn VW_LEFT() -> int { return 7 }
fn VW_RIGHT() -> int { return 8 }
fn ob_say(mut o: Ob, word: int, n: int, t: int) {
    if o.x.quiet != 0 || o.x.cl != 0 || o.x.nq != 0 || o.x.dead != 0 || t == 0 { return }
    ints_push(o.go.vs, word)
    ints_push(o.go.vs, n)
    ints_push(o.go.vs, t)
}
// The numbers and lengths that clause e names, as they are in the activation o.go.vact
fn ob_say_names(mut f: Front, mut o: Ob, e: int) {
    if o.x.quiet != 0 || o.x.cl != 0 || o.x.nq != 0 || o.x.dead != 0 || e <= 0 { return }
    let a = if o.go.vact >= 0 { o.go.vact } else { o.x.act }
    let lo = info(f, o.ac.d.d[a], I_LOCALS())
    let count = info(f, o.ac.d.d[a], I_NLOCALS())
    let from = o.wk.n
    ints_push(o.wk, e)
    mut left = 200
    while o.wk.n > from && left > 0 {
        left -= 1
        o.wk.n -= 1
        let x = o.wk.d[o.wk.n]
        let rf = f.ast.rf.d[x]
        if f.ast.k.d[x] == N_NAME() && rk(rf) == RK_LOCAL() {
            let i = rnum(rf) - lo
            mut old = false
            for j in irange(o.go.done / 3, o.go.vs.n / 3) { if f.ast.rf.d[max2(o.go.vs.d[3 * j + 1], 0)] == rf { old = true } }
            if i >= 0 && i < count && !old && o.go.vs.n - o.go.done < 18 {
                let v = if ob_is_result(f, rnum(rf)) { o.x.res } else { o.cur.d[o.ac.base.d[a] + i] }
                if v > 0 { if o.v.k.d[v] != VK_ALIAS() {
                    let s = ob_shape(f, o, ty_head(f.ty, o.v.ty.d[v]))
                    if s == SH_INT() { ob_say(o, VW_NAME(), x, ob_term(f, o, v)) }
                    if s == SH_RUN() { ob_say(o, VW_LEN(), x, ob_len(f, o, v)) }
                } }
            }
        }
        kids(f.ast, o.wk, x)
    }
    o.wk.n = from
}

// Both sides of the comparison e, when they are more than names. Nothing that they change stays
fn ob_say_sides(mut f: Front, mut o: Ob, e: int) {
    if o.x.quiet != 0 || o.x.cl != 0 || o.x.nq != 0 || o.x.dead != 0 || f.ast.k.d[e] != N_BIN() || f.ast.rf.d[e] != 0 { return }
    let op = f.ast.a.d[e]
    if op != OP_EQ() && op != OP_NE() && op != OP_LT() && op != OP_LE() && op != OP_GT() && op != OP_GE() { return }
    if ob_shape(f, o, ob_ty(f, o, f.ast.b.d[e])) != SH_INT() || ob_shape(f, o, ob_ty(f, o, f.ast.c.d[e])) != SH_INT() { return }
    let def = o.x.def
    let qd = o.k.qd
    let mark = o.jn.n
    o.x.cl = 1
    let x = ob_term(f, o, ob_expr(f, o, f.ast.b.d[e]))
    let y = ob_term(f, o, ob_expr(f, o, f.ast.c.d[e]))
    ob_undo(o, mark)
    o.x.cl = 0
    o.x.def = def
    o.k.qd = qd
    o.x.dead = 0
    ob_say(o, VW_LEFT(), 0, x)
    ob_say(o, VW_RIGHT(), 0, y)
}

fn ob_goal(mut f: Front, mut o: Ob, n: int, k: int, x: int) {
    ob_goal_made(f, o, n, k, x)
    // What nobody took belongs to no goal
    o.go.vs.n = o.go.done
}
fn ob_goal_made(mut f: Front, mut o: Ob, n: int, k: int, x: int) {
    if o.x.cl != 0 {
        // What is known here need not stand in the clause
        if !ob_sure(o, x) { o.x.def = ob_and(o, o.x.def, x) }
        return
    }
    if o.x.dead != 0 { return }
    // What the facts show already is no new fact, except that an author writes `assert` to say what matters
    if o.x.quiet == 0 { if ob_register(f, o, n, k, x, n, 0, 0) { if k != GO_ASSERT() { return } } }
    ob_fact(o, x)
}

// k: kind; at: node a message points to; cl: clause, -1 = never an error; dear: 1 = the test would be a loop. The answer: it is proved already
fn ob_register(mut f: Front, mut o: Ob, n: int, k: int, x: int, at: int, cl: int, dear: int) -> bool {
    if o.x.dead != 0 { return true }
    if x == f_true(o.p) { ob_answer(o, n, k, OUT_PROVED(), 0 - 1) ; return true }
    if ob_is_clause(k) || k == GO_REQUIRES() || k == GO_ASSERT() { ob_say_names(f, o, if k == GO_ASSERT() { f.ast.a.d[n] } else if cl != 0 { f.ast.c.d[cl] } else { n }) }
    let g = ob_goal_new(o, n, k, x, at, cl, dear)
    ob_parts(o, g)
    if o.x.nloop == 0 || o.sm.lean != 0 { ob_decide(o, g) ; return o.go.out.d[g] == OUT_PROVED() }
    // Inside of loops the search for invariants comes at the end. What the tests on the way show needs none
    mut all = true
    for i in irange(0, o.go.count.d[g]) { if !ob_part_early(o, o.go.first.d[g] + 4 * i, ob_is_clause(k)) { all = false } }
    ob_goto(o, o.x.here)
    return all
}

// The statements a goal consists of, each with its numbers in the prover: with hard facts alone, with what this function requires, with everything
fn ob_parts(mut o: Ob, g: int) {
    ob_split(o, o.go.f.d[g], 0)
    o.go.count.d[g] = (o.go.parts.n - o.go.first.d[g]) / 4
}

// Is there a quantifier in the formula x? It would stand in each part of a disjunction that is split
fn ob_wide(o: Ob, x: int, deep: int) -> bool {
    let k = o.p.t.k.d[x]
    if k == X_ALL() || k == X_ANY() || deep > 20 { return true }
    if k == X_NOT() { return ob_wide(o, o.p.t.a.d[x], deep + 1) }
    if k != X_BOTH() && k != X_EITHER() { return false }
    if ob_wide(o, o.p.t.a.d[x], deep + 1) { return true }
    return ob_wide(o, o.p.t.b.d[x], deep + 1)
}

fn ob_split(mut o: Ob, x: int, deep: int) {
    if x == f_true(o.p) { return }
    let k = o.p.t.k.d[x]
    let a = o.p.t.a.d[x]
    let b = o.p.t.b.d[x]
    if k == X_BOTH() { ob_split(o, a, deep) ; ob_split(o, b, deep) ; return }
    if deep < 16 {
        if k == X_EITHER() {
            if o.p.t.k.d[b] == X_BOTH() && !ob_wide(o, a, 0) { ob_split(o, f_or(o.p, a, o.p.t.a.d[b]), deep + 1) ; ob_split(o, f_or(o.p, a, o.p.t.b.d[b]), deep + 1) ; return }
            if o.p.t.k.d[a] == X_BOTH() && !ob_wide(o, b, 0) { ob_split(o, f_or(o.p, o.p.t.a.d[a], b), deep + 1) ; ob_split(o, f_or(o.p, o.p.t.b.d[a], b), deep + 1) ; return }
        }
        if k == X_NOT() { if o.p.t.k.d[a] == X_EITHER() { ob_split(o, f_not(o.p, o.p.t.a.d[a]), deep + 1) ; ob_split(o, f_not(o.p, o.p.t.b.d[a]), deep + 1) ; return } }
    }
    ints_push(o.go.parts, x)
    ints_push(o.go.parts, 0 - 1)
    ints_push(o.go.parts, 0 - 1)
    ints_push(o.go.parts, 0 - 1)
}

// Asks for the part at `at` inside of a loop, and takes it for true when the next parts are asked. The answer: it needs no invariant
fn ob_part_early(mut o: Ob, at: int, clause: bool) -> bool {
    let x = o.go.parts.d[at]
    if ob_ask(o, x, ST_QUICK()) == PV_PROVED() { o.go.parts.d[at + 1] = 0 - 2 ; pv_assume(o.p, x) ; return true }
    let w1 = pv_want(o.p, x)
    o.go.parts.d[at + 1] = w1
    if clause {
        if o.x.own != f_true(o.p) {
            let w2 = pv_want(o.p, f_implies(o.p, o.x.own, x))
            o.go.parts.d[at + 2] = w2
        }
        if o.x.softs != 0 {
            let w3 = pv_want(o.p, f_implies(o.p, f_and(o.p, o.x.own, o.x.soft), x))
            o.go.parts.d[at + 3] = w3
        }
    }
    pv_assume(o.p, x)
    return false
}

fn ob_goal_new(mut o: Ob, n: int, k: int, x: int, at: int, cl: int, dear: int) -> int {
    ints_push(o.go.n, n)
    ints_push(o.go.k, k)
    ints_push(o.go.f, x)
    ints_push(o.go.at, o.x.here)
    ints_push(o.go.pos, at)
    ints_push(o.go.cl, cl)
    ints_push(o.go.cost, 0)
    ints_push(o.go.dear, dear)
    ints_push(o.go.first, o.go.parts.n)
    ints_push(o.go.count, 0)
    ints_push(o.go.va, o.go.done)
    ints_push(o.go.vn, (o.go.vs.n - o.go.done) / 3)
    o.go.done = o.go.vs.n
    return ints_push(o.go.out, OUT_NONE())
}

fn ob_is_clause(k: int) -> bool { return k == GO_OWED() || k == GO_ENSURES() || k == GO_INV() || k == GO_DEC() || k == GO_MUST() || k == GO_WORD() }

// A goal outside of loops: the answer comes at once
fn ob_decide(mut o: Ob, g: int) {
    let before = o.x.steps
    let clause = ob_is_clause(o.go.k.d[g])
    if o.sm.lean != 0 && !clause && o.go.cl.d[g] >= 0 {
        // Nobody asks whether it is proved, only whether it certainly fails
        if !ob_broken(o, g) { ob_finish(o, g, OUT_KEPT()) ; return }
    }
    mut out = OUT_PROVED()
    for i in irange(0, o.go.count.d[g]) {
        if out != OUT_KEPT() {
            let x = o.go.parts.d[o.go.first.d[g] + 4 * i]
            let r = ob_part_now(o, x, clause, o.x.strict != 0 || o.go.k.d[g] == GO_MUST())
            if r != OUT_PROVED() { out = r }
            pv_assume(o.p, x)
        }
    }
    ob_goto(o, o.x.here)
    if out == OUT_KEPT() && o.go.cl.d[g] >= 0 { if ob_broken(o, g) { out = OUT_REFUTED() } }
    o.go.cost.d[g] = before - o.x.steps
    ob_finish(o, g, out)
}

// must: when it stays open the program is refused, so it is worth more time
fn ob_part_now(mut o: Ob, x: int, clause: bool, must: bool) -> int {
    let most = if must { ST_GOAL() * 6 } else { ST_GOAL() }
    if ob_ask_behind(o, x, most) { return OUT_PROVED() }
    if !clause { return OUT_KEPT() }
    // PROVED needs hard facts and the expensive clauses that this function requires; the callers look after those
    if o.x.own != f_true(o.p) { if ob_ask_behind(o, f_implies(o.p, o.x.own, x), most) { return OUT_PROVED() } }
    if o.x.softs != 0 { if ob_ask_behind(o, f_implies(o.p, f_and(o.p, o.x.own, o.x.soft), x), most) { return OUT_IF() } }
    return OUT_KEPT()
}

// Is x true at this place, perhaps because of what the loops before it keep?
fn ob_ask_behind(mut o: Ob, x: int, most: int) -> bool {
    if ob_ask(o, x, most) == PV_PROVED() { return true }
    if o.lp.l.n <= 1 { return false }
    if !pv_hint(o.p, x) { return false }
    return ob_ask(o, x, most) == PV_PROVED()
}

// Does the goal fail in every run that comes here, because one of its parts does?
fn ob_broken(mut o: Ob, g: int) -> bool {
    let count = o.go.count.d[g]
    if count == 0 { return false }
    if count == 1 { return ob_never(o, o.go.parts.d[o.go.first.d[g]]) }
    // A place where nobody comes shows nothing
    if ob_ask(o, f_false(o.p), ST_QUICK()) == PV_PROVED() { return false }
    for i in irange(0, min2(count, 12)) { if ob_ask(o, f_not(o.p, o.go.parts.d[o.go.first.d[g] + 4 * i]), ST_QUICK()) == PV_PROVED() { return true } }
    return false
}

fn ob_never(mut o: Ob, x: int) -> bool {
    if x == f_false(o.p) {
        // Nobody comes here at all? Then the check does not matter
        return ob_ask(o, x, ST_GOAL()) != PV_PROVED()
    }
    return ob_ask(o, f_not(o.p, x), ST_QUICK() * 4) == PV_PROVED()
}

fn ob_finish(mut o: Ob, g: int, out0: int) {
    let out = if out0 == OUT_KEPT() && o.go.dear.d[g] != 0 { OUT_OPEN() } else { out0 }
    o.go.out.d[g] = out
    ob_answer(o, o.go.n.d[g], o.go.k.d[g], out, g)
    for i in irange(0, o.go.also.n / 2) { if o.go.also.d[2 * i] == g { ob_answer(o, o.go.also.d[2 * i + 1], o.go.k.d[g], out, g) } }
}

// ---- outcomes by node and kind ------------------------------------------------------------------------------------------------------
fn go_slot(g: ObGoals, key: int) -> int {
    let mask = len(g.slots) - 1
    mut p = val_mix(7, key) & mask
    while g.slots[p] != 0 {
        if g.key.d[g.slots[p] - 1] == key { return p }
        p = (p + 1) & mask
    }
    return p
}

fn go_grow(mut g: ObGoals) {
    let n = len(g.slots) * 2
    g.slots = i64_buf(n)
    for i in irange(0, g.key.n) {
        let p = go_slot(g, g.key.d[i])
        g.slots[p] = i + 1
    }
}

// How bad an outcome is, when a node is reached on several ways
fn ob_rank(out: int) -> int {
    if out == OUT_PROVED() { return 1 }
    if out == OUT_TRUSTED() { return 2 }
    if out == OUT_IF() { return 3 }
    if out == OUT_HOIST() { return 4 }
    return 5
}

// One more answer for a node. A node that is proved here and open there stays. An operation that fails on every way is refuted; a clause is tested at
// each return and edge by itself, so one place where it always fails is enough
fn ob_answer(mut o: Ob, n: int, k: int, out: int, g: int) {
    // n < 0: a total, its statements get their answers when the loop ends (ob_totals_close)
    if n <= 0 { return }
    if o.go.key.n * 2 >= len(o.go.slots) { go_grow(o.go) }
    let key = n * 32 + k
    let p = go_slot(o.go, key)
    if o.go.slots[p] == 0 {
        ints_push(o.go.key, key)
        ints_push(o.go.val, out)
        o.go.slots[p] = ints_push(o.go.who, g) + 1
        return
    }
    let i = o.go.slots[p] - 1
    let old = o.go.val.d[i]
    if old == out { return }
    // Who failed for certain is what the message is about
    if out == OUT_REFUTED() || (old != OUT_REFUTED() && ob_rank(out) > ob_rank(old)) { o.go.who.d[i] = g }
    if out == OUT_REFUTED() || old == OUT_REFUTED() { o.go.val.d[i] = if ob_is_clause(k) { OUT_REFUTED() } else { OUT_KEPT() } ; return }
    if ob_rank(out) > ob_rank(old) { o.go.val.d[i] = out }
}

fn outcome(o: Ob, n: int, k: int) -> int {
    let p = go_slot(o.go, n * 32 + k)
    if o.go.slots[p] == 0 { return OUT_KEPT() }
    return o.go.val.d[o.go.slots[p] - 1]
}

// ---- closures that somebody else may call ---------------------------------------------------------------------------------------------
// Nobody knows any more when the closure v runs and with which arguments: what it changes is unknown from here on, its checks stay
fn ob_escape(mut f: Front, mut o: Ob, v: int) {
    if v == 0 { return }
    let k = o.v.k.d[v]
    if k == VK_FN() || k == VK_BODY() { ob_free_closure(f, o, v) ; return }
    if k != VK_MAKE() && k != VK_PICK() { return }
    let s = ob_shape(f, o, o.v.ty.d[v])
    if s != SH_PARTS() && s != SH_ENUM() { return }
    if !ob_holds_fn(f, o, o.v.ty.d[v]) { return }
    for i in irange(0, ob_nparts(f, o, o.v.ty.d[v])) {
        let t = ob_shape(f, o, ob_part_ty(f, o, o.v.ty.d[v], i))
        if t == SH_FN() || t == SH_PARTS() || t == SH_ENUM() { ob_escape(f, o, ob_part(f, o, v, i)) }
    }
}

// Can a value of this type hold a function that is known while compiling?
fn ob_holds_fn(mut f: Front, mut o: Ob, ty: int) -> bool { return ob_type_has(f, o, ty, TB_FN()) }
