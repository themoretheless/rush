// The end of kernels: a kernel cannot be stopped from outside, so every thread counts the rounds of its loops and
// fails when they become too many. docs/gpu.md, "Ends of kernels"
//
//   gpu_bound(k, m, need, rounds)     changes k.f; afterwards gpu_tidy takes the useless phis away
//
// need: block to 0 when somebody knows that the rounds of the loop with this header are few enough (the launch test of
// gpu_range.r, constant limits); every other loop is counted. All loops of a thread share one counter, an i32 that is an
// ordinary value: + 1 when a round is complete. The test joins the condition of a branch that leaves the loop and that every
// round passes, because a branch of its own costs far more (68 percent instead of 5 to 16 on an M4):
//
//       br cond, body, exit      becomes      br (cond & count <= rounds), body, exit2
//                                             exit2: chk (count <= rounds) ; jmp exit
//
// A thread that has run exactly `rounds` rounds is fine; one more round is begun before the check fails, and nothing behind
// a loop runs when the loop was cut short. A loop without such a branch gets the check at the start of its rounds.

struct GpuEnds {
    heads: Ints, back: Ints,            // blocks that are the target of a jump backwards and have to be counted; 1 = such a block
    adds: Ints,                         // block to number of rounds that are complete at its end
    into: Ints, out: Ints,              // block to the counter at its start and at its end
    phis: Ints,                         // new phis
    body: Ints, todo: Ints, last: int,  // block to the header of the loop looked at last; the last of its blocks in the order
    done: Ints,                         // branches that have the test already
    one: int, limit: int
}

fn gpu_ends_new() -> GpuEnds {
    return GpuEnds {
        heads: ints_new(16), back: ints_new(64), adds: ints_new(64), into: ints_new(64), out: ints_new(64),
        phis: ints_new(16), body: ints_new(64), todo: ints_new(64), last: 0, done: ints_new(64), one: 0, limit: 0
    }
}

fn gpu_bound(mut k: Gpu, mut m: Ir, need: Ints, rounds: int) {
    if k.bad != 0 { return }
    mut e = gpu_ends_new()
    cfg_build(k.g, m, k.f)
    ge_heads(e, k, m, need)
    if e.heads.n == 0 { return }
    ints_fill(e.adds, m.blk.n, 0)
    ints_fill(e.body, m.blk.n, 0 - 1)
    mut i = 0
    while i < e.heads.n {
        ge_latches(e, k, m, e.heads.d[i])
        i += 1
    }
    m.curfn = k.f
    cfg_build(k.g, m, k.f)
    let entry = m.blk.last[m.fun.first[k.f]]
    m.pos = 0
    let zero = ge_before(m, O_CONST(), 0 - 1, 0 - 1, 0, 0, entry)
    e.one = ge_before(m, O_CONST(), 0 - 1, 0 - 1, 1, 0, entry)
    e.limit = ge_before(m, O_CONST(), 0 - 1, 0 - 1, (min2(max2(rounds, 1), 4000000000) << 32) >> 32, 0, entry)
    ge_counter(e, k, m, zero)
    ints_fill(e.body, m.blk.n, 0 - 1)
    ints_fill(e.done, m.blk.n, 0)
    i = 0
    while i < e.heads.n {
        ge_test(e, k, m, e.heads.d[i])
        i += 1
    }
    cfg_build(k.g, m, k.f)
}

// A new i32 in front of the instruction at
fn ge_before(mut m: Ir, op: int, a: int, b: int, x: int, kind: int, at: int) -> int {
    let v = ins_free(m, op, T_I32(), a, b, 0 - 1, x, kind)
    ins_link_before(m, v, at)
    return v
}

// Every cycle has a jump to a block that is not later in the order, whether it is a loop with one header or not
fn ge_heads(mut e: GpuEnds, k: Gpu, m: Ir, need: Ints) {
    ints_fill(e.back, m.blk.n, 0)
    mut i = 0
    while i < k.g.order.n {
        let h = k.g.order.d[i]
        mut j = 0
        while j < n_preds(k.g, h) {
            let p = pred_at(k.g, h, j)
            if k.g.num.d[p] >= i && e.back.d[h] == 0 {
                if gpu_get(need, h) != 0 || !dominates(k.g, h, p) {
                    e.back.d[h] = 1
                    ints_push(e.heads, h)
                }
            }
            j += 1
        }
        i += 1
    }
}

// Marks the blocks of the natural loop with header h in e.body; false when h is not the header of all of it
fn ge_body(mut e: GpuEnds, k: Gpu, h: int) -> bool {
    mut natural = true
    e.last = k.g.num.d[h]
    e.todo.n = 0
    gpu_set(e.body, h, h)
    mut j = 0
    while j < n_preds(k.g, h) {
        let p = pred_at(k.g, h, j)
        if k.g.num.d[p] >= k.g.num.d[h] {
            if !dominates(k.g, h, p) { natural = false }
            if gpu_get(e.body, p) != h {
                gpu_set(e.body, p, h)
                ints_push(e.todo, p)
            }
        }
        j += 1
    }
    if !natural { return false }
    while e.todo.n > 0 {
        let b = ints_pop(e.todo)
        e.last = max2(e.last, k.g.num.d[b])
        j = 0
        while j < n_preds(k.g, b) {
            let q = pred_at(k.g, b, j)
            if gpu_get(e.body, q) != h {
                gpu_set(e.body, q, h)
                ints_push(e.todo, q)
            }
            j += 1
        }
    }
    return true
}

// Finds the ends of the rounds. A block that can also go on inside of the same round gets a block of its own for the way back
fn ge_latches(mut e: GpuEnds, k: Gpu, mut m: Ir, h: int) {
    let natural = ge_body(e, k, h)
    mut j = 0
    while j < n_preds(k.g, h) {
        let p = pred_at(k.g, h, j)
        if k.g.num.d[p] >= k.g.num.d[h] && !ge_seen(k.g, h, j) {
            mut inside = false
            mut i = 0
            while i < n_succ(m, p) {
                let s = succ_at(m, p, i)
                if s != h && (!natural || gpu_get(e.body, s) == h) { inside = true }
                i += 1
            }
            if inside { ge_way_back(e, m, p, h) } else { e.adds.d[p] += 1 }
        }
        j += 1
    }
}

// Did predecessor j come before in the list? A block can lead to the same place several times
fn ge_seen(g: Cfg, h: int, j: int) -> bool {
    mut i = 0
    while i < j {
        if pred_at(g, h, i) == pred_at(g, h, j) { return true }
        i += 1
    }
    return false
}

// A new block between p and h that ends the round; edges that p has twice become one
fn ge_way_back(mut e: GpuEnds, mut m: Ir, p: int, h: int) {
    m.curfn = m.blk.fun[h]
    let s = blk_new(m)
    blk_place_after(m, s, p)
    m.cur = s
    ir_jmp(m, h)
    gpu_set(e.adds, s, 1)
    mut twice = false
    mut i = 0
    while i < n_succ(m, p) {
        if succ_at(m, p, i) == h {
            set_succ(m, p, i, s)
            if twice { gpu_edge_drop(m, p, h) }
            twice = true
        }
        i += 1
    }
    mut v = m.blk.first[h]
    while v >= 0 {
        if m.ins.op[v] != O_PHI() { break }
        i = 0
        while i < m.ins.b[v] {
            if m.pool.d[m.ins.a[v] + 2 * i] == p { m.pool.d[m.ins.a[v] + 2 * i] = s }
            i += 1
        }
        v = m.ins.nx[v]
    }
}

// Gives every block its counter: a phi where paths meet, additions where rounds end
fn ge_counter(mut e: GpuEnds, k: Gpu, mut m: Ir, zero: int) {
    ints_fill(e.into, m.blk.n, zero)
    ints_fill(e.out, m.blk.n, zero)
    mut i = 0
    while i < k.g.order.n {
        let b = k.g.order.d[i]
        let n = n_preds(k.g, b)
        if n == 1 { e.into.d[b] = e.out.d[pred_at(k.g, b, 0)] }
        if n > 1 {
            let at = m.pool.n
            mut j = 0
            while j < n {
                ints_push(m.pool, pred_at(k.g, b, j))
                ints_push(m.pool, zero)
                j += 1
            }
            let phi = ins_free(m, O_PHI(), T_I32(), at, n, 0 - 1, 0, 0)
            ins_link_before(m, phi, m.blk.first[b])
            ints_push(e.phis, phi)
            e.into.d[b] = phi
        }
        mut c = e.into.d[b]
        mut left = gpu_get(e.adds, b)
        while left > 0 {
            c = ge_before(m, O_ADD(), c, e.one, 0, 0, m.blk.last[b])
            left -= 1
        }
        e.out.d[b] = c
        i += 1
    }
    i = 0
    while i < e.phis.n {
        let v = e.phis.d[i]
        mut q = 0
        while q < m.ins.b[v] {
            m.pool.d[m.ins.a[v] + 2 * q + 1] = e.out.d[m.pool.d[m.ins.a[v] + 2 * q]]
            q += 1
        }
        i += 1
    }
}

// Puts the test into the loop with header h
fn ge_test(mut e: GpuEnds, k: Gpu, mut m: Ir, h: int) {
    mut at = 0 - 1
    if ge_body(e, k, h) { at = ge_exit(e, k, m, h) }
    if at >= 0 {
        if e.done.d[at] == 0 { ge_join_condition(e, m, at, h) }
        e.done.d[at] = 1
        return
    }
    mut first = m.blk.first[h]
    while m.ins.op[first] == O_PHI() { first = m.ins.nx[first] }
    ge_check(e, m, e.into.d[h], first, h)
}

// chk (count <= rounds) in front of `before`, with a site of its own; its line is that of the loop
fn ge_text(mut m: Ir, rounds: int) -> int {
    mut o = bytes_new(128)
    put_str(o, "the loops of one round of a GPU kernel ran more than ")
    put_int(o, rounds)
    put_str(o, " times; if that is right, allow more with par(gpu, rounds: n)")
    return name_of(m.names, o.d, 0, o.n)
}

fn ge_check(e: GpuEnds, mut m: Ir, count: int, before: int, h: int) {
    mut v = m.blk.first[h]
    mut pos = 0
    while v >= 0 && pos == 0 {
        pos = m.ins.pos[v]
        v = m.ins.nx[v]
    }
    let site = site_new(m, 16, pos_file(pos), pos_line(pos), pos_col(pos), ge_text(m, m.ins.x[e.limit] & 4294967295))
    let fine = ge_before(m, O_ICMP(), count, e.limit, 0, C_ULE() + (T_I32() << 8), before)
    let check = ins_free(m, O_CHK(), T_NONE(), fine, 0 - 1, 0 - 1, site, 0)
    ins_link_before(m, check, before)
    m.ins.pos[fine] = pos
    m.ins.pos[check] = pos
}

// A block of the loop that every round passes and that ends with a branch out of the loop, -1 = there is none
fn ge_exit(e: GpuEnds, k: Gpu, m: Ir, h: int) -> int {
    mut i = k.g.num.d[h]
    while i <= e.last {
        let b = k.g.order.d[i]
        if gpu_get(e.body, b) == h && m.ins.op[m.blk.last[b]] == O_BR() {
            let yes = gpu_get(e.body, succ_at(m, b, 0)) == h
            let no = gpu_get(e.body, succ_at(m, b, 1)) == h
            if yes != no {
                mut always = true
                mut j = 0
                while j < n_preds(k.g, h) {
                    let p = pred_at(k.g, h, j)
                    if k.g.num.d[p] >= k.g.num.d[h] && !dominates(k.g, b, p) { always = false }
                    j += 1
                }
                if always { return b }
            }
        }
        i += 1
    }
    return 0 - 1
}

fn ge_join_condition(mut e: GpuEnds, mut m: Ir, b: int, h: int) {
    let t = m.blk.last[b]
    let stay = if gpu_get(e.body, succ_at(m, b, 0)) == h { 0 } else { 1 }
    let to = succ_at(m, b, 1 - stay)
    mut cond = m.ins.a[t]
    // and, or work on 0 and 1 only
    let op = m.ins.op[cond]
    if op != O_ICMP() && op != O_FCMP() {
        let zero = ge_before(m, O_CONST(), 0 - 1, 0 - 1, 0, 0, t)
        cond = ge_before(m, O_ICMP(), cond, zero, 0, C_NE() + (T_I32() << 8), t)
    }
    let count = e.out.d[b]
    let test = ge_before(m, O_ICMP(), count, e.limit, 0, (if stay == 0 { C_ULE() } else { C_UGT() }) + (T_I32() << 8), t)
    let both = ge_before(m, if stay == 0 { O_AND() } else { O_OR() }, cond, test, 0, 0, t)
    m.ins.a[t] = both
    m.curfn = m.blk.fun[b]
    let out = blk_new(m)
    blk_place_after(m, out, b)
    m.cur = out
    let jump = ir_jmp(m, to)
    ge_check(e, m, count, jump, h)
    set_succ(m, b, 1 - stay, out)
    mut v = m.blk.first[to]
    while v >= 0 {
        if m.ins.op[v] != O_PHI() { break }
        mut i = 0
        while i < m.ins.b[v] {
            if m.pool.d[m.ins.a[v] + 2 * i] == b { m.pool.d[m.ins.a[v] + 2 * i] = out }
            i += 1
        }
        v = m.ins.nx[v]
    }
}
