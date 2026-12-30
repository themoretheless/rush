// Selection for a whole function: which values are needed, which memory operations
// go in pairs, the walk over the blocks, and the result in the order of the program

// ---- what is needed ----------------------------------------------------------------------
fn need(mut c: A64, m: Ir, u: int) {
    c.v.uses[u] += 1
    if c.v.uses[u] == 1 && (op_flags(m, u) & OF_KEEP()) == 0 { ints_push(c.work, u) }
}

// Access v uses u as its base (i = 0) or its index
fn need_address(mut c: A64, m: Ir, v: int, u: int, i: int) {
    c.v.addrs[u] += 1
    if i == 1 || m.ins.b[v] >= 0 || m.ins.x[v] != 0 { return }
    let log = mem_log(m.ins.k[v] & 15)
    if c.v.flat[u] == 0 { c.v.flat[u] = log }
    if (c.v.flat[u] & 15) == log { c.v.flat[u] += 16 }
}

// Counts the uses that come from needed instructions, starting with those that have effects
fn sl_count_uses(mut c: A64, mut m: Ir) {
    c.work.n = 0
    mut i = 0
    while i < c.b.nrir {
        mut v = m.blk.first[c.b.rir.d[i]]
        while v >= 0 {
            resolve_uses(m, v)
            c.v.vr[v] = 0
            c.v.uses[v] = 0
            c.v.addrs[v] = 0
            c.v.flat[v] = 0
            c.v.form[v] = 0
            c.v.mate[v] = 0
            c.v.next[v] = 0
            if (op_flags(m, v) & OF_KEEP()) != 0 { ints_push(c.work, v) }
            v = m.ins.nx[v]
        }
        i += 1
    }
    while c.work.n > 0 {
        let v = ints_pop(c.work)
        let n = n_uses(m, v)
        let op = m.ins.op[v]
        let mem = op == O_LOAD() || op == O_STORE()
        i = 0
        while i < n {
            let u = use_at(m, v, i)
            if u >= 0 {
                need(c, m, u)
                if mem && i < 2 { need_address(c, m, v, u, i) }
            }
            i += 1
        }
        // The results behind the first one hang on their call
        if op == O_PROJ() {
            let call = m.ins.a[v]
            c.v.next[v] = c.v.next[call]
            c.v.next[call] = v + 1
        }
    }
}

// Registers and stack places of the parameters, areas of the frame
fn sl_params(mut c: A64, m: Ir, f: int) {
    c.ploc.n = 0
    mut nx = 0
    mut nf = 0
    mut area = 0
    mut i = 0
    while i < m.fun.nparams[f] {
        let ty = m.pool.d[m.fun.params[f] + i]
        if ty <= T_I64() && nx < 8 {
            ints_push(c.ploc, nx)
            nx += 1
        } else if ty > T_I64() && nf < 8 {
            ints_push(c.ploc, 32 + nf)
            nf += 1
        } else {
            let size = if ty == T_V() { 16 } else { 8 }
            area = (area + size - 1) & (0 - size)
            ints_push(c.ploc, 0 - 2 - area)
            area += size
        }
        i += 1
    }
}

// Virtual registers of the phis; slots get their numbers in vr
fn sl_phis(mut c: A64, m: Ir) {
    c.h.v.n = 0
    c.h.reg.n = 0
    c.h.at.n = 0
    c.h.arg.n = 0
    c.b.phat.n = 0
    c.b.phn.n = 0
    mut i = 0
    while i < c.b.n {
        ints_push(c.b.phat, c.h.v.n)
        mut n = 0
        if i < c.b.nrir {
            mut v = m.blk.first[c.b.rir.d[i]]
            while v >= 0 {
                let op = m.ins.op[v]
                if op == O_PHI() && c.v.uses[v] > 0 {
                    let r = vreg_new(c.t, kind_of_type(m.ins.ty[v]))
                    c.v.vr[v] = r
                    ints_push(c.h.v, v)
                    ints_push(c.h.reg, r)
                    ints_push(c.h.at, c.h.arg.n)
                    mut j = 0
                    while j < c.b.pn.d[i] {
                        ints_push(c.h.arg, NONE())
                        j += 1
                    }
                    n += 1
                } else if op == O_SLOT() {
                    c.v.vr[v] = ints_push(c.z.size, m.ins.x[v])
                    ints_push(c.z.align, m.ins.k[v])
                    ints_push(c.z.off, 0)
                }
                v = m.ins.nx[v]
            }
        }
        ints_push(c.b.phn, n)
        i += 1
    }
}

// ---- pairs ----------------------------------------------------------------------------------------
// Rows of c.near: value, base, index, scale, offset, format, position, and for a load the sides on which its
// neighbour may have been written since: 1 = below, 2 = above
fn NEAR() -> int { return 8 }

fn near_same(c: A64, r: int, base: int, index: int, scale: int) -> bool {
    return c.near.d[r + 1] == base && c.near.d[r + 2] == index && c.near.d[r + 3] == scale
}
fn near_drop(mut c: A64, r: int) {
    c.near.n -= NEAR()
    mut i = 0
    while i < NEAR() {
        c.near.d[r + i] = c.near.d[c.near.n + i]
        i += 1
    }
}

// Forgets the accesses that must not move across instruction v, which touches size bytes at (base, index, off).
// Of two stores the first moves down to the second, of two loads the second moves up to the first
fn near_kill(mut c: A64, m: Ir, v: int, base: int, index: int, off: int, size: int) {
    let store = m.ins.op[v] == O_STORE()
    let k = m.ins.k[v]
    mut r = c.near.n - NEAR()
    while r >= 0 {
        let u = c.near.d[r]
        let us = m.ins.op[u] == O_STORE()
        if us || store {
            let ku = m.ins.k[u]
            let n = 1 << mem_log(ku & 15)
            let o = c.near.d[r + 4]
            let same = near_same(c, r, base, index, (k >> 4) & 15)
            let tags = (ku >> 16) != 0 && (k >> 16) != 0 && (ku >> 16) != (k >> 16)
            if us {
                let apart = same && (off + size <= o || off >= o + n)
                if !apart && !tags && (k & MF_RO()) == 0 { near_drop(c, r) }
            } else if !tags {
                let below = !same || (off + size > o - n && off < o)
                let above = !same || (off + size > o + n && off < o + 2 * n)
                let sides = bor(c.near.d[r + 7], b2i(below) + 2 * b2i(above))
                c.near.d[r + 7] = sides
                if sides == 3 && (ku & MF_RO()) == 0 { near_drop(c, r) }
            }
        }
        r -= NEAR()
    }
}

fn near_pairs(m: Ir, v: int) -> bool {
    let f = m.ins.k[v] & 15
    return f >= M_U32() && f != M_F16() && f != M_BF16()
}

// Looks for an earlier access next to this one; the two are then made side by side
fn near_memory(mut c: A64, m: Ir, v: int, pos: int) {
    let op = m.ins.op[v]
    let base = addr_base(c, m, m.ins.a[v])
    let index = m.ins.b[v]
    let scale = (m.ins.k[v] >> 4) & 15
    let off = m.ins.x[v] + c.at.off
    let f = m.ins.k[v] & 15
    let size = 1 << mem_log(f)
    near_kill(c, m, v, base, index, off, size)
    if !near_pairs(m, v) { return }
    mut r = c.near.n - NEAR()
    while r >= 0 {
        let u = c.near.d[r]
        let o = c.near.d[r + 4]
        if m.ins.op[u] == op && near_same(c, r, base, index, scale) && c.near.d[r + 5] == f && m.ins.ty[u] == m.ins.ty[v] && pos - c.near.d[r + 6] < 24 {
            let low = min2(o, off)
            // A load does not go up past a check, which may be there to guard it
            mut free = c.near.d[r + 6] > c.sel.check || (m.ins.k[v] & MF_NT()) != 0
            // The stores between are apart from the first load, by its tag perhaps
            if m.ins.k[u] >> 16 != m.ins.k[v] >> 16 { free = false }
            if (c.near.d[r + 7] & (if off < o { 1 } else { 2 })) != 0 && (m.ins.k[v] & MF_RO()) == 0 { free = false }
            if op == O_STORE() { free = true }
            if free && max2(o, off) - low == size && (low & (size - 1)) == 0 && low >= 0 - 64 * size && low < 64 * size {
                c.v.mate[v] = u + 1
                if op == O_STORE() { c.v.mate[u] = DONE() }
                near_drop(c, r)
                return
            }
        }
        r -= NEAR()
    }
    if c.near.n >= 16 * NEAR() { near_drop(c, 0) }
    ints_push(c.near, v)
    ints_push(c.near, base)
    ints_push(c.near, index)
    ints_push(c.near, scale)
    ints_push(c.near, off)
    ints_push(c.near, f)
    ints_push(c.near, pos)
    ints_push(c.near, 0)
}

// Quotient and remainder of the same operands in one block
fn near_division(mut c: A64, m: Ir, v: int) {
    let op = m.ins.op[v]
    // sdiv 20, udiv 21, srem 22, urem 23
    let other = op ^ 2
    mut u = m.ins.pv[v]
    mut left = 16
    while u >= 0 && left > 0 {
        if m.ins.op[u] == other && m.ins.a[u] == m.ins.a[v] && m.ins.b[u] == m.ins.b[v] && m.ins.ty[u] == m.ins.ty[v] && c.v.uses[u] > 0 && c.v.next[u] == 0 && c.v.mate[u] == 0 {
            // One partner each: the one above works for both, so it must not wait for another one itself
            c.v.mate[v] = u + 1
            c.v.next[u] = v + 1
            return
        }
        u = m.ins.pv[u]
        left -= 1
    }
}

fn sl_scan(mut c: A64, m: Ir, b: int) {
    c.near.n = 0
    c.sel.check = 0 - 1
    mut v = m.blk.first[c.b.rir.d[b]]
    mut pos = 0
    while v >= 0 {
        let op = m.ins.op[v]
        if (m.ops.flags[op] & OF_TRAP()) != 0 { c.sel.check = pos }
        if op == O_LOAD() || op == O_STORE() {
            if op == O_STORE() || c.v.uses[v] > 0 { near_memory(c, m, v, pos) }
        } else if op >= O_MCOPY() && op <= O_FENCE() || op == O_STOREN() || op == O_LOADN() || (op >= O_CALL() && op <= O_CALLX()) {
            c.near.n = 0
        } else if op >= O_SDIV() && op <= O_UREM() {
            if c.v.uses[v] > 0 { near_division(c, m, v) }
        }
        pos += 1
        v = m.ins.nx[v]
    }
}

// ---- steps of loop counters ------------------------------------------------------------------------------
// i2 = i + 1 is made as late as possible: then i is dead and both share a register
fn sink_mark(mut c: A64, m: Ir, b: int, a: int, r: int) {
    let op = m.ins.op[a]
    if (op != O_ADD() && op != O_SUB()) || c.t.own.d[r - VIRT()] != 0 { return }
    if c.g.num.d[m.ins.blk[a]] != b || !is_const(m, m.ins.b[a]) { return }
    if m.ins.op[sl_root(m, m.ins.a[a])] != O_PHI() || !cmp_fits(const_of(m, m.ins.b[a])) { return }
    ints_push(c.sink, a)
    c.t.own.d[r - VIRT()] = 0 - c.sink.n / 2 - 1
    ints_push(c.sink, 0 - 1)
}

fn sink_place(mut c: A64, m: Ir, v: int, d: int) -> bool {
    let o = c.t.own.d[d - VIRT()]
    if o >= 0 { return false }
    let top = c.sink.d[0 - 2 * o - 1]
    let at = if top >= c.sel.lo { top } else { c.sel.term }
    let from = c.s.cnt
    let k = const_of(m, m.ins.b[v])
    sl_add_imm(c, m, d, b2i(m.ins.ty[v] == T_I64()), m.ins.a[v], if m.ins.op[v] == O_ADD() { k } else { 0 - k })
    assert(c.s.cnt == from + 1, "one instruction for the step of a counter")
    c.s.f[from] = c.s.f[from] + FLOATS()
    c.s.a[from] = c.s.up[at]
    c.s.up[at] = from + 1
    return true
}

// ---- blocks ---------------------------------------------------------------------------------------------------
fn sl_ins(mut c: A64, m: Ir, v: int) {
    let op = m.ins.op[v]
    let d = c.v.vr[v]
    c.sel.val = v
    if op >= O_SDIV() && op <= O_UREM() {
        if d != 0 || c.v.next[v] != 0 { sl_div(c, m, v) }
        return
    }
    if op == O_LOAD() {
        if c.v.mate[v] > 0 {
            // Made together with the load above that reads the bytes next to it
            c.v.next[c.v.mate[v] - 1] = v + 1
            return
        }
        if c.v.next[v] > 0 { sl_load(c, m, c.v.next[v] - 1) }
        sl_load(c, m, v)
        return
    }
    if op == O_STORE() {
        if c.v.mate[v] == DONE() { return }
        sl_store(c, m, v)
        if c.v.mate[v] > 0 { sl_store(c, m, c.v.mate[v] - 1) }
        return
    }
    if d == 0 && (op_flags(m, v) & OF_KEEP()) == 0 { return }
    if op == O_PARAM() || op == O_SLOT() || op == O_PROJ() { return }
    if op == O_ADD() || op == O_SUB() {
        if c.v.mate[v] == DONE() { return }
        if sink_place(c, m, v, d) { return }
    }
    if op <= O_TRUNC() { sl_int(c, m, v, d) }
    else if op <= O_UMULT() { sl_checked(c, m, v, d) }
    else if op <= O_FNMA() { sl_float(c, m, v, d) }
    else if op <= O_BITS() { sl_convert(c, m, v, d) }
    else if op <= O_FCMP() { sl_bool(c, m, v, d) }
    else if op == O_SELECT() { sl_select(c, m, v, d) }
    else if op == O_MCOPY() { sl_mcopy(c, m, v) }
    else if op == O_MFILL() { sl_mfill(c, m, v) }
    else if op <= O_FENCE() { sl_atomic(c, m, v) }
    else if op == O_CHKIDX() { sl_chkidx(c, m, m.ins.a[v], m.ins.b[v], m.ins.x[v]) }
    else if op == O_CHK() { sl_chk(c, m, m.ins.a[v], m.ins.x[v]) }
    else if op <= O_CALLX() { sl_call(c, m, v) }
    else if op < O_VSPLAT() { sl_end(c, m, v) }
    else { sl_vector(c, m, v, d) }
}

// The values that phis of the successors take from this block
fn sl_edges(mut c: A64, m: Ir, b: int) {
    let r = c.b.rir.d[b]
    mut j = 0
    while j < c.b.sn.d[b] {
        mut pred = b
        mut s = c.b.succ.d[c.b.sat.d[b] + j]
        if s >= c.b.nrir {
            pred = s
            s = c.b.succ.d[c.b.sat.d[s]]
        }
        let n = c.b.phn.d[s]
        if n > 0 {
            mut at = 0
            while c.b.pred.d[c.b.pat.d[s] + at] != pred { at += 1 }
            mut i = c.b.phat.d[s]
            let last = i + n
            // All phis of a block name its predecessors in the same order as a rule
            mut e = 0
            while i < last {
                let p = c.h.v.d[i]
                if e >= m.ins.b[p] { e = 0 }
                if m.pool.d[m.ins.a[p] + 2 * e] != r { e = 0 }
                while m.pool.d[m.ins.a[p] + 2 * e] != r { e += 1 }
                let a = m.pool.d[m.ins.a[p] + 2 * e + 1]
                let code = sl_any(c, m, a)
                c.h.arg.d[c.h.at.d[i] + at] = code
                if s <= b && code >= VIRT() { sink_mark(c, m, b, sl_root(m, a), code) }
                i += 1
            }
        }
        j += 1
    }
}

fn sl_enter(mut c: A64, m: Ir, b: int) {
    c.sel.cur = b
    c.sel.home = b
    c.sel.home = sl_home(c, 0 - 1, m)
    c.sel.lo = c.s.cnt
    c.sink.n = 0
    c.b.lo.d[b] = c.s.cnt
}

// Parameters that came in registers, all at once at the very start
fn sl_entry(mut c: A64, m: Ir) {
    let from = c.l.dst.n
    mut v = m.blk.first[c.b.rir.d[0]]
    while v >= 0 {
        if m.ins.op[v] == O_PARAM() && c.v.vr[v] != 0 { move_add(c.l, c.v.vr[v], c.ploc.d[m.ins.x[v]], m.ins.ty[v]) }
        v = m.ins.nx[v]
    }
    if c.l.dst.n > from {
        let i = em(c, 0, MK_DEFS() << KIND_SHIFT(), NONE(), NONE(), NONE(), NONE())
        c.s.x[i] = from
        c.s.y[i] = c.l.dst.n - from
    }
}

fn sl_block(mut c: A64, m: Ir, b: int) {
    sl_enter(c, m, b)
    sl_scan(c, m, b)
    sl_edges(c, m, b)
    mut v = m.blk.last[c.b.rir.d[b]]
    c.sel.val = v
    sl_end(c, m, v)
    c.sel.term = c.s.cnt - 1
    v = m.ins.pv[v]
    while v >= 0 {
        if m.ins.op[v] == O_PHI() { break }
        sl_ins(c, m, v)
        v = m.ins.pv[v]
    }
    const_close(c)
    if b == 0 { sl_entry(c, m) }
    c.b.hi.d[b] = c.s.cnt
}

// ---- the order of the program ------------------------------------------------------------------------------------
fn SPAN_SIZE() -> int { return 15 }

fn mi_take(mut c: A64, i: int) {
    let f = c.s.f[i] & ~FLOATS()
    let a = if (c.s.f[i] & FLOATS()) != 0 { NONE() } else { c.s.a[i] }
    let e = mi_add(c.p, c.s.w[i], f, c.s.d[i], c.s.n[i], c.s.m[i], a, c.s.v[i])
    c.p.x[e] = c.s.x[i]
    c.p.y[e] = c.s.y[i]
}

// Copies what hangs above instruction i, the things those need first
fn mi_above(mut c: A64, i: int) {
    mut e = c.s.up[i]
    while e != 0 {
        mi_above(c, e - 1)
        mi_put(c, e - 1)
        e = c.s.a[e - 1]
    }
}

// Appends an instruction in program order and keeps the spans: at most 15 instructions,
// a call with the values it returns stands alone
fn mi_put(mut c: A64, i: int) {
    let kind = c.s.f[i] >> KIND_SHIFT() & 255
    if kind == MK_OP() || kind == MK_BR() || kind == MK_CHK() {
        if flags_again(c, i, kind) { return }
    }
    let call = kind == MK_CALL()
    let have = c.sp.n.d[c.sp.cnt - 1]
    if (call && have > 0) || c.sp.full == 1 || have == SPAN_SIZE() { span_new(c, c.sp.block.d[c.sp.cnt - 1]) }
    mi_take(c, i)
    c.sp.n.d[c.sp.cnt - 1] += 1
    c.sp.full = 0
    if call {
        c.sp.full = 1
        // The registers of the results are free after the next instruction
        if c.s.up[i] == 0 && i > c.sel.lo {
            if (c.s.f[i - 1] >> KIND_SHIFT()) == MK_DEFS() { c.sp.full = 2 }
        }
    } else if kind == MK_DEFS() && c.p.cnt > 1 {
        if (c.p.f[c.p.cnt - 2] >> KIND_SHIFT()) == MK_CALL() && c.sp.n.d[c.sp.cnt - 1] == 2 { c.sp.full = 1 }
    }
}

// A comparison whose flags are still there is not made again; a test that branches keeps only its jump
fn flags_again(mut c: A64, i: int, kind: int) -> bool {
    let f = c.s.f[i]
    if (f & RO_FSET()) == 0 { return false }
    let direct = kind != MK_OP() && c.s.y[i] == 1
    if direct { return false }
    let same = (f & (RO_D() + RO_FUSE())) == 0 && c.fl.on == 1 && c.fl.w == c.s.w[i] && c.fl.n == c.s.n[i] && c.fl.m == c.s.m[i]
    if same {
        if kind == MK_OP() { return true }
        c.s.w[i] = 0
        c.s.f[i] = (kind << KIND_SHIFT()) + RO_FUSE()
        return false
    }
    c.fl.on = b2i((f & (RO_D() + RO_FUSE())) == 0)
    c.fl.w = c.s.w[i]
    c.fl.n = c.s.n[i]
    c.fl.m = c.s.m[i]
    return false
}

fn span_new(mut c: A64, b: int) {
    ints_push(c.sp.at, c.p.cnt)
    ints_push(c.sp.n, 0)
    ints_push(c.sp.block, b)
    c.sp.cnt += 1
    c.sp.full = 0
}

// Two choices often update fields of the same result. A conditional
// comparison reads the flags, so flags_again cannot discard it alone.
// Reuse the complete pair only when both comparisons match, with just
// a flag-preserving choice in between. c.s runs backwards, c.p forwards.
fn flags_pair(c: A64, i: int, first: int) -> bool {
    let k = c.p.cnt - 3
    if i <= c.sel.lo || k < first || c.s.up[i - 1] != 0 { return false }
    if c.p.f[k + 2] != RO_DNM() + RO_FUSE() { return false }
    let written = c.p.d[k + 2]
    for j in irange(0, 2) {
        let f = c.s.f[i - j]
        if (f & ~RO_M()) != RO_N() + RO_FSET() + j * RO_FUSE() { return false }
        if f != c.p.f[k + j] || c.s.w[i - j] != c.p.w[k + j] { return false }
        let a = c.s.n[i - j]
        let b = c.s.m[i - j]
        if a != c.p.n[k + j] || b != c.p.m[k + j] || a == written || b == written { return false }
    }
    return true
}

fn mi_order(mut c: A64) {
    c.p.cnt = 0
    c.sp.cnt = 0
    c.sp.at.n = 0
    c.sp.n.n = 0
    c.sp.block.n = 0
    c.b.sp.n = 0
    c.b.spn.n = 0
    mut b = 0
    while b < c.b.n {
        let first = c.sp.cnt
        ints_push(c.b.sp, first)
        span_new(c, b)
        c.fl.on = 0
        c.sel.lo = c.b.lo.d[b]
        mut i = c.b.hi.d[b] - 1
        while i >= c.b.lo.d[b] {
            if (c.s.f[i] & FLOATS()) == 0 {
                mi_above(c, i)
                if (c.s.f[i] & RO_FSET()) != 0 && flags_pair(c, i, c.sp.at.d[first]) { i -= 1 }
                else { mi_put(c, i) }
                if (c.s.f[i] >> KIND_SHIFT()) == MK_CALL() { c.fl.on = 0 }
            }
            i -= 1
        }
        ints_push(c.b.spn, c.sp.cnt - first)
        b += 1
    }
}

// ---- a function -----------------------------------------------------------------------------------------------------
fn sl_reset(mut c: A64) {
    c.s.cnt = 0
    c.t.kind.n = 0
    c.t.own.n = 0
    c.k.kind.n = 0
    c.k.val.n = 0
    c.k.aux.n = 0
    c.k.home.n = 0
    c.k.vreg.n = 0
    c.k.top.n = 0
    c.k.next.n = 0
    c.k.bnext.n = 0
    c.l.dst.n = 0
    c.l.src.n = 0
    c.l.ty.n = 0
    c.c.list.n = 0
    c.c.count.n = 0
    c.c.clob.n = 0
    c.c.name.n = 0
    c.c.area.n = 0
    c.q.site.n = 0
    c.q.lside.n = 0
    c.q.lform.n = 0
    c.q.lval.n = 0
    c.q.rside.n = 0
    c.q.rform.n = 0
    c.q.rval.n = 0
    c.q.undo.n = 0
    c.z.size.n = 0
    c.z.align.n = 0
    c.z.off.n = 0
    c.sel.calls = 0
    mut i = 0
    while i < 256 {
        c.k.head[i] = 0
        i += 1
    }
    ints_fill(c.k.bhead, c.b.n, 0)
    ints_fill(c.b.lo, c.b.n, 0)
    ints_fill(c.b.hi, c.b.n, 0)
}

// Function f of the module as machine instructions with virtual registers, in c.p and c.sp
fn sl_function(mut c: A64, mut m: Ir, f: int) {
    mb_build(c, m, f)
    sl_reset(c)
    c.sel.fun = f
    sl_count_uses(c, m)
    sl_params(c, m, f)
    sl_phis(c, m)
    mut b = c.b.nrir - 1
    while b >= 0 {
        sl_block(c, m, b)
        b -= 1
    }
    // The blocks of edges come last: only now it is known which constants they hold
    b = c.b.nrir
    while b < c.b.n {
        sl_enter(c, m, b)
        em(c, 0, MK_JMP() << KIND_SHIFT(), NONE(), NONE(), NONE(), NONE())
        c.sel.term = c.s.cnt - 1
        const_close(c)
        c.b.hi.d[b] = c.s.cnt
        b += 1
    }
    mi_order(c)
}
