// Sums of floats in 32 lanes (docs/lanes.md). The loop itself adds round j to number j & 31 of an array in the frame:
//
//   %k = and.i64 %j, 31      %old = load.f32 %slot[%k*4+0]      %new = fma.f32 %x, %y, %old      store.f32 %new, %slot[%k*4+0]
//
// When j counts from a multiple of 32 and a turn does 32 rounds, every lane gets one round in each turn. The lanes stay in registers then,
// are loaded in front of the vector loop and stored on every way out of it, so that the loop itself can go on at any turn. The order in every
// lane and all bits are those of the loop itself.
//
// The three instructions are taken off the list of the vectoriser: its other parts see a loop without this sum.

fn RG_ROW() -> int { return 6 }
fn RG_LOAD() -> int { return 0 }
fn RG_NEW() -> int { return 1 }
fn RG_STORE() -> int { return 2 }
fn RG_ACC() -> int { return 3 }         // place of its registers in acc
fn RG_COUNT() -> int { return 4 }       // registers of a turn
fn RG_LANE() -> int { return 5 }        // bits

fn vl_any(g: Cfg) -> bool { return g.w.x.ring.n > 0 }

// Takes the sums in lanes off the list
fn vl_find(m: Ir, mut g: Cfg, r: int) {
    g.w.x.ring.n = 0
    mut i = 0
    while i < g.w.x.list.n {
        let s = g.w.x.list.d[i]
        if m.ins.op[s] == O_STORE() { vl_sum(m, g, r, s) }
        i += 1
    }
    if g.w.x.ring.n == 0 { return }
    mut k = 0
    i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        if !vl_has(g, v) {
            g.w.x.list.d[k] = v
            k += 1
        }
        i += 1
    }
    g.w.x.list.n = k
}

fn vl_has(g: Cfg, v: int) -> bool {
    mut at = 0
    while at < g.w.x.ring.n {
        if g.w.x.ring.d[at] == v || g.w.x.ring.d[at + 1] == v || g.w.x.ring.d[at + 2] == v { return true }
        at += RG_ROW()
    }
    return false
}

// Is store s the end of a sum in lanes?
fn vl_sum(m: Ir, mut g: Cfg, r: int, s: int) {
    let f = lp_mem_fmt(m, s)
    if f != M_F32() && f != M_F64() { return }
    let size = lp_mem_size(f)
    let slot = m.ins.a[s]
    let k = m.ins.b[s]
    if k < 0 || m.ins.op[slot] != O_SLOT() || (1 << ((m.ins.k[s] >> 4) & 15)) != size || m.ins.x[s] < 0 { return }
    if !vl_turns(m, g, r, k) || m.ins.x[s] + 32 * size > m.ins.x[slot] { return }
    let v = m.ins.c[s]
    if !ve_inside(g, v) || g.w.x.uses.d[v] != 1 { return }
    let op = m.ins.op[v]
    let old = if op == O_FMA() || op == O_FNMA() { m.ins.c[v] } else if m.ins.op[m.ins.a[v]] == O_LOAD() && vl_same(m, m.ins.a[v], s) { m.ins.a[v] } else { m.ins.b[v] }
    if op != O_FMA() && op != O_FNMA() && op != O_FADD() && op != O_FMUL() && !(op == O_FSUB() && old == m.ins.a[v]) { return }
    if !ve_inside(g, old) || g.w.x.uses.d[old] != 1 || m.ins.op[old] != O_LOAD() || !vl_same(m, old, s) { return }
    if m.ins.blk[old] != m.ins.blk[s] || m.ins.blk[v] != m.ins.blk[s] || !vl_private(m, g, r, slot, old, s) { return }
    ints_push(g.w.x.ring, old)
    ints_push(g.w.x.ring, v)
    ints_push(g.w.x.ring, s)
    ints_push(g.w.x.ring, 0)
    ints_push(g.w.x.ring, 0)
    ints_push(g.w.x.ring, 8 * size)
}

fn vl_same(m: Ir, l: int, s: int) -> bool {
    return m.ins.a[l] == m.ins.a[s] && m.ins.b[l] == m.ins.b[s] && m.ins.x[l] == m.ins.x[s] && (m.ins.k[l] & 255) == (m.ins.k[s] & 255)
}

// Does k go through 0 .. 31 again and again from the first round on?
fn vl_turns(m: Ir, mut g: Cfg, r: int, k: int) -> bool {
    if m.ins.op[k] != O_AND() { return false }
    let last = lp_const_is(m, m.ins.b[k], 31)
    if !last && !lp_const_is(m, m.ins.a[k], 31) { return false }
    let j = if last { m.ins.a[k] } else { m.ins.b[k] }
    if lp_iv(m, g, r, j) != 1 || g.w.v.step != 1 { return false }
    let start = lp_phi_of(m, j, g.w.t.pre.d[r])
    return lp_is_const(m, start) && (m.ins.x[start] & 31) == 0
}

// These runtime kernels consume the lanes synchronously. An earlier or
// later reduction can reuse the same slot without making its address escape.
fn vl_borrow(m: Ir, v: int, arg: int) -> bool {
    if m.ins.op[v] != O_CALLX() || m.ins.ty[v] != T_NONE() || arg + 1 != m.ins.b[v] { return false }
    let name = m.ins.x[v]
    if arg == 3 { return name_is(m.names, name, "rt_dot_add_f64_lanes") || name_is(m.names, name, "rt_dot_add_f32_lanes") }
    return arg == 4 && name_is(m.names, name, "rt_exp_sub_lanes_f32")
}

// Does the slot stay local, and only the two accesses touch it in this loop?
fn vl_private(m: Ir, g: Cfg, r: int, slot: int, old: int, s: int) -> bool {
    mut i = 0
    while i < g.order.n {
        let b = g.order.d[i]
        let here = lp_in(g.w.t, b, r)
        mut v = m.blk.first[b]
        while v >= 0 {
            let n = n_uses(m, v)
            mut q = 0
            while q < n {
                if use_at(m, v, q) == slot {
                    if here && v != old && v != s { return false }
                    if q != 0 || (m.ins.op[v] != O_LOAD() && m.ins.op[v] != O_STORE()) {
                        if here || !vl_borrow(m, v, q) { return false }
                    }
                }
                q += 1
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return true
}

// The narrowest lanes: they decide with the others how many rounds a vector does
fn vl_lane(g: Cfg) -> int {
    mut w = 64
    mut at = 0
    while at < g.w.x.ring.n {
        w = min2(w, g.w.x.ring.d[at + RG_LANE()])
        at += RG_ROW()
    }
    return w
}

// What is added, and the condition under which it is
fn vl_want(m: Ir, mut g: Cfg) {
    mut at = 0
    while at < g.w.x.ring.n {
        let v = g.w.x.ring.d[at + RG_NEW()]
        let n = n_uses(m, v)
        mut i = 0
        while i < n {
            if use_at(m, v, i) != g.w.x.ring.d[at] { ve_want(m, g, use_at(m, v, i), g.w.x.ring.d[at + RG_LANE()]) }
            i += 1
        }
        ve_want_guard(m, g, g.w.x.guard.d[m.ins.blk[v]])
        at += RG_ROW()
    }
}

// ---- code ----------------------------------------------------------------------------------------------------------------------------
fn vl_place(m: Ir, g: Cfg, at: int, i: int) -> int { return m.ins.x[g.w.x.ring.d[at + RG_STORE()]] + 16 * i }

// The lanes come into registers in front of the vector loop
fn vl_open(mut m: Ir, mut g: Cfg, copies: int) {
    mut at = 0
    while at < g.w.x.ring.n {
        let n = vc_count(g, g.w.x.ring.d[at + RG_LANE()]) * copies
        g.w.x.ring.d[at + RG_ACC()] = g.w.x.acc.n
        g.w.x.ring.d[at + RG_COUNT()] = n
        mut i = 0
        while i < n {
            lp_at_end(g, m, g.w.x.now.enter)
            let x = lp_put(m, g, ins_free(m, O_LOAD(), T_V(), m.ins.a[g.w.x.ring.d[at]], 0 - 1, 0 - 1, vl_place(m, g, at, i), M_V()))
            lp_at_end(g, m, g.w.x.now.block)
            vc_acc_new(m, g, x)
            i += 1
        }
        at += RG_ROW()
    }
}

// One vector of rounds
fn vl_copy(mut m: Ir, mut g: Cfg) {
    mut at = 0
    while at < g.w.x.ring.n && g.w.x.now.why == 0 {
        let v = g.w.x.ring.d[at + RG_NEW()]
        let w = g.w.x.ring.d[at + RG_LANE()]
        let e = g.w.x.guard.d[m.ins.blk[v]]
        let n = vc_count(g, w)
        m.pos = m.ins.pos[v]
        mut j = 0
        while j < n {
            let place = g.w.x.ring.d[at + RG_ACC()] + 2 * (g.w.x.now.copy * n + j)
            let old = g.w.x.acc.d[place]
            mut y = vl_step(m, g, v, g.w.x.ring.d[at], w, j, old)
            if e >= 0 { y = vc_op(m, g, O_VBSL(), VC_16B(), vc_guard(m, g, e, w, j), y, old, 0) }
            g.w.x.acc.d[place] = y
            j += 1
        }
        at += RG_ROW()
    }
}

fn vl_step(mut m: Ir, mut g: Cfg, v: int, load: int, w: int, j: int, old: int) -> int {
    let op = m.ins.op[v]
    if op == O_FMA() || op == O_FNMA() {
        let a = vc_reg(m, g, m.ins.a[v], w, j)
        let b = vc_reg(m, g, m.ins.b[v], w, j)
        return vc_op(m, g, if op == O_FMA() { O_VFMA() } else { O_VFNMA() }, vc_shape(w), a, b, old, 0)
    }
    let x = vc_reg(m, g, if m.ins.a[v] == load { m.ins.b[v] } else { m.ins.a[v] }, w, j)
    return vc_op2(m, g, if op == O_FMUL() { O_VFMUL() } else if op == O_FSUB() { O_VFSUB() } else { O_VFADD() }, vc_shape(w), old, x)
}

// The lanes go back to memory, as they are behind the turn (side 0) or in front of it (side 1)
fn vl_store(mut m: Ir, mut g: Cfg, side: int) {
    mut at = 0
    while at < g.w.x.ring.n {
        mut i = 0
        while i < g.w.x.ring.d[at + RG_COUNT()] {
            lp_put(m, g, ins_free(m, O_STORE(), T_NONE(), m.ins.a[g.w.x.ring.d[at]], 0 - 1, g.w.x.acc.d[g.w.x.ring.d[at + RG_ACC()] + 2 * i + side], vl_place(m, g, at, i), M_V()))
            i += 1
        }
        at += RG_ROW()
    }
}

// Vectors in a turn: always 32 rounds. 0 = the registers do not suffice, or the loop may not do so many rounds at once
fn vl_copies(g: Cfg, fixed: int, own: int, come: int) -> int {
    let copies = 32 / g.w.x.now.rounds
    mut shared = 0
    mut at = 0
    while at < g.w.x.red.n {
        if g.w.x.red.d[at + RD_MODE()] == RM_LANES() { shared += g.w.x.red.d[at + RD_COUNT()] }
        at += RD_ROW()
    }
    // Counters: the phi, four constants and one vector on the way (vc_counter)
    let counters = g.w.x.ivs.n / IV_ROW()
    let each = own - shared - counters
    if fixed + each * copies + shared * 2 + counters * 6 + come > 31 || g.w.v.most < 32 || 32 > min2(g.w.x.now.apart, g.w.x.now.limit) { return 0 }
    return copies
}

// ---- exact totals of integers -----------------------------------------------------------------------------------------------------------
// The loop itself adds x to 128 bits: lo2 = lo + x, hi2 = hi + (x >> 63) + (lo2 < x). In vectors the lanes are plain sums of 64 bits that set the
// sticky flag when one of them leaves its range. Behind the vector loop they are joined without loss; when the flag is set, nothing of it
// counts and the loop itself does these rounds again.
// x86-64 has no such sum, and testing every lane costs four times the addition. There two sums are kept: L of x, modulo 2^64, and H, which says
// about how large the whole is. L is what the whole differs from H by. Nothing is tested, and no round is done again.
//   x >= 0: H is the sum of x >> 32. For up to 2^32 rounds it holds every bit, and the whole is H * 2^32 + E with 0 <= E < 2^64
//   other x: H is the sum of x with both of its 32-bit halves shifted right by 15, the sign too, taken as one number again. For each round
//   H * 2^15 differs from x by less than 2^47 + 2^32, so for up to 2^14 rounds the whole is H * 2^15 + E with -2^62 < E < 2^62; and H stays
//   below 2^62 + 2^46
fn RM_PAIR() -> int { return 3 }        // mode of the two reductions, that of lo first

// Do lo and hi, two phis of the header, make such a total? Then their steps leave the list and both become reductions
fn vp_find(m: Ir, mut g: Cfg, r: int) {
    let latch = g.w.t.latch.d[r]
    mut p = m.blk.first[g.w.t.head.d[r]]
    while lp_is_phi(m, p) {
        if m.ins.ty[p] == T_I64() && ve_kind(g, p) != VK_RED() {
            mut q = m.blk.first[g.w.t.head.d[r]]
            while lp_is_phi(m, q) {
                if q != p && m.ins.ty[q] == T_I64() && ve_kind(g, q) != VK_RED() && ve_kind(g, p) != VK_RED() { vp_pair(m, g, r, p, q, lp_phi_of(m, p, latch), lp_phi_of(m, q, latch)) }
                q = m.ins.nx[q]
            }
        }
        p = m.ins.nx[p]
    }
}

fn vp_pair(m: Ir, mut g: Cfg, r: int, lo: int, hi: int, lo2: int, hi2: int) {
    if !ve_inside(g, lo2) || !ve_inside(g, hi2) || m.ins.op[lo2] != O_ADD() || m.ins.op[hi2] != O_ADD() { return }
    if g.w.x.guard.d[m.ins.blk[lo2]] != 0 - 1 || g.w.x.uses.d[lo] != 1 || g.w.x.uses.d[hi] != 1 { return }
    if !(m.ins.a[lo2] == lo) && !(m.ins.b[lo2] == lo) { return }
    let x = if m.ins.a[lo2] == lo { m.ins.b[lo2] } else { m.ins.a[lo2] }
    if x == lo || !ve_inside(g, x) { return }
    // The parts of hi2: hi itself, the sign of x and the carry, each once. s holds what is left to look at, z what the total owns
    g.w.s.n = 0
    g.w.z.n = 0
    ints_push(g.w.s, hi2)
    ints_push(g.w.z, lo2)
    mut old = 0
    mut sign = 0
    mut carry = 0
    while g.w.s.n > 0 {
        let v = ints_pop(g.w.s)
        if v == hi { old += 1 }
        else if !ve_inside(g, v) || g.w.z.n > 12 || m.ins.blk[v] != m.ins.blk[lo2] || (v != hi2 && g.w.x.uses.d[v] != 1) { return }
        else if m.ins.op[v] == O_ADD() {
            ints_push(g.w.z, v)
            ints_push(g.w.s, m.ins.a[v])
            ints_push(g.w.s, m.ins.b[v])
        }
        else if m.ins.op[v] == O_SAR() && m.ins.a[v] == x && lp_const_is(m, m.ins.b[v], 63) { sign += 1 ; ints_push(g.w.z, v) }
        else if m.ins.op[v] == O_ZEXT() {
            let c = m.ins.a[v]
            if !ve_inside(g, c) || g.w.x.uses.d[c] != 1 || m.ins.op[c] != O_ICMP() { return }
            let below = m.ins.k[c] == C_ULT() + (T_I64() << 8) && m.ins.a[c] == lo2 && m.ins.b[c] == x
            let above = m.ins.k[c] == C_UGT() + (T_I64() << 8) && m.ins.b[c] == lo2 && m.ins.a[c] == x
            if !below && !above { return }
            carry += 1
            ints_push(g.w.z, v)
            ints_push(g.w.z, c)
        } else { return }
    }
    lp_range(m, g, x, 0)
    if old != 1 || carry != 1 || (sign != 1 && !(sign == 0 && lp_lo(g, x) >= 0)) || g.w.x.uses.d[lo2] != 2 || g.w.x.uses.d[hi2] != 1 { return }
    vp_row(m, g, r, lo, lo2, x)
    vp_row(m, g, r, hi, hi2, x)
    mut k = 0
    mut i = 0
    while i < g.w.x.list.n {
        let v = g.w.x.list.d[i]
        if !lp_has(g.w.z, v) { g.w.x.list.d[k] = v ; k += 1 }
        i += 1
    }
    g.w.x.list.n = k
}

// RD_MASKED holds what is added
fn vp_row(m: Ir, mut g: Cfg, r: int, p: int, next: int, x: int) {
    let at = g.w.x.red.n
    ints_fill_more(g.w.x.red, RD_ROW())
    ve_member_enter(g, p, at)
    ve_member_enter(g, next, at)
    g.w.x.red.d[at + RD_PHI()] = p
    g.w.x.red.d[at + RD_OP()] = O_ADD()
    g.w.x.red.d[at + RD_LANE()] = 64
    g.w.x.red.d[at + RD_MODE()] = RM_PAIR()
    g.w.x.red.d[at + RD_CHECK()] = 0 - 1
    g.w.x.red.d[at + RD_START()] = lp_phi_of(m, p, g.w.t.pre.d[r])
    g.w.x.red.d[at + RD_MASKED()] = x
    // Numbers from 0 to 127 are added as bytes, 16 rounds in a register: four bytes into 32 bits, two of those into a lane of 64
    lp_range(m, g, x, 0)
    let little = lp_lo(g, x) >= 0 && lp_hi(g, x) <= 127 && lp_lo(g, x) <= lp_hi(g, x)
    g.w.x.red.d[at + RD_SIGN()] = if little { VP_BYTES() } else { 0 }
    // A word widened by the load for the sum: on ARM add adjacent
    // words into doublewords directly. Use the sign of that load.
    if !little && m.ops.flags[O_NO_RECORDS()] == 0 && m.ins.op[x] == O_LOAD() && m.ins.ty[x] == T_I64() {
        let fmt = lp_mem_fmt(m, x)
        if fmt == M_I32() || fmt == M_U32() { g.w.x.red.d[at + RD_SIGN()] = VP_WORDS() }
    }
}
fn VP_WORDS() -> int { return 32 }
fn vp_words(g: Cfg, at: int) -> bool { return vp_is(g, at) && g.w.x.red.d[at + RD_SIGN()] == VP_WORDS() }
fn VP_BYTES() -> int { return 8 }
fn vp_little(g: Cfg, at: int) -> bool { return vp_is(g, at) && g.w.x.red.d[at + RD_SIGN()] == VP_BYTES() }
// Lanes of the numbers that a total takes
fn vp_lane(g: Cfg, at: int) -> int { return if vp_little(g, at) { 8 } else if vp_words(g, at) { 32 } else { 64 } }
// The rounds of one register, when every value of the loop fits: true = all totals of small numbers take bytes. Otherwise none does
fn vp_bytes(mut g: Cfg, may: bool) -> bool {
    mut any = false
    mut at = 0
    while at < g.w.x.red.n {
        if vp_little(g, at) { if may { any = true } else { g.w.x.red.d[at + RD_SIGN()] = 0 } }
        at += RD_ROW()
    }
    return any
}
fn ints_fill_more(mut v: Ints, n: int) {
    mut i = 0
    while i < n { ints_push(v, 0) ; i += 1 }
}

fn vp_is(g: Cfg, at: int) -> bool { return g.w.x.red.d[at + RD_MODE()] == RM_PAIR() }
// Is it the row of lo? Both stand side by side, and rows of other reductions are never pairs
fn vp_first(g: Cfg, at: int) -> bool {
    mut n = 0
    mut i = at
    while i >= 0 && vp_is(g, i) { n += 1 ; i -= RD_ROW() }
    return (n & 1) == 1
}
fn vp_any(g: Cfg) -> bool {
    mut at = 0
    while at < g.w.x.red.n { if vp_is(g, at) { return true } ; at += RD_ROW() }
    return false
}
fn vp_count(m: Ir, mut g: Cfg, at: int) -> int { return if vp_first(g, at) || vp_halves(m, g, at) { vc_count(g, vp_lane(g, at)) } else { 0 } }

// Are the upper halves summed on their own, in the registers of the row of hi?
fn vp_halves(m: Ir, mut g: Cfg, at: int) -> bool { return m.ops.flags[O_NO_RECORDS()] != 0 && !vp_little(g, at) && !vp_calm(m, g, at) }
fn VP_HALVES() -> int { return 1 << 32 }  // rounds for which they are enough
fn VP_SHIFTED() -> int { return 1 << 14 } // the same with a sign
fn VP_SHIFT() -> int { return 15 }
// Numbers with a sign, four or eight registers in a turn: registers q and q + 2 (of four, so that two pairs of neighbours meet) put the upper
// halves of their numbers into one register, and x >> 47 is summed in lanes of 32 bits
fn VP_PACKED() -> int { return 47 }
fn vp_packed(m: Ir, mut g: Cfg, at: int, copies: int) -> bool { return copies * vc_count(g, 64) % 4 == 0 && vp_halves(m, g, at) && vp_signed(m, g, at) }
// Adds the upper halves of y, the numbers of register j of the copy in work
fn vp_pack(mut m: Ir, mut g: Cfg, at: int, j: int, y: int) {
    let q = g.w.x.now.copy * vc_count(g, 64) + j
    if q % 4 < 2 {
        let place = vc_new(g, 1)
        g.w.x.parts.d[place] = y
        vc_keep(g, 0 - 1 - (at * 64 + q), place, 1)
        return
    }
    let x = g.w.x.ones.d[vc_kept(g, 0 - 1 - (at * 64 + q - 2))]
    let up = vc_acc(g, at + RD_ROW(), j)
    let part = vc_op(m, g, O_VSAR(), VC_4S(), vc_op2(m, g, O_VUZP2(), VC_4S(), x, y), 0 - 1, 0 - 1, VP_SHIFT())
    g.w.x.acc.d[up] = vc_op2(m, g, O_VADD(), VC_4S(), g.w.x.acc.d[up], part)
}
fn vp_limit(m: Ir, mut g: Cfg) {
    mut at = 0
    while at < g.w.x.red.n {
        // Fewer than 2^62 in absolute value per stage, including the
        // sum of all lanes. vp_sums then adds it to the old 128 bits.
        if vp_words(g, at) { g.w.x.now.limit = min2(g.w.x.now.limit, 1 << 30) }
        if vp_is(g, at) { if vp_halves(m, g, at) { g.w.x.now.limit = min2(g.w.x.now.limit, if vp_signed(m, g, at) { VP_SHIFTED() } else { VP_HALVES() }) } }
        at += RD_ROW()
    }
}
// Has the total terms below zero?
fn vp_signed(m: Ir, mut g: Cfg, at: int) -> bool {
    lp_range(m, g, g.w.x.red.d[at + RD_MASKED()], 0)
    return lp_lo(g, g.w.x.red.d[at + RD_MASKED()]) < 0
}

fn vp_want(m: Ir, mut g: Cfg) {
    mut at = 0
    while at < g.w.x.red.n { if vp_is(g, at) { ve_want(m, g, g.w.x.red.d[at + RD_MASKED()], vp_lane(g, at)) } ; at += RD_ROW() }
}

// Can no lane leave 64 bits, however long the loop is? Memory has less than 2^48 places, so a loop that walks through it has no more rounds
fn vp_calm(m: Ir, mut g: Cfg, at: int) -> bool {
    if vp_words(g, at) { return true }
    mut most = g.w.v.most
    mut i = 0
    while i < g.w.x.grp.n {
        if g.w.x.grp.d[i + GR_STEP()] != 0 { most = min2(most, 1 << 48) }
        i += GR_ROW()
    }
    let x = g.w.x.red.d[at + RD_MASKED()]
    lp_range(m, g, x, 0)
    let far = max2(lp_hi(g, x), if lp_lo(g, x) == LP_MIN() { LP_MAX() } else { 0 - lp_lo(g, x) })
    return most > 0 && far < (1 << 62) / most
}
fn vp_is_zero(m: Ir, v: int) -> bool { return m.ins.op[v] == O_VSPLAT() && lp_const_is(m, m.ins.a[v], 0) }

fn vp_copy(mut m: Ir, mut g: Cfg) {
    mut at = 0
    while at < g.w.x.red.n && g.w.x.now.why == 0 {
        if vp_is(g, at) && vp_first(g, at) {
            mut j = 0
            let both = if vp_little(g, at) { vc_share_ones(m, g, g.w.x.red.d[at + RD_MASKED()]) } else { 0 - 1 }
            let c = g.w.x.now.copy
            for i in irange(0, if both < 0 { 0 } else { 2 }) {
                g.w.x.now.copy = c - 1 + i
                let four = vc_op(m, g, O_VUDOT(), VC_4S(), g.w.x.parts.d[both + i], vc_same(m, g, 1, 8), vc_same(m, g, 0, 32), 0)
                g.w.x.acc.d[vc_acc(g, at, 0)] = vc_op2(m, g, O_VUADALP(), VC_4S(), g.w.x.acc.d[vc_acc(g, at, 0)], four)
            }
            g.w.x.now.copy = c
            while both == 0 - 1 && vp_little(g, at) && j < vc_count(g, 8) {
                let i = vc_acc(g, at, j)
                let x = g.w.x.red.d[at + RD_MASKED()]
                mut p = vc_sum_ones(m, g, x, j)
                if p < 0 { p = vc_reg(m, g, x, 8, j) }
                let four = vc_op(m, g, O_VUDOT(), VC_4S(), p, vc_same(m, g, 1, 8), vc_same(m, g, 0, 32), 0)
                g.w.x.acc.d[i] = vc_op2(m, g, O_VUADALP(), VC_4S(), g.w.x.acc.d[i], four)
                j += 1
            }
            if vp_words(g, at) {
                let x = g.w.x.red.d[at + RD_MASKED()]
                let op = if lp_mem_fmt(m, x) == M_I32() { O_VSADALP() } else { O_VUADALP() }
                for k in irange(0, vc_count(g, 32)) {
                    let i = vc_acc(g, at, k)
                    let words = vc_reg(m, g, x, 32, k)
                    g.w.x.acc.d[i] = vc_op2(m, g, op, VC_4S(), g.w.x.acc.d[i], words)
                }
            }
            while vp_lane(g, at) == 64 && j < vc_count(g, 64) {
                let i = vc_acc(g, at, j)
                let y = vc_reg(m, g, g.w.x.red.d[at + RD_MASKED()], 64, j)
                let old = g.w.x.acc.d[i]
                let pairs = m.ins.op[y] == O_VUADALP() || m.ins.op[y] == O_VSADALP()
                if vp_halves(m, g, at) {
                    g.w.x.acc.d[i] = vc_op2(m, g, O_VADD(), vc_shape(64), old, y)
                    if vp_packed(m, g, at, g.w.x.now.copies) { vp_pack(m, g, at, j, y) }
                    else {
                        let up = vc_acc(g, at + RD_ROW(), j)
                        let part = if vp_signed(m, g, at) { vc_op(m, g, O_VSAR(), VC_4S(), y, 0 - 1, 0 - 1, VP_SHIFT()) } else { vc_op(m, g, O_VSHR(), vc_shape(64), y, 0 - 1, 0 - 1, 32) }
                        g.w.x.acc.d[up] = vc_op2(m, g, O_VADD(), vc_shape(64), g.w.x.acc.d[up], part)
                    }
                }
                else if !vp_calm(m, g, at) { g.w.x.acc.d[i] = vc_op2(m, g, O_VSQADD(), vc_shape(64), old, y) }
                // Sums of neighbours that were made from nothing go into the total at once
                else if pairs && m.ins.k[y] == VC_4S() && vp_is_zero(m, m.ins.a[y]) { g.w.x.acc.d[i] = vc_op2(m, g, m.ins.op[y], VC_4S(), old, m.ins.b[y]) }
                else { g.w.x.acc.d[i] = vc_op2(m, g, O_VADD(), vc_shape(64), old, y) }
                j += 1
            }
        }
        at += RD_ROW()
    }
}

// The lanes behind the vector loop added to both halves in RD_NOW. The halves of all lanes are summed on their own: that never leaves 64 bits.
// The answer is the condition under which nothing of it counts
fn vp_sums(mut m: Ir, mut g: Cfg, at: int, copies: int, side: int) -> int {
    if vp_halves(m, g, at) { return vp_sums_halves(m, g, at, copies, side) }
    let n = g.w.x.red.d[at + RD_COUNT()] * copies
    let from = g.w.x.red.d[at + RD_ACC()] + side
    if vp_words(g, at) {
        // The entire stage fits in one signed doubleword (vp_limit).
        let total = vp_all(m, g, from, n)
        let sign = lp_bin(m, g, O_SAR(), T_I64(), total, lp_int(m, g, T_I64(), 63))
        vp_add(m, g, at, total, sign)
        return lp_int(m, g, T_I32(), 0)
    }
    let bad = if vp_calm(m, g, at) { lp_int(m, g, T_I32(), 0) } else { lp_put(m, g, ins_free(m, O_QCGET(), T_I32(), 0 - 1, 0 - 1, 0 - 1, 0, 0)) }
    mut low = vc_same(m, g, 0, 64)
    mut high = low
    mut i = 0
    while i < n {
        let a = g.w.x.acc.d[from + 2 * i]
        let b = if i + 1 < n { g.w.x.acc.d[from + 2 * i + 2] } else { vc_same(m, g, 0, 64) }
        low = vc_op2(m, g, O_VUADALP(), VC_4S(), low, vc_op2(m, g, O_VUZP1(), VC_4S(), a, b))
        high = vc_op2(m, g, O_VSADALP(), VC_4S(), high, vc_op2(m, g, O_VUZP2(), VC_4S(), a, b))
        i += 2
    }
    let l = vc_scalar(m, g, O_VADDV(), T_I64(), 64, low, 0)
    let h = vc_scalar(m, g, O_VADDV(), T_I64(), 64, high, 0)
    let half = lp_int(m, g, T_I64(), 32)
    let x = lp_add(m, g, l, lp_bin(m, g, O_SHL(), T_I64(), h, half))
    let up = lp_add(m, g, lp_bin(m, g, O_SAR(), T_I64(), h, half), vp_carry(m, g, x, l))
    vp_add(m, g, at, x, up)
    return bad
}

// The whole is low + 2^64 * up
fn vp_sums_halves(mut m: Ir, mut g: Cfg, at: int, copies: int, side: int) -> int {
    let n = g.w.x.red.d[at + RD_COUNT()] * copies
    let low = vp_all(m, g, g.w.x.red.d[at + RD_ACC()] + side, n)
    if vp_packed(m, g, at, copies) {
        vp_sums_packed(m, g, at, low, g.w.x.red.d[at + RD_ROW() + RD_ACC()] + side, n)
        return lp_int(m, g, T_I32(), 0)
    }
    let h = vp_all(m, g, g.w.x.red.d[at + RD_ROW() + RD_ACC()] + side, n)
    let signed = vp_signed(m, g, at)
    let shift = if signed { VP_SHIFT() } else { 32 }
    // H * 2^shift in 128 bits, and what is missing to low
    let near = lp_bin(m, g, O_SHL(), T_I64(), h, lp_int(m, g, T_I64(), shift))
    mut up = lp_bin(m, g, if signed { O_SAR() } else { O_SHR() }, T_I64(), h, lp_int(m, g, T_I64(), 64 - shift))
    if signed { up = lp_add(m, g, up, lp_bin(m, g, O_SAR(), T_I64(), lp_sub(m, g, low, near), lp_int(m, g, T_I64(), 63))) }
    vp_add(m, g, at, low, lp_add(m, g, up, vp_carry(m, g, low, near)))
    return lp_int(m, g, T_I32(), 0)
}
// The same after vp_pack. What x >> 47 leaves out is never below zero and less than 2^47, so the whole is H * 2^47 + E with 0 <= E < 2^61.
// 2^14 numbers of at most 2^16 fit into 32 bits, all lanes together
fn vp_sums_packed(mut m: Ir, mut g: Cfg, at: int, low: int, from: int, n: int) {
    mut x = 0 - 1
    for q in irange(0, n) {
        if q % 4 >= 2 { x = if x < 0 { g.w.x.acc.d[from + 2 * q] } else { vc_op2(m, g, O_VADD(), VC_4S(), x, g.w.x.acc.d[from + 2 * q]) } }
    }
    let h = lp_un(m, g, O_SEXT(), T_I64(), vc_scalar(m, g, O_VADDV(), T_I32(), 32, x, 0))
    let near = lp_bin(m, g, O_SHL(), T_I64(), h, lp_int(m, g, T_I64(), VP_PACKED()))
    let up = lp_bin(m, g, O_SAR(), T_I64(), h, lp_int(m, g, T_I64(), 64 - VP_PACKED()))
    vp_add(m, g, at, low, lp_add(m, g, up, vp_carry(m, g, low, near)))
}
// The lanes of n registers in one number
fn vp_all(mut m: Ir, mut g: Cfg, from: int, n: int) -> int {
    mut x = g.w.x.acc.d[from]
    for i in irange(1, n) { x = vc_op2(m, g, O_VADD(), vc_shape(64), x, g.w.x.acc.d[from + 2 * i]) }
    return vc_scalar(m, g, O_VADDV(), T_I64(), 64, x, 0)
}
// x + 2^64 * up goes into both halves in RD_NOW
fn vp_add(mut m: Ir, mut g: Cfg, at: int, x: int, up: int) {
    let lo = lp_add(m, g, g.w.x.red.d[at + RD_NOW()], x)
    g.w.x.red.d[at + RD_NOW()] = lo
    let hi = at + RD_ROW() + RD_NOW()
    g.w.x.red.d[hi] = lp_add(m, g, lp_add(m, g, g.w.x.red.d[hi], up), vp_carry(m, g, lo, x))
}
fn vp_carry(mut m: Ir, mut g: Cfg, sum: int, part: int) -> int { return lp_un(m, g, O_ZEXT(), T_I64(), lp_cmp(m, g, C_ULT(), sum, part)) }
