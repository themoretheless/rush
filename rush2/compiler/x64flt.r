// Floats and conversions in x86-64 instructions. Groups are appended in reverse order, see x64sel.r

// XK_COLD: instructions with a rare case that is dealt with behind the function
fn XZ_SI() -> int { return 0 }          // d = m as a signed integer; + 8 for doubles, + 16 for 64 bits
fn XZ_UI32() -> int { return 1 }        // d = m as an unsigned integer of 32 bits, a = place to work
fn XZ_UI64() -> int { return 2 }        // the same with 64 bits, a = float
fn XZ_UF() -> int { return 3 }          // d = the unsigned integer n of 64 bits as a float, a = place to work, m = 0.0 or nothing
fn XZ_MIN() -> int { return 4 }         // d = the smaller one of n and m
fn XZ_MAX() -> int { return 5 }
fn XZ_BF16() -> int { return 6 }        // d = m as a number of 16 bits, a = place to work

fn xem_cold(mut c: X64, q: int, f: int, d: int, n: int, m: int, a: int) {
    let e = xem(c, 0, f + XR_FSET() + xk_of(XK_COLD()), d, n, m, a)
    c.s.q[e] = q
}

// All 128 bits of a literal: a register that is filled in front of a loop
fn xl_literal(mut c: X64, lo: int, hi: int) -> int {
    if lo == 0 && hi == 0 { return xl_const(c, KC_FLT(), 0, 2, 2, c.sel.home) }
    return xl_const(c, KC_FLT(), xlit(c, lo, hi, 16), 3, 2, c.sel.home)
}
// The same as r/m in c.ar, straight from memory outside of loops
fn xl_wide(mut c: X64, lo: int, hi: int) {
    if c.sel.home == c.sel.cur && (lo != 0 || hi != 0) {
        xa_other(c, AS_LIT(), xlit(c, lo, hi, 16), 0)
        c.ar.mem = 1
        return
    }
    c.ar.mem = 0
    c.ar.reg = xl_literal(c, lo, hi)
}
// Every lane of a float shape the same bits
fn xl_wide_float(mut c: X64, ty: int, bits: int) {
    let x = if ty == 0 { bits * 0x100000001 } else { bits }
    xl_wide(c, x, x)
}

// ---- scalar floats -------------------------------------------------------------------------------
fn xl_unsign(c: X64, m: Ir, v: int) -> int {
    let r = xl_look(c, m, v)
    if r < 0 { return 0 - 1 }
    return if m.ins.op[r] == O_FNEG() || m.ins.op[r] == O_VFNEG() { m.ins.a[r] } else { 0 - 1 }
}

// d = n op r/m
fn xl_ftwo(mut c: X64, m: Ir, w: int, d: int, bytes: int, a: int, b: int) {
    let n = xl_reg(c, m, a)
    xl_arg(c, m, b, bytes)
    xem_arg(c, w, XR_DN(), d, n, NONE())
}
fn xl_ftwo_swap(mut c: X64, m: Ir, w: int, d: int, bytes: int, a: int, b: int) {
    let turn = xl_load_of(c, m, b, bytes) < 0 && !is_const(m, b) && (xl_load_of(c, m, a, bytes) >= 0 || is_const(m, a))
    xl_ftwo(c, m, w, d, bytes, if turn { b } else { a }, if turn { a } else { b })
}

// A number that is neither 0 nor something without a value
fn xl_plain_float(m: Ir, v: int, ty: int) -> bool {
    if !is_const(m, v) { return false }
    let x = m.ins.x[sl_root(m, v)]
    if ty == 0 { return (x & 0x7FFFFFFF) != 0 && (x & 0x7FFFFFFF) <= 0x7F800000 }
    let y = x & ~(1 << 63)
    return y != 0 && y <= 0x7FF0000000000000
}

fn xl_fminmax(mut c: X64, m: Ir, d: int, ty: int, op: int, a: int, b: int) {
    let w = if op == O_FMIN() { XF_MIN() } else { XF_MAX() }
    let bytes = 4 + 4 * ty
    // The machine gives the second operand when the two are equal or cannot be compared
    if xl_plain_float(m, b, ty) { xl_ftwo(c, m, xw_fop(w, ty), d, bytes, a, b) }
    else if xl_plain_float(m, a, ty) { xl_ftwo(c, m, xw_fop(w, ty), d, bytes, b, a) }
    else { xem_cold(c, (if op == O_FMIN() { XZ_MIN() } else { XZ_MAX() }) + 8 * ty, XR_DNM(), d, xl_reg(c, m, a), xl_reg(c, m, b), NONE()) }
}

// d = +- x * y +- z, signs = 2 for the first minus + 1 for the second; w = form of the lanes: 4 for doubles + 8 for all of them
fn xl_fma(mut c: X64, m: Ir, d: int, w: int, x0: int, y0: int, z0: int, signs: int) {
    mut x = x0
    mut y = y0
    mut z = z0
    mut p = signs >> 1
    mut s = signs & 1
    let nx = xl_unsign(c, m, x)
    let ny = xl_unsign(c, m, y)
    let nz = xl_unsign(c, m, z)
    if nx >= 0 { x = nx ; p = 1 - p }
    if ny >= 0 { y = ny ; p = 1 - p }
    if nz >= 0 { z = nz ; s = 1 - s }
    let bytes = if w >= 8 { 16 } else { 4 + w }
    let q = w + (if p == 0 { s } else { 2 + s })
    let f = XR_DN() + XR_A() + xk_of(XK_FMA())
    if xl_load_of(c, m, y, bytes) < 0 {
        if xl_load_of(c, m, x, bytes) >= 0 {
            let t = x
            x = y
            y = t
        } else if xl_load_of(c, m, z, bytes) >= 0 || (is_const(m, z) && !is_const(m, y)) {
            // The number that is added comes from memory
            let n = xl_reg(c, m, x)
            let k = xl_reg(c, m, y)
            xl_arg(c, m, z, bytes)
            let e = xem_arg(c, 0, f, d, n, k)
            c.s.q[e] = q + 32
            return
        }
    }
    let n = xl_reg(c, m, x)
    let a = xl_reg(c, m, z)
    xl_arg(c, m, y, bytes)
    let e = xem_arg(c, 0, f, d, n, a)
    c.s.q[e] = q
}

fn xl_float(mut c: X64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v] - T_F32()
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let bytes = 4 + 4 * ty
    if op == O_FADD() || op == O_FSUB() {
        let y = xl_unsign(c, m, b)
        if y >= 0 && op == O_FSUB() { xl_ftwo_swap(c, m, xw_fop(XF_ADD(), ty), d, bytes, a, y) }
        else if y >= 0 { xl_ftwo(c, m, xw_fop(XF_SUB(), ty), d, bytes, a, y) }
        else if op == O_FSUB() { xl_ftwo(c, m, xw_fop(XF_SUB(), ty), d, bytes, a, b) }
        else if xl_unsign(c, m, a) >= 0 { xl_ftwo(c, m, xw_fop(XF_SUB(), ty), d, bytes, b, xl_unsign(c, m, a)) }
        else { xl_ftwo_swap(c, m, xw_fop(XF_ADD(), ty), d, bytes, a, b) }
    }
    else if op == O_FMUL() { xl_ftwo_swap(c, m, xw_fop(XF_MUL(), ty), d, bytes, a, b) }
    else if op == O_FDIV() { xl_ftwo(c, m, xw_fop(XF_DIV(), ty), d, bytes, a, b) }
    else if op == O_FMIN() || op == O_FMAX() { xl_fminmax(c, m, d, ty, op, a, b) }
    else if op == O_FNEG() || op == O_FABS() {
        let n = xl_reg(c, m, a)
        let sign = if ty == 0 { 1 << 31 } else { 1 << 63 }
        if op == O_FNEG() { xl_wide_float(c, ty, sign) } else { xl_wide_float(c, ty, if ty == 0 { sign - 1 } else { ~sign }) }
        xem_arg(c, xw_fvec(if op == O_FNEG() { XF_XOR() } else { XF_AND() }, 0), XR_DN(), d, n, NONE())
    }
    else if op == O_FSQRT() {
        let n = xl_reg(c, m, a)
        xem(c, xw_fop(XF_SQRT(), ty), XR_DNM(), d, n, n, NONE())
    }
    else if op <= O_FROUND() {
        let n = xl_reg(c, m, a)
        let e = xem(c, xw_round(ty), XR_DNM() + XR_IMM(), d, n, n, NONE())
        c.s.y[e] = xround_mode(op - O_FFLOOR())
    }
    else { xl_fma(c, m, d, 4 * ty, a, b, m.ins.c[v], 2 * b2i(op == O_FNMA()) + b2i(op == O_FMS())) }
}
// floor, ceil, trunc, round
fn xround_mode(i: int) -> int { return if i == 3 { 8 } else { 9 + i } }

// ---- conversions -----------------------------------------------------------------------------------
// The register whose upper lanes a conversion takes over: zeros in loops, so that it does not wait for older results
fn xl_upper(mut c: X64) -> int {
    return if c.sel.home == c.sel.cur { NONE() } else { xl_const(c, KC_FLT(), 0, 0, 1, c.sel.home) }
}
fn xem_from_int(mut c: X64, ty: int, sf: int, d: int) {
    let up = c.ar.reg
    let mem = c.ar.mem
    let z = xl_upper(c)
    c.ar.reg = up
    c.ar.mem = mem
    xem_arg(c, xw_cvtsi(ty, sf), if z == NONE() { XR_D() } else { XR_DN() }, d, z, NONE())
}

fn xl_from_int(mut c: X64, m: Ir, d: int, ty: int, from: int, uns: bool, a: int) {
    let sf = from - T_I32()
    if !uns {
        let r = xl_look(c, m, a)
        if r >= 0 {
            if m.ins.op[r] == O_SEXT() {
                xl_arg(c, m, m.ins.a[r], 4)
                xem_from_int(c, ty, 0, d)
                return
            }
        }
        xl_arg(c, m, a, 4 + 4 * sf)
        xem_from_int(c, ty, sf, d)
        return
    }
    let r = sl_root(m, a)
    if sf == 1 && sl_width(m, r, 3) == 64 {
        let z = xl_upper(c)
        xem_cold(c, XZ_UF() + 8 * ty, XR_D() + XR_N() + XR_AW() + (if z == NONE() { 0 } else { XR_M() }), d, xl_reg(c, m, a), z, xnew(c))
        return
    }
    if sf == 1 || (m.ins.ty[r] == T_I32() && sl_zero_top(m, r, 3)) {
        c.ar.mem = 0
        c.ar.reg = xl_reg(c, m, a)
        xem_from_int(c, ty, 1, d)
        return
    }
    let t = xnew(c)
    c.ar.mem = 0
    c.ar.reg = t
    xem_from_int(c, ty, 1, d)
    xl_extend(c, m, t, 1, a, 4, 0)
}

fn xl_convert(mut c: X64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let ty = m.ins.ty[v]
    let from = m.ins.k[v]
    if op == O_FEXT() || op == O_FCUT() {
        let n = xl_reg(c, m, a)
        xem(c, if op == O_FEXT() { XW_CVTSS2SD() } else { XW_CVTSD2SS() }, XR_DNM(), d, n, n, NONE())
    } else if op == O_BITS() {
        let wide = b2i(ty == T_I64() || ty == T_F64())
        if xl_load_of(c, m, a, 4 + 4 * wide) >= 0 {
            xl_arg(c, m, a, 4 + 4 * wide)
            xem_mem(c, if ty >= T_F32() { xw_fload(wide) } else { XW_MOV() + (wide << 12) + XP_D() }, XR_D(), d, NONE(), NONE())
        } else if ty >= T_F32() {
            xem(c, xw_movd(wide), XR_DM() + XR_MOK(), d, NONE(), xl_reg(c, m, a), NONE())
        } else {
            xem(c, xw_movdr(wide), XR_DN() + XR_RMD(), d, xl_reg(c, m, a), NONE(), NONE())
        }
    } else if op == O_SITOF() || op == O_UITOF() {
        xl_from_int(c, m, d, ty - T_F32(), from, op == O_UITOF(), a)
    } else {
        let ft = from - T_F32()
        let n = xl_reg(c, m, a)
        if op == O_FTOSI() { xem_cold(c, XZ_SI() + 8 * ft + 16 * (ty - T_I32()), XR_DM(), d, NONE(), n, NONE()) }
        else if ty == T_I32() { xem_cold(c, XZ_UI32() + 8 * ft, XR_DM() + XR_AW(), d, NONE(), n, xnew(c)) }
        else { xem_cold(c, XZ_UI64() + 8 * ft, XR_DM() + XR_AW(), d, NONE(), n, xnew_f(c)) }
    }
}

// g = the upper 16 bits of a number of 32 bits, rounded to the nearest one, halves to the even one
fn xl_to_bf16(mut c: X64, m: Ir, g: int, v: int) {
    xem_cold(c, XZ_BF16(), XR_DM() + XR_AW(), g, NONE(), xl_reg(c, m, v), xnew(c))
}
