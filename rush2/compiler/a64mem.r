// Loads, stores, atomic operations, calls and the ends of blocks in ARM64
// instructions. Groups are appended in reverse order, see a64sel.r

// ---- addresses ---------------------------------------------------------------------------
// The base without constants added to it; the constants go to c.at.off
fn addr_base(mut c: A64, m: Ir, v: int) -> int {
    mut r = sl_root(m, v)
    c.at.off = 0
    while (m.ins.op[r] == O_ADD() || m.ins.op[r] == O_SUB()) && is_const(m, m.ins.b[r]) {
        let k = const_of(m, m.ins.b[r])
        c.at.off = c.at.off + (if m.ins.op[r] == O_ADD() { k } else { 0 - k })
        r = sl_root(m, m.ins.a[r])
    }
    return r
}

// Every use of v is an address, so v disappears when all of them fold it
fn only_address(c: A64, v: int) -> bool { return c.v.uses[v] == c.v.addrs[v] }

fn at_slot(mut c: A64, slot: int, off: int) {
    c.at.slot = slot
    c.at.off = off
    c.at.m = NONE()
}
fn at_disp(mut c: A64, n: int, off: int) {
    c.at.slot = NONE()
    c.at.n = n
    c.at.m = NONE()
    c.at.off = off
}

// base + constant in a register, made where the base is known and it costs least
fn sl_offset(mut c: A64, m: Ir, base: int, off: int) -> int {
    let r = sl_reg(c, m, base)
    let o = c.t.own.d[r - VIRT()]
    if o < 0 { c.t.own.d[r - VIRT()] = 0 }
    let home = if o > 0 { c.sel.home } else { sl_home(c, base, m) }
    return sl_const(c, KC_OFFS(), r, off, 0, home)
}

// base + (index << s) in a register, shared by the accesses of this block
fn sl_sum(mut c: A64, m: Ir, base: int, index: int, s: int) -> int {
    let n = sl_reg(c, m, base)
    let x = sl_reg(c, m, index)
    if c.t.own.d[n - VIRT()] < 0 { c.t.own.d[n - VIRT()] = 0 }
    if c.t.own.d[x - VIRT()] < 0 { c.t.own.d[x - VIRT()] = 0 }
    return sl_const(c, KC_SUM(), n, x + (s << 32), 0, c.sel.cur)
}

// Address without an index
fn addr_plain(mut c: A64, m: Ir, base: int, off: int, log: int) {
    if m.ins.op[base] == O_SLOT() {
        at_slot(c, c.v.vr[base], off)
        return
    }
    if mem_disp_fits(off, log) {
        at_disp(c, sl_reg(c, m, base), off)
        return
    }
    let low = off & 4095
    if (low & ((1 << log) - 1)) == 0 { at_disp(c, sl_offset(c, m, base, off - low), low) }
    else { at_disp(c, sl_offset(c, m, base, off), 0) }
}

// Chooses the address of an access of 2^log bytes at base + (index << scale) + offset
fn sl_addr(mut c: A64, m: Ir, base0: int, index0: int, scale0: int, offset: int, log: int) {
    mut index = index0
    mut scale = scale0
    mut off = offset
    if index >= 0 {
        if is_const(m, index) {
            off = off + (const_of(m, index) << scale)
            index = 0 - 1
        }
    }
    let top = sl_root(m, base0)
    mut base = addr_base(c, m, base0)
    let known = c.at.off
    // A sum others need as well may be the better base when its constant does not fit here
    if base != top && m.ins.op[base] != O_SLOT() && c.v.uses[top] > 1 && !only_address(c, top) {
        if index >= 0 || !mem_disp_fits(off + known, log) { base = top }
    }
    if base != top || known == 0 { off = off + known }
    if index < 0 {
        // A sum of two registers is an address already
        let r = addr_sum(c, m, base, log)
        if off != 0 || r < 0 {
            addr_plain(c, m, base, off, log)
            return
        }
        if m.ins.op[r] != O_ADD() {
            addr_plain(c, m, base, off, log)
            return
        }
        let left = addr_scaled(c, m, m.ins.a[r], log) && !addr_scaled(c, m, m.ins.b[r], log)
        base = sl_root(m, if left { m.ins.b[r] } else { m.ins.a[r] })
        index = if left { m.ins.a[r] } else { m.ins.b[r] }
        scale = 0
    }
    addr_indexed(c, m, base, index, scale, off, log)
}

// The sum behind an address, if every access that uses it can do the addition itself
fn addr_sum(c: A64, m: Ir, v: int, log: int) -> int {
    if c.v.uses[v] > 1 && c.v.flat[v] == c.v.uses[v] * 16 + log {
        return if c.b.freq.d[c.g.num.d[m.ins.blk[v]]] * 2 < c.b.freq.d[c.sel.cur] { 0 - 1 } else { v }
    }
    return sl_look(c, m, v)
}

// Is v something the index field can shift or extend?
fn addr_scaled(c: A64, m: Ir, v: int, log: int) -> bool {
    let r = sl_look(c, m, v)
    if r < 0 { return false }
    let op = m.ins.op[r]
    return shift_of(m, r, O_SHL(), T_I64()) == log && log > 0 || op == O_SEXT() || op == O_ZEXT()
}

fn addr_indexed(mut c: A64, m: Ir, base: int, index: int, scale: int, offset: int, log: int) {
    mut x = index
    mut s = scale
    mut off = offset
    mut again = true
    while again {
        again = false
        let r = sl_root(m, x)
        if c.v.uses[r] == 1 || only_address(c, r) {
            let k = shift_of(m, r, O_SHL(), T_I64())
            if k > 0 && s + k == log {
                x = m.ins.a[r]
                s = log
                again = true
            } else if m.ins.op[r] == O_ADD() && is_const(m, m.ins.b[r]) {
                off = off + (const_of(m, m.ins.b[r]) << s)
                x = m.ins.a[r]
                again = true
            }
        }
    }
    let r = sl_root(m, x)
    let wide = m.ins.op[r] == O_SEXT() || m.ins.op[r] == O_ZEXT()
    let slot = m.ins.op[base] == O_SLOT()
    if (s != log && s != 0) || (off != 0 && !slot && !addr_hoist(c, m, base)) {
        let t = sl_sum(c, m, base, x, s)
        if mem_disp_fits(off, log) { at_disp(c, t, off) }
        else { at_index(c, t, sl_const(c, KC_INT(), off, 1, 0, c.sel.home), 3, 0) }
        return
    }
    mut n = 0
    if slot { n = sl_const(c, KC_SLOT(), c.v.vr[base], off, 0, c.sel.home) }
    else if off != 0 { n = sl_offset(c, m, base, off) }
    else { n = sl_reg(c, m, base) }
    let scaled = b2i(s == log && log > 0)
    if wide && (c.v.uses[r] == 1 || only_address(c, r)) {
        at_index(c, n, sl_reg(c, m, m.ins.a[r]), if m.ins.op[r] == O_SEXT() { 6 } else { 2 }, scaled)
        return
    }
    at_index(c, n, sl_reg(c, m, x), 3, scaled)
}

fn at_index(mut c: A64, n: int, x: int, ext: int, scaled: int) {
    c.at.slot = NONE()
    c.at.n = n
    c.at.m = x
    c.at.ext = ext
    c.at.scaled = scaled
    c.at.off = 0
}

// Is there a cheaper block to add a constant to this base than the one with the access?
fn addr_hoist(c: A64, m: Ir, base: int) -> bool {
    let op = m.ins.op[base]
    if op == O_ADDR() || op == O_CONST() { return c.sel.home != c.sel.cur }
    return sl_home(c, base, m) != c.sel.cur
}

// Emits a load or store with the address in c.at
fn em_mem(mut c: A64, w: int, f: int, d: int, log: int) -> int {
    if c.at.slot >= 0 {
        let i = em(c, w, f + (MK_MEMS() << KIND_SHIFT()), d, NONE(), NONE(), NONE())
        c.s.x[i] = c.at.slot
        c.s.y[i] = c.at.off
        c.s.a[i] = log
        return i
    }
    if c.at.m >= 0 { return em(c, mem_index(w, c.at.ext, c.at.scaled), f + RO_N() + RO_M(), d, c.at.n, c.at.m, NONE()) }
    return em(c, mem_disp(w, c.at.off, log), f + RO_N(), d, c.at.n, NONE(), NONE())
}

fn sl_addr_of(mut c: A64, m: Ir, v: int, log: int) {
    sl_addr(c, m, m.ins.a[v], m.ins.b[v], (m.ins.k[v] >> 4) & 15, m.ins.x[v], log)
}

// ---- loads and stores ------------------------------------------------------------------------
fn sl_load(mut c: A64, m: Ir, v: int) {
    let d = c.v.vr[v]
    if d == 0 { return }
    let f = m.ins.k[v] & 15
    let form = c.v.form[v]
    let log = mem_log(f)
    mut to = d
    if f == M_F16() || f == M_BF16() {
        to = new_f(c)
        em_dn(c, if f == M_F16() { W_FCVT_SH() } else { W_SHLL_H() }, d, to)
    }
    mut w = enc_load(f, b2i(m.ins.ty[v] == T_I32() && form != LF_SEXT()))
    if form == LF_OTHER() {
        w = enc_load(if f <= M_I32() { M_F32() } else if f == M_I64() { M_F64() } else if f == M_F32() { M_U32() } else { M_I64() }, 0)
    }
    sl_addr_of(c, m, v, log)
    em_mem(c, w, RO_D(), to, log)
}

// Skips operations that do not change the low `bits` bits
fn sl_low(c: A64, m: Ir, v: int, bits: int) -> int {
    mut r = v
    while true {
        let op = m.ins.op[r]
        if c.v.uses[r] != 1 { return r }
        if op == O_TRUNC() || op == O_ZEXT() || op == O_SEXT() { r = m.ins.a[r] }
        else if (op == O_ZEXT8() || op == O_SEXT8()) && bits <= 8 { r = m.ins.a[r] }
        else if (op == O_ZEXT16() || op == O_SEXT16()) && bits <= 16 { r = m.ins.a[r] }
        else if op == O_AND() && is_const(m, m.ins.b[r]) {
            let mask = (1 << bits) - 1
            if bits > 32 || (const_of(m, m.ins.b[r]) & mask) != mask { return r }
            r = m.ins.a[r]
        }
        else { return r }
    }
    return r
}

fn sl_store(mut c: A64, m: Ir, v: int) {
    let f = m.ins.k[v] & 15
    let log = mem_log(f)
    let val = m.ins.c[v]
    if f <= M_I64() {
        let low = if f == M_I64() { val } else { sl_low(c, m, val, 8 << log) }
        let r = sl_look(c, m, low)
        if r >= 0 && f >= M_U32() {
            let ty = T_F32() + b2i(f == M_I64())
            // Bits that come out of a fp register go to memory from there
            if m.ins.op[r] == O_BITS() && m.ins.k[r] == ty {
                sl_store_as(c, m, v, M_F32() + b2i(f == M_I64()), sl_reg(c, m, m.ins.a[r]))
                return
            }
            if (m.ins.op[r] == O_FTOSI() || m.ins.op[r] == O_FTOUI()) && m.ins.k[r] == ty && m.ins.ty[r] == ty - 2 {
                let t = new_f(c)
                sl_store_as(c, m, v, M_F32() + b2i(f == M_I64()), t)
                em_dn(c, enc_ftoi_s(b2i(m.ins.op[r] == O_FTOUI()), ty - T_F32()), t, sl_reg(c, m, m.ins.a[r]))
                return
            }
        }
        sl_store_as(c, m, v, f, sl_regz(c, m, low))
        return
    }
    if f == M_F16() || f == M_BF16() {
        let t = new_f(c)
        sl_store_as(c, m, v, f, t)
        em_dn(c, if f == M_F16() { W_FCVT_HS() } else { W_BFCVT() }, t, sl_reg(c, m, val))
        return
    }
    if f <= M_F64() {
        let r = sl_root(m, val)
        let like = if f == M_F64() { M_I64() } else { M_U32() }
        if m.ins.op[r] == O_CONST() {
            let bits = if f == M_F64() { m.ins.x[r] } else { sext32(m.ins.x[r]) }
            sl_store_as(c, m, v, like, if bits == 0 { XZ() } else { sl_const(c, KC_INT(), bits, b2i(f == M_F64()), 0, c.sel.home) })
            return
        }
        let b = sl_look(c, m, val)
        if b >= 0 {
            if m.ins.op[b] == O_BITS() && m.ins.k[b] <= T_I64() {
                sl_store_as(c, m, v, like, sl_regz(c, m, m.ins.a[b]))
                return
            }
        }
    }
    sl_store_as(c, m, v, f, sl_reg(c, m, val))
}

fn sl_store_as(mut c: A64, m: Ir, v: int, f: int, d: int) {
    sl_addr_of(c, m, v, mem_log(f))
    em_mem(c, enc_store(f), RO_DR(), d, mem_log(f))
}

// ---- atomic operations ---------------------------------------------------------------------------
fn sl_atomic(mut c: A64, m: Ir, v: int) {
    let op = m.ins.op[v]
    if op == O_FENCE() {
        em(c, W_DMB(), 0, NONE(), NONE(), NONE(), NONE())
        return
    }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let ty = if op == O_ASTORE() { m.ins.ty[b] } else { m.ins.ty[v] }
    let sf = b2i(ty == T_I64())
    let want = c.v.vr[v]
    let zero = b2i(want == 0) * 31
    let d = if want == 0 { NONE() } else { want }
    let fd = if want == 0 { 0 } else { RO_D() }
    if op == O_ALOAD() {
        em(c, enc_ldar(sf) + zero, fd + RO_N(), d, sl_reg(c, m, a), NONE(), NONE())
    } else if op == O_ASTORE() {
        em(c, enc_stlr(sf), RO_DR() + RO_N(), sl_regz(c, m, b), sl_reg(c, m, a), NONE(), NONE())
    } else if op == O_ACAS() {
        let old = if want == 0 { new_x(c) } else { want }
        em(c, enc_cas(sf), RO_DR() + RO_N() + RO_M() + RO_MW(), sl_regz(c, m, m.ins.c[v]), sl_reg(c, m, a), old, NONE())
        em_copy(c, old, sl_reg(c, m, b))
    } else {
        let kind = if op == O_AADD() { 0 } else if op == O_AAND() { 1 } else if op == O_AXOR() { 2 } else if op == O_AOR() { 3 } else { 8 }
        // There is no atomic "and", only "clear these bits"
        let t = if op == O_AAND() { new_x(c) } else { 0 }
        em(c, enc_atom(kind, sf) + zero, fd + RO_N() + RO_M(), d, sl_reg(c, m, a), if op == O_AAND() { t } else { sl_regz(c, m, b) }, NONE())
        if op == O_AAND() { em_dm(c, enc_logr(1, 1, sf, 0, 0) + (31 << 5), t, sl_reg(c, m, b)) }
    }
}

// ---- calls -------------------------------------------------------------------------------------------
fn CLOB_LINK() -> int { return 0x40030000 }     // x16, x17, x30: every call
fn CLOB_UPPER() -> int { return 1 << 31 }       // the upper halves of v8..v15, which nobody saves
fn CLOB_C() -> int { return ((0 - 1) << 48) + (255 << 32) + 0xC003FFFF }
fn CLOB_KEEPS() -> int { return 0x4003000F }

fn call_new(mut c: A64, list: int, count: int, clob: int, name: int, area: int) -> int {
    ints_push(c.c.count, count)
    ints_push(c.c.clob, clob)
    ints_push(c.c.name, name)
    ints_push(c.c.area, area)
    c.sel.calls += 1
    return ints_push(c.c.list, list)
}

// Moves for the arguments from operand `first` on. fixed < 0: convention of the language; otherwise the
// one of C on this system with so many arguments that are not variadic. Returns the bytes on the stack
fn call_args(mut c: A64, m: Ir, v: int, first: int, fixed: int) -> int {
    let n = m.ins.b[v]
    mut nx = 0
    mut nf = 0
    mut area = 0
    mut i = first
    while i < n {
        let u = use_at(m, v, i)
        let ty = m.ins.ty[u]
        let loose = fixed >= 0 && i >= fixed && !c.sel.linux    // macOS has all of these on the stack
        let src = sl_any(c, m, u)
        if ty <= T_I64() && nx < 8 && !loose {
            move_add(c.l, nx, src, ty)
            nx += 1
        } else if ty > T_I64() && nf < 8 && !loose {
            move_add(c.l, 32 + nf, src, ty)
            nf += 1
        } else {
            let size = if ty == T_V() { 16 } else if fixed >= 0 && !loose && !c.sel.linux && (ty == T_I32() || ty == T_F32()) { 4 } else { 8 }
            area = (area + size - 1) & (0 - size)
            move_add(c.l, 0 - 2 - area, src, ty)
            area += size
        }
        i += 1
    }
    return (area + 15) & (0 - 16)
}

// The register of result i among results of the types that stand in the pool at `at`
fn result_reg(m: Ir, at: int, i: int) -> int {
    let fp = m.pool.d[at + i] > T_I64()
    mut n = 0
    mut j = 0
    while j < i {
        if (m.pool.d[at + j] > T_I64()) == fp { n += 1 }
        j += 1
    }
    return if fp { 32 + n } else { n }
}

// The register of result i of a call when only the call and the proj behind it tell the types.
// A C function returns a structure in registers of one kind
fn result_told(m: Ir, call: int, i: int, ty: int) -> int {
    let fp = ty > T_I64()
    if m.ins.op[call] == O_CALLX() { return if fp { 32 + i } else { i } }
    mut n = 0
    mut v = call
    mut j = 0
    while j < i {
        if (m.ins.ty[v] > T_I64()) == fp { n += 1 }
        v = m.ins.nx[v]
        j += 1
    }
    return if fp { 32 + n } else { n }
}

fn call_results(mut c: A64, m: Ir, v: int) -> int {
    let from = c.l.dst.n
    let to = if m.ins.op[v] == O_CALL() { fun_find(m, m.ins.x[v]) } else { 0 - 1 }
    mut used = 0
    mut e = v + 1
    while e != 0 {
        let r = e - 1
        let i = if r == v { 0 } else { m.ins.x[r] }
        if c.v.vr[r] != 0 {
            let at = if to >= 0 { result_reg(m, m.fun.rets[to], i) } else { result_told(m, v, i, m.ins.ty[r]) }
            used += 1 << at
            move_add(c.l, c.v.vr[r], at, m.ins.ty[r])
        }
        e = c.v.next[r]
    }
    let n = c.l.dst.n - from
    if n > 0 {
        let i = em(c, 0, MK_DEFS() << KIND_SHIFT(), NONE(), NONE(), NONE(), NONE())
        c.s.x[i] = from
        c.s.y[i] = n
    }
    return used
}

fn sl_call(mut c: A64, m: Ir, v: int) {
    let op = m.ins.op[v]
    let used = call_results(c, m, v)
    const_close(c)
    let from = c.l.dst.n
    let k = m.ins.k[v]
    let fixed = if op != O_CALLX() { 0 - 1 } else if (k >> 16) != 0 { (k >> 16) - 1 } else { m.ins.b[v] }
    let area = call_args(c, m, v, b2i(op == O_CALLP()), fixed)
    let n = c.l.dst.n - from
    mut clob = CLOB_C()
    if op == O_CALLX() && (k & A_KEEPS()) != 0 { clob = bor(CLOB_KEEPS(), used) }
    if op == O_CALL() {
        let known = c.sel.clob.d[fun_find(m, m.ins.x[v])]
        if known != 0 { clob = bor(known, CLOB_LINK()) }
    }
    let row = call_new(c, from, n, clob, if op == O_CALLP() { 0 - 1 } else { m.ins.x[v] }, area)
    if op == O_CALLP() { em(c, W_BLR(), RO_N() + (MK_CALL() << KIND_SHIFT()), NONE(), sl_reg(c, m, use_at(m, v, 0)), NONE(), NONE()) }
    else { em(c, W_BL(), MK_CALL() << KIND_SHIFT(), NONE(), NONE(), NONE(), NONE()) }
    let i = c.s.cnt - 1
    c.s.x[i] = row
    // The step of a loop counter that is an argument must stand above the call
    mut j = 0
    while j < n {
        touch(c, c.l.src.d[from + j], i)
        j += 1
    }
}

// A call of a C function with three integers and no result
fn sl_call3(mut c: A64, m: Ir, name: int, x: int, y: int, z: int) {
    const_close(c)
    let from = c.l.dst.n
    move_add(c.l, 0, sl_any(c, m, x), T_I64())
    move_add(c.l, 1, sl_any(c, m, y), T_I64())
    move_add(c.l, 2, sl_any(c, m, z), T_I64())
    let row = call_new(c, from, 3, CLOB_C(), name, 0)
    let i = em(c, W_BL(), MK_CALL() << KIND_SHIFT(), NONE(), NONE(), NONE(), NONE())
    c.s.x[i] = row
    mut j = 0
    while j < 3 {
        touch(c, c.l.src.d[from + j], i)
        j += 1
    }
}

// ---- copying and filling memory --------------------------------------------------------------------------
// Pieces of a short area: 16 bytes at a time, the last piece overlaps the one in front of it
fn piece_log(n: int) -> int {
    if n >= 16 { return 4 }
    if n >= 8 { return 3 }
    if n >= 4 { return 2 }
    if n >= 2 { return 1 }
    return 0
}
fn piece_format(log: int) -> int {
    if log == 4 { return M_V() }
    if log == 3 { return M_I64() }
    return log * 2
}

// Emits the accesses of one side; regs holds a register for every piece
fn sl_pieces(mut c: A64, m: Ir, base: int, n: int, load: bool, regs: Ints) {
    let log = piece_log(n)
    let size = 1 << log
    let f = piece_format(log)
    mut i = (n + size - 1) / size - 1
    while i >= 0 {
        sl_addr(c, m, base, 0 - 1, 0, min2(i * size, n - size), log)
        if load { em_mem(c, enc_load(f, 1), RO_D(), regs.d[i], log) } else { em_mem(c, enc_store(f), RO_DR(), regs.d[i], log) }
        i -= 1
    }
}

fn sl_mcopy(mut c: A64, m: Ir, v: int) {
    let n = if is_const(m, m.ins.c[v]) { const_of(m, m.ins.c[v]) } else { 0 - 1 }
    if n < 0 || n > 64 {
        sl_call3(c, m, c.sel.nm_move, m.ins.a[v], m.ins.b[v], m.ins.c[v])
        return
    }
    if n == 0 { return }
    let size = 1 << piece_log(n)
    let pieces = (n + size - 1) / size
    c.work.n = 0
    mut i = 0
    while i < pieces {
        ints_push(c.work, if size == 16 { new_v(c) } else { new_x(c) })
        i += 1
    }
    // The areas may overlap: everything is read before anything is written
    sl_pieces(c, m, m.ins.a[v], n, false, c.work)
    sl_pieces(c, m, m.ins.b[v], n, true, c.work)
}

fn sl_mfill(mut c: A64, m: Ir, v: int) {
    let n = if is_const(m, m.ins.c[v]) { const_of(m, m.ins.c[v]) } else { 0 - 1 }
    if n < 0 || n > 64 {
        sl_call3(c, m, c.sel.nm_set, m.ins.a[v], m.ins.b[v], m.ins.c[v])
        return
    }
    if n == 0 { return }
    let byte = m.ins.b[v]
    let konst = is_const(m, byte)
    let one = if konst { const_of(m, byte) & 255 } else { 0 }
    let log = piece_log(n)
    let pieces = (n + (1 << log) - 1) >> log
    let r = if konst && one == 0 && log < 4 { XZ() } else if log == 4 { new_v(c) } else { new_x(c) }
    c.work.n = 0
    mut i = 0
    while i < pieces {
        ints_push(c.work, r)
        i += 1
    }
    sl_pieces(c, m, m.ins.a[v], n, false, c.work)
    if r == XZ() { return }
    if konst {
        if log == 4 { em(c, enc_movi_16b(one), RO_D(), r, NONE(), NONE(), NONE()) }
        else {
            let e = em(c, 0, RO_D() + (MK_INT() << KIND_SHIFT()), r, NONE(), NONE(), NONE())
            c.s.x[e] = one * 0x0101010101010101
            c.s.y[e] = 1
        }
        return
    }
    if log == 4 {
        em_dn(c, enc_dup_reg(0), r, sl_reg(c, m, byte))
        return
    }
    let t = new_v(c)
    em_dn(c, enc_fmov_out(1), r, t)
    em_dn(c, enc_dup_reg(0), t, sl_reg(c, m, byte))
}

// ---- ends of blocks ---------------------------------------------------------------------------------------------
fn sl_end(mut c: A64, m: Ir, v: int) {
    let op = m.ins.op[v]
    if c.b.sn.d[c.sel.cur] == 1 {
        // Also a branch or a switch that always goes to the same block
        em(c, 0, MK_JMP() << KIND_SHIFT(), NONE(), NONE(), NONE(), NONE())
    } else if op == O_BR() {
        sl_branch(c, m, m.ins.a[v], 0, MK_BR())
    } else if op == O_RET() {
        let from = c.l.dst.n
        let n = m.ins.b[v]
        let types = m.fun.rets[c.sel.fun]
        mut j = 0
        while j < n {
            move_add(c.l, result_reg(m, types, j), sl_any(c, m, use_at(m, v, j)), m.pool.d[types + j])
            j += 1
        }
        let i = em(c, 0, MK_RET() << KIND_SHIFT(), NONE(), NONE(), NONE(), NONE())
        c.s.x[i] = from
        c.s.y[i] = n
        j = 0
        while j < n {
            touch(c, c.l.src.d[from + j], i)
            j += 1
        }
    } else if op == O_SWITCH() {
        let i = em(c, 0, RO_N() + RO_FSET() + (MK_SWITCH() << KIND_SHIFT()), NONE(), sl_reg(c, m, m.ins.a[v]), NONE(), NONE())
        c.s.x[i] = v
    } else if op == O_TRAP() {
        let i = em(c, 0, MK_TRAP() << KIND_SHIFT(), NONE(), NONE(), NONE(), NONE())
        c.s.x[i] = chk_new(c, m.ins.x[v])
    } else {
        em(c, 0, MK_DEAD() << KIND_SHIFT(), NONE(), NONE(), NONE(), NONE())
    }
}
