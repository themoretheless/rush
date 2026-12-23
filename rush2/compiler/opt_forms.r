// How a loop counts and how it finds its memory, chosen after all other passes over loops. Two counters
// in step become one. Accesses that move together get a pointer that moves with them and constant
// distances from it, a single one shares the counter of the loop as a scaled index. A counter that only
// the test of the loop still looks at goes: the test compares a pointer with its end instead.
// docs/ir.md, compiler/loops.r

// ---- accesses that move together ----------------------------------------------------------------
// Rows in g.w.x.grp
fn FM_ROW() -> int { return 6 }
fn FM_FIRST() -> int { return 0 }       // row: the address of its first access in the first round
fn FM_STEP() -> int { return 1 }        // bytes from one round to the next
fn FM_LOW() -> int { return 2 }         // distances of its accesses from FIRST
fn FM_HIGH() -> int { return 3 }
fn FM_SIZE() -> int { return 4 }        // bytes of an access, 0 = they differ
fn FM_WAY() -> int { return 5 }         // FW_*

fn FW_STAY() -> int { return 0 }        // as it is
fn FW_POINTER() -> int { return 1 }
fn FW_INDEX() -> int { return 2 }       // fixed base and the counter of the loop

// Rows in g.w.x.mem: access, its group, its distance
fn FA_ROW() -> int { return 3 }

// Distances that every load and store can hold
fn FM_REACH() -> int { return 4000 }

fn fm_enter(m: Ir, mut g: Cfg, r: int, v: int) {
    let row = lp_address(m, g, v)
    if row < 0 { return }
    if lp_row_step(m, g, r, row) == 0 { return }
    let step = g.w.v.step
    let first = lp_row_first_of(m, g, r, row)
    if first < 0 { return }
    let size = lp_mem_size(lp_mem_fmt(m, v))
    mut at = 0
    mut far = 0
    while at < g.w.x.grp.n {
        if g.w.x.grp.d[at + FM_STEP()] == step {
            if lp_row_apart(g, first, g.w.x.grp.d[at + FM_FIRST()]) {
                far = g.w.v.far
                if max2(far, g.w.x.grp.d[at + FM_HIGH()]) - min2(far, g.w.x.grp.d[at + FM_LOW()]) <= FM_REACH() { break }
            }
        }
        at += FM_ROW()
    }
    if at == g.w.x.grp.n {
        far = 0
        ints_push(g.w.x.grp, first)
        ints_push(g.w.x.grp, step)
        ints_push(g.w.x.grp, 0)
        ints_push(g.w.x.grp, 0)
        ints_push(g.w.x.grp, size)
        ints_push(g.w.x.grp, FW_STAY())
    }
    g.w.x.grp.d[at + FM_LOW()] = min2(far, g.w.x.grp.d[at + FM_LOW()])
    g.w.x.grp.d[at + FM_HIGH()] = max2(far, g.w.x.grp.d[at + FM_HIGH()])
    if g.w.x.grp.d[at + FM_SIZE()] != size { g.w.x.grp.d[at + FM_SIZE()] = 0 }
    ints_push(g.w.x.mem, v)
    ints_push(g.w.x.mem, at)
    ints_push(g.w.x.mem, far)
}

// The accesses of loop r itself, those of loops inside have their own
fn fm_collect(m: Ir, mut g: Cfg, r: int) {
    g.w.x.grp.n = 0
    g.w.x.mem.n = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        mut v = m.blk.first[b]
        while v >= 0 && g.w.t.of.d[b] == r {
            if lp_is_access(m, v) { fm_enter(m, g, r, v) }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// ---- what a form costs ---------------------------------------------------------------------------
// The counter that the test of the loop looks at, -1 = there is none that takes constant steps
fn fm_main(m: Ir, mut g: Cfg, r: int) -> int {
    if lp_latch_cond(m, g, r) < 0 { return 0 - 1 }
    let row = lp_row(m, g, lp_latch_left(m, g, r), false, 0)
    mut i = 0
    while i < g.w.v.rows.d[row + 1] {
        let u = g.w.v.rows.d[row + 3 + 2 * i]
        if lp_varies(g, m, r, u) {
            if g.w.v.rows.d[row + 2 + 2 * i] == 1 && lp_iv(m, g, r, u) == 1 { return u }
            return 0 - 1
        }
        i += 1
    }
    return 0 - 1
}

// v loses one use: the number of instructions of loop r that go away with it. What was counted down is in g.w.s
fn fm_drop(m: Ir, mut g: Cfg, r: int, v: int) -> int {
    g.w.x.uses.d[v] -= 1
    ints_push(g.w.s, v)
    if !lp_varies(g, m, r, v) { return 0 }
    if lp_is_phi(m, v) {
        // Only its own addition still needs it
        if g.w.x.uses.d[v] != 1 || lp_iv(m, g, r, v) != 1 { return 0 }
        let next = lp_phi_of(m, v, g.w.t.latch.d[r])
        return b2i(g.w.x.uses.d[next] == 1 && (m.ins.a[next] == v || m.ins.b[next] == v))
    }
    if g.w.x.uses.d[v] > 0 || (op_flags(m, v) & (OF_KEEP() + OF_READ() + OF_WRITE() + OF_TRAP() + OF_TERM())) != 0 { return 0 }
    // A shift is part of the addition that uses it
    mut n = b2i(m.ins.op[v] != O_SHL())
    let many = n_uses(m, v)
    mut i = 0
    while i < many {
        if use_at(m, v, i) >= 0 { n += fm_drop(m, g, r, use_at(m, v, i)) }
        i += 1
    }
    return n
}

// An index and a distance do not fit into one instruction, nor does a scale that is not the size
fn fm_extra(m: Ir, v: int) -> int {
    if m.ins.b[v] < 0 { return 0 }
    let scale = lp_mem_scale(m, v)
    return b2i(m.ins.x[v] != 0 || (scale != 0 && (1 << scale) != lp_mem_size(lp_mem_fmt(m, v))))
}

// What group `at` costs now, in instructions of a round
fn fm_price(m: Ir, mut g: Cfg, r: int, at: int) -> int {
    mut n = 0
    mut i = 0
    while i < g.w.x.mem.n {
        if g.w.x.mem.d[i + 1] == at {
            let v = g.w.x.mem.d[i]
            n += fm_extra(m, v) + fm_drop(m, g, r, m.ins.a[v])
            if m.ins.b[v] >= 0 { n += fm_drop(m, g, r, m.ins.b[v]) }
        }
        i += FA_ROW()
    }
    return n
}

fn fm_undo(mut g: Cfg, from: int) {
    while g.w.s.n > from { g.w.x.uses.d[ints_pop(g.w.s)] += 1 }
}

// The best form for group `at` when `main` counts the rounds by `step`
fn fm_best(g: Cfg, at: int, main: int, step: int) -> int {
    let by = g.w.x.grp.d[at + FM_STEP()]
    if main >= 0 && by != 0 && g.w.x.grp.d[at + FM_LOW()] == g.w.x.grp.d[at + FM_HIGH()] && by % step == 0 {
        let k = by / step
        if k == 1 || k == g.w.x.grp.d[at + FM_SIZE()] { return FW_INDEX() }
    }
    return FW_POINTER()
}

fn fm_cost(g: Cfg, at: int, way: int) -> int { return b2i(way == FW_POINTER() && g.w.x.grp.d[at + FM_STEP()] != 0) }

// Is every access of the group one instruction that needs nothing but the counter?
fn fm_is_good(m: Ir, g: Cfg, r: int, at: int, main: int) -> bool {
    mut i = 0
    while i < g.w.x.mem.n {
        if g.w.x.mem.d[i + 1] == at {
            let v = g.w.x.mem.d[i]
            if fm_extra(m, v) != 0 { return false }
            if m.ins.a[v] != main && lp_varies(g, m, r, m.ins.a[v]) { return false }
            if m.ins.b[v] >= 0 { if m.ins.b[v] != main && lp_varies(g, m, r, m.ins.b[v]) { return false } }
        }
        i += FA_ROW()
    }
    return true
}

// Chooses a form for every group: all of them together when that saves instructions, because they may
// share what they are computed from, otherwise one by one. Returns the group whose pointer ends the loop
// in place of the counter, -1 when there is none, -2 when nothing changes
fn fm_choose(mut m: Ir, mut g: Cfg, r: int, main: int, step: int) -> int {
    mut old = 0
    mut new = 0
    mut at = 0
    g.w.s.n = 0
    while at < g.w.x.grp.n {
        if !fm_is_good(m, g, r, at, main) {
            let way = fm_best(g, at, main, step)
            old += fm_price(m, g, r, at)
            new += fm_cost(g, at, way)
            g.w.x.grp.d[at + FM_WAY()] = way
        }
        at += FM_ROW()
    }
    if new <= old {
        let end = fm_end(m, g, r, main)
        if new < old || end >= 0 { return end }
    }
    fm_undo(g, 0)
    mut any = false
    at = 0
    while at < g.w.x.grp.n {
        let way = g.w.x.grp.d[at + FM_WAY()]
        if way != FW_STAY() {
            let from = g.w.s.n
            if fm_cost(g, at, way) < fm_price(m, g, r, at) {
                any = true
            } else {
                fm_undo(g, from)
                g.w.x.grp.d[at + FM_WAY()] = FW_STAY()
            }
        }
        at += FM_ROW()
    }
    if any { return fm_end(m, g, r, main) }
    return 0 - 2
}

// ---- the new forms -------------------------------------------------------------------------------
// New instructions at the end of a round, in front of the comparison that the last jump uses
fn fm_at_latch(mut g: Cfg, m: Ir, r: int) {
    let t = m.blk.last[g.w.t.latch.d[r]]
    let p = m.ins.pv[t]
    lp_at(g, t)
    if p >= 0 && m.ins.op[t] == O_BR() { if p == m.ins.a[t] && m.ins.op[p] == O_ICMP() { lp_at(g, p) } }
}

// A value that starts with `first` and grows by `step` each round
fn fm_moving(mut m: Ir, mut g: Cfg, r: int, first: int, step: int) -> int {
    let latch = g.w.t.latch.d[r]
    let p = lp_phi(m, g.w.t.head.d[r], T_I64())
    fm_at_latch(g, m, r)
    let next = lp_addi(m, g, p, step)
    lp_phi_add(m, p, g.w.t.pre.d[r], first)
    lp_phi_add(m, p, latch, next)
    return p
}

// Puts group `at` into its new form and returns what its accesses start from
fn fm_apply(mut m: Ir, mut g: Cfg, r: int, at: int, main: int, step: int) -> int {
    let way = g.w.x.grp.d[at + FM_WAY()]
    let by = g.w.x.grp.d[at + FM_STEP()]
    let low = g.w.x.grp.d[at + FM_LOW()]
    lp_at_end(g, m, g.w.t.pre.d[r])
    mut base = lp_row_mix(g, g.w.x.grp.d[at + FM_FIRST()], 1, lp_row_new(g, low), 1)
    mut index = 0 - 1
    mut scale = 0
    if way == FW_INDEX() {
        let start = lp_row(m, g, lp_phi_of(m, main, g.w.t.pre.d[r]), false, 0)
        base = lp_row_mix(g, base, 1, start, 0 - by / step)
        if base < 0 { return 0 - 1 }
        index = main
        while (1 << scale) < by / step { scale += 1 }
    }
    mut p = lp_make(m, g, base)
    if way == FW_POINTER() && by != 0 { p = fm_moving(m, g, r, p, by) }
    mut i = 0
    while i < g.w.x.mem.n {
        if g.w.x.mem.d[i + 1] == at {
            let v = g.w.x.mem.d[i]
            m.ins.a[v] = p
            m.ins.b[v] = index
            m.ins.x[v] = g.w.x.mem.d[i + 2] - low
            // The new address is there before the check that the old one stood behind
            m.ins.k[v] = (m.ins.k[v] & ~(MF_NT() + 240)) + (scale << 4)
        }
        i += FA_ROW()
    }
    lp_did(g, LD_POINTER())
    return p
}

// ---- counters ------------------------------------------------------------------------------------
// Two counters that take equal steps and start a constant distance apart are one
fn fm_equal(mut m: Ir, mut g: Cfg, r: int, main: int) -> bool {
    let h = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    mut any = false
    mut p = m.blk.first[h]
    while lp_is_phi(m, p) {
        // The counter of the test stays, or the first one
        let keep = if main >= 0 { main } else { p }
        if lp_iv(m, g, r, keep) == 1 {
            let step = g.w.v.step
            mut q = m.ins.nx[p]
            if main >= 0 { q = p }
            while lp_is_phi(m, q) {
                let after = m.ins.nx[q]
                mut same = false
                if q != keep && m.ins.fwd[q] == q { if lp_iv(m, g, r, q) == 1 { same = g.w.v.step == step && !lp_is_checked(m.ins.op[lp_phi_of(m, q, g.w.t.latch.d[r])]) } }
                if same { same = lp_row_apart(g, lp_row(m, g, lp_phi_of(m, q, pre), false, 0), lp_row(m, g, lp_phi_of(m, keep, pre), false, 0)) }
                if same {
                    let far = g.w.v.far
                    mut first = m.blk.first[h]
                    while lp_is_phi(m, first) { first = m.ins.nx[first] }
                    lp_at(g, first)
                    replace_with(m, q, lp_addi(m, g, keep, far))
                    any = true
                }
                q = after
            }
        }
        if main >= 0 { return any }
        p = m.ins.nx[p]
    }
    return any
}

// Can the pointer of group `at` not come back to an earlier place before the loop ends?
fn fm_goes_on(m: Ir, mut g: Cfg, r: int, at: int) -> bool {
    let by = g.w.x.grp.d[at + FM_STEP()]
    let size = if by < 0 { 0 - by } else { by }
    if size > (1 << 20) { return false }
    if g.w.v.most < (1 << 60) / size { return true }
    mut i = 0
    while i < g.w.x.mem.n {
        if g.w.x.mem.d[i + 1] == at { if lp_valid(m, g, r, g.w.x.mem.d[i]) { return true } }
        i += FA_ROW()
    }
    return false
}

// Does nothing but its own addition and the test need the counter?
fn fm_only_counts(m: Ir, g: Cfg, r: int, main: int) -> bool {
    let next = lp_phi_of(m, main, g.w.t.latch.d[r])
    let x = lp_latch_left(m, g, r)
    if m.ins.a[next] != main && m.ins.b[next] != main { return false }
    if x == next { return g.w.x.uses.d[main] == 1 && g.w.x.uses.d[next] == 2 }
    return x == main && g.w.x.uses.d[main] == 2 && g.w.x.uses.d[next] == 1
}

// The group whose pointer can end the loop, or -1. g.w.x.now.place is where the pointer stands then. The
// facts are asked before anything in the loop changes
fn fm_end(mut m: Ir, mut g: Cfg, r: int, main: int) -> int {
    if main < 0 { return 0 - 1 }
    mut end = 0 - 1
    mut at = 0
    while at < g.w.x.grp.n {
        let way = g.w.x.grp.d[at + FM_WAY()]
        if way == FW_INDEX() { return 0 - 1 }
        if way == FW_POINTER() && g.w.x.grp.d[at + FM_STEP()] != 0 && end < 0 { end = at }
        at += FM_ROW()
    }
    if end < 0 || !fm_only_counts(m, g, r, main) { return 0 - 1 }
    lp_at_end(g, m, g.w.t.pre.d[r])
    m.pos = m.ins.pos[m.blk.last[g.w.t.latch.d[r]]]
    if !lp_trip(m, g, r) { return 0 - 1 }
    // A number of rounds that is hard to find costs more than the counter
    if !g.w.v.exact || m.ins.op[g.w.v.trip] == O_SELECT() || !fm_goes_on(m, g, r, end) { return 0 - 1 }
    let by = g.w.x.grp.d[end + FM_STEP()]
    let first = lp_row_mix(g, g.w.x.grp.d[end + FM_FIRST()], 1, lp_row_new(g, g.w.x.grp.d[end + FM_LOW()] + by), 1)
    let last = lp_row_mix(g, first, 1, g.w.v.turns, by)
    if last < 0 { return 0 - 1 }
    g.w.x.now.place = lp_make(m, g, last)
    return end
}

// The loop goes on until pointer p has come to g.w.x.now.place
fn fm_test(mut m: Ir, mut g: Cfg, r: int, p: int) {
    let latch = g.w.t.latch.d[r]
    let t = m.blk.last[latch]
    let h = g.w.t.head.d[r]
    let out = if m.ins.b[t] == h { m.ins.c[t] } else { m.ins.b[t] }
    m.pos = m.ins.pos[t]
    lp_at(g, t)
    let more = lp_cmp(m, g, C_NE(), lp_phi_of(m, p, latch), g.w.x.now.place)
    m.ins.a[t] = more
    m.ins.b[t] = h
    m.ins.c[t] = out
}

// ---- one loop ------------------------------------------------------------------------------------
fn fm_loop(mut m: Ir, mut g: Cfg, f: int, r: int) -> bool {
    if g.w.t.pre.d[r] < 0 || g.w.t.latch.d[r] < 0 { return false }
    lp_facts_of(m, g, r)
    mut main = fm_main(m, g, r)
    mut any = fm_equal(m, g, r, main)
    if any {
        lp_settle(m, f)
        lp_sweep(m, g, f)
        lp_facts_of(m, g, r)
    }
    // A pointer of an outer loop would keep a register in the inner one
    if !lp_is_inner(g.w.t, r) { return any }
    mut step = 0
    if main >= 0 {
        lp_iv(m, g, r, main)
        step = g.w.v.step
        if step == 0 { main = 0 - 1 }
    }
    fm_collect(m, g, r)
    mut at = 0
    while at < g.w.x.grp.n && fm_is_good(m, g, r, at, main) { at += FM_ROW() }
    if at == g.w.x.grp.n || g.w.x.grp.n > 16 * FM_ROW() { return any }
    lp_count_uses(m, g)
    let end = fm_choose(m, g, r, main, step)
    if end < 0 - 1 { return any }
    at = 0
    while at < g.w.x.grp.n {
        if g.w.x.grp.d[at + FM_WAY()] != FW_STAY() {
            let p = fm_apply(m, g, r, at, main, step)
            if at == end { fm_test(m, g, r, p) }
        }
        at += FM_ROW()
    }
    return true
}

// All loops of the function; the table is that of the canonical form
fn fm_forms(mut m: Ir, mut g: Cfg, f: int) -> bool {
    mut any = false
    mut r = g.w.t.n - 1
    while r >= 0 {
        if fm_loop(m, g, f, r) {
            lp_sweep(m, g, f)
            any = true
        }
        r -= 1
    }
    return any
}
