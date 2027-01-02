// What the types bring along: traits that the machine or the compiler has, conversions through the library, names of foreign functions.

// The call n of trait function d0 for the types xt, which nobody wrote: `to` is IMPL_*
fn auto_call(mut f: Front, mut g: Low, n: int, d0: int, xt: int, to: int) -> int {
    let c = cl_open(f, g, d0, xt, n)
    let writes = g.s.ext.written.n
    cl_list(f, g, c, if rk(f.ast.rf.d[n]) == RK_METHOD() { f.ast.a.d[callee(f, n)] } else { 0 }, f.ast.b.d[n])
    let v = auto_values(f, g, n, d0, xt, to, c)
    dim_written(f, g, writes, n)
    return v
}

fn auto_values(mut f: Front, mut g: Low, n: int, d0: int, xt: int, to: int, c: int) -> int {
    g.s.ar.d[c] = d0
    g.s.ar.d[c + 1] = xt
    let rty = cl_result(f, g, c)
    if g.dead == 1 { g.s.ar.n = c ; return none_of(f, g, rty) }
    if to == IMPL_DYN() { let w = dyn_method(f, g, n, d0, xt, c) ; return if g.dead == 1 { none_of(f, g, rty) } else { w } }
    let td = f.de.own.d[d0]
    let ty = if cl_np(g, c) > 0 { cl_ty(g, c, 0) } else { 0 }
    let a = if cl_np(g, c) > 0 { cl_get(g, c, 0) } else { no_val() }
    let b = if cl_np(g, c) > 1 { cl_get(g, c, 1) } else { no_val() }
    mut r = 0 - 1
    if td == lang_of(f, LANG_EQ()) { r = val1(g, val_equal(f, g, a, b, ty, n)) }
    if td == lang_of(f, LANG_NEG()) { r = val1(g, ar_neg(f, g, n, ty, part(g, a, 0))) }
    let op = trait_op(f, td)
    if op != 0 { r = op_machine(f, g, n, op, ty, a, b) }
    if r < 0 {
        ice(f, g, "a function of a trait that nobody wrote", n)
        r = none_of(f, g, rty)
    }
    g.s.ar.n = c
    return r
}
fn trait_op(f: Front, td: int) -> int {
    if td == lang_of(f, LANG_ADD()) { return OP_ADD() }
    if td == lang_of(f, LANG_SUB()) { return OP_SUB() }
    if td == lang_of(f, LANG_MUL()) { return OP_MUL() }
    if td == lang_of(f, LANG_DIV()) { return OP_DIV() }
    if td == lang_of(f, LANG_REM()) { return OP_REM() }
    return 0
}

// ---- conversions that call the library ------------------------------------------------------------------------------------------------
// A container or sequence where something that is asked again and again is wanted: x.iter()
fn conv_iter(mut f: Front, mut g: Low, v: int, ty: int, to: int, n: int) -> int {
    let d = member_find(f, lang_of(f, LANG_SEQ()), word(f, WR_ITER()))
    if d == 0 || g.dead == 1 { if g.dead == 0 { ice(f, g, "no iter", n) } ; return none_of(f, g, to) }
    // The type of the elements is the last argument of what comes out: Cursor<S, T>
    let args = f.ty.b.d[to]
    let base = f.ix.stk.n
    ints_push(f.ix.stk, ty)
    ints_push(f.ix.stk, if is_run_ty(f, ty) { run_elem(f, ty) } else { ty_head(f.ty, tl_at(f.ty, args, tl_len(f.ty, args) - 1)) })
    let h = fn_real(f, g, d, stk_list(f, base))
    if h <= 0 {
        // Map, Set and others have an iter of their own
        let own = if method_find(f, ty, word(f, WR_ITER()), g.s.out) == 1 { g.s.out.d[0] } else { 0 }
        if own == 0 || f.de.kind.d[f.de.own.d[own]] == D_TRAIT() { ice(f, g, "no iter for this type", n) ; return none_of(f, g, to) }
        g.m.pos = n
        return call_with(f, g, own, g.s.out.d[1], v, ty, 0, 0)
    }
    g.m.pos = n
    return call_with(f, g, h, g.s.real, v, ty, 0, 0)
}

// A container in the head of a loop `mut c` or in front of a chain there: what its iter_mut() gives, and the conversions behind that
fn ex_places(mut f: Front, mut g: Low, n: int) -> int {
    let x = if f.ast.k.d[n] == N_MUT() { f.ast.a.d[n] } else { n }
    let q = pl_named(f, g, x, f.ast.k.d[x])
    if q < 0 && g.dead == 0 { ice(f, g, "a loop that changes something without a place", n) }
    if g.dead == 1 { return none_of(f, g, ty_after(f, g, n)) }
    let p = pl_through(f, g, q)
    let ty = g.s.pl.ty.d[p]
    let run = is_run_ty(f, ty) || of_lang(f, ty, LANG_LIST()) || f.ty.kind.d[ty] == K_ARR()
    let own = if run { ty_make(f.ty, K_MRUN(), run_elem(f, ty), 0) } else { ty }
    if method_find(f, own, word(f, WR_ITER_MUT()), g.s.out) != 1 { ice(f, g, "no iter_mut for this type", n) ; return none_of(f, g, ty_after(f, g, n)) }
    g.m.pos = n
    let c = cl_open(f, g, g.s.out.d[0], g.s.out.d[1], n)
    if run { cl_self(f, g, c, run_excl(g, run_seen(f, g, p), n), own, n) } else { cl_place(g, c, 0, p, n) }
    mut t = cl_result(f, g, c)
    mut v = cl_go(f, g, c, 0 - 1)
    for i in irange(1, 4) {
        let k = (f.ast.cv.d[n] >> (8 * i)) & 255
        if k != 0 && g.dead == 0 {
            let to = conv_type(f, g, n, i, t)
            v = conv_step(f, g, n, k, v, t, to)
            t = to
        }
    }
    return v
}

fn conv_error(mut f: Front, mut g: Low, v: int, ty: int, to: int, n: int) -> int { return error_as(f, g, n, v, ty, to) }

// Any error as the general one: Error.of(e) of the library
fn error_box(mut f: Front, mut g: Low, n: int, x: int, from: int, to: int) -> int {
    let d = if assoc_find(f, to, name_of_str(f.nm, "of"), g.s.out) > 0 { g.s.out.d[0] } else { 0 }
    if d == 0 || g.dead == 1 { if g.dead == 0 { ice(f, g, "Error.of is missing", n) } ; return none_of(f, g, to) }
    g.m.pos = n
    return call_with(f, g, d, tl_one(f.ty, from), x, from, 0, 0)
}

// Any value as Json: Json.from(x) of the library
fn conv_json(mut f: Front, mut g: Low, v: int, ty: int, to: int, n: int) -> int {
    let d = if assoc_find(f, to, name_of_str(f.nm, "from"), g.s.out) > 0 { g.s.out.d[0] } else { 0 }
    if d == 0 || g.dead == 1 { if g.dead == 0 { ice(f, g, "Json.from is missing", n) } ; return none_of(f, g, to) }
    g.m.pos = n
    return call_with(f, g, d, tl_one(f.ty, ty), v, ty, 0, 0)
}

// The name for the linker: @symbol("name"), or that of the declaration
fn symbol_of(mut f: Front, d: int) -> int {
    if has_flag(f, d, DF_SYMBOL()) {
        let list = dec(f.ast, f.de.node.d[d], R_ATTRS())
        let word1 = name_of_str(f.nm, "symbol")
        for i in irange(0, list_len(f.ast, list)) {
            let a = list_at(f.ast, list, i)
            if f.ast.a.d[a] == word1 {
                let x = f.ast.a.d[list_at(f.ast, f.ast.b.d[a], 0)]
                if f.ast.k.d[x] == N_STR() { return name_of(f.nm, f.src.lits.d, f.ast.a.d[x], f.ast.b.d[x]) }
                return f.ast.a.d[x]
            }
        }
    }
    return f.de.name.d[d]
}
