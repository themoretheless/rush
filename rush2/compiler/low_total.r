// Totals in a loop with par(gpu): `s += e`, `n += 1`, `m = m.min(e)`. Language: spec 6.1; the way it is computed: docs/lanes.md section 1.
//
// The rounds become a grid of threads, each leaves 16 bytes for every total in a row of cells, and the processor puts the cells together in the order that the
// language says, with the same functions as behind `par for`. So the bits are those of the loop.
//
//   lanes     light rounds that store nothing: 32 lanes x blocks of 16384 rounds; thread (j, b) goes through the rounds b * 16384 + j + 32 r
//   rounds    all others: one thread for a round
//
// A thread of the first kind is no round, so the failing one with the smallest number is not the first failure: such a loop then runs again on the processor,
// which it can, because it stored nothing.

fn TOTAL_MOST() -> int { return 1 << 22 }       // rounds with a cell of their own

// Does loop n have totals that the GPU can leave in cells? dims as par_dims
fn total_fits(mut f: Front, mut g: Low, n: int, dims: int) -> bool {
    if g.dead == 1 || dims != 1 && dims != PAR_RUN() || g.s.ext.consts.run != 0 || g.s.ext.tasks.inside == 1 { return false }
    if assigned_list(g, n) == 0 { return false }
    if sums_of(f, g, n) < 0 { return false }
    if total_count(f, g, n) == 0 { return false }
    g.s.ext.tasks.wide = 1
    let good = par_fits(f, g, n, dims)
    g.s.ext.tasks.wide = 0
    if !good || g.s.ext.tasks.sums == 0 { return false }
    for t in irange(0, g.s.ext.tasks.sums) {
        let v = var_row(f, g, total_say(f, g, n, t, AC_LOCAL()))
        if g.s.vr.ty.d[v] == TY_F64() || g.s.pl.k.d[g.s.vr.pl.d[v]] != PW_CUR() { return false }
    }
    return true
}
fn total_row(mut f: Front, mut g: Low, n: int, t: int) -> int { return sums_of(f, g, n) + 1 + t * SR_SIZE() }
// The record is made first: x.d[total_row(…)] would read the table from before (tools/growcheck.py)
fn total_say(mut f: Front, mut g: Low, n: int, t: int, what: int) -> int { let r = total_row(f, g, n, t) ; return g.s.ext.sums.rows.d[r + what] }
fn total_count(mut f: Front, mut g: Low, n: int) -> int { let r = sums_of(f, g, n) ; return g.s.ext.sums.rows.d[r] }
fn total_op(mut f: Front, mut g: Low, n: int, t: int) -> int { return total_say(f, g, n, t, AC_OP()) }
fn total_adds(op: int) -> bool { return op == OP_ADD() || op == OP_MUL() }
// min max & | ^ of a type that par_totals takes when tasks.wide is 1
fn total_other(op: int, ty: int) -> bool {
    if op == OPA_MIN() || op == OPA_MAX() { return ty == TY_F32() || is_int_ty(ty) }
    return (op == OP_AND() || op == OP_OR() || op == OP_XOR()) && (is_int_ty(ty) || ty == TY_BOOL())
}
// The cell of total t: first those that low_acc.r adds up, in its order, then the others
fn total_cell(mut f: Front, mut g: Low, n: int, t: int) -> int {
    let mine = total_adds(total_op(f, g, n, t))
    mut c = 0
    for i in irange(0, total_count(f, g, n)) {
        let adds = total_adds(total_op(f, g, n, i))
        if adds && !mine || adds == mine && i < t { c += 1 }
    }
    return c
}
fn total_part(mut f: Front, mut g: Low, n: int, t: int) -> int { let v = var_row(f, g, total_say(f, g, n, t, AC_LOCAL())) ; return part_index(g, g.s.vr.pl.d[v], 0) }
fn total_type(mut f: Front, mut g: Low, n: int, t: int) -> int { let v = var_row(f, g, total_say(f, g, n, t, AC_LOCAL())) ; return g.s.vr.ty.d[v] }
fn total_format(ty: int) -> int { return if num_rty(ty) == T_F32() { M_F32() } else if num_rty(ty) == T_I32() { M_U32() } else { M_I64() } }

// What changes nothing. min and max of floats: a NaN never wins
fn total_nothing(mut g: Low, op: int, ty: int) -> int {
    let rt = num_rty(ty)
    if rt == T_F32() { return kst(g, rt, 2143289344) }
    let bare = ty == TY_U64() || ty == TY_U32()
    if op == OPA_MIN() { return kst(g, rt, if bare { 0 - 1 } else if rt == T_I32() { 2147483647 } else { MAX64() }) }
    if op == OPA_MAX() { return kst(g, rt, if bare { 0 } else if rt == T_I32() { 0 - 2147483648 } else { MIN64() }) }
    return kst(g, rt, if op != OP_AND() { 0 } else if ty == TY_BOOL() { 1 } else { 0 - 1 })
}
fn total_two(mut g: Low, op: int, ty: int, a: int, b: int) -> int {
    let rt = num_rty(ty)
    if rt == T_F32() { return put2(g, if op == OPA_MIN() { O_FMIN() } else { O_FMAX() }, rt, a, b) }
    let bare = ty == TY_U64() || ty == TY_U32()
    let o = if op == OPA_MIN() { if bare { O_UMIN() } else { O_SMIN() } } else if op == OPA_MAX() { if bare { O_UMAX() } else { O_SMAX() } }
        else if op == OP_AND() { O_AND() } else if op == OP_OR() { O_OR() } else { O_XOR() }
    return iop(g, o, rt, a, b)
}

// Does a round touch memory that other rounds see?
fn total_stores(mut f: Front, mut g: Low, n: int) -> bool {
    if g.s.ext.tasks.own.n > 0 { return true }
    let w = g.s.fa.w.n
    ints_push(g.s.fa.w, f.ast.c.d[n])
    mut found = false
    while g.s.fa.w.n > w && !found {
        let x = ints_pop(g.s.fa.w)
        let rf = f.ast.rf.d[x]
        if rk(rf) == RK_METHOD() || rk(rf) == RK_DECL() && f.ast.k.d[x] == N_CALL() {
            if f.de.kind.d[rnum(rf)] == D_FN() {
                let d = fn_real(f, g, rnum(rf), ctl(f, g, f.ast.xt.d[x]))
                if d > 0 { found = (info(f, d, I_EFFECTS()) & EF_SHARED()) != 0 }
            }
        }
        if f.ast.k.d[x] > N_UNIT() && f.ast.k.d[x] != N_NAME() { kids(f.ast, g.s.fa.w, x) }
    }
    g.s.fa.w.n = w
    return found
}

// ---- the loop -------------------------------------------------------------------------------------------------------------------------------
// Loop n with totals (total_fits): the grid behind a condition, as gpu_for, and the loop for the processor
fn total_for(mut f: Front, mut g: Low, n: int, dims: int) {
    let lanes = !total_stores(f, g, n) && light(f, g, f.ast.c.d[n], 80, 0) >= 0
    let zero = truth(g, false)
    let c = emit(g.m, O_ADD(), T_I32(), zero, zero, 0 - 1, 0, 0)
    let may = join_open(g, 0)
    let one = join_open(g, 0)
    let many = join_open(g, 0)
    let end = join_open(g, 0)
    edge_pair(g, c, may, many)
    join_close(g, may)
    // The rounds: from `from` on, or the elements of a run
    let run = if dims == PAR_RUN() { par_elems(f, g, n) } else { 0 }
    let ends = if dims == 1 { range_ends(f, g, f.ast.b.d[n]) } else { 0 }
    let from = if dims == 1 { real(g, part(g, ends, 0)) } else { num(g, 0) }
    let rounds = if dims == 1 { iop(g, O_SUB(), T_I64(), real(g, part(g, ends, 1)), from) } else { real(g, part(g, run, 1)) }
    if dims == PAR_RUN() && g.dead == 0 { part_set(g, run, 0, real(g, part(g, run, 0))) }
    let next = join_open(g, 0)
    if lanes { edge_pair(g, icmp(g, C_GT(), T_I64(), rounds, num(g, PAR_BLOCK())), next, many) }
    else { edge_pair(g, icmp(g, C_ULT(), T_I64(), iop(g, O_SUB(), T_I64(), rounds, num(g, 16)), num(g, TOTAL_MOST() - 16)), next, many) }
    join_close(g, next)
    edge_to(g, one, no_val())
    join_close(g, one)
    let blocks = if lanes { real(g, iop(g, O_SHR(), T_I64(), iop(g, O_ADD(), T_I64(), rounds, num(g, PAR_BLOCK() - 1)), num(g, 14))) } else { rounds }
    let sums = g.s.ext.tasks.sums
    let cells = if lanes { iop(g, O_SHL(), T_I64(), blocks, num(g, 5)) } else { rounds }
    let area = slot_new(g, REGION_SIZE(), 16)
    if g.dead == 0 { emit(g.m, O_MFILL(), T_NONE(), area, num(g, 0), num(g, REGION_SIZE()), 0, 0) }
    let bytes = real(g, iop(g, O_MUL(), T_I64(), cells, num(g, 16 * sums)))
    let vals = real(g, mem_alloc(f, g, area, bytes))
    let first = g.m.blk.n
    gpu_look(f, g, n, first)
    if g.s.me.phase == 2 && g.dead == 0 { gpu_span_row(g, first, vals, 0 - 1, bytes, 1) }
    if g.dead == 0 { total_grid(f, g, n, if dims == 1 { from } else { 0 - 1 - run }, rounds, blocks, vals, lanes) }
    if g.s.me.phase == 2 && g.m.blk.n > first {
        gpu_note(f, g, n, first)
        // The grid has its own ranges
        g.s.ext.tasks.gpu.d[g.s.ext.tasks.gpu.n - 2] = if lanes { 2 } else { 1 }
    }
    for t in irange(0, sums) { if g.dead == 0 { total_join(f, g, n, t, real(g, iop(g, O_ADD(), T_I64(), vals, num(g, 16 * total_cell(f, g, n, t)))), blocks, real(g, cells), lanes) } }
    if g.dead == 0 { rt_call1(g, "rt_region_free", area) }
    edge_to(g, end, no_val())
    join_close(g, many)
    if g.s.me.phase == 2 { gpu_span_row(g, first, c, 0 - 2, g.m.cur, b2i(lanes)) }
    if g.dead == 0 && !par_go(f, g, n) {
        if (f.va.target & 8) != 0 { g.s.ext.tasks.kernel = n }
        for_go(f, g, n)
        if g.s.ext.tasks.kernel == n { gpu_vm_end(g) }
    }
    edge_to(g, end, no_val())
    join_close(g, end)
}

// One range of the grid: number from 0 to `to` - 1. Record in cn: join behind, loop, cell of the number, scope, regions open around it
fn total_open(mut g: Low, n: int, to: int) -> int {
    let i = cur_new(g, 1)
    cur_set(g, i, num(g, 0))
    let c = ints_push(g.s.lp.cn, join_open(g, 0))
    let level = scope_level(g)
    let s = scope_open(g, MS_LOOP(), n)
    let w = g.w.n
    ints_push(g.w, i)
    ints_push(g.s.lp.cn, head_open(g, w))
    ints_push(g.s.lp.cn, i)
    ints_push(g.s.lp.cn, s)
    ints_push(g.s.lp.cn, level)
    let body = join_open(g, 0)
    if g.dead == 0 { edge_pair(g, icmp(g, C_LT(), T_I64(), g.cur.d[i], to), body, g.s.lp.cn.d[c]) }
    join_close(g, body)
    return c
}
fn total_shut(mut f: Front, mut g: Low, n: int, c: int) {
    let i = g.s.lp.cn.d[c + 2]
    if g.dead == 0 { cur_set(g, i, iop(g, O_ADD(), T_I64(), g.cur.d[i], num(g, 1))) }
    scope_again(g, g.s.lp.cn.d[c + 3])
    loop_end(f, g, g.s.lp.cn.d[c + 1], n)
    join_close(g, g.s.lp.cn.d[c])
    scopes_free(g, g.s.lp.cn.d[c + 4])
    scope_close(g, g.s.lp.cn.d[c + 3])
    g.s.lp.cn.n = c
}

// from: the first number of the range, or -1 - the run whose elements are the rounds
fn total_grid(mut f: Front, mut g: Low, n: int, from: int, rounds: int, blocks: int, vals: int, lanes: bool) {
    let sums = g.s.ext.tasks.sums
    let old_round = g.s.ext.tasks.round
    let old_how = g.s.ext.tasks.how
    let x = round_new(g, n, join_open(g, 0), 0)
    let b = total_open(g, n, blocks)
    let k0 = real(g, g.cur.d[g.s.lp.cn.d[b + 2]])
    mut j = 0
    mut cell = k0
    if lanes && g.dead == 0 {
        j = total_open(g, n, num(g, 32))
        cell = iop(g, O_ADD(), T_I64(), iop(g, O_SHL(), T_I64(), k0, num(g, 5)), g.cur.d[g.s.lp.cn.d[j + 2]])
    }
    g.s.ext.tasks.round = n
    g.s.ext.tasks.how = if lanes { 0 } else { PM_ROUNDS() }
    g.s.ext.tasks.thread = 1
    g.s.ext.tasks.base = acc_mark(g)
    let mine = real(g, iop(g, O_ADD(), T_I64(), vals, iop(g, O_MUL(), T_I64(), cell, num(g, 16 * sums))))
    g.s.ext.tasks.unit = mine
    g.s.ext.tasks.vals = mine
    // min and its relatives are ordinary variables that begin with nothing
    let keep = g.s.w2.n
    for t in irange(0, sums) {
        let op = total_op(f, g, n, t)
        let p = total_part(f, g, n, t)
        ints_push(g.s.w2, g.cur.d[p])
        if !total_adds(op) && g.dead == 0 { cur_set(g, p, total_nothing(g, op, total_type(f, g, n, t))) }
    }
    acc_open(f, g, n, 0 - 1, 0)
    g.s.lp.ac2.d[x] = acc_mark(g)
    if lanes { total_turns(f, g, n, x, from, rounds, k0, j) } else { total_round(f, g, n, x, from, k0) }
    acc_close(f, g, g.s.ext.tasks.base, n)
    for t2 in irange(0, sums) {
        let op2 = total_op(f, g, n, t2)
        if total_adds(op2) || g.dead == 1 { continue }
        let p2 = total_part(f, g, n, t2)
        put_store(g, mine, 0 - 1, 16 * total_cell(f, g, n, t2), total_format(total_type(f, g, n, t2)), g.cur.d[p2])
        cur_set(g, p2, g.s.w2.d[keep + t2])
    }
    g.s.w2.n = keep
    g.s.ext.tasks.thread = 0
    g.s.ext.tasks.round = old_round
    g.s.ext.tasks.how = old_how
    if lanes && j > 0 { total_shut(f, g, n, j) }
    total_shut(f, g, n, b)
    edge_to(g, g.s.lp.out.d[x], no_val())
    join_close(g, g.s.lp.out.d[x])
}
// The rounds of one lane in one block: at most 512
fn total_turns(mut f: Front, mut g: Low, n: int, x: int, from: int, rounds: int, block: int, j: int) {
    if g.dead == 1 { return }
    let start = real(g, iop(g, O_ADD(), T_I64(), iop(g, O_SHL(), T_I64(), block, num(g, 14)), g.cur.d[g.s.lp.cn.d[j + 2]]))
    let left = iop(g, O_SAR(), T_I64(), iop(g, O_ADD(), T_I64(), iop(g, O_SUB(), T_I64(), rounds, start), num(g, 31)), num(g, 5))
    let turns = real(g, iop(g, O_SMIN(), T_I64(), left, num(g, PAR_BLOCK() / 32)))
    let at = cur_new(g, 1)
    cur_set(g, at, num(g, 0))
    let out = join_open(g, 0)
    let level = scope_level(g)
    let s = scope_open(g, MS_LOOP(), n)
    let w = g.w.n
    ints_push(g.w, at)
    loop_vars(f, g, n)
    let r = head_open(g, w)
    let body = join_open(g, 0)
    if g.dead == 0 { edge_pair(g, icmp(g, C_LT(), T_I64(), g.cur.d[at], turns), body, out) }
    join_close(g, body)
    let i = g.cur.d[at]
    if g.dead == 0 { total_round(f, g, n, x, from, real(g, iop(g, O_ADD(), T_I64(), start, iop(g, O_SHL(), T_I64(), i, num(g, 5))))) }
    if g.dead == 0 { cur_set(g, at, iop(g, O_ADD(), T_I64(), i, num(g, 1))) }
    scope_again(g, s)
    loop_end(f, g, r, n)
    join_close(g, out)
    scopes_free(g, level)
    scope_close(g, s)
}
// Round number k of the loop
fn total_round(mut f: Front, mut g: Low, n: int, x: int, from: int, k: int) {
    let old = round_begin(f, g, x, num(g, 0))
    if g.dead == 0 {
        let ety = for_item(f, g, n)
        if from >= 0 { pat_take(f, g, f.ast.a.d[n], place_val(g, val1(g, refit(g, iop(g, O_ADD(), T_I64(), from, k), num_rty(ety))), row(f, g, ety), ety)) }
        else {
            let e = run_elem(f, ty_under(f, g, f.ast.b.d[n]))
            let p = run_place(f, g, 0 - 1 - from, e, k)
            if g.s.pl.who.d[p] >= 0 { g.s.pl.way.d[p] = bor(g.s.pl.way.d[p], MF_EACH()) }
            let places = f.ast.k.d[f.ast.b.d[n]] == N_MUT()
            let before = g.s.pmut
            g.s.pmut = b2i(places)
            pat_take(f, g, f.ast.a.d[n], if places { p } else { place_val(g, place_get(f, g, p, n), row(f, g, e), e) })
            g.s.pmut = before
        }
    }
    go(f, g, f.ast.c.d[n], 0)
    round_end(f, g, x, old)
}

// ---- behind the launch --------------------------------------------------------------------------------------------------------------------------
// The cells of total t from address `at` on, one for each thread
fn total_join(mut f: Front, mut g: Low, n: int, t: int, at: int, blocks: int, cells: int, lanes: bool) {
    let ty = total_type(f, g, n, t)
    let op = total_op(f, g, n, t)
    let step = 16 * g.s.ext.tasks.sums
    if total_adds(op) && is_int_ty(ty) { par_total(f, g, n, t, at, cells, step) ; return }
    if total_adds(op) && !lanes { par_fold(f, g, n, t, at, cells, PM_ROUNDS()) ; return }
    let r = total_row(f, g, n, t)
    let place = g.s.ext.sums.rows.d[r + AC_PLACE()]
    let stmt = g.s.ext.sums.rows.d[r + AC_SIZE()]
    let part = total_part(f, g, n, t)
    let rt = num_rty(ty)
    g.m.pos = stmt
    let old = real(g, g.cur.d[part])
    let c = cur_new(g, 1)
    let w = g.w.n
    ints_push(g.w, c)
    if !total_adds(op) {
        cur_set(g, c, old)
        let k = count_open(g, num(g, 0), cells, w)
        let y = put_load(g, rt, real(g, iop(g, O_ADD(), T_I64(), at, iop(g, O_MUL(), T_I64(), count_at(g, k), num(g, step)))), 0 - 1, 0, total_format(ty))
        cur_set(g, c, total_two(g, op, ty, g.cur.d[c], y))
        count_close(g, k)
    } else {
        // 32 lanes make the number of a block, the numbers of the blocks go on as in the plain loop
        cur_set(g, c, neutral(g, op, ty))
        let four = slot_new(g, 128, 16)
        let heap = slot_new(g, 132 * 4, 16)
        let b = count_open(g, num(g, 0), blocks, w)
        let row1 = real(g, iop(g, O_ADD(), T_I64(), at, iop(g, O_MUL(), T_I64(), count_at(g, b), num(g, 32 * step))))
        for i in irange(0, 32) { put_store(g, four, 0 - 1, 4 * i, M_F32(), put_load(g, rt, row1, 0 - 1, i * step, M_F32())) }
        cur_set(g, c, blocks_call(f, g, op, ty, heap, blocks, count_at(g, b), lanes_total(g, op, ty, four)))
        count_close(g, b)
        if g.dead == 0 { cur_set(g, c, one_more(g, op, ty, old, g.cur.d[c], 0 - 1, false, false)) }
    }
    g.w.n = w
    if g.dead == 0 { assign_to(f, g, target(f, g, place), val1(g, g.cur.d[c]), ty, stmt) }
    g.m.pos = n
}
