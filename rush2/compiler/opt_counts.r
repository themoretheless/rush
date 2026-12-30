// Loops that count bytes: for b in data { counts[b] += 1 }
//
// When the same byte comes again soon, the sum has to wait for the store of the one before. Four tables, taken in turn, hold
// equal bytes apart, and one load brings eight bytes. So in front of the loop there is, for many rounds:
//
//     fill:   four tables of 256 numbers with 32 bits in the frame, all 0
//     count:  eight rounds in a turn
//     look:   does a sum leave its type? Then nothing has happened yet, and the loop itself does everything and fails where it fails
//     write:  the tables are added to the counts
//     rest:   the loop itself with the last 1 to 8 rounds
//
// The running-sum pass here still targets x86-64.

fn HC_LEAST() -> int { return 4096 }    // rounds from which on it pays

struct Counts { ok: bool, phi: int, data: int, old: int, new: int, put: int }

// Is the block of loop r such a loop and nothing else?
fn hc_find(m: Ir, mut g: Cfg, r: int) -> Counts {
    mut c = Counts { ok: false, phi: 0 - 1, data: 0 - 1, old: 0 - 1, new: 0 - 1, put: 0 - 1 }
    let b = g.w.t.head.d[r]
    if g.w.t.count.d[r] != 1 || g.w.t.pre.d[r] < 0 || g.w.t.latch.d[r] != b { return c }
    mut n = 0
    mut v = m.blk.first[b]
    while v >= 0 {
        let op = m.ins.op[v]
        if op == O_PHI() {
            if c.phi >= 0 { return c }
            c.phi = v
        } else if op == O_LOAD() {
            if (m.ins.k[v] & 15) == M_U8() && c.data < 0 { c.data = v } else if c.old < 0 { c.old = v } else { return c }
        } else if op == O_STORE() {
            if c.put >= 0 { return c }
            c.put = v
        } else if op != O_CONST() && op != O_BR() { n += 1 }
        v = m.ins.nx[v]
    }
    // The sum, the counter and its test
    if n != 3 || c.phi < 0 || c.data < 0 || c.old < 0 || c.put < 0 { return c }
    if !hc_is_step(m, lp_phi_of(m, c.phi, b), c.phi, O_SADDT()) { return c }
    // The byte is the index of the count, and nothing else
    if lp_varies(g, m, r, m.ins.a[c.data]) || m.ins.b[c.data] != c.phi || m.ins.ty[c.data] != T_I64() || ((m.ins.k[c.data] >> 4) & 15) != 0 { return c }
    let k = m.ins.k[c.old] & 15
    if m.ins.b[c.old] != c.data || lp_varies(g, m, r, m.ins.a[c.old]) { return c }
    if (k != M_I64() && k != M_I32() && k != M_U32()) || m.ins.ty[c.old] != (if k == M_I64() { T_I64() } else { T_I32() }) { return c }
    if ((m.ins.k[c.old] >> 4) & 15) != (if k == M_I64() { 3 } else { 2 }) { return c }
    if m.ins.a[c.put] != m.ins.a[c.old] || m.ins.b[c.put] != c.data || m.ins.x[c.put] != m.ins.x[c.old] || (m.ins.k[c.put] & 255) != (m.ins.k[c.old] & 255) { return c }
    c.new = m.ins.c[c.put]
    if m.ins.blk[c.new] != b || !(hc_is_step(m, c.new, c.old, O_SADDT()) || hc_is_step(m, c.new, c.old, O_UADDT())) { return c }
    c.ok = hc_is_whole(m, g, c)
    return c
}

// v = x + 1, checked by `op` or not at all
fn hc_is_step(m: Ir, v: int, x: int, op: int) -> bool {
    if m.ins.op[v] != O_ADD() && m.ins.op[v] != op { return false }
    return m.ins.a[v] == x && lp_const_is(m, m.ins.b[v], 1)
}

// Are there all 256 counts? A program may know that some bytes never come and have fewer
fn hc_is_whole(m: Ir, g: Cfg, c: Counts) -> bool {
    let base = m.ins.a[c.old]
    let end = m.ins.x[c.old] + 256 * lp_mem_size(m.ins.k[c.old] & 15)
    if m.ins.x[c.old] < 0 { return false }
    if m.ins.op[base] == O_SLOT() { return end <= m.ins.x[base] }
    for i in irange(0, g.w.v.extents.n) {
        let e = g.w.v.extents.d[i]
        if m.ins.op[e] == O_EXTENT() && m.ins.a[e] == base && lp_is_const(m, m.ins.b[e]) && m.ins.x[m.ins.b[e]] <= 1 << 40 { if m.ins.x[m.ins.b[e]] * m.ins.x[e] >= end { return true } }
    }
    return false
}

// Do the bytes and the counts lie at different places? Asked while the program runs, when nobody knows it here
fn hc_apart(mut m: Ir, g: Cfg, c: Counts, first: int, trip: int) -> int {
    let from = lp_addi(m, g, lp_add(m, g, m.ins.a[c.data], first), m.ins.x[c.data])
    let to = lp_add(m, g, from, trip)
    let counts = lp_addi(m, g, m.ins.a[c.old], m.ins.x[c.old])
    let behind = lp_addi(m, g, counts, 256 * lp_mem_size(m.ins.k[c.old] & 15))
    return lp_bin(m, g, O_OR(), T_I32(), lp_cmp(m, g, C_ULE(), to, counts), lp_cmp(m, g, C_ULE(), behind, from))
}

// ---- the blocks in front ---------------------------------------------------------------------------
fn hc_phi(mut m: Ir, b: int, ty: int, from: int, x: int) -> int {
    let p = lp_phi(m, b, ty)
    lp_phi_add(m, p, from, x)
    return p
}

// What the four tables have for byte i, as a number like the counts
fn hc_sum(mut m: Ir, tables: int, i: int, ty: int) -> int {
    mut sum = ir_load(m, T_I32(), tables, i, 0, M_I32() + (2 << 4))
    for t in irange(1, 4) { sum = ir_bin(m, O_ADD(), T_I32(), sum, ir_load(m, T_I32(), tables, i, 1024 * t, M_I32() + (2 << 4))) }
    return if ty == T_I64() { ir_un(m, O_ZEXT(), T_I64(), sum) } else { sum }
}

// Block b, which m.cur has filled, is a loop over 256 bytes: the counter goes on, behind the last one comes `out`
fn hc_next(mut m: Ir, b: int, i: int, out: int) {
    let next = ir_bin(m, O_ADD(), T_I64(), i, ir_const(m, T_I64(), 1))
    lp_phi_add(m, i, b, next)
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), next, ir_const(m, T_I64(), 256)), b, out)
}

fn hc_loop(mut m: Ir, mut g: Cfg, f: int, r: int, slot: int) -> int {
    let head = g.w.t.head.d[r]
    if (m.blk.facts[head] & (LF_DONE() + LF_COUNTS())) != 0 || !lp_one_exit(g, m, r) || lp_latch_cond(m, g, r) < 0 { return slot }
    let c = hc_find(m, g, r)
    if !c.ok { return slot }
    if dt_counts(m, g, f, r, c) { return slot }
    let pre = g.w.t.pre.d[r]
    m.blk.facts[head] = bor(m.blk.facts[head], LF_COUNTS())
    lp_facts_of(m, g, r)
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[c.new]
    if !lp_trip(m, g, r) { return slot }
    let trip = g.w.v.trip
    // The bytes that eights leave over are never many
    lp_range(m, g, trip, 0)
    if g.w.v.most < HC_LEAST() || lp_hi(g, trip) < HC_LEAST() { return slot }
    // The sum of all four tables stays below 2^31
    mut ok = lp_cmp(m, g, C_ULT(), lp_addi(m, g, trip, 0 - HC_LEAST()), lp_int(m, g, T_I64(), (1 << 31) - 2 * HC_LEAST()))
    if lp_const_is(m, ok, 0) { return slot }
    if lp_may_meet(m, g, c.put, c.data) { ok = lp_both(m, g, ok, hc_apart(m, g, c, lp_phi_of(m, c.phi, pre), trip)) }
    // At least one round is left to the loop itself: its end needs nothing new
    let rounds = lp_bin(m, g, O_AND(), T_I64(), lp_addi(m, g, trip, 0 - 1), lp_int(m, g, T_I64(), 0 - 8))
    let first = lp_phi_of(m, c.phi, pre)
    let ty = m.ins.ty[c.old]
    let base = m.ins.a[c.old]
    let off = m.ins.x[c.old]
    let entry = m.fun.first[f]
    mut tables = slot
    if tables < 0 {
        tables = ins_free(m, O_SLOT(), T_I64(), 0 - 1, 0 - 1, 0 - 1, 4096, 16)
        ins_link_before(m, tables, m.blk.first[entry])
    }
    let rest = lp_block_before(m, head)
    let fill = lp_block_before(m, rest)
    let count = lp_block_before(m, rest)
    let look = lp_block_before(m, rest)
    let seen = lp_block_before(m, rest)
    let write = lp_block_before(m, rest)
    let done = lp_block_before(m, rest)
    // fill
    m.cur = fill
    let zero = ir_const(m, T_I64(), 0)
    emit(m, O_MFILL(), T_NONE(), tables, zero, ir_const(m, T_I64(), 4096), 0, 0)
    ir_jmp(m, count)
    // count
    m.blk.facts[count] = LF_DONE()
    let j = hc_phi(m, count, T_I64(), fill, zero)
    m.cur = count
    let at = ir_bin(m, O_ADD(), T_I64(), first, j)
    let word = ir_load(m, T_I64(), m.ins.a[c.data], at, m.ins.x[c.data], m.ins.k[c.data] - M_U8() + M_I64() - (m.ins.k[c.data] & MF_NT()))
    for i in irange(0, 8) {
        let part = if i == 0 { word } else { ir_bin(m, O_SHR(), T_I64(), word, ir_const(m, T_I64(), 8 * i)) }
        let byte = if i == 7 { part } else { ir_bin(m, O_AND(), T_I64(), part, ir_const(m, T_I64(), 255)) }
        let old = ir_load(m, T_I32(), tables, byte, 1024 * (i & 3), M_I32() + (2 << 4))
        ir_store(m, tables, byte, ir_bin(m, O_ADD(), T_I32(), old, ir_const(m, T_I32(), 1)), 1024 * (i & 3), M_I32() + (2 << 4))
    }
    let on = ir_bin(m, O_ADD(), T_I64(), j, ir_const(m, T_I64(), 8))
    lp_phi_add(m, j, count, on)
    ir_br(m, ir_cmp(m, C_NE(), T_I64(), on, rounds), count, if m.ins.op[c.new] == O_ADD() { seen } else { look })
    // look: with a number from 0 to 2^31 more, a signed sum has left its type when its sign has come, an unsigned one when its highest bit has gone
    if m.ins.op[c.new] == O_ADD() {
        m.cur = look
        ir_jmp(m, seen)
    } else {
        let i = hc_phi(m, look, T_I64(), count, zero)
        m.cur = count
        let none = ins_free(m, O_CONST(), ty, 0 - 1, 0 - 1, 0 - 1, 0, 0)
        ins_link_before(m, none, m.blk.last[count])
        let bad = hc_phi(m, look, ty, count, none)
        m.cur = look
        let old = ir_load(m, ty, base, i, off, m.ins.k[c.old] - (m.ins.k[c.old] & MF_NT()))
        let sum = ir_bin(m, O_ADD(), ty, old, hc_sum(m, tables, i, ty))
        let all = ir_const(m, ty, 0 - 1)
        let gone = if m.ins.op[c.new] == O_SADDT() { ir_bin(m, O_AND(), ty, sum, ir_bin(m, O_XOR(), ty, old, all)) } else { ir_bin(m, O_AND(), ty, old, ir_bin(m, O_XOR(), ty, sum, all)) }
        let any = ir_bin(m, O_OR(), ty, bad, gone)
        lp_phi_add(m, bad, look, any)
        hc_next(m, look, i, seen)
        let last = hc_phi(m, seen, ty, look, any)
        m.cur = seen
        ir_br(m, ir_cmp(m, C_LT(), ty, last, ir_const(m, ty, 0)), rest, write)
    }
    if m.ins.op[c.new] == O_ADD() {
        m.cur = seen
        ir_jmp(m, write)
    }
    // write
    let i = hc_phi(m, write, T_I64(), seen, zero)
    m.cur = write
    let old = ir_load(m, ty, base, i, off, m.ins.k[c.old] - (m.ins.k[c.old] & MF_NT()))
    ir_store(m, base, i, ir_bin(m, O_ADD(), ty, old, hc_sum(m, tables, i, ty)), off, m.ins.k[c.put] - (m.ins.k[c.put] & MF_NT()))
    hc_next(m, write, i, done)
    m.cur = done
    let from = ir_bin(m, O_ADD(), T_I64(), first, rounds)
    ir_jmp(m, rest)
    // rest
    let start = hc_phi(m, rest, T_I64(), pre, first)
    lp_phi_add(m, start, done, from)
    if m.ins.op[c.new] != O_ADD() { lp_phi_add(m, start, seen, first) }
    lp_phi_set(m, c.phi, pre, start)
    lp_rename_pred(m, head, pre, rest)
    m.cur = rest
    ir_jmp(m, head)
    lp_branch(m, pre, ok, fill, rest)
    lp_did(g, LD_COUNTS())
    return tables
}

// All loops of the function; the graph is up to date and the loops are in canonical form
fn hc_loops(mut m: Ir, mut g: Cfg, f: int) -> bool {
    g.w.series.n = 0
    let x64 = m.ops.flags[O_NO_RECORDS()] != 0
    mut slot = 0 - 1
    mut words = 0 - 1
    mut any = false
    mut r = g.w.t.n - 1
    while r >= 0 {
        let n = m.blk.n
        if dm_loop(m, g, r) { any = true ; r -= 1 ; continue }
        let changed = ch_loop(m, g, r) || qf_loop(m, g, f, r)
        if !changed {
            if !x64 { ec_loop(m, g, r) }
            if !x64 && m.blk.n == n { rr_loop(m, g, r) }
            if !x64 && m.blk.n == n { rf_loop(m, g, f, r) }
            if !x64 && m.blk.n == n { vt_loop(m, g, r) }
            if m.blk.n == n { bs_loop(m, g, r) }
            if !x64 && m.rings.n > 0 && m.blk.n == n { words = cq_loop(m, g, f, r, words) }
            if !x64 && m.blk.n == n { batch_loop(m, g, r) }
            if m.blk.n == n { dt_loop(m, g, r) }
            if m.blk.n == n { cy_loop(m, g, r) }
            if m.blk.n == n { pk_loop(m, g, r) }
            if m.blk.n == n { slot = hc_loop(m, g, f, r, slot) }
            if x64 && m.blk.n == n { rs_loop(m, g, r) }
            if m.blk.n == n { sy_loop(m, g, r) }
        }
        if changed || m.blk.n != n {
            any = true
            lp_tidy(m, g, f)
            lp_canon(m, g, f)
            lp_facts(g, m)
            r = g.w.t.n
        }
        r -= 1
    }
    return any
}
