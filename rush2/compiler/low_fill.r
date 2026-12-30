// A counted loop that only appends to a fresh list can ask for its buffer
// once. Expose a regular indexed store to the loop optimiser, including
// when the loop also reduces the value it just stored. Keep the ordinary
// loop for short, very large and nonempty inputs.

fn fill_target(mut f: Front, n: int) -> int {
    let b = f.ast.c.d[n]
    if f.ast.k.d[b] != N_BLOCK() { return 0 }
    let list = f.ast.a.d[b]
    mut push = 0
    for i in irange(0, list_len(f.ast, list) + 1) {
        mut x = if i < list_len(f.ast, list) { list_at(f.ast, list, i) } else { f.ast.b.d[b] }
        if f.ast.k.d[x] == N_DO() { x = f.ast.a.d[x] }
        if f.ast.k.d[x] != N_CALL() || rk(f.ast.rf.d[x]) != RK_METHOD() { continue }
        let d = rnum(f.ast.rf.d[x])
        if f.de.name.d[d] != NM_PUSH() || pkg_of(f, d) != 1 || info(f, d, I_NPAR()) != 2 || !self_mut(f, d) { continue }
        let owner = f.de.own.d[d]
        if owner == 0 || f.de.kind.d[owner] != D_IMPL() || info(f, owner, I_TRAIT()) != 0 || !is_list(f, info(f, owner, I_SELF())) { continue }
        if push != 0 { return 0 }
        push = x
    }
    return push
}

// One unconditional append, no other use (including through an argument
// or a closure), no way to skip the append or leave the loop early.
fn fill_once(mut f: Front, mut g: Low, n: int, receiver: int, v: int) -> bool {
    let start = g.s.wk.n
    ints_push(g.s.wk, f.ast.c.d[n])
    mut ok = true
    mut left = 64
    while g.s.wk.n > start && ok {
        let x = ints_pop(g.s.wk)
        let k = f.ast.k.d[x]
        left -= 1
        if left < 0 || k == N_RETURN() || k == N_TRY() || k == N_BREAK() || k == N_CONTINUE() || k == N_DEFER() { ok = false }
        else if k == N_FOR() || k == N_WHILE() || k == N_LOOP() || k == N_CLOSURE() || k == N_SPAWN() || k == N_ATTEMPT() || k == N_MUT() || k == N_SCOPE() { ok = false }
        else if k == N_CALL() && rk(f.ast.rf.d[x]) == RK_CALLVAL() { ok = false }
        else if k == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL() {
            if x != receiver && rnum(f.ast.rf.d[x]) == v { ok = false }
            let t = ty_head(f.ty, f.ast.ty.d[x])
            if f.ty.kind.d[t] == K_FN() || f.ty.kind.d[t] == K_DFN() { ok = false }
        } else { kids(f.ast, g.s.wk, x) }
    }
    g.s.wk.n = start
    return ok
}

fn fill_loop(mut f: Front, mut g: Low, n: int, from: int, to: int) -> bool {
    if g.dead == 1 || !is_kst(g, from) || cval(g, from) != 0 || loop_rec(f.ast, f.ast.d.d[n], L_PAR()) != 0 { return false }
    if loop_rec(f.ast, f.ast.d.d[n], L_INV()) != 0 || loop_rec(f.ast, f.ast.d.d[n], L_DEC()) != 0 { return false }
    let push = fill_target(f, n)
    if push == 0 { return false }
    let receiver = f.ast.a.d[callee(f, push)]
    if f.ast.k.d[receiver] != N_NAME() || rk(f.ast.rf.d[receiver]) != RK_LOCAL() || f.ast.cv.d[receiver] != 0 { return false }
    let v = rnum(f.ast.rf.d[receiver])
    if f.lo.kind.d[v] != LK_VAR() || f.ast.at.d[f.lo.node.d[v]] >= f.ast.at.d[n] || has_addr(g, v) { return false }
    let r = var_row(f, g, v)
    let p = g.s.vr.pl.d[r]
    if p < 0 || g.s.pl.k.d[p] != PW_CUR() || !is_list(f, g.s.pl.ty.d[p]) || sum_shared(f, g, r) { return false }
    let len = place_part(g, p, 1)
    let room = place_part(g, p, 2)
    if len < 0 || room < 0 { return false }
    let elem = run_elem(f, g.s.pl.ty.d[p])
    if elem < TY_I8() || elem > TY_F64() || !fill_once(f, g, n, receiver, v) { return false }
    let size = row_of_size(f, g, elem)
    let limit = min2(16384, 65536 / size)
    if is_kst(g, to) && (cval(g, to) < 16 || cval(g, to) > limit) { return false }

    let empty = icmp(g, C_EQ(), T_I64(), iop(g, O_OR(), T_I64(), len, room), num(g, 0))
    let small = icmp(g, C_ULE(), T_I64(), iop(g, O_SUB(), T_I64(), to, num(g, 16)), num(g, limit - 16))
    let end = join_open(g, 0)
    let many = join_open(g, 0)
    let other = join_open(g, 0)
    edge_pair(g, iop(g, O_AND(), T_I32(), empty, small), many, other)
    join_close(g, other)
    if g.dead == 0 {
        count_loop(f, g, n, from, to, to, 0, 0)
        edge_to(g, end, no_val())
    }
    join_close(g, many)
    if g.dead == 0 {
        // Match mem.grow, including capacity after the last append.
        let want = if size == 1 { iop(g, O_SMAX(), T_I64(), to, num(g, 32)) } else { to }
        let zeros = iun(g, O_CLZ(), T_I64(), iop(g, O_SUB(), T_I64(), want, num(g, 1)))
        let cap = iop(g, O_SHL(), T_I64(), num(g, 1), iop(g, O_SUB(), T_I64(), num(g, 64), zeros))
        let home = region_of_place(g, p, push)
        let data = mem_array(f, g, part(g, home, 0), cap, size)
        place_put(g, part_place(f, g, p, 0), val1(g, data))
        place_put(g, part_place(f, g, p, 2), val1(g, cap))
        let old = g.s.lp.fill
        let caller = g.s.lp.filler
        g.s.lp.fill = push
        g.s.lp.filler = g.s.act
        count_loop(f, g, n, from, to, to, 2, 0)
        g.s.lp.fill = old
        g.s.lp.filler = caller
        edge_to(g, end, no_val())
    }
    join_close(g, end)
    return true
}

fn fill_push(mut f: Front, mut g: Low, c: int) {
    if g.dead == 1 { return }
    let p = cl_get(g, c, 0)
    let e = run_elem(f, g.s.pl.ty.d[p])
    let i = place_part(g, p, 1)
    mem_use_place(g, p, cl_node(g, c))
    let dest = place_elem(g, place_part(g, p, 0), i, row(f, g, e), e, 0)
    g.s.pl.fl.d[dest] = bor(g.s.pl.fl.d[dest], MF_FREE())
    place_put(g, dest, cl_get(g, c, 1))
    place_put(g, part_place(f, g, p, 1), val1(g, iop(g, O_ADD(), T_I64(), i, num(g, 1))))
}
