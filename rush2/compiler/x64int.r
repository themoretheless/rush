// Integer arithmetic, checked arithmetic, booleans and choices in x86-64 instructions.
// Groups are appended in reverse order, see x64sel.r

// ---- sums ------------------------------------------------------------------------------------
// v = x << k with k up to 3, made only for this: the instruction, or -1
fn xl_times(c: X64, m: Ir, v: int, sf: int) -> int {
    let r = xl_look(c, m, v)
    if r < 0 { return 0 - 1 }
    if sf == 1 && m.ins.ty[r] != T_I64() { return 0 - 1 }
    let k = shift_of(m, r, O_SHL(), m.ins.ty[r])
    return if k > 0 && k <= 3 { r } else { 0 - 1 }
}

// v = x + number, made only for this
fn xl_plus(c: X64, m: Ir, v: int, sf: int) -> int {
    let r = xl_look(c, m, v)
    if r < 0 { return 0 - 1 }
    if m.ins.op[r] != O_ADD() || (sf == 1 && m.ins.ty[r] != T_I64()) { return 0 - 1 }
    if !is_const(m, m.ins.b[r]) { return 0 - 1 }
    return if xe_fits(const_of(m, m.ins.b[r])) { r } else { 0 - 1 }
}

// d = a + b + k with one lea, which also shifts one of them
fn xl_lea(mut c: X64, m: Ir, d: int, sf: int, a0: int, b0: int, k0: int) {
    mut a = a0
    mut b = b0
    mut k = k0
    let pa = xl_plus(c, m, a, sf)
    let pb = if pa < 0 { xl_plus(c, m, b, sf) } else { 0 - 1 }
    let inner = if pa >= 0 { const_of(m, m.ins.b[pa]) } else if pb >= 0 { const_of(m, m.ins.b[pb]) } else { 0 }
    if xe_fits(k + inner) {
        k = k + inner
        if pa >= 0 { a = m.ins.a[pa] }
        if pb >= 0 { b = m.ins.a[pb] }
    }
    let tb = xl_times(c, m, b, sf)
    let ta = if tb < 0 { xl_times(c, m, a, sf) } else { 0 - 1 }
    let t = max2(ta, tb)
    let base = xl_reg(c, m, if ta >= 0 { b } else { a })
    let index = xl_reg(c, m, if t >= 0 { m.ins.a[t] } else { b })
    xa_set(c, base, index, if t >= 0 { const_of(m, m.ins.b[t]) & 3 } else { 0 }, k)
    xem_lea(c, d, sf)
}

fn xl_add_imm(mut c: X64, m: Ir, d: int, sf: int, a: int, value: int) {
    let k = if sf == 0 { sext32(value) } else { value }
    if k == 0 {
        xem_mov(c, sf, d, xl_reg(c, m, a))
        return
    }
    if !xe_fits(k) {
        let n = xl_reg(c, m, a)
        xl_big(c, k)
        xem_arg(c, xw_alu(XA_ADD(), 1) + XP_D(), XR_DN() + XR_TIE() + XR_SWAP() + XR_FSET(), d, n, NONE())
        return
    }
    let r = xl_look(c, m, a)
    if r >= 0 {
        if m.ins.op[r] == O_ADD() && (sf == 0 || m.ins.ty[r] == T_I64()) && !is_const(m, m.ins.b[r]) && !is_const(m, m.ins.a[r]) {
            if xl_load_of(c, m, m.ins.a[r], 4 + 4 * sf) < 0 && xl_load_of(c, m, m.ins.b[r], 4 + 4 * sf) < 0 {
                xl_lea(c, m, d, sf, m.ins.a[r], m.ins.b[r], k)
                return
            }
        }
        if xl_times(c, m, a, sf) >= 0 {
            xa_set(c, NONE(), xl_reg(c, m, m.ins.a[r]), const_of(m, m.ins.b[r]) & 3, k)
            xem_lea(c, d, sf)
            return
        }
    }
    xem_addi(c, d, xl_reg(c, m, a), k, sf)
}

// A number of 64 bits that does not fit into an instruction: from behind the code, in loops from a register
fn xl_big(mut c: X64, k: int) {
    if c.sel.home == c.sel.cur {
        xa_other(c, AS_LIT(), xlit(c, k, 0, 8), 0)
        c.ar.mem = 1
        return
    }
    c.ar.mem = 0
    c.ar.reg = xl_int(c, k, 1)
}

// a + 1 or a - 1 if a comparison holds whose answer can be had in the carry; a sum in front can take it along
fn xl_carry(mut c: X64, m: Ir, d: int, sf: int, sub: int, a: int, v: int) -> bool {
    let r = xl_look(c, m, v)
    if r < 0 { return false }
    if m.ins.op[r] != O_ICMP() && m.ins.op[r] != O_FCMP() { return false }
    xc_load(c, m, r)
    if !xc_to_carry(c) { return false }
    let yes = c.cm.cc == XC_B()
    let s = xl_look(c, m, a)
    mut x = a
    mut y = 0 - 1
    if s >= 0 && yes {
        if m.ins.op[s] == O_ADD() + sub && m.ins.ty[s] == T_I32() + sf && !is_const(m, m.ins.b[s]) {
            x = m.ins.a[s]
            y = m.ins.b[s]
        }
    }
    let n = xl_reg(c, m, x)
    if y >= 0 {
        let code = if sub == 1 { XA_SBB() } else { XA_ADC() }
        xem(c, xw_alu(code, sf) + XP_D(), XR_DNM() + XR_TIE() + XR_FSET() + XR_FUSE() + (if sub == 1 { XR_LATE() } else { XR_SWAP() }), d, n, xl_reg(c, m, y), NONE())
    } else {
        // Without carry: - (-1) - 0 = + 1 and + (-1) + 0 = - 1
        let code = if yes == (sub == 0) { XA_ADC() } else { XA_SBB() }
        let k = if yes { 0 } else { 0 - 1 }
        let e = xem_twoi(c, xw_alu_imm(code, sf, k), d, n, k)
        c.s.f[e] = c.s.f[e] + XR_FUSE()
    }
    xc_plain(c, m)
    return true
}

// Turns the comparison c.cm so that the carry answers it: XC_B with, XC_AE without
fn xc_to_carry(mut c: X64) -> bool {
    let cc = c.cm.cc
    if c.cm.konst == 1 && !xe_fits(c.cm.imm) { return false }
    if cc == XC_B() || cc == XC_AE() { return true }
    if c.cm.fp == 1 { return false }
    if c.cm.konst == 1 {
        let up = c.cm.imm + 1
        if c.cm.imm == 0 - 1 || !xe_fits(up) { return false }
        if (cc == XC_E() && c.cm.imm == 0) || cc == XC_BE() { c.cm.cc = XC_B() }
        else if (cc == XC_NE() && c.cm.imm == 0) || cc == XC_A() { c.cm.cc = XC_AE() }
        else { return false }
        c.cm.imm = up
        return true
    }
    if cc != XC_A() && cc != XC_BE() { return false }
    let a = c.cm.a
    c.cm.a = c.cm.b
    c.cm.b = a
    c.cm.cc = if cc == XC_A() { XC_B() } else { XC_AE() }
    return true
}

// Exactly the comparison c.cm, for those who read the carry
fn xc_plain(mut c: X64, m: Ir) {
    let bytes = 4 + 4 * c.cm.sf
    if c.cm.konst == 1 {
        xl_arg(c, m, c.cm.a, bytes)
        let e = xem_arg(c, xw_alu_imm(XA_CMP(), c.cm.sf, c.cm.imm), XR_IMM() + XR_FSET(), NONE(), NONE(), NONE())
        c.s.y[e] = c.cm.imm
        return
    }
    let n = xl_reg(c, m, c.cm.a)
    xl_arg(c, m, c.cm.b, bytes)
    xem_arg(c, if c.cm.fp == 1 { xw_ucomi(c.cm.sf) } else { xw_alu(XA_CMP(), c.cm.sf) + XP_N() }, XR_N() + XR_FSET(), NONE(), n, NONE())
}

// d = n op m for an operation whose operands may be exchanged; one of them may come from memory
fn xl_both(mut c: X64, m: Ir, w: int, d: int, sf: int, a: int, b: int) {
    let bytes = 4 + 4 * sf
    let swap = xl_load_of(c, m, b, bytes) < 0 && xl_load_of(c, m, a, bytes) >= 0
    let n = xl_reg(c, m, if swap { b } else { a })
    xl_arg(c, m, if swap { a } else { b }, bytes)
    xem_arg(c, w + XP_D(), XR_DN() + XR_TIE() + XR_SWAP() + XR_FSET(), d, n, NONE())
}

fn xl_add(mut c: X64, m: Ir, d: int, sf: int, a0: int, b0: int) {
    let turn = is_const(m, a0) && !is_const(m, b0)
    let a = if turn { b0 } else { a0 }
    let b = if turn { a0 } else { b0 }
    if is_const(m, b) {
        xl_add_imm(c, m, d, sf, a, const_of(m, b))
        return
    }
    if xl_carry(c, m, d, sf, 0, a, b) { return }
    if xl_carry(c, m, d, sf, 0, b, a) { return }
    let rb = xl_look(c, m, b)
    if rb >= 0 {
        if m.ins.op[rb] == O_NEG() && m.ins.ty[rb] == T_I32() + sf {
            xl_sub(c, m, d, sf, a, m.ins.a[rb])
            return
        }
    }
    if xl_rotate(c, m, d, sf, a, b) { return }
    if xl_load_of(c, m, a, 4 + 4 * sf) >= 0 || xl_load_of(c, m, b, 4 + 4 * sf) >= 0 {
        xl_both(c, m, xw_alu(XA_ADD(), sf), d, sf, a, b)
        return
    }
    xl_lea(c, m, d, sf, a, b, 0)
}

fn xl_sub(mut c: X64, m: Ir, d: int, sf: int, a: int, b: int) {
    if is_const(m, b) {
        xl_add_imm(c, m, d, sf, a, 0 - const_of(m, b))
        return
    }
    if is_const(m, a) {
        let k = if sf == 0 { sext32(const_of(m, a)) } else { const_of(m, a) }
        if k == 0 {
            xem_one(c, XW_NEG() + (sf << 12), XR_FSET(), d, xl_reg(c, m, b))
            return
        }
        if k == 0 - 1 {
            xem_one(c, XW_NOT() + (sf << 12), 0, d, xl_reg(c, m, b))
            return
        }
        if k > 0 && (k & (k + 1)) == 0 && xe_fits(k) && sl_width(m, sl_root(m, b), 3) <= 64 - clz64(k) {
            // Nothing is borrowed from a row of ones
            xem_twoi(c, xw_alu_imm(XA_XOR(), sf, k), d, xl_reg(c, m, b), k)
            return
        }
        let t = xnew(c)
        xl_arg(c, m, b, 4 + 4 * sf)
        xem_arg(c, xw_alu(XA_SUB(), sf) + XP_D(), XR_DN() + XR_TIE() + XR_FSET(), d, t, NONE())
        xem_int(c, t, k, sf)
        return
    }
    if xl_carry(c, m, d, sf, 1, a, b) { return }
    let n = xl_reg(c, m, a)
    xl_arg(c, m, b, 4 + 4 * sf)
    xem_arg(c, xw_alu(XA_SUB(), sf) + XP_D(), XR_DN() + XR_TIE() + XR_FSET(), d, n, NONE())
}

// ---- logic -----------------------------------------------------------------------------------------
fn XP_A() -> int { return 0x3000000 }   // reg = a

// The low bytes of a value with zeros or copies of the sign above them
fn xl_extend(mut c: X64, m: Ir, d: int, sf: int, a: int, bytes: int, sign: int) {
    let u = xl_low_load(c, m, a, bytes)
    if u >= 0 {
        xl_addr_of(c, m, u)
        c.ar.mem = 1
    } else {
        c.ar.mem = 0
        c.ar.reg = xl_reg(c, m, a)
    }
    let w = if bytes == 4 { if sign == 1 { XW_SX32() } else { XW_MOV() } }
        else if bytes == 2 { if sign == 1 { XW_SX16() + (sf << 12) } else { XW_ZX16() } }
        else if sign == 1 { XW_SX8() + (sf << 12) } else { XW_ZX8() }
    xem_arg(c, w + XP_D(), XR_D(), d, NONE(), NONE())
}

fn xl_and_imm(mut c: X64, m: Ir, d: int, wide: int, a: int, value: int) {
    let k = if wide == 0 { zext32(value) } else { value }
    if k == 0 {
        xem_int(c, d, 0, 0)
        return
    }
    if k == (if wide == 0 { 0xFFFFFFFF } else { 0 - 1 }) {
        xem_mov(c, wide, d, xl_reg(c, m, a))
        return
    }
    if k == 255 || k == 65535 || k == 0xFFFFFFFF {
        xl_extend(c, m, d, 0, a, if k == 255 { 1 } else if k == 65535 { 2 } else { 4 }, 0)
        return
    }
    // The upper half of the result is zero anyway after an instruction for 32 bits
    let sf = if k > 0 && k <= 0xFFFFFFFF { 0 } else { wide }
    let x = if sf == 0 { sext32(k) } else { k }
    if xe_fits(x) {
        xem_twoi(c, xw_alu_imm(XA_AND(), sf, x), d, xl_reg(c, m, a), x)
        return
    }
    let hole = log2_of(k ^ (0 - 1))
    if hole >= 0 {
        xem_twoi(c, xw_bit(6, 1), d, xl_reg(c, m, a), hole)
        return
    }
    if c.sel.home == c.sel.cur && k > 0 && (k & (k + 1)) == 0 {
        let t = xnew(c)
        xem_shift(c, XS_SHR(), 1, d, t, clz64(k))
        xem_shift(c, XS_SHL(), 1, t, xl_reg(c, m, a), clz64(k))
        return
    }
    let n = xl_reg(c, m, a)
    xl_big(c, k)
    xem_arg(c, xw_alu(XA_AND(), 1) + XP_D(), XR_DN() + XR_TIE() + XR_SWAP() + XR_FSET(), d, n, NONE())
}

// x | k and x ^ k
fn xl_or_imm(mut c: X64, m: Ir, d: int, sf: int, op: int, a: int, value: int) {
    let k = if sf == 0 { sext32(value) } else { value }
    let n = xl_reg(c, m, a)
    if k == 0 { xem_mov(c, sf, d, n) }
    else if k == 0 - 1 && op == 1 { xem_int(c, d, 0 - 1, sf) }
    else if k == 0 - 1 { xem_one(c, XW_NOT() + (sf << 12), 0, d, n) }
    else if xe_fits(k) { xem_twoi(c, xw_alu_imm(if op == 1 { XA_OR() } else { XA_XOR() }, sf, k), d, n, k) }
    else if log2_of(k) >= 0 { xem_twoi(c, xw_bit(if op == 1 { 5 } else { 7 }, 1), d, n, log2_of(k)) }
    else {
        xl_big(c, k)
        xem_arg(c, xw_alu(if op == 1 { XA_OR() } else { XA_XOR() }, 1) + XP_D(), XR_DN() + XR_TIE() + XR_SWAP() + XR_FSET(), d, n, NONE())
    }
}

// (x << k) | (y >> (width - k))
fn xl_rotate(mut c: X64, m: Ir, d: int, sf: int, a: int, b: int) -> bool {
    let ty = T_I32() + sf
    let ra = xl_look(c, m, a)
    let rb = xl_look(c, m, b)
    if ra < 0 || rb < 0 { return false }
    let turn = m.ins.op[ra] == O_SHR()
    let rl = if turn { rb } else { ra }
    let rr = if turn { ra } else { rb }
    let up = shift_of(m, rl, O_SHL(), ty)
    let down = shift_of(m, rr, O_SHR(), ty)
    if up <= 0 || down <= 0 || up + down != 32 + 32 * sf { return false }
    let x = m.ins.a[rl]
    let y = m.ins.a[rr]
    if sl_root(m, x) == sl_root(m, y) {
        let e = xem(c, XW_RORX() + (sf << 12) + XP_D(), XR_DM() + XR_IMM() + XR_MOK(), d, NONE(), xl_reg(c, m, x), NONE())
        c.s.y[e] = down
        return true
    }
    let e = xem(c, XW_SHLD() + (sf << 12) + XP_A(), XR_DN() + XR_A() + XR_TIE() + XR_RMD() + XR_FSET() + XR_IMM(), d, xl_reg(c, m, x), NONE(), xl_reg(c, m, y))
    c.s.y[e] = up
    return true
}

// Is v = ~x, made only for this? Then x, otherwise -1
fn xl_not_of(c: X64, m: Ir, v: int, ty: int) -> int {
    let r = xl_look(c, m, v)
    if r < 0 { return 0 - 1 }
    if m.ins.ty[r] != ty { return 0 - 1 }
    if m.ins.op[r] == O_NOT() { return m.ins.a[r] }
    if m.ins.op[r] != O_XOR() || !is_const(m, m.ins.b[r]) { return 0 - 1 }
    return if const_of(m, m.ins.b[r]) == 0 - 1 { m.ins.a[r] } else { 0 - 1 }
}

// v = x - 1 or v = -x: 1, 2, otherwise 0; x goes to c.cm.a
fn xl_near_self(mut c: X64, m: Ir, v: int, ty: int) -> int {
    let r = xl_look(c, m, v)
    if r < 0 { return 0 }
    if m.ins.ty[r] != ty { return 0 }
    let op = m.ins.op[r]
    c.cm.a = m.ins.a[r]
    if op == O_NEG() { return 2 }
    if op == O_ADD() && is_const(m, m.ins.b[r]) { return b2i(const_of(m, m.ins.b[r]) == 0 - 1) }
    if op == O_SUB() && is_const(m, m.ins.b[r]) { return b2i(const_of(m, m.ins.b[r]) == 1) }
    if op == O_SUB() && is_const(m, m.ins.a[r]) {
        c.cm.a = m.ins.b[r]
        return if const_of(m, m.ins.a[r]) == 0 { 2 } else { 0 }
    }
    return 0
}

// The instructions for single bits: a & ~x, x & (x - 1), x & -x, x ^ (x - 1), x & ((1 << n) - 1)
fn xl_bits(mut c: X64, m: Ir, d: int, sf: int, op: int, a: int, b: int) -> bool {
    let ty = T_I32() + sf
    let how = xl_near_self(c, m, b, ty)
    if how > 0 && (op == 0 || how == 1) && sl_root(m, c.cm.a) == sl_root(m, a) {
        let w = if op == 2 { XW_BLSMSK() } else if how == 1 { 0x1A2F3 } else { XW_BLSI() }
        xem(c, w + (sf << 12) + XP_VD(), XR_DM() + XR_MOK() + XR_FSET(), d, NONE(), xl_reg(c, m, a), NONE())
        return true
    }
    if op != 0 { return false }
    if how == 1 {
        let n = xc_bit_of(c, m, c.cm.a)
        if n >= 0 {
            // The machine cuts nothing off for counts beyond the width, the language takes them modulo the width
            if sl_width(m, sl_root(m, n), 3) <= 5 + sf {
                let r = xl_reg(c, m, n)
                xl_arg(c, m, a, 4 + 4 * sf)
                xem_arg(c, XW_BZHI() + (sf << 12) + XP_DN(), XR_DN() + XR_FSET(), d, r, NONE())
                return true
            }
        }
    }
    let x = xl_not_of(c, m, b, ty)
    if x < 0 { return false }
    let n = xc_bit_of(c, m, x)
    if n >= 0 {
        xem(c, 0x1B3 + (sf << 12) + XP_A(), XR_DN() + XR_A() + XR_TIE() + XR_RMD() + XR_FSET(), d, xl_reg(c, m, a), NONE(), xl_reg(c, m, n))
        return true
    }
    let r = xl_reg(c, m, x)
    xl_arg(c, m, a, 4 + 4 * sf)
    xem_arg(c, XW_ANDN() + (sf << 12) + XP_DN(), XR_DN() + XR_FSET(), d, r, NONE())
    return true
}

// x | (1 << n) and x ^ (1 << n)
fn xl_one_bit(mut c: X64, m: Ir, d: int, sf: int, op: int, a: int, b: int) -> bool {
    let n = xc_bit_of(c, m, b)
    if n < 0 { return false }
    if m.ins.ty[xl_look(c, m, b)] != T_I32() + sf { return false }
    xem(c, (if op == 1 { 0x1AB } else { 0x1BB }) + (sf << 12) + XP_A(), XR_DN() + XR_A() + XR_TIE() + XR_RMD() + XR_FSET(), d, xl_reg(c, m, a), NONE(), xl_reg(c, m, n))
    return true
}

// (x >> n) & ((1 << w) - 1) in a loop that needs x again: one instruction with a number from a register, not a copy, a shift and a mask
fn xl_field(mut c: X64, m: Ir, d: int, sf: int, a: int, value: int) -> bool {
    if c.sel.home == c.sel.cur { return false }
    let r = xl_look(c, m, a)
    if r < 0 { return false }
    let n = shift_of(m, r, O_SHR(), T_I32() + sf)
    let mask = if sf == 0 { zext32(value) } else { value }
    if mask <= 0 || mask >= 1 << 62 { return false }
    let w = log2_of(mask + 1)
    if n <= 0 || w <= 0 || n + w >= 32 + 32 * sf { return false }
    if c.v.uses[sl_root(m, m.ins.a[r])] < 2 { return false }
    let by = xl_const(c, KC_INT(), n + (w << 8), 0, 0, xl_near(c))
    xl_arg(c, m, m.ins.a[r], 4 + 4 * sf)
    xem_arg(c, XW_BEXTR() + (sf << 12) + XP_DN(), XR_DN() + XR_FSET(), d, by, NONE())
    return true
}

// op: 0 = and, 1 = or, 2 = xor
fn xl_logic(mut c: X64, m: Ir, d: int, sf: int, op: int, x: int, y: int) {
    let swap = is_const(m, x) && !is_const(m, y)
    let a = if swap { y } else { x }
    let b = if swap { x } else { y }
    if is_const(m, b) {
        if op == 0 { if xl_field(c, m, d, sf, a, const_of(m, b)) { return } }
        if op == 0 { xl_and_imm(c, m, d, sf, a, const_of(m, b)) } else { xl_or_imm(c, m, d, sf, op, a, const_of(m, b)) }
        return
    }
    if op > 0 {
        if xl_rotate(c, m, d, sf, a, b) { return }
        if xl_one_bit(c, m, d, sf, op, a, b) { return }
        if xl_one_bit(c, m, d, sf, op, b, a) { return }
    }
    if op != 1 {
        if xl_bits(c, m, d, sf, op, a, b) { return }
        if xl_bits(c, m, d, sf, op, b, a) { return }
    }
    xl_both(c, m, xw_alu(if op == 0 { XA_AND() } else if op == 1 { XA_OR() } else { XA_XOR() }, sf), d, sf, a, b)
}

// The count of a shift without what the machine cuts off itself
fn xl_count(c: X64, m: Ir, b: int, bits: int) -> int {
    mut n = b
    while true {
        let r = xl_look(c, m, n)
        if r < 0 { return n }
        let o = m.ins.op[r]
        if o == O_ZEXT() || o == O_SEXT() || o == O_ZEXT8() { n = m.ins.a[r] }
        else if o == O_AND() && is_const(m, m.ins.b[r]) {
            if (const_of(m, m.ins.b[r]) & (bits - 1)) != bits - 1 { return n }
            n = m.ins.a[r]
        }
        else { return n }
    }
    return n
}

fn xl_shift(mut c: X64, m: Ir, d: int, sf: int, op: int, a: int, b: int) {
    let bits = 32 + 32 * sf
    let ty = T_I32() + sf
    if !is_const(m, b) {
        let count = xl_count(c, m, b, bits)
        if op == O_ROR() {
            xl_from(c, d, RAX(), T_I64())
            let from = move_add(c.l, RAX(), xl_any(c, m, a), ty)
            move_add(c.l, RCX(), xl_any(c, m, count), T_I32())
            xl_fix(c, xw_shift_cl(XS_ROR(), sf), 0, from, 2, 1 << RAX(), 0)
            return
        }
        let w = (if op == O_SHL() { XW_SHLX() } else if op == O_SHR() { XW_SHRX() } else { XW_SARX() }) + (sf << 12)
        let n = xl_reg(c, m, count)
        xl_arg(c, m, a, 4 + 4 * sf)
        xem_arg(c, w + XP_DN(), XR_DN(), d, n, NONE())
        return
    }
    let k = const_of(m, b) & (bits - 1)
    if k == 0 {
        xem_mov(c, sf, d, xl_reg(c, m, a))
        return
    }
    if op == O_ROR() {
        xl_arg(c, m, a, 4 + 4 * sf)
        let e = xem_arg(c, XW_RORX() + (sf << 12) + XP_D(), XR_D() + XR_IMM(), d, NONE(), NONE())
        c.s.y[e] = k
        return
    }
    let r = xl_look(c, m, a)
    let left = shift_of(m, r, O_SHL(), ty)
    if op != O_SHL() && left == k && (bits - k == 8 || bits - k == 16 || bits - k == 32) {
        xl_extend(c, m, d, sf, m.ins.a[r], (bits - k) / 8, b2i(op == O_SAR()))
        return
    }
    xem_shift(c, if op == O_SHL() { XS_SHL() } else if op == O_SHR() { XS_SHR() } else { XS_SAR() }, sf, d, xl_reg(c, m, a), k)
}

// An instruction whose operands stand in fixed registers, row `from` and following of the moves. r/m is c.ar
fn xl_fix(mut c: X64, w: int, f: int, from: int, count: int, clob: int, d: int) -> int {
    let row = xcall_new(c, from, count, clob, 0 - 1, 0)
    let roles = f + XR_FSET() + xk_of(XK_FIX())
    let e = xem(c, w, roles, if d == 0 { NONE() } else { d }, NONE(), NONE(), NONE())
    c.s.q[e] = row
    mut j = 0
    while j < count {
        xtouch(c, c.l.src.d[from + j], e)
        j += 1
    }
    return e
}
// The same with r/m from xl_arg
fn xl_fix_arg(mut c: X64, w: int, f: int, from: int, count: int, clob: int, d: int) -> int {
    let row = xcall_new(c, from, count, clob, 0 - 1, 0)
    let e = xem_arg(c, w, f + XR_FSET() + xk_of(XK_FIX()), if d == 0 { NONE() } else { d }, NONE(), NONE())
    c.s.q[e] = row
    mut j = 0
    while j < count {
        xtouch(c, c.l.src.d[from + j], e)
        j += 1
    }
    return e
}

// ---- multiplication ----------------------------------------------------------------------------------
fn xl_mul(mut c: X64, m: Ir, d: int, sf: int, x: int, y: int) {
    let a = if is_const(m, x) { y } else { x }
    let b = if is_const(m, x) { x } else { y }
    if !is_const(m, b) {
        xl_both(c, m, XW_IMUL() + (sf << 12), d, sf, a, b)
        return
    }
    let k = if sf == 0 { sext32(const_of(m, b)) } else { const_of(m, b) }
    let up = log2_of(if sf == 0 { zext32(k) } else { k })
    if k == 0 { xem_int(c, d, 0, 0) }
    else if k == 0 - 1 { xem_one(c, XW_NEG() + (sf << 12), XR_FSET(), d, xl_reg(c, m, a)) }
    else if up == 0 { xem_mov(c, sf, d, xl_reg(c, m, a)) }
    else if up > 0 { xem_shift(c, XS_SHL(), sf, d, xl_reg(c, m, a), up) }
    else if k == 3 || k == 5 || k == 9 {
        let n = xl_reg(c, m, a)
        xa_set(c, n, n, log2_of(k - 1), 0)
        xem_lea(c, d, sf)
    } else if xe_fits(k) {
        xl_arg(c, m, a, 4 + 4 * sf)
        let e = xem_arg(c, xw_imul_imm(sf, k), XR_D() + XR_IMM() + XR_FSET(), d, NONE(), NONE())
        c.s.y[e] = k
    } else {
        let n = xl_reg(c, m, a)
        xl_big(c, k)
        xem_arg(c, XW_IMUL() + XW_W() + XP_D(), XR_DN() + XR_TIE() + XR_SWAP() + XR_FSET(), d, n, NONE())
    }
}

// The upper half of the product; for two registers of 32 bits as well
fn xl_mulh(mut c: X64, m: Ir, d: int, sf: int, uns: int, a: int, b: int) {
    if uns == 1 {
        let from = move_add(c.l, RDX(), xl_any(c, m, a), T_I32() + sf)
        xl_arg(c, m, b, 4 + 4 * sf)
        xl_fix_arg(c, XW_MULX() + (sf << 12) + XP_D() + XP_VD(), XR_D(), from, 1, 0, d)
        return
    }
    xl_from(c, d, RDX(), T_I64())
    let from = move_add(c.l, RAX(), xl_any(c, m, a), T_I32() + sf)
    xl_arg(c, m, b, 4 + 4 * sf)
    xl_fix_arg(c, XW_IMULH() + (sf << 12), 0, from, 1, (1 << RAX()) + (1 << RDX()), 0)
}

// d = the upper half of register n times a number
fn xl_mulh_number(mut c: X64, d: int, uns: int, n: int, k: int) {
    if uns == 1 {
        let from = move_add(c.l, RDX(), 0 - 2 - const_add(c.k, KC_INT(), k, 1), T_I64())
        c.ar.mem = 0
        c.ar.reg = n
        xl_fix_arg(c, XW_MULX() + XW_W() + XP_D() + XP_VD(), XR_D(), from, 1, 0, d)
        return
    }
    xl_from(c, d, RDX(), T_I64())
    let from = move_add(c.l, RAX(), 0 - 2 - const_add(c.k, KC_INT(), k, 1), T_I64())
    c.ar.mem = 0
    c.ar.reg = n
    xl_fix_arg(c, XW_IMULH() + XW_W(), 0, from, 1, (1 << RAX()) + (1 << RDX()), 0)
}

// ---- division by numbers ----------------------------------------------------------------------------------
fn xem_sum(mut c: X64, d: int, sf: int, n: int, k: int) {
    xa_set(c, n, k, 0, 0)
    xem_lea(c, d, sf)
}

// Magic number for unsigned division of `bits` wide numbers by k (Hacker's Delight 10-9);
// c.mg.mul, c.mg.shift, c.mg.more = 1 when the number has one bit too many
fn xmagic_u(mut c: X64, k: int, bits: int) {
    let half = 1 << (bits - 1)
    let all = if bits == 64 { 0 - 1 } else { (1 << bits) - 1 }
    let r = (all - k + 1) & all
    let nc = all - (r - udiv(r, k) * k)
    mut p = bits - 1
    mut q1 = udiv(half, nc)
    mut r1 = half - q1 * nc
    mut q2 = udiv(half - 1, k)
    mut r2 = half - 1 - q2 * k
    mut more = 0
    mut again = true
    while again {
        p += 1
        if !ult(r1, nc - r1) {
            q1 = 2 * q1 + 1
            r1 = 2 * r1 - nc
        } else {
            q1 = 2 * q1
            r1 = 2 * r1
        }
        if !ult(r2 + 1, k - r2) {
            if !ult(q2, half - 1) { more = 1 }
            q2 = 2 * q2 + 1
            r2 = 2 * r2 + 1 - k
        } else {
            if !ult(q2, half) { more = 1 }
            q2 = 2 * q2
            r2 = 2 * r2 + 1
        }
        let delta = k - 1 - r2
        again = p < 2 * bits && (ult(q1, delta) || (q1 == delta && r1 == 0))
    }
    c.mg.mul = (q2 + 1) & all
    c.mg.shift = p - bits
    c.mg.more = more
}

// Magic number for signed division by k >= 2 (Hacker's Delight 10-1)
fn xmagic_s(mut c: X64, k: int, bits: int) {
    let half = 1 << (bits - 1)
    let all = if bits == 64 { 0 - 1 } else { (1 << bits) - 1 }
    let anc = half - 1 - (half - udiv(half, k) * k)
    mut p = bits - 1
    mut q1 = udiv(half, anc)
    mut r1 = half - q1 * anc
    mut q2 = udiv(half, k)
    mut r2 = half - q2 * k
    mut again = true
    while again {
        p += 1
        q1 = 2 * q1
        r1 = 2 * r1
        if !ult(r1, anc) {
            q1 = q1 + 1
            r1 = r1 - anc
        }
        q2 = 2 * q2
        r2 = 2 * r2
        if !ult(r2, k) {
            q2 = q2 + 1
            r2 = r2 - k
        }
        let delta = k - r2
        again = ult(q1, delta) || (q1 == delta && r1 == 0)
    }
    c.mg.mul = (q2 + 1) & all
    c.mg.shift = p - bits
    c.mg.more = 0
}

// Numbers below 2^width divided by an odd k with the high half of a 64 bit product:
// the smallest shift for which rounding the magic number up is harmless
fn xmagic_u63(mut c: X64, k: int, width: int) {
    mut s = 0
    while true {
        // mul = ceil(2^(64 + s) / k), by long division
        mut q = 0
        mut r = 0
        mut i = 64 + s
        while i >= 0 {
            r = 2 * r + b2i(i == 64 + s)
            q = 2 * q
            if !ult(r, k) {
                r = r - k
                q = q + 1
            }
            i -= 1
        }
        // The error of the rounding must stay below 2^(64 + s - width)
        let err = k - r
        if 64 + s - width >= 63 || !ult(1 << (64 + s - width), err) {
            c.mg.mul = q + 1
            c.mg.shift = s
            return
        }
        s += 1
    }
}

fn xl_udiv_imm(mut c: X64, m: Ir, d: int, sf: int, a: int, k: int) {
    let up = log2_of(k)
    if up == 0 {
        xem_mov(c, sf, d, xl_reg(c, m, a))
        return
    }
    if up > 0 {
        xem_shift(c, XS_SHR(), sf, d, xl_reg(c, m, a), up)
        return
    }
    if sf == 0 {
        // 2^64 / k rounded up is exact enough for 32 bit numbers
        let r = sl_root(m, a)
        let clean = sl_zero_top(m, r, 3) && m.ins.ty[r] == T_I32()
        let t = if clean { xl_reg(c, m, a) } else { xnew(c) }
        let from = move_add(c.l, RDX(), t, T_I64())
        xl_big(c, udiv(0 - 1, k) + 1)
        xl_fix_arg(c, XW_MULX() + XW_W() + XP_D() + XP_VD(), XR_D(), from, 1, 0, d)
        if !clean { xem_movw(c, t, xl_reg(c, m, a)) }
        return
    }
    xmagic_u(c, k, 64)
    let mul = c.mg.mul
    let shift = c.mg.shift
    if c.mg.more == 0 {
        let t = if shift > 0 { xnew(c) } else { d }
        if shift > 0 { xem_shift(c, XS_SHR(), 1, d, t, shift) }
        xl_mulh_number(c, t, 1, xl_reg(c, m, a), mul)
        return
    }
    let even = ctz64(k)
    if even > 0 {
        // Shifted first, the number is short enough for a magic number that fits
        xmagic_u63(c, lsr64(k, even), 64 - even)
        let s = c.mg.shift
        let t = xnew(c)
        let h = if s > 0 { xnew(c) } else { d }
        if s > 0 { xem_shift(c, XS_SHR(), 1, d, h, s) }
        xl_mulh_number(c, h, 1, t, c.mg.mul)
        xem_shift(c, XS_SHR(), 1, t, xl_reg(c, m, a), even)
        return
    }
    // The sum of number and product has 65 bits: the carry comes back with a rotation
    let h = xnew(c)
    let s = xnew(c)
    let t = if shift > 1 { xnew(c) } else { d }
    if shift > 1 { xem_shift(c, XS_SHR(), 1, d, t, shift - 1) }
    xem_one(c, xw_digit(0xD1, 3) + XW_W(), XR_FSET() + XR_FUSE(), t, s)
    xem_two(c, xw_alu(XA_ADD(), 1), XR_SWAP(), s, h, xl_reg(c, m, a))
    xl_mulh_number(c, h, 1, xl_reg(c, m, a), mul)
}

fn xl_sdiv_imm(mut c: X64, m: Ir, d: int, sf: int, a: int, k: int) {
    let bits = 32 + 32 * sf
    let size = if k < 0 { 0 - k } else { k }
    let up = log2_of(if sf == 0 { zext32(size) } else { size })
    if k == 1 {
        xem_mov(c, sf, d, xl_reg(c, m, a))
        return
    }
    if k == 0 - 1 {
        xem_one(c, XW_NEG() + (sf << 12), XR_FSET(), d, xl_reg(c, m, a))
        return
    }
    if up > 0 {
        let q = if k < 0 { xnew(c) } else { d }
        if k < 0 { xem_one(c, XW_NEG() + (sf << 12), XR_FSET(), d, q) }
        let t = xnew(c)
        xem_shift(c, XS_SAR(), sf, q, t, up)
        xl_round_up(c, m, t, sf, a, up)
        return
    }
    xmagic_s(c, size, bits)
    let shift = c.mg.shift
    let mul = c.mg.mul
    // The product rounds down: negative numbers get one more. A negative divisor takes the difference the other way round
    let q = xnew(c)
    let s = xnew(c)
    if k < 0 { xem_two(c, xw_alu(XA_SUB(), sf), 0, d, s, q) } else { xem_sum(c, d, sf, q, s) }
    if sf == 0 {
        let p = xnew(c)
        let x = xnew(c)
        if k < 0 {
            xem_shift(c, XS_SAR(), 1, q, p, 32 + shift)
            xem_shift(c, XS_SAR(), 1, s, p, 63)
        } else {
            xem_shift(c, XS_SAR(), 1, q, p, 32 + shift)
            xem_shift(c, XS_SHR(), 1, s, p, 63)
        }
        if xe_fits(mul) {
            let e = xem(c, xw_imul_imm(1, mul), XR_DM() + XR_MOK() + XR_IMM() + XR_FSET(), p, NONE(), x, NONE())
            c.s.y[e] = mul
        } else {
            xl_big(c, mul)
            xem_arg(c, XW_IMUL() + XW_W() + XP_D(), XR_DN() + XR_TIE() + XR_SWAP() + XR_FSET(), p, x, NONE())
        }
        xl_extend(c, m, x, 1, a, 4, 1)
        return
    }
    let h = if shift > 0 { xnew(c) } else { q }
    if shift > 0 { xem_shift(c, XS_SAR(), 1, q, h, shift) }
    xem_shift(c, if k < 0 { XS_SAR() } else { XS_SHR() }, 1, s, h, 63)
    if mul < 0 {
        let p = xnew(c)
        xem_sum(c, h, 1, p, xl_reg(c, m, a))
        xl_mulh_number(c, p, 0, xl_reg(c, m, a), mul)
        return
    }
    xl_mulh_number(c, h, 0, xl_reg(c, m, a), mul)
}

// t = a, for negative numbers 2^up - 1 more: then cutting bits off rounds towards zero
fn xl_round_up(mut c: X64, m: Ir, t: int, sf: int, a: int, up: int) {
    let bits = 32 + 32 * sf
    let n = xl_reg(c, m, a)
    if up == 1 || up > 31 {
        let s = xnew(c)
        xem_sum(c, t, sf, s, n)
        if up == 1 {
            xem_shift(c, XS_SHR(), sf, s, n, bits - 1)
            return
        }
        let g = xnew(c)
        xem_shift(c, XS_SHR(), sf, s, g, bits - up)
        xem_shift(c, XS_SAR(), sf, g, n, bits - 1)
        return
    }
    let p = xnew(c)
    let e = xem(c, 0, XR_DNM() + XR_TIE() + XR_MOK() + XR_FUSE() + xk_of(XK_CMOV()), t, p, n, NONE())
    c.s.y[e] = sf
    c.s.c[e] = XC_NS()
    xem(c, XW_TEST() + (sf << 12) + XP_N(), XR_N() + XR_M() + XR_FSET(), NONE(), n, n, NONE())
    xem_addi(c, p, n, (1 << up) - 1, sf)
}

// d = x - q * k
fn xl_rest(mut c: X64, m: Ir, d: int, sf: int, x: int, k: int, q: int) {
    let t = xnew(c)
    xem_two(c, xw_alu(XA_SUB(), sf), 0, d, xl_reg(c, m, x), t)
    let up = log2_of(if sf == 0 { zext32(k) } else { k })
    if up == 0 { xem_copy(c, t, q) }
    else if up > 0 { xem_shift(c, XS_SHL(), sf, t, q, up) }
    else if k == 3 || k == 5 || k == 9 {
        xa_set(c, q, q, log2_of(k - 1), 0)
        xem_lea(c, t, sf)
    } else if xe_fits(k) {
        let e = xem(c, xw_imul_imm(sf, k), XR_DM() + XR_MOK() + XR_IMM() + XR_FSET(), t, NONE(), q, NONE())
        c.s.y[e] = k
    } else {
        xl_big(c, k)
        xem_arg(c, XW_IMUL() + XW_W() + XP_D(), XR_DN() + XR_TIE() + XR_SWAP() + XR_FSET(), t, q, NONE())
    }
}

// Remainder of a signed division by a power of two without the quotient
fn xl_srem_pow(mut c: X64, m: Ir, d: int, sf: int, x: int, up: int) {
    let t = xnew(c)
    let g = xnew(c)
    xem_two(c, xw_alu(XA_SUB(), sf), 0, d, xl_reg(c, m, x), g)
    if up <= 31 {
        let k = 0 - (1 << up)
        xem_twoi(c, xw_alu_imm(XA_AND(), sf, k), g, t, k)
    } else {
        let h = xnew(c)
        xem_shift(c, XS_SHL(), 1, g, h, up)
        xem_shift(c, XS_SHR(), 1, h, t, up)
    }
    xl_round_up(c, m, t, sf, x, up)
}

// ---- division by anything ---------------------------------------------------------------------------------------
// Is x not 0 whenever the program goes from block `from` to block `to`? Then a branch on the way there has asked
fn xl_edge_sure(c: X64, m: Ir, x: int, first: int, target: int) -> bool {
    if is_const(m, x) { return const_of(m, x) != 0 }
    let r = sl_root(m, x)
    mut from = first
    mut to = target
    for i in irange(0, 8) {
        let t = m.blk.last[from]
        if m.ins.op[t] == O_BR() && m.ins.b[t] != m.ins.c[t] {
            let q = m.ins.a[t]
            if m.ins.op[q] == O_ICMP() && is_const(m, m.ins.b[q]) {
                let cond = m.ins.k[q] & 255
                if const_of(m, m.ins.b[q]) == 0 && sl_root(m, m.ins.a[q]) == r && m.ins.ty[m.ins.a[q]] == m.ins.ty[x] {
                    if (cond == C_NE() && m.ins.b[t] == to) || (cond == C_EQ() && m.ins.c[t] == to) { return true }
                }
            }
        }
        if n_preds(c.g, from) != 1 { return false }
        to = from
        from = pred_at(c.g, from, 0)
    }
    return false
}

// Is v below 2^32 as a number without a sign? A phi is if all its values are, provided that it was before: p, q and s are phis taken for granted
fn xl_small(m: Ir, v: int, p: int, q: int, s: int, deep: int) -> bool {
    let r = sl_root(m, v)
    if r == p || r == q || r == s { return true }
    if deep == 0 || m.ins.ty[r] != T_I64() { return false }
    if m.ins.op[r] == O_CONST() { return m.ins.x[r] >= 0 && m.ins.x[r] < (1 << 32) }
    if sl_width(m, r, 3) <= 32 { return true }
    let op = m.ins.op[r]
    if op == O_UREM() || op == O_UDIV() { return xl_small(m, m.ins.a[r], p, q, s, deep - 1) }
    if op == O_SREM() || op == O_SDIV() { return xl_small(m, m.ins.a[r], p, q, s, deep - 1) && xl_small(m, m.ins.b[r], p, q, s, deep - 1) }
    if op != O_PHI() || s >= 0 || m.ins.b[r] > 4 { return false }
    for i in irange(0, m.ins.b[r]) { if !xl_small(m, use_at(m, r, i), r, p, q, deep - 1) { return false } }
    return true
}

// What earlier checks say about the divisor: XF_SURE = it is not 0, 16 = it is not -1
fn xl_divisor(c: X64, m: Ir, y: int) -> int {
    let r = sl_root(m, y)
    mut sure = 0
    mut b = m.ins.blk[c.sel.val]
    mut v = m.ins.pv[c.sel.val]
    mut left = 40
    while left > 0 {
        while v < 0 && left > 0 {
            // The only way into this block is another one: what holds there still holds
            if n_preds(c.g, b) != 1 {
                // The lower half of a number can be 0 when the number is not
                if m.ins.op[r] != O_PHI() || m.ins.blk[r] != b || m.ins.ty[r] != m.ins.ty[y] { return sure }
                for i in irange(0, m.ins.b[r]) { if !xl_edge_sure(c, m, use_at(m, r, i), m.pool.d[m.ins.a[r] + 2 * i], b) { return sure } }
                return bor(sure, XF_SURE())
            }
            let to = b
            b = pred_at(c.g, b, 0)
            if xl_edge_sure(c, m, y, b, to) { sure = bor(sure, XF_SURE()) }
            v = m.blk.last[b]
            left -= 1
        }
        if left == 0 { return sure }
        if m.ins.op[v] == O_CHK() {
            let q = m.ins.a[v]
            if m.ins.op[q] == O_ICMP() && (m.ins.k[q] & 255) == C_NE() && is_const(m, m.ins.b[q]) {
                if sl_root(m, m.ins.a[q]) == r && m.ins.ty[m.ins.a[q]] == m.ins.ty[y] {
                    let k = const_of(m, m.ins.b[q])
                    if k == 0 { sure = bor(sure, XF_SURE()) }
                    if k == 0 - 1 { sure = bor(sure, 16) }
                }
            }
        }
        v = m.ins.pv[v]
        left -= 1
    }
    return sure
}

fn xl_div_regs(mut c: X64, m: Ir, unsigned: bool, wide: int, quot: int, rest: int, x: int, y: int) {
    // Small numbers without a sign divide faster in 32 bits
    let low = wide == 1 && xl_small(m, x, 0 - 1, 0 - 1, 0 - 1, 6) && xl_small(m, y, 0 - 1, 0 - 1, 0 - 1, 6)
    let uns = unsigned || low
    let sf = if low { 0 } else { wide }
    let ty = T_I32() + sf
    let out = c.l.dst.n
    if quot != 0 { move_add(c.l, quot, RAX(), T_I64()) }
    if rest != 0 { move_add(c.l, rest, RDX(), T_I64()) }
    let i = xem(c, 0, xk_of(XK_DEFS()), NONE(), NONE(), NONE(), NONE())
    c.s.x[i] = out
    c.s.y[i] = c.l.dst.n - out
    let sure = xl_divisor(c, m, y)
    let from = move_add(c.l, RAX(), xl_any(c, m, x), ty)
    let free = (sure & XF_SURE()) != 0 && (uns || (sure & 16) != 0)
    if free { xl_arg(c, m, y, 4 + 4 * sf) } else {
        c.ar.mem = 0
        c.ar.reg = xl_reg(c, m, y)
    }
    let e = xl_fix_arg(c, (if uns { XW_DIV() } else { XW_IDIV() }) + (sf << 12), XR_LATE(), from, 1, (1 << RAX()) + (1 << RDX()), 0)
    if !free { c.s.f[e] = c.s.f[e] - XR_MOK() }
    c.s.c[e] = (if uns { XF_UDIV() } else { XF_SDIV() }) + 8 * sf + sure
}

// Quotient and remainder of the same numbers share the division; it is made where the
// upper one of the two stands
fn xl_div(mut c: X64, m: Ir, v: int) {
    if c.v.mate[v] > 0 {
        // The partner stands above and will do the work for both
        c.v.next[c.v.mate[v] - 1] = v + 1
        return
    }
    let op = m.ins.op[v]
    let sf = b2i(m.ins.ty[v] == T_I64())
    let x = m.ins.a[v]
    let y = m.ins.b[v]
    let uns = op == O_UDIV() || op == O_UREM()
    let rem = op == O_SREM() || op == O_UREM()
    let below = c.v.next[v] - 1
    mut quot = if rem { 0 } else { c.v.vr[v] }
    mut rest = if rem { c.v.vr[v] } else { 0 }
    if below >= 0 {
        if rem { quot = c.v.vr[below] } else { rest = c.v.vr[below] }
    }
    if !is_const(m, y) {
        xl_div_regs(c, m, uns, sf, quot, rest, x, y)
        return
    }
    let k = if uns && sf == 0 { zext32(const_of(m, y)) } else { const_of(m, y) }
    if k == 0 {
        // The language defines x / 0 = 0 and x % 0 = x
        if quot != 0 { xem_int(c, quot, 0, 0) }
        if rest != 0 { xem_mov(c, sf, rest, xl_reg(c, m, x)) }
        return
    }
    if quot == 0 {
        let up = log2_of(k)
        if up >= 0 && uns {
            if up == 0 { xem_int(c, rest, 0, 0) } else { xl_and_imm(c, m, rest, sf, x, k - 1) }
            return
        }
        if up > 0 && up < 31 + 32 * sf {
            xl_srem_pow(c, m, rest, sf, x, up)
            return
        }
    }
    let q = if quot != 0 { quot } else { xnew(c) }
    if rest != 0 { xl_rest(c, m, rest, sf, x, k, q) }
    if uns { xl_udiv_imm(c, m, q, sf, x, k) } else { xl_sdiv_imm(c, m, q, sf, x, k) }
}

// ---- the other integer operations ---------------------------------------------------------------------------------
fn xl_cmov(mut c: X64, sf: int, d: int, n: int, x: int) -> int {
    let e = xem(c, 0, XR_DNM() + XR_TIE() + XR_MOK() + XR_FUSE() + xk_of(XK_CMOV()), d, n, x, NONE())
    c.s.y[e] = sf
    return e
}

fn xl_minmax(mut c: X64, m: Ir, d: int, sf: int, op: int, x: int, y: int) {
    let swap = is_const(m, x) && !is_const(m, y)
    let a = if swap { y } else { x }
    let b = if swap { x } else { y }
    let cond = if op == O_SMIN() { C_GT() } else if op == O_SMAX() { C_LT() } else if op == O_UMIN() { C_UGT() } else { C_ULT() }
    let n = xl_reg(c, m, a)
    let e = xl_cmov(c, sf, d, n, xl_reg(c, m, b))
    xc_ints(c, m, cond, T_I32() + sf, a, b)
    c.cm.via = 0
    xc_emit(c, m, 0)
    c.s.c[e] = c.cm.cc
}

// Without an instruction for it: the halves of every byte are looked up in a table, then the bytes change places
fn xl_rbit(mut c: X64, m: Ir, d: int, sf: int, a: int) {
    let nibbles = 0x0F0F0F0F0F0F0F0F
    let g = xnew(c)
    let r = xnew_v(c)
    let lo = xnew_v(c)
    let hi = xnew_v(c)
    let x = xnew_v(c)
    let y = xnew_v(c)
    let z = xnew_v(c)
    let t = xnew_v(c)
    let e = xem(c, 0, XR_DN() + xk_of(XK_BSWAP()), d, g, NONE(), NONE())
    c.s.y[e] = sf
    xem(c, xw_movdr(sf), XR_N() + XR_D() + XR_RMD(), g, r, NONE(), NONE())
    xem(c, xw_int(XI_OR()), XR_DNM(), r, lo, hi, NONE())
    xem(c, xw_int(XI_SHUFB()), XR_DNM(), hi, xl_literal(c, 0x0E060A020C040800, 0x0F070B030D050901), y, NONE())
    xem(c, xw_int(XI_SHUFB()), XR_DNM(), lo, xl_literal(c, 0x0E060A020C040800 << 4, 0x0F070B030D050901 << 4), x, NONE())
    xem(c, xw_int(XI_AND()), XR_DNM(), y, z, xl_literal(c, nibbles, nibbles), NONE())
    let s = xem(c, xw_shift(0x173, 2), XR_DM() + XR_IMM(), z, NONE(), t, NONE())
    c.s.y[s] = 4
    xem(c, xw_int(XI_AND()), XR_DNM(), x, t, xl_literal(c, nibbles, nibbles), NONE())
    xem(c, xw_movd(sf), XR_DM(), t, NONE(), xl_reg(c, m, a), NONE())
}

fn xl_int_one(mut c: X64, m: Ir, d: int, sf: int, op: int, a: int) {
    let bytes = 4 + 4 * sf
    if op == O_NEG() { xem_one(c, XW_NEG() + (sf << 12), XR_FSET(), d, xl_reg(c, m, a)) }
    else if op == O_NOT() { xem_one(c, XW_NOT() + (sf << 12), 0, d, xl_reg(c, m, a)) }
    else if op == O_CLZ() || op == O_CTZ() || op == O_POPCNT() {
        xl_arg(c, m, a, bytes)
        let w = if op == O_CLZ() { XW_LZCNT() } else if op == O_CTZ() { XW_TZCNT() } else { XW_POPCNT() }
        xem_arg(c, w + (sf << 12) + XP_D(), XR_D() + XR_FSET(), d, NONE(), NONE())
    }
    else if op == O_BSWAP() {
        if xl_load_of(c, m, a, bytes) >= 0 {
            xl_arg(c, m, a, bytes)
            xem_mem(c, XW_MOVBE() + (sf << 12) + XP_D(), XR_D(), d, NONE(), NONE())
            return
        }
        let e = xem(c, 0, XR_DN() + xk_of(XK_BSWAP()), d, xl_reg(c, m, a), NONE(), NONE())
        c.s.y[e] = sf
    }
    else if op == O_RBIT() { xl_rbit(c, m, d, sf, a) }
    else if op == O_ABS() {
        let t = xnew(c)
        let n = xl_reg(c, m, a)
        let e = xl_cmov(c, sf, d, t, n)
        c.s.c[e] = XC_S()
        xem_one(c, XW_NEG() + (sf << 12), XR_FSET(), t, n)
    }
    else if op == O_SEXT() || op == O_ZEXT() { xl_extend(c, m, d, 1, a, 4, b2i(op == O_SEXT())) }
    else { xl_extend(c, m, d, sf, a, 1 + ((op - O_SEXT8()) & 1), b2i(op <= O_SEXT16())) }
}

fn xl_integer(mut c: X64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let sf = b2i(m.ins.ty[v] == T_I64())
    if op == O_ADD() { xl_add(c, m, d, sf, a, b) }
    else if op == O_SUB() { xl_sub(c, m, d, sf, a, b) }
    else if op == O_MUL() { xl_mul(c, m, d, sf, a, b) }
    else if op <= O_XOR() { xl_logic(c, m, d, sf, op - O_AND(), a, b) }
    else if op <= O_ROR() { xl_shift(c, m, d, sf, op, a, b) }
    else if op <= O_UMULH() { xl_mulh(c, m, d, sf, b2i(op == O_UMULH()), a, b) }
    else if op <= O_UMAX() { xl_minmax(c, m, d, sf, op, a, b) }
    else { xl_int_one(c, m, d, sf, op, a) }
}

// ---- checked arithmetic ---------------------------------------------------------------------------------------------
fn xl_checked(mut c: X64, m: Ir, v: int, want: int) {
    let op = m.ins.op[v]
    let sf = b2i(m.ins.ty[v] == T_I64())
    let q = xchk_new(c, m.ins.x[v])
    let form = if sf == 1 { L_X() } else { L_W() }
    let sub = b2i(op == O_SSUBT() || op == O_USUBT())
    let mul = op == O_SMULT() || op == O_UMULT()
    let swap = sub == 0 && is_const(m, m.ins.a[v]) && !is_const(m, m.ins.b[v])
    let a = if swap { m.ins.b[v] } else { m.ins.a[v] }
    let b = if swap { m.ins.a[v] } else { m.ins.b[v] }
    let cc = if op == O_UADDT() || op == O_USUBT() { XC_B() } else { XC_O() }
    c.q.lform.d[q] = form
    c.q.rform.d[q] = form
    if op == O_UMULT() {
        xl_checked_umul(c, m, want, sf, a, b, q)
        return
    }
    let f = XR_FSET() + xk_of(XK_CHK())
    let d = if want == 0 { xnew(c) } else { want }
    mut e = 0
    mut right = 2
    if sub == 1 && is_const(m, a) && !is_const(m, b) && const_of(m, a) == 0 {
        // The negative of a number
        e = xem_one(c, XW_NEG() + (sf << 12), f, d, xl_reg(c, m, b))
        c.s.c[e] = cc
        c.s.q[e] = q
        c.q.lside.d[q] = 3
        c.q.lform.d[q] = L_CONST()
        c.q.rside.d[q] = 1
        c.q.undo.d[q] = 4
        return
    }
    let k = if is_const(m, b) { const_of(m, b) } else { 0 }
    if is_const(m, b) && xe_fits(k) {
        right = 3
        if mul {
            xl_arg(c, m, a, 4 + 4 * sf)
            e = xem_arg(c, xw_imul_imm(sf, k), f + XR_D() + XR_IMM(), d, NONE(), NONE())
        } else if want == 0 && sub == 1 {
            xl_arg(c, m, a, 4 + 4 * sf)
            e = xem_arg(c, xw_alu_imm(XA_CMP(), sf, k), f + XR_IMM(), NONE(), NONE(), NONE())
        } else { e = xem(c, xw_alu_imm(if sub == 1 { XA_SUB() } else { XA_ADD() }, sf, k), f + XR_DN() + XR_TIE() + XR_RMD() + XR_IMM(), d, xl_reg(c, m, a), NONE(), NONE()) }
        c.s.y[e] = k
        c.q.rform.d[q] = L_CONST()
        c.q.rval.d[q] = k
        c.q.lside.d[q] = if mul || (want == 0 && sub == 1) { 2 } else { 1 }
    } else {
        let bytes = 4 + 4 * sf
        let turn = sub == 0 && xl_load_of(c, m, b, bytes) < 0 && xl_load_of(c, m, a, bytes) >= 0
        let n = xl_reg(c, m, if turn { b } else { a })
        xl_arg(c, m, if turn { a } else { b }, bytes)
        if want == 0 && sub == 1 { e = xem_arg(c, xw_alu(XA_CMP(), sf) + XP_N(), f + XR_N(), NONE(), n, NONE()) }
        else {
            let w = if mul { XW_IMUL() + (sf << 12) } else { xw_alu(if sub == 1 { XA_SUB() } else { XA_ADD() }, sf) }
            e = xem_arg(c, w + XP_D(), f + XR_DN() + XR_TIE() + (if sub == 1 { XR_LATE() } else { XR_SWAP() }), d, n, NONE())
        }
        c.q.lside.d[q] = if turn { 2 } else { 1 }
        if turn { right = 1 }
    }
    c.q.rside.d[q] = right
    if swap {
        c.q.rside.d[q] = c.q.lside.d[q]
        c.q.lside.d[q] = right
        let g = c.q.rform.d[q]
        c.q.rform.d[q] = c.q.lform.d[q]
        c.q.lform.d[q] = g
        c.q.lval.d[q] = k
    }
    c.s.c[e] = cc
    c.s.q[e] = q
    c.q.undo.d[q] = if mul { 3 } else { 1 + sub }
}

// The only product that tells whether an unsigned number is too large has both operands in fixed registers
fn xl_checked_umul(mut c: X64, m: Ir, want: int, sf: int, a: int, b: int, q: int) {
    let e = xem(c, 0, XR_FUSE() + xk_of(XK_CHK()), NONE(), NONE(), NONE(), NONE())
    c.s.c[e] = XC_O()
    c.s.q[e] = q
    if want != 0 { xl_from(c, want, RAX(), T_I64()) }
    let from = move_add(c.l, RAX(), xl_any(c, m, if is_const(m, b) { b } else { a }), T_I32() + sf)
    xl_arg(c, m, if is_const(m, b) { a } else { b }, 4 + 4 * sf)
    xl_fix_arg(c, XW_MUL() + (sf << 12), 0, from, 1, (1 << RAX()) + (1 << RDX()), 0)
}

// ---- booleans and choices ---------------------------------------------------------------------------------------------
fn xl_bool(mut c: X64, m: Ir, v: int, d: int) {
    xc_load(c, m, v)
    if c.cm.fp == 0 && c.cm.konst == 1 && c.cm.imm == 0 && c.cm.cc == XC_L() {
        // The sign bit alone is a shift
        xem_shift(c, XS_SHR(), c.cm.sf, d, xl_reg(c, m, c.cm.a), 31 + 32 * c.cm.sf)
        return
    }
    if c.cm.cc >= XC_EQF() {
        // Two flags would have to be asked
        let g = xnew(c)
        let t = xnew_f(c)
        let sf = c.cm.sf
        let code = if c.cm.cc == XC_EQF() { 0 } else { 4 }
        xem_twoi(c, xw_alu_imm(XA_AND(), 0, 1), d, g, 1)
        xem(c, xw_movdr(0), XR_D() + XR_N() + XR_RMD(), g, t, NONE(), NONE())
        let n = xl_reg(c, m, c.cm.a)
        xl_arg(c, m, c.cm.b, 4 + 4 * sf)
        let e = xem_arg(c, xw_cmpf(sf), XR_DN() + XR_IMM(), t, n, NONE())
        c.s.y[e] = code
        return
    }
    xl_cond(c, m, v)
    let e = xem(c, 0, XR_D() + XR_FUSE() + xk_of(XK_SET()), d, NONE(), NONE(), NONE())
    xl_cond_emit(c, m, v, e, 0)
}

// d = cond ? x : y for one comparison
fn xl_choose(mut c: X64, m: Ir, d: int, ty: int, cond: int, neg: int, x: int, y: int) {
    let r = cond_root(m, cond)
    let sf = b2i(ty == T_I64())
    // The comparison is made above the choice: nothing it needs may be folded into the choice only
    xl_cond(c, m, r)
    let e = xem(c, 0, XR_DNM() + XR_TIE() + XR_MOK() + XR_FUSE() + xk_of(XK_CMOV()), d, y, x, NONE())
    c.s.y[e] = if ty <= T_I64() { sf } else { ty - T_F32() + 2 }
    xl_cond_emit(c, m, r, e, neg)
    if c.s.c[e] >= XC_EQF() {
        // Taken when either of two flags is set: "not equal" is of this kind, "equal" is its opposite
        if c.s.c[e] == XC_EQF() {
            c.s.n[e] = x
            c.s.m[e] = y
            c.s.c[e] = XC_NEF()
        }
        c.s.f[e] = c.s.f[e] + XR_LATE()
    }
}

fn xl_select(mut c: X64, m: Ir, v: int, d: int) {
    let cond = m.ins.a[v]
    let ty = m.ins.ty[v]
    let x = xl_reg(c, m, m.ins.b[v])
    let y = xl_reg(c, m, m.ins.c[v])
    let all = xc_parts(c, m, cond)
    if all < 0 {
        xl_choose(c, m, d, ty, cond, 0, x, y)
        return
    }
    // One choice for every part: any that fails, or any that holds, decides
    mut to = d
    mut i = c.near.n - 2
    let first = if all == 1 { x } else { y }
    let other = if all == 1 { y } else { x }
    while i >= 0 {
        let from = if i == 0 { first } else { vreg_new(c.t, kind_of_type(ty)) }
        let part = c.near.d[i]
        let neg = c.near.d[i + 1]
        xl_choose(c, m, to, ty, part, if all == 1 { 1 - neg } else { neg }, other, from)
        to = from
        i -= 2
    }
}
