// Where a program waits for the GPU. Contract: spec 6.5 "Order", docs/gpu.md
//
//   gpu_waits(m, seen)     behind gpu_starts, which writes launches (rt_gpu_loop) and no waits. seen: pairs (slot of a frame, how) that kernels reach
//
// Launches that follow each other go together. The program waits in front of the first instruction that could see what a kernel writes, that could change
// what one still reads, or that does something outside of the program. Nobody can observe the difference: a kernel that fails wins over a later failure of
// the processor (rt_gpu_leave).
//
// For every function: is a launch pending here, forwards over the blocks. A function that launches may return while launches are pending when all its callers
// are known; they go on as if they had launched. A wait without anything pending costs less than a nanosecond, so entries assume the worst.

struct GpuWaits { g: Cfg, part: Ints, open: Ints, into: Ints, seen: Ints }    // part: function takes part, open: and may return with launches pending

fn gwt_calls(m: Ir, v: int) -> int { return if m.ins.op[v] == O_CALL() { fun_find(m, m.ins.x[v]) } else { 0 - 1 } }
fn gwt_named(m: Ir, v: int, s: str) -> bool { return m.ins.op[v] == O_CALLX() && name_is(m.names, m.ins.x[v], s) }

// The array or variable of the frame that p points into, -1 = another place
fn gwt_slot(m: Ir, p0: int) -> int {
    mut p = p0
    for i in irange(0, 100) {
        if p < 0 { return 0 - 1 }
        if m.ins.op[p] == O_SLOT() { return p }
        if m.ins.op[p] != O_ADD() { return 0 - 1 }
        p = m.ins.a[p]
    }
    return 0 - 1
}
// Memory at p: may the processor touch it while kernels run? What they only read of a frame was copied when they were launched, up to 64 KB
fn gwt_quiet(w: GpuWaits, m: Ir, p: int, write: bool) -> bool {
    let s = gwt_slot(m, p)
    if s < 0 { return false }
    for i in irange(0, w.seen.n / 2) {
        if w.seen.d[2 * i] == s { if (w.seen.d[2 * i + 1] & 4) != 0 || write && m.ins.x[s] >= 65536 { return false } }
    }
    return true
}
// Does the processor need the results in front of v?
fn gwt_needs(w: GpuWaits, m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_LOAD() { return !gwt_quiet(w, m, m.ins.a[v], false) }
    if op == O_STORE() || op == O_MFILL() { return !gwt_quiet(w, m, m.ins.a[v], true) }
    if op == O_MCOPY() { return !gwt_quiet(w, m, m.ins.a[v], true) || !gwt_quiet(w, m, m.ins.b[v], false) }
    if op == O_CALL() { let f = gwt_calls(m, v) ; return if f < 0 { true } else { w.part.d[f] == 0 } }
    if op == O_CALLX() { return !gwt_named(m, v, "rt_gpu_loop") && !gwt_named(m, v, "rt_gpu_status") }
    if op == O_RET() { return w.open.d[m.blk.fun[m.ins.blk[v]]] == 0 }
    if op == O_CHK() || op == O_CHKIDX() || op == O_PHI() || is_term(m, v) || op >= O_SADDT() && op <= O_UMULT() { return false }
    return (m.ops.flags[op] & 34) != 0
}
// Pending behind v when `now` was pending in front of it
fn gwt_after(w: GpuWaits, m: Ir, v: int, now: int) -> int {
    if gwt_named(m, v, "rt_gpu_loop") { return 1 }
    if gwt_named(m, v, "rt_gpu_status") { return 0 }
    if m.ins.op[v] == O_CALL() { let f = gwt_calls(m, v) ; if f >= 0 { if w.part.d[f] == 1 { return w.open.d[f] } } }
    return if now == 1 && gwt_needs(w, m, v) { 0 } else { now }
}

fn gpu_waits(mut m: Ir, seen: Ints) {
    mut w = GpuWaits { g: cfg_new(), part: ints_new(64), open: ints_new(64), into: ints_new(64), seen: ints_new(16) }
    for q in irange(0, seen.n) { ints_push(w.seen, seen.d[q]) }
    let funs = m.fun.n
    ints_fill(w.part, funs, 0)
    ints_fill(w.open, funs, 0)
    // Who calls whom, and whose address somebody takes
    mut calls = ints_new(256)
    mut called = ints_new(64)
    mut taken = ints_new(64)
    ints_fill(called, funs, 0)
    ints_fill(taken, funs, 0)
    for f in irange(0, funs) {
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                if gwt_named(m, v, "rt_gpu_loop") { w.part.d[f] = 1 }
                let to = gwt_calls(m, v)
                if to >= 0 { called.d[to] = 1 ; ints_push(calls, f) ; ints_push(calls, to) }
                if m.ins.op[v] == O_ADDR() { let at = fun_find(m, m.ins.x[v]) ; if at >= 0 { taken.d[at] = 1 } }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
    }
    mut more = true
    while more {
        more = false
        for i in irange(0, calls.n / 2) {
            if w.part.d[calls.d[2 * i + 1]] == 1 && w.part.d[calls.d[2 * i]] == 0 { w.part.d[calls.d[2 * i]] = 1 ; more = true }
        }
    }
    for f2 in irange(0, funs) { if w.part.d[f2] == 1 && called.d[f2] == 1 && taken.d[f2] == 0 && (m.fun.attr[f2] & A_EXPORT()) == 0 { w.open.d[f2] = 1 } }
    for f3 in irange(0, funs) { if w.part.d[f3] == 1 && m.fun.first[f3] >= 0 { gwt_function(w, m, f3) } }
}

fn gwt_function(mut w: GpuWaits, mut m: Ir, f: int) {
    cfg_build(w.g, m, f)
    ints_fill(w.into, m.blk.n, 0)
    w.into.d[m.fun.first[f]] = w.open.d[f]
    mut more = true
    while more {
        more = false
        for i in irange(0, w.g.order.n) {
            let b = w.g.order.d[i]
            mut now = w.into.d[b]
            mut v = m.blk.first[b]
            while v >= 0 {
                now = gwt_after(w, m, v, now)
                v = m.ins.nx[v]
            }
            if now == 0 { continue }
            for k in irange(0, n_succ(m, b)) { let s = succ_at(m, b, k) ; if w.into.d[s] == 0 { w.into.d[s] = 1 ; more = true } }
        }
    }
    for i2 in irange(0, w.g.order.n) {
        let b2 = w.g.order.d[i2]
        mut on = w.into.d[b2]
        mut u = m.blk.first[b2]
        while u >= 0 {
            let next = m.ins.nx[u]
            // The one in front of a launch whose failure is asked for (low_total.r)
            if gwt_named(m, u, "rt_gpu_wait") {
                if on == 0 { ins_remove(m, u) }
                on = 0
                u = next
                continue
            }
            if on == 1 && gwt_needs(w, m, u) {
                m.pos = m.ins.pos[u]
                let x = ins_free(m, O_CALLX(), T_NONE(), m.pool.n, 0, 0 - 1, name_of_str(m.names, "rt_gpu_wait"), 0)
                ins_link_before(m, x, u)
            }
            on = gwt_after(w, m, u, on)
            u = next
        }
    }
}
