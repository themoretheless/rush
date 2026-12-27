// Addresses, loads, stores, atomic operations, calls and the ends of blocks in x86-64 instructions.
// Groups are appended in reverse order, see x64sel.r

// ---- addresses ---------------------------------------------------------------------------
fn xa_set(mut c: X64, base: int, index: int, scale: int, off: int) {
    c.at.space = AS_REG()
    c.at.base = base
    c.at.index = index
    c.at.scale = scale
    c.at.off = off
    c.at.ref = 0
}
fn xa_other(mut c: X64, space: int, ref: int, off: int) {
    xa_set(c, NONE(), NONE(), 0, off)
    c.at.space = space
    c.at.ref = ref
}

// Every use of v is an address, so v disappears when all of them take it apart
fn xa_only(c: X64, v: int) -> bool { return c.v.uses[v] == c.v.addrs[v] }

// The base without the constants added to it, which go to c.at.off. A sum that others need as well is in a register anyway
fn xa_strip(mut c: X64, m: Ir, v: int) -> int {
    let top = sl_root(m, v)
    mut r = top
    c.at.off = 0
    while (m.ins.op[r] == O_ADD() || m.ins.op[r] == O_SUB()) && is_const(m, m.ins.b[r]) {
        let k = const_of(m, m.ins.b[r])
        c.at.off = c.at.off + (if m.ins.op[r] == O_ADD() { k } else { 0 - k })
        r = sl_root(m, m.ins.a[r])
    }
    if r != top && m.ins.op[r] != O_SLOT() && m.ins.op[r] != O_ADDR() && c.v.uses[top] > 1 && !xa_only(c, top) {
        c.at.off = 0
        return top
    }
    return r
}

// Registers that definitions of constants read: a counter among them cannot take its step late
fn xa_pin(mut c: X64, r: int) -> int {
    if r >= VIRT() {
        if c.t.own.d[r - VIRT()] < 0 { c.t.own.d[r - VIRT()] = 0 }
    }
    return r
}
// base + (index << s) in a register, shared by the instructions of this block; base may be NONE()
fn xa_sum(mut c: X64, base: int, index: int, s: int) -> int {
    return xl_const(c, KC_SUM(), xa_pin(c, base), xa_pin(c, index) + (s << 32), 0, c.sel.cur)
}

// The sum behind an address if every access that uses it can do the addition itself, or -1
fn xa_split(c: X64, m: Ir, v: int) -> int {
    if m.ins.op[v] != O_ADD() || m.ins.ty[v] != T_I64() { return 0 - 1 }
    if c.v.uses[v] > 1 && c.v.flat[v] != c.v.uses[v] { return 0 - 1 }
    if c.b.freq.d[c.g.num.d[m.ins.blk[v]]] * 2 < c.b.freq.d[c.sel.cur] { return 0 - 1 }
    return v
}

// Is v something that the field for the index can shift?
fn xa_scaled(c: X64, m: Ir, v: int) -> bool {
    let r = xl_look(c, m, v)
    if r < 0 { return false }
    let k = shift_of(m, r, O_SHL(), T_I64())
    return k > 0 && k <= 3
}

// Chooses the address base + (index << scale) + offset
fn xl_addr(mut c: X64, m: Ir, base0: int, index0: int, scale0: int, offset: int) {
    mut index = index0
    mut scale = scale0
    mut off = offset
    if index >= 0 {
        if is_const(m, index) {
            off = off + (const_of(m, index) << scale)
            index = 0 - 1
        }
    }
    mut base = xa_strip(c, m, base0)
    off = off + c.at.off
    if index < 0 {
        let r = xa_split(c, m, base)
        if r >= 0 {
            let left = xa_scaled(c, m, m.ins.a[r]) && !xa_scaled(c, m, m.ins.b[r])
            base = xa_strip(c, m, if left { m.ins.b[r] } else { m.ins.a[r] })
            off = off + c.at.off
            index = if left { m.ins.a[r] } else { m.ins.b[r] }
            scale = 0
        }
    }
    mut ri = NONE()
    mut again = index >= 0
    while again {
        again = false
        let r = sl_root(m, index)
        if c.v.uses[r] == 1 || xa_only(c, r) {
            let k = shift_of(m, r, O_SHL(), T_I64())
            let op = m.ins.op[r]
            if k > 0 && scale + k <= 3 {
                index = m.ins.a[r]
                scale += k
                again = true
            } else if (op == O_ADD() || op == O_SUB()) && is_const(m, m.ins.b[r]) {
                let by = const_of(m, m.ins.b[r]) << scale
                off = off + (if op == O_ADD() { by } else { 0 - by })
                index = m.ins.a[r]
                again = true
            } else if op == O_MUL() && is_const(m, m.ins.b[r]) {
                // Rows of 24, 40, 72 bytes: three, five or nine times the number, then shifted
                let by = const_of(m, m.ins.b[r])
                let up = if by > 0 { ctz64(by) } else { 9 }
                let odd = by >> up
                if up > 0 && scale + up <= 3 && (odd == 3 || odd == 5 || odd == 9) {
                    let x = xl_reg(c, m, m.ins.a[r])
                    ri = xa_sum(c, x, x, log2_of(odd - 1))
                    scale += up
                }
            }
        }
    }
    if index >= 0 && ri < 0 { ri = xl_reg(c, m, index) }
    while scale > 3 {
        let s = min2(scale - 3, 3)
        ri = xa_sum(c, NONE(), ri, s)
        scale -= s
    }
    let op = m.ins.op[base]
    if op == O_ADDR() && ri < 0 && c.sel.here.d[m.ins.x[base]] == 1 && xe_fits(off) {
        xa_other(c, AS_NAME(), m.ins.x[base], off)
        return
    }
    let slot = op == O_SLOT() && xe_fits(off)
    mut rb = if slot { NONE() } else { xl_reg(c, m, base) }
    if !xe_fits(off) {
        let k = xl_int(c, off, 1)
        off = 0
        if ri < 0 {
            ri = k
            scale = 0
        } else { rb = xa_sum(c, rb, k, 0) }
    }
    xa_set(c, rb, ri, scale, off)
    if slot {
        c.at.space = AS_SLOT()
        c.at.ref = c.v.vr[base]
    }
}

fn xl_addr_of(mut c: X64, m: Ir, v: int) {
    xl_addr(c, m, m.ins.a[v], m.ins.b[v], (m.ins.k[v] >> 4) & 15, m.ins.x[v])
}

// ---- loads and stores ------------------------------------------------------------------------
fn xw_load(f: int, wide: int) -> int {
    if f == M_V() { return XW_MOVUPS() }
    if f >= M_F32() { return xw_fload(f - M_F32()) }
    if f == M_U8() { return XW_ZX8() + XP_D() }
    if f == M_I8() { return XW_SX8() + (wide << 12) + XP_D() }
    if f == M_U16() { return XW_ZX16() + XP_D() }
    if f == M_I16() { return XW_SX16() + (wide << 12) + XP_D() }
    if f == M_I32() && wide == 1 { return XW_SX32() + XP_D() }
    return XW_MOV() + (b2i(f == M_I64()) << 12) + XP_D()
}
fn xw_store(f: int) -> int {
    if f == M_V() { return XW_MOVUPSS() }
    if f >= M_F32() { return xw_fstore(f - M_F32()) }
    if f <= M_I8() { return XW_MOVSB() + XP_N() }
    if f <= M_I16() { return XW_MOVSW() + XP_N() }
    return XW_MOVS() + (b2i(f == M_I64()) << 12) + XP_N()
}

fn xl_load(mut c: X64, m: Ir, v: int) {
    let d = c.v.vr[v]
    if d == 0 { return }
    let f = m.ins.k[v] & 15
    if f == M_F16() || f == M_BF16() {
        // The two bytes fill the whole register: then one shift leaves them in the upper half of a number
        let t = xnew_f(c)
        if f == M_F16() { xem(c, XW_CVTPH2PS(), XR_DM(), d, NONE(), t, NONE()) } else {
            let e = xem(c, xw_shift(0x172, 6), XR_DM() + XR_IMM(), d, NONE(), t, NONE())
            c.s.y[e] = 16
        }
        xl_addr_of(c, m, v)
        xem_mem(c, xw_pbroadcast(1), XR_D(), t, NONE(), NONE())
        return
    }
    xl_addr_of(c, m, v)
    xem_mem(c, xw_load(f, b2i(m.ins.ty[v] == T_I64())), XR_D(), d, NONE(), NONE())
}

// Skips operations that do not change the low `bits` bits
fn xl_low(c: X64, m: Ir, v: int, bits: int) -> int {
    mut r = v
    while true {
        let op = m.ins.op[r]
        if c.v.uses[r] != 1 { return r }
        if op == O_TRUNC() || op == O_ZEXT() || op == O_SEXT() { r = m.ins.a[r] }
        else if (op == O_ZEXT8() || op == O_SEXT8()) && bits <= 8 { r = m.ins.a[r] }
        else if (op == O_ZEXT16() || op == O_SEXT16()) && bits <= 16 { r = m.ins.a[r] }
        else if op == O_AND() && is_const(m, m.ins.b[r]) {
            if bits > 32 { return r }
            let mask = (1 << bits) - 1
            if (const_of(m, m.ins.b[r]) & mask) != mask { return r }
            r = m.ins.a[r]
        }
        else { return r }
    }
    return r
}

// The operation in place: op [memory], register or number
fn xw_alu_mem(op: int, log: int) -> int {
    if log == 0 { return 8 * op + 0x80000 }
    if log == 1 { return 8 * op + 0x401 }
    return 8 * op + 1 + ((log - 2) << 12)
}
fn xw_alu_memi(op: int, log: int, x: int) -> int {
    if log == 0 { return xw_digit(0x200080, op) }
    if log == 1 { return xw_digit(0x200483, op) }
    return xw_alu_imm(op, log - 2, x)
}

fn xl_same_place(m: Ir, u: int, v: int) -> bool {
    return sl_root(m, m.ins.a[u]) == sl_root(m, m.ins.a[v]) && m.ins.b[u] == m.ins.b[v] && ((m.ins.k[u] ^ m.ins.k[v]) & 0xF0) == 0 && m.ins.x[u] == m.ins.x[v]
}

// a[i] = a[i] op y
fn xl_update(mut c: X64, m: Ir, v: int, log: int) -> bool {
    let r = xl_low(c, m, m.ins.c[v], 8 << log)
    let op = m.ins.op[r]
    if c.v.uses[r] != 1 || c.v.vr[r] != 0 || m.ins.blk[r] != m.ins.blk[v] { return false }
    if op != O_ADD() && op != O_SUB() && op != O_AND() && op != O_OR() && op != O_XOR() { return false }
    let la = xl_low_load(c, m, m.ins.a[r], 1 << log)
    mut y = 0 - 1
    if la >= 0 { if xl_same_place(m, la, v) { y = m.ins.b[r] } }
    if y < 0 && op != O_SUB() {
        let lb = xl_low_load(c, m, m.ins.b[r], 1 << log)
        if lb >= 0 { if xl_same_place(m, lb, v) { y = m.ins.a[r] } }
    }
    if y < 0 { return false }
    let code = if op == O_ADD() { XA_ADD() } else if op == O_SUB() { XA_SUB() } else if op == O_AND() { XA_AND() } else if op == O_OR() { XA_OR() } else { XA_XOR() }
    if is_const(m, y) {
        mut k = const_of(m, y)
        if log < 3 { k = (k << (64 - (8 << log))) >> (64 - (8 << log)) }
        if (log == 1 && xe_short(k)) || (log != 1 && xe_fits(k)) {
            xl_addr_of(c, m, v)
            let e = xem_mem(c, xw_alu_memi(code, log, k), XR_FSET() + XR_IMM(), NONE(), NONE(), NONE())
            c.s.y[e] = k
            return true
        }
    }
    let n = xl_reg(c, m, xl_low(c, m, y, 8 << log))
    xl_addr_of(c, m, v)
    xem_mem(c, xw_alu_mem(code, log) + XP_N(), XR_N() + XR_FSET(), NONE(), n, NONE())
    return true
}

// a[i] = a[i] + y with a check, also minus. The memory has its new value when the check fails: the cold end takes
// it back, so that whoever catches the failure finds the old one
fn xl_update_checked(mut c: X64, m: Ir, v: int, log: int) -> bool {
    let r = m.ins.c[v]
    let op = m.ins.op[r]
    if op != O_SADDT() && op != O_SSUBT() && op != O_UADDT() && op != O_USUBT() { return false }
    if log < 2 || m.ins.ty[r] != T_I32() + log - 2 || c.v.uses[r] != 1 || c.v.vr[r] != 0 || m.ins.blk[r] != m.ins.blk[v] { return false }
    // The check moves down to the store: nothing that does something may stand between them
    mut w = m.ins.pv[v]
    while w != r {
        if w < 0 || (op_flags(m, w) & OF_KEEP()) != 0 { return false }
        w = m.ins.pv[w]
    }
    let sub = op == O_SSUBT() || op == O_USUBT()
    mut y = 0 - 1
    mut old = 2
    let la = xl_load_of(c, m, m.ins.a[r], 1 << log)
    if la >= 0 { if xl_same_place(m, la, v) { y = m.ins.b[r] } }
    if y < 0 && !sub {
        let lb = xl_load_of(c, m, m.ins.b[r], 1 << log)
        if lb >= 0 { if xl_same_place(m, lb, v) { y = m.ins.a[r] } }
        old = 1
    }
    if y < 0 { return false }
    let code = if sub { XA_SUB() } else { XA_ADD() }
    let form = if log == 3 { L_X() } else { L_W() }
    let q = xchk_new(c, m.ins.x[r])
    let f = XR_FSET() + xk_of(XK_CHK())
    let k = if is_const(m, y) { const_of(m, y) } else { 0 }
    let number = is_const(m, y) && xe_fits(k)
    mut e = 0
    if number {
        xl_addr_of(c, m, v)
        e = xem_mem(c, xw_alu_memi(code, log, k), f + XR_IMM(), NONE(), NONE(), NONE())
        c.s.y[e] = k
    } else {
        let n = xl_reg(c, m, y)
        xl_addr_of(c, m, v)
        e = xem_mem(c, xw_alu_mem(code, log) + XP_N(), f + XR_N(), NONE(), n, NONE())
    }
    // Sides of the message: 1 register, 2 memory, 3 number
    let other = if number { 3 } else { 1 }
    let other_form = if number { L_CONST() } else { form }
    c.q.lside.d[q] = if old == 2 { 2 } else { other }
    c.q.lform.d[q] = if old == 2 { form } else { other_form }
    c.q.lval.d[q] = k
    c.q.rside.d[q] = if old == 2 { other } else { 2 }
    c.q.rform.d[q] = if old == 2 { other_form } else { form }
    c.q.rval.d[q] = k
    c.q.undo.d[q] = if sub { 6 } else { 5 }
    c.s.c[e] = if op == O_UADDT() || op == O_USUBT() { XC_B() } else { XC_O() }
    c.s.q[e] = q
    // The line of the failure is that of the operation
    c.s.v[e] = r
    c.v.mate[r] = DONE()
    return true
}

fn xl_store_as(mut c: X64, m: Ir, v: int, f: int, n: int) {
    xl_addr_of(c, m, v)
    xem_mem(c, xw_store(f), XR_N(), NONE(), n, NONE())
}
fn xl_store_int(mut c: X64, m: Ir, v: int, log: int, k: int) {
    xl_addr_of(c, m, v)
    let w = if log == 0 { XW_MOVB_IMM() } else if log == 1 { XW_MOVW_IMM() } else { XW_MOV_IMM() + ((log - 2) << 12) }
    let e = xem_mem(c, w, XR_IMM(), NONE(), NONE(), NONE())
    c.s.y[e] = k
}

fn xl_store(mut c: X64, m: Ir, v: int) {
    let f = m.ins.k[v] & 15
    let log = mem_log(f)
    let val = m.ins.c[v]
    if f <= M_I64() {
        if xl_update(c, m, v, log) || xl_update_checked(c, m, v, log) { return }
        let low = if f == M_I64() { val } else { xl_low(c, m, val, 8 << log) }
        if is_const(m, low) {
            let k = const_of(m, low)
            if log < 3 || xe_fits(k) {
                xl_store_int(c, m, v, log, k)
                return
            }
        }
        let r = xl_look(c, m, low)
        if r >= 0 {
            let op = m.ins.op[r]
            // Bits that come out of a vector register go to memory from there
            if op == O_BITS() && log >= 2 && m.ins.k[r] == T_F32() + log - 2 {
                xl_store_as(c, m, v, M_F32() + log - 2, xl_reg(c, m, m.ins.a[r]))
                return
            }
            if op == O_BSWAP() && log >= 2 && m.ins.ty[r] == T_I32() + log - 2 {
                let n = xl_reg(c, m, m.ins.a[r])
                xl_addr_of(c, m, v)
                xem_mem(c, XW_MOVBES() + ((log - 2) << 12) + XP_N(), XR_N(), NONE(), n, NONE())
                return
            }
            if op == O_VEXT() && m.ins.k[r] >= log {
                xl_store_lane(c, m, v, log, r)
                return
            }
        }
        xl_store_as(c, m, v, f, xl_reg(c, m, low))
        return
    }
    if f == M_F16() || f == M_BF16() {
        if f == M_BF16() {
            let g = xnew(c)
            xl_addr_of(c, m, v)
            xem_mem(c, XW_MOVSW() + XP_N(), XR_N(), NONE(), g, NONE())
            xl_to_bf16(c, m, g, val)
            return
        }
        let t = xnew_f(c)
        xl_addr_of(c, m, v)
        let e = xem_mem(c, XW_PEXTRW(), XR_N() + XR_IMM(), NONE(), t, NONE())
        c.s.y[e] = 0
        // Halves to the even number, whatever the processor is set to
        xem(c, XW_CVTPS2PH(), XR_D() + XR_N() + XR_RMD() + XR_IMM(), t, xl_reg(c, m, val), NONE(), NONE())
        return
    }
    if f <= M_F64() {
        let r = sl_root(m, val)
        if m.ins.op[r] == O_CONST() {
            let bits = if f == M_F64() { m.ins.x[r] } else { sext32(m.ins.x[r]) }
            if xe_fits(bits) {
                xl_store_int(c, m, v, log, bits)
                return
            }
        }
        let b = xl_look(c, m, val)
        if b >= 0 {
            if m.ins.op[b] == O_BITS() && m.ins.k[b] <= T_I64() {
                xl_store_as(c, m, v, if f == M_F64() { M_I64() } else { M_U32() }, xl_reg(c, m, m.ins.a[b]))
                return
            }
        }
    }
    xl_store_as(c, m, v, f, xl_reg(c, m, val))
}

// One lane of a vector goes to memory without passing through a general register
fn xl_store_lane(mut c: X64, m: Ir, v: int, log: int, r: int) {
    // Lanes of the value as the bytes of the store count them
    let lane = m.ins.x[r] << (m.ins.k[r] - log)
    let n = xl_reg(c, m, m.ins.a[r])
    xl_addr_of(c, m, v)
    if lane == 0 && log >= 2 {
        xem_mem(c, xw_fstore(log - 2), XR_N(), NONE(), n, NONE())
        return
    }
    let w = if log == 0 { XW_PEXTRB() } else if log == 1 { XW_PEXTRW() } else { xw_pextrd(log - 2) }
    let e = xem_mem(c, w, XR_N() + XR_IMM(), NONE(), n, NONE())
    c.s.y[e] = lane
}

// ---- atomic operations ---------------------------------------------------------------------------
// All atomic operations have one order. The processor keeps it by itself but for one case: a store waits in the core while a load
// behind it is done already. xchg empties the core of its stores and takes about 20 cycles, mov takes one.
//
// So atomic store v may be a mov when every way from it comes to another atomic store or exchange before it comes to an atomic load or
// leaves the function: that one empties the core, or is a mov itself because the same holds for it. A failed check ends in rt_trapped,
// which has a fence. A way that never ends has no load either
fn xl_is_followed(m: Ir, v: int) -> bool {
    mut list = ints_new(16)
    mut i = 0 - 1
    mut s = m.ins.nx[v]
    mut b = m.ins.blk[v]
    while true {
        mut on = true
        while s >= 0 && on {
            let op = m.ins.op[s]
            if op == O_ALOAD() || (op >= O_CALL() && op <= O_CALLX()) || op == O_RET() { return false }
            on = op < O_ASTORE() || op > O_FENCE()
            s = m.ins.nx[s]
        }
        mut j = 0
        while on && j < n_succ(m, b) {
            let to = succ_at(m, b, j)
            if !xl_has_block(list, to) { ints_push(list, to) }
            j += 1
        }
        if list.n > FOLLOW_BLOCKS() { return false }
        i += 1
        if i == list.n { return true }
        b = list.d[i]
        s = m.blk.first[b]
    }
    return false
}
fn FOLLOW_BLOCKS() -> int { return 64 }

fn xl_has_block(list: Ints, b: int) -> bool {
    mut i = 0
    while i < list.n {
        if list.d[i] == b { return true }
        i += 1
    }
    return false
}

fn xl_atomic(mut c: X64, m: Ir, v: int) {
    let op = m.ins.op[v]
    if op == O_FENCE() {
        xem(c, xw_digit(0x1AE, 6), XR_M(), NONE(), NONE(), 0, NONE())
        return
    }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let ty = if op == O_ASTORE() { m.ins.ty[b] } else { m.ins.ty[v] }
    let sf = b2i(ty == T_I64())
    let want = c.v.vr[v]
    if op == O_ALOAD() {
        xl_addr(c, m, a, 0 - 1, 0, 0)
        xem_mem(c, XW_MOV() + (sf << 12) + XP_D(), XR_D(), if want == 0 { xnew(c) } else { want }, NONE(), NONE())
        return
    }
    if op == O_ACAS() {
        xl_cas(c, m, v, sf, want)
        return
    }
    if op == O_ASTORE() && xl_is_followed(m, v) {
        let n = xl_reg(c, m, b)
        xl_addr(c, m, a, 0 - 1, 0, 0)
        xem_mem(c, xw_store(if sf == 1 { M_I64() } else { M_I32() }), XR_N(), NONE(), n, NONE())
        return
    }
    if op == O_ASTORE() || op == O_ASWAP() || (op == O_AADD() && want != 0) {
        let n = xl_reg(c, m, b)
        xl_addr(c, m, a, 0 - 1, 0, 0)
        let add = op == O_AADD()
        let w = (if add { XW_XADD() } else { XW_XCHG() }) + (sf << 12) + XP_D()
        xem_mem(c, w, XR_DN() + XR_TIE() + XR_LATE() + (if add { XR_LOCK() + XR_FSET() } else { 0 }), if want == 0 { xnew(c) } else { want }, n, NONE())
        return
    }
    let code = if op == O_AADD() { XA_ADD() } else if op == O_AAND() { XA_AND() } else if op == O_AOR() { XA_OR() } else { XA_XOR() }
    if want == 0 {
        if is_const(m, b) {
            let k = const_of(m, b)
            if xe_fits(k) {
                xl_addr(c, m, a, 0 - 1, 0, 0)
                let e = xem_mem(c, xw_alu_imm(code, sf, k), XR_FSET() + XR_IMM() + XR_LOCK(), NONE(), NONE(), NONE())
                c.s.y[e] = k
                return
            }
        }
        let n = xl_reg(c, m, b)
        xl_addr(c, m, a, 0 - 1, 0, 0)
        xem_mem(c, xw_alu_mem(code, 2 + sf) + XP_N(), XR_N() + XR_FSET() + XR_LOCK(), NONE(), n, NONE())
        return
    }
    // No instruction gives the old value: compute the new one and try to put it there
    xl_from(c, want, RAX(), ty)
    let row = xcall_new(c, c.l.dst.n, 0, 1 << RAX(), 0 - 1, 0)
    let n = xl_reg(c, m, b)
    xl_addr(c, m, a, 0 - 1, 0, 0)
    let e = xem_mem(c, xw_alu(code, sf), XR_N() + XR_AW() + XR_LATE() + XR_NLATE() + XR_FSET() + xk_of(XK_LOOP()), NONE(), n, xnew(c))
    c.s.q[e] = row
    c.s.y[e] = sf
}

// d = fixed register r; the upper half of an i32 becomes zero
fn xl_from(mut c: X64, d: int, r: int, ty: int) {
    mut t = d
    if ty == T_I32() {
        t = xnew(c)
        xem_movw(c, d, t)
    }
    let e = xem(c, 0, xk_of(XK_DEFS()), NONE(), NONE(), NONE(), NONE())
    c.s.x[e] = move_add(c.l, t, r, T_I64())
    c.s.y[e] = 1
}

fn xl_cas(mut c: X64, m: Ir, v: int, sf: int, want: int) {
    if want != 0 { xl_from(c, want, RAX(), m.ins.ty[v]) }
    let from = move_add(c.l, RAX(), xl_any(c, m, m.ins.b[v]), T_I64())
    let row = xcall_new(c, from, 1, 1 << RAX(), 0 - 1, 0)
    let n = xl_reg(c, m, m.ins.c[v])
    xl_addr(c, m, m.ins.a[v], 0 - 1, 0, 0)
    let e = xem_mem(c, XW_CMPXCHG() + (sf << 12) + XP_N(), XR_N() + XR_FSET() + XR_LOCK() + xk_of(XK_FIX()), NONE(), n, NONE())
    c.s.q[e] = row
    xtouch(c, c.l.src.d[from], e)
}

// ---- calls -------------------------------------------------------------------------------------------
// The convention of C on this system, for all functions: rdi rsi rdx rcx r8 r9 and xmm0..7, results in rax rdx and xmm0
// xmm1; what C does not return either comes in rcx rsi rdi r8 r9 r10 and xmm2..7
fn xarg_reg(i: int) -> int {
    if i < 2 { return 7 - i }
    if i < 4 { return 4 - i }
    return i + 4
}
fn xret_reg(i: int) -> int {
    if i == 0 { return RAX() }
    if i < 3 { return 3 - i }
    return i + 3
}
fn XCLOB_C() -> int { return 0xFFFF00000FC7 }   // rax rcx rdx rsi rdi r8..r11, all vector registers
fn XCLOB_KEEPS() -> int { return 0x8C7 }        // rax rcx rdx rsi rdi r11

fn xcall_new(mut c: X64, list: int, count: int, clob: int, name: int, area: int) -> int {
    ints_push(c.c.count, count)
    ints_push(c.c.clob, clob)
    ints_push(c.c.name, name)
    ints_push(c.c.area, area)
    return ints_push(c.c.list, list)
}

// Moves for the arguments from operand `first` on. Returns the bytes on the stack
fn xcall_args(mut c: X64, m: Ir, v: int, first: int, loose: bool) -> int {
    let n = m.ins.b[v]
    mut nx = 0
    mut nf = 0
    mut area = 0
    mut i = first
    while i < n {
        let u = use_at(m, v, i)
        let ty = m.ins.ty[u]
        let src = xl_any(c, m, u)
        if ty <= T_I64() && nx < 6 {
            move_add(c.l, xarg_reg(nx), src, ty)
            nx += 1
        } else if ty > T_I64() && nf < 8 {
            move_add(c.l, 32 + nf, src, ty)
            nf += 1
        } else {
            let size = if ty == T_V() { 16 } else { 8 }
            area = (area + size - 1) & (0 - size)
            move_add(c.l, 0 - 2 - area, src, ty)
            area += size
        }
        i += 1
    }
    // A function with a variable number of arguments wants to know how many came in vector registers
    if loose { move_add(c.l, RAX(), 0 - 2 - const_add(c.k, KC_INT(), nf, 0), T_I32()) }
    return (area + 15) & (0 - 16)
}

fn xresult_reg(m: Ir, at: int, i: int) -> int {
    let r = result_reg(m, at, i)
    return if r >= 32 { r } else { xret_reg(r) }
}
fn xresult_told(m: Ir, call: int, i: int, ty: int) -> int {
    let r = result_told(m, call, i, ty)
    return if r >= 32 { r } else { xret_reg(r) }
}

fn xcall_results(mut c: X64, m: Ir, v: int) -> int {
    let from = c.l.dst.n
    let to = if m.ins.op[v] == O_CALL() { fun_find(m, m.ins.x[v]) } else { 0 - 1 }
    mut used = 0
    mut e = v + 1
    while e != 0 {
        let r = e - 1
        let i = if r == v { 0 } else { m.ins.x[r] }
        if c.v.vr[r] != 0 {
            let at = if to >= 0 { xresult_reg(m, m.fun.rets[to], i) } else { xresult_told(m, v, i, m.ins.ty[r]) }
            used += 1 << at
            move_add(c.l, c.v.vr[r], at, m.ins.ty[r])
        }
        e = c.v.next[r]
    }
    let n = c.l.dst.n - from
    if n > 0 {
        let i = xem(c, 0, xk_of(XK_DEFS()), NONE(), NONE(), NONE(), NONE())
        c.s.x[i] = from
        c.s.y[i] = n
    }
    return used
}

fn xl_call(mut c: X64, m: Ir, v: int) {
    let op = m.ins.op[v]
    let used = xcall_results(c, m, v)
    xconst_close(c)
    let from = c.l.dst.n
    let k = m.ins.k[v]
    let area = xcall_args(c, m, v, b2i(op == O_CALLP()), op == O_CALLX() && (k >> 16) != 0)
    let n = c.l.dst.n - from
    mut clob = XCLOB_C()
    if op == O_CALLX() && (k & A_KEEPS()) != 0 { clob = bor(XCLOB_KEEPS(), used) }
    if op == O_CALL() {
        let known = c.sel.clob.d[fun_find(m, m.ins.x[v])]
        if known != 0 { clob = known }
    }
    c.sel.calls += 1
    let row = xcall_new(c, from, n, clob, if op == O_CALLP() { 0 - 1 } else { m.ins.x[v] }, area)
    if op == O_CALLP() { xem(c, 0, XR_N() + XR_FSET() + xk_of(XK_CALL()), NONE(), xl_reg(c, m, use_at(m, v, 0)), NONE(), NONE()) }
    else { xem(c, 0, XR_FSET() + xk_of(XK_CALL()), NONE(), NONE(), NONE(), NONE()) }
    let i = c.s.cnt - 1
    c.s.q[i] = row
    // The step of a loop counter that is an argument must stand above the call
    mut j = 0
    while j < n {
        xtouch(c, c.l.src.d[from + j], i)
        j += 1
    }
}

// A call of a C function with three integers and no result
fn xl_call3(mut c: X64, m: Ir, name: int, x: int, y: int, z: int) {
    xconst_close(c)
    let from = c.l.dst.n
    move_add(c.l, xarg_reg(0), xl_any(c, m, x), T_I64())
    move_add(c.l, xarg_reg(1), xl_any(c, m, y), T_I64())
    move_add(c.l, xarg_reg(2), xl_any(c, m, z), T_I64())
    c.sel.calls += 1
    let row = xcall_new(c, from, 3, XCLOB_C(), name, 0)
    let i = xem(c, 0, XR_FSET() + xk_of(XK_CALL()), NONE(), NONE(), NONE(), NONE())
    c.s.q[i] = row
    mut j = 0
    while j < 3 {
        xtouch(c, c.l.src.d[from + j], i)
        j += 1
    }
}

// ---- copying and filling memory --------------------------------------------------------------------------
// Emits the accesses of one side; regs holds a register for every piece
fn xl_pieces(mut c: X64, m: Ir, base: int, n: int, load: bool, regs: Ints) {
    let log = piece_log(n)
    let size = 1 << log
    let f = piece_format(log)
    mut i = (n + size - 1) / size - 1
    while i >= 0 {
        xl_addr(c, m, base, 0 - 1, 0, min2(i * size, n - size))
        if load { xem_mem(c, xw_load(f, 0), XR_D(), regs.d[i], NONE(), NONE()) } else { xem_mem(c, xw_store(f), XR_N(), NONE(), regs.d[i], NONE()) }
        i -= 1
    }
}

fn xl_mcopy(mut c: X64, m: Ir, v: int) {
    let n = if is_const(m, m.ins.c[v]) { const_of(m, m.ins.c[v]) } else { 0 - 1 }
    if n < 0 || n > 64 {
        xl_call3(c, m, c.sel.nm_move, m.ins.a[v], m.ins.b[v], m.ins.c[v])
        return
    }
    if n == 0 { return }
    let size = 1 << piece_log(n)
    let pieces = (n + size - 1) / size
    c.work.n = 0
    mut i = 0
    while i < pieces {
        ints_push(c.work, if size == 16 { xnew_v(c) } else { xnew(c) })
        i += 1
    }
    // The areas may overlap: everything is read before anything is written
    xl_pieces(c, m, m.ins.a[v], n, false, c.work)
    xl_pieces(c, m, m.ins.b[v], n, true, c.work)
}

fn xl_mfill(mut c: X64, m: Ir, v: int) {
    let n = if is_const(m, m.ins.c[v]) { const_of(m, m.ins.c[v]) } else { 0 - 1 }
    if n < 0 || n > 64 {
        xl_call3(c, m, c.sel.nm_set, m.ins.a[v], m.ins.b[v], m.ins.c[v])
        return
    }
    if n == 0 { return }
    let byte = m.ins.b[v]
    let konst = is_const(m, byte)
    let all = (if konst { const_of(m, byte) & 255 } else { 0 }) * 0x0101010101010101
    let log = piece_log(n)
    let pieces = (n + (1 << log) - 1) >> log
    if konst && log < 4 && (log < 3 || xe_fits(all)) {
        // Numbers of up to four bytes need no register
        let size = 1 << log
        let k = if log == 3 { all } else { (all << (64 - 8 * size)) >> (64 - 8 * size) }
        mut i = pieces - 1
        while i >= 0 {
            xl_addr(c, m, m.ins.a[v], 0 - 1, 0, min2(i * size, n - size))
            let w = if log == 0 { XW_MOVB_IMM() } else if log == 1 { XW_MOVW_IMM() } else { XW_MOV_IMM() + ((log - 2) << 12) }
            let e = xem_mem(c, w, XR_IMM(), NONE(), NONE(), NONE())
            c.s.y[e] = k
            i -= 1
        }
        return
    }
    let r = if konst { if log == 4 { xl_literal(c, all, all) } else { xl_int(c, all, 1) } } else if log == 4 { xnew_v(c) } else { xnew(c) }
    c.work.n = 0
    mut i = 0
    while i < pieces {
        ints_push(c.work, r)
        i += 1
    }
    xl_pieces(c, m, m.ins.a[v], n, false, c.work)
    if konst { return }
    if log == 4 {
        let t = xnew_v(c)
        xem(c, xw_pbroadcast(0), XR_DM(), r, NONE(), t, NONE())
        xem(c, xw_movd(0), XR_DM(), t, NONE(), xl_reg(c, m, byte), NONE())
        return
    }
    let t = xnew(c)
    if log == 0 {
        xem_copy(c, r, xl_reg(c, m, byte))
        return
    }
    xem(c, XW_IMUL() + XW_W() + XP_D(), XR_DNM() + XR_TIE() + XR_SWAP() + XR_FSET(), r, t, xl_int(c, 0x0101010101010101, 1), NONE())
    xem(c, XW_ZX8() + XP_D(), XR_DM() + XR_MOK(), t, NONE(), xl_reg(c, m, byte), NONE())
}

// ---- ends of blocks ---------------------------------------------------------------------------------------------
fn xl_end(mut c: X64, m: Ir, v: int) {
    let op = m.ins.op[v]
    if c.b.sn.d[c.sel.cur] == 1 {
        xem(c, 0, xk_of(XK_JMP()), NONE(), NONE(), NONE(), NONE())
    } else if op == O_BR() {
        xl_ends(c, m, v)
    } else if op == O_RET() {
        let from = c.l.dst.n
        let n = m.ins.b[v]
        let types = m.fun.rets[c.sel.fun]
        mut j = 0
        while j < n {
            move_add(c.l, xresult_reg(m, types, j), xl_any(c, m, use_at(m, v, j)), m.pool.d[types + j])
            j += 1
        }
        let i = xem(c, 0, xk_of(XK_RET()), NONE(), NONE(), NONE(), NONE())
        c.s.x[i] = from
        c.s.y[i] = n
        j = 0
        while j < n {
            xtouch(c, c.l.src.d[from + j], i)
            j += 1
        }
    } else if op == O_SWITCH() {
        let i = xem(c, 0, XR_D() + XR_N() + XR_AW() + XR_NLATE() + XR_FSET() + xk_of(XK_SWITCH()), xnew(c), xl_reg(c, m, m.ins.a[v]), NONE(), xnew(c))
        c.s.q[i] = v
    } else if op == O_TRAP() {
        let i = xem(c, 0, xk_of(XK_TRAP()), NONE(), NONE(), NONE(), NONE())
        c.s.q[i] = xchk_new(c, m.ins.x[v])
    } else {
        xem(c, 0, xk_of(XK_DEAD()), NONE(), NONE(), NONE(), NONE())
    }
}

// A branch on several comparisons leaves with the first one that decides. All of them stand in the last span of the block
fn xl_ends(mut c: X64, m: Ir, v: int) {
    let all = xc_parts(c, m, m.ins.a[v])
    if all < 0 {
        xl_branch(c, m, m.ins.a[v], 0, XK_BR(), true)
        return
    }
    mut i = c.near.n - 2
    while i >= 0 {
        let last = i == c.near.n - 2
        let neg = c.near.d[i + 1]
        let e = xl_branch(c, m, c.near.d[i], if last || all == 0 { neg } else { 1 - neg }, if last { XK_BR() } else { XK_BRX() }, i == 0)
        if !last { c.s.q[e] = all }
        i -= 2
    }
    // An operation that sets the flags for the first comparison belongs to the group as well
    c.chain.d[c.sel.cur] = c.s.cnt
}
