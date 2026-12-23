// Changes to the RIR that pay only on this machine, made before instructions are chosen.
// The RIR stays valid: "tool_a64 pre FILE" prints it, and the interpreter can run that.
//
// Addresses in loops. An address counter * size + sum + offset is written with the parts
// that do not change in front of the loop. Where the accesses of a loop differ only in the
// offset, a pointer that moves with the counter takes the place of base and index: then
// neighbours go in pairs, and no register is needed for every offset.

struct Lin {                            // counter * coef * by + the sum of leaf * times + off
    iv: int, coef: int, by: int, off: int,
    leaf: Ints, times: Ints
}

// Accesses of a loop whose addresses differ in the offset only
struct Groups {
    iv: Ints, coef: Ints, by: Ints,
    leaf: Ints, times: Ints, nleaf: Ints, // rows of PRE_LEAVES()
    lo: Ints, hi: Ints,                 // offsets
    // Of the accesses that every round makes:
    count: Ints,
    more: Ints,                         // offsets other than the first one
    pairs: Ints,                        // neighbours that one instruction can load or store
    ptr: Ints                           // pointer or base that was made, + 1
}

struct Pre {
    g: Cfg,
    lin: Lin,
    gr: Groups,
    mark: Ints,                         // block: header of the loop that is looked at if it belongs to it
    seen: Ints,                         // instruction: header + 1 of the loop that has counted it
    body: Ints, back: Ints,             // blocks of the loop, those that lead back to the header
    counter: Ints,                      // phis that grow by the same amount every round
    acc: Ints,                          // rows of access, group, offset
    head: int, enter: int,              // header, and the block in front of it
    room: int,                          // registers for more pointers
    stepk: int, stepv: int,             // what a counter grows by: number + value (or -1)
    sum: SumOrder,
    way: Ways
}

fn PRE_LEAVES() -> int { return 3 }

fn pre_new() -> Pre {
    return Pre {
        g: cfg_new(),
        lin: Lin { iv: 0, coef: 0, by: 0, off: 0, leaf: ints_new(8), times: ints_new(8) },
        gr: Groups { iv: ints_new(32), coef: ints_new(32), by: ints_new(32), leaf: ints_new(96), times: ints_new(96), nleaf: ints_new(32), lo: ints_new(32), hi: ints_new(32), count: ints_new(32), more: ints_new(32), pairs: ints_new(32), ptr: ints_new(32) },
        mark: ints_new(64), seen: ints_new(64), body: ints_new(64), back: ints_new(16), counter: ints_new(16), acc: ints_new(64),
        head: 0, enter: 0, room: 0, stepk: 0, stepv: 0,
        sum: sum_new(), way: a64_ways_new()
    }
}

// ---- the loop ----------------------------------------------------------------------------
// Collects the blocks of the loop with header h. Only loops that are entered in one place are of use
fn pre_loop(mut p: Pre, m: Ir, h: int) -> bool {
    p.head = h
    p.enter = 0 - 1
    p.back.n = 0
    p.body.n = 0
    mut j = 0
    while j < n_preds(p.g, h) {
        let q = pred_at(p.g, h, j)
        if p.g.num.d[q] >= p.g.num.d[h] {
            if !dominates(p.g, h, q) { return false }
            ints_push(p.back, q)
        } else {
            if p.enter >= 0 { return false }
            p.enter = q
        }
        j += 1
    }
    if p.back.n == 0 || p.enter < 0 { return false }
    p.mark.d[h] = h
    ints_push(p.body, h)
    j = 0
    while j < p.back.n {
        pre_mark(p, p.back.d[j])
        j += 1
    }
    mut i = 1
    while i < p.body.n {
        let b = p.body.d[i]
        j = 0
        while j < n_preds(p.g, b) {
            pre_mark(p, pred_at(p.g, b, j))
            j += 1
        }
        i += 1
    }
    return true
}

fn pre_mark(mut p: Pre, b: int) {
    if p.mark.d[b] == p.head { return }
    p.mark.d[b] = p.head
    ints_push(p.body, b)
}

fn pre_inside(p: Pre, m: Ir, v: int) -> bool { return p.mark.d[m.ins.blk[v]] == p.head }

// What phi v gets on the way from block b
fn pre_from(m: Ir, v: int, b: int) -> int {
    mut i = 0
    while i < m.ins.b[v] {
        if m.pool.d[m.ins.a[v] + 2 * i] == b { return m.pool.d[m.ins.a[v] + 2 * i + 1] }
        i += 1
    }
    return 0 - 1
}

// Is `next` the counter v plus something that does not change in the loop?
fn pre_step(mut p: Pre, m: Ir, v: int, next: int) -> bool {
    p.stepk = 0
    p.stepv = 0 - 1
    mut r = next
    mut left = 16
    while r != v {
        let op = m.ins.op[r]
        if left == 0 || (op != O_ADD() && op != O_SUB()) { return false }
        if !pre_inside(p, m, r) { return false }
        let a = m.ins.a[r]
        let b = m.ins.b[r]
        if is_const(m, b) {
            let k = const_of(m, b)
            p.stepk = p.stepk + (if op == O_ADD() { k } else { 0 - k })
            r = a
        } else if op == O_ADD() && p.stepv < 0 && !pre_inside(p, m, b) {
            p.stepv = b
            r = a
        } else if op == O_ADD() && p.stepv < 0 && !pre_inside(p, m, a) {
            p.stepv = a
            r = b
        } else { return false }
        left -= 1
    }
    return true
}

// The counters of the loop, and how many registers its values need as it is
fn pre_counters(mut p: Pre, m: Ir) {
    p.counter.n = 0
    p.room = 22
    mut v = m.blk.first[p.head]
    while v >= 0 {
        if m.ins.op[v] == O_PHI() {
            if m.ins.ty[v] <= T_I64() { p.room -= 1 }
            if m.ins.ty[v] == T_I64() && p.counter.n < 16 {
                mut good = true
                mut j = 0
                while j < p.back.n {
                    if !pre_step(p, m, v, pre_from(m, v, p.back.d[j])) { good = false }
                    j += 1
                }
                if good { ints_push(p.counter, v) }
            }
        }
        v = m.ins.nx[v]
    }
    mut i = 0
    while i < p.body.n {
        v = m.blk.first[p.body.d[i]]
        while v >= 0 {
            let op = m.ins.op[v]
            if op >= O_CALL() && op <= O_CALLX() && p.room > 0 { p.room = min2(p.room, 8) }
            mut u = n_uses(m, v) - 1
            while u >= 0 {
                let x = use_at(m, v, u)
                if x >= 0 {
                    if m.ins.ty[x] <= T_I64() && m.ins.op[x] != O_CONST() && p.seen.d[x] != p.head + 1 {
                        p.seen.d[x] = p.head + 1
                        if !pre_inside(p, m, x) { p.room -= 1 }
                    }
                }
                u -= 1
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// ---- sums --------------------------------------------------------------------------------------
fn pre_find(v: Ints, x: int) -> int {
    mut i = 0
    while i < v.n {
        if v.d[i] == x { return i }
        i += 1
    }
    return 0 - 1
}

fn lin_leaf(mut p: Pre, v: int, times: int) -> bool {
    let i = pre_find(p.lin.leaf, v)
    if i >= 0 {
        p.lin.times.d[i] = p.lin.times.d[i] + times
        return true
    }
    if p.lin.leaf.n == PRE_LEAVES() { return false }
    ints_push(p.lin.leaf, v)
    ints_push(p.lin.times, times)
    return true
}

// Adds v * times to p.lin; false when the address does not have the form that is wanted
fn lin_add(mut p: Pre, m: Ir, v: int, times: int, deep: int) -> bool {
    if is_const(m, v) {
        p.lin.off = p.lin.off + const_of(m, v) * times
        return true
    }
    if !pre_inside(p, m, v) { return lin_leaf(p, v, times) }
    if m.ins.op[v] == O_PHI() {
        if pre_find(p.counter, v) < 0 || p.lin.by >= 0 || (p.lin.iv >= 0 && p.lin.iv != v) { return false }
        p.lin.iv = v
        p.lin.coef = p.lin.coef + times
        return true
    }
    if deep == 0 { return false }
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op == O_ADD() || op == O_SUB() {
        if !lin_add(p, m, a, times, deep - 1) { return false }
        return lin_add(p, m, b, if op == O_ADD() { times } else { 0 - times }, deep - 1)
    }
    if op == O_SHL() && is_const(m, b) { return lin_add(p, m, a, times << (const_of(m, b) & 63), deep - 1) }
    if op != O_MUL() { return false }
    if is_const(m, b) { return lin_add(p, m, a, times * const_of(m, b), deep - 1) }
    if !pre_inside(p, m, b) { return lin_times(p, m, a, b, times) }
    if !pre_inside(p, m, a) { return lin_times(p, m, b, a, times) }
    return false
}

// Adds (counter + number) * by * times
fn lin_times(mut p: Pre, m: Ir, v: int, by: int, times: int) -> bool {
    if p.lin.iv >= 0 { return false }
    mut x = v
    if (m.ins.op[x] == O_ADD() || m.ins.op[x] == O_SUB()) && is_const(m, m.ins.b[x]) {
        let k = const_of(m, m.ins.b[x])
        if !lin_leaf(p, by, if m.ins.op[x] == O_ADD() { k * times } else { 0 - k * times }) { return false }
        x = m.ins.a[x]
    }
    if pre_find(p.counter, x) < 0 { return false }
    p.lin.iv = x
    p.lin.coef = times
    p.lin.by = by
    return true
}

// The address of access v in p.lin
fn pre_address(mut p: Pre, m: Ir, v: int) -> bool {
    p.lin.iv = 0 - 1
    p.lin.coef = 0
    p.lin.by = 0 - 1
    p.lin.off = m.ins.x[v]
    p.lin.leaf.n = 0
    p.lin.times.n = 0
    if !lin_add(p, m, m.ins.a[v], 1, 8) { return false }
    if m.ins.b[v] >= 0 {
        if !lin_add(p, m, m.ins.b[v], 1 << ((m.ins.k[v] >> 4) & 15), 8) { return false }
    }
    return p.lin.iv >= 0 && p.lin.coef != 0 && p.lin.off > 0 - (1 << 40) && p.lin.off < 1 << 40
}

// ---- groups --------------------------------------------------------------------------------------
fn pre_same(p: Pre, i: int) -> bool {
    if p.gr.iv.d[i] != p.lin.iv || p.gr.coef.d[i] != p.lin.coef || p.gr.by.d[i] != p.lin.by || p.gr.nleaf.d[i] != p.lin.leaf.n { return false }
    mut j = 0
    while j < p.lin.leaf.n {
        let row = i * PRE_LEAVES() + j
        let k = pre_find(p.lin.leaf, p.gr.leaf.d[row])
        if k < 0 { return false }
        if p.lin.times.d[k] != p.gr.times.d[row] { return false }
        j += 1
    }
    return true
}

fn pre_group(mut p: Pre) -> int {
    mut i = p.gr.iv.n - 1
    while i >= 0 {
        // Offsets have to stay in reach of one instruction
        if pre_same(p, i) && p.lin.off - p.gr.lo.d[i] < 4096 && p.gr.hi.d[i] - p.lin.off < 4096 {
            p.gr.lo.d[i] = min2(p.gr.lo.d[i], p.lin.off)
            p.gr.hi.d[i] = max2(p.gr.hi.d[i], p.lin.off)
            return i
        }
        i -= 1
    }
    ints_push(p.gr.coef, p.lin.coef)
    ints_push(p.gr.by, p.lin.by)
    ints_push(p.gr.nleaf, p.lin.leaf.n)
    ints_push(p.gr.lo, p.lin.off)
    ints_push(p.gr.hi, p.lin.off)
    ints_push(p.gr.count, 0)
    ints_push(p.gr.more, 0)
    ints_push(p.gr.pairs, 0)
    ints_push(p.gr.ptr, 0)
    i = 0
    while i < PRE_LEAVES() {
        ints_push(p.gr.leaf, if i < p.lin.leaf.n { p.lin.leaf.d[i] } else { 0 - 1 })
        ints_push(p.gr.times, if i < p.lin.leaf.n { p.lin.times.d[i] } else { 0 })
        i += 1
    }
    return ints_push(p.gr.iv, p.lin.iv)
}

// Compares access v at offset `off` with the earlier ones of its group
fn pre_neighbours(mut p: Pre, m: Ir, v: int, group: int, off: int) {
    let f = m.ins.k[v] & 15
    let size = 1 << mem_log(f)
    mut new = true
    mut pair = false
    mut i = 0
    while i < p.acc.n {
        if p.acc.d[i + 1] == group {
            let u = p.acc.d[i]
            let o = p.acc.d[i + 2]
            if o == off { new = false }
            else if (o - off == size || off - o == size) && m.ins.op[u] == m.ins.op[v] && (m.ins.k[u] & 15) == f && near_pairs(m, v) { pair = true }
        }
        i += 3
    }
    if new && pair { p.gr.pairs.d[group] += 1 }
    if new && p.gr.count.d[group] > 0 { p.gr.more.d[group] += 1 }
    p.gr.count.d[group] += 1
}

fn pre_accesses(mut p: Pre, m: Ir) {
    p.acc.n = 0
    p.gr.iv.n = 0
    p.gr.coef.n = 0
    p.gr.by.n = 0
    p.gr.leaf.n = 0
    p.gr.times.n = 0
    p.gr.nleaf.n = 0
    p.gr.lo.n = 0
    p.gr.hi.n = 0
    p.gr.count.n = 0
    p.gr.more.n = 0
    p.gr.pairs.n = 0
    p.gr.ptr.n = 0
    mut i = 0
    while i < p.body.n {
        let b = p.body.d[i]
        if p.g.header.d[b] == p.head {
            let always = dominates(p.g, b, p.back.d[0])
            mut v = m.blk.first[b]
            while v >= 0 {
                if (m.ins.op[v] == O_LOAD() || m.ins.op[v] == O_STORE()) && p.gr.iv.n < 32 && p.acc.n < 600 {
                    if pre_address(p, m, v) {
                        let g = pre_group(p)
                        if always { pre_neighbours(p, m, v, g, p.lin.off) }
                        ints_push(p.acc, v)
                        ints_push(p.acc, g)
                        ints_push(p.acc, p.lin.off)
                    }
                }
                v = m.ins.nx[v]
            }
        }
        i += 1
    }
}

// ---- new values ------------------------------------------------------------------------------------
// They are made at the end of block b
fn pre_ins(mut m: Ir, b: int, op: int, x: int, y: int) -> int {
    let v = ins_free(m, op, T_I64(), x, y, 0 - 1, 0, 0)
    ins_link_before(m, v, m.blk.last[b])
    m.ins.pos[v] = m.ins.pos[m.blk.last[b]]
    return v
}
fn pre_number(mut m: Ir, b: int, k: int) -> int {
    let v = pre_ins(m, b, O_CONST(), 0 - 1, 0 - 1)
    m.ins.x[v] = k
    return v
}
// -1 stands for nothing
fn pre_plus(mut m: Ir, b: int, x: int, y: int) -> int {
    if x < 0 { return y }
    if y < 0 { return x }
    return pre_ins(m, b, O_ADD(), x, y)
}
fn pre_mul(mut m: Ir, b: int, x: int, k: int) -> int {
    if k == 1 { return x }
    if is_const(m, x) { return pre_number(m, b, const_of(m, x) * k) }
    if k > 0 && (k & (k - 1)) == 0 { return pre_ins(m, b, O_SHL(), x, pre_number(m, b, ctz64(k))) }
    return pre_ins(m, b, O_MUL(), x, pre_number(m, b, k))
}

// The sum of the leaves of group g and a number, in front of the loop
fn pre_base(mut p: Pre, mut m: Ir, g: int, off: int) -> int {
    let b = p.enter
    mut sum = 0 - 1
    mut i = 0
    while i < p.gr.nleaf.d[g] {
        let row = g * PRE_LEAVES() + i
        if p.gr.times.d[row] != 0 { sum = pre_plus(m, b, sum, pre_mul(m, b, p.gr.leaf.d[row], p.gr.times.d[row])) }
        i += 1
    }
    if off != 0 || sum < 0 { sum = pre_plus(m, b, sum, pre_number(m, b, off)) }
    return sum
}

// x * coef * by of group g
fn pre_scaled(mut p: Pre, mut m: Ir, g: int, x: int) -> int {
    let b = p.enter
    let by = p.gr.by.d[g]
    let t = pre_mul(m, b, x, p.gr.coef.d[g])
    if by < 0 { return t }
    return pre_ins(m, b, O_MUL(), t, by)
}

// The pointer of group g: a phi that starts at the lowest address and moves with the counter
fn pre_pointer(mut p: Pre, mut m: Ir, g: int) -> int {
    let iv = p.gr.iv.d[g]
    let first = pre_from(m, iv, p.enter)
    let n = n_preds(p.g, p.head)
    let row = ints_push(m.pool, 0)
    ints_push(m.pool, 0)
    mut j = 1
    while j < n {
        ints_push(m.pool, 0)
        ints_push(m.pool, 0)
        j += 1
    }
    let v = ins_free(m, O_PHI(), T_I64(), row, n, 0 - 1, 0, 0)
    ins_link_before(m, v, m.blk.first[p.head])
    m.ins.pos[v] = m.ins.pos[iv]
    mut start = 0
    if is_const(m, first) && p.gr.by.d[g] < 0 { start = pre_base(p, m, g, p.gr.lo.d[g] + const_of(m, first) * p.gr.coef.d[g]) }
    else { start = pre_plus(m, p.enter, pre_base(p, m, g, p.gr.lo.d[g]), pre_scaled(p, m, g, first)) }
    j = 0
    while j < n {
        let q = pred_at(p.g, p.head, j)
        m.pool.d[row + 2 * j] = q
        m.pool.d[row + 2 * j + 1] = if q == p.enter { start } else { pre_next(p, m, g, q, v) }
        j += 1
    }
    return v
}

fn pre_next(mut p: Pre, mut m: Ir, g: int, q: int, v: int) -> int {
    let iv = p.gr.iv.d[g]
    // Block q may lead back twice
    let last = m.ins.pv[m.blk.last[q]]
    if last >= 0 {
        if m.ins.op[last] == O_ADD() && m.ins.a[last] == v { return last }
    }
    assert(pre_step(p, m, iv, pre_from(m, iv, q)), "a counter of the loop")
    let k = p.stepk
    if p.stepv < 0 && p.gr.by.d[g] < 0 { return pre_ins(m, q, O_ADD(), v, pre_number(m, q, k * p.gr.coef.d[g])) }
    mut step = p.stepv
    if k != 0 || step < 0 { step = pre_plus(m, p.enter, step, pre_number(m, p.enter, k)) }
    return pre_ins(m, q, O_ADD(), v, pre_scaled(p, m, g, step))
}

// ---- tests ------------------------------------------------------------------------------------------
// i != 996 behind next = i + 4 is next != 1000: then i and next never live at the same time and share a register
fn pre_tests(mut p: Pre, mut m: Ir) {
    if p.back.n != 1 { return }
    mut i = 0
    while i < p.counter.n {
        let iv = p.counter.d[i]
        let next = pre_from(m, iv, p.back.d[0])
        if m.ins.ty[iv] <= T_I64() && pre_step(p, m, iv, next) {
            if p.stepv < 0 {
                mut v = m.ins.nx[next]
                while v >= 0 {
                    if m.ins.op[v] == O_ICMP() && (m.ins.k[v] & 255) <= C_NE() && m.ins.a[v] == iv { pre_test(m, v, next, p.stepk) }
                    v = m.ins.nx[v]
                }
            }
        }
        i += 1
    }
}

fn pre_test(mut m: Ir, v: int, next: int, step: int) {
    let limit = m.ins.b[v]
    if m.ins.op[limit] != O_CONST() { return }
    let old = const_of(m, limit)
    let ty = m.ins.ty[limit]
    let k = if ty == T_I32() { sext32(old + step) } else { old + step }
    if cmp_fits(old) && !cmp_fits(k) && k != 0 { return }
    let c = ins_free(m, O_CONST(), ty, 0 - 1, 0 - 1, 0 - 1, k, 0)
    ins_link_before(m, c, v)
    m.ins.pos[c] = m.ins.pos[v]
    m.ins.a[v] = next
    m.ins.b[v] = c
}

// ---- which addresses change ----------------------------------------------------------------------------
fn pre_width(p: Pre, m: Ir, g: int) -> int {
    mut i = 0
    while p.acc.d[i + 1] != g { i += 3 }
    return mem_log(m.ins.k[p.acc.d[i]] & 15)
}

fn pre_rewrite(mut p: Pre, mut m: Ir, g: int, ptr: int, index: int, scale: int, low: int) {
    mut i = 0
    while i < p.acc.n {
        if p.acc.d[i + 1] == g {
            let v = p.acc.d[i]
            m.ins.a[v] = ptr
            m.ins.b[v] = index
            m.ins.x[v] = p.acc.d[i + 2] - low
            m.ins.k[v] = (m.ins.k[v] & ~240) + (scale << 4)
        }
        i += 3
    }
}

fn pre_choose(mut p: Pre, mut m: Ir, g: int) {
    if p.gr.count.d[g] == 0 { return }
    let coef = p.gr.coef.d[g]
    let log = pre_width(p, m, g)
    let nleaf = p.gr.nleaf.d[g]
    let simple = p.gr.by.d[g] < 0 && (coef == 1 || coef == 1 << log)
    // The counter is the pointer already
    if simple && coef == 1 && nleaf == 0 { return }
    if p.gr.more.d[g] > 0 || !simple {
        if p.room <= 0 { return }
        p.room -= 1
        let v = pre_pointer(p, m, g)
        pre_rewrite(p, m, g, v, 0 - 1, 0, p.gr.lo.d[g])
        return
    }
    if nleaf > 1 {
        let v = pre_base(p, m, g, p.gr.lo.d[g])
        pre_rewrite(p, m, g, v, p.gr.iv.d[g], if coef == 1 { 0 } else { log }, p.gr.lo.d[g])
    }
}

fn pre_function(mut p: Pre, mut m: Ir, f: int) {
    cfg_build(p.g, m, f)
    mut i = 0
    while i < p.g.order.n {
        mut v = m.blk.first[p.g.order.d[i]]
        while v >= 0 {
            let next = m.ins.nx[v]
            // What an extent tells is of use to the optimiser only
            if m.ins.op[v] == O_EXTENT() { ins_remove(m, v) } else { resolve_uses(m, v) }
            v = next
        }
        i += 1
    }
    if ways_join(p.way, m, p.g, f) { cfg_build(p.g, m, f) }
    while p.mark.n < m.blk.n { ints_push(p.mark, 0 - 1) }
    while p.seen.n < m.ins.n { ints_push(p.seen, 0) }
    mut loops = 0
    i = p.g.order.n - 1
    while i >= 0 {
        let h = p.g.order.d[i]
        if p.g.header.d[h] == h {
            if loops == 0 { sum_uses(p, m) }
            loops += 1
            if pre_loop(p, m, h) {
                while p.seen.n < m.ins.n { ints_push(p.seen, 0) }
                pre_counters(p, m)
                if p.counter.n > 0 {
                    pre_tests(p, m)
                    pre_accesses(p, m)
                    mut g = 0
                    while g < p.gr.iv.n {
                        pre_choose(p, m, g)
                        g += 1
                    }
                }
                sum_loop(p, m)
            }
        }
        i -= 1
    }
}

fn a64_prepare(mut m: Ir) {
    mut p = pre_new()
    mut f = 0
    while f < m.fun.n {
        if m.fun.first[f] >= 0 { pre_function(p, m, f) }
        f += 1
    }
}
