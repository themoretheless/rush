// From machine instructions with virtual registers to the words of a function, and
// the functions of a module one after the other.

// ---- registers ------------------------------------------------------------------------------
// The register of v at the place `bit` of the span at hand
fn rg(mut c: A64, v: int, bit: int) -> int {
    if v < VIRT() { return v & 31 }
    let a = c.out.cur.d[web_of(c, v)] - 1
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
fn rg_place(mut c: A64, v: int, bit: int) -> int {
    if v < VIRT() { return v }
    let r = rg(c, v, bit)
    if r >= 0 { return r }
    return at_place(c, c.out.cur.d[web_of(c, v)] - 1)
}

// Has v just been written to a register although it lives in memory, or has its only
// definition to be kept there as well? Then its place, otherwise -1
fn rg_store(mut c: A64, v: int) -> int {
    let w = web_of(c, v)
    if c.ra.w.slot.d[w] == 0 { return 0 - 1 }
    let r = c.ra.p.reg.d[c.ra.t.piece.d[c.out.cur.d[w] - 1]]
    if r >= 0 && c.ra.w.early.d[w] == 0 { return 0 - 1 }
    return PLACE() + c.ra.w.slot.d[w] - 1
}

// Stores what the instruction has written if that belongs into memory
fn out_after(mut c: A64, m: Ir, v: int, gap: int) {
    if v < VIRT() { return }
    let p = rg_store(c, v)
    if p >= 0 { out_move(c, m, p, rg(c, v, gap << 3), kind_type(c.t.kind.d[v - VIRT()])) }
}

fn word_n(mut c: A64, i: int, gap: int) -> int { return (rg(c, c.p.n[i], gap << 2) & 31) << 5 }

fn out_plain(mut c: A64, i: int, gap: int) {
    let f = c.p.f[i]
    mut w = c.p.w[i]
    if (f & RO_DR()) != 0 { w += rg(c, c.p.d[i], gap << 2) & 31 }
    else if (f & RO_D()) != 0 { w += rg(c, c.p.d[i], gap << 3) & 31 }
    if (f & RO_N()) != 0 {
        w += (rg(c, c.p.n[i], gap << 2) & 31) << 5
    }
    if (f & RO_M()) != 0 {
        w += (rg(c, c.p.m[i], gap << 2) & 31) << 16
    }
    if (f & RO_A()) != 0 { w += (rg(c, c.p.a[i], gap << 2) & 31) << 10 }
    if ((w >> 24) & 127) == 27 {
        c.out.ln = (w >> 5) & 31
        c.out.lm = (w >> 16) & 31
        c.out.ld = w & 31
        c.out.lat = c.out.w.n
    }
    if w != 0 { out_mem(c, w) }
}

// ---- constants, addresses, slots -----------------------------------------------------------------
fn out_made(mut c: A64, m: Ir, i: int, kind: int, gap: int) {
    let place = at_place(c, c.out.cur.d[web_of(c, c.p.d[i])] - 1)
    if place < 0 { return }
    let r = rg(c, c.p.d[i], gap << 3)
    let x = c.p.x[i]
    let y = c.p.y[i]
    if kind == MK_INT() { out_int(c, r, x, y) }
    else if kind == MK_FLT() { out_flt(c, r, x, y) }
    else if kind == MK_ADDR() { out_address(c, m, r, x) }
    else if kind == MK_SLOT() { out_sp_address(c, r, c.frame.base + c.z.off.d[x] + y) }
    else { out_arg(c, r, x, y) }
}

fn out_offset(mut c: A64, i: int, gap: int) {
    let n = rg(c, c.p.n[i], gap << 2)
    let d = rg(c, c.p.d[i], gap << 3)
    let x = c.p.x[i]
    let op = if x < 0 { 2 } else { 0 }
    let size = if x < 0 { 0 - x } else { x }
    if size < 0x1000000 && size >= 0 {
        if size >= 4096 { out_word(c, enc_addi(op, 1, size & ~4095) + (n << 5) + d) }
        if (size & 4095) != 0 { out_word(c, enc_addi(op, 1, size & 4095) + ((if size >= 4096 { d } else { n }) << 5) + d) }
        return
    }
    let t = if n == 16 { 17 } else { 16 }
    out_int(c, t, x, 1)
    out_word(c, enc_addr(0, 1, 0, 0) + (t << 16) + (n << 5) + d)
}

fn out_slot(mut c: A64, i: int, gap: int) {
    let store = (c.p.f[i] & RO_DR()) != 0
    let d = rg(c, c.p.d[i], if store { gap << 2 } else { gap << 3 })
    out_sp(c, c.p.w[i], d, c.frame.base + c.z.off.d[c.p.x[i]] + c.p.y[i], c.p.a[i])
}

// ---- calls ---------------------------------------------------------------------------------------------
fn out_call(mut c: A64, m: Ir, i: int, gap: int) {
    let name = c.c.name.d[c.p.x[i]]
    if name < 0 {
        out_word(c, W_BLR() + word_n(c, i, gap))
    } else {
        out_rel(c, R_CALL(), name)
        out_word(c, W_BL())
    }
    // Calls that the compiler makes by itself have no place in the source
    if m.ins.pos[c.p.v[i]] == 0 { return }
    ints_push(c.out.line, c.out.w.n)
    ints_push(c.out.line, m.ins.pos[c.p.v[i]])
}

fn par_list(mut c: A64, from: int, n: int, gap: int) {
    mut j = from
    while j < from + n {
        let src = c.l.src.d[j]
        let undef = src < NONE() && c.k.kind.d[max2(0 - 2 - src, 0)] == KC_UNDEF()
        if !undef { par_add(c, c.l.dst.d[j], rg_place(c, src, gap), c.l.ty.d[j]) }
        j += 1
    }
}

// Values that arrive in fixed registers: parameters, results of a call
fn out_defs(mut c: A64, m: Ir, i: int, s: int, gap: int) {
    mut j = c.p.x[i]
    let end = j + c.p.y[i]
    while j < end {
        let v = c.l.dst.d[j]
        let ty = kind_type(c.t.kind.d[v - VIRT()])
        let to = rg_place(c, v, gap << 3)
        par_add(c, to, c.l.src.d[j], ty)
        if to < PLACE() {
            let p = rg_store(c, v)
            if p >= 0 { par_add(c, p, c.l.src.d[j], ty) }
        }
        j += 1
    }
    par_around(c, s, gap << 2, s, gap << 3)
    par_run(c, m)
}

// ---- checks -----------------------------------------------------------------------------------------------
fn STUB() -> int { return 7 }           // label, site, left, right, frame record there?, word that restores an operand, place

fn stub_new(mut c: A64, site: int, left: int, right: int, undo: int, pos: int) -> int {
    let l = out_label_new(c)
    ints_push(c.out.stub, l)
    ints_push(c.out.stub, site)
    ints_push(c.out.stub, left)
    ints_push(c.out.stub, right)
    ints_push(c.out.stub, b2i(c.frame.on == 1 && c.frame.record == 1))
    ints_push(c.out.stub, undo)
    ints_push(c.out.stub, pos)
    return l
}

// Where one side of the comparison is, as the table for messages wants it
fn check_side(c: A64, side: int, form: int, val: int, d: int, n: int, k: int) -> int {
    if side == 0 { return L_NONE() }
    // The table keeps 24 bits of a number
    if side == 3 { return if val >= 0 - (1 << 23) && val < 1 << 23 { L_CONST() + (val << 8) } else { L_NONE() } }
    let r = if side == 1 { n } else if side == 2 { k } else { d }
    if r < 0 || form == 0 { return L_NONE() }
    return form + ((r & 31) << 8)
}

fn out_check(mut c: A64, m: Ir, i: int, gap: int) {
    let q = c.p.a[i]
    let f = c.p.f[i]
    let n = if (f & RO_N()) != 0 { rg(c, c.p.n[i], gap << 2) } else { 0 - 1 }
    let k = if (f & RO_M()) != 0 { rg(c, c.p.m[i], gap << 2) } else { 0 - 1 }
    let d = if (f & RO_D()) != 0 { rg(c, c.p.d[i], gap << 3) } else if (f & RO_DR()) != 0 { rg(c, c.p.d[i], gap << 2) } else { 0 - 1 }
    let lform = c.q.lform.d[q]
    let rform = c.q.rform.d[q]
    mut left = check_side(c, c.q.lside.d[q], lform, c.q.lval.d[q], d, n, k)
    mut right = check_side(c, c.q.rside.d[q], rform, c.q.rval.d[q], d, n, k)
    mut undo = 0
    let how = c.q.undo.d[q]
    if how == 3 {
        // The factors were read by the multiplication in front; results may have taken their registers since then
        if out_unchanged(c, c.out.ln, d, n, k) { left = lform + (c.out.ln << 8) }
        if out_unchanged(c, c.out.lm, d, n, k) { right = rform + (c.out.lm << 8) }
    } else if how > 0 && d >= 0 && (d == n || d == k) {
        if d == n && d == k {
            left = L_NONE()
            right = L_NONE()
        } else {
            undo = check_undo(c, i, how, d, n, k)
        }
    }
    if c.p.y[i] == 2 {
        // A 32-bit ADDS with carry has an exact 33-bit result. Restore
        // bit 32 only in the cold stub for the conversion diagnostic.
        left = L_X() + (n << 8)
        undo = enc_logi(1, 1, logic_code(1 << 32, 1)) + (n << 5) + n
    }
    let l = stub_new(c, c.q.site.d[q], left, right, undo, m.ins.pos[c.p.v[i]])
    if c.p.y[i] == 1 {
        out_branch(c, c.p.w[i] + d, 0, l)
        return
    }
    if c.p.y[i] != 2 { out_plain(c, i, gap) }
    out_branch(c, 0, c.p.x[i], l)
}

fn out_unchanged(c: A64, r: int, d: int, n: int, k: int) -> bool {
    if r < 0 || r > 28 || r == c.out.ld || r == d || r == n || r == k { return false }
    // Something else may stand between the multiplication and its check, for example the load of the next factor. Any word whose fields could
    // name r as a result counts, whatever it is
    for i in irange(c.out.lat + 1, c.out.w.n) {
        let w = c.out.w.d[i]
        if (w & 31) == r || ((w >> 10) & 31) == r { return false }
    }
    return true
}

// The instruction that gets back the operand whose register now holds the sum or difference d
fn check_undo(c: A64, i: int, how: int, d: int, n: int, k: int) -> int {
    let w = c.p.w[i]
    let sf = (w >> 31) & 1
    if k < 0 {
        // The other operand is a number: the same instruction with the opposite sign, flags left alone
        return (w ^ (1 << 30)) - (1 << 29) + (d << 5) + d
    }
    let sub = (w >> 30) & 1
    if sub == 0 { return enc_addr(2, sf, 0, 0) + ((if d == n { k } else { n }) << 16) + (d << 5) + d }
    if d == n { return enc_addr(0, sf, 0, 0) + (k << 16) + (d << 5) + d }
    return enc_addr(2, sf, 0, 0) + (d << 16) + (n << 5) + d
}

fn out_stubs(mut c: A64, trapped: int) {
    mut i = 0
    while i < c.out.stub.n {
        out_label_here(c, c.out.stub.d[i])
        mut left = c.out.stub.d[i + 2]
        mut right = c.out.stub.d[i + 3]
        let record = c.out.stub.d[i + 4]
        if c.out.stub.d[i + 5] != 0 { out_word(c, c.out.stub.d[i + 5]) }
        left = stub_away(c, left, right, record)
        right = stub_away(c, right, left, record)
        out_trap(c, trapped, c.out.stub.d[i + 1], left, right, record)
        out_within(c, c.out.stub.d[i + 6])
        i += STUB()
    }
}

// Operands leave the registers that change on the way to the runtime: x17 when a jump stands in
// between, x16 when it has to hold the address of the caller
fn stub_away(mut c: A64, side: int, other: int, record: int) -> int {
    let kind = side & 255
    let from = side >> 8
    if (kind != L_X() && kind != L_W()) || (from != 17 && !(from == 16 && record == 0)) { return side }
    let r = if (other >> 8) == 15 { 14 } else { 15 }
    out_copy(c, r, from)
    return kind + (r << 8)
}

fn out_trap(mut c: A64, trapped: int, site: int, left: int, right: int, record: int) {
    if record == 0 { out_copy(c, 16, 30) }
    out_rel(c, R_CALL(), trapped)
    out_word(c, W_BL())
    ints_push(c.out.trap, c.out.w.n)
    ints_push(c.out.trap, site)
    ints_push(c.out.trap, left)
    ints_push(c.out.trap, right)
    ints_push(c.out.trap, 1 - record)
}

// The site tells where the check was written. When the code was expanded from a call, the row of the line tells the context as well
fn out_within(mut c: A64, pos: int) {
    if pos_context(pos) == 0 { return }
    ints_push(c.out.line, c.out.w.n)
    ints_push(c.out.line, pos)
}

// ---- switches ------------------------------------------------------------------------------------------------
// Sorts the rows (number, block) of a switch into c.work
fn switch_rows(mut c: A64, m: Ir, v: int) {
    let n = m.ins.x[v]
    c.work.n = 0
    mut i = 0
    while i < n {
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

// The label of a block of the RIR as a target of block b
fn switch_label(c: A64, b: int, rir: int) -> int {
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

fn out_switch(mut c: A64, m: Ir, i: int, b: int, gap: int, next: int) {
    let v = c.p.x[i]
    let r = rg(c, c.p.n[i], gap << 2)
    let n = m.ins.x[v]
    let other = switch_label(c, b, m.ins.c[v])
    switch_rows(c, m, v)
    let low = if n > 0 { c.work.d[0] } else { 0 }
    let high = if n > 0 { c.work.d[2 * n - 2] } else { 0 }
    let range = high - low
    if n >= 5 && range >= 0 && range < 4 * n + 8 && c.out.long < 2 {
        out_switch_table(c, b, v, r, low, range, other)
        return
    }
    out_switch_tree(c, b, r, 0, n, other)
    if other != next { out_jump(c, other) }
}

fn out_switch_table(mut c: A64, b: int, v: int, r: int, low: int, range: int, other: int) {
    mut x = r
    if low != 0 {
        if low > 0 && low <= 4 && range + low < 64 {
            // A few unused rows are cheaper than a subtraction
        } else {
            if addi_fits(low) { out_word(c, enc_addi(2, 1, low) + (r << 5) + 16) }
            else if addi_fits(0 - low) { out_word(c, enc_addi(0, 1, 0 - low) + (r << 5) + 16) }
            else {
                out_int(c, 16, low, 1)
                out_word(c, enc_addr(2, 1, 0, 0) + (16 << 16) + (r << 5) + 16)
            }
            x = 16
        }
    }
    let first = if x == r { 0 } else { low }
    let rows = range + low - first
    if addi_fits(rows) { out_word(c, enc_addi(3, 1, rows) + (x << 5) + 31) }
    else {
        out_int(c, 17, rows, 1)
        out_word(c, enc_addr(3, 1, 0, 0) + (17 << 16) + (x << 5) + 31)
    }
    out_branch(c, 0, CC_HI(), other)
    let l = out_label_new(c)
    out_fix(c, W_ADR() + 17, FIX_ADR(), l)
    out_word(c, mem_index(enc_load(M_I32(), 0), 3, 1) + (x << 16) + (17 << 5) + 16)
    out_word(c, enc_addr(0, 1, 0, 0) + (17 << 16) + (16 << 5) + 16)
    out_word(c, W_BR() + (16 << 5))
    ints_push(c.out.tabs, l)
    ints_push(c.out.tabs, first)
    ints_push(c.out.tabs, rows + 1)
    ints_push(c.out.tabs, other)
    let at = c.out.tabs.n
    mut j = 0
    while j <= rows {
        ints_push(c.out.tabs, other)
        j += 1
    }
    j = 0
    while j < c.work.n {
        c.out.tabs.d[at + c.work.d[j] - first] = switch_label(c, b, c.work.d[j + 1])
        j += 2
    }
}

fn out_compare(mut c: A64, r: int, x: int) {
    if addi_fits(x) { out_word(c, enc_addi(3, 1, x) + (r << 5) + 31) }
    else if x != 0 && addi_fits(0 - x) { out_word(c, enc_addi(1, 1, 0 - x) + (r << 5) + 31) }
    else {
        out_int(c, 16, x, 1)
        out_word(c, enc_addr(3, 1, 0, 0) + (16 << 16) + (r << 5) + 31)
    }
}

// Rows from..to of c.work: halves until few are left; falls through when none fits
fn out_switch_tree(mut c: A64, b: int, r: int, from: int, to: int, other: int) {
    if to - from > 3 {
        let mid = (from + to) / 2
        let l = out_label_new(c)
        out_compare(c, r, c.work.d[2 * mid])
        out_branch(c, 0, CC_GE(), l)
        out_switch_tree(c, b, r, from, mid, other)
        out_jump(c, other)
        out_label_here(c, l)
        out_switch_tree(c, b, r, mid, to, other)
        return
    }
    mut i = from
    while i < to {
        let x = c.work.d[2 * i]
        let l = switch_label(c, b, c.work.d[2 * i + 1])
        if x == 0 { out_branch(c, enc_cbz(0, 1) + r, 0, l) } else {
            out_compare(c, r, x)
            out_branch(c, 0, CC_EQ(), l)
        }
        i += 1
    }
}

fn out_tables(mut c: A64) {
    mut i = 0
    while i < c.out.tabs.n {
        let at = c.out.w.n
        out_label_here(c, c.out.tabs.d[i])
        let n = c.out.tabs.d[i + 2]
        mut j = 0
        while j < n {
            out_word(c, ((c.out.label.d[c.out.tabs.d[i + 4 + j]] - at) * 4) & 0xFFFFFFFF)
            j += 1
        }
        i += 4 + n
    }
    i = 0
    while i < c.out.lit.n {
        out_label_here(c, c.out.lit.d[i])
        out_word(c, c.out.lit.d[i + 1] & 0xFFFFFFFF)
        if c.out.lit.d[i + 2] == 1 { out_word(c, lsr64(c.out.lit.d[i + 1], 32)) }
        i += 3
    }
}

// ---- ends of blocks --------------------------------------------------------------------------------------------
fn out_end(mut c: A64, m: Ir, i: int, b: int, gap: int, next: int) {
    let kind = c.p.f[i] >> KIND_SHIFT()
    let early = c.bo.early.d[b]
    // Between a comparison and its branch only if they change what is compared. Otherwise first
    // of all: they may use the registers that operands are loaded into
    let after = early != 0 && c.p.y[i] == 0 && out_early_clash(c, i, early, gap)
    if early != 0 && !after { out_early(c, m, b, early, gap) }
    if c.out.load.n > 0 { out_loads(c, m, gap) }
    if kind == MK_BR() {
        let at = c.b.sat.d[b]
        let yes = c.lay.to.d[c.b.succ.d[at]]
        let no = c.lay.to.d[c.b.succ.d[at + 1]]
        if yes == no {
            if after { out_early(c, m, b, early, gap) }
            out_go(c, m, yes, next)
            return
        }
        let direct = c.p.y[i] == 1
        if !direct { out_plain(c, i, gap) }
        if after { out_early(c, m, b, early, gap) }
        let test = if direct { c.p.w[i] + rg(c, c.p.d[i], gap << 2) } else { 0 }
        // Where neither side follows, the way that is taken more often gets by with one jump
        let turn = yes == next || (no != next && edge_freq(c.b, b, c.b.succ.d[at]) < edge_freq(c.b, b, c.b.succ.d[at + 1]))
        if turn { out_branch(c, if direct { test ^ (1 << 24) } else { 0 }, c.p.x[i] ^ 1, no) }
        else { out_branch(c, test, c.p.x[i], yes) }
        let other = if turn { yes } else { no }
        out_go(c, m, other, next)
    } else if kind == MK_JMP() {
        out_leave(c, m, b)
        out_go(c, m, c.lay.to.d[c.b.succ.d[c.b.sat.d[b]]], next)
    } else if kind == MK_SWITCH() {
        out_switch(c, m, i, b, gap, next)
    } else if kind == MK_RET() {
        par_list(c, c.p.x[i], c.p.y[i], gap)
        par_around(c, c.sp.block.n - 1, 0, c.sp.block.n - 1, 0)
        par_run(c, m)
        if c.frame.on == 1 { frame_remove(c) }
        out_word(c, W_RET())
    } else if kind == MK_TRAP() {
        out_trap(c, c.sel.nm_trap, c.q.site.d[c.p.x[i]], L_NONE(), L_NONE(), b2i(c.frame.on == 1 && c.frame.record == 1))
        out_within(c, m.ins.pos[c.p.v[i]])
    } else {
        out_word(c, W_BRK())
    }
}

// Goes on with block t
fn out_go(mut c: A64, m: Ir, t: int, next: int) {
    if t == next { return }
    if lay_is_short(c, t) { out_body(c, m, t, 0 - 1) } else { out_jump(c, t) }
}

// Do these moves change a register that comparison i reads?
fn out_early_clash(mut c: A64, i: int, first: int, gap: int) -> bool {
    let n = if c.p.n[i] >= VIRT() { rg(c, c.p.n[i], gap << 2) } else { NONE() }
    let m = if c.p.m[i] >= VIRT() { rg(c, c.p.m[i], gap << 2) } else { NONE() }
    mut r = first
    while r != 0 {
        let d = c.bo.dst.d[r - 1]
        if d == n || d == m { return true }
        r = c.bo.next.d[r - 1]
    }
    return false
}

fn out_early(mut c: A64, m: Ir, b: int, first: int, gap: int) {
    let s = c.b.sp.d[b] + c.b.spn.d[b] - 1
    par_rows(c, first)
    par_around(c, s, bor(SPAN_EDGE(), gap * 15), s, gap)
    par_run(c, m)
}

// Moves on the way to the only successor, with the frame coming or going
fn out_leave(mut c: A64, m: Ir, b: int) {
    let after = frame_after(c, b)
    if after == 1 && c.frame.on == 0 { frame_make(c) }
    if c.bo.ends.d[b] != 0 {
        let s = c.b.succ.d[c.b.sat.d[b]]
        par_rows(c, c.bo.ends.d[b])
        par_around(c, c.b.sp.d[b] + c.b.spn.d[b] - 1, SPAN_EDGE(), c.b.sp.d[s], 1)
        par_run(c, m)
    }
    if after == 0 && c.frame.on == 1 { frame_remove(c) }
}

// ---- blocks --------------------------------------------------------------------------------------------------------
fn out_span_start(mut c: A64, s: int) {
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

fn out_loads(mut c: A64, m: Ir, gap: int) {
    mut i = 0
    while i < c.out.load.n {
        if c.out.load.d[i] == gap << 1 {
            let p = c.ra.t.piece.d[c.out.load.d[i + 1]]
            out_move(c, m, c.ra.p.reg.d[p], at_place(c, c.out.load.d[i + 2]), kind_type(c.t.kind.d[c.ra.p.web.d[p]]))
        }
        i += 3
    }
}

// If all table registers of MK_TBLN are already in contiguous physical vector registers v_p0..v_{p0+count-1}
// and no reloads are pending, return p0 to skip all par_* moves; otherwise -1
fn tbln_direct(mut c: A64, i: int, gap: int) -> int {
    if c.out.load.n > 0 { return 0 - 1 }
    let from = c.p.x[i]
    let count = c.p.y[i]
    if count < 2 { return 0 - 1 }
    let p0 = rg_place(c, c.l.src.d[from], gap)
    if p0 < 32 || p0 + count > 64 { return 0 - 1 }
    for q in irange(1, count) {
        if rg_place(c, c.l.src.d[from + q], gap) != p0 + q { return 0 - 1 }
    }
    return p0
}

fn out_ins(mut c: A64, m: Ir, i: int, s: int, gap: int) {
    if m.dense == 1 && c.p.v[i] >= 0 { if m.ins.pos[c.p.v[i]] != 0 { ints_push(c.out.line, c.out.w.n) ; ints_push(c.out.line, m.ins.pos[c.p.v[i]]) } }
    let f = c.p.f[i]
    let kind = f >> KIND_SHIFT()
    mut tbl_reg = 0 - 1
    if kind == MK_CALL() {
        let row = c.p.x[i]
        par_list(c, c.c.list.d[row], c.c.count.d[row], gap)
        par_around(c, s, gap, s, gap << 1)
        par_run(c, m)
    } else if kind == MK_TBLN() {
        tbl_reg = tbln_direct(c, i, gap)
        if tbl_reg < 0 {
            par_list(c, c.p.x[i], c.p.y[i], gap)
            par_around(c, s, gap, s, gap << 1)
            par_run(c, m)
        }
    }
    if c.out.load.n > 0 { out_loads(c, m, gap) }
    if kind == MK_OP() { out_plain(c, i, gap) }
    else if kind == MK_COPY() {
        let ty = kind_type(c.t.kind.d[c.p.d[i] - VIRT()])
        let to = rg_place(c, c.p.d[i], gap << 3)
        let from = rg_place(c, c.p.n[i], gap)
        if to != from { out_move(c, m, to, from, ty) }
        if to < PLACE() { out_after(c, m, c.p.d[i], gap) }
        return
    }
    else if kind <= MK_ARG() {
        out_made(c, m, i, kind, gap)
        if at_place(c, c.out.cur.d[web_of(c, c.p.d[i])] - 1) < 0 { return }
    }
    else if kind == MK_OFFS() { out_offset(c, i, gap) }
    else if kind == MK_MEMS() { out_slot(c, i, gap) }
    else if kind == MK_CALL() { out_call(c, m, i, gap) }
    else if kind == MK_DEFS() { out_defs(c, m, i, s, gap) }
    else if kind == MK_LOADN() {
        out_word(c, c.p.w[i] + (rg(c, c.p.n[i], gap << 2) << 5))
        out_defs(c, m, i, s, gap)
    }
    else if kind == MK_STOREN() {
        par_list(c, c.p.x[i], c.p.y[i], gap)
        par_around(c, s, gap, s, gap << 1)
        par_run(c, m)
        out_word(c, c.p.w[i] + (rg(c, c.p.n[i], gap << 2) << 5))
    }
    else if kind == MK_TBLN() {
        let w = if tbl_reg >= 0 { (c.p.w[i] & (0 - 1 - (31 << 5))) + ((tbl_reg - 32) << 5) } else { c.p.w[i] }
        out_word(c, w + (rg(c, c.p.d[i], gap << 3) & 31) + ((rg(c, c.p.m[i], gap << 2) & 31) << 16))
    }
    else if kind == MK_CHK() { out_check(c, m, i, gap) }
    else if kind == MK_CHKQC() {
        out_word(c, W_MRS_FPSR() + 16)
        out_branch(c, enc_tbz(1, 27) + 16, 0, stub_new(c, c.q.site.d[c.p.x[i]], L_NONE(), L_NONE(), 0, m.ins.pos[c.p.v[i]]))
    }
    if (f & RO_D()) != 0 { out_after(c, m, c.p.d[i], gap) }
    if (f & RO_MW()) != 0 { out_after(c, m, c.p.m[i], gap) }
}

fn out_block(mut c: A64, m: Ir, b: int, next: int) {
    out_label_here(c, b)
    out_body(c, m, b, next)
}

fn out_body(mut c: A64, m: Ir, b: int, next: int) {
    c.frame.on = frame_before(c, b)
    let from = c.b.sp.d[b]
    let end = from + c.b.spn.d[b]
    if c.frame.has.d[b] == 1 && c.frame.on == 0 { frame_make(c) }
    mut s = from
    while s < end {
        out_span_start(c, s)
        if c.bo.start.d[s] != 0 {
            par_rows(c, c.bo.start.d[s])
            if s > from { par_around(c, s - 1, SPAN_EDGE(), s, 1) }
            else {
                let p = c.b.pred.d[c.b.pat.d[b]]
                par_around(c, c.b.sp.d[p] + c.b.spn.d[p] - 1, SPAN_EDGE(), s, 1)
            }
            par_run(c, m)
        }
        if s == from && c.frame.has.d[b] == 0 && c.frame.on == 1 { frame_remove(c) }
        let at = c.sp.at.d[s]
        let n = c.sp.n.d[s]
        mut k = 0
        while k < n {
            let gap = 1 << (4 * k)
            if s + 1 == end && k + 1 == n {
                out_end(c, m, at + k, b, gap, next)
            } else {
                out_ins(c, m, at + k, s, gap)
            }
            k += 1
        }
        s += 1
    }
}

// ---- functions -----------------------------------------------------------------------------------------------------------
// Values with one definition whose place in memory is needed: is it filled there, or on
// the ways that lead to it?
fn store_plan(mut c: A64) {
    mut w = 0
    while w < c.t.kind.n {
        c.ra.w.early.d[w] = 0
        if c.ra.w.up.d[w] == w && c.ra.w.slot.d[w] > 0 && c.ra.w.defs.d[w] == 1 { c.ra.w.early.d[w] = store_early(c, w) }
        w += 1
    }
}

fn store_early(mut c: A64, w: int) -> int {
    web_hold(c, w)
    mut ways = 0
    mut a = c.ra.w.first.d[w]
    while a != 0 {
        let i = a - 1
        a = c.ra.t.wnext.d[i]
        let memory = at_place(c, i) >= PLACE()
        if memory && ((c.ra.t.refs.d[i] & SPAN_WRITES()) != 0 || c.ra.t.phi.d[i] != 0) { return 1 }
        if memory && (c.ra.t.live.d[i] & 1) != 0 {
            let s = c.ra.t.span.d[i]
            let b = c.sp.block.d[s]
            if s > c.b.sp.d[b] {
                if at_place(c, c.lv.mark.d[s - 1] - 1) < PLACE() { ways += c.b.freq.d[b] }
            } else {
                mut j = 0
                while j < c.b.pn.d[b] {
                    let p = c.b.pred.d[c.b.pat.d[b] + j]
                    if at_place(c, c.lv.mark.d[c.b.sp.d[p] + c.b.spn.d[p] - 1] - 1) < PLACE() { ways += edge_freq(c.b, p, b) }
                    j += 1
                }
            }
        }
    }
    return b2i(ways > web_def_freq(c, w))
}

fn out_spans(mut c: A64) {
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

fn out_words(mut c: A64, m: Ir) {
    c.out.w.n = 0
    c.out.fix.n = 0
    c.out.stub.n = 0
    c.out.lit.n = 0
    c.out.tabs.n = 0
    c.out.rel.n = 0
    c.out.trap.n = 0
    c.out.line.n = 0
    c.out.wall = 0
    ints_fill(c.out.label, c.b.n, 0)
    mut i = 0
    while i < c.lay.order.n {
        out_block(c, m, c.lay.order.d[i], if i + 1 < c.lay.order.n { c.lay.order.d[i + 1] } else { 0 - 1 })
        i += 1
    }
    out_stubs(c, c.sel.nm_trap)
    out_tables(c)
}

// What calls of this function change
fn out_clobbers(mut c: A64, f: int) {
    mut mask = bor(c.ra.used & ~(KEPT_X() + KEPT_D()), CLOB_LINK())
    if (c.ra.used & KEPT_D()) != 0 { mask = bor(mask, CLOB_UPPER()) }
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
    i = 0
    while i < c.p.cnt {
        let kind = c.p.f[i] >> KIND_SHIFT() & 255
        if kind == MK_LOADN() || kind == MK_STOREN() { mask = bor(mask, 15 << (32 + (c.p.w[i] & 31))) }
        if kind == MK_TBLN() { mask = bor(mask, ((1 << (((c.p.w[i] >> 13) & 3) + 1)) - 1) << (32 + ((c.p.w[i] >> 5) & 31))) }
        i += 1
    }
    c.sel.clob.d[f] = mask
}

fn out_function(mut c: A64, m: Ir, mut o: Obj, f: int) {
    store_plan(c)
    frame_plan(c)
    frame_blocks(c)
    bound_build(c)
    out_spans(c)
    lay_blocks(c)
    c.out.long = 0
    out_words(c, m)
    while !out_patch(c) { out_words(c, m) }
    out_clobbers(c, f)
    let start = o.text.n
    mut i = 0
    while i < c.out.w.n {
        put_u32(o.text, c.out.w.d[i])
        i += 1
    }
    obj_sym(o, m.fun.name[f], S_TEXT(), start, c.out.w.n * 4)
    ints_push(o.funs.name, m.fun.name[f])
    ints_push(o.funs.start, start)
    ints_push(o.funs.size, c.out.w.n * 4)
    i = 0
    while i < c.out.rel.n {
        obj_rel(o, S_TEXT(), start + 4 * c.out.rel.d[i], c.out.rel.d[i + 1], c.out.rel.d[i + 2], 0)
        i += 3
    }
    i = 0
    while i < c.out.trap.n {
        obj_trap(o, start + 4 * c.out.trap.d[i], c.out.trap.d[i + 1], c.out.trap.d[i + 2], c.out.trap.d[i + 3], c.out.trap.d[i + 4])
        i += 5
    }
    i = 0
    while i < c.out.line.n {
        obj_line(o, start + 4 * c.out.line.d[i], c.out.line.d[i + 1])
        i += 2
    }
}
