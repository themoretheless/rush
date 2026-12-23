// Arithmetic and conversions of the walk (oblig.r): the exact result as a term, and the goal that the machine gives the same.

// ---- limits of a term without a proof ---------------------------------------------------------------------------------
// Numbers above 2^61 count as unknown. The answer stands in o.x.lo and o.x.hi
fn FAR() -> int { return 2305843009213693952 }

fn ob_span(mut o: Ob, t: int) {
    let l = pv_low(o.p, t)
    let h = pv_high(o.p, t)
    o.x.lo = if l == 0 { 0 - FAR() } else { ob_near(o, l) }
    o.x.hi = if h == 0 { FAR() } else { ob_near(o, h) }
}

fn ob_near(o: Ob, t: int) -> int {
    let a = o.p.t.a.d[t]
    if a > 0 { return FAR() }
    if a < 0 - 1 { return 0 - FAR() }
    return max2(min2(ob_num(o, t), FAR()), 0 - FAR())
}

fn ob_not_negative(mut o: Ob, t: int) -> bool {
    ob_span(o, t)
    return o.x.lo >= 0
}

// ---- does a number fit into a type ---------------------------------------------------------------------------------------
// The formula that says so; f_true when the limits of the term show it
fn ob_fits(mut f: Front, mut o: Ob, t: int, ty: int) -> int {
    let l = pv_low(o.p, t)
    let h = pv_high(o.p, t)
    let lo = ob_lo(f, o, ty)
    let hi = ob_hi(f, o, ty)
    let yes = f_true(o.p)
    mut r = yes
    if l == 0 { r = f_le(o.p, lo, t) } else { if f_le(o.p, lo, l) != yes { r = f_le(o.p, lo, t) } }
    mut high = false
    if h != 0 { high = f_le(o.p, h, hi) == yes }
    if !high { r = f_and(o.p, r, f_le(o.p, t, hi)) }
    if ty != TY_CHAR() { return r }
    // no surrogates
    if h != 0 { if f_lt(o.p, h, t_int(o.p, 55296)) == yes { return r } }
    return f_and(o.p, r, f_or(o.p, f_lt(o.p, t, t_int(o.p, 55296)), f_gt(o.p, t, t_int(o.p, 57343))))
}

// t as a number of the type, bits above are lost
fn ob_wrap(mut f: Front, mut o: Ob, t: int, ty: int) -> int {
    let fits = ob_fits(f, o, t, ty)
    if fits == f_true(o.p) { return t }
    if ob_sure(o, fits) { return t }
    let w = int_bits(ty)
    let size = t_pow2(o.p, w)
    if !is_signed_ty(ty) { return t_mod(o.p, t, size) }
    let half = t_pow2(o.p, w - 1)
    return t_sub(o.p, t_mod(o.p, t_add(o.p, t, half), size), half)
}

// ---- operators -------------------------------------------------------------------------------------------------------------
fn ob_arith(mut f: Front, mut o: Ob, n: int, op: int, x: int, y: int, ty: int) -> int {
    let s = ob_shape(f, o, ty)
    if s == SH_FLOAT() { return ob_val(o, VK_FOP(), op, x, y, ty) }
    if s == SH_RUN() { return ob_joined_text(f, o, x, y, ty) }
    if s != SH_INT() { return ob_fresh(o, ty, 0) }
    let a = ob_term(f, o, x)
    let b = ob_term(f, o, y)
    if op == OP_ADD() || op == OP_SUB() || op == OP_MUL() {
        let r = if op == OP_ADD() { t_add(o.p, a, b) } else { if op == OP_SUB() { t_sub(o.p, a, b) } else { t_mul(o.p, a, b) } }
        // In the body of a quantifier numbers are exact
        if o.x.nq == 0 { ob_say(o, VW_VALUE(), 0, r) ; ob_goal(f, o, n, GO_OVER(), ob_fits(f, o, r, ty)) }
        return ob_int(o, r, ty)
    }
    if op == OP_DIV() || op == OP_REM() { return ob_divide(f, o, n, op, a, b, ty) }
    if op >= OP_WADD() && op <= OP_WMUL() {
        let w = if op == OP_WADD() { t_add(o.p, a, b) } else { if op == OP_WSUB() { t_sub(o.p, a, b) } else { t_mul(o.p, a, b) } }
        // The product of two unknown words is beyond the prover: only its range is known
        if op == OP_WMUL() && int_bits(ty) == 64 && !ob_is_num(o, a) && !ob_is_num(o, b) {
            if ob_fits(f, o, w, ty) != f_true(o.p) { return ob_op_unknown(f, o, op, a, b, ty) }
        }
        return ob_int(o, ob_wrap(f, o, w, ty), ty)
    }
    if op >= OP_SADD() && op <= OP_SMUL() {
        let v = if op == OP_SADD() { t_add(o.p, a, b) } else { if op == OP_SSUB() { t_sub(o.p, a, b) } else { t_mul(o.p, a, b) } }
        return ob_int(o, t_max(o.p, ob_lo(f, o, ty), t_min(o.p, ob_hi(f, o, ty), v)), ty)
    }
    if op == OP_SHL() || op == OP_SHR() { return ob_shift(f, o, n, op, a, b, ty) }
    return ob_bits(f, o, op, a, b, ty)
}

// The result of an operation nobody computes: the same for the same operands, in the range of the type
fn ob_op_unknown(mut f: Front, mut o: Ob, op: int, a: int, b: int, ty: int) -> int {
    ob_args3(o, t_int(o.p, op * 32 + ty), a, b)
    let t = t_app(o.p, o.k.bits, o.ar)
    if o.x.nq == 0 { ob_fact(o, f_and(o.p, f_le(o.p, ob_lo(f, o, ty), t), f_le(o.p, t, ob_hi(f, o, ty)))) }
    return ob_int(o, t, ty)
}

// Is t at least `least` here? Also in the body of a quantifier when t does not depend on its variable, so that i % n is written in the same way
// inside and outside of it
fn ob_sure_of(mut o: Ob, t: int, least: int) -> bool {
    let x = f_ge(o.p, t, least)
    if o.x.nq == 0 { return ob_sure(o, x) }
    if x == f_true(o.p) { return true }
    if o.x.dead != 0 || t_closed(o.p, t) == 0 { return false }
    return ob_ask(o, x, ST_QUICK()) == PV_PROVED()
}

// The remainder with an unknown right side is a product with a quotient, from which its limits do not follow by sums; and one step around a ring
// (i + 1 below 2 * n) is said without a quotient. All of this is true everywhere, so clauses may say it too
fn ob_remainder(mut o: Ob, r: int, a: int, b: int) {
    if ob_is_num(o, b) || o.x.nq != 0 { return }
    let zero = t_int(o.p, 0)
    ob_fact(o, f_implies(o.p, f_lt(o.p, zero, b), f_and(o.p, f_lt(o.p, r, b), f_lt(o.p, t_sub(o.p, zero, b), r))))
    ob_fact(o, f_implies(o.p, f_lt(o.p, b, zero), f_and(o.p, f_lt(o.p, r, t_sub(o.p, zero, b)), f_lt(o.p, b, r))))
    ob_fact(o, f_implies(o.p, f_le(o.p, zero, a), f_le(o.p, zero, r)))
    ob_fact(o, f_implies(o.p, f_le(o.p, a, zero), f_le(o.p, r, zero)))
    // Only for sums: a % n and i * i % n are no steps around a ring, and every statement costs time
    let k = o.p.t.k.d[a]
    if o.sm.lean != 0 || (k != X_ADD() && k != X_SUB()) { return }
    let less = t_sub(o.p, a, b)
    ob_fact(o, f_implies(o.p, f_and(o.p, f_le(o.p, zero, a), f_lt(o.p, a, b)), ob_eq(o, r, a)))
    ob_fact(o, f_implies(o.p, f_and(o.p, f_lt(o.p, zero, b), f_and(o.p, f_le(o.p, zero, less), f_lt(o.p, less, b))), ob_eq(o, r, less)))
}

fn ob_divide(mut f: Front, mut o: Ob, n: int, op: int, a: int, b: int, ty: int) -> int {
    let zero = t_int(o.p, 0)
    let one = t_int(o.p, 1)
    ob_span(o, b)
    let blo = o.x.lo
    let bhi = o.x.hi
    if blo <= 0 && bhi >= 0 { ob_goal(f, o, n, GO_DIV0(), f_ne(o.p, b, zero)) } else { ob_goal(f, o, n, GO_DIV0(), f_true(o.p)) }
    if op == OP_DIV() && ty == TY_INT() && blo <= 0 - 1 && bhi >= 0 - 1 {
        // the smallest number has no opposite
        if o.x.nq == 0 { ob_goal(f, o, n, GO_OVER(), f_or(o.p, f_ne(o.p, b, t_int(o.p, 0 - 1)), f_gt(o.p, a, ob_lo(f, o, ty)))) }
    }
    mut up = ob_not_negative(o, a)
    if !up { up = ob_sure_of(o, a, zero) }
    mut over = blo > 0
    if !over { over = ob_sure_of(o, b, one) }
    if up && over {
        if op == OP_DIV() { return ob_int(o, t_div(o.p, a, b), ty) }
        let m = t_mod(o.p, a, b)
        ob_remainder(o, m, a, b)
        return ob_int(o, m, ty)
    }
    if op == OP_DIV() { return ob_int(o, t_quot(o.p, a, b), ty) }
    let r = t_rem(o.p, a, b)
    ob_remainder(o, r, a, b)
    return ob_int(o, r, ty)
}

fn ob_shift(mut f: Front, mut o: Ob, n: int, op: int, a: int, b: int, ty: int) -> int {
    let w = int_bits(ty)
    ob_span(o, b)
    if o.x.lo >= 0 && o.x.hi < w { ob_goal(f, o, n, GO_SHIFT(), f_true(o.p)) } else {
        ob_say(o, VW_VALUE(), 0, b)
        ob_goal(f, o, n, GO_SHIFT(), f_and(o.p, f_le(o.p, t_int(o.p, 0), b), f_lt(o.p, b, t_int(o.p, w))))
    }
    if ob_is_num(o, b) {
        let k = ob_num(o, b)
        if k < 0 || k >= w { return ob_fresh(o, ty, 0) }
        if op == OP_SHR() { return ob_int(o, t_shr(o.p, a, k), ty) }
        return ob_int(o, ob_wrap(f, o, t_shl(o.p, a, k), ty), ty)
    }
    let r = ob_op_unknown(f, o, op, a, b, ty)
    if o.x.nq > 0 { return r }
    let t = ob_term(f, o, r)
    let zero = t_int(o.p, 0)
    if op == OP_SHR() {
        ob_fact(o, f_implies(o.p, f_ge(o.p, a, zero), f_and(o.p, f_le(o.p, zero, t), f_le(o.p, t, a))))
        return r
    }
    // a power of two is not zero
    if a == t_int(o.p, 1) { ob_fact(o, f_implies(o.p, f_lt(o.p, b, t_int(o.p, w - b2i(is_signed_ty(ty)))), f_ge(o.p, t, t_int(o.p, 1)))) }
    return r
}

fn ob_bits(mut f: Front, mut o: Ob, op: int, a: int, b: int, ty: int) -> int {
    if op == OP_AND() { return ob_int(o, t_band(o.p, a, b), ty) }
    let t = if op == OP_OR() { t_bor(o.p, a, b) } else { t_bxor(o.p, a, b) }
    if ob_is_num(o, t) || o.x.nq > 0 { return ob_int(o, t, ty) }
    // Two numbers below 2^k give a number below 2^k
    ob_span(o, a)
    let alo = o.x.lo
    let ahi = o.x.hi
    ob_span(o, b)
    if alo >= 0 && o.x.lo >= 0 && ahi < FAR() && o.x.hi < FAR() {
        mut m = 1
        while m <= max2(ahi, o.x.hi) { m = m * 2 }
        ob_fact(o, f_and(o.p, f_le(o.p, t_int(o.p, 0), t), f_lt(o.p, t, t_int(o.p, m))))
        if op == OP_OR() { ob_fact(o, f_and(o.p, f_le(o.p, a, t), f_le(o.p, b, t))) }
        return ob_int(o, t, ty)
    }
    ob_fact(o, f_and(o.p, f_le(o.p, ob_lo(f, o, ty), t), f_le(o.p, t, ob_hi(f, o, ty))))
    return ob_int(o, t, ty)
}

fn ob_joined_text(mut f: Front, mut o: Ob, x: int, y: int, ty: int) -> int {
    let r = ob_fresh(o, ty, 0)
    if x == 0 || y == 0 { return r }
    if ob_shape(f, o, o.v.ty.d[x]) == SH_RUN() && ob_shape(f, o, o.v.ty.d[y]) == SH_RUN() { let grown = t_add(o.p, ob_len(f, o, x), ob_len(f, o, y)) ; o.v.ln.d[r] = grown }
    return r
}

// a op b for two values of the same type
fn ob_compare(mut f: Front, mut o: Ob, op: int, x: int, y: int) -> int {
    if x == 0 || y == 0 { return ob_maybe(o) }
    let ty = o.v.ty.d[x]
    let s = ob_shape(f, o, ty)
    if s == SH_INT() {
        if ob_variants(f, o, ty) > 0 { if ob_own_order(f, o, ty) { return ob_maybe(o) } }
        let a = ob_term(f, o, x)
        let b = ob_term(f, o, y)
        if op == OP_EQ() { return ob_eq(o, a, b) }
        if op == OP_NE() { return f_ne(o.p, a, b) }
        if op == OP_LT() { return f_lt(o.p, a, b) }
        if op == OP_LE() { return f_le(o.p, a, b) }
        if op == OP_GT() { return f_gt(o.p, a, b) }
        return f_ge(o.p, a, b)
    }
    if op == OP_EQ() { return ob_same(f, o, ty, x, y, 3) }
    if op == OP_NE() { return f_not(o.p, ob_same(f, o, ty, x, y, 3)) }
    if s != SH_FLOAT() { return ob_maybe(o) }
    return ob_float_compare(f, o, op, x, y)
}

// ---- floats ---------------------------------------------------------------------------------------------------------------------
// Every float that is not NaN has a rank, a whole number: a < b exactly when rank(a) < rank(b), -0.0 and 0.0 have the rank 0, and -x has
// the opposite one. So comparisons are statements about ranks, and "x is a number" is a statement of its own: a comparison with NaN is
// false, and what is false says nothing about the order. The ranks are the bits of the format, so constants have known ones.
fn FO_INT() -> int { return 100 }      // operation: from an integer
fn FO_FLOAT() -> int { return 101 }    // from another float type
fn FO_FUSED() -> int { return 128 }    // + operator: a * b + c with one rounding (spec 2.1 rule 5)
fn FO_CALL() -> int { return 200 }     // + number of the built-in function

fn ob_is_wide(ty: int) -> bool { return ty == TY_F64() }

// Bits of the whole number x as f64 or f32; -1 = it is not exactly one
fn ob_whole_bits(x: int, wide: bool) -> int {
    let most = if wide { 1 << 53 } else { 1 << 24 }
    if x > most || x < 0 - most { return 0 - 1 }
    if x == 0 { return 0 }
    mut m = if x < 0 { 0 - x } else { x }
    mut e = 0
    while (m >> (e + 1)) != 0 { e += 1 }
    let frac = m - (1 << e)
    let r = if wide { ((1023 + e) << 52) + (frac << (52 - e)) } else { ((127 + e) << 23) + (if e <= 23 { frac << (23 - e) } else { frac >> (e - 23) }) }
    if x > 0 { return r }
    return r ^ (1 << (if wide { 63 } else { 31 }))
}

fn ob_float_magnitude(bits: int, wide: bool) -> int { if wide { return bits & 9223372036854775807 } ; return bits & 2147483647 }

// Rank of 2^k, of -2^k with neg
fn ob_power_rank(k: int, wide: bool, neg: bool) -> int {
    let r = if wide { (1023 + k) << 52 } else { (127 + k) << 23 }
    if neg { return 0 - r }
    return r
}

// The formula "v is not NaN"
fn ob_is_number(mut f: Front, mut o: Ob, v: int) -> int {
    if v == 0 { return ob_maybe(o) }
    let k = o.v.k.d[v]
    if k == VK_FLOAT() {
        let wide = ob_is_wide(o.v.ty.d[v])
        if ob_float_magnitude(o.v.a.d[v], wide) <= ob_power_rank(if wide { 1024 } else { 128 }, wide, false) { return f_true(o.p) }
        return f_false(o.p)
    }
    if k == VK_PICK() {
        let x = ob_is_number(f, o, o.v.b.d[v])
        let y = ob_is_number(f, o, o.v.c.d[v])
        return f_or(o.p, f_and(o.p, o.v.a.d[v], x), f_and(o.p, f_not(o.p, o.v.a.d[v]), y))
    }
    if k == VK_FOP() {
        let op = o.v.a.d[v]
        if op == FO_INT() { return f_true(o.p) }
        if op == FO_FLOAT() || op == OP_NEG() || (op >= FO_CALL() + B_FLOOR() && op <= FO_CALL() + B_FABS()) { return ob_is_number(f, o, o.v.b.d[v]) }
        if op == FO_CALL() + B_SQRT() { return f_and(o.p, ob_is_number(f, o, o.v.b.d[v]), f_le(o.p, t_int(o.p, 0), ob_rank_of(f, o, o.v.b.d[v]))) }
        if op == FO_CALL() + B_FMIN() || op == FO_CALL() + B_FMAX() { return f_or(o.p, ob_is_number(f, o, o.v.b.d[v]), ob_is_number(f, o, o.v.c.d[v])) }
    }
    return f_nonzero(o.p, t_app1(o.p, o.k.num, ob_term(f, o, v)))
}

fn ob_rank_of(mut f: Front, mut o: Ob, v: int) -> int {
    if v == 0 { return t_var(o.p, ob_name(o, 0, 0, 0), 0, 0) }
    let k = o.v.k.d[v]
    if k == VK_FLOAT() {
        let wide = ob_is_wide(o.v.ty.d[v])
        let m = ob_float_magnitude(o.v.a.d[v], wide)
        if m == o.v.a.d[v] { return t_int(o.p, m) }
        return t_int(o.p, 0 - m)
    }
    if k == VK_PICK() {
        let x = ob_rank_of(f, o, o.v.b.d[v])
        let y = ob_rank_of(f, o, o.v.c.d[v])
        return ob_term_if(o, o.v.a.d[v], x, y)
    }
    if k == VK_FOP() {
        let op = o.v.a.d[v]
        if op == OP_NEG() { return t_neg(o.p, ob_rank_of(f, o, o.v.b.d[v])) }
        if op == FO_CALL() + B_FABS() { return t_abs(o.p, ob_rank_of(f, o, o.v.b.d[v])) }
        if op == FO_CALL() + B_FMIN() || op == FO_CALL() + B_FMAX() {
            let a = ob_rank_of(f, o, o.v.b.d[v])
            let b = ob_rank_of(f, o, o.v.c.d[v])
            let na = ob_is_number(f, o, o.v.b.d[v])
            let nb = ob_is_number(f, o, o.v.c.d[v])
            let both = if op == FO_CALL() + B_FMIN() { t_min(o.p, a, b) } else { t_max(o.p, a, b) }
            return ob_term_if(o, na, ob_term_if(o, nb, both, a), b)
        }
        // A root and a square are never below zero
        if op == FO_CALL() + B_SQRT() || (op == OP_MUL() && o.v.b.d[v] == o.v.c.d[v]) { return t_abs(o.p, t_app1(o.p, o.k.rank, ob_term(f, o, v))) }
    }
    return t_app1(o.p, o.k.rank, ob_term(f, o, v))
}

fn ob_float_compare(mut f: Front, mut o: Ob, op: int, x: int, y: int) -> int {
    let both = f_and(o.p, ob_is_number(f, o, x), ob_is_number(f, o, y))
    let a = ob_rank_of(f, o, x)
    let b = ob_rank_of(f, o, y)
    if op == OP_EQ() { return f_and(o.p, both, ob_eq(o, a, b)) }
    if op == OP_NE() { return f_not(o.p, f_and(o.p, both, ob_eq(o, a, b))) }
    if op == OP_LT() { return f_and(o.p, both, f_lt(o.p, a, b)) }
    if op == OP_LE() { return f_and(o.p, both, f_le(o.p, a, b)) }
    if op == OP_GT() { return f_and(o.p, both, f_gt(o.p, a, b)) }
    return f_and(o.p, both, f_ge(o.p, a, b))
}

// The whole part of the float with rank r, which is a constant; far away numbers give the limit of what counts here
fn ob_whole_of(r: int, wide: bool) -> int {
    let m = if r < 0 { 0 - r } else { r }
    let e = if wide { (m >> 52) - 1023 } else { (m >> 23) - 127 }
    if e < 0 { return 0 }
    if e > 60 { return if r < 0 { 0 - FAR() } else { FAR() } }
    let digits = if wide { 52 } else { 23 }
    let one = (m & ((1 << digits) - 1)) + (1 << digits)
    let w = if e <= digits { one >> (digits - e) } else { one << (e - digits) }
    if r < 0 { return 0 - w }
    return w
}

// int(x) for a float: the number without its fraction
fn ob_from_float(mut f: Front, mut o: Ob, n: int, v: int, ty: int) -> int {
    let from = o.v.ty.d[v]
    if from != TY_F64() && from != TY_F32() {
        ob_goal(f, o, n, GO_CONVERT(), ob_maybe(o))
        return ob_fresh(o, ty, 0)
    }
    let wide = ob_is_wide(from)
    let r = ob_rank_of(f, o, v)
    let bits = int_bits(ty)
    let high = if is_signed_ty(ty) { bits - 1 } else { bits }
    mut x = f_and(o.p, ob_is_number(f, o, v), f_lt(o.p, r, t_int(o.p, ob_power_rank(high, wide, false))))
    if !is_signed_ty(ty) { x = f_and(o.p, x, f_lt(o.p, t_int(o.p, ob_power_rank(0, wide, true)), r)) } else {
        let below = ob_whole_bits(0 - (1 << min2(high, 60)) - 1, wide)
        if high < 60 && below != 0 - 1 { x = f_and(o.p, x, f_lt(o.p, t_int(o.p, 0 - ob_float_magnitude(below, wide)), r)) } else {
            x = f_and(o.p, x, f_le(o.p, t_int(o.p, ob_power_rank(high, wide, true)), r))
        }
    }
    ob_goal(f, o, n, GO_CONVERT(), x)
    let t = ob_small_unknown(f, o, 60, ob_term(f, o, v), ty, ob_lo(f, o, ty), ob_hi(f, o, ty))
    if o.x.nq == 0 && o.x.cl == 0 {
        let l = pv_low(o.p, r)
        let h = pv_high(o.p, r)
        if l != 0 { if ob_is_num(o, l) { if ob_whole_of(ob_num(o, l), wide) < FAR() { ob_fact(o, f_le(o.p, t_int(o.p, ob_whole_of(ob_num(o, l), wide)), t)) } } }
        if h != 0 { if ob_is_num(o, h) { if ob_whole_of(ob_num(o, h), wide) > 0 - FAR() && ob_whole_of(ob_num(o, h), wide) < FAR() { ob_fact(o, f_le(o.p, t, t_int(o.p, ob_whole_of(ob_num(o, h), wide)))) } } }
        ob_fact(o, f_implies(o.p, f_lt(o.p, t_int(o.p, ob_power_rank(0, wide, true)), r), f_le(o.p, t_int(o.p, 0), t)))
        ob_rank_limits(o, r, t, wide)
    }
    return ob_int(o, t, ty)
}

// t is the whole part of the float with rank r. What it is compared with on the way here gives limits of t
fn ob_rank_limits(mut o: Ob, r: int, t: int, wide: bool) {
    let base = o.tmp2.n
    mut x = o.x.here
    mut left = 100
    while x > 0 && left > 0 {
        left -= 1
        if o.fc.f.d[x] > 0 { ob_rank_find(o, o.fc.f.d[x], r, 0) }
        x = o.fc.up.d[x]
    }
    let end = min2(o.tmp2.n, base + 8)
    for i in irange(base, end) {
        let k = o.tmp2.d[i]
        if ob_whole_of(k, wide) >= FAR() || ob_whole_of(k, wide) <= 0 - FAR() { continue }
        ob_fact(o, f_implies(o.p, f_le(o.p, r, t_int(o.p, k)), f_le(o.p, t, t_int(o.p, ob_whole_of(k, wide)))))
        ob_fact(o, f_implies(o.p, f_le(o.p, t_int(o.p, k), r), f_le(o.p, t_int(o.p, ob_whole_of(k, wide)), t)))
    }
    o.tmp2.n = base
}

// Constants that r is compared with in the formula x, moved by one where the comparison is strict
fn ob_rank_find(mut o: Ob, x: int, r: int, deep: int) {
    let k = o.p.t.k.d[x]
    let a = o.p.t.a.d[x]
    let b = o.p.t.b.d[x]
    if (k == X_BOTH() || k == X_EITHER()) && deep < 12 { ob_rank_find(o, a, r, deep + 1) ; ob_rank_find(o, b, r, deep + 1) ; return }
    if k == X_NOT() && deep < 12 { ob_rank_find(o, a, r, deep + 1) ; return }
    if k != X_LE() && k != X_LT() && k != X_EQ() { return }
    let c = if a == r { b } else { if b == r { a } else { 0 } }
    if c == 0 { return }
    if !t_is_int(o.p, c) { return }
    let n = t_number(o.p, c)
    let least = if k == X_LT() && a == r { n - 1 } else { n }
    for i in irange(0, o.tmp2.n) { if o.tmp2.d[i] == least { return } }
    ints_push(o.tmp2, least)
    // r < n is r <= n - 1, and not (r < n) is n <= r
    if k == X_LT() { ints_push(o.tmp2, least + 1) }
}

// Is x + y one operation with one rounding? Exactly one side is written as a product (spec 2.1 rule 5)
fn ob_is_fused(f: Front, op: int, x: int, y: int) -> bool {
    if op != OP_ADD() && op != OP_SUB() { return false }
    return ob_is_product(f, x) != ob_is_product(f, y)
}
// The same with structures (spec 2.1 rule 5): whether every field rounds once depends on the text of both operators (low_fused.r). The bodies say what two
// roundings give, so nothing is said about the value. With a clause it is a call like any other. n: N_BIN, or N_ASSIGN with the value y
fn ob_fuses(mut f: Front, n: int, op: int, x: int, y: int) -> bool {
    if op != OP_ADD() && op != OP_SUB() || rk(f.ast.rf.d[n]) != RK_METHOD() { return false }
    let first = x != 0 && ob_times(f, x)
    if first == ob_times(f, y) { return false }
    let m = if first { x } else { y }
    return rk(f.ast.rf.d[m]) == RK_METHOD() && ob_no_clause(f, rnum(f.ast.rf.d[n])) && ob_no_clause(f, rnum(f.ast.rf.d[m]))
}
fn ob_times(f: Front, n: int) -> bool { return f.ast.k.d[n] == N_BIN() && f.ast.a.d[n] == OP_MUL() && f.ast.cv.d[n] == 0 }
fn ob_no_clause(f: Front, d: int) -> bool {
    if f.de.kind.d[d] != D_FN() { return false }
    let list = dec(f.ast, f.de.node.d[d], R_CLAUSES())
    for i in irange(0, list_len(f.ast, list)) { if f.ast.a.d[list_at(f.ast, list, i)] != CL_WHERE() { return false } }
    return true
}
fn ob_is_product(f: Front, n: int) -> bool { return f.ast.k.d[n] == N_BIN() && f.ast.a.d[n] == OP_MUL() && f.ast.rf.d[n] == 0 && f.ast.cv.d[n] == 0 }

// ---- constants ----------------------------------------------------------------------------------------------------------------
fn ob_whole_float(mut o: Ob, x: int, ty: int) -> int {
    let bits = ob_whole_bits(x, ob_is_wide(ty))
    if bits == 0 - 1 || (ty != TY_F64() && ty != TY_F32()) { return ob_val(o, VK_FOP(), FO_INT(), ob_const(o, x, TY_INT()), 0, ty) }
    return ob_val(o, VK_FLOAT(), bits, 0, 0, ty)
}

fn ob_float_const(mut f: Front, mut o: Ob, n: int, ty: int) -> int {
    if ty == TY_F64() { return ob_val(o, VK_FLOAT(), f.ast.a.d[n], 0, 0, ty) }
    if ty == TY_F32() { return ob_val(o, VK_FLOAT(), f.ast.b.d[n], 0, 0, ty) }
    return ob_val(o, VK_THING(), f.ast.a.d[n], 4, 0, ty)
}

fn ob_int_const(mut f: Front, mut o: Ob, n: int, ty: int) -> int {
    let a = f.ast.a.d[n]
    if ob_shape(f, o, ty) == SH_FLOAT() { return ob_whole_float(o, a, ty) }
    if ob_shape(f, o, ty) != SH_INT() { return ob_fresh(o, ty, 0) }
    if f.ast.b.d[n] == 1 && a < 0 { return ob_int(o, t_add(o.p, t_int(o.p, a), t_pow2(o.p, 64)), ty) }
    return ob_const(o, a, ty)
}

// ---- conversions ------------------------------------------------------------------------------------------------------------------
// What the parent of n sees of the value v that n made
fn ob_seen(mut f: Front, mut o: Ob, n: int, v: int) -> int {
    let cv = f.ast.cv.d[n]
    let last = ob_sub(f, o, cv >> 32)
    mut count = 0
    while count < 4 && ((cv >> (8 * count)) & 255) != 0 { count += 1 }
    mut x = v
    for i in irange(0, count) {
        // The type behind conversion i: the wrappers that follow are taken off
        mut ty = last
        mut j = count - 1
        while j > i {
            let w = (cv >> (8 * j)) & 255
            if (w == CV_SOME() || w == CV_OK()) && f.ty.kind.d[ty] == K_NOM() { ty = ty_head(f.ty, tl_at(f.ty, f.ty.b.d[ty], 0)) }
            j -= 1
        }
        x = ob_convert(f, o, n, (cv >> (8 * i)) & 255, x, ty)
    }
    return x
}

fn ob_convert(mut f: Front, mut o: Ob, n: int, c: int, v: int, ty: int) -> int {
    if o.x.dead != 0 || c == CV_NEVER() { return 0 }
    if c == CV_SOME() { return ob_wrapped(f, o, ty, 1, v) }
    if c == CV_OK() { return ob_wrapped(f, o, ty, 0, v) }
    if v == 0 { return ob_fresh(o, ty, 0) }
    let s = ob_shape(f, o, ty)
    if c == CV_WIDEN() || c == CV_LITERAL() || c == CV_NARROW() {
        if s == SH_INT() && ob_shape(f, o, o.v.ty.d[v]) == SH_INT() {
            let t = ob_term(f, o, v)
            if c == CV_NARROW() { ob_say(o, VW_VALUE(), 0, t) ; ob_goal(f, o, n, GO_CONVERT(), ob_fits(f, o, t, ty)) }
            return ob_int(o, t, ty)
        }
        if s == SH_FLOAT() { return ob_float_of(f, o, v, ty) }
        return ob_fresh(o, ty, 0)
    }
    if c == CV_TOFLOAT() || c == CV_FWIDEN() { return ob_float_of(f, o, v, ty) }
    if c == CV_FREEZE() || c == CV_GROW() {
        if s == SH_RUN() && ob_shape(f, o, o.v.ty.d[v]) == SH_RUN() { return ob_cut(f, o, v, t_int(o.p, 0), ob_len(f, o, v), ty) }
        return ob_fresh(o, ty, 0)
    }
    if c == CV_ITER() { return ob_iter_of(f, o, n, v, ty) }
    ob_escape(f, o, v)
    return ob_fresh(o, ty, 0)
}

// Variant v of an option or result around x
fn ob_wrapped(mut f: Front, mut o: Ob, ty: int, variant: int, x: int) -> int {
    let r = ob_variant(f, o, ty, variant)
    let at = ob_variant_at(f, o, ty, variant)
    if at > 0 { ob_put(o, r, at, x) }
    return r
}

fn ob_float_of(mut f: Front, mut o: Ob, v: int, ty: int) -> int {
    if o.v.ty.d[v] == ty { return v }
    if ob_shape(f, o, o.v.ty.d[v]) == SH_INT() {
        let t = ob_term(f, o, v)
        if ob_is_num(o, t) && o.v.ty.d[v] != TY_U64() { return ob_whole_float(o, ob_num(o, t), ty) }
        return ob_val(o, VK_FOP(), FO_INT(), v, 0, ty)
    }
    return ob_val(o, VK_FOP(), FO_FLOAT(), v, 0, ty)
}

// int(x), u8(x), f32(x), char(x): conversion written by the author
fn ob_cast(mut f: Front, mut o: Ob, n: int, v: int, ty: int) -> int {
    if v == 0 { return ob_fresh(o, ty, 0) }
    let from = o.v.ty.d[v]
    let s = ob_shape(f, o, ty)
    if s == SH_FLOAT() { return ob_float_of(f, o, v, ty) }
    if s != SH_INT() { return ob_fresh(o, ty, 0) }
    if ob_shape(f, o, from) == SH_INT() {
        let number = ob_variants(f, o, from) > 0
        let t = if number { ob_enum_number(f, o, v) } else { ob_term(f, o, v) }
        ob_say(o, VW_VALUE(), 0, t)
        ob_goal(f, o, n, GO_CONVERT(), ob_fits(f, o, t, ty))
        return ob_int(o, t, ty)
    }
    if ob_shape(f, o, from) == SH_FLOAT() && is_int_ty(ty) { return ob_from_float(f, o, n, v, ty) }
    ob_goal(f, o, n, GO_CONVERT(), ob_maybe(o))
    return ob_fresh(o, ty, 0)
}

// The number an enum without fields is stored as in the source: Low = 1, High = 5
fn ob_enum_number(mut f: Front, mut o: Ob, v: int) -> int {
    let ty = o.v.ty.d[v]
    let t = ob_term(f, o, v)
    let d = f.ty.a.d[ty]
    let first = info(f, d, I_FIELDS())
    let count = info(f, d, I_NFIELDS())
    mut plain = true
    mut lo = 0
    mut hi = 0
    for i in irange(0, count) {
        let x = f.de.pool.d[first + i * VI_SIZE() + VI_NUMBER()]
        if x != i { plain = false }
        if i == 0 || x < lo { lo = x }
        if i == 0 || x > hi { hi = x }
    }
    if plain { return t }
    if ob_is_num(o, t) {
        let i = ob_num(o, t)
        if i >= 0 && i < count { return t_int(o.p, f.de.pool.d[first + i * VI_SIZE() + VI_NUMBER()]) }
    }
    if o.x.nq > 0 { o.x.bad = 1 }
    return t_var(o.p, ob_name(o, 0, 0, 0), t_int(o.p, lo), t_int(o.p, hi))
}
