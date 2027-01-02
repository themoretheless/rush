// Value numbering: every computation is done once.
//
// The blocks are walked in the order of the dominator tree. An instruction is
// simplified first (opt_simp.r) and then looked up among those that dominate it.
// Loads take part: the state of memory is a value too. It is named by the write that
// made it, by the block where different states meet, or by the start of the function;
// a load looks through the writes that cannot touch its place.

struct Gvn {
    head: Ints, mask: int,              // bucket to the newest value in it, -1 = none
    next: Ints,                         // value to the next older one of its bucket
    state: Ints,                        // load or call: the state of memory it saw
    before: Ints,                       // write: the state in front of it
    out: Ints,                          // block: the state at its end
    wrote: Ints,                        // block: classes of memory it writes
    from: Ints, count: Ints, writes: Ints, // block with several predecessors: its part of the list of writes, see gv_past
    over: int,                          // block whose values stay what they are while addresses are compared, -1 = all do
    between: Ints,                      // block with several predecessors: classes written between its dominator and it
    open: Ints,                         // slot: 1 = its address is known to others, 2 = own and read somewhere
    term: i64_buf, times: i64_buf, terms: int, rest: int, // difference of two addresses: sum of term * times + rest
    via: int, edge: int, lost: int,     // addresses are looked at from this edge of block via, -1; 1 = something is not known there
    phead: Ints, pnext: Ints, pmask: int, // loads by the sum their address is
    loads: Ints, homes: Ints,           // the loads of the function, the blocks they are in
    phis: Ints, path: Ints,             // integer phis; blocks still to look at
    cuts: Ints, cut: Ints,              // block: its edges in the list cut, which holds the blocks put into them, -1
    split: int,                         // 1 = blocks were put into edges, the graph is not true any more
    now: int,                           // state of memory at the current place
    entry: int                          // first block of the function
}

fn gvn_new() -> Gvn {
    return Gvn { head: ints_new(1024), mask: 0, next: ints_new(4096), state: ints_new(4096), before: ints_new(4096), out: ints_new(256), wrote: ints_new(256), from: ints_new(256), count: ints_new(256), writes: ints_new(256), over: 0 - 1, between: ints_new(256), open: ints_new(4096), term: i64_buf(AD_MOST()), times: i64_buf(AD_MOST()), terms: 0, rest: 0, via: 0 - 1, edge: 0, lost: 0, phead: ints_new(256), pnext: ints_new(4096), pmask: 0, loads: ints_new(256), homes: ints_new(256), phis: ints_new(256), path: ints_new(64), cuts: ints_new(256), cut: ints_new(64), split: 0, now: 0, entry: 0 }
}

fn ST_START() -> int { return 0 - 1 }
fn st_join(b: int) -> int { return 0 - 2 - b }

// ---- the table ---------------------------------------------------------------------------
fn mix(h: int, x: int) -> int {
    let y = (h ^ x) * 5871781006564002453
    return y ^ (y >> 29)
}

// Checked operations and checks are the same whatever their site is.
// A named comparison keeps its own operand order and constant correction.
fn x_counts(m: Ir, op: int) -> bool { return op == O_ICMP() || (m.ops.flags[op] & 160) == 128 }

fn gv_hash(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    mut h = mix(op * 8 + m.ins.ty[v], if op == O_LOAD() { m.ins.k[v] & 255 } else { m.ins.k[v] })
    if op == O_CALL() || op == O_CALLX() || op == O_CALLP() || op == O_PHI() {
        let n = n_uses(m, v)
        mut i = 0
        while i < n {
            h = mix(h, use_at(m, v, i))
            i += 1
        }
        h = mix(h, if op == O_PHI() { m.ins.blk[v] } else { m.ins.x[v] })
        return h & 1152921504606846975
    }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if (m.ops.flags[op] & 1) != 0 { h = mix(mix(h, a + b), a ^ b) } else { h = mix(mix(h, a), b) }
    if m.ins.c[v] >= 0 { h = mix(h, m.ins.c[v]) }
    if x_counts(m, op) && (op != O_ICMP() || m.ins.x[v] != 0) { h = mix(h, m.ins.x[v]) }
    return h & 1152921504606846975
}

fn pool_same(m: Ir, p: int, q: int, n: int) -> bool {
    mut i = 0
    while i < n {
        if m.pool.d[p + i] != m.pool.d[q + i] { return false }
        i += 1
    }
    return true
}

fn gv_same(m: Ir, p: int, v: int) -> bool {
    let op = m.ins.op[v]
    if m.ins.op[p] != op || m.ins.ty[p] != m.ins.ty[v] { return false }
    if op == O_LOAD() {
        if ((m.ins.k[p] ^ m.ins.k[v]) & 255) != 0 { return false }
    } else if m.ins.k[p] != m.ins.k[v] {
        return false
    }
    if op == O_CALL() || op == O_CALLX() || op == O_CALLP() || op == O_PHI() {
        let n = n_uses(m, v)
        if n_uses(m, p) != n { return false }
        if op == O_PHI() { return m.ins.blk[p] == m.ins.blk[v] && pool_same(m, m.ins.a[p], m.ins.a[v], 2 * n) }
        return m.ins.x[p] == m.ins.x[v] && pool_same(m, m.ins.a[p], m.ins.a[v], n)
    }
    if x_counts(m, op) { if m.ins.x[p] != m.ins.x[v] { return false } }
    if m.ins.c[p] != m.ins.c[v] { return false }
    if m.ins.a[p] == m.ins.a[v] && m.ins.b[p] == m.ins.b[v] { return true }
    return (m.ops.flags[op] & 1) != 0 && m.ins.a[p] == m.ins.b[v] && m.ins.b[p] == m.ins.a[v]
}

// An earlier instruction with the same result that reaches block blk, or -1.
// Chains are followed for a few steps only: arms of a big switch repeat the same code.
fn gv_find(m: Ir, o: Opt, v: int, blk: int) -> int { return gv_find_in(m, o, v, blk, gv_hash(m, v) & o.gv.mask) }

fn gv_find_in(m: Ir, o: Opt, v: int, blk: int, bucket: int) -> int {
    mut p = o.gv.head.d[bucket]
    mut n = 0
    while p >= 0 && n < 16 {
        if p != v && gv_same(m, p, v) {
            if m.ins.blk[p] >= 0 && dominates(o.g, m.ins.blk[p], blk) { return p }
        }
        p = o.gv.next.d[p]
        n += 1
    }
    return 0 - 1
}

fn gv_enter(m: Ir, mut o: Opt, v: int) { gv_enter_in(o, v, gv_hash(m, v) & o.gv.mask) }

fn gv_enter_in(mut o: Opt, v: int, bucket: int) {
    o.gv.next.d[v] = o.gv.head.d[bucket]
    o.gv.head.d[bucket] = v
}

fn gv_table(mut o: Opt, n: int) {
    mut size = 64
    while size < n * 2 { size = size * 2 }
    ints_fill(o.gv.head, size, 0 - 1)
    o.gv.mask = size - 1
}

fn gv_room(mut o: Opt, m: Ir) {
    opt_room(o, m)
    ints_to(o.gv.next, m.ins.n, 0 - 1)
    ints_to(o.gv.state, m.ins.n, 0)
    ints_to(o.gv.before, m.ins.n, 0)
    ints_to(o.gv.open, m.ins.n, 0)
}

// ---- new instructions --------------------------------------------------------------------
// These may stand at the start of the function: they have no operands
fn is_rooted(op: int) -> bool { return op == O_CONST() || op == O_ADDR() || op == O_UNDEF() || op == O_SLOT() }

// Numbers the instruction v that is in no block yet: the value that has its result
fn gv_put(mut m: Ir, mut o: Opt, v: int) -> int {
    gv_room(o, m)
    let rooted = is_rooted(m.ins.op[v])
    let blk = if rooted { o.gv.entry } else { m.ins.blk[o.at] }
    mut r = v
    mut bucket = 0
    if !rooted {
        uses_add(m, o.uses, v, 1)
        r = simplify(m, o, v)
    }
    if r == v {
        bucket = gv_hash(m, v) & o.gv.mask
        let p = gv_find_in(m, o, v, blk, bucket)
        if p >= 0 { r = p }
    }
    if r != v {
        uses_add(m, o.uses, v, 0 - 1)
        m.ins.op[v] = 0
        // The row can be used again when nothing was made after it
        if v == m.ins.n - 1 { m.ins.n = v }
        return r
    }
    if rooted { ins_link_before(m, v, m.blk.first[o.gv.entry]) } else { ins_link_before(m, v, o.at) }
    gv_enter_in(o, v, bucket)
    o.changed += 1
    return v
}

fn mk_const(mut m: Ir, mut o: Opt, ty: int, x: int) -> int {
    return gv_put(m, o, ins_free(m, O_CONST(), ty, 0 - 1, 0 - 1, 0 - 1, if ty == T_F32() { zx32(x) } else { norm(ty, x) }, 0))
}
fn mk1(mut m: Ir, mut o: Opt, op: int, ty: int, a: int) -> int { return gv_put(m, o, ins_free(m, op, ty, a, 0 - 1, 0 - 1, 0, 0)) }
fn mk2(mut m: Ir, mut o: Opt, op: int, ty: int, a: int, b: int) -> int { return gv_put(m, o, ins_free(m, op, ty, a, b, 0 - 1, 0, 0)) }
fn mk3(mut m: Ir, mut o: Opt, op: int, ty: int, a: int, b: int, c: int) -> int { return gv_put(m, o, ins_free(m, op, ty, a, b, c, 0, 0)) }
fn mk_cmp(mut m: Ir, mut o: Opt, cc: int, src: int, a: int, b: int) -> int {
    return gv_put(m, o, ins_free(m, if src >= T_F32() { O_FCMP() } else { O_ICMP() }, T_I32(), a, b, 0 - 1, 0, cc + (src << 8)))
}
// Same bits in another register file, k = source type
fn mk_bits(mut m: Ir, mut o: Opt, ty: int, a: int) -> int {
    if m.ins.ty[a] == ty { return a }
    return gv_put(m, o, ins_free(m, O_BITS(), ty, a, 0 - 1, 0 - 1, 0, m.ins.ty[a]))
}
// 1 when c is not 0, else 0
fn mk_truth(mut m: Ir, mut o: Opt, c: int) -> int {
    if is_bool(m, c) { return c }
    return mk_cmp(m, o, C_NE(), T_I32(), c, mk_const(m, o, T_I32(), 0))
}

// v is not needed any more, r has its value
fn gv_replace(mut m: Ir, mut o: Opt, v: int, r: int) {
    let op = m.ins.op[v]
    if op == O_PHI() || op == O_LOAD() || op == O_PROJ() || op_is_call(op) { known_early(o, m, v) }
    o.uses.d[r] += o.uses.d[v]
    gv_drop(m, o, v)
    m.ins.fwd[v] = r
}

fn gv_drop(mut m: Ir, mut o: Opt, v: int) {
    uses_add(m, o.uses, v, 0 - 1)
    ins_remove(m, v)
    o.changed += 1
}

// ---- places in memory ------------------------------------------------------------------------
fn gv_log(f: int) -> int {
    if f <= M_I8() { return 0 }
    if f <= M_I16() || f == M_F16() || f == M_BF16() { return 1 }
    if f <= M_I32() || f == M_F32() { return 2 }
    if f == M_V() { return 4 }
    return 3
}
fn gv_size(m: Ir, v: int) -> int { return 1 << gv_log(m.ins.k[v] & 15) }

fn GAVE_UP() -> int { return 0 - 2 }

// The slot, the data or the parameter an address is computed from; -1 when it comes from
// elsewhere, which is never a slot that is not open; GAVE_UP when it was too far
fn mem_root(m: Ir, v: int, depth: int) -> int {
    mut p = v
    mut n = depth
    while n > 0 {
        n -= 1
        p = live(m, p)
        let op = m.ins.op[p]
        if op == O_SLOT() || op == O_ADDR() || op == O_PARAM() { return p }
        if op == O_SUB() || is_opc(m, p, O_ADD()) {
            p = m.ins.a[p]
        } else if op == O_ADD() {
            let x = mem_root(m, m.ins.a[p], n)
            let y = mem_root(m, m.ins.b[p], n)
            if x == GAVE_UP() || y == GAVE_UP() { return GAVE_UP() }
            let ox = x >= 0 && m.ins.op[x] != O_PARAM()
            let oy = y >= 0 && m.ins.op[y] != O_PARAM()
            if ox && !oy { return x }
            if oy && !ox { return y }
            return 0 - 1
        } else {
            return 0 - 1
        }
    }
    return GAVE_UP()
}

// The object an access v points into. An index that is not scaled may be the pointer itself,
// then the parameter next to it says nothing.
fn gv_place_root(m: Ir, v: int) -> int {
    let r = mem_root(m, m.ins.a[v], 6)
    if r < 0 || m.ins.op[v] != O_LOAD() && m.ins.op[v] != O_STORE() { return r }
    if m.ins.op[r] == O_PARAM() && m.ins.b[v] >= 0 && (m.ins.k[v] & 240) == 0 { return 0 - 1 }
    return r
}

fn is_own_slot(m: Ir, o: Opt, root: int) -> bool {
    if root < 0 { return false }
    return m.ins.op[root] == O_SLOT() && o.gv.open.d[root] != 1
}

// Slots whose address gets where this function does not see it
fn gv_open_slots(mut m: Ir, mut o: Opt) {
    mut slots = 0
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            if m.ins.op[v] == O_SLOT() {
                o.gv.open.d[v] = 0
                slots += 1
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    if slots == 0 { return }
    i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            let n = n_uses(m, v)
            mut j = 0
            while j < n {
                let u = use_at(m, v, j)
                if u >= 0 {
                    let ou = m.ins.op[u]
                    if ou == O_SLOT() || ou == O_ADD() || ou == O_SUB() {
                        let r = mem_root(m, u, 6)
                        if r >= 0 { if m.ins.op[r] == O_SLOT() && !keeps_secret(m, v, j, r) { o.gv.open.d[r] = 1 } }
                    }
                }
                j += 1
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// Does operand j of v use an address inside the slot without giving it away?
fn keeps_secret(m: Ir, v: int, j: int, slot: int) -> bool {
    let op = m.ins.op[v]
    if op == O_LOAD() || op == O_STORE() || op == O_MFILL() { return j == 0 }
    if op == O_MCOPY() { return j < 2 }
    if op == O_ADD() || op == O_SUB() { return mem_root(m, v, 6) == slot }
    return op == O_ICMP() || op == O_PREFETCH() || op == O_EXTENT()
}

// Classes of memory for the summaries of whole regions: 28 bits for own slots, 30 for
// tags, one for everything else that is written directly, one for calls
fn CL_OTHER() -> int { return 1 << 60 }
fn CL_CALL() -> int { return 1 << 61 }
fn CL_TAGS() -> int { return ((1 << 30) - 1) << 28 }

fn writes_memory(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if (m.ops.flags[op] & 16) == 0 { return false }
    if op == O_CALL() || op == O_CALLX() || op == O_CALLP() { return (call_attr(m, v) & 3) == 0 }
    return op != O_ALOAD()
}

fn gv_class(m: Ir, o: Opt, w: int) -> int {
    let op = m.ins.op[w]
    if op != O_STORE() && op != O_MCOPY() && op != O_MFILL() { return CL_CALL() }
    let root = gv_place_root(m, w)
    if is_own_slot(m, o, root) { return 1 << (root % 28) }
    if op == O_STORE() && m.ins.k[w] >> 16 != 0 { return 1 << (28 + (m.ins.k[w] >> 16) % 30) }
    if root == GAVE_UP() { return 0 - 1 }
    return CL_OTHER()
}

// Classes of writes that may change what the load or reading call v sees
fn gv_threats(m: Ir, o: Opt, v: int) -> int {
    if m.ins.op[v] != O_LOAD() && m.ins.op[v] != O_STORE() { return CL_OTHER() + CL_CALL() + CL_TAGS() }
    let root = gv_place_root(m, v)
    if root == GAVE_UP() { return 0 - 1 }
    if is_own_slot(m, o, root) { return 1 << (root % 28) }
    if m.ins.k[v] >> 16 != 0 { return CL_OTHER() + CL_CALL() + (1 << (28 + (m.ins.k[v] >> 16) % 30)) }
    return CL_OTHER() + CL_CALL() + CL_TAGS()
}

// For every block with several predecessors, what may be written between its dominator and it
fn gv_regions(mut m: Ir, mut o: Opt) {
    ints_to(o.gv.out, m.blk.n, 0)
    ints_to(o.gv.wrote, m.blk.n, 0)
    ints_to(o.gv.between, m.blk.n, 0)
    ints_to(o.gv.from, m.blk.n, 0)
    ints_to(o.gv.count, m.blk.n, 0)
    o.gv.writes.n = 0
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        mut w = 0
        mut v = m.blk.first[b]
        while v >= 0 {
            if (m.ops.flags[m.ins.op[v]] & 16) != 0 { if writes_memory(m, v) { w = bor(w, gv_class(m, o, v)) } }
            v = m.ins.nx[v]
        }
        o.gv.wrote.d[b] = w
        o.gv.between.d[b] = 0
        o.gv.count.d[b] = 0 - 2
        i += 1
    }
    mut left = 40 * o.g.order.n + 4000
    mut again = true
    while again {
        again = false
        i = 1
        while i < o.g.order.n {
            let b = o.g.order.d[i]
            if n_preds(o.g, b) > 1 {
                mut w = o.gv.between.d[b]
                mut j = 0
                while j < n_preds(o.g, b) {
                    mut r = o.g.num.d[pred_at(o.g, b, j)]
                    while r != o.g.idom.d[i] && left > 0 {
                        w = bor(w, bor(o.gv.wrote.d[o.g.order.d[r]], o.gv.between.d[o.g.order.d[r]]))
                        r = o.g.idom.d[r]
                        left -= 1
                    }
                    j += 1
                }
                // Too deep a nest: anything may have been written
                if left <= 0 { w = 0 - 1 }
                if w != o.gv.between.d[b] {
                    o.gv.between.d[b] = w
                    again = true
                }
            }
            i += 1
        }
    }
}

// ---- the distance of two addresses ---------------------------------------------------------------
// Address v minus address w as a sum: what both have in common falls out. When all that is left are
// multiples of the size of an element, fields at different places of an element do not meet, whatever
// the numbers of the elements are (ir.md: multiplications in an address do not wrap).
fn AD_MOST() -> int { return 12 }

fn ad_term(m: Ir, mut o: Opt, v: int, times: int) {
    // A value that is made again between the two accesses is another one for each of them
    let varies = o.gv.over >= 0 && !dominates(o.g, m.ins.blk[v], o.gv.over)
    mut i = if varies { o.gv.terms } else { 0 }
    while i < o.gv.terms {
        if o.gv.term[i] == v {
            o.gv.times[i] = o.gv.times[i] + times
            return
        }
        i += 1
    }
    // No room: a term that says nothing
    if i == AD_MOST() {
        o.gv.times[i - 1] = 1
        return
    }
    o.gv.term[i] = if varies { 0 - 1 } else { v }
    o.gv.times[i] = times
    o.gv.terms = i + 1
}

// Adds v * times. With `via` the values are those of edge o.gv.edge into block o.gv.via
fn ad_add(m: Ir, mut o: Opt, value: int, times: int, depth: int, via: bool) {
    let v = live(m, value)
    let op = m.ins.op[v]
    if op == O_CONST() {
        o.gv.rest = o.gv.rest + m.ins.x[v] * times
    } else if via && op == O_PHI() && m.ins.blk[v] == o.gv.via {
        ad_add(m, o, use_at(m, v, o.gv.edge), times, depth, false)
    } else if depth > 0 && (op == O_ADD() || op == O_SUB()) {
        ad_add(m, o, m.ins.a[v], times, depth - 1, via)
        ad_add(m, o, m.ins.b[v], if op == O_ADD() { times } else { 0 - times }, depth - 1, via)
    } else if depth > 0 && (is_opc(m, v, O_MUL()) || is_opc(m, v, O_SHL())) && gv_mild(m, v) {
        ad_add(m, o, m.ins.a[v], if op == O_MUL() { times * right_num(m, v) } else { times << (right_num(m, v) & 63) }, depth - 1, via)
    } else {
        if via { if !gv_above(m, o, v, o.gv.via) { o.gv.lost = 1 } }
        ad_term(m, o, v, times)
    }
}

// Is v known in front of block b?
fn gv_above(m: Ir, o: Opt, v: int, b: int) -> bool { return m.ins.blk[v] != b && dominates(o.g, m.ins.blk[v], b) }

// A factor as sizes of elements have it
fn gv_mild(m: Ir, v: int) -> bool {
    let c = right_num(m, v)
    return c >= 0 && c < (if m.ins.op[v] == O_MUL() { 1 << 32 } else { 32 })
}

fn ad_place(m: Ir, mut o: Opt, a: int, b: int, scale: int, x: int, times: int) {
    let via = times > 0 && o.gv.via >= 0
    ad_add(m, o, a, times, 4, via)
    if b >= 0 { ad_add(m, o, b, times << (scale >> 4), 4, via) }
    o.gv.rest = o.gv.rest + x * times
}

fn ad_start(mut o: Opt) {
    o.gv.terms = 0
    o.gv.rest = 0
    o.gv.lost = 0
}

// The address of access v minus the one of access w
fn ad_between(m: Ir, mut o: Opt, v: int, w: int) {
    ad_start(o)
    ad_place(m, o, m.ins.a[v], m.ins.b[v], m.ins.k[v] & 240, m.ins.x[v], 1)
    ad_place(m, o, m.ins.a[w], m.ins.b[w], m.ins.k[w] & 240, m.ins.x[w], 0 - 1)
}

// Is the difference the number o.gv.rest?
fn ad_known(o: Opt) -> bool {
    mut i = 0
    while i < o.gv.terms {
        if o.gv.times[i] != 0 { return false }
        i += 1
    }
    return true
}

// The places the difference was made of have these sizes: do they never overlap?
fn ad_apart(o: Opt, size_v: int, size_w: int) -> bool {
    mut g = 0
    mut i = 0
    while i < o.gv.terms {
        mut a = o.gv.times[i]
        if a < 0 { a = 0 - a }
        while a != 0 {
            let t = g % a
            g = a
            a = t
        }
        i += 1
    }
    if g == 0 { return o.gv.rest >= size_w || o.gv.rest + size_v <= 0 }
    if g < size_v + size_w { return false }
    mut r = o.gv.rest % g
    if r < 0 { r += g }
    return r >= size_w && r + size_v <= g
}

fn gv_apart(m: Ir, mut o: Opt, w: int, v: int) -> bool {
    ad_between(m, o, v, w)
    return ad_apart(o, gv_size(m, v), gv_size(m, w))
}

// Is it certain that write w does not touch what v reads (or writes)?
// Is v memory that was just taken from a region (low_mem.r, mem_alloc)? Then it is the phi of the place where the region was free, which has moved on
// by the size, and of what rt_region_more gave for the same region and size. Two pieces of memory taken like this never overlap while both are in
// use, and none lies in a slot, in the data of the program or in what a caller has handed over. Memory is given back by calls only, and nothing that
// goes through memory is moved over a call
fn is_fresh(m: Ir, v: int) -> bool {
    if m.ins.op[v] != O_PHI() || m.ins.b[v] != 2 || m.ins.ty[v] != T_I64() { return false }
    let p = live(m, use_at(m, v, 0))
    let q = live(m, use_at(m, v, 1))
    if m.ins.op[q] == O_CALLX() { return fresh_from(m, p, q, m.pool.d[m.ins.a[v]]) }
    if m.ins.op[p] == O_CALLX() { return fresh_from(m, q, p, m.pool.d[m.ins.a[v] + 2]) }
    return false
}

fn fresh_from(m: Ir, free: int, more: int, b: int) -> bool {
    if !name_is(m.names, m.ins.x[more], "rt_region_more") { return false }
    let record = live(m, use_at(m, more, 0))
    // The store that moves the free place on stands on the other way; what it was before may be known without a load
    mut s = m.blk.first[b]
    while s >= 0 {
        if m.ins.op[s] == O_STORE() && m.ins.b[s] < 0 && m.ins.x[s] == 0 {
            if live(m, m.ins.a[s]) == record {
                let to = live(m, m.ins.c[s])
                if m.ins.op[to] != O_ADD() { return false }
                return live(m, m.ins.a[to]) == free && live(m, m.ins.b[to]) == live(m, use_at(m, more, 1))
            }
        }
        s = m.ins.nx[s]
    }
    return false
}

// The memory taken from a region that address v points into, -1 = it is not known to be such
fn fresh_root(m: Ir, v: int, depth: int) -> int {
    let p = live(m, v)
    let op = m.ins.op[p]
    if op == O_PHI() { return if is_fresh(m, p) { p } else { 0 - 1 } }
    if depth <= 0 || op != O_ADD() { return 0 - 1 }
    let x = fresh_root(m, m.ins.a[p], depth - 1)
    let y = fresh_root(m, m.ins.b[p], depth - 1)
    if x >= 0 && y >= 0 { return 0 - 1 }
    return max2(x, y)
}

fn no_alias(m: Ir, mut o: Opt, w: int, v: int) -> bool {
    let rv = if m.ins.op[v] == O_LOAD() || m.ins.op[v] == O_STORE() { gv_place_root(m, v) } else { 0 - 1 }
    if rv == GAVE_UP() { return false }
    let secret = is_own_slot(m, o, rv)
    let ow = m.ins.op[w]
    if ow != O_STORE() && ow != O_MCOPY() && ow != O_MFILL() { return secret }
    let rw = gv_place_root(m, w)
    if rw == GAVE_UP() { return false }
    if (secret || is_own_slot(m, o, rw)) && rv != rw { return true }
    if m.ins.op[v] != O_LOAD() && m.ins.op[v] != O_STORE() { return false }
    if ow == O_STORE() {
        let tw = m.ins.k[w] >> 16
        let tv = m.ins.k[v] >> 16
        if tw != 0 && tv != 0 && tw != tv { return true }
    }
    if rv >= 0 && rw >= 0 && rv != rw {
        // Different objects, or an object of this activation against one that was there before
        let kv = m.ins.op[rv]
        let kw = m.ins.op[rw]
        if kv == O_ADDR() && kw == O_ADDR() { return m.ins.x[rv] != m.ins.x[rw] }
        if kv == O_SLOT() || kw == O_SLOT() { return true }
    }
    if ow == O_STORE() && (rv < 0 || rw < 0) {
        let fv = fresh_root(m, m.ins.a[v], 5)
        let fw = fresh_root(m, m.ins.a[w], 5)
        if fv >= 0 && fw >= 0 && fv != fw || fv >= 0 && rw >= 0 || fw >= 0 && rv >= 0 { return true }
    }
    if ow == O_STORE() { return gv_apart(m, o, w, v) }
    // A copy or fill of a known size at the start of the same object
    let n = m.ins.c[w]
    if m.ins.a[w] != m.ins.a[v] || m.ins.b[v] >= 0 || !is_constant(m, n) { return false }
    return m.ins.x[v] + gv_size(m, v) <= 0 || m.ins.x[n] <= m.ins.x[v]
}

// The writes between block b and its dominator one by one: is none of them in the way of v?
// The list is made when it is asked for the first time.
fn GV_WRITES() -> int { return 24 }

fn gv_past(mut m: Ir, mut o: Opt, b: int, v: int) -> bool {
    if o.gv.count.d[b] == 0 - 2 { gv_list_writes(m, o, b) }
    let n = o.gv.count.d[b]
    o.gv.over = o.g.order.d[o.g.idom.d[o.g.num.d[b]]]
    mut i = 0
    while i < n && no_alias(m, o, o.gv.writes.d[o.gv.from.d[b] + max2(i, 0)], v) { i += 1 }
    o.gv.over = 0 - 1
    return i == n
}

fn gv_list_writes(mut m: Ir, mut o: Opt, b: int) {
    let s = next_stamp(o)
    let top = o.g.order.d[o.g.idom.d[o.g.num.d[b]]]
    o.bseen.d[top] = s
    o.gv.from.d[b] = o.gv.writes.n
    o.gv.count.d[b] = 0 - 1
    o.gv.path.n = 0
    gv_list_preds(o, b, s)
    mut i = 0
    while i < o.gv.path.n {
        let c = o.gv.path.d[i]
        if o.gv.wrote.d[c] != 0 {
            mut v = m.blk.first[c]
            while v >= 0 {
                if (m.ops.flags[m.ins.op[v]] & 16) != 0 { if writes_memory(m, v) {
                    settle(m, o, v)
                    ints_push(o.gv.writes, v)
                } }
                v = m.ins.nx[v]
            }
        }
        if o.gv.path.n > 200 || o.gv.writes.n - o.gv.from.d[b] > GV_WRITES() { return }
        gv_list_preds(o, c, s)
        i += 1
    }
    o.gv.count.d[b] = o.gv.writes.n - o.gv.from.d[b]
}

fn gv_list_preds(mut o: Opt, b: int, s: int) {
    mut i = 0
    while i < n_preds(o.g, b) {
        let p = pred_at(o.g, b, i)
        if o.bseen.d[p] != s {
            o.bseen.d[p] = s
            ints_push(o.gv.path, p)
        }
        i += 1
    }
}

// The newest state that can matter for v, looking back from state s
fn gv_clobber(mut m: Ir, mut o: Opt, v: int, from: int) -> int {
    let threats = gv_threats(m, o, v)
    mut s = from
    mut n = 0
    while n < 80 {
        n += 1
        if s >= 0 {
            if !no_alias(m, o, s, v) { return s }
            s = o.gv.before.d[s]
        } else if s == ST_START() {
            return s
        } else {
            let b = 0 - 2 - s
            let danger = o.gv.between.d[b] & threats
            if (danger & CL_CALL()) != 0 { return s }
            if danger != 0 { if !gv_past(m, o, b, v) { return s } }
            s = o.gv.out.d[o.g.order.d[o.g.idom.d[o.g.num.d[b]]]]
        }
    }
    return s
}

// ---- addresses, loads and stores -------------------------------------------------------------
// base[index * scale + offset]: constants move into the offset, a shift into the scale
fn gv_address(mut m: Ir, mut o: Opt, v: int) {
    let size_log = gv_log(m.ins.k[v] & 15)
    mut n = 0
    while n < 10 {
        n += 1
        let base = m.ins.a[v]
        let i = m.ins.b[v]
        let s = (m.ins.k[v] >> 4) & 15
        if i >= 0 && is_constant(m, i) {
            m.ins.x[v] = m.ins.x[v] + (m.ins.x[i] << s)
            o.uses.d[i] -= 1
            m.ins.b[v] = 0 - 1
            m.ins.k[v] = m.ins.k[v] - (s << 4)
        } else if i >= 0 && is_opc(m, i, O_ADD()) {
            m.ins.x[v] = m.ins.x[v] + (right_num(m, i) << s)
            sm_operand(m, o, v, 1, m.ins.a[i])
        } else if i >= 0 && s == 0 && size_log > 0 && is_opc(m, i, O_SHL()) && right_num(m, i) == size_log {
            m.ins.k[v] = m.ins.k[v] + (size_log << 4)
            sm_operand(m, o, v, 1, m.ins.a[i])
        } else if is_opc(m, base, O_ADD()) {
            m.ins.x[v] = m.ins.x[v] + right_num(m, base)
            sm_operand(m, o, v, 0, m.ins.a[base])
        } else if i < 0 && m.ins.op[base] == O_ADD() && one_use(o, base) {
            // The part that points somewhere is the base: alias tests look at it
            let p = m.ins.a[base]
            let q = m.ins.b[base]
            let turn = !is_object(m, p) && (is_object(m, q) || (is_index(m, p) && !is_index(m, q)))
            o.uses.d[if turn { p } else { q }] += 1
            m.ins.b[v] = if turn { p } else { q }
            sm_operand(m, o, v, 0, if turn { q } else { p })
        } else {
            return
        }
    }
}

fn is_object(m: Ir, v: int) -> bool {
    let r = mem_root(m, v, 6)
    if r == GAVE_UP() { return true }
    if r < 0 { return false }
    return m.ins.op[r] != O_PARAM()
}

fn is_index(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    return op == O_SHL() || op == O_MUL() || op == O_SEXT() || op == O_ZEXT() || op == O_PHI() || op == O_AND()
}

// Bytes of read only data, when the address and the offset are known
fn gv_load_data(mut m: Ir, mut o: Opt, v: int) -> int {
    let base = m.ins.a[v]
    if m.ins.op[base] != O_ADDR() || m.ins.b[v] >= 0 { return 0 - 1 }
    let d = dat_find(m, o, m.ins.x[base])
    if d < 0 { return 0 - 1 }
    let f = m.ins.k[v] & 15
    let size = gv_size(m, v)
    let at = m.ins.x[v]
    if m.dat.mode.d[d] != 0 || at < 0 || at + size > m.dat.size.d[d] || size > 8 || f == M_F16() || f == M_BF16() { return 0 - 1 }
    mut i = 0
    while i < m.dat.nrel.d[d] {
        let p = m.pool.d[m.dat.rel.d[d] + 2 * i]
        if at < p + 8 && p < at + size { return 0 - 1 }
        i += 1
    }
    mut x = 0
    i = 0
    while i < size {
        x += m.bytes.d[m.dat.start.d[d] + at + i] << (8 * i)
        i += 1
    }
    if f == M_I8() || f == M_I16() || f == M_I32() { x = (x << (64 - 8 * size)) >> (64 - 8 * size) }
    return mk_const(m, o, m.ins.ty[v], x)
}

fn is_ro_data(m: Ir, o: Opt, v: int) -> bool {
    let root = mem_root(m, m.ins.a[v], 6)
    if root < 0 { return false }
    if m.ins.op[root] != O_ADDR() { return false }
    let d = dat_find(m, o, m.ins.x[root])
    if d < 0 { return false }
    return m.dat.mode.d[d] == 0
}

// What load v gives when it reads bytes that write w has stored, or -1
fn gv_forward(mut m: Ir, mut o: Opt, w: int, v: int) -> int {
    if m.ins.op[w] != O_STORE() { return 0 - 1 }
    mut at = m.ins.x[v] - m.ins.x[w]
    if o.gv.via >= 0 || m.ins.a[w] != m.ins.a[v] || m.ins.b[w] != m.ins.b[v] || ((m.ins.k[w] ^ m.ins.k[v]) & 240) != 0 {
        ad_between(m, o, v, w)
        if !ad_known(o) { return 0 - 1 }
        at = o.gv.rest
    }
    let c = m.ins.c[w]
    let fw = m.ins.k[w] & 15
    let fv = m.ins.k[v] & 15
    let ty = m.ins.ty[v]
    let size = gv_size(m, v)
    if at < 0 || at + size > gv_size(m, w) { return 0 - 1 }
    if fw == fv && fv >= M_I64() && fv != M_F16() && fv != M_BF16() { return c }
    if fw == M_F16() || fw == M_BF16() || fv == M_F16() || fv == M_BF16() || fv == M_V() { return 0 - 1 }
    if fw == M_V() {
        if (at & (size - 1)) != 0 { return 0 - 1 }
        let lane = at / size
        if is_flt(ty) { return gv_put(m, o, ins_free(m, O_VEXT(), ty, c, 0 - 1, 0 - 1, lane, gv_log(fv))) }
        let x = gv_put(m, o, ins_free(m, O_VEXT(), if size == 8 { T_I64() } else { T_I32() }, c, 0 - 1, 0 - 1, lane, gv_log(fv)))
        return raw_to(m, o, x, fv, ty)
    }
    // As an integer with the bytes of the store, then the part that is read
    mut x = c
    if m.ins.ty[x] == T_F64() { x = mk_bits(m, o, T_I64(), x) }
    if m.ins.ty[x] == T_F32() { x = mk_bits(m, o, T_I32(), x) }
    if at > 0 { x = mk2(m, o, O_SHR(), m.ins.ty[x], x, mk_const(m, o, m.ins.ty[x], at * 8)) }
    return raw_to(m, o, x, fv, ty)
}

// The low bytes of the integer x read in format f as a value of type ty
fn raw_to(mut m: Ir, mut o: Opt, x: int, f: int, ty: int) -> int {
    let from = m.ins.ty[x]
    if ty == T_F32() { return mk_bits(m, o, ty, if from == T_I64() { mk1(m, o, O_TRUNC(), T_I32(), x) } else { x }) }
    if ty == T_F64() { return mk_bits(m, o, ty, x) }
    if f == M_I64() { return x }
    if f == M_U32() || f == M_I32() {
        let low = if from == T_I64() { mk1(m, o, O_TRUNC(), T_I32(), x) } else { x }
        if ty == T_I32() { return low }
        return mk1(m, o, if f == M_I32() { O_SEXT() } else { O_ZEXT() }, ty, low)
    }
    let y = if from == ty { x } else { mk1(m, o, if ty == T_I32() { O_TRUNC() } else { O_ZEXT() }, ty, x) }
    if f == M_U8() || f == M_U16() { return mk2(m, o, O_AND(), ty, y, mk_const(m, o, ty, if f == M_U8() { 255 } else { 65535 })) }
    return mk1(m, o, if f == M_I8() { O_SEXT8() } else { O_SEXT16() }, ty, y)
}

fn gv_load(mut m: Ir, mut o: Opt, v: int) {
    gv_address(m, o, v)
    let known = gv_load_data(m, o, v)
    if known >= 0 {
        gv_replace(m, o, v, known)
        return
    }
    let fixed = (m.ins.k[v] & MF_RO()) != 0 || is_ro_data(m, o, v)
    let s = if fixed { ST_START() } else { gv_clobber(m, o, v, o.gv.now) }
    o.gv.state.d[v] = s
    if s >= 0 {
        let r = gv_forward(m, o, s, v)
        if r >= 0 {
            gv_replace(m, o, v, r)
            return
        }
    }
    let p = gv_loaded(m, o, v, s, m.ins.blk[v])
    if p >= 0 {
        gv_replace(m, o, v, p)
        return
    }
    gv_enter(m, o, v)
}

// An earlier load of the same place in the same state of memory that reaches block blk, or -1
fn gv_loaded(m: Ir, o: Opt, v: int, state: int, blk: int) -> int {
    mut p = o.gv.head.d[gv_hash(m, v) & o.gv.mask]
    mut n = 0
    while p >= 0 && n < 16 {
        if p != v && gv_same(m, p, v) {
            if o.gv.state.d[p] == state && m.ins.blk[p] >= 0 && dominates(o.g, m.ins.blk[p], blk) { return p }
        }
        p = o.gv.next.d[p]
        n += 1
    }
    return 0 - 1
}

fn gv_store(mut m: Ir, mut o: Opt, v: int) {
    gv_address(m, o, v)
    let f = m.ins.k[v] & 15
    if f <= M_I32() {
        // Only the low bits are stored, whatever is done to the others is wasted
        if (f & 1) != 0 { m.ins.k[v] = m.ins.k[v] - 1 }
        let mask = low_mask(8 << gv_log(f))
        mut c = m.ins.c[v]
        mut more = true
        while more {
            let t = low_same(m, c, mask)
            let op = m.ins.op[t]
            more = op == O_TRUNC() || op == O_ZEXT() || op == O_SEXT()
            c = if more { m.ins.a[t] } else { t }
        }
        if c != m.ins.c[v] { sm_operand(m, o, v, 2, c) }
    }
    // The place holds this value already
    let s = gv_clobber(m, o, v, o.gv.now)
    let c = m.ins.c[v]
    if m.ins.op[c] == O_LOAD() {
        if o.gv.state.d[c] == s && (m.ins.k[c] & MF_RO()) == 0 && m.ins.a[c] == m.ins.a[v] && m.ins.b[c] == m.ins.b[v] && m.ins.x[c] == m.ins.x[v] && ((m.ins.k[c] ^ m.ins.k[v]) & 240) == 0 && gv_size(m, c) == gv_size(m, v) && f != M_F16() && f != M_BF16() {
            gv_drop(m, o, v)
            return
        }
    }
    if s >= 0 {
        if m.ins.op[s] == O_STORE() {
            if m.ins.c[s] == c && m.ins.a[s] == m.ins.a[v] && m.ins.b[s] == m.ins.b[v] && m.ins.x[s] == m.ins.x[v] && ((m.ins.k[s] ^ m.ins.k[v]) & 255) == 0 {
                gv_drop(m, o, v)
                return
            }
        }
    }
    o.gv.before.d[v] = o.gv.now
    o.gv.now = v
}

// ---- bits of phis that are always 0 ---------------------------------------------------------------
// Taken to be all of them at first, then what the operands say, until nothing changes. The answer lies
// in x of the phi until the numbering is done, see zeros() in opt_simp.r.
fn gv_phi_zeros(mut m: Ir, mut o: Opt) {
    o.gv.phis.n = 0
    mut i = 1
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 && m.ins.op[max2(v, 0)] == O_PHI() {
            if is_int(m.ins.ty[v]) {
                m.ins.x[v] = 0 - 1
                ints_push(o.gv.phis, v)
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    mut again = true
    mut rounds = 0
    while again && rounds < 40 {
        again = false
        i = 0
        while i < o.gv.phis.n {
            let v = o.gv.phis.d[i]
            if gv_phi_round(m, v) {
                again = true
                // A counter loses one more bit in every round: it is given up
                if rounds > 3 { m.ins.x[v] = 0 }
            }
            i += 1
        }
        rounds += 1
    }
    if again { gv_phi_forget(m, o) }
}

fn gv_phi_round(mut m: Ir, v: int) -> bool {
    mut z = m.ins.x[v]
    if z == 0 { return false }
    mut i = m.ins.b[v] - 1
    while i >= 0 && z != 0 {
        let u = use_at(m, v, i)
        if u != v { z = z & zeros(m, u, 3) }
        i -= 1
    }
    if z == m.ins.x[v] { return false }
    m.ins.x[v] = z
    return true
}

fn gv_phi_forget(mut m: Ir, o: Opt) {
    mut i = 0
    while i < o.gv.phis.n {
        m.ins.x[o.gv.phis.d[i]] = 0
        i += 1
    }
}

// ---- the walk ------------------------------------------------------------------------------------
fn gv_phi(mut m: Ir, mut o: Opt, v: int) -> int {
    let n = m.ins.b[v]
    let at = m.ins.a[v]
    mut same = 0 - 1
    mut blank = 0 - 1
    mut i = 0
    while i < n {
        let u = m.pool.d[at + 2 * i + 1]
        if u != v && u != same {
            if m.ins.op[u] == O_UNDEF() {
                blank = u
            } else if same < 0 {
                same = u
            } else {
                return gv_find(m, o, v, m.ins.blk[v])
            }
        }
        i += 1
    }
    if same < 0 { return blank }
    if blank < 0 { return same }
    // An undefined operand may be anything, but the other one has to reach this block
    if m.ins.blk[same] != m.ins.blk[v] && dominates(o.g, m.ins.blk[same], m.ins.blk[v]) { return same }
    return 0 - 1
}

fn gv_call(mut m: Ir, mut o: Opt, v: int) {
    let at = call_attr(m, v)
    if (at & 3) == 0 {
        o.gv.before.d[v] = o.gv.now
        o.gv.now = v
        return
    }
    let s = if (at & 1) != 0 { ST_START() } else { gv_clobber(m, o, v, o.gv.now) }
    o.gv.state.d[v] = s
    let p = gv_find(m, o, v, m.ins.blk[v])
    if p >= 0 {
        if o.gv.state.d[p] == s {
            gv_replace(m, o, v, p)
            return
        }
    }
    gv_enter(m, o, v)
}

// Further results stand right behind their call
fn gv_proj(mut m: Ir, mut o: Opt, v: int) {
    let call = m.ins.a[v]
    let p = gv_find(m, o, v, m.ins.blk[v])
    if p >= 0 {
        gv_replace(m, o, v, p)
        return
    }
    gv_enter(m, o, v)
    if !is_near(m, v) {
        ins_unlink(m, v)
        ins_link_after(m, v, call)
    }
}

// An instruction without effects: simplified, then looked up
fn gv_pure(mut m: Ir, mut o: Opt, v: int) {
    let r = simplify(m, o, v)
    if r != v {
        gv_replace(m, o, v, r)
        return
    }
    let bucket = gv_hash(m, v) & o.gv.mask
    let p = gv_find_in(m, o, v, m.ins.blk[v], bucket)
    if p >= 0 {
        gv_replace(m, o, v, p)
        return
    }
    if n_preds(o.g, m.ins.blk[v]) > 1 {
        let u = gv_meet(m, o, v)
        if u >= 0 {
            gv_replace(m, o, v, u)
            return
        }
    }
    gv_enter_in(o, v, bucket)
}

// v at a place where ways meet: when every way brings its result already it is a phi. When all
// but one do, it is computed on that one: no way does more than before, the others do less.
fn gv_meet(mut m: Ir, mut o: Opt, v: int) -> int {
    let b = m.ins.blk[v]
    let n = n_preds(o.g, b)
    let op = m.ins.op[v]
    let extract = op == O_VEXT() && m.ins.op[m.ins.a[v]] == O_PHI() && m.ins.blk[m.ins.a[v]] == b
    if n > 4 || o.g.header.d[b] == b || (!extract && (op < O_ADD() || op > O_SELECT())) || m.ops.shape[op] > 3 || (m.ops.flags[op] & 2) != 0 { return 0 - 1 }
    mut i = 0
    while i < m.ops.shape[op] {
        let u = use_at(m, v, i)
        if m.ins.blk[u] == b && m.ins.op[u] != O_PHI() { return 0 - 1 }
        i += 1
    }
    o.list.n = 0
    mut missing = 0 - 1
    i = 0
    while i < n {
        let p = pred_at(o.g, b, i)
        if o.g.num.d[p] >= o.g.num.d[b] { return 0 - 1 }
        let r = gv_there(m, o, v, i, p)
        if r < 0 {
            if extract || missing >= 0 || op == O_ICMP() || op == O_FCMP() || n_succ(m, p) != 1 { return 0 - 1 }
            missing = i
        }
        ints_push(o.list, r)
        i += 1
    }
    if missing >= 0 { o.list.d[missing] = gv_make_there(m, o, v, missing, pred_at(o.g, b, missing)) }
    let at = m.pool.n
    i = 0
    while i < n {
        ints_push(m.pool, pred_at(o.g, b, i))
        ints_push(m.pool, o.list.d[i])
        o.uses.d[o.list.d[i]] += 1
        i += 1
    }
    let phi = ins_free(m, O_PHI(), m.ins.ty[v], at, n, 0 - 1, 0, 0)
    ins_link_before(m, phi, m.blk.first[b])
    gv_room(o, m)
    gv_enter(m, o, phi)
    return phi
}

// v with the operands it has when its block is entered over edge i
fn gv_on_edge(mut m: Ir, mut o: Opt, v: int, i: int) -> int {
    let b = m.ins.blk[v]
    let w = ins_free(m, m.ins.op[v], m.ins.ty[v], m.ins.a[v], m.ins.b[v], m.ins.c[v], m.ins.x[v], m.ins.k[v])
    m.ins.pos[w] = m.ins.pos[v]
    mut j = 0
    while j < m.ops.shape[m.ins.op[v]] {
        let u = use_at(m, v, j)
        // Pair i of every phi belongs to the same edge
        if m.ins.op[u] == O_PHI() && m.ins.blk[u] == b { set_use(m, w, j, settled(m, o, use_at(m, u, i))) }
        j += 1
    }
    return w
}

// The result of v on edge i when it is known at the end of block p, else -1
fn gv_there(mut m: Ir, mut o: Opt, v: int, i: int, p: int) -> int {
    let w = gv_on_edge(m, o, v, i)
    let op = m.ins.op[w]
    mut r = NO()
    if op == O_SELECT() {
        let c = m.ins.a[w]
        if is_constant(m, c) { r = if m.ins.x[c] != 0 { m.ins.b[w] } else { m.ins.c[w] } }
    } else if op == O_VEXT() {
        r = sm_extract(m, w)
    } else {
        r = sm_fold(m, o, w)
    }
    if r < 0 { r = gv_find(m, o, w, p) }
    m.ins.op[w] = 0
    if w == m.ins.n - 1 { m.ins.n = w }
    return r
}

fn gv_make_there(mut m: Ir, mut o: Opt, v: int, i: int, p: int) -> int {
    let w = gv_on_edge(m, o, v, i)
    gv_room(o, m)
    o.uses.d[w] = 0
    mut j = 0
    while j < m.ops.shape[m.ins.op[w]] {
        o.uses.d[use_at(m, w, j)] += 1
        j += 1
    }
    ins_link_before(m, w, m.blk.last[p])
    gv_enter(m, o, w)
    return w
}

// ---- loads where ways meet ----------------------------------------------------------------------------
// A load whose place was written on some ways to block b only: where every way knows what the place holds,
// from a store or an earlier load, a phi takes its place. One way may lack it when the load runs whenever
// b does, or cannot fail: then that way loads. The next round of a loop often knows what the round
// before has loaded or stored. Addresses are compared as sums, however they were computed.
fn gv_loads(mut m: Ir, mut o: Opt) -> bool {
    let start = o.changed
    if !pl_enter_all(m, o) { return false }
    ints_to(o.gv.cuts, m.blk.n, 0)
    o.gv.cut.n = 0
    mut i = 0
    while i < o.g.order.n {
        o.gv.cuts.d[o.g.order.d[i]] = 0 - 1
        i += 1
    }
    let n = o.gv.homes.n
    i = 0
    while i < n {
        gv_loads_of(m, o, o.gv.homes.d[i], false)
        i += 1
    }
    i = n - 1
    while i >= 0 {
        if o.gv.homes.d[i] != o.gv.entry { gv_loads_of(m, o, o.gv.homes.d[i], true) }
        i -= 1
    }
    o.gv.via = 0 - 1
    if o.changed != start { settle_all(m, o) }
    return o.changed != start
}

// Bucket of load v by the sum its address is
fn pl_bucket(m: Ir, mut o: Opt, v: int) -> int {
    ad_start(o)
    ad_place(m, o, m.ins.a[v], m.ins.b[v], m.ins.k[v] & 240, m.ins.x[v], 1)
    mut h = mix(o.gv.rest, m.ins.k[v] & 15)
    mut i = 0
    while i < o.gv.terms {
        if o.gv.times[i] != 0 { h = h + mix(o.gv.term[i], o.gv.times[i]) }
        i += 1
    }
    return (h ^ lsr(h, 32)) & o.gv.pmask
}

fn pl_enter(m: Ir, mut o: Opt, v: int) {
    let h = pl_bucket(m, o, v)
    ints_to(o.gv.pnext, m.ins.n, 0 - 1)
    o.gv.pnext.d[v] = o.gv.phead.d[h]
    o.gv.phead.d[h] = v
}

// False when there are not two loads
fn pl_enter_all(m: Ir, mut o: Opt) -> bool {
    o.gv.loads.n = 0
    o.gv.homes.n = 0
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        let before = o.gv.loads.n
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.op[v] == O_LOAD() { ints_push(o.gv.loads, v) }
            v = m.ins.nx[v]
        }
        if o.gv.loads.n > before { ints_push(o.gv.homes, b) }
        i += 1
    }
    if o.gv.loads.n < 2 { return false }
    mut size = 64
    while size < o.gv.loads.n * 2 { size = size * 2 }
    ints_fill(o.gv.phead, size, 0 - 1)
    o.gv.pmask = size - 1
    i = 0
    while i < o.gv.loads.n {
        pl_enter(m, o, o.gv.loads.d[i])
        i += 1
    }
    return true
}

// A load that reads in state `state` what v reads and that reaches block blk, or -1
fn pl_find(m: Ir, mut o: Opt, v: int, state: int, blk: int) -> int {
    mut p = o.gv.phead.d[pl_bucket(m, o, v)]
    mut n = 0
    while p >= 0 && n < 16 {
        let alike = p != v && m.ins.op[p] == O_LOAD() && m.ins.ty[p] == m.ins.ty[v] && (m.ins.k[p] & 15) == (m.ins.k[v] & 15) && o.gv.state.d[p] == state
        if alike { if dominates(o.g, m.ins.blk[p], blk) && gv_runs_before(m, p, v, blk) {
            ad_between(m, o, v, p)
            if ad_known(o) && o.gv.rest == 0 { return p }
        } }
        p = o.gv.pnext.d[p]
        n += 1
    }
    return 0 - 1
}

// Two loads of one block: does p stand in front of v? For the end of a block everything in it does
fn gv_runs_before(m: Ir, p: int, v: int, blk: int) -> bool {
    if m.ins.blk[p] != m.ins.blk[v] || blk != m.ins.blk[v] || m.ins.nx[p] == p { return true }
    mut w = m.ins.pv[v]
    mut n = 0
    while w >= 0 && n < 64 {
        if w == p { return true }
        w = m.ins.pv[w]
        n += 1
    }
    return false
}

// The loads of block c, those that wait for the first block of a loop or the others
fn gv_loads_of(mut m: Ir, mut o: Opt, c: int, loops: bool) {
    mut calm = true
    mut v = m.blk.first[c]
    while v >= 0 {
        let next = m.ins.nx[v]
        let op = m.ins.op[v]
        if op == O_LOAD() {
            if o.uses.d[v] > 0 { gv_load_again(m, o, v, c, loops, calm) }
        } else if (m.ops.flags[op] & 34) != 0 && op != O_STORE() {
            calm = false
        }
        v = next
    }
}

fn gv_load_again(mut m: Ir, mut o: Opt, v: int, c: int, loops: bool, calm: bool) {
    let b = 0 - 2 - o.gv.state.d[v]
    if !loops {
        o.gv.via = 0 - 1
        let p = pl_find(m, o, v, o.gv.state.d[v], c)
        if p >= 0 {
            gv_replace(m, o, v, settled(m, o, p))
            return
        }
    }
    if b < 0 { return }
    if (o.g.header.d[b] == b) == loops && n_preds(o.g, b) <= 8 { gv_load_meet(m, o, v, b, calm && b == c) }
}

// Certain not to fail wherever it stands: inside of a slot or of data
fn gv_is_safe(m: Ir, o: Opt, v: int) -> bool {
    if (m.ins.k[v] & MF_NT()) != 0 { return true }
    let a = m.ins.a[v]
    if m.ins.b[v] >= 0 || m.ins.x[v] < 0 { return false }
    let end = m.ins.x[v] + gv_size(m, v)
    if m.ins.op[a] == O_SLOT() { return end <= m.ins.x[a] }
    if m.ins.op[a] != O_ADDR() { return false }
    let d = dat_find(m, o, m.ins.x[a])
    if d < 0 { return false }
    return end <= m.dat.size.d[d]
}

fn gv_load_meet(mut m: Ir, mut o: Opt, v: int, b: int, certain: bool) {
    let n = n_preds(o.g, b)
    o.list.n = 0
    mut missing = 0 - 1
    mut i = 0
    while i < n {
        let r = gv_load_there(m, o, v, b, i)
        if r < 0 {
            if missing >= 0 || r == GAVE_UP() || !(certain || gv_is_safe(m, o, v)) { return }
            missing = i
        }
        ints_push(o.list, r)
        i += 1
    }
    if missing >= 0 {
        let p = pred_at(o.g, b, missing)
        // Not into the round of a loop what stood in front of it, and not where two edges are one
        if o.g.header.d[b] == b && dominates(o.g, b, p) { return }
        if n_succ(m, p) != 1 && edge_count(m, p, b) != 1 { return }
        o.list.d[missing] = gv_load_early(m, o, v, b, missing, certain)
    }
    let at = m.pool.n
    i = 0
    while i < n {
        let e = gv_cut_at(o, b, i)
        ints_push(m.pool, if e >= 0 { e } else { pred_at(o.g, b, i) })
        ints_push(m.pool, o.list.d[i])
        o.uses.d[o.list.d[i]] += 1
        i += 1
    }
    let phi = ins_free(m, O_PHI(), m.ins.ty[v], at, n, 0 - 1, 0, 0)
    ins_link_before(m, phi, m.blk.first[b])
    gv_room(o, m)
    // Later questions find the phi through a load that stands nowhere
    let seen = ins_free(m, O_LOAD(), m.ins.ty[v], m.ins.a[v], m.ins.b[v], 0 - 1, m.ins.x[v], m.ins.k[v])
    m.ins.blk[seen] = b
    m.ins.nx[seen] = seen
    m.ins.fwd[seen] = phi
    gv_room(o, m)
    o.gv.state.d[seen] = st_join(b)
    pl_enter(m, o, seen)
    gv_replace(m, o, v, phi)
}

fn edge_count(m: Ir, p: int, b: int) -> int {
    mut n = 0
    mut i = n_succ(m, p) - 1
    while i >= 0 {
        if succ_at(m, p, i) == b { n += 1 }
        i -= 1
    }
    return n
}

// The block that was put into edge i of block b, -1 when there is none
fn gv_cut_at(o: Opt, b: int, i: int) -> int {
    if o.gv.cuts.d[b] < 0 { return 0 - 1 }
    return o.gv.cut.d[o.gv.cuts.d[b] + i]
}

// What the place of v holds at the end of edge i of block b; -1 = not known, GAVE_UP = has no address there
fn gv_load_there(mut m: Ir, mut o: Opt, v: int, b: int, i: int) -> int {
    let p = pred_at(o.g, b, i)
    o.at = m.blk.last[p]
    o.gv.via = b
    o.gv.edge = i
    ad_start(o)
    ad_place(m, o, m.ins.a[v], m.ins.b[v], m.ins.k[v] & 240, m.ins.x[v], 1)
    mut r = GAVE_UP()
    if o.gv.lost == 0 {
        let s = gv_clobber(m, o, v, o.gv.out.d[p])
        r = 0 - 1
        if s >= 0 { r = gv_forward(m, o, s, v) }
        if r < 0 { r = pl_find(m, o, v, s, p) }
        if r >= 0 { r = settled(m, o, r) }
    }
    o.gv.via = 0 - 1
    return r
}

// Value v as it is on edge i of block b, made at the end of that edge when it has to be
fn gv_carry(mut m: Ir, mut o: Opt, value: int, b: int, i: int) -> int {
    if value < 0 { return value }
    let v = settled(m, o, value)
    if m.ins.op[v] == O_PHI() && m.ins.blk[v] == b { return settled(m, o, use_at(m, v, i)) }
    if gv_above(m, o, v, b) { return v }
    let x = gv_carry(m, o, m.ins.a[v], b, i)
    let y = gv_carry(m, o, m.ins.b[v], b, i)
    return mk2(m, o, m.ins.op[v], m.ins.ty[v], x, y)
}

// The load as far up as the start of edge i of block b, in a block of its own when p goes elsewhere as well
fn gv_load_early(mut m: Ir, mut o: Opt, v: int, b: int, i: int, certain: bool) -> int {
    let p = pred_at(o.g, b, i)
    o.at = m.blk.last[p]
    let x = gv_carry(m, o, m.ins.a[v], b, i)
    let y = gv_carry(m, o, m.ins.b[v], b, i)
    // The promises of ro and tag were made for ways on which v runs, nt for operands as v has them
    let w = ins_free(m, O_LOAD(), m.ins.ty[v], x, y, 0 - 1, m.ins.x[v], if certain { m.ins.k[v] & (0 - 1 - MF_NT()) } else { bor(m.ins.k[v] & 255, MF_ANY()) })
    m.ins.pos[w] = m.ins.pos[v]
    gv_room(o, m)
    o.uses.d[w] = 0
    o.uses.d[x] += 1
    if y >= 0 { o.uses.d[y] += 1 }
    mut e = gv_cut_at(o, b, i)
    if e < 0 && n_succ(m, p) != 1 { e = gv_cut_edge(m, o, p, b, i) }
    ins_link_before(m, w, m.blk.last[if e >= 0 { e } else { p }])
    return w
}

// A new block in edge i of block b, which comes from p
fn gv_cut_edge(mut m: Ir, mut o: Opt, p: int, b: int, i: int) -> int {
    mut j = 0
    if o.gv.cuts.d[b] < 0 {
        o.gv.cuts.d[b] = o.gv.cut.n
        while j < n_preds(o.g, b) {
            ints_push(o.gv.cut, 0 - 1)
            j += 1
        }
    }
    let e = blk_new(m)
    blk_place_after(m, e, p)
    m.cur = e
    ir_jmp(m, b)
    j = 0
    while j < n_succ(m, p) {
        if succ_at(m, p, j) == b { set_succ(m, p, j, e) }
        j += 1
    }
    fl_rename_edge(m, b, p, e)
    o.gv.cut.d[o.gv.cuts.d[b] + i] = e
    o.gv.split = 1
    return e
}

// Constants and addresses of objects stand in the first block, once
fn gv_rooted(mut m: Ir, mut o: Opt, v: int) {
    if m.ins.op[v] == O_CONST() { m.ins.x[v] = if m.ins.ty[v] == T_F32() { zx32(m.ins.x[v]) } else { norm(m.ins.ty[v], m.ins.x[v]) } }
    if m.ins.op[v] != O_SLOT() {
        let bucket = gv_hash(m, v) & o.gv.mask
        let p = gv_find_in(m, o, v, m.ins.blk[v], bucket)
        if p >= 0 {
            gv_replace(m, o, v, p)
            return
        }
        gv_enter_in(o, v, bucket)
    }
    if m.ins.blk[v] != o.gv.entry {
        ins_unlink(m, v)
        ins_link_before(m, v, m.blk.first[o.gv.entry])
    }
}

fn gv_check(mut m: Ir, mut o: Opt, v: int) {
    let a = m.ins.a[v]
    if m.ins.op[v] == O_EXTENT() {
        if equals(m, m.ins.b[v], 0) {
            gv_drop(m, o, v)
            return
        }
    } else if m.ins.op[v] == O_CHK() {
        if is_constant(m, a) {
            if m.ins.x[a] != 0 {
                gv_drop(m, o, v)
                return
            }
        }
    } else if is_constant(m, a) && is_constant(m, m.ins.b[v]) {
        if m.ins.x[a] >= 0 && m.ins.x[a] < right_num(m, v) {
            gv_drop(m, o, v)
            return
        }
    }
    if gv_find(m, o, v, m.ins.blk[v]) >= 0 {
        gv_drop(m, o, v)
        return
    }
    gv_enter(m, o, v)
}

fn gv_ins(mut m: Ir, mut o: Opt, v: int) {
    o.at = v
    m.pos = m.ins.pos[v]
    let op = m.ins.op[v]
    let flags = m.ops.flags[op]
    settle(m, o, v)
    if op == O_PHI() {
        let r = gv_phi(m, o, v)
        if r >= 0 { gv_replace(m, o, v, r) } else { gv_enter(m, o, v) }
    } else if is_rooted(op) {
        gv_rooted(m, o, v)
    } else if op == O_LOAD() {
        gv_load(m, o, v)
    } else if op == O_STORE() {
        gv_store(m, o, v)
    } else if op == O_PROJ() {
        gv_proj(m, o, v)
    } else if op == O_CALL() || op == O_CALLX() || op == O_CALLP() {
        gv_call(m, o, v)
    } else if op == O_CHK() || op == O_CHKIDX() || op == O_EXTENT() {
        gv_check(m, o, v)
    } else if (flags & 2) == 0 || (op >= O_SADDT() && op <= O_UMULT()) || op == O_PARAM() {
        gv_pure(m, o, v)
    } else if op == O_MCOPY() || op == O_MFILL() {
        let nothing = equals(m, m.ins.c[v], 0) || (op == O_MCOPY() && m.ins.a[v] == m.ins.b[v])
        if nothing {
            gv_drop(m, o, v)
            return
        }
        o.gv.before.d[v] = o.gv.now
        o.gv.now = v
    } else if (flags & 16) != 0 {
        o.gv.before.d[v] = o.gv.now
        o.gv.now = v
    } else if op == O_BR() {
        // The opposite condition exchanges the targets
        let c = m.ins.a[v]
        if is_opc(m, c, O_XOR()) {
            if right_num(m, c) == 1 && is_bool(m, m.ins.a[c]) {
                sm_operand(m, o, v, 0, m.ins.a[c])
                let t = m.ins.b[v]
                m.ins.b[v] = m.ins.c[v]
                m.ins.c[v] = t
                o.changed += 1
            }
        }
    }
}

fn gv_block(mut m: Ir, mut o: Opt, b: int) {
    if b == o.gv.entry {
        o.gv.now = ST_START()
    } else if o.gv.between.d[b] != 0 {
        o.gv.now = st_join(b)
    } else {
        o.gv.now = o.gv.out.d[o.g.order.d[o.g.idom.d[o.g.num.d[b]]]]
    }
    mut v = m.blk.first[b]
    while v >= 0 {
        // What a rule puts in front of v is numbered already
        let next = m.ins.nx[v]
        gv_ins(m, o, v)
        v = next
    }
    o.gv.out.d[b] = o.gv.now
}

// Do two loop variables run in step? p and q are taken to be equal while their next
// values are compared.
fn gv_in_step(m: Ir, x: int, y: int, p: int, q: int, depth: int) -> bool {
    if x == y || (x == p && y == q) { return true }
    let op = m.ins.op[x]
    if depth == 0 || op != m.ins.op[y] || m.ins.ty[x] != m.ins.ty[y] || m.ins.k[x] != m.ins.k[y] { return false }
    if op < O_ADD() || op > O_SELECT() || (x_counts(m, op) && m.ins.x[x] != m.ins.x[y]) { return false }
    let n = m.ops.shape[op]
    mut i = 0
    while i < n {
        if !gv_in_step(m, use_at(m, x, i), use_at(m, y, i), p, q, depth - 1) { return false }
        i += 1
    }
    return true
}

fn gv_twins(mut m: Ir, mut o: Opt) -> bool {
    mut any = false
    mut i = 1
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        if o.g.header.d[b] == b {
            mut q = m.blk.first[b]
            mut n = 0
            while q >= 0 && m.ins.op[q] == O_PHI() && n < 24 {
                let next = m.ins.nx[q]
                mut p = m.blk.first[b]
                while p != q {
                    if gv_twin(m, p, q) {
                        gv_replace(m, o, q, p)
                        any = true
                        p = q
                    } else {
                        p = m.ins.nx[p]
                    }
                }
                q = next
                n += 1
            }
        }
        i += 1
    }
    return any
}

fn gv_twin(m: Ir, p: int, q: int) -> bool {
    if m.ins.ty[p] != m.ins.ty[q] { return false }
    let n = m.ins.b[p]
    mut i = 0
    while i < n {
        if m.pool.d[m.ins.a[p] + 2 * i] != m.pool.d[m.ins.a[q] + 2 * i] { return false }
        if !gv_in_step(m, use_at(m, p, i), use_at(m, q, i), p, q, 4) { return false }
        i += 1
    }
    return true
}

// Uses of values that were replaced
// Numbers all values of function f; o.g is up to date. True when something changed
fn gvn(mut m: Ir, mut o: Opt, f: int) -> bool {
    let before = o.changed
    let n = count_uses(m, o)
    gv_room(o, m)
    gv_table(o, n)
    o.gv.entry = m.fun.first[f]
    m.curfn = f
    o.gv.via = 0 - 1
    o.gv.split = 0
    gv_open_slots(m, o)
    gv_regions(m, o)
    gv_phi_zeros(m, o)
    mut i = 0
    while i < o.g.tree.n {
        gv_block(m, o, o.g.tree.d[i])
        i += 1
    }
    settle_phis(m, o)
    if gv_twins(m, o) { settle_all(m, o) }
    gv_loads(m, o)
    gv_phi_forget(m, o)
    return o.changed != before
}
