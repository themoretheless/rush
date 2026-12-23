// GPU kernels: the control flow graph as nested text, for languages without goto. Contract: docs/gpu.md
//
//   gpu_unswitch(k, m)             every switch becomes a chain of branches; k.g is built again
//   mut s = gpu_shape_new()
//   gpu_around(s, k)               s.around: the loop outside of every loop
//   gpu_shape(s, k, m, quiet)      s.x holds lists of nodes, list 0 is the kernel. quiet.d[b] = 1 says that a block has
//                                  nothing to print but the values its own condition is made of
//
// The order comes from the tree of dominators: a block stands inside of the block that dominates it, or behind it when
// several edges lead to it. "Behind" is made of parts that can be left (GX_ONCE); most of them disappear, because an
// `if` with two arms or a `break` of the loop leads to the same place. What leaves several levels at once sets a variable
// that is looked at behind each level (GX_GUARD). Nothing is written twice but `return` and the end of a failed round.
// Every step works with a stack of its own and takes time in proportion to nodes times nesting.

// Nodes. a, b, c as described; a list belongs to the node that owns it
fn GX_NONE() -> int { return 0 }        // was dropped
fn GX_CODE() -> int { return 1 }        // a = block: its instructions without the last one
fn GX_MOVE() -> int { return 2 }        // a = block the edge comes from, b = block it leads to: phis get their values
fn GX_IF() -> int { return 3 }          // a = condition, b = list, c = list of the other arm or -1
fn GX_LOOP() -> int { return 4 }        // a = block of the header, b = list, runs until something leaves it
fn GX_ONCE() -> int { return 5 }        // b = list, runs once, can be left
fn GX_PART() -> int { return 6 }        // b = list that is a part of the list around it
fn GX_LEAVE() -> int { return 7 }       // a = loop or once that ends here, c = flag of node b that is set first, or -1
fn GX_NEXT() -> int { return 8 }        // a = loop whose next round begins
fn GX_END() -> int { return 9 }         // the round ends: a = block with a trap, -1 = return
fn GX_GUARD() -> int { return 10 }      // b = list that is entered when flag c of node a is set

fn GX_FLAG_LEAVE() -> int { return 1 }  // flags of a node: a variable says that this loop or once is left
fn GX_FLAG_NEXT() -> int { return 2 }   // a variable says that the next round of this loop begins
fn GX_FLAG_JUMPS() -> int { return 4 }  // a `next` of the loop around goes through this once

// Conditions
fn GC_IS() -> int { return 1 }          // a = value
fn GC_NOT() -> int { return 2 }
fn GC_BOTH() -> int { return 3 }        // a and b = conditions, b counts only if a holds
fn GC_EITHER() -> int { return 4 }      // b counts only if a does not hold

fn GX_MAX_DEPTH() -> int { return 200 } // clang gives up at 256 open brackets
fn GX_MAX_ARMS() -> int { return 40 }   // deeper nesting of the second arm of an `if` is avoided
fn GX_MAX_COND() -> int { return 12 }   // values in one condition

struct GpuText {
    op: Ints, a: Ints, b: Ints, c: Ints,
    nx: Ints, pv: Ints, at: Ints,       // neighbours, the list
    flag: Ints,
    head: Ints, tail: Ints, own: Ints, deep: Ints       // lists: first and last node, node it belongs to, nesting
}

struct GpuShape {
    x: GpuText,
    cop: Ints, ca: Ints, cb: Ints, cn: Ints,            // conditions, cn = number of values
    gone: Ints,                                         // block: stands inside of the condition of another one
    cond: Ints, yes: Ints, no: Ints,                    // block: condition or -1, where it goes on
    yes_by: Ints, no_by: Ints,                          // the block that phis know this edge by
    up: Ints, level: Ints,                              // block: who dominates it, how many do
    around: Ints,                                       // header: header of the next loop outside
    into: Ints,                                         // block: edges that lead to it, without those that lead back
    size: Ints, leaves: Ints,                           // block: instructions it dominates, lowest level they jump to
    lift: Ints,                                         // block: 1 = behind the loop `home`, 2 = behind the block `home`
    home: Ints, late: Ints, soon: Ints, near: Ints,     // lists of these blocks, the last one first
    pick: Ints,                                         // header: the exit that goes behind the loop
    node: Ints,                                         // block: loop it is the header of, or once that ends in front of it
    chain: Ints, todo: Ints
}

fn gpu_text_new() -> GpuText {
    return GpuText {
        op: ints_new(64), a: ints_new(64), b: ints_new(64), c: ints_new(64), nx: ints_new(64), pv: ints_new(64), at: ints_new(64), flag: ints_new(64),
        head: ints_new(16), tail: ints_new(16), own: ints_new(16), deep: ints_new(16)
    }
}

fn gpu_shape_new() -> GpuShape {
    return GpuShape {
        x: gpu_text_new(), cop: ints_new(16), ca: ints_new(16), cb: ints_new(16), cn: ints_new(16),
        gone: ints_new(64), cond: ints_new(64), yes: ints_new(64), no: ints_new(64), yes_by: ints_new(64), no_by: ints_new(64),
        up: ints_new(64), level: ints_new(64), around: ints_new(64), into: ints_new(64), size: ints_new(64), leaves: ints_new(64),
        lift: ints_new(64), home: ints_new(64), late: ints_new(64), soon: ints_new(64), near: ints_new(64), pick: ints_new(64),
        node: ints_new(64), chain: ints_new(64), todo: ints_new(64)
    }
}

// ---- switches ---------------------------------------------------------------------------------------------------------------
// The vendor's compiler finds a chain of comparisons with one value again and makes a tree of it
fn gpu_unswitch(mut k: Gpu, mut m: Ir) {
    if k.bad != 0 { return }
    mut found = false
    mut b = m.fun.first[k.f]
    while b >= 0 {
        let next = m.blk.nx[b]
        let t = m.blk.last[b]
        if m.ins.op[t] == O_SWITCH() {
            gpu_chain(m, k.f, b, t)
            found = true
        }
        b = next
    }
    if found { cfg_build(k.g, m, k.f) }
}

// One phi pair for the edge from block `from` to `to` belongs to block `by` from now on
fn gpu_edge_by(mut m: Ir, from: int, to: int, by: int) {
    mut v = m.blk.first[to]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        let at = m.ins.a[v]
        mut i = 0
        while i < m.ins.b[v] {
            if m.pool.d[at + 2 * i] == from {
                m.pool.d[at + 2 * i] = by
                break
            }
            i += 1
        }
        v = m.ins.nx[v]
    }
}

fn gpu_chain(mut m: Ir, f: int, from: int, t: int) {
    let what = m.ins.a[t]
    let pairs = m.ins.b[t]
    let n = m.ins.x[t]
    let other = m.ins.c[t]
    m.pos = m.ins.pos[t]
    m.curfn = f
    ins_remove(m, t)
    m.cur = from
    // An i64 that was made from an i32 is compared as an i32
    let low = if m.ins.op[what] == O_SEXT() { m.ins.a[what] } else { 0 - 1 }
    if n == 0 { ir_jmp(m, other) }
    mut i = 0
    while i < n {
        let last = i == n - 1
        let next = if last { other } else { blk_new(m) }
        let to = m.pool.d[pairs + 2 * i + 1]
        let here = m.cur
        if here != from { gpu_edge_by(m, from, to, here) }
        if last && here != from { gpu_edge_by(m, from, other, here) }
        let number = m.pool.d[pairs + 2 * i]
        let ty = if low >= 0 && number >= 0 - 2147483648 && number < 2147483648 { T_I32() } else { T_I64() }
        ir_br(m, ir_cmp(m, C_EQ(), ty, if ty == T_I32() { low } else { what }, ir_const(m, ty, number)), to, next)
        if !last {
            blk_place_after(m, next, here)
            m.cur = next
        }
        i += 1
    }
}

// ---- nodes ------------------------------------------------------------------------------------------------------------------
fn gx_node(mut x: GpuText, list: int, op: int, a: int, b: int, c: int) -> int {
    let v = ints_push(x.op, op)
    let t = x.tail.d[list]
    ints_push(x.a, a)
    ints_push(x.b, b)
    ints_push(x.c, c)
    ints_push(x.nx, 0 - 1)
    ints_push(x.pv, t)
    ints_push(x.at, list)
    ints_push(x.flag, 0)
    if t < 0 { x.head.d[list] = v } else { x.nx.d[t] = v }
    x.tail.d[list] = v
    return v
}

fn gx_list(mut x: GpuText, own: int) -> int {
    let l = ints_push(x.head, 0 - 1)
    ints_push(x.tail, 0 - 1)
    ints_push(x.own, own)
    ints_push(x.deep, if own < 0 { 0 } else { x.deep.d[x.at.d[own]] + 1 })
    return l
}

fn gx_drop(mut x: GpuText, v: int) {
    let l = x.at.d[v]
    let p = x.pv.d[v]
    let q = x.nx.d[v]
    if p < 0 { x.head.d[l] = q } else { x.nx.d[p] = q }
    if q < 0 { x.tail.d[l] = p } else { x.pv.d[q] = p }
    x.op.d[v] = GX_NONE()
}

// The nodes behind v become a list of their own
fn gx_cut(mut x: GpuText, v: int, own: int) -> int {
    let l = x.at.d[v]
    let first = x.nx.d[v]
    let rest = gx_list(x, own)
    if first < 0 { return rest }
    x.head.d[rest] = first
    x.tail.d[rest] = x.tail.d[l]
    x.tail.d[l] = v
    x.nx.d[v] = 0 - 1
    x.pv.d[first] = 0 - 1
    mut i = first
    while i >= 0 {
        x.at.d[i] = rest
        i = x.nx.d[i]
    }
    return rest
}

// ---- conditions -------------------------------------------------------------------------------------------------------------
fn gc_new(mut s: GpuShape, op: int, a: int, b: int, n: int) -> int {
    ints_push(s.ca, a)
    ints_push(s.cb, b)
    ints_push(s.cn, n)
    return ints_push(s.cop, op)
}

fn gc_not(mut s: GpuShape, c: int) -> int {
    let op = s.cop.d[c]
    if op <= GC_NOT() { return gc_new(s, 3 - op, s.ca.d[c], 0 - 1, 1) }
    let a = gc_not(s, s.ca.d[c])
    let b = gc_not(s, s.cb.d[c])
    return gc_new(s, 7 - op, a, b, s.cn.d[c])
}

fn gs_same_value(m: Ir, a: int, b: int) -> bool {
    if a == b { return true }
    return m.ins.op[a] == O_CONST() && m.ins.op[b] == O_CONST() && m.ins.x[a] == m.ins.x[b] && m.ins.ty[a] == m.ins.ty[b]
}

fn gpu_phi_value(m: Ir, v: int, from: int) -> int {
    let at = m.ins.a[v]
    mut i = 0
    while i < m.ins.b[v] {
        if m.pool.d[at + 2 * i] == from { return m.pool.d[at + 2 * i + 1] }
        i += 1
    }
    return 0 - 1
}

// Do the phis of a block get the same values over two edges?
fn gs_agree(m: Ir, to: int, p: int, q: int) -> bool {
    mut v = m.blk.first[to]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        let a = gpu_phi_value(m, v, p)
        let b = gpu_phi_value(m, v, q)
        if a < 0 || b < 0 { return false }
        if !gs_same_value(m, a, b) { return false }
        v = m.ins.nx[v]
    }
    return true
}

fn gs_branches(mut s: GpuShape, k: Gpu, m: Ir) {
    let n = m.blk.n
    ints_fill(s.gone, n, 0)
    ints_fill(s.cond, n, 0 - 1)
    ints_fill(s.yes, n, 0 - 1)
    ints_fill(s.no, n, 0 - 1)
    ints_fill(s.yes_by, n, 0 - 1)
    ints_fill(s.no_by, n, 0 - 1)
    s.cop.n = 0
    s.ca.n = 0
    s.cb.n = 0
    s.cn.n = 0
    mut i = 0
    while i < k.g.order.n {
        let b = k.g.order.d[i]
        let t = m.blk.last[b]
        let op = m.ins.op[t]
        if op == O_JMP() || op == O_BR() {
            s.yes.d[b] = m.ins.b[t]
            s.yes_by.d[b] = b
        }
        if op == O_BR() {
            if m.ins.c[t] != m.ins.b[t] {
                s.no.d[b] = m.ins.c[t]
                s.no_by.d[b] = b
                s.cond.d[b] = gc_new(s, GC_IS(), m.ins.a[t], 0 - 1, 1)
            }
        }
        i += 1
    }
}

// `a && b`, `a || b`: the block t that only looks at one more thing disappears into the condition of b
fn gs_fold(mut s: GpuShape, k: Gpu, m: Ir, quiet: Ints, b: int) -> bool {
    if s.cond.d[b] < 0 { return false }
    mut side = 0
    while side < 2 {
        let t = if side == 0 { s.yes.d[b] } else { s.no.d[b] }
        let other = if side == 0 { s.no.d[b] } else { s.yes.d[b] }
        let by = if side == 0 { s.no_by.d[b] } else { s.yes_by.d[b] }
        let fits = quiet.d[t] == 1 && s.cond.d[t] >= 0 && k.g.pcount.d[t] == 1 && s.gone.d[t] == 0 && t != b
        if fits {
            let small = s.cn.d[s.cond.d[b]] + s.cn.d[s.cond.d[t]] <= GX_MAX_COND()
            // The other way out of t has to be the one of b as well: over its `no` for a && b, over its `yes` for a || b
            let first = s.yes.d[t] == other && gs_agree(m, other, by, s.yes_by.d[t])
            let second = s.no.d[t] == other && gs_agree(m, other, by, s.no_by.d[t])
            if small && (first || second) {
                let turn = if side == 0 { first } else { second }
                let c = if turn { gc_not(s, s.cond.d[t]) } else { s.cond.d[t] }
                let to = if first { s.no.d[t] } else { s.yes.d[t] }
                let to_by = if first { s.no_by.d[t] } else { s.yes_by.d[t] }
                let op = if side == 0 { GC_BOTH() } else { GC_EITHER() }
                s.cond.d[b] = gc_new(s, op, s.cond.d[b], c, s.cn.d[s.cond.d[b]] + s.cn.d[c])
                if side == 0 {
                    s.yes.d[b] = to
                    s.yes_by.d[b] = to_by
                } else {
                    s.no.d[b] = to
                    s.no_by.d[b] = to_by
                }
                s.gone.d[t] = 1
                return true
            }
        }
        side += 1
    }
    return false
}

// ---- the tree of dominators, loops, sizes -------------------------------------------------------------------------------------
// A block that only ends the round is written wherever something jumps to it
fn gs_leaf(m: Ir, b: int) -> bool {
    let op = m.ins.op[m.blk.first[b]]
    return op == O_RET() || op == O_TRAP() || op == O_UNREACH()
}

fn gs_is_header(k: Gpu, b: int) -> bool { return k.g.header.d[b] == b }

// How many loops are around a block, a loop it is the header of left out
fn gs_outside(k: Gpu, b: int) -> int { return k.g.depth.d[b] - b2i(k.g.header.d[b] == b) }

// The loop around block b that lies in `depth` loops (counted with itself), -1 when there is none
fn gs_loop_at(s: GpuShape, k: Gpu, b: int, depth: int) -> int {
    mut h = k.g.header.d[b]
    while h >= 0 && k.g.depth.d[h] > depth { h = s.around.d[h] }
    return h
}

fn gpu_around(mut s: GpuShape, k: Gpu) {
    ints_fill(s.around, k.g.num.n, 0 - 1)
    mut i = 1
    while i < k.g.order.n {
        let b = k.g.order.d[i]
        // The block above may lie in loops that have ended before this one begins
        if gs_is_header(k, b) { s.around.d[b] = gs_loop_at(s, k, k.g.order.d[k.g.idom.d[i]], k.g.depth.d[b] - 1) }
        i += 1
    }
}

// Does block b lie in the loop with header h? Every block lies in "no loop"
fn gpu_in_loop(s: GpuShape, k: Gpu, b: int, h: int) -> bool {
    if h < 0 { return true }
    mut i = k.g.header.d[b]
    while i >= 0 && i != h { i = s.around.d[i] }
    return i == h
}

fn gs_tree_of(mut s: GpuShape, mut k: Gpu, m: Ir) {
    let n = m.blk.n
    ints_fill(s.up, n, 0 - 1)
    ints_fill(s.level, n, 0)
    ints_fill(s.into, n, 0)
    ints_fill(s.size, n, 0)
    ints_fill(s.leaves, n, 1 << 40)
    mut i = 1
    while i < k.g.order.n {
        let b = k.g.order.d[i]
        let above = k.g.order.d[k.g.idom.d[i]]
        s.up.d[b] = if s.gone.d[above] == 1 { s.up.d[above] } else { above }
        s.level.d[b] = s.level.d[s.up.d[b]] + 1
        i += 1
    }
    i = 0
    while i < k.g.order.n && k.bad == 0 {
        let b2 = k.g.order.d[i]
        if s.gone.d[b2] == 0 {
            gs_edge(s, k, m, b2, s.yes_by.d[b2], s.yes.d[b2])
            gs_edge(s, k, m, b2, s.no_by.d[b2], s.no.d[b2])
        }
        i += 1
    }
    while i > 1 {
        i -= 1
        let b3 = k.g.order.d[i]
        s.size.d[b3] += gs_weight(m, b3)
        if gs_is_header(k, b3) { s.size.d[b3] += 1000 }
        let u = s.up.d[b3]
        s.size.d[u] += s.size.d[b3]
        s.leaves.d[u] = min2(s.leaves.d[u], s.leaves.d[b3])
    }
}

fn gs_weight(m: Ir, b: int) -> int {
    mut n = 0
    mut v = m.blk.first[b]
    while v >= 0 {
        let op = m.ins.op[v]
        if op != O_CONST() && op != O_PHI() && op != O_JMP() && op != O_PARAM() { n += 1 }
        v = m.ins.nx[v]
    }
    return n
}

fn gs_edge(mut s: GpuShape, mut k: Gpu, m: Ir, b: int, by: int, to: int) {
    if to < 0 { return }
    if gs_leaf(m, to) { return }
    mut level = s.level.d[to]
    if k.g.num.d[to] <= k.g.num.d[by] {
        if !dominates(k.g, to, by) { gpu_fail(k, m, m.blk.last[by], "a loop is entered at two places; write it with one beginning") }
    } else {
        s.into.d[to] += 1
        level -= 1                      // the block that dominates the target
    }
    s.leaves.d[b] = min2(s.leaves.d[b], level)
}

// Does nothing that b dominates jump out of there? Then every way ends with the round
fn gs_closed(s: GpuShape, b: int) -> bool { return s.leaves.d[b] >= s.level.d[b] }

// Where every block stands: inside of the one it is reached from, behind the block that dominates it, or behind a loop
fn gs_places(mut s: GpuShape, k: Gpu, m: Ir) {
    let n = m.blk.n
    ints_fill(s.lift, n, 0)
    ints_fill(s.home, n, 0 - 1)
    ints_fill(s.late, n, 0 - 1)
    ints_fill(s.soon, n, 0 - 1)
    ints_fill(s.near, n, 0 - 1)
    ints_fill(s.pick, n, 0 - 1)
    ints_fill(s.chain, n, 0)            // header: how many blocks with several edges stand behind it
    ints_fill(s.node, n, 0 - 1)
    mut i = 1
    while i < k.g.order.n {
        let b = k.g.order.d[i]
        if s.gone.d[b] == 0 && !gs_leaf(m, b) {
            let d = s.up.d[b]
            let around = gs_outside(k, b)
            if k.g.depth.d[d] > around {
                let h = gs_loop_at(s, k, d, around + 1)
                s.home.d[b] = h
                if s.into.d[b] > 1 {
                    s.lift.d[b] = 1
                    s.chain.d[h] += 1
                } else {
                    gs_pick(s, h, b)
                }
            } else if s.into.d[b] > 1 {
                s.lift.d[b] = 2
                s.home.d[b] = d
            }
        }
        i += 1
    }
    i = 1
    while i < k.g.order.n {
        let b2 = k.g.order.d[i]
        let h2 = s.home.d[b2]
        if h2 >= 0 && s.lift.d[b2] == 0 {
            let picked = s.pick.d[h2] == b2 && !(s.chain.d[h2] > 0 && s.size.d[b2] <= 4 && !gs_closed(s, b2))
            if picked || s.size.d[b2] > 60 { s.lift.d[b2] = 1 }
        }
        if s.lift.d[b2] == 1 {
            s.near.d[b2] = s.late.d[h2]
            s.late.d[h2] = b2
        } else if s.lift.d[b2] == 2 {
            s.near.d[b2] = s.soon.d[h2]
            s.soon.d[h2] = b2
        }
        i += 1
    }
}

// Of the exits of a loop that nothing else leads to one stands behind it: the way out of its condition, else the largest
fn gs_pick(mut s: GpuShape, h: int, b: int) {
    let old = s.pick.d[h]
    if old < 0 {
        s.pick.d[h] = b
        return
    }
    if gs_rank(s, h, b) > gs_rank(s, h, old) { s.pick.d[h] = b }
}
fn gs_rank(s: GpuShape, h: int, b: int) -> int {
    let d = s.up.d[b]
    let normal = d == h || s.yes.d[d] == h || s.no.d[d] == h
    return s.size.d[b] + b2i(normal) * (1 << 30)
}

// ---- making the lists ---------------------------------------------------------------------------------------------------------
fn gs_deeper(mut s: GpuShape, mut k: Gpu, m: Ir, own: int) -> int {
    let l = gx_list(s.x, own)
    if s.x.deep.d[l] > GX_MAX_DEPTH() { gpu_fail(k, m, 0 - 1, "loops and conditions are nested deeper than 200 levels; put the inner part into a loop of its own") }
    return l
}

fn gs_make(mut s: GpuShape, mut k: Gpu, m: Ir) {
    s.x.op.n = 0
    s.x.a.n = 0
    s.x.b.n = 0
    s.x.c.n = 0
    s.x.nx.n = 0
    s.x.pv.n = 0
    s.x.at.n = 0
    s.x.flag.n = 0
    s.x.head.n = 0
    s.x.tail.n = 0
    s.x.own.n = 0
    s.x.deep.n = 0
    s.todo.n = 0
    ints_push(s.todo, k.g.order.d[0])
    ints_push(s.todo, gx_list(s.x, 0 - 1))
    while s.todo.n > 0 && k.bad == 0 {
        let list = ints_pop(s.todo)
        gs_block(s, k, m, ints_pop(s.todo), list)
    }
}

// Blocks that stand behind the one that begins here: each closes a `once`, the last one the outermost
fn gs_behind(mut s: GpuShape, mut k: Gpu, m: Ir, first: int, list: int) -> int {
    mut l = list
    mut f = first
    while f >= 0 {
        let v = gx_node(s.x, l, GX_ONCE(), 0 - 1, 0 - 1, 0 - 1)
        s.node.d[f] = v
        ints_push(s.todo, f)
        ints_push(s.todo, l)
        l = gs_deeper(s, k, m, v)
        s.x.b.d[v] = l
        f = s.near.d[f]
    }
    return l
}

fn gs_block(mut s: GpuShape, mut k: Gpu, m: Ir, b: int, list: int) {
    mut l = list
    if gs_is_header(k, b) {
        l = gs_behind(s, k, m, s.late.d[b], l)
        let v = gx_node(s.x, l, GX_LOOP(), b, 0 - 1, 0 - 1)
        s.node.d[b] = v
        l = gs_deeper(s, k, m, v)
        s.x.b.d[v] = l
    }
    l = gs_behind(s, k, m, s.soon.d[b], l)
    gx_node(s.x, l, GX_CODE(), b, 0 - 1, 0 - 1)
    if s.yes.d[b] < 0 {
        gx_node(s.x, l, GX_END(), if m.ins.op[m.blk.last[b]] == O_TRAP() { b } else { 0 - 1 }, 0 - 1, 0 - 1)
        return
    }
    if s.cond.d[b] < 0 {
        gs_goto(s, k, m, s.yes_by.d[b], s.yes.d[b], l)
        return
    }
    // The arm that ends soonest goes into the `if`, the other one goes on behind it
    let y = gs_class(s, k, m, s.yes_by.d[b], s.yes.d[b])
    let n = gs_class(s, k, m, s.no_by.d[b], s.no.d[b])
    mut turn = n < y
    if y == n && y == 1 { turn = s.size.d[s.no.d[b]] < s.size.d[s.yes.d[b]] }
    let c = if turn { gc_not(s, s.cond.d[b]) } else { s.cond.d[b] }
    let i = gx_node(s.x, l, GX_IF(), c, 0 - 1, 0 - 1)
    let arm = gs_deeper(s, k, m, i)
    s.x.b.d[i] = arm
    if turn {
        gs_goto(s, k, m, s.no_by.d[b], s.no.d[b], arm)
        gs_goto(s, k, m, s.yes_by.d[b], s.yes.d[b], l)
    } else {
        gs_goto(s, k, m, s.yes_by.d[b], s.yes.d[b], arm)
        gs_goto(s, k, m, s.no_by.d[b], s.no.d[b], l)
    }
}

// 0 = a jump, 1 = code that ends with the round, 2 = the next round of a loop, 3 = code that goes on
fn gs_class(s: GpuShape, k: Gpu, m: Ir, by: int, to: int) -> int {
    if gs_leaf(m, to) { return 0 }
    if k.g.num.d[to] <= k.g.num.d[by] { return 2 }
    if s.lift.d[to] != 0 { return 0 }
    return if gs_closed(s, to) { 1 } else { 3 }
}

fn gs_goto(mut s: GpuShape, k: Gpu, m: Ir, by: int, to: int, list: int) {
    if gs_leaf(m, to) {
        gx_node(s.x, list, GX_END(), if m.ins.op[m.blk.first[to]] == O_TRAP() { to } else { 0 - 1 }, 0 - 1, 0 - 1)
        return
    }
    if m.ins.op[m.blk.first[to]] == O_PHI() { gx_node(s.x, list, GX_MOVE(), by, to, 0 - 1) }
    if k.g.num.d[to] <= k.g.num.d[by] {
        gx_node(s.x, list, GX_NEXT(), s.node.d[to], 0 - 1, 0 - 1)
    } else if s.lift.d[to] != 0 {
        gx_node(s.x, list, GX_LEAVE(), s.node.d[to], 0 - 1, 0 - 1)
    } else {
        ints_push(s.todo, to)
        ints_push(s.todo, list)
    }
}

// ---- making it readable -------------------------------------------------------------------------------------------------------
fn gx_last(x: GpuText, v: int) -> bool {
    mut q = x.nx.d[v]
    while q >= 0 && x.op.d[q] == GX_GUARD() { q = x.nx.d[q] }
    return q < 0
}

// Does the end of a list lead to the same place as the jump (op, to)?
fn gx_falls(x: GpuText, list: int, op: int, to: int) -> bool {
    mut l = list
    while true {
        let o = x.own.d[l]
        if o < 0 { return op == GX_END() && to < 0 }
        if x.op.d[o] == GX_LOOP() { return op == GX_NEXT() && to == o }
        if x.op.d[o] == GX_ONCE() && op == GX_LEAVE() && to == o { return true }
        if !gx_last(x, o) { return false }
        l = x.at.d[o]
    }
    return false
}

fn gx_is_jump(op: int) -> bool { return op >= GX_LEAVE() && op <= GX_END() }

// Is there a jump in a list, or in what it contains, that leads to the end of the list `goal`?
fn gs_reaches(mut s: GpuShape, list: int, goal: int) -> bool {
    let bottom = s.todo.n
    ints_push(s.todo, list)
    while s.todo.n > bottom {
        mut v = s.x.head.d[ints_pop(s.todo)]
        while v >= 0 {
            let op = s.x.op.d[v]
            if op == GX_LEAVE() || op == GX_NEXT() {
                if gx_falls(s.x, goal, op, s.x.a.d[v]) {
                    s.todo.n = bottom
                    return true
                }
            }
            if op >= GX_IF() && op <= GX_ONCE() { ints_push(s.todo, s.x.b.d[v]) }
            v = s.x.nx.d[v]
        }
    }
    return false
}

// Until here every arm ends with a jump. Where the end of a list leads to the same place, the jump is dropped; for that
// what follows an `if` may become its second arm
fn gs_tails(mut s: GpuShape) {
    s.todo.n = 0
    ints_push(s.todo, 0)
    while s.todo.n > 0 {
        let l = ints_pop(s.todo)
        mut v = s.x.head.d[l]
        while v >= 0 {
            let op = s.x.op.d[v]
            let q = s.x.nx.d[v]
            if op == GX_LOOP() || op == GX_ONCE() { ints_push(s.todo, s.x.b.d[v]) }
            if op == GX_IF() {
                if q >= 0 && s.x.deep.d[l] < GX_MAX_ARMS() {
                    if gs_reaches(s, s.x.b.d[v], l) {
                        let rest = gx_cut(s.x, v, v)
                        s.x.c.d[v] = rest
                        ints_push(s.todo, rest)
                    }
                }
                ints_push(s.todo, s.x.b.d[v])
            }
            if gx_is_jump(op) && q < 0 {
                if gx_falls(s.x, l, op, s.x.a.d[v]) { gx_drop(s.x, v) }
                break
            }
            v = s.x.nx.d[v]
        }
    }
}

// The innermost loop (or once, unless only loops count) around a node
fn gx_inside(x: GpuText, v: int, loops: bool) -> int {
    mut o = x.own.d[x.at.d[v]]
    while o >= 0 {
        let op = x.op.d[o]
        if op == GX_LOOP() || op == GX_ONCE() && !loops { return o }
        o = x.own.d[x.at.d[o]]
    }
    return 0 - 1
}

// Leaving node c leads to the same place as the jump (op, to)
fn gx_after(x: GpuText, c: int, op: int, to: int) -> bool {
    if !gx_last(x, c) { return false }
    return gx_falls(x, x.at.d[c], op, to)
}

// A `once` that nothing leaves in the middle is only a part of the list around it. Inner ones have higher numbers
fn gs_dissolve(mut s: GpuShape) {
    let n = s.x.op.n
    ints_fill(s.chain, n, 0 - 1)
    ints_fill(s.pick, n, 0 - 1)         // node: first jump that leaves it
    mut v = 0
    while v < n {
        if s.x.op.d[v] == GX_LEAVE() {
            s.chain.d[v] = s.pick.d[s.x.a.d[v]]
            s.pick.d[s.x.a.d[v]] = v
        }
        v += 1
    }
    while v > 0 {
        v -= 1
        if s.x.op.d[v] == GX_ONCE() {
            mut used = false
            mut j = s.pick.d[v]
            while j >= 0 {
                // Perhaps the end of another loop inside of v leads to the same place
                mut c = gx_inside(s.x, j, false)
                while c != v {
                    if gx_after(s.x, c, GX_LEAVE(), v) { break }
                    c = gx_inside(s.x, c, false)
                }
                if c != v { s.x.a.d[j] = c } else { used = true }
                j = s.chain.d[j]
            }
            if !used { s.x.op.d[v] = GX_PART() }
        }
    }
}

// Jumps over several levels: a variable, and a look at it behind every level that is left
fn gs_levels(mut s: GpuShape, mut k: Gpu, m: Ir) {
    mut v = 0
    while v < s.x.op.n && k.bad == 0 {
        let op = s.x.op.d[v]
        if op == GX_LEAVE() || op == GX_NEXT() {
            let to = s.x.a.d[v]
            let c = gx_inside(s.x, v, false)
            if c != to {
                if gx_after(s.x, c, op, to) {
                    s.x.op.d[v] = GX_LEAVE()
                    s.x.a.d[v] = c
                } else if op == GX_NEXT() && gx_inside(s.x, v, true) == to {
                    gs_through(s, v, to)
                } else {
                    gs_far(s, k, m, v, c)
                }
            }
        }
        v += 1
    }
}

// A `next` that passes the ends of several `once`
fn gs_through(mut s: GpuShape, v: int, to: int) {
    mut o = s.x.own.d[s.x.at.d[v]]
    while o != to {
        if s.x.op.d[o] == GX_ONCE() { s.x.flag.d[o] = bor(s.x.flag.d[o], GX_FLAG_JUMPS()) }
        o = s.x.own.d[s.x.at.d[o]]
    }
}

fn gs_far(mut s: GpuShape, mut k: Gpu, m: Ir, v: int, c: int) {
    let op = s.x.op.d[v]
    let to = s.x.a.d[v]
    let flag = if op == GX_LEAVE() { GX_FLAG_LEAVE() } else { GX_FLAG_NEXT() }
    s.x.flag.d[to] = bor(s.x.flag.d[to], flag)
    s.x.op.d[v] = GX_LEAVE()
    s.x.a.d[v] = c
    s.x.b.d[v] = to
    s.x.c.d[v] = flag
    mut g = s.x.nx.d[c]
    while g >= 0 && s.x.op.d[g] == GX_GUARD() {
        if s.x.a.d[g] == to && s.x.c.d[g] == flag { return }
        g = s.x.nx.d[g]
    }
    // Between c and what follows it
    let list = s.x.at.d[c]
    let last = s.x.tail.d[list]
    let guard = gx_node(s.x, list, GX_GUARD(), to, 0 - 1, flag)
    if last != c {
        let q = s.x.nx.d[c]
        s.x.nx.d[last] = 0 - 1
        s.x.tail.d[list] = last
        s.x.nx.d[c] = guard
        s.x.pv.d[guard] = c
        s.x.nx.d[guard] = q
        s.x.pv.d[q] = guard
    }
    let inner = gs_deeper(s, k, m, guard)
    s.x.b.d[guard] = inner
    gx_node(s.x, inner, op, to, 0 - 1, 0 - 1)
}

fn gpu_shape(mut s: GpuShape, mut k: Gpu, m: Ir, quiet: Ints) {
    if k.bad != 0 { return }
    gs_branches(s, k, m)
    mut i = k.g.order.n - 1
    while i >= 0 {
        let b = k.g.order.d[i]
        while gs_fold(s, k, m, quiet, b) { }
        i -= 1
    }
    gs_tree_of(s, k, m)
    if k.bad != 0 { return }
    gs_places(s, k, m)
    gs_make(s, k, m)
    if k.bad != 0 { return }
    gs_tails(s)
    gs_dissolve(s)
    gs_levels(s, k, m)
}
