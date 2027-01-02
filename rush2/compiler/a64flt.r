// Floats, conversions and vectors in ARM64 instructions. Groups are appended in
// reverse order, see a64sel.r

// ---- scalar floats -------------------------------------------------------------------------
// The operand without a change of sign that only this user sees; c.fo.how counts the changes
fn sl_unsign(mut c: A64, m: Ir, v: int) -> int {
    let r = sl_look(c, m, v)
    if r >= 0 {
        if m.ins.op[r] == O_FNEG() {
            c.fo.how += 1
            return m.ins.a[r]
        }
    }
    return v
}

fn sl_float(mut c: A64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v] - T_F32()
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op == O_FADD() || op == O_FSUB() {
        c.fo.how = b2i(op == O_FSUB())
        let y = sl_unsign(c, m, b)
        if y == b && op == O_FADD() {
            let x = sl_unsign(c, m, a)
            if x != a {
                em_dnm(c, enc_ftwo(F_SUB(), ty), d, sl_reg(c, m, b), sl_reg(c, m, x))
                return
            }
        }
        em_dnm(c, enc_ftwo(if (c.fo.how & 1) == 1 { F_SUB() } else { F_ADD() }, ty), d, sl_reg(c, m, a), sl_reg(c, m, y))
    } else if op == O_FMUL() {
        sl_fmul(c, m, d, ty, a, b, 0)
    } else if op <= O_FMAX() {
        let w = if op == O_FDIV() { F_DIV() } else if op == O_FMIN() { F_MINNM() } else { F_MAXNM() }
        em_dnm(c, enc_ftwo(w, ty), d, sl_reg(c, m, a), sl_reg(c, m, b))
    } else if op <= O_FROUND() {
        sl_float_one(c, m, d, ty, op, a)
    } else {
        c.fo.how = b2i(op == O_FNMA())
        let x = sl_unsign(c, m, a)
        let y = sl_unsign(c, m, b)
        let minus = c.fo.how & 1
        c.fo.how = b2i(op == O_FMS())
        let z = sl_unsign(c, m, m.ins.c[v])
        let w = if (c.fo.how & 1) == 0 { minus } else { 3 - minus }
        em_dnma(c, enc_fmadd(w, ty), d, sl_reg(c, m, x), sl_reg(c, m, y), sl_reg(c, m, z))
    }
}

fn sl_fmul(mut c: A64, m: Ir, d: int, ty: int, a: int, b: int, neg: int) {
    c.fo.how = neg
    let x = sl_unsign(c, m, a)
    let y = sl_unsign(c, m, b)
    if (c.fo.how & 1) == 0 && m.ins.op[y] == O_VEXT() && m.ins.k[y] == ty + 2 && m.ins.x[y] != 0 && c.v.vr[y] == 0 {
        // Scalar multiply with an element of a vector as its second operand.
        em_dnm(c, enc_vfelem(9, ty, m.ins.x[y]) + (1 << 28), d, sl_reg(c, m, x), sl_reg(c, m, m.ins.a[y]))
        return
    }
    em_dnm(c, enc_ftwo(if (c.fo.how & 1) == 1 { F_NMUL() } else { F_MUL() }, ty), d, sl_reg(c, m, x), sl_reg(c, m, y))
}

fn sl_float_one(mut c: A64, m: Ir, d: int, ty: int, op: int, a: int) {
    let r = sl_look(c, m, a)
    if r >= 0 {
        if op == O_FNEG() && m.ins.op[r] == O_FMUL() {
            sl_fmul(c, m, d, ty, m.ins.a[r], m.ins.b[r], 1)
            return
        }
        if op == O_FABS() && m.ins.op[r] == O_FSUB() {
            em_dnm(c, enc_fabd(ty), d, sl_reg(c, m, m.ins.a[r]), sl_reg(c, m, m.ins.b[r]))
            return
        }
    }
    let w = if op == O_FNEG() { F_NEG() } else if op == O_FABS() { F_ABS() } else if op == O_FSQRT() { F_SQRT() }
        else if op == O_FFLOOR() { F_RINTM() } else if op == O_FCEIL() { F_RINTP() } else if op == O_FTRUNC() { F_RINTZ() } else { F_RINTN() }
    em_dn(c, enc_fone(w, ty), d, sl_reg(c, m, a))
}

// ---- conversions ------------------------------------------------------------------------------
fn sl_convert(mut c: A64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let ty = m.ins.ty[v]
    let from = m.ins.k[v]
    let r = sl_look(c, m, a)
    let load = r >= 0 && m.ins.op[max2(r, 0)] == O_LOAD()
    if op == O_FEXT() { em_dn(c, W_FCVT_DS(), d, sl_reg(c, m, a)) }
    else if op == O_FCUT() { em_dn(c, W_FCVT_SD(), d, sl_reg(c, m, a)) }
    else if op == O_BITS() {
        // The load can go to the right register file at once
        if load && sl_same_size(m, r, from) {
            c.v.form[r] = LF_OTHER()
            c.v.vr[r] = d
        } else if ty >= T_F32() {
            em_dn(c, enc_fmov_in(ty - T_F32()), d, sl_regz(c, m, a))
        } else {
            em_dn(c, enc_fmov_out(ty - T_I32()), d, sl_reg(c, m, a))
        }
    } else if op == O_SITOF() || op == O_UITOF() {
        let uns = b2i(op == O_UITOF())
        if load && ty - T_F32() == from - T_I32() && sl_same_size(m, r, from) {
            let t = new_f(c)
            em_dn(c, enc_itof_s(uns, ty - T_F32()), d, t)
            c.v.form[r] = LF_OTHER()
            c.v.vr[r] = t
            return
        }
        if r >= 0 && from == T_I64() {
            let o = m.ins.op[r]
            if o == O_ZEXT() || (o == O_SEXT() && uns == 0) {
                em_dn(c, enc_itof(b2i(o == O_ZEXT()), 0, ty - T_F32()), d, sl_reg(c, m, m.ins.a[r]))
                return
            }
        }
        em_dn(c, enc_itof(uns, from - T_I32(), ty - T_F32()), d, sl_reg(c, m, a))
    } else {
        // Rounding in front of the conversion is part of the instruction
        mut mode = 3
        mut x = a
        if r >= 0 {
            let o = m.ins.op[r]
            if o >= O_FFLOOR() && o <= O_FROUND() {
                x = m.ins.a[r]
                mode = if o == O_FFLOOR() { 2 } else if o == O_FCEIL() { 1 } else if o == O_FTRUNC() { 3 } else { 0 }
            }
        }
        em_dn(c, enc_ftoi(mode, b2i(op == O_FTOUI()), ty - T_I32(), from - T_F32()), d, sl_reg(c, m, x))
    }
}

// Does load r read exactly the bits of a value of this type?
fn sl_same_size(m: Ir, r: int, ty: int) -> bool {
    let f = m.ins.k[r] & 15
    if m.ins.ty[r] != ty { return false }
    if ty == T_I32() { return f == M_I32() || f == M_U32() }
    if ty == T_I64() { return f == M_I64() }
    if ty == T_F32() { return f == M_F32() }
    return f == M_F64()
}

// ---- vectors -------------------------------------------------------------------------------------
// d = operation that also reads d: the old value is copied there first
fn em_tied(mut c: A64, w: int, d: int, n: int, m: int, old: int) {
    if m == NONE() { em(c, w, RO_DN() + RO_DR(), d, n, NONE(), NONE()) } else { em(c, w, RO_DNM() + RO_DR(), d, n, m, NONE()) }
    em_copy(c, d, old)
}

// A multiplication by the same number in all lanes takes it from a lane; false when b is no such vector
fn sl_by_lane(mut c: A64, m: Ir, v: int, d: int, a: int, b: int, op: int) -> bool {
    let s = sl_root(m, b)
    let shape = m.ins.k[v] & 3
    if m.ins.op[s] != O_VSPLAT() || (m.ins.k[s] & 3) != shape { return false }
    let x = m.ins.a[s]
    let r = sl_root(m, x)
    if m.ins.op[r] == O_CONST() { return false }
    mut lane = 0
    mut from = x
    if m.ins.op[r] == O_VEXT() && (m.ins.k[r] & 3) == shape {
        lane = m.ins.x[r]
        from = m.ins.a[r]
    }
    let w = enc_vfelem(op, shape - 2, lane)
    if op == 9 { em_dnm(c, w, d, sl_reg(c, m, a), sl_reg(c, m, from)) }
    else { em_tied(c, w, d, sl_reg(c, m, a), sl_reg(c, m, from), sl_reg(c, m, m.ins.c[v])) }
    return true
}

fn sl_splat(mut c: A64, m: Ir, d: int, shape: int, a: int) {
    let ty = m.ins.ty[a]
    if is_const(m, a) {
        let w = splat_word(m, a, shape)
        if w != 0 {
            em(c, w, RO_D(), d, NONE(), NONE(), NONE())
            return
        }
    }
    if ty >= T_F32() { em_dn(c, enc_dup_lane(shape, 0), d, sl_reg(c, m, a)) } else { em_dn(c, enc_dup_reg(shape), d, sl_reg(c, m, a)) }
}

// The one instruction for a constant in all lanes, 0 if there is none
fn splat_word(m: Ir, a: int, shape: int) -> int {
    let ty = m.ins.ty[a]
    let k = if ty >= T_F32() { m.ins.x[sl_root(m, a)] } else { const_of(m, a) }
    if k == 0 { return W_MOVI0() }
    if ty >= T_F32() {
        let code = fimm_code(k, ty - T_F32())
        return if code >= 0 { enc_vfmovi(ty - T_F32(), code) } else { 0 }
    }
    if shape == 0 { return enc_movi_16b(k & 255) }
    if shape == 3 { return 0 }
    let bits = 8 << shape
    let mask = (1 << bits) - 1
    mut inv = 0
    while inv < 2 {
        let x = if inv == 1 { ~k & mask } else { k & mask }
        mut byte = 0
        while byte < (1 << shape) {
            if ((x >> (8 * byte)) << (8 * byte)) == x && x >> (8 * byte) < 256 {
                return if shape == 1 { enc_movi_8h(inv, byte, x >> (8 * byte)) } else { enc_movi_4s(inv, byte, x >> (8 * byte)) }
            }
            byte += 1
        }
        inv += 1
    }
    return 0
}

fn sl_across(mut c: A64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let shape = m.ins.k[v] & 3
    let a = m.ins.a[v]
    let t = new_f(c)
    if shape == 3 {
        em_dn(c, enc_fmov_out(1), d, t)
        em_dn(c, W_ADDP_D(), t, sl_reg(c, m, a))
        return
    }
    let uns = b2i(op == O_VUMINV() || op == O_VUMAXV())
    let w = if op == O_VADDV() { 27 } else if op == O_VSMINV() || op == O_VUMINV() { 26 } else { 10 }
    // The smallest and largest of signed lanes keep their sign
    if (op == O_VSMINV() || op == O_VSMAXV()) && shape < 2 { em_dn(c, enc_smov(shape, 0), d, t) }
    else { em_dn(c, enc_fmov_out(0), d, t) }
    em_dn(c, enc_vacross(uns, shape, w), t, sl_reg(c, m, a))
}

fn sl_across_float(mut c: A64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let ty = (m.ins.k[v] & 3) - 2
    let a = m.ins.a[v]
    if op != O_VFADDV() {
        em_dn(c, enc_fextrv(b2i(op == O_VFMINV()), ty), d, sl_reg(c, m, a))
        return
    }
    if ty == 1 {
        em_dn(c, enc_faddp_s(1), d, sl_reg(c, m, a))
        return
    }
    let t = new_v(c)
    let n = sl_reg(c, m, a)
    em_dn(c, enc_faddp_s(0), d, t)
    em_dnm(c, enc_v3(1, 0, 26), t, n, n)
}

// Narrowing: the lower half comes from a, the upper one from b or is zero
fn sl_narrow(mut c: A64, m: Ir, v: int, d: int, low: int, high: int) {
    let b = m.ins.b[v]
    if b >= 0 { em(c, high, RO_DN() + RO_DR(), d, sl_reg(c, m, b), NONE(), NONE()) }
    em_dn(c, low, d, sl_reg(c, m, m.ins.a[v]))
}

fn sl_bsl(mut c: A64, m: Ir, v: int, d: int) {
    let mask = m.ins.a[v]
    let set = m.ins.b[v]
    let clear = m.ins.c[v]
    // Three forms overwrite the mask or one of the sources: the one that is not needed any more goes
    if c.v.uses[mask] != 1 && c.v.uses[clear] == 1 { em_tied(c, enc_v3(1, 2, 3), d, sl_reg(c, m, set), sl_reg(c, m, mask), sl_reg(c, m, clear)) }
    else if c.v.uses[mask] != 1 && c.v.uses[set] == 1 { em_tied(c, enc_v3(1, 3, 3), d, sl_reg(c, m, clear), sl_reg(c, m, mask), sl_reg(c, m, set)) }
    else { em_tied(c, enc_v3(1, 1, 3), d, sl_reg(c, m, set), sl_reg(c, m, clear), sl_reg(c, m, mask)) }
}

// Records of 2 to 4 lanes: the instruction wants neighbouring registers. Four groups take turns, so that values of several loads do not meet
fn sl_records(mut c: A64, m: Ir, v: int) {
    let load = m.ins.op[v] == O_LOADN()
    let from = c.l.dst.n
    let first = 48 + 4 * (from >> 2 & 3)
    let n = if load { m.ins.x[v] } else { m.ins.b[v] - 1 }
    if load {
        mut e = v + 1
        while e != 0 {
            let r = e - 1
            if c.v.vr[r] != 0 { move_add(c.l, c.v.vr[r], first + if r == v { 0 } else { m.ins.x[r] }, T_V()) }
            e = c.v.next[r]
        }
        // Nobody uses any of them
        if c.l.dst.n == from { return }
    } else {
        for j in irange(0, n) { move_add(c.l, first + j, sl_reg(c, m, use_at(m, v, j + 1)), T_V()) }
    }
    let count = c.l.dst.n - from
    while (c.l.dst.n & 3) != 0 { move_add(c.l, NONE(), NONE(), T_V()) }
    let a = sl_reg(c, m, use_at(m, v, 0))
    let i = em(c, enc_records(b2i(load), n, m.ins.k[v] & 3) + first - 32, RO_N() + ((if load { MK_LOADN() } else { MK_STOREN() }) << KIND_SHIFT()), NONE(), a, NONE(), NONE())
    c.s.x[i] = from
    c.s.y[i] = count
    if !load { for q in irange(0, n) { touch(c, c.l.src.d[from + q], i) } }
}

// Returns the table byte offset (0, 16, 32, 48) if v is a splat of a repeated byte value, or -1
fn tbl_splat_off(m: Ir, v: int) -> int {
    if v < 0 || m.ins.op[v] != O_VSPLAT() { return 0 - 1 }
    let a = m.ins.a[v]
    if !is_const(m, a) { return 0 - 1 }
    let sh = m.ins.k[v] & 3
    let val = const_of(m, a)
    if sh == 0 {
        let b = val & 255
        if b == 16 || b == 32 || b == 48 { return b }
    } else if sh == 3 {
        if val == 0x1010101010101010 { return 16 }
        if val == 0x2020202020202020 { return 32 }
        if val == 0x3030303030303030 { return 48 }
    }
    return 0 - 1
}

// If node is vtbl(tbl, idx) or vtbl(tbl, vsub(idx, splat(16*i))), returns table slot 0..3 and records base idx in c.sel
// Uses a small helper returning offset (0, 16, 32, 48) or -1
fn tbl_leaf_off(m: Ir, v: int, idx: int) -> int {
    if v < 0 || m.ins.op[v] != O_VTBL() || (m.ins.k[v] & 3) != 0 { return 0 - 1 }
    let ix = m.ins.b[v]
    if ix == idx { return 0 }
    if m.ins.op[ix] == O_VSUB() && (m.ins.k[ix] & 3) == 0 && m.ins.a[ix] == idx {
        return tbl_splat_off(m, m.ins.b[ix])
    }
    return 0 - 1
}

fn tbl_leaf_idx(m: Ir, v: int) -> int {
    if v < 0 || m.ins.op[v] != O_VTBL() || (m.ins.k[v] & 3) != 0 { return 0 - 1 }
    let ix = m.ins.b[v]
    if m.ins.op[ix] == O_VSUB() && (m.ins.k[ix] & 3) == 0 {
        if tbl_splat_off(m, m.ins.b[ix]) > 0 { return m.ins.a[ix] }
    }
    return ix
}

// Matches vor-chain of 2..4 vtbl.16b lookups with consecutive 16-byte offsets on the same index
fn sl_tbl_chain(mut c: A64, m: Ir, v: int, d: int) -> bool {
    mut t0 = 0 - 1
    mut t1 = 0 - 1
    mut t2 = 0 - 1
    mut t3 = 0 - 1
    mut idx = 0 - 1
    mut cur = v
    mut n = 0
    while true {
        let a = m.ins.a[cur]
        let b = m.ins.b[cur]
        if m.ins.op[a] == O_VTBL() && m.ins.op[b] == O_VTBL() {
            if c.v.uses[a] != 1 || c.v.uses[b] != 1 || c.v.vr[a] != 0 || c.v.vr[b] != 0 { return false }
            if idx < 0 {
                let ia = tbl_leaf_idx(m, a)
                if ia >= 0 && tbl_leaf_off(m, a, ia) == 0 { idx = ia }
                else {
                    let ib = tbl_leaf_idx(m, b)
                    if ib < 0 { return false }
                    idx = ib
                }
            }
            let oa = tbl_leaf_off(m, a, idx)
            let ob = tbl_leaf_off(m, b, idx)
            if oa < 0 || ob < 0 { return false }
            if oa == 0 { if t0 >= 0 { return false } ; t0 = m.ins.a[a] }
            else if oa == 16 { if t1 >= 0 { return false } ; t1 = m.ins.a[a] }
            else if oa == 32 { if t2 >= 0 { return false } ; t2 = m.ins.a[a] }
            else if oa == 48 { if t3 >= 0 { return false } ; t3 = m.ins.a[a] }
            else { return false }
            if ob == 0 { if t0 >= 0 { return false } ; t0 = m.ins.a[b] }
            else if ob == 16 { if t1 >= 0 { return false } ; t1 = m.ins.a[b] }
            else if ob == 32 { if t2 >= 0 { return false } ; t2 = m.ins.a[b] }
            else if ob == 48 { if t3 >= 0 { return false } ; t3 = m.ins.a[b] }
            else { return false }
            n += 2
            break
        }
        mut leaf = 0 - 1
        mut next = 0 - 1
        if m.ins.op[a] == O_VOR() && m.ins.op[b] == O_VTBL() { next = a ; leaf = b }
        else if m.ins.op[b] == O_VOR() && m.ins.op[a] == O_VTBL() { next = b ; leaf = a }
        else { return false }
        if (m.ins.k[next] & 3) != 0 || c.v.uses[next] != 1 || c.v.uses[leaf] != 1 || c.v.vr[next] != 0 || c.v.vr[leaf] != 0 { return false }
        if n >= 2 { return false }
        if idx < 0 {
            let il = tbl_leaf_idx(m, leaf)
            if il < 0 { return false }
            idx = il
        }
        let ol = tbl_leaf_off(m, leaf, idx)
        if ol == 0 { if t0 >= 0 { return false } ; t0 = m.ins.a[leaf] }
        else if ol == 16 { if t1 >= 0 { return false } ; t1 = m.ins.a[leaf] }
        else if ol == 32 { if t2 >= 0 { return false } ; t2 = m.ins.a[leaf] }
        else if ol == 48 { if t3 >= 0 { return false } ; t3 = m.ins.a[leaf] }
        else { return false }
        n += 1
        cur = next
    }
    if t0 < 0 || t1 < 0 { return false }
    if n == 3 && t2 < 0 { return false }
    if n == 4 && (t2 < 0 || t3 < 0) { return false }
    if n < 2 || n > 4 { return false }
    let from = c.l.dst.n
    let first = 48 + 4 * (from >> 2 & 3)
    move_add(c.l, first, sl_reg(c, m, t0), T_V())
    move_add(c.l, first + 1, sl_reg(c, m, t1), T_V())
    if n >= 3 { move_add(c.l, first + 2, sl_reg(c, m, t2), T_V()) }
    if n >= 4 { move_add(c.l, first + 3, sl_reg(c, m, t3), T_V()) }
    let count = c.l.dst.n - from
    while (c.l.dst.n & 3) != 0 { move_add(c.l, NONE(), NONE(), T_V()) }
    let idx_reg = sl_reg(c, m, idx)
    let w = W_TBL() + ((n - 1) << 13) + ((first - 32) << 5)
    let i = em(c, w, RO_D() + RO_M() + (MK_TBLN() << KIND_SHIFT()), d, NONE(), idx_reg, NONE())
    c.s.x[i] = from
    c.s.y[i] = count
    for q in irange(0, count) { touch(c, c.l.src.d[from + q], i) }
    return true
}

// Complementary logical shifts fill disjoint parts of every lane.
// Keep one shift and insert the other directly into its result.
fn sl_shift_insert(mut c: A64, m: Ir, d: int, left: int, right: int) -> bool {
    if m.ins.op[left] != O_VSHL() || m.ins.op[right] != O_VSHR() || m.ins.k[left] != m.ins.k[right] { return false }
    let size = 8 << (m.ins.k[left] & 3)
    let k = m.ins.x[left] & (size - 1)
    if k + (m.ins.x[right] & (size - 1)) != size { return false }
    if c.v.uses[left] == 1 && c.v.vr[left] == 0 {
        em_tied(c, enc_vshift(1, 1, size + k, 10), d, sl_reg(c, m, m.ins.a[left]), NONE(), sl_reg(c, m, right))
    } else if c.v.uses[right] == 1 && c.v.vr[right] == 0 {
        em_tied(c, enc_vshift(1, 1, size + k, 8), d, sl_reg(c, m, m.ins.a[right]), NONE(), sl_reg(c, m, left))
    } else { return false }
    return true
}

// BIC and ORN complement the right operand as part of AND or OR.
fn sl_complement(mut c: A64, m: Ir, op: int, d: int, x: int, y: int) -> bool {
    if m.ins.op[y] != O_VNOT() || c.v.uses[y] != 1 || c.v.vr[y] != 0 { return false }
    let size = if op == O_VAND() { 1 } else { 3 }
    em_dnm(c, enc_v3(0, size, 3), d, sl_reg(c, m, x), sl_reg(c, m, m.ins.a[y]))
    return true
}

// All three inputs are read before any bit is written. BCAX computes
// x ^ (a & ~b), including the mask that selects zero on its set bits.
// These instructions are part of the Apple CPU baseline only.
fn sl_xor3(mut c: A64, m: Ir, d: int, x: int, y: int) -> bool {
    if c.v.uses[y] != 1 || c.v.vr[y] != 0 { return false }
    let op = m.ins.op[y]
    let a = m.ins.a[y]
    let b = m.ins.b[y]
    if op == O_VXOR() {
        em_dnma(c, W_EOR3(), d, sl_reg(c, m, x), sl_reg(c, m, a), sl_reg(c, m, b))
    } else if op == O_VBSL() && m.ins.op[b] == O_VSPLAT() {
        let v = m.ins.a[b]
        if m.ins.ty[v] >= T_F32() || !is_const(m, v) || const_of(m, v) != 0 { return false }
        em_dnma(c, W_BCAX(), d, sl_reg(c, m, x), sl_reg(c, m, m.ins.c[y]), sl_reg(c, m, a))
    } else if op == O_VAND() {
        let inv = if m.ins.op[b] == O_VNOT() { b } else { a }
        if m.ins.op[inv] != O_VNOT() || c.v.uses[inv] != 1 || c.v.vr[inv] != 0 { return false }
        let other = if inv == b { a } else { b }
        em_dnma(c, W_BCAX(), d, sl_reg(c, m, x), sl_reg(c, m, other), sl_reg(c, m, m.ins.a[inv]))
    } else { return false }
    return true
}

// Loading a scalar directly into D or S clears every higher bit.
// The memory access keeps its original position, width and address.
fn sl_low_load(mut c: A64, m: Ir, d: int, shape: int, a: int, b: int) -> bool {
    if m.ins.op[a] != O_VSPLAT() { return false }
    let z = m.ins.a[a]
    if m.ins.ty[z] > T_I64() || !is_const(m, z) || const_of(m, z) != 0 { return false }
    let ty = if shape == 3 { T_I64() } else { T_I32() }
    if m.ins.ty[b] != ty { return false }
    let r = sl_look(c, m, b)
    if r < 0 || m.ins.op[r] != O_LOAD() || c.v.vr[r] != 0 || !sl_same_size(m, r, ty) { return false }
    c.v.form[r] = LF_OTHER()
    c.v.vr[r] = d
    return true
}

// Both scalars enter the low half of their own register. Joining them
// takes one zip. For two horizontal sums the pairwise add itself forms
// the vector, with no scalar intermediates.
fn sl_pack_d(mut c: A64, m: Ir, d: int, a: int, y: int) -> bool {
    if m.ins.op[a] != O_VSPLAT() || m.ins.k[a] != 3 || c.v.uses[a] != 1 || c.v.vr[a] != 0 { return false }
    let x = m.ins.a[a]
    if m.ins.ty[x] != T_F64() || m.ins.ty[y] != T_F64() { return false }
    if m.ins.op[x] == O_VFADDV() && m.ins.op[y] == O_VFADDV() && c.v.uses[x] == 1 && c.v.uses[y] == 1 && c.v.vr[x] == 0 && c.v.vr[y] == 0 {
        em_dnm(c, enc_v3(1, 1, 26), d, sl_reg(c, m, m.ins.a[x]), sl_reg(c, m, m.ins.a[y]))
    } else {
        em_dnm(c, enc_vperm(3, 3), d, sl_reg(c, m, x), sl_reg(c, m, y))
    }
    return true
}

// VMULW takes the low words of two doublewords. Widening products
// can accumulate directly when the product has no other use.
fn sl_word_product(mut c: A64, m: Ir, d: int, v: int, acc: int, sub: bool) {
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if m.ins.op[v] != O_VMULW() {
        let w = enc_v3wide(m.ins.x[v] & 1, b2i(m.ins.op[v] == O_VUMULL()), 2, if sub { 10 } else { 8 })
        em_tied(c, w, d, sl_reg(c, m, a), sl_reg(c, m, b), sl_reg(c, m, acc))
        return
    }
    let lo = new_v(c)
    let hi = if b == a { lo } else { new_v(c) }
    if acc < 0 { em_dnm(c, enc_v3wide(0, 1, 2, 12), d, lo, hi) }
    else { em_tied(c, enc_v3wide(0, 1, 2, if sub { 10 } else { 8 }), d, lo, hi, sl_reg(c, m, acc)) }
    if b != a { em_dn(c, enc_v2(0, 0, 2, 18), hi, sl_reg(c, m, b)) }
    em_dn(c, enc_v2(0, 0, 2, 18), lo, sl_reg(c, m, a))
}

fn sl_word_term(c: A64, m: Ir, x: int) -> bool {
    if c.v.uses[x] != 1 || c.v.vr[x] != 0 { return false }
    let op = m.ins.op[x]
    return op == O_VMULW() || (op == O_VUMULL() || op == O_VSMULL()) && m.ins.k[x] == 2
}

fn sl_vector(mut c: A64, m: Ir, v: int, want: int) {
    let op = m.ins.op[v]
    let shape = m.ins.k[v] & 3
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let x = m.ins.x[v]
    let size = 8 << shape
    if op == O_LOADN() || op == O_STOREN() { sl_records(c, m, v) ; return }
    if op == O_QCCLR() {
        em(c, W_MSR_FPSR() + 31, 0, NONE(), NONE(), NONE(), NONE())
        return
    }
    if op == O_QCGET() {
        if want == 0 { return }
        let t = new_x(c)
        em_dn(c, enc_bfm(2, 0, 27, 27), want, t)
        em(c, W_MRS_FPSR(), RO_D(), t, NONE(), NONE(), NONE())
        return
    }
    if op == O_CHKQC() {
        let i = em(c, 0, MK_CHKQC() << KIND_SHIFT(), NONE(), NONE(), NONE(), NONE())
        c.s.x[i] = chk_new(c, x)
        return
    }
    if op == O_PREFETCH() {
        em(c, W_PRFM(), RO_N(), NONE(), sl_reg(c, m, a), NONE(), NONE())
        return
    }
    let d = if want == 0 { new_v(c) } else { want }
    if shape == 3 && (op == O_VADD() || op == O_VSUB()) {
        if sl_word_term(c, m, b) { sl_word_product(c, m, d, b, a, op == O_VSUB()) ; return }
        if op == O_VADD() && sl_word_term(c, m, a) { sl_word_product(c, m, d, a, b, false) ; return }
    }
    if op == O_VAND() || op == O_VOR() {
        if sl_complement(c, m, op, d, a, b) || sl_complement(c, m, op, d, b, a) { return }
    }
    if op == O_VOR() || op == O_VXOR() {
        if sl_shift_insert(c, m, d, a, b) || sl_shift_insert(c, m, d, b, a) { return }
    }
    if op == O_VXOR() && !c.sel.linux {
        if sl_xor3(c, m, d, a, b) || sl_xor3(c, m, d, b, a) { return }
    }
    if op == O_VOR() && shape == 0 {
        if sl_tbl_chain(c, m, v, d) { return }
    }
    if op == O_VFMUL() {
        if sl_by_lane(c, m, v, d, a, b, 9) { return }
        if sl_by_lane(c, m, v, d, b, a, 9) { return }
    }
    if op == O_VFMA() || op == O_VFNMA() {
        let e = if op == O_VFMA() { 1 } else { 5 }
        if sl_by_lane(c, m, v, d, a, b, e) { return }
        if sl_by_lane(c, m, v, d, b, a, e) { return }
    }
    if op == O_VSPLAT() { sl_splat(c, m, d, shape, a) }
    else if op == O_VEXT() {
        if m.ins.ty[v] >= T_F32() { em_dn(c, enc_scalar_lane(shape, x), d, sl_reg(c, m, a)) } else { em_dn(c, enc_umov(shape, x), d, sl_reg(c, m, a)) }
    }
    else if op == O_VINS() {
        if x == 0 && shape >= 2 && sl_low_load(c, m, d, shape, a, b) { return }
        if shape == 3 && x == 1 && sl_pack_d(c, m, d, a, b) { return }
        let w = if m.ins.ty[b] >= T_F32() { enc_ins_lane(shape, x, 0) } else { enc_ins_reg(shape, x) }
        em_tied(c, w, d, sl_reg(c, m, b), NONE(), sl_reg(c, m, a))
    }
    else if op == O_VBSL() { sl_bsl(c, m, v, d) }
    else if op == O_VMLA() || op == O_VFMA() || op == O_VFNMA() || op == O_VSDOT() || op == O_VUDOT() {
        em_tied(c, c.tab[op * 4 + shape], d, sl_reg(c, m, a), sl_reg(c, m, b), sl_reg(c, m, m.ins.c[v]))
    }
    else if op >= O_VSHL() && op <= O_VSAR() {
        let k = x & (size - 1)
        if k == 0 { em_copy(c, d, sl_reg(c, m, a)) }
        else if op == O_VSHL() { em_dn(c, enc_vshift(1, 0, size + k, 10), d, sl_reg(c, m, a)) }
        else { em_dn(c, enc_vshift(1, b2i(op == O_VSHR()), 2 * size - k, 0), d, sl_reg(c, m, a)) }
    }
    else if op >= O_VADDV() && op <= O_VUMAXV() { sl_across(c, m, v, d) }
    else if op >= O_VFADDV() && op <= O_VFMAXV() { sl_across_float(c, m, v, d) }
    else if op == O_VREV() { em_dn(c, enc_v2(1, b2i(x == 32), shape, b2i(x == 16)), d, sl_reg(c, m, a)) }
    else if op == O_VEXTQ() { em_dnm(c, enc_vext(x & 15), d, sl_reg(c, m, a), sl_reg(c, m, b)) }
    else if op == O_VSXTL() || op == O_VUXTL() { em_dn(c, enc_vshift(x & 1, b2i(op == O_VUXTL()), size, 20), d, sl_reg(c, m, a)) }
    else if op == O_VMULW() { sl_word_product(c, m, d, v, 0 - 1, false) }
    else if op == O_VSMULL() || op == O_VUMULL() {
        em_dnm(c, enc_v3wide(x & 1, b2i(op == O_VUMULL()), shape, 12), d, sl_reg(c, m, a), sl_reg(c, m, b))
    }
    else if op == O_VSADALP() || op == O_VUADALP() {
        em_tied(c, enc_v2(1, b2i(op == O_VUADALP()), shape, 6), d, sl_reg(c, m, b), NONE(), sl_reg(c, m, a))
    }
    else if op == O_VSHRN() { em_dn(c, enc_vshift(0, 0, 2 * size - x, 16), d, sl_reg(c, m, a)) }
    else if op == O_VXTN() { sl_narrow(c, m, v, d, enc_v2(0, 0, shape, 18), enc_v2(1, 0, shape, 18)) }
    else if op == O_VSQXTN() { sl_narrow(c, m, v, d, enc_v2(0, 0, shape, 20), enc_v2(1, 0, shape, 20)) }
    else if op == O_VUQXTN() { sl_narrow(c, m, v, d, enc_v2(0, 1, shape, 20), enc_v2(1, 1, shape, 20)) }
    else if op == O_VSQXTUN() { sl_narrow(c, m, v, d, enc_v2(0, 1, shape, 18), enc_v2(1, 1, shape, 18)) }
    else if op == O_VFCUT() { sl_narrow(c, m, v, d, enc_v2(0, 0, 1, 22), enc_v2(1, 0, 1, 22)) }
    else if op == O_VFEXT() { em_dn(c, enc_v2(x & 1, 0, 1, 23), d, sl_reg(c, m, a)) }
    else if m.ops.shape[op] == 1 { em_dn(c, c.tab[op * 4 + shape], d, sl_reg(c, m, a)) }
    else { em_dnm(c, c.tab[op * 4 + shape], d, sl_reg(c, m, a), sl_reg(c, m, b)) }
}
