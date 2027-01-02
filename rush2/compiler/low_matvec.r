// y[i] = sum[k](a[i, k] * x[k]). On ARM, for one block, the GEMV
// kernel uses precisely the 32 FMA lanes and the five joins of low_acc.
// Short sequential reductions and multiple blocks have different trees.

fn row_vector(mut f: Front, mut g: Low, x: int, k: int, e: int) -> bool {
    if f.ast.k.d[x] != N_INDEX() || f.ast.rf.d[x] != 0 || f.ast.cv.d[x] != 0 || list_len(f.ast, f.ast.b.d[x]) != 1 { return false }
    let obj = f.ast.a.d[x]
    if f.ast.k.d[obj] != N_NAME() || rk(f.ast.rf.d[obj]) != RK_LOCAL() || f.ast.cv.d[obj] != 0 { return false }
    let ty = ty_under(f, g, obj)
    return is_tensor(f, ty) && tensor_rank(f, ty) == 1 && tensor_elem(f, ty) == e && names_index(f, list_at(f.ast, f.ast.b.d[x], 0), k)
}

// A kernel may canonicalise a NaN, or retain -0.0 where adding the
// initial +0.0 would give +0.0. Replay the original expression then.
fn row_replay(mut g: Low, base: int, rows: int, e: int) -> int {
    let rt = if e == TY_F32() { T_I32() } else { T_I64() }
    let fmt = if e == TY_F32() { M_U32() } else { M_I64() }
    let sign = kst(g, rt, if e == TY_F32() { 1 << 31 } else { 1 << 63 })
    let inf = kst(g, rt, if e == TY_F32() { 255 << 23 } else { 2047 << 52 })
    let mask = kst(g, rt, if e == TY_F32() { (1 << 31) - 1 } else { MAX64() })
    let bad = cur_new(g, 1)
    cur_set(g, bad, kst(g, T_I32(), 0))
    let w = ints_push(g.w, bad)
    let c = count_open(g, num(g, 0), rows, w)
    if g.dead == 0 {
        let off = iop(g, O_MUL(), T_I64(), count_at(g, c), num(g, fmt_size(fmt)))
        let v = put_load(g, rt, base, off, 0, fmt)
        let nan = icmp(g, C_UGT(), rt, iop(g, O_AND(), rt, v, mask), inf)
        let zero = icmp(g, C_EQ(), rt, v, sign)
        cur_set(g, bad, iop(g, O_OR(), T_I32(), g.cur.d[bad], iop(g, O_OR(), T_I32(), nan, zero)))
    }
    count_close(g, c)
    return g.cur.d[bad]
}

fn row_product(mut f: Front, mut g: Low, n: int, w: int, base: int, e: int) -> bool {
    if (f.va.target & 1) != 0 { return false }
    let s = f.ast.c.d[n]
    if f.ast.k.d[s] != N_REDUCE() || f.ast.cv.d[s] != 0 || f.ast.a.d[s] != NM_SUM() || list_len(f.ast, f.ast.b.d[s]) != 1 { return false }
    let x = f.ast.c.d[s]
    if f.ast.k.d[x] != N_BIN() || f.ast.a.d[x] != OP_MUL() || f.ast.rf.d[x] != 0 || f.ast.cv.d[x] != 0 { return false }
    let i = index_var(f, f.ast.b.d[n], 0)
    let k = index_var(f, f.ast.b.d[s], 0)
    if i < 0 || k < 0 { return false }
    let a = f.ast.b.d[x]
    let b = f.ast.c.d[x]
    if !factor_is(f, g, a, i, k, e) || !row_vector(f, g, b, k, e) { return false }
    let matrix = f.ast.a.d[a]
    if f.ast.cv.d[matrix] != 0 || tensor_rank(f, ty_under(f, g, matrix)) != 2 { return false }
    let p = pl_through(f, g, pl(f, g, matrix))
    let q = pl_through(f, g, pl(f, g, f.ast.a.d[b]))
    let rows = g.s.w2.d[w]
    let cols = tensor_dim(f, g, p, 1)
    let fast = join_open(g, 0)
    let slow = join_open(g, 0)
    let done = join_open(g, 0)
    let data = run_seen(f, g, part_place(f, g, p, 0))
    let vec = run_seen(f, g, part_place(f, g, q, 0))
    // Check extents before using raw pointers. The upper bound on
    // rows makes their product with a block length fit in i64.
    let m = icmp(g, C_ULE(), T_I64(), iop(g, O_SUB(), T_I64(), rows, num(g, 2)), num(g, (1 << 40) - 2))
    let l = icmp(g, C_ULE(), T_I64(), iop(g, O_SUB(), T_I64(), cols, num(g, 32)), num(g, 16384 - 32))
    let shape = both_true(g, icmp(g, C_EQ(), T_I64(), tensor_dim(f, g, p, 0), rows), icmp(g, C_EQ(), T_I64(), tensor_dim(f, g, q, 0), cols))
    let cells = icmp(g, C_EQ(), T_I64(), part(g, data, 1), iop(g, O_MUL(), T_I64(), rows, cols))
    let length = icmp(g, C_EQ(), T_I64(), part(g, vec, 1), cols)
    edge_pair(g, both_true(g, both_true(g, m, l), both_true(g, shape, both_true(g, cells, length))), fast, slow)
    join_close(g, fast)
    if g.dead == 0 {
        mem_use_place(g, p, n)
        mem_use_place(g, q, n)
        let r = slot_new(g, 48, 16)
        put_store(g, r, 0 - 1, 0, M_I64(), rows)
        put_store(g, r, 0 - 1, 8, M_I64(), cols)
        put_store(g, r, 0 - 1, 16, M_I64(), part(g, data, 0))
        put_store(g, r, 0 - 1, 24, M_I64(), cols)
        put_store(g, r, 0 - 1, 32, M_I64(), part(g, vec, 0))
        put_store(g, r, 0 - 1, 40, M_I64(), base)
        rt_call1(g, if e == TY_F32() { "rt_product_gemv_f32" } else { "rt_product_gemv_f64" }, r)
        ints_push(g.m.products, g.m.blk.last[g.m.cur])
        edge_pair(g, row_replay(g, base, rows, e), slow, done)
    }
    join_close(g, slow)
    tensor_loop(f, g, n, w, 0, num(g, 0), base, e)
    edge_to(g, done, no_val())
    join_close(g, done)
    return true
}

// An implicit matrix: compute a coefficient from two indices and multiply
// by a vector element. Only rows are independent, never split a reduction.
fn IMPLICIT_LIMIT() -> int { return 1 << 20 }

// An upper bound for every nonnegative integer intermediate, or -1 if
// arithmetic can trap. Floating operations are total and need no bound.
fn row_bound(f: Front, e: int, i: int, j: int, depth: int) -> int {
    if e == 0 || depth > 24 || f.ast.cv.d[e] != 0 { return 0 - 1 }
    let k = f.ast.k.d[e]
    let ty = ty_head(f.ty, f.ast.ty.d[e])
    if ty != TY_INT() && ty != TY_F64() { return 0 - 1 }
    if k == N_FLOAT() { return 0 }
    if k == N_INT() && f.ast.b.d[e] == 0 { return f.ast.a.d[e] }
    if names_index(f, e, i) || names_index(f, e, j) { return IMPLICIT_LIMIT() }
    if k == N_CALL() && rk(f.ast.rf.d[e]) == RK_TYPE() && ty == TY_F64() && list_len(f.ast, f.ast.b.d[e]) == 1 {
        return row_bound(f, arg_expr(f, list_at(f.ast, f.ast.b.d[e], 0)), i, j, depth + 1)
    }
    let op = f.ast.a.d[e]
    if k != N_BIN() || f.ast.rf.d[e] != 0 || op < OP_ADD() || op > OP_DIV() { return 0 - 1 }
    let a = row_bound(f, f.ast.b.d[e], i, j, depth + 1)
    let b = row_bound(f, f.ast.c.d[e], i, j, depth + 1)
    if a < 0 || b < 0 { return 0 - 1 }
    if ty == TY_F64() { return 0 }
    if op == OP_ADD() && a <= MAX64() - b { return a + b }
    if op == OP_MUL() && (b == 0 || a <= MAX64() / b) { return a * b }
    if op == OP_DIV() && f.ast.k.d[f.ast.c.d[e]] == N_INT() && b > 0 { return a / b }
    return 0 - 1
}

fn row_coefficient(f: Front, x: int, i: int, j: int) -> bool {
    if f.ast.cv.d[x] != 0 || ty_head(f.ty, f.ast.ty.d[x]) != TY_F64() { return false }
    if f.ast.k.d[x] != N_CALL() || rk(f.ast.rf.d[x]) != RK_DECL() { return row_bound(f, x, i, j, 0) >= 0 }
    let d = rnum(f.ast.rf.d[x])
    if f.de.kind.d[d] != D_FN() || f.de.own.d[d] != 0 || f.de.state.d[d] < 4 || !has_body(f, d) { return false }
    let node = f.de.node.d[d]
    if list_len(f.ast, dec(f.ast, node, R_CLAUSES())) != 0 || list_len(f.ast, dec(f.ast, node, R_GENS())) != 0 { return false }
    if info(f, d, I_NPAR()) != 2 || list_len(f.ast, f.ast.b.d[x]) != 2 { return false }
    for arg in irange(0, 2) {
        if param_mut(f, d, arg) || ty_head(f.ty, tl_at(f.ty, info(f, d, I_PARAMS()), arg)) != TY_INT() { return false }
        let a = arg_expr(f, list_at(f.ast, f.ast.b.d[x], arg))
        if !names_index(f, a, i) && !names_index(f, a, j) { return false }
    }
    let first = info(f, d, I_LOCALS())
    return row_bound(f, only_statement(f, dec(f.ast, node, R_BODY())), first, first + 1, 0) >= 0
}

// A half-open range starting at zero and ending at a slice length.
fn row_slice(mut f: Front, mut g: Low, n: int, kind: int) -> int {
    if f.ast.k.d[n] != N_FOR() || f.ast.d.d[n] != 0 || par_dims(f, n) != 1 || par_index(f, n, 1) < 0 { return 0 }
    let r = f.ast.b.d[n]
    let start = f.ast.a.d[r]
    let end = f.ast.b.d[r]
    if f.ast.k.d[r] != N_RANGE() || f.ast.c.d[r] != 0 || f.ast.k.d[start] != N_INT() || f.ast.a.d[start] != 0 { return 0 }
    if f.ast.k.d[end] != N_CALL() || rk(f.ast.rf.d[end]) != RK_METHOD() || builtin_no(f, rnum(f.ast.rf.d[end])) != B_LEN() { return 0 }
    let x = f.ast.a.d[callee(f, end)]
    if f.ast.k.d[x] != N_NAME() || rk(f.ast.rf.d[x]) != RK_LOCAL() || list_len(f.ast, f.ast.b.d[end]) != 0 { return 0 }
    // len borrows the mutable slice as read-only. Use its original type.
    if f.ast.cv.d[x] != 0 && (f.ast.cv.d[x] & 4294967295) != CV_FREEZE() { return 0 }
    let ty = ty_of(f, g, x)
    if f.ty.kind.d[ty] != kind || run_elem(f, ty) != TY_F64() { return 0 }
    return x
}

fn row_element(f: Front, x: int, src: int, i: int) -> bool {
    if f.ast.k.d[x] != N_INDEX() || f.ast.rf.d[x] != 0 || f.ast.cv.d[x] != 0 || list_len(f.ast, f.ast.b.d[x]) != 1 { return false }
    return task_name(f, f.ast.a.d[x], rnum(f.ast.rf.d[src])) && names_index(f, list_at(f.ast, f.ast.b.d[x], 0), i)
}

fn implicit_rows(mut f: Front, mut g: Low, n: int) -> bool {
    if (f.va.target & 1) != 0 || g.s.ext.tasks.inside != 0 || g.s.ext.consts.run != 0 { return false }
    let body = f.ast.c.d[n]
    if block_size(f, body) != 3 { return false }
    let inner = block_at(f, body, 1)
    let dst = row_slice(f, g, n, K_MRUN())
    if dst == 0 { return false }
    let src = row_slice(f, g, inner, K_RUN())
    if src == 0 { return false }
    let add = only_statement(f, f.ast.c.d[inner])
    let last = block_at(f, body, 2)
    if f.ast.k.d[add] != N_ASSIGN() || f.ast.rf.d[add] != 0 || f.ast.b.d[add] != OP_ADD() || f.ast.rf.d[last] != 0 { return false }
    if !sum_between(f, g, block_at(f, body, 0), f.ast.a.d[add], last) || ty_of(f, g, f.ast.a.d[add]) != TY_F64() { return false }
    let i = par_index(f, n, 1)
    let j = par_index(f, inner, 1)
    if !row_element(f, f.ast.a.d[last], dst, i) { return false }
    let mul = f.ast.c.d[add]
    if !is_written_product(f, mul) || f.ast.rf.d[mul] != 0 || ty_of(f, g, mul) != TY_F64() { return false }
    let a = f.ast.b.d[mul]
    let b = f.ast.c.d[mul]
    if row_element(f, b, src, j) {
        if !row_coefficient(f, a, i, j) { return false }
    } else if !row_element(f, a, src, j) || !row_coefficient(f, b, i, j) { return false }
    if !par_fits(f, g, n, 1) || g.s.ext.tasks.sums != 0 { return false }
    g.m.pos = n
    let p = pl_through(f, g, pl(f, g, src))
    let q = pl_through(f, g, pl(f, g, dst))
    let input = run_seen(f, g, p)
    let output = run_seen(f, g, q)
    let rows = real(g, part(g, output, 1))
    let cols = real(g, part(g, input, 1))
    // Bound each index for the proof above, and require enough work
    // to amortise waking the pool and partitioning the rows.
    let enough = icmp(g, C_GE(), T_I64(), iop(g, O_MUL(), T_I64(), rows, cols), num(g, 1 << 18))
    let small = icmp(g, C_ULT(), T_I64(), iop(g, O_OR(), T_I64(), rows, cols), num(g, IMPLICIT_LIMIT()))
    let many = icmp(g, C_GE(), T_I64(), rows, num(g, 64))
    let fast = join_open(g, 0)
    let slow = join_open(g, 0)
    let done = join_open(g, 0)
    edge_pair(g, both_true(g, both_true(g, enough, small), many), fast, slow)
    join_close(g, fast)
    if g.dead == 0 {
        // Expose the write to the caller's copy analysis before capturing
        // the slice in the worker. Check the resulting addresses for overlap.
        mem_write(g, run_place(f, g, output, TY_F64(), num(g, 0)), 0, n)
        let out = real(g, part(g, run_seen(f, g, q), 0))
        let take = join_open(g, 0)
        edge_pair(g, product_apart(g, out, rows, part(g, input, 0), cols, 8), take, slow)
        join_close(g, take)
        if g.dead == 0 {
            let w = ints_push(g.s.w2, num(g, 0))
            ints_push(g.s.w2, rows)
            par_start(f, g, n, w, 1, PM_ROWS())
            g.s.w2.n = w
            mem_use_place(g, p, n)
            mem_use_place(g, q, n)
            edge_to(g, done, no_val())
        }
    }
    join_close(g, slow)
    matrix_for(f, g, n)
    edge_to(g, done, no_val())
    join_close(g, done)
    return true
}
