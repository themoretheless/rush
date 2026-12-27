// Running sums: for i in 0..n { s += a[i]; out[i] = s }
//
// Every sum waits for the one before. But out[i] is also out[i - 4] + (a[i] + a[i - 1] + a[i - 2] + a[i - 3]), so four sums can be
// made at once out of the last four, and what they add needs no chain. In front of the loop there is, for many rounds:
//
//     one:    the first four numbers. They stand apart, so that a[i - 1] can be read in all turns
//     fill:   the first four sums. The turns begin where the list does, at a multiple of 32 bytes when it is not part of another one
//     look:   16 numbers and the sums of neighbours. Is a number so large that a sum could leave its type? Then nothing of this turn has
//             been written yet, and the loop itself goes on from here and fails where it fails
//     put:    16 sums. All numbers of the turn have been read before, so the sums may go where the numbers are
//     rest:   the loop itself with the last 1 to 16 rounds
//
// How large a number may be depends on the rounds: all of them together stay below 2^61, and so does the sum at the start.
// Only x86-64, where it was measured (docs/x64.md).

fn RS_LEAST() -> int { return 40 }      // rounds from which on it pays
fn RS_TURN() -> int { return 16 }

struct Running { ok: bool, phi: int, sum: int, get: int, new: int, put: int }

// Is the block of loop r such a loop and nothing else?
fn rs_find(m: Ir, mut g: Cfg, r: int) -> Running {
    mut c = Running { ok: false, phi: 0 - 1, sum: 0 - 1, get: 0 - 1, new: 0 - 1, put: 0 - 1 }
    let b = g.w.t.head.d[r]
    if g.w.t.count.d[r] != 1 || g.w.t.pre.d[r] < 0 || g.w.t.latch.d[r] != b { return c }
    mut n = 0
    mut phis = 0
    mut v = m.blk.first[b]
    while v >= 0 {
        let op = m.ins.op[v]
        if op == O_PHI() { phis += 1 } else if op == O_LOAD() {
            if c.get >= 0 { return c }
            c.get = v
        } else if op == O_STORE() {
            if c.put >= 0 { return c }
            c.put = v
        } else if op != O_CONST() && op != O_BR() { n += 1 }
        v = m.ins.nx[v]
    }
    // The sum, the counter and its test
    if n != 3 || phis != 2 || c.get < 0 || c.put < 0 { return c }
    if !rs_is_word(m, c.get) || !rs_is_word(m, c.put) || m.ins.b[c.put] != m.ins.b[c.get] { return c }
    if lp_varies(g, m, r, m.ins.a[c.get]) || lp_varies(g, m, r, m.ins.a[c.put]) { return c }
    c.phi = m.ins.b[c.get]
    if !lp_is_phi(m, c.phi) || m.ins.blk[c.phi] != b || m.ins.ty[c.phi] != T_I64() { return c }
    if !hc_is_step(m, lp_phi_of(m, c.phi, b), c.phi, O_SADDT()) { return c }
    c.new = m.ins.c[c.put]
    let op = m.ins.op[c.new]
    if m.ins.blk[c.new] != b || m.ins.ty[c.new] != T_I64() || (op != O_ADD() && op != O_SADDT() && op != O_UADDT()) { return c }
    c.sum = if m.ins.a[c.new] == c.get { m.ins.b[c.new] } else { m.ins.a[c.new] }
    if m.ins.a[c.new] != c.get && m.ins.b[c.new] != c.get { return c }
    if c.sum == c.phi || !lp_is_phi(m, c.sum) || m.ins.blk[c.sum] != b { return c }
    c.ok = lp_phi_of(m, c.sum, b) == c.new
    return c
}

// A number of 64 bits whose index is the counter
fn rs_is_word(m: Ir, v: int) -> bool {
    return (m.ins.k[v] & 15) == M_I64() && ((m.ins.k[v] >> 4) & 15) == 3 && m.ins.b[v] >= 0
}

// Do the numbers and the sums lie at different places? Asked while the program runs, when nobody knows it here
fn rs_apart(mut m: Ir, g: Cfg, c: Running, first: int, trip: int) -> int {
    let skip = lp_bin(m, g, O_SHL(), T_I64(), first, lp_int(m, g, T_I64(), 3))
    let size = lp_bin(m, g, O_SHL(), T_I64(), trip, lp_int(m, g, T_I64(), 3))
    let from = lp_addi(m, g, lp_add(m, g, m.ins.a[c.get], skip), m.ins.x[c.get])
    let to = lp_addi(m, g, lp_add(m, g, m.ins.a[c.put], skip), m.ins.x[c.put])
    let one = lp_cmp(m, g, C_ULE(), lp_add(m, g, from, size), to)
    return lp_bin(m, g, O_OR(), T_I32(), one, lp_cmp(m, g, C_ULE(), lp_add(m, g, to, size), from))
}

// The counter where the loop itself goes on. It is known to be small, and the loop is unrolled only when that can be seen
fn rs_index(mut m: Ir, i: int, small: bool) -> int {
    return if small { ir_bin(m, O_AND(), T_I64(), i, ir_const(m, T_I64(), (1 << 42) - 1)) } else { i }
}

fn rs_vec(mut m: Ir, op: int, a: int, b: int) -> int { return emit(m, op, T_V(), a, b, 0 - 1, 0, 3) }
// The numbers are read before it is known that no sum in front of them fails: they exist, but maybe nobody has written them
fn rs_ahead(m: Ir, c: Running) -> int { return rs_flags(m, c.get) + (if m.ins.op[c.new] == O_ADD() { 0 } else { MF_ANY() }) }
fn rs_flags(m: Ir, v: int) -> int { return M_V() + (3 << 4) + (m.ins.k[v] & MF_RO()) + (lp_mem_tag(m, v) << 16) }

// What only has bits outside of `highs` when the number x may be added
fn rs_moved(mut m: Ir, x: int, limits: int) -> int { return if limits < 0 { x } else { rs_vec(m, O_VADD(), x, limits) } }
// Ends the block: has one of the numbers in a and b a bit of `highs`?
fn rs_ask(mut m: Ir, a: int, b: int, highs: int, yes: int, no: int) {
    let any = rs_vec(m, O_VOR(), rs_vec(m, O_VAND(), a, highs), rs_vec(m, O_VAND(), b, highs))
    ir_br(m, ir_cmp(m, C_NE(), T_I32(), emit(m, O_VUMAXV(), T_I32(), any, 0 - 1, 0 - 1, 0, 2), ir_const(m, T_I32(), 0)), yes, no)
}

fn rs_loop(mut m: Ir, mut g: Cfg, r: int) {
    let head = g.w.t.head.d[r]
    if (m.blk.facts[head] & (LF_DONE() + LF_COUNTS())) != 0 || !lp_one_exit(g, m, r) || lp_latch_cond(m, g, r) < 0 { return }
    let c = rs_find(m, g, r)
    if !c.ok { return }
    let pre = g.w.t.pre.d[r]
    m.blk.facts[head] = bor(m.blk.facts[head], LF_COUNTS())
    lp_facts_of(m, g, r)
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[c.new]
    if !lp_trip(m, g, r) { return }
    let trip = g.w.v.trip
    lp_range(m, g, trip, 0)
    if g.w.v.most < RS_LEAST() || lp_hi(g, trip) < RS_LEAST() { return }
    let ty = T_I64()
    let checked = m.ins.op[c.new] != O_ADD()
    let signed = m.ins.op[c.new] == O_SADDT()
    let first = lp_phi_of(m, c.phi, pre)
    let s0 = lp_phi_of(m, c.sum, pre)
    lp_range(m, g, first, 0)
    let small = lp_within(g, first, 0, 1 << 40)
    mut ok = lp_cmp(m, g, C_ULT(), lp_addi(m, g, trip, 0 - RS_LEAST()), lp_int(m, g, ty, 1 << 40))
    if lp_const_is(m, ok, 0) { return }
    // In place: the number in front of a turn has been written over, a register still has it
    let same = m.ins.a[c.put] == m.ins.a[c.get] && m.ins.x[c.put] == m.ins.x[c.get]
    if !same && lp_may_meet(m, g, c.put, c.get) { ok = lp_both(m, g, ok, rs_apart(m, g, c, first, trip)) }
    if checked {
        let half = lp_int(m, g, ty, 1 << 61)
        ok = lp_both(m, g, ok, if signed { lp_cmp(m, g, C_ULT(), lp_add(m, g, s0, half), lp_int(m, g, ty, 1 << 62)) } else { lp_cmp(m, g, C_ULT(), s0, half) })
    }
    if lp_const_is(m, ok, 0) { return }
    let rest = lp_block_before(m, head)
    let one = lp_block_before(m, rest)
    let fill = lp_block_before(m, rest)
    let look = lp_block_before(m, rest)
    let put = lp_block_before(m, rest)
    let large = if checked { lp_block_before(m, rest) } else { 0 - 1 }
    let done = lp_block_before(m, rest)
    // one: with 2^t > trip a number may have the size 2^(61 - t)
    m.cur = one
    let zero = rs_vec(m, O_VSPLAT(), ir_const(m, ty, 0), 0 - 1)
    let x0 = ir_load(m, T_V(), m.ins.a[c.get], first, m.ins.x[c.get], rs_ahead(m, c))
    let x2 = ir_load(m, T_V(), m.ins.a[c.get], first, m.ins.x[c.get] + 16, rs_ahead(m, c))
    mut limits = 0 - 1
    mut highs = 0 - 1
    if checked {
        let shift = ir_bin(m, O_SUB(), ty, ir_un(m, O_CLZ(), ty, trip), ir_const(m, ty, 3))
        if signed { limits = rs_vec(m, O_VSPLAT(), ir_bin(m, O_SHL(), ty, ir_const(m, ty, 1), shift), 0 - 1) }
        highs = rs_vec(m, O_VSPLAT(), ir_bin(m, O_SHL(), ty, ir_const(m, ty, if signed { 0 - 2 } else { 0 - 1 }), shift), 0 - 1)
        rs_ask(m, rs_moved(m, x0, limits), rs_moved(m, x2, limits), highs, rest, fill)
    } else { ir_jmp(m, fill) }
    // fill: as if zeros stood in front of the first number
    m.cur = fill
    let start_sum = rs_vec(m, O_VSPLAT(), s0, 0 - 1)
    let near0 = rs_vec(m, O_VADD(), x0, emit(m, O_VZIP1(), T_V(), zero, x0, 0 - 1, 0, 3))
    let near2 = rs_vec(m, O_VADD(), x2, ir_load(m, T_V(), m.ins.a[c.get], first, m.ins.x[c.get] + 8, rs_ahead(m, c)))
    let low = rs_vec(m, O_VADD(), start_sum, near0)
    let up = rs_vec(m, O_VADD(), start_sum, rs_vec(m, O_VADD(), near2, near0))
    ir_store(m, m.ins.a[c.put], first, low, m.ins.x[c.put], rs_flags(m, c.put))
    ir_store(m, m.ins.a[c.put], first, up, m.ins.x[c.put] + 16, rs_flags(m, c.put))
    let from = ir_bin(m, O_ADD(), ty, first, ir_const(m, ty, 4))
    // At least one round is left to the loop itself: its end needs nothing new
    let end = ir_bin(m, O_ADD(), ty, from, ir_bin(m, O_AND(), ty, ir_bin(m, O_ADD(), ty, trip, ir_const(m, ty, 0 - 5)), ir_const(m, ty, 0 - RS_TURN())))
    ir_jmp(m, look)
    // look
    m.blk.facts[look] = LF_DONE()
    let i = hc_phi(m, look, ty, fill, from)
    let far = hc_phi(m, look, T_V(), fill, low)
    let last = hc_phi(m, look, T_V(), fill, up)
    let before = hc_phi(m, look, T_V(), fill, near2)
    let old = if same { hc_phi(m, look, T_V(), fill, x2) } else { 0 - 1 }
    mut x_last = old
    m.cur = look
    mut pairs = ints_new(8)
    mut even = 0 - 1
    mut odd = 0 - 1
    for k in irange(0, RS_TURN() / 2) {
        let x = ir_load(m, T_V(), m.ins.a[c.get], i, m.ins.x[c.get] + 16 * k, rs_ahead(m, c))
        // Two of them, so that both halves of a longer register are made the same way
        let y = if same && k < 2 { emit(m, O_VEXTQ(), T_V(), x_last, x, 0 - 1, 8, 0) } else { ir_load(m, T_V(), m.ins.a[c.get], i, m.ins.x[c.get] + 16 * k - 8, rs_ahead(m, c)) }
        x_last = x
        ints_push(pairs, rs_vec(m, O_VADD(), x, y))
        if checked {
            let moved = rs_moved(m, x, limits)
            if (k & 1) == 0 { even = if even < 0 { moved } else { rs_vec(m, O_VOR(), even, moved) } } else { odd = if odd < 0 { moved } else { rs_vec(m, O_VOR(), odd, moved) } }
        }
    }
    if checked {
        rs_ask(m, even, odd, highs, large, put)
    } else { ir_jmp(m, put) }
    // put
    m.cur = put
    mut two = far
    mut four = last
    mut back = before
    for k in irange(0, RS_TURN() / 2) {
        let sum = rs_vec(m, O_VADD(), two, rs_vec(m, O_VADD(), pairs.d[k], back))
        ir_store(m, m.ins.a[c.put], i, sum, m.ins.x[c.put] + 16 * k, rs_flags(m, c.put))
        back = pairs.d[k]
        two = four
        four = sum
    }
    let on = ir_bin(m, O_ADD(), ty, i, ir_const(m, ty, RS_TURN()))
    lp_phi_add(m, i, put, on)
    lp_phi_add(m, far, put, two)
    lp_phi_add(m, last, put, four)
    lp_phi_add(m, before, put, back)
    if same { lp_phi_add(m, old, put, x_last) }
    ir_br(m, ir_cmp(m, C_NE(), ty, on, end), look, done)
    // large: the sum so far
    mut so_far = 0 - 1
    mut reached = 0 - 1
    if checked {
        m.cur = large
        so_far = emit(m, O_VEXT(), ty, last, 0 - 1, 0 - 1, 1, 3)
        reached = rs_index(m, i, small)
        ir_jmp(m, rest)
    }
    m.cur = done
    let all = emit(m, O_VEXT(), ty, four, 0 - 1, 0 - 1, 1, 3)
    let after = rs_index(m, end, small)
    ir_jmp(m, rest)
    // rest
    let start = hc_phi(m, rest, ty, pre, first)
    let sum = hc_phi(m, rest, ty, pre, s0)
    if checked {
        lp_phi_add(m, start, one, first)
        lp_phi_add(m, sum, one, s0)
        lp_phi_add(m, start, large, reached)
        lp_phi_add(m, sum, large, so_far)
    }
    lp_phi_add(m, start, done, after)
    lp_phi_add(m, sum, done, all)
    lp_phi_set(m, c.phi, pre, start)
    lp_phi_set(m, c.sum, pre, sum)
    lp_rename_pred(m, head, pre, rest)
    m.cur = rest
    ir_jmp(m, head)
    lp_branch(m, pre, ok, one, rest)
    lp_did(g, LD_RUNNING())
}
