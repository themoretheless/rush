// Choice of ARM64 instructions. Blocks are visited from the last to the first and
// every block from its end to its start, so all users of a value are known before
// the value itself: what no user asked for by then was folded away or is not needed.
// Code is therefore appended in reverse: the last instruction of a group first.

// ---- emitting ------------------------------------------------------------------------
// Constants stand directly above their highest user, so every use tells where it is
fn touch(mut c: A64, r: int, i: int) {
    if r < VIRT() { return }
    let o = c.t.own.d[r - VIRT()]
    if o > 0 { c.k.top.d[o - 1] = i }
    if o < 0 { c.sink.d[0 - 2 * o - 1] = i }
}

fn em(mut c: A64, w: int, f: int, d: int, n: int, m: int, a: int) -> int {
    let i = mi_add(c.s, w, f, d, n, m, a, c.sel.val)
    touch(c, n, i)
    touch(c, m, i)
    touch(c, a, i)
    if (f & RO_DR()) != 0 { touch(c, d, i) }
    return i
}
fn em_dn(mut c: A64, w: int, d: int, n: int) -> int { return em(c, w, RO_DN(), d, n, NONE(), NONE()) }
fn em_dm(mut c: A64, w: int, d: int, m: int) -> int { return em(c, w, RO_DM(), d, NONE(), m, NONE()) }
fn em_dnm(mut c: A64, w: int, d: int, n: int, m: int) -> int { return em(c, w, RO_DNM(), d, n, m, NONE()) }
fn em_dnma(mut c: A64, w: int, d: int, n: int, m: int, a: int) -> int { return em(c, w, RO_DNMA(), d, n, m, a) }

fn em_copy(mut c: A64, d: int, n: int) -> int {
    return em(c, 0, RO_DN() + (MK_COPY() << KIND_SHIFT()), d, n, NONE(), NONE())
}
// A copy that also clears the upper half, as every 32 bit operation does
fn em_movw(mut c: A64, d: int, n: int) -> int { return em_dm(c, enc_logr(1, 0, 0, 0, 0) + (31 << 5), d, n) }
fn em_mov(mut c: A64, sf: int, d: int, n: int) -> int {
    if sf == 1 { return em_copy(c, d, n) }
    return em_movw(c, d, n)
}
fn new_x(mut c: A64) -> int { return vreg_new(c.t, 0) }
fn new_f(mut c: A64) -> int { return vreg_new(c.t, 1) }
fn new_v(mut c: A64) -> int { return vreg_new(c.t, 2) }

// ---- constants in registers ---------------------------------------------------------------
fn const_hash(kind: int, val: int, aux: int, home: int) -> int {
    return (((val ^ (aux << 23)) + kind * 40503 + home * 7919) * 0x1E3779B97F4A7C15 >> 55) & 255
}

// The register that holds a constant in block `home`; its definition is placed when that block is finished
fn sl_const(mut c: A64, kind: int, val: int, aux: int, cls: int, home: int) -> int {
    let h = const_hash(kind, val, aux, home)
    mut e = c.k.head[h]
    while e != 0 {
        let i = e - 1
        if c.k.val.d[i] == val && c.k.home.d[i] == home && c.k.kind.d[i] == kind && c.k.aux.d[i] == aux { return c.k.vreg.d[i] }
        e = c.k.next.d[i]
    }
    let i = const_add(c.k, kind, val, aux)
    let r = vreg_new(c.t, cls)
    c.t.own.d[r - VIRT()] = i + 1
    c.k.vreg.d[i] = r
    c.k.home.d[i] = home
    c.k.next.d[i] = c.k.head[h]
    c.k.head[h] = i + 1
    c.k.bnext.d[i] = c.k.bhead.d[home]
    c.k.bhead.d[home] = i + 1
    return r
}

fn const_kind(kind: int) -> int {
    if kind == KC_INT() { return MK_INT() }
    if kind == KC_FLT() { return MK_FLT() }
    if kind == KC_ADDR() { return MK_ADDR() }
    if kind == KC_SLOT() { return MK_SLOT() }
    return MK_ARG()
}

// The definition e, which hangs above instruction `at`, reads r. If that is a constant of this
// block, it goes above e unless something further up needs it already
fn const_need(mut c: A64, r: int, e: int, at: int) {
    c.s.y[e] = at
    if r < VIRT() { return }
    let o = c.t.own.d[r - VIRT()]
    if o <= 0 { return }
    let top = c.k.top.d[o - 1]
    if top >= c.sel.lo {
        let there = if (c.s.f[top] & FLOATS()) != 0 { c.s.y[top] } else { top }
        if there > at { return }
    }
    c.k.top.d[o - 1] = e
}

// Hangs the definition of a constant above its highest user in this block
fn const_place(mut c: A64, i: int) {
    let at = if c.k.top.d[i] >= c.sel.lo { c.k.top.d[i] } else { c.sel.term }
    let kind = c.k.kind.d[i]
    let d = c.k.vreg.d[i]
    let val = c.k.val.d[i]
    let aux = c.k.aux.d[i]
    c.k.home.d[i] = 0 - 1
    mut e = 0
    if kind == KC_OFFS() {
        e = mi_add(c.s, 0, RO_DN() + FLOATS() + (MK_OFFS() << KIND_SHIFT()), d, val, NONE(), NONE(), c.sel.val)
        c.s.x[e] = aux
        const_need(c, val, e, at)
    } else if kind == KC_SUM() {
        e = mi_add(c.s, enc_addr(0, 1, 0, aux >> 32), RO_DNM() + FLOATS(), d, val, aux & 0xFFFFFFFF, NONE(), c.sel.val)
        const_need(c, val, e, at)
        const_need(c, aux & 0xFFFFFFFF, e, at)
    } else {
        e = em(c, 0, RO_D() + FLOATS() + (const_kind(kind) << KIND_SHIFT()), d, NONE(), NONE(), NONE())
        c.s.x[e] = val
        c.s.y[e] = aux
    }
    c.s.a[e] = c.s.up[at]
    c.s.up[at] = e + 1
}

// Closes the constants of the current block: at its start, and at calls, so that none lives across one
fn const_close(mut c: A64) {
    mut e = c.k.bhead.d[c.sel.cur]
    c.k.bhead.d[c.sel.cur] = 0
    // Newer rows may use older ones, and the user has to be placed first
    while e != 0 {
        let i = e - 1
        e = c.k.bnext.d[i]
        const_place(c, i)
    }
}

// The cheapest block for something that needs nothing but the value v (or -1: nothing at all)
fn sl_home(c: A64, v: int, m: Ir) -> int {
    mut best = c.sel.cur
    mut f = c.b.freq.d[best]
    let def = if v < 0 { 0 - 1 } else { c.g.num.d[m.ins.blk[v]] }
    mut h = c.b.head.d[best]
    while h >= 0 {
        if def >= 0 && mb_in_loop(c.b, def, h) { return best }
        let p = c.b.before.d[h]
        if c.b.freq.d[p] < f {
            best = p
            f = c.b.freq.d[p]
        }
        h = c.b.parent.d[h]
    }
    return best
}

// ---- facts about values ----------------------------------------------------------------------
// Is the upper half of the register of this i32 zero? True for the result of every 32 bit instruction
fn sl_zero_top_seen(m: Ir, v: int, deep: int, s0: int, s1: int, s2: int, s3: int) -> bool {
    let op = m.ins.op[v]
    if op == O_PARAM() || op == O_PROJ() || op == O_UNDEF() || (op >= O_CALL() && op <= O_CALLX()) { return false }
    if op == O_TRUNC() { return m.ins.op[m.ins.a[v]] == O_ZEXT() || deep > 0 && sl_width(m, m.ins.a[v], deep - 1) <= 32 }
    if op == O_PHI() {
        if v == s0 || v == s1 || v == s2 || v == s3 { return true }
        if deep == 0 || m.ins.b[v] > 4 { return false }
        mut i = 0
        while i < m.ins.b[v] {
            if !sl_zero_top_seen(m, use_at(m, v, i), deep - 1, v, s0, s1, s2) { return false }
            i += 1
        }
    }
    return true
}

fn sl_zero_top(m: Ir, v: int, deep: int) -> bool {
    return sl_zero_top_seen(m, v, deep, 0 - 1, 0 - 1, 0 - 1, 0 - 1)
}

// Number of low bits that may be set, as far as it is known at a glance
fn sl_width(m: Ir, v: int, deep: int) -> int {
    let op = m.ins.op[v]
    let all = if m.ins.ty[v] == T_I32() { 32 } else { 64 }
    if op == O_CONST() { return 64 - clz64(if all == 32 { zext32(m.ins.x[v]) } else { m.ins.x[v] }) }
    if op == O_ICMP() || op == O_FCMP() { return 1 }
    if op == O_LOAD() {
        let f = m.ins.k[v] & 15
        if f == M_U8() { return 8 }
        if f == M_U16() { return 16 }
        if f == M_U32() { return 32 }
        return all
    }
    if op == O_ZEXT8() { return 8 }
    if op == O_ZEXT16() { return 16 }
    if op >= O_CLZ() && op <= O_POPCNT() { return 7 }
    if deep == 0 { return all }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op == O_ZEXT() || op == O_TRUNC() { return min2(32, sl_width(m, a, deep - 1)) }
    if op == O_AND() || op == O_UMIN() { return min2(sl_width(m, a, deep - 1), sl_width(m, b, deep - 1)) }
    if op == O_OR() || op == O_XOR() || op == O_UMAX() { return max2(sl_width(m, a, deep - 1), sl_width(m, b, deep - 1)) }
    if op == O_SELECT() { return max2(sl_width(m, b, deep - 1), sl_width(m, m.ins.c[v], deep - 1)) }
    if op == O_SHR() {
        if m.ins.op[b] == O_CONST() { return max2(sl_width(m, a, deep - 1) - (m.ins.x[b] & (all - 1)), 0) }
    }
    return all
}

// Number of low bits that are zero, as far as it is known at a glance
fn sl_zeros(m: Ir, v: int, deep: int) -> int {
    let op = m.ins.op[v]
    if op == O_CONST() { return ctz64(m.ins.x[v]) }
    if deep == 0 { return 0 }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op == O_SHL() && m.ins.op[b] == O_CONST() { return min2(sl_zeros(m, a, deep - 1) + (m.ins.x[b] & 31), 64) }
    if op == O_AND() { return max2(sl_zeros(m, a, deep - 1), sl_zeros(m, b, deep - 1)) }
    if op == O_OR() || op == O_XOR() || op == O_ADD() { return min2(sl_zeros(m, a, deep - 1), sl_zeros(m, b, deep - 1)) }
    return 0
}

// The value whose register also holds v: conversions that need no instruction are skipped
fn sl_root(m: Ir, v: int) -> int {
    mut r = v
    while true {
        let op = m.ins.op[r]
        let a = m.ins.a[r]
        if op == O_TRUNC() { r = a }
        else if op == O_ZEXT() && sl_zero_top(m, a, 3) { r = a }
        else if op == O_ZEXT8() && sl_width(m, a, 2) <= 8 { r = a }
        else if op == O_ZEXT16() && sl_width(m, a, 2) <= 16 { r = a }
        else if op == O_VEXT() && m.ins.x[r] == 0 && m.ins.ty[r] >= T_F32() { r = a }
        else { return r }
    }
    return r
}

// The instruction behind an operand if only this user has it and it does not run less often
// than the user, so that its work can become part of the user; -1 otherwise
fn sl_look(c: A64, m: Ir, v: int) -> int {
    mut r = v
    while true {
        if c.v.uses[r] != 1 { return 0 - 1 }
        let op = m.ins.op[r]
        if op == O_TRUNC() || (op == O_ZEXT() && sl_zero_top(m, m.ins.a[r], 3)) { r = m.ins.a[r] } else { break }
    }
    let b = c.g.num.d[m.ins.blk[r]]
    if b != c.sel.cur && c.b.freq.d[b] * 2 < c.b.freq.d[c.sel.cur] { return 0 - 1 }
    return r
}

fn is_const(m: Ir, v: int) -> bool { return m.ins.op[sl_root(m, v)] == O_CONST() }

// The number behind a constant operand, sign extended from the type of v
fn const_of(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if op == O_CONST() { return if m.ins.ty[v] == T_I32() { sext32(m.ins.x[v]) } else { m.ins.x[v] } }
    let x = const_of(m, m.ins.a[v])
    if op == O_TRUNC() { return sext32(x) }
    if op == O_ZEXT() { return zext32(x) }
    if op == O_ZEXT8() { return x & 255 }
    if op == O_ZEXT16() { return x & 65535 }
    return x
}

// Address of a slot plus a constant? Then c.at.slot and c.at.off tell it
fn sl_in_slot(mut c: A64, m: Ir, v: int) -> bool {
    mut r = v
    mut off = 0
    while m.ins.op[r] == O_ADD() {
        if !is_const(m, m.ins.b[r]) { return false }
        off = off + const_of(m, m.ins.b[r])
        r = m.ins.a[r]
    }
    if m.ins.op[r] != O_SLOT() { return false }
    c.at.slot = c.v.vr[r]
    c.at.off = off
    return true
}

// ---- operands --------------------------------------------------------------------------------------
// The register of a value; asking for it makes sure that somebody defines it
fn sl_reg(mut c: A64, m: Ir, v: int) -> int {
    let r = sl_root(m, v)
    let op = m.ins.op[r]
    let ty = m.ins.ty[r]
    if op == O_CONST() {
        if ty <= T_I64() { return sl_const(c, KC_INT(), const_of(m, v), b2i(m.ins.ty[v] == T_I64()), 0, c.sel.home) }
        if ty == T_F32() { return sl_const(c, KC_FLT(), zext32(m.ins.x[r]), 0, 1, c.sel.home) }
        return sl_const(c, KC_FLT(), m.ins.x[r], ty - T_F32(), kind_of_type(ty), c.sel.home)
    }
    if op == O_UNDEF() {
        if ty <= T_I64() { return sl_const(c, KC_INT(), 0, 1, 0, c.sel.home) }
        return sl_const(c, KC_FLT(), 0, ty - T_F32(), kind_of_type(ty), c.sel.home)
    }
    if op == O_ADDR() { return sl_const(c, KC_ADDR(), m.ins.x[r], 0, 0, c.sel.home) }
    if op == O_PARAM() {
        let at = c.ploc.d[m.ins.x[r]]
        if at < 0 { return sl_const(c, KC_ARG(), 0 - 2 - at, ty, kind_of_type(ty), c.sel.home) }
    }
    if op == O_SLOT() || op == O_ADD() {
        if sl_in_slot(c, m, r) { return sl_const(c, KC_SLOT(), c.at.slot, c.at.off, 0, c.sel.home) }
    }
    let have = c.v.vr[r]
    if have != 0 { return have }
    let t = vreg_new(c.t, kind_of_type(ty))
    c.v.vr[r] = t
    return t
}

// The same for fields where 31 means zero
fn sl_regz(mut c: A64, m: Ir, v: int) -> int {
    if m.ins.ty[v] <= T_I64() && is_const(m, v) {
        if const_of(m, v) == 0 { return XZ() }
    }
    return sl_reg(c, m, v)
}

// For lists of moves: constants need no register of their own
fn sl_any(mut c: A64, m: Ir, v: int) -> int {
    let r = sl_root(m, v)
    let op = m.ins.op[r]
    let ty = m.ins.ty[r]
    if op == O_CONST() {
        if ty <= T_I64() { return 0 - 2 - const_add(c.k, KC_INT(), const_of(m, v), b2i(m.ins.ty[v] == T_I64())) }
        return 0 - 2 - const_add(c.k, KC_FLT(), if ty == T_F32() { zext32(m.ins.x[r]) } else { m.ins.x[r] }, ty - T_F32())
    }
    if op == O_UNDEF() { return 0 - 2 - const_add(c.k, KC_UNDEF(), 0, 0) }
    if op == O_ADDR() { return 0 - 2 - const_add(c.k, KC_ADDR(), m.ins.x[r], 0) }
    if op == O_SLOT() || op == O_ADD() {
        if sl_in_slot(c, m, r) { return 0 - 2 - const_add(c.k, KC_SLOT(), c.at.slot, c.at.off) }
    }
    if op == O_PARAM() {
        let at = c.ploc.d[m.ins.x[r]]
        if at < 0 { return 0 - 2 - const_add(c.k, KC_ARG(), 0 - 2 - at, ty) }
    }
    return sl_reg(c, m, r)
}

// ---- second operands ----------------------------------------------------------------------------------
// Folds a shift or an extension into the operand v of a 32 or 64 bit instruction, result in c.fo.
// ext: extended forms exist (add, sub, cmp); otherwise rotations do (and, or, xor)
fn sl_fold(mut c: A64, m: Ir, v: int, sf: int, ext: bool) {
    c.fo.form = 0
    c.fo.val = v
    c.fo.how = 0
    c.fo.count = 0
    let r = sl_look(c, m, v)
    if r < 0 { return }
    let op = m.ins.op[r]
    let same = m.ins.ty[r] == T_I32() + sf
    if op >= O_SHL() && op <= O_ROR() && (same || (op == O_SHL() && sf == 0)) {
        if op == O_ROR() && ext { return }
        if !is_const(m, m.ins.b[r]) { return }
        let k = const_of(m, m.ins.b[r]) & (31 + 32 * b2i(m.ins.ty[r] == T_I64()))
        if k == 0 || k >= 32 + 32 * sf { return }
        c.fo.form = 1
        c.fo.val = m.ins.a[r]
        c.fo.how = op - O_SHL()
        c.fo.count = k
        if op == O_SHL() && ext && k <= 4 && sf == 1 {
            let e = sl_look(c, m, m.ins.a[r])
            if e >= 0 {
                if m.ins.op[e] == O_SEXT() || m.ins.op[e] == O_ZEXT() {
                    c.fo.form = 2
                    c.fo.val = m.ins.a[e]
                    c.fo.how = if m.ins.op[e] == O_SEXT() { 6 } else { 2 }
                }
            }
        }
        return
    }
    if !ext { return }
    if op == O_SEXT() || op == O_ZEXT() {
        if sf == 0 { return }
        c.fo.how = if op == O_SEXT() { 6 } else { 2 }
    } else if op >= O_SEXT8() && op <= O_ZEXT16() && (same || sf == 0) {
        let half = (op - O_SEXT8()) & 1
        c.fo.how = if op <= O_SEXT16() { 4 + half } else { half }
    } else {
        return
    }
    c.fo.form = 2
    c.fo.val = m.ins.a[r]
}

// op: 0 = add, 1 = adds, 2 = sub, 3 = subs, with the operand in c.fo
fn fold_add(c: A64, op: int, sf: int) -> int {
    if c.fo.form == 2 { return enc_addx(op, sf, c.fo.how, c.fo.count) }
    return enc_addr(op, sf, c.fo.how, c.fo.count)
}

// ---- comparisons -----------------------------------------------------------------------------------------
fn cc_of(cond: int) -> int {
    if cond == C_EQ() { return CC_EQ() }
    if cond == C_NE() { return CC_NE() }
    if cond == C_LT() { return CC_LT() }
    if cond == C_LE() { return CC_LE() }
    if cond == C_GT() { return CC_GT() }
    if cond == C_GE() { return CC_GE() }
    if cond == C_ULT() { return CC_LO() }
    if cond == C_ULE() { return CC_LS() }
    if cond == C_UGT() { return CC_HI() }
    return CC_HS()
}
// The condition with exchanged operands
fn cond_unsigned(cond: int) -> int { return if cond >= C_LT() && cond <= C_GE() { cond + 4 } else { cond } }

fn cmp_fits(x: int) -> bool { return addi_fits(x) || (x != 0 && addi_fits(0 - x)) }

// x < K is x <= K - 1 and so on, when only the other constant fits into the instruction
fn cmp_adjust(mut c: A64, cond: int, sf: int) -> int {
    let k = c.cm.imm
    if cmp_fits(k) || cond < C_LT() { return cond }
    let low = cond == C_LT() || cond == C_GE() || cond == C_ULT() || cond == C_UGE()
    let next = if low { k - 1 } else { k + 1 }
    if !cmp_fits(next) || (sf == 0 && next != sext32(next)) { return cond }
    // The step must not go around the end of the type
    if low && (k == (0 - 1) << (31 + 32 * sf) || k == 0) { return cond }
    if !low && k == 0 - 1 { return cond }
    c.cm.imm = next
    if cond == C_LT() { return C_LE() }
    if cond == C_LE() { return C_LT() }
    if cond == C_GT() { return C_GE() }
    if cond == C_GE() { return C_GT() }
    if cond == C_ULT() { return C_ULE() }
    if cond == C_ULE() { return C_ULT() }
    if cond == C_UGT() { return C_UGE() }
    return C_UGT()
}

// Integer comparison into c.cm; swapped operands are remembered in c.cm.flip
fn cmp_ints(mut c: A64, m: Ir, k: int, ty: int, x: int, y: int) {
    mut cond = k
    mut a = x
    mut b = y
    mut sf = b2i(ty == T_I64())
    c.cm.fp = 0
    c.cm.flip = 0
    if is_const(m, a) && !is_const(m, b) {
        a = y
        b = x
        cond = cond_swap(cond)
        c.cm.flip = 1
    }
    c.cm.konst = b2i(is_const(m, b))
    c.cm.imm = if c.cm.konst == 1 { const_of(m, b) } else { 0 }
    c.cm.orig = c.cm.imm
    let oa = m.ins.op[a]
    if sf == 1 && (oa == O_SEXT() || oa == O_ZEXT()) {
        // Both sides extended in the same way: the narrow values compare the same
        let i = c.cm.imm
        let kfits = c.cm.konst == 1 && (if oa == O_SEXT() { i == sext32(i) && (cond < C_ULT() || i >= 0) } else { i == zext32(i) })
        if m.ins.op[b] == oa || kfits {
            if oa == O_ZEXT() { cond = cond_unsigned(cond) }
            a = m.ins.a[a]
            if c.cm.konst == 1 { c.cm.imm = sext32(i) } else { b = m.ins.a[b] }
            sf = 0
        }
    }
    if c.cm.konst == 1 { cond = cmp_adjust(c, cond, sf) }
    c.cm.a = a
    c.cm.b = b
    c.cm.sf = sf
    c.cm.cc = cc_of(cond)
}

fn cmp_floats(mut c: A64, m: Ir, k: int, ty: int, x: int, y: int) {
    let zero = if ty == T_F64() { 0 - 1 } else { 0xFFFFFFFF }
    let swap = m.ins.op[x] == O_CONST() && ((m.ins.x[x] << 1) & zero) == 0
    let cond = if swap { cond_swap(k) } else { k }
    c.cm.a = if swap { y } else { x }
    c.cm.b = if swap { x } else { y }
    c.cm.flip = b2i(swap)
    c.cm.konst = b2i(m.ins.op[c.cm.b] == O_CONST() && ((m.ins.x[c.cm.b] << 1) & zero) == 0)
    c.cm.imm = 0
    c.cm.orig = 0
    c.cm.sf = ty - T_F32()
    c.cm.fp = 1
    // The conditions that are false when one side is not a number
    c.cm.cc = if cond == C_LT() { CC_MI() } else if cond == C_LE() { CC_LS() } else { cc_of(cond) }
}

// The comparison a value stands for; any other value is compared with zero
fn cmp_load(mut c: A64, m: Ir, v: int) {
    let op = m.ins.op[v]
    let k = m.ins.k[v]
    if op == O_ICMP() { cmp_ints(c, m, k & 255, k >> 8, m.ins.a[v], m.ins.b[v]) }
    else if op == O_FCMP() { cmp_floats(c, m, k & 255, k >> 8, m.ins.a[v], m.ins.b[v]) }
    else {
        c.cm.a = v
        c.cm.b = v
        c.cm.flip = 0
        c.cm.konst = 1
        c.cm.imm = 0
        c.cm.orig = 0
        c.cm.sf = b2i(m.ins.ty[v] == T_I64())
        c.cm.fp = 0
        c.cm.cc = CC_NE()
    }
}

// The flags of an addition or a subtraction u may tell the result of comparison v as well:
// x + y carries when it is below x, and x - y compares x with y. The condition for that, or -1
fn shared_code(m: Ir, u: int, v: int) -> int {
    let cond = m.ins.k[v] & 255
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let x = m.ins.a[u]
    let y = m.ins.b[u]
    let k = if is_const(m, y) { const_of(m, y) } else { 0 }
    if is_const(m, y) && !(k != 0 && cmp_fits(k)) { return 0 - 1 }
    let sub = m.ins.op[u] == O_SUB()
    if a == x && k != 0 && is_const(m, b) {
        // Adding -k is the same as subtracting k, for the flags as well
        return if const_of(m, b) == (if sub { k } else { 0 - k }) { cc_of(cond) } else { 0 - 1 }
    }
    if sub { return if a == x && b == y { cc_of(cond) } else { 0 - 1 } }
    if a == u && (b == x || b == y) && (cond == C_ULT() || cond == C_UGE()) { return if cond == C_ULT() { CC_HS() } else { CC_LO() } }
    if b == u && (a == x || a == y) && (cond == C_UGT() || cond == C_ULE()) { return if cond == C_UGT() { CC_HS() } else { CC_LO() } }
    return 0 - 1
}

// Does anything between u and the instruction that is made now need u?
fn shared_free(c: A64, m: Ir, u: int, v: int) -> bool {
    mut w = m.ins.nx[u]
    while w != c.sel.val {
        if w != v {
            mut i = n_uses(m, w) - 1
            while i >= 0 {
                if use_at(m, w, i) == u { return false }
                i -= 1
            }
        }
        w = m.ins.nx[w]
    }
    return true
}

// Checked u32 addition: adds w, w, #imm/w sets C=1 iff x + y >= 2^32.
// Only used for O_CHK where the overflow branch traps immediately without reading the 64-bit result.
fn shared_u32_code(m: Ir, u: int, v: int) -> int {
    if m.ins.op[u] != O_ADD() || m.ins.ty[u] != T_I64() || (m.ins.k[v] >> 8) != T_I64() { return 0 - 1 }
    if m.ins.a[v] != u || !is_const(m, m.ins.b[v]) { return 0 - 1 }
    let cond = m.ins.k[v] & 255
    let lim = const_of(m, m.ins.b[v])
    let ok = ((cond == C_ULT() || cond == C_UGE()) && lim == 4294967296) || ((cond == C_ULE() || cond == C_UGT()) && lim == 4294967295)
    if !ok { return 0 - 1 }
    if sl_width(m, m.ins.a[u], 3) > 32 { return 0 - 1 }
    let y = m.ins.b[u]
    if is_const(m, y) {
        let k = const_of(m, y)
        if k <= 0 || !addi_fits(k) { return 0 - 1 }
    } else if sl_width(m, y, 3) > 32 {
        return 0 - 1
    }
    if cond == C_ULT() || cond == C_ULE() { return CC_LO() }
    return CC_HS()
}

// Looks for such an instruction in front of the user of comparison v; it is then made
// where the comparison would stand
fn cmp_shared(mut c: A64, m: Ir, v: int) {
    c.cm.via = 0
    if m.ins.op[v] != O_ICMP() || c.v.uses[v] != 1 { return }
    let is_chk = m.ins.op[c.sel.val] == O_CHK()
    mut u = m.ins.pv[c.sel.val]
    mut left = 24
    while u >= 0 && left > 0 {
        let op = m.ins.op[u]
        let r = c.v.vr[u]
        if (op == O_ADD() || op == O_SUB()) && r != 0 && m.ins.ty[u] == m.ins.k[v] >> 8 && c.v.mate[u] == 0 {
            if c.t.own.d[r - VIRT()] <= 0 {
                let cc = shared_code(m, u, v)
                if cc >= 0 {
                    if shared_free(c, m, u, v) {
                        c.cm.via = u + 1
                        c.cm.cc = cc
                    }
                    return
                }
                if is_chk && op == O_ADD() {
                    let cc32 = shared_u32_code(m, u, v)
                    if cc32 >= 0 {
                        if shared_free(c, m, u, v) {
                            c.cm.via = 0 - 1 - u
                            c.cm.cc = cc32
                        }
                        return
                    }
                }
            }
        }
        u = m.ins.pv[u]
        left -= 1
    }
}

fn em_shared(mut c: A64, m: Ir) {
    let narrow = c.cm.via < 0
    let u = if narrow { 0 - 1 - c.cm.via } else { c.cm.via - 1 }
    let sf = if narrow { 0 } else { b2i(m.ins.ty[u] == T_I64()) }
    let op = if m.ins.op[u] == O_ADD() { 1 } else { 3 }
    let y = m.ins.b[u]
    c.v.mate[u] = DONE()
    if is_const(m, y) {
        let k = const_of(m, y)
        em(c, enc_addi(if k > 0 { op } else { 4 - op }, sf, if k > 0 { k } else { 0 - k }), RO_DN() + RO_FSET(), c.v.vr[u], sl_reg(c, m, m.ins.a[u]), NONE(), NONE())
        return
    }
    let n = sl_reg(c, m, m.ins.a[u])
    em(c, enc_addr(op, sf, 0, 0), RO_DNM() + RO_FSET(), c.v.vr[u], n, sl_reg(c, m, y), NONE())
}

// Flags for which a condition does not hold
fn flags_against(cc: int) -> int {
    if cc == CC_NE() || cc == CC_GT() { return 4 }
    if cc == CC_LO() || cc == CC_LS() { return 2 }
    if cc == CC_PL() || cc == CC_GE() { return 8 }
    if cc == CC_VC() { return 1 }
    return 0
}

// The instruction for c.cm goes to c.te. under = condition under which it runs (always, or
// after an earlier comparison), want = condition that must fail when it does not run
fn cmp_word(mut c: A64, m: Ir, under: int, want: int) {
    let a = c.cm.a
    let b = c.cm.b
    let sf = c.cm.sf
    let imm = c.cm.imm
    let konst = c.cm.konst == 1
    let nzcv = flags_against(want)
    c.te.m = NONE()
    c.te.f = RO_N() + RO_FSET()
    if c.cm.fp == 1 {
        c.te.n = sl_reg(c, m, a)
        if under == CC_AL() && konst {
            c.te.w = enc_fcmp(sf, 1)
            return
        }
        c.te.m = sl_reg(c, m, b)
        c.te.f = RO_N() + RO_M() + RO_FSET()
        c.te.w = if under == CC_AL() { enc_fcmp(sf, 0) } else { enc_fccmp(sf, under, nzcv) }
        return
    }
    if under != CC_AL() {
        c.te.n = sl_reg(c, m, a)
        if konst && imm > 0 - 32 && imm < 32 {
            c.te.w = enc_ccmp(b2i(imm < 0), sf, if imm < 0 { 0 - imm } else { imm }, under, nzcv)
            return
        }
        c.te.m = if konst { sl_const(c, KC_INT(), imm, sf, 0, c.sel.home) } else { sl_reg(c, m, b) }
        c.te.f = RO_N() + RO_M() + RO_FSET()
        c.te.w = enc_ccmp(0, sf, 0 - 1, under, nzcv)
        return
    }
    if konst {
        if imm == 0 {
            if cmp_tst(c, m, a, sf) { return }
        }
        if cmp_fits(imm) {
            c.te.n = sl_reg(c, m, a)
            c.te.w = if imm >= 0 { enc_addi(3, sf, imm) + 31 } else { enc_addi(1, sf, 0 - imm) + 31 }
            return
        }
        c.te.n = sl_reg(c, m, a)
        c.te.m = sl_const(c, KC_INT(), imm, sf, 0, c.sel.home)
        c.te.w = enc_addr(3, sf, 0, 0) + 31
    } else {
        sl_fold(c, m, b, sf, true)
        c.te.w = fold_add(c, 3, sf) + 31
        c.te.m = sl_reg(c, m, c.fo.val)
        c.te.n = sl_reg(c, m, a)
    }
    c.te.f = RO_N() + RO_M() + RO_FSET()
}

// (x & y) against zero needs only tst; the flags say the same for all signed conditions
fn cmp_tst(mut c: A64, m: Ir, v: int, sf: int) -> bool {
    if c.cm.cc == CC_HI() || c.cm.cc == CC_LS() || c.cm.cc == CC_HS() || c.cm.cc == CC_LO() { return false }
    mut r = sl_look(c, m, v)
    if r < 0 {
        // Several want x & number: the test alone takes as long as the comparison would, and does not wait for the result
        if m.ins.op[v] != O_AND() { return false }
        if !is_const(m, m.ins.b[v]) || is_const(m, m.ins.a[v]) { return false }
        if logic_code(const_of(m, m.ins.b[v]), sf) < 0 { return false }
        r = v
    }
    if m.ins.op[r] != O_AND() || m.ins.ty[r] != T_I32() + sf { return false }
    let x = m.ins.a[r]
    let y = m.ins.b[r]
    if is_const(m, y) {
        let code = logic_code(const_of(m, y), sf)
        if code >= 0 {
            c.te.w = enc_logi(3, sf, code) + 31
            c.te.n = sl_reg(c, m, x)
            return true
        }
    }
    sl_fold(c, m, y, sf, false)
    c.te.w = enc_logr(3, 0, sf, c.fo.how, c.fo.count) + 31
    c.te.m = sl_reg(c, m, c.fo.val)
    c.te.n = sl_reg(c, m, x)
    c.te.f = RO_N() + RO_M() + RO_FSET()
    return true
}

// ---- conditions made of several comparisons: cmp, ccmp, ccmp, one branch --------------------------------------
fn NODE_LEAF() -> int { return 0 }
fn NODE_AND() -> int { return 1 }
fn NODE_OR() -> int { return 2 }
fn NODE_NOT() -> int { return 3 }

// What a condition is at its top; inner parts must have no other user
fn cond_node(c: A64, m: Ir, v: int, top: bool) -> int {
    let op = m.ins.op[v]
    if !top && c.v.uses[v] != 1 { return NODE_LEAF() }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op == O_AND() || op == O_OR() {
        if sl_width(m, a, 3) > 1 || sl_width(m, b, 3) > 1 { return NODE_LEAF() }
        return if op == O_AND() { NODE_AND() } else { NODE_OR() }
    }
    if op == O_XOR() && is_const(m, b) {
        if const_of(m, b) == 1 && sl_width(m, a, 3) <= 1 { return NODE_NOT() }
    }
    if op == O_ICMP() && is_const(m, b) {
        if (m.ins.k[v] & 255) == C_EQ() && const_of(m, b) == 0 && sl_width(m, a, 3) <= 1 { return NODE_NOT() }
    }
    return NODE_LEAF()
}

// "all of" after moving the negation inside? "any of" is the opposite of "all of" the opposites
fn cond_all(node: int, neg: int) -> bool { return node == NODE_AND() && neg == 0 || node == NODE_OR() && neg == 1 }

// Can a chain of conditional comparisons express it? A part that is "any of" can only stand first
fn cond_ok(c: A64, m: Ir, v: int, neg: int, first: bool, top: bool, deep: int) -> bool {
    let node = cond_node(c, m, v, top)
    if node == NODE_LEAF() { return true }
    if deep == 0 { return false }
    let a = m.ins.a[v]
    if node == NODE_NOT() { return cond_ok(c, m, a, 1 - neg, first, false, deep - 1) }
    if !cond_all(node, neg) {
        if !first { return false }
        return cond_ok(c, m, v, 1 - neg, true, top, deep - 1)
    }
    let b = m.ins.b[v]
    if cond_ok(c, m, b, neg, false, false, deep - 1) { return cond_ok(c, m, a, neg, first, false, deep - 1) }
    return cond_ok(c, m, a, neg, false, false, deep - 1) && cond_ok(c, m, b, neg, first, false, deep - 1)
}

fn cond_b_last(c: A64, m: Ir, v: int, neg: int) -> bool { return cond_ok(c, m, m.ins.b[v], neg, false, false, 6) }

// The machine condition that tells after the chain whether v (or its opposite) holds
fn cond_code(mut c: A64, m: Ir, v: int, neg: int, top: bool) -> int {
    let node = cond_node(c, m, v, top)
    if node == NODE_LEAF() {
        cmp_load(c, m, v)
        return c.cm.cc ^ neg
    }
    if node == NODE_NOT() { return cond_code(c, m, m.ins.a[v], 1 - neg, false) }
    if !cond_all(node, neg) { return cond_code(c, m, v, 1 - neg, top) ^ 1 }
    if cond_b_last(c, m, v, neg) { return cond_code(c, m, m.ins.b[v], neg, false) }
    return cond_code(c, m, m.ins.a[v], neg, false)
}

// Emits the chain. under = condition of the comparison in front, CC_AL when there is none
fn cond_emit(mut c: A64, m: Ir, v: int, neg: int, under: int, top: bool) {
    let node = cond_node(c, m, v, top)
    if node == NODE_LEAF() {
        cmp_load(c, m, v)
        cmp_word(c, m, under, c.cm.cc ^ neg)
        em(c, c.te.w, c.te.f + (if under == CC_AL() { 0 } else { RO_FUSE() }), NONE(), c.te.n, c.te.m, NONE())
    } else if node == NODE_NOT() {
        cond_emit(c, m, m.ins.a[v], 1 - neg, under, false)
    } else if !cond_all(node, neg) {
        cond_emit(c, m, v, 1 - neg, under, top)
    } else {
        let last = cond_b_last(c, m, v, neg)
        let x = if last { m.ins.a[v] } else { m.ins.b[v] }
        let y = if last { m.ins.b[v] } else { m.ins.a[v] }
        let link = cond_code(c, m, x, neg, false)
        cond_emit(c, m, y, neg, link, false)
        cond_emit(c, m, x, neg, under, false)
    }
}

// Is it worth a chain: a comparison somewhere below that nobody else needs as a number
fn cond_chain(c: A64, m: Ir, v: int) -> bool {
    let node = cond_node(c, m, v, true)
    if node == NODE_LEAF() { return false }
    if !cond_ok(c, m, v, 0, true, true, 6) { return false }
    let a = m.ins.a[v]
    let oa = m.ins.op[a]
    if node == NODE_NOT() { return oa == O_ICMP() || oa == O_FCMP() || cond_node(c, m, a, false) != NODE_LEAF() }
    let ob = m.ins.op[m.ins.b[v]]
    return oa == O_ICMP() || oa == O_FCMP() || ob == O_ICMP() || ob == O_FCMP()
}

// A truncation keeps its own type: only the lower half counts
fn cond_root(m: Ir, v: int) -> int {
    let r = sl_root(m, v)
    return if m.ins.ty[r] == m.ins.ty[v] { r } else { v }
}

// Condition of a select or cset: its code now, its instructions after the user has been emitted
fn sl_cond(mut c: A64, m: Ir, v: int) -> int {
    let r = cond_root(m, v)
    c.cm.via = 0
    if cond_chain(c, m, r) { return cond_code(c, m, r, 0, true) }
    cmp_load(c, m, r)
    cmp_shared(c, m, r)
    return c.cm.cc
}
fn sl_cond_emit(mut c: A64, m: Ir, v: int) {
    if c.cm.via != 0 {
        em_shared(c, m)
        return
    }
    let r = cond_root(m, v)
    if cond_chain(c, m, r) {
        cond_emit(c, m, r, 0, CC_AL(), true)
        return
    }
    cmp_load(c, m, r)
    cmp_word(c, m, CC_AL(), CC_AL())
    em(c, c.te.w, c.te.f, NONE(), c.te.n, c.te.m, NONE())
}

// ---- tests that branch ---------------------------------------------------------------------------------------------
// One bit or one register decides: cbz, tbz. The word goes to c.te with the register in field d; true if it was possible
fn sl_direct(mut c: A64, m: Ir) -> bool {
    if c.cm.fp == 1 || c.cm.konst == 0 { return false }
    let a = c.cm.a
    let cc = c.cm.cc
    let sf = c.cm.sf
    let top = 31 + 32 * sf
    c.te.n = NONE()
    c.te.m = NONE()
    c.te.f = RO_DR()
    if c.cm.imm == 0 {
        if cc == CC_LT() || cc == CC_GE() { return sl_direct_sign(c, m, a, top, b2i(cc == CC_LT())) }
        if cc == CC_LS() || cc == CC_HI() { c.cm.cc = if cc == CC_LS() { CC_EQ() } else { CC_NE() } }
        if c.cm.cc > CC_NE() { return false }
        return sl_direct_zero(c, m, a, sf, c.cm.cc)
    }
    if c.cm.imm == 0 - 1 && (cc == CC_GT() || cc == CC_LE()) {
        c.te.w = enc_tbz(b2i(cc == CC_LE()), top)
        c.te.d = sl_reg(c, m, a)
        return true
    }
    if cc > CC_NE() { return false }
    // (x & bit) == bit
    let r = sl_look(c, m, a)
    if r < 0 { return false }
    if m.ins.op[r] != O_AND() || !is_const(m, m.ins.b[r]) { return false }
    let mask = const_of(m, m.ins.b[r])
    if mask != c.cm.imm || log2_of(if sf == 0 { zext32(mask) } else { mask }) < 0 { return false }
    return sl_direct_bit(c, m, m.ins.a[r], log2_of(if sf == 0 { zext32(mask) } else { mask }), 1 - cc)
}

// The sign of an extended or shifted number is a bit of the number itself
fn sl_direct_sign(mut c: A64, m: Ir, a: int, top: int, nz: int) -> bool {
    mut v = a
    mut bit = top
    let r = sl_look(c, m, a)
    if r >= 0 && m.ins.ty[r] == m.ins.ty[a] {
        let op = m.ins.op[r]
        let k = shift_of(m, r, O_SHL(), m.ins.ty[r])
        if op == O_SEXT8() || op == O_SEXT16() || k > 0 {
            v = m.ins.a[r]
            bit = if k > 0 { top - k } else if op == O_SEXT8() { 7 } else { 15 }
        }
    }
    c.te.w = enc_tbz(nz, bit)
    c.te.d = sl_reg(c, m, v)
    return true
}

fn sl_direct_zero(mut c: A64, m: Ir, a: int, sf: int, nz: int) -> bool {
    let r = sl_look(c, m, a)
    if r >= 0 {
        if m.ins.op[r] == O_AND() {
            if is_const(m, m.ins.b[r]) {
                let mask = const_of(m, m.ins.b[r])
                let bit = log2_of(if sf == 0 { zext32(mask) } else { mask })
                if bit >= 0 { return sl_direct_bit(c, m, m.ins.a[r], bit, nz) }
            }
            // tst + b is as short as and + cbz and needs no register
            return false
        }
    }
    c.te.w = enc_cbz(nz, sf)
    c.te.d = sl_reg(c, m, a)
    return true
}

// Tests one bit, also through a shift in front
fn sl_direct_bit(mut c: A64, m: Ir, x: int, bit: int, nz: int) -> bool {
    mut v = x
    mut b = bit
    let r = sl_look(c, m, x)
    if r >= 0 {
        if (m.ins.op[r] == O_SHR() || m.ins.op[r] == O_SAR()) && is_const(m, m.ins.b[r]) {
            let top = if m.ins.ty[r] == T_I64() { 63 } else { 31 }
            let k = const_of(m, m.ins.b[r]) & top
            if b + k <= top {
                v = m.ins.a[r]
                b += k
            }
        }
    }
    c.te.w = enc_tbz(nz, b)
    c.te.d = sl_reg(c, m, v)
    return true
}

// Emits "go away if v is true" (neg = 1: false) as instruction `kind`; returns its row
fn sl_branch(mut c: A64, m: Ir, v: int, neg: int, kind: int) -> int {
    let r = cond_root(m, v)
    let k = kind << KIND_SHIFT()
    if cond_chain(c, m, r) {
        let cc = cond_code(c, m, r, 0, true) ^ neg
        let i = em(c, 0, RO_FUSE() + k, NONE(), NONE(), NONE(), NONE())
        c.s.x[i] = cc
        cond_emit(c, m, r, 0, CC_AL(), true)
        return i
    }
    mut n = neg
    mut t = r
    while cond_node(c, m, t, false) == NODE_NOT() {
        t = cond_root(m, m.ins.a[t])
        n = 1 - n
    }
    cmp_load(c, m, t)
    cmp_shared(c, m, t)
    if c.cm.via != 0 {
        // Keep the low word available to the overflow stub. No extra
        // instruction is needed on the successful path.
        let carry = c.cm.via < 0 && (c.cm.cc ^ n) == CC_HS() && kind == MK_CHK()
        let low = if carry { c.v.vr[0 - 1 - c.cm.via] } else { NONE() }
        let i = em(c, 0, RO_FUSE() + k + (if carry { RO_N() } else { 0 }), NONE(), low, NONE(), NONE())
        if carry { c.s.y[i] = 2 }
        c.s.x[i] = c.cm.cc ^ n
        em_shared(c, m)
        return i
    }
    return sl_branch_cm(c, m, n, k)
}

// The same for the comparison in c.cm
fn sl_branch_cm(mut c: A64, m: Ir, neg: int, k: int) -> int {
    if sl_direct(c, m) {
        let i = em(c, c.te.w ^ (neg << 24), RO_DR() + k, c.te.d, NONE(), NONE(), NONE())
        c.s.y[i] = 1
        return i
    }
    if c.cm.fp == 0 && c.cm.konst == 1 && !cmp_fits(c.cm.imm) {
        let pow = if c.cm.cc == CC_LO() || c.cm.cc == CC_HS() { c.cm.imm } else if c.cm.cc == CC_LS() || c.cm.cc == CC_HI() { c.cm.imm + 1 } else { 0 }
        if pow > 0 && (pow & (pow - 1)) == 0 && (c.cm.sf == 1 || pow < 4294967296) {
            let code = logic_code(0 - pow, c.cm.sf)
            if code >= 0 {
                let i = em(c, enc_logi(3, c.cm.sf, code) + 31, RO_N() + RO_FSET() + k, NONE(), sl_reg(c, m, c.cm.a), NONE(), NONE())
                c.s.x[i] = (if c.cm.cc == CC_LO() || c.cm.cc == CC_LS() { CC_EQ() } else { CC_NE() }) ^ neg
                return i
            }
        }
    }
    let cc = c.cm.cc ^ neg
    cmp_word(c, m, CC_AL(), CC_AL())
    let i = em(c, c.te.w, c.te.f + k, NONE(), c.te.n, c.te.m, NONE())
    c.s.x[i] = cc
    return i
}

// ---- checks ----------------------------------------------------------------------------------------------------------
fn chk_new(mut c: A64, site: int) -> int {
    ints_push(c.q.lside, 0)
    ints_push(c.q.lform, 0)
    ints_push(c.q.lval, 0)
    ints_push(c.q.rside, 0)
    ints_push(c.q.rform, 0)
    ints_push(c.q.rval, 0)
    ints_push(c.q.undo, 0)
    return ints_push(c.q.site, site)
}

// Notes for the message which field of instruction i holds the operands that were compared
fn check_sides(mut c: A64, q: int, i: int, form: int, right: int) {
    let direct = c.s.y[i] == 1
    c.q.lside.d[q] = if direct { 4 } else { 1 }
    c.q.lform.d[q] = form
    if right == 0 {
        c.q.rside.d[q] = 3
        c.q.rform.d[q] = L_CONST()
        c.q.rval.d[q] = c.cm.orig
    } else {
        c.q.rside.d[q] = 2
        c.q.rform.d[q] = form
    }
    if c.cm.flip == 1 {
        let s = c.q.lside.d[q]
        let f = c.q.lform.d[q]
        c.q.lside.d[q] = c.q.rside.d[q]
        c.q.lform.d[q] = c.q.rform.d[q]
        c.q.lval.d[q] = c.q.rval.d[q]
        c.q.rside.d[q] = s
        c.q.rform.d[q] = f
        c.q.rval.d[q] = 0
    }
}

// Traps unless v holds
fn sl_chk(mut c: A64, m: Ir, v: int, site: int) {
    let q = chk_new(c, site)
    let i = sl_branch(c, m, v, 1, MK_CHK())
    c.s.a[i] = q
    let op = m.ins.op[cond_root(m, v)]
    if (op == O_ICMP() || op == O_FCMP()) && !site_is_total(m, site) {
        sl_chk_sides(c, m, q, i)
        // A checked integer conversion compares x with its truncated and
        // extended copy. Folding the extension into CMP changes operand M,
        // but the full original value is still in N on the failing edge.
        if site >= 0 && site < m.sites.kind.n && m.sites.kind.d[site] == 6 && op == O_ICMP() {
            let cmp = cond_root(m, v)
            let x = m.ins.a[cmp]
            if m.ins.ty[x] == T_I64() && (c.s.f[i] & RO_N()) != 0 && c.s.n[i] == c.v.vr[sl_root(m, x)] {
                c.q.lside.d[q] = 1
                c.q.lform.d[q] = L_X()
            }
        }
        check_bound(c.q, m, q, cond_root(m, v), site)
    }
}

// The bound of a part as the program has written it, see site_bound
fn check_bound(mut t: Checks, m: Ir, q: int, cmp: int, site: int) {
    let how = site_bound(m, cmp, site)
    if how == 2 { return }
    if (how >> 1) != 1 {
        t.rside.d[q] = 3
        t.rform.d[q] = L_CONST()
        t.rval.d[q] = m.ins.x[m.ins.b[cmp]] + (how >> 1) - 1
    }
    if (how & 1) == 0 { return }
    let side = t.lside.d[q]
    let form = t.lform.d[q]
    let val = t.lval.d[q]
    t.lside.d[q] = t.rside.d[q]
    t.lform.d[q] = t.rform.d[q]
    t.lval.d[q] = t.rval.d[q]
    t.rside.d[q] = side
    t.rform.d[q] = form
    t.rval.d[q] = val
}

fn sl_chk_sides(mut c: A64, m: Ir, q: int, i: int) {
    if c.s.w[i] == 0 { return }
    let form = if c.cm.fp == 1 { if c.cm.sf == 1 { L_D() } else { L_S() } } else if c.cm.sf == 1 { L_X() } else { L_W() }
    // Shifted or extended operands and tests of single bits do not show the value itself
    let direct = c.s.y[i] == 1
    if direct && c.s.d[i] != c.v.vr[sl_root(m, c.cm.a)] { return }
    if !direct {
        if c.s.n[i] != c.v.vr[sl_root(m, c.cm.a)] { return }
        if c.cm.konst == 0 && c.s.m[i] != c.v.vr[sl_root(m, c.cm.b)] && !is_const(m, c.cm.b) { return }
    }
    check_sides(c, q, i, form, 1 - c.cm.konst)
    // Zero as part of a comparison of floats: a row of the table knows whole numbers only
    if c.cm.fp == 1 && c.cm.konst == 1 { if c.q.lside.d[q] == 3 { c.q.lside.d[q] = 0 } else { c.q.rside.d[q] = 0 } }
}

fn sl_chkidx(mut c: A64, m: Ir, i: int, n: int, site: int) {
    let q = chk_new(c, site)
    cmp_ints(c, m, C_ULT(), T_I64(), i, n)
    let e = sl_branch_cm(c, m, 1, MK_CHK() << KIND_SHIFT())
    c.s.a[e] = q
    sl_chk_sides(c, m, q, e)
    // Numbers have no register to look into
    if is_const(m, i) { c.q.lside.d[q] = 3 ; c.q.lform.d[q] = L_CONST() ; c.q.lval.d[q] = const_of(m, i) }
    if is_const(m, n) { c.q.rside.d[q] = 3 ; c.q.rform.d[q] = L_CONST() ; c.q.rval.d[q] = const_of(m, n) }
}

