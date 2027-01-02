// Calls of the walk (oblig.r): contracts, bodies walked in place, closures, structures, operations of the compiler.
// The methods of runs whose meaning the walk knows by name stand in oblig_know.r.

// ---- activations: the variables of a function body that is being walked -----------------------------------------------------
fn ob_act_new(mut f: Front, mut o: Ob, d: int, args: int) -> int {
    // A body of the library that nobody has checked yet has no variables so far: they would share their places with those of the next activation
    if f.de.kind.d[d] == D_FN() && f.de.state.d[d] < 4 { ob_about(f, o, d) }
    let room = max2(info(f, d, I_NLOCALS()), if f.de.kind.d[d] == D_FN() { info(f, d, I_NPAR()) } else { 0 })
    ints_push(o.ac.base, o.cur.n)
    ints_push(o.ac.up, o.x.act)
    ints_push(o.ac.args, args)
    ints_push(o.ac.par, if args != 0 { fn_pars(f, d) } else { 0 })
    for i in irange(0, room) {
        ints_push(o.cur, 0)
        ints_push(o.ent, 0)
        ints_push(o.vol, 0)
        ints_push(o.seen, 0)
    }
    return ints_push(o.ac.d, d)
}

fn ob_act_enter(mut o: Ob, a: int) {
    o.x.act = a
    o.x.d = o.ac.d.d[a]
    o.x.base = o.ac.base.d[a]
}

// The value of `body` in activation a, whose parameters are set; rt: type of its result; keep: its variables belong to somebody else (closures)
fn ob_run_body(mut f: Front, mut o: Ob, a: int, body: int, rt: int, quiet: int, keep: bool) -> int {
    let act = o.x.act
    let quiet0 = o.x.quiet
    let ret = o.x.ret
    let rt0 = o.x.rt
    let around = o.x.lp
    let olds = o.x.olds
    let res = o.x.res
    let j = ob_open(o)
    if !keep { o.j.top.d[j] = o.ac.base.d[a] }
    ob_act_enter(o, a)
    o.x.quiet = quiet
    o.x.ret = j
    o.x.rt = rt
    o.x.lp = 0
    o.x.olds = 0
    o.x.calls += 1
    let v = ob_expr(f, o, body)
    ob_exit(o, j, 0, if rt == TY_UNIT() { ob_unit(o) } else { v })
    let r = ob_close(f, o, j)
    o.x.calls -= 1
    ob_act_enter(o, act)
    o.x.quiet = quiet0
    o.x.ret = ret
    o.x.rt = rt0
    o.x.lp = around
    o.x.olds = olds
    o.x.res = res
    return r
}









// The function `len` of a trait: every implementation answers at once
// Is the clause n, of the kind BT_*, tested where it stands in every build when it is not proved?
fn ob_cheap(mut f: Front, mut o: Ob, n: int) -> bool { return about_quick(f, o.sm.ab, n) }
fn ob_about(mut f: Front, mut o: Ob, d: int) -> int { return about(f, o.sm.ab, d) }

fn ob_tested(mut f: Front, mut o: Ob, n: int, kind: int) -> bool { return if (o.sm.tests & kind) != 0 { ob_cheap(f, o, n) } else { false } }


// ---- calls ----------------------------------------------------------------------------------------------------------------------------
fn ob_call(mut f: Front, mut o: Ob, n: int) -> int {
    let rf = f.ast.rf.d[n]
    let k = rk(rf)
    let ty = ob_ty(f, o, n)
    if k == RK_TYPE() {
        let list = f.ast.b.d[n]
        if list_len(f.ast, list) != 1 { return ob_skip(f, o, n) }
        let v = ob_expr(f, o, f.ast.a.d[list_at(f.ast, list, 0)])
        if o.x.dead != 0 { return 0 }
        return ob_cast(f, o, n, v, ty)
    }
    if k == RK_NEW() { return ob_new_struct(f, o, n, ty) }
    if k == RK_VARIANT() { return ob_new_variant(f, o, n, ty, rnum(rf)) }
    if k == RK_CALLVAL() { return ob_call_value(f, o, n, ty) }
    if k != RK_DECL() && k != RK_METHOD() { return ob_skip(f, o, n) }
    let d = rnum(rf)
    if f.de.kind.d[d] != D_FN() { return ob_skip(f, o, n) }
    if !sig(f, d) { return ob_skip(f, o, n) }
    let base = o.av.n
    let early = o.pre.n
    for i in irange(0, info(f, d, I_NPAR())) { ints_push(o.av, 0 - 1) }
    let late = k == RK_METHOD() && o.av.n > base && param_mut(f, d, 0)
    if k == RK_METHOD() && o.av.n > base {
        if late { ob_before(f, o, ob_before_dot(f, n)) } else {
            let whom = ob_receiver(f, o, ob_before_dot(f, n), d)
            o.av.d[base] = whom
        }
    }
    ob_args(f, o, n, base, o.av.n - base)
    // The name of a `mut` receiver begins when all arguments are there
    if late {
        let self2 = ob_receiver(f, o, ob_before_dot(f, n), d)
        o.av.d[base] = self2
    }
    o.pre.n = early
    mut r = 0
    if o.x.dead == 0 { r = ob_apply(f, o, n, d, ob_sub_list(f, o, f.ast.xt.d[n]), base, ty) }
    o.av.n = base
    if ty == TY_NEVER() { o.x.dead = 1 }
    return r
}

// The node before the dot: x in x.f(…) and x.f<int>(…)
fn ob_before_dot(f: Front, n: int) -> int {
    mut c = f.ast.a.d[n]
    if f.ast.k.d[c] == N_INST() { c = f.ast.a.d[c] }
    return f.ast.a.d[c]
}

fn ob_receiver(mut f: Front, mut o: Ob, obj: int, d: int) -> int {
    if !param_mut(f, d, 0) { return ob_expr(f, o, obj) }
    let pl = ob_where(f, o, obj)
    if o.x.dead != 0 { return 0 }
    return ob_alias(o, pl)
}

fn ob_args(mut f: Front, mut o: Ob, n: int, base: int, count: int) {
    let list = f.ast.b.d[n]
    let size = list_len(f.ast, list)
    for i in irange(0, size) {
        let a = list_at(f.ast, list, i)
        // An argument without a name stands for the next parameter; self is taken already
        let k = if rk(f.ast.rf.d[a]) == RK_FIELD() { rnum(f.ast.rf.d[a]) } else { i + b2i(rk(f.ast.rf.d[n]) == RK_METHOD()) }
        if f.ast.k.d[f.ast.a.d[a]] == N_MUT() { ob_before(f, o, f.ast.a.d[a]) } else {
            let v = ob_early(f, o, f.ast.a.d[a])
            if k < count { o.av.d[base + k] = v }
        }
    }
    // `mut` arguments begin when the call starts: their places are looked up behind all other arguments
    for j in irange(0, size) {
        let c = list_at(f.ast, list, j)
        if f.ast.k.d[f.ast.a.d[c]] == N_MUT() {
            let w = ob_expr(f, o, f.ast.a.d[c])
            let m = if rk(f.ast.rf.d[c]) == RK_FIELD() { rnum(f.ast.rf.d[c]) } else { j + b2i(rk(f.ast.rf.d[n]) == RK_METHOD()) }
            if m < count { o.av.d[base + m] = w }
        }
    }
}

// Which function runs when function d of a trait is called: number of the declaration, its type arguments in o.x.lo; d itself when nobody knows
fn ob_resolve(mut f: Front, mut o: Ob, d: int, xt: int) -> int {
    o.x.lo = xt
    if !ob_of_trait(f, d) { return d }
    if xt == 0 { return 0 - d }
    if f.ty.kind.d[ty_head(f.ty, tl_at(f.ty, xt, 0))] == K_DYN() { return 0 - d }
    for i in irange(0, tl_len(f.ty, xt)) { if (f.ty.flags.d[ty_head(f.ty, tl_at(f.ty, xt, i))] & 7) != 0 { return 0 - d } }
    o.tmp2.n = 0
    let g = trait_call(f, d, xt, o.tmp2)
    if g <= 0 { return 0 - d }
    let known = sig(f, g)
    if !known { return 0 - d }
    if o.tmp2.n > 0 { o.x.lo = o.tmp2.d[0] } else { o.x.lo = 0 }
    return g
}

// The call of d with the arguments o.av[base ..]
fn ob_apply(mut f: Front, mut o: Ob, n: int, d0: int, xt0: int, base: int, ty: int) -> int {
    let b = builtin_no(f, d0)
    if b != 0 { return ob_builtin(f, o, n, b, base, info(f, d0, I_NPAR()), ty) }
    let way = ob_resolve(f, o, d0, xt0)
    let open = way < 0
    let d = if way < 0 { 0 - way } else { way }
    let xt = o.x.lo
    let np = info(f, d, I_NPAR())
    while o.av.n < base + np { ints_push(o.av, 0 - 1) }
    if ob_is_unwrap(f, o, d, base) { return ob_unwrapped(f, o, n, base, ty) }
    if o.x.calls > 40 { return ob_outside(f, o, n, d, base, np, ty, xt) }
    let a = ob_act_new(f, o, d, xt)
    let slots = o.ac.base.d[a]
    for i in irange(0, np) {
        let v = if o.av.d[base + i] == 0 - 1 { ob_default(f, o, a, d, i) } else { o.av.d[base + i] }
        o.av.d[base + i] = v
        o.cur.d[slots + i] = v
        let grown = ob_plain(f, o, v)
        o.ent.d[slots + i] = grown
    }
    if o.x.dead != 0 { return 0 }
    ob_given(f, o, n, base, np, ob_is_strict(f, d))
    let shaky = o.x.cl != 0 && ob_shaky(f, o, base, np)
    let owed = ob_owe(f, o, n, a, d)
    if o.x.dead != 0 { return 0 }
    en_call(f, o, n, a, d)
    im_calm(f, o, n, d)
    // The value: known by name, by walking the body, or only by its type
    mut r = ob_known(f, o, n, d, xt0, base, np, ty)
    // A function of a trait whose types are not known may be any implementation: its own body says nothing
    if r < 0 && open { r = ob_unknown_call(f, o, n, base, np, ty) }
    if r < 0 {
        if ob_walks(f, o, d, base, np) {
            o.x.nodes -= ob_about(f, o, d) / AB_SIZE()
            r = ob_run_body(f, o, a, dec(f.ast, f.de.node.d[d], R_BODY()), ob_result_type(f, o, a, d), 1, false)
        } else {
            r = ob_outside(f, o, n, d, base, np, ty, xt)
            if !shaky { tl_tell(f, o, a, d, r) }
        }
    }
    if o.x.dead != 0 { return 0 }
    ob_all_said(f, o, n, d, base, r)
    if !shaky { ob_promised(f, o, a, d, r, owed, open) }
    // A result that is a second name for something in an argument, nobody knows for what
    if ob_names_lost(f, o, r, ty, 4) { for m in irange(0, np) { ob_renew_name(f, o, o.av.d[base + m]) } }
    ob_received(f, o, r, 3)
    return r
}

fn ob_renew_name(mut f: Front, mut o: Ob, v: int) {
    if v <= 0 { return }
    if o.v.k.d[v] == VK_ALIAS() { ob_renew_place(f, o, o.v.a.d[v]) }
}

// Does a value of type ty contain a second name whose place v does not tell?
fn ob_names_lost(mut f: Front, mut o: Ob, v: int, ty: int, deep: int) -> bool {
    if !ob_type_has(f, o, ty, TB_PLACE()) { return false }
    let k = f.ty.kind.d[ty]
    if k == K_MUT() || k == K_MRUN() {
        if v == 0 { return true }
        if o.v.k.d[v] != VK_ALIAS() { return true }
        let pl = o.v.a.d[v]
        return o.pl.k.d[pl] == PL_BEHIND() || o.pl.k.d[pl] == PL_TEMP()
    }
    let s = ob_shape(f, o, ty)
    if deep == 0 || (s != SH_PARTS() && s != SH_ENUM()) { return false }
    for i in irange(0, ob_nparts(f, o, ty)) {
        let t = ob_part_ty(f, o, ty, i)
        let x = if v == 0 { 0 } else { ob_part(f, o, v, i) }
        if ob_names_lost(f, o, x, t, deep - 1) { return true }
    }
    return false
}

fn ob_plain(mut f: Front, mut o: Ob, v: int) -> int {
    if v <= 0 { return 0 }
    if o.v.k.d[v] == VK_ALIAS() { return ob_load(f, o, o.v.a.d[v]) }
    return v
}

fn ob_result_type(mut f: Front, mut o: Ob, a: int, d: int) -> int {
    let t = ty_head(f.ty, info(f, d, I_RESULT()))
    if o.ac.args.d[a] == 0 { return t }
    return ob_subst(f, o, t, o.ac.par.d[a], o.ac.args.d[a])
}

// The default of parameter i, a value made where the function is declared
fn ob_default(mut f: Front, mut o: Ob, a: int, d: int, i: int) -> int {
    let e = f.ast.c.d[param_node(f, d, i)]
    if e == 0 { return 0 }
    let act = o.x.act
    let quiet = o.x.quiet
    ob_act_enter(o, a)
    o.x.quiet = 1
    let v = ob_expr(f, o, e)
    ob_act_enter(o, act)
    o.x.quiet = quiet
    return v
}

fn ob_walk_depth(o: Ob) -> bool { return o.x.calls <= (if o.sm.lean != 0 { 0 } else { 14 }) }

// Is it worth walking the body of d for this call?
fn ob_walks(mut f: Front, mut o: Ob, d: int, base: int, np: int) -> bool {
    let a = ob_about(f, o, d)
    if (a & (AB_NONE() + AB_NATIVE())) != 0 { return false }
    if f.ty.kind.d[ty_head(f.ty, info(f, d, I_RESULT()))] == K_MUT() { return false }
    let size = a / AB_SIZE()
    if size > o.x.nodes || !ob_walk_depth(o) { return false }
    if (a & (AB_HOOK() + AB_LOOP())) != 0 { if ob_active(o, d) >= 3 { return false } }
    if (a & AB_ONE()) != 0 && size < 400 { return true }
    // In a clause only what is one expression
    if o.x.cl != 0 { return false }
    for i in irange(0, np) {
        let v = o.av.d[base + i]
        if v > 0 { if o.v.k.d[v] == VK_BODY() || ob_holds_fn(f, o, o.v.ty.d[v]) { return ob_active(o, d) < 4 } }
    }
    if ob_has_clause(f, d, CL_ENSURES()) { return false }
    return (a & AB_LOOP()) == 0 && size <= (if o.sm.lean != 0 { 20 } else { 60 })
}

// How often d is being walked at this moment
fn ob_active(o: Ob, d: int) -> int {
    mut n = 0
    mut a = o.x.act
    mut left = 60
    while a > 0 && left > 0 {
        if o.ac.d.d[a] == d { n += 1 }
        a = o.ac.up.d[a]
        left -= 1
    }
    return n
}

// ---- unwrap, expect -----------------------------------------------------------------------------------------------------------------
fn ob_is_unwrap(f: Front, o: Ob, d: int, base: int) -> bool {
    let name = f.de.name.d[d]
    if (name != NM_UNWRAP() && name != NM_EXPECT()) || pkg_of(f, d) != 1 { return false }
    let v = o.av.d[base]
    if v <= 0 { return false }
    return ob_good(f, o.v.ty.d[v]) >= 0
}

fn ob_unwrapped(mut f: Front, mut o: Ob, n: int, base: int, ty: int) -> int {
    let v = ob_plain(f, o, o.av.d[base])
    if v == 0 { return ob_fresh(o, ty, 0) }
    let good = ob_good(f, o.v.ty.d[v])
    ob_goal(f, o, n, GO_UNWRAP(), ob_eq(o, ob_tag(f, o, v), t_int(o.p, good)))
    return ob_retype(f, o, ob_part(f, o, v, ob_variant_at(f, o, o.v.ty.d[v], good)), ty)
}

// ---- contracts at a call ------------------------------------------------------------------------------------------------------------------
// `requires` of d for the arguments in activation a. The answer: what the caller owes and nobody tests in a release build
fn ob_owe(mut f: Front, mut o: Ob, n: int, a: int, d: int) -> int {
    let list = ob_clauses(f, d)
    mut owed = f_true(o.p)
    let act = o.x.act
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        if f.ast.a.d[c] == CL_REQUIRES() && o.x.dead == 0 {
            let e = f.ast.c.d[c]
            let qd = o.k.qd
            ob_act_enter(o, a)
            let whole = ob_claim(f, o, e)
            let x = if o.k.qd == f_true(o.p) { whole } else { ob_clause(f, o, e) }
            ob_act_enter(o, act)
            // The body of a `prove fn` or lemma has no test of its own: its callers prove all of it
            let all = ob_is_strict(f, d)
            let cheap = ob_cheap(f, o, e)
            if o.x.cl != 0 {
                // A call inside of a clause goes through the tests at the entry, and only the cheap ones exist in every build
                if cheap { o.x.def = ob_and(o, o.x.def, x) }
                o.k.qd = ob_and(o, qd, whole)
            } else {
                if cheap && !all {
                    mut known = false
                    o.go.vact = a
                    if o.x.quiet == 0 { known = ob_register(f, o, n, GO_REQUIRES(), whole, n, c, 0) }
                    o.go.vact = 0 - 1
                    if !known { ob_fact(o, x) }
                } else {
                    o.go.vact = a
                    mut shown = false
                    if o.x.quiet == 0 { shown = ob_register(f, o, n, if all { GO_MUST() } else { GO_OWED() }, whole, n, c, 1) }
                    o.go.vact = 0 - 1
                    // Proved already: what the function promises does not depend on it any more
                    if !shown {
                        ob_soft(o, x)
                        owed = ob_and(o, owed, whole)
                    }
                }
            }
        }
    }
    return owed
}

fn ob_is_strict(f: Front, d: int) -> bool {
    let n = f.de.node.d[d]
    if n == 0 || f.de.kind.d[d] != D_FN() { return false }
    return dec_has(f.ast, n, RF_PROVE()) || dec_has(f.ast, n, RF_LEMMA()) || dec_has(f.ast, n, RF_NOTRAP()) || dec_has(f.ast, n, RF_TOTAL())
}

// `ensures` of d after the call gave r. Inside of a clause only of a function that ends: a promise of one that never comes back may be false
// open: d belongs to a trait and some impl runs. Every impl of the program has to prove what its trait promises (oblig_impl.r), those of the library
// are not asked, and the body of the trait itself tests what is cheap
fn ob_promised(mut f: Front, mut o: Ob, a: int, d: int, r: int, owed: int, open: bool) {
    let list = ob_clauses(f, d)
    if list_len(f.ast, list) == 0 || o.x.nq > 0 || o.x.dead != 0 { return }
    if o.x.cl != 0 && (ob_about(f, o, d) & AB_WILD()) != 0 && !dec_has(f.ast, f.de.node.d[d], RF_TOTAL()) { return }
    let act = o.x.act
    let res = o.x.res
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        if f.ast.a.d[c] == CL_ENSURES() {
            let e = f.ast.c.d[c]
            let qd = o.k.qd
            ob_act_enter(o, a)
            o.x.res = r
            let x = ob_clause(f, o, e)
            ob_act_enter(o, act)
            o.k.qd = qd
            // Tested at the return or proved for all runs in which its `requires` are true. What is not known yet may turn out as either
            // The machine code of an impl tests its own clauses, not those of its trait
            let tested = ob_tested(f, o, e, BT_ENSURES()) && !ob_is_strict(f, d) && !ob_of_trait(f, d)
            let word = open && pkg_of(f, d) != 1 && (dec(f.ast, f.de.node.d[d], R_BODY()) == 0 || ob_tested(f, o, e, BT_ENSURES()) || ob_promise_kept(o, d, e))
            if word || !open && (tested || ob_believed(f, d) || ob_promise_kept(o, d, e)) { ob_fact(o, f_implies(o.p, owed, x)) } else { ob_soft(o, x) }
        }
    }
    o.x.res = res
}

// Is the clause e of d proved? A function that calls itself may use its own promise: it is walked again without it when it turns out false
fn ob_promise_kept(mut o: Ob, d: int, e: int) -> bool {
    while o.sm.st.n <= d { ints_push(o.sm.st, 0) }
    let s = o.sm.st.d[d]
    if s == SM_DONE() { return outcome(o, e, GO_ENSURES()) == OUT_PROVED() }
    if s == SM_OPEN() && o.x.top == d {
        o.sm.own = 1
        return true
    }
    return false
}

// ---- calls that are not walked -----------------------------------------------------------------------------------------------------------------
// What d changes is unknown afterwards, its result is something of type ty
fn ob_outside(mut f: Front, mut o: Ob, n: int, d: int, base: int, np: int, ty: int, xt: int) -> int {
    let pure = ob_pure(f, o, d, base, np, ty, xt)
    if pure != 0 { return pure }
    return ob_unknown_call(f, o, n, base, np, ty)
}

fn ob_unknown_call(mut f: Front, mut o: Ob, n: int, base: int, np: int, ty: int) -> int {
    mut behind = 0
    for i in irange(0, np) {
        let v = o.av.d[base + i]
        if v > 0 {
            if o.v.k.d[v] == VK_ALIAS() {
                ob_renew_place(f, o, o.v.a.d[v])
                behind = o.v.a.d[v]
            } else { ob_escape(f, o, v) }
        }
    }
    if f.ty.kind.d[ty] == K_MUT() {
        let t = ty_head(f.ty, f.ty.a.d[ty])
        if behind == 0 { return ob_fresh(o, t, 0) }
        return ob_alias(o, ob_place(o, PL_BEHIND(), behind, 0, 0, t))
    }
    if ty == TY_UNIT() { return ob_unit(o) }
    return ob_fresh(o, ty, ob_name(o, NK_RESULT(), n, 0))
}

fn ob_renew_place(mut f: Front, mut o: Ob, pl: int) {
    let old = ob_load(f, o, pl)
    if old == 0 { return }
    let ty = o.v.ty.d[old]
    ob_escape(f, o, old)
    let new = ob_fresh(o, ty, ob_like(o, old))
    // An exclusive run keeps its length, whoever changes it
    if f.ty.kind.d[ty] == K_MRUN() || f.ty.kind.d[ty] == K_ARR() || o.pl.k.d[pl] == PL_CUT() { let grown = ob_len(f, o, old) ; o.v.ln.d[new] = grown }
    ob_save(f, o, pl, new)
}

// The value of a function without effects: the same unknown for the same arguments. 0 = it cannot be written so
fn ob_pure(mut f: Front, mut o: Ob, d: int, base: int, np: int, ty: int, xt: int) -> int {
    if (ob_about(f, o, d) & AB_PURE()) == 0 { return 0 }
    let s = ob_shape(f, o, ty)
    if s != SH_INT() && s != SH_FLOAT() && s != SH_THING() { return 0 }
    let from = o.wk.n
    for i in irange(0, np) { if !ob_flat(f, o, o.av.d[base + i], 3) || o.wk.n - from > 16 { o.wk.n = from ; return 0 } }
    let g = ob_pure_fn(f, o, d, ty, s, xt)
    o.ar.n = 0
    for j in irange(from, o.wk.n) { ints_push(o.ar, o.wk.d[j]) }
    o.wk.n = from
    if o.ar.n == 0 { ints_push(o.ar, t_int(o.p, 0)) }
    return ob_int(o, t_app(o.p, g, o.ar), ty)
}

// The unknown function that stands for d with results of type ty
fn ob_pure_fn(mut f: Front, mut o: Ob, d: int, ty: int, s: int, xt: int) -> int {
    let v = ob_val(o, VK_THING(), d, 1, xt, ty)
    if o.v.t.d[v] == 0 {
        mut lo = 0
        mut hi = 0
        if s == SH_INT() {
            lo = ob_lo(f, o, ty)
            hi = ob_hi(f, o, ty)
        }
        let g = t_fun(o.p, ob_name(o, NK_FUN(), 7, d), lo, hi)
        pv_born(o.p, g, 0)
        o.v.t.d[v] = g
    }
    return o.v.t.d[v]
}

// The terms a value consists of, pushed on o.wk; false = it has parts the prover cannot compare
fn ob_flat(mut f: Front, mut o: Ob, v0: int, deep: int) -> bool {
    let v = ob_plain(f, o, v0)
    if v <= 0 { return false }
    let ty = o.v.ty.d[v]
    let s = ob_shape(f, o, ty)
    if s == SH_FN() || deep == 0 { return false }
    if s == SH_INT() || s == SH_FLOAT() || s == SH_THING() {
        let t = ob_term(f, o, v)
        ints_push(o.wk, t)
        return true
    }
    if s == SH_RUN() {
        if !ob_is_leaf_run(f, o, ty) { return false }
        let r = ob_run(f, o, v)
        let l = ob_len(f, o, v)
        ints_push(o.wk, r)
        ints_push(o.wk, l)
        return true
    }
    for i in irange(0, ob_nparts(f, o, ty)) { if !ob_flat(f, o, ob_part(f, o, v, i), deep - 1) { return false } }
    return true
}

// ---- structures and variants ----------------------------------------------------------------------------------------------------------------------
fn ob_new_struct(mut f: Front, mut o: Ob, n: int, ty: int) -> int {
    let list = f.ast.b.d[n]
    let from = o.wk.n
    mut old = 0
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        let v = ob_expr(f, o, f.ast.a.d[a])
        if rk(f.ast.rf.d[a]) == RK_FIELD() {
            ints_push(o.wk, rnum(f.ast.rf.d[a]))
            ints_push(o.wk, v)
        } else { old = v }
    }
    if o.x.dead != 0 { o.wk.n = from ; return 0 }
    let s = ob_shape(f, o, ty)
    if s != SH_PARTS() || f.ty.kind.d[ty] != K_NOM() {
        for j in irange(0, (o.wk.n - from) / 2) { ob_escape(f, o, o.wk.d[from + 2 * j + 1]) }
        o.wk.n = from
        // List<int>() has no elements
        if s == SH_RUN() && list_len(f.ast, list) == 0 { return ob_list(o, from, ty) }
        return ob_fresh(o, ty, 0)
    }
    let r = ob_make(f, o, ty, old)
    let d = f.ty.a.d[ty]
    if old == 0 { ob_new_defaults(f, o, r, d, ty, from) }
    while o.wk.n > from {
        o.wk.n -= 2
        ob_put(o, r, o.wk.d[o.wk.n], o.wk.d[o.wk.n + 1])
    }
    ob_holds(f, o, n, r, ty)
    return r
}

// Fields that are not in the list o.wk[from ..] get their defaults
fn ob_new_defaults(mut f: Front, mut o: Ob, r: int, d: int, ty: int, from: int) {
    let first = info(f, d, I_FIELDS())
    for k in irange(0, info(f, d, I_NFIELDS())) {
        let e = f.de.pool.d[first + k * FI_SIZE() + FI_DEFAULT()]
        mut given = false
        for m in irange(0, (o.wk.n - from) / 2) { if o.wk.d[from + 2 * m] == k { given = true } }
        if !given {
            let v = if e != 0 { ob_outer_value(f, o, d, e, f.ty.b.d[ty]) } else { ob_fresh(o, ob_part_ty(f, o, ty, k), 0) }
            ob_put(o, r, k, v)
        }
    }
}

fn ob_new_variant(mut f: Front, mut o: Ob, n: int, ty: int, i: int) -> int {
    let list = f.ast.b.d[n]
    let from = o.wk.n
    for j in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, j)
        let v = ob_expr(f, o, f.ast.a.d[a])
        ints_push(o.wk, if rk(f.ast.rf.d[a]) == RK_FIELD() { rnum(f.ast.rf.d[a]) } else { j })
        ints_push(o.wk, v)
    }
    if o.x.dead != 0 { o.wk.n = from ; return 0 }
    let r = ob_variant(f, o, ty, i)
    let at = ob_variant_at(f, o, ty, i)
    while o.wk.n > from {
        o.wk.n -= 2
        ob_put(o, r, at + o.wk.d[o.wk.n], o.wk.d[o.wk.n + 1])
    }
    return r
}

// The value of expression e that belongs to declaration d: a default, a constant
fn ob_outer_value(mut f: Front, mut o: Ob, d: int, e: int, args: int) -> int {
    let act = o.x.act
    let quiet = o.x.quiet
    let a = ob_act_new(f, o, d, 0)
    if args != 0 { o.ac.args.d[a] = args ; o.ac.par.d[a] = info(f, d, I_GENS()) }
    ob_act_enter(o, a)
    o.x.quiet = 1
    let v = ob_expr(f, o, e)
    ob_act_enter(o, act)
    o.x.quiet = quiet
    return v
}

// The value of constant d. Computing it happens in no run of this program: nothing is learned from it, and what it needs exists
fn ob_const_value(mut f: Front, mut o: Ob, d: int, ty: int, args: int) -> int {
    // int.MAX: the impls for numbers stand in the core and say what the type says
    if f.de.kind.d[d] == D_CONST() && is_int_ty(ty) && pkg_of(f, d) == 1 && f.de.own.d[d] != 0 {
        if f.de.name.d[d] == name_of_str(f.nm, "MAX") { return ob_int(o, ob_hi(f, o, ty), ty) }
        if f.de.name.d[d] == name_of_str(f.nm, "MIN") { return ob_int(o, ob_lo(f, o, ty), ty) }
    }
    // A constant of a trait or of a type with parameters has a value for each list of types
    if f.de.kind.d[d] != D_CONST() || f.de.state.d[d] < 4 || o.x.calls > 20 || o.x.nq > 0 || args != 0 || ob_of_trait(f, d) { return ob_const_old(f, o, d, ty, args) }
    let memo = ob_val(o, VK_THING(), d, 2, 0, ty)
    if o.v.fu.d[memo] != 0 { return o.v.fu.d[memo] }
    let e = dec(f.ast, f.de.node.d[d], R_BODY())
    let r = ob_old_fresh(o, ty)
    o.v.fu.d[memo] = r
    if e == 0 { return r }
    let node = ob_open(o)
    let fix = o.x.fix
    o.x.calls += 1
    o.x.fix = 1
    let v = ob_outer_value(f, o, d, e, 0)
    o.x.fix = fix
    o.x.calls -= 1
    ob_way(o, node, f_true(o.p))
    if v == 0 { return r }
    let w = ob_retype(f, o, v, ty)
    o.v.fu.d[memo] = w
    return w
}

// The value made before, or something unknown of the same age as the program
fn ob_const_old(mut f: Front, mut o: Ob, d: int, ty: int, args: int) -> int {
    let memo = ob_val(o, VK_THING(), d, 2, args, ty)
    if o.v.fu.d[memo] == 0 { let grown = ob_old_fresh(o, ty) ; o.v.fu.d[memo] = grown }
    return o.v.fu.d[memo]
}

// Something unknown that never changes
fn ob_old_fresh(mut o: Ob, ty: int) -> int { return val_push(o.v, VK_FRESH(), 0, 0, 0, ty, 0) }

// ---- invariants of structures ------------------------------------------------------------------------------------------------------------------
// They are owed where a value is made, before it is given away and at the end of a function that changed it (spec 4.2)
// n < 0: at node -n, and the clauses with a loop inside have to be proved
fn ob_holds(mut f: Front, mut o: Ob, n: int, v: int, ty: int) { ob_holds_in(f, o, n, v, ty, 3) }

fn ob_holds_in(mut f: Front, mut o: Ob, n0: int, v: int, ty: int, deep: int) {
    if o.x.cl != 0 || o.x.nq > 0 || o.x.dead != 0 || v == 0 || deep == 0 { return }
    if !ob_promises(f, o, ty, deep) { return }
    let n = if n0 < 0 { 0 - n0 } else { n0 }
    for k in irange(0, ob_nparts(f, o, ty)) { if ob_promises(f, o, ob_part_ty(f, o, ty, k), deep - 1) { ob_holds_in(f, o, n0, ob_part(f, o, v, k), ob_part_ty(f, o, ty, k), deep - 1) } }
    if f.ty.kind.d[ty] != K_NOM() { return }
    let d = f.ty.a.d[ty]
    if !ob_has_clause(f, d, CL_INVARIANT()) { return }
    // Known already: the machine code need not test it again
    if ob_is_good(o, v) { if o.x.quiet == 0 { ob_answer(o, n, GO_INV(), OUT_PROVED(), 0 - 1) } ; return }
    let list = ob_clauses(f, d)
    mut sure = true
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        if f.ast.a.d[c] == CL_INVARIANT() {
            let e = f.ast.c.d[c]
            let whole = ob_invariant_of(f, o, d, e, v, ty, true)
            let x = if o.k.qd == f_true(o.p) { whole } else { ob_invariant_of(f, o, d, e, v, ty, false) }
            let cheap = ob_cheap(f, o, e)
            mut known = false
            if o.x.quiet == 0 { known = ob_register(f, o, n, if n0 < 0 && !cheap { GO_MUST() } else { GO_INV() }, whole, n, c, b2i(!cheap)) }
            if !known { if ob_tested(f, o, e, BT_STRUCT()) { ob_fact(o, x) } else { sure = false ; ob_soft(o, x) } }
        }
    }
    if sure { ints_push(o.good, v) ; ints_push(o.good, o.x.here) }
}

// Values whose invariant is known already at this position: it became known on the way that leads here
fn ob_is_good(o: Ob, v: int) -> bool {
    mut i = o.good.n - 2
    while i >= 0 && i > o.good.n - 200 {
        if o.good.d[i] == v {
            let at = o.good.d[i + 1]
            mut x = o.x.here
            mut left = 400
            while o.fc.deep.d[x] > o.fc.deep.d[at] && left > 0 { x = o.fc.up.d[x] ; left -= 1 }
            if x == at { return true }
        }
        i -= 2
    }
    return false
}

fn ob_invariant_of(mut f: Front, mut o: Ob, d: int, e: int, v: int, ty: int, claim: bool) -> int {
    let act = o.x.act
    let outer = o.x.self
    let a = ob_act_new(f, o, d, 0)
    if f.ty.b.d[ty] != 0 { o.ac.args.d[a] = f.ty.b.d[ty] ; o.ac.par.d[a] = info(f, d, I_GENS()) }
    ob_act_enter(o, a)
    o.x.self = v
    let x = if claim { ob_claim(f, o, e) } else { ob_clause(f, o, e) }
    o.x.self = outer
    ob_act_enter(o, act)
    return x
}

// A call inside of a clause: nobody tests there that the values it gets keep their invariants, and what the function promises rests on them
fn ob_shaky(mut f: Front, mut o: Ob, base: int, np: int) -> bool {
    for i in irange(0, np) {
        let v = ob_plain(f, o, max2(o.av.d[base + i], 0))
        if v > 0 { if ob_unsure(f, o, v, o.v.ty.d[v], 3) { return true } }
    }
    return false
}
fn ob_unsure(mut f: Front, mut o: Ob, v: int, ty: int, deep: int) -> bool {
    if v == 0 || !ob_promises(f, o, ty, deep) { return false }
    if f.ty.kind.d[ty] == K_NOM() { if ob_has_clause(f, f.ty.a.d[ty], CL_INVARIANT()) && !ob_is_good(o, v) { return true } }
    for k in irange(0, ob_nparts(f, o, ty)) { if ob_unsure(f, o, ob_part(f, o, v, k), ob_part_ty(f, o, ty, k), deep - 1) { return true } }
    return false
}

// Values given to another function keep their promise
// all: a `prove fn` gets them, whose body takes invariants with a loop inside for true: like its `requires` the caller has to prove them
fn ob_given(mut f: Front, mut o: Ob, n: int, base: int, np: int, all: bool) {
    if o.x.cl != 0 { return }
    for i in irange(0, np) {
        let v = ob_plain(f, o, max2(o.av.d[base + i], 0))
        if v > 0 { ob_holds(f, o, if all { 0 - n } else { n }, v, o.v.ty.d[v]) }
    }
}

// v came from outside: its invariants, and those of its parts, are known
fn ob_received(mut f: Front, mut o: Ob, v0: int, deep: int) {
    let v = ob_plain(f, o, v0)
    if v <= 0 || deep == 0 || o.x.cl != 0 || o.x.nq > 0 || o.x.dead != 0 { return }
    let ty = o.v.ty.d[v]
    if ob_shape(f, o, ty) != SH_PARTS() || !ob_promises(f, o, ty, deep) { return }
    if f.ty.kind.d[ty] == K_NOM() {
        let d = f.ty.a.d[ty]
        if ob_has_clause(f, d, CL_INVARIANT()) && !ob_is_good(o, v) {
            let list = ob_clauses(f, d)
            mut sure = true
            for i in irange(0, list_len(f.ast, list)) {
                let c = list_at(f.ast, list, i)
                if f.ast.a.d[c] == CL_INVARIANT() {
                    let x = ob_invariant_of(f, o, d, f.ast.c.d[c], v, ty, false)
                    if ob_tested(f, o, f.ast.c.d[c], BT_STRUCT()) || o.sm.given != 0 { ob_fact(o, x) } else { sure = false ; ob_soft(o, x) }
                }
            }
            if sure { ints_push(o.good, v) ; ints_push(o.good, o.x.here) }
        }
    }
    for k in irange(0, ob_nparts(f, o, ty)) { if ob_promises(f, o, ob_part_ty(f, o, ty, k), deep - 1) { ob_received(f, o, ob_part(f, o, v, k), deep - 1) } }
}

// Is there an invariant in a value of this type, not more than deep levels down?
fn ob_promises(mut f: Front, mut o: Ob, ty: int, deep: int) -> bool {
    if deep == 0 || ob_shape(f, o, ty) != SH_PARTS() { return false }
    let known = (o.sh.pr.d[ty] >> (2 * deep)) & 3
    if known != 0 { return known == 2 }
    mut yes = false
    if f.ty.kind.d[ty] == K_NOM() { yes = ob_has_clause(f, f.ty.a.d[ty], CL_INVARIANT()) }
    for i in irange(0, ob_nparts(f, o, ty)) { if !yes { yes = ob_promises(f, o, ob_part_ty(f, o, ty, i), deep - 1) } }
    o.sh.pr.d[ty] += (1 + b2i(yes)) << (2 * deep)
    return yes
}

// ---- operators and indices that are functions of traits ---------------------------------------------------------------------------------------------
fn ob_operator(mut f: Front, mut o: Ob, n: int, d: int, x: int, y: int, ty: int) -> int {
    if f.de.kind.d[d] != D_FN() { return ob_fresh(o, ty, 0) }
    // Comparisons go through eq and cmp: what those answer is not what the operator means
    let k = f.ast.k.d[n]
    let op = if k == N_ASSIGN() { f.ast.b.d[n] } else { f.ast.a.d[n] }
    if k == N_BIN() && op >= OP_EQ() && op <= OP_GE() { return ob_fresh(o, ty, 0) }
    if !sig(f, d) { return ob_fresh(o, ty, 0) }
    let base = o.av.n
    for i in irange(0, info(f, d, I_NPAR())) { ints_push(o.av, 0 - 1) }
    if o.av.n > base { o.av.d[base] = x }
    if o.av.n > base + 1 { o.av.d[base + 1] = y }
    let r = ob_apply(f, o, n, d, ob_sub_list(f, o, f.ast.xt.d[n]), base, ty)
    o.av.n = base
    return r
}

fn ob_index_call(mut f: Front, mut o: Ob, n: int) -> int {
    let d = rnum(f.ast.rf.d[n])
    let ty = ob_ty(f, o, n)
    if f.de.kind.d[d] != D_FN() { return ob_skip(f, o, n) }
    if !sig(f, d) { return ob_skip(f, o, n) }
    let base = o.av.n
    let np = info(f, d, I_NPAR())
    let list = f.ast.b.d[n]
    for i in irange(0, np) { ints_push(o.av, 0 - 1) }
    if np > 0 {
        let whom = ob_receiver(f, o, f.ast.a.d[n], d)
        o.av.d[base] = whom
    }
    for j in irange(0, list_len(f.ast, list)) {
        let v = ob_expr(f, o, list_at(f.ast, list, j))
        if 1 + j < np { o.av.d[base + 1 + j] = v }
    }
    mut r = 0
    if o.x.dead == 0 { r = ob_apply(f, o, n, d, ob_sub_list(f, o, f.ast.xt.d[n]), base, ty) }
    o.av.n = base
    return r
}

// What the method iter() of v gives
fn ob_iter_of(mut f: Front, mut o: Ob, n: int, v: int, ty: int) -> int {
    // A Seq: Cursor(from: v, i: 0), see std/core/seq.rush
    let x = ob_plain(f, o, v)
    if x != 0 && f.ty.kind.d[ty] == K_NOM() && f.lang.d[LANG_CURSOR()] != 0 {
        if f.ty.a.d[ty] == f.lang.d[LANG_CURSOR()] && ob_nparts(f, o, ty) == 2 {
            let s = ob_part_ty(f, o, ty, 0)
            mut from = x
            if o.v.ty.d[x] != s {
                from = 0
                if ob_shape(f, o, s) == SH_RUN() && ob_shape(f, o, o.v.ty.d[x]) == SH_RUN() {
                    if ob_elem(f, o, s) == ob_elem(f, o, o.v.ty.d[x]) { from = ob_cut(f, o, x, t_int(o.p, 0), ob_len(f, o, x), s) }
                }
            }
            if from != 0 {
                let r = ob_make(f, o, ty, 0)
                ob_put(o, r, 0, from)
                ob_put(o, r, 1, ob_int(o, t_int(o.p, 0), TY_INT()))
                return r
            }
        }
    }
    ob_escape(f, o, v)
    if f.ast.k.d[n] == N_MUT() {
        ob_scan_begin(o)
        ob_scan_change(f, o, n, false)
        ob_forget_found(f, o)
    }
    return ob_fresh(o, ty, 0)
}

// ---- functions as values -------------------------------------------------------------------------------------------------------------------------------
// A closure knows its node, its maker, and the values that the variables it uses had when it was made: pool = count, then slot and value of each
fn ob_closure(mut f: Front, mut o: Ob, n: int) -> int {
    let caps = f.ast.xt.d[n]
    let count = list_len(f.ast, caps)
    let from = o.wk.n
    for i in irange(0, count) {
        let slot = ob_slot(f, o, list_at(f.ast, caps, i))
        let now = ob_get(f, o, slot)
        ints_push(o.wk, slot)
        ints_push(o.wk, now)
    }
    let at = ints_push(o.v.pool, count)
    for j in irange(from, o.wk.n) { ints_push(o.v.pool, o.wk.d[j]) }
    o.wk.n = from
    let v = val_push(o.v, VK_FN(), n, o.x.act, at, ob_ty(f, o, n), o.lp.l.n)
    // Its checks belong to the function that is walked, or to one whose checks nobody asks for here
    ints_push(o.fq, v)
    ints_push(o.fq, o.x.quiet)
    return v
}

fn ob_closure_quiet(o: Ob, v: int) -> int {
    mut i = o.fq.n - 2
    while i >= 0 {
        if o.fq.d[i] == v { return o.fq.d[i + 1] }
        i -= 2
    }
    return 1
}

fn ob_call_value(mut f: Front, mut o: Ob, n: int, ty: int) -> int {
    let g = ob_expr(f, o, f.ast.a.d[n])
    let base = o.av.n
    let count = list_len(f.ast, f.ast.b.d[n])
    for i in irange(0, count) { ints_push(o.av, 0) }
    ob_args(f, o, n, base, count)
    mut r = 0
    if o.x.dead == 0 { r = ob_call_fn(f, o, n, g, base, count, ty) }
    o.av.n = base
    if ty == TY_NEVER() { o.x.dead = 1 }
    return r
}

// The function value g is called with o.av[base .. base + count]
fn ob_call_fn(mut f: Front, mut o: Ob, n: int, g: int, base: int, count: int, ty: int) -> int {
    let k = if g == 0 { 0 } else { o.v.k.d[g] }
    if k == VK_FNREF() {
        let d = o.v.a.d[g]
        if d < 0 {
            let r = ob_variant(f, o, ty, 0 - d - 1)
            let at = ob_variant_at(f, o, ty, 0 - d - 1)
            for i in irange(0, count) { ob_put(o, r, at + i, o.av.d[base + i]) }
            return r
        }
        if sig(f, d) { if info(f, d, I_NPAR()) == count { return ob_apply(f, o, n, d, o.v.b.d[g], base, ty) } }
    }
    if k == VK_FN() || k == VK_BODY() {
        if !ob_running(o, g) && o.x.calls < 40 && o.x.nodes > 0 && o.x.nq == 0 { return ob_call_closure(f, o, g, base, count, ty) }
        ob_free_closure(f, o, g)
        ob_poison(o, g)
    }
    // Nobody knows what it does: not in a function that never fails
    if o.x.quiet == 0 && o.x.cl == 0 && im_flagged(f, o.x.top) { ob_register(f, o, n, GO_CALM(), f_false(o.p), n, 0, 0) }
    return ob_unknown_call(f, o, n, base, count, ty)
}

fn ob_running(o: Ob, g: int) -> bool {
    for i in irange(0, o.run.n) { if o.run.d[i] == g { return true } }
    return false
}

fn ob_call_closure(mut f: Front, mut o: Ob, g: int, base: int, count: int, ty: int) -> int {
    let n = o.v.a.d[g]
    let a = o.v.b.d[g]
    let ps = if o.v.k.d[g] == VK_FN() { f.ast.a.d[n] } else { 0 }
    let act = o.x.act
    ob_act_enter(o, a)
    // Variables that the closure only reads are seen as they were when it was made (rule S); they are put aside meanwhile
    let from = o.wk.n
    if o.v.k.d[g] == VK_FN() { ob_as_made(f, o, g) }
    for i in irange(0, list_len(f.ast, ps)) {
        let p = f.ast.a.d[list_at(f.ast, ps, i)]
        let v = if i < count { o.av.d[base + i] } else { 0 }
        let pl = ob_alias_place(o, v)
        ob_match(f, o, p, if pl != 0 { ob_load(f, o, pl) } else { v }, pl)
    }
    ob_act_enter(o, act)
    ints_push(o.run, g)
    mut r = 0
    if o.v.k.d[g] == VK_BODY() { r = ob_round(f, o, g, if count > 0 { o.av.d[base] } else { 0 }) } else {
        let t = o.v.ty.d[g]
        let rt = if f.ty.kind.d[t] == K_FN() { ty_head(f.ty, f.ty.b.d[t]) } else { ty }
        r = ob_run_body(f, o, a, f.ast.c.d[n], rt, ob_closure_quiet(o, g), true)
    }
    o.run.n -= 1
    while o.wk.n > from {
        o.wk.n -= 2
        ob_set(o, o.wk.d[o.wk.n], o.wk.d[o.wk.n + 1])
    }
    return r
}

fn ob_as_made(mut f: Front, mut o: Ob, g: int) {
    let at = o.v.c.d[g]
    let count = o.v.pool.d[at]
    mut moved = false
    for i in irange(0, count) { if ob_get(f, o, o.v.pool.d[at + 1 + 2 * i]) != o.v.pool.d[at + 2 + 2 * i] { moved = true } }
    if !moved { return }
    ob_scan_begin(o)
    ob_scan_value(f, o, g)
    for m in irange(0, count) {
        let slot = o.v.pool.d[at + 1 + 2 * m]
        let was = o.v.pool.d[at + 2 + 2 * m]
        let now = o.cur.d[slot]
        if ob_get(f, o, slot) != was && !ob_scan_hits(f, o, slot) {
            ints_push(o.wk, slot)
            ints_push(o.wk, now)
            ob_set(o, slot, was)
        }
    }
}

// Does something that the last search has found lie in the variable at this slot, or behind it when it is another name?
fn ob_scan_hits(mut f: Front, mut o: Ob, slot: int) -> bool {
    mut root = slot
    let v = o.cur.d[slot]
    if v != 0 { if o.v.k.d[v] == VK_ALIAS() { ob_path_slot(f, o, slot, o.v.ty.d[v]) ; root = o.lp.s.root } }
    for j in irange(0, o.lp.s.slot.n) { if o.lp.s.slot.d[j] == root { return true } }
    return false
}

// The closure v is given to somebody the walk does not follow: it may run at any time from here on, with any arguments
// A variable that changes behind our back may hold closures itself: put aside, to be let go when the search is over
fn ob_closures_in(mut f: Front, mut o: Ob, v: int) { if o.v.k.d[v] != VK_ALIAS() { if ob_holds_fn(f, o, o.v.ty.d[v]) { ints_push(o.wk, v) } } }
fn ob_free_closure(mut f: Front, mut o: Ob, v: int) {
    for i in irange(0, o.freed.n) { if o.freed.d[i] == v { return } }
    ints_push(o.freed, v)
    ob_scan_begin(o)
    ob_scan_value(f, o, v)
    let held = o.wk.n
    mut hits = 0
    for j in irange(0, o.lp.s.slot.n) {
        let slot = o.lp.s.slot.d[j]
        if slot >= 0 && !ob_scan_own(o, slot) { if o.cur.d[slot] != 0 { o.vol.d[slot] = 1 ; hits += 1 ; ob_closures_in(f, o, o.cur.d[slot]) } }
    }
    if hits > 0 && o.x.nloop > 0 { o.lp.s.lost = 1 }
    ob_forget_found(f, o)
    while o.wk.n > held { o.wk.n -= 1 ; let c = o.wk.d[o.wk.n] ; ob_escape(f, o, c) }
    if o.v.k.d[v] == VK_BODY() || ob_running(o, v) || o.x.calls > 40 || o.x.nq > 0 { ob_poison(o, v) ; return }
    // Its checks once, for arguments and changed variables of any value; nothing of this counts afterwards
    let ps = f.ast.a.d[o.v.a.d[v]]
    let base = o.av.n
    let act = o.x.act
    ob_act_enter(o, o.v.b.d[v])
    for m in irange(0, list_len(f.ast, ps)) { ints_push(o.av, ob_fresh(o, ob_ty(f, o, list_at(f.ast, ps, m)), 0)) }
    ob_act_enter(o, act)
    let t = o.v.ty.d[v]
    let rt = if f.ty.kind.d[t] == K_FN() { ty_head(f.ty, f.ty.b.d[t]) } else { TY_UNIT() }
    let j2 = ob_open(o)
    ob_call_closure(f, o, v, base, o.av.n - base, rt)
    ob_way(o, j2, f_true(o.p))
    o.av.n = base
}

// Nothing inside of the closure v counts as decided
fn ob_poison(mut o: Ob, v: int) { ints_push(o.poison, o.v.a.d[v]) }

// An expression that runs at some later time
fn ob_later(mut f: Front, mut o: Ob, n: int) {
    ob_scan_begin(o)
    ob_scan(f, o, n)
    let held = o.wk.n
    for i in irange(0, o.lp.s.slot.n) {
        let slot = o.lp.s.slot.d[i]
        if slot >= 0 && !ob_scan_own(o, slot) {
            o.vol.d[slot] = 1
            if o.cur.d[slot] != 0 { ob_closures_in(f, o, o.cur.d[slot]) }
            if o.x.nloop > 0 { o.lp.s.lost = 1 }
        }
    }
    let base = o.wk.n
    for j in irange(0, o.lp.s.fns.n) { ints_push(o.wk, o.lp.s.fns.d[j]) }
    while o.wk.n > base {
        o.wk.n -= 1
        ob_poison(o, o.wk.d[o.wk.n])
    }
    while o.wk.n > held { o.wk.n -= 1 ; let c = o.wk.d[o.wk.n] ; ob_escape(f, o, c) }
}

// The name that statement n introduces without the walk knowing its value
fn ob_bind_unknown(mut f: Front, mut o: Ob, n: int) {
    let local = ob_quant_local(f, o, n)
    if local < 0 { return }
    ob_set(o, ob_slot(f, o, local), ob_fresh(o, ob_sub(f, o, f.lo.ty.d[local]), 0))
}

// ---- operations of the compiler -------------------------------------------------------------------------------------------------------------------------
fn ob_builtin(mut f: Front, mut o: Ob, n: int, b: int, base: int, np: int, ty: int) -> int {
    if b == B_STOP() {
        // The author stops the program here: no check, and nobody comes past it
        o.x.dead = 1
        if o.x.cl != 0 { o.x.def = f_false(o.p) }
        return 0
    }
    let x = if np > 0 { ob_plain(f, o, max2(o.av.d[base], 0)) } else { 0 }
    let s = ob_shape(f, o, ty)
    if b == B_LEN() || b == B_TEXT_LEN() { return ob_int(o, ob_len(f, o, x), TY_INT()) }
    if (b == B_PART() || b == B_MPART() || b == B_TEXT_PART()) && np == 3 && x != 0 {
        // A piece without a test: whoever calls it answers for the limits, nothing is concluded from them
        let from = ob_term(f, o, max2(o.av.d[base + 1], 0))
        let size = ob_term(f, o, max2(o.av.d[base + 2], 0))
        let pl = ob_alias_place(o, max2(o.av.d[base], 0))
        if b == B_MPART() && pl != 0 { return ob_alias(o, ob_place(o, PL_CUT(), pl, from, size, ty)) }
        return ob_cut(f, o, x, from, size, ty)
    }
    if x != 0 && s == SH_INT() && is_int_ty(ty) {
        let t = ob_shape(f, o, o.v.ty.d[x]) == SH_INT()
        if t && b >= B_POPCOUNT() && b <= B_CTZ() {
            let a = ob_term(f, o, x)
            let bits = if is_int_ty(o.v.ty.d[x]) { int_bits(o.v.ty.d[x]) } else { 64 }
            return ob_int(o, ob_small_unknown(f, o, 40 + b, a, o.v.ty.d[x], t_int(o.p, 0), t_int(o.p, bits)), ty)
        }
        if t && b == B_SAT() { return ob_int(o, t_max(o.p, ob_lo(f, o, ty), t_min(o.p, ob_hi(f, o, ty), ob_term(f, o, x))), ty) }
        if t && (b == B_WRAP() || b == B_BITS()) { return ob_int(o, ob_wrap(f, o, ob_term(f, o, x), ty), ty) }
    }
    if b >= B_SQRT() && b <= B_FMAX() && x != 0 && s == SH_FLOAT() && np <= 2 {
        let y = if np > 1 { ob_plain(f, o, max2(o.av.d[base + 1], 0)) } else { 0 }
        return ob_val(o, VK_FOP(), 200 + b, x, y, ty)
    }
    let r = ob_unknown_call(f, o, n, base, np, ty)
    if (b == B_SIZE_OF() || b == B_ALIGN_OF()) && o.x.nq == 0 && o.x.cl == 0 { ob_fact(o, f_le(o.p, t_int(o.p, 0), ob_term(f, o, r))) }
    return r
}

// Operation op on a, whose results lie between lo and hi: the same for equal numbers of the same type
fn ob_small_unknown(mut f: Front, mut o: Ob, op: int, a: int, ty: int, lo: int, hi: int) -> int {
    let v = ob_val(o, VK_THING(), op, 3, ty, TY_INT())
    if o.v.t.d[v] == 0 {
        let g = t_fun(o.p, ob_name(o, NK_FUN(), 8, op), lo, hi)
        pv_born(o.p, g, 0)
        o.v.t.d[v] = g
    }
    return t_app1(o.p, o.v.t.d[v], a)
}
