// Statements, blocks, branches, loops.

// Record of an open loop in c.loops; c.loopnow is its start + 1, 0 = no loop
fn LP_LABEL() -> int { return 0 }
fn LP_VALUE() -> int { return 1 }     // 1 = `loop`, which may have a value
fn LP_FLOW() -> int { return 2 }      // joined state of all exits
fn LP_TY() -> int { return 3 }        // type of the values of break, 0 = none so far
fn LP_WANT() -> int { return 4 }
fn LP_WK() -> int { return 5 }
fn LP_WA() -> int { return 6 }
fn LP_BREAKS() -> int { return 7 }
fn LP_UP() -> int { return 8 }        // loopnow outside
fn LP_CLO() -> int { return 9 }       // closure the loop stands in
fn LP_SEQ() -> int { return 10 }      // uses: number and length of the log at the beginning
fn LP_LOG() -> int { return 11 }
fn LP_NODE() -> int { return 12 }
fn LP_PAR() -> int { return 13 }      // 1 = its rounds run at the same time
fn LP_SIZE() -> int { return 14 }

fn check_stmt(mut f: Front, mut c: Check, n: int) -> int {
    let k = f.ast.k.d[n]
    let from = f.ty.vto.n
    let waits = c.wait.n
    if k == N_LET() { st_let(f, c, n) } else {
        if k == N_ASSIGN() { st_assign(f, c, n) } else {
            if k == N_DO() { st_do(f, c, n) } else { st_other(f, c, n, k) }
        }
    }
    statement_ends(f, c, from, waits)
    mut t = TY_UNIT()
    if c.fl.dead != 0 { t = TY_NEVER() }
    // A `for` keeps the type of its elements
    if k != N_FOR() { f.ast.ty.d[n] = t }
    return t
}

fn st_other(mut f: Front, mut c: Check, n: int, k: int) {
    if k == N_RETURN() { st_return(f, c, n) ; return }
    if k == N_FOR() { st_for(f, c, n) ; return }
    if k == N_WHILE() { st_while(f, c, n) ; return }
    if k == N_BREAK() { st_break(f, c, n) ; return }
    if k == N_CONTINUE() { st_continue(f, c, n) ; return }
    if k == N_ASSERT() { st_assert(f, c, n) ; return }
    if k == N_DEFER() { st_defer(f, c, n) ; return }
    if k == N_TLET() { st_tensor(f, c, n) ; return }
    // An expression that stands where a statement is expected
    if k > 0 && k <= N_ERROR() {
        c.unused = n
        let t = check_hint(f, c, n, 0)
        drop_value(f, c, n, t)
    }
}

fn st_do(mut f: Front, mut c: Check, n: int) {
    let x = f.ast.a.d[n]
    c.unused = x
    let t = check_hint(f, c, x, 0)
    drop_value(f, c, x, t)
}

// A type may qualify a static member but has no runtime value to
// discard or bind. Avoid suggesting another invalid binding as a fix.
fn bare_type(mut f: Front, n: int, t: int) -> bool {
    if f.ty.kind.d[ty_head(f.ty, t)] != K_META() || rk(f.ast.rf.d[n]) != RK_TYPE() { return false }
    err_at(f, 327, n)
    say(f, "a type name alone does not give a value")
    return true
}

// The value of n (type t) is not used by anybody
fn drop_value(mut f: Front, mut c: Check, n: int, t: int) {
    if t == TY_UNIT() || t == TY_NEVER() || t == TY_ERR() { return }
    let h = ty_head(f.ty, t)
    if bare_type(f, n, t) { return }
    if is_res(f, h) { msg_unused_result(f, c, n, h) ; return }
    let k = f.ast.k.d[n]
    // Whether a call does something besides its result is known when all bodies have been read
    if k == N_CALL() { span_push(f, c, n, true) ; return }
    if k == N_BIN() || k == N_CHAIN() || k == N_IS() {
        if k == N_BIN() && f.ast.a.d[n] >= OP_LAND() { return }
        msg_unused_value(f, c, n)
    }
}

// Record of DROP_SIZE() for the expression n that was just read: node, declaration, the edges and the local names that lie in it
fn span_push(f: Front, mut c: Check, n: int, drop: bool) {
    let at = f.ast.at.d[n]
    mut e = c.us.edges.n
    while e > 0 {
        let x = c.us.edges.d[max2(e - 2, 0)]
        if c.us.edges.d[max2(e - 4, 0)] != c.d || (x > 0 && f.ast.at.d[x] < at) { break }
        e -= EDGE_SIZE()
    }
    mut q = f.lo.name.n
    while q > c.lo0 { if f.ast.at.d[f.lo.node.d[q - 1]] < at { break } ; q -= 1 }
    if drop {
        ints_push(c.us.drops, n)
        ints_push(c.us.drops, c.d)
        ints_push(c.us.drops, e)
        ints_push(c.us.drops, c.us.edges.n)
        ints_push(c.us.drops, q)
        ints_push(c.us.drops, f.lo.name.n)
        return
    }
    ints_push(c.us.holds, n)
    ints_push(c.us.holds, c.d)
    ints_push(c.us.holds, e)
    ints_push(c.us.holds, c.us.edges.n)
    ints_push(c.us.holds, q)
    ints_push(c.us.holds, f.lo.name.n)
}

fn st_defer(mut f: Front, mut c: Check, n: int) {
    let x = f.ast.a.d[n]
    let dead = c.fl.dead
    let open = reach_open(c)
    reach_join(c, open)
    c.unused = x
    let t = check_hint(f, c, x, 0)
    drop_value(f, c, x, t)
    reach_back(c, open)
    c.fl.snap.n = open
    c.fl.dead = dead
}

fn st_assert(mut f: Front, mut c: Check, n: int) {
    let mark = scope_in(c)
    olds_allow(f, f.ast.a.d[n])
    c.us.claim = 1 + b2i(f.ast.c.d[n] == 1)
    check_cond(f, c, f.ast.a.d[n])
    c.us.claim = 0
    // Names bound by the condition of an assertion stay visible: `assert let` is not a form of the language
    if f.ast.b.d[n] != 0 {
        let dead = c.fl.dead
        check_to(f, c, f.ast.b.d[n], TY_STR(), WHY_TEXT(), n)
        c.fl.dead = dead
    }
    scope_out(f, c, mark)
    if f.ast.k.d[f.ast.a.d[n]] == N_BOOL() && f.ast.a.d[f.ast.a.d[n]] == 0 { c.fl.dead = 1 }
}

// ---- let ------------------------------------------------------------------------------------------------
fn st_let(mut f: Front, mut c: Check, n: int) {
    let p = f.ast.a.d[n]
    let y = f.ast.b.d[n]
    mut v = f.ast.c.d[n]
    let other = f.ast.d.d[n]
    mut want = 0
    if v != 0 { empty_map(f, v) ; serve_meant(f, c, v) }
    if y != 0 { want = ck_type(f, c, y) }
    if v == 0 { let_later(f, c, n, p, want) ; return }
    if want == 0 && f.ast.k.d[p] == P_BIND() && f.ast.b.d[p] == 0 && other == 0 { if closure_waits(f, v) { closure_later(f, c, p, v) ; c.us.value.d[f.lo.name.n - 1 - c.lo0] = n ; alive_begin(f, c, n) ; return } }
    mut t = 0
    if want != 0 {
        t = check_to(f, c, v, want, WHY_TYPE(), y)
        if t == TY_ERR() || t == TY_NEVER() { t = want }
    } else {
        if other == 0 && f.ast.k.d[p] == P_BIND() && f.ast.c.d[p] != 0 { c.us.grow = v }
        t = check_hint(f, c, v, 0)
        c.us.grow = 0
        if other == 0 { t = chain_named(f, c, n, p, v, t, first_node(f, v)) ; v = f.ast.c.d[n] }
        if bare_type(f, v, t) { t = TY_ERR() }
        t = let_type(f, c, p, v, t)
        if f.ast.k.d[v] == N_INT() && f.ast.k.d[p] == P_BIND() { number_large(f, p, v, t) }
    }
    if f.ast.k.d[p] == P_BIND() && f.ast.d.d[p] == 2 && t != TY_ERR() {
        if !is_nom(f, ty_head(f.ty, t), f.lang.d[LANG_CHANNEL()]) {
            err_at(f, 308, v)
            say(f, "a select receive needs a Channel")
            t = TY_ERR()
        }
    }
    if other != 0 { let_else(f, c, n, p, other, t) }
    c.patmu = 0
    if f.ast.k.d[v] == N_MUT() {
        c.patmu = 1
        let h = ty_head(f.ty, t)
        if f.ty.kind.d[h] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[h]) }
    }
    let from = f.lo.name.n
    let sure = check_pattern(f, c, p, t, v)
    c.patmu = 0
    if other == 0 && !sure { msg_refutable(f, c, n, p, t) }
    if other != 0 && sure { note_sure(f, c, p) }
    locals_from(f, c, from, n)
    if want == 0 && f.ast.k.d[p] == P_BIND() && f.lo.name.n == from + 1 { number_named(f, c, p, v, from) }
    if f.ast.k.d[p] == P_BIND() && f.lo.name.n > from { if f.ast.c.d[p] != 0 && is_part(f, v) { c.us.copyof.d[from - c.lo0] = n } }
}

// The first node of the expression v: all of them lie between it and v
fn first_node(f: Front, v: int) -> int {
    let at = f.ast.at.d[v]
    mut x = v
    while x > 1 && f.ast.at.d[x - 1] >= at { x -= 1 }
    return x
}

// The variables from number `from` on are made by statement s
fn locals_from(f: Front, mut c: Check, from: int, s: int) {
    let k = f.ast.k.d[s]
    let of = if k == N_LETCOND() { f.ast.b.d[s] } else if k == N_MATCH() { f.ast.a.d[s] } else { 0 }
    if k == N_LET() { alive_begin(f, c, s) }
    for v in irange(from, f.lo.name.n) {
        c.us.value.d[v - c.lo0] = s
        // Rule C: `Some(mut l)` is a copy of what the value holds, unless the value itself stands behind `mut`
        let p = f.lo.node.d[v]
        if of != 0 && p != 0 { if f.ast.k.d[of] != N_MUT() && f.ast.k.d[p] == P_BIND() && f.ast.c.d[p] != 0 { c.us.copyof.d[v - c.lo0] = s } }
    }
}

// Is n an element or a field of something?
fn is_part(f: Front, n: int) -> bool {
    let k = f.ast.k.d[n]
    if k == N_INDEX() || k == N_TUPAT() { return true }
    return k == N_FIELD() && rk(f.ast.rf.d[n]) == RK_FIELD()
}

// The type of a variable that begins with the value v of type t
fn let_type(mut f: Front, mut c: Check, p: int, v: int, t: int) -> int {
    let h = ty_head(f.ty, t)
    if h == TY_UNIT() { note_unit(f, c, p, v) ; return h }
    let k = f.ast.k.d[v]
    if f.ty.kind.d[h] == K_MRUN() && f.ast.c.d[p] == 0 && k != N_CALL() && k != N_MUT() && k != N_TRY() {
        // let r = xs only looks at the run
        let seen = ty_run(f.ty, f.ty.a.d[h])
        cv_set(f, c, v, CV_FREEZE(), seen)
        return seen
    }
    if f.ast.k.d[p] == P_TUPLE() && k == N_TUPLE() && f.ty.kind.d[h] == K_TUPLE() {
        // mut (a, b) = ([], ""): each name is a variable of its own
        let ps = f.ast.a.d[p]
        let vs = f.ast.a.d[v]
        let count = list_len(f.ast, vs)
        if list_len(f.ast, ps) != count || tl_len(f.ty, f.ty.a.d[h]) != count { return t }
        let base = f.ix.stk.n
        for i in irange(0, count) {
            let one = let_type(f, c, list_at(f.ast, ps, i), list_at(f.ast, vs, i), tl_at(f.ty, f.ty.a.d[h], i))
            ints_push(f.ix.stk, one)
        }
        return typed(f, c, v, ty_make(f.ty, K_TUPLE(), stk_list(f, base), 0))
    }
    if f.ast.k.d[p] != P_BIND() || f.ast.c.d[p] == 0 { return t }
    // mut xs = [1, 2, 3] grows, mut s = name grows. Whether memory is taken for it is decided when all changes are known
    if f.ty.kind.d[h] == K_ARR() || f.ty.kind.d[h] == K_RUN() || (f.ty.kind.d[h] == K_MRUN() && k != N_MUT()) {
        let list = nom1(f, LANG_LIST(), f.ty.a.d[h])
        cv_set(f, c, v, CV_GROW(), list)
        return list
    }
    if h == TY_STR() {
        let text = ty_make(f.ty, K_NOM(), f.lang.d[LANG_STRING()], 0)
        cv_set(f, c, v, CV_GROW(), text)
        return text
    }
    return t
}

// let x: T  without a value
fn let_later(mut f: Front, mut c: Check, n: int, p: int, want: int) {
    if f.ast.k.d[p] != P_BIND() || f.ast.b.d[p] != 0 {
        let d = err(f, 343, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "a pattern needs a value to take apart")
        fix(f, d, f.ast.to.d[n], f.ast.to.d[n], 0)
        say(f, " = ")
        if want != 0 { check_pattern(f, c, p, want, 0) } else { check_pattern(f, c, p, TY_ERR(), 0) }
        return
    }
    mut t = want
    if t == 0 { t = fresh(f, VC_ANY(), p) }
    let v = f.lo.name.n
    check_pattern(f, c, p, t, 0)
    if f.lo.name.n == v { return }
    locals_from(f, c, v, n)
    ints_push(c.fl.una, v)
    ints_push(c.fl.una, 1)
    ints_push(c.fl.una, 0)
}

// let p = v else { ... }: the block has to leave
fn let_else(mut f: Front, mut c: Check, n: int, p: int, other: int, t: int) {
    let open = reach_open(c)
    reach_join(c, open)
    c.unused = other
    check_hint(f, c, other, 0)
    if c.fl.dead == 0 {
        let d = err(f, 344, f.ast.at.d[other], f.ast.to.d[other])
        say(f, "the block of `let ... else` must leave: behind it the names of the pattern would have no value")
        why(f, d, f.ast.at.d[p])
        say(f, "when the pattern does not match, there is nothing to put into them")
        fix(f, d, f.ast.to.d[other] - 1, f.ast.to.d[other] - 1, 0)
        say(f, "return ")
    }
    reach_close(c, open)
}

// ---- blocks ---------------------------------------------------------------------------------------------
fn ck_block(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let wk = c.wk
    let wa = c.wa
    mut drop = c.unused == n
    if wk != 0 && want == TY_UNIT() { drop = true }
    let mark = scope_in(c)
    let outer = c.us.block
    c.us.block = n
    let una = c.fl.una.n
    let list = f.ast.a.d[n]
    let count = list_len(f.ast, list)
    mut told = c.fl.dead != 0
    for i in irange(0, count) {
        let s = list_at(f.ast, list, i)
        if c.fl.dead != 0 && !told {
            told = true
            note_unreachable(f, c, s)
        }
        check_stmt(f, c, s)
    }
    let last = f.ast.b.d[n]
    mut t = TY_UNIT()
    if last != 0 {
        if c.fl.dead != 0 && !told { note_unreachable(f, c, last) }
        if drop {
            c.unused = last
            t = check_hint(f, c, last, 0)
            drop_tail(f, c, n, last, t, wk)
            t = TY_UNIT()
        } else {
            t = block_tail(f, c, last, want, wk, wa)
        }
    }
    if c.fl.dead != 0 { t = TY_NEVER() }
    c.us.block = outer
    scope_out(f, c, mark)
    c.fl.una.n = una
    return typed(f, c, n, t)
}

// The last expression of a block whose value is used
fn block_tail(mut f: Front, mut c: Check, last: int, want: int, wk: int, wa: int) -> int {
    if wk == 0 { return check_hint(f, c, last, want) }
    let w = ty_head(f.ty, want)
    if !is_res(f, w) { return check_to(f, c, last, want, wk, wa) }
    if nom_arg(f, w, 0) != TY_UNIT() { return check_to(f, c, last, want, wk, wa) }
    // () ! E: whatever value the last expression has, it is dropped, unless it can fail itself
    c.wk = wk
    c.wa = wa
    let t = ty_head(f.ty, check_expr(f, c, last, want))
    if t == TY_UNIT() || t == TY_NEVER() || t == TY_ERR() || is_res(f, t) { return convert(f, c, last, t, want, wk, wa) }
    drop_value(f, c, last, t)
    return TY_UNIT()
}

fn ck_inner_block(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let b = f.ast.a.d[n]
    if c.unused == n { c.unused = b }
    return typed(f, c, n, check_expr(f, c, b, want))
}

// ---- conditions --------------------------------------------------------------------------------------------
// Names bound by `let` parts are visible in the parts behind them and in the block; the caller has opened the scope
fn check_cond(mut f: Front, mut c: Check, n: int) {
    let base = c.work.n
    mut x = n
    while f.ast.k.d[x] == N_BIN() && f.ast.a.d[x] == OP_LAND() {
        ints_push(c.work, x)
        x = f.ast.b.d[x]
    }
    cond_part(f, c, x)
    while c.work.n > base {
        c.work.n -= 1
        let up = c.work.d[c.work.n]
        cond_part(f, c, f.ast.c.d[up])
        f.ast.ty.d[up] = TY_BOOL()
    }
}

fn cond_part(mut f: Front, mut c: Check, n: int) {
    if f.ast.k.d[n] != N_LETCOND() {
        check_to(f, c, n, TY_BOOL(), WHY_COND(), 0)
        return
    }
    let p = f.ast.a.d[n]
    let x = f.ast.b.d[n]
    let dead = c.fl.dead
    mut t = check_hint(f, c, x, 0)
    c.patmu = 0
    if f.ast.k.d[x] == N_MUT() {
        c.patmu = 1
        let h = ty_head(f.ty, t)
        if f.ty.kind.d[h] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[h]) }
    }
    let from = f.lo.name.n
    if check_pattern(f, c, p, t, x) { note_sure(f, c, p) }
    locals_from(f, c, from, n)
    c.patmu = 0
    c.fl.dead = dead
    f.ast.ty.d[n] = TY_BOOL()
}

fn ck_letcond_alone(mut f: Front, mut c: Check, n: int) -> int {
    let mark = scope_in(c)
    cond_part(f, c, n)
    scope_out(f, c, mark)
    let d = err(f, 342, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "`let` inside a condition can only be joined with `&&`")
    why(f, d, f.ast.at.d[n])
    say(f, "behind `||` or `!` nobody knows whether the names have a value; test without names: `x is Some(_)`, or use `match`")
    return typed(f, c, n, TY_BOOL())
}

// ---- if --------------------------------------------------------------------------------------------------------
// The arms of `if` and `match` collect on c.work: pairs (node, type)
fn arm_check(mut f: Front, mut c: Check, x: int, want: int, wk: int, wa: int, drop: bool, common: int) -> int {
    mut t = 0
    if drop {
        c.unused = x
        t = check_hint(f, c, x, 0)
        if f.ast.k.d[x] != N_BLOCK() { drop_value(f, c, x, t) }
        t = TY_UNIT()
    } else {
        if wk != 0 { t = check_to(f, c, x, want, wk, wa) } else {
            mut hint = want
            if hint == 0 && common > TY_NEVER() { hint = common }
            t = check_hint(f, c, x, hint)
        }
    }
    if c.fl.dead != 0 { t = TY_NEVER() }
    ints_push(c.work, x)
    ints_push(c.work, t)
    return t
}

// The common type of what was there and one more arm; the message appears once
fn arm_join(mut f: Front, mut c: Check, base: int, common: int, t: int) -> int {
    if common == TY_ERR() || t == TY_ERR() { return TY_ERR() }
    let j = common_type(f, common, t)
    if j != 0 || common == TY_NEVER() { return j }
    msg_arms(f, c, base)
    return TY_ERR()
}

fn arms_convert(mut f: Front, mut c: Check, base: int, common: int) {
    mut i = base
    while i < c.work.n {
        let t = c.work.d[i + 1]
        if t != common && t != TY_ERR() && common != TY_ERR() { convert(f, c, c.work.d[i], t, common, WHY_OTHER(), c.work.d[base]) }
        i += 2
    }
}

fn ck_if(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let wk = c.wk
    let wa = c.wa
    mut drop = c.unused == n || (wk != 0 && want == TY_UNIT())
    // Without a last `else` there is no value
    mut x = n
    while f.ast.c.d[x] != 0 && is_if(f, f.ast.c.d[x]) { x = f.ast.c.d[x] }
    let whole = f.ast.c.d[x] != 0
    if !whole && (wk == 0 || unit_result(f, want)) { drop = true }
    let open = reach_open(c)
    let base = c.work.n
    let guard = f.ix.guard
    if f.ast.k.d[n] == N_CONST_IF() { f.ix.guard = 1 }
    mut common = TY_NEVER()
    x = n
    while x != 0 {
        let mark = scope_in(c)
        check_cond(f, c, f.ast.a.d[x])
        let t = arm_check(f, c, f.ast.b.d[x], want, wk, wa, drop, common)
        scope_out(f, c, mark)
        common = arm_join(f, c, base, common, t)
        reach_alt(c, open)
        let e = f.ast.c.d[x]
        x = 0
        if e != 0 {
            if is_if(f, e) { x = e } else {
                let u = arm_check(f, c, e, want, wk, wa, drop, common)
                common = arm_join(f, c, base, common, u)
                reach_alt(c, open)
            }
        }
    }
    if !whole {
        reach_join(c, open)
        if !drop && common != TY_UNIT() && common != TY_NEVER() && common != TY_ERR() { msg_no_else(f, c, n, common) ; common = TY_ERR() }
        if common != TY_ERR() { common = TY_UNIT() }
    }
    reach_close(c, open)
    if whole && !drop && wk == 0 { arms_convert(f, c, base, common) }
    c.work.n = base
    f.ix.guard = guard
    // All links of an else-if chain have the type of the whole
    x = n
    while x != 0 {
        typed(f, c, x, common)
        x = f.ast.c.d[x]
        if x != 0 { if !is_if(f, x) { x = 0 } }
    }
    return ty_head(f.ty, common)
}

// () ! E: nothing or an error
fn unit_result(f: Front, want: int) -> bool {
    let w = ty_head(f.ty, want)
    return is_res(f, w) && nom_arg(f, w, 0) == TY_UNIT()
}

fn is_if(f: Front, n: int) -> bool { return f.ast.k.d[n] == N_IF() || f.ast.k.d[n] == N_CONST_IF() }

// ---- match ------------------------------------------------------------------------------------------------------
fn ck_match(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let wk = c.wk
    let wa = c.wa
    let drop = c.unused == n || (wk != 0 && want == TY_UNIT())
    let v = f.ast.a.d[n]
    let arms = f.ast.b.d[n]
    let count = list_len(f.ast, arms)
    mut t = check_hint(f, c, v, 0)
    mut places = 0
    if f.ast.k.d[v] == N_MUT() {
        places = 1
        let h = ty_head(f.ty, t)
        if f.ty.kind.d[h] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[h]) }
    }
    let open = reach_open(c)
    let base = c.work.n
    mut common = TY_NEVER()
    for i in irange(0, count) {
        let arm = list_at(f.ast, arms, i)
        let mark = scope_in(c)
        c.patmu = places
        let from = f.lo.name.n
        check_pattern(f, c, f.ast.a.d[arm], t, v)
        locals_from(f, c, from, n)
        c.patmu = 0
        if f.ast.b.d[arm] != 0 { check_cond(f, c, f.ast.b.d[arm]) }
        let u = arm_check(f, c, f.ast.c.d[arm], want, wk, wa, drop, common)
        typed(f, c, arm, u)
        scope_out(f, c, mark)
        common = arm_join(f, c, base, common, u)
        reach_alt(c, open)
    }
    reach_close(c, open)
    if !drop && wk == 0 { arms_convert(f, c, base, common) }
    c.work.n = base
    check_arms(f, c, n, t)
    return typed(f, c, n, ty_head(f.ty, common))
}

// ---- loops -----------------------------------------------------------------------------------------------------
fn loop_open(mut f: Front, mut c: Check, n: int, rec: int, value: int) -> int {
    let at = c.loops.n
    for i in irange(0, LP_SIZE()) { ints_push(c.loops, 0) }
    c.loops.d[at + LP_LABEL()] = loop_rec(f.ast, rec, L_LABEL())
    c.loops.d[at + LP_VALUE()] = value
    c.loops.d[at + LP_FLOW()] = reach_open(c)
    c.loops.d[at + LP_UP()] = c.loopnow
    c.loops.d[at + LP_CLO()] = c.clo
    c.loops.d[at + LP_SEQ()] = c.us.seq
    c.loops.d[at + LP_LOG()] = c.us.log.n
    c.loops.d[at + LP_NODE()] = n
    let par1 = loop_rec(f.ast, rec, L_PAR())
    c.loops.d[at + LP_PAR()] = b2i(par1 != 0 && par1 != L_STRICT())
    c.loopnow = at + 1
    return at
}

// The loop with `par` around the present place whose rounds nobody can leave, 0 = none in this function or closure
fn par_round(c: Check) -> int {
    mut l = c.loopnow
    while l != 0 {
        let at = l - 1
        if c.loops.d[at + LP_CLO()] != c.clo { return 0 }
        if c.loops.d[at + LP_PAR()] != 0 { return c.loops.d[at + LP_NODE()] }
        l = c.loops.d[at + LP_UP()]
    }
    return 0
}

// The body has been read; afterwards the state is that of the exits
fn loop_close(mut f: Front, mut c: Check, at: int) {
    let open = c.loops.d[at + LP_FLOW()]
    if c.fl.dead == 0 { loop_twice(f, c, open) }
    if c.fl.dead == 0 && c.us.mp.watch != 0 { alive_round(f, c, open, c.loops.d[at + LP_NODE()]) }
    uses_round(c, c.loops.d[at + LP_LOG()], c.loops.d[at + LP_SEQ()], c.loops.d[at + LP_UP()] != 0)
    c.loopnow = c.loops.d[at + LP_UP()]
    reach_close(c, open)
    c.loops.n = at
}

// A `let` from outside that gets its value inside the loop would get it again in the next round
fn loop_twice(mut f: Front, mut c: Check, open: int) {
    let n = c.fl.snap.d[open] / 3
    for i in irange(0, n) {
        let v = c.fl.una.d[i * 3]
        if f.lo.mu.d[v] == 0 && (c.fl.una.d[i * 3 + 1] & 2) != 0 && (c.fl.snap.d[open + 2 + i] & 2) == 0 {
            msg_twice(f, c, v, c.fl.una.d[i * 3 + 2], 1)
        }
    }
}

// names: the first local of the pattern when its names have no value between two rounds, otherwise -1
fn loop_clauses(mut f: Front, mut c: Check, rec: int, names: int) {
    if rec == 0 { return }
    let inv = loop_rec(f.ast, rec, L_INV())
    let dec1 = loop_rec(f.ast, rec, L_DEC())
    if inv == 0 && dec1 == 0 { return }
    let before = c.contract
    c.contract = CT_PRE()
    let last = f.lo.name.n
    for i in irange(0, list_len(f.ast, inv)) {
        let cl = list_at(f.ast, inv, i)
        let e = f.ast.c.d[cl]
        olds_allow(f, e)
        check_to(f, c, e, TY_BOOL(), WHY_CLAUSE(), cl)
        if names >= 0 { inv_names(f, e, names, last) }
    }
    for j in irange(0, list_len(f.ast, dec1)) { ck_measure(f, c, list_at(f.ast, dec1, j)) }
    c.contract = before
}

// decreases e, decreases (a, b)
fn ck_measure(mut f: Front, mut c: Check, x: int) {
    if f.ast.k.d[x] != N_TUPLE() { check_to(f, c, x, TY_INT(), WHY_COUNT(), x) ; return }
    let list = f.ast.a.d[x]
    let base = f.ix.stk.n
    for i in irange(0, list_len(f.ast, list)) { ck_measure(f, c, list_at(f.ast, list, i)) ; ints_push(f.ix.stk, TY_INT()) }
    typed(f, c, x, ty_make(f.ty, K_TUPLE(), stk_list(f, base), 0))
}

fn st_while(mut f: Front, mut c: Check, n: int) {
    let cond = f.ast.a.d[n]
    let rec = f.ast.b.d[n]
    let body = f.ast.c.d[n]
    let at = loop_open(f, c, n, rec, 0)
    let mark = scope_in(c)
    let ever = f.ast.k.d[cond] == N_BOOL() && f.ast.a.d[cond] == 1
    check_cond(f, c, cond)
    if !ever { reach_join(c, c.loops.d[at + LP_FLOW()]) }
    loop_clauses(f, c, rec, 0 - 1)
    c.unused = body
    check_hint(f, c, body, 0)
    scope_out(f, c, mark)
    loop_close(f, c, at)
}

fn ck_loop(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let wk = c.wk
    let wa = c.wa
    let rec = f.ast.b.d[n]
    let body = f.ast.a.d[n]
    let at = loop_open(f, c, n, rec, 1)
    c.loops.d[at + LP_WANT()] = want
    c.loops.d[at + LP_WK()] = wk
    c.loops.d[at + LP_WA()] = wa
    loop_clauses(f, c, rec, 0 - 1)
    c.unused = body
    check_hint(f, c, body, 0)
    let breaks = c.loops.d[at + LP_BREAKS()]
    let t = c.loops.d[at + LP_TY()]
    loop_close(f, c, at)
    // TY_ERR and "no value" are the same number
    let failed = t == 0 && break_first(c, at, 0) != 0
    if c.us.brk.n > 0 { breaks_convert(f, c, at, t) }
    if breaks == 0 {
        c.fl.dead = 1
        return typed(f, c, n, TY_NEVER())
    }
    if failed { return typed(f, c, n, TY_ERR()) }
    if t == 0 { return typed(f, c, n, TY_UNIT()) }
    return typed(f, c, n, t)
}

// The loop a break or continue means: its record, -1 after a message
fn loop_find(mut f: Front, mut c: Check, n: int, label: int) -> int {
    mut l = c.loopnow
    mut round = 0
    mut outside = false
    while l != 0 {
        let at = l - 1
        if c.loops.d[at + LP_CLO()] != c.clo { outside = true ; l = 0 } else {
            let same = label == 0 || c.loops.d[at + LP_LABEL()] == label
            // `continue` ends a round of its own
            if round == 0 && c.loops.d[at + LP_PAR()] != 0 && !(same && f.ast.k.d[n] == N_CONTINUE()) { round = c.loops.d[at + LP_NODE()] }
            if same && round != 0 { msg_leaves_par(f, c, n, round) ; return 0 - 1 }
            if same { return at }
            l = c.loops.d[at + LP_UP()]
        }
    }
    if outside && c.clo < 0 { msg_leaves_own(f, c, n) } else { msg_no_loop(f, c, n, label) }
    return 0 - 1
}

fn st_break(mut f: Front, mut c: Check, n: int) {
    let v = f.ast.b.d[n]
    let at = loop_find(f, c, n, f.ast.a.d[n])
    if at < 0 {
        if v != 0 { check_hint(f, c, v, 0) }
        c.fl.dead = 1
        return
    }
    c.loops.d[at + LP_BREAKS()] += 1
    if v != 0 {
        if c.loops.d[at + LP_VALUE()] == 0 {
            check_hint(f, c, v, 0)
            msg_break_value(f, c, n, c.loops.d[at + LP_NODE()])
        } else { break_value(f, c, v, at) }
    } else {
        let t = c.loops.d[at + LP_TY()]
        if c.loops.d[at + LP_VALUE()] == 1 && t != 0 && t != TY_UNIT() && t != TY_ERR() { msg_break_empty(f, c, n, t) }
        if c.loops.d[at + LP_VALUE()] == 1 && t == 0 { c.loops.d[at + LP_TY()] = TY_UNIT() }
    }
    reach_join(c, c.loops.d[at + LP_FLOW()])
    c.fl.dead = 1
}

fn break_value(mut f: Front, mut c: Check, v: int, at: int) {
    let wk = c.loops.d[at + LP_WK()]
    let before = c.loops.d[at + LP_TY()]
    if wk != 0 {
        let given = check_to(f, c, v, c.loops.d[at + LP_WANT()], wk, c.loops.d[at + LP_WA()])
        c.loops.d[at + LP_TY()] = given
        return
    }
    mut hint = c.loops.d[at + LP_WANT()]
    if hint == 0 && before > TY_NEVER() { hint = before }
    let t = check_hint(f, c, v, hint)
    ints_push(c.us.brk, at)
    ints_push(c.us.brk, v)
    ints_push(c.us.brk, t)
    if before == 0 { c.loops.d[at + LP_TY()] = t ; return }
    if before == TY_ERR() || t == TY_ERR() { c.loops.d[at + LP_TY()] = TY_ERR() ; return }
    let both = common_type(f, before, t)
    if both == 0 {
        // The first value says what is wanted
        convert(f, c, v, t, before, WHY_OTHER(), break_first(c, at, v))
        c.loops.d[at + LP_TY()] = TY_ERR()
        return
    }
    c.loops.d[at + LP_TY()] = both
}

fn break_first(c: Check, at: int, v: int) -> int {
    mut i = 0
    while i < c.us.brk.n {
        if c.us.brk.d[i] == at { return c.us.brk.d[i + 1] }
        i += 3
    }
    return v
}

// The loop at record `at` is over: its values get the common type t. Those of loops around it stay in the list
fn breaks_convert(mut f: Front, mut c: Check, at: int, t: int) {
    mut i = 0
    mut keep = 0
    while i < c.us.brk.n {
        let v = c.us.brk.d[i + 1]
        let have = c.us.brk.d[i + 2]
        if c.us.brk.d[i] == at {
            if t != TY_ERR() && have != TY_ERR() { convert(f, c, v, have, t, WHY_OTHER(), v) }
        } else {
            c.us.brk.d[keep] = c.us.brk.d[i]
            c.us.brk.d[keep + 1] = v
            c.us.brk.d[keep + 2] = have
            keep += 3
        }
        i += 3
    }
    c.us.brk.n = keep
}

fn st_continue(mut f: Front, mut c: Check, n: int) {
    let at = loop_find(f, c, n, f.ast.a.d[n])
    if at >= 0 && c.fl.dead == 0 { loop_twice(f, c, c.loops.d[at + LP_FLOW()]) }
    c.fl.dead = 1
}

// for a, b in e: the pairs of a map, of .items(), of a chain that counts; otherwise the number of the round and the element. A list of pairs
// may mean either
fn for_pair(mut f: Front, mut c: Check, n: int, t: int) -> int {
    if t == TY_ERR() { return t }
    let p = f.ast.a.d[n]
    let s = f.ast.b.d[n]
    let pair = f.ty.kind.d[t] == K_TUPLE() && tl_len(f.ty, f.ty.a.d[t]) == 2
    mut src = ty_head(f.ty, seen_type(f, s))
    if f.ty.kind.d[src] == K_MUT() { src = ty_head(f.ty, f.ty.a.d[src]) }
    // What makes pairs by itself: a map, enumerate, zip, items
    let sure = pair && elem_of(f, src) == 0
    mut code = 1554
    if pair && !sure { code = 321 }
    let d = err(f, code, f.ast.at.d[p], f.ast.to.d[p])
    if code == 321 { say(f, "two names over a list of pairs: the parts of each pair, or the number of the round and the pair?") } else { say(f, "two names stand in parentheses") }
    let r = fix(f, d, f.ast.at.d[p], f.ast.to.d[p], b2i(code != 321))
    say(f, "(") ; say_source(f, f.ast.at.d[p], f.ast.to.d[p]) ; say(f, ")")
    if sure { return t }
    if pair {
        fix_title(f, r)
        say(f, "the parts of each pair")
        let r2 = fix(f, d, f.ast.at.d[p], f.ast.to.d[p], 0)
        say(f, "(") ; say_source(f, f.ast.at.d[p], f.ast.to.d[p]) ; say(f, ")")
        fix_title(f, r2)
        say(f, "the number of the round and the pair")
        pair_counted(f, s)
        return t
    }
    pair_counted(f, s)
    let fld = node3(f.ast, N_FIELD(), f.ast.at.d[s], f.ast.to.d[s], s, name_of_str(f.nm, "enumerate"), 0)
    let call1 = node3(f.ast, N_CALL(), f.ast.at.d[s], f.ast.to.d[s], fld, 0, 0)
    f.ast.b.d[n] = call1
    let u = ty_head(f.ty, call_method(f, c, call1, fld, s, ty_head(f.ty, f.ast.ty.d[s]), 0))
    if u == TY_ERR() { return u }
    return for_type(f, c, n, call1, u)
}
fn pair_counted(mut f: Front, s: int) {
    if is_tight(f, s) { fix_also(f, f.ast.to.d[s], f.ast.to.d[s]) ; say(f, ".enumerate()") } else { fix_also(f, f.ast.at.d[s], f.ast.to.d[s]) ; say_operand(f, s) ; say(f, ".enumerate()") }
}

fn st_for(mut f: Front, mut c: Check, n: int) {
    let p = f.ast.a.d[n]
    let s = f.ast.b.d[n]
    let body = f.ast.c.d[n]
    let rec = f.ast.d.d[n]
    if meta_loop(f, c, n, p, s) { return }
    mut t = for_items(f, c, n, s)
    if rec != 0 { if f.ast.pool.d[rec + L_PAIR()] == 1 { t = for_pair(f, c, n, ty_head(f.ty, t)) ; f.ast.pool.d[rec + L_PAIR()] = 0 } }
    typed(f, c, n, t)
    let par1 = loop_rec(f.ast, rec, L_PAR())
    if par1 != 0 { par_args(f, c, loop_rec(f.ast, rec, L_ARGS())) }
    let at = loop_open(f, c, n, rec, 0)
    reach_join(c, c.loops.d[at + LP_FLOW()])
    let mark = scope_in(c)
    // The elements of a run are places. What a chain or another container gives says so itself: (int, mut T)
    let head = f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[s])]
    c.patmu = b2i((head == K_MUT() || (head == K_MRUN() && f.ast.k.d[s] == N_MUT())) && (f.ast.cv.d[s] & 255) != CV_PLACES())
    let from = f.lo.name.n
    if !check_pattern(f, c, p, t, s) { msg_refutable(f, c, n, p, t) }
    locals_from(f, c, from, n)
    if f.ast.k.d[p] == P_BIND() && f.ast.c.d[p] != 0 && f.lo.name.n > from { c.us.copyof.d[from - c.lo0] = n }
    c.patmu = 0
    // Names have values in invariants of `for i in a..b`, which counts, and of `par for`, which speaks about one round
    let ty = f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[s])]
    let counts = f.ast.k.d[s] == N_RANGE() || (ty == K_NOM() && f.ty.a.d[ty_head(f.ty, f.ast.ty.d[s])] == f.lang.d[LANG_RANGE()])
    loop_clauses(f, c, rec, if counts || par1 == 1 || par1 == 2 { 0 - 1 } else { from })
    c.unused = body
    check_hint(f, c, body, 0)
    scope_out(f, c, mark)
    loop_close(f, c, at)
}

// par(grain: 64, threads: 8), par(gpu), par(gpu: always)
fn par_args(mut f: Front, mut c: Check, list: int) {
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        let x = f.ast.a.d[a]
        // gpu: always has a word of the language, everything else is a number
        if x != 0 && f.ast.b.d[a] != 0 && f.ast.b.d[a] != NM_GPU() { check_to(f, c, x, TY_INT(), WHY_COUNT(), a) }
    }
}

// ---- return -----------------------------------------------------------------------------------------------------------
fn st_return(mut f: Front, mut c: Check, n: int) {
    let v = f.ast.a.d[n]
    if c.contract != 0 { msg_contract_leaves(f, c, n) }
    let round = par_round(c)
    if round != 0 { msg_leaves_par(f, c, n, round) }
    if v == 0 {
        if c.ret == 0 { c.ret = TY_UNIT() ; c.retn = n } else {
            let r = ty_head(f.ty, c.ret)
            mut ok = r == TY_UNIT() || r == TY_ERR()
            if is_res(f, r) { ok = nom_arg(f, r, 0) == TY_UNIT() }
            if f.ty.kind.d[r] == K_VAR() { ok = unify(f, r, TY_UNIT()) }
            if !ok { msg_return_empty(f, c, n, r) }
        }
    } else {
        if c.ret == 0 {
            c.ret = check_hint(f, c, v, 0)
            c.retn = v
        } else {
            if c.ret == TY_UNIT() {
                c.unused = v
                let t = check_hint(f, c, v, 0)
                if t != TY_UNIT() && t != TY_NEVER() && t != TY_ERR() { msg_return_value(f, c, n, v, t) }
            } else { check_to(f, c, v, c.ret, WHY_RESULT(), c.retn) }
        }
    }
    c.fl.dead = 1
}

// ---- assignment ---------------------------------------------------------------------------------------------------------
fn st_assign(mut f: Front, mut c: Check, n: int) {
    let p = f.ast.a.d[n]
    let op = f.ast.b.d[n]
    let v = f.ast.c.d[n]
    if op != 0 { assign_op(f, c, n, p, op, v) ; return }
    empty_map(f, v)
    let k = f.ast.k.d[p]
    if k == N_NAME() {
        if f.ast.a.d[p] == NM_WILD() {
            // _ = f(): the value is dropped on purpose
            check_hint(f, c, v, 0)
            typed(f, c, p, TY_UNIT())
            return
        }
    }
    if k == N_TUPLE() { assign_tuple(f, c, n, p, v) ; return }
    if k == N_CALL() { if assign_entry(f, c, n, p, v) { return } }
    mut t = place(f, c, p, PL_SET())
    // xs[a..b] = ys: the elements are copied, from any run of this length
    if k == N_INDEX() && f.ty.kind.d[t] == K_MRUN() { t = ty_run(f.ty, f.ty.a.d[t]) }
    if t == TY_ERR() { check_hint(f, c, v, 0) } else { check_to(f, c, v, t, WHY_PLACE(), p) }
    place_done(f, c, p, n)
}

// m.entry(k, d) = v is m[k] = v: the default is never seen
fn assign_entry(mut f: Front, mut c: Check, n: int, p: int, v: int) -> bool {
    let g = f.ast.a.d[p]
    let list = f.ast.b.d[p]
    if f.ast.k.d[g] != N_FIELD() || list_len(f.ast, list) != 2 { return false }
    if f.ast.b.d[g] != c.nm.d[CN_ENTRY()] || f.ast.a.d[g] == 0 { return false }
    let m = f.ast.a.d[g]
    let t = ty_head(f.ty, check_hint(f, c, m, 0))
    if f.ty.kind.d[t] != K_NOM() || is_pure(f, f.ast.a.d[list_at(f.ast, list, 1)]) == false { return false }
    if pkg_of(f, f.ty.a.d[t]) != 1 { return false }
    put_index(f, c, n, m, f.ast.a.d[list_at(f.ast, list, 0)], v)
    return true
}

// Constants and names: reading them does nothing
fn is_pure(f: Front, x: int) -> bool {
    let k = f.ast.k.d[x]
    return k == N_INT() || k == N_FLOAT() || k == N_STR() || k == N_CHAR() || k == N_BOOL() || k == N_NAME() || (k == N_ARRAY() && f.ast.a.d[x] == 0) || (k == N_CALL() && f.ast.b.d[x] == 0)
}

// (a, b) = (b, a): all values are made before the first place changes
fn assign_tuple(mut f: Front, mut c: Check, n: int, p: int, v: int) {
    let list = f.ast.a.d[p]
    let base = f.ix.stk.n
    for i in irange(0, list_len(f.ast, list)) {
        let pt = place(f, c, list_at(f.ast, list, i), PL_SET())
        ints_push(f.ix.stk, pt)
    }
    let t = ty_make(f.ty, K_TUPLE(), stk_list(f, base), 0)
    typed(f, c, p, t)
    check_to(f, c, v, t, WHY_PLACE(), p)
    for j in irange(0, list_len(f.ast, list)) { place_done(f, c, list_at(f.ast, list, j), n) }
}

// x += v: the operation is done in the type of the right side after its conversions, the result goes back into the
// type of the place, with a check when that is narrower
fn assign_op(mut f: Front, mut c: Check, n: int, p: int, op: int, v: int) {
    mut t = ty_head(f.ty, place(f, c, p, PL_CHANGE()))
    mut hint = t
    if is_int_ty(t) && t != TY_U64() && op <= OP_REM() { hint = TY_INT() }
    if op == OP_SHL() || op == OP_SHR() { hint = TY_INT() }
    let u = ty_head(f.ty, check_hint(f, c, v, hint))
    if var_class(f, t) == VC_ANY() && u != TY_ERR() && u != TY_NEVER() {
        // mut count = {} and count[w] += 1: this line says what the values are
        if u == TY_STR() { unify(f, t, ty_make(f.ty, K_NOM(), f.lang.d[LANG_STRING()], 0)) } else { ints_close(f, u, 0) ; unify(f, t, u) }
        t = ty_head(f.ty, t)
    }
    if f.ast.k.d[p] == N_INDEX() { c.us.mp.adding = 1 ; map_added(f, c, n, p, t) }
    place_done(f, c, p, n)
    c.us.mp.adding = 0
    if t == TY_ERR() || u == TY_ERR() || u == TY_NEVER() { return }
    if t == TY_INT() && u == TY_INT() { return }
    if is_number(f, t) && is_number(f, u) { assign_number(f, c, n, p, op, v, t, u) ; return }
    if op == OP_ADD() && is_string(f, t) {
        if u == TY_CHAR() { return }
        convert(f, c, v, u, TY_STR(), WHY_PLACE(), p)
        return
    }
    if op == OP_ADD() && t == TY_STR() && (is_text(f, u) || u == TY_CHAR()) { msg_str_grows(f, c, n, p) ; return }
    if (t == TY_BOOL() && u == TY_BOOL() && op >= OP_AND() && op <= OP_XOR()) || f.ty.kind.d[t] == K_SIMD() {
        convert(f, c, v, u, t, WHY_PLACE(), p)
        return
    }
    if t == TY_CHAR() || u == TY_CHAR() { msg_operator(f, c, n, t, u) ; return }
    if op > OP_REM() && op <= OP_SHR() { if par_bits(f, t, u) || (f.ty.kind.d[t] == K_PAR() && (op == OP_SHL() || op == OP_SHR()) && par_whole(f, t)) { return } }
    par_beside(f, t, u)
    let r = bin_trait(f, c, n, op, ty_head(f.ty, t), ty_head(f.ty, u), t)
    if r != TY_ERR() && !unify(f, r, t) { msg_mismatch(f, c, n, ty_head(f.ty, r), t, WHY_PLACE(), p) }
}

fn assign_number(mut f: Front, mut c: Check, n: int, p: int, op: int, v: int, t: int, u: int) {
    if op >= OP_AND() && op <= OP_SHR() { int_use(f, c, p) ; int_use(f, c, v) }
    if op == OP_SHL() || op == OP_SHR() {
        convert(f, c, v, u, TY_INT(), WHY_OPERAND(), n)
        return
    }
    if op >= OP_AND() || (op >= OP_WADD() && op <= OP_SMUL()) {
        convert(f, c, v, u, t, WHY_PLACE(), p)
        return
    }
    if (op == OP_DIV() || op == OP_REM()) && !is_float_ty(u) && var_class(f, u) != VC_FLOAT() { int_use(f, c, p) }
    if is_int_ty(t) && var_class(f, u) == VC_FLOAT() { var_bind(f, u, TY_F64()) }
    let w = arith_type(f, t, ty_head(f.ty, u))
    if w == 0 { msg_mixed(f, c, n, t, u) ; return }
    if is_float_ty(w) && !is_float_ty(t) && var_class(f, t) != VC_FLOAT() { msg_into(f, c, n, p, t, ty_head(f.ty, u), op) ; return }
    if is_float_ty(w) && w != t && is_float_ty(t) && t >= TY_F32() { msg_into(f, c, n, p, t, ty_head(f.ty, u), op) ; return }
    if u != w { convert(f, c, v, u, w, WHY_OPERAND(), n) }
    if var_class(f, t) == VC_FLOAT() && is_float_ty(w) { var_bind(f, t, w) }
}
