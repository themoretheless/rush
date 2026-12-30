// Repeated pointwise vector maps. If a long chain has just one
// nonconstant input, save that input and its result by position. Compare
// all bits (also the signs of zeros and NaN payloads) before reusing a
// group. The reduction and every store still run, in their original order.
// A shift applied to the input may change on every traversal.

fn MC_LIMIT() -> int { return 16384 } // bytes per array, at most one pair per frame

struct MapCache {
    block: int, pre: int, after: int, src: int, dst: int,
    first: int, out: int, stop: int, step: int, moves: int,
    keys: Ints, puts: Ints, sums: Ints
}

fn mc_pure(op: int) -> bool {
    return op >= O_VADD() && op <= O_VABS() || op >= O_VFADD() && op <= O_VFCMGE() ||
           op >= O_VFFLOOR() && op <= O_VFROUND()
}

fn mc_access(m: Ir, v: int, op: int, base: int, offset: int) -> bool {
    return m.ins.op[v] == op && m.ins.a[v] == base && m.ins.b[v] < 0 && m.ins.x[v] == offset &&
           lp_mem_fmt(m, v) == M_V() && (m.ins.k[v] & (MF_ANY() + MF_FREE())) == 0
}

// Only the key can depend on anything outside the chain, except for
// literal constants. Account for all uses, including those after the loop.
fn mc_group(m: Ir, mut o: Opt, mut c: MapCache, read: int) -> int {
    let bad = 0 - 1
    let at = 16 * c.keys.n
    if !mc_access(m, read, O_LOAD(), c.src, at) || !one_use(o, read) { return bad }
    let key = m.ins.nx[read]
    let op = m.ins.op[key]
    if op != O_VFADD() && op != O_VFSUB() && op != O_VFMUL() && op != O_VADD() && op != O_VSUB() { return bad }
    if m.ins.a[key] != read || m.ins.blk[m.ins.b[key]] == c.block { return bad }
    let stamp = next_stamp(o)
    o.seen.d[key] = stamp
    mut left = o.uses.d[key]
    mut count = 0
    mut v = m.ins.nx[key]
    while mc_pure(m.ins.op[v]) {
        if m.ins.ty[v] != T_V() || count >= 64 { return bad }
        for j in irange(0, n_uses(m, v)) {
            let x = use_at(m, v, j)
            if x < 0 { return bad }
            if o.seen.d[x] == stamp { left -= 1 }
            else if m.ins.op[x] != O_VSPLAT() || !is_constant(m, m.ins.a[x]) { return bad }
        }
        o.seen.d[v] = stamp
        left += o.uses.d[v]
        count += 1
        v = m.ins.nx[v]
    }
    if count < 18 || !mc_access(m, v, O_STORE(), c.dst, at) || o.seen.d[m.ins.c[v]] != stamp { return bad }
    let next = m.ins.nx[v]
    mut sum = bad
    if m.ins.op[next] == O_VFADD() && m.ins.b[next] == m.ins.c[v] {
        let phi = m.ins.a[next]
        if !lp_is_phi(m, phi) || m.ins.blk[phi] != c.block || lp_phi_of(m, phi, c.block) != next { return bad }
        sum = next
        left -= 1
    }
    if left != 1 { return bad }
    ints_push(c.keys, key)
    ints_push(c.puts, v)
    ints_push(c.sums, sum)
    return if sum < 0 { next } else { m.ins.nx[next] }
}

fn mc_step(m: Ir, iv: int, v: int, c: MapCache) -> bool {
    return is_opc(m, v, O_ADD()) && m.ins.a[v] == iv && right_num(m, v) == c.step &&
           lp_phi_of(m, iv, c.block) == v
}

fn mc_body(m: Ir, mut o: Opt, mut c: MapCache) -> bool {
    let b = c.block
    let end = m.blk.last[b]
    mut v = m.blk.first[b]
    while lp_is_phi(m, v) { v = m.ins.nx[v] }
    if m.ins.op[v] != O_LOAD() || m.ins.ty[v] != T_V() { return false }
    c.src = m.ins.a[v]
    if !lp_is_phi(m, c.src) || m.ins.blk[c.src] != b { return false }
    mut put = m.ins.nx[v]
    while put != end && m.ins.op[put] != O_STORE() { put = m.ins.nx[put] }
    if put == end { return false }
    c.dst = m.ins.a[put]
    if !lp_is_phi(m, c.dst) || m.ins.blk[c.dst] != b || c.dst == c.src { return false }
    c.first = lp_phi_of(m, c.src, c.pre)
    c.out = lp_phi_of(m, c.dst, c.pre)
    while m.ins.op[v] == O_LOAD() {
        if c.keys.n >= 8 { return false }
        v = mc_group(m, o, c, v)
        if v < 0 { return false }
    }
    if c.keys.n != 8 && c.keys.n != 4 && c.keys.n != 2 { return false }
    c.step = 16 * c.keys.n
    c.moves = v
    if !mc_step(m, c.src, v, c) { return false }
    let test = m.ins.nx[v]
    if m.ins.op[test] != O_ICMP() || m.ins.a[test] != v || m.ins.k[test] != C_NE() + (T_I64() << 8) { return false }
    c.stop = m.ins.b[test]
    if m.ins.blk[c.stop] == b || m.ins.a[end] != test { return false }
    let advance = m.ins.nx[test]
    return mc_step(m, c.dst, advance, c) && m.ins.nx[advance] == end
}

// Every iteration of the fast loop occupies a whole group. Its input
// and output ranges must be disjoint before we move stores to the end.
fn mc_guard(mut m: Ir, mut g: Cfg, c: MapCache, bytes: int) -> int {
    // Adding step-1 maps overlapping displacements to [0,2*step-2].
    let gap = lp_addi(m, g, lp_sub(m, g, c.first, c.out), c.step - 1)
    let apart = lp_cmp(m, g, C_UGE(), gap, lp_int(m, g, T_I64(), 2 * c.step - 1))
    let small = lp_cmp(m, g, C_ULE(), lp_addi(m, g, bytes, 0 - 256), lp_int(m, g, T_I64(), MC_LIMIT() - 256))
    let rest = lp_bin(m, g, O_AND(), T_I64(), bytes, lp_int(m, g, T_I64(), c.step - 1))
    let whole = lp_cmp(m, g, C_EQ(), rest, lp_int(m, g, T_I64(), 0))
    return lp_both(m, g, lp_both(m, g, apart, whole), small)
}

fn mc_equal(mut m: Ir, c: MapCache, ptr: int) -> int {
    mut diffs = ints_new(8)
    for i in irange(0, c.keys.n) {
        let old = ir_load(m, T_V(), ptr, 0 - 1, i * 16, M_V())
        ints_push(diffs, emit(m, O_VXOR(), T_V(), c.keys.d[i], old, 0 - 1, 0, VC_16B()))
    }
    mut n = c.keys.n
    while n > 1 {
        n = n / 2
        for i in irange(0, n) {
            diffs.d[i] = emit(m, O_VOR(), T_V(), diffs.d[i], diffs.d[i + n], 0 - 1, 0, VC_16B())
        }
    }
    let any = emit(m, O_VUMAXV(), T_I32(), diffs.d[0], 0 - 1, 0 - 1, 0, VC_4S())
    return ir_cmp(m, C_EQ(), T_I32(), any, ir_const(m, T_I32(), 0))
}

fn mc_move(mut m: Ir, v: int, b: int) {
    ins_unlink(m, v)
    ins_link_last(m, v, b)
}

// Leave the loads and key operations in the header. Each remaining
// expression runs only on a miss. Either way, its value reaches the
// original store and any reduction through the same join.
fn mc_split(mut m: Ir, c: MapCache, ptr: int, fill: int, hit: int, join: int) {
    m.cur = fill
    for i in irange(0, c.keys.n) {
        ir_store(m, ptr, 0 - 1, c.keys.d[i], i * 16, M_V())
    }
    for i in irange(0, c.keys.n) {
        let key = c.keys.d[i]
        let store = c.puts.d[i]
        let out = m.ins.c[store]
        while m.ins.nx[key] != store { mc_move(m, m.ins.nx[key], fill) }
        m.cur = fill
        ir_store(m, ptr, 0 - 1, out, MC_LIMIT() + i * 16, M_V())
        m.cur = hit
        let old = ir_load(m, T_V(), ptr, 0 - 1, MC_LIMIT() + i * 16, M_V())
        let value = hc_phi(m, join, T_V(), fill, out)
        lp_phi_add(m, value, hit, old)
        mc_move(m, store, join)
        m.ins.c[store] = value
        let sum = c.sums.d[i]
        if sum >= 0 {
            mc_move(m, sum, join)
            m.ins.b[sum] = value
        }
    }
    mut v = c.moves
    while v >= 0 {
        let next = m.ins.nx[v]
        mc_move(m, v, join)
        v = next
    }
    lp_jmp(m, fill, join)
    lp_jmp(m, hit, join)
    lp_rename_pred(m, c.block, c.block, join)
}

// The byte count starts at zero and is published only on completion of
// the last group. A first traversal or a size change writes every pair
// without reading the uninitialised part of the frame.
fn mc_build(mut m: Ir, mut g: Cfg, f: int, r: int, c: MapCache) {
    let b = c.block
    m.pos = m.ins.pos[c.moves]
    lp_close(m, g, r)
    lp_clone(m, g, r)
    let raw = lp_got_block(g, b)
    // The slot now carries values between traversals.
    mut parent = g.w.t.up.d[r]
    while parent >= 0 {
        let head = g.w.t.head.d[parent]
        m.blk.facts[head] = m.blk.facts[head] & ~LF_INDEPENDENT()
        parent = g.w.t.up.d[parent]
    }
    let entry = m.fun.first[f]
    let at = m.blk.last[entry]
    let none = 0 - 1
    let slot = put_in(m, at, O_SLOT(), T_I64(), none, none, 2 * MC_LIMIT() + 16, 16)
    let data = put_in(m, at, O_ADD(), T_I64(), slot, put_number(m, at, T_I64(), 16), 0, 0)
    let zero = put_in(m, at, O_CONST(), T_I64(), none, none, 0, 0)
    ins_link_before(m, ins_free(m, O_STORE(), T_NONE(), slot, none, zero, 0, M_I64()), at)
    let enter = lp_block_before(m, b)
    let probe = lp_block_before(m, c.after)
    let hit = lp_block_before(m, c.after)
    let fill = lp_block_before(m, c.after)
    let join = lp_block_before(m, c.after)
    let save = lp_block_before(m, c.after)
    lp_at_end(g, m, c.pre)
    let bytes = lp_sub(m, g, c.stop, c.first)
    let within = mc_guard(m, g, c, bytes)
    let old = put_in(m, m.blk.last[c.pre], O_LOAD(), T_I64(), slot, none, 0, M_I64())
    let active = lp_cmp(m, g, C_GE(), old, zero)
    let ok = lp_both(m, g, within, active)
    // If no group matched, use the original loop for the next 30
    // traversals. A negative countdown cannot be a valid byte count.
    let wait = lp_select(m, g, active, zero, lp_addi(m, g, old, 1))
    ins_link_before(m, ins_free(m, O_STORE(), T_NONE(), slot, none, wait, 0, M_I64()), m.blk.last[c.pre])
    lp_branch(m, c.pre, ok, enter, raw)
    lp_rename_pred(m, b, c.pre, enter)
    m.cur = enter
    let ready = ir_cmp(m, C_EQ(), T_I64(), old, bytes)
    let ptr = hc_phi(m, b, T_I64(), enter, data)
    let nohit = hc_phi(m, b, T_I32(), enter, ready)
    let falsebit = ir_const(m, T_I32(), 0)
    ir_jmp(m, b)
    mc_split(m, c, ptr, fill, hit, join)
    let missing = hc_phi(m, join, T_I32(), fill, nohit)
    lp_phi_add(m, missing, hit, falsebit)
    lp_phi_add(m, nohit, join, missing)
    m.cur = b
    ir_br(m, ready, probe, fill)
    m.cur = probe
    ir_br(m, mc_equal(m, c, ptr), hit, fill)
    let inc = put_in(m, m.blk.last[join], O_ADD(), T_I64(), ptr, m.ins.b[c.moves], 0, 0)
    lp_phi_add(m, ptr, join, inc)
    lp_turn(m, join, c.after, save)
    lp_rename_pred(m, c.after, b, save)
    m.cur = save
    let state = emit(m, O_SELECT(), T_I64(), missing, ir_const(m, T_I64(), 0 - 30), bytes, 0, 0)
    ir_store(m, slot, none, state, 0, M_I64())
    ir_jmp(m, c.after)
}

fn cache_mapped(mut m: Ir, mut o: Opt, f: int) -> bool {
    if m.ops.flags[O_NO_RECORDS()] != 0 || o.cg.loops.d[f] != 0 || o.cg.taken.d[f] != 0 || o.cg.room.d[f] > 16384 { return false }
    mut ready = false
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        let end = m.blk.last[b]
        if o.g.depth.d[b] < 2 || m.ins.op[end] != O_BR() || m.ins.b[end] != b || n_preds(o.g, b) != 2 { continue }
        let after = m.ins.c[end]
        if n_preds(o.g, after) != 1 { continue }
        mut first = m.blk.first[b]
        while lp_is_phi(m, first) { first = m.ins.nx[first] }
        if m.ins.op[first] != O_LOAD() || m.ins.ty[first] != T_V() { continue }
        if !ready {
            // Calls may already have been inlined. Check the actual
            // slots, including any pair inserted on an earlier pass.
            mut room = 16384
            for j in irange(0, o.g.order.n) {
                mut v = m.blk.first[o.g.order.d[j]]
                while v >= 0 {
                    if m.ins.op[v] == O_SLOT() {
                        if m.ins.x[v] > room { return false }
                        room -= m.ins.x[v]
                    }
                    v = m.ins.nx[v]
                }
            }
            count_uses(m, o)
            lp_table(o.g, m)
            ready = true
        }
        let r = o.g.w.t.of.d[b]
        if r < 0 || o.g.w.t.count.d[r] != 1 || o.g.w.t.pre.d[r] < 0 || o.g.w.t.head.d[r] != b { continue }
        mut c = MapCache { block: b, pre: o.g.w.t.pre.d[r], after: after, src: 0, dst: 0, first: 0,
            out: 0, stop: 0, step: 0, moves: 0, keys: ints_new(8), puts: ints_new(8), sums: ints_new(8) }
        if mc_body(m, o, c) {
            mc_build(m, o.g, f, r, c)
            return true
        }
    }
    return false
}
