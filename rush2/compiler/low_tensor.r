// Tensors: elements by several indices, and definitions in index notation, let c[i, j] = e (docs/lanes.md, section 4).
//
// A tensor is the structure Tensor of std/core/tensor.rush: items = its elements row by row, shape = how many there are along each dimension.
// A definition is a nest of loops, the last index innermost, that fills new memory from front to back. Sums in e follow the rules of
// low_acc.r, so they have the bits of the same loops written by hand. `par let` has the same meaning and runs in one task so far.

fn tensor_elem(f: Front, ty: int) -> int { return ty_head(f.ty, ty_arg(f, ty, 0)) }

// Dimension i of the tensor in place q
fn tensor_dim(mut f: Front, mut g: Low, q: int, i: int) -> int {
    if g.dead == 1 { return num(g, 0) }
    let s = part_place(f, g, q, 1)
    let p = place_elem(g, place_addr(g, place_open(g, s)), num(g, i), row(f, g, TY_INT()), TY_INT(), g.s.pl.way.d[s])
    return real(g, part(g, place_read(g, p), 0))
}

// The dimension that type parameter t stands for: a parameter of the function (or of the one around a closure) has it in its type
fn dim_of_arg(mut f: Front, mut g: Low, t: int, n: int) -> int {
    mut a = g.s.act
    while a >= 0 {
        let d = g.s.ac.d.d[a]
        if g.s.ac.clo.d[a] == 0 && f.de.kind.d[d] == D_FN() {
            let ps = dec(f.ast, f.de.node.d[d], R_PARAMS())
            for i in irange(0, list_len(f.ast, ps)) {
                let at = dim_in_type(f, tl_at(f.ty, info(f, d, I_PARAMS()), i), t)
                let rf = f.ast.rf.d[list_at(f.ast, ps, i)]
                let v = rnum(rf)
                if at >= 0 && rk(rf) == RK_LOCAL() { return tensor_dim(f, g, pl_through(f, g, g.s.vr.pl.d[var_row(f, g, v)]), at) }
            }
        }
        a = g.s.ac.up.d[a]
    }
    low_err(f, g, 901, n)
    say(f, "the size this name stands for is only known when the program runs, and no parameter of the function has it in its shape")
    return num(g, 0)
}
// Position of parameter t among the dimensions of a tensor type, -1 = it is not there
fn dim_in_type(f: Front, ty: int, t: int) -> int {
    let h = if f.ty.kind.d[ty] == K_MUT() { f.ty.a.d[ty] } else { ty }
    if !is_tensor(f, h) { return 0 - 1 }
    let dims = ty_arg(f, h, 1)
    if f.ty.kind.d[dims] != K_DIMS() { return 0 - 1 }
    for i in irange(0, tl_len(f.ty, f.ty.a.d[dims])) { if tl_at(f.ty, f.ty.a.d[dims], i) == t { return i } }
    return 0 - 1
}

// The place of a[i, k]
fn pl_tensor(mut f: Front, mut g: Low, n: int) -> int {
    let q = pl_through(f, g, pl(f, g, f.ast.a.d[n]))
    let at = tensor_number(f, g, n, q)
    let v = run_seen(f, g, part_place(f, g, q, 0))
    let h = tensor_head(f, g, f.ast.a.d[n])
    if h < 0 || g.dead == 1 { return run_place(f, g, v, tensor_elem(f, g.s.pl.ty.d[q]), at) }
    let w = val2(g, g.s.ext.sums.heads.d[h + 1], g.s.ext.sums.heads.d[h + 2])
    hold_set(g, w, holder(g, v), hold_path(g, v), hold_way(g, v))
    return run_place(f, g, w, tensor_elem(f, g.s.pl.ty.d[q]), at)
}
// The same for a packed format, as a value: element `at % block` of block `at / block`
fn ex_packed(mut f: Front, mut g: Low, n: int) -> int {
    let q = pl_through(f, g, pl(f, g, f.ast.a.d[n]))
    let k = tensor_elem(f, g.s.pl.ty.d[q])
    let at = tensor_number(f, g, n, q)
    let to = fn_real(f, g, rnum(f.ast.rf.d[n]), ctl(f, g, f.ast.xt.d[n]))
    if g.dead == 1 || to < 0 { return none_of(f, g, TY_F32()) }
    // Its own types first: block_of asks for another function
    let args = g.s.real
    let size = real(g, block_of(f, g, k, n))
    let c = cl_open(f, g, to, args, n)
    let p = run_place(f, g, run_seen(f, g, part_place(f, g, q, 0)), k, iop(g, O_SDIV(), T_I64(), real(g, at), size))
    cl_self(f, g, c, place_get(f, g, p, n), k, n)
    cl_val(f, g, c, 1, val1(g, iop(g, O_SREM(), T_I64(), real(g, at), size)), TY_INT(), n)
    return cl_go(f, g, c, 0 - 1)
}
// Is n a part of a tensor: t[i], t[i, a..b], t[a..b]?
fn is_piece(mut f: Front, mut g: Low, n: int) -> bool {
    return f.ast.k.d[n] == N_INDEX() && f.ast.rf.d[n] == 0 && is_tensor(f, ty_under(f, g, f.ast.a.d[n])) && is_tensor(f, ty_of(f, g, n))
}
// Such a part sees the elements where they lie: numbers for the first dimensions, then at most one range, all of the others. As a value it is
// a second name for the list of elements, which the analysis copies when somebody changes them. As a place (t[k] = u, mut t[k]) it stands for
// the tensor itself: what is written there is written to the tensor
fn tensor_piece(mut f: Front, mut g: Low, n: int, place: bool) -> int {
    let q = pl_through(f, g, pl(f, g, f.ast.a.d[n]))
    let from = g.s.pl.ty.d[q]
    let e = tensor_elem(f, from)
    let list = f.ast.b.d[n]
    let given = list_len(f.ast, list)
    let rank = tensor_rank(f, from)
    let w = g.s.w2.n
    mut at = num(g, 0)
    mut each = num(g, 1)                 // elements of the part behind the dimensions seen so far
    for i in irange(0, given) {
        let x = list_at(f.ast, list, i)
        let len = tensor_dim(f, g, q, i)
        mut a = 0
        if f.ast.k.d[x] == N_RANGE() {
            // Behind a range only whole dimensions keep the elements together
            if i + 1 < given { later(f, g, "a part of a tensor with a range in front of other indices", n) }
            a = if f.ast.a.d[x] == 0 { num(g, 0) } else { ex_bound(f, g, f.ast.a.d[x], len) }
            mut b = if f.ast.b.d[x] == 0 { len } else { ex_bound(f, g, f.ast.b.d[x], len) }
            if f.ast.c.d[x] == 1 && f.ast.b.d[x] != 0 { b = iop(g, O_ADD(), T_I64(), b, num(g, 1)) }
            part_check(f, g, n, a, b, len)
            ints_push(g.s.w2, if g.dead == 1 { 0 } else { real(g, iop(g, O_SUB(), T_I64(), b, a)) })
        } else {
            a = ex_bound(f, g, x, len)
            index_check(f, g, n, a, len)
        }
        if g.dead == 0 { at = iop(g, O_ADD(), T_I64(), iop(g, O_MUL(), T_I64(), real(g, at), len), real(g, a)) }
    }
    let ty = ty_of(f, g, n)
    if g.dead == 1 { g.s.w2.n = w ; return none_of(f, g, ty) }
    if f.ast.k.d[list_at(f.ast, list, given - 1)] == N_RANGE() { each = g.s.w2.d[w] }
    mut skip = num(g, 1)
    for k in irange(given, rank) {
        let size = tensor_dim(f, g, q, k)
        ints_push(g.s.w2, size)
        skip = iop(g, O_MUL(), T_I64(), skip, size)
    }
    let v = run_seen(f, g, part_place(f, g, q, 0))
    let items = val_new(g, 3)
    part_set(g, items, 0, run_address(f, g, v, e, iop(g, O_MUL(), T_I64(), real(g, at), skip)))
    part_set(g, items, 1, iop(g, O_MUL(), T_I64(), each, skip))
    part_set(g, items, 2, num(g, 0))
    if !place { hold_as(g, items, v) ; hold_list(g, items, v) }
    if holder(g, items) >= 0 { hold_set(g, items, holder(g, items), hold_path(g, items), bor(hold_way(g, items), MF_PART())) }
    let t = tensor_make(f, g, ty, items, w, 1, tensor_rank(f, ty), n)
    g.s.w2.n = w
    if place && g.dead == 0 && t != no_val() { hold_set(g, t, g.s.pl.who.d[q], g.s.pl.path.d[q], g.s.pl.way.d[q]) }
    return t
}
// t[a..b] = u: the elements of u take the place of those of the part; the sizes are compared
fn piece_put(mut f: Front, mut g: Low, p: int, v: int, vty: int, n: int) {
    let ty = ty_of(f, g, p)
    let to = place_val(g, tensor_piece(f, g, p, true), row(f, g, ty), ty)
    if g.dead == 1 { return }
    let q = place_val(g, v, row(f, g, vty), vty)
    for i in irange(0, tensor_rank(f, ty)) { if g.dead == 0 { must(g, icmp(g, C_EQ(), T_I64(), tensor_dim(f, g, to, i), tensor_dim(f, g, q, i)), site_at(f, g, 10, n)) } }
    if g.dead == 1 { return }
    let a = run_seen(f, g, part_place(f, g, to, 0))
    let b = run_seen(f, g, part_place(f, g, q, 0))
    let e = tensor_elem(f, ty)
    mem_use(g, b, n)
    mem_write(g, run_place(f, g, a, e, num(g, 0)), 0, n)
    emit(g.m, O_MCOPY(), T_NONE(), real(g, part(g, a, 0)), real(g, part(g, b, 0)), real(g, iop(g, O_MUL(), T_I64(), part(g, a, 1), num(g, row_of_size(f, g, e)))), 0, 0)
}
// How many elements a block of the packed format k has
fn block_of(mut f: Front, mut g: Low, k: int, n: int) -> int {
    let d = member_find(f, f.lang.d[LANG_PACKED()], name_of_str(f.nm, "block"))
    let to = if d == 0 { 0 - 1 } else { fn_real(f, g, d, tl_one(f.ty, k)) }
    if to < 0 { ice(f, g, "a packed format without its block", n) ; return num(g, 1) }
    return part(g, call_with(f, g, to, g.s.real, 0, 0, 0, 0), 0)
}
// The number of an element among all, from its indices; every index is checked against its own dimension
fn tensor_number(mut f: Front, mut g: Low, n: int, q: int) -> int {
    let h = tensor_head(f, g, f.ast.a.d[n])
    let list = f.ast.b.d[n]
    mut at = num(g, 0)
    for i in irange(0, list_len(f.ast, list)) {
        let len = if h >= 0 { g.s.ext.sums.heads.d[h + 3 + i] } else { tensor_dim(f, g, q, i) }
        let x = ex_bound(f, g, list_at(f.ast, list, i), len)
        index_check(f, g, n, x, len)
        if g.dead == 0 { at = if i == 0 { x } else { iop(g, O_ADD(), T_I64(), iop(g, O_MUL(), T_I64(), real(g, at), len), real(g, x)) } }
    }
    return at
}

// ---- heads of tensors in front of loops --------------------------------------------------------------------------------------------------------
// A loop reads address and sizes of the tensors it indexes once, in front of its first round: a store to an element could change them as far
// as the optimiser knows. Rows: row of the variable, address, number of elements, up to 8 sizes
fn HD_ROW() -> int { return 11 }
fn head_find(g: Low, r: int) -> int {
    mut i = g.s.ext.sums.heads.n - HD_ROW()
    while i >= 0 { if g.s.ext.sums.heads.d[i] == r { return i } ; i -= HD_ROW() }
    return 0 - 1
}
fn tensor_head(mut f: Front, mut g: Low, o: int) -> int {
    if g.s.ext.sums.heads.n == 0 || f.ast.k.d[o] != N_NAME() || rk(f.ast.rf.d[o]) != RK_LOCAL() { return 0 - 1 }
    return head_find(g, var_row(f, g, rnum(f.ast.rf.d[o])))
}
fn tensor_heads_end(mut g: Low, mark: int) { g.s.ext.sums.heads.n = mark }

fn tensor_heads(mut f: Front, mut g: Low, n: int) -> int {
    let mark = g.s.ext.sums.heads.n
    let base = g.s.ext.sums.look.n
    // First the variables that are indexed, then those that stand anywhere else
    mut i = base
    let found = g.s.wk.n
    kids(f.ast, g.s.ext.sums.look, n)
    while i < g.s.ext.sums.look.n {
        let x = g.s.ext.sums.look.d[i]
        kids(f.ast, g.s.ext.sums.look, x)
        if f.ast.k.d[x] == N_INDEX() && f.ast.rf.d[x] == 0 { if head_wanted(f, g, f.ast.a.d[x], n) { ints_push(g.s.wk, rnum(f.ast.rf.d[f.ast.a.d[x]])) } }
        i += 1
    }
    for k in irange(found, g.s.wk.n) {
        let v = g.s.wk.d[k]
        mut fine = g.dead == 0
        for j in irange(found, k) { if g.s.wk.d[j] == v { fine = false } }
        if fine && !head_steady(f, g, v, base) { fine = false }
        if fine { head_read(f, g, v) }
    }
    g.s.wk.n = found
    g.s.ext.sums.look.n = base
    return mark
}
// Is o a tensor that exists in front of loop n and whose elements have a type of the machine?
fn head_wanted(mut f: Front, mut g: Low, o: int, n: int) -> bool {
    if f.ast.k.d[o] != N_NAME() || rk(f.ast.rf.d[o]) != RK_LOCAL() || f.ast.cv.d[o] != 0 { return false }
    if !is_tensor(f, ty_under(f, g, o)) { return false }
    let at = f.lo.node.d[rnum(f.ast.rf.d[o])]
    if f.ast.at.d[at] >= f.ast.at.d[n] && f.ast.to.d[at] <= f.ast.to.d[n] { return false }
    return tensor_rank(f, ty_under(f, g, o)) <= 8 && g.s.vr.pl.d[var_row(f, g, rnum(f.ast.rf.d[o]))] >= 0
}
// Nothing in the loop may give the variable another tensor: one that can change is only used in front of an index
fn head_steady(mut f: Front, mut g: Low, v: int, base: int) -> bool {
    if f.lo.mu.d[v] == 0 && ty_kind(f, g.s.vr.ty.d[var_row(f, g, v)]) != K_MUT() { return true }
    mut names = 0
    mut indexed = 0
    for i in irange(base, g.s.ext.sums.look.n) {
        let x = g.s.ext.sums.look.d[i]
        if f.ast.k.d[x] == N_NAME() && f.ast.rf.d[x] == ref_make(RK_LOCAL(), v) { names += 1 }
        // A closure made in front of the loop may change what it knows
        if f.ast.k.d[x] == N_CALL() { let called = f.ast.a.d[x] ; if f.ast.k.d[called] == N_NAME() { if rk(f.ast.rf.d[called]) == RK_LOCAL() { return false } } }
        if f.ast.k.d[x] == N_INDEX() && f.ast.rf.d[x] == 0 {
            let o = f.ast.a.d[x]
            if f.ast.k.d[o] == N_NAME() && f.ast.rf.d[o] == ref_make(RK_LOCAL(), v) { indexed += 1 }
        }
    }
    return names == indexed
}
fn head_read(mut f: Front, mut g: Low, v: int) {
    let r = var_row(f, g, v)
    if head_find(g, r) >= 0 { return }
    let q = pl_through(f, g, g.s.vr.pl.d[r])
    let s = run_seen(f, g, part_place(f, g, q, 0))
    let at = g.s.ext.sums.heads.n
    for i in irange(0, HD_ROW()) { ints_push(g.s.ext.sums.heads, 0) }
    g.s.ext.sums.heads.d[at + 1] = real(g, part(g, s, 0))
    g.s.ext.sums.heads.d[at + 2] = real(g, part(g, s, 1))
    for d in irange(0, tensor_rank(f, g.s.pl.ty.d[q])) { g.s.ext.sums.heads.d[at + 3 + d] = tensor_dim(f, g, q, d) }
    g.s.ext.sums.heads.d[at] = r
}

// ---- definitions ---------------------------------------------------------------------------------------------------------------------------
fn do_tlet(mut f: Front, mut g: Low, n: int) {
    let v = rnum(f.ast.rf.d[n])
    let ty = cty(f, g, f.lo.ty.d[v])
    let list = f.ast.b.d[n]
    let many = list_len(f.ast, list)
    let e = tensor_elem(f, ty)
    let soft = f.ast.k.d[f.ast.c.d[n]] == N_REDUCE() && f.ast.a.d[f.ast.c.d[n]] == NM_SOFTMAX() && f.ast.cv.d[f.ast.c.d[n]] == 0
    if !soft && holds_softmax(f, f.ast.c.d[n]) { later(f, g, "softmax inside of another expression", n) ; return }
    // How many there are along each dimension; the checker saw to it that ranges begin with 0
    let w = g.s.w2.n
    mut count = num(g, 1)
    for i in irange(0, many) {
        let r = over_range(f, g, list_at(f.ast, list, i))
        if g.dead == 1 { g.s.w2.n = w ; var_bind_new(f, g, v, none_of(f, g, ty), ty, 0, n) ; return }
        let to = real(g, part(g, r, 1))
        let size = choose(g, icmp(g, C_GT(), T_I64(), to, num(g, 0)), to, num(g, 0))
        ints_push(g.s.w2, real(g, size))
        ints_push(g.s.w2, 0)
        g.m.pos = n
        count = if i == 0 { size } else { ar_exact(f, g, n, OP_MUL(), TY_INT(), real(g, count), real(g, size)) }
    }
    let items = tensor_room(f, g, ty, count, n)
    let base = part(g, items, 0)
    let mark = tensor_heads(f, g, n)
    if soft { soft_outer(f, g, n, w, 0, real(g, base), e) }
    else if !product_kernel(f, g, n, w, real(g, base), e) { tensor_loop(f, g, n, w, 0, num(g, 0), real(g, base), e) }
    g.m.pos = n
    tensor_heads_end(g, mark)
    let all = tensor_make(f, g, ty, items, w, 2, many, n)
    g.s.w2.n = w
    var_bind_new(f, g, v, all, ty, f.lo.mu.d[v], n)
}

// The loops over the indices from number i on; `at` = number of the element that the indices before lead to
fn tensor_loop(mut f: Front, mut g: Low, n: int, w: int, i: int, at: int, base: int, e: int) {
    if g.dead == 1 { return }
    let list = f.ast.b.d[n]
    if i == list_len(f.ast, list) {
        let x = f.ast.c.d[n]
        let v = ex(f, g, x)
        if g.dead == 0 { place_set(f, g, place_elem(g, base, at, row(f, g, e), e, 0), v, e, x) }
        return
    }
    let size = g.s.w2.d[w + 2 * i]
    let c = count_open(g, num(g, 0), size, g.w.n)
    let k = count_at(g, c)
    let r = var_row(f, g, rnum(f.ast.rf.d[list_at(f.ast, list, i)]))
    g.s.vr.ty.d[r] = TY_INT()
    g.s.vr.pl.d[r] = place_val(g, val1(g, k), row(f, g, TY_INT()), TY_INT())
    if g.dead == 0 { tensor_loop(f, g, n, w, i + 1, if i == 0 { k } else { iop(g, O_ADD(), T_I64(), iop(g, O_MUL(), T_I64(), real(g, at), size), k) }, base, e) }
    count_close(g, c)
}

// ---- softmax -----------------------------------------------------------------------------------------------------------------------------------
// let p[i, j] = softmax[j](e): m = the greatest e, x = exp(e - m), s = the sum of x, then x * (1 / s) with one division for each run. The
// result itself holds what is computed so far. The second number of an index in g.s.w2 is its value now
fn is_soft(f: Front, n: int, i: int) -> bool {
    let list = f.ast.b.d[f.ast.c.d[n]]
    let v = f.ast.rf.d[list_at(f.ast, f.ast.b.d[n], i)]
    for q in irange(0, list_len(f.ast, list)) { if f.ast.rf.d[list_at(f.ast, list, q)] == v { return true } }
    return false
}
fn soft_bind(mut f: Front, mut g: Low, n: int, w: int, i: int, k: int) {
    g.s.w2.d[w + 2 * i + 1] = k
    let r = var_row(f, g, rnum(f.ast.rf.d[list_at(f.ast, f.ast.b.d[n], i)]))
    g.s.vr.ty.d[r] = TY_INT()
    g.s.vr.pl.d[r] = place_val(g, val1(g, k), row(f, g, TY_INT()), TY_INT())
}
fn soft_place(mut f: Front, mut g: Low, n: int, w: int, base: int, e: int) -> int {
    mut at = g.s.w2.d[w + 1]
    for i in irange(1, list_len(f.ast, f.ast.b.d[n])) { at = iop(g, O_ADD(), T_I64(), iop(g, O_MUL(), T_I64(), at, g.s.w2.d[w + 2 * i]), g.s.w2.d[w + 2 * i + 1]) }
    return place_elem(g, base, at, row(f, g, e), e, 0)
}

// The indices that softmax does not run over, from number i on
fn soft_outer(mut f: Front, mut g: Low, n: int, w: int, i: int, base: int, e: int) {
    if g.dead == 1 { return }
    let many = list_len(f.ast, f.ast.b.d[n])
    if i == many { soft_run(f, g, n, w, base, e) ; return }
    if is_soft(f, n, i) { soft_outer(f, g, n, w, i + 1, base, e) ; return }
    let c = count_open(g, num(g, 0), g.s.w2.d[w + 2 * i], g.w.n)
    if g.dead == 0 { soft_bind(f, g, n, w, i, count_at(g, c)) }
    soft_outer(f, g, n, w, i + 1, base, e)
    count_close(g, c)
}

fn soft_run(mut f: Front, mut g: Low, n: int, w: int, base: int, e: int) {
    let mark = acc_mark(g)
    let c0 = cur_new(g, 2)                 // number of the round, the greatest value
    cur_set(g, c0, num(g, 0))
    cur_set(g, c0 + 1, kst(g, num_rty(e), if e == TY_F32() { 2143289344 } else { (2047 << 52) + (1 << 51) }))
    soft_loop(f, g, n, w, 0, base, e, c0 * 4 + SO_MAX())
    mut count = num(g, 1)
    mut runs = 0
    for i in irange(0, list_len(f.ast, f.ast.b.d[n])) { if is_soft(f, n, i) { runs += 1 ; count = iop(g, O_MUL(), T_I64(), count, g.s.w2.d[w + 2 * i]) } }
    cur_set(g, c0, num(g, 0))
    let s = reduce_open(f, g, f.ast.c.d[n], OP_ADD(), e, real(g, count), runs > 1, 0)
    soft_loop(f, g, n, w, 0, base, e, c0 * 4 + SO_EXP())
    if g.dead == 1 { g.s.ext.sums.on.n = mark ; return }
    let sum = if su(g, s, SU_FORM()) == SF_LANES() { lanes_close(f, g, s) } else { g.cur.d[su(g, s, SU_CELL())] }
    slots_back(g, s)
    g.s.ext.sums.on.n = mark
    cur_set(g, c0 + 1, put2(g, O_FDIV(), num_rty(e), kst(g, num_rty(e), if e == TY_F32() { 1065353216 } else { 1023 << 52 }), real(g, sum)))
    soft_loop(f, g, n, w, 0, base, e, c0 * 4 + SO_SCALE())
}
fn SO_MAX() -> int { return 1 }
fn SO_EXP() -> int { return 2 }
fn SO_SCALE() -> int { return 3 }

// The indices that it runs over, the last one fastest; what = first cell * 4 + SO_*
fn soft_loop(mut f: Front, mut g: Low, n: int, w: int, i: int, base: int, e: int, what: int) {
    if g.dead == 1 { return }
    let step = what & 3
    let c0 = what >> 2
    if i == list_len(f.ast, f.ast.b.d[n]) { soft_round(f, g, n, soft_place(f, g, n, w, base, e), e, step, c0) ; return }
    if !is_soft(f, n, i) { soft_loop(f, g, n, w, i + 1, base, e, what) ; return }
    let from = g.w.n
    ints_push(g.w, c0)
    ints_push(g.w, c0 + 1)
    if step == SO_EXP() {
        let s = g.s.ext.sums.on.n - SU_SIZE()
        if su(g, s, SU_FORM()) != SF_LANES() { ints_push(g.w, su(g, s, SU_CELL())) }
    }
    let c = count_open(g, num(g, 0), g.s.w2.d[w + 2 * i], from)
    if g.dead == 0 { soft_bind(f, g, n, w, i, count_at(g, c)) }
    soft_loop(f, g, n, w, i + 1, base, e, what)
    count_close(g, c)
}
fn soft_round(mut f: Front, mut g: Low, n: int, q: int, e: int, step: int, c0: int) {
    let k = real(g, g.cur.d[c0])
    let ty = num_rty(e)
    let m = g.cur.d[c0 + 1]
    if step == SO_MAX() {
        let x = part(g, ex(f, g, f.ast.c.d[f.ast.c.d[n]]), 0)
        if g.dead == 1 { return }
        place_put(g, q, val1(g, x))
        // As max: the first of equal ones stays, NaN gives way to everything
        let take = iop(g, O_OR(), T_I32(), ar_cmp(g, OP_GT(), e, x, m), ar_cmp(g, OP_NE(), e, m, m))
        cur_set(g, c0 + 1, choose(g, take, x, m))
        return
    }
    let y = part(g, place_read(g, q), 0)
    if step == SO_SCALE() { place_put(g, q, val1(g, put2(g, O_FMUL(), ty, y, real(g, m)))) ; return }
    let s = g.s.ext.sums.on.n - SU_SIZE()
    if su(g, s, SU_FORM()) == SF_LANES() { lanes_round(f, g, s, k) }
    let z = part(g, method_value(f, g, e, "exp", val1(g, put2(g, O_FSUB(), ty, y, real(g, m))), n), 0)
    if g.dead == 1 { return }
    place_put(g, q, val1(g, z))
    sum_put(g, s, z, 0 - 1, false, false)
    cur_set(g, c0, iop(g, O_ADD(), T_I64(), k, num(g, 1)))
}

fn holds_softmax(f: Front, n: int) -> bool {
    if n == 0 { return false }
    let k = f.ast.k.d[n]
    if k == N_REDUCE() { return f.ast.a.d[n] == NM_SOFTMAX() || holds_softmax(f, f.ast.c.d[n]) }
    if k == N_BIN() { return holds_softmax(f, f.ast.b.d[n]) || holds_softmax(f, f.ast.c.d[n]) }
    if k == N_UN() { return holds_softmax(f, f.ast.b.d[n]) }
    return false
}

// ---- the product of matrices ---------------------------------------------------------------------------------------------------------------
// let c[i, j] = sum[k](a[i, k] * b[k, j]) (plus transposed f32 variants) for f32 and f64.
// A one-index definition is a dot per row. Only a single matching
// reduction tree can use the ARM matrix kernel (low_matvec.r).
fn product_kernel(mut f: Front, mut g: Low, n: int, w: int, base: int, e: int) -> bool {
    let list = f.ast.b.d[n]
    if g.dead == 1 || e != TY_F32() && e != TY_F64() { return false }
    if list_len(f.ast, list) == 1 { return row_product(f, g, n, w, base, e) }
    if list_len(f.ast, list) != 2 { return false }
    let s = f.ast.c.d[n]
    if f.ast.k.d[s] != N_REDUCE() || f.ast.cv.d[s] != 0 || f.ast.a.d[s] != NM_SUM() || list_len(f.ast, f.ast.b.d[s]) != 1 { return false }
    let x = f.ast.c.d[s]
    if f.ast.k.d[x] != N_BIN() || f.ast.a.d[x] != OP_MUL() || f.ast.rf.d[x] != 0 || f.ast.cv.d[x] != 0 { return false }
    let i = index_var(f, list, 0)
    let j = index_var(f, list, 1)
    let k = index_var(f, f.ast.b.d[s], 0)
    // Every range comes from a tensor; a written one may stop earlier
    if i < 0 || j < 0 || k < 0 { return false }
    mut a = f.ast.b.d[x]
    mut b = f.ast.c.d[x]
    mut ta = 0
    mut tb = 0
    // Try A with indices (i, k) or (k, i) on either side of '*'
    if factor_is(f, g, a, i, k, e) { ta = 0 }
    else if factor_is(f, g, a, k, i, e) { ta = 1 }
    else if factor_is(f, g, b, i, k, e) { let t = a ; a = b ; b = t ; ta = 0 }
    else if factor_is(f, g, b, k, i, e) { let t = a ; a = b ; b = t ; ta = 1 }
    else { return false }
    if factor_is(f, g, b, k, j, e) { tb = 0 }
    else if factor_is(f, g, b, j, k, e) { tb = 1 }
    else { return false }
    let turned = ta + tb * 2
    if turned != 0 && e != TY_F32() { return false }
    let p = pl_through(f, g, pl(f, g, f.ast.a.d[a]))
    let q = pl_through(f, g, pl(f, g, f.ast.a.d[b]))
    let m = g.s.w2.d[w]
    let cols = g.s.w2.d[w + 2]
    let steps = tensor_dim(f, g, p, if ta == 0 { 1 } else { 0 })
    let lda = tensor_dim(f, g, p, 1)
    let ldb = tensor_dim(f, g, q, 1)
    let site = site_at(f, g, 10, n)
    must(g, icmp(g, C_EQ(), T_I64(), tensor_dim(f, g, p, if ta == 0 { 0 } else { 1 }), m), site)
    must(g, icmp(g, C_EQ(), T_I64(), tensor_dim(f, g, q, if tb == 0 { 0 } else { 1 }), steps), site)
    must(g, icmp(g, C_EQ(), T_I64(), tensor_dim(f, g, q, if tb == 0 { 1 } else { 0 }), cols), site)
    if g.dead == 1 { return true }
    let pa = real(g, part(g, run_seen(f, g, part_place(f, g, p, 0)), 0))
    let pb = real(g, part(g, run_seen(f, g, part_place(f, g, q, 0)), 0))
    let r = product_record(g)
    put_store(g, r, 0 - 1, 0, M_I64(), m)
    put_store(g, r, 0 - 1, 8, M_I64(), cols)
    put_store(g, r, 0 - 1, 16, M_I64(), steps)
    put_store(g, r, 0 - 1, 24, M_I64(), pa)
    put_store(g, r, 0 - 1, 32, M_I64(), lda)
    put_store(g, r, 0 - 1, 40, M_I64(), pb)
    put_store(g, r, 0 - 1, 48, M_I64(), ldb)
    put_store(g, r, 0 - 1, 56, M_I64(), base)
    put_store(g, r, 0 - 1, 64, M_I64(), cols)
    if turned == 0 {
        product_call(f, g, r, e)
    } else {
        put_store(g, r, 0 - 1, 88, M_I64(), num(g, turned))
        let own = slot_new(g, REGION_SIZE(), 16)
        for c in irange(0, 6) { put_store(g, own, 0 - 1, 8 * c, M_I64(), num(g, 0)) }
        let bytes = rt_call1_of(g, "rt_product_f32_t_work", r)
        put_store(g, r, 0 - 1, 72, M_I64(), real(g, mem_alloc(f, g, own, bytes)))
        rt_call1(g, "rt_product_f32_t", r)
        region_end(g, own, "rt_region_free")
    }
    return true
}

// The record of rt_product_f32: m, n, k, a, lda, b, ldb, c, ldc, work, and 1 when c is added to (0 now)
fn product_record(mut g: Low) -> int {
    let r = slot_new(g, 96, 16)
    put_store(g, r, 0 - 1, 80, M_I64(), num(g, 0))
    return r
}
// Work memory that is given back at once, and the kernel
fn product_call(mut f: Front, mut g: Low, r: int, e: int) {
    let own = slot_new(g, REGION_SIZE(), 16)
    for c in irange(0, 6) { put_store(g, own, 0 - 1, 8 * c, M_I64(), num(g, 0)) }
    let small = e == TY_F32()
    let bytes = rt_call1_of(g, if small { "rt_product_f32_work" } else { "rt_product_f64_work" }, r)
    put_store(g, r, 0 - 1, 72, M_I64(), real(g, mem_alloc(f, g, own, bytes)))
    rt_call1(g, if small { "rt_product_f32" } else { "rt_product_f64" }, r)
    region_end(g, own, "rt_region_free")
}

// ---- the same product written as three loops ---------------------------------------------------------------------------------------------------
// for i in 0..m { for j in 0..n { mut s = 0.0; for k in 0..l { s += a[i, k] * b[k, j] }; c[i, j] = s } }, or the three loops in any order around
// c[i, j] += a[i, k] * b[k, j]. Every element is a chain in rising k in all of these. The kernel does it when all elements exist and c lies apart
// from both factors; otherwise the loops run as they are written, with their checks. g.s.wk holds what is found:
fn PL_ROWS() -> int { return 0 }         // ends of i, j, k: nodes
fn PL_A() -> int { return 3 }            // the elements a[i, k], b[k, j], c[i, j]: nodes
fn PL_B() -> int { return 4 }
fn PL_C() -> int { return 5 }
fn PL_ADD() -> int { return 6 }          // 1 = c is added to
fn PL_SIZE() -> int { return 7 }

fn product_loops(mut f: Front, mut g: Low, n: int) -> bool {
    let at = g.s.wk.n
    for i in irange(0, PL_SIZE()) { ints_push(g.s.wk, 0) }
    let e = product_shape(f, g, n, at)
    if e == 0 || g.dead == 1 { g.s.wk.n = at ; return false }
    g.m.pos = n
    let pa = pl_through(f, g, pl(f, g, f.ast.a.d[g.s.wk.d[at + PL_A()]]))
    let pb = pl_through(f, g, pl(f, g, f.ast.a.d[g.s.wk.d[at + PL_B()]]))
    let pc = pl_through(f, g, pl(f, g, f.ast.a.d[g.s.wk.d[at + PL_C()]]))
    let m = product_end(f, g, g.s.wk.d[at])
    let cols = product_end(f, g, g.s.wk.d[at + 1])
    let steps = product_end(f, g, g.s.wk.d[at + 2])
    let adds = g.s.wk.d[at + PL_ADD()]
    g.s.wk.n = at
    let lda = tensor_dim(f, g, pa, 1)
    let ldb = tensor_dim(f, g, pb, 1)
    let ldc = tensor_dim(f, g, pc, 1)
    // Small products are not worth the call; the product of the sizes cannot wrap for matrices that exist
    mut ok = icmp(g, C_GE(), T_I64(), iop(g, O_SMIN(), T_I64(), m, iop(g, O_SMIN(), T_I64(), cols, steps)), num(g, 4))
    ok = both_true(g, ok, icmp(g, C_LE(), T_I64(), m, iop(g, O_SMIN(), T_I64(), tensor_dim(f, g, pa, 0), tensor_dim(f, g, pc, 0))))
    ok = both_true(g, ok, icmp(g, C_LE(), T_I64(), cols, iop(g, O_SMIN(), T_I64(), ldb, ldc)))
    ok = both_true(g, ok, icmp(g, C_LE(), T_I64(), steps, iop(g, O_SMIN(), T_I64(), lda, tensor_dim(f, g, pb, 0))))
    let va = run_seen(f, g, part_place(f, g, pa, 0))
    let vb = run_seen(f, g, part_place(f, g, pb, 0))
    let fast = join_open(g, 0)
    let slow = join_open(g, 0)
    let done = join_open(g, 0)
    edge_pair(g, ok, fast, slow)
    join_close(g, fast)
    if g.dead == 0 {
        // As any write to c: what others still see of its memory was copied before
        let q = run_seen(f, g, part_place(f, g, pc, 0))
        mem_write(g, run_place(f, g, q, e, num(g, 0)), 0, n)
        let c0 = real(g, part(g, run_seen(f, g, part_place(f, g, pc, 0)), 0))
        let size = row_of_size(f, g, e)
        let far = both_true(g, product_apart(g, c0, part(g, q, 1), part(g, va, 0), part(g, va, 1), size), product_apart(g, c0, part(g, q, 1), part(g, vb, 0), part(g, vb, 1), size))
        let go = join_open(g, 0)
        edge_pair(g, far, go, slow)
        join_close(g, go)
        let r = product_record(g)
        put_store(g, r, 0 - 1, 0, M_I64(), m)
        put_store(g, r, 0 - 1, 8, M_I64(), cols)
        put_store(g, r, 0 - 1, 16, M_I64(), steps)
        put_store(g, r, 0 - 1, 24, M_I64(), real(g, part(g, va, 0)))
        put_store(g, r, 0 - 1, 32, M_I64(), lda)
        put_store(g, r, 0 - 1, 40, M_I64(), real(g, part(g, vb, 0)))
        put_store(g, r, 0 - 1, 48, M_I64(), ldb)
        put_store(g, r, 0 - 1, 56, M_I64(), c0)
        put_store(g, r, 0 - 1, 64, M_I64(), ldc)
        put_store(g, r, 0 - 1, 80, M_I64(), num(g, adds))
        product_call(f, g, r, e)
        edge_to(g, done, no_val())
    }
    join_close(g, slow)
    let mark = tensor_heads(f, g, n)
    for_go(f, g, n)
    tensor_heads_end(g, mark)
    edge_to(g, done, no_val())
    join_close(g, done)
    return true
}
fn both_true(mut g: Low, a: int, b: int) -> int { return if g.dead == 1 { 0 - 1 } else { iop(g, O_AND(), T_I32(), a, b) } }
// Do x elements at p and y elements at q have no byte in common?
fn product_apart(mut g: Low, p: int, x: int, q0: int, y: int, size: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let q = real(g, q0)
    let first = icmp(g, C_ULE(), T_I64(), iop(g, O_ADD(), T_I64(), p, iop(g, O_MUL(), T_I64(), real(g, x), num(g, size))), q)
    let second = icmp(g, C_ULE(), T_I64(), iop(g, O_ADD(), T_I64(), q, iop(g, O_MUL(), T_I64(), real(g, y), num(g, size))), p)
    return iop(g, O_OR(), T_I32(), first, second)
}
fn product_end(mut f: Front, mut g: Low, e: int) -> int { return real(g, widen(g, ty_after(f, g, e), part(g, ex(f, g, e), 0))) }

// The three loops of a nest, whichever way they are written, in g.s.wk from w on: number of loops, then variable and end of each, the name that
// stands for a factor and the factor (for i { for k { let x = a[i, k]; for j { .. x * b[k, j] } } }), and what stands in the innermost loop
fn NW_LOOPS() -> int { return 1 }
fn NW_NAME() -> int { return 7 }
fn NW_FACTOR() -> int { return 8 }
fn NW_BODY() -> int { return 9 }
fn NW_SIZE() -> int { return 10 }

fn nest_add(mut f: Front, mut g: Low, w: int, p: int, r: int) -> bool {
    let v = plain_range(f, g, p, r)
    let n = g.s.wk.d[w]
    if v < 0 || n == 3 { return false }
    g.s.wk.d[w + NW_LOOPS() + 2 * n] = v
    g.s.wk.d[w + NW_LOOPS() + 2 * n + 1] = f.ast.b.d[r]
    g.s.wk.d[w] = n + 1
    return true
}
fn nest_walk(mut f: Front, mut g: Low, n: int, w: int) -> bool {
    mut at = n
    while at != 0 {
        if f.ast.k.d[at] != N_FOR() || f.ast.d.d[at] != 0 || rk(f.ast.rf.d[at]) == RK_BUILTIN() { break }
        let p = f.ast.a.d[at]
        let r = f.ast.b.d[at]
        if f.ast.k.d[r] == N_TUPLE() && f.ast.rf.d[at] == 0 && f.ast.k.d[p] == P_TUPLE() {
            let count = list_len(f.ast, f.ast.a.d[r])
            if list_len(f.ast, f.ast.a.d[p]) != count { return false }
            for i in irange(0, count) { if !nest_add(f, g, w, list_at(f.ast, f.ast.a.d[p], i), list_at(f.ast, f.ast.a.d[r], i)) { return false } }
        } else if !nest_add(f, g, w, p, r) { return false }
        let b = f.ast.c.d[at]
        g.s.wk.d[w + NW_BODY()] = b
        at = only_statement(f, b)
        if at == 0 && g.s.wk.d[w + NW_NAME()] == 0 && block_size(f, b) == 2 {
            let first = block_at(f, b, 0)
            if f.ast.k.d[first] == N_LET() {
                let q = f.ast.a.d[first]
                if f.ast.k.d[q] != P_BIND() || f.ast.b.d[q] != 0 || f.ast.c.d[q] != 0 || f.ast.d.d[first] != 0 || f.ast.c.d[first] == 0 { return false }
                g.s.wk.d[w + NW_NAME()] = f.ast.rf.d[q]
                g.s.wk.d[w + NW_FACTOR()] = f.ast.c.d[first]
                at = block_at(f, b, 1)
                if f.ast.k.d[at] != N_FOR() { return false }
            }
        }
    }
    return g.s.wk.d[w] >= 2
}
// A factor, or the element that its name stands for
fn nest_factor(f: Front, g: Low, w: int, x: int) -> int {
    return if f.ast.k.d[x] == N_NAME() && f.ast.cv.d[x] == 0 && g.s.wk.d[w + NW_NAME()] != 0 && f.ast.rf.d[x] == g.s.wk.d[w + NW_NAME()] { g.s.wk.d[w + NW_FACTOR()] } else { x }
}

// Is n such a nest? The type of the elements, 0 = no
fn product_shape(mut f: Front, mut g: Low, n: int, at: int) -> int {
    let w = g.s.wk.n
    for z in irange(0, NW_SIZE()) { ints_push(g.s.wk, 0) }
    let e = product_nest(f, g, n, at, w)
    g.s.wk.n = w
    return e
}
fn product_nest(mut f: Front, mut g: Low, n: int, at: int, w: int) -> int {
    if !nest_walk(f, g, n, w) { return 0 }
    let body = g.s.wk.d[w + NW_BODY()]
    mut add = 0
    mut to = 0
    let whole = g.s.wk.d[w] == 3
    if whole {
        // Three loops around one statement
        add = only_statement(f, body)
        if add == 0 { return 0 }
        to = f.ast.a.d[add]
        g.s.wk.d[at + PL_ADD()] = 1
    } else {
        if block_size(f, body) != 3 { return 0 }
        let inner = block_at(f, body, 1)
        let last = block_at(f, body, 2)
        if plain_count(f, g, inner) < 0 { return 0 }
        if !nest_add(f, g, w, f.ast.a.d[inner], f.ast.b.d[inner]) { return 0 }
        add = only_statement(f, f.ast.c.d[inner])
        if add == 0 { return 0 }
        if !sum_between(f, g, block_at(f, body, 0), f.ast.a.d[add], last) { return 0 }
        to = f.ast.a.d[last]
    }
    if f.ast.k.d[add] != N_ASSIGN() || f.ast.b.d[add] != OP_ADD() || f.ast.rf.d[add] != 0 { return 0 }
    let x = f.ast.c.d[add]
    if f.ast.k.d[x] != N_BIN() || f.ast.a.d[x] != OP_MUL() || f.ast.rf.d[x] != 0 || f.ast.cv.d[x] != 0 || f.ast.k.d[to] != N_INDEX() { return 0 }
    if list_len(f.ast, f.ast.b.d[to]) != 2 { return 0 }
    // The indices of c say which loop is which; the third one is summed
    let i = f.ast.rf.d[list_at(f.ast, f.ast.b.d[to], 0)]
    let j = f.ast.rf.d[list_at(f.ast, f.ast.b.d[to], 1)]
    mut k = 0 - 1
    for q in irange(0, 3) {
        let v = g.s.wk.d[w + NW_LOOPS() + 2 * q]
        let end = g.s.wk.d[w + NW_LOOPS() + 2 * q + 1]
        if ref_make(RK_LOCAL(), v) == i { g.s.wk.d[at] = end } else if ref_make(RK_LOCAL(), v) == j { g.s.wk.d[at + 1] = end } else { k = v ; g.s.wk.d[at + 2] = end }
    }
    if g.s.wk.d[at] == 0 || g.s.wk.d[at + 1] == 0 || g.s.wk.d[at + 2] == 0 { return 0 }
    // With a sum of its own for each element, the loop around the sum must be the third one
    if !whole && k != g.s.wk.d[w + NW_LOOPS() + 4] { return 0 }
    let e = tensor_elem_of(f, g, to)
    if e != TY_F32() && e != TY_F64() || ty_of(f, g, x) != e { return 0 }
    mut a = nest_factor(f, g, w, f.ast.b.d[x])
    mut b = nest_factor(f, g, w, f.ast.c.d[x])
    if !factor_is(f, g, a, rnum(i), k, e) { let t = a ; a = b ; b = t }
    if !factor_is(f, g, a, rnum(i), k, e) || !factor_is(f, g, b, k, rnum(j), e) || !factor_is(f, g, to, rnum(i), rnum(j), e) { return 0 }
    // Neither factor changes in the loops: it is another variable than c that nobody can assign
    let c = f.ast.rf.d[f.ast.a.d[to]]
    if f.ast.rf.d[f.ast.a.d[a]] == c || f.ast.rf.d[f.ast.a.d[b]] == c { return 0 }
    g.s.wk.d[at + PL_A()] = a
    g.s.wk.d[at + PL_B()] = b
    g.s.wk.d[at + PL_C()] = to
    return e
}
fn tensor_elem_of(mut f: Front, mut g: Low, x: int) -> int {
    let o = f.ast.a.d[x]
    if f.ast.k.d[o] != N_NAME() || rk(f.ast.rf.d[o]) != RK_LOCAL() { return 0 }
    let ty = ty_under(f, g, o)
    return if is_tensor(f, ty) { tensor_elem(f, ty) } else { 0 }
}

// for i in 0..e without a label, clauses or par, where e is steady: the variable i, else -1
fn plain_count(mut f: Front, mut g: Low, n: int) -> int {
    if n == 0 { return 0 - 1 }
    if f.ast.k.d[n] != N_FOR() || f.ast.d.d[n] != 0 || rk(f.ast.rf.d[n]) == RK_BUILTIN() { return 0 - 1 }
    return plain_range(f, g, f.ast.a.d[n], f.ast.b.d[n])
}
fn plain_range(mut f: Front, mut g: Low, p: int, r: int) -> int {
    if f.ast.k.d[r] != N_RANGE() || f.ast.cv.d[r] != 0 || f.ast.c.d[r] != 0 || f.ast.k.d[p] != P_BIND() || f.ast.b.d[p] != 0 || rk(f.ast.rf.d[p]) != RK_LOCAL() { return 0 - 1 }
    let a = f.ast.a.d[r]
    let b = f.ast.b.d[r]
    if b == 0 { return 0 - 1 }
    if a != 0 { if f.ast.k.d[a] != N_INT() || f.ast.a.d[a] != 0 { return 0 - 1 } }
    return if steady_end(f, g, b) { rnum(f.ast.rf.d[p]) } else { 0 - 1 }
}
// Has e the same value in all rounds of a nest whose only effect is on elements of tensors? Numbers, names that never change, dimensions
fn steady_end(mut f: Front, mut g: Low, e: int) -> bool {
    let k = f.ast.k.d[e]
    if f.ast.cv.d[e] != 0 { return false }
    if k == N_INT() { return true }
    if ty_of(f, g, e) != TY_INT() { return false }
    let rf = f.ast.rf.d[e]
    if k == N_NAME() {
        if rk(rf) == RK_TYPE() { return rnum(rf) != 0 }
        if rk(rf) != RK_LOCAL() { return false }
        return f.lo.mu.d[rnum(rf)] == 0 && f.lo.kind.d[rnum(rf)] != LK_INDEX() && !loop_names(f, g, rnum(rf))
    }
    if k != N_INDEX() || rk(rf) == RK_METHOD() { return false }
    // t.shape[0]
    let of = f.ast.a.d[e]
    if f.ast.k.d[of] != N_FIELD() || list_len(f.ast, f.ast.b.d[e]) != 1 || !name_is(f.nm, f.ast.b.d[of], "shape") { return false }
    let t = f.ast.a.d[of]
    if t == 0 || f.ast.k.d[list_at(f.ast, f.ast.b.d[e], 0)] != N_INT() { return false }
    if f.ast.k.d[t] != N_NAME() || rk(f.ast.rf.d[t]) != RK_LOCAL() { return false }
    return is_tensor(f, ty_under(f, g, t)) && !loop_names(f, g, rnum(f.ast.rf.d[t]))
}
// The statements of a block, its last expression included
fn block_size(f: Front, b: int) -> int {
    if f.ast.k.d[b] != N_BLOCK() { return 1 }
    let list = f.ast.a.d[b]
    return (if list == 0 { 0 } else { list_len(f.ast, list) }) + b2i(f.ast.b.d[b] != 0)
}
fn block_at(f: Front, b: int, i: int) -> int {
    if f.ast.k.d[b] != N_BLOCK() { return b }
    let list = f.ast.a.d[b]
    if list != 0 { if i < list_len(f.ast, list) { return list_at(f.ast, list, i) } }
    return f.ast.b.d[b]
}
fn only_statement(f: Front, b: int) -> int { return if b != 0 && block_size(f, b) == 1 { block_at(f, b, 0) } else { 0 } }

// mut s = 0.0 in front, s behind as the value of c[i, j] = s
fn sum_between(mut f: Front, mut g: Low, first: int, s: int, last: int) -> bool {
    if f.ast.k.d[s] != N_NAME() || rk(f.ast.rf.d[s]) != RK_LOCAL() || f.ast.k.d[first] != N_LET() || f.ast.k.d[last] != N_ASSIGN() { return false }
    let p = f.ast.a.d[first]
    let v = f.ast.c.d[first]
    if f.ast.k.d[p] != P_BIND() || f.ast.rf.d[p] != f.ast.rf.d[s] || v == 0 || f.ast.d.d[first] != 0 { return false }
    // Zero, not -0.0
    if f.ast.k.d[v] == N_FLOAT() { if f.ast.a.d[v] != 0 || f.ast.b.d[v] != 0 { return false } } else if f.ast.k.d[v] == N_INT() { if f.ast.a.d[v] != 0 { return false } } else { return false }
    let x = f.ast.c.d[last]
    return f.ast.b.d[last] == 0 && f.ast.k.d[x] == N_NAME() && f.ast.rf.d[x] == f.ast.rf.d[s] && f.ast.cv.d[x] == 0
}
fn rt_call1_of(mut g: Low, routine: str, a: int) -> int {
    let at = ints_push(g.m.pool, real(g, a))
    return emit(g.m, O_CALLX(), T_I64(), at, 1, 0 - 1, name_of_str(g.m.names, routine), 0)
}

// The variable of index number i of a list whose range comes from a tensor, else -1
fn index_var(f: Front, list: int, i: int) -> int {
    let a = list_at(f.ast, list, i)
    return if f.ast.d.d[a] == 0 { 0 - 1 } else { rnum(f.ast.rf.d[a]) }
}
// Is x the element [i, k] of a variable that is a matrix of e?
fn factor_is(mut f: Front, mut g: Low, x: int, i: int, k: int, e: int) -> bool {
    if f.ast.k.d[x] != N_INDEX() || rk(f.ast.rf.d[x]) == RK_METHOD() || f.ast.cv.d[x] != 0 || list_len(f.ast, f.ast.b.d[x]) != 2 { return false }
    let o = f.ast.a.d[x]
    if f.ast.k.d[o] != N_NAME() || rk(f.ast.rf.d[o]) != RK_LOCAL() { return false }
    let ty = ty_under(f, g, o)
    if !is_tensor(f, ty) { return false }
    return tensor_elem(f, ty) == e && names_index(f, list_at(f.ast, f.ast.b.d[x], 0), i) && names_index(f, list_at(f.ast, f.ast.b.d[x], 1), k)
}
fn names_index(f: Front, x: int, v: int) -> bool { return f.ast.k.d[x] == N_NAME() && f.ast.cv.d[x] == 0 && f.ast.rf.d[x] == ref_make(RK_LOCAL(), v) }

// ---- new tensors ---------------------------------------------------------------------------------------------------------------------------
// The items of a new tensor of type ty: memory for `count` elements that nobody has written yet
fn tensor_room(mut f: Front, mut g: Low, ty: int, count: int, n: int) -> int {
    let first = row_of_fs(f, g, ty)
    let lty = g.l.f.ty.d[first]
    let items = val_new(g, 3)
    part_set(g, items, 1, count)
    part_set(g, items, 2, count)
    let x = mem_temp(f, g, lty, n)
    let reg = mem_new_region(g, x, 0, n)
    part_set(g, items, 0, mem_alloc(f, g, reg, ar_exact(f, g, n, OP_MUL(), TY_INT(), real(g, count), num(g, row_of_size(f, g, tensor_elem(f, ty))))))
    hold_set(g, items, x, 0, 0)
    return items
}

// The tensor of these items; its dimensions stand in g.s.w2 from w on, one in `by` numbers
fn tensor_make(mut f: Front, mut g: Low, ty: int, items: int, w: int, by: int, many: int, n: int) -> int {
    let r0 = row_of_fs(f, g, ty)
    let lty = g.l.f.ty.d[r0]
    let sty = g.l.f.ty.d[r0 + 1]
    let sp = make_new(f, g, row(f, g, sty), sty, n)
    for k in irange(0, many) { if g.dead == 0 { place_set(f, g, place_elem(g, g.s.pl.a.d[sp], num(g, k), row(f, g, TY_INT()), TY_INT(), 0), val1(g, g.s.w2.d[w + by * k]), TY_INT(), n) } }
    let p = make_new(f, g, row(f, g, ty), ty, n)
    make_field(f, g, p, 0, items, lty, n)
    make_field(f, g, p, 1, make_val(g, sp), sty, n)
    return make_val(g, p)
}

fn tensor_rank(f: Front, ty: int) -> int { return tl_len(f.ty, f.ty.a.d[ty_arg(f, ty, 1)]) }

// ---- conversions -----------------------------------------------------------------------------------------------------------------------------
// A run as a tensor of one dimension that sees the same elements: a list that owns nothing
fn conv_tensor(mut f: Front, mut g: Low, v: int, ty: int, to: int, n: int) -> int {
    let s = freeze(f, g, v, ty, 0)
    let items = val_new(g, 3)
    part_set(g, items, 0, part(g, s, 0))
    part_set(g, items, 1, part(g, s, 1))
    part_set(g, items, 2, num(g, 0))
    if f.ty.kind.d[ty_head(f.ty, ty)] == K_MRUN() { hold_as(g, items, s) } else { hold_as(g, items, s) ; hold_list(g, items, s) }
    let w = g.s.w2.n
    ints_push(g.s.w2, real(g, part(g, s, 1)))
    let t = tensor_make(f, g, to, items, w, 1, 1, n)
    g.s.w2.n = w
    return if g.dead == 1 { t } else { conv_shape(f, g, t, to, to, n) }
}

// A tensor whose sizes are known only when the program runs, where the type names them: they are compared (kind 10)
fn conv_shape(mut f: Front, mut g: Low, v: int, ty: int, to: int, n: int) -> int {
    let dims = ty_arg(f, to, 1)
    if f.ty.kind.d[dims] != K_DIMS() { return v }
    let q = place_val(g, v, row(f, g, ty), ty)
    for i in irange(0, tl_len(f.ty, f.ty.a.d[dims])) {
        let d = ty_head(f.ty, tl_at(f.ty, f.ty.a.d[dims], i))
        if f.ty.kind.d[d] == K_NUM() && f.ty.a.d[d] >= 0 && g.dead == 0 { must(g, icmp(g, C_EQ(), T_I64(), tensor_dim(f, g, q, i), num(g, f.ty.a.d[d])), site_at(f, g, 10, n)) }
    }
    return v
}

// A tensor of one dimension as the run of its elements
fn conv_items(mut f: Front, mut g: Low, v: int, ty: int) -> int {
    return run_seen(f, g, part_place(f, g, place_val(g, v, row(f, g, ty), ty), 0))
}

// ---- operators on whole tensors ------------------------------------------------------------------------------------------------------------------
// a * 0.5 + b: one loop over all elements, with the rule about one product that is rounded together with an addition. The operands stand in
// g.s.w2 from left to right: place of a tensor or number of the value, and which of the two it is
fn tensor_bin(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    let w = g.s.w2.n
    tensor_leaves(f, g, n)
    let end = g.s.w2.n
    if g.dead == 1 { g.s.w2.n = w ; return none_of(f, g, ty) }
    g.m.pos = n
    mut first = 0 - 1
    let many = tensor_rank(f, ty)
    for i in irange(0, (end - w) / 2) {
        if g.s.w2.d[w + 2 * i + 1] == 1 {
            let q = g.s.w2.d[w + 2 * i]
            if first < 0 {
                first = q
                for d in irange(0, many) { ints_push(g.s.w2, tensor_dim(f, g, q, d)) }
            } else {
                for k in irange(0, many) { if g.dead == 0 { must(g, icmp(g, C_EQ(), T_I64(), g.s.w2.d[end + k], tensor_dim(f, g, q, k)), site_at(f, g, 10, n)) } }
            }
        }
    }
    if g.dead == 1 { g.s.w2.n = w ; return none_of(f, g, ty) }
    let count = real(g, part(g, run_seen(f, g, part_place(f, g, first, 0)), 1))
    // The elements of every operand
    for j in irange(0, (end - w) / 2) { if g.s.w2.d[w + 2 * j + 1] == 1 { g.s.w2.d[w + 2 * j] = run_seen(f, g, part_place(f, g, g.s.w2.d[w + 2 * j], 0)) } }
    let items = tensor_room(f, g, ty, count, n)
    let e = tensor_elem(f, ty)
    let c = count_open(g, num(g, 0), count, g.w.n)
    if g.dead == 0 {
        ints_push(g.s.wk, w)
        let x = tensor_whole(f, g, n, e, count_at(g, c))
        g.s.wk.n -= 1
        if g.dead == 0 { place_set(f, g, place_elem(g, real(g, part(g, items, 0)), count_at(g, c), row(f, g, e), e, 0), val1(g, x), e, n) }
    }
    count_close(g, c)
    let t = tensor_make(f, g, ty, items, end, 1, many, n)
    g.s.w2.n = w
    return t
}
fn tensor_op(mut f: Front, mut g: Low, n: int) -> bool {
    return f.ast.k.d[n] == N_BIN() && f.ast.a.d[n] <= OP_REM() && f.ast.rf.d[n] == 0 && is_tensor(f, ty_of(f, g, n))
}
// The same as an operand: what is converted behind it is computed on its own
fn tensor_part(mut f: Front, mut g: Low, n: int) -> bool { return f.ast.cv.d[n] == 0 && tensor_op(f, g, n) }
fn tensor_leaves(mut f: Front, mut g: Low, n: int) {
    for i in irange(0, 2) {
        let x = if i == 0 { f.ast.b.d[n] } else { f.ast.c.d[n] }
        if g.dead == 1 { return }
        if tensor_part(f, g, x) { tensor_leaves(f, g, x) } else {
            let ty = ty_under(f, g, x)
            if is_tensor(f, ty) { ints_push(g.s.w2, pl_through(f, g, pl(f, g, x))) ; ints_push(g.s.w2, 1) }
            else { ints_push(g.s.w2, real(g, part(g, ex(f, g, x), 0))) ; ints_push(g.s.w2, 0) }
        }
    }
}
// Element `at` of n. The last number of g.s.wk is the place of the next operand
fn tensor_term(mut f: Front, mut g: Low, n: int, e: int, at: int) -> int {
    if !tensor_part(f, g, n) || g.dead == 1 {
        let k = g.s.wk.d[g.s.wk.n - 1]
        g.s.wk.d[g.s.wk.n - 1] = k + 2
        if g.dead == 1 { return 0 - 1 }
        return if g.s.w2.d[k + 1] == 0 { g.s.w2.d[k] } else { part(g, place_read(g, run_place(f, g, g.s.w2.d[k], e, at)), 0) }
    }
    return tensor_whole(f, g, n, e, at)
}
fn tensor_whole(mut f: Front, mut g: Low, n: int, e: int, at: int) -> int {
    let op = f.ast.a.d[n]
    let a = f.ast.b.d[n]
    let b = f.ast.c.d[n]
    let pa = tensor_part(f, g, a) && f.ast.a.d[a] == OP_MUL()
    let pb = tensor_part(f, g, b) && f.ast.a.d[b] == OP_MUL()
    if (op == OP_ADD() || op == OP_SUB()) && is_float_ty(e) && pa != pb {
        let m = if pa { a } else { b }
        let before = if pa { 0 } else { tensor_term(f, g, a, e, at) }
        let x = tensor_term(f, g, f.ast.b.d[m], e, at)
        let y = tensor_term(f, g, f.ast.c.d[m], e, at)
        let c = if pa { tensor_term(f, g, b, e, at) } else { before }
        if g.dead == 1 { return 0 - 1 }
        g.m.pos = n
        return put3(g, if op == OP_ADD() { O_FMA() } else if pa { O_FMS() } else { O_FNMA() }, num_rty(e), x, y, c)
    }
    let l = tensor_term(f, g, a, e, at)
    let r = tensor_term(f, g, b, e, at)
    if g.dead == 1 { return 0 - 1 }
    g.m.pos = n
    return ar_bin(f, g, n, op, e, l, r)
}

// ---- loops that walk down the columns ------------------------------------------------------------------------------------------------------------
// for x in .. { for y in .. { c[y, x] = e } } jumps a row in every round. The loops are exchanged when nobody can tell: c is read nowhere in e,
// e is arithmetic of floats, which never fails, and every index is seen to lie inside before the first round. Otherwise they run as written
fn turned_loops(mut f: Front, mut g: Low, n: int) -> bool {
    let x = turned_range(f, g, n)
    if x < 0 { return false }
    let l2 = only_statement(f, f.ast.c.d[n])
    let y = turned_range(f, g, l2)
    if y < 0 { return false }
    let s = only_statement(f, f.ast.c.d[l2])
    if s == 0 { return false }
    if f.ast.k.d[s] != N_ASSIGN() || f.ast.rf.d[s] != 0 || f.ast.b.d[s] > OP_MUL() || f.ast.k.d[f.ast.a.d[s]] != N_INDEX() { return false }
    let to = f.ast.a.d[s]
    let e = tensor_elem_of(f, g, to)
    if e != TY_F32() && e != TY_F64() || !factor_is(f, g, to, y, x, e) { return false }
    if !turned_value(f, g, f.ast.c.d[s], f.ast.rf.d[f.ast.a.d[to]], x, y, e) { return false }
    // Do both loops have rounds? Only then the inner bounds would be computed
    g.m.pos = n
    let fast = join_open(g, 0)
    let slow = join_open(g, 0)
    let done = join_open(g, 0)
    let r1 = f.ast.b.d[n]
    let r2 = f.ast.b.d[l2]
    let x0 = product_end(f, g, f.ast.a.d[r1])
    let x1 = product_end(f, g, f.ast.b.d[r1])
    let some = join_open(g, 0)
    edge_pair(g, icmp(g, C_LT(), T_I64(), x0, x1), some, slow)
    join_close(g, some)
    let y0 = product_end(f, g, f.ast.a.d[r2])
    let y1 = product_end(f, g, f.ast.b.d[r2])
    let w = g.s.w2.n
    ints_push(g.s.w2, x)
    ints_push(g.s.w2, x0)
    ints_push(g.s.w2, x1)
    ints_push(g.s.w2, y0)
    ints_push(g.s.w2, y1)
    let mark = tensor_heads(f, g, n)
    let ok = both_true(g, turned_inside(f, g, to, w), turned_inside(f, g, f.ast.c.d[s], w))
    g.s.w2.n = w
    edge_pair(g, both_true(g, ok, icmp(g, C_LT(), T_I64(), y0, y1)), fast, slow)
    join_close(g, fast)
    let a = count_open(g, y0, y1, g.w.n)
    if g.dead == 0 { turned_bind(f, g, y, count_at(g, a)) }
    let b = count_open(g, x0, x1, g.w.n)
    if g.dead == 0 { turned_bind(f, g, x, count_at(g, b)) }
    go(f, g, s, 0)
    count_close(g, b)
    count_close(g, a)
    tensor_heads_end(g, mark)
    edge_to(g, done, no_val())
    join_close(g, slow)
    let again = tensor_heads(f, g, n)
    for_go(f, g, n)
    tensor_heads_end(g, again)
    edge_to(g, done, no_val())
    join_close(g, done)
    return true
}
fn turned_bind(mut f: Front, mut g: Low, v: int, k: int) {
    let r = var_row(f, g, v)
    g.s.vr.ty.d[r] = TY_INT()
    g.s.vr.pl.d[r] = place_val(g, val1(g, k), row(f, g, TY_INT()), TY_INT())
}

// for v in a..b whose bounds are numbers, names that never change, or a sum or difference of two of them: v, else -1
fn turned_range(mut f: Front, mut g: Low, n: int) -> int {
    if n == 0 { return 0 - 1 }
    if f.ast.k.d[n] != N_FOR() || f.ast.d.d[n] != 0 || rk(f.ast.rf.d[n]) == RK_BUILTIN() { return 0 - 1 }
    let r = f.ast.b.d[n]
    let p = f.ast.a.d[n]
    if f.ast.k.d[r] != N_RANGE() || f.ast.cv.d[r] != 0 || f.ast.c.d[r] != 0 || f.ast.k.d[p] != P_BIND() || f.ast.b.d[p] != 0 || rk(f.ast.rf.d[p]) != RK_LOCAL() { return 0 - 1 }
    if f.ast.a.d[r] == 0 || f.ast.b.d[r] == 0 { return 0 - 1 }
    if !turned_bound(f, g, f.ast.a.d[r], true) || !turned_bound(f, g, f.ast.b.d[r], true) { return 0 - 1 }
    return rnum(f.ast.rf.d[p])
}
fn turned_bound(mut f: Front, mut g: Low, e: int, deep: bool) -> bool {
    if f.ast.k.d[e] == N_BIN() && deep && f.ast.cv.d[e] == 0 && f.ast.rf.d[e] == 0 && ty_of(f, g, e) == TY_INT() && (f.ast.a.d[e] == OP_ADD() || f.ast.a.d[e] == OP_SUB()) {
        return turned_bound(f, g, f.ast.b.d[e], false) && turned_bound(f, g, f.ast.c.d[e], false)
    }
    return steady_end(f, g, e)
}
// Has v no value yet where the nest begins? Then it is the variable of one of its loops
fn loop_names(mut f: Front, mut g: Low, v: int) -> bool { return g.s.vr.pl.d[var_row(f, g, v)] < 0 }

// Is e arithmetic of floats on constants, names and elements [x + a, y + b] of tensors other than c?
fn turned_value(mut f: Front, mut g: Low, e: int, c: int, x: int, y: int, t: int) -> bool {
    let k = f.ast.k.d[e]
    if k == N_INT() || k == N_FLOAT() { return true }
    if f.ast.cv.d[e] != 0 || ty_of(f, g, e) != t { return false }
    if k == N_NAME() { return rk(f.ast.rf.d[e]) == RK_LOCAL() }
    if k == N_UN() { return f.ast.a.d[e] == OP_NEG() && f.ast.rf.d[e] == 0 && turned_value(f, g, f.ast.b.d[e], c, x, y, t) }
    if k == N_BIN() {
        if f.ast.a.d[e] > OP_DIV() || f.ast.rf.d[e] != 0 { return false }
        return turned_value(f, g, f.ast.b.d[e], c, x, y, t) && turned_value(f, g, f.ast.c.d[e], c, x, y, t)
    }
    if k != N_INDEX() || f.ast.rf.d[e] != 0 || tensor_elem_of(f, g, e) != t || f.ast.rf.d[f.ast.a.d[e]] == c { return false }
    for i in irange(0, list_len(f.ast, f.ast.b.d[e])) { if !turned_index(f, list_at(f.ast, f.ast.b.d[e], i), x, y) { return false } }
    return true
}
// x, y, or one of them with a small number added or taken away
fn turned_index(f: Front, e: int, x: int, y: int) -> bool {
    if f.ast.cv.d[e] != 0 { return false }
    if f.ast.k.d[e] == N_NAME() { return f.ast.rf.d[e] == ref_make(RK_LOCAL(), x) || f.ast.rf.d[e] == ref_make(RK_LOCAL(), y) }
    if f.ast.k.d[e] != N_BIN() || f.ast.rf.d[e] != 0 || f.ast.a.d[e] != OP_ADD() && f.ast.a.d[e] != OP_SUB() { return false }
    let b = f.ast.c.d[e]
    if f.ast.k.d[b] != N_INT() || f.ast.cv.d[b] != 0 { return false }
    return f.ast.a.d[b] >= 0 && f.ast.a.d[b] < 65536 && f.ast.k.d[f.ast.b.d[e]] == N_NAME() && turned_index(f, f.ast.b.d[e], x, y)
}
// Do all indices in e lie inside for every round? In g.s.w2 from w on: x, its bounds, the bounds of y
fn turned_inside(mut f: Front, mut g: Low, e: int, w: int) -> int {
    let k = f.ast.k.d[e]
    if g.dead == 1 { return 0 - 1 }
    if k == N_BIN() { return both_true(g, turned_inside(f, g, f.ast.b.d[e], w), turned_inside(f, g, f.ast.c.d[e], w)) }
    if k == N_UN() { return turned_inside(f, g, f.ast.b.d[e], w) }
    mut ok = truth(g, true)
    if k != N_INDEX() { return ok }
    let q = pl_through(f, g, pl(f, g, f.ast.a.d[e]))
    for i in irange(0, list_len(f.ast, f.ast.b.d[e])) {
        let a = list_at(f.ast, f.ast.b.d[e], i)
        let bin = f.ast.k.d[a] == N_BIN()
        let name = if bin { f.ast.b.d[a] } else { a }
        mut by = 0
        if bin { by = if f.ast.a.d[a] == OP_SUB() { 0 - f.ast.a.d[f.ast.c.d[a]] } else { f.ast.a.d[f.ast.c.d[a]] } }
        let from = w + if rnum(f.ast.rf.d[name]) == g.s.w2.d[w] { 1 } else { 3 }
        // 0 <= first + by and last + by <= dimension, written so that nothing wraps
        ok = both_true(g, ok, icmp(g, C_GE(), T_I64(), g.s.w2.d[from], num(g, 0 - by)))
        ok = both_true(g, ok, icmp(g, C_LE(), T_I64(), g.s.w2.d[from + 1], iop(g, O_SUB(), T_I64(), tensor_dim(f, g, q, i), num(g, by))))
    }
    return ok
}
