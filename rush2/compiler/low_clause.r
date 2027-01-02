// Tests of the clauses of contracts: where the walk calls them, and what they test. The places are fixed:
//   clause_enter      a function begins, its parameters have places; g.s.act is its activation. It may put another destination into
//                     g.s.ac.ret.d[g.s.act]: every result goes there, from `return`, from `?` and from the last expression
//   clause_leave      behind the body, with what clause_enter answered; own = the destination that clause_enter found
//   clause_rounds     in front of the first round of loop x (g.s.lp.node.d[x]), before the test of its head
//   clause_round      a round of loop x begins, the names of its pattern have no values yet
//   clause_round_end  a round has ended, `continue` leads here too; the counter of a counted loop still has its old value
// Which clauses a build tests: all that are not proved and have no loop inside (about_quick, which the proofs ask too), every `assert`; clauses with
// a loop inside only `rush test`. The outcomes of the proofs stand in g.s.ext.say.out; as long as nobody puts them there, everything is tested.
// Functions that are expanded and functions that are called go through the same places. All may be called while g.dead == 1.


struct Says {
    ab: About,
    out: Imap,          // 32 * node + kind of the goal (GO_* in oblig.r) -> 1 = proved
    kn: Imap,           // 4 * type + depth -> 1 = nothing in it has an invariant, 2 = something has
    self: int,          // the place whose fields an invariant of a structure names
    old: Ints,          // entry values of `decreases` for functions and loops (loops append their count)
    rec: Ints,          // functions with an active measure: activation, list, first in old, count
    busy: int,          // a clause is being tested: nothing is owed inside of it
    keep: int, sure: int,       // 1 = proved checks stay and are listed in `sites`; node * 32 + goal of the proved check that is made now, + 1
    sites: Ints
}
fn SAY_ENSURES() -> int { return 11 }   // the goals of oblig.r that a clause can be
fn SAY_INV() -> int { return 12 }
fn SAY_DEC() -> int { return 13 }
fn says_new(mut f: Front) -> Says { return Says { ab: about_new(f), out: imap_new(256), kn: imap_new(256), self: 0 - 1, old: ints_new(16), rec: ints_new(8), busy: 0, keep: 0, sure: 0, sites: ints_new(16) } }

// Is the goal of kind k at node n proved, so that its check is not made?
fn check_sure(mut g: Low, n: int, k: int) -> bool {
    g.s.ext.say.sure = 0
    if k == 0 { return false }
    if imap_get(g.s.ext.say.out, n * 32 + k) == 0 { return false }
    if g.s.ext.say.keep == 1 { g.s.ext.say.sure = n * 32 + k + 1 }
    return g.s.ext.say.keep == 0
}

// Is the clause e (an expression) tested? n, k = node and kind of its goal
fn clause_wanted(mut f: Front, mut g: Low, n: int, k: int, e: int) -> bool {
    if check_sure(g, n, k) { return false }
    return g.s.dbg == 1 || about_quick(f, g.s.ext.say.ab, e)
}

fn clause_test(mut f: Front, mut g: Low, c: int) {
    if g.dead == 1 { return }
    let sure = g.s.ext.say.sure
    g.s.ext.say.busy += 1
    let v = ex(f, g, f.ast.c.d[c])
    g.s.ext.say.busy -= 1
    g.s.ext.say.sure = if sure != 0 { c * 32 + 1 } else { 0 }
    if g.dead == 0 { must(g, part(g, v, 0), site_at(f, g, K_CLAUSE(), c)) }
}

// ---- functions -----------------------------------------------------------------------------------------------------------------------------
// The answer: number of own values in g.s.kept before, + 1; then 2^32 * the destination that collects the results, 0 = no `ensures` is tested
fn clause_enter(mut f: Front, mut g: Low, d: int) -> int {
    let mark = g.s.kept.n
    if g.dead == 1 || f.de.kind.d[d] != D_FN() { return mark }
    let dimensions = g.s.pars != 0 && dim_parameters(f, g, d)
    if g.dead == 1 { return mark }
    let list = dec(f.ast, f.de.node.d[d], R_CLAUSES())
    let count = list_len(f.ast, list)
    olds_body(f, g, d)
    for i in irange(0, count) {
        let c = list_at(f.ast, list, i)
        if f.ast.a.d[c] == CL_REQUIRES() && g.dead == 0 { if clause_wanted(f, g, f.ast.c.d[c], 0, f.ast.c.d[c]) { clause_test(f, g, c) } }
    }
    if g.dead == 1 { return mark }
    mut said = dimensions
    for j in irange(0, count) {
        let c2 = list_at(f.ast, list, j)
        if f.ast.a.d[c2] == CL_DECREASES() && g.s.ext.say.busy == 0 { dec_enter(f, g, f.ast.c.d[c2]) }
        if f.ast.a.d[c2] == CL_ENSURES() { if clause_wanted(f, g, f.ast.c.d[c2], SAY_ENSURES(), f.ast.c.d[c2]) { said = true ; olds_keep(f, g, f.ast.c.d[c2]) } }
    }
    let ty = g.s.ac.rty.d[g.s.act]
    if ends_test(f, g, d, no_val(), ty, false) { said = true }
    if !said || ty == TY_NEVER() || g.dead == 1 { return mark }
    let to = dest_join(f, g, ty, f.de.node.d[d])
    // A `return` inside of blocks ends their variables, as it does on the way to the caller of an expanded function
    g.s.ac.ret.d[g.s.act] = dest_new(g, DK_EXIT(), g.s.ends.n, 0, to)
    return mark + (to << 32)
}

fn clause_leave(mut f: Front, mut g: Low, d: int, what: int, own: int) {
    while g.s.ext.say.rec.n > 0 {
        let m = g.s.ext.say.rec.n - 4
        if g.s.ext.say.rec.d[m] != g.s.act { break }
        g.s.ext.say.old.n = g.s.ext.say.rec.d[m + 2]
        g.s.ext.say.rec.n = m
    }
    let to = what >> 32
    if to > 0 {
        let v = dest_close(g, to)
        let ty = g.s.ac.rty.d[g.s.act]
        dim_results(f, g, d, v, ty)
        // First the structures: what `ensures` calls rests on their invariants
        ends_test(f, g, d, v, ty, true)
        let list = dec(f.ast, f.de.node.d[d], R_CLAUSES())
        for i in irange(0, list_len(f.ast, list)) {
            let c = list_at(f.ast, list, i)
            if f.ast.a.d[c] == CL_ENSURES() && g.dead == 0 {
                if clause_wanted(f, g, f.ast.c.d[c], SAY_ENSURES(), f.ast.c.d[c]) {
                    if ty != TY_UNIT() { result_shown(f, g, d, c, v, ty) }
                    clause_test(f, g, c)
                }
            }
        }
        leave(f, g, own, v, ty, f.de.node.d[d])
    }
    while g.s.ext.sizes.n >= 5 && g.s.ext.sizes.d[g.s.ext.sizes.n - 5] == g.s.act { g.s.ext.sizes.n -= 5 }
    g.s.kept.n = what & 4294967295
}

// The name `result` in clause c of function d stands for v
fn result_shown(mut f: Front, mut g: Low, d: int, c: int, v: int, ty: int) {
    clause_name(f, g, d, NM_RESULT(), c, place_val(g, v, row(f, g, ty), ty), ty)
}

// The name that node n of declaration d brings stands for place p
fn clause_name(mut f: Front, mut g: Low, d: int, name: int, n: int, p: int, ty: int) {
    let from = info(f, d, I_LOCALS())
    for l in irange(from, from + info(f, d, I_NLOCALS())) {
        if f.lo.node.d[l] == n && f.lo.name.d[l] == name {
            let r = var_row(f, g, l)
            g.s.vr.ty.d[r] = ty
            g.s.vr.pl.d[r] = p
            return
        }
    }
}

// The invariants of loop n; those of `par for` speak about one round and are tested at its end (each = true)
fn invs_of(f: Front, n: int, each: bool) -> int {
    let k = f.ast.k.d[n]
    let rec = if k == N_FOR() { f.ast.d.d[n] } else if k == N_WHILE() || k == N_LOOP() { f.ast.b.d[n] } else { 0 }
    if rec == 0 { return 0 }
    let par1 = loop_rec(f.ast, rec, L_PAR())
    return if (par1 != 0 && par1 != L_STRICT()) == each { loop_rec(f.ast, rec, L_INV()) } else { 0 }
}

// ---- invariants of structures ----------------------------------------------------------------------------------------------------------------
// They are owed where a value is made, before it is given to a function, and at the end of functions that got a place or give a value. A value
// that somebody else changed was tested by him, a change in a container is found where the element is given away: so nobody has to be trusted.

// Has a value of type ty parts with an invariant, down to `deep` levels? Containers and enums are not looked into: nobody relies on their elements
fn struct_says(mut f: Front, mut g: Low, ty: int, deep: int) -> bool {
    if deep == 0 || ty <= TY_LAST_FIXED() { return false }
    let k = f.ty.kind.d[ty]
    if k != K_TUPLE() && k != K_NOM() { return false }
    let known = imap_get(g.s.ext.say.kn, ty * 4 + deep)
    if known != 0 { return known == 2 }
    mut yes = false
    if k == K_NOM() {
        if f.de.kind.d[f.ty.a.d[ty]] != D_STRUCT() { return false }
        yes = has_inv(f, f.ty.a.d[ty])
    }
    let r = row(f, g, ty)
    for i in irange(0, g.l.r.nf.d[r]) { if !yes { yes = struct_says(f, g, g.l.f.ty.d[g.l.r.fs.d[r] + i], deep - 1) } }
    imap_put(g.s.ext.say.kn, ty * 4 + deep, 1 + b2i(yes))
    return yes
}
fn has_inv(f: Front, d: int) -> bool {
    let list = dec(f.ast, f.de.node.d[d], R_CLAUSES())
    for i in irange(0, list_len(f.ast, list)) { if f.ast.a.d[list_at(f.ast, list, i)] == CL_INVARIANT() { return true } }
    return false
}

// n = node where it is owed
fn struct_test(mut f: Front, mut g: Low, p0: int, n: int, deep: int) {
    if g.dead == 1 || g.s.ext.say.busy > 0 || deep == 0 { return }
    let p = pl_through(f, g, p0)
    let ty = g.s.pl.ty.d[p]
    if !struct_says(f, g, ty, deep) { return }
    if check_sure(g, n, SAY_INV()) { return }
    let r = row(f, g, ty)
    for i in irange(0, g.l.r.nf.d[r]) { if struct_says(f, g, g.l.f.ty.d[g.l.r.fs.d[r] + i], deep - 1) { struct_test(f, g, part_place(f, g, p, i), n, deep - 1) } }
    if f.ty.kind.d[ty] != K_NOM() || g.dead == 1 { return }
    let d = f.ty.a.d[ty]
    if !has_inv(f, d) { return }
    let a = act_new(f, g, d, f.ty.b.d[ty], 0, 0 - 1)
    g.s.ac.pars.d[a] = info(f, d, I_GENS())
    g.s.ac.at.d[a] = n
    let before = act_enter(g, a)
    let outer = g.s.ext.say.self
    g.s.ext.say.self = p
    let list = dec(f.ast, f.de.node.d[d], R_CLAUSES())
    for j in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, j)
        if f.ast.a.d[c] == CL_INVARIANT() && g.dead == 0 { if clause_wanted(f, g, n, SAY_INV(), f.ast.c.d[c]) { clause_test(f, g, c) } }
    }
    g.s.ext.say.self = outer
    act_enter(g, before)
}

// The text of the first invariant that the structure at place p does not fulfil, "" = it fulfils all: for values that come from outside, where this is
// an error and no mistake of the program. Every one is tested, also those with a loop inside
fn struct_broken(mut f: Front, mut g: Low, p: int, ty: int, n: int) -> int {
    if g.dead == 1 { return none_of(f, g, TY_STR()) }
    let d = f.ty.a.d[ty]
    let j = join_open(g, row(f, g, TY_STR()))
    let a = act_new(f, g, d, f.ty.b.d[ty], 0, 0 - 1)
    g.s.ac.pars.d[a] = info(f, d, I_GENS())
    g.s.ac.at.d[a] = n
    let before = act_enter(g, a)
    let outer = g.s.ext.say.self
    g.s.ext.say.self = p
    g.s.ext.say.busy += 1
    let list = dec(f.ast, f.de.node.d[d], R_CLAUSES())
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        if f.ast.a.d[c] == CL_INVARIANT() && g.dead == 0 {
            let e = f.ast.c.d[c]
            let yes = join_open(g, 0)
            let no = join_open(g, 0)
            cond_vars(f, g, e)
            cond(f, g, e, yes, no)
            join_close(g, no)
            if g.dead == 0 { edge_to(g, j, text_const(g, f.src.text, f.ast.at.d[e], f.ast.to.d[e] - f.ast.at.d[e])) }
            join_close(g, yes)
        }
    }
    g.s.ext.say.busy -= 1
    g.s.ext.say.self = outer
    act_enter(g, before)
    if g.dead == 0 { edge_to(g, j, text_const(g, f.src.text, 0, 0)) }
    return join_close(g, j)
}

// The arguments of call c
fn given_test(mut f: Front, mut g: Low, c: int) {
    if g.s.ext.say.busy > 0 { return }
    if g.s.ext.say.rec.n > 0 && g.s.act >= 0 && g.s.ac.d.d[g.s.act] == cl_d(g, c) { dec_again(f, g, c) }
    for i in irange(0, cl_np(g, c)) {
        if g.dead == 0 {
            let x = cl_get(g, c, i)
            if cl_kind(g, c, i) == 2 { struct_test(f, g, x, cl_node(g, c), 3) } else if cl_kind(g, c, i) == 1 && x != no_val() {
                let ty = cl_ty(g, c, i)
                if struct_says(f, g, ty, 3) { struct_test(f, g, place_val(g, x, row(f, g, ty), ty), cl_node(g, c), 3) }
            }
        }
    }
}

// Function d ends with the result v: the result and the places it was given. test = false: is there anything to test?
fn ends_test(mut f: Front, mut g: Low, d: int, v: int, ty: int, test: bool) -> bool {
    let n = dec(f.ast, f.de.node.d[d], R_BODY())
    if check_sure(g, n, SAY_INV()) || g.s.ext.say.busy > 0 { return false }
    mut any = false
    for i in irange(0, info(f, d, I_NPAR())) {
        if param_mut(f, d, i) {
            let p = pl_through(f, g, g.s.vr.pl.d[g.s.ac.base.d[g.s.act] + i])
            if struct_says(f, g, g.s.pl.ty.d[p], 3) { any = true ; if test { struct_test(f, g, p, n, 3) } }
        }
    }
    if struct_says(f, g, ty, 3) { any = true ; if test && v != no_val() { struct_test(f, g, place_val(g, v, row(f, g, ty), ty), n, 3) } }
    return any
}

// ---- old(e): a variable that gets its value where the function begins ----------------------------------------------------------------------
fn olds_keep(mut f: Front, mut g: Low, n: int) {
    if g.dead == 1 { return }
    if f.ast.k.d[n] == N_OLD() {
        let e = f.ast.a.d[n]
        // A run that may be changed is only a second name; what is kept is a run that nobody changes
        mut ty = ty_after(f, g, e)
        if f.ty.kind.d[ty] == K_MRUN() { ty = ty_run(f.ty, ty_head(f.ty, f.ty.a.d[ty])) }
        if f.ty.kind.d[ty] == K_MUT() { ty = ty_head(f.ty, f.ty.a.d[ty]) }
        let v = mem_let(f, g, ex(f, g, e), ty, MK_LOCAL(), e, 0)
        ints_push(g.s.kept, n)
        ints_push(g.s.kept, g.s.act)
        ints_push(g.s.kept, v)
        return
    }
    let from = g.s.wk.n
    kids(f.ast, g.s.wk, n)
    let to = g.s.wk.n
    for i in irange(from, to) { olds_keep(f, g, g.s.wk.d[i]) }
    g.s.wk.n = from
}
// While a body is scanned: node n is an assert or a loop
fn olds_note(f: Front, mut g: Low, n: int, k: int) {
    if k == N_ASSERT() {
        if has_old(f, g, f.ast.a.d[n]) { olds_push(g) ; ints_push(g.s.fa.olds, n) }
        return
    }
    let list = invs_of(f, n, false)
    for i in irange(0, list_len(f.ast, list)) {
        let e = f.ast.c.d[list_at(f.ast, list, i)]
        if has_old(f, g, e) { olds_push(g) ; ints_push(g.s.fa.olds, e) }
    }
    let each = invs_of(f, n, true)
    for j in irange(0, list_len(f.ast, each)) {
        let e2 = f.ast.c.d[list_at(f.ast, each, j)]
        if has_old(f, g, e2) { olds_push(g) ; ints_push(g.s.fa.olds, e2) }
    }
}
fn olds_push(mut g: Low) {
    upto(g.s.fa.oldat, g.s.fa.body + 1)
    if g.s.fa.oldat.d[g.s.fa.body] == 0 { g.s.fa.oldat.d[g.s.fa.body] = g.s.fa.olds.n + 1 }
    ints_push(g.s.fa.olds, g.s.fa.body)
}
fn has_old(f: Front, mut g: Low, n: int) -> bool {
    let from = g.s.wk.n
    ints_push(g.s.wk, n)
    mut found = false
    while g.s.wk.n > from {
        g.s.wk.n -= 1
        let x = g.s.wk.d[g.s.wk.n]
        if f.ast.k.d[x] == N_OLD() { found = true }
        kids(f.ast, g.s.wk, x)
    }
    return found
}
// Function d begins: what its asserts and loops want to know later
fn olds_body(mut f: Front, mut g: Low, d: int) {
    if d >= g.s.fa.oldat.n { return }
    mut i = g.s.fa.oldat.d[d] - 1
    while i >= 0 && i < g.s.fa.olds.n {
        if g.s.fa.olds.d[i] != d { return }
        if g.dead == 0 {
            let n = g.s.fa.olds.d[i + 1]
            let test = if f.ast.k.d[n] == N_ASSERT() { chk_wanted(f, g, n, K_ASSERT()) } else { clause_wanted(f, g, n, SAY_INV(), n) }
            if test { olds_keep(f, g, if f.ast.k.d[n] == N_ASSERT() { f.ast.a.d[n] } else { n }) }
        }
        i += 2
    }
}
// Inside of a quantifier another activation reads it, so only the node counts: the last one that was kept belongs to the present call
fn ex_old(mut f: Front, mut g: Low, n: int) -> int {
    mut i = g.s.kept.n - 3
    while i >= 0 {
        if g.s.kept.d[i] == n { return g.s.kept.d[i + 2] }
        i -= 3
    }
    ice(f, g, "a value at the entry that nobody has kept", n)
    return none_of(f, g, ty_of(f, g, n))
}

// ---- loops ---------------------------------------------------------------------------------------------------------------------------------
// The head of loop x is reached: in front of the first round and after every one
fn clause_rounds(mut f: Front, mut g: Low, x: int) { invs_test(f, g, x, false) }
fn clause_round(mut f: Front, mut g: Low, x: int) { ints_push(g.s.ext.say.old, dec_values(f, g, x)) }
fn clause_round_end(mut f: Front, mut g: Low, x: int) {
    dec_test(f, g, x)
    invs_test(f, g, x, true)
}

fn loop_measure(f: Front, n: int) -> int {
    let k = f.ast.k.d[n]
    let rec = if k == N_FOR() { f.ast.d.d[n] } else if k == N_WHILE() || k == N_LOOP() { f.ast.b.d[n] } else { 0 }
    return if rec == 0 { 0 } else { loop_rec(f.ast, rec, L_DEC()) }
}
// Appends the numbers of `decreases` as they are now; the answer is how many, 0 = they are not tested
fn dec_values(mut f: Front, mut g: Low, x: int) -> int {
    return dec_measure(f, g, loop_measure(f, g.s.lp.node.d[x]))
}
fn dec_measure(mut f: Front, mut g: Low, list: int) -> int {
    if list_len(f.ast, list) == 0 || g.dead == 1 { return 0 }
    let from = g.s.wk.n
    dec_items(f, list, g.s.wk)
    let count = g.s.wk.n - from
    mut test = !check_sure(g, list_at(f.ast, list, 0), SAY_DEC())
    for i in irange(0, count) { if test && g.s.dbg == 0 { test = about_quick(f, g.s.ext.say.ab, g.s.wk.d[from + i]) } }
    mut made = 0
    if test {
        g.s.ext.say.busy += 1
        for j in irange(0, count) {
            let e = g.s.wk.d[from + j]
            let v = ex(f, g, e)
            ints_push(g.s.ext.say.old, if g.dead == 1 { 0 - 1 } else { real(g, widen(g, ty_after(f, g, e), part(g, v, 0))) })
        }
        g.s.ext.say.busy -= 1
        made = count
    }
    g.s.wk.n = from
    return made
}
// Save the values at entry, before a mutable argument or its storage can change.
fn dec_enter(mut f: Front, mut g: Low, list: int) {
    let from = g.s.ext.say.old.n
    let count = dec_measure(f, g, list)
    if count == 0 { return }
    ints_push(g.s.ext.say.rec, g.s.act)
    ints_push(g.s.ext.say.rec, list)
    ints_push(g.s.ext.say.rec, from)
    ints_push(g.s.ext.say.rec, count)
}

// Evaluate the same expression with the arguments of a direct recursive call.
// The arguments have been evaluated already. Borrow their places for the check.
fn dec_again(mut f: Front, mut g: Low, c: int) {
    let d = cl_d(g, c)
    let a = act_new(f, g, d, cl_args(g, c), 0, 0 - 1)
    for i in irange(0, cl_np(g, c)) {
        let r = g.s.ac.base.d[a] + i
        let ty = cl_ty(g, c, i)
        let x = cl_get(g, c, i)
        let place1 = if cl_kind(g, c, i) == 2 { x } else { place_val(g, x, row(f, g, ty), ty) }
        g.s.vr.ty.d[r] = ty
        g.s.vr.pl.d[r] = place1
    }
    let before = act_enter(g, a)
    mut m = g.s.ext.say.rec.n
    while m > 0 && g.dead == 0 {
        m -= 4
        if g.s.ext.say.rec.d[m] != before { break }
        let list = g.s.ext.say.rec.d[m + 1]
        dec_compare(f, g, list, g.s.ext.say.rec.d[m + 2], g.s.ext.say.rec.d[m + 3])
    }
    act_enter(g, before)
}

fn dec_test(mut f: Front, mut g: Low, x: int) {
    let n = g.s.ext.say.old.n - 1
    let count = g.s.ext.say.old.d[n]
    let from = n - count
    g.s.ext.say.old.n = n
    if count > 0 && g.dead == 0 { dec_compare(f, g, loop_measure(f, g.s.lp.node.d[x]), from, count) }
    g.s.ext.say.old.n = from
}

// (a, b) shrinks: a is smaller and was not negative, or it is the same and b is smaller and was not negative
fn dec_compare(mut f: Front, mut g: Low, list: int, from: int, count: int) {
    let n = g.s.ext.say.old.n
    let more = dec_measure(f, g, list)
    if more == count && g.dead == 0 {
        mut less = 0 - 1
        mut i = count
        while i > 0 {
            i -= 1
            let a = g.s.ext.say.old.d[from + i]
            let b = g.s.ext.say.old.d[n + i]
            let step = iop(g, O_AND(), T_I32(), icmp(g, C_LT(), T_I64(), b, a), icmp(g, C_LE(), T_I64(), num(g, 0), a))
            less = if less < 0 { step } else { iop(g, O_OR(), T_I32(), step, iop(g, O_AND(), T_I32(), icmp(g, C_EQ(), T_I64(), a, b), less)) }
        }
        must(g, less, site_at(f, g, K_CLAUSE(), list_at(f.ast, list, 0)))
    }
    g.s.ext.say.old.n = n
}

fn invs_test(mut f: Front, mut g: Low, x: int, again: bool) {
    let n = g.s.lp.node.d[x]
    if g.dead == 1 { return }
    if again { each_test(f, g, n) }
    let list = invs_of(f, n, false)
    if list_len(f.ast, list) == 0 { return }
    mut shown = false
    // Behind the largest number (for i in a..=int.MAX) there is no next one, so nothing is said about it: the proofs know that
    let at = g.s.lp.at.d[x]
    let over = if again && at >= 0 && (at & 1) == 1 { join_open(g, 0) } else { 0 - 1 }
    if over >= 0 {
        let more = join_open(g, 0)
        edge_pair(g, icmp(g, C_LT(), T_I64(), g.cur.d[at >> 1], num(g, MAX64())), more, over)
        join_close(g, more)
    }
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        if g.dead == 0 { if clause_wanted(f, g, f.ast.c.d[c], SAY_INV(), f.ast.c.d[c]) {
            if !shown { counter_shown(f, g, x, again, c) }
            shown = true
            clause_test(f, g, c)
        } }
    }
    if over >= 0 {
        edge_to(g, over, no_val())
        join_close(g, over)
    }
}

fn each_test(mut f: Front, mut g: Low, n: int) {
    let list = invs_of(f, n, true)
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        if g.dead == 0 { if clause_wanted(f, g, f.ast.c.d[c], SAY_INV(), f.ast.c.d[c]) { clause_test(f, g, c) } }
    }
}

// for i in a..b: the invariant speaks about the round that comes next, so i is the counter, after a round one more
fn counter_shown(mut f: Front, mut g: Low, x: int, again: bool, c: int) {
    let at = g.s.lp.at.d[x]
    if at < 0 { return }
    let n = g.s.lp.node.d[x]
    mut i = g.cur.d[at >> 1]
    if again {
        i = iop(g, O_ADD(), T_I64(), i, num(g, 1))
    }
    let ety = for_item(f, g, n)
    pat_take(f, g, f.ast.a.d[n], place_val(g, val1(g, refit(g, i, num_rty(ety))), row(f, g, ety), ety))
}
