// What a function tells its callers without a contract (spec 4.2): limits of its result, the length of a run it gives. Each statement compares
// one number of the result with an expression over the values that the parameters had at the entry. It is told when it was proved from hard facts at
// every return; inside of the package only. Contract: docs/oblig.md section 5

// Expressions, in the order operator, first, second
fn TC_NUM() -> int { return 1 }        // number
fn TC_PAR() -> int { return 2 }        // parameter, part or -1: a number
fn TC_LEN() -> int { return 3 }        // parameter, part or -1: length of a run
fn TC_OP() -> int { return 8 }         // + kind of the term (X_ADD …), then two expressions

fn TO_LE() -> int { return 1 }         // the number of the result <= expression
fn TO_GE() -> int { return 2 }
fn TO_LT() -> int { return 3 }
fn TO_EQ() -> int { return 4 }

fn TR_SOME() -> int { return 1000 }    // + part: what is inside of Some
fn TR_OK() -> int { return 2000 }      // + part: what is inside of Ok

// at: for each declaration the place of its rows, 0 = none. row: number, then part of the result, operator, expression for each. code: the expressions.
// src: numbers at the entry: term, parameter, part, 1 = length. res: parts of the result; lo, hi: their limits at all returns so far, 0 = no return
// yet, -1 = none. ends: where the loops with a counter ended. cand: part (index in res), operator, expression, 1 = alive. got: questions inside of loops and the statement they are about
struct ObTells { at: Ints, row: Ints, code: Ints, src: Ints, res: Ints, lo: Ints, hi: Ints, cand: Ints, got: Ints, ends: Ints, guard: int, len: bool, cur: int, hints: int, fuel: int }

fn tells_new() -> ObTells {
    mut t = ObTells { at: ints_new(1024), row: ints_new(256), code: ints_new(1024), src: ints_new(64), res: ints_new(8), lo: ints_new(8), hi: ints_new(8),
                      cand: ints_new(128), got: ints_new(64), ends: ints_new(16), guard: 0, len: false, cur: 0, hints: 0, fuel: 0 }
    ints_push(t.row, 0)
    ints_push(t.code, 0)
    return t
}

// Is it worth to look at g before its caller? A body that the walk goes through at the call says more than this
fn tl_wants(mut f: Front, mut o: Ob, g: int, top: int) -> bool {
    if f.de.kind.d[g] != D_FN() || f.de.state.d[g] < 4 || pkg_of(f, g) != pkg_of(f, top) || g == top { return false }
    if dec(f.ast, f.de.node.d[g], R_BODY()) == 0 { return false }
    let a = ob_about(f, o, g)
    if (a & (AB_NONE() + AB_NATIVE())) != 0 { return false }
    if (a & AB_LOOP()) == 0 && a / AB_SIZE() <= 60 { return false }
    let s = ob_shape(f, o, ty_head(f.ty, info(f, g, I_RESULT())))
    return s == SH_INT() || s == SH_RUN() || s == SH_PARTS() || s == SH_ENUM()
}

fn tl_reset(mut o: Ob) {
    o.sm.dv.src.n = 0
    o.sm.dv.res.n = 0
    o.sm.dv.lo.n = 0
    o.sm.dv.hi.n = 0
    o.sm.dv.cand.n = 0
    o.sm.dv.got.n = 0
    o.sm.dv.ends.n = 0
    o.sm.dv.hints = 0
}

// ---- numbers of parameters and results -------------------------------------------------------------------------------------------------------
fn tl_source(mut o: Ob, t: int, j: int, i: int, len: int) {
    ints_push(o.sm.dv.src, t)
    ints_push(o.sm.dv.src, j)
    ints_push(o.sm.dv.src, i)
    ints_push(o.sm.dv.src, len)
}

// The numbers that the parameters of d had at the entry
fn tl_sources(mut f: Front, mut o: Ob, d: int) {
    for j in irange(0, info(f, d, I_NPAR())) {
        let v = o.ent.d[o.x.base + j]
        if v != 0 && o.sm.dv.src.n < 40 {
            let s = ob_shape(f, o, o.v.ty.d[v])
            if s == SH_INT() { tl_source(o, ob_term(f, o, v), j, 0 - 1, 0) }
            if s == SH_RUN() { tl_source(o, ob_len(f, o, v), j, 0 - 1, 1) }
            if s == SH_PARTS() {
                for i in irange(0, min2(ob_nparts(f, o, o.v.ty.d[v]), 6)) {
                    let ps = ob_shape(f, o, ob_part_ty(f, o, o.v.ty.d[v], i))
                    if ps == SH_INT() { tl_source(o, ob_term(f, o, ob_part(f, o, v, i)), j, i, 0) }
                    if ps == SH_RUN() { tl_source(o, ob_len(f, o, ob_part(f, o, v, i)), j, i, 1) }
                }
            }
        }
    }
}

fn tl_plain(mut f: Front, mut o: Ob, ty: int) -> bool {
    let s = ob_shape(f, o, ty)
    if s == SH_INT() { return ty != TY_BOOL() }
    return s == SH_RUN()
}

fn tl_results(mut f: Front, mut o: Ob, ty: int) {
    let s = ob_shape(f, o, ty)
    if tl_plain(f, o, ty) { ints_push(o.sm.dv.res, 0) }
    if s == SH_PARTS() { for i in irange(0, min2(ob_nparts(f, o, ty), 4)) { if tl_plain(f, o, ob_part_ty(f, o, ty, i)) { ints_push(o.sm.dv.res, 1 + i) } } }
    let good = ob_good(f, ty)
    if s == SH_ENUM() && good >= 0 {
        let k = ob_variant_at(f, o, ty, good)
        if k > 0 { if tl_plain(f, o, ob_part_ty(f, o, ty, k)) { ints_push(o.sm.dv.res, k + (if good == 1 { TR_SOME() } else { TR_OK() })) } }
    }
    for j in irange(0, o.sm.dv.res.n) { ints_push(o.sm.dv.lo, 0) ; ints_push(o.sm.dv.hi, 0) }
}

// Part r of the result v as a number, 0 = there is none. o.sm.dv.guard: when it is there; o.sm.dv.len: it is a length
fn tl_number(mut f: Front, mut o: Ob, v: int, r: int) -> int {
    o.sm.dv.guard = f_true(o.p)
    mut x = v
    if r > 0 && r < TR_SOME() { x = ob_part(f, o, v, r - 1) }
    if r >= TR_SOME() {
        o.sm.dv.guard = ob_eq(o, ob_tag(f, o, v), t_int(o.p, if r < TR_OK() { 1 } else { 0 }))
        if o.sm.dv.guard == f_false(o.p) { return 0 }
        x = ob_part(f, o, v, r % TR_SOME())
    }
    if x == 0 { return 0 }
    let s = ob_shape(f, o, o.v.ty.d[x])
    o.sm.dv.len = s == SH_RUN()
    if s == SH_RUN() { return ob_len(f, o, x) }
    return if s == SH_INT() { ob_term(f, o, x) } else { 0 }
}

// A loop of the function itself runs up to t
fn tl_end(mut o: Ob, t: int) {
    if o.x.quiet != 0 || o.x.act != 0 || o.sm.dv.ends.n > 8 { return }
    let k = o.p.t.k.d[t]
    if k >= X_ADD() && k <= X_MAX() { ints_push(o.sm.dv.ends, t) }
}

// ---- expressions -----------------------------------------------------------------------------------------------------------------------------
// Writes the term t as an expression over the parameters, false = it is none
fn tl_code(mut o: Ob, t: int, deep: int) -> bool {
    for i in irange(0, o.sm.dv.src.n / 4) {
        if o.sm.dv.src.d[4 * i] == t {
            ints_push(o.sm.dv.code, if o.sm.dv.src.d[4 * i + 3] == 1 { TC_LEN() } else { TC_PAR() })
            ints_push(o.sm.dv.code, o.sm.dv.src.d[4 * i + 1])
            ints_push(o.sm.dv.code, o.sm.dv.src.d[4 * i + 2])
            return true
        }
    }
    let k = o.p.t.k.d[t]
    let a = o.p.t.a.d[t]
    if k == X_INT() {
        if a < 0 - 2 || a > 1 { return false }
        ints_push(o.sm.dv.code, TC_NUM())
        ints_push(o.sm.dv.code, a * 4611686018427387904 + o.p.t.b.d[t])
        return true
    }
    if deep > 6 || k < X_ADD() || k > X_MAX() { return false }
    ints_push(o.sm.dv.code, TC_OP() + k)
    if !tl_code(o, a, deep + 1) { return false }
    return tl_code(o, o.p.t.b.d[t], deep + 1)
}

// The place of the expression for t, 0 = it is none
fn tl_write(mut o: Ob, t: int) -> int {
    let at = o.sm.dv.code.n
    if tl_code(o, t, 0) { return at }
    o.sm.dv.code.n = at
    return 0
}

// The expression at o.sm.dv.cur over the parameters whose values at the entry begin at slot base; 0 = it has no value here
fn tl_read(mut f: Front, mut o: Ob, base: int) -> int {
    let k = o.sm.dv.code.d[o.sm.dv.cur]
    let a = o.sm.dv.code.d[o.sm.dv.cur + 1]
    if k > TC_OP() {
        o.sm.dv.cur += 1
        let x = tl_read(f, o, base)
        let y = tl_read(f, o, base)
        if x == 0 || y == 0 { return 0 }
        if k == TC_OP() + X_ADD() { return t_add(o.p, x, y) }
        if k == TC_OP() + X_SUB() { return t_sub(o.p, x, y) }
        if k == TC_OP() + X_MUL() { return t_mul(o.p, x, y) }
        if k == TC_OP() + X_DIV() { return t_div(o.p, x, y) }
        if k == TC_OP() + X_MOD() { return t_mod(o.p, x, y) }
        if k == TC_OP() + X_MIN() { return t_min(o.p, x, y) }
        return t_max(o.p, x, y)
    }
    if k == TC_NUM() { o.sm.dv.cur += 2 ; return t_int(o.p, a) }
    let i = o.sm.dv.code.d[o.sm.dv.cur + 2]
    o.sm.dv.cur += 3
    mut v = o.ent.d[base + a]
    if v == 0 { return 0 }
    if i >= 0 { v = ob_part(f, o, v, i) }
    if v == 0 { return 0 }
    return if k == TC_LEN() { ob_len(f, o, v) } else { ob_term(f, o, v) }
}

fn tl_says(mut f: Front, mut o: Ob, base: int, x: int, op: int, at: int) -> int {
    let guard = o.sm.dv.guard
    o.sm.dv.cur = at
    let y = tl_read(f, o, base)
    if y == 0 { return f_true(o.p) }
    let c = if op == TO_LE() { f_le(o.p, x, y) } else { if op == TO_GE() { f_le(o.p, y, x) } else { if op == TO_LT() { f_lt(o.p, x, y) } else { ob_eq(o, x, y) } } }
    return f_implies(o.p, guard, c)
}

// ---- at the returns of a body --------------------------------------------------------------------------------------------------------------------
fn tl_offer(mut o: Ob, r: int, op: int, at: int) {
    if at == 0 { return }
    ints_push(o.sm.dv.cand, r)
    ints_push(o.sm.dv.cand, op)
    ints_push(o.sm.dv.cand, at)
    ints_push(o.sm.dv.cand, 1)
}

// What could be true at every return
fn tl_offers(mut f: Front, mut o: Ob, d: int, v: int) {
    tl_results(f, o, ty_head(f.ty, info(f, d, I_RESULT())))
    if o.sm.dv.res.n == 0 { return }
    tl_sources(f, o, d)
    let zero = tl_write(o, t_int(o.p, 0))
    for r in irange(0, o.sm.dv.res.n) {
        let x = tl_number(f, o, v, o.sm.dv.res.d[r])
        let len = o.sm.dv.len
        if x != 0 { if o.p.t.k.d[x] != X_INT() { tl_offer(o, r, TO_EQ(), tl_write(o, x)) } }
        if x == 0 || !len { tl_offer(o, r, TO_GE(), zero) }
        for i in irange(0, min2(o.sm.dv.src.n / 4, 7)) {
            let t = o.sm.dv.src.d[4 * i]
            let at = tl_write(o, t)
            if o.sm.dv.src.d[4 * i + 3] == 1 || !len { tl_offer(o, r, TO_LE(), at) } else { tl_offer(o, r, TO_LE(), tl_write(o, t_max(o.p, t, t_int(o.p, 0)))) }
            if o.sm.dv.src.d[4 * i + 3] == 1 && !len { tl_offer(o, r, TO_LT(), at) } else { tl_offer(o, r, TO_GE(), at) }
        }
        // What a loop collects has as many elements as the loop has rounds
        if len {
            for e in irange(0, min2(o.sm.dv.ends.n, 5)) {
                let n = o.sm.dv.ends.d[e]
                tl_offer(o, r, TO_LE(), tl_write(o, t_max(o.p, n, t_int(o.p, 0))))
                tl_offer(o, r, TO_GE(), tl_write(o, n))
            }
        }
    }
}

fn tl_return(mut f: Front, mut o: Ob, d: int, v: int) {
    if o.x.quiet != 0 || o.x.dead != 0 || v == 0 || pkg_of(f, d) == 1 || o.sm.lean != 0 { return }
    if o.sm.dv.res.n == 0 {
        if o.sm.dv.src.n != 0 { return }
        tl_offers(f, o, d, v)
    }
    for r in irange(0, o.sm.dv.res.n) {
        let x = tl_number(f, o, v, o.sm.dv.res.d[r])
        if x != 0 {
            tl_limit(o, r, x)
            for c in irange(0, o.sm.dv.cand.n / 4) {
                if o.sm.dv.cand.d[4 * c] == r && o.sm.dv.cand.d[4 * c + 3] == 1 { tl_try(o, c, tl_says(f, o, o.x.base, x, o.sm.dv.cand.d[4 * c + 1], o.sm.dv.cand.d[4 * c + 2])) }
            }
        }
    }
}

// Limits without facts: from the definitions of the number alone
fn tl_limit(mut o: Ob, r: int, x: int) {
    let lo = pv_low(o.p, x)
    let hi = pv_high(o.p, x)
    let l = o.sm.dv.lo.d[r]
    let h = o.sm.dv.hi.d[r]
    o.sm.dv.lo.d[r] = if lo == 0 || l < 0 { 0 - 1 } else { if l == 0 { lo } else { t_min(o.p, l, lo) } }
    o.sm.dv.hi.d[r] = if hi == 0 || h < 0 { 0 - 1 } else { if h == 0 { hi } else { t_max(o.p, h, hi) } }
}

fn tl_try(mut o: Ob, c: int, x: int) {
    if ob_ask(o, x, 200) == PV_PROVED() { return }
    if o.x.nloop > 0 {
        ints_push(o.sm.dv.got, pv_want(o.p, x))
        ints_push(o.sm.dv.got, c)
        return
    }
    if o.lp.l.n > 1 && o.sm.dv.hints < 16 {
        o.sm.dv.hints += 1
        if pv_hint(o.p, x) { if ob_ask(o, x, 600) == PV_PROVED() { return } }
    }
    o.sm.dv.cand.d[4 * c + 3] = 0
}

// The outermost loop has ended: what was asked inside is known now; lost: nothing is
fn tl_judge(mut o: Ob, lost: bool) {
    for i in irange(0, o.sm.dv.got.n / 2) {
        let c = o.sm.dv.got.d[2 * i + 1]
        if o.sm.dv.cand.d[4 * c + 3] == 1 { if lost { o.sm.dv.cand.d[4 * c + 3] = 0 } else { if pv_got(o.p, o.sm.dv.got.d[2 * i]) != PV_PROVED() { o.sm.dv.cand.d[4 * c + 3] = 0 } } }
    }
    o.sm.dv.got.n = 0
}

// The body of d has been walked: what is left is told
fn tl_done(mut f: Front, mut o: Ob, d: int) {
    while o.sm.dv.at.n <= d { ints_push(o.sm.dv.at, 0) }
    o.sm.dv.at.d[d] = 0
    if o.sm.dv.res.n == 0 || o.poison.n > 0 { return }
    let at = o.sm.dv.row.n
    ints_push(o.sm.dv.row, 0)
    for c in irange(0, o.sm.dv.cand.n / 4) { if o.sm.dv.cand.d[4 * c + 3] == 1 { tl_row(o, at, o.sm.dv.cand.d[4 * c], o.sm.dv.cand.d[4 * c + 1], o.sm.dv.cand.d[4 * c + 2]) } }
    for r in irange(0, o.sm.dv.res.n) {
        if o.sm.dv.lo.d[r] > 0 { tl_row(o, at, r, TO_GE(), tl_write(o, o.sm.dv.lo.d[r])) }
        if o.sm.dv.hi.d[r] > 0 { tl_row(o, at, r, TO_LE(), tl_write(o, o.sm.dv.hi.d[r])) }
    }
    if o.sm.dv.row.d[at] > 0 { o.sm.dv.at.d[d] = at } else { o.sm.dv.row.n = at }
}

fn tl_row(mut o: Ob, at: int, r: int, op: int, code: int) {
    if code == 0 { return }
    ints_push(o.sm.dv.row, o.sm.dv.res.d[r])
    ints_push(o.sm.dv.row, op)
    ints_push(o.sm.dv.row, code)
    o.sm.dv.row.d[at] += 1
}

// ---- at a call --------------------------------------------------------------------------------------------------------------------------------------
// Activation a of d has given r
fn tl_tell(mut f: Front, mut o: Ob, a: int, d: int, r: int) {
    if r == 0 || o.x.dead != 0 || o.x.cl != 0 || o.x.nq != 0 || d >= o.sm.dv.at.n || d >= o.sm.st.n { return }
    let at = o.sm.dv.at.d[d]
    if at == 0 || o.sm.st.d[d] != SM_DONE() || pkg_of(f, d) != pkg_of(f, o.x.top) { return }
    let v = ob_plain(f, o, r)
    if v == 0 { return }
    for i in irange(0, o.sm.dv.row.d[at]) {
        let x = tl_number(f, o, v, o.sm.dv.row.d[at + 1 + 3 * i])
        if x != 0 { ob_fact(o, tl_says(f, o, o.ac.base.d[a], x, o.sm.dv.row.d[at + 2 + 3 * i], o.sm.dv.row.d[at + 3 + 3 * i])) }
    }
}
