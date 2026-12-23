// From a loop to a kernel: cuts the body of `par(gpu) for` out of the RIR of the function around it. Contract: docs/gpu.md
//
//   mut o = gpu_out_new()
//   gpu_out(o, m, f, first, end, dims, name)   function f; its blocks first..end-1 were made for the loop, which goes through dims ranges.
//                                              The module gets the function name(i64 x, i64 y, i64 z, i64 env). Row of the function,
//                                              -1 = o.msg says why not. The loop itself stays as it is
//   gpu_out_fields(o, m, k)                    which fields are addresses, which memory is read and written; afterwards o.how
//   gpu_out_table(o, ks, k)                    adds the kernel to the table of gpu_blob.r
//
// What the lowering writes for a loop is a header with one phi, the number of the round, and a comparison with the end; a loop over several ranges
// is such a loop inside of the other, with nothing between them. Only the innermost body becomes the kernel. Values from around the loop are fields
// of 8 bytes in the environment, in the order of o.src; constants and addresses of read-only data are made again. The body reaches the head of a
// list through an address on the stack, which a card cannot follow: what stands at a fixed place there and is not written in the loop
// is read before the launch and becomes a field too (o.at = its offset, -1 = the value itself).

struct GpuOut {
    g: Cfg,
    busy: Ints,                         // slot of the function: 1 = more than a region that stays empty
    shared: Ints,                       // slot: 1 = it is used outside of the round too, 2 = only made empty there
    val: Ints, blk: Ints,               // value and block of the loop to its copy, -1 = none
    mark: Ints,                         // block: 1 = in the loop, 2 = in the innermost body
    list: Ints,                         // blocks of the body in the order of the flow
    src: Ints, at: Ints, how: Ints,     // fields: value outside, offset or -1; how: 1 = an address, 2 = read, 4 = written
    wish: Ints,                         // loads of the expanded kernel that give an address and do not read the environment
    from: Ints, to: Ints, phi: Ints,    // ranges, the outer one first: values of the ends, the phi in the header
    todo: Ints,
    f: int, entry: int, env: int, msg: Bytes, bad: bool,
    stored: bool, fresh: bool, dry: bool, again: bool, seen: Ints           // an address of the kernel comes from memory; it takes memory
}
fn gpu_out_new() -> GpuOut {
    return GpuOut { g: cfg_new(), busy: ints_new(1024), shared: ints_new(1024), val: ints_new(1024), blk: ints_new(256), mark: ints_new(256), list: ints_new(64), src: ints_new(16), at: ints_new(16), how: ints_new(16),
                    wish: ints_new(8), from: ints_new(4), to: ints_new(4), phi: ints_new(4), todo: ints_new(64), f: 0, entry: 0, env: 0, msg: bytes_new(200), bad: false, stored: false, fresh: false, dry: false, again: false, seen: ints_new(16) }
}

fn gk_fail(mut o: GpuOut, what: str) {
    if o.bad { return }
    o.bad = true
    o.msg.n = 0
    put_str(o.msg, what)
}

// The first header of a loop in the order of the flow among the blocks with this mark, except `not`
fn gk_header(o: GpuOut, m: Ir, mark: int, not: int) -> int {
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        if o.mark.d[b] != mark || b == not { continue }
        for k in irange(0, n_preds(o.g, b)) {
            let p = pred_at(o.g, b, k)
            if o.mark.d[p] == mark && dominates(o.g, b, p) { return b }
        }
    }
    return 0 - 1
}

// Marks the loop of header h: all blocks from which its jumps back are reached without going through h
fn gk_loop(mut o: GpuOut, h: int, was: int, mark: int) {
    o.mark.d[h] = mark
    o.todo.n = 0
    for k in irange(0, n_preds(o.g, h)) { let p = pred_at(o.g, h, k) ; if o.g.num.d[p] >= 0 && dominates(o.g, h, p) { ints_push(o.todo, p) } }
    while o.todo.n > 0 {
        let b = ints_pop(o.todo)
        if o.mark.d[b] != was { continue }
        o.mark.d[b] = mark
        for k in irange(0, n_preds(o.g, b)) { ints_push(o.todo, pred_at(o.g, b, k)) }
    }
}

// Range of the loop with header h: its phi, first number, end
fn gk_range(mut o: GpuOut, m: Ir, h: int, mark: int) {
    let i = m.blk.first[h]
    if m.ins.op[i] != O_PHI() || m.ins.b[i] != 2 { gk_fail(o, "this loop has a form that is no range a..b; write `for i in a..b`") ; return }
    if m.ins.op[m.ins.nx[i]] == O_PHI() { gk_fail(o, "the rounds hand something on: a total or a variable from outside that changes; let every round write its value into an array and add them behind the loop") ; return }
    let t = m.blk.last[h]
    let c = m.ins.a[t]
    if m.ins.op[t] != O_BR() { gk_fail(o, "this loop has a form that is no range a..b; write `for i in a..b`") ; return }
    if m.ins.op[c] != O_ICMP() || (m.ins.k[c] & 255) != C_LT() || m.ins.a[c] != i || o.mark.d[m.ins.b[t]] != mark || o.mark.d[m.ins.c[t]] == mark {
        gk_fail(o, "this loop has a form that is no range a..b; write `for i in a..b`")
        return
    }
    mut first = 0 - 1
    mut next = 0 - 1
    for k in irange(0, 2) {
        let p = m.pool.d[m.ins.a[i] + 2 * k]
        if o.mark.d[p] == mark { next = m.pool.d[m.ins.a[i] + 2 * k + 1] } else { first = m.pool.d[m.ins.a[i] + 2 * k + 1] }
    }
    if first < 0 || next < 0 { gk_fail(o, "this loop has a form that is no range a..b; write `for i in a..b`") ; return }
    let one = m.ins.b[next]
    if m.ins.op[next] != O_ADD() || m.ins.a[next] != i || one < 0 { gk_fail(o, "the number of the round does not grow by one") ; return }
    if m.ins.op[one] != O_CONST() || m.ins.x[one] != 1 { gk_fail(o, "the number of the round does not grow by one") ; return }
    ints_push(o.phi, i)
    ints_push(o.from, first)
    ints_push(o.to, m.ins.b[c])
}

fn gpu_out(mut o: GpuOut, mut m: Ir, f: int, first: int, end: int, dims: int, name: int) -> int {
    o.bad = false
    o.stored = false
    o.fresh = false
    o.src.n = 0 ; o.at.n = 0 ; o.how.n = 0
    o.from.n = 0 ; o.to.n = 0 ; o.phi.n = 0 ; o.list.n = 0
    cfg_build(o.g, m, f)
    ints_fill(o.mark, m.blk.n, 0)
    for b in irange(first, end) { if m.blk.fun[b] == f { if o.g.num.d[b] >= 0 { o.mark.d[b] = 3 } } }
    mut h = gk_header(o, m, 3, 0 - 1)
    if h < 0 { gk_fail(o, "no round of this loop can run") ; return 0 - 1 }
    gk_loop(o, h, 3, 1)
    gk_range(o, m, h, 1)
    for d in irange(1, dims) {
        if o.bad { return 0 - 1 }
        h = gk_header(o, m, 1, h)
        if h < 0 { gk_fail(o, "the ranges of this loop do not stand directly inside of each other") ; return 0 - 1 }
        // The range around it keeps the mark 4: only plain computations may stand there
        for b in irange(first, end) { if o.mark.d[b] == 1 { o.mark.d[b] = 4 } }
        gk_loop(o, h, 4, 1)
        gk_range(o, m, h, 1)
    }
    if o.bad { return 0 - 1 }
    o.mark.d[h] = 4
    for i in irange(0, o.g.order.n) { let b = o.g.order.d[i] ; if o.mark.d[b] == 1 { ints_push(o.list, b) } }
    gk_regions(o, m, f)
    gk_plain(o, m)
    if o.bad { return 0 - 1 }
    return gk_copy(o, m, h, name)
}

// Regions that only a failing assert would use, or nobody. What such a way does with them does not count
fn gk_regions(mut o: GpuOut, m: Ir, f: int) {
    ints_fill(o.busy, m.ins.n, 0)
    ints_fill(o.shared, m.ins.n, 0)
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        if o.mark.d[b] != 1 && o.mark.d[b] != 4 { if gk_ends(o, m, b) { continue } }
        mut v = m.blk.first[b]
        while v >= 0 {
            for k in irange(0, n_uses(m, v)) {
                let u = use_at(m, v, k)
                if u < 0 { continue }
                if m.ins.op[u] != O_SLOT() { continue }
                let idle = gir_idle(m, v, k)
                if !idle { o.busy.d[u] = 1 }
                if o.mark.d[b] != 1 && o.shared.d[u] != 1 { o.shared.d[u] = if idle { 2 } else { 1 } }
            }
            v = m.ins.nx[v]
        }
    }
}
fn gk_idle(o: GpuOut, m: Ir, v: int) -> bool {
    let base = gir_base(m, v)
    if base < 0 || v >= o.busy.n { return false }
    return m.ins.op[base] == O_SLOT() && o.busy.d[base] == 0
}

// Nothing happens between the ranges, and no round leaves the loop
fn gk_plain(mut o: GpuOut, m: Ir) {
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        if o.mark.d[b] != 4 { continue }
        mut v = m.blk.first[b]
        while v >= 0 {
            if (m.ops.flags[m.ins.op[v]] & 2) != 0 && !is_term(m, v) && !gk_idle(o, m, v) { gk_fail(o, "something happens between the ranges of this loop") }
            v = m.ins.nx[v]
        }
    }
    for i2 in irange(0, o.list.n) {
        let b2 = o.list.d[i2]
        for k in irange(0, n_succ(m, b2)) { let s = succ_at(m, b2, k) ; if o.mark.d[s] != 1 && o.mark.d[s] != 4 && !gk_ends(o, m, s) { gk_fail(o, "a round leaves the loop; rounds that run at the same time cannot do that") } }
    }
}

// Does every way from block s end the task? That is an assert with a text, or panic. In the kernel it becomes a check that fails; its text would have to be
// put together there, so the message has only the place
fn gk_ends(mut o: GpuOut, m: Ir, s: int) -> bool {
    mut seen = ints_new(16)
    ints_push(seen, s)
    mut i = 0
    while i < seen.n {
        let b = seen.d[i]
        i += 1
        if o.mark.d[b] == 1 || o.mark.d[b] == 4 || seen.n > 200 { return false }
        let op = m.ins.op[m.blk.last[b]]
        if op == O_UNREACH() { continue }
        if op == O_RET() { return false }
        for k in irange(0, n_succ(m, b)) {
            let t = succ_at(m, b, k)
            mut new = true
            for j in irange(0, seen.n) { if seen.d[j] == t { new = false } }
            if new { ints_push(seen, t) }
        }
    }
    return true
}
// Blocks of the kernel that stand for such ways
fn gk_stops(mut o: GpuOut, mut m: Ir) {
    for i in irange(0, o.list.n) {
        let b = o.list.d[i]
        for k in irange(0, n_succ(m, b)) {
            let s = succ_at(m, b, k)
            if o.mark.d[s] == 1 || o.mark.d[s] == 4 || o.blk.d[s] >= 0 { continue }
            let to = blk_new(m)
            blk_place(m, to)
            ints_upto(o.blk, m.blk.n)
            o.blk.d[s] = to
            gpu_stop(m, to, gpu_stop_site(m, s))
        }
    }
}
fn ints_upto(mut v: Ints, n: int) { while v.n <= n { ints_push(v, 0 - 1) } }

fn gk_copy(mut o: GpuOut, mut m: Ir, h: int, name: int) -> int {
    let params = m.pool.n
    for i in irange(0, 4) { ints_push(m.pool, T_I64()) }
    o.f = fun_new(m, name, params, 4, m.pool.n, 0, 0)
    ints_fill(o.val, m.ins.n, 0 - 1)
    ints_fill(o.blk, m.blk.n + o.list.n + 8, 0 - 1)
    o.entry = blk_new(m)
    blk_place(m, o.entry)
    m.cur = o.entry
    mut par = ints_new(4)
    for p in irange(0, 4) { ints_push(par, emit(m, O_PARAM(), T_I64(), 0 - 1, 0 - 1, 0 - 1, p, 0)) }
    o.env = par.d[3]
    for i2 in irange(0, o.list.n) {
        let nb = blk_new(m)
        blk_place(m, nb)
        o.blk.d[o.list.d[i2]] = nb
    }
    let done = blk_new(m)
    blk_place(m, done)
    o.blk.d[h] = done
    gk_stops(o, m)
    // The innermost range is x
    let dims = o.phi.n
    for d in irange(0, dims) {
        let axis = dims - 1 - d
        let start = o.from.d[d]
        mut i3 = par.d[axis]
        if m.ins.op[start] != O_CONST() || m.ins.x[start] != 0 { i3 = ir_bin(m, O_ADD(), T_I64(), i3, gk_outer(o, m, start, 0)) }
        o.val.d[o.phi.d[d]] = i3
    }
    let from = m.ins.n
    for i4 in irange(0, o.list.n) {
        let b = o.list.d[i4]
        mut v = m.blk.first[b]
        while v >= 0 {
            if gk_idle(o, m, v) {
                // Such a record holds nothing
                if m.ins.op[v] == O_LOAD() { m.cur = o.entry ; o.val.d[v] = emit(m, O_CONST(), T_I64(), 0 - 1, 0 - 1, 0 - 1, 0, 0) }
            } else { o.val.d[v] = gk_ins(o, m, v, o.blk.d[b]) }
            v = m.ins.nx[v]
        }
    }
    let last = m.ins.n
    for nv in irange(from, last) {
        for k in irange(0, n_uses(m, nv)) {
            let u = use_at(m, nv, k)
            if u >= 0 { set_use(m, nv, k, gk_outer(o, m, u, 0)) }
        }
        if o.bad { return 0 - 1 }
    }
    gk_heads(o, m, from, last)
    m.cur = o.entry
    ir_jmp(m, o.blk.d[gk_inside(o, m, h)])
    m.cur = done
    emit(m, O_RET(), T_NONE(), m.pool.n, 0, 0 - 1, 0, 0)
    return if o.bad { 0 - 1 } else { o.f }
}
fn gk_inside(o: GpuOut, m: Ir, h: int) -> int { return m.ins.b[m.blk.last[h]] }

// A copy whose operands are still those of the loop
fn gk_ins(mut o: GpuOut, mut m: Ir, v: int, nb: int) -> int {
    let op = m.ins.op[v]
    m.pos = m.ins.pos[v]
    let nv = ins_free(m, op, m.ins.ty[v], m.ins.a[v], m.ins.b[v], m.ins.c[v], m.ins.x[v], m.ins.k[v])
    ins_link_last(m, nv, nb)
    if op == O_PHI() {
        let at = gpu_copy_list(m, m.ins.a[v], 2 * m.ins.b[v])
        m.ins.a[nv] = at
        for i in irange(0, m.ins.b[v]) { m.pool.d[at + 2 * i] = o.blk.d[m.pool.d[at + 2 * i]] }
    } else if op == O_CALL() || op == O_CALLP() || op == O_CALLX() || op == O_RET() {
        let at2 = gpu_copy_list(m, m.ins.a[v], m.ins.b[v])
        m.ins.a[nv] = at2
    } else if op == O_BR() {
        m.ins.b[nv] = o.blk.d[m.ins.b[v]]
        m.ins.c[nv] = o.blk.d[m.ins.c[v]]
    } else if op == O_JMP() {
        m.ins.b[nv] = o.blk.d[m.ins.b[v]]
    } else if op == O_SWITCH() {
        let at3 = gpu_copy_list(m, m.ins.b[v], 2 * m.ins.x[v])
        m.ins.b[nv] = at3
        m.ins.c[nv] = o.blk.d[m.ins.c[v]]
        for i2 in irange(0, m.ins.x[v]) { m.pool.d[at3 + 2 * i2 + 1] = o.blk.d[m.pool.d[at3 + 2 * i2 + 1]] }
    }
    return nv
}

// The value that stands for u in the kernel
fn gk_outer(mut o: GpuOut, mut m: Ir, u: int, depth: int) -> int {
    if o.val.d[u] >= 0 { return o.val.d[u] }
    let op = m.ins.op[u]
    m.cur = o.entry
    m.pos = 0
    mut v = 0 - 1
    // An array or structure of the round itself: the function around keeps it in its frame, the kernel in its own
    if op == O_SLOT() && o.shared.d[u] != 1 {
        v = emit(m, O_SLOT(), T_I64(), 0 - 1, 0 - 1, 0 - 1, m.ins.x[u], m.ins.k[u])
        if o.shared.d[u] == 2 { let zero = ir_const(m, T_I64(), 0) ; let size = ir_const(m, T_I64(), m.ins.x[u]) ; emit(m, O_MFILL(), T_NONE(), v, zero, size, 0, 0) }
    } else if op == O_CONST() || op == O_UNDEF() || op == O_ADDR() { v = emit(m, op, m.ins.ty[u], 0 - 1, 0 - 1, 0 - 1, m.ins.x[u], m.ins.k[u]) }
    else if o.mark.d[m.ins.blk[u]] == 4 && depth < 100 && op != O_PHI() && op != O_LOAD() {
        // Computed between the ranges
        let x = m.ins.a[u]
        let y = m.ins.b[u]
        let z = m.ins.c[u]
        let a = if n_uses(m, u) > 0 { gk_outer(o, m, x, depth + 1) } else { x }
        let b = if n_uses(m, u) > 1 { gk_outer(o, m, y, depth + 1) } else { y }
        let c = if n_uses(m, u) > 2 { gk_outer(o, m, z, depth + 1) } else { z }
        m.cur = o.entry
        v = emit(m, op, m.ins.ty[u], a, b, c, m.ins.x[u], m.ins.k[u])
    } else { v = gk_field(o, m, u, 0 - 1, m.ins.ty[u]) }
    o.val.d[u] = v
    return v
}

fn gk_format(ty: int) -> int { return if ty == T_I32() { M_U32() } else if ty == T_F32() { M_F32() } else if ty == T_F64() { M_F64() } else { M_I64() } }

fn gk_field(mut o: GpuOut, mut m: Ir, u: int, at: int, ty: int) -> int {
    if ty == T_V() { gk_fail(o, "the loop uses a vector from outside; use its numbers one by one") }
    let i = ints_push(o.src, u)
    ints_push(o.at, at)
    ints_push(o.how, 0)
    m.cur = o.entry
    return ir_load(m, ty, o.env, 0 - 1, 8 * i, gk_format(ty))
}

// Loads of heads on the stack of the function around become fields
fn gk_heads(mut o: GpuOut, mut m: Ir, from: int, last: int) {
    let fields = o.src.n
    for i in irange(0, fields) {
        let u = o.src.d[i]
        if o.at.d[i] >= 0 || m.ins.op[u] != O_SLOT() && m.ins.op[u] != O_PARAM() { continue }
        let v = o.val.d[u]
        for w in irange(from, last) {
            if m.ins.op[w] != O_LOAD() || m.ins.a[w] != v || m.ins.b[w] >= 0 || (m.ins.k[w] & 15) != M_I64() { continue }
            // A place behind a parameter is there for certain only when every round begins with reading it
            if m.ins.op[u] == O_PARAM() && !gk_early(o, m, w) { continue }
            if gk_written(m, from, last, v, m.ins.x[w]) { continue }
            mut to = 0 - 1
            for j in irange(0, o.src.n) { if o.src.d[j] == u && o.at.d[j] == m.ins.x[w] { to = o.how.d[j] } }
            if to < 0 {
                to = gk_field(o, m, u, m.ins.x[w], T_I64())
                o.how.d[o.src.n - 1] = to            // the value for now, gpu_out_fields fills in the rest
            }
            // The load becomes an addition of nothing, which gpu_tidy takes away
            m.cur = o.entry
            let zero = ir_const(m, T_I64(), 0)
            m.ins.op[w] = O_ADD()
            m.ins.a[w] = to
            m.ins.b[w] = zero
            m.ins.x[w] = 0
            m.ins.k[w] = 0
        }
    }
}
fn gk_early(o: GpuOut, m: Ir, w: int) -> bool {
    if m.ins.blk[w] != o.blk.d[o.list.d[0]] { return false }
    mut v = m.ins.pv[w]
    while v >= 0 {
        if (m.ops.flags[m.ins.op[v]] & 32) != 0 || (m.ops.flags[m.ins.op[v]] & 2) != 0 { return false }
        v = m.ins.pv[v]
    }
    return true
}
// May the loop change the 8 bytes at v + at? Calls that get the address may do anything with it
fn gk_written(m: Ir, from: int, last: int, v: int, at: int) -> bool {
    for w in irange(from, last) {
        let op = m.ins.op[w]
        if op == O_STORE() {
            if m.ins.a[w] == v && (m.ins.b[w] >= 0 || m.ins.x[w] > at - 16 && m.ins.x[w] < at + 8) { return true }
        } else if op == O_ADD() && m.ins.a[w] == v { return true }
        else if op != O_LOAD() { for k in irange(0, n_uses(m, w)) { if use_at(m, w, k) == v { return true } } }
    }
    return false
}

// ---- what the fields are ------------------------------------------------------------------------------------------------------------
// k = the kernel with all calls expanded (gpu_expand). Addresses are found from the accesses backwards
fn gpu_out_fields(mut o: GpuOut, m: Ir, k: Gpu) {
    o.wish.n = 0
    for i in irange(0, o.how.n) { o.how.d[i] = 0 }
    ints_fill(o.val, m.ins.n, 0)
    o.todo.n = 0
    mut b = m.fun.first[k.f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let op = m.ins.op[v]
            if op == O_CALLX() { if gk_takes(m, m.ins.x[v]) { gk_fail(o, "a round takes memory") ; o.fresh = true } }
            if op == O_LOAD() { gk_mark(o, m.ins.a[v], 3) }
            if op == O_STORE() || op == O_MCOPY() || op == O_MFILL() || op == O_ASTORE() { gk_mark(o, m.ins.a[v], 5) }
            if op == O_MCOPY() { gk_mark(o, m.ins.b[v], 3) }
            if op == O_ALOAD() { gk_mark(o, m.ins.a[v], 3) }
            if op >= O_AADD() && op <= O_ACAS() { gk_mark(o, m.ins.a[v], 7) }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    while o.todo.n > 0 {
        let u = ints_pop(o.todo)
        let w = o.val.d[u]
        let op2 = m.ins.op[u]
        if op2 == O_PHI() { for i2 in irange(0, m.ins.b[u]) { gk_mark(o, use_at(m, u, i2), w) } }
        else if op2 == O_SELECT() { gk_mark(o, m.ins.b[u], w) ; gk_mark(o, m.ins.c[u], w) }
        else if op2 == O_ADD() || op2 == O_SUB() {
            let a = m.ins.a[u]
            // The base stands in front, unless it is plainly a number
            let number = m.ins.op[a] == O_CONST() || m.ins.op[a] == O_MUL() || m.ins.op[a] == O_SHL()
            gk_mark(o, if number && op2 == O_ADD() { m.ins.b[u] } else { a }, w)
        } else if op2 == O_LOAD() {
            let p = m.ins.a[u]
            let field = m.ins.x[u] / 8
            if m.ins.op[p] == O_PARAM() && m.ins.b[u] < 0 && field >= 0 && field < o.how.n { o.how.d[field] = bor(o.how.d[field], w) }
            else if gk_frame(m, p) < 0 { ints_push(o.wish, u) } else { gk_through(o, m, k, u, w) }
        }
    }
}
fn gk_takes(m: Ir, name: int) -> bool { return name_is(m.names, name, "rt_region_more") || name_is(m.names, name, "rt_region_big") || name_is(m.names, name, "rt_region_grow") }
// The array or structure in the frame of the round that p points into, -1 = it lies elsewhere
fn gk_frame(m: Ir, p0: int) -> int {
    mut p = p0
    for i in irange(0, 100) {
        if m.ins.op[p] == O_SLOT() { return p }
        if m.ins.op[p] != O_ADD() { return 0 - 1 }
        p = m.ins.a[p]
    }
    return 0 - 1
}
// Where in it, -1 = that depends on a number
fn gk_frame_at(m: Ir, p0: int, off0: int, index: int) -> int {
    if index >= 0 { return 0 - 1 }
    mut p = p0
    mut off = off0
    while m.ins.op[p] == O_ADD() {
        if m.ins.op[m.ins.b[p]] != O_CONST() { return 0 - 1 }
        off += m.ins.x[m.ins.b[p]]
        p = m.ins.a[p]
    }
    return off
}
// Load u gives an address that the round has put into its frame before: what was stored there is an address too
fn gk_through(mut o: GpuOut, m: Ir, k: Gpu, u: int, w: int) {
    let s = gk_frame(m, m.ins.a[u])
    let at = gk_frame_at(m, m.ins.a[u], m.ins.x[u], m.ins.b[u])
    mut b = m.fun.first[k.f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let op = m.ins.op[v]
            if op == O_STORE() && (m.ins.k[v] & 15) == M_I64() {
                if gk_frame(m, m.ins.a[v]) == s {
                    let to = gk_frame_at(m, m.ins.a[v], m.ins.x[v], m.ins.b[v])
                    if at < 0 || to < 0 || at == to { gk_mark(o, m.ins.c[v], w) }
                }
            } else if op == O_MCOPY() {
                if gk_frame(m, m.ins.a[v]) == s {
                    // Copied from memory where nobody translates an address
                    let from = gk_frame_at(m, m.ins.a[v], 0, 0 - 1)
                    let size = m.ins.c[v]
                    let n = if m.ins.op[size] == O_CONST() { m.ins.x[size] } else { 1 << 40 }
                    if at < 0 || from < 0 || at >= from && at < from + n { ints_push(o.wish, u) }
                }
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
}
fn gk_mark(mut o: GpuOut, u: int, how: int) {
    if u < 0 { return }
    let new = bor(o.val.d[u], how)
    if new == o.val.d[u] { return }
    o.val.d[u] = new
    ints_push(o.todo, u)
}

fn gpu_out_table(o: GpuOut, mut ks: GpuKernels, k: int) {
    gpu_kernel_add(ks, k, 0, 0)
    for i in irange(0, o.src.n) { gpu_kernel_field(ks, 8 * i, 0, o.how.d[i] & 1) }
    if o.src.n == 0 { gpu_kernel_field(ks, 0, 0, 0) }
}
