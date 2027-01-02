// Passes over loops that leave scalar code: test at the end, code that does not change in front,
// checks in front, memory cells in registers, conditions that do not change outside, first rounds
// apart, short loops written out, loops without a result gone. docs/ir.md, compiler/loops.r

// ---- what an instruction does to its surroundings -----------------------------------------
fn EF_READS() -> int { return 1 }
fn EF_STORE() -> int { return 2 }       // writes the memory it names
fn EF_WRITES() -> int { return 4 }      // may write any memory
fn EF_BARRIER() -> int { return 8 }     // checks must not cross it

fn lp_effect(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if op == O_STORE() { return EF_STORE() }
    if op == O_LOAD() { return EF_READS() }
    if op == O_MCOPY() { return EF_READS() + EF_WRITES() }
    if op == O_MFILL() { return EF_WRITES() }
    if op == O_LOADN() { return EF_READS() }
    if op == O_STOREN() { return EF_WRITES() }
    if op >= O_ALOAD() && op <= O_FENCE() { return EF_READS() + EF_WRITES() + EF_BARRIER() }
    if op == O_CALL() || op == O_CALLP() || op == O_CALLX() {
        let k = m.ins.k[v]
        if (k & A_PURE()) != 0 { return 0 }
        if (k & A_READS()) != 0 { return EF_READS() }
        return EF_READS() + EF_WRITES() + EF_BARRIER()
    }
    if op == O_QCCLR() || op == O_CHKQC() || op == O_QCGET() || (op >= O_VSQADD() && op <= O_VSQXTUN()) { return EF_BARRIER() }
    return 0
}

fn lp_is_call(op: int) -> bool { return op == O_CALL() || op == O_CALLP() || op == O_CALLX() }
fn lp_is_checked(op: int) -> bool { return op >= O_SADDT() && op <= O_UMULT() }
fn lp_plain_op(op: int) -> int {
    if op == O_SADDT() || op == O_UADDT() { return O_ADD() }
    if op == O_SSUBT() || op == O_USUBT() { return O_SUB() }
    return O_MUL()
}

// All effects of the instructions of a loop together
fn lp_effects(m: Ir, g: Cfg, r: int) -> int {
    mut all = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if m.ins.op[v] != O_LOAD() || (m.ins.k[v] & MF_RO()) == 0 { all = bor(all, lp_effect(m, v)) }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return all
}

// Does the first round get to block b before it can leave the loop?
fn lp_sure(g: Cfg, m: Ir, r: int, b: int) -> bool {
    if !dominates(g, b, g.w.t.latch.d[r]) { return false }
    mut i = 0
    while i < g.w.t.count.d[r] {
        let x = lp_block(g.w.t, r, i)
        mut j = 0
        while j < n_succ(m, x) {
            if !lp_in(g.w.t, succ_at(m, x, j), r) && !dominates(g, b, x) { return false }
            j += 1
        }
        i += 1
    }
    return true
}

// ---- test at the end ---------------------------------------------------------------------------
fn lp_header_size(m: Ir, h: int) -> int {
    mut n = 0
    mut v = m.blk.first[h]
    while v >= 0 {
        if lp_is_call(m.ins.op[v]) { n += 6 } else if m.ins.op[v] != O_PHI() && m.ins.op[v] != O_CONST() { n += 1 }
        v = m.ins.nx[v]
    }
    return n
}

// while c { body } becomes if c { do body while c }: the header is copied into the block in front, the
// block behind it becomes the header and the old header the last block of a round.
// The test stands at the end of the round already, in a block that joins the ways through it, only an empty block behind it hides that
fn lp_unhide(mut m: Ir, g: Cfg, r: int, h: int, latch: int) -> bool {
    if h == latch || m.blk.first[latch] != m.blk.last[latch] || m.ins.op[m.blk.last[latch]] != O_JMP() || n_preds(g, latch) != 1 { return false }
    let b = pred_at(g, latch, 0)
    let t = m.blk.last[b]
    if b == h || m.ins.op[t] != O_BR() || m.ins.b[t] == m.ins.c[t] { return false }
    let other = if m.ins.b[t] == latch { m.ins.c[t] } else { m.ins.b[t] }
    if lp_in(g.w.t, other, r) { return false }
    if m.ins.b[t] == latch { m.ins.b[t] = h } else { m.ins.c[t] = h }
    lp_rename_pred(m, h, latch, b)
    return true
}

fn lp_rotate(mut m: Ir, mut g: Cfg, r: int) -> bool {
    let h = g.w.t.head.d[r]
    let latch = g.w.t.latch.d[r]
    let pre = g.w.t.pre.d[r]
    let end = m.blk.last[h]
    if lp_unhide(m, g, r, h, latch) { return true }
    if h == latch || m.ins.op[end] != O_BR() || n_succ(m, latch) != 1 { return false }
    let yes = m.ins.b[end]
    let no = m.ins.c[end]
    if lp_in(g.w.t, yes, r) == lp_in(g.w.t, no, r) { return false }
    let body = if lp_in(g.w.t, yes, r) { yes } else { no }
    let out = if body == yes { no } else { yes }
    if body == latch && m.blk.first[latch] == m.blk.last[latch] {
        // The test stands at the end of the round already, only an empty block hides it
        if body == yes { m.ins.b[end] = h } else { m.ins.c[end] = h }
        lp_rename_pred(m, h, latch, h)
        return true
    }
    if lp_header_size(m, h) > 24 { return false }
    if n_preds(g, body) != 1 {
        // Other ways into this block would need phis for them; a block of its own does not
        g.w.p.n = 0
        ints_push(g.w.p, h)
        lp_gather(m, body, g.w.p, false)
        return true
    }
    lp_did(g, LD_ROTATE())
    lp_close(m, g, r)
    lp_rotate_front(m, g, h, pre, yes, no)
    // g.w.a = values of the header, g.w.b = what they are in front of the loop
    lp_rotate_body(m, g, r, h, body)
    lp_rotate_header(m, g, h, latch, body, out, pre)
    m.blk.facts[body] = bor(m.blk.facts[body], m.blk.facts[h])
    m.blk.facts[h] = 0
    return true
}

fn lp_rotate_front(mut m: Ir, mut g: Cfg, h: int, pre: int, yes: int, no: int) {
    lp_copies(g, m)
    g.w.a.n = 0
    g.w.b.n = 0
    let end = m.blk.last[pre]
    mut v = m.blk.first[h]
    while v >= 0 {
        if lp_is_phi(m, v) {
            lp_is(g, v, lp_phi_of(m, v, pre))
        } else if !is_term(m, v) {
            let t = lp_twin(m, v)
            lp_map_uses(m, g, t)
            ins_link_before(m, t, end)
            lp_is(g, v, t)
        }
        if m.ins.ty[v] != T_NONE() {
            ints_push(g.w.a, v)
            ints_push(g.w.b, lp_got(g, v))
        }
        v = m.ins.nx[v]
    }
    let c = lp_got(g, m.ins.a[m.blk.last[h]])
    m.pos = m.ins.pos[m.blk.last[h]]
    lp_branch(m, pre, c, yes, no)
}

// The rest of the loop sees the values of the header through phis of the new header
fn lp_rotate_body(mut m: Ir, mut g: Cfg, r: int, h: int, body: int) {
    lp_copies(g, m)
    g.w.q.n = 0
    mut i = 0
    while i < g.w.a.n {
        let v = g.w.a.d[i]
        m.pos = m.ins.pos[v]
        let p = lp_phi(m, body, m.ins.ty[v])
        ints_push(g.w.q, p)
        lp_is(g, v, p)
        i += 1
    }
    i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        if b != h {
            mut v = m.blk.first[b]
            while v >= 0 {
                lp_map_uses(m, g, v)
                v = m.ins.nx[v]
            }
            // Phis behind other exits of the loop
            mut j = 0
            while j < n_succ(m, b) {
                let s = succ_at(m, b, j)
                if !lp_in(g.w.t, s, r) {
                    mut p = m.blk.first[s]
                    while lp_is_phi(m, p) {
                        let x = lp_phi_of(m, p, b)
                        if lp_known(g, x) { lp_phi_set(m, p, b, lp_got(g, x)) }
                        p = m.ins.nx[p]
                    }
                }
                j += 1
            }
        }
        i += 1
    }
}

fn lp_rotate_header(mut m: Ir, mut g: Cfg, h: int, latch: int, body: int, out: int, pre: int) {
    // What the phis of the header are at the end of a round, seen from the new header
    g.w.s.n = 0
    mut i = 0
    while i < g.w.a.n {
        let v = g.w.a.d[i]
        ints_push(g.w.s, if lp_is_phi(m, v) { lp_got(g, lp_phi_of(m, v, latch)) } else { v })
        i += 1
    }
    lp_copies(g, m)
    i = 0
    while i < g.w.a.n {
        lp_is(g, g.w.a.d[i], g.w.s.d[i])
        i += 1
    }
    mut v = m.blk.first[h]
    while v >= 0 {
        if !lp_is_phi(m, v) { lp_map_uses(m, g, v) }
        v = m.ins.nx[v]
    }
    i = 0
    while i < g.w.a.n {
        lp_phi_add(m, g.w.q.d[i], pre, g.w.b.d[i])
        lp_phi_add(m, g.w.q.d[i], h, g.w.s.d[i])
        i += 1
    }
    mut p = m.blk.first[out]
    while lp_is_phi(m, p) {
        let x = lp_phi_of(m, p, h)
        mut front = x
        i = 0
        while i < g.w.a.n {
            if g.w.a.d[i] == x { front = g.w.b.d[i] }
            i += 1
        }
        lp_phi_set(m, p, h, lp_got(g, x))
        lp_phi_add(m, p, pre, front)
        p = m.ins.nx[p]
    }
    i = 0
    while i < g.w.a.n {
        if lp_is_phi(m, g.w.a.d[i]) { ins_remove(m, g.w.a.d[i]) }
        i += 1
    }
}

// ---- code that does not change -----------------------------------------------------------------------
// May the load be done in front of the loop? g.w.a holds the stores of the loop
fn lp_load_moves(m: Ir, mut g: Cfg, r: int, v: int, effects: int) -> bool {
    if (m.ins.k[v] & MF_RO()) != 0 || lp_is_ro_const(m, v) { return true }
    if (effects & EF_WRITES()) != 0 { return false }
    mut i = 0
    while i < g.w.a.n {
        let s = g.w.a.d[i]
        if lp_row_varies(m, g, r, lp_address(m, g, s)) { if lp_may_meet(m, g, s, v) { if !lp_moves_away(m, g, r, s, v) { return false } } }
        else if lp_cells_meet(m, g, s, v) { return false }
        i += 1
    }
    return true
}

// Could the instruction be what keeps a load behind it inside its object? Any check can, and a call that may not
// come back
fn lp_is_guard(m: Ir, v: int) -> bool {
    if lp_is_call(m.ins.op[v]) { return (m.ins.k[v] & A_TOTAL()) == 0 }
    return (op_flags(m, v) & OF_TRAP()) != 0
}

fn lp_steady(g: Cfg, m: Ir, r: int, v: int) -> bool {
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        if lp_varies(g, m, r, use_at(m, v, i)) { return false }
        i += 1
    }
    return true
}

// Does loop r contain any call instruction (which clobbers 128-bit vector registers)?
fn lp_has_call(m: Ir, g: Cfg, r: int) -> bool {
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if lp_is_call(m.ins.op[v]) { return true }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return false
}

// The first trip sometimes bypasses an entire side block, e.g. a
// periodic reduction for all trips except zero. An extent on the other
// edge can then be reached before any check, even when the bypassed
// block contains a call that might fail. Require both operands to be
// loop invariant at the destination (lp_steady in the caller).
fn lp_first_extent(m: Ir, g: Cfg, r: int, b: int, e: int) -> bool {
    let h = g.w.t.head.d[r]
    let t = m.blk.last[h]
    if h == b || m.ins.op[t] != O_BR() || m.ins.c[t] != b { return false }
    mut test = m.ins.a[t]
    if m.ins.op[test] == O_AND() { test = m.ins.b[test] }
    if m.ins.op[test] != O_ICMP() || (m.ins.k[test] & 255) != C_NE() { return false }
    let p = m.ins.a[test]
    if !lp_is_phi(m, p) || m.ins.blk[p] != h || lp_phi_of(m, p, g.w.t.pre.d[r]) != m.ins.b[test] { return false }
    mut v = m.blk.first[h]
    while v != e {
        if v == t { v = m.blk.first[b] }
        else {
            if lp_is_guard(m, v) || lp_effect(m, v) != 0 || lp_is_call(m.ins.op[v]) { return false }
            v = m.ins.nx[v]
        }
    }
    return true
}

// Moves what gives the same result in every round to the block in front
fn lp_hoist(mut m: Ir, mut g: Cfg, r: int) -> bool {
    let effects = lp_effects(m, g, r)
    let has_call = lp_has_call(m, g, r)
    let to = m.blk.last[g.w.t.pre.d[r]]
    lp_copies(g, m)
    g.w.a.n = 0
    mut guarded = false
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if m.ins.op[v] == O_STORE() { ints_push(g.w.a, v) }
            v = m.ins.nx[v]
        }
        i += 1
    }
    mut any = false
    i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        let sure = lp_sure(g, m, r, b)
        mut clean = lp_clean_at(g, m, r, b, effects)
        mut v = m.blk.first[b]
        while v >= 0 {
            let q = m.ins.nx[v]
            let flags = op_flags(m, v)
            let op = m.ins.op[v]
            let effect = lp_effect(m, v)
            mut moves = false
            if op != O_PHI() && (flags & OF_TERM()) == 0 && op != O_PARAM() && lp_steady(g, m, r, v) {
                let checks = (flags & OF_TRAP()) != 0 && effect == 0
                if op == O_LOAD() {
                    // The place must be valid for certain, and nothing may write it
                    if (sure && !guarded) || (m.ins.k[v] & MF_NT()) != 0 || lp_valid(m, g, r, v) { moves = lp_load_moves(m, g, r, v, effects) }
                } else if op == O_EXTENT() {
                    // What it says holds from its place on
                    moves = sure && (!guarded || lp_first_extent(m, g, r, b, v))
                } else if lp_is_call(op) {
                    let total = (m.ins.k[v] & A_TOTAL()) != 0
                    moves = sure && (total || clean) && (effect == 0 || (effect == EF_READS() && (effects & (EF_STORE() + EF_WRITES())) == 0))
                } else if checks {
                    moves = sure && clean
                } else {
                    moves = (flags & (OF_KEEP() + OF_READ() + OF_WRITE())) == 0
                }
            }
            if moves && m.ins.ty[v] == T_V() && has_call { moves = false }
            if moves {
                // Where no round comes to it, nobody may have written the bytes
                if op == O_LOAD() && (!sure || guarded) { m.ins.k[v] = bor(m.ins.k[v], MF_ANY()) }
                ins_unlink(m, v)
                ins_link_before(m, v, to)
                if op != O_CONST() { lp_did(g, LD_HOIST()) }
                any = true
            } else {
                if (effect & EF_BARRIER()) != 0 { clean = false }
                if lp_is_guard(m, v) { guarded = true }
            }
            v = q
        }
        g.w.c.blk.d[b] = b2i(clean)
        g.w.c.bmark.d[b] = g.w.c.tick
        i += 1
    }
    return any
}

// Is there no barrier on any way from the start of the first round to the start of block b?
fn lp_clean_at(g: Cfg, m: Ir, r: int, b: int, effects: int) -> bool {
    if (effects & EF_BARRIER()) == 0 || b == g.w.t.head.d[r] { return true }
    if g.w.t.of.d[b] != r { return false }
    mut i = 0
    while i < n_preds(g, b) {
        let p = pred_at(g, b, i)
        if g.w.c.bmark.d[p] != g.w.c.tick { return false }
        if g.w.c.blk.d[p] == 0 { return false }
        i += 1
    }
    return true
}

// ---- checks and tests that are known ------------------------------------------------------------------
// 1 = condition c holds at the end of block b, 0 = it does not, -1 = not known
fn lp_decided(m: Ir, mut g: Cfg, b: int, c: int) -> int {
    if lp_is_const(m, c) { return b2i((m.ins.x[c] & 4294967295) != 0) }
    if m.ins.op[c] != O_ICMP() || (m.ins.k[c] >> 8) != T_I64() { return 0 - 1 }
    mut cc = m.ins.k[c] & 255
    let x = m.ins.a[c]
    let y = m.ins.b[c]
    if cc >= C_ULT() {
        lp_range(m, g, x, 0)
        lp_range(m, g, y, 0)
        if lp_lo(g, x) < 0 || lp_lo(g, y) < 0 { return 0 - 1 }
        cc = cc - 4
    }
    let up = lp_order(m, g, b, x, y)
    let down = lp_order(m, g, b, y, x)
    if cc == C_LT() {
        if up >= 1 { return 1 }
        if down >= 0 { return 0 }
    } else if cc == C_LE() {
        if up >= 0 { return 1 }
        if down >= 1 { return 0 }
    } else if cc == C_GT() {
        if down >= 1 { return 1 }
        if up >= 0 { return 0 }
    } else if cc == C_GE() {
        if down >= 0 { return 1 }
        if up >= 1 { return 0 }
    } else if up >= 1 || down >= 1 {
        return b2i(cc == C_NE())
    } else if up >= 0 && down >= 0 {
        return b2i(cc == C_EQ())
    }
    return 0 - 1
}

fn lp_index_holds(m: Ir, mut g: Cfg, b: int, i: int, n: int) -> bool {
    if lp_least(m, g, b, lp_row(m, g, i, true, 0)) < 0 { return false }
    return lp_order(m, g, b, i, n) >= 1
}

// Overflow checks that cannot fail become plain arithmetic, checks and branches that are decided
// disappear. Returns 1 when only instructions changed, 2 when a branch did
fn lp_ease_block(mut m: Ir, mut g: Cfg, b: int) -> int {
    mut done = 0
    g.w.v.skip = b
    mut v = m.blk.first[b]
    while v >= 0 {
        let q = m.ins.nx[v]
        let op = m.ins.op[v]
        if op == O_SADDT() || op == O_SSUBT() || op == O_SMULT() {
            if lp_fits(m, g, v) {
                m.ins.op[v] = lp_plain_op(op)
                m.ins.x[v] = 0
                lp_did(g, LD_EASE())
                done = max2(done, 1)
            }
        } else if op == O_CHKIDX() {
            if lp_index_holds(m, g, b, m.ins.a[v], m.ins.b[v]) {
                ins_remove(m, v)
                lp_did(g, LD_EASE())
                done = max2(done, 1)
            }
        } else if op == O_CHK() {
            if lp_decided(m, g, b, m.ins.a[v]) == 1 {
                ins_remove(m, v)
                lp_did(g, LD_EASE())
                done = max2(done, 1)
            }
        } else if op == O_BR() {
            let known = if lp_is_const(m, m.ins.a[v]) || m.ins.b[v] == m.ins.c[v] { 0 - 1 } else { lp_decided(m, g, b, m.ins.a[v]) }
            if known >= 0 {
                m.pos = m.ins.pos[v]
                let c = ins_free(m, O_CONST(), T_I32(), 0 - 1, 0 - 1, 0 - 1, known, 0)
                ins_link_before(m, c, v)
                m.ins.a[v] = c
                done = 2
            }
        }
        v = q
    }
    g.w.v.skip = 0 - 1
    lp_sync(g, m)
    return done
}

// ---- checks in front of the loop -------------------------------------------------------------------------
// 0 = the value changes in some other way, 1 = it does not change, 2 = it is linear in the number of
// the round and exact, so between its first and its last value nothing is larger or smaller
fn lp_linear(m: Ir, mut g: Cfg, r: int, v: int, deep: int) -> int {
    if !lp_varies(g, m, r, v) { return 1 }
    if m.ins.ty[v] != T_I64() || deep > 10 { return 0 }
    let op = m.ins.op[v]
    if op == O_PHI() { return lp_linear_counter(m, g, r, v) }
    let checked = op == O_SADDT() || op == O_SSUBT() || op == O_SMULT()
    if op == O_ADD() || op == O_SUB() || op == O_MUL() || op == O_SHL() || checked {
        let x = lp_linear(m, g, r, m.ins.a[v], deep + 1)
        if x == 0 { return 0 }
        let y = lp_linear(m, g, r, m.ins.b[v], deep + 1)
        if y == 0 { return 0 }
        if (op == O_MUL() || op == O_SMULT() || op == O_SHL()) && x + y > 3 { return 0 }
        if op == O_SHL() && y == 2 { return 0 }
        if !checked { if !lp_fits(m, g, v) { return 0 } }
        return 2
    }
    return 0
}

// A counter is exact when its range is known (the test of the loop limits it) or when its own
// addition is checked and it starts on the right side of zero (see lp_end)
fn lp_linear_counter(m: Ir, mut g: Cfg, r: int, v: int) -> int {
    let kind = lp_iv(m, g, r, v)
    if kind != 1 { return 0 }
    let s = g.w.v.step
    lp_range(m, g, v, 0)
    if lp_lo(g, v) != LP_MIN() && lp_hi(g, v) != LP_MAX() { return 2 }
    // A range on the side it moves to is only known when the next value does not run over that end (lp_range_iv)
    if s > 0 && lp_hi(g, v) != LP_MAX() || s < 0 && lp_lo(g, v) != LP_MIN() { return 2 }
    let next = lp_phi_of(m, v, g.w.t.latch.d[r])
    if m.ins.op[next] != O_SADDT() && m.ins.op[next] != O_SSUBT() { return 0 }
    let start = lp_phi_of(m, v, g.w.t.pre.d[r])
    lp_range(m, g, start, 0)
    if s >= 0 && lp_lo(g, start) >= 0 { return 2 }
    if s <= 0 && lp_hi(g, start) <= 0 { return 2 }
    return 0
}

// The value of v in the first or the last round, worked out in front of the loop with all checks on
// the way. g.w.h remembers (value, last, result).
fn lp_end(mut m: Ir, mut g: Cfg, r: int, v: int, last: bool) -> int {
    if !lp_varies(g, m, r, v) { return v }
    mut i = 0
    while i < g.w.h.n {
        if g.w.h.d[i] == v && g.w.h.d[i + 1] == b2i(last) { return g.w.h.d[i + 2] }
        i += 3
    }
    m.pos = m.ins.pos[v]
    let op = m.ins.op[v]
    mut to = 0 - 1
    if op == O_PHI() {
        let start = lp_phi_of(m, v, g.w.t.pre.d[r])
        to = if last { lp_end_counter(m, g, r, v, start) } else { start }
    } else {
        let a = lp_end(m, g, r, m.ins.a[v], last)
        let b = lp_end(m, g, r, m.ins.b[v], last)
        to = lp_checked(m, g, op, a, b, m.ins.x[v])
    }
    lp_sync(g, m)
    ints_push(g.w.h, v)
    ints_push(g.w.h, b2i(last))
    ints_push(g.w.h, to)
    return to
}

fn lp_end_counter(mut m: Ir, mut g: Cfg, r: int, v: int, start: int) -> int {
    lp_iv(m, g, r, v)
    let s = g.w.v.step
    lp_range(m, g, v, 0)
    if lp_lo(g, v) != LP_MIN() && lp_hi(g, v) != LP_MAX() {
        let at = lp_row_mix(g, lp_row(m, g, start, true, 0), 1, g.w.v.turns, s)
        if at >= 0 { return lp_make_exact(m, g, at, g.w.t.pre.d[r]) }
        let turns = lp_make(m, g, g.w.v.turns)
        return lp_add(m, g, start, lp_muli(m, g, turns, s))
    }
    let site = m.ins.x[lp_phi_of(m, v, g.w.t.latch.d[r])]
    let turns = lp_make(m, g, g.w.v.turns)
    lp_sync(g, m)
    let way = lp_checked(m, g, O_SMULT(), turns, lp_int(m, g, T_I64(), s), site)
    lp_sync(g, m)
    return lp_checked(m, g, O_SADDT(), start, way, site)
}

// An operation in front of the loop; its check stays only when it can fail
fn lp_checked(mut m: Ir, mut g: Cfg, op: int, a: int, b: int, site: int) -> int {
    if !lp_is_checked(op) { return lp_bin(m, g, op, T_I64(), a, b) }
    let v = ins_free(m, op, T_I64(), a, b, 0 - 1, site, 0)
    lp_sync(g, m)
    if lp_fits(m, g, v) {
        m.ins.op[v] = 0
        return lp_bin(m, g, lp_plain_op(op), T_I64(), a, b)
    }
    if lp_const_is(m, b, 0) && op != O_SMULT() { return a }
    if lp_const_is(m, a, 0) && op == O_SADDT() { return b }
    if lp_const_is(m, b, 1) && op == O_SMULT() { return a }
    ins_link_before(m, v, g.w.at)
    return v
}

// 0 <= i < n in front of the loop, unless it is known
fn lp_front_index(mut m: Ir, mut g: Cfg, r: int, i: int, n: int, site: int) {
    lp_sync(g, m)
    if lp_index_holds(m, g, g.w.t.pre.d[r], i, n) { return }
    ins_link_before(m, ins_free(m, O_CHKIDX(), T_NONE(), i, n, 0 - 1, site, 0), g.w.at)
}

fn lp_front_check(mut m: Ir, mut g: Cfg, r: int, v: int) -> bool {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    if op == O_CHKIDX() {
        let n = m.ins.b[v]
        if lp_varies(g, m, r, n) || lp_linear(m, g, r, a, 0) == 0 { return false }
        let first = lp_end(m, g, r, a, false)
        let last = lp_end(m, g, r, a, true)
        m.pos = m.ins.pos[v]
        lp_front_ends(m, g, r, first, last, n, m.ins.x[v])
        ins_remove(m, v)
        return true
    }
    if op == O_CHK() {
        if m.ins.op[a] != O_ICMP() || (m.ins.k[a] >> 8) != T_I64() { return false }
        let cc = m.ins.k[a] & 255
        if cc == C_ULT() || cc == C_ULE() {
            if lp_varies(g, m, r, m.ins.b[a]) { return false }
            lp_range(m, g, m.ins.b[a], 0)
            if lp_lo(g, m.ins.b[a]) < 0 { return false }
        } else if cc < C_LT() || cc > C_GE() { return false }
        let x = lp_linear(m, g, r, m.ins.a[a], 0)
        let y = lp_linear(m, g, r, m.ins.b[a], 0)
        // Two linear sides whose order is right in the first and in the last round are in order in all others
        if x == 0 || y == 0 { return false }
        mut i = 0
        while i < 2 {
            let p = lp_end(m, g, r, m.ins.a[a], i == 1)
            let q = lp_end(m, g, r, m.ins.b[a], i == 1)
            m.pos = m.ins.pos[v]
            let c = lp_cmp(m, g, cc, p, q)
            lp_sync(g, m)
            if lp_decided(m, g, g.w.t.pre.d[r], c) != 1 { ins_link_before(m, ins_free(m, O_CHK(), T_NONE(), c, 0 - 1, 0 - 1, m.ins.x[v], 0), g.w.at) }
            i += 1
        }
        ins_remove(m, v)
        return true
    }
    if lp_linear(m, g, r, v, 0) == 0 { return false }
    lp_end(m, g, r, v, false)
    lp_end(m, g, r, v, true)
    // It stays checked until all checks are done: that is how the others know it is exact
    ints_push(g.w.s, v)
    return true
}

// The index runs from first to last. When one end is known to be the smaller one, one side is enough for each
fn lp_front_ends(mut m: Ir, mut g: Cfg, r: int, first: int, last: int, n: int, site: int) {
    lp_sync(g, m)
    let pre = g.w.t.pre.d[r]
    let rises = lp_order(m, g, pre, first, last) >= 0
    let falls = lp_order(m, g, pre, last, first) >= 0
    let low = if rises { first } else { last }
    let high = if rises { last } else { first }
    if (rises || falls) && lp_least(m, g, pre, lp_row(m, g, low, true, 0)) >= 0 {
        lp_front_index(m, g, r, high, n, site)
        return
    }
    lp_front_index(m, g, r, first, n, site)
    if first != last { lp_front_index(m, g, r, last, n, site) }
}

// Checks that every round reaches move in front of the loop, where the first and the last value stand
// for all others. Nothing that could be seen from outside may happen before them.
fn lp_checks(mut m: Ir, mut g: Cfg, r: int) -> bool {
    if !lp_one_exit(g, m, r) || (lp_effects(m, g, r) & EF_BARRIER()) != 0 { return false }
    if !lp_inner_ends(m, g, r) { return false }
    // Only loops with something to move are counted: counting leaves code behind
    g.w.q.n = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        if g.w.t.of.d[b] == r && dominates(g, b, g.w.t.latch.d[r]) {
            mut v = m.blk.first[b]
            while v >= 0 {
                let op = m.ins.op[v]
                if op == O_CHKIDX() || op == O_CHK() || op == O_SADDT() || op == O_SSUBT() || op == O_SMULT() { ints_push(g.w.q, v) }
                v = m.ins.nx[v]
            }
        }
        i += 1
    }
    if g.w.q.n == 0 { return false }
    lp_at_end(g, m, g.w.t.pre.d[r])
    m.pos = m.ins.pos[m.blk.last[g.w.t.latch.d[r]]]
    if !lp_trip(m, g, r) { return false }
    if !g.w.v.exact { return false }
    g.w.h.n = 0
    g.w.s.n = 0
    mut any = false
    i = 0
    while i < g.w.q.n {
        if lp_front_check(m, g, r, g.w.q.d[i]) {
            lp_did(g, LD_CHECK())
            any = true
        }
        i += 1
    }
    i = 0
    while i < g.w.s.n {
        let v = g.w.s.d[i]
        m.ins.op[v] = lp_plain_op(m.ins.op[v])
        m.ins.x[v] = 0
        i += 1
    }
    return any
}

// Do the loops inside come to an end by counting?
fn lp_inner_ends(m: Ir, mut g: Cfg, r: int) -> bool {
    mut i = r + 1
    while i < g.w.t.n {
        if lp_in(g.w.t, g.w.t.head.d[i], r) { if !lp_ends(m, g, i) { return false } }
        i += 1
    }
    return true
}

fn lp_ends(m: Ir, mut g: Cfg, r: int) -> bool {
    let cc = lp_latch_cond(m, g, r)
    if cc < C_NE() || cc > C_GE() { return false }
    let x = lp_latch_left(m, g, r)
    if lp_row_step(m, g, r, lp_row(m, g, x, false, 0)) == 0 { return false }
    let s = g.w.v.step
    if cc == C_NE() { return s == 1 || s == 0 - 1 }
    if cc == C_LT() || cc == C_LE() { return s > 0 }
    return s < 0
}

// ---- memory cells in registers ---------------------------------------------------------------------------
// The value of format f that a load of the cell gives, made from the i64 or float v stored before
fn lp_reload(mut m: Ir, g: Cfg, v: int, f: int, ty: int) -> int {
    if f >= M_I64() { return v }
    mut x = v
    if f == M_U8() { x = lp_un(m, g, O_ZEXT8(), T_I64(), v) }
    if f == M_I8() { x = lp_un(m, g, O_SEXT8(), T_I64(), v) }
    if f == M_U16() { x = lp_un(m, g, O_ZEXT16(), T_I64(), v) }
    if f == M_I16() { x = lp_un(m, g, O_SEXT16(), T_I64(), v) }
    if f == M_U32() || f == M_I32() {
        let half = lp_un(m, g, O_TRUNC(), T_I32(), v)
        if ty == T_I32() { return half }
        return lp_un(m, g, if f == M_U32() { O_ZEXT() } else { O_SEXT() }, T_I64(), half)
    }
    if ty == T_I32() { return lp_un(m, g, O_TRUNC(), T_I32(), x) }
    return x
}

// Marks in g.w.s the accesses of the loop to the cell of store s; false when something else may touch it
fn lp_cell(m: Ir, mut g: Cfg, r: int, s: int) -> bool {
    let f = lp_mem_fmt(m, s)
    if f == M_F16() || f == M_BF16() { return false }
    let at = lp_address(m, g, s)
    if lp_row_varies(m, g, r, at) || lp_varies(g, m, r, m.ins.a[s]) || lp_varies(g, m, r, m.ins.b[s]) { return false }
    g.w.s.n = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if lp_is_access(m, v) {
                let x = lp_address(m, g, v)
                mut same = false
                if x >= 0 { if lp_row_apart(g, x, at) { same = g.w.v.far == 0 && lp_mem_size(lp_mem_fmt(m, v)) == lp_mem_size(f) && (lp_mem_fmt(m, v) >= M_F32()) == (f >= M_F32()) } }
                if same {
                    let fv = lp_mem_fmt(m, v)
                    // A load of a half float converts: what was stored is not its value
                    if (f >= M_F32() && fv != f) || fv == M_F16() || fv == M_BF16() { return false }
                    ints_push(g.w.s, v)
                } else if lp_row_varies(m, g, r, x) {
                    if lp_may_meet(m, g, s, v) { if !lp_moves_away(m, g, r, v, s) { return false } }
                } else if lp_cells_meet(m, g, s, v) {
                    return false
                }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return true
}

// The cell is read in front of the loop and written behind it. That is nothing new when the loop writes it for
// certain and no check stands in front of the first access, or when the memory belongs to this function alone
fn lp_cell_open(m: Ir, mut g: Cfg, r: int, s: int) -> bool {
    let at = lp_address(m, g, s)
    if lp_root(m, g, s) == RT_SLOT() && g.w.v.rows.d[at + 1] == 1 {
        let off = g.w.v.rows.d[at]
        if off >= 0 && off + lp_mem_size(lp_mem_fmt(m, s)) <= m.ins.x[g.w.v.rows.d[at + 3]] { return true }
    }
    mut written = false
    mut valid = false
    mut i = 0
    while i < g.w.s.n && !(written && valid) {
        let v = g.w.s.d[i]
        if m.ins.op[v] == O_STORE() { if lp_sure(g, m, r, m.ins.blk[v]) { written = true } }
        if (m.ins.k[v] & MF_NT()) != 0 || lp_valid(m, g, r, v) { valid = true }
        i += 1
    }
    return written && (valid || lp_cell_first(m, g, r))
}

// Does the first round get to one of the accesses in g.w.s before it meets a check?
fn lp_cell_first(m: Ir, g: Cfg, r: int) -> bool {
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        mut v = m.blk.first[b]
        while v >= 0 {
            if lp_has(g.w.s, v) { if lp_sure(g, m, r, b) { return true } }
            if lp_is_guard(m, v) { return false }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return false
}

fn lp_promote(mut m: Ir, mut g: Cfg, r: int) -> bool {
    let effects = lp_effects(m, g, r)
    if (effects & EF_STORE()) == 0 || (effects & EF_WRITES()) != 0 { return false }
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if m.ins.op[v] == O_STORE() && !lp_calls_read(m, g, r) {
                if lp_cell(m, g, r, v) {
                    if lp_cell_open(m, g, r, v) {
                        lp_did(g, LD_CELL())
                        lp_promote_cell(m, g, r, v)
                        return true
                    }
                }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return false
}

fn lp_calls_read(m: Ir, g: Cfg, r: int) -> bool {
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if lp_is_call(m.ins.op[v]) || m.ins.op[v] == O_LOADN() { if lp_effect(m, v) != 0 { return true } }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return false
}

// The cell becomes a value of the loop: read once in front, written once behind every exit
fn lp_promote_cell(mut m: Ir, mut g: Cfg, r: int, s: int) {
    let f = lp_mem_fmt(m, s)
    let ty = if f <= M_I64() { T_I64() } else if f == M_F32() { T_F32() } else if f == M_F64() { T_F64() } else { T_V() }
    let pre = g.w.t.pre.d[r]
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[s]
    let init = lp_put(m, g, ins_free(m, O_LOAD(), ty, m.ins.a[s], m.ins.b[s], 0 - 1, m.ins.x[s], m.ins.k[s]))
    lp_exits(g, m, r, g.w.e)
    lp_copies(g, m)
    g.w.q.n = 0
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        mut now = 0 - 1
        if b != g.w.t.head.d[r] && n_preds(g, b) == 1 {
            now = g.w.c.blk.d[pred_at(g, b, 0)]
        } else {
            now = lp_phi(m, b, ty)
            ints_push(g.w.q, now)
        }
        mut v = m.blk.first[b]
        while v >= 0 {
            let q = m.ins.nx[v]
            if lp_has(g.w.s, v) {
                lp_at(g, v)
                m.pos = m.ins.pos[v]
                if m.ins.op[v] == O_STORE() {
                    now = m.ins.c[v]
                    if m.ins.ty[now] == T_I32() { now = lp_un(m, g, O_SEXT(), T_I64(), now) }
                } else {
                    replace_with(m, v, lp_reload(m, g, now, lp_mem_fmt(m, v), m.ins.ty[v]))
                }
                ins_unlink(m, v)
            }
            v = q
        }
        g.w.c.blk.d[b] = now
        g.w.c.bmark.d[b] = g.w.c.tick
        i += 1
    }
    i = 0
    while i < g.w.q.n {
        let p = g.w.q.d[i]
        let b = m.ins.blk[p]
        mut k = 0
        while k < n_preds(g, b) {
            let from = pred_at(g, b, k)
            lp_phi_add(m, p, from, if from == pre { init } else { g.w.c.blk.d[from] })
            k += 1
        }
        i += 1
    }
    lp_store_behind(m, g, s, ty)
    lp_sync(g, m)
}

fn lp_store_behind(mut m: Ir, mut g: Cfg, s: int, ty: int) {
    mut i = 0
    while i < g.w.e.n {
        let e = g.w.e.d[i]
        m.pos = m.ins.pos[s]
        let p = lp_phi(m, e, ty)
        mut k = 0
        while k < n_preds(g, e) {
            let from = pred_at(g, e, k)
            lp_phi_add(m, p, from, g.w.c.blk.d[from])
            k += 1
        }
        mut at = p
        while lp_is_phi(m, at) { at = m.ins.nx[at] }
        ins_link_before(m, ins_free(m, O_STORE(), T_NONE(), m.ins.a[s], m.ins.b[s], p, m.ins.x[s], m.ins.k[s]), at)
        i += 1
    }
}

// ---- conditions that do not change ---------------------------------------------------------------------------
fn lp_block_size(m: Ir, b: int) -> int {
    mut n = 0
    mut v = m.blk.first[b]
    while v >= 0 {
        if m.ins.op[v] != O_PHI() && m.ins.op[v] != O_CONST() { n += 1 }
        v = m.ins.nx[v]
    }
    return n
}

// Size of the loop when block b goes on to block `to` only
fn lp_size_when(mut g: Cfg, m: Ir, r: int, b: int, to: int) -> int {
    lp_copies(g, m)
    let h = g.w.t.head.d[r]
    g.stack.n = 0
    ints_push(g.stack, h)
    g.w.c.bmark.d[h] = g.w.c.tick
    mut n = 0
    while g.stack.n > 0 {
        let x = ints_pop(g.stack)
        n += lp_block_size(m, x)
        mut j = 0
        while j < n_succ(m, x) {
            let s = succ_at(m, x, j)
            if lp_in(g.w.t, s, r) && g.w.c.bmark.d[s] != g.w.c.tick && (x != b || s == to) {
                g.w.c.bmark.d[s] = g.w.c.tick
                ints_push(g.stack, s)
            }
            j += 1
        }
    }
    return n
}

// Block b goes to one of its two targets from now on
fn lp_settle_branch(mut m: Ir, b: int, to: int, not_to: int) {
    lp_cut_edge(m, not_to, b)
    m.pos = m.ins.pos[m.blk.last[b]]
    ins_remove(m, m.blk.last[b])
    lp_jmp(m, b, to)
}

// if c inside a loop where c is always the same: two loops behind one test
fn lp_unswitch(mut m: Ir, mut g: Cfg, r: int) -> bool {
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        let t = m.blk.last[b]
        if m.ins.op[t] == O_BR() && g.w.t.of.d[b] == r && m.ins.b[t] != m.ins.c[t] {
            if !lp_varies(g, m, r, m.ins.a[t]) && !lp_is_const(m, m.ins.a[t]) {
                let yes = m.ins.b[t]
                let no = m.ins.c[t]
                let small = min2(lp_size_when(g, m, r, b, yes), lp_size_when(g, m, r, b, no))
                // A fixed choice in front of an inner loop can unlock more
                // invariant loads and avoid repeating a search strategy test.
                let nested = !lp_is_inner(g.w.t, r) && m.ops.flags[O_NO_RECORDS()] == 0
                let alloc = m.blk.first[no]
                let local = m.ins.op[alloc] == O_CALLX() && name_is(m.names, m.ins.x[alloc], "rt_region_more")
                let limit = if nested && local { 192 } else if nested { 96 } else { 60 }
                if small <= limit && g.w.grown + small <= 600 {
                    g.w.grown += small
                    lp_did(g, LD_UNSWITCH())
                    lp_split_on(m, g, r, b, yes, no)
                    return true
                }
            }
        }
        i += 1
    }
    return false
}

fn lp_split_on(mut m: Ir, mut g: Cfg, r: int, b: int, yes: int, no: int) {
    lp_close(m, g, r)
    let c = m.ins.a[m.blk.last[b]]
    let h = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    lp_clone(m, g, r)
    let h2 = lp_got_block(g, h)
    let one = lp_block_before(m, h)
    lp_jmp(m, one, h)
    lp_rename_pred(m, h, pre, one)
    let two = lp_block_last(m)
    lp_jmp(m, two, h2)
    lp_rename_pred(m, h2, pre, two)
    m.pos = m.ins.pos[m.blk.last[b]]
    lp_branch(m, pre, c, one, two)
    lp_settle_branch(m, b, yes, no)
    lp_settle_branch(m, lp_got_block(g, b), lp_got_block(g, no), lp_got_block(g, yes))
}

// ---- rounds of their own -----------------------------------------------------------------------------------------
// One round in front of the loop: a copy whose last block goes on into the loop. With `sure` a second
// round is known to follow. The table stays valid for the loop itself; its preheader is the
// last block of the copy when `sure`, otherwise the canonical form is lost.
fn lp_peel(mut m: Ir, mut g: Cfg, r: int, sure: bool) {
    let h = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    let latch = g.w.t.latch.d[r]
    let old = m.blk.n
    lp_clone(m, g, r)
    let h2 = lp_got_block(g, h)
    let latch2 = lp_got_block(g, latch)
    // The copy stands in front of the loop, so that the order of blocks is the order of running
    mut b = old
    while b < m.blk.n {
        blk_unlink(m, b)
        blk_place_after(m, b, m.blk.pv[h])
        g.w.t.of.d[b] = g.w.t.up.d[r]
        b += 1
    }
    lp_turn(m, pre, h, h2)
    lp_turn(m, latch2, h2, h)
    mut v = m.blk.first[h]
    while lp_is_phi(m, v) {
        let next = lp_got(g, lp_phi_of(m, v, latch))
        lp_phi_set(m, v, pre, next)
        v = m.ins.nx[v]
    }
    lp_rename_pred(m, h, pre, latch2)
    // Phis of the copy keep the pair of the way in only
    lp_cut_back(m, h2, latch2)
    if sure {
        let t = m.blk.last[latch2]
        if m.ins.op[t] == O_BR() { lp_settle_branch(m, latch2, h, if m.ins.b[t] == h { m.ins.c[t] } else { m.ins.b[t] }) }
        g.w.t.pre.d[r] = latch2
    }
}

fn lp_cut_back(mut m: Ir, b: int, from: int) {
    mut v = m.blk.first[b]
    while lp_is_phi(m, v) {
        mut i = 0
        while i < m.ins.b[v] {
            if lp_phi_from(m, v, i) == from { lp_phi_cut(m, v, i) } else { i += 1 }
        }
        v = m.ins.nx[v]
    }
}

// The number of rounds when it is a small constant and known to be exact, else -1
fn lp_rounds(m: Ir, mut g: Cfg, r: int) -> int {
    let cc = lp_latch_cond(m, g, r)
    if cc < 0 { return 0 - 1 }
    let x = lp_latch_left(m, g, r)
    let bound = lp_latch_right(m, g, r)
    if !lp_is_const(m, bound) { return 0 - 1 }
    let row = lp_row(m, g, x, false, 0)
    if lp_row_step(m, g, r, row) == 0 { return 0 - 1 }
    let s = g.w.v.step
    if s == 0 || g.w.v.rows.d[row + 1] != 1 || g.w.v.rows.d[row + 2] != 1 { return 0 - 1 }
    let start = lp_phi_of(m, g.w.v.rows.d[row + 3], g.w.t.pre.d[r])
    if !lp_is_const(m, start) { return 0 - 1 }
    mut at = m.ins.x[start] + g.w.v.rows.d[row]
    mut n = 1
    while n <= 64 && lp_holds(cc, at, m.ins.x[bound]) {
        if lp_add_wraps(at, s) { return 0 - 1 }
        at += s
        n += 1
    }
    if n > 64 { return 0 - 1 }
    return n
}

// A few rounds around one other loop, whose rounds are counted by numbers and by the counter of this one, for j in i + 1..5: both are written out
// when all rounds together are few. The pairs of a handful of bodies are the common case
fn lp_nest_fits(mut m: Ir, mut g: Cfg, r: int, n: int) -> bool {
    if n > 8 || g.w.t.up.d[r] < 0 { return false }
    mut inner = 0 - 1
    for i in irange(r + 1, g.w.t.n) {
        if g.w.t.up.d[i] == r {
            if inner >= 0 { return false }
            inner = i
        }
    }
    if inner < 0 { return false }
    if !lp_is_inner(g.w.t, inner) { return false }
    let whole = lp_size(g, m, r)
    let size = lp_size(g, m, inner)
    if whole > 120 { return false }
    // The counter of this loop
    let row = lp_row(m, g, lp_latch_left(m, g, r), false, 0)
    let p = g.w.v.rows.d[row + 3]
    lp_row_step(m, g, r, row)
    let step = g.w.v.step
    let first = m.ins.x[lp_phi_of(m, p, g.w.t.pre.d[r])]
    let all = lp_nest_rounds(m, g, inner, p, first, step, n)
    if all < 0 || all * size + n * (whole - size) > 640 { return false }
    m.blk.facts[g.w.t.head.d[inner]] = bor(m.blk.facts[g.w.t.head.d[inner]], LF_WHOLE())
    return true
}

// How often loop r runs while p goes from first in n steps, -1 = nobody knows
fn lp_nest_rounds(m: Ir, mut g: Cfg, r: int, p: int, first: int, step: int, n: int) -> int {
    let cc = lp_latch_cond(m, g, r)
    if cc < 0 { return 0 - 1 }
    let bound = lp_latch_right(m, g, r)
    if !lp_is_const(m, bound) { return 0 - 1 }
    let row = lp_row(m, g, lp_latch_left(m, g, r), false, 0)
    if lp_row_step(m, g, r, row) == 0 { return 0 - 1 }
    let s = g.w.v.step
    if s == 0 || g.w.v.rows.d[row + 1] != 1 || g.w.v.rows.d[row + 2] != 1 { return 0 - 1 }
    let off = g.w.v.rows.d[row]
    let start = lp_row(m, g, lp_phi_of(m, g.w.v.rows.d[row + 3], g.w.t.pre.d[r]), false, 0)
    let k = g.w.v.rows.d[start + 1]
    if k > 1 { return 0 - 1 }
    if k == 1 { if g.w.v.rows.d[start + 3] != p || g.w.v.rows.d[start + 2] != 1 { return 0 - 1 } }
    let base = g.w.v.rows.d[start]
    if base > 1 << 20 || base < 0 - (1 << 20) || off > 1 << 20 || off < 0 - (1 << 20) || s > 1 << 20 || s < 0 - (1 << 20) || first > 1 << 20 || first < 0 - (1 << 20) || step > 1 << 20 || step < 0 - (1 << 20) { return 0 - 1 }
    mut all = 0
    for i in irange(0, n) {
        mut at = base + off + (if k == 1 { first + i * step } else { 0 })
        mut more = 1
        while more <= 16 && lp_holds(cc, at, m.ins.x[bound]) { at += s ; more += 1 }
        if more > 16 { return 0 - 1 }
        all += more
    }
    return all
}

// Instructions of a round that stay when the loop is written out: what only depends on counters becomes a constant then
fn lp_size_left(mut g: Cfg, m: Ir, r: int) -> int {
    lp_copies(g, m)
    let tick = g.w.c.tick
    let pre = g.w.t.pre.d[r]
    let latch = g.w.t.latch.d[r]
    mut p = m.blk.first[g.w.t.head.d[r]]
    while m.ins.op[p] == O_PHI() {
        if lp_is_const(m, lp_phi_of(m, p, pre)) {
            let next = lp_phi_of(m, p, latch)
            if (m.ins.op[next] == O_ADD() || m.ins.op[next] == O_SUB()) && m.ins.a[next] == p { if lp_is_const(m, m.ins.b[next]) { g.w.c.mark.d[p] = tick } }
        }
        p = m.ins.nx[p]
    }
    mut n = 0
    for i in irange(0, g.w.t.count.d[r]) {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            let op = m.ins.op[v]
            if op != O_PHI() && op != O_CONST() {
                let k = n_uses(m, v)
                mut known = !lp_is_call(op) && op != O_LOAD() && op != O_STORE()
                for j in irange(0, k) {
                    let u = use_at(m, v, j)
                    if u >= 0 { if !lp_is_const(m, u) && g.w.c.mark.d[u] != tick { known = false } }
                }
                if known { g.w.c.mark.d[v] = tick } else { n += 1 }
            }
            v = m.ins.nx[v]
        }
    }
    return n
}

// A loop with a small constant number of rounds is written out
fn lp_write_out(mut m: Ir, mut g: Cfg, r: int, limit: int) -> bool {
    let n = lp_rounds(m, g, r)
    if n < 1 { return false }
    if lp_is_inner(g.w.t, r) {
        let whole = lp_size(g, m, r)
        if n * whole > limit { if whole > limit || n * lp_size_left(g, m, r) > limit { return false } }
    } else if !lp_nest_fits(m, g, r, n) { return false }
    lp_did(g, LD_WRITE_OUT())
    lp_close(m, g, r)
    mut i = 1
    while i < n {
        lp_peel(m, g, r, true)
        i += 1
    }
    let latch = g.w.t.latch.d[r]
    let t = m.blk.last[latch]
    let h = g.w.t.head.d[r]
    lp_settle_branch(m, latch, if m.ins.b[t] == h { m.ins.c[t] } else { m.ins.b[t] }, h)
    return true
}

// Is a condition that compares a counter with something fixed different in the first round only?
// 0 or 1 = its value in all later rounds, -1 = no
fn lp_first_only(m: Ir, mut g: Cfg, r: int, c: int) -> int {
    if !lp_varies(g, m, r, c) || m.ins.op[c] != O_ICMP() || (m.ins.k[c] >> 8) != T_I64() { return 0 - 1 }
    let cc = m.ins.k[c] & 255
    let way = lp_row_mix(g, lp_row(m, g, m.ins.a[c], true, 0), 1, lp_row(m, g, m.ins.b[c], true, 0), 0 - 1)
    if way < 0 || cc > C_GE() { return 0 - 1 }
    if lp_row_step(m, g, r, way) == 0 { return 0 - 1 }
    let s = g.w.v.step
    // The difference in the first round has to be a number
    mut first = lp_row_new(g, g.w.v.rows.d[way])
    mut i = 0
    while i < g.w.v.rows.d[way + 1] && first >= 0 {
        let u = g.w.v.rows.d[way + 3 + 2 * i]
        let k = g.w.v.rows.d[way + 2 + 2 * i]
        let from = if lp_varies(g, m, r, u) { lp_phi_of(m, u, g.w.t.pre.d[r]) } else { u }
        first = lp_row_mix(g, first, 1, lp_row(m, g, from, true, 0), k)
        i += 1
    }
    if first < 0 || s == 0 { return 0 - 1 }
    if g.w.v.rows.d[first + 1] != 0 { return 0 - 1 }
    let d = g.w.v.rows.d[first]
    let now = lp_holds(cc, d, 0)
    let then = lp_holds(cc, d + s, 0)
    if now == then { return 0 - 1 }
    // An equality that holds in a later round is another matter
    if cc <= C_NE() && d != 0 { return 0 - 1 }
    return b2i(then)
}

fn lp_peel_first(mut m: Ir, mut g: Cfg, r: int) -> bool {
    if !lp_is_inner(g.w.t, r) || (m.blk.facts[g.w.t.head.d[r]] & LF_DONE()) != 0 { return false }
    mut i = 0
    while i < g.w.t.count.d[r] {
        let b = lp_block(g.w.t, r, i)
        let t = m.blk.last[b]
        if m.ins.op[t] == O_BR() && b != g.w.t.latch.d[r] {
            let later = lp_first_only(m, g, r, m.ins.a[t])
            if later >= 0 && lp_size(g, m, r) <= 80 && g.w.grown <= 600 {
                g.w.grown += lp_size(g, m, r)
                lp_did(g, LD_PEEL())
                lp_close(m, g, r)
                lp_peel(m, g, r, false)
                m.pos = m.ins.pos[t]
                let c = ins_free(m, O_CONST(), T_I32(), 0 - 1, 0 - 1, 0 - 1, later, 0)
                ins_link_before(m, c, t)
                m.ins.a[t] = c
                return true
            }
        }
        i += 1
    }
    return false
}

// ---- loops without a result ----------------------------------------------------------------------------------------
fn lp_delete(mut m: Ir, mut g: Cfg, r: int) -> bool {
    if !lp_one_exit(g, m, r) || !lp_ends(m, g, r) || !lp_inner_ends(m, g, r) { return false }
    mut i = 0
    while i < g.w.t.count.d[r] {
        mut v = m.blk.first[lp_block(g.w.t, r, i)]
        while v >= 0 {
            if (op_flags(m, v) & (OF_KEEP() + OF_WRITE() + OF_TRAP())) != 0 && !is_term(m, v) && m.ins.op[v] != O_EXTENT() {
                if lp_effect(m, v) != 0 || !lp_is_call(m.ins.op[v]) || (m.ins.k[v] & A_TOTAL()) == 0 { return false }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    lp_close(m, g, r)
    let latch = g.w.t.latch.d[r]
    let pre = g.w.t.pre.d[r]
    let t = m.blk.last[latch]
    let out = if m.ins.b[t] == g.w.t.head.d[r] { m.ins.c[t] } else { m.ins.b[t] }
    if per_reduce(m, g, r, out) { return true }
    // Results must not depend on the loop, or on counters only
    mut need = false
    mut p = m.blk.first[out]
    while lp_is_phi(m, p) {
        let x = lp_phi_of(m, p, latch)
        if lp_varies(g, m, r, x) {
            if m.ins.ty[x] != T_I64() { return false }
            if lp_row_step(m, g, r, lp_row(m, g, x, false, 0)) == 0 { return false }
            need = true
        }
        p = m.ins.nx[p]
    }
    lp_at_end(g, m, pre)
    if need {
        if !lp_trip(m, g, r) { return false }
        if !g.w.v.exact { return false }
    }
    g.w.q.n = 0
    p = m.blk.first[out]
    while lp_is_phi(m, p) {
        mut x = lp_phi_of(m, p, latch)
        if lp_varies(g, m, r, x) {
            let last = lp_row_last(m, g, r, lp_row(m, g, x, false, 0))
            if last < 0 { return false }
            x = lp_make(m, g, last)
        }
        ints_push(g.w.q, x)
        p = m.ins.nx[p]
    }
    i = 0
    p = m.blk.first[out]
    while lp_is_phi(m, p) {
        lp_phi_add(m, p, pre, g.w.q.d[i])
        p = m.ins.nx[p]
        i += 1
    }
    lp_turn(m, pre, g.w.t.head.d[r], out)
    lp_did(g, LD_DELETE())
    return true
}

// ---- driver ---------------------------------------------------------------------------------------------------------------
fn lp_any(g: Cfg) -> bool {
    mut i = 0
    while i < g.order.n {
        if g.header.d[g.order.d[i]] >= 0 { return true }
        i += 1
    }
    return false
}

// Order, table, canonical form and facts of the function as it is now
fn lp_renew(mut m: Ir, mut g: Cfg, f: int) {
    lp_canon(m, g, f)
    lp_facts(g, m)
}

fn lp_rotate_all(mut m: Ir, mut g: Cfg, f: int) -> bool {
    mut any = false
    mut again = true
    // The table is made anew after every change; loops that need nothing any more are known by their heads
    g.w.done.n = 0
    while again {
        again = false
        lp_canon(m, g, f)
        mut r = g.w.t.n - 1
        while r >= 0 && !again {
            let h = g.w.t.head.d[r]
            if !lp_has(g.w.done, h) {
                lp_facts(g, m)
                lp_hoist(m, g, r)
                again = lp_rotate(m, g, r)
                if !again { ints_push(g.w.done, h) }
            }
            r -= 1
        }
        if again {
            any = true
            cfg_build(g, m, f)
            lp_table(g, m)
        }
    }
    if any { lp_tidy(m, g, f) }
    return any
}

// Works on one loop; true when blocks have changed
fn lp_improve(mut m: Ir, mut g: Cfg, f: int, r: int) -> bool {
    lp_facts_of(m, g, r)
    mut i = 0
    mut branch = false
    while i < g.w.t.count.d[r] {
        if lp_ease_block(m, g, lp_block(g.w.t, r, i)) == 2 { branch = true }
        i += 1
    }
    if branch { return true }
    lp_hoist(m, g, r)
    if lp_unswitch(m, g, r) { return true }
    if lp_checks(m, g, r) {
        lp_hoist(m, g, r)
    }
    if lp_promote(m, g, r) {
        lp_settle(m, f)
        return true
    }
    if m.apple_kernels && sd_batch(m, g, r) { return true }
    if lp_peel_first(m, g, r) { return true }
    let own = (m.blk.facts[g.w.t.head.d[r]] & LF_WHOLE()) != 0
    if lp_write_out(m, g, r, if own { 480 } else if g.w.t.up.d[r] < 0 { 40 } else if g.w.t.up.d[g.w.t.up.d[r]] < 0 { 96 } else { 112 }) { return true }
    lp_sweep(m, g, f)
    return lp_delete(m, g, r)
}

fn loop_opt(mut m: Ir, mut g: Cfg, f: int) -> bool {
    cfg_build(g, m, f)
    if !lp_any(g) { return false }
    let before = m.ins.n
    lp_doubt(m, g)
    g.w.grown = 0
    mut any = lp_tidy(m, g, f)
    lp_rotate_all(m, g, f)
    lp_renew(m, g, f)
    // Inner loops first: what they leave in front of them belongs to the loop around
    g.w.z.n = 0
    g.w.done.n = 0
    mut steps = 0
    mut more = true
    while more && steps < 400 {
        more = false
        mut r = g.w.t.n - 1
        while r >= 0 && !more {
            let h = g.w.t.head.d[r]
            if !lp_has(g.w.done, h) {
                more = true
                steps += 1
                if lp_improve(m, g, f, r) {
                    any = true
                    lp_tidy(m, g, f)
                    lp_renew(m, g, f)
                } else {
                    ints_push(g.w.done, h)
                }
            }
            r -= 1
        }
    }
    if lp_sweep(m, g, f) { any = true }
    if lp_tidy(m, g, f) { any = true }
    lp_canon(m, g, f)
    return any || m.ins.n != before
}
