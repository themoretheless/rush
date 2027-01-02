// Calls: the order of functions, bodies in place of calls, what a function promises,
// parameters and results nobody needs, functions and data nobody uses.

struct CallGraph {
    from: Ints, count: Ints,            // function: part of the lists below, its calls of functions of this module
    who: Ints, site: Ints,              // callee, instruction
    order: Ints, place: Ints,           // functions, callees first; function to position in it
    scc: Ints, loops: Ints,             // function to its group of functions that call each other; 1 = it can get back to itself
    uses: Ints,                         // function: calls of it, never too small
    taken: Ints,                        // function: 1 = its address is used
    live: Ints,                         // function or name of data: 1 = somebody needs it
    size: Ints,                         // function: instructions that cost something
    room: Ints,                         // function: bytes of its slots
    keen: Ints,                         // function: bit i = a constant or a slot as argument i makes it simpler
    low: Ints, path: Ints, step: Ints,  // for the search of groups
    todo: Ints, rets: Ints,             // call sites to expand; returns of one body: block, pool start
    mine: Ints,                         // function: attributes its own body allows
    head: Ints, next: Ints,             // function to the list of its calls
    redo: Ints,                         // function: 1 = has changed, needs the passes once more
    rows: Ints                          // contexts of the callee that were copied, see in_context
}

fn calls_new() -> CallGraph {
    return CallGraph {
        from: ints_new(64), count: ints_new(64), who: ints_new(256), site: ints_new(256), order: ints_new(64), place: ints_new(64),
        scc: ints_new(64), loops: ints_new(64), uses: ints_new(64), taken: ints_new(64), live: ints_new(256), size: ints_new(64), room: ints_new(64), keen: ints_new(64),
        low: ints_new(64), path: ints_new(64), step: ints_new(64), todo: ints_new(64), rets: ints_new(64), mine: ints_new(64), head: ints_new(64), next: ints_new(256), redo: ints_new(64), rows: ints_new(16)
    }
}

// ---- who calls whom ----------------------------------------------------------------------------
// The function a direct call goes to, -1 when it is not in this module
fn called_fun(m: Ir, v: int) -> int {
    if m.ins.op[v] != O_CALL() { return 0 - 1 }
    let g = fun_find(m, m.ins.x[v])
    if g < 0 { return g }
    if m.fun.first[g] < 0 { return 0 - 1 }
    return g
}

fn cg_build(mut m: Ir, mut o: Opt) {
    let n = m.fun.n
    ints_fill(o.cg.from, n, 0)
    ints_fill(o.cg.count, n, 0)
    ints_fill(o.cg.uses, n, 0)
    ints_fill(o.cg.taken, n, 0)
    o.cg.who.n = 0
    o.cg.site.n = 0
    mut f = 0
    while f < n {
        o.cg.from.d[f] = o.cg.who.n
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                let g = called_fun(m, v)
                if g >= 0 {
                    ints_push(o.cg.who, g)
                    ints_push(o.cg.site, v)
                    o.cg.uses.d[g] += 1
                }
                if m.ins.op[v] == O_ADDR() { cg_take(m, o, m.ins.x[v]) }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
        o.cg.count.d[f] = o.cg.who.n - o.cg.from.d[f]
        f += 1
    }
    f = 0
    while f < m.dat.name.n {
        mut i = 0
        while i < m.dat.nrel.d[f] {
            cg_take(m, o, m.pool.d[m.dat.rel.d[f] + 2 * i + 1])
            i += 1
        }
        f += 1
    }
    cg_order(m, o)
}

fn cg_take(m: Ir, mut o: Opt, name: int) {
    let g = fun_find(m, name)
    if g >= 0 { o.cg.taken.d[g] = 1 }
}

// Groups of functions that reach each other, callees first (Tarjan, without recursion)
fn cg_order(m: Ir, mut o: Opt) {
    let n = m.fun.n
    ints_fill(o.cg.scc, n, 0 - 1)
    ints_fill(o.cg.loops, n, 0)
    ints_fill(o.cg.low, n, 0 - 1)
    ints_fill(o.cg.step, n, 0)
    ints_fill(o.cg.place, n, 0 - 1)
    o.cg.order.n = 0
    o.cg.path.n = 0
    // place holds the number of the visit until the group is known
    mut visits = 0
    mut groups = 0
    mut root = 0
    while root < n {
        o.work.n = 0
        if m.fun.first[root] >= 0 && o.cg.place.d[root] < 0 { ints_push(o.work, root) }
        while o.work.n > 0 {
            let f = o.work.d[o.work.n - 1]
            if o.cg.place.d[f] < 0 {
                o.cg.place.d[f] = visits
                o.cg.low.d[f] = visits
                visits += 1
                ints_push(o.cg.path, f)
            }
            let i = o.cg.step.d[f]
            if i < o.cg.count.d[f] {
                o.cg.step.d[f] = i + 1
                let g = o.cg.who.d[o.cg.from.d[f] + i]
                if g == f { o.cg.loops.d[f] = 1 }
                if o.cg.place.d[g] < 0 { ints_push(o.work, g) } else if o.cg.scc.d[g] < 0 { o.cg.low.d[f] = min2(o.cg.low.d[f], o.cg.place.d[g]) }
            } else {
                ints_pop(o.work)
                if o.work.n > 0 {
                    let up = o.work.d[o.work.n - 1]
                    o.cg.low.d[up] = min2(o.cg.low.d[up], o.cg.low.d[f])
                }
                if o.cg.low.d[f] == o.cg.place.d[f] {
                    let alone = o.cg.path.d[o.cg.path.n - 1] == f
                    mut g = 0 - 1
                    while g != f {
                        g = ints_pop(o.cg.path)
                        o.cg.scc.d[g] = groups
                        if !alone { o.cg.loops.d[g] = 1 }
                        ints_push(o.cg.order, g)
                    }
                    groups += 1
                }
            }
        }
        root += 1
    }
    mut i = 0
    while i < o.cg.order.n {
        o.cg.place.d[o.cg.order.d[i]] = i
        i += 1
    }
}

// ---- what is left when nobody asks -----------------------------------------------------------------
fn lv_name(m: Ir, mut o: Opt, name: int) {
    if o.cg.live.d[name] == 1 { return }
    if fun_find(m, name) < 0 && dat_find(m, o, name) < 0 { return }
    o.cg.live.d[name] = 1
    ints_push(o.work, name)
}

// Removes functions and data that nothing exported and nothing in @main leads to. A module
// without either is a piece of a program and stays as it is.
fn drop_unused(mut m: Ir, mut o: Opt) -> bool {
    ints_fill(o.cg.live, m.names.start.n, 0)
    o.work.n = 0
    mut f = 0
    while f < m.fun.n {
        if m.fun.first[f] >= 0 && ((m.fun.attr[f] & A_EXPORT()) != 0 || name_is(m.names, m.fun.name[f], "main")) { lv_name(m, o, m.fun.name[f]) }
        f += 1
    }
    if o.work.n == 0 { return false }
    while o.work.n > 0 {
        let name = ints_pop(o.work)
        let g = fun_find(m, name)
        if g >= 0 { lv_fun(m, o, g) }
        let d = dat_find(m, o, name)
        if d >= 0 {
            mut i = 0
            while i < m.dat.nrel.d[d] {
                lv_name(m, o, m.pool.d[m.dat.rel.d[d] + 2 * i + 1])
                i += 1
            }
        }
    }
    let before = o.changed
    f = 0
    while f < m.fun.n {
        if m.fun.first[f] >= 0 && o.cg.live.d[m.fun.name[f]] == 0 {
            m.fun.first[f] = 0 - 1
            m.fun.last[f] = 0 - 1
            m.fun_of.d[m.fun.name[f]] = 0
            o.changed += 1
        }
        f += 1
    }
    drop_data(m, o)
    return o.changed != before
}

fn lv_fun(m: Ir, mut o: Opt, f: int) {
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.op[v] == O_CALL() || m.ins.op[v] == O_ADDR() { lv_name(m, o, m.ins.x[v]) }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
}

fn drop_data(mut m: Ir, mut o: Opt) {
    mut to = 0
    mut i = 0
    while i < m.dat.name.n {
        if o.cg.live.d[m.dat.name.d[i]] == 1 {
            m.dat.name.d[to] = m.dat.name.d[i]
            m.dat.align.d[to] = m.dat.align.d[i]
            m.dat.start.d[to] = m.dat.start.d[i]
            m.dat.size.d[to] = m.dat.size.d[i]
            m.dat.mode.d[to] = m.dat.mode.d[i]
            m.dat.rel.d[to] = m.dat.rel.d[i]
            m.dat.nrel.d[to] = m.dat.nrel.d[i]
            to += 1
        }
        i += 1
    }
    if to == m.dat.name.n { return }
    o.changed += m.dat.name.n - to
    m.dat.name.n = to
    m.dat.align.n = to
    m.dat.start.n = to
    m.dat.size.n = to
    m.dat.mode.n = to
    m.dat.rel.n = to
    m.dat.nrel.n = to
    dat_index(o, m)
}

// ---- the size of a function and what makes it simpler ---------------------------------------------------
fn cost_of(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if op <= O_PHI() || op == O_UNDEF() || op == O_SLOT() || op == O_JMP() || op == O_RET() || op == O_UNREACH() || op == O_EXTENT() { return 0 }
    if op_is_call(op) { return 3 }
    return 1
}

fn weigh(m: Ir, mut o: Opt, f: int) {
    ints_to(o.cg.size, m.fun.n, 0)
    ints_to(o.cg.room, m.fun.n, 0)
    ints_to(o.cg.keen, m.fun.n, 0)
    mut size = 0
    mut room = 0
    mut keen = 0
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let op = m.ins.op[v]
            size += cost_of(m, v)
            if op == O_SLOT() { room += m.ins.x[v] }
            if op == O_ICMP() || op == O_BR() || op == O_SWITCH() || op == O_LOAD() || op == O_STORE() {
                keen = bor(keen, keen_on(m, m.ins.a[v]))
                if op == O_ICMP() { keen = bor(keen, keen_on(m, m.ins.b[v])) }
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    o.cg.size.d[f] = size
    o.cg.room.d[f] = room
    o.cg.keen.d[f] = keen
}

fn keen_on(m: Ir, v: int) -> int {
    if m.ins.op[v] != O_PARAM() { return 0 }
    return 1 << min2(m.ins.x[v], 62)
}

// ---- which calls are expanded ------------------------------------------------------------------------------
fn IN_SMALL() -> int { return 12 }      // always
fn IN_KEEN() -> int { return 60 }       // an argument is a constant or a slot the callee looks at
fn IN_LOOP() -> int { return 100 }
fn IN_ONLY() -> int { return 1000 }     // the only call of a function that then disappears
fn IN_MOST() -> int { return 5000 }     // no function grows beyond this

fn in_wanted(m: Ir, o: Opt, f: int, v: int, g: int, level: int) -> bool {
    let attr = m.fun.attr[g]
    // Functions that reach each other: one direction only, so that expanding ends
    if g == f || (o.cg.scc.d[g] == o.cg.scc.d[f] && o.cg.place.d[g] > o.cg.place.d[f]) { return false }
    if (attr & A_INLINE()) != 0 { return true }
    if level == 0 || (attr & A_NOINLINE()) != 0 || (attr & (A_NORET() + A_COLD())) != 0 { return false }
    if (m.ins.k[v] & (A_NORET() + A_COLD())) != 0 { return false }
    // A large scratch buffer belongs to the path that uses it. Expanding
    // such a call reserves the space even on every unrelated fast path.
    if o.cg.room.d[g] > 32768 { return false }
    let size = o.cg.size.d[g]
    if size <= IN_SMALL() / 2 { return true }
    if o.cg.size.d[f] + size > IN_MOST() { return false }
    // Every activation of a recursive function pays for the slots
    if o.cg.loops.d[f] == 1 && o.cg.room.d[g] > 256 { return false }
    if size <= IN_SMALL() { return true }
    let b = m.ins.blk[v]
    if o.fl.value.d[b] == 1 { return false }
    // A field travels through both in registers (opt_carry.r), and f runs again and again without a loop
    if level == 2 && o.cg.loops.d[f] == 1 && o.cg.loops.d[g] == 0 && o.cg.redo.d[g] == 1 && size <= IN_KEEN() { return true }
    if o.cg.uses.d[g] == 1 && o.cg.taken.d[g] == 0 && (attr & A_EXPORT()) == 0 && size <= IN_ONLY() { return true }
    if o.g.depth.d[b] > 0 && size <= IN_LOOP() { return true }
    return size <= IN_KEEN() && in_gains(m, o, v, g)
}

fn in_gains(m: Ir, o: Opt, v: int, g: int) -> bool {
    mut i = 0
    while i < m.ins.b[v] {
        let u = use_at(m, v, i)
        if (o.cg.keen.d[g] >> min2(i, 62)) & 1 == 1 {
            let op = m.ins.op[u]
            if op == O_CONST() || op == O_SLOT() || op == O_ADDR() { return true }
        }
        i += 1
    }
    return false
}

// Expands calls in function f; the graph has to be built anew behind it
fn inline_calls(mut m: Ir, mut o: Opt, f: int, level: int) -> bool {
    gather_projs(m, f)
    mark_cold(m, o)
    o.cg.todo.n = 0
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        mut v = m.blk.first[b]
        while v >= 0 {
            let g = called_fun(m, v)
            if g >= 0 {
                if in_fits(m, v, g) { if in_wanted(m, o, f, v, g, level) {
                    ints_push(o.cg.todo, v)
                    o.cg.size.d[f] += o.cg.size.d[g]
                } }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    if o.cg.todo.n == 0 { return false }
    // The last call of a block first: the rest of the block is moved once
    i = o.cg.todo.n - 1
    while i >= 0 {
        let v = o.cg.todo.d[i]
        in_expand(m, o, f, v, called_fun(m, v))
        i -= 1
    }
    m.curfn = f
    in_settle(m, o, f)
    o.changed += 1
    return true
}

// Arguments must have the types of the parameters, which the verifier has seen to unless the callee was changed
fn in_fits(m: Ir, v: int, g: int) -> bool { return m.ins.b[v] == m.fun.nparams[g] }

// Further results of a call stand right behind it
fn gather_projs(mut m: Ir, f: int) {
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let next = m.ins.nx[v]
            if m.ins.op[v] == O_PROJ() { if !is_near(m, v) {
                ins_unlink(m, v)
                ins_link_after(m, v, m.ins.a[v])
            } }
            v = next
        }
        b = m.blk.nx[b]
    }
}

// Does proj v follow its call or another proj of the same call?
fn is_near(m: Ir, v: int) -> bool {
    let q = m.ins.pv[v]
    if q < 0 { return false }
    return q == m.ins.a[v] || (m.ins.op[q] == O_PROJ() && m.ins.a[q] == m.ins.a[v])
}

// Redirects the uses of values that were replaced, in blocks that are not reached as well
fn in_settle(mut m: Ir, mut o: Opt, f: int) {
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            settle(m, o, v)
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    if o.hasty {
        cfg_order(o.g, m, f)
        settle_all(m, o)
    }
}

// A slot of the callee is used by every round of the loops around the call
fn in_spoil(mut m: Ir, o: Opt, call: int) {
    mut h = o.g.header.d[m.ins.blk[call]]
    while h >= 0 {
        m.blk.facts[h] = 0
        // The loop around contains the immediate dominator of the header; a loop next to it may come first
        h = o.g.header.d[o.g.order.d[o.g.idom.d[o.g.num.d[h]]]]
    }
}

// Everything behind instruction v goes to a new block, whose number is the answer
fn split_after(mut m: Ir, v: int) -> int {
    let b = m.ins.blk[v]
    let next = blk_new(m)
    blk_place_after(m, next, b)
    let first = m.ins.nx[v]
    if first < 0 { return next }
    m.blk.first[next] = first
    m.blk.last[next] = m.blk.last[b]
    m.blk.last[b] = v
    m.ins.nx[v] = 0 - 1
    m.ins.pv[first] = 0 - 1
    mut w = first
    while w >= 0 {
        m.ins.blk[w] = next
        w = m.ins.nx[w]
    }
    let n = n_succ(m, next)
    mut i = 0
    while i < n {
        fl_rename_edge(m, succ_at(m, next, i), b, next)
        i += 1
    }
    return next
}

// The body of g takes the place of call v in function f
fn in_expand(mut m: Ir, mut o: Opt, f: int, v: int, g: int) { in_put(m, o, f, v, g, m.fun.first[g]) }

// The same with the body that begins with block `first`
fn in_put(mut m: Ir, mut o: Opt, f: int, v: int, g: int, first: int) {
    m.curfn = f
    let b = m.ins.blk[v]
    let rest = split_after(m, v)
    let old_blocks = m.blk.n
    let old_rows = m.ins.n
    o.cg.rets.n = 0
    // The copies stand in a context of their own; those that had one get it behind the new one
    let base = context_new(m, m.ins.pos[v], m.fun.name[g])
    o.cg.rows.n = 0
    // Rows first, operands later: a phi may name a value that comes further down
    ints_to(o.fl.value, m.blk.n, 0)
    mut at = b
    mut q = first
    while q >= 0 {
        let n = blk_new(m)
        blk_place_after(m, n, at)
        at = n
        m.blk.facts[n] = m.blk.facts[q]
        o.fl.value.d[q] = n
        q = m.blk.nx[q]
    }
    // All of the callee's slots belong below the caller's, in their
    // original order. A fresh head on every insertion reverses the
    // regions that a failed task visits when it unwinds.
    let before = m.blk.first[m.fun.first[f]]
    q = first
    while q >= 0 {
        in_copy_block(m, o, before, v, q, base)
        q = m.blk.nx[q]
    }
    if m.pushes.n > 0 { cp_clones(m, o, g, old_rows) }
    // Targets and operands of the copies
    q = old_blocks
    let end_blocks = m.blk.n
    while q < end_blocks {
        mut w = m.blk.first[q]
        while w >= 0 {
            in_translate(m, o, w)
            w = m.ins.nx[w]
        }
        q += 1
    }
    in_results(m, o, v, g, rest)
    m.cur = b
    ins_remove(m, v)
    ir_jmp(m, o.fl.value.d[first])
    o.cg.uses.d[g] -= 1
}

// Context x of the callee as it is in the copy: what it was expanded from stands in `base` now. o.cg.rows: pairs of old and new ones
fn in_context(mut m: Ir, mut o: Opt, x: int, base: int) -> int {
    if x == 0 || base == 0 { return base }
    for i in irange(0, o.cg.rows.n / 2) { if o.cg.rows.d[2 * i] == x { return o.cg.rows.d[2 * i + 1] } }
    let call = context_call(m, x)
    let up = in_context(m, o, pos_context(call), base)
    let made = context_new(m, pos_within(call, up), context_name(m, x))
    ints_push(o.cg.rows, x)
    ints_push(o.cg.rows, made)
    return made
}

fn in_copy_block(mut m: Ir, mut o: Opt, before: int, call: int, q: int, base: int) {
    let n = o.fl.value.d[q]
    mut w = m.blk.first[q]
    while w >= 0 {
        let op = m.ins.op[w]
        ints_to(o.fl.map, m.ins.n + 1, 0 - 1)
        if op == O_PARAM() {
            o.fl.map.d[w] = use_at(m, call, m.ins.x[w])
        } else {
            let c = copy_ins(m, w)
            o.fl.map.d[w] = c
            if m.ins.pos[c] != 0 { m.ins.pos[c] = pos_within(m.ins.pos[c], in_context(m, o, pos_context(m.ins.pos[c]), base)) }
            if op == O_SLOT() {
                in_spoil(m, o, call)
                ins_link_before(m, c, before)
            } else {
                ins_link_last(m, c, n)
            }
            // What the callee was promised about its memory holds for one activation only
            if op == O_LOAD() || op == O_STORE() { m.ins.k[c] = m.ins.k[c] & (255 + MF_ANY() + MF_FREE()) }
            let h = called_fun(m, c)
            if h >= 0 { o.cg.uses.d[h] += 1 }
        }
        w = m.ins.nx[w]
    }
}

fn in_translate(mut m: Ir, mut o: Opt, w: int) {
    let op = m.ins.op[w]
    let n = n_uses(m, w)
    mut i = 0
    while i < n {
        let u = use_at(m, w, i)
        if u >= 0 { set_use(m, w, i, o.fl.map.d[u]) }
        i += 1
    }
    if op == O_PHI() {
        i = 0
        while i < n {
            let p = m.ins.a[w] + 2 * i
            m.pool.d[p] = o.fl.value.d[m.pool.d[p]]
            i += 1
        }
    } else if op == O_JMP() || op == O_BR() || op == O_SWITCH() {
        let k = n_succ(m, m.ins.blk[w])
        i = 0
        while i < k {
            set_succ(m, m.ins.blk[w], i, o.fl.value.d[succ_at(m, m.ins.blk[w], i)])
            i += 1
        }
    } else if op == O_RET() {
        ints_push(o.cg.rets, m.ins.blk[w])
        ints_push(o.cg.rets, m.ins.a[w])
    }
}

// Every return jumps behind the call; the results are the operands of the only return, or phis
fn in_results(mut m: Ir, mut o: Opt, v: int, g: int, rest: int) {
    let n = o.cg.rets.n / 2
    let nrets = m.fun.nrets[g]
    let at = m.blk.first[rest]
    o.list.n = 0
    mut i = 0
    while i < nrets {
        let ty = m.pool.d[m.fun.rets[g] + i]
        if n == 0 {
            ints_push(o.list, put_in(m, at, O_UNDEF(), ty, 0 - 1, 0 - 1, 0, 0))
        } else if n == 1 {
            ints_push(o.list, m.pool.d[o.cg.rets.d[1] + i])
        } else {
            let pairs = m.pool.n
            mut j = 0
            while j < n {
                ints_push(m.pool, o.cg.rets.d[2 * j])
                ints_push(m.pool, m.pool.d[o.cg.rets.d[2 * j + 1] + i])
                j += 1
            }
            ints_push(o.list, put_in(m, at, O_PHI(), ty, pairs, n, 0, 0))
        }
        i += 1
    }
    i = 0
    while i < n {
        to_jump(m, o.cg.rets.d[2 * i], rest)
        i += 1
    }
    mut w = at
    while m.ins.op[w] == O_PROJ() && m.ins.a[w] == v {
        let next = m.ins.nx[w]
        known_early(o, m, w)
        m.ins.fwd[w] = o.list.d[m.ins.x[w]]
        ins_remove(m, w)
        w = next
    }
    known_early(o, m, v)
    if nrets > 0 { m.ins.fwd[v] = o.list.d[0] }
}

// ---- a function in its own body --------------------------------------------------------------------------
// A function that calls itself in two places and more spends most of its time with entering and leaving:
// half of the activations of a binary tree are leaves. Its body is put in place of its own calls, a few levels deep.
fn DEEP_LEVELS() -> int { return 3 }
fn DEEP_SIZE() -> int { return 240 }    // a function does not grow beyond this

// Levels that pay for function f, 0 = none
fn deep_levels(mut m: Ir, mut o: Opt, f: int) -> int {
    if o.cg.loops.d[f] == 0 || (m.fun.attr[f] & A_NOINLINE()) != 0 { return 0 }
    // On ARM limit expansion to short traversals and routines
    // passing state from one recursive call into the next.
    let arm = m.ops.flags[O_NO_RECORDS()] == 0
    mut threaded = false
    mut loads = 0
    mut first = 0 - 1
    // Every activation would pay for the slots of all levels
    if o.cg.room.d[f] > 0 { return 0 }
    mark_cold(m, o)
    mut sites = 0
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        // A call at the end becomes a loop, which is better
        if last_call(m, f, b) >= 0 { return 0 }
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.op[v] == O_SLOT() { return 0 }
            if m.ins.op[v] == O_LOAD() { loads += 1 }
            if called_fun(m, v) == f {
                if arm && first >= 0 {
                    if !dominates(o.g, m.ins.blk[first], b) { return 0 }
                    for j in irange(0, m.ins.b[v]) {
                        let x = use_at(m, v, j)
                        if m.ins.op[x] == O_PROJ() && m.ins.a[x] == first { threaded = true }
                    }
                }
                first = v
                if o.fl.value.d[b] == 1 || o.g.depth.d[b] > 0 || !in_fits(m, v, f) || (m.ins.k[v] & (A_NORET() + A_COLD())) != 0 { return 0 }
                sites += 1
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    if arm {
        if sites != 2 || o.cg.size.d[f] > 48 { return 0 }
        if !threaded && (m.fun.nrets[f] != 1 || loads < 2) { return 0 }
        return 2
    }
    if sites < 2 { return 0 }
    mut levels = 0
    mut row = sites
    mut bodies = 1 + sites
    while levels < DEEP_LEVELS() && bodies * o.cg.size.d[f] <= DEEP_SIZE() {
        levels += 1
        row *= sites
        bodies += row
    }
    // One level gains less than the loop that the last call may become
    return if levels < 2 { 0 } else { levels }
}

fn deepen(mut m: Ir, mut o: Opt, f: int) -> bool {
    if rec_window(m, o, f) { return true }
    let levels = deep_levels(m, o, f)
    if levels == 0 { return false }
    if m.ops.flags[O_NO_RECORDS()] == 0 && acc_tail_loop(m, o, f) { return true }
    m.curfn = f
    gather_projs(m, f)
    let body = deep_body(m, o, f)
    for level in irange(0, levels) {
        o.cg.todo.n = 0
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                if called_fun(m, v) == f { ints_push(o.cg.todo, v) }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
        // The last call of a block first, as in inline_calls
        mut i = o.cg.todo.n - 1
        while i >= 0 {
            in_put(m, o, f, o.cg.todo.d[i], f, body)
            i -= 1
        }
        in_settle(m, o, f)
    }
    o.changed += 1
    return true
}

// A copy of the blocks of f that belongs to no function: what is put in place while f itself grows
fn deep_body(mut m: Ir, mut o: Opt, f: int) -> int {
    let old = m.blk.n
    ints_to(o.fl.value, old, 0)
    mut q = m.fun.first[f]
    while q >= 0 {
        let n = blk_new(m)
        m.blk.facts[n] = m.blk.facts[q]
        m.blk.fun[n] = f
        if n > old { m.blk.nx[n - 1] = n }
        o.fl.value.d[q] = n
        q = m.blk.nx[q]
    }
    q = m.fun.first[f]
    while q >= 0 {
        mut w = m.blk.first[q]
        while w >= 0 {
            let c = copy_ins(m, w)
            ints_to(o.fl.map, m.ins.n + 1, 0 - 1)
            o.fl.map.d[w] = c
            ins_link_last(m, c, o.fl.value.d[q])
            w = m.ins.nx[w]
        }
        q = m.blk.nx[q]
    }
    for n in irange(old, m.blk.n) {
        mut w = m.blk.first[n]
        while w >= 0 {
            in_translate(m, o, w)
            w = m.ins.nx[w]
        }
    }
    return old
}
