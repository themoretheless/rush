// Decisions: conditions, `if`, `match`, `?`, `??`, `let .. else`.
//
// A split is a value of an enum that is taken apart as soon as it is known: one join for each variant somebody asks for, which gets the
// content of the variant, one for the rest, and one for values whose variant only the running program knows; that one is closed first and
// dispatches to the others.

struct Splits {
    row: Ints, ty: Ints, node: Ints,
    jv: Ints,                           // place in p of the joins of its variants: number + 1, 0 = none of its own
    rest: Ints, own: Ints,              // join of all other variants or -1; 1 = it belongs to the split
    whole: Ints,                        // 1 = the rest carries the value
    any: Ints,
    who: Ints,                          // variable of the trace that holds the value behind the joins
    p: Ints
}

fn splits_new() -> Splits {
    let n = 64
    return Splits { row: ints_new(n), ty: ints_new(n), node: ints_new(n), jv: ints_new(n), rest: ints_new(n), own: ints_new(n), whole: ints_new(n), any: ints_new(n), who: ints_new(n), p: ints_new(n) }
}
fn splits_begin(mut g: Low) {
    g.s.sp.row.n = 0 ; g.s.sp.ty.n = 0 ; g.s.sp.node.n = 0 ; g.s.sp.jv.n = 0 ; g.s.sp.rest.n = 0 ; g.s.sp.own.n = 0 ; g.s.sp.whole.n = 0
    g.s.sp.any.n = 0 ; g.s.sp.who.n = 0 ; g.s.sp.p.n = 0
}

fn split_new(mut f: Front, mut g: Low, ty: int, n: int) -> int {
    let r = row(f, g, ty)
    ints_push(g.s.sp.row, r)
    ints_push(g.s.sp.ty, ty)
    ints_push(g.s.sp.node, n)
    ints_push(g.s.sp.jv, g.s.sp.p.n)
    for i in irange(0, g.l.r.nf.d[r]) { ints_push(g.s.sp.p, 0) }
    ints_push(g.s.sp.rest, 0 - 1)
    ints_push(g.s.sp.own, 0)
    ints_push(g.s.sp.whole, 0)
    ints_push(g.s.sp.any, 0 - 1)
    return ints_push(g.s.sp.who, mem_temp(f, g, ty, n))
}
fn split_join(g: Low, s: int, i: int) -> int { return g.s.sp.p.d[g.s.sp.jv.d[s] + i] - 1 }

// Variant i gets a join of its own
fn split_want(mut g: Low, s: int, i: int) {
    let at = g.s.sp.jv.d[s] + i
    if g.s.sp.p.d[at] == 0 { g.s.sp.p.d[at] = join_open(g, lay_variant(g.l, g.s.sp.row.d[s], i)) + 1 }
}
// All other variants go to join j, or to one of the split; then the join for unknown variants. After this nothing is opened
fn split_ready(mut g: Low, s: int, j: int) {
    let r = g.s.sp.row.d[s]
    mut left = false
    for i in irange(0, g.l.r.nf.d[r]) { if split_join(g, s, i) < 0 { left = true } }
    if left {
        if j >= 0 { g.s.sp.rest.d[s] = j } else {
            g.s.sp.own.d[s] = 1
            g.s.sp.rest.d[s] = join_open(g, if g.s.sp.whole.d[s] == 1 { r } else { 0 })
        }
    }
    g.s.sp.any.d[s] = join_open(g, r)
}

// The content of variant i of the enum value v
fn content_of(mut g: Low, v: int, r: int, i: int) -> int {
    let q = place_variant(g, place_val(g, v, r, 0), i)
    if lay_parts(g, g.s.pl.row.d[q]) == 0 { return no_val() }
    if g.l.r.mem.d[r] == 1 { return v }
    return place_read(g, q)
}

// The value is variant i with content vf
fn split_known(mut f: Front, mut g: Low, s: int, i: int, vf: int, n: int, lev: int) {
    if g.dead == 1 { return }
    let r = g.s.sp.row.d[s]
    let ty = g.s.sp.ty.d[s]
    mut c = vf
    if g.s.sp.who.d[s] >= 0 && vf != no_val() {
        if holder(g, vf) >= 0 {
            let v = variant_value(f, g, ty, i, vf)
            let w = mem_get(f, g, g.s.sp.who.d[s], 0, v, ty, n)
            if w != v { c = content_of(g, w, r, i) }
        }
    }
    scopes_free(g, lev)
    let j = split_join(g, s, i)
    if j >= 0 { edge_to(g, j, c) }
    else if g.s.sp.rest.d[s] >= 0 { edge_to(g, g.s.sp.rest.d[s], if g.s.sp.whole.d[s] == 1 && g.s.sp.own.d[s] == 1 { variant_value(f, g, ty, i, c) } else { no_val() }) }
    else { g.dead = 1 }
}

// The value v, whose variant may be known all the same
fn split_value(mut f: Front, mut g: Low, s: int, v: int, ty: int, n: int, lev: int) {
    if g.dead == 1 { return }
    let r = g.s.sp.row.d[s]
    let i = known_variant(g, v, r)
    if i >= 0 { split_known(f, g, s, i, content_of(g, v, r, i), n, lev) ; return }
    let w = mem_get(f, g, g.s.sp.who.d[s], 0, v, ty, n)
    scopes_free(g, lev)
    edge_to(g, g.s.sp.any.d[s], w)
}

// The variant of an enum value when the walk knows it, otherwise -1
fn known_variant(mut g: Low, v: int, r: int) -> int {
    let kind = g.l.r.kind.d[r]
    let nv = g.l.r.nf.d[r]
    if nv == 1 { return 0 }
    if kind == LK_MENUM() { return 0 - 1 }
    let x = part(g, v, if kind == LK_NICHE() { g.l.r.ns.d[r] } else { 0 })
    if x < 0 { return 0 - 1 }
    if !is_kst(g, x) {
        // An address is never 0
        if kind == LK_NICHE() && g.m.ins.op[x] == O_ADDR() { return nichefull(g, r) }
        return 0 - 1
    }
    for i in irange(0, nv) {
        let vr = g.l.r.fs.d[r] + i
        if !(kind == LK_NICHE() && g.l.v.n.d[vr] > 0) && g.l.v.tag.d[vr] == cval(g, x) { return i }
    }
    if kind == LK_NICHE() { return nichefull(g, r) }
    return 0 - 1
}

// Closes the join for unknown variants: from there to the others
fn split_dispatch(mut f: Front, mut g: Low, s: int) {
    let v = join_close(g, g.s.sp.any.d[s])
    if g.dead == 1 { return }
    let r = g.s.sp.row.d[s]
    if g.s.sp.who.d[s] >= 0 { hold_set(g, v, g.s.sp.who.d[s], 0, 0) }
    dispatch(f, g, s, v, r)
}

// The number that tells the variants apart, as an i64
fn tag_part(mut g: Low, p0: int) -> int {
    let p = place_open(g, p0)
    let r = g.s.pl.row.d[p]
    let kind = g.l.r.kind.d[r]
    if kind == LK_MENUM() { return put_load(g, T_I64(), g.s.pl.a.d[p], g.s.pl.b.d[p], g.s.pl.c.d[p], g.l.r.ns.d[r] + g.s.pl.fl.d[p]) }
    let x = real(g, place_part(g, p, if kind == LK_NICHE() { g.l.r.ns.d[r] } else { 0 }))
    return refit(g, x, T_I64())
}

fn dispatch(mut f: Front, mut g: Low, s: int, v: int, r: int) {
    let nv = g.l.r.nf.d[r]
    let kind = g.l.r.kind.d[r]
    let p = place_val(g, v, r, g.s.sp.ty.d[s])
    let rest = g.s.sp.rest.d[s]
    let vrest = if rest >= 0 && g.s.sp.own.d[s] == 1 && g.s.sp.whole.d[s] == 1 { v } else { no_val() }
    // Where everything goes that is not named: the rest, the variant with content of an option, or the last variant
    mut def = 0 - 1
    if kind == LK_NICHE() { def = nichefull(g, r) }
    else if rest < 0 { def = nv - 1 }
    let dj = if def >= 0 { split_join(g, s, def) } else { 0 - 1 }
    let w = g.w.n
    for i in irange(0, nv) {
        let j = split_join(g, s, i)
        if i != def && (j >= 0 || kind == LK_NICHE() && dj >= 0) {
            ints_push(g.w, i)
        }
    }
    let k = g.w.n - w
    let to = if dj >= 0 { dj } else { rest }
    let vd = if dj >= 0 { content_of(g, v, r, def) } else { vrest }
    if k == 0 {
        g.w.n = w
        if to < 0 { g.dead = 1 } else { edge_to(g, to, vd) }
        return
    }
    // Contents first: everything has to stand in front of the jump
    for i in irange(0, k) {
        let u = g.w.d[w + i]
        ints_push(g.w, if split_join(g, s, u) >= 0 { content_of(g, v, r, u) } else { vrest })
    }
    let tag = tag_part(g, p)
    if k == 1 {
        let one = g.w.d[w]
        let j1 = if split_join(g, s, one) >= 0 { split_join(g, s, one) } else { rest }
        let c = icmp(g, C_EQ(), T_I64(), tag, num(g, g.l.v.tag.d[g.l.r.fs.d[r] + one]))
        let t = ir_br(g.m, real(g, c), 0 - 1, 0 - 1)
        edge_new(g, j1, t, 0, g.w.d[w + 1])
        if to >= 0 { edge_new(g, to, t, 1, vd) }
        g.w.n = w
        g.dead = 1
        return
    }
    let at = g.m.pool.n
    for i in irange(0, k) {
        ints_push(g.m.pool, g.l.v.tag.d[g.l.r.fs.d[r] + g.w.d[w + i]])
        ints_push(g.m.pool, 0 - 1)
    }
    let t = emit(g.m, O_SWITCH(), T_NONE(), tag, at, 0 - 1, k, 0)
    for i in irange(0, k) {
        let u = g.w.d[w + i]
        edge_new(g, if split_join(g, s, u) >= 0 { split_join(g, s, u) } else { rest }, t, i + 1, g.w.d[w + k + i])
    }
    if to >= 0 { edge_new(g, to, t, 0, vd) }
    g.w.n = w
    g.dead = 1
}

// ---- names in patterns ------------------------------------------------------------------------------------------------------
// The variables of a pattern get parts in g.cur, so that several ways may lead to where they are used. Before the joins are opened
fn pat_vars(mut f: Front, mut g: Low, p: int) {
    if p == 0 || g.dead == 1 { return }
    let k = f.ast.k.d[p]
    if (k == P_BIND() || k == P_RUN()) && rk(f.ast.rf.d[p]) == RK_LOCAL() {
        let v = rnum(f.ast.rf.d[p])
        var_make(f, g, v, cty(f, g, f.lo.ty.d[v]), p)
    }
    if k == P_BIND() { pat_vars(f, g, f.ast.b.d[p]) }
    if k == P_CTOR() {
        let args = f.ast.b.d[p]
        for i in irange(0, list_len(f.ast, args)) { pat_vars(f, g, f.ast.a.d[list_at(f.ast, args, i)]) }
    }
    if k == P_TUPLE() || k == P_RUN() {
        let l1 = f.ast.a.d[p]
        for i in irange(0, list_len(f.ast, l1)) { pat_vars(f, g, list_at(f.ast, l1, i)) }
    }
    if k == P_RUN() {
        let l2 = f.ast.b.d[p]
        for i in irange(0, list_len(f.ast, l2)) { pat_vars(f, g, list_at(f.ast, l2, i)) }
    }
    // All alternatives have the same names
    if k == P_OR() { if list_len(f.ast, f.ast.a.d[p]) > 0 { pat_vars(f, g, list_at(f.ast, f.ast.a.d[p], 0)) } }
}

// The names of a pattern are bound anew: the walk may come here again with another value
fn pat_clear(mut f: Front, mut g: Low, p: int) {
    if p == 0 { return }
    let k = f.ast.k.d[p]
    if (k == P_BIND() || k == P_RUN()) && rk(f.ast.rf.d[p]) == RK_LOCAL() { g.s.vr.pl.d[var_row(f, g, rnum(f.ast.rf.d[p]))] = 0 - 1 }
    if k == P_BIND() { pat_clear(f, g, f.ast.b.d[p]) }
    if k == P_CTOR() {
        let args = f.ast.b.d[p]
        for i in irange(0, list_len(f.ast, args)) { pat_clear(f, g, f.ast.a.d[list_at(f.ast, args, i)]) }
    }
    if k == P_TUPLE() || k == P_RUN() || k == P_OR() {
        let l1 = f.ast.a.d[p]
        for i in irange(0, list_len(f.ast, l1)) { pat_clear(f, g, list_at(f.ast, l1, i)) }
    }
    if k == P_RUN() {
        let l2 = f.ast.b.d[p]
        for i in irange(0, list_len(f.ast, l2)) { pat_clear(f, g, list_at(f.ast, l2, i)) }
    }
}
// Pattern p, which always matches, against what stands at q
fn pat_take(mut f: Front, mut g: Low, p: int, q: int) {
    pat_clear(f, g, p)
    pat_test(f, g, p, q, 0 - 1)
}

// Those of the `let` parts of a condition
fn cond_vars(mut f: Front, mut g: Low, n: int) {
    let k = f.ast.k.d[n]
    if k == N_LETCOND() { if f.ast.k.d[f.ast.b.d[n]] != N_MUT() { pat_vars(f, g, f.ast.a.d[n]) } }
    if k == N_BIN() && f.ast.a.d[n] == OP_LAND() {
        cond_vars(f, g, f.ast.b.d[n])
        cond_vars(f, g, f.ast.c.d[n])
    }
}

// Variable v of a pattern gets what stands at q. A pattern over `mut x` gives second names for places
fn pat_name_set(mut f: Front, mut g: Low, v: int, q: int, n: int) {
    let r = var_row(f, g, v)
    let ty = cty(f, g, f.lo.ty.d[v])
    if g.s.pmut == 1 {
        g.s.vr.ty.d[r] = ty
        ints_set(g.s.vr.pl, r, place_excl(f, g, q, n))
        return
    }
    // An element that is a second name itself: for p in mut xs.rev()
    if f.ty.kind.d[g.s.pl.ty.d[q]] == K_MUT() && g.s.vr.pl.d[r] < 0 && g.dead == 0 {
        let z = pl_through(f, g, q)
        g.s.vr.ty.d[r] = g.s.pl.ty.d[z]
        g.s.vr.pl.d[r] = z
        return
    }
    if g.s.vr.pl.d[r] < 0 {
        // A pattern looks at the value; what it names stays where it is
        g.s.me.reads = 1
        var_bind_new(f, g, v, place_read(g, q), ty, f.lo.mu.d[v], n)
        g.s.me.reads = 0
        return
    }
    let p = g.s.vr.pl.d[r]
    g.s.me.reads = 1
    place_put(g, p, mem_get(f, g, g.s.pl.who.d[p], 0, place_read(g, q), ty, n))
    g.s.me.reads = 0
}

// A second name for a place, used instead of it from now on
fn place_excl(f: Front, mut g: Low, q: int, n: int) -> int {
    let p = place_twin(g, q)
    if g.s.pl.who.d[q] >= 0 && g.dead == 0 {
        mem_at(g)
        let from = if is_alias(f, g.s.pl.ty.d[q]) { lent_find(g, g.s.pl.who.d[q], g.s.pl.path.d[q]) } else { g.s.pl.who.d[q] + (g.s.pl.path.d[q] << 32) }
        g.s.pl.who.d[p] = share_name(g, mt_excl(g.t, from & 4294967295, from >> 32, n), from & 4294967295)
        g.s.pl.path.d[p] = 0
    }
    return p
}

// ---- tests ----------------------------------------------------------------------------------------------------------------------------
// Control goes on here when c holds, otherwise to join no (-1: it always holds)
fn need_or(mut g: Low, c: int, no: int) {
    if g.dead == 1 || no < 0 { return }
    let yes = join_open(g, 0)
    edge_pair(g, c, yes, no)
    join_close(g, yes)
}

// Is the enum at q its variant i? A truth value
fn is_variant(mut g: Low, q0: int, i: int) -> int {
    let q = place_open(g, q0)
    let r = g.s.pl.row.d[q]
    if g.dead == 1 { return 0 - 1 }
    if g.l.r.nf.d[r] == 1 { return truth(g, true) }
    let tag = tag_part(g, q)
    let vr = g.l.r.fs.d[r] + i
    if g.l.r.kind.d[r] == LK_NICHE() && nichefull(g, r) == i {
        if known_address(g, tag) { return truth(g, true) }
        let empty = g.l.r.nf.d[r] - 1
        mut first = 0
        for u in irange(0, 2) { if u != i { first = g.l.v.tag.d[g.l.r.fs.d[r] + u] ; break } }
        if empty == 1 { return icmp(g, C_NE(), T_I64(), tag, num(g, first)) }
        return icmp(g, C_UGE(), T_I64(), iop(g, O_SUB(), T_I64(), tag, num(g, first)), num(g, empty))
    }
    return icmp(g, C_EQ(), T_I64(), tag, num(g, g.l.v.tag.d[vr]))
}
fn known_address(g: Low, x: int) -> bool { return x >= 0 && (g.m.ins.op[x] == O_ADDR() || g.m.ins.op[x] == O_SLOT()) }

// Goes to join no unless pattern p matches what stands at q; its names get their values
fn pat_test(mut f: Front, mut g: Low, p: int, q: int, no: int) {
    if g.dead == 1 || p == 0 { return }
    let k = f.ast.k.d[p]
    if k == P_WILD() { return }
    if k != P_BIND() && f.ty.kind.d[g.s.pl.ty.d[q]] == K_MUT() {
        // An element that is a second name itself: its parts are second names for parts of the place
        let before = g.s.pmut
        g.s.pmut = 1
        pat_test(f, g, p, pl_through(f, g, q), no)
        g.s.pmut = before
        return
    }
    if k == P_BIND() {
        let rf = f.ast.rf.d[p]
        if rk(rf) == RK_VARIANT() { need_or(g, is_variant(g, q, rnum(rf)), no) ; return }
        if rk(rf) == RK_DECL() { need_or(g, pat_equal(f, g, q, const_value(f, g, rnum(rf), 0, ty_of(f, g, p), p), ty_of(f, g, p), p), no) ; return }
        // The inner pattern first: a name of a pattern that does not match has no value
        pat_test(f, g, f.ast.b.d[p], q, no)
        if rk(rf) == RK_LOCAL() { pat_name_set(f, g, rnum(rf), q, p) }
        return
    }
    if k == P_LIT() { need_or(g, pat_literal_is(f, g, f.ast.a.d[p], q, p), no) ; return }
    if k == P_RANGE() { pat_between(f, g, p, q, no) ; return }
    if k == P_CTOR() {
        let rf = f.ast.rf.d[p]
        mut at = q
        if rk(rf) == RK_VARIANT() {
            need_or(g, is_variant(g, q, rnum(rf)), no)
            at = place_variant(g, q, rnum(rf))
        }
        pat_parts(f, g, p, at, no)
        return
    }
    if k == P_TUPLE() {
        let list = f.ast.a.d[p]
        for i in irange(0, list_len(f.ast, list)) { pat_test(f, g, list_at(f.ast, list, i), part_place(f, g, q, i), no) }
        return
    }
    if k == P_RUN() { pat_elements(f, g, p, q, no) ; return }
    if k == P_OR() { pat_choice(f, g, p, q, no) }
}

fn pat_parts(mut f: Front, mut g: Low, p: int, at: int, no: int) {
    let args = f.ast.b.d[p]
    for i in irange(0, list_len(f.ast, args)) {
        let a = list_at(f.ast, args, i)
        if g.dead == 0 && f.ast.k.d[f.ast.a.d[a]] != P_WILD() { pat_test(f, g, f.ast.a.d[a], part_place(f, g, at, rnum(f.ast.rf.d[a])), no) }
    }
}

fn pat_choice(mut f: Front, mut g: Low, p: int, q: int, no: int) {
    let list = f.ast.a.d[p]
    let n = list_len(f.ast, list)
    let ok = join_open(g, 0)
    for i in irange(0, n) {
        if g.dead == 0 {
            if i == n - 1 {
                pat_test(f, g, list_at(f.ast, list, i), q, no)
                edge_to(g, ok, no_val())
            } else {
                let next = join_open(g, 0)
                pat_test(f, g, list_at(f.ast, list, i), q, next)
                edge_to(g, ok, no_val())
                join_close(g, next)
            }
        }
    }
    join_close(g, ok)
}

fn pat_literal_is(mut f: Front, mut g: Low, x: int, q: int, p: int) -> int {
    let k = f.ast.k.d[x]
    if k == N_NONE() { return is_variant(g, q, OPT_NONE()) }
    let ty = g.s.pl.ty.d[q]
    if k == N_BOOL() {
        let c = place_part(g, q, 0)
        return if f.ast.a.d[x] != 0 { real(g, c) } else { logic_not(g, c) }
    }
    return pat_equal(f, g, q, ex(f, g, x), ty_after(f, g, x), p)
}

// Is what stands at q equal to value v of type vty?
fn pat_equal(mut f: Front, mut g: Low, q: int, v: int, vty: int, p: int) -> int {
    let ty = g.s.pl.ty.d[q]
    let w = place_read(g, q)
    if g.dead == 1 { return 0 - 1 }
    if ty <= TY_F64() && vty <= TY_F64() {
        mut y = part(g, v, 0)
        if ty != vty { y = num_conv(f, g, p, vty, ty, y) }
        return ar_cmp(g, OP_EQ(), ty, part(g, w, 0), y)
    }
    if vty == TY_STR() && ty != TY_STR() { return val_equal(f, g, freeze(f, g, w, ty, TY_STR()), v, TY_STR(), p) }
    return val_equal(f, g, w, v, ty, p)
}

fn pat_between(mut f: Front, mut g: Low, p: int, q: int, no: int) {
    let ty = g.s.pl.ty.d[q]
    let x = place_part(g, q, 0)
    let a = f.ast.a.d[p]
    let b = f.ast.b.d[p]
    if a != 0 { need_or(g, ar_cmp(g, OP_GE(), ty, x, part(g, ex(f, g, a), 0)), no) }
    if b != 0 { need_or(g, ar_cmp(g, if f.ast.c.d[p] == 1 { OP_LE() } else { OP_LT() }, ty, x, part(g, ex(f, g, b), 0)), no) }
}

// Parts that node n makes in this activation of its function
fn group_of(g: Low, n: int) -> int { return n + ((g.s.act + 1) << 32) }
fn pat_apart(f: Front, mut g: Low, q: int, n: int) -> int {
    if g.s.pmut == 0 || g.s.pl.who.d[q] < 0 || g.dead == 1 { return q }
    let p = place_excl(f, g, q, n)
    mt_apart(g.t, g.s.pl.who.d[p], group_of(g, n))
    return p
}
// [a, b, .., z]
fn pat_elements(mut f: Front, mut g: Low, p: int, q: int, no: int) {
    mut v = run_seen(f, g, q)
    if g.dead == 1 { return }
    // Second names for different elements do not disturb each other: one alias of the run, each element an alias of its own made from it
    if g.s.pmut == 1 { v = run_excl(g, v, p) }
    let l1 = f.ast.a.d[p]
    let l2 = f.ast.b.d[p]
    let n1 = list_len(f.ast, l1)
    let n2 = list_len(f.ast, l2)
    let len = part(g, v, 1)
    if f.ast.c.d[p] == 0 { need_or(g, icmp(g, C_EQ(), T_I64(), len, num(g, n1 + n2)), no) }
    else if n1 + n2 > 0 { need_or(g, icmp(g, C_GE(), T_I64(), len, num(g, n1 + n2)), no) }
    if g.dead == 1 { return }
    let e = run_elem(f, g.s.pl.ty.d[q])
    for i in irange(0, n1) { pat_test(f, g, list_at(f.ast, l1, i), pat_apart(f, g, run_place(f, g, v, e, num(g, i)), p), no) }
    if rk(f.ast.rf.d[p]) == RK_LOCAL() {
        mut m = val2(g, run_address(f, g, v, e, num(g, n1)), iop(g, O_SUB(), T_I64(), len, num(g, n1 + n2)))
        hold_as(g, m, v)
        if g.s.pmut == 1 { m = run_excl(g, m, p) ; if holder(g, m) >= MT_ALIAS() { mt_apart(g.t, holder(g, m), group_of(g, p)) } }
        let x = rnum(f.ast.rf.d[p])
        let ty = cty(f, g, f.lo.ty.d[x])
        let r = var_row(f, g, x)
        if g.s.vr.pl.d[r] < 0 || g.s.pmut == 1 { var_bind_new(f, g, x, m, ty, 0, p) }
        else { place_put(g, g.s.vr.pl.d[r], mem_get(f, g, g.s.pl.who.d[g.s.vr.pl.d[r]], 0, m, ty, p)) }
    }
    for i in irange(0, n2) { pat_test(f, g, list_at(f.ast, l2, i), pat_apart(f, g, run_place(f, g, v, e, iop(g, O_SUB(), T_I64(), len, num(g, n2 - i))), p), no) }
}

// ---- conditions --------------------------------------------------------------------------------------------------------------------------
// Control goes to join jy when n holds, otherwise to jn
fn cond(mut f: Front, mut g: Low, n: int, jy: int, jn: int) {
    if g.dead == 1 { return }
    let k = f.ast.k.d[n]
    if f.ast.cv.d[n] == 0 {
        if k == N_BIN() {
            let op = f.ast.a.d[n]
            if op == OP_LAND() || op == OP_LOR() {
                let m = join_open(g, 0)
                if op == OP_LAND() { cond(f, g, f.ast.b.d[n], m, jn) } else { cond(f, g, f.ast.b.d[n], jy, m) }
                join_close(g, m)
                cond(f, g, f.ast.c.d[n], jy, jn)
                return
            }
        }
        if k == N_UN() { if f.ast.a.d[n] == OP_NOT() && f.ast.rf.d[n] == 0 { cond(f, g, f.ast.b.d[n], jn, jy) ; return } }
        if k == N_QUANT() { cond_quant(f, g, n, jy, jn) ; return }
        if k == N_LETCOND() { let_cond(f, g, f.ast.a.d[n], f.ast.b.d[n], jy, jn) ; return }
        if k == N_IS() { if !plain_test(f, f.ast.b.d[n]) { let_cond(f, g, f.ast.b.d[n], f.ast.a.d[n], jy, jn) ; return } }
        if has_ways(f, n, k) {
            go(f, g, n, dest_new(g, DK_COND(), jy, jn, 0))
            return
        }
    }
    let v = ex(f, g, n)
    if g.dead == 0 { edge_pair(g, part(g, v, 0), jy, jn) }
}

// Expression e matched against p, whose names are declared
fn let_cond(mut f: Front, mut g: Low, p: int, e: int, jy: int, jn: int) {
    if f.ast.k.d[e] == N_MUT() {
        let before = g.s.pmut
        let q = pl(f, g, f.ast.a.d[e])
        g.s.pmut = 1
        pat_test(f, g, p, q, jn)
        g.s.pmut = before
        edge_to(g, jy, no_val())
        return
    }
    let ty = ty_after(f, g, e)
    if !is_enum_ty(f, ty) || g.dead == 1 {
        let v = ex(f, g, e)
        pat_test(f, g, p, place_val(g, v, row(f, g, ty), ty), jn)
        edge_to(g, jy, no_val())
        return
    }
    let s = split_new(f, g, ty, e)
    split_marks(f, g, s, p)
    split_ready(g, s, if g.s.sp.whole.d[s] == 1 { 0 - 1 } else if pat_rest(f, p) { 0 - 1 } else { jn })
    go(f, g, e, dest_new(g, DK_SPLIT(), s, 0, 0))
    split_dispatch(f, g, s)
    split_arms(f, g, s, p, 0, jy, jn)
}

// Which variants does pattern p name? It is the pattern of the whole value
fn split_marks(mut f: Front, mut g: Low, s: int, p: int) {
    let k = f.ast.k.d[p]
    if k == P_BIND() {
        if rk(f.ast.rf.d[p]) == RK_VARIANT() { split_want(g, s, rnum(f.ast.rf.d[p])) ; return }
        if rk(f.ast.rf.d[p]) == RK_LOCAL() || rk(f.ast.rf.d[p]) == RK_DECL() { g.s.sp.whole.d[s] = 1 }
        if f.ast.b.d[p] != 0 { split_marks(f, g, s, f.ast.b.d[p]) }
    }
    if k == P_CTOR() && rk(f.ast.rf.d[p]) == RK_VARIANT() { split_want(g, s, rnum(f.ast.rf.d[p])) }
    if k == P_LIT() { if f.ast.k.d[f.ast.a.d[p]] == N_NONE() { split_want(g, s, OPT_NONE()) } }
    if k == P_OR() {
        let list = f.ast.a.d[p]
        for i in irange(0, list_len(f.ast, list)) { split_marks(f, g, s, list_at(f.ast, list, i)) }
    }
}

// May pattern p match variants that it does not name?
fn pat_rest(f: Front, p: int) -> bool {
    let k = f.ast.k.d[p]
    if k == P_WILD() { return true }
    if k == P_BIND() {
        if rk(f.ast.rf.d[p]) == RK_VARIANT() { return false }
        return f.ast.b.d[p] == 0 || pat_rest(f, f.ast.b.d[p])
    }
    if k == P_OR() {
        let list = f.ast.a.d[p]
        for i in irange(0, list_len(f.ast, list)) { if pat_rest(f, list_at(f.ast, list, i)) { return true } }
    }
    return false
}

// Behind the split: for every variant pattern p is tested, or the arms of a match (p = 0, list of arms, first of their joins in p)
fn split_arms(mut f: Front, mut g: Low, s: int, p: int, arms: int, jy: int, jn: int) {
    let r = g.s.sp.row.d[s]
    for i in irange(0, g.l.r.nf.d[r]) {
        let j = split_join(g, s, i)
        if j >= 0 {
            let v = join_close(g, j)
            if g.dead == 0 {
                if g.s.sp.who.d[s] >= 0 { hold_set(g, v, g.s.sp.who.d[s], 0, 0) }
                if arms == 0 { arm_known(f, g, s, i, v, p, 0, jy) ; edge_to(g, jn, no_val()) } else { split_one(f, g, s, i, v, arms, jy) }
            }
        }
    }
    if g.s.sp.own.d[s] == 1 {
        let v = join_close(g, g.s.sp.rest.d[s])
        if g.dead == 0 {
            if g.s.sp.who.d[s] >= 0 { hold_set(g, v, g.s.sp.who.d[s], 0, 0) }
            if arms == 0 { arm_known(f, g, s, 0 - 1, v, p, 0, jy) ; edge_to(g, jn, no_val()) } else { split_one(f, g, s, 0 - 1, v, arms, jy) }
        }
    }
}

// The value is variant i with content v, or one that nobody named (i = -1, v = the value when somebody wants it)
fn split_one(mut f: Front, mut g: Low, s: int, i: int, v: int, arms: int, jy: int) {
    let n = list_len(f.ast, arms)
    for k in irange(0, n) {
        if g.dead == 0 {
            let arm = list_at(f.ast, arms, k)
            arm_known(f, g, s, i, v, f.ast.a.d[arm], f.ast.b.d[arm], g.s.sp.p.d[jy + k])
        }
    }
    trap(g, site_at(f, g, K_UNREACH(), g.s.sp.node.d[s]))
}

// Pattern p of an arm with a guard against a known variant: goes to join `yes` or on behind this
fn arm_known(mut f: Front, mut g: Low, s: int, i: int, v: int, p: int, guard: int, yes: int) {
    if g.dead == 1 { return }
    let k = f.ast.k.d[p]
    if k == P_OR() {
        let list = f.ast.a.d[p]
        for x in irange(0, list_len(f.ast, list)) { arm_known(f, g, s, i, v, list_at(f.ast, list, x), guard, yes) }
        return
    }
    if !pat_may(f, p, i) { return }
    let r = g.s.sp.row.d[s]
    let ty = g.s.sp.ty.d[s]
    let no = join_open(g, 0)
    if k == P_CTOR() {
        let vrow = lay_variant(g.l, r, i)
        let q = place_val(g, v, vrow, 0)
        pat_parts(f, g, p, q, no)
    }
    if k == P_BIND() && rk(f.ast.rf.d[p]) != RK_VARIANT() {
        let whole = if i >= 0 { variant_value(f, g, ty, i, v) } else { v }
        pat_test(f, g, p, place_val(g, whole, r, ty), no)
    }
    if guard != 0 { cond(f, g, guard, yes, no) } else { edge_to(g, yes, no_val()) }
    join_close(g, no)
}

// Can pattern p match variant i?
fn pat_may(f: Front, p: int, i: int) -> bool {
    let k = f.ast.k.d[p]
    if k == P_WILD() { return true }
    if k == P_CTOR() { return rk(f.ast.rf.d[p]) == RK_VARIANT() && rnum(f.ast.rf.d[p]) == i }
    if k == P_LIT() { return i == OPT_NONE() && f.ast.k.d[f.ast.a.d[p]] == N_NONE() }
    if k == P_BIND() {
        if rk(f.ast.rf.d[p]) == RK_VARIANT() { return rnum(f.ast.rf.d[p]) == i }
        return f.ast.b.d[p] == 0 || pat_may(f, f.ast.b.d[p], i)
    }
    if k == P_OR() {
        let list = f.ast.a.d[p]
        for x in irange(0, list_len(f.ast, list)) { if pat_may(f, list_at(f.ast, list, x), i) { return true } }
    }
    return false
}

// A pattern that is one look at the tag: x is Some(_), x is None
fn plain_test(f: Front, p: int) -> bool {
    let k = f.ast.k.d[p]
    if k == P_BIND() { return rk(f.ast.rf.d[p]) == RK_VARIANT() }
    if k == P_LIT() { return f.ast.k.d[f.ast.a.d[p]] == N_NONE() }
    if k != P_CTOR() || rk(f.ast.rf.d[p]) != RK_VARIANT() { return false }
    let args = f.ast.b.d[p]
    for i in irange(0, list_len(f.ast, args)) { if f.ast.k.d[f.ast.a.d[list_at(f.ast, args, i)]] != P_WILD() { return false } }
    return true
}

fn ex_is(mut f: Front, mut g: Low, n: int) -> int {
    let p = f.ast.b.d[n]
    if !plain_test(f, p) { return ex_truth(f, g, n) }
    let e = f.ast.a.d[n]
    let v = ex(f, g, e)
    let ty = ty_after(f, g, e)
    let i = if f.ast.k.d[p] == P_LIT() { OPT_NONE() } else { rnum(f.ast.rf.d[p]) }
    return val1(g, is_variant(g, place_val(g, v, row(f, g, ty), ty), i))
}

// A condition as a value
fn ex_truth(mut f: Front, mut g: Low, n: int) -> int {
    let j = join_open(g, row(f, g, TY_BOOL()))
    let jy = join_open(g, 0)
    let jn = join_open(g, 0)
    cond(f, g, n, jy, jn)
    join_close(g, jy)
    if g.dead == 0 { edge_to(g, j, val1(g, truth(g, true))) }
    join_close(g, jn)
    if g.dead == 0 { edge_to(g, j, val1(g, truth(g, false))) }
    return join_close(g, j)
}

// Variables of a pattern end where its branch ends, not with the block around it: elsewhere they have no value. ends_take moves those that were
// registered from `level` on into a list and gives its place, ends_open registers them again for the branch, ends_shut ends them
fn ends_take(mut g: Low, level: int) -> int {
    let at = ints_push(g.s.sp.p, g.s.ends.n - level)
    for i in irange(level, g.s.ends.n) { ints_push(g.s.sp.p, g.s.ends.d[i]) }
    g.s.ends.n = level
    return at
}
fn ends_open(mut g: Low, at: int) { for i in irange(0, g.s.sp.p.d[at]) { ints_push(g.s.ends, g.s.sp.p.d[at + 1 + i]) } }
// The branch x with the variables of list `at`
fn go_branch(mut f: Front, mut g: Low, x: int, d: int, at: int) {
    let level = g.s.ends.n
    ends_open(g, at)
    go(f, g, x, if d != 0 && g.s.ends.n > level { dest_new(g, DK_EXIT(), level, 0, d) } else { d })
    if d == 0 { ends_run(f, g, level, x) }
    g.s.ends.n = level
}

// ---- if -------------------------------------------------------------------------------------------------------------------------------------
fn go_if(mut f: Front, mut g: Low, n: int, d: int) {
    let c = f.ast.a.d[n]
    let e = f.ast.c.d[n]
    if f.ast.k.d[n] == N_CONST_IF() {
        let known = kv_cond(f, g, c)
        if known == 0 - 2 { return }
        if known >= 0 {
            // Nothing is made of the branch that is not chosen
            if known == 1 { go(f, g, f.ast.b.d[n], d) } else if e != 0 { go(f, g, e, d) } else { leave(f, g, d, no_val(), TY_UNIT(), n) }
            return
        }
    }
    let own = d == 0
    let jx = if own { join_open(g, 0) } else { 0 - 1 }
    let level = g.s.ends.n
    cond_vars(f, g, c)
    let vars = ends_take(g, level)
    let jn = if own && e == 0 { jx } else { join_open(g, 0) }
    let jy = join_open(g, 0)
    cond(f, g, c, jy, jn)
    join_close(g, jy)
    if g.dead == 0 { go_branch(f, g, f.ast.b.d[n], d, vars) }
    if own { edge_to(g, jx, no_val()) }
    if jn != jx {
        join_close(g, jn)
        if e != 0 { go(f, g, e, d) } else { leave(f, g, d, no_val(), TY_UNIT(), n) }
        if own { edge_to(g, jx, no_val()) }
    }
    if own { join_close(g, jx) }
}

// ---- match ----------------------------------------------------------------------------------------------------------------------------------
fn go_match(mut f: Front, mut g: Low, n: int, d: int) {
    let e = f.ast.a.d[n]
    let arms = f.ast.b.d[n]
    let count = list_len(f.ast, arms)
    let own = d == 0
    let jx = if own { join_open(g, 0) } else { 0 - 1 }
    let places = f.ast.k.d[e] == N_MUT()
    mut vars = g.s.sp.p.n
    for k in irange(0, count) {
        let level = g.s.ends.n
        if !places { pat_vars(f, g, f.ast.a.d[list_at(f.ast, arms, k)]) }
        ends_take(g, level)
    }
    // One join for the body of every arm; their numbers stay in sp.p, where the nested ones do not disturb them
    let at = g.s.sp.p.n
    for k in irange(0, count) { ints_push(g.s.sp.p, join_open(g, 0)) }
    let whose = ty_of(f, g, e)
    let ty = if places { ty_head(f.ty, f.ty.a.d[whose]) } else { ty_after(f, g, e) }
    if is_enum_ty(f, ty) && !places && g.dead == 0 {
        let s = split_new(f, g, ty, n)
        for k in irange(0, count) { split_marks(f, g, s, f.ast.a.d[list_at(f.ast, arms, k)]) }
        split_ready(g, s, 0 - 1)
        go(f, g, e, dest_new(g, DK_SPLIT(), s, 0, 0))
        split_dispatch(f, g, s)
        split_arms(f, g, s, 0, arms, at, 0 - 1)
    } else {
        mut q = 0
        let before = g.s.pmut
        if places { q = pl(f, g, f.ast.a.d[e]) } else {
            let v = ex(f, g, e)
            q = place_val(g, v, row(f, g, ty), ty)
        }
        g.s.pmut = b2i(places)
        arms_in_order(f, g, n, q, arms, at)
        g.s.pmut = before
    }
    for k in irange(0, count) {
        join_close(g, g.s.sp.p.d[at + k])
        if g.dead == 0 {
            go_branch(f, g, f.ast.c.d[list_at(f.ast, arms, k)], d, vars)
            if own { edge_to(g, jx, no_val()) }
        }
        vars += 1 + g.s.sp.p.d[vars]
    }
    if own { join_close(g, jx) }
}

// One arm after the other; from four numbers on a jump by value
fn arms_in_order(mut f: Front, mut g: Low, n: int, q: int, arms: int, at: int) {
    let count = list_len(f.ast, arms)
    let ty = g.s.pl.ty.d[q]
    mut k = 0
    if ty <= TY_U64() && ty >= TY_CHAR() && g.dead == 0 { k = arms_switch(f, g, q, ty, arms, at) }
    while k < count && g.dead == 0 {
        let arm = list_at(f.ast, arms, k)
        arm_test(f, g, f.ast.a.d[arm], q, f.ast.b.d[arm], g.s.sp.p.d[at + k])
        k += 1
    }
    if g.dead == 0 { trap(g, site_at(f, g, K_UNREACH(), n)) }
}

fn arm_test(mut f: Front, mut g: Low, p: int, q: int, guard: int, yes: int) {
    if f.ast.k.d[p] == P_OR() {
        let list = f.ast.a.d[p]
        for i in irange(0, list_len(f.ast, list)) { if g.dead == 0 { arm_test(f, g, list_at(f.ast, list, i), q, guard, yes) } }
        return
    }
    let no = join_open(g, 0)
    pat_test(f, g, p, q, no)
    if guard != 0 { cond(f, g, guard, yes, no) } else { edge_to(g, yes, no_val()) }
    join_close(g, no)
}

// The numbers of a pattern that names nothing else, collected in g.w; false = it is something else
fn pat_numbers(mut f: Front, mut g: Low, p: int, ty: int) -> bool {
    let k = f.ast.k.d[p]
    if k == P_OR() {
        let list = f.ast.a.d[p]
        for i in irange(0, list_len(f.ast, list)) { if !pat_numbers(f, g, list_at(f.ast, list, i), ty) { return false } }
        return true
    }
    if k != P_LIT() { return false }
    let x = part(g, ex(f, g, f.ast.a.d[p]), 0)
    if !is_kst(g, x) { return false }
    let c = if ty == TY_CHAR() || ty == TY_U32() { zx32(cval(g, x)) } else { cval(g, x) }
    if c == NO_NUMBER() { return false }
    ints_push(g.w, c)
    return true
}
// Stands for 0 in a table that has no key 0
fn NO_NUMBER() -> int { return 0 - 8070450532247928833 }

// A jump for the arms at the beginning that are numbers without guards, when there are at least four numbers. Answers how many arms are done
fn arms_switch(mut f: Front, mut g: Low, q: int, ty: int, arms: int, at: int) -> int {
    let count = list_len(f.ast, arms)
    let w = g.w.n
    let w2 = g.s.w2.n
    mut k = 0
    mut more = true
    while more && k < count {
        let arm = list_at(f.ast, arms, k)
        let before = g.w.n
        if f.ast.b.d[arm] != 0 { more = false }
        else if !pat_numbers(f, g, f.ast.a.d[arm], ty) { g.w.n = before ; more = false }
        else {
            for i in irange(before, g.w.n) { ints_push(g.s.w2, k) }
            k += 1
        }
    }
    let total = g.w.n - w
    let x = if total < 4 { 0 - 1 } else { real(g, widen(g, ty, place_part(g, q, 0))) }
    if x < 0 || is_kst(g, x) { g.w.n = w ; g.s.w2.n = w2 ; return 0 }
    mut cap = 16
    while cap < 4 * total { cap = cap * 2 }
    mut seen = imap_new(cap)
    let pool = g.m.pool.n
    mut m = 0
    for i in irange(0, total) {
        let c = g.w.d[w + i]
        let key = if c == 0 { NO_NUMBER() } else { c }
        if imap_get(seen, key) == 0 {
            imap_put(seen, key, 1)
            ints_push(g.m.pool, c)
            ints_push(g.m.pool, 0 - 1)
            g.s.w2.d[w2 + m] = g.s.w2.d[w2 + i]
            m += 1
        }
    }
    let next = join_open(g, 0)
    let t = emit(g.m, O_SWITCH(), T_NONE(), x, pool, 0 - 1, m, 0)
    for i in irange(0, m) { edge_new(g, g.s.sp.p.d[at + g.s.w2.d[w2 + i]], t, i + 1, no_val()) }
    edge_new(g, next, t, 0, no_val())
    g.dead = 1
    g.w.n = w
    g.s.w2.n = w2
    join_close(g, next)
    return k
}
