// The cheapest way to label the nodes of a graph with 1 or 0. Two questions are asked this
// way: in which part of its life a value stays in a register, and in which blocks a
// function has its frame.
//
// Costs: zero.d[i] when node i gets the label 0, one.d[i] when it gets 1; an edge costs only
// when its ends differ. Among equally cheap answers the one with the fewest ones is found.
//
// A node with at most two neighbours can be left out: whatever they get, its own best label
// is known, and what that costs is once more a cost of the neighbours and of an edge between
// them. The graphs come from the ways through a function, and in this manner nearly all of
// them vanish node by node. The order is the same for all costs, so it is planned once. What
// is left over, if anything, is solved by a maximal flow (Dinic).

struct Cut {
    n: int,
    cost: int,                          // of the answer
    zero: Ints, one: Ints,              // set by the caller, used up by the search
    head: Ints,                         // first arc of a node, + 1
    next: Ints, to: Ints,               // arcs come in pairs, e and e ^ 1 lead back and forth
    full: Ints,                         // cost when the label is 1 where the arc starts and 0 where it ends
    label: Ints,
    // The plan. Rows of steps: node, its arcs to the neighbours, and the arc between those (-1 = none);
    // node -1: the first arc and its partner are added to the second one
    step: Ints,
    deg: Ints, seen: Ints, core: Ints,
    arcs: int,                          // of the caller; the others were added by the plan
    left: Ints,                         // costs of the arcs while a question is answered
    dead: Ints,
    // The flow
    level: Ints, turn: Ints, queue: Ints, path: Ints
}

fn CUT_NEVER() -> int { return 1 << 60 }

fn cut_new() -> Cut {
    return Cut {
        n: 0, cost: 0, zero: ints_new(64), one: ints_new(64), head: ints_new(64), next: ints_new(64), to: ints_new(64), full: ints_new(64), label: ints_new(64),
        step: ints_new(256), deg: ints_new(64), seen: ints_new(64), core: ints_new(64), arcs: 0, left: ints_new(64), dead: ints_new(64),
        level: ints_new(64), turn: ints_new(64), queue: ints_new(64), path: ints_new(64)
    }
}

fn cut_begin(mut g: Cut, n: int) {
    g.n = n
    ints_fill(g.zero, n, 0)
    ints_fill(g.one, n, 0)
    ints_fill(g.head, n, 0)
    g.next.n = 0
    g.to.n = 0
    g.full.n = 0
}

// down = cost when u is 1 and v is 0, up = the other way round
fn cut_edge(mut g: Cut, u: int, v: int, down: int, up: int) {
    ints_push(g.to, v)
    ints_push(g.full, down)
    g.head.d[u] = ints_push(g.next, g.head.d[u]) + 1
    ints_push(g.to, u)
    ints_push(g.full, up)
    g.head.d[v] = ints_push(g.next, g.head.d[v]) + 1
}

// ---- the plan ----------------------------------------------------------------------------
fn cut_step(mut g: Cut, v: int, a: int, b: int, c: int) {
    ints_push(g.step, v)
    ints_push(g.step, a)
    ints_push(g.step, b)
    ints_push(g.step, c)
}

// Edges between the same nodes become one
fn cut_single(mut g: Cut, v: int) {
    mut e = g.head.d[v]
    while e != 0 {
        if g.dead.d[e - 1] == 0 {
            let w = g.to.d[e - 1]
            let old = g.seen.d[w] - 1
            // seen: an arc of v, when it leads to w
            mut same = false
            if old >= 0 { same = g.to.d[old] == w && g.to.d[old ^ 1] == v }
            if same {
                cut_step(g, 0 - 1, e - 1, old, 0 - 1)
                g.dead.d[e - 1] = 1
                g.dead.d[(e - 1) ^ 1] = 1
            } else {
                g.seen.d[w] = e
                g.deg.d[v] += 1
            }
        }
        e = g.next.d[e - 1]
    }
}

// The next arc of v that still counts, from arc e on; those in between are taken out of the list
fn cut_alive(mut g: Cut, v: int, before: int, first: int) -> int {
    mut e = first
    while e != 0 {
        if g.dead.d[e - 1] == 0 { break }
        e = g.next.d[e - 1]
    }
    if before == 0 { g.head.d[v] = e } else { g.next.d[before - 1] = e }
    return e
}

fn cut_between(mut g: Cut, a: int, b: int) -> int {
    let few = g.deg.d[a] <= g.deg.d[b]
    let from = if few { a } else { b }
    let want = if few { b } else { a }
    mut e = cut_alive(g, from, 0, g.head.d[from])
    while e != 0 {
        if g.to.d[e - 1] == want { return if few { e - 1 } else { (e - 1) ^ 1 } }
        e = cut_alive(g, from, e, g.next.d[e - 1])
    }
    return 0 - 1
}

// Leaves node v out, which has at most two neighbours
fn cut_leave(mut g: Cut, v: int) {
    let e = cut_alive(g, v, 0, g.head.d[v]) - 1
    mut f = 0 - 1
    if e >= 0 { f = cut_alive(g, v, e + 1, g.next.d[e]) - 1 }
    g.deg.d[v] = 0 - 1
    mut r = 0 - 1
    if e >= 0 {
        g.dead.d[e] = 1
        g.dead.d[e ^ 1] = 1
        g.deg.d[g.to.d[e]] -= 1
    }
    if f >= 0 {
        let a = g.to.d[e]
        let b = g.to.d[f]
        g.dead.d[f] = 1
        g.dead.d[f ^ 1] = 1
        g.deg.d[b] -= 1
        r = cut_between(g, a, b)
        if r < 0 {
            r = g.to.n
            cut_edge(g, a, b, 0, 0)
            ints_push(g.dead, 0)
            ints_push(g.dead, 0)
            g.deg.d[a] += 1
            g.deg.d[b] += 1
        }
    }
    cut_step(g, v, e, f, r)
    if e >= 0 { cut_ready(g, g.to.d[e]) }
    if f >= 0 { cut_ready(g, g.to.d[f]) }
}

fn cut_ready(mut g: Cut, v: int) {
    if g.deg.d[v] >= 0 && g.deg.d[v] <= 2 && g.label.d[v] == 0 {
        g.label.d[v] = 1
        ints_push(g.queue, v)
    }
}

// Has to be called when all edges are there; then any number of questions with other costs
// of the nodes can be asked. The lists of arcs lose what the plan does not need any more
fn cut_plan(mut g: Cut) {
    g.arcs = g.to.n
    g.step.n = 0
    g.queue.n = 0
    ints_fill(g.dead, g.to.n, 0)
    ints_fill(g.deg, g.n, 0)
    ints_fill(g.seen, g.n, 0)
    ints_fill(g.label, g.n, 0)
    mut v = 0
    while v < g.n {
        cut_single(g, v)
        v += 1
    }
    v = 0
    while v < g.n {
        cut_ready(g, v)
        v += 1
    }
    mut i = 0
    while i < g.queue.n {
        cut_leave(g, g.queue.d[i])
        i += 1
    }
    g.core.n = 0
    v = 0
    while v < g.n {
        if g.deg.d[v] >= 0 { ints_push(g.core, v) }
        v += 1
    }
    ints_fill(g.level, g.n, 0)
    ints_fill(g.turn, g.n, 0)
    ints_fill(g.left, g.to.n, 0)
}

// ---- answers -------------------------------------------------------------------------------
// Adds a cost for the label 1, which may be negative
fn cut_cost(mut g: Cut, v: int, x: int) {
    if x >= 0 { g.one.d[v] += x } else {
        g.zero.d[v] -= x
        g.cost += x
    }
}

fn cut_forward(mut g: Cut, i: int) {
    let v = g.step.d[i]
    let e = g.step.d[i + 1]
    let f = g.step.d[i + 2]
    if v < 0 {
        g.left.d[f] += g.left.d[e]
        g.left.d[f ^ 1] += g.left.d[e ^ 1]
        return
    }
    let zero = g.zero.d[v]
    let one = g.one.d[v]
    if e < 0 {
        g.cost += min2(zero, one)
        return
    }
    let a0 = g.left.d[e]                // a is 0 and v is 1
    let a1 = g.left.d[e ^ 1]
    if f < 0 {
        let none = min2(zero, one + a0)
        g.cost += none
        cut_cost(g, g.to.d[e], min2(zero + a1, one) - none)
        return
    }
    let b0 = g.left.d[f]
    let b1 = g.left.d[f ^ 1]
    let none = min2(zero, one + a0 + b0)
    let both = min2(zero + a1 + b1, one)
    let just_a = min2(zero + a1, one + b0)
    let just_b = min2(zero + b1, one + a0)
    g.cost += none
    cut_cost(g, g.to.d[f], just_b - none)
    cut_cost(g, g.to.d[e], both - just_b)
    g.left.d[g.step.d[i + 3]] += just_a - none - both + just_b
}

fn cut_back(mut g: Cut, i: int) {
    let v = g.step.d[i]
    if v < 0 { return }
    mut zero = g.zero.d[v]
    mut one = g.one.d[v]
    mut j = 1
    while j < 3 {
        let e = g.step.d[i + j]
        if e >= 0 {
            if g.label.d[g.to.d[e]] == 1 { zero += g.left.d[e ^ 1] } else { one += g.left.d[e] }
        }
        j += 1
    }
    g.label.d[v] = b2i(one < zero)
}

// Answers the question; the costs of the nodes are used up
fn cut_solve(mut g: Cut) {
    g.cost = 0
    mut i = 0
    while i < g.arcs {
        g.left.d[i] = g.full.d[i]
        i += 1
    }
    while i < g.to.n {
        g.left.d[i] = 0
        i += 1
    }
    i = 0
    while i < g.step.n {
        cut_forward(g, i)
        i += 4
    }
    if g.core.n > 0 { cut_flow(g) }
    i = g.step.n - 4
    while i >= 0 {
        cut_back(g, i)
        i -= 4
    }
}

fn cut_label(g: Cut, i: int) -> int { return g.label.d[i] }

// ---- the flow -------------------------------------------------------------------------------
// Distances from the nodes that still want the label 1; false when none of them reaches a node that wants 0
fn cut_levels(mut g: Cut) -> bool {
    g.queue.n = 0
    mut i = 0
    while i < g.core.n {
        let v = g.core.d[i]
        g.turn.d[v] = g.head.d[v]
        g.level.d[v] = 0 - 1
        if g.zero.d[v] > 0 {
            g.level.d[v] = 0
            ints_push(g.queue, v)
        }
        i += 1
    }
    mut found = false
    i = 0
    while i < g.queue.n {
        let u = g.queue.d[i]
        if g.one.d[u] > 0 { found = true }
        mut e = g.head.d[u]
        while e != 0 {
            let v = g.to.d[e - 1]
            if g.dead.d[e - 1] == 0 && g.left.d[e - 1] > 0 && g.level.d[v] < 0 {
                g.level.d[v] = g.level.d[u] + 1
                ints_push(g.queue, v)
            }
            e = g.next.d[e - 1]
        }
        i += 1
    }
    return found
}

// Sends as much as possible from node i along shortest ways
fn cut_push(mut g: Cut, i: int) {
    mut u = i
    g.path.n = 0
    while g.zero.d[i] > 0 {
        if g.one.d[u] > 0 {
            mut f = min2(g.zero.d[i], g.one.d[u])
            mut j = 0
            while j < g.path.n {
                f = min2(f, g.left.d[g.path.d[j]])
                j += 1
            }
            j = 0
            while j < g.path.n {
                let e = g.path.d[j]
                g.left.d[e] -= f
                g.left.d[e ^ 1] += f
                j += 1
            }
            g.zero.d[i] -= f
            g.one.d[u] -= f
            g.cost += f
            g.path.n = 0
            u = i
        } else {
            mut e = g.turn.d[u]
            while e != 0 {
                if g.dead.d[e - 1] == 0 && g.left.d[e - 1] > 0 && g.level.d[g.to.d[e - 1]] == g.level.d[u] + 1 { break }
                e = g.next.d[e - 1]
            }
            g.turn.d[u] = e
            if e != 0 {
                ints_push(g.path, e - 1)
                u = g.to.d[e - 1]
            } else {
                if g.path.n == 0 { return }
                // A dead end: back, and never this way again
                g.level.d[u] = 0 - 1
                u = g.to.d[ints_pop(g.path) ^ 1]
            }
        }
    }
}

fn cut_flow(mut g: Cut) {
    while cut_levels(g) {
        mut i = 0
        while i < g.core.n {
            cut_push(g, g.core.d[i])
            i += 1
        }
    }
    mut i = 0
    while i < g.core.n {
        g.label.d[g.core.d[i]] = b2i(g.level.d[g.core.d[i]] >= 0)
        i += 1
    }
}
