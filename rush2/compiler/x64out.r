// Bytes of a function on x86-64: registers and addresses are filled in, moves and stores around split lives are added.
// Jumps are left out while the code is written; at the end each gets the short form if it reaches, see xout_sizes.
//
// A position is a pair: bytes written so far, jumps in front of it.

struct XOut {
    b: Bytes,
    jump: Ints,                         // rows of XJUMP(): place, condition or -1 for always, label, size
    label: Ints,                        // rows of 2: position
    ref: Ints,                          // rows of XREF(): place of four bytes that lead to a label, end of the instruction, label, added, jumps
    tabs: Ints,                         // jump tables: label, number, labels
    stub: Ints,                         // rows of XSTUB(): cold ends of checks
    cold: Ints,                         // rows of XCOLD(): rare cases of conversions
    rel: Ints,                          // rows of 5: place, jumps, kind, name, added
    trap: Ints,                         // rows of 6: place, jumps, site, left, right, leaf
    line: Ints,                         // rows of 3: place, jumps, position in the source
    shift: Ints,                        // by jump: bytes of all jumps in front of it
    litlab: Ints,                       // by row of c.lit: its label + 1
    sfirst: Ints, snext: Ints,          // atoms by span
    cur: Ints,                          // by web: its atom in the span at hand, + 1
    load: Ints,                         // short stays that begin in this span: first bit, atom, atom of the web
    live: Ints,                         // by instruction: 1 = the flags are needed when it begins
    keep: int,                          // 1 = nothing written now may change the flags
    // The operand r/m: kind 0 = register rm, 1 = am, 2 = the name `to` + add, 3 = the label `to` + add
    kind: int, rm: int, to: int, add: int,
    am: XMem
}

fn XJUMP() -> int { return 4 }
fn XREF() -> int { return 5 }
fn XSTUB() -> int { return 20 }
fn XCOLD() -> int { return 8 }

fn xout_new() -> XOut {
    return XOut { b: bytes_new(4096), jump: ints_new(256), label: ints_new(256), ref: ints_new(64), tabs: ints_new(64), stub: ints_new(256), cold: ints_new(64), rel: ints_new(64), trap: ints_new(64), line: ints_new(64), shift: ints_new(64), litlab: ints_new(16), sfirst: ints_new(64), snext: ints_new(64), cur: ints_new(64), load: ints_new(16), live: ints_new(256), keep: 0, kind: 0, rm: 0, to: 0, add: 0, am: xe_mem_new() }
}

fn xout_label_new(mut c: X64) -> int {
    ints_push(c.out.label, 0)
    return ints_push(c.out.label, 0) / 2
}
fn xout_label_here(mut c: X64, l: int) {
    c.out.label.d[2 * l] = c.out.b.n
    c.out.label.d[2 * l + 1] = c.out.jump.n / XJUMP()
}

fn xout_jcc(mut c: X64, cc: int, label: int) {
    if cc == XC_NEF() {
        xout_jcc(c, XC_NE(), label)
        xout_jcc(c, XC_P(), label)
        return
    }
    if cc == XC_EQF() {
        let over = xout_label_new(c)
        xout_jcc(c, XC_P(), over)
        xout_jcc(c, XC_E(), label)
        xout_label_here(c, over)
        return
    }
    ints_push(c.out.jump, c.out.b.n)
    ints_push(c.out.jump, cc)
    ints_push(c.out.jump, label)
    ints_push(c.out.jump, 2)
}
fn xout_jump(mut c: X64, label: int) { xout_jcc(c, 0 - 1, label) }

fn xout_rel(mut c: X64, at: int, kind: int, name: int, add: int) {
    ints_push(c.out.rel, at)
    ints_push(c.out.rel, c.out.jump.n / XJUMP())
    ints_push(c.out.rel, kind)
    ints_push(c.out.rel, name)
    ints_push(c.out.rel, add)
}

// ---- the operand r/m -----------------------------------------------------------------------------
fn xrm_reg(mut c: X64, r: int) {
    c.out.kind = 0
    c.out.rm = r & 15
}
fn xrm_mem(mut c: X64, base: int, index: int, scale: int, disp: int) {
    c.out.kind = 1
    c.out.am.base = base
    c.out.am.index = index
    c.out.am.scale = scale
    c.out.am.disp = disp
    c.out.am.rip = 0
}
fn xrm_far(mut c: X64, kind: int, to: int, add: int) {
    c.out.kind = kind
    c.out.to = to
    c.out.add = add
    c.out.am.base = 0 - 1
    c.out.am.index = 0 - 1
    c.out.am.disp = 0
    c.out.am.rip = 1
}
// The place `off` bytes above rsp, reached from rbp where that is shorter
fn xrm_frame(mut c: X64, off: int, index: int, scale: int) {
    let from = off + 8 - c.frame.size
    if c.frame.on == 1 && c.frame.record == 1 && c.frame.align == 16 && (xe_short(from) || !xe_short(off)) { xrm_mem(c, RBP(), index, scale, from) }
    else { xrm_mem(c, RSP(), index, scale, off + c.frame.moved) }
}
// The area with the arguments the caller put on the stack
fn xrm_arg(mut c: X64, off: int) {
    if c.frame.on == 1 && c.frame.record == 1 { xrm_mem(c, RBP(), 0 - 1, 0, 16 + off) }
    else { xrm_mem(c, RSP(), 0 - 1, 0, (if c.frame.on == 1 { c.frame.size } else { 0 }) + 8 + off + c.frame.moved) }
}
fn xrm_literal(mut c: X64, row: int) {
    ints_fill_up(c.out.litlab, c.lit.n / 4)
    if c.out.litlab.d[row] == 0 { c.out.litlab.d[row] = xout_label_new(c) + 1 }
    xrm_far(c, 3, c.out.litlab.d[row] - 1, 0)
}
fn xrm_place(mut c: X64, p: int) { xrm_frame(c, c.frame.base + c.frame.off.d[p - PLACE()], 0 - 1, 0) }

// A constant that nobody has put into a register, where it lies in memory
fn xrm_const(mut c: X64, row: int) {
    let kind = c.k.kind.d[row]
    // The upper half of a register with a number of 32 bits is zero, and some instruction may count on it
    let val = if kind == KC_INT() && c.k.aux.d[row] == 0 { zext32(c.k.val.d[row]) } else { c.k.val.d[row] }
    if kind == KC_ARG() { xrm_arg(c, val) }
    else if kind == KC_FLT() && c.k.aux.d[row] == 3 { xrm_literal(c, val) }
    else { xrm_literal(c, xlit(c, val, 0, if kind == KC_FLT() && c.k.aux.d[row] == 2 { 16 } else { 8 })) }
}

fn xrm_uses(c: X64, r: int) -> bool { return c.out.kind == 1 && (c.out.am.base == r || c.out.am.index == r) }

// The operand r/m of instruction i
fn xrm_of(mut c: X64, i: int, gap: int) {
    let f = c.p.f[i]
    if (f & XR_MEM()) == 0 {
        if (f & XR_M()) == 0 { return }
        if (f & XR_MOK()) != 0 && c.p.m[i] >= VIRT() {
            let r = xrg(c, c.p.m[i], gap << 2)
            if r < 0 {
                let p = xat_place(c, c.out.cur.d[xweb_of(c, c.p.m[i])] - 1)
                if p >= PLACE() { xrm_place(c, p) } else { xrm_const(c, 0 - 2 - p) }
                return
            }
            xrm_reg(c, r)
            return
        }
        xrm_reg(c, xrg(c, c.p.m[i], gap << 2))
        return
    }
    let index = if c.p.i[i] >= 0 { xrg(c, c.p.i[i], gap << 2) } else { 0 - 1 }
    let scale = c.p.k[i] & 15
    let space = c.p.k[i] >> 4
    let x = c.p.x[i]
    if space == AS_REG() { xrm_mem(c, if c.p.m[i] >= 0 { xrg(c, c.p.m[i], gap << 2) } else { 0 - 1 }, index, scale, x) }
    else if space == AS_SLOT() { xrm_frame(c, c.frame.base + c.z.off.d[c.p.r[i]] + x, index, scale) }
    else if space == AS_NAME() { xrm_far(c, 2, c.p.r[i], x) }
    else if space == AS_LIT() { xrm_literal(c, c.p.r[i]) }
    else { xrm_arg(c, x) }
}

// One instruction with the operand r/m as it stands; x = the number behind it
fn xout_code(mut c: X64, w: int, reg: int, v: int, x: int) {
    if c.out.kind == 0 {
        xe_rr(c.out.b, w, reg & 15, v & 15, c.out.rm)
        xe_number(c.out.b, w, x)
        return
    }
    let at = xe_rm(c.out.b, w, reg & 15, v & 15, c.out.am)
    xe_number(c.out.b, w, x)
    xout_far(c, at)
}
fn xout_far(mut c: X64, at: int) {
    if c.out.kind == 2 { xout_rel(c, at, R_PC32(), c.out.to, c.out.add - (c.out.b.n - at - 4)) }
    if c.out.kind == 3 {
        ints_push(c.out.ref, at)
        ints_push(c.out.ref, c.out.b.n)
        ints_push(c.out.ref, c.out.to)
        ints_push(c.out.ref, c.out.add)
        ints_push(c.out.ref, c.out.jump.n / XJUMP())
    }
}

// ---- registers ------------------------------------------------------------------------------
// The register of v at the place `bit` of the span at hand, -1 if it is in memory
fn xrg(mut c: X64, v: int, bit: int) -> int {
    if v < VIRT() { return v }
    let a = c.out.cur.d[xweb_of(c, v)] - 1
    let r = c.ra.p.reg.d[c.ra.t.piece.d[a]]
    if r >= 0 { return r }
    mut x = c.ra.t.sub.d[a]
    while x != 0 {
        if (c.ra.t.live.d[x - 1] & bit) != 0 { return c.ra.p.reg.d[c.ra.t.piece.d[x - 1]] }
        x = c.ra.t.wnext.d[x - 1]
    }
    return 0 - 1
}

// The same for moves, which also take values from memory
fn xrg_place(mut c: X64, v: int, bit: int) -> int {
    if v < VIRT() { return v }
    let r = xrg(c, v, bit)
    if r >= 0 { return r }
    return xat_place(c, c.out.cur.d[xweb_of(c, v)] - 1)
}

// Has v just been written to a register although it lives in memory, or has its only
// definition to be kept there as well? Then its place, otherwise -1
fn xrg_store(mut c: X64, v: int) -> int {
    let w = xweb_of(c, v)
    if c.ra.w.slot.d[w] == 0 { return 0 - 1 }
    let r = c.ra.p.reg.d[c.ra.t.piece.d[c.out.cur.d[w] - 1]]
    if r >= 0 && c.ra.w.early.d[w] == 0 { return 0 - 1 }
    return PLACE() + c.ra.w.slot.d[w] - 1
}

fn xout_after(mut c: X64, m: Ir, v: int, gap: int) {
    if v < VIRT() { return }
    let p = xrg_store(c, v)
    if p >= 0 { xout_move(c, m, p, xrg(c, v, gap << 3), xkind_type(c.t.kind.d[v - VIRT()])) }
}

// ---- constants ---------------------------------------------------------------------------------
fn xout_int(mut c: X64, r: int, value: int, sf: int) {
    let x = if sf == 0 { zext32(value) } else { value }
    if x == 0 && c.out.keep == 0 { xe_rr(c.out.b, XW_MOVS() - 0x58, r, 0, r) } else { xe_mov_imm(c.out.b, r, x) }
}

// kind: 0 single, 1 double, 2 all 128 bits, 3 a literal
fn xout_flt(mut c: X64, r: int, bits: int, kind: int) {
    if bits == 0 && kind != 3 {
        xe_rr(c.out.b, xw_fvec(XF_XOR(), 0), r & 15, r & 15, r & 15)
        return
    }
    if kind == 3 {
        if c.lit.d[4 * bits] == 0 - 1 && c.lit.d[4 * bits + 1] == 0 - 1 {
            xe_rr(c.out.b, xw_int(0x176), r & 15, r & 15, r & 15)
            return
        }
        xrm_literal(c, bits)
    } else { xrm_literal(c, xlit(c, bits, 0, 8)) }
    xout_code(c, if kind == 3 { XW_MOVUPS() } else { xw_fload(kind) }, r, 0, 0)
}

fn xout_const(mut c: X64, m: Ir, r: int, row: int) {
    let kind = c.k.kind.d[row]
    let val = c.k.val.d[row]
    let aux = c.k.aux.d[row]
    if kind == KC_INT() { xout_int(c, r, val, aux) }
    else if kind == KC_FLT() { xout_flt(c, r, val, aux) }
    else if kind == KC_ADDR() { xout_address(c, r, val) }
    else if kind == KC_SLOT() {
        xrm_frame(c, c.frame.base + c.z.off.d[val] + aux, 0 - 1, 0)
        xout_code(c, XW_LEA() + XW_W(), r, 0, 0)
    }
    else if kind == KC_ARG() {
        xrm_arg(c, val)
        xout_code(c, xw_load(type_format(aux), 0), r, 0, 0)
    }
}

fn xout_address(mut c: X64, r: int, name: int) {
    xrm_far(c, 2, name, 0)
    if c.sel.here.d[name] == 1 {
        xout_code(c, XW_LEA() + XW_W(), r, 0, 0)
        return
    }
    let at = xe_rm(c.out.b, XW_MOV() + XW_W(), r, 0, c.out.am)
    xout_rel(c, at, R_GOTPC32(), name, 0)
}

// ---- moves -----------------------------------------------------------------------------------------
fn xw_vload(ty: int) -> int { return if ty == TY_WIDE() { XW_MOVUPS() + XW_L() } else { xw_load(type_format(ty), 0) } }
fn xw_vstore(ty: int) -> int { return if ty == TY_WIDE() { XW_MOVUPSS() + XW_L() } else { xw_store(type_format(ty)) } }
// Eight bytes at a time
fn xout_words(ty: int) -> int { return if ty == TY_WIDE() { 4 } else if ty == T_V() { 2 } else { 1 } }

fn xout_copy(mut c: X64, dst: int, src: int, ty: int) {
    if dst == src { return }
    if dst < 32 && src < 32 { xe_mov(c.out.b, 1, dst, src) }
    else if dst >= 32 && src >= 32 { xe_rr(c.out.b, XW_MOVAPS() + b2i(ty == TY_WIDE()) * XW_L(), dst & 15, 0, src & 15) }
    else if dst < 32 { xe_rr(c.out.b, xw_movdr(1), src & 15, 0, dst) }
    else { xe_rr(c.out.b, xw_movd(1), dst & 15, 0, src) }
}

// r/m = memory that a move writes: a place, or the stack for arguments
fn xrm_target(mut c: X64, dst: int, more: int) {
    if dst >= 0 { xrm_frame(c, c.frame.base + c.frame.off.d[dst - PLACE()] + more, 0 - 1, 0) } else { xrm_mem(c, RSP(), 0 - 1, 0, 0 - 2 - dst + more) }
}
fn xrm_source(mut c: X64, src: int, more: int) {
    if src >= 0 { xrm_frame(c, c.frame.base + c.frame.off.d[src - PLACE()] + more, 0 - 1, 0) } else { xrm_arg(c, c.k.val.d[0 - 2 - src] + more) }
}

fn xout_move(mut c: X64, m: Ir, dst: int, src: int, ty: int) {
    if dst >= 0 && dst < PLACE() {
        if src < 0 { xout_const(c, m, dst, 0 - 2 - src) }
        else if src < PLACE() { xout_copy(c, dst, src, ty) }
        else {
            xrm_place(c, src)
            xout_code(c, xw_vload(ty), dst, 0, 0)
        }
        return
    }
    if src >= 0 && src < PLACE() {
        xrm_target(c, dst, 0)
        xout_code(c, xw_vstore(ty), src, 0, 0)
        return
    }
    if src < 0 {
        let row = 0 - 2 - src
        let kind = c.k.kind.d[row]
        if kind == KC_UNDEF() { return }
        if kind == KC_INT() || (kind == KC_FLT() && c.k.aux.d[row] < 3) {
            xout_number(c, dst, if kind == KC_INT() && c.k.aux.d[row] == 0 { zext32(c.k.val.d[row]) } else { c.k.val.d[row] }, ty)
            return
        }
        if kind != KC_ARG() {
            let t = xpar_spare(c, if kind == KC_FLT() { 2 } else { 0 })
            if t >= 0 {
                xout_const(c, m, t, row)
                xrm_target(c, dst, 0)
                xout_code(c, xw_store(type_format(ty)), t, 0, 0)
                return
            }
            // rax makes room for a moment; the word below rsp is free for that, and dst does not lie there
            xe_push(c.out.b, RAX())
            if kind == KC_FLT() { xout_borrow(c, dst, row) } else {
                xout_lifted(c, m, row)
                xrm_target(c, dst, 8)
                if c.out.am.base == RBP() { c.out.am.disp = c.out.am.disp - 8 }
                xout_code(c, XW_MOVS() + XW_W(), RAX(), 0, 0)
            }
            xe_pop(c.out.b, RAX())
            return
        }
    }
    xout_through(c, dst, src, ty)
}

// An address into rax while something has been pushed
fn xout_lifted(mut c: X64, m: Ir, row: int) {
    if c.k.kind.d[row] != KC_SLOT() {
        xout_const(c, m, RAX(), row)
        return
    }
    xrm_frame(c, c.frame.base + c.z.off.d[c.k.val.d[row]] + c.k.aux.d[row], 0 - 1, 0)
    if c.out.am.base == RSP() { c.out.am.disp += 8 }
    xout_code(c, XW_LEA() + XW_W(), RAX(), 0, 0)
}
// Sixteen bytes of a literal through rax, which has been pushed
fn xout_borrow(mut c: X64, dst: int, row: int) {
    mut i = 0
    while i < 2 {
        xe_mov_imm(c.out.b, RAX(), c.lit.d[4 * c.k.val.d[row] + i])
        xrm_target(c, dst, 8 * i)
        if c.out.am.base == RSP() { c.out.am.disp += 8 }
        xout_code(c, XW_MOVS() + XW_W(), RAX(), 0, 0)
        i += 1
    }
}

// A number to memory without a register
fn xout_number(mut c: X64, dst: int, x: int, ty: int) {
    xrm_target(c, dst, 0)
    if ty == T_I32() || ty == T_F32() {
        xout_code(c, XW_MOV_IMM(), 0, 0, x)
        return
    }
    if xe_fits(x) { xout_code(c, XW_MOV_IMM() + XW_W(), 0, 0, x) } else {
        xout_code(c, XW_MOV_IMM(), 0, 0, x)
        xrm_target(c, dst, 4)
        xout_code(c, XW_MOV_IMM(), 0, 0, x >> 32)
    }
    mut i = 1
    while i < xout_words(ty) {
        xrm_target(c, dst, 8 * i)
        xout_code(c, XW_MOV_IMM() + XW_W(), 0, 0, 0)
        i += 1
    }
}

// From memory to memory: through a register nobody needs, or over the stack
fn xout_through(mut c: X64, dst: int, src: int, ty: int) {
    let wide = xout_words(ty) > 1
    let t = xpar_spare(c, if wide { 2 } else { 0 })
    if t >= 0 {
        let small = ty == T_I32() || ty == T_F32()
        xrm_source(c, src, 0)
        xout_code(c, if wide { xw_vload(ty) } else { XW_MOV() + b2i(!small) * XW_W() }, t, 0, 0)
        xrm_target(c, dst, 0)
        xout_code(c, if wide { xw_vstore(ty) } else { XW_MOVS() + b2i(!small) * XW_W() }, t, 0, 0)
        return
    }
    mut i = 0
    while i < xout_words(ty) {
        xrm_source(c, src, 8 * i)
        xout_code(c, XW_PUSHM(), 0, 0, 0)
        xrm_target(c, dst, 8 * i)
        xout_code(c, XW_POPM(), 0, 0, 0)
        i += 1
    }
}

// The first value of a circle of moves waits on the stack, whose end moves for as long as that takes: beyond what a
// function without calls keeps below it. The flags stay
fn xout_aside(mut c: X64, place: int, ty: int, back: bool) {
    if !back { xout_stack(c, 0 - 128) }
    if place < PLACE() {
        let wide = place >= 32
        let more = b2i(ty == TY_WIDE()) * XW_L()
        xrm_mem(c, RSP(), 0 - 1, 0, 0)
        if back { xout_code(c, if wide { XW_MOVUPS() + more } else { XW_MOV() + XW_W() }, place, 0, 0) } else { xout_code(c, if wide { XW_MOVUPSS() + more } else { XW_MOVS() + XW_W() }, place, 0, 0) }
    } else {
        mut i = 0
        while i < xout_words(ty) {
            if back { xrm_mem(c, RSP(), 0 - 1, 0, 8 * i) } else { xrm_frame(c, c.frame.base + c.frame.off.d[place - PLACE()] + 8 * i, 0 - 1, 0) }
            xout_code(c, XW_PUSHM(), 0, 0, 0)
            if back { xrm_frame(c, c.frame.base + c.frame.off.d[place - PLACE()] + 8 * i, 0 - 1, 0) } else { xrm_mem(c, RSP(), 0 - 1, 0, 8 * i) }
            xout_code(c, XW_POPM(), 0, 0, 0)
            i += 1
        }
    }
    if back { xout_stack(c, 128) }
}

fn xout_stack(mut c: X64, by: int) {
    xrm_mem(c, RSP(), 0 - 1, 0, by)
    xout_code(c, XW_LEA() + XW_W(), RSP(), 0, 0)
    c.frame.moved -= by
}

// ---- jumps get their size ---------------------------------------------------------------------------------
fn xout_final(c: X64, at: int, jumps: int) -> int { return at + c.out.shift.d[jumps] }
fn xout_label_at(c: X64, l: int) -> int { return xout_final(c, c.out.label.d[2 * l], c.out.label.d[2 * l + 1]) }

fn xout_shifts(mut c: X64) {
    c.out.shift.n = 0
    mut sum = 0
    mut i = 0
    while i < c.out.jump.n {
        ints_push(c.out.shift, sum)
        sum += c.out.jump.d[i + 3]
        i += XJUMP()
    }
    ints_push(c.out.shift, sum)
}

// All jumps start short; one that does not reach grows, which may push others too far. After some rounds the rest
// of the work is not worth it: every jump that is near its limit grows
fn xout_sizes(mut c: X64) {
    mut round = 0
    mut again = true
    while again {
        xout_shifts(c)
        again = false
        let limit = if round < 8 { 0 } else { 100 }
        mut i = 0
        while i < c.out.jump.n {
            if c.out.jump.d[i + 3] == 2 {
                let from = xout_final(c, c.out.jump.d[i], i / XJUMP()) + 2
                let far = xout_label_at(c, c.out.jump.d[i + 2]) - from
                if far > 127 - limit || far < limit - 128 {
                    c.out.jump.d[i + 3] = if c.out.jump.d[i + 1] < 0 { 5 } else { 6 }
                    again = true
                }
            }
            i += XJUMP()
        }
        round += 1
    }
}

fn xout_jump_bytes(mut o: Bytes, cc: int, size: int, far: int) {
    if size == 2 {
        put(o, if cc < 0 { 0xEB } else { 0x70 + cc })
        put(o, far)
        return
    }
    if cc < 0 { put(o, 0xE9) } else {
        put(o, 0x0F)
        put(o, 0x80 + cc)
    }
    put_u32(o, far)
}

fn xset_u32(mut o: Bytes, at: int, x: int) {
    mut i = 0
    while i < 4 {
        o.d[at + i] = (x >> (8 * i)) & 255
        i += 1
    }
}

// Copies the code with its jumps to the end of the object
fn xout_join(mut c: X64, mut o: Obj) {
    let start = o.text.n
    mut from = 0
    mut i = 0
    while i < c.out.jump.n {
        let at = c.out.jump.d[i]
        put_slice(o.text, c.out.b.d, from, at - from)
        from = at
        let size = c.out.jump.d[i + 3]
        xout_jump_bytes(o.text, c.out.jump.d[i + 1], size, xout_label_at(c, c.out.jump.d[i + 2]) - (o.text.n - start) - size)
        i += XJUMP()
    }
    put_slice(o.text, c.out.b.d, from, c.out.b.n - from)
    i = 0
    while i < c.out.ref.n {
        let jumps = c.out.ref.d[i + 4]
        let end = xout_final(c, c.out.ref.d[i + 1], jumps)
        xset_u32(o.text, start + xout_final(c, c.out.ref.d[i], jumps), xout_label_at(c, c.out.ref.d[i + 2]) + c.out.ref.d[i + 3] - end)
        i += XREF()
    }
    xout_tables(c, o, start)
    i = 0
    while i < c.out.rel.n {
        obj_rel(o, S_TEXT(), start + xout_final(c, c.out.rel.d[i], c.out.rel.d[i + 1]), c.out.rel.d[i + 2], c.out.rel.d[i + 3], c.out.rel.d[i + 4])
        i += 5
    }
    i = 0
    while i < c.out.trap.n {
        obj_trap(o, start + xout_final(c, c.out.trap.d[i], c.out.trap.d[i + 1]), c.out.trap.d[i + 2], c.out.trap.d[i + 3], c.out.trap.d[i + 4], c.out.trap.d[i + 5])
        i += 6
    }
    i = 0
    while i < c.out.line.n {
        obj_line(o, start + xout_final(c, c.out.line.d[i], c.out.line.d[i + 1]), c.out.line.d[i + 2])
        i += 3
    }
}

// Rows of jump tables: distances from the start of the table
fn xout_tables(mut c: X64, mut o: Obj, start: int) {
    mut i = 0
    while i < c.out.tabs.n {
        let base = xout_label_at(c, c.out.tabs.d[i])
        let n = c.out.tabs.d[i + 1]
        mut j = 0
        while j < n {
            xset_u32(o.text, start + base + 4 * j, xout_label_at(c, c.out.tabs.d[i + 2 + j]) - base)
            j += 1
        }
        i += 2 + n
    }
}
