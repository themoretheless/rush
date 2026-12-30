// Recursive construction of fixed-arity records, with a constant leaf
// and one allocation per returned child. A few complete bottom levels
// fit in a small part of a chunk. Test for room once and emit the same
// stores in construction order. No sharing, even for equal children.
// At chunk boundaries use all the original allocation and failure paths.
struct BranchGroup {
    n: int, depth: int, below: int, slot: int, base: int, step: int, width: int,
    levels: int, leaves: Ints, nodes: Ints
}

// Nothing in a skipped invocation may depend on the caller's progress
// through the region except the allocation itself. The one admitted
// precondition holds at every depth in the group, including the leaves.
fn bg_entry(m: Ir, f: int, mut p: BranchGroup) -> bool {
    let entry = m.fun.first[f]
    let t = m.blk.last[entry]
    if m.ins.op[t] != O_BR() { return false }
    let test = m.ins.a[t]
    if m.ins.op[test] != O_ICMP() || m.ins.k[test] != C_EQ() + (T_I64() << 8) || !lp_const_is(m, m.ins.b[test], 0) { return false }
    p.depth = m.ins.a[test]
    if m.ins.op[p.depth] != O_PARAM() { return false }
    mut v = m.blk.first[entry]
    while v != t {
        let op = m.ins.op[v]
        if op == O_CHK() {
            let c = m.ins.a[v]
            if m.ins.op[c] != O_ICMP() || m.ins.k[c] != C_GE() + (T_I64() << 8) { return false }
            if m.ins.a[c] != p.depth || !lp_const_is(m, m.ins.b[c], 0) { return false }
        } else if op != O_PARAM() && op != O_CONST() && op != O_ICMP() { return false }
        v = m.ins.nx[v]
    }
    let leaf = m.ins.b[t]
    let ret = m.blk.first[leaf]
    if m.ins.op[ret] != O_RET() || m.ins.b[ret] != p.n { return false }
    for i in irange(0, p.n) {
        let x = last_value(m, leaf, i)
        if !lp_is_const(m, x) || m.ins.ty[x] != T_I64() { return false }
        ints_push(p.leaves, x)
    }
    p.step = m.ins.c[t]
    p.below = m.blk.first[p.step]
    let op = m.ins.op[p.below]
    if op == O_ADD() { return m.ins.a[p.below] == p.depth && lp_const_is(m, m.ins.b[p.below], 0 - 1) }
    if op != O_SUB() && op != O_SSUBT() { return false }
    return m.ins.a[p.below] == p.depth && lp_const_is(m, m.ins.b[p.below], 1)
}

// The tuple returned by the call is stored as consecutive fields.
// Each call descends one level with exactly the same other arguments.
fn bg_child(m: Ir, o: Opt, f: int, mut p: BranchGroup, call: int) -> int {
    if called_fun(m, call) != f || !in_fits(m, call, f) || (m.ins.k[call] & (A_COLD() + A_NOINLINE() + A_NORET())) != 0 { return 0 - 1 }
    for j in irange(0, m.ins.b[call]) {
        let a = param_row(m, f, j)
        if a < 0 || use_at(m, call, j) != (if a == p.depth { p.below } else { a }) { return 0 - 1 }
    }
    mut values = ints_new(p.n)
    ints_push(values, call)
    mut v = m.ins.nx[call]
    for j in irange(1, p.n) {
        if m.ins.op[v] != O_PROJ() || m.ins.a[v] != call || m.ins.x[v] != j { return 0 - 1 }
        ints_push(values, v)
        v = m.ins.nx[v]
    }
    if m.ins.op[v] != O_LOAD() { return 0 - 1 }
    let slot = m.ins.a[v]
    if m.ins.op[slot] != O_PARAM() || slot == p.depth || p.slot >= 0 && p.slot != slot { return 0 - 1 }
    p.slot = slot
    let end = m.ins.nx[v]
    if !rc_field(m, end, O_LOAD(), slot, 8) || ((bor(m.ins.k[v], m.ins.k[end])) & MF_ANY()) != 0 { return 0 - 1 }
    let add = m.ins.nx[end]
    if m.ins.op[add] != O_ADD() || !lp_const_is(m, m.ins.b[add], p.width) { return 0 - 1 }
    let node = rc_allocation(m, o, slot, m.ins.b[add], v)
    if node < 0 { return 0 - 1 }
    ints_push(p.nodes, node)
    v = m.ins.nx[node]
    for j in irange(0, p.n) {
        if !rc_field(m, v, O_STORE(), node, j * 8) || m.ins.c[v] != values.d[j] { return 0 - 1 }
        v = m.ins.nx[v]
    }
    return v
}

// The results of each level occupy a separate piece of the compiler's
// work list. Number the allocations in exactly the original order.
fn bg_emit(mut m: Ir, p: BranchGroup, levels: int, offset: int, mut results: Ints) -> int {
    if levels == 0 { return offset }
    mut pos = offset
    for j in irange(0, p.n) {
        pos = bg_emit(m, p, levels - 1, pos, results)
        for k in irange(0, p.n) {
            let value = results.d[(levels - 1) * p.n + k]
            ir_store(m, p.base, 0 - 1, value, pos + k * 8, M_I64())
        }
        let displacement = ir_const(m, T_I64(), pos)
        results.d[levels * p.n + j] = ir_bin(m, O_ADD(), T_I64(), p.base, displacement)
        pos += p.width
    }
    // A shallower tree is an exact prefix of the same sequence of
    // allocations. Stop on its last child and advance by its size.
    if offset == 0 {
        if levels < p.levels {
            let done = lp_block_before(m, p.step)
            let next = lp_block_before(m, p.step)
            let wanted = ir_const(m, T_I64(), levels)
            ir_br(m, ir_cmp(m, C_EQ(), T_I64(), p.depth, wanted), done, next)
            m.cur = done
            bg_done(m, p, results, levels, pos)
            m.cur = next
        } else { bg_done(m, p, results, levels, pos) }
    }
    return pos
}

fn bg_done(mut m: Ir, p: BranchGroup, results: Ints, levels: int, bytes: int) {
    let stop = ir_bin(m, O_ADD(), T_I64(), p.base, ir_const(m, T_I64(), bytes))
    ir_store(m, p.slot, 0 - 1, stop, 0, M_I64())
    let at = m.pool.n
    for i in irange(0, p.n) { ints_push(m.pool, results.d[levels * p.n + i]) }
    emit(m, O_RET(), T_NONE(), at, p.n, 0 - 1, 0, 0)
}

fn branch_group(mut m: Ir, o: Opt, f: int) -> bool {
    let n = m.fun.nrets[f]
    if o.cg.loops.d[f] == 0 || n < 2 || n > 4 || m.ops.flags[O_NO_RECORDS()] != 0 { return false }
    if (m.fun.attr[f] & (A_COLD() + A_NOINLINE())) != 0 || o.g.order.n != 3 + 3 * n { return false }
    mut p = BranchGroup { n: n, depth: 0, below: 0, slot: 0 - 1, base: 0, step: 0, width: ((8 * n + 15) >> 4) << 4,
        levels: 0, leaves: ints_new(n), nodes: ints_new(n) }
    if !bg_entry(m, f, p) { return false }
    mut v = m.ins.nx[p.below]
    for i in irange(0, n) {
        v = bg_child(m, o, f, p, v)
        if v < 0 { return false }
    }
    if m.ins.op[v] != O_RET() || m.ins.b[v] != n { return false }
    for i in irange(0, n) { if use_at(m, v, i) != p.nodes.d[i] { return false } }
    mut levels = 0
    mut bytes = 0
    while (bytes + p.width) * n <= 768 {
        bytes = (bytes + p.width) * n
        levels += 1
    }
    m.curfn = f
    m.pos = m.ins.pos[p.below]
    let probe = lp_block_before(m, p.step)
    let room = lp_block_before(m, p.step)
    let build = lp_block_before(m, p.step)
    lp_turn(m, m.fun.first[f], p.step, probe)
    m.cur = probe
    let depth = ir_const(m, T_I64(), levels)
    ir_br(m, ir_cmp(m, C_ULE(), T_I64(), p.depth, depth), room, p.step)
    m.cur = room
    p.base = ir_load(m, T_I64(), p.slot, 0 - 1, 0, M_I64())
    let limit = ir_load(m, T_I64(), p.slot, 0 - 1, 8, M_I64())
    let stop = ir_bin(m, O_ADD(), T_I64(), p.base, ir_const(m, T_I64(), bytes))
    let safe = ir_cmp(m, C_UGT(), T_I64(), stop, p.base)
    let fits = ir_cmp(m, C_ULT(), T_I64(), stop, limit)
    // An arbitrary input IR need not use the normal region layout.
    // Exclude aliasing with both words of the allocation cursor.
    let after = ir_bin(m, O_ADD(), T_I64(), p.slot, ir_const(m, T_I64(), 16))
    let before = ir_cmp(m, C_ULE(), T_I64(), after, p.base)
    let beyond = ir_cmp(m, C_ULE(), T_I64(), stop, p.slot)
    let apart = ir_bin(m, O_OR(), T_I32(), before, beyond)
    ir_br(m, ir_bin(m, O_AND(), T_I32(), apart, ir_bin(m, O_AND(), T_I32(), safe, fits)), build, p.step)
    m.cur = build
    p.levels = levels
    mut results = ints_new((levels + 1) * n)
    ints_fill(results, (levels + 1) * n, 0)
    for i in irange(0, n) { results.d[i] = p.leaves.d[i] }
    bg_emit(m, p, levels, 0, results)
    return true
}
