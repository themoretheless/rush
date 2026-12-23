// assert P by exhaust: all cases are tried while compiling (spec 4.5).
//
// The function of such a row runs through the values of the leading `forall`s. It gives the address of a block of numbers: 0 when every case
// holds, otherwise 1 and the values of the first case that does not.

fn MOST_CASES() -> int { return 16777216 }

// Assertion n is met by a walk. Nothing of it is left in the program
fn kv_proof(mut f: Front, mut g: Low, n: int) {
    if g.dead == 1 { return }
    let c = f.ast.a.d[n]
    let x = kv_free(f, g, c)
    if x != 0 {
        let e = low_err(f, g, 526, n)
        say(f, "`by exhaust` tries all cases while compiling, but ")
        tell_name(f, f.ast.a.d[x])
        say(f, " has its value only when the program runs")
        why(f, e, f.ast.at.d[x])
        say(f, "say it for all values, `forall ")
        put_name(f.dg.text, f.nm, f.ast.a.d[x])
        say(f, ": u8: …`, or leave `by exhaust` out: then it is proved or tested here")
        g.dead = 1
        return
    }
    let many = kv_cases(f, g, c)
    if many > MOST_CASES() {
        let e2 = low_err(f, g, 526, n)
        say(f, "these are too many cases, `by exhaust` tries at most 16,777,216")
        why(f, e2, f.ast.at.d[c])
        say(f, "use smaller types or a range for one of the values")
        g.dead = 1
        return
    }
    let env = kv_env(f, g, c)
    if g.dead == 1 { return }
    let r = kv_row(f, g.s.ac.d.d[g.s.act], g.s.args, n, env, TY_INT())
    // A function that runs while compiling may be the one the statement is about: its statements are tried when nothing else is open
    if g.s.ext.consts.run == 1 { if f.va.state.d[r] == 0 { ints_push(f.va.owed, r) } ; return }
    kv_ready(f, g, r, n)
}

// The number of cases of the leading quantifiers over types and over ranges between known numbers. Other ranges are held by the budget
fn kv_cases(mut f: Front, mut g: Low, c: int) -> int {
    mut many = 1
    mut q = c
    mut out = ints_new(4)
    while f.ast.k.d[q] == N_QUANT() && f.ast.a.d[q] == 0 {
        if quant_typed(f, f.ast.c.d[q]) {
            let v = quant_local(f, g, q)
            if v > 0 { many = many * max2(1, domain_size(f, g, cty(f, g, f.lo.ty.d[v]))) }
        } else if f.ast.k.d[f.ast.c.d[q]] == N_RANGE() {
            let s = f.ast.c.d[q]
            if kv_number(f, f.ast.a.d[s], out) {
                let from = out.d[0]
                if kv_number(f, f.ast.b.d[s], out) {
                    // An empty range makes every statement about it true
                    let n = out.d[0] - from + f.ast.c.d[s]
                    if out.d[0] < from || n == 0 { return 0 }
                    many = many * if n < 0 { MOST_CASES() + 1 } else { min2(n, MOST_CASES() + 1) }
                }
            }
        }
        if many > MOST_CASES() { return many }
        q = f.ast.d.d[q]
    }
    return many
}

// A number as it is written, with a sign in front or not
fn kv_number(f: Front, n: int, mut out: Ints) -> bool {
    if n == 0 { return false }
    let minus = f.ast.k.d[n] == N_UN() && f.ast.a.d[n] == OP_NEG()
    let x = if minus { f.ast.b.d[n] } else { n }
    if f.ast.k.d[x] != N_INT() || f.ast.b.d[x] != 0 { return false }
    out.d[0] = if minus { 0 - f.ast.a.d[x] } else { f.ast.a.d[x] }
    return true
}

fn kv_proof_body(mut f: Front, mut g: Low, n: int) {
    let c = f.ast.a.d[n]
    mut k = 0
    mut q = c
    while f.ast.k.d[q] == N_QUANT() && f.ast.a.d[q] == 0 {
        k += 1
        q = f.ast.d.d[q]
    }
    let p = mem_alloc(f, g, region_task(g), num(g, 8 * (k + 1)))
    put_store(g, p, 0 - 1, 0, M_I64(), num(g, 0))
    let from = g.s.w2.n
    kv_proof_loops(f, g, c, p, from)
    g.s.w2.n = from
    ret1(g, p)
}
// g.s.w2 from `from` on: the loops that are open
fn kv_proof_loops(mut f: Front, mut g: Low, q: int, p: int, from: int) {
    if f.ast.k.d[q] == N_QUANT() && f.ast.a.d[q] == 0 {
        let c = quant_open(f, g, q)
        if c < 0 { return }
        ints_push(g.s.w2, count_at(g, c))
        kv_proof_loops(f, g, f.ast.d.d[q], p, from)
        count_close(g, c)
        return
    }
    let yes = join_open(g, 0)
    let no = join_open(g, 0)
    cond_vars(f, g, q)
    cond(f, g, q, yes, no)
    join_close(g, no)
    if g.dead == 0 {
        put_store(g, p, 0 - 1, 0, M_I64(), num(g, 1))
        for i in irange(from, g.s.w2.n) { put_store(g, p, 0 - 1, 8 * (i - from + 1), M_I64(), g.s.w2.d[i]) }
        ret1(g, p)
    }
    join_close(g, yes)
}

// The function of row r has run, its answer stands at address p
fn kv_proof_take(mut f: Front, mut e: Eval, r: int, p: int) {
    e.c.bad = 0
    f.va.state.d[r] = 2
    if kv_word(e, p, 8) == 0 { return }
    f.va.state.d[r] = 3
    let n = f.va.node.d[r]
    let x = kv_err(f, 526, r)
    say(f, "not true for all cases: ")
    mut q = f.ast.a.d[n]
    mut i = 1
    while f.ast.k.d[q] == N_QUANT() && f.ast.a.d[q] == 0 {
        if i > 1 { say(f, ", ") } else { put(f.dg.text, 96) }
        put_name(f.dg.text, f.nm, f.ast.b.d[q])
        say(f, " = ")
        kv_proof_value(f, e, r, q, kv_word(e, p + 8 * i, 8))
        i += 1
        q = f.ast.d.d[q]
    }
    if i > 1 { put(f.dg.text, 96) ; say(f, " is the first that fails") } else { say(f, "it is false") }
    why(f, x, f.ast.at.d[q])
    say(f, "this does not hold then")
}
fn kv_proof_value(mut f: Front, mut e: Eval, r: int, q: int, i: int) {
    let v = quant_local(f, e.g, q)
    if v == 0 || !quant_typed(f, f.ast.c.d[q]) { say_int(f, i) ; return }
    let t = f.lo.ty.d[v]
    let ty = if (f.ty.flags.d[t] & 3) == 0 { t } else { ty_subst(f.ty, t, f.va.env0.d[f.va.env.d[r]], f.va.xt.d[r]) }
    if ty == TY_BOOL() { say(f, if i == 0 { "false" } else { "true" }) ; return }
    if is_enum_ty(f, ty) { put_name(f.dg.text, f.nm, f.de.pool.d[variant_rec(f, f.ty.a.d[ty], i) + VI_NAME()]) ; return }
    say_int(f, i + domain_least(ty))
}
