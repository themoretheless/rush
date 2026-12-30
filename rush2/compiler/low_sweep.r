// Consecutive applications of a pure rectangular transform.
// Each step replaces precisely the same cells, and never reads the
// output. The other cells are unchanged for the whole loop. Initialise
// one spare matrix, and alternate the two without copying between steps.

// A function taking just one matrix. Before the copy and the loops
// allow only names for its dimensions. No calls, clauses or conversions.
fn sweep_body(mut f: Front, mut g: Low, d: int, p: int, ty: int) -> bool {
    let b = dec(f.ast, f.de.node.d[d], R_BODY())
    let k = block_size(f, b) - 3
    if k < 1 || k > 2 || f.ast.k.d[b] != N_BLOCK() || f.ast.cv.d[b] != 0 { return false }
    let bind = block_at(f, b, k)
    let nests = block_at(f, b, k + 1)
    let out = f.ast.b.d[b]
    if f.ast.k.d[bind] != N_LET() || f.ast.k.d[nests] != N_FOR() || out == 0 { return false }
    let par = rnum(f.ast.rf.d[param_node(f, d, 0)])
    if !names_index(f, f.ast.c.d[bind], par) || !names_index(f, out, rnum(f.ast.rf.d[f.ast.a.d[bind]])) { return false }
    if ty_of(f, g, out) != ty || ty_of(f, g, f.ast.c.d[bind]) != ty { return false }
    let base = g.s.ac.base.d[g.s.act]
    g.s.vr.ty.d[base] = ty
    g.s.vr.pl.d[base] = p
    for i in irange(0, k) {
        let n = block_at(f, b, i)
        if f.ast.k.d[n] != N_LET() || f.ast.d.d[n] != 0 { return false }
        let pat = f.ast.a.d[n]
        if f.ast.k.d[pat] != P_BIND() || f.ast.b.d[pat] != 0 || rk(f.ast.rf.d[pat]) != RK_LOCAL() { return false }
        let x = f.ast.c.d[n]
        if f.ast.k.d[x] != N_INDEX() || !steady_end(f, g, x) || !names_index(f, f.ast.a.d[f.ast.a.d[x]], par) { return false }
        let dim = list_at(f.ast, f.ast.b.d[x], 0)
        if f.ast.a.d[dim] < 0 || f.ast.a.d[dim] > 1 { return false }
        let v = rnum(f.ast.rf.d[pat])
        if f.lo.mu.d[v] != 0 || cty(f, g, f.lo.ty.d[v]) != TY_INT() { return false }
        // Mark the name as bound for turned_range. Its value is
        // lowered by the ordinary statement walker below.
        g.s.vr.pl.d[var_row(f, g, v)] = p
    }
    return border_bind(f, g, bind, nests, true)
}

fn sweep_copy(mut f: Front, mut g: Low, p: int, ty: int, n: int) -> int {
    mem_use_place(g, p, n)
    let src = run_seen(f, g, part_place(f, g, p, 0))
    let count = part(g, src, 1)
    let buf = tensor_room(f, g, ty, count, n)
    border_part(g, part(g, buf, 0), part(g, src, 0), row_of_size(f, g, tensor_elem(f, ty)), num(g, 0), count)
    let w = ints_push(g.s.w2, tensor_dim(f, g, p, 0))
    ints_push(g.s.w2, tensor_dim(f, g, p, 1))
    let result = tensor_make(f, g, ty, buf, w, 1, 2, n)
    g.s.w2.n = w
    return result
}

fn sweep_run(mut f: Front, mut g: Low, d: int, p: int, n: int, lo: int, hi: int, ty: int) {
    let b = dec(f.ast, f.de.node.d[d], R_BODY())
    let k = block_size(f, b) - 3
    let dest = rnum(f.ast.rf.d[f.ast.a.d[block_at(f, b, k)]])
    let outer = block_at(f, b, k + 1)
    let end = join_open(g, 0)
    let start = join_open(g, 0)
    edge_pair(g, icmp(g, C_LT(), T_I64(), lo, hi), start, end)
    join_close(g, start)
    if g.dead == 0 {
        for i in irange(0, k) { st(f, g, block_at(f, b, i)) }
        let result = sweep_copy(f, g, p, ty, n)
        // The owner analysis must see the write to the old matrix,
        // so an earlier value or a view of it keeps a private copy.
        mem_write(g, part_place(f, g, p, 0), MF_BELOW(), n)
        let a = place_part(g, p, 0)
        let z = part(g, result, 0)
        // Both contain the original cells. Start in the one that
        // leaves the last result in the new, independently owned matrix.
        let odd = icmp(g, C_NE(), T_I64(), iop(g, O_AND(), T_I64(), iop(g, O_XOR(), T_I64(), lo, hi), num(g, 1)), num(g, 0))
        let pair = cur_new(g, 2)
        cur_set(g, pair, choose(g, odd, a, z))
        cur_set(g, pair + 1, choose(g, odd, z, a))
        let w = ints_push(g.w, pair)
        ints_push(g.w, pair + 1)
        let c = count_open(g, lo, hi, w)
        let x = g.cur.d[pair]
        let y = g.cur.d[pair + 1]
        let r = row(f, g, ty)
        let v = var_row(f, g, dest)
        g.s.vr.ty.d[v] = ty
        g.s.vr.pl.d[v] = place_val(g, val1(g, y), r, ty)
        g.s.vr.pl.d[g.s.ac.base.d[g.s.act]] = place_val(g, val1(g, x), r, ty)
        go(f, g, outer, 0)
        cur_set(g, pair, y)
        cur_set(g, pair + 1, x)
        count_close(g, c)
        mem_use_place(g, p, n)
        mem_use(g, result, n)
        assign_to(f, g, p, result, ty, n)
        edge_to(g, end, no_val())
    }
    join_close(g, end)
}

// for _ in lo..hi { grid = transform(grid) }
fn sweep_loop(mut f: Front, mut g: Low, n: int, lo: int, hi: int) -> bool {
    if g.dead == 1 || f.ast.d.d[n] != 0 || f.ast.k.d[f.ast.b.d[n]] != N_RANGE() { return false }
    let s = only_statement(f, f.ast.c.d[n])
    if f.ast.k.d[s] != N_ASSIGN() || f.ast.b.d[s] != 0 || f.ast.rf.d[s] != 0 { return false }
    let x = f.ast.a.d[s]
    let call = f.ast.c.d[s]
    if f.ast.k.d[x] != N_NAME() || rk(f.ast.rf.d[x]) != RK_LOCAL() || f.ast.cv.d[x] != 0 { return false }
    if f.ast.k.d[call] != N_CALL() || rk(f.ast.rf.d[call]) != RK_DECL() || f.ast.cv.d[call] != 0 { return false }
    let v = rnum(f.ast.rf.d[x])
    let args = f.ast.b.d[call]
    if list_len(f.ast, args) != 1 || !names_index(f, arg_expr(f, list_at(f.ast, args, 0)), v) { return false }
    if f.lo.kind.d[v] != LK_VAR() || f.lo.mu.d[v] == 0 || has_addr(g, v) || f.ast.at.d[f.lo.node.d[v]] >= f.ast.at.d[n] { return false }
    let ty = ty_of(f, g, x)
    if !is_tensor(f, ty) || tensor_rank(f, ty) != 2 || ty_of(f, g, call) != ty || !row_mem(g, row(f, g, ty)) { return false }
    let p = g.s.vr.pl.d[var_row(f, g, v)]
    if p < 0 || g.s.pl.k.d[p] != PW_CUR() || g.s.pl.who.d[p] < 0 { return false }
    let d = rnum(f.ast.rf.d[call])
    if f.de.kind.d[d] != D_FN() || f.de.own.d[d] != 0 || !has_body(f, d) || is_script(f, d) { return false }
    let decl = f.de.node.d[d]
    if info(f, d, I_NPAR()) != 1 || param_mut(f, d, 0) || fn_pars(f, d) != 0 { return false }
    if list_len(f.ast, dec(f.ast, decl, R_CLAUSES())) > 0 || list_len(f.ast, dec(f.ast, decl, R_ATTRS())) > 0 { return false }
    let a = act_new(f, g, d, 0, 0, 0 - 1)
    g.s.ac.at.d[a] = call
    let old = act_enter(g, a)
    let yes = sweep_body(f, g, d, p, ty)
    if yes { sweep_run(f, g, d, p, s, lo, hi, ty) }
    act_enter(g, old)
    return yes
}
