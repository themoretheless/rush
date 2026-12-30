// dst[i,j] = (src[i+a,j+b] + ... + ... + ...) * scale, four reads
// in that order. The rows and columns may be traversed either way.
// The original loops remain when the rectangles do not match, if any
// access could trap, if the buffers overlap, or if the kernel declines.
struct ShiftedSum {
    rows: int, cols: int, src: int, dst: int, scale: int, reads: int
}

// Past the last row/column without subtracting the margin. Only read an
// already bound dimension, so empty loops cannot cause an earlier trap.
fn shifted_end(f: Front, r: int) -> int {
    let n = border_end(f, r)
    if n == 0 || f.ast.cv.d[n] != 0 { return 0 }
    let kind = f.ast.k.d[n]
    return if kind == N_INT() || kind == N_NAME() { n } else { 0 }
}

// An offset fitting the margins, or -5. A written a - 1 must use the
// integer operator, not a call. Both margins are in 0..4.
fn shifted_by(f: Front, e: int, v: int, r: int) -> int {
    if names_index(f, e, v) { return 0 }
    if f.ast.k.d[e] != N_BIN() || f.ast.cv.d[e] != 0 || f.ast.rf.d[e] != 0 { return 0 - 5 }
    if !names_index(f, f.ast.b.d[e], v) { return 0 - 5 }
    let b = f.ast.c.d[e]
    if f.ast.k.d[b] != N_INT() || f.ast.cv.d[b] != 0 || f.ast.a.d[b] < 0 { return 0 - 5 }
    let k = f.ast.a.d[b]
    if f.ast.a.d[e] == OP_ADD() && k <= border_after(f, r) { return k }
    if f.ast.a.d[e] == OP_SUB() && k <= f.ast.a.d[f.ast.a.d[r]] { return 0 - k }
    return 0 - 5
}

fn shifted_shape(mut f: Front, mut g: Low, n: int, mut z: ShiftedSum) -> bool {
    let m = only_statement(f, f.ast.c.d[n])
    let x = turned_range(f, g, n)
    if x < 0 { return false }
    let y = turned_range(f, g, m)
    if y < 0 { return false }
    let s = only_statement(f, f.ast.c.d[m])
    if f.ast.k.d[s] != N_ASSIGN() || f.ast.rf.d[s] != 0 || f.ast.b.d[s] != 0 { return false }
    let to = f.ast.a.d[s]
    let direct = factor_is(f, g, to, x, y, TY_F64())
    if !direct && !factor_is(f, g, to, y, x, TY_F64()) { return false }
    z.dst = f.ast.a.d[to]
    if f.ast.rf.d[to] != 0 || f.ast.cv.d[z.dst] != 0 || tensor_rank(f, ty_under(f, g, z.dst)) != 2 { return false }
    let i = if direct { x } else { y }
    let j = if direct { y } else { x }
    z.rows = f.ast.b.d[if direct { n } else { m }]
    z.cols = f.ast.b.d[if direct { m } else { n }]
    if shifted_end(f, z.rows) == 0 || shifted_end(f, z.cols) == 0 { return false }
    let mul = f.ast.c.d[s]
    if f.ast.k.d[mul] != N_BIN() || f.ast.a.d[mul] != OP_MUL() || f.ast.cv.d[mul] != 0 || f.ast.rf.d[mul] != 0 { return false }
    z.scale = f.ast.c.d[mul]
    if ty_of(f, g, z.scale) != TY_F64() || f.ast.cv.d[z.scale] != 0 { return false }
    if f.ast.k.d[z.scale] != N_FLOAT() {
        let rf = f.ast.rf.d[z.scale]
        if f.ast.k.d[z.scale] != N_NAME() || rk(rf) != RK_LOCAL() { return false }
        if f.lo.mu.d[rnum(rf)] != 0 || loop_names(f, g, rnum(rf)) { return false }
    }
    // Walk from the last addend towards the first. Keep the two
    // displacements per addend on the temporary stack.
    mut a = f.ast.b.d[mul]
    for k in irange(0, 4) {
        mut v = a
        if k != 3 {
            if f.ast.k.d[a] != N_BIN() || f.ast.a.d[a] != OP_ADD() || f.ast.cv.d[a] != 0 || f.ast.rf.d[a] != 0 { return false }
            v = f.ast.c.d[a]
            a = f.ast.b.d[a]
        }
        if f.ast.k.d[v] != N_INDEX() || f.ast.cv.d[v] != 0 || f.ast.rf.d[v] != 0 || tensor_elem_of(f, g, v) != TY_F64() { return false }
        let src = f.ast.a.d[v]
        if f.ast.cv.d[src] != 0 || tensor_rank(f, ty_under(f, g, src)) != 2 || f.ast.rf.d[src] == f.ast.rf.d[z.dst] { return false }
        if k == 0 { z.src = src } else if f.ast.rf.d[src] != f.ast.rf.d[z.src] { return false }
        let subs = f.ast.b.d[v]
        if list_len(f.ast, subs) != 2 { return false }
        let dr = shifted_by(f, list_at(f.ast, subs, 0), i, z.rows)
        let dc = shifted_by(f, list_at(f.ast, subs, 1), j, z.cols)
        if dr < 0 - 4 || dc < 0 - 4 { return false }
        ints_push(g.s.wk, dr)
        ints_push(g.s.wk, dc)
    }
    return true
}

fn shifted_pointer(mut g: Low, base: int, stride: int, r: int, c: int) -> int {
    let at = iop(g, O_ADD(), T_I64(), iop(g, O_MUL(), T_I64(), stride, num(g, r)), num(g, c * 8))
    return iop(g, O_ADD(), T_I64(), real(g, base), at)
}

fn shifted_loops(mut f: Front, mut g: Low, n: int) -> bool {
    if (f.va.target & 1) != 0 { return false }
    mut z = ShiftedSum { rows: 0, cols: 0, src: 0, dst: 0, scale: 0, reads: g.s.wk.n }
    if !shifted_shape(f, g, n, z) { g.s.wk.n = z.reads ; return false }
    g.m.pos = n
    let p = pl_through(f, g, pl(f, g, z.src))
    let q = pl_through(f, g, pl(f, g, z.dst))
    let h = product_end(f, g, shifted_end(f, z.rows))
    let w = product_end(f, g, shifted_end(f, z.cols))
    let top = f.ast.a.d[f.ast.a.d[z.rows]]
    let left = f.ast.a.d[f.ast.a.d[z.cols]]
    let dy = top + border_after(f, z.rows)
    let dx = left + border_after(f, z.cols)
    let src = run_seen(f, g, part_place(f, g, p, 0))
    let dst = run_seen(f, g, part_place(f, g, q, 0))
    // At most four million cells in one streaming section. Establish
    // that h*w fits before relying on the product, including for views.
    let cells = iop(g, O_MUL(), T_I64(), h, w)
    let small = icmp(g, C_ULT(), T_I64(), iop(g, O_OR(), T_I64(), h, w), num(g, 1 << 31))
    let size = icmp(g, C_ULE(), T_I64(), iop(g, O_SUB(), T_I64(), cells, num(g, 12288)), num(g, (1 << 22) - 12288))
    let rows = icmp(g, C_GT(), T_I64(), h, num(g, dy))
    let cols = icmp(g, C_GE(), T_I64(), w, num(g, dx + 96))
    mut ok = both_true(g, both_true(g, small, size), both_true(g, rows, cols))
    for k in irange(0, 2) {
        let place = if k == 0 { p } else { q }
        ok = both_true(g, ok, icmp(g, C_EQ(), T_I64(), tensor_dim(f, g, place, 0), h))
        ok = both_true(g, ok, icmp(g, C_EQ(), T_I64(), tensor_dim(f, g, place, 1), w))
        ok = both_true(g, ok, icmp(g, C_EQ(), T_I64(), part(g, if k == 0 { src } else { dst }, 1), cells))
    }
    let fast = join_open(g, 0)
    let slow = join_open(g, 0)
    let done = join_open(g, 0)
    edge_pair(g, ok, fast, slow)
    join_close(g, fast)
    if g.dead == 0 {
        mem_write(g, run_place(f, g, dst, TY_F64(), num(g, 0)), 0, n)
        let out = real(g, part(g, run_seen(f, g, part_place(f, g, q, 0)), 0))
        let base = real(g, part(g, src, 0))
        let take = join_open(g, 0)
        edge_pair(g, product_apart(g, out, cells, base, cells, 8), take, slow)
        join_close(g, take)
        if g.dead == 0 {
            let r = slot_new(g, 72, 16)
            let stride = iop(g, O_MUL(), T_I64(), w, num(g, 8))
            put_store(g, r, 0 - 1, 0, M_I64(), iop(g, O_SUB(), T_I64(), h, num(g, dy)))
            put_store(g, r, 0 - 1, 8, M_I64(), iop(g, O_SUB(), T_I64(), w, num(g, dx)))
            put_store(g, r, 0 - 1, 16, M_I64(), stride)
            put_store(g, r, 0 - 1, 24, M_I64(), shifted_pointer(g, out, stride, top, left))
            for k in irange(0, 4) {
                let at = z.reads + 2 * (3 - k)
                let ptr = shifted_pointer(g, base, stride, top + g.s.wk.d[at], left + g.s.wk.d[at + 1])
                put_store(g, r, 0 - 1, 32 + k * 8, M_I64(), ptr)
            }
            put_store(g, r, 0 - 1, 64, M_F64(), part(g, ex(f, g, z.scale), 0))
            let used = rt_call1_of(g, "rt_shifted_sum_f64", r)
            mem_use_place(g, p, n)
            mem_use_place(g, q, n)
            edge_pair(g, icmp(g, C_NE(), T_I64(), used, num(g, 0)), done, slow)
        }
    }
    g.s.wk.n = z.reads
    join_close(g, slow)
    matrix_for(f, g, n)
    edge_to(g, done, no_val())
    join_close(g, done)
    return true
}
