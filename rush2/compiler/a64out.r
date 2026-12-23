// Machine words of a function: registers and offsets are filled in, moves and stores
// around split lives are added, jumps get their distances.

struct Out {
    w: Ints,                            // words
    fix: Ints,                          // jumps to be patched: word, form of the distance, label
    label: Ints,                        // word of every label: blocks first, then what turns up
    stub: Ints,                         // cold ends of checks, STUB() numbers each
    lit: Ints,                          // float constants behind the code: label, bits, 1 for doubles
    tabs: Ints,                         // jump tables: label, switch
    rel: Ints, trap: Ints, line: Ints,  // rows for the object, places counted in words
    sfirst: Ints, snext: Ints,          // atoms by span
    cur: Ints,                          // by web: its atom in the span at hand, + 1
    load: Ints,                         // short stays that begin in this span: first bit, atom
    push: int,                          // so far sp stands below its place just now
    wall: int,                          // words before this one can be reached by a jump
    long: int,                          // 1 = tbz reaches everything by a detour, 2 = all conditional jumps
    ln: int, lm: int, ld: int, lat: int, // the last multiplication: registers of its factors and of its result, words written before it
    val: int
}

fn out_new() -> Out {
    return Out { w: ints_new(1024), fix: ints_new(256), label: ints_new(64), stub: ints_new(64), lit: ints_new(16), tabs: ints_new(16), rel: ints_new(64), trap: ints_new(64), line: ints_new(64), sfirst: ints_new(64), snext: ints_new(64), cur: ints_new(64), load: ints_new(16), push: 0, wall: 0, long: 0, ln: 0, lm: 0, ld: 0, lat: 0, val: 0 }
}

fn out_word(mut c: A64, w: int) { ints_push(c.out.w, w) }

fn out_label_new(mut c: A64) -> int { return ints_push(c.out.label, 0) }
fn out_label_here(mut c: A64, l: int) {
    c.out.label.d[l] = c.out.w.n
    c.out.wall = c.out.w.n
}

fn FIX_B() -> int { return 0 }          // 26 bits
fn FIX_CC() -> int { return 1 }         // 19 bits: b.cond, cbz, literals
fn FIX_TB() -> int { return 2 }         // 14 bits
fn FIX_ADR() -> int { return 3 }

fn out_fix(mut c: A64, w: int, form: int, label: int) {
    ints_push(c.out.fix, c.out.w.n)
    ints_push(c.out.fix, form)
    ints_push(c.out.fix, label)
    out_word(c, w)
}

fn out_rel(mut c: A64, kind: int, name: int) {
    ints_push(c.out.rel, c.out.w.n)
    ints_push(c.out.rel, kind)
    ints_push(c.out.rel, name)
}

// ---- memory ---------------------------------------------------------------------------------
// What a load or store of a whole register with a constant offset does, for finding pairs:
// kind + (load << 4), -1 for everything else
fn pair_form(w: int) -> int {
    if ((w >> 27) & 7) != 7 || ((w >> 24) & 2) != 0 { return 0 - 1 }
    let size = (w >> 30) & 3
    let v = (w >> 26) & 1
    let opc = (w >> 22) & 3
    if ((w >> 24) & 1) == 0 && (w & 0x200C00) != 0 { return 0 - 1 }
    if v == 0 {
        if size < 2 { return 0 - 1 }
        if opc == 2 { return if size == 2 { 5 + 16 } else { 0 - 1 } }
        if opc > 2 { return 0 - 1 }
        return size - 2 + 16 * opc
    }
    if size == 0 && opc >= 2 { return 4 + 16 * (opc & 1) }
    if size >= 2 && opc < 2 { return size + 16 * opc }
    return 0 - 1
}

fn pair_log(form: int) -> int {
    let k = form & 15
    return if k == 1 || k == 3 { 3 } else if k == 4 { 4 } else { 2 }
}

fn pair_offset(w: int, log: int) -> int {
    if ((w >> 24) & 1) == 1 { return ((w >> 10) & 4095) << log }
    return ((w >> 12) & 511) - 2 * ((w >> 12) & 256)
}

// Adds a word; a load or store next to the previous one becomes a pair with it
fn out_mem(mut c: A64, w: int) {
    let n = c.out.w.n
    if n > c.out.wall {
        let p = c.out.w.d[n - 1]
        let form = pair_form(w)
        if form >= 0 && ((p ^ w) & (31 << 5)) == 0 {
            if pair_form(p) == form {
                let log = pair_log(form)
                let o1 = pair_offset(p, log)
                let o2 = pair_offset(w, log)
                let low = min2(o1, o2)
                let load = form >> 4
                let r1 = p & 31
                let r2 = w & 31
                let clash = load == 1 && (r1 == r2 || ((form & 15) != 4 && (form & 15) != 2 && (form & 15) != 3 && r1 == ((w >> 5) & 31)))
                if max2(o1, o2) - low == 1 << log && (low & ((1 << log) - 1)) == 0 && low >= 0 - (64 << log) && low < (64 << log) && !clash {
                    let first = if o1 < o2 { r1 } else { r2 }
                    let second = r1 + r2 - first
                    c.out.w.d[n - 1] = enc_pair(form & 15, load, low >> log) + (second << 10) + (w & (31 << 5)) + first
                    c.out.wall = n
                    return
                }
            }
        }
    }
    out_word(c, w)
}

// Load or store relative to sp; w has the form with a scaled offset
fn out_sp(mut c: A64, w: int, r: int, place: int, log: int) {
    let off = place + c.out.push
    if mem_disp_fits(off, log) {
        out_mem(c, mem_disp(w, off, log) + (SP() << 5) + (r & 31))
        return
    }
    // An integer that is loaded carries its address first; everything else borrows x17 or x16
    let load = ((w >> 26) & 1) == 0 && ((w >> 22) & 3) != 0
    let t = if load { r } else if r == 17 { 16 } else { 17 }
    let low = if (off & ((1 << log) - 1)) == 0 { off & 4095 } else { 0 }
    out_sp_address(c, t, off - low)
    out_word(c, mem_disp(w, low, log) + (t << 5) + (r & 31))
}

// Copies 16 bytes inside the frame
fn out_sp_copy(mut c: A64, to: int, from: int) {
    let load = enc_load(M_I64(), 0)
    let store = enc_store(M_I64())
    let a = from + c.out.push
    let b = to + c.out.push
    let near = mem_disp_fits(a, 3) && mem_disp_fits(a + 8, 3) && mem_disp_fits(b, 3) && mem_disp_fits(b + 8, 3)
    out_sp(c, load, 16, from, 3)
    if near {
        out_sp(c, load, 17, from + 8, 3)
        out_sp(c, store, 16, to, 3)
        out_sp(c, store, 17, to + 8, 3)
        return
    }
    out_sp(c, store, 16, to, 3)
    out_sp(c, load, 16, from + 8, 3)
    out_sp(c, store, 16, to + 8, 3)
}

fn out_sp_address(mut c: A64, r: int, off: int) {
    if off < 0 { out_word(c, enc_addi(2, 1, 0 - off) + (SP() << 5) + r) }
    else if off < 4096 { out_word(c, enc_addi(0, 1, off) + (SP() << 5) + r) }
    else if off < 0x1000000 {
        out_word(c, enc_addi(0, 1, off & ~4095) + (SP() << 5) + r)
        if (off & 4095) != 0 { out_word(c, enc_addi(0, 1, off & 4095) + (r << 5) + r) }
    } else {
        out_int(c, r, off, 1)
        out_word(c, enc_addx(0, 1, 3, 0) + (r << 16) + (SP() << 5) + r)
    }
}

// The area with the arguments the caller put on the stack
fn out_arg_offset(c: A64) -> int { return if c.frame.on == 1 { c.frame.size } else { 0 } }

fn type_format(ty: int) -> int {
    if ty == T_I32() { return M_U32() }
    if ty == T_I64() { return M_I64() }
    if ty == T_F32() { return M_F32() }
    if ty == T_F64() { return M_F64() }
    return M_V()
}

// ---- constants ---------------------------------------------------------------------------------
fn half_of(x: int, i: int) -> int { return (x >> (16 * i)) & 65535 }

fn out_int32(mut c: A64, r: int, x: int) {
    let lo = x & 65535
    let hi = x >> 16
    if hi == 0 { out_word(c, enc_mov16(2, 0, 0, lo) + r) }
    else if lo == 0 { out_word(c, enc_mov16(2, 0, 1, hi) + r) }
    else if hi == 65535 { out_word(c, enc_mov16(0, 0, 0, 65535 - lo) + r) }
    else if lo == 65535 { out_word(c, enc_mov16(0, 0, 1, 65535 - hi) + r) }
    else if logic_code(x, 0) >= 0 { out_word(c, enc_logi(1, 0, logic_code(x, 0)) + (31 << 5) + r) }
    else {
        out_word(c, enc_mov16(2, 0, 0, lo) + r)
        out_word(c, enc_mov16(3, 0, 1, hi) + r)
    }
}

// Is x a logical immediate but for one quarter, as 0xCCCCCCCCCCCCCCCD for divisions by ten? The number of that
// quarter + 4 * the number of one that can stand in its place, -1 = no
fn logic_but_one(x: int) -> int {
    mut i = 0
    while i < 4 {
        mut j = 0
        while j < 4 {
            if half_of(x, i) != half_of(x, j) && logic_code(x ^ ((half_of(x, i) ^ half_of(x, j)) << (16 * i)), 1) >= 0 { return i + 4 * j }
            j += 1
        }
        i += 1
    }
    return 0 - 1
}

// Number of instructions for an integer
fn int_words(value: int, sf: int) -> int {
    let x = if sf == 0 { zext32(value) } else { value }
    if logic_code(x, 1) >= 0 { return 1 }
    mut zeros = 0
    mut ones = 0
    mut i = 0
    while i < 4 {
        if half_of(x, i) == 0 { zeros += 1 }
        if half_of(x, i) == 65535 { ones += 1 }
        i += 1
    }
    if (x >> 32) == 0 && x != 0 {
        if half_of(x, 0) == 65535 || half_of(x, 1) == 65535 || logic_code(x, 0) >= 0 { return 1 }
    }
    let n = max2(4 - max2(zeros, ones), 1)
    return if n > 2 && logic_but_one(x) >= 0 { 2 } else { n }
}

fn out_int(mut c: A64, r: int, value: int, sf: int) {
    let x = if sf == 0 { zext32(value) } else { value }
    if x >= 0 && x <= 0xFFFFFFFF {
        out_int32(c, r, x)
        return
    }
    let code = logic_code(x, 1)
    if code >= 0 {
        out_word(c, enc_logi(1, 1, code) + (31 << 5) + r)
        return
    }
    mut zeros = 0
    mut ones = 0
    mut i = 0
    while i < 4 {
        if half_of(x, i) == 0 { zeros += 1 }
        if half_of(x, i) == 65535 { ones += 1 }
        i += 1
    }
    let low = zext32(x)
    if lsr64(x, 32) == low && zeros == 0 && ones == 0 {
        out_int32(c, r, low)
        out_word(c, enc_logr(1, 0, 1, 0, 32) + (r << 16) + (r << 5) + r)
        return
    }
    if zeros < 2 && ones < 2 {
        let k = logic_but_one(x)
        if k >= 0 {
            let q = k & 3
            out_word(c, enc_logi(1, 1, logic_code(x ^ ((half_of(x, q) ^ half_of(x, k >> 2)) << (16 * q)), 1)) + (31 << 5) + r)
            out_word(c, enc_mov16(3, 1, q, half_of(x, q)) + r)
            return
        }
    }
    let skip = if ones > zeros { 65535 } else { 0 }
    mut first = true
    i = 0
    while i < 4 {
        let h = half_of(x, i)
        if h != skip {
            if first { out_word(c, if skip == 0 { enc_mov16(2, 1, i, h) + r } else { enc_mov16(0, 1, i, 65535 - h) + r }) }
            else { out_word(c, enc_mov16(3, 1, i, h) + r) }
            first = false
        }
        i += 1
    }
    if first { out_word(c, enc_mov16(if skip == 0 { 2 } else { 0 }, 1, 0, 0) + r) }
}

// kind: 0 single, 1 double, 2 all 128 bits (zero only)
fn out_flt(mut c: A64, r: int, bits: int, kind: int) {
    let d = r & 31
    if bits == 0 {
        out_word(c, W_MOVI0() + d)
        return
    }
    let code = fimm_code(bits, kind)
    if code >= 0 {
        out_word(c, enc_fmovi(kind, code) + d)
        return
    }
    // A load from behind the code does not reach far enough in very long functions
    if int_words(bits, kind) <= 2 || c.out.long == 2 {
        out_int(c, 16, bits, kind)
        out_word(c, enc_fmov_in(kind) + (16 << 5) + d)
        return
    }
    mut i = 0
    while i < c.out.lit.n {
        if c.out.lit.d[i + 1] == bits && c.out.lit.d[i + 2] == kind { break }
        i += 3
    }
    if i == c.out.lit.n {
        ints_push(c.out.lit, out_label_new(c))
        ints_push(c.out.lit, bits)
        ints_push(c.out.lit, kind)
    }
    out_fix(c, enc_literal(2 + kind) + d, FIX_CC(), c.out.lit.d[i])
}

fn out_address(mut c: A64, m: Ir, r: int, name: int) {
    let here = c.sel.here.d[name] == 1
    out_rel(c, if here { R_PAGE() } else { R_GOTPAGE() }, name)
    out_word(c, W_ADRP() + r)
    out_rel(c, if here { R_LOW() } else { R_GOTLOW() }, name)
    out_word(c, (if here { enc_addi(0, 1, 0) } else { enc_load(M_I64(), 0) }) + (r << 5) + r)
}

fn out_const(mut c: A64, m: Ir, r: int, row: int) {
    let kind = c.k.kind.d[row]
    let val = c.k.val.d[row]
    let aux = c.k.aux.d[row]
    if kind == KC_INT() { out_int(c, r, val, aux) }
    else if kind == KC_FLT() { out_flt(c, r, val, aux) }
    else if kind == KC_ADDR() { out_address(c, m, r, val) }
    else if kind == KC_SLOT() { out_sp_address(c, r, c.frame.base + c.z.off.d[val] + aux) }
    else if kind == KC_ARG() { out_arg(c, r, val, aux) }
}

fn out_arg(mut c: A64, r: int, off: int, ty: int) {
    let f = type_format(ty)
    let w = enc_load(f, 0)
    if c.frame.on == 1 && c.frame.align > 16 {
        // sp was rounded down, x29 was not
        assert(mem_disp_fits(c.frame.saves + off, mem_log(f)), "too many arguments")
        out_word(c, mem_disp(w, c.frame.saves + off, mem_log(f)) + (29 << 5) + (r & 31))
        return
    }
    out_sp(c, w, r, out_arg_offset(c) + off, mem_log(f))
}

// ---- moves -----------------------------------------------------------------------------------------
fn place_offset(c: A64, p: int) -> int { return c.frame.base + c.frame.off.d[p - PLACE()] }

fn out_move(mut c: A64, m: Ir, dst: int, src: int, ty: int) {
    if dst >= 0 && dst < PLACE() {
        if src < 0 { out_const(c, m, dst, 0 - 2 - src) }
        else if src < PLACE() { out_copy(c, dst, src) }
        else {
            let f = type_format(ty)
            out_sp(c, enc_load(f, 0), dst, place_offset(c, src), mem_log(f))
        }
        return
    }
    // To memory: into a place whole registers, on the stack for arguments what the type says
    let f = type_format(ty)
    let off = if dst >= 0 { place_offset(c, dst) } else { 0 - 2 - dst }
    let log = mem_log(f)
    if src >= 0 && src < PLACE() {
        out_sp(c, enc_store(f), src, off, log)
        return
    }
    if src >= 0 {
        if ty == T_V() {
            out_sp_copy(c, off, place_offset(c, src))
            return
        }
        let g = if log == 2 { M_U32() } else { M_I64() }
        out_sp(c, enc_load(g, 0), 16, place_offset(c, src), log)
        out_sp(c, enc_store(g), 16, off, log)
        return
    }
    out_const_to_memory(c, m, 0 - 2 - src, off, log)
}

fn out_const_to_memory(mut c: A64, m: Ir, row: int, off: int, log: int) {
    let kind = c.k.kind.d[row]
    let val = c.k.val.d[row]
    if kind == KC_UNDEF() { return }
    let g = if log == 2 { M_U32() } else { M_I64() }
    if (kind == KC_INT() || kind == KC_FLT()) && val == 0 {
        out_sp(c, enc_store(g), 31, off, min2(log, 3))
        if log == 4 { out_sp(c, enc_store(g), 31, off + 8, 3) }
        return
    }
    if log == 4 {
        // Only an argument of the caller can be a vector here
        if c.frame.on == 1 && c.frame.align > 16 {
            out_arg(c, 16, val, T_I64())
            out_sp(c, enc_store(g), 16, off, 3)
            out_arg(c, 16, val + 8, T_I64())
            out_sp(c, enc_store(g), 16, off + 8, 3)
        } else { out_sp_copy(c, off, out_arg_offset(c) + val) }
        return
    }
    if kind == KC_FLT() { out_int(c, 16, val, c.k.aux.d[row]) }
    else if kind == KC_ARG() { out_arg(c, 16, val, if log == 2 { T_I32() } else { T_I64() }) }
    else { out_const(c, m, 16, row) }
    out_sp(c, enc_store(g), 16, off, log)
}

fn out_copy(mut c: A64, dst: int, src: int) {
    if dst == src { return }
    if dst < 32 && src < 32 { out_word(c, enc_logr(1, 0, 1, 0, 0) + (src << 16) + (31 << 5) + dst) }
    else if dst >= 32 && src >= 32 { out_word(c, W_MOVV() + ((src & 31) << 16) + ((src & 31) << 5) + (dst & 31)) }
    else if dst < 32 { out_word(c, enc_fmov_out(1) + ((src & 31) << 5) + dst) }
    else { out_word(c, enc_fmov_in(1) + (src << 5) + (dst & 31)) }
}

// The first value of a circle of moves waits below sp; signal handlers of macOS leave 128 bytes alone. On Linux sp goes down for it
fn out_aside(mut c: A64, place: int, ty: int, back: bool) {
    if !c.sel.linux {
        out_aside_at(c, place, ty, back, 0 - 112)
        return
    }
    if !back {
        out_word(c, enc_addi(2, 1, 16) + (SP() << 5) + SP())
        c.out.push = 16
    }
    out_aside_at(c, place, ty, back, 0 - 16)
    if back {
        out_word(c, enc_addi(0, 1, 16) + (SP() << 5) + SP())
        c.out.push = 0
    }
}

fn out_aside_at(mut c: A64, place: int, ty: int, back: bool, off: int) {
    if place < PLACE() {
        out_sp(c, if back { enc_load(M_V(), 0) } else { enc_store(M_V()) }, place, off, 4)
        return
    }
    let at = place_offset(c, place)
    let from = if back { off } else { at }
    let to = if back { at } else { off }
    if ty == T_V() {
        out_sp_copy(c, to, from)
        return
    }
    out_sp(c, enc_load(M_I64(), 0), 16, from, 3)
    out_sp(c, enc_store(M_I64()), 16, to, 3)
}

// ---- jumps ---------------------------------------------------------------------------------------------
fn out_jump(mut c: A64, label: int) { out_fix(c, W_B(), FIX_B(), label) }

// Conditional jump: test = 0: on the flags with condition cc; otherwise the word of cbz or tbz
fn out_branch(mut c: A64, test: int, cc: int, label: int) {
    let w = if test == 0 { W_BCC() + cc } else { test }
    let bit = test != 0 && ((test >> 25) & 1) == 1
    if (bit && c.out.long >= 1) || c.out.long >= 2 {
        // The opposite jumps over a jump that reaches everything
        let back = if test == 0 { w ^ 1 } else { w ^ (1 << 24) }
        out_word(c, back + (2 << 5))
        out_jump(c, label)
        return
    }
    out_fix(c, w, if bit { FIX_TB() } else { FIX_CC() }, label)
}

// Writes the distances; false when one does not fit, then everything is done again with detours
fn out_patch(mut c: A64) -> bool {
    mut i = 0
    while i < c.out.fix.n {
        let at = c.out.fix.d[i]
        let form = c.out.fix.d[i + 1]
        let d = c.out.label.d[c.out.fix.d[i + 2]] - at
        if form == FIX_B() { c.out.w.d[at] += d & 0x3FFFFFF }
        else if form == FIX_CC() {
            if d >= 1 << 18 || d < 0 - (1 << 18) {
                c.out.long = 2
                return false
            }
            c.out.w.d[at] += (d & 0x7FFFF) << 5
        }
        else if form == FIX_TB() {
            if d >= 1 << 13 || d < 0 - (1 << 13) {
                c.out.long = 1
                return false
            }
            c.out.w.d[at] += (d & 0x3FFF) << 5
        }
        else {
            assert(d < 1 << 18 && d >= 0 - (1 << 18), "a function is too long for its jump table")
            c.out.w.d[at] += (d & 0x7FFFF) << 5
        }
        i += 3
    }
    return true
}
