// Selection for a whole function on x86-64: which values are needed, the walk over the blocks, and the result in the
// order of the program. See a64fun.r

// ---- what is needed ----------------------------------------------------------------------
fn xneed(mut c: X64, m: Ir, u: int) {
    c.v.uses[u] += 1
    if c.v.uses[u] == 1 && (op_flags(m, u) & OF_KEEP()) == 0 { ints_push(c.work, u) }
}

// Counts the uses that come from needed instructions, starting with those that have effects
fn xl_count_uses(mut c: X64, mut m: Ir) {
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
            if (op_flags(m, v) & OF_KEEP()) != 0 && m.ins.op[v] != O_EXTENT() { ints_push(c.work, v) }
            // Only a flag that somebody asks for is kept
            if (m.ins.op[v] == O_CHKQC() || m.ins.op[v] == O_QCGET()) && c.sel.qc == 0 { c.sel.qc = xnew_v(c) }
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
                xneed(c, m, u)
                if mem && i < 2 {
                    c.v.addrs[u] += 1
                    // The whole address but for the offset: a sum can be taken apart here
                    if i == 0 && m.ins.b[v] < 0 { c.v.flat[u] += 1 }
                }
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

fn xl_params(mut c: X64, m: Ir, f: int) {
    c.ploc.n = 0
    mut nx = 0
    mut nf = 0
    mut area = 0
    mut i = 0
    while i < m.fun.nparams[f] {
        let ty = m.pool.d[m.fun.params[f] + i]
        if ty <= T_I64() && nx < 6 {
            ints_push(c.ploc, xarg_reg(nx))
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
fn xl_phis(mut c: X64, m: Ir) {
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

// Quotient and remainder of the same operands in one block
fn xl_near_division(mut c: X64, m: Ir, v: int) {
    // sdiv 20, udiv 21, srem 22, urem 23
    let other = m.ins.op[v] ^ 2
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

fn xl_scan(mut c: X64, m: Ir, b: int) {
    mut v = m.blk.first[c.b.rir.d[b]]
    while v >= 0 {
        let op = m.ins.op[v]
        if op >= O_SDIV() && op <= O_UREM() && c.v.uses[v] > 0 { xl_near_division(c, m, v) }
        v = m.ins.nx[v]
    }
}

// ---- steps of loop counters ------------------------------------------------------------------------------
// i2 = i + 1 is made as late as possible: then i is dead and both share a register
fn xsink_mark(mut c: X64, m: Ir, b: int, a: int, r: int) {
    let op = m.ins.op[a]
    if (op != O_ADD() && op != O_SUB()) || c.t.own.d[r - VIRT()] != 0 { return }
    if c.g.num.d[m.ins.blk[a]] != b || !is_const(m, m.ins.b[a]) { return }
    let k = const_of(m, m.ins.b[a])
    if m.ins.op[sl_root(m, m.ins.a[a])] != O_PHI() || k == 0 || !xe_fits(k) || !xe_fits(0 - k) { return }
    ints_push(c.sink, a)
    c.t.own.d[r - VIRT()] = 0 - c.sink.n / 2 - 1
    ints_push(c.sink, 0 - 1)
}

fn xsink_place(mut c: X64, m: Ir, v: int, d: int) -> bool {
    let o = c.t.own.d[d - VIRT()]
    if o >= 0 { return false }
    let top = c.sink.d[0 - 2 * o - 1]
    mut at = if top >= c.sel.lo { top } else { c.sel.term }
    if (c.s.f[at] & XFLOATS()) == 0 { at = max2(at, c.sel.term) }
    let from = c.s.cnt
    let k = const_of(m, m.ins.b[v])
    let sf = b2i(m.ins.ty[v] == T_I64())
    xem_addi(c, d, xl_reg(c, m, m.ins.a[v]), if m.ins.op[v] == O_ADD() { k } else { 0 - k }, sf)
    c.s.f[from] = c.s.f[from] + XFLOATS()
    c.s.q[from] = at
    c.s.nx[from] = c.s.up[at]
    c.s.up[at] = from + 1
    return true
}

// ---- blocks ---------------------------------------------------------------------------------------------------
fn xl_ins(mut c: X64, m: Ir, v: int) {
    let op = m.ins.op[v]
    let d = c.v.vr[v]
    c.sel.val = v
    if op >= O_SDIV() && op <= O_UREM() {
        if d != 0 || c.v.next[v] != 0 { xl_div(c, m, v) }
        return
    }
    if op == O_LOAD() {
        xl_load(c, m, v)
        return
    }
    if op == O_STORE() {
        xl_store(c, m, v)
        return
    }
    if d == 0 && (op_flags(m, v) & OF_KEEP()) == 0 { return }
    if op == O_PARAM() || op == O_SLOT() || op == O_PROJ() || op == O_EXTENT() { return }
    if op >= O_ADD() && op <= O_XOR() {
        // Made already for its flags, or the step of a counter
        if c.v.mate[v] == DONE() { return }
        if xsink_place(c, m, v, d) { return }
    }
    if op <= O_TRUNC() { xl_integer(c, m, v, d) }
    else if op <= O_UMULT() {
        // Part of the store already
        if c.v.mate[v] != DONE() { xl_checked(c, m, v, d) }
    }
    else if op <= O_FNMA() { xl_float(c, m, v, d) }
    else if op <= O_BITS() { xl_convert(c, m, v, d) }
    else if op <= O_FCMP() { xl_bool(c, m, v, d) }
    else if op == O_SELECT() { xl_select(c, m, v, d) }
    else if op == O_MCOPY() { xl_mcopy(c, m, v) }
    else if op == O_MFILL() { xl_mfill(c, m, v) }
    else if op <= O_FENCE() { xl_atomic(c, m, v) }
    else if op == O_CHKIDX() { xl_chkidx(c, m, m.ins.a[v], m.ins.b[v], m.ins.x[v]) }
    else if op == O_CHK() { xl_chk(c, m, m.ins.a[v], m.ins.x[v]) }
    else if op <= O_CALLX() { xl_call(c, m, v) }
    else { xl_vector(c, m, v, d) }
}

// The values that phis of the successors take from this block
fn xl_edges(mut c: X64, m: Ir, b: int) {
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
            let at = pred_index(c.b, s, pred)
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
                let code = xl_any(c, m, a)
                c.h.arg.d[c.h.at.d[i] + at] = code
                if s <= b && code >= VIRT() { xsink_mark(c, m, b, sl_root(m, a), code) }
                i += 1
            }
        }
        j += 1
    }
}

fn xl_enter(mut c: X64, m: Ir, b: int) {
    c.sel.cur = b
    c.sel.home = b
    c.sel.home = xl_home(c, 0 - 1, m)
    c.sel.lo = c.s.cnt
    c.sink.n = 0
    c.b.lo.d[b] = c.s.cnt
}

// Parameters that came in registers, all at once at the very start
fn xl_entry(mut c: X64, m: Ir) {
    let from = c.l.dst.n
    mut v = m.blk.first[c.b.rir.d[0]]
    while v >= 0 {
        if m.ins.op[v] == O_PARAM() && c.v.vr[v] != 0 { move_add(c.l, c.v.vr[v], c.ploc.d[m.ins.x[v]], m.ins.ty[v]) }
        v = m.ins.nx[v]
    }
    if c.l.dst.n > from {
        let i = xem(c, 0, xk_of(XK_DEFS()), NONE(), NONE(), NONE(), NONE())
        c.s.x[i] = from
        c.s.y[i] = c.l.dst.n - from
    }
}

fn xl_block(mut c: X64, m: Ir, b: int) {
    xl_enter(c, m, b)
    xl_scan(c, m, b)
    xl_edges(c, m, b)
    mut v = m.blk.last[c.b.rir.d[b]]
    c.sel.val = v
    xl_end(c, m, v)
    c.sel.term = if c.chain.d[b] != 0 { c.chain.d[b] - 1 } else { c.b.lo.d[b] }
    v = m.ins.pv[v]
    while v >= 0 {
        if m.ins.op[v] == O_PHI() { break }
        xl_ins(c, m, v)
        v = m.ins.pv[v]
    }
    xconst_close(c)
    if b == 0 { xl_entry(c, m) }
    c.b.hi.d[b] = c.s.cnt
}

// ---- the order of the program ------------------------------------------------------------------------------------
fn xi_take(mut c: X64, i: int) {
    let e = xi_add(c.p, c.s.w[i], c.s.f[i] & ~XFLOATS(), c.s.d[i], c.s.n[i], c.s.m[i], c.s.a[i], c.s.v[i])
    c.p.i[e] = c.s.i[i]
    c.p.k[e] = c.s.k[i]
    c.p.x[e] = c.s.x[i]
    c.p.r[e] = c.s.r[i]
    c.p.y[e] = c.s.y[i]
    c.p.c[e] = c.s.c[i]
    c.p.q[e] = if (c.s.f[i] & XFLOATS()) != 0 { 0 } else { c.s.q[i] }
}

// Copies what hangs above instruction i, the things those need first
fn xi_above(mut c: X64, i: int) {
    mut e = c.s.up[i]
    while e != 0 {
        xi_above(c, e - 1)
        xi_put(c, e - 1)
        e = c.s.nx[e - 1]
    }
}

// Does this instruction nothing but set flags: cmp, test, bt, vucomis, vptest
fn xw_compares(w: int) -> bool {
    let op = w & 0xFF
    let table = (w >> 8) & 3
    let digit = if (w & 0x8000) != 0 { (w >> 16) & 7 } else { 0 - 1 }
    if (w & 0x2000) != 0 { return (table == 1 && op == 0x2E) || (table == 2 && op == 0x17) }
    if table == 1 { return op == 0xA3 || (op == 0xBA && digit == 4) }
    if table != 0 { return false }
    if digit >= 0 { return (op >= 0x80 && op <= 0x83 && digit == 7) || (op >= 0xF6 && op <= 0xF7 && digit == 0) }
    return (op >= 0x38 && op <= 0x3B) || op == 0x84 || op == 0x85
}

// A comparison whose flags are still there is not made again; one that branches keeps only its jump
fn xi_again(mut c: X64, i: int, kind: int) -> bool {
    let f = c.s.f[i]
    let plain = (f & (XR_D() + XR_FUSE() + XR_AW())) == 0 && c.s.w[i] != 0
    if (f & XR_FSET()) != 0 {
        let test = plain && xw_compares(c.s.w[i]) && (kind == XK_OP() || kind == XK_BR() || kind == XK_BRX() || kind == XK_CHK())
        if test && c.sel.last > 0 {
            let l = c.sel.last - 1
            if c.p.w[l] == c.s.w[i] && ((c.p.f[l] ^ f) & XR_MEM()) == 0 && c.p.n[l] == c.s.n[i] && c.p.m[l] == c.s.m[i] && c.p.i[l] == c.s.i[i] && c.p.k[l] == c.s.k[i] && c.p.x[l] == c.s.x[i] && c.p.r[l] == c.s.r[i] && c.p.y[l] == c.s.y[i] {
                if kind == XK_OP() { return true }
                // The message of a check names the operands of its own comparison
                if kind != XK_CHK() {
                    c.s.w[i] = 0
                    c.s.f[i] = XR_FUSE() + xk_of(kind)
                }
                return false
            }
        }
        c.sel.last = if test { c.p.cnt + 1 } else { 0 }
        return false
    }
    // The sticky flag is the only register that is written more than once
    if (f & XR_D()) != 0 && c.s.d[i] == c.sel.qc { c.sel.last = 0 }
    // Memory may change: a comparison that reads it counts no more
    if kind == XK_DEFS() || ((f & XR_MEM()) != 0 && (f & (XR_N() + XR_IMM())) != 0) { c.sel.last = 0 }
    return false
}

// Appends an instruction in program order and keeps the spans: at most 15 instructions,
// a call with the values it returns stands alone, and so do all branches at the end of a block
fn xi_put(mut c: X64, i: int) {
    let kind = xi_kind(c.s.f[i])
    if xi_again(c, i, kind) { return }
    let call = kind == XK_CALL()
    let b = c.sp.block.d[c.sp.cnt - 1]
    let have = c.sp.n.d[c.sp.cnt - 1]
    let group = i + 1 == c.chain.d[b] && have + i + 1 - c.sel.lo > SPAN_SIZE()
    if (call && have > 0) || c.sp.full == 1 || have == SPAN_SIZE() || group { xspan_new(c, b) }
    xi_take(c, i)
    c.sp.n.d[c.sp.cnt - 1] += 1
    c.sp.full = 0
    if call {
        c.sp.full = 1
        // The registers of the results are free after the next instruction
        if c.s.up[i] == 0 && i > c.sel.lo {
            if xi_kind(c.s.f[i - 1]) == XK_DEFS() && c.s.up[i - 1] == 0 { c.sp.full = 2 }
        }
    } else if kind == XK_DEFS() && c.p.cnt > 1 {
        if xi_kind(c.p.f[c.p.cnt - 2]) == XK_CALL() && c.sp.n.d[c.sp.cnt - 1] == 2 { c.sp.full = 1 }
    }
}

fn xspan_new(mut c: X64, b: int) {
    ints_push(c.sp.at, c.p.cnt)
    ints_push(c.sp.n, 0)
    ints_push(c.sp.block, b)
    c.sp.cnt += 1
    c.sp.full = 0
}

fn xi_order(mut c: X64) {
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
        xspan_new(c, b)
        c.sel.lo = c.b.lo.d[b]
        c.sel.last = 0
        mut i = c.b.hi.d[b] - 1
        while i >= c.b.lo.d[b] {
            if (c.s.f[i] & XFLOATS()) == 0 {
                xi_above(c, i)
                xi_put(c, i)
            }
            i -= 1
        }
        ints_push(c.b.spn, c.sp.cnt - first)
        b += 1
    }
}

// ---- a function -----------------------------------------------------------------------------------------------------
fn xl_reset(mut c: X64) {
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
    c.lit.n = 0
    c.sel.calls = 0
    c.sel.qc = 0
    mut i = 0
    while i < 256 {
        c.k.head[i] = 0
        i += 1
    }
    ints_fill(c.k.bhead, c.b.n, 0)
    ints_fill(c.b.lo, c.b.n, 0)
    ints_fill(c.b.hi, c.b.n, 0)
    ints_fill(c.chain, c.b.n, 0)
}

// Function f of the module as machine instructions with virtual registers, in c.p and c.sp
fn xl_function(mut c: X64, mut m: Ir, f: int) {
    xb_build(c, m, f)
    xl_reset(c)
    c.sel.fun = f
    xl_count_uses(c, m)
    xl_params(c, m, f)
    xl_phis(c, m)
    mut b = c.b.nrir - 1
    while b >= 0 {
        xl_block(c, m, b)
        b -= 1
    }
    // The blocks of edges come last: only now it is known which constants they hold
    b = c.b.nrir
    while b < c.b.n {
        xl_enter(c, m, b)
        xem(c, 0, xk_of(XK_JMP()), NONE(), NONE(), NONE(), NONE())
        c.sel.term = c.s.cnt - 1
        xconst_close(c)
        c.b.hi.d[b] = c.s.cnt
        b += 1
    }
    xi_order(c)
}
