// The order of sums in loops. s = s + a + b + c passes s through three additions every round,
// s = s + (a + b + c) through one, and a round takes at least as long as the longest way
// from a value to itself in the next round. Times are cycles, relative to the start of a round.
// Only integers: their sums, products and logical operations may be done in any order.

struct SumOrder {
    uses: Ints,                         // by instruction
    time: Ints,                         // when the result is there
    due: Ints,                          // when it has to be there so that the rounds do not get longer
    role: Ints,                         // 1 = part of a sum, 2 = used as an address
    leaf: Ints, node: Ints,             // of one sum
    round: int                          // how long a round takes at least
}

fn sum_new() -> SumOrder {
    return SumOrder { uses: ints_new(64), time: ints_new(64), due: ints_new(64), role: ints_new(64), leaf: ints_new(16), node: ints_new(16), round: 0 }
}

fn SUM_EARLY() -> int { return 0 - 1000 }
fn SUM_LEAVES() -> int { return 12 }

fn sum_latency(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if op <= O_UNDEF() || op == O_TRUNC() { return 0 }
    if op == O_MUL() || op == O_SMULH() || op == O_UMULH() || op == O_SMULT() || op == O_UMULT() { return 3 }
    if op >= O_SDIV() && op <= O_UREM() { return 8 }
    if op < O_FADD() { return 1 }
    if op == O_FDIV() || op == O_FSQRT() { return 10 }
    if op <= O_FNMA() { return 3 }
    if op <= O_BITS() { return 6 }
    if op == O_ICMP() || op == O_SELECT() { return 1 }
    if op == O_FCMP() { return 3 }
    if op == O_LOAD() { return 4 }
    if op >= O_CALL() && op <= O_CALLX() { return 30 }
    return 3
}

fn sum_joins(op: int) -> bool { return op == O_ADD() || op == O_MUL() || (op >= O_AND() && op <= O_XOR()) }

fn sum_uses(mut p: Pre, m: Ir) {
    ints_fill_up(p.sum.uses, m.ins.n)
    mut i = 0
    while i < p.g.order.n {
        mut v = m.blk.first[p.g.order.d[i]]
        while v >= 0 {
            p.sum.uses.d[v] = 0
            v = m.ins.nx[v]
        }
        i += 1
    }
    i = 0
    while i < p.g.order.n {
        mut v = m.blk.first[p.g.order.d[i]]
        while v >= 0 {
            mut j = n_uses(m, v) - 1
            while j >= 0 {
                let u = use_at(m, v, j)
                if u >= 0 { p.sum.uses.d[u] += 1 }
                j -= 1
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// ---- times ---------------------------------------------------------------------------------------
fn sum_time(p: Pre, m: Ir, v: int) -> int {
    mut t = SUM_EARLY()
    mut j = n_uses(m, v) - 1
    while j >= 0 {
        let u = use_at(m, v, j)
        if u >= 0 {
            if pre_inside(p, m, u) { t = max2(t, p.sum.time.d[u]) }
        }
        j -= 1
    }
    return t + sum_latency(m, v)
}

// Follows one round through the loop. The phis of the header have their times already
fn sum_forward(mut p: Pre, m: Ir) {
    mut i = p.g.num.d[p.head]
    while i < p.g.order.n {
        let b = p.g.order.d[i]
        if p.mark.d[b] == p.head {
            mut v = m.blk.first[b]
            while v >= 0 {
                if b != p.head || m.ins.op[v] != O_PHI() { p.sum.time.d[v] = sum_time(p, m, v) }
                v = m.ins.nx[v]
            }
        }
        i += 1
    }
}

fn sum_backward(mut p: Pre, m: Ir) {
    let latch = p.back.d[0]
    mut v = m.blk.first[p.head]
    while v >= 0 {
        if m.ins.op[v] == O_PHI() {
            let q = pre_from(m, v, latch)
            if pre_inside(p, m, q) { p.sum.due.d[q] = min2(p.sum.due.d[q], p.sum.time.d[v] + p.sum.round) }
        }
        v = m.ins.nx[v]
    }
    mut i = p.g.order.n - 1
    while i >= p.g.num.d[p.head] {
        let b = p.g.order.d[i]
        if p.mark.d[b] == p.head {
            v = m.blk.last[b]
            while v >= 0 {
                if b != p.head || m.ins.op[v] != O_PHI() { sum_before(p, m, v) }
                v = m.ins.pv[v]
            }
        }
        i -= 1
    }
}

fn sum_before(mut p: Pre, m: Ir, v: int) {
    let due = p.sum.due.d[v] - sum_latency(m, v)
    let op = m.ins.op[v]
    mut j = n_uses(m, v) - 1
    while j >= 0 {
        let u = use_at(m, v, j)
        if u >= 0 {
            if pre_inside(p, m, u) {
                p.sum.due.d[u] = min2(p.sum.due.d[u], due)
                if (op == O_LOAD() || op == O_STORE()) && j < 2 { p.sum.role.d[u] = 2 }
                if sum_joins(op) && m.ins.op[u] == op && p.sum.uses.d[u] == 1 && m.ins.blk[u] == m.ins.blk[v] && m.ins.ty[u] == m.ins.ty[v] && p.sum.role.d[u] == 0 { p.sum.role.d[u] = 1 }
            }
        }
        j -= 1
    }
}

// Times of everything in the loop, and what a round costs. A value that comes from the round before
// was made that much earlier. False when the order of sums is not what holds the loop up
fn sum_times(mut p: Pre, m: Ir) -> bool {
    mut count = 0
    mut sums = 0
    mut i = 0
    while i < p.body.n {
        mut v = m.blk.first[p.body.d[i]]
        while v >= 0 {
            p.sum.time.d[v] = 0
            p.sum.due.d[v] = 0 - SUM_EARLY()
            p.sum.role.d[v] = 0
            if sum_joins(m.ins.op[v]) { sums += 1 }
            count += 1
            v = m.ins.nx[v]
        }
        i += 1
    }
    if sums < 2 { return false }
    let latch = p.back.d[0]
    p.sum.round = 0
    mut turn = 0
    while turn < 3 {
        sum_forward(p, m)
        mut round = 0
        mut v = m.blk.first[p.head]
        while v >= 0 {
            if m.ins.op[v] == O_PHI() {
                let q = pre_from(m, v, latch)
                if pre_inside(p, m, q) { round = max2(round, p.sum.time.d[q] - p.sum.time.d[v]) }
            }
            v = m.ins.nx[v]
        }
        p.sum.round = round
        if turn < 2 {
            v = m.blk.first[p.head]
            while v >= 0 {
                if m.ins.op[v] == O_PHI() {
                    let q = pre_from(m, v, latch)
                    p.sum.due.d[v] = if pre_inside(p, m, q) { max2(p.sum.time.d[q] - round, SUM_EARLY()) } else { SUM_EARLY() }
                }
                v = m.ins.nx[v]
            }
            // All at once: some phis pass on what others had
            v = m.blk.first[p.head]
            while v >= 0 {
                if m.ins.op[v] == O_PHI() {
                    p.sum.time.d[v] = p.sum.due.d[v]
                    p.sum.due.d[v] = 0 - SUM_EARLY()
                }
                v = m.ins.nx[v]
            }
        }
        turn += 1
    }
    return p.sum.round * 8 >= count
}

// ---- one sum ----------------------------------------------------------------------------------------
fn sum_collect(mut p: Pre, m: Ir, v: int, deep: int) -> bool {
    mut j = 0
    while j < 2 {
        let u = use_at(m, v, j)
        mut inner = false
        if pre_inside(p, m, u) { inner = p.sum.role.d[u] == 1 }
        if inner {
            if deep == 0 { return false }
            if !sum_collect(p, m, u, deep - 1) { return false }
            ints_push(p.sum.node, u)
        } else {
            ints_push(p.sum.leaf, u)
            ints_push(p.sum.leaf, if pre_inside(p, m, u) { p.sum.time.d[u] } else { SUM_EARLY() })
        }
        j += 1
    }
    return true
}

// The two leaves that are there first, taken out of the list; the earlier one comes first
fn sum_first(mut p: Pre) -> int {
    mut best = 0
    mut i = 2
    while i < p.sum.leaf.n {
        if p.sum.leaf.d[i + 1] < p.sum.leaf.d[best + 1] { best = i }
        i += 2
    }
    return best
}
fn sum_take(mut p: Pre, at: int) {
    mut i = at
    while i + 2 < p.sum.leaf.n {
        p.sum.leaf.d[i] = p.sum.leaf.d[i + 2]
        p.sum.leaf.d[i + 1] = p.sum.leaf.d[i + 3]
        i += 2
    }
    p.sum.leaf.n -= 2
}

fn sum_order(mut p: Pre, mut m: Ir, root: int) {
    p.sum.leaf.n = 0
    p.sum.node.n = 0
    if !sum_collect(p, m, root, SUM_LEAVES()) { return }
    let n = p.sum.leaf.n
    if n < 6 || n > 2 * SUM_LEAVES() { return }
    let step = sum_latency(m, root)
    // First only look what the time would be
    mut i = 0
    while i < n {
        ints_push(p.sum.leaf, p.sum.leaf.d[i])
        ints_push(p.sum.leaf, p.sum.leaf.d[i + 1])
        i += 2
    }
    p.sum.leaf.n = n
    while p.sum.leaf.n > 2 { sum_join(p, step, 0 - 1) }
    let time = p.sum.leaf.d[1]
    if time >= p.sum.time.d[root] { return }
    i = 0
    while i < n {
        p.sum.leaf.d[i] = p.sum.leaf.d[n + i]
        i += 1
    }
    p.sum.leaf.n = n
    ints_push(p.sum.node, root)
    i = 0
    while p.sum.leaf.n > 2 {
        let v = p.sum.node.d[i]
        sum_join(p, step, v)
        m.ins.a[v] = p.sum.node.d[p.sum.node.n - 2]
        m.ins.b[v] = p.sum.node.d[p.sum.node.n - 1]
        p.sum.node.n -= 2
        if v != root {
            ins_unlink(m, v)
            ins_link_before(m, v, root)
        }
        p.sum.time.d[v] = p.sum.leaf.d[p.sum.leaf.n - 1]
        i += 1
    }
}

// Replaces the two earliest leaves by their sum v; for v >= 0 the two are left at the end of p.sum.node
fn sum_join(mut p: Pre, step: int, v: int) {
    let i = sum_first(p)
    let x = p.sum.leaf.d[i]
    sum_take(p, i)
    let j = sum_first(p)
    let y = p.sum.leaf.d[j]
    let time = p.sum.leaf.d[j + 1] + step
    sum_take(p, j)
    if v >= 0 {
        ints_push(p.sum.node, x)
        ints_push(p.sum.node, y)
    }
    ints_push(p.sum.leaf, v)
    ints_push(p.sum.leaf, time)
}

// The loop in p.head, unless there is another loop inside
fn sum_loop(mut p: Pre, mut m: Ir) {
    if p.back.n != 1 { return }
    mut i = 0
    while i < p.body.n {
        if p.g.header.d[p.body.d[i]] != p.head { return }
        i += 1
    }
    ints_fill_up(p.sum.uses, m.ins.n)
    ints_fill_up(p.sum.time, m.ins.n)
    ints_fill_up(p.sum.due, m.ins.n)
    ints_fill_up(p.sum.role, m.ins.n)
    if !sum_times(p, m) { return }
    sum_backward(p, m)
    i = 0
    while i < p.body.n {
        mut v = m.blk.last[p.body.d[i]]
        while v >= 0 {
            let up = m.ins.pv[v]
            if sum_joins(m.ins.op[v]) && p.sum.role.d[v] == 0 && p.sum.due.d[v] <= p.sum.time.d[v] { sum_order(p, m, v) }
            v = up
        }
        i += 1
    }
}
