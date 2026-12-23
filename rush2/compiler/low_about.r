// What is known about a function without walking it: loops, effects, whether it ends. The proofs (oblig*.r) and the lowering ask the same questions,
// because a clause that is not proved is a fact only where the machine code tests it.

struct About {
    df: Ints, nest: int,        // by declaration: AB_*, 0 = not looked at; depth of the search
    wk: Ints,                   // a stack
    ck: Check                   // for bodies of the library that nobody has asked for yet
}
fn about_new(mut f: Front) -> About { return About { df: ints_new(1024), nest: 0, wk: ints_new(256), ck: check_new(f) } }

fn AB_DONE() -> int { return 1 }
fn AB_LOOP() -> int { return 2 }       // a loop, a recursion or something unknown is inside
fn AB_ONE() -> int { return 4 }        // the body is one expression without effects
fn AB_PURE() -> int { return 8 }       // equal arguments give equal results, nothing changes
fn AB_OPEN() -> int { return 16 }      // being looked at
fn AB_NATIVE() -> int { return 32 }    // raw memory: the body says nothing to the walk
fn AB_NONE() -> int { return 64 }      // no body to look at
fn AB_WILD() -> int { return 128 }     // nothing shows that it ends: while, loop, recursion, functions of others
fn AB_HOOK() -> int { return 256 }     // functions of traits are called: what they do is known where the types are
fn AB_SIZE() -> int { return 512 }     // + 512 * number of nodes

fn about(mut f: Front, mut a: About, d: int) -> int {
    while a.df.n <= d { ints_push(a.df, 0) }
    let known = a.df.d[d]
    if (known & AB_DONE()) != 0 { return known }
    if (known & AB_OPEN()) != 0 || a.nest > 300 { return AB_LOOP() + AB_NONE() + AB_WILD() + 1000000 * AB_SIZE() }
    a.df.d[d] = AB_OPEN()
    a.nest += 1
    let r = about_new_of(f, a, d) + AB_DONE()
    a.nest -= 1
    a.df.d[d] = r
    return r
}
fn about_new_of(mut f: Front, mut a: About, d: int) -> int {
    let none = AB_NONE() + AB_LOOP() + AB_WILD() + 1000000 * AB_SIZE()
    if f.de.kind.d[d] != D_FN() { return none }
    if !sig(f, d) { return none }
    let bi = builtin_no(f, d)
    if bi != 0 { return AB_NONE() + AB_SIZE() + b2i(!ob_raw_memory(bi)) * AB_PURE() }
    let body = dec(f.ast, f.de.node.d[d], R_BODY())
    if body != 0 && f.de.state.d[d] < 3 && pkg_of(f, d) == 1 { check_body(f, a.ck, d) }
    if body == 0 || f.de.state.d[d] < 4 { return none }
    let base = a.wk.n
    ints_push(a.wk, body)
    // bits: loop, effects, raw memory, perhaps without end, functions of traits; size
    mut mark = 0
    mut size = 0
    for i in irange(0, info(f, d, I_NPAR())) { if param_mut(f, d, i) { mark = bor(mark, 2) } }
    while a.wk.n > base && size < 100000 {
        a.wk.n -= 1
        let x = a.wk.d[a.wk.n]
        size += 1
        mark = bor(mark, about_node(f, a, x))
        kids(f.ast, a.wk, x)
    }
    a.wk.n = base
    if ob_believed(f, d) { mark = bor(mark, 4) }
    let one = f.ast.k.d[body] == N_BLOCK() && list_len(f.ast, f.ast.a.d[body]) == 0 && f.ast.b.d[body] != 0
    return size * AB_SIZE() + (mark & 1) * AB_LOOP() + b2i((mark & 18) == 0) * AB_PURE() + b2i(one && (mark & 6) == 0) * AB_ONE() + b2i((mark & 4) != 0) * AB_NATIVE() + b2i((mark & 8) != 0) * AB_WILD() +
           b2i((mark & 16) != 0) * AB_HOOK()
}
// What one node says about its function: 1 = may take long, 2 = has effects or an answer of its own, 4 = raw memory, 8 = perhaps without end,
// 16 = a function of a trait
fn about_node(mut f: Front, mut a: About, x: int) -> int {
    let k = f.ast.k.d[x]
    mut mark = 0
    if k == N_WHILE() || k == N_FOR() || k == N_LOOP() || k == N_REDUCE() || k == N_TLET() || k == N_QUANT() { mark = 1 }
    if k == N_WHILE() || k == N_LOOP() { mark = 9 }
    if k == N_FOR() { if f.ast.rf.d[x] != 0 && rnum(f.ast.rf.d[x]) == f.lang.d[LANG_ITER()] { mark = 9 } }
    if k == N_SPAWN() || k == N_ATTEMPT() || k == N_SCOPE() || k == N_DEFER() { mark = 11 }
    let rf = f.ast.rf.d[x]
    if rk(rf) == RK_CALLVAL() { mark = 11 }
    if (rk(rf) == RK_DECL() || rk(rf) == RK_METHOD()) && k != N_FOR() && k < N_LET() {
        let g = rnum(rf)
        if f.de.kind.d[g] == D_STATIC() { mark = bor(mark, 2) }
        if f.de.kind.d[g] == D_FN() {
            if ob_raw_memory(builtin_no(f, g)) { mark = bor(mark, 6) }
            if ob_of_trait(f, g) { if !ob_is_len(f, g) { mark = bor(mark, 24) } } else {
                let ab = about(f, a, g)
                if (ab & AB_LOOP()) != 0 { mark = bor(mark, 1) }
                if (ab & AB_WILD()) != 0 { mark = bor(mark, 8) }
                if (ab & AB_HOOK()) != 0 { mark = bor(mark, 16) } else { if (ab & AB_PURE()) == 0 { mark = bor(mark, 2) } }
            }
        }
    }
    if ob_is_shared(f, f.ast.ty.d[x]) { mark = bor(mark, 2) }
    return mark
}

// Is no loop inside of n (forall, exists, a sum, a call of a function with a loop or a recursion)? Such clauses are tested in every build where they
// are not proved, all others only by `rush test`. Proofs and lowering both ask this, so that a clause is a fact only where a test stands
fn about_quick(mut f: Front, mut a: About, n: int) -> bool {
    let base = a.wk.n
    ints_push(a.wk, n)
    mut cheap = true
    while a.wk.n > base {
        a.wk.n -= 1
        let x = a.wk.d[a.wk.n]
        if (about_node(f, a, x) & 17) != 0 { cheap = false }
        kids(f.ast, a.wk, x)
    }
    a.wk.n = base
    return cheap
}

fn ob_raw_memory(b: int) -> bool { return (b >= B_LOAD() && b <= B_FILL()) || (b >= B_COPY_TO() && b <= B_TEXT_PTR()) }

// Values that other threads change
fn ob_is_shared(f: Front, ty: int) -> bool {
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] != K_NOM() { return false }
    let d = f.ty.a.d[t]
    if d == 0 { return false }
    return d == f.lang.d[LANG_ATOMIC()] || d == f.lang.d[LANG_MUTEX()] || d == f.lang.d[LANG_CHANNEL()] || d == f.lang.d[LANG_ONCE()]
}

// A function of a trait: which one runs depends on the types
fn ob_of_trait(f: Front, d: int) -> bool {
    let own = f.de.own.d[d]
    if own == 0 { return false }
    return f.de.kind.d[own] == D_TRAIT()
}

fn ob_is_len(f: Front, g: int) -> bool { return f.de.name.d[g] == NM_LEN() }

// Contracts that nobody proves: @trusted, possible in native packages only, and functions without a body
fn ob_believed(f: Front, d: int) -> bool {
    if has_flag(f, d, DF_TRUSTED()) { return true }
    return dec_has(f.ast, f.de.node.d[d], RF_EXTERN())
}

// The numbers of `decreases a`, `decreases a, b` or `decreases (a, b)` in their order, appended to out
fn dec_items(f: Front, list: int, mut out: Ints) {
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        if f.ast.k.d[x] == N_TUPLE() { dec_items(f, f.ast.a.d[x], out) } else { ints_push(out, x) }
    }
}

// Is it proved that no two rounds of the par loop n use the same element of variable v, when one of them writes it? (oblig_par.r; every use of v in
// the loop is an element, a part or its length). false: nobody knows, or nothing was proved in this build
fn apart_proved(f: Front, n: int, v: int) -> bool {
    for i in irange(0, f.lo.apart.n / 3) { if f.lo.apart.d[3 * i] == n && f.lo.apart.d[3 * i + 1] == v { return f.lo.apart.d[3 * i + 2] == 1 } }
    return false
}
