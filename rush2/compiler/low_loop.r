// Loops, blocks and the statements that leave them.
//
// Counted loops over ranges, runs and arrays are written directly. Everything else is walked from inside: `for x in e { body }` is
// e.each(|x| { body; true }), where the closure is a thing CT_ROUND that knows the loop; `break` leaves all loops of the expansion.

struct Rounds {
    keys: Ints,                        // activation, key expression and input or traversal and key function
    fill: int, filler: int,             // a reserved list append and its activation (low_fill.r)
    node: Ints, act: Ints,              // the loop, the activation its body belongs to
    out: Ints, next: Ints,              // joins: behind the loop, next round
    dest: Ints,                         // where the value of `break` goes, 0 = nowhere: then `out`
    en: Ints, lev: Ints,                // variables that have not ended (g.s.ends) and regions open behind the loop
    en2: Ints, lev2: Ints,              // and at the end of its body
    st: Ints,                           // the loops around the present place, a loop that is called from inside once more on top
    live: Ints,                         // loops whose body somebody may call now
    muts: Ints,                         // closures that change variables of the activation that made them: node, activation
    cn: Ints,                           // loops of count_open
    at: Ints,                           // the counter: 2 * its number in g.cur, + 1 = the upper end belongs to the loop; -1 = it has none (low_clause.r)
    ac: Ints, ac2: Ints                 // accumulators (low_acc.r) that are active around the loop, and with its own ones
}

fn rounds_new() -> Rounds {
    let n = 64
    return Rounds { keys: ints_new(n), fill: 0, filler: 0, node: ints_new(n), act: ints_new(n), out: ints_new(n), next: ints_new(n), dest: ints_new(n), en: ints_new(n), lev: ints_new(n), en2: ints_new(n), lev2: ints_new(n),
                    st: ints_new(n), live: ints_new(n), muts: ints_new(n), cn: ints_new(n), at: ints_new(n), ac: ints_new(n), ac2: ints_new(n) }
}
fn rounds_begin(mut g: Low) {
    g.s.lp.keys.n = 0
    g.s.lp.fill = 0
    g.s.lp.node.n = 0 ; g.s.lp.act.n = 0 ; g.s.lp.out.n = 0 ; g.s.lp.next.n = 0 ; g.s.lp.dest.n = 0 ; g.s.lp.en.n = 0 ; g.s.lp.lev.n = 0
    g.s.lp.ac.n = 0 ; g.s.lp.ac2.n = 0 ; g.s.lp.en2.n = 0 ; g.s.lp.lev2.n = 0 ; g.s.lp.st.n = 0 ; g.s.lp.live.n = 0 ; g.s.lp.muts.n = 0 ; g.s.lp.cn.n = 0 ; g.s.lp.at.n = 0
}

fn round_new(mut g: Low, n: int, out: int, dest: int) -> int {
    ints_push(g.s.lp.act, g.s.act)
    ints_push(g.s.lp.out, out)
    ints_push(g.s.lp.next, 0 - 1)
    ints_push(g.s.lp.dest, dest)
    ints_push(g.s.lp.at, 0 - 1)
    ints_push(g.s.lp.en, g.s.ends.n)
    ints_push(g.s.lp.lev, scope_level(g))
    ints_push(g.s.lp.en2, 0)
    ints_push(g.s.lp.lev2, 0)
    ints_push(g.s.lp.ac, acc_mark(g))
    ints_push(g.s.lp.ac2, acc_mark(g))
    // The joins at the head of the loop know where it stands (vec_spot in opt_vec.r)
    g.m.pos = n
    return ints_push(g.s.lp.node, n)
}

// The accumulators of loop x begin: `count` = number of its rounds or -1, how = 1 below 16, 2 at least 16 rounds, 0 = nobody knows
fn round_sums(mut f: Front, mut g: Low, x: int, count: int, how: int) {
    clause_rounds(f, g, x)
    acc_open(f, g, g.s.lp.node.d[x], count, how)
    g.s.lp.ac2.d[x] = acc_mark(g)
}
// … and end where the loop has come to its end
fn round_total(mut f: Front, mut g: Low, x: int) { acc_close(f, g, g.s.lp.ac.d[x], g.s.lp.node.d[x]) }


// The body of loop x begins here with round number k, -1 = nobody counts; the answer goes to round_end
fn round_begin(mut f: Front, mut g: Low, x: int, k: int) -> int {
    let old = g.s.lp.next.d[x]
    if g.s.ext.tasks.kernel != 0 && f.ast.k.d[g.s.lp.node.d[x]] != N_WHILE() { gpu_vm_round(f, g, g.s.lp.node.d[x]) }
    // What the terms of a round make together lives until behind `next`
    if sums_here(g, x) { acc_round(f, g, g.s.lp.node.d[x], k) }
    g.s.lp.next.d[x] = join_open(g, 0)
    g.s.lp.en2.d[x] = g.s.ends.n
    g.s.lp.lev2.d[x] = scope_level(g)
    ints_push(g.s.lp.st, x)
    clause_round(f, g, x)
    return old
}
fn round_end(mut f: Front, mut g: Low, x: int, old: int) {
    g.s.lp.st.n -= 1
    edge_to(g, g.s.lp.next.d[x], no_val())
    join_close(g, g.s.lp.next.d[x])
    g.s.lp.next.d[x] = old
    clause_round_end(f, g, x)
    if g.dead == 0 && sums_here(g, x) { acc_round_end(f, g, g.s.lp.node.d[x]) }
}

// ---- which variables a loop changes ---------------------------------------------------------------------------------------
// Appends to g.w the parts of the variables that loop n may assign: those its text assigns, and those that change when somebody calls the
// body of a loop around this one or a closure
fn loop_vars(mut f: Front, mut g: Low, n: int) {
    acc_parts(f, g, n)
    vars_push(f, g, assigned_list(g, n))
    for i in irange(0, g.s.lp.live.n) {
        let x = g.s.lp.live.d[i]
        let old = act_enter(g, g.s.lp.act.d[x])
        acc_parts(f, g, g.s.lp.node.d[x])
        vars_push(f, g, assigned_list(g, g.s.lp.node.d[x]))
        act_enter(g, old)
    }
    mut k = 0
    while k < g.s.lp.muts.n {
        let before = act_enter(g, g.s.lp.muts.d[k + 1])
        vars_push(f, g, assigned_list(g, g.s.lp.muts.d[k]))
        act_enter(g, before)
        k += 2
    }
}

fn vars_push(mut f: Front, mut g: Low, list: int) {
    if list == 0 { return }
    for i in irange(0, g.s.fa.pool.d[list]) {
        let v = g.s.fa.pool.d[list + 1 + i]
        let p = g.s.vr.pl.d[var_row(f, g, v)]
        if p >= 0 && !acc_vars(f, g, v) { if g.s.pl.k.d[p] == PW_CUR() { for k in irange(0, lay_parts(g, g.s.pl.row.d[p])) { ints_push(g.w, loop_part(g, p, k)) } } }
    }
}

// Part k of a variable that changes in a loop. One that has no value yet (what a variant does not have) gets one, so that the head can join it
fn loop_part(mut g: Low, p: int, k: int) -> int {
    let i = part_index(g, p, k)
    let t = lay_part_type(g, g.s.pl.row.d[p], k)
    if g.cur.d[i] == 0 - 1 && t != 0 && g.dead == 0 { cur_set(g, i, undef(g, t)) }
    return i
}

fn loop_end(mut f: Front, mut g: Low, r: int, n: int) {
    if head_close(g, r) >= 0 { ice(f, g, "a loop changes a variable that nobody expected", n) }
}

// ---- counted loops of the compiler itself -----------------------------------------------------------------------------------
// i from a to b - 1; the parts of the variables that the loop changes stand in g.w from `w` on. Record: join behind, loop, index in cur
fn count_open(mut g: Low, a: int, b: int, w: int) -> int {
    let i = cur_new(g, 1)
    cur_set(g, i, a)
    let to = real(g, b)
    let c = ints_push(g.s.lp.cn, join_open(g, 0))
    ints_push(g.w, i)
    ints_push(g.s.lp.cn, head_open(g, w))
    ints_push(g.s.lp.cn, i)
    let body = join_open(g, 0)
    if g.dead == 0 { edge_pair(g, icmp(g, C_LT(), T_I64(), g.cur.d[i], to), body, g.s.lp.cn.d[c]) }
    join_close(g, body)
    return c
}
fn count_at(g: Low, c: int) -> int { return g.cur.d[g.s.lp.cn.d[c + 2]] }
fn count_close(mut g: Low, c: int) {
    let i = g.s.lp.cn.d[c + 2]
    if g.dead == 0 { cur_set(g, i, iop(g, O_ADD(), T_I64(), g.cur.d[i], num(g, 1))) }
    head_close(g, g.s.lp.cn.d[c + 1])
    join_close(g, g.s.lp.cn.d[c])
    g.s.lp.cn.n = c
}

// ---- while, loop -------------------------------------------------------------------------------------------------------------
fn do_while(mut f: Front, mut g: Low, n: int) {
    let c = f.ast.a.d[n]
    let out = join_open(g, 0)
    let x = round_new(g, n, out, 0)
    round_sums(f, g, x, 0 - 1, 0)
    let s = scope_open(g, MS_LOOP(), n)
    let w = g.w.n
    loop_vars(f, g, n)
    let r = head_open(g, w)
    let level = g.s.ends.n
    cond_vars(f, g, c)
    let vars = ends_take(g, level)
    let no = join_open(g, 0)
    let old = round_begin(f, g, x, 0 - 1)
    let yes = join_open(g, 0)
    cond(f, g, c, yes, no)
    join_close(g, yes)
    if g.s.ext.tasks.kernel != 0 { gpu_vm_round(f, g, n) }
    if g.dead == 0 { go_branch(f, g, f.ast.c.d[n], 0, vars) }
    round_end(f, g, x, old)
    scope_again(g, s)
    loop_end(f, g, r, n)
    join_close(g, no)
    round_total(f, g, x)
    scopes_free(g, g.s.lp.lev.d[x])
    scope_close(g, s)
    edge_to(g, out, no_val())
    join_close(g, out)
}

fn go_loop(mut f: Front, mut g: Low, n: int, d: int) {
    let out = if d == 0 { join_open(g, 0) } else { 0 - 1 }
    let x = round_new(g, n, out, d)
    round_sums(f, g, x, 0 - 1, 0)
    let s = scope_open(g, MS_LOOP(), n)
    let w = g.w.n
    loop_vars(f, g, n)
    let r = head_open(g, w)
    let old = round_begin(f, g, x, 0 - 1)
    go(f, g, f.ast.a.d[n], 0)
    round_end(f, g, x, old)
    scope_again(g, s)
    loop_end(f, g, r, n)
    round_total(f, g, x)
    scope_close(g, s)
    if out >= 0 { join_close(g, out) } else { g.dead = 1 }
}

// ---- for ------------------------------------------------------------------------------------------------------------------------
fn do_for(mut f: Front, mut g: Low, n: int) {
    if g.dead == 1 { return }
    if product_loops(f, g, n) { return }
    if shifted_loops(f, g, n) { return }
    if implicit_rows(f, g, n) { return }
    matrix_for(f, g, n)
}

fn matrix_for(mut f: Front, mut g: Low, n: int) {
    if turned_loops(f, g, n) { return }
    let mark = tensor_heads(f, g, n)
    if loop_rec(f.ast, f.ast.d.d[n], L_PAR()) == 2 { gpu_for(f, g, n) } else { for_go(f, g, n) }
    tensor_heads_end(g, mark)
}
// A loop for the GPU. Rows whose blocks were thrown away since then go first
fn gpu_note(f: Front, mut g: Low, n: int, first: int) {
    while g.s.ext.tasks.gpu.n > 0 { if g.s.ext.tasks.gpu.d[g.s.ext.tasks.gpu.n - 3] <= first { break } ; g.s.ext.tasks.gpu.n -= 5 }
    if g.m.blk.n == first { return }
    let e = f.ast.b.d[n]
    ints_push(g.s.ext.tasks.gpu, g.m.curfn)
    ints_push(g.s.ext.tasks.gpu, first)
    ints_push(g.s.ext.tasks.gpu, g.m.blk.n)
    ints_push(g.s.ext.tasks.gpu, if f.ast.k.d[e] == N_TUPLE() && f.ast.rf.d[n] == 0 { list_len(f.ast, f.ast.a.d[e]) } else { 1 })
    ints_push(g.s.ext.tasks.gpu, n)
}
fn for_go(mut f: Front, mut g: Low, n: int) {
    let e = f.ast.b.d[n]
    if rk(f.ast.rf.d[n]) == RK_BUILTIN() { go_meta(f, g, n) ; return }
    if par_loop(f, g, n) { return }
    if f.ast.k.d[e] == N_RANGE() && f.ast.cv.d[e] == 0 {
        let v = range_ends(f, g, e)
        for_count(f, g, n, v, b2i(is_upto(f, g, e, v)))
        return
    }
    let ty = ty_after(f, g, e)
    if f.ast.k.d[e] == N_TUPLE() && f.ast.rf.d[n] == 0 { for_grid(f, g, n) ; return }
    if of_lang(f, ty, LANG_RANGE()) && f.ast.k.d[e] != N_MUT() {
        for_count(f, g, n, ex(f, g, e), 0)
        return
    }
    mut seen = ty
    if ty_kind(f, ty) == K_MUT() { seen = ty_head(f.ty, f.ty.a.d[ty]) }
    let k = ty_kind(f, seen)
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() || of_lang(f, seen, LANG_LIST()) { for_run(f, g, n, seen) ; return }
    for_each(f, g, n, ty)
}

// The rounds of loop x add up something in a way that depends on their number
fn sums_here(g: Low, x: int) -> bool { return g.s.lp.ac2.d[x] > g.s.lp.ac.d[x] }

// A loop that is written twice, for fewer than 16 rounds and for more, because floats are added differently (acc_counts). The answer goes to
// twice_next and twice_end: the join behind both
fn twice_open(mut g: Low, count: int) -> int {
    let end = join_open(g, 0)
    let few = join_open(g, 0)
    let many = join_open(g, 0)
    edge_pair(g, icmp(g, C_LT(), T_I64(), count, num(g, 16)), few, many)
    join_close(g, few)
    ints_push(g.s.lp.cn, end)
    return ints_push(g.s.lp.cn, many)
}
fn twice_next(mut g: Low, c: int) {
    edge_to(g, g.s.lp.cn.d[c - 1], no_val())
    join_close(g, g.s.lp.cn.d[c])
}
fn twice_end(mut g: Low, c: int) {
    edge_to(g, g.s.lp.cn.d[c - 1], no_val())
    join_close(g, g.s.lp.cn.d[c - 1])
    g.s.lp.cn.n = c - 1
}

// The ends of a range that a loop goes through: (a, b) for a..b, and for a..=b the last number itself, unless b + 1 is known to exist
fn range_ends(mut f: Front, mut g: Low, e: int) -> int {
    let a = f.ast.a.d[e]
    let b = f.ast.b.d[e]
    if f.ast.c.d[e] != 1 || b == 0 { return ex_range(f, g, e) }
    let x = if a == 0 { num(g, 0) } else { widen(g, ty_after(f, g, a), part(g, ex(f, g, a), 0)) }
    let y = widen(g, ty_after(f, g, b), part(g, ex(f, g, b), 0))
    // A constant that is not the largest number is raised by one; the third part says that this was done, for the ends alone do not tell
    let more = if g.dead == 0 && is_kst(g, y) { cval(g, y) != MAX64() } else { false }
    let v = val_new(g, 3)
    part_set(g, v, 0, x)
    part_set(g, v, 1, if more { num(g, cval(g, y) + 1) } else { y })
    part_set(g, v, 2, num(g, b2i(more)))
    return v
}

// Does the second end that range_ends gave for e belong to the range?
fn is_upto(f: Front, g: Low, e: int, v: int) -> bool {
    if f.ast.c.d[e] != 1 || f.ast.b.d[e] == 0 || g.dead == 1 { return false }
    return cval(g, part(g, v, 2)) == 0
}

// for i in a..b; upto = 1: b belongs to it
fn for_count(mut f: Front, mut g: Low, n: int, v: int, upto: int) {
    let from = real(g, part(g, v, 0))
    let to = real(g, part(g, v, 1))
    let how = if g.dead == 1 { 0 } else { acc_counts(f, g, n) }
    mut count = 0 - 1
    if upto == 0 && how == 0 && sweep_loop(f, g, n, from, to) { return }
    if upto == 0 && how == 1 && twice_around(g) < 2 && fill_loop(f, g, n, from, to) { return }
    if how > 0 { count = iop(g, O_ADD(), T_I64(), iop(g, O_SUB(), T_I64(), to, from), num(g, upto)) }
    if how == 2 && !is_kst(g, count) {
        let c = twice_open(g, count)
        count_loop(f, g, n, from, to, count, 1, upto)
        twice_next(g, c)
        count_loop(f, g, n, from, to, count, 2, upto)
        twice_end(g, c)
        return
    }
    count_loop(f, g, n, from, to, count, 0, upto)
}

fn count_loop(mut f: Front, mut g: Low, n: int, from: int, to: int, count: int, how: int, upto: int) {
    let at = cur_new(g, 1)
    cur_set(g, at, from)
    let x = round_new(g, n, join_open(g, 0), 0)
    g.s.lp.at.d[x] = at * 2 + upto
    round_sums(f, g, x, count, how)
    let s = scope_open(g, MS_LOOP(), n)
    let w = g.w.n
    ints_push(g.w, at)
    loop_vars(f, g, n)
    let no = join_open(g, 0)
    if upto == 1 { upto_open(g, from, to, no) }
    let r = head_open(g, w)
    if g.dead == 0 && upto == 0 {
        let yes = join_open(g, 0)
        edge_pair(g, icmp(g, C_LT(), T_I64(), g.cur.d[at], to), yes, no)
        join_close(g, yes)
    }
    let ne = if upto == 0 { nest_open(f, g, n, at, from, to) } else { 0 - 1 }
    let i = g.cur.d[at]
    let old = round_begin(f, g, x, if sums_here(g, x) { iop(g, O_SUB(), T_I64(), i, from) } else { 0 - 1 })
    let ety = for_item(f, g, n)
    if g.dead == 0 { pat_take(f, g, f.ast.a.d[n], place_val(g, val1(g, refit(g, i, num_rty(ety))), row(f, g, ety), ety)) }
    go(f, g, f.ast.c.d[n], 0)
    round_end(f, g, x, old)
    if upto == 1 { upto_next(g, at, to, no) } else if g.dead == 0 { cur_set(g, at, iop(g, O_ADD(), T_I64(), i, num(g, 1))) }
    nest_close(f, g, n, ne, at, s)
    for_leave(f, g, n, x, s, r, no)
}

// A loop up to `last` with it ends also for the largest number there is: it tests in front whether there is a round at all, and behind a
// round whether that was the last one
fn upto_open(mut g: Low, from: int, last: int, no: int) {
    if g.dead == 1 { return }
    let first = join_open(g, 0)
    edge_pair(g, icmp(g, C_LE(), T_I64(), from, last), first, no)
    join_close(g, first)
}
fn upto_next(mut g: Low, at: int, last: int, no: int) {
    if g.dead == 1 { return }
    let i = g.cur.d[at]
    let again = join_open(g, 0)
    let more = icmp(g, C_LT(), T_I64(), i, last)
    cur_set(g, at, iop(g, O_ADD(), T_I64(), i, num(g, 1)))
    edge_pair(g, more, again, no)
    join_close(g, again)
}

// The type of what the pattern of a loop looks at
fn for_item(mut f: Front, mut g: Low, n: int) -> int { return ty_of(f, g, f.ast.a.d[n]) }

fn for_leave(mut f: Front, mut g: Low, n: int, x: int, s: int, r: int, no: int) {
    scope_again(g, s)
    loop_end(f, g, r, n)
    join_close(g, no)
    round_total(f, g, x)
    scopes_free(g, g.s.lp.lev.d[x])
    scope_close(g, s)
    edge_to(g, g.s.lp.out.d[x], no_val())
    join_close(g, g.s.lp.out.d[x])
}

// Runs, lists, arrays: x is element i, or a second name for its place with `mut xs`
fn for_run(mut f: Front, mut g: Low, n: int, ty: int) {
    let e = f.ast.b.d[n]
    let places = f.ast.k.d[e] == N_MUT()
    let q = if places && f.ast.cv.d[e] == 0 { pl_through(f, g, pl(f, g, f.ast.a.d[e])) } else { place_val(g, ex(f, g, e), row(f, g, ty), ty) }
    mut v = run_seen(f, g, q)
    let ety = run_elem(f, ty)
    if places { v = run_excl(g, v, e) } else if changes_runs(g, n) { v = mem_snap(f, g, v, ty_run(f.ty, ety), e) }
    if g.dead == 1 { return }
    let to = real(g, part(g, v, 1))
    part_set(g, v, 0, real(g, part(g, v, 0)))
    if places { record_extent(f, g, ety, part(g, v, 0), to) }
    if acc_counts(f, g, n) == 2 && !is_kst(g, to) {
        let c = twice_open(g, to)
        run_loop(f, g, n, v, ety, places, to, 1)
        twice_next(g, c)
        run_loop(f, g, n, v, ety, places, to, 2)
        twice_end(g, c)
        return
    }
    run_loop(f, g, n, v, ety, places, to, 0)
}

fn run_loop(mut f: Front, mut g: Low, n: int, v: int, ety: int, places: bool, to: int, how: int) {
    let at = cur_new(g, 1)
    cur_set(g, at, num(g, 0))
    let x = round_new(g, n, join_open(g, 0), 0)
    round_sums(f, g, x, to, how)
    let s = scope_open(g, MS_LOOP(), n)
    let w = g.w.n
    ints_push(g.w, at)
    loop_vars(f, g, n)
    let r = head_open(g, w)
    let no = join_open(g, 0)
    let yes = join_open(g, 0)
    if g.dead == 0 { edge_pair(g, icmp(g, C_LT(), T_I64(), g.cur.d[at], to), yes, no) }
    join_close(g, yes)
    let ne = nest_open(f, g, n, at, num(g, 0), to)
    let i = g.cur.d[at]
    let old = round_begin(f, g, x, i)
    if g.dead == 0 {
        let p = run_place(f, g, v, ety, i)
        if g.s.pl.who.d[p] >= 0 { g.s.pl.way.d[p] = bor(g.s.pl.way.d[p], MF_EACH()) }
        let before = g.s.pmut
        g.s.pmut = b2i(places)
        let look = if places { p } else { place_val(g, place_get(f, g, p, n), row(f, g, ety), ety) }
        pat_take(f, g, f.ast.a.d[n], look)
        g.s.pmut = before
    }
    go(f, g, f.ast.c.d[n], 0)
    round_end(f, g, x, old)
    if g.dead == 0 { cur_set(g, at, iop(g, O_ADD(), T_I64(), i, num(g, 1))) }
    nest_close(f, g, n, ne, at, s)
    for_leave(f, g, n, x, s, r, no)
}

// for (y, x) in (a..b, c..d): nested loops, the last one fastest. `break` leaves all of them
fn for_grid(mut f: Front, mut g: Low, n: int) {
    let list = f.ast.a.d[f.ast.b.d[n]]
    let count = list_len(f.ast, list)
    let w = g.s.w2.n
    // Bit i: range i goes up to its end with it
    mut upto = 0
    for i in irange(0, count) {
        let e = list_at(f.ast, list, i)
        let plain = f.ast.k.d[e] == N_RANGE() && f.ast.cv.d[e] == 0
        let v = if plain { range_ends(f, g, e) } else { ex(f, g, e) }
        if plain { upto = bor(upto, b2i(is_upto(f, g, e, v)) << i) }
        ints_push(g.s.w2, real(g, part(g, v, 0)))
        ints_push(g.s.w2, real(g, part(g, v, 1)))
    }
    // The number of all rounds
    mut all = 0 - 1
    if g.dead == 0 && acc_counts(f, g, n) > 0 {
        all = num(g, 1)
        for i in irange(0, count) {
            let c = iop(g, O_ADD(), T_I64(), iop(g, O_SUB(), T_I64(), g.s.w2.d[w + 2 * i + 1], g.s.w2.d[w + 2 * i]), num(g, (upto >> i) & 1))
            all = iop(g, O_MUL(), T_I64(), all, choose(g, icmp(g, C_GT(), T_I64(), c, num(g, 0)), c, num(g, 0)))
        }
    }
    let x = round_new(g, n, join_open(g, 0), 0)
    round_sums(f, g, x, all, 0)
    for i in irange(0, count) { ints_push(g.s.w2, cur_new(g, 1)) }
    ints_push(g.s.w2, upto)
    grid_loop(f, g, n, x, w, count, 0)
    g.s.w2.n = w
    round_total(f, g, x)
    edge_to(g, g.s.lp.out.d[x], no_val())
    join_close(g, g.s.lp.out.d[x])
}

// The same with ends that are known already and do not belong to the ranges: g.s.w2 from w on
fn grid_run(mut f: Front, mut g: Low, n: int, w: int, count: int) {
    let x = round_new(g, n, join_open(g, 0), 0)
    round_sums(f, g, x, 0 - 1, 0)
    for i in irange(0, count) { ints_push(g.s.w2, cur_new(g, 1)) }
    ints_push(g.s.w2, 0)
    grid_loop(f, g, n, x, w, count, 0)
    g.s.w2.n = w + 2 * count
    round_total(f, g, x)
    edge_to(g, g.s.lp.out.d[x], no_val())
    join_close(g, g.s.lp.out.d[x])
}

fn grid_loop(mut f: Front, mut g: Low, n: int, x: int, w: int, count: int, k: int) {
    if g.dead == 1 { return }
    let at = g.s.w2.d[w + 2 * count + k]
    cur_set(g, at, g.s.w2.d[w + 2 * k])
    let lev = scope_level(g)
    let s = scope_open(g, MS_LOOP(), n)
    let w0 = g.w.n
    for i in irange(k, count) { ints_push(g.w, g.s.w2.d[w + 2 * count + i]) }
    loop_vars(f, g, n)
    let to = g.s.w2.d[w + 2 * k + 1]
    let upto = (g.s.w2.d[w + 3 * count] >> k) & 1
    let no = join_open(g, 0)
    if upto == 1 { upto_open(g, g.cur.d[at], to, no) }
    let r = head_open(g, w0)
    if upto == 0 {
        let yes = join_open(g, 0)
        edge_pair(g, icmp(g, C_LT(), T_I64(), g.cur.d[at], to), yes, no)
        join_close(g, yes)
    }
    if k + 1 < count { grid_loop(f, g, n, x, w, count, k + 1) } else {
        let old = round_begin(f, g, x, 0 - 1)
        if g.dead == 0 {
            let ety = for_item(f, g, n)
            let v = val_new(g, count)
            for j in irange(0, count) { part_set(g, v, j, g.cur.d[g.s.w2.d[w + 2 * count + j]]) }
            pat_take(f, g, f.ast.a.d[n], place_val(g, v, row(f, g, ety), ety))
        }
        go(f, g, f.ast.c.d[n], 0)
        round_end(f, g, x, old)
    }
    if upto == 1 { upto_next(g, at, to, no) } else if g.dead == 0 { cur_set(g, at, iop(g, O_ADD(), T_I64(), g.cur.d[at], num(g, 1))) }
    scope_again(g, s)
    loop_end(f, g, r, n)
    join_close(g, no)
    scopes_free(g, lev)
    scope_close(g, s)
}

// Everything with Seq or Iter: its method `each` calls the body
fn for_each(mut f: Front, mut g: Low, n: int, ty: int) {
    let e = f.ast.b.d[n]
    let td = rnum(f.ast.rf.d[n])
    let v = ex(f, g, e)
    let each = member_find(f, td, word(f, WR_EACH()))
    if each == 0 || g.dead == 1 {
        if g.dead == 0 { ice(f, g, "a loop over something that has no each", n) }
        return
    }
    let args = ctl(f, g, f.ast.xt.d[n])
    let base = f.ix.stk.n
    ints_push(f.ix.stk, ty)
    for i in irange(0, tl_len(f.ty, args)) { ints_push(f.ix.stk, tl_at(f.ty, args, i)) }
    let to = fn_real(f, g, each, stk_list(f, base))
    if to < 0 { ice(f, g, "a loop over something that has no each", n) ; return }
    let xt = g.s.real
    let count = if td == lang_of(f, LANG_SEQ()) && acc_counts(f, g, n) > 0 { seq_len(f, g, n, td, v, ty) } else { 0 - 1 }
    let x = round_new(g, n, join_open(g, 0), 0)
    round_sums(f, g, x, count, 0)
    ints_push(g.s.lp.live, x)
    let round = val1(g, thing_new(g, CT_ROUND(), x, 0, 0))
    let c = cl_open(f, g, to, xt, n)
    cl_self(f, g, c, v, ty, e)
    cl_val(f, g, c, 1, round, 0, n)
    cl_go(f, g, c, 0)
    g.s.lp.live.n -= 1
    round_total(f, g, x)
    edge_to(g, g.s.lp.out.d[x], no_val())
    join_close(g, g.s.lp.out.d[x])
}

// The number of elements of the Seq v
fn seq_len(mut f: Front, mut g: Low, n: int, td: int, v: int, ty: int) -> int {
    let base = f.ix.stk.n
    ints_push(f.ix.stk, ty)
    let args = ctl(f, g, f.ast.xt.d[n])
    for i in irange(0, tl_len(f.ty, args)) { ints_push(f.ix.stk, tl_at(f.ty, args, i)) }
    let to = fn_real(f, g, member_find(f, td, name_of_str(f.nm, "len")), stk_list(f, base))
    if to < 0 { return 0 - 1 }
    let c = cl_open(f, g, to, g.s.real, n)
    cl_val(f, g, c, 0, v, ty, n)
    return part(g, cl_go(f, g, c, 0 - 1), 0)
}

// Somebody calls the body of loop x with the element at place q, which it may change when `lent`: true = go on
fn go_round(mut f: Front, mut g: Low, x: int, q: int, lent: bool, d: int) -> int {
    let n = g.s.lp.node.d[x]
    let old = act_enter(g, g.s.lp.act.d[x])
    let site = g.t.site
    g.t.site = 0
    let next = round_begin(f, g, x, 0 - 1)
    let before = g.s.pmut
    g.s.pmut = b2i(lent)
    if g.dead == 0 {
        let pair = if g.s.lp.keys.n == 0 { q } else { fill_pair(f, g, n, q) }
        pat_take(f, g, f.ast.a.d[n], pair)
    }
    g.s.pmut = 0
    go(f, g, f.ast.c.d[n], 0)
    g.s.pmut = before
    round_end(f, g, x, next)
    g.t.site = site
    act_enter(g, old)
    if g.dead == 1 { return val1(g, 0 - 1) }
    let yes = val1(g, truth(g, true))
    if d < 0 { return yes }
    leave(f, g, d, yes, TY_BOOL(), n)
    return no_val()
}

// ---- break, continue, return ------------------------------------------------------------------------------------------------------
// The loop with this label, the innermost one without; -1 = there is none
fn round_find(f: Front, g: Low, label: int) -> int {
    mut i = g.s.lp.st.n - 1
    while i >= 0 {
        let x = g.s.lp.st.d[i]
        let n = g.s.lp.node.d[x]
        if g.s.lp.act.d[x] == g.s.act {
            let k = f.ast.k.d[n]
            let rec = if k == N_FOR() { f.ast.d.d[n] } else { f.ast.b.d[n] }
            if label == 0 || loop_rec(f.ast, rec, L_LABEL()) == label { return x }
        }
        i -= 1
    }
    return 0 - 1
}

fn do_break(mut f: Front, mut g: Low, n: int) {
    let x = round_find(f, g, f.ast.a.d[n])
    if x < 0 { ice(f, g, "break outside of a loop", n) ; g.dead = 1 ; return }
    let v = f.ast.b.d[n]
    let d = g.s.lp.dest.d[x]
    if d != 0 {
        let e = dest_new(g, DK_EXIT(), g.s.lp.en.d[x], g.s.lp.ac.d[x] + 1, d)
        if v != 0 { go(f, g, v, e) } else { leave(f, g, e, no_val(), TY_UNIT(), n) }
        g.dead = 1
        return
    }
    if v != 0 { go(f, g, v, 0) }
    acc_leave(f, g, g.s.lp.ac.d[x], n)
    ends_run(f, g, g.s.lp.en.d[x], n)
    scopes_free(g, g.s.lp.lev.d[x])
    edge_to(g, g.s.lp.out.d[x], no_val())
}

fn do_continue(mut f: Front, mut g: Low, n: int) {
    let x = round_find(f, g, f.ast.a.d[n])
    if x < 0 { ice(f, g, "continue outside of a loop", n) ; g.dead = 1 ; return }
    acc_leave(f, g, g.s.lp.ac2.d[x], n)
    ends_run(f, g, g.s.lp.en2.d[x], n)
    scopes_free(g, g.s.lp.lev2.d[x])
    edge_to(g, g.s.lp.next.d[x], no_val())
}

// Where the result of the present function goes, also out of loops whose totals are open
fn ret_out(mut g: Low) -> int {
    let d = g.s.ac.ret.d[g.s.act]
    let mark = g.s.ac.acc.d[g.s.act]
    return if acc_mark(g) > mark { dest_new(g, DK_EXIT(), g.s.ends.n, mark + 1, d) } else { d }
}

fn do_return(mut f: Front, mut g: Low, n: int) {
    let v = f.ast.a.d[n]
    let d = ret_out(g)
    if v != 0 { go(f, g, v, d) } else { leave_empty(f, g, d, n) }
    g.dead = 1
}

// The result of a function whose end is reached without a value: () or Ok(())
fn leave_empty(mut f: Front, mut g: Low, d: int, n: int) {
    if g.dead == 1 { return }
    let ty = g.s.ac.rty.d[g.s.act]
    if of_lang(f, ty, LANG_RESULT()) { leave_variant(f, g, d, ty, RES_OK(), no_val(), n) ; return }
    if ty != TY_UNIT() { ice(f, g, "a function ends without its result", n) }
    leave(f, g, d, no_val(), TY_UNIT(), n)
}

// ---- blocks ------------------------------------------------------------------------------------------------------------------------------
// The variables of the blocks that control leaves end, the last one first: all of g.s.ends from `level` on
fn ends_run(mut f: Front, mut g: Low, level: int, n: int) {
    mut i = g.s.ends.n
    while i > level && g.dead == 0 {
        i -= 1
        let r = g.s.ends.d[i]
        // A scope for tasks, see low_task.r
        if r < 0 { tasks_shut(g, r) ; continue }
        let p = g.s.vr.pl.d[r]
        if g.s.pl.who.d[p] >= 0 {
            mem_at(g)
            let s = mt_drop(g.t, g.s.pl.who.d[p], n)
            if mem_answers(g) { if mt_give(g.t, s) { give_back(f, g, place_read(g, p), g.s.vr.ty.d[r], region_part(g, mt_region(g.t, s))) } }
        }
    }
}

fn go_block(mut f: Front, mut g: Low, n: int, d: int) {
    let list = f.ast.a.d[n]
    let last = f.ast.b.d[n]
    let keys = g.s.lp.keys.n
    let level = g.s.ends.n
    for i in irange(0, list_len(f.ast, list)) {
        if g.dead == 0 {
            let x = list_at(f.ast, list, i)
            if i + 1 < list_len(f.ast, list) && border_bind(f, g, x, list_at(f.ast, list, i + 1), false) { continue }
            if i + 1 < list_len(f.ast, list) && fill_map(f, g, x, list_at(f.ast, list, i + 1), n, i + 1) { continue }
            st(f, g, x)
        }
    }
    if g.dead == 0 {
        if last != 0 && d != 0 && ty_of(f, g, n) != TY_UNIT() {
            go(f, g, last, if g.s.ends.n > level { dest_new(g, DK_EXIT(), level, 0, d) } else { d })
        } else {
            if last != 0 { go(f, g, last, 0) }
            ends_run(f, g, level, n)
            // They have ended; whoever takes the value would end them again
            g.s.ends.n = level
            if d != 0 { leave(f, g, d, no_val(), TY_UNIT(), n) }
        }
    }
    g.s.ends.n = level
    g.s.lp.keys.n = keys
}
