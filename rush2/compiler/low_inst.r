// Functions of the machine: which way parameters and results travel, how a function is made, how it is called.
//
// The way follows from the types alone, so that caller and callee agree without having seen each other. Values of up to four parts travel in
// registers, larger ones by address; `mut` parameters of up to four parts go in and come back as further results. Behind the ordinary
// parameters stand the address for a large result, the region for what the result refers to (D) and the regions of `mut` parameters (R_i).

fn WY_NONE() -> int { return 0 }        // the value has no parts
fn WY_PARTS() -> int { return 1 }
fn WY_ADDR() -> int { return 2 }        // address of memory nobody changes; result: address of memory for it
fn WY_BACK() -> int { return 3 }        // `mut`: parts in and back
fn WY_PLACE() -> int { return 4 }       // `mut`: address of the place

// Record of the ways in g.s.ist.ways: parameters, way of the result, its parts, results in all, then a way for each parameter
fn WY_HEAD() -> int { return 4 }
fn ways_new(mut g: Low, np: int) -> int {
    if g.s.ist.ways.n == 0 { ints_push(g.s.ist.ways, 0) }
    let s = ints_push(g.s.ist.ways, np)
    for i in irange(0, 3 + np) { ints_push(g.s.ist.ways, 0) }
    return s
}
fn ways_result(mut f: Front, mut g: Low, s: int, ty: int) {
    let r = row(f, g, ty)
    let n = lay_parts(g, r)
    if n == 0 { return }
    g.s.ist.ways.d[s + 2] = n
    if g.l.r.mem.d[r] == 1 || n > 8 { g.s.ist.ways.d[s + 1] = WY_ADDR() ; return }
    g.s.ist.ways.d[s + 1] = WY_PARTS()
    g.s.ist.ways.d[s + 3] = n
}
// Parameter i of type ty; lent: it is the place of the caller
fn ways_par(mut f: Front, mut g: Low, s: int, i: int, ty: int, lent: bool) {
    let r = row(f, g, ty)
    let k = lay_parts(g, r)
    if k == 0 { return }
    let small = g.l.r.mem.d[r] == 0 && k <= 4
    mut way = if small { WY_PARTS() } else { WY_ADDR() }
    if lent {
        way = WY_PLACE()
        if small && g.s.ist.ways.d[s + 3] + k <= 8 { way = WY_BACK() ; g.s.ist.ways.d[s + 3] += k }
    }
    g.s.ist.ways.d[s + WY_HEAD() + i] = way
}

fn ways_need(mut f: Front, mut g: Low, x: int) -> int {
    while g.s.ist.way.n <= x { ints_push(g.s.ist.way, 0) }
    if g.s.ist.way.d[x] != 0 { return g.s.ist.way.d[x] }
    mut s = 0
    if by_type(g, x) { s = ways_type(f, g, sign_type(g, x)) }
    else if g.s.ist.kind.d[x] == IK_FN() {
        let d = g.s.ist.d.d[x]
        sig(f, d)
        s = ways_new(g, info(f, d, I_NPAR()))
        ways_result(f, g, s, inst_rty(f, g, x))
        for i in irange(0, info(f, d, I_NPAR())) { ways_par(f, g, s, i, inst_pty(f, g, x, i), lent_param(f, d, i)) }
        // The caller gets the address of something inside of its own variable
        if gives_inner(f, g, d) { for i in irange(0, info(f, d, I_NPAR())) { if way_of(g, s, i) == WY_BACK() { g.s.ist.ways.d[s + WY_HEAD() + i] = WY_PLACE() } } }
    } else { s = ways_new(g, 0) }
    g.s.ist.way.d[x] = s
    return s
}
fn way_of(g: Low, s: int, i: int) -> int { return g.s.ist.ways.d[s + WY_HEAD() + i] }

fn inst_type(mut f: Front, d: int, args: int, t: int) -> int {
    if (f.ty.flags.d[t] & 3) == 0 { return t }
    return ty_subst(f.ty, t, fn_pars(f, d), args)
}

// The signature of instance x: that of its declaration, or a type of functions (low_env.r)
fn by_type(g: Low, x: int) -> bool { return g.s.ist.kind.d[x] == IK_BODY() || g.s.ist.kind.d[x] == IK_CALL() }
fn has_sign(g: Low, x: int) -> bool { return g.s.ist.kind.d[x] == IK_FN() || by_type(g, x) }
fn inst_pty(mut f: Front, mut g: Low, x: int, i: int) -> int {
    let d = g.s.ist.d.d[x]
    if by_type(g, x) { return sign_par(f, sign_type(g, x), i) }
    return stored_fn(f, inst_type(f, d, g.s.ist.args.d[x], tl_at(f.ty, info(f, d, I_PARAMS()), i)))
}
// A function as an argument is known while compiling, and the function that gets it is expanded. One that calls itself with it cannot be expanded
// for ever: then it is a function of the machine, which gets the argument as a `dyn fn` and calls it through its address
fn stored_fn(mut f: Front, t: int) -> int {
    let u = ty_head(f.ty, t)
    return if f.ty.kind.d[u] == K_FN() { ty_make(f.ty, K_DFN(), f.ty.a.d[u], f.ty.b.d[u]) } else { t }
}
fn inst_lent(mut f: Front, mut g: Low, x: int, i: int) -> bool {
    if by_type(g, x) { return sign_lent(f, sign_type(g, x), i) }
    return lent_param(f, g.s.ist.d.d[x], i)
}
fn inst_rty(mut f: Front, mut g: Low, x: int) -> int {
    let d = g.s.ist.d.d[x]
    if by_type(g, x) { return ty_head(f.ty, f.ty.b.d[sign_type(g, x)]) }
    return if g.s.ist.kind.d[x] == IK_FN() { inst_type(f, d, g.s.ist.args.d[x], fn_result(f, d)) } else if g.s.ist.kind.d[x] == IK_TEST() { failing_unit(f) } else { TY_UNIT() }
}
// Statements outside of functions stand in a function `main` that any error may leave
fn is_script(f: Front, d: int) -> bool { return f.de.kind.d[d] == D_FN() && f.de.name.d[d] == NM_MAIN() && f.de.node.d[d] != 0 && dec_has(f.ast, f.de.node.d[d], RF_SCRIPT()) }
fn fn_result(mut f: Front, d: int) -> int { return if is_script(f, d) { failing_unit(f) } else { info(f, d, I_RESULT()) } }
// Does instance x get the region for what its result refers to, and that of its parameter i? With a type alone everything that may need one
fn wants_d(mut f: Front, mut g: Low, x: int) -> bool {
    if by_type(g, x) { return traced(f, g, inst_rty(f, g, x)) }
    return inst_solved(g, x) && mt_wants_d(g.t, x)
}
// The value at the address of the record may change and grow: its region is a parameter too, whatever its type, which the caller does not know
fn wants_me(mut f: Front, g: Low, x: int) -> bool {
    if g.s.ist.kind.d[x] != IK_CALL() { return false }
    return g.s.ext.env.me.d[g.s.ist.args.d[x]] == 1 && lent_param(f, g.s.ist.d.d[x], 0)
}
fn wants_r(mut f: Front, mut g: Low, x: int, i: int) -> bool {
    if by_type(g, x) { return out_type(g, x) == 0 && sign_region(f, g, sign_type(g, x), i) }
    return inst_solved(g, x) && mt_wants_r(g.t, x, i)
}

// Is parameter i the place of the caller? A run whose elements may change is an ordinary value
// `mut xs: [T]`: a run whose elements may change. `mut x: T` with a run for T is a place that holds one
fn run_mut(mut f: Front, d: int, i: int) -> bool { return param_mut(f, d, i) && !lent_param(f, d, i) }
fn lent_param(mut f: Front, d: int, i: int) -> bool {
    if !param_mut(f, d, i) { return false }
    let k = f.ty.kind.d[tl_at(f.ty, info(f, d, I_PARAMS()), i)]
    return k != K_RUN() && k != K_MRUN()
}

// ---- making a function ------------------------------------------------------------------------------------------------------
fn row_types(mut g: Low, r: int) { for i in irange(0, lay_parts(g, r)) { ints_push(g.m.pool, g.l.st.d[g.l.r.at.d[r] + i]) } }

// Types of the parameters, then those of the results, in m.pool. The number of parameters
fn inst_head(mut f: Front, mut g: Low, x: int, s: int) -> int {
    if !has_sign(g, x) { return special_head(g, g.s.ist.kind.d[x], g.s.ist.args.d[x]) }
    let start = g.m.pool.n
    let np = g.s.ist.ways.d[s]
    // The record of a body
    if by_type(g, x) { ints_push(g.m.pool, T_I64()) }
    for i in irange(0, np) {
        let w = way_of(g, s, i)
        if w == WY_PARTS() || w == WY_BACK() { row_types(g, row(f, g, inst_pty(f, g, x, i))) }
        else if w != WY_NONE() { ints_push(g.m.pool, T_I64()) }
    }
    if g.s.ist.ways.d[s + 1] == WY_ADDR() { ints_push(g.m.pool, T_I64()) }
    if wants_d(f, g, x) { ints_push(g.m.pool, T_I64()) }
    if wants_me(f, g, x) { ints_push(g.m.pool, T_I64()) }
    for i in irange(0, np) { if wants_r(f, g, x, i) { ints_push(g.m.pool, T_I64()) } }
    return g.m.pool.n - start
}
// Does the solver know instance x? Then its regions are parameters, whoever calls it, even when the answers are not used inside
fn inst_solved(g: Low, x: int) -> bool { return g.s.me.phase == 2 && (g.s.ist.state.d[x] == 1 || g.s.ist.state.d[x] == 3) }

fn inst_rets(mut f: Front, mut g: Low, x: int, s: int) {
    if !has_sign(g, x) { return }
    if g.s.ist.ways.d[s + 1] == WY_PARTS() { row_types(g, row(f, g, inst_rty(f, g, x))) }
    for i in irange(0, g.s.ist.ways.d[s]) { if way_of(g, s, i) == WY_BACK() { row_types(g, row(f, g, inst_pty(f, g, x, i))) } }
}

fn fn_param(mut g: Low, ty: int) -> int {
    let p = emit(g.m, O_PARAM(), ty, 0 - 1, 0 - 1, 0 - 1, g.s.ist.npar, 0)
    g.s.ist.npar += 1
    return p
}

// Walks the body of instance x and writes its function. The answer: 1 = there is something for the memory analysis
fn inst_build(mut f: Front, mut g: Low, x: int, pass: int) -> int {
    let d = g.s.ist.d.d[x]
    let kind = g.s.ist.kind.d[x]
    let node = if by_type(g, x) { body_node(f, g, x) } else { f.de.node.d[d] }
    let s = ways_need(f, g, x)
    let ps = g.m.pool.n
    let np = inst_head(f, g, x, s)
    inst_rets(f, g, x, s)
    let nr = g.m.pool.n - ps - np
    mut attr = 0
    if kind != IK_BODY() && has_flag(f, d, DF_COLD()) { attr = bor(attr, bor(A_COLD(), A_NOINLINE())) }
    if has_sign(g, x) { if inst_rty(f, g, x) == TY_NEVER() { attr = bor(attr, A_NORET()) } }
    let made = fun_new(g.m, g.s.ist.name.d[x], ps, np, ps + np, nr, attr)
    // Retain the identity of the standard allocator while optimising
    // this module. A function name alone in input IR gives no guarantee.
    if kind == IK_FN() && np == 6 && nr == 2 && f.de.own.d[d] == 0 && name_is(f.nm, f.de.name.d[d], "grow") && info(f, d, I_NPAR()) == 5 && in_module(f, d, "mem") {
        let p = ty_head(f.ty, inst_pty(f, g, x, 1))
        if f.ty.kind.d[p] == K_PTR() {
            let t = ty_head(f.ty, f.ty.a.d[p])
            if t >= TY_I8() && t <= TY_F64() {
                while g.m.grows.n <= made { ints_push(g.m.grows, 0) }
                g.m.grows.d[made] = row_of_size(f, g, t)
            }
        }
    }
    if kind == IK_FN() && np == 1 && nr == 1 && name_is(f.nm, f.de.name.d[d], "make_ring") && in_module(f, d, "task") {
        let own = f.de.own.d[d]
        if own != 0 && f.de.kind.d[own] == D_IMPL() && info(f, own, I_TRAIT()) == 0 {
            let t = ty_head(f.ty, info(f, own, I_SELF()))
            if f.ty.kind.d[t] == K_NOM() && f.ty.a.d[t] == f.lang.d[LANG_CHANNEL()] { ints_push(g.m.rings, made) }
        }
    }
    g.s.ist.fun.d[x] = made
    fn_begin(g)
    walk_begin(g)
    mt_begin(g.t, x, g.s.ist.name.d[x], node, pass)
    mem_begin(g, x, pass)
    dests_begin(g)
    g.s.ist.now = x
    g.s.ist.npar = 0
    g.s.ist.spent = 0
    g.m.pos = 0
    if by_type(g, x) { body_build(f, g, x, s, node) } else { fn_build(f, g, x, s, node) }
    if g.dead == 0 { ice(f, g, "the end of a function is reached", node) }
    act_enter(g, 0 - 1)
    if g.s.bad == 1 { return 0 }
    fn_end(g)
    pos_fix(f, g)
    mt_edges(g.t, g.m, made)
    return mt_end(g.t)
}
fn fn_build(mut f: Front, mut g: Low, x: int, s: int, node: int) {
    let d = g.s.ist.d.d[x]
    let whole = g.s.ist.kind.d[x] == IK_FN()
    let a = act_new(f, g, d, g.s.ist.args.d[x], 0, 0 - 1)
    act_enter(g, a)
    mem_at(g)
    if whole { inst_params(f, g, x, s, a) }
    region_begin(g, 0)
    g.s.ac.ret.d[a] = ret_dest(g)
    g.s.ac.rty.d[a] = inst_rty(f, g, x)
    if !whole { special_body(f, g, x, d, node) ; return }
    let bound = bounds_places(f, d)
    let tasks = starts_tasks(f, g, d, dec(f.ast, node, R_BODY())) && !holds_task(f, g, inst_rty(f, g, x))
    if bound || tasks { g.s.ac.ret.d[a] = dest_new(g, DK_EXIT(), g.s.ends.n, 0, g.s.ac.ret.d[a]) }
    if bound { uses_open(f, g, d) }
    if tasks { tasks_open(g, num(g, MAX64())) }
    let out = g.s.ac.ret.d[a]
    let what = clause_enter(f, g, d)
    if is_script(f, d) {
        go(f, g, dec(f.ast, node, R_BODY()), 0)
        leave_empty(f, g, out, node)
    } else { go_body(f, g, dec(f.ast, node, R_BODY()), out, node) }
    clause_leave(f, g, d, what, out)
}
// The level of regions behind the function itself is 0
fn ret_dest(mut g: Low) -> int {
    let r = dest_new(g, DK_RET(), 0, 0, 0)
    g.s.ds.lev.d[r] = 0
    return r
}

fn inst_params(mut f: Front, mut g: Low, x: int, s: int, a: int) {
    let np = g.s.ist.ways.d[s]
    let base = g.s.ac.base.d[a]
    inst_traced(f, g, x, np)
    for i in irange(0, np) {
        mut t = inst_pty(f, g, x, i)
        // `mut xs: [T]` is written through, so nobody may take its memory for unchanged
        if f.ty.kind.d[t] == K_RUN() && !by_type(g, x) { if run_mut(f, g.s.ist.d.d[x], i) { t = ty_make(f.ty, K_MRUN(), f.ty.a.d[t], 0) } }
        g.s.vr.ty.d[base + i] = t
        let q = inst_param(f, g, way_of(g, s, i), t, i, inst_lent(f, g, x, i))
        g.s.vr.pl.d[base + i] = q
        if f.ty.kind.d[t] == K_DFN() && !by_type(g, x) {
            let ft = ty_head(f.ty, inst_type(f, g.s.ist.d.d[x], g.s.ist.args.d[x], tl_at(f.ty, info(f, g.s.ist.d.d[x], I_PARAMS()), i)))
            if f.ty.kind.d[ft] == K_FN() {
                g.s.vr.ty.d[base + i] = ft
                g.s.vr.pl.d[base + i] = place_val(g, conv_caller(f, g, place_read(g, q), t, ft), row(f, g, ft), ft)
            }
        }
    }
    inst_hidden(f, g, x, s, 0)
    for i in irange(0, np) {
        if way_of(g, s, i) != WY_NONE() { inst_extent(f, g, g.s.vr.ty.d[base + i], g.s.vr.pl.d[base + i]) }
    }
}

// Keep the incoming address and length connected after inlining. A
// statement about one buffer makes no promises about later replacements.
fn inst_extent(mut f: Front, mut g: Low, t: int, p: int) {
    let k = f.ty.kind.d[t]
    let how = g.s.pl.k.d[p]
    if k == K_RUN() && how == PW_VAL() && (g.s.pl.way.d[p] & WAY_RO()) != 0 {
        let elem = run_elem(f, t)
        if elem >= TY_I8() && elem <= TY_F64() {
            emit(g.m, O_EXTENT(), T_NONE(), place_part(g, p, 0), place_part(g, p, 1), 0 - 1, row_of_size(f, g, elem), 0)
        } else { record_extent(f, g, elem, place_part(g, p, 0), place_part(g, p, 1)) }
    } else if how == PW_CUR() && of_lang(f, t, LANG_LIST()) {
        record_extent(f, g, run_elem(f, t), place_part(g, p, 0), place_part(g, p, 1))
    }
}

fn record_extent(mut f: Front, mut g: Low, elem: int, base: int, len: int) {
    // A field read may still be a deferred load. It is not an IR value,
    // and recording a fact must not force a load of an unused field.
    if base < 0 || len < 0 { return }
    if f.ty.kind.d[elem] != K_NOM() || f.de.kind.d[f.ty.a.d[elem]] != D_STRUCT() || mem_bits(f, g, elem) != 0 { return }
    let width = row_of_size(f, g, elem)
    if width > 0 && width <= 256 { emit(g.m, O_EXTENT(), T_NONE(), base, len, 0 - 1, width, 0) }
}

// The trace counts every parameter
// Is parameter i a run whose elements the function may change?
fn inst_mrun(mut f: Front, mut g: Low, x: int, i: int) -> bool {
    let k = ty_kind(f, inst_pty(f, g, x, i))
    if k == K_MRUN() { return true }
    return k == K_RUN() && !by_type(g, x) && run_mut(f, g.s.ist.d.d[x], i)
}
fn inst_traced(mut f: Front, mut g: Low, x: int, np: int) {
    let d = g.s.ist.d.d[x]
    for i in irange(0, np) {
        let t = inst_pty(f, g, x, i)
        let open = inst_mrun(f, g, x, i)
        let class = if open { MC_OWNED() } else if traced(f, g, t) { mem_class(f, g, t) } else if ty_kind(f, t) == K_PTR() { MC_VIEW() } else { MC_PLAIN() }
        if lent_kind(f, g, t) == 3 { raw_mark(g, i, 3) }
        mt_param(g.t, if open || inst_lent(f, g, x, i) { MK_MUT() } else { MK_READ() }, class, if by_type(g, x) { 0 } else { param_node(f, d, i) }, 0)
    }
    // A result that goes to an address in the record leaves the function too
    let out = out_type(g, x)
    let rt = if out != 0 { out } else { inst_rty(f, g, x) }
    g.s.ist.resv = if traced(f, g, rt) { mt_result(g.t, mem_class(f, g, rt), f.de.node.d[d]) } else { 0 - 1 }
}
// What stands behind the ordinary parameters. from: number of the first of them in the trace
fn inst_hidden(mut f: Front, mut g: Low, x: int, s: int, from: int) {
    g.s.ist.resa = if g.s.ist.ways.d[s + 1] == WY_ADDR() { fn_param(g, T_I64()) } else { 0 - 1 }
    if wants_d(f, g, x) { g.s.me.dpar = fn_param(g, T_I64()) }
    if wants_me(f, g, x) { upto(g.s.me.rpar, 1) ; g.s.me.rpar.d[0] = fn_param(g, T_I64()) + 1 }
    for i in irange(0, g.s.ist.ways.d[s]) {
        if wants_r(f, g, x, i) { upto(g.s.me.rpar, from + i + 1) ; g.s.me.rpar.d[from + i] = fn_param(g, T_I64()) + 1 }
    }
}

// Nobody changes what a read parameter refers to while the function runs, unless the function takes it and does that itself
fn par_way(g: Low, i: int) -> int { return if mem_answers(g) && mt_has(g.t, g.s.ist.now, MU_TAKES(), i) { 0 } else { WAY_RO() } }

fn inst_param(mut f: Front, mut g: Low, way: int, t: int, i: int, lent: bool) -> int {
    let r = row(f, g, t)
    let who = if traced(f, g, t) || ty_kind(f, t) == K_PTR() { i } else { 0 - 1 }
    if way == WY_PLACE() {
        let p = place_at(g, fn_param(g, T_I64()), 0 - 1, 0, 0, r, t)
        place_hold(g, p, i, 0, (i + 1 & 255) << WAY_TAG())
        g.s.pl.fl.d[p] = way_flags(g.s.pl.way.d[p])
        return p
    }
    if way == WY_ADDR() {
        if g.l.r.mem.d[r] == 1 {
            let u = val1(g, fn_param(g, T_I64()))
            hold_set(g, u, who, 0, bor(par_way(g, i), MF_ADDR()))
            return place_val(g, u, r, t)
        }
        let q = place_at(g, fn_param(g, T_I64()), 0 - 1, 0, MF_RO(), r, t)
        place_hold(g, q, who, 0, 0)
        return q
    }
    let v = val_new(g, lay_parts(g, r))
    for k in irange(0, lay_parts(g, r)) {
        let x = fn_param(g, g.l.st.d[g.l.r.at.d[r] + k])
        g.vp.d[v + k] = x
    }
    if !lent {
        // The elements of `mut xs: [T]` belong to the place of the caller, like those of a list; through an address the function may write
        hold_set(g, v, who, 0, if f.ty.kind.d[t] == K_MRUN() { MF_LOOK() } else if ty_kind(f, t) == K_PTR() { MF_THRU() } else { par_way(g, i) })
        return place_val(g, v, r, t)
    }
    let x = g.s.ist.now
    let c = if by_type(g, x) { place_cur(g, cur_new(g, lay_parts(g, r)), r, t) } else { var_room(g, info(f, g.s.ist.d.d[x], I_LOCALS()) + i, r, t) }
    place_hold(g, c, who, 0, 0)
    if way != WY_NONE() {
        place_put(g, c, v)
        ints_push(g.s.me.outs, c)
    }
    return c
}

// The value v of type ty is the result of the function
fn fn_return(mut f: Front, mut g: Low, v: int, ty: int, n: int) {
    if g.dead == 1 { return }
    if !has_sign(g, g.s.ist.now) { special_return(f, g, v, ty, n) ; return }
    let s = g.s.ist.way.d[g.s.ist.now]
    let r = row(f, g, ty)
    mut u = v
    let w = g.w.n
    if g.s.ist.resa >= 0 {
        let q = place_at(g, g.s.ist.resa, 0 - 1, 0, 0, r, ty)
        place_hold(g, q, g.s.ist.resv, 0, 0)
        place_set(f, g, q, v, ty, n)
        // The result of a task: whoever waits for it goes on with the tasks and files in it
        if out_type(g, g.s.ist.now) != 0 && has_entry(f, g, ty, 0) { res_call(f, g, g.s.ist.resa, ty, RD_HAND(), region_task(g)) }
    } else {
        u = mem_get(f, g, g.s.ist.resv, 0, v, ty, n)
        for i in irange(0, lay_parts(g, r)) {
            let x = real(g, part(g, u, i))
            ints_push(g.w, if x < 0 { undef(g, g.l.st.d[g.l.r.at.d[r] + i]) } else { x })
        }
    }
    for k in irange(0, g.s.me.outs.n) {
        let q = g.s.me.outs.d[k]
        for i in irange(0, lay_parts(g, g.s.pl.row.d[q])) {
            let x = real(g, place_part(g, q, i))
            ints_push(g.w, if x < 0 { undef(g, g.l.st.d[g.l.r.at.d[g.s.pl.row.d[q]] + i]) } else { x })
        }
    }
    scopes_free(g, 0)
    mem_at(g)
    mt_return(g.t, n)
    let at = g.m.pool.n
    let count = g.w.n - w
    for i in irange(0, count) { ints_push(g.m.pool, g.w.d[w + i]) }
    g.w.n = w
    emit(g.m, O_RET(), T_NONE(), at, count, 0 - 1, 0, 0)
    g.dead = 1
}

// ---- calls -----------------------------------------------------------------------------------------------------------------------
// The value of the call that record c prepares
fn cl_emit(mut f: Front, mut g: Low, c: int) -> int {
    let d = cl_d(g, c)
    let n = cl_node(g, c)
    let rty = cl_result(f, g, c)
    if !has_body(f, d) { return extern_call(f, g, c, rty) }
    for i in irange(0, cl_np(g, c)) {
        let ft = cl_ty(g, c, i)
        let st = stored_fn(f, ft)
        if st == ft || cl_kind(g, c, i) != 1 { continue }
        let v = conv_dyn(f, g, cl_get(g, c, i), ft, st, n)
        if g.dead == 1 { return none_of(f, g, rty) }
        g.s.ar.d[c + CL_HEAD() + 4 * i + 1] = v
        g.s.ar.d[c + CL_HEAD() + 4 * i + 2] = st
    }
    let x = inst_of(f, g, d, cl_args(g, c), IK_FN())
    let s = ways_need(f, g, x)
    let np = cl_np(g, c)
    // For the memory analysis: calls that nothing with memory goes through do not matter
    mut seen = traced(f, g, rty)
    for i in irange(0, np) {
        if traced(f, g, cl_ty(g, c, i)) { seen = true }
        // An address without an origin tells nothing. Such calls may even be missing in one of the walks (low_eq.r)
        if ty_kind(f, cl_ty(g, c, i)) == K_PTR() && cl_kind(g, c, i) != 2 && !seen {
            raw_read(g, cl_get(g, c, i))
            if cl_get(g, c, i) != no_val() { if holder(g, cl_get(g, c, i)) >= 0 { seen = true } }
        }
    }
    mut res = 0 - 1
    mut point = 0 - 1
    if seen {
        if !lends_out(f, g, rty) { res = mem_temp(f, g, rty, n) }
        mem_at(g)
        let t = mt_call(g.t, x)
        for i in irange(0, np) { cl_trace(f, g, c, i, t) }
        point = mt_called(g.t, t, res, mem_result(f, g, rty) + (if lent_kind(f, g, rty) == 3 { MF_RAW() } else { 0 }), n)
        // Addresses in the result: where they lead is in the summary of the function, so the result is a view like a parameter
        if raw_var(g, res) != 0 { raw_mark(g, res, 3) }
    }
    let w = g.w.n
    let w2 = g.s.w2.n
    let left = g.s.me.gone.n
    for i in irange(0, np) { cl_pass(f, g, c, i, way_of(g, s, i), point) }
    let rr = row(f, g, rty)
    mut to = 0 - 1
    if g.s.ist.ways.d[s + 1] == WY_ADDR() {
        // Memory for the result: its owner decides later whether it is copied again
        to = if g.l.r.mem.d[rr] == 1 { mem_block(f, g, res, 0, g.l.r.size.d[rr], g.l.r.align.d[rr], n) } else { slot_new(g, max2(g.l.r.size.d[rr], 8), 8) }
        ints_push(g.w, to)
    }
    if inst_solved(g, x) {
        // region_part gives the region of the task when this function does without answers
        let use = mem_answers(g)
        if mt_wants_d(g.t, x) { ints_push(g.w, region_part(g, if use { mt_region_d(g.t, point + np) } else { MR_TASK() })) }
        for i in irange(0, np) { if mt_wants_r(g.t, x, i) { ints_push(g.w, arg_region(g, c, i, if use { mt_region(g.t, point + i) } else { MR_TASK() })) } }
    }
    // A function that is lowered with copies takes memory from the region of the code that runs, also for its `mut` parameters. When one of
    // them is the content of a shared value, the region of this value has to be that one meanwhile
    let share = if g.dead == 1 || inst_solved(g, x) && g.s.me.safe == 0 { 0 - 1 } else { lent_share(g, c, x) }
    let before = if share >= 0 { par_use(g, share) } else { 0 - 1 }
    let r = call_emit(f, g, d, n, w, g.s.ist.name.d[x], call_rty(g, s, rr, c))
    if share >= 0 && g.dead == 0 { par_use(g, before) }
    let v = cl_results(f, g, c, s, r, rr, to)
    cl_back(f, g, w2)
    for i in irange(left, g.s.me.gone.n) { src_clear(f, g, g.s.me.gone.d[i]) }
    g.s.me.gone.n = left
    g.w.n = w
    if rty == TY_NEVER() {
        emit(g.m, O_UNREACH(), T_NONE(), 0 - 1, 0 - 1, 0 - 1, 0, 0)
        g.dead = 1
        return no_val()
    }
    if res >= 0 { hold_set(g, v, res, 0, 0) }
    else if lends_out(f, g, rty) { lent_hold(f, g, c, v, rty, n) }
    if res >= 0 && mem_answers(g) {
        let how = mt_how(g.t, point + np)
        if how != MH_BITS() {
            // The copy is held by the same variable, as in the first walk
            let u = copy_value(f, g, v, rty, how, region_part(g, mt_region(g.t, point + np)), n)
            hold_set(g, u, res, 0, 0)
            return u
        }
    }
    return v
}

// The region of the shared value whose content is a `mut` argument of call c to instance x, -1 = none is
fn lent_share(g: Low, c: int, x: int) -> int {
    for i in irange(0, cl_np(g, c)) {
        // With a hidden parameter for its region it knows better
        if cl_kind(g, c, i) == 2 && !(inst_solved(g, x) && mt_wants_r(g.t, x, i)) {
            let who = g.s.pl.who.d[cl_get(g, c, i)]
            let k = if who >= 0 { share_of(g, who) } else { 0 - 1 }
            if k >= 0 { return g.s.ext.shares.reg.d[k] }
        }
    }
    return 0 - 1
}
// The region for what grows behind argument i, a place
fn arg_region(mut g: Low, c: int, i: int, r: int) -> int { return if cl_kind(g, c, i) == 2 { region_place(g, r, cl_get(g, c, i)) } else { region_for(g, r, 0 - 1) } }

// The arguments w[from..] go to the function called `name`
fn call_emit(mut f: Front, mut g: Low, d: int, n: int, from: int, name: int, ty: int) -> int {
    for i in irange(from, g.w.n) { g.w.d[i] = real(g, g.w.d[i]) }
    let at = g.m.pool.n
    for i in irange(from, g.w.n) { ints_push(g.m.pool, g.w.d[i]) }
    g.m.pos = n
    mut attr = 0
    if has_flag(f, d, DF_COLD()) { attr = bor(A_COLD(), A_NOINLINE()) }
    if info(f, d, I_RESULT()) == TY_NEVER() { attr = bor(attr, A_NORET()) }
    return emit(g.m, O_CALL(), ty, at, g.w.n - from, 0 - 1, name, attr)
}

// The type of the first result
fn call_rty(g: Low, s: int, rr: int, c: int) -> int {
    if g.s.ist.ways.d[s + 1] == WY_PARTS() { return g.l.st.d[g.l.r.at.d[rr]] }
    for i in irange(0, g.s.ist.ways.d[s]) {
        if way_of(g, s, i) == WY_BACK() { return g.l.st.d[g.l.r.at.d[g.s.pl.row.d[cl_get(g, c, i)]]] }
    }
    return T_NONE()
}

fn cl_mut(mut f: Front, g: Low, c: int, i: int) -> bool { return cl_d(g, c) > 0 && run_mut(f, cl_d(g, c), i) }
fn cl_trace(mut f: Front, mut g: Low, c: int, i: int, t: int) {
    let ty = cl_ty(g, c, i)
    let x = cl_get(g, c, i)
    if cl_kind(g, c, i) == 2 {
        if g.s.pl.who.d[x] < 0 || !traced(f, g, ty) { mt_arg(g.t, t, 0 - 1, 0, 0) ; return }
        mt_arg(g.t, t, g.s.pl.who.d[x], g.s.pl.path.d[x], bor(MF_MUT(), mem_bits(f, g, ty)))
        return
    }
    if ty_kind(f, ty) == K_PTR() { raw_read(g, x) }
    if x != no_val() && ty_kind(f, ty) == K_PTR() && holder(g, x) >= 0 { mt_arg(g.t, t, holder(g, x), hold_path(g, x), raw_flags(f, g, x, ty) + MF_RAW()) ; return }
    if x == no_val() || !traced(f, g, ty) { mt_arg(g.t, t, 0 - 1, 0, 0) ; return }
    if holder(g, x) < 0 { mt_arg(g.t, t, 0 - 1, 0, 0) ; return }
    if ty_kind(f, ty) == K_MRUN() || (ty_kind(f, ty) == K_RUN() && cl_mut(f, g, c, i)) {
        mt_arg(g.t, t, holder(g, x), hold_path(g, x), MF_MUT() + MV_OWN())
        return
    }
    mt_arg(g.t, t, holder(g, x), hold_path(g, x), mem_flags(f, g, ty, hold_way(g, x)) + (if lent_kind(f, g, ty) == 3 { MF_RAW() } else { 0 }))
}

// What stands in the registers of the call for argument i: pushed to g.w. Places that come back by address are noted in g.s.w2
fn cl_pass(mut f: Front, mut g: Low, c: int, i: int, way: int, point: int) {
    let x = cl_get(g, c, i)
    let ty = cl_ty(g, c, i)
    let r = row(f, g, ty)
    if way == WY_NONE() { return }
    if way == WY_BACK() {
        for k in irange(0, lay_parts(g, r)) {
            // None has nothing in the parts of the value that is missing
            let z = place_part(g, x, k)
            ints_push(g.w, if z == 0 - 1 { undef(g, g.l.st.d[g.l.r.at.d[r] + k]) } else { z })
        }
        return
    }
    if way == WY_PLACE() {
        if g.s.pl.k.d[x] == PW_MEM() || place_mem(g, x) { ints_push(g.w, place_addr(g, x)) ; return }
        let m = slot_new(g, max2(g.l.r.size.d[r], 8), 8)
        place_put(g, place_at(g, m, 0 - 1, 0, 0, r, ty), place_read(g, x))
        ints_push(g.w, m)
        ints_push(g.s.w2, x)
        ints_push(g.s.w2, m)
        return
    }
    let v = if point >= 0 && traced(f, g, ty) && holder(g, x) >= 0 { arg_copied(f, g, x, ty, point + i, cl_at(g, c, i)) } else { x }
    if way == WY_PARTS() {
        for k in irange(0, lay_parts(g, r)) {
            let y = part(g, v, k)
            ints_push(g.w, if y == 0 - 1 { undef(g, g.l.st.d[g.l.r.at.d[r] + k]) } else { y })
        }
        return
    }
    if g.l.r.mem.d[r] == 1 { ints_push(g.w, part(g, v, 0)) ; return }
    let at = slot_new(g, max2(g.l.r.size.d[r], 8), 8)
    place_put(g, place_at(g, at, 0 - 1, 0, 0, r, ty), v)
    ints_push(g.w, at)
}
// A copy in front of the call when the analysis wants one
fn arg_copied(mut f: Front, mut g: Low, v: int, ty: int, s: int, n: int) -> int {
    if !mem_answers(g) { return v }
    let how = how_moved(f, g, s, v, ty)
    if how == MH_BITS() { if mt_clear(g.t, s) { ints_push(g.s.me.gone, src_of(g, v)) } ; return v }
    return copy_value(f, g, v, ty, how, region_part(g, mt_region(g.t, s)), n)
}

// The results of call r: the value, and the places that come back
fn cl_results(mut f: Front, mut g: Low, c: int, s: int, r: int, rr: int, to: int) -> int {
    mut k = 0
    let n = lay_parts(g, rr)
    mut v = no_val()
    if g.s.ist.ways.d[s + 1] == WY_PARTS() {
        v = val_new(g, n)
        for i in irange(0, n) { g.vp.d[v + i] = result_part(g, r, i, g.l.st.d[g.l.r.at.d[rr] + i]) }
        k = n
    }
    for i in irange(0, g.s.ist.ways.d[s]) {
        if way_of(g, s, i) == WY_BACK() {
            let q = cl_get(g, c, i)
            let pr = g.s.pl.row.d[q]
            let u = val_new(g, lay_parts(g, pr))
            for j in irange(0, lay_parts(g, pr)) { g.vp.d[u + j] = result_part(g, r, k + j, g.l.st.d[g.l.r.at.d[pr] + j]) }
            k += lay_parts(g, pr)
            place_put(g, q, u)
        }
    }
    if to >= 0 {
        if g.l.r.mem.d[rr] == 1 { return val1(g, to) }
        v = place_read(g, place_at(g, to, 0 - 1, 0, 0, rr, 0))
        for i in irange(0, n) { g.vp.d[v + i] = real(g, g.vp.d[v + i]) }
    }
    return v
}
fn result_part(mut g: Low, r: int, i: int, ty: int) -> int {
    if i == 0 { return r }
    return emit(g.m, O_PROJ(), ty, r, 0 - 1, 0 - 1, i, 0)
}

// Places of the caller that went by address as a copy in the frame: read back. Called behind cl_results
fn cl_back(mut f: Front, mut g: Low, from: int) {
    mut i = from
    while i < g.s.w2.n {
        let q = g.s.w2.d[i]
        let r = g.s.pl.row.d[q]
        let v = place_read(g, place_at(g, g.s.w2.d[i + 1], 0 - 1, 0, 0, r, g.s.pl.ty.d[q]))
        for k in irange(0, lay_parts(g, r)) { g.vp.d[v + k] = real(g, g.vp.d[v + k]) }
        place_put(g, q, v)
        i += 2
    }
    g.s.w2.n = from
}

// ---- foreign functions ----------------------------------------------------------------------------------------------------------------
fn extern_name(mut f: Front, mut g: Low, d: int) -> int {
    let w = symbol_of(f, d)
    return name_of(g.m.names, f.nm.text.d, f.nm.start.d[w], f.nm.size.d[w])
}

fn extern_call(mut f: Front, mut g: Low, c: int, rty: int) -> int {
    let d = cl_d(g, c)
    let n = cl_node(g, c)
    let w = g.w.n
    for i in irange(0, cl_np(g, c)) {
        let x = cl_get(g, c, i)
        if cl_kind(g, c, i) == 2 { ints_push(g.w, if g.s.pl.k.d[x] == PW_MEM() || place_mem(g, x) { place_addr(g, x) } else { spilled(f, g, x) }) }
        else if x != no_val() {
            mem_use(g, x, n)
            for k in irange(0, lay_parts(g, row(f, g, cl_ty(g, c, i)))) { ints_push(g.w, part(g, x, k)) }
        }
    }
    for i in irange(w, g.w.n) { g.w.d[i] = real(g, g.w.d[i]) }
    let at = g.m.pool.n
    for i in irange(w, g.w.n) { ints_push(g.m.pool, g.w.d[i]) }
    let count = g.w.n - w
    g.w.n = w
    let rr = row(f, g, rty)
    let np = lay_parts(g, rr)
    let small = np == 1 && rty >= TY_I8() && rty <= TY_U16() && num_rty(rty) == T_I64() && rty != TY_INT() && rty != TY_U64()
    let ty = if np == 0 { T_NONE() } else if small { T_I32() } else { g.l.st.d[g.l.r.at.d[rr]] }
    g.m.pos = n
    let r = emit(g.m, O_CALLX(), ty, at, count, 0 - 1, extern_name(f, g, d), if rty == TY_NEVER() { A_NORET() } else { 0 })
    if rty == TY_NEVER() {
        emit(g.m, O_UNREACH(), T_NONE(), 0 - 1, 0 - 1, 0 - 1, 0, 0)
        g.dead = 1
    }
    if np == 0 { return no_val() }
    if small { return val1(g, wrap_to(g, rty, iun(g, O_SEXT(), T_I64(), r))) }
    let v = val_new(g, np)
    for i in irange(0, np) { g.vp.d[v + i] = result_part(g, r, i, g.l.st.d[g.l.r.at.d[rr] + i]) }
    return v
}
// A variable whose address goes to a foreign function: it is read back behind the call by nobody, so only results of other kinds may use it
fn spilled(mut f: Front, mut g: Low, x: int) -> int {
    ice(f, g, "the address of a variable in registers goes to a foreign function", g.m.pos)
    return num(g, 16)
}
