// A matrix copied immediately before every cell in a rectangle is
// replaced. Only the border must be copied. The two loops still run
// normally, including all index and arithmetic checks. As for turned_loops,
// the expression must not read the destination.

fn border_end(f: Front, r: int) -> int {
    let a = f.ast.a.d[r]
    if f.ast.k.d[a] != N_INT() || f.ast.a.d[a] < 0 || f.ast.a.d[a] > 4 { return 0 }
    let b = f.ast.b.d[r]
    if f.ast.k.d[b] != N_BIN() { return b }
    let off = f.ast.c.d[b]
    if f.ast.a.d[b] != OP_SUB() || f.ast.k.d[off] != N_INT() || f.ast.a.d[off] < 0 || f.ast.a.d[off] > 4 { return 0 }
    return f.ast.b.d[b]
}

fn border_after(f: Front, range: int) -> int {
    let b = f.ast.b.d[range]
    return if f.ast.k.d[b] == N_BIN() { f.ast.a.d[f.ast.c.d[b]] } else { 0 }
}

// Copy count elements starting at at in both buffers.
fn border_part(mut g: Low, to: int, from: int, size: int, at: int, count: int) {
    if g.dead == 1 { return }
    let offset = iop(g, O_MUL(), T_I64(), at, num(g, size))
    let dst = iop(g, O_ADD(), T_I64(), to, offset)
    let src = iop(g, O_ADD(), T_I64(), from, offset)
    let n = iop(g, O_MUL(), T_I64(), count, num(g, size))
    emit(g.m, O_MCOPY(), T_NONE(), real(g, dst), real(g, src), real(g, n), 0, 0)
}

fn border_copy(mut f: Front, mut g: Low, n: int, ty: int, rr: int, cr: int) -> int {
    let q = pl_through(f, g, pl(f, g, f.ast.c.d[n]))
    mem_use_place(g, q, n)
    let h = tensor_dim(f, g, q, 0)
    let w = tensor_dim(f, g, q, 1)
    let old = run_seen(f, g, part_place(f, g, q, 0))
    let from = part(g, old, 0)
    let count = part(g, old, 1)
    let items = tensor_room(f, g, ty, count, n)
    let to = part(g, items, 0)
    let size = row_of_size(f, g, tensor_elem(f, ty))
    let top = f.ast.a.d[f.ast.a.d[rr]]
    let bottom = border_after(f, rr)
    let left = f.ast.a.d[f.ast.a.d[cr]]
    let right = border_after(f, cr)
    // Only read the immutable upper bounds here. In particular do not
    // evaluate any checked subtraction earlier than in the source.
    let rows = num_of_any(f, g, border_end(f, rr))
    let cols = num_of_any(f, g, border_end(f, cr))
    let dims = both_true(g, icmp(g, C_EQ(), T_I64(), rows, h), icmp(g, C_EQ(), T_I64(), cols, w))
    let inside = both_true(g, icmp(g, C_GT(), T_I64(), h, num(g, top + bottom)), icmp(g, C_GT(), T_I64(), w, num(g, left + right)))
    // A view can carry a shape supplied separately from its storage.
    // Prove both the product and every border offset fit the original list.
    let small = icmp(g, C_ULT(), T_I64(), iop(g, O_OR(), T_I64(), h, w), num(g, 1 << 31))
    let covered = icmp(g, C_EQ(), T_I64(), count, iop(g, O_MUL(), T_I64(), h, w))
    let safe = both_true(g, small, covered)
    let rim = join_open(g, 0)
    let all = join_open(g, 0)
    let end = join_open(g, 0)
    edge_pair(g, both_true(g, safe, both_true(g, dims, inside)), rim, all)
    join_close(g, all)
    border_part(g, to, from, size, num(g, 0), count)
    edge_to(g, end, no_val())
    join_close(g, rim)
    if g.dead == 0 {
        if top + left > 0 {
            let head = iop(g, O_ADD(), T_I64(), iop(g, O_MUL(), T_I64(), w, num(g, top)), num(g, left))
            border_part(g, to, from, size, num(g, 0), head)
        }
        // The last few elements of one row and first of the next are adjacent.
        if left + right > 0 {
            let c = count_open(g, num(g, top + 1), iop(g, O_SUB(), T_I64(), h, num(g, bottom)), g.w.n)
            let at = iop(g, O_SUB(), T_I64(), iop(g, O_MUL(), T_I64(), count_at(g, c), w), num(g, right))
            border_part(g, to, from, size, at, num(g, left + right))
            count_close(g, c)
        }
        if bottom + right > 0 {
            let tail = iop(g, O_ADD(), T_I64(), iop(g, O_MUL(), T_I64(), w, num(g, bottom)), num(g, right))
            border_part(g, to, from, size, iop(g, O_SUB(), T_I64(), count, tail), tail)
        }
        edge_to(g, end, no_val())
    }
    join_close(g, end)
    let mark = ints_push(g.s.w2, h)
    ints_push(g.s.w2, w)
    let v = tensor_make(f, g, ty, items, mark, 1, 2, n)
    g.s.w2.n = mark
    return v
}

// mut b = a followed by two simple loops with b[i, j] = e as their
// only statement. Either loop can be outermost.
fn border_bind(mut f: Front, mut g: Low, n: int, outer: int, check: bool) -> bool {
    if f.ast.k.d[n] != N_LET() || f.ast.d.d[n] != 0 || f.ast.k.d[outer] != N_FOR() { return false }
    let p = f.ast.a.d[n]
    let src = f.ast.c.d[n]
    if f.ast.k.d[p] != P_BIND() || f.ast.b.d[p] != 0 || rk(f.ast.rf.d[p]) != RK_LOCAL() || f.ast.c.d[p] == 0 { return false }
    if f.ast.k.d[src] != N_NAME() || rk(f.ast.rf.d[src]) != RK_LOCAL() || f.ast.cv.d[src] != 0 { return false }
    let ty = ty_of(f, g, src)
    if !is_tensor(f, ty) || tensor_rank(f, ty) != 2 { return false }
    let e = tensor_elem(f, ty)
    if e != TY_F32() && e != TY_F64() { return false }
    let dest = rnum(f.ast.rf.d[p])
    if f.lo.mu.d[dest] == 0 || cty(f, g, f.lo.ty.d[dest]) != ty { return false }
    let inner = only_statement(f, f.ast.c.d[outer])
    let i = turned_range(f, g, outer)
    let j = turned_range(f, g, inner)
    if i < 0 || j < 0 { return false }
    let a = f.ast.b.d[outer]
    let b = f.ast.b.d[inner]
    for k in irange(0, 2) {
        let d = border_end(f, if k == 0 { a } else { b })
        if d == 0 || f.ast.k.d[d] != N_NAME() || rk(f.ast.rf.d[d]) != RK_LOCAL() || ty_of(f, g, d) != TY_INT() { return false }
        let x = rnum(f.ast.rf.d[d])
        if x == i || x == j || x == dest || f.lo.mu.d[x] != 0 { return false }
    }
    let s = only_statement(f, f.ast.c.d[inner])
    if f.ast.k.d[s] != N_ASSIGN() || f.ast.b.d[s] != 0 || f.ast.rf.d[s] != 0 { return false }
    let to = f.ast.a.d[s]
    let direct = factor_is(f, g, to, i, j, e)
    if !direct && !factor_is(f, g, to, j, i, e) { return false }
    if !names_index(f, f.ast.a.d[to], dest) || !turned_value(f, g, f.ast.c.d[s], f.ast.rf.d[p], i, j, e) { return false }
    if check { return true }
    g.m.pos = n
    let v = border_copy(f, g, n, ty, if direct { a } else { b }, if direct { b } else { a })
    if g.dead == 0 { var_bind_new(f, g, dest, v, ty, f.lo.mu.d[dest], n) }
    return true
}
