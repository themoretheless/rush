// par for: rounds on several threads. Language: spec 5.2; memory: docs/flow.md, "Body of a parallel loop"; runtime: rt_par_regions in docs/runtime.md.
//
// The loop without `par` has the same result, so a loop goes to other threads only when its text shows that no two rounds touch the same place
// (par_fits); every other loop runs on the thread that is there. The body becomes a function piece(env, from, to) for the rounds [from, to), with a
// record of the variables around it (low_env.r).
//
// No thread may take memory from a region of the function that waits. So the rounds are divided into at most PAR_UNITS units, and each unit has a
// row of region records in the frame of that function: record 0 stands in for the region of the task (rt_region_use), one more for every variable
// whose region the answers of the memory analysis name inside of the body. Behind the loop they are joined to the real ones in the order of the
// rounds. When a round fails the runtime ends them.
//
// Totals of integers begin with 0 in every unit; what the units leave is added with 128 bits behind the loop, where one test sees whether it fits.
//
// Totals of floats have the bits of the loop without par (spec 6.1, docs/lanes.md 1). More than 16384 rounds, 32768 light ones (PM_BLOCKS): a unit is made of whole blocks of
// 16384, each leaves the number that its 32 lanes make together, and the numbers go through sum$ as they do in the plain loop. Fewer rounds, but heavy
// ones (PM_ROUNDS): every round leaves its value, a single product its two factors, and the rule goes over these. Few light rounds are not worth it.
//
// Not on threads yet: the greatest and its place, push to an outer list, printing, elements whose number is not the variable of the loop itself.

fn PAR_UNITS() -> int { return 128 }

// Fields of the record in front of the variables: the row of regions, rounds of a unit, the first number of the loop; then for every further range of
// `for (y, x) in (a..b, c..d)` its two ends
fn PF_ROW() -> int { return 0 }
fn PF_GRAIN() -> int { return 1 }
fn PF_FIRST() -> int { return 2 }
fn PF_SUMS() -> int { return 3 }        // the totals of the units: 16 bytes for each, a number of 128 bits
fn PF_VALS() -> int { return 4 }        // totals of floats: 16 bytes for each block or round and total, see PM_*
fn PF_MORE() -> int { return 5 }
fn PAR_RUN() -> int { return 0 - 1 }    // par_dims: the loop goes through the elements of a list, run or array
fn PAR_WHOLE() -> int { return 0 - 2 }  // tasks.own: `for x in mut xs`, each round has its element and nobody names xs
fn PAR_APART() -> int { return 0 - 7 }   // any element: the proofs show that no other round uses it (apart_proved)

// The ranges of loop n, 0 = it goes through something else
fn par_dims(f: Front, n: int) -> int {
    let e = f.ast.b.d[n]
    if f.ast.k.d[e] == N_RANGE() && f.ast.cv.d[e] == 0 { return b2i(par_range(f, e)) }
    if par_seq(f, e) { return PAR_RUN() }
    if f.ast.k.d[e] != N_TUPLE() || f.ast.rf.d[n] != 0 { return 0 }
    let list = f.ast.a.d[e]
    for i in irange(0, list_len(f.ast, list)) { let r = list_at(f.ast, list, i) ; if f.ast.k.d[r] != N_RANGE() || f.ast.cv.d[r] != 0 || !par_range(f, r) { return 0 } }
    return list_len(f.ast, list)
}
// A variable that is a list, run or array, or a part of one, also behind mut: every piece finds it again in its record
fn par_seq(f: Front, e0: int) -> bool {
    let places = f.ast.k.d[e0] == N_MUT()
    let e = if places { f.ast.a.d[e0] } else { e0 }
    // A list may be seen as a run
    let see = f.ast.cv.d[e0] & 4294967295
    let inner = f.ast.cv.d[e] & 4294967295
    if see != 0 && see != CV_FREEZE() || inner != 0 && inner != CV_FREEZE() { return false }
    mut x = e
    while f.ast.k.d[x] == N_FIELD() && !places && f.ast.a.d[x] != 0 && rk(f.ast.rf.d[x]) == RK_FIELD() { x = f.ast.a.d[x] }
    return f.ast.k.d[x] == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL()
}
// a..=b with a b that is no number in the text: only the loop itself counts right up to the greatest number
fn par_range(f: Front, e: int) -> bool {
    let b = f.ast.b.d[e]
    if b == 0 || f.ast.c.d[e] != 1 { return b != 0 }
    return f.ast.k.d[b] == N_INT() && f.ast.b.d[b] == 0 && f.ast.a.d[b] != MAX64()
}
// The variable that counts the first range, -1 = there is none
fn par_index(f: Front, n: int, dims: int) -> int {
    mut p = f.ast.a.d[n]
    if dims > 1 {
        if f.ast.k.d[p] != P_TUPLE() { return 0 - 1 }
        p = list_at(f.ast, f.ast.a.d[p], 0)
    }
    if f.ast.k.d[p] != P_BIND() || f.ast.b.d[p] != 0 || f.ast.c.d[p] != 0 || rk(f.ast.rf.d[p]) != RK_LOCAL() { return 0 - 1 }
    return rnum(f.ast.rf.d[p])
}
fn par_inner(f: Front, n: int, v: int) -> bool {
    let at = f.ast.at.d[f.lo.node.d[v]]
    return at >= f.ast.at.d[n] && at < f.ast.to.d[n]
}

fn PM_ROUNDS() -> int { return 16 }     // added to ENV_PAR in the kind of the record
fn PM_BLOCKS() -> int { return 32 }
fn PM_ROWS() -> int { return 64 }       // non-allocating implicit matrix rows
fn PAR_BLOCK() -> int { return 16384 }
fn PAR_LIGHT() -> int { return 32768 }  // up to here a loop of light rounds is faster on one thread: 17,000 additions of f32 take 0.6 microseconds there, 1.6 on four

// ---- may the rounds run at the same time? ------------------------------------------------------------------------------------------------------
// Fills tasks.own with the variables around the loop whose elements the rounds write: each round only those with its own number
fn par_fits(mut f: Front, mut g: Low, n: int, dims: int) -> bool {
    g.s.ext.tasks.own.n = 0
    mut i = 0 - 1
    if dims == PAR_RUN() {
        let e = f.ast.b.d[n]
        let ty = ty_under(f, g, e)
        if f.ty.kind.d[ty] == K_ARR() { return false }
        if f.ty.kind.d[ty] != K_RUN() && f.ty.kind.d[ty] != K_MRUN() && !of_lang(f, ty, LANG_LIST()) { return false }
        if f.ast.k.d[e] == N_MUT() { ints_push(g.s.ext.tasks.own, rnum(f.ast.rf.d[f.ast.a.d[e]])) ; ints_push(g.s.ext.tasks.own, PAR_WHOLE()) }
    } else {
        i = par_index(f, n, dims)
        if i < 0 { return false }
    }
    if !par_totals(f, g, n) || loop_rec(f.ast, f.ast.d.d[n], L_INV()) != 0 { return false }
    let w = g.s.fa.w.n
    ints_push(g.s.fa.w, f.ast.c.d[n])
    mut good = true
    while g.s.fa.w.n > w && good {
        let x = ints_pop(g.s.fa.w)
        good = par_node(f, g, n, x, i)
        if good && f.ast.k.d[x] > N_UNIT() && f.ast.k.d[x] != N_NAME() { kids(f.ast, g.s.fa.w, x) }
    }
    // What is written is used in no other way
    if good {
        g.s.fa.w.n = w
        ints_push(g.s.fa.w, f.ast.c.d[n])
        while g.s.fa.w.n > w && good {
            let y = ints_pop(g.s.fa.w)
            let k = f.ast.k.d[y]
            if k == N_NAME() { if rk(f.ast.rf.d[y]) == RK_LOCAL() { good = !par_owned(g, rnum(f.ast.rf.d[y])) || apart_proved(f, n, rnum(f.ast.rf.d[y])) } }
            else if k == N_INDEX() && par_element(f, g, y, i) {
                let list = f.ast.b.d[y]
                for j in irange(0, list_len(f.ast, list)) { ints_push(g.s.fa.w, list_at(f.ast, list, j)) }
            } else if k > N_UNIT() { kids(f.ast, g.s.fa.w, y) }
        }
    }
    g.s.fa.w.n = w
    return good && par_seen(f, g, n)
}
fn par_owned(g: Low, v: int) -> bool {
    for i in irange(0, g.s.ext.tasks.own.n / 2) { if g.s.ext.tasks.own.d[2 * i] == v { return true } }
    return false
}
// Is x the element of a written variable that belongs to the round?
fn par_element(f: Front, g: Low, x: int, i: int) -> bool {
    let o = f.ast.a.d[x]
    if f.ast.k.d[o] != N_NAME() || rk(f.ast.rf.d[o]) != RK_LOCAL() { return false }
    let v = rnum(f.ast.rf.d[o])
    for j in irange(0, g.s.ext.tasks.own.n / 2) { if g.s.ext.tasks.own.d[2 * j] == v { let at = g.s.ext.tasks.own.d[2 * j + 1] ; return at == PAR_APART() || par_which(f, x, i) == at } }
    return false
}
// Which index of x is the variable i itself, -1 = none
fn par_which(f: Front, x: int, i: int) -> int {
    let list = f.ast.b.d[x]
    for j in irange(0, list_len(f.ast, list)) {
        mut e = list_at(f.ast, list, j)
        if f.ast.k.d[e] == N_ARG() { e = f.ast.a.d[e] }
        if f.ast.k.d[e] == N_NAME() && f.ast.cv.d[e] == 0 { if rk(f.ast.rf.d[e]) == RK_LOCAL() && rnum(f.ast.rf.d[e]) == i { return j } }
    }
    return 0 - 1
}

fn par_node(mut f: Front, mut g: Low, n: int, x: int, i: int) -> bool {
    let k = f.ast.k.d[x]
    if k == N_ASSIGN() || k == N_MUT() { return par_writes(f, g, n, f.ast.a.d[x], i) }
    if k == N_SPAWN() || k == N_SCOPE() || k == N_TLET() || k == N_OLD() || k == N_RETURN() || k == N_REDUCE() { return false }
    if k == N_FOR() || k == N_WHILE() || k == N_LOOP() { if loop_rec(f.ast, if k == N_LOOP() { f.ast.b.d[x] } else if k == N_WHILE() { f.ast.b.d[x] } else { f.ast.d.d[x] }, L_PAR()) == 2 { return false } }
    // The text of a value of the program is made by its own function, which may do anything
    if k == N_FMT() { let into = ty_of(f, g, f.ast.a.d[x]) ; if f.ty.kind.d[into] == K_NOM() { return of_lang(f, into, LANG_STRING()) } }
    let rf = f.ast.rf.d[x]
    if k == N_CALL() && rk(rf) == RK_CALLVAL() { return false }
    if rk(rf) == RK_METHOD() || rk(rf) == RK_DECL() && k == N_CALL() {
        let d0 = rnum(rf)
        if f.de.kind.d[d0] != D_FN() { return true }
        let d = fn_real(f, g, d0, ctl(f, g, f.ast.xt.d[x]))
        if d > 0 { if (info(f, d, I_EFFECTS()) & ~EF_SHARED()) != 0 { return false } }
        if rk(rf) == RK_METHOD() && self_mut(f, d0) { return par_writes(f, g, n, if k == N_CALL() { f.ast.a.d[callee(f, x)] } else { f.ast.a.d[x] }, i) }
    }
    return true
}
// Place p changes: it lies in a variable of the round, or in the element of the round
fn par_writes(mut f: Front, mut g: Low, n: int, p: int, i: int) -> bool {
    mut x = p
    mut last = 0
    mut steps = 0
    while steps < 1000 {
        steps += 1
        let k = f.ast.k.d[x]
        if k == N_NAME() {
            if rk(f.ast.rf.d[x]) != RK_LOCAL() { return false }
            let v = rnum(f.ast.rf.d[x])
            if par_inner(f, n, v) { return true }
            // The element has to be the first step behind the variable
            if last == 0 { return x == p && par_is_total(f, g, n, v) }
            if f.ast.a.d[last] != x { return false }
            return par_own(f, g, v, x, if apart_proved(f, n, v) { PAR_APART() } else { par_which(f, last, i) })
        }
        if k == N_FIELD() || k == N_TUPAT() || k == N_MUT() || k == N_ARG() { x = f.ast.a.d[x] }
        else if k == N_INDEX() && rk(f.ast.rf.d[x]) != RK_METHOD() { last = x ; x = f.ast.a.d[x] }
        else if k == N_TUPLE() {
            let list = f.ast.a.d[x]
            for j in irange(0, list_len(f.ast, list)) { if !par_writes(f, g, n, list_at(f.ast, list, j), i) { return false } }
            return true
        } else { return false }
    }
    return false
}
// Variable v (node x) is written at the elements whose index number `at` is that of the round
fn par_own(mut f: Front, mut g: Low, v: int, x: int, at: int) -> bool {
    if at < 0 && at != PAR_APART() { return false }
    for j in irange(0, g.s.ext.tasks.own.n / 2) { if g.s.ext.tasks.own.d[2 * j] == v { return g.s.ext.tasks.own.d[2 * j + 1] == at } }
    mut ty = ty_of(f, g, x)
    if f.ty.kind.d[ty] == K_MUT() { ty = ty_head(f.ty, f.ty.a.d[ty]) }
    // Their elements stand behind an address; an array is reached through its own
    if !of_lang(f, ty, LANG_LIST()) && f.ty.kind.d[ty] != K_MRUN() && !is_tensor(f, ty) {
        if f.ty.kind.d[ty] != K_ARR() || row_of_mem(f, g, ty) != 1 { return false }
        if g.s.pl.k.d[g.s.vr.pl.d[var_row(f, g, v)]] != PW_MEM() { return false }
    }
    ints_push(g.s.ext.tasks.own, v)
    ints_push(g.s.ext.tasks.own, at)
    return true
}
// The variables around it can stand in a record: all have a value, none is known only while compiling
fn par_seen(mut f: Front, mut g: Low, n: int) -> bool {
    let w = g.w.n
    outer_vars(f, g, n, OV_WORK())
    mut good = true
    for i in irange(w, g.w.n) {
        let r = var_row(f, g, g.w.d[i])
        let p = g.s.vr.pl.d[r]
        if p < 0 { good = false } else {
            let rw = g.s.pl.row.d[p]
            if (g.l.r.bits.d[rw] & LB_CT()) != 0 { good = false } else { for j in irange(0, lay_parts(g, rw)) { if env_known(g, p, j) < 0 - 1 { good = false } } }
        }
    }
    g.w.n = w
    return good
}

// xs of `for x in mut xs`, -1 = the loop goes through something else
fn par_head(f: Front, n: int) -> int {
    let e = f.ast.b.d[n]
    if f.ast.k.d[e] != N_MUT() { return 0 - 1 }
    let x = f.ast.a.d[e]
    return if f.ast.k.d[x] == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL() { rnum(f.ast.rf.d[x]) } else { 0 - 1 }
}
fn par_is_total(mut f: Front, mut g: Low, n: int, v: int) -> bool {
    let at = sums_of(f, g, n)
    for i in irange(0, g.s.ext.sums.rows.d[at]) { if g.s.ext.sums.rows.d[at + 1 + i * SR_SIZE() + AC_LOCAL()] == v { return true } }
    return false
}
// Is everything outside that the rounds change as a whole a total? tasks.sums = their number, tasks.floats = those of floats
fn par_totals(mut f: Front, mut g: Low, n: int) -> bool {
    g.s.ext.tasks.sums = 0
    g.s.ext.tasks.floats = 0
    let list = assigned_list(g, n)
    if list == 0 { return true }
    let at = sums_of(f, g, n)
    let count = g.s.ext.sums.rows.d[at]
    for i in irange(0, count) {
        let r = at + 1 + i * SR_SIZE()
        let p = g.s.ext.sums.rows.d[r + AC_PLACE()]
        let op = g.s.ext.sums.rows.d[r + AC_OP()]
        if f.ast.k.d[p] != N_NAME() { return false }
        if op != OP_ADD() && op != OP_MUL() {
            let v2 = var_row(f, g, g.s.ext.sums.rows.d[r + AC_LOCAL()])
            if g.s.ext.tasks.wide == 0 || !total_other(op, g.s.vr.ty.d[v2]) { return false }
            if g.s.vr.pl.d[v2] < 0 || sum_shared(f, g, v2) { return false }
            continue
        }
        let v = var_row(f, g, g.s.ext.sums.rows.d[r + AC_LOCAL()])
        if g.s.vr.pl.d[v] < 0 { return false }
        let ty = g.s.vr.ty.d[v]
        if ty == TY_F32() || ty == TY_F64() {
            if g.s.ext.sums.rows.d[r + AC_ORDER()] != 0 { return false }
            g.s.ext.tasks.floats += 1
        } else if !is_int_ty(ty) || op != OP_ADD() { return false }
        // A loop around it adds up the same variable
        if sum_find(f, g, v, p) >= 0 || sum_shared(f, g, v) { return false }
    }
    for j in irange(0, g.s.fa.pool.d[list]) {
        // Its elements are changed, not the list itself
        mut found = g.s.fa.pool.d[list + 1 + j] == par_head(f, n)
        for k in irange(0, count) { if g.s.ext.sums.rows.d[at + 1 + k * SR_SIZE() + AC_LOCAL()] == g.s.fa.pool.d[list + 1 + j] { found = true } }
        if !found { return false }
    }
    g.s.ext.tasks.sums = count
    return true
}

// ---- the loop ------------------------------------------------------------------------------------------------------------------------------------------
// Loop n on several threads: false = it has to run here
fn par_loop(mut f: Front, mut g: Low, n: int) -> bool { return loop_rec(f.ast, f.ast.d.d[n], L_PAR()) == 1 && par_go(f, g, n) }
fn par_go(mut f: Front, mut g: Low, n: int) -> bool {
    if g.dead == 1 || g.s.ext.tasks.inside == 1 || g.s.ext.consts.run != 0 { return false }
    let dims = par_dims(f, n)
    if dims == 0 { return false }
    if !par_fits(f, g, n, dims) { return false }
    if g.s.ext.tasks.floats > 0 && dims > 1 { return false }
    let w = g.s.w2.n
    let e = f.ast.b.d[n]
    if dims == PAR_RUN() {
        ints_push(g.s.w2, num(g, 0))
        ints_push(g.s.w2, real(g, part(g, par_elems(f, g, n), 1)))
    }
    for i in irange(0, dims) {
        let v = range_ends(f, g, if dims == 1 { e } else { list_at(f.ast, f.ast.a.d[e], i) })
        ints_push(g.s.w2, real(g, part(g, v, 0)))
        ints_push(g.s.w2, real(g, part(g, v, 1)))
    }
    if g.dead == 0 { if g.s.ext.tasks.floats == 0 { par_start(f, g, n, w, dims, 0) } else { par_floats(f, g, n, w, dims) } }
    g.s.w2.n = w
    return true
}
// A loop with totals of floats: which way depends on the number of rounds
fn par_floats(mut f: Front, mut g: Low, n: int, w: int, dims: int) {
    let rounds = iop(g, O_SUB(), T_I64(), g.s.w2.d[w + 1], g.s.w2.d[w])
    let heavy = light(f, g, f.ast.c.d[n], 80, 0) < 0
    let all = join_open(g, 0)
    let big = join_open(g, 0)
    let few = join_open(g, 0)
    edge_pair(g, icmp(g, C_GT(), T_I64(), rounds, num(g, if heavy { PAR_BLOCK() } else { PAR_LIGHT() })), big, few)
    join_close(g, big)
    if g.dead == 0 { par_start(f, g, n, w, dims, PM_BLOCKS()) }
    edge_to(g, all, no_val())
    join_close(g, few)
    if g.dead == 0 {
        if heavy { par_start(f, g, n, w, dims, PM_ROUNDS()) }
        else if dims == PAR_RUN() { for_run(f, g, n, ty_under(f, g, f.ast.b.d[n])) }
        else { for_count(f, g, n, val2(g, g.s.w2.d[w], g.s.w2.d[w + 1]), 0) }
    }
    edge_to(g, all, no_val())
    join_close(g, all)
}
// The elements of the sequence of loop n as a run
fn par_elems(mut f: Front, mut g: Low, n: int) -> int {
    let e = f.ast.b.d[n]
    let ty = ty_under(f, g, e)
    let places = f.ast.k.d[e] == N_MUT()
    let q = if places && f.ast.cv.d[e] == 0 { pl_through(f, g, pl(f, g, f.ast.a.d[e])) } else { place_val(g, ex(f, g, e), row(f, g, ty), ty) }
    let v = run_seen(f, g, q)
    return if places { run_excl(g, v, e) } else { v }
}
// The value of grain: or threads:, else `other`
fn par_arg(mut f: Front, mut g: Low, n: int, what: str, other: int) -> int {
    let list = loop_rec(f.ast, f.ast.d.d[n], L_ARGS())
    if list == 0 { return num(g, other) }
    let name = name_of_str(f.nm, what)
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        if f.ast.b.d[a] == name { return real(g, part(g, ex(f, g, f.ast.a.d[a]), 0)) }
    }
    return num(g, other)
}
fn par_more(mut g: Low, a: int, b: int) -> int { return choose(g, icmp(g, C_GT(), T_I64(), a, b), a, b) }

// how: 0, PM_ROUNDS, PM_BLOCKS or PM_ROWS
fn par_start(mut f: Front, mut g: Low, n: int, w: int, dims: int, how: int) {
    let from = g.s.w2.d[w]
    let rounds = par_more(g, iop(g, O_SUB(), T_I64(), g.s.w2.d[w + 1], from), num(g, 0))
    let asked = par_arg(f, g, n, "grain", 1)
    let threads = par_arg(f, g, n, "threads", 0)
    if g.dead == 1 { return }
    // At most PAR_UNITS units
    let grain = par_more(g, asked, iop(g, O_SHR(), T_I64(), iop(g, O_ADD(), T_I64(), rounds, num(g, PAR_UNITS() - 1)), num(g, ctz64(PAR_UNITS()))))
    mut unit = par_more(g, grain, num(g, 1))
    if how == PM_BLOCKS() { unit = iop(g, O_SHL(), T_I64(), iop(g, O_SHR(), T_I64(), iop(g, O_ADD(), T_I64(), unit, num(g, PAR_BLOCK() - 1)), num(g, 14)), num(g, 14)) }
    let units = iop(g, O_UDIV(), T_I64(), iop(g, O_ADD(), T_I64(), rounds, iop(g, O_SUB(), T_I64(), unit, num(g, 1))), unit)
    g.s.ext.tasks.more = max2(2 * dims - 2, 0)
    let sums = g.s.ext.tasks.sums
    let e = env_new(f, g, n, ENV_LEND() + ENV_PAR() + how)
    let two = f.ix.stk.n
    ints_push(f.ix.stk, TY_INT())
    ints_push(f.ix.stk, TY_INT())
    g.s.ext.env.fty.d[e] = ty_make(f.ty, K_FN(), stk_list(f, two), TY_UNIT())
    let x = inst_of(f, g, g.s.ext.env.d.d[e], e, IK_BODY())
    let k = par_stands(g, x, e)
    let base = slot_new(g, max2(env_size(f, g, e), 8), 16)
    env_fill(f, g, e, base, 0 - 1, n)
    if how == PM_ROWS() {
        // implicit_rows admits only bounded arithmetic and disjoint slices.
        // A piece needs no private regions or partial totals.
        env_trace(f, g, e, x, 0 - 1, 0, n)
        let at = g.m.pool.n
        ints_push(g.m.spawns, g.s.ist.name.d[x])
        ints_push(g.m.pool, inst_addr(g, x))
        ints_push(g.m.pool, base)
        ints_push(g.m.pool, real(g, rounds))
        ints_push(g.m.pool, real(g, unit))
        g.m.pos = n
        emit(g.m, O_CALLX(), T_NONE(), at, 4, 0 - 1, name_of_str(g.m.names, "rt_par"), 0)
        return
    }
    let row1 = slot_new(g, PAR_UNITS() * k * REGION_SIZE(), 16)
    let count = iop(g, O_MUL(), T_I64(), units, num(g, k))
    emit(g.m, O_MFILL(), T_NONE(), row1, num(g, 0), real(g, iop(g, O_MUL(), T_I64(), count, num(g, REGION_SIZE()))), 0, 0)
    par_field(f, g, e, base, PF_ROW(), row1)
    par_field(f, g, e, base, PF_GRAIN(), unit)
    let totals = if sums > 0 { slot_new(g, PAR_UNITS() * sums * 16, 16) } else { row1 }
    if sums > 0 { emit(g.m, O_MFILL(), T_NONE(), totals, num(g, 0), real(g, iop(g, O_MUL(), T_I64(), units, num(g, sums * 16))), 0, 0) }
    par_field(f, g, e, base, PF_SUMS(), totals)
    par_field(f, g, e, base, PF_FIRST(), from)
    // A region of their own for the values of blocks or rounds: a failure ends it with the frame
    let area = if how != 0 { slot_new(g, REGION_SIZE(), 16) } else { row1 }
    let many = if how == PM_BLOCKS() { iop(g, O_SHR(), T_I64(), iop(g, O_ADD(), T_I64(), rounds, num(g, PAR_BLOCK() - 1)), num(g, 14)) } else { rounds }
    mut vals = row1
    if how != 0 {
        emit(g.m, O_MFILL(), T_NONE(), area, num(g, 0), num(g, REGION_SIZE()), 0, 0)
        vals = real(g, mem_alloc(f, g, area, iop(g, O_MUL(), T_I64(), many, num(g, 16 * sums))))
    }
    par_field(f, g, e, base, PF_VALS(), vals)
    for i in irange(0, max2(2 * dims - 2, 0)) { par_field(f, g, e, base, PF_MORE() + i, g.s.w2.d[w + 2 + i]) }
    let point = env_trace(f, g, e, x, 0 - 1, 0, n)
    // The regions that take over, in front of the loop over the units
    let homes = g.w.n
    ints_push(g.w, region_task(g))
    if k > 1 {
        for i in irange(0, g.s.ext.env.vn.d[e]) {
            if mt_wants_r(g.t, x, i) {
                let p = g.s.vr.pl.d[g.s.ext.env.src.d[g.s.ext.env.vs.d[e] + i]]
                ints_push(g.w, region_place(g, if mem_answers(g) { mt_region(g.t, point + i) } else { MR_TASK() }, p))
            }
        }
    }
    // What earlier loops have replaced serves this one
    for j in irange(1, k) {
        let to = ints_push(g.m.pool, real(g, g.w.d[homes + j]))
        ints_push(g.m.pool, real(g, iop(g, O_ADD(), T_I64(), row1, num(g, j * REGION_SIZE()))))
        ints_push(g.m.pool, real(g, units))
        ints_push(g.m.pool, num(g, k * REGION_SIZE()))
        emit(g.m, O_CALLX(), T_NONE(), to, 4, 0 - 1, name_of_str(g.m.names, "rt_region_deal"), 0)
    }
    let at = g.m.pool.n
    ints_push(g.m.spawns, g.s.ist.name.d[x])
    ints_push(g.m.pool, inst_addr(g, x))
    ints_push(g.m.pool, base)
    ints_push(g.m.pool, real(g, rounds))
    // A loop with par(gpu) counts subnormal numbers as zero wherever it runs
    ints_push(g.m.pool, if loop_rec(f.ast, f.ast.d.d[n], L_PAR()) == 2 { iop(g, O_ADD(), T_I64(), unit, num(g, 1 << 62)) } else { real(g, unit) })
    ints_push(g.m.pool, real(g, threads))
    ints_push(g.m.pool, row1)
    ints_push(g.m.pool, real(g, count))
    g.m.pos = n
    emit(g.m, O_CALLX(), T_NONE(), at, 7, 0 - 1, name_of_str(g.m.names, "rt_par_regions"), 0)
    let c = count_open(g, num(g, 0), units, g.w.n)
    let u = iop(g, O_ADD(), T_I64(), row1, iop(g, O_MUL(), T_I64(), count_at(g, c), num(g, k * REGION_SIZE())))
    for j in irange(0, k) { par_join(g, g.w.d[homes + j], iop(g, O_ADD(), T_I64(), u, num(g, j * REGION_SIZE()))) }
    count_close(g, c)
    g.w.n = homes
    for t in irange(0, sums) {
        if par_is_float(f, g, n, t) { par_fold(f, g, n, t, iop(g, O_ADD(), T_I64(), vals, num(g, 16 * t)), many, how) }
        else { par_total(f, g, n, t, iop(g, O_ADD(), T_I64(), totals, num(g, 16 * t)), units, sums * 16) }
    }
    if how != 0 { rt_call1(g, "rt_region_free", area) }
}
fn par_is_float(mut f: Front, mut g: Low, n: int, t: int) -> bool {
    let sn = sums_of(f, g, n)
    let vr = var_row(f, g, g.s.ext.sums.rows.d[sn + 1 + t * SR_SIZE() + AC_LOCAL()])
    let ty = g.s.vr.ty.d[vr]
    return ty == TY_F32() || ty == TY_F64()
}
// Total number t, floats: the `many` numbers of its blocks or rounds from address `at` on, one every 16 bytes times the totals of the loop
fn par_fold(mut f: Front, mut g: Low, n: int, t: int, at: int, many: int, how: int) {
    if g.dead == 1 { return }
    let r = sums_of(f, g, n) + 1 + t * SR_SIZE()
    let sn = sums_of(f, g, n)
    let step = g.s.ext.sums.rows.d[sn] * 16
    let p = g.s.ext.sums.rows.d[r + AC_PLACE()]
    let stmt = g.s.ext.sums.rows.d[r + AC_SIZE()]
    let op = g.s.ext.sums.rows.d[r + AC_OP()]
    let q = target(f, g, p)
    let ty = g.s.pl.ty.d[q]
    let rt = num_rty(ty)
    let fm = num_fmt(ty)
    g.m.pos = stmt
    let old = real(g, part(g, place_get(f, g, q, p), 0))
    mut v = old
    if how == PM_BLOCKS() {
        let heap = slot_new(g, 132 * fmt_size(fm), 16)
        let c = cur_new(g, 1)
        cur_set(g, c, neutral(g, op, ty))
        let w = g.w.n
        ints_push(g.w, c)
        let k = count_open(g, num(g, 0), many, w)
        let x = put_load(g, rt, real(g, iop(g, O_ADD(), T_I64(), at, iop(g, O_MUL(), T_I64(), count_at(g, k), num(g, step)))), 0 - 1, 0, fm)
        cur_set(g, c, blocks_call(f, g, op, ty, heap, many, count_at(g, k), x))
        count_close(g, k)
        g.w.n = w
        v = one_more(g, op, ty, old, g.cur.d[c], 0 - 1, false, false)
    } else { v = par_rule(f, g, n, r, old, at, many) }
    if g.dead == 0 { assign_to(f, g, target(f, g, p), val1(g, v), ty, stmt) }
    g.m.pos = n
}
// The rule of docs/lanes.md for the values of the rounds; r = row of the total in the table of its loop
fn par_rule(mut f: Front, mut g: Low, n: int, r: int, old: int, at: int, many: int) -> int {
    let stmt = g.s.ext.sums.rows.d[r + AC_SIZE()]
    let sn = sums_of(f, g, n)
    let step = g.s.ext.sums.rows.d[sn] * 16
    let ty = g.s.vr.ty.d[var_row(f, g, g.s.ext.sums.rows.d[r + AC_LOCAL()])]
    let op = g.s.ext.sums.rows.d[r + AC_OP()]
    let fm = num_fmt(ty)
    let s = g.s.ext.sums.on.n
    for i in irange(0, SU_SIZE()) { ints_push(g.s.ext.sums.on, 0) }
    su_set(g, s, SU_ACT(), g.s.act)
    su_set(g, s, SU_ROW(), 0 - 1)
    su_set(g, s, SU_STMT(), stmt)
    su_set(g, s, SU_OP(), op)
    su_set(g, s, SU_TY(), ty)
    su_set(g, s, SU_ONE(), stmt)
    su_set(g, s, SU_COUNT(), many)
    su_set(g, s, SU_UP(), 0 - 1)
    su_set(g, s, SU_OLD(), old)
    su_set(g, s, SU_TERM(), 0 - 1)
    su_set(g, s, SU_SLOT(), 0 - 1)
    su_set(g, s, SU_HEAP(), 0 - 1)
    mut chain = false
    if is_kst(g, many) { chain = cval(g, many) < 16 }
    su_set(g, s, SU_FORM(), if chain { SF_ORDER() } else { SF_LANES() })
    let w = g.w.n
    if chain {
        let c = cur_new(g, 1)
        cur_set(g, c, old)
        su_set(g, s, SU_CELL(), c)
        ints_push(g.w, c)
    } else { lanes_open(g, s) }
    let k = count_open(g, num(g, 0), many, w)
    let i = count_at(g, k)
    if !chain { lanes_round(f, g, s, i) }
    let from = real(g, iop(g, O_ADD(), T_I64(), at, iop(g, O_MUL(), T_I64(), i, num(g, step))))
    let two = par_product(f, g, r, ty)
    let x = put_load(g, num_rty(ty), from, 0 - 1, 0, fm)
    sum_put(g, s, x, if two { put_load(g, num_rty(ty), from, 0 - 1, 8, fm) } else { 0 - 1 }, two, false)
    count_close(g, k)
    g.w.n = w
    let v = if chain { g.cur.d[su(g, s, SU_CELL())] } else { lanes_close(f, g, s) }
    slots_back(g, s)
    g.s.ext.sums.on.n = s
    return v
}
// Is what a round adds one product, which is rounded together with the sum?
fn par_product(mut f: Front, mut g: Low, r: int, ty: int) -> bool {
    let one = g.s.ext.sums.rows.d[r + AC_ONE()]
    if one == 0 || g.s.ext.sums.rows.d[r + AC_OP()] == OP_MUL() || f.ast.k.d[one] != N_ASSIGN() { return false }
    let v = f.ast.c.d[one]
    return ty_after(f, g, v) == ty && is_product(f, g, v)
}
// Inside of a piece: the place where accumulator s leaves the value of round k of this call, or of the block that runs (k = -1)
fn par_value_at(mut g: Low, s: int, k: int) -> int {
    let many = g.s.ext.tasks.sums
    let at = if k < 0 { g.s.ext.tasks.vals } else { iop(g, O_ADD(), T_I64(), g.s.ext.tasks.vals, iop(g, O_MUL(), T_I64(), k, num(g, 16 * many))) }
    return real(g, iop(g, O_ADD(), T_I64(), at, num(g, 16 * ((s - g.s.ext.tasks.base) / SU_SIZE()))))
}
// A round begins: what adds nothing stands there in case it adds nothing
fn par_round_open(mut g: Low, s: int, k: int) {
    let at = par_value_at(g, s, k)
    let ty = su(g, s, SU_TY())
    su_set(g, s, SU_LANE(), at)
    put_store(g, at, 0 - 1, 0, num_fmt(ty), neutral(g, su(g, s, SU_OP()), ty))
    if su(g, s, SU_OP()) != OP_MUL() { put_store(g, at, 0 - 1, 8, num_fmt(ty), neutral(g, OP_MUL(), ty)) }
}
fn par_round_put(mut g: Low, s: int, x0: int, y: int, two: bool, minus: bool) {
    let ty = su(g, s, SU_TY())
    let at = su(g, s, SU_LANE())
    let x = real(g, x0)
    put_store(g, at, 0 - 1, 0, num_fmt(ty), if minus { put1(g, O_FNEG(), num_rty(ty), x) } else { x })
    if two { put_store(g, at, 0 - 1, 8, num_fmt(ty), real(g, y)) }
}
// Total number t of loop n: the numbers of the units, from address `at` on in steps of `step`, and what the variable held before
fn par_total(mut f: Front, mut g: Low, n: int, t: int, at: int, units: int, step: int) {
    if g.dead == 1 { return }
    let r = sums_of(f, g, n) + 1 + t * SR_SIZE()
    let p = g.s.ext.sums.rows.d[r + AC_PLACE()]
    let stmt = g.s.ext.sums.rows.d[r + AC_SIZE()]
    let q = target(f, g, p)
    let ty = g.s.pl.ty.d[q]
    g.m.pos = stmt
    let old = widen(g, ty, real(g, part(g, place_get(f, g, q, p), 0)))
    let c = cur_new(g, 2)
    cur_set(g, c, old)
    cur_set(g, c + 1, if ty == TY_U64() { num(g, 0) } else { iop(g, O_SAR(), T_I64(), old, num(g, 63)) })
    let w = g.w.n
    ints_push(g.w, c)
    ints_push(g.w, c + 1)
    let k = count_open(g, num(g, 0), units, w)
    let x = real(g, iop(g, O_ADD(), T_I64(), at, iop(g, O_MUL(), T_I64(), count_at(g, k), num(g, step))))
    let lo = real(g, put_load(g, T_I64(), x, 0 - 1, 0, M_I64()))
    let hi = real(g, put_load(g, T_I64(), x, 0 - 1, 8, M_I64()))
    let low = iop(g, O_ADD(), T_I64(), g.cur.d[c], lo)
    let carry = iun(g, O_ZEXT(), T_I64(), icmp(g, C_ULT(), T_I64(), low, lo))
    cur_set(g, c + 1, iop(g, O_ADD(), T_I64(), iop(g, O_ADD(), T_I64(), g.cur.d[c + 1], hi), carry))
    cur_set(g, c, low)
    count_close(g, k)
    g.w.n = w
    let a = g.cur.d[c]
    if chk_wanted(f, g, stmt, K_ADD()) {
        let site = site_at(f, g, K_ADD(), stmt)
        must(g, icmp(g, C_EQ(), T_I64(), g.cur.d[c + 1], if ty == TY_U64() { num(g, 0) } else { iop(g, O_SAR(), T_I64(), a, num(g, 63)) }), site)
        let fits = if ty == TY_U64() { a } else { fit_or_stop(g, ty, a, site) }
        if g.dead == 0 { assign_to(f, g, target(f, g, p), val1(g, fits), ty, stmt) }
    } else { assign_to(f, g, target(f, g, p), val1(g, wrap_to(g, ty, a)), ty, stmt) }
    g.m.pos = n
}
// Inside of a piece: total number t of the loop of all pieces leaves its number, exact, in the row of the unit
fn par_leave(mut g: Low, t0: int, lo: int, hi: int) {
    let t = t0 - g.s.ext.tasks.base / SU_SIZE()
    let to = real(g, iop(g, O_ADD(), T_I64(), g.s.ext.tasks.unit, num(g, 16 * t)))
    if g.s.ext.tasks.thread == 1 {
        put_store(g, to, 0 - 1, 0, M_I64(), lo)
        put_store(g, to, 0 - 1, 8, M_I64(), hi)
        return
    }
    // A unit may be made of several blocks: it began with 0
    let a = real(g, put_load(g, T_I64(), to, 0 - 1, 0, M_I64()))
    let b = put_load(g, T_I64(), to, 0 - 1, 8, M_I64())
    let x = real(g, lo)
    let low = iop(g, O_ADD(), T_I64(), a, x)
    let carry = iun(g, O_ZEXT(), T_I64(), icmp(g, C_ULT(), T_I64(), low, x))
    put_store(g, to, 0 - 1, 0, M_I64(), low)
    put_store(g, to, 0 - 1, 8, M_I64(), iop(g, O_ADD(), T_I64(), iop(g, O_ADD(), T_I64(), b, hi), carry))
}
// A piece that has not run has left its record zero
fn par_join(mut g: Low, home: int, stand: int) {
    if g.dead == 1 { return }
    let yes = join_open(g, 0)
    let done = join_open(g, 0)
    edge_pair(g, icmp(g, C_NE(), T_I64(), put_load(g, T_I64(), stand, 0 - 1, REGION_SUM(), M_I64()), num(g, 0)), yes, done)
    join_close(g, yes)
    region_two(g, "rt_region_join", home, stand)
    edge_to(g, done, no_val())
    join_close(g, done)
}
fn REGION_SUM() -> int { return 32 }        // total: bit 0 = it belongs to no task

fn par_field(mut f: Front, mut g: Low, e: int, base: int, i: int, x: int) {
    let ty = env_type(g, e)
    place_put(g, part_place(f, g, place_at(g, base, 0 - 1, 0, 0, row(f, g, ty), ty), i), val1(g, x))
}
// Regions of one unit
fn par_stands(g: Low, x: int, e: int) -> int {
    mut k = 1
    if inst_solved(g, x) { for i in irange(0, g.s.ext.env.vn.d[e]) { if mt_wants_r(g.t, x, i) { k += 1 } } }
    return k
}

// ---- inside of the new function ------------------------------------------------------------------------------------------------------------------------
// piece(env, from, to); c = the record of its parameters, which is taken off
fn par_piece(mut f: Front, mut g: Low, x: int, e: int, n: int, c: int, ret: int, base: int) {
    let from = real(g, part(g, cl_get(g, c, 0), 0))
    let to = real(g, part(g, cl_get(g, c, 1), 0))
    g.s.ar.n = c
    if (g.s.ext.env.how.d[e] & PM_ROWS()) != 0 {
        // The outer range starts at zero. Keep the original per-row reduction.
        g.s.ext.tasks.inside = 1
        g.s.ext.tasks.round = n
        count_loop(f, g, n, from, to, real(g, iop(g, O_SUB(), T_I64(), to, from)), 0, 0)
        g.s.ext.tasks.round = 0
        leave_empty(f, g, ret, n)
        return
    }
    let ty = env_type(g, e)
    let q = place_at(g, base, 0 - 1, 0, MF_RO(), row(f, g, ty), ty)
    let dims = par_dims(f, n)
    let k = par_stands(g, x, e)
    let sums = if par_totals(f, g, n) { g.s.ext.tasks.sums } else { 0 }
    let unit = real(g, place_part(g, part_place(f, g, q, PF_GRAIN()), 0))
    let mine = real(g, iop(g, O_ADD(), T_I64(), place_part(g, part_place(f, g, q, PF_ROW()), 0), iop(g, O_MUL(), T_I64(), iop(g, O_UDIV(), T_I64(), from, unit), num(g, k * REGION_SIZE()))))
    if sums > 0 { g.s.ext.tasks.unit = real(g, iop(g, O_ADD(), T_I64(), place_part(g, part_place(f, g, q, PF_SUMS()), 0), iop(g, O_MUL(), T_I64(), iop(g, O_UDIV(), T_I64(), from, unit), num(g, 16 * sums)))) }
    for j in irange(0, k) { put_store(g, mine, 0 - 1, j * REGION_SIZE() + REGION_SUM(), M_I64(), num(g, 1)) }
    let before = par_use(g, mine)
    g.s.me.task = mine + 1
    if k > 1 {
        mut j = 1
        for i in irange(0, g.s.ext.env.vn.d[e]) {
            if mt_wants_r(g.t, x, i) {
                upto(g.s.me.rpar, i + 1)
                g.s.me.rpar.d[i] = real(g, iop(g, O_ADD(), T_I64(), mine, num(g, j * REGION_SIZE()))) + 1
                j += 1
            }
        }
    }
    let first = place_part(g, part_place(f, g, q, PF_FIRST()), 0)
    let w = g.s.w2.n
    ints_push(g.s.w2, real(g, iop(g, O_ADD(), T_I64(), first, from)))
    ints_push(g.s.w2, real(g, iop(g, O_ADD(), T_I64(), first, to)))
    for i in irange(0, max2(2 * dims - 2, 0)) { ints_push(g.s.w2, real(g, place_part(g, part_place(f, g, q, PF_MORE() + i), 0))) }
    g.s.ext.tasks.inside = 1
    g.s.ext.tasks.round = n
    if (f.va.target & 8) != 0 && loop_rec(f.ast, f.ast.d.d[n], L_PAR()) == 2 { g.s.ext.tasks.kernel = n }
    let count = iop(g, O_SUB(), T_I64(), to, from)
    let how = g.s.ext.env.how.d[e] & (PM_ROUNDS() + PM_BLOCKS())
    g.s.ext.tasks.how = how
    let vals = place_part(g, part_place(f, g, q, PF_VALS()), 0)
    g.s.ext.tasks.sums = sums
    if how == PM_ROUNDS() { g.s.ext.tasks.vals = real(g, iop(g, O_ADD(), T_I64(), vals, iop(g, O_MUL(), T_I64(), from, num(g, 16 * sums)))) }
    if how == PM_BLOCKS() {
        // Block after block, each with its own lanes
        let b = count_open(g, iop(g, O_SHR(), T_I64(), from, num(g, 14)), iop(g, O_SHR(), T_I64(), iop(g, O_ADD(), T_I64(), to, num(g, PAR_BLOCK() - 1)), num(g, 14)), g.w.n)
        let j = count_at(g, b)
        let a = real(g, iop(g, O_SHL(), T_I64(), j, num(g, 14)))
        let end = real(g, iop(g, O_SMIN(), T_I64(), iop(g, O_ADD(), T_I64(), a, num(g, PAR_BLOCK())), to))
        g.s.ext.tasks.vals = real(g, iop(g, O_ADD(), T_I64(), vals, iop(g, O_MUL(), T_I64(), j, num(g, 16 * sums))))
        if dims == PAR_RUN() { par_part(f, g, n, a, end) } else { count_loop(f, g, n, real(g, iop(g, O_ADD(), T_I64(), first, a)), real(g, iop(g, O_ADD(), T_I64(), first, end)), num(g, PAR_BLOCK()), 2, 0) }
        count_close(g, b)
    } else if dims == PAR_RUN() { par_part(f, g, n, from, to) } else if dims == 1 { count_loop(f, g, n, g.s.w2.d[w], g.s.w2.d[w + 1], real(g, count), 0, 0) } else { grid_run(f, g, n, w, dims) }
    g.s.w2.n = w
    if g.s.ext.tasks.kernel != 0 { gpu_vm_end(g) }
    if g.dead == 0 { par_use(g, before) }
    g.s.ext.tasks.round = 0
    leave_empty(f, g, ret, n)
}
// The rounds for the elements [from, to) of the sequence
fn par_part(mut f: Front, mut g: Low, n: int, from: int, to: int) {
    let v = par_elems(f, g, n)
    let ety = run_elem(f, ty_under(f, g, f.ast.b.d[n]))
    let count = real(g, iop(g, O_SUB(), T_I64(), to, from))
    let u = val2(g, iop(g, O_ADD(), T_I64(), part(g, v, 0), iop(g, O_MUL(), T_I64(), from, num(g, row_of_size(f, g, ety)))), count)
    hold_as(g, u, v)
    run_loop(f, g, n, u, ety, f.ast.k.d[f.ast.b.d[n]] == N_MUT(), count, 0)
}
fn par_use(mut g: Low, home: int) -> int {
    let at = ints_push(g.m.pool, real(g, home))
    return emit(g.m, O_CALLX(), T_I64(), at, 1, 0 - 1, name_of_str(g.m.names, "rt_region_use"), 0)
}
