// The lowering of a program: every function that something reaches, for the types it is used with. Contract: docs/lower.md, docs/flow.md

fn lang_of(f: Front, item: int) -> int { return f.lang.d[item] }

// Is the body of d checked? Functions of the library are checked when somebody needs them
fn body_need(mut f: Front, mut g: Low, d: int) {
    sig(f, d)
    if f.de.state.d[d] < 4 { check_body(f, g.s.ck, d) }
    if f.de.state.d[d] < 4 { ice(f, g, "a function whose body was never checked", f.de.node.d[d]) }
}

// Is this check made at all? A check that was proved is not
fn chk_wanted(f: Front, mut g: Low, n: int, kind: int) -> bool { return !check_sure(g, n, goal_of(kind)) }
// The number of the goal (GO_* in oblig.r) that a check stands for, 0 = no goal says all of it. The size of memory is one: the proofs know that the
// count is not negative, the check also that so much memory can exist
fn goal_of(kind: int) -> int {
    if kind == K_INDEX() { return 1 }
    if kind == K_SLICE() { return 2 }
    if kind == K_ADD() || kind == K_SUB() || kind == K_MUL() || kind == K_NEG() { return 4 }
    if kind == K_DIV0() { return 5 }
    if kind == K_SHIFT() { return 6 }
    if kind == K_CONV() { return 8 }
    if kind == K_ASSERT() { return 14 }
    return 0
}

// The module g.m holds the program afterwards. false: messages were made. Without the solver every copy is deep.
// e computes the values of constants (consts.r); both walks need the same one
fn lower_program(mut f: Front, mut g: Low, d: int) -> bool {
    mut e = eval_new(f)
    return lower_first(f, g, e, d) && lower_second(f, g, e, 1)
}

// The first walk through everything, which writes the traces for the solver (flow.r)
fn lower_first(mut f: Front, mut g: Low, mut e: Eval, d: int) -> bool {
    kv_all(f, e)
    if d != 0 { inst_of(f, g, d, 0, IK_ENTRY()) }
    g.s.me.phase = 1
    mut x = 0
    while x < g.s.ist.d.n && g.s.bad == 0 {
        if g.s.ist.kind.d[x] != IK_SIGN() { inst_first(f, g, x) }
        if g.s.ext.consts.want.n > 0 { kv_answer(f, g, e) } else {
            x += 1
            if x == g.s.ist.d.n { dtabs_more(f, g) }
            if x == g.s.ist.d.n { copies_early(f, g) }
        }
    }
    return g.s.bad == 0
}

// The second walk; safe = 0: with the answers of the solver
fn lower_second(mut f: Front, mut g: Low, mut e: Eval, safe: int) -> bool {
    g.s.me.phase = 2
    if safe == 0 && g.s.me.lost == 0 { let no = raw_refused(g) ; if no > 0 { g.m.pos = no ; copy_all(g, 6) } }
    g.s.me.safe = if g.s.me.lost == 1 { 1 } else { safe }
    mut y = 0
    while y < g.s.ist.d.n && g.s.bad == 0 {
        if g.s.ist.state.d[y] < 2 && g.s.ist.kind.d[y] != IK_SIGN() && !wished(g, y) { inst_second(f, g, y) }
        if g.s.ext.consts.want.n > 0 { kv_answer(f, g, e) } else {
            y += 1
            if y == g.s.ist.d.n { dtabs_more(f, g) }
            // A copy that only the solver had asked for may be called by now
            if y == g.s.ist.d.n { for z in irange(0, y) { if g.s.ist.state.d[z] < 2 && g.s.ist.kind.d[z] != IK_SIGN() && !wished(g, z) { y = min2(y, z) } } }
        }
    }
    if g.s.bad == 0 { kv_data(f, g) ; dtabs_write(f, g) }
    return g.s.bad == 0
}

// The first walk. What has nothing to do with memory is finished; of everything else only the trace is kept. Nothing is kept of a walk that
// lacks a value (consts.r): it is repeated
fn inst_first(mut f: Front, mut g: Low, x: int) {
    if writes_copy(f, g, x) { mt_moves(g.t, x) }
    let ins = g.m.ins.n
    let blk = g.m.blk.n
    let pool = g.m.pool.n
    let fun = g.m.fun.n
    let mark = diags_mark(f)
    let events = inst_build(f, g, x, 1)
    let lacks = g.s.ext.consts.want.n > 0
    if events == 0 && has_trace(g, x) && !lacks { g.s.ist.state.d[x] = 2 ; return }
    if lacks { walk_undo(f, g, x, mark) } else { g.s.ist.state.d[x] = 1 }
    g.m.ins.n = ins
    g.m.blk.n = blk
    g.m.pool.n = pool
    g.m.fun.n = fun
}

// The walk through instance x lacks a value: its messages do not count, and the blocks of its trace have no numbers any more
fn walk_undo(mut f: Front, mut g: Low, x: int, mark: int) {
    g.s.bad = 0
    diags_drop(f, mark)
    if g.t.pass == 1 { for b in irange(g.t.iv.bfirst.d[x], g.t.bl.id.n) { g.t.bl.stamp.d[g.t.bl.id.d[b]] = 0 - 1 } }
}

// The routines of a type (low_eq.r) have nothing to be decided
fn has_trace(g: Low, x: int) -> bool { return (g.s.ist.kind.d[x] < IK_EQ() || g.s.ist.kind.d[x] > IK_COPYRUN()) && g.s.ist.kind.d[x] != IK_LANES() && g.s.ist.kind.d[x] != IK_RES() }

// Is x the `copy` that somebody wrote for a type?
fn writes_copy(f: Front, g: Low, x: int) -> bool {
    if g.s.ist.kind.d[x] != IK_FN() { return false }
    let own = f.de.own.d[g.s.ist.d.d[x]]
    if own <= 0 || f.de.kind.d[own] != D_IMPL() { return false }
    let t = info(f, own, I_TRAIT())
    return t != 0 && f.ty.a.d[t] == lang_of(f, LANG_COPY())
}

fn inst_second(mut f: Front, mut g: Low, x: int) {
    // Functions that nobody has seen before were asked for by the answers: the solver knows nothing about them
    let late = g.s.ist.state.d[x] == 0
    let safe = g.s.me.safe
    if late && has_trace(g, x) {
        inst_first(f, g, x)
        if g.s.ist.state.d[x] == 2 || g.s.bad == 1 || g.s.ext.consts.want.n > 0 { return }
        g.s.me.safe = 1
    }
    if g.s.me.safe == 1 && writes_copy(f, g, x) { g.s.me.safe = 2 }
    let ins = g.m.ins.n
    let blk = g.m.blk.n
    let pool = g.m.pool.n
    let fun = g.m.fun.n
    let mark = diags_mark(f)
    let good = inst_build(f, g, x, if has_trace(g, x) { 2 } else { 1 })
    let lacks = g.s.ext.consts.want.n > 0
    if good == 0 && !late && !lacks && has_trace(g, x) && safe == 0 { ice(f, g, "the second walk met other decisions than the first", g.t.site) }
    g.s.me.safe = safe
    // Finished; 3: the solver knows it, so later calls hand over its regions too
    if !lacks { g.s.ist.state.d[x] = if late { 2 } else { 3 } ; return }
    if late { g.s.ist.state.d[x] = 0 }
    walk_undo(f, g, x, mark)
    g.m.ins.n = ins
    g.m.blk.n = blk
    g.m.pool.n = pool
    g.m.fun.n = fun
}

// ---- bodies that are no functions of the program -----------------------------------------------------------------------------
fn special_body(mut f: Front, mut g: Low, x: int, d: int, node: int) {
    let k = g.s.ist.kind.d[x]
    let args = g.s.ist.args.d[x]
    if k == IK_EQ() { eq_body(f, g, args, node) ; return }
    if k == IK_COPY() || k == IK_COPYRUN() { copy_body(f, g, k, args, node) ; return }
    if k == IK_CONST() { kv_body(f, g, args) ; return }
    if k == IK_DYNCOPY() { dyn_copy_body(f, g, args) ; return }
    if k == IK_LANES() { blocks_body(g, args) ; return }
    if k == IK_RES() { res_body(f, g, args, node) ; return }
    if k == IK_TEST() {
        if list_len(f.ast, dec(f.ast, f.de.node.d[d], R_PARAMS())) > 0 {
            low_err(f, g, 901, node)
            say(f, "tests with inputs, `for x: T`, are not finished; call the function with inputs of your own")
            g.dead = 1
            return
        }
        go(f, g, dec(f.ast, f.de.node.d[d], R_BODY()), 0)
        leave_empty(f, g, g.s.ac.ret.d[g.s.act], node)
        return
    }
    entry_body(f, g, d, node)
}

// The way out of the program or of a test: the runtime ends it with a message when a region is still open
fn main_ends(mut g: Low, status: int) {
    scopes_free(g, 0)
    ret1(g, status)
}

// main: its result as a status. An error is printed by the library and gives 1
fn entry_body(mut f: Front, mut g: Low, d: int, node: int) {
    let c = cl_open(f, g, d, 0, node)
    let ty = cl_result(f, g, c)
    let v = cl_go(f, g, c, 0 - 1)
    if g.dead == 1 { return }
    if ty == TY_INT() { main_ends(g, part(g, v, 0)) ; return }
    if !of_lang(f, ty, LANG_RESULT()) { main_ends(g, num(g, 0)) ; return }
    let q = place_val(g, v, row(f, g, ty), ty)
    let bad = join_open(g, 0)
    let good = join_open(g, 0)
    edge_pair(g, is_variant(g, q, RES_OK()), good, bad)
    join_close(g, bad)
    if g.dead == 0 { main_failed(f, g, q, ty_arg(f, ty, 1), node) }
    if g.dead == 0 { main_ends(g, num(g, 1)) }
    join_close(g, good)
    main_ends(g, if ty_arg(f, ty, 0) == TY_INT() { place_part(g, part_place(f, g, place_variant(g, q, RES_OK()), 0), 0) } else { num(g, 0) })
}

// The error that main returns goes to standard error
fn main_failed(mut f: Front, mut g: Low, q: int, ty: int, n: int) {
    let d = lib_fn(f, g, LF_TELL())
    if d == 0 { return }
    let c = cl_open(f, g, d, tl_one(f.ty, ty), n)
    cl_val(f, g, c, 0, place_get(f, g, part_place(f, g, place_variant(g, q, RES_ERR()), 0), n), ty, n)
    mut t = bytes_new(8)
    put(t, 10)
    if cl_np(g, c) > 1 { cl_val(f, g, c, 1, text_const(g, t, 0, 1), TY_STR(), n) }
    cl_go(f, g, c, 0)
}

// A test ends: 0, or 1 when an error left it, which is printed like that of main
fn special_return(mut f: Front, mut g: Low, v: int, ty: int, n: int) {
    if of_lang(f, ty, LANG_RESULT()) {
        let q = place_val(g, v, row(f, g, ty), ty)
        let bad = join_open(g, 0)
        let good = join_open(g, 0)
        edge_pair(g, is_variant(g, q, RES_OK()), good, bad)
        join_close(g, bad)
        if g.dead == 0 { main_failed(f, g, q, ty_arg(f, ty, 1), n) }
        if g.dead == 0 { main_ends(g, num(g, 1)) }
        join_close(g, good)
    }
    if g.dead == 0 { main_ends(g, num(g, 0)) }
}
