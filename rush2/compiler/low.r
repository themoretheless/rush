// State of the lowering and its machinery without syntax: parts, values, variables, journal, joins, loops. Design: docs/lower.md
//
// A part is a number: >= 0 a value of RIR, -1 undefined, below that something known while compiling: a thing (closure, function;
// even: -2 - 2 * row) or a load that has not been written yet (odd: -3 - 2 * row). `real` turns the last sort into a value.
// A value is a place in g.vp: its parts, in front of them the place it was read from, who holds its memory (a variable of the trace, mt.r), the path there and
// how it was reached (MF_*).
// The parts of all variables stand in g.cur; every change since the oldest open join is in the journal g.jr.

struct Joins {
    row: Ints,                          // layout of the value that arrives, 0 = none
    mark: Ints, vtop: Ints,             // journal and variables when it was opened
    first: Ints, last: Ints, n: Ints,   // edges
    open: Ints,                         // joins that are open, the newest last
    done: Ints,                         // 1 = closed
    enext: Ints, eins: Ints, eside: Ints,       // edges: next one, the jump, which target of it (-1: jmp)
    eval: Ints, echg: Ints, en: Ints,           // parts in p; changed variables in p: (index, part) pairs, number
    p: Ints
}

// Loops being built. phis in p: index in cur, phi, part in front of the loop
struct Loops {
    head: Ints, pre: Ints, ph: Ints, n: Ints, vtop: Ints, mark: Ints,
    p: Ints
}

// Things known while compiling: what, and up to three numbers
struct Things { k: Ints, a: Ints, b: Ints, c: Ints }

// Loads that nobody needed so far: behind which instruction, base, index, offset, k of the load, type; the value once it exists
struct Lazy { after: Ints, base: Ints, index: Ints, off: Ints, k: Ints, ty: Ints, val: Ints }

// Constants and other values of the entry block, found again by (operation, type, number)
struct Roots { slot: i64_buf, stamp: i64_buf, n: int, turn: int, last: int }

struct Low {
    m: Ir, l: Lays,
    vp: Ints, cur: Ints,
    jr: Ints, js: Ints,                 // journal: index, old part, old js; index to 1 + its newest entry
    jtop: int,                          // entries in front of the newest open join, -1 = nothing is open
    j: Joins, lo: Loops, th: Things, lz: Lazy, ro: Roots,
    dead: int,                          // 1 = the current place cannot be reached: nothing is written
    seen: Ints, stamp: int,             // index in cur to the last stamp it got
    w: Ints,                            // scratch
    from: int, moved: int,              // first instruction of the function; 1 = some values were replaced
    t: Mt,                              // what happens to memory, mt.r
    s: Walk                             // state of the walk over the tree, low_walk.r
}

// Kinds of things
fn CT_CLOSURE() -> int { return 1 }     // a = node, b = activation that made it
fn CT_FN() -> int { return 2 }          // a = function, b = list of concrete type arguments
fn CT_VARIANT() -> int { return 3 }     // a = type of the enum, b = variant: a constructor used as a function
fn CT_ROUND() -> int { return 4 }       // a = row of a `for` whose body is called for every element
fn CT_DYN() -> int { return 8 }         // a stored closure where a function is wanted: a = its value, b = its type K_DFN
fn CT_MIXED() -> int { return 5 }       // different things came together here; an error for whoever uses it

fn joins_new() -> Joins {
    return Joins { row: ints_new(256), mark: ints_new(256), vtop: ints_new(256), first: ints_new(256), last: ints_new(256), n: ints_new(256),
                   open: ints_new(64), done: ints_new(256), enext: ints_new(256), eins: ints_new(256), eside: ints_new(256), eval: ints_new(256),
                   echg: ints_new(256), en: ints_new(256), p: ints_new(1024) }
}
fn loops_new() -> Loops {
    return Loops { head: ints_new(64), pre: ints_new(64), ph: ints_new(64), n: ints_new(64), vtop: ints_new(64), mark: ints_new(64), p: ints_new(256) }
}
fn things_new() -> Things { return Things { k: ints_new(64), a: ints_new(64), b: ints_new(64), c: ints_new(64) } }
fn lazy_new() -> Lazy {
    return Lazy { after: ints_new(256), base: ints_new(256), index: ints_new(256), off: ints_new(256), k: ints_new(256), ty: ints_new(256), val: ints_new(256) }
}
fn roots_new() -> Roots { return Roots { slot: i64_buf(1024), stamp: i64_buf(1024), n: 0, turn: 0, last: 0 - 1 } }

// ---- beginning and end of a function ---------------------------------------------------------------
// The entry block is made and is the current one
fn fn_begin(mut g: Low) {
    g.vp.n = 0
    for i in irange(0, no_val() + 1) { ints_push(g.vp, 0) }
    g.cur.n = 0
    g.jr.n = 0
    g.js.n = 0
    g.jtop = 0 - 1
    g.j.row.n = 0 ; g.j.mark.n = 0 ; g.j.vtop.n = 0 ; g.j.first.n = 0 ; g.j.last.n = 0 ; g.j.n.n = 0 ; g.j.open.n = 0 ; g.j.done.n = 0
    g.j.enext.n = 0 ; g.j.eins.n = 0 ; g.j.eside.n = 0 ; g.j.eval.n = 0 ; g.j.echg.n = 0 ; g.j.en.n = 0 ; g.j.p.n = 0
    g.lo.head.n = 0 ; g.lo.pre.n = 0 ; g.lo.ph.n = 0 ; g.lo.n.n = 0 ; g.lo.vtop.n = 0 ; g.lo.mark.n = 0 ; g.lo.p.n = 0
    g.th.k.n = 0 ; g.th.a.n = 0 ; g.th.b.n = 0 ; g.th.c.n = 0
    g.lz.after.n = 0 ; g.lz.base.n = 0 ; g.lz.index.n = 0 ; g.lz.off.n = 0 ; g.lz.k.n = 0 ; g.lz.ty.n = 0 ; g.lz.val.n = 0
    g.ro.turn += 1
    g.ro.n = 0
    g.ro.last = 0 - 1
    g.dead = 0
    g.from = g.m.ins.n
    g.moved = 0
    let b = blk_new(g.m)
    blk_place(g.m, b)
    g.m.cur = b
}

// Uses of values that were replaced get the new ones. All instructions since fn_begin belong to this function
fn fn_end(mut g: Low) {
    if g.moved == 0 { return }
    mut v = g.from
    while v < g.m.ins.n {
        if g.m.ins.blk[v] >= 0 { resolve_uses(g.m, v) }
        v += 1
    }
}

// ---- values that stand in the entry block --------------------------------------------------------------
fn roots_grow(mut g: Low) {
    let n = len(g.ro.slot) * 2
    mut slot = i64_buf(n)
    mut stamp = i64_buf(n)
    mut i = 0
    while i < len(g.ro.slot) {
        if g.ro.stamp[i] == g.ro.turn {
            let v = g.ro.slot[i]
            mut p = root_hash(g.m.ins.op[v], g.m.ins.ty[v], g.m.ins.x[v]) & (n - 1)
            while stamp[p] == g.ro.turn { p = (p + 1) & (n - 1) }
            slot[p] = v
            stamp[p] = g.ro.turn
        }
        i += 1
    }
    g.ro.slot = slot
    g.ro.stamp = stamp
}

fn root_hash(op: int, ty: int, x: int) -> int {
    let h = (x ^ (x >> 23) ^ (op * 64 + ty) * 40503) & 1073741823
    return h ^ (h >> 9)
}

// A constant, an address or an undefined value: one instruction for the whole function, in the entry block
fn root(mut g: Low, op: int, ty: int, x: int) -> int {
    if g.ro.n * 2 >= len(g.ro.slot) { roots_grow(g) }
    let mask = len(g.ro.slot) - 1
    mut p = root_hash(op, ty, x) & mask
    while g.ro.stamp[p] == g.ro.turn {
        let v = g.ro.slot[p]
        if g.m.ins.x[v] == x && g.m.ins.op[v] == op && g.m.ins.ty[v] == ty { return v }
        p = (p + 1) & mask
    }
    let fresh = root_link(g, op, ty, x, 0)
    g.ro.slot[p] = fresh
    g.ro.stamp[p] = g.ro.turn
    g.ro.n += 1
    return fresh
}

fn root_link(mut g: Low, op: int, ty: int, x: int, k: int) -> int {
    let pos = g.m.pos
    g.m.pos = 0
    let v = ins_free(g.m, op, ty, 0 - 1, 0 - 1, 0 - 1, x, k)
    g.m.pos = pos
    let entry = g.m.fun.first[g.m.curfn]
    if g.ro.last >= 0 {
        ins_link_after(g.m, v, g.ro.last)
    } else if g.m.blk.first[entry] < 0 {
        ins_link_last(g.m, v, entry)
    } else {
        ins_link_before(g.m, v, g.m.blk.first[entry])
    }
    g.ro.last = v
    return v
}

fn kst(mut g: Low, ty: int, x: int) -> int { return root(g, O_CONST(), ty, if ty == T_I32() { (x << 32) >> 32 } else if ty == T_F32() { x & 4294967295 } else { x }) }
fn num(mut g: Low, x: int) -> int { return root(g, O_CONST(), T_I64(), x) }
fn truth(mut g: Low, c: bool) -> int { return root(g, O_CONST(), T_I32(), b2i(c)) }
fn undef(mut g: Low, ty: int) -> int { return root(g, O_UNDEF(), ty, 0) }
fn addr_of(mut g: Low, name: int) -> int { return root(g, O_ADDR(), T_I64(), name) }
// An area of the frame; every call makes a new one
fn slot_new(mut g: Low, bytes: int, align: int) -> int { return root_link(g, O_SLOT(), T_I64(), bytes, align) }

fn is_kst(g: Low, v: int) -> bool { return v >= 0 && g.m.ins.op[v] == O_CONST() }

// ---- parts -------------------------------------------------------------------------------------------------
fn thing_new(mut g: Low, k: int, a: int, b: int, c: int) -> int {
    ints_push(g.th.k, k)
    ints_push(g.th.a, a)
    ints_push(g.th.b, b)
    return 0 - 2 - 2 * ints_push(g.th.c, c)
}
fn is_thing(p: int) -> bool { return p < 0 - 1 && (p & 1) == 0 }
fn thing_row(p: int) -> int { return (0 - 2 - p) / 2 }

// The value of a part; things stay what they are
fn real(mut g: Low, p: int) -> int {
    if p >= 0 {
        if g.m.ins.fwd[p] == p { return p }
        return resolve(g.m, p)
    }
    if p == 0 - 1 || (p & 1) == 0 { return p }
    let i = (0 - 3 - p) / 2
    if g.lz.val.d[i] < 0 {
        let v = ins_free(g.m, O_LOAD(), g.lz.ty.d[i], g.lz.base.d[i], g.lz.index.d[i], 0 - 1, g.lz.off.d[i], g.lz.k.d[i])
        ins_link_after(g.m, v, g.lz.after.d[i])
        g.lz.val.d[i] = v
    }
    let r = g.lz.val.d[i]
    if g.m.ins.fwd[r] == r { return r }
    return resolve(g.m, r)
}

// ---- writing instructions ------------------------------------------------------------------------------------
// Nothing is written where control does not come
fn put1(mut g: Low, op: int, ty: int, a: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    return emit(g.m, op, ty, real(g, a), 0 - 1, 0 - 1, 0, 0)
}
fn put2(mut g: Low, op: int, ty: int, a: int, b: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    return emit(g.m, op, ty, x, real(g, b), 0 - 1, 0, 0)
}
fn put3(mut g: Low, op: int, ty: int, a: int, b: int, c: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    let y = real(g, b)
    return emit(g.m, op, ty, x, y, real(g, c), 0, 0)
}
fn put_site(mut g: Low, op: int, ty: int, a: int, b: int, site: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    return emit(g.m, op, ty, x, real(g, b), 0 - 1, site, 0)
}
fn put_conv(mut g: Low, op: int, ty: int, a: int, from: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    return emit(g.m, op, ty, real(g, a), 0 - 1, 0 - 1, 0, from)
}

// A load at base[index << scale + off]; k = format, scale, flags, tag
fn put_load(mut g: Low, ty: int, base: int, index: int, off: int, k: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, base)
    return emit(g.m, O_LOAD(), ty, x, real(g, index), 0 - 1, off, k)
}
fn put_store(mut g: Low, base: int, index: int, off: int, k: int, v: int) {
    if g.dead == 1 { return }
    let x = real(g, base)
    let y = real(g, index)
    emit(g.m, O_STORE(), T_NONE(), x, y, real(g, v), off, k)
}

// The same load, written behind instruction `after` when somebody asks for its value
fn load_later(mut g: Low, after: int, ty: int, base: int, index: int, off: int, k: int) -> int {
    ints_push(g.lz.after, after)
    ints_push(g.lz.base, base)
    ints_push(g.lz.index, index)
    ints_push(g.lz.off, off)
    ints_push(g.lz.k, k)
    ints_push(g.lz.ty, ty)
    return 0 - 3 - 2 * ints_push(g.lz.val, 0 - 1)
}

// Can loads be written behind the last instruction of the current block later on? Not behind a phi: it may disappear
fn late_place(g: Low) -> int {
    let t = g.m.blk.last[g.m.cur]
    if t < 0 { return 0 - 1 }
    if g.m.ins.op[t] == O_PHI() { return 0 - 1 }
    return t
}

// ---- values ----------------------------------------------------------------------------------------------------
fn val_head(mut g: Low) {
    ints_push(g.vp, 0)
    ints_push(g.vp, 0 - 1)
    ints_push(g.vp, 0)
    ints_push(g.vp, 0)
}
fn val_new(mut g: Low, n: int) -> int {
    val_head(g)
    let v = g.vp.n
    ints_room(g.vp, n)
    for i in irange(0, n) { g.vp.d[v + i] = 0 - 1 }
    g.vp.n = v + n
    return v
}
fn val1(mut g: Low, p: int) -> int {
    val_head(g)
    return ints_push(g.vp, p)
}
fn val2(mut g: Low, p: int, q: int) -> int {
    let v = val1(g, p)
    ints_push(g.vp, q)
    return v
}
fn part(g: Low, v: int, i: int) -> int { return g.vp.d[v + i] }
fn part_set(mut g: Low, v: int, i: int, p: int) { g.vp.d[v + i] = p }
fn no_val() -> int { return 4 }                          // the value without parts
fn holder(g: Low, v: int) -> int { return g.vp.d[v - 3] }    // -1: nobody, the value is plain or refers to constants
fn hold_path(g: Low, v: int) -> int { return g.vp.d[v - 2] }
fn hold_way(g: Low, v: int) -> int { return g.vp.d[v - 1] }
fn hold_set(mut g: Low, v: int, who: int, path: int, way: int) {
    if v == no_val() { return }
    g.vp.d[v - 3] = who
    g.vp.d[v - 2] = path
    g.vp.d[v - 1] = way
    g.vp.d[v - 4] = 0
}
// The place that value v was read from as a whole, 0 = nobody knows. Whoever takes the value and leaves the place empty needs it
fn src_of(g: Low, v: int) -> int { return g.vp.d[v - 4] }
fn src_set(mut g: Low, v: int, p: int) { if v != no_val() { g.vp.d[v - 4] = p } }
fn hold_as(mut g: Low, v: int, like: int) { hold_set(g, v, holder(g, like), hold_path(g, like), hold_way(g, like)) }
// n parts of a value from part `at` on, held by the same
fn val_part(mut g: Low, v: int, at: int, n: int) -> int {
    let r = val_new(g, n)
    for i in irange(0, n) { g.vp.d[r + i] = g.vp.d[v + at + i] }
    hold_as(g, r, v)
    return r
}
fn val_put(mut g: Low, to: int, at: int, v: int, n: int) { for i in irange(0, n) { g.vp.d[to + at + i] = g.vp.d[v + i] } }

// ---- variables: parts in cur --------------------------------------------------------------------------------------
// Room for n parts of a new variable; nothing older than it can be restored to a time without it, so no journal
fn cur_new(mut g: Low, n: int) -> int {
    let at = g.cur.n
    for i in irange(0, n) {
        ints_push(g.cur, 0 - 1)
        ints_push(g.js, 0)
        ints_push(g.seen, 0)
    }
    while g.seen.n < g.cur.n { ints_push(g.seen, 0) }
    return at
}

fn cur_set(mut g: Low, i: int, p: int) {
    if g.cur.d[i] == p { return }
    if g.js.d[i] <= g.jtop {
        let e = g.jr.n
        ints_push(g.jr, i)
        ints_push(g.jr, g.cur.d[i])
        ints_push(g.jr, g.js.d[i])
        g.js.d[i] = e / 3 + 1
    }
    g.cur.d[i] = p
}

// Back to the values at a mark
fn cur_back(mut g: Low, mark: int) {
    mut e = g.jr.n
    while e > mark * 3 {
        e -= 3
        let i = g.jr.d[e]
        g.cur.d[i] = g.jr.d[e + 1]
        g.js.d[i] = g.jr.d[e + 2]
    }
    g.jr.n = min2(g.jr.n, mark * 3)
}

// ---- joins --------------------------------------------------------------------------------------------------------------
fn lay_parts(g: Low, row: int) -> int { return g.l.r.n.d[row] }

// A value that lives in memory contributes a single address. Its row
// has no scalar descriptors: at may already point past the end of st.
fn lay_part_type(g: Low, row: int, i: int) -> int {
    if g.l.r.mem.d[row] == 1 { return T_I64() }
    return g.l.st.d[g.l.r.at.d[row] + i]
}

fn join_open(mut g: Low, row: int) -> int {
    ints_push(g.j.row, row)
    ints_push(g.j.mark, g.jr.n / 3)
    ints_push(g.j.vtop, g.cur.n)
    ints_push(g.j.first, 0 - 1)
    ints_push(g.j.last, 0 - 1)
    ints_push(g.j.done, 0)
    let j = ints_push(g.j.n, 0)
    ints_push(g.j.open, j)
    g.jtop = g.jr.n / 3
    return j
}

// One more way into join j: target `side` of the jump `ins` (-1: jmp), with the parts of value v
fn edge_new(mut g: Low, j: int, ins: int, side: int, v: int) {
    let e = ints_push(g.j.enext, 0 - 1)
    ints_push(g.j.eins, ins)
    ints_push(g.j.eside, side)
    ints_push(g.j.eval, g.j.p.n)
    for i in irange(0, lay_parts(g, g.j.row.d[j])) { ints_push(g.j.p, g.vp.d[v + i]) }
    ints_push(g.j.echg, g.j.p.n)
    g.stamp += 1
    let top = g.j.vtop.d[j]
    mut n = 0
    mut k = g.j.mark.d[j] * 3
    while k < g.jr.n {
        let i = g.jr.d[k]
        if i < top && g.seen.d[i] != g.stamp {
            g.seen.d[i] = g.stamp
            ints_push(g.j.p, i)
            ints_push(g.j.p, g.cur.d[i])
            n += 1
        }
        k += 3
    }
    ints_push(g.j.en, n)
    if g.j.first.d[j] < 0 { g.j.first.d[j] = e } else { g.j.enext.d[g.j.last.d[j]] = e }
    g.j.last.d[j] = e
    g.j.n.d[j] += 1
}

// Leave for join j with value v
fn edge_to(mut g: Low, j: int, v: int) {
    if g.dead == 1 { return }
    let t = ir_jmp(g.m, 0 - 1)
    edge_new(g, j, t, 0 - 1, v)
    g.dead = 1
}

// Leave for one of two joins without a value
fn edge_pair(mut g: Low, c: int, yes: int, no: int) {
    if g.dead == 1 { return }
    let cond = real(g, c)
    if g.m.ins.op[cond] == O_CONST() {
        edge_to(g, if g.m.ins.x[cond] != 0 { yes } else { no }, no_val())
        return
    }
    let t = ir_br(g.m, cond, 0 - 1, 0 - 1)
    edge_new(g, yes, t, 0, no_val())
    edge_new(g, no, t, 1, no_val())
    g.dead = 1
}

// The jump of edge e leads to block b from now on; the block it comes from
fn edge_land(mut g: Low, e: int, b: int) -> int {
    let t = g.j.eins.d[e]
    let side = g.j.eside.d[e]
    if side < 0 { g.m.ins.b[t] = b }
    else if g.m.ins.op[t] == O_BR() {
        if side == 0 { g.m.ins.b[t] = b } else { g.m.ins.c[t] = b }
    }
    else if side == 0 { g.m.ins.c[t] = b }
    else { g.m.pool.d[g.m.ins.b[t] + 2 * side - 1] = b }
    return g.m.ins.blk[t]
}

fn join_forget(mut g: Low, j: int) {
    g.j.done.d[j] = 1
    while g.j.open.n > 0 && g.j.done.d[g.j.open.d[g.j.open.n - 1]] == 1 { g.j.open.n -= 1 }
    if g.j.open.n > 0 {
        g.jtop = g.j.mark.d[g.j.open.d[g.j.open.n - 1]]
    } else {
        // Nothing can be restored any more
        mut e = g.jr.n
        while e > 0 {
            e -= 3
            g.js.d[g.jr.d[e]] = 0
        }
        g.jr.n = 0
        g.jtop = 0 - 1
    }
}

// Control goes on where the edges of j meet: the variables have the values they bring, the parts of the value are the answer
fn join_close(mut g: Low, j: int) -> int {
    cur_back(g, g.j.mark.d[j])
    let row = g.j.row.d[j]
    let np = lay_parts(g, row)
    let n = g.j.n.d[j]
    join_forget(g, j)
    if n == 0 {
        g.dead = 1
        return if np == 0 { no_val() } else { val_new(g, np) }
    }
    g.dead = 0
    let e = g.j.first.d[j]
    if n == 1 {
        if g.j.eside.d[e] < 0 {
            // The only way in is a jump: the block goes on
            let t = g.j.eins.d[e]
            g.m.cur = g.m.ins.blk[t]
            ins_remove(g.m, t)
        } else {
            g.m.cur = blk_new(g.m)
            blk_place(g.m, g.m.cur)
            edge_land(g, e, g.m.cur)
        }
        for k in irange(0, g.j.en.d[e]) { cur_set(g, g.j.p.d[g.j.echg.d[e] + 2 * k], g.j.p.d[g.j.echg.d[e] + 2 * k + 1]) }
        if np == 0 { return no_val() }
        let v = val_new(g, np)
        for i in irange(0, np) { g.vp.d[v + i] = g.j.p.d[g.j.eval.d[e] + i] }
        return v
    }
    return join_merge(g, j, row, np, n)
}

fn join_merge(mut g: Low, j: int, row: int, np: int, n: int) -> int {
    let b = blk_new(g.m)
    blk_place(g.m, b)
    // Blocks the edges come from, then for each changed variable its part on every edge
    let w = g.w.n
    mut e = g.j.first.d[j]
    while e >= 0 {
        ints_push(g.w, edge_land(g, e, b))
        e = g.j.enext.d[e]
    }
    g.m.cur = b
    let vars = g.w.n
    g.stamp += 1
    let base = g.stamp
    mut nv = 0
    e = g.j.first.d[j]
    while e >= 0 {
        for k in irange(0, g.j.en.d[e]) {
            let i = g.j.p.d[g.j.echg.d[e] + 2 * k]
            if g.seen.d[i] < base {
                g.seen.d[i] = base + nv
                nv += 1
                ints_push(g.w, i)
            }
        }
        e = g.j.enext.d[e]
    }
    g.stamp = base + nv
    let table = g.w.n
    for i in irange(0, nv) {
        let old = g.cur.d[g.w.d[vars + i]]
        for k in irange(0, n) { ints_push(g.w, old) }
    }
    e = g.j.first.d[j]
    mut at = 0
    while e >= 0 {
        for k in irange(0, g.j.en.d[e]) {
            let i = g.j.p.d[g.j.echg.d[e] + 2 * k]
            g.w.d[table + (g.seen.d[i] - base) * n + at] = g.j.p.d[g.j.echg.d[e] + 2 * k + 1]
        }
        at += 1
        e = g.j.enext.d[e]
    }
    for i in irange(0, nv) { cur_set(g, g.w.d[vars + i], merge(g, w, table + i * n, n, 0)) }
    let v = if np == 0 { no_val() } else { val_new(g, np) }
    for i in irange(0, np) {
        g.w.n = table
        e = g.j.first.d[j]
        while e >= 0 {
            ints_push(g.w, g.j.p.d[g.j.eval.d[e] + i])
            e = g.j.enext.d[e]
        }
        g.vp.d[v + i] = merge(g, w, table, n, lay_part_type(g, row, i))
    }
    g.w.n = w
    return v
}

// The part that holds w[at..at + n] when control comes from the blocks w[blocks..]; a phi when they differ
fn merge(mut g: Low, blocks: int, at: int, n: int, rty: int) -> int {
    let first = g.w.d[at]
    mut same = true
    mut ty = rty
    mut some = 0 - 1
    mut things = 0
    for i in irange(0, n) {
        let p = g.w.d[at + i]
        if p != first { same = false }
        if is_thing(p) { things += 1 }
        if p != 0 - 1 { some = p }
    }
    if same { return first }
    if things > 0 {
        // Closures cannot be chosen at run time; the undefined ones are free
        for i in irange(0, n) { if g.w.d[at + i] != 0 - 1 && g.w.d[at + i] != some { return thing_new(g, CT_MIXED(), 0, 0, 0) } }
        return some
    }
    same = true
    mut one = 0 - 1
    mut holes = 0
    for i in irange(0, n) {
        let p = real(g, g.w.d[at + i])
        g.w.d[at + i] = p
        if p >= 0 {
            if one < 0 { one = p }
            if p != one { same = false }
            ty = g.m.ins.ty[p]
        } else {
            holes += 1
        }
    }
    // An undefined part may be anything, also the constant that comes on all other edges
    if same && (holes == 0 || is_kst(g, one)) { return one }
    let pool = g.m.pool.n
    for i in irange(0, n) {
        ints_push(g.m.pool, g.w.d[blocks + i])
        ints_push(g.m.pool, if g.w.d[at + i] < 0 { undef(g, ty) } else { g.w.d[at + i] })
    }
    return emit(g.m, O_PHI(), ty, pool, n, 0 - 1, 0, 0)
}

// ---- loops ------------------------------------------------------------------------------------------------------------------
// Begins a loop: the variables w[from..], which are taken off, may be assigned inside and get phis. Open the join for the way out before,
// the join for the next round behind it
fn head_open(mut g: Low, from: int) -> int {
    let r = ints_push(g.lo.pre, g.m.cur)
    ints_push(g.lo.vtop, g.cur.n)
    ints_push(g.lo.mark, g.jr.n / 3)
    ints_push(g.lo.ph, g.lo.p.n)
    ints_push(g.lo.n, 0)
    ints_push(g.lo.head, 0 - 1)
    if g.dead == 1 {
        g.w.n = from
        return r
    }
    // Parts are made real while the block in front is still open
    g.stamp += 1
    mut n = 0
    for k in irange(from, g.w.n) {
        let i = g.w.d[k]
        if g.seen.d[i] != g.stamp && !is_thing(g.cur.d[i]) {
            g.seen.d[i] = g.stamp
            ints_push(g.lo.p, i)
            ints_push(g.lo.p, 0 - 1)
            ints_push(g.lo.p, real(g, g.cur.d[i]))
            n += 1
        }
    }
    g.w.n = from
    let h = blk_new(g.m)
    ir_jmp(g.m, h)
    blk_place(g.m, h)
    g.m.cur = h
    g.lo.head.d[r] = h
    for k in irange(0, n) {
        let q = g.lo.ph.d[r] + 3 * k
        let p = g.lo.p.d[q + 2]
        if p >= 0 {
            let pool = g.m.pool.n
            ints_push(g.m.pool, g.lo.pre.d[r])
            ints_push(g.m.pool, p)
            ints_push(g.m.pool, 0 - 1)
            ints_push(g.m.pool, 0 - 1)
            let v = emit(g.m, O_PHI(), g.m.ins.ty[p], pool, 1, 0 - 1, 0, 0)
            g.lo.p.d[q + 1] = v
            cur_set(g, g.lo.p.d[q], v)
        }
    }
    g.lo.n.d[r] = n
    return r
}

// The end of a round: back to the header. The first variable that was changed without having a phi, -1 = none
fn head_close(mut g: Low, r: int) -> int {
    let h = g.lo.head.d[r]
    if h < 0 { return 0 - 1 }
    let n = g.lo.n.d[r]
    let ph = g.lo.ph.d[r]
    if g.dead == 0 {
        let missing = loop_missing(g, r)
        if missing >= 0 { return missing }
        for k in irange(0, n) {
            let v = g.lo.p.d[ph + 3 * k + 1]
            if v >= 0 {
                let p = real(g, g.cur.d[g.lo.p.d[ph + 3 * k]])
                let q = g.m.ins.a[v]
                g.m.pool.d[q + 2] = g.m.cur
                g.m.pool.d[q + 3] = if p < 0 { undef(g, g.m.ins.ty[v]) } else { p }
                g.m.ins.b[v] = 2
            }
        }
        ir_jmp(g.m, h)
        g.dead = 1
    }
    loop_thin(g, r)
    return 0 - 1
}

// Every change since the header must have a phi, otherwise the next round would see an old value
fn loop_missing(mut g: Low, r: int) -> int {
    g.stamp += 1
    for k in irange(0, g.lo.n.d[r]) { g.seen.d[g.lo.p.d[g.lo.ph.d[r] + 3 * k]] = g.stamp }
    mut e = g.lo.mark.d[r] * 3
    while e < g.jr.n {
        let i = g.jr.d[e]
        if i < g.lo.vtop.d[r] && g.seen.d[i] != g.stamp && !is_thing(g.cur.d[i]) && g.cur.d[i] != g.jr.d[e + 1] { return i }
        g.seen.d[i] = g.stamp
        e += 3
    }
    return 0 - 1
}

// Phis that bring only one value from outside are replaced by it
fn loop_thin(mut g: Low, r: int) {
    let ph = g.lo.ph.d[r]
    mut again = true
    mut rounds = 0
    while again && rounds < 8 {
        again = false
        rounds += 1
        for k in irange(0, g.lo.n.d[r]) {
            let v = g.lo.p.d[ph + 3 * k + 1]
            if v >= 0 && g.m.ins.fwd[v] == v {
                let q = g.m.ins.a[v]
                let a = resolve(g.m, g.m.pool.d[q + 1])
                let b = if g.m.ins.b[v] == 2 { resolve(g.m, g.m.pool.d[q + 3]) } else { v }
                if b == v || b == a {
                    ins_unlink(g.m, v)
                    replace_with(g.m, v, a)
                    g.moved = 1
                    again = true
                }
            }
        }
    }
}
