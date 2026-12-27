// From machine instructions with virtual registers to the bytes of a function, and the functions of a module one after
// the other. See a64emit.r

// ---- flags ------------------------------------------------------------------------------------
// Does somebody still read the flags when instruction i begins? Then nothing on the way may change them
fn xout_flags(mut c: X64) {
    ints_fill(c.out.live, c.p.cnt + 1, 0)
    mut b = 0
    while b < c.b.n {
        let from = c.sp.at.d[c.b.sp.d[b]]
        let last = c.b.sp.d[b] + c.b.spn.d[b] - 1
        mut i = c.sp.at.d[last] + c.sp.n.d[last] - 1
        mut on = 0
        while i >= from {
            let f = c.p.f[i]
            if (f & XR_FSET()) != 0 { on = 0 }
            if (f & XR_FUSE()) != 0 { on = 1 }
            c.out.live.d[i] = on
            i -= 1
        }
        b += 1
    }
}

// ---- one instruction --------------------------------------------------------------------------------
// The register that field `which` names: 1 = d, 2 = n, 3 = a, 0 = none
fn xout_field(mut c: X64, i: int, gap: int, which: int) -> int {
    if which == 0 { return 0 }
    let f = c.p.f[i]
    if which == 2 && c.p.n[i] >= 0 { return xrg(c, c.p.n[i], gap << 2) }
    if which == 3 { return xrg(c, c.p.a[i], if (f & XR_A()) != 0 { gap << 2 } else { gap << 3 }) }
    return xrg(c, c.p.d[i], gap << 3)
}

fn xout_vcopy(mut c: X64, d: int, n: int, more: int) { if d != n { xe_rr(c.out.b, XW_MOVAPS() + more, d & 15, 0, n & 15) } }

// The instruction w of row i. An operation that overwrites its first operand gets it into place before
fn xout_plain(mut c: X64, i: int, gap: int) {
    let f = c.p.f[i]
    mut w = c.p.w[i]
    if w == 0 { return }
    xrm_of(c, i, gap)
    let x = c.p.y[i]
    let sf = (w >> 12) & 1
    let d = if (f & XR_D()) != 0 { xrg(c, c.p.d[i], gap << 3) } else { 0 }
    mut n = if (f & XR_N()) != 0 { xrg(c, c.p.n[i], gap << 2) } else { 0 }
    if (f & XR_TIE()) != 0 && d != n {
        let rm_is_d = (f & XR_RMD()) == 0 && c.out.kind == 0 && c.out.rm == d
        if rm_is_d && (f & XR_SWAP()) != 0 { xrm_reg(c, n) }
        else if rm_is_d {
            // Only a difference comes here: d = n - d
            assert((w & 0xFFF) == 0x2B && c.out.live.d[i + 1] == 0, "the second operand is overwritten too early")
            xe_rr(c.out.b, XW_NEG() + (w & XW_W()), 0, 0, d)
            xe_rr(c.out.b, xw_alu(XA_ADD(), sf), d, 0, n)
            return
        }
        else if (f & XR_SWAP()) != 0 && xrm_uses(c, d) {
            xout_code(c, XW_MOV() + (w & XW_W()), d, 0, 0)
            xrm_reg(c, n)
        }
        else { xe_mov(c.out.b, 1, d, n) }
    }
    if (f & XR_RMD()) != 0 { xrm_reg(c, d) }
    if (f & XR_LOCK()) != 0 { put(c.out.b, 0xF0) }
    if (f & XR_IMM()) != 0 && c.out.kind == 0 && xout_short(c, w, c.out.rm, x) { return }
    let reg = xout_field(c, i, gap, (w >> 24) & 3)
    let v = xout_field(c, i, gap, (w >> 26) & 3)
    if (w & 0x10000000) == 0 {
        xout_code(c, w, reg, v, x)
        return
    }
    let a = (xrg(c, c.p.a[i], gap << 2) & 15) << 4
    if c.out.kind == 0 {
        xe_rr(c.out.b, w, reg & 15, v & 15, c.out.rm)
        put(c.out.b, a)
        return
    }
    let at = xe_rm(c.out.b, w, reg & 15, v & 15, c.out.am)
    put(c.out.b, a)
    xout_far(c, at)
}

// Shorter forms with a number: a register against a number, tests
fn xout_short(mut c: X64, w: int, r: int, x: int) -> bool {
    let k = w & 0xFEFFF
    let sf = (w >> 12) & 1
    if (w & 0x3000) == 0x2000 { return false }
    if x == 0 && ((k & 0xFFFF) == 0x8081 || (k & 0xFFFF) == 0x8083) && ((w >> 16) & 7) == XA_CMP() {
        xe_rr(c.out.b, XW_TEST() + (sf << 12), r, 0, r)
        return true
    }
    if (k & 0xFFFF) == 0x8081 {
        xe_alu_imm(c.out.b, (w >> 16) & 7, sf, r, x)
        return true
    }
    if k == 0x80F7 {
        xe_test_imm(c.out.b, sf, r, x)
        return true
    }
    return false
}

fn xout_shift(mut c: X64, i: int, gap: int) {
    let d = xrg(c, c.p.d[i], gap << 3)
    let n = xrg(c, c.p.n[i], gap << 2)
    let op = c.p.q[i] & 7
    let sf = c.p.q[i] >> 3
    let k = c.p.y[i]
    if op == XS_SHL() && d != n && k <= 3 {
        if k == 1 { xrm_mem(c, n, n, 0, 0) } else { xrm_mem(c, 0 - 1, n, k, 0) }
        xout_code(c, XW_LEA() + (sf << 12), d, 0, 0)
        return
    }
    if d != n { xe_mov(c.out.b, sf, d, n) }
    if op == XS_SHL() && k == 1 { xe_rr(c.out.b, xw_alu(XA_ADD(), sf), d, 0, d) } else { xe_shift_imm(c.out.b, op, sf, d, k) }
}

fn xout_addi(mut c: X64, d: int, n: int, x: int, sf: int, keep: int) {
    if d == n && keep == 0 {
        if x == 128 { xe_alu_imm(c.out.b, XA_SUB(), sf, d, 0 - 128) } else { xe_alu_imm(c.out.b, XA_ADD(), sf, d, x) }
        return
    }
    xrm_mem(c, n, 0 - 1, 0, x)
    xout_code(c, XW_LEA() + (sf << 12), d, 0, 0)
}

fn xout_lea(mut c: X64, i: int, gap: int) {
    let d = xrg(c, c.p.d[i], gap << 3)
    let sf = c.p.y[i]
    xrm_of(c, i, gap)
    let base = c.out.am.base
    let index = c.out.am.index
    if c.out.kind == 1 && c.p.k[i] == 0 && c.p.x[i] == 0 && index >= 0 && base >= 0 && c.out.live.d[i] == 0 && (d == base || d == index) {
        xe_rr(c.out.b, xw_alu(XA_ADD(), sf), d, 0, if d == base { index } else { base })
        return
    }
    xout_code(c, XW_LEA() + (sf << 12), d, 0, 0)
}

// d = m on condition c, otherwise n. Floats and vectors have no such instruction: a jump over a copy
fn xout_cmov(mut c: X64, i: int, gap: int) {
    let d = xrg(c, c.p.d[i], gap << 3)
    let n = xrg(c, c.p.n[i], gap << 2)
    mut cc = c.p.c[i]
    let form = c.p.y[i]
    xrm_of(c, i, gap)
    let rm_is_d = c.out.kind == 0 && c.out.rm == (d & 15)
    if form < 2 {
        if d != n {
            if rm_is_d {
                xrm_reg(c, n)
                cc = cc ^ 1
            } else if xrm_uses(c, d) {
                xout_code(c, XW_MOV() + (form << 12), d, 0, 0)
                xrm_reg(c, n)
                cc = cc ^ 1
            } else { xe_mov(c.out.b, 1, d, n) }
        }
        assert(cc != XC_EQF(), "a choice that needs two flags has the wrong direction")
        xout_code(c, XW_CMOV() + (if cc == XC_NEF() { XC_NE() } else { cc }) + (form << 12), d, 0, 0)
        if cc == XC_NEF() { xout_code(c, XW_CMOV() + XC_P() + (form << 12), d, 0, 0) }
        return
    }
    let over = xout_label_new(c)
    if rm_is_d && d != n {
        xout_jcc(c, cc, over)
        xout_vcopy(c, d, n, 0)
        xout_label_here(c, over)
        return
    }
    xout_vcopy(c, d, n, 0)
    xout_jcc(c, cc ^ 1, over)
    if c.out.kind == 0 { xout_vcopy(c, d, c.out.rm, 0) } else { xout_code(c, if form == 4 { XW_MOVUPS() } else { xw_fload(form - 2) }, d, 0, 0) }
    xout_label_here(c, over)
}

// d = n * m + a, or n * a + m when bit 5 of q is set; whichever operand shares its register with d may be overwritten
fn xout_fma(mut c: X64, i: int, gap: int) {
    let d = xrg(c, c.p.d[i], gap << 3)
    let n = xrg(c, c.p.n[i], gap << 2)
    let a = xrg(c, c.p.a[i], gap << 2)
    let q = c.p.q[i]
    let op = q & 3
    let ty = (q >> 2) & 1
    let vec = (q >> 3) & 1
    let more = ((q >> 4) & 1) * XW_L()
    xrm_of(c, i, gap)
    if (q & 32) != 0 {
        if d == a && d != n {
            xout_code(c, xw_fma(1, op, ty, vec) + more, d, n, 0)
            return
        }
        // The number that is added may share its register with d: then it is not in memory, and form 231 does it
        if c.out.kind == 0 && c.out.rm == (d & 15) && d != n {
            xrm_reg(c, a)
            xout_code(c, xw_fma(2, op, ty, vec) + more, d, n, 0)
            return
        }
        xout_vcopy(c, d, n, more)
        xout_code(c, xw_fma(1, op, ty, vec) + more, d, a, 0)
        return
    }
    if d == a { xout_code(c, xw_fma(2, op, ty, vec) + more, d, n, 0) }
    else if d == n { xout_code(c, xw_fma(0, op, ty, vec) + more, d, a, 0) }
    else if c.out.kind == 0 && c.out.rm == (d & 15) {
        xrm_reg(c, n)
        xout_code(c, xw_fma(0, op, ty, vec) + more, d, a, 0)
    } else {
        xout_vcopy(c, d, a, more)
        xout_code(c, xw_fma(2, op, ty, vec) + more, d, n, 0)
    }
}

// ---- constants, calls ---------------------------------------------------------------------------------
fn xout_made(mut c: X64, m: Ir, i: int, kind: int, gap: int) {
    if xat_place(c, c.out.cur.d[xweb_of(c, c.p.d[i])] - 1) < 0 { return }
    let r = xrg(c, c.p.d[i], gap << 3)
    let x = c.p.x[i]
    let y = c.p.y[i]
    if kind == XK_INT() { xout_int(c, r, x, y) }
    else if kind == XK_FLT() { xout_flt(c, r, x, y) }
    else if kind == XK_ADDR() { xout_address(c, r, x) }
    else if kind == XK_SLOT() {
        xrm_frame(c, c.frame.base + c.z.off.d[x] + y, 0 - 1, 0)
        xout_code(c, XW_LEA() + XW_W(), r, 0, 0)
    }
    else {
        xrm_arg(c, x)
        xout_code(c, xw_load(type_format(y), 0), r, 0, 0)
    }
}

fn xout_call(mut c: X64, m: Ir, i: int, gap: int) {
    let name = c.c.name.d[c.p.q[i]]
    // Code that knows nothing of ymm registers is slow while something stands in their upper halves
    if c.sel.wide == 1 { xe_vzeroupper(c.out.b) }
    if name < 0 {
        xe_rr(c.out.b, XW_CALLM(), 0, 0, xrg(c, c.p.n[i], gap << 2))
    } else {
        put(c.out.b, 0xE8)
        xout_rel(c, c.out.b.n, R_CALL(), name, 0)
        put_u32(c.out.b, 0)
    }
    // Calls that the compiler makes by itself have no place in the source
    if m.ins.pos[c.p.v[i]] == 0 { return }
    ints_push(c.out.line, c.out.b.n)
    ints_push(c.out.line, c.out.jump.n / XJUMP())
    ints_push(c.out.line, m.ins.pos[c.p.v[i]])
}

fn xpar_list(mut c: X64, from: int, n: int, gap: int) {
    mut j = from
    while j < from + n {
        let src = c.l.src.d[j]
        mut undef = false
        if src < NONE() { undef = c.k.kind.d[0 - 2 - src] == KC_UNDEF() }
        if !undef { xpar_add(c, c.l.dst.d[j], xrg_place(c, src, gap), c.l.ty.d[j]) }
        j += 1
    }
}

// Values that arrive in fixed registers: parameters, results
fn xout_defs(mut c: X64, m: Ir, i: int, s: int, gap: int) {
    mut j = c.p.x[i]
    let end = j + c.p.y[i]
    while j < end {
        let v = c.l.dst.d[j]
        let ty = xkind_type(c.t.kind.d[v - VIRT()])
        let to = xrg_place(c, v, gap << 3)
        xpar_add(c, to, c.l.src.d[j], ty)
        if to < PLACE() {
            let p = xrg_store(c, v)
            if p >= 0 { xpar_add(c, p, c.l.src.d[j], ty) }
        }
        j += 1
    }
    xpar_around(c, s, gap * 15, s, gap << 3)
    xpar_run(c, m)
}

// Instructions with operands in fixed registers; the moves stand in front already
fn xout_fix(mut c: X64, i: int, gap: int) {
    let what = c.p.c[i]
    let kind = what & 3
    if kind == XF_PLAIN() {
        // A shift by cl has its operand in rax
        if (c.p.f[i] & (XR_M() + XR_MEM())) == 0 { xe_rr(c.out.b, c.p.w[i], 0, 0, RAX()) } else { xout_plain(c, i, gap) }
        return
    }
    let sf = (what >> 3) & 1
    let sure = (what & XF_SURE()) != 0
    let one = (what & 16) != 0
    let free = sure && (one || kind == XF_UDIV())
    xrm_of(c, i, gap)
    let y = c.out.rm
    let cold = if free { 0 } else { xout_label_new(c) }
    let back = if free { 0 } else { xout_label_new(c) }
    if !free {
        if kind == XF_UDIV() {
            xe_rr(c.out.b, XW_TEST() + (sf << 12), y, 0, y)
            xout_jcc(c, XC_E(), cold)
        } else if sure {
            xe_alu_imm(c.out.b, XA_CMP(), sf, y, 0 - 1)
            xout_jcc(c, XC_E(), cold)
        } else {
            xrm_mem(c, y, 0 - 1, 0, 1)
            xout_code(c, XW_LEA() + (sf << 12), RDX(), 0, 0)
            xe_alu_imm(c.out.b, XA_CMP(), sf, RDX(), 1)
            xout_jcc(c, XC_BE(), cold)
        }
        xrm_reg(c, y)
        xout_cold(c, 16 + kind + 8 * sf + 32 * b2i(sure), cold, back, 0, y, 0, 0)
    }
    if kind == XF_UDIV() { xe_rr(c.out.b, XW_MOVS() - 0x58, RDX(), 0, RDX()) } else { xe_cqo(c.out.b, sf) }
    xout_code(c, c.p.w[i], 0, 0, 0)
    if !free { xout_label_here(c, back) }
}

// rax = old value, in memory op n, again until nobody came between
fn xout_loop(mut c: X64, i: int, gap: int) {
    let sf = c.p.y[i]
    let n = xrg(c, c.p.n[i], gap << 2)
    let a = xrg(c, c.p.a[i], gap << 3)
    xrm_of(c, i, gap)
    xout_code(c, XW_MOV() + (sf << 12), RAX(), 0, 0)
    let top = xout_label_new(c)
    xout_label_here(c, top)
    xe_mov(c.out.b, sf, a, RAX())
    xe_rr(c.out.b, c.p.w[i], a, 0, n)
    put(c.out.b, 0xF0)
    xout_code(c, XW_CMPXCHG() + (sf << 12), a, 0, 0)
    xout_jcc(c, XC_NE(), top)
}

// ---- rare cases ----------------------------------------------------------------------------------------------
fn xout_cold(mut c: X64, q: int, at: int, back: int, d: int, n: int, m: int, a: int) {
    ints_push(c.out.cold, q)
    ints_push(c.out.cold, at)
    ints_push(c.out.cold, back)
    ints_push(c.out.cold, d)
    ints_push(c.out.cold, n)
    ints_push(c.out.cold, m)
    ints_push(c.out.cold, a)
    ints_push(c.out.cold, 0)
}

fn xout_rare(mut c: X64, i: int, gap: int) {
    let f = c.p.f[i]
    let q = c.p.q[i]
    let kind = q & 7
    let ty = (q >> 3) & 1
    let sf = (q >> 4) & 1
    let d = xrg(c, c.p.d[i], gap << 3) & 15
    let n = if (f & XR_N()) != 0 { xrg(c, c.p.n[i], gap << 2) & 15 } else { 0 }
    let x = if (f & XR_M()) != 0 { xrg(c, c.p.m[i], gap << 2) & 15 } else { d }
    let a = if (f & XR_AW()) != 0 { xrg(c, c.p.a[i], gap << 3) & 15 } else { 0 }
    let cold = xout_label_new(c)
    let back = xout_label_new(c)
    if kind == XZ_SI() {
        // What does not fit becomes the smallest number: the only one that overflows when 1 is taken away
        xe_rr(c.out.b, xw_cvtt(ty, sf), d, 0, x)
        xe_alu_imm(c.out.b, XA_CMP(), sf, d, 1)
        xout_jcc(c, XC_O(), cold)
    } else if kind == XZ_UI32() {
        xe_rr(c.out.b, xw_cvtt(ty, 1), a, 0, x)
        xe_mov(c.out.b, 0, d, a)
        xe_rr(c.out.b, xw_alu(XA_CMP(), 1), d, 0, a)
        xout_jcc(c, XC_NE(), cold)
    } else if kind == XZ_UI64() {
        xe_rr(c.out.b, xw_cvtt(ty, 1), d, 0, x)
        xe_rr(c.out.b, XW_TEST() + XW_W(), d, 0, d)
        xout_jcc(c, XC_S(), cold)
    } else if kind == XZ_UF() {
        xe_rr(c.out.b, XW_TEST() + XW_W(), n, 0, n)
        xout_jcc(c, XC_S(), cold)
        xe_rr(c.out.b, xw_cvtsi(ty, 1), d, x, n)
    } else if kind == XZ_BF16() {
        xe_rr(c.out.b, xw_movdr(0), x, 0, d)
        xe_mov(c.out.b, 0, a, d)
        xe_shift_imm(c.out.b, XS_SHR(), 0, a, 16)
        xe_alu_imm(c.out.b, XA_AND(), 0, a, 1)
        xrm_mem(c, d, a, 0, 0x7FFF)
        xout_code(c, XW_LEA(), d, 0, 0)
        xe_rr(c.out.b, xw_ucomi(0), x, 0, x)
        xout_jcc(c, XC_P(), cold)
        xe_shift_imm(c.out.b, XS_SHR(), 0, d, 16)
    } else {
        xe_rr(c.out.b, xw_ucomi(ty), n, 0, x)
        xout_jcc(c, XC_E(), cold)
        xe_rr(c.out.b, xw_fop(if kind == XZ_MIN() { XF_MIN() } else { XF_MAX() }, ty), d, n, x)
    }
    xout_label_here(c, back)
    xout_cold(c, q, cold, back, d, n, x, a)
}

// ucomis x, number
fn xout_against(mut c: X64, ty: int, x: int, bits: int) {
    xrm_literal(c, xlit(c, bits, 0, 8))
    xout_code(c, xw_ucomi(ty), x, 0, 0)
}

fn xout_cold_div(mut c: X64, kind: int, sf: int, sure: int, y: int) {
    if kind == XF_UDIV() || sure == 1 {
        // x / 0 = 0 and x % 0 = x; x / -1 = -x and x % -1 = 0
        if kind == XF_UDIV() { xe_mov(c.out.b, sf, RDX(), RAX()) } else { xe_rr(c.out.b, XW_NEG() + (sf << 12), 0, 0, RAX()) }
        let r = if kind == XF_UDIV() { RAX() } else { RDX() }
        xe_rr(c.out.b, XW_MOVS() - 0x58, r, 0, r)
        return
    }
    // rdx = y + 1 is 1 or 0: the remainder is x or 0, and x * y is the quotient in both cases
    xe_rr(c.out.b, XW_IMUL() + (sf << 12), RDX(), 0, RAX())
    xe_rr(c.out.b, XW_IMUL() + (sf << 12), RAX(), 0, y)
}

fn xout_colds(mut c: X64) {
    mut i = 0
    while i < c.out.cold.n {
        let q = c.out.cold.d[i]
        let back = c.out.cold.d[i + 2]
        let d = c.out.cold.d[i + 3]
        let n = c.out.cold.d[i + 4]
        let x = c.out.cold.d[i + 5]
        let a = c.out.cold.d[i + 6]
        xout_label_here(c, c.out.cold.d[i + 1])
        if q >= 16 && (q & 7) != XZ_SI() {
            xout_cold_div(c, q & 3, (q >> 3) & 1, (q >> 5) & 1, n)
        } else { xout_cold_float(c, q, back, d, n, x, a) }
        xout_jump(c, back)
        i += XCOLD()
    }
}

fn xout_zero(mut c: X64, r: int) { xe_rr(c.out.b, XW_MOVS() - 0x58, r, 0, r) }

fn xout_cold_float(mut c: X64, q: int, back: int, d: int, n: int, x: int, a: int) {
    let kind = q & 7
    let ty = (q >> 3) & 1
    let sf = (q >> 4) & 1
    let other = xout_label_new(c)
    if kind == XZ_SI() {
        xout_against(c, ty, x, 0)
        xout_jcc(c, XC_P(), other)
        xout_jcc(c, XC_BE(), back)
        xe_alu_imm(c.out.b, XA_SUB(), sf, d, 1)
        xout_jump(c, back)
        xout_label_here(c, other)
        xout_zero(c, d)
    } else if kind == XZ_UI32() {
        xout_zero(c, d)
        xout_against(c, ty, x, 0)
        xout_jcc(c, XC_BE(), back)
        xe_mov_imm(c.out.b, d, 0xFFFFFFFF)
    } else if kind == XZ_UI64() {
        let half = if ty == 0 { 0x5F000000 } else { 0x43E0000000000000 }
        xout_against(c, ty, x, half)
        xout_jcc(c, XC_B(), other)
        xrm_literal(c, xlit(c, half, 0, 8))
        xout_code(c, xw_fop(XF_SUB(), ty), a, x, 0)
        xe_rr(c.out.b, xw_cvtt(ty, 1), d, 0, a)
        // The upper half of the numbers; what is too large even for that gives the sign bit already
        let all = xout_label_new(c)
        xe_rr(c.out.b, XW_TEST() + XW_W(), d, 0, d)
        xout_jcc(c, XC_S(), all)
        xe_rr(c.out.b, xw_bit(7, 1), 0, 0, d)
        put(c.out.b, 63)
        xout_jump(c, back)
        xout_label_here(c, all)
        xe_mov_imm(c.out.b, d, 0 - 1)
        xout_jump(c, back)
        xout_label_here(c, other)
        xout_zero(c, d)
    } else if kind == XZ_UF() {
        // Half of the number, the bit that falls off kept for the rounding, and twice the result
        xe_mov(c.out.b, 1, a, n)
        xe_shift_imm(c.out.b, XS_SHR(), 1, a, 1)
        xout_jcc(c, XC_AE(), other)
        xe_alu_imm(c.out.b, XA_OR(), 1, a, 1)
        xout_label_here(c, other)
        xe_rr(c.out.b, xw_cvtsi(ty, 1), d, x, a)
        xe_rr(c.out.b, xw_fop(XF_ADD(), ty), d, d, d)
    } else if kind == XZ_BF16() {
        xe_rr(c.out.b, xw_movdr(0), x, 0, d)
        xe_shift_imm(c.out.b, XS_SHR(), 0, d, 16)
        xe_alu_imm(c.out.b, XA_OR(), 0, d, 64)
    } else {
        // Equal: both have the same bits or are zeros. One of them no number: the other one
        xout_jcc(c, XC_P(), other)
        xe_rr(c.out.b, xw_fvec(if kind == XZ_MIN() { XF_OR() } else { XF_AND() }, 0), d, n, x)
        xout_jump(c, back)
        xout_label_here(c, other)
        let first = xout_label_new(c)
        xe_rr(c.out.b, xw_ucomi(ty), x, 0, x)
        xout_jcc(c, XC_P(), first)
        xout_vcopy(c, d, x, 0)
        xout_jump(c, back)
        xout_label_here(c, first)
        xout_vcopy(c, d, n, 0)
    }
}

// ---- checks -----------------------------------------------------------------------------------------------
// What the message needs of one side of a failed check: a register, a number, or memory that the cold end loads
fn xcheck_side(c: X64, side: int, form: int, val: int, n: int, r: int) -> int {
    if side == 0 { return L_NONE() }
    if side == 3 { return if val >= 0 - (1 << 23) && val < 1 << 23 { L_CONST() + (val << 8) } else { L_NONE() } }
    let x = if side == 1 { n } else { r }
    if x < 0 || form == 0 { return L_NONE() }
    return form + ((x & 15) << 8)
}

// Row of a stub: label, site, left, right, leaf, depth, undo: how, d, other register or -1, number; load: word, register,
// kind, base, index, scale, disp, to, add; 0
fn xstub_new(mut c: X64, site: int) -> int {
    let l = xout_label_new(c)
    let leaf = b2i(c.frame.on == 0 || c.frame.record == 0)
    ints_push(c.out.stub, l)
    ints_push(c.out.stub, site)
    ints_push(c.out.stub, L_NONE())
    ints_push(c.out.stub, L_NONE())
    ints_push(c.out.stub, leaf)
    ints_push(c.out.stub, if c.frame.on == 1 { c.frame.size + b2i((c.frame.kept & (1 << RBP())) != 0) } else { 0 })
    mut i = 6
    while i < XSTUB() {
        ints_push(c.out.stub, 0)
        i += 1
    }
    return c.out.stub.n - XSTUB()
}

// The word that loads what a comparison has read from memory, 0 if nobody can say
fn xcheck_load(w: int, form: int) -> int {
    if form == L_S() { return xw_fload(0) }
    if form == L_D() { return xw_fload(1) }
    let op = w & 0xFF
    if (w & 0x300) == 0 && (op == 0x80 || op == 0x3A || op == 0x38) { return XW_ZX8() }
    if (w & 0xC00) == 0x400 { return XW_ZX16() }
    return XW_MOV() + (if form == L_X() { XW_W() } else { 0 })
}

fn xout_check(mut c: X64, m: Ir, i: int, gap: int) {
    let q = c.p.q[i]
    let f = c.p.f[i]
    let w = c.p.w[i]
    let s = xstub_new(c, c.q.site.d[q])
    c.out.stub.d[s + XSTUB() - 1] = m.ins.pos[c.p.v[i]]
    let l = c.out.stub.d[s]
    if w == 0 {
        xout_jcc(c, c.p.c[i], l)
        return
    }
    let n = if (f & XR_N()) != 0 { xrg(c, c.p.n[i], gap << 2) } else { 0 - 1 }
    let d = if (f & XR_D()) != 0 { xrg(c, c.p.d[i], gap << 3) } else { 0 - 1 }
    xrm_of(c, i, gap)
    let has = (f & (XR_M() + XR_MEM())) != 0
    let kind = c.out.kind
    let r = if !has { 0 - 1 } else if kind == 0 { c.out.rm } else { 0 - 1 }
    let ls = c.q.lside.d[q]
    let rs = c.q.rside.d[q]
    mut left = xcheck_side(c, ls, c.q.lform.d[q], c.q.lval.d[q], n, r)
    mut right = xcheck_side(c, rs, c.q.rform.d[q], c.q.rval.d[q], n, r)
    if has && kind != 0 && (ls == 2 || rs == 2) {
        // The cold end loads it again, into a register that the other side does not use
        let form = if ls == 2 { c.q.lform.d[q] } else { c.q.rform.d[q] }
        let t = if n >= 0 && (n & 15) == 0 { 1 } else { 0 }
        c.out.stub.d[s + 10] = xcheck_load(w, form)
        c.out.stub.d[s + 11] = t
        c.out.stub.d[s + 12] = kind
        c.out.stub.d[s + 13] = c.out.am.base
        c.out.stub.d[s + 14] = c.out.am.index
        c.out.stub.d[s + 15] = c.out.am.scale
        c.out.stub.d[s + 16] = c.out.am.disp
        c.out.stub.d[s + 17] = c.out.to
        c.out.stub.d[s + 18] = c.out.add
        if ls == 2 { left = form + (t << 8) }
        if rs == 2 { right = form + (t << 8) }
    }
    let how = c.q.undo.d[q]
    if c.out.stub.d[s + 10] != 0 && d >= 0 && (d == c.out.am.base || d == c.out.am.index) {
        // The result has taken a register of the address: the number cannot be loaded again. A sum less the other operand is the number
        c.out.stub.d[s + 10] = 0
        mut form = L_NONE()
        if how == 1 && n >= 0 && n != d {
            form = (if ls == 2 { c.q.lform.d[q] } else { c.q.rform.d[q] }) + (d << 8)
            c.out.stub.d[s + 6] = how
            c.out.stub.d[s + 7] = d
            c.out.stub.d[s + 8] = n
            c.out.stub.d[s + 9] = c.p.y[i] * 2 + ((w >> 12) & 1)
        }
        if ls == 2 { left = form } else if n == d { left = L_NONE() }
        if rs == 2 { right = form } else if n == d { right = L_NONE() }
    } else if how >= 5 {
        // The memory has the result already
        c.out.stub.d[s + 6] = how
        c.out.stub.d[s + 8] = n
        c.out.stub.d[s + 9] = c.p.y[i] * 2 + ((w >> 12) & 1)
    } else if how > 0 && d >= 0 && (d == n || d == r) {
        // The result has taken the register of an operand
        if how == 3 || (d == n && d == r) {
            if (ls == 1 && d == n) || (ls == 2 && d == r) { left = L_NONE() }
            if (rs == 1 && d == n) || (rs == 2 && d == r) { right = L_NONE() }
        } else {
            c.out.stub.d[s + 6] = how
            c.out.stub.d[s + 7] = d
            c.out.stub.d[s + 8] = if how == 4 || !has { 0 - 1 } else if d == r { n } else if kind != 0 { c.out.stub.d[s + 11] } else { r }
            c.out.stub.d[s + 9] = c.p.y[i] * 2 + ((w >> 12) & 1)
        }
    }
    c.out.stub.d[s + 2] = left
    c.out.stub.d[s + 3] = right
    xout_plain(c, i, gap)
    xout_jcc(c, c.p.c[i], l)
}

fn xout_stubs(mut c: X64) {
    mut i = 0
    while i < c.out.stub.n {
        xout_label_here(c, c.out.stub.d[i])
        let how = c.out.stub.d[i + 6]
        if c.out.stub.d[i + 10] != 0 {
            c.out.kind = c.out.stub.d[i + 12]
            c.out.am.base = c.out.stub.d[i + 13]
            c.out.am.index = c.out.stub.d[i + 14]
            c.out.am.scale = c.out.stub.d[i + 15]
            c.out.am.disp = c.out.stub.d[i + 16]
            c.out.am.rip = b2i(c.out.kind > 1)
            c.out.to = c.out.stub.d[i + 17]
            c.out.add = c.out.stub.d[i + 18]
            if how >= 5 {
                let back = if how == 5 { XA_SUB() } else { XA_ADD() }
                let n = c.out.stub.d[i + 8]
                let x = c.out.stub.d[i + 9] >> 1
                let log = 2 + (c.out.stub.d[i + 9] & 1)
                if n >= 0 { xout_code(c, xw_alu_mem(back, log), n, 0, 0) } else { xout_code(c, xw_alu_memi(back, log, x), 0, 0, x) }
            }
            xout_code(c, c.out.stub.d[i + 10], c.out.stub.d[i + 11], 0, 0)
        }
        if how > 0 && how < 5 {
            let d = c.out.stub.d[i + 7]
            let r = c.out.stub.d[i + 8]
            let x = c.out.stub.d[i + 9] >> 1
            let sf = c.out.stub.d[i + 9] & 1
            if how == 4 { xe_rr(c.out.b, XW_NEG() + (sf << 12), 0, 0, d) }
            else if r < 0 { xe_alu_imm(c.out.b, if how == 1 { XA_SUB() } else { XA_ADD() }, sf, d, x) }
            else { xe_rr(c.out.b, xw_alu(if how == 1 { XA_SUB() } else { XA_ADD() }, sf), d, 0, r) }
        }
        xout_trap(c, i, c.out.stub.d[i + XSTUB() - 1])
        i += XSTUB()
    }
}

// The end of a failed check. Without a frame record the runtime cannot find the caller by itself: a word on the
// stack tells how far the return address is away, + 1 if the caller's rbp was saved next to it
fn xout_trap(mut c: X64, i: int, pos: int) {
    if c.out.stub.d[i + 4] == 1 { xe_push_imm(c.out.b, c.out.stub.d[i + 5]) }
    put(c.out.b, 0xE8)
    xout_rel(c, c.out.b.n, R_CALL(), c.sel.nm_trap, 0)
    put_u32(c.out.b, 0)
    ints_push(c.out.trap, c.out.b.n)
    ints_push(c.out.trap, c.out.jump.n / XJUMP())
    ints_push(c.out.trap, c.out.stub.d[i + 1])
    ints_push(c.out.trap, c.out.stub.d[i + 2])
    ints_push(c.out.trap, c.out.stub.d[i + 3])
    ints_push(c.out.trap, c.out.stub.d[i + 4])
    // The site tells where the check was written. When the code was expanded from a call, the row of the line tells the context as well
    if pos_context(pos) == 0 { return }
    ints_push(c.out.line, c.out.b.n)
    ints_push(c.out.line, c.out.jump.n / XJUMP())
    ints_push(c.out.line, pos)
}

// ---- switches ------------------------------------------------------------------------------------------------
fn xswitch_label(c: X64, b: int, rir: int) -> int {
    let s = c.g.num.d[rir]
    mut j = 0
    while j < c.b.sn.d[b] {
        let t = c.b.succ.d[c.b.sat.d[b] + j]
        if t == s { return c.lay.to.d[t] }
        if t >= c.b.nrir {
            if c.b.succ.d[c.b.sat.d[t]] == s { return c.lay.to.d[t] }
        }
        j += 1
    }
    return 0 - 1
}

// Sorts the rows (number, block) of a switch into c.work
fn xswitch_rows(mut c: X64, m: Ir, v: int) {
    c.work.n = 0
    mut i = 0
    while i < m.ins.x[v] {
        let k = m.pool.d[m.ins.b[v] + 2 * i]
        let b = m.pool.d[m.ins.b[v] + 2 * i + 1]
        ints_push(c.work, k)
        ints_push(c.work, b)
        mut j = c.work.n - 4
        while j >= 0 {
            if c.work.d[j] <= k { break }
            c.work.d[j + 2] = c.work.d[j]
            c.work.d[j + 3] = c.work.d[j + 1]
            j -= 2
        }
        c.work.d[j + 2] = k
        c.work.d[j + 3] = b
        i += 1
    }
}

fn xout_switch(mut c: X64, m: Ir, i: int, b: int, gap: int, next: int) {
    let v = c.p.q[i]
    let r = xrg(c, c.p.n[i], gap << 2)
    let t = xrg(c, c.p.d[i], gap << 3)
    let a = xrg(c, c.p.a[i], gap << 3)
    let n = m.ins.x[v]
    let other = xswitch_label(c, b, m.ins.c[v])
    xswitch_rows(c, m, v)
    let low = if n > 0 { c.work.d[0] } else { 0 }
    let high = if n > 0 { c.work.d[2 * n - 2] } else { 0 }
    let range = high - low
    if n < 5 || range < 0 || range >= 4 * n + 8 || !xe_fits(low) || !xe_fits(0 - low) {
        xout_switch_tree(c, b, r, a, 0, n, other)
        if other != next { xout_jump(c, other) }
        return
    }
    mut x = r
    if low != 0 {
        xrm_mem(c, r, 0 - 1, 0, 0 - low)
        xout_code(c, XW_LEA() + XW_W(), a, 0, 0)
        x = a
    }
    xe_alu_imm(c.out.b, XA_CMP(), 1, x, range)
    xout_jcc(c, XC_A(), other)
    let l = xout_label_new(c)
    xrm_far(c, 3, l, 0)
    xout_code(c, XW_LEA() + XW_W(), t, 0, 0)
    xrm_mem(c, t, x, 2, 0)
    xout_code(c, XW_SX32(), a, 0, 0)
    xe_rr(c.out.b, xw_alu(XA_ADD(), 1), a, 0, t)
    xe_rr(c.out.b, XW_JMPM(), 0, 0, a)
    ints_push(c.out.tabs, l)
    ints_push(c.out.tabs, range + 1)
    let at = c.out.tabs.n
    mut j = 0
    while j <= range {
        ints_push(c.out.tabs, other)
        j += 1
    }
    j = 0
    while j < c.work.n {
        c.out.tabs.d[at + c.work.d[j] - low] = xswitch_label(c, b, c.work.d[j + 1])
        j += 2
    }
}

fn xout_compare(mut c: X64, r: int, a: int, x: int) {
    if x == 0 { xe_rr(c.out.b, XW_TEST() + XW_W(), r, 0, r) }
    else if xe_fits(x) { xe_alu_imm(c.out.b, XA_CMP(), 1, r, x) }
    else {
        xe_mov_imm(c.out.b, a, x)
        xe_rr(c.out.b, xw_alu(XA_CMP(), 1), r, 0, a)
    }
}

// Rows from..to of c.work: halves until few are left; falls through when none fits
fn xout_switch_tree(mut c: X64, b: int, r: int, a: int, from: int, to: int, other: int) {
    if to - from > 3 {
        let mid = (from + to) / 2
        let l = xout_label_new(c)
        xout_compare(c, r, a, c.work.d[2 * mid])
        xout_jcc(c, XC_GE(), l)
        xout_switch_tree(c, b, r, a, from, mid, other)
        xout_jump(c, other)
        xout_label_here(c, l)
        xout_switch_tree(c, b, r, a, mid, to, other)
        return
    }
    mut i = from
    while i < to {
        xout_compare(c, r, a, c.work.d[2 * i])
        xout_jcc(c, XC_E(), xswitch_label(c, b, c.work.d[2 * i + 1]))
        i += 1
    }
}

// ---- ends of blocks --------------------------------------------------------------------------------------------
fn xout_end(mut c: X64, m: Ir, i: int, b: int, gap: int, next: int) {
    let kind = xi_kind(c.p.f[i])
    let early = c.bo.early.d[b]
    // Between a comparison and its jump only if the moves change what is compared
    let after = early != 0 && xout_early_clash(c, i, early, gap)
    if early != 0 && !after { xout_early(c, m, b, early, gap) }
    if c.out.load.n > 0 { xout_loads(c, m, gap) }
    if kind == XK_BR() {
        let at = c.b.sat.d[b]
        let yes = c.lay.to.d[c.b.succ.d[at]]
        let no = c.lay.to.d[c.b.succ.d[at + 1]]
        if yes == no && c.chain.d[b] == 0 {
            if after { xout_early(c, m, b, early, gap) }
            xout_go(c, m, yes, next)
            return
        }
        xout_plain(c, i, gap)
        c.out.keep = 1
        if after { xout_early(c, m, b, early, gap) }
        c.out.keep = 0
        // Where neither side follows, the way that is taken more often gets by with one jump
        let turn = yes == next || (no != next && edge_freq(c.b, b, c.b.succ.d[at]) < edge_freq(c.b, b, c.b.succ.d[at + 1]))
        if turn { xout_jcc(c, c.p.c[i] ^ 1, no) } else { xout_jcc(c, c.p.c[i], yes) }
        xout_go(c, m, if turn { yes } else { no }, next)
    } else if kind == XK_JMP() {
        xout_leave(c, m, b)
        xout_go(c, m, c.lay.to.d[c.b.succ.d[c.b.sat.d[b]]], next)
    } else if kind == XK_SWITCH() {
        xout_switch(c, m, i, b, gap, next)
    } else if kind == XK_RET() {
        xpar_list(c, c.p.x[i], c.p.y[i], gap)
        // A result that is in its place already occupies its register here
        xpar_around(c, c.b.sp.d[b] + c.b.spn.d[b] - 1, gap * 15, c.b.sp.d[b] + c.b.spn.d[b] - 1, gap)
        xpar_run(c, m)
        if c.frame.on == 1 { xframe_remove(c) }
        if c.sel.wide == 1 { xe_vzeroupper(c.out.b) }
        xe_ret(c.out.b)
    } else if kind == XK_TRAP() {
        let s = xstub_new(c, c.q.site.d[c.p.q[i]])
        xout_trap(c, s, m.ins.pos[c.p.v[i]])
        c.out.stub.n = s
    } else {
        xe_ud2(c.out.b)
    }
}

// Goes on with block t
fn xout_go(mut c: X64, m: Ir, t: int, next: int) {
    if t == next { return }
    if xlay_is_short(c, t) { xout_body(c, m, t, 0 - 1) } else { xout_jump(c, t) }
}

// Do these moves change a register that comparison i reads?
fn xout_early_clash(mut c: X64, i: int, first: int, gap: int) -> bool {
    let f = c.p.f[i]
    let mem = (f & XR_MEM()) != 0
    let n = if (f & XR_N()) != 0 { xrg(c, c.p.n[i], gap << 2) } else { NONE() }
    let x = if (mem || (f & XR_M()) != 0) && c.p.m[i] >= 0 { xrg(c, c.p.m[i], gap << 2) } else { NONE() }
    let y = if mem && c.p.i[i] >= 0 { xrg(c, c.p.i[i], gap << 2) } else { NONE() }
    mut r = first
    while r != 0 {
        let d = c.bo.dst.d[r - 1]
        if d == n || d == x || d == y { return true }
        r = c.bo.next.d[r - 1]
    }
    return (f & XR_FUSE()) != 0
}

fn xout_early(mut c: X64, m: Ir, b: int, first: int, gap: int) {
    let s = c.b.sp.d[b] + c.b.spn.d[b] - 1
    xpar_rows(c, first)
    xpar_around(c, s, bor(SPAN_EDGE(), gap * 15), s, gap)
    xpar_run(c, m)
}

// Moves on the way to the only successor, with the frame coming or going
fn xout_leave(mut c: X64, m: Ir, b: int) {
    let after = xframe_after(c, b)
    if after == 1 && c.frame.on == 0 { xframe_make(c) }
    if c.bo.ends.d[b] != 0 {
        let s = c.b.succ.d[c.b.sat.d[b]]
        xpar_rows(c, c.bo.ends.d[b])
        xpar_around(c, c.b.sp.d[b] + c.b.spn.d[b] - 1, SPAN_EDGE(), c.b.sp.d[s], 1)
        xpar_run(c, m)
    }
    if after == 0 && c.frame.on == 1 { xframe_remove(c) }
}

// ---- blocks --------------------------------------------------------------------------------------------------------
fn xout_span_start(mut c: X64, s: int) {
    c.out.load.n = 0
    mut a = c.out.sfirst.d[s]
    while a != 0 {
        let i = a - 1
        c.out.cur.d[c.ra.p.web.d[c.ra.t.piece.d[i]]] = a
        mut x = c.ra.t.sub.d[i]
        while x != 0 {
            let first = c.ra.t.live.d[x - 1] & (0 - c.ra.t.live.d[x - 1])
            if (first & (SPAN_GAPS() << 1)) != 0 {
                ints_push(c.out.load, first)
                ints_push(c.out.load, x - 1)
                ints_push(c.out.load, i)
            }
            x = c.ra.t.wnext.d[x - 1]
        }
        a = c.out.snext.d[i]
    }
}

fn xout_loads(mut c: X64, m: Ir, gap: int) {
    mut i = 0
    while i < c.out.load.n {
        if c.out.load.d[i] == gap << 1 {
            let p = c.ra.t.piece.d[c.out.load.d[i + 1]]
            xout_move(c, m, c.ra.p.reg.d[p], xat_place(c, c.out.load.d[i + 2]), xkind_type(c.t.kind.d[c.ra.p.web.d[p]]))
        }
        i += 3
    }
}

fn xout_ins(mut c: X64, m: Ir, i: int, s: int, b: int, gap: int) {
    let f = c.p.f[i]
    let kind = xi_kind(f)
    c.out.keep = c.out.live.d[i]
    if kind == XK_CALL() || kind == XK_FIX() {
        let row = c.p.q[i]
        let from = c.c.list.d[row]
        // Rosetta takes the upper half of mul and imul for unused when only mulx reads it, and does not write rdx.
        // A move that names rdx prevents that
        let still = kind == XK_FIX() && (c.p.w[i] & 0xEFFF) == 0x2EF6 && xrg_place(c, c.l.src.d[from], gap) == RDX()
        xpar_list(c, from, c.c.count.d[row], gap)
        xpar_around(c, s, gap * 3, s, gap << 1)
        xpar_run(c, m)
        if still { xe_mov(c.out.b, 1, RDX(), RDX()) }
    }
    if c.out.load.n > 0 { xout_loads(c, m, gap) }
    if kind == XK_OP() { xout_plain(c, i, gap) }
    else if kind == XK_COPY() {
        let ty = xkind_type(c.t.kind.d[c.p.d[i] - VIRT()])
        let to = xrg_place(c, c.p.d[i], gap << 3)
        let from = xrg_place(c, c.p.n[i], gap)
        xpar_around(c, s, gap * 15, s, gap)
        if to != from && to >= 0 { xout_move(c, m, to, from, ty) }
        if to >= 0 && to < PLACE() { xout_after(c, m, c.p.d[i], gap) }
        c.out.keep = 0
        return
    }
    else if kind <= XK_ARG() {
        xout_made(c, m, i, kind, gap)
        if xat_place(c, c.out.cur.d[xweb_of(c, c.p.d[i])] - 1) < 0 { return }
    }
    else if kind == XK_ADDI() { xout_addi(c, xrg(c, c.p.d[i], gap << 3), xrg(c, c.p.n[i], gap << 2), c.p.x[i], c.p.y[i], c.out.live.d[i]) }
    else if kind == XK_LEA() { xout_lea(c, i, gap) }
    else if kind == XK_CALL() { xout_call(c, m, i, gap) }
    else if kind == XK_DEFS() { xout_defs(c, m, i, s, gap) }
    else if kind == XK_CHK() { xout_check(c, m, i, gap) }
    else if kind == XK_FIX() { xout_fix(c, i, gap) }
    else if kind == XK_BRX() {
        xout_plain(c, i, gap)
        xout_jcc(c, c.p.c[i], c.lay.to.d[c.b.succ.d[c.b.sat.d[b] + c.p.q[i]]])
    }
    else if kind == XK_SHI() { xout_shift(c, i, gap) }
    else if kind == XK_CMOV() { xout_cmov(c, i, gap) }
    else if kind == XK_SET() {
        let d = xrg(c, c.p.d[i], gap << 3)
        xe_rr(c.out.b, xw_set(c.p.c[i]), 0, 0, d)
        xe_rr(c.out.b, XW_ZX8(), d, 0, d)
    }
    else if kind == XK_BSWAP() {
        let d = xrg(c, c.p.d[i], gap << 3)
        let n = xrg(c, c.p.n[i], gap << 2)
        if d != n { xe_mov(c.out.b, c.p.y[i], d, n) }
        xe_bswap(c.out.b, c.p.y[i], d)
    }
    else if kind == XK_FMA() { xout_fma(c, i, gap) }
    else if kind == XK_COLD() { xout_rare(c, i, gap) }
    else if kind == XK_LOOP() { xout_loop(c, i, gap) }
    if (f & XR_D()) != 0 { xout_after(c, m, c.p.d[i], gap) }
    if (f & XR_AW()) != 0 { xout_after(c, m, c.p.a[i], gap) }
    c.out.keep = 0
}

fn xout_body(mut c: X64, m: Ir, b: int, next: int) {
    c.frame.on = xframe_before(c, b)
    let from = c.b.sp.d[b]
    let end = from + c.b.spn.d[b]
    if c.frame.has.d[b] == 1 && c.frame.on == 0 { xframe_make(c) }
    mut s = from
    while s < end {
        let at = c.sp.at.d[s]
        let n = c.sp.n.d[s]
        xout_span_start(c, s)
        if c.bo.start.d[s] != 0 {
            c.out.keep = if n > 0 { c.out.live.d[at] } else { 0 }
            xpar_rows(c, c.bo.start.d[s])
            if s > from { xpar_around(c, s - 1, SPAN_EDGE(), s, 1) }
            else {
                let p = c.b.pred.d[c.b.pat.d[b]]
                xpar_around(c, c.b.sp.d[p] + c.b.spn.d[p] - 1, SPAN_EDGE(), s, 1)
            }
            xpar_run(c, m)
            c.out.keep = 0
        }
        if s == from && c.frame.has.d[b] == 0 && c.frame.on == 1 { xframe_remove(c) }
        mut k = 0
        while k < n {
            let gap = 1 << (4 * k)
            if s + 1 == end && k + 1 == n { xout_end(c, m, at + k, b, gap, next) } else { xout_ins(c, m, at + k, s, b, gap) }
            k += 1
        }
        s += 1
    }
}

// ---- functions -----------------------------------------------------------------------------------------------------------
// Values with one definition whose place in memory is needed: is it filled there, or on
// the ways that lead to it?
fn xstore_plan(mut c: X64) {
    mut w = 0
    while w < c.t.kind.n {
        c.ra.w.early.d[w] = 0
        if c.ra.w.up.d[w] == w && c.ra.w.slot.d[w] > 0 && c.ra.w.defs.d[w] == 1 { c.ra.w.early.d[w] = xstore_early(c, w) }
        w += 1
    }
}

fn xstore_early(mut c: X64, w: int) -> int {
    xweb_hold(c, w)
    mut ways = 0
    mut a = c.ra.w.first.d[w]
    while a != 0 {
        let i = a - 1
        a = c.ra.t.wnext.d[i]
        let memory = xat_place(c, i) >= PLACE()
        if memory && ((c.ra.t.refs.d[i] & SPAN_WRITES()) != 0 || c.ra.t.phi.d[i] != 0) { return 1 }
        if memory && (c.ra.t.live.d[i] & 1) != 0 {
            let s = c.ra.t.span.d[i]
            let b = c.sp.block.d[s]
            if s > c.b.sp.d[b] {
                if xat_place(c, c.lv.mark.d[s - 1] - 1) < PLACE() { ways += c.b.freq.d[b] }
            } else {
                mut j = 0
                while j < c.b.pn.d[b] {
                    let p = c.b.pred.d[c.b.pat.d[b] + j]
                    if xat_place(c, c.lv.mark.d[c.b.sp.d[p] + c.b.spn.d[p] - 1] - 1) < PLACE() { ways += edge_freq(c.b, p, b) }
                    j += 1
                }
            }
        }
    }
    return b2i(ways > xweb_def_freq(c, w))
}

fn xout_spans(mut c: X64) {
    ints_fill(c.out.sfirst, c.sp.cnt, 0)
    ints_fill(c.out.snext, c.ra.t.span.n, 0)
    ints_fill(c.out.cur, c.t.kind.n, 0)
    mut w = 0
    while w < c.t.kind.n {
        if c.ra.w.up.d[w] == w {
            mut a = c.ra.w.first.d[w]
            while a != 0 {
                let s = c.ra.t.span.d[a - 1]
                c.out.snext.d[a - 1] = c.out.sfirst.d[s]
                c.out.sfirst.d[s] = a
                a = c.ra.t.wnext.d[a - 1]
            }
        }
        w += 1
    }
}

// Behind the code: literals of 16 bytes, then of 8, then jump tables
fn xout_behind(mut c: X64) {
    ints_fill_up(c.out.litlab, c.lit.n / 4)
    mut size = 16
    while size >= 8 {
        mut i = 0
        while i < c.lit.n / 4 {
            if c.out.litlab.d[i] != 0 && (c.lit.d[4 * i + 2] == 16) == (size == 16) {
                xout_label_here(c, c.out.litlab.d[i] - 1)
                put_u64(c.out.b, c.lit.d[4 * i])
                if size == 16 { put_u64(c.out.b, c.lit.d[4 * i + 1]) }
            }
            i += 1
        }
        size -= 8
    }
    mut i = 0
    while i < c.out.tabs.n {
        xout_label_here(c, c.out.tabs.d[i])
        mut j = 0
        while j < c.out.tabs.d[i + 1] {
            put_u32(c.out.b, 0)
            j += 1
        }
        i += 2 + j
    }
}

fn xout_bytes(mut c: X64, m: Ir) {
    c.out.b.n = 0
    c.out.jump.n = 0
    c.out.ref.n = 0
    c.out.tabs.n = 0
    c.out.stub.n = 0
    c.out.cold.n = 0
    c.out.rel.n = 0
    c.out.trap.n = 0
    c.out.line.n = 0
    c.out.litlab.n = 0
    ints_fill(c.out.label, 2 * c.b.n, 0)
    mut i = 0
    while i < c.lay.order.n {
        let b = c.lay.order.d[i]
        xout_label_here(c, b)
        xout_body(c, m, b, if i + 1 < c.lay.order.n { c.lay.order.d[i + 1] } else { 0 - 1 })
        i += 1
    }
    xout_colds(c)
    xout_stubs(c)
    xout_behind(c)
}

// What calls of this function change
fn xout_clobbers(mut c: X64, f: int) {
    // rax always, so that 0 means unknown
    mut mask = bor(c.ra.used & ~XKEPT(), 1)
    mut i = 0
    while i < c.c.clob.n {
        mask = bor(mask, c.c.clob.d[i])
        i += 1
    }
    i = 0
    while i < c.l.dst.n {
        let r = c.l.dst.d[i]
        if r >= 0 && r < VIRT() { mask = bor(mask, 1 << r) }
        i += 1
    }
    c.sel.clob.d[f] = mask
}

fn xout_function(mut c: X64, m: Ir, mut o: Obj, f: int) {
    xstore_plan(c)
    xframe_plan(c)
    xframe_blocks(c)
    xbound_build(c)
    xout_spans(c)
    xlay_blocks(c)
    xout_flags(c)
    xout_bytes(c, m)
    xout_sizes(c)
    xout_clobbers(c, f)
    while (o.text.n & 63) != 0 { put(o.text, 0xCC) }
    let start = o.text.n
    xout_join(c, o)
    let size = o.text.n - start
    obj_sym(o, m.fun.name[f], S_TEXT(), start, size)
    ints_push(o.funs.name, m.fun.name[f])
    ints_push(o.funs.start, start)
    ints_push(o.funs.size, size)
}
