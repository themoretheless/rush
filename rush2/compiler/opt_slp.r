// Straight-line SLP vectoriser for 2-lane f64x2 and 4-lane f32x4 (docs/opt.md).
// Runs in opt_last on inner-loop blocks that contain no calls.
//
// Matches adjacent scalar stores (f64 x 2 or f32 x 4) fed by isomorphic FP ALU trees
// rooted at adjacent scalar loads or uniform scalars, emits NEON T_V loads/splats/ALU/stores,
// and forwards any external uses via O_VEXT (lane 0 is free in a64sel.r).

fn SLP_MAX_NODES() -> int { return 16 }
fn SLP_MAX_DEPTH() -> int { return 8 }
fn SLP_WINDOW() -> int { return 48 }

fn SK_SPLAT() -> int { return 0 }
fn SK_LOAD() -> int { return 1 }
fn SK_ALU() -> int { return 2 }

struct SlpWork {
    lanes: int,
    shape: int,
    fmt: int,
    esize: int,
    ty: int,
    blk: int,
    pre: int,           // loop preheader for hoisting uniform O_VSPLAT, or -1
    anchor: int,        // vector store/ALU insertion point (before last scalar store)
    n: int,
    kind: Ints,         // SK_*
    op: Ints,           // scalar op for SK_ALU
    c0: Ints,           // child node indices, -1 if unused
    c1: Ints,
    c2: Ints,
    vec: Ints,          // emitted T_V instruction
    place: Ints,        // insertion point for SK_LOAD
    l0: Ints,           // lane 0..3 values (parallel flat arrays)
    l1: Ints,
    l2: Ints,
    l3: Ints
}

fn slp_new() -> SlpWork {
    return SlpWork {
        lanes: 2, shape: 3, fmt: M_F64(), esize: 8, ty: T_F64(), blk: 0, pre: 0 - 1, anchor: 0, n: 0,
        kind: ints_new(SLP_MAX_NODES()), op: ints_new(SLP_MAX_NODES()),
        c0: ints_new(SLP_MAX_NODES()), c1: ints_new(SLP_MAX_NODES()), c2: ints_new(SLP_MAX_NODES()),
        vec: ints_new(SLP_MAX_NODES()), place: ints_new(SLP_MAX_NODES()),
        l0: ints_new(SLP_MAX_NODES()), l1: ints_new(SLP_MAX_NODES()),
        l2: ints_new(SLP_MAX_NODES()), l3: ints_new(SLP_MAX_NODES())
    }
}

fn slp_reset(mut s: SlpWork, lanes: int, blk: int, anchor: int) {
    s.lanes = lanes
    s.shape = if lanes == 2 { VC_2D() } else { VC_4S() }
    s.fmt = if lanes == 2 { M_F64() } else { M_F32() }
    s.esize = if lanes == 2 { 8 } else { 4 }
    s.ty = if lanes == 2 { T_F64() } else { T_F32() }
    s.blk = blk
    s.anchor = anchor
    s.n = 0
    s.kind.n = 0
    s.op.n = 0
    s.c0.n = 0
    s.c1.n = 0
    s.c2.n = 0
    s.vec.n = 0
    s.place.n = 0
    s.l0.n = 0
    s.l1.n = 0
    s.l2.n = 0
    s.l3.n = 0
}

fn slp_lane(s: SlpWork, idx: int, lane: int) -> int {
    if lane == 0 { return s.l0.d[idx] }
    if lane == 1 { return s.l1.d[idx] }
    if lane == 2 { return s.l2.d[idx] }
    return s.l3.d[idx]
}

fn slp_push_node(mut s: SlpWork, kind: int, op: int, v0: int, v1: int, v2: int, v3: int) -> int {
    if s.n >= SLP_MAX_NODES() { return 0 - 1 }
    let idx = s.n
    s.n += 1
    ints_push(s.kind, kind)
    ints_push(s.op, op)
    ints_push(s.c0, 0 - 1)
    ints_push(s.c1, 0 - 1)
    ints_push(s.c2, 0 - 1)
    ints_push(s.vec, 0 - 1)
    ints_push(s.place, 0 - 1)
    ints_push(s.l0, v0)
    ints_push(s.l1, v1)
    ints_push(s.l2, v2)
    ints_push(s.l3, v3)
    return idx
}

fn slp_find_node(s: SlpWork, v0: int, v1: int, v2: int, v3: int) -> int {
    mut i = 0
    while i < s.n {
        if s.l0.d[i] == v0 && s.l1.d[i] == v1 {
            if s.lanes == 2 || (s.l2.d[i] == v2 && s.l3.d[i] == v3) { return i }
        }
        i += 1
    }
    return 0 - 1
}

fn slp_vec_op(op: int) -> int {
    if op == O_FADD() { return O_VFADD() }
    if op == O_FSUB() { return O_VFSUB() }
    if op == O_FMUL() { return O_VFMUL() }
    if op == O_FDIV() { return O_VFDIV() }
    if op == O_FMA() { return O_VFMA() }
    if op == O_FNMA() { return O_VFNMA() }
    if op == O_FNEG() { return O_VFNEG() }
    if op == O_FABS() { return O_VFABS() }
    if op == O_FSQRT() { return O_VFSQRT() }
    return 0 - 1
}

fn slp_arity(op: int) -> int {
    if op == O_FNEG() || op == O_FABS() || op == O_FSQRT() { return 1 }
    if op == O_FMA() || op == O_FNMA() { return 3 }
    return 2
}

// Same memory addressing shape for M_V load/store: index < 0 (offset-only) or scale == 4 (16 bytes)
fn slp_mem_ok(m: Ir, v: int, fmt: int) -> bool {
    let k = m.ins.k[v]
    if (k & 15) != fmt || (k & MF_ANY()) != 0 { return false }
    if m.ins.b[v] >= 0 && ((k >> 4) & 15) != 4 { return false }
    return true
}

fn slp_offset_diff(m: Ir, mut o: Opt, b_ins: int, a_ins: int, want_diff: int) -> bool {
    if ((m.ins.k[a_ins] ^ m.ins.k[b_ins]) & 240) != 0 { return false }
    ad_between(m, o, b_ins, a_ins)
    return ad_known(o) && o.gv.rest == want_diff
}

// Check that operand op_v dominates position pos in block b (either outside b, or strictly before pos)
fn slp_dom_pos(m: Ir, b: int, op_v: int, pos: int) -> bool {
    if op_v < 0 || m.ins.blk[op_v] != b { return true }
    let p = slp_pos_in(m, b, op_v)
    return p >= 0 && p < pos
}

// Returns position (0..len) of target inside block b, or -1 if not in b
fn slp_pos_in(m: Ir, b: int, target: int) -> int {
    if m.ins.blk[target] != b { return 0 - 1 }
    mut v = m.blk.first[b]
    mut p = 0
    while v >= 0 {
        if v == target { return p }
        p += 1
        v = m.ins.nx[v]
    }
    return 0 - 1
}

fn slp_is_barrier(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_CHKIDX() || op == O_CHK() || op == O_TRAP() || op == O_UNREACH() { return true }
    if op == O_MCOPY() || op == O_MFILL() || op_is_call(op) { return true }
    return (lp_effect(m, v) & (EF_WRITES() + EF_BARRIER())) != 0 && op != O_STORE()
}

fn slp_disp_fits(off: int) -> bool {
    if off >= 0 - 256 && off < 256 { return true }
    return off >= 0 && (off & 15) == 0 && (off >> 4) < 4096
}

// Check if a constant offset fits M_V load/store displacement (ldur/stur [-256, 255] or scaled 16B)
// Disjointness check extending no_alias with same-base constant-offset comparison via ad_between
fn slp_no_alias(m: Ir, mut o: Opt, w: int, v: int) -> bool {
    if no_alias(m, o, w, v) { return true }
    if m.ins.op[w] != O_LOAD() && m.ins.op[w] != O_STORE() { return false }
    if m.ins.op[v] != O_LOAD() && m.ins.op[v] != O_STORE() { return false }
    if ((m.ins.k[w] ^ m.ins.k[v]) & 240) != 0 { return false }
    if m.ins.a[w] == m.ins.a[v] && m.ins.b[w] == m.ins.b[v] {
        let sw = lp_mem_size(m.ins.k[w] & 15)
        let sv = lp_mem_size(m.ins.k[v] & 15)
        let d = m.ins.x[w] - m.ins.x[v]
        if d >= sv || d + sw <= 0 { return true }
    }
    ad_between(m, o, w, v)
    if !ad_known(o) { return false }
    let sw = lp_mem_size(m.ins.k[w] & 15)
    let sv = lp_mem_size(m.ins.k[v] & 15)
    let d = o.gv.rest
    return d >= sv || d + sw <= 0
}

// Directional aliasing check:
// - Load group hoisted to lo (earliest): intervening store at p only conflicts with lanes p_k > p;
//   also g0's address operands must dominate lo.
// - Store group sunk to hi (anchor): intervening load/store at p only conflicts with lanes p_k < p.
fn slp_group_safe(m: Ir, mut o: Opt, s: SlpWork, g0: int, g1: int, g2: int, g3: int) -> bool {
    let is_store = m.ins.op[g0] == O_STORE()
    let p0 = slp_pos_in(m, s.blk, g0)
    let p1 = slp_pos_in(m, s.blk, g1)
    if p0 < 0 || p1 < 0 { return false }
    mut p2 = 0 - 1
    mut p3 = 0 - 1
    mut lo = min2(p0, p1)
    mut hi = max2(p0, p1)
    if s.lanes == 4 {
        p2 = slp_pos_in(m, s.blk, g2)
        p3 = slp_pos_in(m, s.blk, g3)
        if p2 < 0 || p3 < 0 { return false }
        lo = min2(lo, min2(p2, p3))
        hi = max2(hi, max2(p2, p3))
    }
    if hi - lo > SLP_WINDOW() { return false }
    if !is_store {
        if !slp_dom_pos(m, s.blk, m.ins.a[g0], lo) || !slp_dom_pos(m, s.blk, m.ins.b[g0], lo) { return false }
    }
    mut v = m.blk.first[s.blk]
    mut p = 0
    while v >= 0 && p <= hi {
        if p >= lo {
            let member = v == g0 || v == g1 || (s.lanes == 4 && (v == g2 || v == g3))
            if !member {
                let op = m.ins.op[v]
                if slp_is_barrier(m, v) { return false }
                if !is_store {
                    if op == O_STORE() {
                        if p0 > p && !slp_no_alias(m, o, v, g0) { return false }
                        if p1 > p && !slp_no_alias(m, o, v, g1) { return false }
                        if s.lanes == 4 {
                            if p2 > p && !slp_no_alias(m, o, v, g2) { return false }
                            if p3 > p && !slp_no_alias(m, o, v, g3) { return false }
                        }
                    }
                } else {
                    if op == O_LOAD() || op == O_STORE() {
                        if p0 < p && !slp_no_alias(m, o, g0, v) { return false }
                        if p1 < p && !slp_no_alias(m, o, g1, v) { return false }
                        if s.lanes == 4 {
                            if p2 < p && !slp_no_alias(m, o, g2, v) { return false }
                            if p3 < p && !slp_no_alias(m, o, g3, v) { return false }
                        }
                    }
                }
            }
        }
        p += 1
        v = m.ins.nx[v]
    }
    return true
}

fn slp_earliest(m: Ir, s: SlpWork, g0: int, g1: int, g2: int, g3: int) -> int {
    mut best = g0
    mut bp = slp_pos_in(m, s.blk, g0)
    let p1 = slp_pos_in(m, s.blk, g1)
    if p1 < bp { best = g1 ; bp = p1 }
    if s.lanes == 4 {
        let p2 = slp_pos_in(m, s.blk, g2)
        if p2 < bp { best = g2 ; bp = p2 }
        let p3 = slp_pos_in(m, s.blk, g3)
        if p3 < bp { best = g3 ; bp = p3 }
    }
    return best
}

fn slp_latest(m: Ir, s: SlpWork, g0: int, g1: int, g2: int, g3: int) -> int {
    mut best = g0
    mut bp = slp_pos_in(m, s.blk, g0)
    let p1 = slp_pos_in(m, s.blk, g1)
    if p1 > bp { best = g1 ; bp = p1 }
    if s.lanes == 4 {
        let p2 = slp_pos_in(m, s.blk, g2)
        if p2 > bp { best = g2 ; bp = p2 }
        let p3 = slp_pos_in(m, s.blk, g3)
        if p3 > bp { best = g3 ; bp = p3 }
    }
    return best
}

// Verify load group g0..g3 is contiguous in increasing lane order (off, off+esize, ...)
fn slp_loads_adj(m: Ir, mut o: Opt, s: SlpWork, v0: int, v1: int, v2: int, v3: int) -> bool {
    if m.ins.op[v0] != O_LOAD() || m.ins.op[v1] != O_LOAD() { return false }
    if m.ins.blk[v0] != s.blk || m.ins.blk[v1] != s.blk { return false }
    if !slp_mem_ok(m, v0, s.fmt) || !slp_mem_ok(m, v1, s.fmt) { return false }
    if !slp_offset_diff(m, o, v1, v0, s.esize) { return false }
    if s.lanes == 4 {
        if m.ins.op[v2] != O_LOAD() || m.ins.op[v3] != O_LOAD() { return false }
        if m.ins.blk[v2] != s.blk || m.ins.blk[v3] != s.blk { return false }
        if !slp_mem_ok(m, v2, s.fmt) || !slp_mem_ok(m, v3, s.fmt) { return false }
        if !slp_offset_diff(m, o, v2, v0, 2 * s.esize) || !slp_offset_diff(m, o, v3, v0, 3 * s.esize) { return false }
    }
    if !slp_disp_fits(m.ins.x[v0]) && m.ins.b[v0] < 0 { return false }
    return slp_group_safe(m, o, s, v0, v1, v2, v3)
}

fn slp_same_op(m: Ir, s: SlpWork, v0: int, v1: int, v2: int, v3: int) -> bool {
    let op = m.ins.op[v0]
    if slp_vec_op(op) < 0 || m.ins.ty[v0] != s.ty { return false }
    if m.ins.blk[v0] != s.blk || m.ins.blk[v1] != s.blk { return false }
    if m.ins.op[v1] != op || m.ins.ty[v1] != s.ty { return false }
    if s.lanes == 4 {
        if m.ins.blk[v2] != s.blk || m.ins.blk[v3] != s.blk { return false }
        if m.ins.op[v2] != op || m.ins.ty[v2] != s.ty { return false }
        if m.ins.op[v3] != op || m.ins.ty[v3] != s.ty { return false }
    }
    return true
}

// Check if all lanes of a candidate uniform scalar are equal and dominate anchor
fn slp_uniform_ok(m: Ir, s: SlpWork, v0: int, v1: int, v2: int, v3: int) -> bool {
    if v0 != v1 || m.ins.ty[v0] != s.ty { return false }
    if s.lanes == 4 && (v0 != v2 || v0 != v3) { return false }
    if m.ins.blk[v0] == s.blk {
        let pv = slp_pos_in(m, s.blk, v0)
        let pa = slp_pos_in(m, s.blk, s.anchor)
        return pv >= 0 && pa >= 0 && pv < pa
    }
    return true
}

// Recursively match an expression tree rooted at (v0, v1, v2, v3). Returns node index or -1.
fn slp_match(mut m: Ir, mut o: Opt, mut s: SlpWork, v0: int, v1: int, v2: int, v3: int, depth: int) -> int {
    if depth > SLP_MAX_DEPTH() { return 0 - 1 }
    let existing = slp_find_node(s, v0, v1, v2, v3)
    if existing >= 0 { return existing }
    if slp_uniform_ok(m, s, v0, v1, v2, v3) {
        return slp_push_node(s, SK_SPLAT(), 0, v0, v1, v2, v3)
    }
    if slp_loads_adj(m, o, s, v0, v1, v2, v3) {
        let idx = slp_push_node(s, SK_LOAD(), O_LOAD(), v0, v1, v2, v3)
        if idx >= 0 { s.place.d[idx] = slp_earliest(m, s, v0, v1, v2, v3) }
        return idx
    }
    if !slp_same_op(m, s, v0, v1, v2, v3) { return 0 - 1 }
    let op = m.ins.op[v0]
    let ar = slp_arity(op)
    let saved = s.n
    mut k0 = slp_match(m, o, s, m.ins.a[v0], m.ins.a[v1], if s.lanes == 4 { m.ins.a[v2] } else { 0 - 1 }, if s.lanes == 4 { m.ins.a[v3] } else { 0 - 1 }, depth + 1)
    mut k1 = 0 - 1
    mut k2 = 0 - 1
    mut ok = k0 >= 0
    if ok && ar >= 2 {
        k1 = slp_match(m, o, s, m.ins.b[v0], m.ins.b[v1], if s.lanes == 4 { m.ins.b[v2] } else { 0 - 1 }, if s.lanes == 4 { m.ins.b[v3] } else { 0 - 1 }, depth + 1)
        ok = k1 >= 0
    }
    // Commutative fallback for fadd, fmul, and the (a, b) product of fma/fnma (2-lane only for simplicity)
    if !ok && s.lanes == 2 && (op == O_FADD() || op == O_FMUL() || op == O_FMA() || op == O_FNMA()) {
        s.n = saved
        s.kind.n = saved ; s.op.n = saved ; s.c0.n = saved ; s.c1.n = saved ; s.c2.n = saved
        s.vec.n = saved ; s.place.n = saved ; s.l0.n = saved ; s.l1.n = saved ; s.l2.n = saved ; s.l3.n = saved
        k0 = slp_match(m, o, s, m.ins.a[v0], m.ins.b[v1], 0 - 1, 0 - 1, depth + 1)
        if k0 >= 0 {
            k1 = slp_match(m, o, s, m.ins.b[v0], m.ins.a[v1], 0 - 1, 0 - 1, depth + 1)
            ok = k1 >= 0
        }
    }
    if !ok { return 0 - 1 }
    if ar == 3 {
        k2 = slp_match(m, o, s, m.ins.c[v0], m.ins.c[v1], if s.lanes == 4 { m.ins.c[v2] } else { 0 - 1 }, if s.lanes == 4 { m.ins.c[v3] } else { 0 - 1 }, depth + 1)
        if k2 < 0 { return 0 - 1 }
    }
    let idx = slp_push_node(s, SK_ALU(), op, v0, v1, v2, v3)
    if idx < 0 { return 0 - 1 }
    s.c0.d[idx] = k0
    s.c1.d[idx] = k1
    s.c2.d[idx] = k2
    return idx
}

fn slp_in_tree_val(s: SlpWork, v: int) -> bool {
    mut i = 0
    while i < s.n {
        if s.kind.d[i] != SK_SPLAT() {
            if s.l0.d[i] == v || s.l1.d[i] == v { return true }
            if s.lanes == 4 && (s.l2.d[i] == v || s.l3.d[i] == v) { return true }
        }
        i += 1
    }
    return false
}

// Profitability & soundness check for external uses of vectorized nodes.
// Returns true if safe and profitable; stores count of hot-block lane!=0 extracts needed.
fn slp_check_profit(m: Ir, f: int, s: SlpWork, s0: int, s1: int, s2: int, s3: int) -> bool {
    mut alu_count = 0
    mut i = 0
    while i < s.n {
        if s.kind.d[i] == SK_ALU() { alu_count += 1 }
        i += 1
    }
    if alu_count == 0 { return false }
    let anchor_pos = slp_pos_in(m, s.blk, s.anchor)
    mut hot_ext = 0
    mut hot_mask = 0
    mut lane = 0
    // Scan every instruction in the function that uses a non-splat node value outside the tree
    if f < 0 { return false }
    mut b = m.fun.first[f]
    while b >= 0 {
        mut u = m.blk.first[b]
        mut up = 0
        while u >= 0 {
            let is_store = u == s0 || u == s1 || (s.lanes == 4 && (u == s2 || u == s3))
            if !is_store && !slp_in_tree_val(s, u) {
                let nu = n_uses(m, u)
                mut q = 0
                while q < nu {
                    let arg = use_at(m, u, q)
                    if arg >= 0 && slp_in_tree_val(s, arg) {
                        // Find node & lane for arg
                        mut ni = 0
                        while ni < s.n {
                            if s.kind.d[ni] != SK_SPLAT() {
                                lane = 0 - 1
                                if s.l0.d[ni] == arg { lane = 0 }
                                else if s.l1.d[ni] == arg { lane = 1 }
                                else if s.lanes == 4 && s.l2.d[ni] == arg { lane = 2 }
                                else if s.lanes == 4 && s.l3.d[ni] == arg { lane = 3 }
                                if lane >= 0 {
                                    // Inside the same block, external users of ALU nodes must follow the anchor
                                    if b == s.blk && s.kind.d[ni] == SK_ALU() && up <= anchor_pos { return false }
                                    if b == s.blk && s.kind.d[ni] == SK_LOAD() {
                                        let pp = slp_pos_in(m, s.blk, s.place.d[ni])
                                        if up <= pp { return false }
                                    }
                                    // External user in a phi in another block can't safely put VEXT before phi
                                    if m.ins.op[u] == O_PHI() { return false }
                                    // Hot block external extract cost (lane 0 is free in a64sel.r); deduplicate per (node, lane)
                                    if b == s.blk && lane > 0 {
                                        let bit = 1 << (ni * 4 + lane)
                                        if (hot_mask & bit) == 0 {
                                            hot_mask = bor(hot_mask, bit)
                                            hot_ext += 1
                                        }
                                    }
                                    break
                                }
                            }
                            ni += 1
                        }
                    }
                    q += 1
                }
            }
            up += 1
            u = m.ins.nx[u]
        }
        b = m.blk.nx[b]
    }
    // 2-lane f64x2 breaks even on 0..1 hot extracts (saves 1 FP op + 1 mem op, costs 1 dup/mov for lane 1).
    // 4-lane f32x4 saves 3 FP ops + 3 mem ops, so up to 2 hot extracts is strictly profitable.
    let limit = if s.lanes == 2 { 1 } else { 2 }
    return hot_ext <= limit
}

// Check that no scalar value is produced twice in distinct tree nodes (aliasing would break deletion)
fn slp_no_overlap(s: SlpWork) -> bool {
    mut i = 0
    while i < s.n {
        if s.kind.d[i] != SK_SPLAT() {
            let a0 = s.l0.d[i]
            let a1 = s.l1.d[i]
            let a2 = s.l2.d[i]
            let a3 = s.l3.d[i]
            if a0 == a1 { return false }
            if s.lanes == 4 && (a0 == a2 || a0 == a3 || a1 == a2 || a1 == a3 || a2 == a3) { return false }
            mut j = i + 1
            while j < s.n {
                if s.kind.d[j] != SK_SPLAT() {
                    if slp_val_eq_node(s, j, a0) || slp_val_eq_node(s, j, a1) { return false }
                    if s.lanes == 4 && (slp_val_eq_node(s, j, a2) || slp_val_eq_node(s, j, a3)) { return false }
                }
                j += 1
            }
        }
        i += 1
    }
    return true
}

fn slp_val_eq_node(s: SlpWork, j: int, v: int) -> bool {
    if s.l0.d[j] == v || s.l1.d[j] == v { return true }
    return s.lanes == 4 && (s.l2.d[j] == v || s.l3.d[j] == v)
}

fn slp_load_flags(m: Ir, s: SlpWork, idx: int) -> int {
    let v0 = s.l0.d[idx]
    let v1 = s.l1.d[idx]
    mut ro_nt = m.ins.k[v0] & m.ins.k[v1] & (MF_RO() + MF_NT())
    mut tag = m.ins.k[v0] >> 16
    if (m.ins.k[v1] >> 16) != tag { tag = 0 }
    if s.lanes == 4 {
        let v2 = s.l2.d[idx]
        let v3 = s.l3.d[idx]
        ro_nt = ro_nt & m.ins.k[v2] & m.ins.k[v3]
        if (m.ins.k[v2] >> 16) != tag || (m.ins.k[v3] >> 16) != tag { tag = 0 }
    }
    return (m.ins.k[v0] & 240) + ro_nt + (tag << 16) + M_V()
}

fn slp_store_flags(m: Ir, s: SlpWork, s0: int, s1: int, s2: int, s3: int) -> int {
    mut nt = m.ins.k[s0] & m.ins.k[s1] & MF_NT()
    mut tag = m.ins.k[s0] >> 16
    if (m.ins.k[s1] >> 16) != tag { tag = 0 }
    if s.lanes == 4 {
        nt = nt & m.ins.k[s2] & m.ins.k[s3]
        if (m.ins.k[s2] >> 16) != tag || (m.ins.k[s3] >> 16) != tag { tag = 0 }
    }
    return (m.ins.k[s0] & 240) + nt + (tag << 16) + M_V()
}

fn slp_emit_tree(mut m: Ir, f: int, mut s: SlpWork, s0: int, s1: int, s2: int, s3: int) {
    // Nodes were pushed in post-order (children before parent), so 0..s.n-1 is topological order
    mut i = 0
    while i < s.n {
        let k = s.kind.d[i]
        if k == SK_SPLAT() {
            let sc = s.l0.d[i]
            mut sat = s.anchor
            mut arg = sc
            if s.pre >= 0 && m.ins.blk[sc] != s.blk {
                let pre_end = m.blk.last[s.pre]
                if m.ins.op[sc] == O_CONST() {
                    m.pos = m.ins.pos[sc]
                    arg = put_in(m, pre_end, O_CONST(), m.ins.ty[sc], 0 - 1, 0 - 1, m.ins.x[sc], 0)
                    sat = pre_end
                }
            } else if s.pre >= 0 && m.ins.op[sc] == O_CONST() {
                let pre_end = m.blk.last[s.pre]
                m.pos = m.ins.pos[sc]
                arg = put_in(m, pre_end, O_CONST(), m.ins.ty[sc], 0 - 1, 0 - 1, m.ins.x[sc], 0)
                sat = pre_end
            }
            m.pos = m.ins.pos[sat]
            s.vec.d[i] = put_in(m, sat, O_VSPLAT(), T_V(), arg, 0 - 1, 0, s.shape)
        } else if k == SK_LOAD() {
            let l0 = s.l0.d[i]
            let at = s.place.d[i]
            m.pos = m.ins.pos[l0]
            s.vec.d[i] = put_in(m, at, O_LOAD(), T_V(), m.ins.a[l0], m.ins.b[l0], m.ins.x[l0], slp_load_flags(m, s, i))
        } else {
            let vop = slp_vec_op(s.op.d[i])
            let ar = slp_arity(s.op.d[i])
            let a = s.vec.d[s.c0.d[i]]
            let b = if ar >= 2 { s.vec.d[s.c1.d[i]] } else { 0 - 1 }
            m.pos = m.ins.pos[s.l0.d[i]]
            let v = put_in(m, s.anchor, vop, T_V(), a, b, 0, s.shape)
            if ar == 3 { m.ins.c[v] = s.vec.d[s.c2.d[i]] }
            s.vec.d[i] = v
        }
        i += 1
    }
    let root_vec = s.vec.d[s.n - 1]
    m.pos = m.ins.pos[s0]
    let st = put_in(m, s.anchor, O_STORE(), T_NONE(), m.ins.a[s0], m.ins.b[s0], m.ins.x[s0], slp_store_flags(m, s, s0, s1, s2, s3))
    m.ins.c[st] = root_vec
    // Forward any external uses via O_VEXT placed right before the user (so cold-block extracts stay cold!)
    mut b = m.fun.first[f]
    while b >= 0 {
        mut u = m.blk.first[b]
        while u >= 0 {
            let is_store = u == s0 || u == s1 || (s.lanes == 4 && (u == s2 || u == s3))
            if !is_store && !slp_in_tree_val(s, u) {
                let nu = n_uses(m, u)
                mut q = 0
                while q < nu {
                    let arg = use_at(m, u, q)
                    if arg >= 0 {
                        mut ni = 0
                        while ni < s.n {
                            if s.kind.d[ni] != SK_SPLAT() {
                                mut lane = 0 - 1
                                if s.l0.d[ni] == arg { lane = 0 }
                                else if s.l1.d[ni] == arg { lane = 1 }
                                else if s.lanes == 4 && s.l2.d[ni] == arg { lane = 2 }
                                else if s.lanes == 4 && s.l3.d[ni] == arg { lane = 3 }
                                if lane >= 0 {
                                    m.pos = m.ins.pos[u]
                                    let ext = put_in(m, u, O_VEXT(), s.ty, s.vec.d[ni], 0 - 1, lane, s.shape)
                                    set_use(m, u, q, ext)
                                    break
                                }
                            }
                            ni += 1
                        }
                    }
                    q += 1
                }
            }
            u = m.ins.nx[u]
        }
        b = m.blk.nx[b]
    }
    // Remove replaced scalar stores and dead scalar tree nodes (reverse order: parents before children)
    ins_remove(m, s0)
    ins_remove(m, s1)
    if s.lanes == 4 {
        ins_remove(m, s2)
        ins_remove(m, s3)
    }
    i = s.n - 1
    while i >= 0 {
        if s.kind.d[i] != SK_SPLAT() {
            ins_remove(m, s.l0.d[i])
            ins_remove(m, s.l1.d[i])
            if s.lanes == 4 {
                ins_remove(m, s.l2.d[i])
                ins_remove(m, s.l3.d[i])
            }
        }
        i -= 1
    }
}

fn slp_find_store_at(m: Ir, mut o: Opt, s0: int, want_diff: int, fmt: int) -> int {
    mut w = m.ins.nx[s0]
    mut steps = 0
    while w >= 0 && steps < SLP_WINDOW() {
        if m.ins.op[w] == O_STORE() && slp_mem_ok(m, w, fmt) && slp_offset_diff(m, o, w, s0, want_diff) {
            return w
        } else if slp_is_barrier(m, w) {
            return 0 - 1
        }
        w = m.ins.nx[w]
        steps += 1
    }
    return 0 - 1
}

fn slp_try_stores(mut m: Ir, mut o: Opt, f: int, mut s: SlpWork, b: int, s0: int, lanes: int) -> bool {
    let fmt = if lanes == 2 { M_F64() } else { M_F32() }
    let esize = if lanes == 2 { 8 } else { 4 }
    if !slp_mem_ok(m, s0, fmt) { return false }
    if !slp_disp_fits(m.ins.x[s0]) && m.ins.b[s0] < 0 { return false }
    let s1 = slp_find_store_at(m, o, s0, esize, fmt)
    if s1 < 0 { return false }
    mut s2 = 0 - 1
    mut s3 = 0 - 1
    if lanes == 4 {
        s2 = slp_find_store_at(m, o, s0, 2 * esize, fmt)
        s3 = slp_find_store_at(m, o, s0, 3 * esize, fmt)
        if s2 < 0 || s3 < 0 { return false }
    }
    slp_reset(s, lanes, b, 0)
    if !slp_group_safe(m, o, s, s0, s1, s2, s3) { return false }
    s.anchor = slp_latest(m, s, s0, s1, s2, s3)
    let root = slp_match(m, o, s, m.ins.c[s0], m.ins.c[s1], if lanes == 4 { m.ins.c[s2] } else { 0 - 1 }, if lanes == 4 { m.ins.c[s3] } else { 0 - 1 }, 0)
    if root < 0 || !slp_no_overlap(s) { return false }
    // Ensure root is not a bare splat or load (no FP ALU savings)
    if !slp_check_profit(m, f, s, s0, s1, s2, s3) { return false }
    slp_emit_tree(m, f, s, s0, s1, s2, s3)
    return true
}

fn slp_block(mut m: Ir, mut o: Opt, f: int, mut s: SlpWork, b: int) -> bool {
    mut any = false
    mut v = m.blk.first[b]
    while v >= 0 {
        mut next = m.ins.nx[v]
        if m.ins.op[v] == O_STORE() {
            let fmt = m.ins.k[v] & 15
            if fmt == M_F32() {
                if slp_try_stores(m, o, f, s, b, v, 4) {
                    any = true
                    v = m.blk.first[b]
                    continue
                }
            } else if fmt == M_F64() {
                if slp_try_stores(m, o, f, s, b, v, 2) {
                    any = true
                    v = m.blk.first[b]
                    continue
                }
            }
        }
        v = next
    }
    return any
}

fn opt_slp(mut m: Ir, mut o: Opt, f: int) -> bool {
    lp_table(o.g, m)
    if o.g.w.t.n == 0 { return false }
    gv_open_slots(m, o)
    mut s = o.slp
    mut any = false
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        if o.g.depth.d[b] > 0 {
            let r = o.g.w.t.of.d[b]
            if r >= 0 && !lp_has_call(m, o.g, r) {
                s.pre = o.g.w.t.pre.d[r]
                if slp_block(m, o, f, s, b) { any = true }
            }
        }
        i += 1
    }
    return any
}
