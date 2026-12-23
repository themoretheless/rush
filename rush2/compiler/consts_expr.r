// Expressions inside of functions that are computed while compiling: conditions of `if const`, calls of @comptime functions.
//
// Such an expression names nothing that only the running program knows. What it may name besides constants are the types of the instance it stands
// in and the variables of loops over fields and variants: these are its surroundings (`env` of its row), written down in f.va.env0 so that the
// function made of it (kv_body) finds them again.

// The first name of a variable in expression n whose value only the running program has; 0 = none
fn kv_free(mut f: Front, mut g: Low, n: int) -> int {
    let from = g.s.ext.consts.w.n
    ints_push(g.s.ext.consts.w, n)
    mut found = 0
    while g.s.ext.consts.w.n > from {
        let x = ints_pop(g.s.ext.consts.w)
        let k = f.ast.k.d[x]
        if k == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL() {
            let v = rnum(f.ast.rf.d[x])
            let at = f.ast.at.d[f.lo.node.d[v]]
            // Those that the expression declares itself, and what loops over fields are made of
            let own = at >= f.ast.at.d[n] && at < f.ast.to.d[n]
            if !own && f.ty.kind.d[ty_head(f.ty, f.lo.ty.d[v])] != K_META() && (found == 0 || f.ast.at.d[x] < f.ast.at.d[found]) { found = x }
        }
        if k != N_NAME() { kids(f.ast, g.s.ext.consts.w, x) }
    }
    return found
}

// Does expression n contain work for the interpreter: a call, an operator that is a function? Questions about types are answered in place
fn kv_works(mut f: Front, mut g: Low, n: int) -> bool {
    let from = g.s.ext.consts.w.n
    ints_push(g.s.ext.consts.w, n)
    mut yes = false
    while g.s.ext.consts.w.n > from && !yes {
        let x = ints_pop(g.s.ext.consts.w)
        let k = f.ast.k.d[x]
        let r = rk(f.ast.rf.d[x])
        if (k == N_CALL() && r != RK_BUILTIN()) || k == N_INDEX() || k == N_FSTR() { yes = true }
        if k == N_BIN() {
            if r != 0 || f.ast.a.d[x] != OP_LAND() && f.ast.a.d[x] != OP_LOR() && ty_of(f, g, f.ast.b.d[x]) > TY_F64() || ty_of(f, g, f.ast.b.d[x]) == TY_STR() { yes = true }
        }
        if k != N_NAME() { kids(f.ast, g.s.ext.consts.w, x) }
    }
    g.s.ext.consts.w.n = from
    return yes
}
// Does it give names to parts of values? They are used behind it, so it stays where it is
fn kv_names(mut f: Front, mut g: Low, n: int) -> bool {
    let k = f.ast.k.d[n]
    if k == N_LETCOND() { return true }
    if k == N_IS() { return !plain_test(f, f.ast.b.d[n]) }
    if k == N_BIN() && (f.ast.a.d[n] == OP_LAND() || f.ast.a.d[n] == OP_LOR()) { return kv_names(f, g, f.ast.b.d[n]) || kv_names(f, g, f.ast.c.d[n]) }
    if k == N_UN() { return kv_names(f, g, f.ast.b.d[n]) }
    return false
}

// The surroundings of expression n: parameters of types, then for each variable of a loop over fields its number and the four numbers of the
// thing it is. Equal ones get the same number, which is above 0
fn kv_env(mut f: Front, mut g: Low, n: int) -> int {
    let start = f.va.env0.n
    ints_push(f.va.env0, 0)
    ints_push(f.va.env0, g.s.pars)
    let from = g.s.ext.consts.w.n
    ints_push(g.s.ext.consts.w, n)
    while g.s.ext.consts.w.n > from {
        let x = ints_pop(g.s.ext.consts.w)
        let k = f.ast.k.d[x]
        if k == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL() {
            let v = rnum(f.ast.rf.d[x])
            if f.ty.kind.d[ty_head(f.ty, f.lo.ty.d[v])] == K_META() && !kv_env_has(f, start, v) {
                let t = meta_thing(f, g, x)
                if g.dead == 0 {
                    ints_push(f.va.env0, v)
                    ints_push(f.va.env0, g.th.a.d[t])
                    ints_push(f.va.env0, g.th.b.d[t])
                    ints_push(f.va.env0, g.th.c.d[t])
                }
            }
        }
        if k != N_NAME() { kids(f.ast, g.s.ext.consts.w, x) }
    }
    f.va.env0.d[start] = f.va.env0.n - start
    mut h = 7
    for i in irange(start, f.va.env0.n) { h = m31(h * 16807 + f.va.env0.d[i] + 1) }
    mut p = tab_first(f.ix.tab, KT_ENV(), h)
    while p >= 0 {
        let old = f.ix.tab.val.d[p]
        if kv_env_same(f, old, start) { f.va.env0.n = start ; return old + 1 }
        p = f.ix.tab.next.d[p]
    }
    tab_add(f.ix.tab, KT_ENV(), h, start)
    return start + 1
}
fn kv_env_has(f: Front, start: int, v: int) -> bool {
    mut i = start + 2
    while i < f.va.env0.n {
        if f.va.env0.d[i] == v { return true }
        i += 4
    }
    return false
}
fn kv_env_same(f: Front, a: int, b: int) -> bool {
    for i in irange(0, f.va.env0.d[b]) { if f.va.env0.d[a + i] != f.va.env0.d[b + i] { return false } }
    return true
}

// The function of row r begins: its surroundings are there again
fn kv_env_enter(mut f: Front, mut g: Low, a: int, env: int) {
    if env == 0 { return }
    let s = env - 1
    ints_push(g.s.ext.consts.near, a)
    g.s.ac.pars.d[a] = f.va.env0.d[s + 1]
    act_enter(g, a)
    let n = f.va.env0.d[s]
    mut i = 2
    while i < n {
        let v = f.va.env0.d[s + i]
        let t = thing_new(g, CT_META(), f.va.env0.d[s + i + 1], f.va.env0.d[s + i + 2], f.va.env0.d[s + i + 3])
        // Loops around the expression are gone, and closures between them and it too: all variables belong to this activation
        let x = ints_push(g.s.vr.ty, f.lo.ty.d[v])
        ints_push(g.s.vr.pl, place_val(g, val1(g, t), row(f, g, f.lo.ty.d[v]), f.lo.ty.d[v]))
        ints_push(g.s.ext.consts.near, v)
        ints_push(g.s.ext.consts.near, x)
        i += 4
    }
}

// The row of loop variable v around the expression that is computed here, -1 = v is another variable. A function that is expanded inside may
// be the same one again, with variables of its own
fn kv_near(g: Low, v: int) -> int {
    mut a = g.s.act
    while a >= 0 && a != g.s.ext.consts.near.d[0] { a = g.s.ac.up.d[a] }
    if a < 0 { return 0 - 1 }
    mut i = 1
    while i < g.s.ext.consts.near.n {
        if g.s.ext.consts.near.d[i] == v { return g.s.ext.consts.near.d[i + 1] }
        i += 2
    }
    return 0 - 1
}

// The value of the closed expression n, without its conversions; the walk ends here when it is not known yet
fn kv_closed(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    if g.dead == 1 { return none_of(f, g, ty) }
    let env = kv_env(f, g, n)
    let r = kv_row(f, g.s.ac.d.d[g.s.act], g.s.args, n, env, ty)
    if g.dead == 1 || !kv_ready(f, g, r, n) { return none_of(f, g, ty) }
    return kv_use(f, g, f.va.val.d[r], ty, n)
}

// The condition of `if const`: 0 or 1; -1 = it is walked in place; -2 = control ends here
fn kv_cond(mut f: Front, mut g: Low, n: int) -> int {
    if g.dead == 1 { return 0 - 2 }
    let x = kv_free(f, g, n)
    if x != 0 {
        let e = low_err(f, g, 527, n)
        say(f, "the condition of `if const` is not known while compiling")
        why(f, e, f.ast.at.d[x])
        say_name(f, f.ast.a.d[x])
        say(f, " has its value only when the program runs; an `if` without `const` tests it then")
        g.dead = 1
        return 0 - 2
    }
    if f.ast.cv.d[n] != 0 || kv_names(f, g, n) || !kv_works(f, g, n) { return 0 - 1 }
    let v = kv_closed(f, g, n)
    if g.dead == 1 { return 0 - 2 }
    return b2i(cval(g, real(g, part(g, v, 0))) != 0)
}

// Call n of the @comptime function to: its value, computed now
fn kv_comptime(mut f: Front, mut g: Low, n: int, to: int) -> int {
    let x = kv_free(f, g, n)
    if x == 0 { return kv_closed(f, g, n) }
    let e = low_err(f, g, 524, x)
    say_name(f, f.ast.a.d[x])
    say(f, " has its value only when the program runs, but ")
    say_fn_path(f, to)
    say(f, " runs only while compiling: its arguments have to be constants")
    why(f, e, decl_at(f, to))
    say(f, "it is marked @comptime here; for values of the running program use a function without this mark")
    g.dead = 1
    return none_of(f, g, ty_of(f, g, n))
}
