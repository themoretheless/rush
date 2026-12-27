// Choice of x86-64 instructions, in the way of a64sel.r: blocks from the last to the first, every block from its end
// to its start, code appended in reverse. What is different here: an operand can come from memory, so a load that only
// one instruction needs becomes part of it; most instructions change the flags, so nothing but moves, lea and the
// shifts of BMI2 may stand between a comparison and what reads its flags.

// ---- emitting ------------------------------------------------------------------------
fn xtouch(mut c: X64, r: int, e: int) {
    if r < VIRT() { return }
    let o = c.t.own.d[r - VIRT()]
    if o > 0 { c.k.top.d[o - 1] = e }
    if o < 0 { c.sink.d[0 - 2 * o - 1] = e }
}

fn xem(mut c: X64, w: int, f: int, d: int, n: int, m: int, a: int) -> int {
    let e = xi_add(c.s, w, f, d, n, m, a, c.sel.val)
    xtouch(c, n, e)
    xtouch(c, m, e)
    xtouch(c, a, e)
    return e
}

// r/m is the memory c.at tells
fn xem_mem(mut c: X64, w: int, f: int, d: int, n: int, a: int) -> int {
    let e = xi_add(c.s, w, f + XR_MEM(), d, n, c.at.base, a, c.sel.val)
    c.s.i[e] = c.at.index
    c.s.k[e] = c.at.scale + (c.at.space << 4)
    c.s.x[e] = c.at.off
    c.s.r[e] = c.at.ref
    xtouch(c, n, e)
    xtouch(c, c.at.base, e)
    xtouch(c, c.at.index, e)
    xtouch(c, a, e)
    return e
}

// r/m is what xl_arg has found
fn xem_arg(mut c: X64, w: int, f: int, d: int, n: int, a: int) -> int {
    if c.ar.mem == 1 { return xem_mem(c, w, f, d, n, a) }
    return xem(c, w, f + XR_M() + XR_MOK(), d, n, c.ar.reg, a)
}

fn xem_copy(mut c: X64, d: int, n: int) -> int { return xem(c, 0, XR_DN() + xk_of(XK_COPY()), d, n, NONE(), NONE()) }
// A copy that also clears the upper half, as every 32 bit operation does
fn xem_movw(mut c: X64, d: int, n: int) -> int { return xem(c, XW_MOV() + XP_D(), XR_DM() + XR_MOK(), d, NONE(), n, NONE()) }
fn xem_mov(mut c: X64, sf: int, d: int, n: int) -> int { return if sf == 1 { xem_copy(c, d, n) } else { xem_movw(c, d, n) } }
fn xem_int(mut c: X64, d: int, x: int, sf: int) {
    let e = xem(c, 0, XR_D() + xk_of(XK_INT()), d, NONE(), NONE(), NONE())
    c.s.x[e] = x
    c.s.y[e] = sf
}
// d = n + x without a word about the flags
fn xem_addi(mut c: X64, d: int, n: int, x: int, sf: int) {
    let e = xem(c, 0, XR_DN() + xk_of(XK_ADDI()), d, n, NONE(), NONE())
    c.s.x[e] = x
    c.s.y[e] = sf
}
// d = the address in c.at
fn xem_lea(mut c: X64, d: int, sf: int) {
    let e = xem_mem(c, 0, XR_D() + xk_of(XK_LEA()), d, NONE(), NONE())
    c.s.y[e] = sf
}
// Two operands, d takes the place of n
fn xem_two(mut c: X64, w: int, f: int, d: int, n: int, m: int) -> int {
    return xem(c, w + XP_D(), f + XR_DNM() + XR_TIE() + XR_FSET() + XR_MOK(), d, n, m, NONE())
}
// d = n op number; w has the operation in the field reg
fn xem_twoi(mut c: X64, w: int, d: int, n: int, x: int) -> int {
    let e = xem(c, w, XR_DN() + XR_TIE() + XR_RMD() + XR_FSET() + XR_IMM(), d, n, NONE(), NONE())
    c.s.y[e] = x
    return e
}
fn xem_one(mut c: X64, w: int, f: int, d: int, n: int) -> int { return xem(c, w, f + XR_DN() + XR_TIE() + XR_RMD(), d, n, NONE(), NONE()) }
fn xem_shift(mut c: X64, op: int, sf: int, d: int, n: int, count: int) {
    let e = xem(c, 0, XR_DN() + XR_FSET() + xk_of(XK_SHI()), d, n, NONE(), NONE())
    c.s.y[e] = count
    c.s.q[e] = op + (sf << 3)
}

fn xnew(mut c: X64) -> int { return vreg_new(c.t, 0) }
fn xnew_f(mut c: X64) -> int { return vreg_new(c.t, 1) }
fn xnew_v(mut c: X64) -> int { return vreg_new(c.t, 2) }

// ---- constants in registers ---------------------------------------------------------------
// The register that holds a constant in block `home`; its definition is placed when that block is finished
fn xl_const(mut c: X64, kind: int, val: int, aux: int, cls: int, home: int) -> int {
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
fn xl_int(mut c: X64, x: int, sf: int) -> int { return xl_const(c, KC_INT(), x, sf, 0, c.sel.home) }

// The definition e, which hangs above instruction `at`, reads r: see const_need in a64sel.r
fn xconst_need(mut c: X64, r: int, e: int, at: int) {
    if r < VIRT() { return }
    let o = c.t.own.d[r - VIRT()]
    if o <= 0 { return }
    let top = c.k.top.d[o - 1]
    if top >= c.sel.lo {
        let there = if (c.s.f[top] & XFLOATS()) != 0 { c.s.q[top] } else { top }
        if there > at { return }
    }
    c.k.top.d[o - 1] = e
}

// Hangs the definition of a constant above its highest user in this block. Above an end with several branches it
// has to stand in front of all of them: any way out may need it
fn xconst_place(mut c: X64, i: int) {
    mut at = if c.k.top.d[i] >= c.sel.lo { c.k.top.d[i] } else { c.sel.term }
    if (c.s.f[at] & XFLOATS()) == 0 { at = max2(at, c.sel.term) }
    let kind = c.k.kind.d[i]
    let d = c.k.vreg.d[i]
    let val = c.k.val.d[i]
    let aux = c.k.aux.d[i]
    c.k.home.d[i] = 0 - 1
    mut e = 0
    if kind == KC_OFFS() {
        e = xi_add(c.s, 0, XR_DN() + XFLOATS() + xk_of(XK_ADDI()), d, val, NONE(), NONE(), c.sel.val)
        c.s.x[e] = aux
        c.s.y[e] = 1
        xconst_need(c, val, e, at)
    } else if kind == KC_SUM() {
        let x = aux & 0xFFFFFFFF
        e = xi_add(c.s, 0, XR_D() + XR_MEM() + XFLOATS() + xk_of(XK_LEA()), d, NONE(), val, NONE(), c.sel.val)
        c.s.i[e] = x
        c.s.k[e] = aux >> 32
        c.s.y[e] = 1
        xconst_need(c, val, e, at)
        xconst_need(c, x, e, at)
    } else {
        e = xi_add(c.s, 0, XR_D() + XFLOATS() + xk_of(XK_INT() + kind), d, NONE(), NONE(), NONE(), c.sel.val)
        c.s.x[e] = val
        c.s.y[e] = aux
    }
    c.s.q[e] = at
    c.s.nx[e] = c.s.up[at]
    c.s.up[at] = e + 1
}

// Closes the constants of the current block: at its start, and at calls, so that none lives across one
fn xconst_close(mut c: X64) {
    mut e = c.k.bhead.d[c.sel.cur]
    c.k.bhead.d[c.sel.cur] = 0
    while e != 0 {
        let i = e - 1
        e = c.k.bnext.d[i]
        xconst_place(c, i)
    }
}

// The way into the innermost loop: an address that would live through the whole function finds no register where it is needed
fn xl_near(c: X64) -> int {
    if c.sel.home == c.sel.cur { return c.sel.cur }
    let h = c.b.head.d[c.sel.cur]
    if h < 0 { return c.sel.home }
    let p = c.b.before.d[h]
    return if c.b.freq.d[p] < c.b.freq.d[c.sel.cur] { p } else { c.sel.home }
}

// The cheapest block for something that needs nothing but the value v (or -1: nothing at all)
fn xl_home(c: X64, v: int, m: Ir) -> int {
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

// A row for bytes that stand behind the code
fn xlit(mut c: X64, lo: int, hi: int, size: int) -> int {
    mut i = c.lit.n - 4
    mut left = 64
    while i >= 0 && left > 0 {
        if c.lit.d[i] == lo && c.lit.d[i + 1] == hi && c.lit.d[i + 2] == size { return i / 4 }
        i -= 4
        left -= 1
    }
    ints_push(c.lit, lo)
    ints_push(c.lit, hi)
    ints_push(c.lit, size)
    return ints_push(c.lit, 0) / 4
}

// ---- operands --------------------------------------------------------------------------------------
// The instruction behind an operand if only this user has it and it does not run less often
// than the user, so that its work can become part of the user; -1 otherwise
fn xl_look(c: X64, m: Ir, v: int) -> int {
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

// Address of a slot plus a constant? Then c.at.ref and c.at.off tell it
fn xl_in_slot(mut c: X64, m: Ir, v: int) -> bool {
    mut r = v
    mut off = 0
    while m.ins.op[r] == O_ADD() {
        if !is_const(m, m.ins.b[r]) { return false }
        off = off + const_of(m, m.ins.b[r])
        r = m.ins.a[r]
    }
    if m.ins.op[r] != O_SLOT() || !xe_fits(off) { return false }
    c.at.ref = c.v.vr[r]
    c.at.off = off
    return true
}

// The register of a value; asking for it makes sure that somebody defines it
fn xl_reg(mut c: X64, m: Ir, v: int) -> int {
    let r = sl_root(m, v)
    let op = m.ins.op[r]
    let ty = m.ins.ty[r]
    if op == O_CONST() {
        if ty <= T_I64() { return xl_int(c, const_of(m, v), b2i(m.ins.ty[v] == T_I64())) }
        return xl_const(c, KC_FLT(), if ty == T_F32() { zext32(m.ins.x[r]) } else { m.ins.x[r] }, ty - T_F32(), 1, c.sel.home)
    }
    if op == O_UNDEF() {
        if ty <= T_I64() { return xl_int(c, 0, 1) }
        return xl_const(c, KC_FLT(), 0, ty - T_F32(), kind_of_type(ty), c.sel.home)
    }
    if op == O_ADDR() { return xl_const(c, KC_ADDR(), m.ins.x[r], 0, 0, xl_near(c)) }
    if op == O_PARAM() {
        let at = c.ploc.d[m.ins.x[r]]
        if at < 0 { return xl_const(c, KC_ARG(), 0 - 2 - at, ty, kind_of_type(ty), c.sel.home) }
    }
    if op == O_SLOT() || op == O_ADD() {
        if xl_in_slot(c, m, r) { return xl_const(c, KC_SLOT(), c.at.ref, c.at.off, 0, c.sel.home) }
    }
    let have = c.v.vr[r]
    if have != 0 { return have }
    let t = vreg_new(c.t, kind_of_type(ty))
    c.v.vr[r] = t
    return t
}

// For lists of moves: constants need no register of their own
fn xl_any(mut c: X64, m: Ir, v: int) -> int {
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
        if xl_in_slot(c, m, r) { return 0 - 2 - const_add(c.k, KC_SLOT(), c.at.ref, c.at.off) }
    }
    if op == O_PARAM() {
        let at = c.ploc.d[m.ins.x[r]]
        if at < 0 { return 0 - 2 - const_add(c.k, KC_ARG(), 0 - 2 - at, ty) }
    }
    return xl_reg(c, m, r)
}

// ---- loads that become part of their user ------------------------------------------------------------
// Do load u and store w touch different bytes for sure?
fn xl_apart(m: Ir, u: int, w: int) -> bool {
    let ku = m.ins.k[u]
    let kw = m.ins.k[w]
    if (ku >> 16) != 0 && (kw >> 16) != 0 && (ku >> 16) != (kw >> 16) { return true }
    if sl_root(m, m.ins.a[u]) != sl_root(m, m.ins.a[w]) || m.ins.b[u] != m.ins.b[w] || ((ku ^ kw) & 0xF0) != 0 { return false }
    let nu = 1 << mem_log(ku & 15)
    let nw = 1 << mem_log(kw & 15)
    return m.ins.x[u] + nu <= m.ins.x[w] || m.ins.x[w] + nw <= m.ins.x[u]
}

// May load u of this block happen where the instruction stands that is made now? Nobody in between may write its bytes
fn xl_movable(c: X64, m: Ir, u: int) -> bool {
    if m.ins.blk[u] != m.ins.blk[c.sel.val] { return false }
    let free = (m.ins.k[u] & MF_RO()) != 0
    mut w = m.ins.pv[c.sel.val]
    mut left = 40
    while w != u {
        if w < 0 || left == 0 { return false }
        let op = m.ins.op[w]
        if op == O_STORE() {
            if !free && !xl_apart(m, u, w) { return false }
        } else if op == O_STOREN() || (op >= O_MCOPY() && op <= O_FENCE()) || (op >= O_CALL() && op <= O_CALLX()) { return false }
        w = m.ins.pv[w]
        left -= 1
    }
    return true
}

// The load behind operand v if it can become part of the instruction that is made now, which reads so many bytes; or -1
fn xl_load_of(c: X64, m: Ir, v: int, bytes: int) -> int {
    mut r = v
    while true {
        if c.v.uses[r] != 1 { return 0 - 1 }
        let op = m.ins.op[r]
        if op == O_TRUNC() || op == O_BITS() || (op == O_VEXT() && m.ins.x[r] == 0 && m.ins.ty[r] >= T_F32()) { r = m.ins.a[r] } else { break }
    }
    if m.ins.op[r] != O_LOAD() || c.v.vr[r] != 0 { return 0 - 1 }
    let f = m.ins.k[r] & 15
    if f == M_F16() || f == M_BF16() || (1 << mem_log(f)) < bytes { return 0 - 1 }
    return if xl_movable(c, m, r) { r } else { 0 - 1 }
}

// The same for the low `bytes` bytes, whatever is done to the others
fn xl_low_load(c: X64, m: Ir, v: int, bytes: int) -> int {
    mut r = v
    while true {
        if c.v.uses[r] != 1 { return 0 - 1 }
        let op = m.ins.op[r]
        if op == O_TRUNC() || op == O_ZEXT() || op == O_SEXT() { r = m.ins.a[r] }
        else if op >= O_SEXT8() && op <= O_ZEXT16() && (bytes == 1 || ((op - O_SEXT8()) & 1) == 1) { r = m.ins.a[r] }
        else { break }
    }
    return xl_load_of(c, m, r, bytes)
}

// Finds the operand r/m for value v, so many bytes wide: memory if that saves an instruction, otherwise a register
fn xl_arg(mut c: X64, m: Ir, v: int, bytes: int) {
    let u = xl_load_of(c, m, v, bytes)
    c.ar.mem = 1
    if u >= 0 {
        xl_addr_of(c, m, u)
        return
    }
    let r = sl_root(m, v)
    let op = m.ins.op[r]
    let ty = m.ins.ty[r]
    if op == O_CONST() && ty >= T_F32() && c.sel.home == c.sel.cur && bytes <= 8 {
        xa_other(c, AS_LIT(), xlit(c, if ty == T_F32() { zext32(m.ins.x[r]) } else { m.ins.x[r] }, 0, bytes), 0)
        return
    }
    if op == O_PARAM() && c.v.uses[r] == 1 {
        let at = c.ploc.d[m.ins.x[r]]
        if at < 0 {
            xa_other(c, AS_ARG(), 0, 0 - 2 - at)
            return
        }
    }
    c.ar.mem = 0
    c.ar.reg = xl_reg(c, m, v)
}

// ---- comparisons -----------------------------------------------------------------------------------------
fn xc_of(cond: int) -> int {
    if cond == C_EQ() { return XC_E() }
    if cond == C_NE() { return XC_NE() }
    if cond == C_LT() { return XC_L() }
    if cond == C_LE() { return XC_LE() }
    if cond == C_GT() { return XC_G() }
    if cond == C_GE() { return XC_GE() }
    if cond == C_ULT() { return XC_B() }
    if cond == C_ULE() { return XC_BE() }
    if cond == C_UGT() { return XC_A() }
    return XC_AE()
}
// The same question about numbers that are both not negative
fn xc_unsigned(cc: int) -> int {
    if cc == XC_L() { return XC_B() }
    if cc == XC_GE() { return XC_AE() }
    if cc == XC_LE() { return XC_BE() }
    if cc == XC_G() { return XC_A() }
    return cc
}

// x < K is x <= K - 1 and so on, when only the other number fits into 32 bits
fn xc_adjust(mut c: X64, cond: int) -> int {
    let k = c.cm.imm
    if xe_fits(k) || cond < C_LT() { return cond }
    let low = cond == C_LT() || cond == C_GE() || cond == C_ULT() || cond == C_UGE()
    let next = if low { k - 1 } else { k + 1 }
    if !xe_fits(next) { return cond }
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

fn xc_ints(mut c: X64, m: Ir, k: int, ty: int, x: int, y: int) {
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
    if c.cm.konst == 1 && sf == 1 { cond = xc_adjust(c, cond) }
    c.cm.a = a
    c.cm.b = b
    c.cm.sf = sf
    c.cm.cc = xc_of(cond)
}

// The flags of a comparison of floats tell "greater" and "greater or equal" without a second look at
// the case that one side is not a number; the other two exchange the sides
fn xc_floats(mut c: X64, m: Ir, k: int, ty: int, x: int, y: int) {
    let swap = k == C_LT() || k == C_LE() || ((k == C_EQ() || k == C_NE()) && m.ins.op[x] == O_CONST())
    c.cm.a = if swap { y } else { x }
    c.cm.b = if swap { x } else { y }
    c.cm.flip = b2i(swap)
    c.cm.konst = 0
    c.cm.imm = 0
    c.cm.orig = 0
    c.cm.sf = ty - T_F32()
    c.cm.fp = 1
    c.cm.cc = if k == C_EQ() { XC_EQF() } else if k == C_NE() { XC_NEF() } else if k == C_LT() || k == C_GT() { XC_A() } else { XC_AE() }
}

// The comparison a value stands for; any other value is compared with zero
fn xc_load(mut c: X64, m: Ir, v: int) {
    let op = m.ins.op[v]
    let k = m.ins.k[v]
    c.cm.via = 0
    if op == O_ICMP() { xc_ints(c, m, k & 255, k >> 8, m.ins.a[v], m.ins.b[v]) }
    else if op == O_FCMP() { xc_floats(c, m, k & 255, k >> 8, m.ins.a[v], m.ins.b[v]) }
    else {
        c.cm.a = v
        c.cm.b = v
        c.cm.flip = 0
        c.cm.konst = 1
        c.cm.imm = 0
        c.cm.orig = 0
        c.cm.sf = b2i(m.ins.ty[v] == T_I64())
        c.cm.fp = 0
        c.cm.cc = XC_NE()
    }
}

// ---- flags of an operation that is needed anyway -----------------------------------------------------------
// The condition for comparison v after operation u has set the flags, or -1
fn xc_shared_code(m: Ir, u: int, v: int) -> int {
    let cond = m.ins.k[v] & 255
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let x = m.ins.a[u]
    let y = m.ins.b[u]
    let op = m.ins.op[u]
    let k = if is_const(m, y) { const_of(m, y) } else { 0 }
    if is_const(m, y) && (k == 0 || !xe_fits(k) || !xe_fits(0 - k)) { return 0 - 1 }
    if a == u && is_const(m, b) {
        if const_of(m, b) == 0 {
            if cond == C_EQ() || cond == C_ULE() { return XC_E() }
            if cond == C_NE() || cond == C_UGT() { return XC_NE() }
            if cond == C_LT() { return XC_S() }
            if cond == C_GE() { return XC_NS() }
            return if cond < C_ULT() && op != O_ADD() && op != O_SUB() { xc_of(cond) } else { 0 - 1 }
        }
    }
    if op != O_ADD() && op != O_SUB() { return 0 - 1 }
    if a == x && k != 0 && is_const(m, b) {
        if const_of(m, b) != (if op == O_SUB() { k } else { 0 - k }) { return 0 - 1 }
        // Adding -k is made as a subtraction of k. An addition of k carries exactly when x is not below -k
        if op == O_SUB() || k < 0 || cond < C_ULT() { return xc_of(cond) }
        return if cond == C_ULT() { XC_AE() } else if cond == C_UGE() { XC_B() } else { 0 - 1 }
    }
    if op == O_SUB() { return if a == x && b == y { xc_of(cond) } else { 0 - 1 } }
    // The carry of adding -k is there exactly when the subtraction of k borrows nothing
    if a == u && (b == x || b == y) && (cond == C_ULT() || cond == C_UGE()) { return if (cond == C_ULT()) == (k >= 0) { XC_B() } else { XC_AE() } }
    if b == u && (a == x || a == y) && (cond == C_UGT() || cond == C_ULE()) { return if (cond == C_UGT()) == (k >= 0) { XC_B() } else { XC_AE() } }
    return 0 - 1
}

// Does anything between u and the instruction that is made now need u?
fn xc_shared_free(c: X64, m: Ir, u: int, v: int) -> bool {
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

// Looks for such an operation in front of the user of comparison v; it is then made where the comparison would stand
fn xc_shared(mut c: X64, m: Ir, v: int) {
    c.cm.via = 0
    if m.ins.op[v] != O_ICMP() || c.v.uses[v] != 1 { return }
    mut u = m.ins.pv[c.sel.val]
    mut left = 24
    while u >= 0 && left > 0 {
        let op = m.ins.op[u]
        let r = c.v.vr[u]
        if (op == O_ADD() || op == O_SUB() || (op >= O_AND() && op <= O_XOR())) && r != 0 && m.ins.ty[u] == m.ins.k[v] >> 8 && c.v.mate[u] == 0 {
            if c.t.own.d[r - VIRT()] <= 0 {
                let cc = xc_shared_code(m, u, v)
                if cc >= 0 {
                    if xc_shared_free(c, m, u, v) {
                        c.cm.via = u + 1
                        c.cm.cc = cc
                    }
                    return
                }
            }
        }
        u = m.ins.pv[u]
        left -= 1
    }
}

fn xem_shared(mut c: X64, m: Ir) {
    let u = c.cm.via - 1
    let sf = b2i(m.ins.ty[u] == T_I64())
    let op = m.ins.op[u]
    let x = m.ins.a[u]
    let y = m.ins.b[u]
    let d = c.v.vr[u]
    c.v.mate[u] = DONE()
    mut code = if op == O_ADD() { XA_ADD() } else if op == O_SUB() { XA_SUB() } else if op == O_AND() { XA_AND() } else if op == O_OR() { XA_OR() } else { XA_XOR() }
    if is_const(m, y) {
        mut k = const_of(m, y)
        // The comparison wants the flags of a subtraction
        if op == O_ADD() && k < 0 {
            code = XA_SUB()
            k = 0 - k
        }
        xem_twoi(c, xw_alu_imm(code, sf, k), d, xl_reg(c, m, x), k)
        return
    }
    let n = xl_reg(c, m, x)
    xl_arg(c, m, y, 4 + 4 * sf)
    xem_arg(c, xw_alu(code, sf) + XP_D(), XR_DN() + XR_TIE() + XR_FSET() + (if op == O_SUB() { XR_LATE() } else { XR_SWAP() }), d, n, NONE())
}

// ---- the instruction that sets the flags ----------------------------------------------------------------------
// Emits the comparison c.cm; f = its kind. The condition may change to one that is cheaper to ask for: read c.cm.cc afterwards.
// c.ar.reg then tells where the message of a failed check finds the operands: left + 8 * right, each 0 nowhere,
// 1 field n, 2 r/m, 3 the number
fn xc_emit(mut c: X64, m: Ir, f0: int) -> int {
    let f = f0 + XR_FSET()
    let a = c.cm.a
    let b = c.cm.b
    let sf = c.cm.sf
    let bytes = 4 + 4 * sf
    if c.cm.fp == 1 {
        let n = xl_reg(c, m, a)
        xl_arg(c, m, b, bytes)
        let e = xem_arg(c, xw_ucomi(sf), f + XR_N(), NONE(), n, NONE())
        c.ar.reg = 17
        return e
    }
    if c.cm.konst == 1 { return xc_number(c, m, f) }
    let small = xc_small(c, m, a, b, f)
    if small >= 0 { return small }
    if xl_load_of(c, m, b, bytes) < 0 && xl_load_of(c, m, a, bytes) >= 0 {
        let n = xl_reg(c, m, b)
        xl_arg(c, m, a, bytes)
        let e = xem_arg(c, xw_alu(XA_CMP(), sf) - 2 + XP_N(), f + XR_N(), NONE(), n, NONE())
        c.ar.reg = 10
        return e
    }
    let n = xl_reg(c, m, a)
    xl_arg(c, m, b, bytes)
    let e = xem_arg(c, xw_alu(XA_CMP(), sf) + XP_N(), f + XR_N(), NONE(), n, NONE())
    c.ar.reg = 17
    return e
}

// Two bytes, or two pairs of bytes, one of them in memory: no extension is needed
fn xc_small(mut c: X64, m: Ir, a: int, b: int, f: int) -> int {
    mut bits = max2(sl_width(m, a, 3), sl_width(m, b, 3))
    if bits > 16 { return 0 - 1 }
    let bytes = if bits <= 8 { 1 } else { 2 }
    let lb = xl_low_load(c, m, b, bytes)
    let la = if lb < 0 { xl_low_load(c, m, a, bytes) } else { 0 - 1 }
    if la < 0 && lb < 0 { return 0 - 1 }
    if (1 << mem_log(m.ins.k[if lb >= 0 { lb } else { la }] & 15)) != bytes { return 0 - 1 }
    let n = xl_reg(c, m, if lb >= 0 { a } else { b })
    xl_addr_of(c, m, if lb >= 0 { lb } else { la })
    let w = (if bytes == 1 { XW_CMPB() } else { XW_CMPW() }) - (if lb >= 0 { 0 } else { 2 })
    let e = xem_mem(c, w + XP_N(), f + XR_N(), NONE(), n, NONE())
    c.cm.cc = xc_unsigned(c.cm.cc)
    c.ar.reg = if lb >= 0 { 1 } else { 8 }
    return e
}

// Comparison with a number
fn xc_number(mut c: X64, m: Ir, f: int) -> int {
    let a = c.cm.a
    let sf = c.cm.sf
    mut k = c.cm.imm
    if k == 0 && sf == 0 && (c.cm.cc == XC_E() || c.cm.cc == XC_NE()) && m.ins.op[a] == O_VUMAXV() && c.v.uses[a] <= 1 && xi_kind(f) != XK_CHK() {
        // Is any bit of the vector set?
        let x = xl_reg(c, m, m.ins.a[a])
        c.ar.reg = 17
        return xem(c, XW_PTEST(), f + XR_N() + XR_M(), NONE(), x, x, NONE())
    }
    mut cc = c.cm.cc
    if k == 1 && (cc == XC_L() || cc == XC_GE() || cc == XC_B() || cc == XC_AE()) {
        k = 0
        cc = if cc == XC_L() { XC_LE() } else if cc == XC_GE() { XC_G() } else if cc == XC_B() { XC_E() } else { XC_NE() }
    } else if k == 0 - 1 && (cc == XC_LE() || cc == XC_G()) {
        k = 0
        cc = if cc == XC_LE() { XC_S() } else { XC_NS() }
    }
    if k == 0 {
        if cc == XC_BE() { cc = XC_E() }
        if cc == XC_A() { cc = XC_NE() }
        if cc == XC_L() { cc = XC_S() }
        if cc == XC_GE() { cc = XC_NS() }
    }
    c.cm.cc = cc
    c.ar.reg = 0
    if k == 0 {
        let t = xc_test(c, m, a, sf, f)
        c.ar.reg = 0
        if t >= 0 { return t }
    }
    if !xe_fits(k) {
        let n = xl_reg(c, m, a)
        if c.sel.home == c.sel.cur {
            xa_other(c, AS_LIT(), xlit(c, k, 0, 8), 0)
            c.ar.mem = 1
        } else {
            c.ar.mem = 0
            c.ar.reg = xl_int(c, k, 1)
        }
        let e = xem_arg(c, xw_alu(XA_CMP(), 1) + XP_N(), f + XR_N(), NONE(), n, NONE())
        c.ar.reg = 25
        return e
    }
    let narrow = xc_narrow(c, m, a, k, f)
    if narrow >= 0 { return narrow }
    xl_arg(c, m, a, 4 + 4 * sf)
    let e = xem_arg(c, xw_alu_imm(XA_CMP(), sf, k), f + XR_IMM(), NONE(), NONE(), NONE())
    c.s.y[e] = k
    c.ar.reg = 26
    return e
}

// A byte in memory against a number, or two bytes against a small one
fn xc_narrow(mut c: X64, m: Ir, a: int, k: int, f: int) -> int {
    mut r = a
    while (m.ins.op[r] == O_ZEXT() || m.ins.op[r] == O_TRUNC()) && c.v.uses[r] == 1 { r = m.ins.a[r] }
    if m.ins.op[r] != O_LOAD() { return 0 - 1 }
    let form = m.ins.k[r] & 15
    if form > M_I16() { return 0 - 1 }
    let sign = form & 1
    let bytes = 1 << mem_log(form)
    let top = 1 << (8 * bytes - 1)
    if (sign == 1 && (k < 0 - top || k >= top)) || (sign == 0 && (k < 0 || k >= 2 * top)) { return 0 - 1 }
    let y = if k >= top { k - 2 * top } else { k }
    if bytes == 2 && !xe_short(y) { return 0 - 1 }
    if xl_load_of(c, m, r, bytes) < 0 { return 0 - 1 }
    if sign == 0 { c.cm.cc = xc_unsigned(c.cm.cc) }
    // The sign of the difference tells nothing about a byte without sign
    if sign == 0 && (c.cm.cc == XC_S() || c.cm.cc == XC_NS()) { return 0 - 1 }
    xl_addr_of(c, m, r)
    let e = xem_mem(c, if bytes == 1 { XW_CMPB_IMM() } else { XW_CMPW_IMM8() }, f + XR_IMM(), NONE(), NONE(), NONE())
    c.s.y[e] = y
    c.ar.reg = 24
    return e
}

// Is v = 1 << n, made only for this? The count, or -1
fn xc_bit_of(c: X64, m: Ir, v: int) -> int {
    let r = xl_look(c, m, v)
    if r < 0 { return 0 - 1 }
    if m.ins.op[r] != O_SHL() || !is_const(m, m.ins.a[r]) { return 0 - 1 }
    return if const_of(m, m.ins.a[r]) == 1 { m.ins.b[r] } else { 0 - 1 }
}

// (x & y) against zero needs no result
fn xc_test(mut c: X64, m: Ir, v: int, sf: int, f: int) -> int {
    let r = xl_look(c, m, v)
    if r < 0 { return 0 - 1 }
    let op = m.ins.op[r]
    let zero = c.cm.cc == XC_E() || c.cm.cc == XC_NE()
    if m.ins.ty[r] != T_I32() + sf { return 0 - 1 }
    if (op == O_ZEXT8() && zero) || op == O_SEXT8() {
        if xl_low_load(c, m, m.ins.a[r], 1) >= 0 { return 0 - 1 }
        let n = xl_reg(c, m, m.ins.a[r])
        return xem(c, XW_TESTB() + XP_N(), f + XR_N() + XR_M(), NONE(), n, n, NONE())
    }
    if op != O_AND() { return 0 - 1 }
    let x = m.ins.a[r]
    let y = m.ins.b[r]
    let set = if c.cm.cc == XC_NE() { XC_B() } else { XC_AE() }
    if is_const(m, y) {
        let k = if sf == 0 { sext32(const_of(m, y)) } else { const_of(m, y) }
        let s = xl_look(c, m, x)
        if k == 1 && s >= 0 && zero {
            if (m.ins.op[s] == O_SHR() || m.ins.op[s] == O_SAR()) && !is_const(m, m.ins.b[s]) {
                c.cm.cc = set
                let n = xl_reg(c, m, m.ins.b[s])
                return xem(c, XW_BT() + (b2i(m.ins.ty[s] == T_I64()) << 12) + XP_N(), f + XR_N() + XR_M(), NONE(), n, xl_reg(c, m, m.ins.a[s]), NONE())
            }
        }
        if k > 0 && k < 256 && zero {
            let u = xl_low_load(c, m, x, 1)
            if u >= 0 {
                xl_addr_of(c, m, u)
                let e = xem_mem(c, XW_TESTB_IMM(), f + XR_IMM(), NONE(), NONE(), NONE())
                c.s.y[e] = k
                return e
            }
        }
        let bit = log2_of(k)
        if sf == 1 && bit >= 31 && zero {
            c.cm.cc = set
            let e = xem(c, xw_bit(4, 1), f + XR_M() + XR_IMM(), NONE(), NONE(), xl_reg(c, m, x), NONE())
            c.s.y[e] = bit
            return e
        }
        // Below 2^32 the lower half decides
        let half = sf == 0 || (zero && k > 0 && k <= 0xFFFFFFFF)
        if !half && !xe_fits(k) { return 0 - 1 }
        xl_arg(c, m, x, if half { 4 } else { 8 })
        let e = xem_arg(c, XW_TEST_IMM() + (if half { 0 } else { XW_W() }), f + XR_IMM(), NONE(), NONE(), NONE())
        c.s.y[e] = sext32(k)
        return e
    }
    if zero {
        let by = xc_bit_of(c, m, y)
        let bx = if by < 0 { xc_bit_of(c, m, x) } else { 0 - 1 }
        if by >= 0 || bx >= 0 {
            c.cm.cc = set
            let n = xl_reg(c, m, if by >= 0 { by } else { bx })
            return xem(c, XW_BT() + (sf << 12) + XP_N(), f + XR_N() + XR_M(), NONE(), n, xl_reg(c, m, if by >= 0 { x } else { y }), NONE())
        }
    }
    let swap = xl_load_of(c, m, y, 4 + 4 * sf) < 0 && xl_load_of(c, m, x, 4 + 4 * sf) >= 0
    let n = xl_reg(c, m, if swap { y } else { x })
    xl_arg(c, m, if swap { x } else { y }, 4 + 4 * sf)
    return xem_arg(c, XW_TEST() + (sf << 12) + XP_N(), f + XR_N(), NONE(), n, NONE())
}

// ---- conditions made of several comparisons --------------------------------------------------------------------
// What a condition is at its top: NODE_*; inner parts must have no other user
fn xc_node(c: X64, m: Ir, v: int, top: bool) -> int {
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

// The parts of a condition that holds when all of them do (all = 1) or any (all = 0), as pairs (value, 1 = its opposite) in
// c.near. Parts that are made the other way are left as they are
fn xc_leaves(mut c: X64, m: Ir, v: int, neg: int, all: int, top: bool, deep: int) {
    let r = cond_root(m, v)
    let node = xc_node(c, m, r, top)
    if deep > 0 && node == NODE_NOT() {
        xc_leaves(c, m, m.ins.a[r], 1 - neg, all, false, deep - 1)
        return
    }
    if deep > 0 && node != NODE_LEAF() && b2i(cond_all(node, neg)) == all {
        xc_leaves(c, m, m.ins.a[r], neg, all, false, deep - 1)
        xc_leaves(c, m, m.ins.b[r], neg, all, false, deep - 1)
        return
    }
    ints_push(c.near, r)
    ints_push(c.near, neg)
}

// `minus && x == int.MIN`: the lowest number hardly ever comes, a sign every second time. The machine guesses the question that is asked first
fn xc_rare_first(mut c: X64, m: Ir) {
    mut i = 2
    while i < c.near.n {
        let r = cond_root(m, c.near.d[i])
        if m.ins.op[r] == O_ICMP() && is_const(m, m.ins.b[r]) {
            let k = m.ins.k[r] & 255
            let least = const_of(m, m.ins.b[r]) == (if m.ins.ty[m.ins.a[r]] == T_I64() { 1 << 63 } else { 0 - (1 << 31) })
            if least && (k == C_EQ() || k == C_NE()) {
                let neg = c.near.d[i + 1]
                c.near.d[i] = c.near.d[0]
                c.near.d[i + 1] = c.near.d[1]
                c.near.d[0] = r
                c.near.d[1] = neg
                return
            }
        }
        i += 2
    }
}

// Is condition v better taken apart: 1 = all of c.near, 0 = any of it, -1 = no
fn xc_parts(mut c: X64, m: Ir, v: int) -> int {
    let r = cond_root(m, v)
    mut t = r
    mut neg = 0
    while xc_node(c, m, t, t == r) == NODE_NOT() {
        t = cond_root(m, m.ins.a[t])
        neg = 1 - neg
    }
    let node = xc_node(c, m, t, t == r)
    if node == NODE_LEAF() { return 0 - 1 }
    let all = b2i(cond_all(node, neg))
    c.near.n = 0
    xc_leaves(c, m, r, 0, all, true, 5)
    if c.near.n < 4 || c.near.n > 12 { return 0 - 1 }
    xc_rare_first(c, m)
    // Truth values that are there already are joined with one instruction
    mut i = 0
    while i < c.near.n {
        let op = m.ins.op[c.near.d[i]]
        if (op == O_ICMP() || op == O_FCMP()) && c.v.uses[c.near.d[i]] == 1 { return all }
        i += 2
    }
    return 0 - 1
}

// Emits "go away if v is true" (neg = 1: false) as instruction `kind`. first = nothing of the same end stands above it
fn xl_branch(mut c: X64, m: Ir, v: int, neg: int, kind: int, first: bool) -> int {
    mut n = neg
    mut t = cond_root(m, v)
    while xc_node(c, m, t, false) == NODE_NOT() {
        t = cond_root(m, m.ins.a[t])
        n = 1 - n
    }
    xc_load(c, m, t)
    if first { xc_shared(c, m, t) }
    if c.cm.via != 0 {
        let e = xem(c, 0, XR_FUSE() + xk_of(kind), NONE(), NONE(), NONE(), NONE())
        c.s.c[e] = c.cm.cc ^ n
        xem_shared(c, m)
        return e
    }
    let e = xc_emit(c, m, xk_of(kind))
    c.s.c[e] = c.cm.cc ^ n
    return e
}

// Condition of a choice: xl_cond before its user is emitted, xl_cond_emit afterwards
fn xl_cond(mut c: X64, m: Ir, v: int) -> int {
    let r = cond_root(m, v)
    xc_load(c, m, r)
    xc_shared(c, m, r)
    return c.cm.cc
}
// The user is instruction e: the condition may turn out to be another one
fn xl_cond_emit(mut c: X64, m: Ir, v: int, e: int, turn: int) {
    if c.cm.via != 0 {
        c.s.c[e] = c.cm.cc ^ turn
        xem_shared(c, m)
        return
    }
    xc_emit(c, m, 0)
    c.s.c[e] = c.cm.cc ^ turn
}

// ---- checks ----------------------------------------------------------------------------------------------------------
fn xchk_new(mut c: X64, site: int) -> int {
    ints_push(c.q.lside, 0)
    ints_push(c.q.lform, 0)
    ints_push(c.q.lval, 0)
    ints_push(c.q.rside, 0)
    ints_push(c.q.rform, 0)
    ints_push(c.q.rval, 0)
    ints_push(c.q.undo, 0)
    return ints_push(c.q.site, site)
}

// Notes for the message where the operands of comparison c.cm stand; where = c.ar.reg of xc_emit
fn xchk_sides(mut c: X64, q: int, where: int, form: int) {
    let left = where & 7
    let right = where >> 3
    c.q.lside.d[q] = if c.cm.flip == 1 { right } else { left }
    c.q.rside.d[q] = if c.cm.flip == 1 { left } else { right }
    c.q.lform.d[q] = if c.q.lside.d[q] == 3 { L_CONST() } else { form }
    c.q.rform.d[q] = if c.q.rside.d[q] == 3 { L_CONST() } else { form }
    c.q.lval.d[q] = c.cm.orig
    c.q.rval.d[q] = c.cm.orig
}

fn xchk_form(c: X64) -> int {
    if c.cm.fp == 1 { return if c.cm.sf == 1 { L_D() } else { L_S() } }
    return if c.cm.sf == 1 { L_X() } else { L_W() }
}

// Traps unless v holds. Parts that all have to hold are checked one by one
fn xl_chk(mut c: X64, m: Ir, v: int, site: int) {
    if xc_parts(c, m, v) == 1 {
        mut i = c.near.n - 2
        while i >= 0 {
            xl_chk_one(c, m, c.near.d[i], c.near.d[i + 1], site, i == 0)
            i -= 2
        }
        return
    }
    xl_chk_one(c, m, v, 0, site, true)
}

fn xl_chk_one(mut c: X64, m: Ir, v: int, neg: int, site: int, first: bool) {
    let q = xchk_new(c, site)
    let e = xl_branch(c, m, v, 1 - neg, XK_CHK(), first)
    c.s.q[e] = q
    let op = m.ins.op[cond_root(m, v)]
    if (op == O_ICMP() || op == O_FCMP()) && c.s.w[e] != 0 && !site_is_total(m, site) {
        xchk_sides(c, q, c.ar.reg, xchk_form(c))
        check_bound(c.q, m, q, cond_root(m, v), site)
    }
}

fn xl_chkidx(mut c: X64, m: Ir, i: int, n: int, site: int) {
    let q = xchk_new(c, site)
    xc_ints(c, m, C_ULT(), T_I64(), i, n)
    let e = xc_emit(c, m, xk_of(XK_CHK()))
    c.s.c[e] = c.cm.cc ^ 1
    c.s.q[e] = q
    xchk_sides(c, q, c.ar.reg, xchk_form(c))
}
