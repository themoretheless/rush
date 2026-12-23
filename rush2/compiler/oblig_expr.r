// Expressions, conditions, patterns and places of the walk (oblig.r).

// ---- types of nodes: inside the body of a generic function its parameters stand for the types of the call ----------------
fn ob_sub(mut f: Front, mut o: Ob, ty: int) -> int {
    let x = ty_head(f.ty, ty)
    let args = o.ac.args.d[o.x.act]
    if args == 0 || (f.ty.flags.d[x] & 3) == 0 { return x }
    return ob_subst(f, o, x, o.ac.par.d[o.x.act], args)
}

fn ob_ty(mut f: Front, mut o: Ob, n: int) -> int { return ob_sub(f, o, f.ast.ty.d[n]) }

// ty with args for pars. Remembered, because the answer is needed for every node each time a body is walked
fn ob_subst(mut f: Front, mut o: Ob, ty: int, pars: int, args: int) -> int {
    if (f.ty.flags.d[ty] & 3) == 0 || args == 0 { return ty }
    if o.sh.mt.n * 2 >= len(o.sh.mslots) {
        let n = len(o.sh.mslots) * 2
        o.sh.mslots = i64_buf(n)
        for i in irange(0, o.sh.mt.n) {
            mut q = val_hash(1, o.sh.mt.d[i], o.sh.ma.d[i], o.sh.mp.d[i], 0) & (n - 1)
            while o.sh.mslots[q] != 0 { q = (q + 1) & (n - 1) }
            o.sh.mslots[q] = i + 1
        }
    }
    let mask = len(o.sh.mslots) - 1
    mut p = val_hash(1, ty, args, pars, 0) & mask
    while o.sh.mslots[p] != 0 {
        let e = o.sh.mslots[p] - 1
        if o.sh.mt.d[e] == ty && o.sh.ma.d[e] == args && o.sh.mp.d[e] == pars { return o.sh.mr.d[e] }
        p = (p + 1) & mask
    }
    let r = ty_subst(f.ty, ty, pars, args)
    ints_push(o.sh.mt, ty)
    ints_push(o.sh.ma, args)
    ints_push(o.sh.mp, pars)
    o.sh.mslots[p] = ints_push(o.sh.mr, r) + 1
    return r
}

// ---- truth values ------------------------------------------------------------------------------------------------------------
fn ob_bool(mut o: Ob, x: int) -> int {
    let t = t_truth(o.p, x)
    let v = ob_val(o, VK_TERM(), t, x, 0, TY_BOOL())
    o.v.t.d[v] = t
    return v
}

fn ob_truth(mut f: Front, mut o: Ob, v: int) -> int {
    if v == 0 { return ob_maybe(o) }
    let k = o.v.k.d[v]
    if k == VK_TERM() && o.v.b.d[v] != 0 { return o.v.b.d[v] }
    if k == VK_PICK() {
        let c = o.v.a.d[v]
        let x = ob_truth(f, o, o.v.b.d[v])
        let y = ob_truth(f, o, o.v.c.d[v])
        // Two implications: each can be asked by itself
        return f_and(o.p, f_or(o.p, f_not(o.p, c), x), f_or(o.p, c, y))
    }
    return f_nonzero(o.p, ob_term(f, o, v))
}

// Inside a clause: what a branch reads must exist only when the branch is taken
fn ob_def_in(mut o: Ob) -> int {
    let d = o.x.def
    if o.x.cl != 0 {
        o.x.def = f_true(o.p)
        ints_push(o.k.qs, o.k.qd)
        o.k.qd = f_true(o.p)
    }
    return d
}
fn ob_def_out(mut o: Ob, d: int, c: int) {
    if o.x.cl == 0 { return }
    o.x.def = ob_and(o, d, ob_implies(o, c, o.x.def))
    o.k.qs.n -= 1
    let q = o.k.qs.d[o.k.qs.n]
    o.k.qd = ob_and(o, q, ob_implies(o, c, o.k.qd))
}

// ---- conditions -----------------------------------------------------------------------------------------------------------------
// The formula that says when n is true. Names in patterns get their values at once
fn ob_cond(mut f: Front, mut o: Ob, n: int) -> int {
    if o.x.dead != 0 { return f_true(o.p) }
    let k = f.ast.k.d[n]
    if k == N_BOOL() { if f.ast.a.d[n] == 1 { return f_true(o.p) } ; return f_false(o.p) }
    if k == N_BIN() {
        let op = f.ast.a.d[n]
        if op == OP_LAND() || op == OP_LOR() {
            let c = ob_cond(f, o, f.ast.b.d[n])
            return ob_second(f, o, c, f.ast.c.d[n], op == OP_LAND())
        }
        if op >= OP_EQ() && op <= OP_GE() && f.ast.rf.d[n] == 0 {
            let x = ob_expr(f, o, f.ast.b.d[n])
            let y = ob_expr(f, o, f.ast.c.d[n])
            if o.x.dead != 0 { return f_true(o.p) }
            return ob_compare(f, o, op, x, y)
        }
    }
    if k == N_UN() { if f.ast.a.d[n] == OP_NOT() { return f_not(o.p, ob_cond(f, o, f.ast.b.d[n])) } }
    if k == N_CHAIN() { return ob_chain(f, o, n) }
    if k == N_LETCOND() { return ob_match_node(f, o, f.ast.a.d[n], f.ast.b.d[n]) }
    if k == N_IS() { return ob_match_node(f, o, f.ast.b.d[n], f.ast.a.d[n]) }
    if k == N_QUANT() { return ob_quant(f, o, n) }
    return ob_truth(f, o, ob_expr(f, o, n))
}

// c && n, or c || n: n is looked at only when the answer depends on it
fn ob_second(mut f: Front, mut o: Ob, c: int, n: int, both: bool) -> int {
    let need = if both { c } else { f_not(o.p, c) }
    if need == f_false(o.p) { return c }
    let j = ob_open(o)
    ob_way(o, j, need)
    let at = o.x.here
    let from = o.jn.n
    let d = ob_def_in(o)
    let x = ob_cond(f, o, n)
    ob_def_out(o, d, need)
    if o.x.dead == 0 && o.x.here == at && o.jn.n == from { ob_goto(o, o.j.node.d[j]) } else {
        ob_exit(o, j, need, 0)
        ob_way(o, j, f_not(o.p, need))
        ob_exit(o, j, f_not(o.p, need), 0)
        ob_close(f, o, j)
    }
    if both { return f_and(o.p, c, x) }
    return f_or(o.p, c, x)
}

// a <= b < c
fn ob_chain(mut f: Front, mut o: Ob, n: int) -> int {
    let list = f.ast.a.d[n]
    mut left = ob_expr(f, o, list_at(f.ast, list, 0))
    mut r = f_true(o.p)
    mut i = 1
    while i + 1 < list_len(f.ast, list) && o.x.dead == 0 {
        let j = ob_open(o)
        ob_way(o, j, r)
        let at = o.x.here
        let from = o.jn.n
        let d = ob_def_in(o)
        let right = ob_expr(f, o, list_at(f.ast, list, i + 1))
        ob_def_out(o, d, r)
        if o.x.dead == 0 && o.x.here == at && o.jn.n == from { ob_goto(o, o.j.node.d[j]) } else {
            ob_exit(o, j, r, 0)
            ob_way(o, j, f_not(o.p, r))
            ob_exit(o, j, f_not(o.p, r), 0)
            ob_close(f, o, j)
        }
        if o.x.dead == 0 { r = f_and(o.p, r, ob_compare(f, o, list_at(f.ast, list, i), left, right)) }
        left = right
        i += 2
    }
    return r
}

// ---- expressions -------------------------------------------------------------------------------------------------------------------
// The value of n as its parent sees it
fn ob_expr(mut f: Front, mut o: Ob, n: int) -> int {
    if n == 0 || o.x.dead != 0 { return 0 }
    mut v = ob_raw(f, o, n)
    if v != 0 && f.ast.k.d[n] != N_MUT() { if o.v.k.d[v] == VK_ALIAS() { v = ob_load(f, o, o.v.a.d[v]) } }
    if f.ast.cv.d[n] == 0 { return v }
    if v != 0 { if o.v.k.d[v] == VK_ALIAS() { return ob_alias(o, ob_seen_place(f, o, n, o.v.a.d[v])) } }
    return ob_seen(f, o, n, v)
}

fn ob_raw(mut f: Front, mut o: Ob, n: int) -> int {
    let k = f.ast.k.d[n]
    if k == N_NAME() || k == N_INST() { return ob_name_value(f, o, n) }
    if k == N_INT() { return ob_int_const(f, o, n, ob_ty(f, o, n)) }
    if k == N_BOOL() { return ob_bool(o, if f.ast.a.d[n] == 1 { f_true(o.p) } else { f_false(o.p) }) }
    if k == N_CHAR() { return ob_const(o, f.ast.a.d[n], ob_ty(f, o, n)) }
    if k == N_FLOAT() { return ob_float_const(f, o, n, ob_ty(f, o, n)) }
    if k == N_BIN() { return ob_bin(f, o, n) }
    if k == N_FIELD() || k == N_TUPAT() { return ob_field(f, o, n) }
    if k == N_INDEX() { return ob_index(f, o, n) }
    if k == N_CALL() { return ob_call(f, o, n) }
    if k == N_IF() || k == N_CONST_IF() { return ob_if(f, o, n) }
    if k == N_BLOCK() || k == N_REGION() || k == N_SCOPE() { return ob_block(f, o, if k == N_BLOCK() { n } else { f.ast.a.d[n] }) }
    if k == N_MATCH() { return ob_matching(f, o, n) }
    if k == N_UN() { return ob_unary(f, o, n) }
    if k == N_STR() || k == N_BYTES() { return ob_text(f, o, f.ast.a.d[n], f.ast.b.d[n], ob_ty(f, o, n)) }
    if k == N_CHAIN() || k == N_IS() || k == N_LETCOND() || k == N_QUANT() { return ob_bool(o, ob_cond(f, o, n)) }
    if k == N_NONE() { return ob_variant(f, o, ob_ty(f, o, n), 0) }
    if k == N_UNIT() { return ob_unit(o) }
    if k == N_MUT() {
        let mp = ob_where(f, o, f.ast.a.d[n])
        if o.x.dead == 0 && o.pl.k.d[mp] == PL_TEMP() {
            ob_scan_begin(o)
            ob_scan_change(f, o, f.ast.a.d[n], false)
            ob_forget_found(f, o)
        }
        return ob_alias(o, mp)
    }
    if k == N_TUPLE() { return ob_tuple(f, o, n) }
    if k == N_ARRAY() { return ob_array(f, o, n) }
    if k == N_REPEAT() { return ob_repeat(f, o, n) }
    if k == N_RANGE() { return ob_range_value(f, o, n) }
    if k == N_CLOSURE() { return ob_closure(f, o, n) }
    if k == N_TRY() { return ob_try(f, o, n) }
    if k == N_FSTR() { return ob_ftext(f, o, n) }
    if k == N_LOOP() { return ob_loop(f, o, n) }
    if k == N_OLD() { return ob_old(f, o, n) }
    if k == N_ATTEMPT() { ints_push(o.sm.tries, n) }
    if k == N_ATTEMPT() || k == N_SPAWN() { return ob_apart_task(f, o, n) }
    if k >= N_LET() && k <= N_TLET() { ob_stmt(f, o, n) ; return 0 }
    return ob_skip(f, o, n)
}

// Something the walk does not understand: what it may change is unknown afterwards
fn ob_skip(mut f: Front, mut o: Ob, n: int) -> int {
    ob_forget(f, o, n)
    return ob_fresh(o, ob_ty(f, o, n), 0)
}

fn ob_name_value(mut f: Front, mut o: Ob, n: int) -> int {
    let rf = f.ast.rf.d[n]
    let k = rk(rf)
    let ty = ob_ty(f, o, n)
    if f.ast.k.d[n] == N_NAME() && f.ast.a.d[n] == NM_RESULT() { if k != RK_LOCAL() || ob_is_result(f, rnum(rf)) { return o.x.res } }
    if k == RK_LOCAL() {
        let slot = ob_slot(f, o, rnum(rf))
        if o.x.olds != 0 && o.ent.d[slot] != 0 { return o.ent.d[slot] }
        return ob_get(f, o, slot)
    }
    if k == RK_VARIANT() {
        if ob_shape(f, o, ty) == SH_FN() { return ob_val(o, VK_FNREF(), 0 - rnum(rf) - 1, 0, 0, ty) }
        return ob_variant(f, o, ty, rnum(rf))
    }
    if k == RK_FIELD() { return ob_field_of(f, o, o.x.self, rnum(rf), ty) }
    if k == RK_DECL() || k == RK_METHOD() { return ob_decl_value(f, o, n, rnum(rf), ty) }
    if k == RK_TYPE() {
        if f.ty.kind.d[rnum(rf)] == K_PAR() && ty == TY_INT() { return ob_number_par(f, o, rnum(rf)) }
        return 0
    }
    return ob_fresh(o, ty, 0)
}

fn ob_is_result(f: Front, local: int) -> bool { return f.lo.name.d[local] == NM_RESULT() }

// The integer parameter of a generic function: known when its body is walked for a call
fn ob_number_par(mut f: Front, mut o: Ob, par: int) -> int {
    let t = ob_sub(f, o, par)
    if f.ty.kind.d[t] == K_NUM() { return ob_const(o, f.ty.a.d[t], TY_INT()) }
    return ob_int(o, ob_par(f, o, t), TY_INT())
}

// One unknown for each integer parameter of the function around everything
fn ob_par(mut f: Front, mut o: Ob, par: int) -> int {
    let v = ob_val(o, VK_THING(), par, 0, 0, TY_INT())
    if o.v.t.d[v] == 0 {
        // A length only when some array has it, and nobody knows that here
        let t = t_var(o.p, ob_name(o, 0, 0, 0), t_int(o.p, 0), ob_hi(f, o, TY_INT()))
        pv_born(o.p, t, 0)
        o.v.t.d[v] = t
    }
    return o.v.t.d[v]
}

fn ob_decl_value(mut f: Front, mut o: Ob, n: int, d: int, ty: int) -> int {
    let k = f.de.kind.d[d]
    if k == D_FN() { return ob_val(o, VK_FNREF(), d, ob_sub_list(f, o, f.ast.xt.d[n]), 0, ty) }
    if k == D_CONST() { return ob_const_value(f, o, d, ty, ob_sub_list(f, o, f.ast.xt.d[n])) }
    return ob_fresh(o, ty, 0)
}

fn ob_sub_list(mut f: Front, mut o: Ob, list: int) -> int {
    let args = o.ac.args.d[o.x.act]
    if args == 0 || list == 0 { return list }
    let from = o.tmp2.n
    mut same = true
    for i in irange(0, tl_len(f.ty, list)) {
        let t = tl_at(f.ty, list, i)
        let s = ob_sub(f, o, t)
        if s != t { same = false }
        ints_push(o.tmp2, s)
    }
    if same { o.tmp2.n = from ; return list }
    return tl_of(f.ty, o.tmp2, from)
}

fn ob_text(mut f: Front, mut o: Ob, at: int, n: int, ty: int) -> int {
    if n > 32 {
        let v = ob_fresh(o, ty, 0)
        o.v.ln.d[v] = t_int(o.p, n)
        return v
    }
    let from = o.wk.n
    for i in irange(0, n) { ints_push(o.wk, ob_const(o, f.src.lits.d[at + i], TY_U8())) }
    return ob_list(o, from, ty)
}

fn ob_bin(mut f: Front, mut o: Ob, n: int) -> int {
    let op = f.ast.a.d[n]
    if op == OP_ELSE() { return ob_orelse(f, o, n) }
    let rf = f.ast.rf.d[n]
    if op == OP_LAND() || op == OP_LOR() || (op >= OP_EQ() && op <= OP_GE() && rf == 0) { return ob_bool(o, ob_cond(f, o, n)) }
    let x = ob_expr(f, o, f.ast.b.d[n])
    let y = ob_expr(f, o, f.ast.c.d[n])
    if o.x.dead != 0 { return 0 }
    let ty = ob_ty(f, o, n)
    if rf != 0 && !ob_machine_op(o, x, y) {
        if ob_fuses(f, n, op, f.ast.b.d[n], f.ast.c.d[n]) { return ob_fresh(o, ty, 0) }
        return ob_operator(f, o, n, rnum(rf), x, y, ty)
    }
    if ob_shape(f, o, ty) == SH_FLOAT() && ob_is_fused(f, op, f.ast.b.d[n], f.ast.c.d[n]) { return ob_val(o, VK_FOP(), FO_FUSED() + op, x, y, ty) }
    return ob_arith(f, o, n, op, x, y, ty)
}

// `a + b` in a function for all numbers names a function of a trait; where the numbers are those of the machine it is the operation itself
fn ob_machine_op(o: Ob, x: int, y: int) -> bool {
    if x <= 0 || y <= 0 { return false }
    let t = o.v.ty.d[x]
    return t == o.v.ty.d[y] && (is_int_ty(t) || is_float_ty(t))
}

fn ob_unary(mut f: Front, mut o: Ob, n: int) -> int {
    let op = f.ast.a.d[n]
    if op == OP_NOT() { return ob_bool(o, ob_cond(f, o, n)) }
    let ty = ob_ty(f, o, n)
    let x = ob_expr(f, o, f.ast.b.d[n])
    if o.x.dead != 0 { return 0 }
    if f.ast.rf.d[n] != 0 && !ob_machine_op(o, x, x) { return ob_operator(f, o, n, rnum(f.ast.rf.d[n]), x, 0, ty) }
    let s = ob_shape(f, o, ty)
    if s == SH_FLOAT() {
        if x != 0 { if o.v.k.d[x] == VK_FLOAT() { return ob_val(o, VK_FLOAT(), o.v.a.d[x] ^ (1 << (if ob_is_wide(ty) { 63 } else { 31 })), 0, 0, ty) } }
        return ob_val(o, VK_FOP(), op, x, 0, ty)
    }
    if s != SH_INT() { return ob_fresh(o, ty, 0) }
    let a = ob_term(f, o, x)
    if op == OP_NEG() {
        let r = t_neg(o.p, a)
        if o.x.nq == 0 { ob_say(o, VW_VALUE(), 0, r) ; ob_goal(f, o, n, GO_OVER(), ob_fits(f, o, r, ty)) }
        return ob_int(o, r, ty)
    }
    if is_signed_ty(ty) { return ob_int(o, t_sub(o.p, t_neg(o.p, a), t_int(o.p, 1)), ty) }
    return ob_int(o, t_sub(o.p, ob_hi(f, o, ty), a), ty)
}

fn ob_tuple(mut f: Front, mut o: Ob, n: int) -> int {
    let list = f.ast.a.d[n]
    let from = o.wk.n
    for i in irange(0, list_len(f.ast, list)) { ints_push(o.wk, ob_expr(f, o, list_at(f.ast, list, i))) }
    if o.x.dead != 0 { o.wk.n = from ; return 0 }
    let v = ob_make(f, o, ob_ty(f, o, n), 0)
    for j in irange(0, o.wk.n - from) { ob_put(o, v, j, o.wk.d[from + j]) }
    o.wk.n = from
    return v
}

fn ob_array(mut f: Front, mut o: Ob, n: int) -> int {
    let list = f.ast.a.d[n]
    let from = o.wk.n
    for i in irange(0, list_len(f.ast, list)) {
        let v = ob_expr(f, o, list_at(f.ast, list, i))
        ob_escape(f, o, v)
        ints_push(o.wk, v)
    }
    if o.x.dead != 0 { o.wk.n = from ; return 0 }
    let ty = ob_ty(f, o, n)
    if ob_shape(f, o, ty) != SH_RUN() { o.wk.n = from ; return ob_fresh(o, ty, 0) }
    return ob_list(o, from, ty)
}

// Elements asked for: not negative, not more than any memory holds
fn ob_count_goal(mut f: Front, mut o: Ob, n: int, t: int) {
    ob_say(o, VW_VALUE(), 0, t)
    ob_goal(f, o, n, GO_COUNT(), f_le(o.p, t_int(o.p, 0), t))
    // The machine code tests every size against the largest one (mem_count), whatever is proved here
    if o.x.cl == 0 { ob_fact(o, f_le(o.p, t, t_int(o.p, 1 << LEN_BITS()))) }
}

fn ob_repeat(mut f: Front, mut o: Ob, n: int) -> int {
    let x = ob_expr(f, o, f.ast.a.d[n])
    let c = ob_expr(f, o, f.ast.b.d[n])
    if o.x.dead != 0 { return 0 }
    ob_escape(f, o, x)
    let ty = ob_ty(f, o, n)
    let t = ob_term(f, o, c)
    ob_count_goal(f, o, n, t)
    if ob_shape(f, o, ty) != SH_RUN() { return ob_fresh(o, ty, 0) }
    let v = ob_val(o, VK_FILL(), x, t, 0, ty)
    o.v.ln.d[v] = t
    return v
}

// a..b as a value: the structure Range, whose end is the first number that does not belong to it
fn ob_range_value(mut f: Front, mut o: Ob, n: int) -> int {
    let a = f.ast.a.d[n]
    let b = f.ast.b.d[n]
    let ty = ob_ty(f, o, n)
    let x = if a == 0 { ob_const(o, 0, TY_INT()) } else { ob_expr(f, o, a) }
    mut y = if b == 0 { ob_const(o, 9223372036854775807, TY_INT()) } else { ob_expr(f, o, b) }
    if o.x.dead != 0 { return 0 }
    if f.ast.c.d[n] == 1 {
        let t = t_add(o.p, ob_term(f, o, y), t_int(o.p, 1))
        ob_goal(f, o, n, GO_OVER(), ob_fits(f, o, t, TY_INT()))
        y = ob_int(o, t, TY_INT())
    }
    if ob_shape(f, o, ty) != SH_PARTS() { return ob_fresh(o, ty, 0) }
    let v = ob_make(f, o, ty, 0)
    ob_put(o, v, 0, x)
    ob_put(o, v, 1, y)
    return v
}

fn ob_ftext(mut f: Front, mut o: Ob, n: int) -> int {
    let list = f.ast.a.d[n]
    for i in irange(0, list_len(f.ast, list)) {
        let p = list_at(f.ast, list, i)
        if f.ast.k.d[p] == N_FMT() {
            ob_expr(f, o, f.ast.a.d[p])
            let r = f.ast.b.d[p]
            if r != 0 {
                ob_expr(f, o, f.ast.pool.d[r + F_WIDTH()])
                ob_expr(f, o, f.ast.pool.d[r + F_PREC()])
            }
        }
    }
    if o.x.dead != 0 { return 0 }
    return ob_fresh(o, ob_ty(f, o, n), 0)
}

fn ob_old(mut f: Front, mut o: Ob, n: int) -> int {
    let before = o.x.olds
    o.x.olds = 1
    let v = ob_expr(f, o, f.ast.a.d[n])
    o.x.olds = before
    return v
}

// Blocks that run as tasks of their own: a failure inside does not end the task around them, so nothing learned there holds outside
fn ob_apart_task(mut f: Front, mut o: Ob, n: int) -> int {
    let j = ob_open(o)
    ob_expr(f, o, f.ast.a.d[n])
    ob_way(o, j, f_true(o.p))
    ob_forget(f, o, f.ast.a.d[n])
    return ob_fresh(o, ob_ty(f, o, n), 0)
}

// ---- quantifiers ----------------------------------------------------------------------------------------------------------------------
fn ob_kind(mut f: Front, mut o: Ob, n: int) -> int { let t = ob_ty(f, o, n) ; return f.ty.kind.d[t] }
fn ob_quant(mut f: Front, mut o: Ob, n: int) -> int {
    let local = ob_quant_local(f, o, n)
    let c = f.ast.c.d[n]
    let zero = t_int(o.p, 0)
    let one = t_int(o.p, 1)
    mut from = zero
    mut to = zero
    mut run = 0
    mut ty = TY_INT()
    mut known = local >= 0
    let ck = f.ast.k.d[c]
    if ck == N_RANGE() {
        from = ob_term(f, o, ob_expr(f, o, f.ast.a.d[c]))
        to = ob_term(f, o, ob_expr(f, o, f.ast.b.d[c]))
        if f.ast.c.d[c] == 1 { to = t_add(o.p, to, one) }
    } else {
        mut t = ob_ty(f, o, c)
        if f.ty.kind.d[t] == K_META() { t = ty_head(f.ty, f.ty.a.d[t]) }
        if ck >= Y_NAME() && ck <= Y_ANY() || ob_kind(f, o, c) == K_META() {
            ty = t
            known = known && ob_shape(f, o, t) == SH_INT()
            from = ob_lo(f, o, t)
            to = t_add(o.p, ob_hi(f, o, t), one)
        } else {
            run = ob_expr(f, o, c)
            if run != 0 { if ob_shape(f, o, o.v.ty.d[run]) == SH_RUN() { to = ob_len(f, o, run) } else { known = false } }
        }
    }
    if o.x.dead != 0 { return f_true(o.p) }
    if !known { return ob_maybe(o) }
    let x = t_idx(o.p, ob_name(o, NK_LOCAL(), local, 0))
    let v = if run != 0 { ob_at(f, o, run, x) } else { ob_int(o, x, ty) }
    return ob_quant_body(f, o, n, ob_slot(f, o, local), x, v, from, to)
}

// The body in the mode of clauses, for the name x
fn ob_quant_body(mut f: Front, mut o: Ob, n: int, slot: int, x: int, v: int, from: int, to: int) -> int {
    let q = ob_quant_open(o)
    let before = o.cur.d[slot]
    let older = o.ent.d[slot]
    o.cur.d[slot] = v
    o.ent.d[slot] = v
    let body = ob_cond(f, o, f.ast.d.d[n])
    o.cur.d[slot] = before
    o.ent.d[slot] = older
    return ob_quant_close(o, q, f.ast.a.d[n] == 1, x, from, to, body)
}

// The body of a quantifier begins: what is owed and known outside is put aside
struct QuantOut { def: int, qd: int, bad: int, cl: int }
fn ob_quant_open(mut o: Ob) -> QuantOut {
    mut q = QuantOut { def: o.x.def, qd: o.k.qd, bad: o.x.bad, cl: o.x.cl }
    o.x.def = f_true(o.p)
    o.k.qd = f_true(o.p)
    o.x.bad = 0
    o.x.cl = 1
    o.x.nq += 1
    return q
}
fn ob_quant_close(mut o: Ob, q: QuantOut, any: bool, x: int, from: int, to: int, body: int) -> int {
    o.x.nq -= 1
    o.x.cl = q.cl
    let exist = o.x.def
    let inner = o.k.qd
    let hit = o.x.bad
    o.x.bad = q.bad
    o.x.def = q.def
    o.k.qd = q.qd
    // Something in the body depends on x in a way nobody knows: no statement at all
    if hit != 0 { return ob_maybe(o) }
    // Whoever claims the statement owes that the body can be computed for every x. A test that has come out true or false may have stopped at the
    // first x that decides it, so it shows only that this one could be computed
    o.k.qd = ob_and(o, q.qd, ob_all(o, x, from, to, ob_and(o, exist, inner), 0))
    let says = if o.k.owe != 0 { body } else { ob_and(o, exist, body) }
    return if any { ob_any(o, x, from, to, says) } else { ob_all(o, x, from, to, says, 0) }
}

// The local a quantifier introduces
fn ob_quant_local(mut f: Front, mut o: Ob, n: int) -> int {
    if rk(f.ast.rf.d[n]) == RK_LOCAL() { return rnum(f.ast.rf.d[n]) }
    let lo = info(f, o.x.d, I_LOCALS())
    for i in irange(lo, lo + info(f, o.x.d, I_NLOCALS())) { if f.lo.node.d[i] == n { return i } }
    return 0 - 1
}

// ---- branches -----------------------------------------------------------------------------------------------------------------------------
fn ob_if(mut f: Front, mut o: Ob, n: int) -> int { return ob_close(f, o, ob_if_ways(f, o, n)) }

// All ways of an `if`; the answer is their join, still open
fn ob_if_ways(mut f: Front, mut o: Ob, n: int) -> int {
    let j = ob_open(o)
    mut x = n
    mut g = f_true(o.p)
    while x != 0 && (f.ast.k.d[x] == N_IF() || f.ast.k.d[x] == N_CONST_IF()) && o.x.dead == 0 {
        let c = ob_cond(f, o, f.ast.a.d[x])
        if o.x.dead == 0 {
            let k = ob_open(o)
            let gc = f_and(o.p, g, c)
            ob_way(o, k, c)
            let d = ob_def_in(o)
            let v = ob_expr(f, o, f.ast.b.d[x])
            ob_def_out(o, d, gc)
            ob_exit(o, j, gc, v)
            ob_way(o, k, f_not(o.p, c))
            g = f_and(o.p, g, f_not(o.p, c))
        }
        // `x` moves to the else branch; the conversions of an inner `if` belong to its value
        let e = f.ast.c.d[x]
        x = 0
        if e != 0 { if (f.ast.k.d[e] == N_IF() || f.ast.k.d[e] == N_CONST_IF()) && f.ast.cv.d[e] == 0 { x = e } else {
            let d2 = ob_def_in(o)
            let w = ob_expr(f, o, e)
            ob_def_out(o, d2, g)
            ob_exit(o, j, g, w)
            o.x.dead = 1
        } }
    }
    ob_exit(o, j, g, 0)
    return j
}

fn ob_matching(mut f: Front, mut o: Ob, n: int) -> int {
    let j = ob_matching_ways(f, o, n)
    return if j < 0 { 0 } else { ob_close(f, o, j) }
}

// All ways of a `match`; the answer is their join, still open, or -1: nobody comes here
fn ob_matching_ways(mut f: Front, mut o: Ob, n: int) -> int {
    let subject = f.ast.a.d[n]
    let v0 = ob_expr(f, o, subject)
    if o.x.dead != 0 { return 0 - 1 }
    let pl = ob_alias_place(o, v0)
    let v = if pl != 0 { ob_load(f, o, pl) } else { v0 }
    let arms = f.ast.b.d[n]
    let count = list_len(f.ast, arms)
    let j = ob_open(o)
    let seen = o.wk.n
    mut apart = true
    mut neg = f_true(o.p)
    mut i = 0
    while i < count && o.x.dead == 0 {
        let arm = list_at(f.ast, arms, i)
        i += 1
        o.x.tag = NO_TAG()
        mut c = ob_match(f, o, f.ast.a.d[arm], v, pl)
        // Arms for different variants exclude each other without mentioning the ones before
        if o.x.tag == NO_TAG() || f.ast.b.d[arm] != 0 { apart = false } else {
            for m in irange(seen, o.wk.n) { if o.wk.d[m] == o.x.tag { apart = false } }
            ints_push(o.wk, o.x.tag)
        }
        if f.ast.b.d[arm] != 0 { c = ob_second(f, o, c, f.ast.b.d[arm], true) }
        mut g = if apart { c } else { f_and(o.p, neg, c) }
        if i == count { g = neg }
        let k = ob_open(o)
        ob_way(o, k, c)
        let d = ob_def_in(o)
        let r = ob_expr(f, o, f.ast.c.d[arm])
        ob_def_out(o, d, g)
        ob_exit(o, j, g, r)
        ob_way(o, k, f_not(o.p, c))
        neg = f_and(o.p, neg, f_not(o.p, c))
        if i == count { o.x.dead = 1 }
    }
    o.wk.n = seen
    return j
}

fn ob_alias_place(o: Ob, v: int) -> int {
    if v == 0 { return 0 }
    if o.v.k.d[v] == VK_ALIAS() { return o.v.a.d[v] }
    return 0
}

// a ?? b
fn ob_orelse(mut f: Front, mut o: Ob, n: int) -> int {
    let x = ob_expr(f, o, f.ast.b.d[n])
    if o.x.dead != 0 { return 0 }
    if x == 0 { return ob_skip(f, o, n) }
    let good = ob_good(f, o.v.ty.d[x])
    if good < 0 { return ob_skip(f, o, n) }
    let c = ob_eq(o, ob_tag(f, o, x), t_int(o.p, good))
    let some = ob_part(f, o, x, ob_variant_at(f, o, o.v.ty.d[x], good))
    let j = ob_open(o)
    ob_way(o, j, c)
    ob_exit(o, j, c, ob_retype(f, o, some, ob_ty(f, o, n)))
    let not = f_not(o.p, c)
    ob_way(o, j, not)
    let d = ob_def_in(o)
    let y = ob_expr(f, o, f.ast.c.d[n])
    ob_def_out(o, d, not)
    ob_exit(o, j, not, y)
    return ob_close(f, o, j)
}

// The variant of an option or result that carries the wanted value
fn ob_good(f: Front, ty: int) -> int {
    if f.ty.kind.d[ty] != K_NOM() { return 0 - 1 }
    if f.ty.a.d[ty] == f.lang.d[LANG_OPTION()] { return 1 }
    if f.ty.a.d[ty] == f.lang.d[LANG_RESULT()] { return 0 }
    return 0 - 1
}

// The same value where another type of the same shape is wanted (a list as a run)
fn ob_retype(mut f: Front, mut o: Ob, v: int, ty: int) -> int {
    if v == 0 { return 0 }
    let have = o.v.ty.d[v]
    if have == ty { return v }
    let s = ob_shape(f, o, ty)
    if s != ob_shape(f, o, have) { return ob_fresh(o, ty, 0) }
    if s == SH_RUN() { return ob_cut(f, o, v, t_int(o.p, 0), ob_len(f, o, v), ty) }
    if s == SH_INT() { return ob_int(o, ob_term(f, o, v), ty) }
    return v
}

// e?: the good value, or the function returns what is bad
fn ob_try(mut f: Front, mut o: Ob, n: int) -> int {
    let x = ob_expr(f, o, f.ast.a.d[n])
    if o.x.dead != 0 { return 0 }
    let ty = ob_ty(f, o, n)
    if x == 0 { return ob_fresh(o, ty, 0) }
    let good = ob_good(f, o.v.ty.d[x])
    if good < 0 { return ob_fresh(o, ty, 0) }
    let c = ob_eq(o, ob_tag(f, o, x), t_int(o.p, good))
    let j = ob_open(o)
    ob_way(o, j, f_not(o.p, c))
    if o.x.dead == 0 {
        // What leaves is None, or an error whose content is only known when it is not converted
        let rt = o.x.rt
        mut r = ob_fresh(o, rt, 0)
        if ob_good(f, rt) == 1 { r = ob_variant(f, o, rt, 0) }
        if ob_good(f, rt) == 0 {
            r = ob_variant(f, o, rt, 1)
            let there = ob_variant_at(f, o, rt, 1)
            let here = ob_variant_at(f, o, o.v.ty.d[x], 1)
            // An error of another type is converted: From, or the type Error around it
            if good == 0 && ob_part_ty(f, o, rt, there) == ob_part_ty(f, o, o.v.ty.d[x], here) { ob_put(o, r, there, ob_part(f, o, x, here)) }
            // Without a value the part would count as one that does not matter, and a join would take the one of the other way
            else { ob_put(o, r, there, ob_fresh(o, ob_part_ty(f, o, rt, there), 0)) }
        }
        ob_leave_fn(f, o, n, r)
    }
    ob_way(o, j, c)
    return ob_retype(f, o, ob_part(f, o, x, ob_variant_at(f, o, o.v.ty.d[x], good)), ty)
}

// ---- patterns ------------------------------------------------------------------------------------------------------------------------------
fn ob_match_node(mut f: Front, mut o: Ob, p: int, e: int) -> int {
    let v = ob_expr(f, o, e)
    if o.x.dead != 0 { return f_true(o.p) }
    let pl = ob_alias_place(o, v)
    if pl != 0 { return ob_match(f, o, p, ob_load(f, o, pl), pl) }
    return ob_match(f, o, p, v, 0)
}

// The formula that says when pattern p fits v. Its names get their values whether it fits or not; pl: the place v was read from when the
// names are to be other names of its parts, 0 = they are values
fn ob_match(mut f: Front, mut o: Ob, p: int, v: int, pl: int) -> int {
    let k = f.ast.k.d[p]
    let rf = f.ast.rf.d[p]
    if k == P_WILD() { return f_true(o.p) }
    if k == P_BIND() {
        if rk(rf) == RK_LOCAL() {
            ob_set(o, ob_slot(f, o, rnum(rf)), if pl != 0 { ob_alias(o, pl) } else { v })
            if f.ast.b.d[p] != 0 { return ob_match(f, o, f.ast.b.d[p], v, pl) }
            return f_true(o.p)
        }
        if v == 0 { return ob_maybe(o) }
        if rk(rf) == RK_VARIANT() { return ob_is_tag(f, o, v, rnum(rf)) }
        return ob_compare(f, o, OP_EQ(), v, ob_const_value(f, o, rnum(rf), o.v.ty.d[v], 0))
    }
    if k == P_OR() { return ob_match_or(f, o, p, v, pl) }
    if k == P_TUPLE() {
        mut r = f_true(o.p)
        let list = f.ast.a.d[p]
        for i in irange(0, list_len(f.ast, list)) { r = f_and(o.p, r, ob_match(f, o, list_at(f.ast, list, i), ob_part(f, o, v, i), ob_part_place(f, o, v, pl, i))) }
        o.x.tag = NO_TAG()
        return r
    }
    if k == P_CTOR() { return ob_match_ctor(f, o, p, v, pl) }
    if k == P_RUN() { return ob_match_run(f, o, p, v, pl) }
    if v == 0 { return ob_maybe(o) }
    if k == P_LIT() {
        let e = f.ast.a.d[p]
        if f.ast.k.d[e] == N_NONE() { return ob_is_tag(f, o, v, 0) }
        let w = ob_expr(f, o, e)
        if ob_shape(f, o, o.v.ty.d[v]) == SH_INT() && w != 0 {
            let t = ob_term(f, o, w)
            if ob_is_num(o, t) { o.x.tag = ob_num(o, t) }
        }
        return ob_compare(f, o, OP_EQ(), v, w)
    }
    if k == P_RANGE() {
        if ob_shape(f, o, o.v.ty.d[v]) != SH_INT() { return ob_maybe(o) }
        let x = ob_term(f, o, v)
        mut q = f_true(o.p)
        if f.ast.a.d[p] != 0 { q = f_le(o.p, ob_term(f, o, ob_expr(f, o, f.ast.a.d[p])), x) }
        if f.ast.b.d[p] != 0 {
            let to = ob_term(f, o, ob_expr(f, o, f.ast.b.d[p]))
            q = f_and(o.p, q, if f.ast.c.d[p] == 1 { f_le(o.p, x, to) } else { f_lt(o.p, x, to) })
        }
        return q
    }
    return ob_maybe(o)
}

fn ob_is_tag(mut f: Front, mut o: Ob, v: int, i: int) -> int {
    o.x.tag = i
    return ob_eq(o, ob_tag(f, o, v), t_int(o.p, i))
}

fn ob_part_place(mut f: Front, mut o: Ob, v: int, pl: int, k: int) -> int {
    if pl == 0 || v == 0 { return 0 }
    return ob_place(o, PL_PART(), pl, k, 0, ob_part_ty(f, o, o.v.ty.d[v], k))
}

fn ob_match_ctor(mut f: Front, mut o: Ob, p: int, v: int, pl: int) -> int {
    let rf = f.ast.rf.d[p]
    let list = f.ast.b.d[p]
    mut r = f_true(o.p)
    mut from = 0
    if v == 0 { r = ob_maybe(o) } else {
        if rk(rf) == RK_VARIANT() {
            r = ob_is_tag(f, o, v, rnum(rf))
            from = ob_variant_at(f, o, o.v.ty.d[v], rnum(rf))
        }
    }
    let tag = if v != 0 && rk(rf) == RK_VARIANT() { rnum(rf) } else { NO_TAG() }
    mut whole = true
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        if rk(f.ast.rf.d[a]) == RK_FIELD() {
            let k = from + rnum(f.ast.rf.d[a])
            let c = ob_match(f, o, f.ast.a.d[a], ob_part(f, o, v, k), ob_part_place(f, o, v, pl, k))
            if c != f_true(o.p) { whole = false }
            r = f_and(o.p, r, c)
        }
    }
    o.x.tag = if whole { tag } else { NO_TAG() }
    return r
}

// [a, b, .., z]
fn ob_match_run(mut f: Front, mut o: Ob, p: int, v: int, pl: int) -> int {
    o.x.tag = NO_TAG()
    if v == 0 { return ob_maybe(o) }
    let front = f.ast.a.d[p]
    let back = f.ast.b.d[p]
    let nf = list_len(f.ast, front)
    let nb = list_len(f.ast, back)
    let n = ob_len(f, o, v)
    let need = t_int(o.p, nf + nb)
    let e = ob_elem(f, o, o.v.ty.d[v])
    mut r = if f.ast.c.d[p] == 1 { f_ge(o.p, n, need) } else { ob_eq(o, n, need) }
    for i in irange(0, nf + nb) {
        let at = if i < nf { t_int(o.p, i) } else { t_sub(o.p, n, t_int(o.p, nf + nb - i)) }
        let q = if i < nf { list_at(f.ast, front, i) } else { list_at(f.ast, back, i - nf) }
        let here = if pl != 0 { ob_place(o, PL_AT(), pl, at, 0, e) } else { 0 }
        r = f_and(o.p, r, ob_match(f, o, q, ob_at(f, o, v, at), here))
    }
    o.x.tag = NO_TAG()
    if f.ast.d.d[p] != 0 && rk(f.ast.rf.d[p]) == RK_LOCAL() {
        let from = t_int(o.p, nf)
        let size = t_sub(o.p, n, need)
        let ty = ob_sub(f, o, f.lo.ty.d[rnum(f.ast.rf.d[p])])
        let mid = if pl != 0 { ob_alias(o, ob_place(o, PL_CUT(), pl, from, size, ty)) } else { ob_cut(f, o, v, from, size, ty) }
        ob_set(o, ob_slot(f, o, rnum(f.ast.rf.d[p])), mid)
    }
    return r
}

fn ob_match_or(mut f: Front, mut o: Ob, p: int, v: int, pl: int) -> int {
    let list = f.ast.a.d[p]
    let mark = o.jn.n
    let base = o.wk.n
    mut r = f_false(o.p)
    // Of each alternative: its condition, how many names, name and value
    for i in irange(0, list_len(f.ast, list)) {
        let c = ob_match(f, o, list_at(f.ast, list, i), v, pl)
        r = f_or(o.p, r, c)
        if o.jn.n > mark {
            for m in irange(0, (o.jn.n - mark) / 2) {
                ints_push(o.wk, o.jn.d[mark + 2 * m])
                ints_push(o.wk, o.cur.d[o.jn.d[mark + 2 * m]])
            }
            ints_push(o.wk, (o.jn.n - mark) / 2)
            ints_push(o.wk, c)
            ob_undo(o, mark)
        }
    }
    o.x.tag = NO_TAG()
    // From the last alternative to the first
    while o.wk.n > base {
        let cond = o.wk.d[o.wk.n - 1]
        let names = o.wk.d[o.wk.n - 2]
        o.wk.n -= 2 + 2 * names
        for q in irange(0, names) {
            let slot = o.wk.d[o.wk.n + 2 * q]
            let x = o.wk.d[o.wk.n + 2 * q + 1]
            // Two places behind one name: the walk forgets which, so the whole subject is unknown from here on
            if pl != 0 && x != 0 && x != o.cur.d[slot] { ob_renew_place(f, o, pl) }
            ob_set(o, slot, ob_pick_name(f, o, cond, x, o.cur.d[slot]))
        }
    }
    return r
}

fn ob_pick_name(mut f: Front, mut o: Ob, c: int, x: int, y: int) -> int {
    if x == 0 { return y }
    if y == 0 { return x }
    return ob_pick(f, o, c, x, y)
}

// ---- places and parts ----------------------------------------------------------------------------------------------------------------------
fn ob_field(mut f: Front, mut o: Ob, n: int) -> int {
    let rf = f.ast.rf.d[n]
    if rk(rf) != RK_FIELD() && f.ast.k.d[n] == N_FIELD() { return ob_name_value(f, o, n) }
    let k = if f.ast.k.d[n] == N_TUPAT() && rk(rf) != RK_FIELD() { f.ast.b.d[n] } else { rnum(rf) }
    let x = ob_expr(f, o, f.ast.a.d[n])
    if o.x.dead != 0 { return 0 }
    return ob_field_of(f, o, x, k, ob_ty(f, o, n))
}

// Field k of x. Lists and growing texts are runs here: their fields are an address, a length and a capacity
fn ob_field_of(mut f: Front, mut o: Ob, x: int, k: int, ty: int) -> int {
    if x == 0 { return ob_fresh(o, ty, 0) }
    if ob_shape(f, o, o.v.ty.d[x]) != SH_RUN() { return ob_part(f, o, x, k) }
    if k == 0 { return ob_val(o, VK_PTR(), x, 0, 0, ty) }
    if k == 1 { return ob_int(o, ob_len(f, o, x), ty) }
    let cap = ob_fresh(o, ty, 0)
    if o.x.nq == 0 && ty == TY_INT() { ob_fact(o, f_ge(o.p, ob_term(f, o, cap), ob_len(f, o, x))) }
    return cap
}

fn ob_in_range(mut o: Ob, i: int, n: int) -> int {
    let upper = f_lt(o.p, i, n)
    let l = pv_low(o.p, i)
    if l != 0 { if f_le(o.p, t_int(o.p, 0), l) == f_true(o.p) { return upper } }
    return f_and(o.p, f_le(o.p, t_int(o.p, 0), i), upper)
}

// The position an index names; ^k counts from the end
fn ob_position(mut f: Front, mut o: Ob, i: int, n: int) -> int {
    if f.ast.k.d[i] == N_FROMEND() { return t_sub(o.p, n, ob_term(f, o, ob_early(f, o, f.ast.a.d[i]))) }
    return ob_term(f, o, ob_early(f, o, i))
}

// The value of an index that was perhaps computed before (ob_before)
fn ob_early(mut f: Front, mut o: Ob, n: int) -> int {
    mut i = o.pre.n - 2
    while i >= 0 {
        if o.pre.d[i] == n { return o.pre.d[i + 1] }
        i -= 2
    }
    return ob_expr(f, o, n)
}

fn ob_index(mut f: Front, mut o: Ob, n: int) -> int {
    if f.ast.rf.d[n] != 0 { return ob_index_call(f, o, n) }
    // xs[shrink(mut xs)]: the expressions inside of the brackets come first, then the place is looked up
    let early = o.pre.n
    if ob_index_changes(f, o, n) { ob_before(f, o, n) }
    let v = ob_index_at(f, o, n)
    o.pre.n = early
    return v
}
// Does an index inside of the place n change something?
fn ob_index_changes(f: Front, mut o: Ob, n: int) -> bool {
    mut x = n
    while true {
        let k = f.ast.k.d[x]
        if k == N_INDEX() && f.ast.rf.d[x] == 0 {
            let from = o.wk.n
            let list = f.ast.b.d[x]
            for i in irange(0, list_len(f.ast, list)) { ints_push(o.wk, list_at(f.ast, list, i)) }
            mut left = 300
            while o.wk.n > from {
                o.wk.n -= 1
                left -= 1
                let y = o.wk.d[o.wk.n]
                let j = f.ast.k.d[y]
                if left < 0 || j == N_CALL() || j == N_ASSIGN() || j == N_MUT() || j == N_BLOCK() { o.wk.n = from ; return ob_index_place(f, n) }
                kids(f.ast, o.wk, y)
            }
        } else { if k != N_FIELD() && k != N_TUPAT() { return false } }
        x = f.ast.a.d[x]
    }
    return false
}
// Is n a variable with fields and indices behind it? What a call gives is there before its index
fn ob_index_place(f: Front, n: int) -> bool {
    mut x = n
    while f.ast.k.d[x] == N_FIELD() || f.ast.k.d[x] == N_TUPAT() || (f.ast.k.d[x] == N_INDEX() && f.ast.rf.d[x] == 0) { x = f.ast.a.d[x] }
    return f.ast.k.d[x] == N_NAME()
}
fn ob_index_at(mut f: Front, mut o: Ob, n: int) -> int {
    let r = ob_expr(f, o, f.ast.a.d[n])
    let list = f.ast.b.d[n]
    if o.x.dead != 0 { return 0 }
    if list_len(f.ast, list) != 1 || r == 0 { return ob_skip(f, o, n) }
    if ob_shape(f, o, o.v.ty.d[r]) != SH_RUN() { return ob_skip(f, o, n) }
    let i = list_at(f.ast, list, 0)
    if f.ast.k.d[i] == N_RANGE() {
        let ty = ob_ty(f, o, n)
        ob_bounds(f, o, n, i, r, ty)
        if o.x.dead != 0 { return 0 }
        return ob_cut(f, o, r, o.x.lo, o.x.hi, ty)
    }
    let size = ob_len(f, o, r)
    let t = ob_position(f, o, i, size)
    if o.x.dead != 0 { return 0 }
    ob_say(o, VW_INDEX(), 0, t)
    ob_say(o, VW_LENGTH(), 0, size)
    ob_goal(f, o, n, GO_INDEX(), ob_in_range(o, t, size))
    pr_note(o, n, t, 0)
    return ob_at(f, o, r, t)
}

// The limits of the part r[a..b]: first element in o.x.lo, number of elements in o.x.hi
fn ob_bounds(mut f: Front, mut o: Ob, n: int, i: int, r: int, ty: int) {
    let size = ob_len(f, o, r)
    let zero = t_int(o.p, 0)
    let a = f.ast.a.d[i]
    let b = f.ast.b.d[i]
    let from = if a == 0 { zero } else { ob_position(f, o, a, size) }
    mut to = if b == 0 { size } else { ob_position(f, o, b, size) }
    if o.x.dead != 0 { return }
    if f.ast.c.d[i] == 1 { to = t_add(o.p, to, t_int(o.p, 1)) }
    mut x = f_true(o.p)
    if a != 0 { x = f_and(o.p, f_le(o.p, zero, from), f_le(o.p, from, to)) } else { if b != 0 { x = f_le(o.p, zero, to) } }
    if b != 0 { x = f_and(o.p, x, f_le(o.p, to, size)) }
    ob_say(o, VW_FROM(), 0, from)
    if b != 0 { ob_say(o, VW_TO(), 0, to) }
    ob_say(o, VW_LENGTH(), 0, size)
    ob_goal(f, o, n, GO_SLICE(), x)
    pr_note(o, n, from, to)
    if ob_is_text(f, ty) {
        let c = f_and(o.p, ob_between(f, o, r, from, size), ob_between(f, o, r, to, size))
        ob_goal(f, o, n, GO_CUT(), c)
    }
    o.x.lo = from
    o.x.hi = t_sub(o.p, to, from)
}

fn ob_is_text(f: Front, ty: int) -> bool { return ty == TY_STR() || (f.ty.kind.d[ty] == K_NOM() && f.ty.a.d[ty] == f.lang.d[LANG_STRING()]) }

// Does a character begin at byte i? Bytes 128..191 continue one
fn ob_between(mut f: Front, mut o: Ob, r: int, i: int, size: int) -> int {
    if i == t_int(o.p, 0) || i == size { return f_true(o.p) }
    let b = ob_term(f, o, ob_at(f, o, r, i))
    let inside = f_and(o.p, f_le(o.p, t_int(o.p, 128), b), f_le(o.p, b, t_int(o.p, 191)))
    return f_or(o.p, f_or(o.p, ob_eq(o, i, t_int(o.p, 0)), ob_eq(o, i, size)), f_not(o.p, inside))
}

// Computes the indices of a place before the value that goes there
fn ob_before(mut f: Front, mut o: Ob, n: int) {
    let k = f.ast.k.d[n]
    if k == N_FIELD() || k == N_TUPAT() || k == N_MUT() { ob_before(f, o, f.ast.a.d[n]) ; return }
    if k == N_CALL() && (rk(f.ast.rf.d[n]) == RK_DECL() || rk(f.ast.rf.d[n]) == RK_METHOD()) {
        if rk(f.ast.rf.d[n]) == RK_METHOD() { ob_before(f, o, ob_before_dot(f, n)) }
        for q in irange(0, list_len(f.ast, f.ast.b.d[n])) {
            let e = f.ast.a.d[list_at(f.ast, f.ast.b.d[n], q)]
            if f.ast.k.d[e] == N_MUT() { ob_before(f, o, e) } else { ob_before_one(f, o, e) }
        }
        return
    }
    if k != N_INDEX() || f.ast.rf.d[n] != 0 { return }
    ob_before(f, o, f.ast.a.d[n])
    let list = f.ast.b.d[n]
    for j in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, j)
        if f.ast.k.d[x] == N_RANGE() {
            ob_before_one(f, o, f.ast.a.d[x])
            ob_before_one(f, o, f.ast.b.d[x])
        } else { ob_before_one(f, o, x) }
    }
}

fn ob_before_one(mut f: Front, mut o: Ob, n: int) {
    if n == 0 { return }
    let x = if f.ast.k.d[n] == N_FROMEND() { f.ast.a.d[n] } else { n }
    let v = ob_expr(f, o, x)
    ints_push(o.pre, x)
    ints_push(o.pre, v)
}

// The place that n names
fn ob_where(mut f: Front, mut o: Ob, n: int) -> int {
    if o.x.dead != 0 { return 0 }
    let pl = ob_where_raw(f, o, n)
    if f.ast.cv.d[n] == 0 { return pl }
    return ob_seen_place(f, o, n, pl)
}

// A place after a conversion: a list as an exclusive run is all of its elements
fn ob_seen_place(mut f: Front, mut o: Ob, n: int, pl: int) -> int {
    let ty = ob_sub(f, o, f.ast.cv.d[n] >> 32)
    let whole = ob_load(f, o, pl)
    if (f.ast.cv.d[n] & 255) == CV_FREEZE() && whole != 0 && ob_shape(f, o, ty) == SH_RUN() {
        return ob_place(o, PL_CUT(), pl, t_int(o.p, 0), ob_len(f, o, whole), ty)
    }
    return ob_place(o, PL_TEMP(), 0, ob_seen(f, o, n, whole), 0, ty)
}

fn ob_where_raw(mut f: Front, mut o: Ob, n: int) -> int {
    let k = f.ast.k.d[n]
    let rf = f.ast.rf.d[n]
    let ty = ob_ty(f, o, n)
    if k == N_NAME() && rk(rf) == RK_LOCAL() { return ob_var_place(o, ob_slot(f, o, rnum(rf)), ty) }
    if k == N_MUT() { return ob_where(f, o, f.ast.a.d[n]) }
    if (k == N_FIELD() && rk(rf) == RK_FIELD()) || k == N_TUPAT() {
        let up = ob_where(f, o, f.ast.a.d[n])
        if o.x.dead != 0 { return 0 }
        let i = if rk(rf) == RK_FIELD() { rnum(rf) } else { f.ast.b.d[n] }
        if ob_shape(f, o, o.pl.ty.d[up]) == SH_RUN() {
            if i == 1 { return ob_place(o, PL_LEN(), up, 0, 0, ty) }
            return ob_place(o, PL_TEMP(), 0, ob_field_of(f, o, ob_load(f, o, up), i, ty), 0, ty)
        }
        return ob_place(o, PL_PART(), up, i, 0, ty)
    }
    if k == N_INDEX() && rf == 0 && list_len(f.ast, f.ast.b.d[n]) == 1 {
        let whole = ob_where(f, o, f.ast.a.d[n])
        if o.x.dead != 0 { return 0 }
        let r = ob_load(f, o, whole)
        if r != 0 { if ob_shape(f, o, o.v.ty.d[r]) == SH_RUN() {
            let x = list_at(f.ast, f.ast.b.d[n], 0)
            if f.ast.k.d[x] == N_RANGE() {
                ob_bounds(f, o, n, x, r, ty)
                return ob_place(o, PL_CUT(), whole, o.x.lo, o.x.hi, ty)
            }
            let size = ob_len(f, o, r)
            let t = ob_position(f, o, x, size)
            if o.x.dead != 0 { return 0 }
            ob_say(o, VW_INDEX(), 0, t)
            ob_say(o, VW_LENGTH(), 0, size)
            ob_goal(f, o, n, GO_INDEX(), ob_in_range(o, t, size))
            pr_note(o, n, t, 0)
            return ob_place(o, PL_AT(), whole, t, 0, ty)
        } }
    }
    // No variable: a value that disappears afterwards, or a place somewhere inside of something the walk cannot follow
    let v = ob_raw(f, o, n)
    let pl = ob_alias_place(o, v)
    if pl != 0 { return pl }
    return ob_place(o, PL_TEMP(), 0, v, 0, ty)
}
