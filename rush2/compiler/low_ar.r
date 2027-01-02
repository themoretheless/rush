// Numbers: arithmetic, comparisons, conversions. Everything the walk computes goes through the functions of this file, so that another
// form of a value (lanes, g.s.mode) needs no second walk over the tree.
//
// In registers: bool char i32 u32 are i32, all other integers i64 and exact; f16 bf16 f32 are f32.

fn K_ADD() -> int { return 2 }          // kinds of trap sites, docs/ir.md section 3
fn K_SUB() -> int { return 3 }
fn K_MUL() -> int { return 4 }
fn K_DIV0() -> int { return 5 }
fn K_CONV() -> int { return 6 }
fn K_ASSERT() -> int { return 7 }
fn K_CLAUSE() -> int { return 8 }
fn K_UNREACH() -> int { return 9 }
fn K_SLICE() -> int { return 10 }
fn K_NEG() -> int { return 11 }
fn K_SHIFT() -> int { return 12 }
fn K_MISSING() -> int { return 15 }
fn K_OTHER() -> int { return 16 }
fn K_INDEX() -> int { return 1 }

fn cval(g: Low, v: int) -> int { return g.m.ins.x[v] }

// ---- integer operations that fold -------------------------------------------------------------------------------------------
fn iop(mut g: Low, op: int, rty: int, a: int, b: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    let y = real(g, b)
    if is_kst(g, x) && is_kst(g, y) { return kst(g, rty, fold_bin(op, rty, cval(g, x), cval(g, y))) }
    if is_kst(g, y) {
        let c = cval(g, y)
        if c == 0 && (op == O_ADD() || op == O_SUB() || op == O_OR() || op == O_XOR() || op == O_SHL() || op == O_SHR() || op == O_SAR()) { return x }
        if c == 0 && (op == O_AND() || op == O_MUL()) { return y }
        if c == 1 && op == O_MUL() || c == 0 - 1 && op == O_AND() { return x }
        if op == O_MUL() && c > 0 && is_pow2(c) { return emit(g.m, O_SHL(), rty, x, kst(g, rty, ctz64(c)), 0 - 1, 0, 0) }
    }
    if is_kst(g, x) {
        let d = cval(g, x)
        if d == 0 && (op == O_ADD() || op == O_OR() || op == O_XOR()) { return y }
        if op == O_ADD() || op == O_MUL() || op == O_AND() { return iop(g, op, rty, y, x) }
    }
    return emit(g.m, op, rty, x, y, 0 - 1, 0, 0)
}

fn iun(mut g: Low, op: int, rty: int, a: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    if is_kst(g, x) { return kst(g, rty, fold_un(op, rty, cval(g, x))) }
    return emit(g.m, op, rty, x, 0 - 1, 0 - 1, 0, 0)
}

// A truth value
fn icmp(mut g: Low, cc: int, rty: int, a: int, b: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    let y = real(g, b)
    if rty < T_F32() {
        if is_kst(g, x) && is_kst(g, y) { return truth(g, cond_holds(cc, cval(g, x), cval(g, y))) }
        if x == y { return truth(g, cond_holds(cc, 0, 0)) }
        if is_kst(g, x) { return ir_cmp(g.m, cond_swap(cc), rty, y, x) }
    }
    return ir_cmp(g.m, cc, rty, x, y)
}

fn logic_not(mut g: Low, a: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    if g.m.ins.op[x] == O_ICMP() {
        let k = g.m.ins.k[x]
        return emit(g.m, O_ICMP(), T_I32(), g.m.ins.a[x], g.m.ins.b[x], 0 - 1, 0, cond_not(k & 255) + (k & 65280))
    }
    return iop(g, O_XOR(), T_I32(), x, kst(g, T_I32(), 1))
}

fn choose(mut g: Low, c: int, a: int, b: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let t = real(g, c)
    let x = real(g, a)
    let y = real(g, b)
    if x == y { return x }
    if is_kst(g, t) { return if cval(g, t) != 0 { x } else { y } }
    return emit(g.m, O_SELECT(), g.m.ins.ty[x], t, x, y, 0, 0)
}

// The task ends unless c holds
fn must(mut g: Low, c: int, site: int) {
    if g.dead == 1 { return }
    let x = real(g, c)
    if is_kst(g, x) {
        if cval(g, x) != 0 { return }
        trap(g, site)
        return
    }
    site_comparison(g.m, x, site)
    emit(g.m, O_CHK(), 0, x, 0 - 1, 0 - 1, site, 0)
}
fn trap(mut g: Low, site: int) {
    if g.dead == 1 { return }
    emit(g.m, O_TRAP(), 0, 0 - 1, 0 - 1, 0 - 1, site, 0)
    g.dead = 1
}

// ---- how big can a number be ---------------------------------------------------------------------------------------------------
// The smallest k found with -2^k <= v < 2^k for an i64 value; 63 = nothing is known
fn num_bits(g: Low, v: int, depth: int) -> int {
    let op = g.m.ins.op[v]
    if op == O_CONST() {
        let x = g.m.ins.x[v]
        return 64 - clz64(if x < 0 { (0 - 1) - x } else { x })
    }
    if op == O_LOAD() {
        let fm = g.m.ins.k[v] & 15
        if fm == M_U8() { return 8 }
        if fm == M_I8() { return 7 }
        if fm == M_U16() { return 16 }
        if fm == M_I16() { return 15 }
        if fm == M_U32() { return 32 }
        if fm == M_I32() { return 31 }
        return 63
    }
    if op == O_ZEXT() { return 32 }
    if op == O_SEXT() { return 31 }
    if op == O_ZEXT8() { return 8 }
    if op == O_SEXT8() { return 7 }
    if op == O_ZEXT16() { return 16 }
    if op == O_SEXT16() { return 15 }
    if op == O_CLZ() || op == O_CTZ() || op == O_POPCNT() { return 7 }
    if depth > 4 { return 63 }
    let a = g.m.ins.a[v]
    let b = g.m.ins.b[v]
    if op == O_ADD() || op == O_SUB() || op == O_SADDT() || op == O_SSUBT() { return min2(63, max2(num_bits(g, a, depth + 1), num_bits(g, b, depth + 1)) + 1) }
    if op == O_MUL() || op == O_SMULT() { return min2(63, num_bits(g, a, depth + 1) + num_bits(g, b, depth + 1) + 1) }
    if op == O_AND() {
        if is_kst(g, b) { if cval(g, b) >= 0 { return num_bits(g, b, depth) } }
        return 63
    }
    if (op == O_SHR() || op == O_SAR()) && is_kst(g, b) {
        let n = cval(g, b) & 63
        if op == O_SAR() { return max2(0, num_bits(g, a, depth + 1) - n) }
        if n > 0 { return 64 - n }
        return 63
    }
    if op == O_SREM() && is_kst(g, b) { return min2(num_bits(g, a, depth + 1), num_bits(g, b, depth)) }
    if op == O_SDIV() && is_kst(g, b) { if cval(g, b) > 0 { return num_bits(g, a, depth + 1) } }
    if op == O_SMIN() || op == O_SMAX() { return max2(num_bits(g, a, depth + 1), num_bits(g, b, depth + 1)) }
    if op == O_SELECT() { return max2(num_bits(g, b, depth + 1), num_bits(g, g.m.ins.c[v], depth + 1)) }
    return 63
}

// ---- between the forms of a number --------------------------------------------------------------------------------------------------
// The exact value of a number of integer type ty (also bool, char) as i64
fn widen(mut g: Low, ty: int, a: int) -> int {
    if num_rty(ty) != T_I32() { return real(g, a) }
    return iun(g, if ty == TY_I32() { O_SEXT() } else { O_ZEXT() }, T_I64(), a)
}

// The low bits of an i64 as a number of type ty, in its register form
fn wrap_to(mut g: Low, ty: int, a: int) -> int {
    if num_rty(ty) == T_I32() { return iun(g, O_TRUNC(), T_I32(), a) }
    if ty == TY_U8() { return iun(g, O_ZEXT8(), T_I64(), a) }
    if ty == TY_I8() { return iun(g, O_SEXT8(), T_I64(), a) }
    if ty == TY_U16() { return iun(g, O_ZEXT16(), T_I64(), a) }
    if ty == TY_I16() { return iun(g, O_SEXT16(), T_I64(), a) }
    return real(g, a)
}

// Does the i64 number fit into ty without a look at it?
fn surely_fits(g: Low, ty: int, v: int) -> bool {
    let k = num_bits(g, v, 0)
    if is_kst(g, v) {
        let x = cval(g, v)
        if ty == TY_U64() { return x >= 0 }
        if !is_signed_ty(ty) { return x >= 0 && lsr(x, int_bits(ty)) == 0 }
    }
    if is_signed_ty(ty) { return k <= int_bits(ty) - 1 }
    return false
}

// An exact i64 number becomes one of type ty or the task ends; `big`: the i64 stands for a u64
fn narrow(mut f: Front, mut g: Low, n: int, ty: int, a: int, big: bool) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    if ty == TY_INT() && !big || ty == TY_U64() && big { return x }
    if !big && surely_fits(g, ty, x) || !chk_wanted(f, g, n, K_CONV()) { return wrap_to(g, ty, x) }
    let site = site_at(f, g, K_CONV(), n)
    if ty == TY_INT() || ty == TY_U64() {
        must(g, icmp(g, C_GE(), T_I64(), x, num(g, 0)), site)
        return x
    }
    let y = wrap_to(g, ty, x)
    // The message shows the left side: the number as it was
    must(g, icmp(g, C_EQ(), T_I64(), x, widen(g, ty, y)), site)
    return y
}

// The bits of a float with `mant` stored bits of the mantissa and exponent bias `bias` that is nearest to an integer
fn float_bits(x: int, unsigned: bool, mant: int, bias: int) -> int {
    if x == 0 { return 0 }
    let neg = x < 0 && !unsigned
    let m = if neg { 0 - x } else { x }
    let e = 63 - clz64(m)
    mut q = 0
    mut up = false
    if e <= mant { q = m << (mant - e) } else {
        let cut = e - mant
        q = lsr(m, cut)
        let rest = m & low_mask(cut)
        let half = 1 << (cut - 1)
        up = ult(half, rest) || rest == half && (q & 1) == 1
    }
    // The hidden bit adds one to the exponent; a carry out of the mantissa does the same
    let r = ((e + bias - 1) << mant) + q + b2i(up)
    if !neg { return r }
    return r + (if mant == 52 { 1 << 63 } else { 1 << 31 })
}

fn fconst(mut g: Low, ty: int, x: int, unsigned: bool) -> int {
    if num_rty(ty) == T_F64() { return kst(g, T_F64(), float_bits(x, unsigned, 52, 1023)) }
    return kst(g, T_F32(), float_bits(x, unsigned, 23, 127))
}

fn int_to_float(mut g: Low, from: int, to: int, a: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    let rt = num_rty(from)
    let un = from == TY_U64() || from == TY_U32() || from == TY_CHAR()
    if is_kst(g, x) { return fconst(g, to, if un && rt == T_I32() { zx32(cval(g, x)) } else { cval(g, x) }, from == TY_U64()) }
    let r = put_conv(g, if un { O_UITOF() } else { O_SITOF() }, num_rty(to), x, rt)
    return half_round(g, to, r)
}

// f16 and bf16 have fewer bits than the register: a way through memory rounds
fn half_round(mut g: Low, ty: int, a: int) -> int {
    if ty != TY_F16() && ty != TY_BF16() { return a }
    let s = slot_new(g, 8, 8)
    put_store(g, s, 0 - 1, 0, num_fmt(ty), a)
    return put_load(g, T_F32(), s, 0 - 1, 0, num_fmt(ty))
}

fn float_to_float(mut g: Low, from: int, to: int, a: int) -> int {
    let rf = num_rty(from)
    let rt = num_rty(to)
    if rf == T_F32() && rt == T_F64() { return put_conv(g, O_FEXT(), T_F64(), a, 0) }
    if rf == T_F64() && rt == T_F32() { return half_round(g, to, put_conv(g, O_FCUT(), T_F32(), a, 0)) }
    if from == to || to == TY_F32() { return a }
    return half_round(g, to, a)
}

fn pow2_bits(e: int, neg: bool) -> int { return ((e + 1023) << 52) + (if neg { 1 << 63 } else { 0 }) }

// Towards zero; NaN and numbers outside of the type end the task
fn float_to_int(mut f: Front, mut g: Low, n: int, from: int, to: int, a: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = float_to_float(g, from, TY_F64(), a)
    if chk_wanted(f, g, n, K_CONV()) {
        let b = int_bits(to)
        let hi = kst(g, T_F64(), pow2_bits(if is_signed_ty(to) { b - 1 } else { b }, false))
        mut low = 0
        if !is_signed_ty(to) { low = icmp(g, C_GT(), T_F64(), x, kst(g, T_F64(), pow2_bits(0, true))) }
        else if b == 64 { low = icmp(g, C_GE(), T_F64(), x, kst(g, T_F64(), pow2_bits(63, true))) }
        else { low = icmp(g, C_GT(), T_F64(), x, kst(g, T_F64(), float_bits((0 - 1) - (1 << (b - 1)), false, 52, 1023))) }
        must(g, iop(g, O_AND(), T_I32(), low, icmp(g, C_LT(), T_F64(), x, hi)), site_at(f, g, K_CONV(), n))
    }
    if to == TY_U64() { return put_conv(g, O_FTOUI(), T_I64(), x, T_F64()) }
    return wrap_to(g, to, put_conv(g, O_FTOSI(), T_I64(), x, T_F64()))
}

// The conversion of a number that loses nothing, or CV_NARROW with its check
fn num_conv(mut f: Front, mut g: Low, n: int, from: int, to: int, a: int) -> int {
    if from == to { return a }
    if is_float_ty(to) {
        if is_float_ty(from) { return float_to_float(g, from, to, a) }
        return int_to_float(g, from, to, a)
    }
    if is_float_ty(from) { return float_to_int(f, g, n, from, to, a) }
    return narrow(f, g, n, to, widen(g, from, a), from == TY_U64())
}

// ---- operators ------------------------------------------------------------------------------------------------------------------------
fn op_cond(op: int) -> int {
    if op == OP_EQ() { return C_EQ() }
    if op == OP_NE() { return C_NE() }
    if op == OP_LT() { return C_LT() }
    if op == OP_LE() { return C_LE() }
    if op == OP_GT() { return C_GT() }
    return C_GE()
}

// a op b for two values of a type with one part; op = OP_EQ to OP_GE
fn ar_cmp(mut g: Low, op: int, ty: int, a: int, b: int) -> int {
    let rt = num_rty(ty)
    mut cc = op_cond(op)
    if rt < T_F32() && cc >= C_LT() && (ty == TY_U32() || ty == TY_U64() || ty == TY_CHAR() || ty > TY_F64()) { cc += 4 }
    return icmp(g, cc, rt, a, b)
}

// a op b for two numbers of type ty; the type of + - * / % on integers is int or u64
fn ar_bin(mut f: Front, mut g: Low, n: int, op: int, ty: int, a: int, b: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if is_float_ty(ty) { return ar_float(f, g, n, op, ty, a, b) }
    if op == OP_ADD() || op == OP_SUB() || op == OP_MUL() { return ar_exact(f, g, n, op, ty, a, b) }
    if op == OP_DIV() || op == OP_REM() { return ar_div(f, g, n, op, ty, a, b) }
    if op == OP_SHL() || op == OP_SHR() { return ar_shift(f, g, n, op, ty, a, b) }
    let rt = num_rty(ty)
    if op == OP_AND() { return iop(g, O_AND(), rt, a, b) }
    if op == OP_OR() { return iop(g, O_OR(), rt, a, b) }
    if op == OP_XOR() { return iop(g, O_XOR(), rt, a, b) }
    if op == OP_WADD() || op == OP_WSUB() || op == OP_WMUL() {
        return ar_fit(g, ty, iop(g, if op == OP_WADD() { O_ADD() } else if op == OP_WSUB() { O_SUB() } else { O_MUL() }, rt, a, b))
    }
    return ar_sat(g, op, ty, a, b)
}

// A number computed with the bits above those of its type
fn ar_fit(mut g: Low, ty: int, a: int) -> int {
    if num_rty(ty) == T_I32() || int_bits(ty) == 64 { return a }
    return wrap_to(g, ty, a)
}

fn ar_float(mut f: Front, mut g: Low, n: int, op: int, ty: int, a: int, b: int) -> int {
    let rt = num_rty(ty)
    if op == OP_ADD() { return put2(g, O_FADD(), rt, a, b) }
    if op == OP_SUB() { return put2(g, O_FSUB(), rt, a, b) }
    if op == OP_MUL() { return put2(g, O_FMUL(), rt, a, b) }
    if op == OP_DIV() { return put2(g, O_FDIV(), rt, a, b) }
    if op == OP_REM() {
        // The remainder of the C library is exact
        let x = real(g, a)
        let at = ints_push(g.m.pool, x)
        ints_push(g.m.pool, real(g, b))
        return emit(g.m, O_CALLX(), rt, at, 2, 0 - 1, name_of_str(g.m.names, if rt == T_F64() { "fmod" } else { "fmodf" }), bor(A_PURE(), A_TOTAL()))
    }
    ice(f, g, "an operator that floats do not have", n)
    return undef(g, rt)
}

// + - * with the exact result; ty = int or u64
fn ar_exact(mut f: Front, mut g: Low, n: int, op: int, ty: int, a: int, b: int) -> int {
    let x = real(g, a)
    let y = real(g, b)
    let plain = if op == OP_ADD() { O_ADD() } else if op == OP_SUB() { O_SUB() } else { O_MUL() }
    let kind = if op == OP_ADD() { K_ADD() } else if op == OP_SUB() { K_SUB() } else { K_MUL() }
    mut sure = !chk_wanted(f, g, n, kind)
    let signed = ty != TY_U64()
    let checked = plain + (if signed { O_SADDT() } else { O_UADDT() }) - O_ADD()
    if is_kst(g, x) && is_kst(g, y) { sure = fold_fits(checked, T_I64(), cval(g, x), cval(g, y)) }
    else if signed && !sure {
        let p = num_bits(g, x, 0)
        let q = num_bits(g, y, 0)
        sure = if op == OP_MUL() { p + q <= 62 } else { max2(p, q) < 63 }
    }
    if is_kst(g, y) { if cval(g, y) == 0 || cval(g, y) == 1 && op == OP_MUL() { sure = true } }
    if is_kst(g, x) && op != OP_SUB() { if cval(g, x) == 0 || cval(g, x) == 1 && op == OP_MUL() { sure = true } }
    if sure { return iop(g, plain, T_I64(), x, y) }
    return emit(g.m, checked, T_I64(), x, y, 0 - 1, site_at(f, g, kind, n), 0)
}

fn ar_div(mut f: Front, mut g: Low, n: int, op: int, ty: int, a: int, b: int) -> int {
    let x = real(g, a)
    let y = real(g, b)
    let signed = ty != TY_U64()
    let known = is_kst(g, y)
    let d = if known { cval(g, y) } else { 0 }
    if (!known || d == 0) && chk_wanted(f, g, n, K_DIV0()) { must(g, icmp(g, C_NE(), T_I64(), y, num(g, 0)), site_at(f, g, K_DIV0(), n)) }
    if g.dead == 1 { return 0 - 1 }
    if signed && op == OP_DIV() && (!known || d == 0 - 1) && num_bits(g, x, 0) == 63 && chk_wanted(f, g, n, K_NEG()) {
        // The smallest number divided by -1 does not fit
        let bad = iop(g, O_AND(), T_I32(), icmp(g, C_EQ(), T_I64(), y, num(g, 0 - 1)), icmp(g, C_EQ(), T_I64(), x, num(g, MIN64())))
        must(g, logic_not(g, bad), site_at(f, g, K_NEG(), n))
    }
    let o = if op == OP_DIV() { if signed { O_SDIV() } else { O_UDIV() } } else if signed { O_SREM() } else { O_UREM() }
    if known && d == 1 { return if op == OP_DIV() { x } else { num(g, 0) } }
    return iop(g, o, T_I64(), x, y)
}

// The count is an int; it must be below the width of the type
fn ar_shift(mut f: Front, mut g: Low, n: int, op: int, ty: int, a: int, b: int) -> int {
    let c = real(g, b)
    let w = int_bits(ty)
    let rt = num_rty(ty)
    if !(is_kst(g, c) && cval(g, c) >= 0 && cval(g, c) < w) && chk_wanted(f, g, n, K_SHIFT()) {
        must(g, icmp(g, C_ULT(), T_I64(), c, num(g, w)), site_at(f, g, K_SHIFT(), n))
    }
    if g.dead == 1 { return 0 - 1 }
    let k = if rt == T_I32() { iun(g, O_TRUNC(), T_I32(), c) } else { c }
    if op == OP_SHL() { return ar_fit(g, ty, iop(g, O_SHL(), rt, a, k)) }
    return iop(g, if is_signed_ty(ty) { O_SAR() } else { O_SHR() }, rt, a, k)
}

// The smallest and the greatest number of a type as i64 (u64: its bits)
fn ty_min(ty: int) -> int {
    if !is_signed_ty(ty) { return 0 }
    return 0 - 1 << (int_bits(ty) - 1)
}
fn ty_max(ty: int) -> int {
    if is_signed_ty(ty) { return (0 - 1) - (0 - 1 << (int_bits(ty) - 1)) }
    return low_mask(int_bits(ty))
}

// An exact i64 number, the nearest one of type ty
fn clamp_to(mut g: Low, ty: int, a: int) -> int {
    let lo = iop(g, O_SMAX(), T_I64(), a, num(g, ty_min(ty)))
    return wrap_to(g, ty, iop(g, O_SMIN(), T_I64(), lo, num(g, ty_max(ty))))
}

// +| -| *|
fn ar_sat(mut g: Low, op: int, ty: int, a: int, b: int) -> int {
    let plain = if op == OP_SADD() { O_ADD() } else if op == OP_SSUB() { O_SUB() } else { O_MUL() }
    if int_bits(ty) <= 32 && !(op == OP_SMUL() && ty == TY_U32()) { return clamp_to(g, ty, iop(g, plain, T_I64(), widen(g, ty, a), widen(g, ty, b))) }
    if ty == TY_U32() {
        let p = iop(g, O_MUL(), T_I64(), widen(g, ty, a), widen(g, ty, b))
        return wrap_to(g, ty, iop(g, O_UMIN(), T_I64(), p, num(g, 4294967295)))
    }
    let x = real(g, a)
    let y = real(g, b)
    let r = iop(g, plain, T_I64(), x, y)
    if ty == TY_U64() {
        if op == OP_SADD() { return choose(g, icmp(g, C_ULT(), T_I64(), r, x), num(g, 0 - 1), r) }
        if op == OP_SSUB() { return choose(g, icmp(g, C_ULT(), T_I64(), x, y), num(g, 0), r) }
        return choose(g, icmp(g, C_NE(), T_I64(), iop(g, O_UMULH(), T_I64(), x, y), num(g, 0)), num(g, 0 - 1), r)
    }
    // The end of the range on the side of the exact result
    let side = if op == OP_SMUL() { iop(g, O_XOR(), T_I64(), x, y) } else { x }
    let edge = iop(g, O_XOR(), T_I64(), iop(g, O_SAR(), T_I64(), side, num(g, 63)), num(g, MAX64()))
    mut over = 0
    if op == OP_SMUL() {
        over = icmp(g, C_NE(), T_I64(), iop(g, O_SMULH(), T_I64(), x, y), iop(g, O_SAR(), T_I64(), r, num(g, 63)))
    } else {
        let u = iop(g, O_XOR(), T_I64(), x, r)
        let w = if op == OP_SADD() { iop(g, O_XOR(), T_I64(), y, r) } else { iop(g, O_XOR(), T_I64(), x, y) }
        over = icmp(g, C_LT(), T_I64(), iop(g, O_AND(), T_I64(), u, w), num(g, 0))
    }
    return choose(g, over, edge, r)
}

fn ar_neg(mut f: Front, mut g: Low, n: int, ty: int, a: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    if is_float_ty(ty) {
        let rt = num_rty(ty)
        if is_kst(g, x) { return kst(g, rt, cval(g, x) ^ (if rt == T_F64() { 1 << 63 } else { 1 << 31 })) }
        return put1(g, O_FNEG(), rt, x)
    }
    if num_rty(ty) == T_I32() { return refit(g, ar_neg(f, g, n, TY_INT(), widen(g, ty, x)), T_I32()) }
    if is_kst(g, x) { if cval(g, x) != MIN64() { return num(g, 0 - cval(g, x)) } }
    if num_bits(g, x, 0) == 63 && chk_wanted(f, g, n, K_NEG()) { must(g, icmp(g, C_NE(), T_I64(), x, num(g, MIN64())), site_at(f, g, K_NEG(), n)) }
    return iun(g, O_NEG(), T_I64(), x)
}

fn ar_inv(mut g: Low, ty: int, a: int) -> int { return ar_fit(g, ty, iun(g, O_NOT(), num_rty(ty), a)) }
