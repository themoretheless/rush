// Integer arithmetic, checked arithmetic, booleans and choices in ARM64 instructions.
// Groups are appended in reverse order, see a64sel.r

// ---- integers ------------------------------------------------------------------------------------------------------------
fn sl_add_imm(mut c: A64, m: Ir, d: int, sf: int, a: int, value: int) {
    let k = if sf == 0 { sext32(value) } else { value }
    if k == 0 { em_mov(c, sf, d, sl_reg(c, m, a)) }
    else if addi_fits(k) { em_dn(c, enc_addi(0, sf, k), d, sl_reg(c, m, a)) }
    else if addi_fits(0 - k) { em_dn(c, enc_addi(2, sf, 0 - k), d, sl_reg(c, m, a)) }
    else if c.sel.home == c.sel.cur && k > 0 - 0x1000000 && k < 0x1000000 {
        let size = if k < 0 { 0 - k } else { k }
        let op = if k < 0 { 2 } else { 0 }
        let t = new_x(c)
        em_dn(c, enc_addi(op, sf, size & 4095), d, t)
        em_dn(c, enc_addi(op, sf, size - (size & 4095)), t, sl_reg(c, m, a))
    } else {
        let t = sl_const(c, KC_INT(), k, sf, 0, c.sel.home)
        em_dnm(c, enc_addr(0, sf, 0, 0), d, sl_reg(c, m, a), t)
    }
}

// How many shifts and additions do the work of a multiplication by k, 3 = too many
fn mul_steps(k: int) -> int {
    if k == 0 { return 0 }
    let a = if k < 0 { 0 - k } else { k }
    let up = ctz64(a)
    let odd = lsr64(a, up)
    if odd == 1 { return 1 }
    let plus = log2_of(odd - 1) > 0
    let minus = log2_of(odd + 1) > 0
    if !plus && !minus { return 3 }
    if (k > 0 && plus) || (k < 0 && minus) { return if up == 0 { 1 } else { 2 } }
    return if up == 0 { 2 } else { 3 }
}

// Is the multiplication by k better done with shifts and additions? They take as long as mul and need no
// register for k, but two of them in a loop are one instruction more
fn mul_simple(c: A64, k: int) -> bool {
    let n = mul_steps(k)
    return n < 2 || (n == 2 && c.sel.home == c.sel.cur)
}

// a + x * y or a - x * y in one instruction
fn sl_madd(mut c: A64, m: Ir, d: int, sf: int, sub: int, a: int, r: int) -> bool {
    if m.ins.op[r] != O_MUL() { return false }
    if sf == 1 && m.ins.ty[r] != T_I64() { return false }
    let x = m.ins.a[r]
    let y = m.ins.b[r]
    if is_const(m, y) {
        // One shift can be part of the addition; more than that is not better than madd
        let k = const_of(m, y)
        if k == 0 || log2_of(if k < 0 { 0 - k } else { k }) >= 0 || (mul_steps(k) == 1 && c.sel.home == c.sel.cur) { return false }
    }
    let ox = m.ins.op[x]
    if sf == 1 && (ox == O_SEXT() || ox == O_ZEXT()) && m.ins.op[y] == ox {
        em_dnma(c, enc_maddl(sub, b2i(ox == O_ZEXT())), d, sl_reg(c, m, m.ins.a[x]), sl_reg(c, m, m.ins.a[y]), sl_regz(c, m, a))
        return true
    }
    em_dnma(c, enc_madd(sub, sf), d, sl_reg(c, m, x), sl_reg(c, m, y), sl_regz(c, m, a))
    return true
}

// a + 1 or a - 1 if a comparison holds. If the carry flag tells it, a sum in front can take it along
fn sl_cinc(mut c: A64, m: Ir, d: int, sf: int, sub: int, a: int, r: int) -> bool {
    mut v = r
    if m.ins.op[v] == O_ZEXT() {
        v = sl_look(c, m, m.ins.a[v])
        if v < 0 { return false }
    }
    if m.ins.op[v] != O_ICMP() && m.ins.op[v] != O_FCMP() { return false }
    let cc = sl_cond(c, m, v)
    if cc == (if sub == 1 { CC_LO() } else { CC_HS() }) {
        let s = sl_look(c, m, a)
        mut x = a
        mut y = 0 - 1
        if s >= 0 {
            if m.ins.op[s] == O_ADD() + sub && m.ins.ty[s] == T_I32() + sf && !is_const(m, m.ins.b[s]) {
                x = m.ins.a[s]
                y = m.ins.b[s]
            }
        }
        if sub == 1 || y >= 0 {
            em(c, enc_adc(sub, sf) + (if y < 0 { 31 << 16 } else { 0 }), (if y < 0 { RO_DN() } else { RO_DNM() }) + RO_FUSE(), d, sl_regz(c, m, x), if y < 0 { NONE() } else { sl_regz(c, m, y) }, NONE())
            sl_cond_emit(c, m, v)
            return true
        }
    }
    if sub == 1 { return false }
    let n = sl_reg(c, m, a)
    em(c, enc_csel(1, sf, cc ^ 1), RO_DNM() + RO_FUSE(), d, n, n, NONE())
    sl_cond_emit(c, m, v)
    return true
}

fn sl_add(mut c: A64, m: Ir, d: int, sf: int, sub: int, a: int, b: int) {
    if is_const(m, b) {
        let k = const_of(m, b)
        // A number too large for the instruction has a register of its own: then a product takes the sum along
        if sub == 0 && (k > 16777215 || k < 0 - 16777215) {
            let rm = sl_look(c, m, a)
            if rm >= 0 { if sl_madd(c, m, d, sf, 0, b, rm) { return } }
        }
        sl_add_imm(c, m, d, sf, a, if sub == 1 { 0 - k } else { k })
        return
    }
    if sub == 0 && is_const(m, a) {
        sl_add_imm(c, m, d, sf, b, const_of(m, a))
        return
    }
    let rb = sl_look(c, m, b)
    if rb >= 0 {
        if sl_madd(c, m, d, sf, sub, a, rb) { return }
        if m.ins.op[rb] == O_NEG() && m.ins.ty[rb] == T_I32() + sf {
            sl_add(c, m, d, sf, 1 - sub, a, m.ins.a[rb])
            return
        }
        if sl_cinc(c, m, d, sf, sub, a, rb) { return }
    }
    if sub == 0 {
        let ra = sl_look(c, m, a)
        if ra >= 0 {
            if sl_madd(c, m, d, sf, 0, b, ra) { return }
            if m.ins.op[ra] == O_NEG() && m.ins.ty[ra] == T_I32() + sf {
                sl_add(c, m, d, sf, 1, b, m.ins.a[ra])
                return
            }
            if sl_cinc(c, m, d, sf, 0, b, ra) { return }
        }
        if sl_insert(c, m, d, sf, a, b) { return }
        if sl_insert(c, m, d, sf, b, a) { return }
    }
    sl_fold(c, m, b, sf, true)
    mut n = a
    if c.fo.form == 0 && sub == 0 {
        sl_fold(c, m, a, sf, true)
        n = b
    }
    let w = fold_add(c, sub * 2, sf)
    let rm = sl_reg(c, m, c.fo.val)
    // Zero minus something is only possible where 31 is not the stack pointer
    let rn = if c.fo.form == 2 { sl_reg(c, m, n) } else { sl_regz(c, m, n) }
    em_dnm(c, w, d, rn, rm)
}

// d = the bits lsb.. of x, `width` of them, moved to `to`; the rest is zero or copies of the sign
fn em_field(mut c: A64, m: Ir, d: int, sign: int, sf: int, x: int, lsb: int, width: int) {
    em_dn(c, enc_bfm(if sign == 1 { 0 } else { 2 }, sf, lsb, lsb + width - 1), d, sl_reg(c, m, x))
}
fn em_field_up(mut c: A64, m: Ir, d: int, sign: int, sf: int, x: int, to: int, width: int) {
    em_dn(c, enc_bfm(if sign == 1 { 0 } else { 2 }, sf, (0 - to) & (31 + 32 * sf), width - 1), d, sl_reg(c, m, x))
}

// Is v a field: ((source >> lsb) & ones of this width) << to, that nobody else needs? Then c.fo tells it
fn sl_field_of(mut c: A64, m: Ir, v: int, sf: int) -> bool {
    let bits = 32 + 32 * sf
    let ty = T_I32() + sf
    let r = sl_look(c, m, v)
    if r < 0 { return false }
    if m.ins.ty[r] != ty { return false }
    let op = m.ins.op[r]
    let up = shift_of(m, r, O_SHL(), ty)
    let down = shift_of(m, r, O_SHR(), ty)
    c.fo.src = m.ins.a[r]
    c.fo.lsb = max2(down, 0)
    c.fo.to = max2(up, 0)
    c.fo.width = bits - max2(up, max2(down, 0))
    if down > 0 { return true }
    if up <= 0 && op != O_AND() && op != O_ZEXT8() && op != O_ZEXT16() { return false }
    mut mask = 0 - 1
    if op == O_AND() {
        if !is_const(m, m.ins.b[r]) { return false }
        mask = const_of(m, m.ins.b[r])
    } else if op == O_ZEXT8() { mask = 255 } else if op == O_ZEXT16() { mask = 65535 }
    // One more step inside: a mask below a shift, or a shift below a mask
    let s = sl_look(c, m, c.fo.src)
    mut in_up = 0
    if s >= 0 {
        if m.ins.ty[s] == ty {
            if up > 0 {
                if m.ins.op[s] == O_AND() && is_const(m, m.ins.b[s]) { mask = const_of(m, m.ins.b[s]) }
                else if m.ins.op[s] == O_ZEXT8() { mask = 255 }
                else if m.ins.op[s] == O_ZEXT16() { mask = 65535 }
                if mask < 0 || (mask & (mask + 1)) != 0 { mask = 0 - 1 }
                if mask > 0 { c.fo.src = m.ins.a[s] }
            } else {
                in_up = max2(shift_of(m, s, O_SHL(), ty), 0)
                c.fo.lsb = max2(shift_of(m, s, O_SHR(), ty), 0)
            }
        }
    }
    if sf == 0 { mask = zext32(mask) }
    if mask == 0 { return false }
    if up > 0 {
        c.fo.width = min2(64 - clz64(mask), bits - up)
        return true
    }
    let low = ctz64(mask)
    let run = lsr64(mask, low)
    if (run & (run + 1)) != 0 || low != in_up { return false }
    if in_up > 0 || c.fo.lsb > 0 { c.fo.src = m.ins.a[s] }
    c.fo.to = low
    c.fo.width = min2(64 - clz64(run), bits - c.fo.lsb)
    return true
}

// x | y in one instruction, where y is a field that lands on zeros of x (or on bits x has just lost)
fn sl_insert(mut c: A64, m: Ir, d: int, sf: int, x: int, y: int) -> bool {
    if !sl_field_of(c, m, y, sf) { return false }
    let bits = 32 + 32 * sf
    let to = c.fo.to
    let lsb = c.fo.lsb
    let width = c.fo.width
    if (to > 0 && lsb > 0) || width == bits { return false }
    let hole = ((1 << width) - 1) << to
    mut base = x
    let r = sl_look(c, m, x)
    if r >= 0 {
        if m.ins.op[r] == O_AND() && m.ins.ty[r] == T_I32() + sf && is_const(m, m.ins.b[r]) {
            let gone = const_of(m, m.ins.b[r]) ^ (0 - 1)
            if (if sf == 0 { zext32(gone) } else { gone }) == hole { base = m.ins.a[r] }
        }
    }
    if base == x {
        // A shifted operand does it as well when nothing has to be masked
        if width == bits - to - lsb { return false }
        if sl_width(m, x, 3) > to && sl_zeros(m, x, 3) < to + width { return false }
    }
    let src = c.fo.src
    let w = if to > 0 { enc_bfm(1, sf, bits - to, width - 1) } else { enc_bfm(1, sf, lsb, lsb + width - 1) }
    em(c, w, RO_DN() + RO_DR(), d, sl_reg(c, m, src), NONE(), NONE())
    em_copy(c, d, sl_reg(c, m, base))
    return true
}

fn sl_and_imm(mut c: A64, m: Ir, d: int, sf: int, a: int, mask: int) {
    let bits = 32 + 32 * sf
    let k = if sf == 0 { zext32(mask) } else { mask }
    let low = ctz64(k)
    let run = lsr64(k, low)
    let width = 64 - clz64(run)
    let solid = k != 0 && (run & (run + 1)) == 0
    let r = sl_look(c, m, a)
    if solid && r >= 0 {
        let op = m.ins.op[r]
        let rbits = if m.ins.ty[r] == T_I64() { 64 } else { 32 }
        if op >= O_SHL() && op <= O_SAR() && is_const(m, m.ins.b[r]) {
            let s = const_of(m, m.ins.b[r]) & (rbits - 1)
            if low == 0 && op != O_SHL() && (op == O_SHR() || s + width <= rbits) && (rbits == bits || s + width <= rbits) && rbits >= bits {
                em_field(c, m, d, 0, b2i(rbits == 64), m.ins.a[r], s, min2(width, rbits - s))
                return
            }
            if low == s && op == O_SHL() && s > 0 && s + width <= bits {
                em_field_up(c, m, d, 0, sf, m.ins.a[r], s, width)
                return
            }
        }
    }
    if k == 0xFFFFFFFF && sf == 1 {
        em_movw(c, d, sl_reg(c, m, a))
        return
    }
    let code = logic_code(k, sf)
    if code >= 0 { em_dn(c, enc_logi(0, sf, code), d, sl_reg(c, m, a)) }
    else { em_dnm(c, enc_logr(0, 0, sf, 0, 0), d, sl_reg(c, m, a), sl_const(c, KC_INT(), if sf == 0 { sext32(k) } else { k }, sf, 0, c.sel.home)) }
}

// Is v the operation op with a constant count? The count, or -1
fn shift_of(m: Ir, v: int, op: int, ty: int) -> int {
    if v < 0 { return 0 - 1 }
    if m.ins.op[v] != op || m.ins.ty[v] != ty { return 0 - 1 }
    if !is_const(m, m.ins.b[v]) { return 0 - 1 }
    return const_of(m, m.ins.b[v]) & (if ty == T_I64() { 63 } else { 31 })
}

// (x << k) | (y >> (width - k)) is one extr
fn sl_extr(mut c: A64, m: Ir, d: int, sf: int, a: int, b: int) -> bool {
    let ty = T_I32() + sf
    let ra = sl_look(c, m, a)
    let rb = sl_look(c, m, b)
    let up = shift_of(m, ra, O_SHL(), ty)
    let down = shift_of(m, rb, O_SHR(), ty)
    if up <= 0 || down <= 0 || up + down != 32 + 32 * sf { return false }
    em_dnm(c, enc_extr(sf, down), d, sl_reg(c, m, m.ins.a[ra]), sl_reg(c, m, m.ins.a[rb]))
    return true
}

// op: 0 = and, 1 = or, 2 = xor
fn sl_logic(mut c: A64, m: Ir, d: int, sf: int, op: int, x: int, y: int) {
    let swap = is_const(m, x) && !is_const(m, y)
    let a = if swap { y } else { x }
    let b = if swap { x } else { y }
    if is_const(m, b) {
        let k = const_of(m, b)
        if op == 0 {
            sl_and_imm(c, m, d, sf, a, k)
            return
        }
        if k == 0 {
            em_mov(c, sf, d, sl_reg(c, m, a))
            return
        }
        if op == 2 && k == 0 - 1 {
            sl_not(c, m, d, sf, a)
            return
        }
        let code = logic_code(k, sf)
        if code >= 0 {
            em_dn(c, enc_logi(op, sf, code), d, sl_reg(c, m, a))
            return
        }
    } else if op > 0 {
        if sl_extr(c, m, d, sf, a, b) { return }
        if sl_extr(c, m, d, sf, b, a) { return }
        if op == 1 {
            if sl_insert(c, m, d, sf, a, b) { return }
            if sl_insert(c, m, d, sf, b, a) { return }
        }
    }
    let ty = T_I32() + sf
    // An inverted operand costs nothing
    mut p = a
    mut q = b
    mut inv = 0
    let rb = sl_look(c, m, b)
    let ra = sl_look(c, m, a)
    if rb >= 0 && sl_is_not(m, rb, ty) {
        q = m.ins.a[rb]
        inv = 1
    } else if ra >= 0 && sl_is_not(m, ra, ty) {
        p = b
        q = m.ins.a[ra]
        inv = 1
    }
    sl_fold(c, m, q, sf, false)
    if c.fo.form == 0 && inv == 0 {
        sl_fold(c, m, p, sf, false)
        p = q
    }
    let w = enc_logr(op, inv, sf, c.fo.how, c.fo.count)
    em_dnm(c, w, d, sl_reg(c, m, p), sl_reg(c, m, c.fo.val))
}

fn sl_is_not(m: Ir, r: int, ty: int) -> bool {
    if m.ins.ty[r] != ty { return false }
    if m.ins.op[r] == O_NOT() { return true }
    if m.ins.op[r] != O_XOR() || !is_const(m, m.ins.b[r]) { return false }
    return const_of(m, m.ins.b[r]) == 0 - 1
}

fn sl_not(mut c: A64, m: Ir, d: int, sf: int, a: int) {
    sl_fold(c, m, a, sf, false)
    em_dm(c, enc_logr(1, 1, sf, c.fo.how, c.fo.count) + (31 << 5), d, sl_reg(c, m, c.fo.val))
}

fn sl_shift(mut c: A64, m: Ir, d: int, sf: int, op: int, a: int, b: int) {
    let bits = 32 + 32 * sf
    let ty = T_I32() + sf
    if !is_const(m, b) {
        // The machine looks at the low bits of the count only, as the language does
        mut n = b
        while true {
            let r = sl_look(c, m, n)
            if r < 0 { break }
            let o = m.ins.op[r]
            if o == O_ZEXT() || o == O_SEXT() || o == O_ZEXT8() { n = m.ins.a[r] }
            else if o == O_AND() && is_const(m, m.ins.b[r]) && (const_of(m, m.ins.b[r]) & (bits - 1)) == bits - 1 { n = m.ins.a[r] }
            else { break }
        }
        let w = if op == O_SHL() { 8 } else if op == O_SHR() { 9 } else if op == O_SAR() { 10 } else { 11 }
        em_dnm(c, enc_two(w, sf), d, sl_reg(c, m, a), sl_reg(c, m, n))
        return
    }
    let k = const_of(m, b) & (bits - 1)
    if k == 0 {
        em_mov(c, sf, d, sl_reg(c, m, a))
        return
    }
    if op == O_ROR() {
        let n = sl_reg(c, m, a)
        em_dnm(c, enc_extr(sf, k), d, n, n)
        return
    }
    let r = sl_look(c, m, a)
    let left = shift_of(m, r, O_SHL(), ty)
    if op == O_SHL() {
        if r >= 0 {
            let o = m.ins.op[r]
            if sf == 1 && (o == O_SEXT() || o == O_ZEXT()) {
                em_field_up(c, m, d, b2i(o == O_SEXT()), 1, m.ins.a[r], k, min2(32, 64 - k))
                return
            }
            if o >= O_SEXT8() && o <= O_ZEXT16() && m.ins.ty[r] == ty {
                let w = if ((o - O_SEXT8()) & 1) == 0 { 8 } else { 16 }
                em_field_up(c, m, d, b2i(o <= O_SEXT16()), sf, m.ins.a[r], k, min2(w, bits - k))
                return
            }
            if o == O_AND() && m.ins.ty[r] == ty && is_const(m, m.ins.b[r]) {
                let mask = const_of(m, m.ins.b[r])
                if mask > 0 && (mask & (mask + 1)) == 0 {
                    em_field_up(c, m, d, 0, sf, m.ins.a[r], k, min2(64 - clz64(mask), bits - k))
                    return
                }
            }
        }
        em_dn(c, enc_lsli(sf, k), d, sl_reg(c, m, a))
        return
    }
    let sign = b2i(op == O_SAR())
    if left >= 0 {
        // Up and down again: a field, copied out or copied further up
        if left <= k { em_field(c, m, d, sign, sf, m.ins.a[r], k - left, bits - k) }
        else { em_field_up(c, m, d, sign, sf, m.ins.a[r], left - k, bits - left) }
        return
    }
    if sign == 0 && r >= 0 {
        if m.ins.op[r] == O_AND() && m.ins.ty[r] == ty && is_const(m, m.ins.b[r]) {
            let mask = lsr64(if sf == 0 { zext32(const_of(m, m.ins.b[r])) } else { const_of(m, m.ins.b[r]) }, k)
            if mask != 0 && (mask & (mask + 1)) == 0 {
                em_field(c, m, d, 0, sf, m.ins.a[r], k, 64 - clz64(mask))
                return
            }
        }
    }
    em_dn(c, enc_shri(if sign == 1 { 0 } else { 2 }, sf, k), d, sl_reg(c, m, a))
}

// ---- multiplication and division --------------------------------------------------------------------------------------------
fn sl_mul_imm(mut c: A64, m: Ir, d: int, sf: int, a: int, value: int) -> bool {
    let k = if sf == 0 { sext32(value) } else { value }
    if k == 0 || !mul_simple(c, k) { return false }
    let size = if k < 0 { 0 - k } else { k }
    let up = ctz64(size)
    let odd = lsr64(size, up)
    if odd == 1 {
        if k < 0 { em_dm(c, enc_addr(2, sf, 0, up) + (31 << 5), d, sl_reg(c, m, a)) }
        else if up == 0 { em_mov(c, sf, d, sl_reg(c, m, a)) }
        else { em_dn(c, enc_lsli(sf, up), d, sl_reg(c, m, a)) }
        return true
    }
    let plus = log2_of(odd - 1)
    let minus = log2_of(odd + 1)
    let n = sl_reg(c, m, a)
    // Two instructions at most; anything longer is slower than the multiplication
    if k > 0 && plus > 0 {
        let t = if up > 0 { new_x(c) } else { d }
        if up > 0 { em_dn(c, enc_lsli(sf, up), d, t) }
        em_dnm(c, enc_addr(0, sf, 0, plus), t, n, n)
        return true
    }
    if k < 0 && minus > 0 {
        let t = if up > 0 { new_x(c) } else { d }
        if up > 0 { em_dn(c, enc_lsli(sf, up), d, t) }
        em_dnm(c, enc_addr(2, sf, 0, minus), t, n, n)
        return true
    }
    if up > 0 { return false }
    let t = new_x(c)
    if k > 0 {
        em_dnm(c, enc_addr(2, sf, 0, 0), d, t, n)
        em_dn(c, enc_lsli(sf, minus), t, n)
    } else {
        em_dm(c, enc_addr(2, sf, 0, 0) + (31 << 5), d, t)
        em_dnm(c, enc_addr(0, sf, 0, plus), t, n, n)
    }
    return true
}

fn sl_mul(mut c: A64, m: Ir, d: int, sf: int, x: int, y: int, neg: int) {
    let a = if is_const(m, x) { y } else { x }
    let b = if is_const(m, x) { x } else { y }
    if is_const(m, b) {
        let k = const_of(m, b)
        if sl_mul_imm(c, m, d, sf, a, if neg == 1 { 0 - k } else { k }) { return }
    }
    let oa = m.ins.op[a]
    if sf == 1 && (oa == O_SEXT() || oa == O_ZEXT()) {
        let uns = b2i(oa == O_ZEXT())
        let w = enc_maddl(neg, uns) + (31 << 10)
        if m.ins.op[b] == oa {
            em_dnm(c, w, d, sl_reg(c, m, m.ins.a[a]), sl_reg(c, m, m.ins.a[b]))
            return
        }
        if is_const(m, b) {
            let k = const_of(m, b)
            if k == (if uns == 1 { zext32(k) } else { sext32(k) }) {
                em_dnm(c, w, d, sl_reg(c, m, m.ins.a[a]), sl_const(c, KC_INT(), sext32(k), 0, 0, c.sel.home))
                return
            }
        }
    }
    em_dnm(c, enc_madd(neg, sf) + (31 << 10), d, sl_reg(c, m, a), sl_reg(c, m, b))
}

// Unsigned division of 64 bit numbers
fn udiv(a: int, b: int) -> int {
    if b < 0 { return b2i(!ult(a, b)) }
    if a >= 0 { return a / b }
    let q = (lsr64(a, 1) / b) << 1
    return if ult(a - q * b, b) { q } else { q + 1 }
}

// Magic number for unsigned division of `bits` wide numbers by k (Hacker's Delight 10-9);
// c.mg.mul, c.mg.shift, c.mg.more = 1 when the number has one bit too many
fn magic_u(mut c: A64, k: int, bits: int) {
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
fn magic_s(mut c: A64, k: int, bits: int) {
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

fn sl_udiv_imm(mut c: A64, m: Ir, d: int, sf: int, a: int, k: int) {
    let up = log2_of(k)
    let bits = 32 + 32 * sf
    if up == 0 {
        em_mov(c, sf, d, sl_reg(c, m, a))
        return
    }
    if up > 0 {
        em_dn(c, enc_shri(2, sf, up), d, sl_reg(c, m, a))
        return
    }
    magic_u(c, k, bits)
    let mul = c.mg.mul
    let shift = c.mg.shift
    if sf == 0 {
        let clean = sl_zero_top(m, sl_root(m, a), 3) && m.ins.ty[sl_root(m, a)] == T_I32()
        if c.mg.more == 0 && !(clean && c.sel.home != c.sel.cur) {
            let t = new_x(c)
            em_dn(c, enc_shri(2, 1, 32 + shift), d, t)
            em_dnm(c, enc_maddl(0, 1) + (31 << 10), t, sl_reg(c, m, a), sl_const(c, KC_INT(), sext32(mul), 0, 0, c.sel.home))
            return
        }
        // 2^64 / k rounded up is exact enough for 32 bit numbers
        let t = if clean { sl_reg(c, m, a) } else { new_x(c) }
        em_dnm(c, enc_mulh(1), d, t, sl_const(c, KC_INT(), udiv(0 - 1, k) + 1, 1, 0, c.sel.home))
        if !clean { em_movw(c, t, sl_reg(c, m, a)) }
        return
    }
    if c.mg.more == 0 {
        let t = if shift > 0 { new_x(c) } else { d }
        if shift > 0 { em_dn(c, enc_shri(2, 1, shift), d, t) }
        em_dnm(c, enc_mulh(1), t, sl_reg(c, m, a), sl_const(c, KC_INT(), mul, 1, 0, c.sel.home))
        return
    }
    let even = ctz64(k)
    if even > 0 {
        // Shifted first, the number is short enough for a magic number that fits
        let odd = lsr64(k, even)
        magic_u63(c, odd, 64 - even)
        let s = c.mg.shift
        let t = new_x(c)
        let h = if s > 0 { new_x(c) } else { d }
        if s > 0 { em_dn(c, enc_shri(2, 1, s), d, h) }
        em_dnm(c, enc_mulh(1), h, t, sl_const(c, KC_INT(), c.mg.mul, 1, 0, c.sel.home))
        em_dn(c, enc_shri(2, 1, even), t, sl_reg(c, m, a))
        return
    }
    let h = new_x(c)
    let t = new_x(c)
    let u = new_x(c)
    em_dn(c, enc_shri(2, 1, shift - 1), d, u)
    em_dnm(c, enc_addr(0, 1, 1, 1), u, h, t)
    em_dnm(c, enc_addr(2, 1, 0, 0), t, sl_reg(c, m, a), h)
    em_dnm(c, enc_mulh(1), h, sl_reg(c, m, a), sl_const(c, KC_INT(), mul, 1, 0, c.sel.home))
}

// Numbers below 2^width divided by an odd k with the high half of a 64 bit product:
// the smallest shift for which rounding the magic number up is harmless
fn magic_u63(mut c: A64, k: int, width: int) {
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

fn sl_sdiv_imm(mut c: A64, m: Ir, d: int, sf: int, a: int, k: int) {
    let bits = 32 + 32 * sf
    let size = if k < 0 { 0 - k } else { k }
    let up = log2_of(if sf == 0 { zext32(size) } else { size })
    if k == 1 {
        em_mov(c, sf, d, sl_reg(c, m, a))
        return
    }
    if k == 0 - 1 {
        em_dm(c, enc_addr(2, sf, 0, 0) + (31 << 5), d, sl_reg(c, m, a))
        return
    }
    if up > 0 {
        // Rounding is towards zero: negative numbers get size - 1 first
        let t = new_x(c)
        if k < 0 { em_dm(c, enc_addr(2, sf, 2, up) + (31 << 5), d, t) } else { em_dn(c, enc_shri(0, sf, up), d, t) }
        if up == 1 {
            let n = sl_reg(c, m, a)
            em_dnm(c, enc_addr(0, sf, 1, bits - 1), t, n, n)
            return
        }
        let s = new_x(c)
        em_dnm(c, enc_addr(0, sf, 1, bits - up), t, sl_reg(c, m, a), s)
        em_dn(c, enc_shri(0, sf, bits - 1), s, sl_reg(c, m, a))
        return
    }
    magic_s(c, size, bits)
    let shift = c.mg.shift
    let mul = c.mg.mul
    // q = high part, corrected by one for negative numbers
    let q = new_x(c)
    if k < 0 {
        let s = new_x(c)
        em_dnm(c, enc_addr(2, sf, 0, 0), d, s, q)
        em_dn(c, enc_shri(0, sf, bits - 1), s, q)
    } else {
        em_dnm(c, enc_addr(0, sf, 1, bits - 1), d, q, q)
    }
    if sf == 0 {
        let p = new_x(c)
        em_dn(c, enc_shri(0, 1, 32 + shift), q, p)
        if mul < (1 << 31) {
            em_dnm(c, enc_maddl(0, 0) + (31 << 10), p, sl_reg(c, m, a), sl_const(c, KC_INT(), mul, 0, 0, c.sel.home))
            return
        }
        let x = new_x(c)
        em_dnm(c, enc_madd(0, 1) + (31 << 10), p, x, sl_const(c, KC_INT(), mul, 1, 0, c.sel.home))
        em_dn(c, enc_bfm(0, 1, 0, 31), x, sl_reg(c, m, a))
        return
    }
    let h = if shift > 0 { new_x(c) } else { q }
    if shift > 0 { em_dn(c, enc_shri(0, 1, shift), q, h) }
    if mul < 0 {
        let p = new_x(c)
        em_dnm(c, enc_addr(0, 1, 0, 0), h, p, sl_reg(c, m, a))
        em_dnm(c, enc_mulh(0), p, sl_reg(c, m, a), sl_const(c, KC_INT(), mul, 1, 0, c.sel.home))
        return
    }
    em_dnm(c, enc_mulh(0), h, sl_reg(c, m, a), sl_const(c, KC_INT(), mul, 1, 0, c.sel.home))
}

// d = x - q * k
fn em_rest(mut c: A64, m: Ir, d: int, sf: int, x: int, k: int, q: int) {
    let size = if k < 0 { 0 - k } else { k }
    let up = log2_of(size)
    if up > 0 && k > 0 { em_dnm(c, enc_addr(2, sf, 0, up), d, sl_reg(c, m, x), q) }
    else { em_dnma(c, enc_madd(1, sf), d, q, sl_const(c, KC_INT(), k, sf, 0, c.sel.home), sl_reg(c, m, x)) }
}

// Remainder of a signed division by a power of two without the quotient
fn sl_srem_pow(mut c: A64, m: Ir, d: int, sf: int, x: int, up: int) {
    let mask = logic_code((1 << up) - 1, sf)
    if up == 1 {
        let t = new_x(c)
        em(c, enc_csel(3, sf, CC_GE()), RO_DNM() + RO_FUSE(), d, t, t, NONE())
        em(c, enc_addi(3, sf, 0) + 31, RO_N() + RO_FSET(), NONE(), sl_reg(c, m, x), NONE(), NONE())
        em_dn(c, enc_logi(0, sf, mask), t, sl_reg(c, m, x))
        return
    }
    let p = new_x(c)
    let q = new_x(c)
    let n = new_x(c)
    em(c, enc_csel(3, sf, CC_MI()), RO_DNM() + RO_FUSE(), d, p, q, NONE())
    em_dn(c, enc_logi(0, sf, mask), q, n)
    em_dn(c, enc_logi(0, sf, mask), p, sl_reg(c, m, x))
    em(c, enc_addr(3, sf, 0, 0) + (31 << 5), RO_DM() + RO_FSET(), n, NONE(), sl_reg(c, m, x), NONE())
}

fn sl_div_code(mut c: A64, m: Ir, uns: bool, sf: int, q: int, x: int, y: int) {
    if is_const(m, y) {
        let k = const_of(m, y)
        if uns { sl_udiv_imm(c, m, q, sf, x, if sf == 0 { zext32(k) } else { k }) } else { sl_sdiv_imm(c, m, q, sf, x, k) }
    } else {
        em_dnm(c, enc_two(if uns { 2 } else { 3 }, sf), q, sl_reg(c, m, x), sl_reg(c, m, y))
    }
}

// Quotient and remainder of the same numbers share the division; it is made where the
// upper one of the two stands
fn sl_div(mut c: A64, m: Ir, v: int) {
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
    let konst = is_const(m, y)
    mut k = if konst { const_of(m, y) } else { 0 }
    if uns && sf == 0 { k = zext32(k) }
    if konst && k == 0 {
        // The language defines x / 0 = 0 and x % 0 = x
        if quot != 0 { em(c, 0, RO_D() + (MK_INT() << KIND_SHIFT()), quot, NONE(), NONE(), NONE()) }
        if rest != 0 { em_mov(c, sf, rest, sl_reg(c, m, x)) }
        return
    }
    if konst && quot == 0 {
        let up = log2_of(k)
        if up >= 0 && uns {
            if up == 0 { em(c, 0, RO_D() + (MK_INT() << KIND_SHIFT()), rest, NONE(), NONE(), NONE()) }
            else { sl_and_imm(c, m, rest, sf, x, k - 1) }
            return
        }
        if up > 0 && up < 31 + 32 * sf {
            sl_srem_pow(c, m, rest, sf, x, up)
            return
        }
    }
    let q = if quot != 0 { quot } else { new_x(c) }
    if rest != 0 {
        if konst { em_rest(c, m, rest, sf, x, k, q) }
        else { em_dnma(c, enc_madd(1, sf), rest, q, sl_reg(c, m, y), sl_reg(c, m, x)) }
    }
    sl_div_code(c, m, uns, sf, q, x, y)
}

// ---- the other integer operations ----------------------------------------------------------------------------------------------
fn sl_minmax(mut c: A64, m: Ir, d: int, sf: int, op: int, x: int, y: int) {
    let swap = is_const(m, x) && !is_const(m, y)
    let a = if swap { y } else { x }
    let b = if swap { x } else { y }
    if is_const(m, b) && (op == O_SMIN() || op == O_SMAX()) {
        if const_of(m, b) == 0 {
            // x & (x >> 63) keeps negative numbers, with the shifted value inverted the others
            let n = sl_reg(c, m, a)
            em_dnm(c, enc_logr(0, b2i(op == O_SMAX()), sf, 2, 31 + 32 * sf), d, n, n)
            return
        }
    }
    let cond = if op == O_SMIN() { C_LT() } else if op == O_SMAX() { C_GT() } else if op == O_UMIN() { C_ULT() } else { C_UGT() }
    cmp_ints(c, m, cond, T_I32() + sf, a, b)
    let cc = c.cm.cc
    em(c, enc_csel(0, sf, cc), RO_DNM() + RO_FUSE(), d, sl_reg(c, m, a), sl_regz(c, m, b), NONE())
    // The adjusted constant of the comparison may differ from b, the choice does not
    cmp_ints(c, m, cond, T_I32() + sf, a, b)
    c.cm.flip = 0
    cmp_word(c, m, CC_AL(), CC_AL())
    em(c, c.te.w, c.te.f, NONE(), c.te.n, c.te.m, NONE())
}

fn sl_popcnt(mut c: A64, m: Ir, d: int, sf: int, a: int) {
    let f = new_f(c)
    let g = new_f(c)
    let h = new_f(c)
    em_dn(c, enc_fmov_out(0), d, f)
    em_dn(c, enc_vacross(0, 0, 27) - 0x40000000, f, g)
    em_dn(c, enc_v2(0, 0, 0, 5), g, h)
    em_dn(c, enc_fmov_in(sf), h, sl_reg(c, m, a))
}

// A comparison somebody else needs as a number is there already; a chain would do it again
fn cond_alone(c: A64, m: Ir, v: int) -> bool {
    return c.v.uses[v] == 1 || (m.ins.op[v] != O_ICMP() && m.ins.op[v] != O_FCMP())
}

fn sl_int(mut c: A64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let sf = b2i(m.ins.ty[v] == T_I64())
    if op == O_ADD() { sl_add(c, m, d, sf, 0, a, b) }
    else if op == O_SUB() { sl_add(c, m, d, sf, 1, a, b) }
    else if op == O_MUL() { sl_mul(c, m, d, sf, a, b, 0) }
    else if op <= O_XOR() {
        if sf == 0 {
            if cond_chain(c, m, v) && cond_alone(c, m, a) && (op == O_XOR() || cond_alone(c, m, b)) {
                sl_bool(c, m, v, d)
                return
            }
        }
        sl_logic(c, m, d, sf, op - O_AND(), a, b)
    }
    else if op <= O_ROR() { sl_shift(c, m, d, sf, op, a, b) }
    else if op <= O_UREM() { sl_div(c, m, v) }
    else if op <= O_UMULH() {
        let uns = b2i(op == O_UMULH())
        if sf == 1 {
            em_dnm(c, enc_mulh(uns), d, sl_reg(c, m, a), sl_reg(c, m, b))
        } else {
            let t = new_x(c)
            em_dn(c, enc_shri(2, 1, 32), d, t)
            em_dnm(c, enc_maddl(0, uns) + (31 << 10), t, sl_reg(c, m, a), sl_reg(c, m, b))
        }
    }
    else if op <= O_UMAX() { sl_minmax(c, m, d, sf, op, a, b) }
    else { sl_int_one(c, m, v, d, sf, a) }
}

fn sl_int_one(mut c: A64, m: Ir, v: int, d: int, sf: int, a: int) {
    let op = m.ins.op[v]
    if op == O_NEG() {
        let r = sl_look(c, m, a)
        if r >= 0 {
            if m.ins.op[r] == O_MUL() && m.ins.ty[r] == T_I32() + sf {
                sl_mul(c, m, d, sf, m.ins.a[r], m.ins.b[r], 1)
                return
            }
        }
        sl_fold(c, m, a, sf, false)
        if c.fo.how == 3 {
            c.fo.how = 0
            c.fo.count = 0
            c.fo.val = a
        }
        em_dm(c, enc_addr(2, sf, c.fo.how, c.fo.count) + (31 << 5), d, sl_reg(c, m, c.fo.val))
    }
    else if op == O_NOT() { sl_not(c, m, d, sf, a) }
    else if op == O_CLZ() { em_dn(c, enc_one(4, sf), d, sl_reg(c, m, a)) }
    else if op == O_CTZ() {
        let t = new_x(c)
        em_dn(c, enc_one(4, sf), d, t)
        em_dn(c, enc_one(0, sf), t, sl_reg(c, m, a))
    }
    else if op == O_POPCNT() { sl_popcnt(c, m, d, sf, a) }
    else if op == O_BSWAP() { em_dn(c, enc_one(2 + sf, sf), d, sl_reg(c, m, a)) }
    else if op == O_RBIT() { em_dn(c, enc_one(0, sf), d, sl_reg(c, m, a)) }
    else if op == O_ABS() {
        let n = sl_reg(c, m, a)
        em(c, enc_csel(3, sf, CC_GE()), RO_DNM() + RO_FUSE(), d, n, n, NONE())
        em(c, enc_addi(3, sf, 0) + 31, RO_N() + RO_FSET(), NONE(), sl_reg(c, m, a), NONE(), NONE())
    }
    else if op == O_SEXT() { em_dn(c, enc_bfm(0, 1, 0, 31), d, sl_reg(c, m, a)) }
    else if op == O_ZEXT() { em_movw(c, d, sl_reg(c, m, a)) }
    else {
        let bits = if op == O_SEXT8() || op == O_ZEXT8() { 8 } else { 16 }
        let sign = b2i(op <= O_SEXT16())
        let r = sl_look(c, m, a)
        // Sign or zero extension of a field that is shifted down first
        if r >= 0 {
            let ty = m.ins.ty[r]
            let wide = b2i(ty == T_I64())
            let k = max2(shift_of(m, r, O_SHR(), ty), shift_of(m, r, O_SAR(), ty))
            if k > 0 && k + bits <= 32 + 32 * wide && wide >= sf {
                if sign == 0 || wide == sf {
                    em_field(c, m, d, sign, wide, m.ins.a[r], k, bits)
                    return
                }
            }
        }
        em_field(c, m, d, sign, if sign == 1 { sf } else { 0 }, a, 0, bits)
    }
}

// ---- checked arithmetic -----------------------------------------------------------------------------------------------------------
// The flags or a comparison of the high half tell that the result does not fit
fn sl_checked(mut c: A64, m: Ir, v: int, want: int) {
    let op = m.ins.op[v]
    let sf = b2i(m.ins.ty[v] == T_I64())
    let q = chk_new(c, m.ins.x[v])
    let form = if sf == 1 { L_X() } else { L_W() }
    let k = MK_CHK() << KIND_SHIFT()
    if op == O_SMULT() || op == O_UMULT() {
        sl_checked_mul(c, m, v, want, q)
        return
    }
    let sub = b2i(op == O_SSUBT() || op == O_USUBT())
    let uns = op == O_UADDT() || op == O_USUBT()
    let swap = sub == 0 && is_const(m, m.ins.a[v]) && !is_const(m, m.ins.b[v])
    let a = if swap { m.ins.b[v] } else { m.ins.a[v] }
    let b = if swap { m.ins.a[v] } else { m.ins.b[v] }
    mut imm = 0
    mut w = enc_addr(1 + 2 * sub, sf, 0, 0)
    mut fixed = false
    if is_const(m, b) {
        imm = const_of(m, b)
        // The opposite operation with the opposite constant overflows in the same cases, except for unsigned numbers
        if addi_fits(imm) {
            fixed = true
            w = enc_addi(1 + 2 * sub, sf, imm)
        } else if !uns && imm != 0 && addi_fits(0 - imm) {
            fixed = true
            w = enc_addi(3 - 2 * sub, sf, 0 - imm)
        }
    }
    let d = if want == 0 { 31 } else { want }
    let f = RO_N() + RO_FSET() + k + (if want == 0 { 0 } else { RO_D() }) + (if fixed { 0 } else { RO_M() })
    let n = sl_reg(c, m, a)
    let i = em(c, w, f, if want == 0 { NONE() } else { d }, n, if fixed { NONE() } else { sl_reg(c, m, b) }, NONE())
    if want == 0 { c.s.w[i] = w + 31 }
    c.s.a[i] = q
    c.s.x[i] = if !uns { CC_VS() } else if sub == 1 { CC_LO() } else { CC_HS() }
    c.cm.flip = b2i(swap)
    c.cm.orig = imm
    check_sides(c, q, i, form, b2i(!fixed))
    // x * 2 has become x + x; the message is that of the product
    if sub == 0 && a == b && m.sites.kind.n > m.ins.x[v] { if m.sites.kind.d[m.ins.x[v]] == 4 { c.q.rside.d[q] = 3 ; c.q.rform.d[q] = L_CONST() ; c.q.rval.d[q] = 2 } }
    c.q.undo.d[q] = 1 + sub
}

fn sl_checked_mul(mut c: A64, m: Ir, v: int, want: int, q: int) {
    let uns = m.ins.op[v] == O_UMULT()
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let k = MK_CHK() << KIND_SHIFT()
    let n = sl_reg(c, m, a)
    let r = sl_reg(c, m, b)
    c.q.undo.d[q] = 3
    c.q.lform.d[q] = if m.ins.ty[v] == T_I32() { L_W() } else { L_X() }
    c.q.rform.d[q] = c.q.lform.d[q]
    if m.ins.ty[v] == T_I32() {
        // The exact product in 64 bits is also the result; it fits if its upper half is the extension of the lower one
        let d = if want == 0 { new_x(c) } else { want }
        let i = if uns { em(c, enc_addr(3, 1, 1, 32) + 31 + (31 << 5), RO_M() + RO_FSET() + k, NONE(), NONE(), d, NONE()) }
            else { em(c, enc_addx(3, 1, 6, 0) + 31, RO_N() + RO_M() + RO_FSET() + k, NONE(), d, d, NONE()) }
        c.s.x[i] = CC_NE()
        c.s.a[i] = q
        em_dnm(c, enc_maddl(0, b2i(uns)) + (31 << 10), d, n, r)
        return
    }
    let h = new_x(c)
    if uns {
        let i = em(c, enc_cbz(1, 1), RO_DR() + k, h, NONE(), NONE(), NONE())
        c.s.y[i] = 1
        c.s.a[i] = q
        if want != 0 { em_dnm(c, enc_madd(0, 1) + (31 << 10), want, n, r) }
    } else {
        let d = if want == 0 { new_x(c) } else { want }
        let i = em(c, enc_addr(3, 1, 2, 63) + 31, RO_N() + RO_M() + RO_FSET() + k, NONE(), h, d, NONE())
        c.s.x[i] = CC_NE()
        c.s.a[i] = q
        em_dnm(c, enc_madd(0, 1) + (31 << 10), d, n, r)
    }
    em_dnm(c, enc_mulh(b2i(uns)), h, n, r)
}

// ---- booleans and choices ----------------------------------------------------------------------------------------------------------------
fn sl_bool(mut c: A64, m: Ir, v: int, d: int) {
    // The sign bit alone is a shift
    if m.ins.op[v] == O_ICMP() {
        cmp_load(c, m, v)
        if c.cm.konst == 1 && c.cm.imm == 0 && c.cm.cc == CC_LT() {
            em_dn(c, enc_shri(2, c.cm.sf, 31 + 32 * c.cm.sf), d, sl_reg(c, m, c.cm.a))
            return
        }
    }
    let cc = sl_cond(c, m, v)
    em(c, enc_csel(1, 0, cc ^ 1) + (31 << 5) + (31 << 16), RO_D() + RO_FUSE(), d, NONE(), NONE(), NONE())
    sl_cond_emit(c, m, v)
}

// One side of a choice that csinc, csinv or csneg can make from another register: 1, 2, 3, or 0
fn sl_variant(c: A64, m: Ir, v: int, other: int, sf: int) -> int {
    if is_const(m, v) {
        let k = const_of(m, v)
        if k == 1 { return 1 }
        if k == 0 - 1 { return 2 }
        if is_const(m, other) {
            let o = const_of(m, other)
            if k == o + 1 { return 1 }
            if k == (0 - 1) - o { return 2 }
            if k == 0 - o { return 3 }
        }
        return 0
    }
    let r = sl_look(c, m, v)
    if r < 0 { return 0 }
    if m.ins.ty[r] != T_I32() + sf { return 0 }
    let op = m.ins.op[r]
    if op == O_NOT() { return 2 }
    if op == O_NEG() { return 3 }
    if op == O_ADD() && is_const(m, m.ins.b[r]) {
        if const_of(m, m.ins.b[r]) == 1 { return 1 }
    }
    return 0
}

fn sl_variant_reg(mut c: A64, m: Ir, v: int, other: int, how: int) -> int {
    if is_const(m, v) {
        let k = const_of(m, v)
        if (k == 1 && how == 1) || (k == 0 - 1 && how == 2) { return XZ() }
        return sl_reg(c, m, other)
    }
    return sl_regz(c, m, m.ins.a[sl_look(c, m, v)])
}

fn sl_select(mut c: A64, m: Ir, v: int, d: int) {
    let cond = m.ins.a[v]
    let x = m.ins.b[v]
    let y = m.ins.c[v]
    let ty = m.ins.ty[v]
    let cc = sl_cond(c, m, cond)
    if ty == T_V() {
        let t = new_v(c)
        let g = new_x(c)
        em(c, enc_v3(1, 1, 3), RO_DNM() + RO_DR(), d, sl_reg(c, m, x), sl_reg(c, m, y), NONE())
        em_copy(c, d, t)
        em_dn(c, enc_dup_reg(3), t, g)
        em(c, enc_csel(2, 1, cc ^ 1) + (31 << 5) + (31 << 16), RO_D() + RO_FUSE(), g, NONE(), NONE(), NONE())
        sl_cond_emit(c, m, cond)
        return
    }
    if ty >= T_F32() {
        em(c, enc_fcsel(ty - T_F32(), cc), RO_DNM() + RO_FUSE(), d, sl_reg(c, m, x), sl_reg(c, m, y), NONE())
        sl_cond_emit(c, m, cond)
        return
    }
    let sf = b2i(ty == T_I64())
    let hy = sl_variant(c, m, y, x, sf)
    let hx = if hy == 0 { sl_variant(c, m, x, y, sf) } else { 0 }
    if hy > 0 {
        let rm = sl_variant_reg(c, m, y, x, hy)
        em(c, enc_csel(hy, sf, cc), RO_DNM() + RO_FUSE(), d, sl_regz(c, m, x), rm, NONE())
    } else if hx > 0 {
        let rm = sl_variant_reg(c, m, x, y, hx)
        em(c, enc_csel(hx, sf, cc ^ 1), RO_DNM() + RO_FUSE(), d, sl_regz(c, m, y), rm, NONE())
    } else {
        em(c, enc_csel(0, sf, cc), RO_DNM() + RO_FUSE(), d, sl_regz(c, m, x), sl_regz(c, m, y), NONE())
    }
    sl_cond_emit(c, m, cond)
}
