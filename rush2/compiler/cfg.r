// Order of blocks, predecessors, dominators and loops of one function.
// Everything is indexed by block row; numbers are valid until blocks change.

struct Cfg {
    order: Ints,                        // reachable blocks, every block after its dominators
    num: Ints,                          // block to position in order, -1 = unreachable
    pstart: Ints, pcount: Ints, preds: Ints,
    idom: Ints,                         // position of the immediate dominator
    depth: Ints,                        // block to number of loops around it
    header: Ints,                       // block to header of the innermost loop, -1 = none
    tree: Ints,                         // reachable blocks: what a block dominates stands right behind it,
                                        // predecessors stand in front unless the edge goes back
    din: Ints, dout: Ints,              // block to the part of tree it dominates: din <= place < dout
    kid: Ints, sib: Ints,               // position to the first child and the next sibling in the dominator tree
    stack: Ints, state: Ints,
    w: LoopWork                         // of the passes over loops
}

// What the passes over loops keep between two calls: memory is taken once and a call costs what its
// function costs. Arrays that are indexed by a value or a block hold rubbish of earlier calls; an
// entry counts only when the mark next to it equals the current tick.
struct LoopTab {
    n: int,                             // loops, an outer one in front of the loops inside it
    head: Ints,
    pre: Ints, latch: Ints,             // the only block in front, the only block that jumps back; -1 = not so
    up: Ints,                           // the loop around, -1 = none
    from: Ints, count: Ints,            // part of blocks, in the order of the function
    blocks: Ints,
    of: Ints                            // block to innermost loop, -1 = none
}
struct LoopCopy { val: Ints, mark: Ints, blk: Ints, bmark: Ints, tick: int }
struct LoopFacts {
    tick: int,
    lo: Ints, hi: Ints, rmark: Ints,    // range of a value
    lin: Ints, lmark: Ints,             // value to its linear form modulo 2^64
    exa: Ints, emark: Ints,             // the same without overflow on the way
    rows: Ints,                         // linear forms
    checks: Ints, extents: Ints,        // the first checks of the function and its statements about memory
    arm: Ints,                          // ranges kept while an arm of a selection is worked out again
    skip: int,                          // the block in work, whose own checks do not count, -1 = none
    live: Ints, use: Ints,
    step: int, stepv: int,              // answers of the last question, see loop_facts.r
    far: int, trip: int, most: int, exact: bool,
    turns: int                          // row: rounds - 1
}
struct LoopWork {
    t: LoopTab, c: LoopCopy, v: LoopFacts,
    at: int,                            // new instructions go in front of this one
    grown: int,                         // instructions added by copies of loops of this function
    p: Ints, q: Ints, s: Ints, z: Ints, // lists of one step of a pass
    a: Ints, b: Ints, e: Ints, h: Ints,
    done: Ints,                         // heads of loops where nothing is left to do
    did: Ints,                          // how often each change was made, LD_*, for tests and reports
    series: Ints,                       // exact quadratic expressions and their counters (opt_series.r)
    within: bool,                       // something inside asks for the sum of a chain so far
    x: VecWork
}
fn VEC_NOTE() -> int { return 6 }

// Keep both vectoriser records within the Rush 1 seed's 32-field limit.
struct VecRanges {
    fits: Ints,                         // rows (value, least, most): numbers from outside that have to be narrow
    thin: Ints,                         // factors of checked products that change by the same step in every round, see ve_thin
    low: bool                           // use the smaller nonnegative range for conversion to f64
}

// Plan of the vectoriser, see opt_vec.r
struct VecWork {
    tick: int,
    mark: Ints, kind: Ints,             // by value: VK_*
    need: Ints, wide: Ints,             // low bits somebody looks at, bits of a lane
    row: Ints, uses: Ints,              // row in mem, uses inside the loop
    htick: int, have: Ints, hmark: Ints, // first row in alt for the vector in work
    alt: Ints, parts: Ints,             // rows (bits, place in parts, next row), registers
    fix: Ints,                          // rows (value, bits, register): what does not change in the loop
    list: Ints,                         // instructions of a round in order
    red: Ints, mem: Ints, grp: Ints,    // reductions, accesses, accesses that move together
    lim: Ints, near: Ints, bad: Ints,   // checks of indices, groups that must not meet, checks and exits that stay
    ranges: VecRanges,
    guard: Ints, gd: Ints,              // block to the condition it runs under, conditions
    acc: Ints, ivs: Ints, blocks: Ints, // registers of the reductions, counters held in vectors, blocks made
    ring: Ints,                         // 32 lanes in memory that rounds are added to in turn, see vec_lanes.r
    late: Ints, last: Ints,             // stores that wait for the checks of their turn, and for the end of the vector loops
    ones: Ints,                         // rows (key, n, n registers): what a copy leaves for a later one of the same turn, see vc_keep
    notes: Ints,                        // rows (function, source position, NO_*, rounds in a vector, vectors in a turn, early exit)
    now: VecNow
}
struct VecNow {
    r: int,                             // the loop
    rounds: int, copies: int, copy: int, // rounds in one vector, vectors in one turn, the one in work
    most: int, apart: int,              // rounds that one vector may do at once, and one turn with checks in it
    limit: int,                         // rounds before narrow sums are added up
    front: int, enter: int,             // block for what does not change, block in front of the vector loop
    head: int, latch: int, block: int,  // first and last block of the vector loop, block in work
    rest: int,                          // block in front of the loop itself, for the rounds that are left
    trip: int, done: int, total: int,   // rounds of the loop, done so far, for the vector loops
    to: int,                            // the round behind the last one of a vector loop
    place: int, round: int,             // number of the first round of a vector loop, and of a turn when it is needed
    ok: int,                            // mask: the checks of the turn in work that hold, -1 = there are none
    sticky: bool, keep: bool,           // needs the sticky flag; the last round is left to the loop
    last: int, wait: bool,              // LV_*: who does the rounds that do not fill a vector; all stores wait
    ops: int, wide: int, why: int,      // cost of a vector, vectors in a turn of the main loop, 0 or NO_*
    weave: int,                         // 1 = two copies of a turn stand side by side, 2 = pairs of copies, too: wide products follow each other
    pass: int,                          // 1 = what a later copy reads does not come from an earlier copy of the same turn (ve_turn_apart), 2 = nor does it write what that one touches
    scalar: bool,                       // turns of single rounds in plain registers, see vec_watch.r
    along: int,                         // bytes from the first round to the one in work when all pointers share a counter, or -1
    twin: int                           // two of these rounds in a vector: 0 = no, 1 = yes, 2 = all of it lies in a row in memory
}

fn vec_work_new() -> VecWork {
    return VecWork {
        tick: 1, mark: ints_new(64), kind: ints_new(64), need: ints_new(64), wide: ints_new(64), row: ints_new(64), uses: ints_new(64), htick: 1, have: ints_new(64), hmark: ints_new(64),
        alt: ints_new(64), parts: ints_new(64), fix: ints_new(64), list: ints_new(64), red: ints_new(64), mem: ints_new(64), grp: ints_new(64), lim: ints_new(64), near: ints_new(64),
        bad: ints_new(16), ranges: VecRanges { fits: ints_new(16), thin: ints_new(16), low: false }, guard: ints_new(64), gd: ints_new(64), acc: ints_new(64), ivs: ints_new(16), blocks: ints_new(16), ring: ints_new(16), late: ints_new(64), last: ints_new(64), ones: ints_new(16), notes: ints_new(64),
        now: VecNow { r: 0, rounds: 0, copies: 0, copy: 0, most: 0, apart: 0, limit: 0, front: 0 - 1, enter: 0 - 1, head: 0 - 1, latch: 0 - 1, block: 0 - 1, rest: 0 - 1, trip: 0 - 1, done: 0 - 1, total: 0 - 1, to: 0 - 1, place: 0 - 1, round: 0 - 1, ok: 0 - 1, sticky: false, keep: false, last: 0, wait: false, ops: 0, wide: 0, why: 0, weave: 0, pass: 0, scalar: false, along: 0 - 1, twin: 0 }
    }
}

fn loop_work_new() -> LoopWork {
    return LoopWork {
        t: LoopTab { n: 0, head: ints_new(16), pre: ints_new(16), latch: ints_new(16), up: ints_new(16), from: ints_new(16), count: ints_new(16), blocks: ints_new(64), of: ints_new(64) },
        c: LoopCopy { val: ints_new(64), mark: ints_new(64), blk: ints_new(64), bmark: ints_new(64), tick: 1 },
        v: LoopFacts {
            tick: 1, lo: ints_new(64), hi: ints_new(64), rmark: ints_new(64), lin: ints_new(64), lmark: ints_new(64), exa: ints_new(64), emark: ints_new(64),
            rows: ints_new(64), checks: ints_new(16), extents: ints_new(16), arm: ints_new(16), skip: 0 - 1, live: ints_new(64), use: ints_new(64), step: 0, stepv: 0 - 1, far: 0, trip: 0 - 1, most: 0, exact: false, turns: 0 - 1
        },
        at: 0 - 1, grown: 0,
        p: ints_new(64), q: ints_new(64), s: ints_new(64), z: ints_new(64),
        a: ints_new(64), b: ints_new(64), e: ints_new(64), h: ints_new(64), did: ints_new(32), done: ints_new(64),
        series: ints_new(8), within: false,
        x: vec_work_new()
    }
}

fn cfg_new() -> Cfg {
    return Cfg { order: ints_new(64), num: ints_new(64), pstart: ints_new(64), pcount: ints_new(64), preds: ints_new(64), idom: ints_new(64), depth: ints_new(64), header: ints_new(64), tree: ints_new(64), din: ints_new(64), dout: ints_new(64), kid: ints_new(64), sib: ints_new(64), stack: ints_new(64), state: ints_new(64), w: loop_work_new() }
}

// Rows of the function built before go back to their defaults and rows of new blocks
// are added, so that a build costs what its function costs, not what the module costs
fn cfg_reset(mut g: Cfg, n: int) {
    mut i = 0
    while i < g.order.n {
        let b = g.order.d[i]
        g.num.d[b] = 0 - 1
        g.state.d[b] = 0
        g.pstart.d[b] = 0
        g.pcount.d[b] = 0
        g.depth.d[b] = 0
        g.header.d[b] = 0 - 1
        g.din.d[b] = 0 - 1
        g.dout.d[b] = 0 - 1
        i += 1
    }
    g.order.n = 0
    while g.num.n < n {
        ints_push(g.num, 0 - 1)
        ints_push(g.state, 0)
        ints_push(g.pstart, 0)
        ints_push(g.pcount, 0)
        ints_push(g.depth, 0)
        ints_push(g.header, 0 - 1)
        ints_push(g.din, 0 - 1)
        ints_push(g.dout, 0 - 1)
    }
}

// Reverse postorder without recursion
fn cfg_order(mut g: Cfg, m: Ir, f: int) {
    cfg_reset(g, m.blk.n)
    g.stack.n = 0
    let entry = m.fun.first[f]
    if entry < 0 { return }
    ints_push(g.stack, entry)
    // Zero means unseen. Otherwise the state is one plus the number of successors
    // still to visit. Count incoming edges here, including repeated switch targets.
    g.state.d[entry] = n_succ(m, entry) + 1
    while g.stack.n > 0 {
        let b = g.stack.d[g.stack.n - 1]
        let left = g.state.d[b] - 1
        if left > 0 {
            g.state.d[b] = left
            // Visiting the last successor first keeps the first one next to its branch
            let s = succ_at(m, b, left - 1)
            g.pcount.d[s] += 1
            if g.state.d[s] == 0 {
                g.state.d[s] = n_succ(m, s) + 1
                ints_push(g.stack, s)
            }
        } else {
            g.stack.n -= 1
            ints_push(g.order, b)
        }
    }
    mut i = 0
    mut j = g.order.n - 1
    while i < j {
        let t = g.order.d[i]
        g.order.d[i] = g.order.d[j]
        g.order.d[j] = t
        i += 1
        j -= 1
    }
    i = 0
    while i < g.order.n {
        g.num.d[g.order.d[i]] = i
        i += 1
    }
}

fn cfg_preds(mut g: Cfg, m: Ir) {
    mut i = 0
    mut at = 0
    while i < g.order.n {
        let b = g.order.d[i]
        g.pstart.d[b] = at
        at += g.pcount.d[b]
        g.pcount.d[b] = 0
        i += 1
    }
    // Every slot is written in predecessor order below.
    g.preds.n = 0
    ints_room(g.preds, at)
    g.preds.n = at
    i = 0
    while i < g.order.n {
        let b = g.order.d[i]
        let n = n_succ(m, b)
        mut j = 0
        while j < n {
            let s = succ_at(m, b, j)
            g.preds.d[g.pstart.d[s] + g.pcount.d[s]] = b
            g.pcount.d[s] += 1
            j += 1
        }
        i += 1
    }
}

fn cfg_meet(g: Cfg, x: int, y: int) -> int {
    mut a = x
    mut b = y
    while a != b {
        while a > b { a = g.idom.d[a] }
        while b > a { b = g.idom.d[b] }
    }
    return a
}

fn cfg_doms(mut g: Cfg) {
    ints_fill(g.idom, g.order.n, 0 - 1)
    if g.order.n == 0 { return }
    g.idom.d[0] = 0
    mut again = true
    while again {
        again = false
        mut i = 1
        while i < g.order.n {
            let b = g.order.d[i]
            mut d = 0 - 1
            mut j = 0
            while j < g.pcount.d[b] {
                let p = g.num.d[g.preds.d[g.pstart.d[b] + j]]
                if g.idom.d[p] >= 0 { d = if d < 0 { p } else { cfg_meet(g, d, p) } }
                j += 1
            }
            if d != g.idom.d[i] {
                g.idom.d[i] = d
                again = true
            }
            i += 1
        }
    }
}

// Walks the dominator tree, children in the order of g.order
fn cfg_tree(mut g: Cfg) {
    let n = g.order.n
    ints_fill(g.kid, n, 0 - 1)
    ints_fill(g.sib, n, 0 - 1)
    g.tree.n = 0
    if n == 0 { return }
    mut i = n - 1
    while i > 0 {
        let p = g.idom.d[i]
        g.sib.d[i] = g.kid.d[p]
        g.kid.d[p] = i
        i -= 1
    }
    mut at = 0
    mut open = true
    while open {
        g.din.d[g.order.d[at]] = g.tree.n
        ints_push(g.tree, g.order.d[at])
        if g.kid.d[at] >= 0 {
            at = g.kid.d[at]
        } else {
            // Up to the first ancestor with another child
            mut up = true
            while up {
                g.dout.d[g.order.d[at]] = g.tree.n
                if at == 0 {
                    up = false
                    open = false
                } else if g.sib.d[at] >= 0 {
                    at = g.sib.d[at]
                    up = false
                } else {
                    at = g.idom.d[at]
                }
            }
        }
    }
}

// Does block a dominate block b? Both must be reachable
fn dominates(g: Cfg, a: int, b: int) -> bool {
    let at = g.din.d[b]
    return at >= g.din.d[a] && at < g.dout.d[a]
}

// Natural loops, inner ones last: the header of a block is the innermost one
fn cfg_loops(mut g: Cfg, m: Ir) {
    mut i = 0
    while i < g.order.n {
        g.state.d[g.order.d[i]] = 0 - 1
        i += 1
    }
    i = 0
    while i < g.order.n {
        let h = g.order.d[i]
        g.stack.n = 0
        mut j = 0
        while j < g.pcount.d[h] {
            let p = g.preds.d[g.pstart.d[h] + j]
            if g.num.d[p] >= i {
                if dominates(g, h, p) && g.state.d[p] != h {
                    g.state.d[p] = h
                    ints_push(g.stack, p)
                }
            }
            j += 1
        }
        if g.stack.n > 0 {
            if g.state.d[h] != h {
                g.state.d[h] = h
                g.depth.d[h] += 1
                g.header.d[h] = h
            } else {
                // The header is its own only predecessor
                g.depth.d[h] += 1
                g.header.d[h] = h
            }
            while g.stack.n > 0 {
                let b = ints_pop(g.stack)
                if b != h {
                    g.depth.d[b] += 1
                    g.header.d[b] = h
                    j = 0
                    while j < g.pcount.d[b] {
                        let p = g.preds.d[g.pstart.d[b] + j]
                        if g.state.d[p] != h {
                            g.state.d[p] = h
                            ints_push(g.stack, p)
                        }
                        j += 1
                    }
                }
            }
        }
        i += 1
    }
}

fn cfg_build(mut g: Cfg, m: Ir, f: int) {
    cfg_order(g, m, f)
    cfg_preds(g, m)
    cfg_doms(g)
    cfg_tree(g)
    cfg_loops(g, m)
}

fn n_preds(g: Cfg, b: int) -> int { return g.pcount.d[b] }
fn pred_at(g: Cfg, b: int, i: int) -> int { return g.preds.d[g.pstart.d[b] + i] }

// ---- verifier ----------------------------------------------------------------------
fn vf_fail(mut m: Ir, f: int, v: int, what: str) {
    if m.bad != 0 { return }
    m.bad = 1
    m.msg.n = 0
    put_str(m.msg, "function ")
    put_name(m.msg, m.names, m.fun.name[f])
    if v >= 0 {
        put_str(m.msg, ", value ")
        put_val(m.msg, v)
    }
    put_str(m.msg, ": ")
    put_str(m.msg, what)
}

// The type operand i must have, 0 = any
fn want_type(m: Ir, v: int, i: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    if op == O_ICMP() || op == O_FCMP() { return m.ins.k[v] >> 8 }
    if op >= O_SITOF() && op <= O_FTOUI() || op == O_BITS() { return m.ins.k[v] }
    if op == O_FEXT() || op == O_SEXT() || op == O_ZEXT() { return ty - 1 }
    if op == O_FCUT() || op == O_TRUNC() { return ty + 1 }
    if op == O_SELECT() && i == 0 { return T_I32() }
    if op == O_BR() || op == O_CHK() { return T_I32() }
    if op == O_CHKIDX() || op == O_SWITCH() || op == O_LOAD() || op == O_MCOPY() || op == O_MFILL() || op == O_EXTENT() { return T_I64() }
    if op == O_STORE() {
        if i < 2 { return T_I64() }
        let f = m.ins.k[v] & 15
        if f <= M_I32() { return 0 }
        if f == M_I64() { return T_I64() }
        if f <= M_F32() { return T_F32() }
        if f == M_F64() { return T_F64() }
        return T_V()
    }
    if op >= O_ALOAD() && op <= O_ACAS() {
        if i == 0 { return T_I64() }
        return 0
    }
    if op == O_VSPLAT() || (op == O_VINS() && i == 1) { return 0 }
    if op == O_LOADN() || (op == O_STOREN() && i == 0) { return T_I64() }
    if (m.ops.flags[op] & 64) != 0 { return T_V() }
    if op == O_PHI() || m.ops.shape[op] < 4 { return ty }
    return 0
}

fn vf_uses(mut m: Ir, g: Cfg, f: int, v: int, seen: Ints) {
    let op = m.ins.op[v]
    let n = n_uses(m, v)
    let blk = m.ins.blk[v]
    mut i = 0
    while i < n {
        let u = use_at(m, v, i)
        if u < 0 {
            if !((op == O_LOAD() || op == O_STORE()) && i == 1) && op != O_VXTN() && op != O_VFCUT() && !(op >= O_VSQXTN() && op <= O_VSQXTUN()) { vf_fail(m, f, v, "an operand is missing") }
        } else if m.ins.blk[u] < 0 || m.ins.op[u] == 0 {
            vf_fail(m, f, v, "an operand was removed")
        } else {
            let t = want_type(m, v, i)
            if t != 0 && m.ins.ty[u] != t { vf_fail(m, f, v, "an operand has the wrong type") }
            let ub = m.ins.blk[u]
            if m.blk.fun[ub] != f {
                vf_fail(m, f, v, "an operand belongs to another function")
            } else if op == O_PHI() {
                let p = m.pool.d[m.ins.a[v] + 2 * i]
                if g.num.d[p] >= 0 && g.num.d[ub] >= 0 && !dominates(g, ub, p) { vf_fail(m, f, v, "an operand of a phi does not reach its edge") }
            } else if ub == blk {
                if seen.d[u] != blk + 1 { vf_fail(m, f, v, "an operand is defined later in the block") }
            } else if g.num.d[ub] < 0 {
                vf_fail(m, f, v, "an operand is defined in unreachable code")
            } else if !dominates(g, ub, blk) {
                vf_fail(m, f, v, "an operand does not dominate its use")
            }
        }
        i += 1
    }
}

fn vf_phi(mut m: Ir, g: Cfg, f: int, v: int) {
    let b = m.ins.blk[v]
    if m.ins.b[v] != n_preds(g, b) {
        vf_fail(m, f, v, "a phi has a different number of edges than its block")
        return
    }
    mut i = 0
    while i < m.ins.b[v] {
        let p = m.pool.d[m.ins.a[v] + 2 * i]
        mut found = false
        mut j = 0
        while j < n_preds(g, b) {
            if pred_at(g, b, j) == p { found = true }
            j += 1
        }
        if !found { vf_fail(m, f, v, "a phi names a block that does not lead here") }
        i += 1
    }
}

// A call and its further results against the function that is called
fn vf_call(mut m: Ir, f: int, v: int) {
    let call = if m.ins.op[v] == O_PROJ() { m.ins.a[v] } else { v }
    if m.ins.op[call] == O_CALLP() && v != call {
        let near = m.ins.pv[v]
        let first = near == call && m.ins.x[v] == 1
        if !first && !(m.ins.op[near] == O_PROJ() && m.ins.a[near] == call && m.ins.x[near] == m.ins.x[v] - 1) {
            vf_fail(m, f, v, "the results of a call through an address stand behind it in order and without gaps: they tell the types")
        }
    }
    if m.ins.op[call] == O_LOADN() {
        let before = m.ins.pv[v]
        if m.ins.x[v] >= m.ins.x[call] || m.ins.ty[v] != T_V() { vf_fail(m, f, v, "such a load has fewer results") }
        else if before != call && !(m.ins.op[before] == O_PROJ() && m.ins.a[before] == call) { vf_fail(m, f, v, "the further results of a load stand directly behind it") }
        return
    }
    if m.ins.op[call] != O_CALL() { return }
    let to = fun_find(m, m.ins.x[call])
    if to < 0 {
        let first = m.bad == 0
        vf_fail(m, f, v, "the called function does not exist: ")
        if first { put_name(m.msg, m.names, m.ins.x[call])  }
        return
    }
    let i = if v == call { 0 } else { m.ins.x[v] }
    let have = if i < m.fun.nrets[to] { m.pool.d[m.fun.rets[to] + i] } else { 0 }
    if have != m.ins.ty[v] && !(v == call && m.ins.ty[v] == 0) { vf_fail(m, f, v, "the result has another type than the called function gives") }
    if v != call { return }
    if m.ins.b[v] != m.fun.nparams[to] {
        vf_fail(m, f, v, "wrong number of arguments")
        return
    }
    mut k = 0
    while k < m.ins.b[v] {
        if m.ins.ty[use_at(m, v, k)] != m.pool.d[m.fun.params[to] + k] { vf_fail(m, f, v, "an argument has the wrong type") }
        k += 1
    }
}

fn vf_ret(mut m: Ir, f: int, t: int) {
    if m.ins.b[t] != m.fun.nrets[f] {
        vf_fail(m, f, t, "wrong number of results")
        return
    }
    mut k = 0
    while k < m.ins.b[t] {
        if m.ins.ty[use_at(m, t, k)] != m.pool.d[m.fun.rets[f] + k] { vf_fail(m, f, t, "a result has the wrong type") }
        k += 1
    }
}

// Structure, types and dominance of one function
fn verify_fun(mut m: Ir, mut g: Cfg, f: int, mut seen: Ints) {
    cfg_build(g, m, f)
    while seen.n < m.ins.n { ints_push(seen, 0) }
    mut i = 0
    while i < g.order.n {
        let b = g.order.d[i]
        let t = m.blk.last[b]
        if t < 0 {
            vf_fail(m, f, 0 - 1, "a block is empty")
            return
        }
        if !is_term(m, t) { vf_fail(m, f, t, "a block does not end with a jump") }
        mut v = m.blk.first[b]
        mut phis = true
        mut prev = 0 - 1
        while v >= 0 && m.bad == 0 {
            if m.ins.blk[v] != b || m.ins.pv[v] != prev { vf_fail(m, f, v, "links are broken") }
            if m.ins.fwd[v] != v { vf_fail(m, f, v, "a replaced value is still in its block") }
            if m.ins.op[v] == O_PHI() {
                if !phis { vf_fail(m, f, v, "a phi stands behind another instruction") }
                vf_phi(m, g, f, v)
            } else {
                phis = false
            }
            if is_term(m, v) && v != t { vf_fail(m, f, v, "a jump in the middle of a block") }
            if m.ins.op[v] == O_PARAM() {
                let p = m.ins.x[v]
                if p < 0 || p >= m.fun.nparams[f] {
                    vf_fail(m, f, v, "the function has no parameter with this number")
                } else if m.pool.d[m.fun.params[f] + p] != m.ins.ty[v] {
                    vf_fail(m, f, v, "a parameter has another type than the function says")
                }
            }
            vf_uses(m, g, f, v, seen)
            if m.bad == 0 && (m.ins.op[v] == O_CALL() || m.ins.op[v] == O_PROJ()) { vf_call(m, f, v) }
            seen.d[v] = b + 1
            prev = v
            v = m.ins.nx[v]
        }
        if m.bad != 0 { return }
        if m.ins.op[t] == O_RET() { vf_ret(m, f, t) }
        i += 1
    }
}

fn verify_ir(mut m: Ir) -> bool {
    mut g = cfg_new()
    mut seen = ints_new(1024)
    mut f = 0
    while f < m.fun.n && m.bad == 0 {
        if m.fun.first[f] >= 0 { verify_fun(m, g, f, seen) }
        f += 1
    }
    return m.bad == 0
}
