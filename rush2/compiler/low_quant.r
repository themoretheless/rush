// forall and exists as loops: where a clause or an assertion with one is tested, and `assert P by exhaust`, whose cases run while compiling
// (consts_proof.r).

// Goes to jy when the statement n holds, otherwise to jn
fn cond_quant(mut f: Front, mut g: Low, n: int, jy: int, jn: int) {
    let any = f.ast.a.d[n] == 1
    let c = quant_open(f, g, n)
    if c < 0 { return }
    let next = join_open(g, 0)
    // The first case that decides ends the loop
    if any { cond(f, g, f.ast.d.d[n], jy, next) } else { cond(f, g, f.ast.d.d[n], next, jn) }
    join_close(g, next)
    count_close(g, c)
    edge_to(g, if any { jn } else { jy }, no_val())
}

// Begins the loop of quantifier n; its variable has its value. -1 = this cannot be a loop
fn quant_open(mut f: Front, mut g: Low, n: int) -> int {
    let s = f.ast.c.d[n]
    let v = quant_local(f, g, n)
    let vty = if v > 0 { cty(f, g, f.lo.ty.d[v]) } else { TY_INT() }
    if f.ast.k.d[s] == N_RANGE() && f.ast.a.d[s] != 0 && f.ast.b.d[s] != 0 {
        let a = widen(g, ty_after(f, g, f.ast.a.d[s]), part(g, ex(f, g, f.ast.a.d[s]), 0))
        mut b = widen(g, ty_after(f, g, f.ast.b.d[s]), part(g, ex(f, g, f.ast.b.d[s]), 0))
        if g.dead == 1 { return 0 - 1 }
        // Behind the largest number nothing fits. Leaving it out would call a statement true that nobody has tried for it
        if f.ast.c.d[s] == 1 {
            must(g, icmp(g, C_LT(), T_I64(), b, num(g, MAX64())), site_at(f, g, K_ADD(), s))
            b = iop(g, O_ADD(), T_I64(), b, num(g, 1))
        }
        let c = count_open(g, a, b, g.w.n)
        if v > 0 { quant_set(f, g, v, vty, wrap_to(g, vty, count_at(g, c))) }
        return c
    }
    if quant_typed(f, s) {
        let count = domain_size(f, g, vty)
        if count > 0 {
            let c1 = count_open(g, num(g, 0), num(g, count), g.w.n)
            if v > 0 { quant_set(f, g, v, vty, domain_value(f, g, vty, count_at(g, c1))) }
            return c1
        }
        let e = low_err(f, g, 526, s)
        say_ty(f, vty)
        say(f, " has too many values to try all of them")
        why(f, e, f.ast.at.d[s])
        say(f, "bool, numbers of 8 and 16 bits and enums without content are small enough; a range `forall x in 0..1000` is possible too")
        g.dead = 1
        return 0 - 1
    }
    if f.ast.k.d[s] == N_RANGE() {
        let e1 = low_err(f, g, 526, s)
        say(f, "nobody can try all numbers of a range without an end")
        why(f, e1, f.ast.at.d[s])
        say(f, "write both ends, `forall x in 0..1000`")
        g.dead = 1
        return 0 - 1
    }
    let ty = ty_after(f, g, s)
    let k = f.ty.kind.d[ty]
    if of_lang(f, ty, LANG_RANGE()) {
        let r2 = ex(f, g, s)
        if g.dead == 1 { return 0 - 1 }
        let c3 = count_open(g, real(g, part(g, r2, 0)), real(g, part(g, r2, 1)), g.w.n)
        if v > 0 { quant_set(f, g, v, vty, wrap_to(g, vty, count_at(g, c3))) }
        return c3
    }
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() || of_lang(f, ty, LANG_LIST()) {
        let whole = ex(f, g, s)
        if g.dead == 1 { return 0 - 1 }
        let xs = run_seen(f, g, place_val(g, whole, row(f, g, ty), ty))
        let c2 = count_open(g, num(g, 0), part(g, xs, 1), g.w.n)
        if v > 0 {
            let r = var_row(f, g, v)
            g.s.vr.ty.d[r] = vty
            g.s.vr.pl.d[r] = run_place(f, g, xs, run_elem(f, ty), count_at(g, c2))
        }
        return c2
    }
    later(f, g, "a statement about all elements of this", s)
    return 0 - 1
}
fn quant_set(mut f: Front, mut g: Low, v: int, ty: int, x: int) {
    let r = var_row(f, g, v)
    g.s.vr.ty.d[r] = ty
    g.s.vr.pl.d[r] = place_val(g, val1(g, x), row(f, g, ty), ty)
}
// Does the quantifier run over a type?
fn quant_typed(f: Front, s: int) -> bool { return f.ast.k.d[s] >= Y_NAME() && f.ast.k.d[s] <= Y_GIVEN() }

// The variable of quantifier n, found where its body names it; 0 = nowhere
fn quant_local(mut f: Front, mut g: Low, n: int) -> int {
    let from = g.s.ext.consts.w.n
    ints_push(g.s.ext.consts.w, f.ast.d.d[n])
    mut v = 0
    while g.s.ext.consts.w.n > from && v == 0 {
        let x = ints_pop(g.s.ext.consts.w)
        if f.ast.k.d[x] == N_NAME() {
            if rk(f.ast.rf.d[x]) == RK_LOCAL() { if f.lo.node.d[rnum(f.ast.rf.d[x])] == n { v = rnum(f.ast.rf.d[x]) } }
        } else { kids(f.ast, g.s.ext.consts.w, x) }
    }
    g.s.ext.consts.w.n = from
    return v
}

// ---- types with few values -----------------------------------------------------------------------------------------------------------------
// How many values has type ty? 0 = too many, or nobody can count them
fn domain_size(mut f: Front, mut g: Low, ty: int) -> int {
    if ty == TY_BOOL() { return 2 }
    if is_int_ty(ty) { if number_bits(ty) <= 16 { return 1 << number_bits(ty) } }
    if is_enum_ty(f, ty) { if !holds_values(g, row(f, g, ty)) { return row_of_nf(f, g, ty) } }
    return 0
}
// Value number i, counted from the smallest one
fn domain_value(mut f: Front, mut g: Low, ty: int, i: int) -> int {
    if ty == TY_BOOL() { return iun(g, O_TRUNC(), T_I32(), i) }
    if is_int_ty(ty) { return wrap_to(g, ty, if domain_least(ty) == 0 { i } else { iop(g, O_ADD(), T_I64(), i, num(g, domain_least(ty))) }) }
    let r = row(f, g, ty)
    let nv = g.l.r.nf.d[r]
    if lay_parts(g, r) == 0 { return num(g, 0) }
    mut x = num(g, g.l.v.tag.d[g.l.r.fs.d[r] + nv - 1])
    for j in irange(0, nv - 1) { x = choose(g, icmp(g, C_EQ(), T_I64(), i, num(g, nv - 2 - j)), num(g, g.l.v.tag.d[g.l.r.fs.d[r] + nv - 2 - j]), x) }
    return refit(g, x, g.l.st.d[g.l.r.at.d[r]])
}
fn domain_least(ty: int) -> int { return if ty == TY_I8() { 0 - 128 } else if ty == TY_I16() { 0 - 32768 } else { 0 } }
