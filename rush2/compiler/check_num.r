// Constants, operators, comparisons.
//
// Exact arithmetic of integers happens in int (or u64): narrower operands are widened first. Wrapping,
// saturating and bit operations stay in the type of the operands. An integer beside a float becomes a float.

// The type inside T? and T ! E that a constant may take
fn want_inner(f: Front, want: int) -> int {
    if want == 0 { return 0 }
    mut w = ty_head(f.ty, want)
    for i in irange(0, 8) {
        if !is_opt(f, w) && !is_res(f, w) { return w }
        w = nom_arg(f, w, 0)
    }
    return w
}

fn ck_int(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let w = want_inner(f, want)
    if is_int_ty(w) {
        if w != TY_INT() || f.ast.b.d[n] != 0 { const_fits(f, n, w, 0) }
        f.ast.ty.d[n] = w
        return w
    }
    if is_float_ty(w) { return typed(f, c, n, w) }
    ints_push(c.consts, n * 2)
    if w != 0 && f.ty.kind.d[w] == K_VAR() && f.ty.vclass.d[f.ty.a.d[w]] != VC_ANY() { return typed(f, c, n, w) }
    return typed(f, c, n, fresh(f, VC_INT(), n))
}

fn ck_float(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let w = want_inner(f, want)
    if is_float_ty(w) {
        if w != TY_F64() { float_fits(f, n) }
        return typed(f, c, n, w)
    }
    if w != 0 && f.ty.kind.d[w] == K_VAR() && f.ty.vclass.d[f.ty.a.d[w]] == VC_FLOAT() { return typed(f, c, n, w) }
    return typed(f, c, n, fresh(f, VC_FLOAT(), n))
}

fn ck_char(mut f: Front, mut c: Check, n: int, want: int) -> int {
    if want_inner(f, want) == TY_U8() && f.ast.a.d[n] < 128 { return typed(f, c, n, TY_U8()) }
    return typed(f, c, n, TY_CHAR())
}

// Does the constant n (negated when neg = 1) fit into the integer type? Reports it when not
fn const_fits(mut f: Front, n: int, ty: int, neg: int) -> bool {
    let v = f.ast.a.d[n]
    let big = f.ast.b.d[n]
    let bits = int_bits(ty)
    mut good = false
    if neg == 0 {
        if ty == TY_U64() { return true }
        if big == 0 {
            if is_signed_ty(ty) { good = bits == 64 || v < (1 << (bits - 1)) } else { good = v < (1 << bits) }
        }
    } else {
        if v == 0 && big == 0 { return true }
        if is_signed_ty(ty) {
            if bits == 64 { good = big == 0 || v == (1 << 63) } else { good = big == 0 && v <= (1 << (bits - 1)) }
        }
    }
    if !good { msg_const(f, n, ty, neg) }
    return good
}

fn float_fits(mut f: Front, n: int) {
    // Finite as f64, infinite as f32
    if (f.ast.b.d[n] & 2147483647) != 2139095040 || ((f.ast.a.d[n] >> 52) & 2047) == 2047 { return }
    let d = err(f, 345, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "this constant is too large for `f32`")
    why(f, d, f.ast.at.d[n])
    say(f, "the largest `f32` is about 3.4e38; use `f64` here")
}

fn finish_consts(mut f: Front, mut c: Check) {
    for i in irange(0, c.consts.n) {
        let n = c.consts.d[i] >> 1
        let ty = f.ast.ty.d[n]
        if is_int_ty(ty) && ty != TY_INT() { if f.ast.k.d[n] == N_INT() { const_fits(f, n, ty, c.consts.d[i] & 1) } else { named_fits(f, c, n, ty) } }
        if ty == TY_INT() && f.ast.k.d[n] == N_INT() { const_fits(f, n, ty, c.consts.d[i] & 1) }
    }
    c.consts.n = 0
}

// The same for the name of a constant
fn named_fits(mut f: Front, mut c: Check, n: int, ty: int) {
    let d = rnum(f.ast.rf.d[n])
    let v = pm_const(f, c, n)
    if !c.pm.known { return }
    let bits = int_bits(ty)
    mut good = v >= 0
    if is_signed_ty(ty) { good = v >= 0 - (1 << (bits - 1)) && v < (1 << (bits - 1)) } else { if bits < 64 { good = v >= 0 && v < (1 << bits) } }
    if good { return }
    let x = err_at(f, 345, n)
    tell_node(f, n)
    say(f, " is ")
    say_int(f, v)
    say(f, " and does not fit into `")
    say_ty(f, ty)
    say(f, "`")
    why(f, x, decl_at(f, d))
    say_decl(f, d)
}

// ---- operators with two sides ------------------------------------------------------------------
// a + b + c ... is a tree that leans to the left: the left sides are walked in a loop, not by recursion
fn ck_bin(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let base = c.work.n
    mut x = n
    while f.ast.k.d[x] == N_BIN() {
        ints_push(c.work, x)
        x = f.ast.b.d[x]
    }
    let first = c.work.d[c.work.n - 1]
    mut t = check_hint(f, c, x, left_hint(f, f.ast.a.d[first], want))
    while c.work.n > base {
        c.work.n -= 1
        t = bin_step(f, c, c.work.d[c.work.n], t, want)
    }
    return t
}

// What the operator would like as its left side when `want` is wanted from the whole
fn left_hint(f: Front, op: int, want: int) -> int {
    if op == OP_LAND() || op == OP_LOR() { return TY_BOOL() }
    if want == 0 || op == OP_ELSE() { return 0 }
    if op >= OP_EQ() && op <= OP_GE() { return 0 }
    let w = want_inner(f, want)
    if op == OP_DIV() { return 0 }
    if op <= OP_REM() {
        if is_float_ty(w) || w == TY_U64() { return w }
        return 0
    }
    if op == OP_SHL() || op == OP_SHR() { if is_int_ty(w) { return w } ; return 0 }
    if op <= OP_XOR() && is_int_ty(w) { return w }
    return 0
}

fn bin_step(mut f: Front, mut c: Check, n: int, lt: int, want: int) -> int {
    let op = f.ast.a.d[n]
    let t = bin_any(f, c, n, op, lt, want)
    // Operations that only integers have, and the quotient of two of them
    if op == OP_DIV() || op == OP_REM() || (op >= OP_AND() && op <= OP_SHR()) {
        if op > OP_REM() || is_int_ty(ty_head(f.ty, t)) { int_use(f, c, f.ast.b.d[n]) ; int_use(f, c, f.ast.c.d[n]) }
    }
    return t
}

fn bin_any(mut f: Front, mut c: Check, n: int, op: int, lt: int, want: int) -> int {
    if op <= OP_REM() { return bin_arith(f, c, n, op, lt, want) }
    if op <= OP_XOR() { return bin_modular(f, c, n, op, lt) }
    if op <= OP_SHR() { return bin_shift(f, c, n, op, lt) }
    if op <= OP_GE() { return bin_compare(f, c, n, op, lt) }
    if op == OP_ELSE() { return bin_else(f, c, n, lt, want) }
    return bin_logic(f, c, n, lt)
}

fn is_number(f: Front, ty: int) -> bool {
    if ty >= TY_I8() && ty <= TY_F64() { return true }
    return f.ty.kind.d[ty] == K_VAR() && f.ty.vclass.d[f.ty.a.d[ty]] != VC_ANY()
}

fn bin_arith(mut f: Front, mut c: Check, n: int, op: int, lt: int, want: int) -> int {
    let l = f.ast.b.d[n]
    let r = f.ast.c.d[n]
    let a = type_needed(f, c, lt)
    if op == OP_MUL() && f.ast.k.d[r] == N_NAME() && (is_number(f, a) || a == TY_ERR()) {
        let deg = f.ast.a.d[r]
        if name_is(f.nm, deg, "DEG") && c.vis.d[deg] == 0 {
            if name_find(f, c.module, deg, f.ast.at.d[r]) == 0 {
                // 90 * DEG
                let d = err_at(f, 205, n)
                say(f, "an angle in degrees becomes one in radians with `radians`")
                fix_node(f, d, n, 1)
                say(f, "radians(")
                say_node(f, l)
                say(f, ")")
                let arg = node3(f.ast, N_ARG(), f.ast.at.d[l], f.ast.to.d[l], l, 0, 0)
                let list = list_one(f.ast, arg)
                f.ast.k.d[n] = N_CALL()
                f.ast.a.d[n] = r
                f.ast.b.d[n] = list
                f.ast.c.d[n] = 0
                f.ast.a.d[r] = name_of_str(f.nm, "radians")
                c.us.early = l
                return ck_call(f, c, n, want)
            }
        }
    }
    mut hint = 0
    if is_number(f, a) {
        hint = a
        if a < TY_INT() || (a > TY_INT() && a < TY_U64()) { hint = TY_INT() }
    } else {
        if is_text(f, a) { hint = TY_STR() }
    }
    mut b = type_needed(f, c, check_hint(f, c, r, hint))
    if a == TY_INT() && b == TY_INT() {
        f.ast.ty.d[n] = a
        return a
    }
    // A constant beside a T that stands for numbers
    if par_beside(f, a, b) {
        if f.ty.kind.d[b] != K_PAR() { b = a }
        return bin_trait(f, c, n, op, b, b, want)
    }
    if a == TY_ERR() || b == TY_ERR() { return typed(f, c, n, err_or(f, a, b)) }
    if (is_number(f, a) || a == TY_CHAR()) && (is_number(f, b) || b == TY_CHAR()) {
        let t = arith_type(f, a, b)
        if t == 0 { return msg_mixed(f, c, n, a, b) }
        if a != t { convert(f, c, l, a, t, WHY_OPERAND(), n) }
        if b != t { convert(f, c, r, b, t, WHY_OPERAND(), n) }
        return typed(f, c, n, ty_head(f.ty, t))
    }
    if op == OP_ADD() && is_text(f, a) && is_text(f, b) {
        if a != TY_STR() { cv_set(f, c, l, CV_FREEZE(), TY_STR()) }
        if b != TY_STR() { cv_set(f, c, r, CV_FREEZE(), TY_STR()) }
        return typed(f, c, n, TY_STR())
    }
    if a == TY_NEVER() || b == TY_NEVER() { return typed(f, c, n, TY_NEVER()) }
    if f.ty.kind.d[a] == K_SIMD() || f.ty.kind.d[b] == K_SIMD() { return bin_lanes(f, c, n, a, b) }
    return bin_trait(f, c, n, op, a, b, want)
}

// One of both is a type parameter for numbers and the other a constant that becomes a value of this type
fn par_beside(mut f: Front, a: int, b: int) -> bool {
    if f.ty.kind.d[a] == K_PAR() && var_class(f, b) > VC_ANY() { return unify(f, b, a) }
    if f.ty.kind.d[b] == K_PAR() && var_class(f, a) > VC_ANY() { return unify(f, a, b) }
    return false
}

// Two values of a type parameter for whole numbers: the operations on bits and modulo the size are those of the type put in
fn par_bits(mut f: Front, a: int, b: int) -> bool {
    if f.ty.kind.d[a] != K_PAR() && f.ty.kind.d[b] != K_PAR() { return false }
    if a != b && !par_beside(f, a, b) { return false }
    mut p = a
    if f.ty.kind.d[p] != K_PAR() { p = b }
    return par_whole(f, p)
}
fn par_whole(mut f: Front, p: int) -> bool { return par_has(f, p, f.lang.d[LANG_INT()]) }

// After an error: the type that is still plausible for the result
fn err_or(f: Front, a: int, b: int) -> int {
    if is_float_ty(a) { return a }
    if is_float_ty(b) { return b }
    return TY_ERR()
}

// Type of the exact arithmetic of two numbers, 0 = u64 with a signed one
fn arith_type(mut f: Front, a: int, b: int) -> int {
    let ca = var_class(f, a)
    let cb = var_class(f, b)
    if ca >= 0 || cb >= 0 {
        if ca >= 0 && cb >= 0 {
            if ca == cb { var_bind(f, a, b) ; return b }
            if ca == VC_FLOAT() { return a }
            return b
        }
        if ca >= 0 { return arith_var(f, a, b, ca) }
        return arith_var(f, b, a, cb)
    }
    if is_float_ty(a) || is_float_ty(b) {
        if a == TY_F64() || b == TY_F64() { return TY_F64() }
        return TY_F32()
    }
    if a == TY_U64() || b == TY_U64() {
        if a == b || (a >= TY_U8() && b >= TY_U8()) { return TY_U64() }
        return 0
    }
    return TY_INT()
}

// v is an unknown number of this class, t a known type
fn arith_var(mut f: Front, v: int, t: int, class: int) -> int {
    if is_float_ty(t) {
        if class == VC_FLOAT() { var_bind(f, v, max2(t, TY_F32())) }
        if t < TY_F32() { return TY_F32() }
        return t
    }
    if class == VC_FLOAT() { return v }
    if t == TY_U64() { var_bind(f, v, t) ; return t }
    var_bind(f, v, TY_INT())
    return TY_INT()
}

// +% -% *% +| -| *| & | ^ : both sides in one type, which is the type of the result
// A constant below zero beside an unsigned type is an int; everything else that does not fit is a mistake
fn const_kept(mut f: Front, mut c: Check, n: int, ty: int) -> bool {
    if is_signed_ty(ty) || (f.ast.k.d[n] != N_NAME() && f.ast.k.d[n] != N_FIELD()) { return true }
    let v = pm_const(f, c, n)
    return !c.pm.known || v >= 0
}

fn bin_modular(mut f: Front, mut c: Check, n: int, op: int, lt: int) -> int {
    let l = f.ast.b.d[n]
    let r = f.ast.c.d[n]
    let a = ty_head(f.ty, lt)
    // bits & -1: no unsigned type holds the constant, so both sides become an int
    mut hint = a
    if is_int_ty(a) && !is_signed_ty(a) { if below_zero(f, c, r) { hint = TY_INT() } }
    mut b = ty_head(f.ty, check_hint(f, c, r, hint))
    // At this point an immutable local with a literal value can already be an N_INT.
    if op == OP_XOR() && (f.ast.k.d[l] == N_NAME() || f.ast.k.d[l] == N_INT()) && f.ast.k.d[r] == N_INT() && f.ast.a.d[r] == 2 && (a == TY_INT() || var_class(f, a) == VC_INT()) && f.ix.mpkg.d[c.module] != 1 {
        err_at(f, 1603, n)
        say(f, "`^` is bitwise XOR. To square this value use ")
        say_node(f, l)
        say(f, ".pow(2)")
    }
    // byte +% LIMIT: the name of a constant number is the number, which takes the type of the other side
    if is_int_ty(a) && hint == a && var_class(f, b) == VC_INT() && const_expr(f, r) {
        if const_kept(f, c, r, a) { var_bind(f, b, a) ; b = a }
    }
    if a == b && is_int_ty(a) {
        f.ast.ty.d[n] = a
        return a
    }
    if a == TY_ERR() || b == TY_ERR() { return typed(f, c, n, TY_ERR()) }
    if op >= OP_AND() && a == TY_BOOL() && b == TY_BOOL() { return typed(f, c, n, a) }
    if f.ty.kind.d[a] == K_SIMD() || f.ty.kind.d[b] == K_SIMD() { return bin_lanes(f, c, n, a, b) }
    if (is_int_ty(a) || var_class(f, a) == VC_INT()) && (is_int_ty(b) || var_class(f, b) == VC_INT()) {
        // a constant on the left adapts to the right side
        if is_int_ty(b) && const_expr(f, l) && (is_signed_ty(b) || !below_zero(f, c, l)) { if var_class(f, a) == VC_INT() { var_bind(f, a, b) ; return typed(f, c, n, b) } }
        let t = modular_type(f, a, b)
        if t == 0 { return msg_mixed(f, c, n, a, b) }
        if a != t { convert(f, c, l, a, t, WHY_OPERAND(), n) }
        if b != t { convert(f, c, r, b, t, WHY_OPERAND(), n) }
        return typed(f, c, n, ty_head(f.ty, t))
    }
    if a == TY_NEVER() || b == TY_NEVER() { return typed(f, c, n, TY_NEVER()) }
    if par_bits(f, a, b) { return typed(f, c, n, ty_head(f.ty, a)) }
    return bin_trait(f, c, n, op, a, b, 0)
}

// Type in which two integers are combined bit by bit or modulo its size: the one that holds the values of both
fn modular_type(mut f: Front, a: int, b: int) -> int {
    let ca = var_class(f, a)
    let cb = var_class(f, b)
    if ca >= 0 && cb >= 0 { var_bind(f, a, b) ; return b }
    if ca >= 0 || cb >= 0 {
        if a == TY_U64() || b == TY_U64() { return TY_U64() }
        return TY_INT()
    }
    if int_holds(a, b) { return a }
    if int_holds(b, a) { return b }
    return 0
}

fn bin_shift(mut f: Front, mut c: Check, n: int, op: int, lt: int) -> int {
    let l = f.ast.b.d[n]
    let r = f.ast.c.d[n]
    let a = ty_head(f.ty, lt)
    let b = ty_head(f.ty, check_hint(f, c, r, TY_INT()))
    if var_class(f, b) == VC_INT() { var_bind(f, b, TY_INT()) }
    let ok = is_int_ty(b) || var_class(f, b) == VC_INT()
    if is_int_ty(a) && ok {
        if f.ast.k.d[r] == N_INT() && f.ast.a.d[r] >= int_bits(a) { msg_shift(f, n, a) }
        return typed(f, c, n, a)
    }
    if var_class(f, a) == VC_INT() && ok { return typed(f, c, n, a) }
    if a == TY_ERR() || b == TY_ERR() { return typed(f, c, n, a) }
    if f.ty.kind.d[a] == K_SIMD() && ok { return typed(f, c, n, a) }
    if a == TY_NEVER() || b == TY_NEVER() { return typed(f, c, n, TY_NEVER()) }
    if f.ty.kind.d[a] == K_PAR() && ok { if par_whole(f, a) { return typed(f, c, n, a) } }
    return bin_trait(f, c, n, op, a, b, 0)
}

// simd with simd of the same shape, or with one number for all lanes
fn bin_lanes(mut f: Front, mut c: Check, n: int, a: int, b: int) -> int {
    let l = f.ast.b.d[n]
    let r = f.ast.c.d[n]
    if a == b || unify(f, a, b) { return typed(f, c, n, a) }
    if f.ty.kind.d[a] == K_SIMD() && is_number(f, b) {
        convert(f, c, r, b, f.ty.a.d[a], WHY_OPERAND(), n)
        return typed(f, c, n, a)
    }
    if f.ty.kind.d[b] == K_SIMD() && is_number(f, a) {
        convert(f, c, l, a, f.ty.a.d[b], WHY_OPERAND(), n)
        return typed(f, c, n, b)
    }
    return msg_operator(f, c, n, a, b)
}

// ---- comparisons -----------------------------------------------------------------------------------
// level == "low" with an enum that has a variant Low: the variant is meant. 0 = this is something else
fn text_variant(mut f: Front, mut c: Check, r: int, a: int) -> int {
    if f.ast.k.d[r] != N_STR() || f.ty.kind.d[a] != K_NOM() { return 0 }
    let d = f.ty.a.d[a]
    if f.de.kind.d[d] != D_ENUM() || is_opt(f, a) || is_res(f, a) { return 0 }
    let i = variant_like(f, d, name_of(f.nm, f.src.lits.d, f.ast.a.d[r], f.ast.b.d[r]))
    if i < 0 { return 0 }
    variant_spelled(f, c, r, a, i)
    return a
}

fn bin_compare(mut f: Front, mut c: Check, n: int, op: int, lt: int) -> int {
    let l = f.ast.b.d[n]
    let r = f.ast.c.d[n]
    // xs.map(f).collect() == [1, 2]: without a wish it is a List
    let list = default_of(f, ty_head(f.ty, lt))
    if list != 0 && var_class(f, ty_head(f.ty, lt)) == VC_ANY() { unify(f, lt, list) }
    let a = ty_head(f.ty, lt)
    mut b = 0
    let e = elem_of(f, a)
    // rows == [["a"], ["b"]]: a literal has no type of its own, its parts take the type of the elements
    let ek = f.ty.kind.d[e]
    if e > TY_STR() && f.ast.k.d[r] == N_ARRAY() && (f.ty.flags.d[e] & TF_VAR()) == 0 && (elem_of(f, e) != 0 || is_string(f, e) || ek == K_TUPLE()) {
        b = ty_head(f.ty, check_to(f, c, r, ty_run(f.ty, e), WHY_OPERAND(), n))
    } else { if f.ty.kind.d[a] == K_TUPLE() && f.ast.k.d[r] == N_TUPLE() && (f.ty.flags.d[a] & TF_VAR()) == 0 {
        // pair == ("a", "b") with a pair of Strings
        b = ty_head(f.ty, check_to(f, c, r, a, WHY_OPERAND(), n))
    } else { b = text_variant(f, c, r, a) ; if b == 0 { b = ty_head(f.ty, check_hint(f, c, r, a)) } } }
    f.ast.ty.d[n] = TY_BOOL()
    if a == b && a >= TY_BOOL() && a <= TY_STR() { return TY_BOOL() }
    compare_pair(f, c, n, op, l, a, r, b)
    // Lanes give a mask
    return f.ast.ty.d[n]
}

// The two values are compared: they get one type
fn compare_pair(mut f: Front, mut c: Check, n: int, op: int, l: int, lt: int, r: int, rt: int) -> int {
    // What collect() makes without a wish is a list, also beside [1, 2]
    let made1 = default_of(f, ty_head(f.ty, lt))
    if made1 != 0 { var_bind(f, ty_head(f.ty, lt), made1) }
    let made2 = default_of(f, ty_head(f.ty, rt))
    if made2 != 0 { var_bind(f, ty_head(f.ty, rt), made2) }
    let a = ty_head(f.ty, lt)
    let b = ty_head(f.ty, rt)
    if a == TY_ERR() || b == TY_ERR() || a == TY_NEVER() || b == TY_NEVER() { return TY_ERR() }
    mut t = 0
    if is_number(f, a) && is_number(f, b) {
        t = common_type(f, a, b)
        if t == 0 { msg_mixed(f, c, n, a, b) ; return TY_ERR() }
    } else {
        if f.ty.kind.d[a] == K_SIMD() || f.ty.kind.d[b] == K_SIMD() {
            let m = bin_lanes(f, c, n, a, b)
            typed(f, c, n, lanes_mask(f, m))
            return m
        }
        if (a == TY_CHAR() && is_int_ty(b)) || (b == TY_CHAR() && is_int_ty(a)) { t = TY_INT() } else { t = common_type(f, a, b) }
        if t == 0 { msg_compare(f, c, n, l, a, r, b) ; return TY_ERR() }
    }
    if a != t { convert(f, c, l, a, t, WHY_OPERAND(), n) }
    if b != t { convert(f, c, r, b, t, WHY_OPERAND(), n) }
    t = ty_head(f.ty, t)
    if t > TY_STR() && f.ty.kind.d[t] != K_VAR() {
        mut trait1 = f.lang.d[LANG_EQ()]
        if op > OP_NE() { trait1 = f.lang.d[LANG_ORD()] }
        if trait1 != 0 { if !bound_ok(f, t, ty_make(f.ty, K_TRAIT(), trait1, 0)) { msg_uncomparable(f, c, n, op, t) } }
    }
    return t
}

// The mask of a comparison of lanes: simd<bool, N>
fn lanes_mask(mut f: Front, ty: int) -> int {
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] != K_SIMD() { return t }
    return ty_make(f.ty, K_SIMD(), TY_BOOL(), f.ty.b.d[t])
}

// a <= b < c: every operand is evaluated once and has one type in both comparisons
fn ck_chain(mut f: Front, mut c: Check, n: int) -> int {
    let list = f.ast.a.d[n]
    let count = list_len(f.ast, list)
    let first = list_at(f.ast, list, 0)
    mut t = ty_head(f.ty, check_hint(f, c, first, 0))
    mut bad = t == TY_ERR()
    mut i = 2
    while i < count {
        let x = list_at(f.ast, list, i)
        let u = ty_head(f.ty, check_hint(f, c, x, t))
        if !bad {
            let before = list_at(f.ast, list, i - 2)
            t = compare_pair(f, c, n, list_at(f.ast, list, i - 1), before, seen_type(f, before), x, u)
            bad = t == TY_ERR()
        }
        i += 2
    }
    i = 0
    while i < count && !bad {
        let y = list_at(f.ast, list, i)
        convert(f, c, y, seen_type(f, y), t, WHY_OPERAND(), n)
        i += 2
    }
    return typed(f, c, n, TY_BOOL())
}

// ---- truth ---------------------------------------------------------------------------------------------
fn bin_logic(mut f: Front, mut c: Check, n: int, lt: int) -> int {
    convert(f, c, f.ast.b.d[n], lt, TY_BOOL(), WHY_LOGIC(), n)
    let open = reach_open(c)
    reach_join(c, open)
    check_to(f, c, f.ast.c.d[n], TY_BOOL(), WHY_LOGIC(), n)
    reach_join(c, open)
    reach_close(c, open)
    return typed(f, c, n, TY_BOOL())
}

// x ?? y: the value of an option or result, otherwise y. When y is an option itself, so is the whole
fn bin_else(mut f: Front, mut c: Check, n: int, lt: int, want: int) -> int {
    let l = f.ast.b.d[n]
    let r = f.ast.c.d[n]
    let a = ty_head(f.ty, lt)
    mut inner = 0
    if is_opt(f, a) || is_res(f, a) { inner = nom_arg(f, a, 0) }
    if inner == 0 && a != TY_ERR() { msg_else(f, c, n, l, a) }
    let open = reach_open(c)
    reach_join(c, open)
    mut hint = inner
    if inner == 0 { hint = want }
    let b = ty_head(f.ty, check_hint(f, c, r, hint))
    reach_join(c, open)
    reach_close(c, open)
    if inner == 0 {
        if a != TY_ERR() { return typed(f, c, n, a) }
        return typed(f, c, n, b)
    }
    if is_opt(f, b) && !is_opt(f, inner) && is_opt(f, a) {
        convert(f, c, r, b, a, WHY_OTHER(), l)
        return typed(f, c, n, a)
    }
    if is_res(f, b) && !is_res(f, inner) && is_res(f, a) {
        convert(f, c, r, b, a, WHY_OTHER(), l)
        return typed(f, c, n, a)
    }
    let t = common_type(f, inner, b)
    if t != 0 && is_number(f, inner) {
        let both = ty_head(f.ty, t)
        // bytes.first() ?? n: the type of the whole is wider than what is inside of the option; the value taken out is widened
        if both != ty_head(f.ty, inner) && fit_num(f, l, ty_head(f.ty, inner), both) > 0 { inner = both }
        if both == ty_head(f.ty, inner) { inner = both }
    }
    convert(f, c, r, b, inner, WHY_OTHER(), l)
    return typed(f, c, n, ty_head(f.ty, inner))
}

// ---- operators with one side ----------------------------------------------------------------------------
fn ck_un(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let op = f.ast.a.d[n]
    let x = f.ast.b.d[n]
    if op == OP_NOT() {
        let t0 = check_hint(f, c, x, TY_BOOL())
        let h0 = ty_head(f.ty, t0)
        if is_int_ty(h0) || var_class(f, h0) == VC_INT() { return msg_not(f, c, n, h0) }
        if f.ty.kind.d[h0] == K_SIMD() { return typed(f, c, n, h0) }
        convert(f, c, x, t0, TY_BOOL(), WHY_LOGIC(), n)
        return typed(f, c, n, TY_BOOL())
    }
    if op == OP_NEG() && f.ast.k.d[x] == N_INT() { return ck_minus(f, c, n, x, want) }
    let t = ty_head(f.ty, check_hint(f, c, x, want))
    if op == OP_INV() {
        if var_class(f, t) == VC_INT() { return typed(f, c, n, t) }
        if is_int_ty(t) || t == TY_ERR() || f.ty.kind.d[t] == K_SIMD() { return typed(f, c, n, t) }
        if f.ty.kind.d[t] == K_PAR() { if par_whole(f, t) { return typed(f, c, n, t) } }
        if t == TY_BOOL() { return msg_inv(f, c, n) }
        return un_trait(f, c, n, op, t)
    }
    if is_float_ty(t) {
        if t < TY_F32() && f.ast.k.d[x] != N_FLOAT() { convert(f, c, x, t, TY_F32(), WHY_OPERAND(), n) ; return typed(f, c, n, TY_F32()) }
        return typed(f, c, n, t)
    }
    if t == TY_INT() || t == TY_ERR() || t == TY_NEVER() || var_class(f, t) > VC_ANY() || f.ty.kind.d[t] == K_SIMD() { return typed(f, c, n, t) }
    if t == TY_U64() { return msg_minus(f, c, n) }
    if is_int_ty(t) {
        convert(f, c, x, t, TY_INT(), WHY_OPERAND(), n)
        return typed(f, c, n, TY_INT())
    }
    return un_trait(f, c, n, op, t)
}

// A negative constant
fn ck_minus(mut f: Front, mut c: Check, n: int, x: int, want: int) -> int {
    let w = want_inner(f, want)
    if is_int_ty(w) {
        const_fits(f, x, w, 1)
        typed(f, c, x, w)
        return typed(f, c, n, w)
    }
    if is_float_ty(w) {
        typed(f, c, x, w)
        return typed(f, c, n, w)
    }
    ints_push(c.consts, x * 2 + 1)
    mut v = w
    if w == 0 || f.ty.kind.d[w] != K_VAR() || var_class(f, w) == VC_ANY() { v = fresh(f, VC_INT(), x) }
    typed(f, c, x, v)
    return typed(f, c, n, v)
}

// ---- conversions that are written: f32(x), int(x) ----------------------------------------------------------
// n is the call, ty the number type that is called, x its argument
fn ck_cast(mut f: Front, mut c: Check, n: int, ty: int, x: int) -> int {
    f.ast.rf.d[n] = RK_TYPE()
    // u8(200) reads the constant in the new type; in u64(8 * n) the product has a type of its own, which is converted
    mut hint = 0
    if ty != TY_CHAR() && all_const(f, x) { hint = ty }
    let t = ty_head(f.ty, check_hint(f, c, x, hint))
    typed(f, c, n, ty)
    if f.ast.c.d[n] == 2 { return cast_as(f, c, n, ty, x, t) }
    return cast_checked(f, c, n, ty, x, t)
}

fn cast_checked(mut f: Front, mut c: Check, n: int, ty: int, x: int, t: int) -> int {
    if t == TY_ERR() || t == TY_NEVER() || t == ty { return ty }
    let class = var_class(f, t)
    if class == VC_INT() { return ty }
    if class == VC_FLOAT() { if ty != TY_CHAR() { return ty } }
    if is_int_ty(ty) || ty == TY_CHAR() {
        if is_int_ty(t) || t == TY_CHAR() { return ty }
        if ty != TY_CHAR() && (is_float_ty(t) || t == TY_BOOL() || is_plain_enum(f, t)) { return ty }
    }
    if is_float_ty(ty) && (is_int_ty(t) || is_float_ty(t)) { return ty }
    if f.ty.kind.d[t] == K_PAR() { if number_bound(f, t) { return ty } }
    // T(x) with T: Num, whatever number x is
    if f.ty.kind.d[ty] == K_PAR() && (is_int_ty(t) || is_float_ty(t)) { if number_bound(f, ty) { return ty } }
    msg_cast(f, c, n, ty, x, t)
    return ty
}

// x as u8, for the types from i8 to u64: the conversion that gives the value of Rust. Where nothing can be lost it is T(x)
fn cast_as(mut f: Front, mut c: Check, n: int, ty: int, x: int, t0: int) -> int {
    mut t = t0
    if var_class(f, t) == VC_INT() { t = TY_INT() ; var_bind(f, t0, t) }
    if var_class(f, t) == VC_FLOAT() { t = TY_F64() ; var_bind(f, t0, t) }
    f.ast.c.d[n] = 0
    if t == TY_ERR() || t == TY_NEVER() { return ty }
    let whole = is_float_ty(t) || (is_int_ty(t) && !int_holds(ty, t))
    let d = err(f, 1530, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "a conversion is written as a call")
    if whole { if is_float_ty(t) { say(f, "; `saturating` cuts off behind the point and stays inside of the type") } else { say(f, "; `wrapping` keeps the lower bits") } }
    fix_node(f, d, n, 1)
    say_ty(f, ty)
    if whole { if is_float_ty(t) { say(f, ".saturating") } else { say(f, ".wrapping") } }
    say(f, "(")
    // (n >> 8) as u8: the parentheses of the call are enough
    mut a = f.ast.at.d[x]
    mut b = f.ast.to.d[x]
    if f.src.text.d[a] == 40 && f.src.text.d[b - 1] == 41 && f.ast.k.d[x] != N_TUPLE() && f.ast.k.d[x] != N_UNIT() && f.ast.k.d[x] != N_CALL() { a += 1 ; b -= 1 }
    say_source(f, a, b)
    say(f, ")")
    if !whole { return cast_checked(f, c, n, ty, x, t) }
    let g = f.ast.a.d[n]
    mut name = name_of_str(f.nm, "wrapping")
    if is_float_ty(t) { name = name_of_str(f.nm, "saturating") }
    let fld = node3(f.ast, N_FIELD(), f.ast.at.d[g], f.ast.to.d[g], g, name, 0)
    f.ast.a.d[n] = fld
    c.us.early = x
    return ck_call(f, c, n, 0)
}

// Numbers and operators only
fn all_const(f: Front, n: int) -> bool {
    mut x = n
    while f.ast.k.d[x] == N_BIN() {
        let r = f.ast.c.d[x]
        if !const_expr(f, r) { if f.ast.k.d[r] != N_BIN() || !all_const(f, r) { return false } }
        x = f.ast.b.d[x]
    }
    let k = f.ast.k.d[x]
    if k == N_UN() || (k == N_BLOCK() && f.ast.a.d[x] == 0 && f.ast.b.d[x] != 0) { return const_expr(f, x) || all_const(f, f.ast.b.d[x]) }
    return k == N_INT() || k == N_FLOAT()
}

// An enum all of whose variants are without fields has a number
fn is_plain_enum(f: Front, ty: int) -> bool {
    if f.ty.kind.d[ty] != K_NOM() { return false }
    let d = f.ty.a.d[ty]
    if f.de.kind.d[d] != D_ENUM() { return false }
    let first = info(f, d, I_FIELDS())
    for i in irange(0, info(f, d, I_NFIELDS())) {
        if f.de.pool.d[first + i * VI_SIZE() + VI_NFIELDS()] > 0 { return false }
    }
    return true
}

// a..b as a value; a.. ends at the largest int
fn ck_range(mut f: Front, mut c: Check, n: int) -> int {
    let a = f.ast.a.d[n]
    let b = f.ast.b.d[n]
    if a != 0 { check_to(f, c, a, TY_INT(), WHY_COUNT(), n) }
    if b != 0 { check_to(f, c, b, TY_INT(), WHY_COUNT(), n) }
    if a == 0 {
        let d = err(f, 341, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "this range has no beginning")
        why(f, d, f.ast.at.d[n])
        say(f, "without one it is a part of something: `xs[..3]`")
        fix(f, d, f.ast.at.d[n], f.ast.at.d[n], 0)
        say(f, "0")
        return typed(f, c, n, TY_ERR())
    }
    if f.lang.d[LANG_RANGE()] == 0 { return typed(f, c, n, TY_ERR()) }
    return typed(f, c, n, ty_make(f.ty, K_NOM(), f.lang.d[LANG_RANGE()], 0))
}
