// Statements, returns and clauses of the walk (oblig.r).

fn ob_block(mut f: Front, mut o: Ob, n: int) -> int {
    if n == 0 { return 0 }
    if f.ast.k.d[n] != N_BLOCK() { return ob_expr(f, o, n) }
    let list = f.ast.a.d[n]
    let count = list_len(f.ast, list)
    mut i = 0
    while i < count && o.x.dead == 0 {
        ob_stmt(f, o, list_at(f.ast, list, i))
        i += 1
    }
    if o.x.dead != 0 { return 0 }
    let e = f.ast.b.d[n]
    if e == 0 { return ob_unit(o) }
    let v = ob_expr(f, o, e)
    if f.ast.ty.d[n] == TY_UNIT() { return ob_unit(o) }
    return v
}

fn ob_stmt(mut f: Front, mut o: Ob, n: int) {
    if n == 0 || o.x.dead != 0 { return }
    let k = f.ast.k.d[n]
    if k == N_LET() { ob_let(f, o, n) ; return }
    if k == N_ASSIGN() { ob_assign(f, o, n) ; return }
    if k == N_DO() { ob_expr(f, o, f.ast.a.d[n]) ; return }
    if k == N_WHILE() { ob_while(f, o, n) ; return }
    if k == N_FOR() { ob_for(f, o, n) ; return }
    if k == N_RETURN() {
        let v = if f.ast.a.d[n] == 0 { ob_unit(o) } else { ob_expr(f, o, f.ast.a.d[n]) }
        if o.x.dead == 0 { ob_leave_fn(f, o, n, v) }
        return
    }
    if k == N_BREAK() || k == N_CONTINUE() { ob_jump(f, o, n, k == N_BREAK()) ; return }
    if k == N_ASSERT() { ob_assert(f, o, n) ; return }
    if k == N_DEFER() {
        // Runs later, on every way out: what it changes may be different at any moment from here on
        ob_later(f, o, f.ast.a.d[n])
        return
    }
    if k == N_TLET() { ob_skip(f, o, n) ; ob_bind_unknown(f, o, n) ; return }
    ob_expr(f, o, n)
}

fn ob_let(mut f: Front, mut o: Ob, n: int) {
    let p = f.ast.a.d[n]
    if f.ast.c.d[n] == 0 { return }
    let x = ob_match_node(f, o, p, f.ast.c.d[n])
    if o.x.dead != 0 { return }
    if f.ast.d.d[n] == 0 {
        if o.x.cl == 0 { ob_fact(o, x) }
        return
    }
    let j = ob_open(o)
    ob_way(o, j, f_not(o.p, x))
    ob_expr(f, o, f.ast.d.d[n])
    ob_way(o, j, x)
}

fn ob_assign(mut f: Front, mut o: Ob, n: int) {
    let a = f.ast.a.d[n]
    let op = f.ast.b.d[n]
    let c = f.ast.c.d[n]
    let base = o.pre.n
    ob_before(f, o, a)
    let moves = op != 0 && ob_changes(f, o, c)
    let v = ob_expr(f, o, c)
    if o.x.dead == 0 {
        if op == 0 { ob_give(f, o, a, v) } else { ob_update(f, o, n, a, op, v, moves) }
    }
    o.pre.n = base
}

// a = v
fn ob_give(mut f: Front, mut o: Ob, a: int, v: int) {
    let k = f.ast.k.d[a]
    if k == P_WILD() || (k == N_NAME() && f.ast.rf.d[a] == 0) { return }
    if k == N_TUPLE() {
        let list = f.ast.a.d[a]
        for i in irange(0, list_len(f.ast, list)) { ob_give(f, o, list_at(f.ast, list, i), ob_part(f, o, v, i)) }
        return
    }
    if k == N_INDEX() && f.ast.rf.d[a] != 0 { ob_forget(f, o, a) ; return }
    let pl = ob_where(f, o, a)
    if o.x.dead != 0 { return }
    ob_escape(f, o, v)
    ob_save(f, o, pl, ob_retype(f, o, v, o.pl.ty.d[pl]))
}

// a op= v. moves: computing v may have changed a
fn ob_update(mut f: Front, mut o: Ob, n: int, a: int, op: int, v: int, moves: bool) {
    let pl = ob_where(f, o, a)
    if o.x.dead != 0 { return }
    let ty = o.pl.ty.d[pl]
    let old = if moves { ob_fresh(o, ty, 0) } else { ob_load(f, o, pl) }
    let rf = f.ast.rf.d[n]
    if rf != 0 && !ob_machine_op(o, old, v) {
        ob_save(f, o, pl, if ob_fuses(f, n, op, 0, f.ast.c.d[n]) { ob_fresh(o, ty, 0) } else { ob_operator(f, o, n, rnum(rf), old, v, ty) })
        return
    }
    if old == 0 || v == 0 { ob_save(f, o, pl, ob_fresh(o, ty, 0)) ; return }
    let s = ob_shape(f, o, ty)
    if s == SH_RUN() { ob_save(f, o, pl, ob_joined_text(f, o, old, v, ty)) ; return }
    let shifts = op == OP_SHL() || op == OP_SHR()
    let work = if shifts { ty } else { o.v.ty.d[v] }
    if s == SH_FLOAT() || ob_shape(f, o, work) == SH_FLOAT() {
        let one = (op == OP_ADD() || op == OP_SUB()) && ob_is_product(f, f.ast.c.d[n])
        ob_save(f, o, pl, ob_val(o, VK_FOP(), op + b2i(one) * FO_FUSED(), old, v, ty))
        return
    }
    if s != SH_INT() { ob_save(f, o, pl, ob_fresh(o, ty, 0)) ; return }
    let total = if op == OP_ADD() || op == OP_SUB() { ob_total_at(f, o, a) } else { 0 - 1 }
    if total >= 0 {
        // What a loop only adds up is exact until its end; only the total has to fit (spec 6.1)
        let x = ob_term(f, o, old)
        let y = ob_term(f, o, v)
        ints_push(o.tt.nodes, total)
        ints_push(o.tt.nodes, n)
        ob_save(f, o, pl, ob_int(o, if op == OP_ADD() { t_add(o.p, x, y) } else { t_sub(o.p, x, y) }, ty))
        return
    }
    let r = ob_arith(f, o, n, op, ob_int(o, ob_term(f, o, old), work), v, work)
    if r == 0 || o.x.dead != 0 { return }
    let t = ob_term(f, o, r)
    if work != ty { ob_say(o, VW_VALUE(), 0, t) ; ob_goal(f, o, n, GO_CONVERT(), ob_fits(f, o, t, ty)) }
    ob_save(f, o, pl, ob_int(o, t, ty))
}

fn ob_assert(mut f: Front, mut o: Ob, n: int) {
    let e = f.ast.a.d[n]
    if f.ast.k.d[e] == N_BOOL() && f.ast.a.d[e] == 0 {
        ob_nobody(f, o, n, GO_ASSERT())
        return
    }
    if !ob_has_quant(f, e) {
        let c = ob_cond(f, o, e)
        if o.x.dead == 0 {
            if c != f_true(o.p) { ob_say_sides(f, o, e) }
            ob_goal(f, o, n, GO_ASSERT(), c)
        }
        return
    }
    let qd = o.k.qd
    let whole = ob_claim(f, o, e)
    let x = if o.k.qd == f_true(o.p) { whole } else { ob_clause(f, o, e) }
    o.k.qd = qd
    if o.x.dead != 0 { return }
    if o.x.cl != 0 { o.x.def = ob_and(o, o.x.def, x) ; o.k.qd = ob_and(o, qd, whole) ; return }
    if o.x.quiet == 0 { if ob_register(f, o, n, GO_ASSERT(), whole, n, 0, 0) { ob_fact(o, whole) ; return } }
    if (o.sm.tests & BT_ASSERT()) != 0 { ob_fact(o, x) } else { ob_soft(o, x) }
}

// A place where the program stops on purpose. Proved = nobody comes here; never an error
fn ob_nobody(mut f: Front, mut o: Ob, n: int, k: int) {
    if o.x.dead != 0 { return }
    if o.x.quiet == 0 && o.x.cl == 0 { ob_register(f, o, n, k, f_false(o.p), n, 0 - 1, 0) }
    if o.x.cl != 0 { o.x.def = f_false(o.p) }
    o.x.dead = 1
}

fn ob_has_quant(f: Front, n: int) -> bool {
    let k = f.ast.k.d[n]
    if k == N_QUANT() { return true }
    if k == N_BIN() { return ob_has_quant(f, f.ast.b.d[n]) || ob_has_quant(f, f.ast.c.d[n]) }
    if k == N_UN() { return ob_has_quant(f, f.ast.b.d[n]) }
    return false
}

// ---- clauses --------------------------------------------------------------------------------------------------------------
// The formula of a clause that came out true in a test: everything it has computed exists. An operation that would end the task makes a clause false
// (spec 4.2). Whoever claims the clause owes o.k.qd as well: that its quantifiers can be computed to their end
fn ob_clause(mut f: Front, mut o: Ob, n: int) -> int { return ob_clause_as(f, o, n, 0) }

// What somebody claims who says that the clause holds: the clause, and that its quantifiers can be computed to their end. When o.k.qd is true
// afterwards a test that came out true shows the same
fn ob_claim(mut f: Front, mut o: Ob, n: int) -> int {
    let x = ob_clause_as(f, o, n, 1)
    return ob_and(o, o.k.qd, x)
}

fn ob_clause_as(mut f: Front, mut o: Ob, n: int, owe: int) -> int {
    let cl = o.x.cl
    let owes = o.k.owe
    o.k.owe = owe
    let def = o.x.def
    let dead = o.x.dead
    let mark = o.jn.n
    o.x.cl = 1
    o.x.def = f_true(o.p)
    o.k.qd = f_true(o.p)
    let x = ob_cond(f, o, n)
    let r = ob_and(o, o.x.def, x)
    let stopped = o.x.dead
    o.k.owe = owes
    o.x.cl = cl
    o.x.def = def
    o.x.dead = dead
    ob_undo(o, mark)
    if stopped != 0 && dead == 0 { return ob_maybe(o) }
    return r
}

// Clause c of a declaration, its expression
fn ob_clause_of(f: Front, c: int) -> int { if f.ast.k.d[c] == D_CLAUSE() { return f.ast.c.d[c] } ; return c }

fn ob_clauses(f: Front, d: int) -> int {
    let n = f.de.node.d[d]
    if n == 0 || (f.de.kind.d[d] != D_FN() && f.de.kind.d[d] != D_STRUCT()) { return 0 }
    return dec(f.ast, n, R_CLAUSES())
}

fn ob_has_clause(f: Front, d: int, k: int) -> bool {
    let list = ob_clauses(f, d)
    for i in irange(0, list_len(f.ast, list)) { if f.ast.a.d[list_at(f.ast, list, i)] == k { return true } }
    return false
}

// ---- the way out of a function -----------------------------------------------------------------------------------------------
// The function that is walked gives v at node n
fn ob_leave_fn(mut f: Front, mut o: Ob, n: int, v: int) {
    if o.x.dead != 0 { return }
    ob_totals_leave(f, o, 0)
    if o.x.ret >= 0 { ob_leave(o, o.x.ret, 0, v) ; return }
    ob_owes(f, o, n, v)
    o.x.dead = 1
}

// Every `ensures` of the function at one of its returns, and the invariants of what it gives back
fn ob_owes(mut f: Front, mut o: Ob, n: int, v: int) {
    let d = o.x.d
    ob_escape(f, o, v)
    if f.de.kind.d[d] != D_FN() || o.x.dead != 0 { return }
    let list = ob_clauses(f, d)
    let res = o.x.res
    o.x.res = v
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        if f.ast.a.d[c] == CL_ENSURES() {
            let e = f.ast.c.d[c]
            let x = ob_claim(f, o, e)
            ob_register(f, o, e, GO_ENSURES(), x, n, c, b2i(!ob_cheap(f, o, e)))
            // Tested here when it is not proved, before anybody sees the result
            if ob_tested(f, o, e, BT_ENSURES()) { ob_fact(o, x) }
        }
    }
    im_promises(f, o, d, n, v)
    o.x.res = res
    // Structures that may have been changed; all returns together stand at the body
    let body = dec(f.ast, f.de.node.d[d], R_BODY())
    for j in irange(0, info(f, d, I_NPAR())) {
        if param_mut(f, d, j) {
            let x = ob_get(f, o, o.x.base + j)
            if x != 0 { ob_holds(f, o, body, x, o.v.ty.d[x]) }
        }
    }
    if v != 0 {
        let whole = ob_plain(f, o, v)
        ob_holds(f, o, body, whole, o.v.ty.d[v])
        tl_return(f, o, d, whole)
    }
}
